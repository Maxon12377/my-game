--[[
	BattlePassServer.server.luau (ServerScriptService > Script)
	Серверная логика «Новогоднего Батл-Пасса» v3 (30 уровней, 20-дневный сезон):
	- DataStore (CaseSimulator_BattlePass_v1, SchemaVersion = 3, мягкая миграция с v1/v2)
	- Личный ПРО-ПАСС на 20 дней сезона через Developer Product 3747326810 (повторная покупка после истечения)
	- Ротация: сезон 20 дней (цель 14 дн. + 6 дн. запаса) • недельные задания 7 дней (3 цикла: 7+7+6) • ежедневные 24ч (5 шт.)
	- Реальный серверный учёт прогресса через ServerStorage.EngagementHook:
	    OpenCase, EarnClick, SellItem, CatchMutation, CatchHighRarity (CaseServer)
	    PiggyCollect (PiggyBankServer)
	    UpgraderStart (UpgraderFactoryScript)
	- Анти-дюп выдача наград/заданий/бонусов (claimLocks + запись флага ДО начисления)
	- Синхронизация ПРО-ПАССА с CaseServer / UpgradeShop через ServerStorage.BattlePassBridge
	- Чистая зона у Workspace["Christmas tree"] (без кислотного диска и без BillboardGui)
]]

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")
local Workspace = game:GetService("Workspace")

local BattlePassConfig = require(ReplicatedStorage:WaitForChild("BattlePassConfig"))

local DATASTORE_NAME = "CaseSimulator_BattlePass_v1"
local SCHEMA_VERSION = 3
local MAX_CURRENCY = 1000000000
local MAX_STARS_CAP = 999999
local MAX_STORED_RECEIPTS = 20

local BpStore
do
	local ok, ds = pcall(function()
		return DataStoreService:GetDataStore(DATASTORE_NAME)
	end)
	if ok then
		BpStore = ds
	else
		warn("[BattlePass] DataStore init failed:", tostring(ds))
	end
end

local function ensureRemote(name, className)
	local existing = ReplicatedStorage:FindFirstChild(name)
	if existing and existing.ClassName == className then
		return existing
	end
	if existing then existing:Destroy() end
	local r = Instance.new(className)
	r.Name = name
	r.Parent = ReplicatedStorage
	return r
end

local function ensureBindable(name, className)
	local existing = ServerStorage:FindFirstChild(name)
	if existing and existing.ClassName == className then
		return existing
	end
	if existing then existing:Destroy() end
	local b = Instance.new(className)
	b.Name = name
	b.Parent = ServerStorage
	return b
end

local BattlePassRequest = ensureRemote("BattlePassRequest", "RemoteFunction")
local BattlePassEvent = ensureRemote("BattlePassEvent", "RemoteEvent")
local BattlePassBridge = ensureBindable("BattlePassBridge", "BindableFunction")
local EngagementHook = ensureBindable("EngagementHook", "BindableEvent")

local SAVE_DEBOUNCE = 2.0      -- коалесценция быстрых кликов/клеймов в одну запись
local SAVE_COOLDOWN = 10.0     -- минимум 10с между записями одного ключа User_<id> (лимит Roblox ~6с)
local MIN_FORCE_GAP = 6.2      -- пауза даже при force=true, чтобы SetAsync не попадал в очередь DataStore

local playerStates = {}     -- [uid] = state table
local playerLoaded = {}     -- [uid] = boolean
local saveAllowed = {}      -- [uid] = boolean
local claimLocks = {}       -- [uid] = boolean
local requestCooldown = {}  -- [uid] = os.clock()
local dirtyPlayers = {}     -- [uid] = boolean
local lastSaveAt = {}       -- [uid] = os.clock() последнего завершения записи
local saveInFlight = {}     -- [uid] = boolean (мьютекс записи на игрока)
local saveScheduled = {}    -- [uid] = boolean (таймер отложенной записи уже взведён)
local saveQueued = {}       -- [uid] = boolean (нужна повторная запись после текущей)
local stateVersion = {}     -- [uid] = number (счётчик мутаций, чтобы не потерять правки во время SetAsync)
local closingServer = false

local function markDirty(uid)
	stateVersion[uid] = (stateVersion[uid] or 0) + 1
	dirtyPlayers[uid] = true
end

local function cloneShallowMap(src)
	local out = {}
	if typeof(src) == "table" then
		for k, v in pairs(src) do
			out[k] = v
		end
	end
	return out
end

local function cloneQuestList(src)
	local out = {}
	if typeof(src) == "table" then
		for i, entry in ipairs(src) do
			if typeof(entry) == "table" then
				out[i] = {
					Id = entry.Id,
					Progress = entry.Progress,
					Claimed = entry.Claimed == true,
				}
			end
		end
	end
	return out
end
local lastHookPushAt = {}   -- [uid] = os.clock()
local pendingHookPush = {}  -- [uid] = boolean

local function getStats(player)
	local ls = player:FindFirstChild("leaderstats")
	if not ls then return nil, nil end
	return ls:FindFirstChild("Money"), ls:FindFirstChild("Crystals")
end

local function defaultState(cycle)
	cycle = cycle or BattlePassConfig.GetCycleInfo()
	return {
		SchemaVersion = SCHEMA_VERSION,
		SeasonIndex = cycle.SeasonIndex,
		Stars = 0,
		ClaimedFree = {},
		ClaimedPaid = {},
		HasPremiumPass = false,
		PremiumPassExpiresAt = 0, -- Unix timestamp окончания 20-дневного ПРО-ПАССА
		ProcessedProReceipts = {}, -- последние ID чеков Developer Product (анти-дуп)
		DailyKey = -1,
		DailyQuests = {},
		DailyBonusDayKey = -1,
		WeekKey = -1,
		WeeklyQuests = {},
		WeeklyBonusWeekKey = -1,
	}
end

local function isProActive(state, nowTs)
	local now = nowTs or os.time()
	return (tonumber(state.PremiumPassExpiresAt) or 0) > now
end

local function refreshProExpiry(player, state)
	local now = os.time()
	local active = isProActive(state, now)
	local wasActive = (state.HasPremiumPass == true)
	state.HasPremiumPass = active
	if not active and (tonumber(state.PremiumPassExpiresAt) or 0) > 0 then
		state.PremiumPassExpiresAt = 0
	end
	if wasActive and not active then
		markDirty(player.UserId)
		if player.Parent then
			BattlePassEvent:FireClient(player, "Toast", string.format("⌛ Срок ПРО-ПАССА (%d дн.) истёк! Купи заново за %d Robux.", BattlePassConfig.BATTLE_PASS_DURATION_DAYS or 20, BattlePassConfig.BATTLE_PASS_PRICE_ROBUX or 300))
		end
		return true -- только что истёк
	end
	return false
