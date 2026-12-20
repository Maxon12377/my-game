--[[
	BattlePassClient.server.luau (StarterPlayer > StarterPlayerScripts > LocalScript)
	Новогодний UI окна «НОВОГОДНИЙ БАТЛ-ПАСС» (30 уровней) с полным UI-атласом 124429212853954:
	- Единый зимний стиль: Color3.fromRGB(14, 24, 38), BackgroundTransparency = 0.18, UICorner, UIStroke
	- Бесплатная ветка: ледяной голубой (#67E8F9) + IceCardFrame
	- Платная ветка (Про-Пасс): новогоднее золото (#FBBF24) + GoldCardFrame / LockedIceCard с замками
	- Звёздочки: янтарно-золотой (#FDE047) + StarCoin / DoubleStars
	- Кнопки: GreenGiftButton («Забрать» / «Забрать всё»), GoldWingButton («Купить ПРО-ПАСС»)
	- Эффекты: CyanGlowRing / GoldGlowRing, GoldBurst, WarmFlare, FourPointStars, IceCornerTL/BR
]]

local Debris = game:GetService("Debris")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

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


local BattlePassConfig = require(ReplicatedStorage:WaitForChild("BattlePassConfig"))
local LocalizationConfig
do
	local lmod = ReplicatedStorage:FindFirstChild("LocalizationConfig")
	if lmod and lmod:IsA("ModuleScript") then
		local ok, res = pcall(require, lmod)
		if ok and typeof(res) == "table" then
			LocalizationConfig = res
		end
	end
end

local function currentLang()
	local raw = player:GetAttribute("Setting_Language")
	if LocalizationConfig and LocalizationConfig.Normalize then
		if raw ~= nil then
			return LocalizationConfig.Normalize(raw)
		end
		return LocalizationConfig.DetectDefaultLanguage()
	end
	local p2 = string.sub(string.lower(tostring(raw or "")), 1, 2)
	if p2 == "uk" or p2 == "ua" then return "uk" end
	if p2 == "en" then return "en" end
	return "ru"
end

local function tr(key, fallback, ...)
	if LocalizationConfig and LocalizationConfig.GetText then
		return LocalizationConfig.GetText(currentLang(), key, fallback, ...)
	end
	local argc = select("#", ...)
	if argc > 0 then
		local ok, formatted = pcall(string.format, fallback or key, ...)
		if ok then return formatted end
	end
	return fallback or key
end

local function trQuest(kind, id, field, fallback)
	if LocalizationConfig and LocalizationConfig.GetQuestText then
		return LocalizationConfig.GetQuestText(currentLang(), kind, id, field, fallback)
	end
	return fallback or ""
end

local function trReward(text)
	if LocalizationConfig and LocalizationConfig.TranslateRewardText then
		return LocalizationConfig.TranslateRewardText(currentLang(), text)
	end
	return tostring(text or "")
end

local function trToast(msg)
	if LocalizationConfig and LocalizationConfig.TranslateToast then
		return LocalizationConfig.TranslateToast(currentLang(), msg)
	end
	return tostring(msg or "")
end

local BattlePassAtlasConfig
do
	local mod = ReplicatedStorage:FindFirstChild("BattlePassAtlasConfig")
	if mod and mod:IsA("ModuleScript") then
		local ok, res = pcall(require, mod)
		if ok and typeof(res) == "table" then
			BattlePassAtlasConfig = res
		end
	end
end
local HAS_ATLAS = (BattlePassAtlasConfig ~= nil and BattlePassAtlasConfig.IsValid())
local PRO_PRICE_ROBUX = tonumber(BattlePassConfig.BATTLE_PASS_PRICE_ROBUX) or 300

local function pluralLevels(n)
	if LocalizationConfig and LocalizationConfig.PluralLevels then
		return LocalizationConfig.PluralLevels(currentLang(), n)
	end
	local a = math.abs(math.floor(tonumber(n) or 0))
	return (a == 1) and "level" or "levels"
end

local BattlePassRequest = ReplicatedStorage:WaitForChild("BattlePassRequest", 20)
local BattlePassEvent = ReplicatedStorage:WaitForChild("BattlePassEvent", 20)
if not BattlePassRequest or not BattlePassEvent then
	warn("[BattlePassClient] Remotes missing; UI disabled.")
	return
end

local oldGui = playerGui:FindFirstChild("BattlePassGui")
if oldGui then oldGui:Destroy() end

local C = {
	panel = Color3.fromRGB(14, 24, 38),
	card = Color3.fromRGB(18, 32, 50),
	cardDark = Color3.fromRGB(11, 20, 33),
	free = Color3.fromRGB(103, 232, 249),     -- #67E8F9
	paid = Color3.fromRGB(251, 191, 36),      -- #FBBF24
	star = Color3.fromRGB(253, 224, 71),      -- #FDE047
	green = Color3.fromRGB(74, 222, 128),
	red = Color3.fromRGB(220, 56, 68),
	text = Color3.fromRGB(244, 249, 255),
	muted = Color3.fromRGB(162, 184, 210),
	stroke = Color3.fromRGB(92, 162, 206),
}

local function addCorner(inst, r)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, r)
	c.Parent = inst
	return c
end

local FONT_MAIN = Enum.Font.GothamBold   -- заголовки, цифры, кнопки, бейджи (чёткая кириллица без мыла)
local FONT_SOFT = Enum.Font.GothamMedium -- описания, подписи и таймеры (аккуратная иерархия)

local function addStroke(inst, col, thick, trans)
	local s = Instance.new("UIStroke")
	s.Color = col
	s.Thickness = thick or 1
	s.Transparency = trans or 0.25
	s.Parent = inst
	return s
end

-- Сглаженная контурная обводка именно вокруг букв (без конфликта со старым TextStroke)
local function applyTextOutline(inst, col, thick, trans)
	inst.TextStrokeTransparency = 1
	local s = Instance.new("UIStroke")
	s.Name = "TextOutline"
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	s.LineJoinMode = Enum.LineJoinMode.Round
	s.Color = col or Color3.fromRGB(6, 12, 22)
	s.Thickness = thick or 1.6
	s.Transparency = trans or 0.28
	s.Parent = inst
	return s
end

-- Адаптивный размер текста с жёсткими границами Min/Max (никогда не режется и не вылезает)
local function applyTextFit(inst, minSize, maxSize, wrapped)
	inst.TextScaled = true
	if wrapped ~= nil then
		inst.TextWrapped = wrapped
	end
	local c = Instance.new("UITextSizeConstraint")
	c.MinTextSize = minSize or 8
	c.MaxTextSize = maxSize or 14
	c.Parent = inst
	return c
end

local function atlasImg(parent, key, props)
	if not HAS_ATLAS then return nil end
	return BattlePassAtlasConfig.CreateImage(parent, key, props)
end

local gui = Instance.new("ScreenGui")
gui:SetAttribute("_LocSkipTree", true)
gui.Name = "BattlePassGui"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.DisplayOrder = 65
gui.Parent = playerGui
MobileUI.ApplySafeInsets(gui) -- [MOBILE] только Phone/Tablet

-- Лёгкий праздничный эффект вспышки из атласа (автоочистка Debris)
local function spawnAtlasBurst(parent, anchorPos, isGold)
	if not HAS_ATLAS or not parent then return end
	local fx = atlasImg(parent, isGold and "GoldBurst" or "WarmFlare", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = anchorPos,
		Size = UDim2.fromOffset(36, 36),
		ImageTransparency = 0.08,
		ZIndex = 135,
	})
	if fx then
		TweenService:Create(fx, TweenInfo.new(0.55, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Size = UDim2.fromOffset(170, 170),
			Rotation = 42,
			ImageTransparency = 1,
		}):Play()
		Debris:AddItem(fx, 0.65)
	end
	local sp = atlasImg(parent, "FourPointStars", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = anchorPos,
		Size = UDim2.fromOffset(64, 58),
		ImageTransparency = 0.05,
		ZIndex = 136,
	})
	if sp then
		TweenService:Create(sp, TweenInfo.new(0.7, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
			Size = UDim2.fromOffset(146, 132),
			ImageTransparency = 1,
		}):Play()
		Debris:AddItem(sp, 0.8)
	end
end

-- =========================================================================
-- ГОРИЗОНТАЛЬНАЯ ПЛАШКА БЫСТРОГО ДОСТУПА (СЛЕВА, НАД ОКНОМ ДЕНЕГ/УДАЧИ)
-- Вынесена в отдельный ScreenGui с DisplayOrder = 34, чтобы не перекрывать модальные окна.
-- =========================================================================
local oldHudGui = playerGui:FindFirstChild("BattlePassHudButtonGui")
if oldHudGui then oldHudGui:Destroy() end
local hudBtnGui = Instance.new("ScreenGui")
MobileUI.ApplySafeInsets(hudBtnGui) -- [MOBILE] только Phone/Tablet
hudBtnGui:SetAttribute("_LocSkipTree", true)
hudBtnGui.Name = "BattlePassHudButtonGui"
hudBtnGui.ResetOnSpawn = false
hudBtnGui.IgnoreGuiInset = true
hudBtnGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
hudBtnGui.DisplayOrder = 34
hudBtnGui.Parent = playerGui

local quickBtn = Instance.new("TextButton")
quickBtn.Name = "BattlePassQuickButton"
quickBtn.AnchorPoint = Vector2.new(0, 1)
quickBtn.Size = UDim2.fromOffset(244, 48)
quickBtn.Position = UDim2.new(0, 18, 1, -242)
quickBtn.BackgroundColor3 = Color3.new(1, 1, 1)
quickBtn.BackgroundTransparency = 0.32 -- полупрозрачное RGB-стекло (эффективно ~0.32–0.38 с учётом qGrad.Transparency)
quickBtn.BorderSizePixel = 0
quickBtn.Text = ""
quickBtn.AutoButtonColor = false
quickBtn.ClipsDescendants = false
quickBtn.ZIndex = 20
quickBtn.Parent = hudBtnGui
local qCorner = addCorner(quickBtn, 24)

-- Полный 7-цветный радужный спектр (красный → оранжевый → жёлтый → зелёный → голубой → синий → фиолетовый → красный)
local RAINBOW_STOPS = {
	{ t = 0.00, h = 0.00 },  -- красный
	{ t = 0.14, h = 0.075 }, -- оранжевый
	{ t = 0.28, h = 0.155 }, -- жёлтый
	{ t = 0.44, h = 0.33 },  -- зелёный
	{ t = 0.60, h = 0.50 },  -- голубой
	{ t = 0.74, h = 0.65 },  -- синий
	{ t = 0.88, h = 0.80 },  -- фиолетовый
	{ t = 1.00, h = 0.96 },  -- плавный переход обратно в красный
}

local function buildRainbowSequence(phase, sat, val)
	local keypoints = table.create(#RAINBOW_STOPS)
	for i, stop in ipairs(RAINBOW_STOPS) do
		local h = (stop.h + phase) % 1
		keypoints[i] = ColorSequenceKeypoint.new(stop.t, Color3.fromHSV(h, sat, val))
	end
	return ColorSequence.new(keypoints)
end

-- Мягкое внешнее RGB-свечение вынесено на отдельный прозрачный слой (чтобы оба UIStroke не конфликтовали)
local qGlowFrame = Instance.new("Frame")
qGlowFrame.Name = "GlowFrame"
qGlowFrame.AnchorPoint = Vector2.new(0.5, 0.5)
qGlowFrame.Position = UDim2.fromScale(0.5, 0.5)
qGlowFrame.Size = UDim2.new(1, 2, 1, 2)
qGlowFrame.BackgroundTransparency = 1
qGlowFrame.Active = false
qGlowFrame.ZIndex = 19
qGlowFrame.Parent = quickBtn
local qGlowCorner = addCorner(qGlowFrame, 25)
local qGlow = addStroke(qGlowFrame, Color3.new(1, 1, 1), 3.6, 0.68)
qGlow.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
local qGlowGrad = Instance.new("UIGradient")
qGlowGrad.Rotation = 16
qGlowGrad.Color = buildRainbowSequence(0.03, 0.85, 1.0)
qGlowGrad.Parent = qGlow

-- Чёткая RGB-обводка с радужным градиентом (чуть ярче фона для контура)
local qStroke = addStroke(quickBtn, Color3.new(1, 1, 1), 1.85, 0.14)
qStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
local qStrokeGrad = Instance.new("UIGradient")
qStrokeGrad.Rotation = 16
qStrokeGrad.Color = buildRainbowSequence(0.03, 0.80, 1.0)
qStrokeGrad.Transparency = NumberSequence.new({
	NumberSequenceKeypoint.new(0.0, 0.04),
	NumberSequenceKeypoint.new(0.5, 0.16),
	NumberSequenceKeypoint.new(1.0, 0.04),
})
qStrokeGrad.Parent = qStroke

-- Вся плашка кнопки: плавный полупрозрачный радужный RGB-градиент
local qGrad = Instance.new("UIGradient")
qGrad.Rotation = 16
qGrad.Color = buildRainbowSequence(0.0, 0.72, 0.84)
qGrad.Transparency = NumberSequence.new({
	NumberSequenceKeypoint.new(0.0, 0.02),
	NumberSequenceKeypoint.new(0.5, 0.08),
	NumberSequenceKeypoint.new(1.0, 0.02),
})
qGrad.Parent = quickBtn

-- Внутренний слой для глянца и мягкого перелива
local qShineClip = Instance.new("Frame")
qShineClip.Size = UDim2.fromScale(1, 1)
qShineClip.BackgroundTransparency = 1
qShineClip.ClipsDescendants = true
qShineClip.Active = false
qShineClip.ZIndex = 21
qShineClip.Parent = quickBtn
local qShineCorner = addCorner(qShineClip, 24)

-- Верхний тонкий стеклянный блик (мягко подчёркивает объём стекла)
local qGlassTop = Instance.new("Frame")
qGlassTop.Position = UDim2.new(0, 10, 0, 2)
qGlassTop.Size = UDim2.new(1, -20, 0.42, 0)
qGlassTop.BackgroundColor3 = Color3.fromRGB(245, 250, 255)
qGlassTop.BackgroundTransparency = 0.86
qGlassTop.BorderSizePixel = 0
qGlassTop.Active = false
qGlassTop.ZIndex = 21
qGlassTop.Parent = qShineClip
addCorner(qGlassTop, 18)
local qgtGrad = Instance.new("UIGradient")
qgtGrad.Rotation = 90
qgtGrad.Transparency = NumberSequence.new(0, 1)
qgtGrad.Parent = qGlassTop

-- Деликатный проходящий блик-шиммер (мягко поверх RGB, не выбеливает спектр)
local qShimmer = Instance.new("Frame")
qShimmer.Size = UDim2.fromScale(1, 1)
qShimmer.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
qShimmer.BackgroundTransparency = 0.80
qShimmer.BorderSizePixel = 0
qShimmer.Active = false
qShimmer.ZIndex = 21
qShimmer.Parent = qShineClip
local qShGrad = Instance.new("UIGradient")
qShGrad.Transparency = NumberSequence.new({
	NumberSequenceKeypoint.new(0.0, 1),
	NumberSequenceKeypoint.new(0.42, 1),
	NumberSequenceKeypoint.new(0.50, 0.45),
	NumberSequenceKeypoint.new(0.58, 1),
	NumberSequenceKeypoint.new(1.0, 1),
})
qShGrad.Offset = Vector2.new(-1, 0)
qShGrad.Parent = qShimmer
local rgbAlive = true
local activeShimmerTween = nil
task.spawn(function()
	while rgbAlive and qShimmer.Parent do
		if player:GetAttribute("Setting_VfxEnabled") ~= false then
			qShGrad.Offset = Vector2.new(-1, 0)
			local tw = TweenService:Create(qShGrad, TweenInfo.new(1.15, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), { Offset = Vector2.new(1, 0) })
			activeShimmerTween = tw
			tw:Play(); tw.Completed:Wait()
			if not rgbAlive then break end
			task.wait(4.2)
		else
			qShGrad.Offset = Vector2.new(-1, 0)
			task.wait(0.5)
		end
	end
end)

local qScale = Instance.new("UIScale")
qScale.Scale = 1
qScale.Parent = quickBtn

-- Золотистая иконка звезды слева
local qIconHalo = atlasImg(quickBtn, "GoldBurst", {
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.new(0, 26, 0.5, 0),
	Size = UDim2.fromOffset(44, 44),
	ImageTransparency = 0.52,
	ZIndex = 21,
})
local qIcon = atlasImg(quickBtn, "DoubleStars", {
	AnchorPoint = Vector2.new(0, 0.5),
	Position = UDim2.new(0, 10, 0.5, 0),
	Size = UDim2.fromOffset(32, 30),
	ZIndex = 22,
})
local qIconFallback = Instance.new("TextLabel")
qIconFallback.AnchorPoint = Vector2.new(0, 0.5)
qIconFallback.Position = UDim2.new(0, 12, 0.5, 0)
qIconFallback.Size = UDim2.fromOffset(26, 26)
qIconFallback.BackgroundTransparency = 1
qIconFallback.Font = FONT_MAIN
qIconFallback.TextSize = 20
qIconFallback.TextColor3 = C.star
qIconFallback.Text = "⭐"
qIconFallback.Visible = (qIcon == nil)
qIconFallback.ZIndex = 22
qIconFallback.Parent = quickBtn

local qTitle = Instance.new("TextLabel")
qTitle.AnchorPoint = Vector2.new(0, 0.5)
qTitle.Position = UDim2.new(0, 45, 0.5, 0)
qTitle.Size = UDim2.new(1, -134, 0, 26)
qTitle.BackgroundTransparency = 1
qTitle.Font = FONT_MAIN
qTitle.TextXAlignment = Enum.TextXAlignment.Left
qTitle.TextColor3 = Color3.fromRGB(255, 255, 255)
qTitle.Text = "БАТЛ-ПАСС"
qTitle.ZIndex = 22
qTitle.Parent = quickBtn
applyTextOutline(qTitle, Color3.fromRGB(10, 12, 24), 1.9, 0.08)
applyTextFit(qTitle, 10, 14, false)

-- Полупрозрачная тёмно-тонированная плашка уровня справа с RGB-обводкой (максимальная читаемость на радужном фоне)
local qSubPill = Instance.new("Frame")
qSubPill.AnchorPoint = Vector2.new(1, 0.5)
qSubPill.Position = UDim2.new(1, -8, 0.5, 0)
qSubPill.Size = UDim2.fromOffset(78, 28)
qSubPill.BackgroundColor3 = Color3.new(1, 1, 1)
qSubPill.BackgroundTransparency = 0.30 -- тёмное полупрозрачное стекло поверх радуги
qSubPill.BorderSizePixel = 0
qSubPill.Active = false
qSubPill.ZIndex = 22
qSubPill.Parent = quickBtn
local qpCorner = addCorner(qSubPill, 14)
local qpStroke = addStroke(qSubPill, Color3.new(1, 1, 1), 1.4, 0.14)
qpStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
local qpsGrad = Instance.new("UIGradient")
qpsGrad.Rotation = 16
qpsGrad.Color = buildRainbowSequence(0.12, 0.78, 1.0)
qpsGrad.Parent = qpStroke
local qpGrad = Instance.new("UIGradient")
qpGrad.Rotation = 16
qpGrad.Color = buildRainbowSequence(0.08, 0.56, 0.28)
qpGrad.Transparency = NumberSequence.new(0.02, 0.12)
qpGrad.Parent = qSubPill

local qSub = Instance.new("TextLabel")
qSub.Position = UDim2.new(0, 4, 0, 0)
qSub.Size = UDim2.new(1, -8, 1, 0)
qSub.BackgroundTransparency = 1
qSub.Font = FONT_MAIN
qSub.TextColor3 = Color3.fromRGB(255, 255, 255)
qSub.Text = "Ур. 0/30"
qSub.ZIndex = 23
qSub.Parent = qSubPill
applyTextOutline(qSub, Color3.fromRGB(10, 12, 24), 1.65, 0.10)
applyTextFit(qSub, 8, 11, false)

-- Плавный бесконечный RGB-перелив всей кнопки, обводки, свечения и бейджа уровня (без утечек памяти)
local RGB_SPEED = 0.13           -- полный цикл радуги каждые ~7.7 сек
local RGB_UPDATE_INTERVAL = 1/60 -- мягкие 60 Гц (без лишних аллокаций на 144/240 Гц мониторах)
local rgbPhase = 0
local rgbElapsed = 0
local rgbAccum = 0
local rgbCleaned = false
local rgbConn = nil

local function cleanupQuickRgb()
	if rgbCleaned then return end
	rgbCleaned = true
	rgbAlive = false
	if rgbConn then
		rgbConn:Disconnect()
		rgbConn = nil
	end
	if activeShimmerTween then
		pcall(function() activeShimmerTween:Cancel() end)
		activeShimmerTween = nil
	end
end

rgbConn = RunService.RenderStepped:Connect(function(rawDt)
	if not hudBtnGui.Parent or not quickBtn.Parent then
		cleanupQuickRgb()
		return
	end
	if not hudBtnGui.Enabled or not quickBtn.Visible then
		return
	end
	if player:GetAttribute("Setting_VfxEnabled") == false then
		qShimmer.Visible = false
		return
	end
	qShimmer.Visible = true
	local dt = math.min(rawDt or 0, 0.1)
	rgbElapsed += dt
	rgbAccum += dt
	if rgbAccum < RGB_UPDATE_INTERVAL then
		return
	end
	local stepDt = rgbAccum
	rgbAccum = 0
	rgbPhase = (rgbPhase + stepDt * RGB_SPEED) % 1
	local angle = 16 + math.sin(rgbElapsed * 0.75) * 6

	qGrad.Rotation = angle
	qGrad.Color = buildRainbowSequence(rgbPhase, 0.72, 0.84)

	local rimPhase = (rgbPhase + 0.04) % 1
	qStrokeGrad.Rotation = angle
	qStrokeGrad.Color = buildRainbowSequence(rimPhase, 0.80, 1.0)
	qGlowGrad.Rotation = angle
	qGlowGrad.Color = buildRainbowSequence(rimPhase, 0.85, 1.0)

	qpsGrad.Rotation = angle
	qpsGrad.Color = buildRainbowSequence((rgbPhase + 0.12) % 1, 0.78, 1.0)
	qpGrad.Rotation = angle
	qpGrad.Color = buildRainbowSequence((rgbPhase + 0.08) % 1, 0.56, 0.28)
end)

hudBtnGui.Destroying:Connect(cleanupQuickRgb)
quickBtn.Destroying:Connect(cleanupQuickRgb)
hudBtnGui.AncestryChanged:Connect(function(_, parent)
	if not parent then
		cleanupQuickRgb()
	end
end)

local qBadge = Instance.new("TextLabel")
qBadge.AnchorPoint = Vector2.new(0.5, 0.5)
qBadge.Position = UDim2.new(1, -4, 0, 2)
qBadge.Size = UDim2.fromOffset(22, 22)
qBadge.BackgroundColor3 = C.red
qBadge.Font = FONT_MAIN
qBadge.TextSize = 11
qBadge.TextColor3 = Color3.new(1, 1, 1)
qBadge.Text = "0"
qBadge.Visible = false
qBadge.ZIndex = 26
qBadge.Parent = quickBtn
addCorner(qBadge, 11)
addStroke(qBadge, Color3.fromRGB(255, 232, 130), 1.4, 0.05)

-- Плавный Hover / Press отклик (лёгкое высветление RGB-стекла и подсветка контура)
quickBtn.MouseEnter:Connect(function()
	TweenService:Create(qScale, TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Scale = 1.04 }):Play()
	TweenService:Create(quickBtn, TweenInfo.new(0.14), { BackgroundTransparency = 0.25 }):Play()
	TweenService:Create(qSubPill, TweenInfo.new(0.14), { BackgroundTransparency = 0.20 }):Play()
	TweenService:Create(qGlassTop, TweenInfo.new(0.14), { BackgroundTransparency = 0.76 }):Play()
	TweenService:Create(qStroke, TweenInfo.new(0.14), { Thickness = 2.25, Transparency = 0.04 }):Play()
	TweenService:Create(qpStroke, TweenInfo.new(0.14), { Transparency = 0.04 }):Play()
	TweenService:Create(qGlow, TweenInfo.new(0.14), { Transparency = 0.42 }):Play()
end)
quickBtn.MouseLeave:Connect(function()
	TweenService:Create(qScale, TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Scale = 1 }):Play()
	TweenService:Create(quickBtn, TweenInfo.new(0.16), { BackgroundTransparency = 0.32 }):Play()
	TweenService:Create(qSubPill, TweenInfo.new(0.16), { BackgroundTransparency = 0.30 }):Play()
	TweenService:Create(qGlassTop, TweenInfo.new(0.16), { BackgroundTransparency = 0.86 }):Play()
	TweenService:Create(qStroke, TweenInfo.new(0.16), { Thickness = 1.85, Transparency = 0.14 }):Play()
	TweenService:Create(qpStroke, TweenInfo.new(0.16), { Transparency = 0.14 }):Play()
	TweenService:Create(qGlow, TweenInfo.new(0.16), { Transparency = 0.68 }):Play()
