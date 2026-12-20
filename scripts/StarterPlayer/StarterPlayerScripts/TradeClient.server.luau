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
screenGui.DisplayOrder = 130 -- приглашение видно поверх профиля (DisplayOrder 120)
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.Parent = playerGui

local remote = ReplicatedStorage:WaitForChild("TradeRemote")
local IconsAtlas
do
	local mod = ReplicatedStorage:FindFirstChild("IconsAtlas")
	if mod and mod:IsA("ModuleScript") then
		local ok, result = pcall(require, mod)
		if ok and type(result) == "table" then IconsAtlas = result end
	end
end
local FESTIVE_ATLAS = "rbxassetid://131591123553065"
local ART = { avatar = {512,4,256,256}, glow = {612,272,128,128}, corner = {772,4,160,160} }
local function art(parent, key, size, pos, z)
	local crop = ART[key]
	local img = Instance.new("ImageLabel")
	img.Name = "TradeDecor_" .. key img.Size = size img.Position = pos img.ZIndex = z
	img.BackgroundTransparency = 1 img.BorderSizePixel = 0 img.Active = false
	img.Image = FESTIVE_ATLAS img.ImageRectOffset = Vector2.new(crop[1], crop[2]) img.ImageRectSize = Vector2.new(crop[3], crop[4])
	img.ScaleType = Enum.ScaleType.Fit img.Parent = parent
	return img
end

local GLASS = 0 -- непрозрачные окна
local THEME = {
	BgDeep = Color3.fromRGB(6, 19, 28),
	Panel = Color3.fromRGB(10, 30, 33),
	Panel2 = Color3.fromRGB(13, 34, 39),
	Panel3 = Color3.fromRGB(22, 47, 50),
	Border = Color3.fromRGB(181, 145, 80),
	BorderSoft = Color3.fromRGB(117, 99, 65),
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
	["Ультра-редкий"] = Color3.fromRGB(255, 94, 247),
}

local currentInventory = {}
local selectedUids = {}
local latestState = nil
local playersList = {}
local activeTrade = false
local countdownToken = 0
local lastOfferClickAt = 0
local lastReadyClickAt = 0
local nextInviteSendAt = 0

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

local function festiveButton(btn)
	btn.BackgroundTransparency = 1
	btn.TextTransparency = 1
	local surface = Instance.new("Frame") surface.Name="ButtonSurface" surface.Size=UDim2.fromScale(1,1) surface.BackgroundColor3=btn.BackgroundColor3 surface.BorderSizePixel=0 surface.ZIndex=btn.ZIndex surface.Parent=btn
	corner(surface,9) stroke(surface, THEME.Gold, 1, .35)
	gradient(surface, Color3.fromRGB(255,255,255), Color3.fromRGB(150,150,150))
	local caption=makeLabel(btn,btn.Text,UDim2.fromScale(1,1),UDim2.fromScale(0,0),btn.TextSize,THEME.Text,true) caption.Name="ButtonCaption" caption.TextXAlignment=Enum.TextXAlignment.Center caption.ZIndex=btn.ZIndex+1
	btn:GetPropertyChangedSignal("Text"):Connect(function() caption.Text=btn.Text end)
	btn:GetPropertyChangedSignal("TextColor3"):Connect(function() caption.TextColor3=btn.TextColor3 end)
	btn:GetPropertyChangedSignal("BackgroundColor3"):Connect(function() surface.BackgroundColor3=btn.BackgroundColor3 end)
end
-- Силуэт показывается, пока Roblox не подготовил фотографию игрока.
local function makePortrait(parent, size, pos, z)
	local portrait=Instance.new("ImageLabel") portrait.Name="TradeAvatar" portrait.Size=UDim2.fromOffset(size,size) portrait.Position=pos portrait.BackgroundColor3=Color3.fromRGB(13,29,37) portrait.BorderSizePixel=0 portrait.Image="" portrait.ZIndex=z portrait.Parent=parent
	corner(portrait, size/2) stroke(portrait,THEME.Gold,1.5,.15) portrait.ClipsDescendants=true
	local preview=Instance.new("ViewportFrame") preview.BackgroundTransparency=1 preview.Size=UDim2.fromScale(1,1) preview.ZIndex=z+1 preview.Visible=false preview.Parent=portrait
	local function showCharacter(id)
		local target=Players:GetPlayerByUserId(id)
		local character=target and target.Character
		if not character then return false end
		local old=character.Archivable
		local ok,model=pcall(function() character.Archivable=true return character:Clone() end)
		pcall(function() character.Archivable=old end)
		if not ok or not model then return false end
		local head=model:FindFirstChild("Head",true)
		if not head or not head:IsA("BasePart") then model:Destroy() return false end
		for _,part in ipairs(model:GetDescendants()) do
			if part:IsA("LuaSourceContainer") then part:Destroy() elseif part:IsA("BasePart") then part.Anchored=true part.LocalTransparencyModifier=0 end
		end
		preview:ClearAllChildren()
		local world=Instance.new("WorldModel") world.Parent=preview model.Parent=world
		local camera=Instance.new("Camera") camera.FieldOfView=32
		local focus=head.Position+Vector3.new(0,.12,0)
		camera.CFrame=CFrame.lookAt(focus+head.CFrame.LookVector*5,focus) camera.Parent=preview preview.CurrentCamera=camera preview.Visible=true
		return true
	end
	local fallback=Instance.new("Frame") fallback.Size=UDim2.fromScale(1,1) fallback.BackgroundTransparency=1 fallback.ZIndex=z+1 fallback.Parent=portrait
	local h=Instance.new("Frame") h.Size=UDim2.fromScale(.28,.28) h.Position=UDim2.fromScale(.36,.20) h.BackgroundColor3=Color3.fromRGB(185,196,185) h.BorderSizePixel=0 h.ZIndex=z+1 h.Parent=fallback corner(h,size)
	local body=Instance.new("Frame") body.Size=UDim2.fromScale(.52,.23) body.Position=UDim2.fromScale(.24,.53) body.BackgroundColor3=Color3.fromRGB(185,196,185) body.BorderSizePixel=0 body.ZIndex=z+1 body.Parent=fallback corner(body,size)
	local version=0
	local function setPlayer(userId)
		version += 1 local request=version
		portrait.Image="" fallback.Visible=true preview.Visible=false preview:ClearAllChildren()
		local id=tonumber(userId) or 0
		if id~=0 then
			local ok, shown=pcall(showCharacter,id)
			if ok and shown then fallback.Visible=false end
		end
		if id<=0 then return end
		task.spawn(function()
			for attempt=1,5 do
				local ok,image,ready=pcall(function() return Players:GetUserThumbnailAsync(id,Enum.ThumbnailType.HeadShot,Enum.ThumbnailSize.Size150x150) end)
				if version~=request then return end
				if ok and ready and type(image)=="string" and image~="" then portrait.Image=image preview.Visible=false preview:ClearAllChildren() fallback.Visible=false return end
				if attempt<5 then task.wait(1) end
			end
		end)
	end
	return portrait,setPlayer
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
backdrop.BackgroundTransparency = 1 -- [NO-DIM] затемнение за окном обмена убрано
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

