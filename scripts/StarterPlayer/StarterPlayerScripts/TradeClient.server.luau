--[[
	TradeClient.lua
	Тип: LocalScript
	Где лежит: StarterPlayer > StarterPlayerScripts (сама создаёт ScreenGui "TradeGui" в PlayerGui)
	Назначение: клиентская часть системы обмена (выбор игрока, приглашение/принятие, окно обмена,
	выбор предметов из инвентаря, ready-статусы, отмена).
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

local TweenService = game:GetService("TweenService")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local oldTradeGui = playerGui:FindFirstChild("TradeGui")
if oldTradeGui then oldTradeGui:Destroy() end

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "TradeGui"
screenGui.ResetOnSpawn = false
screenGui.IgnoreGuiInset = true
--safe area (вырез экрана, панель Roblox)
ResponsiveUI.ApplySafeArea(screenGui)
screenGui.DisplayOrder = 55
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.Parent = playerGui

local remote = ReplicatedStorage:WaitForChild("TradeRemote")

local GLASS = 0.34 -- прозрачность окон
local THEME = {
	BgDeep = Color3.fromRGB(13, 16, 24),
	Panel = Color3.fromRGB(19, 23, 34),
	Panel2 = Color3.fromRGB(27, 32, 46),
	Panel3 = Color3.fromRGB(36, 43, 60),
	Border = Color3.fromRGB(64, 75, 102),
	BorderSoft = Color3.fromRGB(46, 54, 75),
	Text = Color3.fromRGB(245, 248, 255),
	Muted = Color3.fromRGB(156, 168, 192),
	Blue = Color3.fromRGB(76, 174, 255),
	Green = Color3.fromRGB(65, 205, 125),
	Red = Color3.fromRGB(220, 75, 80),
	Gold = Color3.fromRGB(255, 205, 85),
}

local RARITY_COLORS = {
	["Ширпотреб"] = Color3.fromRGB(110, 145, 255),
	["Засекреченное"] = Color3.fromRGB(205, 85, 235),
	["Тайное"] = Color3.fromRGB(245, 85, 95),
	["Редкий предмет"] = Color3.fromRGB(255, 215, 75),
}

local currentInventory = {}
local selectedUids = {}
local latestState = nil
local playersList = {}
local activeTrade = false

local uiScale = Instance.new("UIScale")
uiScale.Name = "ResponsiveScale"
uiScale.Parent = screenGui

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

local function corner(parent, radius)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius or 10)
	c.Parent = parent
	return c
end

local function stroke(parent, color, thickness, transparency)
	local s = Instance.new("UIStroke")
	s.Color = color or THEME.Border
	s.Thickness = thickness or 1.3
	s.Transparency = transparency or 0.15
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
	return s
end

local function gradient(parent, topColor, bottomColor)
	local g = Instance.new("UIGradient")
	g.Color = ColorSequence.new(topColor, bottomColor)
	g.Rotation = 90
	g.Parent = parent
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

local function makeLabel(parent, text, size, position, fontSize, color, bold)
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = size
	label.Position = position
	label.Font = bold and Enum.Font.GothamBold or Enum.Font.GothamMedium
	label.TextSize = fontSize or 14
	label.TextColor3 = color or THEME.Text
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.Text = text or ""
	label.Parent = parent
	return label
end

local function makeButton(parent, text, size, position, color)
	local button = Instance.new("TextButton")
	button.Size = size
	button.Position = position
	button.BackgroundColor3 = color or THEME.Panel3
	button.BorderSizePixel = 0
	button.AutoButtonColor = false
	button.Font = Enum.Font.GothamBold
	button.TextSize = 13
	button.TextColor3 = THEME.Text
	button.Text = text
	button.Parent = parent
	corner(button, 9)
	return button
end

local function makeScroll(parent, size, position)
	local scroll = Instance.new("ScrollingFrame")
	scroll.Size = size
	scroll.Position = position
	scroll.BackgroundColor3 = THEME.BgDeep
	scroll.BorderSizePixel = 0
	scroll.ScrollBarThickness = 5
	scroll.ScrollBarImageColor3 = THEME.Blue
	scroll.CanvasSize = UDim2.new(0, 0, 0, 0)
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroll.Parent = parent
	corner(scroll, 10)
	stroke(scroll, THEME.BorderSoft, 1.1, 0.25)

	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 7)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = scroll

	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, 8)
	padding.PaddingBottom = UDim.new(0, 8)
	padding.PaddingLeft = UDim.new(0, 8)
	padding.PaddingRight = UDim.new(0, 8)
	padding.Parent = scroll
	return scroll