end)
quickBtn.MouseButton1Down:Connect(function()
	TweenService:Create(qScale, TweenInfo.new(0.08), { Scale = 0.96 }):Play()
end)
quickBtn.MouseButton1Up:Connect(function()
	TweenService:Create(qScale, TweenInfo.new(0.12, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1.035 }):Play()
end)

-- Авто-привязка позиции строго над левым окном денег и удачи (PlayerStatsHud)
local syncQuickButtonLayer = function() end
local cachedStatsHud = nil
local function layoutQuickButton()
	if not hudBtnGui.Parent then return end
	if not cachedStatsHud or not cachedStatsHud.Parent then
		cachedStatsHud = playerGui:FindFirstChild("PlayerStatsHud", true)
	end
	local cam = workspace.CurrentCamera
	local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
	-- [FIX] hudBtnGui.AbsolutePosition не используем: он из другого GUI-пространства (IgnoreGuiInset) и давал сдвиг плашки.

	if cachedStatsHud and cachedStatsHud.Visible and cachedStatsHud.AbsoluteSize.X > 40 and cachedStatsHud.AbsoluteSize.Y > 40 then
		local hudPos = cachedStatsHud.AbsolutePosition
		local hudSize = cachedStatsHud.AbsoluteSize
		-- [FIX2] Детерминированно от низа экрана: HUD кейсов стоит от низа на (18+186)*k+lift и имеет высоту 186*k
		-- (k берём из фактической AbsoluteSize.Y карточки HUD). Плашка — ровно над HUD через gap (при boostAbove — над бустами).
		-- Никаких AbsolutePosition по Y и пересчётов между GUI: они давали сдвиг ~50px, и плашка лежала на балансе.
		local boostAbove = false
		local boostHudAbsH = 0
		local boostHud = cachedStatsHud.Parent and cachedStatsHud.Parent:FindFirstChild("BoostCardsContainer")
		if boostHud and boostHud:IsA("GuiObject") and boostHud.Visible and boostHud.AbsoluteSize.Y > 20 then
			local boostBottom = boostHud.AbsolutePosition.Y + boostHud.AbsoluteSize.Y
			local overlapX = math.abs(boostHud.AbsolutePosition.X - hudPos.X) < hudSize.X * 0.6
			if overlapX and boostBottom <= hudPos.Y + 8 then
				boostAbove = true
				boostHudAbsH = boostHud.AbsoluteSize.Y
			end
		end

		local w = math.clamp(math.floor(hudSize.X + 0.5), 186, 260)
		local h = math.clamp(math.floor(w * 0.195 + 0.5), 40, 48)
		local gap = math.clamp(math.floor(h * 0.24 + 0.5), 10, 14)

		quickBtn.Size = UDim2.fromOffset(w, h)
		local kEst = math.clamp(hudSize.Y / 186, 0.3, 1.1)
		local prof = MobileUI.GetProfile()
		local lift = prof == "Phone" and 36 or (prof == "Tablet" and 16 or 0)
		local bottomFromBottom = (18 + 186) * kEst + lift + gap
		if boostAbove then
			bottomFromBottom += 12 * kEst + boostHudAbsH -- BOOST_GAP=12 в раскладке HUD кейсов
		end
		quickBtn.Position = UDim2.new(0, math.max(10, hudPos.X), 1, -math.floor(bottomFromBottom + 0.5))
		local radius = math.floor(h * 0.5)
		qCorner.CornerRadius = UDim.new(0, radius)
		qShineCorner.CornerRadius = UDim.new(0, radius)
		qGlowCorner.CornerRadius = UDim.new(0, radius + 1)
		local compact = (w < 214)
		qTitle.TextSize = compact and 12 or 14
		qTitle.Size = UDim2.new(1, compact and -122 or -134, 0, 24)
		local pillH = compact and 22 or 26
		qSubPill.Size = UDim2.fromOffset(compact and 68 or 78, pillH)
		qSubPill.Position = UDim2.new(1, compact and -8 or -10, 0.5, 0)
		qpCorner.CornerRadius = UDim.new(0, math.floor(pillH * 0.5))
		qSub.TextSize = compact and 10 or 11
	else
		local fallbackW = math.clamp(math.floor(vp.X * 0.20), 196, 248)
		local fallbackH = 46
		quickBtn.Size = UDim2.fromOffset(fallbackW, fallbackH)
		quickBtn.Position = UDim2.new(0, 18, 1, -242)
		local radius = math.floor(fallbackH * 0.5)
		qCorner.CornerRadius = UDim.new(0, radius)
		qShineCorner.CornerRadius = UDim.new(0, radius)
		qGlowCorner.CornerRadius = UDim.new(0, radius + 1)
	end
	syncQuickButtonLayer()
end

layoutQuickButton()
task.spawn(function()
	local lastKey = ""
	while hudBtnGui.Parent do
		if not cachedStatsHud or not cachedStatsHud.Parent then
			cachedStatsHud = playerGui:FindFirstChild("PlayerStatsHud", true)
		end
		local k = ""
		if cachedStatsHud then
			local p, s = cachedStatsHud.AbsolutePosition, cachedStatsHud.AbsoluteSize
			k = string.format("%d,%d,%d,%d,%s", math.floor(p.X), math.floor(p.Y), math.floor(s.X), math.floor(s.Y), tostring(cachedStatsHud.Visible))
		end
		local cam = workspace.CurrentCamera
		if cam then
			k = k .. string.format("|%d,%d", math.floor(cam.ViewportSize.X), math.floor(cam.ViewportSize.Y))
		end
		if k ~= lastKey then
			lastKey = k
			layoutQuickButton()
		end
		task.wait(0.25)
	end
end)

-- Тост-уведомление вверху экрана
local toastFrame = Instance.new("Frame")
toastFrame.AnchorPoint = Vector2.new(0.5, 0)
toastFrame.Position = UDim2.new(0.5, 0, 0, -76)
toastFrame.Size = UDim2.fromOffset(440, 48)
toastFrame.BackgroundColor3 = C.panel
toastFrame.BackgroundTransparency = 0.08
toastFrame.BorderSizePixel = 0
toastFrame.ZIndex = 120
toastFrame.Name = "BattlePassToast" -- [FIX] имя для поиска в Explorer: было безымянное "Frame" в BattlePassGui
toastFrame.Visible = false -- [FIX] скрыт по-умолчанию; showToast включает, скрытие гарантированно выключает (был видим за экраном на Y=-76)
toastFrame.Parent = gui
addCorner(toastFrame, 12)
addStroke(toastFrame, C.star, 1.4, 0.15)
atlasImg(toastFrame, "StarCoin", {
	Position = UDim2.new(0, 8, 0.5, -16),
	Size = UDim2.fromOffset(32, 32),
	ZIndex = 122,
})
local toastLbl = Instance.new("TextLabel")
toastLbl.Size = UDim2.new(1, -56, 1, 0)
toastLbl.Position = UDim2.new(0, 46, 0, 0)
toastLbl.BackgroundTransparency = 1
toastLbl.Font = FONT_MAIN
toastLbl.TextXAlignment = Enum.TextXAlignment.Left
toastLbl.TextColor3 = C.star
toastLbl.Text = ""
toastLbl.TextTruncate = Enum.TextTruncate.AtEnd
toastLbl.ZIndex = 122
toastLbl.Parent = toastFrame
applyTextOutline(toastLbl, Color3.fromRGB(10, 10, 4), 1.5, 0.30)
applyTextFit(toastLbl, 9, 13, true)

local toastToken = 0
local toastTween = nil -- [FIX] активный твин тоста: всегда отменяем перед новым, чтобы старый не перебивал позицию и не оставлял плашку на экране
local TOAST_HIDDEN_POSITION = UDim2.new(0.5, 0, 0, -76) -- [FIX] единая точка скрытия (раньше -76 был зашит в двух местах)
local function showToast(msg)
	toastToken += 1 -- [FIX] токен инкрементируем ДО отмены старого твина: его Completed (при Cancel) увидит чужой токен и не спрячет новый тост
	local myToken = toastToken
	if toastTween then
		toastTween:Cancel()
		toastTween = nil
	end
	local toastText = trToast(msg)
	toastLbl.Text = toastText
	if toastText == "" then -- [FIX] пустой после локализации тост не показываем вообще: пустая тёмная плашка с монетой выглядела как зависший баннер
		toastFrame.Position = TOAST_HIDDEN_POSITION
		toastFrame.Visible = false
		return
	end
	toastFrame.Visible = true
	toastTween = TweenService:Create(toastFrame, TweenInfo.new(0.28, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
		Position = UDim2.new(0.5, 0, 0, 18),
	})
	toastTween:Play()
	task.delay(3.6, function()
		if toastToken ~= myToken then return end
		if toastTween then
			toastTween:Cancel()
			toastTween = nil
		end
		toastTween = TweenService:Create(toastFrame, TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
			Position = TOAST_HIDDEN_POSITION,
		})
		toastTween:Play()
		-- [FIX] гарантированное скрытие: по завершении твина — снап в скрытую позицию + Visible=false…
		toastTween.Completed:Connect(function()
			if toastToken ~= myToken then return end
			toastTween = nil
			toastFrame.Position = TOAST_HIDDEN_POSITION
			toastFrame.Visible = false
		end)
		-- [FIX] …и страховка на случай прерванного твина (ресайз/смена окна/пауза): через 0.4с после старта скрытия плашка всё равно убрана без следа
		task.delay(0.4, function()
			if toastToken ~= myToken then return end
			if toastTween then toastTween:Cancel(); toastTween = nil end
			toastFrame.Position = TOAST_HIDDEN_POSITION
			toastFrame.Visible = false
		end)
	end)
	pcall(spawnAtlasBurst, gui, UDim2.new(0.5, 0, 0, 42), true) -- [FIX] вспышка — последней и под pcall: её ошибка больше не может сорвать таймер скрытия
end

-- Затемнение (декоративный Frame БЕЗ закрытия по клику) + главное окно
local shade = Instance.new("Frame")
shade.Name = "BattlePassBackdrop"
shade.Size = UDim2.fromScale(1, 1)
shade.BackgroundColor3 = Color3.fromRGB(4, 9, 16)
shade.BackgroundTransparency = 1 -- [NO-DIM] затемнение за окном Battle Pass убрано
shade.BorderSizePixel = 0
shade.Active = false
shade.Selectable = false
shade.Visible = false
shade.ZIndex = 40
shade.Parent = gui

local panel = Instance.new("Frame")
panel.Name = "BattlePassWindow"
panel.AnchorPoint = Vector2.new(0.5, 0.5)
panel.Position = UDim2.fromScale(0.5, 0.5)
panel.Size = UDim2.fromOffset(932, 578)
panel.BackgroundColor3 = C.panel
panel.BackgroundTransparency = 0.18
panel.BorderSizePixel = 0
panel.Active = true
panel.Visible = false
panel.ZIndex = 45
panel.Parent = gui
addCorner(panel, 18)
addStroke(panel, C.stroke, 1.4, 0.25)

local pGrad = Instance.new("UIGradient")
pGrad.Rotation = 90
pGrad.Color = ColorSequence.new(Color3.fromRGB(18, 32, 52), Color3.fromRGB(11, 19, 32))
pGrad.Parent = panel

