--[[
	EconomyConfig.lua
	Тип: ModuleScript
	Где лежит: ReplicatedStorage > EconomyConfig   (имя объекта строго EconomyConfig)

	════════════════════════════════════════════════════════════════════════
	ЕДИНЫЙ ИСТОЧНИК ПРАВДЫ ПО ЭКОНОМИКЕ
	════════════════════════════════════════════════════════════════════════
	Здесь живут ВСЕ цифры баланса: веса дропа, множители цен, кривая удачи,
	шансы мутаций, износ, доход с клика, цены зон, копилка, апгрейдер.
	Логика (ролл, выдача, продажа) — в CaseServer / MutationService и она
	только ЧИТАЕТ эти числа. Крутить баланс = править цифры ЗДЕСЬ.

	Принцип: казино со сдержанным отрицательным мат.ожиданием.
	  • 79% веса кейса — «ширпотреб» с множителем < 1 (слив/частичный возврат);
	  • крупный дроп — 0.2% (1 кейс из 500), ×30 к цене кейса;
	  • даже при максимальной удаче и бусте мутаций RTP остаётся < 1.

	RTP (возврат) при разных условиях — см. EconomyConfig.ComputeRtp().
]]

local EconomyConfig = {}

EconomyConfig.Version = "economy-2.0"

-- ══════════════════════════════════════════════════════════════════════════
--  1. РЕДКОСТИ И ВЛИЯНИЕ УДАЧИ НА НИХ
-- ══════════════════════════════════════════════════════════════════════════
-- Логика ролла: вес_i = базовый_вес_i * (эффективная_удача ^ power_редкости)
-- power = 0 → удача на этот слот НЕ влияет вообще (ширпотреб всегда сверху).
EconomyConfig.RarityLuckPower = {
	["Ширпотреб"] = 0.00,
	["Засекреченное"] = 0.25,
	["Тайное"] = 0.45,
	["Редкий предмет"] = 0.60,
}

-- Кривая удачи с убывающей отдачей:
--   eff = 1 + K * (L - 1) / (K + (L - 1)),   L — «сырая» удача (PersonalLuckMultiplier)
-- Асимптота = 1 + K, то есть даже удача ×1000 даёт не больше ×2.35.
EconomyConfig.Luck = {
	SoftCapK = 1.35,
	MinRaw = 0.5,
	MaxRaw = 256,      -- жёсткий предел «сырой» удачи (защита от админ-значений)
}

function EconomyConfig.EffectiveLuck(rawLuck)
	local L = tonumber(rawLuck) or 1
	if L ~= L or L == math.huge or L == -math.huge then
		L = 1
	end
	L = math.clamp(L, EconomyConfig.Luck.MinRaw, EconomyConfig.Luck.MaxRaw)
	if L <= 1 then
		return L -- штраф удачи (если кто-то поставит < 1) применяется как есть
	end
	local k = EconomyConfig.Luck.SoftCapK
	local x = L - 1
	return 1 + (k * x) / (k + x)
end

-- ══════════════════════════════════════════════════════════════════════════
--  2. ПРОФИЛИ КЕЙСОВ (веса 10 слотов + множители цены)
-- ══════════════════════════════════════════════════════════════════════════
-- Слоты 1–4  = «Ширпотреб»        (вес 79%, множители 0.30–0.62 → всегда в минус)
-- Слоты 5–7  = «Засекреченное»    (18%, 0.95–2.05)
-- Слоты 8–9  = «Тайное»           (2.8%, 4.20–9.50)
-- Слот 10    = «Редкий предмет»   (0.2%, ×30 — джекпот)
EconomyConfig.Profiles = {
	Money = {
		Weights = { 2600, 2200, 1800, 1300, 900, 550, 350, 200, 80, 20 },
		Mults = { 0.30, 0.40, 0.50, 0.62, 0.95, 1.35, 2.05, 4.20, 9.50, 30.00 },
		RtpScale = 1.00,
	},
	Crystals = {
		Weights = { 2600, 2200, 1800, 1300, 900, 550, 350, 200, 80, 20 },
		Mults = { 0.30, 0.40, 0.50, 0.62, 0.95, 1.35, 2.05, 4.20, 9.50, 30.00 },
		RtpScale = 0.93, -- кристаллы — премиальная валюта: возврат ниже
	},
	Free = {
		Weights = { 2600, 2200, 1800, 1300, 900, 550, 350, 200, 80, 20 },
		Mults = { 0.30, 0.40, 0.50, 0.62, 0.95, 1.35, 2.05, 4.20, 9.50, 30.00 },
		RtpScale = 0.78, -- бесплатные кейсы — это доход из воздуха, он должен быть маленьким
	},
}

