--[[
	UltraSkinsConfig.luau
	Тип: ModuleScript
	Где лежит: ReplicatedStorage > UltraSkinsConfig

	Единый конфиг ультра-редкого пула (4 сетки / 33 скина) с двухэтапным роллом:
	  • Этап 1 (основная лента): загадочная карточка «?» (шанс 0.08%–0.35%
	    только начиная с коллекции «Спектр» и выше; дешёвые кейсы до «Спектра»
	    и бесплатные кейсы полностью исключены).
	  • Этап 2 (вторая лента на сервере): конкретный скин из назначенной кейсу
	    сетки + состояние износа (BS..FN) + мутация (или без мутации).

	ВАЖНО ПО СПРАЙТАМ:
	Загрузи 4 готовых прозрачных листа 1024x1024 из папки ultra_sheets/ в Roblox
	(Asset Manager / Creator Dashboard) и вставь полученные ID в таблицу SHEETS ниже.
	Пока ID пустые — игра автоматически показывает стилизованные иконки-заглушки
	без ошибок и пустых квадратов.
]]

local UltraSkinsConfig = {}

UltraSkinsConfig.Version = "ultra-1.0"
UltraSkinsConfig.RARITY_NAME = "Ультра-редкий"
UltraSkinsConfig.RARITY_COLOR = Color3.fromRGB(255, 94, 247)
UltraSkinsConfig.RARITY_HEX = "#FF5EF7"
UltraSkinsConfig.RARITY_GOLD = Color3.fromRGB(255, 214, 92)
UltraSkinsConfig.SILHOUETTE_COLOR = Color3.fromRGB(18, 16, 26)

-- Режим нарезки спрайт-листов для текущих Roblox ID в SHEETS ниже:
--   "source_1024x576" = оригинальные 4 листа 1344x756 (Roblox масштабирует их до 1024x576),
--                       листы 1–3 имеют сетку 4x2, лист 4 — сетку 3x3; координаты вырезают
--                       ровно один скин без надписей снизу и без соседних предметов.
--   "clean_1024x1024" = очищенные прозрачные листы 1024x1024 3x3 из папки ultra_sheets/.
UltraSkinsConfig.SHEET_LAYOUT_MODE = "source_1024x576"

UltraSkinsConfig.TEX_SIZE = 1024
UltraSkinsConfig.GRID_COLS = 3
UltraSkinsConfig.CELL_SIZE = 336
UltraSkinsConfig.CELL_GAP = 4
UltraSkinsConfig.CELL_STEP = 340

-- Точные прямоугольники { x, y, w, h } в пикселях Roblox (1024x576) — только сам предмет.
UltraSkinsConfig.SOURCE_RECTS_1024x576 = {
	-- Sheet 1 (AureliaSet, 4x2)
	AURELIA     = {  26,  25, 206, 192 },
	VESPERSA    = { 288,  34, 195, 182 },
	SOLARIUM    = { 543,  26, 192, 193 },
	MORPHINA    = { 781,  21, 229, 200 },
	CALAMITA    = {  14, 307, 228, 201 },
	LUMENARA    = { 269, 321, 232, 172 },
	NOCTURNA    = { 547, 322, 188, 176 },
	VALKYRIA    = { 799, 310, 190, 190 },
	-- Sheet 2 (SeraphinaSet, 4x2)
	SERAPHINA   = {  37,  42, 193, 165 },
	KRONOSIS    = { 277,  43, 215, 167 },
	MIRABELLA   = { 534,  45, 214, 165 },
	AZURELIA    = { 796,  61, 199, 142 },
	IGNISIA     = {  21, 320, 222, 177 },
	ECLIPSA     = { 268, 323, 234, 170 },
	ORIONA      = { 522, 319, 238, 177 },
	TEMPERIA    = { 791, 326, 211, 165 },
	-- Sheet 3 (AmbroziaSet, 4x2)
	AMBROZIA    = {  34,  65, 193, 147 },
	VERONICA    = { 278,  74, 213, 130 },
	CELESTIA    = { 539,  58, 201, 156 },
	DRACONIA    = { 803,  58, 187, 158 },
	HARMONIA    = {  17, 351, 225, 127 },
	JUBILEA     = { 281, 326, 207, 159 },
	LUMINOSA    = { 521, 352, 239, 114 },
	MELODIA     = { 801, 323, 190, 163 },
	-- Sheet 4 (PhantasmaSet, 3x3)
	PHANTASMA   = {  13,  29, 328, 124 },
	ZEPHYRA     = { 387,  31, 258, 127 },
	OBSIDIA     = { 746,  31, 218, 126 },
	AMETHYSTA   = {  44, 220, 262, 118 },
	VALERIA     = { 387, 219, 250, 123 },
	AQUARIA     = { 706, 218, 295, 120 },
	VULCANIA    = {  14, 425, 326,  82 },
	CHRONOSA    = { 395, 407, 228, 110 },
	NEBULA      = { 695, 425, 316,  80 },
}