-- Декоративные морозные уголки и мерцающая звёздная пыль на фоне окна
atlasImg(panel, "IceCornerTL", {
	Position = UDim2.new(0, -10, 0, -10),
	Size = UDim2.fromOffset(82, 78),
	ImageTransparency = 0.12,
	ZIndex = 60,
})
atlasImg(panel, "IceCornerBR", {
	Position = UDim2.new(1, -68, 1, -62),
	Size = UDim2.fromOffset(78, 72),
	ImageTransparency = 0.12,
	ZIndex = 60,
})
atlasImg(panel, "GoldDust", {
	Position = UDim2.new(1, -135, 0, 12),
	Size = UDim2.fromOffset(118, 118),
	ImageTransparency = 0.65,
	ZIndex = 46,
})
atlasImg(panel, "WhiteSparkleCluster", {
	Position = UDim2.new(0, 18, 0, 12),
	Size = UDim2.fromOffset(112, 112),
	ImageTransparency = 0.70,
	ZIndex = 46,
})

local panelScale = Instance.new("UIScale")
panelScale.Parent = panel
MobileUI.FitTexts(panel) -- [MOBILE] только Phone/Tablet (тексты только вниз)
local function updateScale()
	local cam = workspace.CurrentCamera
	if not cam then return end
	local vp = cam.ViewportSize
	if vp.X <= 0 or vp.Y <= 0 then return end
	local s = math.min((vp.X - 24) / 932, (vp.Y - 24) / 578, 1)
	panelScale.Scale = math.max(0.45, s)
	syncQuickButtonLayer()
end
updateScale()
if workspace.CurrentCamera then
	workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(updateScale)
end

-- =========================================================================
-- ШАПКА ОКНА (IceHeader + StarCoin + GoldWingButton + GreenGiftButton)
-- =========================================================================
local header = Instance.new("Frame")
header.Size = UDim2.new(1, -24, 0, 112)
header.Position = UDim2.new(0, 12, 0, 12)
header.BackgroundColor3 = C.cardDark
header.BackgroundTransparency = 0.22
header.BorderSizePixel = 0
header.ZIndex = 46
header.Parent = panel
addCorner(header, 14)
addStroke(header, C.paid, 1.1, 0.55)

-- Ледяная плашка заголовка из атласа
local titlePlate = Instance.new("Frame")
titlePlate.Position = UDim2.new(0, 10, 0, 6)
titlePlate.Size = UDim2.fromOffset(330, 58)
titlePlate.BackgroundTransparency = 1
titlePlate.ZIndex = 47
titlePlate.Parent = header
if HAS_ATLAS then
	atlasImg(titlePlate, "IceHeader", {
		Size = UDim2.fromScale(1, 1),
		ScaleType = Enum.ScaleType.Stretch,
		ZIndex = 47,
	})
end
local titleLbl = Instance.new("TextLabel")
titleLbl.Position = UDim2.new(0, 18, 0, 10)
titleLbl.Size = UDim2.new(1, -36, 0, 34)
titleLbl.BackgroundTransparency = 1
titleLbl.Font = FONT_MAIN
titleLbl.TextColor3 = C.text
titleLbl.Text = HAS_ATLAS and BattlePassConfig.SEASON_TITLE or ("🎄 " .. BattlePassConfig.SEASON_TITLE)
titleLbl.ZIndex = 48
titleLbl.Parent = titlePlate
applyTextOutline(titleLbl, Color3.fromRGB(6, 16, 30), 1.8, 0.26)
applyTextFit(titleLbl, 12, 16, false)

local resetLbl = Instance.new("TextLabel")
resetLbl.Position = UDim2.new(0, 346, 0, 10)
resetLbl.Size = UDim2.new(0, 178, 0, 44)
resetLbl.BackgroundTransparency = 1
resetLbl.Font = FONT_SOFT
resetLbl.TextXAlignment = Enum.TextXAlignment.Left
resetLbl.TextYAlignment = Enum.TextYAlignment.Center
resetLbl.TextColor3 = C.free
resetLbl.Text = "СЕЗОН 1 • --д --:--:--\nДо сброса дня: --:--:--"
resetLbl.ZIndex = 48
resetLbl.Parent = header
applyTextOutline(resetLbl, Color3.fromRGB(6, 14, 26), 1.5, 0.30)
applyTextFit(resetLbl, 9, 12, true)

-- Бейдж уровня + прогресс-бар со StarCoin
local levelBadgeWrap = Instance.new("Frame")
levelBadgeWrap.Position = UDim2.new(0, 14, 0, 68)
levelBadgeWrap.Size = UDim2.fromOffset(122, 34)
levelBadgeWrap.BackgroundColor3 = HAS_ATLAS and C.cardDark or Color3.fromRGB(24, 46, 74)
levelBadgeWrap.BackgroundTransparency = HAS_ATLAS and 0.65 or 0
levelBadgeWrap.BorderSizePixel = 0
levelBadgeWrap.ZIndex = 47
levelBadgeWrap.Parent = header
addCorner(levelBadgeWrap, 8)
if HAS_ATLAS then
	atlasImg(levelBadgeWrap, "IceRibbonBottom", {
		Position = UDim2.new(0, -6, 0, -4),
		Size = UDim2.new(1, 12, 1, 8),
		ScaleType = Enum.ScaleType.Stretch,
		ZIndex = 47,
	})
else
	addStroke(levelBadgeWrap, C.star, 1.1, 0.3)
end
local levelBadge = Instance.new("TextLabel")
levelBadge.Position = UDim2.new(0, 6, 0, 0)
levelBadge.Size = UDim2.new(1, -12, 1, 0)
levelBadge.BackgroundTransparency = 1
levelBadge.Font = FONT_MAIN
levelBadge.TextColor3 = C.star
levelBadge.Text = "УР. 0 / 30"
levelBadge.ZIndex = 48
levelBadge.Parent = levelBadgeWrap
applyTextOutline(levelBadge, Color3.fromRGB(14, 10, 4), 1.7, 0.25)
applyTextFit(levelBadge, 10, 14, false)

local starIconBar = atlasImg(header, "StarCoin", {
	Position = UDim2.new(0, 144, 0, 69),
	Size = UDim2.fromOffset(32, 32),
	ZIndex = 49,
})

local barBg = Instance.new("Frame")
barBg.Position = UDim2.new(0, HAS_ATLAS and 180 or 146, 0, 74)
barBg.Size = UDim2.new(0, HAS_ATLAS and 338 or 370, 0, 22)
barBg.BackgroundColor3 = Color3.fromRGB(8, 15, 25)
barBg.BorderSizePixel = 0
barBg.ZIndex = 47
barBg.Parent = header
addCorner(barBg, 11)
addStroke(barBg, C.star, 1, 0.48)

local barFill = Instance.new("Frame")
barFill.Size = UDim2.new(0, 0, 1, 0)
barFill.BackgroundColor3 = C.star
barFill.BorderSizePixel = 0
barFill.ZIndex = 48
barFill.Parent = barBg
addCorner(barFill, 11)
local bfGrad = Instance.new("UIGradient")
bfGrad.Color = ColorSequence.new(Color3.fromRGB(251, 191, 36), Color3.fromRGB(254, 240, 138))
bfGrad.Parent = barFill

local barText = Instance.new("TextLabel")
barText.Position = UDim2.new(0, 8, 0, 0)
barText.Size = UDim2.new(1, -16, 1, 0)
barText.BackgroundTransparency = 1
barText.Font = FONT_MAIN
barText.TextColor3 = Color3.new(1, 1, 1)
barText.Text = "0 / 250  •  Всего: 0 / 15 000"
barText.ZIndex = 49
barText.Parent = barBg
applyTextOutline(barText, Color3.fromRGB(10, 8, 2), 1.7, 0.24)
applyTextFit(barText, 9, 12, false)

-- Кнопка покупки ПРО-ПАССА (GoldWingButton из атласа)
local proBtn = Instance.new("TextButton")
proBtn.Name = "BuyProPassButton"
proBtn.Position = UDim2.new(1, -380, 0, 10)
proBtn.Size = UDim2.fromOffset(200, 52)
proBtn.BackgroundColor3 = C.paid
proBtn.BackgroundTransparency = HAS_ATLAS and 1 or 0
proBtn.BorderSizePixel = 0
proBtn.Font = FONT_MAIN
proBtn.TextSize = 11
proBtn.TextColor3 = Color3.fromRGB(40, 22, 2)
proBtn.TextStrokeTransparency = 1
proBtn.Text = string.format("ПРО-ПАСС • %d дн.\n%d Robux", tonumber(BattlePassConfig.BATTLE_PASS_DURATION_DAYS) or 20, PRO_PRICE_ROBUX)
proBtn.ZIndex = 49
proBtn.Parent = header
if not HAS_ATLAS then
	addCorner(proBtn, 10)
	addStroke(proBtn, Color3.fromRGB(255, 244, 196), 1.3, 0.25)
	applyTextFit(proBtn, 9, 12, true)
end
local proBtnArt = atlasImg(proBtn, "GoldWingButton", {
	Size = UDim2.fromScale(1, 1),
	ScaleType = Enum.ScaleType.Stretch,
	ZIndex = 48,
})
local proBtnLabel = Instance.new("TextLabel")
proBtnLabel.Position = UDim2.new(0, 14, 0, 4)
proBtnLabel.Size = UDim2.new(1, -54, 1, -8)
proBtnLabel.BackgroundTransparency = 1
proBtnLabel.Font = FONT_MAIN
proBtnLabel.TextColor3 = Color3.fromRGB(42, 22, 2)
proBtnLabel.Text = string.format("ПРО-ПАСС • %d дн.\n%d Robux", tonumber(BattlePassConfig.BATTLE_PASS_DURATION_DAYS) or 20, PRO_PRICE_ROBUX)
proBtnLabel.ZIndex = 50
proBtnLabel.Parent = proBtn
applyTextOutline(proBtnLabel, Color3.fromRGB(255, 246, 204), 1.25, 0.42)
applyTextFit(proBtnLabel, 9, 12, true)
if not HAS_ATLAS then
	proBtnLabel.Visible = false
else
	proBtn.Text = ""
end

-- Кнопка ЗАБРАТЬ ВСЁ (GreenGiftButton из атласа)
local claimAllBtn = Instance.new("TextButton")
claimAllBtn.Name = "ClaimAllButton"
claimAllBtn.Position = UDim2.new(1, -174, 0, 14)
claimAllBtn.Size = UDim2.fromOffset(130, 44)
claimAllBtn.BackgroundColor3 = Color3.fromRGB(38, 138, 86)
claimAllBtn.BackgroundTransparency = HAS_ATLAS and 1 or 0
claimAllBtn.BorderSizePixel = 0
claimAllBtn.Font = FONT_MAIN
claimAllBtn.TextSize = 11
claimAllBtn.TextColor3 = Color3.new(1, 1, 1)
claimAllBtn.Text = "ЗАБРАТЬ ВСЁ"
claimAllBtn.ZIndex = 49
claimAllBtn.Parent = header
MobileUI.TouchTarget(claimAllBtn, 44) -- [MOBILE] только Phone/Tablet
if not HAS_ATLAS then
	addCorner(claimAllBtn, 10)
	addStroke(claimAllBtn, C.green, 1, 0.35)
	applyTextFit(claimAllBtn, 9, 12, true)
end
local claimAllArt = atlasImg(claimAllBtn, "GreenGiftButton", {
	Size = UDim2.fromScale(1, 1),
	ScaleType = Enum.ScaleType.Stretch,
	ZIndex = 48,
})
local claimAllLabel = Instance.new("TextLabel")
claimAllLabel.Position = UDim2.new(0, 8, 0, 3)
claimAllLabel.Size = UDim2.new(1, -40, 1, -6)
claimAllLabel.BackgroundTransparency = 1
claimAllLabel.Font = FONT_MAIN
claimAllLabel.TextColor3 = Color3.new(1, 1, 1)
claimAllLabel.Text = "ЗАБРАТЬ ВСЁ"
claimAllLabel.ZIndex = 50
claimAllLabel.Parent = claimAllBtn
applyTextOutline(claimAllLabel, Color3.fromRGB(4, 28, 14), 1.6, 0.24)
applyTextFit(claimAllLabel, 9, 12, true)
if not HAS_ATLAS then
	claimAllLabel.Visible = false
else
	claimAllBtn.Text = ""
end

local closeBtn = Instance.new("TextButton")
closeBtn.Name = "CloseBattlePassButton"
closeBtn.Position = UDim2.new(1, -38, 0, 14)
closeBtn.Size = UDim2.fromOffset(28, 44)
MobileUI.TouchTarget(closeBtn, 44) -- [MOBILE] только Phone/Tablet
closeBtn.BackgroundColor3 = Color3.fromRGB(168, 46, 56)
closeBtn.BorderSizePixel = 0
closeBtn.Font = FONT_MAIN
closeBtn.TextSize = 18
closeBtn.TextColor3 = Color3.new(1, 1, 1)
closeBtn.Text = "×"
closeBtn.ZIndex = 50
closeBtn.Parent = header
addCorner(closeBtn, 8)
addStroke(closeBtn, C.paid, 1, 0.45)

local statusLbl = Instance.new("TextLabel")
statusLbl.Position = UDim2.new(0, 524, 0, 68)
statusLbl.Size = UDim2.new(1, -538, 0, 32)
statusLbl.BackgroundTransparency = 1
statusLbl.Font = FONT_SOFT
statusLbl.TextXAlignment = Enum.TextXAlignment.Right
statusLbl.TextColor3 = C.muted
statusLbl.Text = string.format("5 ежедневных + 3 еженедельных  •  Цель: %d дн. / Сезон: %d дн.", tonumber(BattlePassConfig.TARGET_COMPLETION_DAYS) or 14, tonumber(BattlePassConfig.SEASON_DURATION_DAYS) or 20)
statusLbl.TextTruncate = Enum.TextTruncate.AtEnd
statusLbl.ZIndex = 48
statusLbl.Parent = header
applyTextOutline(statusLbl, Color3.fromRGB(6, 12, 22), 1.4, 0.36)
applyTextFit(statusLbl, 9, 11, false)

-- =========================================================================
-- ВКЛАДКИ (иконка отделена от подписи — ноль наездов!)
-- =========================================================================
local tabRewardsBtn = Instance.new("TextButton")
tabRewardsBtn.Position = UDim2.new(0, 12, 0, 132)
tabRewardsBtn.Size = UDim2.fromOffset(216, 36)
tabRewardsBtn.BackgroundColor3 = Color3.fromRGB(24, 58, 86)
tabRewardsBtn.BorderSizePixel = 0
tabRewardsBtn.Text = ""
tabRewardsBtn.AutoButtonColor = false
tabRewardsBtn.ZIndex = 48
tabRewardsBtn.Parent = panel
addCorner(tabRewardsBtn, 10)
local trStroke = addStroke(tabRewardsBtn, C.free, 1.2, 0.25)
trStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
atlasImg(tabRewardsBtn, "MiniSnowflake", {
	Position = UDim2.new(0, 10, 0.5, -11),
	Size = UDim2.fromOffset(22, 22),
	ZIndex = 49,
})
local tabRewardsLbl = Instance.new("TextLabel")
tabRewardsLbl.Position = UDim2.new(0, HAS_ATLAS and 36 or 10, 0, 0)
tabRewardsLbl.Size = UDim2.new(1, HAS_ATLAS and -46 or -20, 1, 0)
tabRewardsLbl.BackgroundTransparency = 1
tabRewardsLbl.Font = FONT_MAIN
tabRewardsLbl.TextColor3 = C.free
tabRewardsLbl.Text = "НАГРАДЫ (1–30)"
tabRewardsLbl.ZIndex = 49
tabRewardsLbl.Parent = tabRewardsBtn
applyTextOutline(tabRewardsLbl, Color3.fromRGB(6, 16, 28), 1.5, 0.28)
applyTextFit(tabRewardsLbl, 9, 13, false)

local tabQuestsBtn = Instance.new("TextButton")
tabQuestsBtn.Position = UDim2.new(0, 238, 0, 132)
tabQuestsBtn.Size = UDim2.fromOffset(232, 36)
tabQuestsBtn.BackgroundColor3 = C.cardDark
tabQuestsBtn.BorderSizePixel = 0
tabQuestsBtn.Text = ""
tabQuestsBtn.AutoButtonColor = false
tabQuestsBtn.ZIndex = 48
tabQuestsBtn.Parent = panel
addCorner(tabQuestsBtn, 10)
local tqStroke = addStroke(tabQuestsBtn, C.stroke, 1, 0.65)
tqStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
atlasImg(tabQuestsBtn, "DoubleStars", {
	Position = UDim2.new(0, 10, 0.5, -11),
	Size = UDim2.fromOffset(22, 22),
	ZIndex = 49,
})
local tabQuestsLbl = Instance.new("TextLabel")
tabQuestsLbl.Position = UDim2.new(0, HAS_ATLAS and 36 or 10, 0, 0)
tabQuestsLbl.Size = UDim2.new(1, HAS_ATLAS and -46 or -20, 1, 0)
tabQuestsLbl.BackgroundTransparency = 1
tabQuestsLbl.Font = FONT_MAIN
tabQuestsLbl.TextColor3 = C.muted
tabQuestsLbl.Text = "ЗАДАНИЯ (5 + 3)"
tabQuestsLbl.ZIndex = 49
tabQuestsLbl.Parent = tabQuestsBtn
applyTextOutline(tabQuestsLbl, Color3.fromRGB(8, 14, 24), 1.5, 0.30)
applyTextFit(tabQuestsLbl, 9, 13, false)

local legendFree = Instance.new("TextLabel")
legendFree.Position = UDim2.new(1, -396, 0, 132)
legendFree.Size = UDim2.fromOffset(172, 36)
legendFree.BackgroundTransparency = 1
legendFree.Font = FONT_SOFT
legendFree.TextXAlignment = Enum.TextXAlignment.Right
legendFree.TextColor3 = C.free
legendFree.Text = "● Бесплатная ветка"
legendFree.ZIndex = 47
legendFree.Parent = panel
applyTextOutline(legendFree, Color3.fromRGB(6, 14, 24), 1.4, 0.32)
applyTextFit(legendFree, 9, 12, false)

local legendPaid = Instance.new("TextLabel")
legendPaid.Position = UDim2.new(1, -216, 0, 132)
legendPaid.Size = UDim2.fromOffset(204, 36)
legendPaid.BackgroundTransparency = 1
legendPaid.Font = FONT_SOFT
legendPaid.TextXAlignment = Enum.TextXAlignment.Right
legendPaid.TextColor3 = C.paid
legendPaid.Text = string.format("● ПРО-ПАСС • %d R$ / %d дн.", PRO_PRICE_ROBUX, tonumber(BattlePassConfig.BATTLE_PASS_DURATION_DAYS) or 20)
legendPaid.ZIndex = 47
legendPaid.Parent = panel
applyTextOutline(legendPaid, Color3.fromRGB(18, 12, 2), 1.4, 0.32)
applyTextFit(legendPaid, 9, 12, false)