end

local function sanitizeReceiptList(raw)
	local out = {}
	if typeof(raw) == "table" then
		for _, v in ipairs(raw) do
			if typeof(v) == "string" and v ~= "" then
				table.insert(out, v)
			end
		end
	end
	while #out > MAX_STORED_RECEIPTS do
		table.remove(out, 1)
	end
	return out
end

local function hasProcessedReceipt(state, receiptId)
	if not receiptId or receiptId == "" then return false end
	for _, id in ipairs(state.ProcessedProReceipts or {}) do
		if id == receiptId then return true end
	end
	return false
end

local function recordProcessedReceipt(state, receiptId)
	if not receiptId or receiptId == "" then return end
	state.ProcessedProReceipts = state.ProcessedProReceipts or {}
	table.insert(state.ProcessedProReceipts, receiptId)
	while #state.ProcessedProReceipts > MAX_STORED_RECEIPTS do
		table.remove(state.ProcessedProReceipts, 1)
	end
end

local function sanitizeClaimMap(raw)
	local out = {}
	if typeof(raw) == "table" then
		for k, v in pairs(raw) do
			if v == true then
				local lvl = math.floor(tonumber(k) or 0)
				if lvl >= 1 and lvl <= BattlePassConfig.MAX_LEVEL then
					out[tostring(lvl)] = true
				end
			end
		end
	end
	return out
end

local function sanitizeQuestList(raw, expectedCount, getterFn)
	if typeof(raw) ~= "table" or #raw ~= expectedCount then
		return nil
	end
	local out = {}
	local seen = {}
	for _, entry in ipairs(raw) do
		if typeof(entry) ~= "table" then return nil end
		local id = tostring(entry.Id or "")
		local spec = getterFn(id)
		if not spec or seen[id] then return nil end
		seen[id] = true
		local prog = math.clamp(math.floor(tonumber(entry.Progress) or 0), 0, spec.Target)
		table.insert(out, {
			Id = id,
			Progress = prog,
			Claimed = (entry.Claimed == true),
		})
	end
	return out
end

local function countClaimedQuests(list)
	local n = 0
	for _, entry in ipairs(list or {}) do
		if entry.Claimed == true then
			n += 1
		end
	end
	return n
end

local function countReadyQuests(list, getterFn)
	local n = 0
	for _, entry in ipairs(list or {}) do
		if not entry.Claimed then
			local spec = getterFn(entry.Id)
			if spec and (tonumber(entry.Progress) or 0) >= spec.Target then
				n += 1
			end
		end
	end
	return n
end

local function countClaimableRewards(state)
	local info = BattlePassConfig.GetLevelInfo(state.Stars)
	local ready = 0
	for lvl = 1, info.Level do
		local key = tostring(lvl)
		if not state.ClaimedFree[key] then
			ready += 1
		end
		if isProActive(state) and not state.ClaimedPaid[key] then
			ready += 1
		end
	end
	return ready
end

local function isDailyBonusReady(state, cycle)
	if state.DailyBonusDayKey == cycle.DayKey then return false end
	return countClaimedQuests(state.DailyQuests) >= BattlePassConfig.DAILY_SLOTS_COUNT
end

local function isWeeklyBonusReady(state, cycle)
	if state.WeeklyBonusWeekKey == cycle.WeekKey then return false end
	return countClaimedQuests(state.WeeklyQuests) >= BattlePassConfig.WEEKLY_SLOTS_COUNT
end

local function countReadyQuestsAndBonuses(state, cycle)
	local n = countReadyQuests(state.DailyQuests, BattlePassConfig.GetDailyQuestById)
		+ countReadyQuests(state.WeeklyQuests, BattlePassConfig.GetWeeklyQuestById)
	if isDailyBonusReady(state, cycle) then n += 1 end
	if isWeeklyBonusReady(state, cycle) then n += 1 end
	return n
end

-- Проверяет и при необходимости сбрасывает 20-дневный сезон, 7-дневную неделю (3 цикла), 24ч сутки и личный срок ПРО-ПАССА (20 дн.)
local function ensureCyclesFresh(player, state, _checkPassOnSeasonReset)
	local cycle = BattlePassConfig.GetCycleInfo()
	local changed = false
	local seasonReset = false
	local uid = player.UserId

	if refreshProExpiry(player, state) then
		changed = true
	end

	if state.SeasonIndex ~= cycle.SeasonIndex then
		seasonReset = true
		changed = true
		state.SeasonIndex = cycle.SeasonIndex
		state.Stars = 0
		state.ClaimedFree = {}
		state.ClaimedPaid = {}
		-- ВАЖНО: личный 20-дневный ПРО-ПАСС (PremiumPassExpiresAt) НЕ сбрасываем досрочно при календарной смене сезона —
		-- он честно действует полные 20 дней с момента покупки, после чего истекает сам и требует повторной покупки!
		state.DailyBonusDayKey = -1
		state.WeeklyBonusWeekKey = -1
		state.DailyKey = -1
		state.WeekKey = -1
		state.DailyQuests = {}
		state.WeeklyQuests = {}
	end

	if state.DailyKey ~= cycle.DayKey or #state.DailyQuests ~= BattlePassConfig.DAILY_SLOTS_COUNT then
		changed = true
		state.DailyKey = cycle.DayKey
		state.DailyQuests = BattlePassConfig.PickQuests(
			BattlePassConfig.DAILY_QUEST_POOL,
			BattlePassConfig.DAILY_SLOTS_COUNT,
			uid + cycle.DayKey * 997 + cycle.SeasonIndex * 7919
		)
		if state.DailyBonusDayKey ~= cycle.DayKey then
			state.DailyBonusDayKey = -1
		end
	end

	if state.WeekKey ~= cycle.WeekKey or #state.WeeklyQuests ~= BattlePassConfig.WEEKLY_SLOTS_COUNT then
		changed = true
		state.WeekKey = cycle.WeekKey
		state.WeeklyQuests = BattlePassConfig.PickQuests(
			BattlePassConfig.WEEKLY_QUEST_POOL,
			BattlePassConfig.WEEKLY_SLOTS_COUNT,
			uid + cycle.WeekKey * 3571 + cycle.SeasonIndex * 12007
		)
		if state.WeeklyBonusWeekKey ~= cycle.WeekKey then
			state.WeeklyBonusWeekKey = -1
		end
	end

	state.SchemaVersion = SCHEMA_VERSION
	return cycle, changed, seasonReset
