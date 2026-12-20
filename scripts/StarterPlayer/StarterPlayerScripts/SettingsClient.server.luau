-- @AI-SCRIPT path=StarterPlayer/StarterPlayerScripts/SettingsClient class=Script
--[[
	SettingsClient.server.luau (StarterPlayer > StarterPlayerScripts > LocalScript)
	Кнопка настроек (шестерёнка в правом верхнем углу), окно настроек, переключатель языка EN/UK
	и реально работающие переключатели звука, музыки ивентов, снега, гирлянд и UI-эффектов.
	Также мгновенно локализует мировые доски лидербордов (Workspace.WeeklyLeaderboards) на клиенте.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")
local UserInputService = game:GetService("UserInputService")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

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


local LocalizationConfig
do
	local mod = ReplicatedStorage:WaitForChild("LocalizationConfig", 15)
	if mod and mod:IsA("ModuleScript") then
		local ok, res = pcall(require, mod)
		if ok and typeof(res) == "table" then
			LocalizationConfig = res
		end
	end
end

local SettingsRemote = ReplicatedStorage:WaitForChild("PlayerSettingsRequest", 15)

local function normalizeLang(code)
	if LocalizationConfig and LocalizationConfig.Normalize then
		return LocalizationConfig.Normalize(code)
	end
	local p2 = string.sub(string.lower(tostring(code or "")), 1, 2)
	if p2 == "ru" then return "ru" end
	if p2 == "uk" or p2 == "ua" then return "uk" end
	if p2 == "en" then return "en" end
	return "ru"
end

local function tr(key, fallback, ...)
	local lang = normalizeLang(player:GetAttribute("Setting_Language") or (LocalizationConfig and LocalizationConfig.DetectDefaultLanguage()) or "ru")
	if LocalizationConfig and LocalizationConfig.GetText then
		return LocalizationConfig.GetText(lang, key, fallback, ...)
	end
	local argc = select("#", ...)
	if argc > 0 then
		local ok, res = pcall(string.format, fallback or key, ...)
		if ok then return res end
	end
	return fallback or key
end

local function currentLang()
	return normalizeLang(player:GetAttribute("Setting_Language") or (LocalizationConfig and LocalizationConfig.DetectDefaultLanguage()) or "ru")
end

-- Инициализируем атрибуты по умолчанию сразу, чтобы все клиентские системы имели валидные значения до ответа сервера
if player:GetAttribute("Setting_Language") == nil then
	player:SetAttribute("Setting_Language", currentLang())
end
for _, attr in ipairs({
	"Setting_SfxEnabled",
	"Setting_MusicEnabled",
	"Setting_SnowEnabled",
	"Setting_GarlandsEnabled",
	"Setting_VfxEnabled",
	}) do
	if player:GetAttribute(attr) == nil then
		player:SetAttribute(attr, true)
	end
end

local oldGui = playerGui:FindFirstChild("SettingsHudGui")
if oldGui then oldGui:Destroy() end

local FONT_MAIN = Enum.Font.GothamBold   -- чистая поддержка латиницы + украинской кириллицы (і, ї, є, ґ)
local FONT_SOFT = Enum.Font.GothamMedium

local C = {
	bg        = Color3.fromRGB(14, 24, 38),
	card      = Color3.fromRGB(20, 34, 54),
	cardHover = Color3.fromRGB(26, 44, 68),
	stroke    = Color3.fromRGB(103, 232, 249),
	strokeDim = Color3.fromRGB(64, 96, 132),
	text      = Color3.fromRGB(246, 251, 255),
	muted     = Color3.fromRGB(172, 194, 218),
	green     = Color3.fromRGB(52, 211, 153),
	greenDark = Color3.fromRGB(16, 78, 56),
	red       = Color3.fromRGB(220, 68, 78),
	gold      = Color3.fromRGB(251, 191, 36),
	offBg     = Color3.fromRGB(48, 58, 76),
	offKnob   = Color3.fromRGB(186, 200, 218),
}

local function addCorner(obj, radius)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = obj
	return c
end

local function addStroke(obj, color, thickness, transparency)
	local s = Instance.new("UIStroke")
	s.Color = color
	s.Thickness = thickness or 1.4
	s.Transparency = transparency or 0.15
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = obj
	return s
end

local function applyTextOutline(lbl, color, thickness, transparency)
	local st = Instance.new("UIStroke")
	st.Color = color or Color3.fromRGB(6, 12, 24)
	st.Thickness = thickness or 1.3
	st.Transparency = transparency or 0.25
	st.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	st.Parent = lbl
	return st
end

local function applyTextFit(lbl, minSize, maxSize, wrapped)
	lbl.TextWrapped = (wrapped == true)
	lbl.TextScaled = true
	local c = Instance.new("UITextSizeConstraint")
	c.MinTextSize = minSize or 9
	c.MaxTextSize = maxSize or 16
	c.Parent = lbl
	return c
end

-- Векторная шестерёнка из скруглённых Frame (чёткая на ПК, Mac, iOS и Android, без багов emoji)
local function buildGearIcon(parent, sizePx, color, holeColor, zIndex)
	local holder = Instance.new("Frame")
	holder.Name = "GearIcon"
	holder.AnchorPoint = Vector2.new(0.5, 0.5)
	holder.Position = UDim2.fromScale(0.5, 0.5)
	holder.Size = UDim2.fromOffset(sizePx, sizePx)
	holder.BackgroundTransparency = 1
	holder.Active = false
	holder.ZIndex = zIndex
	holder.Parent = parent

	for i = 0, 3 do
		local tooth = Instance.new("Frame")
		tooth.AnchorPoint = Vector2.new(0.5, 0.5)
		tooth.Position = UDim2.fromScale(0.5, 0.5)
		tooth.Size = UDim2.fromOffset(math.floor(sizePx * 0.28), math.floor(sizePx * 0.96))
		tooth.Rotation = i * 45
		tooth.BackgroundColor3 = color
		tooth.BorderSizePixel = 0
		tooth.Active = false
		tooth.ZIndex = zIndex
		tooth.Parent = holder
		addCorner(tooth, math.max(2, math.floor(sizePx * 0.08)))
	end

	local body = Instance.new("Frame")
	body.AnchorPoint = Vector2.new(0.5, 0.5)
	body.Position = UDim2.fromScale(0.5, 0.5)
	body.Size = UDim2.fromOffset(math.floor(sizePx * 0.72), math.floor(sizePx * 0.72))
	body.BackgroundColor3 = color
	body.BorderSizePixel = 0
	body.Active = false
	body.ZIndex = zIndex + 1
	body.Parent = holder
	addCorner(body, sizePx)

	local hole = Instance.new("Frame")
	hole.AnchorPoint = Vector2.new(0.5, 0.5)
	hole.Position = UDim2.fromScale(0.5, 0.5)
	hole.Size = UDim2.fromOffset(math.floor(sizePx * 0.34), math.floor(sizePx * 0.34))
	hole.BackgroundColor3 = holeColor
	hole.BorderSizePixel = 0
	hole.Active = false
	hole.ZIndex = zIndex + 2
	hole.Parent = holder
	addCorner(hole, sizePx)

	return holder
end

-- ScreenGui с учётом верхнего отступа Roblox (IgnoreGuiInset = false → не перекрывается системной панелью)
local gui = Instance.new("ScreenGui")
gui:SetAttribute("_LocSkipTree", true)
gui.Name = "SettingsHudGui"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.DisplayOrder = 45 -- поднимается до 145 только когда открыто окно настроек
gui.Parent = playerGui
MobileUI.ApplySafeInsets(gui) -- [MOBILE] только Phone/Tablet

--[[ Безопасный контейнер с UIPadding для правого верхнего угла.

	ОБЩИЙ КОНТРАКТ С ПРАВЫМ МЕНЮ (SideMenuController, ButtonsColumn):
	  • PaddingRight = 24 — тот же отступ от правого края, что у колонки
	    меню (rail.Position = (1, -24, ...), константа DOCK_RIGHT_INSET).
	    Шестерёнка и плитки выровнены по одному правому краю дока и не
	    липнут к краю экрана. Было 16 — расхождение в 2px с колонкой.
	  • PaddingTop = 10, размер кнопки 48x48.
	  • SideMenuController НЕ дублирует эти числа константой: он замеряет
	    живой низ этой кнопки (AbsolutePosition + AbsoluteSize) и держит
	    зазор 14px между шестерёнкой и первой плиткой («КЕЙСЫ»).
	Значения 18 / 10 / 48 менять только синхронно в обоих скриптах.
]]
local hudCorner = Instance.new("Frame")
hudCorner.Name = "SettingsCorner"
hudCorner.AnchorPoint = Vector2.new(1, 0)
hudCorner.Position = UDim2.fromScale(1, 0)
hudCorner.Size = UDim2.fromOffset(80, 80)
hudCorner.BackgroundTransparency = 1
hudCorner.Active = false
hudCorner.ZIndex = 10
hudCorner.Parent = gui

local cornerPad = Instance.new("UIPadding")
cornerPad.PaddingTop = UDim.new(0, 10)
cornerPad.PaddingRight = UDim.new(0, 24) -- = DOCK_RIGHT_INSET в SideMenuController
cornerPad.Parent = hudCorner

local gearBtn = Instance.new("TextButton")
gearBtn.Name = "SettingsGearButton"
gearBtn.AnchorPoint = Vector2.new(1, 0)
gearBtn.Position = UDim2.fromScale(1, 0)
gearBtn.Size = UDim2.fromOffset(48, 48)
gearBtn.BackgroundColor3 = Color3.fromRGB(16, 28, 46)
gearBtn.BackgroundTransparency = 0.22
gearBtn.BorderSizePixel = 0
gearBtn.Text = ""
gearBtn.AutoButtonColor = false
gearBtn.ZIndex = 11
gearBtn.Parent = hudCorner
addCorner(gearBtn, 15)
local gearStroke = addStroke(gearBtn, C.stroke, 1.7, 0.22)

local gearGrad = Instance.new("UIGradient")
gearGrad.Rotation = 135
gearGrad.Color = ColorSequence.new(Color3.fromRGB(36, 62, 96), Color3.fromRGB(14, 24, 40))
gearGrad.Parent = gearBtn

local gearScale = Instance.new("UIScale")
gearScale.Scale = 1
gearScale.Parent = gearBtn

local gearIcon = buildGearIcon(gearBtn, 26, Color3.fromRGB(224, 246, 255), Color3.fromRGB(18, 32, 52), 12)
local gearIconScale = Instance.new("UIScale")
gearIconScale.Scale = 1
gearIconScale.Parent = gearIcon

-- Компактная подсказка слева от шестерёнки при наведении
local gearTip = Instance.new("TextLabel")
gearTip.Name = "GearTooltip"
gearTip.AnchorPoint = Vector2.new(1, 0.5)
gearTip.Position = UDim2.new(0, -8, 0.5, 0)
gearTip.Size = UDim2.fromOffset(118, 28)
gearTip.BackgroundColor3 = C.bg
gearTip.BackgroundTransparency = 0.14
gearTip.BorderSizePixel = 0
gearTip.Font = FONT_MAIN
gearTip.TextColor3 = C.text
gearTip.Text = tr("settings.gear_tooltip", "Settings")
gearTip.Visible = false
gearTip.ZIndex = 13
gearTip.Parent = gearBtn
addCorner(gearTip, 8)
addStroke(gearTip, C.stroke, 1.2, 0.35)
local tipPad = Instance.new("UIPadding")
tipPad.PaddingLeft = UDim.new(0, 8)
tipPad.PaddingRight = UDim.new(0, 8)
tipPad.Parent = gearTip
applyTextFit(gearTip, 9, 12, false)

-- Управление активными твинами (без залипания и висящих твинов)
local activeTweens = {}
local function playTween(key, obj, info, props)
	local prev = activeTweens[key]
	if prev then
		pcall(function() prev:Cancel() end)
		activeTweens[key] = nil
	end
	local tw = TweenService:Create(obj, info, props)
	activeTweens[key] = tw
	tw.Completed:Connect(function()
		if activeTweens[key] == tw then
			activeTweens[key] = nil
		end
	end)
	tw:Play()
	return tw
end

local isHovered = false
local isPressed = false
local function refreshGearVisual()
	local targetScale = isPressed and 0.92 or (isHovered and 1.07 or 1.0)
	local targetTrans = isPressed and 0.10 or (isHovered and 0.12 or 0.22)
	local targetStrokeT = isHovered and 0.04 or 0.22
	local targetRot = isHovered and 30 or 0
	playTween("gearScale", gearScale, TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Scale = targetScale })
	playTween("gearBg", gearBtn, TweenInfo.new(0.14), { BackgroundTransparency = targetTrans })
	playTween("gearStroke", gearStroke, TweenInfo.new(0.14), { Transparency = targetStrokeT })
	playTween("gearRot", gearIcon, TweenInfo.new(0.24, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Rotation = targetRot })
end

gearBtn.MouseEnter:Connect(function()
	isHovered = true
	gearTip.Visible = true
	refreshGearVisual()
end)
gearBtn.MouseLeave:Connect(function()
	isHovered = false
	isPressed = false
	gearTip.Visible = false
	refreshGearVisual()
end)
gearBtn.MouseButton1Down:Connect(function()
	isPressed = true
	refreshGearVisual()
end)
gearBtn.MouseButton1Up:Connect(function()
	isPressed = false
	refreshGearVisual()
end)

-- Полноэкранное затемнение под окном УБРАНО: этот Frame (SettingsShade 1x1 на
-- весь экран, прозрачность 0.50) давал лишний чёрный квадрат/углы за скруглённым
-- окном и глушил боковое меню поверх DisplayOrder. Клик мимо окно и так не
-- закрывал (Active = false), функционально затемнитель ничего не держал.

-- Основное окно настроек
local modal = Instance.new("Frame")
modal.Name = "SettingsModal"
modal.AnchorPoint = Vector2.new(0.5, 0.5)
modal.Position = UDim2.fromScale(0.5, 0.5)
modal.Size = UDim2.new(0.92, 0, 0.86, 0)
modal.BackgroundColor3 = Color3.new(1, 1, 1) -- UIGradient supplies the panel color
modal.BackgroundTransparency = 0
modal.BorderSizePixel = 0
modal.Active = true
modal.Visible = false
modal.ZIndex = 42
modal.Parent = gui
addCorner(modal, 18)
addStroke(modal, C.stroke, 1.8, 0.16)

local modalConstraint = Instance.new("UISizeConstraint")
modalConstraint.MinSize = Vector2.new(300, 360)
modalConstraint.MaxSize = Vector2.new(490, 560)
modalConstraint.Parent = modal

local modalGrad = Instance.new("UIGradient")
modalGrad.Rotation = 90
modalGrad.Color = ColorSequence.new(Color3.fromRGB(39, 67, 100), Color3.fromRGB(23, 41, 66))
modalGrad.Parent = modal

-- Шапка
local header = Instance.new("Frame")
header.Size = UDim2.new(1, 0, 0, 62)
header.BackgroundColor3 = Color3.fromRGB(18, 32, 52)
header.BackgroundTransparency = 0.35
header.BorderSizePixel = 0
header.ZIndex = 43
header.Parent = modal
addCorner(header, 18)

local headerCover = Instance.new("Frame")
headerCover.Position = UDim2.new(0, 0, 1, -18)
headerCover.Size = UDim2.new(1, 0, 0, 18)
headerCover.BackgroundColor3 = Color3.fromRGB(18, 32, 52)
headerCover.BackgroundTransparency = 0.35
headerCover.BorderSizePixel = 0
headerCover.ZIndex = 43
headerCover.Parent = header

local headerLine = Instance.new("Frame")
headerLine.Position = UDim2.new(0, 16, 1, -1)
headerLine.Size = UDim2.new(1, -32, 0, 1)
headerLine.BackgroundColor3 = C.stroke
headerLine.BackgroundTransparency = 0.65
headerLine.BorderSizePixel = 0
headerLine.ZIndex = 44
headerLine.Parent = header

local headerIconBox = Instance.new("Frame")
headerIconBox.Position = UDim2.new(0, 16, 0.5, -16)
headerIconBox.Size = UDim2.fromOffset(32, 32)
headerIconBox.BackgroundColor3 = Color3.fromRGB(24, 46, 74)
headerIconBox.BorderSizePixel = 0
headerIconBox.ZIndex = 44
headerIconBox.Parent = header
addCorner(headerIconBox, 10)
addStroke(headerIconBox, C.stroke, 1.2, 0.40)
buildGearIcon(headerIconBox, 20, C.stroke, Color3.fromRGB(24, 46, 74), 45)

local titleLbl = Instance.new("TextLabel")
titleLbl.Position = UDim2.new(0, 58, 0, 10)
titleLbl.Size = UDim2.new(1, -112, 0, 26)
titleLbl.BackgroundTransparency = 1
titleLbl.Font = FONT_MAIN
titleLbl.TextXAlignment = Enum.TextXAlignment.Left
titleLbl.TextColor3 = C.text
titleLbl.ZIndex = 44
titleLbl.Parent = header
applyTextOutline(titleLbl, Color3.fromRGB(6, 12, 24), 1.4, 0.25)
applyTextFit(titleLbl, 13, 20, false)

local subtitleLbl = Instance.new("TextLabel")
subtitleLbl.Position = UDim2.new(0, 58, 0, 36)
subtitleLbl.Size = UDim2.new(1, -112, 0, 18)
subtitleLbl.BackgroundTransparency = 1
subtitleLbl.Font = FONT_SOFT
subtitleLbl.TextXAlignment = Enum.TextXAlignment.Left
subtitleLbl.TextColor3 = C.muted
subtitleLbl.ZIndex = 44
subtitleLbl.Parent = header
applyTextFit(subtitleLbl, 9, 12, false)

local closeBtn = Instance.new("TextButton")
closeBtn.Name = "CloseSettingsButton"
closeBtn.AnchorPoint = Vector2.new(1, 0.5)
closeBtn.Position = UDim2.new(1, -14, 0.5, 0)
closeBtn.Size = UDim2.fromOffset(34, 34)
MobileUI.TouchTarget(closeBtn, 44) -- [MOBILE] только Phone/Tablet
closeBtn.BackgroundColor3 = C.red
closeBtn.BackgroundTransparency = 1 -- без заливки-квадрата: только скругление, рамка и «×»
closeBtn.BorderSizePixel = 0
closeBtn.Font = FONT_MAIN
closeBtn.TextSize = 18
closeBtn.TextColor3 = Color3.new(1, 1, 1)
closeBtn.Text = "×"
closeBtn.AutoButtonColor = false
closeBtn.ZIndex = 45
closeBtn.Parent = header
addCorner(closeBtn, 10)
addStroke(closeBtn, Color3.fromRGB(255, 196, 202), 1.2, 0.35)

-- Прокручиваемое тело окна
local body = Instance.new("ScrollingFrame")
body.Name = "SettingsBody"
body.Position = UDim2.new(0, 0, 0, 66)
body.Size = UDim2.new(1, 0, 1, -106)
body.BackgroundTransparency = 1
body.BorderSizePixel = 0
body.ScrollBarThickness = 5
body.ScrollBarImageColor3 = C.stroke
body.ScrollingDirection = Enum.ScrollingDirection.Y
body.AutomaticCanvasSize = Enum.AutomaticSize.Y
body.CanvasSize = UDim2.new(0, 0, 0, 0)
body.ZIndex = 43
body.Parent = modal
MobileUI.LockScrollY(body, 6, 5) -- [MOBILE] только Phone/Tablet

local bodyPad = Instance.new("UIPadding")
bodyPad.PaddingTop = UDim.new(0, 8)
bodyPad.PaddingBottom = UDim.new(0, 20)
bodyPad.PaddingLeft = UDim.new(0, 16)
bodyPad.PaddingRight = UDim.new(0, 16)
bodyPad.Parent = body

local bodyLayout = Instance.new("UIListLayout")
bodyLayout.Padding = UDim.new(0, 8)
bodyLayout.SortOrder = Enum.SortOrder.LayoutOrder
bodyLayout.Parent = body

local function makeSectionLabel(order, name)
	local lbl = Instance.new("TextLabel")
	lbl.Name = name
	lbl.Size = UDim2.new(1, 0, 0, 20)
	lbl.BackgroundTransparency = 1
	lbl.Font = FONT_MAIN
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.TextColor3 = C.stroke
	lbl.LayoutOrder = order
	lbl.ZIndex = 44
	lbl.Parent = body
	applyTextFit(lbl, 9, 12, false)
	return lbl
end

local langSectionLbl = makeSectionLabel(1, "LanguageSectionLabel")

-- Блок переключателя языка EN / UK
local langCard = Instance.new("Frame")
langCard.Name = "LanguageCard"
langCard.Size = UDim2.new(1, 0, 0, 84)
langCard.BackgroundColor3 = C.card
langCard.BackgroundTransparency = 0.25
langCard.BorderSizePixel = 0
langCard.LayoutOrder = 2
langCard.ZIndex = 44
langCard.Parent = body
addCorner(langCard, 12)
addStroke(langCard, C.strokeDim, 1.2, 0.35)

local langRow = Instance.new("Frame")
langRow.Position = UDim2.new(0, 10, 0, 10)
langRow.Size = UDim2.new(1, -20, 0, 42)
langRow.BackgroundTransparency = 1
langRow.ZIndex = 45
langRow.Parent = langCard

local langRowLayout = Instance.new("UIListLayout")
langRowLayout.FillDirection = Enum.FillDirection.Horizontal
langRowLayout.Padding = UDim.new(0, 6)
langRowLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
langRowLayout.Parent = langRow

local function makeLangBtn(code, name)
	local btn = Instance.new("TextButton")
	btn.Name = name
	btn.Size = UDim2.new(1/3, -4, 1, 0)
	btn.BackgroundColor3 = C.offBg
	btn.BackgroundTransparency = 0.20
	btn.BorderSizePixel = 0
	btn.Font = FONT_MAIN
	btn.TextColor3 = C.text
	btn.AutoButtonColor = false
	btn.ZIndex = 46
	btn.Parent = langRow
	addCorner(btn, 10)
	local st = addStroke(btn, C.strokeDim, 1.5, 0.30)
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 6)
	pad.PaddingRight = UDim.new(0, 6)
	pad.Parent = btn
	applyTextOutline(btn, Color3.fromRGB(6, 12, 24), 1.3, 0.28)
	applyTextFit(btn, 9, 13, false)
	return btn, st, code