-- =========================================================================
-- ВКЛАДКА 1: НАГРАДЫ (1–30) — СИНХРОННЫЕ РЯДЫ С РАМКАМИ ИЗ АТЛАСА
-- =========================================================================
local rewardsPage = Instance.new("Frame")
rewardsPage.Position = UDim2.new(0, 12, 0, 176)
rewardsPage.Size = UDim2.new(1, -24, 1, -188)
rewardsPage.BackgroundColor3 = C.cardDark
rewardsPage.BackgroundTransparency = 0.25
rewardsPage.BorderSizePixel = 0
rewardsPage.ZIndex = 46
rewardsPage.Parent = panel
addCorner(rewardsPage, 14)
addStroke(rewardsPage, C.stroke, 1, 0.55)

local rowLabelCol = Instance.new("Frame")
rowLabelCol.Size = UDim2.new(0, 88, 1, -16)
rowLabelCol.Position = UDim2.new(0, 8, 0, 8)
rowLabelCol.BackgroundTransparency = 1
rowLabelCol.ZIndex = 47
rowLabelCol.Parent = rewardsPage

local freeHeaderBox = Instance.new("Frame")
freeHeaderBox.Size = UDim2.new(1, 0, 0, 144)
freeHeaderBox.Position = UDim2.new(0, 0, 0, 6)
freeHeaderBox.BackgroundColor3 = Color3.fromRGB(16, 44, 64)
freeHeaderBox.BackgroundTransparency = HAS_ATLAS and 0.45 or 0.25
freeHeaderBox.BorderSizePixel = 0
freeHeaderBox.ZIndex = 48
freeHeaderBox.Parent = rowLabelCol
addCorner(freeHeaderBox, 10)
if HAS_ATLAS then
	atlasImg(freeHeaderBox, "IceSquareFrame", {
		Size = UDim2.fromScale(1, 1),
		ScaleType = Enum.ScaleType.Stretch,
		ZIndex = 48,
	})
	atlasImg(freeHeaderBox, "SnowflakeBadge", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 18),
		Size = UDim2.fromOffset(52, 52),
		ZIndex = 49,
	})
else
	addStroke(freeHeaderBox, C.free, 1.1, 0.45)
end
local lblFreeRow = Instance.new("TextLabel")
lblFreeRow.Size = UDim2.new(1, -10, 0, 44)
lblFreeRow.Position = UDim2.new(0, 5, 0, HAS_ATLAS and 80 or 50)
lblFreeRow.BackgroundTransparency = 1
lblFreeRow.Font = FONT_MAIN
lblFreeRow.TextColor3 = C.free
lblFreeRow.Text = "БЕСПЛАТНАЯ\nВЕТКА"
lblFreeRow.ZIndex = 49
lblFreeRow.Parent = freeHeaderBox
applyTextOutline(lblFreeRow, Color3.fromRGB(6, 18, 30), 1.6, 0.26)
applyTextFit(lblFreeRow, 8, 11, true)

local lblLvlRow = Instance.new("TextLabel")
lblLvlRow.Size = UDim2.new(1, -6, 0, 46)
lblLvlRow.Position = UDim2.new(0, 3, 0, 158)
lblLvlRow.BackgroundTransparency = 1
lblLvlRow.Font = FONT_MAIN
lblLvlRow.TextColor3 = C.star
lblLvlRow.Text = "УРОВЕНЬ"
lblLvlRow.ZIndex = 48
lblLvlRow.Parent = rowLabelCol
applyTextOutline(lblLvlRow, Color3.fromRGB(16, 12, 2), 1.6, 0.26)
applyTextFit(lblLvlRow, 8, 11, false)

local paidHeaderBox = Instance.new("Frame")
paidHeaderBox.Size = UDim2.new(1, 0, 0, 144)
paidHeaderBox.Position = UDim2.new(0, 0, 0, 212)
paidHeaderBox.BackgroundColor3 = Color3.fromRGB(54, 40, 14)
paidHeaderBox.BackgroundTransparency = HAS_ATLAS and 0.45 or 0.22
paidHeaderBox.BorderSizePixel = 0
paidHeaderBox.ZIndex = 48
paidHeaderBox.Parent = rowLabelCol
addCorner(paidHeaderBox, 10)
if HAS_ATLAS then
	atlasImg(paidHeaderBox, "GoldSquareFrame", {
		Size = UDim2.fromScale(1, 1),
		ScaleType = Enum.ScaleType.Stretch,
		ZIndex = 48,
	})
	atlasImg(paidHeaderBox, "GoldStarBadge", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 18),
		Size = UDim2.fromOffset(56, 52),
		ZIndex = 49,
	})
else
	addStroke(paidHeaderBox, C.paid, 1.2, 0.35)
end
local lblPaidRow = Instance.new("TextLabel")
lblPaidRow.Size = UDim2.new(1, -10, 0, 44)
lblPaidRow.Position = UDim2.new(0, 5, 0, HAS_ATLAS and 80 or 50)
lblPaidRow.BackgroundTransparency = 1
lblPaidRow.Font = FONT_MAIN
lblPaidRow.TextColor3 = C.paid
lblPaidRow.Text = string.format("ПРО-ПАСС\n%d R$ / %d дн.", PRO_PRICE_ROBUX, tonumber(BattlePassConfig.BATTLE_PASS_DURATION_DAYS) or 20)
lblPaidRow.ZIndex = 49
lblPaidRow.Parent = paidHeaderBox
applyTextOutline(lblPaidRow, Color3.fromRGB(18, 12, 2), 1.6, 0.26)
applyTextFit(lblPaidRow, 8, 11, true)

local scroll = Instance.new("ScrollingFrame")
scroll.Position = UDim2.new(0, 102, 0, 8)
scroll.Size = UDim2.new(1, -110, 1, -16)
scroll.BackgroundTransparency = 1
scroll.BorderSizePixel = 0
scroll.ScrollingDirection = Enum.ScrollingDirection.X
scroll.ScrollBarThickness = 6
scroll.ScrollBarImageColor3 = C.free
scroll.ScrollBarImageTransparency = 0.25
scroll.ZIndex = 47
scroll.Parent = rewardsPage

local COL_W = 122
local COL_GAP = 10
local STEP_X = COL_W + COL_GAP
scroll.CanvasSize = UDim2.new(0, BattlePassConfig.MAX_LEVEL * STEP_X + 12, 0, 0)

local cellRefs = {}
local currentSnapshot = nil
local renderAll
local claimBusy = false

local function getProPrice()
	local snapPrice = currentSnapshot and tonumber(currentSnapshot.PriceRobux)
	if snapPrice and snapPrice > 0 then
		return snapPrice
	end
	return PRO_PRICE_ROBUX
end

local function getProDurationDays()
	return tonumber(currentSnapshot and currentSnapshot.ProDurationDays)
		or tonumber(BattlePassConfig.BATTLE_PASS_DURATION_DAYS)
		or 20
end

local function getProProductId()
	local fromSnap = currentSnapshot and tonumber(currentSnapshot.ProductId) or 0
	if fromSnap and fromSnap > 0 then
		return fromSnap
	end
	if typeof(BattlePassConfig.GetProProductId) == "function" then
		return tonumber(BattlePassConfig.GetProProductId(currentSnapshot and currentSnapshot.SeasonNumber or 1)) or 0
	end
	return tonumber(BattlePassConfig.BATTLE_PASS_PRODUCT_ID) or 0
end

local proPromptBusy = false
local function triggerProPassPurchase()
	if currentSnapshot and currentSnapshot.HasPremiumPass then return end
	if proPromptBusy then return end
	local prodId = getProProductId()
	if prodId > 0 then
		proPromptBusy = true
		local ok, err = pcall(function()
			MarketplaceService:PromptProductPurchase(player, prodId)
		end)
		if not ok then
			proPromptBusy = false
			warn("[BattlePass] PromptProductPurchase error:", tostring(err))
			statusLbl.Text = tr("bp.buy_error", "Could not open the purchase dialog.")
			statusLbl.TextColor3 = C.red
		end
	else
		if RunService:IsStudio() then
			local res = BattlePassRequest:InvokeServer("StudioTestUnlockPro")
			if typeof(res) == "table" and res.Success then
				currentSnapshot = res
				statusLbl.Text = trToast(tostring(res.Message or ""))
				statusLbl.TextColor3 = C.green
				showToast(tr("bp.pro_studio_unlocked", "PRO PASS (Studio test) activated for %d days!", getProDurationDays()))
				renderAll()
			end
		else
			statusLbl.Text = tr("bp.buy_no_id", "Set BATTLE_PASS_PRODUCT_ID in ReplicatedStorage.BattlePassConfig")
			statusLbl.TextColor3 = C.paid
		end
	end
end

local function makeTrackCell(track, lvl, spec, accent, yTop)
	-- Вся карточка является кликабельной TextButton (Active = true), особенно важно для 30 ячеек ветки «ПРО-ПАСС»
	local cell = Instance.new("TextButton")
	cell.Name = string.format("%sCell_%02d", track, lvl)
	cell.Position = UDim2.new(0, (lvl - 1) * STEP_X + 4, 0, yTop)
	cell.Size = UDim2.fromOffset(COL_W, 144)
	cell.BackgroundColor3 = (track == "Paid") and Color3.fromRGB(38, 30, 16) or Color3.fromRGB(16, 30, 48)
	cell.BackgroundTransparency = HAS_ATLAS and 0.62 or 0.14
	cell.BorderSizePixel = 0
	cell.Text = ""
	cell.AutoButtonColor = false
	cell.Active = true
	cell.ZIndex = 48
	cell.Parent = scroll
	addCorner(cell, 12)
	local cStroke = nil
	if not HAS_ATLAS then
		cStroke = addStroke(cell, accent, 1.2, 0.45)
	end
	local hoverStroke = addStroke(cell, accent, 2.2, 1)

	-- Мягкое кольцо-подсветка для доступной (можно забрать!) награды
	local glowHalo = atlasImg(cell, (track == "Paid") and "GoldGlowRing" or "CyanGlowRing", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.42, 0),
		Size = UDim2.fromOffset(108, 108),
		ImageTransparency = 1,
		ZIndex = 47,
	})

	-- Рамка карточки из атласа (переключаем LockedIceCard ↔ GoldCardFrame для платной ветки!)
	local frameArt = atlasImg(cell, (track == "Paid") and "LockedIceCard" or "IceCardFrame", {
		Position = UDim2.new(0, -4, 0, -4),
		Size = UDim2.new(1, 8, 1, 8),
		ScaleType = Enum.ScaleType.Stretch,
		ZIndex = 48,
	})

	local lockOverlay = atlasImg(cell, "IceLockBadge", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -2, 0, 2),
		Size = UDim2.fromOffset(28, 28),
		Visible = false,
		ZIndex = 51,
	})

	-- Иконка награды из атласа (или emoji-фолбэк)
	local iconKey = HAS_ATLAS and BattlePassAtlasConfig.GetRewardIconKey(spec, track) or nil
	local iconImg = iconKey and atlasImg(cell, iconKey, {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 14),
		Size = UDim2.fromOffset(48, 48),
		ZIndex = 50,
	}) or nil

	local iconLbl = Instance.new("TextLabel")
	iconLbl.Position = UDim2.new(0, 4, 0, 12)
	iconLbl.Size = UDim2.new(1, -8, 0, 44)
	iconLbl.BackgroundTransparency = 1
	iconLbl.Font = FONT_MAIN
	iconLbl.TextSize = 28
	iconLbl.TextColor3 = accent
	iconLbl.Text = tostring(spec.Icon or "🎁")
	iconLbl.Visible = (iconImg == nil)
	iconLbl.ZIndex = 50
	iconLbl.Parent = cell

	-- Мягкая тёмная подложка под подпись награды (цифры не теряются на золотых и светлых рамках)
	local nameBg = Instance.new("Frame")
	nameBg.Name = "RewardLabelBg"
	nameBg.Position = UDim2.new(0, 7, 0, 62)
	nameBg.Size = UDim2.new(1, -14, 0, 38)
	nameBg.BackgroundColor3 = Color3.fromRGB(8, 16, 28)
	nameBg.BackgroundTransparency = 0.48
	nameBg.BorderSizePixel = 0
	nameBg.Active = false
	nameBg.ZIndex = 49
	nameBg.Parent = cell
	addCorner(nameBg, 7)

	local nameLbl = Instance.new("TextLabel")
	nameLbl.Position = UDim2.new(0, 5, 0, 3)
	nameLbl.Size = UDim2.new(1, -10, 1, -6)
	nameLbl.BackgroundTransparency = 1
	nameLbl.Font = FONT_MAIN
	nameLbl.TextColor3 = C.text
	nameLbl.Text = tostring(spec.Short or spec.Title or "")
	nameLbl.ZIndex = 50
	nameLbl.Parent = nameBg
	applyTextOutline(nameLbl, Color3.fromRGB(4, 8, 16), 1.5, 0.26)
	applyTextFit(nameLbl, 8, 12, true)

	local btn = Instance.new("TextButton")
	btn.Position = UDim2.new(0, 8, 1, -36)
	btn.Size = UDim2.new(1, -16, 0, 28)
	btn.BackgroundColor3 = Color3.fromRGB(36, 48, 66)
	btn.BorderSizePixel = 0
	btn.Font = FONT_MAIN
	btn.TextColor3 = C.muted
	btn.TextStrokeColor3 = Color3.fromRGB(6, 12, 22)
	btn.TextStrokeTransparency = 0.35
	btn.Text = (track == "Paid") and string.format("%d R$", PRO_PRICE_ROBUX) or "ЗАКРЫТО"
	btn.Active = true
	btn.ZIndex = 51
	btn.Parent = cell
	addCorner(btn, 8)
	local bStroke = addStroke(btn, accent, 1, 0.65)
	bStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	applyTextFit(btn, 8, 11, false)

	local btnArt = atlasImg(btn, "GreenGiftButton", {
		Position = UDim2.new(0, -3, 0, -2),
		Size = UDim2.new(1, 6, 1, 4),
		ScaleType = Enum.ScaleType.Stretch,
		Visible = false,
		ZIndex = 51,
	})
	local btnLabel = Instance.new("TextLabel")
	btnLabel.Position = UDim2.new(0, 4, 0, 0)
	btnLabel.Size = UDim2.new(1, -8, 1, 0)
	btnLabel.BackgroundTransparency = 1
	btnLabel.Font = FONT_MAIN
	btnLabel.TextColor3 = Color3.new(1, 1, 1)
	btnLabel.Text = "ЗАБРАТЬ"
	btnLabel.Visible = false
	btnLabel.ZIndex = 52
	btnLabel.Parent = btn
	applyTextOutline(btnLabel, Color3.fromRGB(4, 28, 14), 1.6, 0.24)
	applyTextFit(btnLabel, 8, 11, false)

	local function handleCellClick()
		if not currentSnapshot then
			statusLbl.Text = tr("bp.loading", "Loading Battle Pass data...")
			statusLbl.TextColor3 = C.muted
			return
		end
		local lvlNow = tonumber(currentSnapshot.Level) or 0
		local hasPro = (currentSnapshot.HasPremiumPass == true)
		local totalStars = tonumber(currentSnapshot.Stars) or 0
		local rewardName = trReward(tostring(spec.Title or spec.Short or "Reward"):gsub("\n", " "))
		local price = getProPrice()

		-- До покупки ПРО-ПАССА: клик по любой ячейке 1..30 нижней ветки сразу открывает стандартную покупку Roblox (без промежуточного окна)
		if track == "Paid" and not hasPro then
			local hint = tr("bp.pro_hint", "Lv. %d «%s» — unlock PRO PASS for %d Robux!", lvl, rewardName, price)
			statusLbl.Text = hint
			statusLbl.TextColor3 = C.paid
			triggerProPassPurchase()
			return
		end

		local map = (track == "Paid") and currentSnapshot.ClaimedPaid or currentSnapshot.ClaimedFree
		if map and map[tostring(lvl)] then
			statusLbl.Text = tr("bp.already_claimed", "Lv. %d «%s»: reward already claimed.", lvl, rewardName)
			statusLbl.TextColor3 = C.green
			return
		end

		-- Уровень ещё не достигнут: подсказываем, сколько уровней и звёздочек осталось
		if lvl > lvlNow then
			local needTotal = BattlePassConfig.CUMULATIVE_STARS[lvl] or 0
			local starsLeft = math.max(0, needTotal - totalStars)
			local lvlsLeft = math.max(1, lvl - lvlNow)
			local msg = tr("bp.remaining_hint", "Lv. %d «%s»: %d more %s (%s ⭐) needed!", lvl, rewardName, lvlsLeft, pluralLevels(lvlsLeft), BattlePassConfig.FormatNumber(starsLeft))
			statusLbl.Text = msg
			statusLbl.TextColor3 = (track == "Paid") and C.paid or C.free
			showToast(msg)
			return
		end

		if claimBusy then return end
		claimBusy = true
		local ok, res = pcall(function()
			return BattlePassRequest:InvokeServer("Claim", track, lvl)
		end)
		claimBusy = false
		if ok and typeof(res) == "table" then
			if res.Success then
				currentSnapshot = res
				statusLbl.Text = tostring(res.Message or "Награда получена!")
				statusLbl.TextColor3 = C.green
				spawnAtlasBurst(panel, UDim2.new(0.5, 0, 0.5, 0), track == "Paid")
				showToast(res.Message or "Награда получена!")
				renderAll()
			else
				statusLbl.Text = tostring(res.Message or "Ошибка получения")
				statusLbl.TextColor3 = C.red
			end
		end
	end

	local function onHoverEnter()
		if cell.Active then
			TweenService:Create(hoverStroke, TweenInfo.new(0.12), { Transparency = 0.12 }):Play()
		end
	end
	local function onHoverLeave()
		TweenService:Create(hoverStroke, TweenInfo.new(0.14), { Transparency = 1 }):Play()
	end
	cell.MouseEnter:Connect(onHoverEnter)
	cell.MouseLeave:Connect(onHoverLeave)
	btn.MouseEnter:Connect(onHoverEnter)
	btn.MouseLeave:Connect(onHoverLeave)
	cell.Activated:Connect(handleCellClick)
	btn.Activated:Connect(handleCellClick)

	return {
		Cell = cell, Stroke = cStroke, Button = btn, BtnStroke = bStroke,
		BtnArt = btnArt, BtnLabel = btnLabel, FrameArt = frameArt,
		GlowHalo = glowHalo, LockOverlay = lockOverlay, IconImg = iconImg,
		HoverStroke = hoverStroke, NameLbl = nameLbl, Spec = spec,
	}