-- Вставь сюда rbxassetid:// для 4 прозрачных спрайт-листов 1024x1024.
UltraSkinsConfig.MYSTERY_ICON = "rbxassetid://104199196070625"

UltraSkinsConfig.SHEETS = {
	[1] = "rbxassetid://96913303357421", -- UltraSheet1_Aurelia.png (AureliaSet, 8 скинов)
	[2] = "rbxassetid://91261411319962", -- UltraSheet2_Seraphina.png (SeraphinaSet, 8 скинов)
	[3] = "rbxassetid://75454216735960", -- UltraSheet3_Ambrozia.png (AmbroziaSet, 8 скинов)
	[4] = "rbxassetid://72998408348324", -- UltraSheet4_Phantasma.png (PhantasmaSet, 9 скинов)
}

-- Влияние эффективной удачи на шанс попадания в ультра-редкий тир:
--   chance = baseChance * (effectiveLuck ^ LUCK_POWER)
-- Жёсткий верхний потолок для обычных игроков — 1.20% (скин остаётся трофеем).
-- Шкала удачи для ультра-редких (базовые шансы: от 1:100 000 до 1:1 500 000):
--   • Обычные игроки (bypassSoftCap = false): effectiveLuck ^ 1.20 (до ×2.90 при капе 2.35×),
--     потолок 2.00% — трофей остаётся сверхредким, но удача/сервер-удача/бусты реально помогают.
--   • Админ-тест (bypassSoftCap = true): rawLuck ^ 1.60, потолок 35% (при 1000×: 4.2%–35%).
UltraSkinsConfig.LUCK_POWER = 1.20
UltraSkinsConfig.MAX_PLAYER_CHANCE = 0.02
UltraSkinsConfig.ADMIN_LUCK_POWER = 1.60
UltraSkinsConfig.ADMIN_MAX_CHANCE = 0.35

-- Вероятность появления не-выигрышной карточки-тизера «?» в основной ленте
-- (ТОЛЬКО для кейсов от «Спектра» и выше, исключительно визуальный эффект).
UltraSkinsConfig.REEL_TEASER_CHANCE = 0.07

-- Престиж внутри ультра-тир пула (относительно цены кейса; стандартный джекпот = 30x).
-- Взвешенное среднее ≈ 60.6x цены кейса (~2.02x стандартного топа кейса до износа и мутации).
UltraSkinsConfig.TIERS = {
	Apex = {
		Label = "Апекс",
		Weight = 50,
		CaseMult = 48,   -- 1.6x стандартного джекпота (30x)
		Color = { 86, 204, 255 },
	},
	Mythic = {
		Label = "Мифик",
		Weight = 35,
		CaseMult = 66,   -- 2.2x стандартного джекпота (30x)
		Color = { 214, 118, 255 },
	},
	Relic = {
		Label = "Реликт",
		Weight = 15,
		CaseMult = 90,   -- 3.0x стандартного джекпота (30x)
		Color = { 255, 206, 86 },
	},
}