local PICKER_GLASS = 0.35 -- [GLASS-PICKER] полупрозрачный фон окна «ВЫБЕРИ ИГРОКА»
local picker = Instance.new("Frame")
picker.Name = "TradePlayerPicker"
picker.AnchorPoint = Vector2.new(0.5, 0.5)
picker.Size = UDim2.new(0, 400, 0, 450)
picker.Position = UDim2.new(0.5, 0, 0.5, 0)
picker.BackgroundColor3 = THEME.Panel
picker.BackgroundTransparency = PICKER_GLASS -- [GLASS-PICKER]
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
local playerScroll = makeScroll(picker, UDim2.new(1, -32, 1, -110), UDim2.new(0, 16, 0, 66))
playerScroll.ZIndex = 81
-- Сохраняем шапку и рамку глобальной темы, но задаём светлее сапфировые
-- поверхности. Белая основа не затемняет цвета UIGradient умножением.
playerScroll:SetAttribute("UIThemeListStyled", true)
playerScroll.BackgroundColor3 = Color3.new(1, 1, 1)
gradient(playerScroll, Color3.fromRGB(30, 57, 77), Color3.fromRGB(18, 39, 58))
playerScroll.BackgroundTransparency = 0.45 -- [GLASS-PICKER] область списка тоже полупрозрачная, иначе глухое пятно внутри окна
-- [HEADER-PICKER] Аккуратная шапка окна «ВЫБЕРИ ИГРОКА»: тема добавляет в неё
-- тёплое свечение, диагональные полосы и бегущие лучи — из-за них шапка
-- выглядит грязной (бежевый угол, пестрота). Оставляем чистый сапфировый
-- градиент, мягкую линию снизу вместо золотой и заполняем нижние углы шапки,
-- чтобы она не висела «пилюлей» над телом окна. Остальные окна не трогаем.
local function restylePickerHeader()
	local header = picker:FindFirstChild("UIThemeHeader")
	if not header then return end
	for _, name in ipairs({ "UIThemeStripes", "UIThemeGlowWarm", "UIThemeGlowCool" }) do
		local layer = header:FindFirstChild(name)
		if layer then layer.Visible = false end
	end
	-- [HEADER-ANIM] Спокойная анимация шапки: мягкие световые лучи медленно
	-- проходят по ней (белый + ледяной голубой вместо золотого акцента темы).
	local beamSoft = header:FindFirstChild("UIThemeBeamSoft")
	if beamSoft then
		beamSoft.Visible = true
		local bg = beamSoft:FindFirstChildOfClass("UIGradient")
		if bg then
			bg.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0.00, 1.00), NumberSequenceKeypoint.new(0.34, 1.00),
				NumberSequenceKeypoint.new(0.44, 0.84), NumberSequenceKeypoint.new(0.50, 0.76),
				NumberSequenceKeypoint.new(0.56, 0.84), NumberSequenceKeypoint.new(0.66, 1.00),
				NumberSequenceKeypoint.new(1.00, 1.00),
			})
		end
	end
	local beamAccent = header:FindFirstChild("UIThemeBeamAccent")
	if beamAccent then
		beamAccent.Visible = true
		beamAccent.BackgroundColor3 = Color3.fromRGB(165, 205, 250)
		local ag = beamAccent:FindFirstChildOfClass("UIGradient")
		if ag then
			ag.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0.00, 1.00), NumberSequenceKeypoint.new(0.44, 1.00),
				NumberSequenceKeypoint.new(0.50, 0.85), NumberSequenceKeypoint.new(0.56, 1.00),
				NumberSequenceKeypoint.new(1.00, 1.00),
			})
		end
	end
	header.BackgroundColor3 = Color3.new(1, 1, 1)
	header.BackgroundTransparency = 0
	local grad = header:FindFirstChild("UIThemeHeaderGradient") or header:FindFirstChildOfClass("UIGradient")
	if grad then
		grad.Enabled = true
		grad.Rotation = 90
		grad.Color = ColorSequence.new(Color3.fromRGB(115, 180, 242), Color3.fromRGB(52, 108, 198)) -- [HEADER-ANIM] старт круга переливания
		-- [HEADER-ANIM] Мягкое переливание шапки по кругу: светло-голубой ->
		-- синий -> синий-фиолетовый -> снова светло-голубой. Полный круг ~12 сек,
		-- обновление ~30 раз/сек и только пока окно открыто. Нижние углы шапки и
		-- линия под ней переливаются синхронно, чтобы не было видимых швов.
		if not header:GetAttribute("PickerHeaderAnim") then
			header:SetAttribute("PickerHeaderAnim", true)
			local STOPS = {
				{ top = Color3.fromRGB(115, 180, 242), bot = Color3.fromRGB(52, 108, 198) },
				{ top = Color3.fromRGB(72, 122, 236), bot = Color3.fromRGB(34, 64, 182) },
				{ top = Color3.fromRGB(128, 102, 242), bot = Color3.fromRGB(76, 54, 192) },
				{ top = Color3.fromRGB(115, 180, 242), bot = Color3.fromRGB(52, 108, 198) },
			}
			local CYCLE = 12
			local acc = 0
			local conn
			conn = game:GetService("RunService").RenderStepped:Connect(function(dt)
				if not grad.Parent then
					conn:Disconnect()
					return
				end
				if not picker.Visible then return end
				acc = acc + (dt or 0)
				if acc < 1 / 30 then return end
				acc = 0
				local segFloat = ((os.clock() / CYCLE) % 1) * (#STOPS - 1)
				local idx = math.floor(segFloat) + 1
				local frac = segFloat - math.floor(segFloat)
				local eased = frac * frac * (3 - 2 * frac)
				local a, b = STOPS[idx], STOPS[idx + 1]
				local top = a.top:Lerp(b.top, eased)
				local bot = a.bot:Lerp(b.bot, eased)
				grad.Color = ColorSequence.new(top, bot)
				local filler = picker:FindFirstChild("PickerHeaderBottomFill")
				local fg = filler and filler:FindFirstChildOfClass("UIGradient")
				if fg then
					fg.Color = ColorSequence.new(bot:Lerp(top, 0.27), bot)
				end
				local edgeObj = header:FindFirstChild("UIThemeHeaderEdge")
				if edgeObj then
					edgeObj.BackgroundColor3 = bot:Lerp(top, 0.35)
				end
			end)
		end
	end
	local edge = header:FindFirstChild("UIThemeHeaderEdge")
	if edge then
		edge.BackgroundColor3 = Color3.fromRGB(150, 190, 230)
		edge.BackgroundTransparency = 0.55
		edge.Visible = true
	end
	local winStroke = picker:FindFirstChildOfClass("UIStroke")
	if winStroke then
		winStroke.Transparency = 0.45
		winStroke.Thickness = 1.5
		local sg = winStroke:FindFirstChildOfClass("UIGradient")
		if sg then
			sg.Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0.00, Color3.fromRGB(110, 155, 205)),
				ColorSequenceKeypoint.new(0.50, Color3.fromRGB(195, 222, 248)),
				ColorSequenceKeypoint.new(1.00, Color3.fromRGB(110, 155, 205)),
			})
		end
	end
	local corner = header:FindFirstChildOfClass("UICorner")
	local radius = corner and corner.CornerRadius.Offset or 14
	local bandH = header.Size.Y.Offset
	if radius > 0 and radius <= 40 and bandH > radius then
		local filler = picker:FindFirstChild("PickerHeaderBottomFill")
		if not filler then
			filler = Instance.new("Frame")
			filler.Name = "PickerHeaderBottomFill"
			filler.BorderSizePixel = 0
			filler.Active = false
			filler.BackgroundColor3 = Color3.new(1, 1, 1)
			filler.BackgroundTransparency = 0
			local fg = Instance.new("UIGradient")
			fg.Name = "PickerHeaderBottomFillGradient"
			fg.Rotation = 90
			fg.Color = ColorSequence.new(Color3.fromRGB(27, 59, 90), Color3.fromRGB(22, 48, 78))
			fg.Parent = filler
			filler.Parent = picker
		end
		filler.Position = UDim2.new(0, 2, 0, bandH - radius)
		filler.Size = UDim2.new(1, -4, 0, radius)
		filler.ZIndex = header.ZIndex
		filler.Visible = true
	end