end

for lvl = 1, BattlePassConfig.MAX_LEVEL do
	local rw = BattlePassConfig.REWARDS[lvl]
	local freeUI = makeTrackCell("Free", lvl, rw.Free, C.free, 6)
	local paidUI = makeTrackCell("Paid", lvl, rw.Paid, C.paid, 212)

	local lineBg = Instance.new("Frame")
	lineBg.Position = UDim2.new(0, (lvl - 1) * STEP_X + 4, 0, 179)
	lineBg.Size = UDim2.fromOffset(STEP_X, 4)
	lineBg.BackgroundColor3 = Color3.fromRGB(40, 56, 78)
	lineBg.BorderSizePixel = 0
	lineBg.ZIndex = 48
	lineBg.Parent = scroll

	local nodeWrap = Instance.new("Frame")
	nodeWrap.AnchorPoint = Vector2.new(0.5, 0.5)
	nodeWrap.Position = UDim2.new(0, (lvl - 1) * STEP_X + 4 + COL_W * 0.5, 0, 181)
	nodeWrap.Size = UDim2.fromOffset(42, 42)
	nodeWrap.BackgroundColor3 = Color3.fromRGB(22, 34, 52)
	nodeWrap.BackgroundTransparency = HAS_ATLAS and 1 or 0
	nodeWrap.BorderSizePixel = 0
	nodeWrap.ZIndex = 49
	nodeWrap.Parent = scroll
	if not HAS_ATLAS then
		addCorner(nodeWrap, 21)
	end
	local nStroke = (not HAS_ATLAS) and addStroke(nodeWrap, C.stroke, 1.5, 0.45) or nil
	local nodeArt = atlasImg(nodeWrap, "SnowflakeBadge", {
		Size = UDim2.fromScale(1, 1),
		ZIndex = 49,
	})
	local nodeLbl = Instance.new("TextLabel")
	nodeLbl.Size = UDim2.fromScale(1, 1)
	nodeLbl.BackgroundTransparency = 1
	nodeLbl.Font = FONT_MAIN
	nodeLbl.TextColor3 = C.muted
	nodeLbl.Text = tostring(lvl)
	nodeLbl.ZIndex = 51
	nodeLbl.Parent = nodeWrap
	applyTextOutline(nodeLbl, Color3.fromRGB(8, 12, 20), 1.7, 0.22)
	applyTextFit(nodeLbl, 10, 14, false)

	cellRefs[lvl] = {
		Free = freeUI, Paid = paidUI,
		NodeWrap = nodeWrap, NodeLbl = nodeLbl, NodeStroke = nStroke, NodeArt = nodeArt, Line = lineBg,
	}
end

-- =========================================================================
-- ВКЛАДКА 2: ЗАДАНИЯ — ДВА БЛОКА «ЕЖЕДНЕВНЫЕ (5)» И «ЕЖЕНЕДЕЛЬНЫЕ (3)»
-- Все карточки создаются один раз и обновляются на месте (без пересоздания и утечек)
-- =========================================================================
local goContractsBtn = Instance.new("TextButton")
goContractsBtn.Name = "OpenContractsShortcut"
goContractsBtn.Position = UDim2.new(1, -248, 0, 132)
goContractsBtn.Size = UDim2.fromOffset(236, 36)
goContractsBtn.BackgroundColor3 = Color3.fromRGB(32, 92, 152)
goContractsBtn.BorderSizePixel = 0
goContractsBtn.Font = FONT_MAIN
goContractsBtn.TextSize = 11
goContractsBtn.TextColor3 = Color3.new(1, 1, 1)
goContractsBtn.Text = "КОНТРАКТЫ И ДЕНЬ ↗"
goContractsBtn.Visible = false
goContractsBtn.ZIndex = 48
goContractsBtn.Parent = panel
addCorner(goContractsBtn, 10)
local goContractsStroke = addStroke(goContractsBtn, C.free, 1.1, 0.35)
goContractsStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
applyTextFit(goContractsBtn, 9, 12, false)

local questsPage = Instance.new("Frame")
questsPage.Name = "QuestsPage"
questsPage.Position = UDim2.new(0, 12, 0, 176)
questsPage.Size = UDim2.new(1, -24, 1, -188) -- 908 x 390
questsPage.BackgroundColor3 = C.cardDark
questsPage.BackgroundTransparency = 0.25
questsPage.BorderSizePixel = 0
questsPage.Visible = false
questsPage.ZIndex = 46
questsPage.Parent = panel
addCorner(questsPage, 14)
addStroke(questsPage, C.stroke, 1, 0.55)

-- ---- Левая колонка: ЕЖЕДНЕВНЫЕ (5) ----
local dailyPanel = Instance.new("Frame")
dailyPanel.Name = "DailyQuestsPanel"
dailyPanel.Position = UDim2.new(0, 12, 0, 10)
dailyPanel.Size = UDim2.new(0, 478, 1, -20) -- 478 x 370
dailyPanel.BackgroundColor3 = Color3.fromRGB(13, 25, 42)
dailyPanel.BackgroundTransparency = 0.18
dailyPanel.BorderSizePixel = 0
dailyPanel.ZIndex = 47
dailyPanel.Parent = questsPage
addCorner(dailyPanel, 12)
addStroke(dailyPanel, C.free, 1.15, 0.45)

local dailyHeaderLbl = Instance.new("TextLabel")
dailyHeaderLbl.Position = UDim2.new(0, 12, 0, 8)
dailyHeaderLbl.Size = UDim2.fromOffset(224, 24)
dailyHeaderLbl.BackgroundTransparency = 1
dailyHeaderLbl.Font = FONT_MAIN
dailyHeaderLbl.TextXAlignment = Enum.TextXAlignment.Left
dailyHeaderLbl.TextColor3 = C.free
dailyHeaderLbl.Text = string.format("❄ ЕЖЕДНЕВНЫЕ (%d)", BattlePassConfig.DAILY_SLOTS_COUNT or 5)
dailyHeaderLbl.ZIndex = 48
dailyHeaderLbl.Parent = dailyPanel
applyTextOutline(dailyHeaderLbl, Color3.fromRGB(6, 14, 26), 1.5, 0.30)
applyTextFit(dailyHeaderLbl, 10, 14, false)

local dailyTimerLbl = Instance.new("TextLabel")
dailyTimerLbl.Position = UDim2.new(1, -206, 0, 8)
dailyTimerLbl.Size = UDim2.fromOffset(194, 24)
dailyTimerLbl.BackgroundTransparency = 1
dailyTimerLbl.Font = FONT_SOFT
dailyTimerLbl.TextXAlignment = Enum.TextXAlignment.Right
dailyTimerLbl.TextColor3 = C.muted
dailyTimerLbl.Text = "Сброс через: --:--:--"
dailyTimerLbl.ZIndex = 48
dailyTimerLbl.Parent = dailyPanel
applyTextOutline(dailyTimerLbl, Color3.fromRGB(6, 12, 22), 1.4, 0.34)
applyTextFit(dailyTimerLbl, 9, 11, false)

local questClaimBusy = false
local function invokeClaimQuest(kind, questId)
	if questClaimBusy or not questId or questId == "" then return end
	questClaimBusy = true
	local ok, res = pcall(function()
		return BattlePassRequest:InvokeServer("ClaimQuest", kind, questId)
	end)
	questClaimBusy = false
	if ok and typeof(res) == "table" then
		if res.Success then
			currentSnapshot = res
			statusLbl.Text = tostring(res.Message or "Звёзды получены!")
			statusLbl.TextColor3 = C.green
			spawnAtlasBurst(panel, UDim2.new(0.5, 0, 0.5, 0), kind == "Weekly")
			showToast(res.Message or "Звёзды получены!")
			renderAll()
		else
			statusLbl.Text = tostring(res.Message or "Не удалось забрать")
			statusLbl.TextColor3 = C.muted
		end
	end
end

local function invokeClaimBonus(kind)
	if questClaimBusy then return end
	questClaimBusy = true
	local ok, res = pcall(function()
		return BattlePassRequest:InvokeServer("ClaimBonus", kind)
	end)
	questClaimBusy = false
	if ok and typeof(res) == "table" then
		if res.Success then
			currentSnapshot = res
			statusLbl.Text = tostring(res.Message or "Бонус получен!")
			statusLbl.TextColor3 = C.star
			spawnAtlasBurst(panel, UDim2.new(0.5, 0, 0.5, 0), true)
			showToast(res.Message or "Бонус получен!")
			renderAll()
		else
			statusLbl.Text = tostring(res.Message or "Бонус пока недоступен")
			statusLbl.TextColor3 = C.muted
		end
	end
end

local dailyCardRefs = {}
for idx = 1, (BattlePassConfig.DAILY_SLOTS_COUNT or 5) do
	local card = Instance.new("Frame")
	card.Name = "DailyQuestCard_" .. tostring(idx)
	card.Position = UDim2.new(0, 12, 0, 40 + (idx - 1) * 53)
	card.Size = UDim2.new(1, -24, 0, 48)
	card.BackgroundColor3 = C.card
	card.BackgroundTransparency = 0.14
	card.BorderSizePixel = 0
	card.ZIndex = 48
	card.Parent = dailyPanel
	addCorner(card, 10)
	local cStroke = addStroke(card, C.stroke, 1, 0.45)

	local iconImg = atlasImg(card, "MiniSnowflake", {
		Position = UDim2.new(0, 8, 0.5, -13),
		Size = UDim2.fromOffset(26, 26),
		ZIndex = 49,
	})
	local textX = HAS_ATLAS and 40 or 10

	local title = Instance.new("TextLabel")
	title.Position = UDim2.new(0, textX, 0, 3)
	title.Size = UDim2.new(1, -(textX + 190), 0, 17)
	title.BackgroundTransparency = 1
	title.Font = FONT_MAIN
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextTruncate = Enum.TextTruncate.AtEnd
	title.TextColor3 = C.text
	title.Text = "Загрузка..."
	title.ZIndex = 49
	title.Parent = card
	applyTextFit(title, 9, 12, false)

	local rewardTag = Instance.new("TextLabel")
	rewardTag.Position = UDim2.new(1, -184, 0, 3)
	rewardTag.Size = UDim2.fromOffset(62, 17)
	rewardTag.BackgroundTransparency = 1
	rewardTag.Font = FONT_MAIN
	rewardTag.TextXAlignment = Enum.TextXAlignment.Right
	rewardTag.TextColor3 = C.star
	rewardTag.Text = string.format("+%d ⭐", BattlePassConfig.DAILY_QUEST_STARS or 120)
	rewardTag.ZIndex = 49
	rewardTag.Parent = card
	applyTextOutline(rewardTag, Color3.fromRGB(16, 12, 2), 1.5, 0.28)
	applyTextFit(rewardTag, 8, 11, false)

	local desc = Instance.new("TextLabel")
	desc.Position = UDim2.new(0, textX, 0, 20)
	desc.Size = UDim2.new(1, -(textX + 130), 0, 14)
	desc.BackgroundTransparency = 1
	desc.Font = FONT_SOFT
	desc.TextXAlignment = Enum.TextXAlignment.Left
	desc.TextTruncate = Enum.TextTruncate.AtEnd
	desc.TextColor3 = C.muted
	desc.Text = ""
	desc.ZIndex = 49
	desc.Parent = card
	applyTextFit(desc, 8, 11, false)

	local pBg = Instance.new("Frame")
	pBg.Position = UDim2.new(0, textX, 0, 36)
	pBg.Size = UDim2.new(1, -(textX + 132), 0, 6)
	pBg.BackgroundColor3 = Color3.fromRGB(8, 14, 24)
	pBg.BorderSizePixel = 0
	pBg.ZIndex = 49
	pBg.Parent = card
	addCorner(pBg, 3)

	local pFill = Instance.new("Frame")
	pFill.Size = UDim2.new(0, 0, 1, 0)
	pFill.BackgroundColor3 = C.free
	pFill.BorderSizePixel = 0
	pFill.ZIndex = 50
	pFill.Parent = pBg
	addCorner(pFill, 3)

	local btn = Instance.new("TextButton")
	btn.Position = UDim2.new(1, -116, 0.5, -15)
	btn.Size = UDim2.fromOffset(108, 30)
	btn.BackgroundColor3 = Color3.fromRGB(30, 44, 62)
	btn.BorderSizePixel = 0
	btn.Font = FONT_MAIN
	btn.TextSize = 10
	btn.TextColor3 = C.muted
	btn.Text = "0 / 1"
	btn.AutoButtonColor = false
	btn.Active = false
	btn.ZIndex = 50
	btn.Parent = card
	addCorner(btn, 8)
	local bStroke = addStroke(btn, C.free, 1, 0.65)
	bStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	applyTextFit(btn, 8, 11, false)

	local ref = {
		Card = card, Stroke = cStroke, Icon = iconImg, Title = title, Desc = desc,
		RewardTag = rewardTag, Fill = pFill, Btn = btn, BtnStroke = bStroke, QuestId = "",
	}
	btn.Activated:Connect(function()
		if btn.Active and ref.QuestId ~= "" then
			invokeClaimQuest("Daily", ref.QuestId)
		end
	end)
	dailyCardRefs[idx] = ref
end

local dailyBonusCard = Instance.new("Frame")
dailyBonusCard.Name = "DailyBonusCard"
dailyBonusCard.Position = UDim2.new(0, 12, 1, -60)
dailyBonusCard.Size = UDim2.new(1, -24, 0, 50)
dailyBonusCard.BackgroundColor3 = Color3.fromRGB(48, 38, 16)
dailyBonusCard.BackgroundTransparency = 0.14
dailyBonusCard.BorderSizePixel = 0
dailyBonusCard.ZIndex = 48
dailyBonusCard.Parent = dailyPanel
addCorner(dailyBonusCard, 10)
local dailyBonusStroke = addStroke(dailyBonusCard, C.star, 1.3, 0.3)
atlasImg(dailyBonusCard, "DoubleStars", {
	Position = UDim2.new(0, 10, 0.5, -13),
	Size = UDim2.fromOffset(28, 26),
	ZIndex = 49,
})

local dailyBonusTitle = Instance.new("TextLabel")
dailyBonusTitle.Position = UDim2.new(0, HAS_ATLAS and 44 or 12, 0, 5)
dailyBonusTitle.Size = UDim2.new(1, -(HAS_ATLAS and 188 or 156), 0, 20)
dailyBonusTitle.BackgroundTransparency = 1
dailyBonusTitle.Font = FONT_MAIN
dailyBonusTitle.TextXAlignment = Enum.TextXAlignment.Left
dailyBonusTitle.TextColor3 = C.star
dailyBonusTitle.Text = string.format("БОНУС 5/5: +%d ⭐", BattlePassConfig.DAILY_BONUS_STARS or 150)
dailyBonusTitle.ZIndex = 49
dailyBonusTitle.Parent = dailyBonusCard
applyTextOutline(dailyBonusTitle, Color3.fromRGB(16, 12, 2), 1.5, 0.28)
applyTextFit(dailyBonusTitle, 9, 13, false)

local dailyBonusSub = Instance.new("TextLabel")
dailyBonusSub.Position = UDim2.new(0, HAS_ATLAS and 44 or 12, 0, 26)
dailyBonusSub.Size = UDim2.new(1, -(HAS_ATLAS and 188 or 156), 0, 17)
dailyBonusSub.BackgroundTransparency = 1
dailyBonusSub.Font = FONT_SOFT
dailyBonusSub.TextXAlignment = Enum.TextXAlignment.Left
dailyBonusSub.TextColor3 = C.muted
dailyBonusSub.Text = "Забрано: 0 / 5 • До 750 ⭐/день"
dailyBonusSub.ZIndex = 49
dailyBonusSub.Parent = dailyBonusCard
applyTextFit(dailyBonusSub, 8, 11, false)

local dailyBonusBtn = Instance.new("TextButton")
dailyBonusBtn.Name = "ClaimDailyBonusButton"
dailyBonusBtn.Position = UDim2.new(1, -134, 0.5, -16)
dailyBonusBtn.Size = UDim2.fromOffset(126, 32)
dailyBonusBtn.BackgroundColor3 = Color3.fromRGB(36, 44, 58)
dailyBonusBtn.BorderSizePixel = 0
dailyBonusBtn.Font = FONT_MAIN
dailyBonusBtn.TextSize = 10
dailyBonusBtn.TextColor3 = C.star
dailyBonusBtn.Text = "0 / 5"
dailyBonusBtn.AutoButtonColor = false
dailyBonusBtn.Active = false
dailyBonusBtn.ZIndex = 50
dailyBonusBtn.Parent = dailyBonusCard
addCorner(dailyBonusBtn, 8)
local dailyBonusBtnStroke = addStroke(dailyBonusBtn, C.star, 1.2, 0.45)
dailyBonusBtnStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
applyTextFit(dailyBonusBtn, 8, 11, false)
dailyBonusBtn.Activated:Connect(function()
	if dailyBonusBtn.Active then
		invokeClaimBonus("Daily")
	end
end)

-- ---- Правая колонка: ЕЖЕНЕДЕЛЬНЫЕ (3) ----
local weeklyPanel = Instance.new("Frame")
weeklyPanel.Name = "WeeklyQuestsPanel"
weeklyPanel.Position = UDim2.new(0, 502, 0, 10)
weeklyPanel.Size = UDim2.new(0, 394, 1, -20) -- 394 x 370 (12+478+12+394+12=908)
weeklyPanel.BackgroundColor3 = Color3.fromRGB(28, 22, 16)
weeklyPanel.BackgroundTransparency = 0.18
weeklyPanel.BorderSizePixel = 0
weeklyPanel.ZIndex = 47
weeklyPanel.Parent = questsPage
addCorner(weeklyPanel, 12)
addStroke(weeklyPanel, C.paid, 1.15, 0.42)

