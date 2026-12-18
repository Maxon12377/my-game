--[[
	SuggestionsServer.server.luau (ServerScriptService > Script)
	Система приёма предложений (идей) от игроков:
	- Компактный борд Workspace.SuggestionsBoard по координатам (-21.601, 309.72, 52.694)
	  с авто-привязкой основания к полу через Raycast (не висит и не проваливается).
	- Серверный учёт накопленного игрового времени (минимум 3600 сек = 1 час) с сохранением
	  в отдельном DataStore CaseSimulator_SuggestionProfiles_v1.
	- Лимит отправки: 1 раз в 24 часа (суточное окно, проверка по unix-метке LastSubmitAt +
	  LastSubmitDayUtc в DataStore — не сбрасывается при перезаходе или смене сервера).
	- Антиспам: debounce, запрет пустых/коротких (<5) и чрезмерных (>400) сообщений,
	  лимит хранилища (120 предложений в CaseSimulator_Suggestions_v1 через UpdateAsync).
	- Обязательная фильтрация текста через TextService:FilterStringAsync (fail-closed при сбое).
	- Строгая серверная проверка ADMIN_USER_IDS на все админ-операции.
]]

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local TextService = game:GetService("TextService")
local Workspace = game:GetService("Workspace")

-- ── Конфигурация ─────────────────────────────────────────────────────────────
local ADMIN_USER_IDS = {
	[9335780533] = true,
	[1307447529] = true,
}

local AdminAuth
do
	local mod = ServerScriptService:FindFirstChild("AdminAuth")
	if mod and mod:IsA("ModuleScript") then
		local ok, res = pcall(require, mod)
		if ok and typeof(res) == "table" then
			AdminAuth = res
		end
	end
end
local adminWarnAt = {}

local BOARD_NAME = "SuggestionsBoard"
local BOARD_TARGET_POS = Vector3.new(-21.601, 309.72, 52.694)
local BOARD_YAW_DEG = 0 -- при желании можно повернуть доску (градусы вокруг оси Y)
local BOARD_FORWARD_OFFSET = 2.8 -- сдвиг вперёд от забора в сторону открытой площадки (стады)

local PROFILE_STORE_NAME = "CaseSimulator_SuggestionProfiles_v1"
local INBOX_STORE_NAME = "CaseSimulator_Suggestions_v1"
local INBOX_KEY = "Inbox_v1"

local MIN_PLAY_SECONDS = 3600       -- 1 час игрового времени
local DAILY_COOLDOWN_SEC = 86400    -- 24 часа (1 предложение в сутки)
local SUGGESTION_TTL_SECONDS = 172800 -- 2 дня (автоудаление старых предложений)
local MIN_TEXT_LEN = 5
local MAX_TEXT_LEN = 400
local MAX_SUGGESTIONS = 100         -- жёсткий лимит, чтобы DataStore не разрастался
local STATUS_DEBOUNCE = 1.0         -- защита GetStatus от спама
local SUBMIT_DEBOUNCE = 2.0         -- КД между попытками отправки
local BAD_SUBMIT_WINDOW_SEC = 60.0  -- окно антиспама ошибок
local MAX_BAD_SUBMITS_PER_WIN = 8   -- макс. попыток/мин при отказе (далее RATE_LIMITED)
local ADMIN_DEBOUNCE = 0.5
local ADMIN_CACHE_TTL = 10.0        -- не дёргаем GetAsync при частых кликах «↻»
local AUTOSAVE_INTERVAL = 120.0     -- редкое сохранение времени, без нагрузки на DataStore
local CLEANUP_INTERVAL = 600.0      -- раз в 10 мин проверяем срок жизни (2 дня)
local ATTR_SYNC_INTERVAL = 15.0
local SAVE_COOLDOWN = 15.0

-- ── Безопасная инициализация DataStore ───────────────────────────────────────
local function safeGetStore(name)
	local ok, res = pcall(function()
		return DataStoreService:GetDataStore(name)
	end)
	if ok then
		return res
	end
	warn("[Suggestions] DataStore '" .. tostring(name) .. "' недоступен (режим сессии):", tostring(res))
	return nil
end

local ProfileStore = safeGetStore(PROFILE_STORE_NAME)
local InboxStore = safeGetStore(INBOX_STORE_NAME)

-- ── Remotes ──────────────────────────────────────────────────────────────────
local function ensureRemote(name, className)
	local existing = ReplicatedStorage:FindFirstChild(name)
	if existing and existing.ClassName == className then
		return existing
	end
	if existing then
		existing:Destroy()
	end
	local r = Instance.new(className)
	r.Name = name
	r.Parent = ReplicatedStorage
	return r
end

local SuggestionsRequest = ensureRemote("SuggestionsRequest", "RemoteFunction")
local SuggestionsNotify = ensureRemote("SuggestionsNotify", "RemoteEvent")

-- ── Состояние в памяти ───────────────────────────────────────────────────────
local profiles = {}          -- [uid] = { TotalPlaySeconds = n, LastSubmitAt = n, LastSubmitDayUtc = s }
local sessionStart = {}      -- [uid] = os.clock()
local profileLoaded = {}     -- [uid] = boolean
local profileSaveOk = {}     -- [uid] = boolean (только если GetAsync прошёл успешно)
local saveInFlight = {}      -- [uid] = boolean
local lastSaveAt = {}        -- [uid] = os.clock()
local lastStatusReq = {}     -- [uid] = os.clock()
local lastSubmitReq = {}     -- [uid] = os.clock()
local badSubmitState = {}    -- [uid] = { windowStart = n, count = n }
local submitInFlight = {}    -- [uid] = boolean
local lastAdminReq = {}      -- [uid] = os.clock()
local lastPromptAt = {}      -- [uid] = os.clock()

local sessionInbox = {}      -- fallback/кэш для Studio, если DataStore отключён
local cachedUnreadCount = 0
local inboxCacheLoaded = false
local inboxCacheAt = 0       -- os.clock() последнего чтения Inbox_v1
local nextExpiryAt = math.huge -- unix ts ближайшего истечения (0 лишних DataStore-вызовов!)
local closingServer = false

-- ── Вспомогательные функции ──────────────────────────────────────────────────
local function isAdmin(player)
	if AdminAuth and AdminAuth.IsAdmin then
		return AdminAuth.IsAdmin(player)
	end
	return typeof(player) == "Instance"
		and player:IsA("Player")
		and typeof(player.UserId) == "number"
		and ADMIN_USER_IDS[player.UserId] == true
