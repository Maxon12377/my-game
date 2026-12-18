--[[
	BattlePassConfig.luau (ReplicatedStorage > ModuleScript)
	Единый источник правды системы «Новогодний Батл-Пасс» (30 уровней, 20-дневный сезон):
	- Сезон: 20 дней (целевое закрытие за 14 дней + 6 дней запаса; 3 недельных цикла: 7 + 7 + 6 дн.)
	- Кривая 30 уровней: ровно 15 000 ⭐ (250 / 350 / 450 / 550 / 650 / 750 по блокам 5 уровней)
	- Пул за 14 дней: 14×(5×120 + 150) = 10 500 ⭐ + 2×(3×700 + 650) = 5 500 ⭐ → 16 000 ⭐
	- Пул за 20 дней: 20×750 = 15 000 ⭐ + 3×2 750 = 8 250 ⭐ → 23 250 ⭐ (комфортный догон пропущенных дней)
	- Используется BattlePassServer, BattlePassClient, CaseServer и UpgradeShop.
]]

local BattlePassConfig = {}

-- =========================================================================
-- СЕЗОН И ЦИКЛЫ СБРОСА (единая UTC-сетка для всех серверов)
-- 20-дневный сезон: цель — закрыть 30 уровней за 14 дней, + 6 дней запаса
-- =========================================================================
BattlePassConfig.SEASON_DURATION_DAYS = 20
BattlePassConfig.TARGET_COMPLETION_DAYS = 14
BattlePassConfig.CATCHUP_DAYS = BattlePassConfig.SEASON_DURATION_DAYS - BattlePassConfig.TARGET_COMPLETION_DAYS -- 6 дней запаса
BattlePassConfig.DAILY_RESET_SECONDS = 86400                                -- 24 часа
BattlePassConfig.WEEKLY_RESET_SECONDS = 7 * 86400                            -- 7 дней
BattlePassConfig.WEEKS_PER_SEASON = math.ceil(BattlePassConfig.SEASON_DURATION_DAYS / 7) -- 3 цикла (дн. 1–7, 8–14, 15–20)
BattlePassConfig.SEASON_DURATION_SECONDS = BattlePassConfig.SEASON_DURATION_DAYS * 86400 -- 1 728 000 с
-- Понедельник, 14 декабря 2026 00:00:00 UTC (старт Сезона 1; каждые 20 дней — новый сезон)
BattlePassConfig.SEASON_EPOCH = 1797206400

-- =========================================================================
-- ИДЕНТИФИКАТОРЫ И ЦЕНА ПЛАТНОЙ ВЕТКИ (ПРО-ПАСС НА 20 ДНЕЙ СЕЗОНА — DEVELOPER PRODUCT)
-- ВАЖНО: используется Developer Product (3747326810), а НЕ Game Pass,
-- чтобы игрок мог покупать ПРО-ПАСС заново после окончания 20-дневного срока!
-- =========================================================================
BattlePassConfig.BATTLE_PASS_PRODUCT_ID = 3747326810
BattlePassConfig.BATTLE_PASS_GAMEPASS_ID = 0 -- Game Pass отключён (он вечный и не позволяет повторную покупку)
BattlePassConfig.BATTLE_PASS_DURATION_DAYS = BattlePassConfig.SEASON_DURATION_DAYS -- 20 дней (привязан к длительности сезона)
BattlePassConfig.BATTLE_PASS_DURATION_SECONDS = BattlePassConfig.BATTLE_PASS_DURATION_DAYS * 86400 -- 1 728 000 с
BattlePassConfig.BATTLE_PASS_PRICE_ROBUX = 300 -- Должна совпадать с ценой Developer Product в Creator Dashboard

-- Опционально: разные Developer Product ID по номерам сезонов (если не указан — берётся BATTLE_PASS_PRODUCT_ID)
BattlePassConfig.SEASON_PRODUCT_IDS = {
	[1] = 3747326810,
}

BattlePassConfig.GAMEPASS_UPGRADE_ID = "BattlePassPro"
BattlePassConfig.SEASON_TITLE = "НОВОГОДНИЙ БАТЛ-ПАСС"
BattlePassConfig.TREE_MODEL_NAME = "Christmas tree"

function BattlePassConfig.GetProProductId(seasonNumber)
	local s = math.max(1, math.floor(tonumber(seasonNumber) or 1))
	local perSeason = tonumber(BattlePassConfig.SEASON_PRODUCT_IDS[s])
	if perSeason and perSeason > 0 then
		return perSeason
	end
	return tonumber(BattlePassConfig.BATTLE_PASS_PRODUCT_ID) or 0
