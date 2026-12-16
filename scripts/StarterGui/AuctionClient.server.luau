--[[
	AuctionClient.lua  («AuctionClient» — клиент аукциона CaseAuctionGui)
	Тип: LocalScript
	Где лежит: StarterPlayer > StarterPlayerScripts (создаёт/переиспользует ScreenGui "CaseAuctionGui", DisplayOrder 50)
	Назначение: окно аукциона — вкладки «ВСЕ ЛОТЫ / МОИ ЛОТЫ / ИСТОРИЯ ПРОДАЖ / ВЫСТАВИТЬ»,
	сетка карточек лотов 206×288 (UIGridLayout, 4 в ряд), ставки (Bid с шагом +5%),
	снятие своего лота, история продаж, окно деталей с таймером до конца торгов,
	создание лота: предмет из инвентаря + цена (мин. по рынку) + валюта $/кристаллы + срок 30м…48ч,
	кастомный срок 1–2880 мин при купленном AuctionUnlimited.
	Реплики: AuctionRequest (RF: Get / History / Bid / Cancel / List), UpgradeShopRequest (RF: Get),
	InventoryEvent (RE: "Sync"), leaderstats.Money/Crystals.
	Иконки: СВОЙ атлас rbxassetid://79330220548847, CELL 80, CASE_ROWS (12 кейсов) — НЕ IconsAtlas.
	Комиссия: 10% $ / 15% кристаллами. Мин. цена: clamp(floor(price^0.52 * 0.4), 1, 300).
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

local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local gui = playerGui:FindFirstChild("CaseAuctionGui")
if not gui then
	gui = Instance.new("ScreenGui")
	gui.Name = "CaseAuctionGui"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	--safe area (вырез экрана, панель Roblox)
	ResponsiveUI.ApplySafeArea(gui)
	gui.DisplayOrder = 50
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Parent = playerGui
else
	gui.DisplayOrder = 50
	gui.IgnoreGuiInset = true
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
end

local AuctionRequest = ReplicatedStorage:WaitForChild("AuctionRequest")
local UpgradeShopRequest = ReplicatedStorage:WaitForChild("UpgradeShopRequest")
local InventoryEvent = ReplicatedStorage:WaitForChild("InventoryEvent")
local CasesData = require(ReplicatedStorage:WaitForChild("CasesData"))

local GLASS = 0.04 -- плотные сапфировые панели
local COLORS = {
	bg = Color3.fromRGB(16, 42, 76),
	panel = Color3.fromRGB(20, 49, 86),
	card = Color3.fromRGB(25, 57, 95),
	card2 = Color3.fromRGB(34, 72, 113),
	border = Color3.fromRGB(93, 170, 209),
	borderSoft = Color3.fromRGB(65, 111, 157),
	text = Color3.fromRGB(239, 247, 255),
	muted = Color3.fromRGB(175, 202, 226),
	gold = Color3.fromRGB(245, 197, 96),
	blue = Color3.fromRGB(91, 197, 255),
	green = Color3.fromRGB(36, 183, 121),
	red = Color3.fromRGB(220, 75, 80),
	ice = Color3.fromRGB(184, 231, 255),
	sapphire = Color3.fromRGB(12, 39, 79),
}

local RARITY = {
	["Ширпотреб"] = Color3.fromRGB(75, 105, 255),
	["Засекреченное"] = Color3.fromRGB(211, 44, 230),
	["Тайное"] = Color3.fromRGB(235, 75, 75),
	["Редкий предмет"] = Color3.fromRGB(255, 215, 0),
}

-- Опубликованный Roblox-атлас зимнего аукциона; менять только на другой реальный Image ID.
local WINTER_ATLAS_IMAGE = "rbxassetid://137110586032183"
local WINTER_ATLAS_RECTS = {
	emblem = {offset = Vector2.new(330, 42), size = Vector2.new(375, 370)},
	crystal = {offset = Vector2.new(780, 438), size = Vector2.new(192, 212)},
	headerIce = {offset = Vector2.new(104, 708), size = Vector2.new(818, 164)},
	goldCornerLeft = {offset = Vector2.new(54, 426), size = Vector2.new(240, 236)},
	goldCornerRight = {offset = Vector2.new(294, 426), size = Vector2.new(236, 236)},
	frostCorner = {offset = Vector2.new(548, 432), size = Vector2.new(252, 230)},
}

local function normalizeWinterAtlasId(raw)
	local id = string.gsub(tostring(raw or ""), "%s+", "")
	if id == "" then return nil end
	if string.match(id, "^%d+$") then id = "rbxassetid://" .. id end
	if string.match(id, "^rbxassetid://%d+$") and id ~= "rbxassetid://0" then
		return id
	end
	return nil
end
local WINTER_ATLAS_ASSET = normalizeWinterAtlasId(WINTER_ATLAS_IMAGE)

local SHEET = "rbxassetid://79330220548847"
local CELL = 80
local CASE_ROWS = {
	Starter = 1, Rifle = 2, Elite = 3, Cyberpunk = 4,
	Shadow = 5, Magma = 6, Toxic = 7, Syndicate = 8,
	Phantom = 9, Royale = 10, Abyss = 11, Immortal = 12,
}
local durations = {
	{1800, "30 мин"},
	{3600, "1 час"},
	{7200, "2 часа"},
	{18000, "5 часов"},
	{43200, "12 часов"},
	{86400, "24 часа"},
	{172800, "48 часов"},
}

local currentInventory, listings, historyEntries = {}, {}, {}
local selectedItem, selectedDuration, selectedCurrency = nil, 1800, "Money"
local currentTab = "All"
local auctionUnlimited = false
local function feePercent(currency) return currency == "Crystals" and 15 or 10 end
local function currencySuffix(currency)
	return currency == "Crystals" and " КРИСТАЛЛОВ" or " $"
end

local uiScale = gui:FindFirstChildOfClass("UIScale") or Instance.new("UIScale")
uiScale.Parent = gui

local function updateScale()
	local cam = workspace.CurrentCamera
	if not cam then return end
	local vp = cam.ViewportSize
	if vp.X <= 0 or vp.Y <= 0 then return end
	--[[ АДАПТАЦИЯ: пол 0.62 не давал влезть на телефоне.
		Окно аукциона/обмена — 920px. На экране 390px нужно
		390*0.96/920 = 0.41; при 0.62 окно было 570px — вылезало.
		Теперь масштаб считается от самого широкого окна. ]]
	local WIDEST = 920
	local byW = (vp.X * 0.96) / WIDEST
	local byH = (vp.Y * 0.94) / 600
	local sc = math.clamp(math.min(byW, byH, 1.06), 0.30, 1.06)
	uiScale.Scale = sc
end
updateScale()
if workspace.CurrentCamera then
	workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(updateScale)
end
workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
	if workspace.CurrentCamera then
		updateScale()
		workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(updateScale)
	end
end)

local function corner(obj, radius)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius or 10)
	c.Parent = obj
	return c
end

local function stroke(obj, color, thickness, transparency)
	local s = Instance.new("UIStroke")
	s.Color = color or COLORS.border
	s.Thickness = thickness or 1.3
	s.Transparency = transparency or 0.15
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = obj
	return s
end

local function gradient(obj, topColor, bottomColor)
	local g = Instance.new("UIGradient")
	g.Color = ColorSequence.new(topColor, bottomColor)
	g.Transparency = NumberSequence.new(0)
	g.Rotation = 90
	g.Parent = obj
	return g
end

local function horizontalGradient(obj, leftColor, centerColor, rightColor)
	local g = Instance.new("UIGradient")
	g.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, leftColor),
		ColorSequenceKeypoint.new(0.52, centerColor),
		ColorSequenceKeypoint.new(1, rightColor),
	})
	g.Transparency = NumberSequence.new(0)
	g.Rotation = 0
	g.Parent = obj
	return g
end

local function winterArt(parent, name, size, pos, crop, zIndex)
	local image = Instance.new("ImageLabel")
	image.Name = name
	image.Size = size
	image.Position = pos
	image.BackgroundTransparency = 1
	image.BorderSizePixel = 0
	image.ScaleType = Enum.ScaleType.Stretch
	image.Active = false
	image.ZIndex = zIndex or 1
	if WINTER_ATLAS_ASSET and crop then
		image.Image = WINTER_ATLAS_ASSET
		image.ImageRectOffset = crop.offset
		image.ImageRectSize = crop.size
		image.Visible = true
	else
		image.Image = ""
		image.Visible = false
	end
	image.Parent = parent
	return image
end

local function bindHover(btn, normalColor, hoverColor)
	btn.AutoButtonColor = false
	btn.MouseEnter:Connect(function()
		TweenService:Create(btn, TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			BackgroundColor3 = hoverColor
		}):Play()
	end)
	btn.MouseLeave:Connect(function()
		TweenService:Create(btn, TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			BackgroundColor3 = normalColor
		}):Play()
	end)
end

local function label(parent, text, size, pos, fontSize, color, bold)
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Size = size
	l.Position = pos
	l.Font = bold and Enum.Font.GothamBold or Enum.Font.GothamMedium
	l.Text = text
	l.TextSize = fontSize or 14
	l.TextColor3 = color or COLORS.text
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.TextYAlignment = Enum.TextYAlignment.Center
	l.Parent = parent
	return l
end

local function button(parent, text, size, pos, color)
	local b = Instance.new("TextButton")
	b.Size = size
	b.Position = pos
	b.BackgroundColor3 = color or COLORS.card
	b.BorderSizePixel = 0
	b.Font = Enum.Font.GothamBold
	b.Text = text
	b.TextSize = 13
	b.TextColor3 = COLORS.text
	b.AutoButtonColor = false
	b.Parent = parent
	corner(b, 9)
	return b
end

