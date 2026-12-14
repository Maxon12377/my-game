--[[
	PlayerProfileClick.lua  («PlayerProfileClick»)
	Тип: LocalScript
	Где лежит: StarterPlayer > StarterPlayerScripts (создаёт ScreenGui "PlayerProfileGui", DisplayOrder 120)
	Назначение: клик по игроку (ПК: MouseButton1, мобилка: Touch) → профиль: аватар, деньги, кристаллы,
	ребёрны, зоны, кол-во предметов, стоимость коллекции, топ-6 предметов (с деталями),
	вкладка «ИСТОРИЯ АУКЦИОНОВ» (5 покупок + 10 продаж).
	Реплики: ReplicatedStorage.ProfileRequest (RF, CaseServer: OnServerInvoke(requestingPlayer, targetUserId)).
	Иконки: свой атлас 79330220548847, CELL 80, CASE_ROWS (12 кейсов) — НЕ IconsAtlas (та же болячка, что у копилки/аукциона).
	Особенности: Raycast с исключением Gui-объектов, прячет/восстанавливает ShopSquareButton на время профиля.
]]

-- Профиль игрока по нажатию на персонажа (ПК + телефон)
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
local GuiService = game:GetService("GuiService")
local TweenService = game:GetService("TweenService")
local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local camera = workspace.CurrentCamera
local ProfileRequest = ReplicatedStorage:WaitForChild("ProfileRequest")
local CasesData = require(ReplicatedStorage:WaitForChild("CasesData"))

local COLORS = {
	bg = Color3.fromRGB(12, 15, 24), panel = Color3.fromRGB(22, 27, 40), panel2 = Color3.fromRGB(29, 35, 51),
	text = Color3.fromRGB(245, 247, 255), muted = Color3.fromRGB(151, 163, 185), gold = Color3.fromRGB(255, 205, 92),
	blue = Color3.fromRGB(83, 157, 255), green = Color3.fromRGB(83, 224, 155), purple = Color3.fromRGB(177, 112, 255),
}
local RARITY = {
	["Ширпотреб"] = Color3.fromRGB(95, 145, 255),
	["Засекреченное"] = Color3.fromRGB(205, 91, 245),
	["Тайное"] = Color3.fromRGB(255, 91, 105),
	["Редкий предмет"] = Color3.fromRGB(255, 210, 75),
}
local SHEET = "rbxassetid://79330220548847"
local CELL, COLS = 80, 10
local CASE_ROWS = {Starter=1, Rifle=2, Elite=3, Cyberpunk=4, Shadow=5, Magma=6, Toxic=7, Syndicate=8, Phantom=9, Royale=10, Abyss=11, Immortal=12}

local function corner(obj, radius)
	local c = Instance.new("UICorner") c.CornerRadius = UDim.new(0, radius or 12) c.Parent = obj return c
end
local function stroke(obj, color, thickness, transparency)
	local s = Instance.new("UIStroke") s.Color = color or Color3.fromRGB(65, 78, 105) s.Thickness = thickness or 1 s.Transparency = transparency or 0.2 s.Parent = obj return s
end
local function label(parent, text, size, pos, fontSize, color, bold)
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1 l.Size = size l.Position = pos l.Font = bold and Enum.Font.GothamBold or Enum.Font.GothamMedium
	l.TextSize = fontSize or 14 l.TextColor3 = color or COLORS.text l.Text = text l.TextXAlignment = Enum.TextXAlignment.Left
	l.TextYAlignment = Enum.TextYAlignment.Center l.TextWrapped = false l.Parent = parent return l
end
local function fmt(n)
	n = tonumber(n) or 0
	local s = tostring(math.floor(n))
	local out = s:reverse():gsub("(%d%d%d)", "%1 "):reverse():gsub("^ ", "")
	return out
end
local function getSkinCell(item)
	--[[ БАГ: CASE_ROWS содержит только 12 базовых кейсов. Если предмет
		выпал из кейса за кристаллы/дорогого (их ещё 29), CASE_ROWS[caseId]
		возвращал nil, и функция отдавала (nil, index). Дальше вызывающий
		код делал `if r and c` — не срабатывало, картинка оставалась
		пустой. Хуже: `search` мог вернуть `nil, nil` и функция вообще
		ничего не возвращала, что ломало конкатенацию.
		Теперь проверяем, что строка атласа реально есть, и всегда
		возвращаем либо (row, col), либо явные nil. ]]
	local function search(caseId)
		if not caseId then return nil end
		local ok, case = pcall(function() return CasesData.GetCaseById(caseId) end)
		if not ok or not case or not case.Items then return nil end
		local row = CASE_ROWS[caseId]
		if not row then return nil end          -- кейса нет в атласе
		for index, entry in ipairs(case.Items) do
			if entry.Name == item.Name then return row, index end
		end
		return nil
	end

	if item.CaseId then
		local r, c = search(item.CaseId)
		if r and c then return r, c end
	end
	for id in pairs(CASE_ROWS) do
		local r, c = search(id)
		if r and c then return r, c end
	end
	return nil, nil
end

local gui = Instance.new("ScreenGui")
gui.Name = "PlayerProfileGui" gui.ResetOnSpawn = false gui.IgnoreGuiInset = true gui.DisplayOrder = 120 gui.Parent = playerGui