end

-- Обычный Frame без клика на закрытие
local backdrop = Instance.new("Frame")
backdrop.Name = "TradeBackdrop"
backdrop.Size = UDim2.fromScale(1, 1)
backdrop.Position = UDim2.fromScale(0, 0)
backdrop.BackgroundColor3 = Color3.fromRGB(4, 6, 11)
backdrop.BackgroundTransparency = 0.36
backdrop.BorderSizePixel = 0
backdrop.Active = true
backdrop.Visible = false
backdrop.ZIndex = 58
backdrop.Parent = screenGui

local openButton = Instance.new("TextButton")
openButton.Name = "TradeOpenButton"
openButton.Size = UDim2.new(0, 104, 0, 96)
openButton.Position = UDim2.new(1, -124, 0.5, 212)
openButton.BackgroundColor3 = THEME.Panel
openButton.BorderSizePixel = 0
openButton.Text = ""
openButton.ZIndex = 20
openButton.Parent = screenGui
corner(openButton, 14)
stroke(openButton, THEME.Blue, 1.8, 0.12)
gradient(openButton, Color3.fromRGB(29, 35, 52), Color3.fromRGB(16, 20, 30))
bindHover(openButton, THEME.Panel, Color3.fromRGB(32, 39, 58))

local tradeIcon = Instance.new("TextLabel")
tradeIcon.Size = UDim2.new(1, 0, 0.44, 0)
tradeIcon.Position = UDim2.new(0, 0, 0, 8)
tradeIcon.BackgroundTransparency = 1
tradeIcon.Font = Enum.Font.GothamBlack
tradeIcon.TextSize = 25
tradeIcon.TextColor3 = THEME.Text
tradeIcon.Text = "⇄"
tradeIcon.ZIndex = 21
tradeIcon.Parent = openButton

local tradeCaption = Instance.new("TextLabel")
tradeCaption.Size = UDim2.new(1, -8, 0.44, 0)
tradeCaption.Position = UDim2.new(0, 4, 0.52, 0)
tradeCaption.BackgroundTransparency = 1
tradeCaption.Font = Enum.Font.GothamBold
tradeCaption.TextSize = 13
tradeCaption.TextWrapped = true
tradeCaption.TextColor3 = THEME.Blue
tradeCaption.Text = "ОБМЕН"
tradeCaption.ZIndex = 21
tradeCaption.Parent = openButton

local picker = Instance.new("Frame")
picker.Name = "TradePlayerPicker"
picker.AnchorPoint = Vector2.new(0.5, 0.5)
picker.Size = UDim2.new(0, 400, 0, 450)
picker.Position = UDim2.new(0.5, 0, 0.5, 0)
picker.BackgroundColor3 = THEME.Panel
picker.BackgroundTransparency = GLASS
picker.BorderSizePixel = 0
picker.Active = true
picker.Visible = false
picker.ZIndex = 80
picker.Parent = screenGui
corner(picker, 16)
stroke(picker, THEME.Blue, 2, 0.08)
gradient(picker, Color3.fromRGB(24, 29, 44), Color3.fromRGB(14, 17, 26))

local pickerTitle = makeLabel(picker, "⇄ ВЫБЕРИ ИГРОКА", UDim2.new(1, -110, 0, 40), UDim2.new(0, 18, 0, 10), 18, THEME.Text, true)
pickerTitle.Font = Enum.Font.GothamBlack
pickerTitle.ZIndex = 81