end

local function syncAttributes(player)
	local state = playerStates[player.UserId]
	if not state or not player.Parent then return end
	local now = os.time()
	local proActive = isProActive(state, now)
	state.HasPremiumPass = proActive
	local expiresAt = proActive and math.floor(tonumber(state.PremiumPassExpiresAt) or 0) or 0

	local cycle = BattlePassConfig.GetCycleInfo(now)
	local info = BattlePassConfig.GetLevelInfo(state.Stars)
	local readyRewards = countClaimableRewards(state)
	local readyQuests = countReadyQuestsAndBonuses(state, cycle)

	player:SetAttribute("BattlePassSeason", cycle.SeasonNumber)
	player:SetAttribute("BattlePassStars", info.TotalStars)
	player:SetAttribute("BattlePassLevel", info.Level)
	player:SetAttribute("BattlePassProOwned", proActive)
	player:SetAttribute("BattlePassProExpiresAt", expiresAt)
	player:SetAttribute("BattlePassReadyRewards", readyRewards)
	player:SetAttribute("BattlePassReadyQuests", readyQuests)
	player:SetAttribute("BattlePassReadyCount", readyRewards + readyQuests)
	player:SetAttribute("UpgradeOwned_" .. BattlePassConfig.GAMEPASS_UPGRADE_ID, proActive)
end

local savePlayer

local function scheduleSave(player, delaySec)
	if not player or closingServer then return end
	local userId = player.UserId
	if not BpStore or not playerLoaded[userId] or not saveAllowed[userId] then return end
	if saveScheduled[userId] or saveInFlight[userId] then return end
	local since = os.clock() - (lastSaveAt[userId] or -math.huge)
	local baseDelay = delaySec or SAVE_DEBOUNCE
	local waitFor = math.max(baseDelay, SAVE_COOLDOWN - since + 0.25)
	saveScheduled[userId] = true
	task.delay(waitFor, function()
		saveScheduled[userId] = nil
		if player.Parent ~= Players then return end
		if dirtyPlayers[userId] and playerStates[userId] and playerLoaded[userId] and saveAllowed[userId] then
			savePlayer(player, false)
		end
	end)
end

savePlayer = function(player, force)
	local userId = player.UserId
	if not BpStore or not playerLoaded[userId] or not saveAllowed[userId] then return false end
	if not playerStates[userId] then return false end
	if not dirtyPlayers[userId] then return true end

	-- Не запускаем две параллельные записи одного ключа User_<id>
	if saveInFlight[userId] then
		if force then
			local waitStart = os.clock()
			while saveInFlight[userId] and (os.clock() - waitStart) < 12 do
				task.wait(0.05)
			end
			if not dirtyPlayers[userId] or not playerStates[userId] then
				return not dirtyPlayers[userId]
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
		-- чтобы PlayerRemoving / BindToClose / быстрые действия не поставили запрос в очередь
		task.wait(MIN_FORCE_GAP - since)
	end

	local state = playerStates[userId]
	if not state or not dirtyPlayers[userId] then
		saveInFlight[userId] = nil
		return not dirtyPlayers[userId]
	end

	-- Снимаем снимок данных и версию ДО yield (SetAsync), чтобы не потерять правки во время записи
	local targetVersion = stateVersion[userId] or 0
	local info = BattlePassConfig.GetLevelInfo(state.Stars)
	local payload = {
		SchemaVersion = SCHEMA_VERSION,
		SeasonIndex = math.floor(tonumber(state.SeasonIndex) or 0),
		Stars = info.TotalStars,
		Level = info.Level,
		ClaimedFree = cloneShallowMap(state.ClaimedFree),
		ClaimedPaid = cloneShallowMap(state.ClaimedPaid),
		HasPremiumPass = isProActive(state),
		PremiumPassExpiresAt = math.floor(tonumber(state.PremiumPassExpiresAt) or 0),
		ProcessedProReceipts = sanitizeReceiptList(state.ProcessedProReceipts),
		DailyKey = math.floor(tonumber(state.DailyKey) or -1),
		DailyQuests = cloneQuestList(state.DailyQuests),
		DailyBonusDayKey = math.floor(tonumber(state.DailyBonusDayKey) or -1),
		WeekKey = math.floor(tonumber(state.WeekKey) or -1),
		WeeklyQuests = cloneQuestList(state.WeeklyQuests),
		WeeklyBonusWeekKey = math.floor(tonumber(state.WeeklyBonusWeekKey) or -1),
	}

	local ok, err = pcall(function()
		BpStore:SetAsync("User_" .. tostring(userId), payload)
	end)
	lastSaveAt[userId] = os.clock()
	saveInFlight[userId] = nil

	if not ok then
		dirtyPlayers[userId] = true
		warn("[BattlePass] Save failed for " .. tostring(player.Name) .. ":", tostring(err))
		if saveQueued[userId] then
			saveQueued[userId] = nil
		end
		if not closingServer and player.Parent == Players then
			scheduleSave(player, SAVE_COOLDOWN)
		end
		return false
	end

	-- Сбрасываем dirty только если за время SetAsync не было новых изменений
	if (stateVersion[userId] or 0) == targetVersion then
		dirtyPlayers[userId] = nil
	else
		dirtyPlayers[userId] = true
	end

	if saveQueued[userId] or dirtyPlayers[userId] then
		saveQueued[userId] = nil
		if dirtyPlayers[userId] and not closingServer and player.Parent == Players then
			scheduleSave(player, SAVE_COOLDOWN)
		end
	end
	return true
end

local function buildQuestView(list, getterFn, starsReward)
	local out = {}
	for _, entry in ipairs(list or {}) do
		local spec = getterFn(entry.Id)
		if spec then
			local prog = math.clamp(math.floor(tonumber(entry.Progress) or 0), 0, spec.Target)
			table.insert(out, {
				Id = spec.Id,
				GoalType = spec.GoalType,
				Title = spec.Title,
				Description = spec.Description,
				Progress = prog,
				Target = spec.Target,
				Claimed = (entry.Claimed == true),
				Ready = (not entry.Claimed) and (prog >= spec.Target),
				RewardStars = starsReward,
			})
		end
	end
	return out
end

