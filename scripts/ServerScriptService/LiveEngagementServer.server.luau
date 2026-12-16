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

local playerStates = {}
local playerLoaded = {}
local requestAt = {}
local adminRequestAt = {}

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
	return typeof(player) == "Instance" and player:IsA("Player") and ADMIN_USER_IDS[player.UserId] == true
end

local function filterBroadcastText(authorUserId, rawText, maxLen)
	local clean = tostring(rawText or ""):gsub("[%c]", " "):gsub("^%s+", ""):gsub("%s+$", "")
	if clean == "" then return "" end
	clean = string.sub(clean, 1, maxLen or 180)
	local ok, filtered = pcall(function()
		local result = TextService:FilterStringAsync(clean, authorUserId, Enum.TextFilterContext.PublicChat)
		return result:GetNonChatStringForBroadcastAsync()
	end)
	if ok and typeof(filtered) == "string" and filtered ~= "" then
		return filtered
	end
	return clean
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
	else
		activeEvent = nil
		ReplicatedStorage:SetAttribute("ActiveLiveEventId", "")
		ReplicatedStorage:SetAttribute("ActiveLiveEventName", "")
		ReplicatedStorage:SetAttribute("ActiveLiveEventDesc", "")
		ReplicatedStorage:SetAttribute("ActiveLiveEventEndsAt", 0)
		ReplicatedStorage:SetAttribute("ActiveCaseDiscount", 0)
		ReplicatedStorage:SetAttribute("ActiveClickMultiplier", 1)
		ReplicatedStorage:SetAttribute("ServerLuckMultiplier", BASE_SERVER_LUCK * luckMult)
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
	local waitStart = os.clock()
	while globalStateSaving and (os.clock() - waitStart) < 5 do
		task.wait(0.1)
	end
	if globalStateDirty then
		flushGlobalStateNow(true)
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