end

function BattlePassConfig.GetCycleInfo(ts)
	local now = math.floor(tonumber(ts) or os.time())
	local elapsed = math.max(0, now - BattlePassConfig.SEASON_EPOCH)
	local seasonIndex = math.floor(elapsed / BattlePassConfig.SEASON_DURATION_SECONDS)
	local seasonStart = BattlePassConfig.SEASON_EPOCH + seasonIndex * BattlePassConfig.SEASON_DURATION_SECONDS
	local seasonEnd = seasonStart + BattlePassConfig.SEASON_DURATION_SECONDS

	local offsetInSeason = math.max(0, now - seasonStart)
	local weeksInSeason = BattlePassConfig.WEEKS_PER_SEASON
	local weekInSeason = math.min(weeksInSeason, math.floor(offsetInSeason / BattlePassConfig.WEEKLY_RESET_SECONDS) + 1)
	local weekKey = seasonIndex * weeksInSeason + (weekInSeason - 1)
	local weekEnd = math.min(seasonEnd, seasonStart + weekInSeason * BattlePassConfig.WEEKLY_RESET_SECONDS)

	local dayKey = math.floor(elapsed / BattlePassConfig.DAILY_RESET_SECONDS)
	local dayEnd = BattlePassConfig.SEASON_EPOCH + (dayKey + 1) * BattlePassConfig.DAILY_RESET_SECONDS
	local dayInSeason = math.min(BattlePassConfig.SEASON_DURATION_DAYS, math.floor(offsetInSeason / BattlePassConfig.DAILY_RESET_SECONDS) + 1)

	return {
		Now = now,
		SeasonIndex = seasonIndex,
		SeasonNumber = seasonIndex + 1,
		SeasonStart = seasonStart,
		SeasonEnd = seasonEnd,
		DayInSeason = dayInSeason,
		SecondsToNextSeason = math.max(0, seasonEnd - now),
		WeekInSeason = weekInSeason,
		WeeksInSeason = weeksInSeason,
		WeekKey = weekKey,
		SecondsToNextWeek = math.max(0, weekEnd - now),
		DayKey = dayKey,
		SecondsToNextDay = math.max(0, dayEnd - now),
	}
end

-- =========================================================================
-- БАЛАНС ЗАДАНИЙ: 5 ЕЖЕДНЕВНЫХ + 3 ЕЖЕНЕДЕЛЬНЫХ
-- 14 дней: 10 500 ⭐ (дн.) + 5 500 ⭐ (нед.) = 16 000 ⭐ (закрытие 30 уровней)
-- 20 дней: до 15 000 ⭐ (дн.) + 8 250 ⭐ (нед.) = 23 250 ⭐ (запас +6 дней)
-- =========================================================================
BattlePassConfig.DAILY_SLOTS_COUNT = 5
BattlePassConfig.DAILY_QUEST_STARS = 120   -- 5 × 120 = 600 ⭐
BattlePassConfig.DAILY_BONUS_STARS = 150   -- +150 ⭐ за закрытие 5/5 → итого 750 ⭐/день (10 500 ⭐ за 14 дн. / 15 000 ⭐ за 20 дн.)
BattlePassConfig.QUEST_STARS = BattlePassConfig.DAILY_QUEST_STARS -- совместимость

BattlePassConfig.WEEKLY_SLOTS_COUNT = 3
BattlePassConfig.WEEKLY_QUEST_STARS = 700  -- 3 × 700 = 2 100 ⭐
BattlePassConfig.WEEKLY_BONUS_STARS = 650  -- +650 ⭐ за закрытие 3/3 → итого 2 750 ⭐/нед. (5 500 ⭐ за 2 нед. / 8 250 ⭐ за 3 цикла)

