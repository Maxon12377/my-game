--[[
	ShopUI_boosts_fixed.lua (клиент магазина; создаёт UpgradeShopGui)
	Тип: LocalScript
	Где лежит: StarterPlayer > StarterPlayerScripts (создаёт ScreenGui "UpgradeShopGui", DisplayOrder 60)
	Назначение: магазин — кристаллы, временные бусты и постоянные улучшения.
	Постоянные улучшения за Robux идут через Game Pass; временные бусты — через Developer Products.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- Адаптер мобильных профилей (Phone/Tablet). На ПК — заглушка no-op.
local MobileUI
do
	local mod = ReplicatedStorage:FindFirstChild("MobileUIAdapter")
	if mod and mod:IsA("ModuleScript") then
		local ok, res = pcall(require, mod)
		if ok and typeof(res) == "table" then MobileUI = res end
	end
end
if not MobileUI then
	MobileUI = { ApplySafeInsets = function() return false end, FitWindow = function() return nil end, TouchTarget = function() return false end, GridColumns = function() return false end, FitText = function() return false end, IsMobile = function() return false end, GetProfile = function() return "Desktop" end, CompactScale = function() return nil end, Lift = function() return false end, LockScrollY = function() return false end, FitTexts = function() return 0 end, Debounced = function(fn) return fn end }
end


-- Единый модуль адаптации (масштаб, безопасные зоны, поворот экрана)
-- Модуль адаптации. Если его ещё не залили в ReplicatedStorage —
-- игра не должна падать: подставляем пустую заглушку.
local ResponsiveUI
do
	local mod = ReplicatedStorage:FindFirstChild("ResponsiveUI")
	if mod and mod:IsA("ModuleScript") then
		local ok, result = pcall(require, mod)
		ResponsiveUI = ok and result or nil
	end
	if not ResponsiveUI then
		ResponsiveUI = {
			Setup = function() end,
			Attach = function() end,
			ApplySafeArea = function() end,
			GetInfo = function() return {scale = 1} end,
			OnChanged = function() end,
		}
	end
end

local MarketplaceService = game:GetService("MarketplaceService")
local TweenService = game:GetService("TweenService")
local TextService = game:GetService("TextService")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local request = ReplicatedStorage:WaitForChild("UpgradeShopRequest")
local shopUpdatedEvent = ReplicatedStorage:FindFirstChild("UpgradeShopUpdated")
if not shopUpdatedEvent then
	task.spawn(function()
		shopUpdatedEvent = ReplicatedStorage:WaitForChild("UpgradeShopUpdated", 15)
	end)
end

print("[SHOP UI] winter-frosted-v12-permanent-matches-boosts |", script:GetFullName())

local GLASS = 0.03 -- плотная тёмно-синяя основа, как на зимнем макете
-- Используем уже загруженный пользователем sprite atlas; фон игрового мира не подменяем.
local WINTER_ATLAS_IMAGE_ID = "139636852862759"
local WINTER_GARLAND_ATLAS_IMAGE_ID = "98258179908235"
local function normalizeAtlasImageId(value)
	local imageId = tostring(value or ""):gsub("%s", "")
	if imageId:match("^%d+$") then
		return "rbxassetid://" .. imageId
	end
	if imageId:match("^rbxassetid://%d+$") then
		return imageId
	end
	return nil
end
local WINTER_ATLAS_IMAGE = normalizeAtlasImageId(WINTER_ATLAS_IMAGE_ID)
local WINTER_GARLAND_ATLAS_IMAGE = normalizeAtlasImageId(WINTER_GARLAND_ATLAS_IMAGE_ID)

local C = {
	bg = Color3.fromRGB(11, 27, 46),
	panel = Color3.fromRGB(15, 37, 60),
	card = Color3.fromRGB(22, 50, 77),
	card2 = Color3.fromRGB(31, 64, 91),
	border = Color3.fromRGB(104, 177, 212),
	borderSoft = Color3.fromRGB(61, 119, 154),
	text = Color3.fromRGB(247, 250, 255),
	muted = Color3.fromRGB(171, 194, 213),
	gold = Color3.fromRGB(255, 211, 113),
	purple = Color3.fromRGB(177, 132, 255),
	green = Color3.fromRGB(65, 211, 133),
	red = Color3.fromRGB(207, 43, 48),
	blue = Color3.fromRGB(65, 169, 241),
	ice = Color3.fromRGB(205, 239, 252),
	headerRed = Color3.fromRGB(155, 28, 36),
}

local GAMEPASS_IDS = {
	Luck20 = 2113216992,
	AuctionUnlimited = 2114152986,
	PiggyX3 = 2114578989,
	VIP = 2126754813,
	TurboSpin = 2125591527,
	BottomlessInv = 2126612861,
	SmartAutoSell = 2123540031,
	UpgradeMaster = 2124021158,
	MultiOpenPlus2 = 2123743371,
	BattlePassPro = 0, -- ПРО-ПАСС переведён на Developer Product (20 дней сезона), НЕ Game Pass
}
local BATTLE_PASS_PRODUCT_ID = 3747326810
local BATTLE_PASS_PRICE_ROBUX = 300
local BATTLE_PASS_DURATION_DAYS = 20
do
	local bpMod = ReplicatedStorage:FindFirstChild("BattlePassConfig")
	if bpMod and bpMod:IsA("ModuleScript") then
		local okBp, bpCfg = pcall(require, bpMod)
		if okBp and typeof(bpCfg) == "table" then
			local cfgProd = tonumber(bpCfg.BATTLE_PASS_PRODUCT_ID)
			if cfgProd and cfgProd > 0 then
				BATTLE_PASS_PRODUCT_ID = cfgProd
			end
			local cfgPrice = tonumber(bpCfg.BATTLE_PASS_PRICE_ROBUX)
			if cfgPrice and cfgPrice > 0 then
				BATTLE_PASS_PRICE_ROBUX = cfgPrice
			end
			local cfgDays = tonumber(bpCfg.BATTLE_PASS_DURATION_DAYS)
			if cfgDays and cfgDays > 0 then
				BATTLE_PASS_DURATION_DAYS = cfgDays
			end
		end
	end
end

local UPGRADE_VIEW = {
	{Id = "Luck20", Icon = "+", Title = "УДАЧА +20%", Subtitle = "Больше шансов на редкий дроп", Description = "Увеличивает множитель удачи при открытии кейсов на 20%. Работает вместе с твоими админскими настройками удачи.", Accent = C.purple, SurfaceTop = Color3.fromRGB(94, 59, 157), SurfaceBottom = Color3.fromRGB(48, 34, 92)},
	{Id = "AuctionUnlimited", Icon = "⚖", Title = "АУКЦИОН: СВОИ УСЛОВИЯ", Subtitle = "Своя цена и срок до 48 часов", Description = "Снимает минимальную цену лота и позволяет выбрать любой срок объявления от 1 минуты до 48 часов.", Accent = C.gold, SurfaceTop = Color3.fromRGB(155, 105, 34), SurfaceBottom = Color3.fromRGB(83, 57, 24)},
	{Id = "PiggyX3", Icon = "💣", Title = "КОПИЛКА ×3", Subtitle = "Тройной доход каждый час", Description = "Утроит скорость начисления дохода от предметов в бомбе-копилке. Уже накопленная сумма не умножается задним числом.", Accent = C.green, SurfaceTop = Color3.fromRGB(32, 139, 91), SurfaceBottom = Color3.fromRGB(17, 78, 57)},
	{Id = "VIP", Icon = "VIP", Title = "VIP-СТАТУС", Subtitle = "Премиум-пакет навсегда", Description = "+25% удачи, +25% мутации, копилка ×1.5, −15% скидка на кейсы, +50 слотов и золотой тег [VIP] в чате и топах.", Accent = C.gold, SurfaceTop = Color3.fromRGB(168, 121, 32), SurfaceBottom = Color3.fromRGB(90, 58, 18)},
	{Id = "TurboSpin", Icon = "⚡", Title = "ТУРБО-ПРОКРУТ", Subtitle = "Навсегда ×2.5 быстрее", Description = "Постоянно ускоряет анимацию прокрута всех кейсов и машины мутаций в 2.5 раза без ожидания.", Accent = C.ice, SurfaceTop = Color3.fromRGB(31, 109, 158), SurfaceBottom = Color3.fromRGB(19, 54, 88)},
	{Id = "BottomlessInv", Icon = "+150", Title = "БЕЗДОННЫЙ ИНВЕНТАРЬ", Subtitle = "+150 слотов навсегда", Description = "Расширяет вместимость инвентаря на 150 предметов навсегда (складывается с бонусом VIP: до 700 слотов).", Accent = C.blue, SurfaceTop = Color3.fromRGB(43, 86, 154), SurfaceBottom = Color3.fromRGB(24, 44, 84)},
	{Id = "SmartAutoSell", Icon = "♻", Title = "УМНЫЙ АВТО-ПРОДАВЕЦ", Subtitle = "Фильтр по редкости и цене", Description = "Открывает в инвентаре фильтр автопродажи дешёвых скинов по редкости сразу в баланс (редкие не трогает).", Accent = C.green, SurfaceTop = Color3.fromRGB(27, 126, 98), SurfaceBottom = Color3.fromRGB(15, 67, 56)},
	{Id = "UpgradeMaster", Icon = "+8%", Title = "МАСТЕР АПГРЕЙДА", Subtitle = "+8% бонус к шансу", Description = "Навсегда добавляет +8% к базовому шансу успеха апгрейда (резерв и атрибут для системы шансов; завод 4ч гарантирует +1 тир).", Accent = C.purple, SurfaceTop = Color3.fromRGB(115, 58, 148), SurfaceBottom = Color3.fromRGB(58, 30, 82)},
	{Id = "MultiOpenPlus2", Icon = "+2", Title = "МУЛЬТИ-ОТКРЫТИЕ +2", Subtitle = "До 10 кейсов за раз", Description = "Увеличивает твой личный лимит одновременного открытия кейсов на +2 (совместимо с серверным лимитом, максимум 10).", Accent = C.gold, SurfaceTop = Color3.fromRGB(152, 79, 44), SurfaceBottom = Color3.fromRGB(82, 41, 25)},
	{Id = "BattlePassPro", Icon = "🎄", Title = "ПРО-ПАСС (" .. tostring(BATTLE_PASS_DURATION_DAYS) .. " ДН.)", Subtitle = "30 золотых наград • " .. tostring(BATTLE_PASS_PRICE_ROBUX) .. " R$ / " .. tostring(BATTLE_PASS_DURATION_DAYS) .. " дн.", Description = "Открывает платную золотую ветку Новогоднего Батл-Пасса на " .. tostring(BATTLE_PASS_DURATION_DAYS) .. " дней за " .. tostring(BATTLE_PASS_PRICE_ROBUX) .. " Robux (включая уже достигнутые уровни). После окончания срока покупается заново.", Accent = C.gold, SurfaceTop = Color3.fromRGB(158, 114, 24), SurfaceBottom = Color3.fromRGB(72, 48, 12), RobuxOnly = true, IsTimedProduct = true, RobuxPrice = BATTLE_PASS_PRICE_ROBUX},
}

local UPGRADE_ICON_ATLAS_IMAGE = normalizeAtlasImageId("120547041756464")
local UPGRADE_ICON_SPRITES = {
	Luck20 = {Offset = Vector2.new(0, 0), Size = Vector2.new(512, 512)},
	AuctionUnlimited = {Offset = Vector2.new(512, 0), Size = Vector2.new(512, 512)},
	PiggyX3 = {Offset = Vector2.new(0, 512), Size = Vector2.new(512, 512)},
}

-- Конфиг временных бустов: цены, длительность, акцент и Developer Product IDs.
-- Для Robux-продаж эти ID должны быть настроены как Developer Products,
-- а их цены в Creator Dashboard должны совпадать с RobuxPrice.
local BOOST_CONFIG = {
	{
		Id = "LuckX2",
		Scope = "Player",
		Icon = "+",
		Title = "УДАЧА x2",
		Subtitle = "ЛИЧНЫЙ БУСТ РЕДКОГО ДРОПА",
		Description = "Удваивает личную удачу при выпадении редких предметов. Таймер идёт только пока ты находишься в игре.",
		DurationSeconds = 15 * 60,
		DurationLabel = "15 МИН",
		CrystalPrice = 150,
		RobuxPrice = 19,
		ProductId = 3745168330,
		Accent = C.purple,
		CardTop = Color3.fromRGB(94, 59, 157),
		CardBottom = Color3.fromRGB(48, 34, 92),
		EndAttribute = "ShopLuckX2EndAt",
		TotalAttribute = "ShopLuckX2TotalSeconds",
	},
	{
		Id = "PiggyX2",
		Scope = "Player",
		Icon = "x2",
		Title = "КОПИЛКА x2",
		Subtitle = "СКЛАДЫВАЕТСЯ С ПОСТОЯННЫМ x3",
		Description = "Удваивает доход бомбы-копилки. Вместе с постоянным x3 общий множитель составит x6.",
		DurationSeconds = 30 * 60,
		DurationLabel = "30 МИН",
		CrystalPrice = 200,
		RobuxPrice = 25,
		ProductId = 3745168502,
		Accent = C.green,
		CardTop = Color3.fromRGB(32, 139, 91),
		CardBottom = Color3.fromRGB(17, 78, 57),
		EndAttribute = "ShopPiggyX2EndAt",
		TotalAttribute = "ShopPiggyX2TotalSeconds",
	},
	{
		Id = "ServerLuckX2",
		Scope = "Server",
		Icon = "S2",
		Title = "УДАЧА СЕРВЕРА x2",
		Subtitle = "ДЛЯ ВСЕХ ИГРОКОВ ЭТОГО СЕРВЕРА",
		Description = "Удваивает удачу всему серверу. В общем объявлении появится ник игрока, запустившего буст.",
		DurationSeconds = 15 * 60,
		DurationLabel = "15 МИН",
		CrystalPrice = 400,
		RobuxPrice = 45,
		ProductId = 3745168669,
		Accent = C.gold,
		CardTop = Color3.fromRGB(155, 105, 34),
		CardBottom = Color3.fromRGB(83, 57, 24),
		EndAttribute = "ShopServerLuckX2EndAt",
		TotalAttribute = "ShopServerLuckX2TotalSeconds",
	},
	{
		Id = "FastSpinPersonal",
		Scope = "Player",
		Icon = "⚡",
		Title = "БЫСТРЫЙ ПРОКРУТ",
		Subtitle = "ЛИЧНО ×2.5 СКОРОСТИ",
		Description = "Ускоряет анимацию прокрута кейсов и машины мутаций в 2.5 раза на 20 минут. Повторная покупка продлевает таймер.",
		DurationSeconds = 20 * 60,
		DurationLabel = "20 МИН",
		CrystalPrice = 180,
		RobuxPrice = 25,
		ProductId = 3746853010,
		Accent = C.ice,
		CardTop = Color3.fromRGB(31, 109, 158),
		CardBottom = Color3.fromRGB(19, 54, 88),
		EndAttribute = "ShopFastSpinEndAt",
		TotalAttribute = "ShopFastSpinTotalSeconds",
	},
	{
		Id = "MutationSurgeX2",
		Scope = "Player",
		Icon = "×2",
		Title = "ВСПЛЕСК МУТАЦИЙ x2",
		Subtitle = "ЛИЧНЫЙ ШАНС МУТАЦИЙ ×2",
		Description = "Удваивает твой личный шанс мутации при открытии кейсов на 15 минут. Складывается с VIP и серверным бустом.",
		DurationSeconds = 15 * 60,
		DurationLabel = "15 МИН",
		CrystalPrice = 250,
		RobuxPrice = 29,
		ProductId = 3746853205,
		Accent = Color3.fromRGB(217, 70, 239),
		CardTop = Color3.fromRGB(118, 42, 136),
		CardBottom = Color3.fromRGB(60, 24, 76),
		EndAttribute = "ShopMutationX2EndAt",
		TotalAttribute = "ShopMutationX2TotalSeconds",
	},
	{
		Id = "UpgradeFocus",
		Scope = "Player",
		Icon = "+10%",
		Title = "ФОКУС АПГРЕЙДА +10%",
		Subtitle = "ЛИЧНЫЙ БОНУС НА 20 МИН",
		Description = "Добавляет +10% бонуса к шансу апгрейда на 20 минут (складывается с «Мастер апгрейда +8%» — итого +18%).",
		DurationSeconds = 20 * 60,
		DurationLabel = "20 МИН",
		CrystalPrice = 300,
		RobuxPrice = 35,
		ProductId = 3746853319,
		Accent = C.purple,
		CardTop = Color3.fromRGB(98, 63, 166),
		CardBottom = Color3.fromRGB(48, 32, 92),
		EndAttribute = "ShopUpgradeFocusEndAt",
		TotalAttribute = "ShopUpgradeFocusTotalSeconds",
	},
	{
		Id = "MegaMutationsServer",
		Scope = "Server",
		Icon = "M×2",
		Title = "МЕГА-МУТАЦИИ СЕРВЕРА x2",
		Subtitle = "ДЛЯ ВСЕХ ИГРОКОВ СЕРВЕРА",
		Description = "Удваивает шанс мутаций всему серверу на 15 минут. Глобальное объявление с твоим ником и строка в левом виджете.",
		DurationSeconds = 15 * 60,
		DurationLabel = "15 МИН",
		CrystalPrice = 450,
		RobuxPrice = 49,
		ProductId = 3746853531,
		Accent = Color3.fromRGB(244, 114, 182),
		CardTop = Color3.fromRGB(146, 44, 98),
		CardBottom = Color3.fromRGB(76, 23, 55),
		EndAttribute = "ShopServerMutX2EndAt",
		TotalAttribute = "ShopServerMutX2TotalSeconds",
	},
}

local BOOST_PRODUCT_TO_ID = {}
for _, boostInfo in ipairs(BOOST_CONFIG) do
	if tonumber(boostInfo.ProductId) and boostInfo.ProductId > 0 then
		BOOST_PRODUCT_TO_ID[boostInfo.ProductId] = boostInfo.Id
	end
end

local CRYSTAL_PACKS = {
	{Amount = 100, ProductId = 3741744769},
	{Amount = 200, ProductId = 3741745078},
	{Amount = 500, ProductId = 3741745328},
	{Amount = 1000, ProductId = 3741745401},
	{Amount = 5000, ProductId = 3741746519},
	{Amount = 10000, ProductId = 3741746567},
}

-- Rects use the already-uploaded transparent WinterShop_SpriteAtlas.png (1024x352).
local WINTER_SPRITES = {
	Icicle_Short = {Offset = {4, 4}, Size = {160, 74}},
	Icicle_Long = {Offset = {182, 4}, Size = {240, 88}},
	Holly_Garland = {Offset = {440, 4}, Size = {169, 63}},
	Santa_Hat = {Offset = {627, 4}, Size = {99, 86}},
	Holly_Bells = {Offset = {744, 4}, Size = {110, 65}},
	Gold_Bell = {Offset = {872, 4}, Size = {66, 86}},
	Christmas_Tree = {Offset = {4, 110}, Size = {73, 92}},
	Snowflakes = {Offset = {95, 110}, Size = {116, 80}},
	Crystal_100 = {Offset = {229, 110}, Size = {75, 90}},
	Crystal_200 = {Offset = {322, 110}, Size = {85, 84}},
	Crystal_500_Gift = {Offset = {425, 110}, Size = {79, 93}},
	Crystal_1000_Chest = {Offset = {522, 110}, Size = {91, 93}},
	Crystal_5000_Chest = {Offset = {631, 110}, Size = {97, 92}},
	Crystal_10000_Gift = {Offset = {746, 110}, Size = {103, 96}},
	Boost_Luck = {Offset = {867, 110}, Size = {84, 102}},
	Boost_PiggyX2 = {Offset = {4, 230}, Size = {86, 103}},
	Boost_ServerS2 = {Offset = {108, 230}, Size = {95, 108}},
}

-- Спрайты нового загруженного атласа веток (512x710), подготовленного из пользовательского листа.
local WINTER_GARLAND_SPRITES = {
	Top = {Offset = {0, 0}, Size = {407, 107}},
	Left = {Offset = {0, 170}, Size = {94, 540}},
	Right = {Offset = {110, 170}, Size = {93, 539}},
}

local CRYSTAL_PACK_SPRITES = {
	[100] = "Crystal_100",
	[200] = "Crystal_200",
	[500] = "Crystal_500_Gift",
	[1000] = "Crystal_1000_Chest",
	[5000] = "Crystal_5000_Chest",
	[10000] = "Crystal_10000_Gift",
}

local BOOST_SPRITES = {
	LuckX2 = "Boost_Luck",
	PiggyX2 = "Boost_PiggyX2",
	ServerLuckX2 = "Boost_ServerS2",
	FastSpinPersonal = "Crystal_200", MutationSurgeX2 = "Crystal_500_Gift",
	UpgradeFocus = "Crystal_10000_Gift", MegaMutationsServer = "Boost_ServerS2",
}

local function corner(obj, radius)
	local x = Instance.new("UICorner")
	x.CornerRadius = UDim.new(0, radius or 12)
	x.Parent = obj
	return x
end

local function stroke(obj, color, thickness, transparency)
	local x = Instance.new("UIStroke")
	x.Color = color or C.border
	x.Thickness = thickness or 1.4
	x.Transparency = transparency or 0.15
	x.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	x.Parent = obj
	return x
end

local function gradient(obj, topColor, bottomColor)
	-- UIGradient multiplies its color by BackgroundColor3; white keeps the chosen colors true.
	obj.BackgroundColor3 = Color3.new(1, 1, 1)
	local g = Instance.new("UIGradient")
	g.Color = ColorSequence.new(topColor, bottomColor)
	g.Rotation = 90
	g.Parent = obj
	return g
end

-- Фиксируем исходный цвет текста, чтобы hover-эффект/другой скрипт не серил надписи.
local function lockTextColor(guiObject, initialColor)
	local lockedColor = initialColor or guiObject.TextColor3
	local applying = false
	local function setColor(color)
		lockedColor = color
		if guiObject.TextColor3 ~= color then
			applying = true
			guiObject.TextColor3 = color
			applying = false
		end
	end
	guiObject:GetPropertyChangedSignal("TextColor3"):Connect(function()
		if applying or guiObject.TextColor3 == lockedColor then return end
		applying = true
		guiObject.TextColor3 = lockedColor
		applying = false
	end)
	return setColor
end

local function bindHover(btn, normalColor, hoverColor)
	btn.AutoButtonColor = false
	btn:SetAttribute("ShopRestingColor", normalColor)
	lockTextColor(btn, btn.TextColor3)
	local scaleObject = btn:FindFirstChild("InteractionScale")
	if not scaleObject then
		scaleObject = Instance.new("UIScale")
		scaleObject.Name = "InteractionScale"
		scaleObject.Scale = 1
		scaleObject.Parent = btn
	end
	local hovering = false
	local backgroundTween
	local function tweenScale(value)
		TweenService:Create(scaleObject, TweenInfo.new(0.11, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Scale = value,
		}):Play()
	end
	local function restingColor()
		if not btn.Active then
			local disabledColor = btn:GetAttribute("ShopDisabledColor")
			if typeof(disabledColor) == "Color3" then
				return disabledColor
			end
		end
		local dynamicColor = btn:GetAttribute("ShopRestingColor")
		return typeof(dynamicColor) == "Color3" and dynamicColor or normalColor
	end
	local function setBackground(color, animate)
		if backgroundTween then
			backgroundTween:Cancel()
			backgroundTween = nil
		end
		if animate then
			backgroundTween = TweenService:Create(btn, TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				BackgroundColor3 = color,
			})
			backgroundTween:Play()
		else
			btn.BackgroundColor3 = color
		end
	end
	btn:GetPropertyChangedSignal("Active"):Connect(function()
		if not btn.Active then
			hovering = false
			tweenScale(1)
		end
		setBackground(restingColor(), false)
	end)
	btn:GetAttributeChangedSignal("ShopDisabledColor"):Connect(function()
		if not btn.Active then setBackground(restingColor(), false) end
	end)
	btn:GetAttributeChangedSignal("ShopRestingColor"):Connect(function()
		if not hovering or not btn.Active then setBackground(restingColor(), false) end
	end)
	btn.MouseEnter:Connect(function()
		if not btn.Active then
			hovering = false
			setBackground(restingColor(), false)
			tweenScale(1)
			return
		end
		hovering = true
		setBackground(hoverColor, true)
		tweenScale(1.025)
	end)
	btn.MouseLeave:Connect(function()
		hovering = false
		setBackground(restingColor(), true)
		tweenScale(1)
	end)
	btn.InputBegan:Connect(function(input)
		if not btn.Active then return end
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			tweenScale(0.965)
		end
	end)
	btn.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			tweenScale(btn.Active and hovering and 1.025 or 1)
		end
	end)
	return function(color)
		normalColor = color
		btn:SetAttribute("ShopRestingColor", color)
		if not hovering or not btn.Active then setBackground(restingColor(), false) end
	end