local function skinImage(parent, item, size, pos, transparentPreview)
	local img = Instance.new("ImageLabel")
	img.Size = size
	img.Position = pos
	img.BackgroundColor3 = Color3.fromRGB(11, 14, 21)
	img.BackgroundTransparency = transparentPreview and 1 or 0
	img.BorderSizePixel = 0
	img.Image = SHEET
	img.ScaleType = Enum.ScaleType.Crop
	img.ZIndex = transparentPreview and 46 or 1
	img.Parent = parent
	corner(img, 8)
	local row, col
	local function scan(caseId)
		local c = CasesData.GetCaseById(caseId)
		if c and c.Items then
			for i, v in ipairs(c.Items) do
				if v.Name == item.Name then
					return CASE_ROWS[caseId], i
				end
			end
		end
	end
	if item.CaseId then row, col = scan(item.CaseId) end
	if not row then
		for id in pairs(CASE_ROWS) do
			row, col = scan(id)
			if row then break end
		end
	end
	if row and col then
		img.ImageRectOffset = Vector2.new((col - 1) * CELL, (row - 1) * CELL)
		img.ImageRectSize = Vector2.new(CELL, CELL)
	else
		img.Image = ""
	end
	if not transparentPreview then
		stroke(img, COLORS.borderSoft, 0.9, 0.55)
	end
	return img
end

-- Обычный Frame без клика на закрытие
local auctionBackdrop = Instance.new("Frame")
auctionBackdrop.Name = "AuctionBackdrop"
auctionBackdrop.Size = UDim2.fromScale(1, 1)
auctionBackdrop.Position = UDim2.fromScale(0, 0)
auctionBackdrop.BackgroundColor3 = Color3.fromRGB(4, 6, 11)
auctionBackdrop.BackgroundTransparency = 0.36
auctionBackdrop.BorderSizePixel = 0
auctionBackdrop.Active = true
auctionBackdrop.Visible = false
auctionBackdrop.ZIndex = 38
auctionBackdrop.Parent = gui

local openBtn = Instance.new("TextButton")
openBtn.Name = "AuctionSquareButton"
openBtn.Size = UDim2.new(0, 104, 0, 96)
openBtn.Position = UDim2.new(1, -124, 0.5, -4)
openBtn.BackgroundColor3 = COLORS.panel
openBtn.BorderSizePixel = 0
openBtn.Text = ""
openBtn.ZIndex = 20
openBtn.Parent = gui
corner(openBtn, 14)
stroke(openBtn, COLORS.gold, 1.8, 0.12)
gradient(openBtn, Color3.fromRGB(12, 45, 88), Color3.fromRGB(7, 23, 48))
bindHover(openBtn, COLORS.panel, Color3.fromRGB(32, 39, 58))

local auctionIcon = label(openBtn, "АУКЦИОН", UDim2.new(1, -8, 0, 28), UDim2.new(0, 4, 0, 23), 15, COLORS.ice, true)
auctionIcon.Font = Enum.Font.GothamBlack
auctionIcon.TextXAlignment = Enum.TextXAlignment.Center
auctionIcon.ZIndex = 21

local auctionCaption = label(openBtn, "ЗОЛОТО И ЛЁД", UDim2.new(1, -8, 0, 18), UDim2.new(0, 4, 0, 54), 9, COLORS.gold, true)
auctionCaption.TextXAlignment = Enum.TextXAlignment.Center
auctionCaption.ZIndex = 21

local main = Instance.new("Frame")
main.Name = "AuctionWindow"
main.AnchorPoint = Vector2.new(0.5, 0.5)
main.Size = UDim2.new(0, 920, 0, 596)
main.Position = UDim2.new(0.5, 0, 0.5, 0)
main.BackgroundColor3 = Color3.fromRGB(23, 52, 84)
main.BackgroundTransparency = 0
main.BorderSizePixel = 0
main.Active = true
main.Visible = false
main.ZIndex = 42
main.Parent = gui
corner(main, 18)
main.BackgroundTransparency = 0
local mainBorderStroke = stroke(main, Color3.fromRGB(80, 190, 255), 3, 0.02)
-- Main background uses an opaque sapphire fill; individual panels have their own gradients.

task.spawn(function()
	local shimmerColors = {
		{Color = Color3.fromRGB(73, 181, 255), Transparency = 0.02},
		{Color = Color3.fromRGB(220, 249, 255), Transparency = 0},
		{Color = Color3.fromRGB(74, 222, 255), Transparency = 0.02},
		{Color = Color3.fromRGB(143, 203, 255), Transparency = 0.04},
	}
	local colorIndex = 1
	while main.Parent and mainBorderStroke.Parent do
		local tween = TweenService:Create(mainBorderStroke, TweenInfo.new(1.25, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), shimmerColors[colorIndex])
		tween:Play()
		tween.Completed:Wait()
		colorIndex = colorIndex % #shimmerColors + 1
	end
end)

local innerRim = Instance.new("Frame")
innerRim.Name = "WinterIceRim"
innerRim.Size = UDim2.new(1, -10, 1, -10)
innerRim.Position = UDim2.new(0, 5, 0, 5)
innerRim.BackgroundTransparency = 1
innerRim.BorderSizePixel = 0
innerRim.Active = false
innerRim.ZIndex = 43
innerRim.Parent = main
corner(innerRim, 14)
stroke(innerRim, Color3.fromRGB(82, 193, 255), 1.15, 0.3)

local header = Instance.new("Frame")
header.Name = "WinterHeader"
header.Size = UDim2.new(1, 0, 0, 56)
header.Position = UDim2.new(0, 0, 0, 0)
header.BackgroundColor3 = COLORS.sapphire
header.BorderSizePixel = 0
header.ClipsDescendants = true
header.ZIndex = 43
header.Parent = main
corner(header, 16)
horizontalGradient(header, Color3.fromRGB(8, 36, 83), Color3.fromRGB(17, 67, 104), Color3.fromRGB(118, 79, 34))

local headerIceTrim = winterArt(header, "WinterHeaderIceTrim", UDim2.new(1, -16, 0, 22), UDim2.new(0, 8, 0, -4), WINTER_ATLAS_RECTS.headerIce, 44)
headerIceTrim.ImageTransparency = 0.16

local headerGoldLine = Instance.new("Frame")
headerGoldLine.Name = "HeaderGoldLine"
headerGoldLine.Size = UDim2.new(1, 0, 0, 2)
headerGoldLine.Position = UDim2.new(0, 0, 1, -2)
headerGoldLine.BackgroundColor3 = COLORS.gold
headerGoldLine.BorderSizePixel = 0
headerGoldLine.ZIndex = 45
headerGoldLine.Parent = header

local titleLbl = label(header, "АУКЦИОН", UDim2.new(0, 290, 0, 40), UDim2.new(0, 20, 0, 8), 22, COLORS.text, true)
titleLbl.Font = Enum.Font.GothamBlack
titleLbl.ZIndex = 46

local balanceGroup = Instance.new("Frame")
balanceGroup.Name = "CrystalBalance"
balanceGroup.Size = UDim2.fromOffset(280, 38)
balanceGroup.Position = UDim2.new(0.5, -140, 0, 9)
balanceGroup.BackgroundColor3 = Color3.fromRGB(31, 76, 119)
balanceGroup.BackgroundTransparency = 0
balanceGroup.BorderSizePixel = 0
balanceGroup.ZIndex = 45
balanceGroup.Parent = header
corner(balanceGroup, 19)
local balanceOuterStroke = stroke(balanceGroup, COLORS.gold, 1.5, 0.04)


local balanceInnerRim = Instance.new("Frame")
balanceInnerRim.Name = "BalanceIceRim"
balanceInnerRim.Size = UDim2.new(1, -4, 1, -4)
balanceInnerRim.Position = UDim2.new(0, 2, 0, 2)
balanceInnerRim.BackgroundTransparency = 1
balanceInnerRim.BorderSizePixel = 0
balanceInnerRim.Active = false
balanceInnerRim.ZIndex = 46
balanceInnerRim.Parent = balanceGroup
corner(balanceInnerRim, 16)
stroke(balanceInnerRim, COLORS.ice, 0.7, 0.28)

local balanceContent = Instance.new("Frame")
balanceContent.Name = "BalanceContents"
balanceContent.Size = UDim2.new(1, -20, 1, -4)
balanceContent.Position = UDim2.new(0, 10, 0, 2)
balanceContent.BackgroundTransparency = 1
balanceContent.BorderSizePixel = 0
balanceContent.ZIndex = 47
balanceContent.Parent = balanceGroup

local balanceLayout = Instance.new("UIListLayout")
balanceLayout.FillDirection = Enum.FillDirection.Horizontal
balanceLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
balanceLayout.VerticalAlignment = Enum.VerticalAlignment.Center
balanceLayout.SortOrder = Enum.SortOrder.LayoutOrder
balanceLayout.Padding = UDim.new(0, 7)
balanceLayout.Parent = balanceContent

local balanceGem = winterArt(balanceContent, "CrystalIcon", UDim2.fromOffset(22, 24), UDim2.new(), WINTER_ATLAS_RECTS.crystal, 48)
balanceGem.LayoutOrder = 1
local balanceLabel = label(balanceContent, "0 КРИСТАЛЛОВ", UDim2.fromOffset(160, 24), UDim2.new(), 14, COLORS.ice, true)
balanceLabel.TextXAlignment = Enum.TextXAlignment.Center
balanceLabel.TextTruncate = Enum.TextTruncate.None
balanceLabel.LayoutOrder = 2
balanceLabel.ZIndex = 48

local close = button(header, "X", UDim2.fromOffset(36, 36), UDim2.new(1, -54, 0, 10), Color3.fromRGB(219, 170, 77))
close.TextColor3 = Color3.fromRGB(31, 42, 58)
close.ZIndex = 46
stroke(close, COLORS.ice, 1.2, 0.12)
bindHover(close, Color3.fromRGB(219, 170, 77), Color3.fromRGB(245, 205, 112))

local navBackdrop = Instance.new("Frame")
navBackdrop.Name = "SapphireNavigationBackdrop"
navBackdrop.Size = UDim2.new(1, -40, 0, 52)
navBackdrop.Position = UDim2.new(0, 20, 0, 56)
navBackdrop.BackgroundColor3 = Color3.fromRGB(29, 62, 98)
navBackdrop.BackgroundTransparency = 0
navBackdrop.BorderSizePixel = 0
navBackdrop.Active = false
navBackdrop.ZIndex = 42
navBackdrop.Parent = main

-- Сплошные боковые рейки идут от внешнего края до рамки списка: без щелей и чёрных полос.
local leftSideRail = Instance.new("Frame")
leftSideRail.Name = "SapphireSideRailLeft"
leftSideRail.Size = UDim2.new(0, 20, 1, -74)
leftSideRail.Position = UDim2.new(0, 0, 0, 56)
leftSideRail.BackgroundColor3 = Color3.fromRGB(29, 62, 98)
leftSideRail.BackgroundTransparency = 0
leftSideRail.BorderSizePixel = 0
leftSideRail.Active = false
leftSideRail.ZIndex = 42
leftSideRail.Parent = main