-- Цена 1 ♦ в «деньгах» — общий курс для кейсов за кристаллы
EconomyConfig.CrystalUnit = 650
-- Множители прайс-листа (если нужно поднять/опустить цены кейсов, не трогая CaseData)
EconomyConfig.PriceScale = { Money = 1.0, Crystals = 1.0, Free = 1.0 }
-- База предметов бесплатных кейсов (30 / 150 / 900 в CaseData)
EconomyConfig.FreeBaseScale = 1.0

-- ══════════════════════════════════════════════════════════════════════════
--  2б. ИНДИВИДУАЛЬНЫЕ ПРОФИЛИ КЕЙСОВ (переопределяют профиль валюты)
-- ══════════════════════════════════════════════════════════════════════════
-- «ТЕНЕВАЯ СЕРИЯ» — кейсы Сумеречный ($4 000), Каратель ($8 400),
-- Следопыт ($12 000). Задача серии: НЕ плюс с каждого прокрута, но плавный
-- умеренный плюс на дистанции.
--
--   слоты 1–4  56% веса  — возврат 45–85% от цены кейса (минус, но не в ноль)
--   слоты 5–7  38% веса  — около безубытка / небольшой плюс (1.00–1.55)
--   слоты 8–9  5.5% веса — ощутимый плюс (2.40 / 4.60)
--   слот 10    0.5% веса — джекпот ×20 (1 из 200)
--
-- RTP ≈ 1.03 при удаче ×1, ≈ 1.04 при ×1.2 и не выше ≈ 1.11 даже при
-- удаче ×256 и бусте мутаций ×3 (проверяется через ComputeRtp).
local SHADOW_SERIES = {
	{ Id = "Phantom", Name = "Кейс «Сумеречный»" },
	{ Id = "Abyss", Name = "Кейс «Каратель»" },
	{ Id = "Immortal", Name = "Кейс «Следопыт»" },
}

local function makeShadowProfile(displayName)
	return {
		Name = displayName,
		-- у каждого кейса свои КОПИИ таблиц: правь один — остальные не меняются
		Weights = { 2200, 1600, 1100, 700, 1900, 1200, 700, 400, 150, 50 },
		Mults = { 0.45, 0.60, 0.72, 0.85, 1.00, 1.20, 1.55, 2.40, 4.60, 20.00 },
		RtpScale = 1.00,
		-- удача влияет на эти кейсы МЯГЧЕ, чем на остальные: даже максимум
		-- бустов не выводит возврат за верхнюю границу 115%
		RarityLuckPower = {
			["Ширпотреб"] = 0.00,
			["Засекреченное"] = 0.12,
			["Тайное"] = 0.30,
			["Редкий предмет"] = 0.40,
		},
	}
end

EconomyConfig.CaseOverrides = {}
for _, entry in ipairs(SHADOW_SERIES) do
	EconomyConfig.CaseOverrides[entry.Id] = makeShadowProfile(entry.Name)
end
EconomyConfig.ShadowSeries = SHADOW_SERIES

-- Профиль кейса: сначала индивидуальный (CaseOverrides), потом валютный
function EconomyConfig.GetProfile(currency, caseId)
	if caseId and EconomyConfig.CaseOverrides then
		local override = EconomyConfig.CaseOverrides[tostring(caseId)]
		if override then
			return override
		end
	end
	local key = tostring(currency or "Money")
	return EconomyConfig.Profiles[key] or EconomyConfig.Profiles.Money
end

-- Сила влияния удачи: у кейса может быть своя (мягкая) кривая
function EconomyConfig.GetLuckPower(caseId)
	if caseId and EconomyConfig.CaseOverrides then
		local override = EconomyConfig.CaseOverrides[tostring(caseId)]
		if override and override.RarityLuckPower then
			return override.RarityLuckPower
		end
	end
	return EconomyConfig.RarityLuckPower
end

-- ══════════════════════════════════════════════════════════════════════════
--  3. ИЗНОС (умножает цену предмета)
-- ══════════════════════════════════════════════════════════════════════════
EconomyConfig.Wear = {
	{ Id = "FN", Short = "FN", Name = "Factory New (FN)", Weight = 10, PriceMultiplier = 1.50, Color = Color3.fromRGB(102, 248, 162) },
	{ Id = "MW", Short = "MW", Name = "Minimal Wear (MW)", Weight = 22, PriceMultiplier = 1.20, Color = Color3.fromRGB(122, 218, 255) },
	{ Id = "FT", Short = "FT", Name = "Field-Tested (FT)", Weight = 34, PriceMultiplier = 1.00, Color = Color3.fromRGB(228, 234, 246) },
	{ Id = "WW", Short = "WW", Name = "Well-Worn (WW)", Weight = 20, PriceMultiplier = 0.75, Color = Color3.fromRGB(255, 196, 92) },
	{ Id = "BS", Short = "BS", Name = "Battle-Scarred (BS)", Weight = 14, PriceMultiplier = 0.55, Color = Color3.fromRGB(245, 118, 108) },
}