end

local function isValidSuggestionId(raw)
	if AdminAuth and AdminAuth.IsValidId then
		return AdminAuth.IsValidId(raw)
	end
	return typeof(raw) == "string"
		and #raw >= 8
		and #raw <= 64
		and string.match(raw, "^[%w%-]+$") ~= nil
end

local function warnUnauthorizedSuggest(player, action)
	if AdminAuth and AdminAuth.WarnUnauthorized then
		AdminAuth.WarnUnauthorized("Suggestions", player, action)
		return
	end
	local uid = (typeof(player) == "Instance" and player:IsA("Player")) and player.UserId or 0
	local nowClock = os.clock()
	if adminWarnAt[uid] and (nowClock - adminWarnAt[uid]) < 30 then
		return
	end
	adminWarnAt[uid] = nowClock
	warn("[SECURITY][Suggestions] Отказ в доступе:", uid, typeof(action) == "string" and string.sub(action, 1, 32) or typeof(action))
end

local function logSuggestAdmin(player, action, details)
	if AdminAuth and AdminAuth.LogAction then
		AdminAuth.LogAction("Suggestions", player, action, details)
	end
end

local function utcDayString(ts)
	return os.date("!%Y-%m-%d", ts or os.time())
end

local function defaultProfile()
	return {
		TotalPlaySeconds = 0,
		LastSubmitAt = 0,
		LastSubmitDayUtc = "",
	}
end

local function normalizeProfile(raw)
	local p = defaultProfile()
	if typeof(raw) ~= "table" then
		return p
	end
	local playSec = tonumber(raw.TotalPlaySeconds)
	if playSec and playSec == playSec and playSec > 0 and playSec < 1e9 then
		p.TotalPlaySeconds = math.floor(playSec)
	end
	local lastAt = tonumber(raw.LastSubmitAt)
	if lastAt and lastAt == lastAt and lastAt > 0 and lastAt < 4e9 then
		p.LastSubmitAt = math.floor(lastAt)
	end
	if typeof(raw.LastSubmitDayUtc) == "string" and #raw.LastSubmitDayUtc <= 16 then
		p.LastSubmitDayUtc = raw.LastSubmitDayUtc
	end
	return p
end

local function getTotalPlaySeconds(uid)
	local p = profiles[uid]
	local base = p and (tonumber(p.TotalPlaySeconds) or 0) or 0
	local started = sessionStart[uid]
	if started then
		local elapsed = math.floor(math.max(0, os.clock() - started))
		return base + elapsed
	end
	return base
end

local function countUnread(list)
	local c = 0
	if typeof(list) == "table" then
		for _, item in ipairs(list) do
			if typeof(item) == "table" and item.Read ~= true then
				c += 1
			end
		end
	end
	return c
end

local function broadcastUnreadToAdmins(count)
	cachedUnreadCount = math.max(0, math.floor(tonumber(count) or 0))
	for _, plr in ipairs(Players:GetPlayers()) do
		if isAdmin(plr) then
			plr:SetAttribute("Suggest_UnreadCount", cachedUnreadCount)
			pcall(function()
				SuggestionsNotify:FireClient(plr, "UnreadCount", cachedUnreadCount)
			end)
		end
	end
end

local function syncPlayerAttributes(player)
	if not (player and player.Parent == Players) then
		return
	end
	local uid = player.UserId
	local p = profiles[uid] or defaultProfile()
	local totalPlay = getTotalPlaySeconds(uid)
	local lastAt = math.max(0, math.floor(tonumber(p.LastSubmitAt) or 0))
	local nextAt = (lastAt > 0) and (lastAt + DAILY_COOLDOWN_SEC) or 0

	player:SetAttribute("Suggest_PlaySeconds", totalPlay)
	player:SetAttribute("Suggest_NextSubmitAt", nextAt)
	player:SetAttribute("Suggest_LastSubmitDayUtc", tostring(p.LastSubmitDayUtc or ""))
	if isAdmin(player) then
		player:SetAttribute("Suggest_IsAdmin", true)
		player:SetAttribute("Suggest_UnreadCount", cachedUnreadCount)
	else
		player:SetAttribute("Suggest_IsAdmin", false)
		player:SetAttribute("Suggest_UnreadCount", nil)
	end
end

local function buildStatus(player)
	local uid = player.UserId
	local p = profiles[uid] or defaultProfile()
	local now = os.time()
	local totalPlay = getTotalPlaySeconds(uid)
	local lastAt = math.max(0, math.floor(tonumber(p.LastSubmitAt) or 0))
	local nextSubmitAt = (lastAt > 0) and (lastAt + DAILY_COOLDOWN_SEC) or 0
	local cooldownLeft = math.max(0, nextSubmitAt - now)
	local playLeft = math.max(0, MIN_PLAY_SECONDS - totalPlay)

	local reasonCode = "OK"
	local canSubmit = true
	if playLeft > 0 then
		canSubmit = false
		reasonCode = "NEED_PLAYTIME"
	elseif cooldownLeft > 0 then
		canSubmit = false
		reasonCode = "DAILY_LIMIT"
	end

	return {
		ok = true,
		totalPlaySeconds = totalPlay,
		minPlaySeconds = MIN_PLAY_SECONDS,
		playRemainingSeconds = playLeft,
		canSubmit = canSubmit,
		nextSubmitAt = nextSubmitAt,
		cooldownRemainingSeconds = cooldownLeft,
		lastSubmitDayUtc = tostring(p.LastSubmitDayUtc or ""),
		reasonCode = reasonCode,
		minLen = MIN_TEXT_LEN,
		maxLen = MAX_TEXT_LEN,
		isAdmin = isAdmin(player),
		unreadCount = isAdmin(player) and cachedUnreadCount or 0,
		serverTime = now,
		dataStoreOk = (ProfileStore ~= nil and InboxStore ~= nil),
	}
end

