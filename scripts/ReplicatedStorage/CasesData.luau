--[[
	CaseData.lua (в ReplicatedStorage лежит как CasesData / CaseData)
	Тип: ModuleScript

	[ECONOMY 1] Каталог кейсов оставлен как был (названия, порядок, цены),
	но ВЕСА ДРОПА И МНОЖИТЕЛИ ЦЕН больше НЕ хранятся здесь:
	они берутся из ReplicatedStorage.EconomyConfig (профили Money / Crystals / Free).
	Правишь баланс — правишь только EconomyConfig, этот файл трогать не нужно.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CasesData = {}

-- [ECONOMY 1] Единый конфиг экономики. Если модуля нет — работают старые
-- веса/множители из этого файла (игра не ломается, но баланс будет прежним).
local EconomyConfig
do
	local module = ReplicatedStorage:FindFirstChild("EconomyConfig")
	if module and module:IsA("ModuleScript") then
		local ok, result = pcall(require, module)
		if ok and typeof(result) == "table" then
			EconomyConfig = result
		else
			warn("[CaseData] EconomyConfig не загрузился: " .. tostring(result))
		end
	else
		warn("[CaseData] ReplicatedStorage.EconomyConfig не найден — используются встроенные веса кейсов.")
	end
end

local RARITIES = {
	"Ширпотреб", "Ширпотреб", "Ширпотреб", "Ширпотреб",
	"Засекреченное", "Засекреченное", "Засекреченное",
	"Тайное", "Тайное",
	"Редкий предмет",
}

-- Вспомогательный конструктор: каждый кейс получает свои веса и множители
-- (в сумме base RTP около 0.80–0.88 без учёта мутаций и удачи)
-- Порядок элементов в Names[1..10] строго соответствует слотам 1..10 в строке панели
local function makeCase(caseIndex, spec)
	local currency = spec.Currency or "Money"
	-- [ECONOMY 11] Передаём id кейса: у «Теневой серии» (Phantom/Abyss/Immortal)
	-- свой профиль весов из EconomyConfig.CaseOverrides, остальные кейсы — общий.
	local profile = EconomyConfig and EconomyConfig.GetProfile and EconomyConfig.GetProfile(currency, spec.Id) or nil
	local weights = (profile and profile.Weights) or spec.Weights
	local mults = (profile and profile.Mults) or spec.Mults
	local rtpScale = (profile and tonumber(profile.RtpScale)) or 1

	local priceScale = (EconomyConfig and EconomyConfig.PriceScale and tonumber(EconomyConfig.PriceScale[currency])) or 1
	local price = math.max(0, math.floor((tonumber(spec.Price) or 0) * priceScale + 0.5))

	-- База предмета: для денежных кейсов 1 к 1, для кристаллов — по курсу CrystalUnit,
	-- для бесплатных — фиксированная (30 / 150 / 900), иначе они бы стоили 0.
	local base
	if currency == "Free" then
		local freeScale = (EconomyConfig and tonumber(EconomyConfig.FreeBaseScale)) or 1
		base = math.max(1, math.floor((tonumber(spec.BaseUnit) or 1) * freeScale + 0.5))
	elseif currency == "Crystals" then
		local unit = (EconomyConfig and tonumber(EconomyConfig.CrystalUnit)) or 650
		base = math.max(1, math.floor(price * unit + 0.5))
	else
		base = math.max(1, price)
	end

	local items = {}

	for slotIndex = 1, 10 do
		local w = weights[slotIndex] or 1
		local m = (mults[slotIndex] or 0.1) * rtpScale
		local itemPrice = math.max(1, math.floor(base * m + 0.5))
		table.insert(items, {
			CaseIndex = caseIndex,
			SlotIndex = slotIndex,
			IconKey = spec.Id .. "_" .. tostring(slotIndex),
			Name = spec.Names[slotIndex],
			Rarity = RARITIES[slotIndex],
			Weight = w,
			Price = itemPrice,
		})
	end

	return {
		Index = caseIndex,
		Id = spec.Id,
		Name = spec.Name,
		Price = price,
		Currency = currency,
		Cooldown = spec.Cooldown,
		AccentColor = spec.AccentColor,
		Items = items,
	}
end

-- [ECONOMY 1] Старые профили оставлены только как аварийный fallback:
-- если EconomyConfig не найден в ReplicatedStorage, веса берутся отсюда.
-- Основной баланс — в EconomyConfig.Profiles.
local PROFILE_STARTER = {
	Weights = { 22, 20, 17, 13, 8, 7, 5, 3, 2, 1 },
	Mults   = { 0.15, 0.20, 0.25, 0.35, 0.75, 0.90, 1.15, 2.20, 3.40, 9.50 },
}

local PROFILE_BALANCED = {
	Weights = { 19, 18, 16, 14, 9, 8, 6, 5, 3, 2 },
	Mults   = { 0.12, 0.16, 0.20, 0.28, 0.70, 0.88, 1.05, 2.30, 3.20, 10.00 },
}

local PROFILE_HIGH_ROLLER = {
	Weights = { 21, 19, 16, 13, 8, 7, 5, 4, 3, 2 },
	Mults   = { 0.10, 0.14, 0.18, 0.24, 0.65, 0.80, 0.95, 2.40, 3.60, 12.50 },
}

local PROFILE_STEADY_GRIND = {
	Weights = { 17, 17, 16, 15, 10, 9, 7, 5, 3, 1 },
	Mults   = { 0.18, 0.22, 0.28, 0.36, 0.78, 0.95, 1.12, 2.00, 2.85, 8.20 },
}

local PROFILE_FREE = {
	Weights = { 22, 20, 17, 14, 8, 7, 5, 4, 2, 1 },
	Mults   = { 0.15, 0.20, 0.25, 0.35, 0.70, 0.85, 1.05, 2.10, 3.00, 8.00 },
}

local PROFILE_CRYSTAL = {
	Weights = { 18, 17, 16, 14, 9, 8, 7, 5, 4, 2 },
	Mults   = { 0.14, 0.18, 0.24, 0.32, 0.75, 0.92, 1.12, 2.45, 3.50, 11.50 },
}

-- 1 ♦ по прогрессии ≈ 650$
local CRYSTAL_UNIT = 650

local RAW_SPECS = {
	-- 1. КЕЙСЫ ЗА КРИСТАЛЛЫ
	{
		Id = "CrystalTier1",
		Name = "Кейс «Спектр света»",
		Price = 15,
		Currency = "Crystals",
		AccentColor = Color3.fromRGB(95, 215, 255),
		BaseUnit = 15 * CRYSTAL_UNIT,
		Weights = PROFILE_CRYSTAL.Weights,
		Mults = PROFILE_CRYSTAL.Mults,
		Names = {
			"P250 | Неоновое пламя",
			"MAC-10 | Белый медведь",
			"MP9 | Модульный",
			"FAMAS | Высший порядок",
			"AUG | Сквозь время",
			"M4A4 | Император",
			"AWP | Азимов",
			"Five-SeveN | Разъярённая толпа",
			"AK-47 | Императрица",
			"Нож с лезвием-крюком | Градиент",
		},
	},
	{
		Id = "CrystalTier2",
		Name = "Кейс «Двойной спектр»",
		Price = 45,
		Currency = "Crystals",
		AccentColor = Color3.fromRGB(165, 115, 255),
		BaseUnit = 45 * CRYSTAL_UNIT,
		Weights = PROFILE_CRYSTAL.Weights,
		Mults = PROFILE_CRYSTAL.Mults,
		Names = {
			"Glock-18 | Пулевая королева",
			"MAG-7 | Престиж",
			"SG 553 | Апокалипсис",
			"MP5-SD | Неоновый принц",
			"M4A1-S | Игрок два",
			"Desert Eagle | Код красный",
			"AWP | Поток информации",
			"M4A4 | Звёздный крейсер",
			"AK-47 | Неоновая революция",
			"Нож-бабочка | Градиент",
		},
	},
	{
		Id = "CrystalTier3",
		Name = "Кейс «Сны и тени»",
		Price = 120,
		Currency = "Crystals",
		AccentColor = Color3.fromRGB(255, 210, 75),
		BaseUnit = 120 * CRYSTAL_UNIT,
		Weights = PROFILE_CRYSTAL.Weights,
		Mults = PROFILE_CRYSTAL.Mults,
		Names = {
			"Five-SeveN | Каракули",
			"MAC-10 | Заточение",
			"USP-S | Билет в ад",
			"PP-Bizon | Космокот",
			"Dual Berettas | Плод воображения",
			"FAMAS | Быстрый взгляд",
			"MP7 | Дух бездны",
			"MP9 | Звёздный защитник",
			"AK-47 | Ночной кошмар",
			"Нож-бабочка | Изумрудная волна",
		},
	},

	-- 2. БЕСПЛАТНЫЕ КЕЙСЫ
	{
		Id = "FreeRescue",
		Name = "Кейс «Вольтаж»",
		Price = 0,
		Currency = "Free",
		Cooldown = 900, -- 15 минут
		AccentColor = Color3.fromRGB(90, 225, 155),
		BaseUnit = 30,
		Weights = PROFILE_FREE.Weights,
		Mults = PROFILE_FREE.Mults,
		Names = {
			"Dual Berettas | Убежище",
			"MAC-10 | Световой короб",
			"Nova | Тёмная сигила",
			"Glock-18 | Блок-18",
			"M4A1-S | Чёрный лотос",
			"Zeus x27 | Олимп",
			"USP-S | Зубоскал",
			"AWP | Хромовая пушка",
			"AK-47 | Наследство",
			"Нож Кукри | Градиент",
		},
	},
	{
		Id = "FreeHourly",
		Name = "Кейс «Переворот»",
		Price = 0,
		Currency = "Free",
		Cooldown = 3600, -- 1 час
		AccentColor = Color3.fromRGB(80, 195, 255),
		BaseUnit = 150,
		Weights = PROFILE_FREE.Weights,
		Mults = PROFILE_FREE.Mults,
		Names = {
			"SG 553 | Киберсила",
			"P250 | Реконструкция",
			"MP9 | Пуховик",
			"Glock-18 | Умбра",
			"MAC-10 | Саккуба",
			"AWP | Двойственность",
			"M4A1-S | Эмфорозавр-S",
			"M4A4 | Темукау",
			"AK-47 | Выстрел в голову",
			"Специальные перчатки | Порок",
		},
	},
	{
		Id = "FreeDaily",
		Name = "Кейс «Трещина»",
		Price = 0,
		Currency = "Free",
		Cooldown = 86400, -- 24 часа (+1 кристалл)
		AccentColor = Color3.fromRGB(255, 195, 65),
		BaseUnit = 900,
		Weights = PROFILE_FREE.Weights,
		Mults = PROFILE_FREE.Mults,
		Names = {
			"P90 | Призрак",
			"SG 553 | Виртуальный мир",
			"SSG 08 | Главное событие",
			"P2000 | Дождь из пуль",
			"AK-47 | Легион Анубиса",
			"M4A4 | Зубная фея",
			"MP9 | Поток информации",
			"Desert Eagle | Печатная плата",
			"AK-47 | Кровавый спорт",
			"Скелетный нож | Градиент",
		},
	},

	-- 3. ОЧЕНЬ ДЕШЁВЫЕ КЕЙСЫ (до Стартового за 100$)
	{
		Id = "Micro",
		Name = "Кейс «Гадюка»",
		Price = 15,
		Currency = "Money",
		AccentColor = Color3.fromRGB(120, 215, 145),
		BaseUnit = 15,
		Weights = PROFILE_STARTER.Weights,
		Mults = PROFILE_STARTER.Mults,
		Names = {
			"CZ75-Auto | Вектор",
			"SG 553 | Киберсила",
			"Glock-18 | Очищение",
			"P250 | Черпак",
			"AK-47 | Наследство",
			"M4A4 | В ролях",
			"USP-S | Захват",
			"M4A1-S | Контроль",
			"AK-47 | Выстрел в голову",
			"Перчатки спецназа | Кровавое стекло",
		},
	},
	{
		Id = "Pocket",
		Name = "Кейс «Последний раунд»",
		Price = 35,
		Currency = "Money",
		AccentColor = Color3.fromRGB(90, 200, 165),
		BaseUnit = 35,
		Weights = PROFILE_STARTER.Weights,
		Mults = PROFILE_STARTER.Mults,
		Names = {
			"MP9 | Чёрный песок",
			"SG 553 | Алоха",
			"Glock-18 | Лунная ночь",
			"USP-S | Кортекс",
			"AUG | Стимфалий",
			"AWP | Мортис",
			"UMP-45 | Арктический волк",
			"MP7 | Кровавый спорт",
			"M4A4 | Нео-нуар",
			"Водительские перчатки | Королевский змей",
		},
	},
	{
		Id = "Budget",
		Name = "Кейс «Линия огня»",
		Price = 70,
		Currency = "Money",
		AccentColor = Color3.fromRGB(70, 185, 130),
		BaseUnit = 70,
		Weights = PROFILE_STARTER.Weights,
		Mults = PROFILE_STARTER.Mults,
		Names = {
			"MP9 | Рулетка",
			"Glock-18 | Водяная книга",
			"P90 | Покинутый",
			"Dual Berettas | Кобра",
			"M4A1-S | Кошмар",
			"Sawed-Off | Пожиратель",
			"CZ75-Auto | Красный ястреб",
			"Desert Eagle | Код красный",
			"AK-47 | Неоновая революция",
			"Нож с лезвием-крюком | Волны",
		},
	},

	-- 4. БАЗОВЫЕ 12 КЕЙСОВ (плавная лестница прогрессии)
	{
		Id = "Starter",
		Name = "Кейс «Закрытый сектор»",
		Price = 100,
		Currency = "Money",
		AccentColor = Color3.fromRGB(46, 184, 92),
		BaseUnit = 100,
		Weights = PROFILE_STARTER.Weights,
		Mults = PROFILE_STARTER.Mults,
		Names = {
			"Glock-18 | Оксид",
			"MP9 | Модульный",
			"P250 | Никогда не отступай",
			"FAMAS | Глаз Афины",
			"Desert Eagle | Меха-промышленность",
			"MP5-SD | Оксид",
			"UMP-45 | Восхождение",
			"AK-47 | Азимов",
			"AWP | Нео-нуар",
			"Медвежий нож | Градиент",
		},
	},
	{
		Id = "Rifle",
		Name = "Кейс «Призрачный спектр»",
		Price = 200,
		Currency = "Money",
		AccentColor = Color3.fromRGB(66, 165, 245),
		BaseUnit = 200,
		Weights = PROFILE_STEADY_GRIND.Weights,
		Mults = PROFILE_STEADY_GRIND.Mults,
		Names = {
			"MAC-10 | Последнее слово",
			"Desert Eagle | Оксид",
			"P250 | Реальность",
			"SCAR-20 | Кровавый спорт",
			"M4A1-S | Декодер",
			"UMP-45 | Механическая пушка",
			"Galil AR | Синий титан",
			"AK-47 | Кровавый спорт",
			"USP-S | Неонуар",
			"Керамбит | Градиент",
		},
	},
	{
		Id = "Elite",
		Name = "Кейс «Тёмный спектр»",
		Price = 380,
		Currency = "Money",
		AccentColor = Color3.fromRGB(235, 75, 75),
		BaseUnit = 380,
		Weights = PROFILE_BALANCED.Weights,
		Mults = PROFILE_BALANCED.Mults,
		Names = {
			"Glock-18 | Высший порядок",
			"TEC-9 | Авария",
			"FAMAS | Высший порядок",
			"MP9 | Goo",
			"M4A4 | Безлюдный космос",
			"PP-Bizon | Фантом",
			"SG 553 | Фантом",
			"AK-47 | Императрица",
			"P250 | Видение",
			"Нож-бабочка | Мраморный градиент",
		},
	},
	{
		Id = "Cyberpunk",
		Name = "Кейс «Гамма-импульс»",
		Price = 620,
		Currency = "Money",
		AccentColor = Color3.fromRGB(0, 229, 255),
		BaseUnit = 620,
		Weights = PROFILE_HIGH_ROLLER.Weights,
		Mults = PROFILE_HIGH_ROLLER.Mults,
		Names = {
			"Five-SeveN | Взлом",
			"P90 | Граффити",
			"MAC-10 | Карнавал",
			"Nova | Exo",
			"M4A1-S | Мгновение",
			"P2000 | Империал",
			"SG 553 | Ядерный сад",
			"AK-47 | Неоновая революция",
			"AWP | Азимов",
			"Штык-нож M9 | Гамма-волны",
		},
	},
	{
		Id = "Shadow",
		Name = "Кейс «Гамма-взрыв»",
		Price = 950,
		Currency = "Money",
		AccentColor = Color3.fromRGB(156, 39, 176),
		BaseUnit = 950,
		Weights = PROFILE_BALANCED.Weights,
		Mults = PROFILE_BALANCED.Mults,
		Names = {
			"Glock-18 | Пулевая королева",
			"FAMAS | Скрытый ход",
			"CZ75-Auto | Империал",
			"XM1014 | Slipstream",
			"AUG | Сидакшн",
			"MP9 | Воздушный замок",
			"SCAR-20 | Скрытый ход",
			"AK-47 | Неоновая революция",
			"AWP | Азимов",
			"Керамбит | Изумрудная волна",
		},
	},
	{
		Id = "Magma",
		Name = "Кейс «Хром»",
		Price = 1400,
		Currency = "Money",
		AccentColor = Color3.fromRGB(255, 112, 67),
		BaseUnit = 1400,
		Weights = PROFILE_HIGH_ROLLER.Weights,
		Mults = PROFILE_HIGH_ROLLER.Mults,
		Names = {
			"Glock-18 | Катакомбы",
			"M249 | Система безопасности",
			"MP9 | Смертельный яд",
			"XM1014 | Квазар",
			"Dual Berettas | Городской шок",
			"MAC-10 | Малахит",
			"AK-47 | Пустынный повстанец",
			"AWP | Ман-о'-вар",
			"Galil AR | Chatterbox",
			"Нож-бабочка | Сапфировая волна",
		},
	},
	{
		Id = "Toxic",
		Name = "Кейс «Хром II»",
		Price = 2000,
		Currency = "Money",
		AccentColor = Color3.fromRGB(118, 255, 3),
		BaseUnit = 2000,
		Weights = PROFILE_STEADY_GRIND.Weights,
		Mults = PROFILE_STEADY_GRIND.Mults,
		Names = {
			"P250 | Валентность",
			"UMP-45 | Бунт",
			"AK-47 | Элитное снаряжение",
			"AWP | Червь",
			"MAG-7 | Heat",
			"Five-SeveN | Обезьянье дело",
			"M4A1-S | Гипербест",
			"M4A4 | День и ночь",
			"MAC-10 | Неоновый гонщик",
			"Штык-нож M9 | Рубиновая волна",
		},
	},
	{
		Id = "Syndicate",
		Name = "Кейс «Хром III»",
		Price = 2800,
		Currency = "Money",
		AccentColor = Color3.fromRGB(255, 64, 129),
		BaseUnit = 2800,
		Weights = PROFILE_BALANCED.Weights,
		Mults = PROFILE_BALANCED.Mults,
		Names = {
			"SG 553 | Атлас",
			"Dual Berettas | Дуэлянты",
			"P2000 | Пособие по выживанию",
			"AUG | Сайрекс",
			"Galil AR | Огненный",
			"M4A1-S | Золотая спираль",
			"CZ75-Auto | Красный ястреб",
			"PP-Bizon | Суд",
			"AK-47 | Поинт-дизаррей",
			"Керамбит | Мраморный градиент",
		},
	},
	{
		Id = "Phantom",
		Name = "Кейс «Сумеречный»",
		Price = 4000,
		Currency = "Money",
		AccentColor = Color3.fromRGB(124, 77, 255),
		BaseUnit = 4000,
		Weights = PROFILE_HIGH_ROLLER.Weights,
		Mults = PROFILE_HIGH_ROLLER.Mults,
		Names = {
			"MAG-7 | Нео-нуар",
			"FAMAS | Выживший",
			"Glock-18 | Призрак",
			"P250 | Бумажный змей",
			"M4A1-S | Золотая спираль",
			"G3SG1 | Палач",
			"SSG 08 | Большая игра",
			"AK-47 | Вулкан",
			"USP-S | Убийство подтверждено",
			"Нож-бабочка | Кровавая паутина",
		},
	},
	{
		Id = "Royale",
		Name = "Кейс «Барабан»",
		Price = 5800,
		Currency = "Money",
		AccentColor = Color3.fromRGB(255, 215, 64),
		BaseUnit = 5800,
		Weights = PROFILE_STEADY_GRIND.Weights,
		Mults = PROFILE_STEADY_GRIND.Mults,
		Names = {
			"R8 Револьвер | Багровый веб",
			"SG 553 | Полосатый узор",
			"Desert Eagle | Коринфский",
			"SCAR-20 | Гром",
			"PP-Bizon | Осиное гнездо",
			"P90 | Азимов",
			"AK-47 | Поинт-дизаррей",
			"M4A4 | Королевский паладин",
			"R8 Револьвер | Выцветание",
			"Керамбит | Выцветание",
		},
	},
	{
		Id = "Abyss",
		Name = "Кейс «Каратель»",
		Price = 8400,
		Currency = "Money",
		AccentColor = Color3.fromRGB(41, 121, 255),
		BaseUnit = 8400,
		Weights = PROFILE_BALANCED.Weights,
		Mults = PROFILE_BALANCED.Mults,
		Names = {
			"Glock-18 | Гриль",
			"USP-S | Защитный сет",
			"P90 | Элитное снаряжение",
			"UMP-45 | Бунт",
			"FAMAS | Нейронная сеть",
			"M4A4 | Злобный даймё",
			"SG 553 | Киберсила",
			"AK-47 | Аквамариновая месть",
			"AWP | Гипербест",
			"Нож с лезвием-крюком | Выцветание",
		},
	},
	{
		Id = "Immortal",
		Name = "Кейс «Следопыт»",
		Price = 12000,
		Currency = "Money",
		AccentColor = Color3.fromRGB(255, 23, 68),
		BaseUnit = 12000,
		Weights = PROFILE_HIGH_ROLLER.Weights,
		Mults = PROFILE_HIGH_ROLLER.Mults,
		Names = {
			"TEC-9 | Исаак",
			"CZ75-Auto | Искажение",
			"P90 | Модульный",
			"Galil AR | Ками",
			"M4A1-S | Атомный сплав",
			"XM1014 | Небесный защитник",
			"USP-S | Кайман",
			"AK-47 | Вулкан",
			"M4A4 | Азимов",
			"Охотничий нож | Выцветание",
		},
	},

	-- 5. СРЕДНИЕ И ДОРОГИЕ КЕЙСЫ (18 000$ — 3 500 000$)
	{
		Id = "Neon",
		Name = "Кейс «Перчаточный»",
		Price = 18000,
		Currency = "Money",
		AccentColor = Color3.fromRGB(0, 229, 200),
		BaseUnit = 18000,
		Weights = PROFILE_STEADY_GRIND.Weights,
		Mults = PROFILE_STEADY_GRIND.Mults,
		Names = {
			"P90 | Теневая игра",
			"MP7 | Cirrus",
			"CZ75-Auto | Поляна",
			"Galil AR | Чёрный песок",
			"M4A1-S | Флешбэк",
			"P2000 | Море в огне",
			"USP-S | Сайрекс",
			"SSG 08 | Драконий огонь",
			"M4A4 | Базз Кулер",
			"Спортивные перчатки | Суперанпроводник",
		},
	},
	{
		Id = "Inferno",
		Name = "Кейс «Морозный натиск»",
		Price = 26000,
		Currency = "Money",
		AccentColor = Color3.fromRGB(255, 75, 30),
		BaseUnit = 26000,
		Weights = PROFILE_HIGH_ROLLER.Weights,
		Mults = PROFILE_HIGH_ROLLER.Mults,
		Names = {
			"FAMAS | Размерность",
			"P250 | Рентген",
			"Five-SeveN | Ками",
			"M249 | Магма",
			"M4A1-S | Страж",
			"Dual Berettas | Кобальтовый кварц",
			"Sawed-Off | Модерн",
			"AWP | Красная линия",
			"M4A4 | Азимов",
			"Керамбит | Багровая паутина",
		},
	},
	{
		Id = "Frost",
		Name = "Кейс «Пламя феникса»",
		Price = 37000,
		Currency = "Money",
		AccentColor = Color3.fromRGB(100, 220, 255),
		BaseUnit = 37000,
		Weights = PROFILE_BALANCED.Weights,
		Mults = PROFILE_BALANCED.Mults,
		Names = {
			"Negev | Островное сокровище",
			"UMP-45 | Кость",
			"MAG-7 | Небесный защитник",
			"MAC-10 | Медный монолит",
			"AK-47 | Красная линия",
			"SG 553 | Пульс",
			"Nova | Антиквариат",
			"AUG | Хамелеон",
			"AWP | Азимов",
			"Нож-бабочка | Выцветание",
		},
	},
	{
		Id = "Venom",
		Name = "Кейс «Прорыв»",
		Price = 52000,
		Currency = "Money",
		AccentColor = Color3.fromRGB(130, 255, 0),
		BaseUnit = 52000,
		Weights = PROFILE_HIGH_ROLLER.Weights,
		Mults = PROFILE_HIGH_ROLLER.Mults,
		Names = {
			"MP7 | Городской риск",
			"Negev | Пустынный удар",
			"P250 | Сверхновая",
			"SSG 08 | Бездна",
			"Desert Eagle | Заговор",
			"Nova | Койот",
			"PP-Bizon | Антиквариат",
			"M4A1-S | Сайрекс",
			"AK-47 | Огненный змей",
			"Нож-бабочка | Градиент",
		},
	},
	{
		Id = "Galaxy",
		Name = "Кейс «Авангард»",
		Price = 72000,
		Currency = "Money",
		AccentColor = Color3.fromRGB(120, 80, 255),
		BaseUnit = 72000,
		Weights = PROFILE_BALANCED.Weights,
		Mults = PROFILE_BALANCED.Mults,
		Names = {
			"Glock-18 | Гриль",
			"MAG-7 | Firestarter",
			"MP9 | Мёртвый налёт",
			"XM1014 | Квазар",
			"Five-SeveN | Городская опасность",
			"M4A1-S | Василиск",
			"P250 | Картель",
			"AK-47 | Пустынный повстанец",
			"AWP | Ман-о'-вар",
			"Штык-нож M9 | Выцветание",
		},
	},
	{
		Id = "Samurai",
		Name = "Кейс «Огненный рубеж»",
		Price = 98000,
		Currency = "Money",
		AccentColor = Color3.fromRGB(210, 45, 55),
		BaseUnit = 98000,
		Weights = PROFILE_STEADY_GRIND.Weights,
		Mults = PROFILE_STEADY_GRIND.Mults,
		Names = {
			"Dual Berettas | Дуэлянты",
			"PP-Bizon | Фантом",
			"MAC-10 | Лейтенант",
			"Tec-9 | Джеймсон",
			"Five-SeveN | Ретробутив",
			"Desert Eagle | Кумчо Дракона",
			"MP7 | Император",
			"AK-47 | Топливный инжектор",
			"AWP | Кровавый спорт",
			"Нож Боуи | Градиент",
		},
	},
	{
		Id = "Blood",
		Name = "Кейс «Раскол»",
		Price = 132000,
		Currency = "Money",
		AccentColor = Color3.fromRGB(180, 0, 35),
		BaseUnit = 132000,
		Weights = PROFILE_HIGH_ROLLER.Weights,
		Mults = PROFILE_HIGH_ROLLER.Mults,
		Names = {
			"MP7 | Неоновый принц",
			"PP-Bizon | Осёл",
			"Nova | Полярный узор",
			"P250 | Азимов",
			"MAC-10 | Сталкер",
			"SG 553 | Киберсила",
			"Dual Berettas | Код красный",
			"AWP | Заражение",
			"AK-47 | Дикий лотос",
			"Нож-бабочка | Градиент",
		},
	},
	{
		Id = "Ancient",
		Name = "Кейс «Клык»",
		Price = 175000,
		Currency = "Money",
		AccentColor = Color3.fromRGB(190, 150, 90),
		BaseUnit = 175000,
		Weights = PROFILE_BALANCED.Weights,
		Mults = PROFILE_BALANCED.Mults,
		Names = {
			"Galil AR | Восстание",
			"P90 | Космокот",
			"Glock-18 | Высший порядок",
			"M4A4 | Зубная фея",
			"USP-S | Предатель",
			"Five-SeveN | Высший порядок",
			"SSG 08 | Хищник",
			"M4A1-S | Печатная плата",
			"AK-47 | Неоновая революция",
			"Перчатки «Клык» | Нефрит",
		},
	},
	{
		Id = "Ocean",
		Name = "Кейс «Глубокий прилив»",
		Price = 230000,
		Currency = "Money",
		AccentColor = Color3.fromRGB(0, 170, 220),
		BaseUnit = 230000,
		Weights = PROFILE_STEADY_GRIND.Weights,
		Mults = PROFILE_STEADY_GRIND.Mults,
		Names = {
			"MP9 | Старый друг",
			"Glock-18 | Зеркальный лабиринт",
			"MAG-7 | Престиж",
			"XM1014 | Смокинг",
			"AK-47 | Ночной пламень",
			"SSG 08 | Безжалостный",
			"M4A4 | The Coalition",
			"Desert Eagle | Океанский привод",
			"AK-47 | Топ-секрет",
			"Нож-бабочка | Гамма-волны",
		},
	},
	{
		Id = "Stealth",
		Name = "Кейс «Юбилейный»",
		Price = 300000,
		Currency = "Money",
		AccentColor = Color3.fromRGB(70, 75, 100),
		BaseUnit = 300000,
		Weights = PROFILE_HIGH_ROLLER.Weights,
		Mults = PROFILE_HIGH_ROLLER.Mults,
		Names = {
			"P250 | Инферно",
			"Dual Berettas | Элитный",
			"MAC-10 | Классика",
			"Glock-18 | Жертва",
			"MP5-SD | Агент",
			"FAMAS | Коммандос",
			"AUG | Коммандос",
			"AWP | Дикий огонь",
			"FAMAS | Коммандос (Тайное)",
			"Классический нож | Выцветание",
		},
	},
	{
		Id = "Dragon",
		Name = "Кейс «Турнирный»",
		Price = 390000,
		Currency = "Money",
		AccentColor = Color3.fromRGB(255, 80, 40),
		BaseUnit = 390000,
		Weights = PROFILE_BALANCED.Weights,
		Mults = PROFILE_BALANCED.Mults,
		Names = {
			"M4A4 | Звёздный крейсер",
			"MAG-7 | Мементо",
			"FAMAS | Doomkitty",
			"Sawed-Off | Оранжевый DDPAT",
			"AK-47 | Красная линия",
			"P90 | Слепой спот",
			"Desert Eagle | Гипнотический",
			"AWP | Удар молнии",
			"AK-47 | Огненный змей",
			"Штык-нож M9 | Градиент",
		},
	},
	{
		Id = "Diamond",
		Name = "Кейс «Зимний трофей»",
		Price = 500000,
		Currency = "Money",
		AccentColor = Color3.fromRGB(100, 240, 255),
		BaseUnit = 500000,
		Weights = PROFILE_STEADY_GRIND.Weights,
		Mults = PROFILE_STEADY_GRIND.Mults,
		Names = {
			"Nova | Восходящий поток",
			"Galil AR | Синий титан",
			"Five-SeveN | Ками",
			"MP9 | Ультрафиолет",
			"M4A1-S | Тёмная вода",
			"FAMAS | Пульс",
			"AWP | Красная линия",
			"M4A4 | Азимов",
			"AK-47 | Вулкан",
			"Штык-нож M9 | Багровая паутина",
		},
	},
	{
		Id = "Glitch",
		Name = "Кейс «Летний трофей»",
		Price = 640000,
		Currency = "Money",
		AccentColor = Color3.fromRGB(190, 60, 255),
		BaseUnit = 640000,
		Weights = PROFILE_HIGH_ROLLER.Weights,
		Mults = PROFILE_HIGH_ROLLER.Mults,
		Names = {
			"PP-Bizon | Осиное гнездо",
			"USP-S | Кайман",
			"MP7 | Океанская пена",
			"CZ75-Auto | Тропический шторм",
			"Desert Eagle | Койот",
			"M4A4 | Звёздный крейсер",
			"AK-47 | Ягуар",
			"P90 | Азимов",
			"AK-47 | Вулкан",
			"Керамбит | Градиент",
		},
	},
	{
		Id = "Titan",
		Name = "Кейс «Арсенал III»",
		Price = 810000,
		Currency = "Money",
		AccentColor = Color3.fromRGB(130, 145, 165),
		BaseUnit = 810000,
		Weights = PROFILE_BALANCED.Weights,
		Mults = PROFILE_BALANCED.Mults,
		Names = {
			"CZ75-Auto | Багровый веб",
			"P250 | Рентген",
			"Dual Berettas | Пантера",
			"USP-S | Защитный сет",
			"CZ75-Auto | Ядовитый укус",
			"Desert Eagle | Наследник",
			"AWP | Графит",
			"M4A1-S | Сайрекс",
			"AK-47 | Поверхностная закалка",
			"Керамбит | Поверхностная закалка",
		},
	},
	{
		Id = "Pharaoh",
		Name = "Кейс «Арсенал II»",
		Price = 1020000,
		Currency = "Money",
		AccentColor = Color3.fromRGB(255, 205, 80),
		BaseUnit = 1020000,
		Weights = PROFILE_STEADY_GRIND.Weights,
		Mults = PROFILE_STEADY_GRIND.Mults,
		Names = {
			"SCAR-20 | Кровавый спорт",
			"XM1014 | Синий сталь",
			"MP9 | Гипнотический",
			"Glock-18 | Синий трещины",
			"Nova | Графит",
			"M4A1-S | Кровавый тигр",
			"AWP | Удар молнии",
			"SSG 08 | Кровавая вода",
			"AK-47 | Красная линия",
			"Штык-нож M9 | Градиент",
		},
	},
	{
		Id = "Eclipse",
		Name = "Кейс «Тёмный союз»",
		Price = 1280000,
		Currency = "Money",
		AccentColor = Color3.fromRGB(90, 65, 160),
		BaseUnit = 1280000,
		Weights = PROFILE_HIGH_ROLLER.Weights,
		Mults = PROFILE_HIGH_ROLLER.Mults,
		Names = {
			"MAG-7 | Hard Water",
			"FAMAS | Macabre",
			"USP-S | Blueprint",
			"Dual Berettas | Cobra Strike",
			"P90 | Death Grip",
			"AK-47 | Орбитальный путь",
			"M4A4 | Hellfire",
			"AWP | Они",
			"Five-SeveN | Гиперзверь",
			"Перчатки «Гидра» | Изумруд",
		},
	},
	{
		Id = "Infernal",
		Name = "Кейс «Жар»",
		Price = 1600000,
		Currency = "Money",
		AccentColor = Color3.fromRGB(255, 35, 20),
		BaseUnit = 1600000,
		Weights = PROFILE_HIGH_ROLLER.Weights,
		Mults = PROFILE_HIGH_ROLLER.Mults,
		Names = {
			"Glock-18 | Неоновый узор",
			"MP9 | Горячий поток",
			"P250 | Тёмный курс",
			"FAMAS | Пламенный шторм",
			"AK-47 | Лавовый вихрь",
			"M4A4 | Пылающий ястреб",
			"AWP | Испепелитель",
			"USP-S | Магма",
			"AK-47 | Вулкан",
			"Нож-бабочка | Градиент",
		},
	},
	{
		Id = "Divine",
		Name = "Кейс «Выставка»",
		Price = 2000000,
		Currency = "Money",
		AccentColor = Color3.fromRGB(255, 240, 170),
		BaseUnit = 2000000,
		Weights = PROFILE_BALANCED.Weights,
		Mults = PROFILE_BALANCED.Mults,
		Names = {
			"P250 | Галерея",
			"MP7 | Акварель",
			"Glock-18 | Эскиз",
			"MAC-10 | Полотно",
			"AK-47 | Картина",
			"M4A1-S | Шедевр",
			"AWP | Вернисаж",
			"Desert Eagle | Галерея",
			"AK-47 | Золотой холст",
			"Керамбит | Градиент",
		},
	},
	{
		Id = "Universe",
		Name = "Кейс «Храбрый клинок»",
		Price = 2600000,
		Currency = "Money",
		AccentColor = Color3.fromRGB(90, 100, 255),
		BaseUnit = 2600000,
		Weights = PROFILE_HIGH_ROLLER.Weights,
		Mults = PROFILE_HIGH_ROLLER.Mults,
		Names = {
			"SG 553 | Ультрафиолет",
			"UMP-45 | Кость",
			"Dual Berettas | Гемоглобин",
			"Nova | Графит",
			"M4A4 | Зиккурат",
			"Desert Eagle | Гипнотический",
			"AK-47 | Огненный змей",
			"AWP | Графит",
			"AK-47 | Огненный змей (Тайное)",
			"Керамбит | Градиент",
		},
	},
	{
		Id = "Ultimate",
		Name = "Кейс «Классика»",
		Price = 3500000,
		Currency = "Money",
		AccentColor = Color3.fromRGB(255, 215, 0),
		BaseUnit = 3500000,
		Weights = PROFILE_HIGH_ROLLER.Weights,
		Mults = PROFILE_HIGH_ROLLER.Mults,
		Names = {
			"MP7 | Черепа",
			"AUG | Крылья",
			"SG 553 | Ультрафиолет",
			"Glock-18 | Татуировка дракона",
			"M4A1-S | Тёмная вода",
			"Desert Eagle | Гипнотический",
			"AK-47 | Поверхностная закалка",
			"AWP | Удар молнии",
			"AK-47 | Поверхностная закалка (Тайное)",
			"Керамбит | Градиент",
		},
	},
}

CasesData.Cases = {}
for i, spec in ipairs(RAW_SPECS) do
	table.insert(CasesData.Cases, makeCase(i, spec))
end

function CasesData.GetCaseById(caseId)
	for _, caseEntry in ipairs(CasesData.Cases) do
		if caseEntry.Id == caseId then
			return caseEntry
		end
	end
	return nil
end

function CasesData.GetItemByCoords(caseIndex, slotIndex)
	local caseEntry = CasesData.Cases[caseIndex]
	if not caseEntry then
		return nil
	end
	return caseEntry.Items[slotIndex]
end

function CasesData.GetPublicList()
	local list = {}
	for _, caseEntry in ipairs(CasesData.Cases) do
		table.insert(list, {
			Index = caseEntry.Index,
			Id = caseEntry.Id,
			Name = caseEntry.Name,
			Price = caseEntry.Price,
			Currency = caseEntry.Currency or "Money",
			Cooldown = caseEntry.Cooldown or 0,
			AccentColor = caseEntry.AccentColor,
		})
	end
	return list
end

return CasesData