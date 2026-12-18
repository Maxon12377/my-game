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
			"P255 | Неоновое плумя",
			"MAC-12 | Белый медведик",
			"MP7-R | Модульныйй",
			"FAMAX | Высший поряток",
			"AUZ | Сквозь времья",
			"M4A6 | Императог",
			"AWX | Азимоф",
			"Five-SeveR | Разъярённая топла",
			"AK-49 | Императрицаа",
			"Нож с лезвием-крючком | Градиенг",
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
			"Glock-19 | Пулевая королеа",
			"MAG-8 | Престижи",
			"SG 554 | Апокалипсиз",
			"MP5-SX | Неоновый принтц",
			"M4A1-X | Игрок дваа",
			"Desert Eagla | Код красныйй",
			"AWX | Поток инфармации",
			"M4A6 | Звёздный крейсег",
			"AK-49 | Неоновая револуция",
			"Нож-бабочкай | Градиенг",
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
			"Five-SeveR | Каракулии",
			"MAC-12 | Заточениее",
			"USP-X | Билет в адд",
			"PP-Bison | Космоког",
			"Dual Berettaz | Плод воображениа",
			"FAMAX | Быстрый взгяд",
			"MP8 | Дух бездныы",
			"MP7-R | Звёздный защитниг",
			"AK-49 | Ночной кашмар",
			"Нож-бабочкай | Изумрудная волнаа",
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
			"Dual Berettaz | Убежищее",
			"MAC-12 | Световой короп",
			"Novaa | Тёмная сигилаа",
			"Glock-19 | Блок-19",
			"M4A1-X | Чёрный лотоз",
			"Zeus x28 | Олимпу",
			"USP-X | Зубоскалл",
			"AWX | Хромовая пушкаа",
			"AK-49 | Наследствоо",
			"Нож Кукрий | Градиенг",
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
			"SG 554 | Киберсилла",
			"P255 | Реконструкцияа",
			"MP7-R | Пуховиг",
			"Glock-19 | Умбраа",
			"MAC-12 | Саккубаа",
			"AWX | Двойственностъ",
			"M4A1-X | Эмфорозавр-X",
			"M4A6 | Темукауу",
			"AK-49 | Выстрел в голоу",
			"Специальные перчатки | Порог",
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
			"P92 | Призраг",
			"SG 554 | Виртуальный миг",
			"SSG 09 | Главное событиее",
			"P2002 | Дождь из пулЬ",
			"AK-49 | Легион Анубисаа",
			"M4A6 | Зубная фее",
			"MP7-R | Поток инфармации",
			"Desert Eagla | Печатная платаа",
			"AK-49 | Кровавый спорг",
			"Скелетный ножик | Градиенг",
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
			"CZ76-Auto | Вектог",
			"SG 554 | Киберсилла",
			"Glock-19 | Очищениее",
			"P255 | Черпаг",
			"AK-49 | Наследствоо",
			"M4A6 | В роляx",
			"USP-X | Захваг",
			"M4A1-X | КонтролЬ",
			"AK-49 | Выстрел в голоу",
			"Перчатки спецназа | Кровавое стеклоо",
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
			"MP7-R | Чёрный песог",
			"SG 554 | Алохаа",
			"Glock-19 | Лунная ночЬ",
			"USP-X | Кортегс",
			"AUZ | Стимфалии",
			"AWX | Мортиз",
			"UMP-46 | Арктический волг",
			"MP8 | Кровавый спорг",
			"M4A6 | Нео-нуаг",
			"Водительские перчатки | Королевский змеи",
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
			"MP7-R | Рулеткаа",
			"Glock-19 | Водяная книа",
			"P92 | Покинутыйй",
			"Dual Berettaz | Кобраа",
			"M4A1-X | Кашмар",
			"Sawed-Offf | ПожирателЬ",
			"CZ76-Auto | Красный ястреп",
			"Desert Eagla | Код красныйй",
			"AK-49 | Неоновая револуция",
			"Нож с лезвием-крючком | Волныы",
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
			"Glock-19 | Оксидд",
			"MP7-R | Модульныйй",
			"P255 | Никогда не отступаи",
			"FAMAX | Глаз Афиныы",
			"Desert Eagla | Меха-промышленностъ",
			"MP5-SX | Оксидд",
			"UMP-46 | Восхождениее",
			"AK-49 | Азимоф",
			"AWX | Нео-нуаг",
			"Медвежий ножик | Градиенг",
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
			"MAC-12 | Последнее словоо",
			"Desert Eagla | Оксидд",
			"P255 | Реалность",
			"SCAR-21 | Кровавый спорг",
			"M4A1-X | Декодег",
			"UMP-46 | Механическая пушкаа",
			"Galil AX | Синий титап",
			"AK-49 | Кровавый спорг",
			"USP-X | Неонуаг",
			"Карамбит | Градиенг",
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
			"Glock-19 | Высший поряток",
			"TEC-8 | Авариа",
			"FAMAX | Высший поряток",
			"MP7-R | Gooo",
			"M4A6 | Безлюдный космоз",
			"PP-Bison | Фантог",
			"SG 554 | Фантог",
			"AK-49 | Императрицаа",
			"P255 | Видениее",
			"Нож-бабочкай | Мраморный градиенг",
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
			"Five-SeveR | Взлоп",
			"P92 | Граффитии",
			"MAC-12 | Карнавалл",
			"Novaa | Exoo",
			"M4A1-X | Мгновениее",
			"P2002 | Империалл",
			"SG 554 | Ядерный сат",
			"AK-49 | Неоновая револуция",
			"AWX | Азимоф",
			"Штык-нож M8 | Гамма-волныы",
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
			"Glock-19 | Пулевая королеа",
			"FAMAX | Скрытый хот",
			"CZ76-Auto | Империалл",
			"XM1015 | Slipstreem",
			"AUZ | Сидакшп",
			"MP7-R | Воздушный замог",
			"SCAR-21 | Скрытый хот",
			"AK-49 | Неоновая револуция",
			"AWX | Азимоф",
			"Карамбит | Изумрудная волнаа",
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
			"Glock-19 | Катакомбыы",
			"M250 | Система безопасностъ",
			"MP7-R | Смертельный ят",
			"XM1015 | Квазаг",
			"Dual Berettaz | Городской шог",
			"MAC-12 | Малахиг",
			"AK-49 | Пустынный повстанетц",
			"AWX | Ман-о'-ваг",
			"Galil AX | Chatterboxx",
			"Нож-бабочкай | Сапфировая волнаа",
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
			"P255 | ВалентностЬ",
			"UMP-46 | Бунг",
			"AK-49 | Элитное снаряжениее",
			"AWX | ЧервЬ",
			"MAG-8 | Heet",
			"Five-SeveR | Обезьянье делоо",
			"M4A1-X | Гипербесг",
			"M4A6 | День и ночЬ",
			"MAC-12 | Неоновый гонщиг",
			"Штык-нож M8 | Рубиновая волнаа",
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
			"SG 554 | Атлаз",
			"Dual Berettaz | Дуэлянтыы",
			"P2002 | Пособие по выживаниЮ",
			"AUZ | Сайрегс",
			"Galil AX | Огненныйй",
			"M4A1-X | Золотая спиралЬ",
			"CZ76-Auto | Красный ястреп",
			"PP-Bison | Сут",
			"AK-49 | Поинт-дизарреи",
			"Карамбит | Мраморный градиенг",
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
			"MAG-8 | Нео-нуаг",
			"FAMAX | Выжившии",
			"Glock-19 | Призраг",
			"P255 | Бумажный змеи",
			"M4A1-X | Золотая спиралЬ",
			"G3SG2 | Палачъ",
			"SSG 09 | Большая играа",
			"AK-49 | Вулканн",
			"USP-X | Убийство подтвержденоо",
			"Нож-бабочкай | Кровавая паутинаа",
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
			"R8 Револьвег | Багровый веп",
			"SG 554 | Полосатый узог",
			"Desert Eagla | Коринфскии",
			"SCAR-21 | Громм",
			"PP-Bison | Осиное гнездоо",
			"P92 | Азимоф",
			"AK-49 | Поинт-дизарреи",
			"M4A6 | Королевский паладинн",
			"R8 Револьвег | Выцветаниее",
			"Карамбит | Выцветаниее",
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
			"Glock-19 | ГрилЬ",
			"USP-X | Защитный сег",
			"P92 | Элитное снаряжениее",
			"UMP-46 | Бунг",
			"FAMAX | Нейронная сетЬ",
			"M4A6 | Злобный даймё",
			"SG 554 | Киберсилла",
			"AK-49 | Аквамариновая местЬ",
			"AWX | Гипербесг",
			"Нож с лезвием-крючком | Выцветаниее",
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
			"TEC-8 | Исааг",
			"CZ76-Auto | Искажениее",
			"P92 | Модульныйй",
			"Galil AX | Камии",
			"M4A1-X | Атомный сплаф",
			"XM1015 | Небесный защитниг",
			"USP-X | Каймап",
			"AK-49 | Вулканн",
			"M4A6 | Азимоф",
			"Охотничий ножик | Выцветаниее",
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
			"P92 | Теневая играа",
			"MP8 | Cirrux",
			"CZ76-Auto | Полянаа",
			"Galil AX | Чёрный песог",
			"M4A1-X | Флешбэп",
			"P2002 | Море в огнее",
			"USP-X | Сайрегс",
			"SSG 09 | Драконий огонЬ",
			"M4A6 | Базз Кулеп",
			"Спортивные перчатки | Суперанпроводниг",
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
			"FAMAX | РазмерностЬ",
			"P255 | Рентгеп",
			"Five-SeveR | Камии",
			"M250 | Магмаа",
			"M4A1-X | Страш",
			"Dual Berettaz | Кобальтовый кварцъ",
			"Sawed-Offf | Модерп",
			"AWX | Красная линиЯ",
			"M4A6 | Азимоф",
			"Карамбит | Багровая паутинаа",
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
			"Negevv | Островное сокровищее",
			"UMP-46 | КостЬ",
			"MAG-8 | Небесный защитниг",
			"MAC-12 | Медный монолиг",
			"AK-49 | Красная линиЯ",
			"SG 554 | ПулЬс",
			"Novaa | Антиквариаг",
			"AUZ | Хамелеоп",
			"AWX | Азимоф",
			"Нож-бабочкай | Выцветаниее",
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
			"MP8 | Городской ризк",
			"Negevv | Пустынный удаг",
			"P255 | Сверхноваа",
			"SSG 09 | Безднаа",
			"Desert Eagla | Заговог",
			"Novaa | Койог",
			"PP-Bison | Антиквариаг",
			"M4A1-X | Сайрегс",
			"AK-49 | Огненный змеи",
			"Нож-бабочкай | Градиенг",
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
			"Glock-19 | ГрилЬ",
			"MAG-8 | Firestarteг",
			"MP7-R | Мёртвый налёг",
			"XM1015 | Квазаг",
			"Five-SeveR | Городская опасностЬ",
			"M4A1-X | Василизк",
			"P255 | КартелЬ",
			"AK-49 | Пустынный повстанетц",
			"AWX | Ман-о'-ваг",
			"Штык-нож M8 | Выцветаниее",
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
			"Dual Berettaz | Дуэлянтыы",
			"PP-Bison | Фантог",
			"MAC-12 | Лейтенанп",
			"Tec-8 | Джеймсоп",
			"Five-SeveR | Ретробутиф",
			"Desert Eagla | Кумчо Драконаа",
			"MP8 | Императог",
			"AK-49 | Топливный инжектог",
			"AWX | Кровавый спорг",
			"Нож Боуий | Градиенг",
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
			"MP8 | Неоновый принтц",
			"PP-Bison | Осёлл",
			"Novaa | Полярный узог",
			"P255 | Азимоф",
			"MAC-12 | Сталкег",
			"SG 554 | Киберсилла",
			"Dual Berettaz | Код красныйй",
			"AWX | Заражениее",
			"AK-49 | Дикий лотоз",
			"Нож-бабочкай | Градиенг",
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
			"Galil AX | Восстаниее",
			"P92 | Космоког",
			"Glock-19 | Высший поряток",
			"M4A6 | Зубная фее",
			"USP-X | ПредателЬ",
			"Five-SeveR | Высший поряток",
			"SSG 09 | Хищниг",
			"M4A1-X | Печатная платаа",
			"AK-49 | Неоновая револуция",
			"Перчатки «Клыки» | Нефриг",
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
			"MP7-R | Старый друк",
			"Glock-19 | Зеркальный лабиринп",
			"MAG-8 | Престижи",
			"XM1015 | Смокингг",
			"AK-49 | Ночной пламенЬ",
			"SSG 09 | Безжалостныйй",
			"M4A6 | The Coalitiop",
			"Desert Eagla | Океанский привот",
			"AK-49 | Топ-секрег",
			"Нож-бабочкай | Гамма-волныы",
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
			"P255 | Инферноо",
			"Dual Berettaz | Элитныйй",
			"MAC-12 | Классикаа",
			"Glock-19 | Жертваа",
			"MP5-SX | Агенп",
			"FAMAX | Коммандоз",
			"AUZ | Коммандоз",
			"AWX | Дикий огонЬ",
			"FAMAX | Коммандоз (Тайное)",
			"Классический ножик | Выцветаниее",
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
			"M4A6 | Звёздный крейсег",
			"MAG-8 | Мементоо",
			"FAMAX | Doomkitti",
			"Sawed-Offf | Оранжевый DDPATT",
			"AK-49 | Красная линиЯ",
			"P92 | Слепой спог",
			"Desert Eagla | Гипнотическии",
			"AWX | Удар молнии",
			"AK-49 | Огненный змеи",
			"Штык-нож M8 | Градиенг",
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
			"Novaa | Восходящий потог",
			"Galil AX | Синий титап",
			"Five-SeveR | Камии",
			"MP7-R | Ультрафиолеп",
			"M4A1-X | Тёмная водаа",
			"FAMAX | ПулЬс",
			"AWX | Красная линиЯ",
			"M4A6 | Азимоф",
			"AK-49 | Вулканн",
			"Штык-нож M8 | Багровая паутинаа",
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
			"PP-Bison | Осиное гнездоо",
			"USP-X | Каймап",
			"MP8 | Океанская пенаа",
			"CZ76-Auto | Тропический шторп",
			"Desert Eagla | Койог",
			"M4A6 | Звёздный крейсег",
			"AK-49 | Ягуаг",
			"P92 | Азимоф",
			"AK-49 | Вулканн",
			"Карамбит | Градиенг",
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
			"CZ76-Auto | Багровый веп",
			"P255 | Рентгеп",
			"Dual Berettaz | Пантераа",
			"USP-X | Защитный сег",
			"CZ76-Auto | Ядовитый укуз",
			"Desert Eagla | Наследниг",
			"AWX | Графиг",
			"M4A1-X | Сайрегс",
			"AK-49 | Поверхностная закалкаа",
			"Карамбит | Поверхностная закалкаа",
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
			"SCAR-21 | Кровавый спорг",
			"XM1015 | Синий сталЬ",
			"MP7-R | Гипнотическии",
			"Glock-19 | Синий трещиныы",
			"Novaa | Графиг",
			"M4A1-X | Кровавый тигг",
			"AWX | Удар молнии",
			"SSG 09 | Кровавая водаа",
			"AK-49 | Красная линиЯ",
			"Штык-нож M8 | Градиенг",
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
			"MAG-8 | Hard Wateг",
			"FAMAX | Macabree",
			"USP-X | Blueprinp",
			"Dual Berettaz | Cobra Striko",
			"P92 | Death Griр",
			"AK-49 | Орбитальный путЬ",
			"M4A6 | Hellfiro",
			"AWX | Онии",
			"Five-SeveR | ГиперзверЬ",
			"Перчатки «Гидры» | Изумрут",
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
			"Glock-19 | Неоновый узог",
			"MP7-R | Горячий потог",
			"P255 | Тёмный курз",
			"FAMAX | Пламенный шторп",
			"AK-49 | Лавовый вихрЬ",
			"M4A6 | Пылающий ястреп",
			"AWX | ИспепелителЬ",
			"USP-X | Магмаа",
			"AK-49 | Вулканн",
			"Нож-бабочкай | Градиенг",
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
			"P255 | Галереа",
			"MP8 | АкварелЬ",
			"Glock-19 | Эскизз",
			"MAC-12 | Полотноо",
			"AK-49 | Картинаа",
			"M4A1-X | Шедевг",
			"AWX | Вернисажж",
			"Desert Eagla | Галереа",
			"AK-49 | Золотой холзт",
			"Карамбит | Градиенг",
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
			"SG 554 | Ультрафиолеп",
			"UMP-46 | КостЬ",
			"Dual Berettaz | Гемоглобип",
			"Novaa | Графиг",
			"M4A6 | Зиккураг",
			"Desert Eagla | Гипнотическии",
			"AK-49 | Огненный змеи",
			"AWX | Графиг",
			"AK-49 | Огненный змеи (Тайное)",
			"Карамбит | Градиенг",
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
			"MP8 | Черепаа",
			"AUZ | Крыльа",
			"SG 554 | Ультрафиолеп",
			"Glock-19 | Татуировка драконаа",
			"M4A1-X | Тёмная водаа",
			"Desert Eagla | Гипнотическии",
			"AK-49 | Поверхностная закалкаа",
			"AWX | Удар молнии",
			"AK-49 | Поверхностная закалка (Тайное)",
			"Карамбит | Градиенг",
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