-- ── Загрузка / сохранение профиля игрока ─────────────────────────────────────
local function saveProfile(uid, force)
	if not ProfileStore then
		return false
	end
	if not profileLoaded[uid] or not profileSaveOk[uid] then
		return false
	end
	local p = profiles[uid]
	if not p then
		return false
	end
	local nowClock = os.clock()
	if not force and lastSaveAt[uid] and (nowClock - lastSaveAt[uid]) < SAVE_COOLDOWN then
		return false
	end
	if saveInFlight[uid] then
		return false
	end

	saveInFlight[uid] = true
	local snapshotTotal = getTotalPlaySeconds(uid)
	local snapshot = {
		TotalPlaySeconds = snapshotTotal,
		LastSubmitAt = math.max(0, math.floor(tonumber(p.LastSubmitAt) or 0)),
		LastSubmitDayUtc = tostring(p.LastSubmitDayUtc or ""),
	}

	local ok, err = pcall(function()
		ProfileStore:UpdateAsync("User_" .. tostring(uid), function(oldRaw)
			local old = normalizeProfile(oldRaw)
			-- Никогда не откатываем время и последнюю отправку назад при гонке серверов.
			old.TotalPlaySeconds = math.max(old.TotalPlaySeconds, snapshot.TotalPlaySeconds)
			if snapshot.LastSubmitAt > old.LastSubmitAt then
				old.LastSubmitAt = snapshot.LastSubmitAt
				old.LastSubmitDayUtc = snapshot.LastSubmitDayUtc
			end
			return old
		end)
	end)

	saveInFlight[uid] = nil
	if ok then
		lastSaveAt[uid] = os.clock()
		return true
	else
		warn(string.format("[Suggestions] Ошибка сохранения профиля %d: %s", uid, tostring(err)))
		return false
	end
end

local function loadProfile(player)
	local uid = player.UserId
	if not sessionStart[uid] then
		sessionStart[uid] = os.clock()
	end
	profiles[uid] = defaultProfile()
	profileLoaded[uid] = false
	profileSaveOk[uid] = false

	if ProfileStore then
		local ok, raw = pcall(function()
			return ProfileStore:GetAsync("User_" .. tostring(uid))
		end)
		if ok then
			local loaded = normalizeProfile(raw)
			local cur = profiles[uid] or defaultProfile()
			cur.TotalPlaySeconds = math.max(cur.TotalPlaySeconds, loaded.TotalPlaySeconds)
			if loaded.LastSubmitAt > cur.LastSubmitAt then
				cur.LastSubmitAt = loaded.LastSubmitAt
				cur.LastSubmitDayUtc = loaded.LastSubmitDayUtc
			end
			profiles[uid] = cur
			profileSaveOk[uid] = true
		else
			warn(string.format("[Suggestions] Не удалось загрузить профиль %d: %s", uid, tostring(raw)))
		end
	end

	profileLoaded[uid] = true
	syncPlayerAttributes(player)
end

-- ── Загрузка / запись / автоочистка (TTL 2 дня) очереди предложений ──────────
local function entryExpiresAt(entry)
	if typeof(entry) ~= "table" then return 0 end
	local exp = tonumber(entry.ExpiresAt)
	if exp and exp > 0 then
		return math.floor(exp)
	end
	local created = tonumber(entry.CreatedAt) or 0
	if created > 0 then
		return math.floor(created) + SUGGESTION_TTL_SECONDS
	end
	return 0
end

local function pruneExpiredSuggestions(list, now)
	now = now or os.time()
	local removed = 0
	for i = #list, 1, -1 do
		local exp = entryExpiresAt(list[i])
		if exp <= 0 or now >= exp then
			table.remove(list, i)
			removed += 1
		end
	end
	return removed
end

local function refreshNextExpiry(list)
	local earliest = math.huge
	for _, entry in ipairs(list) do
		local exp = entryExpiresAt(entry)
		if exp > 0 and exp < earliest then
			earliest = exp
		end
	end
	nextExpiryAt = earliest
end

local function sanitizeInboxList(raw, now)
	local list = {}
	if typeof(raw) == "table" then
		for _, entry in ipairs(raw) do
			if typeof(entry) == "table" and typeof(entry.Id) == "string" and typeof(entry.Text) == "string" then
				local created = tonumber(entry.CreatedAt) or 0
				if created > 0 then
					entry.CreatedAt = math.floor(created)
					entry.ExpiresAt = entryExpiresAt(entry)
					table.insert(list, entry)
				end
			end
		end
	end
	local pruned = pruneExpiredSuggestions(list, now)
	return list, pruned
end

local function loadInboxFromStore(forceStoreRead)
	local now = os.time()
	if not InboxStore then
		pruneExpiredSuggestions(sessionInbox, now)
		inboxCacheLoaded = true
		inboxCacheAt = os.clock()
		cachedUnreadCount = countUnread(sessionInbox)
		refreshNextExpiry(sessionInbox)
		return sessionInbox, true
	end
	if not forceStoreRead and inboxCacheLoaded and (os.clock() - inboxCacheAt) < ADMIN_CACHE_TTL then
		pruneExpiredSuggestions(sessionInbox, now)
		cachedUnreadCount = countUnread(sessionInbox)
		refreshNextExpiry(sessionInbox)
		return sessionInbox, true
	end
	local ok, raw = pcall(function()
		return InboxStore:GetAsync(INBOX_KEY)
	end)
	if not ok then
		warn("[Suggestions] Ошибка чтения Inbox_v1:", tostring(raw))
		return nil, false
	end
	local list, pruned = sanitizeInboxList(raw, now)
	inboxCacheLoaded = true
	inboxCacheAt = os.clock()
	cachedUnreadCount = countUnread(list)
	refreshNextExpiry(list)
	sessionInbox = list

	-- Если при загрузке нашлись просроченные (>2 дней) — подчищаем в DataStore один раз.
	if pruned > 0 then
		task.spawn(function()
			local pNow = os.time()
			pcall(function()
				InboxStore:UpdateAsync(INBOX_KEY, function(oldRaw)
					local clean = sanitizeInboxList(oldRaw, pNow)
					refreshNextExpiry(clean)
					return clean
				end)
			end)
		end)
	end
	return list, true
end

local function trimInbox(list)
	-- Сначала удаляем самые старые прочитанные, чтобы не терять свежие/новые идеи.
	while #list > MAX_SUGGESTIONS do
		local removeIdx = nil
		for i = 1, #list do
			if typeof(list[i]) == "table" and list[i].Read == true then
				removeIdx = i
				break
			end
		end
		if not removeIdx then
			removeIdx = 1
		end
		table.remove(list, removeIdx)
	end
end