end

local function make(class, props, parent)
	local x = Instance.new(class)
	for k, v in pairs(props or {}) do x[k] = v end
	x.Parent = parent
	return x
end

local function atlasImage(parent, spriteName, size, position, zIndex)
	local rect = WINTER_SPRITES[spriteName]
	if not WINTER_ATLAS_IMAGE or not rect then return nil end
	return make("ImageLabel", {
		Name = spriteName .. "AtlasSprite",
		Size = size,
		Position = position,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Image = WINTER_ATLAS_IMAGE,
		ImageRectOffset = Vector2.new(rect.Offset[1], rect.Offset[2]),
		ImageRectSize = Vector2.new(rect.Size[1], rect.Size[2]),
		ScaleType = Enum.ScaleType.Fit,
		ZIndex = zIndex or 45,
	}, parent)
end

local function garlandAtlasImage(parent, spriteName, size, position, zIndex)
	local rect = WINTER_GARLAND_SPRITES[spriteName]
	if not WINTER_GARLAND_ATLAS_IMAGE or not rect then return nil end
	return make("ImageLabel", {
		Name = "WinterFrameGarland_" .. spriteName,
		Size = size,
		Position = position,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Image = WINTER_GARLAND_ATLAS_IMAGE,
		ImageRectOffset = Vector2.new(rect.Offset[1], rect.Offset[2]),
		ImageRectSize = Vector2.new(rect.Size[1], rect.Size[2]),
		ScaleType = Enum.ScaleType.Stretch,
		ZIndex = zIndex or 46,
	}, parent)
end

local function text(parent, value, size, pos, fontSize, color, bold, align)
	return make("TextLabel", {
		BackgroundTransparency = 1,
		Size = size,
		Position = pos,
		Font = bold and Enum.Font.GothamBold or Enum.Font.GothamMedium,
		Text = value,
		TextSize = fontSize or 14,
		TextColor3 = color or C.text,
		TextXAlignment = align or Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Center,
		TextWrapped = true,
	}, parent)
end

local function makeButton(parent, value, size, pos, color)
	local b = make("TextButton", {
		Size = size,
		Position = pos,
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		Text = value,
		TextSize = 13,
		TextColor3 = C.text,
		AutoButtonColor = false,
	}, parent)
	corner(b, 9)
	stroke(b, Color3.fromRGB(226, 244, 255), 1, 0.64)
	local sheen = make("Frame", {
		Name = "ButtonSheen",
		Size = UDim2.new(1, -10, 0, 3),
		Position = UDim2.new(0, 5, 0, 3),
		BackgroundColor3 = Color3.fromRGB(255, 255, 255),
		BackgroundTransparency = 0.72,
		BorderSizePixel = 0,
		ZIndex = 50,
	}, b)
	corner(sheen, 2)
	return b