end

local ruBtn, ruStroke = makeLangBtn("ru", "LangButton_RU")
local ukBtn, ukStroke = makeLangBtn("uk", "LangButton_UK")
local enBtn, enStroke = makeLangBtn("en", "LangButton_EN")

local langHintLbl = Instance.new("TextLabel")
langHintLbl.Position = UDim2.new(0, 12, 0, 56)
langHintLbl.Size = UDim2.new(1, -24, 0, 22)
langHintLbl.BackgroundTransparency = 1
langHintLbl.Font = FONT_SOFT
langHintLbl.TextXAlignment = Enum.TextXAlignment.Left
langHintLbl.TextColor3 = C.muted
langHintLbl.ZIndex = 45
langHintLbl.Parent = langCard
applyTextFit(langHintLbl, 8, 11, true)

local optionsSectionLbl = makeSectionLabel(3, "OptionsSectionLabel")

-- Список реально работающих переключателей (0 фейковых опций!)
local TOGGLE_SPECS = {
	{ Key = "SfxEnabled",      Attr = "Setting_SfxEnabled",      TitleKey = "settings.sfx.title",      DescKey = "settings.sfx.desc",      Order = 4 },
	{ Key = "MusicEnabled",    Attr = "Setting_MusicEnabled",    TitleKey = "settings.music.title",    DescKey = "settings.music.desc",    Order = 5 },
	{ Key = "SnowEnabled",     Attr = "Setting_SnowEnabled",     TitleKey = "settings.snow.title",     DescKey = "settings.snow.desc",     Order = 6 },
	{ Key = "GarlandsEnabled", Attr = "Setting_GarlandsEnabled", TitleKey = "settings.garlands.title", DescKey = "settings.garlands.desc", Order = 7 },
	{ Key = "VfxEnabled",      Attr = "Setting_VfxEnabled",      TitleKey = "settings.vfx.title",      DescKey = "settings.vfx.desc",      Order = 8 },
}