end
local function restorePickerBackground()
	if not picker.Parent then return end
	picker.BackgroundColor3 = Color3.new(1, 1, 1)
	picker.BackgroundTransparency = PICKER_GLASS -- [GLASS-PICKER] тема ставит 0.04 — возвращаем полупрозрачность
	local fill = picker:FindFirstChildOfClass("UIGradient")
	if fill then
		fill.Color = ColorSequence.new(Color3.fromRGB(29, 57, 76), Color3.fromRGB(16, 38, 57))
		fill.Rotation = 90
	end
	restylePickerHeader()
end
restorePickerBackground()
-- UIThemeApplier оформляет шапку при первом открытии и может перекрасить фон.
-- Возвращаем только фон после его работы, не изменяя заголовок и кнопки.
picker:GetAttributeChangedSignal("UIThemeStyled"):Connect(function()
	if picker:GetAttribute("UIThemeStyled") then task.defer(restorePickerBackground) end
end)
picker:GetPropertyChangedSignal("Visible"):Connect(function()
	if picker.Visible then task.defer(restorePickerBackground) end
end)
-- [GLASS-PICKER] если тема в какой-то момент снова поставит фону непрозрачность —
-- возвращаем полупрозрачный обратно, не дожидаясь переоткрытия окна.
picker:GetPropertyChangedSignal("BackgroundTransparency"):Connect(function()
	if picker.BackgroundTransparency ~= PICKER_GLASS then task.defer(restorePickerBackground) end
end)
local pickerStatus = makeLabel(picker, "", UDim2.new(1,-32,0,25), UDim2.new(0,16,1,-33), 11, THEME.Gold, false)
pickerStatus.TextTruncate=Enum.TextTruncate.AtEnd pickerStatus.ZIndex=82