local weeklyHeaderLbl = Instance.new("TextLabel")
weeklyHeaderLbl.Position = UDim2.new(0, 12, 0, 8)
weeklyHeaderLbl.Size = UDim2.fromOffset(204, 24)
weeklyHeaderLbl.BackgroundTransparency = 1
weeklyHeaderLbl.Font = FONT_MAIN
weeklyHeaderLbl.TextXAlignment = Enum.TextXAlignment.Left
weeklyHeaderLbl.TextColor3 = C.paid
weeklyHeaderLbl.Text = string.format("★ ЕЖЕНЕДЕЛЬНЫЕ (%d)", BattlePassConfig.WEEKLY_SLOTS_COUNT or 3)
weeklyHeaderLbl.ZIndex = 48
weeklyHeaderLbl.Parent = weeklyPanel
applyTextOutline(weeklyHeaderLbl, Color3.fromRGB(18, 12, 2), 1.5, 0.30)
applyTextFit(weeklyHeaderLbl, 10, 14, false)

local weeklyTimerLbl = Instance.new("TextLabel")
weeklyTimerLbl.Position = UDim2.new(1, -182, 0, 8)
weeklyTimerLbl.Size = UDim2.fromOffset(170, 24)
weeklyTimerLbl.BackgroundTransparency = 1
weeklyTimerLbl.Font = FONT_SOFT
weeklyTimerLbl.TextXAlignment = Enum.TextXAlignment.Right
weeklyTimerLbl.TextColor3 = C.muted
weeklyTimerLbl.Text = string.format("Неделя 1/%d • --д --:--:--", tonumber(BattlePassConfig.WEEKS_PER_SEASON) or 3)
weeklyTimerLbl.ZIndex = 48
weeklyTimerLbl.Parent = weeklyPanel
applyTextOutline(weeklyTimerLbl, Color3.fromRGB(10, 8, 4), 1.4, 0.34)
applyTextFit(weeklyTimerLbl, 9, 11, false)

local weeklyCardRefs = {}
for idx = 1, (BattlePassConfig.WEEKLY_SLOTS_COUNT or 3) do
	local card = Instance.new("Frame")
	card.Name = "WeeklyQuestCard_" .. tostring(idx)
	card.Position = UDim2.new(0, 12, 0, 40 + (idx - 1) * 88)
	card.Size = UDim2.new(1, -24, 0, 78)
	card.BackgroundColor3 = Color3.fromRGB(36, 28, 18)
	card.BackgroundTransparency = 0.14
	card.BorderSizePixel = 0
	card.ZIndex = 48
	card.Parent = weeklyPanel
	addCorner(card, 12)
	local cStroke = addStroke(card, C.paid, 1.1, 0.55)

	local iconImg = atlasImg(card, "GoldStarBadge", {
		Position = UDim2.new(0, 10, 0.5, -17),
		Size = UDim2.fromOffset(34, 34),
		ZIndex = 49,
	})
	local textX = HAS_ATLAS and 52 or 12

	local title = Instance.new("TextLabel")
	title.Position = UDim2.new(0, textX, 0, 7)
	title.Size = UDim2.new(1, -(textX + 114), 0, 19)
	title.BackgroundTransparency = 1
	title.Font = FONT_MAIN
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextTruncate = Enum.TextTruncate.AtEnd
	title.TextColor3 = C.text
	title.Text = "Загрузка..."
	title.ZIndex = 49
	title.Parent = card
	applyTextFit(title, 9, 13, false)

	local desc = Instance.new("TextLabel")
	desc.Position = UDim2.new(0, textX, 0, 26)
	desc.Size = UDim2.new(1, -(textX + 114), 0, 25)
	desc.BackgroundTransparency = 1
	desc.Font = FONT_SOFT
	desc.TextXAlignment = Enum.TextXAlignment.Left
	desc.TextYAlignment = Enum.TextYAlignment.Top
	desc.TextColor3 = C.muted
	desc.Text = ""
	desc.ZIndex = 49
	desc.Parent = card
	applyTextFit(desc, 8, 11, true)

	local pBg = Instance.new("Frame")
	pBg.Position = UDim2.new(0, textX, 0, 55)
	pBg.Size = UDim2.new(1, -(textX + 114), 0, 14)
	pBg.BackgroundColor3 = Color3.fromRGB(12, 14, 22)
	pBg.BorderSizePixel = 0
	pBg.ZIndex = 49
	pBg.Parent = card
	addCorner(pBg, 7)

	local pFill = Instance.new("Frame")
	pFill.Size = UDim2.new(0, 0, 1, 0)
	pFill.BackgroundColor3 = C.paid
	pFill.BorderSizePixel = 0
	pFill.ZIndex = 50
	pFill.Parent = pBg
	addCorner(pFill, 7)

	local pLbl = Instance.new("TextLabel")
	pLbl.Position = UDim2.new(0, 4, 0, 0)
	pLbl.Size = UDim2.new(1, -8, 1, 0)
	pLbl.BackgroundTransparency = 1
	pLbl.Font = FONT_MAIN
	pLbl.TextColor3 = Color3.new(1, 1, 1)
	pLbl.Text = "0 / 1"
	pLbl.ZIndex = 51
	pLbl.Parent = pBg
	applyTextOutline(pLbl, Color3.fromRGB(10, 8, 2), 1.5, 0.22)
	applyTextFit(pLbl, 8, 10, false)

	local rewardTag = Instance.new("TextLabel")
	rewardTag.Position = UDim2.new(1, -106, 0, 9)
	rewardTag.Size = UDim2.fromOffset(96, 21)
	rewardTag.BackgroundTransparency = 1
	rewardTag.Font = FONT_MAIN
	rewardTag.TextXAlignment = Enum.TextXAlignment.Center
	rewardTag.TextColor3 = C.star
	rewardTag.Text = string.format("+%d ⭐", BattlePassConfig.WEEKLY_QUEST_STARS or 700)
	rewardTag.ZIndex = 49
	rewardTag.Parent = card
	applyTextOutline(rewardTag, Color3.fromRGB(16, 12, 2), 1.5, 0.26)
	applyTextFit(rewardTag, 10, 13, false)

	local btn = Instance.new("TextButton")
	btn.Position = UDim2.new(1, -106, 0, 34)
	btn.Size = UDim2.fromOffset(96, 32)
	btn.BackgroundColor3 = Color3.fromRGB(46, 38, 24)
	btn.BorderSizePixel = 0
	btn.Font = FONT_MAIN
	btn.TextSize = 10
	btn.TextColor3 = C.muted
	btn.Text = "В процессе"
	btn.AutoButtonColor = false
	btn.Active = false
	btn.ZIndex = 50
	btn.Parent = card
	addCorner(btn, 8)
	local bStroke = addStroke(btn, C.paid, 1, 0.6)
	bStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	applyTextFit(btn, 8, 11, false)

	local ref = {
		Card = card, Stroke = cStroke, Icon = iconImg, Title = title, Desc = desc,
		RewardTag = rewardTag, Fill = pFill, ProgLbl = pLbl, Btn = btn, BtnStroke = bStroke, QuestId = "",
	}
	btn.Activated:Connect(function()
		if btn.Active and ref.QuestId ~= "" then
			invokeClaimQuest("Weekly", ref.QuestId)
		end
	end)
	weeklyCardRefs[idx] = ref
end

local weeklyBonusCard = Instance.new("Frame")
weeklyBonusCard.Name = "WeeklyBonusCard"
weeklyBonusCard.Position = UDim2.new(0, 12, 1, -60)
weeklyBonusCard.Size = UDim2.new(1, -24, 0, 50)
weeklyBonusCard.BackgroundColor3 = Color3.fromRGB(58, 42, 14)
weeklyBonusCard.BackgroundTransparency = 0.12
weeklyBonusCard.BorderSizePixel = 0
weeklyBonusCard.ZIndex = 48
weeklyBonusCard.Parent = weeklyPanel
addCorner(weeklyBonusCard, 10)
local weeklyBonusStroke = addStroke(weeklyBonusCard, C.paid, 1.4, 0.25)

local weeklyBonusTitle = Instance.new("TextLabel")
weeklyBonusTitle.Position = UDim2.new(0, 12, 0, 5)
weeklyBonusTitle.Size = UDim2.new(1, -150, 0, 20)
weeklyBonusTitle.BackgroundTransparency = 1
weeklyBonusTitle.Font = FONT_MAIN
weeklyBonusTitle.TextXAlignment = Enum.TextXAlignment.Left
weeklyBonusTitle.TextColor3 = C.star
weeklyBonusTitle.Text = string.format("БОНУС 3/3: +%d ⭐", BattlePassConfig.WEEKLY_BONUS_STARS or 650)
weeklyBonusTitle.ZIndex = 49
weeklyBonusTitle.Parent = weeklyBonusCard
applyTextOutline(weeklyBonusTitle, Color3.fromRGB(16, 12, 2), 1.5, 0.28)
applyTextFit(weeklyBonusTitle, 9, 13, false)

local weeklyBonusSub = Instance.new("TextLabel")
weeklyBonusSub.Position = UDim2.new(0, 12, 0, 26)
weeklyBonusSub.Size = UDim2.new(1, -150, 0, 17)
weeklyBonusSub.BackgroundTransparency = 1
weeklyBonusSub.Font = FONT_SOFT
weeklyBonusSub.TextXAlignment = Enum.TextXAlignment.Left
weeklyBonusSub.TextColor3 = C.muted
weeklyBonusSub.Text = "Забрано: 0 / 3 • До 2 750 ⭐/нед."
weeklyBonusSub.ZIndex = 49
weeklyBonusSub.Parent = weeklyBonusCard
applyTextFit(weeklyBonusSub, 8, 11, false)

local weeklyBonusBtn = Instance.new("TextButton")
weeklyBonusBtn.Name = "ClaimWeeklyBonusButton"
weeklyBonusBtn.Position = UDim2.new(1, -132, 0.5, -16)
weeklyBonusBtn.Size = UDim2.fromOffset(124, 32)
weeklyBonusBtn.BackgroundColor3 = Color3.fromRGB(46, 38, 22)
weeklyBonusBtn.BorderSizePixel = 0
weeklyBonusBtn.Font = FONT_MAIN
weeklyBonusBtn.TextSize = 10
weeklyBonusBtn.TextColor3 = C.star
weeklyBonusBtn.Text = "0 / 3"
weeklyBonusBtn.AutoButtonColor = false
weeklyBonusBtn.Active = false
weeklyBonusBtn.ZIndex = 50
weeklyBonusBtn.Parent = weeklyBonusCard
addCorner(weeklyBonusBtn, 8)
local weeklyBonusBtnStroke = addStroke(weeklyBonusBtn, C.paid, 1.2, 0.4)
weeklyBonusBtnStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
applyTextFit(weeklyBonusBtn, 8, 11, false)
weeklyBonusBtn.Activated:Connect(function()
	if weeklyBonusBtn.Active then
		invokeClaimBonus("Weekly")
	end
end)

local function selectTab(idx)
	rewardsPage.Visible = (idx == 1)
	questsPage.Visible = (idx == 2)
	legendFree.Visible = (idx == 1)
	legendPaid.Visible = (idx == 1)
	goContractsBtn.Visible = (idx == 2)
	if idx == 1 then
		tabRewardsBtn.BackgroundColor3 = Color3.fromRGB(24, 58, 86)
		tabRewardsLbl.TextColor3 = C.free
		trStroke.Transparency = 0.25
		tabQuestsBtn.BackgroundColor3 = C.cardDark
		tabQuestsLbl.TextColor3 = C.muted
		tqStroke.Transparency = 0.65
	else
		tabQuestsBtn.BackgroundColor3 = Color3.fromRGB(58, 46, 18)
		tabQuestsLbl.TextColor3 = C.star
		tqStroke.Transparency = 0.25
		tabRewardsBtn.BackgroundColor3 = C.cardDark
		tabRewardsLbl.TextColor3 = C.muted
		trStroke.Transparency = 0.65
	end
end
tabRewardsBtn.Activated:Connect(function() selectTab(1) end)
tabQuestsBtn.Activated:Connect(function() selectTab(2) end)

-- =========================================================================
-- ОТРИСОВКА СОСТОЯНИЯ
-- =========================================================================
local function formatTime(sec)
	sec = math.max(0, math.floor(tonumber(sec) or 0))
	return string.format("%02d:%02d:%02d", math.floor(sec / 3600), math.floor((sec % 3600) / 60), sec % 60)
end

local function formatDaysTime(sec)
	if LocalizationConfig and LocalizationConfig.FormatDuration then
		return LocalizationConfig.FormatDuration(currentLang(), sec)
	end
	sec = math.max(0, math.floor(tonumber(sec) or 0))
	local d = math.floor(sec / 86400)
	local rem = sec % 86400
	if d > 0 then
		return string.format("%dd %02d:%02d:%02d", d, math.floor(rem / 3600), math.floor((rem % 3600) / 60), rem % 60)
	end
	return formatTime(rem)
end

local lastSecondsToNextDay = 0
local lastSecondsToNextWeek = 0
local lastSecondsToNextSeason = 0
local lastProSecondsLeft = 0
local lastTickClock = os.clock()
local lastAutoRefreshAt = 0
local currentBarTween = nil

local function applyCellButtonVisual(ui, mode, labelText, bgColor, textColor)
	if mode == "claim" and HAS_ATLAS and ui.BtnArt then
		ui.Button.BackgroundTransparency = 1
		ui.Button.Text = ""
		ui.BtnArt.Visible = true
		ui.BtnLabel.Visible = true
		ui.BtnLabel.Text = labelText
		ui.BtnStroke.Transparency = 1
	else
		ui.Button.BackgroundTransparency = 0
		ui.Button.BackgroundColor3 = bgColor
		ui.Button.TextColor3 = textColor
		ui.Button.Text = labelText
		if ui.BtnArt then ui.BtnArt.Visible = false end
		if ui.BtnLabel then ui.BtnLabel.Visible = false end
		ui.BtnStroke.Transparency = 0.55
	end
end