local toggleWidgets = {}
local statusLbl

local function showStatus(text, color)
	if not statusLbl then return end
	statusLbl.Text = text
	statusLbl.TextColor3 = color or C.muted
end

--[[ Сохранение в профиль: UI уже оптимистично применён вызывающим кодом.
	Пробуем отправить до 3 раз (сервер дополнительно защищает очередь
	DataStore сам). Если все попытки не дошли — вызываем onFail (откат
	атрибута и визуала) и показываем короткий тост об ошибке. ]]
local function persistSetting(key, value, onFail)
	if not SettingsRemote then
		showStatus(tr("settings.toast_local", "Applied for this session (DataStore unavailable)"), C.gold)
		return
	end
	task.spawn(function()
		for attempt = 1, 3 do
			local ok, res = pcall(function()
				return SettingsRemote:InvokeServer("Set", key, value)
			end)
			if ok and typeof(res) == "table" and res.Success then
				if res.DataStoreAvailable then
					showStatus(tr("settings.toast_saved", "Settings saved"), C.green)
				else
					showStatus(tr("settings.toast_local", "Applied for this session (DataStore unavailable)"), C.gold)
				end
				return
			end
			if attempt < 3 then task.wait(0.4 * attempt) end
		end
		if onFail then pcall(onFail) end
		showStatus(tr("settings.toast_error", "Couldn't save setting — reverted"), Color3.fromRGB(255, 128, 128))
	end)
