--[[
	ShopUI_boosts_fixed.lua (клиент магазина; создаёт UpgradeShopGui)
	Тип: LocalScript
	Где лежит: StarterPlayer > StarterPlayerScripts (создаёт ScreenGui "UpgradeShopGui", DisplayOrder 60)
	Назначение: магазин — кристаллы, временные бусты и постоянные улучшения.
	Постоянные улучшения за Robux идут через Game Pass; временные бусты — через Developer Products.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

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

print("[SHOP UI] hover-color-lock v2 build 2026-12-13 |", script:GetFullName())

local GLASS = 0.34 -- прозрачность окон
local C = {
	bg = Color3.fromRGB(13, 16, 24),
	panel = Color3.fromRGB(19, 23, 34),
	card = Color3.fromRGB(27, 32, 46),
	card2 = Color3.fromRGB(36, 43, 60),
	border = Color3.fromRGB(64, 75, 102),
	borderSoft = Color3.fromRGB(46, 54, 75),
	text = Color3.fromRGB(245, 248, 255),
	muted = Color3.fromRGB(156, 168, 192),
	gold = Color3.fromRGB(255, 205, 85),
	purple = Color3.fromRGB(157, 112, 255),
	green = Color3.fromRGB(65, 205, 125),
	red = Color3.fromRGB(220, 75, 80),
	blue = Color3.fromRGB(76, 174, 255),
}

local UPGRADE_VIEW = {
	{Id = "Luck20", Icon = "+", Title = "УДАЧА +20%", Subtitle = "Больше шансов на редкий дроп", Description = "Увеличивает множитель удачи при открытии кейсов на 20%. Работает вместе с твоими админскими настройками удачи.", Accent = C.purple},
	{Id = "AuctionUnlimited", Icon = "⚖", Title = "АУКЦИОН: СВОИ УСЛОВИЯ", Subtitle = "Своя цена и срок до 48 часов", Description = "Снимает минимальную цену лота и позволяет выбрать любой срок объявления от 1 минуты до 48 часов.", Accent = C.gold},
	{Id = "PiggyX3", Icon = "💣", Title = "КОПИЛКА ×3", Subtitle = "Тройной доход каждый час", Description = "Утроит скорость начисления дохода от предметов в бомбе-копилке. Уже накопленная сумма не умножается задним числом.", Accent = C.green},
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
		EndAttribute = "ShopServerLuckX2EndAt",
		TotalAttribute = "ShopServerLuckX2TotalSeconds",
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
	return b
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
gui:SetAttribute("ShopUIBuild", "hover-color-lock-v2-2026-12-13")

-- Безопасные зоны (вырез экрана, панель Roblox)
ResponsiveUI.ApplySafeArea(gui)

local rootScale = make("UIScale", {Name = "ResponsiveScale", Scale = 1}, gui)
local function updateRootScale()
	local camera = workspace.CurrentCamera
	if not camera then return end
	local viewport = camera.ViewportSize
	if viewport.X <= 0 or viewport.Y <= 0 then return end
	--[[ АДАПТАЦИЯ: пол 0.62 не давал окну влезть на телефоне.
		Считаем от самого широкого элемента окна. ]]
	local WIDEST = 900
	local byW = (viewport.X * 0.96) / WIDEST
	local byH = (viewport.Y * 0.94) / 620
	rootScale.Scale = math.clamp(math.min(byW, byH, 1.06), 0.30, 1.06)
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
	BackgroundColor3 = C.panel,
	BorderSizePixel = 0,
	Text = "",
	ZIndex = 20,
}, gui)
corner(openButton, 14)
stroke(openButton, C.purple, 1.8, 0.12)
gradient(openButton, Color3.fromRGB(29, 35, 52), Color3.fromRGB(16, 20, 30))
bindHover(openButton, C.panel, Color3.fromRGB(32, 39, 58))

local shopIcon = text(openButton, "🛒", UDim2.new(1, 0, 0.44, 0), UDim2.new(0, 0, 0, 8), 24, C.text, true, Enum.TextXAlignment.Center)
shopIcon.Font = Enum.Font.GothamBlack
shopIcon.ZIndex = 21

local shopCaption = text(openButton, "МАГАЗИН", UDim2.new(1, -8, 0.44, 0), UDim2.new(0, 4, 0.52, 0), 13, C.gold, true, Enum.TextXAlignment.Center)
shopCaption.ZIndex = 21

local shade = make("Frame", {
	Name = "Shade",
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = Color3.fromRGB(4, 6, 11),
	BackgroundTransparency = 0.36,
	BorderSizePixel = 0,
	Active = true,
	Visible = false,
	ZIndex = 40,
}, gui)

local window = make("Frame", {
	Name = "UpgradeWindow",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(960, 686),
	BackgroundColor3 = C.bg,
	BackgroundTransparency = GLASS,
	BorderSizePixel = 0,
	Active = true,
	Visible = false,
	ZIndex = 42,
}, gui)
corner(window, 16)
stroke(window, C.gold, 2, 0.08)
gradient(window, Color3.fromRGB(23, 28, 42), Color3.fromRGB(13, 16, 25))

-- [FIX 8] Заголовок поднят с 12 на 8: он целиком помещается в шапку высотой 50 px.
local shopHeader = text(window, "МАГАЗИН", UDim2.new(0, 240, 0, 40), UDim2.new(0, 24, 0, 8), 23, C.gold, true)
shopHeader.Font = Enum.Font.GothamBlack
shopHeader.ZIndex = 43

-- [FIX 8] Подзаголовок опущен с 52 на 60: он теперь СТРОГО под шапкой (0…50),
-- зазор 8 px. Раньше шапка накрывала его верхнюю кромку.
text(window, "КРИСТАЛЛЫ • ВРЕМЕННЫЕ БУСТЫ • ПОСТОЯННЫЕ УЛУЧШЕНИЯ", UDim2.new(0, 500, 0, 22), UDim2.new(0, 26, 0, 60), 10, C.muted, true).ZIndex = 43

local balancePill = make("Frame", {
	Size = UDim2.fromOffset(180, 34),
	Position = UDim2.new(1, -246, 0, 11), -- [FIX 8] счётчик кристаллов внутри шапки
	BackgroundColor3 = C.panel,
	BorderSizePixel = 0,
	ZIndex = 43,
}, window)
corner(balancePill, 9)
stroke(balancePill, C.purple, 1.2, 0.25)

local balance = text(balancePill, "♦ КРИСТАЛЛЫ: 0", UDim2.new(1, -20, 1, 0), UDim2.new(0, 10, 0, 0), 14, C.purple, true, Enum.TextXAlignment.Right)
balance.TextWrapped = false
balance.TextTruncate = Enum.TextTruncate.AtEnd
balance.ZIndex = 44

-- Подгоняем рамку баланса по фактической ширине текста; справа сохраняем отступ до X.
local function fitBalancePill()
	local measured = TextService:GetTextSize(
		balance.Text,
		balance.TextSize,
		balance.Font,
		Vector2.new(1000, 34)
	)
	local pillWidth = math.clamp(math.ceil(measured.X + 28), 156, 250)
	balancePill.Size = UDim2.fromOffset(pillWidth, 34)
	balancePill.Position = UDim2.new(1, -(pillWidth + 66), 0, 16)
end
fitBalancePill()

local close = makeButton(window, "X", UDim2.fromOffset(36, 36), UDim2.new(1, -54, 0, 11), C.red) -- [FIX 8]
close.ZIndex = 44
bindHover(close, C.red, Color3.fromRGB(238, 90, 96))

local statusPill = make("Frame", {
	Size = UDim2.new(1, -48, 0, 28),
	Position = UDim2.new(0, 24, 1, -40),
	BackgroundColor3 = C.panel,
	BorderSizePixel = 0,
	ZIndex = 43,
}, window)
corner(statusPill, 8)
stroke(statusPill, C.borderSoft, 1, 0.25)

local status = text(statusPill, "Временные бусты продлеваются при повторной покупке.", UDim2.new(1, -16, 1, 0), UDim2.new(0, 8, 0, 0), 11, C.muted, false)
status.TextTruncate = Enum.TextTruncate.AtEnd
status.ZIndex = 44

local crystalCards = {}
local CRYSTAL_PRODUCT_TO_AMOUNT = {}
text(window, "💎 ПОПОЛНЕНИЕ КРИСТАЛЛОВ", UDim2.new(1, -52, 0, 24), UDim2.new(0, 24, 0, 84), 15, C.blue, true).ZIndex = 43

for i, pack in ipairs(CRYSTAL_PACKS) do
	local amount = pack.Amount
	local x = 24 + (i - 1) * 153
	local card = make("Frame", {
		Name = "CrystalPack_" .. amount,
		Size = UDim2.fromOffset(142, 114),
		Position = UDim2.new(0, x, 0, 114),
		BackgroundColor3 = C.card,
		BorderSizePixel = 0,
		ZIndex = 43,
	}, window)
	corner(card, 12)
	stroke(card, C.blue, 1.3, 0.2)

	local gem = text(card, "◆", UDim2.new(1, 0, 0, 28), UDim2.new(0, 0, 0, 6), 22, C.blue, true, Enum.TextXAlignment.Center)
	gem.ZIndex = 44

	local amountLabel = text(card, string.format("%s", amount), UDim2.new(1, -8, 0, 26), UDim2.new(0, 4, 0, 33), 19, C.text, true, Enum.TextXAlignment.Center)
	amountLabel.Font = Enum.Font.GothamBlack
	amountLabel.ZIndex = 44

	local caption = text(card, "КРИСТАЛЛОВ", UDim2.new(1, -8, 0, 15), UDim2.new(0, 4, 0, 59), 9, C.muted, true, Enum.TextXAlignment.Center)
	caption.ZIndex = 44

	local buy = makeButton(card, "КУПИТЬ", UDim2.new(1, -16, 0, 27), UDim2.new(0, 8, 1, -34), C.blue)
	buy.TextSize = 10
	buy.ZIndex = 45
	bindHover(buy, C.blue, Color3.fromRGB(96, 188, 255))
	crystalCards[amount] = {Card = card, Button = buy, ProductId = pack.ProductId}
	CRYSTAL_PRODUCT_TO_AMOUNT[pack.ProductId] = amount
end

local shopSeparator = make("Frame", {
	Name = "ShopSeparator",
	Size = UDim2.new(1, -48, 0, 2),
	Position = UDim2.new(0, 24, 0, 242),
	BackgroundColor3 = C.purple,
	BackgroundTransparency = 0.12,
	BorderSizePixel = 0,
	ZIndex = 43,
}, window)
local separatorGradient = make("UIGradient", {
	Color = ColorSequence.new(C.purple, C.blue),
	Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.5),
		NumberSequenceKeypoint.new(0.5, 0),
		NumberSequenceKeypoint.new(1, 0.5),
	}),
}, shopSeparator)