local refreshButton = makeButton(picker, "↻", UDim2.new(0, 34, 0, 34), UDim2.new(1, -88, 0, 13), THEME.Panel3)
refreshButton.ZIndex = 82
bindHover(refreshButton, THEME.Panel3, Color3.fromRGB(48, 57, 78))
-- [FIX 8] В шапке остаются только заголовок «ВЫБЕРИ ИГРОКА» и [X].
-- Глиф «↻» во многих шрифтах Roblox не рисуется и выглядел пустой тёмной
-- кнопкой рядом с крестиком. Объект НЕ удалён, обработчик цел — просто скрыт.
-- Список игроков и так перезапрашивается при каждом открытии окна.
refreshButton.Visible = false

local pickerClose = makeButton(picker, "X", UDim2.new(0, 34, 0, 34), UDim2.new(1, -48, 0, 13), THEME.Red)
pickerClose.ZIndex = 82
bindHover(pickerClose, THEME.Red, Color3.fromRGB(238, 90, 96))

-- [FIX 7] Список игроков опущен с 58 на 66: под шапкой (52 px + кромка)
-- остаётся отступ, строка «ВЫБЕРИ ИГРОКА» и [X] ничего не перекрывают.
-- Высота уменьшена на те же 8 px, чтобы нижняя граница не поехала.
local playerScroll = makeScroll(picker, UDim2.new(1, -32, 1, -80), UDim2.new(0, 16, 0, 66))
playerScroll.ZIndex = 81

local invitePopup = Instance.new("Frame")
invitePopup.Name = "TradeInvitePopup"
invitePopup.AnchorPoint = Vector2.new(0.5, 0.5)
invitePopup.Size = UDim2.new(0, 390, 0, 184)
invitePopup.Position = UDim2.new(0.5, 0, 0.5, 0)
invitePopup.BackgroundColor3 = THEME.Panel
invitePopup.BorderSizePixel = 0
invitePopup.Active = true
invitePopup.Visible = false
invitePopup.ZIndex = 100
invitePopup.Parent = screenGui
corner(invitePopup, 16)
stroke(invitePopup, THEME.Gold, 2, 0.05)
gradient(invitePopup, Color3.fromRGB(27, 32, 48), Color3.fromRGB(15, 18, 28))

local inviteText = makeLabel(invitePopup, "", UDim2.new(1, -32, 0, 82), UDim2.new(0, 16, 0, 14), 16, THEME.Text, true)
inviteText.TextWrapped = true
inviteText.TextXAlignment = Enum.TextXAlignment.Center
inviteText.ZIndex = 101

local acceptButton = makeButton(invitePopup, "✓ ПРИНЯТЬ", UDim2.new(0, 164, 0, 44), UDim2.new(0, 22, 1, -60), THEME.Green)
acceptButton.ZIndex = 101
bindHover(acceptButton, THEME.Green, Color3.fromRGB(80, 222, 140))

local declineButton = makeButton(invitePopup, "X ОТКЛОНИТЬ", UDim2.new(0, 164, 0, 44), UDim2.new(1, -186, 1, -60), THEME.Red)
declineButton.ZIndex = 101
bindHover(declineButton, THEME.Red, Color3.fromRGB(238, 90, 96))

local pendingInviterId = nil

local tradeWindow = Instance.new("Frame")
tradeWindow.Name = "TradeWindow"
tradeWindow.AnchorPoint = Vector2.new(0.5, 0.5)
tradeWindow.Size = UDim2.new(0, 920, 0, 580)
tradeWindow.Position = UDim2.new(0.5, 0, 0.5, 0)
tradeWindow.BackgroundColor3 = THEME.Panel
tradeWindow.BackgroundTransparency = GLASS
tradeWindow.BorderSizePixel = 0
tradeWindow.Active = true
tradeWindow.Visible = false
tradeWindow.ZIndex = 65
tradeWindow.Parent = screenGui
corner(tradeWindow, 16)
stroke(tradeWindow, THEME.Blue, 2, 0.08)
gradient(tradeWindow, Color3.fromRGB(23, 28, 42), Color3.fromRGB(14, 17, 26))