-- 4 сетки (33 уникальных скина с многогласными названиями)
UltraSkinsConfig.SETS = {
	AureliaSet = {
		Id = "AureliaSet",
		Name = "Сет I — «Аурелия»",
		SheetIndex = 1,
		Accent = { 255, 198, 86 },
		Skins = {
			{ Id = "AURELIA",   ShortName = "Aurelia",   Weapon = "Нож-бабочка", Tier = "Relic",  CellIndex = 1, Accent = { 255, 204, 92 } },
			{ Id = "VESPERSA",  ShortName = "Vespersa",  Weapon = "Керамбит",    Tier = "Relic",  CellIndex = 2, Accent = { 196, 102, 255 } },
			{ Id = "SOLARIUM",  ShortName = "Solarium",  Weapon = "Нож",         Tier = "Mythic", CellIndex = 3, Accent = { 255, 104, 62 } },
			{ Id = "MORPHINA",  ShortName = "Morphina",  Weapon = "Автомат",     Tier = "Mythic", CellIndex = 4, Accent = { 74, 240, 148 } },
			{ Id = "CALAMITA",  ShortName = "Calamita",  Weapon = "Снайперка",   Tier = "Mythic", CellIndex = 5, Accent = { 255, 118, 56 } },
			{ Id = "LUMENARA",  ShortName = "Lumenara",  Weapon = "ПП",          Tier = "Apex",   CellIndex = 6, Accent = { 120, 224, 255 } },
			{ Id = "NOCTURNA",  ShortName = "Nocturna",  Weapon = "Пистолет",    Tier = "Apex",   CellIndex = 7, Accent = { 176, 98, 255 } },
			{ Id = "VALKYRIA",  ShortName = "Valkyria",  Weapon = "Кинжал",      Tier = "Relic",  CellIndex = 8, Accent = { 255, 226, 152 } },
		},
	},
	SeraphinaSet = {
		Id = "SeraphinaSet",
		Name = "Сет II — «Серафина»",
		SheetIndex = 2,
		Accent = { 244, 214, 150 },
		Skins = {
			{ Id = "SERAPHINA", ShortName = "Seraphina", Weapon = "Керамбит",    Tier = "Relic",  CellIndex = 1, Accent = { 255, 228, 166 } },
			{ Id = "KRONOSIS",  ShortName = "Kronosis",  Weapon = "Нож",         Tier = "Mythic", CellIndex = 2, Accent = { 232, 168, 88 } },
			{ Id = "MIRABELLA", ShortName = "Mirabella", Weapon = "Нож-бабочка", Tier = "Relic",  CellIndex = 3, Accent = { 255, 128, 240 } },
			{ Id = "AZURELIA",  ShortName = "Azurelia",  Weapon = "Пистолет",    Tier = "Apex",   CellIndex = 4, Accent = { 76, 184, 255 } },
			{ Id = "IGNISIA",   ShortName = "Ignisia",   Weapon = "Дробовик",    Tier = "Apex",   CellIndex = 5, Accent = { 255, 108, 52 } },
			{ Id = "ECLIPSA",   ShortName = "Eclipsa",   Weapon = "Автомат",     Tier = "Mythic", CellIndex = 6, Accent = { 248, 196, 86 } },
			{ Id = "ORIONA",    ShortName = "Oriona",    Weapon = "Снайперка",   Tier = "Mythic", CellIndex = 7, Accent = { 174, 110, 255 } },
			{ Id = "TEMPERIA",  ShortName = "Temperia",  Weapon = "Нож",         Tier = "Mythic", CellIndex = 8, Accent = { 112, 232, 255 } },
		},
	},
	AmbroziaSet = {
		Id = "AmbroziaSet",
		Name = "Сет III — «Амброзия»",
		SheetIndex = 3,
		Accent = { 255, 128, 164 },
		Skins = {
			{ Id = "AMBROZIA",  ShortName = "Ambrozia",  Weapon = "Пистолет",    Tier = "Apex",   CellIndex = 1, Accent = { 255, 206, 88 } },
			{ Id = "VERONICA",  ShortName = "Veronica",  Weapon = "Револьвер",   Tier = "Apex",   CellIndex = 2, Accent = { 245, 76, 92 } },
			{ Id = "CELESTIA",  ShortName = "Celestia",  Weapon = "Нож",         Tier = "Mythic", CellIndex = 3, Accent = { 104, 240, 255 } },
			{ Id = "DRACONIA",  ShortName = "Draconia",  Weapon = "Керамбит",    Tier = "Relic",  CellIndex = 4, Accent = { 255, 96, 48 } },
			{ Id = "HARMONIA",  ShortName = "Harmonia",  Weapon = "ПП",          Tier = "Apex",   CellIndex = 5, Accent = { 236, 108, 255 } },
			{ Id = "JUBILEA",   ShortName = "Jubilea",   Weapon = "Нож",         Tier = "Mythic", CellIndex = 6, Accent = { 168, 104, 255 } },
			{ Id = "LUMINOSA",  ShortName = "Luminosa",  Weapon = "Автомат",     Tier = "Mythic", CellIndex = 7, Accent = { 255, 168, 66 } },
			{ Id = "MELODIA",   ShortName = "Melodia",   Weapon = "Кинжал",      Tier = "Relic",  CellIndex = 8, Accent = { 236, 224, 255 } },
		},
	},
	PhantasmaSet = {
		Id = "PhantasmaSet",
		Name = "Сет IV — «Фантазма»",
		SheetIndex = 4,
		Accent = { 96, 232, 238 },
		Skins = {
			{ Id = "PHANTASMA", ShortName = "Phantasma", Weapon = "Автомат",     Tier = "Mythic", CellIndex = 1, Accent = { 94, 240, 238 } },
			{ Id = "ZEPHYRA",   ShortName = "Zephyra",   Weapon = "Нож-бабочка", Tier = "Relic",  CellIndex = 2, Accent = { 128, 218, 255 } },
			{ Id = "OBSIDIA",   ShortName = "Obsidia",   Weapon = "Керамбит",    Tier = "Relic",  CellIndex = 3, Accent = { 238, 74, 72 } },
			{ Id = "AMETHYSTA", ShortName = "Amethysta", Weapon = "Нож",         Tier = "Mythic", CellIndex = 4, Accent = { 188, 108, 255 } },
			{ Id = "VALERIA",   ShortName = "Valeria",   Weapon = "Нож",         Tier = "Mythic", CellIndex = 5, Accent = { 248, 178, 152 } },
			{ Id = "AQUARIA",   ShortName = "Aquaria",   Weapon = "ПП",          Tier = "Apex",   CellIndex = 6, Accent = { 72, 218, 238 } },
			{ Id = "VULCANIA",  ShortName = "Vulcania",  Weapon = "Дробовик",    Tier = "Apex",   CellIndex = 7, Accent = { 255, 118, 48 } },
			{ Id = "CHRONOSA",  ShortName = "Chronosa",  Weapon = "Револьвер",   Tier = "Apex",   CellIndex = 8, Accent = { 218, 174, 102 } },
			{ Id = "NEBULA",    ShortName = "Nebula",    Weapon = "Снайперка",   Tier = "Mythic", CellIndex = 9, Accent = { 184, 102, 255 } },
		},
	},
}