-- Реальные GoalType, которые приходят с сервера через ServerStorage.EngagementHook:
--   OpenCase, EarnClick, SellItem, CatchMutation, CatchHighRarity (CaseServer)
--   PiggyCollect (PiggyBankServer)
--   UpgraderStart (UpgraderFactoryScript)
BattlePassConfig.DAILY_QUEST_POOL = {
	{ Id = "D_OpenCases_10",    GoalType = "OpenCase",        Target = 10, Title = "Открытие кейсов",      Description = "Открой 10 любых кейсов" },
	{ Id = "D_OpenCases_25",    GoalType = "OpenCase",        Target = 25, Title = "Серия открытий",       Description = "Открой 25 любых кейсов" },
	{ Id = "D_EarnClick_35",    GoalType = "EarnClick",       Target = 35, Title = "Быстрые пальцы",       Description = "Нажми кнопку заработка 35 раз" },
	{ Id = "D_EarnClick_80",    GoalType = "EarnClick",       Target = 80, Title = "Ударный клик",         Description = "Нажми кнопку заработка 80 раз" },
	{ Id = "D_SellItems_6",     GoalType = "SellItem",        Target = 6,  Title = "Оборот склада",        Description = "Продай 6 предметов из инвентаря" },
	{ Id = "D_SellItems_15",    GoalType = "SellItem",        Target = 15, Title = "Выгодный сбыт",        Description = "Продай 15 предметов из инвентаря" },
	{ Id = "D_CatchMutation_1", GoalType = "CatchMutation",   Target = 1,  Title = "Охотник за мутацией",  Description = "Выбей 1 предмет с мутацией" },
	{ Id = "D_CatchRare_1",     GoalType = "CatchHighRarity", Target = 1,  Title = "Редкая находка",       Description = "Выбей 1 скин «Тайное» или выше" },
	{ Id = "D_PiggyCollect_1",  GoalType = "PiggyCollect",    Target = 1,  Title = "Сбор с Копилки",       Description = "Собери прибыль с Копилки 1 раз" },
	{ Id = "D_UpgraderStart_1", GoalType = "UpgraderStart",   Target = 1,  Title = "Работа на заводе",     Description = "Запусти 1 апгрейд скина" },
}

BattlePassConfig.WEEKLY_QUEST_POOL = {
	{ Id = "W_OpenCases_120",   GoalType = "OpenCase",        Target = 120, Title = "Марафон кейсов",       Description = "Открой 120 любых кейсов за неделю" },
	{ Id = "W_OpenCases_200",   GoalType = "OpenCase",        Target = 200, Title = "Коллекционер недели",  Description = "Открой 200 любых кейсов за неделю" },
	{ Id = "W_SellItems_60",    GoalType = "SellItem",        Target = 60,  Title = "Торговый оборот",      Description = "Продай 60 предметов за неделю" },
	{ Id = "W_EarnClick_350",   GoalType = "EarnClick",       Target = 350, Title = "Трудоголик",           Description = "Нажми кнопку заработка 350 раз" },
	{ Id = "W_CatchMutation_5", GoalType = "CatchMutation",   Target = 5,   Title = "Мастер аномалий",      Description = "Выбей 5 предметов с мутацией" },
	{ Id = "W_CatchRare_4",     GoalType = "CatchHighRarity", Target = 4,   Title = "Охота за золотом",     Description = "Выбей 4 скина «Тайное» или выше" },
	{ Id = "W_PiggyCollect_4",  GoalType = "PiggyCollect",    Target = 4,   Title = "Умная копилка",        Description = "Собери прибыль с Копилки 4 раза" },
	{ Id = "W_UpgraderStart_3", GoalType = "UpgraderStart",   Target = 3,   Title = "Инженер недели",       Description = "Запусти 3 апгрейда на заводе" },
}

function BattlePassConfig.GetDailyQuestById(id)
	for _, q in ipairs(BattlePassConfig.DAILY_QUEST_POOL) do
		if q.Id == id then return q end
	end
	return nil
end

function BattlePassConfig.GetWeeklyQuestById(id)
	for _, q in ipairs(BattlePassConfig.WEEKLY_QUEST_POOL) do
		if q.Id == id then return q end
	end
	return nil
end

-- Детерминированный выбор count разных заданий (сначала разные GoalType, затем добор)
function BattlePassConfig.PickQuests(pool, count, seed)
	local candidates = table.clone(pool)
	local rng = Random.new(seed)
	for i = #candidates, 2, -1 do
		local j = rng:NextInteger(1, i)
		candidates[i], candidates[j] = candidates[j], candidates[i]
	end
	local chosen = {}
	local usedGoals = {}
	local usedIds = {}
	for _, spec in ipairs(candidates) do
		if #chosen >= count then break end
		if not usedGoals[spec.GoalType] then
			usedGoals[spec.GoalType] = true
			usedIds[spec.Id] = true
			table.insert(chosen, { Id = spec.Id, Progress = 0, Claimed = false })
		end
	end
	if #chosen < count then
		for _, spec in ipairs(candidates) do
			if #chosen >= count then break end
			if not usedIds[spec.Id] then
				usedIds[spec.Id] = true
				table.insert(chosen, { Id = spec.Id, Progress = 0, Claimed = false })
			end
		end
	end
	return chosen
end