local function buildSnapshot(player)
	local userId = player.UserId
	local state = playerStates[userId]
	if not state then
		return { Success = false, Message = "Батл-Пасс ещё загружается..." }
	end
	local cycle, cycleChanged = ensureCyclesFresh(player, state, false)
	if cycleChanged then
		syncAttributes(player)
		markDirty(userId)
	end

	local now = os.time()
	local proActive = isProActive(state, now)
	local expiresAt = proActive and math.floor(tonumber(state.PremiumPassExpiresAt) or 0) or 0
	local info = BattlePassConfig.GetLevelInfo(state.Stars)
	local readyRewards = countClaimableRewards(state)
	local readyQuests = countReadyQuestsAndBonuses(state, cycle)

	return {
		Success = true,
		SeasonNumber = cycle.SeasonNumber,
		SeasonDurationDays = BattlePassConfig.SEASON_DURATION_DAYS,
		TargetCompletionDays = BattlePassConfig.TARGET_COMPLETION_DAYS,
		CatchupDays = BattlePassConfig.CATCHUP_DAYS,
		DayInSeason = cycle.DayInSeason,
		WeekInSeason = cycle.WeekInSeason,
		WeeksInSeason = cycle.WeeksInSeason,
		SecondsToNextSeason = cycle.SecondsToNextSeason,
		SecondsToNextWeek = cycle.SecondsToNextWeek,
		SecondsToNextDay = cycle.SecondsToNextDay,

		Stars = info.TotalStars,
		Level = info.Level,
		NextLevel = info.NextLevel,
		StarsInLevel = info.StarsInLevel,
		StarsNeeded = info.StarsNeeded,
		MaxLevel = BattlePassConfig.MAX_LEVEL,
		TotalStarsCap = BattlePassConfig.TOTAL_STARS,
		IsMax = info.IsMax,
		Progress = info.Progress,

		ClaimedFree = table.clone(state.ClaimedFree),
		ClaimedPaid = table.clone(state.ClaimedPaid),
		HasPremiumPass = proActive,
		PremiumPassExpiresAt = expiresAt,
		PremiumPassSecondsLeft = proActive and math.max(0, expiresAt - now) or 0,
		ProDurationDays = BattlePassConfig.BATTLE_PASS_DURATION_DAYS,
		ProductId = BattlePassConfig.GetProProductId(cycle.SeasonNumber),
		GamePassId = 0,
		PriceRobux = BattlePassConfig.BATTLE_PASS_PRICE_ROBUX,

		DailySlotsCount = BattlePassConfig.DAILY_SLOTS_COUNT,
		DailyQuestStars = BattlePassConfig.DAILY_QUEST_STARS,
		DailyBonusStars = BattlePassConfig.DAILY_BONUS_STARS,
		DailyQuests = buildQuestView(state.DailyQuests, BattlePassConfig.GetDailyQuestById, BattlePassConfig.DAILY_QUEST_STARS),
		DailyClaimedCount = countClaimedQuests(state.DailyQuests),
		DailyBonusClaimed = (state.DailyBonusDayKey == cycle.DayKey),
		DailyBonusReady = isDailyBonusReady(state, cycle),

		WeeklySlotsCount = BattlePassConfig.WEEKLY_SLOTS_COUNT,
		WeeklyQuestStars = BattlePassConfig.WEEKLY_QUEST_STARS,
		WeeklyBonusStars = BattlePassConfig.WEEKLY_BONUS_STARS,
		WeeklyQuests = buildQuestView(state.WeeklyQuests, BattlePassConfig.GetWeeklyQuestById, BattlePassConfig.WEEKLY_QUEST_STARS),
		WeeklyClaimedCount = countClaimedQuests(state.WeeklyQuests),
		WeeklyBonusClaimed = (state.WeeklyBonusWeekKey == cycle.WeekKey),
		WeeklyBonusReady = isWeeklyBonusReady(state, cycle),

		ReadyRewardsCount = readyRewards,
		ReadyQuestsCount = readyQuests,
		ReadyCount = readyRewards + readyQuests,
	}
end

local function grantRewardObject(player, reward)
	local money, crystals = getStats(player)
	if not money or not crystals then return false, "Статистика игрока не готова" end

	local function addBoost(boostId, seconds)
		if seconds <= 0 then return end
		local boostBridge = ServerStorage:FindFirstChild("CaseServerBoostBridge")
		if boostBridge and boostBridge:IsA("BindableFunction") then
			pcall(function()
				boostBridge:Invoke("GrantTimedBoost", player, boostId, seconds)
			end)
		end
	end

	local gainedMoney, gainedCrystals, gainedLuckMin, gainedMutMin = 0, 0, 0, 0
	if reward.Type == "Money" then
		local amt = math.max(0, math.floor(tonumber(reward.Amount) or 0))
		money.Value = math.min(MAX_CURRENCY, money.Value + amt)
		gainedMoney = amt
	elseif reward.Type == "Crystals" then
		local amt = math.max(0, math.floor(tonumber(reward.Amount) or 0))
		crystals.Value = math.min(MAX_CURRENCY, crystals.Value + amt)
		gainedCrystals = amt
	elseif reward.Type == "LuckBoost" then
		addBoost("LuckX2", tonumber(reward.Seconds) or 0)
		gainedLuckMin = math.floor((tonumber(reward.Seconds) or 0) / 60 + 0.5)
	elseif reward.Type == "MutationBoost" then
		addBoost("MutationSurgeX2", tonumber(reward.Seconds) or 0)
		gainedMutMin = math.floor((tonumber(reward.Seconds) or 0) / 60 + 0.5)
	elseif reward.Type == "Bundle" then
		if (tonumber(reward.Money) or 0) > 0 then
			local amt = math.floor(tonumber(reward.Money) or 0)
			money.Value = math.min(MAX_CURRENCY, money.Value + amt)
			gainedMoney = amt
		end
		if (tonumber(reward.Crystals) or 0) > 0 then
			local amt = math.floor(tonumber(reward.Crystals) or 0)
			crystals.Value = math.min(MAX_CURRENCY, crystals.Value + amt)
			gainedCrystals = amt
		end
		if (tonumber(reward.LuckSeconds) or 0) > 0 then
			addBoost("LuckX2", tonumber(reward.LuckSeconds) or 0)
			gainedLuckMin = math.floor((tonumber(reward.LuckSeconds) or 0) / 60 + 0.5)
		end
		if (tonumber(reward.MutSeconds) or 0) > 0 then
			addBoost("MutationSurgeX2", tonumber(reward.MutSeconds) or 0)
			gainedMutMin = math.floor((tonumber(reward.MutSeconds) or 0) / 60 + 0.5)
		end
	end

	local parts = {}
	if gainedMoney > 0 then table.insert(parts, "+" .. BattlePassConfig.FormatNumber(gainedMoney) .. "$") end
	if gainedCrystals > 0 then table.insert(parts, "+" .. BattlePassConfig.FormatNumber(gainedCrystals) .. " ♦") end
	if gainedLuckMin > 0 then table.insert(parts, "Удача ×2 (" .. tostring(gainedLuckMin) .. "м)") end
	if gainedMutMin > 0 then table.insert(parts, "Мутации ×2 (" .. tostring(gainedMutMin) .. "м)") end
	return true, table.concat(parts, " • ")