local rightSideRail = Instance.new("Frame")
rightSideRail.Name = "SapphireSideRailRight"
rightSideRail.Size = UDim2.new(0, 20, 1, -74)
rightSideRail.Position = UDim2.new(1, -20, 0, 56)
rightSideRail.BackgroundColor3 = Color3.fromRGB(29, 62, 98)
rightSideRail.BackgroundTransparency = 0
rightSideRail.BorderSizePixel = 0
rightSideRail.Active = false
rightSideRail.ZIndex = 42
rightSideRail.Parent = main

local tabs = Instance.new("Frame")
tabs.Name = "AuctionTabs"
tabs.BackgroundTransparency = 1
tabs.Size = UDim2.new(1, -40, 0, 36)
-- Ряд навигации остаётся отдельным: 6 px ниже шапки, без перекрытия.
tabs.Position = UDim2.new(0, 20, 0, 62)
tabs.ZIndex = 44
tabs.Parent = main

local allTab = button(tabs, "ВСЕ ЛОТЫ", UDim2.fromOffset(132, 34), UDim2.new(0, 0, 0, 0), COLORS.blue)
allTab.ZIndex = 45
local myTab = button(tabs, "МОИ ЛОТЫ", UDim2.fromOffset(132, 34), UDim2.new(0, 140, 0, 0), COLORS.card)
myTab.ZIndex = 45
local historyTab = button(tabs, "ИСТОРИЯ ПРОДАЖ", UDim2.fromOffset(168, 34), UDim2.new(0, 280, 0, 0), COLORS.card)
historyTab.ZIndex = 45
local createTab = button(tabs, "+ ВЫСТАВИТЬ", UDim2.fromOffset(172, 34), UDim2.new(1, -172, 0, 0), COLORS.green)
createTab.ZIndex = 45

local allTabStroke = stroke(allTab, COLORS.ice, 1.5, 0.08)
local myTabStroke = stroke(myTab, COLORS.borderSoft, 1.1, 0.12)
local historyTabStroke = stroke(historyTab, COLORS.borderSoft, 1.1, 0.12)
local createTabStroke = stroke(createTab, COLORS.gold, 1.5, 0.06)
bindHover(createTab, COLORS.green, Color3.fromRGB(58, 208, 143))

local function updateTabStyles()
	local function styleTab(tab, tabStroke, active)
		if active then
			tab.BackgroundColor3 = Color3.fromRGB(109, 211, 255)
			tab.TextColor3 = Color3.fromRGB(8, 35, 67)
			tabStroke.Color = COLORS.ice
			tabStroke.Thickness = 1.8
			tabStroke.Transparency = 0.02
		else
			tab.BackgroundColor3 = Color3.fromRGB(10, 29, 55)
			tab.TextColor3 = COLORS.muted
			tabStroke.Color = COLORS.borderSoft
			tabStroke.Thickness = 1.1
			tabStroke.Transparency = 0.12
		end
	end
	styleTab(allTab, allTabStroke, currentTab == "All")
	styleTab(myTab, myTabStroke, currentTab == "Mine")
	styleTab(historyTab, historyTabStroke, currentTab == "History")
	createTab.BackgroundColor3 = COLORS.green
	createTab.TextColor3 = COLORS.text
	createTabStroke.Color = COLORS.gold
end
updateTabStyles()

local statusPill = Instance.new("Frame")
statusPill.Size = UDim2.new(1, -40, 0, 28)
statusPill.Position = UDim2.new(0, 20, 1, -40)
statusPill.BackgroundColor3 = Color3.fromRGB(18, 45, 79)
statusPill.BorderSizePixel = 0
statusPill.ZIndex = 43
statusPill.Parent = main
corner(statusPill, 8)
stroke(statusPill, COLORS.border, 1, 0.22)

local status = label(statusPill, "", UDim2.new(1, -16, 1, 0), UDim2.new(0, 8, 0, 0), 12, COLORS.muted, false)
status.TextTruncate = Enum.TextTruncate.AtEnd
status.ZIndex = 44

-- Подложка заполняет весь футер за статусом и перекрывает тёмные клинья у скруглений.
local footerBackdrop = Instance.new("Frame")
footerBackdrop.Name = "SapphireFooterBackdrop"
footerBackdrop.Size = UDim2.new(1, 0, 0, 44)
footerBackdrop.Position = UDim2.new(0, 0, 1, -44)
footerBackdrop.BackgroundColor3 = Color3.fromRGB(29, 62, 98)
footerBackdrop.BackgroundTransparency = 0
footerBackdrop.BorderSizePixel = 0
footerBackdrop.Active = false
footerBackdrop.ZIndex = 42
footerBackdrop.Parent = main
corner(footerBackdrop, 18)

local listBacking = Instance.new("Frame")
listBacking.Name = "ListingsSapphireBackdrop"
listBacking.Size = UDim2.new(1, -40, 1, -152)
listBacking.Position = UDim2.new(0, 20, 0, 108)
listBacking.BackgroundColor3 = Color3.fromRGB(31, 61, 98)
listBacking.BackgroundTransparency = 0
listBacking.BorderSizePixel = 0
listBacking.Active = false
listBacking.ClipsDescendants = true
listBacking.ZIndex = 43
listBacking.Parent = main
corner(listBacking, 11)
stroke(listBacking, COLORS.ice, 1.25, 0.12)
local listBackingGradient = gradient(listBacking, Color3.fromRGB(39, 76, 117), Color3.fromRGB(24, 49, 81))
listBackingGradient.Transparency = NumberSequence.new(0)

-- Ледяная фактура выровнена по внутренней рамке; поворот учитывается в координатах углов.
local frostTopLeft = winterArt(listBacking, "SapphireFrostTopLeft", UDim2.fromOffset(190, 165), UDim2.new(0, 0, 0, 0), WINTER_ATLAS_RECTS.frostCorner, 43)
frostTopLeft.ImageTransparency = 0.72
local frostTopRight = winterArt(listBacking, "SapphireFrostTopRight", UDim2.fromOffset(190, 165), UDim2.new(1, -178, 0, 13), WINTER_ATLAS_RECTS.frostCorner, 43)
frostTopRight.Rotation = 90
frostTopRight.ImageTransparency = 0.72
local frostBottomLeft = winterArt(listBacking, "SapphireFrostBottomLeft", UDim2.fromOffset(190, 165), UDim2.new(0, -13, 1, -178), WINTER_ATLAS_RECTS.frostCorner, 43)
frostBottomLeft.Rotation = 270
frostBottomLeft.ImageTransparency = 0.72
local frostBottomRight = winterArt(listBacking, "SapphireFrostBottomRight", UDim2.fromOffset(190, 165), UDim2.new(1, -190, 1, -165), WINTER_ATLAS_RECTS.frostCorner, 43)
frostBottomRight.Rotation = 180
frostBottomRight.ImageTransparency = 0.72

local list = Instance.new("ScrollingFrame")
list.Name = "Listings"
-- Список отделён от непрозрачной сапфировой подложки, чтобы UI-скролл не выглядел чёрным.
list.Size = UDim2.new(1, -40, 1, -152)
list.Position = UDim2.new(0, 20, 0, 108)
list.BackgroundColor3 = Color3.fromRGB(30, 70, 115)
list.BackgroundTransparency = 1
list.BorderSizePixel = 0
list.ScrollBarThickness = 5
list.ScrollBarImageColor3 = COLORS.ice
list.CanvasSize = UDim2.new()
list.Parent = main
list.ZIndex = 43
corner(list, 11)

-- Крупные золотые уголки убраны: оставлена только мягкая ледяная фактура под списком.
local emptyState = Instance.new("Frame")
emptyState.Name = "AuctionEmptyState"
emptyState.Size = list.Size
emptyState.Position = list.Position
emptyState.BackgroundTransparency = 1
emptyState.BorderSizePixel = 0
emptyState.Active = false
emptyState.Visible = false
emptyState.ZIndex = 44
emptyState.Parent = main

local emptyArt = winterArt(emptyState, "AuctionEmptyEmblem", UDim2.fromOffset(156, 154), UDim2.new(0.5, -78, 0, 48), WINTER_ATLAS_RECTS.emblem, 45)
local emptyTitle = label(emptyState, "НА АУКЦИОНЕ ПОКА ПУСТО", UDim2.new(1, -36, 0, 32), UDim2.new(0, 18, 0, 218), 18, COLORS.ice, true)
emptyTitle.TextXAlignment = Enum.TextXAlignment.Center
emptyTitle.TextWrapped = true
emptyTitle.ZIndex = 45
local emptySubtitle = label(emptyState, "Выставь первый предмет!", UDim2.new(1, -60, 0, 38), UDim2.new(0, 30, 0, 252), 14, COLORS.text, false)
emptySubtitle.TextXAlignment = Enum.TextXAlignment.Center
emptySubtitle.TextWrapped = true
emptySubtitle.ZIndex = 45

local function showEmptyState(visible, title, subtitle)
	emptyState.Visible = visible
	if not visible then return end
	emptyTitle.Text = title or "НА АУКЦИОНЕ ПОКА ПУСТО"
	emptySubtitle.Text = subtitle or "Выставь первый предмет!"
	local hasEmblem = WINTER_ATLAS_ASSET ~= nil
	emptyArt.Visible = hasEmblem
	local titleY = hasEmblem and 218 or 164
	emptyTitle.Position = UDim2.new(0, 18, 0, titleY)
	emptySubtitle.Position = UDim2.new(0, 30, 0, titleY + 34)
end

local listPad = Instance.new("UIPadding")
listPad.PaddingTop = UDim.new(0, 8)
listPad.PaddingBottom = UDim.new(0, 8)
listPad.PaddingLeft = UDim.new(0, 8)
listPad.PaddingRight = UDim.new(0, 8)
listPad.Parent = list

local grid = Instance.new("UIGridLayout")
grid.CellSize = UDim2.fromOffset(206, 288)
grid.CellPadding = UDim2.fromOffset(10, 10)
grid.SortOrder = Enum.SortOrder.LayoutOrder
grid.Parent = list