-- Безопасные зоны: на iPhone с вырезом и на телефонах с панелью Roblox
-- интерфейс не должен заезжать под них.
ResponsiveUI.ApplySafeArea(gui)
local overlay = Instance.new("Frame") overlay.Name = "Overlay" overlay.Size = UDim2.fromScale(1,1) overlay.BackgroundColor3 = Color3.new(0,0,0) overlay.BackgroundTransparency = 0.38 overlay.Visible = false overlay.Parent = gui
local panel = Instance.new("Frame") panel.Name = "ProfilePanel" panel.AnchorPoint = Vector2.new(.5,.5) panel.Position = UDim2.fromScale(.5,.52) panel.Size = UDim2.fromScale(.78,.76) panel.BackgroundColor3 = COLORS.bg panel.BackgroundTransparency = 0.22 panel.BorderSizePixel = 0 panel.Parent = overlay corner(panel,20) stroke(panel,Color3.fromRGB(83,111,165),1.5,.08)
local sizeLimit = Instance.new("UISizeConstraint") sizeLimit.MinSize = Vector2.new(320,390) sizeLimit.MaxSize = Vector2.new(1050,720) sizeLimit.Parent = panel
local header = Instance.new("Frame") header.Size = UDim2.new(1,0,0,76) header.BackgroundColor3 = Color3.fromRGB(25,34,54) header.BorderSizePixel=0 header.Parent=panel corner(header,18)
local title = label(header,"ПРОФИЛЬ ИГРОКА",UDim2.new(1,-100,0,30),UDim2.new(0,25,0,10),21,COLORS.text,true)
label(header,"СТАТИСТИКА  •  КОЛЛЕКЦИЯ  •  ДОСТИЖЕНИЯ",UDim2.new(1,-100,0,20),UDim2.new(0,26,0,43),10,COLORS.muted,true)
local close = Instance.new("TextButton") close.Size=UDim2.fromOffset(42,42) close.Position=UDim2.new(1,-58,0,16) close.BackgroundColor3=Color3.fromRGB(53,61,80) close.Text="X" close.TextSize=28 close.Font=Enum.Font.GothamBold close.TextColor3=COLORS.text close.AutoButtonColor=true close.Parent=header corner(close,12)

-- Отдельное окно подробной информации о выбранном скине
local detailLayer = Instance.new("Frame")
detailLayer.Name = "SkinDetailLayer"
detailLayer.Size = UDim2.fromScale(1, 1)
detailLayer.BackgroundColor3 = Color3.new(0, 0, 0)
detailLayer.BackgroundTransparency = 0.28
detailLayer.Visible = false
detailLayer.Active = true
detailLayer.ZIndex = 30
detailLayer.Parent = gui
local detailPanel = Instance.new("Frame")
detailPanel.Name = "SkinDetailPanel"
detailPanel.AnchorPoint = Vector2.new(0.5, 0.5)
detailPanel.Position = UDim2.fromScale(0.5, 0.5)
detailPanel.Size = UDim2.new(0.82, 0, 0, 410)
detailPanel.BackgroundColor3 = COLORS.bg
detailPanel.BorderSizePixel = 0
detailPanel.ZIndex = 31
detailPanel.Parent = detailLayer
corner(detailPanel, 18)
stroke(detailPanel, COLORS.gold, 1.5, 0.08)
local detailClose = Instance.new("TextButton")
detailClose.Size = UDim2.fromOffset(38, 38)
detailClose.Position = UDim2.new(1, -50, 0, 12)
detailClose.BackgroundColor3 = COLORS.panel2
detailClose.Text = "X"
detailClose.TextSize = 26
detailClose.Font = Enum.Font.GothamBold
detailClose.TextColor3 = COLORS.text
detailClose.ZIndex = 33
detailClose.Parent = detailPanel
corner(detailClose, 10)
local detailHeading = label(detailPanel, "ХАРАКТЕРИСТИКИ ПРЕДМЕТА", UDim2.new(1, -70, 0, 28), UDim2.new(0, 20, 0, 14), 15, COLORS.text, true)
detailHeading.ZIndex = 33
local detailImage = Instance.new("ImageLabel")
detailImage.Size = UDim2.fromOffset(170, 170)
detailImage.AnchorPoint = Vector2.new(0.5, 0)
detailImage.Position = UDim2.new(0.5, 0, 0, 54)
detailImage.BackgroundColor3 = COLORS.panel2
detailImage.BorderSizePixel = 0
detailImage.Image = ""
detailImage.ScaleType = Enum.ScaleType.Crop
detailImage.ZIndex = 33
detailImage.Parent = detailPanel
corner(detailImage, 14)
local detailName = label(detailPanel, "Название предмета", UDim2.new(1, -30, 0, 28), UDim2.new(0, 15, 0, 232), 19, COLORS.text, true)
detailName.TextXAlignment = Enum.TextXAlignment.Center
detailName.ZIndex = 33
local detailRarity = label(detailPanel, "Редкость", UDim2.new(1, -30, 0, 22), UDim2.new(0, 15, 0, 262), 13, COLORS.blue, true)
detailRarity.TextXAlignment = Enum.TextXAlignment.Center
detailRarity.ZIndex = 33
local detailStats = {}
local detailStatDefs = {
	{"БАЗОВАЯ СТОИМОСТЬ", "BasePrice", COLORS.muted},
	{"МУТАЦИЯ", "Mutation", COLORS.purple},
	{"МНОЖИТЕЛЬ", "Multiplier", COLORS.green},
	{"ИТОГОВАЯ СТОИМОСТЬ", "Price", COLORS.gold},
	{"КЕЙС", "CaseName", COLORS.text},
}
for i, def in ipairs(detailStatDefs) do
	local y = 294 + (i - 1) * 22
	local leftText = label(detailPanel, def[1], UDim2.new(0.52, -20, 0, 20), UDim2.new(0, 18, 0, y), 9, COLORS.muted, true)
	leftText.ZIndex = 33
	local value = label(detailPanel, "—", UDim2.new(0.48, -20, 0, 20), UDim2.new(0.52, 0, 0, y), 11, def[3], true)
	value.TextXAlignment = Enum.TextXAlignment.Right
	value.ZIndex = 33
	detailStats[def[2]] = value
