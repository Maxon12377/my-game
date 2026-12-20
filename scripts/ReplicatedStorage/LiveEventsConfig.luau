-- @AI-SCRIPT path=ReplicatedStorage/LiveEventsConfig class=ModuleScript
local LiveEventsConfig = {}

LiveEventsConfig.EventIntervalSeconds = 25 * 60 -- новое событие каждые 25 минут
LiveEventsConfig.DefaultDurationSeconds = 6 * 60 -- длится 6 минут

LiveEventsConfig.Events = {
	{
		Id = "MutationSurge",
		Name = "⚡ ВСПЛЕСК МУТАЦИЙ",
		Description = "Шанс на мутации и редкие проки увеличен в 2 раза!",
		AccentColor = Color3.fromRGB(205, 95, 255),
		Duration = 360,
		ServerLuckMultiplier = 2.0,
		-- [FIX 2] Раньше множителя мутаций не было вообще: описание обещало
		-- «шанс на мутации ×2», а сервер и HUD оставляли ×1.
		MutationMultiplier = 2.0,
		CaseDiscount = 0,
		ClickMultiplier = 1,
		-- Звук: общий фолбэк-гул и рецепт объявления в GameSfx
		-- (текущее поведение — без изменений); свой звук события можно
		-- задать здесь же: EventMusicId — зацикленный фон на время ивента,
		-- StartSfxId — разовый стартовый звук (rbxassetid://...).
		EventMusicId = "rbxassetid://1843769319",
		StartSfxId = "",
		VolumeScale = 1,
	},
	{
		Id = "GoldenHour",
		Name = "👑 ЗОЛОТОЙ ЧАС",
		Description = "Удача сервера +65%!",
		AccentColor = Color3.fromRGB(255, 210, 65),
		Duration = 420,
		ServerLuckMultiplier = 1.65,
		CaseDiscount = 0,
		ClickMultiplier = 1.5,
		-- Звук: общий фолбэк-гул и рецепт объявления в GameSfx
		-- (текущее поведение — без изменений); свой звук события можно
		-- задать здесь же: EventMusicId — зацикленный фон на время ивента,
		-- StartSfxId — разовый стартовый звук (rbxassetid://...).
		EventMusicId = "rbxassetid://1843769319",
		StartSfxId = "",
		VolumeScale = 1,
	},
	{
		Id = "BlackMarketSale",
		Name = "🔥 СКИДКА НА ВСЕ КЕЙСЫ −20%",
		Description = "Все денежные кейсы дешевле на 20%! Лови момент!",
		AccentColor = Color3.fromRGB(255, 90, 75),
		Duration = 300,
		ServerLuckMultiplier = 1.15,
		CaseDiscount = 0.20,
		ClickMultiplier = 1,
		-- Звук: общий фолбэк-гул и рецепт объявления в GameSfx
		-- (текущее поведение — без изменений); свой звук события можно
		-- задать здесь же: EventMusicId — зацикленный фон на время ивента,
		-- StartSfxId — разовый стартовый звук (rbxassetid://...).
		EventMusicId = "rbxassetid://1843769319",
		StartSfxId = "",
		VolumeScale = 1,
	},
	{
		Id = "AnomalyFever",
		Name = "🌀 АНОМАЛИЯ УДАЧИ",
		Description = "Удача сервера взлетела до ×2.5 на 4 минуты!",
		AccentColor = Color3.fromRGB(85, 245, 220),
		Duration = 240,
		ServerLuckMultiplier = 2.5,
		CaseDiscount = 0,
		ClickMultiplier = 1,
		-- Звук: общий фолбэк-гул и рецепт объявления в GameSfx
		-- (текущее поведение — без изменений); свой звук события можно
		-- задать здесь же: EventMusicId — зацикленный фон на время ивента,
		-- StartSfxId — разовый стартовый звук (rbxassetid://...).
		EventMusicId = "rbxassetid://1843769319",
		StartSfxId = "",
		VolumeScale = 1,
	},
	{
		-- [LIVE EVENTS] Северное сияние: мягкая световая атмосфера и +15%
		-- к цене продажи дропа (серверный кап множителя — 1.5).
		Id = "AuroraSurge",
		Name = "🌌 СЕВЕРНОЕ СИЯНИЕ",
		Description = "+15% к продаже дропа на время ивента!",
		AccentColor = Color3.fromRGB(110, 230, 200),
		Duration = 360,
		ServerLuckMultiplier = 1.25,
		CaseDiscount = 0,
		ClickMultiplier = 1,
		SellMultiplier = 1.15,
		-- Звук: пустые ID = аккуратный фолбэк (общий лёгкий гул и общее
		-- объявление). Свой звук: EventMusicId — фон на время ивента,
		-- StartSfxId — разовый стартовый звук (rbxassetid://...).
		-- VolumeScale 0.25 — мягкий уровень, как у приглушённого
		-- «Золотого часа» (было −75% громкости).
		EventMusicId = "",
		StartSfxId = "",
		VolumeScale = 0.25,
	},
	{
		-- [LIVE EVENTS] Кристальный дождь: клиентские падающие кристаллы
		-- (без физики, с лимитом) + бонус кристаллов за каждое открытие.
		Id = "CrystalRain",
		Name = "💎 КРИСТАЛЬНЫЙ ДОЖДЬ",
		Description = "+25 кристаллов за каждое открытие кейса!",
		AccentColor = Color3.fromRGB(120, 190, 255),
		Duration = 360,
		ServerLuckMultiplier = 1.15,
		CaseDiscount = 0,
		ClickMultiplier = 1,
		CrystalBonusPerOpen = 25,
		-- Звук: пустые ID = аккуратный фолбэк (общий лёгкий гул и общее
		-- объявление). Свой звук: EventMusicId — фон на время ивента,
		-- StartSfxId — разовый стартовый звук (rbxassetid://...).
		-- VolumeScale 0.25 — мягкий уровень, как у приглушённого
		-- «Золотого часа» (было −75% громкости).
		EventMusicId = "",
		StartSfxId = "",
		VolumeScale = 0.25,
	},
	{
		-- [LIVE EVENTS] Чёрный рынок: шанс двойного повышения качества
		-- в Апгрейдере при старте улучшения во время ивента (кап — 0.4).
		-- Отдельный Id: не путать со скидочным BlackMarketSale выше.
		Id = "BlackMarketUpgrader",
		Name = "🛒 ЧЁРНЫЙ РЫНОК",
		Description = "Шанс двойного повышения в Апгрейдере: 15%!",
		AccentColor = Color3.fromRGB(230, 80, 130),
		Duration = 360,
		ServerLuckMultiplier = 1.1,
		CaseDiscount = 0,
		ClickMultiplier = 1,
		UpgradeDoubleStepChance = 0.15,
		-- Звук: пустые ID = аккуратный фолбэк (общий лёгкий гул и общее
		-- объявление). Свой звук: EventMusicId — фон на время ивента,
		-- StartSfxId — разовый стартовый звук (rbxassetid://...).
		-- VolumeScale 0.25 — мягкий уровень, как у приглушённого
		-- «Золотого часа» (было −75% громкости).
		EventMusicId = "",
		StartSfxId = "",
		VolumeScale = 0.25,
	},
	{
		-- [LIVE EVENTS] Счастливый дубль: небольшой шанс дополнительного
		-- бонусного скина при каждом открытии кейса (серверный кап — 0.3).
		Id = "DoubleDrop",
		Name = "🍀 СЧАСТЛИВЫЙ ДУБЛЬ",
		Description = "Шанс дополнительного скина при открытии: 10%!",
		AccentColor = Color3.fromRGB(140, 230, 140),
		Duration = 360,
		ServerLuckMultiplier = 1.2,
		CaseDiscount = 0,
		ClickMultiplier = 1,
		ExtraDropChance = 0.10,
		-- Звук: пустые ID = аккуратный фолбэк (общий лёгкий гул и общее
		-- объявление). Свой звук: EventMusicId — фон на время ивента,
		-- StartSfxId — разовый стартовый звук (rbxassetid://...).
		-- VolumeScale 0.25 — мягкий уровень, как у приглушённого
		-- «Золотого часа» (было −75% громкости).
		EventMusicId = "",
		StartSfxId = "",
		VolumeScale = 0.25,
	},
}

function LiveEventsConfig.GetById(eventId)
	for _, ev in ipairs(LiveEventsConfig.Events) do
		if ev.Id == eventId then
			return ev
		end
	end
	return nil
end

return LiveEventsConfig
-- @AI-END