-- Входящая заявка не затемняет игру и не занимает центр экрана.
local invitePopup = Instance.new("Frame")
invitePopup.Name="TradeInvitePopup" invitePopup:SetAttribute("UIThemeStyled",true)
invitePopup.AnchorPoint=Vector2.new(1,0) invitePopup.Size=UDim2.fromOffset(370,154)
invitePopup.Position=UDim2.new(1,-16,0,16) invitePopup.BackgroundColor3=Color3.new(1,1,1)
invitePopup.BackgroundTransparency=0 invitePopup.BorderSizePixel=0 invitePopup.Active=true invitePopup.Visible=false invitePopup.ZIndex=100 invitePopup.Parent=screenGui
corner(invitePopup,13) stroke(invitePopup,Color3.fromRGB(230,185,96),1.5,.16)
gradient(invitePopup,Color3.fromRGB(15,43,40),Color3.fromRGB(6,20,31))
local inviteAvatar,setInviteAvatar=makePortrait(invitePopup,48,UDim2.fromOffset(12,14),102)
local inviteTitle=makeLabel(invitePopup,"ПРИГЛАШЕНИЕ НА ОБМЕН",UDim2.new(1,-116,0,22),UDim2.fromOffset(70,12),13,THEME.Gold,true) inviteTitle.TextTruncate=Enum.TextTruncate.AtEnd inviteTitle.ZIndex=102
local inviteText=makeLabel(invitePopup,"",UDim2.new(1,-112,0,32),UDim2.fromOffset(70,35),12,THEME.Text,true) inviteText.TextWrapped=true inviteText.TextTruncate=Enum.TextTruncate.AtEnd inviteText.ZIndex=102
local inviteClose=makeButton(invitePopup,"−",UDim2.fromOffset(30,30),UDim2.new(1,-39,0,9),Color3.fromRGB(33,58,58)) inviteClose.ZIndex=103 stroke(inviteClose,THEME.Gold,1,.45)
local acceptButton=makeButton(invitePopup,"✓ ПРИНЯТЬ",UDim2.new(.5,-19,0,38),UDim2.fromOffset(12,78),Color3.fromRGB(17,117,79))
acceptButton.ZIndex=102 festiveButton(acceptButton) bindHover(acceptButton,Color3.fromRGB(17,117,79),Color3.fromRGB(29,154,104))
local declineButton=makeButton(invitePopup,"X ОТКЛОНИТЬ",UDim2.new(.5,-19,0,38),UDim2.new(.5,7,0,78),Color3.fromRGB(121,45,48))
declineButton.ZIndex=102 festiveButton(declineButton) bindHover(declineButton,Color3.fromRGB(121,45,48),Color3.fromRGB(165,60,61))
local inviteTimer=makeLabel(invitePopup,"",UDim2.new(1,-24,0,20),UDim2.fromOffset(12,124),10,THEME.Muted,false)
inviteTimer.TextXAlignment=Enum.TextXAlignment.Center inviteTimer.ZIndex=102
local inviteReopen=makeButton(screenGui,"ВХОДЯЩИЙ ОБМЕН · 1",UDim2.fromOffset(210,38),UDim2.new(1,-226,0,16),Color3.fromRGB(27,66,56))
inviteReopen.Name="TradeInviteReopen" inviteReopen.ZIndex=99 inviteReopen.Visible=false festiveButton(inviteReopen)
local pendingInviterId = nil
local inviteRevision = 0
local function clearInviteNotice()
	inviteRevision += 1
	pendingInviterId = nil
	invitePopup.Visible = false
	inviteReopen.Visible = false
end

local tradeWindow = Instance.new("Frame")
tradeWindow.Name = "TradeWindow"
tradeWindow:SetAttribute("UIThemeStyled",true)
tradeWindow.AnchorPoint = Vector2.new(0.5, 0.5)
tradeWindow.Size = UDim2.new(0, 920, 0, 580)
tradeWindow.Position = UDim2.new(0.5, 0, 0.5, 0)
tradeWindow.BackgroundColor3 = Color3.new(1,1,1)
tradeWindow.BackgroundTransparency = GLASS
tradeWindow.BorderSizePixel = 0
tradeWindow.Active = true
tradeWindow.Visible = false
tradeWindow.ZIndex = 65
tradeWindow.Parent = screenGui
corner(tradeWindow, 16)
stroke(tradeWindow, THEME.Gold, 2, 0.12)
gradient(tradeWindow, Color3.fromRGB(13, 42, 38), Color3.fromRGB(5, 17, 29))
local tradeHeader = Instance.new("Frame") tradeHeader.Name="TradeFestiveHeader" tradeHeader.Size=UDim2.new(1,0,0,54) tradeHeader.BackgroundColor3=Color3.new(1,1,1) tradeHeader.BorderSizePixel=0 tradeHeader.ZIndex=66 tradeHeader.Parent=tradeWindow corner(tradeHeader,16)
local headerGradient=gradient(tradeHeader,Color3.fromRGB(11,38,34),Color3.fromRGB(94,67,29)) headerGradient.Rotation=0
local partnerPortrait,setPartnerAvatar=makePortrait(tradeWindow,34,UDim2.new(1,-101,0,10),67)

local tradeTitle = makeLabel(tradeWindow, "ОБМЕН", UDim2.new(1, -120, 0, 42), UDim2.new(0, 22, 0, 5), 20, THEME.Text, true)
tradeTitle.Font = Enum.Font.GothamBlack
tradeTitle.TextColor3 = THEME.Gold
tradeTitle.TextTruncate = Enum.TextTruncate.AtEnd
tradeTitle.ZIndex = 67

local tradeClose = makeButton(tradeWindow, "X", UDim2.new(0, 36, 0, 36), UDim2.new(1, -54, 0, 13), THEME.Red)
tradeClose.ZIndex = 67
stroke(tradeClose,THEME.Gold,1,.3)
bindHover(tradeClose, THEME.Red, Color3.fromRGB(238, 90, 96))

local ownHeaderBg = Instance.new("Frame")
ownHeaderBg.Size = UDim2.new(0, 434, 0, 30)
ownHeaderBg.Position = UDim2.new(0, 20, 0, 58)
ownHeaderBg.BackgroundColor3 = THEME.Panel2
ownHeaderBg.BorderSizePixel = 0
ownHeaderBg.ZIndex = 66
ownHeaderBg.Parent = tradeWindow
corner(ownHeaderBg, 8)
stroke(ownHeaderBg, THEME.Gold, 1, 0.55)