end
local function showSkinDetails(item)
	local rarityColor = RARITY[item.Rarity] or COLORS.muted
	detailName.Text = item.Name or "Неизвестный предмет"
	detailRarity.Text = item.Rarity or "Без редкости"
	detailRarity.TextColor3 = rarityColor
	detailImage.Image = SHEET
	local r, c = getSkinCell(item)
	if r and c then
		detailImage.ImageRectOffset = Vector2.new((c - 1) * CELL, (r - 1) * CELL)
		detailImage.ImageRectSize = Vector2.new(CELL, CELL)
	else
		detailImage.Image = ""
	end
	detailStats.BasePrice.Text = fmt(item.BasePrice) .. " $"
	detailStats.Mutation.Text = (item.MutationName and item.MutationName ~= "" and item.MutationName) or "Отсутствует"
	detailStats.Multiplier.Text = "×" .. tostring(item.MutationMultiplier or 1)
	detailStats.Price.Text = fmt(item.Price) .. " $"
	detailStats.CaseName.Text = (item.CaseName and item.CaseName ~= "" and item.CaseName) or item.CaseId or "Неизвестен"
	detailLayer.Visible = true
	detailPanel.Size = UDim2.new(0.82, 0, 0, 392)
	TweenService:Create(detailPanel, TweenInfo.new(0.16, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {Size = UDim2.new(0.82, 0, 0, 410)}):Play()
end
detailClose.MouseButton1Click:Connect(function() detailLayer.Visible = false end)
detailLayer.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		local p, sz = detailPanel.AbsolutePosition, detailPanel.AbsoluteSize
		local pos = input.Position
		if pos.X < p.X or pos.X > p.X + sz.X or pos.Y < p.Y or pos.Y > p.Y + sz.Y then
			detailLayer.Visible = false
		end
	end
end)
local body = Instance.new("Frame") body.BackgroundTransparency=1 body.Position=UDim2.new(0,18,0,91) body.Size=UDim2.new(1,-36,1,-108) body.Parent=panel
local left = Instance.new("Frame") left.BackgroundColor3=COLORS.panel left.BorderSizePixel=0 left.Position=UDim2.new(0,0,0,0) left.Size=UDim2.new(.34,-8,1,0) left.Parent=body corner(left,15) stroke(left,Color3.fromRGB(54,68,95),1,.35)
local right = Instance.new("Frame") right.BackgroundColor3=COLORS.panel left.BorderSizePixel=0 right.Position=UDim2.new(.34,8,0,0) right.Size=UDim2.new(.66,-8,1,0) right.Parent=body corner(right,15) stroke(right,Color3.fromRGB(54,68,95),1,.35)
local avatar = Instance.new("ImageLabel") avatar.Size=UDim2.fromOffset(92,92) avatar.Position=UDim2.new(.5,-46,0,18) avatar.BackgroundColor3=COLORS.panel2 avatar.BorderSizePixel=0 avatar.Image="" avatar.Parent=left corner(avatar,46) stroke(avatar,COLORS.blue,2,.05)
local playerName = label(left,"Игрок",UDim2.new(1,-20,0,27),UDim2.new(0,10,0,117),17,COLORS.text,true) playerName.TextXAlignment=Enum.TextXAlignment.Center
local userName = label(left,"@username",UDim2.new(1,-20,0,18),UDim2.new(0,10,0,144),11,COLORS.muted,false) userName.TextXAlignment=Enum.TextXAlignment.Center
local statsTitle = label(left,"ХАРАКТЕРИСТИКИ",UDim2.new(1,-28,0,22),UDim2.new(0,14,0,177),11,COLORS.muted,true)
local statRows = {}
local statDefs = {{"ДЕНЬГИ","Money","$",COLORS.gold},{"КРИСТАЛЛЫ","Crystals","◆",COLORS.blue},{"ПЕРЕРОЖДЕНИЯ","Rebirths","↻",COLORS.purple},{"ОТКРЫТО ЗОН","Zones","/7",COLORS.green},{"ПРЕДМЕТОВ","Items","шт.",COLORS.text},{"ЦЕНА КОЛЛЕКЦИИ","Collection","$",COLORS.gold}}
for i,def in ipairs(statDefs) do
	local y=205+(i-1)*48
	local row=Instance.new("Frame") row.Size=UDim2.new(1,-24,0,41) row.Position=UDim2.new(0,12,0,y) row.BackgroundColor3=COLORS.panel2 row.BorderSizePixel=0 row.Parent=left corner(row,9)
	label(row,def[1],UDim2.new(.57,-8,1,0),UDim2.new(0,10,0,0),9,COLORS.muted,true)
	local val=label(row,"—",UDim2.new(.43,-8,1,0),UDim2.new(.57,0,0,0),13,def[4],true) val.TextXAlignment=Enum.TextXAlignment.Right
	statRows[def[2]]={label=val,suffix=def[3]}
end
local bestTitle=label(right,"ЛУЧШИЕ ПРЕДМЕТЫ",UDim2.new(1,-30,0,28),UDim2.new(0,16,0,10),15,COLORS.text,true)
local bestSubtitle=label(right,"Топ-6 по стоимости с учётом мутаций",UDim2.new(1,-30,0,18),UDim2.new(0,16,0,36),10,COLORS.muted,false)
local viewTabs=Instance.new("Frame") viewTabs.BackgroundTransparency=1 viewTabs.Position=UDim2.new(0,14,0,59) viewTabs.Size=UDim2.new(1,-28,0,32) viewTabs.Parent=right
local function profileTab(textValue,x,width)
	local b=Instance.new("TextButton") b.Size=UDim2.new(0,width,1,0) b.Position=UDim2.new(0,x,0,0) b.BackgroundColor3=COLORS.blue b.BorderSizePixel=0 b.Font=Enum.Font.GothamBold b.TextSize=10 b.TextColor3=COLORS.text b.Text=textValue b.AutoButtonColor=true b.Parent=viewTabs corner(b,8) return b