end

local function loadPlayer(player)
	local userId = player.UserId
	local cycle = BattlePassConfig.GetCycleInfo()
	local state = defaultState(cycle)
	local loadedOk = true
	local migrated = false

	if BpStore then
		local ok, data = pcall(function()
			return BpStore:GetAsync("User_" .. tostring(userId))
		end)
		if ok then
			if typeof(data) == "table" then
				local savedSeason = tonumber(data.SeasonIndex)
				-- Мягкая миграция с SchemaVersion 1 (где SeasonIndex ещё не сохранялся): сохраняем прогресс в текущем сезоне
				state.SeasonIndex = (savedSeason ~= nil) and math.floor(savedSeason) or cycle.SeasonIndex
				state.Stars = math.max(0, math.floor(tonumber(data.Stars) or 0))
				state.ClaimedFree = sanitizeClaimMap(data.ClaimedFree)
				state.ClaimedPaid = sanitizeClaimMap(data.ClaimedPaid)
				local savedSchema = tonumber(data.SchemaVersion) or 1
				if data.PremiumPassExpiresAt ~= nil then
					state.PremiumPassExpiresAt = math.max(0, math.floor(tonumber(data.PremiumPassExpiresAt) or 0))
				elseif data.HasPremiumPass == true then
					-- Мягкая миграция со старого Game Pass / теста v1–v2: фиксируем срок сезона (20 дней) с этого входа
					state.PremiumPassExpiresAt = os.time() + (BattlePassConfig.BATTLE_PASS_DURATION_SECONDS or 20 * 86400)
					migrated = true
				end
				state.HasPremiumPass = isProActive(state)
				state.ProcessedProReceipts = sanitizeReceiptList(data.ProcessedProReceipts)

				if savedSchema >= 2 then
					state.DailyKey = math.floor(tonumber(data.DailyKey) or -1)
					state.DailyQuests = sanitizeQuestList(data.DailyQuests, BattlePassConfig.DAILY_SLOTS_COUNT, BattlePassConfig.GetDailyQuestById) or {}
					state.DailyBonusDayKey = math.floor(tonumber(data.DailyBonusDayKey) or -1)
					state.WeekKey = math.floor(tonumber(data.WeekKey) or -1)
					state.WeeklyQuests = sanitizeQuestList(data.WeeklyQuests, BattlePassConfig.WEEKLY_SLOTS_COUNT, BattlePassConfig.GetWeeklyQuestById) or {}
					state.WeeklyBonusWeekKey = math.floor(tonumber(data.WeeklyBonusWeekKey) or -1)
				end
			end
		else
			loadedOk = false
			warn("[BattlePass] Load failed for " .. tostring(player.Name) .. "; saving disabled:", tostring(data))
		end
	end

	if not player.Parent then return end
	playerStates[userId] = state
	playerLoaded[userId] = true
	saveAllowed[userId] = loadedOk

	local _, changed = ensureCyclesFresh(player, state, false)
	if not player.Parent then return end
	syncAttributes(player)
	if changed or migrated then
		markDirty(userId)
	end
end

Players.PlayerAdded:Connect(loadPlayer)
for _, p in ipairs(Players:GetPlayers()) do
	task.spawn(loadPlayer, p)
end

Players.PlayerRemoving:Connect(function(player)
	local uid = player.UserId
	if dirtyPlayers[uid] then
		savePlayer(player, true)
	elseif saveInFlight[uid] then
		local waitStart = os.clock()
		while saveInFlight[uid] and (os.clock() - waitStart) < 12 do
			task.wait(0.05)
		end
		if dirtyPlayers[uid] then
			savePlayer(player, true)
		end
	end
	playerStates[uid] = nil
	playerLoaded[uid] = nil
	saveAllowed[uid] = nil
	claimLocks[uid] = nil
	requestCooldown[uid] = nil
	dirtyPlayers[uid] = nil
	lastSaveAt[uid] = nil
	saveInFlight[uid] = nil
	saveScheduled[uid] = nil
	saveQueued[uid] = nil
	stateVersion[uid] = nil
	lastHookPushAt[uid] = nil
	pendingHookPush[uid] = nil
end)

-- Периодическое автосохранение + мягкая смена суток/недели/сезона у игроков онлайн
task.spawn(function()
	while true do
		task.wait(30)
		for _, p in ipairs(Players:GetPlayers()) do
			local uid = p.UserId
			local state = playerStates[uid]
			if playerLoaded[uid] and state then
				local _, cycleChanged, seasonReset = ensureCyclesFresh(p, state, true)
				if cycleChanged then
					syncAttributes(p)
					markDirty(uid)
					if seasonReset then
						BattlePassEvent:FireClient(p, "Toast", string.format("🎄 Стартовал новый %d-дневный сезон Батл-Пасса! Все задания и награды обновлены!", BattlePassConfig.SEASON_DURATION_DAYS or 20))
					end
					BattlePassEvent:FireClient(p, "Updated", buildSnapshot(p))
				end
				if dirtyPlayers[uid] then
					task.spawn(savePlayer, p, false)
				end
			end
		end
	end
end)

game:BindToClose(function()
	closingServer = true
	local activePlayers = Players:GetPlayers()
	local remaining = 0
	for _, p in ipairs(activePlayers) do
		local uid = p.UserId
		if (dirtyPlayers[uid] or saveInFlight[uid]) and playerStates[uid] and playerLoaded[uid] and saveAllowed[uid] then
			remaining += 1
			task.spawn(function()
				if dirtyPlayers[uid] then
					savePlayer(p, true)
				elseif saveInFlight[uid] then
					local waitStart = os.clock()
					while saveInFlight[uid] and (os.clock() - waitStart) < 12 do
						task.wait(0.05)
					end
					if dirtyPlayers[uid] then
						savePlayer(p, true)
					end
				end
				remaining -= 1
			end)
		end
	end
	local closeStart = os.clock()
	while remaining > 0 and (os.clock() - closeStart) < 25 do
		task.wait(0.05)
	end
end)