local create = Instance.new("Frame")
create.Name = "CreateListing"
create.AnchorPoint = Vector2.new(0.5, 0.5)
create.Size = UDim2.new(0, 610, 0, 508)
create.Position = UDim2.new(0.5, 0, 0.5, 0)
create.BackgroundColor3 = COLORS.panel
create.BackgroundTransparency = GLASS
create.BorderSizePixel = 0
create.Active = true
create.Visible = false
create.ZIndex = 70
create.Parent = gui
corner(create, 16)
stroke(create, COLORS.gold, 2, 0.08)
gradient(create, Color3.fromRGB(16, 45, 82), Color3.fromRGB(9, 30, 60))

local createTitle = label(create, "ВЫСТАВИТЬ ПРЕДМЕТ", UDim2.new(1, -70, 0, 38), UDim2.new(0, 18, 0, 10), 19, COLORS.gold, true)
createTitle.Font = Enum.Font.GothamBlack
createTitle.ZIndex = 71

local createClose = button(create, "X", UDim2.fromOffset(32, 32), UDim2.new(1, -46, 0, 12), COLORS.red)
createClose.ZIndex = 72
bindHover(createClose, COLORS.red, Color3.fromRGB(238, 90, 96))

label(create, "1. Выбери предмет из инвентаря", UDim2.new(1, -32, 0, 22), UDim2.new(0, 18, 0, 52), 12, COLORS.muted, true).ZIndex = 71

local invList = Instance.new("ScrollingFrame")
invList.Size = UDim2.new(1, -36, 0, 188)
invList.Position = UDim2.new(0, 18, 0, 78)
invList.BackgroundColor3 = Color3.fromRGB(11, 34, 68)
invList.BorderSizePixel = 0
invList.ScrollBarThickness = 5
invList.Parent = create
invList.ZIndex = 71
corner(invList, 10)
stroke(invList, COLORS.ice, 1.1, 0.32)

local invPad = Instance.new("UIPadding")
invPad.PaddingTop = UDim.new(0, 6)
invPad.PaddingBottom = UDim.new(0, 6)
invPad.PaddingLeft = UDim.new(0, 6)
invPad.PaddingRight = UDim.new(0, 6)
invPad.Parent = invList

local invLayout = Instance.new("UIListLayout")
invLayout.Padding = UDim.new(0, 6)
invLayout.Parent = invList

label(create, "2. Цена и валюта (минимум — рыночная стоимость)", UDim2.new(1, -36, 0, 22), UDim2.new(0, 18, 0, 274), 12, COLORS.muted, true).ZIndex = 71

local priceBox = Instance.new("TextBox")
priceBox.Size = UDim2.new(0, 180, 0, 36)
priceBox.Position = UDim2.new(0, 18, 0, 300)
priceBox.BackgroundColor3 = Color3.fromRGB(11, 34, 68)
priceBox.BorderSizePixel = 0
priceBox.Font = Enum.Font.GothamBold
priceBox.TextSize = 15
priceBox.TextColor3 = COLORS.text
priceBox.PlaceholderText = "Цена"
priceBox.PlaceholderColor3 = COLORS.muted
priceBox.Text = ""
priceBox.ClearTextOnFocus = false
priceBox.Parent = create
priceBox.ZIndex = 72
corner(priceBox, 8)
stroke(priceBox, COLORS.border, 1.1, 0.2)

local moneyBtn = button(create, "МОНЕТЫ $", UDim2.fromOffset(124, 36), UDim2.new(0, 208, 0, 300), COLORS.blue)
moneyBtn.ZIndex = 72
local crystalBtn = button(create, "КРИСТАЛЛЫ", UDim2.fromOffset(138, 36), UDim2.new(0, 342, 0, 300), COLORS.card)
crystalBtn.ZIndex = 72

label(create, "3. Срок объявления", UDim2.new(1, -36, 0, 22), UDim2.new(0, 18, 0, 346), 12, COLORS.muted, true).ZIndex = 71

local durationButtons = {}
for i, d in ipairs(durations) do
	local x = (i - 1) % 3
	local y = math.floor((i - 1) / 3)
	local b = button(create, d[2], UDim2.fromOffset(122, 34), UDim2.new(0, 18 + x * 130, 0, 372 + y * 40), d[1] == selectedDuration and COLORS.gold or COLORS.card)
	b.ZIndex = 72
	durationButtons[i] = b
end

local customDurationLabel = label(create, "СВОЙ СРОК (МИН.)", UDim2.fromOffset(172, 20), UDim2.new(0, 418, 0, 346), 10, COLORS.gold, true)
customDurationLabel.ZIndex = 72
customDurationLabel.Visible = false

local customDurationBox = Instance.new("TextBox")
customDurationBox.Size = UDim2.fromOffset(174, 74)
customDurationBox.Position = UDim2.new(0, 418, 0, 372)
customDurationBox.BackgroundColor3 = COLORS.bg
customDurationBox.BorderSizePixel = 0
customDurationBox.Font = Enum.Font.GothamBold
customDurationBox.TextSize = 14
customDurationBox.TextColor3 = COLORS.text
customDurationBox.PlaceholderText = "1–2880 минут"
customDurationBox.PlaceholderColor3 = COLORS.muted
customDurationBox.Text = ""
customDurationBox.ClearTextOnFocus = false
customDurationBox.Parent = create
customDurationBox.ZIndex = 72
customDurationBox.Visible = false
corner(customDurationBox, 8)
stroke(customDurationBox, COLORS.borderSoft, 1.1, 0.25)

local marketInfo = label(create, "Сначала выбери предмет • комиссия 10% за монеты / 15% за кристаллы", UDim2.new(1, -198, 0, 26), UDim2.new(0, 18, 1, -46), 11, COLORS.muted, false)
marketInfo.TextTruncate = Enum.TextTruncate.AtEnd
marketInfo.ZIndex = 72

local publish = button(create, "ВЫСТАВИТЬ", UDim2.fromOffset(156, 38), UDim2.new(1, -174, 1, -52), COLORS.green)
publish.ZIndex = 72
bindHover(publish, COLORS.green, Color3.fromRGB(80, 222, 140))

-- Обычный Frame без клика на закрытие
local detailsOverlay = Instance.new("Frame")
detailsOverlay.Name = "AuctionDetailsOverlay"
detailsOverlay.Size = UDim2.fromScale(1, 1)
detailsOverlay.Position = UDim2.fromScale(0, 0)
detailsOverlay.BackgroundColor3 = Color3.fromRGB(4, 6, 11)
detailsOverlay.BackgroundTransparency = 0.42
detailsOverlay.BorderSizePixel = 0
detailsOverlay.Active = true
detailsOverlay.Visible = false
detailsOverlay.Parent = gui
detailsOverlay.ZIndex = 89

local details = Instance.new("Frame")
details.Name = "AuctionItemDetails"
details.AnchorPoint = Vector2.new(0.5, 0.5)
details.Size = UDim2.new(0, 560, 0, 520)
details.Position = UDim2.new(0.5, 0, 0.5, 0)
details.BackgroundColor3 = Color3.fromRGB(30, 58, 95)
details.BackgroundTransparency = 0
details.BorderSizePixel = 0
details.Active = true
details.Visible = false
details.Parent = gui
details.ZIndex = 90
corner(details, 16)
gradient(details, Color3.fromRGB(30, 58, 95), Color3.fromRGB(11, 22, 38)) -- #1E3A5F -> #0B1626

local detailsStroke = stroke(details, Color3.fromRGB(186, 230, 253), 2.5, 0.08)
local detailsStrokeGradient = Instance.new("UIGradient")
detailsStrokeGradient.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(186, 230, 253)), -- #BAE6FD
	ColorSequenceKeypoint.new(1, Color3.fromRGB(29, 78, 216)), -- #1D4ED8
})
detailsStrokeGradient.Rotation = 90
detailsStrokeGradient.Parent = detailsStroke

local detailsGlassSheen = Instance.new("Frame")
detailsGlassSheen.Name = "DetailsGlassSheen"
detailsGlassSheen.Size = UDim2.fromScale(1, 1)
detailsGlassSheen.Position = UDim2.fromScale(0, 0)
detailsGlassSheen.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
detailsGlassSheen.BackgroundTransparency = 0.94
detailsGlassSheen.BorderSizePixel = 0
detailsGlassSheen.Active = false
detailsGlassSheen.ZIndex = 91
detailsGlassSheen.Parent = details
corner(detailsGlassSheen, 16)
local detailsSheenGradient = Instance.new("UIGradient")
detailsSheenGradient.Color = ColorSequence.new(Color3.fromRGB(255, 255, 255), Color3.fromRGB(255, 255, 255))
detailsSheenGradient.Transparency = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 1),
	NumberSequenceKeypoint.new(0.54, 1),
	NumberSequenceKeypoint.new(0.62, 0.72),
	NumberSequenceKeypoint.new(0.68, 0.48),
	NumberSequenceKeypoint.new(0.75, 0.84),
	NumberSequenceKeypoint.new(1, 1),
})
detailsSheenGradient.Rotation = 25
detailsSheenGradient.Parent = detailsGlassSheen

local detailsHeader = Instance.new("Frame")
detailsHeader.Name = "DetailsWinterHeader"
detailsHeader.Size = UDim2.new(1, 0, 0, 52)
detailsHeader.Position = UDim2.new(0, 0, 0, 0)
detailsHeader.BackgroundColor3 = Color3.fromRGB(15, 41, 74)
detailsHeader.BorderSizePixel = 0
detailsHeader.ClipsDescendants = true
detailsHeader.ZIndex = 92
detailsHeader.Parent = details
corner(detailsHeader, 16)
horizontalGradient(detailsHeader, Color3.fromRGB(15, 41, 74), Color3.fromRGB(20, 58, 87), Color3.fromRGB(32, 68, 94))

local detailsHeaderDivider = Instance.new("Frame")
detailsHeaderDivider.Name = "DetailsIceGoldDivider"
detailsHeaderDivider.Size = UDim2.new(1, 0, 0, 2)
detailsHeaderDivider.Position = UDim2.new(0, 0, 1, -2)
detailsHeaderDivider.BackgroundColor3 = COLORS.ice
detailsHeaderDivider.BorderSizePixel = 0
detailsHeaderDivider.ZIndex = 93
detailsHeaderDivider.Parent = detailsHeader
local detailsDividerGradient = Instance.new("UIGradient")
detailsDividerGradient.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0, COLORS.ice),
	ColorSequenceKeypoint.new(0.55, Color3.fromRGB(245, 197, 96)),
	ColorSequenceKeypoint.new(1, COLORS.ice),
})
detailsDividerGradient.Rotation = 0
detailsDividerGradient.Parent = detailsHeaderDivider