local function appendSuggestionToInbox(entry)
	local now = os.time()
	if not InboxStore then
		pruneExpiredSuggestions(sessionInbox, now)
		table.insert(sessionInbox, entry)
		trimInbox(sessionInbox)
		inboxCacheLoaded = true
		inboxCacheAt = os.clock()
		refreshNextExpiry(sessionInbox)
		return true, countUnread(sessionInbox)
	end

	local finalUnread = cachedUnreadCount
	local finalList = nil
	local ok, err = pcall(function()
		InboxStore:UpdateAsync(INBOX_KEY, function(oldRaw)
			local list = sanitizeInboxList(oldRaw, now)
			table.insert(list, entry)
			trimInbox(list)
			finalUnread = countUnread(list)
			finalList = list
			return list
		end)
	end)

	if ok then
		if finalList then
			sessionInbox = finalList
			inboxCacheLoaded = true
			inboxCacheAt = os.clock()
			refreshNextExpiry(finalList)
		end
		return true, finalUnread
	end
	warn("[Suggestions] Ошибка записи Inbox_v1:", tostring(err))
	return false, cachedUnreadCount
end

local function mutateInbox(mutatorFn)
	local now = os.time()
	if not InboxStore then
		local pruned = pruneExpiredSuggestions(sessionInbox, now)
		local changed = mutatorFn(sessionInbox) or (pruned > 0)
		local unread = countUnread(sessionInbox)
		refreshNextExpiry(sessionInbox)
		return true, changed, unread
	end

	local changed = false
	local finalUnread = cachedUnreadCount
	local finalList = nil
	local ok, err = pcall(function()
		InboxStore:UpdateAsync(INBOX_KEY, function(oldRaw)
			local list, pruned = sanitizeInboxList(oldRaw, now)
			if pruned > 0 then
				changed = true
			end
			if mutatorFn(list) then
				changed = true
			end
			finalUnread = countUnread(list)
			finalList = list
			return list
		end)
	end)

	if ok then
		if finalList then
			sessionInbox = finalList
			inboxCacheLoaded = true
			inboxCacheAt = os.clock()
			refreshNextExpiry(finalList)
		end
		return true, changed, finalUnread
	end
	warn("[Suggestions] Ошибка изменения Inbox_v1:", tostring(err))
	return false, false, cachedUnreadCount
end

-- ── Валидация и фильтрация текста (fail-closed) ──────────────────────────────
local function sanitizeInputText(raw)
	if typeof(raw) ~= "string" then
		return nil, "INVALID_TEXT"
	end
	-- Убираем управляющие символы, сохраняя обычные переносы строк (не более 2 подряд).
	local s = string.gsub(raw, "\r\n", "\n")
	s = string.gsub(s, "\r", "\n")
	s = string.gsub(s, "[%z\1-\8\11\12\14-\31\127]", " ")
	s = string.gsub(s, "\n\n\n+", "\n\n")
	s = string.gsub(s, "[ \t]+", " ")
	s = string.gsub(s, " *\n *", "\n")
	s = string.gsub(s, "^%s+", "")
	s = string.gsub(s, "%s+$", "")

	local len = utf8.len(s)
	if not len then
		return nil, "INVALID_TEXT"
	end
	if len < MIN_TEXT_LEN then
		return nil, "TOO_SHORT"
	end
	if len > MAX_TEXT_LEN then
		return nil, "TOO_LONG"
	end
	-- Запрещаем сообщения, состоящие только из знаков препинания/символов.
	local withoutPunct = string.gsub(s, "[%p%s]+", "")
	if withoutPunct == "" then
		return nil, "TOO_SHORT"
	end
	return s, nil
end

local function filterSuggestionText(authorUserId, cleanText)
	local ok, filtered = pcall(function()
		local result = TextService:FilterStringAsync(cleanText, authorUserId, Enum.TextFilterContext.PublicChat)
		return result:GetNonChatStringForBroadcastAsync()
	end)
	if ok and typeof(filtered) == "string" and filtered ~= "" then
		return true, filtered
	end
	warn("[Suggestions] TextService filter failed:", tostring(filtered))
	return false, nil
end

-- ── Компактная модель борда Workspace.SuggestionsBoard ───────────────────────
local function makeBoardPart(parent, name, size, cframe, color, material, canCollide)
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = cframe
	part.Color = color
	part.Material = material or Enum.Material.SmoothPlastic
	part.Anchored = true
	part.CanCollide = (canCollide ~= false)
	part.CanTouch = true
	part.CanQuery = true
	part.CastShadow = true
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end

local function attachBoardHeaderBillboard(anchorPart)
	local bb = Instance.new("BillboardGui")
	bb.Name = "BoardHeaderBillboard"
	bb.Adornee = anchorPart
	bb.Size = UDim2.new(0, 210, 0, 40)
	bb.StudsOffset = Vector3.new(0, 1.25, 0)
	bb.AlwaysOnTop = false
	bb.MaxDistance = 30
	bb.LightInfluence = 0.25
	bb:SetAttribute("_LocSkipTree", true)
	bb.Parent = anchorPart

	local pill = Instance.new("Frame")
	pill.Name = "Pill"
	pill.Size = UDim2.new(1, 0, 1, 0)
	pill.BackgroundColor3 = Color3.fromRGB(16, 25, 40)
	pill.BackgroundTransparency = 0.16
	pill.BorderSizePixel = 0
	pill.Parent = bb

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(1, 0)
	corner.Parent = pill

	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(214, 174, 72)
	stroke.Thickness = 1.6
	stroke.Transparency = 0.35
	stroke.Parent = pill

	local lbl = Instance.new("TextLabel")
	lbl.Name = "TitleLabel"
	lbl.Size = UDim2.new(1, -18, 1, 0)
	lbl.Position = UDim2.new(0, 9, 0, 0)
	lbl.BackgroundTransparency = 1
	lbl.Font = Enum.Font.GothamBlack
	lbl.TextSize = 15
	lbl.TextColor3 = Color3.fromRGB(242, 208, 92)
	lbl.TextStrokeColor3 = Color3.fromRGB(10, 16, 28)
	lbl.TextStrokeTransparency = 0.45
	lbl.Text = "💡 ДАЙ ИДЕЮ!"
	lbl.Parent = pill

	return bb
end