local tradeTitle = makeLabel(tradeWindow, "ОБМЕН", UDim2.new(1, -90, 0, 42), UDim2.new(0, 22, 0, 10), 20, THEME.Text, true)
tradeTitle.Font = Enum.Font.GothamBlack
tradeTitle.TextTruncate = Enum.TextTruncate.AtEnd
tradeTitle.ZIndex = 66

local tradeClose = makeButton(tradeWindow, "X", UDim2.new(0, 36, 0, 36), UDim2.new(1, -54, 0, 13), THEME.Red)
tradeClose.ZIndex = 67
bindHover(tradeClose, THEME.Red, Color3.fromRGB(238, 90, 96))

local ownHeaderBg = Instance.new("Frame")
ownHeaderBg.Size = UDim2.new(0, 434, 0, 30)
ownHeaderBg.Position = UDim2.new(0, 20, 0, 58)
ownHeaderBg.BackgroundColor3 = THEME.Panel2
ownHeaderBg.BorderSizePixel = 0
ownHeaderBg.ZIndex = 66
ownHeaderBg.Parent = tradeWindow
corner(ownHeaderBg, 8)
stroke(ownHeaderBg, THEME.BorderSoft, 1, 0.25)

local ownTitle = makeLabel(ownHeaderBg, "ТВОЙ ИНВЕНТАРЬ — нажимай, чтобы добавить", UDim2.new(1, -16, 1, 0), UDim2.new(0, 10, 0, 0), 12, THEME.Blue, true)
ownTitle.TextTruncate = Enum.TextTruncate.AtEnd
ownTitle.ZIndex = 67

local otherHeaderBg = Instance.new("Frame")
otherHeaderBg.Size = UDim2.new(0, 434, 0, 30)
otherHeaderBg.Position = UDim2.new(0, 466, 0, 58)
otherHeaderBg.BackgroundColor3 = THEME.Panel2
otherHeaderBg.BorderSizePixel = 0
otherHeaderBg.ZIndex = 66
otherHeaderBg.Parent = tradeWindow
corner(otherHeaderBg, 8)
stroke(otherHeaderBg, THEME.BorderSoft, 1, 0.25)

local otherTitle = makeLabel(otherHeaderBg, "ПРЕДЛОЖЕНИЕ ИГРОКА", UDim2.new(1, -16, 1, 0), UDim2.new(0, 10, 0, 0), 12, THEME.Gold, true)
otherTitle.TextTruncate = Enum.TextTruncate.AtEnd
otherTitle.ZIndex = 67

local ownScroll = makeScroll(tradeWindow, UDim2.new(0, 434, 0, 362), UDim2.new(0, 20, 0, 94))
ownScroll.ZIndex = 66

local otherScroll = makeScroll(tradeWindow, UDim2.new(0, 434, 0, 362), UDim2.new(0, 466, 0, 94))
otherScroll.ZIndex = 66

local ownOfferCount = makeLabel(tradeWindow, "В твоём предложении: 0", UDim2.new(0, 434, 0, 22), UDim2.new(0, 22, 0, 462), 13, THEME.Muted, true)
ownOfferCount.ZIndex = 66

local otherOfferCount = makeLabel(tradeWindow, "Предлагает игрок: 0", UDim2.new(0, 434, 0, 22), UDim2.new(0, 468, 0, 462), 13, THEME.Muted, true)
otherOfferCount.ZIndex = 66