end

local function updateToggleVisual(widget, enabled, instant)
	local trackColor = enabled and C.greenDark or C.offBg
	local strokeColor = enabled and C.green or C.strokeDim
	local knobPos = enabled and UDim2.new(1, -21, 0.5, 0) or UDim2.new(0, 3, 0.5, 0)
	local knobColor = enabled and C.green or C.offKnob
	widget.StateLbl.Text = enabled and tr("settings.on", "ON") or tr("settings.off", "OFF")
	widget.StateLbl.TextColor3 = enabled and C.green or C.muted

	if instant then
		widget.Switch.BackgroundColor3 = trackColor
		widget.SwitchStroke.Color = strokeColor
		widget.Knob.Position = knobPos
		widget.Knob.BackgroundColor3 = knobColor
	else
		local ti = TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		playTween("sw_" .. widget.Spec.Key, widget.Switch, ti, { BackgroundColor3 = trackColor })
		playTween("ss_" .. widget.Spec.Key, widget.SwitchStroke, ti, { Color = strokeColor })
		playTween("kn_" .. widget.Spec.Key, widget.Knob, ti, { Position = knobPos, BackgroundColor3 = knobColor })
	end
end

for _, spec in ipairs(TOGGLE_SPECS) do
	local row = Instance.new("Frame")
	row.Name = "SettingRow_" .. spec.Key
	row.Size = UDim2.new(1, 0, 0, 62)
	row.BackgroundColor3 = C.card
	row.BackgroundTransparency = 0.25
	row.BorderSizePixel = 0
	row.LayoutOrder = spec.Order
	row.ZIndex = 44
	row.Parent = body
	addCorner(row, 12)
	addStroke(row, C.strokeDim, 1.15, 0.38)

	local tLbl = Instance.new("TextLabel")
	tLbl.Position = UDim2.new(0, 14, 0, 8)
	tLbl.Size = UDim2.new(1, -118, 0, 22)
	tLbl.BackgroundTransparency = 1
	tLbl.Font = FONT_MAIN
	tLbl.TextXAlignment = Enum.TextXAlignment.Left
	tLbl.TextColor3 = C.text
	tLbl.ZIndex = 45
	tLbl.Parent = row
	applyTextOutline(tLbl, Color3.fromRGB(6, 12, 24), 1.1, 0.35)
	applyTextFit(tLbl, 10, 14, false)

	local dLbl = Instance.new("TextLabel")
	dLbl.Position = UDim2.new(0, 14, 0, 31)
	dLbl.Size = UDim2.new(1, -118, 0, 24)
	dLbl.BackgroundTransparency = 1
	dLbl.Font = FONT_SOFT
	dLbl.TextXAlignment = Enum.TextXAlignment.Left
	dLbl.TextColor3 = C.muted
	dLbl.ZIndex = 45
	dLbl.Parent = row
	applyTextFit(dLbl, 8, 11, true)

	local stateLbl = Instance.new("TextLabel")
	stateLbl.AnchorPoint = Vector2.new(1, 0.5)
	stateLbl.Position = UDim2.new(1, -64, 0.5, 0)
	stateLbl.Size = UDim2.fromOffset(44, 20)
	stateLbl.BackgroundTransparency = 1
	stateLbl.Font = FONT_MAIN
	stateLbl.TextXAlignment = Enum.TextXAlignment.Right
	stateLbl.ZIndex = 45
	stateLbl.Parent = row
	applyTextFit(stateLbl, 8, 11, false)

	local sw = Instance.new("TextButton")
	sw.Name = "Toggle_" .. spec.Key
	sw.AnchorPoint = Vector2.new(1, 0.5)
	sw.Position = UDim2.new(1, -12, 0.5, 0)
	sw.Size = UDim2.fromOffset(46, 24)
	sw.BackgroundColor3 = C.greenDark
	sw.BorderSizePixel = 0
	sw.Text = ""
	sw.AutoButtonColor = false
	sw.ZIndex = 46
	sw.Parent = row
	addCorner(sw, 12)
	local swStroke = addStroke(sw, C.green, 1.3, 0.25)

	local knob = Instance.new("Frame")
	knob.AnchorPoint = Vector2.new(0, 0.5)
	knob.Position = UDim2.new(1, -21, 0.5, 0)
	knob.Size = UDim2.fromOffset(18, 18)
	knob.BackgroundColor3 = C.green
	knob.BorderSizePixel = 0
	knob.Active = false
	knob.ZIndex = 47
	knob.Parent = sw
	addCorner(knob, 9)

	local widget = {
		Spec = spec,
		TitleLbl = tLbl,
		DescLbl = dLbl,
		StateLbl = stateLbl,
		Switch = sw,
		SwitchStroke = swStroke,
		Knob = knob,
	}
	table.insert(toggleWidgets, widget)

	sw.Activated:Connect(function()
		local prevVal = (player:GetAttribute(spec.Attr) ~= false)
		local nextVal = not prevVal
		player:SetAttribute(spec.Attr, nextVal)
		updateToggleVisual(widget, nextVal, false)
		persistSetting(spec.Key, nextVal, function()
			player:SetAttribute(spec.Attr, prevVal)
			updateToggleVisual(widget, prevVal, false)
		end)
	end)