local function attachBoardSurfaceGui(panelPart, face)
	local sg = Instance.new("SurfaceGui")
	sg.Name = (face == Enum.NormalId.Front) and "BoardGuiFront" or "BoardGuiBack"
	sg.Face = face
	sg.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	sg.PixelsPerStud = 75
	sg.LightInfluence = 0.38
	sg.MaxDistance = 45
	sg.AlwaysOnTop = false
	sg.ResetOnSpawn = false
	sg.Adornee = panelPart
	sg.Parent = panelPart

	-- Панель 7.2 × 5.0 стада × 75 px/stud = 540 × 375 px (крупный читаемый макет без засвета)
	local bg = Instance.new("Frame")
	bg.Name = "Card"
	bg.Size = UDim2.new(1, -24, 1, -24)
	bg.Position = UDim2.new(0, 12, 0, 12)
	bg.BackgroundColor3 = Color3.fromRGB(18, 27, 44)
	bg.BorderSizePixel = 0
	bg.Parent = sg

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 24)
	corner.Parent = bg

	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(204, 164, 68)
	stroke.Thickness = 4
	stroke.Transparency = 0.3
	stroke.Parent = bg

	local badge = Instance.new("Frame")
	badge.Name = "HeaderPill"
	badge.Size = UDim2.new(0.86, 0, 0, 78)
	badge.Position = UDim2.new(0.07, 0, 0, 24)
	badge.BackgroundColor3 = Color3.fromRGB(28, 43, 68)
	badge.BorderSizePixel = 0
	badge.Parent = bg

	local badgeCorner = Instance.new("UICorner")
	badgeCorner.CornerRadius = UDim.new(0, 18)
	badgeCorner.Parent = badge

	local title = Instance.new("TextLabel")
	title.Name = "TitleLabel"
	title.Size = UDim2.new(1, -20, 1, 0)
	title.Position = UDim2.new(0, 10, 0, 0)
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBlack
	title.TextSize = 40
	title.TextColor3 = Color3.fromRGB(242, 208, 92)
	title.Text = "💡 ДАЙ ИДЕЮ!"
	title.Parent = badge

	local subtitle = Instance.new("TextLabel")
	subtitle.Name = "SubtitleLabel"
	subtitle.Size = UDim2.new(0.88, 0, 0, 88)
	subtitle.Position = UDim2.new(0.06, 0, 0, 122)
	subtitle.BackgroundTransparency = 1
	subtitle.Font = Enum.Font.GothamBold
	subtitle.TextSize = 30
	subtitle.TextWrapped = true
	subtitle.TextColor3 = Color3.fromRGB(232, 240, 250)
	subtitle.Text = "Поделись идеей для обновления игры!"
	subtitle.Parent = bg

	local info = Instance.new("TextLabel")
	info.Name = "InfoLabel"
	info.Size = UDim2.new(0.9, 0, 0, 44)
	info.Position = UDim2.new(0.05, 0, 0, 214)
	info.BackgroundTransparency = 1
	info.Font = Enum.Font.GothamBold
	info.TextSize = 24
	info.TextColor3 = Color3.fromRGB(165, 224, 242)
	info.Text = "⏳ От 1 ч игры  •  1 раз в день"
	info.Parent = bg

	local cta = Instance.new("Frame")
	cta.Name = "CtaPill"
	cta.Size = UDim2.new(0.64, 0, 0, 58)
	cta.Position = UDim2.new(0.18, 0, 1, -76)
	cta.BackgroundColor3 = Color3.fromRGB(224, 152, 42)
	cta.BorderSizePixel = 0
	cta.Parent = bg

	local ctaCorner = Instance.new("UICorner")
	ctaCorner.CornerRadius = UDim.new(0, 16)
	ctaCorner.Parent = cta

	local ctaLbl = Instance.new("TextLabel")
	ctaLbl.Name = "CtaLabel"
	ctaLbl.Size = UDim2.new(1, -14, 1, 0)
	ctaLbl.Position = UDim2.new(0, 7, 0, 0)
	ctaLbl.BackgroundTransparency = 1
	ctaLbl.Font = Enum.Font.GothamBlack
	ctaLbl.TextSize = 27
	ctaLbl.TextColor3 = Color3.fromRGB(18, 22, 32)
	ctaLbl.Text = "[E] НАПИСАТЬ"
	ctaLbl.Parent = cta
end

local function makeBoardRayParams()
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local excludes = {}
	local old = Workspace:FindFirstChild(BOARD_NAME)
	if old then
		table.insert(excludes, old)
	end
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr.Character then
			table.insert(excludes, plr.Character)
		end
	end
	params.FilterDescendantsInstances = excludes
	params.IgnoreWater = true
	params.RespectCanCollide = true
	return params
end

local function resolveGroundedYAt(targetPos, params)
	params = params or makeBoardRayParams()

	-- Глубокий луч вниз (до 120 стадов) по центру и 4 углам основания,
	-- чтобы борд никогда не висел над снегом даже если точка Y взята с запасом вверх.
	local yawCF = CFrame.Angles(0, math.rad(BOARD_YAW_DEG), 0)
	local offsets = {
		Vector3.new(0, 0, 0),
		Vector3.new(-3.6, 0, -0.85),
		Vector3.new(3.6, 0, -0.85),
		Vector3.new(-3.6, 0, 0.85),
		Vector3.new(3.6, 0, 0.85),
	}

	local centerHit = Workspace:Raycast(targetPos + Vector3.new(0, 4, 0), Vector3.new(0, -120, 0), params)
	if centerHit then
		local bestY = centerHit.Position.Y
		local hitPart = centerHit.Instance and centerHit.Instance:GetFullName() or "Terrain"
		for i = 2, #offsets do
			local worldOff = yawCF:VectorToWorldSpace(offsets[i])
			local origin = targetPos + worldOff + Vector3.new(0, 4, 0)
			local h = Workspace:Raycast(origin, Vector3.new(0, -120, 0), params)
			if h and math.abs(h.Position.Y - centerHit.Position.Y) <= 2.5 and h.Position.Y < bestY then
				bestY = h.Position.Y
			end
		end
		return bestY, true, hitPart
	end

	return targetPos.Y, false, "none"
end

local function resolvePosAwayFromFence(baseTargetPos, baseFloorY, params)
	local yawCF = CFrame.Angles(0, math.rad(BOARD_YAW_DEG), 0)
	local lookDir = yawCF.LookVector -- Front (-Z при yaw=0)
	local backDir = -lookDir         -- Back  (+Z при yaw=0)

	-- Пускаем 3 параллельных луча по ширине доски (чтобы не пролететь между штакетинами забора).
	local function closestObstacleDist(dir)
		local bestDist, bestName = nil, nil
		for _, xOff in ipairs({ -2.2, 0, 2.2 }) do
			local off = yawCF:VectorToWorldSpace(Vector3.new(xOff, 0, 0))
			local origin = Vector3.new(baseTargetPos.X + off.X, baseFloorY + 2.2, baseTargetPos.Z + off.Z)
			local hit = Workspace:Raycast(origin, dir * 6, params)
			if hit then
				local d = (hit.Position - origin).Magnitude
				if not bestDist or d < bestDist then
					bestDist = d
					bestName = tostring(hit.Instance and hit.Instance.Name or "obstacle")
				end
			end
		end
		return bestDist, bestName
	end

	local distF, nameF = closestObstacleDist(lookDir)
	local distB, nameB = closestObstacleDist(backDir)
	local moveDir = backDir
	local fenceInfo = "по умолчанию (+Z)"
	if distF and (not distB or distF <= distB) then
		moveDir = backDir
		fenceInfo = "от '" .. tostring(nameF) .. "' (Front)"
	elseif distB then
		moveDir = lookDir
		fenceInfo = "от '" .. tostring(nameB) .. "' (Back)"
	end

	return baseTargetPos + moveDir * BOARD_FORWARD_OFFSET, fenceInfo