-- =========================================================================
-- РЕАЛЬНЫЙ СЕРВЕРНЫЙ УЧЁТ 5 ЕЖЕДНЕВНЫХ И 3 ЕЖЕНЕДЕЛЬНЫХ ЗАДАНИЙ
-- =========================================================================
local function scheduleHookPush(player)
	local uid = player.UserId
	local nowClk = os.clock()
	local elapsed = nowClk - (lastHookPushAt[uid] or 0)
	if elapsed >= 0.4 then
		lastHookPushAt[uid] = nowClk
		pendingHookPush[uid] = nil
		if player.Parent and playerStates[uid] then
			BattlePassEvent:FireClient(player, "Updated", buildSnapshot(player))
		end
		return
	end
	if pendingHookPush[uid] then return end
	pendingHookPush[uid] = true
	task.delay(0.42 - elapsed, function()
		pendingHookPush[uid] = nil
		if player.Parent and playerStates[uid] then
			lastHookPushAt[uid] = os.clock()
			BattlePassEvent:FireClient(player, "Updated", buildSnapshot(player))
		end
	end)
end

EngagementHook.Event:Connect(function(goalType, player, amount)
	if typeof(player) ~= "Instance" or not player:IsA("Player") then return end
	if typeof(goalType) ~= "string" then return end
	local uid = player.UserId
	local state = playerStates[uid]
	if not playerLoaded[uid] or not state then return end

	local _, cycleChanged = ensureCyclesFresh(player, state, false)
	local step = math.max(1, math.floor(tonumber(amount) or 1))
	local progressed = cycleChanged
	local newlyCompleted = {}

	local function advanceList(list, getterFn, tag, rewardStars)
		for _, entry in ipairs(list) do
			if not entry.Claimed then
				local spec = getterFn(entry.Id)
				if spec and spec.GoalType == goalType then
					local prev = math.floor(tonumber(entry.Progress) or 0)
					if prev < spec.Target then
						local nextVal = math.min(spec.Target, prev + step)
						if nextVal ~= prev then
							entry.Progress = nextVal
							progressed = true
							if nextVal >= spec.Target then
								table.insert(newlyCompleted, string.format("%s «%s» (+%d ⭐)", tag, spec.Title, rewardStars))
							end
						end
					end
				end
			end
		end
	end

	advanceList(state.DailyQuests, BattlePassConfig.GetDailyQuestById, "Ежедневное:", BattlePassConfig.DAILY_QUEST_STARS)
	advanceList(state.WeeklyQuests, BattlePassConfig.GetWeeklyQuestById, "Еженедельное:", BattlePassConfig.WEEKLY_QUEST_STARS)

	if progressed then
		markDirty(uid)
		syncAttributes(player)
		for _, msg in ipairs(newlyCompleted) do
			BattlePassEvent:FireClient(player, "Toast", "🎯 Готово! " .. msg)
		end
		scheduleHookPush(player)
	end
end)

-- =========================================================================
-- СВЯЗКА С МАГАЗИНОМ И CASESEVER (BindableFunction)
-- Покупка Developer Product 3747326810 подтверждается в CaseServer.ProcessReceipt
-- и выдаёт личный ПРО-ПАСС на полный срок сезона (20 дней, с продлением от текущего остатка).
-- =========================================================================
BattlePassBridge.OnInvoke = function(action, player, receiptId)
	if typeof(player) ~= "Instance" or not player:IsA("Player") then
		return false
	end
	local uid = player.UserId
	local state = playerStates[uid]
	if not playerLoaded[uid] or not state then return false end

	if action == "GrantPremiumPass20d" then
		local rId = typeof(receiptId) == "string" and receiptId or ""
		if rId ~= "" and hasProcessedReceipt(state, rId) then
			syncAttributes(player)
			local savedRetry = true
			if BpStore and saveAllowed[uid] and dirtyPlayers[uid] then
				savedRetry = savePlayer(player, true)
			end
			return savedRetry
		end
		local now = os.time()
		local durationDays = BattlePassConfig.BATTLE_PASS_DURATION_DAYS or 20
		local duration = BattlePassConfig.BATTLE_PASS_DURATION_SECONDS or (durationDays * 86400)
		local base = math.max(now, tonumber(state.PremiumPassExpiresAt) or 0)
		state.PremiumPassExpiresAt = base + duration
		state.HasPremiumPass = true
		recordProcessedReceipt(state, rId)
		syncAttributes(player)
		markDirty(uid)
		local saved = savePlayer(player, true)
		BattlePassEvent:FireClient(player, "Toast", string.format("👑 ПРО-ПАСС активирован на %d дн.! Все 30 золотых наград открыты!", durationDays))
		BattlePassEvent:FireClient(player, "Updated", buildSnapshot(player))
		return saved or (not BpStore) or (not saveAllowed[uid])

	elseif action == "HasPremiumPass" then
		refreshProExpiry(player, state)
		return isProActive(state)

	elseif action == "GetProExpiresAt" then
		refreshProExpiry(player, state)
		return isProActive(state) and (tonumber(state.PremiumPassExpiresAt) or 0) or 0
	end
	return false
end