end

-- Snow caps use the actual atlas ice sprites (not circles/dots).
local function addFrostCap(parent, width, zIndex, topOffset, cornerOnly)
	topOffset = topOffset or 0
	local function addSegment(spriteName, size, position, name)
		local image = atlasImage(parent, spriteName, size, position, zIndex)
		if image then
			image.Name = name
			image.ScaleType = Enum.ScaleType.Stretch
			return image
		end
	end
	if WINTER_ATLAS_IMAGE then
		local y = topOffset - 5
		if width >= 800 then
			-- A slim continuous header edge; keep it behind the Santa hat and garland.
			local segmentCount = 5
			local segmentWidth = math.ceil(width / segmentCount)
			for i = 1, segmentCount do
				local x = (i - 1) * segmentWidth
				local image = addSegment("Icicle_Long", UDim2.fromOffset(segmentWidth + 2, 20), UDim2.new(0, x, 0, topOffset - 4), "FrostCapSegment_" .. i)
				if image then image.ImageTransparency = 0.06 end
			end
		elseif width >= 250 and cornerOnly then
			-- Match the reference: two raised, matching snow caps at the upper corners only.
			-- Keep the center and boost medallion clear; omit long vertical side strips.
			local cornerY = topOffset - 10
			local capWidth, capHeight = 96, 35
			local left = addSegment("Icicle_Long", UDim2.fromOffset(capWidth, capHeight), UDim2.new(0, -2, 0, cornerY), "FrostCap_Left")
			local right = addSegment("Icicle_Long", UDim2.fromOffset(capWidth, capHeight), UDim2.new(0, width - capWidth + 2, 0, cornerY), "FrostCap_Right")
			if left then left.ImageTransparency = 0.04 end
			if right then right.ImageTransparency = 0.04 end
		elseif width >= 250 then
			-- Keep the narrow snowy lip on other wide panels.
			local segmentWidth = math.ceil(width / 2)
			for i = 1, 2 do
				local x = i == 1 and 0 or width - segmentWidth
				local image = addSegment("Icicle_Long", UDim2.fromOffset(segmentWidth + 2, 22), UDim2.new(0, x, 0, y), "FrostCapSegment_" .. i)
				if image then image.ImageTransparency = 0.04 end
			end
		else
			-- Small corner drifts leave the crystal icon center unobstructed.
			local capWidth = 58
			local capHeight = 22
			local left = addSegment("Icicle_Short", UDim2.fromOffset(capWidth, capHeight), UDim2.new(0, -2, 0, y), "FrostCap_Left")
			local right = addSegment("Icicle_Short", UDim2.fromOffset(capWidth, capHeight), UDim2.new(0, width - capWidth + 2, 0, y), "FrostCap_Right")
			if left then left.ImageTransparency = 0.04 end
			if right then right.ImageTransparency = 0.04 end
		end
		return
	end
	-- Clean fallback while the atlas image is not configured.
	local cap = make("Frame", {
		Name = "FrostCapFallback",
		Size = UDim2.new(1, -10, 0, 5),
		Position = UDim2.new(0, 5, 0, topOffset),
		BackgroundColor3 = C.ice,
		BackgroundTransparency = 0.08,
		BorderSizePixel = 0,
		ZIndex = zIndex,
	}, parent)
	corner(cap, 3)
end

local function addSnowflakes(parent, positions, zIndex)
	for _, item in ipairs(positions) do
		local size = item[3] or 14
		local flakeWidth = math.max(16, math.floor(size * 2))
		local flakeHeight = math.max(12, math.floor(size * 1.35))
		local transparency = math.clamp((item[4] or 0.55) + 0.14, 0, 0.9)
		local flake = atlasImage(parent, "Snowflakes", UDim2.fromOffset(flakeWidth, flakeHeight), UDim2.new(0, item[1], 0, item[2]), zIndex)
		if flake then
			flake.ImageTransparency = transparency
			flake.Rotation = ((item[1] + item[2]) % 2 == 0) and 0 or 12
		else
			flake = text(parent, "❄", UDim2.fromOffset(flakeWidth, flakeHeight), UDim2.new(0, item[1], 0, item[2]), math.max(8, math.floor(size * 0.75)), C.ice, true, Enum.TextXAlignment.Center)
			flake.TextTransparency = transparency
			flake.ZIndex = zIndex
		end
	end
end

local gui = playerGui:FindFirstChild("UpgradeShopGui")
if gui then gui:Destroy() end
gui = make("ScreenGui", {
	Name = "UpgradeShopGui",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	DisplayOrder = 60,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
}, playerGui)
gui:SetAttribute("ShopUIBuild", "winter-frosted-v12-permanent-matches-boosts")

-- Безопасные зоны (вырез экрана, панель Roblox)
ResponsiveUI.ApplySafeArea(gui)

local rootScale = make("UIScale", {Name = "ResponsiveScale", Scale = 1}, gui)
local function updateRootScale()
	local camera = workspace.CurrentCamera
	if not camera then return end
	local viewport = camera.ViewportSize
	if viewport.X <= 0 or viewport.Y <= 0 then return end
	-- Макет рассчитан на широкое окно; на телефонах масштабируется целиком,
	-- чтобы одновременно помещались покупки кристаллов и ряд временных бустов.
	local BASE_WIDTH = 1020
	local BASE_HEIGHT = 640
	local byW = (viewport.X * 0.96) / BASE_WIDTH
	local byH = (viewport.Y * 0.94) / BASE_HEIGHT
	rootScale.Scale = math.clamp(math.min(byW, byH, 1), 0.30, 1)
end
updateRootScale()
if workspace.CurrentCamera then
	workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(updateRootScale)
end
workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
	if workspace.CurrentCamera then
		updateRootScale()
		workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(updateRootScale)
	end
end)

local openButton = make("TextButton", {
	Name = "ShopSquareButton",
	Size = UDim2.fromOffset(104, 96),
	Position = UDim2.new(1, -124, 0.5, 104),
	BackgroundColor3 = C.headerRed,
	BorderSizePixel = 0,
	Text = "",
	ZIndex = 20,
}, gui)
corner(openButton, 14)
stroke(openButton, C.gold, 1.8, 0.12)
gradient(openButton, Color3.fromRGB(163, 35, 42), Color3.fromRGB(95, 20, 31))
bindHover(openButton, C.headerRed, Color3.fromRGB(185, 48, 54))

local shopIcon = text(openButton, "🎁", UDim2.new(1, 0, 0.44, 0), UDim2.new(0, 0, 0, 8), 24, C.text, true, Enum.TextXAlignment.Center)
shopIcon.Font = Enum.Font.GothamBlack
shopIcon.ZIndex = 21
local shopAtlasIcon = atlasImage(openButton, "Crystal_500_Gift", UDim2.fromOffset(42, 38), UDim2.new(0.5, -21, 0, 4), 22)
if shopAtlasIcon then shopIcon.Visible = false end

local shopCaption = text(openButton, "МАГАЗИН", UDim2.new(1, -8, 0.44, 0), UDim2.new(0, 4, 0.52, 0), 13, C.gold, true, Enum.TextXAlignment.Center)
shopCaption.ZIndex = 21

local shade = make("Frame", {
	Name = "Shade",
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = Color3.fromRGB(4, 6, 11),
	BackgroundTransparency = 1, -- [NO-DIM] затемнение за окном магазина убрано
	BorderSizePixel = 0,
	Active = true,
	Visible = false,
	ZIndex = 40,
}, gui)

local window = make("Frame", {
	Name = "UpgradeWindow",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(1020, 640),
	BackgroundColor3 = C.bg,
	BackgroundTransparency = GLASS,
	BorderSizePixel = 0,
	Active = true,
	Visible = false,
	ClipsDescendants = false,
	ZIndex = 42,
}, gui)
corner(window, 16)
MobileUI.FitWindow(window)
MobileUI.FitTexts(window) -- [MOBILE] только Phone/Tablet (тексты только вниз) -- [MOBILE] только Phone/Tablet (учтён ResponsiveScale предка)
local windowGlowStroke = stroke(window, Color3.fromRGB(67, 185, 255), 5, 0.72)
TweenService:Create(windowGlowStroke, TweenInfo.new(1.8, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {
	Transparency = 0.48,
	Thickness = 6,
}):Play()
stroke(window, C.ice, 2.2, 0.04)
gradient(window, Color3.fromRGB(16, 39, 64), Color3.fromRGB(8, 21, 38))
-- Наше окно уже оформлено ниже: не даём общему UITheme наложить фиолетовую шапку.
window:SetAttribute("UIThemeStyled", true)
window:SetAttribute("ShopSeasonalSkin", "WinterRed")

-- Рамочная гирлянда из одобренного атласа: боковые ветки одинакового размера;
-- левая проходит под красной шапкой по ZIndex, верхняя ветка компактнее. Лесной фон не меняем.
local frameGarlandTop = garlandAtlasImage(window, "Top", UDim2.fromOffset(301, 112), UDim2.new(0, 375, 0, -8), 47)
local frameGarlandLeft = garlandAtlasImage(window, "Left", UDim2.fromOffset(54, 640), UDim2.new(0, -21, 0, 0), 42)
local frameGarlandRight = garlandAtlasImage(window, "Right", UDim2.fromOffset(54, 640), UDim2.new(1, -36, 0, 0), 42)

-- Координаты светящихся капель внутри спрайтов исходного PNG-атласа (локальные пиксели).
-- Подсвечиваем прозрачные ореолы именно этих лампочек, не рисуя круглые UI-точки поверх веток.
local GARLAND_LAMP_REGIONS = {
	Top = {
		{148, 24, 10, 12}, {253, 25, 10, 14}, {296, 32, 13, 12}, {100, 34, 11, 10},
		{372, 41, 13, 10}, {21, 42, 13, 11}, {81, 56, 10, 11}, {315, 56, 10, 12},
		{109, 59, 13, 16}, {282, 63, 15, 14}, {30, 69, 10, 12}, {367, 70, 11, 11},
		{72, 78, 9, 12}, {326, 78, 9, 13}, {198, 79, 10, 14}, {136, 81, 9, 14}, {262, 81, 9, 13},
	},
	Left = {
		{62, 61, 11, 13}, {13, 87, 12, 10}, {39, 97, 7, 13}, {53, 138, 9, 14},
		{51, 166, 11, 15}, {46, 228, 11, 11}, {64, 233, 12, 9}, {14, 312, 13, 10},
		{66, 356, 12, 8}, {18, 411, 10, 8}, {60, 484, 12, 11}, {25, 499, 11, 9},
	},
	Right = {
		{22, 61, 12, 12}, {70, 90, 12, 6}, {49, 96, 13, 13}, {28, 135, 14, 16},
		{32, 166, 12, 15}, {68, 211, 11, 10}, {40, 228, 9, 8}, {18, 232, 11, 9},
		{68, 311, 12, 10}, {65, 410, 12, 8}, {22, 484, 13, 10}, {60, 497, 11, 10},
	},
}

local function pulseGarlandLamp(lampGlow, delaySeconds, duration)
	task.delay(delaySeconds, function()
		if not lampGlow.Parent then return end
		local pulse = TweenInfo.new(duration, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true)
		TweenService:Create(lampGlow, pulse, {ImageTransparency = 0}):Play()
	end)
end

local function animateGarlandLamps(branch, spriteName, phaseOffset)
	local sprite = WINTER_GARLAND_SPRITES[spriteName]
	local lampRegions = GARLAND_LAMP_REGIONS[spriteName]
	if not branch or not sprite or not lampRegions then return end
	local sourceWidth, sourceHeight = sprite.Size[1], sprite.Size[2]
	local drawWidth, drawHeight = branch.Size.X.Offset, branch.Size.Y.Offset
	local shimmerZIndex = branch.ZIndex + (spriteName == "Top" and 1 or 0)
	for i, region in ipairs(lampRegions) do
		local margin = 4
		local cropX = math.max(0, region[1] - margin)
		local cropY = math.max(0, region[2] - margin)
		local cropRight = math.min(sourceWidth, region[1] + region[3] + margin)
		local cropBottom = math.min(sourceHeight, region[2] + region[4] + margin)
		local cropWidth, cropHeight = cropRight - cropX, cropBottom - cropY
		local scaleX, scaleY = drawWidth / sourceWidth, drawHeight / sourceHeight
		local lampGlow = make("ImageLabel", {
			Name = "GarlandLampGlow_" .. spriteName .. "_" .. i,
			Size = UDim2.fromOffset(cropWidth * scaleX, cropHeight * scaleY),
			Position = UDim2.fromOffset(cropX * scaleX, cropY * scaleY),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Image = WINTER_GARLAND_ATLAS_IMAGE,
			ImageRectOffset = Vector2.new(sprite.Offset[1] + cropX, sprite.Offset[2] + cropY),
			ImageRectSize = Vector2.new(cropWidth, cropHeight),
			ImageTransparency = 0.95,
			ScaleType = Enum.ScaleType.Stretch,
			ZIndex = shimmerZIndex,
		}, branch)
		local stagger = (i * 0.19) % 0.9
		local pulseDuration = 0.38 + ((i - 1) % 3) * 0.07
		pulseGarlandLamp(lampGlow, phaseOffset + stagger, pulseDuration)
	end
end
animateGarlandLamps(frameGarlandTop, "Top", 0)
animateGarlandLamps(frameGarlandLeft, "Left", 0.24)
animateGarlandLamps(frameGarlandRight, "Right", 0.49)

local headerBar = make("Frame", {
	Name = "ShopHeader",
	Size = UDim2.new(1, 0, 0, 54),
	Position = UDim2.new(0, 0, 0, 0),
	BackgroundColor3 = C.headerRed,
	BorderSizePixel = 0,
	ClipsDescendants = false,
	ZIndex = 43,
}, window)
corner(headerBar, 16)
stroke(headerBar, C.gold, 1.4, 0.08)
gradient(headerBar, Color3.fromRGB(181, 37, 45), Color3.fromRGB(108, 17, 28))
headerBar:SetAttribute("UIThemeHeaderDark", true)
headerBar:SetAttribute("UIThemeHeaderCorner", 16)

local headerGoldEdge = make("Frame", {
	Name = "HeaderGoldEdge",
	Size = UDim2.new(1, -24, 0, 2),
	Position = UDim2.new(0, 12, 1, -3),
	BackgroundColor3 = C.gold,
	BackgroundTransparency = 0.14,
	BorderSizePixel = 0,
	ZIndex = 44,
}, headerBar)
corner(headerGoldEdge, 2)

local santaHat = text(headerBar, "🎅", UDim2.fromOffset(80, 70), UDim2.new(0, -15, 0, -18), 44, C.text, true, Enum.TextXAlignment.Center)
santaHat.ZIndex = 45
local santaHatAtlas = atlasImage(headerBar, "Santa_Hat", UDim2.fromOffset(80, 70), UDim2.new(0, -15, 0, -18), 45)
if santaHatAtlas then santaHat.Visible = false end
local shopHeader = text(headerBar, "МАГАЗИН", UDim2.new(0, 270, 0, 40), UDim2.new(0, 68, 0, 7), 24, C.text, true)
shopHeader.Font = Enum.Font.GothamBlack
shopHeader.ZIndex = 46

-- Верхняя ветка и все её мерцающие огни берутся из нового отдельного атласа;
-- старый holly-спрайт из общего набора не дублируем поверх рамочной гирлянды.
-- Header snow sits behind the garland, title and balance rather than covering them.
addFrostCap(headerBar, 1020, 44, -2)

-- Подзаголовок находится строго под красной шапкой.
text(window, "КРИСТАЛЛЫ • ВРЕМЕННЫЕ БУСТЫ • ПОСТОЯННЫЕ УЛУЧШЕНИЯ", UDim2.new(0, 620, 0, 20), UDim2.new(0, 25, 0, 57), 10, C.ice, true).ZIndex = 43

local balancePill = make("Frame", {
	Name = "CrystalBalancePill",
	Size = UDim2.fromOffset(190, 36),
	Position = UDim2.new(1, -251, 0, 9),
	BackgroundColor3 = Color3.fromRGB(8, 26, 44),
	BorderSizePixel = 0,
	ZIndex = 45,
}, window)
corner(balancePill, 12)
gradient(balancePill, Color3.fromRGB(103, 50, 86), Color3.fromRGB(46, 23, 61))
local balanceGlowStroke = stroke(balancePill, Color3.fromRGB(255, 202, 107), 4.2, 0.68)
TweenService:Create(balanceGlowStroke, TweenInfo.new(1.65, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {
	Transparency = 0.38,
	Thickness = 5.4,
}):Play()
stroke(balancePill, Color3.fromRGB(255, 228, 167), 1.25, 0.06)

local balanceGemHalo = make("Frame", {
	Name = "CrystalIconHalo",
	Size = UDim2.fromOffset(36, 36),
	Position = UDim2.new(0, -9, 0.5, -18),
	BackgroundColor3 = Color3.fromRGB(62, 168, 231),
	BackgroundTransparency = 0.84,
	BorderSizePixel = 0,
	ZIndex = 46,
}, balancePill)
corner(balanceGemHalo, 18)
local balanceGemHaloStroke = stroke(balanceGemHalo, Color3.fromRGB(202, 244, 255), 1.1, 0.34)
TweenService:Create(balanceGemHalo, TweenInfo.new(1.5, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {
	BackgroundTransparency = 0.68,
}):Play()
TweenService:Create(balanceGemHaloStroke, TweenInfo.new(1.5, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {
	Transparency = 0.16,
	Thickness = 1.45,
}):Play()

local balanceIconFallback = text(balancePill, "💎", UDim2.fromOffset(30, 30), UDim2.new(0, -6, 0.5, -15), 19, C.ice, true, Enum.TextXAlignment.Center)
balanceIconFallback.ZIndex = 47
local balanceAtlasIcon = atlasImage(balancePill, "Crystal_200", UDim2.fromOffset(30, 30), UDim2.new(0, -6, 0.5, -15), 48)
if balanceAtlasIcon then balanceIconFallback.Visible = false end

make("Frame", {
	Name = "BalancePillSheen",
	Size = UDim2.new(1, -22, 0, 1),
	Position = UDim2.new(0, 11, 0, 2),
	BackgroundColor3 = C.ice,
	BackgroundTransparency = 0.64,
	BorderSizePixel = 0,
	ZIndex = 46,
}, balancePill)

local balanceShimmer = make("Frame", {
	Name = "BalanceShimmer",
	Size = UDim2.new(1, -8, 1, -8),
	Position = UDim2.new(0, 4, 0, 4),
	BackgroundColor3 = Color3.new(1, 1, 1),
	BackgroundTransparency = 0,
	BorderSizePixel = 0,
	ZIndex = 47,
}, balancePill)
corner(balanceShimmer, 8)
local balanceShimmerGradient = make("UIGradient", {
	Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.new(1, 1, 1)),
	Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.35, 1),
		NumberSequenceKeypoint.new(0.5, 0.5),
		NumberSequenceKeypoint.new(0.65, 1),
		NumberSequenceKeypoint.new(1, 1),
	}),
	Rotation = 15,
	Offset = Vector2.new(-1, 0),
}, balanceShimmer)
TweenService:Create(balanceShimmerGradient, TweenInfo.new(2.5, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, -1, false), {
	Offset = Vector2.new(1, 0),
}):Play()