local detailsTitle = label(detailsHeader, "ПОДРОБНОСТИ ПРЕДМЕТА", UDim2.new(1, -70, 0, 38), UDim2.new(0, 18, 0, 6), 18, COLORS.ice, true)
detailsTitle.Font = Enum.Font.GothamBlack
detailsTitle.ZIndex = 93

local detailsClose = button(detailsHeader, "X", UDim2.fromOffset(32, 32), UDim2.new(1, -46, 0, 10), Color3.fromRGB(25, 66, 105))
detailsClose.TextColor3 = COLORS.ice
detailsClose.ZIndex = 94
stroke(detailsClose, COLORS.ice, 1, 0.2)
bindHover(detailsClose, Color3.fromRGB(25, 66, 105), Color3.fromRGB(46, 112, 157))

local detailsImageAuraOuter = Instance.new("Frame")
detailsImageAuraOuter.Name = "DetailsRarityAuraOuter"
detailsImageAuraOuter.Size = UDim2.fromOffset(164, 164)
detailsImageAuraOuter.Position = UDim2.new(0, 14, 0, 52)
detailsImageAuraOuter.BackgroundColor3 = Color3.fromRGB(125, 175, 225)
detailsImageAuraOuter.BackgroundTransparency = 0.91
detailsImageAuraOuter.BorderSizePixel = 0
detailsImageAuraOuter.ZIndex = 92
detailsImageAuraOuter.Parent = details
corner(detailsImageAuraOuter, 82)

local detailsImageAuraInner = Instance.new("Frame")
detailsImageAuraInner.Name = "DetailsRarityAuraInner"
detailsImageAuraInner.Size = UDim2.fromOffset(132, 132)
detailsImageAuraInner.Position = UDim2.new(0, 30, 0, 68)
detailsImageAuraInner.BackgroundColor3 = Color3.fromRGB(125, 175, 225)
detailsImageAuraInner.BackgroundTransparency = 0.88
detailsImageAuraInner.BorderSizePixel = 0
detailsImageAuraInner.ZIndex = 92
detailsImageAuraInner.Parent = details
corner(detailsImageAuraInner, 66)

local detailsImagePanel = Instance.new("Frame")
detailsImagePanel.Name = "DetailsImageGlassPanel"
detailsImagePanel.Size = UDim2.fromOffset(152, 152)
detailsImagePanel.Position = UDim2.new(0, 20, 0, 58)
detailsImagePanel.BackgroundColor3 = Color3.fromRGB(24, 49, 82)
detailsImagePanel.BackgroundTransparency = 0.22
detailsImagePanel.BorderSizePixel = 0
detailsImagePanel.ZIndex = 93
detailsImagePanel.Parent = details
corner(detailsImagePanel, 12)
gradient(detailsImagePanel, Color3.fromRGB(39, 70, 105), Color3.fromRGB(12, 28, 50))
local detailsImageStroke = stroke(detailsImagePanel, COLORS.ice, 1.8, 0.08)
local detailsImageStrokeGradient = Instance.new("UIGradient")
detailsImageStrokeGradient.Color = ColorSequence.new(Color3.fromRGB(186, 230, 253), Color3.fromRGB(125, 175, 225))
detailsImageStrokeGradient.Rotation = 90
detailsImageStrokeGradient.Parent = detailsImageStroke

local detailsImage = Instance.new("ImageLabel")
detailsImage.Name = "DetailsWeaponImage"
detailsImage.Size = UDim2.fromScale(1, 1)
detailsImage.Position = UDim2.fromScale(0, 0)
detailsImage.BackgroundTransparency = 1
detailsImage.BorderSizePixel = 0
detailsImage.Image = SHEET
detailsImage.ScaleType = Enum.ScaleType.Crop
detailsImage.Parent = detailsImagePanel
detailsImage.ZIndex = 94
corner(detailsImage, 12)

local detailsName = label(details, "Предмет", UDim2.new(1, -216, 0, 28), UDim2.new(0, 188, 0, 58), 17, COLORS.text, true)
detailsName.Font = Enum.Font.GothamBlack
detailsName.TextTruncate = Enum.TextTruncate.AtEnd
detailsName.ZIndex = 94

local detailsRarity = label(details, "Редкость", UDim2.new(1, -216, 0, 24), UDim2.new(0, 188, 0, 90), 13, COLORS.gold, true)
detailsRarity.ZIndex = 94

local detailsMutation = label(details, "Мутация: нет", UDim2.new(1, -216, 0, 22), UDim2.new(0, 188, 0, 116), 12, COLORS.muted, false)
detailsMutation.ZIndex = 94

local detailsPrice = label(details, "Стоимость", UDim2.new(1, -216, 0, 24), UDim2.new(0, 188, 0, 144), 13, COLORS.text, true)
detailsPrice.ZIndex = 94

local infoBox = Instance.new("Frame")
infoBox.Name = "DetailsStatistics"
infoBox.Size = UDim2.new(1, -40, 0, 0)
infoBox.Position = UDim2.new(0, 20, 0, 214)
infoBox.BackgroundTransparency = 1
infoBox.BorderSizePixel = 0
infoBox.ZIndex = 92
infoBox.Parent = details
local infoPadding = Instance.new("UIPadding")
infoPadding.PaddingTop = UDim.new(0, 8)
infoPadding.PaddingBottom = UDim.new(0, 8)
infoPadding.PaddingLeft = UDim.new(0, 8)
infoPadding.PaddingRight = UDim.new(0, 8)
infoPadding.Parent = infoBox
local detailsRowsLayout = Instance.new("UIListLayout")
detailsRowsLayout.FillDirection = Enum.FillDirection.Vertical
detailsRowsLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
detailsRowsLayout.SortOrder = Enum.SortOrder.LayoutOrder
detailsRowsLayout.Padding = UDim.new(0, 6)
detailsRowsLayout.Parent = infoBox

local detailsBidBox = Instance.new("TextBox")
detailsBidBox.Name = "AuctionDetailsBidAmount"
detailsBidBox.Size = UDim2.fromOffset(220, 36)
detailsBidBox.Position = UDim2.new(0, 20, 0, 0)
detailsBidBox.BackgroundColor3 = Color3.fromRGB(11, 34, 68)
detailsBidBox.BorderSizePixel = 0
detailsBidBox.Font = Enum.Font.GothamBold
detailsBidBox.TextSize = 13
detailsBidBox.TextColor3 = COLORS.text
detailsBidBox.PlaceholderText = "Сумма ставки"
detailsBidBox.PlaceholderColor3 = COLORS.muted
detailsBidBox.Text = ""
detailsBidBox.ClearTextOnFocus = false
detailsBidBox.Visible = false
detailsBidBox.ZIndex = 94
detailsBidBox.Parent = details
corner(detailsBidBox, 8)
stroke(detailsBidBox, COLORS.borderSoft, 0.9, 0.42)

local detailsActionButton = button(details, "СДЕЛАТЬ СТАВКУ", UDim2.new(1, -268, 0, 36), UDim2.new(0, 248, 0, 0), COLORS.green)
detailsActionButton.Name = "AuctionDetailsAction"
detailsActionButton.Visible = false
detailsActionButton.ZIndex = 94

local detailsStatusBadge = Instance.new("Frame")
detailsStatusBadge.Name = "AuctionDetailsStatusBadge"
detailsStatusBadge.Size = UDim2.fromOffset(360, 32)
detailsStatusBadge.Position = UDim2.new(0.5, -180, 1, -44)
detailsStatusBadge.BackgroundColor3 = Color3.fromRGB(245, 158, 11) -- #F59E0B
detailsStatusBadge.BackgroundTransparency = 0.85
detailsStatusBadge.BorderSizePixel = 0
detailsStatusBadge.ZIndex = 92
detailsStatusBadge.Parent = details
corner(detailsStatusBadge, 16)
local detailsStatusStroke = stroke(detailsStatusBadge, Color3.fromRGB(251, 191, 36), 1, 0.18) -- #FBBF24

local detailsTimer = label(detailsStatusBadge, "ОСТАЛОСЬ ДО КОНЦА ТОРГОВ: --:--:--", UDim2.new(1, -16, 1, 0), UDim2.new(0, 8, 0, 0), 12, COLORS.ice, true)
detailsTimer.Name = "AuctionDetailsTimer"
detailsTimer.TextXAlignment = Enum.TextXAlignment.Center
detailsTimer.ZIndex = 94
detailsTimer:SetAttribute("ExpiresAt", 0)

local DETAILS_INFO_TOP = 214
local DETAILS_ROW_HEIGHT = 20
local DETAILS_ROW_GAP = 6