-- ══════════════════════════════════════════════════════════════════════════
--  4. МУТАЦИИ (шансы из RollRange, множители цены)
-- ══════════════════════════════════════════════════════════════════════════
EconomyConfig.MutationRollRange = 100000
EconomyConfig.Mutations = {
	{ Id = "Dark", Name = "Тёмная", Multiplier = 2, Chance = 1200, Color = Color3.fromRGB(100, 100, 120) },
	{ Id = "Light", Name = "Светлая", Multiplier = 3, Chance = 300, Color = Color3.fromRGB(220, 240, 255) },
	{ Id = "Holy", Name = "Святая", Multiplier = 5, Chance = 60, Color = Color3.fromRGB(255, 220, 100) },
	{ Id = "Impulsive", Name = "Импульсивная", Multiplier = 7, Chance = 12, Color = Color3.fromRGB(255, 90, 50) },
	{ Id = "Rainbow", Name = "Радужная", Multiplier = 10, Chance = 2, Color = Color3.fromRGB(200, 80, 255) },
	{ Id = "Unknown", Name = "Неопознанная", Multiplier = 15, Chance = 0.5, Color = Color3.fromRGB(80, 255, 220) },
}
-- Удача усиливает шанс мутации слабо (0.2) — иначе бусты превращаются в печатный станок
EconomyConfig.MutationLuckPower = 0.2
-- Потолок ивентового буста мутаций («Всплеск мутаций» и т.п.)
EconomyConfig.MaxGlobalMutationBoost = 3

-- ══════════════════════════════════════════════════════════════════════════
--  5. ДОХОДЫ, ЛИМИТЫ, БЕЗОПАСНОСТЬ
-- ══════════════════════════════════════════════════════════════════════════
EconomyConfig.Economy = {
	ClickReward = 15,          -- $ за клик «ЗАРАБОТАТЬ»
	ClickCooldown = 1.2,       -- сек между кликами (было 0.6 → 90 000$/час)
	ClickRewardPerZone = 0.25, -- +25% к клику за открытую зону (прогрессия ступенями)
	ClickRewardMax = 4000,     -- потолок одного клика

	MaxCurrencyChange = 1000000000,
	MaxItemPrice = 25000000,   -- страховка: ни один предмет не может стоить дороже
	OpenMinInterval = 0.45,    -- антиспам открытий (сек)
	MaxOpensPerRequest = 3,    -- сколько кейсов можно открыть за один запрос
	MaxInventoryItems = 500,
}

-- ══════════════════════════════════════════════════════════════════════════
--  6. ЗОНЫ (цены, удача за зону)
-- ══════════════════════════════════════════════════════════════════════════
EconomyConfig.Zones = {
	Prices = { 0, 10000, 30000, 100000, 250000, 600000, 1000000 },
	LuckPerZone = 0.05,          -- +5% «сырой» удачи за каждую открытую зону
	RebirthPriceMultiplier = 1.15,
}

-- ══════════════════════════════════════════════════════════════════════════
--  7. КОПИЛКА И АПГРЕЙДЕР (согласованы с доходом)
-- ══════════════════════════════════════════════════════════════════════════
EconomyConfig.Piggy = {
	RatePerHour = 0.002,  -- 0.2%/час от стоимости вклада (макс 6 предметов, 24 ч)
	MaxSeconds = 86400,
	MaxSlots = 6,
}

EconomyConfig.Upgrader = {
	-- 42% от цены скина за шаг износа. Максимальный шаг даёт +36%
	-- (0.55 → 0.75), поэтому ни один шаг износа не приносит прибыли.
	CostPercent = 0.42,
	MaxSlots = 3,
	DurationSeconds = 4 * 60 * 60,
}

-- ══════════════════════════════════════════════════════════════════════════
--  8. СПРАВОЧНАЯ МАТЕМАТИКА (для отчёта и для Output)
-- ══════════════════════════════════════════════════════════════════════════
local function wearAverage()
	local totalWeight, weighted = 0, 0
	for _, tier in ipairs(EconomyConfig.Wear) do
		local w = math.max(0, tonumber(tier.Weight) or 0)
		totalWeight += w
		weighted += w * (tonumber(tier.PriceMultiplier) or 1)
	end
	if totalWeight <= 0 then
		return 1
	end
	return weighted / totalWeight