local balancePlainText = "КРИСТАЛЛЫ: 0"
local balance = text(balancePill, "", UDim2.new(1, -64, 1, 0), UDim2.new(0, 34, 0, 0), 13, C.text, true, Enum.TextXAlignment.Left)
balance.RichText = true
balance.TextWrapped = false
balance.TextTruncate = Enum.TextTruncate.AtEnd
balance.TextStrokeColor3 = Color3.fromRGB(128, 83, 70)
balance.TextStrokeTransparency = 0.66
balance.ZIndex = 48
TweenService:Create(balance, TweenInfo.new(1.8, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {
	TextStrokeTransparency = 0.5,
}):Play()

-- Подгоняем золотую рамку по ширине текста и оставляем место для выступающего кристалла.
local function fitBalancePill()
	local measured = TextService:GetTextSize(
		balancePlainText,
		balance.TextSize,
		balance.Font,
		Vector2.new(1000, 36)
	)
	local pillWidth = math.clamp(math.ceil(measured.X + 66), 190, 270)
	balancePill.Size = UDim2.fromOffset(pillWidth, 36)
	balancePill.Position = UDim2.new(1, -(pillWidth + 61), 0, 9)
end

local function setBalanceAmount(amountText)
	balancePlainText = "КРИСТАЛЛЫ: " .. amountText
	balance.Text = '<font color="#FFF4E6" size="11"><b>КРИСТАЛЛЫ:</b></font> <font color="#FFFFFF" size="13"><b>' .. amountText .. '</b></font>'
	fitBalancePill()
end
setBalanceAmount("0")

local close = makeButton(window, "", UDim2.fromOffset(42, 42), UDim2.new(1, -55, 0, 6), C.red)
close.Name = "ShopCloseButton"
close.ZIndex = 46
close.TextTransparency = 1
local closeCorner = close:FindFirstChildOfClass("UICorner")
if closeCorner then closeCorner.CornerRadius = UDim.new(1, 0) end
local closeBaseStroke = close:FindFirstChildOfClass("UIStroke")
if closeBaseStroke then
	closeBaseStroke.Color = Color3.fromRGB(255, 233, 193)
	closeBaseStroke.Transparency = 0.18
end
local closeBaseColor = Color3.fromRGB(190, 29, 38)
close.BackgroundColor3 = closeBaseColor
local closeGlowStroke = stroke(close, Color3.fromRGB(255, 105, 91), 3.6, 0.72)
TweenService:Create(closeGlowStroke, TweenInfo.new(1.45, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {
	Transparency = 0.42,
	Thickness = 4.6,
}):Play()
stroke(close, Color3.fromRGB(255, 239, 208), 1.25, 0.04)

local function addCloseXArm(name, rotation)
	local arm = make("Frame", {
		Name = name,
		Size = UDim2.fromOffset(20, 3.5),
		Position = UDim2.new(0.5, -10, 0.5, -1.75),
		BackgroundColor3 = Color3.fromRGB(255, 251, 239),
		BorderSizePixel = 0,
		ZIndex = 52,
	}, close)
	arm.Rotation = rotation
	corner(arm, 2)
	stroke(arm, Color3.fromRGB(255, 255, 255), 0.8, 0.22)
end
addCloseXArm("CloseXArm_Forward", 45)
addCloseXArm("CloseXArm_Back", -45)
bindHover(close, closeBaseColor, Color3.fromRGB(218, 40, 47))

local statusPill = make("Frame", {
	Size = UDim2.new(1, -48, 0, 28),
	Position = UDim2.new(0, 24, 1, -38),
	BackgroundColor3 = Color3.fromRGB(12, 30, 49),
	BorderSizePixel = 0,
	ZIndex = 43,
}, window)
corner(statusPill, 8)
stroke(statusPill, C.border, 1, 0.32)

local status = text(statusPill, "Временные бусты продлеваются при повторной покупке.", UDim2.new(1, -205, 1, 0), UDim2.new(0, 8, 0, 0), 11, C.muted, false)
status.TextTruncate = Enum.TextTruncate.AtEnd
status.ZIndex = 44

local crystalCards = {}
local CRYSTAL_PRODUCT_TO_AMOUNT = {}
local crystalSectionIcon = atlasImage(window, "Crystal_200", UDim2.fromOffset(24, 24), UDim2.new(0, 24, 0, 79), 44)
local crystalSectionText = crystalSectionIcon and "ПОПОЛНЕНИЕ КРИСТАЛЛОВ" or "💎 ПОПОЛНЕНИЕ КРИСТАЛЛОВ"
local crystalSectionX = crystalSectionIcon and 54 or 24
text(window, crystalSectionText, UDim2.new(1, -52, 0, 22), UDim2.new(0, crystalSectionX, 0, 80), 15, C.ice, true).ZIndex = 43

local CRYSTAL_PACK_ICONS = {
	[100] = "💎",
	[200] = "💎💎",
	[500] = "🎁",
	[1000] = "💎📦",
	[5000] = "🎁✨",
	[10000] = "👑🎁",
}

for i, pack in ipairs(CRYSTAL_PACKS) do
	local amount = pack.Amount
	local x = 24 + (i - 1) * 162
	local accent = amount == 10000 and C.gold or C.blue
	local card = make("Frame", {
		Name = "CrystalPack_" .. amount,
		Size = UDim2.fromOffset(150, 124),
		Position = UDim2.new(0, x, 0, 105),
		BackgroundColor3 = amount == 10000 and Color3.fromRGB(57, 48, 28) or C.card,
		BorderSizePixel = 0,
		ZIndex = 43,
	}, window)
	corner(card, 12)
	local cardStrokeThickness = amount == 10000 and 1.8 or 1.3
	local cardStrokeTransparency = amount == 10000 and 0.06 or 0.12
	local cardStroke = stroke(card, accent, cardStrokeThickness, cardStrokeTransparency)
	local hoverGlow = stroke(card, accent, 4.4, 1)
	local packGlow = stroke(card, accent, amount == 10000 and 3.2 or 2.6, 0.72)
	TweenService:Create(packGlow, TweenInfo.new(1.6, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {Transparency = 0.5}):Play()
	gradient(card,
		amount == 10000 and Color3.fromRGB(80, 69, 39) or Color3.fromRGB(35, 72, 104),
		amount == 10000 and Color3.fromRGB(37, 36, 29) or Color3.fromRGB(10, 29, 49))
	local hoverShine = make("Frame", {
		Name = "HoverShine",
		Size = UDim2.new(1, -8, 1, -8),
		Position = UDim2.new(0, 4, 0, 4),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 0,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 44,
	}, card)
	corner(hoverShine, 8)
	local hoverShineGradient = make("UIGradient", {
		Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.new(1, 1, 1)),
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.38, 1),
			NumberSequenceKeypoint.new(0.5, 0.48),
			NumberSequenceKeypoint.new(0.62, 1),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Rotation = 18,
		Offset = Vector2.new(-1, 0),
	}, hoverShine)
	local hoverShineTween
	addFrostCap(card, 150, 44, 0)
	if amount == 10000 then
		local goldGlow = make("Frame", {
			Name = "TopPackHighlight",
			Size = UDim2.new(1, -10, 0, 2),
			Position = UDim2.new(0, 5, 1, -2),
			BackgroundColor3 = C.gold,
			BackgroundTransparency = 0.16,
			BorderSizePixel = 0,
			ZIndex = 44,
		}, card)
		corner(goldGlow, 2)
	end

	local gem = text(card, CRYSTAL_PACK_ICONS[amount] or "💎", UDim2.new(1, -8, 0, 30), UDim2.new(0, 4, 0, 7), 20, accent, true, Enum.TextXAlignment.Center)
	gem.ZIndex = 45
	local packAtlasIcon = atlasImage(card, CRYSTAL_PACK_SPRITES[amount], UDim2.fromOffset(46, 38), UDim2.new(0.5, -23, 0, 14), 46)
	if packAtlasIcon then gem.Visible = false end

	local amountLabel = text(card, tostring(amount), UDim2.new(1, -8, 0, 24), UDim2.new(0, 4, 0, 52), 19, C.text, true, Enum.TextXAlignment.Center)
	amountLabel.Font = Enum.Font.GothamBlack
	amountLabel.ZIndex = 45

	local caption = text(card, "КРИСТАЛЛОВ", UDim2.new(1, -8, 0, 14), UDim2.new(0, 4, 0, 76), 9, C.muted, true, Enum.TextXAlignment.Center)
	caption.ZIndex = 45

	if amount == 5000 then
		local hitBadge = make("Frame", {
			Name = "PopularPackBadge",
			Size = UDim2.fromOffset(38, 16),
			Position = UDim2.new(1, -43, 0, 8),
			BackgroundColor3 = C.red,
			BorderSizePixel = 0,
			ZIndex = 49,
		}, card)
		corner(hitBadge, 6)
		local hitText = text(hitBadge, "ХИТ", UDim2.fromScale(1, 1), UDim2.new(), 8, C.text, true, Enum.TextXAlignment.Center)
		hitText.ZIndex = 50
	end

	local buyColor = amount == 10000 and C.gold or C.blue
	local buy = makeButton(card, "КУПИТЬ", UDim2.new(1, -16, 0, 28), UDim2.new(0, 8, 1, -33), buyColor)
	buy.TextSize = 10
	buy.ZIndex = 46
	bindHover(buy, buyColor, buyColor:Lerp(Color3.new(1, 1, 1), 0.18))

	local cardScale = make("UIScale", {Scale = 1}, card)
	card.MouseEnter:Connect(function()
		if hoverShineTween then hoverShineTween:Cancel() end
		hoverShine.Visible = true
		hoverShineGradient.Offset = Vector2.new(-1, 0)
		hoverShineTween = TweenService:Create(hoverShineGradient, TweenInfo.new(0.85, Enum.EasingStyle.Linear, Enum.EasingDirection.Out), {
			Offset = Vector2.new(1, 0),
		})
		hoverShineTween:Play()
		TweenService:Create(cardScale, TweenInfo.new(0.17, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {Scale = 1.03}):Play()
		TweenService:Create(cardStroke, TweenInfo.new(0.17, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Thickness = 2.1,
			Transparency = 0.03,
		}):Play()
		TweenService:Create(hoverGlow, TweenInfo.new(0.17, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Thickness = 5,
			Transparency = 0.34,
		}):Play()
	end)
	card.MouseLeave:Connect(function()
		if hoverShineTween then
			hoverShineTween:Cancel()
			hoverShineTween = nil
		end
		hoverShine.Visible = false
		TweenService:Create(cardScale, TweenInfo.new(0.17, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {Scale = 1}):Play()
		TweenService:Create(cardStroke, TweenInfo.new(0.17, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Thickness = cardStrokeThickness,
			Transparency = cardStrokeTransparency,
		}):Play()
		TweenService:Create(hoverGlow, TweenInfo.new(0.17, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Thickness = 4.4,
			Transparency = 1,
		}):Play()
	end)

	crystalCards[amount] = {Card = card, Button = buy, ProductId = pack.ProductId}
	CRYSTAL_PRODUCT_TO_AMOUNT[pack.ProductId] = amount
end

local shopSeparator = make("Frame", {
	Name = "ShopSeparator",
	Size = UDim2.new(1, -48, 0, 2),
	Position = UDim2.new(0, 24, 0, 229),
	BackgroundColor3 = C.ice,
	BackgroundTransparency = 0.12,
	BorderSizePixel = 0,
	ZIndex = 43,
}, window)
local separatorGradient = make("UIGradient", {
	Color = ColorSequence.new(C.ice, C.blue),
	Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.5),
		NumberSequenceKeypoint.new(0.5, 0),
		NumberSequenceKeypoint.new(1, 0.5),
	}),
}, shopSeparator)