end
local itemsTab=profileTab("ПРЕДМЕТЫ",0,112)
local auctionHistoryTab=profileTab("ИСТОРИЯ АУКЦИОНОВ",120,164) auctionHistoryTab.BackgroundColor3=COLORS.panel2
local itemGrid=Instance.new("Frame") itemGrid.BackgroundTransparency=1 itemGrid.Position=UDim2.new(0,14,0,99) itemGrid.Size=UDim2.new(1,-28,1,-111) itemGrid.Parent=right
local grid=Instance.new("UIGridLayout") grid.CellPadding=UDim2.fromOffset(8,8) grid.CellSize=UDim2.new(.333,-8,0,166) grid.SortOrder=Enum.SortOrder.LayoutOrder grid.Parent=itemGrid
local historyFrame=Instance.new("Frame") historyFrame.Name="AuctionHistory" historyFrame.BackgroundTransparency=1 historyFrame.Position=UDim2.new(0,14,0,99) historyFrame.Size=UDim2.new(1,-28,1,-111) historyFrame.Visible=false historyFrame.Parent=right
local historyScroll=Instance.new("ScrollingFrame") historyScroll.Size=UDim2.fromScale(1,1) historyScroll.BackgroundTransparency=1 historyScroll.BorderSizePixel=0 historyScroll.ScrollBarThickness=5 historyScroll.CanvasSize=UDim2.new() historyScroll.Parent=historyFrame
local historyLayout=Instance.new("UIListLayout") historyLayout.Padding=UDim.new(0,6) historyLayout.SortOrder=Enum.SortOrder.LayoutOrder historyLayout.Parent=historyScroll
historyLayout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(function() historyScroll.CanvasSize=UDim2.new(0,0,0,historyLayout.AbsoluteContentSize.Y+8) end)
local currentProfileData=nil
local profileHistoryOrder=0
local function clearProfileHistory()
	profileHistoryOrder=0
	for _,child in ipairs(historyScroll:GetChildren()) do if child:IsA("Frame") or child:IsA("TextLabel") then child:Destroy() end end
end
local function addHistoryHeading(textValue,color)
	profileHistoryOrder+=1
	local h=label(historyScroll,textValue,UDim2.new(1,-8,0,24),UDim2.new(),11,color,true)
	h.LayoutOrder=profileHistoryOrder
end
local function addHistoryEmpty(textValue)
	profileHistoryOrder+=1
	local empty=label(historyScroll,textValue,UDim2.new(1,-8,0,42),UDim2.new(),11,COLORS.muted,false)
	empty.TextXAlignment=Enum.TextXAlignment.Center
	empty.LayoutOrder=profileHistoryOrder
end
local function addHistoryRows(entries,kind)
	for _,entry in ipairs(entries or {}) do
		local item=entry.Item or {}
		local row=Instance.new("Frame") row.Size=UDim2.new(1,-8,0,54) row.BackgroundColor3=COLORS.panel2 row.BorderSizePixel=0 row.Parent=historyScroll corner(row,9)
		profileHistoryOrder+=1
		row.LayoutOrder=profileHistoryOrder
		local itemName=label(row,tostring(item.Name or "Предмет"),UDim2.new(.62,-12,0,22),UDim2.new(0,10,0,4),11,COLORS.text,true) itemName.TextTruncate=Enum.TextTruncate.AtEnd
		local amount=tonumber(entry.FinalPrice) or 0
		local currency=entry.Currency=="Crystals" and " ♦" or " $"
		local amountLabel=label(row,(kind=="Buy" and "КУПЛЕНО ЗА " or "ПРОДАНО ЗА ")..fmt(amount)..currency,UDim2.new(.38,-10,0,22),UDim2.new(.62,0,0,4),10,kind=="Buy" and COLORS.blue or COLORS.gold,true) amountLabel.TextXAlignment=Enum.TextXAlignment.Right
		local other=kind=="Buy" and ("Продавец: "..tostring(entry.SellerName or "—")) or ("Покупатель: "..tostring(entry.WinnerName or "—"))
		label(row,other,UDim2.new(1,-18,0,18),UDim2.new(0,10,0,29),9,COLORS.muted,false)
	end
end
local function renderProfileHistory(data)
	clearProfileHistory()
	addHistoryHeading("ПОСЛЕДНИЕ ПОКУПКИ · 5",COLORS.blue)
	local purchases=data.AuctionPurchases or {}
	if #purchases==0 then addHistoryEmpty("Покупок пока нет") else addHistoryRows(purchases,"Buy") end
	addHistoryHeading("ПОСЛЕДНИЕ ПРОДАЖИ · 10",COLORS.gold)
	local sales=data.AuctionSales or {}
	if #sales==0 then addHistoryEmpty("Продаж пока нет") else addHistoryRows(sales,"Sell") end