end

-- Нижняя строка статуса
local footer = Instance.new("Frame")
footer.Position = UDim2.new(0, 0, 1, -38)
footer.Size = UDim2.new(1, 0, 0, 38)
footer.BackgroundColor3 = Color3.fromRGB(16, 28, 46)
footer.BackgroundTransparency = 0.35
footer.BorderSizePixel = 0
footer.ZIndex = 43
footer.Parent = modal
addCorner(footer, 18)

local footerCover = Instance.new("Frame")
footerCover.Position = UDim2.new(0, 0, 0, 0)
footerCover.Size = UDim2.new(1, 0, 0, 16)
footerCover.BackgroundColor3 = Color3.fromRGB(16, 28, 46)
footerCover.BackgroundTransparency = 0.35
footerCover.BorderSizePixel = 0
footerCover.ZIndex = 43
footerCover.Parent = footer

statusLbl = Instance.new("TextLabel")
statusLbl.Position = UDim2.new(0, 16, 0, 6)
statusLbl.Size = UDim2.new(1, -32, 1, -12)
statusLbl.BackgroundTransparency = 1
statusLbl.Font = FONT_SOFT
statusLbl.TextColor3 = C.muted
statusLbl.Text = ""
statusLbl.ZIndex = 44
statusLbl.Parent = footer
applyTextFit(statusLbl, 9, 12, false)

-- Локализация мировых досок лидербордов (Workspace.WeeklyLeaderboards) на стороне ЭТОГО клиента
local lbConns = {}
local lbFolderConn = nil