end

local function mutationFactor(effectiveLuck)
	local base = tonumber(EconomyConfig.MutationRollRange) or 100000
	local sumChance, sumValue = 0, 0
	for _, mutation in ipairs(EconomyConfig.Mutations) do
		local chance = math.max(0, tonumber(mutation.Chance) or 0)
		local adjusted = chance * ((tonumber(effectiveLuck) or 1) ^ (EconomyConfig.MutationLuckPower or 0))
		sumChance += adjusted
		sumValue += adjusted * ((tonumber(mutation.Multiplier) or 1) - 1)
	end
	if base + sumChance <= 0 then
		return 1
	end
	return 1 + sumValue / (base + sumChance)
end

local RARITY_BY_SLOT = {
	[1] = "Ширпотреб", [2] = "Ширпотреб", [3] = "Ширпотреб", [4] = "Ширпотреб",
	[5] = "Засекреченное", [6] = "Засекреченное", [7] = "Засекреченное",
	[8] = "Тайное", [9] = "Тайное",
	[10] = "Редкий предмет",
}

-- RTP = сколько в среднем возвращает кейс (1.0 = ноль, 0.8 = −20%)
function EconomyConfig.ComputeRtp(currency, rawLuck, mutationBoost, caseId)
	local profile = EconomyConfig.GetProfile(currency, caseId)
	local luckPowers = EconomyConfig.GetLuckPower(caseId)
	local luck = EconomyConfig.EffectiveLuck(rawLuck or 1)
	local totalWeight, totalValue = 0, 0
	for slot = 1, 10 do
		local rarity = RARITY_BY_SLOT[slot] or "Ширпотреб"
		local power = luckPowers[rarity] or 0
		local weight = math.max(0, tonumber(profile.Weights[slot]) or 0) * (luck ^ power)
		local mult = (tonumber(profile.Mults[slot]) or 0) * (tonumber(profile.RtpScale) or 1)
		totalWeight += weight
		totalValue += weight * mult
	end
	if totalWeight <= 0 then
		return 0
	end
	local boost = math.clamp(tonumber(mutationBoost) or 1, 1, EconomyConfig.MaxGlobalMutationBoost)
	local mutation = mutationFactor(luck * (boost ^ 0.5))
	return (totalValue / totalWeight) * wearAverage() * mutation
end

function EconomyConfig.Describe()
	local profile = EconomyConfig.Profiles.Money
	local totalWeight, trashWeight = 0, 0
	for index = 1, 10 do
		totalWeight += profile.Weights[index] or 0
		if index <= 4 then
			trashWeight += profile.Weights[index] or 0
		end
	end

	local lines = { ("EconomyConfig %s — RTP (1.0 = ноль, 0.8 = −20%%)"):format(EconomyConfig.Version) }
	for _, currency in ipairs({ "Money", "Crystals", "Free" }) do
		lines[#lines + 1] = ("  %-8s luck×1 = %.3f | ×1.2 = %.3f | ×2 = %.3f | max luck + boost = %.3f"):format(
			currency,
			EconomyConfig.ComputeRtp(currency, 1),
			EconomyConfig.ComputeRtp(currency, 1.2),
			EconomyConfig.ComputeRtp(currency, 2.0),
			EconomyConfig.ComputeRtp(currency, EconomyConfig.Luck.MaxRaw, EconomyConfig.MaxGlobalMutationBoost)
		)
	end
	lines[#lines + 1] = ("  ширпотреб: %.1f%% веса, множители %.2f–%.2f (все < 1)"):format(
		trashWeight / totalWeight * 100,
		profile.Mults[1],
		profile.Mults[4]
	)
	for _, entry in ipairs(EconomyConfig.ShadowSeries or {}) do
		lines[#lines + 1] = ("  %-22s luck×1 = %.3f | ×1.2 = %.3f | max luck + boost = %.3f"):format(
			entry.Id,
			EconomyConfig.ComputeRtp("Money", 1, 1, entry.Id),
			EconomyConfig.ComputeRtp("Money", 1.2, 1, entry.Id),
			EconomyConfig.ComputeRtp("Money", EconomyConfig.Luck.MaxRaw, EconomyConfig.MaxGlobalMutationBoost, entry.Id)
		)
	end

	local jackpotShare = (profile.Weights[10] or 0) / totalWeight
	lines[#lines + 1] = ("  джекпот: %.2f%% (1 из %.0f), ×%.0f к цене кейса"):format(
		jackpotShare * 100,
		jackpotShare > 0 and 1 / jackpotShare or 0,
		profile.Mults[10]
	)
	return table.concat(lines, "\n")
end

return EconomyConfig
