-- @AI-SCRIPT path=ServerScriptService/LeaderboardServer class=Script
-- Weekly Top 50 leaderboards for the Case Simulator.
-- Place this Script in ServerScriptService as "LeaderboardServer".
-- CaseServer must fire ServerStorage.LeaderboardEvent:Fire("CaseOpened", player, itemPrice)

local Players = game:GetService("Players")
local DataStoreService = game:GetService("DataStoreService")
local ServerStorage = game:GetService("ServerStorage")

local REFRESH_SECONDS = 60
local PLAYTIME_TICK = 60
local FLUSH_INTERVAL = 15
local MONEY_SAVE_DELAY = 20
local MIN_KEY_WRITE_GAP = 6.2 -- защита от очереди OrderedDataStore (~6с на ключ)
local NAME_FAIL_TTL = 300     -- кэшируем ошибку GetNameFromUserIdAsync только на 5 мин
local TOP_COUNT = 50
local MAX_SAFE_INT = 9007199254740991 -- безопасный предел целых чисел Lua/OrderedDataStore (2^53 - 1)
local SCROLL_VIEW_HEIGHT = 740        -- 900 - 142 - 14 ≈ 744 px

local isRunning = true
local isClosing = false

local event = ServerStorage:FindFirstChild("LeaderboardEvent")
if not (event and event:IsA("BindableEvent")) then
	if event then event:Destroy() end
	event = Instance.new("BindableEvent")
	event.Name = "LeaderboardEvent"
	event.Parent = ServerStorage
end

local function sanitizeInt(raw)
	local num = tonumber(raw)
	if not num or num ~= num or num == math.huge or num == -math.huge then
		return 0
	end
	if num <= 0 then
		return 0
	end
	if num >= MAX_SAFE_INT then
		return MAX_SAFE_INT
	end
	return math.floor(num)
end

local function getWeekStart()
	local now = os.time()
	local utc = os.date("!*t", now)
	local daysSinceMonday = (utc.wday + 5) % 7
	local secondsIntoWeek = daysSinceMonday * 86400 + utc.hour * 3600 + utc.min * 60 + utc.sec
	return now - secondsIntoWeek
end

local weekStart = getWeekStart()

local function getStore(stat, startValue)
	local w = startValue or weekStart
	return DataStoreService:GetOrderedDataStore("CSW_" .. stat .. "_" .. tostring(w))
end

local function buildStores(startValue)
	local w = startValue or weekStart
	return {
		Week = w,
		Money = getStore("Money", w),
		Time = getStore("Time", w),
		BestDrop = getStore("BestDrop", w),
		Cases = getStore("Cases", w),
	}
end

local stores = buildStores(weekStart)

--[[ Флаги VIP для ОФФЛАЙН-строк досок: OrderedDataStore хранит только числа,
	поэтому признак isVIP лежит в отдельном обычном DataStore (ключ U<userId>).
	Пишем при изменении атрибута IsVIP (CaseServer ставит его при покупке VIP
	и при загрузке профиля/GamePass), читаем с кэшем на сессию сервера. ]]
local vipFlagStore = nil
do
	local ok, res = pcall(function()
		return DataStoreService:GetDataStore("CS_VIPFlags_v1")
	end)
	if ok and res then
		vipFlagStore = res
	else
		warn("[Leaderboards] VIP flag store unavailable (offline VIP marks are session-only):", tostring(res))
	end
end

local vipFlagCache = {}   -- [userId] = true/false (последнее известное значение)
local vipFlagKnown = {}   -- [userId] = true, если значение уже читалось/писалось
local vipFlagWriting = {} -- защита от параллельных SetAsync по одному ключу

local function storeVipFlag(userId, isVip)
	local wasKnown = vipFlagKnown[userId] == true
	local prev = vipFlagCache[userId]
	vipFlagKnown[userId] = true
	vipFlagCache[userId] = isVip
	if not vipFlagStore then return end
	if wasKnown and prev == isVip then return end
	if vipFlagWriting[userId] then return end
	vipFlagWriting[userId] = true
	task.spawn(function()
		pcall(function()
			vipFlagStore:SetAsync("U" .. tostring(userId), isVip)
		end)
		vipFlagWriting[userId] = nil
	end)
end

local function fetchVipFlag(userId)
	if vipFlagKnown[userId] then
		return vipFlagCache[userId] == true
	end
	local online = Players:GetPlayerByUserId(userId)
	if online then
		local v = online:GetAttribute("IsVIP") == true
		vipFlagKnown[userId] = true
		vipFlagCache[userId] = v
		return v
	end
	if not vipFlagStore then return false end
	local ok, res = pcall(function()
		return vipFlagStore:GetAsync("U" .. tostring(userId))
	end)
	if ok then
		vipFlagKnown[userId] = true
		vipFlagCache[userId] = (res == true)
		return res == true
	end
	return false -- временный сбой: повторим на следующем обновлении доски
