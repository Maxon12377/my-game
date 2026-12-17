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
local TOP_COUNT = 50

local event = ServerStorage:FindFirstChild("LeaderboardEvent")
if not event then
	event = Instance.new("BindableEvent")
	event.Name = "LeaderboardEvent"
	event.Parent = ServerStorage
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
	return DataStoreService:GetOrderedDataStore("CSW_" .. stat .. "_" .. tostring(startValue or weekStart))
end

local function buildStores(startValue)
	return {
		Money = getStore("Money", startValue),
		Time = getStore("Time", startValue),
		BestDrop = getStore("BestDrop", startValue),
		Cases = getStore("Cases", startValue),
	}
end

local stores = buildStores(weekStart)

-- Очередь запросов на каждого игрока: защищает от параллельных UpdateAsync по одному ключу.
local userQueues = {}
local function enqueueUserTask(userId, fn)
	local prev = userQueues[userId] or task.spawn(function() end)
	local current = task.spawn(function()
		pcall(function()
			task.wait()
		end)
		if prev and coroutine.status(prev) ~= "dead" then
			-- Ждём завершения предыдущей задачи через цепочку коллбэков
		end
		fn()
	end)
	userQueues[userId] = current
	return current
end

-- Надёжная последовательная очередь для конкретного userId
local userChains = {}
local function runForUser(userId, taskFn)
	local existing = userChains[userId]
	local nextTask
	nextTask = task.spawn(function()
		if existing then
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

local function safeUpdate(store, userId, callback)
	local key = "U" .. tostring(userId)
	for attempt = 1, 2 do
		local ok, err = pcall(function()
			store:UpdateAsync(key, callback)
		end)
		if ok then
			return true
		end
		warn("[Leaderboards] Update failed:", key, err)
		task.wait(1.5 * attempt)
	end
	return false
end

-- Буферы изменений в памяти, чтобы не слать DataStore-запросы на каждый спин автопрокрута
local pendingCasesDelta = {}   -- [userId] = number
local pendingBestDrop = {}     -- [userId] = number
local pendingMoneyValue = {}   -- [userId] = number
local knownBestDrop = {}       -- [userId] = number
local knownCasesCount = {}     -- [userId] = number

local function getMoneyValue(player)
	local stats = player:FindFirstChild("leaderstats")
	local money = stats and stats:FindFirstChild("Money")
	if not money then
		return nil
	end
	return math.max(0, math.floor(tonumber(money.Value) or 0))
end

local function flushPlayerMoney(userId, explicitValue)
	local value = explicitValue
	if value == nil then
		value = pendingMoneyValue[userId]
	end
	if value == nil then
		return
	end
	pendingMoneyValue[userId] = nil

	runForUser(userId, function()
		safeUpdate(stores.Money, userId, function()
			return value
		end)
	end)
end

local function flushPlayerCaseStats(userId)
	local casesAdd = pendingCasesDelta[userId] or 0
	local bestCandidate = pendingBestDrop[userId]
	pendingCasesDelta[userId] = nil
	pendingBestDrop[userId] = nil

	if casesAdd > 0 then
		runForUser(userId, function()
			safeUpdate(stores.Cases, userId, function(old)
				local nextVal = (tonumber(old) or 0) + casesAdd
				knownCasesCount[userId] = math.max(knownCasesCount[userId] or 0, nextVal)
				return nextVal
			end)
		end)
	end

	if bestCandidate ~= nil then
		runForUser(userId, function()
			safeUpdate(stores.BestDrop, userId, function(old)
				local nextVal = math.max(tonumber(old) or 0, bestCandidate)
				knownBestDrop[userId] = math.max(knownBestDrop[userId] or 0, nextVal)
				return nextVal
			end)
		end)
	end
end

local function flushAllPending()
	local ids = {}
	local seen = {}

	for userId in pairs(pendingCasesDelta) do
		seen[userId] = true
		table.insert(ids, userId)
	end
	for userId in pairs(pendingBestDrop) do
		if not seen[userId] then
			seen[userId] = true
			table.insert(ids, userId)
		end
	end
	for userId in pairs(pendingMoneyValue) do
		if not seen[userId] then
			seen[userId] = true
			table.insert(ids, userId)
		end
	end

	for _, userId in ipairs(ids) do
		flushPlayerCaseStats(userId)
		flushPlayerMoney(userId)
	end
end

local function addCaseAndBestDrop(player, itemPrice)
	local userId = player.UserId
	local price = math.max(0, math.floor(tonumber(itemPrice) or 0))

	pendingCasesDelta[userId] = (pendingCasesDelta[userId] or 0) + 1
	knownCasesCount[userId] = (knownCasesCount[userId] or 0) + 1

	local prevBest = math.max(knownBestDrop[userId] or 0, pendingBestDrop[userId] or 0)
	if price > prevBest then
		pendingBestDrop[userId] = price
		knownBestDrop[userId] = price
	elseif pendingBestDrop[userId] == nil and price > 0 then
		pendingBestDrop[userId] = price
	end
end

local function addPlaytime(player)
	local userId = player.UserId
	runForUser(userId, function()
		safeUpdate(stores.Time, userId, function(old)
			return (tonumber(old) or 0) + PLAYTIME_TICK
		end)
	end)
end

event.Event:Connect(function(action, player, itemPrice)
	if not player or not player:IsA("Player") then
		return
	end
	if action == "CaseOpened" then
		addCaseAndBestDrop(player, itemPrice)
	end
end)

local moneyConnections = {}
local moneySaveScheduled = {}

local function scheduleMoneySave(player)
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

	task.delay(MONEY_SAVE_DELAY, function()
		moneySaveScheduled[userId] = nil
		if player.Parent and player:GetAttribute("PlayerDataLoaded") == true then
			local latestVal = getMoneyValue(player)
			flushPlayerMoney(userId, latestVal)
		end
	end)
end

local function setupPlayer(player)
	local userId = player.UserId
	task.spawn(function()
		local deadline = os.clock() + 90
		local money
		repeat
			local stats = player:FindFirstChild("leaderstats")
			money = stats and stats:FindFirstChild("Money")
			if money and player:GetAttribute("PlayerDataLoaded") == true then
				break
			end
			task.wait(0.5)
		until os.clock() >= deadline or not player.Parent

		if not money or not player.Parent or player:GetAttribute("PlayerDataLoaded") ~= true then
			return
		end

		pendingMoneyValue[userId] = math.max(0, math.floor(tonumber(money.Value) or 0))
		flushPlayerMoney(userId)

		if moneyConnections[userId] then
			moneyConnections[userId]:Disconnect()
		end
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
	local finalMoney = getMoneyValue(player)
	if finalMoney ~= nil then
		pendingMoneyValue[userId] = finalMoney
	end

	flushPlayerCaseStats(userId)
	flushPlayerMoney(userId)

	moneySaveScheduled[userId] = nil
	local connection = moneyConnections[userId]
	if connection then
		connection:Disconnect()
		moneyConnections[userId] = nil
	end
end)

-- Периодическая выгрузка накопленных изменений из памяти в DataStore
task.spawn(function()
	while true do
		task.wait(FLUSH_INTERVAL)
		flushAllPending()
	end
end)

-- Учёт времени в игре раз в минуту
task.spawn(function()
	while true do
		task.wait(PLAYTIME_TICK)
		for _, player in ipairs(Players:GetPlayers()) do
			if player:GetAttribute("PlayerDataLoaded") == true then
				task.spawn(addPlaytime, player)
			end
		end
	end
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
	{Key = "Money", Title = "TOP БОГАЧЕЙ", Subtitle = "БАЛАНС МОНЕТ", Color = Color3.fromRGB(255, 202, 75), Prefix = "$"},
	{Key = "Time", Title = "TOP ПО ВРЕМЕНИ", Subtitle = "ВРЕМЯ В ИГРЕ", Color = Color3.fromRGB(91, 205, 255), Format = "time"},
	{Key = "BestDrop", Title = "TOP ДРОПОВ", Subtitle = "ЛУЧШАЯ НАХОДКА", Color = Color3.fromRGB(190, 125, 255), Prefix = "$"},
	{Key = "Cases", Title = "TOP ОТКРЫТИЙ", Subtitle = "ОТКРЫТО КЕЙСОВ", Color = Color3.fromRGB(91, 230, 155)},
}
local boardXs = {-38, -13, 12, 37}
local nameCache = {}

local function getPlayerName(userId)
	if nameCache[userId] then
		return nameCache[userId]
	end
	local name = "Игрок " .. tostring(userId)
	local ok, result = pcall(function()
		return Players:GetNameFromUserIdAsync(userId)
	end)
	if ok and result then
		name = result
	end
	nameCache[userId] = name
	return name
end

local function formatValue(spec, value)
	value = math.max(0, math.floor(tonumber(value) or 0))
	if spec.Format == "time" then
		local hours = math.floor(value / 3600)
		local minutes = math.floor((value % 3600) / 60)
		return string.format("%dh %02dm", hours, minutes)
	end
	if spec.Prefix == "$" then
		local s = tostring(value)
		local formatted = s:reverse():gsub("(%d%d%d)", "%1 "):reverse():gsub("^ ", "")
		return "$" .. formatted
	end
	return tostring(value)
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
	title.Font = Enum.Font.GothamBlack
	title.Text = spec.Title
	title.TextColor3 = spec.Color
	title.TextScaled = true
	title.Parent = root

	local subtitle = Instance.new("TextLabel")
	subtitle.Size = UDim2.new(1, -24, 0, 40)
	subtitle.Position = UDim2.fromOffset(12, 88)
	subtitle.BackgroundTransparency = 1
	subtitle.Font = Enum.Font.GothamBold
	subtitle.Text = spec.Subtitle .. "  •  НЕДЕЛЬНЫЙ ТОП-50"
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
	scroll.CanvasSize = UDim2.fromOffset(0, TOP_COUNT * 56 + 12)
	scroll.Parent = root

	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, 5)
	padding.PaddingBottom = UDim.new(0, 5)
	padding.PaddingLeft = UDim.new(0, 4)
	padding.PaddingRight = UDim.new(0, 4)
	padding.Parent = scroll

	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 4)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = scroll

	return scroll