-- Плоский индекс всех 33 скинов (по Id и по полному имени).
local SKINS_BY_ID = {}
local SKINS_BY_NAME = {}
local SET_SKINS_LIST = {}

for setId, setDef in pairs(UltraSkinsConfig.SETS) do
	local list = {}
	for _, s in ipairs(setDef.Skins) do
		local tierDef = UltraSkinsConfig.TIERS[s.Tier] or UltraSkinsConfig.TIERS.Apex
		local fullName = s.Weapon .. " | " .. s.ShortName
		local enriched = {
			Id = s.Id,
			ShortName = s.ShortName,
			Weapon = s.Weapon,
			Name = fullName,
			IconKey = "ULTRA_" .. s.Id,
			SetId = setId,
			SetName = setDef.Name,
			SheetIndex = setDef.SheetIndex,
			CellIndex = s.CellIndex,
			Tier = s.Tier,
			TierLabel = tierDef.Label,
			Weight = tierDef.Weight,
			CaseMult = tierDef.CaseMult,
			Accent = { s.Accent[1], s.Accent[2], s.Accent[3] },
		}
		SKINS_BY_ID[s.Id] = enriched
		SKINS_BY_NAME[fullName] = enriched
		SKINS_BY_NAME[s.ShortName] = enriched
		table.insert(list, enriched)
	end
	SET_SKINS_LIST[setId] = list
end

-- Кейсы, в которых ультра-редкий пул СТРОГО ЗАПРЕЩЁН (бесплатные и дешёвые до «Спектра»).
UltraSkinsConfig.EXCLUDED_CASES = {
	FreeRescue = true,
	FreeHourly = true,
	FreeDaily = true,
	Micro = true,
	Pocket = true,
	Budget = true,
	Starter = true,
}

