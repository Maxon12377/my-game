--[[
	AuctionClient.lua  («AuctionClient» — клиент аукциона CaseAuctionGui)
	Тип: LocalScript
	Где лежит: StarterPlayer > StarterPlayerScripts (создаёт/переиспользует ScreenGui "CaseAuctionGui", DisplayOrder 50)
	Назначение: окно аукциона — вкладки «ВСЕ ЛОТЫ / МОИ ЛОТЫ / ИСТОРИЯ ПРОДАЖ / ВЫСТАВИТЬ»,
	сетка карточек лотов 206×288 (UIGridLayout, 4 в ряд), ставки (Bid с шагом +5%),
	снятие своего лота, история продаж, окно деталей с таймером до конца торгов,
	создание лота: предмет из инвентаря + цена (мин. по рынку) + валюта $/♦ + срок 30м…48ч,
	кастомный срок 1–2880 мин при купленном AuctionUnlimited.
	Реплики: AuctionRequest (RF: Get / History / Bid / Cancel / List), UpgradeShopRequest (RF: Get),
	InventoryEvent (RE: "Sync"), leaderstats.Money/Crystals.
	Иконки: СВОЙ атлас rbxassetid://79330220548847, CELL 80, CASE_ROWS (12 кейсов) — НЕ IconsAtlas.
	Комиссия: 10% $ / 15% ♦. Мин. цена кристаллами: clamp(floor(price^0.52 * 0.4), 1, 300).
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

local GLASS = 0.34 -- прозрачность окон
local COLORS = {
	bg = Color3.fromRGB(13, 16, 24),
	panel = Color3.fromRGB(19, 23, 34),
	card = Color3.fromRGB(27, 32, 46),
	card2 = Color3.fromRGB(36, 43, 60),
	border = Color3.fromRGB(64, 75, 102),
	borderSoft = Color3.fromRGB(46, 54, 75),
	text = Color3.fromRGB(245, 248, 255),
	muted = Color3.fromRGB(156, 168, 192),
	gold = Color3.fromRGB(255, 205, 85),
	blue = Color3.fromRGB(76, 174, 255),
	green = Color3.fromRGB(65, 205, 125),
	red = Color3.fromRGB(220, 75, 80),
}

local RARITY = {
	["Ширпотреб"] = Color3.fromRGB(75, 105, 255),
	["Засекреченное"] = Color3.fromRGB(211, 44, 230),
	["Тайное"] = Color3.fromRGB(235, 75, 75),
	["Редкий предмет"] = Color3.fromRGB(255, 215, 0),
}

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
	g.Rotation = 90
	g.Parent = obj
	return g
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

local function skinImage(parent, item, size, pos)
	local img = Instance.new("ImageLabel")
	img.Size = size
	img.Position = pos
	img.BackgroundColor3 = Color3.fromRGB(11, 14, 21)
	img.BorderSizePixel = 0
	img.Image = SHEET
	img.ScaleType = Enum.ScaleType.Crop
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
	stroke(img, RARITY[item.Rarity] or COLORS.muted, 1.3, 0.2)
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
gradient(openBtn, Color3.fromRGB(29, 35, 52), Color3.fromRGB(16, 20, 30))
bindHover(openBtn, COLORS.panel, Color3.fromRGB(32, 39, 58))

local auctionIcon = label(openBtn, "⚖", UDim2.new(1, 0, 0.44, 0), UDim2.new(0, 0, 0, 8), 25, COLORS.text, true)
auctionIcon.Font = Enum.Font.GothamBlack
auctionIcon.TextXAlignment = Enum.TextXAlignment.Center
auctionIcon.ZIndex = 21

local auctionCaption = label(openBtn, "АУКЦИОН", UDim2.new(1, -8, 0.44, 0), UDim2.new(0, 4, 0.52, 0), 13, COLORS.gold, true)
auctionCaption.TextWrapped = true
auctionCaption.TextXAlignment = Enum.TextXAlignment.Center
auctionCaption.ZIndex = 21

local main = Instance.new("Frame")
main.Name = "AuctionWindow"
main.AnchorPoint = Vector2.new(0.5, 0.5)
main.Size = UDim2.new(0, 920, 0, 596)
main.Position = UDim2.new(0.5, 0, 0.5, 0)
main.BackgroundColor3 = COLORS.bg
main.BackgroundTransparency = GLASS
main.BorderSizePixel = 0
main.Active = true
main.Visible = false
main.ZIndex = 42
main.Parent = gui
corner(main, 16)
stroke(main, COLORS.gold, 2, 0.08)
gradient(main, Color3.fromRGB(23, 28, 42), Color3.fromRGB(13, 16, 25))

local titleLbl = label(main, "АУКЦИОН", UDim2.new(0, 290, 0, 40), UDim2.new(0, 20, 0, 10), 22, COLORS.gold, true)
titleLbl.Font = Enum.Font.GothamBlack
titleLbl.ZIndex = 43

local balanceLabel = label(main, "♦ 0 КРИСТАЛЛОВ", UDim2.new(0, 320, 0, 34), UDim2.new(0.5, -160, 0, 13), 15, Color3.fromRGB(190, 155, 255), true)
balanceLabel.TextXAlignment = Enum.TextXAlignment.Center
balanceLabel.ZIndex = 44

local close = button(main, "X", UDim2.fromOffset(36, 36), UDim2.new(1, -54, 0, 12), COLORS.red)
close.ZIndex = 44
bindHover(close, COLORS.red, Color3.fromRGB(238, 90, 96))

local tabs = Instance.new("Frame")
tabs.BackgroundTransparency = 1
tabs.Size = UDim2.new(1, -40, 0, 36)
-- [FIX 7] Ряд вкладок опущен с 56 на 62: под компактной шапкой (52 px)
-- остаётся чистый отступ 10 px, кнопки «ВСЕ ЛОТЫ / МОИ ЛОТЫ / ИСТОРИЯ
-- ПРОДАЖ / + ВЫСТАВИТЬ» больше не касаются шапки.
tabs.Position = UDim2.new(0, 20, 0, 62)
tabs.ZIndex = 43
tabs.Parent = main

local allTab = button(tabs, "ВСЕ ЛОТЫ", UDim2.fromOffset(132, 34), UDim2.new(0, 0, 0, 0), COLORS.blue)
allTab.ZIndex = 44
local myTab = button(tabs, "МОИ ЛОТЫ", UDim2.fromOffset(132, 34), UDim2.new(0, 140, 0, 0), COLORS.card)
myTab.ZIndex = 44
local historyTab = button(tabs, "ИСТОРИЯ ПРОДАЖ", UDim2.fromOffset(168, 34), UDim2.new(0, 280, 0, 0), COLORS.card)
historyTab.ZIndex = 44
local createTab = button(tabs, "＋ ВЫСТАВИТЬ", UDim2.fromOffset(172, 34), UDim2.new(1, -172, 0, 0), COLORS.green)
createTab.ZIndex = 44
bindHover(createTab, COLORS.green, Color3.fromRGB(80, 222, 140))

local statusPill = Instance.new("Frame")
statusPill.Size = UDim2.new(1, -40, 0, 28)
statusPill.Position = UDim2.new(0, 20, 1, -40)
statusPill.BackgroundColor3 = COLORS.panel
statusPill.BorderSizePixel = 0
statusPill.ZIndex = 43
statusPill.Parent = main
corner(statusPill, 8)
stroke(statusPill, COLORS.borderSoft, 1, 0.25)

local status = label(statusPill, "", UDim2.new(1, -16, 1, 0), UDim2.new(0, 8, 0, 0), 12, COLORS.muted, false)
status.TextTruncate = Enum.TextTruncate.AtEnd
status.ZIndex = 44

local list = Instance.new("ScrollingFrame")
list.Name = "Listings"
-- [FIX 7] Список сдвинут вниз вместе с вкладками. Высота уменьшена на те же
-- 8 px, поэтому нижняя граница списка осталась ровно там же (над статус-баром).
list.Size = UDim2.new(1, -40, 1, -152)
list.Position = UDim2.new(0, 20, 0, 108)
list.BackgroundColor3 = Color3.fromRGB(15, 19, 29)
list.BorderSizePixel = 0
list.ScrollBarThickness = 5
list.ScrollBarImageColor3 = COLORS.gold
list.CanvasSize = UDim2.new()
list.Parent = main
list.ZIndex = 43
corner(list, 11)
stroke(list, COLORS.borderSoft, 1.1, 0.25)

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
gradient(create, Color3.fromRGB(25, 30, 45), Color3.fromRGB(15, 18, 28))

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
invList.BackgroundColor3 = COLORS.bg
invList.BorderSizePixel = 0
invList.ScrollBarThickness = 5
invList.Parent = create
invList.ZIndex = 71
corner(invList, 10)
stroke(invList, COLORS.borderSoft, 1.1, 0.25)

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
priceBox.BackgroundColor3 = COLORS.bg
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
stroke(priceBox, COLORS.borderSoft, 1.1, 0.25)

local moneyBtn = button(create, "МОНЕТЫ $", UDim2.fromOffset(124, 36), UDim2.new(0, 208, 0, 300), COLORS.blue)
moneyBtn.ZIndex = 72
local crystalBtn = button(create, "КРИСТАЛЛЫ ♦", UDim2.fromOffset(138, 36), UDim2.new(0, 342, 0, 300), COLORS.card)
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

local marketInfo = label(create, "Сначала выбери предмет • комиссия 10% $ / 15% ♦", UDim2.new(1, -198, 0, 26), UDim2.new(0, 18, 1, -46), 11, COLORS.muted, false)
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
details.Size = UDim2.new(0, 540, 0, 440)
details.Position = UDim2.new(0.5, 0, 0.5, 0)
details.BackgroundColor3 = COLORS.panel
details.BackgroundTransparency = GLASS
details.BorderSizePixel = 0
details.Active = true
details.Visible = false
details.Parent = gui
details.ZIndex = 90
corner(details, 16)
stroke(details, COLORS.gold, 2, 0.06)
gradient(details, Color3.fromRGB(25, 30, 45), Color3.fromRGB(15, 18, 28))

local detailsTitle = label(details, "ПОДРОБНОСТИ ПРЕДМЕТА", UDim2.new(1, -70, 0, 38), UDim2.new(0, 18, 0, 10), 18, COLORS.gold, true)
detailsTitle.Font = Enum.Font.GothamBlack
detailsTitle.ZIndex = 91

local detailsClose = button(details, "X", UDim2.fromOffset(32, 32), UDim2.new(1, -46, 0, 12), COLORS.red)
detailsClose.ZIndex = 92
bindHover(detailsClose, COLORS.red, Color3.fromRGB(238, 90, 96))

local detailsImage = Instance.new("ImageLabel")
detailsImage.Size = UDim2.fromOffset(152, 152)
detailsImage.Position = UDim2.new(0, 20, 0, 58)
detailsImage.BackgroundColor3 = COLORS.bg
detailsImage.BorderSizePixel = 0
detailsImage.Image = SHEET
detailsImage.ScaleType = Enum.ScaleType.Crop
detailsImage.Parent = details
detailsImage.ZIndex = 91
corner(detailsImage, 12)

local detailsName = label(details, "Предмет", UDim2.new(1, -206, 0, 28), UDim2.new(0, 188, 0, 58), 17, COLORS.text, true)
detailsName.Font = Enum.Font.GothamBlack
detailsName.TextTruncate = Enum.TextTruncate.AtEnd
detailsName.ZIndex = 91

local detailsRarity = label(details, "Редкость", UDim2.new(1, -206, 0, 24), UDim2.new(0, 188, 0, 90), 13, COLORS.gold, true)
detailsRarity.ZIndex = 91

local detailsMutation = label(details, "Мутация: нет", UDim2.new(1, -206, 0, 22), UDim2.new(0, 188, 0, 118), 12, COLORS.muted, false)
detailsMutation.ZIndex = 91

local detailsPrice = label(details, "Стоимость", UDim2.new(1, -206, 0, 24), UDim2.new(0, 188, 0, 144), 13, COLORS.text, true)
detailsPrice.ZIndex = 91

local infoBox = Instance.new("Frame")
infoBox.Size = UDim2.new(1, -40, 0, 156)
infoBox.Position = UDim2.new(0, 20, 0, 222)
infoBox.BackgroundColor3 = COLORS.bg
infoBox.BorderSizePixel = 0
infoBox.ZIndex = 91
infoBox.Parent = details
corner(infoBox, 10)
stroke(infoBox, COLORS.borderSoft, 1.1, 0.25)

local detailsInfo = label(infoBox, "", UDim2.new(1, -20, 1, -12), UDim2.new(0, 10, 0, 6), 11, COLORS.text, false)
detailsInfo.TextYAlignment = Enum.TextYAlignment.Top
detailsInfo.TextWrapped = true
detailsInfo.ZIndex = 92

local detailsTimer = label(details, "⏱ ОСТАЛОСЬ --:--:--", UDim2.new(1, -40, 0, 28), UDim2.new(0, 20, 1, -40), 14, COLORS.gold, true)
detailsTimer.TextXAlignment = Enum.TextXAlignment.Center
detailsTimer.ZIndex = 92
detailsTimer:SetAttribute("ExpiresAt", 0)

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
		if not auctionUnlimited then marketInfo.Text = "Сначала выбери предмет • комиссия 10% $ / 15% ♦" end
		return
	end
	if auctionUnlimited then
		marketInfo.Text = "БЕЗ ОГРАНИЧЕНИЙ: минимальная цена снята • до 48 часов"
		marketInfo.TextColor3 = COLORS.gold
		return
	end
	local minimum = getClientMinPrice(selectedItem, selectedCurrency)
	local symbol = selectedCurrency == "Crystals" and " ♦" or " $"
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
	balanceLabel.Text = "♦ " .. tostring(crystals and crystals.Value or 0) .. " КРИСТАЛЛОВ"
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
	stroke(detailsImage, RARITY[item.Rarity] or COLORS.muted, 1.5, 0.15)
end

local function showListingDetails(entry)
	local item = entry.Item or {}
	setDetailsImage(item)
	detailsName.Text = tostring(item.Name or "Неизвестный предмет")
	detailsRarity.Text = "Редкость: " .. tostring(item.Rarity or "не указана")
	detailsRarity.TextColor3 = RARITY[item.Rarity] or COLORS.gold
	detailsMutation.Text = "Мутация: " .. tostring(item.MutationName or "Нет") .. " • x" .. tostring(item.MutationMultiplier or 1)
	detailsPrice.Text = "Рыночная стоимость: " .. tostring(item.Price or item.BasePrice or 0) .. " $"
	local currency = entry.Currency == "Crystals" and " ♦" or " $"
	local current = tonumber(entry.CurrentBid) or 0
	local start = tonumber(entry.Price or entry.StartPrice) or 0
	local minNext = current <= 0 and start or (current + math.max(1, math.ceil(current * 0.05)))
	detailsInfo.Text = table.concat({
		"Кейс: " .. tostring(item.CaseName or item.CaseId or "не указан"),
		"Базовая стоимость: " .. tostring(item.BasePrice or 0) .. " $",
		"Множитель мутации: x" .. tostring(item.MutationMultiplier or 1),
		"Стартовая цена: " .. tostring(start) .. currency,
		"Текущая ставка: " .. tostring(current > 0 and current or start) .. currency,
		"Комиссия продавца " .. tostring(feePercent(entry.Currency)) .. "%: " .. tostring(math.floor((current > 0 and current or start) * feePercent(entry.Currency) / 100)) .. currency,
		"Следующая минимальная ставка: " .. tostring(minNext) .. currency,
		"Количество ставок: " .. tostring(entry.BidCount or 0),
		"Продавец: " .. tostring(entry.SellerName or "неизвестен"),
		"Текущий лидер: " .. tostring(entry.HighBidderName or "ставок пока нет"),
		"Окончание: " .. os.date("!%d.%m.%Y %H:%M UTC", tonumber(entry.ExpiresAt) or 0),
	}, "\n")
	detailsTimer:SetAttribute("ExpiresAt", tonumber(entry.ExpiresAt) or 0)
	detailsTimer.Visible = true
	detailsOverlay.Visible = true
	details.Visible = true
end

local function showHistoryDetails(entry)
	local item = entry.Item or {}
	setDetailsImage(item)
	detailsName.Text = tostring(item.Name or "Проданный предмет")
	detailsRarity.Text = "Редкость: " .. tostring(item.Rarity or "не указана")
	detailsRarity.TextColor3 = RARITY[item.Rarity] or COLORS.gold
	detailsMutation.Text = "Мутация: " .. tostring(item.MutationName or "Нет") .. " • x" .. tostring(item.MutationMultiplier or 1)
	detailsPrice.Text = "Итоговая цена: " .. tostring(entry.FinalPrice or 0) .. (entry.Currency == "Crystals" and " ♦" or " $")
	detailsInfo.Text = table.concat({
		"Кейс: " .. tostring(item.CaseName or item.CaseId or "не указан"),
		"Продавец: " .. tostring(entry.SellerName or "неизвестен"),
		"Покупатель: " .. tostring(entry.WinnerName or "неизвестен"),
		"Стартовая цена: " .. tostring(entry.StartPrice or 0) .. (entry.Currency == "Crystals" and " ♦" or " $"),
		"Цена продажи: " .. tostring(entry.FinalPrice or 0) .. (entry.Currency == "Crystals" and " ♦" or " $"),
		"Комиссия аукциона (" .. tostring(entry.CommissionPercent or 5) .. "%): " .. tostring(entry.CommissionAmount or 0) .. (entry.Currency == "Crystals" and " ♦" or " $"),
		"Продавец получил: " .. tostring(entry.SellerPayout or ((entry.FinalPrice or 0) - (entry.CommissionAmount or 0))) .. (entry.Currency == "Crystals" and " ♦" or " $"),
		"Количество ставок: " .. tostring(entry.BidCount or 0),
		"Дата продажи: " .. (tonumber(entry.CompletedAt) and os.date("!%d.%m.%Y %H:%M UTC", entry.CompletedAt) or "неизвестна"),
	}, "\n")
	detailsTimer:SetAttribute("ExpiresAt", 0)
	detailsTimer.Text = "ЗАВЕРШЁННЫЙ АУКЦИОН"
	detailsTimer.Visible = true
	detailsOverlay.Visible = true
	details.Visible = true
end

local function renderHistory()
	clearList()
	list.CanvasPosition = Vector2.new()
	local shown = 0
	for _, entry in ipairs(historyEntries) do
		shown += 1
		local card = Instance.new("Frame")
		card.BackgroundColor3 = COLORS.card
		card.BorderSizePixel = 0
		card.LayoutOrder = shown
		card.Parent = list
		card.ZIndex = 44
		corner(card, 11)
		stroke(card, RARITY[(entry.Item or {}).Rarity] or COLORS.green, 1.35, 0.15)

		skinImage(card, entry.Item or {}, UDim2.fromOffset(80, 80), UDim2.new(0.5, -40, 0, 8))
		local name = label(card, tostring((entry.Item or {}).Name or "Предмет"), UDim2.new(1, -12, 0, 22), UDim2.new(0, 6, 0, 92), 12, COLORS.text, true)
		name.TextXAlignment = Enum.TextXAlignment.Center
		name.TextTruncate = Enum.TextTruncate.AtEnd

		local sold = label(card, "ПРОДАНО ЗА (ДО КОМИССИИ)", UDim2.new(1, -12, 0, 16), UDim2.new(0, 6, 0, 116), 9, COLORS.muted, true)
		sold.TextXAlignment = Enum.TextXAlignment.Center

		local amount = label(card, tostring(entry.FinalPrice or 0) .. (entry.Currency == "Crystals" and " ♦" or " $"), UDim2.new(1, -12, 0, 24), UDim2.new(0, 6, 0, 134), 16, COLORS.gold, true)
		amount.TextXAlignment = Enum.TextXAlignment.Center

		local buyer = label(card, "Победитель: " .. tostring(entry.WinnerName or "?"), UDim2.new(1, -12, 0, 18), UDim2.new(0, 6, 0, 164), 10, COLORS.green, true)
		buyer.TextXAlignment = Enum.TextXAlignment.Center
		buyer.TextTruncate = Enum.TextTruncate.AtEnd

		local count = label(card, "Ставок: " .. tostring(entry.BidCount or 0), UDim2.new(1, -12, 0, 16), UDim2.new(0, 6, 0, 184), 10, COLORS.muted, false)
		count.TextXAlignment = Enum.TextXAlignment.Center

		local net = label(card, "Продавцу: " .. tostring(entry.SellerPayout or ((entry.FinalPrice or 0) - (entry.CommissionAmount or 0))) .. (entry.Currency == "Crystals" and " ♦" or " $"), UDim2.new(1, -12, 0, 18), UDim2.new(0, 6, 0, 202), 10, COLORS.gold, true)
		net.TextXAlignment = Enum.TextXAlignment.Center

		local more = button(card, "ПОДРОБНЕЕ", UDim2.new(1, -16, 0, 28), UDim2.new(0, 8, 1, -36), COLORS.blue)
		more.ZIndex = 45
		more.MouseButton1Click:Connect(function() showHistoryDetails(entry) end)
	end
	list.CanvasSize = UDim2.new(0, 0, 0, math.ceil(shown / 4) * 298 + 16)
	if shown == 0 then setStatus("Успешных продаж пока нет. Здесь появятся завершённые аукционы.", true) end
end

local function renderListings()
	clearList()
	list.CanvasPosition = Vector2.new()
	local shown = 0
	for _, entry in ipairs(listings) do
		if currentTab == "All" or entry.SellerId == player.UserId then
			shown += 1
			local card = Instance.new("Frame")
			card.BackgroundColor3 = COLORS.card
			card.BorderSizePixel = 0
			card.LayoutOrder = shown
			card.Parent = list
			card.ZIndex = 44
			corner(card, 11)
			stroke(card, RARITY[entry.Item.Rarity] or COLORS.muted, 1.35, 0.15)

			skinImage(card, entry.Item, UDim2.fromOffset(80, 80), UDim2.new(0.5, -40, 0, 8))
			local detailBtn = button(card, "ⓘ", UDim2.fromOffset(26, 26), UDim2.new(1, -32, 0, 7), COLORS.blue)
			detailBtn.ZIndex = 46
			detailBtn.MouseButton1Click:Connect(function() showListingDetails(entry) end)

			local itemName = label(card, entry.Item.Name, UDim2.new(1, -12, 0, 20), UDim2.new(0, 6, 0, 91), 12, COLORS.text, true)
			itemName.TextXAlignment = Enum.TextXAlignment.Center
			itemName.TextTruncate = Enum.TextTruncate.AtEnd

			local rarity = label(card, (entry.Item.Rarity or "Предмет") .. (entry.Item.MutationName and entry.Item.MutationName ~= "" and (" • " .. entry.Item.MutationName) or ""), UDim2.new(1, -12, 0, 16), UDim2.new(0, 6, 0, 112), 9, RARITY[entry.Item.Rarity] or COLORS.muted, false)
			rarity.TextXAlignment = Enum.TextXAlignment.Center
			rarity.TextTruncate = Enum.TextTruncate.AtEnd

			local cur = entry.Currency == "Crystals" and " ♦" or " $"
			local currentBid = tonumber(entry.CurrentBid) or 0
			local shownBid = currentBid > 0 and currentBid or entry.Price
			local price = label(card, "ТЕКУЩАЯ: " .. tostring(shownBid) .. cur, UDim2.new(1, -12, 0, 20), UDim2.new(0, 6, 0, 130), 12, COLORS.gold, true)
			price.TextXAlignment = Enum.TextXAlignment.Center

			local minBid = currentBid <= 0 and entry.Price or (currentBid + math.max(1, math.ceil(currentBid * 0.05)))
			local nextLbl = label(card, "Следующая: " .. tostring(minBid) .. cur, UDim2.new(1, -12, 0, 16), UDim2.new(0, 6, 0, 150), 10, COLORS.green, true)
			nextLbl.TextXAlignment = Enum.TextXAlignment.Center

			local remaining = math.max(0, entry.ExpiresAt - os.time())
			local timeText = string.format("%02d:%02d:%02d", math.floor(remaining / 3600), math.floor((remaining % 3600) / 60), remaining % 60)
			local leaderText
			if tonumber(entry.HighBidderId) == player.UserId then
				leaderText = "ТЫ ЛИДИРУЕШЬ"
			elseif entry.HighBidderName and entry.HighBidderName ~= "" then
				leaderText = "Лидер: " .. tostring(entry.HighBidderName)
			else
				leaderText = "Продавец: " .. tostring(entry.SellerName or "Игрок")
			end
			local seller = label(card, leaderText, UDim2.new(1, -12, 0, 15), UDim2.new(0, 6, 0, 168), 9, tonumber(entry.HighBidderId) == player.UserId and COLORS.green or COLORS.muted, true)
			seller.TextXAlignment = Enum.TextXAlignment.Center
			seller.TextTruncate = Enum.TextTruncate.AtEnd

			local timer = label(card, "⏱ ОСТАЛОСЬ " .. timeText, UDim2.new(1, -12, 0, 18), UDim2.new(0, 6, 0, 184), 10, COLORS.gold, true)
			timer.Name = "AuctionTimer"
			timer.TextXAlignment = Enum.TextXAlignment.Center
			timer:SetAttribute("ExpiresAt", entry.ExpiresAt)
			timer.ZIndex = 45

			local action
			if entry.SellerId == player.UserId then
				if (tonumber(entry.BidCount) or 0) > 0 then
					action = button(card, "ИДУТ ТОРГИ", UDim2.new(1, -16, 0, 28), UDim2.new(0, 8, 1, -36), COLORS.card2)
					action.Active = false
					action.ZIndex = 45
				else
					action = button(card, "СНЯТЬ ЛОТ", UDim2.new(1, -16, 0, 28), UDim2.new(0, 8, 1, -36), COLORS.red)
					action.ZIndex = 45
					action.MouseButton1Click:Connect(function()
						local r = invoke("Cancel", {Id = entry.Id})
						if r then refresh() end
					end)
				end
			else
				local bidBox = Instance.new("TextBox")
				bidBox.Name = "BidAmount"
				bidBox.Size = UDim2.new(1, -16, 0, 25)
				bidBox.Position = UDim2.new(0, 8, 1, -66)
				bidBox.BackgroundColor3 = COLORS.bg
				bidBox.BorderSizePixel = 0
				bidBox.Font = Enum.Font.GothamBold
				bidBox.TextSize = 11
				bidBox.TextColor3 = COLORS.text
				bidBox.PlaceholderText = "Ставка от " .. tostring(minBid)
				bidBox.Text = tostring(minBid)
				bidBox.ClearTextOnFocus = false
				bidBox.Parent = card
				bidBox.ZIndex = 45
				corner(bidBox, 7)
				stroke(bidBox, COLORS.borderSoft, 1, 0.25)

				action = button(card, "СДЕЛАТЬ СТАВКУ", UDim2.new(1, -16, 0, 28), UDim2.new(0, 8, 1, -36), COLORS.green)
				action.ZIndex = 45
				action.MouseButton1Click:Connect(function()
					local amount = tonumber(bidBox.Text)
					if not amount then
						setStatus("Введи сумму ставки.", false)
						return
					end
					local r = invoke("Bid", {Id = entry.Id, Amount = amount})
					if r then refresh() end
				end)
			end
		end
	end
	list.CanvasSize = UDim2.new(0, 0, 0, math.ceil(shown / 4) * 298 + 16)
	if shown == 0 then setStatus(currentTab == "Mine" and "У тебя пока нет активных объявлений." or "На аукционе пока пусто. Выставь первый предмет!", true) end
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
	allTab.BackgroundColor3 = COLORS.blue
	myTab.BackgroundColor3 = COLORS.card
	historyTab.BackgroundColor3 = COLORS.card
	refresh()
end)

myTab.MouseButton1Click:Connect(function()
	currentTab = "Mine"
	myTab.BackgroundColor3 = COLORS.blue
	allTab.BackgroundColor3 = COLORS.card
	historyTab.BackgroundColor3 = COLORS.card
	refresh()
end)

historyTab.MouseButton1Click:Connect(function()
	currentTab = "History"
	historyTab.BackgroundColor3 = COLORS.blue
	allTab.BackgroundColor3 = COLORS.card
	myTab.BackgroundColor3 = COLORS.card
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
				detailsTimer.Text = string.format("⏱ ДО КОНЦА ТОРГОВ: %02d:%02d:%02d", math.floor(left / 3600), math.floor((left % 3600) / 60), left % 60)
				detailsTimer.TextColor3 = left <= 60 and COLORS.red or COLORS.gold
			end
		end
		if main.Visible then
			for _, card in ipairs(list:GetChildren()) do
				local timer = card:FindFirstChild("AuctionTimer", true)
				if timer then
					local remaining = math.max(0, (tonumber(timer:GetAttribute("ExpiresAt")) or os.time()) - os.time())
					timer.Text = string.format("⏱ ОСТАЛОСЬ %02d:%02d:%02d", math.floor(remaining / 3600), math.floor((remaining % 3600) / 60), remaining % 60)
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