end

local function buildSuggestionsBoard()
	local existing = Workspace:FindFirstChild(BOARD_NAME)
	if existing then
		existing:Destroy()
	end

	local params = makeBoardRayParams()
	local baseFloorY = resolveGroundedYAt(BOARD_TARGET_POS, params)
	local shiftedPos, fenceInfo = resolvePosAwayFromFence(BOARD_TARGET_POS, baseFloorY, params)
	local floorY, groundedByRay, hitName = resolveGroundedYAt(shiftedPos, params)
	local baseCF = CFrame.new(shiftedPos.X, floorY, shiftedPos.Z)
		* CFrame.Angles(0, math.rad(BOARD_YAW_DEG), 0)

	local model = Instance.new("Model")
	model.Name = BOARD_NAME
	pcall(function()
		model.ModelStreamingMode = Enum.ModelStreamingMode.Persistent
	end)
	model:SetAttribute("TargetX", shiftedPos.X)
	model:SetAttribute("TargetY", BOARD_TARGET_POS.Y)
	model:SetAttribute("TargetZ", shiftedPos.Z)
	model:SetAttribute("GroundedY", floorY)
	model:SetAttribute("GroundedByRay", groundedByRay)

	local colSlate = Color3.fromRGB(26, 35, 52)
	local colTrim = Color3.fromRGB(48, 66, 94)    -- аккуратная матовая кайма (без неонового засвета)
	local colMetal = Color3.fromRGB(36, 50, 72)
	local colGold = Color3.fromRGB(198, 156, 56)  -- спокойное матовое золото
	local colBoardBg = Color3.fromRGB(16, 26, 44)

	-- Основание (дно слегка утоплено на 0.15 стада ниже floorY, чтобы не было щели над снегом)
	local plinth = makeBoardPart(
		model, "PlinthBase",
		Vector3.new(8.4, 0.65, 2.1),
		baseCF * CFrame.new(0, 0.175, 0),
		colSlate, Enum.Material.SmoothPlastic, true
	)
	makeBoardPart(
		model, "PlinthTrim",
		Vector3.new(8.62, 0.12, 2.28),
		baseCF * CFrame.new(0, 0.56, 0),
		colTrim, Enum.Material.Metal, false
	)

	-- Две прочные увеличенные стойки
	makeBoardPart(
		model, "PostLeft",
		Vector3.new(0.42, 7.6, 0.42),
		baseCF * CFrame.new(-3.78, 0.5 + 3.8, 0),
		colMetal, Enum.Material.Metal, true
	)
	makeBoardPart(
		model, "PostRight",
		Vector3.new(0.42, 7.6, 0.42),
		baseCF * CFrame.new(3.78, 0.5 + 3.8, 0),
		colMetal, Enum.Material.Metal, true
	)

	-- Золотые навершия стоек
	makeBoardPart(
		model, "CapLeft",
		Vector3.new(0.62, 0.34, 0.62),
		baseCF * CFrame.new(-3.78, 8.27, 0),
		colGold, Enum.Material.Metal, false
	)
	makeBoardPart(
		model, "CapRight",
		Vector3.new(0.62, 0.34, 0.62),
		baseCF * CFrame.new(3.78, 8.27, 0),
		colGold, Enum.Material.Metal, false
	)

	-- Перекладина, 4-сторонняя рамка и увеличенный корпус доски (7.2 × 5.0 стада)
	local boardCenterY = 5.35
	makeBoardPart(
		model, "FrameTop",
		Vector3.new(8.04, 0.26, 0.46),
		baseCF * CFrame.new(0, boardCenterY + 2.63, 0),
		colGold, Enum.Material.Metal, true
	)
	makeBoardPart(
		model, "FrameBottom",
		Vector3.new(8.04, 0.26, 0.46),
		baseCF * CFrame.new(0, boardCenterY - 2.63, 0),
		colGold, Enum.Material.Metal, true
	)
	makeBoardPart(
		model, "FrameLeft",
		Vector3.new(0.22, 5.26, 0.44),
		baseCF * CFrame.new(-3.64, boardCenterY, 0),
		colGold, Enum.Material.Metal, false
	)
	makeBoardPart(
		model, "FrameRight",
		Vector3.new(0.22, 5.26, 0.44),
		baseCF * CFrame.new(3.64, boardCenterY, 0),
		colGold, Enum.Material.Metal, false
	)

	local panel = makeBoardPart(
		model, "BoardPanel",
		Vector3.new(7.2, 5.0, 0.3),
		baseCF * CFrame.new(0, boardCenterY, 0),
		colBoardBg, Enum.Material.SmoothPlastic, true
	)

	-- Аккуратная декоративная планка сверху (БЕЗ Neon и БЕЗ PointLight — нет засвета!)
	local lampBar = makeBoardPart(
		model, "LampBar",
		Vector3.new(4.6, 0.14, 0.22),
		baseCF * CFrame.new(0, boardCenterY + 2.83, 0),
		colGold, Enum.Material.Metal, false
	)

	-- Компактная вывеска сверху («ДАЙ ИДЕЮ!», MaxDistance = 30 стадов)
	attachBoardHeaderBillboard(lampBar)

	-- Двусторонний SurfaceGui (читается с обеих сторон, MaxDistance = 45 стадов)
	attachBoardSurfaceGui(panel, Enum.NormalId.Front)
	attachBoardSurfaceGui(panel, Enum.NormalId.Back)

	-- Взаимодействие: ProximityPrompt [E] + ClickDetector
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "OpenSuggestionsPrompt"
	prompt.ActionText = "Написать идею"
	prompt.ObjectText = "Дай идею!"
	prompt.KeyboardKeyCode = Enum.KeyCode.E
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = 10
	prompt.RequiresLineOfSight = false
	prompt.Enabled = true
	prompt.Parent = panel

	local click = Instance.new("ClickDetector")
	click.Name = "OpenSuggestionsClick"
	click.MaxActivationDistance = 12
	click.Parent = panel

	local function openForPlayer(player)
		if not (typeof(player) == "Instance" and player:IsA("Player")) then
			return
		end
		local now = os.clock()
		if lastPromptAt[player.UserId] and (now - lastPromptAt[player.UserId]) < 0.5 then
			return
		end
		lastPromptAt[player.UserId] = now
		syncPlayerAttributes(player)
		SuggestionsNotify:FireClient(player, "OpenComposer")
	end

	prompt.Triggered:Connect(openForPlayer)
	click.MouseClick:Connect(openForPlayer)

	model.PrimaryPart = plinth
	model.Parent = Workspace

	print(string.format(
		"[Suggestions] Борд '%s' поставлен на (%.3f, %.3f, %.3f), сдвиг %.1f стада %s, опора='%s' (Raycast=%s, смещение Y=%+.2f)",
		BOARD_NAME, shiftedPos.X, floorY, shiftedPos.Z, BOARD_FORWARD_OFFSET, fenceInfo,
		hitName, tostring(groundedByRay), floorY - BOARD_TARGET_POS.Y
		))
	return model