local statusPill = Instance.new("Frame")
statusPill.Size = UDim2.new(1, -40, 0, 28)
statusPill.Position = UDim2.new(0, 20, 0, 488)
statusPill.BackgroundColor3 = THEME.Panel2
statusPill.BorderSizePixel = 0
statusPill.ZIndex = 66
statusPill.Parent = tradeWindow
corner(statusPill, 8)
stroke(statusPill, THEME.BorderSoft, 1, 0.25)

local readyStatus = makeLabel(statusPill, "Ожидаем подтверждения", UDim2.new(1, -16, 1, 0), UDim2.new(0, 8, 0, 0), 12, THEME.Muted, true)
readyStatus.TextXAlignment = Enum.TextXAlignment.Center
readyStatus.TextTruncate = Enum.TextTruncate.AtEnd
readyStatus.ZIndex = 67

local readyButton = makeButton(tradeWindow, "ГОТОВ К ОБМЕНУ", UDim2.new(0, 250, 0, 44), UDim2.new(0.5, -262, 1, -56), THEME.Green)
readyButton.ZIndex = 67

local cancelButton = makeButton(tradeWindow, "ОТМЕНИТЬ ОБМЕН", UDim2.new(0, 200, 0, 44), UDim2.new(0.5, 62, 1, -56), THEME.Red)
cancelButton.ZIndex = 67
bindHover(cancelButton, THEME.Red, Color3.fromRGB(238, 90, 96))

local function syncTradeOverlay()
	local anyOpen = picker.Visible or invitePopup.Visible or tradeWindow.Visible
	backdrop.Visible = anyOpen
	openButton.Visible = not anyOpen
end

local function clearGuiRows(scroll)
	for _, child in ipairs(scroll:GetChildren()) do
		if child:IsA("GuiObject") and not child:IsA("UIListLayout") and not child:IsA("UIPadding") then
			child:Destroy()
		end
	end
end

local function mutationText(item)
	if item.MutationName and item.MutationName ~= "" then
		return item.MutationName .. " ×" .. tostring(item.MutationMultiplier or 1)
	end
	return "Без мутации"
end

local function makeItemRow(scroll, item, isSelected, clickable)
	local row = Instance.new("TextButton")
	row.Name = "TradeItem_" .. tostring(item.Uid or "Unknown")
	row.Size = UDim2.new(1, -2, 0, 64)
	row.BackgroundColor3 = isSelected and Color3.fromRGB(34, 78, 66) or THEME.Panel2
	row.BorderSizePixel = 0
	row.Text = ""
	row.AutoButtonColor = clickable
	row.Active = clickable
	row.ZIndex = 67
	row.Parent = scroll
	corner(row, 9)

	local rarityColor = RARITY_COLORS[item.Rarity] or THEME.Muted
	stroke(row, isSelected and THEME.Green or THEME.BorderSoft, isSelected and 1.6 or 1.1, 0.15)

	local bar = Instance.new("Frame")
	bar.Size = UDim2.new(0, 5, 1, -12)
	bar.Position = UDim2.new(0, 6, 0, 6)
	bar.BackgroundColor3 = item.MutationColor or rarityColor
	bar.BorderSizePixel = 0
	bar.ZIndex = 68
	bar.Parent = row
	corner(bar, 3)

	local name = makeLabel(row, item.Name or "Предмет", UDim2.new(1, -104, 0, 22), UDim2.new(0, 18, 0, 8), 13, THEME.Text, true)
	name.TextTruncate = Enum.TextTruncate.AtEnd
	name.ZIndex = 68

	local rarity = makeLabel(row, (item.Rarity or "Без редкости") .. " • " .. mutationText(item), UDim2.new(1, -104, 0, 18), UDim2.new(0, 18, 0, 32), 10, item.MutationColor or rarityColor, false)
	rarity.TextTruncate = Enum.TextTruncate.AtEnd
	rarity.ZIndex = 68

	local price = makeLabel(row, tostring(item.Price or 0) .. "$", UDim2.new(0, 84, 0, 24), UDim2.new(1, -92, 0.5, -12), 13, THEME.Gold, true)
	price.TextXAlignment = Enum.TextXAlignment.Right
	price.ZIndex = 68

	if clickable then
		row.MouseButton1Click:Connect(function()
			if not activeTrade then return end
			local uid = item.Uid
			if selectedUids[uid] then
				selectedUids[uid] = nil
			else
				local count = 0
				for _ in pairs(selectedUids) do count += 1 end
				if count >= 20 then
					readyStatus.Text = "Можно добавить максимум 20 предметов"
					return
				end
				selectedUids[uid] = true
			end
			local list = {}
			for selectedUid in pairs(selectedUids) do table.insert(list, selectedUid) end
			table.sort(list)
			remote:FireServer("UpdateOffer", list)
		end)
	end
	return row