-- Две категории и короткие страницы внутри каждой: все покупки сохраняются.
shopSeparator.Visible = false
local tabBoost = makeButton(window, "ВРЕМЕННЫЕ БУСТЫ", UDim2.fromOffset(220, 29), UDim2.new(0.5, -295, 0, 232), Color3.fromRGB(23, 65, 65))
local tabPermanent = makeButton(window, "НАВСЕГДА / УЛУЧШЕНИЯ", UDim2.fromOffset(235, 29), UDim2.new(0.5, -68, 0, 232), Color3.fromRGB(15, 37, 54))
local prevPage = makeButton(window, "<", UDim2.fromOffset(34, 29), UDim2.new(0.5, 179, 0, 232), Color3.fromRGB(15, 37, 54))
local nextPage = makeButton(window, ">", UDim2.fromOffset(34, 29), UDim2.new(0.5, 265, 0, 232), Color3.fromRGB(15, 37, 54))
local pageLabel = text(window, "1 / 2", UDim2.fromOffset(48, 29), UDim2.new(0.5, 216, 0, 232), 12, C.gold, true, Enum.TextXAlignment.Center)
pageLabel.ZIndex = 47
for _, button in ipairs({tabBoost, tabPermanent, prevPage, nextPage}) do
	button.ZIndex = 47 button.TextSize = 11
	stroke(button, C.gold, 1, .35)
end
local shopScroll = make("ScrollingFrame", {
	Name = "ShopSectionsScroll",
	Position = UDim2.new(0, 24, 0, 269),
	Size = UDim2.new(1, -48, 1, -315),
	CanvasSize = UDim2.new(0, 0, 0, 770),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	ScrollBarThickness = 3,
	ScrollBarImageColor3 = C.ice,
	ScrollBarImageTransparency = 0.18,
	ScrollingDirection = Enum.ScrollingDirection.Y,
	ElasticBehavior = Enum.ElasticBehavior.WhenScrollable,
	Active = true,
	ZIndex = 43,
}, window)

local boostsHeader = text(shopScroll, "ВРЕМЕННЫЕ БУСТЫ", UDim2.new(0, 300, 0, 25), UDim2.new(0, 4, 0, 3), 15, C.gold, true)
boostsHeader.ZIndex = 44
boostsHeader.Visible = false

local activeBoostPill = make("Frame", {
	Name = "ActiveBoostCounter",
	Size = UDim2.fromOffset(194, 27),
	Position = UDim2.new(1, -204, 0, 2),
	BackgroundColor3 = Color3.fromRGB(13, 47, 43),
	BorderSizePixel = 0,
	ZIndex = 44,
}, shopScroll)
activeBoostPill.Parent = statusPill
activeBoostPill.Size = UDim2.fromOffset(185, 22)
activeBoostPill.Position = UDim2.new(1, -190, 0.5, -11)
activeBoostPill.Visible = true
corner(activeBoostPill, 9)
stroke(activeBoostPill, C.green, 1.1, 0.24)
local activeBoostDot = make("Frame", {
	Size = UDim2.fromOffset(7, 7),
	Position = UDim2.new(0, 10, 0.5, -3),
	BackgroundColor3 = C.green,
	BorderSizePixel = 0,
	ZIndex = 45,
}, activeBoostPill)
corner(activeBoostDot, 4)
local activeBoostDotGlow = stroke(activeBoostDot, C.green, 1.5, 0.1)
local activeBoostCounter = text(activeBoostPill, "АКТИВНЫЕ БУСТЫ: 0", UDim2.new(1, -24, 1, 0), UDim2.new(0, 20, 0, 0), 9, C.green, true, Enum.TextXAlignment.Center)
activeBoostCounter.ZIndex = 45