end

-- ── Обработка RemoteFunction ─────────────────────────────────────────────────
SuggestionsRequest.OnServerInvoke = function(player, action, arg1, arg2)
	if not (typeof(player) == "Instance" and player:IsA("Player")) then
		return { ok = false, err = "BAD_PLAYER" }
	end
	if closingServer then
		return { ok = false, err = "SERVER_CLOSING" }
	end

	local uid = player.UserId
	if not profileLoaded[uid] then
		local waited = 0
		while not profileLoaded[uid] and waited < 6 do
			task.wait(0.1)
			waited += 0.1
		end
	end
	if not profiles[uid] then
		profiles[uid] = defaultProfile()
	end
	if not sessionStart[uid] then
		sessionStart[uid] = os.clock()
	end

	-- ── Статус для игрока (строго из памяти, 0 обращений к DataStore) ──
	if action == "GetStatus" then
		local nowClock = os.clock()
		if lastStatusReq[uid] and (nowClock - lastStatusReq[uid]) < STATUS_DEBOUNCE then
			return buildStatus(player)
		end
		lastStatusReq[uid] = nowClock
		syncPlayerAttributes(player)
		return buildStatus(player)
	end

	-- ── Отправка предложения ──
	if action == "Submit" then
		local nowClock = os.clock()
		local function noteBadAttempt()
			local st = badSubmitState[uid]
			if not st or (nowClock - st.windowStart) > BAD_SUBMIT_WINDOW_SEC then
				badSubmitState[uid] = { windowStart = nowClock, count = 1 }
			else
				st.count += 1
			end
		end

		local bst = badSubmitState[uid]
		if bst and (nowClock - bst.windowStart) <= BAD_SUBMIT_WINDOW_SEC and bst.count >= MAX_BAD_SUBMITS_PER_WIN then
			return { ok = false, err = "RATE_LIMITED", status = buildStatus(player) }
		end
		if submitInFlight[uid] then
			return { ok = false, err = "BUSY", status = buildStatus(player) }
		end
		if lastSubmitReq[uid] and (nowClock - lastSubmitReq[uid]) < SUBMIT_DEBOUNCE then
			noteBadAttempt()
			return { ok = false, err = "DEBOUNCE", status = buildStatus(player) }
		end
		lastSubmitReq[uid] = nowClock
		submitInFlight[uid] = true

		local function finish(res)
			submitInFlight[uid] = nil
			return res
		end

		local status = buildStatus(player)
		if status.playRemainingSeconds > 0 then
			noteBadAttempt()
			return finish({ ok = false, err = "NEED_PLAYTIME", status = status })
		end
		if status.cooldownRemainingSeconds > 0 then
			noteBadAttempt()
			return finish({ ok = false, err = "DAILY_LIMIT", status = status })
		end

		local cleanText, valErr = sanitizeInputText(arg1)
		if not cleanText then
			noteBadAttempt()
			return finish({ ok = false, err = valErr, status = status })
		end

		-- Обязательная серверная фильтрация мата / запрещённых слов (fail-closed!)
		local filterOk, filteredText = filterSuggestionText(uid, cleanText)
		if not filterOk or not filteredText then
			noteBadAttempt()
			return finish({ ok = false, err = "FILTER_FAILED", status = status })
		end

		local now = os.time()
		local dayUtc = utcDayString(now)
		local entry = {
			Id = HttpService:GenerateGUID(false),
			UserId = uid,
			Username = tostring(player.Name or ""),
			DisplayName = tostring(player.DisplayName or player.Name or ""),
			Text = filteredText,
			CreatedAt = now,
			ExpiresAt = now + SUGGESTION_TTL_SECONDS, -- автоудаление через 2 дня (172800с)
			DayUtc = dayUtc,
			Read = false,
			PlaySecondsAtSubmit = status.totalPlaySeconds,
		}

		local savedOk, newUnread = appendSuggestionToInbox(entry)
		if not savedOk then
			return finish({ ok = false, err = "SAVE_FAILED", status = status })
		end

		-- Фиксируем суточный лимит и сохраняем профиль в DataStore.
		local prof = profiles[uid]
		prof.LastSubmitAt = now
		prof.LastSubmitDayUtc = dayUtc
		prof.TotalPlaySeconds = status.totalPlaySeconds
		sessionStart[uid] = os.clock()
		syncPlayerAttributes(player)
		task.spawn(function()
			saveProfile(uid, true)
		end)

		broadcastUnreadToAdmins(newUnread)
		return finish({
			ok = true,
			status = buildStatus(player),
			entryId = entry.Id,
		})
	end

	-- ── Админ-действия (СТРОГО через AdminAuth / ADMIN_USER_IDS) ──
	if action == "AdminGetList" or action == "AdminMarkRead" or action == "AdminDelete" then
		if not isAdmin(player) then
			warnUnauthorizedSuggest(player, action)
			return { ok = false, err = "FORBIDDEN" }
		end
		local nowClock = os.clock()
		if lastAdminReq[uid] and (nowClock - lastAdminReq[uid]) < ADMIN_DEBOUNCE then
			return { ok = false, err = "DEBOUNCE" }
		end
		lastAdminReq[uid] = nowClock

		if action == "AdminGetList" then
			if arg1 ~= nil and typeof(arg1) ~= "boolean" then
				return { ok = false, err = "BAD_ARG" }
			end
			local list, ok = loadInboxFromStore(arg1 == true)
			if not ok then
				return { ok = false, err = "LOAD_FAILED" }
			end
			-- Возвращаем копию, отсортированную от новых к старым (просроченные >2д уже отфильтрованы).
			local now = os.time()
			local out = {}
			for i = #list, 1, -1 do
				local item = list[i]
				if entryExpiresAt(item) > now then
					table.insert(out, item)
				end
			end
			local unread = countUnread(out)
			cachedUnreadCount = unread
			player:SetAttribute("Suggest_UnreadCount", unread)
			return {
				ok = true,
				items = out,
				unreadCount = unread,
				totalCount = #out,
				maxCount = MAX_SUGGESTIONS,
				ttlSeconds = SUGGESTION_TTL_SECONDS,
			}
		elseif action == "AdminMarkRead" then
			local targetId = arg1
			if not isValidSuggestionId(targetId) or typeof(arg2) ~= "boolean" then
				return { ok = false, err = "BAD_ID" }
			end
			local readState = arg2
			local ok, changed, unread = mutateInbox(function(list)
				for _, item in ipairs(list) do
					if item.Id == targetId then
						if item.Read ~= readState then
							item.Read = readState
							return true
						end
						return false
					end
				end
				return false
			end)
			if not ok then
				return { ok = false, err = "SAVE_FAILED" }
			end
			if changed then
				logSuggestAdmin(player, action, string.format("id=%s read=%s", targetId, tostring(readState)))
			end
			broadcastUnreadToAdmins(unread)
			return { ok = true, changed = changed, unreadCount = unread }
		elseif action == "AdminDelete" then
			local targetId = arg1
			if not isValidSuggestionId(targetId) then
				return { ok = false, err = "BAD_ID" }
			end
			local ok, changed, unread = mutateInbox(function(list)
				for i = #list, 1, -1 do
					if list[i].Id == targetId then
						table.remove(list, i)
						return true
					end
				end
				return false
			end)
			if not ok then
				return { ok = false, err = "SAVE_FAILED" }
			end
			if changed then
				logSuggestAdmin(player, action, "id=" .. targetId)
			end
			broadcastUnreadToAdmins(unread)
			return { ok = true, changed = changed, unreadCount = unread }
		end
	end

	return { ok = false, err = "UNKNOWN_ACTION" }