local ownTitle = makeLabel(ownHeaderBg, "ТВОЙ ИНВЕНТАРЬ", UDim2.new(0, 132, 1, 0), UDim2.new(0, 7, 0, 0), 11, THEME.Gold, true)
ownTitle.TextTruncate = Enum.TextTruncate.AtEnd
ownTitle.ZIndex = 67
local inventorySearch = Instance.new("TextBox") inventorySearch.Name="TradeInventorySearch" inventorySearch.Size=UDim2.new(0,158,1,-6) inventorySearch.Position=UDim2.new(0,143,0,3) inventorySearch.BackgroundColor3=THEME.BgDeep inventorySearch.BorderSizePixel=0 inventorySearch.Font=Enum.Font.GothamMedium inventorySearch.TextSize=12 inventorySearch.TextColor3=THEME.Text inventorySearch.PlaceholderText="Поиск предмета..." inventorySearch.PlaceholderColor3=THEME.Muted inventorySearch.Text="" inventorySearch.ClearTextOnFocus=false inventorySearch.ZIndex=68 inventorySearch.Parent=ownHeaderBg corner(inventorySearch,7) stroke(inventorySearch,THEME.Border,1,.45)
local sortModes = {
	{label="Цена: дороже", mode="high"},
	{label="Цена: дешевле", mode="low"},
	{label="Редкость", mode="rarity"},
	{label="Название", mode="name"},
}
local sortIndex = 1
local sortButton = makeButton(ownHeaderBg, sortModes[sortIndex].label, UDim2.new(0, 122, 1, -6), UDim2.new(0, 307, 0, 3), Color3.fromRGB(14, 41, 52))
sortButton.Name = "InventorySort" sortButton.TextSize = 10 sortButton.TextColor3 = THEME.Gold sortButton.ZIndex = 68
stroke(sortButton, THEME.Gold, 1, .35)
bindHover(sortButton, Color3.fromRGB(14, 41, 52), Color3.fromRGB(27, 65, 73))

local otherHeaderBg = Instance.new("Frame")
otherHeaderBg.Size = UDim2.new(0, 434, 0, 30)
otherHeaderBg.Position = UDim2.new(0, 466, 0, 58)
otherHeaderBg.BackgroundColor3 = THEME.Panel2
otherHeaderBg.BorderSizePixel = 0
otherHeaderBg.ZIndex = 66
otherHeaderBg.Parent = tradeWindow
corner(otherHeaderBg, 8)
stroke(otherHeaderBg, THEME.Gold, 1, 0.55)

local otherTitle = makeLabel(otherHeaderBg, "ПРЕДЛОЖЕНИЕ ИГРОКА", UDim2.new(1, -16, 1, 0), UDim2.new(0, 10, 0, 0), 12, THEME.Gold, true)
otherTitle.TextTruncate = Enum.TextTruncate.AtEnd
otherTitle.ZIndex = 67

local ownScroll = makeScroll(tradeWindow, UDim2.new(0, 434, 0, 340), UDim2.new(0, 20, 0, 94))
ownScroll.ZIndex = 66

local otherScroll = makeScroll(tradeWindow, UDim2.new(0, 434, 0, 340), UDim2.new(0, 466, 0, 94))
otherScroll.ZIndex = 66
local function makeItemGrid(scroll)
	local old=scroll:FindFirstChildOfClass("UIListLayout") if old then old:Destroy() end
	local grid=Instance.new("UIGridLayout") grid.CellSize=UDim2.new(.5,-5,0,100) grid.CellPadding=UDim2.fromOffset(8,8) grid.SortOrder=Enum.SortOrder.LayoutOrder grid.Parent=scroll
end
makeItemGrid(ownScroll) makeItemGrid(otherScroll)
-- Отдельные подписи вне UIGridLayout: сетка не ограничивает их половиной панели.
local function makeEmptyLabel(x, text)
	local label = makeLabel(tradeWindow, text, UDim2.new(0, 414, 0, 80), UDim2.new(0, x + 10, 0, 224), 14, Color3.fromRGB(199, 214, 212), false)
	label.TextXAlignment = Enum.TextXAlignment.Center label.TextYAlignment = Enum.TextYAlignment.Center
	label.TextTransparency = .3 label.TextWrapped = true label.ZIndex = 67 label.Visible = false
	return label
end
local ownEmpty = makeEmptyLabel(20, "Инвентарь пуст")
local otherEmpty = makeEmptyLabel(466, "Пока ничего не предложено")

local ownOfferCount = makeLabel(tradeWindow, "В твоём предложении: 0", UDim2.new(0, 434, 0, 22), UDim2.new(0, 22, 0, 440), 13, THEME.Muted, true)
ownOfferCount.ZIndex = 66
ownOfferCount.TextXAlignment = Enum.TextXAlignment.Center
ownOfferCount.TextColor3 = Color3.fromRGB(224, 205, 162)

local otherOfferCount = makeLabel(tradeWindow, "Предлагает игрок: 0", UDim2.new(0, 434, 0, 22), UDim2.new(0, 468, 0, 440), 13, THEME.Muted, true)
otherOfferCount.ZIndex = 66
otherOfferCount.TextXAlignment = Enum.TextXAlignment.Center
otherOfferCount.TextColor3 = Color3.fromRGB(224, 205, 162)

local function makeOfferTotal(x)
	local label = makeLabel(tradeWindow, "Сумма: 0$", UDim2.new(0, 434, 0, 20), UDim2.new(0, x, 0, 462), 13, THEME.Gold, true)
	label.TextXAlignment = Enum.TextXAlignment.Center label.TextTruncate = Enum.TextTruncate.AtEnd label.ZIndex = 67
	return label