-- =========================================================================
-- КРИВАЯ 30 УРОВНЕЙ = РОВНО 15 000 ⭐ (~14 дней активного закрытия)
--   Уровни  1–5:  250 ⭐ / ур. = 1 250 ⭐ (накоп.:  1 250)
--   Уровни  6–10: 350 ⭐ / ур. = 1 750 ⭐ (накоп.:  3 000)
--   Уровни 11–15: 450 ⭐ / ур. = 2 250 ⭐ (накоп.:  5 250)
--   Уровни 16–20: 550 ⭐ / ур. = 2 750 ⭐ (накоп.:  8 000)
--   Уровни 21–25: 650 ⭐ / ур. = 3 250 ⭐ (накоп.: 11 250)
--   Уровни 26–30: 750 ⭐ / ур. = 3 750 ⭐ (накоп.: 15 000)
-- =========================================================================
BattlePassConfig.MAX_LEVEL = 30
BattlePassConfig.LEVEL_COSTS = {
	250, 250, 250, 250, 250, --  1–5  (1 250)
	350, 350, 350, 350, 350, --  6–10 (1 750)
	450, 450, 450, 450, 450, -- 11–15 (2 250)
	550, 550, 550, 550, 550, -- 16–20 (2 750)
	650, 650, 650, 650, 650, -- 21–25 (3 250)
	750, 750, 750, 750, 750, -- 26–30 (3 750)
}

BattlePassConfig.CUMULATIVE_STARS = {}
do
	local acc = 0
	for lvl = 1, BattlePassConfig.MAX_LEVEL do
		acc += BattlePassConfig.LEVEL_COSTS[lvl]
		BattlePassConfig.CUMULATIVE_STARS[lvl] = acc
	end
	BattlePassConfig.TOTAL_STARS = acc -- 15 000 ⭐
end

function BattlePassConfig.GetLevelInfo(totalStars)
	local s = math.max(0, math.floor(tonumber(totalStars) or 0))
	local level = 0
	local spent = 0
	for lvl = 1, BattlePassConfig.MAX_LEVEL do
		local cost = BattlePassConfig.LEVEL_COSTS[lvl]
		if s >= spent + cost then
			spent += cost
			level = lvl
		else
			return {
				TotalStars = s,
				Level = level,
				NextLevel = lvl,
				StarsInLevel = s - spent,
				StarsNeeded = cost,
				IsMax = false,
				Progress = math.clamp((s - spent) / math.max(1, cost), 0, 1),
			}
		end
	end
	return {
		TotalStars = s,
		Level = BattlePassConfig.MAX_LEVEL,
		NextLevel = BattlePassConfig.MAX_LEVEL,
		StarsInLevel = BattlePassConfig.LEVEL_COSTS[BattlePassConfig.MAX_LEVEL],
		StarsNeeded = BattlePassConfig.LEVEL_COSTS[BattlePassConfig.MAX_LEVEL],
		IsMax = true,
		Progress = 1,
	}
end

-- =========================================================================
-- НАГРАДЫ 1–30 (Free: ледяной голубой, Paid: новогоднее золото / ПРО-ПАСС)
-- =========================================================================
local function rMoney(amount, label)
	return { Type = "Money", Amount = amount, Icon = "💵", Title = label, Short = label }
end
local function rCrystals(amount, label)
	return { Type = "Crystals", Amount = amount, Icon = "♦", Title = label, Short = label }
end
local function rLuck(minutes, label)
	return { Type = "LuckBoost", BoostId = "LuckX2", Seconds = minutes * 60, Minutes = minutes, Icon = "🍀", Title = "Удача ×2", Short = label or ("Удача ×2\n" .. tostring(minutes) .. " мин") }
end
local function rMut(minutes, label)
	return { Type = "MutationBoost", BoostId = "MutationSurgeX2", Seconds = minutes * 60, Minutes = minutes, Icon = "🧬", Title = "Мутации ×2", Short = label or ("Мутации ×2\n" .. tostring(minutes) .. " мин") }
end
local function rBundle(money, crystals, luckMin, mutMin, icon, title, short)
	return {
		Type = "Bundle",
		Money = money or 0,
		Crystals = crystals or 0,
		LuckSeconds = (luckMin or 0) * 60,
		MutSeconds = (mutMin or 0) * 60,
		Icon = icon or "🎁",
		Title = title,
		Short = short,
	}
end