-- Вверху сразу видны временные бусты; постоянные улучшения сохранены ниже
-- в этой же прокручиваемой области.
local shopScroll = make("ScrollingFrame", {
	Name = "ShopSectionsScroll",
	Position = UDim2.new(0, 24, 0, 248),
	Size = UDim2.new(1, -48, 1, -296),
	CanvasSize = UDim2.new(0, 0, 0, 770),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	ScrollBarThickness = 4,
	ScrollBarImageColor3 = C.purple,
	ScrollBarImageTransparency = 0.18,
	ScrollingDirection = Enum.ScrollingDirection.Y,
	ElasticBehavior = Enum.ElasticBehavior.WhenScrollable,
	Active = true,
	ZIndex = 43,
}, window)

local boostsHeader = text(shopScroll, "ВРЕМЕННЫЕ БУСТЫ", UDim2.new(0, 300, 0, 25), UDim2.new(0, 4, 0, 5), 15, C.gold, true)
boostsHeader.ZIndex = 44

local activeBoostPill = make("Frame", {
	Name = "ActiveBoostCounter",
	Size = UDim2.fromOffset(194, 27),
	Position = UDim2.new(1, -204, 0, 4),
	BackgroundColor3 = Color3.fromRGB(20, 23, 39),
	BorderSizePixel = 0,
	ZIndex = 44,
}, shopScroll)
corner(activeBoostPill, 9)
stroke(activeBoostPill, C.purple, 1.1, 0.24)
local activeBoostDot = make("Frame", {
	Size = UDim2.fromOffset(7, 7),
	Position = UDim2.new(0, 10, 0.5, -3),
	BackgroundColor3 = C.green,
	BorderSizePixel = 0,
	ZIndex = 45,
}, activeBoostPill)
corner(activeBoostDot, 4)
local activeBoostDotGlow = stroke(activeBoostDot, C.green, 1.5, 0.1)
local activeBoostCounter = text(activeBoostPill, "АКТИВНЫЕ БУСТЫ: 0", UDim2.new(1, -24, 1, 0), UDim2.new(0, 20, 0, 0), 9, C.purple, true, Enum.TextXAlignment.Center)
activeBoostCounter.ZIndex = 45