local boostCards = {}
local BOOST_CARD_WIDTH = 302
local BOOST_CARD_HEIGHT = 153
local BOOST_CARD_Y = 6
local GRID_COLS = 3
local CARD_STEP_X = 317
local CARD_STEP_Y = BOOST_CARD_HEIGHT + 8
local boostRows = math.max(1, math.ceil(#BOOST_CONFIG / GRID_COLS))
local separatorY = BOOST_CARD_Y + boostRows * CARD_STEP_Y + 12
local permanentHeaderY = separatorY + 12
local upgGridStartY = BOOST_CARD_Y
local upgRows = math.max(1, math.ceil(#UPGRADE_VIEW / GRID_COLS))
shopScroll.CanvasSize = UDim2.new(0, 0, 0, upgGridStartY + upgRows * CARD_STEP_Y + 28)

for index, info in ipairs(BOOST_CONFIG) do
	local col = (index - 1) % GRID_COLS
	local row = math.floor((index - 1) / GRID_COLS)
	local x = 6 + col * CARD_STEP_X
	local y = BOOST_CARD_Y + row * CARD_STEP_Y
	local glowFrame = make("Frame", {
		Name = info.Id .. "Glow",
		Size = UDim2.fromOffset(BOOST_CARD_WIDTH + 8, BOOST_CARD_HEIGHT + 8),
		Position = UDim2.new(0, x - 4, 0, y - 4),
		BackgroundColor3 = info.Accent,
		BackgroundTransparency = 0.91,
		BorderSizePixel = 0,
		ZIndex = 43,
	}, shopScroll)
	corner(glowFrame, 18)
	local glowStroke = stroke(glowFrame, info.Accent, 2.5, 0.68)

	local card = make("Frame", {
		Name = info.Id,
		Size = UDim2.fromOffset(BOOST_CARD_WIDTH, BOOST_CARD_HEIGHT),
		Position = UDim2.new(0, x, 0, y),
		BackgroundColor3 = info.CardTop,
		BackgroundTransparency = 0.02,
		BorderSizePixel = 0,
		ZIndex = 44,
	}, shopScroll)
	corner(card, 16)
	local cardStroke = stroke(card, info.Accent, 1.8, 0.16)
	gradient(card, info.CardTop, info.CardBottom)
	addFrostCap(card, BOOST_CARD_WIDTH, 45, 0, true)
	addSnowflakes(card, {{18, 88, 15, 0.58}, {BOOST_CARD_WIDTH - 38, 122, 17, 0.62}, {34, 205, 13, 0.68}}, 45)

	local topGlow = make("Frame", {
		Name = "TopNeonGlow",
		Size = UDim2.new(0.66, 0, 0, 2),
		Position = UDim2.new(0.17, 0, 0, 7),
		BackgroundColor3 = C.ice,
		BackgroundTransparency = 0.3,
		BorderSizePixel = 0,
		ZIndex = 45,
	}, card)
	corner(topGlow, 2)
	local topGlowGradient = Instance.new("UIGradient")
	topGlowGradient.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, info.Accent),
		ColorSequenceKeypoint.new(0.5, Color3.new(1, 1, 1)),
		ColorSequenceKeypoint.new(1, info.Accent),
	})
	topGlowGradient.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.65),
		NumberSequenceKeypoint.new(0.5, 0),
		NumberSequenceKeypoint.new(1, 0.65),
	})
	topGlowGradient.Parent = topGlow
	if info.Id == "ServerLuckX2" or info.Id == "MegaMutationsServer" then
		topGlowGradient.Offset = Vector2.new(-1, 0)
		TweenService:Create(topGlowGradient, TweenInfo.new(3.2, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, -1), {
			Offset = Vector2.new(1, 0),
		}):Play()
	end

	local durationBadge = make("Frame", {
		Name = "DurationBadge",
		Size = UDim2.fromOffset(66, 22),
		Position = UDim2.new(1, -78, 0, 10),
		BackgroundColor3 = info.Accent,
		BackgroundTransparency = 0.84,
		BorderSizePixel = 0,
		ZIndex = 49,
	}, card)
	corner(durationBadge, 8)
	stroke(durationBadge, info.Accent, 1, 0.35)
	local durationText = text(durationBadge, info.DurationLabel, UDim2.fromScale(1, 1), UDim2.new(), 9, info.Accent, true, Enum.TextXAlignment.Center)
	durationText.ZIndex = 50

	local medallion = make("Frame", {
		Name = "IconMedallion",
		Size = UDim2.fromOffset(52, 52),
		Position = UDim2.new(0.5, -26, 0, 18),
		BackgroundColor3 = info.Accent,
		BackgroundTransparency = 0.83,
		BorderSizePixel = 0,
		ZIndex = 45,
	}, card)
	corner(medallion, 27)
	stroke(medallion, info.Accent, 1.4, 0.2)
	local halo = stroke(medallion, info.Accent, 4, .76)
	local shine = make("Frame", {Size=UDim2.fromOffset(27, 6), Position=UDim2.fromOffset(9, 5), BackgroundColor3=Color3.new(1,1,1), BackgroundTransparency=.68, BorderSizePixel=0, ZIndex=46}, medallion)
	corner(shine, 6)
	gradient(medallion, Color3.fromRGB(48, 55, 77), Color3.fromRGB(17, 26, 42))
	local medallionText = text(medallion, info.Icon, UDim2.fromScale(1, 1), UDim2.new(), (#tostring(info.Icon) >= 3) and 12 or 20, info.Accent, true, Enum.TextXAlignment.Center)
	medallionText.Font = Enum.Font.GothamBlack
	medallionText.ZIndex = 46
	local boostSpriteName = BOOST_SPRITES[info.Id]
	local boostAtlasIcon = boostSpriteName and atlasImage(medallion, boostSpriteName, UDim2.fromOffset(46, 46), UDim2.new(0.5, -23, 0.5, -23), 47) or nil
	if boostAtlasIcon then medallionText.Visible = false end

	local title = text(card, info.Title, UDim2.new(1, -18, 0, 25), UDim2.new(0, 9, 0, 72), (info.Id == "ServerLuckX2" or info.Id == "MegaMutationsServer" or info.Id == "UpgradeFocus" or info.Id == "MutationSurgeX2") and 12 or 14, C.text, true, Enum.TextXAlignment.Center)
	title.Font = Enum.Font.GothamBlack
	title.ZIndex = 46
	local subtitle = text(card, info.Subtitle, UDim2.new(1, -18, 0, 22), UDim2.new(0, 9, 0, 98), 9, info.Accent, true, Enum.TextXAlignment.Center)
	subtitle.ZIndex = 46
	local description = text(card, info.Description, UDim2.new(1, -24, 0, 47), UDim2.new(0, 12, 0, 123), 10, Color3.fromRGB(229, 236, 241), false, Enum.TextXAlignment.Center)
	description.TextYAlignment = Enum.TextYAlignment.Top
	description.ZIndex = 46

	local idleLabel = text(card, "ГОТОВ К ПОКУПКЕ", UDim2.new(1, -24, 0, 20), UDim2.new(0, 12, 0, 174), 9, Color3.fromRGB(248, 239, 217), true, Enum.TextXAlignment.Center)
	idleLabel.ZIndex = 46
	local activeLabel = text(card, "АКТИВЕН", UDim2.new(0.55, -12, 0, 20), UDim2.new(0, 12, 0, 174), 9, info.Accent, true)
	activeLabel.Visible = false
	activeLabel.ZIndex = 46
	local timerLabel = text(card, "15:00", UDim2.new(0.45, -12, 0, 20), UDim2.new(0.55, 0, 0, 174), 13, C.text, true, Enum.TextXAlignment.Right)
	timerLabel.Visible = false
	timerLabel.ZIndex = 46

	local progressBack = make("Frame", {
		Name = "TimerProgressBack",
		Size = UDim2.new(1, -24, 0, 6),
		Position = UDim2.new(0, 12, 0, 198),
		BackgroundColor3 = Color3.fromRGB(9, 14, 24),
		BackgroundTransparency = 0.08,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 46,
	}, card)
	corner(progressBack, 4)
	local progressFill = make("Frame", {
		Name = "TimerProgressFill",
		Size = UDim2.new(1, 0, 1, 0),
		BackgroundColor3 = info.Accent,
		BorderSizePixel = 0,
		ZIndex = 47,
	}, progressBack)
	corner(progressFill, 4)
	local progressGradient = make("UIGradient", {
		Color = ColorSequence.new(info.Accent, Color3.new(1, 1, 1)),
	}, progressFill)

	local crystalButton = makeButton(card, "◆ " .. tostring(info.CrystalPrice) .. " КРИСТАЛЛОВ", UDim2.new(1, -24, 0, 34), UDim2.new(0, 12, 1, -76), C.green)
	crystalButton.TextSize = 10
	crystalButton.ZIndex = 48
	bindHover(crystalButton, C.green, Color3.fromRGB(91, 231, 151))
	local robuxButton = makeButton(card, "КУПИТЬ ЗА " .. tostring(info.RobuxPrice) .. " ROBUX", UDim2.new(1, -24, 0, 34), UDim2.new(0, 12, 1, -38), C.red)
	robuxButton.TextSize = 10
	robuxButton.ZIndex = 48
	bindHover(robuxButton, C.red, Color3.fromRGB(235, 70, 76))

	local cardScale = make("UIScale", {Scale = 1}, card)
	card.MouseEnter:Connect(function()
		TweenService:Create(cardScale, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {Scale = 1.015}):Play()
		TweenService:Create(cardStroke, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {Thickness = 2, Transparency = 0.06}):Play()
	end)
	card.MouseLeave:Connect(function()
		TweenService:Create(cardScale, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {Scale = 1}):Play()
		TweenService:Create(cardStroke, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {Thickness = 1.5, Transparency = 0.2}):Play()
	end)

	-- Компактная горизонтальная композиция без наложения описания и кнопок.
	medallion.Position = UDim2.fromOffset(9, 8)
	durationBadge.Position = UDim2.new(1,-73,0,5) durationBadge.Size = UDim2.fromOffset(66,18)
	title.Position = UDim2.fromOffset(65, 17) title.Size = UDim2.new(1,-140,0,24) title.TextSize = 11
	subtitle.Position = UDim2.fromOffset(65, 40) subtitle.Size = UDim2.new(1,-72,0,16) subtitle.TextSize = 9
	description.Position = UDim2.fromOffset(9, 61) description.Size = UDim2.new(1,-18,0,34) description.TextSize = 9 description.TextScaled = true
	make("UITextSizeConstraint", {MinTextSize=7, MaxTextSize=9}, description)
	idleLabel.Position = UDim2.fromOffset(9, 94) idleLabel.Size = UDim2.new(1,-18,0,14)
	activeLabel.Position = UDim2.fromOffset(9, 94) activeLabel.Size = UDim2.new(.55,-9,0,14)
	timerLabel.Position = UDim2.new(.55,0,0,94) timerLabel.Size = UDim2.new(.45,-9,0,14) timerLabel.TextSize=10
	progressBack.Position=UDim2.fromOffset(9,108) progressBack.Size=UDim2.new(1,-18,0,3)
	crystalButton.Position=UDim2.fromOffset(9,113) crystalButton.Size=UDim2.new(1,-18,0,17) crystalButton.TextSize=9
	robuxButton.Position=UDim2.fromOffset(9,133) robuxButton.Size=UDim2.new(1,-18,0,17) robuxButton.TextSize=9
	topGlow.Visible = false
	boostCards[info.Id] = {
		Index = index,
		Card = card,
		Info = info,
		Stroke = cardStroke,
		Glow = glowFrame,
		GlowStroke = glowStroke,
		Idle = idleLabel,
		ActiveLabel = activeLabel,
		Timer = timerLabel,
		ProgressBack = progressBack,
		ProgressFill = progressFill,
		Crystal = crystalButton,
		Robux = robuxButton,
		IsActive = false,
		PulseTween = nil,
	}
end

local permanentSeparator = make("Frame", {
	Name = "PermanentUpgradeSeparator",
	Size = UDim2.new(1, -16, 0, 1),
	Position = UDim2.new(0, 4, 0, separatorY),
	BackgroundColor3 = C.ice,
	BackgroundTransparency = 0.42,
	BorderSizePixel = 0,
	ZIndex = 44,
}, shopScroll)

permanentSeparator.Visible = false
local permanentHeader = text(shopScroll, "ПОСТОЯННЫЕ УЛУЧШЕНИЯ", UDim2.new(1, -20, 0, 24), UDim2.new(0, 4, 0, permanentHeaderY), 15, C.gold, true)
permanentHeader.ZIndex = 44
permanentHeader.Visible = false

local cards = {}

for index, info in ipairs(UPGRADE_VIEW) do
	local col = (index - 1) % GRID_COLS
	local row = math.floor((index - 1) / GRID_COLS)
	local x = 6 + col * CARD_STEP_X
	local y = upgGridStartY + row * CARD_STEP_Y
	local surfaceTop = info.SurfaceTop or info.Accent:Lerp(C.bg, 0.68)
	local surfaceBottom = info.SurfaceBottom or Color3.fromRGB(17, 31, 49)
	local cardGlow = make("Frame", {
		Name = info.Id .. "Glow",
		Size = UDim2.fromOffset(BOOST_CARD_WIDTH + 8, BOOST_CARD_HEIGHT + 8),
		Position = UDim2.new(0, x - 4, 0, y - 4),
		BackgroundColor3 = info.Accent,
		BackgroundTransparency = 0.91,
		BorderSizePixel = 0,
		ZIndex = 43,
	}, shopScroll)
	corner(cardGlow, 18)
	stroke(cardGlow, info.Accent, 2.5, 0.68)

	local card = make("Frame", {
		Name = info.Id,
		Size = UDim2.fromOffset(BOOST_CARD_WIDTH, BOOST_CARD_HEIGHT),
		Position = UDim2.new(0, x, 0, y),
		BackgroundColor3 = surfaceTop,
		BackgroundTransparency = 0.02,
		BorderSizePixel = 0,
		ZIndex = 44,
	}, shopScroll)
	corner(card, 16)
	local cardStroke = stroke(card, info.Accent, 1.8, 0.16)
	gradient(card, surfaceTop, surfaceBottom)
	addFrostCap(card, BOOST_CARD_WIDTH, 45, 0, true)
	addSnowflakes(card, {{18, 88, 15, 0.58}, {BOOST_CARD_WIDTH - 38, 122, 17, 0.62}, {34, 205, 13, 0.68}}, 45)

	local topGlow = make("Frame", {
		Name = "TopNeonGlow",
		Size = UDim2.new(0.66, 0, 0, 2),
		Position = UDim2.new(0.17, 0, 0, 7),
		BackgroundColor3 = C.ice,
		BackgroundTransparency = 0.3,
		BorderSizePixel = 0,
		ZIndex = 45,
	}, card)
	corner(topGlow, 2)
	make("UIGradient", {
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, info.Accent),
			ColorSequenceKeypoint.new(0.5, Color3.new(1, 1, 1)),
			ColorSequenceKeypoint.new(1, info.Accent),
		}),
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.65),
			NumberSequenceKeypoint.new(0.5, 0),
			NumberSequenceKeypoint.new(1, 0.65),
		}),
	}, topGlow)

	local iconMedallion = make("Frame", {
		Name = "IconMedallion",
		Size = UDim2.fromOffset(52, 52),
		Position = UDim2.new(0.5, -26, 0, 18),
		BackgroundColor3 = info.Accent,
		BackgroundTransparency = 0.82,
		BorderSizePixel = 0,
		ZIndex = 45,
	}, card)
	corner(iconMedallion, 27)
	stroke(iconMedallion, info.Accent, 1.4, 0.2)
	stroke(iconMedallion, info.Accent, 4, .76)
	local shine = make("Frame", {Size=UDim2.fromOffset(27, 6), Position=UDim2.fromOffset(9, 5), BackgroundColor3=Color3.new(1,1,1), BackgroundTransparency=.68, BorderSizePixel=0, ZIndex=46}, iconMedallion)
	corner(shine, 6)
	gradient(iconMedallion, Color3.fromRGB(48, 55, 77), Color3.fromRGB(17, 26, 42))
	local iconSprite = UPGRADE_ICON_SPRITES[info.Id]
	if UPGRADE_ICON_ATLAS_IMAGE and iconSprite then
		make("ImageLabel", {
			Name = "UpgradeIcon",
			Size = UDim2.new(1, -6, 1, -6),
			Position = UDim2.new(0, 3, 0, 3),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Image = UPGRADE_ICON_ATLAS_IMAGE,
			ImageRectOffset = iconSprite.Offset,
			ImageRectSize = iconSprite.Size,
			ScaleType = Enum.ScaleType.Fit,
			ImageColor3 = Color3.new(1, 1, 1),
			ZIndex = 46,
		}, iconMedallion)
	else
		local fallbackSprites = {VIP="Crystal_10000_Gift", TurboSpin="Crystal_200", BottomlessInv="Crystal_1000_Chest", SmartAutoSell="Boost_PiggyX2", UpgradeMaster="Crystal_500_Gift", MultiOpenPlus2="Crystal_5000_Chest"}
		atlasImage(iconMedallion, fallbackSprites[info.Id] or "Crystal_200", UDim2.fromOffset(46, 46), UDim2.new(.5,-23,.5,-23), 47)
	end

	local ownedBadge = make("Frame", {
		Name = "OwnedBadge",
		Size = UDim2.fromOffset(88, 19),
		Position = UDim2.new(1, -100, 0, 10),
		BackgroundColor3 = Color3.fromRGB(10, 53, 40),
		BackgroundTransparency = 0.08,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 48,
	}, card)
	corner(ownedBadge, 10)
	stroke(ownedBadge, Color3.fromRGB(72, 226, 151), 1, 0.32)
	local ownedBadgeText = text(ownedBadge, "✓ КУПЛЕНО", UDim2.fromScale(1, 1), UDim2.new(), 9, C.green, true, Enum.TextXAlignment.Center)
	ownedBadgeText.ZIndex = 49

	local title = text(card, info.Title, UDim2.new(1, -18, 0, 25), UDim2.new(0, 9, 0, 72), (#tostring(info.Title) >= 16) and 12 or 14, C.text, true, Enum.TextXAlignment.Center)
	title.Font = Enum.Font.GothamBlack
	title.ZIndex = 46
	local setTitleColor = lockTextColor(title, C.text)

	local sub = text(card, info.Subtitle, UDim2.new(1, -18, 0, 22), UDim2.new(0, 9, 0, 98), 9, info.Accent, true, Enum.TextXAlignment.Center)
	sub.ZIndex = 46
	lockTextColor(sub, info.Accent)

	local descriptionColor = Color3.fromRGB(229, 236, 241)
	local desc = text(card, info.Description, UDim2.new(1, -24, 0, 47), UDim2.new(0, 12, 0, 123), 10, descriptionColor, false, Enum.TextXAlignment.Center)
	desc.TextYAlignment = Enum.TextYAlignment.Top
	desc.ZIndex = 46
	lockTextColor(desc, descriptionColor)

	local crystal = makeButton(card, "ЗАГРУЗКА...", UDim2.new(1, -24, 0, 34), UDim2.new(0, 12, 1, -76), C.card2)
	crystal.TextSize = 10
	crystal.ZIndex = 48
	local setCrystalRestingColor = bindHover(crystal, C.card2, Color3.fromRGB(91, 231, 151))

	local robux = makeButton(card, "ЗАГРУЗКА...", UDim2.new(1, -24, 0, 34), UDim2.new(0, 12, 1, -38), C.card2)
	robux.TextSize = 10
	robux.ZIndex = 48
	local setRobuxRestingColor = bindHover(robux, C.card2, Color3.fromRGB(235, 70, 76))

	local cardScale = make("UIScale", {Scale = 1}, card)
	card.MouseEnter:Connect(function()
		TweenService:Create(cardScale, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {Scale = 1.015}):Play()
		TweenService:Create(cardStroke, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {Thickness = 2, Transparency = 0.06}):Play()
	end)
	card.MouseLeave:Connect(function()
		TweenService:Create(cardScale, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {Scale = 1}):Play()
		TweenService:Create(cardStroke, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {Thickness = 1.5, Transparency = 0.2}):Play()
	end)

	iconMedallion.Position = UDim2.fromOffset(9, 8)
	ownedBadge.Position=UDim2.new(1,-95,0,5) ownedBadge.Size=UDim2.fromOffset(88,18)
	title.Position=UDim2.fromOffset(65,17) title.Size=UDim2.new(1,-140,0,24) title.TextSize=11
	sub.Position=UDim2.fromOffset(65,40) sub.Size=UDim2.new(1,-72,0,16) sub.TextSize=9
	desc.Position=UDim2.fromOffset(9,61) desc.Size=UDim2.new(1,-18,0,45) desc.TextSize=9 desc.TextScaled=true
	make("UITextSizeConstraint", {MinTextSize=7, MaxTextSize=9}, desc)
	crystal.Position=UDim2.fromOffset(9,113) crystal.Size=UDim2.new(1,-18,0,17) crystal.TextSize=9
	robux.Position=UDim2.fromOffset(9,133) robux.Size=UDim2.new(1,-18,0,17) robux.TextSize=9
	topGlow.Visible=false
	cards[info.Id] = {
		Index = index, Glow = cardGlow,
		Card = card,
		Crystal = crystal,
		Robux = robux,
		Title = title,
		OwnedBadge = ownedBadge,
		SetTitleColor = setTitleColor,
		SetCrystalRestingColor = setCrystalRestingColor,
		SetRobuxRestingColor = setRobuxRestingColor,
		Info = info,
	}
end

-- По шесть карточек на экран; оставшиеся доступны стрелками, без длинного скролла.
local currentCategory, currentPage = "boost", 1
local PAGE_SIZE = 6
local function showShopPage()
	local list = currentCategory == "boost" and BOOST_CONFIG or UPGRADE_VIEW
	local pages = math.max(1, math.ceil(#list / PAGE_SIZE))
	currentPage = math.clamp(currentPage, 1, pages)
	pageLabel.Text = tostring(currentPage) .. " / " .. tostring(pages)
	prevPage.Visible = pages > 1
	nextPage.Visible = pages > 1
	prevPage.TextTransparency = currentPage == 1 and .55 or 0
	nextPage.TextTransparency = currentPage == pages and .55 or 0
	TweenService:Create(tabBoost, TweenInfo.new(.16), {BackgroundColor3=currentCategory == "boost" and Color3.fromRGB(27,80,69) or Color3.fromRGB(15,37,54)}):Play()
	TweenService:Create(tabPermanent, TweenInfo.new(.16), {BackgroundColor3=currentCategory == "permanent" and Color3.fromRGB(27,80,69) or Color3.fromRGB(15,37,54)}):Play()
	for category, entries in pairs({boost=boostCards, permanent=cards}) do
		for _, ui in pairs(entries) do
			local offset = ui.Index - (currentPage-1)*PAGE_SIZE - 1
			local visible = category == currentCategory and offset >= 0 and offset < PAGE_SIZE
			ui.Card.Visible = visible ui.Glow.Visible = visible
			if visible then
				local x=6+(offset%GRID_COLS)*CARD_STEP_X
				local y=BOOST_CARD_Y+math.floor(offset/GRID_COLS)*CARD_STEP_Y
				ui.Card.Position=UDim2.fromOffset(x,y)
				ui.Glow.Position=UDim2.fromOffset(x-4,y-4)
			end
		end
	end
	shopScroll.CanvasPosition = Vector2.new(0,0)
	shopScroll.CanvasSize = UDim2.new(0,0,0,0)
	shopScroll.ScrollingEnabled = false
end
tabBoost.Activated:Connect(function() currentCategory="boost" currentPage=1 showShopPage() end)
tabPermanent.Activated:Connect(function() currentCategory="permanent" currentPage=1 showShopPage() end)
prevPage.Activated:Connect(function() currentPage-=1 showShopPage() end)
nextPage.Activated:Connect(function() currentPage+=1 showShopPage() end)
showShopPage()

local state = nil
local busy = false
local productPromptBusy = false
local passPriceCache = {}
local passPriceLoading = {}

local function formatBoostTime(seconds)
	local total = math.max(0, math.ceil(tonumber(seconds) or 0))
	local minutes = math.floor(total / 60)
	local secs = total % 60
	return string.format("%02d:%02d", minutes, secs)
end

local function getBoostEndAt(info)
	local owner = info.Scope == "Server" and ReplicatedStorage or player
	return tonumber(owner:GetAttribute(info.EndAttribute)) or 0
end

local function getBoostTotalSeconds(info)
	local owner = info.Scope == "Server" and ReplicatedStorage or player
	return math.max(tonumber(owner:GetAttribute(info.TotalAttribute)) or 0, info.DurationSeconds)
end

local function setBoostCardActive(ui, active)
	if ui.IsActive == active then return end
	ui.IsActive = active
	if active then
		TweenService:Create(ui.Stroke, TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Thickness = 2.3,
			Transparency = 0.025,
		}):Play()
		TweenService:Create(ui.Glow, TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			BackgroundTransparency = 0.79,
		}):Play()
		TweenService:Create(ui.GlowStroke, TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Thickness = 3.2,
			Transparency = 0.3,
		}):Play()
		ui.PulseTween = TweenService:Create(ui.Glow, TweenInfo.new(1.05, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {
			BackgroundTransparency = 0.9,
		})
		ui.PulseTween:Play()
	else
		if ui.PulseTween then
			ui.PulseTween:Cancel()
			ui.PulseTween = nil
		end
		TweenService:Create(ui.Stroke, TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Thickness = 1.8,
			Transparency = 0.16,
		}):Play()
		TweenService:Create(ui.Glow, TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			BackgroundTransparency = 0.91,
		}):Play()
		TweenService:Create(ui.GlowStroke, TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Thickness = 2.5,
			Transparency = 0.68,
		}):Play()
	end
