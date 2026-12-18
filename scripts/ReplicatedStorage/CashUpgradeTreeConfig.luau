--[[
	CashUpgradeTreeConfig.luau (ReplicatedStorage > ModuleScript)
	Единый источник истины для денежной ветки прокачки.
	Сервер проверяет уровни, цены и prerequisites по этому модулю;
	клиент использует те же данные только для отображения.
]]

local Config = {}

Config.Version = 1
Config.Branches = {
	Speed = { Key = "Speed", Column = 1, Accent = Color3.fromRGB(88, 214, 255) },
	Economy = { Key = "Economy", Column = 2, Accent = Color3.fromRGB(255, 205, 85) },
	Luck = { Key = "Luck", Column = 3, Accent = Color3.fromRGB(184, 130, 255) },
}

local function text(ru, uk, en)
	return { ru = ru, uk = uk, en = en }
end

Config.BranchText = {
	Speed = text("СКОРОСТЬ", "ШВИДКІСТЬ", "SPEED"),
	Economy = text("ЭКОНОМИКА", "ЕКОНОМІКА", "ECONOMY"),
	Luck = text("УДАЧА", "УДАЧА", "LUCK"),
	All = text("ВСЕ ВЕТКИ", "УСІ ГІЛКИ", "ALL BRANCHES"),
}

-- Display-only 4x4 sprite sheet. AtlasCell coordinates are zero-based (0..3).
-- The server does not read these presentation fields.
Config.Atlas = {
	AssetId = "rbxassetid://120000162413196",
	Columns = 4,
	Rows = 4,
	CellWidth = 256,
	CellHeight = 256,
	PlaceholderCell = { Column = 2, Row = 3 }, -- lock; also used with transparency for fog
}