end

-- refreshAll объявлена ниже по файлу; forward-declare для хука VIP ниже
local refreshAll
local lastVipBoardRefreshAt = 0

local function hookVipFlag(player)
	if not player then return end
	storeVipFlag(player.UserId, player:GetAttribute("IsVIP") == true)
	player:GetAttributeChangedSignal("IsVIP"):Connect(function()
		local isVip = player:GetAttribute("IsVIP") == true
		storeVipFlag(player.UserId, isVip)
		-- Сразу перерисовываем доски после покупки VIP, не дожидаясь минутного цикла
		if isVip and refreshAll then
			local now = os.clock()
			if now - lastVipBoardRefreshAt > 5 then
				lastVipBoardRefreshAt = now
				task.spawn(function() pcall(refreshAll) end)
			end
		end
	end)
end
Players.PlayerAdded:Connect(hookVipFlag)
for _, p in ipairs(Players:GetPlayers()) do
	task.spawn(hookVipFlag, p)
end

-- Надёжная последовательная очередь запросов на каждого игрока: исключает параллельные UpdateAsync по одному ключу.
local userChains = {}
local lastWriteAt = {} -- ["StoreTag:U123"] = os.clock()

local function runForUser(userId, taskFn)
	local existing = userChains[userId]
	local nextTask
	nextTask = task.spawn(function()
		if existing and coroutine.status(existing) ~= "dead" then
			while coroutine.status(existing) ~= "dead" do
				task.wait(0.05)
			end
		end
		local ok, err = pcall(taskFn)
		if not ok then
			warn("[Leaderboards] Queue task error for " .. tostring(userId) .. ":", err)
		end
		if userChains[userId] == nextTask then
			userChains[userId] = nil
		end
	end)
	userChains[userId] = nextTask
	return nextTask
end

local function waitForChains(timeoutSec)
	local deadline = os.clock() + (timeoutSec or 10)
	while os.clock() < deadline do
		local anyAlive = false
		for _, thread in pairs(userChains) do
			if thread and coroutine.status(thread) ~= "dead" then
				anyAlive = true
				break
			end
		end
		if not anyAlive then
			return true
		end
		task.wait(0.05)
	end
	return false
end

local function safeUpdate(store, storeTag, userId, callback)
	if not store then return false, false end
	local key = "U" .. tostring(userId)
	local throttleKey = tostring(storeTag) .. ":" .. key

	local since = os.clock() - (lastWriteAt[throttleKey] or -math.huge)
	if since < MIN_KEY_WRITE_GAP then
		task.wait(MIN_KEY_WRITE_GAP - since)
	end

	for attempt = 1, 2 do
		local wrote = false
		local ok, err = pcall(function()
			store:UpdateAsync(key, function(old)
				local nextVal = callback(old)
				if nextVal == nil then
					return nil
				end
				local clean = sanitizeInt(nextVal)
				if old ~= nil and sanitizeInt(old) == clean then
					return nil
				end
				wrote = true
				return clean
			end)
		end)
		if ok then
			if wrote then
				lastWriteAt[throttleKey] = os.clock()
			end
			return true, wrote
		end
		warn("[Leaderboards] Update failed:", throttleKey, err)
		if attempt < 2 then
			task.wait(2.0 * attempt)
		end
	end
	return false, false
end

-- Буферы изменений в памяти, чтобы не слать DataStore-запросы на каждый спин автопрокрута
local pendingCasesDelta = {}   -- [userId] = number
local pendingBestDrop = {}     -- [userId] = number
local pendingMoneyValue = {}   -- [userId] = number
local pendingTimeDelta = {}    -- [userId] = number (резерв при сбое записи времени)
local knownBestDrop = {}       -- [userId] = number
local knownCasesCount = {}     -- [userId] = number
local lastWrittenMoney = {}    -- [userId] = number
local bestDropSynced = {}      -- [userId] = boolean
local loadedPlayers = {}       -- [userId] = boolean
local initializingPlayers = {} -- [userId] = boolean
local sessionTokens = {}       -- [userId] = number

local function isPlayerDataReady(player)
	if not player then return false end
	local uid = player.UserId
	return loadedPlayers[uid] == true or player:GetAttribute("PlayerDataLoaded") == true
end