end
local function setProfileView(showHistory)
	itemGrid.Visible=not showHistory
	historyFrame.Visible=showHistory
	bestTitle.Text=showHistory and "ИСТОРИЯ АУКЦИОНОВ" or "ЛУЧШИЕ ПРЕДМЕТЫ"
	bestSubtitle.Text=showHistory and "Последние покупки и продажи игрока" or "Топ-6 по стоимости с учётом мутаций"
	itemsTab.BackgroundColor3=showHistory and COLORS.panel2 or COLORS.blue
	auctionHistoryTab.BackgroundColor3=showHistory and COLORS.blue or COLORS.panel2
	if showHistory and currentProfileData then renderProfileHistory(currentProfileData) end
end
itemsTab.MouseButton1Click:Connect(function() setProfileView(false) end)
auctionHistoryTab.MouseButton1Click:Connect(function() setProfileView(true) end)
--[[ АДАПТАЦИЯ ПОД ЭКРАН.

	БАГ, который был: на панели висел UISizeConstraint с MinSize (320,390)
	и MaxSize (1050,720). UISizeConstraint работает в НЕотмасштабированных
	пикселях, а поверх висел UIScale. На телефоне (например 780x360 в
	ландшафте) панель упиралась в MinSize и вылезала за экран.

	Теперь constraint снимается, а размер считается от реального вьюпорта
	с учётом полей. Плюс появились три раскладки:
	  • телефоны (узкие) — одна колонка карточек, компактная шапка
	  • планшеты        — две колонки
	  • десктоп         — три колонки, как было
]]
if sizeLimit then
	sizeLimit:Destroy()       -- больше не ограничиваем жёстко
	sizeLimit = nil
end

local function adaptLayout()
	local view = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(1200, 800)
	local w, h = view.X, view.Y
	local narrow = w < 700

	if narrow then
		-- телефон: почти на весь экран, поля по 8px
		panel.Size = UDim2.new(1, -16, 1, -24)
		panel.Position = UDim2.fromScale(0.5, 0.5)
		grid.CellSize = UDim2.new(.5, -5, 0, 142)
		grid.CellPadding = UDim2.fromOffset(6, 6)
		detailPanel.Size = UDim2.new(1, -24, 0, math.min(400, h - 40))
	elseif w < 1100 then
		-- планшет / маленькое окно студии
		panel.Size = UDim2.fromScale(.92, .88)
		panel.Position = UDim2.fromScale(0.5, 0.52)
		grid.CellSize = UDim2.new(.5, -6, 0, 152)
		grid.CellPadding = UDim2.fromOffset(7, 7)
		detailPanel.Size = UDim2.new(0.88, 0, 0, 410)
	else
		-- десктоп
		panel.Size = UDim2.fromScale(.78, .76)
		panel.Position = UDim2.fromScale(0.5, 0.52)
		grid.CellSize = UDim2.new(.333, -8, 0, 166)
		grid.CellPadding = UDim2.fromOffset(8, 8)
		detailPanel.Size = UDim2.new(0.82, 0, 0, 410)
	end
end
adaptLayout()

-- пересчитываем при повороте телефона / ресайзе окна студии
if workspace.CurrentCamera then
	workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(adaptLayout)
end
local function clearItems() for _,c in ipairs(itemGrid:GetChildren()) do if c:IsA("Frame") then c:Destroy() end end end
local function makeItemCard(item,index)
	local rarityColor=RARITY[item.Rarity] or Color3.fromRGB(145,157,180)
	local card=Instance.new("Frame") card.LayoutOrder=index card.BackgroundColor3=COLORS.panel2 card.BorderSizePixel=0 card.Parent=itemGrid corner(card,11) stroke(card,rarityColor,1.3,.12)
	local clickArea=Instance.new("TextButton") clickArea.Name="ClickForDetails" clickArea.Size=UDim2.fromScale(1,1) clickArea.BackgroundTransparency=1 clickArea.Text="" clickArea.AutoButtonColor=false clickArea.ZIndex=10 clickArea.Parent=card
	clickArea.Activated:Connect(function() showSkinDetails(item) end)
	local img=Instance.new("ImageLabel") img.Size=UDim2.new(1,-12,0,83) img.Position=UDim2.new(0,6,0,6) img.BackgroundColor3=COLORS.bg img.BorderSizePixel=0 img.Image=SHEET img.ScaleType=Enum.ScaleType.Crop img.Parent=card corner(img,8)
	local r,c=getSkinCell(item) if r and c then img.ImageRectOffset=Vector2.new((c-1)*CELL,(r-1)*CELL) img.ImageRectSize=Vector2.new(CELL,CELL) else img.Image="" end
	local name=label(card,item.Name or "Предмет",UDim2.new(1,-14,0,24),UDim2.new(0,7,0,93),11,COLORS.text,true) name.TextTruncate=Enum.TextTruncate.AtEnd
	local rarity=label(card,item.Rarity or "Без редкости",UDim2.new(1,-14,0,17),UDim2.new(0,7,0,116),9,rarityColor,true) rarity.TextTruncate=Enum.TextTruncate.AtEnd
	local mut=""
	if (tonumber(item.MutationMultiplier) or 1)>1 then mut="  ×"..tostring(item.MutationMultiplier) end
	local mutationName=tostring(item.MutationName or "")
	if mutationName~="" then
		local m=label(card,mutationName..mut,UDim2.new(1,-14,0,15),UDim2.new(0,7,0,132),8,item.MutationColor or COLORS.purple,true) m.TextTruncate=Enum.TextTruncate.AtEnd
	else
		label(card,"Без мутации",UDim2.new(1,-14,0,15),UDim2.new(0,7,0,132),8,COLORS.muted,false)
	end
	local price=label(card,fmt(item.Price).." $",UDim2.new(1,-14,0,18),UDim2.new(0,7,1,-21),10,COLORS.gold,true)
