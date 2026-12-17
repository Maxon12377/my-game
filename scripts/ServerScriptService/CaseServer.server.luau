--[[
	CaseServer.lua
	Тип: Script (серверный)
	Где лежит: ServerScriptService
	Назначение: главный сервер кейс-симулятора — сохранение профиля (DataStore), экономика
	(деньги/кристаллы), открытие кейсов и рулетка, износ/мутации, инвентарь, автопродажа,
	бесплатные кейсы и кулдауны, аукцион, магазин улучшений (кристаллы + Robux GamePass),
	Developer Products (кристаллы и временные бусты), админ-команды, профиль игрока, мосты
	TradeInventoryBridge / PiggyBankBridge, хуки EngagementHook.

	Зависимости:
	- ReplicatedStorage.CasesData (есть)
	- ModuleScript MutationService или MutationServise (в ReplicatedStorage или ServerScriptService)
	- ServerStorage.LeaderboardEvent (создаётся LeaderboardServer; здесь только WaitForChild)
	- ServerStorage.PiggyBankBridge (создаём; обработчики действий внутри)
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local ServerStorage = game:GetService("ServerStorage")
local HttpService = game:GetService("HttpService")
local DataStoreService = game:GetService("DataStoreService")
local MarketplaceService = game:GetService("MarketplaceService")
local RunService = game:GetService("RunService")
local TextService = game:GetService("TextService")

-- ══════════════════════════════════════════════════════════════════════════
--  [ECONOMY 4] ЕДИНЫЙ КОНФИГ ЭКОНОМИКИ
--  Все числа баланса (удача, износ, клик, лимиты) берутся из
--  ReplicatedStorage.EconomyConfig. Ролл, выдача и цены считаются ТОЛЬКО
--  здесь, на сервере: клиент присылает максимум «сколько открыть».
--  Если модуль не положили — работают безопасные встроенные значения.
-- ══════════════════════════════════════════════════════════════════════════
local EconomyConfig
do
	local module = ReplicatedStorage:FindFirstChild("EconomyConfig")
	if module and module:IsA("ModuleScript") then
		local ok, result = pcall(require, module)
		if ok and typeof(result) == "table" then
			EconomyConfig = result
			print(("[CaseServer] EconomyConfig %s загружен"):format(tostring(result.Version)))
		else
			warn("[CaseServer] EconomyConfig не загрузился: " .. tostring(result))
		end
	else
		warn("[CaseServer] ReplicatedStorage.EconomyConfig не найден — используются встроенные значения.")
	end
end

-- Сводка баланса в Output при старте сервера: видно, что реально применяется
if EconomyConfig and EconomyConfig.Describe then
	local ok, text = pcall(EconomyConfig.Describe)
	if ok and typeof(text) == "string" then
		print(text)
	end
end

local function econNumber(section, key, fallback)
	local table_ = EconomyConfig and EconomyConfig[section]
	if typeof(table_) == "table" then
		local value = tonumber(table_[key])
		if value then
			return value
		end
	end
	return fallback
end

-- [FIX 1] Раньше здесь был WaitForChild без таймаута: если модуль забыли
-- положить в ReplicatedStorage, CaseServer висел молча и тянул за собой
-- Tradeserver (он ждёт TradeInventoryBridge). Теперь — понятная ошибка в Output.
local CasesDataModule = ReplicatedStorage:FindFirstChild("CasesData")
if not CasesDataModule then
	CasesDataModule = ReplicatedStorage:FindFirstChild("CaseData")
end
if not CasesDataModule then
	error("[CaseServer] В ReplicatedStorage нет ModuleScript CasesData (файл CaseData.txt) — сервер дальше стартовать не может.")
end
if not CasesDataModule:IsA("ModuleScript") then
	error("[CaseServer] " .. CasesDataModule:GetFullName() .. " должен быть ModuleScript")
end
local CasesData = require(CasesDataModule)
-- Ищем модуль по всему дереву в обеих служебных папках и учитываем
-- возможную опечатку в имени исходного файла: MutationServise.txt.
local mutationServiceModule = ReplicatedStorage:FindFirstChild("MutationService", true)
	or ServerScriptService:FindFirstChild("MutationService", true)
	or ReplicatedStorage:FindFirstChild("MutationServise", true)
	or ServerScriptService:FindFirstChild("MutationServise", true)
if not mutationServiceModule then
	error("[CaseServer] Не найден ModuleScript MutationService/MutationServise в ReplicatedStorage или ServerScriptService")
end
if not mutationServiceModule:IsA("ModuleScript") then
	error("[CaseServer] Объект " .. mutationServiceModule:GetFullName() .. " должен быть ModuleScript")
end
local MutationService = require(mutationServiceModule)
print("[CaseServer] MutationService загружен из " .. mutationServiceModule:GetFullName())
-- Отдельный профиль-хранилище для локальных тестов Studio: игроки F7 не читают
-- и не перезаписывают live-профили. Опубликованный сервер использует прежний store.
local PlayerDataStore = DataStoreService:GetDataStore(
	RunService:IsStudio() and "CaseSimulator_PlayerData_StudioTest_v1" or "CaseSimulator_PlayerData_v1"
)
-- Серверный x2 сохраняется только между F5-запусками Studio.
-- В опубликованной игре буст остаётся привязан к текущему серверному экземпляру.
local StudioServerLuckBoostStore
if RunService:IsStudio() then
	local ok, store = pcall(function()
		return DataStoreService:GetDataStore("CaseSimulator_ServerLuckX2_StudioTest_v1")
	end)
	if ok then
		StudioServerLuckBoostStore = store
	else
		warn("[Studio ServerLuck] Не удалось открыть отдельный DataStore: " .. tostring(store))
	end
end
local STUDIO_SERVER_LUCK_BOOST_KEY = "Place_" .. tostring(game.PlaceId) .. "_ServerLuckX2"
local serverLuckBoostRestoreComplete = StudioServerLuckBoostStore == nil
-- [FIX 0] Порядок загрузки серверных скриптов не гарантирован, а
-- WaitForChild() без таймаута на отсутствующем объекте вешает весь скрипт
-- навсегда. Эти пять объектов создаются вручную в ReplicatedStorage /
-- ServerStorage (или другим скриптом) — теперь ищем, а если их нет, создаём.
local function ensureShared(name, className, parent, quiet)
	local container = parent or ReplicatedStorage
	local existing = container:FindFirstChild(name)
	if existing then
		return existing
	end
	local created = Instance.new(className)
	created.Name = name
	created.Parent = container
	if not quiet then
		warn(("[CaseServer] %s \"%s\" не найден — создан автоматически"):format(className, name))
	end
	return created
end

-- LeaderboardEvent штатно создаёт LeaderboardServer в ServerStorage.
-- Порядок загрузки серверных скриптов не гарантирован, поэтому здесь объект
-- создаётся ТИХО (quiet = true): LeaderboardServer затем подхватит уже
-- существующий через FindFirstChild и подключит свои обработчики.
-- Предупреждения «не найден — создан автоматически» в Output больше не будет:
-- это штатная ситуация, а не ошибка.
local LeaderboardEvent = ensureShared("LeaderboardEvent", "BindableEvent", ServerStorage, true)

local EngagementHook = ServerStorage:FindFirstChild("EngagementHook")
if not EngagementHook then
	EngagementHook = Instance.new("BindableEvent")
	EngagementHook.Name = "EngagementHook"
	EngagementHook.Parent = ServerStorage
end

local OpenCaseEvent = ensureShared("OpenCaseEvent", "RemoteEvent")
local EarnMoneyEvent = ensureShared("EarnMoneyEvent", "RemoteEvent")
local SelectCaseEvent = ensureShared("SelectCaseEvent", "RemoteEvent")
local InventoryEvent = ensureShared("InventoryEvent", "RemoteEvent")

local ProfileRequest = ReplicatedStorage:FindFirstChild("ProfileRequest")
if not ProfileRequest then
	ProfileRequest = Instance.new("RemoteFunction")
	ProfileRequest.Name = "ProfileRequest"
	ProfileRequest.Parent = ReplicatedStorage
end
local profileRequestTimes = {}
-- Профили, у которых копилка не загрузилась с первого раза (State-обработчик ещё не готов)
local pendingPiggyLoad = {}

local function getOrCreateRemoteEvent(name)
	local remote = ReplicatedStorage:FindFirstChild(name)
	if not remote then
		remote = Instance.new("RemoteEvent")
		remote.Name = name
		remote.Parent = ReplicatedStorage
	end
	return remote
end

local function getOrCreateBindableFunction(name)
	local bf = ServerStorage:FindFirstChild(name)
	if not bf then
		bf = Instance.new("BindableFunction")
		bf.Name = name
		bf.Parent = ServerStorage
	end
	return bf
end

local AdminCommandEvent = getOrCreateRemoteEvent("AdminCommandEvent")
local PiggyBankBridge = getOrCreateBindableFunction("PiggyBankBridge")
local EngagementNotify = getOrCreateRemoteEvent("EngagementNotify")

local ADMIN_USER_IDS = {
	[9335780533] = true,
	[1307447529] = true,
}

-- Базовая выплата и интервал из EconomyConfig; активное событие умножает доход.
-- Зоны на выплату не влияют.
local CLICK_REWARD = math.max(0, math.floor(econNumber("Economy", "ClickReward", 5)))
local CLICK_COOLDOWN = math.max(0.09, econNumber("Economy", "ClickCooldown", 0.09))
local MAX_CURRENCY_CHANGE = econNumber("Economy", "MaxCurrencyChange", 1000000000)
local MAX_ITEM_PRICE = econNumber("Economy", "MaxItemPrice", 25000000)
local OPEN_MIN_INTERVAL = econNumber("Economy", "OpenMinInterval", 0.45)
local MAX_OPENS_PER_REQUEST = econNumber("Economy", "MaxOpensPerRequest", 3)
local HARD_MAX_OPENS_PER_REQUEST = math.clamp(math.floor(econNumber("Economy", "MaxOpensHardCap", 10)), 1, 10)

local function getMaxOpensPerRequest()
	local attr = tonumber(ReplicatedStorage:GetAttribute("MaxCaseOpenCount"))
	if attr and attr == attr and attr ~= math.huge and attr ~= -math.huge and attr >= 1 then
		return math.clamp(math.floor(attr), 1, HARD_MAX_OPENS_PER_REQUEST)
	end
	return math.clamp(math.floor(MAX_OPENS_PER_REQUEST), 1, HARD_MAX_OPENS_PER_REQUEST)
end

local function isFastSpinActiveServer()
	local endsAt = tonumber(ReplicatedStorage:GetAttribute("FastSpinEndsAt")) or 0
	return endsAt > os.time()
end
local MAX_LUCK_MULTIPLIER = (EconomyConfig and EconomyConfig.Luck and tonumber(EconomyConfig.Luck.MaxRaw)) or 1000

local SERVER_LUCK_MULTIPLIER = 1.0
-- Сервер событий может восстановить активный ивент раньше этого скрипта.
-- Не перезаписываем уже выставленную им удачу при запуске CaseServer.
if ReplicatedStorage:GetAttribute("ServerLuckMultiplier") == nil then
	ReplicatedStorage:SetAttribute("ServerLuckMultiplier", SERVER_LUCK_MULTIPLIER)
end

-- Степени износа: чем меньше износ, тем выше цена; чем выше износ, тем ниже цена
local WEAR_TIERS = (EconomyConfig and typeof(EconomyConfig.Wear) == "table" and #EconomyConfig.Wear > 0 and EconomyConfig.Wear) or {
	{
		Id = "FN",
		Short = "FN",
		Name = "Factory New (FN)",
		Weight = 10,
		PriceMultiplier = 1.50,
		Color = Color3.fromRGB(102, 248, 162),
	},
	{
		Id = "MW",
		Short = "MW",
		Name = "Minimal Wear (MW)",
		Weight = 22,
		PriceMultiplier = 1.20,
		Color = Color3.fromRGB(122, 218, 255),
	},
	{
		Id = "FT",
		Short = "FT",
		Name = "Field-Tested (FT)",
		Weight = 34,
		PriceMultiplier = 1.00,
		Color = Color3.fromRGB(228, 234, 246),
	},
	{
		Id = "WW",
		Short = "WW",
		Name = "Well-Worn (WW)",
		Weight = 20,
		PriceMultiplier = 0.75,
		Color = Color3.fromRGB(255, 196, 92),
	},
	{
		Id = "BS",
		Short = "BS",
		Name = "Battle-Scarred (BS)",
		Weight = 14,
		PriceMultiplier = 0.55,
		Color = Color3.fromRGB(245, 118, 108),
	},
}

local WEAR_BY_ID = {}
for _, tier in ipairs(WEAR_TIERS) do
	WEAR_BY_ID[tier.Id] = tier
end

local function pickRandomWear()
	local total = 0
	for _, tier in ipairs(WEAR_TIERS) do
		total += math.max(0, tonumber(tier.Weight) or 0)
	end
	if total <= 0 then
		return WEAR_TIERS[3]
	end
	local roll = math.random() * total
	local acc = 0
	for _, tier in ipairs(WEAR_TIERS) do
		acc += math.max(0, tonumber(tier.Weight) or 0)
		if roll <= acc then
			return tier
		end
	end
	return WEAR_TIERS[#WEAR_TIERS]
end

local function applyWearToItem(item, wearTier)
	if typeof(item) ~= "table" then return item end
	local tier = wearTier or WEAR_BY_ID[tostring(item.WearId or "")] or WEAR_TIERS[3]
	local wearMult = tonumber(tier.PriceMultiplier) or 1
	local basePrice = math.max(0, tonumber(item.BasePrice) or tonumber(item.Price) or 0)
	local mutMult = math.max(1, tonumber(item.MutationMultiplier) or 1)

	local finalPrice = math.max(1, math.floor(basePrice * wearMult * mutMult + 0.5))
	item.BasePrice = basePrice
	item.WearId = tier.Id
	item.WearShort = tier.Short
	item.WearName = tier.Name
	item.WearMultiplier = wearMult
	item.WearColor = {tier.Color.R, tier.Color.G, tier.Color.B}
	item.Price = finalPrice
	return item
end

local lastClickTime = {}
local lastOpenAt = {} -- [ECONOMY 7] антиспам открытий кейсов
local playerSelectedCase = {}
local playerInventories = {}
local playerLuckMultiplier = {}
local playerAutoSellLimit = {}
local playerAutoSellRarity = {}
local BASE_MAX_INVENTORY_ITEMS = math.max(50, math.floor(econNumber("Economy", "MaxInventoryItems", 500)))
local AUTO_SELL_RARITY_RANK = {
	["Ширпотреб"] = 1,
	["Армейское качество"] = 1,
	["Запрещённое"] = 2,
	["Засекреченное"] = 2,
	["Тайное"] = 3,
	["Редкий предмет"] = 4,
	["Нож"] = 4,
	["Перчатки"] = 4,
}
local playerDataLoaded = {}
local playerDataDirty = {}
local playerDataRevision = {}
local savingPlayers = {}
local lastSaveAt = {}
local moneyChangedConnections = {}
local inventoryRespawnConnections = {} -- resync custom inventory after character respawn
local playerUpgrades = {}
local playerGamePasses = {}
local playerTimedBoosts = {}
local serverTimedBoosts = {
	ServerLuckX2 = {EndsAt = 0, TotalSeconds = 0},
	MegaMutationsServer = {EndsAt = 0, TotalSeconds = 0},
}
local lastBoostCheckpoint = {}
local playerFreeCooldowns = {}
local freeOpenLocks = {}
local processedDeveloperReceipts = {}
local upgradeRequestAt = {}
local upgradeBuyAt = {}
local lastUpgradeRecheckAt = {}
local upgradePurchaseLocks = {}
local getStats, syncInventory, markDataDirty, savePlayerData

local MIN_SAVE_INTERVAL = 20
local AUTOSAVE_INTERVAL = 120
local DATASTORE_RETRIES = 3

local function syncAutoSellAttribute(player)
	if not player then return end
	local limit = math.max(0, math.floor(tonumber(playerAutoSellLimit[player.UserId]) or 0))
	player:SetAttribute("AutoSellMaxPrice", limit)
end

local function syncFreeCooldowns(player)
	if not player then return end
	local map = playerFreeCooldowns[player.UserId] or {}
	local clean = {}
	for caseId, ts in pairs(map) do
		if typeof(caseId) == "string" and tonumber(ts) then
			clean[caseId] = math.floor(tonumber(ts))
		end
	end
	player:SetAttribute("FreeCooldownsJson", HttpService:JSONEncode(clean))
end

local UPGRADE_CONFIG = {
	Luck20 = {Name = "Удача +20%", CrystalPrice = 500, GamePassId = 2113216992},
	AuctionUnlimited = {Name = "Аукцион без ограничений", CrystalPrice = 1000, GamePassId = 2114152986},
	PiggyX3 = {Name = "Копилка ×3", CrystalPrice = 750, GamePassId = 2114578989},
	VIP = {Name = "VIP-Статус", CrystalPrice = 2500, GamePassId = 2126754813},
	TurboSpin = {Name = "Турбо-прокрут навсегда", CrystalPrice = 1600, GamePassId = 2125591527},
	BottomlessInv = {Name = "Бездонный инвентарь (+150)", CrystalPrice = 1200, GamePassId = 2126612861},
	SmartAutoSell = {Name = "Умный авто-продавец", CrystalPrice = 1400, GamePassId = 2123540031},
	UpgradeMaster = {Name = "Мастер апгрейда (+8%)", CrystalPrice = 1900, GamePassId = 2124021158},
	MultiOpenPlus2 = {Name = "Мульти-открытие (+2 кейса)", CrystalPrice = 1800, GamePassId = 2123743371},
}

-- Отдельный конфиг временных бустов. ProductId используются в ProcessReceipt,
-- цены Robux должны быть такими же в Creator Dashboard.
local TEMP_BOOST_CONFIG = {
	LuckX2 = {
		Name = "Удача x2",
		Scope = "Player",
		Multiplier = 2,
		DurationSeconds = 15 * 60,
		CrystalPrice = 150,
		RobuxPrice = 19,
		ProductId = 3745168330,
		EndAttribute = "ShopLuckX2EndAt",
		TotalAttribute = "ShopLuckX2TotalSeconds",
	},
	PiggyX2 = {
		Name = "Копилка x2",
		Scope = "Player",
		Multiplier = 2,
		DurationSeconds = 30 * 60,
		CrystalPrice = 200,
		RobuxPrice = 25,
		ProductId = 3745168502,
		EndAttribute = "ShopPiggyX2EndAt",
		TotalAttribute = "ShopPiggyX2TotalSeconds",
	},
	ServerLuckX2 = {
		Name = "Удача сервера x2",
		Scope = "Server",
		Multiplier = 2,
		DurationSeconds = 15 * 60,
		CrystalPrice = 400,
		RobuxPrice = 45,
		ProductId = 3745168669,
		EndAttribute = "ShopServerLuckX2EndAt",
		TotalAttribute = "ShopServerLuckX2TotalSeconds",
		MultiplierAttribute = "ShopServerLuckX2Multiplier",
	},
	FastSpinPersonal = {
		Name = "Быстрый прокрут",
		Scope = "Player",
		Multiplier = 2.5,
		DurationSeconds = 20 * 60,
		CrystalPrice = 180,
		RobuxPrice = 25,
		ProductId = 3746853010,
		EndAttribute = "ShopFastSpinEndAt",
		TotalAttribute = "ShopFastSpinTotalSeconds",
	},
	MutationSurgeX2 = {
		Name = "Всплеск мутаций x2",
		Scope = "Player",
		Multiplier = 2,
		DurationSeconds = 15 * 60,
		CrystalPrice = 250,
		RobuxPrice = 29,
		ProductId = 3746853205,
		EndAttribute = "ShopMutationX2EndAt",
		TotalAttribute = "ShopMutationX2TotalSeconds",
	},
	UpgradeFocus = {
		Name = "Фокус апгрейда +10%",
		Scope = "Player",
		Multiplier = 1.1,
		DurationSeconds = 20 * 60,
		CrystalPrice = 300,
		RobuxPrice = 35,
		ProductId = 3746853319,
		EndAttribute = "ShopUpgradeFocusEndAt",
		TotalAttribute = "ShopUpgradeFocusTotalSeconds",
	},
	MegaMutationsServer = {
		Name = "Мега-мутации сервера x2",
		Scope = "Server",
		Multiplier = 2,
		DurationSeconds = 15 * 60,
		CrystalPrice = 450,
		RobuxPrice = 49,
		ProductId = 3746853531,
		EndAttribute = "ShopServerMutX2EndAt",
		TotalAttribute = "ShopServerMutX2TotalSeconds",
		MultiplierAttribute = "ShopServerMutX2Multiplier",
	},
}

local BOOST_PRODUCT_CONFIG = {}
for boostId, config in pairs(TEMP_BOOST_CONFIG) do
	local productId = tonumber(config.ProductId) or 0
	if productId > 0 then
		BOOST_PRODUCT_CONFIG[productId] = boostId
	end
end

local MAX_SAVED_BOOST_SECONDS = 365 * 24 * 60 * 60
local BOOST_SAVE_CHECKPOINT_SECONDS = 30

local CRYSTAL_PRODUCT_CONFIG = {
	[3741744769] = 100,
	[3741745078] = 200,
	[3741745328] = 500,
	[3741745401] = 1000,
	[3741746519] = 5000,
	[3741746567] = 10000,
}

local function makeEmptyPlayerTimedBoosts()
	return {
		LuckX2 = {Remaining = 0, EndsAt = 0, TotalSeconds = 0},
		PiggyX2 = {Remaining = 0, EndsAt = 0, TotalSeconds = 0},
		FastSpinPersonal = {Remaining = 0, EndsAt = 0, TotalSeconds = 0},
		MutationSurgeX2 = {Remaining = 0, EndsAt = 0, TotalSeconds = 0},
		UpgradeFocus = {Remaining = 0, EndsAt = 0, TotalSeconds = 0},
	}
end

local function ensurePlayerTimedBoosts(userId)
	if not playerTimedBoosts[userId] then
		playerTimedBoosts[userId] = makeEmptyPlayerTimedBoosts()
	end
	return playerTimedBoosts[userId]
end

local function getPlayerBoostRemaining(userId, boostId, now)
	local boostMap = ensurePlayerTimedBoosts(userId)
	local boost = boostMap[boostId]
	if not boost then return 0 end
	local endAt = tonumber(boost.EndsAt) or 0
	if endAt > 0 then
		return math.max(0, endAt - (tonumber(now) or os.time()))
	end
	return math.max(0, tonumber(boost.Remaining) or 0)
end

local function getServerBoostRemaining(boostId, now)
	local boost = serverTimedBoosts[boostId]
	if not boost then return 0 end
	local endAt = tonumber(boost.EndsAt) or 0
	return math.max(0, endAt - (tonumber(now) or os.time()))
end

local function getPlayerBoostMultiplier(userId, boostId)
	local config = TEMP_BOOST_CONFIG[boostId]
	if not config or config.Scope ~= "Player" then return 1 end
	return getPlayerBoostRemaining(userId, boostId) > 0 and (tonumber(config.Multiplier) or 1) or 1
end

local function getServerBoostMultiplier(boostId)
	local config = TEMP_BOOST_CONFIG[boostId]
	if not config or config.Scope ~= "Server" then return 1 end
	return getServerBoostRemaining(boostId) > 0 and (tonumber(config.Multiplier) or 1) or 1
end

local function syncPlayerBoostAttributes(player)
	if not player then return end
	local userId = player.UserId
	local boostMap = ensurePlayerTimedBoosts(userId)
	for boostId, config in pairs(TEMP_BOOST_CONFIG) do
		if config.Scope == "Player" then
			local boost = boostMap[boostId] or {Remaining = 0, EndsAt = 0, TotalSeconds = 0}
			player:SetAttribute(config.EndAttribute, tonumber(boost.EndsAt) or 0)
			player:SetAttribute(config.TotalAttribute, tonumber(boost.TotalSeconds) or 0)
		end
	end
end

local function syncServerBoostAttributes()
	for boostId, config in pairs(TEMP_BOOST_CONFIG) do
		if config.Scope == "Server" then
			local boost = serverTimedBoosts[boostId] or {EndsAt = 0, TotalSeconds = 0}
			local active = getServerBoostRemaining(boostId) > 0
			ReplicatedStorage:SetAttribute(config.EndAttribute, active and (tonumber(boost.EndsAt) or 0) or 0)
			ReplicatedStorage:SetAttribute(config.TotalAttribute, active and (tonumber(boost.TotalSeconds) or 0) or 0)
			if config.MultiplierAttribute then
				ReplicatedStorage:SetAttribute(config.MultiplierAttribute, active and (tonumber(config.Multiplier) or 1) or 1)
			end
		end
	end
end

local function saveStudioServerLuckBoostState()
	if not StudioServerLuckBoostStore then return true end
	local boost = serverTimedBoosts.ServerLuckX2 or {EndsAt = 0, TotalSeconds = 0}
	local endAt = math.floor(tonumber(boost.EndsAt) or 0)
	local payload
	if endAt > os.time() then
		payload = {
			Version = 1,
			EndsAt = endAt,
			TotalSeconds = math.max(0, math.floor(tonumber(boost.TotalSeconds) or (endAt - os.time()))),
		}
	end

	local lastError
	for attempt = 1, DATASTORE_RETRIES do
		local ok, err = pcall(function()
			if payload then
				StudioServerLuckBoostStore:SetAsync(STUDIO_SERVER_LUCK_BOOST_KEY, payload)
			else
				StudioServerLuckBoostStore:RemoveAsync(STUDIO_SERVER_LUCK_BOOST_KEY)
			end
		end)
		if ok then return true end
		lastError = err
		warn("[Studio ServerLuck] Сохранение не удалось (попытка " .. attempt .. "): " .. tostring(err))
		if attempt < DATASTORE_RETRIES then task.wait(attempt) end
	end
	return false, lastError
end

local function restoreStudioServerLuckBoostState()
	if not StudioServerLuckBoostStore then
		serverLuckBoostRestoreComplete = true
		syncServerBoostAttributes()
		return
	end

	local saved
	local loaded = false
	local lastError
	for attempt = 1, DATASTORE_RETRIES do
		local ok, result = pcall(function()
			return StudioServerLuckBoostStore:GetAsync(STUDIO_SERVER_LUCK_BOOST_KEY)
		end)
		if ok then
			saved = result
			loaded = true
			break
		end
		lastError = result
		warn("[Studio ServerLuck] Загрузка не удалась (попытка " .. attempt .. "): " .. tostring(result))
		if attempt < DATASTORE_RETRIES then task.wait(attempt) end
	end

	if loaded and typeof(saved) == "table" then
		local endAt = math.floor(tonumber(saved.EndsAt) or 0)
		if endAt > os.time() then
			serverTimedBoosts.ServerLuckX2 = {
				EndsAt = endAt,
				TotalSeconds = math.max(0, math.floor(tonumber(saved.TotalSeconds) or (endAt - os.time()))),
			}
		else
			serverTimedBoosts.ServerLuckX2 = {EndsAt = 0, TotalSeconds = 0}
			pcall(function() StudioServerLuckBoostStore:RemoveAsync(STUDIO_SERVER_LUCK_BOOST_KEY) end)
		end
	elseif not loaded then
		warn("[Studio ServerLuck] Состояние не загружено; для сохранения между F5 включи Studio Access to API Services. Последняя ошибка: " .. tostring(lastError))
	end

	syncServerBoostAttributes()
	serverLuckBoostRestoreComplete = true
end

syncServerBoostAttributes()
if StudioServerLuckBoostStore then
	serverLuckBoostRestoreComplete = false
	task.spawn(restoreStudioServerLuckBoostState)
end

local function serializePlayerTimedBoosts(userId)
	local saved = {}
	local boostMap = ensurePlayerTimedBoosts(userId)
	for boostId, config in pairs(TEMP_BOOST_CONFIG) do
		if config.Scope == "Player" then
			local remaining = math.clamp(math.floor(getPlayerBoostRemaining(userId, boostId) + 0.5), 0, MAX_SAVED_BOOST_SECONDS)
			local boost = boostMap[boostId] or {}
			if remaining > 0 then
				saved[boostId] = {
					RemainingSeconds = remaining,
					TotalSeconds = math.clamp(math.floor(tonumber(boost.TotalSeconds) or remaining), remaining, MAX_SAVED_BOOST_SECONDS),
				}
			else
				saved[boostId] = {RemainingSeconds = 0, TotalSeconds = 0}
			end
		end
	end
	return saved
end

local function restorePlayerTimedBoosts(player, saved)
	local userId = player.UserId
	local boostMap = makeEmptyPlayerTimedBoosts()
	local now = os.time()
	for boostId, config in pairs(TEMP_BOOST_CONFIG) do
		if config.Scope == "Player" then
			local entry = typeof(saved) == "table" and saved[boostId] or nil
			local remaining = 0
			local total = 0
			if typeof(entry) == "table" then
				remaining = math.clamp(math.floor(tonumber(entry.RemainingSeconds) or 0), 0, MAX_SAVED_BOOST_SECONDS)
				total = math.clamp(math.floor(tonumber(entry.TotalSeconds) or remaining), remaining, MAX_SAVED_BOOST_SECONDS)
			end
			boostMap[boostId] = {
				Remaining = remaining,
				EndsAt = remaining > 0 and (now + remaining) or 0,
				TotalSeconds = remaining > 0 and math.max(total, remaining) or 0,
			}
		end
	end
	playerTimedBoosts[userId] = boostMap
	lastBoostCheckpoint[userId] = now
	syncPlayerBoostAttributes(player)
end

local function getBoostSnapshot(player)
	local now = os.time()
	local snapshot = {}
	local activeCount = 0
	for boostId, config in pairs(TEMP_BOOST_CONFIG) do
		local remaining, endAt, total
		if config.Scope == "Player" then
			local boost = ensurePlayerTimedBoosts(player.UserId)[boostId]
			remaining = getPlayerBoostRemaining(player.UserId, boostId, now)
			endAt = remaining > 0 and (tonumber(boost and boost.EndsAt) or 0) or 0
			total = tonumber(boost and boost.TotalSeconds) or 0
		else
			local boost = serverTimedBoosts[boostId]
			remaining = getServerBoostRemaining(boostId, now)
			endAt = remaining > 0 and (tonumber(boost and boost.EndsAt) or 0) or 0
			total = tonumber(boost and boost.TotalSeconds) or 0
		end
		if remaining > 0 then activeCount += 1 end
		snapshot[boostId] = {
			RemainingSeconds = math.ceil(remaining),
			EndsAt = endAt,
			TotalSeconds = total,
		}
	end
	return snapshot, activeCount
end

local function hasUpgrade(player, upgradeId)
	if not player then return false end
	local userId = player.UserId
	return (playerUpgrades[userId] and playerUpgrades[userId][upgradeId] == true)
		or (playerGamePasses[userId] and playerGamePasses[userId][upgradeId] == true) or false
end

local function getMaxInventorySlots(player)
	local bonus = 0
	if hasUpgrade(player, "VIP") then bonus += 50 end
	if hasUpgrade(player, "BottomlessInv") then bonus += 150 end
	return BASE_MAX_INVENTORY_ITEMS + bonus
end

local function getPlayerPassLuckMultiplier(player)
	local mult = 1
	if hasUpgrade(player, "Luck20") then mult += 0.20 end
	if hasUpgrade(player, "VIP") then mult += 0.25 end
	return mult
end

local function getMaxOpensForPlayer(player)
	local baseMax = getMaxOpensPerRequest()
	local bonus = hasUpgrade(player, "MultiOpenPlus2") and 2 or 0
	return math.clamp(baseMax + bonus, 1, HARD_MAX_OPENS_PER_REQUEST)
end

local function syncPlayerPerkAttributes(player)
	if not player then return end
	local userId = player.UserId
	local isVip = hasUpgrade(player, "VIP")
	local hasTurbo = hasUpgrade(player, "TurboSpin")
	local hasInv = hasUpgrade(player, "BottomlessInv")
	local hasAuto = hasUpgrade(player, "SmartAutoSell")
	local hasUpg = hasUpgrade(player, "UpgradeMaster")
	local hasMulti = hasUpgrade(player, "MultiOpenPlus2")
	local upgFocusActive = getPlayerBoostRemaining(userId, "UpgradeFocus") > 0
	local upgBonus = (hasUpg and 8 or 0) + (upgFocusActive and 10 or 0)

	player:SetAttribute("IsVIP", isVip)
	player:SetAttribute("HasTurboSpin", hasTurbo)
	player:SetAttribute("HasBottomlessInv", hasInv)
	player:SetAttribute("HasSmartAutoSell", hasAuto)
	player:SetAttribute("HasUpgradeMaster", hasUpg)
	player:SetAttribute("HasMultiOpenPlus2", hasMulti)
	player:SetAttribute("MaxInventorySlots", getMaxInventorySlots(player))
	player:SetAttribute("PersonalOpenBonus", hasMulti and 2 or 0)
	player:SetAttribute("PersonalCaseDiscount", isVip and 0.15 or 0)
	player:SetAttribute("PersonalMutationBonus", isVip and 1.25 or 1)
	player:SetAttribute("UpgradeChanceBonusPercent", upgBonus)
	player:SetAttribute("AutoSellRarity", hasAuto and math.clamp(math.floor(tonumber(playerAutoSellRarity[userId]) or 0), 0, 3) or 0)
	local ownedMap = {}
	for upgId in pairs(UPGRADE_CONFIG) do
		local ownedNow = hasUpgrade(player, upgId)
		player:SetAttribute("UpgradeOwned_" .. upgId, ownedNow)
		if ownedNow then
			ownedMap[upgId] = true
		end
	end
	player:SetAttribute("OwnedUpgradesJson", HttpService:JSONEncode(ownedMap))
end

-- Экспорт для будущей системы шансов в Апгрейдере
_G.GetUpgradeChanceBonusPercent = function(player)
	if not player then return 0 end
	return math.max(0, tonumber(player:GetAttribute("UpgradeChanceBonusPercent")) or 0)
end

local function syncLuckAttributes(player)
	if not player then return end
	local userId = player.UserId
	local adminLuck = tonumber(playerLuckMultiplier[userId]) or 1
	local zoneLuck = tonumber(player:GetAttribute("ZoneLuckMultiplier")) or 1
	local passLuck = getPlayerPassLuckMultiplier(player)
	local timedLuck = getPlayerBoostMultiplier(userId, "LuckX2")
	local personalLuck = math.clamp(adminLuck * zoneLuck * passLuck * timedLuck, 0.01, MAX_LUCK_MULTIPLIER)
	player:SetAttribute("PersonalLuckMultiplier", personalLuck)
	player:SetAttribute("AdminLuckMultiplier", adminLuck)
	syncPlayerPerkAttributes(player)
end

local function getUpgradeSnapshot(player)
	local result = {}
	for id, config in pairs(UPGRADE_CONFIG) do
		result[id] = {
			Name = config.Name,
			CrystalPrice = config.CrystalPrice,
			GamePassId = config.GamePassId,
			Owned = hasUpgrade(player, id),
		}
	end
	local _, crystals = getStats(player)
	local boosts, activeBoostCount = getBoostSnapshot(player)
	return {
		Success = true,
		Crystals = crystals.Value,
		Upgrades = result,
		Boosts = boosts,
		ActiveBoostCount = activeBoostCount,
	}
end

local UpgradeShopUpdated = ReplicatedStorage:FindFirstChild("UpgradeShopUpdated")
if not UpgradeShopUpdated then
	UpgradeShopUpdated = Instance.new("RemoteEvent")
	UpgradeShopUpdated.Name = "UpgradeShopUpdated"
	UpgradeShopUpdated.Parent = ReplicatedStorage
end

local function pushUpgradeShopSnapshot(player, message)
	if not player or player.Parent ~= Players or not playerDataLoaded[player.UserId] then return end
	local snapshot = getUpgradeSnapshot(player)
	if message and message ~= "" then
		snapshot.Message = message
	end
	UpgradeShopUpdated:FireClient(player, snapshot)
end

local function checkGamePassOwnership(player, passId)
	local ok, ownership = pcall(function()
		return MarketplaceService:GetPassOwnershipAsync(player, passId)
	end)

	if ok and typeof(ownership) == "table" then
		return ownership.Owned == true, ownership.Active == true, "GetPassOwnershipAsync"
	end

	warn("[GAMEPASS OWNERSHIP API FALLBACK]", "PASS ID:", passId, tostring(ownership))

	local fallbackOk, active = pcall(function()
		return MarketplaceService:UserOwnsGamePassAsync(player.UserId, passId)
	end)

	if fallbackOk then
		return active == true, active == true, "UserOwnsGamePassAsync"
	end

	return false, false, "ERROR: " .. tostring(active)
end

local function refreshPlayerGamePasses(player, onlyUnowned)
	local userId = player.UserId
	playerGamePasses[userId] = playerGamePasses[userId] or {}
	local changed = false

	for id, config in pairs(UPGRADE_CONFIG) do
		local passId = tonumber(config.GamePassId) or 0
		local savedUpgradeFlag = playerUpgrades[userId] and playerUpgrades[userId][id] == true or false
		local prevEntitled = playerGamePasses[userId][id] == true
		if onlyUnowned and (savedUpgradeFlag or prevEntitled) then
			if not prevEntitled then
				playerGamePasses[userId][id] = true
				changed = true
			end
			continue
		end
		if passId > 0 then
			local owned, active, ownershipMethod = checkGamePassOwnership(player, passId)
			-- В Studio сохраняем сессионную тестовую выдачу, если игрок уже купил пасс в этой сессии.
			local studioKept = RunService:IsStudio() and prevEntitled or false
			local entitled = owned or active or savedUpgradeFlag or studioKept
			if entitled ~= prevEntitled then
				changed = true
			end
			playerGamePasses[userId][id] = entitled

			-- Диагностика Studio: показывает, что именно пометило улучшение купленным.
			if RunService:IsStudio() then
				print(string.format(
					"[UPGRADE OWNERSHIP] UserId=%d Upgrade=%s PassId=%d ApiOwned=%s ApiActive=%s SavedUpgradeFlag=%s Method=%s Result=%s",
					userId,
					id,
					passId,
					tostring(owned),
					tostring(active),
					tostring(savedUpgradeFlag),
					tostring(ownershipMethod),
					tostring(entitled)
					))
			end
		else
			local entitled = savedUpgradeFlag
			if entitled ~= prevEntitled then
				changed = true
			end
			playerGamePasses[userId][id] = entitled
		end
	end
	return changed
end

local AuctionStore = DataStoreService:GetDataStore("CaseSimulator_Auction_v1")
local AuctionMailboxStore = DataStoreService:GetDataStore("CaseSimulator_AuctionMailbox_v1")
local AuctionRequest = ReplicatedStorage:FindFirstChild("AuctionRequest")
if not AuctionRequest then
	AuctionRequest = Instance.new("RemoteFunction")
	AuctionRequest.Name = "AuctionRequest"
	AuctionRequest.Parent = ReplicatedStorage
end
local AUCTION_KEY = "GlobalListings"
local AUCTION_MAX_LISTINGS = 300
local AUCTION_DURATIONS = {1800, 3600, 7200, 18000, 43200, 86400, 172800}
local auctionRequestAt = {}
local auctionDataCache = nil
local auctionDataCacheAt = 0
local AUCTION_CACHE_TTL = 8
local UpgradeShopRequest = ReplicatedStorage:FindFirstChild("UpgradeShopRequest")
if not UpgradeShopRequest then
	UpgradeShopRequest = Instance.new("RemoteFunction")
	UpgradeShopRequest.Name = "UpgradeShopRequest"
	UpgradeShopRequest.Parent = ReplicatedStorage
end

local function auctionSafeItem(item)
	local copy = {}
	for k, v in pairs(item) do
		if k == "MutationColor" and typeof(v) == "Color3" then
			copy.MutationColor = {v.R, v.G, v.B}
		elseif k == "WearColor" and typeof(v) == "Color3" then
			copy.WearColor = {v.R, v.G, v.B}
		elseif typeof(v) == "string" or typeof(v) == "number" or typeof(v) == "boolean" then
			copy[k] = v
		elseif typeof(v) == "table" then
			copy[k] = table.clone(v)
		end
	end
	return copy
end

local function auctionRestoreItem(item)
	local copy = table.clone(item)
	local c = copy.MutationColor
	if typeof(c) == "table" and #c >= 3 then
		copy.MutationColor = Color3.new(tonumber(c[1]) or 1, tonumber(c[2]) or 1, tonumber(c[3]) or 1)
	end
	local wc = copy.WearColor
	if typeof(wc) == "table" and #wc >= 3 then
		copy.WearColor = {tonumber(wc[1]) or 1, tonumber(wc[2]) or 1, tonumber(wc[3]) or 1}
	end
	return copy
end

local function getAuctionData(forceRefresh)
	if not forceRefresh and auctionDataCache and (os.clock() - auctionDataCacheAt) < AUCTION_CACHE_TTL then
		return auctionDataCache
	end
	local ok, data = pcall(function()
		return AuctionStore:GetAsync(AUCTION_KEY)
	end)
	if not ok then
		warn("[Auction] DataStore read error: " .. tostring(data))
		return auctionDataCache
	end
	auctionDataCache = typeof(data) == "table" and data or {Listings = {}}
	auctionDataCacheAt = os.clock()
	return auctionDataCache
end

local function updateAuctionListings(callback)
	local ok, result = pcall(function()
		return AuctionStore:UpdateAsync(AUCTION_KEY, function(old)
			local data = typeof(old) == "table" and old or {Listings = {}}
			return callback(data)
		end)
	end)
	if not ok then
		warn("[Auction] DataStore error: " .. tostring(result))
		return false, nil
	end
	auctionDataCache = typeof(result) == "table" and result or {Listings = {}}
	auctionDataCacheAt = os.clock()
	return true, auctionDataCache
end

local function addAuctionMailbox(userId, entry)
	local ok, err = pcall(function()
		AuctionMailboxStore:UpdateAsync("User_" .. tostring(userId), function(old)
			local box = typeof(old) == "table" and old or {Entries = {}}
			box.Entries = typeof(box.Entries) == "table" and box.Entries or {}
			if entry.EntryId then
				for _, existing in ipairs(box.Entries) do
					if existing.EntryId == entry.EntryId then return box end
				end
			end
			table.insert(box.Entries, entry)
			return box
		end)
	end)
	if not ok then warn("[Auction] Mailbox failed for " .. tostring(userId) .. ": " .. tostring(err)) end
	return ok
end

local function claimAuctionMailbox(player)
	local key = "User_" .. tostring(player.UserId)
	local entries
	local ok, err = pcall(function()
		AuctionMailboxStore:UpdateAsync(key, function(old)
			local box = typeof(old) == "table" and old or {Entries = {}}
			entries = typeof(box.Entries) == "table" and box.Entries or {}
			return {Entries = {}}
		end)
	end)
	if not ok then
		warn("[Auction] Could not claim mailbox for " .. player.Name .. ": " .. tostring(err))
		return
	end
	local inventory = playerInventories[player.UserId] or {}
	local money, crystals = getStats(player)
	for _, entry in ipairs(entries or {}) do
		if entry.Kind == "Item" and typeof(entry.Item) == "table" then
			table.insert(inventory, auctionRestoreItem(entry.Item))
		elseif entry.Kind == "Payout" then
			local amount = math.max(0, math.floor(tonumber(entry.Amount) or 0))
			if entry.Currency == "Crystals" then
				crystals.Value = math.min(MAX_CURRENCY_CHANGE, crystals.Value + amount)
			else
				money.Value = math.min(MAX_CURRENCY_CHANGE, money.Value + amount)
			end
		end
	end
	playerInventories[player.UserId] = inventory
	if #(entries or {}) > 0 then markDataDirty(player) end
end

local function payAuctionUser(userId, currency, amount, transactionId)
	amount = math.max(0, math.floor(tonumber(amount) or 0))
	if amount <= 0 then return end
	local online = Players:GetPlayerByUserId(userId)
	if online and playerDataLoaded[userId] then
		local money, crystals = getStats(online)
		local balance = currency == "Crystals" and crystals or money
		balance.Value = math.min(MAX_CURRENCY_CHANGE, balance.Value + amount)
		markDataDirty(online)
	else
		addAuctionMailbox(userId, {EntryId = transactionId, Kind = "Payout", Currency = currency, Amount = amount})
	end
end

local function deliverAuctionItem(userId, item, transactionId)
	local online = Players:GetPlayerByUserId(userId)
	if online and playerDataLoaded[userId] then
		playerInventories[userId] = playerInventories[userId] or {}
		table.insert(playerInventories[userId], auctionRestoreItem(item))
		markDataDirty(online)
		syncInventory(online)
	else
		addAuctionMailbox(userId, {EntryId = transactionId, Kind = "Item", Item = item})
	end
end

local function refundAuctionBid(userId, currency, amount, bidId)
	if not userId or not amount or amount <= 0 then return end
	payAuctionUser(userId, currency, amount, "outbid_" .. tostring(bidId))
end

local function getAuctionFeePercent(currency)
	return currency == "Crystals" and 15 or 10
end

local function calculateAuctionFee(grossAmount, currency)
	local percent = getAuctionFeePercent(currency)
	return math.floor(math.max(0, tonumber(grossAmount) or 0) * percent / 100)
end

local function expireAuctionListings()
	local snapshot = getAuctionData(false)
	if not snapshot then return end
	local now = os.time()
	local hasExpired = false
	for _, listing in ipairs(snapshot.Listings or {}) do
		if listing.Status == "Active" and tonumber(listing.ExpiresAt) and listing.ExpiresAt <= now then
			hasExpired = true
			break
		end
	end
	if not hasExpired then return end

	local expired = {}
	local ok = updateAuctionListings(function(data)
		data.Listings = typeof(data.Listings) == "table" and data.Listings or {}
		for _, listing in ipairs(data.Listings) do
			if listing.Status == "Active" and tonumber(listing.ExpiresAt) and listing.ExpiresAt <= now then
				listing.Status = listing.HighBidderId and "Sold" or "Expired"
				listing.SettledAt = now
				listing.CompletedAt = now
				local gross = math.max(0, math.floor(tonumber(listing.CurrentBid) or tonumber(listing.Price) or 0))
				local fee = listing.HighBidderId and calculateAuctionFee(gross, listing.Currency) or 0
				listing.GrossAmount = gross
				listing.CommissionPercent = getAuctionFeePercent(listing.Currency)
				listing.CommissionAmount = fee
				listing.SellerPayout = gross - fee
				table.insert(expired, {
					Id = listing.Id, SellerId = listing.SellerId, SellerItem = listing.Item,
					WinnerId = listing.HighBidderId, Currency = listing.Currency, Amount = gross - fee,
					GrossAmount = gross, CommissionAmount = fee, BidId = listing.LastBidId,
				})
			end
		end
		return data
	end)
	if ok then
		for _, entry in ipairs(expired) do
			if entry.WinnerId then
				deliverAuctionItem(entry.WinnerId, entry.SellerItem, "won_item_" .. entry.Id)
				payAuctionUser(entry.SellerId, entry.Currency, entry.Amount, "seller_paid_" .. entry.Id)
			else
				deliverAuctionItem(entry.SellerId, entry.SellerItem, "expired_item_" .. entry.Id)
			end
		end
	end
end

task.spawn(function()
	while true do
		task.wait(60)
		expireAuctionListings()
	end
end)

local function auctionPublicListings()
	local data = getAuctionData(false)
	if not data then return nil end
	local result = {}
	for _, listing in ipairs((typeof(data.Listings) == "table") and data.Listings or {}) do
		if listing.Status == "Active" and tonumber(listing.ExpiresAt) and listing.ExpiresAt > os.time() then
			local item = auctionRestoreItem(listing.Item)
			table.insert(result, {
				Id = listing.Id, SellerId = listing.SellerId, SellerName = listing.SellerName,
				Item = item, Price = listing.Price, Currency = listing.Currency,
				CurrentBid = tonumber(listing.CurrentBid) or 0, HighBidderId = listing.HighBidderId,
				HighBidderName = listing.HighBidderName, BidCount = tonumber(listing.BidCount) or 0,
				CreatedAt = listing.CreatedAt, ExpiresAt = listing.ExpiresAt,
			})
		end
	end
	table.sort(result, function(a, b) return a.CreatedAt > b.CreatedAt end)
	return result
end

local function auctionPublicHistory(maxEntries)
	local data = getAuctionData(false)
	if not data then return nil end
	local result = {}
	for _, listing in ipairs((typeof(data) == "table" and typeof(data.Listings) == "table") and data.Listings or {}) do
		if listing.Status == "Sold" and listing.HighBidderId then
			table.insert(result, {
				Id = listing.Id,
				Item = auctionRestoreItem(listing.Item),
				SellerId = listing.SellerId,
				SellerName = listing.SellerName,
				WinnerId = listing.HighBidderId,
				WinnerName = listing.HighBidderName or ("Игрок " .. tostring(listing.HighBidderId)),
				StartPrice = tonumber(listing.Price) or 0,
				FinalPrice = tonumber(listing.GrossAmount) or tonumber(listing.CurrentBid) or tonumber(listing.Price) or 0,
				CommissionPercent = tonumber(listing.CommissionPercent) or getAuctionFeePercent(listing.Currency),
				CommissionAmount = tonumber(listing.CommissionAmount) or calculateAuctionFee(tonumber(listing.CurrentBid) or tonumber(listing.Price) or 0, listing.Currency),
				SellerPayout = tonumber(listing.SellerPayout) or ((tonumber(listing.CurrentBid) or tonumber(listing.Price) or 0) - calculateAuctionFee(tonumber(listing.CurrentBid) or tonumber(listing.Price) or 0, listing.Currency)),
				Currency = listing.Currency,
				BidCount = tonumber(listing.BidCount) or 0,
				CreatedAt = tonumber(listing.CreatedAt) or 0,
				CompletedAt = tonumber(listing.CompletedAt) or tonumber(listing.SettledAt) or 0,
			})
		end
	end
	table.sort(result, function(a, b) return (a.CompletedAt or 0) > (b.CompletedAt or 0) end)
	if maxEntries ~= false then
		local limit = math.max(1, math.floor(tonumber(maxEntries) or 100))
		while #result > limit do table.remove(result) end
	end
	return result
end

local function auctionReply(ok, message, listings)
	return {Success = ok == true, Message = message or "", Listings = listings or auctionPublicListings() or {}}
end

AuctionRequest.OnServerInvoke = function(player, action, data)
	if not playerDataLoaded[player.UserId] or not player:GetAttribute("PlayerDataLoaded") then
		return auctionReply(false, "Данные ещё загружаются.", {})
	end
	local nowClock = os.clock()
	if nowClock - (auctionRequestAt[player.UserId] or 0) < 0.35 then
		return auctionReply(false, "Не так быстро.")
	end
	auctionRequestAt[player.UserId] = nowClock
	data = typeof(data) == "table" and data or {}

	if action == "Get" then
		local listings = auctionPublicListings()
		return listings and auctionReply(true, "", listings) or auctionReply(false, "Не удалось загрузить аукцион.", {})
	end

	if action == "History" then
		local history = auctionPublicHistory()
		if not history then return {Success = false, Message = "Не удалось загрузить историю продаж.", History = {}} end
		return {Success = true, Message = "", History = history}
	end

	if action == "Purchases" then
		local history = auctionPublicHistory(false)
		if not history then return {Success = false, Message = "Не удалось загрузить историю покупок.", Purchases = {}} end
		local purchases = {}
		for _, entry in ipairs(history) do
			if tonumber(entry.WinnerId) == player.UserId then table.insert(purchases, entry) end
		end
		return {Success = true, Message = "", Purchases = purchases}
	end

	if action == "List" then
		local uid = data.Uid
		local price = tonumber(data.Price)
		local currency = data.Currency
		local duration = tonumber(data.Duration)
		if typeof(uid) ~= "string" or #uid > 80 or not price or price ~= math.floor(price) or price < 1 or price > MAX_CURRENCY_CHANGE then
			return auctionReply(false, "Проверь цену объявления.")
		end
		local unlimitedAuction = hasUpgrade(player, "AuctionUnlimited")
		local validDuration = false
		if unlimitedAuction then
			validDuration = duration and duration == math.floor(duration) and duration >= 60 and duration <= 48 * 60 * 60
		else
			for _, allowed in ipairs(AUCTION_DURATIONS) do
				if duration == allowed and duration <= 48 * 60 * 60 then validDuration = true end
			end
		end
		if not validDuration then
			return auctionReply(false, unlimitedAuction and "Срок должен быть от 1 минуты до 48 часов." or "Выбери допустимый срок объявления (максимум 48 часов).")
		end
		if currency ~= "Money" and currency ~= "Crystals" then return auctionReply(false, "Неизвестная валюта.") end
		local inventory = playerInventories[player.UserId]
		local foundIndex, foundItem
		for i, item in ipairs(inventory or {}) do
			if item.Uid == uid then
				foundIndex, foundItem = i, item
				break
			end
		end
		if not foundItem then return auctionReply(false, "Предмет уже отсутствует в инвентаре.") end
		local marketPrice = math.max(1, math.floor(tonumber(foundItem.Price) or tonumber(foundItem.BasePrice) or 0))
		local minimumPrice = marketPrice
		if currency == "Crystals" then
			minimumPrice = math.clamp(math.floor((marketPrice ^ 0.52) * 0.4), 1, 300)
		end
		if not unlimitedAuction and price < minimumPrice then
			return auctionReply(false, "Минимальная цена этого предмета: " .. minimumPrice .. (currency == "Crystals" and " ♦" or " $"))
		end
		local listing = {
			Id = HttpService:GenerateGUID(false), SellerId = player.UserId, SellerName = player.Name,
			Item = auctionSafeItem(foundItem), Price = price, Currency = currency,
			CreatedAt = os.time(), ExpiresAt = os.time() + duration, OriginalExpiresAt = os.time() + duration,
			Status = "Active", CurrentBid = 0, HighBidderId = nil, BidCount = 0,
		}
		local ok, result = updateAuctionListings(function(old)
			old.Listings = typeof(old.Listings) == "table" and old.Listings or {}
			local active = 0
			for _, v in ipairs(old.Listings) do if v.Status == "Active" then active += 1 end end
			if active >= AUCTION_MAX_LISTINGS then return old end
			table.insert(old.Listings, listing)
			return old
		end)
		if not ok then return auctionReply(false, "Ошибка сохранения объявления.") end
		local exists = false
		for _, v in ipairs(result.Listings or {}) do if v.Id == listing.Id then exists = true break end end
		if not exists then return auctionReply(false, "Аукцион заполнен. Попробуй позже.") end
		table.remove(inventory, foundIndex)
		markDataDirty(player)
		syncInventory(player)
		return auctionReply(true, "Предмет выставлен на аукцион!")
	end

	if action == "Bid" then
		local listingId = data.Id
		local bidAmount = tonumber(data.Amount)
		if typeof(listingId) ~= "string" or #listingId > 80 then return auctionReply(false, "Некорректный лот.") end
		if not bidAmount or bidAmount ~= math.floor(bidAmount) or bidAmount < 1 or bidAmount > MAX_CURRENCY_CHANGE then
			return auctionReply(false, "Укажи корректную целую ставку.")
		end
		local money, crystals = getStats(player)
		local listingSnapshot
		local snapshot = getAuctionData(false)
		if not snapshot then return auctionReply(false, "Не удалось проверить текущую ставку.") end
		for _, v in ipairs((snapshot.Listings or {})) do if v.Id == listingId then listingSnapshot = v break end end
		if not listingSnapshot or listingSnapshot.Status ~= "Active" or (tonumber(listingSnapshot.ExpiresAt) or 0) <= os.time() then
			return auctionReply(false, "Этот лот уже завершён.")
		end
		if listingSnapshot.SellerId == player.UserId then return auctionReply(false, "Нельзя делать ставки на собственный лот.") end
		if listingSnapshot.HighBidderId == player.UserId then return auctionReply(false, "Ты уже лидируешь в этом аукционе.") end
		local currentBid = tonumber(listingSnapshot.CurrentBid) or 0
		local minimumBid = currentBid <= 0 and tonumber(listingSnapshot.Price) or (currentBid + math.max(1, math.ceil(currentBid * 0.05)))
		if bidAmount < minimumBid then return auctionReply(false, "Минимальная следующая ставка: " .. tostring(minimumBid) .. (listingSnapshot.Currency == "Crystals" and " ♦" or " $")) end
		local balance = listingSnapshot.Currency == "Crystals" and crystals or money
		if balance.Value < bidAmount then return auctionReply(false, "Недостаточно средств для ставки.") end
		balance.Value -= bidAmount
		markDataDirty(player)
		local bidId = HttpService:GenerateGUID(false)
		local previousBidderId, previousBidAmount
		local ok, finalData = updateAuctionListings(function(old)
			old.Listings = typeof(old.Listings) == "table" and old.Listings or {}
			for _, listing in ipairs(old.Listings) do
				if listing.Id == listingId and listing.Status == "Active" and (tonumber(listing.ExpiresAt) or 0) > os.time() then
					local current = tonumber(listing.CurrentBid) or 0
					local minimum = current <= 0 and tonumber(listing.Price) or (current + math.max(1, math.ceil(current * 0.05)))
					if listing.SellerId == player.UserId or listing.HighBidderId == player.UserId or bidAmount < minimum then break end
					previousBidderId = listing.HighBidderId
					previousBidAmount = tonumber(listing.CurrentBid) or 0
					listing.CurrentBid = bidAmount
					listing.HighBidderId = player.UserId
					listing.HighBidderName = player.Name
					listing.BidCount = (tonumber(listing.BidCount) or 0) + 1
					listing.LastBidId = bidId
					listing.LastBidAt = os.time()
					if listing.ExpiresAt - os.time() <= 30 then listing.ExpiresAt += 30 end
					break
				end
			end
			return old
		end)
		local accepted = false
		if ok then
			for _, v in ipairs((finalData and finalData.Listings) or {}) do
				if v.Id == listingId and v.LastBidId == bidId and v.HighBidderId == player.UserId then accepted = true break end
			end
		end
		if not accepted then
			balance.Value = math.min(MAX_CURRENCY_CHANGE, balance.Value + bidAmount)
			markDataDirty(player)
			return auctionReply(false, "Ставка не прошла: кто-то успел поставить раньше. Обнови аукцион.")
		end
		if previousBidderId and previousBidAmount and previousBidAmount > 0 then
			refundAuctionBid(previousBidderId, listingSnapshot.Currency, previousBidAmount, bidId)
		end
		return auctionReply(true, "Ставка принята! Ты лидируешь.")
	end

	if action == "Cancel" then
		local listingId = data.Id
		local cancelled
		local ok = updateAuctionListings(function(old)
			for _, listing in ipairs(old.Listings or {}) do
				if listing.Id == listingId and listing.Status == "Active" and listing.SellerId == player.UserId and not listing.HighBidderId then
					listing.Status = "Cancelled"
					cancelled = table.clone(listing)
					break
				end
			end
			return old
		end)
		if not ok then return auctionReply(false, "Не удалось отменить объявление.") end
		if not cancelled then return auctionReply(false, "Объявление не найдено или уже закрыто.") end
		table.insert(playerInventories[player.UserId], auctionRestoreItem(cancelled.Item))
		markDataDirty(player)
		syncInventory(player)
		return auctionReply(true, "Объявление снято. Предмет возвращён.")
	end

	return auctionReply(false, "Неизвестная команда аукциона.")
end

local function getDefaultCase()
	return CasesData.Cases[1]
end

getStats = function(player)
	local leaderstats = player:FindFirstChild("leaderstats")
	if not leaderstats then
		leaderstats = Instance.new("Folder")
		leaderstats.Name = "leaderstats"
		leaderstats.Parent = player
	end

	local money = leaderstats:FindFirstChild("Money")
	if not money then
		money = Instance.new("IntValue")
		money.Name = "Money"
		money.Value = 300
		money.Parent = leaderstats
	end

	local crystals = leaderstats:FindFirstChild("Crystals")
	if not crystals then
		crystals = Instance.new("IntValue")
		crystals.Name = "Crystals"
		crystals.Value = 0
		crystals.Parent = leaderstats
	end

	return money, crystals
end

syncInventory = function(player)
	local inv = playerInventories[player.UserId] or {}
	InventoryEvent:FireClient(player, "Sync", inv)
end

markDataDirty = function(player)
	if player and player.UserId then
		local userId = player.UserId
		playerDataDirty[userId] = true
		playerDataRevision[userId] = (playerDataRevision[userId] or 0) + 1
	end
end

local TradeInventoryBridge = ServerStorage:FindFirstChild("TradeInventoryBridge")
if TradeInventoryBridge and not TradeInventoryBridge:IsA("BindableFunction") then
	error("[Trade] ServerStorage.TradeInventoryBridge должен быть BindableFunction")
end
if not TradeInventoryBridge then
	TradeInventoryBridge = Instance.new("BindableFunction")
	TradeInventoryBridge.Name = "TradeInventoryBridge"
	TradeInventoryBridge.Parent = ServerStorage
end

local function copyTradeInventory(inventory)
	local result = {}
	for _, item in ipairs(inventory or {}) do
		table.insert(result, table.clone(item))
	end
	return result
end

local function validateTradeOffer(inventory, uids)
	if typeof(uids) ~= "table" or #uids > 20 then
		return nil
	end

	local wanted = {}
	for _, uid in ipairs(uids) do
		if typeof(uid) ~= "string" or uid == "" or wanted[uid] then
			return nil
		end
		wanted[uid] = true
	end

	local found = {}
	for _, item in ipairs(inventory) do
		if wanted[item.Uid] then
			found[item.Uid] = true
		end
	end

	for uid in pairs(wanted) do
		if not found[uid] then
			return nil
		end
	end

	return wanted
end

TradeInventoryBridge.OnInvoke = function(action, playerA, playerB, offerA, offerB)
	if action == "GetInventory" then
		local player = playerA
		if typeof(player) ~= "Instance" or not player:IsA("Player") then
			return nil
		end
		if player.Parent ~= Players or not playerDataLoaded[player.UserId] then
			return nil
		end
		return copyTradeInventory(playerInventories[player.UserId])
	end

	if action == "ExecuteTrade" then
		if typeof(playerA) ~= "Instance" or not playerA:IsA("Player")
			or typeof(playerB) ~= "Instance" or not playerB:IsA("Player")
			or playerA == playerB
			or playerA.Parent ~= Players or playerB.Parent ~= Players then
			return {ok = false, reason = "Один из игроков больше не в игре"}
		end

		if not playerDataLoaded[playerA.UserId] or not playerDataLoaded[playerB.UserId]
			or not playerA:GetAttribute("PlayerDataLoaded")
			or not playerB:GetAttribute("PlayerDataLoaded") then
			return {ok = false, reason = "Данные одного из игроков ещё загружаются"}
		end

		local inventoryA = playerInventories[playerA.UserId]
		local inventoryB = playerInventories[playerB.UserId]
		if not inventoryA or not inventoryB then
			return {ok = false, reason = "Инвентарь одного из игроков не найден"}
		end

		local wantedA = validateTradeOffer(inventoryA, offerA)
		local wantedB = validateTradeOffer(inventoryB, offerB)
		if not wantedA or not wantedB then
			return {ok = false, reason = "Предметы изменились или больше не существуют"}
		end

		local itemsA, itemsB = {}, {}
		local remainingA, remainingB = {}, {}

		for _, item in ipairs(inventoryA) do
			if wantedA[item.Uid] then
				table.insert(itemsA, item)
			else
				table.insert(remainingA, item)
			end
		end
		for _, item in ipairs(inventoryB) do
			if wantedB[item.Uid] then
				table.insert(itemsB, item)
			else
				table.insert(remainingB, item)
			end
		end

		for _, item in ipairs(itemsB) do
			table.insert(remainingA, item)
		end
		for _, item in ipairs(itemsA) do
			table.insert(remainingB, item)
		end

		playerInventories[playerA.UserId] = remainingA
		playerInventories[playerB.UserId] = remainingB
		markDataDirty(playerA)
		markDataDirty(playerB)
		syncInventory(playerA)
		syncInventory(playerB)

		return {ok = true}
	end

	return {ok = false, reason = "Неизвестная команда обмена"}
end

local function serializeInventory(inventory)
	local result = {}
	for _, item in ipairs(inventory or {}) do
		local saved = {
			Uid = tostring(item.Uid or HttpService:GenerateGUID(false)),
			Name = tostring(item.Name or "Неизвестный предмет"),
			Rarity = tostring(item.Rarity or ""),
			BasePrice = tonumber(item.BasePrice) or 0,
			Price = tonumber(item.Price) or 0,
			WearId = tostring(item.WearId or "FT"),
			WearShort = tostring(item.WearShort or "FT"),
			WearName = tostring(item.WearName or "Field-Tested (FT)"),
			WearMultiplier = tonumber(item.WearMultiplier) or 1,
			MutationId = tostring(item.MutationId or "None"),
			MutationName = tostring(item.MutationName or ""),
			MutationMultiplier = tonumber(item.MutationMultiplier) or 1,
			CaseId = tostring(item.CaseId or ""),
			CaseName = tostring(item.CaseName or ""),
		}
		if typeof(item.WearColor) == "Color3" then
			saved.WearColor = {item.WearColor.R, item.WearColor.G, item.WearColor.B}
		elseif typeof(item.WearColor) == "table" then
			saved.WearColor = item.WearColor
		end
		if typeof(item.MutationColor) == "Color3" then
			saved.MutationColor = {item.MutationColor.R, item.MutationColor.G, item.MutationColor.B}
		elseif typeof(item.MutationColor) == "table" then
			saved.MutationColor = item.MutationColor
		end
		table.insert(result, saved)
	end
	return result
end

local function deserializeInventory(inventory)
	local result = {}
	if typeof(inventory) ~= "table" then return result end
	for _, item in ipairs(inventory) do
		if typeof(item) == "table" then
			local restored = {}
			for key, value in pairs(item) do
				if key ~= "MutationColor" and key ~= "WearColor" then
					restored[key] = value
				end
			end
			local color = item.MutationColor
			if typeof(color) == "table" and #color >= 3 then
				restored.MutationColor = Color3.new(
					math.clamp(tonumber(color[1]) or 1, 0, 1),
					math.clamp(tonumber(color[2]) or 1, 0, 1),
					math.clamp(tonumber(color[3]) or 1, 0, 1)
				)
			end
			local wearColor = item.WearColor
			if typeof(wearColor) == "table" and #wearColor >= 3 then
				restored.WearColor = {
					math.clamp(tonumber(wearColor[1]) or 1, 0, 1),
					math.clamp(tonumber(wearColor[2]) or 1, 0, 1),
					math.clamp(tonumber(wearColor[3]) or 1, 0, 1),
				}
			end
			table.insert(result, restored)
		end
	end
	return result
end

local function callPiggyBridge(action, player, extra)
	local ok, res = pcall(function()
		return PiggyBankBridge:Invoke(action, player, extra)
	end)
	if ok then return res end
	return nil
end

local function getSafeBroadcastName(player)
	local raw = tostring(player.DisplayName or player.Name or "Игрок")
	local ok, filtered = pcall(function()
		local filterResult = TextService:FilterStringAsync(raw, player.UserId, Enum.TextFilterContext.PublicChat)
		return filterResult:GetNonChatStringForBroadcastAsync()
	end)
	if ok and typeof(filtered) == "string" and filtered ~= "" then
		return filtered
	end
	return tostring(player.Name or "Игрок")
end

local function announceServerLuckBoost(player, wasActive)
	local safeName = getSafeBroadcastName(player)
	local message
	if wasActive then
		message = safeName .. " добавил ещё 15 минут серверной удачи x2."
	else
		message = safeName .. " включил удачу x2 для всего этого сервера на 15 минут!"
	end
	EngagementNotify:FireAllClients("Announcement", {
		Title = "УДАЧА СЕРВЕРА x2",
		Text = message,
		Duration = 9,
	})
end

local function announceServerMutationBoost(player, wasActive)
	local safeName = getSafeBroadcastName(player)
	local message
	if wasActive then
		message = safeName .. " продлил МЕГА-МУТАЦИИ x2 на этом сервере ещё на 15 минут!"
	else
		message = safeName .. " включил МЕГА-МУТАЦИИ x2 для всего сервера на 15 минут!"
	end
	EngagementNotify:FireAllClients("Announcement", {
		Title = "МЕГА-МУТАЦИИ СЕРВЕРА x2",
		Text = message,
		Duration = 9,
	})
end

local function activateTimedBoost(player, boostId)
	local config = TEMP_BOOST_CONFIG[boostId]
	if not config or not player then return false end
	if boostId == "ServerLuckX2" and not serverLuckBoostRestoreComplete then
		local deadline = os.clock() + 15
		while not serverLuckBoostRestoreComplete and os.clock() < deadline do task.wait(0.1) end
		if not serverLuckBoostRestoreComplete then
			warn("[Studio ServerLuck] Покупка отложена: состояние сервера ещё загружается.")
			return false
		end
	end
	local now = os.time()

	if config.Scope == "Player" then
		if boostId == "PiggyX2" then
			-- Фиксируем доход до продления по старому множителю.
			callPiggyBridge("TouchCycle", player)
		end

		local boostMap = ensurePlayerTimedBoosts(player.UserId)
		local boost = boostMap[boostId]
		local remaining = getPlayerBoostRemaining(player.UserId, boostId, now)
		local wasActive = remaining > 0
		local added = math.max(1, math.floor(tonumber(config.DurationSeconds) or 0))
		local newRemaining = remaining + added
		local oldTotal = wasActive and math.max(tonumber(boost.TotalSeconds) or remaining, remaining) or 0
		boost.Remaining = newRemaining
		boost.EndsAt = now + newRemaining
		boost.TotalSeconds = oldTotal + added
		syncPlayerBoostAttributes(player)
		if boostId == "LuckX2" then
			syncLuckAttributes(player)
		elseif boostId == "UpgradeFocus" then
			syncPlayerPerkAttributes(player)
		end
		lastBoostCheckpoint[player.UserId] = now
	else
		local boost = serverTimedBoosts[boostId] or {EndsAt = 0, TotalSeconds = 0}
		serverTimedBoosts[boostId] = boost
		local remaining = getServerBoostRemaining(boostId, now)
		local wasActive = remaining > 0
		local added = math.max(1, math.floor(tonumber(config.DurationSeconds) or 0))
		local oldTotal = wasActive and math.max(tonumber(boost.TotalSeconds) or remaining, remaining) or 0
		boost.EndsAt = now + remaining + added
		boost.TotalSeconds = oldTotal + added
		syncServerBoostAttributes()
		if boostId == "ServerLuckX2" then
			local saved, saveError = saveStudioServerLuckBoostState()
			if not saved and StudioServerLuckBoostStore then
				warn("[Studio ServerLuck] Буст действует в этом запуске, но не переживёт F5: " .. tostring(saveError))
			end
			announceServerLuckBoost(player, wasActive)
		elseif boostId == "MegaMutationsServer" then
			announceServerMutationBoost(player, wasActive)
		end
	end

	return true
end

savePlayerData = function(player, force)
	local userId = player.UserId
	if not playerDataLoaded[userId] or savingPlayers[userId] then return false end

	if not force then
		if not playerDataDirty[userId] then
			return true
		end
		local now = os.clock()
		if lastSaveAt[userId] and (now - lastSaveAt[userId]) < MIN_SAVE_INTERVAL then
			playerDataDirty[userId] = true
			return false
		end
	end

	savingPlayers[userId] = true
	lastSaveAt[userId] = os.clock()
	local snapshotRevision = playerDataRevision[userId] or 0

	local money, crystals = getStats(player)
	local piggyPayload = callPiggyBridge("Serialize", player)
	-- Защита от затирания: если Serialize не сработал (State-обработчик не готов)
	-- или вернул пустую копилку, пока в памяти висит невосстановленный payload —
	-- не пишем пустоту, оставляем как было в сохранении.
	if pendingPiggyLoad[userId] ~= nil then
		if typeof(piggyPayload) ~= "table" then
			piggyPayload = pendingPiggyLoad[userId]
		elseif typeof(piggyPayload.Items) == "table" and #piggyPayload.Items == 0
			and typeof(pendingPiggyLoad[userId].Items) == "table" and #pendingPiggyLoad[userId].Items > 0 then
			piggyPayload = pendingPiggyLoad[userId]
		end
	end
	local payload = {
		Version = 6,
		Money = money.Value,
		Crystals = crystals.Value,
		Inventory = serializeInventory(playerInventories[userId]),
		SelectedCase = playerSelectedCase[userId],
		PiggyBank = piggyPayload,
		Upgrades = table.clone(playerUpgrades[userId] or {}),
		TimedBoosts = serializePlayerTimedBoosts(userId),
		ProcessedDeveloperReceipts = table.clone(processedDeveloperReceipts[userId] or {}),
		FreeCooldowns = table.clone(playerFreeCooldowns[userId] or {}),
		AutoSellLimit = math.max(0, math.floor(tonumber(playerAutoSellLimit[userId]) or 0)),
		AutoSellRarity = math.clamp(math.floor(tonumber(playerAutoSellRarity[userId]) or 0), 0, 3),
	}

	local success = false
	local lastError
	for attempt = 1, DATASTORE_RETRIES do
		local ok, err = pcall(function()
			PlayerDataStore:SetAsync("Player_" .. userId, payload)
		end)
		if ok then
			success = true
			if (playerDataRevision[userId] or 0) == snapshotRevision then
				playerDataDirty[userId] = nil
			else
				-- Изменения пришли пока SetAsync ждал сеть; не теряем их в dirty-флаге.
				playerDataDirty[userId] = true
			end
			lastSaveAt[userId] = os.clock()
			break
		end
		lastError = err
		warn("[PlayerData] Save failed for " .. player.Name .. " (attempt " .. attempt .. "): " .. tostring(err))
		if attempt < DATASTORE_RETRIES then task.wait(attempt) end
	end

	savingPlayers[userId] = nil
	if not success then
		playerDataDirty[userId] = true
		warn("[PlayerData] Could not save data for " .. player.Name .. ": " .. tostring(lastError))
	end
	return success
end

local function loadPlayerData(player)
	local userId = player.UserId
	local key = "Player_" .. userId
	local loadedData
	local success = false
	local lastError

	for attempt = 1, DATASTORE_RETRIES do
		local ok, result = pcall(function()
			return PlayerDataStore:GetAsync(key)
		end)
		if ok then
			loadedData = result
			success = true
			break
		end
		lastError = result
		warn("[PlayerData] Load failed for " .. player.Name .. " (attempt " .. attempt .. "): " .. tostring(result))
		if attempt < DATASTORE_RETRIES then task.wait(attempt) end
	end

	if not success then
		warn("[PlayerData] Falling back to fresh profile for " .. player.Name .. ": " .. tostring(lastError))
		loadedData = nil
	end

	local money, crystals = getStats(player)
	if typeof(loadedData) == "table" then
		money.Value = math.clamp(math.floor(tonumber(loadedData.Money) or 300), 0, MAX_CURRENCY_CHANGE)
		crystals.Value = math.clamp(math.floor(tonumber(loadedData.Crystals) or 0), 0, MAX_CURRENCY_CHANGE)
		playerInventories[userId] = deserializeInventory(loadedData.Inventory)
		playerAutoSellLimit[userId] = math.clamp(math.floor(tonumber(loadedData.AutoSellLimit) or 0), 0, MAX_CURRENCY_CHANGE)
		playerAutoSellRarity[userId] = math.clamp(math.floor(tonumber(loadedData.AutoSellRarity) or 0), 0, 3)
		playerUpgrades[userId] = {}
		processedDeveloperReceipts[userId] = {}
		playerFreeCooldowns[userId] = {}
		if typeof(loadedData.ProcessedDeveloperReceipts) == "table" then
			for purchaseId, processed in pairs(loadedData.ProcessedDeveloperReceipts) do
				if processed == true then
					processedDeveloperReceipts[userId][tostring(purchaseId)] = true
				end
			end
		end
		if typeof(loadedData.Upgrades) == "table" then
			for upgradeId, owned in pairs(loadedData.Upgrades) do
				if UPGRADE_CONFIG[upgradeId] and owned == true then
					playerUpgrades[userId][upgradeId] = true
				end
			end
		end
		if typeof(loadedData.FreeCooldowns) == "table" then
			for caseId, ts in pairs(loadedData.FreeCooldowns) do
				if typeof(caseId) == "string" and tonumber(ts) and tonumber(ts) > 0 then
					playerFreeCooldowns[userId][caseId] = math.floor(tonumber(ts))
				end
			end
		end
		local selected = typeof(loadedData.SelectedCase) == "string" and CasesData.GetCaseById(loadedData.SelectedCase) or nil
		playerSelectedCase[userId] = selected and selected.Id or getDefaultCase().Id
		restorePlayerTimedBoosts(player, loadedData.TimedBoosts)
	else
		money.Value = 300
		crystals.Value = 0
		playerInventories[userId] = {}
		playerAutoSellLimit[userId] = 0
		playerAutoSellRarity[userId] = 0
		playerUpgrades[userId] = {}
		playerFreeCooldowns[userId] = {}
		playerSelectedCase[userId] = getDefaultCase().Id
		restorePlayerTimedBoosts(player, nil)
	end

	-- Загружаем копилку только после постоянных улучшений и временных бустов: при обработке
	-- офлайн-дохода применяется постоянный x3, а временный x2 возобновится сейчас.
	local piggySave = typeof(loadedData) == "table" and loadedData.PiggyBank or nil
	local piggyNeedsSave = typeof(piggySave) == "table" and (tonumber(piggySave.CycleStartedAt) or 0) > 0
	local piggyLoadOk = callPiggyBridge("Load", player, piggySave)
	if piggyLoadOk == nil and typeof(piggySave) == "table" then
		pendingPiggyLoad[userId] = piggySave
		task.spawn(function()
			for _ = 1, 100 do
				if not player.Parent then return end
				if pendingPiggyLoad[userId] == nil then return end
				if _G.PiggyBridgeHandlers.State ~= nil then
					callPiggyBridge("Load", player, pendingPiggyLoad[userId])
					pendingPiggyLoad[userId] = nil
					if playerDataLoaded[userId] then markDataDirty(player) end
					return
				end
				task.wait(0.1)
			end
			warn("[PiggyBank] Load retry timeout for " .. tostring(userId))
		end)
	end

	playerUpgrades[userId] = playerUpgrades[userId] or {}
	processedDeveloperReceipts[userId] = processedDeveloperReceipts[userId] or {}
	playerFreeCooldowns[userId] = playerFreeCooldowns[userId] or {}

	playerDataLoaded[userId] = true
	playerDataDirty[userId] = nil
	playerDataRevision[userId] = 0
	lastSaveAt[userId] = os.clock()
	if piggyNeedsSave then
		markDataDirty(player)
	end
	syncFreeCooldowns(player)
	syncAutoSellAttribute(player)
	claimAuctionMailbox(player)
	return true
end

local function setupPlayer(player)
	player:SetAttribute("PlayerDataLoaded", false)
	local defaultCase = getDefaultCase()
	playerSelectedCase[player.UserId] = defaultCase.Id
	playerInventories[player.UserId] = {}
	playerLuckMultiplier[player.UserId] = 1
	playerAutoSellLimit[player.UserId] = 0
	playerAutoSellRarity[player.UserId] = 0
	playerUpgrades[player.UserId] = {}
	playerGamePasses[player.UserId] = {}
	playerTimedBoosts[player.UserId] = makeEmptyPlayerTimedBoosts()
	lastBoostCheckpoint[player.UserId] = os.time()
	playerFreeCooldowns[player.UserId] = {}
	freeOpenLocks[player.UserId] = {}
	processedDeveloperReceipts[player.UserId] = {}
	getStats(player)

	if not loadPlayerData(player) then return end
	refreshPlayerGamePasses(player)
	syncLuckAttributes(player)
	player:GetAttributeChangedSignal("ZoneLuckMultiplier"):Connect(function()
		syncLuckAttributes(player)
	end)

	local money = getStats(player)
	moneyChangedConnections[player.UserId] = money:GetPropertyChangedSignal("Value"):Connect(function()
		if playerDataLoaded[player.UserId] then
			markDataDirty(player)
		end
	end)
	player:SetAttribute("PlayerDataLoaded", true)
	pushUpgradeShopSnapshot(player)
	local selectedCase = CasesData.GetCaseById(playerSelectedCase[player.UserId]) or defaultCase
	SelectCaseEvent:FireClient(player, selectedCase, CasesData.GetPublicList())
	syncInventory(player)

	-- Инвентарь хранится на сервере и не должен очищаться при смерти.
	-- После респавна повторно отправляем снимок клиенту, чтобы GUI не показывал пустой список.
	local userId = player.UserId
	if inventoryRespawnConnections[userId] then
		inventoryRespawnConnections[userId]:Disconnect()
		inventoryRespawnConnections[userId] = nil
	end
	local function syncAfterRespawn()
		task.delay(0.75, function()
			if player.Parent and playerDataLoaded[userId] then
				syncInventory(player)
			end
		end)
	end
	inventoryRespawnConnections[userId] = player.CharacterAdded:Connect(syncAfterRespawn)
	if player.Character then syncAfterRespawn() end
end

-- ============================================================================
-- РОУТЕР МОСТА КОПИЛКИ
-- PiggyBankBridge.OnInvoke может быть назначен ТОЛЬКО один раз: либо этим
-- скриптом, либо PiggyBankServer. Порядок загрузки двух Script в
-- ServerScriptService недетерминирован, поэтому прямое присваивание OnInvoke
-- в двух местах теряло половину действий (копилка не сохранялась или
-- не открывалась). Роутер ставится один раз и достаёт ОБА обработчика через
-- shared-таблицу _G.PiggyBridgeHandlers — оба скрипта регистрируют свои
-- функции там, и роутер вызывает нужную.
-- ============================================================================
_G.PiggyBridgeHandlers = _G.PiggyBridgeHandlers or {}

-- Владелец данных игрока и денег: действия ниже
_G.PiggyBridgeHandlers.Owner = function(action, player, extra)
	if not player or not player.UserId then return nil end
	if action == "HasPiggyX3" then
		return hasUpgrade(player, "PiggyX3")
	elseif action == "HasVIP" then
		return hasUpgrade(player, "VIP")
	elseif action == "GetInventory" then
		if not playerDataLoaded[player.UserId] then return {} end
		return playerInventories[player.UserId] or {}
	elseif action == "AddItem" then
		if not playerDataLoaded[player.UserId] or typeof(extra) ~= "table" then return false end
		playerInventories[player.UserId] = playerInventories[player.UserId] or {}
		table.insert(playerInventories[player.UserId], extra)
		markDataDirty(player)
		syncInventory(player)
		return true
	elseif action == "RemoveItemByUid" then
		if not playerDataLoaded[player.UserId] or typeof(extra) ~= "string" then return nil end
		local inv = playerInventories[player.UserId] or {}
		for i, item in ipairs(inv) do
			if item.Uid == extra then
				local removed = table.remove(inv, i)
				markDataDirty(player)
				syncInventory(player)
				return removed
			end
		end
		return nil
	elseif action == "AddMoney" then
		if not playerDataLoaded[player.UserId] then return false end
		local amount = math.max(0, math.floor(tonumber(extra) or 0))
		if amount <= 0 then return false end
		local money = getStats(player)
		money.Value = math.min(MAX_CURRENCY_CHANGE, money.Value + amount)
		markDataDirty(player)
		return true
	elseif action == "MarkDirty" then
		markDataDirty(player)
		return true
	elseif action == "IsLoaded" then
		return playerDataLoaded[player.UserId] == true and player:GetAttribute("PlayerDataLoaded") == true
	end
	return nil
end

-- Роутер: вызывается один раз. Действия делятся по префиксу:
-- Load/Serialize/TouchCycle/Cleanup -> State (PiggyBankServer)
-- всё остальное -> Owner (этот скрипт)
-- Роутер ставится один раз (флаг в _G), чтобы второй скрипт не перетирал
if not _G.PiggyBridgeRouterInstalled then
	_G.PiggyBridgeRouterInstalled = true
	PiggyBankBridge.OnInvoke = function(action, player, extra)
		if typeof(action) ~= "string" then return nil end
		if action == "Load" or action == "Serialize" or action == "TouchCycle" or action == "Cleanup" then
			local stateHandler = _G.PiggyBridgeHandlers.State
			if stateHandler then
				local ok, res = pcall(stateHandler, action, player, extra)
				if ok then return res end
				warn("[PiggyBridge] State handler error: " .. tostring(res))
				return nil
			end
			return nil
		end
		local owner = _G.PiggyBridgeHandlers.Owner
		if owner then
			local ok, res = pcall(owner, action, player, extra)
			if ok then return res end
			warn("[PiggyBridge] Owner handler error: " .. tostring(res))
			return nil
		end
		return nil
	end
end -- if not _G.PiggyBridgeRouterInstalled

UpgradeShopRequest.OnServerInvoke = function(player, action, upgradeId)
	local userId = player.UserId
	if not playerDataLoaded[userId] or not player:GetAttribute("PlayerDataLoaded") then
		return {Success = false, Message = "Данные ещё загружаются."}
	end
	local now = os.clock()
	if action == "Get" then
		if now - (upgradeRequestAt[userId] or 0) < 0.2 then
			return getUpgradeSnapshot(player)
		end
		upgradeRequestAt[userId] = now
		-- Мягкая допроверка некупленных Game Pass (раз в 10 сек), чтобы подхватить запоздалый кэш Roblox без перезахода.
		if now - (lastUpgradeRecheckAt[userId] or 0) >= 10 then
			lastUpgradeRecheckAt[userId] = now
			if refreshPlayerGamePasses(player, true) then
				syncLuckAttributes(player)
			end
		end
		return getUpgradeSnapshot(player)
	elseif action == "BuyCrystals" then
		if now - (upgradeBuyAt[userId] or 0) < 0.25 then
			return {Success = false, Message = "Не так быстро."}
		end
		upgradeBuyAt[userId] = now
		if typeof(upgradeId) ~= "string" or not UPGRADE_CONFIG[upgradeId] then
			return {Success = false, Message = "Неизвестное улучшение."}
		end
		if hasUpgrade(player, upgradeId) then
			local ownedSnapshot = getUpgradeSnapshot(player)
			ownedSnapshot.Message = "Улучшение уже куплено навсегда."
			UpgradeShopUpdated:FireClient(player, ownedSnapshot)
			return ownedSnapshot
		end

		upgradePurchaseLocks[userId] = upgradePurchaseLocks[userId] or {}
		if upgradePurchaseLocks[userId][upgradeId] then
			return {Success = false, Message = "Покупка уже обрабатывается. Подожди секунду."}
		end
		upgradePurchaseLocks[userId][upgradeId] = true

		local config = UPGRADE_CONFIG[upgradeId]
		local _, crystals = getStats(player)
		if crystals.Value < config.CrystalPrice then
			upgradePurchaseLocks[userId][upgradeId] = nil
			return {Success = false, Message = "Недостаточно кристаллов.", Crystals = crystals.Value}
		end

		if upgradeId == "PiggyX3" or upgradeId == "VIP" then
			callPiggyBridge("TouchCycle", player)
		end

		crystals.Value -= config.CrystalPrice
		playerUpgrades[userId] = playerUpgrades[userId] or {}
		playerUpgrades[userId][upgradeId] = true
		playerGamePasses[userId] = playerGamePasses[userId] or {}
		playerGamePasses[userId][upgradeId] = true
		syncLuckAttributes(player)
		markDataDirty(player)
		upgradePurchaseLocks[userId][upgradeId] = nil

		local snapshot = getUpgradeSnapshot(player)
		snapshot.Message = "Улучшение куплено навсегда! Повторная покупка недоступна."
		UpgradeShopUpdated:FireClient(player, snapshot)
		task.spawn(function()
			if player.Parent == Players and playerDataLoaded[userId] then
				savePlayerData(player, true)
			end
		end)
		return snapshot
	elseif action == "BuyBoostCrystals" then
		if typeof(upgradeId) ~= "string" or not TEMP_BOOST_CONFIG[upgradeId] then
			return {Success = false, Message = "Неизвестный временный буст."}
		end
		local config = TEMP_BOOST_CONFIG[upgradeId]
		upgradePurchaseLocks[player.UserId] = upgradePurchaseLocks[player.UserId] or {}
		local lockKey = "TimedBoost_" .. upgradeId
		if upgradePurchaseLocks[player.UserId][lockKey] then
			return {Success = false, Message = "Покупка уже обрабатывается. Подожди секунду."}
		end
		upgradePurchaseLocks[player.UserId][lockKey] = true

		local _, crystals = getStats(player)
		if crystals.Value < config.CrystalPrice then
			upgradePurchaseLocks[player.UserId][lockKey] = nil
			return {Success = false, Message = "Недостаточно кристаллов.", Crystals = crystals.Value}
		end

		crystals.Value -= config.CrystalPrice
		if not activateTimedBoost(player, upgradeId) then
			crystals.Value += config.CrystalPrice
			upgradePurchaseLocks[player.UserId][lockKey] = nil
			return {Success = false, Message = "Не удалось активировать буст. Кристаллы возвращены."}
		end
		markDataDirty(player)
		upgradePurchaseLocks[player.UserId][lockKey] = nil

		local snapshot = getUpgradeSnapshot(player)
		snapshot.Message = "Буст запущен. Повторная покупка продлевает таймер."
		task.spawn(function()
			if player.Parent == Players and playerDataLoaded[player.UserId] then
				savePlayerData(player, true)
			end
		end)
		return snapshot
	end
	return {Success = false, Message = "Неизвестная команда магазина."}
end

MarketplaceService.ProcessReceipt = function(receiptInfo)
	local productId = tonumber(receiptInfo.ProductId)
	local crystalAmount = productId and CRYSTAL_PRODUCT_CONFIG[productId]
	local boostId = productId and BOOST_PRODUCT_CONFIG[productId]
	if not crystalAmount and not boostId then
		warn("[SHOP RECEIPT] Неизвестный Developer Product:", tostring(receiptInfo.ProductId))
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	local player = Players:GetPlayerByUserId(receiptInfo.PlayerId)
	if not player or not playerDataLoaded[player.UserId] or not player:GetAttribute("PlayerDataLoaded") then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	local userId = player.UserId
	local purchaseId = tostring(receiptInfo.PurchaseId)
	processedDeveloperReceipts[userId] = processedDeveloperReceipts[userId] or {}

	if processedDeveloperReceipts[userId][purchaseId] then
		if playerDataDirty[userId] then
			if savingPlayers[userId] or not savePlayerData(player, true) then
				return Enum.ProductPurchaseDecision.NotProcessedYet
			end
		end
		return Enum.ProductPurchaseDecision.PurchaseGranted
	end

	if boostId then
		if not activateTimedBoost(player, boostId) then
			return Enum.ProductPurchaseDecision.NotProcessedYet
		end
	else
		local _, crystals = getStats(player)
		crystals.Value = math.min(MAX_CURRENCY_CHANGE, crystals.Value + crystalAmount)
	end

	processedDeveloperReceipts[userId][purchaseId] = true
	markDataDirty(player)
	if not savePlayerData(player, true) then
		warn("[SHOP RECEIPT] Не удалось сохранить награду; Roblox повторит обработку:", purchaseId)
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	return Enum.ProductPurchaseDecision.PurchaseGranted
end

MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(player, gamePassId, wasPurchased)
	if not wasPurchased or not player or player.Parent ~= Players then return end
	local userId = player.UserId

	for upgradeId, config in pairs(UPGRADE_CONFIG) do
		if tonumber(config.GamePassId) == tonumber(gamePassId) and tonumber(gamePassId) > 0 then
			local owned, active = false, false
			-- Сначала всегда проверяем реальное владение через MarketplaceService (GetPassOwnershipAsync / UserOwnsGamePassAsync).
			-- В опубликованной игре даём до 8 попыток на случай задержки кэша Roblox.
			local maxAttempts = RunService:IsStudio() and 2 or 8
			for attempt = 1, maxAttempts do
				task.wait(attempt == 1 and 0.35 or 1)
				owned, active = checkGamePassOwnership(player, gamePassId)
				if owned or active then break end
			end

			local studioMockGrant = (not owned and not active) and RunService:IsStudio()
			if studioMockGrant then
				print(string.format("[UPGRADE STUDIO GRANT] UserId=%d Upgrade=%s PassId=%d (тестовая покупка в Studio, без записи в live DataStore)", userId, upgradeId, tonumber(gamePassId)))
			end

			if owned or active or studioMockGrant then
				if upgradeId == "PiggyX3" or upgradeId == "VIP" then
					callPiggyBridge("TouchCycle", player)
				end

				playerGamePasses[userId] = playerGamePasses[userId] or {}
				playerGamePasses[userId][upgradeId] = true
				-- Game Pass entitlement читается из MarketplaceService при входе;
				-- в Upgrades (DataStore) сохраняем только отдельные покупки за кристаллы,
				-- чтобы пробный доступ (trial) не стал постоянным после окончания.
				syncLuckAttributes(player)
				markDataDirty(player)
				pushUpgradeShopSnapshot(player, "Покупка подтверждена! Улучшение активировано навсегда.")
			end

			break
		end
	end
end)

Players.PlayerAdded:Connect(setupPlayer)
for _, player in ipairs(Players:GetPlayers()) do
	task.spawn(setupPlayer, player)
end

Players.PlayerRemoving:Connect(function(player)
	local userId = player.UserId
	if inventoryRespawnConnections[userId] then
		inventoryRespawnConnections[userId]:Disconnect()
		inventoryRespawnConnections[userId] = nil
	end

	-- Дожидаемся текущего автосейва, затем сохраняем остаток таймеров и копилку
	-- до очистки таблиц игрока. Это важно и для паузы временных бустов при выходе.
	if playerDataLoaded[userId] then
		local waited = 0
		while savingPlayers[userId] and waited < 15 do
			task.wait(0.1)
			waited += 0.1
		end
		if savingPlayers[userId] then
			warn("[PlayerData] Save still running while removing " .. player.Name)
		else
			if not savePlayerData(player, true) then
				warn("[PlayerData] Final save failed while removing " .. player.Name)
			end
		end
	end
	-- PiggyBankBridge очищается строго после последнего Serialize.
	callPiggyBridge("Cleanup", player)

	if moneyChangedConnections[userId] then
		moneyChangedConnections[userId]:Disconnect()
		moneyChangedConnections[userId] = nil
	end
	lastClickTime[userId] = nil
	profileRequestTimes[userId] = nil
	auctionRequestAt[userId] = nil
	playerSelectedCase[userId] = nil
	playerInventories[userId] = nil
	playerFreeCooldowns[userId] = nil
	freeOpenLocks[userId] = nil
	processedDeveloperReceipts[userId] = nil
	playerLuckMultiplier[userId] = nil
	playerAutoSellLimit[userId] = nil
	playerUpgrades[userId] = nil
	playerGamePasses[userId] = nil
	playerTimedBoosts[userId] = nil
	lastBoostCheckpoint[userId] = nil
	upgradePurchaseLocks[userId] = nil
	upgradeRequestAt[userId] = nil
	upgradeBuyAt[userId] = nil
	lastUpgradeRecheckAt[userId] = nil
	playerDataLoaded[userId] = nil
	playerDataRevision[userId] = nil
	savingPlayers[userId] = nil
	lastSaveAt[userId] = nil
	pendingPiggyLoad[userId] = nil
	playerAutoSellRarity[userId] = nil
end)

task.spawn(function()
	while true do
		task.wait(1)
		local now = os.time()
		for _, player in ipairs(Players:GetPlayers()) do
			local userId = player.UserId
			if playerDataLoaded[userId] then
				local anyActive = false
				local boostMap = ensurePlayerTimedBoosts(userId)
				for boostId, config in pairs(TEMP_BOOST_CONFIG) do
					if config.Scope == "Player" then
						local boost = boostMap[boostId]
						local remaining = getPlayerBoostRemaining(userId, boostId, now)
						if remaining > 0 then
							anyActive = true
						elseif boost and (tonumber(boost.EndsAt) or 0) > 0 then
							if boostId == "PiggyX2" then
								-- До очистки атрибута учитываем последний отрезок x2.
								callPiggyBridge("TouchCycle", player)
							end
							boost.Remaining = 0
							boost.EndsAt = 0
							boost.TotalSeconds = 0
							syncPlayerBoostAttributes(player)
							if boostId == "LuckX2" then
								syncLuckAttributes(player)
							elseif boostId == "UpgradeFocus" then
								syncPlayerPerkAttributes(player)
							end
							markDataDirty(player)
						end
					end
				end
				if anyActive and now - (lastBoostCheckpoint[userId] or 0) >= BOOST_SAVE_CHECKPOINT_SECONDS then
					lastBoostCheckpoint[userId] = now
					markDataDirty(player)
				end
			end
		end

		local serverBoost = serverTimedBoosts.ServerLuckX2
		if serverBoost and (tonumber(serverBoost.EndsAt) or 0) > 0 and now >= serverBoost.EndsAt then
			serverBoost.EndsAt = 0
			serverBoost.TotalSeconds = 0
			syncServerBoostAttributes()
			saveStudioServerLuckBoostState()
		end
		local serverMutBoost = serverTimedBoosts.MegaMutationsServer
		if serverMutBoost and (tonumber(serverMutBoost.EndsAt) or 0) > 0 and now >= serverMutBoost.EndsAt then
			serverMutBoost.EndsAt = 0
			serverMutBoost.TotalSeconds = 0
			syncServerBoostAttributes()
		end
	end
end)

task.spawn(function()
	while true do
		task.wait(AUTOSAVE_INTERVAL)
		for _, player in ipairs(Players:GetPlayers()) do
			local userId = player.UserId
			if playerDataLoaded[userId] and playerDataDirty[userId] and not savingPlayers[userId] then
				savePlayerData(player, false)
				task.wait(0.25)
			end
		end
	end
end)

game:BindToClose(function()
	if StudioServerLuckBoostStore then
		local restoreDeadline = os.clock() + 10
		while not serverLuckBoostRestoreComplete and os.clock() < restoreDeadline do task.wait(0.1) end
		saveStudioServerLuckBoostState()
	end
	local pending = 0
	for userId, isDirty in pairs(playerDataDirty) do
		if isDirty and not savingPlayers[userId] then
			local player = Players:GetPlayerByUserId(userId)
			if player then
				pending += 1
				task.spawn(function()
					savePlayerData(player, true)
					playerDataDirty[userId] = nil
					pending -= 1
				end)
			end
		end
	end
	local deadline = os.clock() + 25
	while pending > 0 and os.clock() < deadline do
		task.wait(0.1)
	end
end)

SelectCaseEvent.OnServerEvent:Connect(function(player, caseId)
	if typeof(caseId) ~= "string" then return end
	local chosenCase = CasesData.GetCaseById(caseId)
	if not chosenCase then return end

	playerSelectedCase[player.UserId] = chosenCase.Id
	markDataDirty(player)
	SelectCaseEvent:FireClient(player, chosenCase, CasesData.GetPublicList())
end)

-- Лимит на игрока: не быстрее ClickCooldown и не более 10 начислений
-- за последние 1.0 секунды. Лимит скорости не отличает человека от автокликера.
EarnMoneyEvent.OnServerEvent:Connect(function(player, clickId)
	if not player or player.Parent ~= Players then return end
	local userId = player.UserId
	if not playerDataLoaded[userId] or player:GetAttribute("PlayerDataLoaded") ~= true then return end
	local stats = player:FindFirstChild("leaderstats")
	local money = stats and stats:FindFirstChild("Money")
	if not money or not (money:IsA("IntValue") or money:IsA("NumberValue")) then return end

	local now = os.clock()
	local state = lastClickTime[userId]
	if not state then
		state = {lastAccepted = nil, accepted = {}}
		lastClickTime[userId] = state
	end
	if state.lastAccepted and now - state.lastAccepted < CLICK_COOLDOWN then return end
	while #state.accepted > 0 and now - state.accepted[1] >= 1 do
		table.remove(state.accepted, 1)
	end
	if #state.accepted >= 10 then return end

	-- Атрибуты выставляет сервер событий; клиент не выбирает множитель.
	local multiplier = 1
	local endsAt = tonumber(ReplicatedStorage:GetAttribute("ActiveLiveEventEndsAt")) or 0
	if endsAt > os.time() then
		local configured = tonumber(ReplicatedStorage:GetAttribute("ActiveClickMultiplier")) or 1
		if configured == configured then multiplier = math.clamp(configured, 1, 20) end
	end
	-- Money — IntValue. Остаток дробной награды переносим на следующий
	-- засчитанный клик: при 5$ × 1.5 выплаты будут 7$, 8$, 7$, 8$.
	-- При смене события дробный остаток сбрасывается, чтобы старый бонус
	-- не начислился после завершения или смены множителя.
	local eventKey = tostring(ReplicatedStorage:GetAttribute("ActiveLiveEventId") or "") .. ":" .. tostring(endsAt) .. ":" .. tostring(multiplier)
	local carry = state.rewardEventKey == eventKey and (state.rewardCarry or 0) or 0
	local exactReward = CLICK_REWARD * multiplier + carry
	local reward = math.floor(exactReward + 1e-9)
	local newValue = money.Value + reward
	if reward <= 0 or newValue > MAX_CURRENCY_CHANGE then return end
	state.rewardEventKey = eventKey
	state.rewardCarry = math.max(0, exactReward - reward)
	state.lastAccepted = now
	table.insert(state.accepted, now)
	money.Value = newValue
	markDataDirty(player)
	-- Подтверждаем только засчитанное начисление, сумму определяет сервер.
	if typeof(clickId) == "number" and clickId == math.floor(clickId) and clickId >= 1 and clickId <= 2000000000 and player.Parent == Players then
		EarnMoneyEvent:FireClient(player, clickId, reward)
	end
	EngagementHook:Fire("EarnClick", player, 1)
end)

-- [ECONOMY 6] Было 0 / 0.5 / 1 / 1.5: при удаче ×10 топовый слот получал
-- вес ×31.6 — «редкий трофей» превращался в обычный дроп. Стало 0 / 0.25 /
-- 0.45 / 0.60 (из EconomyConfig.RarityLuckPower) + сама удача сжимается
-- кривой с убывающей отдачей (EconomyConfig.EffectiveLuck).
local RARITY_LUCK_POWER = (EconomyConfig and EconomyConfig.RarityLuckPower) or {
	["Ширпотреб"] = 0,
	["Засекреченное"] = 0.25,
	["Тайное"] = 0.45,
	["Редкий предмет"] = 0.6,
}

local function pickRandomItem(itemsList, luckMultiplier, caseId, bypassSoftCap)
	local luck = tonumber(luckMultiplier) or 1
	if luck ~= luck or luck == math.huge or luck == -math.huge then
		luck = 1
	end
	luck = math.clamp(luck, 0.01, MAX_LUCK_MULTIPLIER)

	-- [ECONOMY 6] Кривая с убывающей отдачей: ×1000 → ×2.35 максимум.
	-- Для личной админ-удачи (ADMIN_USER_IDS, adminLuck > 1) кап обходится.
	if not bypassSoftCap and EconomyConfig and EconomyConfig.EffectiveLuck then
		luck = EconomyConfig.EffectiveLuck(luck)
	end

	-- [ECONOMY 11] У кейса может быть своя (мягкая) кривая влияния удачи:
	-- для «Теневой серии» она gentler, чтобы бусты не выводили RTP за 115%.
	local luckPowers = RARITY_LUCK_POWER
	if caseId and EconomyConfig and EconomyConfig.GetLuckPower then
		luckPowers = EconomyConfig.GetLuckPower(caseId) or RARITY_LUCK_POWER
	end

	local weightedItems = {}
	local totalWeight = 0

	for _, item in ipairs(itemsList) do
		local baseWeight = math.max(0, tonumber(item.Weight) or 0)
		local rarityPower = luckPowers[item.Rarity] or 0
		local luckBoost = luck ^ rarityPower
		local adjustedWeight = baseWeight * luckBoost

		totalWeight += adjustedWeight
		table.insert(weightedItems, {
			Item = item,
			Weight = adjustedWeight,
		})
	end

	if totalWeight <= 0 then
		return itemsList[1]
	end

	local randomRoll = math.random() * totalWeight
	local currentWeight = 0
	for _, entry in ipairs(weightedItems) do
		currentWeight += entry.Weight
		if randomRoll <= currentWeight then
			return entry.Item
		end
	end
	return itemsList[#itemsList]
end

local function formatCooldownText(secondsLeft)
	secondsLeft = math.max(1, math.ceil(secondsLeft))
	local hours = math.floor(secondsLeft / 3600)
	local mins = math.floor((secondsLeft % 3600) / 60)
	local secs = secondsLeft % 60
	if hours > 0 then
		return string.format("%dч %02dм", hours, mins)
	elseif mins > 0 then
		return string.format("%dм %02dс", mins, secs)
	end
	return string.format("%dс", secs)
end

OpenCaseEvent.OnServerEvent:Connect(function(player, openCountRaw)
	local userId = player.UserId
	if not playerDataLoaded[userId] or not player:GetAttribute("PlayerDataLoaded") then
		OpenCaseEvent:FireClient(player, nil, "Данные ещё загружаются.")
		return
	end

	local maxOpens = getMaxOpensForPlayer(player)
	local rawNum = tonumber(openCountRaw)
	if rawNum == nil then
		rawNum = 1
	end
	if rawNum ~= rawNum or rawNum == math.huge or rawNum == -math.huge or rawNum % 1 ~= 0 then
		OpenCaseEvent:FireClient(player, nil, "Некорректное количество кейсов.")
		return
	end
	if rawNum < 1 then
		return
	end
	if rawNum > maxOpens then
		OpenCaseEvent:FireClient(player, nil, "Сейчас можно открыть максимум ×" .. tostring(maxOpens) .. " кейс(ов) за раз.")
		return
	end
	local openCount = math.clamp(math.floor(rawNum), 1, maxOpens)

	-- [ECONOMY 7] Не чаще одного открытия в OPEN_MIN_INTERVAL: спам запросами
	-- больше не превращается в бесконечную прокрутку и не грузит сервер.
	local nowOpen = os.clock()
	if (nowOpen - (lastOpenAt[userId] or 0)) < OPEN_MIN_INTERVAL then
		return
	end
	lastOpenAt[userId] = nowOpen

	local money, crystals = getStats(player)
	local currentCaseId = playerSelectedCase[userId]
	local currentCase = CasesData.GetCaseById(currentCaseId) or getDefaultCase()
	local currency = currentCase.Currency or "Money"

	if currency == "Free" then
		if openCount > 1 then
			OpenCaseEvent:FireClient(player, nil, "Бесплатный кейс можно открыть только ×1.")
			return
		end
		freeOpenLocks[userId] = freeOpenLocks[userId] or {}
		if freeOpenLocks[userId][currentCase.Id] then
			OpenCaseEvent:FireClient(player, nil, "Подожди секунду...")
			return
		end
		freeOpenLocks[userId][currentCase.Id] = true

		local cooldown = math.max(0, tonumber(currentCase.Cooldown) or 0)
		playerFreeCooldowns[userId] = playerFreeCooldowns[userId] or {}
		local lastClaim = tonumber(playerFreeCooldowns[userId][currentCase.Id]) or 0
		local now = os.time()
		local elapsed = now - lastClaim

		if cooldown > 0 and lastClaim > 0 and elapsed < cooldown then
			freeOpenLocks[userId][currentCase.Id] = nil
			OpenCaseEvent:FireClient(player, nil, "Кулдаун: ещё " .. formatCooldownText(cooldown - elapsed))
			return
		end

		playerFreeCooldowns[userId][currentCase.Id] = now
		if currentCase.Id == "FreeDaily" then
			crystals.Value = math.min(MAX_CURRENCY_CHANGE, crystals.Value + 1)
		end
		syncFreeCooldowns(player)
		markDataDirty(player)
		freeOpenLocks[userId][currentCase.Id] = nil
	elseif currency == "Crystals" then
		local vipDiscC = hasUpgrade(player, "VIP") and 0.15 or 0
		local discCrystal = math.clamp((tonumber(ReplicatedStorage:GetAttribute("ActiveCaseDiscount")) or 0) + vipDiscC, 0, 0.75)
		local baseCrystal = math.max(0, math.floor(tonumber(currentCase.Price) or 0))
		local unitPrice = math.max(1, math.floor(baseCrystal * (1 - discCrystal) + 0.5))
		local totalPrice = unitPrice * openCount
		if crystals.Value < totalPrice then
			OpenCaseEvent:FireClient(player, nil, "Недостаточно кристаллов! Нужно " .. totalPrice .. " ♦")
			return
		end
		local invCheck = playerInventories[userId] or {}
		local maxInvSlots = getMaxInventorySlots(player)
		local rarCheck = hasUpgrade(player, "SmartAutoSell") and math.clamp(math.floor(tonumber(playerAutoSellRarity[userId]) or 0), 0, 3) or 0
		if (#invCheck + openCount > maxInvSlots) and (math.floor(tonumber(playerAutoSellLimit[userId]) or 0) == 0) and rarCheck == 0 then
			OpenCaseEvent:FireClient(player, nil, string.format("Инвентарь полон (%d/%d)! Освободи место, включи авто-продажу или расширь слоты.", #invCheck, maxInvSlots))
			return
		end
		crystals.Value -= totalPrice
		markDataDirty(player)
	else
		local vipDiscM = hasUpgrade(player, "VIP") and 0.15 or 0
		local basePrice = math.max(0, math.floor(tonumber(currentCase.Price) or 0))
		local discount = math.clamp((tonumber(ReplicatedStorage:GetAttribute("ActiveCaseDiscount")) or 0) + vipDiscM, 0, 0.75)
		local unitPrice = math.max(1, math.floor(basePrice * (1 - discount) + 0.5))
		local totalPrice = unitPrice * openCount
		if money.Value < totalPrice then
			OpenCaseEvent:FireClient(player, nil, "Недостаточно монет! Нужно " .. totalPrice .. "$")
			return
		end
		local invCheck = playerInventories[userId] or {}
		local maxInvSlots = getMaxInventorySlots(player)
		local rarCheck = hasUpgrade(player, "SmartAutoSell") and math.clamp(math.floor(tonumber(playerAutoSellRarity[userId]) or 0), 0, 3) or 0
		if (#invCheck + openCount > maxInvSlots) and (math.floor(tonumber(playerAutoSellLimit[userId]) or 0) == 0) and rarCheck == 0 then
			OpenCaseEvent:FireClient(player, nil, string.format("Инвентарь полон (%d/%d)! Освободи место, включи авто-продажу или расширь слоты.", #invCheck, maxInvSlots))
			return
		end
		money.Value -= totalPrice
		markDataDirty(player)
	end

	local adminLuck = tonumber(playerLuckMultiplier[userId]) or 1
	local zoneLuck = tonumber(player:GetAttribute("ZoneLuckMultiplier")) or 1
	local passLuck = getPlayerPassLuckMultiplier(player)
	local timedPersonalLuck = getPlayerBoostMultiplier(userId, "LuckX2")
	local serverLuck = tonumber(ReplicatedStorage:GetAttribute("ServerLuckMultiplier")) or SERVER_LUCK_MULTIPLIER
	local timedServerLuck = getServerBoostMultiplier("ServerLuckX2")
	local luck = serverLuck * timedServerLuck * adminLuck * zoneLuck * passLuck * timedPersonalLuck
	local bypassSoftCap = (ADMIN_USER_IDS[userId] == true and adminLuck > 1)
	local extraMutationMult = (hasUpgrade(player, "VIP") and 1.25 or 1)
		* getPlayerBoostMultiplier(userId, "MutationSurgeX2")
		* getServerBoostMultiplier("MegaMutationsServer")
	syncLuckAttributes(player)

	local autoSellLimit = math.max(0, math.floor(tonumber(playerAutoSellLimit[userId]) or 0))
	local autoSellRarity = hasUpgrade(player, "SmartAutoSell") and math.clamp(math.floor(tonumber(playerAutoSellRarity[userId]) or 0), 0, 3) or 0
	local maxInvSlots = getMaxInventorySlots(player)
	local wonList = {}
	local autoSoldMoney = 0
	local autoSoldCount = 0
	local mutationHits = 0
	local highRarityHits = 0
	local inv = playerInventories[userId]

	for _ = 1, openCount do
		local wonItem = pickRandomItem(currentCase.Items, luck, currentCase.Id, bypassSoftCap)
		local mutatedItem = MutationService.Apply(wonItem, luck, bypassSoftCap, extraMutationMult)
		local rolledWear = pickRandomWear()
		applyWearToItem(mutatedItem, rolledWear)

		local itemPrice = math.max(0, math.floor(tonumber(mutatedItem.Price) or 0))
		-- [ECONOMY 8] Страховка: даже «джекпот × мутация × износ» не может
		-- превысить MAX_ITEM_PRICE (25 млн), чтобы одна выдача не сломала экономику.
		if itemPrice > MAX_ITEM_PRICE then
			itemPrice = MAX_ITEM_PRICE
			mutatedItem.Price = itemPrice
		end
		local rarRank = AUTO_SELL_RARITY_RANK[tostring(mutatedItem.Rarity or "")] or 4
		local rarityMatched = (autoSellRarity > 0 and rarRank <= autoSellRarity)
		local overflowAutoSell = (inv and #inv >= maxInvSlots)
		local isAutoSold = (autoSellLimit > 0 and itemPrice <= autoSellLimit) or rarityMatched or overflowAutoSell

		mutatedItem.AutoSold = isAutoSold
		table.insert(wonList, mutatedItem)

		LeaderboardEvent:Fire("CaseOpened", player, itemPrice)
		if mutatedItem.MutationId and mutatedItem.MutationId ~= "None" then
			mutationHits += 1
		end
		if mutatedItem.Rarity == "Тайное" or mutatedItem.Rarity == "Редкий предмет" then
			highRarityHits += 1
		end

		if isAutoSold then
			autoSoldMoney += itemPrice
			autoSoldCount += 1
		elseif inv then
			table.insert(inv, {
				Uid = HttpService:GenerateGUID(false),
				Name = mutatedItem.Name,
				Rarity = mutatedItem.Rarity,
				BasePrice = mutatedItem.BasePrice,
				Price = mutatedItem.Price,
				WearId = mutatedItem.WearId,
				WearShort = mutatedItem.WearShort,
				WearName = mutatedItem.WearName,
				WearMultiplier = mutatedItem.WearMultiplier,
				WearColor = mutatedItem.WearColor,
				MutationId = mutatedItem.MutationId,
				MutationName = mutatedItem.MutationName,
				MutationMultiplier = mutatedItem.MutationMultiplier,
				MutationColor = mutatedItem.MutationColor,
				CaseId = currentCase.Id,
				CaseName = currentCase.Name,
			})
		end
	end

	if autoSoldMoney > 0 then
		money.Value = math.min(MAX_CURRENCY_CHANGE, money.Value + autoSoldMoney)
	end
	if inv then
		markDataDirty(player)
		EngagementHook:Fire("OpenCase", player, openCount)
		if mutationHits > 0 then
			EngagementHook:Fire("CatchMutation", player, mutationHits)
		end
		if highRarityHits > 0 then
			EngagementHook:Fire("CatchHighRarity", player, highRarityHits)
		end
		if autoSoldCount > 0 then
			EngagementHook:Fire("SellItem", player, autoSoldCount)
		end
	end

	local totalWinPrice = 0
	for _, entry in ipairs(wonList) do
		totalWinPrice += math.max(0, math.floor(tonumber(entry.Price) or 0))
	end
	local fastSpinNow = isFastSpinActiveServer()
		or hasUpgrade(player, "TurboSpin")
		or getPlayerBoostMultiplier(userId, "FastSpinPersonal") > 1

	OpenCaseEvent:FireClient(player, wonList, currentCase.Items, {
		OpenCount = openCount,
		AutoSoldMoney = autoSoldMoney,
		AutoSoldCount = autoSoldCount,
		TotalWinPrice = totalWinPrice,
		FastSpin = fastSpinNow,
	})

	task.delay(fastSpinNow and 1.8 or 4.6, function()
		if player.Parent and playerInventories[userId] then
			syncInventory(player)
		end
	end)
end)

InventoryEvent.OnServerEvent:Connect(function(player, action, arg)
	local userId = player.UserId
	if action == "RequestSync" then
		local function syncWhenReady()
			for _ = 1, 80 do
				if not player.Parent then return end
				if playerDataLoaded[userId] and player:GetAttribute("PlayerDataLoaded") then
					syncInventory(player)
					return
				end
				task.wait(0.1)
			end
			warn("[Inventory] RequestSync timed out for " .. player.Name)
		end
		if playerDataLoaded[userId] and player:GetAttribute("PlayerDataLoaded") then
			syncInventory(player)
		else
			task.spawn(syncWhenReady)
		end
		return
	end

	local inv = playerInventories[userId]
	local money = getStats(player)
	if not inv then return end

	if action == "SellOne" and typeof(arg) == "string" then
		for index, item in ipairs(inv) do
			if item.Uid == arg then
				local sellPrice = math.max(0, math.floor(tonumber(item.Price) or 0))
				table.remove(inv, index)
				money.Value = math.min(MAX_CURRENCY_CHANGE, money.Value + sellPrice)
				markDataDirty(player)
				syncInventory(player)
				EngagementHook:Fire("SellItem", player, 1)
				return
			end
		end
	elseif action == "SellAll" then
		local soldCount = #inv
		local totalEarned = 0
		for _, item in ipairs(inv) do
			totalEarned += math.max(0, math.floor(tonumber(item.Price) or 0))
		end
		playerInventories[player.UserId] = {}
		money.Value = math.min(MAX_CURRENCY_CHANGE, money.Value + totalEarned)
		markDataDirty(player)
		syncInventory(player)
		if soldCount > 0 then
			EngagementHook:Fire("SellItem", player, soldCount)
		end
	elseif action == "SetAutoSell" then
		local rawLimit = tonumber(arg)
		if not rawLimit or rawLimit ~= rawLimit or rawLimit == math.huge or rawLimit == -math.huge then
			rawLimit = 0
		end
		local cleanLimit = math.clamp(math.floor(rawLimit), 0, MAX_CURRENCY_CHANGE)
		playerAutoSellLimit[player.UserId] = cleanLimit
		syncAutoSellAttribute(player)

		if cleanLimit > 0 and #inv > 0 then
			local kept = {}
			local soldMoney = 0
			local soldNow = 0
			for _, item in ipairs(inv) do
				local p = math.max(0, math.floor(tonumber(item.Price) or 0))
				if p <= cleanLimit then
					soldMoney += p
					soldNow += 1
				else
					table.insert(kept, item)
				end
			end
			if soldNow > 0 then
				playerInventories[player.UserId] = kept
				money.Value = math.min(MAX_CURRENCY_CHANGE, money.Value + soldMoney)
				syncInventory(player)
				EngagementHook:Fire("SellItem", player, soldNow)
			end
		end
		markDataDirty(player)
	elseif action == "SetAutoSellRarity" then
		if not hasUpgrade(player, "SmartAutoSell") then
			return
		end
		local rarTier = math.clamp(math.floor(tonumber(arg) or 0), 0, 3)
		playerAutoSellRarity[player.UserId] = rarTier
		syncPlayerPerkAttributes(player)
		if rarTier > 0 and #inv > 0 then
			local kept = {}
			local soldMoney = 0
			local soldNow = 0
			for _, item in ipairs(inv) do
				local rk = AUTO_SELL_RARITY_RANK[tostring(item.Rarity or "")] or 4
				if rk <= rarTier then
					soldMoney += math.max(0, math.floor(tonumber(item.Price) or 0))
					soldNow += 1
				else
					table.insert(kept, item)
				end
			end
			if soldNow > 0 then
				playerInventories[player.UserId] = kept
				money.Value = math.min(MAX_CURRENCY_CHANGE, money.Value + soldMoney)
				syncInventory(player)
				EngagementHook:Fire("SellItem", player, soldNow)
			end
		end
		markDataDirty(player)
	end
end)

ProfileRequest.OnServerInvoke = function(requestingPlayer, targetUserId)
	if typeof(targetUserId) ~= "number" or targetUserId % 1 ~= 0 then return nil end
	local now = os.clock()
	if profileRequestTimes[requestingPlayer.UserId] and now - profileRequestTimes[requestingPlayer.UserId] < 0.35 then
		return nil
	end
	profileRequestTimes[requestingPlayer.UserId] = now

	local target = Players:GetPlayerByUserId(targetUserId)
	if not target or not playerDataLoaded[targetUserId] then return nil end
	local money, crystals = getStats(target)
	local inventory = playerInventories[targetUserId] or {}
	local totalValue = 0
	local bestItems = {}
	for _, item in ipairs(inventory) do
		totalValue += math.max(0, tonumber(item.Price) or 0)
		table.insert(bestItems, {
			Name = tostring(item.Name or "Неизвестный предмет"),
			Rarity = tostring(item.Rarity or "Без редкости"),
			BasePrice = math.max(0, tonumber(item.BasePrice) or 0),
			Price = math.max(0, tonumber(item.Price) or 0),
			WearId = tostring(item.WearId or "FT"),
			WearShort = tostring(item.WearShort or "FT"),
			WearName = tostring(item.WearName or "Field-Tested (FT)"),
			WearMultiplier = tonumber(item.WearMultiplier) or 1,
			CaseId = tostring(item.CaseId or ""),
			CaseName = tostring(item.CaseName or ""),
			MutationId = tostring(item.MutationId or "None"),
			MutationName = tostring(item.MutationName or ""),
			MutationMultiplier = tonumber(item.MutationMultiplier) or 1,
			MutationColor = typeof(item.MutationColor) == "Color3" and item.MutationColor or nil,
		})
	end
	table.sort(bestItems, function(a, b)
		if a.Price == b.Price then
			return (a.MutationMultiplier or 1) > (b.MutationMultiplier or 1)
		end
		return a.Price > b.Price
	end)
	while #bestItems > 6 do table.remove(bestItems) end

	local auctionHistory = auctionPublicHistory(false) or {}
	local recentPurchases, recentSales = {}, {}
	for _, entry in ipairs(auctionHistory) do
		if tonumber(entry.WinnerId) == targetUserId and #recentPurchases < 5 then
			table.insert(recentPurchases, entry)
		end
		if tonumber(entry.SellerId) == targetUserId and #recentSales < 10 then
			table.insert(recentSales, entry)
		end
		if #recentPurchases >= 5 and #recentSales >= 10 then break end
	end

	local zoneNames = {
		"Стартовая зона", "Лесная зона", "Ледяная зона", "Пустынная зона",
		"Огненная зона", "Космическая зона", "Галактическая зона",
	}
	local zoneIndex = math.clamp(math.floor(tonumber(target:GetAttribute("UnlockedZone")) or 1), 1, #zoneNames)
	return {
		UserId = target.UserId,
		Name = target.Name,
		DisplayName = target.DisplayName,
		Money = money.Value,
		Crystals = crystals.Value,
		Rebirths = math.max(0, math.floor(tonumber(target:GetAttribute("Rebirths")) or 0)),
		ZoneIndex = zoneIndex,
		ZoneName = zoneNames[zoneIndex],
		ZoneCount = #zoneNames,
		InventoryCount = #inventory,
		InventoryTotalValue = totalValue,
		BestItems = bestItems,
		AuctionPurchases = recentPurchases,
		AuctionSales = recentSales,
	}
end

local function isValidFiniteNumber(value)
	return typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function adminReply(player, message)
	AdminCommandEvent:FireClient(player, "Result", message)
end

AdminCommandEvent.OnServerEvent:Connect(function(player, action, value)
	if not ADMIN_USER_IDS[player.UserId] then
		return
	end
	if typeof(action) ~= "string" then return end

	if action == "GetLuck" then
		AdminCommandEvent:FireClient(player, "Luck", nil, playerLuckMultiplier[player.UserId] or 1)
		return
	end

	local money, crystals = getStats(player)
	if action == "AddMoney" or action == "RemoveMoney" or action == "AddCrystals" or action == "RemoveCrystals" then
		if not isValidFiniteNumber(value) or value <= 0 or value % 1 ~= 0 or value > MAX_CURRENCY_CHANGE then
			adminReply(player, "Ошибка: сумма должна быть целым числом от 1 до 1 000 000 000")
			return
		end

		if action == "AddMoney" then
			money.Value = math.min(MAX_CURRENCY_CHANGE, money.Value + value)
			markDataDirty(player)
			adminReply(player, "Выдано " .. value .. "$")
		elseif action == "RemoveMoney" then
			money.Value = math.max(0, money.Value - value)
			markDataDirty(player)
			adminReply(player, "Снято " .. value .. "$")
		elseif action == "AddCrystals" then
			crystals.Value = math.min(MAX_CURRENCY_CHANGE, crystals.Value + value)
			markDataDirty(player)
			adminReply(player, "Выдано " .. value .. " кристаллов")
		elseif action == "RemoveCrystals" then
			crystals.Value = math.max(0, crystals.Value - value)
			markDataDirty(player)
			adminReply(player, "Снято " .. value .. " кристаллов")
		end
	elseif action == "SetLuck" then
		if not isValidFiniteNumber(value) or value <= 0 or value > MAX_LUCK_MULTIPLIER then
			adminReply(player, "Ошибка: удача должна быть больше 0 и не выше 1000×")
			return
		end
		playerLuckMultiplier[player.UserId] = value
		syncLuckAttributes(player)
		AdminCommandEvent:FireClient(player, "Luck", nil, value)
		adminReply(player, "Множитель удачи установлен: " .. tostring(value) .. "×")
	elseif action == "ResetLuck" then
		playerLuckMultiplier[player.UserId] = 1
		syncLuckAttributes(player)
		AdminCommandEvent:FireClient(player, "Luck", nil, 1)
		adminReply(player, "Удача сброшена до 1×")
	end
end)