local function pickDailyContracts(seed)
	local pool = table.clone(ContractsConfig.ContractPool)
	local rng = Random.new(seed)
	local chosen = {}
	while #chosen < ContractsConfig.DailySlotsCount and #pool > 0 do
		local idx = rng:NextInteger(1, #pool)
		local spec = table.remove(pool, idx)
		table.insert(chosen, { Id = spec.Id, Progress = 0, Claimed = false })
	end
	return chosen
end

local function makeDefaultState(userId)
	local dayKey = getDayKey()
	return {
		DayKey = dayKey,
		StreakDay = 1,
		StreakClaimedToday = false,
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
		state.Contracts = pickDailyContracts(userId + today * 997)
	end
end

local function buildSnapshot(player)
	local userId = player.UserId
	local state = playerStates[userId]
	if not state then return { Success = false, Message = "Загрузка заданий..." } end
	ensureDayFresh(userId, state)

	local dayNum = tonumber(state.StreakDay) or 1
	local baseStreak = ContractsConfig.StreakRewards[dayNum] or ContractsConfig.StreakRewards[1]
	local sMoney, sCrystals = computeScaledReward(player, baseStreak.Money or 0, baseStreak.Crystals or 0)

	local contractsView = {}
	for _, entry in ipairs(state.Contracts) do
		local spec = ContractsConfig.GetContractById(entry.Id)
		if spec then
			local rMoney, rCrystals = computeScaledReward(player, spec.RewardMoney or 0, spec.RewardCrystals or 0)
			table.insert(contractsView, {
				Id = spec.Id,
				Title = spec.Title,
				Description = spec.Description,
				Progress = math.min(entry.Progress, spec.Target),
				Target = spec.Target,
				Claimed = entry.Claimed == true,
				RewardMoney = rMoney,
				RewardCrystals = rCrystals,
			})
		end
	end

	return {
		Success = true,
		DayKey = state.DayKey,
		SecondsToNextDay = getSecondsUntilNextDay(),
		StreakDay = dayNum,
		StreakClaimedToday = state.StreakClaimedToday == true,
		StreakRewardMoney = sMoney,
		StreakRewardCrystals = sCrystals,
		Contracts = contractsView,
		ActivePoll = activePoll,
	}
end

local function saveState(player)
	local userId = player.UserId
	if not playerLoaded[userId] or not playerStates[userId] then return end
	pcall(function()
		EngagementStore:SetAsync("User_" .. tostring(userId), playerStates[userId])
	end)
end

local function loadPlayer(player)
	local userId = player.UserId
	local ok, data = pcall(function()
		return EngagementStore:GetAsync("User_" .. tostring(userId))
	end)
	local state = (ok and typeof(data) == "table") and data or makeDefaultState(userId)
	state.Contracts = typeof(state.Contracts) == "table" and state.Contracts or {}
	ensureDayFresh(userId, state)
	playerStates[userId] = state
	playerLoaded[userId] = true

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
	saveState(player)
	local userId = player.UserId
	playerStates[userId] = nil
	playerLoaded[userId] = nil
	requestAt[userId] = nil
	adminRequestAt[userId] = nil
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
		task.spawn(saveState, player)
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
				task.spawn(saveState, player)
				local snap = buildSnapshot(player)
				snap.Message = "Контракт выполнен: +" .. rMoney .. "$ и +" .. rCrystals .. " ♦!"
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

GlobalAdminRequest.OnServerInvoke = function(player, action, payload)
	if not isAdmin(player) then
		warn("[SECURITY] Попытка вызова GlobalAdminRequest от постороннего:", player and player.Name, player and player.UserId)
		return { Success = false, Message = "Доступ запрещён." }
	end

	local nowClock = os.clock()
	if nowClock - (adminRequestAt[player.UserId] or 0) < 0.25 then
		return adminStateResponse(false, "Подожди долю секунды.")
	end
	adminRequestAt[player.UserId] = nowClock
	payload = typeof(payload) == "table" and payload or {}

	if action == "GetState" then
		return adminStateResponse(true, "Актуальный статус загружен.")

	elseif action == "StartPresetEvent" then
		local spec = LiveEventsConfig.GetById(tostring(payload.EventId or ""))
		if not spec then
			return adminStateResponse(false, "Неизвестный шаблон ивента.")
		end
		local minutes = math.clamp(math.floor(tonumber(payload.Minutes) or 10), 1, 720)
		local ev = {
			Id = spec.Id,
			Name = spec.Name,
			Description = spec.Description,
			EndsAt = os.time() + minutes * 60,
			ServerLuckMultiplier = spec.ServerLuckMultiplier or BASE_SERVER_LUCK,
			MutationMultiplier = tonumber(spec.MutationMultiplier) or 1,
			CaseDiscount = spec.CaseDiscount or 0,
			ClickMultiplier = spec.ClickMultiplier or 1,
		}
		publishGlobalAdminPacket({ Kind = "SetEvent", Event = ev })
		return adminStateResponse(true, "Ивент «" .. ev.Name .. "» запущен на " .. minutes .. " мин. для ВСЕХ серверов!")

	elseif action == "StartCustomEvent" then
		local rawName = filterBroadcastText(player.UserId, payload.Name, 44)
		if rawName == "" then
			return adminStateResponse(false, "Введи название ивента.")
		end
		local rawDesc = filterBroadcastText(player.UserId, payload.Description, 110)
		local minutes = math.clamp(math.floor(tonumber(payload.Minutes) or 10), 1, 720)
		local luck = math.clamp(tonumber(payload.Luck) or 1.5, 1, 50)
		local discount = math.clamp(math.floor(tonumber(payload.DiscountPercent) or 0), 0, 75) / 100
		local clickMult = math.clamp(tonumber(payload.ClickMultiplier) or 1, 1, 20)

		local ev = {
			Id = "Custom_" .. tostring(os.time()),
			Name = "🔥 " .. rawName,
			Description = rawDesc ~= "" and rawDesc or string.format("Удача ×%.2f • Скидка %d%% • Клик ×%.1f", luck, math.floor(discount * 100), clickMult),
			EndsAt = os.time() + minutes * 60,
			ServerLuckMultiplier = luck,
			CaseDiscount = discount,
			ClickMultiplier = clickMult,
			-- [FIX 2] Необязательное поле кастомного ивента: если админка его не
			-- передаёт, множитель = 1 и поведение остаётся прежним.
			MutationMultiplier = math.clamp(tonumber(payload.MutationMultiplier) or 1, 1, 20),
		}
		publishGlobalAdminPacket({ Kind = "SetEvent", Event = ev })
		return adminStateResponse(true, "Кастомный ивент запущен на всех серверах на " .. minutes .. " мин.!")

	elseif action == "ExtendEvent" then
		local addMinutes = math.clamp(math.floor(tonumber(payload.Minutes) or 5), 1, 720)
		if not activeEvent or activeEvent.EndsAt <= os.time() then
			return adminStateResponse(false, "Сейчас нет активного ивента для продления.")
		end
		publishGlobalAdminPacket({ Kind = "ExtendEvent", AddSeconds = addMinutes * 60 })
		return adminStateResponse(true, "Ивент продлён на +" .. addMinutes .. " мин. на всех серверах!")

	elseif action == "StopEvent" then
		publishGlobalAdminPacket({ Kind = "StopEvent" })
		return adminStateResponse(true, "Текущий ивент остановлен на всех серверах.")

	elseif action == "SetGlobalLuck" then
		local mult = math.clamp(tonumber(payload.Multiplier) or 2, 1, 50)
		local minutes = math.clamp(math.floor(tonumber(payload.Minutes) or 10), 1, 720)
		if mult <= 1 then
			publishGlobalAdminPacket({ Kind = "SetLuckBoost", Multiplier = 1, EndsAt = 0 })
			return adminStateResponse(true, "Глобальный буст удачи сброшен.")
		end
		publishGlobalAdminPacket({
			Kind = "SetLuckBoost",
			Multiplier = mult,
			EndsAt = os.time() + minutes * 60,
		})
		return adminStateResponse(true, "Всем игрокам выдана удача ×" .. tostring(mult) .. " на " .. minutes .. " мин.!")

	elseif action == "SetGlobalMutations" then
		local mult = math.clamp(tonumber(payload.Multiplier) or 2, 1, 50)
		local minutes = math.clamp(math.floor(tonumber(payload.Minutes) or 10), 1, 720)
		if mult <= 1 then
			publishGlobalAdminPacket({ Kind = "SetMutationBoost", Multiplier = 1, EndsAt = 0 })
			return adminStateResponse(true, "Глобальный буст мутаций сброшен.")
		end
		publishGlobalAdminPacket({
			Kind = "SetMutationBoost",
			Multiplier = mult,
			EndsAt = os.time() + minutes * 60,
		})
		return adminStateResponse(true, "Буст мутаций ×" .. tostring(mult) .. " включён на " .. minutes .. " мин. на всех серверах!")

	elseif action == "SetFastSpin" then
		local rawSeconds = tonumber(payload.Seconds)
		if payload.Stop == true then
			publishGlobalAdminPacket({ Kind = "SetFastSpin", SpeedMultiplier = 1, EndsAt = 0 })
			return adminStateResponse(true, "Быстрый прокрут остановлен — скорость возвращена к стандартной (×1).")
		end
		if not rawSeconds or rawSeconds ~= rawSeconds or rawSeconds == math.huge or rawSeconds == -math.huge or rawSeconds <= 0 then
			return adminStateResponse(false, "Введи корректную длительность таймера (больше 0).")
		end
		local seconds = math.clamp(math.floor(rawSeconds), 10, 7200)
		local speed = math.clamp(tonumber(payload.SpeedMultiplier) or DEFAULT_FAST_SPIN_MULTIPLIER, 1.5, 5)
		publishGlobalAdminPacket({
			Kind = "SetFastSpin",
			SpeedMultiplier = speed,
			EndsAt = os.time() + seconds,
		})
		local durLabel = seconds >= 60 and string.format("%dм %02dс", math.floor(seconds / 60), seconds % 60) or string.format("%dс", seconds)
		return adminStateResponse(true, string.format("Быстрый прокрут ×%.0f включён для ВСЕХ на %s!", speed, durLabel))

	elseif action == "StopFastSpin" then
		publishGlobalAdminPacket({ Kind = "SetFastSpin", SpeedMultiplier = 1, EndsAt = 0 })
		return adminStateResponse(true, "Быстрый прокрут остановлен — стандартная скорость возвращена.")

	elseif action == "SetMaxOpenCount" then
		local rawLimit = tonumber(payload.Limit)
		if not rawLimit or rawLimit ~= rawLimit or rawLimit == math.huge or rawLimit == -math.huge or rawLimit % 1 ~= 0 or rawLimit < 1 or rawLimit > HARD_MAX_OPEN_COUNT then
			return adminStateResponse(false, "Ошибка: лимит должен быть целым числом от 1 до " .. tostring(HARD_MAX_OPEN_COUNT) .. ".")
		end
		local limit = math.clamp(math.floor(rawLimit), 1, HARD_MAX_OPEN_COUNT)
		publishGlobalAdminPacket({
			Kind = "SetMaxOpenCount",
			MaxOpenCount = limit,
		})
		return adminStateResponse(true, "Лимит открытия установлен: до ×" .. tostring(limit) .. " кейсов за раз!")

	elseif action == "ResetMaxOpenCount" then
		publishGlobalAdminPacket({
			Kind = "SetMaxOpenCount",
			MaxOpenCount = DEFAULT_MAX_OPEN_COUNT,
		})
		return adminStateResponse(true, "Лимит открытия сброшен до стандартных ×" .. tostring(DEFAULT_MAX_OPEN_COUNT) .. ".")

	elseif action == "BroadcastMessage" then
		local text = filterBroadcastText(player.UserId, payload.Text, 180)
		if text == "" then
			return adminStateResponse(false, "Введи текст сообщения для игроков.")
		end
		local duration = math.clamp(math.floor(tonumber(payload.Duration) or 12), 4, 60)
		publishGlobalAdminPacket({
			Kind = "Announcement",
			Announcement = {
				Title = "📢 СООБЩЕНИЕ ОТ СОЗДАТЕЛЯ (" .. player.DisplayName .. ")",
				Text = text,
				Duration = duration,
			},
		})
		return adminStateResponse(true, "Сообщение отправлено на экраны всех серверов!")

	elseif action == "StartPoll" then
		local question = filterBroadcastText(player.UserId, payload.Question, 110)
		if question == "" then
			return adminStateResponse(false, "Введи вопрос для голосования.")
		end
		local options = {}
		local votes = {}
		for _, rawOpt in ipairs(typeof(payload.Options) == "table" and payload.Options or {}) do
			local cleanOpt = filterBroadcastText(player.UserId, rawOpt, 45)
			if cleanOpt ~= "" and #options < 4 then
				table.insert(options, cleanOpt)
				table.insert(votes, 0)
			end
		end
		if #options < 2 then
			return adminStateResponse(false, "Нужно минимум 2 варианта ответа.")
		end
		local minutes = math.clamp(math.floor(tonumber(payload.Minutes) or 3), 1, 60)
		local poll = {
			Id = HttpService:GenerateGUID(false),
			Question = question,
			Options = options,
			Votes = votes,
			EndsAt = os.time() + minutes * 60,
		}
		publishGlobalAdminPacket({ Kind = "StartPoll", Poll = poll })
		return adminStateResponse(true, "Голосование запущено на всех серверах на " .. minutes .. " мин.!")

	elseif action == "ClosePoll" then
		publishGlobalAdminPacket({ Kind = "ClosePoll" })
		return adminStateResponse(true, "Голосование завершено на всех серверах.")
	end

	return adminStateResponse(false, "Неизвестная команда.")
end