end

local function renderInventory()
	clearGuiRows(ownScroll)
	local sorted = table.clone(currentInventory)
	table.sort(sorted, function(a, b)
		if (a.Price or 0) == (b.Price or 0) then return tostring(a.Name) < tostring(b.Name) end
		return (a.Price or 0) > (b.Price or 0)
	end)
	for _, item in ipairs(sorted) do
		makeItemRow(ownScroll, item, selectedUids[item.Uid] == true, true)
	end
	if #sorted == 0 then
		local empty = makeLabel(ownScroll, "Инвентарь пуст", UDim2.new(1, -12, 0, 48), UDim2.new(), 13, THEME.Muted, false)
		empty.TextXAlignment = Enum.TextXAlignment.Center
	end
end

local function renderOtherOffer(items)
	clearGuiRows(otherScroll)
	for _, item in ipairs(items or {}) do makeItemRow(otherScroll, item, false, false) end
	if not items or #items == 0 then
		local empty = makeLabel(otherScroll, "Пока ничего не предложено", UDim2.new(1, -12, 0, 48), UDim2.new(), 13, THEME.Muted, false)
		empty.TextXAlignment = Enum.TextXAlignment.Center
	end
end

local function rebuildPlayerList()
	clearGuiRows(playerScroll)
	for _, info in ipairs(playersList) do
		local row = Instance.new("Frame")
		row.Size = UDim2.new(1, -2, 0, 56)
		row.BackgroundColor3 = THEME.Panel2
		row.BorderSizePixel = 0
		row.ZIndex = 82
		row.Parent = playerScroll
		corner(row, 10)
		stroke(row, THEME.BorderSoft, 1.1, 0.25)

		local label = makeLabel(row, info.DisplayName .. " (@" .. info.Name .. ")", UDim2.new(1, -104, 1, 0), UDim2.new(0, 12, 0, 0), 13, THEME.Text, true)
		label.TextTruncate = Enum.TextTruncate.AtEnd
		label.ZIndex = 83

		local invite = makeButton(row, "ОБМЕН", UDim2.new(0, 82, 0, 34), UDim2.new(1, -90, 0.5, -17), THEME.Blue)
		invite.ZIndex = 83
		bindHover(invite, THEME.Blue, Color3.fromRGB(96, 188, 255))
		invite.MouseButton1Click:Connect(function()
			remote:FireServer("Invite", info.UserId)
		end)
	end
	if #playersList == 0 then
		local empty = makeLabel(playerScroll, "Пока нет свободных игроков", UDim2.new(1, -12, 0, 52), UDim2.new(), 13, THEME.Muted, false)
		empty.TextXAlignment = Enum.TextXAlignment.Center
	end
end

openButton.MouseButton1Click:Connect(function()
	if activeTrade then return end
	picker.Visible = true
	syncTradeOverlay()
	remote:FireServer("RequestPlayers")
end)

pickerClose.MouseButton1Click:Connect(function()
	picker.Visible = false
	syncTradeOverlay()
end)

refreshButton.MouseButton1Click:Connect(function()
	remote:FireServer("RequestPlayers")
end)

acceptButton.MouseButton1Click:Connect(function()
	if pendingInviterId then remote:FireServer("AcceptInvite", pendingInviterId) end
	invitePopup.Visible = false
	syncTradeOverlay()
end)