local function setDetailsRows(rows)
	for _, child in ipairs(infoBox:GetChildren()) do
		if child:IsA("Frame") then child:Destroy() end
	end
	for index, data in ipairs(rows) do
		local row = Instance.new("Frame")
		row.Name = "DetailRow"
		row.LayoutOrder = index
		row.Size = UDim2.new(1, 0, 0, DETAILS_ROW_HEIGHT)
		row.BackgroundColor3 = Color3.fromRGB(15, 35, 60) -- #0F233C
		row.BackgroundTransparency = 0.4
		row.BorderSizePixel = 0
		row.Active = false
		row.ZIndex = 93
		row.Parent = infoBox
		corner(row, 6)

		local field = label(row, tostring(data[1]), UDim2.new(0.6, -10, 1, 0), UDim2.new(0, 10, 0, 0), 11, COLORS.muted, false)
		field.TextTruncate = Enum.TextTruncate.AtEnd
		field.ZIndex = 94

		local value = label(row, tostring(data[2]), UDim2.new(0.4, -18, 1, 0), UDim2.new(0.6, 2, 0, 0), 11, data[3] or COLORS.text, true)
		value.TextXAlignment = Enum.TextXAlignment.Right
		value.TextTruncate = Enum.TextTruncate.AtEnd
		value.ZIndex = 94
	end

	local gaps = math.max(0, #rows - 1) * DETAILS_ROW_GAP
	local height = (#rows * DETAILS_ROW_HEIGHT) + gaps + 16
	infoBox.Size = UDim2.new(1, -40, 0, height)
	infoBox.Position = UDim2.new(0, 20, 0, DETAILS_INFO_TOP)
	return height
end

local function layoutDetailsModal(rowsHeight, hasAction)
	local infoBottom = DETAILS_INFO_TOP + rowsHeight
	local actionY = infoBottom + 12
	local height
	if hasAction then
		height = actionY + 36 + 12 + 32 + 12
	else
		height = infoBottom + 12 + 32 + 12
	end
	details.Size = UDim2.new(0, 560, 0, height)
	detailsStatusBadge.Position = UDim2.new(0.5, -180, 1, -44)
	return actionY
end


local function refreshAuctionUpgrade()
	local ok, result = pcall(function() return UpgradeShopRequest:InvokeServer("Get") end)
	if not ok or typeof(result) ~= "table" or not result.Upgrades then
		task.wait(0.4)
		ok, result = pcall(function() return UpgradeShopRequest:InvokeServer("Get") end)
	end
	auctionUnlimited = ok and typeof(result) == "table" and result.Upgrades
		and result.Upgrades.AuctionUnlimited and result.Upgrades.AuctionUnlimited.Owned == true or false
	customDurationLabel.Visible = auctionUnlimited
	customDurationBox.Visible = auctionUnlimited
	if auctionUnlimited then
		marketInfo.Text = "БЕЗ ОГРАНИЧЕНИЙ: любая цена • срок 1 минута – 48 часов"
		marketInfo.TextColor3 = COLORS.gold
	end
end

local function getClientMinPrice(item, currency)
	local marketPrice = math.max(1, math.floor(tonumber(item.Price) or tonumber(item.BasePrice) or 0))
	if currency == "Crystals" then
		return math.clamp(math.floor((marketPrice ^ 0.52) * 0.4), 1, 300)
	end
	return marketPrice
end

local function updateMarketInfo()
	if not selectedItem then
		if not auctionUnlimited then marketInfo.Text = "Сначала выбери предмет • комиссия 10% за монеты / 15% за кристаллы" end
		return
	end
	if auctionUnlimited then
		marketInfo.Text = "БЕЗ ОГРАНИЧЕНИЙ: минимальная цена снята • до 48 часов"
		marketInfo.TextColor3 = COLORS.gold
		return
	end
	local minimum = getClientMinPrice(selectedItem, selectedCurrency)
	local symbol = currencySuffix(selectedCurrency)
	local entered = tonumber(priceBox.Text)
	marketInfo.Text = "Минимум: " .. tostring(minimum) .. symbol .. " • комиссия " .. tostring(feePercent(selectedCurrency)) .. "%"
	marketInfo.TextColor3 = entered and entered < minimum and COLORS.red or COLORS.gold
end

local function setStatus(text, good)
	status.Text = text or ""
	status.TextColor3 = good and COLORS.green or COLORS.gold
end

local function updateBalance()
	local stats = player:FindFirstChild("leaderstats")
	local crystals = stats and stats:FindFirstChild("Crystals")
	balanceLabel.Text = tostring(crystals and crystals.Value or 0) .. " КРИСТАЛЛОВ"
end

local function watchBalances()
	local stats = player:WaitForChild("leaderstats", 20)
	if not stats then updateBalance(); return end
	local money = stats:WaitForChild("Money", 20)
	local crystals = stats:WaitForChild("Crystals", 20)
	updateBalance()
	if money then money:GetPropertyChangedSignal("Value"):Connect(updateBalance) end
	if crystals then crystals:GetPropertyChangedSignal("Value"):Connect(updateBalance) end
end
task.spawn(watchBalances)

local function invoke(action, data)
	local ok, res = pcall(function() return AuctionRequest:InvokeServer(action, data or {}) end)
	if not ok or typeof(res) ~= "table" then
		setStatus("Связь с аукционом не удалась.", false)
		return nil
	end
	if res.Message and res.Message ~= "" then setStatus(res.Message, res.Success) end
	if typeof(res.Listings) == "table" then listings = res.Listings end
	if typeof(res.History) == "table" then historyEntries = res.History end
	return res
end

local function clearList()
	for _, v in ipairs(list:GetChildren()) do
		if v:IsA("GuiObject") and v ~= grid and v ~= listPad then v:Destroy() end
	end
end

local refresh
local selectedDetailListing = nil

local function setDetailsImage(item)
	detailsImage.Image = SHEET
	local row, col
	local function scan(caseId)
		local c = CasesData.GetCaseById(caseId)
		if c and c.Items then
			for i, v in ipairs(c.Items) do
				if v.Name == item.Name then
					return CASE_ROWS[caseId], i
				end
			end
		end
	end
	if item.CaseId then row, col = scan(item.CaseId) end
	if not row then
		for id in pairs(CASE_ROWS) do
			row, col = scan(id)
			if row then break end
		end
	end
	if row and col then
		detailsImage.ImageRectOffset = Vector2.new((col - 1) * CELL, (row - 1) * CELL)
		detailsImage.ImageRectSize = Vector2.new(CELL, CELL)
	else
		detailsImage.Image = ""
	end
	local rarityGlow = RARITY[item.Rarity] or Color3.fromRGB(125, 175, 225)
	if item.Rarity == "Ширпотреб" then rarityGlow = Color3.fromRGB(125, 175, 225) end
	detailsImageAuraOuter.BackgroundColor3 = rarityGlow
	detailsImageAuraInner.BackgroundColor3 = rarityGlow
	detailsImageStrokeGradient.Color = ColorSequence.new(Color3.fromRGB(186, 230, 253), rarityGlow)
end

local function showListingDetails(entry)
	local item = entry.Item or {}
	selectedDetailListing = entry
	setDetailsImage(item)
	detailsName.Text = tostring(item.Name or "Неизвестный предмет")
	detailsRarity.Text = "Редкость: " .. tostring(item.Rarity or "не указана")
	detailsRarity.TextColor3 = RARITY[item.Rarity] or COLORS.gold
	detailsMutation.Text = "Мутация: " .. tostring(item.MutationName or "Нет") .. " • x" .. tostring(item.MutationMultiplier or 1)
	detailsPrice.Text = "Рыночная стоимость: " .. tostring(item.Price or item.BasePrice or 0) .. " $"

	local currency = currencySuffix(entry.Currency)
	local current = tonumber(entry.CurrentBid) or 0
	local start = tonumber(entry.Price or entry.StartPrice) or 0
	local currentPrice = current > 0 and current or start
	local minNext = current <= 0 and start or (current + math.max(1, math.ceil(current * 0.05)))
	local fee = math.floor(currentPrice * feePercent(entry.Currency) / 100)
	local rows = {
		{"Кейс:", tostring(item.CaseName or item.CaseId or "не указан"), COLORS.text},
		{"Базовая стоимость:", tostring(item.BasePrice or 0) .. " $", Color3.fromRGB(251, 191, 36)},
		{"Множитель мутации:", "x" .. tostring(item.MutationMultiplier or 1), COLORS.text},
		{"Стартовая цена:", tostring(start) .. currency, Color3.fromRGB(251, 191, 36)},
		{"Текущая ставка:", tostring(currentPrice) .. currency, Color3.fromRGB(251, 191, 36)},
		{"Комиссия продавца (" .. tostring(feePercent(entry.Currency)) .. "%):", tostring(fee) .. currency, Color3.fromRGB(251, 191, 36)},
		{"Следующая минимальная ставка:", tostring(minNext) .. currency, Color3.fromRGB(251, 191, 36)},
		{"Количество ставок:", tostring(entry.BidCount or 0), COLORS.text},
		{"Продавец:", tostring(entry.SellerName or "неизвестен"), COLORS.text},
		{"Текущий лидер:", tostring(entry.HighBidderName or "ставок пока нет"), COLORS.green},
		{"Окончание:", os.date("!%d.%m.%Y %H:%M UTC", tonumber(entry.ExpiresAt) or 0), COLORS.text},
	}
	local rowsHeight = setDetailsRows(rows)
	local actionY = layoutDetailsModal(rowsHeight, true)

	local isSeller = entry.SellerId == player.UserId
	detailsBidBox.Visible = not isSeller
	detailsActionButton.Visible = true
	detailsActionButton.Active = true
	detailsActionButton.TextColor3 = COLORS.text
	if isSeller then
		detailsBidBox.Text = ""
		detailsActionButton.Position = UDim2.new(0, 20, 0, actionY)
		detailsActionButton.Size = UDim2.new(1, -40, 0, 36)
		if (tonumber(entry.BidCount) or 0) > 0 then
			detailsActionButton.Text = "ИДУТ ТОРГИ"
			detailsActionButton.BackgroundColor3 = COLORS.card2
			detailsActionButton.TextColor3 = COLORS.muted
			detailsActionButton.Active = false
		else
			detailsActionButton.Text = "СНЯТЬ ЛОТ"
			detailsActionButton.BackgroundColor3 = COLORS.red
		end
	else
		detailsBidBox.Position = UDim2.new(0, 20, 0, actionY)
		detailsBidBox.Size = UDim2.fromOffset(220, 36)
		detailsBidBox.PlaceholderText = "Минимум " .. tostring(minNext) .. currency
		detailsBidBox.Text = tostring(minNext)
		detailsActionButton.Text = "СДЕЛАТЬ СТАВКУ"
		detailsActionButton.BackgroundColor3 = COLORS.green
		detailsActionButton.Position = UDim2.new(0, 248, 0, actionY)
		detailsActionButton.Size = UDim2.new(1, -268, 0, 36)
	end

	detailsStatusBadge.BackgroundColor3 = Color3.fromRGB(56, 189, 248)
	detailsStatusBadge.BackgroundTransparency = 0.88
	detailsStatusStroke.Color = COLORS.ice
	detailsStatusStroke.Transparency = 0.18
	detailsTimer.Text = "ОСТАЛОСЬ ДО КОНЦА ТОРГОВ: --:--:--"
	detailsTimer.TextColor3 = COLORS.ice
	detailsTimer:SetAttribute("ExpiresAt", tonumber(entry.ExpiresAt) or 0)
	detailsStatusBadge.Visible = true
	detailsTimer.Visible = true
	detailsOverlay.Visible = true
	details.Visible = true
end

local function showHistoryDetails(entry)
	local item = entry.Item or {}
	selectedDetailListing = nil
	detailsBidBox.Visible = false
	detailsActionButton.Visible = false
	setDetailsImage(item)
	detailsName.Text = tostring(item.Name or "Проданный предмет")
	detailsRarity.Text = "Редкость: " .. tostring(item.Rarity or "не указана")
	detailsRarity.TextColor3 = RARITY[item.Rarity] or COLORS.gold
	detailsMutation.Text = "Мутация: " .. tostring(item.MutationName or "Нет") .. " • x" .. tostring(item.MutationMultiplier or 1)
	detailsPrice.Text = "Итоговая цена: " .. tostring(entry.FinalPrice or 0) .. currencySuffix(entry.Currency)

	local commissionPercent = tonumber(entry.CommissionPercent) or 5
	local sellerPayout = entry.SellerPayout or ((entry.FinalPrice or 0) - (entry.CommissionAmount or 0))
	local completedAt = tonumber(entry.CompletedAt) and os.date("!%d.%m.%Y %H:%M UTC", entry.CompletedAt) or "неизвестна"
	local rows = {
		{"Кейс:", tostring(item.CaseName or item.CaseId or "не указан"), COLORS.text},
		{"Продавец:", tostring(entry.SellerName or "неизвестен"), COLORS.text},
		{"Покупатель:", tostring(entry.WinnerName or "неизвестен"), COLORS.green},
		{"Стартовая цена:", tostring(entry.StartPrice or 0) .. currencySuffix(entry.Currency), Color3.fromRGB(251, 191, 36)},
		{"Цена продажи:", tostring(entry.FinalPrice or 0) .. currencySuffix(entry.Currency), Color3.fromRGB(251, 191, 36)},
		{"Комиссия аукциона (" .. tostring(commissionPercent) .. "%):", tostring(entry.CommissionAmount or 0) .. currencySuffix(entry.Currency), Color3.fromRGB(251, 191, 36)},
		{"Продавец получил:", tostring(sellerPayout) .. currencySuffix(entry.Currency), COLORS.green},
		{"Количество ставок:", tostring(entry.BidCount or 0), COLORS.text},
		{"Дата продажи:", completedAt, COLORS.text},
	}
	local rowsHeight = setDetailsRows(rows)
	layoutDetailsModal(rowsHeight, false)

	detailsStatusBadge.BackgroundColor3 = Color3.fromRGB(245, 158, 11) -- #F59E0B
	detailsStatusBadge.BackgroundTransparency = 0.85
	detailsStatusStroke.Color = Color3.fromRGB(251, 191, 36)
	detailsStatusStroke.Transparency = 0.18
	detailsTimer.Text = "ЗАВЕРШЁННЫЙ АУКЦИОН"
	detailsTimer.TextColor3 = Color3.fromRGB(251, 191, 36)
	detailsTimer:SetAttribute("ExpiresAt", 0)
	detailsStatusBadge.Visible = true
	detailsTimer.Visible = true
	detailsOverlay.Visible = true
	details.Visible = true
end

detailsActionButton.MouseButton1Click:Connect(function()
	local entry = selectedDetailListing
	if not entry then return end
	if entry.SellerId == player.UserId then
		if (tonumber(entry.BidCount) or 0) > 0 then return end
		local result = invoke("Cancel", {Id = entry.Id})
		if result then
			if result.Success then
				details.Visible = false
				detailsOverlay.Visible = false
			end
			if refresh then refresh() end
		end
		return
	end

	local amount = tonumber(detailsBidBox.Text)
	if not amount then
		setStatus("Введи сумму ставки.", false)
		return
	end
	local result = invoke("Bid", {Id = entry.Id, Amount = amount})
	if result then
		if result.Success then
			details.Visible = false
			detailsOverlay.Visible = false
		end
		if refresh then refresh() end
	end
end)

local function styleAuctionCard(card)
	local iceTop = Color3.fromRGB(43, 76, 115) -- #2B4C73
	card.BackgroundColor3 = iceTop
	card.BackgroundTransparency = 0.15
	card.BorderSizePixel = 0
	card.Active = false
	corner(card, 12)
	gradient(card, iceTop, Color3.fromRGB(15, 29, 48)) -- #0F1D30

	local edgeStroke = stroke(card, Color3.fromRGB(186, 230, 253), 2, 0.1)
	local edgeGradient = Instance.new("UIGradient")
	edgeGradient.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(186, 230, 253)), -- #BAE6FD
		ColorSequenceKeypoint.new(0.55, Color3.fromRGB(56, 189, 248)), -- #38BDF8
		ColorSequenceKeypoint.new(1, Color3.fromRGB(30, 58, 95)), -- #1E3A5F
	})
	edgeGradient.Rotation = 90
	edgeGradient.Parent = edgeStroke

	local sheen = Instance.new("Frame")
	sheen.Name = "GlassDiagonalSheen"
	sheen.Size = UDim2.fromScale(1, 1)
	sheen.Position = UDim2.fromScale(0, 0)
	sheen.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	sheen.BackgroundTransparency = 0.92
	sheen.BorderSizePixel = 0
	sheen.Active = false
	sheen.ZIndex = 45
	sheen.Parent = card
	corner(sheen, 12)

	local sheenGradient = Instance.new("UIGradient")
	sheenGradient.Color = ColorSequence.new(Color3.fromRGB(255, 255, 255), Color3.fromRGB(255, 255, 255))
	sheenGradient.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.53, 1),
		NumberSequenceKeypoint.new(0.61, 0.62),
		NumberSequenceKeypoint.new(0.67, 0.42),
		NumberSequenceKeypoint.new(0.73, 0.78),
		NumberSequenceKeypoint.new(1, 1),
	})
	sheenGradient.Rotation = 30
	sheenGradient.Parent = sheen