renderAll = function()
	local snap = currentSnapshot
	if not snap then return end
	local lvl = tonumber(snap.Level) or 0
	local hasPro = (snap.HasPremiumPass == true)
	local readyTotal = tonumber(snap.ReadyCount) or 0
	local readyRewards = tonumber(snap.ReadyRewardsCount) or 0
	local readyQuests = tonumber(snap.ReadyQuestsCount) or 0

	lastSecondsToNextDay = tonumber(snap.SecondsToNextDay) or 0
	lastSecondsToNextWeek = tonumber(snap.SecondsToNextWeek) or 0
	lastSecondsToNextSeason = tonumber(snap.SecondsToNextSeason) or 0
	lastProSecondsLeft = hasPro and math.max(0, tonumber(snap.PremiumPassSecondsLeft) or 0) or 0
	lastTickClock = os.clock()

	qTitle.Text = tr("bp.hud_title", "BATTLE PASS")
	qSub.Text = tr("bp.hud_level", "Lv. %d/%d", lvl, BattlePassConfig.MAX_LEVEL)
	qBadge.Visible = readyTotal > 0
	qBadge.Text = tostring(readyTotal)
	titleLbl.Text = HAS_ATLAS and tr("bp.window_title", "NEW YEAR BATTLE PASS") or ("🎄 " .. tr("bp.window_title", "NEW YEAR BATTLE PASS"))
	tabRewardsLbl.Text = tr("bp.tab_rewards", "REWARDS (1-%d)", BattlePassConfig.MAX_LEVEL)
	tabQuestsLbl.Text = readyQuests > 0
		and (tr("bp.tab_quests", "QUESTS (%d + %d)", tonumber(snap.DailySlotsCount) or 5, tonumber(snap.WeeklySlotsCount) or 3) .. " • " .. tostring(readyQuests))
		or tr("bp.tab_quests", "QUESTS (%d + %d)", tonumber(snap.DailySlotsCount) or 5, tonumber(snap.WeeklySlotsCount) or 3)
	legendFree.Text = tr("bp.legend_free", "● Free track")
	lblFreeRow.Text = tr("bp.row_free", "FREE\nTRACK")
	lblLvlRow.Text = tr("bp.row_level", "LEVEL")
	goContractsBtn.Text = tr("bp.go_contracts", "Contracts →")
	local dClaimed = tonumber(snap.DailyClaimedCount) or 0
	local dSlotsN = tonumber(snap.DailySlotsCount) or 5
	local wClaimed = tonumber(snap.WeeklyClaimedCount) or 0
	local wSlotsN = tonumber(snap.WeeklySlotsCount) or 3
	dailyHeaderLbl.Text = tr("bp.daily_header", "DAILY (%d/%d)", dClaimed, dSlotsN, tonumber(snap.DailyQuestStars) or 120, tonumber(snap.DailyBonusStars) or 150, dSlotsN, dSlotsN)
	weeklyHeaderLbl.Text = tr("bp.weekly_header", "WEEKLY (%d/%d)", tonumber(snap.WeekInSeason) or 1, tonumber(snap.WeeksInSeason) or 3, wClaimed, wSlotsN, tonumber(snap.WeeklyQuestStars) or 700, tonumber(snap.WeeklyBonusStars) or 650, wSlotsN, wSlotsN)

	local weeksInSeason = tonumber(snap.WeeksInSeason) or tonumber(BattlePassConfig.WEEKS_PER_SEASON) or 3
	resetLbl.Text = tr("bp.season_timer", "SEASON %d • %s", tonumber(snap.SeasonNumber) or 1, formatDaysTime(lastSecondsToNextSeason))
		.. "\n" .. tr("bp.daily_reset", "Daily reset: %s", formatTime(lastSecondsToNextDay))
	dailyTimerLbl.Text = tr("bp.daily_sub", "Resets in %s  •  Up to %s ⭐ per day", formatTime(lastSecondsToNextDay), BattlePassConfig.FormatNumber((tonumber(snap.DailySlotsCount) or 5) * (tonumber(snap.DailyQuestStars) or 120) + (tonumber(snap.DailyBonusStars) or 150)))
	weeklyTimerLbl.Text = tr("bp.weekly_sub", "Resets in %s  •  Goal: %dd / Season: %dd", formatDaysTime(lastSecondsToNextWeek), tonumber(BattlePassConfig.TARGET_COMPLETION_DAYS) or 14, tonumber(BattlePassConfig.SEASON_DURATION_DAYS) or 20)

	levelBadge.Text = tr("bp.level_pill", "LV. %d/%d", lvl, BattlePassConfig.MAX_LEVEL)
	if currentBarTween then
		pcall(function() currentBarTween:Cancel() end)
		currentBarTween = nil
	end
	currentBarTween = TweenService:Create(barFill, TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Size = UDim2.new(math.clamp(tonumber(snap.Progress) or 0, 0, 1), 0, 1, 0),
	})
	currentBarTween:Play()
	if snap.IsMax then
		barText.Text = tr("bp.progress_max", "MAX LEVEL %d!  •  %s ⭐", BattlePassConfig.MAX_LEVEL, BattlePassConfig.FormatNumber(snap.Stars))
	else
		barText.Text = tr("bp.progress_text", "%s / %s  •  Total: %s / %s", tostring(tonumber(snap.StarsInLevel) or 0), tostring(tonumber(snap.StarsNeeded) or 250), BattlePassConfig.FormatNumber(snap.Stars), BattlePassConfig.FormatNumber(snap.TotalStarsCap))
	end

	local price = getProPrice()
	local durDays = getProDurationDays()
	if hasPro then
		local remTxt = formatDaysTime(lastProSecondsLeft)
		legendPaid.Text = tr("bp.legend_paid_active", "● PRO PASS ✓  %s", remTxt)
		lblPaidRow.Text = tr("bp.row_paid_active", "PRO PASS\n%s", remTxt)
		local actTxt = tr("bp.pro_btn_active", "✓ PRO PASS\n%s", remTxt)
		if HAS_ATLAS then
			proBtnLabel.Text = actTxt
			proBtnLabel.TextColor3 = Color3.fromRGB(16, 62, 28)
		else
			proBtn.Text = actTxt
			proBtn.BackgroundColor3 = Color3.fromRGB(36, 128, 76)
			proBtn.TextColor3 = Color3.fromRGB(235, 255, 240)
		end
		proBtn.Active = false
	else
		legendPaid.Text = tr("bp.legend_paid_buy", "● PRO PASS • %d R$ / %dd", price, durDays)
		lblPaidRow.Text = tr("bp.row_paid_buy", "PRO PASS\n%d R$ / %dd", price, durDays)
		local pid = getProProductId()
		local txt = pid > 0 and tr("bp.pro_btn_buy", "PRO PASS • %dd\n%d Robux", durDays, price) or "PRO PASS (SET ID)"
		if HAS_ATLAS then
			proBtnLabel.Text = txt
			proBtnLabel.TextColor3 = Color3.fromRGB(42, 22, 2)
		else
			proBtn.Text = "👑 " .. txt
			proBtn.BackgroundColor3 = C.paid
			proBtn.TextColor3 = Color3.fromRGB(28, 18, 4)
		end
		proBtn.Active = true
	end

	local claimTxt = readyRewards > 0 and tr("bp.claim_all_count", "CLAIM ALL\n(%d)", readyRewards) or tr("bp.claim_all", "CLAIM\nALL")
	if HAS_ATLAS then
		claimAllLabel.Text = claimTxt:gsub("\n", " ")
		if claimAllArt then claimAllArt.ImageTransparency = readyRewards > 0 and 0 or 0.45 end
	else
		claimAllBtn.Text = claimTxt
		claimAllBtn.BackgroundColor3 = readyRewards > 0 and Color3.fromRGB(38, 152, 88) or Color3.fromRGB(40, 56, 72)
	end

	-- Ветка наград 1–30
	for i = 1, BattlePassConfig.MAX_LEVEL do
		local ref = cellRefs[i]
		local unlocked = (i <= lvl)
		ref.NodeLbl.TextColor3 = unlocked and Color3.fromRGB(255, 250, 210) or C.muted
		ref.Line.BackgroundColor3 = unlocked and C.star or Color3.fromRGB(40, 56, 78)
		if ref.NodeArt and HAS_ATLAS then
			BattlePassAtlasConfig.Apply(ref.NodeArt, unlocked and "GoldStarBadge" or "SnowflakeBadge")
			ref.NodeArt.ImageTransparency = unlocked and 0 or 0.35
		elseif ref.NodeStroke then
			ref.NodeWrap.BackgroundColor3 = unlocked and Color3.fromRGB(54, 42, 16) or Color3.fromRGB(22, 34, 52)
			ref.NodeStroke.Color = unlocked and C.star or C.stroke
		end

		-- FREE
		if ref.Free.NameLbl and ref.Free.Spec then
			ref.Free.NameLbl.Text = trReward(ref.Free.Spec.Short or ref.Free.Spec.Title or "")
		end
		if ref.Paid.NameLbl and ref.Paid.Spec then
			ref.Paid.NameLbl.Text = trReward(ref.Paid.Spec.Short or ref.Paid.Spec.Title or "")
		end
		local fClaimed = snap.ClaimedFree and snap.ClaimedFree[tostring(i)] == true
		if fClaimed then
			ref.Free.Cell.Active = false
			ref.Free.Button.Active = false
			if ref.Free.HoverStroke then ref.Free.HoverStroke.Transparency = 1 end
			applyCellButtonVisual(ref.Free, "done", tr("bp.cell_claimed", "✓ CLAIMED"), Color3.fromRGB(24, 58, 52), C.green)
			if ref.Free.GlowHalo then ref.Free.GlowHalo.ImageTransparency = 1 end
			if ref.Free.FrameArt then ref.Free.FrameArt.ImageTransparency = 0.45 end
			if ref.Free.Stroke then ref.Free.Stroke.Transparency = 0.65 end
		elseif unlocked then
			ref.Free.Cell.Active = true
			ref.Free.Button.Active = true
			applyCellButtonVisual(ref.Free, "claim", tr("bp.cell_claim", "CLAIM"), C.free, Color3.fromRGB(8, 22, 34))
			if ref.Free.GlowHalo then ref.Free.GlowHalo.ImageTransparency = 0.18 end
			if ref.Free.FrameArt then ref.Free.FrameArt.ImageTransparency = 0 end
			if ref.Free.Stroke then ref.Free.Stroke.Transparency = 0.08 end
		else
			ref.Free.Cell.Active = true
			ref.Free.Button.Active = true
			applyCellButtonVisual(ref.Free, "lock", tr("bp.cell_level", "LV. %d", i), Color3.fromRGB(28, 38, 56), C.muted)
			if ref.Free.GlowHalo then ref.Free.GlowHalo.ImageTransparency = 1 end
			if ref.Free.FrameArt then ref.Free.FrameArt.ImageTransparency = 0.28 end
			if ref.Free.Stroke then ref.Free.Stroke.Transparency = 0.6 end
		end

		-- PAID (меняем LockedIceCard ↔ GoldCardFrame при покупке Про-Пасса!)
		local pClaimed = snap.ClaimedPaid and snap.ClaimedPaid[tostring(i)] == true
		if ref.Paid.FrameArt and HAS_ATLAS then
			BattlePassAtlasConfig.Apply(ref.Paid.FrameArt, hasPro and "GoldCardFrame" or "LockedIceCard", Enum.ScaleType.Stretch)
		end
		if ref.Paid.LockOverlay then
			ref.Paid.LockOverlay.Visible = (not hasPro)
		end
		if ref.Paid.IconImg then
			ref.Paid.IconImg.ImageTransparency = hasPro and 0 or 0.32
		end

		if pClaimed then
			ref.Paid.Cell.Active = false
			ref.Paid.Button.Active = false
			if ref.Paid.HoverStroke then ref.Paid.HoverStroke.Transparency = 1 end
			applyCellButtonVisual(ref.Paid, "done", tr("bp.cell_claimed", "✓ CLAIMED"), Color3.fromRGB(46, 52, 26), C.green)
			if ref.Paid.GlowHalo then ref.Paid.GlowHalo.ImageTransparency = 1 end
			if ref.Paid.FrameArt then ref.Paid.FrameArt.ImageTransparency = 0.45 end
			if ref.Paid.Stroke then ref.Paid.Stroke.Transparency = 0.65 end
		elseif not hasPro then
			-- Все 30 заблокированных ячеек «ПРО-ПАСС» кликабельны и показывают цену 300 R$
			ref.Paid.Cell.Active = true
			ref.Paid.Button.Active = true
			local lockTxt = HAS_ATLAS and tr("bp.cell_buy_price", "%d R$", price) or ("🔒 " .. tr("bp.cell_buy_price", "%d R$", price))
			applyCellButtonVisual(ref.Paid, "lock", lockTxt, Color3.fromRGB(58, 42, 18), C.paid)
			if ref.Paid.GlowHalo then ref.Paid.GlowHalo.ImageTransparency = unlocked and 0.38 or 1 end
			if ref.Paid.FrameArt then ref.Paid.FrameArt.ImageTransparency = 0.12 end
			if ref.Paid.Stroke then ref.Paid.Stroke.Transparency = 0.45 end
		elseif unlocked then
			ref.Paid.Cell.Active = true
			ref.Paid.Button.Active = true
			applyCellButtonVisual(ref.Paid, "claim", tr("bp.cell_claim", "CLAIM"), C.paid, Color3.fromRGB(28, 18, 4))
			if ref.Paid.GlowHalo then ref.Paid.GlowHalo.ImageTransparency = 0.12 end
			if ref.Paid.FrameArt then ref.Paid.FrameArt.ImageTransparency = 0 end
			if ref.Paid.Stroke then ref.Paid.Stroke.Transparency = 0.05 end
		else
			ref.Paid.Cell.Active = true
			ref.Paid.Button.Active = true
			applyCellButtonVisual(ref.Paid, "lock", tr("bp.cell_level", "LV. %d", i), Color3.fromRGB(36, 32, 24), C.muted)
			if ref.Paid.GlowHalo then ref.Paid.GlowHalo.ImageTransparency = 1 end
			if ref.Paid.FrameArt then ref.Paid.FrameArt.ImageTransparency = 0.28 end
			if ref.Paid.Stroke then ref.Paid.Stroke.Transparency = 0.55 end
		end
	end

	-- Вкладка «Задания»: обновление пулов 5 ежедневных и 3 еженедельных на месте (без пересоздания UI)
	local function updateQuestCard(ref, qData, isWeekly)
		if not qData then
			ref.QuestId = ""
			ref.Title.Text = "—"
			ref.Desc.Text = "Ожидание задания..."
			ref.Fill.Size = UDim2.new(0, 0, 1, 0)
			if ref.ProgLbl then ref.ProgLbl.Text = "0 / 0" end
			ref.Btn.Text = "—"
			ref.Btn.Active = false
			return
		end
		local prog = math.max(0, tonumber(qData.Progress) or 0)
		local target = math.max(1, tonumber(qData.Target) or 1)
		local claimed = (qData.Claimed == true)
		local isReady = (not claimed) and (prog >= target)
		local accentCol = isWeekly and C.paid or C.free

		local qKind = isWeekly and "Weekly" or "Daily"
		ref.QuestId = tostring(qData.Id or "")
		ref.Title.Text = trQuest(qKind, ref.QuestId, "Title", tostring(qData.Title or "Quest"))
		local descTxt = trQuest(qKind, ref.QuestId, "Description", tostring(qData.Description or ""))
		ref.Desc.Text = isWeekly
			and descTxt
			or string.format("%s (%d / %d)", descTxt, prog, target)
		ref.RewardTag.Text = tr("bp.reward_stars_fmt", "+%d ⭐", tonumber(qData.RewardStars) or (isWeekly and 700 or 120))
		ref.Fill.Size = UDim2.new(math.clamp(prog / target, 0, 1), 0, 1, 0)
		ref.Fill.BackgroundColor3 = claimed and C.green or (isReady and C.star or accentCol)
		if ref.ProgLbl then
			ref.ProgLbl.Text = string.format("%d / %d", prog, target)
		end

		if ref.Icon and HAS_ATLAS then
			BattlePassAtlasConfig.Apply(ref.Icon, claimed and "MiniLaurelStar" or (isWeekly and "GoldStarBadge" or "MiniSnowflake"))
		end

		if claimed then
			ref.Stroke.Color = C.green
			ref.Stroke.Transparency = 0.4
			ref.Btn.BackgroundColor3 = Color3.fromRGB(24, 62, 46)
			ref.Btn.TextColor3 = C.green
			ref.Btn.Text = tr("bp.quest_claimed", "✓ CLAIMED")
			ref.Btn.Active = false
			ref.Btn.AutoButtonColor = false
			ref.BtnStroke.Color = C.green
			ref.BtnStroke.Transparency = 0.55
		elseif isReady then
			ref.Stroke.Color = C.star
			ref.Stroke.Transparency = 0.08
			ref.Btn.BackgroundColor3 = isWeekly and Color3.fromRGB(245, 178, 28) or Color3.fromRGB(46, 176, 98)
			ref.Btn.TextColor3 = isWeekly and Color3.fromRGB(40, 22, 2) or Color3.new(1, 1, 1)
			ref.Btn.Text = tr("bp.cell_claim", "CLAIM")
			ref.Btn.Active = true
			ref.Btn.AutoButtonColor = true
			ref.BtnStroke.Color = C.star
			ref.BtnStroke.Transparency = 0.05
		else
			ref.Stroke.Color = isWeekly and C.paid or C.stroke
			ref.Stroke.Transparency = 0.52
			ref.Btn.BackgroundColor3 = isWeekly and Color3.fromRGB(46, 38, 24) or Color3.fromRGB(28, 42, 60)
			ref.Btn.TextColor3 = C.muted
			ref.Btn.Text = string.format("%d / %d", prog, target)
			ref.Btn.Active = false
			ref.Btn.AutoButtonColor = false
			ref.BtnStroke.Color = accentCol
			ref.BtnStroke.Transparency = 0.65
		end
	end

	local dailyList = typeof(snap.DailyQuests) == "table" and snap.DailyQuests or {}
	for idx, ref in ipairs(dailyCardRefs) do
		updateQuestCard(ref, dailyList[idx], false)
	end

	local weeklyList = typeof(snap.WeeklyQuests) == "table" and snap.WeeklyQuests or {}
	for idx, ref in ipairs(weeklyCardRefs) do
		updateQuestCard(ref, weeklyList[idx], true)
	end

	-- Бонус 5/5 (Ежедневные)
	local dc = tonumber(snap.DailyClaimedCount) or 0
	local dSlots = tonumber(snap.DailySlotsCount) or 5
	local dQuestStars = tonumber(snap.DailyQuestStars) or 120
	local dBonusStars = tonumber(snap.DailyBonusStars) or 150
	dailyBonusTitle.Text = tr("bp.bonus_daily_title", "DAILY BONUS %d/%d", dSlots, dSlots) .. string.format(": +%d ⭐", dBonusStars)
	dailyBonusSub.Text = tr("bp.bonus_progress", "DONE %d/%d", dc, dSlots) .. string.format(" • %s ⭐", BattlePassConfig.FormatNumber(dSlots * dQuestStars + dBonusStars))
	if snap.DailyBonusClaimed then
		dailyBonusBtn.Text = tr("bp.bonus_claimed", "✓ BONUS CLAIMED")
		dailyBonusBtn.BackgroundColor3 = Color3.fromRGB(24, 62, 46)
		dailyBonusBtn.TextColor3 = C.green
		dailyBonusBtn.Active = false
		dailyBonusBtn.AutoButtonColor = false
		dailyBonusStroke.Color = C.green
		dailyBonusBtnStroke.Color = C.green
	elseif snap.DailyBonusReady then
		dailyBonusBtn.Text = tr("bp.bonus_claim", "CLAIM +%d ⭐", dBonusStars)
		dailyBonusBtn.BackgroundColor3 = Color3.fromRGB(245, 184, 34)
		dailyBonusBtn.TextColor3 = Color3.fromRGB(40, 22, 2)
		dailyBonusBtn.Active = true
		dailyBonusBtn.AutoButtonColor = true
		dailyBonusStroke.Color = C.star
		dailyBonusBtnStroke.Color = Color3.fromRGB(255, 245, 198)
	else
		dailyBonusBtn.Text = string.format("%d / %d", dc, dSlots)
		dailyBonusBtn.BackgroundColor3 = Color3.fromRGB(36, 44, 58)
		dailyBonusBtn.TextColor3 = C.star
		dailyBonusBtn.Active = false
		dailyBonusBtn.AutoButtonColor = false
		dailyBonusStroke.Color = C.star
		dailyBonusBtnStroke.Color = C.star
	end

	-- Бонус 3/3 (Еженедельные)
	local wc = tonumber(snap.WeeklyClaimedCount) or 0
	local wSlots = tonumber(snap.WeeklySlotsCount) or 3
	local wQuestStars = tonumber(snap.WeeklyQuestStars) or 700
	local wBonusStars = tonumber(snap.WeeklyBonusStars) or 650
	weeklyBonusTitle.Text = tr("bp.bonus_weekly_title", "WEEKLY BONUS %d/%d", wSlots, wSlots) .. string.format(": +%d ⭐", wBonusStars)
	weeklyBonusSub.Text = tr("bp.bonus_progress", "DONE %d/%d", wc, wSlots) .. string.format(" • %s ⭐", BattlePassConfig.FormatNumber(wSlots * wQuestStars + wBonusStars))
	if snap.WeeklyBonusClaimed then
		weeklyBonusBtn.Text = tr("bp.bonus_claimed", "✓ BONUS CLAIMED")
		weeklyBonusBtn.BackgroundColor3 = Color3.fromRGB(24, 62, 46)
		weeklyBonusBtn.TextColor3 = C.green
		weeklyBonusBtn.Active = false
		weeklyBonusBtn.AutoButtonColor = false
		weeklyBonusStroke.Color = C.green
		weeklyBonusBtnStroke.Color = C.green
	elseif snap.WeeklyBonusReady then
		weeklyBonusBtn.Text = tr("bp.bonus_claim", "CLAIM +%d ⭐", wBonusStars)
		weeklyBonusBtn.BackgroundColor3 = Color3.fromRGB(245, 184, 34)
		weeklyBonusBtn.TextColor3 = Color3.fromRGB(40, 22, 2)
		weeklyBonusBtn.Active = true
		weeklyBonusBtn.AutoButtonColor = true
		weeklyBonusStroke.Color = C.star
		weeklyBonusBtnStroke.Color = Color3.fromRGB(255, 245, 198)
	else
		weeklyBonusBtn.Text = string.format("%d / %d", wc, wSlots)
		weeklyBonusBtn.BackgroundColor3 = Color3.fromRGB(46, 38, 22)
		weeklyBonusBtn.TextColor3 = C.star
		weeklyBonusBtn.Active = false
		weeklyBonusBtn.AutoButtonColor = false
		weeklyBonusStroke.Color = C.paid
		weeklyBonusBtnStroke.Color = C.paid
	end
end