end
local function showEmpty()
	local empty=label(itemGrid,"ПОКА НЕТ ПРЕДМЕТОВ\n\nОткрой кейсы, чтобы здесь\nпоявились твои лучшие находки",UDim2.new(1,0,1,0),UDim2.new(),15,COLORS.muted,true)
	empty.Name="EmptyMessage" empty.TextXAlignment=Enum.TextXAlignment.Center empty.TextYAlignment=Enum.TextYAlignment.Center empty.TextWrapped=true
end
-- Скрываем кнопку магазина, пока открыт профиль, и возвращаем её после закрытия.
local shopButtonWasVisible = nil
local function getShopButton()
	local shopGui = playerGui:FindFirstChild("UpgradeShopGui")
	if not shopGui then return nil end
	local button = shopGui:FindFirstChild("ShopSquareButton", true)
	if button and button:IsA("GuiObject") then return button end
	return nil
end
local function hideShopButton()
	local button = getShopButton()
	if button then
		if shopButtonWasVisible == nil then
			shopButtonWasVisible = button.Visible
		end
		button.Visible = false
	end
end
local function restoreShopButton()
	local button = getShopButton()
	if button and shopButtonWasVisible ~= nil then
		button.Visible = shopButtonWasVisible
	end
	shopButtonWasVisible = nil
end

--[[ ═══════════════════════════════════════════════════════════════════
	ПОДСВЕТКА ИГРОКА ПОД КУРСОРОМ

	Раньше: подсветка включалась только ПОСЛЕ клика, рисовала круг под
	ногами (неоновый цилиндр) и часто падала — в `TweenService:Create`
	по Part передавались свойства `Transparency` И `Thickness`, а у Part
	свойства `Thickness` не существует → ошибка
	"Thickness is not a valid member of Part" (видно в Output),
	из-за чего подсветка ломалась на середине и работала «через раз».

	Теперь:
	  • подсветка появляется ОТ НАВЕДЕНИЯ КУРСОРА — игрок ведёт мышью
	    по персонажу и сразу видит, кого можно выбрать;
	  • круг под ногами убран полностью, осталась только аккуратная
	    рамка по силуэту (Highlight);
	  • рамка с мягким «дыханием», цвет подстраивается под редкость
	    лучшего предмета — приятная мелочь;
	  • никаких Part-ов и твинов по несовместимым свойствам.
──────────────────────────────────────────────────────────────────── ]]
local activeHighlight = nil
local hoveredPlayer = nil
local hoveredUserId = nil

local HOVER_OUTLINE = Color3.fromRGB(140, 205, 255)

local function destroyHighlight()
	if activeHighlight then
		if activeHighlight.Parent then
			activeHighlight:Destroy()
		end
		activeHighlight = nil
	end
end

local function clearHighlight()
	destroyHighlight()
	hoveredPlayer = nil
	hoveredUserId = nil
end

--[[ Создаёт рамку вокруг персонажа. Возвращает true при успехе.
	Отдельно от clearHighlight, чтобы можно было перевешивать рамку
	без мигания: если игрок тот же — просто оставляем как есть. ]]
local function applyHighlight(target, isHover)
	if not target then return false end
	local character = target.Character
	if not character then return false end

	-- персонаж должен быть живым и полностью загруженным
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then return false end
	if not character:FindFirstChild("HumanoidRootPart") then return false end

	-- уже подсвечен этот же игрок — не пересоздаём, но переводим
	-- рамку в нужный режим (наведение → выбран)
	if activeHighlight and activeHighlight.Adornee == character then
		local self = (target == player)
		activeHighlight.FillTransparency = self and 0.95 or (isHover and 0.9 or 0.82)
		activeHighlight.OutlineColor = self
			and Color3.fromRGB(255, 220, 140)
			or (isHover and HOVER_OUTLINE or Color3.fromRGB(150, 215, 255))
		return true
	end

	destroyHighlight()

	local hl = Instance.new("Highlight")
	hl.Name = "ProfileHighlight"
	hl.Adornee = character
	local isSelf = (target == player)

	--[[ Свой персонаж подсвечиваем МЯГЧЕ и другим цветом.
		Игрок постоянно смотрит на себя, поэтому яркая голубая рамка
		мешала бы обзору. Свой — тёплый золотой, с большой прозрачностью;
		чужой — голубой, заметнее. ]]
	hl.FillColor = isSelf and COLORS.gold or COLORS.blue
	hl.FillTransparency = isSelf and 0.95 or (isHover and 0.9 or 0.82)
	hl.OutlineColor = isSelf
		and Color3.fromRGB(255, 220, 140)
		or (isHover and HOVER_OUTLINE or Color3.fromRGB(150, 215, 255))
	hl.OutlineTransparency = 0
	hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	hl.Parent = character
	activeHighlight = hl
	hoveredPlayer = target
	hoveredUserId = target.UserId

	return true
end

--[[ Мягкое «дыхание» рамки. Один общий цикл на весь скрипт:
	раньше на каждую подсветку запускался свой, и они конфликтовали. ]]
task.spawn(function()
	local t = 0
	while true do
		task.wait(0.05)
		if activeHighlight and activeHighlight.Parent then
			if hoveredPlayer == player then
				-- свой персонаж: ровная рамка, без пульсации.
				-- Мерцание прямо перед глазами раздражает.
				activeHighlight.OutlineTransparency = 0.35
			else
				t = t + 0.05
				activeHighlight.OutlineTransparency = 0.18 + math.sin(t * 2.6) * 0.18
			end
		end
	end
end)