end

local function styleCardMoreButton(more)
	more.BackgroundColor3 = Color3.fromRGB(147, 197, 253) -- #93C5FD
	local buttonGradient = Instance.new("UIGradient")
	buttonGradient.Color = ColorSequence.new(Color3.fromRGB(147, 197, 253), Color3.fromRGB(96, 165, 250)) -- #60A5FA
	buttonGradient.Transparency = NumberSequence.new(0)
	buttonGradient.Rotation = 90
	buttonGradient.Parent = more
	stroke(more, Color3.fromRGB(219, 242, 255), 1, 0.18)
end

local function renderHistory()
	clearList()
	list.CanvasPosition = Vector2.new()
	grid.CellSize = UDim2.fromOffset(260, 360)
	grid.HorizontalAlignment = Enum.HorizontalAlignment.Center
	local shown = 0
	for _, entry in ipairs(historyEntries) do
		shown += 1
		local card = Instance.new("Frame")
		card.LayoutOrder = shown
		card.Parent = list
		card.ZIndex = 44
		styleAuctionCard(card)

		local item = entry.Item or {}
		skinImage(card, item, UDim2.fromOffset(156, 156), UDim2.new(0.5, -78, 0, 8), true)

		local name = label(card, tostring(item.Name or "Предмет"), UDim2.new(1, -20, 0, 24), UDim2.new(0, 10, 0, 168), 13, COLORS.text, true)
		name.ZIndex = 46
		name.TextXAlignment = Enum.TextXAlignment.Center
		name.TextTruncate = Enum.TextTruncate.AtEnd

		local sold = label(card, "ПРОДАНО ЗА (ДО КОМИССИИ)", UDim2.new(1, -20, 0, 16), UDim2.new(0, 10, 0, 195), 10, COLORS.muted, true)
		sold.ZIndex = 46
		sold.TextXAlignment = Enum.TextXAlignment.Center

		local amount = label(card, tostring(entry.FinalPrice or 0) .. currencySuffix(entry.Currency), UDim2.new(1, -20, 0, 26), UDim2.new(0, 10, 0, 214), 17, COLORS.gold, true)
		amount.ZIndex = 46
		amount.TextXAlignment = Enum.TextXAlignment.Center
		amount.TextTruncate = Enum.TextTruncate.AtEnd

		local buyer = label(card, "Победитель: " .. tostring(entry.WinnerName or "?"), UDim2.new(1, -20, 0, 18), UDim2.new(0, 10, 0, 242), 11, COLORS.green, true)
		buyer.ZIndex = 46
		buyer.TextXAlignment = Enum.TextXAlignment.Center
		buyer.TextTruncate = Enum.TextTruncate.AtEnd

		local count = label(card, "Ставок: " .. tostring(entry.BidCount or 0), UDim2.new(1, -20, 0, 16), UDim2.new(0, 10, 0, 262), 10, COLORS.muted, false)
		count.ZIndex = 46
		count.TextXAlignment = Enum.TextXAlignment.Center

		local payout = entry.SellerPayout or ((entry.FinalPrice or 0) - (entry.CommissionAmount or 0))
		local net = label(card, "Продавцу: " .. tostring(payout) .. currencySuffix(entry.Currency), UDim2.new(1, -20, 0, 18), UDim2.new(0, 10, 0, 280), 11, COLORS.gold, true)
		net.ZIndex = 46
		net.TextXAlignment = Enum.TextXAlignment.Center
		net.TextTruncate = Enum.TextTruncate.AtEnd

		local more = button(card, "ПОДРОБНЕЕ", UDim2.new(1, -24, 0, 36), UDim2.new(0, 12, 1, -48), COLORS.blue)
		styleCardMoreButton(more)
		more.ZIndex = 46
		more.MouseButton1Click:Connect(function() showHistoryDetails(entry) end)
	end
	list.CanvasSize = UDim2.new(0, 0, 0, math.ceil(shown / 3) * 370 + 16)
	if shown == 0 then
		showEmptyState(true, "ЗАВЕРШЁННЫХ ПРОДАЖ ПОКА НЕТ", "Здесь появятся завершённые аукционы.")
		setStatus("", true)
	else
		showEmptyState(false)
	end
end