local function refreshSnapshot(scrollToCurrent)
	local ok, res = pcall(function()
		return BattlePassRequest:InvokeServer("Get")
	end)
	if ok and typeof(res) == "table" and res.Success then
		currentSnapshot = res
		renderAll()
		if scrollToCurrent then
			local targetLvl = math.max(1, (tonumber(res.Level) or 0))
			local targetX = math.max(0, (targetLvl - 2) * STEP_X)
			scroll.CanvasPosition = Vector2.new(targetX, 0)
		end
	end
end

-- Состояние открытия окна и зоны у ёлки (без закрытия по клику в фон и без дребезга при «×»)
local isOpenedByRing = false   -- true, только если текущее окно открылось входом в круг
local ringSuppressed = false   -- true, если игрок закрыл окно вручную, стоя внутри круга (сброс при выходе)
local isInsideRing = false     -- текущее состояние HumanoidRootPart игрока относительно круга

local function doesQuickBtnOverlapPanel()
	local cam = workspace.CurrentCamera
	if not cam then return false end
	local vp = cam.ViewportSize
	if vp.X <= 0 or vp.Y <= 0 then return false end
	local scale = panelScale.Scale
	local pw = 932 * scale
	local ph = 578 * scale
	local pLeft = (vp.X - pw) * 0.5 - 8
	local pRight = (vp.X + pw) * 0.5 + 8
	local pTop = (vp.Y - ph) * 0.5 - 8
	local pBottom = (vp.Y + ph) * 0.5 + 8

	-- AnchorPoint кнопки: (0, 1), IgnoreGuiInset = true
	local qW = quickBtn.Size.X.Offset
	local qH = quickBtn.Size.Y.Offset
	local qLeft = quickBtn.Position.X.Scale * vp.X + quickBtn.Position.X.Offset
	local qBottom = quickBtn.Position.Y.Scale * vp.Y + quickBtn.Position.Y.Offset
	local qRight = qLeft + qW
	local qTop = qBottom - qH

	return not (qRight <= pLeft or qLeft >= pRight or qBottom <= pTop or qTop >= pBottom)
end

syncQuickButtonLayer = function()
	if not panel.Visible then
		hudBtnGui.DisplayOrder = 34
		quickBtn.Visible = true
		return
	end
	if doesQuickBtnOverlapPanel() then
		-- На узких экранах (напр. 1280x720) прячем кнопку, чтобы она не просвечивала сквозь стекло окна
		hudBtnGui.DisplayOrder = 34
		quickBtn.Visible = false
	else
		-- На широких экранах оставляем кнопку кликабельной поверх затемнения для повторного нажатия (закрытия)
		hudBtnGui.DisplayOrder = 66
		quickBtn.Visible = true
	end
end

local function openPanel(source)
	if not panel.Visible then
		isOpenedByRing = (source == "ring")
	end
	shade.Visible = true
	panel.Visible = true
	syncQuickButtonLayer()
	refreshSnapshot(true)
end

local function closePanel(isManual)
	if currentBarTween then
		pcall(function() currentBarTween:Cancel() end)
		currentBarTween = nil
	end
	shade.Visible = false
	panel.Visible = false
	isOpenedByRing = false
	if isManual and isInsideRing then
		-- Не переоткрываем окно в ту же миллисекунду, пока игрок остаётся внутри круга
		ringSuppressed = true
	end
	syncQuickButtonLayer()
end

-- Осознанное закрытие/переключение ТОЛЬКО по кнопке в HUD, по «×» в шапке или выходом из круга.
-- Закрытие по клику на фон (shade.Activated) полностью удалено.
quickBtn.Activated:Connect(function()
	if panel.Visible then
		closePanel(true)
	else
		openPanel("hud")
	end
end)
closeBtn.Activated:Connect(function()
	closePanel(true)
end)

claimAllBtn.Activated:Connect(function()
	local res = BattlePassRequest:InvokeServer("ClaimAll")
	if typeof(res) == "table" and res.Success then
		currentSnapshot = res
		statusLbl.Text = trToast(tostring(res.Message or "Done!"))
		statusLbl.TextColor3 = C.green
		spawnAtlasBurst(panel, UDim2.new(0.5, 0, 0.5, 0), true)
		showToast(res.Message or "Done!")
		renderAll()
	elseif typeof(res) == "table" then
		statusLbl.Text = tostring(res.Message or "Нет наград")
		statusLbl.TextColor3 = C.muted
	end
end)

proBtn.Activated:Connect(triggerProPassPurchase)

goContractsBtn.Activated:Connect(function()
	closePanel(true)
	local reqEv = playerGui:FindFirstChild("OpenContractsModalBindable")
	if reqEv and reqEv:IsA("BindableEvent") then
		reqEv:Fire()
	else
		showToast("Открой кнопку «КОНТРАКТЫ И ДЕНЬ» слева вверху!")
	end
end)

BattlePassEvent.OnClientEvent:Connect(function(kind, payload)
	if kind == "Open" then
		openPanel("prompt")
	elseif kind == "Updated" and typeof(payload) == "table" and payload.Success then
		currentSnapshot = payload
		renderAll()
	elseif kind == "Toast" then
		showToast(tostring(payload or ""))
	end
end)

player:GetAttributeChangedSignal("UpgradeOwned_" .. BattlePassConfig.GAMEPASS_UPGRADE_ID):Connect(function()
	refreshSnapshot(false)
end)

player:GetAttributeChangedSignal("BattlePassProExpiresAt"):Connect(function()
	refreshSnapshot(false)
end)

MarketplaceService.PromptProductPurchaseFinished:Connect(function(userId, productId, wasPurchased)
	if userId ~= player.UserId then return end
	proPromptBusy = false
	local targetProdId = getProProductId()
	if targetProdId <= 0 or tonumber(productId) ~= targetProdId then return end
	if wasPurchased then
		statusLbl.Text = tr("bp.pro_activating", "Payment received! Activating PRO PASS for %d days...", getProDurationDays())
		statusLbl.TextColor3 = C.paid
		task.spawn(function()
			for attempt = 1, 10 do
				task.wait(attempt == 1 and 0.6 or 1.2)
				refreshSnapshot(false)
				if currentSnapshot and currentSnapshot.HasPremiumPass then
					statusLbl.Text = tr("bp.pro_activated", "PRO PASS activated for %d days!", getProDurationDays())
					statusLbl.TextColor3 = C.green
					return
				end
			end
		end)
	end
end)

-- Мгновенное переключение языка EN/UK без перезахода (в открытом и скрытом UI)
local function applyBattlePassLanguageNow()
	qTitle.Text = tr("bp.hud_title", "BATTLE PASS")
	titleLbl.Text = HAS_ATLAS and tr("bp.window_title", "NEW YEAR BATTLE PASS") or ("🎄 " .. tr("bp.window_title", "NEW YEAR BATTLE PASS"))
	tabRewardsLbl.Text = tr("bp.tab_rewards", "REWARDS (1-%d)", BattlePassConfig.MAX_LEVEL)
	legendFree.Text = tr("bp.legend_free", "● Free track")
	lblFreeRow.Text = tr("bp.row_free", "FREE\nTRACK")
	lblLvlRow.Text = tr("bp.row_level", "LEVEL")
	goContractsBtn.Text = tr("bp.go_contracts", "Contracts →")
	if currentSnapshot then
		renderAll()
	else
		local durDays = getProDurationDays()
		local price = getProPrice()
		qSub.Text = tr("bp.hud_level", "Lv. %d/%d", 0, BattlePassConfig.MAX_LEVEL)
		levelBadge.Text = tr("bp.level_pill", "LV. %d/%d", 0, BattlePassConfig.MAX_LEVEL)
		tabQuestsLbl.Text = tr("bp.tab_quests", "QUESTS (%d + %d)", BattlePassConfig.DAILY_SLOTS_COUNT or 5, BattlePassConfig.WEEKLY_SLOTS_COUNT or 3)
		legendPaid.Text = tr("bp.legend_paid_buy", "● PRO PASS • %d R$ / %dd", price, durDays)
		lblPaidRow.Text = tr("bp.row_paid_buy", "PRO PASS\n%d R$ / %dd", price, durDays)
		local proTxt = tr("bp.pro_btn_buy", "PRO PASS • %dd\n%d Robux", durDays, price)
		if HAS_ATLAS then proBtnLabel.Text = proTxt else proBtn.Text = "👑 " .. proTxt end
		local claimTxt = tr("bp.claim_all", "CLAIM\nALL")
		if HAS_ATLAS then claimAllLabel.Text = claimTxt:gsub("\n", " ") else claimAllBtn.Text = claimTxt end
		statusLbl.Text = tr("bp.status_default", "Complete 5 daily & 3 weekly quests — reach Lv. 30 in 14d (season 20d)!")
	end
end

local bpLangConn = player:GetAttributeChangedSignal("Setting_Language"):Connect(applyBattlePassLanguageNow)
local bpVfxConn = player:GetAttributeChangedSignal("Setting_VfxEnabled"):Connect(function()
	local vfxOn = (player:GetAttribute("Setting_VfxEnabled") ~= false)
	qShimmer.Visible = vfxOn
	if not vfxOn and activeShimmerTween then
		pcall(function() activeShimmerTween:Cancel() end)
		activeShimmerTween = nil
	end
end)
gui.Destroying:Connect(function()
	if bpLangConn then bpLangConn:Disconnect(); bpLangConn = nil end
	if bpVfxConn then bpVfxConn:Disconnect(); bpVfxConn = nil end
end)
applyBattlePassLanguageNow()

task.spawn(function()
	while gui.Parent do
		if currentSnapshot then
			local dt = os.clock() - lastTickClock
			local remDay = math.max(0, lastSecondsToNextDay - dt)
			local remWeek = math.max(0, lastSecondsToNextWeek - dt)
			local remSeason = math.max(0, lastSecondsToNextSeason - dt)
			local weeksInSeason = tonumber(currentSnapshot.WeeksInSeason) or tonumber(BattlePassConfig.WEEKS_PER_SEASON) or 3
			resetLbl.Text = tr("bp.season_timer", "SEASON %d • %s", tonumber(currentSnapshot.SeasonNumber) or 1, formatDaysTime(remSeason))
				.. "\n" .. tr("bp.daily_reset", "Daily reset: %s", formatTime(remDay))
			dailyTimerLbl.Text = tr("bp.daily_sub", "Resets in %s  •  Up to %s ⭐ per day", formatTime(remDay), BattlePassConfig.FormatNumber((tonumber(currentSnapshot.DailySlotsCount) or 5) * (tonumber(currentSnapshot.DailyQuestStars) or 120) + (tonumber(currentSnapshot.DailyBonusStars) or 150)))
			weeklyTimerLbl.Text = tr("bp.weekly_sub", "Resets in %s  •  Goal: %dd / Season: %dd", formatDaysTime(remWeek), tonumber(BattlePassConfig.TARGET_COMPLETION_DAYS) or 14, tonumber(BattlePassConfig.SEASON_DURATION_DAYS) or 20)
			local proExpired = false
			if currentSnapshot.HasPremiumPass then
				local remPro = math.max(0, lastProSecondsLeft - dt)
				local remTxt = formatDaysTime(remPro)
				legendPaid.Text = tr("bp.legend_paid_active", "● PRO PASS ✓  %s", remTxt)
				lblPaidRow.Text = tr("bp.row_paid_active", "PRO PASS\n%s", remTxt)
				local actTxt = tr("bp.pro_btn_active", "✓ PRO PASS\n%s", remTxt)
				if HAS_ATLAS then
					proBtnLabel.Text = actTxt
				else
					proBtn.Text = actTxt
				end
				if remPro <= 0 then
					proExpired = true
				end
			end
			if (remDay <= 0 or remWeek <= 0 or remSeason <= 0 or proExpired) and (os.clock() - lastAutoRefreshAt) >= 5 then
				lastAutoRefreshAt = os.clock()
				task.spawn(refreshSnapshot, false)
			end
		end
		task.wait(1)
	end
end)

task.delay(2.5, function()
	if gui.Parent then
		refreshSnapshot(false)
	end
end)


-- =========================================================================
-- КОНТУРНЫЙ КРУГ У ЁЛКИ «Christmas tree» (ТОЧНЫЙ ЭТАЛОН PiggyBankContour / UpgraderContour)
-- Тонкое ледяное неоновое кольцо (64 сегмента по земле Raycast), БЕЗ залитых дисков
-- и БЕЗ кривого BillboardGui над кроной! При входе в круг открывается окно Батл-Пасса.
-- =========================================================================
do
	local RunServiceLoop = game:GetService("RunService")
	local modelName = BattlePassConfig.TREE_MODEL_NAME
	local promptName = "OpenBattlePassPrompt"
	local contourColor = Color3.fromRGB(88, 214, 255) -- эталонный ледяной цвет UpgraderContour
	local count, margin = 64, 1.5
	local center, radius, currentTree = nil, 0, nil
	local elapsed = 2

	-- Удаляем любые старые залитые круги/билборды, если остались на карте
	for _, oldName in ipairs({ "BattlePassContour", "BattlePassRingZone", "BattlePassBillboard" }) do
		local oldObj = workspace:FindFirstChild(oldName)
		if oldObj then oldObj:Destroy() end
	end

	local ringFolder = Instance.new("Folder")
	ringFolder.Name = "BattlePassContour"
	ringFolder.Parent = workspace
	local segments = {}
	for i = 1, count do
		local part = Instance.new("Part")
		part.Name = "Contour"
		part.Anchored = true
		part.CanCollide = false
		part.CanTouch = false
		part.CanQuery = false
		part.CastShadow = false
		part.Material = Enum.Material.Neon
		part.Color = contourColor
		part.Transparency = 1
		part.Parent = ringFolder
		segments[i] = part
	end

	local function hideRing()
		center = nil
		for _, part in ipairs(segments) do
			part.Transparency = 1
		end
	end

	local function findTree()
		local direct = workspace:FindFirstChild(modelName, true)
		if direct and (direct:IsA("Model") or direct:IsA("BasePart")) then
			return direct
		end
		local lower = string.lower(modelName)
		for _, desc in ipairs(workspace:GetDescendants()) do
			if (desc:IsA("Model") or desc:IsA("BasePart")) and string.lower(desc.Name) == lower then
				return desc
			end
		end
		return nil
	end

	local function updateTreeRing()
		local tree = findTree()
		if not tree then
			currentTree = nil
			hideRing()
			return
		end
		currentTree = tree

		-- Отключаем резервный ProximityPrompt и скрываем любой оставшийся старый BillboardGui
		local prompt = tree:FindFirstChild(promptName, true)
		if prompt and prompt:IsA("ProximityPrompt") then
			prompt.Enabled = false
		end
		for _, desc in ipairs(tree:GetDescendants()) do
			if desc:IsA("BillboardGui") and (desc.Name == "BattlePassBillboard" or string.find(desc.Name, "BattlePass", 1, true)) then
				desc.Enabled = false
			end
		end
		local strayRing = workspace:FindFirstChild("BattlePassRingZone")
		if strayRing then strayRing:Destroy() end

		local frame, size
		if tree:IsA("Model") then
			frame, size = tree:GetBoundingBox()
		else
			frame, size = tree.CFrame, tree.Size
		end

		local serverRadius = tree:GetAttribute("BattlePassInteractRadius")
		local serverCenter = tree:GetAttribute("BattlePassInteractCenter")
		radius = math.clamp(math.sqrt(size.X * size.X + size.Z * size.Z) / 2 + margin, 10, 26)
		if type(serverRadius) == "number" and serverRadius > 0 then
			radius = math.clamp(serverRadius, 8, 40)
		end

		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		local exclusions = { tree, ringFolder }
		if player.Character then
			table.insert(exclusions, player.Character)
		end
		params.FilterDescendantsInstances = exclusions

		local startY = frame.Position.Y + size.Y / 2 + 8
		local rayLength = math.max(size.Y + 80, 100)
		local function floorAt(x, z)
			return workspace:Raycast(Vector3.new(x, startY, z), Vector3.new(0, -rayLength, 0), params)
		end

		local ground = floorAt(frame.Position.X, frame.Position.Z)
		if not ground then
			ground = floorAt(frame.Position.X + radius, frame.Position.Z)
		end
		if not ground then
			hideRing()
			return
		end

		local cx, cz = frame.Position.X, frame.Position.Z
		if typeof(serverCenter) == "Vector3" then
			cx, cz = serverCenter.X, serverCenter.Z
		end
		center = Vector3.new(cx, ground.Position.Y, cz)
		local segLen = 2 * radius * math.sin(math.pi / count) + 0.04
		for i, part in ipairs(segments) do
			local angle = (i - 0.5) * 2 * math.pi / count
			local x = center.X + math.cos(angle) * radius
			local z = center.Z + math.sin(angle) * radius
			local hit = floorAt(x, z)
			if hit and hit.Normal.Y >= 0.45 and math.abs(hit.Position.Y - center.Y) <= 8 then
				part.Size = Vector3.new(0.16, 0.065, segLen)
				part.CFrame = CFrame.new(hit.Position + Vector3.new(0, 0.09, 0)) * CFrame.Angles(0, -angle, 0)
				part.Transparency = 0.08
			else
				part.Transparency = 1
			end
		end
	end

	hideRing()

	-- Корректный сброс состояния при респавне / удалении персонажа LocalPlayer
	player.CharacterRemoving:Connect(function()
		local wasOpenedByRing = isOpenedByRing
		isInsideRing = false
		ringSuppressed = false
		if panel.Visible and wasOpenedByRing then
			closePanel(false)
		end
		elapsed = 1
	end)
	player.CharacterAdded:Connect(function()
		isInsideRing = false
		ringSuppressed = false
		elapsed = 1
	end)

	RunServiceLoop.Heartbeat:Connect(function(dt)
		elapsed += dt
		if elapsed >= 1 then
			elapsed = 0
			updateTreeRing()
		end
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local active = false
		if center and currentTree and currentTree.Parent and root and root:IsA("BasePart") and humanoid and humanoid.Health > 0 then
			local delta = root.Position - center
			local horizontal = Vector2.new(delta.X, delta.Z).Magnitude
			local exitMargin = isInsideRing and 0.75 or 0
			active = horizontal <= radius + exitMargin and delta.Y >= -2 and delta.Y <= 10
		end
		if active and not isInsideRing then
			isInsideRing = true
			if not panel.Visible and not ringSuppressed then
				openPanel("ring")
			end
		elseif not active and isInsideRing then
			isInsideRing = false
			ringSuppressed = false
			if panel.Visible and isOpenedByRing then
				closePanel(false)
			end
		end
	end)
end