local function formatLbTime(lang, totalSeconds)
	local clean = math.max(0, math.floor(tonumber(totalSeconds) or 0))
	local h = math.floor(clean / 3600)
	local m = math.floor((clean % 3600) / 60)
	local fmt = (LocalizationConfig and LocalizationConfig.GetText(lang, "lb.time_fmt", "%dh %02dm")) or "%dh %02dm"
	return string.format(fmt, h, m)
end

local function localizeLeaderboardRow(boardKey, row, lang)
	if not row or not row:IsA("Frame") then return end
	local labels = LocalizationConfig and LocalizationConfig.GetBoardLabels(lang, boardKey)
	if not labels then return end

	for _, child in ipairs(row:GetChildren()) do
		if child:IsA("TextLabel") then
			local text = tostring(child.Text or "")
			if child.TextXAlignment == Enum.TextXAlignment.Left then
				local idMatch = string.match(text, "Игрок%s+(%d+)")
					or string.match(text, "Player%s+(%d+)")
					or string.match(text, "Гравець%s+(%d+)")
				if idMatch then
					child:SetAttribute("_LocManaged", true)
					local localized = string.format(labels.PlayerFallback, idMatch)
					local updated = text
					updated = updated:gsub("Игрок%s+" .. idMatch, localized)
					updated = updated:gsub("Player%s+" .. idMatch, localized)
					updated = updated:gsub("Гравець%s+" .. idMatch, localized)
					child.Text = updated
				end
			elseif boardKey == "Time" and child.TextXAlignment == Enum.TextXAlignment.Right then
				local h, m = string.match(text, "(%d+)год%s*(%d+)хв")
				if not h then h, m = string.match(text, "(%d+)ч%s*(%d+)м") end
				if not h then h, m = string.match(text, "(%d+)h%s*(%d+)m") end
				if h and m then
					child:SetAttribute("_LocManaged", true)
					child.Text = formatLbTime(lang, tonumber(h) * 3600 + tonumber(m) * 60)
				end
			end
		end
	end
end

local function applyLeaderboardLocalization()
	if not LocalizationConfig then return end
	local folder = Workspace:FindFirstChild("WeeklyLeaderboards")
	if not folder then return end
	local lang = currentLang()

	for _, part in ipairs(folder:GetChildren()) do
		local boardKey = string.match(part.Name, "^Board_(.+)$")
		if boardKey then
			local sGui = part:FindFirstChild("LeaderboardGui")
			local root = sGui and sGui:FindFirstChildOfClass("Frame")
			if root then
				local labels = LocalizationConfig.GetBoardLabels(lang, boardKey)
				for _, child in ipairs(root:GetChildren()) do
					if child:IsA("TextLabel") then
						if child.Position.Y.Offset <= 20 then
							child:SetAttribute("_LocManaged", true)
							child.Text = labels.Title
						elseif child.Position.Y.Offset >= 70 then
							child:SetAttribute("_LocManaged", true)
							child.Text = labels.Subtitle
						end
					end
				end
				local rows = root:FindFirstChild("Rows")
				if rows then
					for _, row in ipairs(rows:GetChildren()) do
						localizeLeaderboardRow(boardKey, row, lang)
					end
				end
			end
		end
	end
end

local function hookLeaderboardFolder(folder)
	for _, conn in ipairs(lbConns) do
		pcall(function() conn:Disconnect() end)
	end
	table.clear(lbConns)
	if not folder then return end

	local function bindBoardPart(part)
		local boardKey = string.match(part.Name, "^Board_(.+)$")
		if not boardKey then return end
		local sGui = part:WaitForChild("LeaderboardGui", 5)
		local root = sGui and sGui:FindFirstChildOfClass("Frame")
		local rows = root and root:WaitForChild("Rows", 5)
		if rows then
			table.insert(lbConns, rows.ChildAdded:Connect(function(child)
				task.defer(localizeLeaderboardRow, boardKey, child, currentLang())
			end))
		end
	end

	for _, child in ipairs(folder:GetChildren()) do
		task.spawn(bindBoardPart, child)
	end
	table.insert(lbConns, folder.ChildAdded:Connect(function(child)
		task.spawn(bindBoardPart, child)
		task.defer(applyLeaderboardLocalization)
	end))
	applyLeaderboardLocalization()
end

do
	local existingLb = Workspace:FindFirstChild("WeeklyLeaderboards")
	if existingLb then
		hookLeaderboardFolder(existingLb)
	end
	lbFolderConn = Workspace.ChildAdded:Connect(function(child)
		if child.Name == "WeeklyLeaderboards" then
			hookLeaderboardFolder(child)
		end
	end)
end

-- =========================================================================
-- ГЛОБАЛЬНЫЙ АВТО-ЛОКАЛИЗАТОР (RU / UK / EN) ДЛЯ ВСЕГО ПРОЕКТА
-- Покрывает PlayerGui (TextLabel, TextButton, TextBox.PlaceholderText),
-- Workspace (BillboardGui, SurfaceGui, ProximityPrompt.ActionText/ObjectText).
-- Хранит исходную строку в weak-таблицах (без утечек и двойного перевода)
-- и мгновенно перерисовывает активные и скрытые экраны при смене языка.
-- =========================================================================
local WEAK_MT = { __mode = "k" }
local baseText = setmetatable({}, WEAK_MT)
local basePlaceholder = setmetatable({}, WEAK_MT)
local baseAction = setmetatable({}, WEAK_MT)
local baseObject = setmetatable({}, WEAK_MT)
-- Защита от гонки SignalBehavior = Deferred: запоминаем последнюю записанную нами строку на каждом объекте
local lastWritten = {
	Text = setmetatable({}, WEAK_MT),
	PlaceholderText = setmetatable({}, WEAK_MT),
	ActionText = setmetatable({}, WEAK_MT),
	ObjectText = setmetatable({}, WEAK_MT),
}
local hookedObj = setmetatable({}, WEAK_MT)
local trackedObjs = setmetatable({}, WEAK_MT)
local autoConns = {}

local function isSkippedTree(inst)
	local cur = inst
	while cur and cur ~= game do
		if cur:GetAttribute("_LocSkipTree") == true or cur:GetAttribute("_LocManaged") == true then
			return true
		end
		cur = cur.Parent
	end
	return false
end

local function isInWorldGui(inst)
	local cur = inst.Parent
	while cur and cur ~= Workspace and cur ~= game do
		if cur:IsA("BillboardGui") or cur:IsA("SurfaceGui") then
			return true
		end
		cur = cur.Parent
	end
	return false
end

local cleaned = false