Config.Nodes = {
	{
		Id = "quick_hands", Branch = "Speed", Row = 1, Column = 1,
		AtlasCell = { Column = 0, Row = 0 },
		Prerequisites = {}, MaxLevel = 3, BaseCost = 1500, CostMultiplier = 1.8,
		EffectType = "SpinSpeed", EffectPerLevel = 0.08, Icon = "❄", Accent = Color3.fromRGB(88, 214, 255),
		Name = text("ЛЁГКИЕ РУКИ", "ЛЕГКІ РУКИ", "QUICK HANDS"),
		Description = text("Прокрутка кейса короче на 8% за уровень.", "Прокрутка кейса коротша на 8% за рівень.", "Case spin animation is 8% shorter per level."),
	},
	{
		Id = "multi_open", Branch = "Speed", Row = 2, Column = 1,
		AtlasCell = { Column = 1, Row = 0 },
		Prerequisites = { { Id = "quick_hands", Level = 2 } }, MaxLevel = 2, BaseCost = 9000, CostMultiplier = 2.0,
		EffectType = "MaxOpenBonus", EffectPerLevel = 1, Icon = "×", Accent = Color3.fromRGB(88, 214, 255),
		Name = text("СНЕЖНЫЙ ЗАЛП", "СНІЖНИЙ ЗАЛП", "SNOWBALL BURST"),
		Description = text("Увеличивает серверный лимит открытия на +1 кейс за уровень.", "Збільшує серверний ліміт відкриття на +1 кейс за рівень.", "Raises the server-validated multi-open limit by 1 per level."),
	},
	{
		Id = "auto_chain", Branch = "Speed", Row = 3, Column = 1,
		AtlasCell = { Column = 2, Row = 0 },
		Prerequisites = { { Id = "multi_open", Level = 1 } }, MaxLevel = 2, BaseCost = 22000, CostMultiplier = 1.9,
		EffectType = "AutoIntervalReduction", EffectPerLevel = 0.08, Icon = "➜", Accent = Color3.fromRGB(88, 214, 255),
		Name = text("АВТОЦЕПОЧКА", "АВТОЛАНЦЮЖОК", "AUTO CHAIN"),
		Description = text("Сокращает паузу между автоматическими открытиями на 8% за уровень.", "Скорочує паузу між автоматичними відкриттями на 8% за рівень.", "Reduces the wait between auto-open spins by 8% per level."),
	},
	{
		Id = "bonus_spin", Branch = "Speed", Row = 4, Column = 1,
		AtlasCell = { Column = 3, Row = 0 },
		Prerequisites = { { Id = "auto_chain", Level = 2 } }, MaxLevel = 3, BaseCost = 52000, CostMultiplier = 1.85,
		EffectType = "BonusSpinChance", EffectPerLevel = 0.035, Icon = "✦", Accent = Color3.fromRGB(88, 214, 255),
		Name = text("БОНУСНЫЙ СПИН", "БОНУСНИЙ СПІН", "BONUS SPIN"),
		Description = text("До 10,5% шанса получить один бесплатный дополнительный спин за платное открытие.", "До 10,5% шансу отримати один безкоштовний додатковий спін за платне відкриття.", "Up to 10.5% chance for one extra free spin on a paid cash opening."),
	},
	{
		Id = "combo_engine", Branch = "Speed", Row = 5, Column = 1,
		AtlasCell = { Column = 2, Row = 3 },
		Prerequisites = { { Id = "bonus_spin", Level = 2 } }, MaxLevel = 4, BaseCost = 125000, CostMultiplier = 1.9,
		EffectType = "ComboCashbackPerStack", EffectPerLevel = 0.0125, Icon = "✧", Accent = Color3.fromRGB(88, 214, 255),
		Name = text("КОМБО-ДВИГАТЕЛЬ", "КОМБО-ДВИГУН", "COMBO ENGINE"),
		Description = text("Каждое следующее платное открытие в серии усиливает кэшбэк; серия затухает после 30 секунд без открытий.", "Кожне наступне платне відкриття в серії посилює кешбек; серія згасає після 30 секунд без відкриттів.", "Each paid opening in a streak adds cashback; the streak expires after 30 seconds."),
	},
	{
		Id = "skin_broker", Branch = "Economy", Row = 1, Column = 2,
		AtlasCell = { Column = 0, Row = 1 },
		Prerequisites = {}, MaxLevel = 4, BaseCost = 2200, CostMultiplier = 1.85,
		EffectType = "SaleMultiplier", EffectPerLevel = 0.06, Icon = "$", Accent = Color3.fromRGB(255, 205, 85),
		Name = text("СКУПЩИК СКИНОВ", "СКУПНИК СКІНІВ", "SKIN BROKER"),
		Description = text("Повышает деньги за обычную и автоматическую продажу на 6% за уровень.", "Підвищує виплату за звичайний та автоматичний продаж на 6% за рівень.", "Adds 6% cash to manual and automatic skin sales per level."),
	},
	{
		Id = "premium_appraiser", Branch = "Economy", Row = 2, Column = 2,
		AtlasCell = { Column = 1, Row = 1 },
		Prerequisites = { { Id = "skin_broker", Level = 2 } }, MaxLevel = 3, BaseCost = 14000, CostMultiplier = 1.9,
		EffectType = "HighTierSaleBonus", EffectPerLevel = 0.12, Icon = "◆", Accent = Color3.fromRGB(255, 205, 85),
		Name = text("ЗИМНИЙ ОЦЕНЩИК", "ЗИМОВИЙ ОЦІНЮВАЧ", "WINTER APPRAISER"),
		Description = text("Дополнительные 12% к продаже предметов высокого тира (Редкий предмет и Ультра-редкий) за уровень.", "Додаткові 12% до продажу предметів високого тиру (Рідкісний предмет та Ультра-рідкісний) за рівень.", "Adds 12% sale value per level for Rare Item and Ultra-Rare tiers."),
	},
	{
		Id = "case_coupon", Branch = "Economy", Row = 3, Column = 2,
		AtlasCell = { Column = 2, Row = 1 },
		Prerequisites = { { Id = "premium_appraiser", Level = 1 } }, MaxLevel = 5, BaseCost = 38000, CostMultiplier = 1.75,
		EffectType = "CaseDiscount", EffectPerLevel = 0.025, Icon = "%", Accent = Color3.fromRGB(255, 205, 85),
		Name = text("КУПОН НА КЕЙСЫ", "КУПОН НА КЕЙСИ", "CASE COUPON"),
		Description = text("Скидка 2,5% на кейсы за деньги за уровень. Общий предел ветки — 20%.", "Знижка 2,5% на кейси за гроші за рівень. Загальна межа гілки — 20%.", "2.5% off cash-priced cases per level. The tree discount is capped at 20%."),
	},
	{
		Id = "opening_cashback", Branch = "Economy", Row = 4, Column = 2,
		AtlasCell = { Column = 3, Row = 1 },
		Prerequisites = { { Id = "case_coupon", Level = 3 } }, MaxLevel = 4, BaseCost = 105000, CostMultiplier = 1.8,
		EffectType = "OpeningCashback", EffectPerLevel = 0.025, Icon = "↩", Accent = Color3.fromRGB(255, 205, 85),
		Name = text("ВОЗВРАТ ЧАСТИЧКИ", "ПОВЕРНЕННЯ ЧАСТИНИ", "CASHBACK"),
		Description = text("Возвращает 2,5% стоимости платного открытия деньгами за уровень.", "Повертає 2,5% вартості платного відкриття грошима за рівень.", "Refunds 2.5% of paid cash opening cost per level."),
	},
	{
		Id = "piggy_clock", Branch = "Economy", Row = 5, Column = 2,
		AtlasCell = { Column = 0, Row = 3 },
		Prerequisites = { { Id = "opening_cashback", Level = 2 } }, MaxLevel = 4, BaseCost = 280000, CostMultiplier = 1.85,
		EffectType = "PiggyRateBonus", EffectPerLevel = 0.08, Icon = "◷", Accent = Color3.fromRGB(255, 205, 85),
		Name = text("ЧАСОВОЙ КОПИЛКИ", "ГОДИННИК СКАРБНИЧКИ", "PIGGY CLOCK"),
		Description = text("Ускоряет начисление дохода копилки на 8% за уровень, включая офлайн-расчёт.", "Прискорює нарахування доходу скарбнички на 8% за рівень, включно з офлайн-розрахунком.", "Raises Piggy Bank income by 8% per level, including offline accrual."),
	},
	{
		Id = "keen_eye", Branch = "Luck", Row = 1, Column = 3,
		AtlasCell = { Column = 0, Row = 2 },
		Prerequisites = {}, MaxLevel = 4, BaseCost = 3200, CostMultiplier = 1.85,
		EffectType = "RareWeightBonus", EffectPerLevel = 0.04, Icon = "◉", Accent = Color3.fromRGB(184, 130, 255),
		Name = text("ЗОРКИЙ ВЗГЛЯД", "ПИЛЬНЕ ОКО", "KEEN EYE"),
		Description = text("Мягко повышает вес редких тирoв на 4% за уровень. Бонус ограничен серверным капом.", "М'яко підвищує вагу рідкісних тирів на 4% за рівень. Бонус обмежений серверним капом.", "Softly increases rare-tier weights by 4% per level, subject to a server cap."),
	},
	{
		Id = "mutation_spark", Branch = "Luck", Row = 2, Column = 3,
		AtlasCell = { Column = 1, Row = 2 },
		Prerequisites = { { Id = "keen_eye", Level = 2 } }, MaxLevel = 3, BaseCost = 21000, CostMultiplier = 1.9,
		EffectType = "MutationChanceBonus", EffectPerLevel = 0.08, Icon = "✧", Accent = Color3.fromRGB(184, 130, 255),
		Name = text("ИСКРА МУТАЦИИ", "ІСКРА МУТАЦІЇ", "MUTATION SPARK"),
		Description = text("Увеличивает шанс мутации на 8% относительно базового за уровень — в кейсах и Мутационной машине.", "Збільшує шанс мутації на 8% відносно базового за рівень — у кейсах та Мутаційній машині.", "Raises mutation odds by 8% relative per level in cases and the Mutation Machine."),
	},
	{
		Id = "upgrader_edge", Branch = "Luck", Row = 3, Column = 3,
		AtlasCell = { Column = 2, Row = 2 },
		Prerequisites = { { Id = "mutation_spark", Level = 1 } }, MaxLevel = 4, BaseCost = 68000, CostMultiplier = 1.8,
		EffectType = "UpgraderDiscount", EffectPerLevel = 0.04, Icon = "↗", Accent = Color3.fromRGB(184, 130, 255),
		Name = text("КРАЙ АПГРЕЙДЕРА", "ПЕРЕВАГА АПГРЕЙДЕРА", "UPGRADER EDGE"),
		Description = text("Снижает денежную плату Апгрейдера на 4% за уровень. Ограничено серверным пределом.", "Зменшує грошову плату Апгрейдера на 4% за рівень. Обмежено серверною межею.", "Reduces Upgrader Factory fees by 4% per level, subject to a server cap."),
	},
	{
		Id = "ultra_compass", Branch = "Luck", Row = 4, Column = 3,
		AtlasCell = { Column = 1, Row = 3 },
		Prerequisites = { { Id = "upgrader_edge", Level = 2 } }, MaxLevel = 3, BaseCost = 190000, CostMultiplier = 1.9,
		EffectType = "UltraChanceBonus", EffectPerLevel = 0.04, Icon = "✦", Accent = Color3.fromRGB(184, 130, 255),
		Name = text("УЛЬТРА-КОМПАС", "УЛЬТРАКОМПАС", "ULTRA COMPASS"),
		Description = text("Увеличивает шанс ультра-предмета на 4% относительно базы за уровень, не превышая жёсткий кап игры.", "Збільшує шанс ультра-предмета на 4% відносно бази за рівень, не перевищуючи жорстку межу гри.", "Raises Ultra item odds by 4% relative per level without exceeding the game's hard cap."),
	},
	{
		Id = "frost_fortune", Branch = "Luck", Row = 5, Column = 3,
		AtlasCell = { Column = 3, Row = 2 },
		Prerequisites = { { Id = "ultra_compass", Level = 1 } }, MaxLevel = 3, BaseCost = 520000, CostMultiplier = 1.9,
		EffectType = "RareWeightBonus", EffectPerLevel = 0.035, Icon = "❄", Accent = Color3.fromRGB(184, 130, 255),
		Name = text("МОРОЗНАЯ ФОРТУНА", "МОРОЗНА ФОРТУНА", "FROST FORTUNE"),
		Description = text("Ещё +3,5% к мягкому весу редких тирoв за уровень; суммарный бонус всё равно ограничен.", "Ще +3,5% до м'якої ваги рідкісних тирів за рівень; сумарний бонус усе одно обмежений.", "Adds another 3.5% rare-tier weight per level; the combined bonus remains capped."),
	},
	{
		Id = "winter_core", Branch = "Luck", Row = 6, Column = 2,
		AtlasCell = { Column = 3, Row = 3 },
		Prerequisites = {
			{ Id = "combo_engine", Level = 2 },
			{ Id = "piggy_clock", Level = 2 },
			{ Id = "frost_fortune", Level = 2 },
		}, MaxLevel = 1, BaseCost = 5000000, CostMultiplier = 1,
		EffectType = "Capstone", EffectPerLevel = {
			SaleMultiplier = 0.10, RareWeightBonus = 0.05, BonusSpinChance = 0.02,
			PiggyRateBonus = 0.12, OpeningCashback = 0.03, MaxOpenBonus = 1,
		}, Icon = "✺", Accent = Color3.fromRGB(255, 225, 145),
		Name = text("СЕРДЦЕ ЗИМЫ", "СЕРЦЕ ЗИМИ", "HEART OF WINTER"),
		Description = text("Финальный перк: продажа +10%, удача редких тирoв +5%, шанс бонус-спина +2%, копилка +12%, кэшбэк +3% и ещё +1 к лимиту открытия.", "Фінальний перк: продаж +10%, удача рідкісних тирів +5%, шанс бонус-спіну +2%, скарбничка +12%, кешбек +3% та ще +1 до ліміту відкриття.", "Capstone: +10% sale value, +5% rare weights, +2% bonus-spin chance, +12% Piggy income, +3% cashback, and +1 multi-open limit."),
	},
}

Config.NodeById = {}
for _, node in ipairs(Config.Nodes) do
	Config.NodeById[node.Id] = node
end

return Config