local function getMoneyValue(player)
	if not player then return nil end
	local stats = player:FindFirstChild("leaderstats")
	local money = stats and stats:FindFirstChild("Money")
	if not money or not (money:IsA("IntValue") or money:IsA("NumberValue")) then
		return nil
	end
	return sanitizeInt(money.Value)
end

local function flushPlayerMoney(userId, explicitValue, targetStores)
	local snapStores = targetStores or stores
	local value = explicitValue
	if value == nil then
		value = pendingMoneyValue[userId]
	end
	if value == nil then
		return
	end
	value = sanitizeInt(value)
	pendingMoneyValue[userId] = nil

	if lastWrittenMoney[userId] ~= nil and lastWrittenMoney[userId] == value and snapStores.Week == weekStart then
		return
	end

	local targetStore = snapStores.Money
	local targetWeek = snapStores.Week
	local tag = "Money_" .. tostring(targetWeek)

	runForUser(userId, function()
		local ok = safeUpdate(targetStore, tag, userId, function()
			return value
		end)
		if ok then
			if weekStart == targetWeek then
				lastWrittenMoney[userId] = value
			end
		else
			-- Сохраняем для повторной попытки при следующем сбросе
			if weekStart == targetWeek and pendingMoneyValue[userId] == nil then
				pendingMoneyValue[userId] = value
			end
		end
	end)
end

local function flushPlayerCaseStats(userId, targetStores)
	local snapStores = targetStores or stores
	local targetWeek = snapStores.Week
	local casesAdd = sanitizeInt(pendingCasesDelta[userId])
	local bestCandidate = pendingBestDrop[userId]
	pendingCasesDelta[userId] = nil
	pendingBestDrop[userId] = nil

	if casesAdd > 0 then
		local casesStore = snapStores.Cases
		local casesTag = "Cases_" .. tostring(targetWeek)
		runForUser(userId, function()
			local ok = safeUpdate(casesStore, casesTag, userId, function(old)
				local nextVal = sanitizeInt(old) + casesAdd
				if weekStart == targetWeek then
					knownCasesCount[userId] = math.max(knownCasesCount[userId] or 0, nextVal)
				end
				return nextVal
			end)
			if not ok and weekStart == targetWeek then
				pendingCasesDelta[userId] = (pendingCasesDelta[userId] or 0) + casesAdd
			end
		end)
	end

	if bestCandidate ~= nil then
		local cleanBest = sanitizeInt(bestCandidate)
		if cleanBest > 0 then
			local bestStore = snapStores.BestDrop
			local bestTag = "BestDrop_" .. tostring(targetWeek)
			runForUser(userId, function()
				local ok = safeUpdate(bestStore, bestTag, userId, function(old)
					local nextVal = math.max(sanitizeInt(old), cleanBest)
					if weekStart == targetWeek then
						knownBestDrop[userId] = math.max(knownBestDrop[userId] or 0, nextVal)
						bestDropSynced[userId] = true
					end
					return nextVal
				end)
				if not ok and weekStart == targetWeek then
					local prevPending = pendingBestDrop[userId] or 0
					if cleanBest > prevPending then
						pendingBestDrop[userId] = cleanBest
					end
				end
			end)
		end
	end
end

local function flushPlayerTime(userId, extraSeconds, targetStores)
	local snapStores = targetStores or stores
	local targetWeek = snapStores.Week
	local totalAdd = sanitizeInt((pendingTimeDelta[userId] or 0) + (extraSeconds or 0))
	if totalAdd <= 0 then return end
	pendingTimeDelta[userId] = nil

	local timeStore = snapStores.Time
	local timeTag = "Time_" .. tostring(targetWeek)
	runForUser(userId, function()
		local ok = safeUpdate(timeStore, timeTag, userId, function(old)
			return sanitizeInt(old) + totalAdd
		end)
		if not ok and weekStart == targetWeek then
			pendingTimeDelta[userId] = (pendingTimeDelta[userId] or 0) + totalAdd
		end
	end)
end

local function flushAllPending(targetStores)
	local snapStores = targetStores or stores
	local ids = {}
	local seen = {}

	local function addKeys(tbl)
		for userId in pairs(tbl) do
			if not seen[userId] then
				seen[userId] = true
				table.insert(ids, userId)
			end
		end
	end

	addKeys(pendingCasesDelta)
	addKeys(pendingBestDrop)
	addKeys(pendingMoneyValue)
	addKeys(pendingTimeDelta)

	for _, userId in ipairs(ids) do
		flushPlayerCaseStats(userId, snapStores)
		flushPlayerMoney(userId, nil, snapStores)
		if pendingTimeDelta[userId] then
			flushPlayerTime(userId, 0, snapStores)
		end
	end