local function applyTranslatedProp(inst, prop, rawVal)
	if cleaned then return end
	if not LocalizationConfig or not LocalizationConfig.TranslateAny then return end
	if typeof(rawVal) ~= "string" or rawVal == "" then return end
	if inst:GetAttribute("_LocManaged") == true then return end
	local target = LocalizationConfig.TranslateAny(currentLang(), rawVal)
	local lw = lastWritten[prop]
	if lw then
		lw[inst] = target
	end
	if inst[prop] ~= target then
		pcall(function()
			inst[prop] = target
		end)
	end
end

local function trackObject(inst, fromWorkspace)
	if cleaned or not inst or not inst.Parent then return end
	if hookedObj[inst] then return end
	if isSkippedTree(inst) then return end

	if inst:IsA("TextLabel") or inst:IsA("TextButton") then
		if fromWorkspace and not isInWorldGui(inst) then return end
		hookedObj[inst] = true
		trackedObjs[inst] = "Text"
		baseText[inst] = inst.Text
		applyTranslatedProp(inst, "Text", baseText[inst])
		inst:GetPropertyChangedSignal("Text"):Connect(function()
			if cleaned or isSkippedTree(inst) then return end
			local curVal = inst.Text
			-- Игнорируем собственную запись (работает даже при SignalBehavior = Deferred!)
			if curVal == lastWritten.Text[inst] then return end
			baseText[inst] = curVal
			applyTranslatedProp(inst, "Text", curVal)
		end)
	elseif inst:IsA("TextBox") then
		if fromWorkspace and not isInWorldGui(inst) then return end
		-- Переводим ТОЛЬКО PlaceholderText, никогда не ломая ввод пользователя в .Text!
		hookedObj[inst] = true
		trackedObjs[inst] = "Placeholder"
		basePlaceholder[inst] = inst.PlaceholderText
		applyTranslatedProp(inst, "PlaceholderText", basePlaceholder[inst])
		inst:GetPropertyChangedSignal("PlaceholderText"):Connect(function()
			if cleaned or isSkippedTree(inst) then return end
			local curVal = inst.PlaceholderText
			if curVal == lastWritten.PlaceholderText[inst] then return end
			basePlaceholder[inst] = curVal
			applyTranslatedProp(inst, "PlaceholderText", curVal)
		end)
	elseif inst:IsA("ProximityPrompt") then
		hookedObj[inst] = true
		trackedObjs[inst] = "Prompt"
		baseAction[inst] = inst.ActionText
		baseObject[inst] = inst.ObjectText
		applyTranslatedProp(inst, "ActionText", baseAction[inst])
		applyTranslatedProp(inst, "ObjectText", baseObject[inst])
		inst:GetPropertyChangedSignal("ActionText"):Connect(function()
			if cleaned or isSkippedTree(inst) then return end
			local curVal = inst.ActionText
			if curVal == lastWritten.ActionText[inst] then return end
			baseAction[inst] = curVal
			applyTranslatedProp(inst, "ActionText", curVal)
		end)
		inst:GetPropertyChangedSignal("ObjectText"):Connect(function()
			if cleaned or isSkippedTree(inst) then return end
			local curVal = inst.ObjectText
			if curVal == lastWritten.ObjectText[inst] then return end
			baseObject[inst] = curVal
			applyTranslatedProp(inst, "ObjectText", curVal)
		end)
	end
end

local function reapplyAllTrackedObjects()
	for inst, kind in pairs(trackedObjs) do
		if inst and inst.Parent and not isSkippedTree(inst) then
			if kind == "Text" then
				applyTranslatedProp(inst, "Text", baseText[inst])
			elseif kind == "Placeholder" then
				applyTranslatedProp(inst, "PlaceholderText", basePlaceholder[inst])
			elseif kind == "Prompt" then
				applyTranslatedProp(inst, "ActionText", baseAction[inst])
				applyTranslatedProp(inst, "ObjectText", baseObject[inst])
			end
		end
	end
end

-- Обновление всех текстов окна настроек и всей игры
local function applySettingsLocalization()
	local lang = currentLang()
	gearTip.Text = tr("settings.gear_tooltip", "Settings")
	titleLbl.Text = tr("settings.title", "SETTINGS")
	subtitleLbl.Text = tr("settings.subtitle", "Language & Performance")
	langSectionLbl.Text = tr("settings.lang_section", "LANGUAGE")
	optionsSectionLbl.Text = tr("settings.options_section", "AUDIO & VISUALS")
	langHintLbl.Text = tr("settings.lang_hint", "Updates the entire game instantly and saves to your profile.")

	ruBtn.Text = "RU • " .. tr("settings.lang_ru", "Русский")
	ukBtn.Text = "UK • " .. tr("settings.lang_uk", "Українська")
	enBtn.Text = "EN • " .. tr("settings.lang_en", "English")

	local langStyles = {
		{ btn = ruBtn, stroke = ruStroke, active = (lang == "ru"), accent = Color3.fromRGB(110, 212, 255) },
		{ btn = ukBtn, stroke = ukStroke, active = (lang == "uk"), accent = C.gold },
		{ btn = enBtn, stroke = enStroke, active = (lang == "en"), accent = Color3.fromRGB(120, 240, 178) },
	}
	for _, st in ipairs(langStyles) do
		st.btn.BackgroundColor3 = st.active and Color3.fromRGB(22, 92, 134) or C.offBg
		st.btn.BackgroundTransparency = st.active and 0.05 or 0.30
		st.stroke.Color = st.active and st.accent or C.strokeDim
		st.stroke.Thickness = st.active and 2.0 or 1.4
		st.stroke.Transparency = st.active and 0.02 or 0.45
		st.btn.TextColor3 = st.active and Color3.new(1, 1, 1) or C.muted
	end

	for _, widget in ipairs(toggleWidgets) do
		widget.TitleLbl.Text = tr(widget.Spec.TitleKey, widget.Spec.Key)
		widget.DescLbl.Text = tr(widget.Spec.DescKey, "")
		updateToggleVisual(widget, player:GetAttribute(widget.Spec.Attr) ~= false, true)
	end

	applyLeaderboardLocalization()
	reapplyAllTrackedObjects()
end

local function selectLanguage(code, toastColor)
	if currentLang() == code then return end
	local prevLang = currentLang()
	player:SetAttribute("Setting_Language", code)
	applySettingsLocalization()
	showStatus(tr("settings.toast_lang", "Language updated"), toastColor)
	persistSetting("Language", code, function()
		player:SetAttribute("Setting_Language", prevLang)
		applySettingsLocalization()
	end)
end