BattlePassConfig.REWARDS = {
	[1]  = { Free = rMoney(1500, "1 500 $"),           Paid = rCrystals(50, "50 ♦") },
	[2]  = { Free = rCrystals(12, "12 ♦"),             Paid = rMoney(8000, "8 000 $") },
	[3]  = { Free = rMoney(2500, "2 500 $"),           Paid = rLuck(15, "Удача ×2\n15 мин") },
	[4]  = { Free = rLuck(10, "Удача ×2\n10 мин"),     Paid = rCrystals(75, "75 ♦") },
	[5]  = { Free = rCrystals(25, "25 ♦"),             Paid = rBundle(18000, 90, 15, 0, "🎁", "Набор ур. 5", "18 000 $\n+ 90 ♦") },

	[6]  = { Free = rMoney(5000, "5 000 $"),           Paid = rMut(15, "Мутации ×2\n15 мин") },
	[7]  = { Free = rCrystals(20, "20 ♦"),             Paid = rMoney(24000, "24 000 $") },
	[8]  = { Free = rMut(10, "Мутации ×2\n10 мин"),    Paid = rCrystals(110, "110 ♦") },
	[9]  = { Free = rMoney(7500, "7 500 $"),           Paid = rLuck(25, "Удача ×2\n25 мин") },
	[10] = { Free = rBundle(15000, 50, 15, 0, "🎄", "Праздничный", "15 000 $\n+ 50 ♦"),
		Paid = rBundle(65000, 220, 25, 20, "👑", "Премиум ур. 10", "65 000 $\n+ 220 ♦") },

	[11] = { Free = rMoney(12000, "12 000 $"),         Paid = rCrystals(140, "140 ♦") },
	[12] = { Free = rCrystals(35, "35 ♦"),             Paid = rMoney(55000, "55 000 $") },
	[13] = { Free = rLuck(15, "Удача ×2\n15 мин"),     Paid = rMut(25, "Мутации ×2\n25 мин") },
	[14] = { Free = rMoney(18000, "18 000 $"),         Paid = rCrystals(175, "175 ♦") },
	[15] = { Free = rCrystals(60, "60 ♦"),             Paid = rBundle(110000, 300, 30, 0, "🎁", "Набор ур. 15", "110 000 $\n+ 300 ♦") },

	[16] = { Free = rMoney(24000, "24 000 $"),         Paid = rLuck(30, "Удача ×2\n30 мин") },
	[17] = { Free = rMut(15, "Мутации ×2\n15 мин"),    Paid = rMoney(125000, "125 000 $") },
	[18] = { Free = rCrystals(55, "55 ♦"),             Paid = rCrystals(230, "230 ♦") },
	[19] = { Free = rMoney(32000, "32 000 $"),         Paid = rMut(30, "Мутации ×2\n30 мин") },
	[20] = { Free = rBundle(50000, 120, 20, 15, "🎄", "Зимний дар", "50 000 $\n+ 120 ♦"),
		Paid = rBundle(250000, 480, 30, 30, "👑", "Премиум ур. 20", "250 000 $\n+ 480 ♦") },

	[21] = { Free = rMoney(45000, "45 000 $"),         Paid = rCrystals(260, "260 ♦") },
	[22] = { Free = rCrystals(75, "75 ♦"),             Paid = rMoney(220000, "220 000 $") },
	[23] = { Free = rLuck(20, "Удача ×2\n20 мин"),     Paid = rLuck(40, "Удача ×2\n40 мин") },
	[24] = { Free = rMoney(60000, "60 000 $"),         Paid = rCrystals(320, "320 ♦") },
	[25] = { Free = rCrystals(110, "110 ♦"),           Paid = rBundle(380000, 550, 0, 40, "🎁", "Набор ур. 25", "380 000 $\n+ 550 ♦") },

	[26] = { Free = rMoney(80000, "80 000 $"),         Paid = rMut(45, "Мутации ×2\n45 мин") },
	[27] = { Free = rMut(20, "Мутации ×2\n20 мин"),    Paid = rMoney(500000, "500 000 $") },
	[28] = { Free = rCrystals(150, "150 ♦"),           Paid = rCrystals(600, "600 ♦") },
	[29] = { Free = rLuck(25, "Удача ×2\n25 мин"),     Paid = rLuck(45, "Удача ×2\n45 мин") },
	[30] = { Free = rBundle(250000, 350, 30, 0, "🏆", "Финал Зимы", "250 000 $\n+ 350 ♦"),
		Paid = rBundle(1500000, 1500, 60, 60, "👑", "Корона Нового Года", "1 500 000 $\n+ 1 500 ♦") },
}

function BattlePassConfig.FormatNumber(n)
	local s = tostring(math.max(0, math.floor(tonumber(n) or 0)))
	return (s:reverse():gsub("(%d%d%d)", "%1 "):reverse():gsub("^ ", ""))
end

return BattlePassConfig