end

local function updateBoostDisplays()
	local activeCount = 0
	local now = workspace:GetServerTimeNow()
	for _, info in ipairs(BOOST_CONFIG) do
		local ui = boostCards[info.Id]
		if ui then
			local endAt = getBoostEndAt(info)
			local remaining = endAt > 0 and math.max(0, math.ceil(endAt - now)) or 0
			local active = remaining > 0
			if active then activeCount += 1 end
			setBoostCardActive(ui, active)
			ui.Idle.Visible = not active
			ui.ActiveLabel.Visible = active
			ui.Timer.Visible = active
			ui.ProgressBack.Visible = active
			if active then
				ui.Timer.Text = formatBoostTime(remaining)
				local total = getBoostTotalSeconds(info)
				ui.ProgressFill.Size = UDim2.new(math.clamp(remaining / math.max(1, total), 0, 1), 0, 1, 0)
				ui.Crystal.Text = "ПРОДЛИТЬ • ◆ " .. tostring(info.CrystalPrice) .. " КРИСТАЛЛОВ"
				ui.Robux.Text = "ПРОДЛИТЬ ЗА " .. tostring(info.RobuxPrice) .. " ROBUX"
			else
				ui.Crystal.Text = "◆ " .. tostring(info.CrystalPrice) .. " КРИСТАЛЛОВ"
				ui.Robux.Text = "КУПИТЬ ЗА " .. tostring(info.RobuxPrice) .. " ROBUX"
			end
		end
	end
	activeBoostCounter.Text = "АКТИВНЫЕ БУСТЫ: " .. tostring(activeCount)
	activeBoostCounter.TextColor3 = activeCount > 0 and C.green or C.muted
	activeBoostDot.BackgroundColor3 = activeCount > 0 and C.green or C.muted
	activeBoostDotGlow.Color = activeCount > 0 and C.green or C.muted
end

local function call(action, id)
	local ok, result = pcall(function() return request:InvokeServer(action, id) end)
	if not ok or typeof(result) ~= "table" then
		status.Text = "Не удалось связаться с магазином. Попробуй ещё раз."
		status.TextColor3 = C.red
		warn("[SHOP INVOKE ERROR]", action, id, tostring(result))
		return nil
	end
	if result.Message and result.Message ~= "" then
		status.Text = result.Message
		status.TextColor3 = result.Success and C.green or C.red
	end
	return result
end

local function getBattlePassProExpiresAt()
	local attrExp = tonumber(player:GetAttribute("BattlePassProExpiresAt")) or 0
	local snapExp = (state and state.Upgrades and state.Upgrades.BattlePassPro and tonumber(state.Upgrades.BattlePassPro.ExpiresAt)) or 0
	return math.max(attrExp, snapExp)
end

local function formatShortDuration(sec)
	sec = math.max(0, math.floor(tonumber(sec) or 0))
	local d = math.floor(sec / 86400)
	local h = math.floor((sec % 86400) / 3600)
	local m = math.floor((sec % 3600) / 60)
	if d > 0 then
		return string.format("%dд %02dч", d, h)
	elseif h > 0 then
		return string.format("%dч %02dм", h, m)
	else
		return string.format("%dм %02dс", m, sec % 60)
	end
end

local function isUpgradeOwned(id)
	if id == "BattlePassPro" then
		return getBattlePassProExpiresAt() > workspace:GetServerTimeNow()
	end
	if player:GetAttribute("UpgradeOwned_" .. tostring(id)) == true then
		return true
	end
	local data = state and state.Upgrades and state.Upgrades[id]
	return (data and data.Owned == true) or false
end

local function applySnapshot(newState)
	if typeof(newState) ~= "table" or not newState.Upgrades then return end
	if state and state.Upgrades then
		for id, prevData in pairs(state.Upgrades) do
			if id ~= "BattlePassPro" and prevData and prevData.Owned == true and newState.Upgrades[id] then
				newState.Upgrades[id].Owned = true
			end
		end
	end
	for id in pairs(GAMEPASS_IDS) do
		if id ~= "BattlePassPro" and newState.Upgrades[id] and player:GetAttribute("UpgradeOwned_" .. id) == true then
			newState.Upgrades[id].Owned = true
		end
	end
	state = newState
end

local function setButtonInteractable(btn, enabled)
	btn.Active = enabled
	pcall(function()
		btn.Interactable = enabled
	end)
end

local function render()
	if not state then return end
	local crystalCount = math.max(0, math.floor(tonumber(state.Crystals) or 0))
	local crystalCountText = tostring(crystalCount):reverse():gsub("(%d%d%d)", "%1 "):reverse():gsub("^ ", "")
	setBalanceAmount(crystalCountText)
	for id, ui in pairs(cards) do
		local data = state.Upgrades and state.Upgrades[id]
		local owned = isUpgradeOwned(id)
		local cost = data and tonumber(data.CrystalPrice) or 0
		local isTimedProduct = (ui.Info.IsTimedProduct == true)
		local productId = (data and tonumber(data.ProductId) and tonumber(data.ProductId) > 0) and tonumber(data.ProductId) or (isTimedProduct and BATTLE_PASS_PRODUCT_ID or 0)
		local passId = isTimedProduct and 0 or ((data and tonumber(data.GamePassId) and tonumber(data.GamePassId) > 0) and tonumber(data.GamePassId) or (GAMEPASS_IDS[id] or 0))
		local robuxPrice = passPriceCache[id]

		if owned then
			ui.Title.Text = ui.Info.Title
			ui.SetTitleColor(C.text)
			ui.OwnedBadge.Visible = true
			if isTimedProduct then
				local leftSec = math.max(0, getBattlePassProExpiresAt() - workspace:GetServerTimeNow())
				ui.Crystal.Text = "✓ АКТИВЕН: " .. formatShortDuration(leftSec)
				ui.SetCrystalRestingColor(C.green)
				ui.Crystal:SetAttribute("ShopDisabledColor", C.green)
				setButtonInteractable(ui.Crystal, false)
				ui.Crystal.BackgroundColor3 = C.green
				ui.Robux.Text = "ДО КОНЦА: " .. formatShortDuration(leftSec)
				ui.SetRobuxRestingColor(C.card2)
				ui.Robux:SetAttribute("ShopDisabledColor", C.card2)
				setButtonInteractable(ui.Robux, false)
				ui.Robux.BackgroundColor3 = C.card2
			else
				ui.Crystal.Text = "✓ УЖЕ КУПЛЕНО"
				ui.SetCrystalRestingColor(C.green)
				ui.Crystal:SetAttribute("ShopDisabledColor", C.green)
				setButtonInteractable(ui.Crystal, false)
				ui.Crystal.BackgroundColor3 = C.green
				ui.Robux.Text = "✓ НАВСЕГДА ТВОЁ"
				ui.SetRobuxRestingColor(C.card2)
				ui.Robux:SetAttribute("ShopDisabledColor", C.card2)
				setButtonInteractable(ui.Robux, false)
				ui.Robux.BackgroundColor3 = C.card2
			end
		else
			ui.OwnedBadge.Visible = false
			ui.Title.Text = ui.Info.Title
			ui.SetTitleColor(C.text)
			if ui.Info.RobuxOnly then
				ui.Crystal.Text = "ТОЛЬКО ЗА ROBUX"
				ui.SetCrystalRestingColor(C.card2)
				ui.Crystal:SetAttribute("ShopDisabledColor", C.card2)
				setButtonInteractable(ui.Crystal, false)
				ui.Crystal.BackgroundColor3 = C.card2
			else
				ui.Crystal.Text = "♦ " .. tostring(cost) .. " КРИСТАЛЛОВ"
				ui.SetCrystalRestingColor(C.green)
				ui.Crystal:SetAttribute("ShopDisabledColor", C.green)
				setButtonInteractable(ui.Crystal, true)
				ui.Crystal.BackgroundColor3 = C.green
			end

			local activeId = isTimedProduct and productId or passId
			if activeId > 0 then
				local displayPrice = (typeof(robuxPrice) == "number" and robuxPrice > 0) and robuxPrice or ui.Info.RobuxPrice
				local suffix = isTimedProduct and (" (" .. tostring(BATTLE_PASS_DURATION_DAYS) .. " ДН.)") or ""
				if typeof(displayPrice) == "number" and displayPrice > 0 then
					ui.Robux.Text = "КУПИТЬ ЗА " .. tostring(displayPrice) .. " ROBUX" .. suffix
				elseif robuxPrice == false then
					ui.Robux.Text = "КУПИТЬ ЗА ROBUX" .. suffix
				else
					ui.Robux.Text = "ЗАГРУЖАЕМ ЦЕНУ..."
				end
				ui.SetRobuxRestingColor(C.red)
				ui.Robux:SetAttribute("ShopDisabledColor", C.red)
				setButtonInteractable(ui.Robux, true)
				ui.Robux.BackgroundColor3 = C.red
			else
				ui.Robux.Text = isTimedProduct and "PRODUCT ID НЕ ЗАДАН" or "GAME PASS ID НЕ ЗАДАН"
				ui.SetRobuxRestingColor(C.card2)
				ui.Robux:SetAttribute("ShopDisabledColor", C.card2)
				setButtonInteractable(ui.Robux, false)
				ui.Robux.BackgroundColor3 = C.card2
			end
		end
	end
	updateBoostDisplays()
