--[[
	LiveEngagementServer.lua
	Тип: Script (серверный)
	Где лежит: ServerScriptService
	Назначение: движок вовлечения — ежедневные контракты + 7-дневный стрик, авто-ивенты
	по таймеру (LiveEventsConfig), глобальные бусты удачи/мутаций, сообщения и опросы
	на экране у всех, синхронизация между серверами через MessagingService,
	глобальная админ-панель (GlobalAdminRequest).
	Создаёт ремоуты: EngagementRequest (RF), EngagementNotify (RE), GlobalAdminRequest (RF),
	GlobalPollVoteEvent (RE).
	DataStore: CaseSimulator_Engagement_v1 (профиль контрактов), CaseSimulator_GlobalAdminState_v1 (глобальное состояние).
	Зависимости: ReplicatedStorage.LiveEventsConfig, ContractsConfig; ServerStorage.EngagementHook (создаёт CaseServer).
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local ServerStorage = game:GetService("ServerStorage")
local DataStoreService = game:GetService("DataStoreService")
local MessagingService = game:GetService("MessagingService")
local TextService = game:GetService("TextService")
local HttpService = game:GetService("HttpService")

-- [FIX 1] Раньше отсутствие конфига = вечный WaitForChild и молчащий движок
-- ивентов. Теперь в Output видно, какого именно модуля не хватает.
local function requireSharedModule(name)
	local mod = ReplicatedStorage:FindFirstChild(name)
	if not mod then
		error("[LiveEngagement] В ReplicatedStorage нет ModuleScript \"" .. name .. "\" — ивенты и контракты не могут стартовать.")
	end
	if not mod:IsA("ModuleScript") then
		error("[LiveEngagement] " .. mod:GetFullName() .. " должен быть ModuleScript")
	end
	return require(mod)
end

local LiveEventsConfig = requireSharedModule("LiveEventsConfig")
local ContractsConfig = requireSharedModule("ContractsConfig")

local EngagementStore = DataStoreService:GetDataStore("CaseSimulator_Engagement_v1")
local GlobalStateStore = DataStoreService:GetDataStore("CaseSimulator_GlobalAdminState_v1")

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

local TOPIC_ADMIN_EVENT = "CaseSim_GlobalAdmin_v1"
local TOPIC_VOTE_CAST = "CaseSim_GlobalVote_v1"

local function ensureRemote(name, className)
	local obj = ReplicatedStorage:FindFirstChild(name)
	if not obj then
		obj = Instance.new(className)
		obj.Name = name
		obj.Parent = ReplicatedStorage
	end
	return obj
end

local EngagementRequest = ensureRemote("EngagementRequest", "RemoteFunction")
local EngagementNotify = ensureRemote("EngagementNotify", "RemoteEvent")
local GlobalAdminRequest = ensureRemote("GlobalAdminRequest", "RemoteFunction")
local GlobalPollVoteEvent = ensureRemote("GlobalPollVoteEvent", "RemoteEvent")

local EngagementHook = ServerStorage:FindFirstChild("EngagementHook")
if not EngagementHook then
	EngagementHook = Instance.new("BindableEvent")
	EngagementHook.Name = "EngagementHook"
	EngagementHook.Parent = ServerStorage
end

local BASE_SERVER_LUCK = 1.05
local MAX_CURRENCY = 1000000000

local SAVE_DEBOUNCE = 2.0      -- коалесценция быстрых кликов/клеймов в одну запись
local SAVE_COOLDOWN = 10.0     -- минимум 10с между записями одного ключа User_<id> (лимит Roblox ~6с)
local MIN_FORCE_GAP = 6.2      -- пауза даже при force=true, чтобы SetAsync не попадал в очередь DataStore

local playerStates = {}
local playerLoaded = {}
local saveAllowed = {}
local dirtyUsers = {}
local saveInFlight = {}
local saveScheduled = {}
local saveQueued = {}
local stateVersion = {}
local lastSaveAt = {}
local requestAt = {}
local adminRequestAt = {}
local adminMutateAt = {} -- [SECURITY] кулдаун изменяющих админ-действий (публикации на все сервера)
local closingPlayers = false

local function markDirty(userId)
	stateVersion[userId] = (stateVersion[userId] or 0) + 1
	dirtyUsers[userId] = true
end

local function deepCloneTable(value)
	if typeof(value) ~= "table" then
		return value
	end
	local copy = {}
	for k, v in pairs(value) do
		copy[k] = deepCloneTable(v)
	end
	return copy
end

local function cloneEngagementState(src)
	return deepCloneTable(src)
end

local saveState

local activeEvent = nil
local nextEventAt = os.time() + 180
local warnedAt = 0 -- когда отправили предупреждение (0 = не отправляли)

local globalLuckBoost = { Multiplier = 1, EndsAt = 0 }
local globalMutationBoost = { Multiplier = 1, EndsAt = 0 }
local DEFAULT_MAX_OPEN_COUNT = 3
local HARD_MAX_OPEN_COUNT = 10
local DEFAULT_FAST_SPIN_MULTIPLIER = 3
local globalFastSpin = { SpeedMultiplier = 1, EndsAt = 0 }
local globalMaxOpenCount = DEFAULT_MAX_OPEN_COUNT
local activePoll = nil
local localVotedUsers = {}

local function isAdmin(player)
	if AdminAuth and AdminAuth.IsAdmin then
		return AdminAuth.IsAdmin(player)
	end
	return typeof(player) == "Instance"
		and player:IsA("Player")
		and typeof(player.UserId) == "number"
		and ADMIN_USER_IDS[player.UserId] == true
end

local function safeFiniteNum(value, minVal, maxVal, fallback)
	if AdminAuth and AdminAuth.CleanNumber then
		return AdminAuth.CleanNumber(value, minVal, maxVal, fallback)
	end
	local n = tonumber(value)
	if typeof(n) ~= "number" or n ~= n or n == math.huge or n == -math.huge then
		n = fallback
	end
	return math.clamp(n, minVal, maxVal)
end

local function safeFiniteInt(value, minVal, maxVal, fallback)
	return math.clamp(math.floor(safeFiniteNum(value, minVal, maxVal, fallback)), minVal, maxVal)
end

local function warnUnauthorizedGlobal(player, action)
	if AdminAuth and AdminAuth.WarnUnauthorized then
		AdminAuth.WarnUnauthorized("LiveEngagement", player, action)
		return
	end
	local uid = (typeof(player) == "Instance" and player:IsA("Player")) and player.UserId or 0
	local nowClock = os.clock()
	if adminWarnAt[uid] and (nowClock - adminWarnAt[uid]) < 30 then
		return
	end
	adminWarnAt[uid] = nowClock
	warn("[SECURITY][LiveEngagement] Отказ в доступе к GlobalAdminRequest:", uid, typeof(action) == "string" and string.sub(action, 1, 32) or typeof(action))
end

local function logGlobalAdmin(player, action, details)
	if AdminAuth and AdminAuth.LogAction then
		AdminAuth.LogAction("LiveEngagement", player, action, details)
	end
end

local function filterBroadcastText(authorUserId, rawText, maxLen)
	if typeof(rawText) ~= "string" then return "" end
	local clean = rawText:gsub("[%c]", " "):gsub("^%s+", ""):gsub("%s+$", "")
	if clean == "" then return "" end
	local limit = maxLen or 180
	local ulen = utf8.len(clean)
	if not ulen then return "" end
	if ulen > limit then
		local cut = utf8.offset(clean, limit + 1)
		if cut then
			clean = string.sub(clean, 1, cut - 1)
		end
	end
	local ok, filtered = pcall(function()
		local result = TextService:FilterStringAsync(clean, authorUserId, Enum.TextFilterContext.PublicChat)
		return result:GetNonChatStringForBroadcastAsync()
	end)
	if ok and typeof(filtered) == "string" and filtered ~= "" then
		return filtered
	end
	-- Fail-closed: не рассылаем неотфильтрованный текст при сбое TextService.
	warn("[SECURITY][LiveEngagement] Фильтр TextService не ответил — рассылка отклонена:", tostring(filtered))
	return ""
end

local function syncEventAttributes()
	local now = os.time()

	local luckMult = (globalLuckBoost.EndsAt > now) and (tonumber(globalLuckBoost.Multiplier) or 1) or 1
	if globalLuckBoost.EndsAt <= now then
		globalLuckBoost.Multiplier = 1
		globalLuckBoost.EndsAt = 0
	end
	ReplicatedStorage:SetAttribute("GlobalLuckBoost", luckMult)
	ReplicatedStorage:SetAttribute("GlobalLuckBoostEndsAt", globalLuckBoost.EndsAt)

	local mutMult = (globalMutationBoost.EndsAt > now) and (tonumber(globalMutationBoost.Multiplier) or 1) or 1
	if globalMutationBoost.EndsAt <= now then
		globalMutationBoost.Multiplier = 1
		globalMutationBoost.EndsAt = 0
	end
	-- [FIX 2] Ивент «Всплеск мутаций» усиливает шанс мутаций.
	-- Буст ивента (MutationMultiplier) перемножается с ручным админ-бустом,
	-- а в атрибуты уходит уже итоговое значение — его читают MutationService
	-- (реальный ролл) и HUD игрока (подпись «Шанс мутации»).
	local eventMutationMult = 1
	local eventMutationEndsAt = 0
	if activeEvent and (tonumber(activeEvent.EndsAt) or 0) > now then
		eventMutationMult = math.clamp(tonumber(activeEvent.MutationMultiplier) or 1, 1, 20)
		if eventMutationMult > 1 then
			eventMutationEndsAt = tonumber(activeEvent.EndsAt) or 0
		end
	end
	local combinedMutationMult = math.clamp(mutMult * eventMutationMult, 1, 100)
	local combinedMutationEndsAt = math.max(globalMutationBoost.EndsAt, eventMutationEndsAt)
	ReplicatedStorage:SetAttribute("AdminMutationBoost", mutMult)
	ReplicatedStorage:SetAttribute("AdminMutationBoostEndsAt", globalMutationBoost.EndsAt)
	ReplicatedStorage:SetAttribute("GlobalMutationBoost", combinedMutationMult)
	ReplicatedStorage:SetAttribute("GlobalMutationBoostEndsAt", combinedMutationEndsAt)

	if activeEvent and activeEvent.EndsAt > now then
		local eventLuck = tonumber(activeEvent.ServerLuckMultiplier) or BASE_SERVER_LUCK
		ReplicatedStorage:SetAttribute("ActiveLiveEventId", activeEvent.Id or "Custom")
		ReplicatedStorage:SetAttribute("ActiveLiveEventName", activeEvent.Name or "СОБЫТИЕ")
		ReplicatedStorage:SetAttribute("ActiveLiveEventDesc", activeEvent.Description or "")
		ReplicatedStorage:SetAttribute("ActiveLiveEventEndsAt", activeEvent.EndsAt)
		ReplicatedStorage:SetAttribute("ActiveCaseDiscount", activeEvent.CaseDiscount or 0)
		ReplicatedStorage:SetAttribute("ActiveClickMultiplier", activeEvent.ClickMultiplier or 1)
		ReplicatedStorage:SetAttribute("ServerLuckMultiplier", eventLuck * luckMult)
		-- [LIVE EVENTS] Новые бонусы ивентов (значения жёстко клампятся на
		-- сервере; потребители ещё раз проверяют их у себя):
		--   ActiveSellMultiplier            — «Северное сияние»: продажа дропа дороже.
		--   ActiveCrystalBonus              — «Кристальный дождь»: кристаллы за открытие.
		--   ActiveUpgradeDoubleStepChance   — «Чёрный рынок»: шанс двойного апгрейда.
		--   ActiveExtraDropChance           — «Счастливый дубль»: шанс бонусного скина.
		ReplicatedStorage:SetAttribute("ActiveSellMultiplier", math.clamp(tonumber(activeEvent.SellMultiplier) or 1, 1, 1.5))
		ReplicatedStorage:SetAttribute("ActiveCrystalBonus", math.clamp(math.floor(tonumber(activeEvent.CrystalBonusPerOpen) or 0), 0, 200))
		ReplicatedStorage:SetAttribute("ActiveUpgradeDoubleStepChance", math.clamp(tonumber(activeEvent.UpgradeDoubleStepChance) or 0, 0, 0.4))
		ReplicatedStorage:SetAttribute("ActiveExtraDropChance", math.clamp(tonumber(activeEvent.ExtraDropChance) or 0, 0, 0.3))
		-- Звук события для клиента (вход при позднем заходе): пустой ID =
		-- клиент подставит общий лёгкий фолбэк-гул.
		ReplicatedStorage:SetAttribute("ActiveLiveEventMusicId", typeof(activeEvent.EventMusicId) == "string" and activeEvent.EventMusicId or "")
		ReplicatedStorage:SetAttribute("ActiveLiveEventVolumeScale", math.clamp(tonumber(activeEvent.VolumeScale) or 1, 0.05, 2))
	else
		activeEvent = nil
		ReplicatedStorage:SetAttribute("ActiveLiveEventId", "")
		ReplicatedStorage:SetAttribute("ActiveLiveEventName", "")
		ReplicatedStorage:SetAttribute("ActiveLiveEventDesc", "")
		ReplicatedStorage:SetAttribute("ActiveLiveEventEndsAt", 0)
		ReplicatedStorage:SetAttribute("ActiveCaseDiscount", 0)
		ReplicatedStorage:SetAttribute("ActiveClickMultiplier", 1)
		ReplicatedStorage:SetAttribute("ServerLuckMultiplier", BASE_SERVER_LUCK * luckMult)
		ReplicatedStorage:SetAttribute("ActiveSellMultiplier", 1)
		ReplicatedStorage:SetAttribute("ActiveCrystalBonus", 0)
		ReplicatedStorage:SetAttribute("ActiveUpgradeDoubleStepChance", 0)
		ReplicatedStorage:SetAttribute("ActiveExtraDropChance", 0)
		ReplicatedStorage:SetAttribute("ActiveLiveEventMusicId", "")
		ReplicatedStorage:SetAttribute("ActiveLiveEventVolumeScale", 1)
	end

	local fastEndsAt = tonumber(globalFastSpin.EndsAt) or 0
	if fastEndsAt <= now then
		globalFastSpin = { SpeedMultiplier = 1, EndsAt = 0 }
		fastEndsAt = 0
	end
	local fastMult = (fastEndsAt > now) and math.clamp(tonumber(globalFastSpin.SpeedMultiplier) or DEFAULT_FAST_SPIN_MULTIPLIER, 1, 5) or 1
	ReplicatedStorage:SetAttribute("FastSpinEndsAt", fastEndsAt)
	ReplicatedStorage:SetAttribute("FastSpinMultiplier", fastMult)

	globalMaxOpenCount = math.clamp(math.floor(tonumber(globalMaxOpenCount) or DEFAULT_MAX_OPEN_COUNT), 1, HARD_MAX_OPEN_COUNT)
	ReplicatedStorage:SetAttribute("MaxCaseOpenCount", globalMaxOpenCount)

	ReplicatedStorage:SetAttribute("NextLiveEventAt", nextEventAt)
end

-- Гарантируем валидные значения атрибутов сразу при старте (до ответа DataStore)
ReplicatedStorage:SetAttribute("FastSpinEndsAt", 0)
ReplicatedStorage:SetAttribute("FastSpinMultiplier", 1)
ReplicatedStorage:SetAttribute("MaxCaseOpenCount", DEFAULT_MAX_OPEN_COUNT)

-- DataStore принимает ТОЛЬКО таблицы со строками/числами/булевыми.
-- Color3, Instance, Vector3 — падают с ошибкой
--   "Cannot store Dictionary in data store".
-- Поэтому каждый ивент сериализуем в «плоскую» таблицу и обратно.
local function encodeEvent(ev)
	if typeof(ev) ~= "table" then return nil end
	local out = {}
	for k, v in pairs(ev) do
		if typeof(v) == "Color3" then
			out[k] = { __color = true, R = v.R, G = v.G, B = v.B }
		elseif typeof(v) == "string" or typeof(v) == "number" or typeof(v) == "boolean" then
			out[k] = v
		elseif typeof(v) == "table" then
			-- вложенные таблицы (на будущее) — только простые значения
			local inner = {}
			local safe = true
			for k2, v2 in pairs(v) do
				if typeof(v2) == "string" or typeof(v2) == "number" or typeof(v2) == "boolean" then
					inner[k2] = v2
				else
					safe = false
					break
				end
			end
			if safe then out[k] = inner end
		end
		-- Color3Value/Instance/функции — молча отбрасываем
	end
	return out
end

local function decodeEvent(ev)
	if typeof(ev) ~= "table" then return nil end
	local out = {}
	for k, v in pairs(ev) do
		if typeof(v) == "table" and v.__color == true then
			out[k] = Color3.new(tonumber(v.R) or 1, tonumber(v.G) or 1, tonumber(v.B) or 1)
		else
			out[k] = v
		end
	end
	return out
end

-- Кэш, debounce, кулдаун записи (>=8с на ключ CurrentGlobalState) и защита от дублей.
-- В Roblox на один ключ DataStore действует жёсткий лимит ~1 запись в 6 секунд;
-- запас в 8с + батчинг 2с полностью исключают переполнение очереди.
local GLOBAL_STATE_KEY = "CurrentGlobalState"
local GLOBAL_STATE_MIN_WRITE_INTERVAL = 8.0
local GLOBAL_STATE_DEBOUNCE_DELAY = 2.0
local GLOBAL_STATE_LOAD_RETRIES = 3

local globalStateLoaded = false
local globalStateDirty = false
local globalStateSaving = false
local globalStateSaveScheduled = false
local globalStateClosing = false
local lastGlobalStateWriteAt = -1000
local lastPersistedSignature = nil

local function buildGlobalStateSnapshot()
	return {
		ActiveEvent = encodeEvent(activeEvent),
		NextEventAt = nextEventAt,
		GlobalLuckBoost = encodeEvent(globalLuckBoost),
		GlobalMutationBoost = encodeEvent(globalMutationBoost),
		GlobalFastSpin = encodeEvent(globalFastSpin),
		GlobalMaxOpenCount = math.clamp(math.floor(tonumber(globalMaxOpenCount) or DEFAULT_MAX_OPEN_COUNT), 1, HARD_MAX_OPEN_COUNT),
		ActivePoll = encodeEvent(activePoll),
	}
end

local function computeGlobalStateSignature(snapshot)
	local ok, encoded = pcall(function()
		return HttpService:JSONEncode(snapshot)
	end)
	return ok and encoded or nil
end

local schedulePersistGlobalState

local function flushGlobalStateNow(force)
	if globalStateSaving then return false end
	if not force and not globalStateDirty then return false end

	if not force then
		local elapsed = os.clock() - lastGlobalStateWriteAt
		if elapsed < GLOBAL_STATE_MIN_WRITE_INTERVAL then
			if schedulePersistGlobalState then
				schedulePersistGlobalState()
			end
			return false
		end
	end

	local snapshot = buildGlobalStateSnapshot()
	local sig = computeGlobalStateSignature(snapshot)
	if sig and sig == lastPersistedSignature then
		globalStateDirty = false
		return false
	end

	globalStateSaving = true
	globalStateDirty = false
	lastGlobalStateWriteAt = os.clock()

	local ok, err = pcall(function()
		GlobalStateStore:SetAsync(GLOBAL_STATE_KEY, snapshot)
	end)
	globalStateSaving = false

	if ok then
		lastPersistedSignature = sig
	else
		warn("[LiveEngagement] не удалось сохранить глобальное состояние: " .. tostring(err))
		globalStateDirty = true
		if not globalStateClosing and schedulePersistGlobalState then
			schedulePersistGlobalState()
		end
		return false
	end

	if globalStateDirty and not globalStateClosing and schedulePersistGlobalState then
		schedulePersistGlobalState()
	end
	return true
end

schedulePersistGlobalState = function()
	globalStateDirty = true
	if globalStateSaveScheduled or globalStateClosing then
		return
	end
	globalStateSaveScheduled = true

	task.spawn(function()
		local elapsed = os.clock() - lastGlobalStateWriteAt
		local cooldownWait = math.max(0, GLOBAL_STATE_MIN_WRITE_INTERVAL - elapsed)
		local waitTime = math.max(GLOBAL_STATE_DEBOUNCE_DELAY, cooldownWait)
		task.wait(waitTime)
		globalStateSaveScheduled = false
		if not globalStateClosing then
			flushGlobalStateNow(false)
		end
	end)
end

local function loadGlobalStateOnBoot()
	local ok, data = false, nil
	for attempt = 1, GLOBAL_STATE_LOAD_RETRIES do
		ok, data = pcall(function()
			return GlobalStateStore:GetAsync(GLOBAL_STATE_KEY)
		end)
		if ok then
			break
		end
		if attempt < GLOBAL_STATE_LOAD_RETRIES then
			task.wait(attempt * 2)
		end
	end
	if ok and typeof(data) == "table" then
		local now = os.time()
		if typeof(data.ActiveEvent) == "table" and (tonumber(data.ActiveEvent.EndsAt) or 0) > now then
			activeEvent = decodeEvent(data.ActiveEvent)
		end
		if tonumber(data.NextEventAt) and data.NextEventAt > now then
			nextEventAt = data.NextEventAt
		end
		if typeof(data.GlobalLuckBoost) == "table" and (tonumber(data.GlobalLuckBoost.EndsAt) or 0) > now then
			globalLuckBoost = decodeEvent(data.GlobalLuckBoost)
		end
		if typeof(data.GlobalMutationBoost) == "table" and (tonumber(data.GlobalMutationBoost.EndsAt) or 0) > now then
			globalMutationBoost = decodeEvent(data.GlobalMutationBoost)
		end
		if typeof(data.GlobalFastSpin) == "table" and (tonumber(data.GlobalFastSpin.EndsAt) or 0) > now then
			local fs = decodeEvent(data.GlobalFastSpin)
			globalFastSpin = {
				SpeedMultiplier = math.clamp(tonumber(fs.SpeedMultiplier) or DEFAULT_FAST_SPIN_MULTIPLIER, 1, 5),
				EndsAt = math.floor(tonumber(fs.EndsAt) or 0),
			}
		end
		if tonumber(data.GlobalMaxOpenCount) then
			globalMaxOpenCount = math.clamp(math.floor(tonumber(data.GlobalMaxOpenCount)), 1, HARD_MAX_OPEN_COUNT)
		end
		if typeof(data.ActivePoll) == "table" and (tonumber(data.ActivePoll.EndsAt) or 0) > now then
			activePoll = decodeEvent(data.ActivePoll)
		end
		lastPersistedSignature = computeGlobalStateSignature(buildGlobalStateSnapshot())
	elseif not ok then
		warn("[LiveEngagement] не удалось загрузить глобальное состояние при старте: " .. tostring(data))
	end
	globalStateLoaded = true
	syncEventAttributes()
end

game:BindToClose(function()
	globalStateClosing = true
	closingPlayers = true

	local remainingPlayers = 0
	for _, p in ipairs(Players:GetPlayers()) do
		local uid = p.UserId
		if (dirtyUsers[uid] or saveInFlight[uid]) and playerStates[uid] and playerLoaded[uid] and saveAllowed[uid] then
			remainingPlayers += 1
			task.spawn(function()
				if dirtyUsers[uid] then
					saveState(p, true)
				elseif saveInFlight[uid] then
					local ws = os.clock()
					while saveInFlight[uid] and (os.clock() - ws) < 12 do
						task.wait(0.05)
					end
					if dirtyUsers[uid] then
						saveState(p, true)
					end
				end
				remainingPlayers -= 1
			end)
		end
	end

	local waitStart = os.clock()
	while globalStateSaving and (os.clock() - waitStart) < 5 do
		task.wait(0.1)
	end
	if globalStateDirty then
		flushGlobalStateNow(true)
	end

	local closeStart = os.clock()
	while remainingPlayers > 0 and (os.clock() - closeStart) < 25 do
		task.wait(0.05)
	end
end)

local function applyIncomingAdminPacket(packet)
	if typeof(packet) ~= "table" then return end
	local kind = packet.Kind

	if kind == "SetEvent" and typeof(packet.Event) == "table" then
		-- админские пресеты могут не содержать AccentColor — берём из конфига
		if not packet.Event.AccentColor and packet.Event.Id then
			local spec = LiveEventsConfig.GetById(packet.Event.Id)
			if spec and spec.AccentColor then
				packet.Event.AccentColor = spec.AccentColor
			end
		end
		if not packet.Event.AccentColor then
			packet.Event.AccentColor = Color3.fromRGB(255, 210, 65)
		end
		activeEvent = packet.Event
		nextEventAt = activeEvent.EndsAt + LiveEventsConfig.EventIntervalSeconds
		syncEventAttributes()
		EngagementNotify:FireAllClients("EventStarted", activeEvent)

	elseif kind == "ExtendEvent" then
		local addSeconds = math.max(10, math.floor(tonumber(packet.AddSeconds) or 0))
		if activeEvent and activeEvent.EndsAt > os.time() then
			activeEvent.EndsAt += addSeconds
			nextEventAt = activeEvent.EndsAt + LiveEventsConfig.EventIntervalSeconds
			syncEventAttributes()
			EngagementNotify:FireAllClients("EventExtended", activeEvent)
		end

	elseif kind == "StopEvent" then
		activeEvent = nil
		nextEventAt = os.time() + LiveEventsConfig.EventIntervalSeconds
		syncEventAttributes()
		EngagementNotify:FireAllClients("EventEnded")

	elseif kind == "SetLuckBoost" then
		globalLuckBoost = {
			Multiplier = tonumber(packet.Multiplier) or 1,
			EndsAt = tonumber(packet.EndsAt) or 0,
		}
		syncEventAttributes()
		EngagementNotify:FireAllClients("Announcement", {
			Title = "🍀 ГЛОБАЛЬНАЯ УДАЧА ×" .. tostring(globalLuckBoost.Multiplier),
			Text = "Создатель включил буст удачи для всех игроков!",
			Duration = 8,
		})

	elseif kind == "SetMutationBoost" then
		globalMutationBoost = {
			Multiplier = tonumber(packet.Multiplier) or 1,
			EndsAt = tonumber(packet.EndsAt) or 0,
		}
		syncEventAttributes()
		EngagementNotify:FireAllClients("Announcement", {
			Title = "⚡ БУСТ МУТАЦИЙ ×" .. tostring(globalMutationBoost.Multiplier),
			Text = "Шанс на мутации увеличен на всех серверах!",
			Duration = 8,
		})

	elseif kind == "SetFastSpin" then
		local endsAt = math.floor(tonumber(packet.EndsAt) or 0)
		local speed = math.clamp(tonumber(packet.SpeedMultiplier) or DEFAULT_FAST_SPIN_MULTIPLIER, 1, 5)
		if endsAt <= os.time() or speed <= 1 then
			globalFastSpin = { SpeedMultiplier = 1, EndsAt = 0 }
		else
			globalFastSpin = { SpeedMultiplier = speed, EndsAt = endsAt }
		end
		syncEventAttributes()
		if globalFastSpin.EndsAt > os.time() then
			local secsLeft = globalFastSpin.EndsAt - os.time()
			local durStr = secsLeft >= 60 and string.format("%dм %02dс", math.floor(secsLeft / 60), secsLeft % 60) or string.format("%dс", secsLeft)
			EngagementNotify:FireAllClients("Announcement", {
				Title = string.format("⚡ БЫСТРЫЙ ПРОКРУТ ×%.1f", globalFastSpin.SpeedMultiplier):gsub("%.0", ""),
				Text = "Админ ускорил прокрутку кейсов для всех на " .. durStr .. "!",
				Duration = 7,
			})
		end

	elseif kind == "SetMaxOpenCount" then
		globalMaxOpenCount = math.clamp(math.floor(tonumber(packet.MaxOpenCount) or DEFAULT_MAX_OPEN_COUNT), 1, HARD_MAX_OPEN_COUNT)
		syncEventAttributes()
		EngagementNotify:FireAllClients("Announcement", {
			Title = "🎰 ЛИМИТ ОТКРЫТИЯ: ДО ×" .. tostring(globalMaxOpenCount),
			Text = "Теперь за одно открытие можно крутить до " .. tostring(globalMaxOpenCount) .. " кейсов!",
			Duration = 7,
		})

	elseif kind == "Announcement" and typeof(packet.Announcement) == "table" then
		EngagementNotify:FireAllClients("Announcement", packet.Announcement)

	elseif kind == "StartPoll" and typeof(packet.Poll) == "table" then
		activePoll = packet.Poll
		localVotedUsers[activePoll.Id] = {}
		EngagementNotify:FireAllClients("PollStarted", activePoll)

	elseif kind == "ClosePoll" then
		if activePoll then
			EngagementNotify:FireAllClients("PollEnded", activePoll)
			activePoll = nil
		end
	end
end

local function publishGlobalAdminPacket(packet)
	applyIncomingAdminPacket(packet)
	-- Временные сообщения на экран (Announcement) не хранятся в CurrentGlobalState
	if typeof(packet) == "table" and packet.Kind ~= "Announcement" then
		schedulePersistGlobalState()
	end
	pcall(function()
		MessagingService:PublishAsync(TOPIC_ADMIN_EVENT, packet)
	end)
end

pcall(function()
	MessagingService:SubscribeAsync(TOPIC_ADMIN_EVENT, function(message)
		if typeof(message) == "table" and typeof(message.Data) == "table" then
			applyIncomingAdminPacket(message.Data)
		end
	end)
end)

pcall(function()
	MessagingService:SubscribeAsync(TOPIC_VOTE_CAST, function(message)
		local data = typeof(message) == "table" and message.Data
		if typeof(data) ~= "table" or not activePoll then return end
		if data.PollId ~= activePoll.Id then return end
		local idx = math.floor(tonumber(data.OptionIndex) or 0)
		if idx >= 1 and idx <= #(activePoll.Options or {}) then
			activePoll.Votes[idx] = (tonumber(activePoll.Votes[idx]) or 0) + 1
			EngagementNotify:FireAllClients("PollUpdated", activePoll)
		end
	end)
end)

local function startAutoLiveEvent()
	local spec = LiveEventsConfig.Events[math.random(1, #LiveEventsConfig.Events)]
	local now = os.time()
	local ev = {
		Id = spec.Id,
		Name = spec.Name,
		Description = spec.Description,
		-- AccentColor нужен КЛИЕНТУ: по нему красится заставка «ИВЕНТ НАЧАЛСЯ»
		-- и подбирается палитра мир-эффекта (ночь/клеверы/аномалия).
		AccentColor = spec.AccentColor,
		EndsAt = now + (spec.Duration or LiveEventsConfig.DefaultDurationSeconds),
		Duration = spec.Duration or LiveEventsConfig.DefaultDurationSeconds,
		ServerLuckMultiplier = spec.ServerLuckMultiplier or BASE_SERVER_LUCK,
		MutationMultiplier = tonumber(spec.MutationMultiplier) or 1,
		CaseDiscount = spec.CaseDiscount or 0,
		ClickMultiplier = spec.ClickMultiplier or 1,
		-- [LIVE EVENTS] Бонусные поля новых ивентов (плоские числа —
		-- переживают DataStore и публикацию на все сервера).
		SellMultiplier = tonumber(spec.SellMultiplier) or 1,
		CrystalBonusPerOpen = tonumber(spec.CrystalBonusPerOpen) or 0,
		UpgradeDoubleStepChance = tonumber(spec.UpgradeDoubleStepChance) or 0,
		ExtraDropChance = tonumber(spec.ExtraDropChance) or 0,
		-- [LIVE EVENTS] Звук события: фон и старт (пустой ID = фолбэк на клиенте).
		EventMusicId = typeof(spec.EventMusicId) == "string" and spec.EventMusicId or "",
		StartSfxId = typeof(spec.StartSfxId) == "string" and spec.StartSfxId or "",
		VolumeScale = math.clamp(tonumber(spec.VolumeScale) or 1, 0.05, 2),
	}
	activeEvent = ev
	nextEventAt = ev.EndsAt + LiveEventsConfig.EventIntervalSeconds
	syncEventAttributes()
	EngagementNotify:FireAllClients("EventStarted", ev)
end

task.spawn(function()
	loadGlobalStateOnBoot()
	while true do
		task.wait(1)
		local now = os.time()
		local dirtyAttrs = false

		if activeEvent and now >= activeEvent.EndsAt then
			activeEvent = nil
			dirtyAttrs = true
			EngagementNotify:FireAllClients("EventEnded")
		elseif not activeEvent and now >= nextEventAt then
			startAutoLiveEvent()
			warnedAt = 0
		elseif not activeEvent and nextEventAt - now <= 10 and nextEventAt - now > 0
			and warnedAt ~= nextEventAt then
			-- ─── ПРЕДУПРЕЖДЕНИЕ ЗА 10 СЕКУНД ───────────────────────────────
			-- Клиент успевает подготовиться: показать «на горизонте событие»
			-- и проиграть короткий звук-намёк (не объявление).
			warnedAt = nextEventAt
			EngagementNotify:FireAllClients("EventIncoming", 10)
		end

		if globalLuckBoost.EndsAt > 0 and now >= globalLuckBoost.EndsAt then
			globalLuckBoost = { Multiplier = 1, EndsAt = 0 }
			dirtyAttrs = true
		end

		if globalMutationBoost.EndsAt > 0 and now >= globalMutationBoost.EndsAt then
			globalMutationBoost = { Multiplier = 1, EndsAt = 0 }
			dirtyAttrs = true
		end

		if globalFastSpin.EndsAt > 0 and now >= globalFastSpin.EndsAt then
			globalFastSpin = { SpeedMultiplier = 1, EndsAt = 0 }
			dirtyAttrs = true
			schedulePersistGlobalState()
		end

		if activePoll and now >= (tonumber(activePoll.EndsAt) or 0) then
			EngagementNotify:FireAllClients("PollEnded", activePoll)
			activePoll = nil
			schedulePersistGlobalState()
		end

		if dirtyAttrs then
			syncEventAttributes()
		end
	end
end)

GlobalPollVoteEvent.OnServerEvent:Connect(function(player, pollId, optionIndex)
	if not activePoll or os.time() >= (tonumber(activePoll.EndsAt) or 0) then return end
	if typeof(pollId) ~= "string" or pollId ~= activePoll.Id then return end
	local idx = math.floor(tonumber(optionIndex) or 0)
	if idx < 1 or idx > #(activePoll.Options or {}) then return end

	localVotedUsers[pollId] = localVotedUsers[pollId] or {}
	if localVotedUsers[pollId][player.UserId] then return end
	localVotedUsers[pollId][player.UserId] = idx

	pcall(function()
		MessagingService:PublishAsync(TOPIC_VOTE_CAST, {
			PollId = pollId,
			OptionIndex = idx,
		})
	end)
end)

local function getDayKey(timestamp)
	return math.floor((timestamp or os.time()) / 86400)
end

local function getSecondsUntilNextDay(timestamp)
	local now = timestamp or os.time()
	local nextDayStart = (math.floor(now / 86400) + 1) * 86400
	return math.max(0, nextDayStart - now)
end

local function getStats(player)
	local ls = player:FindFirstChild("leaderstats")
	if not ls then return nil, nil end
	return ls:FindFirstChild("Money"), ls:FindFirstChild("Crystals")
end

-- Мягкое масштабирование наград под текущий баланс игрока, чтобы контракты были актуальны в любой стадии
local function computeScaledReward(player, baseMoney, baseCrystals)
	local moneyVal = 0
	local ls = player:FindFirstChild("leaderstats")
	local moneyStat = ls and ls:FindFirstChild("Money")
	if moneyStat and typeof(moneyStat.Value) == "number" then
		moneyVal = math.max(0, moneyStat.Value)
	end

	local scale = 1
	if moneyVal >= 2500000 then
		scale = 18
	elseif moneyVal >= 500000 then
		scale = 8
	elseif moneyVal >= 100000 then
		scale = 4
	elseif moneyVal >= 20000 then
		scale = 2
	end

	local outMoney = math.min(MAX_CURRENCY, math.floor((tonumber(baseMoney) or 0) * scale + 0.5))
	local outCrystals = math.min(MAX_CURRENCY, math.floor((tonumber(baseCrystals) or 0) * (1 + (scale - 1) * 0.25) + 0.5))
	return outMoney, outCrystals
end

local function fmtNum(n)
	local s = tostring(math.floor(tonumber(n) or 0))
	local spaced = s:reverse():gsub("(%d%d%d)", "%1 "):reverse()
	return (spaced:gsub("^%s+", ""))
end

local function contractDifficulty(id)
	local spec = ContractsConfig.GetContractById(id)
	return spec and spec.Difficulty or nil
end

-- Выбор контракта нужной сложности: сначала с другим GoalType, чем уже взятые на сегодня.
local function pickContractSpec(rng, difficulty, excludeIds, excludeGoals)
	local preferred, fallback = {}, {}
	for _, spec in ipairs(ContractsConfig.ContractPool) do
		if spec.Difficulty == difficulty and not excludeIds[spec.Id] then
			table.insert(fallback, spec)
			if not excludeGoals[spec.GoalType] then
				table.insert(preferred, spec)
			end
		end
	end
	local list = #preferred > 0 and preferred or fallback
	if #list == 0 then return nil end
	return list[rng:NextInteger(1, #list)]
end

local function fillContracts(rng, contracts, wantedDifficulties)
	local usedIds, usedGoals = {}, {}
	for _, entry in ipairs(contracts) do
		usedIds[entry.Id] = true
		local spec = ContractsConfig.GetContractById(entry.Id)
		if spec then usedGoals[spec.GoalType] = true end
	end
	for _, difficulty in ipairs(wantedDifficulties) do
		local spec = pickContractSpec(rng, difficulty, usedIds, usedGoals)
		if spec then
			usedIds[spec.Id] = true
			usedGoals[spec.GoalType] = true
			table.insert(contracts, { Id = spec.Id, Progress = 0, Claimed = false })
		end
	end
end

local function pickDailyContracts(seed)
	local rng = Random.new(seed)
	local chosen = {}
	fillContracts(rng, chosen, ContractsConfig.DailySlots)
	return chosen
end

-- Если у игрока на сегодня меньше контрактов, чем положено (например, после обновления) — докидываем недостающие.
local function topUpContracts(userId, state)
	local slots = ContractsConfig.DailySlots
	local before = #state.Contracts
	if before >= #slots then return false end
	local wanted = table.clone(slots)
	for _, entry in ipairs(state.Contracts) do
		local difficulty = contractDifficulty(entry.Id)
		local idx = difficulty and table.find(wanted, difficulty)
		if idx then table.remove(wanted, idx) end
	end
	while #wanted > (#slots - before) do
		table.remove(wanted)
	end
	local rng = Random.new(userId + (tonumber(state.DayKey) or 0) * 997 + before * 31)
	fillContracts(rng, state.Contracts, wanted)
	return #state.Contracts ~= before
end

local function makeDefaultState(userId)
	local dayKey = getDayKey()
	return {
		DayKey = dayKey,
		StreakDay = 1,
		StreakClaimedToday = false,
		AllClearClaimed = false,
		LastLoginDay = dayKey,
		Contracts = pickDailyContracts(userId + dayKey * 997),
	}
end

local function ensureDayFresh(userId, state)
	local today = getDayKey()
	if state.DayKey ~= today then
		local diff = today - (tonumber(state.LastLoginDay) or today)
		if diff == 1 then
			state.StreakDay = ((tonumber(state.StreakDay) or 1) % #ContractsConfig.StreakRewards) + 1
		elseif diff > 1 then
			state.StreakDay = 1
		end
		state.DayKey = today
		state.LastLoginDay = today
		state.StreakClaimedToday = false
		state.AllClearClaimed = false
		state.Contracts = pickDailyContracts(userId + today * 997)
		if playerLoaded[userId] then
			markDirty(userId)
		end
		return true
	end
	if typeof(state.Contracts) == "table" and topUpContracts(userId, state) then
		if playerLoaded[userId] then
			markDirty(userId)
		end
		return true
	end
	return false
end

local function buildSnapshot(player)
	local userId = player.UserId
	local state = playerStates[userId]
	if not state then return { Success = false, Message = "Загрузка заданий..." } end
	ensureDayFresh(userId, state)

	local dayNum = tonumber(state.StreakDay) or 1
	local baseStreak = ContractsConfig.StreakRewards[dayNum] or ContractsConfig.StreakRewards[1]
	local sMoney, sCrystals = computeScaledReward(player, baseStreak.Money or 0, baseStreak.Crystals or 0)

	local streakPreview = {}
	for index, reward in ipairs(ContractsConfig.StreakRewards) do
		local pMoney, pCrystals = computeScaledReward(player, reward.Money or 0, reward.Crystals or 0)
		streakPreview[index] = { Money = pMoney, Crystals = pCrystals }
	end

	local contractsView = {}
	local claimedCount = 0
	for _, entry in ipairs(state.Contracts) do
		local spec = ContractsConfig.GetContractById(entry.Id)
		if spec then
			local rMoney, rCrystals = computeScaledReward(player, spec.RewardMoney or 0, spec.RewardCrystals or 0)
			local claimed = entry.Claimed == true
			if claimed then claimedCount += 1 end
			local progress = math.min(entry.Progress, spec.Target)
			table.insert(contractsView, {
				Id = spec.Id,
				Title = spec.Title,
				Description = spec.Description,
				GoalType = spec.GoalType,
				Difficulty = spec.Difficulty or "Medium",
				Progress = progress,
				Target = spec.Target,
				Claimed = claimed,
				RewardMoney = rMoney,
				RewardCrystals = rCrystals,
				CanReroll = (not claimed) and progress < spec.Target and entry.Rerolled ~= true,
			})
		end
	end

	local bonus = ContractsConfig.AllClearBonus or {}
	local bMoney, bCrystals = computeScaledReward(player, bonus.Money or 0, bonus.Crystals or 0)
	local totalContracts = #contractsView
	local allClearClaimed = state.AllClearClaimed == true

	return {
		Success = true,
		DayKey = state.DayKey,
		SecondsToNextDay = getSecondsUntilNextDay(),
		StreakDay = dayNum,
		StreakClaimedToday = state.StreakClaimedToday == true,
		StreakRewardMoney = sMoney,
		StreakRewardCrystals = sCrystals,
		StreakPreview = streakPreview,
		Contracts = contractsView,
		RerollCost = ContractsConfig.RerollCost or 10,
		AllClear = {
			Money = bMoney,
			Crystals = bCrystals,
			Total = totalContracts,
			Done = claimedCount,
			Claimed = allClearClaimed,
			Ready = totalContracts > 0 and claimedCount >= totalContracts and not allClearClaimed,
		},
		ActivePoll = activePoll,
	}
end

local function scheduleSave(player, delaySec)
	if not player or closingPlayers then return end
	local userId = player.UserId
	if not playerLoaded[userId] or not saveAllowed[userId] then return end
	if saveScheduled[userId] or saveInFlight[userId] then return end
	local since = os.clock() - (lastSaveAt[userId] or -math.huge)
	local baseDelay = delaySec or SAVE_DEBOUNCE
	local waitFor = math.max(baseDelay, SAVE_COOLDOWN - since + 0.25)
	saveScheduled[userId] = true
	task.delay(waitFor, function()
		saveScheduled[userId] = nil
		if player.Parent ~= Players then return end
		if dirtyUsers[userId] and playerStates[userId] and playerLoaded[userId] and saveAllowed[userId] then
			saveState(player, false)
		end
	end)
end

saveState = function(player, force)
	local userId = player.UserId
	if not playerLoaded[userId] or not saveAllowed[userId] or not playerStates[userId] then return false end
	if not dirtyUsers[userId] then return true end

	-- Не допускаем две параллельные записи одного ключа User_<id>
	if saveInFlight[userId] then
		if force then
			local waitStart = os.clock()
			while saveInFlight[userId] and (os.clock() - waitStart) < 12 do
				task.wait(0.05)
			end
			if not dirtyUsers[userId] or not playerStates[userId] then
				return not dirtyUsers[userId]
			end
		else
			saveQueued[userId] = true
			return false
		end
	end

	local since = os.clock() - (lastSaveAt[userId] or -math.huge)
	if not force and since < SAVE_COOLDOWN then
		scheduleSave(player, SAVE_COOLDOWN - since + 0.25)
		return false
	end

	saveInFlight[userId] = true
	if force and since < MIN_FORCE_GAP then
		-- Выдерживаем минимальный интервал Roblox (~6с на ключ), удерживая saveInFlight,
		-- чтобы PlayerRemoving / BindToClose / быстрые действия не ставили запрос в очередь
		task.wait(MIN_FORCE_GAP - since)
	end

	local state = playerStates[userId]
	if not state or not dirtyUsers[userId] then
		saveInFlight[userId] = nil
		return not dirtyUsers[userId]
	end

	local targetVersion = stateVersion[userId] or 0
	local payload = cloneEngagementState(state)
	local ok, err = pcall(function()
		EngagementStore:SetAsync("User_" .. tostring(userId), payload)
	end)
	lastSaveAt[userId] = os.clock()
	saveInFlight[userId] = nil

	if not ok then
		dirtyUsers[userId] = true
		warn("[LiveEngagement] Save failed for " .. tostring(player.Name) .. ": " .. tostring(err))
		saveQueued[userId] = nil
		if not closingPlayers and player.Parent == Players then
			scheduleSave(player, SAVE_COOLDOWN)
		end
		return false
	end

	if (stateVersion[userId] or 0) == targetVersion then
		dirtyUsers[userId] = nil
	else
		dirtyUsers[userId] = true
	end

	if saveQueued[userId] or dirtyUsers[userId] then
		saveQueued[userId] = nil
		if dirtyUsers[userId] and not closingPlayers and player.Parent == Players then
			scheduleSave(player, SAVE_COOLDOWN)
		end
	end
	return true
end

local function loadPlayer(player)
	local userId = player.UserId
	local ok, data = pcall(function()
		return EngagementStore:GetAsync("User_" .. tostring(userId))
	end)
	local hadTable = (ok and typeof(data) == "table")
	local state = hadTable and data or makeDefaultState(userId)
	state.Contracts = typeof(state.Contracts) == "table" and state.Contracts or {}
	local dayChanged = ensureDayFresh(userId, state)
	if not player.Parent then return end
	playerStates[userId] = state
	playerLoaded[userId] = true
	-- Не перезаписываем существующее сохранение в DataStore, если GetAsync не удался
	saveAllowed[userId] = ok
	if ok and (not hadTable or dayChanged) then
		markDirty(userId)
	end

	if activePoll and os.time() < (tonumber(activePoll.EndsAt) or 0) then
		task.defer(function()
			if player.Parent then
				EngagementNotify:FireClient(player, "PollStarted", activePoll)
			end
		end)
	end
end

Players.PlayerAdded:Connect(loadPlayer)
for _, p in ipairs(Players:GetPlayers()) do
	task.spawn(loadPlayer, p)
end

Players.PlayerRemoving:Connect(function(player)
	local userId = player.UserId
	if dirtyUsers[userId] then
		saveState(player, true)
	elseif saveInFlight[userId] then
		local waitStart = os.clock()
		while saveInFlight[userId] and (os.clock() - waitStart) < 12 do
			task.wait(0.05)
		end
		if dirtyUsers[userId] then
			saveState(player, true)
		end
	end
	playerStates[userId] = nil
	playerLoaded[userId] = nil
	saveAllowed[userId] = nil
	dirtyUsers[userId] = nil
	saveInFlight[userId] = nil
	saveScheduled[userId] = nil
	saveQueued[userId] = nil
	stateVersion[userId] = nil
	lastSaveAt[userId] = nil
	requestAt[userId] = nil
	adminRequestAt[userId] = nil
	adminMutateAt[userId] = nil
	adminWarnAt[userId] = nil
end)

-- Страховочный автосейв для изменённых профилей (прогресс контрактов и смен дня)
task.spawn(function()
	while true do
		task.wait(45)
		for _, p in ipairs(Players:GetPlayers()) do
			local userId = p.UserId
			if playerLoaded[userId] and saveAllowed[userId] and dirtyUsers[userId] then
				task.spawn(saveState, p, false)
			end
		end
	end
end)

EngagementHook.Event:Connect(function(goalType, player, amount)
	if typeof(player) ~= "Instance" or not player:IsA("Player") then return end
	local userId = player.UserId
	local state = playerStates[userId]
	if not state then return end
	ensureDayFresh(userId, state)

	local step = math.max(1, math.floor(tonumber(amount) or 1))
	local changed = false
	for _, entry in ipairs(state.Contracts) do
		local spec = ContractsConfig.GetContractById(entry.Id)
		if spec and not entry.Claimed and spec.GoalType == goalType then
			local prev = entry.Progress
			entry.Progress = math.min(spec.Target, prev + step)
			if entry.Progress ~= prev then
				changed = true
				if prev < spec.Target and entry.Progress >= spec.Target then
					EngagementNotify:FireClient(player, "ContractReady", spec.Title)
				end
			end
		end
	end
	if changed then
		markDirty(userId)
		scheduleSave(player, SAVE_COOLDOWN)
		EngagementNotify:FireClient(player, "StateUpdated")
	end
end)

EngagementRequest.OnServerInvoke = function(player, action, arg)
	local userId = player.UserId
	if not playerLoaded[userId] then return { Success = false, Message = "Данные ещё загружаются." } end
	local nowClock = os.clock()
	if nowClock - (requestAt[userId] or 0) < 0.25 then return { Success = false, Message = "Не так быстро." } end
	requestAt[userId] = nowClock

	local state = playerStates[userId]
	ensureDayFresh(userId, state)
	local money, crystals = getStats(player)
	if not money or not crystals then return { Success = false, Message = "Статистика не готова." } end

	if action == "Get" then
		return buildSnapshot(player)
	elseif action == "ClaimStreak" then
		if state.StreakClaimedToday then return buildSnapshot(player) end
		local baseReward = ContractsConfig.StreakRewards[state.StreakDay] or ContractsConfig.StreakRewards[1]
		local rMoney, rCrystals = computeScaledReward(player, baseReward.Money or 0, baseReward.Crystals or 0)
		state.StreakClaimedToday = true
		money.Value = math.min(MAX_CURRENCY, money.Value + rMoney)
		crystals.Value = math.min(MAX_CURRENCY, crystals.Value + rCrystals)
		markDirty(userId)
		scheduleSave(player)
		local snap = buildSnapshot(player)
		snap.Message = "День " .. tostring(state.StreakDay) .. ": +" .. rMoney .. "$ и +" .. rCrystals .. " ♦!"
		return snap
	elseif action == "ClaimContract" then
		if typeof(arg) ~= "string" then return buildSnapshot(player) end
		for _, entry in ipairs(state.Contracts) do
			local spec = ContractsConfig.GetContractById(entry.Id)
			if spec and entry.Id == arg and not entry.Claimed then
				if entry.Progress < spec.Target then
					local snap = buildSnapshot(player)
					snap.Success = false
					snap.Message = "Контракт ещё не выполнен."
					return snap
				end
				local rMoney, rCrystals = computeScaledReward(player, spec.RewardMoney or 0, spec.RewardCrystals or 0)
				entry.Claimed = true
				money.Value = math.min(MAX_CURRENCY, money.Value + rMoney)
				crystals.Value = math.min(MAX_CURRENCY, crystals.Value + rCrystals)
				-- Примечание: звёзды Батл-Пасса теперь начисляются через собственные 5 ежедневных и 3 еженедельных задания в BattlePassServer.
				markDirty(userId)
				scheduleSave(player)
				local snap = buildSnapshot(player)
				snap.Message = "Контракт выполнен: +" .. rMoney .. "$ и +" .. rCrystals .. " ♦!"
				return snap
			end
		end
	elseif action == "ClaimAll" then
		local totalMoney, totalCrystals, count = 0, 0, 0
		for _, entry in ipairs(state.Contracts) do
			local spec = ContractsConfig.GetContractById(entry.Id)
			if spec and not entry.Claimed and entry.Progress >= spec.Target then
				local rMoney, rCrystals = computeScaledReward(player, spec.RewardMoney or 0, spec.RewardCrystals or 0)
				entry.Claimed = true
				totalMoney += rMoney
				totalCrystals += rCrystals
				count += 1
			end
		end
		if count > 0 then
			money.Value = math.min(MAX_CURRENCY, money.Value + totalMoney)
			crystals.Value = math.min(MAX_CURRENCY, crystals.Value + totalCrystals)
			markDirty(userId)
			scheduleSave(player)
			local snap = buildSnapshot(player)
			snap.Message = "Забрано контрактов: " .. count .. " (+" .. fmtNum(totalMoney) .. "$ и +" .. fmtNum(totalCrystals) .. " ♦)!"
			return snap
		end
		local snap = buildSnapshot(player)
		snap.Success = false
		snap.Message = "Нет выполненных контрактов."
		return snap
	elseif action == "ClaimAllClear" then
		local allClaimed = #state.Contracts > 0
		for _, entry in ipairs(state.Contracts) do
			if entry.Claimed ~= true then
				allClaimed = false
				break
			end
		end
		if state.AllClearClaimed == true or not allClaimed then
			local snap = buildSnapshot(player)
			snap.Success = false
			snap.Message = state.AllClearClaimed == true and "Бонус уже получен." or "Сначала забери все контракты."
			return snap
		end
		local bonus = ContractsConfig.AllClearBonus or {}
		local rMoney, rCrystals = computeScaledReward(player, bonus.Money or 0, bonus.Crystals or 0)
		state.AllClearClaimed = true
		money.Value = math.min(MAX_CURRENCY, money.Value + rMoney)
		crystals.Value = math.min(MAX_CURRENCY, crystals.Value + rCrystals)
		markDirty(userId)
		scheduleSave(player)
		local snap = buildSnapshot(player)
		snap.Message = "Бонус за все контракты: +" .. fmtNum(rMoney) .. "$ и +" .. fmtNum(rCrystals) .. " ♦!"
		return snap
	elseif action == "Reroll" then
		if typeof(arg) ~= "string" then return buildSnapshot(player) end
		local cost = ContractsConfig.RerollCost or 10
		for index, entry in ipairs(state.Contracts) do
			if entry.Id == arg then
				local spec = ContractsConfig.GetContractById(entry.Id)
				local failMessage = nil
				if entry.Claimed == true or entry.Rerolled == true then
					failMessage = "Этот контракт уже нельзя заменить."
				elseif spec and entry.Progress >= spec.Target then
					failMessage = "Контракт уже выполнен — забери награду."
				elseif crystals.Value < cost then
					failMessage = "Не хватает кристаллов для замены."
				end
				local newSpec = nil
				if not failMessage then
					local usedIds, usedGoals = {}, {}
					for otherIndex, other in ipairs(state.Contracts) do
						usedIds[other.Id] = true
						if otherIndex ~= index then
							local otherSpec = ContractsConfig.GetContractById(other.Id)
							if otherSpec then usedGoals[otherSpec.GoalType] = true end
						end
					end
					local rng = Random.new(userId + (tonumber(state.DayKey) or 0) * 997 + index * 131 + os.time())
					newSpec = pickContractSpec(rng, spec and spec.Difficulty or "Medium", usedIds, usedGoals)
					if not newSpec then
						failMessage = "Нет подходящей замены."
					end
				end
				if failMessage or not newSpec then
					local snap = buildSnapshot(player)
					snap.Success = false
					snap.Message = failMessage or "Нет подходящей замены."
					return snap
				end
				crystals.Value = math.max(0, crystals.Value - cost)
				state.Contracts[index] = { Id = newSpec.Id, Progress = 0, Claimed = false, Rerolled = true }
				markDirty(userId)
				scheduleSave(player)
				local snap = buildSnapshot(player)
				snap.Message = "Контракт заменён на «" .. newSpec.Title .. "» (−" .. cost .. " ♦)."
				return snap
			end
		end
	end
	return buildSnapshot(player)
end

local function adminStateResponse(ok, msg)
	return {
		Success = ok == true,
		Message = msg or "",
		ActiveEvent = activeEvent,
		GlobalLuckBoost = globalLuckBoost,
		GlobalMutationBoost = globalMutationBoost,
		GlobalFastSpin = globalFastSpin,
		MaxOpenCount = globalMaxOpenCount,
		ServerTime = os.time(),
		ActivePoll = activePoll,
		Presets = LiveEventsConfig.Events,
	}
end

do
	local snapBridge = ServerStorage:FindFirstChild("EngagementSnapshotBridge")
	if not snapBridge then
		snapBridge = Instance.new("BindableFunction")
		snapBridge.Name = "EngagementSnapshotBridge"
		snapBridge.Parent = ServerStorage
	end
	snapBridge.OnInvoke = function(player)
		if typeof(player) ~= "Instance" or not player:IsA("Player") then
			return { Success = false }
		end
		if not playerLoaded[player.UserId] then
			return { Success = false }
		end
		return buildSnapshot(player)
	end
end

GlobalAdminRequest.OnServerInvoke = function(player, action, payload)
	if not isAdmin(player) then
		warnUnauthorizedGlobal(player, action)
		return { Success = false, Message = "Доступ запрещён." }
	end
	if typeof(action) ~= "string" or #action == 0 or #action > 32 then
		return adminStateResponse(false, "Неизвестная команда.")
	end

	local nowClock = os.clock()
	if nowClock - (adminRequestAt[player.UserId] or 0) < 0.35 then
		return adminStateResponse(false, "Подожди долю секунды.")
	end
	adminRequestAt[player.UserId] = nowClock
	payload = typeof(payload) == "table" and payload or {}

	-- [SECURITY] Все действия ниже (кроме GetState) публикуются на ВСЕ
	-- сервера: отдельный кулдаун 1.5с против спам-кликов и случайных дублей.
	if action ~= "GetState" then
		if nowClock - (adminMutateAt[player.UserId] or 0) < 1.5 then
			return adminStateResponse(false, "Подожди секунду перед следующим изменением.")
		end
		adminMutateAt[player.UserId] = nowClock
	end

	if action == "GetState" then
		return adminStateResponse(true, "Актуальный статус загружен.")

	elseif action == "StartPresetEvent" then
		local eventId = (typeof(payload.EventId) == "string") and payload.EventId or ""
		local spec = LiveEventsConfig.GetById(eventId)
		if not spec then
			return adminStateResponse(false, "Неизвестный шаблон ивента.")
		end
		local minutes = safeFiniteInt(payload.Minutes, 1, 720, 10)
		local ev = {
			Id = spec.Id,
			Name = spec.Name,
			Description = spec.Description,
			EndsAt = os.time() + minutes * 60,
			ServerLuckMultiplier = spec.ServerLuckMultiplier or BASE_SERVER_LUCK,
			MutationMultiplier = tonumber(spec.MutationMultiplier) or 1,
			CaseDiscount = spec.CaseDiscount or 0,
			ClickMultiplier = spec.ClickMultiplier or 1,
			-- [LIVE EVENTS] Бонусные поля новых ивентов из пресета.
			SellMultiplier = tonumber(spec.SellMultiplier) or 1,
			CrystalBonusPerOpen = tonumber(spec.CrystalBonusPerOpen) or 0,
			UpgradeDoubleStepChance = tonumber(spec.UpgradeDoubleStepChance) or 0,
			ExtraDropChance = tonumber(spec.ExtraDropChance) or 0,
			-- [LIVE EVENTS] Звук события из пресета (пустой ID = фолбэк).
			EventMusicId = typeof(spec.EventMusicId) == "string" and spec.EventMusicId or "",
			StartSfxId = typeof(spec.StartSfxId) == "string" and spec.StartSfxId or "",
			VolumeScale = math.clamp(tonumber(spec.VolumeScale) or 1, 0.05, 2),
		}
		publishGlobalAdminPacket({ Kind = "SetEvent", Event = ev })
		logGlobalAdmin(player, action, string.format("id=%s min=%d", tostring(ev.Id), minutes))
		return adminStateResponse(true, "Ивент «" .. ev.Name .. "» запущен на " .. minutes .. " мин. для ВСЕХ серверов!")

	elseif action == "StartCustomEvent" then
		local rawName = filterBroadcastText(player.UserId, payload.Name, 44)
		if rawName == "" then
			return adminStateResponse(false, "Введи корректное название ивента (проверка фильтра).")
		end
		local rawDesc = filterBroadcastText(player.UserId, payload.Description, 110)
		local minutes = safeFiniteInt(payload.Minutes, 1, 720, 10)
		local luck = safeFiniteNum(payload.Luck, 1, 50, 1.5)
		local discount = safeFiniteInt(payload.DiscountPercent, 0, 75, 0) / 100
		local clickMult = safeFiniteNum(payload.ClickMultiplier, 1, 20, 1)
		local mutMult = safeFiniteNum(payload.MutationMultiplier, 1, 20, 1)

		local ev = {
			Id = "Custom_" .. tostring(os.time()),
			Name = "🔥 " .. rawName,
			Description = rawDesc ~= "" and rawDesc or string.format("Удача ×%.2f • Скидка %d%% • Клик ×%.1f", luck, math.floor(discount * 100), clickMult),
			EndsAt = os.time() + minutes * 60,
			ServerLuckMultiplier = luck,
			CaseDiscount = discount,
			ClickMultiplier = clickMult,
			MutationMultiplier = mutMult,
		}
		publishGlobalAdminPacket({ Kind = "SetEvent", Event = ev })
		logGlobalAdmin(player, action, string.format("min=%d luck=%.2f disc=%d%% mut=%.2f", minutes, luck, math.floor(discount * 100), mutMult))
		return adminStateResponse(true, "Кастомный ивент запущен на всех серверах на " .. minutes .. " мин.!")

	elseif action == "ExtendEvent" then
		local addMinutes = safeFiniteInt(payload.Minutes, 1, 720, 5)
		if not activeEvent or activeEvent.EndsAt <= os.time() then
			return adminStateResponse(false, "Сейчас нет активного ивента для продления.")
		end
		publishGlobalAdminPacket({ Kind = "ExtendEvent", AddSeconds = addMinutes * 60 })
		logGlobalAdmin(player, action, "+" .. tostring(addMinutes) .. "m")
		return adminStateResponse(true, "Ивент продлён на +" .. addMinutes .. " мин. на всех серверах!")

	elseif action == "StopEvent" then
		publishGlobalAdminPacket({ Kind = "StopEvent" })
		logGlobalAdmin(player, action, "stopped")
		return adminStateResponse(true, "Текущий ивент остановлен на всех серверах.")

	elseif action == "SetGlobalLuck" then
		local mult = safeFiniteNum(payload.Multiplier, 1, 50, 2)
		local minutes = safeFiniteInt(payload.Minutes, 1, 720, 10)
		if mult <= 1 then
			publishGlobalAdminPacket({ Kind = "SetLuckBoost", Multiplier = 1, EndsAt = 0 })
			logGlobalAdmin(player, action, "reset")
			return adminStateResponse(true, "Глобальный буст удачи сброшен.")
		end
		publishGlobalAdminPacket({
			Kind = "SetLuckBoost",
			Multiplier = mult,
			EndsAt = os.time() + minutes * 60,
		})
		logGlobalAdmin(player, action, string.format("%.2fx for %dm", mult, minutes))
		return adminStateResponse(true, "Всем игрокам выдана удача ×" .. tostring(mult) .. " на " .. minutes .. " мин.!")

	elseif action == "SetGlobalMutations" then
		local mult = safeFiniteNum(payload.Multiplier, 1, 50, 2)
		local minutes = safeFiniteInt(payload.Minutes, 1, 720, 10)
		if mult <= 1 then
			publishGlobalAdminPacket({ Kind = "SetMutationBoost", Multiplier = 1, EndsAt = 0 })
			logGlobalAdmin(player, action, "reset")
			return adminStateResponse(true, "Глобальный буст мутаций сброшен.")
		end
		publishGlobalAdminPacket({
			Kind = "SetMutationBoost",
			Multiplier = mult,
			EndsAt = os.time() + minutes * 60,
		})
		logGlobalAdmin(player, action, string.format("%.2fx for %dm", mult, minutes))
		return adminStateResponse(true, "Буст мутаций ×" .. tostring(mult) .. " включён на " .. minutes .. " мин. на всех серверах!")

	elseif action == "SetFastSpin" then
		local rawSeconds = tonumber(payload.Seconds)
		if payload.Stop == true then
			publishGlobalAdminPacket({ Kind = "SetFastSpin", SpeedMultiplier = 1, EndsAt = 0 })
			logGlobalAdmin(player, action, "stop")
			return adminStateResponse(true, "Быстрый прокрут остановлен — скорость возвращена к стандартной (×1).")
		end
		if not rawSeconds or rawSeconds ~= rawSeconds or rawSeconds == math.huge or rawSeconds == -math.huge or rawSeconds <= 0 then
			return adminStateResponse(false, "Введи корректную длительность таймера (больше 0).")
		end
		local seconds = safeFiniteInt(rawSeconds, 10, 7200, 60)
		local speed = safeFiniteNum(payload.SpeedMultiplier, 1.5, 5, DEFAULT_FAST_SPIN_MULTIPLIER)
		publishGlobalAdminPacket({
			Kind = "SetFastSpin",
			SpeedMultiplier = speed,
			EndsAt = os.time() + seconds,
		})
		logGlobalAdmin(player, action, string.format("%.1fx for %ds", speed, seconds))
		local durLabel = seconds >= 60 and string.format("%dм %02dс", math.floor(seconds / 60), seconds % 60) or string.format("%dс", seconds)
		return adminStateResponse(true, string.format("Быстрый прокрут ×%.0f включён для ВСЕХ на %s!", speed, durLabel))

	elseif action == "StopFastSpin" then
		publishGlobalAdminPacket({ Kind = "SetFastSpin", SpeedMultiplier = 1, EndsAt = 0 })
		logGlobalAdmin(player, action, "stop")
		return adminStateResponse(true, "Быстрый прокрут остановлен — стандартная скорость возвращена.")

	elseif action == "SetMaxOpenCount" then
		local rawLimit = tonumber(payload.Limit)
		if not rawLimit or rawLimit ~= rawLimit or rawLimit == math.huge or rawLimit == -math.huge or rawLimit % 1 ~= 0 or rawLimit < 1 or rawLimit > HARD_MAX_OPEN_COUNT then
			return adminStateResponse(false, "Ошибка: лимит должен быть целым числом от 1 до " .. tostring(HARD_MAX_OPEN_COUNT) .. ".")
		end
		local limit = safeFiniteInt(rawLimit, 1, HARD_MAX_OPEN_COUNT, DEFAULT_MAX_OPEN_COUNT)
		publishGlobalAdminPacket({
			Kind = "SetMaxOpenCount",
			MaxOpenCount = limit,
		})
		logGlobalAdmin(player, action, "limit=" .. tostring(limit))
		return adminStateResponse(true, "Лимит открытия установлен: до ×" .. tostring(limit) .. " кейсов за раз!")

	elseif action == "ResetMaxOpenCount" then
		publishGlobalAdminPacket({
			Kind = "SetMaxOpenCount",
			MaxOpenCount = DEFAULT_MAX_OPEN_COUNT,
		})
		logGlobalAdmin(player, action, "reset")
		return adminStateResponse(true, "Лимит открытия сброшен до стандартных ×" .. tostring(DEFAULT_MAX_OPEN_COUNT) .. ".")

	elseif action == "BroadcastMessage" then
		local text = filterBroadcastText(player.UserId, payload.Text, 180)
		if text == "" then
			return adminStateResponse(false, "Введи корректный текст сообщения (проверка фильтра).")
		end
		local duration = safeFiniteInt(payload.Duration, 4, 60, 12)
		local safeAuthor = filterBroadcastText(player.UserId, tostring(player.DisplayName or player.Name or "Admin"), 32)
		if safeAuthor == "" then safeAuthor = tostring(player.Name or "Admin") end
		publishGlobalAdminPacket({
			Kind = "Announcement",
			Announcement = {
				Title = "📢 СООБЩЕНИЕ ОТ СОЗДАТЕЛЯ (" .. safeAuthor .. ")",
				Text = text,
				Duration = duration,
			},
		})
		logGlobalAdmin(player, action, string.format("dur=%ds len=%d", duration, utf8.len(text) or #text))
		return adminStateResponse(true, "Сообщение отправлено на экраны всех серверов!")

	elseif action == "StartPoll" then
		local question = filterBroadcastText(player.UserId, payload.Question, 110)
		if question == "" then
			return adminStateResponse(false, "Введи корректный вопрос для голосования (проверка фильтра).")
		end
		local options = {}
		local votes = {}
		for _, rawOpt in ipairs(typeof(payload.Options) == "table" and payload.Options or {}) do
			if typeof(rawOpt) == "string" then
				local cleanOpt = filterBroadcastText(player.UserId, rawOpt, 45)
				if cleanOpt ~= "" and #options < 4 then
					table.insert(options, cleanOpt)
					table.insert(votes, 0)
				end
			end
		end
		if #options < 2 then
			return adminStateResponse(false, "Нужно минимум 2 варианта ответа.")
		end
		local minutes = safeFiniteInt(payload.Minutes, 1, 60, 3)
		local poll = {
			Id = HttpService:GenerateGUID(false),
			Question = question,
			Options = options,
			Votes = votes,
			EndsAt = os.time() + minutes * 60,
		}
		publishGlobalAdminPacket({ Kind = "StartPoll", Poll = poll })
		logGlobalAdmin(player, action, string.format("opts=%d min=%d", #options, minutes))
		return adminStateResponse(true, "Голосование запущено на всех серверах на " .. minutes .. " мин.!")

	elseif action == "ClosePoll" then
		publishGlobalAdminPacket({ Kind = "ClosePoll" })
		logGlobalAdmin(player, action, "closed")
		return adminStateResponse(true, "Голосование завершено на всех серверах.")
	end

	return adminStateResponse(false, "Неизвестная команда.")
end