-- Закрепление СТРОГО ПО 1 УНИКАЛЬНОМУ СКИНУ за каждым кейсом (от «Спектра» и выше).
-- BaseChance указан в долях (0.0008 = 0.08%, 0.0035 = 0.35%).
-- Денежные кейсы #11–#41 (31 кейс: Rifle «Призрачный спектр» .. Ultimate «Классика»)
-- имеют 31 полностью уникальный скин БЕЗ ЕДИНОГО ПОВТОРА.
-- Кристальные кейсы CrystalTier1 («Спектр света») и CrystalTier2 («Двойной спектр»)
-- получают оставшиеся 2 уникальных скина (CHRONOSA, NEBULA).
-- CrystalTier3 («Сны и тени», 34-й кейс при 33 картинках в 4 сетках) временно
-- использует флагманский AURELIA до добавления 34-го арта.
UltraSkinsConfig.CASE_CONFIG = {
	-- Денежные кейсы Tier 1 ($200–$2 800): 1 из 100 000 → 1 из 160 000
	Rifle     = { BaseChance = 1 / 100000,  OneIn = 100000,  SkinId = "AURELIA"   }, -- #1  Призрачный спектр ($200)
	Elite     = { BaseChance = 1 / 105000,  OneIn = 105000,  SkinId = "VESPERSA"  }, -- #2  Тёмный спектр ($380)
	Cyberpunk = { BaseChance = 1 / 115000,  OneIn = 115000,  SkinId = "SOLARIUM"  }, -- #3  Гамма-импульс ($620)
	Shadow    = { BaseChance = 1 / 125000,  OneIn = 125000,  SkinId = "MORPHINA"  }, -- #4  Гамма-взрыв ($950)
	Magma     = { BaseChance = 1 / 135000,  OneIn = 135000,  SkinId = "CALAMITA"  }, -- #5  Хром ($1 400)
	Toxic     = { BaseChance = 1 / 145000,  OneIn = 145000,  SkinId = "LUMENARA"  }, -- #6  Хром II ($2 000)
	Syndicate = { BaseChance = 1 / 160000,  OneIn = 160000,  SkinId = "NOCTURNA"  }, -- #7  Хром III ($2 800)

	-- Денежные кейсы Tier 2 ($4 000–$52 000): 1 из 200 000 → 1 из 400 000
	Phantom   = { BaseChance = 1 / 200000,  OneIn = 200000,  SkinId = "VALKYRIA"  }, -- #8  Сумеречный ($4 000)
	Royale    = { BaseChance = 1 / 225000,  OneIn = 225000,  SkinId = "SERAPHINA" }, -- #9  Барабан ($5 800)
	Abyss     = { BaseChance = 1 / 250000,  OneIn = 250000,  SkinId = "KRONOSIS"  }, -- #10 Каратель ($8 400)
	Immortal  = { BaseChance = 1 / 280000,  OneIn = 280000,  SkinId = "MIRABELLA" }, -- #11 Следопыт ($12 000)
	Neon      = { BaseChance = 1 / 310000,  OneIn = 310000,  SkinId = "AZURELIA"  }, -- #12 Перчаточный ($18 000)
	Inferno   = { BaseChance = 1 / 340000,  OneIn = 340000,  SkinId = "IGNISIA"   }, -- #13 Морозный натиск ($26 000)
	Frost     = { BaseChance = 1 / 370000,  OneIn = 370000,  SkinId = "ECLIPSA"   }, -- #14 Пламя феникса ($37 000)
	Venom     = { BaseChance = 1 / 400000,  OneIn = 400000,  SkinId = "ORIONA"    }, -- #15 Прорыв ($52 000)

	-- Денежные кейсы Tier 3 ($72 000–$390 000): 1 из 480 000 → 1 из 800 000
	Galaxy    = { BaseChance = 1 / 480000,  OneIn = 480000,  SkinId = "TEMPERIA"  }, -- #16 Авангард ($72 000)
	Samurai   = { BaseChance = 1 / 530000,  OneIn = 530000,  SkinId = "AMBROZIA"  }, -- #17 Огненный рубеж ($98 000)
	Blood     = { BaseChance = 1 / 580000,  OneIn = 580000,  SkinId = "VERONICA"  }, -- #18 Раскол ($132 000)
	Ancient   = { BaseChance = 1 / 630000,  OneIn = 630000,  SkinId = "CELESTIA"  }, -- #19 Клык ($175 000)
	Ocean     = { BaseChance = 1 / 680000,  OneIn = 680000,  SkinId = "DRACONIA"  }, -- #20 Глубокий прилив ($230 000)
	Stealth   = { BaseChance = 1 / 740000,  OneIn = 740000,  SkinId = "HARMONIA"  }, -- #21 Юбилейный ($300 000)
	Dragon    = { BaseChance = 1 / 800000,  OneIn = 800000,  SkinId = "JUBILEA"   }, -- #22 Турнирный ($390 000)

	-- Денежные кейсы Tier 4 ($500 000–$3 500 000): 1 из 900 000 → 1 из 1 500 000
	Diamond   = { BaseChance = 1 / 900000,  OneIn = 900000,  SkinId = "LUMINOSA"  }, -- #23 Зимний трофей ($500 000)
	Glitch    = { BaseChance = 1 / 980000,  OneIn = 980000,  SkinId = "MELODIA"   }, -- #24 Летний трофей ($640 000)
	Titan     = { BaseChance = 1 / 1060000, OneIn = 1060000, SkinId = "PHANTASMA" }, -- #25 Арсенал III ($810 000)
	Pharaoh   = { BaseChance = 1 / 1140000, OneIn = 1140000, SkinId = "ZEPHYRA"   }, -- #26 Арсенал II ($1 020 000)
	Eclipse   = { BaseChance = 1 / 1220000, OneIn = 1220000, SkinId = "OBSIDIA"   }, -- #27 Тёмный союз ($1 280 000)
	Infernal  = { BaseChance = 1 / 1300000, OneIn = 1300000, SkinId = "AMETHYSTA" }, -- #28 Жар ($1 600 000)
	Divine    = { BaseChance = 1 / 1380000, OneIn = 1380000, SkinId = "VALERIA"   }, -- #29 Выставка ($2 000 000)
	Universe  = { BaseChance = 1 / 1440000, OneIn = 1440000, SkinId = "AQUARIA"   }, -- #30 Храбрый клинок ($2 600 000)
	Ultimate  = { BaseChance = 1 / 1500000, OneIn = 1500000, SkinId = "VULCANIA"  }, -- #31 Классика ($3 500 000)

	-- Кристальные кейсы («Спектр света», «Двойной спектр», «Сны и тени»): 1:150K → 1:600K
	CrystalTier1 = { BaseChance = 1 / 150000, OneIn = 150000, SkinId = "CHRONOSA" }, -- #32 Спектр света (15♦)
	CrystalTier2 = { BaseChance = 1 / 300000, OneIn = 300000, SkinId = "NEBULA"   }, -- #33 Двойной спектр (45♦)
	CrystalTier3 = { BaseChance = 1 / 600000, OneIn = 600000, SkinId = "AURELIA", IsSharedPlaceholder = true }, -- #34 Сны и тени (120♦)
}