end

local rowContainers = {}
for i, spec in ipairs(boardSpecs) do
	rowContainers[spec.Key] = createBoard(spec, boardXs[i])
end

local function refreshBoard(spec)
	local scroll = rowContainers[spec.Key]
	for _, child in ipairs(scroll:GetChildren()) do
		if child:IsA("Frame") then
			child:Destroy()
		end
	end

	local ok, pages = pcall(function()
		return stores[spec.Key]:GetSortedAsync(false, TOP_COUNT)
	end)
	if not ok then
		warn("[Leaderboards] Read failed for " .. spec.Key .. ": " .. tostring(pages))
		return
	end

	local entries = pages:GetCurrentPage()
	local merged = {}
	local byUserId = {}

	for _, entry in ipairs(entries) do
		local userId = tonumber(string.match(entry.key, "%d+"))
		if userId then
			local val = tonumber(entry.value) or 0
			if spec.Key == "BestDrop" then
				val = math.max(val, knownBestDrop[userId] or 0, pendingBestDrop[userId] or 0)
				knownBestDrop[userId] = val
			elseif spec.Key == "Cases" then
				val = math.max(val, (knownCasesCount[userId] or 0))
			end
			local rowItem = { UserId = userId, Value = val }
			table.insert(merged, rowItem)
			byUserId[userId] = rowItem
		end
	end

	-- Подмешиваем актуальные значения игроков в сети, если они ещё не попали в срез или выросли
	for _, player in ipairs(Players:GetPlayers()) do
		local userId = player.UserId
		local liveVal = nil
		if spec.Key == "Money" then
			liveVal = pendingMoneyValue[userId] or getMoneyValue(player)
		elseif spec.Key == "BestDrop" then
			liveVal = math.max(knownBestDrop[userId] or 0, pendingBestDrop[userId] or 0)
			if liveVal <= 0 then liveVal = nil end
		elseif spec.Key == "Cases" then
			liveVal = knownCasesCount[userId]
			if liveVal and liveVal <= 0 then liveVal = nil end
		end

		if liveVal ~= nil then
			if byUserId[userId] then
				byUserId[userId].Value = math.max(byUserId[userId].Value, liveVal)
			else
				local item = { UserId = userId, Value = liveVal }
				table.insert(merged, item)
				byUserId[userId] = item
			end
		end
	end

	table.sort(merged, function(a, b)
		return (a.Value or 0) > (b.Value or 0)
	end)

	local displayCount = math.min(#merged, TOP_COUNT)
	for rank = 1, displayCount do
		local item = merged[rank]
		local userId = item.UserId
		local row = Instance.new("Frame")
		row.Name = "Rank_" .. rank
		row.Size = UDim2.new(1, -8, 0, 52)
		row.BackgroundColor3 = rank % 2 == 0 and Color3.fromRGB(29, 42, 61) or Color3.fromRGB(23, 35, 52)
		row.BorderSizePixel = 0
		row.LayoutOrder = rank
		row.Parent = scroll

		local label = Instance.new("TextLabel")
		label.Size = UDim2.new(0.66, -8, 1, 0)
		label.Position = UDim2.fromOffset(10, 0)
		label.BackgroundTransparency = 1
		label.Font = Enum.Font.GothamBold
		label.TextSize = 29
		label.TextTruncate = Enum.TextTruncate.AtEnd
		label.TextXAlignment = Enum.TextXAlignment.Left
		label.TextColor3 = rank == 1 and spec.Color or Color3.fromRGB(238, 243, 250)
		local pObj = Players:GetPlayerByUserId(userId)
		local isVip = pObj and pObj:GetAttribute("IsVIP") == true
		if isVip then
			label.RichText = true
			local safeNick = tostring(getPlayerName(userId)):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")
			label.Text = string.format('%02d. <font color="#FFD36E">[VIP]</font> %s', rank, safeNick)
		else
			label.Text = string.format("%02d. %s", rank, getPlayerName(userId))
		end
		label.Parent = row

		local valueLabel = Instance.new("TextLabel")
		valueLabel.Size = UDim2.new(0.34, -12, 1, 0)
		valueLabel.Position = UDim2.new(0.66, 0, 0, 0)
		valueLabel.BackgroundTransparency = 1
		valueLabel.Font = Enum.Font.GothamBlack
		valueLabel.TextSize = 27
		valueLabel.TextTruncate = Enum.TextTruncate.AtEnd
		valueLabel.TextXAlignment = Enum.TextXAlignment.Right
		valueLabel.TextColor3 = spec.Color
		valueLabel.Text = formatValue(spec, item.Value)
		valueLabel.Parent = row
	end

	local contentHeight = math.max(TOP_COUNT * 56 + 12, displayCount * 56 + 12)
	scroll.CanvasSize = UDim2.fromOffset(0, contentHeight)
end

local function refreshAll()
	flushAllPending()
	task.wait(0.3)

	local currentWeek = getWeekStart()
	if currentWeek ~= weekStart then
		weekStart = currentWeek
		stores = buildStores(weekStart)
		table.clear(knownBestDrop)
		table.clear(knownCasesCount)
		for _, player in ipairs(Players:GetPlayers()) do
			local val = getMoneyValue(player)
			if val ~= nil then
				pendingMoneyValue[player.UserId] = val
				flushPlayerMoney(player.UserId, val)
			end
		end
		print("[Leaderboards] Weekly rankings have reset for the new week.")
	end

	for _, spec in ipairs(boardSpecs) do
		task.spawn(refreshBoard, spec)
	end
end

refreshAll()
task.spawn(function()
	while true do
		task.wait(REFRESH_SECONDS)
		refreshAll()
	end
end)