end

local function addCaseAndBestDrop(player, itemPrice)
	local userId = player.UserId
	local price = sanitizeInt(itemPrice)

	pendingCasesDelta[userId] = (pendingCasesDelta[userId] or 0) + 1
	knownCasesCount[userId] = (knownCasesCount[userId] or 0) + 1

	local prevBest = math.max(knownBestDrop[userId] or 0, pendingBestDrop[userId] or 0)
	if price > prevBest then
		pendingBestDrop[userId] = price
		knownBestDrop[userId] = price
	elseif not bestDropSynced[userId] and pendingBestDrop[userId] == nil and price > 0 then
		-- Первая синхронизация за сессию: один раз сверим с OrderedDataStore
		pendingBestDrop[userId] = price
	end
end

local eventConn = event.Event:Connect(function(action, player, itemPrice)
	if not isRunning or isClosing then return end
	if typeof(player) ~= "Instance" or not player:IsA("Player") then
		return
	end
	if action == "CaseOpened" then
		addCaseAndBestDrop(player, itemPrice)
	end
end)

local moneyConnections = {}
local moneySaveScheduled = {}

local function scheduleMoneySave(player)
	if isClosing or not player or not isPlayerDataReady(player) then return end
	local userId = player.UserId
	local currentVal = getMoneyValue(player)
	if currentVal == nil then
		return
	end
	pendingMoneyValue[userId] = currentVal

	if moneySaveScheduled[userId] then
		return
	end
	moneySaveScheduled[userId] = true

	local token = sessionTokens[userId]
	task.delay(MONEY_SAVE_DELAY, function()
		if sessionTokens[userId] ~= token then return end
		moneySaveScheduled[userId] = nil
		if isRunning and not isClosing and player.Parent == Players and isPlayerDataReady(player) then
			local latestVal = getMoneyValue(player)
			if latestVal ~= nil then
				flushPlayerMoney(userId, latestVal)
			end
		end
	end)
end

local function disconnectPlayerMoney(userId)
	local connection = moneyConnections[userId]
	if connection then
		connection:Disconnect()
		moneyConnections[userId] = nil
	end
end

local function setupPlayer(player)
	if not player or not player:IsA("Player") then return end
	local userId = player.UserId
	if initializingPlayers[userId] or loadedPlayers[userId] then
		return
	end
	initializingPlayers[userId] = true
	local token = (sessionTokens[userId] or 0) + 1
	sessionTokens[userId] = token

	task.spawn(function()
		local deadline = os.clock() + 90
		local money
		repeat
			if not isRunning or isClosing or sessionTokens[userId] ~= token or player.Parent ~= Players then
				if sessionTokens[userId] == token then
					initializingPlayers[userId] = nil
				end
				return
			end
			local stats = player:FindFirstChild("leaderstats")
			money = stats and stats:FindFirstChild("Money")
			if money and (money:IsA("IntValue") or money:IsA("NumberValue")) and player:GetAttribute("PlayerDataLoaded") == true then
				break
			end
			task.wait(0.5)
		until os.clock() >= deadline

		if sessionTokens[userId] == token then
			initializingPlayers[userId] = nil
		end
		if not isRunning or isClosing or sessionTokens[userId] ~= token or not money or player.Parent ~= Players or player:GetAttribute("PlayerDataLoaded") ~= true then
			return
		end

		loadedPlayers[userId] = true
		pendingMoneyValue[userId] = sanitizeInt(money.Value)
		flushPlayerMoney(userId)

		disconnectPlayerMoney(userId)
		moneyConnections[userId] = money:GetPropertyChangedSignal("Value"):Connect(function()
			scheduleMoneySave(player)
		end)
	end)
end

Players.PlayerAdded:Connect(setupPlayer)
for _, player in ipairs(Players:GetPlayers()) do
	setupPlayer(player)
end