-- =========================================================================
-- REMOTE FUNCTION ДЛЯ КЛИЕНТА (с анти-дюп блокировкой!)
-- =========================================================================
BattlePassRequest.OnServerInvoke = function(player, action, arg1, arg2)
	local uid = player.UserId
	if not playerLoaded[uid] or not playerStates[uid] then
		return { Success = false, Message = "Данные Батл-Пасса загружаются..." }
	end
	local nowClk = os.clock()
	if nowClk - (requestCooldown[uid] or 0) < 0.18 then
		return { Success = false, Message = "Не так быстро." }
	end
	requestCooldown[uid] = nowClk

	local state = playerStates[uid]
	local cycle, cycleChanged = ensureCyclesFresh(player, state, false)
	if cycleChanged then
		syncAttributes(player)
		markDirty(uid)
	end

	if action == "Get" then
		return buildSnapshot(player)

	elseif action == "ClaimQuest" then
		if claimLocks[uid] then
			return { Success = false, Message = "Награда уже выдаётся..." }
		end
		local kind = tostring(arg1 or "")
		local questId = tostring(arg2 or "")
		local list, getterFn, starsReward, label
		if kind == "Daily" then
			list = state.DailyQuests
			getterFn = BattlePassConfig.GetDailyQuestById
			starsReward = BattlePassConfig.DAILY_QUEST_STARS
			label = "Ежедневное"
		elseif kind == "Weekly" then
			list = state.WeeklyQuests
			getterFn = BattlePassConfig.GetWeeklyQuestById
			starsReward = BattlePassConfig.WEEKLY_QUEST_STARS
			label = "Еженедельное"
		else
			return { Success = false, Message = "Неверный тип задания." }
		end

		local targetEntry, targetSpec = nil, nil
		for _, entry in ipairs(list) do
			if entry.Id == questId then
				targetEntry = entry
				targetSpec = getterFn(questId)
				break
			end
		end
		if not targetEntry or not targetSpec then
			return { Success = false, Message = "Задание не найдено или уже обновилось." }
		end
		if targetEntry.Claimed then
			local s = buildSnapshot(player)
			s.Success = false
			s.Message = "Награда за это задание уже забрана."
			return s
		end
		if (tonumber(targetEntry.Progress) or 0) < targetSpec.Target then
			return { Success = false, Message = "Задание ещё не выполнено." }
		end

		claimLocks[uid] = true
		-- Анти-дюп: помечаем задание забранным ДО начисления звёзд!
		targetEntry.Claimed = true
		state.Stars = math.min(MAX_STARS_CAP, state.Stars + starsReward)
		syncAttributes(player)
		markDirty(uid)
		claimLocks[uid] = nil
		scheduleSave(player)

		local snap = buildSnapshot(player)
		snap.Message = string.format("%s «%s»: +%d ⭐!", label, targetSpec.Title, starsReward)
		return snap

	elseif action == "ClaimBonus" then
		if claimLocks[uid] then
			return { Success = false, Message = "Награда уже выдаётся..." }
		end
		local kind = tostring(arg1 or "")
		if kind == "Daily" then
			if state.DailyBonusDayKey == cycle.DayKey then
				local s = buildSnapshot(player)
				s.Success = false
				s.Message = "Бонус 5/5 за сегодня уже получен."
				return s
			end
			if countClaimedQuests(state.DailyQuests) < BattlePassConfig.DAILY_SLOTS_COUNT then
				return { Success = false, Message = "Сначала забери все 5/5 ежедневных заданий!" }
			end
			claimLocks[uid] = true
			state.DailyBonusDayKey = cycle.DayKey
			local amt = BattlePassConfig.DAILY_BONUS_STARS
			state.Stars = math.min(MAX_STARS_CAP, state.Stars + amt)
			syncAttributes(player)
			markDirty(uid)
			claimLocks[uid] = nil
			scheduleSave(player)
			local snap = buildSnapshot(player)
			snap.Message = string.format("Бонус дня 5/5: +%d ⭐!", amt)
			return snap

		elseif kind == "Weekly" then
			if state.WeeklyBonusWeekKey == cycle.WeekKey then
				local s = buildSnapshot(player)
				s.Success = false
				s.Message = "Бонус 3/3 за эту неделю уже получен."
				return s
			end
			if countClaimedQuests(state.WeeklyQuests) < BattlePassConfig.WEEKLY_SLOTS_COUNT then
				return { Success = false, Message = "Сначала забери все 3/3 еженедельных задания!" }
			end
			claimLocks[uid] = true
			state.WeeklyBonusWeekKey = cycle.WeekKey
			local amt = BattlePassConfig.WEEKLY_BONUS_STARS
			state.Stars = math.min(MAX_STARS_CAP, state.Stars + amt)
			syncAttributes(player)
			markDirty(uid)
			claimLocks[uid] = nil
			scheduleSave(player)
			local snap = buildSnapshot(player)
			snap.Message = string.format("Бонус недели 3/3: +%d ⭐!", amt)
			return snap
		end
		return { Success = false, Message = "Неверный тип бонуса." }

	elseif action == "Claim" then
		if claimLocks[uid] then
			return { Success = false, Message = "Награда уже выдаётся..." }
		end
		local track = tostring(arg1 or "")
		local lvl = math.floor(tonumber(arg2) or 0)
		if (track ~= "Free" and track ~= "Paid") or lvl < 1 or lvl > BattlePassConfig.MAX_LEVEL then
			return { Success = false, Message = "Некорректная награда." }
		end
		local info = BattlePassConfig.GetLevelInfo(state.Stars)
		if lvl > info.Level then
			return { Success = false, Message = "Этот уровень ещё не открыт." }
		end
		if track == "Paid" and not isProActive(state) then
			return { Success = false, Message = string.format("Нужен активный ПРО-ПАСС (%d дн.) для получения этой награды.", BattlePassConfig.BATTLE_PASS_DURATION_DAYS or 20) }
		end
		local map = (track == "Paid") and state.ClaimedPaid or state.ClaimedFree
		local key = tostring(lvl)
		if map[key] == true then
			local s = buildSnapshot(player)
			s.Success = false
			s.Message = "Эта награда уже забрана."
			return s
		end
		local spec = BattlePassConfig.REWARDS[lvl] and BattlePassConfig.REWARDS[lvl][track]
		if not spec then
			return { Success = false, Message = "Награда не найдена." }
		end

		claimLocks[uid] = true
		map[key] = true
		local ok, desc = grantRewardObject(player, spec)
		if not ok then
			map[key] = nil
			claimLocks[uid] = nil
			return { Success = false, Message = tostring(desc) }
		end
		syncAttributes(player)
		markDirty(uid)
		claimLocks[uid] = nil
		scheduleSave(player)

		local snap = buildSnapshot(player)
		snap.Message = string.format("Ур. %d (%s): %s", lvl, track == "Paid" and "ПРО" or "Бесплатно", desc)
		return snap

	elseif action == "ClaimAll" then
		if claimLocks[uid] then
			return { Success = false, Message = "Награды уже выдаются..." }
		end
		claimLocks[uid] = true
		local info = BattlePassConfig.GetLevelInfo(state.Stars)
		local totalClaimed = 0
		local sumMoney, sumCrystals, sumLuckSec, sumMutSec = 0, 0, 0, 0

		local function accumulate(reward)
			if reward.Type == "Money" then sumMoney += (reward.Amount or 0)
			elseif reward.Type == "Crystals" then sumCrystals += (reward.Amount or 0)
			elseif reward.Type == "LuckBoost" then sumLuckSec += (reward.Seconds or 0)
			elseif reward.Type == "MutationBoost" then sumMutSec += (reward.Seconds or 0)
			elseif reward.Type == "Bundle" then
				sumMoney += (reward.Money or 0)
				sumCrystals += (reward.Crystals or 0)
				sumLuckSec += (reward.LuckSeconds or 0)
				sumMutSec += (reward.MutSeconds or 0)
			end
		end

		for lvl = 1, info.Level do
			local key = tostring(lvl)
			if not state.ClaimedFree[key] and BattlePassConfig.REWARDS[lvl] and BattlePassConfig.REWARDS[lvl].Free then
				state.ClaimedFree[key] = true
				accumulate(BattlePassConfig.REWARDS[lvl].Free)
				totalClaimed += 1
			end
			if isProActive(state) and not state.ClaimedPaid[key] and BattlePassConfig.REWARDS[lvl] and BattlePassConfig.REWARDS[lvl].Paid then
				state.ClaimedPaid[key] = true
				accumulate(BattlePassConfig.REWARDS[lvl].Paid)
				totalClaimed += 1
			end
		end

		if totalClaimed > 0 then
			grantRewardObject(player, {
				Type = "Bundle",
				Money = sumMoney,
				Crystals = sumCrystals,
				LuckSeconds = sumLuckSec,
				MutSeconds = sumMutSec,
			})
			syncAttributes(player)
			markDirty(uid)
			scheduleSave(player)
		end
		claimLocks[uid] = nil

		local snap = buildSnapshot(player)
		if totalClaimed > 0 then
			local parts = {}
			if sumMoney > 0 then table.insert(parts, "+" .. BattlePassConfig.FormatNumber(sumMoney) .. "$") end
			if sumCrystals > 0 then table.insert(parts, "+" .. BattlePassConfig.FormatNumber(sumCrystals) .. " ♦") end
			if sumLuckSec > 0 then table.insert(parts, "Удача ×2 +" .. tostring(math.floor(sumLuckSec / 60)) .. "м") end
			if sumMutSec > 0 then table.insert(parts, "Мутации ×2 +" .. tostring(math.floor(sumMutSec / 60)) .. "м") end
			snap.Message = string.format("Забрано наград: %d (%s)", totalClaimed, table.concat(parts, " • "))
		else
			snap.Message = "Пока нет доступных наград."
		end
		return snap

	elseif action == "StudioTestUnlockPro" then
		if RunService:IsStudio() and BattlePassConfig.GetProProductId(cycle.SeasonNumber) <= 0 then
			local durDays = BattlePassConfig.BATTLE_PASS_DURATION_DAYS or 20
			state.PremiumPassExpiresAt = os.time() + (BattlePassConfig.BATTLE_PASS_DURATION_SECONDS or durDays * 86400)
			state.HasPremiumPass = true
			syncAttributes(player)
			local snap = buildSnapshot(player)
			snap.Message = string.format("[Studio Test] ПРО-ПАСС активирован на %d дней (тест без списания Robux).", durDays)
			return snap
		end
		return { Success = false, Message = "Задай BATTLE_PASS_PRODUCT_ID в BattlePassConfig." }
	end

	return { Success = false, Message = "Неизвестное действие Батл-Пасса." }