local boostCards = {}
local BOOST_CARD_WIDTH = 290
local BOOST_CARD_HEIGHT = 326
local BOOST_CARD_Y = 42

for index, info in ipairs(BOOST_CONFIG) do
	local x = 6 + (index - 1) * 302
	local glowFrame = make("Frame", {
		Name = info.Id .. "Glow",
		Size = UDim2.fromOffset(BOOST_CARD_WIDTH + 8, BOOST_CARD_HEIGHT + 8),
		Position = UDim2.new(0, x - 4, 0, BOOST_CARD_Y - 4),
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
		Position = UDim2.new(0, x, 0, BOOST_CARD_Y),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 0,
		BorderSizePixel = 0,
		ZIndex = 44,
	}, shopScroll)
	corner(card, 16)
	local cardStroke = stroke(card, info.Accent, 1.5, 0.2)
	gradient(card, Color3.fromRGB(45, 57, 80), Color3.fromRGB(22, 32, 49))

	local topGlow = make("Frame", {
		Name = "TopNeonGlow",
		Size = UDim2.new(0.78, 0, 0, 3),
		Position = UDim2.new(0.11, 0, 0, 1),
		BackgroundColor3 = info.Accent,
		BackgroundTransparency = 0.08,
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
	if info.Id == "ServerLuckX2" then
		topGlowGradient.Offset = Vector2.new(-1, 0)
		TweenService:Create(topGlowGradient, TweenInfo.new(3.2, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, -1), {
			Offset = Vector2.new(1, 0),
		}):Play()
	end

	local durationBadge = make("Frame", {
		Name = "DurationBadge",
		Size = UDim2.fromOffset(66, 22),
		Position = UDim2.new(1, -78, 0, 11),
		BackgroundColor3 = info.Accent,
		BackgroundTransparency = 0.84,
		BorderSizePixel = 0,
		ZIndex = 46,
	}, card)
	corner(durationBadge, 8)
	stroke(durationBadge, info.Accent, 1, 0.35)
	local durationText = text(durationBadge, info.DurationLabel, UDim2.fromScale(1, 1), UDim2.new(), 9, info.Accent, true, Enum.TextXAlignment.Center)
	durationText.ZIndex = 47

	local medallion = make("Frame", {
		Name = "IconMedallion",
		Size = UDim2.fromOffset(54, 54),
		Position = UDim2.new(0.5, -27, 0, 10),
		BackgroundColor3 = info.Accent,
		BackgroundTransparency = 0.83,
		BorderSizePixel = 0,
		ZIndex = 45,
	}, card)
	corner(medallion, 27)
	stroke(medallion, info.Accent, 1.4, 0.2)
	gradient(medallion, Color3.fromRGB(48, 55, 77), Color3.fromRGB(17, 26, 42))
	local medallionText = text(medallion, info.Icon, UDim2.fromScale(1, 1), UDim2.new(), 20, info.Accent, true, Enum.TextXAlignment.Center)
	medallionText.Font = Enum.Font.GothamBlack
	medallionText.ZIndex = 46

	local title = text(card, info.Title, UDim2.new(1, -18, 0, 27), UDim2.new(0, 9, 0, 67), info.Id == "ServerLuckX2" and 13 or 15, C.text, true, Enum.TextXAlignment.Center)
	title.Font = Enum.Font.GothamBlack
	title.ZIndex = 46
	local subtitle = text(card, info.Subtitle, UDim2.new(1, -18, 0, 25), UDim2.new(0, 9, 0, 95), 9, info.Accent, true, Enum.TextXAlignment.Center)
	subtitle.ZIndex = 46
	local description = text(card, info.Description, UDim2.new(1, -24, 0, 47), UDim2.new(0, 12, 0, 123), 10, C.muted, false, Enum.TextXAlignment.Center)
	description.TextYAlignment = Enum.TextYAlignment.Top
	description.ZIndex = 46

	local idleLabel = text(card, "ГОТОВ К ПОКУПКЕ", UDim2.new(1, -24, 0, 20), UDim2.new(0, 12, 0, 174), 9, C.muted, true, Enum.TextXAlignment.Center)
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

	local crystalButton = makeButton(card, "◆ " .. tostring(info.CrystalPrice) .. " КРИСТАЛЛОВ", UDim2.new(1, -24, 0, 34), UDim2.new(0, 12, 1, -82), C.blue)
	crystalButton.TextSize = 10
	crystalButton.ZIndex = 48
	bindHover(crystalButton, C.blue, Color3.fromRGB(96, 188, 255))
	local robuxButton = makeButton(card, "КУПИТЬ ЗА " .. tostring(info.RobuxPrice) .. " ROBUX", UDim2.new(1, -24, 0, 34), UDim2.new(0, 12, 1, -41), C.purple)
	robuxButton.TextSize = 10
	robuxButton.ZIndex = 48
	bindHover(robuxButton, C.purple, Color3.fromRGB(178, 132, 255))

	local cardScale = make("UIScale", {Scale = 1}, card)
	card.MouseEnter:Connect(function()
		TweenService:Create(cardScale, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {Scale = 1.015}):Play()
		TweenService:Create(cardStroke, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {Thickness = 2, Transparency = 0.06}):Play()
	end)
	card.MouseLeave:Connect(function()
		TweenService:Create(cardScale, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {Scale = 1}):Play()
		TweenService:Create(cardStroke, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {Thickness = 1.5, Transparency = 0.2}):Play()
	end)

	boostCards[info.Id] = {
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

make("Frame", {
	Name = "PermanentUpgradeSeparator",
	Size = UDim2.new(1, -16, 0, 1),
	Position = UDim2.new(0, 4, 0, 382),
	BackgroundColor3 = C.purple,
	BackgroundTransparency = 0.28,
	BorderSizePixel = 0,
	ZIndex = 44,
}, shopScroll)

local permanentHeader = text(shopScroll, "ПОСТОЯННЫЕ УЛУЧШЕНИЯ", UDim2.new(1, -20, 0, 24), UDim2.new(0, 4, 0, 392), 15, C.gold, true)
permanentHeader.ZIndex = 44

local cards = {}
for index, info in ipairs(UPGRADE_VIEW) do
	local x = 6 + (index - 1) * 302
	local card = make("Frame", {
		Name = info.Id,
		Size = UDim2.fromOffset(BOOST_CARD_WIDTH, BOOST_CARD_HEIGHT),
		Position = UDim2.new(0, x, 0, 430),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 0,
		BorderSizePixel = 0,
		ZIndex = 44,
	}, shopScroll)
	corner(card, 14)
	stroke(card, info.Accent, 1.5, 0.14)
	gradient(card, Color3.fromRGB(42, 52, 73), Color3.fromRGB(29, 37, 55))

	local icon = text(card, info.Icon, UDim2.new(1, 0, 0, 44), UDim2.new(0, 0, 0, 8), 30, info.Accent, true, Enum.TextXAlignment.Center)
	icon.Font = Enum.Font.GothamBlack
	icon.ZIndex = 45
	lockTextColor(icon, info.Accent)

	local title = text(card, info.Title, UDim2.new(1, -24, 0, 42), UDim2.new(0, 12, 0, 52), 15, C.text, true, Enum.TextXAlignment.Center)
	title.Font = Enum.Font.GothamBlack
	title.ZIndex = 45
	local setTitleColor = lockTextColor(title, C.text)

	local sub = text(card, info.Subtitle, UDim2.new(1, -24, 0, 26), UDim2.new(0, 12, 0, 96), 11, info.Accent, true, Enum.TextXAlignment.Center)
	sub.ZIndex = 45
	lockTextColor(sub, info.Accent)

	local desc = text(card, info.Description, UDim2.new(1, -28, 0, 90), UDim2.new(0, 14, 0, 130), 11, C.muted, false, Enum.TextXAlignment.Center)
	desc.TextYAlignment = Enum.TextYAlignment.Top
	desc.ZIndex = 45
	lockTextColor(desc, C.muted)

	local crystal = makeButton(card, "ЗАГРУЗКА...", UDim2.new(1, -28, 0, 38), UDim2.new(0, 14, 1, -88), C.card2)
	crystal.ZIndex = 46
	local setCrystalRestingColor = bindHover(crystal, C.card2, Color3.fromRGB(96, 188, 255))

	local robux = makeButton(card, "ЗАГРУЗКА...", UDim2.new(1, -28, 0, 38), UDim2.new(0, 14, 1, -44), C.card2)
	robux.ZIndex = 46
	local setRobuxRestingColor = bindHover(robux, C.card2, Color3.fromRGB(178, 132, 255))

	cards[info.Id] = {
		Card = card,
		Crystal = crystal,
		Robux = robux,
		Title = title,
		SetTitleColor = setTitleColor,
		SetCrystalRestingColor = setCrystalRestingColor,
		SetRobuxRestingColor = setRobuxRestingColor,
		Info = info,
	}
end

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
			Thickness = 1.5,
			Transparency = 0.2,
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
	activeBoostCounter.TextColor3 = activeCount > 0 and C.green or C.purple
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

local function render()
	if not state then return end
	local crystalCount = math.max(0, math.floor(tonumber(state.Crystals) or 0))
	local crystalCountText = tostring(crystalCount):reverse():gsub("(%d%d%d)", "%1 "):reverse():gsub("^ ", "")
	balance.Text = "♦ КРИСТАЛЛЫ: " .. crystalCountText
	fitBalancePill()
	for id, ui in pairs(cards) do
		local data = state.Upgrades and state.Upgrades[id]
		local owned = data and data.Owned == true
		local cost = data and tonumber(data.CrystalPrice) or 0
		local passId = data and tonumber(data.GamePassId) or 0
		local robuxPrice = passPriceCache[id]

		if owned then
			ui.Title.Text = "✓ КУПЛЕНО\n" .. ui.Info.Title
			ui.SetTitleColor(C.green)
			ui.Crystal.Text = "✓ УЖЕ КУПЛЕНО"
			ui.SetCrystalRestingColor(C.green)
			ui.Crystal:SetAttribute("ShopDisabledColor", C.green)
			ui.Crystal.Active = false
			ui.Crystal.BackgroundColor3 = C.green
			ui.Robux.Text = "✓ НАВСЕГДА ТВОЁ"
			ui.SetRobuxRestingColor(C.card2)
			ui.Robux:SetAttribute("ShopDisabledColor", C.card2)
			ui.Robux.Active = false
			ui.Robux.BackgroundColor3 = C.card2
		else
			ui.Title.Text = ui.Info.Title
			ui.SetTitleColor(C.text)
			ui.Crystal.Text = "♦ " .. tostring(cost) .. " КРИСТАЛЛОВ"
			ui.SetCrystalRestingColor(C.blue)
			ui.Crystal:SetAttribute("ShopDisabledColor", C.blue)
			ui.Crystal.Active = true
			ui.Crystal.BackgroundColor3 = C.blue

			if passId > 0 then
				if typeof(robuxPrice) == "number" and robuxPrice > 0 then
					ui.Robux.Text = "КУПИТЬ ЗА " .. tostring(robuxPrice) .. " ROBUX"
				elseif robuxPrice == false then
					ui.Robux.Text = "КУПИТЬ ЗА ROBUX"
				else
					ui.Robux.Text = "ЗАГРУЖАЕМ ЦЕНУ..."
				end
				ui.SetRobuxRestingColor(C.purple)
				ui.Robux:SetAttribute("ShopDisabledColor", C.purple)
				ui.Robux.Active = true
				ui.Robux.BackgroundColor3 = C.purple
			else
				ui.Robux.Text = "GAME PASS ID НЕ ЗАДАН"
				ui.SetRobuxRestingColor(C.card2)
				ui.Robux:SetAttribute("ShopDisabledColor", C.card2)
				ui.Robux.Active = false
				ui.Robux.BackgroundColor3 = C.card2
			end
		end
	end
	updateBoostDisplays()
end

local function loadPassPrice(id, passId)
	if passId <= 0 or passPriceCache[id] ~= nil or passPriceLoading[id] then return end
	passPriceLoading[id] = true
	task.spawn(function()
		local ok, productInfo = pcall(function()
			return MarketplaceService:GetProductInfoAsync(passId, Enum.InfoType.GamePass)
		end)
		passPriceLoading[id] = nil
		local price = ok and productInfo and tonumber(productInfo.PriceInRobux) or nil
		if price and price > 0 then
			passPriceCache[id] = price
		else
			passPriceCache[id] = false
			warn("[UPGRADE PRICE ERROR]", id, "PASS ID:", passId, tostring(productInfo))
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
			state = result
			status.Text = "Временные бусты продлеваются при повторной покупке."
			status.TextColor3 = C.muted
			render()
			for id, data in pairs(state.Upgrades) do
				loadPassPrice(id, tonumber(data.GamePassId) or 0)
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

MarketplaceService.PromptProductPurchaseFinished:Connect(function(userId, productId, purchased)
	if userId ~= player.UserId then return end
	productPromptBusy = false
	local numericProductId = tonumber(productId)
	local boostId = numericProductId and BOOST_PRODUCT_TO_ID[numericProductId] or nil
	local crystalAmount = numericProductId and CRYSTAL_PRODUCT_TO_AMOUNT[numericProductId] or nil
	if purchased then
		if boostId then
			status.Text = "Оплата прошла. Ждём подтверждение буста сервером..."
			status.TextColor3 = C.blue
			task.spawn(awaitBoostReceipt, boostId)
		elseif crystalAmount then
			status.Text = "Оплата прошла. Сервер подтвердит её и начислит кристаллы."
			status.TextColor3 = C.green
			task.delay(1.5, refresh)
		end
	elseif boostId or crystalAmount then
		status.Text = "Покупка отменена."
		status.TextColor3 = C.muted
	end
end)

for id, ui in pairs(cards) do
	ui.Crystal.Activated:Connect(function()
		if busy then return end
		if not state then
			refresh()
			if not state then return end
		end
		if state.Upgrades and state.Upgrades[id] and state.Upgrades[id].Owned then return end

		busy = true
		local result = call("BuyCrystals", id)
		if result and result.Success then
			state = result
			status.Text = "Улучшение куплено навсегда!"
			status.TextColor3 = C.green
			render()
		elseif result and result.Upgrades then
			state = result
			render()
		else
			refresh()
		end
		busy = false
	end)

	ui.Robux.Activated:Connect(function()
		if busy then return end
		if not state then
			status.Text = "Загружаем данные магазина..."
			status.TextColor3 = C.muted
			if not refresh() then
				status.Text = "Сервер не ответил. Проверь Output в Studio."
				status.TextColor3 = C.red
				return
			end
		end

		local data = state.Upgrades and state.Upgrades[id]
		if not data then
			status.Text = "Улучшение '" .. tostring(id) .. "' не найдено в ответе сервера."
			status.TextColor3 = C.red
			return
		end
		if data.Owned then return end

		local passId = tonumber(data.GamePassId) or 0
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
	task.spawn(refresh)
end

local function closeShop()
	shade.Visible = false
	window.Visible = false
	openButton.Visible = true
end

openButton.Activated:Connect(openShop)
close.Activated:Connect(closeShop)

MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(who, passId, purchased)
	if who == player and purchased then
		task.spawn(function()
			status.Text = "Проверяем покупку…"
			status.TextColor3 = C.muted
			for attempt = 1, 6 do
				task.wait(attempt == 1 and 1 or 2)
				refresh()
				if state and state.Upgrades then
					for _, data in pairs(state.Upgrades) do
						if tonumber(data.GamePassId) == tonumber(passId) and data.Owned == true then
							status.Text = "Покупка подтверждена! Улучшение активировано."
							status.TextColor3 = C.green
							return
						end
					end
				end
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
	while gui.Parent do
		updateBoostDisplays()
		task.wait(1)
	end
end)

-- Предзагрузка данных магазина сразу после загрузки профиля игрока
task.spawn(refresh)