end

-- ── Подключения игроков и жизненный цикл сервера ─────────────────────────────
local function onPlayerAdded(player)
	sessionStart[player.UserId] = os.clock()
	if isAdmin(player) then
		player:SetAttribute("Suggest_IsAdmin", true)
		player:SetAttribute("Suggest_UnreadCount", cachedUnreadCount)
	else
		player:SetAttribute("Suggest_IsAdmin", false)
		player:SetAttribute("Suggest_UnreadCount", nil)
	end
	task.spawn(loadProfile, player)
end

local function onPlayerRemoving(player)
	local uid = player.UserId
	if profiles[uid] and profileLoaded[uid] then
		profiles[uid].TotalPlaySeconds = getTotalPlaySeconds(uid)
		sessionStart[uid] = os.clock()
		saveProfile(uid, true)
	end
	profiles[uid] = nil
	sessionStart[uid] = nil
	profileLoaded[uid] = nil
	profileSaveOk[uid] = nil
	lastSaveAt[uid] = nil
	lastStatusReq[uid] = nil
	lastSubmitReq[uid] = nil
	badSubmitState[uid] = nil
	submitInFlight[uid] = nil
	lastAdminReq[uid] = nil
	adminWarnAt[uid] = nil
	lastPromptAt[uid] = nil
end

Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, plr in ipairs(Players:GetPlayers()) do
	task.spawn(onPlayerAdded, plr)
end

-- Синхронное гарантированное создание борда при старте сервера (с перехватом ошибок).
do
	local okBoard, errBoard = pcall(buildSuggestionsBoard)
	if not okBoard then
		warn("[Suggestions] Ошибка создания борда при старте:", tostring(errBoard))
	end
end

-- Страховка через 2с: если борд отсутствует или пол не успел прогрузиться на кадре 0 — пересобираем на поверхность.
task.delay(2, function()
	local existing = Workspace:FindFirstChild(BOARD_NAME)
	if not existing or existing:GetAttribute("GroundedByRay") ~= true then
		local okBoard, errBoard = pcall(buildSuggestionsBoard)
		if not okBoard then
			warn("[Suggestions] Ошибка повторного создания борда:", tostring(errBoard))
		end
	end
end)

-- Стартовая загрузка счётчика непрочитанных идей для админов (заодно чистит просроченные >2 дней).
task.spawn(function()
	loadInboxFromStore(true)
	broadcastUnreadToAdmins(cachedUnreadCount)
end)

-- Периодическая автоочистка предложений старше 2 дней (172800с).
-- Не делает НИ ОДНОГО запроса в DataStore, пока не наступит время истечения самой старой записи.
task.spawn(function()
	while not closingServer do
		task.wait(CLEANUP_INTERVAL)
		local now = os.time()
		if now >= nextExpiryAt then
			local ok, changed, unread = mutateInbox(function()
				return false
			end)
			if ok and changed then
				broadcastUnreadToAdmins(unread)
			end
		end
	end
end)

-- Периодическое обновление атрибутов времени (для UI).
task.spawn(function()
	while not closingServer do
		task.wait(ATTR_SYNC_INTERVAL)
		for _, plr in ipairs(Players:GetPlayers()) do
			syncPlayerAttributes(plr)
		end
	end
end)

-- Периодическое сохранение накопленного игрового времени.
task.spawn(function()
	while not closingServer do
		task.wait(AUTOSAVE_INTERVAL)
		for _, plr in ipairs(Players:GetPlayers()) do
			local uid = plr.UserId
			if profileLoaded[uid] and profileSaveOk[uid] then
				saveProfile(uid, false)
			end
		end
	end
end)

game:BindToClose(function()
	closingServer = true
	for _, plr in ipairs(Players:GetPlayers()) do
		local uid = plr.UserId
		if profiles[uid] and profileLoaded[uid] then
			profiles[uid].TotalPlaySeconds = getTotalPlaySeconds(uid)
			sessionStart[uid] = os.clock()
			pcall(saveProfile, uid, true)
		end
	end
end)