declineButton.MouseButton1Click:Connect(function()
	if pendingInviterId then remote:FireServer("DeclineInvite", pendingInviterId) end
	invitePopup.Visible = false
	syncTradeOverlay()
end)

tradeClose.MouseButton1Click:Connect(function() remote:FireServer("Cancel") end)
cancelButton.MouseButton1Click:Connect(function() remote:FireServer("Cancel") end)

readyButton.MouseButton1Click:Connect(function()
	if not activeTrade then return end
	local ownReady = latestState and latestState.OwnReady
	remote:FireServer("Ready", not ownReady)
end)

remote.OnClientEvent:Connect(function(action, a, b)
	if action == "Players" then
		playersList = a or {}
		rebuildPlayerList()
	elseif action == "InviteReceived" then
		pendingInviterId = a
		inviteText.Text = tostring(b or "Игрок") .. " приглашает тебя на обмен"
		invitePopup.Visible = true
		syncTradeOverlay()
	elseif action == "InviteSent" then
		readyStatus.Text = "Приглашение отправлено: " .. tostring(a)
		picker.Visible = false
		syncTradeOverlay()
	elseif action == "InviteDeclined" then
		readyStatus.Text = tostring(a) .. " отклонил приглашение"
		syncTradeOverlay()
	elseif action == "TradeStarted" then
		activeTrade = true
		selectedUids = {}
		latestState = nil
		tradeTitle.Text = "ОБМЕН С " .. string.upper(tostring(a or "ИГРОКОМ"))
		picker.Visible = false
		invitePopup.Visible = false
		tradeWindow.Visible = true
		syncTradeOverlay()
		readyButton.Text = "ГОТОВ К ОБМЕНУ"
		readyButton.BackgroundColor3 = THEME.Green
		readyStatus.Text = "Добавляй предметы в предложение"
		clearGuiRows(ownScroll)
		clearGuiRows(otherScroll)
	elseif action == "TradeInventory" then
		currentInventory = a or {}
		renderInventory()
	elseif action == "TradeState" then
		latestState = a
		local ownOffered = {}
		for _, item in ipairs(a.OwnItems or {}) do ownOffered[item.Uid] = true end
		selectedUids = ownOffered
		renderInventory()
		renderOtherOffer(a.OtherItems)
		ownOfferCount.Text = "В твоём предложении: " .. tostring(#(a.OwnItems or {}))
		otherOfferCount.Text = "Предлагает игрок: " .. tostring(#(a.OtherItems or {}))
		if a.OwnReady then
			readyButton.Text = "ОТМЕНИТЬ ГОТОВНОСТЬ"
			readyButton.BackgroundColor3 = THEME.Gold
		else
			readyButton.Text = "ГОТОВ К ОБМЕНУ"
			readyButton.BackgroundColor3 = THEME.Green
		end
		if a.OwnReady and a.OtherReady then
			readyStatus.Text = "Подтверждение получено с обеих сторон..."
		elseif a.OwnReady then
			readyStatus.Text = "Ты готов — ждём второго игрока"
		elseif a.OtherReady then
			readyStatus.Text = "Второй игрок готов — подтверди обмен"
		else
			readyStatus.Text = "Оба должны подтвердить обмен"
		end
	elseif action == "TradeCompleted" then
		activeTrade = false
		tradeWindow.Visible = false
		selectedUids = {}
		latestState = nil
		syncTradeOverlay()
		readyStatus.Text = "Обмен успешно завершён!"
	elseif action == "TradeCancelled" then
		activeTrade = false
		tradeWindow.Visible = false
		selectedUids = {}
		latestState = nil
		syncTradeOverlay()
		readyStatus.Text = "Обмен отменён: " .. tostring(a or "")
	elseif action == "Error" then
		readyStatus.Text = tostring(a or "Произошла ошибка")
		warn("[Trade] " .. tostring(a))
	end
end)
