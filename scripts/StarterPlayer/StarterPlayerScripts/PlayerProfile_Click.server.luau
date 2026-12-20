--[[
	PlayerProfileClick.lua  («PlayerProfileClick»)
	Тип: LocalScript
	Где лежит: StarterPlayer > StarterPlayerScripts (создаёт ScreenGui "PlayerProfileGui", DisplayOrder 120)
	Назначение: клик по игроку (ПК: MouseButton1, мобилка: Touch) → профиль: аватар, деньги, кристаллы,
	ребёрны, зоны, кол-во предметов, стоимость коллекции, топ-6 предметов (с деталями),
	вкладка «ИСТОРИЯ АУКЦИОНОВ» (5 покупок + 10 продаж).
	Реплики: ReplicatedStorage.ProfileRequest (RF, CaseServer: OnServerInvoke(requestingPlayer, targetUserId)).
	Иконки предметов: IconsAtlas с запасным старым атласом; праздничный декор: 131591123553065.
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
local IconsAtlas
do
	local module = ReplicatedStorage:FindFirstChild("IconsAtlas")
	if module and module:IsA("ModuleScript") then
		local ok, result = pcall(require, module)
		if ok and type(result) == "table" then IconsAtlas = result end
	end
end

-- Атлас загружать размером 1024×512. При получении нового ID замените строку ниже.
local FESTIVE_ATLAS = "rbxassetid://131591123553065"
-- Исходные координаты записаны для изображения 2048×1024; масштабируем вдвое.
local FESTIVE_RECTS = {
	pine = {8, 8, 1008, 504}, avatar = {1024, 8, 512, 512}, corner = {1544, 8, 320, 320},
	coins = {8, 544, 192, 192}, crystal = {208, 544, 192, 192}, rebirth = {408, 544, 192, 192},
	map = {608, 544, 192, 192}, box = {808, 544, 192, 192}, tag = {1008, 544, 192, 192},
	glow = {1224, 544, 256, 256},
}
local function festiveArt(parent, key, size, position, zIndex)
	local rect = FESTIVE_RECTS[key]
	local img = Instance.new("ImageLabel")
	img.Name = "ProfileFestive_" .. key
	img.Size, img.Position = size, position
	img.BackgroundTransparency = 1
	img.BorderSizePixel = 0
	img.Image = FESTIVE_ATLAS
	img.ImageRectOffset = Vector2.new(rect[1] / 2, rect[2] / 2)
	img.ImageRectSize = Vector2.new(rect[3] / 2, rect[4] / 2)
	img.ScaleType = Enum.ScaleType.Fit
	img.Active = false
	img.ZIndex = zIndex or 2
	img.Parent = parent
	return img
end
local function panelGradient(parent, top, bottom, rotation)
	local gradient = Instance.new("UIGradient")
	gradient.Color = ColorSequence.new(top, bottom)
	gradient.Rotation = rotation or 90
	gradient.Parent = parent
	return gradient
end

local COLORS = {
	bg = Color3.fromRGB(7, 19, 28), panel = Color3.fromRGB(10, 29, 36), panel2 = Color3.fromRGB(12, 29, 39),
	text = Color3.fromRGB(248, 244, 230), muted = Color3.fromRGB(172, 182, 181), gold = Color3.fromRGB(240, 193, 99),
	blue = Color3.fromRGB(83, 157, 255), green = Color3.fromRGB(83, 224, 155), purple = Color3.fromRGB(177, 112, 255),
}
local RARITY = {
	["Ширпотреб"] = Color3.fromRGB(95, 145, 255),
	["Засекреченное"] = Color3.fromRGB(205, 91, 245),
	["Тайное"] = Color3.fromRGB(255, 91, 105),
	["Редкий предмет"] = Color3.fromRGB(255, 210, 75),
	["Ультра-редкий"] = Color3.fromRGB(255, 94, 247),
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
local overlay = Instance.new("Frame") overlay.Name = "Overlay" overlay.Size = UDim2.fromScale(1,1) overlay.BackgroundColor3 = Color3.new(0,0,0) overlay.BackgroundTransparency = 1 overlay.Visible = false overlay.Parent = gui -- [NO-DIM] затемнение за профилем убрано; закрытие кликом мимо сохранено
local panel = Instance.new("Frame") panel.Name = "ProfilePanel" panel:SetAttribute("UIThemeStyled", true) panel.AnchorPoint = Vector2.new(.5,.5) panel.Position = UDim2.fromScale(.5,.52) panel.Size = UDim2.fromScale(.78,.76) panel.BackgroundColor3 = Color3.new(1,1,1) panel.BackgroundTransparency = 0 panel.BorderSizePixel = 0 panel.Parent = overlay corner(panel,20)
local profileEdge = stroke(panel, Color3.fromRGB(255,255,255), 2, .08)
local edgeGradient = Instance.new("UIGradient")
edgeGradient.Color = ColorSequence.new({ColorSequenceKeypoint.new(0,Color3.fromRGB(248,220,156)),ColorSequenceKeypoint.new(.48,Color3.fromRGB(160,119,53)),ColorSequenceKeypoint.new(1,Color3.fromRGB(231,197,117))})
edgeGradient.Rotation = 90 edgeGradient.Parent = profileEdge
panelGradient(panel, Color3.fromRGB(11, 36, 34), Color3.fromRGB(3, 12, 24))
local sizeLimit = Instance.new("UISizeConstraint") sizeLimit.MinSize = Vector2.new(320,390) sizeLimit.MaxSize = Vector2.new(1050,720) sizeLimit.Parent = panel
local header = Instance.new("Frame") header.Size = UDim2.new(1,0,0,76) header.BackgroundColor3 = Color3.new(1,1,1) header.BorderSizePixel=0 header.Parent=panel corner(header,18)
panelGradient(header, Color3.fromRGB(8, 31, 30), Color3.fromRGB(93, 65, 27), 0)
-- Тихие тёплые огоньки вдоль верхней кромки, без веток и без анимации поверх текста.
local lightLine = Instance.new("Frame")
lightLine.Name = "FestiveLightLine" lightLine.Size = UDim2.new(1,-40,0,1) lightLine.Position = UDim2.fromOffset(20,5)
lightLine.BackgroundTransparency = 1 lightLine.BorderSizePixel = 0 lightLine.ZIndex = 2 lightLine.Parent = header
for i=0,16 do
	local halo = festiveArt(lightLine, "glow", UDim2.fromOffset(28,28), UDim2.new(i/16,0,0,0), 2)
	halo.Name = "WarmLightHalo" halo.AnchorPoint = Vector2.new(.5,.5) halo.ImageTransparency = .28
	local light = Instance.new("Frame")
	light.Name = "WarmLight" light.AnchorPoint=Vector2.new(.5,.5) light.Position=UDim2.new(i/16,0,0,0)
	light.Size=UDim2.fromOffset(i%4==0 and 4 or 3,i%4==0 and 4 or 3) light.BackgroundColor3=Color3.fromRGB(255,218,140)
	light.BackgroundTransparency=i%3==0 and .15 or .35 light.BorderSizePixel=0 light.ZIndex=3 light.Parent=lightLine corner(light,4)
end
local title = label(header,"ПРОФИЛЬ ИГРОКА",UDim2.new(1,-90,0,30),UDim2.new(0,24,0,10),21,COLORS.gold,true)
local subtitle = label(header,"СТАТИСТИКА  •  КОЛЛЕКЦИЯ  •  ДОСТИЖЕНИЯ",UDim2.new(1,-90,0,20),UDim2.new(0,24,0,43),10,COLORS.text,true)
subtitle.TextTruncate = Enum.TextTruncate.AtEnd subtitle.ZIndex = 4
local close = Instance.new("TextButton") close.Size=UDim2.fromOffset(42,42) close.Position=UDim2.new(1,-58,0,16) close.BackgroundColor3=Color3.fromRGB(137,48,40) close.Text="X" close.TextSize=28 close.Font=Enum.Font.GothamBold close.TextColor3=COLORS.text close.AutoButtonColor=true close.ZIndex=5 close.Parent=header corner(close,12) stroke(close,COLORS.gold,1,.2)
title.ZIndex = 4

-- Отдельное окно подробной информации о выбранном скине
local detailLayer = Instance.new("Frame")
detailLayer.Name = "SkinDetailLayer"
detailLayer.Size = UDim2.fromScale(1, 1)
detailLayer.BackgroundColor3 = Color3.new(0, 0, 0)
detailLayer.BackgroundTransparency = 1 -- [NO-DIM] затемнение за окном скина убрано; закрытие кликом мимо сохранено
detailLayer.Visible = false
detailLayer.Active = true
detailLayer.ZIndex = 30
detailLayer.Parent = gui
local detailPanel = Instance.new("Frame")
detailPanel.Name = "SkinDetailPanel"
detailPanel:SetAttribute("UIThemeStyled", true)
detailPanel.AnchorPoint = Vector2.new(0.5, 0.5)
detailPanel.Position = UDim2.fromScale(0.5, 0.5)
detailPanel.Size = UDim2.fromOffset(610, 410)
detailPanel.BackgroundColor3 = Color3.new(1, 1, 1)
detailPanel.BackgroundTransparency = 0
detailPanel.BorderSizePixel = 0
detailPanel.ZIndex = 31
detailPanel.Parent = detailLayer
corner(detailPanel, 18)
stroke(detailPanel, Color3.fromRGB(210, 168, 86), 2, 0.12)
panelGradient(detailPanel, Color3.fromRGB(13, 38, 37), Color3.fromRGB(5, 16, 29))
local detailScale = Instance.new("UIScale")
detailScale.Parent = detailPanel
local function fitSkinDetail()
	local camera = workspace.CurrentCamera
	local view = camera and camera.ViewportSize or Vector2.new(1200, 800)
	if view.X <= 0 or view.Y <= 0 then return end
	-- Масштабируем весь макет, чтобы строки и кнопка не вылезали на телефоне.
	detailScale.Scale = math.min(1, (view.X * 0.94) / 610, (view.Y * 0.92) / 410)
end
fitSkinDetail()
local detailHeader = Instance.new("Frame")
detailHeader.Name = "DetailHeader"
detailHeader.Size = UDim2.new(1, 0, 0, 52)
detailHeader.BackgroundColor3 = Color3.new(1, 1, 1)
detailHeader.BorderSizePixel = 0
detailHeader.ZIndex = 32
detailHeader.Parent = detailPanel
corner(detailHeader, 18)
panelGradient(detailHeader, Color3.fromRGB(10, 37, 34), Color3.fromRGB(91, 65, 29), 0)
local detailDivider = Instance.new("Frame")
detailDivider.Size = UDim2.new(1, -24, 0, 1)
detailDivider.Position = UDim2.new(0, 12, 1, -1)
detailDivider.BackgroundColor3 = COLORS.gold
detailDivider.BackgroundTransparency = .45
detailDivider.BorderSizePixel = 0
detailDivider.ZIndex = 33
detailDivider.Parent = detailHeader
local detailHeading = label(detailHeader, "ХАРАКТЕРИСТИКИ ПРЕДМЕТА", UDim2.new(1, -78, 1, 0), UDim2.fromOffset(18, 0), 15, COLORS.text, true)
detailHeading.TextTruncate = Enum.TextTruncate.AtEnd
detailHeading.ZIndex = 33
local detailClose = Instance.new("TextButton")
detailClose.Size = UDim2.fromOffset(34, 34)
detailClose.Position = UDim2.new(1, -46, 0, 9)
detailClose.BackgroundColor3 = Color3.fromRGB(137, 48, 40)
detailClose.BorderSizePixel = 0
detailClose.Text = "X"
detailClose.TextSize = 20
detailClose.Font = Enum.Font.GothamBold
detailClose.TextColor3 = COLORS.text
detailClose.ZIndex = 34
detailClose.Parent = detailHeader
corner(detailClose, 9)
stroke(detailClose, COLORS.gold, 1, .25)

local detailGlow = festiveArt(detailPanel, "glow", UDim2.fromOffset(174, 142), UDim2.fromOffset(16, 57), 32)
detailGlow.ImageTransparency = .13
local detailImage = Instance.new("ImageLabel")
detailImage.Name = "SkinImage"
detailImage.Size = UDim2.fromOffset(160, 140)
detailImage.Position = UDim2.fromOffset(22, 60)
detailImage.BackgroundTransparency = 1
detailImage.BorderSizePixel = 0
detailImage.Image = ""
detailImage.ScaleType = Enum.ScaleType.Fit
detailImage.ZIndex = 33
detailImage.Parent = detailPanel
local detailName = label(detailPanel, "Название предмета", UDim2.new(1, -210, 0, 45), UDim2.fromOffset(195, 78), 20, COLORS.text, true)
detailName.TextWrapped = true
detailName.TextTruncate = Enum.TextTruncate.AtEnd
detailName.ZIndex = 33
local detailRarityBadge = Instance.new("Frame")
detailRarityBadge.Size = UDim2.new(1, -220, 0, 28)
detailRarityBadge.Position = UDim2.fromOffset(195, 130)
detailRarityBadge.BackgroundColor3 = Color3.fromRGB(22, 45, 53)
detailRarityBadge.BorderSizePixel = 0
detailRarityBadge.ZIndex = 32
detailRarityBadge.Parent = detailPanel
corner(detailRarityBadge, 7)
stroke(detailRarityBadge, Color3.fromRGB(128, 157, 176), 1, .45)
local detailRarity = label(detailRarityBadge, "Редкость", UDim2.new(1, -16, 1, 0), UDim2.fromOffset(8, 0), 13, COLORS.blue, true)
detailRarity.TextTruncate = Enum.TextTruncate.AtEnd
detailRarity.ZIndex = 33
local detailStats = {}
local detailStatDefs = {
	{"БАЗОВАЯ СТОИМОСТЬ", "BasePrice", COLORS.text},
	{"МУТАЦИЯ", "Mutation", COLORS.purple},
	{"МНОЖИТЕЛЬ", "Multiplier", COLORS.green},
	{"ИТОГОВАЯ СТОИМОСТЬ", "Price", COLORS.gold},
	{"КЕЙС", "CaseName", COLORS.text},
}
for i, def in ipairs(detailStatDefs) do
	local y = 207 + (i - 1) * 36
	local row = Instance.new("Frame")
	row.Name = "DetailStat_" .. def[2]
	row.Size = UDim2.new(1, -36, 0, 30)
	row.Position = UDim2.new(0, 18, 0, y)
	row.BackgroundColor3 = Color3.fromRGB(12, 31, 37)
	row.BorderSizePixel = 0
	row.ZIndex = 32
	row.Parent = detailPanel
	corner(row, 7)
	stroke(row, Color3.fromRGB(143, 119, 68), 1, .58)
	local leftText = label(row, def[1], UDim2.new(.52, -14, 1, 0), UDim2.fromOffset(12, 0), 11, COLORS.muted, true)
	leftText.TextTruncate = Enum.TextTruncate.AtEnd
	leftText.ZIndex = 33
	local value = label(row, "—", UDim2.new(.48, -16, 1, 0), UDim2.new(.52, 0, 0, 0), 12, def[3], true)
	value.TextXAlignment = Enum.TextXAlignment.Right
	value.TextTruncate = Enum.TextTruncate.AtEnd
	value.ZIndex = 33
	detailStats[def[2]] = value
end
local function showSkinDetails(item)
	local rarityColor = RARITY[item.Rarity] or COLORS.muted
	detailPanel:SetAttribute("ItemName", tostring(item.Name or ""))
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
	if IconsAtlas and item.Name then pcall(IconsAtlas.ApplySkin, detailImage, item.Name, item.CaseId) end
	detailStats.BasePrice.Text = fmt(item.BasePrice) .. " $"
	detailStats.Mutation.Text = (item.MutationName and item.MutationName ~= "" and item.MutationName) or "Отсутствует"
	detailStats.Multiplier.Text = "×" .. tostring(item.MutationMultiplier or 1)
	detailStats.Price.Text = fmt(item.Price) .. " $"
	detailStats.CaseName.Text = (item.CaseName and item.CaseName ~= "" and item.CaseName) or item.CaseId or "Неизвестен"
	detailLayer.Visible = true
	fitSkinDetail()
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
local left = Instance.new("Frame") left.BackgroundColor3=Color3.new(1,1,1) left.BorderSizePixel=0 left.Position=UDim2.new(0,0,0,0) left.Size=UDim2.new(.34,-8,1,0) left.Parent=body corner(left,15) stroke(left,Color3.fromRGB(174,136,70),1,.3)
panelGradient(left, Color3.fromRGB(12, 38, 36), Color3.fromRGB(7, 22, 30))
local right = Instance.new("Frame") right.BackgroundColor3=COLORS.panel right.BorderSizePixel=0 right.Position=UDim2.new(.34,8,0,0) right.Size=UDim2.new(.66,-8,1,0) right.Parent=body corner(right,15) stroke(right,Color3.fromRGB(174,136,70),1,.3)
local function addGoldCorners(parent, size, zIndex)
	local top = festiveArt(parent,"corner",UDim2.fromOffset(size,size),UDim2.fromOffset(3,3),zIndex)
	top.Name="GoldCornerTopLeft" top.ImageTransparency=.3
	local bottom = festiveArt(parent,"corner",UDim2.fromOffset(size,size),UDim2.new(1,-3,1,-3),zIndex)
	bottom.Name="GoldCornerBottomRight" bottom.AnchorPoint=Vector2.new(1,1) bottom.Rotation=180 bottom.ImageTransparency=.3
end
addGoldCorners(left, 28, 2)
left.ClipsDescendants = false
right.ClipsDescendants = false
local avatarGlow = festiveArt(left,"glow",UDim2.fromOffset(150,150),UDim2.new(.5,-75,0,-9),1)
avatarGlow.Name="AvatarWarmGlow" avatarGlow.ImageTransparency=.42
local avatar = Instance.new("ImageLabel") avatar.Name="ProfileAvatar" avatar.Size=UDim2.fromOffset(92,92) avatar.Position=UDim2.new(.5,-46,0,18) avatar.BackgroundColor3=COLORS.panel2 avatar.BorderSizePixel=0 avatar.Image="" avatar.ImageTransparency=0 avatar.Visible=true avatar.ZIndex=2 avatar.Parent=left corner(avatar,46) stroke(avatar,COLORS.gold,2,.1)
-- Если портрет Roblox пока недоступен, показываем самого персонажа через ViewportFrame.
avatar.ClipsDescendants = true
local avatarViewport = Instance.new("ViewportFrame")
avatarViewport.Name = "CharacterPortrait"
avatarViewport.Size = UDim2.fromScale(1,1)
avatarViewport.BackgroundTransparency = 1
avatarViewport.BorderSizePixel = 0
avatarViewport.Ambient = Color3.fromRGB(190,190,190)
avatarViewport.LightColor = Color3.fromRGB(255,240,214)
avatarViewport.LightDirection = Vector3.new(-1,-1,-1)
avatarViewport.ZIndex = 3
avatarViewport.Visible = false
avatarViewport.Parent = avatar
local function showCharacterPortrait(target)
	local character = target and target.Character
	if not character then return false end
	local previousArchivable = character.Archivable
	local ok, clone = pcall(function()
		character.Archivable = true
		return character:Clone()
	end)
	pcall(function() character.Archivable = previousArchivable end)
	if not ok or not clone then return false end
	local head = clone:FindFirstChild("Head", true)
	if not head or not head:IsA("BasePart") then clone:Destroy() return false end
	for _, obj in ipairs(clone:GetDescendants()) do
		if obj:IsA("LuaSourceContainer") then
			obj:Destroy()
		elseif obj:IsA("BasePart") then
			obj.Anchored = true
			obj.LocalTransparencyModifier = 0
		end
	end
	avatarViewport:ClearAllChildren()
	local world = Instance.new("WorldModel") world.Parent = avatarViewport
	clone.Parent = world
	local previewCamera = Instance.new("Camera")
	previewCamera.FieldOfView = 32
	local lookAt = head.Position + Vector3.new(0, .12, 0)
	previewCamera.CFrame = CFrame.lookAt(lookAt + head.CFrame.LookVector * 5, lookAt)
	previewCamera.Parent = avatarViewport
	avatarViewport.CurrentCamera = previewCamera
	avatarViewport.Visible = true
	return true
end
-- Рисуем встроенную заглушку, если ни портрет, ни персонаж пока не доступны.
local avatarFallback = Instance.new("Frame")
avatarFallback.Name="AvatarFallback" avatarFallback.Size=UDim2.fromScale(1,1) avatarFallback.BackgroundTransparency=1 avatarFallback.ZIndex=3 avatarFallback.Visible=true avatarFallback.Parent=avatar
local fallbackHead=Instance.new("Frame") fallbackHead.Size=UDim2.fromOffset(28,28) fallbackHead.AnchorPoint=Vector2.new(.5,0) fallbackHead.Position=UDim2.new(.5,0,0,18) fallbackHead.BackgroundColor3=Color3.fromRGB(175,190,188) fallbackHead.BorderSizePixel=0 fallbackHead.ZIndex=3 fallbackHead.Parent=avatarFallback corner(fallbackHead,14)
local fallbackBody=Instance.new("Frame") fallbackBody.Size=UDim2.fromOffset(50,23) fallbackBody.AnchorPoint=Vector2.new(.5,0) fallbackBody.Position=UDim2.new(.5,0,0,49) fallbackBody.BackgroundColor3=Color3.fromRGB(175,190,188) fallbackBody.BorderSizePixel=0 fallbackBody.ZIndex=3 fallbackBody.Parent=avatarFallback corner(fallbackBody,12)
local avatarFrame=festiveArt(left,"avatar",UDim2.fromOffset(120,120),UDim2.new(.5,-60,0,4),4)
local playerName = label(left,"Игрок",UDim2.new(1,-20,0,27),UDim2.new(0,10,0,117),17,COLORS.text,true) playerName.TextXAlignment=Enum.TextXAlignment.Center
local userName = label(left,"@username",UDim2.new(1,-20,0,18),UDim2.new(0,10,0,144),11,COLORS.muted,false) userName.TextXAlignment=Enum.TextXAlignment.Center
local statsTitle = label(left,"ХАРАКТЕРИСТИКИ",UDim2.new(1,-28,0,22),UDim2.new(0,14,0,177),11,COLORS.muted,true)
local statRows = {}
local statDefs = {{"ДЕНЬГИ","Money","$",COLORS.gold},{"КРИСТАЛЛЫ","Crystals","◆",COLORS.blue},{"ПЕРЕРОЖДЕНИЯ","Rebirths","↻",COLORS.purple},{"ОТКРЫТО ЗОН","Zones","/7",COLORS.green},{"ПРЕДМЕТОВ","Items","шт.",COLORS.text},{"ЦЕНА КОЛЛЕКЦИИ","Collection","$",COLORS.gold}}
for i,def in ipairs(statDefs) do
	local y=205+(i-1)*48
	local row=Instance.new("Frame") row.Size=UDim2.new(1,-24,0,41) row.Position=UDim2.new(0,12,0,y) row.BackgroundColor3=Color3.new(1,1,1) row.BorderSizePixel=0 row.Parent=left corner(row,9) stroke(row,Color3.fromRGB(178,143,76),1,.48)
	panelGradient(row,Color3.fromRGB(22,45,43),Color3.fromRGB(8,21,29))
	local statIcons = {"coins", "crystal", "rebirth", "map", "box", "tag"}
	festiveArt(row,statIcons[i],UDim2.fromOffset(22,22),UDim2.new(0,7,.5,-11),2)
	local caption=label(row,def[1],UDim2.new(.57,-32,1,0),UDim2.new(0,33,0,0),9,COLORS.text,true) caption.TextTruncate=Enum.TextTruncate.AtEnd
	local val=label(row,"—",UDim2.new(.43,-8,1,0),UDim2.new(.57,0,0,0),13,def[4],true) val.TextXAlignment=Enum.TextXAlignment.Right
	statRows[def[2]]={label=val,suffix=def[3]}
end
-- Ненавязчивый снежный узор заполняет пустое место, когда предметов меньше четырёх.
-- Не создаём фиктивные предметы: при двух рядах узор скрывается.
local winterBackdrop = Instance.new("Frame")
winterBackdrop.Name = "QuietWinterBackdrop" winterBackdrop.Size = UDim2.new(1,-36,0,125)
winterBackdrop.Position = UDim2.new(0,18,1,-135) winterBackdrop.BackgroundTransparency = 1
winterBackdrop.BorderSizePixel = 0 winterBackdrop.Active = false winterBackdrop.ZIndex = 1 winterBackdrop.Parent = right
local snowPlaces = {{.04,.12,34},{.16,.63,23},{.29,.27,28},{.42,.65,18},{.55,.12,33},{.68,.64,25},{.81,.21,21},{.92,.62,32}}
for _, flake in ipairs(snowPlaces) do
	local mark = label(winterBackdrop,"❄",UDim2.fromOffset(flake[3],flake[3]),UDim2.new(flake[1],0,flake[2],0),flake[3],Color3.fromRGB(200,219,221),false)
	mark.TextTransparency=.74 mark.TextXAlignment=Enum.TextXAlignment.Center mark.ZIndex=1
end
local bestTitle=label(right,"ЛУЧШИЕ ПРЕДМЕТЫ",UDim2.new(1,-30,0,28),UDim2.new(0,16,0,10),15,COLORS.text,true)
local bestSubtitle=label(right,"Топ-6 по стоимости с учётом мутаций",UDim2.new(1,-30,0,18),UDim2.new(0,16,0,36),10,COLORS.muted,false)
local viewTabs=Instance.new("Frame") viewTabs.BackgroundTransparency=1 viewTabs.Position=UDim2.new(0,14,0,59) viewTabs.Size=UDim2.new(1,-28,0,32) viewTabs.Parent=right
local function profileTab(textValue,x,width)
	local b=Instance.new("TextButton") b.Size=UDim2.new(0,width,1,0) b.Position=UDim2.new(0,x,0,0) b.BackgroundColor3=COLORS.blue b.BorderSizePixel=0 b.Font=Enum.Font.GothamBold b.TextSize=10 b.TextColor3=COLORS.text b.Text=textValue b.AutoButtonColor=true b.Parent=viewTabs corner(b,8) stroke(b,Color3.fromRGB(195,153,75),1,.35) return b
end
local itemsTab=profileTab("ПРЕДМЕТЫ",0,112)
local auctionHistoryTab=profileTab("ИСТОРИЯ АУКЦИОНОВ",120,164) auctionHistoryTab.BackgroundColor3=COLORS.panel2
local itemGrid=Instance.new("ScrollingFrame") itemGrid.BackgroundTransparency=1 itemGrid.BorderSizePixel=0 itemGrid.ScrollBarThickness=4 itemGrid.ScrollBarImageColor3=COLORS.gold itemGrid.CanvasSize=UDim2.new() itemGrid.Position=UDim2.new(0,14,0,99) itemGrid.Size=UDim2.new(1,-28,1,-111) itemGrid.Parent=right
local gridPadding = Instance.new("UIPadding")
gridPadding.PaddingTop = UDim.new(0, 6)
gridPadding.PaddingBottom = UDim.new(0, 6)
gridPadding.PaddingLeft = UDim.new(0, 6)
gridPadding.PaddingRight = UDim.new(0, 6)
gridPadding.Parent = itemGrid
local grid=Instance.new("UIGridLayout") grid.CellPadding=UDim2.fromOffset(8,8) grid.CellSize=UDim2.new(.333,-8,0,166) grid.SortOrder=Enum.SortOrder.LayoutOrder grid.Parent=itemGrid
grid:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(function() itemGrid.CanvasSize=UDim2.new(0,0,0,grid.AbsoluteContentSize.Y+12) end)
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
local function applyProfileSkin(image, item)
	if IconsAtlas and item.Name then
		local ok, applied = pcall(IconsAtlas.ApplySkin, image, item.Name, item.CaseId)
		if ok and applied then return end
	end
	local r,c=getSkinCell(item)
	if r and c then
		image.Image = SHEET
		image.ImageRectOffset = Vector2.new((c-1)*CELL,(r-1)*CELL)
		image.ImageRectSize = Vector2.new(CELL,CELL)
	else
		image.Image = ""
	end
end

local function addHistoryRows(entries,kind)
	for _,entry in ipairs(entries or {}) do
		local item=entry.Item or {}
		local row=Instance.new("Frame") row.Name="ProfileHistoryRow" row:SetAttribute("ItemName",tostring(item.Name or "")) row.Size=UDim2.new(1,-8,0,60) row.BackgroundColor3=COLORS.panel2 row.BorderSizePixel=0 row.Parent=historyScroll corner(row,9)
		stroke(row,Color3.fromRGB(155,123,64),1,.65)
		profileHistoryOrder+=1
		row.LayoutOrder=profileHistoryOrder
		local icon=Instance.new("ImageLabel") icon.Name="SkinImage" icon.Size=UDim2.fromOffset(54,50) icon.Position=UDim2.fromOffset(6,5) icon.BackgroundTransparency=1 icon.BorderSizePixel=0 icon.Visible=true icon.ImageTransparency=0 icon.ScaleType=Enum.ScaleType.Fit icon.ZIndex=2 icon.Parent=row
		applyProfileSkin(icon,item)
		local itemName=label(row,tostring(item.Name or "Предмет"),UDim2.new(.62,-68,0,23),UDim2.fromOffset(65,5),11,COLORS.text,true) itemName.TextTruncate=Enum.TextTruncate.AtEnd itemName.ZIndex=2
		local amount=tonumber(entry.FinalPrice) or 0
		local currencyIcon=entry.Currency=="Crystals" and "crystal" or "coins"
		festiveArt(row,currencyIcon,UDim2.fromOffset(29,29),UDim2.new(1,-36,0,4),2)
		local amountLabel=label(row,(kind=="Buy" and "КУПЛЕНО ЗА " or "ПРОДАНО ЗА ")..fmt(amount),UDim2.new(.38,-45,0,23),UDim2.new(.62,0,0,5),10,kind=="Buy" and COLORS.blue or COLORS.gold,true)
		amountLabel.TextXAlignment=Enum.TextXAlignment.Right amountLabel.TextTruncate=Enum.TextTruncate.AtEnd amountLabel.ZIndex=2
		local other=kind=="Buy" and ("Продавец: "..tostring(entry.SellerName or "—")) or ("Покупатель: "..tostring(entry.WinnerName or "—"))
		local otherLabel=label(row,other,UDim2.new(1,-75,0,19),UDim2.fromOffset(65,32),10,COLORS.muted,false) otherLabel.TextTruncate=Enum.TextTruncate.AtEnd otherLabel.ZIndex=2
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
	itemsTab.BackgroundColor3=showHistory and COLORS.panel2 or COLORS.gold
	itemsTab.TextColor3=showHistory and COLORS.text or Color3.fromRGB(25,25,18)
	auctionHistoryTab.BackgroundColor3=showHistory and COLORS.gold or COLORS.panel2
	auctionHistoryTab.TextColor3=showHistory and Color3.fromRGB(25,25,18) or COLORS.text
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
		grid.CellSize = UDim2.new(.5, -5, 0, 170)
		grid.CellPadding = UDim2.fromOffset(6, 6)

	elseif w < 1100 then
		-- планшет / маленькое окно студии
		panel.Size = UDim2.fromScale(.92, .88)
		panel.Position = UDim2.fromScale(0.5, 0.52)
		grid.CellSize = UDim2.new(.5, -6, 0, 190)
		grid.CellPadding = UDim2.fromOffset(7, 7)

	else
		-- десктоп
		panel.Size = UDim2.fromScale(.78, .76)
		panel.Position = UDim2.fromScale(0.5, 0.52)
		grid.CellSize = UDim2.new(.333, -8, 0, 205)
		grid.CellPadding = UDim2.fromOffset(8, 8)

	end
	fitSkinDetail()
end
adaptLayout()

-- Высота двух рядов зависит от свободного места; узкие экраны прокручиваются.
local function updateProfileGridHeight()
	local view = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(1200, 800)
	local height = math.clamp(math.floor((itemGrid.AbsoluteSize.Y - 20) / 2), 170, 270)
	local columns = view.X < 1100 and 2 or 3
	local scale = columns == 2 and .5 or 1/3
	grid.CellSize = UDim2.new(scale, columns == 2 and -4 or -6, 0, height)
end
itemGrid:GetPropertyChangedSignal("AbsoluteSize"):Connect(updateProfileGridHeight)
updateProfileGridHeight()

-- пересчитываем при повороте телефона / ресайзе окна студии
if workspace.CurrentCamera then
	workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(adaptLayout)
end
local function clearItems() for _,c in ipairs(itemGrid:GetChildren()) do if c:IsA("Frame") or c.Name == "EmptyMessage" then c:Destroy() end end end
local function makeItemCard(item,index)
	local rarityColor=RARITY[item.Rarity] or Color3.fromRGB(145,157,180)
	local card=Instance.new("Frame") card.Name="ProfileItemCard" card:SetAttribute("ItemName",tostring(item.Name or "")) card.LayoutOrder=index card.BackgroundColor3=Color3.new(1,1,1) card.BorderSizePixel=0 card.Parent=itemGrid corner(card,11) stroke(card,Color3.fromRGB(189,151,74),1.2,.25)
	card.ClipsDescendants = false
	panelGradient(card,Color3.fromRGB(17,39,39),Color3.fromRGB(5,16,29))
	local sheen = Instance.new("Frame")
	sheen.Name = "FestiveCardSheen" sheen.Size = UDim2.fromScale(1,1) sheen.BackgroundColor3 = Color3.fromRGB(255,226,164) sheen.BackgroundTransparency = .9 sheen.BorderSizePixel = 0 sheen.Active = false sheen.ZIndex = 2 sheen.Parent = card
	corner(sheen,11)
	local sheenGradient = Instance.new("UIGradient") sheenGradient.Rotation = 28
	sheenGradient.Transparency = NumberSequence.new({NumberSequenceKeypoint.new(0,1),NumberSequenceKeypoint.new(.42,1),NumberSequenceKeypoint.new(.55,.4),NumberSequenceKeypoint.new(.65,1),NumberSequenceKeypoint.new(1,1)}) sheenGradient.Parent = sheen
	addGoldCorners(card, 22, 3)
	local glow=festiveArt(card,"glow",UDim2.new(.84,0,.62,0),UDim2.new(.08,0,0,0),2)
	glow.ImageTransparency=0
	local img=Instance.new("ImageLabel") img.Name="SkinImage" img.Size=UDim2.new(1,-12,.54,0) img.Position=UDim2.new(0,6,0,4) img.BackgroundTransparency=1 img.BorderSizePixel=0 img.ScaleType=Enum.ScaleType.Fit img.ZIndex=3 img.Parent=card
	applyProfileSkin(img,item)
	local name=label(card,item.Name or "Предмет",UDim2.new(1,-14,.15,0),UDim2.new(0,7,.54,0),12,COLORS.text,true) name.TextTruncate=Enum.TextTruncate.AtEnd name.ZIndex=3
	local badge=Instance.new("Frame") badge.Name="RarityBadge" badge.Size=UDim2.new(1,-14,.1,0) badge.Position=UDim2.new(0,7,.69,0) badge.BackgroundColor3=Color3.fromRGB(22,51,62) badge.BackgroundTransparency=.12 badge.BorderSizePixel=0 badge.ZIndex=3 badge.Parent=card corner(badge,5) stroke(badge,rarityColor,1,.5)
	local rarity=label(badge,item.Rarity or "Без редкости",UDim2.new(1,-10,1,0),UDim2.fromOffset(5,0),10,rarityColor,true) rarity.TextTruncate=Enum.TextTruncate.AtEnd rarity.ZIndex=4
	local mut=""
	if (tonumber(item.MutationMultiplier) or 1)>1 then mut=" ×"..tostring(item.MutationMultiplier) end
	local mutationName=tostring(item.MutationName or "")
	local mutation=label(card,mutationName~="" and mutationName..mut or "Без мутации",UDim2.new(1,-14,.1,0),UDim2.new(0,7,.79,0),9,mutationName~="" and (item.MutationColor or COLORS.purple) or COLORS.muted,false) mutation.TextTruncate=Enum.TextTruncate.AtEnd mutation.ZIndex=3
	local price=label(card,fmt(item.Price).."$",UDim2.new(1,-14,.11,0),UDim2.new(0,7,.89,0),13,Color3.fromRGB(255,219,123),true) price.ZIndex=3
	local clickArea=Instance.new("TextButton") clickArea.Name="ClickForDetails" clickArea.Size=UDim2.fromScale(1,1) clickArea.BackgroundTransparency=1 clickArea.Text="" clickArea.AutoButtonColor=false clickArea.ZIndex=10 clickArea.Parent=card
	clickArea.Activated:Connect(function() showSkinDetails(item) end)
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
local avatarRequestVersion = 0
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
	-- Загружаем портрет именно выбранного игрока. В Studio тестовые UserId
	-- могут быть отрицательными, а Roblox иногда сообщает, что портрет ещё готовится.
	avatarRequestVersion += 1
	local thisRequest = avatarRequestVersion
	local targetId = tonumber(target.UserId) or 0
	avatar.Visible = true
	avatar.ImageTransparency = 0
	avatar.Image = ""
	avatarViewport.Visible = false
	avatarViewport:ClearAllChildren()
	avatarFallback.Visible = true
	local thumbnailApplied = false
	-- Персонаж доступен и у тестовых Player1 / Player2 с отрицательным UserId.
	task.spawn(function()
		for attempt = 1, 5 do
			if avatarRequestVersion ~= thisRequest or thumbnailApplied then return end
			if showCharacterPortrait(target) then
				if avatarRequestVersion ~= thisRequest or thumbnailApplied then
					avatarViewport.Visible = false
					return
				end
				avatarFallback.Visible = false
				return
			end
			if attempt < 5 then task.wait(1) end
		end
	end)
	if targetId > 0 then
		task.spawn(function()
			for attempt = 1, 8 do
				local ok, image, ready = pcall(function()
					return Players:GetUserThumbnailAsync(targetId, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size150x150)
				end)
				if avatarRequestVersion ~= thisRequest then return end
				if ok and ready and type(image) == "string" and image ~= "" then
					thumbnailApplied = true
					avatar.Image = image
					avatarViewport.Visible = false
					avatarViewport:ClearAllChildren()
					avatarFallback.Visible = false
					return
				end
				if attempt < 8 then task.wait(1) end
			end
		end)
	end
	currentProfileData=data
	clearItems()
	local best=data.BestItems or {}
	local viewWidth = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize.X or 1200
	winterBackdrop.Visible = #best > 0 and #best <= (viewWidth < 1100 and 2 or 3)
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
	avatarRequestVersion += 1
	avatarViewport.Visible = false
	avatarViewport:ClearAllChildren()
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
	hoverFrame = hoverFrame + 1
	if hoverFrame % 3 ~= 0 then return end   -- ~20 проверок в секунду (гейт ДО поиска окон: не дёргаем FindFirstChild каждый кадр)
	-- наведение нужно только когда не открыто ни одно окно
	if anyWindowOpen() then
		if hoveredPlayer then clearHighlight() end
		return
	end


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