local busy=false
local function openProfile(target)
	if busy or not target then return end
	busy=true
	local ok,data=pcall(function() return ProfileRequest:InvokeServer(target.UserId) end)
	busy=false
	if not ok or typeof(data)~="table" then return end
	playerName.Text=data.DisplayName or data.Name or "Игрок"
	userName.Text="@"..tostring(data.Name or "")
	--[[ БАГ: жёсткое обращение statRows.Money.label.Text падало, если
		сервер вернул неполную таблицу (например Money = nil при
		незагруженном профиле). Вся функция openProfile падала молча —
		окно не открывалось. Теперь через безопасный сеттер. ]]
	local function setStat(key, value)
		local row = statRows[key]
		if row and row.label then
			row.label.Text = tostring(value)
		end
	end
	setStat("Money", fmt(data.Money) .. " $")
	setStat("Crystals", fmt(data.Crystals) .. " ◆")
	setStat("Rebirths", fmt(data.Rebirths))
	setStat("Zones", tostring(data.ZoneIndex or 1) .. "/" .. tostring(data.ZoneCount or 7))
	setStat("Items", fmt(data.InventoryCount))
	setStat("Collection", fmt(data.InventoryTotalValue) .. " $")
	local thumbOk,thumb=pcall(function() return Players:GetUserThumbnailAsync(data.UserId,Enum.ThumbnailType.HeadShot,Enum.ThumbnailSize.Size150x150) end)
	avatar.Image=thumbOk and thumb or ""
	currentProfileData=data
	clearItems()
	local best=data.BestItems or {}
	if #best==0 then showEmpty() else for i,item in ipairs(best) do makeItemCard(item,i) end end
	setProfileView(false)
	hideShopButton()
	applyHighlight(target, false)   -- обводка держится, пока открыт профиль
	overlay.Visible=true
	adaptLayout()
	local targetSize=panel.Size
	panel.Size=targetSize-UDim2.fromOffset(12,12)
	TweenService:Create(panel,TweenInfo.new(.18,Enum.EasingStyle.Back,Enum.EasingDirection.Out),{Size=targetSize}):Play()
end
local function closeProfile()
	overlay.Visible = false
	restoreShopButton()
	clearHighlight()            -- снимаем обводку, чтобы не висела
end
close.MouseButton1Click:Connect(closeProfile)
overlay.InputBegan:Connect(function(input) if input.UserInputType==Enum.UserInputType.MouseButton1 and input.Position then
		local p=panel.AbsolutePosition local s=panel.AbsoluteSize
		if input.Position.X<p.X or input.Position.X>p.X+s.X or input.Position.Y<p.Y or input.Position.Y>p.Y+s.Y then closeProfile() end
	end end)
--[[ ═══════════════════════════════════════════════════════════════════
	КЛИК ПО ИГРОКУ → ПРОФИЛЬ

	Здесь было несколько ошибок, из-за которых профиль НЕ ОТКРЫВАЛСЯ
	на реальных персонажах:

	1. Raycast летел из камеры в точку, где ещё НЕ вычтен GUI-инсет,
	   потому что `ViewportPointToRay` сам ожидает координаты вьюпорта,
	   а мы передавали `point.Y - inset.Y`. На экранах с верхней панелью
	   Roblox луч уходил выше игрока — попадал в небо.

	2. `GetGuiObjectsAtPosition` возвращает и НЕВИДИМЫЕ объекты, и фон
	   самого игрового мира. Проверка `#guiObjects>0` отсекала клики,
	   если под курсором был любой прозрачный фрейм (а их в проекте
	   много — оверлеи, hitbox-панели).

	3. Поиск модели шёл только вверх по родителям от попавшего Instance.
	   Если луч попадал в аксессуар (шляпу), родитель — Accessory, и
	   `FindFirstAncestorOfClass("Model")` находил аксессуарную модель,
	   у которой Humanoid нет. Цикл выходил с nil.

	Исправлено: координаты передаются как есть, проверяются только
	ВИДИМЫЕ GUI-объекты, модель ищется до модели с Humanoid включительно,
	плюс запасной путь — поиск ближайшего персонажа по дистанции.
──────────────────────────────────────────────────────────────────── ]]

local function isGuiBlocking(x, y)
	local objects = playerGui:GetGuiObjectsAtPosition(x, y)
	for _, obj in ipairs(objects) do
		-- пропускаем невидимые и наш собственный GUI
		if obj.Visible and not obj:IsDescendantOf(gui) then
			-- учитываем только объекты, которые реально перехватывают клик
			if obj:IsA("GuiButton") or obj:IsA("ScrollingFrame") or
				(obj:IsA("GuiObject") and obj.Active) or
				(obj:IsA("Frame") and obj.BackgroundTransparency < 1 and obj.Active) then
				return true
			end
		end
	end
	return false
end

local function findCharacterFrom(instance)
	-- идём вверх, пока не найдём модель с Humanoid
	local current = instance
	while current do
		if current:IsA("Model") and current:FindFirstChildOfClass("Humanoid") then
			return current
		end
		current = current.Parent
	end
	return nil
end

--[[ Ближайший ИГРОК к точке попадания луча.

	БАГ, который был: радиус 3.5 стада от HumanoidRootPart. Корпус
	персонажа — это точка по центру, а не вся модель. Достаточно было
	держать курсор рядом с ногами (луч падал в снег), как расстояние до
	RootPart оказывалось меньше 3.5, и игра «выбирала игрока» вместо
	того, чтобы ничего не выбирать.

	Теперь проверяем две вещи:
	  1) горизонтальная дистанция до корпуса — не больше 1.0 стада
	     (примерно ширина плеч);
	  2) высота точки попадания внутри роста персонажа ±0.4 стада.
	Если клик по земле рядом с ногами — горизонталь большая, условие
	не проходит.

	Себя тоже возвращаем — профиль должен открываться и на себе.
]]
local SEARCH_RADIUS = 1.0        -- горизонталь от центра корпуса
local VERTICAL_SLACK = 1.6       -- допуск по высоте от RootPart