end
local ownOfferTotal = makeOfferTotal(20)
local otherOfferTotal = makeOfferTotal(466)
-- Price уже рассчитан сервером с учётом износа и мутации. Повторно множители не применять.
local function itemPrice(item)
	local value = tonumber(item.Price) or 0
	if value ~= value or value == math.huge or value == -math.huge then return 0 end
	return math.max(0, value)
end
local function offerTotal(items)
	local total = 0
	for _, item in ipairs(items or {}) do total += itemPrice(item) end
	return total
end
local function formatMoney(value)
	local rounded = math.floor(value * 100 + .5) / 100
	local formatted = string.format(rounded % 1 == 0 and "%.0f" or "%.2f", rounded)
	local whole, fraction = formatted:match("^(%d+)(.*)$")
	if not whole then return formatted end
	local reversed = whole:reverse():gsub("(%d%d%d)", "%1 "):reverse():gsub("^ ", "")
	return reversed .. fraction
end

-- Два независимых индикатора синхронизируются только с состоянием сервера.
local function makeReadyBadge(x, who)
	local box = Instance.new("Frame")
	box.Size = UDim2.new(0, 434, 0, 28)
	box.Position = UDim2.new(0, x, 0, 488)
	box.BackgroundColor3 = Color3.fromRGB(65, 36, 34)
	box.BorderSizePixel = 0 box.ZIndex = 66 box.Parent = tradeWindow
	corner(box, 8)
	local outline = stroke(box, Color3.fromRGB(205, 126, 89), 1, .3)
	local dot = Instance.new("Frame")
	dot.Size = UDim2.fromOffset(8, 8) dot.Position = UDim2.new(0, 16, .5, -4)
	dot.BackgroundColor3 = Color3.fromRGB(238, 155, 108)
	dot.BorderSizePixel = 0 dot.ZIndex = 67 dot.Parent = box corner(dot, 8)
	local label = makeLabel(box, who .. ": НЕ ГОТОВ", UDim2.new(1, -48, 1, 0), UDim2.new(0, 32, 0, 0), 13, Color3.fromRGB(245, 190, 164), true)
	label.TextXAlignment = Enum.TextXAlignment.Center label.TextTruncate = Enum.TextTruncate.AtEnd label.ZIndex = 67
	return {box=box, outline=outline, dot=dot, label=label, who=who}