ruBtn.Activated:Connect(function() selectLanguage("ru", Color3.fromRGB(110, 212, 255)) end)
ukBtn.Activated:Connect(function() selectLanguage("uk", C.gold) end)
enBtn.Activated:Connect(function() selectLanguage("en", Color3.fromRGB(120, 240, 178)) end)

-- Инициализация глобального перехвата PlayerGui и Workspace
task.defer(function()
	for _, desc in ipairs(playerGui:GetDescendants()) do
		trackObject(desc, false)
	end
	for _, desc in ipairs(Workspace:GetDescendants()) do
		if desc:IsA("ProximityPrompt") or desc:IsA("TextLabel") or desc:IsA("TextButton") or desc:IsA("TextBox") then
			trackObject(desc, true)
		end
	end
	table.insert(autoConns, playerGui.DescendantAdded:Connect(function(desc)
		if desc:IsA("TextLabel") or desc:IsA("TextButton") or desc:IsA("TextBox") then
			trackObject(desc, false)
		end
	end))
	table.insert(autoConns, Workspace.DescendantAdded:Connect(function(desc)
		if desc:IsA("BillboardGui") or desc:IsA("SurfaceGui") then
			for _, sub in ipairs(desc:GetDescendants()) do
				if sub:IsA("TextLabel") or sub:IsA("TextButton") or sub:IsA("TextBox") then
					trackObject(sub, true)
				end
			end
		elseif desc:IsA("ProximityPrompt") or desc:IsA("TextLabel") or desc:IsA("TextButton") or desc:IsA("TextBox") then
			trackObject(desc, true)
		end
	end))
end)

-- Открытие / закрытие окна настроек (только по шестерёнке или кнопке «×»)
local isOpen = false
local function setOpen(state)
	isOpen = (state == true)
	modal.Visible = isOpen
	if isOpen and MobileUI.IsMobile() then MobileUI.FitTexts(modal) end -- [MOBILE] только Phone/Tablet
	gui.DisplayOrder = isOpen and 145 or 45
	if isOpen then
		gearTip.Visible = false
		applySettingsLocalization()
	end
end

gearBtn.Activated:Connect(function()
	setOpen(not isOpen)
end)
closeBtn.Activated:Connect(function()
	setOpen(false)
end)

-- Esc закрывает тем же единым setOpen (без дублей логики)
local escConn = UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if gameProcessed or not isOpen then return end
	if input.KeyCode == Enum.KeyCode.Escape then
		setOpen(false)
	end
end)

-- Адаптация размера шестерёнки под телефоны и десктопы
local camConn = nil
local function updateResponsive()
	local cam = Workspace.CurrentCamera
	local vp = (cam and cam.ViewportSize) or Vector2.new(1280, 720)
	local compact = (vp.X < 650 or vp.Y < 500)
	local sz = compact and 42 or 48
	gearBtn.Size = UDim2.fromOffset(sz, sz)
	cornerPad.PaddingTop = UDim.new(0, compact and 8 or 10)
	cornerPad.PaddingRight = UDim.new(0, compact and 10 or 24)
	gearIconScale.Scale = compact and 0.85 or 1.0
end
updateResponsive()
if Workspace.CurrentCamera then
	camConn = Workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(updateResponsive)
end

-- Подписка на изменение атрибутов (например, когда сервер загрузил сохранённые настройки)
local attrConns = {}
table.insert(attrConns, player:GetAttributeChangedSignal("Setting_Language"):Connect(applySettingsLocalization))
for _, spec in ipairs(TOGGLE_SPECS) do
	table.insert(attrConns, player:GetAttributeChangedSignal(spec.Attr):Connect(function()
		for _, widget in ipairs(toggleWidgets) do
			if widget.Spec.Attr == spec.Attr then
				updateToggleVisual(widget, player:GetAttribute(spec.Attr) ~= false, false)
			end
		end
	end))
end

--[[ Глобальное отключение частиц по тумблеру VFX (Setting_VfxEnabled):
	запоминаем исходное Enabled каждого ParticleEmitter в мире и PlayerGui,
	гасим их все, пока VFX выключен; при включении возвращаем как было.
	Новые эмиттеры при выключенном VFX гасятся сразу. Перелив кнопки
	Батл-Пасса по тому же атрибуту глушит сам BattlePassClient. ]]
local vfxEmitterPrev = setmetatable({}, { __mode = "k" })
local function vfxApplyEmitters(enabled)
	local function sweep(root)
		for _, d in ipairs(root:GetDescendants()) do
			if d:IsA("ParticleEmitter") then
				if enabled then
					if vfxEmitterPrev[d] ~= nil then
						local prev = vfxEmitterPrev[d]
						vfxEmitterPrev[d] = nil
						pcall(function() d.Enabled = prev end)
					end
				else
					if vfxEmitterPrev[d] == nil then
						vfxEmitterPrev[d] = d.Enabled
					end
					pcall(function() d.Enabled = false end)
				end
			end
		end
	end
	pcall(sweep, Workspace)
	pcall(sweep, playerGui)
end
table.insert(attrConns, player:GetAttributeChangedSignal("Setting_VfxEnabled"):Connect(function()
	vfxApplyEmitters(player:GetAttribute("Setting_VfxEnabled") ~= false)
end))
table.insert(attrConns, Workspace.DescendantAdded:Connect(function(d)
	if d:IsA("ParticleEmitter") and player:GetAttribute("Setting_VfxEnabled") == false then
		if vfxEmitterPrev[d] == nil then
			vfxEmitterPrev[d] = d.Enabled
		end
		pcall(function() d.Enabled = false end)
	end
end))
if player:GetAttribute("Setting_VfxEnabled") == false then
	vfxApplyEmitters(false)
end

-- Очистка всех подключений и твинов при уничтожении UI
local function cleanup()
	if cleaned then return end
	cleaned = true
	for k, tw in pairs(activeTweens) do
		pcall(function() tw:Cancel() end)
		activeTweens[k] = nil
	end
	if camConn then camConn:Disconnect(); camConn = nil end
	if escConn then escConn:Disconnect(); escConn = nil end
	if lbFolderConn then lbFolderConn:Disconnect(); lbFolderConn = nil end
	for _, conn in ipairs(lbConns) do
		pcall(function() conn:Disconnect() end)
	end
	table.clear(lbConns)
	for _, conn in ipairs(attrConns) do
		pcall(function() conn:Disconnect() end)
	end
	table.clear(attrConns)
	for _, conn in ipairs(autoConns) do
		pcall(function() conn:Disconnect() end)
	end
	table.clear(autoConns)
end

gui.Destroying:Connect(cleanup)
gui.AncestryChanged:Connect(function(_, parent)
	if not parent then cleanup() end
end)

applySettingsLocalization()
-- @AI-END