Players.PlayerRemoving:Connect(function(player)
	local userId = player.UserId
	local token = sessionTokens[userId]
	local wasLoaded = isPlayerDataReady(player)

	-- Не перезаписываем реальный баланс в OrderedDataStore дефолтным значением (300$), если профиль не загрузился
	if wasLoaded then
		local finalMoney = getMoneyValue(player)
		if finalMoney ~= nil then
			pendingMoneyValue[userId] = finalMoney
		end
		flushPlayerCaseStats(userId)
		flushPlayerMoney(userId)
		if pendingTimeDelta[userId] then
			flushPlayerTime(userId, 0)
		end
	else
		pendingMoneyValue[userId] = nil
		pendingCasesDelta[userId] = nil
		pendingBestDrop[userId] = nil
		pendingTimeDelta[userId] = nil
	end

	moneySaveScheduled[userId] = nil
	initializingPlayers[userId] = nil
	loadedPlayers[userId] = nil
	disconnectPlayerMoney(userId)

	-- Чистим кэши игрока только после завершения его очереди записи и если он не перезашёл
	task.spawn(function()
		local chain = userChains[userId]
		if chain then
			local ws = os.clock()
			while coroutine.status(chain) ~= "dead" and (os.clock() - ws) < 15 do
				task.wait(0.05)
			end
		end
		if sessionTokens[userId] == token and not Players:GetPlayerByUserId(userId) then
			knownBestDrop[userId] = nil
			knownCasesCount[userId] = nil
			lastWrittenMoney[userId] = nil
			bestDropSynced[userId] = nil
			local keySuffix = ":U" .. tostring(userId)
			for k in pairs(lastWriteAt) do
				if string.sub(k, -#keySuffix) == keySuffix then
					lastWriteAt[k] = nil
				end
			end
		end
	end)
end)

-- Build four physical boards along the outside edge of the first platform.
local old = workspace:FindFirstChild("WeeklyLeaderboards")
if old then
	old:Destroy()
end
local folder = Instance.new("Folder")
folder.Name = "WeeklyLeaderboards"
folder.Parent = workspace

local BOARD_Y = 309
local BOARD_Z = -57
local BOARD_SIZE = Vector3.new(23, 17, 1)
local boardSpecs = {
	{ Key = "Money",    Title = "TOP БОГАЧЕЙ",   Subtitle = "БАЛАНС МОНЕТ",   Color = Color3.fromRGB(255, 202, 75), Prefix = "$" },
	{ Key = "Time",     Title = "TOP ПО ВРЕМЕНИ", Subtitle = "ВРЕМЯ В ИГРЕ",  Color = Color3.fromRGB(91, 205, 255), Format = "time" },
	{ Key = "BestDrop", Title = "TOP ДРОПОВ",    Subtitle = "ЛУЧШАЯ НАХОДКА", Color = Color3.fromRGB(190, 125, 255), Prefix = "$" },
	{ Key = "Cases",    Title = "TOP ОТКРЫТИЙ",  Subtitle = "ОТКРЫТО КЕЙСОВ", Color = Color3.fromRGB(91, 230, 155) },
}
local boardXs = { -38, -13, 12, 37 }

local nameCache = {}      -- [userId] = успешный никнейм
local nameFailUntil = {}  -- [userId] = os.clock(), после которого повторим запрос

local function getPlayerName(userId)
	local online = Players:GetPlayerByUserId(userId)
	if online then
		nameCache[userId] = online.Name
		nameFailUntil[userId] = nil
		return online.Name
	end
	if nameCache[userId] then
		return nameCache[userId]
	end
	if nameFailUntil[userId] and os.clock() < nameFailUntil[userId] then
		return "Игрок " .. tostring(userId)
	end
	local ok, result = pcall(function()
		return Players:GetNameFromUserIdAsync(userId)
	end)
	if ok and typeof(result) == "string" and result ~= "" then
		nameCache[userId] = result
		nameFailUntil[userId] = nil
		return result
	end
	-- Не кэшируем временный сбой навсегда: повторим попытку через 5 минут
	nameFailUntil[userId] = os.clock() + NAME_FAIL_TTL
	return "Игрок " .. tostring(userId)
end

local function formatWithSpaces(num)
	local s = string.format("%.0f", num)
	return (s:reverse():gsub("(%d%d%d)", "%1 "):reverse():gsub("^ ", ""))
end

local function formatValue(spec, value)
	local clean = sanitizeInt(value)
	if spec.Format == "time" then
		local hours = math.floor(clean / 3600)
		local minutes = math.floor((clean % 3600) / 60)
		return string.format("%dч %02dм", hours, minutes)
	end
	if spec.Prefix == "$" then
		return "$" .. formatWithSpaces(clean)
	end
	return formatWithSpaces(clean)
end

local function ensureScrollLayout(scroll)
	if not scroll:FindFirstChildOfClass("UIPadding") then
		local padding = Instance.new("UIPadding")
		padding.PaddingTop = UDim.new(0, 5)
		padding.PaddingBottom = UDim.new(0, 5)
		padding.PaddingLeft = UDim.new(0, 4)
		padding.PaddingRight = UDim.new(0, 4)
		padding.Parent = scroll
	end
	if not scroll:FindFirstChildOfClass("UIListLayout") then
		local layout = Instance.new("UIListLayout")
		layout.Padding = UDim.new(0, 4)
		layout.SortOrder = Enum.SortOrder.LayoutOrder
		layout.Parent = scroll
	end
end

local function createBoard(spec, x)
	local part = Instance.new("Part")
	part.Name = "Board_" .. spec.Key
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.Material = Enum.Material.SmoothPlastic
	part.Color = Color3.fromRGB(15, 22, 34)
	part.Size = BOARD_SIZE
	part.Position = Vector3.new(x, BOARD_Y, BOARD_Z)
	part.Parent = folder

	local gui = Instance.new("SurfaceGui")
	gui.Name = "LeaderboardGui"
	gui.Face = Enum.NormalId.Back -- faces the platform (+Z)
	gui.CanvasSize = Vector2.new(1200, 900)
	gui.LightInfluence = 0
	gui.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
	gui.Active = true
	gui.Parent = part

	local root = Instance.new("Frame")
	root.Size = UDim2.fromScale(1, 1)
	root.BackgroundColor3 = Color3.fromRGB(13, 20, 32)
	root.BorderSizePixel = 0
	root.Parent = gui
	local stroke = Instance.new("UIStroke")
	stroke.Color = spec.Color
	stroke.Thickness = 5
	stroke.Parent = root

	local title = Instance.new("TextLabel")
	title.Size = UDim2.new(1, -24, 0, 82)
	title.Position = UDim2.fromOffset(12, 8)
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBold
	title.Text = spec.Title
	title.TextColor3 = spec.Color
	title.TextScaled = true
	title.Parent = root

	local subtitle = Instance.new("TextLabel")
	subtitle.Size = UDim2.new(1, -24, 0, 40)
	subtitle.Position = UDim2.fromOffset(12, 88)
	subtitle.BackgroundTransparency = 1
	subtitle.Font = Enum.Font.GothamBold
	subtitle.Text = spec.Subtitle .. "  •  ТОП-50"
	subtitle.TextColor3 = Color3.fromRGB(205, 218, 235)
	subtitle.TextScaled = true
	subtitle.Parent = root

	local scroll = Instance.new("ScrollingFrame")
	scroll.Name = "Rows"
	scroll.Position = UDim2.fromOffset(14, 142)
	scroll.Size = UDim2.new(1, -28, 1, -156)
	scroll.BackgroundColor3 = Color3.fromRGB(20, 30, 46)
	scroll.BackgroundTransparency = 0.15
	scroll.BorderSizePixel = 0
	scroll.ScrollBarThickness = 14
	scroll.ScrollBarImageColor3 = spec.Color
	scroll.ScrollingDirection = Enum.ScrollingDirection.Y
	scroll.ScrollingEnabled = true
	scroll.Active = true
	scroll.ElasticBehavior = Enum.ElasticBehavior.WhenScrollable
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.None
	scroll.CanvasSize = UDim2.fromOffset(0, SCROLL_VIEW_HEIGHT)
	scroll.Parent = root

	ensureScrollLayout(scroll)
	return scroll
end

local rowContainers = {}
local boardRefreshing = {}

for i, spec in ipairs(boardSpecs) do
	rowContainers[spec.Key] = createBoard(spec, boardXs[i])
end

local function refreshBoard(spec)
	if not isRunning or isClosing then return end
	if boardRefreshing[spec.Key] then return end
	local scroll = rowContainers[spec.Key]
	if not scroll or not scroll.Parent then return end

	boardRefreshing[spec.Key] = true
	local okRun, errRun = pcall(function()
		local targetStores = stores
		local store = targetStores[spec.Key]
		if not store then return end

		-- Сначала получаем данные из OrderedDataStore: при ошибке старые строки остаются на доске
		local ok, pages = pcall(function()
			return store:GetSortedAsync(false, TOP_COUNT)
		end)
		if not ok or not pages then
			warn("[Leaderboards] Read failed for " .. spec.Key .. ": " .. tostring(pages))
			return
		end

		local okPage, entries = pcall(function()
			return pages:GetCurrentPage()
		end)
		if not okPage or typeof(entries) ~= "table" then
			warn("[Leaderboards] Page read failed for " .. spec.Key .. ": " .. tostring(entries))
			return
		end

		local merged = {}
		local byUserId = {}

		for _, entry in ipairs(entries) do
			if typeof(entry) == "table" and typeof(entry.key) == "string" then
				local rawId = string.match(entry.key, "^U(%d+)$") or string.match(entry.key, "%d+")
				local userId = tonumber(rawId)
				if userId and userId > 0 and userId == math.floor(userId) then
					local val = sanitizeInt(entry.value)
					if spec.Key == "BestDrop" and targetStores.Week == weekStart then
						val = math.max(val, knownBestDrop[userId] or 0, pendingBestDrop[userId] or 0)
						knownBestDrop[userId] = val
						bestDropSynced[userId] = true
					elseif spec.Key == "Cases" and targetStores.Week == weekStart then
						val = math.max(val, knownCasesCount[userId] or 0)
					end
					if not byUserId[userId] then
						local rowItem = { UserId = userId, Value = val }
						table.insert(merged, rowItem)
						byUserId[userId] = rowItem
					else
						byUserId[userId].Value = math.max(byUserId[userId].Value, val)
					end
				end
			end
		end

		-- Подмешиваем актуальные значения загруженных игроков в сети
		for _, player in ipairs(Players:GetPlayers()) do
			local userId = player.UserId
			local liveVal = nil
			local isExactLive = false
			if spec.Key == "Money" then
				if isPlayerDataReady(player) then
					liveVal = getMoneyValue(player)
					if liveVal == nil then
						liveVal = pendingMoneyValue[userId]
					end
					isExactLive = (liveVal ~= nil)
				end
			elseif spec.Key == "BestDrop" then
				local best = math.max(knownBestDrop[userId] or 0, pendingBestDrop[userId] or 0)
				if best > 0 then liveVal = best end
			elseif spec.Key == "Cases" then
				local cases = knownCasesCount[userId]
				if cases and cases > 0 then liveVal = cases end
			end

			if liveVal ~= nil then
				liveVal = sanitizeInt(liveVal)
				if byUserId[userId] then
					if isExactLive then
						-- Для баланса показываем текущее реальное значение (включая траты)
						byUserId[userId].Value = liveVal
					else
						byUserId[userId].Value = math.max(byUserId[userId].Value, liveVal)
					end
				else
					local item = { UserId = userId, Value = liveVal }
					table.insert(merged, item)
					byUserId[userId] = item
				end
			end
		end

		table.sort(merged, function(a, b)
			if a.Value ~= b.Value then
				return a.Value > b.Value
			end
			return a.UserId < b.UserId
		end)

		local displayCount = math.min(#merged, TOP_COUNT)
		-- Резолвим никнеймы ДО очистки строк, чтобы доска обновлялась атомарно и без пустого мигания
		local prepared = table.create(displayCount)
		for rank = 1, displayCount do
			local item = merged[rank]
			local userId = item.UserId
			local pObj = Players:GetPlayerByUserId(userId)
			prepared[rank] = {
				Rank = rank,
				UserId = userId,
				Name = getPlayerName(userId),
				ValueText = formatValue(spec, item.Value),
				IsVip = (pObj ~= nil and pObj:GetAttribute("IsVIP") == true) or fetchVipFlag(userId),
			}
		end

		if not isRunning or isClosing or not scroll.Parent then
			return
		end

		ensureScrollLayout(scroll)
		for _, child in ipairs(scroll:GetChildren()) do
			if child:IsA("Frame") then
				child:Destroy()
			end
		end

		for _, rowInfo in ipairs(prepared) do
			local rank = rowInfo.Rank
			local row = Instance.new("Frame")
			row.Name = "Rank_" .. rank
			row.Size = UDim2.new(1, -8, 0, 52)
			row.BackgroundColor3 = rank % 2 == 0 and Color3.fromRGB(29, 42, 61) or Color3.fromRGB(23, 35, 52)
			row.BorderSizePixel = 0
			row.LayoutOrder = rank
			row.Parent = scroll

			local label = Instance.new("TextLabel")
			label.Size = UDim2.new(0.64, -8, 1, 0)
			label.Position = UDim2.fromOffset(10, 0)
			label.BackgroundTransparency = 1
			label.Font = Enum.Font.GothamBold
			label.TextSize = 29
			label.TextTruncate = Enum.TextTruncate.AtEnd
			label.TextXAlignment = Enum.TextXAlignment.Left
			label.TextColor3 = rank == 1 and spec.Color or Color3.fromRGB(238, 243, 250)
			if rowInfo.IsVip then
				label.RichText = true
				if rank ~= 1 then
					label.TextColor3 = Color3.fromRGB(255, 211, 110)
				end
				local safeNick = tostring(rowInfo.Name):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")
				label.Text = string.format('%02d. <font color="#FFD36E">[VIP]</font> %s', rank, safeNick)
			else
				label.RichText = false
				label.Text = string.format("%02d. %s", rank, rowInfo.Name)
			end
			label.Parent = row

			local valueLabel = Instance.new("TextLabel")
			valueLabel.Size = UDim2.new(0.36, -12, 1, 0)
			valueLabel.Position = UDim2.new(0.64, 0, 0, 0)
			valueLabel.BackgroundTransparency = 1
			valueLabel.Font = Enum.Font.GothamBold
			valueLabel.TextScaled = true
			valueLabel.TextXAlignment = Enum.TextXAlignment.Right
			valueLabel.TextColor3 = spec.Color
			valueLabel.Text = rowInfo.ValueText
			valueLabel.Parent = row

			local valConstraint = Instance.new("UITextSizeConstraint")
			valConstraint.MinTextSize = 13
			valConstraint.MaxTextSize = 27
			valConstraint.Parent = valueLabel
		end

		local contentHeight = math.max(SCROLL_VIEW_HEIGHT, displayCount * 56 + 12)
		scroll.CanvasSize = UDim2.fromOffset(0, contentHeight)
	end)

	boardRefreshing[spec.Key] = nil
	if not okRun then
		warn("[Leaderboards] Refresh error for " .. tostring(spec.Key) .. ":", errRun)
	end
end

function refreshAll()
	if not isRunning or isClosing then return end
	local currentWeek = getWeekStart()
	if currentWeek ~= weekStart then
		-- Сначала завершаем выгрузку старой недели, чтобы её дельты не попали в новый недельный DataStore
		local oldStores = stores
		flushAllPending(oldStores)
		waitForChains(8)

		weekStart = currentWeek
		stores = buildStores(weekStart)
		table.clear(knownBestDrop)
		table.clear(knownCasesCount)
		table.clear(lastWrittenMoney)
		table.clear(bestDropSynced)
		table.clear(pendingCasesDelta)
		table.clear(pendingBestDrop)
		table.clear(pendingTimeDelta)
		table.clear(pendingMoneyValue)

		for _, player in ipairs(Players:GetPlayers()) do
			if isPlayerDataReady(player) then
				local val = getMoneyValue(player)
				if val ~= nil then
					pendingMoneyValue[player.UserId] = val
					flushPlayerMoney(player.UserId, val, stores)
				end
			end
		end
		print("[Leaderboards] Weekly rankings have reset for the new week.")
	else
		flushAllPending(stores)
		task.wait(0.3)
	end

	for _, spec in ipairs(boardSpecs) do
		task.spawn(refreshBoard, spec)
	end
end

-- Остановка циклов при удалении папки досок
folder.Destroying:Connect(function()
	if not isClosing then
		isRunning = false
		if eventConn then
			eventConn:Disconnect()
			eventConn = nil
		end
		for uid in pairs(moneyConnections) do
			disconnectPlayerMoney(uid)
		end
	end
end)

-- Периодическая выгрузка накопленных изменений из памяти в DataStore
task.spawn(function()
	while isRunning and not isClosing do
		task.wait(FLUSH_INTERVAL)
		if isRunning and not isClosing then
			flushAllPending(stores)
		end
	end
end)

-- Учёт времени в игре раз в минуту с мягким разнесением запросов по времени
task.spawn(function()
	while isRunning and not isClosing do
		task.wait(PLAYTIME_TICK)
		if not isRunning or isClosing then break end
		local snapStores = stores
		for _, player in ipairs(Players:GetPlayers()) do
			if not isRunning or isClosing then break end
			if player.Parent == Players and isPlayerDataReady(player) then
				flushPlayerTime(player.UserId, PLAYTIME_TICK, snapStores)
				task.wait(0.1)
			end
		end
	end
end)

-- Безопасное сохранение всех накопленных статистик при остановке сервера / Studio Stop
game:BindToClose(function()
	isClosing = true
	isRunning = false
	if eventConn then
		eventConn:Disconnect()
		eventConn = nil
	end
	for uid in pairs(moneyConnections) do
		disconnectPlayerMoney(uid)
	end
	for _, player in ipairs(Players:GetPlayers()) do
		if isPlayerDataReady(player) then
			local finalMoney = getMoneyValue(player)
			if finalMoney ~= nil then
				pendingMoneyValue[player.UserId] = finalMoney
			end
		end
	end
	flushAllPending(stores)
	waitForChains(18)
end)

refreshAll()
task.spawn(function()
	while isRunning and not isClosing do
		task.wait(REFRESH_SECONDS)
		if isRunning and not isClosing then
			refreshAll()
		end
	end
end)
-- @AI-END