end
local ownReadyBadge = makeReadyBadge(20, "ТЫ")
local otherReadyBadge = makeReadyBadge(466, "ПАРТНЁР")
local function setReadyBadge(badge, ready, animate)
	local duration = animate and .25 or 0
	local info = TweenInfo.new(duration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	local bg = ready and Color3.fromRGB(13, 70, 51) or Color3.fromRGB(65, 36, 34)
	local accent = ready and Color3.fromRGB(82, 231, 162) or Color3.fromRGB(238, 155, 108)
	local textColor = ready and Color3.fromRGB(157, 255, 202) or Color3.fromRGB(245, 190, 164)
	badge.label.Text = badge.who .. (ready and ": ГОТОВ" or ": НЕ ГОТОВ")
	TweenService:Create(badge.box, info, {BackgroundColor3=bg}):Play()
	TweenService:Create(badge.outline, info, {Color=accent}):Play()
	TweenService:Create(badge.dot, info, {BackgroundColor3=accent}):Play()
	TweenService:Create(badge.label, info, {TextColor3=textColor}):Play()
end
-- Служебные сообщения временно показываются поверх индикаторов, не затирая их состояние.
local readyStatus = makeLabel(tradeWindow, "", UDim2.new(1, -40, 0, 28), UDim2.new(0, 20, 0, 488), 12, THEME.Text, true)
readyStatus.BackgroundColor3 = Color3.fromRGB(39, 39, 32)
readyStatus.BackgroundTransparency = 0 readyStatus.Visible = false
readyStatus.TextXAlignment = Enum.TextXAlignment.Center readyStatus.TextTruncate = Enum.TextTruncate.AtEnd readyStatus.ZIndex = 70
corner(readyStatus, 8) stroke(readyStatus, THEME.Gold, 1, .4)
local statusRevision = 0
readyStatus:GetPropertyChangedSignal("Text"):Connect(function()
	statusRevision += 1
	local revision = statusRevision
	readyStatus.Visible = activeTrade and readyStatus.Text ~= ""
	if readyStatus.Visible then
		task.delay(3, function() if statusRevision == revision then readyStatus.Visible = false end end)
	end
end)

local readyButton = makeButton(tradeWindow, "ГОТОВ К ОБМЕНУ", UDim2.new(0, 250, 0, 44), UDim2.new(0.5, -262, 1, -56), THEME.Green)
readyButton.ZIndex = 67
festiveButton(readyButton)

local cancelButton = makeButton(tradeWindow, "ОТМЕНИТЬ ОБМЕН", UDim2.new(0, 200, 0, 44), UDim2.new(0.5, 62, 1, -56), THEME.Red)
cancelButton.ZIndex = 67
festiveButton(cancelButton)
bindHover(cancelButton, THEME.Red, Color3.fromRGB(238, 90, 96))

local function syncTradeOverlay()
	-- Приглашение не блокирует мир и прочие интерфейсы.
	local anyOpen = picker.Visible or tradeWindow.Visible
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
	row:SetAttribute("ItemName", tostring(item.Name or ""))
	row.Size = UDim2.new(0, 196, 0, 100)
	row.BackgroundColor3 = isSelected and Color3.fromRGB(34, 78, 66) or THEME.Panel2
	row.BorderSizePixel = 0
	row.Text = ""
	row.AutoButtonColor = clickable
	row.Active = clickable
	row.ZIndex = 67
	row.Parent = scroll
	corner(row, 9)

	local rarityColor = RARITY_COLORS[item.Rarity] or THEME.Muted
	stroke(row, isSelected and THEME.Gold or rarityColor, isSelected and 1.7 or 1.1, isSelected and 0.12 or 0.48)
	-- Концентрические полупрозрачные круги дают свечение цвета редкости.
	for i=1,7 do
		local diameter=68-(i-1)*8
		local glow=Instance.new("Frame") glow.Name="RarityGlow"..i
		glow.AnchorPoint=Vector2.new(.5,.5) glow.Position=UDim2.fromOffset(41,39) glow.Size=UDim2.fromOffset(diameter,diameter)
		glow.BackgroundColor3=rarityColor glow.BackgroundTransparency=.94 glow.BorderSizePixel=0 glow.Active=false glow.ZIndex=68 glow.Parent=row corner(glow,diameter/2)
	end

	local icon = Instance.new("ImageLabel") icon.Name="SkinImage" icon.Size=UDim2.fromOffset(72,62) icon.Position=UDim2.fromOffset(5,8) icon.BackgroundTransparency=1 icon.BorderSizePixel=0 icon.ScaleType=Enum.ScaleType.Fit icon.ZIndex=69 icon.Parent=row
	if IconsAtlas and item.Name then pcall(IconsAtlas.ApplySkin,icon,item.Name,item.CaseId) end
	local name=makeLabel(row,tostring(item.Name or "Предмет"),UDim2.new(1,-84,0,36),UDim2.fromOffset(80,5),11,THEME.Text,true)
	name.TextWrapped=true name.TextTruncate=Enum.TextTruncate.AtEnd name.ZIndex=68
	local rarity=makeLabel(row,tostring(item.Rarity or "Без редкости"),UDim2.new(1,-84,0,18),UDim2.fromOffset(80,42),10,rarityColor,true)
	rarity.TextTruncate=Enum.TextTruncate.AtEnd rarity.ZIndex=68
	local price=makeLabel(row,tostring(item.Price or 0).."$",UDim2.new(1,-84,0,20),UDim2.fromOffset(80,63),12,THEME.Gold,true) price.ZIndex=68
	if isSelected then
		local selected=makeLabel(row,"✓ ВЫБРАНО",UDim2.fromOffset(76,18),UDim2.new(0,4,1,-20),9,THEME.Green,true) selected.TextXAlignment=Enum.TextXAlignment.Center selected.ZIndex=68
	end

	if clickable then
		row.MouseButton1Click:Connect(function()
			if not activeTrade then return end
			local now = os.clock()
			if now - lastOfferClickAt < 0.14 then return end
			lastOfferClickAt = now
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

local function lowerName(value)
	local text=string.lower(tostring(value or ""))
	for code=0x410,0x42F do text=string.gsub(text,utf8.char(code),utf8.char(code+0x20)) end
	return (string.gsub(text,"Ё","ё"))
end
local function renderInventory()
	clearGuiRows(ownScroll)
	local sorted = table.clone(currentInventory)
	local rarityRank = {["Ультра-редкий"]=5, ["Редкий предмет"]=4, ["Тайное"]=3, ["Засекреченное"]=2, ["Ширпотреб"]=1}
	local mode = sortModes[sortIndex].mode
	table.sort(sorted, function(a, b)
		local priceA, priceB = itemPrice(a), itemPrice(b)
		local nameA, nameB = lowerName(a.Name), lowerName(b.Name)
		if mode == "high" and priceA ~= priceB then return priceA > priceB end
		if mode == "low" and priceA ~= priceB then return priceA < priceB end
		if mode == "rarity" then
			local rankA, rankB = rarityRank[a.Rarity] or 0, rarityRank[b.Rarity] or 0
			if rankA ~= rankB then return rankA > rankB end
			if priceA ~= priceB then return priceA > priceB end
		end
		if nameA ~= nameB then return nameA < nameB end
		return tostring(a.Uid or "") < tostring(b.Uid or "")
	end)
	local query=lowerName(inventorySearch.Text)
	local shown=0
	for _, item in ipairs(sorted) do
		if query=="" or string.find(lowerName(item.Name),query,1,true) then
			shown+=1
			local row=makeItemRow(ownScroll,item,selectedUids[item.Uid] == true,true)
			row.LayoutOrder=shown
		end
	end
	ownEmpty.Text = query == "" and "Инвентарь пуст" or "Ничего не найдено"
	ownEmpty.Visible = shown == 0
end
inventorySearch:GetPropertyChangedSignal("Text"):Connect(renderInventory)
sortButton.MouseButton1Click:Connect(function()
	sortIndex = sortIndex % #sortModes + 1
	sortButton.Text = sortModes[sortIndex].label
	ownScroll.CanvasPosition = Vector2.new(0, 0)
	renderInventory()
end)

local function renderOtherOffer(items)
	clearGuiRows(otherScroll)
	for _, item in ipairs(items or {}) do makeItemRow(otherScroll, item, false, false) end
	otherEmpty.Visible = not items or #items == 0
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
			local now=os.clock()
			if now < nextInviteSendAt then
				pickerStatus.Text="Повторная отправка через "..tostring(math.ceil(nextInviteSendAt-now)).." сек."
				return
			end
			nextInviteSendAt=now+8
			pickerStatus.Text="Отправляем приглашение..."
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
	pickerStatus.Text = ""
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
	local inviterId = pendingInviterId
	clearInviteNotice()
	if inviterId then remote:FireServer("AcceptInvite", inviterId) end
	syncTradeOverlay()
end)
local function declineInvite()
	local inviterId = pendingInviterId
	clearInviteNotice()
	if inviterId then remote:FireServer("DeclineInvite", inviterId) end
	syncTradeOverlay()
end
declineButton.MouseButton1Click:Connect(declineInvite)
inviteClose.MouseButton1Click:Connect(function()
	if not pendingInviterId then return end
	invitePopup.Visible = false
	inviteReopen.Visible = true
end)
inviteReopen.MouseButton1Click:Connect(function()
	if not pendingInviterId then inviteReopen.Visible=false return end
	inviteReopen.Visible=false invitePopup.Visible=true
end)

tradeClose.MouseButton1Click:Connect(function() remote:FireServer("Cancel") end)
cancelButton.MouseButton1Click:Connect(function() remote:FireServer("Cancel") end)

readyButton.MouseButton1Click:Connect(function()
	if not activeTrade then return end
	local now = os.clock()
	if now - lastReadyClickAt < 0.2 then return end
	lastReadyClickAt = now
	local ownReady = latestState and latestState.OwnReady
	remote:FireServer("Ready", not ownReady)
end)

remote.OnClientEvent:Connect(function(action, a, b)
	if action == "Players" then
		playersList = a or {}
		rebuildPlayerList()
	elseif action == "InviteReceived" then
		pendingInviterId = a
		inviteRevision += 1
		local thisInvite = inviteRevision
		setInviteAvatar(a)
		inviteText.Text = tostring(b or "Игрок") .. " приглашает тебя на обмен"
		invitePopup.Visible = true
		inviteReopen.Visible = false
		task.spawn(function()
			local expires = os.clock() + 30
			while inviteRevision == thisInvite and pendingInviterId do
				local remaining = math.max(0, math.ceil(expires - os.clock()))
				inviteTimer.Text = "Действует ещё " .. remaining .. " сек.  •  − свернуть"
				if remaining <= 0 then clearInviteNotice() break end
				task.wait(.25)
			end
		end)
		syncTradeOverlay()
	elseif action == "InviteExpired" then
		if pendingInviterId == a then clearInviteNotice() end
	elseif action == "InviteSent" then
		readyStatus.Text = "Приглашение отправлено: " .. tostring(a)
		picker.Visible = false
		syncTradeOverlay()
	elseif action == "InviteDeclined" then
		readyStatus.Text = tostring(a) .. " отклонил приглашение"
		syncTradeOverlay()
	elseif action == "TradeStarted" then
		activeTrade = true
		countdownToken += 1
		selectedUids = {}
		latestState = nil
		tradeTitle.Text = "ОБМЕН С " .. tostring(a or "ИГРОКОМ")
		setPartnerAvatar(b)
		inventorySearch.Text = ""
		picker.Visible = false
		clearInviteNotice()
		tradeWindow.Visible = true
		syncTradeOverlay()
		readyButton.Text = "ГОТОВ К ОБМЕНУ"
		readyButton.TextColor3 = THEME.Text
		readyButton.BackgroundColor3 = THEME.Green
		readyStatus.Visible = false
		setReadyBadge(ownReadyBadge, false, false)
		setReadyBadge(otherReadyBadge, false, false)
		ownEmpty.Visible = false otherEmpty.Visible = false
		ownOfferCount.Text = "В твоём предложении: 0" otherOfferCount.Text = "Предлагает игрок: 0"
		ownOfferTotal.Text = "Сумма: 0$" otherOfferTotal.Text = "Сумма: 0$"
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
		ownOfferTotal.Text = "Сумма: " .. formatMoney(offerTotal(a.OwnItems)) .. "$"
		otherOfferTotal.Text = "Сумма: " .. formatMoney(offerTotal(a.OtherItems)) .. "$"
		if a.OwnReady then
			readyButton.Text = "ОТМЕНИТЬ ГОТОВНОСТЬ"
			readyButton.TextColor3 = Color3.fromRGB(26, 26, 20)
			readyButton.BackgroundColor3 = THEME.Gold
		else
			readyButton.Text = "ГОТОВ К ОБМЕНУ"
			readyButton.TextColor3 = THEME.Text
			readyButton.BackgroundColor3 = THEME.Green
		end
		setReadyBadge(ownReadyBadge, a.OwnReady == true, true)
		setReadyBadge(otherReadyBadge, a.OtherReady == true, true)
		if typeof(a.CountdownEndsAt) == "number" and a.OwnReady and a.OtherReady then
			countdownToken += 1
			local myToken = countdownToken
			local endsAt = a.CountdownEndsAt
			readyStatus.Visible = true
			readyStatus.TextColor3 = THEME.Gold
			task.spawn(function()
				while activeTrade and countdownToken == myToken do
					local left = math.max(0, math.ceil(endsAt - workspace:GetServerTimeNow()))
					if left <= 0 then
						readyStatus.Text = "Выполняется обмен..."
						break
					end
					readyStatus.Text = "Подтверждение обмена через " .. tostring(left) .. "..."
					task.wait(0.1)
				end
			end)
		else
			countdownToken += 1
			if typeof(a.ResetNotice) == "string" and a.ResetNotice ~= "" then
				readyStatus.Visible = true
				readyStatus.TextColor3 = Color3.fromRGB(255, 196, 84)
				readyStatus.Text = a.ResetNotice
			else
				readyStatus.Visible = false
				readyStatus.TextColor3 = THEME.Text
			end
		end
	elseif action == "TradeCompleted" then
		activeTrade = false
		countdownToken += 1
		tradeWindow.Visible = false
		selectedUids = {}
		latestState = nil
		syncTradeOverlay()
		readyStatus.Visible = true
		readyStatus.TextColor3 = THEME.Green
		readyStatus.Text = "Обмен успешно завершён!"
	elseif action == "TradeCancelled" then
		activeTrade = false
		countdownToken += 1
		tradeWindow.Visible = false
		selectedUids = {}
		latestState = nil
		syncTradeOverlay()
		readyStatus.Visible = true
		readyStatus.TextColor3 = THEME.Text
		readyStatus.Text = "Обмен отменён: " .. tostring(a or "")
	elseif action == "Error" then
		readyStatus.Text = tostring(a or "Произошла ошибка")
		if picker.Visible then pickerStatus.Text=tostring(a or "Произошла ошибка") end
		warn("[Trade] " .. tostring(a))
	end
end)