end

-- =========================================================================
-- ЗОНА ВЗАИМОДЕЙСТВИЯ У МОДЕЛИ Workspace["Christmas tree"]
-- БЕЗ кислотных залитых цилиндров и БЕЗ кривого BillboardGui над кроной!
-- Тонкий контурный круг (64 сегмента по земле Raycast) рисуется клиентом
-- по точному эталону PiggyBankContour / UpgraderContour.
-- =========================================================================
local function findChristmasTree()
	local direct = Workspace:FindFirstChild(BattlePassConfig.TREE_MODEL_NAME, true)
	if direct and (direct:IsA("Model") or direct:IsA("BasePart")) then
		return direct
	end
	local targetLower = string.lower(BattlePassConfig.TREE_MODEL_NAME)
	for _, desc in ipairs(Workspace:GetDescendants()) do
		if (desc:IsA("Model") or desc:IsA("BasePart")) and string.lower(desc.Name) == targetLower then
			return desc
		end
	end
	return nil
end

local function attachAnchorToTree(tree)
	if not tree or tree:GetAttribute("BattlePassRingAttached") == true then return end
	tree:SetAttribute("BattlePassRingAttached", true)

	for _, name in ipairs({ "BattlePassRingZone", "BattlePassBillboard" }) do
		local oldW = Workspace:FindFirstChild(name)
		if oldW then oldW:Destroy() end
		local oldT = tree:FindFirstChild(name, true)
		if oldT then oldT:Destroy() end
	end

	local cf, sz
	if tree:IsA("Model") then
		cf, sz = tree:GetBoundingBox()
	else
		cf, sz = tree.CFrame, tree.Size
	end
	local radius = math.clamp(math.sqrt(sz.X * sz.X + sz.Z * sz.Z) * 0.5 + 1.5, 10, 26)
	local baseY = cf.Position.Y - sz.Y * 0.5 + 0.5
	tree:SetAttribute("BattlePassInteractRadius", radius)
	tree:SetAttribute("BattlePassInteractCenter", Vector3.new(cf.Position.X, baseY, cf.Position.Z))

	local oldPrompt = tree:FindFirstChild("OpenBattlePassPrompt", true)
	if oldPrompt then oldPrompt:Destroy() end
	local anchor = Instance.new("Part")
	anchor.Name = "BattlePassPromptAnchor"
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanQuery = false
	anchor.CanTouch = false
	anchor.Transparency = 1
	anchor.Size = Vector3.new(1, 1, 1)
	anchor.Position = Vector3.new(cf.Position.X, baseY + 1.5, cf.Position.Z)
	anchor.Parent = tree

	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "OpenBattlePassPrompt"
	prompt.ActionText = "Открыть Батл-Пасс"
	prompt.ObjectText = "Новогодний Батл-Пасс"
	prompt.KeyboardKeyCode = Enum.KeyCode.E
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = math.max(12, radius)
	prompt.RequiresLineOfSight = false
	prompt.Parent = anchor
	prompt.Triggered:Connect(function(player)
		BattlePassEvent:FireClient(player, "Open")
	end)

	print(string.format("[BattlePass] Чистая зона закреплена у '%s' (без BillboardGui и залитых дисков, радиус=%.1f)", tree:GetFullName(), radius))
end

task.spawn(function()
	local tree = findChristmasTree()
	if tree then
		attachAnchorToTree(tree)
		return
	end
	warn("[BattlePass] Модель 'Christmas tree' пока не найдена в Workspace — жду появления...")
	local conn
	conn = Workspace.DescendantAdded:Connect(function(desc)
		if string.lower(desc.Name) == string.lower(BattlePassConfig.TREE_MODEL_NAME) and (desc:IsA("Model") or desc:IsA("BasePart")) then
			task.wait(0.2)
			attachAnchorToTree(desc)
			if conn then conn:Disconnect() end
		end
	end)
end)