function UltraSkinsConfig.FormatOneIn(chanceOrOneIn, isOneIn)
	local denom = isOneIn and (tonumber(chanceOrOneIn) or 0) or ((tonumber(chanceOrOneIn) or 0) > 0 and (1 / tonumber(chanceOrOneIn)) or 0)
	if denom <= 0 or denom ~= denom or denom == math.huge then return "—" end
	local n = math.max(1, math.floor(denom + 0.5))
	local s = tostring(n)
	local formatted = s:reverse():gsub("(%d%d%d)", "%1 "):reverse():gsub("^ ", "")
	return "1 из " .. formatted
end

function UltraSkinsConfig.FormatShortOneIn(chanceOrOneIn, isOneIn)
	local denom = isOneIn and (tonumber(chanceOrOneIn) or 0) or ((tonumber(chanceOrOneIn) or 0) > 0 and (1 / tonumber(chanceOrOneIn)) or 0)
	if denom <= 0 or denom ~= denom or denom == math.huge then return "—" end
	if denom >= 1000000 then
		return string.format("1:%.2fM", denom / 1000000):gsub("%.00M", "M"):gsub("(%.[1-9])0M", "%1M")
	elseif denom >= 1000 then
		return string.format("1:%dK", math.floor(denom / 1000 + 0.5))
	end
	return string.format("1:%d", math.max(1, math.floor(denom + 0.5)))
end

function UltraSkinsConfig.IsCaseEligible(caseId)
	if typeof(caseId) ~= "string" then return false end
	if UltraSkinsConfig.EXCLUDED_CASES[caseId] then return false end
	return UltraSkinsConfig.CASE_CONFIG[caseId] ~= nil