local function renderListings()
	clearList()
	list.CanvasPosition = Vector2.new()
	grid.CellSize = UDim2.fromOffset(206, 288)
	grid.HorizontalAlignment = Enum.HorizontalAlignment.Center
	local shown = 0
	for _, entry in ipairs(listings) do
		if currentTab == "All" or entry.SellerId == player.UserId then
			shown += 1
			local card = Instance.new("Frame")
			card.LayoutOrder = shown
			card.Parent = list
			card.ZIndex = 44
			styleAuctionCard(card)

			local item = entry.Item or {}
			skinImage(card, item, UDim2.fromOffset(146, 146), UDim2.new(0.5, -73, 0, 8), true)

			local itemName = label(card, tostring(item.Name or "Предмет"), UDim2.new(1, -16, 0, 26), UDim2.new(0, 8, 0, 160), 13, COLORS.text, true)
			itemName.ZIndex = 46
			itemName.TextXAlignment = Enum.TextXAlignment.Center
			itemName.TextTruncate = Enum.TextTruncate.AtEnd

			local currentBid = tonumber(entry.CurrentBid) or 0
			local shownBid = currentBid > 0 and currentBid or (tonumber(entry.Price) or 0)
			local price = label(card, tostring(shownBid) .. currencySuffix(entry.Currency), UDim2.new(1, -16, 0, 30), UDim2.new(0, 8, 0, 192), 16, COLORS.gold, true)
			price.ZIndex = 46
			price.TextXAlignment = Enum.TextXAlignment.Center
			price.TextTruncate = Enum.TextTruncate.AtEnd

			local more = button(card, "ПОДРОБНЕЕ", UDim2.new(1, -20, 0, 32), UDim2.new(0, 10, 1, -42), COLORS.blue)
			styleCardMoreButton(more)
			more.ZIndex = 46
			more.MouseButton1Click:Connect(function() showListingDetails(entry) end)
		end
	end
	list.CanvasSize = UDim2.new(0, 0, 0, math.ceil(shown / 4) * 298 + 16)
	if shown == 0 then
		if currentTab == "Mine" then
			showEmptyState(true, "У ТЕБЯ ПОКА НЕТ АКТИВНЫХ ЛОТОВ", "Выставь предмет, чтобы начать торги.")
		else
			showEmptyState(true, "НА АУКЦИОНЕ ПОКА ПУСТО", "Выставь первый предмет!")
		end
		setStatus("", true)
	else
		showEmptyState(false)
	end
end

refresh = function()
	if currentTab == "History" then
		local r = invoke("History", {})
		if r then renderHistory() end
	else
		local r = invoke("Get", {})
		if r then renderListings() end
	end
end

local function rebuildInventoryPicker()
	for _, v in ipairs(invList:GetChildren()) do
		if v:IsA("GuiObject") and v ~= invLayout and v ~= invPad then v:Destroy() end
	end
	selectedItem = nil
	marketInfo.Text = "Сначала выбери предмет"
	for _, item in ipairs(currentInventory) do
		local row = button(invList, "", UDim2.new(1, -4, 0, 52), UDim2.new(), COLORS.card)
		row.Text = ""
		row.ZIndex = 73
		skinImage(row, item, UDim2.fromOffset(42, 42), UDim2.new(0, 5, 0.5, -21))
		local t = label(row, item.Name .. " • " .. tostring(item.Price or 0) .. "$", UDim2.new(1, -56, 1, 0), UDim2.new(0, 54, 0, 0), 12, COLORS.text, true)
		t.TextTruncate = Enum.TextTruncate.AtEnd
		t.ZIndex = 74
		row.MouseButton1Click:Connect(function()
			selectedItem = item
			priceBox.Text = tostring(auctionUnlimited and 1 or getClientMinPrice(item, selectedCurrency))
			updateMarketInfo()
			for _, other in ipairs(invList:GetChildren()) do
				if other:IsA("TextButton") then other.BackgroundColor3 = COLORS.card end
			end
			row.BackgroundColor3 = Color3.fromRGB(53, 70, 88)
		end)
	end
	invList.CanvasSize = UDim2.new(0, 0, 0, #currentInventory * 58 + 12)
end

local function selectCurrency(currency)
	selectedCurrency = currency
	moneyBtn.BackgroundColor3 = currency == "Money" and COLORS.blue or COLORS.card
	crystalBtn.BackgroundColor3 = currency == "Crystals" and Color3.fromRGB(120, 90, 205) or COLORS.card
	if selectedItem then
		priceBox.Text = tostring(auctionUnlimited and (tonumber(priceBox.Text) or 1) or getClientMinPrice(selectedItem, selectedCurrency))
	end
	updateMarketInfo()
end

moneyBtn.MouseButton1Click:Connect(function() selectCurrency("Money") end)
crystalBtn.MouseButton1Click:Connect(function() selectCurrency("Crystals") end)

for i, d in ipairs(durations) do
	durationButtons[i].MouseButton1Click:Connect(function()
		selectedDuration = d[1]
		customDurationBox.Text = ""
		for j, dd in ipairs(durations) do
			durationButtons[j].BackgroundColor3 = dd[1] == selectedDuration and COLORS.gold or COLORS.card
		end
	end)
end

customDurationBox:GetPropertyChangedSignal("Text"):Connect(function()
	if customDurationBox.Text ~= "" then
		for _, b in ipairs(durationButtons) do b.BackgroundColor3 = COLORS.card end
	end
end)

priceBox:GetPropertyChangedSignal("Text"):Connect(updateMarketInfo)

publish.MouseButton1Click:Connect(function()
	if not selectedItem then setStatus("Сначала выбери предмет.", false); return end
	local price = tonumber(priceBox.Text)
	if not price or price ~= math.floor(price) or price < 1 then
		setStatus("Введи целую сумму больше нуля.", false)
		return
	end
	if not auctionUnlimited and price < getClientMinPrice(selectedItem, selectedCurrency) then
		setStatus("Цена ниже минимальной для этого предмета.", false)
		return
	end
	local duration = selectedDuration
	if auctionUnlimited and customDurationBox.Text ~= "" then
		local minutes = tonumber(customDurationBox.Text)
		if not minutes or minutes ~= math.floor(minutes) or minutes < 1 or minutes > 2880 then
			setStatus("Срок: от 1 до 2880 минут (48 часов).", false)
			return
		end
		duration = minutes * 60
	end
	local r = invoke("List", {Uid = selectedItem.Uid, Price = price, Currency = selectedCurrency, Duration = duration})
	if r and r.Success then create.Visible = false; priceBox.Text = ""; refresh() end
end)

createTab.MouseButton1Click:Connect(function()
	rebuildInventoryPicker()
	refreshAuctionUpgrade()
	create.Visible = true
end)

createClose.MouseButton1Click:Connect(function() create.Visible = false end)

allTab.MouseButton1Click:Connect(function()
	currentTab = "All"
	updateTabStyles()
	refresh()
end)

myTab.MouseButton1Click:Connect(function()
	currentTab = "Mine"
	updateTabStyles()
	refresh()
end)

historyTab.MouseButton1Click:Connect(function()
	currentTab = "History"
	updateTabStyles()
	refresh()
end)

local function closeCaseModalsForAuction()
	local caseModalNames = {"CaseSelectorModal", "CaseOpeningPanel", "InventoryModal", "SkinDetailsOverlay", "AdminPanelPro"}
	for _, screen in ipairs(playerGui:GetChildren()) do
		if screen:IsA("ScreenGui") and screen ~= gui then
			local router = screen:FindFirstChild("CaseModalRouter", true)
			if router and router:IsA("BindableEvent") then
				router:Fire("CloseForExternalWindow")
			else
				for _, name in ipairs(caseModalNames) do
					local modal = screen:FindFirstChild(name, true)
					if modal and modal:IsA("GuiObject") then modal.Visible = false end
				end
				local back = screen:FindFirstChild("ModalBackdrop", true)
				if back and back:IsA("GuiObject") then back.Visible = false end
			end
		end
	end
end

local function setAuctionOpen(isOpen)
	if isOpen then closeCaseModalsForAuction() end
	main.Visible = isOpen
	auctionBackdrop.Visible = isOpen
	if not isOpen then
		create.Visible = false
		details.Visible = false
		detailsOverlay.Visible = false
	end
	openBtn.Visible = not isOpen
	if isOpen then updateBalance(); refresh() end
end

local auctionModalRouter = gui:FindFirstChild("AuctionModalRouter")
if not (auctionModalRouter and auctionModalRouter:IsA("BindableEvent")) then
	if auctionModalRouter then auctionModalRouter:Destroy() end
	auctionModalRouter = Instance.new("BindableEvent")
	auctionModalRouter.Name = "AuctionModalRouter"
	auctionModalRouter.Parent = gui
end
auctionModalRouter.Event:Connect(function(action)
	if action == "Open" then
		setAuctionOpen(true)
	elseif action == "Close" then
		setAuctionOpen(false)
	elseif action == "Toggle" then
		setAuctionOpen(not main.Visible)
	end
end)

openBtn.MouseButton1Click:Connect(function()
	setAuctionOpen(not main.Visible)
end)

local function closeDetails()
	details.Visible = false
	detailsOverlay.Visible = false
end

detailsClose.MouseButton1Click:Connect(closeDetails)

UserInputService.InputBegan:Connect(function(input, processed)
	if processed then return end
	if input.KeyCode == Enum.KeyCode.Escape then
		if details.Visible then
			closeDetails()
		elseif create.Visible then
			create.Visible = false
		elseif main.Visible then
			setAuctionOpen(false)
		end
	end
end)

close.MouseButton1Click:Connect(function()
	closeDetails()
	setAuctionOpen(false)
end)

InventoryEvent.OnClientEvent:Connect(function(mode, items)
	if mode == "Sync" and typeof(items) == "table" then currentInventory = items end
end)

task.spawn(function()
	local lastRefreshAt = os.clock()
	while true do
		task.wait(1)
		if details.Visible then
			local expiry = tonumber(detailsTimer:GetAttribute("ExpiresAt")) or 0
			if expiry > 0 then
				local left = math.max(0, expiry - os.time())
				detailsTimer.Text = string.format("ДО КОНЦА ТОРГОВ: %02d:%02d:%02d", math.floor(left / 3600), math.floor((left % 3600) / 60), left % 60)
				detailsTimer.TextColor3 = left <= 60 and COLORS.red or COLORS.gold
			end
		end
		if main.Visible then
			for _, card in ipairs(list:GetChildren()) do
				local timer = card:FindFirstChild("AuctionTimer", true)
				if timer then
					local remaining = math.max(0, (tonumber(timer:GetAttribute("ExpiresAt")) or os.time()) - os.time())
					timer.Text = string.format("ОСТАЛОСЬ %02d:%02d:%02d", math.floor(remaining / 3600), math.floor((remaining % 3600) / 60), remaining % 60)
					if remaining <= 60 then timer.TextColor3 = COLORS.red end
				end
			end
		end
		if main.Visible and not create.Visible and os.clock() - lastRefreshAt >= 10 then
			lastRefreshAt = os.clock()
			refresh()
		end
	end
end)