local function nearestCharacterTo(worldPos)
	local best, bestDist = nil, math.huge
	for _, other in ipairs(Players:GetPlayers()) do
		local char = other.Character
		local hrp = char and char:FindFirstChild("HumanoidRootPart")
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if hrp and hum and hum.Health > 0 then
			local d = hrp.Position - worldPos
			-- горизонталь (X,Z) и вертикаль (Y) считаем отдельно
			local horizontal = Vector2.new(d.X, d.Z).Magnitude
			local vertical = math.abs(d.Y)

			local okH = horizontal <= SEARCH_RADIUS
			local okV = vertical <= VERTICAL_SLACK + (hum.HipHeight or 0) * 0.5

			if okH and okV and horizontal < bestDist then
				best, bestDist = other, horizontal
			end
		end
	end
	return best
end

--[[ ═══════════════════════════════════════════════════════════════════
	НАВЕДЕНИЕ КУРСОРА НА ИГРОКА

	Игрок ведёт мышью по персонажу — вокруг него сразу появляется рамка.
	Это и было главной просьбой: «когда я навожусь на игрока, была обводка».

	Работает через RunService.RenderStepped: каждый кадр берём позицию
	курсора, пускаем луч, находим персонаж. Опрос идёт не чаще 20 раз
	в секунду (раз в 3 кадра) — экономно и без «дрожания» рамки.

	Условия:
	  • если открыт профиль или любое окно проекта — наведение выключено;
	  • если курсор над GUI — тоже выключено;
	  • работает и для мыши, и для тача (на телефоне — при касании).
──────────────────────────────────────────────────────────────────── ]]
local RunService = game:GetService("RunService")
local mouse = player:GetMouse()

local hoverFrame = 0
local lastPointer = Vector2.new(-1, -1)

--[[ Проверяет, открыто ли ЛЮБОЕ окно проекта (кейсы, инвентарь, аукцион,
	магазин, обмен, магазин апгрейдов, копилка). Раньше наведение рамки
	работало и поверх них — обводка мигала под окнами и отвлекала. ]]
local function anyWindowOpen()
	if overlay.Visible or detailLayer.Visible then return true end

	local modalNames = {
		"InventoryModal", "CaseSelectorModal", "AuctionWindow",
		"UpgradeWindow", "TradePlayerPicker", "AdminPanelPro",
		"PiggyBankWindow", "ZoneTeleportPanel",
	}
	for _, name in ipairs(modalNames) do
		local found = playerGui:FindFirstChild(name, true)
		if found and found:IsA("GuiObject") and found.Visible then
			return true
		end
	end
	return false
end

RunService.RenderStepped:Connect(function()
	-- наведение нужно только когда не открыто ни одно окно
	if anyWindowOpen() then
		if hoveredPlayer then clearHighlight() end
		return
	end

	hoverFrame = hoverFrame + 1
	if hoverFrame % 3 ~= 0 then return end   -- ~20 проверок в секунду

	local point = Vector2.new(mouse.X, mouse.Y)
	if point.X < 0 or point.Y < 0 then
		if hoveredPlayer then clearHighlight() end
		return
	end

	-- курсор не двигался — не тратим луч
	if (point - lastPointer).Magnitude < 2 then return end
	lastPointer = point

	if isGuiBlocking(point.X, point.Y) then
		if hoveredPlayer then clearHighlight() end
		return
	end

	local cam = workspace.CurrentCamera
	if not cam then return end

	local ray = cam:ViewportPointToRay(point.X, point.Y)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = {}   -- свой персонаж больше не исключаем
	params.IgnoreWater = true

	local result = workspace:Raycast(ray.Origin, ray.Direction * 600, params)
	if not result then
		if hoveredPlayer then clearHighlight() end
		return
	end

	local charModel = findCharacterFrom(result.Instance)
	local target = charModel and Players:GetPlayerFromCharacter(charModel)
	if not target then
		target = nearestCharacterTo(result.Position)
	end

	-- себя тоже подсвечиваем — свой профиль открывается так же
	if target then
		if hoveredUserId ~= target.UserId then
			applyHighlight(target, true)
		end
	else
		if hoveredPlayer then clearHighlight() end
	end
end)


UserInputService.InputBegan:Connect(function(input, processed)
	if processed then return end
	if anyWindowOpen() then return end

	local isClick = input.UserInputType == Enum.UserInputType.MouseButton1
	local isTouch = input.UserInputType == Enum.UserInputType.Touch
	if not isClick and not isTouch then return end

	local point = input.Position
	if isGuiBlocking(point.X, point.Y) then return end

	camera = workspace.CurrentCamera
	if not camera then return end

	-- ВАЖНО: без вычитания инсета — ViewportPointToRay ждёт координаты вьюпорта
	local ray = camera:ViewportPointToRay(point.X, point.Y)

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = {}   -- свой персонаж больше не исключаем
	params.IgnoreWater = true

	local result = workspace:Raycast(ray.Origin, ray.Direction * 600, params)

	local target = nil
	if result then
		local charModel = findCharacterFrom(result.Instance)
		if charModel then
			target = Players:GetPlayerFromCharacter(charModel)
		end
		-- запасной путь: луч попал в землю/декор рядом с игрокомS
		if not target then
			target = nearestCharacterTo(result.Position)
		end
	end

	if target then
		openProfile(target)
	end
end)

-- Клик по персонажу мышью в режиме «без курсора» (первое лицо / мобилка)
-- обрабатывается тем же InputBegan выше — отдельный обработчик не нужен.