end

function UltraSkinsConfig.GetCaseConfig(caseId)
	if not UltraSkinsConfig.IsCaseEligible(caseId) then return nil end
	return UltraSkinsConfig.CASE_CONFIG[caseId]
end

function UltraSkinsConfig.GetCaseSkin(caseId)
	local cfg = UltraSkinsConfig.GetCaseConfig(caseId)
	if not cfg then return nil end
	if cfg.SkinId and SKINS_BY_ID[cfg.SkinId] then
		local copy = table.clone(SKINS_BY_ID[cfg.SkinId])
		copy.RollWeight = 1
		copy.IsSharedPlaceholder = (cfg.IsSharedPlaceholder == true)
		return copy
	end
	return nil
end

function UltraSkinsConfig.GetEffectiveChance(caseId, effectiveLuck, bypassSoftCap)
	local cfg = UltraSkinsConfig.GetCaseConfig(caseId)
	if not cfg then return 0 end
	local base = tonumber(cfg.BaseChance) or 0
	if base <= 0 then return 0 end
	local luck = tonumber(effectiveLuck) or 1
	if luck ~= luck or luck == math.huge or luck == -math.huge then
		luck = 1
	end
	luck = math.max(0.5, luck)
	local power = bypassSoftCap and (UltraSkinsConfig.ADMIN_LUCK_POWER or UltraSkinsConfig.LUCK_POWER) or UltraSkinsConfig.LUCK_POWER
	local cap = bypassSoftCap and UltraSkinsConfig.ADMIN_MAX_CHANCE or UltraSkinsConfig.MAX_PLAYER_CHANCE
	return math.clamp(base * (luck ^ power), 0, cap)
end

function UltraSkinsConfig.GetCasePool(caseId)
	local sig = UltraSkinsConfig.GetCaseSkin(caseId)
	if sig then
		return { sig }
	end
	return {}
end

function UltraSkinsConfig.GetPublicPool(caseId)
	local out = {}
	for _, skin in ipairs(UltraSkinsConfig.GetCasePool(caseId)) do
		table.insert(out, {
			Id = skin.Id,
			ShortName = skin.ShortName,
			Weapon = skin.Weapon,
			Name = skin.Name,
			IconKey = skin.IconKey,
			SetId = skin.SetId,
			SetName = skin.SetName,
			Tier = skin.Tier,
			TierLabel = skin.TierLabel,
			Accent = skin.Accent,
		})
	end
	return out
end

function UltraSkinsConfig.RollSkin(caseId)
	return UltraSkinsConfig.GetCaseSkin(caseId)
end

function UltraSkinsConfig.GetSkinById(id)
	if typeof(id) ~= "string" then return nil end
	return SKINS_BY_ID[id]
end

function UltraSkinsConfig.GetSkinByName(name)
	if typeof(name) ~= "string" then return nil end
	return SKINS_BY_NAME[name]
end

function UltraSkinsConfig.GetSheetRect(skin)
	if typeof(skin) ~= "table" then return nil end
	local sheetId = UltraSkinsConfig.SHEETS[skin.SheetIndex]
	if typeof(sheetId) ~= "string" or sheetId == "" then
		return nil
	end
	if UltraSkinsConfig.SHEET_LAYOUT_MODE == "source_1024x576" then
		local r = UltraSkinsConfig.SOURCE_RECTS_1024x576[skin.Id]
		if r then
			return sheetId, Vector2.new(r[1], r[2]), Vector2.new(r[3], r[4])
		end
	end
	local idx = math.clamp(math.floor(tonumber(skin.CellIndex) or 1), 1, 9) - 1
	local col = idx % UltraSkinsConfig.GRID_COLS
	local row = math.floor(idx / UltraSkinsConfig.GRID_COLS)
	local ox = UltraSkinsConfig.CELL_GAP + col * UltraSkinsConfig.CELL_STEP
	local oy = UltraSkinsConfig.CELL_GAP + row * UltraSkinsConfig.CELL_STEP
	return sheetId, Vector2.new(ox, oy), Vector2.new(UltraSkinsConfig.CELL_SIZE, UltraSkinsConfig.CELL_SIZE)
end

return UltraSkinsConfig