end

local function loadPassPrice(id, assetId, infoType)
	if assetId <= 0 or passPriceCache[id] ~= nil or passPriceLoading[id] then return end
	passPriceLoading[id] = true
	local targetInfoType = infoType or Enum.InfoType.GamePass
	task.spawn(function()
		local ok, productInfo = pcall(function()
			return MarketplaceService:GetProductInfoAsync(assetId, targetInfoType)
		end)
		passPriceLoading[id] = nil
		local price = ok and productInfo and tonumber(productInfo.PriceInRobux) or nil
		if price and price > 0 then
			passPriceCache[id] = price
		else
			passPriceCache[id] = false
			warn("[UPGRADE PRICE ERROR]", id, "ASSET ID:", assetId, tostring(productInfo))
		end
		render()
	end)
end

local function refresh()
	-- Ждём пока сервер загрузит профиль игрока, чтобы не получить пустой state
	local waitStart = os.clock()
	while not player:GetAttribute("PlayerDataLoaded") and (os.clock() - waitStart) < 10 do
		task.wait(0.25)
	end

	for attempt = 1, 5 do
		local result = call("Get")
		if result and result.Success and result.Upgrades then
			applySnapshot(result)
			if status.TextColor3 ~= C.green then
				status.Text = "Временные бусты продлеваются при повторной покупке."
				status.TextColor3 = C.muted
			end
			render()
			for id, data in pairs(state.Upgrades) do
				if id == "BattlePassPro" then
					local prodId = (tonumber(data.ProductId) and tonumber(data.ProductId) > 0) and tonumber(data.ProductId) or BATTLE_PASS_PRODUCT_ID
					loadPassPrice(id, prodId, Enum.InfoType.Product)
				else
					local pid = (tonumber(data.GamePassId) and tonumber(data.GamePassId) > 0) and tonumber(data.GamePassId) or (GAMEPASS_IDS[id] or 0)
					loadPassPrice(id, pid, Enum.InfoType.GamePass)
				end
			end
			return true
		end
		task.wait(0.5)
	end
	return false
end

for amount, pack in pairs(crystalCards) do
	pack.Button.Activated:Connect(function()
		if busy then return end
		if not pack.ProductId or pack.ProductId <= 0 then
			status.Text = "У этого набора пока не настроен Product ID."
			status.TextColor3 = C.red
			return
		end
		local ok, err = pcall(function()
			MarketplaceService:PromptProductPurchase(player, pack.ProductId)
		end)
		if ok then
			status.Text = "Открылось окно покупки набора " .. tostring(amount) .. " кристаллов."
			status.TextColor3 = C.blue
		else
			status.Text = "Не удалось открыть покупку. Попробуй ещё раз."
			status.TextColor3 = C.red
			warn("[CRYSTAL PURCHASE PROMPT ERROR]", amount, pack.ProductId, err)
		end
	end)
end

for boostId, ui in pairs(boostCards) do
	local info = ui.Info
	ui.Crystal.Activated:Connect(function()
		if busy then return end
		busy = true
		local result = call("BuyBoostCrystals", boostId)
		if result then
			if result.Boosts then state = result end
			if result.Success then
				status.Text = result.Message ~= "" and result.Message or "Буст запущен. Повторная покупка продлит таймер."
				status.TextColor3 = C.green
				render()
			end
		end
		busy = false
	end)

	ui.Robux.Activated:Connect(function()
		if busy or productPromptBusy then return end
		if not info.ProductId or info.ProductId <= 0 then
			status.Text = "Для этого буста ещё не настроен Developer Product ID."
			status.TextColor3 = C.red
			return
		end
		busy = true
		productPromptBusy = true
		local ok, err = pcall(function()
			MarketplaceService:PromptProductPurchase(player, info.ProductId)
		end)
		if ok then
			status.Text = "Открылось окно покупки буста за Robux."
			status.TextColor3 = C.blue
		else
			status.Text = "Roblox не открыл покупку. Проверь Product ID и Output."
			status.TextColor3 = C.red
			warn("[BOOST PRODUCT PROMPT ERROR]", boostId, info.ProductId, err)
			productPromptBusy = false
		end
		busy = false
	end)
end

local function awaitBoostReceipt(boostId)
	local info
	for _, candidate in ipairs(BOOST_CONFIG) do
		if candidate.Id == boostId then info = candidate break end
	end
	if not info then return end
	for attempt = 1, 8 do
		task.wait(attempt == 1 and 1 or 0.9)
		if not player.Parent then return end
		refresh()
		local endAt = getBoostEndAt(info)
		if endAt > workspace:GetServerTimeNow() then
			status.Text = "Оплата подтверждена. Буст активирован и таймер продлён."
			status.TextColor3 = C.green
			updateBoostDisplays()
			return
		end
	end
	status.Text = "Платёж принят. Сервер ещё подтверждает покупку; данные обновятся автоматически."
	status.TextColor3 = C.muted
end

local function awaitBattlePassProReceipt()
	local started = os.clock()
	while (os.clock() - started) < 12 do
		task.wait(0.8)
		if isUpgradeOwned("BattlePassPro") then
			status.Text = "ПРО-ПАСС активирован на " .. tostring(BATTLE_PASS_DURATION_DAYS) .. " дней!"
			status.TextColor3 = C.green
			render()
			return
		end
		refresh()
	end
	status.Text = "Платёж принят. Сервер ещё активирует ПРО-ПАСС; окно обновится автоматически."
	status.TextColor3 = C.muted
end

MarketplaceService.PromptProductPurchaseFinished:Connect(function(userId, productId, purchased)
	if userId ~= player.UserId then return end
	productPromptBusy = false
	local numericProductId = tonumber(productId)
	local boostId = numericProductId and BOOST_PRODUCT_TO_ID[numericProductId] or nil
	local crystalAmount = numericProductId and CRYSTAL_PRODUCT_TO_AMOUNT[numericProductId] or nil
	local isBattlePassPro = (numericProductId ~= nil and BATTLE_PASS_PRODUCT_ID > 0 and numericProductId == BATTLE_PASS_PRODUCT_ID)
	if purchased then
		if isBattlePassPro then
			status.Text = "Оплата прошла. Активируем ПРО-ПАСС на " .. tostring(BATTLE_PASS_DURATION_DAYS) .. " дн..."
			status.TextColor3 = C.blue
			task.spawn(awaitBattlePassProReceipt)
		elseif boostId then
			status.Text = "Оплата прошла. Ждём подтверждение буста сервером..."
			status.TextColor3 = C.blue
			task.spawn(awaitBoostReceipt, boostId)
		elseif crystalAmount then
			status.Text = "Оплата прошла. Сервер подтвердит её и начислит кристаллы."
			status.TextColor3 = C.green
			task.delay(1.5, refresh)
		end
	elseif boostId or crystalAmount or isBattlePassPro then
		status.Text = "Покупка отменена."
		status.TextColor3 = C.muted
	end
end)

for id, ui in pairs(cards) do
	ui.Crystal.Activated:Connect(function()
		if busy or not ui.Crystal.Active or isUpgradeOwned(id) then return end
		if not state then
			refresh()
			if not state then return end
		end
		if isUpgradeOwned(id) then
			render()
			return
		end

		busy = true
		local result = call("BuyCrystals", id)
		if result and result.Success then
			applySnapshot(result)
			status.Text = "Улучшение куплено навсегда!"
			status.TextColor3 = C.green
			render()
		elseif result and result.Upgrades then
			applySnapshot(result)
			render()
		else
			refresh()
		end
		busy = false
	end)

	ui.Robux.Activated:Connect(function()
		if busy or not ui.Robux.Active or isUpgradeOwned(id) then return end
		if not state then
			status.Text = "Загружаем данные магазина..."
			status.TextColor3 = C.muted
			if not refresh() then
				status.Text = "Сервер не ответил. Проверь Output в Studio."
				status.TextColor3 = C.red
				return
			end
		end
		if isUpgradeOwned(id) then
			render()
			return
		end

		local data = state.Upgrades and state.Upgrades[id]
		if not data then
			status.Text = "Улучшение '" .. tostring(id) .. "' не найдено в ответе сервера."
			status.TextColor3 = C.red
			return
		end

		if ui.Info.IsTimedProduct then
			if productPromptBusy then return end
			local prodId = (tonumber(data.ProductId) and tonumber(data.ProductId) > 0) and tonumber(data.ProductId) or BATTLE_PASS_PRODUCT_ID
			if prodId <= 0 then
				status.Text = "Product ID для ПРО-ПАССА не задан."
				status.TextColor3 = C.red
				return
			end
			productPromptBusy = true
			local ok, err = pcall(function()
				MarketplaceService:PromptProductPurchase(player, prodId)
			end)
			if ok then
				status.Text = "Открылось окно покупки ПРО-ПАССА на " .. tostring(BATTLE_PASS_DURATION_DAYS) .. " дней."
				status.TextColor3 = C.blue
			else
				productPromptBusy = false
				status.Text = "Roblox не открыл покупку. Проверь Output и права игры."
				status.TextColor3 = C.red
				warn("[BATTLEPASS PRODUCT PROMPT ERROR]", prodId, err)
			end
			return
		end

		local passId = (tonumber(data.GamePassId) and tonumber(data.GamePassId) > 0) and tonumber(data.GamePassId) or (GAMEPASS_IDS[id] or 0)
		if passId <= 0 then
			status.Text = "Сервер вернул пустой Game Pass ID для " .. tostring(id) .. "."
			status.TextColor3 = C.red
			return
		end

		local ok, err = pcall(function()
			MarketplaceService:PromptGamePassPurchase(player, passId)
		end)
		if ok then
			status.Text = "Открылось окно покупки улучшения за Robux."
			status.TextColor3 = C.blue
		else
			status.Text = "Roblox не открыл покупку. Проверь Output и права игры."
			status.TextColor3 = C.red
			warn("[GAMEPASS PROMPT ERROR]", id, "PASS ID:", passId, err)
		end
	end)
end

local function openShop()
	shade.Visible = true
	window.Visible = true
	openButton.Visible = false
	if state then
		render()
	end
	task.spawn(refresh)
end

local function closeShop()
	shade.Visible = false
	window.Visible = false
	openButton.Visible = true
end

openButton.Activated:Connect(openShop)
close.Activated:Connect(closeShop)

local function bindShopUpdated(ev)
	if not ev then return end
	ev.OnClientEvent:Connect(function(snapshot)
		if typeof(snapshot) ~= "table" or not snapshot.Upgrades then return end
		applySnapshot(snapshot)
		if snapshot.Message and snapshot.Message ~= "" then
			status.Text = snapshot.Message
			status.TextColor3 = C.green
		end
		render()
	end)
end

if shopUpdatedEvent then
	bindShopUpdated(shopUpdatedEvent)
else
	task.spawn(function()
		local ev = ReplicatedStorage:WaitForChild("UpgradeShopUpdated", 15)
		if ev then bindShopUpdated(ev) end
	end)
end

for id in pairs(GAMEPASS_IDS) do
	player:GetAttributeChangedSignal("UpgradeOwned_" .. id):Connect(function()
		if state then
			render()
		end
	end)
end

player:GetAttributeChangedSignal("BattlePassProExpiresAt"):Connect(function()
	if state then
		render()
	end
end)

MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(who, passId, purchased)
	if who == player and purchased then
		task.spawn(function()
			status.Text = "Проверяем покупку…"
			status.TextColor3 = C.muted
			for attempt = 1, 8 do
				task.wait(attempt == 1 and 0.5 or 1.2)
				if state and state.Upgrades then
					for upgId, data in pairs(state.Upgrades) do
						local candidateId = (tonumber(data.GamePassId) and tonumber(data.GamePassId) > 0) and tonumber(data.GamePassId) or (GAMEPASS_IDS[upgId] or 0)
						if candidateId == tonumber(passId) and isUpgradeOwned(upgId) then
							status.Text = "Покупка подтверждена! Улучшение активировано."
							status.TextColor3 = C.green
							render()
							return
						end
					end
				end
				refresh()
			end
			status.Text = "Покупка пока не подтвердилась. Открой магазин ещё раз чуть позже."
			status.TextColor3 = C.muted
		end)
	end
end)

-- Таймеры/счётчик живые, а атрибут сервера обновляет третий буст у всех игроков.
for _, info in ipairs(BOOST_CONFIG) do
	local owner = info.Scope == "Server" and ReplicatedStorage or player
	owner:GetAttributeChangedSignal(info.EndAttribute):Connect(updateBoostDisplays)
	owner:GetAttributeChangedSignal(info.TotalAttribute):Connect(updateBoostDisplays)
end

task.spawn(function()
	local prevProOwned = nil
	while gui.Parent do
		updateBoostDisplays()
		if state and cards.BattlePassPro then
			local ui = cards.BattlePassPro
			local proOwned = isUpgradeOwned("BattlePassPro")
			if prevProOwned ~= nil and prevProOwned ~= proOwned then
				render()
			elseif proOwned then
				local leftSec = math.max(0, getBattlePassProExpiresAt() - workspace:GetServerTimeNow())
				ui.Crystal.Text = "✓ АКТИВЕН: " .. formatShortDuration(leftSec)
				ui.Robux.Text = "ДО КОНЦА: " .. formatShortDuration(leftSec)
			end
			prevProOwned = proOwned
		end
		task.wait(1)
	end
end)

-- Предзагрузка данных магазина сразу после загрузки профиля игрока
task.spawn(refresh)