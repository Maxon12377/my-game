--[[
	CaseClient.lua
	Тип: LocalScript
	Где лежит: StarterGui > [существующий ScreenGui кейсов] > LocalScript напрямую внутри него (script.Parent должен быть ScreenGui)
	Назначение: клиентская часть системы кейсов (окно открытия, каталог кейсов, инвентарь, автопродажа, админ-панель).
]]

-- Namespace the large script state to stay below Luau's 200-local limit.
local CASE_RUNTIME = {}

CASE_RUNTIME.Players = game:GetService("Players")
CASE_RUNTIME.ReplicatedStorage = game:GetService("ReplicatedStorage")

-- Единый модуль адаптации (масштаб, безопасные зоны, поворот экрана)
-- Модуль адаптации. Если его ещё не залили в ReplicatedStorage —
-- игра не должна падать: подставляем пустую заглушку.
CASE_RUNTIME.ResponsiveUI = nil
do
	local mod = CASE_RUNTIME.ReplicatedStorage:FindFirstChild("ResponsiveUI")
	if mod and mod:IsA("ModuleScript") then
		local ok, result = pcall(require, mod)
		CASE_RUNTIME.ResponsiveUI = ok and result or nil
	end
	if not CASE_RUNTIME.ResponsiveUI then
		CASE_RUNTIME.ResponsiveUI = {
			Setup = function() end,
			Attach = function() end,
			ApplySafeArea = function() end,
			GetInfo = function() return {scale = 1} end,
			OnChanged = function() end,
		}
	end
end

CASE_RUNTIME.TweenService = game:GetService("TweenService")
CASE_RUNTIME.HttpService = game:GetService("HttpService")
CASE_RUNTIME.RunService = game:GetService("RunService")
CASE_RUNTIME.UserInputService = game:GetService("UserInputService")

CASE_RUNTIME.player = CASE_RUNTIME.Players.LocalPlayer
CASE_RUNTIME.CasesData = require(CASE_RUNTIME.ReplicatedStorage:WaitForChild("CasesData"))
CASE_RUNTIME.IconsAtlas = require(CASE_RUNTIME.ReplicatedStorage:WaitForChild("IconsAtlas"))

CASE_RUNTIME.OpenCaseEvent = CASE_RUNTIME.ReplicatedStorage:WaitForChild("OpenCaseEvent")
CASE_RUNTIME.EarnMoneyEvent = CASE_RUNTIME.ReplicatedStorage:WaitForChild("EarnMoneyEvent")
CASE_RUNTIME.SelectCaseEvent = CASE_RUNTIME.ReplicatedStorage:WaitForChild("SelectCaseEvent")
CASE_RUNTIME.InventoryEvent = CASE_RUNTIME.ReplicatedStorage:WaitForChild("InventoryEvent")

CASE_RUNTIME.screenGui = script.Parent
CASE_RUNTIME.screenGui.IgnoreGuiInset = false
--safe area (вырез экрана, панель Roblox)
CASE_RUNTIME.ResponsiveUI.ApplySafeArea(CASE_RUNTIME.screenGui)
CASE_RUNTIME.screenGui.ResetOnSpawn = false

--[[ [FIX 16] ПОРЯДОК СЛОЁВ: HUD остаётся позади окон, окна — сверху.

	Порядок между разными ScreenGui задаёт DisplayOrder (ZIndex работает
	только внутри одного GUI). Раскладка проекта:

	    5   fx-слой LiveEngagement            (эффекты, ниже всех)
	    25  UnifiedRightMenuGui               (столбец КЕЙСЫ/ИНВЕНТАРЬ/…)
	    35  LiveEngagementGui                 (плашка события, «КОНТРАКТЫ И ДЕНЬ»)
	    40  ЭТОТ ScreenGui  ← окна кейсов, инвентарь, каталог, админка
	    50  CaseAuctionGui / зоны
	    55  TradeGui
	    60  UpgradeShopGui / UpgraderFactoryGui
	    80  LiveEventAlert (всплывающее уведомление — должно быть поверх)
	    95  PiggyBank
	    120 PlayerProfileGui

	Отсюда: HUD (25 / 35) всегда ПОЗАДИ наших окон (40), а окна остальных
	систем (50+) всегда позади своих же затемнений и поверх нашего HUD.
	Более высокие DisplayOrder у аукциона/трейда/магазина/копилки/профиля
	специально НЕ трогаем — иначе поедет их взаимный порядок (баг 13).

	ZIndex 0 в Studio нам не годится: при нём плашка события (35) и меню (25)
	рисовались ПОВЕРХ каталога, из-за чего в батче 13 приходилось прятать HUD.
	Теперь HUD можно оставить на экране — он просто за окном. ]]
if CASE_RUNTIME.screenGui:IsA("ScreenGui") then
	CASE_RUNTIME.screenGui.DisplayOrder = 40
end

for _, child in ipairs(CASE_RUNTIME.screenGui:GetChildren()) do
	if child:IsA("GuiObject") then
		child.Visible = false
	end
end

function CASE_RUNTIME.emitSfx(soundName, extraArg, extraArg2)
	local sfxEvent = CASE_RUNTIME.ReplicatedStorage:FindFirstChild("PlaySfxEvent")
	if sfxEvent and sfxEvent:IsA("BindableEvent") then
		sfxEvent:Fire(soundName, extraArg, extraArg2)
	end
end

-- =========================================================================
-- ЕДИНАЯ ТЕМА, ЦВЕТА И ХЕЛПЕРЫ ДИЗАЙНА
-- =========================================================================
CASE_RUNTIME.THEME = {
	BgDeep = Color3.fromRGB(13, 16, 24),
	BgCard = Color3.fromRGB(20, 24, 35),
	BgCardSoft = Color3.fromRGB(27, 32, 46),
	BgInput = Color3.fromRGB(33, 39, 56),
	Border = Color3.fromRGB(64, 75, 102),
	BorderSoft = Color3.fromRGB(46, 54, 75),
	TextMain = Color3.fromRGB(244, 247, 255),
	TextMuted = Color3.fromRGB(154, 166, 192),
	Gold = Color3.fromRGB(255, 208, 72),
	Green = Color3.fromRGB(48, 190, 102),
	Blue = Color3.fromRGB(58, 134, 245),
	Cyan = Color3.fromRGB(88, 214, 255),
	Red = Color3.fromRGB(210, 62, 68),
	Orange = Color3.fromRGB(224, 138, 36),
	Purple = Color3.fromRGB(142, 78, 224),
	-- Стекло: прозрачность окон (0 = непрозрачно, 1 = невидимо)
	GlassPanel = 0.34,
}

CASE_RUNTIME.CARD_SURFACE = Color3.fromHex("#111827")

CASE_RUNTIME.RarityColors = {
	["Ширпотреб"] = Color3.fromHex("#64748B"),
	["Армейское"] = Color3.fromHex("#3B82F6"),
	["Армейское качество"] = Color3.fromHex("#3B82F6"),
	["Запрещённое"] = Color3.fromHex("#A855F7"),
	["Запрещенное"] = Color3.fromHex("#A855F7"),
	["Засекреченное"] = Color3.fromHex("#EC4899"),
	["Тайное"] = Color3.fromHex("#EF4444"),
	["Нож/Перчатки"] = Color3.fromHex("#F59E0B"),
	["Нож/перчатки"] = Color3.fromHex("#F59E0B"),
	["Ножи/перчатки"] = Color3.fromHex("#F59E0B"),
	["Нож"] = Color3.fromHex("#F59E0B"),
	["Перчатки"] = Color3.fromHex("#F59E0B"),
	-- В CasesData эта категория используется для ножей/перчаток.
	["Редкий предмет"] = Color3.fromHex("#F59E0B"),
}

CASE_RUNTIME.FONT_MAIN = Enum.Font.GothamMedium
CASE_RUNTIME.FONT_BOLD = Enum.Font.GothamBold
CASE_RUNTIME.FONT_BLACK = Enum.Font.GothamBlack

function CASE_RUNTIME.addCorner(parent, radius)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius or 10)
	c.Parent = parent
	return c
end

function CASE_RUNTIME.addStroke(parent, color, thickness, transparency)
	local s = Instance.new("UIStroke")
	s.Color = color or CASE_RUNTIME.THEME.Border
	s.Thickness = thickness or 1.4
	s.Transparency = transparency or 0.15
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
	return s
end

function CASE_RUNTIME.addGradient(parent, topColor, bottomColor, rotation)
	local g = Instance.new("UIGradient")
	g.Color = ColorSequence.new(topColor, bottomColor)
	g.Rotation = rotation or 90
	g.Parent = parent
	return g
end

function CASE_RUNTIME.addTextStroke(label, thickness, color)
	local s = Instance.new("UIStroke")
	s.Thickness = thickness or 1
	s.Color = color or Color3.fromRGB(9, 13, 22)
	s.Transparency = 0.5
	s.Parent = label
	return s
end

function CASE_RUNTIME.addRarityBottomGlow(parent, color, zIndex, radius)
	local glow = Instance.new("Frame")
	glow.Name = "RarityBottomGlow"
	glow.Size = UDim2.new(1, 0, 1, 0)
	glow.Position = UDim2.new(0, 0, 0, 0)
	glow.BackgroundColor3 = color
	glow.BackgroundTransparency = 0
	glow.BorderSizePixel = 0
	glow.Active = false
	glow.Selectable = false
	glow.ZIndex = zIndex or (parent.ZIndex + 1)
	glow.Parent = parent

	local gradient = Instance.new("UIGradient")
	gradient.Name = "RarityBottomGlowGradient"
	gradient.Rotation = 90
	gradient.Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.new(1, 1, 1))
	gradient.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1), -- верх полностью прозрачен
		NumberSequenceKeypoint.new(1, 0.6), -- внизу остаётся лёгкий цветной отблеск
	})
	gradient.Parent = glow
	CASE_RUNTIME.addCorner(glow, radius or 10)
	return glow
end

function CASE_RUNTIME.addRarityBottomBar(parent, color, zIndex)
	local bar = Instance.new("Frame")
	bar.Name = "RarityBottomBar"
	bar.Size = UDim2.new(1, -12, 0, 4)
	bar.Position = UDim2.new(0, 6, 1, -4)
	bar.BackgroundColor3 = color
	bar.BorderSizePixel = 0
	bar.Active = false
	bar.Selectable = false
	bar.ZIndex = zIndex or (parent.ZIndex + 3)
	bar.Parent = parent
	CASE_RUNTIME.addCorner(bar, 2)
	return bar
end

function CASE_RUNTIME.bindHover(btn, normalColor, hoverColor)
	btn.AutoButtonColor = false
	btn.MouseEnter:Connect(function()
		CASE_RUNTIME.TweenService:Create(btn, TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			BackgroundColor3 = hoverColor
		}):Play()
	end)
	btn.MouseLeave:Connect(function()
		CASE_RUNTIME.TweenService:Create(btn, TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			BackgroundColor3 = normalColor
		}):Play()
	end)
end

--[[ АДАПТИВНЫЙ МАСШТАБ.

	БЫЛ БАГ: нижняя граница 0.58 не давала панели влезть на телефоне.
	Каталог кейсов 1024px шириной при масштабе 0.37 = 379px — на экране 390px
	вылезал за оба края (это и видно на скриншоте «криво в кейсах»).
	Панель открытия на 3 кейса 780px при 0.58 = 452px — та же беда.

	Теперь масштаб считается от САМОГО ШИРОКОГО элемента (1024px):
	на 390px экране 390/1024 ≈ 0.38; с полем 4% берём масштаб ≈ 0.37.
]]
CASE_RUNTIME.uiScale = Instance.new("UIScale")
CASE_RUNTIME.uiScale.Name = "ResponsiveScale"
CASE_RUNTIME.uiScale.Parent = CASE_RUNTIME.screenGui

-- самый широкий элемент интерфейса кейсов (каталог) = 1024px
CASE_RUNTIME.WIDEST_UI = 1024

--[[ РАЗМЕР ПАНЕЛИ ОТКРЫТИЯ КЕЙСА.

	Когда окно кейса открыто, оно масштабируется отдельно от каталога:
	рулетка занимает почти всю ширину на десктопе и целиком помещается
	на телефоне. При закрытии возвращается общий масштаб интерфейса.

	Динамические переменные заставляют updateResponsiveScale учитывать
	ТЕКУЩИЙ режим ×1/×2/×3 и его реальную высоту.
]]
CASE_RUNTIME.widestPanelW = 820
CASE_RUNTIME.tallestPanelH = 600
CASE_RUNTIME.casePanelResponsiveMode = false

function CASE_RUNTIME.updateResponsiveScale()
	local cam = workspace.CurrentCamera
	if not cam then return end
	local vp = cam.ViewportSize
	if vp.X <= 0 or vp.Y <= 0 then return end

	local sc
	if CASE_RUNTIME.casePanelResponsiveMode then
		-- Во время открытия кейса масштабируем само окно, а не каталог:
		-- так широкая рулетка может занять почти всю ширину экрана.
		local byPanelW = (vp.X * 0.96) / CASE_RUNTIME.widestPanelW
		local byPanelH = (vp.Y * 0.95) / CASE_RUNTIME.tallestPanelH
		sc = math.min(byPanelW, byPanelH, 1.08)
	else
		-- Каталог и остальные панели по-прежнему масштабируются от 1024×600.
		local byW = (vp.X * 0.96) / CASE_RUNTIME.WIDEST_UI
		local byH = (vp.Y * 0.94) / 600
		sc = math.min(byW, byH, 1.08)
	end

	sc = math.clamp(sc, 0.30, 1.08)

	CASE_RUNTIME.uiScale.Scale = sc
end

CASE_RUNTIME.updateResponsiveScale()
if workspace.CurrentCamera then
	workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(CASE_RUNTIME.updateResponsiveScale)
end
workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
	if workspace.CurrentCamera then
		CASE_RUNTIME.updateResponsiveScale()
		workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(CASE_RUNTIME.updateResponsiveScale)
	end
end)

--[[ ═══════════════════════════════════════════════════════════════════
	МАСШТАБ ПОСТОЯННЫХ ЭЛЕМЕНТОВ: HUD, кнопка «Заработать», мини-фид, ADMIN PRO.

	БЫЛ БАГ: uiScale подбирается под САМОЕ БОЛЬШОЕ окно (каталог 1024px)
	и на телефоне падает до 0.42–0.52. Окнам это нужно, но HUD и кнопка
	«Заработать» лежат в том же ScreenGui и сжимались вместе с окнами:
	HUD 122×66, подписи 5–6px, кнопка «Заработать» 21px высотой.
	Кроме того, отступы считались в экранных пикселях, а UIScale их
	ещё раз умножал — кнопка вставала не там, где её посчитали.

	Как теперь:
	  chromeK — сколько экранных пикселей приходится на 1 «дизайнерский»
	  пиксель постоянных элементов.
	    • ПК и планшет: chromeK = uiScale.Scale → внешне ничего не меняется;
	    • телефон: не меньше ~0.72 → HUD и кнопки читаемые.
	  Каждому постоянному элементу ставится UIScale «ChromeFix» = chromeK / uiScale.

	Это НЕ та ошибка «двух UIScale», что была в меню: там масштабы
	перемножались случайно. Здесь компенсация пересчитывается из внешнего
	масштаба при каждом его изменении — на экране всегда ровно chromeK.
═══════════════════════════════════════════════════════════════════ ]]

-- ВАЖНО: всё новое лежит в ОДНОЙ таблице Chrome. В главной части скрипта
-- уже почти 200 локальных переменных (жёсткий предел Luau) — каждая лишняя
-- `local` здесь роняла компиляцию всего CaseClient.
CASE_RUNTIME.Chrome = {
	HUD_W = 272, HUD_H = 180, HUD_MARGIN = 18,
	BOOST_W = 324, BOOST_H = 78, BOOST_GAP = 12, BOOST_BOTTOM_EXTRA = 12,
	HUD_TOTAL_W = 608,
	BAR_H = 48,
	EARN_W = 224,        -- исходная ширина кнопки «Заработать»
	EARN_W_MIN = 206,    -- она же рядом с «ОКНО КЕЙСА»
	RESTORE_W = 174,
	BTN_GAP = 8,
	layouts = {},
	barRect = nil,       -- последние прямоугольники в экранных px (нужны мини-фиду)
	hudRect = nil,
	boostCards = {},
	hasActiveBoosts = false,
	boostAbove = false,
}

-- Размер области GUI в экранных пикселях (с учётом выреза на iPhone).
-- AbsoluteSize ScreenGui проверяем на здравый смысл, иначе — размер камеры.
function CASE_RUNTIME.Chrome.guiSize()
	local cam = workspace.CurrentCamera
	local vp = (cam and cam.ViewportSize) or Vector2.new(1280, 720)
	local abs = CASE_RUNTIME.screenGui.AbsoluteSize
	local w = (abs.X > vp.X * 0.6 and abs.X <= vp.X + 1) and abs.X or vp.X
	local h = (abs.Y > vp.Y * 0.6 and abs.Y <= vp.Y + 1) and abs.Y or vp.Y
	return w, h
end

function CASE_RUNTIME.Chrome.k()
	local w, h = CASE_RUNTIME.Chrome.guiSize()
	local sc = math.max(CASE_RUNTIME.uiScale.Scale, 0.05)
	-- На узком экране бусты встают над основным HUD, поэтому масштабируем
	-- по ширине большей карточки; на широком — по общей ширине двух карточек.
	local widthBasis = CASE_RUNTIME.Chrome.HUD_W
	if CASE_RUNTIME.Chrome.hasActiveBoosts then
		widthBasis = CASE_RUNTIME.Chrome.HUD_TOTAL_W
		if w < 560 then
			widthBasis = math.max(CASE_RUNTIME.Chrome.HUD_W, CASE_RUNTIME.Chrome.BOOST_W)
		end
	end
	local widthFit = w * 0.94 / widthBasis
	if w < 560 then
		widthFit = math.max(0.30, (w - 96) * 0.94 / widthBasis)
	end
	local heightFit = h * 0.30 / (CASE_RUNTIME.Chrome.HUD_H + CASE_RUNTIME.Chrome.BOOST_BOTTOM_EXTRA)
	local kMin = math.min(0.74, widthFit, heightFit)
	return math.clamp(math.max(sc, kMin), 0.30, 1.08)
end

-- Всё, что зависит от chromeK, регистрируется здесь и пересчитывается,
-- когда меняется масштаб окон или размер экрана (поворот, ресайз окна).
function CASE_RUNTIME.Chrome.on(fn)
	table.insert(CASE_RUNTIME.Chrome.layouts, fn)
end
function CASE_RUNTIME.Chrome.relayout()
	for _, fn in ipairs(CASE_RUNTIME.Chrome.layouts) do
		local ok, err = pcall(fn)
		if not ok then warn("[CaseClient] раскладка постоянных элементов:", err) end
	end
end
-- Размер шрифта, чтобы надпись влезла в кнопку шириной w («дизайнерские» px).
-- emWidth — ширина надписи в «размерах шрифта» (оценка для GothamBold).
function CASE_RUNTIME.Chrome.fitText(w, emWidth, maxSize, minSize)
	return math.clamp(math.floor((w - 14) / emWidth), minSize, maxSize)
end
-- Высота панели Roblox в экранных px (для границ сверху)
function CASE_RUNTIME.Chrome.safeTop()
	if CASE_RUNTIME.ResponsiveUI and type(CASE_RUNTIME.ResponsiveUI.SafeTop) == "function" then
		local ok, v = pcall(CASE_RUNTIME.ResponsiveUI.SafeTop, 0)
		if ok and type(v) == "number" and v > 0 then return v end
	end
	local inset = 58
	pcall(function()
		local v = game:GetService("GuiService"):GetGuiInset()
		if v and v.Y > 0 then inset = v.Y end
	end)
	return inset
end
CASE_RUNTIME.uiScale:GetPropertyChangedSignal("Scale"):Connect(CASE_RUNTIME.Chrome.relayout)
CASE_RUNTIME.screenGui:GetPropertyChangedSignal("AbsoluteSize"):Connect(CASE_RUNTIME.Chrome.relayout)

-- =========================================================================
-- СПРАЙТЫ СКИНОВ (ЧЕРЕЗ IconsAtlas), МУТАЦИИ И ИЗНОС
-- =========================================================================
function CASE_RUNTIME.applySkinSprite(image, item, preferredCaseId)
	if not image or not item then return false end
	local caseId = preferredCaseId or item.CaseId
	if item.Name and CASE_RUNTIME.IconsAtlas.ApplySkin(image, item.Name, caseId) then
		return true
	end
	if item.Name and CASE_RUNTIME.IconsAtlas.ApplyAny(image, item.Name, caseId) then
		return true
	end
	image.Image = ""
	return false
end

function CASE_RUNTIME.addSkinImage(parent, item, preferredCaseId, imageSize, imagePosition, zIndex, plain)
	local image = Instance.new("ImageLabel")
	image.Name = "SkinImage"
	image.Size = imageSize
	image.Position = imagePosition
	if plain then
		-- [GRID4] «чистый» скин: без тёмной коробки и без своей обводки,
		-- картинка сидит прямо на фоне карточки (один акцент — рамка карточки)
		image.BackgroundTransparency = 1
	else
		image.BackgroundColor3 = Color3.fromRGB(16, 20, 31)
		image.BackgroundTransparency = 0.05
	end
	image.BorderSizePixel = 0
	image.ZIndex = zIndex or 8

	CASE_RUNTIME.applySkinSprite(image, item, preferredCaseId)

	image.Parent = parent
	if not plain then
		CASE_RUNTIME.addCorner(image, 8)
		CASE_RUNTIME.addStroke(image, CASE_RUNTIME.RarityColors[item.Rarity] or CASE_RUNTIME.THEME.Border, 1.25, 0.2)
	end
	return image
end

CASE_RUNTIME.WearFallbackMeta = {
	FN = { Name = "Factory New (FN)", Short = "FN", Multiplier = 1.50, Color = Color3.fromRGB(102, 248, 162) },
	MW = { Name = "Minimal Wear (MW)", Short = "MW", Multiplier = 1.20, Color = Color3.fromRGB(122, 218, 255) },
	FT = { Name = "Field-Tested (FT)", Short = "FT", Multiplier = 1.00, Color = Color3.fromRGB(228, 234, 246) },
	WW = { Name = "Well-Worn (WW)", Short = "WW", Multiplier = 0.75, Color = Color3.fromRGB(255, 196, 92) },
	BS = { Name = "Battle-Scarred (BS)", Short = "BS", Multiplier = 0.55, Color = Color3.fromRGB(245, 118, 108) },
}

CASE_RUNTIME.WEAR_ORDER = { "FN", "MW", "FT", "WW", "BS" }

function CASE_RUNTIME.resolveWearColor(wearColor, wearId)
	if typeof(wearColor) == "Color3" then
		return wearColor
	end
	if typeof(wearColor) == "table" and #wearColor >= 3 then
		return Color3.new(
			math.clamp(tonumber(wearColor[1]) or 1, 0, 1),
			math.clamp(tonumber(wearColor[2]) or 1, 0, 1),
			math.clamp(tonumber(wearColor[3]) or 1, 0, 1)
		)
	end
	local meta = CASE_RUNTIME.WearFallbackMeta[tostring(wearId or "")]
	return meta and meta.Color or Color3.fromRGB(215, 224, 242)
end

function CASE_RUNTIME.getWear(item)
	if typeof(item) ~= "table" then return nil end
	local wearId = tostring(item.WearId or item.WearShort or "")
	local meta = CASE_RUNTIME.WearFallbackMeta[wearId]
	local name = tostring(item.WearName or (meta and meta.Name) or "")
	local short = tostring(item.WearShort or (meta and meta.Short) or wearId)
	local mult = tonumber(item.WearMultiplier) or (meta and meta.Multiplier)
	if name == "" and short == "" and not mult then
		return nil
	end
	return {
		Id = wearId,
		Name = name ~= "" and name or short,
		Short = short ~= "" and short or wearId,
		Multiplier = mult or 1,
		Color = CASE_RUNTIME.resolveWearColor(item.WearColor, wearId),
	}
end

function CASE_RUNTIME.makePreviewItemWithWear(baseItem, wearId)
	local meta = CASE_RUNTIME.WearFallbackMeta[wearId] or CASE_RUNTIME.WearFallbackMeta.FT
	local copy = {}
	for k, v in pairs(baseItem) do
		copy[k] = v
	end
	if not copy.WearId and not copy.WearShort then
		copy.WearId = wearId
		copy.WearShort = meta.Short
		copy.WearName = meta.Name
		copy.WearMultiplier = meta.Multiplier
		copy.WearColor = meta.Color
		local basePrice = tonumber(copy.Price) or 0
		local mutMult = tonumber(copy.MutationMultiplier) or 1
		copy.Price = math.max(1, math.floor(basePrice * meta.Multiplier * mutMult + 0.5))
	end
	return copy
end

function CASE_RUNTIME.applyWearVisual(parent, item, zIndex, compactBadge)
	local wear = CASE_RUNTIME.getWear(item)
	if not wear or not parent then return end

	local oldWearBadge = parent:FindFirstChild("WearBadge")
	if oldWearBadge then oldWearBadge:Destroy() end

	local badge = Instance.new("TextLabel")
	badge.Name = "WearBadge"
	badge.AnchorPoint = Vector2.new(0, 0)
	badge.Position = UDim2.new(0, 3, 0, 3)
	badge.Size = compactBadge and UDim2.new(0, 30, 0, 13) or UDim2.new(0, 38, 0, 15)
	badge.BackgroundColor3 = Color3.fromRGB(11, 14, 21)
	badge.BackgroundTransparency = 0.12
	badge.BorderSizePixel = 0
	badge.Font = CASE_RUNTIME.FONT_BOLD
	badge.TextSize = compactBadge and 8 or 9
	badge.TextColor3 = wear.Color
	badge.Text = wear.Short
	badge.TextTruncate = Enum.TextTruncate.AtEnd
	badge.ZIndex = zIndex or 19
	badge.Parent = parent
	CASE_RUNTIME.addCorner(badge, 4)
	CASE_RUNTIME.addStroke(badge, wear.Color, 1, 0.18)
end

CASE_RUNTIME.MutationFallbackColors = {
	Dark = Color3.fromRGB(125, 130, 165),
	Light = Color3.fromRGB(220, 240, 255),
	Holy = Color3.fromRGB(255, 215, 105),
	Impulsive = Color3.fromRGB(255, 105, 75),
	Rainbow = Color3.fromRGB(205, 95, 255),
	Unknown = Color3.fromRGB(85, 245, 220),
}

function CASE_RUNTIME.getMutation(item)
	if not item then return nil end
	local multiplier = tonumber(item.MutationMultiplier) or 1
	local mutationId = item.MutationId
	local mutationName = item.MutationName
	if (not mutationId or mutationId == "None") and (not mutationName or mutationName == "") then
		return nil
	end
	if multiplier <= 1 then return nil end
	local color = item.MutationColor
	if typeof(color) ~= "Color3" then
		color = CASE_RUNTIME.MutationFallbackColors[mutationId] or Color3.fromRGB(180, 190, 210)
	end
	return {
		Id = mutationId,
		Name = mutationName or "Мутация",
		Multiplier = multiplier,
		Color = color,
	}
end

function CASE_RUNTIME.applyMutationVisual(parent, item, zIndex, compactBadge)
	local mutation = CASE_RUNTIME.getMutation(item)
	if not mutation or not parent then return end

	local oldBadge = parent:FindFirstChild("MutationBadge")
	if oldBadge then oldBadge:Destroy() end
	local oldStroke = parent:FindFirstChild("MutationStroke")
	if oldStroke then oldStroke:Destroy() end

	local stroke = CASE_RUNTIME.addStroke(parent, mutation.Color, 2, 0.05)
	stroke.Name = "MutationStroke"

	local badge = Instance.new("TextLabel")
	badge.Name = "MutationBadge"
	badge.AnchorPoint = Vector2.new(1, 0)
	badge.Position = UDim2.new(1, -3, 0, 3)
	badge.Size = compactBadge and UDim2.new(0, 62, 0, 13) or UDim2.new(0, 82, 0, 16)
	badge.BackgroundColor3 = Color3.fromRGB(11, 14, 21)
	badge.BackgroundTransparency = 0.08
	badge.BorderSizePixel = 0
	badge.Font = CASE_RUNTIME.FONT_BOLD
	badge.TextSize = compactBadge and 8 or 9
	badge.TextColor3 = mutation.Color
	badge.Text = mutation.Name .. " ×" .. tostring(mutation.Multiplier)
	badge.TextTruncate = Enum.TextTruncate.AtEnd
	badge.ZIndex = zIndex or 20
	badge.Parent = parent
	CASE_RUNTIME.addCorner(badge, 4)
	CASE_RUNTIME.addStroke(badge, mutation.Color, 1, 0.12)
end

-- =========================================================================
-- СОСТОЯНИЕ И УТИЛИТЫ ФОРМАТИРОВАНИЯ
-- =========================================================================
CASE_RUNTIME.currentCaseId = "Starter"
CASE_RUNTIME.currentCasePrice = 100
CASE_RUNTIME.currentCaseCurrency = "Money"
CASE_RUNTIME.currentCaseCooldown = 0
CASE_RUNTIME.currentCaseName = "Стартовый кейс"
CASE_RUNTIME.currentAccentColor = CASE_RUNTIME.THEME.Gold
CASE_RUNTIME.casesList = {}
CASE_RUNTIME.currentInventory = {}
CASE_RUNTIME.isSpinning = false
CASE_RUNTIME.spinGeneration = 0
CASE_RUNTIME.autoSpinEnabled = false
-- [FIX 15] Токен «следующего прокрута». Каждое новое продолжение цикла
-- увеличивает его и тем самым отменяет все ранее запланированные —
-- так в фоне не может появиться две параллельные петли.
CASE_RUNTIME.autoSpinNextToken = 0
-- Форвард-декларейшн: openExclusiveModal (ниже по файлу) вызывает эту функцию,
-- а определена она дальше — без этой строки вызов был бы nil.
CASE_RUNTIME.triggerCaseSpin = nil
CASE_RUNTIME.stopPointerTracker = nil
CASE_RUNTIME.isCaseMinimized = false
CASE_RUNTIME.selectedOpenCount = 1
CASE_RUNTIME.freeCooldowns = {}
CASE_RUNTIME.freeTimerLabels = {}

function CASE_RUNTIME.parseFreeCooldowns()
	local raw = CASE_RUNTIME.player:GetAttribute("FreeCooldownsJson")
	if typeof(raw) ~= "string" or raw == "" then
		CASE_RUNTIME.freeCooldowns = {}
		return
	end
	local ok, decoded = pcall(function()
		return CASE_RUNTIME.HttpService:JSONDecode(raw)
	end)
	CASE_RUNTIME.freeCooldowns = (ok and typeof(decoded) == "table") and decoded or {}
end

function CASE_RUNTIME.formatCompactMoney(value)
	local s = tostring(math.floor(math.max(0, tonumber(value) or 0)))
	local formatted = s:reverse():gsub("(%d%d%d)", "%1 "):reverse():gsub("^ ", "")
	return formatted
end

function CASE_RUNTIME.Chrome.activeCaseDiscount()
	local eventId = CASE_RUNTIME.ReplicatedStorage:GetAttribute("ActiveLiveEventId")
	local endsAt = tonumber(CASE_RUNTIME.ReplicatedStorage:GetAttribute("ActiveLiveEventEndsAt")) or 0
	local discount = tonumber(CASE_RUNTIME.ReplicatedStorage:GetAttribute("ActiveCaseDiscount")) or 0
	if typeof(eventId) ~= "string" or eventId == "" or endsAt <= os.time() then
		return 0
	end
	return math.clamp(discount, 0, 0.75)
end

function CASE_RUNTIME.formatPriceLabel(price, currency, count)
	count = count or 1
	if currency == "Free" then
		return "БЕСПЛАТНО"
	elseif currency == "Crystals" then
		return CASE_RUNTIME.formatCompactMoney((price or 0) * count) .. " ♦"
	end
	local discount = CASE_RUNTIME.Chrome.activeCaseDiscount()
	local unit = math.max(1, math.floor((price or 0) * (1 - discount) + 0.5))
	return CASE_RUNTIME.formatCompactMoney(unit * count) .. "$"
end

function CASE_RUNTIME.formatRemainingCooldown(secondsLeft)
	secondsLeft = math.max(0, math.ceil(secondsLeft))
	local hours = math.floor(secondsLeft / 3600)
	local mins = math.floor((secondsLeft % 3600) / 60)
	local secs = secondsLeft % 60
	if hours > 0 then
		return string.format("⏳ %dч %02dм %02dс", hours, mins, secs)
	elseif mins > 0 then
		return string.format("⏳ %dм %02dс", mins, secs)
	end
	return string.format("⏳ %dс", secs)
end

function CASE_RUNTIME.getFreeRemaining(cInfo)
	if (cInfo.Currency or "Money") ~= "Free" then return 0 end
	local cd = tonumber(cInfo.Cooldown) or 0
	local last = tonumber(CASE_RUNTIME.freeCooldowns[cInfo.Id]) or 0
	if cd <= 0 or last <= 0 then return 0 end
	return math.max(0, (last + cd) - os.time())
end

-- =========================================================================
-- ЗАТЕМНЯЮЩАЯ ПОДЛОЖКА ДЛЯ МОДАЛЬНЫХ ОКОН (ЗАКРЫТИЕ ТОЛЬКО ПО X)
-- =========================================================================
CASE_RUNTIME.modalBackdrop = Instance.new("Frame")
CASE_RUNTIME.modalBackdrop.Name = "ModalBackdrop"
CASE_RUNTIME.modalBackdrop.Size = UDim2.new(1, 0, 1, 0)
CASE_RUNTIME.modalBackdrop.Position = UDim2.new(0, 0, 0, 0)
CASE_RUNTIME.modalBackdrop.BackgroundColor3 = Color3.fromRGB(5, 7, 12)
CASE_RUNTIME.modalBackdrop.BackgroundTransparency = 0.36
CASE_RUNTIME.modalBackdrop.BorderSizePixel = 0
CASE_RUNTIME.modalBackdrop.Active = true
CASE_RUNTIME.modalBackdrop.Visible = false
CASE_RUNTIME.modalBackdrop.ZIndex = 24
CASE_RUNTIME.modalBackdrop.Parent = CASE_RUNTIME.screenGui

-- =========================================================================
-- ЛЕВЫЙ НИЖНИЙ HUD: БАЛАНС + ИНВЕНТАРЬ + УДАЧА + ТАЙМЕРЫ БУСТОВ
-- =========================================================================
CASE_RUNTIME.hudLeftCard = Instance.new("Frame")
CASE_RUNTIME.hudLeftCard.Name = "PlayerStatsHud"
CASE_RUNTIME.hudLeftCard.AnchorPoint = Vector2.new(0, 1)
CASE_RUNTIME.hudLeftCard.Size = UDim2.new(0, CASE_RUNTIME.Chrome.HUD_W, 0, CASE_RUNTIME.Chrome.HUD_H)
CASE_RUNTIME.hudLeftCard.Position = UDim2.new(0, 18, 1, -18)

-- UIGradient multiplies the base color; white lets the navy gradient render at full strength.
CASE_RUNTIME.hudLeftCard.BackgroundColor3 = Color3.new(1, 1, 1)
CASE_RUNTIME.hudLeftCard.BackgroundTransparency = 0
CASE_RUNTIME.hudLeftCard.BorderSizePixel = 0
CASE_RUNTIME.hudLeftCard.ZIndex = 12
CASE_RUNTIME.hudLeftCard.Parent = CASE_RUNTIME.screenGui
CASE_RUNTIME.addCorner(CASE_RUNTIME.hudLeftCard, 14)
CASE_RUNTIME.addStroke(CASE_RUNTIME.hudLeftCard, Color3.fromRGB(56, 189, 248), 2, 0.04)
CASE_RUNTIME.addGradient(CASE_RUNTIME.hudLeftCard, Color3.fromRGB(50, 60, 84), Color3.fromRGB(42, 52, 74), 90)

-- A low-intensity moving reflection across the HUD's glass surface.
CASE_RUNTIME.hudSurfaceSheen = Instance.new("Frame")
CASE_RUNTIME.hudSurfaceSheen.Name = "HudSurfaceSheen"
CASE_RUNTIME.hudSurfaceSheen.Position = UDim2.new(0, 4, 0, 4)
CASE_RUNTIME.hudSurfaceSheen.Size = UDim2.new(1, -8, 1, -8)
CASE_RUNTIME.hudSurfaceSheen.BackgroundColor3 = Color3.new(1, 1, 1)
CASE_RUNTIME.hudSurfaceSheen.BackgroundTransparency = 0.90
CASE_RUNTIME.hudSurfaceSheen.BorderSizePixel = 0
CASE_RUNTIME.hudSurfaceSheen.Active = false
CASE_RUNTIME.hudSurfaceSheen.Selectable = false
CASE_RUNTIME.hudSurfaceSheen.ZIndex = 12
CASE_RUNTIME.hudSurfaceSheen.Parent = CASE_RUNTIME.hudLeftCard
CASE_RUNTIME.addCorner(CASE_RUNTIME.hudSurfaceSheen, 11)
CASE_RUNTIME.hudSurfaceSheenGradient = Instance.new("UIGradient")
CASE_RUNTIME.hudSurfaceSheenGradient.Name = "HudSurfaceSheenGradient"
CASE_RUNTIME.hudSurfaceSheenGradient.Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.new(1, 1, 1))
CASE_RUNTIME.hudSurfaceSheenGradient.Transparency = NumberSequence.new({
	NumberSequenceKeypoint.new(0.00, 1),
	NumberSequenceKeypoint.new(0.39, 1),
	NumberSequenceKeypoint.new(0.47, 0.82),
	NumberSequenceKeypoint.new(0.50, 0.28),
	NumberSequenceKeypoint.new(0.53, 0.82),
	NumberSequenceKeypoint.new(0.61, 1),
	NumberSequenceKeypoint.new(1.00, 1),
})
CASE_RUNTIME.hudSurfaceSheenGradient.Rotation = 0
CASE_RUNTIME.hudSurfaceSheenGradient.Parent = CASE_RUNTIME.hudSurfaceSheen

CASE_RUNTIME.moneyLabel = Instance.new("TextLabel")
CASE_RUNTIME.moneyLabel.Name = "MoneyBalance"
CASE_RUNTIME.moneyLabel.Size = UDim2.new(1, -24, 0, 28)
CASE_RUNTIME.moneyLabel.Position = UDim2.new(0, 14, 0, 10)
CASE_RUNTIME.moneyLabel.BackgroundTransparency = 1
CASE_RUNTIME.moneyLabel.Font = CASE_RUNTIME.FONT_BLACK
CASE_RUNTIME.moneyLabel.TextSize = 20
CASE_RUNTIME.moneyLabel.TextXAlignment = Enum.TextXAlignment.Left
CASE_RUNTIME.moneyLabel.TextTruncate = Enum.TextTruncate.AtEnd
CASE_RUNTIME.moneyLabel.TextColor3 = Color3.fromRGB(102, 248, 148)
CASE_RUNTIME.moneyLabel.Text = "$  0"
CASE_RUNTIME.moneyLabel.ZIndex = 13
CASE_RUNTIME.moneyLabel.Parent = CASE_RUNTIME.hudLeftCard
CASE_RUNTIME.addTextStroke(CASE_RUNTIME.moneyLabel, 1.2, Color3.fromRGB(14, 52, 28))

CASE_RUNTIME.crystalLabel = Instance.new("TextLabel")
CASE_RUNTIME.crystalLabel.Name = "CrystalBalance"
CASE_RUNTIME.crystalLabel.Size = UDim2.new(1, -24, 0, 24)
CASE_RUNTIME.crystalLabel.Position = UDim2.new(0, 14, 0, 39)
CASE_RUNTIME.crystalLabel.BackgroundTransparency = 1
CASE_RUNTIME.crystalLabel.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.crystalLabel.TextSize = 16
CASE_RUNTIME.crystalLabel.TextXAlignment = Enum.TextXAlignment.Left
CASE_RUNTIME.crystalLabel.TextTruncate = Enum.TextTruncate.AtEnd
CASE_RUNTIME.crystalLabel.TextColor3 = CASE_RUNTIME.THEME.Cyan
CASE_RUNTIME.crystalLabel.Text = "◆  0"
CASE_RUNTIME.crystalLabel.ZIndex = 13
CASE_RUNTIME.crystalLabel.Parent = CASE_RUNTIME.hudLeftCard
CASE_RUNTIME.addTextStroke(CASE_RUNTIME.crystalLabel, 1.1, Color3.fromRGB(14, 48, 72))

--[[ HUD: статистика слева, три отдельные карточки бустов — справа без
	общего заголовка и внешней рамки. На узком экране карточки встают над HUD,
	чтобы не перекрывать кнопку зон и не ужимать подписи.	]]
CASE_RUNTIME.Chrome.hudScale = Instance.new("UIScale")
CASE_RUNTIME.Chrome.hudScale.Name = "ChromeFix"
CASE_RUNTIME.Chrome.hudScale.Parent = CASE_RUNTIME.hudLeftCard

function CASE_RUNTIME.layoutHudCard()
	local sc = math.max(CASE_RUNTIME.uiScale.Scale, 0.05)
	local k = CASE_RUNTIME.Chrome.k()
	local w, h = CASE_RUNTIME.Chrome.guiSize()
	local marginPx = CASE_RUNTIME.Chrome.HUD_MARGIN * k
	local boostsVisible = CASE_RUNTIME.Chrome.hasActiveBoosts
	local sideFits = not boostsVisible or marginPx + CASE_RUNTIME.Chrome.HUD_TOTAL_W * k <= w - 96 - 8 * k
	local m = marginPx / sc
	CASE_RUNTIME.Chrome.boostAbove = boostsVisible and not sideFits
	CASE_RUNTIME.Chrome.hudScale.Scale = k / sc

	CASE_RUNTIME.hudLeftCard.Size = UDim2.new(0, CASE_RUNTIME.Chrome.HUD_W, 0, CASE_RUNTIME.Chrome.HUD_H)
	CASE_RUNTIME.hudLeftCard.Position = UDim2.new(0, m, 1, -m)

	if CASE_RUNTIME.Chrome.boostCard and CASE_RUNTIME.Chrome.boostScale then
		CASE_RUNTIME.Chrome.boostScale.Scale = k / sc
		CASE_RUNTIME.Chrome.boostCard.Size = UDim2.new(0, CASE_RUNTIME.Chrome.BOOST_W, 0, CASE_RUNTIME.Chrome.BOOST_H)
		CASE_RUNTIME.Chrome.boostCard.Visible = boostsVisible
		if boostsVisible and sideFits then
			CASE_RUNTIME.Chrome.boostCard.Position = UDim2.new(0, m + (CASE_RUNTIME.Chrome.HUD_W + CASE_RUNTIME.Chrome.BOOST_GAP) * k / sc, 1, -m + CASE_RUNTIME.Chrome.BOOST_BOTTOM_EXTRA * k / sc)
		elseif boostsVisible then
			CASE_RUNTIME.Chrome.boostCard.Position = UDim2.new(0, m, 1, -m - (CASE_RUNTIME.Chrome.HUD_H + CASE_RUNTIME.Chrome.BOOST_GAP) * k / sc)
		end
	end

	local mainTop = h - marginPx - CASE_RUNTIME.Chrome.HUD_H * k
	if boostsVisible and sideFits then
		local boostTop = h - marginPx + (CASE_RUNTIME.Chrome.BOOST_BOTTOM_EXTRA - CASE_RUNTIME.Chrome.BOOST_H) * k
		CASE_RUNTIME.Chrome.hudRect = {
			l = marginPx,
			t = math.min(mainTop, boostTop),
			r = marginPx + CASE_RUNTIME.Chrome.HUD_TOTAL_W * k,
			b = h - marginPx + CASE_RUNTIME.Chrome.BOOST_BOTTOM_EXTRA * k,
		}
	elseif boostsVisible then
		CASE_RUNTIME.Chrome.hudRect = {
			l = marginPx,
			t = h - marginPx - (CASE_RUNTIME.Chrome.HUD_H + CASE_RUNTIME.Chrome.BOOST_GAP + CASE_RUNTIME.Chrome.BOOST_H) * k,
			r = marginPx + math.max(CASE_RUNTIME.Chrome.HUD_W, CASE_RUNTIME.Chrome.BOOST_W) * k,
			b = h - marginPx,
		}
	else
		CASE_RUNTIME.Chrome.hudRect = {
			l = marginPx,
			t = mainTop,
			r = marginPx + CASE_RUNTIME.Chrome.HUD_W * k,
			b = h - marginPx,
		}
	end

	CASE_RUNTIME.moneyLabel.TextSize = 20
	CASE_RUNTIME.crystalLabel.TextSize = 16
end

CASE_RUNTIME.layoutHudCard()
CASE_RUNTIME.Chrome.on(CASE_RUNTIME.layoutHudCard)
task.defer(function()
	local cam = workspace.CurrentCamera
	if cam then
		cam:GetPropertyChangedSignal("ViewportSize"):Connect(CASE_RUNTIME.layoutHudCard)
	end
end)

CASE_RUNTIME.hudDivider = Instance.new("Frame")
CASE_RUNTIME.hudDivider.Size = UDim2.new(1, -28, 0, 1)
CASE_RUNTIME.hudDivider.Position = UDim2.new(0, 14, 0, 69)
CASE_RUNTIME.hudDivider.BackgroundColor3 = CASE_RUNTIME.THEME.Border
CASE_RUNTIME.hudDivider.BackgroundTransparency = 0.45
CASE_RUNTIME.hudDivider.BorderSizePixel = 0
CASE_RUNTIME.hudDivider.ZIndex = 13
CASE_RUNTIME.hudDivider.Parent = CASE_RUNTIME.hudLeftCard

CASE_RUNTIME.hudStatusRows = {}

function CASE_RUNTIME.makeHudSubRow(name, y, outlineColor, defaultText)
	local topColor, bottomColor
	if name == "InventoryValue" then
		topColor, bottomColor = Color3.fromRGB(58, 31, 40), Color3.fromRGB(37, 24, 34)
	elseif name == "ServerLuck" then
		topColor, bottomColor = Color3.fromRGB(27, 60, 76), Color3.fromRGB(21, 42, 56)
	elseif name == "MutationChance" then
		topColor, bottomColor = Color3.fromRGB(55, 38, 77), Color3.fromRGB(34, 27, 52)
	else
		topColor, bottomColor = Color3.fromRGB(28, 62, 43), Color3.fromRGB(20, 44, 32)
	end

	local row = Instance.new("Frame")
	row.Name = name .. "Card"
	row.Size = UDim2.new(1, -28, 0, 22)
	row.Position = UDim2.new(0, 14, 0, y)
	row.BackgroundColor3 = Color3.new(1, 1, 1)
	row.BackgroundTransparency = 0.04
	row.BorderSizePixel = 0
	row.ZIndex = 13
	row.Parent = CASE_RUNTIME.hudLeftCard
	CASE_RUNTIME.addCorner(row, 10)
	local rowGlowStroke = CASE_RUNTIME.addStroke(row, outlineColor, 4, 0.76)
	local rowEdgeStroke = CASE_RUNTIME.addStroke(row, outlineColor, 1.35, 0.08)
	local rowFillGradient = CASE_RUNTIME.addGradient(row, topColor, bottomColor, 90)

	-- A narrow moving reflection sweeps each status card; label text remains above it.
	local rowSheen = Instance.new("Frame")
	rowSheen.Name = name .. "ShimmerLayer"
	rowSheen.Size = UDim2.fromScale(1, 1)
	rowSheen.Position = UDim2.fromScale(0, 0)
	rowSheen.BackgroundColor3 = Color3.new(1, 1, 1)
	rowSheen.BackgroundTransparency = 0.88
	rowSheen.BorderSizePixel = 0
	rowSheen.Active = false
	rowSheen.Selectable = false
	rowSheen.ZIndex = 13
	rowSheen.Parent = row
	CASE_RUNTIME.addCorner(rowSheen, 10)
	local rowSheenGradient = Instance.new("UIGradient")
	rowSheenGradient.Name = name .. "ShimmerGradient"
	rowSheenGradient.Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.new(1, 1, 1))
	rowSheenGradient.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0.00, 1),
		NumberSequenceKeypoint.new(0.39, 1),
		NumberSequenceKeypoint.new(0.47, 0.82),
		NumberSequenceKeypoint.new(0.50, 0.22),
		NumberSequenceKeypoint.new(0.53, 0.82),
		NumberSequenceKeypoint.new(0.61, 1),
		NumberSequenceKeypoint.new(1.00, 1),
	})
	rowSheenGradient.Rotation = 0
	rowSheenGradient.Parent = rowSheen

	local lbl = Instance.new("TextLabel")
	lbl.Name = name
	lbl.Size = UDim2.new(1, -18, 1, 0)
	lbl.Position = UDim2.new(0, 10, 0, 0)
	lbl.BackgroundTransparency = 1
	lbl.Font = CASE_RUNTIME.FONT_BOLD
	lbl.TextSize = 13
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.TextYAlignment = Enum.TextYAlignment.Center
	lbl.TextTruncate = Enum.TextTruncate.AtEnd
	lbl.TextColor3 = CASE_RUNTIME.THEME.TextMain
	lbl.RichText = true
	lbl.Text = defaultText
	lbl.ZIndex = 14
	lbl.Parent = row
	table.insert(CASE_RUNTIME.hudStatusRows, {
		Name = name,
		Row = row,
		GlowStroke = rowGlowStroke,
		EdgeStroke = rowEdgeStroke,
		FillGradient = rowFillGradient,
		SheenGradient = rowSheenGradient,
	})
	return lbl
end

CASE_RUNTIME.inventoryValueLabel = CASE_RUNTIME.makeHudSubRow("InventoryValue", 76, Color3.fromRGB(255, 91, 101), '<font size="16" color="#FF5965">🎒</font> <font color="#F4F7FF">Инвентарь: </font><font color="#FFD36E">$0</font>')
CASE_RUNTIME.serverLuckLabel = CASE_RUNTIME.makeHudSubRow("ServerLuck", 102, Color3.fromRGB(56, 193, 235), '<font size="16" color="#38BDF8">🌐</font> <font color="#F4F7FF">Удача сервера: </font><font color="#38BDF8">×1</font>')
CASE_RUNTIME.personalLuckLabel = CASE_RUNTIME.makeHudSubRow("PersonalLuck", 128, Color3.fromRGB(77, 220, 129), '<font size="16" color="#4ADE80">🍀</font> <font color="#F4F7FF">Твоя удача: </font><font color="#4ADE80">×1.00</font>')
CASE_RUNTIME.mutationChanceLabel = CASE_RUNTIME.makeHudSubRow("MutationChance", 154, Color3.fromRGB(192, 132, 252), '<font size="16" color="#C084FC">🧬</font> <font color="#F4F7FF">Шанс мутации: </font><font color="#C084FC">×1</font>')
;(function()
	-- Прозрачный контейнер трёх карточек; видим только при активном таймере.
	CASE_RUNTIME.Chrome.boostCard = Instance.new("Frame")
	CASE_RUNTIME.Chrome.boostCard.Name = "BoostCardsContainer"
	CASE_RUNTIME.Chrome.boostCard.AnchorPoint = Vector2.new(0, 1)
	CASE_RUNTIME.Chrome.boostCard.Size = UDim2.new(0, CASE_RUNTIME.Chrome.BOOST_W, 0, CASE_RUNTIME.Chrome.BOOST_H)
	CASE_RUNTIME.Chrome.boostCard.BackgroundColor3 = CASE_RUNTIME.THEME.BgDeep
	CASE_RUNTIME.Chrome.boostCard.BackgroundTransparency = 1
	CASE_RUNTIME.Chrome.boostCard.BorderSizePixel = 0
	CASE_RUNTIME.Chrome.boostCard.ZIndex = 12
	CASE_RUNTIME.Chrome.boostCard.Visible = false
	CASE_RUNTIME.Chrome.boostCard.Parent = CASE_RUNTIME.screenGui
	CASE_RUNTIME.Chrome.boostScale = Instance.new("UIScale")
	CASE_RUNTIME.Chrome.boostScale.Name = "ChromeFix"
	CASE_RUNTIME.Chrome.boostScale.Parent = CASE_RUNTIME.Chrome.boostCard

	local tileWidth = math.floor((CASE_RUNTIME.Chrome.BOOST_W - 40) / 3)
	local tileStep = tileWidth + 8
	for index, boostInfo in ipairs({
		{Id = "LuckX2", Name = "Удача x2", Scope = "Player", EndAttribute = "ShopLuckX2EndAt", TotalAttribute = "ShopLuckX2TotalSeconds", Accent = Color3.fromRGB(190, 118, 255), Tint = Color3.fromRGB(56, 43, 72), TintBottom = Color3.fromRGB(42, 35, 61)},
		{Id = "PiggyX2", Name = "Копилка x2", Scope = "Player", EndAttribute = "ShopPiggyX2EndAt", TotalAttribute = "ShopPiggyX2TotalSeconds", Accent = Color3.fromRGB(79, 220, 164), Tint = Color3.fromRGB(30, 65, 73), TintBottom = Color3.fromRGB(22, 51, 59)},
		{Id = "ServerLuckX2", Name = "Сервер x2", Scope = "Server", EndAttribute = "ShopServerLuckX2EndAt", TotalAttribute = "ShopServerLuckX2TotalSeconds", Accent = Color3.fromRGB(72, 197, 255), Tint = Color3.fromRGB(34, 65, 98), TintBottom = Color3.fromRGB(24, 48, 72)},
		}) do
		local tile = Instance.new("Frame")
		tile.Name = boostInfo.Id .. "Tile"
		tile.Size = UDim2.new(0, tileWidth, 0, 40)
		tile.Position = UDim2.new(0, 12 + (index - 1) * tileStep, 0, 25)
		-- The tint is supplied by addGradient below; white prevents double-darkening.
		tile.BackgroundColor3 = Color3.new(1, 1, 1)
		tile.BackgroundTransparency = 0.08
		tile.BorderSizePixel = 0
		tile.ZIndex = 13
		tile.Parent = CASE_RUNTIME.Chrome.boostCard
		CASE_RUNTIME.addCorner(tile, 9)
		local tileStroke = CASE_RUNTIME.addStroke(tile, boostInfo.Accent, 1.35, 0.28)
		CASE_RUNTIME.addGradient(tile, boostInfo.Tint, boostInfo.TintBottom, 90)

		local accentDot = Instance.new("Frame")
		accentDot.Name = "AccentDot"
		accentDot.Size = UDim2.new(0, 6, 0, 6)
		accentDot.Position = UDim2.new(0, 8, 0, 7)
		accentDot.BackgroundColor3 = boostInfo.Accent
		accentDot.BorderSizePixel = 0
		accentDot.ZIndex = 15
		accentDot.Parent = tile
		CASE_RUNTIME.addCorner(accentDot, 3)

		local nameLabel = Instance.new("TextLabel")
		nameLabel.Name = "BoostName"
		nameLabel.Size = UDim2.new(1, -22, 0, 12)
		nameLabel.Position = UDim2.new(0, 18, 0, 2)
		nameLabel.BackgroundTransparency = 1
		nameLabel.Font = CASE_RUNTIME.FONT_BOLD
		nameLabel.TextSize = 9
		nameLabel.TextXAlignment = Enum.TextXAlignment.Left
		nameLabel.TextTruncate = Enum.TextTruncate.AtEnd
		nameLabel.TextColor3 = CASE_RUNTIME.THEME.TextMain
		nameLabel.Text = boostInfo.Name
		nameLabel.ZIndex = 15
		nameLabel.Parent = tile

		local timerLabel = Instance.new("TextLabel")
		timerLabel.Name = "RemainingTime"
		timerLabel.Size = UDim2.new(1, -16, 0, 17)
		timerLabel.Position = UDim2.new(0, 8, 0, 14)
		timerLabel.BackgroundTransparency = 1
		timerLabel.Font = CASE_RUNTIME.FONT_BLACK
		timerLabel.TextSize = 13
		timerLabel.TextXAlignment = Enum.TextXAlignment.Left
		timerLabel.TextColor3 = boostInfo.Accent
		timerLabel.Text = "--:--"
		timerLabel.ZIndex = 15
		timerLabel.Parent = tile
		CASE_RUNTIME.addTextStroke(timerLabel, 0.8, Color3.fromRGB(10, 12, 20))

		local progressTrack = Instance.new("Frame")
		progressTrack.Name = "ProgressTrack"
		progressTrack.Size = UDim2.new(1, -16, 0, 4)
		progressTrack.Position = UDim2.new(0, 8, 0, 33)
		progressTrack.BackgroundColor3 = Color3.fromRGB(11, 14, 23)
		progressTrack.BackgroundTransparency = 0.12
		progressTrack.BorderSizePixel = 0
		progressTrack.ZIndex = 14
		progressTrack.Parent = tile
		CASE_RUNTIME.addCorner(progressTrack, 3)

		local progressFill = Instance.new("Frame")
		progressFill.Name = "ProgressFill"
		progressFill.Size = UDim2.new(0, 0, 1, 0)
		progressFill.BackgroundColor3 = boostInfo.Accent
		progressFill.BorderSizePixel = 0
		progressFill.ZIndex = 15
		progressFill.Parent = progressTrack
		CASE_RUNTIME.addCorner(progressFill, 3)

		table.insert(CASE_RUNTIME.Chrome.boostCards, {
			Id = boostInfo.Id,
			Scope = boostInfo.Scope,
			EndAttribute = boostInfo.EndAttribute,
			TotalAttribute = boostInfo.TotalAttribute,
			Accent = boostInfo.Accent,
			Tile = tile,
			Stroke = tileStroke,
			NameLabel = nameLabel,
			TimerLabel = timerLabel,
			ProgressFill = progressFill,
		})
	end

	-- Первый layoutHudCard() был вызван выше до создания карточки бустов;
	-- пересчитываем обе карточки теперь, когда boostCard уже существует.
	CASE_RUNTIME.layoutHudCard()
end)()

-- HUD_GRADIENT_COPY_START
-- Вставлен после создания HUD: все переливы обслуживаются одним RenderStepped.
;(function()
	local animations = {}
	local elapsed = 0

	local function addAnimatedGradient(target, name, colors, mode, duration, startValue, phase)
		if not target then
			return nil
		end
		-- UIGradient multiplies the object's base color. Keep the base neutral so
		-- the requested gradient colors (and their moving highlights) stay vivid.
		if target:IsA("UIStroke") then
			target.Color = Color3.new(1, 1, 1)
		elseif target:IsA("TextLabel") then
			target.TextColor3 = Color3.new(1, 1, 1)
		elseif name == "ProgressShineGradient" then
			target.BackgroundColor3 = Color3.new(1, 1, 1)
		end
		local gradient = target:FindFirstChild(name)
		if not gradient or not gradient:IsA("UIGradient") then
			gradient = Instance.new("UIGradient")
			gradient.Name = name
			gradient.Parent = target
		end
		if #colors == 3 then
			gradient.Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, colors[1]),
				ColorSequenceKeypoint.new(0.5, colors[2]),
				ColorSequenceKeypoint.new(1, colors[3]),
			})
		else
			gradient.Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, colors[1]),
				ColorSequenceKeypoint.new(0.42, colors[2]),
				ColorSequenceKeypoint.new(0.5, colors[3]),
				ColorSequenceKeypoint.new(0.58, colors[4]),
				ColorSequenceKeypoint.new(1, colors[5]),
			})
		end
		gradient.Rotation = mode == "Rotation" and (startValue or 0) or 0
		local animation = {
			Gradient = gradient,
			Mode = mode,
			Duration = duration,
			StartValue = startValue or 0,
			Phase = phase or 0,
		}
		if mode == "Rotation" and name == "BoostStrokeGradient" then
			animation.Stroke = target
			animation.BoostPulse = true
			animation.Active = false
		end
		table.insert(animations, animation)
		return gradient, animation
	end

	local function addRotatingStroke(frame, name, palette, startAngle)
		local stroke = frame and frame:FindFirstChildOfClass("UIStroke")
		if stroke then
			addAnimatedGradient(stroke, name, palette, "Rotation", 4.5, startAngle, 0)
		end
	end

	local outerPalette = {
		Color3.fromRGB(56, 189, 248), -- #38BDF8
		Color3.fromRGB(17, 24, 39), -- #111827
		Color3.fromRGB(34, 211, 238), -- #22D3EE
	}
	addRotatingStroke(CASE_RUNTIME.hudLeftCard, "HUDFrameGradient", outerPalette, 0)

	-- Main panel glass reflection and a traveling glint on its divider.
	table.insert(animations, {
		Gradient = CASE_RUNTIME.hudSurfaceSheenGradient,
		Mode = "Offset",
		Duration = 6.8,
		StartValue = 0,
		Phase = 0.12,
	})
	CASE_RUNTIME.hudDivider.BackgroundColor3 = Color3.new(1, 1, 1)
	addAnimatedGradient(CASE_RUNTIME.hudDivider, "HudDividerShimmerGradient", {
		Color3.fromRGB(65, 116, 144),
		Color3.fromRGB(221, 250, 255),
		Color3.fromRGB(65, 116, 144),
	}, "Offset", 5.6, 0, 0.37)

	-- All status rows get coordinated colored edge sweeps and soft fill glints.
	local statusPalettes = {
		InventoryValue = {
			Glow = {Color3.fromRGB(255, 91, 101), Color3.fromRGB(72, 20, 32), Color3.fromRGB(255, 187, 160)},
			Edge = {Color3.fromRGB(255, 91, 101), Color3.fromRGB(133, 38, 54), Color3.fromRGB(255, 170, 119)},
			StartAngle = 8,
		},
		ServerLuck = {
			Glow = {Color3.fromRGB(56, 189, 248), Color3.fromRGB(15, 43, 59), Color3.fromRGB(165, 243, 252)},
			Edge = {Color3.fromRGB(56, 189, 248), Color3.fromRGB(22, 68, 91), Color3.fromRGB(125, 226, 255)},
			StartAngle = 128,
		},
		PersonalLuck = {
			Glow = {Color3.fromRGB(74, 222, 128), Color3.fromRGB(17, 54, 32), Color3.fromRGB(190, 242, 100)},
			Edge = {Color3.fromRGB(74, 222, 128), Color3.fromRGB(27, 84, 48), Color3.fromRGB(167, 255, 143)},
			StartAngle = 248,
		},
		MutationChance = {
			Glow = {Color3.fromRGB(192, 132, 252), Color3.fromRGB(43, 24, 69), Color3.fromRGB(240, 171, 252)},
			Edge = {Color3.fromRGB(192, 132, 252), Color3.fromRGB(75, 42, 105), Color3.fromRGB(221, 184, 255)},
			StartAngle = 308,
		},
	}
	for index, row in ipairs(CASE_RUNTIME.hudStatusRows) do
		local palette = statusPalettes[row.Name]
		if palette then
			addAnimatedGradient(row.GlowStroke, "HudRowGlowGradient", palette.Glow, "Rotation", 5.8, palette.StartAngle, 0)
			addAnimatedGradient(row.EdgeStroke, "HudRowEdgeGradient", palette.Edge, "Rotation", 5.2, palette.StartAngle, 0)
			table.insert(animations, {
				Gradient = row.SheenGradient,
				Mode = "Offset",
				Duration = 4.8,
				StartValue = 0,
				Phase = (index - 1) * 0.28,
			})
		end
	end

	local cardPalettes = {
		LuckX2 = {
			Stroke = {Color3.fromRGB(251, 191, 36), Color3.fromRGB(30, 27, 46), Color3.fromRGB(192, 132, 252)},
			Fill = Color3.fromRGB(251, 191, 36),
			StartAngle = 0,
		},
		PiggyX2 = {
			Stroke = {Color3.fromRGB(52, 211, 153), Color3.fromRGB(15, 36, 29), Color3.fromRGB(74, 222, 128)},
			Fill = Color3.fromRGB(52, 211, 153),
			StartAngle = 120,
		},
		ServerLuckX2 = {
			Stroke = {Color3.fromRGB(56, 189, 248), Color3.fromRGB(16, 32, 51), Color3.fromRGB(96, 165, 250)},
			Fill = Color3.fromRGB(56, 189, 248),
			StartAngle = 240,
		},
	}
	local white = Color3.new(1, 1, 1)
	for index, boost in ipairs(CASE_RUNTIME.Chrome.boostCards) do
		local palette = cardPalettes[boost.Id]
		if palette then
			local _, strokeAnimation = addAnimatedGradient(boost.Stroke, "BoostStrokeGradient", palette.Stroke, "Rotation", 4.5, palette.StartAngle, 0)
			boost.StrokeAnimation = strokeAnimation
			local base = palette.Fill
			local bright = base:Lerp(white, 0.62)
			addAnimatedGradient(boost.ProgressFill, "ProgressShineGradient", {base, base, bright, base, base}, "Offset", 3.6, 0, (index - 1) / 3)
		end
	end

	local function shineColors(base)
		local bright = base:Lerp(white, 0.66)
		return {base, base, bright, base, base}
	end
	addAnimatedGradient(CASE_RUNTIME.moneyLabel, "BalanceShineGradient", shineColors(Color3.fromRGB(102, 248, 148)), "Offset", 3.6, 0, 0)
	addAnimatedGradient(CASE_RUNTIME.crystalLabel, "CrystalShineGradient", shineColors(CASE_RUNTIME.THEME.Cyan), "Offset", 3.6, 0, 0.34)

	local animationConnection
	animationConnection = CASE_RUNTIME.RunService.RenderStepped:Connect(function(deltaTime)
		if not CASE_RUNTIME.screenGui.Parent then
			animationConnection:Disconnect()
			return
		end
		elapsed += deltaTime
		for _, animation in ipairs(animations) do
			local gradient = animation.Gradient
			if gradient.Parent then
				local cycle = (elapsed / animation.Duration + animation.Phase) % 1
				if animation.Mode == "Rotation" then
					gradient.Rotation = (animation.StartValue + cycle * 360) % 360
					if animation.BoostPulse and animation.Stroke and animation.Stroke.Parent then
						local pulsePhase = elapsed * (2 * math.pi / 3.4) + math.rad(animation.StartValue)
						local pulse = 0.5 + 0.5 * math.sin(pulsePhase)
						if animation.Active then
							animation.Stroke.Transparency = 0.03 + (1 - pulse) * 0.13
							animation.Stroke.Thickness = 1.65 + pulse * 0.65
						else
							animation.Stroke.Transparency = 0.42 + (1 - pulse) * 0.16
							animation.Stroke.Thickness = 1.10 + pulse * 0.35
						end
					end
				else
					gradient.Offset = Vector2.new(-1 + 2 * cycle, 0)
				end
			end
		end
	end)
end)()
-- HUD_GRADIENT_COPY_END

function CASE_RUNTIME.updateInventoryValue()
	local total = 0
	for _, item in ipairs(CASE_RUNTIME.currentInventory) do
		total += math.max(0, tonumber(item.Price) or 0)
	end
	CASE_RUNTIME.inventoryValueLabel.Text = '<font size="16" color="#FF5965">🎒</font> <font color="#F4F7FF">Инвентарь: </font><font color="#FFD36E">$' .. CASE_RUNTIME.formatCompactMoney(total) .. '</font>'
end

function CASE_RUNTIME.updateLuckDisplay()
	-- ServerLuckMultiplier is the permanent base (currently ×1.00).
	-- The timed server-wide x2 is a separate multiplier, so display the
	-- effective server component instead of showing the base by itself.
	local serverLuckBase = tonumber(CASE_RUNTIME.ReplicatedStorage:GetAttribute("ServerLuckMultiplier")) or 1.0
	-- Compatibility with an older server script that still publishes its old
	-- default ×1.05. The intended default is ×1.00, so don't add that stale
	-- five-percent value to the displayed server x2 boost.
	if math.abs(serverLuckBase - 1.05) < 0.001 then
		serverLuckBase = 1.0
	end
	local timedServerLuck = tonumber(CASE_RUNTIME.ReplicatedStorage:GetAttribute("ShopServerLuckX2Multiplier")) or 1
	local serverBoostEnd = tonumber(CASE_RUNTIME.ReplicatedStorage:GetAttribute("ShopServerLuckX2EndAt")) or 0
	local serverBoostActive = serverBoostEnd > workspace:GetServerTimeNow()
	-- EndAt is the timer source of truth and is replicated for returning
	-- players too. If the multiplier attribute arrives as ×1/stale on rejoin,
	-- restore the fixed server boost factor from the still-running timer.
	if serverBoostActive and timedServerLuck < 2 then
		timedServerLuck = 2
	elseif not serverBoostActive then
		timedServerLuck = 1
	end
	local effectiveServerLuck = serverLuckBase * timedServerLuck
	local roundedLuck = math.floor(effectiveServerLuck + 0.5)
	local serverLuckText
	if math.abs(effectiveServerLuck - roundedLuck) < 0.005 then
		serverLuckText = string.format("×%d", roundedLuck)
	else
		serverLuckText = string.format("×%.2f", effectiveServerLuck)
	end
	local personalLuck = tonumber(CASE_RUNTIME.player:GetAttribute("PersonalLuckMultiplier")) or 1
	-- [FIX 17] Личная удача уже включает бонус текущей зоны (его считает сервер:
	-- CaseServer.syncLuckAttributes → PersonalLuckMultiplier). Дополнительно
	-- показываем сам процент зоны, чтобы было видно, откуда прибавка.
	local zoneBonus = tonumber(CASE_RUNTIME.player:GetAttribute("ZoneLuckBonus")) or 0
	local zonePercent = math.floor(zoneBonus * 100 + 0.5)
	local zoneSuffix = ""
	if zonePercent > 0 then
		zoneSuffix = ' <font color="#86EFAC">(+' .. tostring(zonePercent) .. '%)</font>'
	end
	CASE_RUNTIME.serverLuckLabel.Text = '<font size="16" color="#38BDF8">🌐</font> <font color="#F4F7FF">Удача сервера: </font><font color="#38BDF8">' .. serverLuckText .. '</font>'
	CASE_RUNTIME.personalLuckLabel.Text = '<font size="16" color="#4ADE80">🍀</font> <font color="#F4F7FF">Твоя удача: </font><font color="#4ADE80">' .. string.format("×%.2f", personalLuck) .. '</font>' .. zoneSuffix
end

-- Display the global mutation-boost multiplier (not a fabricated base chance %).
function CASE_RUNTIME.updateMutationChanceDisplay()
	local multiplier = tonumber(CASE_RUNTIME.ReplicatedStorage:GetAttribute("GlobalMutationBoost")) or 1
	local endsAt = tonumber(CASE_RUNTIME.ReplicatedStorage:GetAttribute("GlobalMutationBoostEndsAt")) or 0
	if multiplier ~= multiplier or multiplier == math.huge or multiplier == -math.huge then
		multiplier = 1
	end
	local active = endsAt > workspace:GetServerTimeNow() and multiplier > 1
	if not active then multiplier = 1 end
	multiplier = math.clamp(multiplier, 1, 50)
	local rounded = math.floor(multiplier + 0.5)
	local valueText = math.abs(multiplier - rounded) < 0.005 and tostring(rounded) or string.format("%.2f", multiplier)
	local valueColor = active and "#F0ABFC" or "#C084FC"
	CASE_RUNTIME.mutationChanceLabel.Text = '<font size="16" color="#C084FC">🧬</font> <font color="#F4F7FF">Шанс мутации: </font><font color="' .. valueColor .. '">×' .. valueText .. '</font>'
end

-- Таймеры используют EndAt как источник истины. Полосы показывают
-- долю оставшегося времени от полной длительности буста.
function CASE_RUNTIME.Chrome.updateBoostTimerDisplay()
	local now = workspace:GetServerTimeNow()
	local activeBoosts = {}
	local activeCount = 0
	for _, boost in ipairs(CASE_RUNTIME.Chrome.boostCards) do
		local source = boost.Scope == "Server" and CASE_RUNTIME.ReplicatedStorage or CASE_RUNTIME.player
		local endAt = tonumber(source:GetAttribute(boost.EndAttribute)) or 0
		local total = tonumber(source:GetAttribute(boost.TotalAttribute)) or 0
		if endAt > now then
			activeCount += 1
			table.insert(activeBoosts, boost)
			boost.Tile.Visible = true
			local remaining = math.max(0, math.ceil(endAt - now))
			local progress = total > 0 and math.clamp(remaining / total, 0, 1) or 1
			boost.TimerLabel.Text = string.format("%02d:%02d", math.floor(remaining / 60), remaining % 60)
			boost.NameLabel.TextColor3 = CASE_RUNTIME.THEME.TextMain
			boost.TimerLabel.TextColor3 = boost.Accent
			boost.Tile.BackgroundTransparency = 0.08
			boost.StrokeAnimation.Active = true
			boost.ProgressFill.Size = UDim2.new(progress, 0, 1, 0)
		else
			boost.Tile.Visible = false
			boost.TimerLabel.Text = "--:--"
			boost.NameLabel.TextColor3 = CASE_RUNTIME.THEME.TextMuted
			boost.TimerLabel.TextColor3 = CASE_RUNTIME.THEME.TextMuted
			boost.Tile.BackgroundTransparency = 0.28
			boost.StrokeAnimation.Active = false
			boost.ProgressFill.Size = UDim2.new(0, 0, 1, 0)
		end
	end
	local tileWidth = CASE_RUNTIME.Chrome.boostCards[1] and CASE_RUNTIME.Chrome.boostCards[1].Tile.Size.X.Offset or 0
	local tileGap = 8
	local activeWidth = activeCount * tileWidth + math.max(0, activeCount - 1) * tileGap
	local firstX = math.floor((CASE_RUNTIME.Chrome.BOOST_W - activeWidth) / 2)
	for index, boost in ipairs(activeBoosts) do
		boost.Tile.Position = UDim2.new(0, firstX + (index - 1) * (tileWidth + tileGap), 0, 25)
	end
	local shouldShow = activeCount > 0
	if CASE_RUNTIME.Chrome.hasActiveBoosts ~= shouldShow then
		CASE_RUNTIME.Chrome.hasActiveBoosts = shouldShow
		if CASE_RUNTIME.Chrome.boostCard then
			CASE_RUNTIME.Chrome.boostCard.Visible = shouldShow
		end
		CASE_RUNTIME.layoutHudCard()
	end
end

CASE_RUNTIME.ReplicatedStorage:GetAttributeChangedSignal("ServerLuckMultiplier"):Connect(CASE_RUNTIME.updateLuckDisplay)
CASE_RUNTIME.ReplicatedStorage:GetAttributeChangedSignal("ShopServerLuckX2Multiplier"):Connect(CASE_RUNTIME.updateLuckDisplay)
CASE_RUNTIME.ReplicatedStorage:GetAttributeChangedSignal("ShopServerLuckX2EndAt"):Connect(CASE_RUNTIME.updateLuckDisplay)
CASE_RUNTIME.player:GetAttributeChangedSignal("PersonalLuckMultiplier"):Connect(CASE_RUNTIME.updateLuckDisplay)
-- [FIX 17] бонус зоны: сменилась зона/бонус — сразу перерисовываем строку
CASE_RUNTIME.player:GetAttributeChangedSignal("ZoneLuckBonus"):Connect(CASE_RUNTIME.updateLuckDisplay)
CASE_RUNTIME.player:GetAttributeChangedSignal("CurrentZoneIndex"):Connect(CASE_RUNTIME.updateLuckDisplay)
CASE_RUNTIME.ReplicatedStorage:GetAttributeChangedSignal("GlobalMutationBoost"):Connect(CASE_RUNTIME.updateMutationChanceDisplay)
CASE_RUNTIME.ReplicatedStorage:GetAttributeChangedSignal("GlobalMutationBoostEndsAt"):Connect(CASE_RUNTIME.updateMutationChanceDisplay)
;(function()
	for _, boost in ipairs(CASE_RUNTIME.Chrome.boostCards) do
		local source = boost.Scope == "Server" and CASE_RUNTIME.ReplicatedStorage or CASE_RUNTIME.player
		source:GetAttributeChangedSignal(boost.EndAttribute):Connect(CASE_RUNTIME.Chrome.updateBoostTimerDisplay)
		source:GetAttributeChangedSignal(boost.TotalAttribute):Connect(CASE_RUNTIME.Chrome.updateBoostTimerDisplay)
	end
end)()
CASE_RUNTIME.updateLuckDisplay()
CASE_RUNTIME.updateInventoryValue()
CASE_RUNTIME.updateMutationChanceDisplay()
CASE_RUNTIME.Chrome.updateBoostTimerDisplay()

task.spawn(function()
	while CASE_RUNTIME.screenGui.Parent do
		CASE_RUNTIME.Chrome.updateBoostTimerDisplay()
		-- [FIX 2] Сигнал изменения атрибута не срабатывает, если буст уже был
		-- активен, когда игрок заходил (атрибут реплицируется один раз), поэтому
		-- «Удача сервера» и «Шанс мутации» могли залипнуть на ×1.
		CASE_RUNTIME.updateLuckDisplay()
		CASE_RUNTIME.updateMutationChanceDisplay()
		task.wait(1)
	end
end)

task.spawn(function()
	local leaderstats = CASE_RUNTIME.player:WaitForChild("leaderstats")
	local money = leaderstats:WaitForChild("Money")
	local crystals = leaderstats:WaitForChild("Crystals")

	local function updateMoney(value)
		CASE_RUNTIME.moneyLabel.Text = "$  " .. CASE_RUNTIME.formatCompactMoney(value)
	end
	local function updateCrystals(value)
		CASE_RUNTIME.crystalLabel.Text = "◆  " .. CASE_RUNTIME.formatCompactMoney(value)
	end

	updateMoney(money.Value)
	updateCrystals(crystals.Value)
	money.Changed:Connect(updateMoney)
	crystals.Changed:Connect(updateCrystals)
end)

-- =========================================================================
-- КНОПКА ЗАРАБОТКА ВНИЗУ ПО ЦЕНТРУ + КНОПКА РАЗВЕРНУТЬ КЕЙС ПРИ СВОРАЧИВАНИИ
-- =========================================================================
CASE_RUNTIME.bottomCenterBar = Instance.new("Frame")
CASE_RUNTIME.bottomCenterBar.Name = "BottomCenterBar"
CASE_RUNTIME.bottomCenterBar.AnchorPoint = Vector2.new(0.5, 1)
--[[ НИЖНЯЯ ПАНЕЛЬ «ЗАРАБОТАТЬ» — ИСПРАВЛЕНИЯ ЭТОГО РАЗА.

	Нашёл три бага, из-за которых кнопка «багалась»:

	1) AnchorPoint панели = (0.5, 1), то есть Position.X — это ЦЕНТР.
	   А ставили «центр − полширины» → панель уезжала влево на 210px
	   и стояла не по центру свободного места (скриншот).

	2) syncBottomButtons при каждом открытии/закрытии окна сбрасывал
	   кнопку на 224px с жёсткими смещениями, хотя при запуске она была
	   на всю панель → после первого же окна кнопка «прыгала».

	3) Всё считалось в экранных пикселях, но панель лежит в ScreenGui
	   с UIScale окон кейсов, который умножал отступы ещё раз.
	   На ПК (масштаб ≈1) почти незаметно, на телефоне (0.45) кнопка
	   уезжала и становилась 21px высотой.

	Как теперь:
	  • положение считаем в ЭКРАННЫХ пикселях, потом переводим в единицы
	    GUI (делим на uiScale) — встаёт ровно туда, куда посчитали;
	  • размер на экране = дизайн × chromeK (свой компенсирующий UIScale);
	  • широкий экран: по центру экрана, со сдвигом только если иначе
	    заденет HUD или кнопку ЗОНЫ (iPad, узкое окно);
	  • узкий (телефон в портрете): прямо над HUD, той же ширины;
	  • кнопки внутри — в исходных пропорциях (224, свёрнутый режим 206 + 174),
	    а если места меньше — ужимаются пропорционально, текст подстраивается.
]]
CASE_RUNTIME.bottomCenterBar.BackgroundTransparency = 1
CASE_RUNTIME.bottomCenterBar.ZIndex = 12
CASE_RUNTIME.bottomCenterBar.Parent = CASE_RUNTIME.screenGui

CASE_RUNTIME.Chrome.barScale = Instance.new("UIScale")
CASE_RUNTIME.Chrome.barScale.Name = "ChromeFix"
CASE_RUNTIME.Chrome.barScale.Parent = CASE_RUNTIME.bottomCenterBar

CASE_RUNTIME.earnBtn = Instance.new("TextButton")
CASE_RUNTIME.earnBtn.Name = "EarnMoneyButton"
CASE_RUNTIME.earnBtn.Size = UDim2.new(0, CASE_RUNTIME.Chrome.EARN_W, 1, 0)
CASE_RUNTIME.earnBtn.Position = UDim2.new(0.5, -CASE_RUNTIME.Chrome.EARN_W / 2, 0, 0)
CASE_RUNTIME.earnBtn.BackgroundColor3 = CASE_RUNTIME.THEME.Blue
CASE_RUNTIME.earnBtn.BorderSizePixel = 0
CASE_RUNTIME.earnBtn.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.earnBtn.TextSize = 15
CASE_RUNTIME.earnBtn.TextColor3 = CASE_RUNTIME.THEME.TextMain
CASE_RUNTIME.earnBtn.Text = ""
CASE_RUNTIME.earnBtn.Visible = false
CASE_RUNTIME.earnBtn.Active = false
CASE_RUNTIME.earnBtn.ZIndex = 12
CASE_RUNTIME.earnBtn.Parent = CASE_RUNTIME.bottomCenterBar
CASE_RUNTIME.addCorner(CASE_RUNTIME.earnBtn, 12)
CASE_RUNTIME.addStroke(CASE_RUNTIME.earnBtn, Color3.fromRGB(125, 180, 255), 1.4, 0.25)
CASE_RUNTIME.bindHover(CASE_RUNTIME.earnBtn, CASE_RUNTIME.THEME.Blue, Color3.fromRGB(74, 148, 255))

CASE_RUNTIME.restoreCaseBtn = Instance.new("TextButton")
CASE_RUNTIME.restoreCaseBtn.Name = "RestoreCaseButton"
CASE_RUNTIME.restoreCaseBtn.Size = UDim2.new(0, CASE_RUNTIME.Chrome.RESTORE_W, 1, 0)
CASE_RUNTIME.restoreCaseBtn.Position = UDim2.new(0.5, 122, 0, 0)
CASE_RUNTIME.restoreCaseBtn.BackgroundColor3 = CASE_RUNTIME.THEME.Purple
CASE_RUNTIME.restoreCaseBtn.BorderSizePixel = 0
CASE_RUNTIME.restoreCaseBtn.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.restoreCaseBtn.TextSize = 13
CASE_RUNTIME.restoreCaseBtn.TextColor3 = CASE_RUNTIME.THEME.TextMain
CASE_RUNTIME.restoreCaseBtn.Text = "📦 ОКНО КЕЙСА"
CASE_RUNTIME.restoreCaseBtn.Visible = false
CASE_RUNTIME.restoreCaseBtn.ZIndex = 13
CASE_RUNTIME.restoreCaseBtn.Parent = CASE_RUNTIME.bottomCenterBar
CASE_RUNTIME.addCorner(CASE_RUNTIME.restoreCaseBtn, 12)
CASE_RUNTIME.addStroke(CASE_RUNTIME.restoreCaseBtn, Color3.fromRGB(205, 165, 255), 1.4, 0.2)
CASE_RUNTIME.bindHover(CASE_RUNTIME.restoreCaseBtn, CASE_RUNTIME.THEME.Purple, Color3.fromRGB(160, 96, 240))

-- Раскладка кнопок ВНУТРИ панели. Ширина панели — в «дизайнерских» px.
function CASE_RUNTIME.syncBottomButtons()
	-- Кнопка заработка удалена из интерфейса; восстановление кейса остаётся.
	local barW = CASE_RUNTIME.bottomCenterBar.Size.X.Offset
	if barW <= 0 then return end
	CASE_RUNTIME.earnBtn.Visible = false
	CASE_RUNTIME.restoreCaseBtn.Visible = CASE_RUNTIME.isCaseMinimized
	if CASE_RUNTIME.isCaseMinimized then
		local restW = math.min(CASE_RUNTIME.Chrome.RESTORE_W, barW)
		CASE_RUNTIME.restoreCaseBtn.Size = UDim2.new(0, restW, 1, 0)
		CASE_RUNTIME.restoreCaseBtn.Position = UDim2.new(0, math.floor((barW - restW) / 2), 0, 0)
		CASE_RUNTIME.restoreCaseBtn.TextSize = CASE_RUNTIME.Chrome.fitText(restW, 8.8, 13, 10)
	end
end

function CASE_RUNTIME.layoutBottomBar()
	local w, h = CASE_RUNTIME.Chrome.guiSize()
	if w <= 0 or h <= 0 then return end
	local sc = math.max(CASE_RUNTIME.uiScale.Scale, 0.05)
	local k = CASE_RUNTIME.Chrome.k()
	CASE_RUNTIME.Chrome.barScale.Scale = k / sc

	-- ── ВСЁ НИЖЕ В ЭКРАННЫХ ПИКСЕЛЯХ ──
	local margin = CASE_RUNTIME.Chrome.HUD_MARGIN * k
	local hud = CASE_RUNTIME.Chrome.hudRect
	if not hud then return end
	local hudL = hud.l
	local hudW = hud.r - hud.l
	local hudR = hud.r
	local zoneKeepout = 22 + 62 + 12          -- кнопка ЗОНЫ (свой GUI, без масштаба) + зазор
	local zoneL = w - zoneKeepout
	local gapL = hudR + 10 * k
	local gapW = zoneL - gapL                 -- свободное место между всем HUD и ЗОНАМИ
	local barH = CASE_RUNTIME.Chrome.BAR_H * k

	local barW, cx, bottom
	if gapW >= 170 then
		-- место есть: по ЦЕНТРУ ЭКРАНА (как в исходном скрипте — под персонажем),
		-- а сдвигаем, только если иначе заденем HUD или кнопку ЗОНЫ
		barW = math.min(420 * k, gapW)
		cx = math.clamp(w / 2, gapL + barW / 2, zoneL - barW / 2)
		bottom = margin
	else
		-- узкий экран: прямо над HUD, той же ширины (колонку меню справа не задевает)
		barW = hudW
		cx = hudL + hudW / 2
		bottom = h - hud.t + 12 * k
	end

	-- ── ПЕРЕВОД В ЕДИНИЦЫ GUI ──
	-- размер: на экране он умножится на uiScale × ChromeFix = k
	CASE_RUNTIME.bottomCenterBar.Size = UDim2.new(0, math.floor(barW / k), 0, CASE_RUNTIME.Chrome.BAR_H)
	-- смещение: на экране умножится только на uiScale; якорь (0.5, 1) = низ-центр
	CASE_RUNTIME.bottomCenterBar.Position = UDim2.new(0, math.floor(cx / sc + 0.5), 1, -math.floor(bottom / sc + 0.5))

	CASE_RUNTIME.Chrome.barRect = { l = cx - barW / 2, t = h - bottom - barH, r = cx + barW / 2, b = h - bottom }
end

function CASE_RUNTIME.applyBottomBar()
	CASE_RUNTIME.layoutBottomBar()
	CASE_RUNTIME.syncBottomButtons()
end

CASE_RUNTIME.applyBottomBar()
CASE_RUNTIME.Chrome.on(CASE_RUNTIME.applyBottomBar)
task.defer(function()
	local cam = workspace.CurrentCamera
	if cam then
		cam:GetPropertyChangedSignal("ViewportSize"):Connect(CASE_RUNTIME.applyBottomBar)
	end
end)

-- =========================================================================
-- НИЖНИЙ ФИД ВЫПАВШИХ СКИНОВ (ПОЯВЛЯЕТСЯ ПРИ СВЕРНУТОМ ОКНЕ НА ПАРУ СЕКУНД)
-- =========================================================================
CASE_RUNTIME.miniDropFeed = Instance.new("Frame")
CASE_RUNTIME.miniDropFeed.Name = "MiniDropFeed"
CASE_RUNTIME.miniDropFeed.AnchorPoint = Vector2.new(0.5, 1)
CASE_RUNTIME.miniDropFeed.Size = UDim2.new(0, 540, 0, 104)
CASE_RUNTIME.miniDropFeed.Position = UDim2.new(0.5, 0, 1, -76)
CASE_RUNTIME.miniDropFeed.BackgroundColor3 = CASE_RUNTIME.THEME.BgDeep
CASE_RUNTIME.miniDropFeed.BackgroundTransparency = 0.08
CASE_RUNTIME.miniDropFeed.BorderSizePixel = 0
CASE_RUNTIME.miniDropFeed.Visible = false
CASE_RUNTIME.miniDropFeed.ZIndex = 18
CASE_RUNTIME.miniDropFeed.Parent = CASE_RUNTIME.screenGui
CASE_RUNTIME.addCorner(CASE_RUNTIME.miniDropFeed, 14)
CASE_RUNTIME.miniFeedStroke = CASE_RUNTIME.addStroke(CASE_RUNTIME.miniDropFeed, CASE_RUNTIME.THEME.Gold, 1.6, 0.15)

--[[ МИНИ-ФИД ДРОПА — над кнопкой «Заработать», а не по центру экрана.

	БЫЛО: позиция (0.5, 0, 1, −76) — центр ЭКРАНА, в масштабе окон.
	Кнопка же стоит по центру промежутка между HUD и ЗОНАМИ, поэтому фид
	висел со сдвигом ~100px, а на телефоне налезал на HUD и на кнопку,
	и текст в нём был 5px.

	ТЕПЕРЬ: фид встаёт над кнопкой, по её центру, и ужимается так, чтобы
	не задеть HUD, колонку меню справа и кнопку ЗОНЫ. Если прямо над
	кнопкой тесно (телефон в ландшафте) — поднимается выше HUD.
]]
CASE_RUNTIME.Chrome.feedScale = Instance.new("UIScale")
CASE_RUNTIME.Chrome.feedScale.Name = "ChromeFix"
CASE_RUNTIME.Chrome.feedScale.Parent = CASE_RUNTIME.miniDropFeed

-- прямоугольник видимого GuiObject в координатах этого GUI (или nil)
function CASE_RUNTIME.Chrome.rectOf(obj)
	if not (obj and obj:IsA("GuiObject") and obj.Visible) then return nil end
	local size = obj.AbsoluteSize
	if size.X <= 0 or size.Y <= 0 then return nil end
	local pos = obj.AbsolutePosition - CASE_RUNTIME.screenGui.AbsolutePosition
	return { l = pos.X, t = pos.Y, r = pos.X + size.X, b = pos.Y + size.Y }
end

-- верхние элементы СЛЕВА: «КОНТРАКТЫ И ДЕНЬ» и ADMIN PRO — фид их обходит;
-- баннер события — «потолок», выше которого фид не поднимается
function CASE_RUNTIME.Chrome.topObstacles()
	local lefts, ceiling = {}, nil
	local pg = CASE_RUNTIME.player:FindFirstChild("PlayerGui")
	local lg = pg and pg:FindFirstChild("LiveEngagementGui")
	if lg then
		local c = CASE_RUNTIME.Chrome.rectOf(lg:FindFirstChild("ContractsButton", true))
		if c then table.insert(lefts, c) end
		local b = CASE_RUNTIME.Chrome.rectOf(lg:FindFirstChild("LiveEventBanner", true))
		if b then ceiling = b.b + 8 end
	end
	local a = CASE_RUNTIME.Chrome.rectOf(CASE_RUNTIME.screenGui:FindFirstChild("AdminOpenButton"))
	if a then table.insert(lefts, a) end
	return lefts, ceiling
end

-- прямоугольник колонки меню (SideMenuController) в координатах этого GUI
function CASE_RUNTIME.Chrome.railRect()
	local pg = CASE_RUNTIME.player:FindFirstChild("PlayerGui")
	local menuGui = pg and pg:FindFirstChild("UnifiedRightMenuGui")
	local rail = menuGui and menuGui:FindFirstChild("ButtonsColumn", true)
	if not (rail and rail:IsA("GuiObject") and rail.Visible) then return nil end
	local size = rail.AbsoluteSize
	if size.X <= 0 or size.Y <= 0 then return nil end
	local pos = rail.AbsolutePosition - CASE_RUNTIME.screenGui.AbsolutePosition
	return { l = pos.X, t = pos.Y, r = pos.X + size.X, b = pos.Y + size.Y }
end

function CASE_RUNTIME.Chrome.layoutFeed()
	local feedW = CASE_RUNTIME.miniDropFeed.Size.X.Offset
	local feedH = CASE_RUNTIME.miniDropFeed.Size.Y.Offset
	if feedW <= 0 or feedH <= 0 then return end
	if not CASE_RUNTIME.Chrome.barRect then CASE_RUNTIME.layoutBottomBar() end
	local bar, hud = CASE_RUNTIME.Chrome.barRect, CASE_RUNTIME.Chrome.hudRect
	if not (bar and hud) then return end

	local w, h = CASE_RUNTIME.Chrome.guiSize()
	local sc = math.max(CASE_RUNTIME.uiScale.Scale, 0.05)
	local k = CASE_RUNTIME.Chrome.k()
	local rail = CASE_RUNTIME.Chrome.railRect()
	local lefts, ceiling = CASE_RUNTIME.Chrome.topObstacles()
	-- если баннера нет — потолок сразу под панелью Roblox (кнопки слева обходим отдельно)
	ceiling = ceiling or (CASE_RUNTIME.Chrome.safeTop() + 14)
	local zoneBox = 22 + 62 + 12
	local zone = { l = w - zoneBox, t = h - zoneBox, r = w, b = h }
	local pad = 12

	-- свободная полоса по X для вертикального диапазона [t, b]
	local function band(t, b)
		local L, R = pad, w - pad
		if hud.t < b and hud.b > t then L = math.max(L, hud.r + 8) end
		for _, o in ipairs(lefts) do
			if o.t < b and o.b > t then L = math.max(L, o.r + 8) end
		end
		if rail and rail.t < b and rail.b > t then R = math.min(R, rail.l - 8) end
		if zone.t < b and zone.b > t then R = math.min(R, zone.l) end
		return L, R
	end
	local function fitAt(bottomY)
		local L, R = band(bottomY - feedH * k, bottomY)
		-- не выше потолка: высота фида на экране = 104 × масштаб
		return math.min(k, (R - L) / feedW, (bottomY - ceiling) / feedH), L, R
	end

	-- A: сразу над кнопкой; B: выше и HUD, и кнопки
	local bottomA = bar.t - 8 * k
	local bottomB = math.min(bar.t, hud.t) - 8 * k
	local kA, LA, RA = fitAt(bottomA)
	local kB, LB, RB = fitAt(bottomB)
	local kf, L, R, bottomY
	if kA >= k * 0.9 or kA >= kB then
		kf, L, R, bottomY = kA, LA, RA, bottomA
	else
		kf, L, R, bottomY = kB, LB, RB, bottomB
	end
	local fitK = kf
	kf = math.max(kf, 0.45)       -- мельче уже не читается

	local fw = feedW * kf
	local lo = L + fw / 2
	local hi = math.max(lo, R - fw / 2)
	local cx = math.clamp((bar.l + bar.r) / 2, lo, hi)

	CASE_RUNTIME.Chrome.feedScale.Scale = kf / sc
	CASE_RUNTIME.miniDropFeed.Position = UDim2.new(0, math.floor(cx / sc + 0.5), 1, -math.floor((h - bottomY) / sc + 0.5))
	return fitK, k
end
CASE_RUNTIME.Chrome.on(function()
	if CASE_RUNTIME.miniDropFeed.Visible then CASE_RUNTIME.Chrome.layoutFeed() end
end)

CASE_RUNTIME.miniFeedHeader = Instance.new("TextLabel")
CASE_RUNTIME.miniFeedHeader.Name = "FeedHeader"
CASE_RUNTIME.miniFeedHeader.Size = UDim2.new(1, -20, 0, 18)
CASE_RUNTIME.miniFeedHeader.Position = UDim2.new(0, 10, 0, 5)
CASE_RUNTIME.miniFeedHeader.BackgroundTransparency = 1
CASE_RUNTIME.miniFeedHeader.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.miniDropHeaderText = "ВЫПАВШИЙ ДРОП"
CASE_RUNTIME.miniFeedHeader.Text = CASE_RUNTIME.miniDropHeaderText
CASE_RUNTIME.miniFeedHeader.TextSize = 11
CASE_RUNTIME.miniFeedHeader.TextXAlignment = Enum.TextXAlignment.Left
CASE_RUNTIME.miniFeedHeader.TextTruncate = Enum.TextTruncate.AtEnd
CASE_RUNTIME.miniFeedHeader.TextColor3 = CASE_RUNTIME.THEME.Gold
CASE_RUNTIME.miniFeedHeader.ZIndex = 19
CASE_RUNTIME.miniFeedHeader.Parent = CASE_RUNTIME.miniDropFeed

CASE_RUNTIME.miniCardsRow = Instance.new("Frame")
CASE_RUNTIME.miniCardsRow.Name = "CardsRow"
CASE_RUNTIME.miniCardsRow.Size = UDim2.new(1, -16, 0, 72)
CASE_RUNTIME.miniCardsRow.Position = UDim2.new(0, 8, 0, 25)
CASE_RUNTIME.miniCardsRow.BackgroundTransparency = 1
CASE_RUNTIME.miniCardsRow.ZIndex = 19
CASE_RUNTIME.miniCardsRow.Parent = CASE_RUNTIME.miniDropFeed

CASE_RUNTIME.miniFeedToken = 0
CASE_RUNTIME.showMiniDropFeed = nil

function CASE_RUNTIME.hideMiniDropFeed()
	CASE_RUNTIME.miniFeedToken += 1
	CASE_RUNTIME.miniDropFeed.Visible = false
end

CASE_RUNTIME.showMiniDropFeed = function(wonList, caseId, autoSoldSuffix)
	if not CASE_RUNTIME.isCaseMinimized or type(wonList) ~= "table" or #wonList == 0 then
		CASE_RUNTIME.hideMiniDropFeed()
		return
	end

	CASE_RUNTIME.miniFeedToken += 1
	local myToken = CASE_RUNTIME.miniFeedToken

	for _, child in ipairs(CASE_RUNTIME.miniCardsRow:GetChildren()) do
		child:Destroy()
	end

	--[[ Сколько карточек показать. Раньше всегда до 3 — на узком телефоне
		590px ужимались до 240px, и текст становился 5px. Теперь, если
		3 не влезают почти в полный размер, показываем 2, потом 1 —
		но крупно. Сумма в заголовке всё равно считается по всему дропу. ]]
	local count, feedW = 1, 320
	for c = math.clamp(#wonList, 1, 3), 1, -1 do
		count = c
		feedW = (c == 1) and 320 or ((c == 2) and 460 or 590)
		CASE_RUNTIME.miniDropFeed.Size = UDim2.new(0, feedW, 0, 104)
		local fitK, fullK = CASE_RUNTIME.Chrome.layoutFeed()   -- над кнопкой «Заработать», без наездов
		if fitK and fullK and fitK >= fullK * 0.8 then break end
	end

	local totalPrice = 0
	for _, it in ipairs(wonList) do
		totalPrice += math.max(0, tonumber(it.Price) or 0)
	end
	CASE_RUNTIME.miniFeedHeader.Text = string.format(
		"🎁 ДРОП ×%d  •  Сумма: $%s%s",
		#wonList,   -- было count (макс. 3), а сумма считалась по всем скинам
		CASE_RUNTIME.formatCompactMoney(totalPrice),
		autoSoldSuffix or ""
	)

	local gap = 8
	local rowW = feedW - 16
	local cardW = math.floor((rowW - gap * (count - 1)) / count)

	for i = 1, count do
		local item = wonList[i]
		local rColor = CASE_RUNTIME.RarityColors[item.Rarity] or CASE_RUNTIME.THEME.Border
		local mutation = CASE_RUNTIME.getMutation(item)
		local wear = CASE_RUNTIME.getWear(item)
		local accent = mutation and mutation.Color or (wear and wear.Color or rColor)

		local card = Instance.new("Frame")
		card.Name = "MiniDropCard_" .. tostring(i)
		card.Size = UDim2.new(0, cardW, 1, 0)
		card.Position = UDim2.new(0, (i - 1) * (cardW + gap), 0, 0)
		card.BackgroundColor3 = CASE_RUNTIME.THEME.BgCardSoft
		card.BorderSizePixel = 0
		card.ZIndex = 20
		card.Parent = CASE_RUNTIME.miniCardsRow
		CASE_RUNTIME.addCorner(card, 10)
		CASE_RUNTIME.addStroke(card, accent, 1.5, 0.1)

		CASE_RUNTIME.addSkinImage(card, item, caseId, UDim2.new(0, 54, 0, 54), UDim2.new(0, 8, 0.5, -27), 21)

		local titleLbl = Instance.new("TextLabel")
		titleLbl.Size = UDim2.new(1, -70, 0, 20)
		titleLbl.Position = UDim2.new(0, 68, 0, 8)
		titleLbl.BackgroundTransparency = 1
		titleLbl.Font = CASE_RUNTIME.FONT_BOLD
		titleLbl.TextSize = 12
		titleLbl.TextXAlignment = Enum.TextXAlignment.Left
		titleLbl.TextTruncate = Enum.TextTruncate.AtEnd
		titleLbl.TextColor3 = CASE_RUNTIME.THEME.TextMain
		titleLbl.Text = item.Name
		titleLbl.ZIndex = 21
		titleLbl.Parent = card

		local priceLbl = Instance.new("TextLabel")
		priceLbl.Size = UDim2.new(1, -70, 0, 18)
		priceLbl.Position = UDim2.new(0, 68, 0, 28)
		priceLbl.BackgroundTransparency = 1
		priceLbl.Font = CASE_RUNTIME.FONT_BLACK
		priceLbl.TextSize = 12
		priceLbl.TextXAlignment = Enum.TextXAlignment.Left
		priceLbl.TextTruncate = Enum.TextTruncate.AtEnd
		priceLbl.TextColor3 = Color3.fromRGB(110, 255, 156)
		priceLbl.Text = "$" .. CASE_RUNTIME.formatCompactMoney(item.Price or 0)
		priceLbl.ZIndex = 21
		priceLbl.Parent = card

		local metaLbl = Instance.new("TextLabel")
		metaLbl.Size = UDim2.new(1, -70, 0, 14)
		metaLbl.Position = UDim2.new(0, 68, 0, 48)
		metaLbl.BackgroundTransparency = 1
		metaLbl.Font = CASE_RUNTIME.FONT_BOLD
		metaLbl.TextSize = 9
		metaLbl.TextXAlignment = Enum.TextXAlignment.Left
		metaLbl.TextTruncate = Enum.TextTruncate.AtEnd
		metaLbl.TextColor3 = accent
		local metaParts = {}
		if wear then table.insert(metaParts, wear.Short) end
		if mutation then
			table.insert(metaParts, mutation.Name .. " ×" .. tostring(mutation.Multiplier))
		elseif item.Rarity and item.Rarity ~= "" then
			table.insert(metaParts, item.Rarity)
		end
		metaLbl.Text = table.concat(metaParts, " • ")
		metaLbl.ZIndex = 21
		metaLbl.Parent = card
	end

	CASE_RUNTIME.miniFeedStroke.Color = CASE_RUNTIME.currentAccentColor or CASE_RUNTIME.THEME.Gold
	CASE_RUNTIME.miniDropFeed.Visible = true

	-- Автоскрытие через 3с — но только если фид всё ещё «наш».
	-- Раньше проверялся и токен, и из-за этого при следующем прокруте
	-- (который увеличивал токен) таймер предыдущего вызова мог погасить
	-- уже НОВЫЙ фид. Теперь гасим только если токен не менялся.
	task.delay(3.0, function()
		if myToken == CASE_RUNTIME.miniFeedToken then
			CASE_RUNTIME.miniDropFeed.Visible = false
		end
	end)
end

-- =========================================================================
-- ПРАВАЯ ПАНЕЛЬ НАВИГАЦИИ (КЕЙСЫ И ИНВЕНТАРЬ)
-- =========================================================================
CASE_RUNTIME.navRail = Instance.new("Frame")
CASE_RUNTIME.navRail.Name = "RightNavRail"
CASE_RUNTIME.navRail.AnchorPoint = Vector2.new(1, 0.5)
CASE_RUNTIME.navRail.Size = UDim2.new(0, 112, 0, 224)
CASE_RUNTIME.navRail.Position = UDim2.new(1, -18, 0.5, 0)
CASE_RUNTIME.navRail.BackgroundTransparency = 1
CASE_RUNTIME.navRail.ZIndex = 12
CASE_RUNTIME.navRail.Parent = CASE_RUNTIME.screenGui

function CASE_RUNTIME.createNavTile(name, yPos, glyph, titleText, accentColor)
	local btn = Instance.new("TextButton")
	btn.Name = name
	btn.Size = UDim2.new(1, 0, 0, 104)
	btn.Position = UDim2.new(0, 0, 0, yPos)
	btn.BackgroundColor3 = CASE_RUNTIME.THEME.BgCard
	btn.BorderSizePixel = 0
	btn.Text = ""
	btn.ZIndex = 13
	btn.Parent = CASE_RUNTIME.navRail
	CASE_RUNTIME.addCorner(btn, 14)
	CASE_RUNTIME.addStroke(btn, accentColor, 1.8, 0.15)
	CASE_RUNTIME.addGradient(btn, Color3.fromRGB(30, 36, 52), Color3.fromRGB(18, 21, 31), 90)
	CASE_RUNTIME.bindHover(btn, CASE_RUNTIME.THEME.BgCard, Color3.fromRGB(34, 41, 58))

	local icon = Instance.new("TextLabel")
	icon.Size = UDim2.new(1, 0, 0, 42)
	icon.Position = UDim2.new(0, 0, 0, 10)
	icon.BackgroundTransparency = 1
	icon.Font = CASE_RUNTIME.FONT_BOLD
	icon.TextSize = 27
	icon.TextColor3 = CASE_RUNTIME.THEME.TextMain
	icon.Text = glyph
	icon.ZIndex = 14
	icon.Parent = btn

	local cap = Instance.new("TextLabel")
	cap.Name = "Caption"
	cap.Size = UDim2.new(1, -10, 0, 38)
	cap.Position = UDim2.new(0, 5, 0, 56)
	cap.BackgroundTransparency = 1
	cap.Font = CASE_RUNTIME.FONT_BOLD
	cap.TextSize = 13
	cap.TextWrapped = true
	cap.TextColor3 = accentColor
	cap.Text = titleText
	cap.ZIndex = 14
	cap.Parent = btn
	CASE_RUNTIME.addTextStroke(cap, 1.1)

	return btn, cap
end

CASE_RUNTIME.casesSquareBtn = CASE_RUNTIME.createNavTile("CasesSquareButton", 0, "📦", "КЕЙСЫ", CASE_RUNTIME.THEME.Gold)
CASE_RUNTIME.invSquareBtn, CASE_RUNTIME.invCaptionLbl = CASE_RUNTIME.createNavTile("InventorySquareButton", 118, "🎒", "ИНВЕНТАРЬ\n(0)", CASE_RUNTIME.THEME.Cyan)

-- =========================================================================
-- ОКНО 1: ПАНЕЛЬ ОТКРЫТИЯ КЕЙСА (АДАПТИВНЫЙ РАЗМЕР ПОД ×1 / ×2 / ×3 + СВОРАЧИВАНИЕ)
-- =========================================================================
CASE_RUNTIME.CASE_UI = {
	PanelTop = Color3.fromRGB(17, 28, 46),
	PanelBottom = Color3.fromRGB(8, 14, 25),
	PanelBorder = Color3.fromRGB(51, 70, 98),
	HeaderTop = Color3.fromRGB(255, 128, 47),
	HeaderBottom = Color3.fromRGB(226, 61, 39),
	HeaderDark = Color3.fromRGB(164, 48, 37),
	HeaderText = Color3.fromRGB(255, 250, 246),
	HeaderButton = Color3.fromRGB(31, 48, 71),
	HeaderButtonBorder = Color3.fromRGB(78, 104, 141),
	ReelSurface = Color3.fromRGB(11, 19, 33),
	ReelBorder = Color3.fromRGB(47, 65, 92),
	CardTop = Color3.fromRGB(31, 44, 64),
	ContentSurface = Color3.fromRGB(11, 19, 33),
	ContentGreen = Color3.fromRGB(83, 220, 139),
	ModeSurface = Color3.fromRGB(13, 21, 35),
	ModeIdle = Color3.fromRGB(24, 34, 51),
	BlueTop = Color3.fromRGB(73, 164, 255),
	BlueBottom = Color3.fromRGB(37, 105, 213),
	OpenGreenTop = Color3.fromRGB(68, 226, 119),
	OpenGreenBottom = Color3.fromRGB(24, 157, 75),
}

CASE_RUNTIME.CASE_CONTENT_MARGIN = 20
CASE_RUNTIME.CASE_REELS_Y = 100
CASE_RUNTIME.CASE_LAYOUT_PRESETS = {
	[1] = {
		PanelW = 820,
		PanelH = 600,
		ReelsH = 196,
		LaneH = 196,
		LaneGap = 0,
		CardH = 166,
	},
	[2] = {
		PanelW = 860,
		PanelH = 670,
		ReelsH = 272,
		LaneH = 132,
		LaneGap = 8,
		CardH = 122,
	},
	[3] = {
		PanelW = 900,
		PanelH = 760,
		ReelsH = 360,
		LaneH = 114,
		LaneGap = 9,
		CardH = 106,
	},
}

CASE_RUNTIME.CARD_WIDTH = 146
CASE_RUNTIME.CARD_GAP = 12
CASE_RUNTIME.TOTAL_CARDS = 55
CASE_RUNTIME.WIN_INDEX = 48

CASE_RUNTIME.casePanelShadow = Instance.new("Frame")
CASE_RUNTIME.casePanelShadow.Name = "CaseOpeningPanelShadow"
CASE_RUNTIME.casePanelShadow.AnchorPoint = Vector2.new(0.5, 0.5)
CASE_RUNTIME.casePanelShadow.Size = UDim2.new(0, 820, 0, 600)
CASE_RUNTIME.casePanelShadow.Position = UDim2.new(0.5, 0, 0.5, 22)
CASE_RUNTIME.casePanelShadow.BackgroundColor3 = Color3.fromRGB(1, 5, 12)
CASE_RUNTIME.casePanelShadow.BackgroundTransparency = 0.42
CASE_RUNTIME.casePanelShadow.BorderSizePixel = 0
CASE_RUNTIME.casePanelShadow.Visible = false
CASE_RUNTIME.casePanelShadow.ZIndex = 29
CASE_RUNTIME.casePanelShadow.Parent = CASE_RUNTIME.screenGui
CASE_RUNTIME.addCorner(CASE_RUNTIME.casePanelShadow, 18)

CASE_RUNTIME.casePanel = Instance.new("Frame")
CASE_RUNTIME.casePanel.Name = "CaseOpeningPanel"
CASE_RUNTIME.casePanel.AnchorPoint = Vector2.new(0.5, 0.5)
CASE_RUNTIME.casePanel.Size = UDim2.new(0, 820, 0, 600)
CASE_RUNTIME.casePanel.Position = UDim2.new(0.5, 0, 0.5, 14)
CASE_RUNTIME.casePanel.BackgroundColor3 = Color3.new(1, 1, 1)
CASE_RUNTIME.casePanel.BackgroundTransparency = 0.02
CASE_RUNTIME.casePanel.BorderSizePixel = 0
CASE_RUNTIME.casePanel.Visible = false
CASE_RUNTIME.casePanel.ZIndex = 30
CASE_RUNTIME.casePanel.Parent = CASE_RUNTIME.screenGui
CASE_RUNTIME.addCorner(CASE_RUNTIME.casePanel, 16)
CASE_RUNTIME.panelStroke = CASE_RUNTIME.addStroke(CASE_RUNTIME.casePanel, Color3.new(1, 1, 1), 1.8, 0)
CASE_RUNTIME.panelStrokeGradient = Instance.new("UIGradient")
CASE_RUNTIME.panelStrokeGradient.Name = "PanelStrokeGradient"
CASE_RUNTIME.panelStrokeGradient.Rotation = 90
CASE_RUNTIME.panelStrokeGradient.Color = ColorSequence.new(Color3.fromHex("#38BDF8"), Color3.fromHex("#1E293B"))
CASE_RUNTIME.panelStrokeGradient.Transparency = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 0.35),
	NumberSequenceKeypoint.new(1, 0.65),
})
CASE_RUNTIME.panelStrokeGradient.Parent = CASE_RUNTIME.panelStroke
CASE_RUNTIME.addGradient(CASE_RUNTIME.casePanel, Color3.fromHex("#131C31"), Color3.fromHex("#090D18"), 135)

-- Дополнительные фоновые слои ограничены габаритами окна и остаются ниже контента.
CASE_RUNTIME.caseAtmosphere = Instance.new("Frame")
CASE_RUNTIME.caseAtmosphere.Name = "CaseAtmosphere"
CASE_RUNTIME.caseAtmosphere.Size = UDim2.new(1, -32, 1, -32)
CASE_RUNTIME.caseAtmosphere.Position = UDim2.new(0, 16, 0, 16)
CASE_RUNTIME.caseAtmosphere.BackgroundTransparency = 1
CASE_RUNTIME.caseAtmosphere.BorderSizePixel = 0
CASE_RUNTIME.caseAtmosphere.Active = false
CASE_RUNTIME.caseAtmosphere.Selectable = false
CASE_RUNTIME.caseAtmosphere.ClipsDescendants = true
CASE_RUNTIME.caseAtmosphere.ZIndex = 31
CASE_RUNTIME.caseAtmosphere.Parent = CASE_RUNTIME.casePanel

function CASE_RUNTIME.addAtmosphereSpot(name, color, size, position, peakTransparency)
	local spot = Instance.new("Frame")
	spot.Name = name
	spot.Size = size
	spot.Position = position
	spot.BackgroundColor3 = color
	spot.BackgroundTransparency = 0
	spot.BorderSizePixel = 0
	spot.Active = false
	spot.Selectable = false
	spot.ZIndex = 31
	spot.Parent = CASE_RUNTIME.caseAtmosphere
	CASE_RUNTIME.addCorner(spot, math.floor(size.Y.Offset * 0.5))

	local fade = Instance.new("UIGradient")
	fade.Name = "SoftSpotFade"
	fade.Rotation = 90
	fade.Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.new(1, 1, 1))
	fade.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.18, 0.98),
		NumberSequenceKeypoint.new(0.36, 0.94),
		NumberSequenceKeypoint.new(0.5, peakTransparency),
		NumberSequenceKeypoint.new(0.64, 0.94),
		NumberSequenceKeypoint.new(0.82, 0.98),
		NumberSequenceKeypoint.new(1, 1),
	})
	fade.Parent = spot
	return spot
end

CASE_RUNTIME.addAtmosphereSpot(
	"WarmCaseAtmosphere",
	Color3.fromHex("#F97316"),
	UDim2.new(0, 620, 0, 280),
	UDim2.new(0.5, -310, 0, 48),
	0.88
)
CASE_RUNTIME.addAtmosphereSpot(
	"CoolCaseAtmosphere",
	Color3.fromHex("#0EA5E9"),
	UDim2.new(0, 620, 0, 260),
	UDim2.new(0.5, -310, 0, 382),
	0.90
)

-- Тонкие диагонали с шагом 36 px имитируют tile-паттерн без внешнего image asset.
for directionIndex, rotation in ipairs({45, -45}) do
	for lineIndex = -26, 26 do
		local patternLine = Instance.new("Frame")
		patternLine.Name = string.format("PanelPattern_%d_%02d", directionIndex, lineIndex + 27)
		patternLine.AnchorPoint = Vector2.new(0.5, 0.5)
		patternLine.Size = UDim2.new(0, 1, 0, 1300)
		patternLine.Position = UDim2.new(0.5, lineIndex * 36, 0.5, 0)
		patternLine.Rotation = rotation
		patternLine.BackgroundColor3 = Color3.fromHex("#94A3B8")
		patternLine.BackgroundTransparency = 0.95
		patternLine.BorderSizePixel = 0
		patternLine.Active = false
		patternLine.Selectable = false
		patternLine.ZIndex = 31
		patternLine.Parent = CASE_RUNTIME.caseAtmosphere
	end
end

CASE_RUNTIME.contentsSurface = Instance.new("Frame")
CASE_RUNTIME.contentsSurface.Name = "ContentsSectionSurface"
CASE_RUNTIME.contentsSurface.Position = UDim2.new(0, CASE_RUNTIME.CASE_CONTENT_MARGIN - 8, 0, 390)
CASE_RUNTIME.contentsSurface.Size = UDim2.new(1, -(CASE_RUNTIME.CASE_CONTENT_MARGIN * 2 - 16), 0, 194)
CASE_RUNTIME.contentsSurface.BackgroundColor3 = Color3.fromHex("#0A0F1C")
CASE_RUNTIME.contentsSurface.BackgroundTransparency = 0.35
CASE_RUNTIME.contentsSurface.BorderSizePixel = 0
CASE_RUNTIME.contentsSurface.Active = false
CASE_RUNTIME.contentsSurface.Selectable = false
CASE_RUNTIME.contentsSurface.ZIndex = 31
CASE_RUNTIME.contentsSurface.Parent = CASE_RUNTIME.casePanel
CASE_RUNTIME.addCorner(CASE_RUNTIME.contentsSurface, 12)

CASE_RUNTIME.casePanel:GetPropertyChangedSignal("Visible"):Connect(function()
	CASE_RUNTIME.casePanelShadow.Visible = CASE_RUNTIME.casePanel.Visible
	CASE_RUNTIME.casePanelResponsiveMode = CASE_RUNTIME.casePanel.Visible
	if CASE_RUNTIME.updateResponsiveScale then CASE_RUNTIME.updateResponsiveScale() end
end)

CASE_RUNTIME.caseHeader = Instance.new("Frame")
CASE_RUNTIME.caseHeader.Name = "CaseHeaderBar"
CASE_RUNTIME.caseHeader.Size = UDim2.new(1, -4, 0, 70)
CASE_RUNTIME.caseHeader.Position = UDim2.new(0, 2, 0, 2)
CASE_RUNTIME.caseHeader.BackgroundColor3 = Color3.new(1, 1, 1)
CASE_RUNTIME.caseHeader.BorderSizePixel = 0
CASE_RUNTIME.caseHeader.ClipsDescendants = true
CASE_RUNTIME.caseHeader.ZIndex = 31
CASE_RUNTIME.caseHeader.Parent = CASE_RUNTIME.casePanel
CASE_RUNTIME.addCorner(CASE_RUNTIME.caseHeader, 15)
CASE_RUNTIME.addGradient(CASE_RUNTIME.caseHeader, CASE_RUNTIME.CASE_UI.HeaderTop, CASE_RUNTIME.CASE_UI.HeaderBottom, 0)

-- Тонкие диагональные блики повторяют полосы на оранжевой шапке из референса.
for i = 1, 6 do
	local stripe = Instance.new("Frame")
	stripe.Name = "HeaderSheen_" .. tostring(i)
	stripe.Size = UDim2.new(0, 42, 1, 18)
	stripe.Position = UDim2.new(0, 170 + (i - 1) * 82, 0, -9)
	stripe.Rotation = 18
	stripe.BackgroundColor3 = Color3.fromRGB(255, 232, 194)
	stripe.BackgroundTransparency = 0.91
	stripe.BorderSizePixel = 0
	stripe.ZIndex = 31
	stripe.Parent = CASE_RUNTIME.caseHeader
	local stripeGradient = Instance.new("UIGradient")
	stripeGradient.Rotation = 0
	stripeGradient.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.45, 0.42),
		NumberSequenceKeypoint.new(1, 1),
	})
	stripeGradient.Parent = stripe
end

local headerBottomEdge = Instance.new("Frame")
headerBottomEdge.Name = "HeaderBottomEdge"
headerBottomEdge.Size = UDim2.new(1, 0, 0, 4)
headerBottomEdge.Position = UDim2.new(0, 0, 1, -4)
headerBottomEdge.BackgroundColor3 = CASE_RUNTIME.CASE_UI.HeaderDark
headerBottomEdge.BackgroundTransparency = 0.08
headerBottomEdge.BorderSizePixel = 0
headerBottomEdge.ZIndex = 32
headerBottomEdge.Parent = CASE_RUNTIME.caseHeader

CASE_RUNTIME.caseIcon = Instance.new("TextLabel")
CASE_RUNTIME.caseIcon.Name = "CaseIcon"
CASE_RUNTIME.caseIcon.Size = UDim2.new(0, 34, 0, 40)
CASE_RUNTIME.caseIcon.Position = UDim2.new(0, 15, 0.5, -20)
CASE_RUNTIME.caseIcon.BackgroundTransparency = 1
CASE_RUNTIME.caseIcon.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.caseIcon.Text = "📦"
CASE_RUNTIME.caseIcon.TextSize = 25
CASE_RUNTIME.caseIcon.ZIndex = 34
CASE_RUNTIME.caseIcon.Parent = CASE_RUNTIME.caseHeader

CASE_RUNTIME.caseTitleLabel = Instance.new("TextLabel")
CASE_RUNTIME.caseTitleLabel.Size = UDim2.new(1, -330, 1, 0)
CASE_RUNTIME.caseTitleLabel.Position = UDim2.new(0, 52, 0, 0)
CASE_RUNTIME.caseTitleLabel.BackgroundTransparency = 1
CASE_RUNTIME.caseTitleLabel.Font = CASE_RUNTIME.FONT_BLACK
CASE_RUNTIME.caseTitleLabel.TextSize = 22
CASE_RUNTIME.caseTitleLabel.TextXAlignment = Enum.TextXAlignment.Left
CASE_RUNTIME.caseTitleLabel.TextYAlignment = Enum.TextYAlignment.Center
CASE_RUNTIME.caseTitleLabel.TextTruncate = Enum.TextTruncate.AtEnd
CASE_RUNTIME.caseTitleLabel.TextColor3 = CASE_RUNTIME.CASE_UI.HeaderText
CASE_RUNTIME.caseTitleLabel.Text = "КЕЙС: " .. CASE_RUNTIME.currentCaseName
CASE_RUNTIME.caseTitleLabel.ZIndex = 34
CASE_RUNTIME.caseTitleLabel.Parent = CASE_RUNTIME.caseHeader
CASE_RUNTIME.addTextStroke(CASE_RUNTIME.caseTitleLabel, 1.25, Color3.fromRGB(91, 34, 25))

CASE_RUNTIME.switchCaseQuickBtn = Instance.new("TextButton")
CASE_RUNTIME.switchCaseQuickBtn.Size = UDim2.new(0, 126, 0, 38)
CASE_RUNTIME.switchCaseQuickBtn.Position = UDim2.new(1, -244, 0.5, -19)
CASE_RUNTIME.switchCaseQuickBtn.BackgroundColor3 = CASE_RUNTIME.CASE_UI.HeaderButton
CASE_RUNTIME.switchCaseQuickBtn.BorderSizePixel = 0
CASE_RUNTIME.switchCaseQuickBtn.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.switchCaseQuickBtn.TextSize = 13
CASE_RUNTIME.switchCaseQuickBtn.TextColor3 = CASE_RUNTIME.THEME.TextMain
CASE_RUNTIME.switchCaseQuickBtn.Text = "СМЕНИТЬ"
CASE_RUNTIME.switchCaseQuickBtn.ZIndex = 34
CASE_RUNTIME.switchCaseQuickBtn.Parent = CASE_RUNTIME.caseHeader
CASE_RUNTIME.addCorner(CASE_RUNTIME.switchCaseQuickBtn, 9)
CASE_RUNTIME.addStroke(CASE_RUNTIME.switchCaseQuickBtn, CASE_RUNTIME.CASE_UI.HeaderButtonBorder, 1.4, 0.12)
CASE_RUNTIME.bindHover(CASE_RUNTIME.switchCaseQuickBtn, CASE_RUNTIME.CASE_UI.HeaderButton, Color3.fromRGB(48, 68, 96))

CASE_RUNTIME.minimizeCaseBtn = Instance.new("TextButton")
CASE_RUNTIME.minimizeCaseBtn.Name = "MinimizeCaseButton"
CASE_RUNTIME.minimizeCaseBtn.Size = UDim2.new(0, 38, 0, 38)
CASE_RUNTIME.minimizeCaseBtn.Position = UDim2.new(1, -104, 0.5, -19)
CASE_RUNTIME.minimizeCaseBtn.BackgroundColor3 = CASE_RUNTIME.CASE_UI.HeaderButton
CASE_RUNTIME.minimizeCaseBtn.BorderSizePixel = 0
CASE_RUNTIME.minimizeCaseBtn.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.minimizeCaseBtn.TextSize = 24
CASE_RUNTIME.minimizeCaseBtn.TextColor3 = Color3.fromRGB(224, 237, 255)
CASE_RUNTIME.minimizeCaseBtn.Text = "−"
CASE_RUNTIME.minimizeCaseBtn.ZIndex = 34
CASE_RUNTIME.minimizeCaseBtn.Parent = CASE_RUNTIME.caseHeader
CASE_RUNTIME.addCorner(CASE_RUNTIME.minimizeCaseBtn, 9)
CASE_RUNTIME.addStroke(CASE_RUNTIME.minimizeCaseBtn, CASE_RUNTIME.CASE_UI.HeaderButtonBorder, 1.4, 0.12)
CASE_RUNTIME.bindHover(CASE_RUNTIME.minimizeCaseBtn, CASE_RUNTIME.CASE_UI.HeaderButton, Color3.fromRGB(48, 68, 96))

CASE_RUNTIME.closeCaseBtn = Instance.new("TextButton")
CASE_RUNTIME.closeCaseBtn.Size = UDim2.new(0, 38, 0, 38)
CASE_RUNTIME.closeCaseBtn.Position = UDim2.new(1, -56, 0.5, -19)
CASE_RUNTIME.closeCaseBtn.BackgroundColor3 = Color3.fromRGB(204, 53, 53)
CASE_RUNTIME.closeCaseBtn.BorderSizePixel = 0
CASE_RUNTIME.closeCaseBtn.Font = CASE_RUNTIME.FONT_BLACK
CASE_RUNTIME.closeCaseBtn.TextSize = 22
CASE_RUNTIME.closeCaseBtn.TextColor3 = CASE_RUNTIME.THEME.TextMain
CASE_RUNTIME.closeCaseBtn.Text = "×"
CASE_RUNTIME.closeCaseBtn.ZIndex = 34
CASE_RUNTIME.closeCaseBtn.Parent = CASE_RUNTIME.caseHeader
CASE_RUNTIME.addCorner(CASE_RUNTIME.closeCaseBtn, 9)
CASE_RUNTIME.addStroke(CASE_RUNTIME.closeCaseBtn, Color3.fromRGB(255, 137, 125), 1.3, 0.22)
CASE_RUNTIME.bindHover(CASE_RUNTIME.closeCaseBtn, Color3.fromRGB(204, 53, 53), Color3.fromRGB(235, 78, 84))

CASE_RUNTIME.reelsHolder = Instance.new("Frame")
CASE_RUNTIME.reelsHolder.Name = "ReelsHolder"
CASE_RUNTIME.reelsHolder.Size = UDim2.new(1, -(CASE_RUNTIME.CASE_CONTENT_MARGIN * 2), 0, 196)
CASE_RUNTIME.reelsHolder.Position = UDim2.new(0, CASE_RUNTIME.CASE_CONTENT_MARGIN, 0, CASE_RUNTIME.CASE_REELS_Y)
CASE_RUNTIME.reelsHolder.BackgroundTransparency = 1
CASE_RUNTIME.reelsHolder.ZIndex = 31
CASE_RUNTIME.reelsHolder.Parent = CASE_RUNTIME.casePanel

CASE_RUNTIME.resultPill = Instance.new("Frame")
CASE_RUNTIME.resultPill.Name = "ResultPill"
CASE_RUNTIME.resultPill.Size = UDim2.new(1, -(CASE_RUNTIME.CASE_CONTENT_MARGIN * 2), 0, 20)
CASE_RUNTIME.resultPill.Position = UDim2.new(0, CASE_RUNTIME.CASE_CONTENT_MARGIN, 0, 299)
CASE_RUNTIME.resultPill.BackgroundColor3 = Color3.fromRGB(15, 25, 42)
CASE_RUNTIME.resultPill.BorderSizePixel = 0
CASE_RUNTIME.resultPill.Visible = false
CASE_RUNTIME.resultPill.ZIndex = 31
CASE_RUNTIME.resultPill.Parent = CASE_RUNTIME.casePanel
CASE_RUNTIME.addCorner(CASE_RUNTIME.resultPill, 9)
CASE_RUNTIME.addStroke(CASE_RUNTIME.resultPill, CASE_RUNTIME.CASE_UI.ReelBorder, 1.1, 0.2)

-- ⚠️ ZIndex важен: окно дропа (z=40) рисуется ПОВЕРХ этой полоски,
-- чтобы текст «Открываем кейс...» не просвечивал сквозь карточку скина.
CASE_RUNTIME.winBanner = Instance.new("TextLabel")
CASE_RUNTIME.winBanner.Size = UDim2.new(1, -20, 1, 0)
CASE_RUNTIME.winBanner.Position = UDim2.new(0, 10, 0, 0)
CASE_RUNTIME.winBanner.BackgroundTransparency = 1
CASE_RUNTIME.winBanner.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.winBanner.TextSize = 12
CASE_RUNTIME.winBanner.TextTruncate = Enum.TextTruncate.AtEnd
CASE_RUNTIME.winBanner.TextColor3 = CASE_RUNTIME.THEME.TextMain
CASE_RUNTIME.winBanner.Text = "Стоимость открытия: " .. CASE_RUNTIME.currentCasePrice .. "$"
CASE_RUNTIME.winBanner.ZIndex = 32
CASE_RUNTIME.winBanner.Parent = CASE_RUNTIME.resultPill

CASE_RUNTIME.controlsBar = Instance.new("Frame")
CASE_RUNTIME.controlsBar.Name = "ControlsBar"
CASE_RUNTIME.controlsBar.Size = UDim2.new(1, -(CASE_RUNTIME.CASE_CONTENT_MARGIN * 2), 0, 46)
CASE_RUNTIME.controlsBar.Position = UDim2.new(0, CASE_RUNTIME.CASE_CONTENT_MARGIN, 0, 323)
CASE_RUNTIME.controlsBar.BackgroundTransparency = 1
CASE_RUNTIME.controlsBar.ZIndex = 31
CASE_RUNTIME.controlsBar.Parent = CASE_RUNTIME.casePanel

CASE_RUNTIME.modeGroup = Instance.new("Frame")
CASE_RUNTIME.modeGroup.Name = "OpenCountGroup"
CASE_RUNTIME.modeGroup.Size = UDim2.new(0, 184, 1, 0)
CASE_RUNTIME.modeGroup.Position = UDim2.new(0, 0, 0, 0)
CASE_RUNTIME.modeGroup.BackgroundColor3 = CASE_RUNTIME.CASE_UI.ModeSurface
CASE_RUNTIME.modeGroup.BorderSizePixel = 0
CASE_RUNTIME.modeGroup.ZIndex = 32
CASE_RUNTIME.modeGroup.Parent = CASE_RUNTIME.controlsBar
CASE_RUNTIME.addCorner(CASE_RUNTIME.modeGroup, 11)
CASE_RUNTIME.addStroke(CASE_RUNTIME.modeGroup, CASE_RUNTIME.CASE_UI.ReelBorder, 1.2, 0.1)

CASE_RUNTIME.CONTROL_COLORS = {
	ModeTop = Color3.fromHex("#3B82F6"),
	ModeBottom = Color3.fromHex("#1D4ED8"),
	ModeBorder = Color3.fromHex("#60A5FA"),
	OpenTop = Color3.fromHex("#10B981"),
	OpenBottom = Color3.fromHex("#047857"),
	OpenBorder = Color3.fromHex("#34D399"),
	AutoOffTop = Color3.fromHex("#27354F"),
	AutoOffBottom = Color3.fromHex("#1E293B"),
	AutoOffBorder = Color3.fromHex("#475569"),
	AutoButtonOffBorder = Color3.fromHex("#64748B"),
	AutoButtonOffInnerBorder = Color3.fromHex("#40536B"),
	AutoOnTop = Color3.fromHex("#F59E0B"),
	AutoOnBottom = Color3.fromHex("#D97706"),
	AutoOnBorder = Color3.fromHex("#FDE047"),
	AutoButtonOnInnerBorder = Color3.fromHex("#C96D0B"),
	AutoButtonOnGlow = Color3.fromHex("#FBBF24"),
	ModeHoverBackground = Color3.fromHex("#28354D"),
	ModeHoverBorder = Color3.fromHex("#60A5FA"),
	OpenHoverBorder = Color3.fromHex("#6EE7B7"),
	AutoButtonOffHoverBorder = Color3.fromHex("#38BDF8"),
	AutoButtonOnHoverBorder = Color3.fromHex("#FEF08A"),
}

function CASE_RUNTIME.createControlButtonBackground(parent, name, size, position, zIndex, radius)
	local background = Instance.new("Frame")
	background.Name = name
	background.Size = size
	background.Position = position
	background.BackgroundColor3 = Color3.new(1, 1, 1)
	background.BorderSizePixel = 0
	background.Active = false
	background.Selectable = false
	background.ZIndex = zIndex
	background.Parent = parent
	CASE_RUNTIME.addCorner(background, radius)
	return background
end

function CASE_RUNTIME.createUIScale(parent)
	local scale = Instance.new("UIScale")
	scale.Scale = 1
	scale.Parent = parent
	return scale
end

CASE_RUNTIME.activeButtonScaleTweens = {}
function CASE_RUNTIME.tweenScaleGroup(scaleGroup, targetScale, duration)
	local info = TweenInfo.new(duration or 0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	for _, scale in ipairs(scaleGroup) do
		local previousTween = CASE_RUNTIME.activeButtonScaleTweens[scale]
		if previousTween then previousTween:Cancel() end
		local tween = CASE_RUNTIME.TweenService:Create(scale, info, {Scale = targetScale})
		CASE_RUNTIME.activeButtonScaleTweens[scale] = tween
		tween.Completed:Connect(function()
			if CASE_RUNTIME.activeButtonScaleTweens[scale] == tween then
				CASE_RUNTIME.activeButtonScaleTweens[scale] = nil
			end
		end)
		tween:Play()
	end
end

CASE_RUNTIME.activeButtonPropertyTweens = {}
function CASE_RUNTIME.setButtonProperties(instance, properties, animate, duration)
	local previousTween = CASE_RUNTIME.activeButtonPropertyTweens[instance]
	if previousTween then
		previousTween:Cancel()
		CASE_RUNTIME.activeButtonPropertyTweens[instance] = nil
	end
	if not animate then
		for property, value in pairs(properties) do
			instance[property] = value
		end
		return
	end
	local tween = CASE_RUNTIME.TweenService:Create(
		instance,
		TweenInfo.new(duration or 0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		properties
	)
	CASE_RUNTIME.activeButtonPropertyTweens[instance] = tween
	tween.Completed:Connect(function()
		if CASE_RUNTIME.activeButtonPropertyTweens[instance] == tween then
			CASE_RUNTIME.activeButtonPropertyTweens[instance] = nil
		end
	end)
	tween:Play()
end

function CASE_RUNTIME.bindButtonPressScale(button, scaleGroup, pressScale, releaseScale, canPress)
	button.MouseButton1Down:Connect(function()
		if canPress and not canPress() then return end
		CASE_RUNTIME.tweenScaleGroup(scaleGroup, pressScale, 0.08)
	end)
	button.MouseButton1Up:Connect(function()
		if canPress and not canPress() then
			CASE_RUNTIME.tweenScaleGroup(scaleGroup, 1, 0.14)
			return
		end
		CASE_RUNTIME.tweenScaleGroup(scaleGroup, releaseScale(), 0.14)
	end)
end

CASE_RUNTIME.modeButtonGradients = {}
CASE_RUNTIME.modeButtonStrokes = {}
CASE_RUNTIME.modeButtonBackgrounds = {}
CASE_RUNTIME.modeButtonScaleGroups = {}
CASE_RUNTIME.modeButtonHovered = {}
CASE_RUNTIME.modeButtonState = {}

function CASE_RUNTIME.addButtonTextStroke(button)
	button.TextTransparency = 0
	button.AutoButtonColor = false
	local textStroke = CASE_RUNTIME.addTextStroke(button, 1, Color3.fromRGB(9, 13, 22))
	textStroke.Transparency = 0.5
	textStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	return textStroke
end

CASE_RUNTIME.mode1Btn = Instance.new("TextButton")
CASE_RUNTIME.mode1Btn.Name = "OpenCount1"
CASE_RUNTIME.mode1Btn.Size = UDim2.new(0, 54, 1, -10)
CASE_RUNTIME.mode1Btn.Position = UDim2.new(0, 5, 0, 5)
CASE_RUNTIME.mode1Btn.BackgroundTransparency = 1
CASE_RUNTIME.mode1Btn.BorderSizePixel = 0
CASE_RUNTIME.mode1Btn.Font = CASE_RUNTIME.FONT_BLACK
CASE_RUNTIME.mode1Btn.TextSize = 15
CASE_RUNTIME.mode1Btn.TextColor3 = Color3.fromRGB(255, 255, 255)
CASE_RUNTIME.mode1Btn.TextTransparency = 0
CASE_RUNTIME.mode1Btn.Text = "×1"
CASE_RUNTIME.mode1Btn.ZIndex = 34
CASE_RUNTIME.mode1Btn.Parent = CASE_RUNTIME.modeGroup
CASE_RUNTIME.addButtonTextStroke(CASE_RUNTIME.mode1Btn)
CASE_RUNTIME.mode1Background = CASE_RUNTIME.createControlButtonBackground(CASE_RUNTIME.modeGroup, "OpenCount1Background", CASE_RUNTIME.mode1Btn.Size, CASE_RUNTIME.mode1Btn.Position, 33, 8)
CASE_RUNTIME.mode1Background.BackgroundColor3 = Color3.new(1, 1, 1)
CASE_RUNTIME.modeButtonBackgrounds[CASE_RUNTIME.mode1Btn] = CASE_RUNTIME.mode1Background
CASE_RUNTIME.modeButtonGradients[CASE_RUNTIME.mode1Btn] = CASE_RUNTIME.addGradient(CASE_RUNTIME.mode1Background, CASE_RUNTIME.CONTROL_COLORS.ModeTop, CASE_RUNTIME.CONTROL_COLORS.ModeBottom, 90)
CASE_RUNTIME.modeButtonStrokes[CASE_RUNTIME.mode1Btn] = CASE_RUNTIME.addStroke(CASE_RUNTIME.mode1Background, CASE_RUNTIME.CONTROL_COLORS.ModeBorder, 1.5, 0.08)
CASE_RUNTIME.modeButtonScaleGroups[CASE_RUNTIME.mode1Btn] = {CASE_RUNTIME.createUIScale(CASE_RUNTIME.mode1Background), CASE_RUNTIME.createUIScale(CASE_RUNTIME.mode1Btn)}

CASE_RUNTIME.mode2Btn = Instance.new("TextButton")
CASE_RUNTIME.mode2Btn.Name = "OpenCount2"
CASE_RUNTIME.mode2Btn.Size = UDim2.new(0, 54, 1, -10)
CASE_RUNTIME.mode2Btn.Position = UDim2.new(0, 65, 0, 5)
CASE_RUNTIME.mode2Btn.BackgroundTransparency = 1
CASE_RUNTIME.mode2Btn.BorderSizePixel = 0
CASE_RUNTIME.mode2Btn.Font = CASE_RUNTIME.FONT_BLACK
CASE_RUNTIME.mode2Btn.TextSize = 15
CASE_RUNTIME.mode2Btn.TextColor3 = Color3.fromRGB(226, 232, 240)
CASE_RUNTIME.mode2Btn.TextTransparency = 0
CASE_RUNTIME.mode2Btn.Text = "×2"
CASE_RUNTIME.mode2Btn.ZIndex = 34
CASE_RUNTIME.mode2Btn.Parent = CASE_RUNTIME.modeGroup
CASE_RUNTIME.addButtonTextStroke(CASE_RUNTIME.mode2Btn)
CASE_RUNTIME.mode2Background = CASE_RUNTIME.createControlButtonBackground(CASE_RUNTIME.modeGroup, "OpenCount2Background", CASE_RUNTIME.mode2Btn.Size, CASE_RUNTIME.mode2Btn.Position, 33, 8)
CASE_RUNTIME.mode2Background.BackgroundColor3 = Color3.fromHex("#1F2937")
CASE_RUNTIME.modeButtonBackgrounds[CASE_RUNTIME.mode2Btn] = CASE_RUNTIME.mode2Background
CASE_RUNTIME.modeButtonGradients[CASE_RUNTIME.mode2Btn] = CASE_RUNTIME.addGradient(CASE_RUNTIME.mode2Background, CASE_RUNTIME.CONTROL_COLORS.ModeTop, CASE_RUNTIME.CONTROL_COLORS.ModeBottom, 90)
CASE_RUNTIME.modeButtonGradients[CASE_RUNTIME.mode2Btn].Enabled = false
CASE_RUNTIME.modeButtonStrokes[CASE_RUNTIME.mode2Btn] = CASE_RUNTIME.addStroke(CASE_RUNTIME.mode2Background, CASE_RUNTIME.CONTROL_COLORS.AutoOffBorder, 1, 0.35)
CASE_RUNTIME.modeButtonScaleGroups[CASE_RUNTIME.mode2Btn] = {CASE_RUNTIME.createUIScale(CASE_RUNTIME.mode2Background), CASE_RUNTIME.createUIScale(CASE_RUNTIME.mode2Btn)}

CASE_RUNTIME.mode3Btn = Instance.new("TextButton")
CASE_RUNTIME.mode3Btn.Name = "OpenCount3"
CASE_RUNTIME.mode3Btn.Size = UDim2.new(0, 54, 1, -10)
CASE_RUNTIME.mode3Btn.Position = UDim2.new(0, 125, 0, 5)
CASE_RUNTIME.mode3Btn.BackgroundTransparency = 1
CASE_RUNTIME.mode3Btn.BorderSizePixel = 0
CASE_RUNTIME.mode3Btn.Font = CASE_RUNTIME.FONT_BLACK
CASE_RUNTIME.mode3Btn.TextSize = 15
CASE_RUNTIME.mode3Btn.TextColor3 = Color3.fromRGB(226, 232, 240)
CASE_RUNTIME.mode3Btn.TextTransparency = 0
CASE_RUNTIME.mode3Btn.Text = "×3"
CASE_RUNTIME.mode3Btn.ZIndex = 34
CASE_RUNTIME.mode3Btn.Parent = CASE_RUNTIME.modeGroup
CASE_RUNTIME.addButtonTextStroke(CASE_RUNTIME.mode3Btn)
CASE_RUNTIME.mode3Background = CASE_RUNTIME.createControlButtonBackground(CASE_RUNTIME.modeGroup, "OpenCount3Background", CASE_RUNTIME.mode3Btn.Size, CASE_RUNTIME.mode3Btn.Position, 33, 8)
CASE_RUNTIME.mode3Background.BackgroundColor3 = Color3.fromHex("#1F2937")
CASE_RUNTIME.modeButtonBackgrounds[CASE_RUNTIME.mode3Btn] = CASE_RUNTIME.mode3Background
CASE_RUNTIME.modeButtonGradients[CASE_RUNTIME.mode3Btn] = CASE_RUNTIME.addGradient(CASE_RUNTIME.mode3Background, CASE_RUNTIME.CONTROL_COLORS.ModeTop, CASE_RUNTIME.CONTROL_COLORS.ModeBottom, 90)
CASE_RUNTIME.modeButtonGradients[CASE_RUNTIME.mode3Btn].Enabled = false
CASE_RUNTIME.modeButtonStrokes[CASE_RUNTIME.mode3Btn] = CASE_RUNTIME.addStroke(CASE_RUNTIME.mode3Background, CASE_RUNTIME.CONTROL_COLORS.AutoOffBorder, 1, 0.35)
CASE_RUNTIME.modeButtonScaleGroups[CASE_RUNTIME.mode3Btn] = {CASE_RUNTIME.createUIScale(CASE_RUNTIME.mode3Background), CASE_RUNTIME.createUIScale(CASE_RUNTIME.mode3Btn)}

CASE_RUNTIME.openBtn = Instance.new("TextButton")
CASE_RUNTIME.openBtn.Name = "OpenCaseButton"
CASE_RUNTIME.openBtn.Size = UDim2.new(1, -390, 1, 0)
CASE_RUNTIME.openBtn.Position = UDim2.new(0, 198, 0, 0)
CASE_RUNTIME.openBtn.BackgroundTransparency = 1
CASE_RUNTIME.openBtn.BorderSizePixel = 0
CASE_RUNTIME.openBtn.Font = CASE_RUNTIME.FONT_BLACK
CASE_RUNTIME.openBtn.TextSize = 16
CASE_RUNTIME.openBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
CASE_RUNTIME.openBtn.TextTransparency = 0
CASE_RUNTIME.openBtn.Text = "ОТКРЫТЬ (" .. CASE_RUNTIME.currentCasePrice .. "$)"
CASE_RUNTIME.openBtn.ZIndex = 33
CASE_RUNTIME.openBtn.Parent = CASE_RUNTIME.controlsBar
CASE_RUNTIME.addButtonTextStroke(CASE_RUNTIME.openBtn)
CASE_RUNTIME.openBtnBackground = CASE_RUNTIME.createControlButtonBackground(CASE_RUNTIME.controlsBar, "OpenCaseButtonBackground", CASE_RUNTIME.openBtn.Size, CASE_RUNTIME.openBtn.Position, 31, 11)
CASE_RUNTIME.openBtnBackground.ClipsDescendants = true
CASE_RUNTIME.openBtnGradient = CASE_RUNTIME.addGradient(CASE_RUNTIME.openBtnBackground, CASE_RUNTIME.CONTROL_COLORS.OpenTop, CASE_RUNTIME.CONTROL_COLORS.OpenBottom, 90)
CASE_RUNTIME.openBtnStroke = CASE_RUNTIME.addStroke(CASE_RUNTIME.openBtnBackground, CASE_RUNTIME.CONTROL_COLORS.OpenBorder, 1.5, 0.05)
CASE_RUNTIME.openBtnSheen = Instance.new("Frame")
CASE_RUNTIME.openBtnSheen.Name = "OpenCaseButtonSheen"
CASE_RUNTIME.openBtnSheen.Size = UDim2.new(1, -4, 1, -4)
CASE_RUNTIME.openBtnSheen.Position = UDim2.new(0, 2, 0, 2)
CASE_RUNTIME.openBtnSheen.BackgroundColor3 = Color3.new(1, 1, 1)
CASE_RUNTIME.openBtnSheen.BackgroundTransparency = 0
CASE_RUNTIME.openBtnSheen.BorderSizePixel = 0
CASE_RUNTIME.openBtnSheen.Active = false
CASE_RUNTIME.openBtnSheen.Selectable = false
CASE_RUNTIME.openBtnSheen.ZIndex = 32
CASE_RUNTIME.openBtnSheen.Parent = CASE_RUNTIME.openBtnBackground
CASE_RUNTIME.addCorner(CASE_RUNTIME.openBtnSheen, 9)
CASE_RUNTIME.openBtnSheenGradient = Instance.new("UIGradient")
CASE_RUNTIME.openBtnSheenGradient.Name = "OpenCaseButtonSheenGradient"
CASE_RUNTIME.openBtnSheenGradient.Rotation = 0
CASE_RUNTIME.openBtnSheenGradient.Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.new(1, 1, 1))
CASE_RUNTIME.openBtnSheenGradient.Transparency = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 1),
	NumberSequenceKeypoint.new(0.40, 1),
	NumberSequenceKeypoint.new(0.48, 0.42),
	NumberSequenceKeypoint.new(0.52, 0.42),
	NumberSequenceKeypoint.new(0.60, 1),
	NumberSequenceKeypoint.new(1, 1),
})
CASE_RUNTIME.openBtnSheenGradient.Offset = Vector2.new(-1, 0)
CASE_RUNTIME.openBtnSheenGradient.Parent = CASE_RUNTIME.openBtnSheen

CASE_RUNTIME.openButtonHovered = false
CASE_RUNTIME.openButtonBaseStrokeColor = CASE_RUNTIME.CONTROL_COLORS.OpenBorder
CASE_RUNTIME.openButtonBaseStrokeThickness = 1.5
CASE_RUNTIME.openButtonBaseStrokeTransparency = 0.05
function CASE_RUNTIME.applyOpenButtonStroke(animate)
	local properties
	if CASE_RUNTIME.openButtonHovered then
		properties = {
			Color = CASE_RUNTIME.CONTROL_COLORS.OpenHoverBorder,
			Thickness = 2.2,
			Transparency = 0.02,
		}
	else
		properties = {
			Color = CASE_RUNTIME.openButtonBaseStrokeColor,
			Thickness = CASE_RUNTIME.openButtonBaseStrokeThickness,
			Transparency = CASE_RUNTIME.openButtonBaseStrokeTransparency,
		}
	end
	CASE_RUNTIME.setButtonProperties(CASE_RUNTIME.openBtnStroke, properties, animate, 0.14)
end

function CASE_RUNTIME.setOpenButtonColor(baseColor, strokeColor, isReady)
	CASE_RUNTIME.openBtnBackground.BackgroundColor3 = Color3.new(1, 1, 1)
	if isReady then
		CASE_RUNTIME.openBtnGradient.Color = ColorSequence.new(CASE_RUNTIME.CONTROL_COLORS.OpenTop, CASE_RUNTIME.CONTROL_COLORS.OpenBottom)
		CASE_RUNTIME.openButtonBaseStrokeColor = CASE_RUNTIME.CONTROL_COLORS.OpenBorder
		CASE_RUNTIME.openButtonBaseStrokeThickness = 1.5
		CASE_RUNTIME.openButtonBaseStrokeTransparency = 0.05
	else
		local light = baseColor:Lerp(Color3.new(1, 1, 1), 0.16)
		local dark = baseColor:Lerp(Color3.new(0, 0, 0), 0.18)
		CASE_RUNTIME.openBtnGradient.Color = ColorSequence.new(light, dark)
		CASE_RUNTIME.openButtonBaseStrokeColor = strokeColor or baseColor:Lerp(Color3.new(1, 1, 1), 0.34)
		CASE_RUNTIME.openButtonBaseStrokeThickness = 1.5
		CASE_RUNTIME.openButtonBaseStrokeTransparency = 0.15
	end
	CASE_RUNTIME.applyOpenButtonStroke()
end

CASE_RUNTIME.openButtonScaleGroup = {CASE_RUNTIME.createUIScale(CASE_RUNTIME.openBtnBackground), CASE_RUNTIME.createUIScale(CASE_RUNTIME.openBtn)}
CASE_RUNTIME.openSheenTween = nil
CASE_RUNTIME.openSheenGeneration = 0
function CASE_RUNTIME.playOpenButtonSheen()
	CASE_RUNTIME.openSheenGeneration += 1
	local generation = CASE_RUNTIME.openSheenGeneration
	if CASE_RUNTIME.openSheenTween then CASE_RUNTIME.openSheenTween:Cancel() end
	CASE_RUNTIME.openBtnSheenGradient.Offset = Vector2.new(-1, 0)
	CASE_RUNTIME.openSheenTween = CASE_RUNTIME.TweenService:Create(
		CASE_RUNTIME.openBtnSheenGradient,
		TweenInfo.new(0.38, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{Offset = Vector2.new(1, 0)}
	)
	CASE_RUNTIME.openSheenTween.Completed:Connect(function(playbackState)
		if playbackState == Enum.PlaybackState.Completed and generation == CASE_RUNTIME.openSheenGeneration then
			CASE_RUNTIME.openBtnSheenGradient.Offset = Vector2.new(-1, 0)
		end
	end)
	CASE_RUNTIME.openSheenTween:Play()
end

function CASE_RUNTIME.stopOpenButtonSheen()
	CASE_RUNTIME.openSheenGeneration += 1
	if CASE_RUNTIME.openSheenTween then
		CASE_RUNTIME.openSheenTween:Cancel()
		CASE_RUNTIME.openSheenTween = nil
	end
	CASE_RUNTIME.openBtnSheenGradient.Offset = Vector2.new(-1, 0)
end

CASE_RUNTIME.openBtn.MouseEnter:Connect(function()
	CASE_RUNTIME.openButtonHovered = true
	CASE_RUNTIME.applyOpenButtonStroke(true)
	CASE_RUNTIME.tweenScaleGroup(CASE_RUNTIME.openButtonScaleGroup, 1.03, 0.14)
	CASE_RUNTIME.playOpenButtonSheen()
end)
CASE_RUNTIME.openBtn.MouseLeave:Connect(function()
	CASE_RUNTIME.openButtonHovered = false
	CASE_RUNTIME.applyOpenButtonStroke(true)
	CASE_RUNTIME.tweenScaleGroup(CASE_RUNTIME.openButtonScaleGroup, 1, 0.14)
	CASE_RUNTIME.stopOpenButtonSheen()
end)
CASE_RUNTIME.bindButtonPressScale(CASE_RUNTIME.openBtn, CASE_RUNTIME.openButtonScaleGroup, 0.95, function()
	return CASE_RUNTIME.openButtonHovered and 1.03 or 1
end)

CASE_RUNTIME.autoSpinBtn = Instance.new("TextButton")
CASE_RUNTIME.autoSpinBtn.Name = "AutoSpinButton"
CASE_RUNTIME.autoSpinBtn.Size = UDim2.new(0, 178, 1, 0)
CASE_RUNTIME.autoSpinBtn.Position = UDim2.new(1, -178, 0, 0)
CASE_RUNTIME.autoSpinBtn.BackgroundTransparency = 1
CASE_RUNTIME.autoSpinBtn.BorderSizePixel = 0
CASE_RUNTIME.autoSpinBtn.Font = CASE_RUNTIME.FONT_BLACK
CASE_RUNTIME.autoSpinBtn.TextSize = 13
CASE_RUNTIME.autoSpinBtn.TextColor3 = Color3.fromRGB(226, 232, 240)
CASE_RUNTIME.autoSpinBtn.TextTransparency = 0
CASE_RUNTIME.autoSpinBtn.Text = "АВТО: ВЫКЛ"
CASE_RUNTIME.autoSpinBtn.ZIndex = 32
CASE_RUNTIME.autoSpinBtn.Parent = CASE_RUNTIME.controlsBar
CASE_RUNTIME.addButtonTextStroke(CASE_RUNTIME.autoSpinBtn)
CASE_RUNTIME.autoGlowBackground = CASE_RUNTIME.createControlButtonBackground(
	CASE_RUNTIME.controlsBar,
	"AutoSpinButtonGlow",
	UDim2.new(0, 190, 1, 10),
	UDim2.new(1, -184, 0, -5),
	31,
	16
)
CASE_RUNTIME.autoGlowBackground.BackgroundTransparency = 1
CASE_RUNTIME.autoGlowStroke = CASE_RUNTIME.addStroke(CASE_RUNTIME.autoGlowBackground, CASE_RUNTIME.CONTROL_COLORS.AutoButtonOnGlow, 7, 1)

CASE_RUNTIME.autoSpinBackground = CASE_RUNTIME.createControlButtonBackground(CASE_RUNTIME.controlsBar, "AutoSpinButtonBackground", CASE_RUNTIME.autoSpinBtn.Size, CASE_RUNTIME.autoSpinBtn.Position, 31, 11)
CASE_RUNTIME.autoGradient = CASE_RUNTIME.addGradient(CASE_RUNTIME.autoSpinBackground, CASE_RUNTIME.CONTROL_COLORS.AutoOffTop, CASE_RUNTIME.CONTROL_COLORS.AutoOffBottom, 90)
CASE_RUNTIME.autoStroke = CASE_RUNTIME.addStroke(CASE_RUNTIME.autoSpinBackground, CASE_RUNTIME.CONTROL_COLORS.AutoButtonOffBorder, 1.5, 0.06)

CASE_RUNTIME.autoInnerBorder = CASE_RUNTIME.createControlButtonBackground(
	CASE_RUNTIME.autoSpinBackground,
	"AutoSpinInnerBorder",
	UDim2.new(1, -10, 1, -10),
	UDim2.new(0, 5, 0, 5),
	32,
	8
)
CASE_RUNTIME.autoInnerBorder.BackgroundTransparency = 1
CASE_RUNTIME.autoInnerStroke = CASE_RUNTIME.addStroke(CASE_RUNTIME.autoInnerBorder, CASE_RUNTIME.CONTROL_COLORS.AutoButtonOffInnerBorder, 1, 0.15)
CASE_RUNTIME.autoButtonHovered = false
CASE_RUNTIME.autoSpinScaleGroup = {
	CASE_RUNTIME.createUIScale(CASE_RUNTIME.autoGlowBackground),
	CASE_RUNTIME.createUIScale(CASE_RUNTIME.autoSpinBackground),
	CASE_RUNTIME.createUIScale(CASE_RUNTIME.autoSpinBtn),
}
function CASE_RUNTIME.applyAutoButtonHoverStroke(animate)
	local color
	if CASE_RUNTIME.autoButtonHovered then
		color = CASE_RUNTIME.autoSpinEnabled and CASE_RUNTIME.CONTROL_COLORS.AutoButtonOnHoverBorder or CASE_RUNTIME.CONTROL_COLORS.AutoButtonOffHoverBorder
	else
		color = CASE_RUNTIME.autoSpinEnabled and CASE_RUNTIME.CONTROL_COLORS.AutoOnBorder or CASE_RUNTIME.CONTROL_COLORS.AutoButtonOffBorder
	end
	CASE_RUNTIME.setButtonProperties(CASE_RUNTIME.autoStroke, {Color = color}, animate, 0.14)
end
CASE_RUNTIME.autoSpinBtn.MouseEnter:Connect(function()
	CASE_RUNTIME.autoButtonHovered = true
	CASE_RUNTIME.applyAutoButtonHoverStroke(true)
	CASE_RUNTIME.tweenScaleGroup(CASE_RUNTIME.autoSpinScaleGroup, 1.03, 0.14)
end)
CASE_RUNTIME.autoSpinBtn.MouseLeave:Connect(function()
	CASE_RUNTIME.autoButtonHovered = false
	CASE_RUNTIME.applyAutoButtonHoverStroke(true)
	CASE_RUNTIME.tweenScaleGroup(CASE_RUNTIME.autoSpinScaleGroup, 1, 0.14)
end)
CASE_RUNTIME.bindButtonPressScale(CASE_RUNTIME.autoSpinBtn, CASE_RUNTIME.autoSpinScaleGroup, 0.95, function()
	return CASE_RUNTIME.autoButtonHovered and 1.03 or 1
end)

CASE_RUNTIME.contentsHeader = Instance.new("TextLabel")
CASE_RUNTIME.contentsHeader.Size = UDim2.new(0, 420, 0, 22)
CASE_RUNTIME.contentsHeader.Position = UDim2.new(0, CASE_RUNTIME.CASE_CONTENT_MARGIN, 0, 398)
CASE_RUNTIME.contentsHeader.BackgroundTransparency = 1
CASE_RUNTIME.contentsHeader.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.contentsHeader.TextSize = 13
CASE_RUNTIME.contentsHeader.TextXAlignment = Enum.TextXAlignment.Left
CASE_RUNTIME.contentsHeader.TextColor3 = CASE_RUNTIME.CASE_UI.ContentGreen
CASE_RUNTIME.contentsHeader.Text = "СОДЕРЖИМОЕ КЕЙСА (НАЖМИ НА СКИН ДЛЯ ДЕТАЛЕЙ)"
CASE_RUNTIME.contentsHeader.ZIndex = 32
CASE_RUNTIME.contentsHeader.Parent = CASE_RUNTIME.casePanel

CASE_RUNTIME.contentsHeaderLine = Instance.new("Frame")
CASE_RUNTIME.contentsHeaderLine.Name = "ContentsHeaderRule"
CASE_RUNTIME.contentsHeaderLine.Size = UDim2.new(1, -460, 0, 2)
CASE_RUNTIME.contentsHeaderLine.Position = UDim2.new(0, 440, 0, 409)
CASE_RUNTIME.contentsHeaderLine.BackgroundColor3 = CASE_RUNTIME.CASE_UI.ContentGreen
CASE_RUNTIME.contentsHeaderLine.BackgroundTransparency = 0.18
CASE_RUNTIME.contentsHeaderLine.BorderSizePixel = 0
CASE_RUNTIME.contentsHeaderLine.ZIndex = 31
CASE_RUNTIME.contentsHeaderLine.Parent = CASE_RUNTIME.casePanel
CASE_RUNTIME.contentsLineGradient = Instance.new("UIGradient")
CASE_RUNTIME.contentsLineGradient.Rotation = 0
CASE_RUNTIME.contentsLineGradient.Transparency = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 0.15),
	NumberSequenceKeypoint.new(1, 0.78),
})
CASE_RUNTIME.contentsLineGradient.Parent = CASE_RUNTIME.contentsHeaderLine

CASE_RUNTIME.dropListFrame = Instance.new("ScrollingFrame")
CASE_RUNTIME.dropListFrame.Name = "DropListFrame"
CASE_RUNTIME.dropListFrame.Size = UDim2.new(1, -(CASE_RUNTIME.CASE_CONTENT_MARGIN * 2), 0, 150)
CASE_RUNTIME.dropListFrame.Position = UDim2.new(0, CASE_RUNTIME.CASE_CONTENT_MARGIN, 0, 426)
CASE_RUNTIME.dropListFrame.BackgroundColor3 = Color3.fromHex("#0A0F1C")
CASE_RUNTIME.dropListFrame.BackgroundTransparency = 0.18
CASE_RUNTIME.dropListFrame.BorderSizePixel = 0
CASE_RUNTIME.dropListFrame.ScrollBarThickness = 5
CASE_RUNTIME.dropListFrame.ScrollBarImageColor3 = CASE_RUNTIME.CASE_UI.ReelBorder
CASE_RUNTIME.dropListFrame.ZIndex = 31
CASE_RUNTIME.dropListFrame.Parent = CASE_RUNTIME.casePanel
CASE_RUNTIME.addCorner(CASE_RUNTIME.dropListFrame, 12)
CASE_RUNTIME.addStroke(CASE_RUNTIME.dropListFrame, CASE_RUNTIME.CASE_UI.ReelBorder, 1.3, 0.12)

CASE_RUNTIME.dropListPadding = Instance.new("UIPadding")
CASE_RUNTIME.dropListPadding.PaddingTop = UDim.new(0, 8)
CASE_RUNTIME.dropListPadding.PaddingBottom = UDim.new(0, 8)
CASE_RUNTIME.dropListPadding.PaddingLeft = UDim.new(0, 8)
CASE_RUNTIME.dropListPadding.PaddingRight = UDim.new(0, 8)
CASE_RUNTIME.dropListPadding.Parent = CASE_RUNTIME.dropListFrame

CASE_RUNTIME.dropGridLayout = nil
CASE_RUNTIME.rebuildPreviewLanes = nil

function CASE_RUNTIME.applyCasePanelLayout(count, animated)
	local preset = CASE_RUNTIME.CASE_LAYOUT_PRESETS[count] or CASE_RUNTIME.CASE_LAYOUT_PRESETS[1]
	local panelW = preset.PanelW
	local panelH = preset.PanelH
	local reelsH = preset.ReelsH

	-- Масштаб учитывает текущий режим ×1/×2/×3; тень меняет размер вместе с окном.
	CASE_RUNTIME.widestPanelW = panelW
	CASE_RUNTIME.tallestPanelH = panelH
	if CASE_RUNTIME.updateResponsiveScale then CASE_RUNTIME.updateResponsiveScale() end

	local pillY = CASE_RUNTIME.CASE_REELS_Y + reelsH + 3
	local controlsY = pillY + 20 + 4
	local headerY = controlsY + 46 + 29
	local dropY = headerY + 22 + 6
	local dropH = math.max(126, math.min(150, panelH - dropY - 18))

	local targetPanelSize = UDim2.new(0, panelW, 0, panelH)
	local targetReelsSize = UDim2.new(1, -(CASE_RUNTIME.CASE_CONTENT_MARGIN * 2), 0, reelsH)

	if animated then
		local info = TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		CASE_RUNTIME.TweenService:Create(CASE_RUNTIME.casePanel, info, { Size = targetPanelSize }):Play()
		CASE_RUNTIME.TweenService:Create(CASE_RUNTIME.casePanelShadow, info, { Size = targetPanelSize }):Play()
		CASE_RUNTIME.TweenService:Create(CASE_RUNTIME.reelsHolder, info, { Size = targetReelsSize }):Play()
	else
		CASE_RUNTIME.casePanel.Size = targetPanelSize
		CASE_RUNTIME.casePanelShadow.Size = targetPanelSize
		CASE_RUNTIME.reelsHolder.Size = targetReelsSize
	end

	CASE_RUNTIME.reelsHolder.Position = UDim2.new(0, CASE_RUNTIME.CASE_CONTENT_MARGIN, 0, CASE_RUNTIME.CASE_REELS_Y)
	CASE_RUNTIME.resultPill.Size = UDim2.new(1, -(CASE_RUNTIME.CASE_CONTENT_MARGIN * 2), 0, 20)
	CASE_RUNTIME.resultPill.Position = UDim2.new(0, CASE_RUNTIME.CASE_CONTENT_MARGIN, 0, pillY)
	CASE_RUNTIME.controlsBar.Size = UDim2.new(1, -(CASE_RUNTIME.CASE_CONTENT_MARGIN * 2), 0, 46)
	CASE_RUNTIME.controlsBar.Position = UDim2.new(0, CASE_RUNTIME.CASE_CONTENT_MARGIN, 0, controlsY)
	CASE_RUNTIME.contentsHeader.Position = UDim2.new(0, CASE_RUNTIME.CASE_CONTENT_MARGIN, 0, headerY)
	CASE_RUNTIME.contentsHeaderLine.Position = UDim2.new(0, 440, 0, headerY + 11)
	CASE_RUNTIME.contentsSurface.Position = UDim2.new(0, CASE_RUNTIME.CASE_CONTENT_MARGIN - 8, 0, headerY - 8)
	CASE_RUNTIME.contentsSurface.Size = UDim2.new(1, -(CASE_RUNTIME.CASE_CONTENT_MARGIN * 2 - 16), 0, dropY + dropH - headerY + 16)
	CASE_RUNTIME.dropListFrame.Position = UDim2.new(0, CASE_RUNTIME.CASE_CONTENT_MARGIN, 0, dropY)
	CASE_RUNTIME.dropListFrame.Size = UDim2.new(1, -(CASE_RUNTIME.CASE_CONTENT_MARGIN * 2), 0, dropH)

	if CASE_RUNTIME.dropGridLayout then
		local innerW = (panelW - (CASE_RUNTIME.CASE_CONTENT_MARGIN * 2)) - 16 - 12
		local gap = 8
		local cols = 3
		if innerW < 340 then cols = 1
		elseif innerW < 540 then cols = 2
		elseif innerW >= 700 then cols = 4 end
		local cellW = math.floor((innerW - gap * (cols - 1)) / cols)
		cellW = math.clamp(cellW, 96, 260)
		CASE_RUNTIME.dropGridLayout.FillDirectionMaxCells = cols
		CASE_RUNTIME.dropGridLayout.CellSize = UDim2.new(0, cellW, 0, 144)
		CASE_RUNTIME.dropListFrame.CanvasSize = UDim2.new(0, 0, 0, CASE_RUNTIME.dropGridLayout.AbsoluteContentSize.Y + 16)
	end
end

function CASE_RUNTIME.updateModeButtonsVisual(animateColors)
	local isFree = (CASE_RUNTIME.currentCaseCurrency == "Free")
	if isFree and CASE_RUNTIME.selectedOpenCount ~= 1 then
		CASE_RUNTIME.selectedOpenCount = 1
	end

	local function paintModeButton(button, selected, disabled)
		local gradient = CASE_RUNTIME.modeButtonGradients[button]
		local stroke = CASE_RUNTIME.modeButtonStrokes[button]
		local background = CASE_RUNTIME.modeButtonBackgrounds[button]
		CASE_RUNTIME.modeButtonState[button] = {selected = selected, disabled = disabled}
		local silverText = Color3.fromRGB(226, 232, 240)
		local idleBackground = Color3.fromHex("#1F2937")
		local backgroundColor = idleBackground
		local textColor = silverText
		local strokeColor = CASE_RUNTIME.CONTROL_COLORS.AutoOffBorder
		local strokeThickness = 1
		local strokeTransparency = 0.35

		if disabled then
			strokeTransparency = 0.42
		elseif selected then
			backgroundColor = Color3.new(1, 1, 1)
			textColor = Color3.fromRGB(255, 255, 255)
			strokeColor = CASE_RUNTIME.CONTROL_COLORS.ModeBorder
			strokeThickness = 1.5
			strokeTransparency = 0.06
			if gradient then
				gradient.Color = ColorSequence.new(CASE_RUNTIME.CONTROL_COLORS.ModeTop, CASE_RUNTIME.CONTROL_COLORS.ModeBottom)
				gradient.Enabled = true
			end
		elseif CASE_RUNTIME.modeButtonHovered[button] then
			backgroundColor = CASE_RUNTIME.CONTROL_COLORS.ModeHoverBackground
			strokeColor = CASE_RUNTIME.CONTROL_COLORS.ModeHoverBorder
			strokeThickness = 1.5
			strokeTransparency = 0.08
			if gradient then gradient.Enabled = false end
		else
			if gradient then gradient.Enabled = false end
		end

		if disabled and gradient then gradient.Enabled = false end
		CASE_RUNTIME.setButtonProperties(button, {TextColor3 = textColor}, animateColors, 0.14)
		button.TextTransparency = 0
		if background then
			CASE_RUNTIME.setButtonProperties(background, {BackgroundColor3 = backgroundColor}, animateColors, 0.14)
		end
		if stroke then
			CASE_RUNTIME.setButtonProperties(stroke, {
				Color = strokeColor,
				Thickness = strokeThickness,
				Transparency = strokeTransparency,
			}, animateColors, 0.14)
		end
	end

	paintModeButton(CASE_RUNTIME.mode1Btn, CASE_RUNTIME.selectedOpenCount == 1, false)
	paintModeButton(CASE_RUNTIME.mode2Btn, CASE_RUNTIME.selectedOpenCount == 2, isFree)
	paintModeButton(CASE_RUNTIME.mode3Btn, CASE_RUNTIME.selectedOpenCount == 3, isFree)
end
CASE_RUNTIME.updateModeButtonsVisual()
for _, modeButton in ipairs({CASE_RUNTIME.mode1Btn, CASE_RUNTIME.mode2Btn, CASE_RUNTIME.mode3Btn}) do
	modeButton.MouseEnter:Connect(function()
		CASE_RUNTIME.modeButtonHovered[modeButton] = true
		CASE_RUNTIME.updateModeButtonsVisual(true)
		local state = CASE_RUNTIME.modeButtonState[modeButton]
		if state and not state.selected and not state.disabled then
			CASE_RUNTIME.tweenScaleGroup(CASE_RUNTIME.modeButtonScaleGroups[modeButton], 1.04, 0.14)
		end
	end)
	modeButton.MouseLeave:Connect(function()
		CASE_RUNTIME.modeButtonHovered[modeButton] = false
		CASE_RUNTIME.updateModeButtonsVisual(true)
		CASE_RUNTIME.tweenScaleGroup(CASE_RUNTIME.modeButtonScaleGroups[modeButton], 1, 0.14)
	end)
	CASE_RUNTIME.bindButtonPressScale(modeButton, CASE_RUNTIME.modeButtonScaleGroups[modeButton], 0.94, function()
		return 1
	end, function()
		local state = CASE_RUNTIME.modeButtonState[modeButton]
		return state ~= nil and not state.disabled
	end)
end

-- Запомненное состояние АВТО на время, пока игрок ушёл в другое окно
-- (инвентарь, каталог кейсов, админка). Как только он вернётся в кейс —
-- автопрокрут продолжится сам. Раньше открытие инвентаря его гасило.
CASE_RUNTIME.autoSpinRemembered = false
-- Был ли кейс свёрнут в момент ухода в другое окно. Нужно, чтобы вернуть
-- мини-режим с лентой истории, а не открывать полную панель.
CASE_RUNTIME.wasCaseMinimizedOnLeave = false

-- ── Наблюдение за инвентарём (SideMenuController открывает его напрямую) ──
CASE_RUNTIME.lastInvVisible = false       -- слепок прошлого состояния Visible
CASE_RUNTIME.suppressInvWatch = false     -- true, пока мы сами меняем видимость

-- Форвард-декларейшны: объявлены ниже по файлу, вызываются из наблюдателя
CASE_RUNTIME.rebuildInventoryList = nil
CASE_RUNTIME.syncModalState = nil

function CASE_RUNTIME.setAutoSpin(state)
	CASE_RUNTIME.autoSpinEnabled = state == true
	CASE_RUNTIME.autoSpinBackground.BackgroundColor3 = Color3.new(1, 1, 1)
	if CASE_RUNTIME.autoSpinEnabled then
		CASE_RUNTIME.autoSpinBtn.Text = "АВТО: ВКЛ"
		CASE_RUNTIME.autoSpinBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
		CASE_RUNTIME.autoGradient.Color = ColorSequence.new(CASE_RUNTIME.CONTROL_COLORS.AutoOnTop, CASE_RUNTIME.CONTROL_COLORS.AutoOnBottom)
		CASE_RUNTIME.autoStroke.Color = CASE_RUNTIME.CONTROL_COLORS.AutoOnBorder
		CASE_RUNTIME.autoStroke.Thickness = 1.8
		CASE_RUNTIME.autoStroke.Transparency = 0.02
		CASE_RUNTIME.autoInnerStroke.Color = CASE_RUNTIME.CONTROL_COLORS.AutoButtonOnInnerBorder
		CASE_RUNTIME.autoInnerStroke.Thickness = 1
		CASE_RUNTIME.autoInnerStroke.Transparency = 0.1
		CASE_RUNTIME.autoGlowStroke.Color = CASE_RUNTIME.CONTROL_COLORS.AutoButtonOnGlow
		CASE_RUNTIME.autoGlowStroke.Thickness = 7
		CASE_RUNTIME.autoGlowStroke.Transparency = 0.72
	else
		CASE_RUNTIME.autoSpinBtn.Text = "АВТО: ВЫКЛ"
		CASE_RUNTIME.autoSpinBtn.TextColor3 = Color3.fromRGB(226, 232, 240)
		CASE_RUNTIME.autoGradient.Color = ColorSequence.new(CASE_RUNTIME.CONTROL_COLORS.AutoOffTop, CASE_RUNTIME.CONTROL_COLORS.AutoOffBottom)
		CASE_RUNTIME.autoStroke.Color = CASE_RUNTIME.CONTROL_COLORS.AutoButtonOffBorder
		CASE_RUNTIME.autoStroke.Thickness = 1.5
		CASE_RUNTIME.autoStroke.Transparency = 0.06
		CASE_RUNTIME.autoInnerStroke.Color = CASE_RUNTIME.CONTROL_COLORS.AutoButtonOffInnerBorder
		CASE_RUNTIME.autoInnerStroke.Thickness = 1
		CASE_RUNTIME.autoInnerStroke.Transparency = 0.15
		CASE_RUNTIME.autoGlowStroke.Transparency = 1
	end
	CASE_RUNTIME.applyAutoButtonHoverStroke()
	-- [FIX 15] Выключили АВТО — отменяем все отложенные продолжения цикла,
	-- иначе они могли бы запустить лишний прокрут (две петли одновременно).
	if not CASE_RUNTIME.autoSpinEnabled then
		CASE_RUNTIME.autoSpinNextToken = (CASE_RUNTIME.autoSpinNextToken or 0) + 1
	end
end

function CASE_RUNTIME.refreshOpenButtonState()
	CASE_RUNTIME.updateModeButtonsVisual()
	CASE_RUNTIME.switchCaseQuickBtn.Visible = not CASE_RUNTIME.isSpinning
	CASE_RUNTIME.resultPill.Visible = false
	if CASE_RUNTIME.isSpinning then
		CASE_RUNTIME.setOpenButtonColor(Color3.fromRGB(82, 88, 108), Color3.fromRGB(123, 136, 160))
		CASE_RUNTIME.openBtn.Text = CASE_RUNTIME.selectedOpenCount > 1 and string.format("КРУТИМ ×%d...", CASE_RUNTIME.selectedOpenCount) or "КРУТИМ..."
		return
	end
	if CASE_RUNTIME.currentCaseCurrency == "Free" then
		local rem = CASE_RUNTIME.getFreeRemaining({
			Id = CASE_RUNTIME.currentCaseId,
			Currency = "Free",
			Cooldown = CASE_RUNTIME.currentCaseCooldown,
		})
		if rem > 0 then
			CASE_RUNTIME.openBtn.Text = "ЖДИ: " .. CASE_RUNTIME.formatRemainingCooldown(rem):gsub("^⏳%s*", "")
			CASE_RUNTIME.setOpenButtonColor(Color3.fromRGB(72, 78, 96), Color3.fromRGB(129, 143, 168))
			CASE_RUNTIME.winBanner.Text = "Доступно через: " .. CASE_RUNTIME.formatRemainingCooldown(rem):gsub("^⏳%s*", "")
		else
			CASE_RUNTIME.openBtn.Text = "ОТКРЫТЬ (БЕСПЛАТНО)"
			CASE_RUNTIME.setOpenButtonColor(nil, nil, true)
			CASE_RUNTIME.winBanner.Text = "Стоимость открытия: БЕСПЛАТНО"
		end
	else
		local label = CASE_RUNTIME.formatPriceLabel(CASE_RUNTIME.currentCasePrice, CASE_RUNTIME.currentCaseCurrency, CASE_RUNTIME.selectedOpenCount)
		CASE_RUNTIME.openBtn.Text = string.format("ОТКРЫТЬ ×%d (%s)", CASE_RUNTIME.selectedOpenCount, label)
		CASE_RUNTIME.setOpenButtonColor(nil, nil, true)
		CASE_RUNTIME.winBanner.Text = string.format("Стоимость открытия ×%d: %s", CASE_RUNTIME.selectedOpenCount, label)
	end
end

function CASE_RUNTIME.setOpenCountMode(count, animated)
	if CASE_RUNTIME.isSpinning then return end
	CASE_RUNTIME.selectedOpenCount = math.clamp(tonumber(count) or 1, 1, 3)
	CASE_RUNTIME.updateModeButtonsVisual()
	CASE_RUNTIME.applyCasePanelLayout(CASE_RUNTIME.selectedOpenCount, animated == true)
	CASE_RUNTIME.refreshOpenButtonState()
	if CASE_RUNTIME.rebuildPreviewLanes then
		CASE_RUNTIME.rebuildPreviewLanes(CASE_RUNTIME.selectedOpenCount, CASE_RUNTIME.currentCaseId)
	end
end

function CASE_RUNTIME.refreshFreeTimersUI()
	for _, entry in pairs(CASE_RUNTIME.freeTimerLabels) do
		if entry.Label and entry.Label.Parent then
			local rem = CASE_RUNTIME.getFreeRemaining(entry.CaseInfo)
			if rem > 0 then
				entry.Label.Text = CASE_RUNTIME.formatRemainingCooldown(rem)
				entry.Label.BackgroundColor3 = Color3.fromRGB(48, 44, 62)
			else
				entry.Label.Text = "ГОТОВО • БЕСПЛАТНО"
				entry.Label.BackgroundColor3 = Color3.fromRGB(32, 132, 78)
			end
		end
	end
	CASE_RUNTIME.refreshOpenButtonState()
end

CASE_RUNTIME.mode1Btn.MouseButton1Click:Connect(function()
	CASE_RUNTIME.setOpenCountMode(1, CASE_RUNTIME.casePanel.Visible)
end)

CASE_RUNTIME.mode2Btn.MouseButton1Click:Connect(function()
	if CASE_RUNTIME.currentCaseCurrency == "Free" then return end
	CASE_RUNTIME.setOpenCountMode(2, CASE_RUNTIME.casePanel.Visible)
end)

CASE_RUNTIME.mode3Btn.MouseButton1Click:Connect(function()
	if CASE_RUNTIME.currentCaseCurrency == "Free" then return end
	CASE_RUNTIME.setOpenCountMode(3, CASE_RUNTIME.casePanel.Visible)
end)

-- =========================================================================
-- ОКНО ДЕТАЛЕЙ СКИНА (ПОВЕРХ ЛЮБОГО ОКНА)
-- =========================================================================
CASE_RUNTIME.skinDetailsOverlay = Instance.new("Frame")
CASE_RUNTIME.skinDetailsOverlay.Name = "SkinDetailsOverlay"
CASE_RUNTIME.skinDetailsOverlay.Size = UDim2.new(1, 0, 1, 0)
CASE_RUNTIME.skinDetailsOverlay.Position = UDim2.new(0, 0, 0, 0)
CASE_RUNTIME.skinDetailsOverlay.BackgroundColor3 = Color3.fromRGB(4, 6, 10)
CASE_RUNTIME.skinDetailsOverlay.BackgroundTransparency = 0.25
CASE_RUNTIME.skinDetailsOverlay.BorderSizePixel = 0
CASE_RUNTIME.skinDetailsOverlay.Active = true
CASE_RUNTIME.skinDetailsOverlay.Visible = false
CASE_RUNTIME.skinDetailsOverlay.ZIndex = 70
CASE_RUNTIME.skinDetailsOverlay.Parent = CASE_RUNTIME.screenGui

CASE_RUNTIME.skinDetailsPanel = Instance.new("Frame")
CASE_RUNTIME.skinDetailsPanel.Name = "SkinDetailsPanel"
CASE_RUNTIME.skinDetailsPanel.AnchorPoint = Vector2.new(0.5, 0.5)
CASE_RUNTIME.skinDetailsPanel.Size = UDim2.new(0, 460, 0, 412)
CASE_RUNTIME.skinDetailsPanel.Position = UDim2.new(0.5, 0, 0.5, 0)
CASE_RUNTIME.skinDetailsPanel.BackgroundColor3 = CASE_RUNTIME.THEME.BgDeep
CASE_RUNTIME.skinDetailsPanel.BackgroundTransparency = CASE_RUNTIME.THEME.GlassPanel
CASE_RUNTIME.skinDetailsPanel.BorderSizePixel = 0
CASE_RUNTIME.skinDetailsPanel.ZIndex = 71
CASE_RUNTIME.skinDetailsPanel.Parent = CASE_RUNTIME.skinDetailsOverlay
CASE_RUNTIME.addCorner(CASE_RUNTIME.skinDetailsPanel, 16)
CASE_RUNTIME.detailsStroke = CASE_RUNTIME.addStroke(CASE_RUNTIME.skinDetailsPanel, CASE_RUNTIME.THEME.Border, 2, 0.05)

CASE_RUNTIME.detailsTitle = Instance.new("TextLabel")
CASE_RUNTIME.detailsTitle.Name = "SkinTitle"
CASE_RUNTIME.detailsTitle.Size = UDim2.new(1, -68, 0, 38)
CASE_RUNTIME.detailsTitle.Position = UDim2.new(0, 18, 0, 12)
CASE_RUNTIME.detailsTitle.BackgroundTransparency = 1
CASE_RUNTIME.detailsTitle.Font = CASE_RUNTIME.FONT_BLACK
CASE_RUNTIME.detailsTitle.TextSize = 18
CASE_RUNTIME.detailsTitle.TextXAlignment = Enum.TextXAlignment.Left
CASE_RUNTIME.detailsTitle.TextColor3 = CASE_RUNTIME.THEME.TextMain
CASE_RUNTIME.detailsTitle.TextTruncate = Enum.TextTruncate.AtEnd
CASE_RUNTIME.detailsTitle.Text = "Информация о скине"
CASE_RUNTIME.detailsTitle.ZIndex = 72
CASE_RUNTIME.detailsTitle.Parent = CASE_RUNTIME.skinDetailsPanel

CASE_RUNTIME.detailsClose = Instance.new("TextButton")
CASE_RUNTIME.detailsClose.Name = "CloseDetails"
CASE_RUNTIME.detailsClose.Size = UDim2.new(0, 32, 0, 32)
CASE_RUNTIME.detailsClose.Position = UDim2.new(1, -46, 0, 14)
CASE_RUNTIME.detailsClose.BackgroundColor3 = CASE_RUNTIME.THEME.Red
CASE_RUNTIME.detailsClose.BorderSizePixel = 0
CASE_RUNTIME.detailsClose.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.detailsClose.TextSize = 16
CASE_RUNTIME.detailsClose.TextColor3 = CASE_RUNTIME.THEME.TextMain
CASE_RUNTIME.detailsClose.Text = "X"
CASE_RUNTIME.detailsClose.ZIndex = 73
CASE_RUNTIME.detailsClose.Parent = CASE_RUNTIME.skinDetailsPanel
CASE_RUNTIME.addCorner(CASE_RUNTIME.detailsClose, 8)
CASE_RUNTIME.bindHover(CASE_RUNTIME.detailsClose, CASE_RUNTIME.THEME.Red, Color3.fromRGB(235, 78, 84))

CASE_RUNTIME.detailsImageHolder = Instance.new("Frame")
CASE_RUNTIME.detailsImageHolder.Name = "ImageHolder"
CASE_RUNTIME.detailsImageHolder.Size = UDim2.new(0, 192, 0, 192)
CASE_RUNTIME.detailsImageHolder.Position = UDim2.new(0, 18, 0, 62)
CASE_RUNTIME.detailsImageHolder.BackgroundColor3 = Color3.fromRGB(11, 14, 21)
CASE_RUNTIME.detailsImageHolder.BorderSizePixel = 0
CASE_RUNTIME.detailsImageHolder.ZIndex = 72
CASE_RUNTIME.detailsImageHolder.Parent = CASE_RUNTIME.skinDetailsPanel
CASE_RUNTIME.addCorner(CASE_RUNTIME.detailsImageHolder, 12)
CASE_RUNTIME.detailsImageStroke = CASE_RUNTIME.addStroke(CASE_RUNTIME.detailsImageHolder, CASE_RUNTIME.THEME.Border, 1.6, 0.1)

CASE_RUNTIME.detailsRarity = Instance.new("TextLabel")
CASE_RUNTIME.detailsRarity.Name = "Rarity"
CASE_RUNTIME.detailsRarity.Size = UDim2.new(0, 192, 0, 26)
CASE_RUNTIME.detailsRarity.Position = UDim2.new(0, 18, 0, 264)
CASE_RUNTIME.detailsRarity.BackgroundColor3 = CASE_RUNTIME.THEME.BgCard
CASE_RUNTIME.detailsRarity.BorderSizePixel = 0
CASE_RUNTIME.detailsRarity.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.detailsRarity.TextSize = 13
CASE_RUNTIME.detailsRarity.TextXAlignment = Enum.TextXAlignment.Center
CASE_RUNTIME.detailsRarity.Text = ""
CASE_RUNTIME.detailsRarity.ZIndex = 72
CASE_RUNTIME.detailsRarity.Parent = CASE_RUNTIME.skinDetailsPanel
CASE_RUNTIME.addCorner(CASE_RUNTIME.detailsRarity, 7)

CASE_RUNTIME.detailsInfo = Instance.new("Frame")
CASE_RUNTIME.detailsInfo.Name = "Info"
CASE_RUNTIME.detailsInfo.Size = UDim2.new(1, -242, 0, 328)
CASE_RUNTIME.detailsInfo.Position = UDim2.new(0, 224, 0, 62)
CASE_RUNTIME.detailsInfo.BackgroundColor3 = CASE_RUNTIME.THEME.BgCard
CASE_RUNTIME.detailsInfo.BorderSizePixel = 0
CASE_RUNTIME.detailsInfo.ZIndex = 72
CASE_RUNTIME.detailsInfo.Parent = CASE_RUNTIME.skinDetailsPanel
CASE_RUNTIME.addCorner(CASE_RUNTIME.detailsInfo, 12)
CASE_RUNTIME.addStroke(CASE_RUNTIME.detailsInfo, CASE_RUNTIME.THEME.BorderSoft, 1.2, 0.25)

function CASE_RUNTIME.makeDetailsRow(parent, name, y, labelText)
	local row = Instance.new("Frame")
	row.Name = name
	row.Size = UDim2.new(1, -24, 0, 52)
	row.Position = UDim2.new(0, 12, 0, y)
	row.BackgroundTransparency = 1
	row.ZIndex = 73
	row.Parent = parent

	local label = Instance.new("TextLabel")
	label.Name = "Label"
	label.Size = UDim2.new(1, 0, 0, 16)
	label.Position = UDim2.new(0, 0, 0, 2)
	label.BackgroundTransparency = 1
	label.Font = CASE_RUNTIME.FONT_BOLD
	label.TextSize = 10
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextColor3 = CASE_RUNTIME.THEME.TextMuted
	label.Text = labelText
	label.ZIndex = 74
	label.Parent = row

	local value = Instance.new("TextLabel")
	value.Name = "Value"
	value.Size = UDim2.new(1, 0, 0, 22)
	value.Position = UDim2.new(0, 0, 0, 20)
	value.BackgroundTransparency = 1
	value.Font = CASE_RUNTIME.FONT_BOLD
	value.TextSize = 14
	value.TextXAlignment = Enum.TextXAlignment.Left
	value.TextColor3 = CASE_RUNTIME.THEME.TextMain
	value.TextTruncate = Enum.TextTruncate.AtEnd
	value.Text = "—"
	value.ZIndex = 74
	value.Parent = row
	return value
end

CASE_RUNTIME.detailsChanceValue = CASE_RUNTIME.makeDetailsRow(CASE_RUNTIME.detailsInfo, "ChanceRow", 6, "ШАНС ВЫПАДЕНИЯ")
CASE_RUNTIME.detailsPriceValue = CASE_RUNTIME.makeDetailsRow(CASE_RUNTIME.detailsInfo, "PriceRow", 60, "СТОИМОСТЬ ПРОДАЖИ")
CASE_RUNTIME.detailsCaseValue = CASE_RUNTIME.makeDetailsRow(CASE_RUNTIME.detailsInfo, "CaseRow", 114, "ИЗ КАКОГО КЕЙСА")
CASE_RUNTIME.detailsWearValue = CASE_RUNTIME.makeDetailsRow(CASE_RUNTIME.detailsInfo, "WearRow", 168, "ИЗНОС")
CASE_RUNTIME.detailsMutationValue = CASE_RUNTIME.makeDetailsRow(CASE_RUNTIME.detailsInfo, "MutationRow", 222, "МУТАЦИЯ")
CASE_RUNTIME.detailsMutationValue.TextSize = 13

function CASE_RUNTIME.showSkinDetails(item, caseId, chancePercent)
	if not item then return end

	local resolvedCaseId = caseId or item.CaseId or CASE_RUNTIME.currentCaseId
	local rarityColor = CASE_RUNTIME.RarityColors[item.Rarity] or Color3.fromRGB(160, 170, 190)
	CASE_RUNTIME.detailsTitle.Text = item.Name or "Неизвестный скин"
	CASE_RUNTIME.detailsRarity.Text = item.Rarity or "Без редкости"
	CASE_RUNTIME.detailsRarity.TextColor3 = rarityColor
	CASE_RUNTIME.detailsChanceValue.Text = chancePercent ~= nil and string.format("%.2f%%", chancePercent) or "Из инвентаря"
	CASE_RUNTIME.detailsChanceValue.TextColor3 = CASE_RUNTIME.THEME.Gold
	CASE_RUNTIME.detailsPriceValue.Text = "$" .. CASE_RUNTIME.formatCompactMoney(item.Price or 0)
	CASE_RUNTIME.detailsPriceValue.TextColor3 = Color3.fromRGB(102, 248, 148)

	local caseObj = CASE_RUNTIME.CasesData.GetCaseById(resolvedCaseId)
	CASE_RUNTIME.detailsCaseValue.Text = (caseObj and caseObj.Name) or item.CaseName or resolvedCaseId or "Неизвестный кейс"

	local wear = CASE_RUNTIME.getWear(item)
	if wear then
		CASE_RUNTIME.detailsWearValue.Text = string.format("%s (×%.2f)", wear.Name, wear.Multiplier)
		CASE_RUNTIME.detailsWearValue.TextColor3 = wear.Color
	else
		CASE_RUNTIME.detailsWearValue.Text = "Стандарт (×1.00)"
		CASE_RUNTIME.detailsWearValue.TextColor3 = CASE_RUNTIME.THEME.TextMuted
	end

	local mutation = CASE_RUNTIME.getMutation(item)
	if mutation then
		CASE_RUNTIME.detailsMutationValue.Text = mutation.Name .. "  ×" .. tostring(mutation.Multiplier)
		CASE_RUNTIME.detailsMutationValue.TextColor3 = mutation.Color
	else
		CASE_RUNTIME.detailsMutationValue.Text = "Нет мутации"
		CASE_RUNTIME.detailsMutationValue.TextColor3 = CASE_RUNTIME.THEME.TextMuted
	end

	local accent = mutation and mutation.Color or (wear and wear.Color or rarityColor)
	CASE_RUNTIME.detailsImageStroke.Color = mutation and mutation.Color or rarityColor
	CASE_RUNTIME.detailsStroke.Color = accent

	for _, child in ipairs(CASE_RUNTIME.detailsImageHolder:GetChildren()) do
		if child.Name == "SkinImage" or child.Name == "WearBadge" or child.Name == "MutationBadge" or child.Name == "MutationStroke" then
			child:Destroy()
		end
	end
	local previewImg = CASE_RUNTIME.addSkinImage(CASE_RUNTIME.detailsImageHolder, item, resolvedCaseId, UDim2.new(1, -12, 1, -12), UDim2.new(0, 6, 0, 6), 74)
	CASE_RUNTIME.applySkinSprite(previewImg, item, resolvedCaseId)
	CASE_RUNTIME.applyWearVisual(CASE_RUNTIME.detailsImageHolder, item, 76, false)
	CASE_RUNTIME.applyMutationVisual(CASE_RUNTIME.detailsImageHolder, item, 76, false)

	CASE_RUNTIME.skinDetailsOverlay.Visible = true
end

CASE_RUNTIME.detailsClose.MouseButton1Click:Connect(function()
	CASE_RUNTIME.skinDetailsOverlay.Visible = false
end)

function CASE_RUNTIME.rebuildCaseContents(caseId)
	for _, child in ipairs(CASE_RUNTIME.dropListFrame:GetChildren()) do
		if child:IsA("GuiObject") or child:IsA("UIGridLayout") or child:IsA("UIListLayout") then
			child:Destroy()
		end
	end
	CASE_RUNTIME.dropListFrame.CanvasPosition = Vector2.new(0, 0)
	CASE_RUNTIME.dropGridLayout = nil

	local caseObj = CASE_RUNTIME.CasesData.GetCaseById(caseId)
	if not caseObj or not caseObj.Items then
		CASE_RUNTIME.dropListFrame.CanvasSize = UDim2.new(0, 0, 0, 0)
		return
	end

	local totalWeight = 0
	for _, item in ipairs(caseObj.Items) do
		totalWeight += item.Weight
	end

	local preset = CASE_RUNTIME.CASE_LAYOUT_PRESETS[CASE_RUNTIME.selectedOpenCount] or CASE_RUNTIME.CASE_LAYOUT_PRESETS[1]
	local innerW = (preset.PanelW - (CASE_RUNTIME.CASE_CONTENT_MARGIN * 2)) - 16 - 12
	local gridGap = 8
	local invCols = 3
	if innerW < 340 then invCols = 1
	elseif innerW < 540 then invCols = 2
	elseif innerW >= 700 then invCols = 4 end
	local cellW = math.floor((innerW - gridGap * (invCols - 1)) / invCols)
	cellW = math.clamp(cellW, 96, 260)

	local grid = Instance.new("UIGridLayout")
	grid.FillDirection = Enum.FillDirection.Horizontal
	grid.FillDirectionMaxCells = invCols
	grid.SortOrder = Enum.SortOrder.LayoutOrder
	grid.CellSize = UDim2.new(0, cellW, 0, 144)
	grid.CellPadding = UDim2.new(0, 8, 0, 8)
	grid.Parent = CASE_RUNTIME.dropListFrame
	CASE_RUNTIME.dropGridLayout = grid

	local function updateCanvas()
		CASE_RUNTIME.dropListFrame.CanvasSize = UDim2.new(0, 0, 0, grid.AbsoluteContentSize.Y + 16)
	end

	for itemIndex, item in ipairs(caseObj.Items) do
		local chancePercent = totalWeight > 0 and (item.Weight / totalWeight) * 100 or 0
		local rColor = CASE_RUNTIME.RarityColors[item.Rarity] or Color3.fromRGB(160, 160, 160)

		local card = Instance.new("TextButton")
		card.Name = "Drop_" .. tostring(itemIndex)
		card.LayoutOrder = itemIndex
		card.BackgroundColor3 = CASE_RUNTIME.CARD_SURFACE
		card.BorderSizePixel = 0
		card.Text = ""
		card.AutoButtonColor = false
		card.ClipsDescendants = true
		card.ZIndex = 32
		card.Parent = CASE_RUNTIME.dropListFrame
		CASE_RUNTIME.addCorner(card, 10)
		CASE_RUNTIME.addRarityBottomGlow(card, rColor, card.ZIndex + 1, 10)
		local cardStroke = CASE_RUNTIME.addStroke(card, rColor, 1.5, 0.16)
		card.MouseEnter:Connect(function()
			cardStroke.Transparency = 0.02
			cardStroke.Thickness = 1.5
		end)
		card.MouseLeave:Connect(function()
			cardStroke.Transparency = 0.16
			cardStroke.Thickness = 1.5
		end)

		CASE_RUNTIME.addSkinImage(card, item, caseId, UDim2.new(1, -12, 0, 70), UDim2.new(0, 6, 0, 6), 33)

		local name = Instance.new("TextLabel")
		name.Name = "SkinName"
		name.Size = UDim2.new(1, -14, 0, 18)
		name.Position = UDim2.new(0, 7, 0, 80)
		name.BackgroundTransparency = 1
		name.Font = CASE_RUNTIME.FONT_BOLD
		name.TextSize = 11
		name.TextTruncate = Enum.TextTruncate.AtEnd
		name.TextXAlignment = Enum.TextXAlignment.Left
		name.TextColor3 = CASE_RUNTIME.THEME.TextMain
		name.Text = item.Name
		name.ZIndex = 34
		name.Parent = card

		local rarity = Instance.new("TextLabel")
		rarity.Name = "Rarity"
		rarity.Size = UDim2.new(1, -14, 0, 14)
		rarity.Position = UDim2.new(0, 7, 0, 100)
		rarity.BackgroundTransparency = 1
		rarity.Font = CASE_RUNTIME.FONT_BOLD
		rarity.TextSize = 9
		rarity.TextXAlignment = Enum.TextXAlignment.Left
		rarity.TextColor3 = rColor
		rarity.Text = item.Rarity or "Обычный"
		rarity.ZIndex = 34
		rarity.Parent = card

		local chance = Instance.new("TextLabel")
		chance.Name = "ChanceAndPrice"
		chance.Size = UDim2.new(1, -14, 0, 16)
		chance.Position = UDim2.new(0, 7, 0, 117)
		chance.BackgroundTransparency = 1
		chance.Font = CASE_RUNTIME.FONT_BOLD
		chance.TextSize = 10
		chance.TextXAlignment = Enum.TextXAlignment.Left
		chance.TextColor3 = CASE_RUNTIME.THEME.Gold
		chance.Text = string.format("%.1f%% • $%s", chancePercent, CASE_RUNTIME.formatCompactMoney(item.Price or 0))
		chance.ZIndex = 34
		chance.Parent = card
		CASE_RUNTIME.addRarityBottomBar(card, rColor, card.ZIndex + 3)

		card.MouseButton1Click:Connect(function()
			CASE_RUNTIME.showSkinDetails(item, caseId, chancePercent)
		end)
	end

	updateCanvas()
	grid:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(updateCanvas)
end

-- =========================================================================
-- ОКНО 2: КАТАЛОГ ВЫБОРА КЕЙСА
-- =========================================================================
CASE_RUNTIME.selectorShadow = Instance.new("Frame")
CASE_RUNTIME.selectorShadow.Name = "CaseSelectorShadow"
CASE_RUNTIME.selectorShadow.AnchorPoint = Vector2.new(0.5, 0.5)
CASE_RUNTIME.selectorShadow.Size = UDim2.new(0, 1024, 0, 600)
CASE_RUNTIME.selectorShadow.Position = UDim2.new(0.5, 0, 0.5, 8)
CASE_RUNTIME.selectorShadow.BackgroundColor3 = Color3.fromRGB(3, 7, 14)
CASE_RUNTIME.selectorShadow.BackgroundTransparency = 0.28
CASE_RUNTIME.selectorShadow.BorderSizePixel = 0
CASE_RUNTIME.selectorShadow.Visible = false
CASE_RUNTIME.selectorShadow.ZIndex = 34
CASE_RUNTIME.selectorShadow.Parent = CASE_RUNTIME.screenGui
CASE_RUNTIME.addCorner(CASE_RUNTIME.selectorShadow, 18)

CASE_RUNTIME.selectorModal = Instance.new("Frame")
CASE_RUNTIME.selectorModal.Name = "CaseSelectorModal"
CASE_RUNTIME.selectorModal.AnchorPoint = Vector2.new(0.5, 0.5)
CASE_RUNTIME.selectorModal.Size = UDim2.new(0, 1024, 0, 600)
CASE_RUNTIME.selectorModal.Position = UDim2.new(0.5, 0, 0.5, 0)
CASE_RUNTIME.selectorModal.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
CASE_RUNTIME.selectorModal.BackgroundTransparency = 0
CASE_RUNTIME.selectorModal.BorderSizePixel = 0
CASE_RUNTIME.selectorModal.Active = true
CASE_RUNTIME.selectorModal.Visible = false
CASE_RUNTIME.selectorModal.ZIndex = 35
CASE_RUNTIME.selectorModal.Parent = CASE_RUNTIME.screenGui
CASE_RUNTIME.selectorModal:GetPropertyChangedSignal("Visible"):Connect(function()
	CASE_RUNTIME.selectorShadow.Visible = CASE_RUNTIME.selectorModal.Visible
end)
CASE_RUNTIME.addCorner(CASE_RUNTIME.selectorModal, 18)
CASE_RUNTIME.catalogWindowStroke = CASE_RUNTIME.addStroke(CASE_RUNTIME.selectorModal, Color3.fromRGB(255, 205, 85), 2.2, 0.08)
CASE_RUNTIME.addGradient(CASE_RUNTIME.selectorModal, Color3.fromRGB(38, 49, 67), Color3.fromRGB(22, 29, 42), 90)

-- [FIX 10] шапка каталога как в инвентаре: 50 px + ровные отступы
CASE_RUNTIME.CATALOG_HEADER_HEIGHT = 50
CASE_RUNTIME.CATALOG_CONTENT_GAP = 10
CASE_RUNTIME.CATALOG_BOTTOM_MARGIN = 12

CASE_RUNTIME.selectorHeader = Instance.new("Frame")
CASE_RUNTIME.selectorHeader.Name = "CatalogHeaderBar"
-- [FIX 10] тёмная шапка в тон окну: без яркой оранжевой заливки
CASE_RUNTIME.selectorHeader.Position = UDim2.new(0, 0, 0, 0)
CASE_RUNTIME.selectorHeader.Size = UDim2.new(1, 0, 0, CASE_RUNTIME.CATALOG_HEADER_HEIGHT)
-- [FIX 12] глубокий тёмно-синий вместо почти чёрного
CASE_RUNTIME.selectorHeader.BackgroundColor3 = Color3.fromRGB(34, 45, 68)
CASE_RUNTIME.selectorHeader.BorderSizePixel = 0
CASE_RUNTIME.selectorHeader.ClipsDescendants = true
CASE_RUNTIME.selectorHeader.ZIndex = 50
-- флаги для UITheme: не перекрашивать фон, радиус = радиусу окна
CASE_RUNTIME.selectorHeader:SetAttribute("UIThemeHeaderDark", true)
CASE_RUNTIME.selectorHeader:SetAttribute("UIThemeHeaderCorner", 16)
CASE_RUNTIME.selectorHeader.Parent = CASE_RUNTIME.selectorModal
CASE_RUNTIME.addCorner(CASE_RUNTIME.selectorHeader, 16)
-- [FIX 11] обводка шапки нужна как объект: на неё вешается перелив
CASE_RUNTIME.catalogHeaderStroke = CASE_RUNTIME.addStroke(CASE_RUNTIME.selectorHeader, Color3.fromRGB(255, 214, 120), 2, 0.2)
CASE_RUNTIME.addGradient(CASE_RUNTIME.selectorHeader, Color3.fromRGB(38, 51, 78), Color3.fromRGB(21, 27, 42), 135)

-- Низ шапки прямоугольный — иначе по краям окна видны вырезы от UICorner.
-- Цвета continue-градиента (60 %…100 %) — шва не видно.
local catalogHeaderFill = Instance.new("Frame")
catalogHeaderFill.Name = "HeaderBottomFill"
catalogHeaderFill.Position = UDim2.new(0, 0, 1, -20)
catalogHeaderFill.Size = UDim2.new(1, 0, 0, 20)
catalogHeaderFill.BackgroundColor3 = Color3.fromRGB(27, 35, 54)
catalogHeaderFill.BorderSizePixel = 0
catalogHeaderFill.Active = false
catalogHeaderFill.Selectable = false
catalogHeaderFill.ZIndex = 50
catalogHeaderFill.Parent = CASE_RUNTIME.selectorHeader
CASE_RUNTIME.addGradient(catalogHeaderFill, Color3.fromRGB(27, 35, 54), Color3.fromRGB(21, 27, 42), 90)

-- Вместо ярких диагональных полос — еле заметный блик по верхней кромке.
local catalogHeaderTopLine = Instance.new("Frame")
catalogHeaderTopLine.Name = "HeaderTopLine"
catalogHeaderTopLine.Position = UDim2.new(0, 0, 0, 0)
catalogHeaderTopLine.Size = UDim2.new(1, 0, 0, 1)
catalogHeaderTopLine.BackgroundColor3 = Color3.fromRGB(126, 146, 176)
catalogHeaderTopLine.BackgroundTransparency = 0.75
catalogHeaderTopLine.BorderSizePixel = 0
catalogHeaderTopLine.ZIndex = 51
catalogHeaderTopLine.Parent = CASE_RUNTIME.selectorHeader

-- [FIX 11] ────────────────────────────────────────────────────────────────
--  ПЕРЕЛИВАЮЩИЕСЯ ДИАГОНАЛЬНЫЕ ЛУЧИ В ШАПКЕ
--  Фон шапки остаётся тёмным: лучи — это UIGradient с прозрачностью,
--  который медленно едет по Offset. Свет мягкий (12–16 %), текст читается.
-- ────────────────────────────────────────────────────────────────────────
CASE_RUNTIME.catalogShine = {}

local function addCatalogBeam(name, color, rotation, keypoints, speed, phase, zIndex)
	local beam = Instance.new("Frame")
	beam.Name = name
	beam.Position = UDim2.new(0, 0, 0, 0)
	beam.Size = UDim2.new(1, 0, 1, 0)
	beam.BackgroundColor3 = color
	beam.BackgroundTransparency = 0
	beam.BorderSizePixel = 0
	beam.Active = false
	beam.Selectable = false
	beam.ZIndex = zIndex or 50
	local beamCorner = Instance.new("UICorner")
	beamCorner.CornerRadius = UDim.new(0, 16)
	beamCorner.Parent = beam
	beam.Parent = CASE_RUNTIME.selectorHeader

	local grad = Instance.new("UIGradient")
	grad.Name = "ShineGradient"
	grad.Rotation = rotation
	grad.Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.new(1, 1, 1))
	grad.Transparency = NumberSequence.new(keypoints)
	grad.Parent = beam

	table.insert(CASE_RUNTIME.catalogShine, { Grad = grad, Speed = speed, Phase = phase })
	return beam
end

-- [FIX 12] постоянная подсветка краёв: янтарная слева, бирюзовая справа.
-- Именно она убирает «чёрные провалы» по краям шапки.
CASE_RUNTIME.selectorHeader:SetAttribute("UIThemeShine", true)

addCatalogBeam("HeaderGlowWarm", Color3.fromRGB(255, 196, 118), 0, {
	NumberSequenceKeypoint.new(0.00, 0.52),
	NumberSequenceKeypoint.new(0.26, 0.84),
	NumberSequenceKeypoint.new(0.60, 1.00),
	NumberSequenceKeypoint.new(1.00, 1.00),
}, 0, 0.00, 50)

addCatalogBeam("HeaderGlowCool", Color3.fromRGB(120, 200, 255), 180, {
	NumberSequenceKeypoint.new(0.00, 0.60),
	NumberSequenceKeypoint.new(0.22, 0.86),
	NumberSequenceKeypoint.new(0.58, 1.00),
	NumberSequenceKeypoint.new(1.00, 1.00),
}, 0, 0.00, 50)

addCatalogBeam("HeaderBeamSoft", Color3.fromRGB(255, 255, 255), 22, {
	NumberSequenceKeypoint.new(0.00, 1.00),
	NumberSequenceKeypoint.new(0.28, 1.00),
	NumberSequenceKeypoint.new(0.42, 0.90),
	NumberSequenceKeypoint.new(0.50, 0.865),
	NumberSequenceKeypoint.new(0.58, 0.90),
	NumberSequenceKeypoint.new(0.72, 1.00),
	NumberSequenceKeypoint.new(1.00, 1.00),
}, 0.13, 0.00, 50)

addCatalogBeam("HeaderBeamGold", Color3.fromRGB(255, 226, 150), 22, {
	NumberSequenceKeypoint.new(0.00, 1.00),
	NumberSequenceKeypoint.new(0.44, 1.00),
	NumberSequenceKeypoint.new(0.50, 0.92),
	NumberSequenceKeypoint.new(0.56, 1.00),
	NumberSequenceKeypoint.new(1.00, 1.00),
}, 0.07, 0.45, 50)

addCatalogBeam("HeaderBeamMint", Color3.fromRGB(150, 240, 210), 22, {
	NumberSequenceKeypoint.new(0.00, 1.00),
	NumberSequenceKeypoint.new(0.46, 1.00),
	NumberSequenceKeypoint.new(0.50, 0.935),
	NumberSequenceKeypoint.new(0.54, 1.00),
	NumberSequenceKeypoint.new(1.00, 1.00),
}, 0.05, 0.72, 50)

-- Переливающаяся обводка: цветной градиент, который едет по контуру.
local function attachStrokeShine(stroke, colorPoints, speed, phase)
	if not stroke then
		return
	end
	local grad = stroke:FindFirstChildOfClass("UIGradient")
	if not grad then
		grad = Instance.new("UIGradient")
		grad.Name = "ShineGradient"
		grad.Parent = stroke
	end
	-- rotation 0: блик едет по Offset.X вдоль контура
	grad.Rotation = 0
	grad.Color = ColorSequence.new(colorPoints)
	table.insert(CASE_RUNTIME.catalogShine, { Grad = grad, Speed = speed, Phase = phase })
end

attachStrokeShine(CASE_RUNTIME.catalogHeaderStroke, {
	ColorSequenceKeypoint.new(0.00, Color3.fromRGB(255, 205, 85)),
	ColorSequenceKeypoint.new(0.28, Color3.fromRGB(255, 246, 214)),
	ColorSequenceKeypoint.new(0.52, Color3.fromRGB(150, 240, 210)),
	ColorSequenceKeypoint.new(0.76, Color3.fromRGB(126, 200, 255)),
	ColorSequenceKeypoint.new(1.00, Color3.fromRGB(255, 205, 85)),
}, 0.17, 0.00)

-- авторская переливающаяся обводка: UITheme её не перекрашивает
if CASE_RUNTIME.catalogWindowStroke then
	CASE_RUNTIME.catalogWindowStroke:SetAttribute("UIThemeStrokeManual", true)
	CASE_RUNTIME.catalogWindowStroke.Transparency = 0.06
end
if CASE_RUNTIME.catalogHeaderStroke then
	CASE_RUNTIME.catalogHeaderStroke:SetAttribute("UIThemeStrokeManual", true)
end

attachStrokeShine(CASE_RUNTIME.catalogWindowStroke, {
	ColorSequenceKeypoint.new(0.00, Color3.fromRGB(255, 205, 85)),
	ColorSequenceKeypoint.new(0.30, Color3.fromRGB(255, 238, 190)),
	ColorSequenceKeypoint.new(0.55, Color3.fromRGB(158, 232, 255)),
	ColorSequenceKeypoint.new(0.80, Color3.fromRGB(160, 255, 214)),
	ColorSequenceKeypoint.new(1.00, Color3.fromRGB(255, 205, 85)),
}, 0.09, 0.35)

-- Один RenderStepped на всё окно и только когда каталог открыт.
CASE_RUNTIME.catalogShineClock = 0
if CASE_RUNTIME.catalogShineConnection then
	CASE_RUNTIME.catalogShineConnection:Disconnect()
	CASE_RUNTIME.catalogShineConnection = nil
end
CASE_RUNTIME.catalogShineConnection = CASE_RUNTIME.RunService.RenderStepped:Connect(function(dt)
	local modal = CASE_RUNTIME.selectorModal
	if not modal or not modal.Visible then
		return
	end
	CASE_RUNTIME.catalogShineClock = CASE_RUNTIME.catalogShineClock + dt
	local clock = CASE_RUNTIME.catalogShineClock
	for _, item in ipairs(CASE_RUNTIME.catalogShine) do
		local phase = (clock * item.Speed + item.Phase) % 1
		item.Grad.Offset = Vector2.new(-1 + phase * 2, 0)
	end
end)
-- ────────────────────────────────────────────────────────────────────────

-- [FIX 10] диагональные полосы шапки убраны (были чисто декоративными)

local headerBottomEdge = Instance.new("Frame")
headerBottomEdge.Name = "HeaderBottomEdge"
-- [FIX 10] тонкая акцентная линия по низу шапки
headerBottomEdge.Position = UDim2.new(0, 0, 0, CASE_RUNTIME.CATALOG_HEADER_HEIGHT - 2)
headerBottomEdge.Size = UDim2.new(1, 0, 0, 2)
headerBottomEdge.BackgroundColor3 = Color3.fromRGB(255, 205, 85)
headerBottomEdge.BackgroundTransparency = 0.35
headerBottomEdge.BorderSizePixel = 0
headerBottomEdge.ZIndex = 51
headerBottomEdge.Parent = CASE_RUNTIME.selectorHeader

CASE_RUNTIME.catalogIconHandle = Instance.new("Frame")
CASE_RUNTIME.catalogIconHandle.Name = "CatalogCaseIconHandle"
CASE_RUNTIME.catalogIconHandle.Position = UDim2.new(0, 28, 0, 9)
CASE_RUNTIME.catalogIconHandle.Size = UDim2.new(0, 17, 0, 11)
CASE_RUNTIME.catalogIconHandle.BackgroundColor3 = Color3.fromRGB(245, 126, 137)
CASE_RUNTIME.catalogIconHandle.BorderSizePixel = 0
CASE_RUNTIME.catalogIconHandle.ZIndex = 52
CASE_RUNTIME.catalogIconHandle.Parent = CASE_RUNTIME.selectorHeader
CASE_RUNTIME.addCorner(CASE_RUNTIME.catalogIconHandle, 5)
CASE_RUNTIME.addStroke(CASE_RUNTIME.catalogIconHandle, Color3.fromRGB(133, 54, 67), 1.5, 0.08)

CASE_RUNTIME.catalogIconBody = Instance.new("Frame")
CASE_RUNTIME.catalogIconBody.Name = "CatalogCaseIconBody"
CASE_RUNTIME.catalogIconBody.Position = UDim2.new(0, 23, 0, 18)
CASE_RUNTIME.catalogIconBody.Size = UDim2.new(0, 28, 0, 23)
CASE_RUNTIME.catalogIconBody.BackgroundColor3 = Color3.fromRGB(222, 87, 100)
CASE_RUNTIME.catalogIconBody.BorderSizePixel = 0
CASE_RUNTIME.catalogIconBody.ZIndex = 53
CASE_RUNTIME.catalogIconBody.Parent = CASE_RUNTIME.selectorHeader
CASE_RUNTIME.addCorner(CASE_RUNTIME.catalogIconBody, 6)
CASE_RUNTIME.addStroke(CASE_RUNTIME.catalogIconBody, Color3.fromRGB(121, 43, 55), 1.6, 0.04)

CASE_RUNTIME.catalogIconBand = Instance.new("Frame")
CASE_RUNTIME.catalogIconBand.Name = "CatalogCaseIconBand"
CASE_RUNTIME.catalogIconBand.Position = UDim2.new(0, 35, 0, 18)
CASE_RUNTIME.catalogIconBand.Size = UDim2.new(0, 4, 0, 23)
CASE_RUNTIME.catalogIconBand.BackgroundColor3 = Color3.fromRGB(255, 181, 157)
CASE_RUNTIME.catalogIconBand.BackgroundTransparency = 0.06
CASE_RUNTIME.catalogIconBand.BorderSizePixel = 0
CASE_RUNTIME.catalogIconBand.ZIndex = 54
CASE_RUNTIME.catalogIconBand.Parent = CASE_RUNTIME.selectorHeader

CASE_RUNTIME.modTitle = Instance.new("TextLabel")
-- [FIX 10] заголовок по центру шапки 50 px
CASE_RUNTIME.modTitle.Size = UDim2.new(1, -152, 0, 34)
CASE_RUNTIME.modTitle.Position = UDim2.new(0, 62, 0, 8)
CASE_RUNTIME.modTitle.BackgroundTransparency = 1
CASE_RUNTIME.modTitle.Font = CASE_RUNTIME.FONT_BLACK
CASE_RUNTIME.modTitle.TextSize = 26
CASE_RUNTIME.modTitle.TextXAlignment = Enum.TextXAlignment.Left
CASE_RUNTIME.modTitle.TextColor3 = CASE_RUNTIME.THEME.TextMain
CASE_RUNTIME.modTitle.Text = "КАТАЛОГ КЕЙСОВ"
CASE_RUNTIME.modTitle.ZIndex = 54
CASE_RUNTIME.addTextStroke(CASE_RUNTIME.modTitle, 1.4, Color3.fromRGB(8, 15, 26))
CASE_RUNTIME.modTitle.Parent = CASE_RUNTIME.selectorHeader

CASE_RUNTIME.closeFace = Instance.new("Frame")
CASE_RUNTIME.closeFace.Name = "CatalogCloseFace"
-- [FIX 10] 42×42 → 36×36, по центру шапки
CASE_RUNTIME.closeFace.Size = UDim2.new(0, 36, 0, 36)
CASE_RUNTIME.closeFace.Position = UDim2.new(1, -50, 0, 7)
CASE_RUNTIME.closeFace.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
CASE_RUNTIME.closeFace.BorderSizePixel = 0
CASE_RUNTIME.closeFace.ZIndex = 54
CASE_RUNTIME.closeFace.Parent = CASE_RUNTIME.selectorHeader
CASE_RUNTIME.addCorner(CASE_RUNTIME.closeFace, 9)
CASE_RUNTIME.closeGradient = CASE_RUNTIME.addGradient(CASE_RUNTIME.closeFace, Color3.fromRGB(249, 86, 82), Color3.fromRGB(194, 35, 44), 90)
CASE_RUNTIME.addStroke(CASE_RUNTIME.closeFace, Color3.fromRGB(128, 30, 38), 2, 0.04)

CASE_RUNTIME.closeBtn = Instance.new("TextButton")
CASE_RUNTIME.closeBtn.Size = UDim2.new(0, 36, 0, 36)
CASE_RUNTIME.closeBtn.Position = UDim2.new(1, -50, 0, 7)
CASE_RUNTIME.closeBtn.BackgroundTransparency = 1
CASE_RUNTIME.closeBtn.BorderSizePixel = 0
CASE_RUNTIME.closeBtn.AutoButtonColor = false
CASE_RUNTIME.closeBtn.Font = CASE_RUNTIME.FONT_BLACK
CASE_RUNTIME.closeBtn.TextSize = 18
CASE_RUNTIME.closeBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
CASE_RUNTIME.closeBtn.Text = "X"
CASE_RUNTIME.closeBtn.ZIndex = 55
CASE_RUNTIME.closeBtn.Parent = CASE_RUNTIME.selectorHeader
CASE_RUNTIME.addCorner(CASE_RUNTIME.closeBtn, 9)
CASE_RUNTIME.closeBtn.MouseEnter:Connect(function()
	CASE_RUNTIME.closeGradient.Color = ColorSequence.new(Color3.fromRGB(255, 103, 97), Color3.fromRGB(213, 44, 50))
end)
CASE_RUNTIME.closeBtn.MouseLeave:Connect(function()
	CASE_RUNTIME.closeGradient.Color = ColorSequence.new(Color3.fromRGB(249, 86, 82), Color3.fromRGB(194, 35, 44))
end)

CASE_RUNTIME.casesContainer = Instance.new("ScrollingFrame")
-- Контент начинается ниже фиксированной шапки; прокрутка не затрагивает её.
CASE_RUNTIME.casesContainer.Size = UDim2.new(1, -28, 1, -(CASE_RUNTIME.CATALOG_HEADER_HEIGHT + CASE_RUNTIME.CATALOG_CONTENT_GAP + CASE_RUNTIME.CATALOG_BOTTOM_MARGIN))
CASE_RUNTIME.casesContainer.Position = UDim2.new(0, 14, 0, CASE_RUNTIME.CATALOG_HEADER_HEIGHT + CASE_RUNTIME.CATALOG_CONTENT_GAP)
CASE_RUNTIME.casesContainer.BackgroundTransparency = 1
CASE_RUNTIME.casesContainer.ClipsDescendants = true
CASE_RUNTIME.casesContainer.ScrollBarThickness = 4
CASE_RUNTIME.casesContainer.ScrollBarImageColor3 = Color3.fromHex("#4ADE80")
CASE_RUNTIME.casesContainer.CanvasSize = UDim2.new(0, 0, 0, 0)
CASE_RUNTIME.casesContainer.ZIndex = 36
CASE_RUNTIME.casesContainer.Parent = CASE_RUNTIME.selectorModal

CASE_RUNTIME.casesPadding = Instance.new("UIPadding")
CASE_RUNTIME.casesPadding.PaddingTop = UDim.new(0, 4)
CASE_RUNTIME.casesPadding.PaddingBottom = UDim.new(0, 12)
CASE_RUNTIME.casesPadding.PaddingLeft = UDim.new(0, 8)
CASE_RUNTIME.casesPadding.PaddingRight = UDim.new(0, 8)
CASE_RUNTIME.casesPadding.Parent = CASE_RUNTIME.casesContainer

CASE_RUNTIME.listLayout = Instance.new("UIListLayout")
CASE_RUNTIME.listLayout.Padding = UDim.new(0, 14)
CASE_RUNTIME.listLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
CASE_RUNTIME.listLayout.SortOrder = Enum.SortOrder.LayoutOrder
CASE_RUNTIME.listLayout.Parent = CASE_RUNTIME.casesContainer

function CASE_RUNTIME.updateCasesCanvasSize()
	local contentHeight = CASE_RUNTIME.casesPadding.PaddingTop.Offset + CASE_RUNTIME.casesPadding.PaddingBottom.Offset
	local sectionCount = 0
	for _, child in ipairs(CASE_RUNTIME.casesContainer:GetChildren()) do
		if child:IsA("Frame") and string.match(child.Name, "^CaseSection_") then
			contentHeight += child.Size.Y.Offset
			sectionCount += 1
		end
	end
	contentHeight += CASE_RUNTIME.listLayout.Padding.Offset * math.max(0, sectionCount - 1)
	CASE_RUNTIME.casesContainer.CanvasSize = UDim2.new(0, 0, 0, contentHeight + 8)
end

CASE_RUNTIME.listLayout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(CASE_RUNTIME.updateCasesCanvasSize)

CASE_RUNTIME.UnboxFx = (function()
	-- =========================================================================
	-- ⭐ ВЫПАДЕНИЕ СКИНА: ВИНЬЕТКА НА ИЗОБРАЖЕНИИ + СВЕЧЕНИЕ ПО РЕДКОСТИ
	-- Круга нет. Иконка скина крупным планом, а на НЕЙ — виньетка
	-- (затемнение по краям + светлый ореол изнутри) через UIGradient-маску.
	-- У каждого скина своё свечение цвета его редкости/мутации.
	-- =========================================================================
	local dropWonReveal = Instance.new("Frame")
	dropWonReveal.Name = "DropWonReveal"
	dropWonReveal.Position = UDim2.new(0, CASE_RUNTIME.CASE_CONTENT_MARGIN, 0, CASE_RUNTIME.CASE_REELS_Y)
	dropWonReveal.Size = UDim2.new(1, -(CASE_RUNTIME.CASE_CONTENT_MARGIN * 2), 0, 196)
	dropWonReveal.BackgroundTransparency = 1
	dropWonReveal.ClipsDescendants = false
	dropWonReveal.Visible = false
	dropWonReveal.ZIndex = 60
	dropWonReveal.Parent = CASE_RUNTIME.casePanel

	-- ─── ВИНЬЕТКА по краям области рулетки ──────────────────────────────────
	local vignetteHolder = Instance.new("Frame")
	vignetteHolder.Name = "Vignette"
	vignetteHolder.Size = UDim2.new(1, 0, 1, 0)
	vignetteHolder.BackgroundTransparency = 1
	vignetteHolder.ZIndex = 60
	vignetteHolder.Parent = dropWonReveal

	local VIGNETTE_COLOR = Color3.fromRGB(4, 6, 11)

	local function makeVignetteStrip(name, rotation)
		local strip = Instance.new("Frame")
		strip.Name = name
		strip.BackgroundColor3 = VIGNETTE_COLOR
		strip.BackgroundTransparency = 0
		strip.BorderSizePixel = 0
		strip.ZIndex = 60
		strip.Parent = vignetteHolder
		local g = Instance.new("UIGradient")
		g.Rotation = rotation
		g.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.0),
			NumberSequenceKeypoint.new(0.45, 0.62),
			NumberSequenceKeypoint.new(1, 1),
		})
		g.Parent = strip
		return strip
	end

	local vignetteStrips = {
		makeVignetteStrip("Top", 90),
		makeVignetteStrip("Bottom", 270),
		makeVignetteStrip("Left", 0),
		makeVignetteStrip("Right", 180),
	}

	local function resizeVignette(areaH)
		local vSide = math.clamp(math.floor(areaH * 0.30), 26, 62)
		local vTB = math.clamp(math.floor(areaH * 0.28), 24, 58)
		vignetteStrips[1].Size = UDim2.new(1, 0, 0, vTB)
		vignetteStrips[1].Position = UDim2.new(0, 0, 0, 0)
		vignetteStrips[2].Size = UDim2.new(1, 0, 0, vTB)
		vignetteStrips[2].Position = UDim2.new(0, 0, 1, -vTB)
		vignetteStrips[3].Size = UDim2.new(0, vSide, 1, 0)
		vignetteStrips[3].Position = UDim2.new(0, 0, 0, 0)
		vignetteStrips[4].Size = UDim2.new(0, vSide, 1, 0)
		vignetteStrips[4].Position = UDim2.new(1, -vSide, 0, 0)
	end

	-- ─── ВСПЫШКА: яркий импульс по всей области при выпадении ───────────────
	local unboxFlash = Instance.new("Frame")
	unboxFlash.Name = "UnboxFlash"
	unboxFlash.Size = UDim2.new(1, 0, 1, 0)
	unboxFlash.Position = UDim2.new(0, 0, 0, 0)
	unboxFlash.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	unboxFlash.BackgroundTransparency = 1
	unboxFlash.BorderSizePixel = 0
	unboxFlash.ZIndex = 69
	unboxFlash.Parent = dropWonReveal
	local flashGrad = Instance.new("UIGradient")
	flashGrad.Rotation = 90
	flashGrad.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.5, 0.35),
		NumberSequenceKeypoint.new(1, 1),
	})
	flashGrad.Parent = unboxFlash

	-- ─── ЛУЧИ ────────────────────────────────────────────────────────────────
	local rayHolder = Instance.new("Frame")
	rayHolder.Name = "Rays"
	rayHolder.AnchorPoint = Vector2.new(0.5, 0.5)
	rayHolder.Position = UDim2.new(0.5, 0, 0.5, 0)
	rayHolder.Size = UDim2.new(0, 200, 0, 200)
	rayHolder.BackgroundTransparency = 1
	rayHolder.ZIndex = 58
	rayHolder.Parent = dropWonReveal

	local RAY_COUNT = 16
	local rayFrames = {}
	for i = 1, RAY_COUNT do
		local ray = Instance.new("Frame")
		ray.Name = "Ray_" .. tostring(i)
		ray.AnchorPoint = Vector2.new(0.5, 1)
		ray.Position = UDim2.new(0.5, 0, 0.5, 0)
		ray.Size = UDim2.new(0, 4, 0, 110)
		ray.BackgroundColor3 = CASE_RUNTIME.THEME.Gold
		ray.BackgroundTransparency = 0.66
		ray.BorderSizePixel = 0
		ray.Rotation = (i - 1) * (360 / RAY_COUNT)
		ray.ZIndex = 58
		ray.Parent = rayHolder
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(1, 0)
		c.Parent = ray
		local g = Instance.new("UIGradient")
		g.Rotation = 90
		g.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.55, 0.5),
			NumberSequenceKeypoint.new(1, 1),
		})
		g.Parent = ray
		rayFrames[i] = ray
	end

	-- ─── ФАБРИКА СЛОТОВ (до 3) — БЕЗ КРУГА, С ВИНЬЕТКОЙ НА ИКОНКЕ ───────────
	local dropSlots = {}

	local function createDropSlot(index)
		local slot = Instance.new("Frame")
		slot.Name = "DropSlot_" .. tostring(index)
		slot.AnchorPoint = Vector2.new(0.5, 0.5)
		slot.Size = UDim2.new(0, 160, 0, 180)
		slot.BackgroundTransparency = 1
		slot.Visible = false
		slot.ZIndex = 62
		slot.Parent = dropWonReveal

		-- Дальнее свечение — своё у каждого скина, цвета редкости
		local glowFar = Instance.new("Frame")
		glowFar.Name = "GlowFar"
		glowFar.AnchorPoint = Vector2.new(0.5, 0.5)
		glowFar.Position = UDim2.new(0.5, 0, 0.48, 0)
		glowFar.Size = UDim2.new(1, 30, 0, 0)
		glowFar.BackgroundColor3 = CASE_RUNTIME.THEME.Gold
		glowFar.BackgroundTransparency = 0.92
		glowFar.BorderSizePixel = 0
		glowFar.ZIndex = 61
		glowFar.Parent = slot
		local gfc = Instance.new("UICorner")
		gfc.CornerRadius = UDim.new(1, 0)
		gfc.Parent = glowFar
		local gfg = Instance.new("UIGradient")
		gfg.Rotation = 90
		gfg.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.55),
			NumberSequenceKeypoint.new(0.5, 0.15),
			NumberSequenceKeypoint.new(1, 0.55),
		})
		gfg.Parent = glowFar

		-- Ближнее свечение
		local glowNear = Instance.new("Frame")
		glowNear.Name = "GlowNear"
		glowNear.AnchorPoint = Vector2.new(0.5, 0.5)
		glowNear.Position = UDim2.new(0.5, 0, 0.48, 0)
		glowNear.Size = UDim2.new(1, 6, 0, 0)
		glowNear.BackgroundColor3 = CASE_RUNTIME.THEME.Gold
		glowNear.BackgroundTransparency = 0.86
		glowNear.BorderSizePixel = 0
		glowNear.ZIndex = 62
		glowNear.Parent = slot
		local gnc = Instance.new("UICorner")
		gnc.CornerRadius = UDim.new(1, 0)
		gnc.Parent = glowNear
		local gng = Instance.new("UIGradient")
		gng.Rotation = 90
		gng.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.6),
			NumberSequenceKeypoint.new(0.5, 0.05),
			NumberSequenceKeypoint.new(1, 0.6),
		})
		gng.Parent = glowNear

		-- Контейнер иконки (без UICorner — НЕ круг)
		local iconHolder = Instance.new("Frame")
		iconHolder.Name = "IconHolder"
		iconHolder.AnchorPoint = Vector2.new(0.5, 0.5)
		iconHolder.Position = UDim2.new(0.5, 0, 0.48, 0)
		iconHolder.Size = UDim2.new(1, 0, 0, 0)
		iconHolder.BackgroundTransparency = 1
		iconHolder.ClipsDescendants = false
		iconHolder.ZIndex = 63
		iconHolder.Parent = slot

		-- Иконка скина крупным планом
		local icon = Instance.new("ImageLabel")
		icon.Name = "Icon"
		icon.Size = UDim2.new(1, 0, 1, 0)
		icon.Position = UDim2.new(0, 0, 0, 0)
		icon.BackgroundTransparency = 1
		icon.BorderSizePixel = 0
		icon.ScaleType = Enum.ScaleType.Fit
		icon.Image = ""
		icon.ZIndex = 63
		icon.Parent = iconHolder

		-- ВИНЬЕТКА НА САМОМ ИЗОБРАЖЕНИИ:
		-- затемнение по краям + светлый ореол изнутри, поверх иконки
		local iconVignette = Instance.new("Frame")
		iconVignette.Name = "IconVignette"
		iconVignette.Size = UDim2.new(1, 0, 1, 0)
		iconVignette.Position = UDim2.new(0, 0, 0, 0)
		iconVignette.BackgroundColor3 = Color3.fromRGB(4, 6, 11)
		iconVignette.BackgroundTransparency = 0
		iconVignette.BorderSizePixel = 0
		iconVignette.ZIndex = 64
		iconVignette.Parent = iconHolder

		-- Радиальная маска: центр прозрачный (свет), края плотные (тень).
		-- UIGradient в Roblox линейный, поэтому вертикаль + горизонталь дают
		-- крестообразную виньетку — визуально читается как радиальная.
		local vgV = Instance.new("UIGradient")
		vgV.Rotation = 90
		vgV.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.02),
			NumberSequenceKeypoint.new(0.28, 0.72),
			NumberSequenceKeypoint.new(0.5, 1.0),
			NumberSequenceKeypoint.new(0.72, 0.72),
			NumberSequenceKeypoint.new(1, 0.02),
		})
		vgV.Parent = iconVignette

		-- Второй слой — горизонтальное затемнение краёв
		local iconVignetteH = Instance.new("Frame")
		iconVignetteH.Name = "IconVignetteH"
		iconVignetteH.Size = UDim2.new(1, 0, 1, 0)
		iconVignetteH.BackgroundColor3 = Color3.fromRGB(4, 6, 11)
		iconVignetteH.BackgroundTransparency = 0
		iconVignetteH.BorderSizePixel = 0
		iconVignetteH.ZIndex = 65
		iconVignetteH.Parent = iconHolder
		local vgH = Instance.new("UIGradient")
		vgH.Rotation = 0
		vgH.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.05),
			NumberSequenceKeypoint.new(0.22, 0.85),
			NumberSequenceKeypoint.new(0.5, 1.0),
			NumberSequenceKeypoint.new(0.78, 0.85),
			NumberSequenceKeypoint.new(1, 0.05),
		})
		vgH.Parent = iconVignetteH

		-- Световой ореол изнутри (поверх затемнения) — эффект «скин в свете»
		local innerLight = Instance.new("Frame")
		innerLight.Name = "InnerLight"
		innerLight.AnchorPoint = Vector2.new(0.5, 0.5)
		innerLight.Position = UDim2.new(0.5, 0, 0.42, 0)
		innerLight.Size = UDim2.new(1, -8, 0, 0)
		innerLight.BackgroundColor3 = CASE_RUNTIME.THEME.Gold
		innerLight.BackgroundTransparency = 0.86
		innerLight.BorderSizePixel = 0
		innerLight.ZIndex = 66
		innerLight.Parent = iconHolder
		local ilc = Instance.new("UICorner")
		ilc.CornerRadius = UDim.new(1, 0)
		ilc.Parent = innerLight
		local ilg = Instance.new("UIGradient")
		ilg.Rotation = 90
		ilg.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.5, 0.42),
			NumberSequenceKeypoint.new(1, 1),
		})
		ilg.Parent = innerLight

		-- Тонкая цветная подложка-подсветка ПОД иконкой (не круг, а мягкий свет)
		local underGlow = Instance.new("Frame")
		underGlow.Name = "UnderGlow"
		underGlow.AnchorPoint = Vector2.new(0.5, 0.5)
		underGlow.Position = UDim2.new(0.5, 0, 0.48, 0)
		underGlow.Size = UDim2.new(1, 4, 0, 0)
		underGlow.BackgroundColor3 = CASE_RUNTIME.THEME.Gold
		underGlow.BackgroundTransparency = 0.78
		underGlow.BorderSizePixel = 0
		underGlow.ZIndex = 62
		underGlow.Parent = slot
		local ugc = Instance.new("UICorner")
		ugc.CornerRadius = UDim.new(1, 0)
		ugc.Parent = underGlow
		local ugg = Instance.new("UIGradient")
		ugg.Rotation = 90
		ugg.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.5, 0.35),
			NumberSequenceKeypoint.new(1, 1),
		})
		ugg.Parent = underGlow

		-- Тень под скином
		local shadow = Instance.new("Frame")
		shadow.Name = "Shadow"
		shadow.AnchorPoint = Vector2.new(0.5, 0.5)
		shadow.Position = UDim2.new(0.5, 0, 1, -22)
		shadow.Size = UDim2.new(0, 80, 0, 10)
		shadow.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
		shadow.BackgroundTransparency = 0.68
		shadow.BorderSizePixel = 0
		shadow.ZIndex = 61
		shadow.Parent = slot
		local sc = Instance.new("UICorner")
		sc.CornerRadius = UDim.new(1, 0)
		sc.Parent = shadow

		-- Ударная волна — тонкое кольцо вокруг скина (не медальон, а импульс)
		local shock = Instance.new("Frame")
		shock.Name = "Shock"
		shock.AnchorPoint = Vector2.new(0.5, 0.5)
		shock.Position = UDim2.new(0.5, 0, 0.48, 0)
		shock.Size = UDim2.new(1, 0, 0, 0)
		shock.BackgroundTransparency = 1
		shock.ZIndex = 60
		shock.Parent = slot
		local shc = Instance.new("UICorner")
		shc.CornerRadius = UDim.new(1, 0)
		shc.Parent = shock
		local shockStroke = Instance.new("UIStroke")
		shockStroke.Color = CASE_RUNTIME.THEME.Gold
		shockStroke.Thickness = 2.5
		shockStroke.Transparency = 1
		shockStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		shockStroke.Parent = shock

		-- Подпись
		local label = Instance.new("TextLabel")
		label.Name = "DropLabel"
		label.AnchorPoint = Vector2.new(0.5, 0)
		label.Position = UDim2.new(0.5, 0, 1, -20)
		label.Size = UDim2.new(1, 24, 0, 15)
		label.BackgroundTransparency = 1
		label.Font = CASE_RUNTIME.FONT_BOLD
		label.TextSize = 10
		label.TextColor3 = CASE_RUNTIME.THEME.TextMain
		label.TextTransparency = 1
		label.TextTruncate = Enum.TextTruncate.AtEnd
		label.Text = ""
		label.ZIndex = 67
		label.Parent = slot
		CASE_RUNTIME.addTextStroke(label, 1.5, Color3.fromRGB(4, 6, 11))

		dropSlots[index] = {
			Frame = slot,
			GlowFar = glowFar,
			GlowNear = glowNear,
			UnderGlow = underGlow,
			IconHolder = iconHolder,
			Icon = icon,
			IconVignette = iconVignette,
			IconVignetteH = iconVignetteH,
			InnerLight = innerLight,
			Shadow = shadow,
			Shock = shock,
			ShockStroke = shockStroke,
			Label = label,
			BaseX = 0,
			BaseY = 0,
		}

		return dropSlots[index]
	end

	for i = 1, 3 do
		createDropSlot(i)
	end

	-- ─── ЦВЕТ СВЕЧЕНИЯ ПО РЕДКОСТИ ───────────────────────────────────────────
	local RarityGlowColors = {
		["Ширпотреб"] = Color3.fromRGB(84, 124, 255),
		["Засекреченное"] = Color3.fromRGB(214, 62, 235),
		["Тайное"] = Color3.fromRGB(238, 78, 82),
		["Редкий предмет"] = Color3.fromRGB(255, 212, 64),
	}

	-- Уровень дропа: определяет звук и интенсивность эффектов
	local RARITY_TIER = {
		["Ширпотреб"] = 1,
		["Засекреченное"] = 2,
		["Тайное"] = 3,
		["Редкий предмет"] = 4,
	}
	local TIER_SOUND = {
		[1] = "CaseUnbox",
		[2] = "CaseUnboxRare",
		[3] = "CaseUnboxEpic",
		[4] = "CaseUnboxLegendary",
	}
	local TIER_FLASH = {
		[1] = 0.78,
		[2] = 0.62,
		[3] = 0.42,
		[4] = 0.20,
	}
	local TIER_RAYS = {
		[1] = 0.72,
		[2] = 0.62,
		[3] = 0.48,
		[4] = 0.30,
	}

	-- Возвращает tier (1..4) с учётом мутации (мутация = легендарка)
	local function getDropTier(item)
		if not item then return 1 end
		local mutation = CASE_RUNTIME.getMutation(item)
		if mutation then
			return 4
		end
		return RARITY_TIER[item.Rarity] or 1
	end

	local function getGlowColor(item)
		if not item then return Color3.fromRGB(160, 170, 190) end
		-- 1) мутация приоритетнее — у неё свой цвет
		local mutation = CASE_RUNTIME.getMutation(item)
		if mutation and mutation.Color then
			return mutation.Color
		end
		-- 2) цвет редкости
		local rc = RarityGlowColors[item.Rarity]
		if rc then return rc end
		-- 3) общий RarityColors
		local rc2 = CASE_RUNTIME.RarityColors[item.Rarity]
		if rc2 then return rc2 end
		return Color3.fromRGB(160, 170, 190)
	end

	-- ─── Состояние ───────────────────────────────────────────────────────────
	local dropWonState = {
		HideToken = 0,
		FloatConn = nil,
		MinHideAt = 0,
	}

	local function stopRevealAnimation()
		if dropWonState.FloatConn then
			dropWonState.FloatConn:Disconnect()
			dropWonState.FloatConn = nil
		end
	end

	local function hideDropWonModalImpl(force)
		if not force and dropWonReveal.Visible and os.clock() < dropWonState.MinHideAt - 0.05 then
			local tokenAtCall = dropWonState.HideToken
			task.delay(dropWonState.MinHideAt - os.clock(), function()
				if tokenAtCall == dropWonState.HideToken then
					hideDropWonModalImpl(true)
				end
			end)
			return
		end
		dropWonState.HideToken += 1
		stopRevealAnimation()
		-- Вспышку гасим принудительно: иначе при быстром закрытии останется яркое пятно
		unboxFlash.BackgroundTransparency = 1
		dropWonReveal.Visible = false
		for _, s in pairs(dropSlots) do
			s.Frame.Visible = false
		end
		if CASE_RUNTIME.resultPill then
			CASE_RUNTIME.resultPill.Visible = true
		end
	end

	local function scheduleHideDropWon(delay, tokenAtOpen)
		local myToken = tokenAtOpen or dropWonState.HideToken
		task.delay(delay, function()
			if myToken == dropWonState.HideToken and dropWonReveal.Visible then
				hideDropWonModalImpl()
			end
		end)
	end

	local function spawnSparks(slot, accent)
		for i = 1, 7 do
			local spark = Instance.new("TextLabel")
			spark.Name = "Spark"
			spark.AnchorPoint = Vector2.new(0.5, 0.5)
			spark.Position = UDim2.new(0.5, 0, 0.48, 0)
			spark.Size = UDim2.new(0, 14, 0, 14)
			spark.BackgroundTransparency = 1
			spark.Font = CASE_RUNTIME.FONT_BOLD
			spark.TextSize = 11
			spark.TextColor3 = accent
			spark.TextTransparency = 0
			spark.Text = "✦"
			spark.ZIndex = 68
			spark.Parent = slot.Frame

			local angle = math.rad((360 / 7) * (i - 1) + math.random(-16, 16))
			local dist = math.random(52, 84)
			local dx = math.cos(angle) * dist
			local dy = math.sin(angle) * dist

			task.delay((i - 1) * 0.018, function()
				if not spark.Parent then return end
				CASE_RUNTIME.TweenService:Create(spark, TweenInfo.new(0.55, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
					Position = UDim2.new(0.5, dx, 0.48, dy),
					TextTransparency = 1,
					TextSize = 4,
				}):Play()
				task.delay(0.6, function()
					if spark and spark.Parent then
						spark:Destroy()
					end
				end)
			end)
		end
	end

	local function showDropWonModal(items, caseId)
		if not items then return end

		local list = {}
		if typeof(items) == "table" and items[1] ~= nil then
			for i = 1, math.min(#items, 3) do
				if items[i] then table.insert(list, items[i]) end
			end
		else
			list = { items }
		end
		if #list == 0 then return end

		dropWonState.HideToken += 1
		local myToken = dropWonState.HideToken
		stopRevealAnimation()
		dropWonState.MinHideAt = os.clock() + 0.55

		local n = #list
		local preset = CASE_RUNTIME.CASE_LAYOUT_PRESETS[CASE_RUNTIME.selectedOpenCount] or CASE_RUNTIME.CASE_LAYOUT_PRESETS[1]
		local areaH = preset.ReelsH or 196
		local areaW = (preset.PanelW or 820) - (CASE_RUNTIME.CASE_CONTENT_MARGIN * 2)

		dropWonReveal.Position = UDim2.new(0, CASE_RUNTIME.CASE_CONTENT_MARGIN, 0, CASE_RUNTIME.CASE_REELS_Y)
		dropWonReveal.Size = UDim2.new(1, -(CASE_RUNTIME.CASE_CONTENT_MARGIN * 2), 0, areaH)
		resizeVignette(areaH)
		for _, strip in ipairs(vignetteStrips) do
			strip.BackgroundTransparency = 1
		end
		dropWonReveal.Visible = true
		if CASE_RUNTIME.resultPill then
			CASE_RUNTIME.resultPill.Visible = true
		end

		-- Размер слота под количество (БЕЗ круга — просторнее)
		-- Высота области жёстко ограничивает слот (иначе на ×1 скин вылезает за рулетку)
		local maxSlotH = areaH - 8
		local slotW, gap
		if n == 1 then
			slotW, gap = math.min(200, maxSlotH + 26), 0
		elseif n == 2 then
			slotW, gap = math.min(180, maxSlotH + 22), 20
		else
			local fitW = math.floor((areaW - 50) / 3) - 10
			slotW = math.min(160, maxSlotH + 12, fitW)
			gap = 10
		end
		local slotH = math.min(math.floor(slotW * 0.92), maxSlotH)

		local totalW = n * slotW + (n - 1) * gap
		local startX = -totalW * 0.5 + slotW * 0.5

		task.defer(function()
			for _, strip in ipairs(vignetteStrips) do
				CASE_RUNTIME.TweenService:Create(strip, TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
					BackgroundTransparency = 0,
				}):Play()
			end
		end)

		-- Максимальный тир среди выпавших определяет силу эффекта и звук
		local maxTier = 1
		for _, it in ipairs(list) do
			maxTier = math.max(maxTier, getDropTier(it))
		end
		local flashPeak = TIER_FLASH[maxTier] or 0.78
		local rayAlpha = TIER_RAYS[maxTier] or 0.72

		-- ЗВУК ВЫПАДЕНИЯ — стартует сразу (слой 0 стоит на 0.00с),
		-- и вспышка ниже бьёт в тот же кадр. Единый «удар».
		CASE_RUNTIME.emitSfx(TIER_SOUND[maxTier] or "CaseUnbox")

		-- ВСПЫШКА И ТРЯСКА — ровно в момент ИМПАКТА композиции.
		-- Точки удара взяты из GameSfx.CASE_UNBOX_RECIPES (слой UnboxBoom):
		--   тир 1 — 0.22с, тир 2 — 0.70с, тир 3 — 0.72с, тир 4 — 1.08с.
		-- До этого вспышка била на 0-м кадре, а звук «догонял» — момент размазывался.
		local IMPACT_AT = ({ [1] = 0.22, [2] = 0.70, [3] = 0.72, [4] = 1.08 })[maxTier] or 0.22
		unboxFlash.BackgroundColor3 = getGlowColor(list[1])
		unboxFlash.BackgroundTransparency = 1
		task.delay(IMPACT_AT, function()
			if myToken ~= dropWonState.HideToken then return end
			unboxFlash.BackgroundTransparency = flashPeak
			CASE_RUNTIME.TweenService:Create(unboxFlash, TweenInfo.new(0.55, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
				BackgroundTransparency = 1,
			}):Play()
			-- Витрина «дёргается» от удара: у легендарки сильнее.
			local basePos = dropWonReveal.Position
			local shakeOff = (maxTier == 4) and 6 or ((maxTier == 3) and 4 or 2)
			for i = 1, 4 do
				task.delay(i * 0.035, function()
					if myToken ~= dropWonState.HideToken then return end
					local dx = (i % 2 == 0) and shakeOff or -shakeOff
					dropWonReveal.Position = UDim2.new(
						basePos.X.Scale, basePos.X.Offset + dx * (1 - i * 0.2),
						basePos.Y.Scale, basePos.Y.Offset
					)
				end)
			end
			task.delay(0.17, function()
				if myToken ~= dropWonState.HideToken then return end
				dropWonReveal.Position = basePos
			end)
		end)

		for idx = 1, n do
			local slot = dropSlots[idx]
			local item = list[idx]

			-- ЦВЕТ СВЕЧЕНИЯ ИНДИВИДУАЛЬНЫЙ ДЛЯ КАЖДОГО СКИНА
			local accent = getGlowColor(item)

			local baseX = startX + (idx - 1) * (slotW + gap)
			slot.Frame.Size = UDim2.new(0, slotW, 0, slotH)
			slot.Frame.Position = UDim2.new(0.5, baseX, 0.5, -2)
			slot.BaseX = baseX
			slot.BaseY = -2
			slot.Frame.Visible = true

			-- Раскладка: снизу резервируем 20px под подпись, остальное — под иконку
			local LABEL_BAND = 20
			local iconW = slotW - 6
			local iconH = slotH - LABEL_BAND - 2
			local iconCenterY = (slotH - LABEL_BAND) * 0.5

			-- Геометрия
			slot.GlowFar.Size = UDim2.new(0, slotW + 24, 0, iconH + 24)
			slot.GlowFar.Position = UDim2.new(0.5, 0, 0, iconCenterY + 6)
			slot.GlowNear.Size = UDim2.new(0, slotW + 2, 0, iconH + 6)
			slot.GlowNear.Position = UDim2.new(0.5, 0, 0, iconCenterY + 6)
			slot.UnderGlow.Size = UDim2.new(0, slotW - 6, 0, iconH - 6)
			slot.UnderGlow.Position = UDim2.new(0.5, 0, 0, iconCenterY + 6)
			slot.IconHolder.Size = UDim2.new(0, iconW, 0, iconH)
			slot.IconHolder.Position = UDim2.new(0.5, 0, 0, iconCenterY)
			slot.InnerLight.Size = UDim2.new(0, iconW - 12, 0, iconH * 0.6)
			slot.InnerLight.Position = UDim2.new(0.5, 0, 0, iconCenterY - iconH * 0.08)
			slot.Shadow.Size = UDim2.new(0, slotW * 0.54, 0, 8)
			slot.Shadow.Position = UDim2.new(0.5, 0, 0, slotH - LABEL_BAND + 2)
			slot.Shock.Size = UDim2.new(0, slotW, 0, iconH)
			slot.Shock.Position = UDim2.new(0.5, 0, 0, iconCenterY)
			slot.Label.Position = UDim2.new(0.5, 0, 1, -LABEL_BAND + 2)

			-- Цвета: всё свечение — под редкость ЭТОГО скина
			slot.GlowFar.BackgroundColor3 = accent
			slot.GlowNear.BackgroundColor3 = accent
			slot.UnderGlow.BackgroundColor3 = accent
			slot.InnerLight.BackgroundColor3 = accent
			slot.ShockStroke.Color = accent

			-- Картинка
			slot.Icon.Image = ""
			local ok = CASE_RUNTIME.applySkinSprite(slot.Icon, item, caseId)
			if not ok or slot.Icon.Image == "" then
				slot.Icon.Image = ""
				slot.Icon.Size = UDim2.new(0, 1, 0, 1)
			else
				slot.Icon.Size = UDim2.new(1, 0, 1, 0)
			end

			local wear = CASE_RUNTIME.getWear(item)
			local mutation = CASE_RUNTIME.getMutation(item)
			local parts = { item.Name or "Скин" }
			if wear then table.insert(parts, wear.Short) end
			if mutation then table.insert(parts, mutation.Name .. " ×" .. tostring(mutation.Multiplier)) end
			slot.Label.Text = table.concat(parts, "  •  ")
			slot.Label.TextColor3 = accent

			-- Стартовое состояние
			slot.GlowFar.Size = UDim2.new(0, slotW * 0.4, 0, (iconH + 24) * 0.4)
			slot.GlowNear.Size = UDim2.new(0, slotW * 0.4, 0, (iconH + 6) * 0.4)
			slot.UnderGlow.Size = UDim2.new(0, slotW * 0.3, 0, (iconH - 6) * 0.3)
			slot.IconHolder.Size = UDim2.new(0, iconW * 0.45, 0, iconH * 0.45)
			slot.InnerLight.Size = UDim2.new(0, 0, 0, 0)
			slot.Shadow.BackgroundTransparency = 1
			slot.ShockStroke.Transparency = 1
			slot.GlowFar.BackgroundTransparency = 1
			slot.GlowNear.BackgroundTransparency = 1
			slot.UnderGlow.BackgroundTransparency = 1
			slot.InnerLight.BackgroundTransparency = 1
			slot.Label.TextTransparency = 1
			slot.Icon.ImageTransparency = 1
			slot.Icon.Rotation = -14

			local d = (idx - 1) * 0.11

			-- 1) Импульс-волна
			task.delay(d, function()
				if myToken ~= dropWonState.HideToken then return end
				slot.ShockStroke.Transparency = 0.15
				CASE_RUNTIME.TweenService:Create(slot.Shock, TweenInfo.new(0.75, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
					Size = UDim2.new(0, slotW * 1.9, 0, iconH * 1.9),
				}):Play()
				CASE_RUNTIME.TweenService:Create(slot.ShockStroke, TweenInfo.new(0.75, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
					Transparency = 1,
					Thickness = 0.4,
				}):Play()
			end)

			-- 2) Скин влетает и «раскрывается»
			task.delay(d, function()
				if myToken ~= dropWonState.HideToken then return end
				CASE_RUNTIME.TweenService:Create(slot.IconHolder, TweenInfo.new(0.46, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
					Size = UDim2.new(0, iconW, 0, iconH),
				}):Play()
				CASE_RUNTIME.TweenService:Create(slot.Icon, TweenInfo.new(0.46, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
					ImageTransparency = 0,
					Rotation = 0,
				}):Play()
				CASE_RUNTIME.TweenService:Create(slot.Shadow, TweenInfo.new(0.4, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
					BackgroundTransparency = 0.68,
				}):Play()
			end)

			-- 3) Свечение цвета редкости раскрывается
			task.delay(d + 0.05, function()
				if myToken ~= dropWonState.HideToken then return end
				CASE_RUNTIME.TweenService:Create(slot.GlowFar, TweenInfo.new(0.55, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
					Size = UDim2.new(0, slotW + 24, 0, iconH + 24),
					BackgroundTransparency = 0.9,
				}):Play()
				CASE_RUNTIME.TweenService:Create(slot.GlowNear, TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
					Size = UDim2.new(0, slotW + 2, 0, iconH + 6),
					BackgroundTransparency = 0.84,
				}):Play()
				CASE_RUNTIME.TweenService:Create(slot.UnderGlow, TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
					Size = UDim2.new(0, slotW - 6, 0, iconH - 6),
					BackgroundTransparency = 0.7,
				}):Play()
				CASE_RUNTIME.TweenService:Create(slot.InnerLight, TweenInfo.new(0.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
					Size = UDim2.new(0, iconW - 12, 0, iconH * 0.6),
					BackgroundTransparency = 0.84,
				}):Play()
				CASE_RUNTIME.TweenService:Create(rayHolder, TweenInfo.new(0.65, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
					Size = UDim2.new(0, 210 + slotW * 0.4, 0, 210 + slotW * 0.4),
				}):Play()
			end)

			-- 4) Подпись
			task.delay(d + 0.28, function()
				if myToken ~= dropWonState.HideToken then return end
				CASE_RUNTIME.TweenService:Create(slot.Label, TweenInfo.new(0.32, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
					TextTransparency = 0,
				}):Play()
			end)

			-- 5) Искры цвета редкости
			task.delay(d + 0.22, function()
				if myToken ~= dropWonState.HideToken then return end
				spawnSparks(slot, accent)
			end)
		end

		-- Лучи: цвет — среднее по выпавшим (или цвет первого)
		rayHolder.Size = UDim2.new(0, 40, 0, 40)
		rayHolder.Rotation = 0
		local firstAccent = getGlowColor(list[1])
		for _, ray in ipairs(rayFrames) do
			ray.BackgroundColor3 = firstAccent
			ray.BackgroundTransparency = rayAlpha
		end

		-- Парение + пульсация индивидуального свечения
		local t0 = os.clock()
		dropWonState.FloatConn = CASE_RUNTIME.RunService.RenderStepped:Connect(function()
			if not dropWonReveal.Visible then
				stopRevealAnimation()
				return
			end
			local t = os.clock() - t0
			rayHolder.Rotation = t * 9
			for idx = 1, n do
				local slot = dropSlots[idx]
				if slot.Frame.Visible then
					local phase = (idx - 1) * 0.8
					slot.Frame.Position = UDim2.new(0.5, slot.BaseX, 0.5, slot.BaseY + math.sin(t * 1.9 + phase) * 5)
					slot.GlowFar.BackgroundTransparency = 0.9 + math.sin(t * 2.8 + phase) * 0.04
					slot.GlowNear.BackgroundTransparency = 0.84 + math.sin(t * 2.8 + phase + 0.8) * 0.05
					slot.InnerLight.BackgroundTransparency = 0.84 + math.sin(t * 3.2 + phase + 1.4) * 0.05
					if slot.Icon.Image ~= "" then
						slot.Icon.Rotation = math.sin(t * 1.4 + phase) * 2.2
					end
				end
			end
		end)

		local holdTime = CASE_RUNTIME.autoSpinEnabled and 1.5 or 3.2
		scheduleHideDropWon(holdTime, myToken)

		task.delay(holdTime - 0.3, function()
			if myToken ~= dropWonState.HideToken or not dropWonReveal.Visible then return end
			for idx = 1, n do
				local slot = dropSlots[idx]
				if slot.Frame.Visible then
					CASE_RUNTIME.TweenService:Create(slot.IconHolder, TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
						Size = UDim2.new(0, slot.IconHolder.AbsoluteSize.X * 0.5, 0, slot.IconHolder.AbsoluteSize.Y * 0.5),
					}):Play()
					CASE_RUNTIME.TweenService:Create(slot.Icon, TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
						ImageTransparency = 1,
					}):Play()
					CASE_RUNTIME.TweenService:Create(slot.GlowFar, TweenInfo.new(0.3), { BackgroundTransparency = 1 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.GlowNear, TweenInfo.new(0.3), { BackgroundTransparency = 1 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.UnderGlow, TweenInfo.new(0.3), { BackgroundTransparency = 1 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.InnerLight, TweenInfo.new(0.3), { BackgroundTransparency = 1 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.Shadow, TweenInfo.new(0.3), { BackgroundTransparency = 1 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.Label, TweenInfo.new(0.24), { TextTransparency = 1 }):Play()
				end
			end
			for _, strip in ipairs(vignetteStrips) do
				CASE_RUNTIME.TweenService:Create(strip, TweenInfo.new(0.3), { BackgroundTransparency = 1 }):Play()
			end
		end)
	end

	return {
		Reveal = dropWonReveal,
		Show = showDropWonModal,
		Hide = hideDropWonModalImpl,
		ScheduleHide = scheduleHideDropWon,
	}
end)()

-- =========================================================================
-- ОКНО 3: ИНВЕНТАРЬ И АВТОПРОДАЖА
-- =========================================================================
CASE_RUNTIME.invModal = Instance.new("Frame")
CASE_RUNTIME.invModal.Name = "InventoryModal"
CASE_RUNTIME.invModal.AnchorPoint = Vector2.new(0.5, 0.5)
CASE_RUNTIME.invModal.Size = UDim2.new(0, 600, 0, 490)
CASE_RUNTIME.invModal.Position = UDim2.new(0.5, 0, 0.5, 0)
CASE_RUNTIME.invModal.BackgroundColor3 = CASE_RUNTIME.THEME.BgDeep
CASE_RUNTIME.invModal.BackgroundTransparency = CASE_RUNTIME.THEME.GlassPanel
CASE_RUNTIME.invModal.BorderSizePixel = 0
CASE_RUNTIME.invModal.Visible = false
CASE_RUNTIME.invModal.ZIndex = 35
CASE_RUNTIME.invModal.Parent = CASE_RUNTIME.screenGui
CASE_RUNTIME.addCorner(CASE_RUNTIME.invModal, 16)
CASE_RUNTIME.addStroke(CASE_RUNTIME.invModal, CASE_RUNTIME.THEME.Cyan, 2, 0.15)
CASE_RUNTIME.addGradient(CASE_RUNTIME.invModal, Color3.fromRGB(22, 26, 38), Color3.fromRGB(13, 16, 24), 90)
-- [FIX 9] ────────────────────────────────────────────────────────────────
--  ВЕРХНЯЯ ШАПКА ИНВЕНТАРЯ
--  Имя «Header» специально из списка HEADER_NAMES в UITheme: аппликатор
--  темы увидит свою шапку и не будет строить вторую полосу поверх неё.
-- ────────────────────────────────────────────────────────────────────────
CASE_RUNTIME.invHeaderHeight = 50
CASE_RUNTIME.invModal.ClipsDescendants = true

CASE_RUNTIME.invHeader = Instance.new("Frame")
CASE_RUNTIME.invHeader.Name = "Header"
CASE_RUNTIME.invHeader.AnchorPoint = Vector2.new(0, 0)
CASE_RUNTIME.invHeader.Position = UDim2.new(0, 0, 0, 0)
CASE_RUNTIME.invHeader.Size = UDim2.new(1, 0, 0, CASE_RUNTIME.invHeaderHeight)
CASE_RUNTIME.invHeader.BackgroundColor3 = Color3.fromRGB(12, 130, 108)
CASE_RUNTIME.invHeader.BorderSizePixel = 0
CASE_RUNTIME.invHeader.ZIndex = 36
-- радиус 16 = радиусу окна: верхние углы шапки совпадают с углами окна
CASE_RUNTIME.invHeader:SetAttribute("UIThemeHeaderCorner", 16)
CASE_RUNTIME.invHeader.Parent = CASE_RUNTIME.invModal
CASE_RUNTIME.addCorner(CASE_RUNTIME.invHeader, 16)
CASE_RUNTIME.addGradient(CASE_RUNTIME.invHeader, Color3.fromRGB(12, 130, 108), Color3.fromRGB(86, 226, 188), 90)

-- Низ шапки делаем прямоугольным, чтобы по краям окна не было выреза.
-- Цвета = тот же градиент на отрезке 60%…100% (сшивка без шва).
local invHeaderFill = Instance.new("Frame")
invHeaderFill.Name = "HeaderBottomFill"
invHeaderFill.Position = UDim2.new(0, 0, 1, -20)
invHeaderFill.Size = UDim2.new(1, 0, 0, 20)
invHeaderFill.BackgroundColor3 = Color3.fromRGB(56, 188, 156)
invHeaderFill.BorderSizePixel = 0
invHeaderFill.Active = false
invHeaderFill.Selectable = false
invHeaderFill.ZIndex = 36
invHeaderFill.Parent = CASE_RUNTIME.invHeader
CASE_RUNTIME.addGradient(invHeaderFill, Color3.fromRGB(56, 188, 156), Color3.fromRGB(86, 226, 188), 90)

-- Диагональные глянцевые полосы.
local invSheen = Instance.new("Frame")
invSheen.Name = "HeaderSheen"
invSheen.Position = UDim2.new(0, 0, 0, 0)
invSheen.Size = UDim2.new(1, 0, 1, 0)
invSheen.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
invSheen.BorderSizePixel = 0
invSheen.Active = false
invSheen.Selectable = false
invSheen.ZIndex = 37
invSheen.Parent = CASE_RUNTIME.invHeader
local invSheenGrad = Instance.new("UIGradient")
invSheenGrad.Name = "HeaderSheenGradient"
invSheenGrad.Rotation = 20
invSheenGrad.Transparency = NumberSequence.new({
	NumberSequenceKeypoint.new(0.00, 1.00),
	NumberSequenceKeypoint.new(0.10, 0.86),
	NumberSequenceKeypoint.new(0.20, 1.00),
	NumberSequenceKeypoint.new(0.34, 0.90),
	NumberSequenceKeypoint.new(0.48, 1.00),
	NumberSequenceKeypoint.new(0.62, 0.86),
	NumberSequenceKeypoint.new(0.76, 1.00),
	NumberSequenceKeypoint.new(0.90, 0.90),
	NumberSequenceKeypoint.new(1.00, 1.00),
})
invSheenGrad.Parent = invSheen

-- Иконка рюкзака
CASE_RUNTIME.invHeaderIcon = Instance.new("TextLabel")
CASE_RUNTIME.invHeaderIcon.Name = "HeaderIcon"
CASE_RUNTIME.invHeaderIcon.Position = UDim2.new(0, 14, 0, 8)
CASE_RUNTIME.invHeaderIcon.Size = UDim2.new(0, 34, 0, 34)
CASE_RUNTIME.invHeaderIcon.BackgroundTransparency = 1
CASE_RUNTIME.invHeaderIcon.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.invHeaderIcon.TextSize = 20
CASE_RUNTIME.invHeaderIcon.Text = "🎒"
CASE_RUNTIME.invHeaderIcon.TextColor3 = CASE_RUNTIME.THEME.TextMain
CASE_RUNTIME.invHeaderIcon.ZIndex = 39
CASE_RUNTIME.invHeaderIcon.Parent = CASE_RUNTIME.invHeader


CASE_RUNTIME.invTitle = Instance.new("TextLabel")
-- [FIX 9] заголовок переехал внутрь шапки (x = 54 — сразу после иконки)
-- [SORT] заголовок-счётчик стал уже: справа от него живёт кнопка сортировки
CASE_RUNTIME.invTitle.Size = UDim2.new(0, 172, 0, 34)
CASE_RUNTIME.invTitle.Position = UDim2.new(0, 54, 0, 8)
CASE_RUNTIME.invTitle.BackgroundTransparency = 1
CASE_RUNTIME.invTitle.Font = CASE_RUNTIME.FONT_BLACK
CASE_RUNTIME.invTitle.TextSize = 20
CASE_RUNTIME.invTitle.TextXAlignment = Enum.TextXAlignment.Left
CASE_RUNTIME.invTitle.TextColor3 = CASE_RUNTIME.THEME.TextMain
-- [FIX 9] иконка теперь отдельным элементом шапки, в тексте её нет
CASE_RUNTIME.invTitle.Text = "ИНВЕНТАРЬ"
CASE_RUNTIME.invTitle.ZIndex = 39
CASE_RUNTIME.addTextStroke(CASE_RUNTIME.invTitle, 1.6, Color3.fromRGB(6, 60, 48))
CASE_RUNTIME.invTitle.Parent = CASE_RUNTIME.invHeader

CASE_RUNTIME.sellAllBtn = Instance.new("TextButton")
CASE_RUNTIME.sellAllBtn.Size = UDim2.new(0, 138, 0, 34)
-- [FIX 9] кнопка внутри шапки; фон белый — его красит градиент ниже
CASE_RUNTIME.sellAllBtn.Position = UDim2.new(1, -194, 0, 8)
CASE_RUNTIME.sellAllBtn.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
CASE_RUNTIME.sellAllBtn.BorderSizePixel = 0
CASE_RUNTIME.sellAllBtn.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.sellAllBtn.TextSize = 13
CASE_RUNTIME.sellAllBtn.TextColor3 = Color3.fromRGB(78, 44, 8)
CASE_RUNTIME.sellAllBtn.Text = "ПРОДАТЬ ВСЁ"
CASE_RUNTIME.sellAllBtn.ZIndex = 39
CASE_RUNTIME.sellAllBtn.Parent = CASE_RUNTIME.invHeader
CASE_RUNTIME.addCorner(CASE_RUNTIME.sellAllBtn, 8)
-- [FIX 9] золотисто-оранжевый градиент + рамка и подсветка при наведении
CASE_RUNTIME.addGradient(CASE_RUNTIME.sellAllBtn, Color3.fromRGB(255, 214, 120), Color3.fromRGB(255, 150, 40), 90)
local sellAllStroke = CASE_RUNTIME.addStroke(CASE_RUNTIME.sellAllBtn, Color3.fromRGB(255, 240, 196), 1.4, 0.25)
CASE_RUNTIME.bindHover(CASE_RUNTIME.sellAllBtn, Color3.fromRGB(255, 255, 255), Color3.fromRGB(255, 238, 208))
CASE_RUNTIME.sellAllBtn.MouseEnter:Connect(function()
	CASE_RUNTIME.TweenService:Create(sellAllStroke, TweenInfo.new(0.14), { Transparency = 0.02 }):Play()
end)
CASE_RUNTIME.sellAllBtn.MouseLeave:Connect(function()
	CASE_RUNTIME.TweenService:Create(sellAllStroke, TweenInfo.new(0.14), { Transparency = 0.25 }):Play()
end)

CASE_RUNTIME.closeInvBtn = Instance.new("TextButton")
CASE_RUNTIME.closeInvBtn.Size = UDim2.new(0, 34, 0, 34)
CASE_RUNTIME.closeInvBtn.Position = UDim2.new(1, -48, 0, 8)
CASE_RUNTIME.closeInvBtn.BackgroundColor3 = CASE_RUNTIME.THEME.Red
CASE_RUNTIME.closeInvBtn.BorderSizePixel = 0
CASE_RUNTIME.closeInvBtn.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.closeInvBtn.TextSize = 17
CASE_RUNTIME.closeInvBtn.TextColor3 = CASE_RUNTIME.THEME.TextMain
CASE_RUNTIME.closeInvBtn.Text = "X"
CASE_RUNTIME.closeInvBtn.ZIndex = 39
CASE_RUNTIME.closeInvBtn.Parent = CASE_RUNTIME.invHeader
CASE_RUNTIME.addCorner(CASE_RUNTIME.closeInvBtn, 8)
CASE_RUNTIME.bindHover(CASE_RUNTIME.closeInvBtn, CASE_RUNTIME.THEME.Red, Color3.fromRGB(235, 78, 84))

CASE_RUNTIME.autoSellBar = Instance.new("Frame")
CASE_RUNTIME.autoSellBar.Name = "AutoSellBar"
CASE_RUNTIME.autoSellBar.Size = UDim2.new(1, -32, 0, 76)
-- [FIX 9] 56 → 62: 12 px ниже шапки
CASE_RUNTIME.autoSellBar.Position = UDim2.new(0, 16, 0, 62)
CASE_RUNTIME.autoSellBar.BackgroundColor3 = CASE_RUNTIME.THEME.BgCard
CASE_RUNTIME.autoSellBar.BorderSizePixel = 0
CASE_RUNTIME.autoSellBar.ZIndex = 36
CASE_RUNTIME.autoSellBar.Parent = CASE_RUNTIME.invModal
CASE_RUNTIME.addCorner(CASE_RUNTIME.autoSellBar, 11)
CASE_RUNTIME.asStroke = CASE_RUNTIME.addStroke(CASE_RUNTIME.autoSellBar, CASE_RUNTIME.THEME.BorderSoft, 1.3, 0.2)

CASE_RUNTIME.autoSellStatusLbl = Instance.new("TextLabel")
CASE_RUNTIME.autoSellStatusLbl.Size = UDim2.new(1, -20, 0, 20)
CASE_RUNTIME.autoSellStatusLbl.Position = UDim2.new(0, 10, 0, 6)
CASE_RUNTIME.autoSellStatusLbl.BackgroundTransparency = 1
CASE_RUNTIME.autoSellStatusLbl.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.autoSellStatusLbl.TextSize = 12
CASE_RUNTIME.autoSellStatusLbl.TextTruncate = Enum.TextTruncate.AtEnd
CASE_RUNTIME.autoSellStatusLbl.TextXAlignment = Enum.TextXAlignment.Left
CASE_RUNTIME.autoSellStatusLbl.TextColor3 = CASE_RUNTIME.THEME.Cyan
CASE_RUNTIME.autoSellStatusLbl.Text = "Автопродажа хлама: ВЫКЛЮЧЕНА"
CASE_RUNTIME.autoSellStatusLbl.ZIndex = 37
CASE_RUNTIME.autoSellStatusLbl.Parent = CASE_RUNTIME.autoSellBar

CASE_RUNTIME.autoSellInput = Instance.new("TextBox")
CASE_RUNTIME.autoSellInput.Size = UDim2.new(0, 136, 0, 32)
CASE_RUNTIME.autoSellInput.Position = UDim2.new(0, 10, 0, 34)
CASE_RUNTIME.autoSellInput.BackgroundColor3 = CASE_RUNTIME.THEME.BgInput
CASE_RUNTIME.autoSellInput.BorderSizePixel = 0
CASE_RUNTIME.autoSellInput.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.autoSellInput.TextSize = 13
CASE_RUNTIME.autoSellInput.PlaceholderText = "Порог цены ($)"
CASE_RUNTIME.autoSellInput.PlaceholderColor3 = CASE_RUNTIME.THEME.TextMuted
CASE_RUNTIME.autoSellInput.TextColor3 = CASE_RUNTIME.THEME.TextMain
CASE_RUNTIME.autoSellInput.Text = ""
CASE_RUNTIME.autoSellInput.ClearTextOnFocus = false
CASE_RUNTIME.autoSellInput.ZIndex = 37
CASE_RUNTIME.autoSellInput.Parent = CASE_RUNTIME.autoSellBar
CASE_RUNTIME.addCorner(CASE_RUNTIME.autoSellInput, 8)
CASE_RUNTIME.addStroke(CASE_RUNTIME.autoSellInput, CASE_RUNTIME.THEME.BorderSoft, 1, 0.3)

CASE_RUNTIME.applyAutoSellBtn = Instance.new("TextButton")
CASE_RUNTIME.applyAutoSellBtn.Size = UDim2.new(0, 102, 0, 32)
CASE_RUNTIME.applyAutoSellBtn.Position = UDim2.new(0, 152, 0, 34)
CASE_RUNTIME.applyAutoSellBtn.BackgroundColor3 = CASE_RUNTIME.THEME.Green
CASE_RUNTIME.applyAutoSellBtn.BorderSizePixel = 0
CASE_RUNTIME.applyAutoSellBtn.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.applyAutoSellBtn.TextSize = 12
CASE_RUNTIME.applyAutoSellBtn.TextColor3 = CASE_RUNTIME.THEME.TextMain
CASE_RUNTIME.applyAutoSellBtn.Text = "ВКЛЮЧИТЬ"
CASE_RUNTIME.applyAutoSellBtn.ZIndex = 37
CASE_RUNTIME.applyAutoSellBtn.Parent = CASE_RUNTIME.autoSellBar
CASE_RUNTIME.addCorner(CASE_RUNTIME.applyAutoSellBtn, 8)

CASE_RUNTIME.disableAutoSellBtn = Instance.new("TextButton")
CASE_RUNTIME.disableAutoSellBtn.Size = UDim2.new(0, 68, 0, 32)
CASE_RUNTIME.disableAutoSellBtn.Position = UDim2.new(0, 260, 0, 34)
CASE_RUNTIME.disableAutoSellBtn.BackgroundColor3 = CASE_RUNTIME.THEME.Red
CASE_RUNTIME.disableAutoSellBtn.BorderSizePixel = 0
CASE_RUNTIME.disableAutoSellBtn.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.disableAutoSellBtn.TextSize = 12
CASE_RUNTIME.disableAutoSellBtn.TextColor3 = CASE_RUNTIME.THEME.TextMain
CASE_RUNTIME.disableAutoSellBtn.Text = "ВЫКЛ"
CASE_RUNTIME.disableAutoSellBtn.ZIndex = 37
CASE_RUNTIME.disableAutoSellBtn.Parent = CASE_RUNTIME.autoSellBar
CASE_RUNTIME.addCorner(CASE_RUNTIME.disableAutoSellBtn, 8)

CASE_RUNTIME.presets = {
	{ Label = "≤100$", Val = 100 },
	{ Label = "≤1K$", Val = 1000 },
	{ Label = "≤10K$", Val = 10000 },
}
for i, p in ipairs(CASE_RUNTIME.presets) do
	local pBtn = Instance.new("TextButton")
	pBtn.Size = UDim2.new(0, 68, 0, 32)
	pBtn.Position = UDim2.new(0, 338 + (i - 1) * 74, 0, 34)
	pBtn.BackgroundColor3 = CASE_RUNTIME.THEME.BgInput
	pBtn.BorderSizePixel = 0
	pBtn.Font = CASE_RUNTIME.FONT_BOLD
	pBtn.TextSize = 11
	pBtn.TextColor3 = CASE_RUNTIME.THEME.TextMain
	pBtn.Text = p.Label
	pBtn.ZIndex = 37
	pBtn.Parent = CASE_RUNTIME.autoSellBar
	CASE_RUNTIME.addCorner(pBtn, 8)
	CASE_RUNTIME.bindHover(pBtn, CASE_RUNTIME.THEME.BgInput, Color3.fromRGB(45, 53, 75))
	pBtn.MouseButton1Click:Connect(function()
		CASE_RUNTIME.autoSellInput.Text = tostring(p.Val)
		CASE_RUNTIME.InventoryEvent:FireServer("SetAutoSell", p.Val)
	end)
end

function CASE_RUNTIME.refreshAutoSellUI()
	local limit = math.max(0, math.floor(tonumber(CASE_RUNTIME.player:GetAttribute("AutoSellMaxPrice")) or 0))
	if limit > 0 then
		CASE_RUNTIME.autoSellStatusLbl.Text = "♻️ Автопродажа ВКЛ: всё ≤ $" .. CASE_RUNTIME.formatCompactMoney(limit) .. " продаётся сразу"
		CASE_RUNTIME.autoSellStatusLbl.TextColor3 = Color3.fromRGB(115, 255, 165)
		CASE_RUNTIME.asStroke.Color = CASE_RUNTIME.THEME.Green
		if CASE_RUNTIME.autoSellInput.Text == "" then
			CASE_RUNTIME.autoSellInput.Text = tostring(limit)
		end
	else
		CASE_RUNTIME.autoSellStatusLbl.Text = "Автопродажа хлама: ВЫКЛЮЧЕНА (все скины идут в инвентарь)"
		CASE_RUNTIME.autoSellStatusLbl.TextColor3 = CASE_RUNTIME.THEME.TextMuted
		CASE_RUNTIME.asStroke.Color = CASE_RUNTIME.THEME.BorderSoft
	end
end

CASE_RUNTIME.player:GetAttributeChangedSignal("AutoSellMaxPrice"):Connect(CASE_RUNTIME.refreshAutoSellUI)
CASE_RUNTIME.refreshAutoSellUI()

CASE_RUNTIME.applyAutoSellBtn.MouseButton1Click:Connect(function()
	local val = math.floor(tonumber(CASE_RUNTIME.autoSellInput.Text) or 0)
	if val <= 0 then
		CASE_RUNTIME.autoSellStatusLbl.Text = "Введи сумму больше 0$!"
		CASE_RUNTIME.autoSellStatusLbl.TextColor3 = Color3.fromRGB(255, 110, 110)
		return
	end
	CASE_RUNTIME.InventoryEvent:FireServer("SetAutoSell", val)
end)

CASE_RUNTIME.disableAutoSellBtn.MouseButton1Click:Connect(function()
	CASE_RUNTIME.autoSellInput.Text = ""
	CASE_RUNTIME.InventoryEvent:FireServer("SetAutoSell", 0)
end)

-- =========================================================================
-- [SORT] СОРТИРОВКА ИНВЕНТАРЯ (одна крупная кнопка-переключатель)
--  Вместо выпадающего списка — одна большая кнопка: каждое нажатие включает
--  следующий режим по кругу и сразу перерисовывает список. Режим хранится в
--  CASE_RUNTIME.invSortMode, поэтому не сбрасывается ни при закрытии/открытии
--  окна, ни при синхронизации инвентаря с сервером.
--  Сам массив currentInventory НЕ переставляется (сортируется копия),
--  поэтому продажа, детали и авто-продажа работают как раньше.
-- =========================================================================
CASE_RUNTIME.RarityRank = {
	["Ширпотреб"] = 1,
	["Армейское"] = 2,
	["Армейское качество"] = 2,
	["Запрещённое"] = 3,
	["Запрещенное"] = 3,
	["Засекреченное"] = 4,
	["Тайное"] = 5,
	["Редкий предмет"] = 6,
	["Нож"] = 6,
	["Перчатки"] = 6,
	["Нож/Перчатки"] = 6,
	["Нож/перчатки"] = 6,
	["Ножи/перчатки"] = 6,
}

-- Режимы по кругу. Пункта «как пришло» нет: порядок всегда осмысленный.
CASE_RUNTIME.InvSortModes = {
	{ Id = "rarity_desc", Label = "РЕДКОСТЬ ↓ ТОП", Hint = "от топовых к базовым" },
	{ Id = "price_desc", Label = "ЦЕНА ↓ ДОРОГИЕ", Hint = "от дорогих к дешёвым" },
	{ Id = "rarity_asc", Label = "РЕДКОСТЬ ↑ БАЗА", Hint = "от базовых к топовым" },
	{ Id = "price_asc", Label = "ЦЕНА ↑ ДЕШЁВЫЕ", Hint = "от дешёвых к дорогим" },
	{ Id = "mutation_first", Label = "СНАЧАЛА С МУТАЦИЕЙ", Hint = "мутированные сверху" },
	{ Id = "name_asc", Label = "ПО НАЗВАНИЮ А→Я", Hint = "по алфавиту" },
}

-- Базовый режим — редкость от топа: сразу видно самое ценное.
CASE_RUNTIME.invSortMode = CASE_RUNTIME.invSortMode or "rarity_desc"
if CASE_RUNTIME.invSortMode == "default" then
	-- старый режим «как пришло» больше не существует
	CASE_RUNTIME.invSortMode = "rarity_desc"
end

-- Возвращает индекс текущего режима в списке (1..N)
function CASE_RUNTIME.getSortModeIndex(modeId)
	for index, mode in ipairs(CASE_RUNTIME.InvSortModes) do
		if mode.Id == modeId then
			return index
		end
	end
	return 1
end

function CASE_RUNTIME.getSortModeLabel(modeId)
	local mode = CASE_RUNTIME.InvSortModes[CASE_RUNTIME.getSortModeIndex(modeId)]
	return mode and mode.Label or CASE_RUNTIME.InvSortModes[1].Label
end

function CASE_RUNTIME.getSortModeHint(modeId)
	local mode = CASE_RUNTIME.InvSortModes[CASE_RUNTIME.getSortModeIndex(modeId)]
	return mode and mode.Hint or ""
end

-- Следующий режим по кругу (после последнего — снова первый)
function CASE_RUNTIME.nextSortMode(modeId)
	local index = CASE_RUNTIME.getSortModeIndex(modeId or CASE_RUNTIME.invSortMode)
	local nextIndex = (index % #CASE_RUNTIME.InvSortModes) + 1
	return CASE_RUNTIME.InvSortModes[nextIndex].Id
end

local function invItemPrice(item)
	return tonumber(item.Price) or tonumber(item.BasePrice) or 0
end

local function invItemRarityRank(item)
	return CASE_RUNTIME.RarityRank[tostring(item.Rarity or "")] or 0
end

local function invItemHasMutation(item)
	local mutation = CASE_RUNTIME.getMutation(item)
	return mutation ~= nil
end

local function invItemName(item)
	return string.lower(tostring(item.Name or ""))
end

-- Возвращает НОВЫЙ массив: копия без дублей по Uid, отсортированная по режиму.
function CASE_RUNTIME.sortInventoryItems(items)
	local mode = CASE_RUNTIME.invSortMode or "rarity_desc"
	local list = {}
	local seen = {}
	for _, item in ipairs(items or {}) do
		if typeof(item) == "table" and item.Uid ~= nil then
			local uid = tostring(item.Uid)
			if not seen[uid] then
				seen[uid] = true
				table.insert(list, item)
			end
		end
	end

	table.sort(list, function(a, b)
		local priceA, priceB = invItemPrice(a), invItemPrice(b)
		if mode == "price_desc" then
			if priceA ~= priceB then return priceA > priceB end
		elseif mode == "price_asc" then
			if priceA ~= priceB then return priceA < priceB end
		elseif mode == "rarity_asc" then
			local rankA, rankB = invItemRarityRank(a), invItemRarityRank(b)
			if rankA ~= rankB then return rankA < rankB end
			if priceA ~= priceB then return priceA > priceB end
		elseif mode == "mutation_first" then
			local mutA, mutB = invItemHasMutation(a), invItemHasMutation(b)
			if mutA ~= mutB then return mutA end
			if priceA ~= priceB then return priceA > priceB end
		elseif mode == "name_asc" then
			local nameA, nameB = invItemName(a), invItemName(b)
			if nameA ~= nameB then return nameA < nameB end
			if priceA ~= priceB then return priceA > priceB end
		else
			-- rarity_desc (базовый режим) и любое неизвестное значение
			local rankA, rankB = invItemRarityRank(a), invItemRarityRank(b)
			if rankA ~= rankB then return rankA > rankB end
			if priceA ~= priceB then return priceA > priceB end
		end
		-- стабильный «хвост»: по имени, чтобы порядок не скакал
		local nameA, nameB = invItemName(a), invItemName(b)
		if nameA ~= nameB then return nameA < nameB end
		return tostring(a.Uid) < tostring(b.Uid)
	end)
	return list
end

-- ── кнопка сортировки в ШАПКЕ окна (рядом со счётчиком) ────────────────
-- Широкая и удобная, но не на всю шапку: 168×34, между заголовком
-- «ИНВЕНТАРЬ (N)» и кнопкой «ПРОДАТЬ ВСЁ». Клик — следующий режим по кругу.
CASE_RUNTIME.invSortBtn = Instance.new("TextButton")
CASE_RUNTIME.invSortBtn.Name = "SortButton"
CASE_RUNTIME.invSortBtn.Size = UDim2.new(0, 168, 0, 34)
CASE_RUNTIME.invSortBtn.Position = UDim2.new(0, 232, 0, 8)
CASE_RUNTIME.invSortBtn.BackgroundColor3 = Color3.fromRGB(12, 20, 30)
CASE_RUNTIME.invSortBtn.BackgroundTransparency = 0.12
CASE_RUNTIME.invSortBtn.BorderSizePixel = 0
CASE_RUNTIME.invSortBtn.AutoButtonColor = false
CASE_RUNTIME.invSortBtn.Font = CASE_RUNTIME.FONT_BLACK
CASE_RUNTIME.invSortBtn.TextSize = 12
CASE_RUNTIME.invSortBtn.TextColor3 = CASE_RUNTIME.THEME.TextMain
CASE_RUNTIME.invSortBtn.Text = ""
CASE_RUNTIME.invSortBtn.ZIndex = 39
CASE_RUNTIME.invSortBtn.Parent = CASE_RUNTIME.invHeader
CASE_RUNTIME.addCorner(CASE_RUNTIME.invSortBtn, 9)
local invSortBtnStroke = CASE_RUNTIME.addStroke(CASE_RUNTIME.invSortBtn, CASE_RUNTIME.THEME.Cyan, 1.5, 0.25)

-- Обновляет надпись на кнопке под текущий режим: «РЕДКОСТЬ ↓ ТОП · 1/6 ⟳»
function CASE_RUNTIME.refreshSortButton()
	local modeId = CASE_RUNTIME.invSortMode or "rarity_desc"
	if CASE_RUNTIME.invSortBtn then
		CASE_RUNTIME.invSortBtn.Text = string.format(
			"%s · %d/%d ⟳",
			CASE_RUNTIME.getSortModeLabel(modeId),
			CASE_RUNTIME.getSortModeIndex(modeId),
			#CASE_RUNTIME.InvSortModes
		)
	end
end

-- Один клик = следующий режим по кругу + мгновенная перерисовка сетки
CASE_RUNTIME.invSortBtn.MouseButton1Click:Connect(function()
	CASE_RUNTIME.invSortMode = CASE_RUNTIME.nextSortMode(CASE_RUNTIME.invSortMode)
	CASE_RUNTIME.refreshSortButton()
	CASE_RUNTIME.rebuildInventoryList()
end)

CASE_RUNTIME.invSortBtn.MouseEnter:Connect(function()
	CASE_RUNTIME.invSortBtn.BackgroundColor3 = Color3.fromRGB(20, 34, 48)
	invSortBtnStroke.Transparency = 0
end)

CASE_RUNTIME.invSortBtn.MouseLeave:Connect(function()
	CASE_RUNTIME.invSortBtn.BackgroundColor3 = Color3.fromRGB(12, 20, 30)
	invSortBtnStroke.Transparency = 0.25
end)

CASE_RUNTIME.refreshSortButton()

-- [SORT] END

CASE_RUNTIME.invContainer = Instance.new("ScrollingFrame")
-- [FIX 9] высота пересчитана: 490 − 148 (y) − 12 (нижнее поле) = 330
-- [GRID] кнопка сортировки переехала в шапку → список снова начинается сразу
-- под блоком автопродажи (148) и занимает всю оставшуюся высоту окна
CASE_RUNTIME.invContainer.Size = UDim2.new(1, -32, 1, -160)
CASE_RUNTIME.invContainer.Position = UDim2.new(0, 16, 0, 148)
CASE_RUNTIME.invContainer.BackgroundTransparency = 1
CASE_RUNTIME.invContainer.ScrollBarThickness = 5
CASE_RUNTIME.invContainer.ScrollBarImageColor3 = CASE_RUNTIME.THEME.Border
CASE_RUNTIME.invContainer.ZIndex = 36
CASE_RUNTIME.invContainer.Parent = CASE_RUNTIME.invModal

-- [GRID4] СЕТКА: ровно 4 карточки в ряд, дальше перенос строк вниз.
-- Ширина окна 600, контейнер = 600 − 32 = 568 px (минус ~5 px полоса прокрутки).
-- Ячейка 132 px × 4 + 8 px отступа × 3 = 552 px — влезает с запасом,
-- пятая карточка уже не помещается (FillDirectionMaxCells = 4 это фиксирует).
-- Четыре колонки вместо пяти дали место под крупный скин: иконка 120 × 84.
CASE_RUNTIME.INV_CELL_W = 132
CASE_RUNTIME.INV_CELL_H = 164
CASE_RUNTIME.INV_CELL_PAD = 8
CASE_RUNTIME.INV_COLUMNS = 4

-- [CARD] Вертикальная раскладка карточки, все размеры в одном месте:
-- иконка → название → «редкость • износ • мутация» → кнопка продажи.
-- Блоки идут строго друг под другом с зазором 2-5 px, поэтому текст
-- не наезжает на кнопку и не выходит за границы карточки.
CASE_RUNTIME.INV_CARD_PAD = 6 -- боковые поля карточки (и отступ снизу)
CASE_RUNTIME.INV_ICON_W = 120 -- [GRID4] скин крупно: 120 × 84 на карточке 132
CASE_RUNTIME.INV_ICON_H = 84
CASE_RUNTIME.INV_ICON_Y = 6 -- 6..90
CASE_RUNTIME.INV_NAME_Y = 92 -- 92..118: две строки, TextScaled 9-11
CASE_RUNTIME.INV_NAME_H = 26
CASE_RUNTIME.INV_SUB_Y = 119 -- 119..132: одна строка, TextScaled 7-9
CASE_RUNTIME.INV_SUB_H = 13
CASE_RUNTIME.INV_BTN_Y = 138 -- 138..158: кнопка «ПРОДАТЬ <цена>»
CASE_RUNTIME.INV_BTN_H = 20

CASE_RUNTIME.invContainer.AutomaticCanvasSize = Enum.AutomaticSize.Y
CASE_RUNTIME.invContainer.CanvasSize = UDim2.new(0, 0, 0, 0)
CASE_RUNTIME.invContainer.ScrollingDirection = Enum.ScrollingDirection.Y

CASE_RUNTIME.invGridLayout = Instance.new("UIGridLayout")
CASE_RUNTIME.invGridLayout.Name = "InventoryGrid"
CASE_RUNTIME.invGridLayout.CellSize = UDim2.new(0, CASE_RUNTIME.INV_CELL_W, 0, CASE_RUNTIME.INV_CELL_H)
CASE_RUNTIME.invGridLayout.CellPadding = UDim2.new(0, CASE_RUNTIME.INV_CELL_PAD, 0, CASE_RUNTIME.INV_CELL_PAD)
CASE_RUNTIME.invGridLayout.FillDirection = Enum.FillDirection.Horizontal
CASE_RUNTIME.invGridLayout.FillDirectionMaxCells = CASE_RUNTIME.INV_COLUMNS
CASE_RUNTIME.invGridLayout.SortOrder = Enum.SortOrder.LayoutOrder
CASE_RUNTIME.invGridLayout.StartCorner = Enum.StartCorner.TopLeft
CASE_RUNTIME.invGridLayout.Parent = CASE_RUNTIME.invContainer

CASE_RUNTIME.emptyInvLabel = Instance.new("TextLabel")
CASE_RUNTIME.emptyInvLabel.Size = UDim2.new(1, 0, 0, 120)
CASE_RUNTIME.emptyInvLabel.BackgroundTransparency = 1
CASE_RUNTIME.emptyInvLabel.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.emptyInvLabel.TextSize = 15
CASE_RUNTIME.emptyInvLabel.TextColor3 = CASE_RUNTIME.THEME.TextMuted
CASE_RUNTIME.emptyInvLabel.Text = "Инвентарь пока пуст — открой кейс, чтобы выбить первый скин!"
CASE_RUNTIME.emptyInvLabel.Visible = false
CASE_RUNTIME.emptyInvLabel.ZIndex = 37
-- [GRID] подпись живёт поверх сетки, а не внутри контейнера (иначе UIGridLayout
-- превратил бы её в ячейку 104×132)
CASE_RUNTIME.emptyInvLabel.Position = UDim2.new(0, 16, 0, 148)
CASE_RUNTIME.emptyInvLabel.Size = UDim2.new(1, -32, 0, 120)
CASE_RUNTIME.emptyInvLabel.Parent = CASE_RUNTIME.invModal

-- =========================================================================
-- ЕДИНЫЙ МЕНЕДЖЕР ОКОН (С ПОДДЕРЖКОЙ СВОРАЧИВАНИЯ КЕЙСА ПРИ КРУТКЕ)
-- =========================================================================
CASE_RUNTIME.adminPanelRef = nil
CASE_RUNTIME.adminButtonRef = nil

-- [FIX 11] Плашка «ДО СЛЕДУЮЩЕГО СОБЫТИЯ…» живёт в отдельном ScreenGui
-- (LiveEngagementGui, DisplayOrder 35), поэтому рисуется ПОВЕРХ любого нашего
-- окна и наезжает на шапку каталога. Пока открыто окно кейсов — мягко её гасим
-- и возвращаем обратно, когда окно закрыли. Объект не удаляем и не переименовываем.
function CASE_RUNTIME.setLiveEventBannerSuppressed(suppressed)
	local pg = CASE_RUNTIME.player:FindFirstChild("PlayerGui")
	local liveGui = pg and pg:FindFirstChild("LiveEngagementGui")
	local banner = liveGui and liveGui:FindFirstChild("LiveEventBanner")
	if not (banner and banner:IsA("GuiObject")) then
		return
	end
	-- [FIX 16] Плашка события больше НЕ скрывается при открытии окон.
	-- HUD остаётся на экране позади окна: наш ScreenGui теперь выше
	-- LiveEngagementGui (40 > 35), поэтому баннер физически не может наехать
	-- на шапку окна — он всегда за ним. Если его раньше спрятали — вернём.
	if CASE_RUNTIME.liveBannerWasVisible then
		CASE_RUNTIME.liveBannerWasVisible = false
		banner.Visible = true
	end
end

--[[ [FIX 13 → 16] Раньше фоновый HUD наплывал сверху; в батче 13 его на время
	окна прятали. Теперь он не прячется, а просто уходит за окно по DisplayOrder
	(см. блок [FIX 16] в начале файла) — функция ниже оставлена только для
	совместимости и ничего не скрывает.

	Почему это вообще происходило: наш ScreenGui создаётся с DisplayOrder = 0,
	а соседние — выше: UnifiedRightMenuGui = 25 (правый столбец кнопок),
	LiveEngagementGui = 35 («КОНТРАКТЫ И ДЕНЬ» + баннер события),
	ZoneNotifications = 50, профиль = 120. Внутри одного ScreenGui сравнение идёт
	по ZIndex, но МЕЖДУ ScreenGui порядок задаёт DisplayOrder — и чужие панели
	оказывались поверх каталога.

	Тогда (батч 13) «фоновые» элементы гасили на время окна. В батче 16 это
	отменено: вместо скрытия мы просто подняли СВОЙ GUI до DisplayOrder 40,
	поэтому HUD и так оказывается за окном. Ничего не удаляем и не
	переименовываем, DisplayOrder чужих GUI не меняем — чтобы не сломать
	взаимный порядок аукциона (50), трейда (55), магазина (60), копилки (95). ]]
function CASE_RUNTIME.setBackgroundHudSuppressed(_suppressed)
	--[[ [FIX 16] Раньше здесь HUD прятался: правый столбец меню, «КОНТРАКТЫ И ДЕНЬ»
		и левый блок статов исчезали, пока открыто окно. Теперь наоборот —
		элементы главного экрана остаются на своих местах ПОЗАДИ окна.

		Функция ничего не скрывает: она только возвращает HUD в видимое
		состояние (на случай, если кто-то спрятал его старым путём), поэтому
		её безопасно вызывать с любым аргументом. ]]
	if CASE_RUNTIME.hudLeftCard then
		CASE_RUNTIME.hudLeftCard.Visible = true
	end

	local pg = CASE_RUNTIME.player:FindFirstChild("PlayerGui")
	if not pg then
		return
	end

	-- правый столбец кнопок: КЕЙСЫ / ИНВЕНТАРЬ / АУКЦИОН / МАГАЗИН / ОБМЕН
	local menuGui = pg:FindFirstChild("UnifiedRightMenuGui")
	local rail = menuGui and menuGui:FindFirstChild("ButtonsColumn", true)
	if rail and rail:IsA("GuiObject") then
		rail.Visible = true
	end

	-- кнопка «КОНТРАКТЫ И ДЕНЬ»
	local liveGui = pg:FindFirstChild("LiveEngagementGui")
	local contracts = liveGui and liveGui:FindFirstChild("ContractsButton", true)
	if contracts and contracts:IsA("GuiObject") then
		contracts.Visible = true
	end

	CASE_RUNTIME.hudMenuRailWasVisible = false
	CASE_RUNTIME.hudContractsWasVisible = false
end

function CASE_RUNTIME.syncModalState()
	local anyModalOpen = CASE_RUNTIME.casePanel.Visible
		or CASE_RUNTIME.selectorModal.Visible
		or CASE_RUNTIME.invModal.Visible
		or (CASE_RUNTIME.adminPanelRef ~= nil and CASE_RUNTIME.adminPanelRef.Visible)

	-- [FIX 16] Главный HUD НЕ скрывается при открытии окон.
	-- Затемнение (modalBackdrop, ZIndex 24) лежит выше HUD (ZIndex 12–15)
	-- и ниже окон кейса/инвентаря/каталога (ZIndex 30+): HUD видно,
	-- он приглушён и всегда позади окна. Кнопки HUD при этом не нажимаются
	-- сквозь окно — затемнение активно (Active = true) и ловит клики.
	CASE_RUNTIME.setBackgroundHudSuppressed(false) -- страховка: HUD точно на месте
	CASE_RUNTIME.modalBackdrop.Visible = anyModalOpen
	CASE_RUNTIME.navRail.Visible = true
	CASE_RUNTIME.bottomCenterBar.Visible = true
	if CASE_RUNTIME.adminButtonRef then
		CASE_RUNTIME.adminButtonRef.Visible = true
	end
	CASE_RUNTIME.syncBottomButtons()
	-- Мини-фид истории прячем ТОЛЬКО когда ушли в чужое окно (инвентарь,
	-- каталог, админка). Если открыт сам кейс или он свёрнут — фид нужен.
	if anyModalOpen and not (CASE_RUNTIME.casePanel.Visible or CASE_RUNTIME.isCaseMinimized) then
		CASE_RUNTIME.hideMiniDropFeed()
	end
end

-- Cross-GUI switch: inventory and auction must never remain stacked.
function CASE_RUNTIME.closeAuctionForCaseModal()
	local pg = CASE_RUNTIME.player:FindFirstChild("PlayerGui")
	local auctionGui = pg and pg:FindFirstChild("CaseAuctionGui")
	if not auctionGui then return end
	local router = auctionGui:FindFirstChild("AuctionModalRouter", true)
	if router and router:IsA("BindableEvent") then
		router:Fire("Close")
		return
	end
	for _, name in ipairs({"AuctionWindow", "AuctionBackdrop", "CreateListing", "AuctionDetailsOverlay", "AuctionItemDetails"}) do
		local obj = auctionGui:FindFirstChild(name, true)
		if obj and obj:IsA("GuiObject") then obj.Visible = false end
	end
	local openButton = auctionGui:FindFirstChild("AuctionSquareButton", true)
	if openButton and openButton:IsA("GuiObject") then openButton.Visible = true end
end

-- ═══════════════════════════════════════════════════════════════════════
--  ЕДИНОЕ ПРАВИЛО ОКОН
--  ┌─────────────────────────────────────────────────────────────────────┐
--  │ Любое открытие окна проходит ТОЛЬКО через openExclusiveModal          │
--  │ и всегда заканчивается вызовом applyModalVisibility().               │
--  │ Никакая другая строка кода не имеет права трогать .Visible у окон.   │
--  └─────────────────────────────────────────────────────────────────────┘
--  Свёрнутый режим (isCaseMinimized) — это НЕ «панель видна», а отдельное
--  состояние: панель скрыта, но внизу работает мини-лента + кнопка
--  «ОКНО КЕЙСА». Поэтому видимость считается по формуле:
--      casePanel.Visible = (target == casePanel) and not isCaseMinimized
-- ═══════════════════════════════════════════════════════════════════════
function CASE_RUNTIME.applyModalVisibility(target)
	CASE_RUNTIME.isCaseMinimized = (target == nil) and false or (CASE_RUNTIME.isCaseMinimized and target == CASE_RUNTIME.casePanel)

	CASE_RUNTIME.casePanel.Visible   = (target == CASE_RUNTIME.casePanel)   and not CASE_RUNTIME.isCaseMinimized
	CASE_RUNTIME.selectorModal.Visible = (target == CASE_RUNTIME.selectorModal)
	if CASE_RUNTIME.selectorShadow then
		CASE_RUNTIME.selectorShadow.Visible = (target == CASE_RUNTIME.selectorModal)
	end
	CASE_RUNTIME.invModal.Visible    = (target == CASE_RUNTIME.invModal)
	CASE_RUNTIME.skinDetailsOverlay.Visible = false
	if CASE_RUNTIME.adminPanelRef then
		CASE_RUNTIME.adminPanelRef.Visible = (target == CASE_RUNTIME.adminPanelRef)
	end
	CASE_RUNTIME.syncModalState()
end

function CASE_RUNTIME.closeAllModals()
	-- Игрок закрыл окно руками. Раньше здесь стоял `if isSpinning then return end`,
	-- из-за чего во время автопрокрута крестик инвентаря вообще не работал.
	-- Теперь закрываем всегда, а крутилку корректно гасим.
	--
	-- Осознанное закрытие = сброс автопрокрута. Память НЕ ставим, иначе
	-- после возврата в кейс крутилка включится против воли игрока.
	-- [FIX 15] Автопрокрут, работающий в фоне, не должен гаснуть от крестика
	-- инвентаря или каталога. Гасим его только при закрытии САМОГО окна кейсов.
	local closingCaseWindow = CASE_RUNTIME.casePanel.Visible or CASE_RUNTIME.isCaseMinimized

	if closingCaseWindow then
		CASE_RUNTIME.autoSpinRemembered = false
		CASE_RUNTIME.wasCaseMinimizedOnLeave = false
	end

	if closingCaseWindow and CASE_RUNTIME.isSpinning then
		CASE_RUNTIME.isSpinning = false
		CASE_RUNTIME.spinGeneration += 1 -- отменяем все отложенные колбэки прокрута
		if CASE_RUNTIME.stopPointerTracker then CASE_RUNTIME.stopPointerTracker() end
	end
	if closingCaseWindow and CASE_RUNTIME.UnboxFx.Reveal.Visible then
		CASE_RUNTIME.UnboxFx.Hide(true)
	end
	if closingCaseWindow then
		CASE_RUNTIME.isCaseMinimized = false
		CASE_RUNTIME.setAutoSpin(false)
	end
	-- Гасим инвентарь сами: наблюдатель не должен решать, что «игрок вернулся».
	CASE_RUNTIME.suppressInvWatch = true
	CASE_RUNTIME.applyModalVisibility(nil) -- единственная точка, которая трогает .Visible
	CASE_RUNTIME.suppressInvWatch = false
	CASE_RUNTIME.lastInvVisible = CASE_RUNTIME.invModal.Visible

	-- [FIX 15] Закрыли инвентарь/каталог, а автопрокрут ещё идёт — переводим кейс
	-- в свёрнутый режим: игрок видит мини-ленту и кнопку «ОКНО КЕЙСА».
	if not closingCaseWindow and CASE_RUNTIME.autoSpinEnabled then
		CASE_RUNTIME.autoSpinRemembered = true
		CASE_RUNTIME.wasCaseMinimizedOnLeave = false
		CASE_RUNTIME.isCaseMinimized = true
		CASE_RUNTIME.casePanel.Visible = false
		CASE_RUNTIME.selectorModal.Visible = false
		CASE_RUNTIME.suppressInvWatch = true
		if CASE_RUNTIME.applyCasePanelLayout then
			CASE_RUNTIME.applyCasePanelLayout(CASE_RUNTIME.selectedOpenCount, false)
		end
		CASE_RUNTIME.refreshOpenButtonState()
		CASE_RUNTIME.suppressInvWatch = false
		CASE_RUNTIME.lastInvVisible = CASE_RUNTIME.invModal.Visible
		if CASE_RUNTIME.syncModalState then CASE_RUNTIME.syncModalState() end
	end
end

function CASE_RUNTIME.openExclusiveModal(targetFrame)
	-- [FIX 15] Раньше здесь стоял `if isSpinning and targetFrame ~= casePanel then return end`:
	-- во время прокрута игрок не мог открыть инвентарь/каталог, а с фоновой
	-- крутилкой это заблокировало бы вообще всё. Окна открываем всегда.
	if targetFrame == CASE_RUNTIME.invModal then
		CASE_RUNTIME.closeAuctionForCaseModal()
	end

	if targetFrame == CASE_RUNTIME.casePanel then
		-- Открываем/возвращаем кейс
		local wantMinimized = CASE_RUNTIME.isCaseMinimized
		local resumeAutoSpin = false
		if CASE_RUNTIME.autoSpinRemembered and not CASE_RUNTIME.isSpinning then
			-- Возврат из инвентаря/каталога: восстанавливаем режим, в котором ушли
			CASE_RUNTIME.autoSpinRemembered = false
			resumeAutoSpin = true
			wantMinimized = CASE_RUNTIME.wasCaseMinimizedOnLeave
			CASE_RUNTIME.wasCaseMinimizedOnLeave = false
		else
			-- Обычное открытие кейса (каталог, кнопка «ОКНО КЕЙСА»): полная панель
			wantMinimized = false
		end
		CASE_RUNTIME.isCaseMinimized = wantMinimized
		CASE_RUNTIME.suppressInvWatch = true
		CASE_RUNTIME.applyModalVisibility(targetFrame)
		CASE_RUNTIME.suppressInvWatch = false
		CASE_RUNTIME.lastInvVisible = CASE_RUNTIME.invModal.Visible

		if not CASE_RUNTIME.isCaseMinimized then
			CASE_RUNTIME.applyCasePanelLayout(CASE_RUNTIME.selectedOpenCount, false)
			if not CASE_RUNTIME.isSpinning and CASE_RUNTIME.rebuildPreviewLanes then
				CASE_RUNTIME.rebuildPreviewLanes(CASE_RUNTIME.selectedOpenCount, CASE_RUNTIME.currentCaseId)
			end
			CASE_RUNTIME.refreshOpenButtonState()
		else
			CASE_RUNTIME.refreshOpenButtonState()
		end

		-- Продолжаем автопрокрут, если он был включён до ухода.
		-- Перезапускаем цикл явно: пока игрок ходил по меню, предыдущий
		-- прокрут уже завершился, и сам себя он не перезапустит.
		if resumeAutoSpin then
			resumeAutoSpin = false
			task.defer(function()
				if not (CASE_RUNTIME.casePanel.Visible or CASE_RUNTIME.isCaseMinimized) then return end
				if not CASE_RUNTIME.autoSpinEnabled then
					CASE_RUNTIME.setAutoSpin(true)
				end
				if not CASE_RUNTIME.isSpinning then
					CASE_RUNTIME.triggerCaseSpin()
				end
			end)
		end
		return
	end

	-- [FIX 15] Уходим в другое окно (инвентарь / каталог / админка).
	-- Крутилку НЕ выключаем: автопрокрут продолжает работать в фоне.
	if CASE_RUNTIME.autoSpinEnabled then
		CASE_RUNTIME.autoSpinRemembered = true
		CASE_RUNTIME.wasCaseMinimizedOnLeave = CASE_RUNTIME.isCaseMinimized
	end
	CASE_RUNTIME.isCaseMinimized = false
	CASE_RUNTIME.suppressInvWatch = true
	CASE_RUNTIME.applyModalVisibility(targetFrame)
	CASE_RUNTIME.suppressInvWatch = false
	CASE_RUNTIME.lastInvVisible = CASE_RUNTIME.invModal.Visible
end

-- ═══════════════════════════════════════════════════════════════════════
--  ПЕРЕХВАТ ЧУЖИХ ОТКРЫТИЙ ИНВЕНТАРЯ
--  Боковое меню (SideMenuController) открывает InventoryModal НАПРЯМУЮ,
--  в обход менеджера окон этого скрипта. Из-за этого CaseClient не знал,
--  что игрок ушёл в инвентарь, и автопрокрут сбрасывался насовсем.
--  Здесь мы ловим смену Visible и приводим состояние в порядок.
-- ═══════════════════════════════════════════════════════════════════════

function CASE_RUNTIME.onInventoryVisibilityChanged()
	if CASE_RUNTIME.suppressInvWatch then return end
	local nowVisible = CASE_RUNTIME.invModal.Visible
	if nowVisible == CASE_RUNTIME.lastInvVisible then return end
	CASE_RUNTIME.lastInvVisible = nowVisible

	if nowVisible then
		-- External launchers may set Visible directly; close the auction as well.
		CASE_RUNTIME.closeAuctionForCaseModal()
		-- ═══ ИНВЕНТАРЬ ОТКРЫТ (обычно из бокового меню, мимо этого скрипта) ═══
		-- Запоминаем АВТО и гасим крутилку, чтобы она не работала
		-- за спиной у инвентаря.
		-- [FIX 15] Инвентарь открыт, но АВТО не выключаем — прокрут идёт в фоне.
		if CASE_RUNTIME.autoSpinEnabled then
			CASE_RUNTIME.autoSpinRemembered = true
		end
		CASE_RUNTIME.wasCaseMinimizedOnLeave = false
		CASE_RUNTIME.isCaseMinimized = false
		CASE_RUNTIME.casePanel.Visible = false
		CASE_RUNTIME.selectorModal.Visible = false
		CASE_RUNTIME.suppressInvWatch = true
		CASE_RUNTIME.refreshAutoSellUI()
		if CASE_RUNTIME.rebuildInventoryList then CASE_RUNTIME.rebuildInventoryList() end
		CASE_RUNTIME.suppressInvWatch = false
		if CASE_RUNTIME.syncModalState then CASE_RUNTIME.syncModalState() end
		return
	end

	-- ═══ ИНВЕНТАРЬ ЗАКРЫТ ═══
	-- Ожидаемое поведение: кейс СВЁРНУТ — внизу лента истории и кнопка
	-- «ОКНО КЕЙСА», автопрокрут продолжается. При этом кнопка «ЗАРАБОТАТЬ»
	-- и плитки справа остаются на месте, потому что свёрнутый режим —
	-- это НЕ открытое окно (anyModalOpen = false).
	local resume = CASE_RUNTIME.autoSpinRemembered
	CASE_RUNTIME.autoSpinRemembered = false
	CASE_RUNTIME.wasCaseMinimizedOnLeave = false

	if resume then
		CASE_RUNTIME.isCaseMinimized = true
		CASE_RUNTIME.casePanel.Visible = false
		CASE_RUNTIME.selectorModal.Visible = false
		CASE_RUNTIME.suppressInvWatch = true
		CASE_RUNTIME.applyCasePanelLayout(CASE_RUNTIME.selectedOpenCount, false)
		if not CASE_RUNTIME.isSpinning and CASE_RUNTIME.rebuildPreviewLanes then
			CASE_RUNTIME.rebuildPreviewLanes(CASE_RUNTIME.selectedOpenCount, CASE_RUNTIME.currentCaseId)
		end
		CASE_RUNTIME.refreshOpenButtonState()
		CASE_RUNTIME.suppressInvWatch = false

		-- Крутилку включаем ДО syncModalState и независимо от того,
		-- идёт ли сейчас прокрут. Иначе по завершении цикла автопрокрут
		-- увидит autoSpinEnabled = false и остановится.
		if not CASE_RUNTIME.autoSpinEnabled then
			CASE_RUNTIME.setAutoSpin(true)
		end
	end

	if CASE_RUNTIME.syncModalState then CASE_RUNTIME.syncModalState() end

	if resume then
		task.defer(function()
			if not CASE_RUNTIME.isSpinning and CASE_RUNTIME.isCaseMinimized then
				CASE_RUNTIME.triggerCaseSpin()
			end
		end)
	end
end

CASE_RUNTIME.invModal:GetPropertyChangedSignal("Visible"):Connect(CASE_RUNTIME.onInventoryVisibilityChanged)



CASE_RUNTIME.minimizeCaseBtn.MouseButton1Click:Connect(function()
	if CASE_RUNTIME.UnboxFx.Reveal.Visible then
		CASE_RUNTIME.UnboxFx.Hide(true)
	end
	-- Свёрнутый режим НЕ должен убивать автопрокрут: там своя мини-лента,
	-- и крутить можно дальше. Если сейчас крутим — доводим текущий прокрут
	-- до конца, и цикл сам уйдёт по ветке isCaseMinimized.
	CASE_RUNTIME.isCaseMinimized = true
	CASE_RUNTIME.applyModalVisibility(CASE_RUNTIME.casePanel) -- панель скроется сама, т.к. isCaseMinimized

	-- Если АВТО включено, но прокрут в этот момент стоял (например, ждали
	-- задержку перед следующим) — перезапускаем цикл, иначе он «зависнет»:
	-- условие продолжения в конце прокрута требует видимости панели.
	if CASE_RUNTIME.autoSpinEnabled and not CASE_RUNTIME.isSpinning then
		task.defer(function()
			if CASE_RUNTIME.autoSpinEnabled and CASE_RUNTIME.isCaseMinimized and not CASE_RUNTIME.isSpinning then
				CASE_RUNTIME.triggerCaseSpin()
			end
		end)
	end
end)

CASE_RUNTIME.restoreCaseBtn.MouseButton1Click:Connect(function()
	CASE_RUNTIME.openExclusiveModal(CASE_RUNTIME.casePanel)
end)

-- =========================================================================
-- ПЕРЕСБОРКА ИНВЕНТАРЯ
-- =========================================================================
function CASE_RUNTIME.rebuildInventoryList()
	-- [SORT] рисуем отсортированную копию (без дублей по Uid). Сам
	-- currentInventory не трогаем: продажа/детали/другие окна ведут себя как раньше.
	local items = CASE_RUNTIME.sortInventoryItems(CASE_RUNTIME.currentInventory)
	local total = #items

	CASE_RUNTIME.invCaptionLbl.Text = "ИНВЕНТАРЬ\n(" .. total .. ")"
	CASE_RUNTIME.invTitle.Text = "ИНВЕНТАРЬ (" .. total .. ")"
	if CASE_RUNTIME.refreshSortButton then
		CASE_RUNTIME.refreshSortButton()
	end

	for _, child in ipairs(CASE_RUNTIME.invContainer:GetChildren()) do
		if child:IsA("GuiObject") and child ~= CASE_RUNTIME.emptyInvLabel then
			child:Destroy()
		end
	end

	CASE_RUNTIME.emptyInvLabel.Visible = (total == 0)

	-- [GRID4] Карточка сетки 132×164. Акцент — на крупном скине:
	-- иконка 120 × 84 сидит прямо на фоне карточки, без тёмной подложки,
	-- без обводки вокруг картинки и без нижнего свечения-второй рамки.
	-- Единственный цветовой акцент — рамка (UIStroke) самой карточки.
	-- Сверху вниз: скин → название → «редкость • износ • мутация» → кнопка.
	for order, item in ipairs(items) do
		local rColor = CASE_RUNTIME.RarityColors[item.Rarity] or Color3.fromRGB(160, 160, 160)
		local mutation = CASE_RUNTIME.getMutation(item)
		local wear = CASE_RUNTIME.getWear(item)
		local cardColor = mutation and mutation.Color or (wear and wear.Color or rColor)

		local card = Instance.new("TextButton")
		card.Name = "Skin_" .. tostring(order)
		card.LayoutOrder = order
		card.Size = UDim2.new(0, CASE_RUNTIME.INV_CELL_W, 0, CASE_RUNTIME.INV_CELL_H)
		card.BackgroundColor3 = CASE_RUNTIME.THEME.BgCardSoft
		card.BorderSizePixel = 0
		card.AutoButtonColor = false
		card.Text = ""
		card.ZIndex = 37
		card.Parent = CASE_RUNTIME.invContainer
		CASE_RUNTIME.addCorner(card, 12)
		-- один ненавязчивый акцент редкости/мутации на всю карточку
		local cardStroke = CASE_RUNTIME.addStroke(card, cardColor, mutation and 1.6 or 1.2, 0.35)

		local cardNormalBg = CASE_RUNTIME.THEME.BgCardSoft
		local cardHoverBg = cardNormalBg:Lerp(cardColor, 0.14)
		card.MouseEnter:Connect(function()
			CASE_RUNTIME.TweenService:Create(card, TweenInfo.new(0.12), { BackgroundColor3 = cardHoverBg }):Play()
			CASE_RUNTIME.TweenService:Create(cardStroke, TweenInfo.new(0.12), { Transparency = 0.12 }):Play()
		end)
		card.MouseLeave:Connect(function()
			CASE_RUNTIME.TweenService:Create(card, TweenInfo.new(0.16), { BackgroundColor3 = cardNormalBg }):Play()
			CASE_RUNTIME.TweenService:Create(cardStroke, TweenInfo.new(0.16), { Transparency = 0.35 }):Play()
		end)
		-- клик по карточке — карточка скина (детали), как раньше
		card.MouseButton1Click:Connect(function()
			CASE_RUNTIME.showSkinDetails(item, item.CaseId, nil)
		end)

		-- 1) крупный скин: plain = true (без тёмной коробки и обводки вокруг картинки)
		CASE_RUNTIME.addSkinImage(card, item, item.CaseId,
			UDim2.new(0, CASE_RUNTIME.INV_ICON_W, 0, CASE_RUNTIME.INV_ICON_H),
			UDim2.new(0.5, -CASE_RUNTIME.INV_ICON_W / 2, 0, CASE_RUNTIME.INV_ICON_Y), 38, true)

		-- 2) название: две строки, шрифт подстраивается в пределах 9-11 pt
		local nameLbl = Instance.new("TextLabel")
		nameLbl.Name = "SkinName"
		nameLbl.Size = UDim2.new(1, -CASE_RUNTIME.INV_CARD_PAD * 2, 0, CASE_RUNTIME.INV_NAME_H)
		nameLbl.Position = UDim2.new(0, CASE_RUNTIME.INV_CARD_PAD, 0, CASE_RUNTIME.INV_NAME_Y)
		nameLbl.BackgroundTransparency = 1
		nameLbl.Font = CASE_RUNTIME.FONT_BOLD
		nameLbl.TextScaled = true
		nameLbl.TextWrapped = true
		nameLbl.TextYAlignment = Enum.TextYAlignment.Top
		nameLbl.TextXAlignment = Enum.TextXAlignment.Center
		nameLbl.TextColor3 = CASE_RUNTIME.THEME.TextMain
		nameLbl.TextTruncate = Enum.TextTruncate.AtEnd
		nameLbl.Text = tostring(item.Name or "Скин")
		nameLbl.ZIndex = 39
		nameLbl.Parent = card
		local nameLimit = Instance.new("UITextSizeConstraint")
		nameLimit.Name = "NameSizeLimit"
		nameLimit.MinTextSize = 9
		nameLimit.MaxTextSize = 11
		nameLimit.Parent = nameLbl

		-- 3) одна компактная строка: редкость • износ • мутация (цвет = акцент)
		local subParts = { tostring(item.Rarity or "—") }
		if wear then
			table.insert(subParts, wear.Short)
		end
		if mutation then
			table.insert(subParts, mutation.Name)
		end
		local subLbl = Instance.new("TextLabel")
		subLbl.Name = "SkinRarity"
		subLbl.Size = UDim2.new(1, -CASE_RUNTIME.INV_CARD_PAD * 2, 0, CASE_RUNTIME.INV_SUB_H)
		subLbl.Position = UDim2.new(0, CASE_RUNTIME.INV_CARD_PAD, 0, CASE_RUNTIME.INV_SUB_Y)
		subLbl.BackgroundTransparency = 1
		subLbl.Font = CASE_RUNTIME.FONT_BOLD
		subLbl.TextScaled = true
		subLbl.TextXAlignment = Enum.TextXAlignment.Center
		subLbl.TextYAlignment = Enum.TextYAlignment.Center
		subLbl.TextTruncate = Enum.TextTruncate.AtEnd
		subLbl.Text = table.concat(subParts, " • ")
		subLbl.TextColor3 = cardColor
		subLbl.ZIndex = 39
		subLbl.Parent = card
		local subLimit = Instance.new("UITextSizeConstraint")
		subLimit.Name = "SubSizeLimit"
		subLimit.MinTextSize = 7
		subLimit.MaxTextSize = 9
		subLimit.Parent = subLbl

		-- 4) единственное место с ценой — кнопка быстрой продажи
		local sellBtn = Instance.new("TextButton")
		sellBtn.Name = "SellButton"
		sellBtn.Size = UDim2.new(1, -CASE_RUNTIME.INV_CARD_PAD * 2, 0, CASE_RUNTIME.INV_BTN_H)
		sellBtn.Position = UDim2.new(0, CASE_RUNTIME.INV_CARD_PAD, 0, CASE_RUNTIME.INV_BTN_Y)
		sellBtn.BackgroundColor3 = CASE_RUNTIME.THEME.Green
		sellBtn.BorderSizePixel = 0
		sellBtn.AutoButtonColor = false
		sellBtn.Font = CASE_RUNTIME.FONT_BOLD
		sellBtn.TextSize = 10
		sellBtn.TextTruncate = Enum.TextTruncate.AtEnd
		sellBtn.TextColor3 = CASE_RUNTIME.THEME.TextMain
		sellBtn.Text = "ПРОДАТЬ " .. CASE_RUNTIME.formatCompactMoney(item.Price)
		sellBtn.ZIndex = 40
		sellBtn.Parent = card
		CASE_RUNTIME.addCorner(sellBtn, 6)
		CASE_RUNTIME.bindHover(sellBtn, CASE_RUNTIME.THEME.Green, Color3.fromRGB(62, 212, 118))
		sellBtn.MouseButton1Click:Connect(function()
			CASE_RUNTIME.InventoryEvent:FireServer("SellOne", item.Uid)
		end)
	end

	-- [GRID] высота скролла считается автоматически (AutomaticCanvasSize = Y),
	-- но для старых версий клиента ставим и явное значение по числу строк
	local rows = math.max(1, math.ceil(total / CASE_RUNTIME.INV_COLUMNS))
	CASE_RUNTIME.invContainer.CanvasSize = UDim2.new(
		0, 0, 0,
		rows * CASE_RUNTIME.INV_CELL_H + math.max(0, rows - 1) * CASE_RUNTIME.INV_CELL_PAD + 8
	)

end

CASE_RUNTIME.InventoryEvent.OnClientEvent:Connect(function(mode, items)
	if mode == "Sync" and typeof(items) == "table" then
		CASE_RUNTIME.currentInventory = items
		CASE_RUNTIME.updateInventoryValue()
		CASE_RUNTIME.rebuildInventoryList()
	end
end)

-- Запрашиваем серверный снимок: LocalScript/GUI может перезапуститься после респавна.
function CASE_RUNTIME.requestInventorySync()
	if CASE_RUNTIME.player.Parent then
		CASE_RUNTIME.InventoryEvent:FireServer("RequestSync")
	end
end

task.defer(CASE_RUNTIME.requestInventorySync)
CASE_RUNTIME.player.CharacterAdded:Connect(function()
	task.delay(0.75, CASE_RUNTIME.requestInventorySync)
end)

CASE_RUNTIME.sellAllBtn.MouseButton1Click:Connect(function()
	if #CASE_RUNTIME.currentInventory == 0 then return end
	CASE_RUNTIME.InventoryEvent:FireServer("SellAll")
end)

CASE_RUNTIME.invSquareBtn.MouseButton1Click:Connect(function()
	if CASE_RUNTIME.isSpinning then return end
	if CASE_RUNTIME.invModal.Visible then
		CASE_RUNTIME.closeAllModals()
	else
		CASE_RUNTIME.refreshAutoSellUI()
		CASE_RUNTIME.rebuildInventoryList()
		CASE_RUNTIME.openExclusiveModal(CASE_RUNTIME.invModal)
	end
end)

CASE_RUNTIME.closeInvBtn.MouseButton1Click:Connect(CASE_RUNTIME.closeAllModals)

-- =========================================================================
-- КАРТОЧКИ КЕЙСОВ В КАТАЛОГЕ (ЧЕРЕЗ IconsAtlas БЕЗ ЛИШНЕЙ ПОДЛОЖКИ)
-- =========================================================================
function CASE_RUNTIME.buildCaseArtwork(parent, accent, caseId, buttonAccent, isMoneyCase)
	local pedestalAccent = buttonAccent or accent
	local podiumGlowAccent = isMoneyCase and pedestalAccent or accent
	local art = Instance.new("Frame")
	art.Name = "CaseArtwork"
	art.Size = UDim2.new(1, -16, 0, 116)
	art.Position = UDim2.new(0, 8, 0, 5)
	art.BackgroundTransparency = 1
	art.BorderSizePixel = 0
	art.ClipsDescendants = true
	art.ZIndex = 38
	art.Parent = parent

	local aura = Instance.new("Frame")
	aura.Name = "ArtworkAccentGlow"
	aura.AnchorPoint = Vector2.new(0.5, 0.5)
	aura.Position = UDim2.new(0.5, 0, 0.52, 0)
	aura.Size = UDim2.new(0.68, 0, 0.72, 0)
	aura.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	aura.BackgroundTransparency = 0.78
	aura.BorderSizePixel = 0
	aura.ZIndex = 38
	aura.Parent = art
	CASE_RUNTIME.addCorner(aura, 80)
	local auraGradient = Instance.new("UIGradient")
	auraGradient.Rotation = 90
	auraGradient.Color = ColorSequence.new(accent:Lerp(Color3.fromRGB(255, 255, 255), 0.24), accent)
	auraGradient.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.38),
		NumberSequenceKeypoint.new(0.5, 0.68),
		NumberSequenceKeypoint.new(1, 0.36),
	})
	auraGradient.Parent = aura

	local outerGlow = Instance.new("Frame")
	outerGlow.Name = "CaseGlowOuter"
	outerGlow.AnchorPoint = Vector2.new(0.5, 0.5)
	outerGlow.Position = UDim2.new(0.5, 0, 0.82, 0)
	outerGlow.Size = UDim2.new(0.90, 0, 0.48, 0)
	outerGlow.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	outerGlow.BackgroundTransparency = 0.92
	outerGlow.BorderSizePixel = 0
	outerGlow.ZIndex = 39
	outerGlow.Parent = art
	CASE_RUNTIME.addCorner(outerGlow, 90)
	local outerGlowGradient = CASE_RUNTIME.addGradient(outerGlow, podiumGlowAccent:Lerp(Color3.fromRGB(255, 255, 255), 0.24), podiumGlowAccent, 90)
	outerGlowGradient.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.68),
		NumberSequenceKeypoint.new(0.5, 0.34),
		NumberSequenceKeypoint.new(1, 0.68),
	})
	CASE_RUNTIME.addStroke(outerGlow, podiumGlowAccent, 2, 0.82)

	local innerGlow = Instance.new("Frame")
	innerGlow.Name = "CaseGlowInner"
	innerGlow.AnchorPoint = Vector2.new(0.5, 0.5)
	innerGlow.Position = UDim2.new(0.5, 0, 0.81, 0)
	innerGlow.Size = UDim2.new(0.80, 0, 0.32, 0)
	innerGlow.BackgroundColor3 = pedestalAccent
	innerGlow.BackgroundTransparency = 0.65
	innerGlow.BorderSizePixel = 0
	innerGlow.ZIndex = 39
	innerGlow.Parent = art
	CASE_RUNTIME.addCorner(innerGlow, 90)
	local innerGlowGradient = CASE_RUNTIME.addGradient(innerGlow, pedestalAccent:Lerp(Color3.fromRGB(245, 249, 255), 0.18), pedestalAccent:Lerp(Color3.fromRGB(12, 18, 28), 0.20), 90)
	innerGlowGradient.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.42),
		NumberSequenceKeypoint.new(0.5, 0.16),
		NumberSequenceKeypoint.new(1, 0.42),
	})
	CASE_RUNTIME.addStroke(innerGlow, pedestalAccent, 1.5, 0.62)

	local pedestal = Instance.new("Frame")
	pedestal.Name = "CasePedestal"
	pedestal.AnchorPoint = Vector2.new(0.5, 0.5)
	pedestal.Position = UDim2.new(0.5, 0, 0.82, 0)
	pedestal.Size = UDim2.new(0.70, 0, 0.23, 0)
	pedestal.BackgroundColor3 = pedestalAccent
	pedestal.BackgroundTransparency = 0.65
	pedestal.BorderSizePixel = 0
	pedestal.ZIndex = 39
	pedestal.Parent = art
	CASE_RUNTIME.addCorner(pedestal, 80)
	CASE_RUNTIME.addGradient(pedestal, pedestalAccent:Lerp(Color3.fromRGB(245, 249, 255), 0.24), pedestalAccent:Lerp(Color3.fromRGB(9, 14, 24), 0.35), 90)
	CASE_RUNTIME.addStroke(pedestal, pedestalAccent, 1.5, 0.36)

	local image = Instance.new("ImageLabel")
	image.Name = "CaseArtworkImage"
	image.AnchorPoint = Vector2.new(0.5, 1)
	image.Position = UDim2.new(0.5, 0, 1, -4)
	image.Size = UDim2.new(1.02, 0, 1.06, 0)
	image.BackgroundTransparency = 1
	image.BorderSizePixel = 0
	image.ZIndex = 40

	if not (caseId and CASE_RUNTIME.IconsAtlas.ApplyCase(image, caseId)) then
		image.Image = ""
	end

	image.Parent = art
end

CASE_RUNTIME.CASE_CARD_W = 264
CASE_RUNTIME.CASE_CARD_H = 206
CASE_RUNTIME.CASE_GRID_GAP = 14

function CASE_RUNTIME.getFallbackCasesFromModule()
	local result = {}
	if typeof(CASE_RUNTIME.CasesData) == "table" then
		if typeof(CASE_RUNTIME.CasesData.GetPublicList) == "function" then
			local ok, list = pcall(CASE_RUNTIME.CasesData.GetPublicList)
			if ok and typeof(list) == "table" and #list > 0 then
				return list
			end
		end
		if typeof(CASE_RUNTIME.CasesData.GetAllCases) == "function" then
			local ok, list = pcall(CASE_RUNTIME.CasesData.GetAllCases)
			if ok and typeof(list) == "table" then
				for _, c in ipairs(list) do
					table.insert(result, c)
				end
				if #result > 0 then return result end
			end
		end
		if typeof(CASE_RUNTIME.CasesData.Cases) == "table" then
			for id, c in pairs(CASE_RUNTIME.CasesData.Cases) do
				if typeof(c) == "table" then
					if not c.Id then c.Id = tostring(id) end
					table.insert(result, c)
				end
			end
			if #result > 0 then return result end
		end
		for k, v in pairs(CASE_RUNTIME.CasesData) do
			if typeof(v) == "table" and (v.Items or v.Name or v.Price) then
				if not v.Id then v.Id = tostring(k) end
				table.insert(result, v)
			end
		end
	end
	return result
end

CASE_RUNTIME.caseCardVisuals = {}

function CASE_RUNTIME.updateActiveCaseCardSelection()
	for _, visual in ipairs(CASE_RUNTIME.caseCardVisuals) do
		local isSelected = visual.Id == CASE_RUNTIME.currentCaseId
		if visual.Badge and visual.Badge.Parent then
			visual.Badge.Visible = isSelected
		end
		if visual.Stroke and visual.Stroke.Parent then
			visual.Stroke.Color = isSelected and Color3.fromRGB(255, 190, 67) or visual.BaseStrokeColor
			visual.Stroke.Thickness = isSelected and 2.8 or 1.8
			visual.Stroke.Transparency = isSelected and 0.03 or 0.24
		end
	end
end

function CASE_RUNTIME.rebuildCaseButtons()
	if not CASE_RUNTIME.casesList or #CASE_RUNTIME.casesList == 0 then
		CASE_RUNTIME.casesList = CASE_RUNTIME.getFallbackCasesFromModule()
	end
	table.clear(CASE_RUNTIME.freeTimerLabels)
	table.clear(CASE_RUNTIME.caseCardVisuals)
	CASE_RUNTIME.casesContainer.CanvasPosition = Vector2.new(0, 0)
	for _, child in ipairs(CASE_RUNTIME.casesContainer:GetChildren()) do
		if child:IsA("GuiObject") and child ~= CASE_RUNTIME.listLayout and child ~= CASE_RUNTIME.casesPadding then
			child:Destroy()
		end
	end

	-- В CasesData пока нет Collection-поля, поэтому здесь заданы явные
	-- тематические серии по общим именам кейсов; неизвестные попадают в «Другие».
	local collectionByCaseId = {
		Micro = "Starter", Pocket = "Starter", Budget = "Starter", Starter = "Starter",
		Rifle = "Spectrum", Elite = "Spectrum",
		Cyberpunk = "Gamma", Shadow = "Gamma",
		Magma = "Chrome", Toxic = "Chrome", Syndicate = "Chrome",
		Phantom = "ShadowSeries", Abyss = "ShadowSeries", Immortal = "ShadowSeries", Blood = "ShadowSeries", Eclipse = "ShadowSeries",
		Royale = "Legends", Neon = "Legends", Galaxy = "Legends", Samurai = "Legends", Ancient = "Legends", Stealth = "Legends", Dragon = "Legends", Divine = "Legends", Universe = "Legends", Ultimate = "Legends",
		Inferno = "Elements", Frost = "Elements", Venom = "Elements", Ocean = "Elements", Infernal = "Elements",
		Diamond = "Trophies", Glitch = "Trophies",
		Titan = "Arsenal", Pharaoh = "Arsenal",
	}
	local groups = {
		{Key = "Crystals", CategoryOrder = 1, Title = "КЕЙСЫ ЗА КРИСТАЛЛЫ 💎", Color = Color3.fromRGB(72, 207, 255), Cases = {}},
		{Key = "Free", CategoryOrder = 2, Title = "БЕСПЛАТНЫЕ КЕЙСЫ 🎁", Color = Color3.fromHex("#4ADE80"), Cases = {}},
		{Key = "Starter", Title = "СТАРТОВАЯ КОЛЛЕКЦИЯ", Color = Color3.fromHex("#4ADE80"), CollectionAccent = Color3.fromHex("#22C55E"), PriceTop = Color3.fromHex("#22C55E"), PriceBottom = Color3.fromHex("#16A34A"), Cases = {}, SortByPrice = true},
		{Key = "Spectrum", Title = "КОЛЛЕКЦИЯ «СПЕКТР»", Color = Color3.fromHex("#4ADE80"), CollectionAccent = Color3.fromHex("#38BDF8"), PriceTop = Color3.fromHex("#38BDF8"), PriceBottom = Color3.fromHex("#0284C7"), Cases = {}, SortByPrice = true},
		{Key = "Gamma", Title = "КОЛЛЕКЦИЯ «ГАММА»", Color = Color3.fromHex("#4ADE80"), CollectionAccent = Color3.fromHex("#A78BFA"), PriceTop = Color3.fromHex("#A78BFA"), PriceBottom = Color3.fromHex("#7C3AED"), Cases = {}, SortByPrice = true},
		{Key = "Chrome", Title = "КОЛЛЕКЦИЯ «ХРОМ»", Color = Color3.fromHex("#4ADE80"), CollectionAccent = Color3.fromHex("#94A3B8"), PriceTop = Color3.fromHex("#64748B"), PriceBottom = Color3.fromHex("#334155"), Cases = {}, SortByPrice = true},
		{Key = "ShadowSeries", Title = "ТЕНЕВАЯ СЕРИЯ", Color = Color3.fromHex("#4ADE80"), CollectionAccent = Color3.fromHex("#818CF8"), PriceTop = Color3.fromHex("#6366F1"), PriceBottom = Color3.fromHex("#3730A3"), Cases = {}, SortByPrice = true},
		{Key = "Legends", Title = "КОЛЛЕКЦИЯ «ЛЕГЕНДЫ»", Color = Color3.fromHex("#4ADE80"), CollectionAccent = Color3.fromHex("#F472B6"), PriceTop = Color3.fromHex("#EC4899"), PriceBottom = Color3.fromHex("#BE185D"), Cases = {}, SortByPrice = true},
		{Key = "Elements", Title = "КОЛЛЕКЦИЯ «СТИХИИ»", Color = Color3.fromHex("#4ADE80"), CollectionAccent = Color3.fromHex("#FB923C"), PriceTop = Color3.fromHex("#F97316"), PriceBottom = Color3.fromHex("#C2410C"), Cases = {}, SortByPrice = true},
		{Key = "Other", Title = "ДРУГИЕ КОЛЛЕКЦИИ", Color = Color3.fromHex("#4ADE80"), CollectionAccent = Color3.fromHex("#A3A3A3"), PriceTop = Color3.fromHex("#737373"), PriceBottom = Color3.fromHex("#404040"), Cases = {}, SortByPrice = true},
		{Key = "Trophies", Title = "КОЛЛЕКЦИЯ «ТРОФЕИ»", Color = Color3.fromHex("#4ADE80"), CollectionAccent = Color3.fromHex("#FBBF24"), PriceTop = Color3.fromHex("#FBBF24"), PriceBottom = Color3.fromHex("#D97706"), Cases = {}, SortByPrice = true},
		{Key = "Arsenal", Title = "КОЛЛЕКЦИЯ «АРСЕНАЛ»", Color = Color3.fromHex("#4ADE80"), CollectionAccent = Color3.fromHex("#F87171"), PriceTop = Color3.fromHex("#EF4444"), PriceBottom = Color3.fromHex("#991B1B"), Cases = {}, SortByPrice = true},
	}
	local groupsByKey = {}
	for _, group in ipairs(groups) do
		groupsByKey[group.Key] = group
	end

	for _, cInfo in ipairs(CASE_RUNTIME.casesList) do
		local currency = cInfo.Currency or "Money"
		local groupKey
		if currency == "Crystals" then
			groupKey = "Crystals"
		elseif currency == "Free" then
			groupKey = "Free"
		else
			groupKey = collectionByCaseId[cInfo.Id] or "Other"
		end
		table.insert(groupsByKey[groupKey].Cases, cInfo)
	end

	-- Сначала идут коллекции по минимальной цене их кейсов (порядок групп),
	-- а внутри каждой денежной коллекции — строгая сортировка по цене.
	for _, group in ipairs(groups) do
		if group.SortByPrice then
			table.sort(group.Cases, function(a, b)
				local aPrice = tonumber(a.Price) or 0
				local bPrice = tonumber(b.Price) or 0
				if aPrice == bPrice then
					return tostring(a.Name or a.Id) < tostring(b.Name or b.Id)
				end
				return aPrice < bPrice
			end)
			group.MinPrice = group.Cases[1] and (tonumber(group.Cases[1].Price) or math.huge) or math.huge
		end
	end
	table.sort(groups, function(a, b)
		if a.SortByPrice and b.SortByPrice then
			if a.MinPrice == b.MinPrice then return a.Title < b.Title end
			return a.MinPrice < b.MinPrice
		elseif a.SortByPrice ~= b.SortByPrice then
			return not a.SortByPrice
		end
		return (a.CategoryOrder or 0) < (b.CategoryOrder or 0)
	end)

	local groupOrder = 0
	for _, group in ipairs(groups) do
		if #group.Cases > 0 then
			groupOrder += 1
			local section = Instance.new("Frame")
			section.Name = "CaseSection_" .. tostring(groupOrder)
			section.Size = UDim2.new(1, -6, 0, 100)
			section.BackgroundTransparency = 1
			section.BorderSizePixel = 0
			section.LayoutOrder = groupOrder
			section.ZIndex = 37
			section.Parent = CASE_RUNTIME.casesContainer

			local heading = Instance.new("TextLabel")
			heading.Name = "SectionTitle"
			heading.Size = UDim2.new(0, 260, 0, 24)
			heading.Position = UDim2.new(0, 2, 0, 0)
			heading.BackgroundTransparency = 1
			heading.Font = CASE_RUNTIME.FONT_BLACK
			heading.TextSize = 17
			heading.TextXAlignment = Enum.TextXAlignment.Left
			heading.TextColor3 = group.Color
			heading.Text = group.Title
			heading.ZIndex = 39
			heading.Parent = section
			local headingStroke = Instance.new("UIStroke")
			headingStroke.Name = "SectionTitleStroke"
			headingStroke.Thickness = 1.2
			headingStroke.Color = Color3.fromHex("#090D16")
			headingStroke.Transparency = 0.35
			headingStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
			headingStroke.Parent = heading

			local dividerStart = 196
			if string.find(group.Title, "КРИСТАЛЛЫ", 1, true) then
				dividerStart = 218
			elseif string.find(group.Title, "БЕСПЛАТНЫЕ", 1, true) then
				dividerStart = 202
			elseif string.find(group.Title, "СТАРТОВАЯ", 1, true) then
				dividerStart = 235
			elseif string.find(group.Title, "КОЛЛЕКЦИЯ", 1, true) then
				dividerStart = 228
			elseif string.find(group.Title, "ТЕНЕВАЯ", 1, true) then
				dividerStart = 194
			elseif string.find(group.Title, "ДРУГИЕ", 1, true) then
				dividerStart = 218
			end
			local divider = Instance.new("Frame")
			divider.Name = "SectionDivider"
			divider.Size = UDim2.new(1, -(dividerStart + 8), 0, 4)
			divider.Position = UDim2.new(0, dividerStart, 0, 11)
			divider.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
			divider.BackgroundTransparency = 0.10
			divider.BorderSizePixel = 0
			divider.ZIndex = 38
			divider.Parent = section
			CASE_RUNTIME.addCorner(divider, 3)
			local dividerGradient = CASE_RUNTIME.addGradient(
				divider,
				group.Color,
				string.find(group.Title, "КРИСТАЛЛЫ", 1, true) and group.Color:Lerp(Color3.fromRGB(24, 33, 47), 0.32) or group.Color,
				0
			)
			dividerGradient.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0),
				NumberSequenceKeypoint.new(1, 0.85),
			})

			local sectionGrid = Instance.new("Frame")
			sectionGrid.Name = "CaseGrid"
			sectionGrid.Size = UDim2.new(1, 0, 0, CASE_RUNTIME.CASE_CARD_H)
			sectionGrid.Position = UDim2.new(0, 0, 0, 34)
			sectionGrid.BackgroundTransparency = 1
			sectionGrid.BorderSizePixel = 0
			sectionGrid.ZIndex = 37
			sectionGrid.Parent = section

			local gridLayout = Instance.new("UIGridLayout")
			gridLayout.FillDirection = Enum.FillDirection.Horizontal

			gridLayout.SortOrder = Enum.SortOrder.LayoutOrder
			gridLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
			gridLayout.Parent = sectionGrid

			local currentCols = 3
			local function layoutCaseGrid()
				local physicalW = sectionGrid.AbsoluteSize.X
				local scale = math.max(CASE_RUNTIME.uiScale.Scale, 0.05)
				local logicalW = physicalW > 0 and physicalW / scale or 760
				local itemCount = #group.Cases
				local cols
				if physicalW > 0 and physicalW < 300 then
					cols = 1
				elseif physicalW > 0 and physicalW < 440 then
					cols = 2
				elseif physicalW > 0 and physicalW < 580 then
					cols = 3
				elseif physicalW > 0 and physicalW < 700 then
					cols = 4
				else
					cols = 5
				end
				cols = math.min(math.max(cols, 1), itemCount)
				currentCols = cols

				local gap = CASE_RUNTIME.CASE_GRID_GAP
				local cardW = math.floor((logicalW - gap * (cols - 1)) / cols)
				local maxLocalW = math.max(CASE_RUNTIME.CASE_CARD_W, math.floor(242 / scale))
				cardW = math.clamp(math.min(cardW, maxLocalW), 108, math.max(108, math.floor(logicalW)))

				gridLayout.FillDirectionMaxCells = cols
				gridLayout.CellSize = UDim2.new(0, cardW, 0, CASE_RUNTIME.CASE_CARD_H)
				gridLayout.CellPadding = UDim2.new(0, gap, 0, gap)
			end

			layoutCaseGrid()
			sectionGrid:GetPropertyChangedSignal("AbsoluteSize"):Connect(layoutCaseGrid)

			local function syncSectionHeight()
				local rowCount = math.ceil(#group.Cases / math.max(currentCols, 1))
				local gridH = rowCount * CASE_RUNTIME.CASE_CARD_H + math.max(0, rowCount - 1) * CASE_RUNTIME.CASE_GRID_GAP
				sectionGrid.Size = UDim2.new(1, 0, 0, gridH)
				section.Size = UDim2.new(1, -6, 0, 34 + gridH)
				CASE_RUNTIME.updateCasesCanvasSize()
			end

			for index, cInfo in ipairs(group.Cases) do
				local currency = cInfo.Currency or "Money"
				local fallbackAccent = Color3.fromRGB(117, 143, 173)
				if currency == "Crystals" then
					fallbackAccent = Color3.fromRGB(65, 190, 255)
				elseif currency == "Free" then
					fallbackAccent = Color3.fromRGB(69, 222, 124)
				end
				local accent = currency == "Free" and fallbackAccent or (cInfo.AccentColor or fallbackAccent)
				local cardAccent = currency == "Crystals" and accent or Color3.fromRGB(76, 94, 119)
				local artworkAccent = currency == "Crystals" and accent or Color3.fromRGB(246, 180, 92)
				local buttonAccent = accent
				if currency == "Free" then
					buttonAccent = Color3.fromRGB(69, 222, 124)
				elseif currency ~= "Crystals" then
					buttonAccent = group.CollectionAccent or Color3.fromHex("#22C55E")
					cardAccent = group.CollectionAccent or Color3.fromRGB(76, 94, 119)
					artworkAccent = group.CollectionAccent or Color3.fromRGB(246, 180, 92)
				end
				local card = Instance.new("TextButton")
				card.Name = "CaseCard_" .. tostring(cInfo.Id)
				card.LayoutOrder = index
				card.Size = UDim2.new(0, CASE_RUNTIME.CASE_CARD_W, 0, CASE_RUNTIME.CASE_CARD_H)
				card.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
				card.BackgroundTransparency = 0.02
				card.ClipsDescendants = true
				card.BorderSizePixel = 0
				card.Text = ""
				card.ZIndex = 37
				card.Parent = sectionGrid
				CASE_RUNTIME.addCorner(card, 15)
				local cardTop = Color3.fromRGB(37, 47, 64):Lerp(cardAccent, 0.15)
				local cardBottom = Color3.fromRGB(18, 25, 37):Lerp(cardAccent, 0.08)
				CASE_RUNTIME.addGradient(card, cardTop, cardBottom, 90)
				CASE_RUNTIME.bindHover(card, Color3.fromRGB(255, 255, 255), Color3.fromRGB(246, 250, 255))

				local cardStroke = CASE_RUNTIME.addStroke(card, cardAccent, 1.8, 0.24)

				CASE_RUNTIME.buildCaseArtwork(card, artworkAccent, cInfo.Id, buttonAccent, currency ~= "Crystals" and currency ~= "Free")

				local title = Instance.new("TextLabel")
				-- Длинные названия можно переносить, вместо обрезания одной строки.
				title.Size = UDim2.new(1, -20, 0, 34)
				title.Position = UDim2.new(0, 10, 0, 121)
				title.BackgroundTransparency = 1
				title.Font = CASE_RUNTIME.FONT_BOLD
				title.TextSize = 15
				title.TextXAlignment = Enum.TextXAlignment.Center
				title.TextWrapped = true
				title.TextColor3 = CASE_RUNTIME.THEME.TextMain
				title.TextTruncate = Enum.TextTruncate.AtEnd
				title.Text = cInfo.Name
				title.ZIndex = 39
				title.Parent = card

				local priceTagBackground = Instance.new("Frame")
				priceTagBackground.Name = "PriceTagBackground"
				priceTagBackground.AnchorPoint = Vector2.new(0.5, 1)
				priceTagBackground.Size = UDim2.new(1, -20, 0, 36)
				priceTagBackground.Position = UDim2.new(0.5, 0, 1, -8)
				priceTagBackground.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
				priceTagBackground.BackgroundTransparency = 0.02
				priceTagBackground.BorderSizePixel = 0
				priceTagBackground.ZIndex = 39
				priceTagBackground.Parent = card
				CASE_RUNTIME.addCorner(priceTagBackground, 10)
				if currency ~= "Crystals" and currency ~= "Free" then
					CASE_RUNTIME.addGradient(priceTagBackground, group.PriceTop or buttonAccent, group.PriceBottom or buttonAccent:Lerp(Color3.fromRGB(9, 15, 24), 0.28), 90)
				else
					CASE_RUNTIME.addGradient(priceTagBackground, buttonAccent:Lerp(Color3.fromRGB(255, 255, 255), 0.16), buttonAccent:Lerp(Color3.fromRGB(9, 15, 24), 0.28), 90)
				end
				CASE_RUNTIME.addStroke(priceTagBackground, buttonAccent:Lerp(Color3.fromRGB(255, 255, 255), 0.24), 1.5, 0.12)

				local priceTag = Instance.new("TextLabel")
				priceTag.Name = "PriceTag"
				priceTag.AnchorPoint = Vector2.new(0.5, 1)
				priceTag.Size = UDim2.new(1, -20, 0, 36)
				priceTag.Position = UDim2.new(0.5, 0, 1, -8)
				priceTag.BackgroundTransparency = 1
				priceTag.BorderSizePixel = 0
				priceTag.Font = CASE_RUNTIME.FONT_BLACK
				priceTag.TextSize = currency == "Free" and 16 or (currency == "Crystals" and 20 or 18)
				priceTag.TextTruncate = Enum.TextTruncate.AtEnd
				priceTag.TextColor3 = (currency ~= "Crystals" and currency ~= "Free") and Color3.fromRGB(255, 255, 255) or CASE_RUNTIME.THEME.TextMain
				priceTag.TextStrokeColor3 = Color3.fromRGB(14, 45, 63)
				priceTag.TextStrokeTransparency = 1
				priceTag.Text = CASE_RUNTIME.formatPriceLabel(cInfo.Price, currency, 1)
				priceTag.ZIndex = 40
				priceTag.Parent = card
				local priceTextStroke = Instance.new("UIStroke")
				priceTextStroke.Name = "PriceTextOutline"
				priceTextStroke.Color = Color3.fromRGB(14, 27, 42)
				priceTextStroke.Thickness = 1.2
				priceTextStroke.Transparency = 0.45
				priceTextStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
				priceTextStroke.Parent = priceTag

				-- ── СКИДКА: зачёркнутая старая цена + новая ────────────────
				-- Раньше скидка меняла только ЦИФРУ, и то не всегда: карточки
				-- строились один раз и при старте ивента не перерисовывались.
				-- Игрок видел «скидка −20%» и прежние цены.
				local disc = CASE_RUNTIME.Chrome.activeCaseDiscount()
				if disc > 0 and currency ~= "Free" then
					-- компактная плашка «−20%» в правом верхнем углу карточки
					local badge = Instance.new("TextLabel")
					badge.Name = "DiscountBadge"
					badge.AnchorPoint = Vector2.new(1, 0)
					badge.Position = UDim2.new(1, -8, 0, 8)
					badge.Size = UDim2.fromOffset(46, 16)
					badge.BackgroundColor3 = Color3.fromRGB(226, 62, 62)
					badge.BorderSizePixel = 0
					badge.Font = CASE_RUNTIME.FONT_BLACK
					badge.TextSize = 9
					badge.TextColor3 = Color3.fromRGB(255, 245, 245)
					badge.Text = string.format("−%d%%", math.floor(disc * 100 + 0.5))
					badge.ZIndex = 43
					badge.Parent = card
					CASE_RUNTIME.addCorner(badge, 5)

					-- старая цена мелким шрифтом, перечёркнутая
					local oldPrice = Instance.new("TextLabel")
					oldPrice.Name = "OldPrice"
					oldPrice.AnchorPoint = Vector2.new(0.5, 0)
					oldPrice.Position = UDim2.new(0.5, 0, 1, -52)
					oldPrice.Size = UDim2.new(1, -14, 0, 14)
					oldPrice.BackgroundTransparency = 1
					oldPrice.Font = CASE_RUNTIME.FONT_BOLD
					oldPrice.TextSize = 10
					oldPrice.TextColor3 = Color3.fromRGB(160, 150, 150)
					oldPrice.Text = CASE_RUNTIME.formatCompactMoney(cInfo.Price) .. (currency == "Crystals" and " ♦" or "$")
					oldPrice.ZIndex = 39
					oldPrice.Parent = card

					-- зачёркивание линией
					local strike = Instance.new("Frame")
					strike.Name = "Strike"
					strike.AnchorPoint = Vector2.new(0.5, 0.5)
					strike.Position = UDim2.new(0.5, 0, 0.5, 0)
					strike.Size = UDim2.new(0, math.clamp(#oldPrice.Text * 5, 18, 70), 0, 1)
					strike.BackgroundColor3 = Color3.fromRGB(190, 120, 120)
					strike.BorderSizePixel = 0
					strike.ZIndex = 40
					strike.Parent = oldPrice
					local strikeC = Instance.new("UICorner")
					strikeC.CornerRadius = UDim.new(1, 0)
					strikeC.Parent = strike
				end

				if currency == "Free" then
					CASE_RUNTIME.freeTimerLabels[cInfo.Id] = {Label = priceTag, CaseInfo = cInfo}
				end

				local selected = Instance.new("TextLabel")
				selected.Name = "SelectedBadge"
				selected.Size = UDim2.new(0, 54, 0, 18)
				-- Слева сверху, чтобы не закрывать кейс и не задеть скидку справа.
				selected.Position = UDim2.new(0, 9, 0, 8)
				selected.BackgroundColor3 = Color3.fromRGB(255, 191, 62)
				selected.BorderSizePixel = 0
				selected.Font = CASE_RUNTIME.FONT_BLACK
				selected.TextSize = 9
				selected.TextColor3 = Color3.fromRGB(65, 42, 12)
				selected.Text = "ВЫБРАН"
				selected.Visible = false
				selected.ZIndex = 42
				selected.Parent = card
				CASE_RUNTIME.addCorner(selected, 6)
				CASE_RUNTIME.addStroke(selected, Color3.fromRGB(255, 226, 124), 1, 0.12)
				table.insert(CASE_RUNTIME.caseCardVisuals, {
					Id = cInfo.Id,
					Stroke = cardStroke,
					BaseStrokeColor = cardAccent,
					Badge = selected,
				})

				card.MouseButton1Click:Connect(function()
					if CASE_RUNTIME.isSpinning then return end
					-- Игрок САМ выбрал другой кейс — это сброс цикла, а не «вернулся
					-- из инвентаря». Память АВТО чистим, иначе оно включится само.
					CASE_RUNTIME.autoSpinRemembered = false
					CASE_RUNTIME.wasCaseMinimizedOnLeave = false
					CASE_RUNTIME.setAutoSpin(false)
					CASE_RUNTIME.currentCaseId = cInfo.Id
					CASE_RUNTIME.updateActiveCaseCardSelection()
					CASE_RUNTIME.currentCaseName = cInfo.Name
					CASE_RUNTIME.currentCasePrice = cInfo.Price
					CASE_RUNTIME.currentCaseCurrency = currency
					CASE_RUNTIME.currentCaseCooldown = tonumber(cInfo.Cooldown) or 0
					CASE_RUNTIME.currentAccentColor = accent
					CASE_RUNTIME.rebuildCaseContents(cInfo.Id)
					CASE_RUNTIME.SelectCaseEvent:FireServer(cInfo.Id)
					CASE_RUNTIME.caseTitleLabel.Text = "КЕЙС: " .. CASE_RUNTIME.currentCaseName
					CASE_RUNTIME.caseTitleLabel.TextColor3 = CASE_RUNTIME.CASE_UI.HeaderText
					CASE_RUNTIME.panelStroke.Color = CASE_RUNTIME.CASE_UI.PanelBorder
					if currency == "Free" and CASE_RUNTIME.selectedOpenCount ~= 1 then
						CASE_RUNTIME.selectedOpenCount = 1
					end
					CASE_RUNTIME.applyCasePanelLayout(CASE_RUNTIME.selectedOpenCount, false)
					CASE_RUNTIME.refreshOpenButtonState()
					if CASE_RUNTIME.rebuildPreviewLanes then
						CASE_RUNTIME.rebuildPreviewLanes(CASE_RUNTIME.selectedOpenCount, CASE_RUNTIME.currentCaseId)
					end
					CASE_RUNTIME.openExclusiveModal(CASE_RUNTIME.casePanel)
				end)
			end

			syncSectionHeight()
			gridLayout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(syncSectionHeight)
		end
	end

	CASE_RUNTIME.updateActiveCaseCardSelection()
	CASE_RUNTIME.refreshFreeTimersUI()
	task.defer(CASE_RUNTIME.updateCasesCanvasSize)
end

CASE_RUNTIME.parseFreeCooldowns()
CASE_RUNTIME.player:GetAttributeChangedSignal("FreeCooldownsJson"):Connect(function()
	CASE_RUNTIME.parseFreeCooldowns()
	CASE_RUNTIME.refreshFreeTimersUI()
end)
-- Маршрут для внешнего UnifiedRightMenuGui.
-- Боковая панель должна переключать окна через тот же менеджер, чтобы
-- каталог кейсов и инвентарь никогда не оставались открытыми одновременно.
CASE_RUNTIME.caseModalRouter = Instance.new("BindableEvent")
CASE_RUNTIME.caseModalRouter.Name = "CaseModalRouter"
CASE_RUNTIME.caseModalRouter.Parent = CASE_RUNTIME.screenGui
CASE_RUNTIME.caseModalRouter.Event:Connect(function(targetName)
	if targetName == "CloseForExternalWindow" then
		CASE_RUNTIME.closeAllModals()
		return
	end
	local target
	if targetName == "CaseSelectorModal" then
		target = CASE_RUNTIME.selectorModal
	elseif targetName == "InventoryModal" then
		target = CASE_RUNTIME.invModal
	else
		return
	end

	if target.Visible then
		CASE_RUNTIME.closeAllModals()
		return
	end
	if CASE_RUNTIME.isSpinning then return end

	if target == CASE_RUNTIME.selectorModal then
		CASE_RUNTIME.rebuildCaseButtons()
	elseif target == CASE_RUNTIME.invModal then
		CASE_RUNTIME.refreshAutoSellUI()
		if CASE_RUNTIME.rebuildInventoryList then CASE_RUNTIME.rebuildInventoryList() end
	end
	CASE_RUNTIME.openExclusiveModal(target)
end)

--[[ СКИДКА НА КЕЙСЫ — пересборка каталога.

	Баг: цены в каталоге строились ОДИН РАЗ при загрузке (rebuildCaseButtons
	на строке ~4105) и при обновлении списка с сервера. Когда стартовал ивент
	со скидкой, атрибут ActiveCaseDiscount менялся, но карточки не
	перерисовывались — цифры оставались старыми. Отсюда «скидка есть,
	а скидки нет».

	Теперь на смену атрибута:
	  1) обновляем кнопку ОТКРЫТЬ (там цена считается на лету — всегда верно),
	  2) пересобираем каталог, чтобы карточки показали новую цену,
	     плашку −20% и зачёркнутую старую.
	Срабатывает и на старте, и на окончании ивента — цена вернётся назад.
]]
CASE_RUNTIME.lastDiscount = CASE_RUNTIME.Chrome.activeCaseDiscount()

function CASE_RUNTIME.onCaseDiscountChanged()
	local nowDisc = CASE_RUNTIME.Chrome.activeCaseDiscount()
	if math.abs(nowDisc - CASE_RUNTIME.lastDiscount) < 0.0001 then return end
	CASE_RUNTIME.lastDiscount = nowDisc

	CASE_RUNTIME.refreshOpenButtonState()

	-- пересобираем карточки. Оборачиваем в pcall: каталог может быть
	-- ещё не создан, если атрибут прилетел слишком рано.
	if CASE_RUNTIME.rebuildCaseButtons then
		pcall(CASE_RUNTIME.rebuildCaseButtons)
	end
	-- и обновляем цену у выбранного кейса
	if CASE_RUNTIME.currentCaseId and CASE_RUNTIME.casesList then
		for _, c in ipairs(CASE_RUNTIME.casesList) do
			if c.Id == CASE_RUNTIME.currentCaseId then
				CASE_RUNTIME.currentCasePrice = tonumber(c.Price) or CASE_RUNTIME.currentCasePrice
				break
			end
		end
	end
	CASE_RUNTIME.refreshOpenButtonState()
end

CASE_RUNTIME.ReplicatedStorage:GetAttributeChangedSignal("ActiveCaseDiscount"):Connect(CASE_RUNTIME.onCaseDiscountChanged)
CASE_RUNTIME.ReplicatedStorage:GetAttributeChangedSignal("ActiveLiveEventId"):Connect(CASE_RUNTIME.onCaseDiscountChanged)
CASE_RUNTIME.ReplicatedStorage:GetAttributeChangedSignal("ActiveLiveEventEndsAt"):Connect(CASE_RUNTIME.onCaseDiscountChanged)

task.spawn(function()
	while true do
		task.wait(1)
		if CASE_RUNTIME.selectorModal.Visible or CASE_RUNTIME.currentCaseCurrency == "Free" then
			CASE_RUNTIME.refreshFreeTimersUI()
		end
	end
end)

CASE_RUNTIME.closeCaseBtn.MouseButton1Click:Connect(CASE_RUNTIME.closeAllModals)

CASE_RUNTIME.switchCaseQuickBtn.MouseButton1Click:Connect(function()
	if CASE_RUNTIME.isSpinning then return end
	CASE_RUNTIME.rebuildCaseButtons()
	CASE_RUNTIME.openExclusiveModal(CASE_RUNTIME.selectorModal)
end)

CASE_RUNTIME.casesSquareBtn.MouseButton1Click:Connect(function()
	if CASE_RUNTIME.isSpinning then return end
	if CASE_RUNTIME.selectorModal.Visible then
		CASE_RUNTIME.closeAllModals()
	else
		CASE_RUNTIME.rebuildCaseButtons()
		CASE_RUNTIME.openExclusiveModal(CASE_RUNTIME.selectorModal)
	end
end)

CASE_RUNTIME.closeBtn.MouseButton1Click:Connect(CASE_RUNTIME.closeAllModals)

CASE_RUNTIME.SelectCaseEvent.OnClientEvent:Connect(function(selectedCase, allCases)
	if allCases then
		CASE_RUNTIME.casesList = allCases
	end
	if selectedCase then
		CASE_RUNTIME.currentCaseId = selectedCase.Id or CASE_RUNTIME.currentCaseId
		CASE_RUNTIME.updateActiveCaseCardSelection()
		CASE_RUNTIME.currentCaseName = selectedCase.Name
		CASE_RUNTIME.currentCasePrice = selectedCase.Price
		CASE_RUNTIME.currentCaseCurrency = selectedCase.Currency or "Money"
		CASE_RUNTIME.currentCaseCooldown = tonumber(selectedCase.Cooldown) or 0
		CASE_RUNTIME.currentAccentColor = selectedCase.AccentColor or CASE_RUNTIME.THEME.Gold
		CASE_RUNTIME.caseTitleLabel.Text = "КЕЙС: " .. CASE_RUNTIME.currentCaseName
		CASE_RUNTIME.caseTitleLabel.TextColor3 = CASE_RUNTIME.CASE_UI.HeaderText
		CASE_RUNTIME.panelStroke.Color = CASE_RUNTIME.CASE_UI.PanelBorder
		if CASE_RUNTIME.currentCaseCurrency == "Free" and CASE_RUNTIME.selectedOpenCount ~= 1 then
			CASE_RUNTIME.selectedOpenCount = 1
		end
		CASE_RUNTIME.applyCasePanelLayout(CASE_RUNTIME.selectedOpenCount, false)
		CASE_RUNTIME.rebuildCaseContents(CASE_RUNTIME.currentCaseId)
		if not CASE_RUNTIME.isSpinning then
			CASE_RUNTIME.winBanner.TextColor3 = CASE_RUNTIME.THEME.TextMain
			CASE_RUNTIME.refreshOpenButtonState()
			if CASE_RUNTIME.rebuildPreviewLanes then
				CASE_RUNTIME.rebuildPreviewLanes(CASE_RUNTIME.selectedOpenCount, CASE_RUNTIME.currentCaseId)
			end
		end
	end
end)

-- =========================================================================
-- АНИМАЦИЯ РУЛЕТКИ ПРОКРУТКИ (ВИДЕН ИЗНОС НА ВСЕХ КАРТОЧКАХ ПРИ ПРОЛЁТЕ)
-- =========================================================================
CASE_RUNTIME.activePointerConn = nil
function CASE_RUNTIME.stopPointerTracker()
	if CASE_RUNTIME.activePointerConn then
		CASE_RUNTIME.activePointerConn:Disconnect()
		CASE_RUNTIME.activePointerConn = nil
	end
	CASE_RUNTIME.emitSfx("CaseSpinStop")
end

function CASE_RUNTIME.startPointerTracker(laneStrip, pointerFrame, duration)
	CASE_RUNTIME.stopPointerTracker()

	local step = CASE_RUNTIME.CARD_WIDTH + CASE_RUNTIME.CARD_GAP
	local lastCellIndex = nil
	local startClock = os.clock()
	local totalDur = math.max(0.1, tonumber(duration) or 4.2)

	CASE_RUNTIME.activePointerConn = CASE_RUNTIME.RunService.RenderStepped:Connect(function()
		if not laneStrip.Parent or not pointerFrame.Parent or not CASE_RUNTIME.casePanel.Visible then
			CASE_RUNTIME.stopPointerTracker()
			return
		end

		local ptrCenterX = pointerFrame.AbsolutePosition.X + (pointerFrame.AbsoluteSize.X * 0.5)
		local stripLeftX = laneStrip.AbsolutePosition.X
		local localXUnderPointer = ptrCenterX - stripLeftX

		local cellIndex = math.floor(localXUnderPointer / step) + 1
		if cellIndex >= 1 and cellIndex <= CASE_RUNTIME.TOTAL_CARDS then
			if lastCellIndex ~= nil and cellIndex ~= lastCellIndex then
				local progress = math.clamp((os.clock() - startClock) / totalDur, 0, 1)
				CASE_RUNTIME.emitSfx("CaseTick", progress)
			end
			lastCellIndex = cellIndex
		end
	end)
end

function CASE_RUNTIME.createCard(parentStrip, item, index, caseId, cardHeight)
	local h = cardHeight or 160
	local compactMode = (h <= 90)
	local imgH = compactMode and math.max(24, h - 38) or math.max(36, h - 56)

	local card = Instance.new("Frame")
	card.Name = "Card_" .. tostring(index)
	card.Size = UDim2.new(0, CASE_RUNTIME.CARD_WIDTH, 0, h)
	card.Position = UDim2.new(0, (index - 1) * (CASE_RUNTIME.CARD_WIDTH + CASE_RUNTIME.CARD_GAP), 0.5, -math.floor(h * 0.5))
	card.BackgroundColor3 = CASE_RUNTIME.CARD_SURFACE
	card.BorderSizePixel = 0
	card.ClipsDescendants = true
	card.ZIndex = 33
	card.Parent = parentStrip
	CASE_RUNTIME.addCorner(card, compactMode and 8 or 11)

	local rarityColor = CASE_RUNTIME.RarityColors[item.Rarity] or Color3.fromRGB(150, 150, 150)
	CASE_RUNTIME.addRarityBottomGlow(card, rarityColor, card.ZIndex + 1, compactMode and 8 or 11)
	local cardStroke = CASE_RUNTIME.addStroke(card, rarityColor, 1.5, 0.1)
	cardStroke.Name = "RarityStroke"

	CASE_RUNTIME.addSkinImage(card, item, caseId, UDim2.new(1, -10, 0, imgH), UDim2.new(0, 5, 0, 4), 34)
	CASE_RUNTIME.applyWearVisual(card, item, 37, compactMode)
	CASE_RUNTIME.applyMutationVisual(card, item, 38, compactMode)

	local nameLabel = Instance.new("TextLabel")
	nameLabel.Name = "CardName"
	nameLabel.Size = UDim2.new(1, -10, 0, compactMode and 14 or 28)
	nameLabel.Position = UDim2.new(0, 5, 0, imgH + 4)
	nameLabel.BackgroundTransparency = 1
	nameLabel.Font = CASE_RUNTIME.FONT_BOLD
	nameLabel.TextSize = compactMode and 9 or 11
	nameLabel.TextColor3 = CASE_RUNTIME.THEME.TextMain
	nameLabel.TextTruncate = Enum.TextTruncate.AtEnd
	nameLabel.TextWrapped = not compactMode
	nameLabel.TextYAlignment = Enum.TextYAlignment.Center
	nameLabel.Text = item.Name
	nameLabel.ZIndex = 35
	nameLabel.Parent = card

	local wear = CASE_RUNTIME.getWear(item)
	local priceOrRarityLabel = Instance.new("TextLabel")
	priceOrRarityLabel.Name = "BottomMeta"
	priceOrRarityLabel.Size = UDim2.new(1, -10, 0, 14)
	priceOrRarityLabel.Position = UDim2.new(0, 5, 1, -17)
	priceOrRarityLabel.BackgroundTransparency = 1
	priceOrRarityLabel.Font = CASE_RUNTIME.FONT_BOLD
	priceOrRarityLabel.TextSize = compactMode and 10 or 11
	priceOrRarityLabel.TextColor3 = wear and wear.Color or Color3.fromRGB(102, 248, 148)
	priceOrRarityLabel.TextTruncate = Enum.TextTruncate.AtEnd
	local priceStr = "$" .. CASE_RUNTIME.formatCompactMoney(item.Price or 0)
	priceOrRarityLabel.Text = wear and (wear.Short .. " • " .. priceStr) or priceStr
	priceOrRarityLabel.ZIndex = 35
	priceOrRarityLabel.Parent = card
	CASE_RUNTIME.addRarityBottomBar(card, rarityColor, card.ZIndex + 3)

	return card
end

function CASE_RUNTIME.createLaneContainer(parentHolder, laneIndex, lanesCount, laneHeight, laneGap, borderColor)
	local frame = Instance.new("Frame")
	frame.Name = "RouletteLane_" .. tostring(laneIndex)
	frame.Size = UDim2.new(1, 0, 0, laneHeight)
	frame.Position = UDim2.new(0, 0, 0, (laneIndex - 1) * (laneHeight + laneGap))
	frame.BackgroundColor3 = Color3.new(1, 1, 1)
	frame.BorderSizePixel = 0
	frame.ClipsDescendants = true
	frame.ZIndex = 31
	frame.Parent = parentHolder
	CASE_RUNTIME.addCorner(frame, lanesCount > 1 and 11 or 16)
	CASE_RUNTIME.addGradient(frame, CASE_RUNTIME.CASE_UI.ReelSurface, Color3.fromRGB(8, 15, 27), 90)
	CASE_RUNTIME.addStroke(frame, CASE_RUNTIME.CASE_UI.ReelBorder, lanesCount > 1 and 1.6 or 2, 0.08)

	local laneStrip = Instance.new("Frame")
	laneStrip.Name = "Strip"
	laneStrip.Size = UDim2.new(0, CASE_RUNTIME.TOTAL_CARDS * (CASE_RUNTIME.CARD_WIDTH + CASE_RUNTIME.CARD_GAP) + 32, 1, 0)
	laneStrip.Position = UDim2.new(0, 0, 0, 0)
	laneStrip.BackgroundTransparency = 1
	laneStrip.ZIndex = 32
	laneStrip.Parent = frame

	local function makeEdgeFade(name, position, transparencySequence)
		local fade = Instance.new("Frame")
		fade.Name = name
		fade.Size = UDim2.new(0, 48, 1, 0)
		fade.Position = position
		fade.BackgroundColor3 = Color3.fromRGB(10, 15, 26) -- #0A0F1A
		fade.BackgroundTransparency = 0
		fade.BorderSizePixel = 0
		fade.Active = false
		fade.Selectable = false
		fade.ZIndex = 36
		fade.Parent = frame
		local gradient = Instance.new("UIGradient")
		gradient.Rotation = 0
		gradient.Transparency = NumberSequence.new(transparencySequence)
		gradient.Parent = fade
		return fade
	end
	makeEdgeFade("ReelLeftEdgeFade", UDim2.new(0, 0, 0, 0), {
		NumberSequenceKeypoint.new(0, 0.2),
		NumberSequenceKeypoint.new(0.52, 0.56),
		NumberSequenceKeypoint.new(1, 1),
	})
	makeEdgeFade("ReelRightEdgeFade", UDim2.new(1, -48, 0, 0), {
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.48, 0.56),
		NumberSequenceKeypoint.new(1, 0.2),
	})

	local ptr = Instance.new("Frame")
	ptr.Name = "Pointer"
	ptr.Size = UDim2.new(0, 2, 1, 0)
	ptr.Position = UDim2.new(0.5, -1, 0, 0)
	ptr.BackgroundColor3 = Color3.fromRGB(255, 197, 65)
	ptr.BackgroundTransparency = 0.12
	ptr.BorderSizePixel = 0
	ptr.ZIndex = 36
	ptr.Parent = frame

	local function makePointerTip(name, symbol, position, anchorPoint)
		local tip = Instance.new("TextLabel")
		tip.Name = name
		tip.AnchorPoint = anchorPoint
		tip.Size = UDim2.new(0, 28, 0, 22)
		tip.Position = position
		tip.BackgroundTransparency = 1
		tip.Font = CASE_RUNTIME.FONT_BLACK
		tip.Text = symbol
		tip.TextSize = 24
		tip.TextColor3 = Color3.fromRGB(255, 200, 73)
		tip.TextStrokeColor3 = Color3.fromRGB(116, 71, 21)
		tip.TextStrokeTransparency = 0.22
		tip.ZIndex = 37
		tip.Parent = frame
		return tip
	end
	makePointerTip("PointerTopTip", "▼", UDim2.new(0.5, 0, 0, -1), Vector2.new(0.5, 0))
	makePointerTip("PointerBottomTip", "▲", UDim2.new(0.5, 0, 1, 1), Vector2.new(0.5, 1))

	return frame, laneStrip, ptr
end

CASE_RUNTIME.rebuildPreviewLanes = function(count, caseId)
	if CASE_RUNTIME.isSpinning then return end
	local lanesCount = math.clamp(tonumber(count) or 1, 1, 3)
	local preset = CASE_RUNTIME.CASE_LAYOUT_PRESETS[lanesCount] or CASE_RUNTIME.CASE_LAYOUT_PRESETS[1]
	local holderWidth = preset.PanelW - (CASE_RUNTIME.CASE_CONTENT_MARGIN * 2)
	local laneHeight = preset.LaneH
	local laneGap = preset.LaneGap
	local cardHeight = preset.CardH

	CASE_RUNTIME.reelsHolder:ClearAllChildren()

	local caseObj = CASE_RUNTIME.CasesData.GetCaseById(caseId)
	local items = (caseObj and caseObj.Items and #caseObj.Items > 0) and caseObj.Items or nil
	local visibleCardsCount = math.ceil(holderWidth / (CASE_RUNTIME.CARD_WIDTH + CASE_RUNTIME.CARD_GAP)) + 4

	for lane = 1, lanesCount do
		local _, laneStrip = CASE_RUNTIME.createLaneContainer(
			CASE_RUNTIME.reelsHolder,
			lane,
			lanesCount,
			laneHeight,
			laneGap,
			CASE_RUNTIME.currentAccentColor
		)

		if items then
			for i = 1, visibleCardsCount do
				local sampleItem = items[((i + lane * 2 - 1) % #items) + 1]
				local previewWearId = CASE_RUNTIME.WEAR_ORDER[((i + lane) % #CASE_RUNTIME.WEAR_ORDER) + 1]
				CASE_RUNTIME.createCard(laneStrip, CASE_RUNTIME.makePreviewItemWithWear(sampleItem, previewWearId), i, caseId, cardHeight)
			end
		end
	end
end

function CASE_RUNTIME.highlightWonCard(card, item)
	if not card or not card.Parent or not item then return end

	local mutation = CASE_RUNTIME.getMutation(item)
	local wear = CASE_RUNTIME.getWear(item)
	local rarityColor = CASE_RUNTIME.RarityColors[item.Rarity] or CASE_RUNTIME.THEME.Gold
	local accentColor = mutation and mutation.Color or (wear and wear.Color or rarityColor)
	local wearPrefix = wear and (wear.Short .. " • ") or ""
	local priceText = wearPrefix .. "$" .. CASE_RUNTIME.formatCompactMoney(item.Price or 0)

	card.BackgroundColor3 = CASE_RUNTIME.CARD_SURFACE
	local glow = card:FindFirstChild("RarityBottomGlow")
	if glow and glow:IsA("Frame") then
		glow.BackgroundColor3 = accentColor
	end
	local rStroke = card:FindFirstChild("RarityStroke")
	if rStroke and rStroke:IsA("UIStroke") then
		rStroke.Color = rarityColor
		rStroke.Thickness = 1.5
		rStroke.Transparency = 0
	end

	local bottomMeta = card:FindFirstChild("BottomMeta")
	if bottomMeta and bottomMeta:IsA("TextLabel") then
		bottomMeta.Text = priceText
		bottomMeta.TextColor3 = Color3.fromRGB(110, 255, 156)
		bottomMeta.TextSize = 11
	end
end

-- Индикатор привязан к подтверждённому сервером клику, а не к попытке клика.
-- Отдельный ScreenGui не обрезается окнами и не захватывает ввод.
CASE_RUNTIME.ClickFeedback = {
	pending = {}, nextId = 0, active = {}, lastAttempt = -math.huge,
	gui = Instance.new("ScreenGui"),
}
CASE_RUNTIME.ClickFeedback.gui.Name = "ClickRewardFeedback"
CASE_RUNTIME.ClickFeedback.gui.IgnoreGuiInset = true
CASE_RUNTIME.ClickFeedback.gui.ResetOnSpawn = false
CASE_RUNTIME.ClickFeedback.gui.DisplayOrder = 200
CASE_RUNTIME.ClickFeedback.gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
CASE_RUNTIME.ClickFeedback.gui.Parent = CASE_RUNTIME.player:WaitForChild("PlayerGui")

function CASE_RUNTIME.ClickFeedback.show(position, amount)
	-- При сетевых задержках подтверждения могут прийти пачкой: ограничиваем
	-- число видимых индикаторов, не затрагивая уже начисленную валюту.
	local active = CASE_RUNTIME.ClickFeedback.active
	while #active >= 16 do
		local oldest = table.remove(active, 1)
		if oldest and oldest.Parent then oldest:Destroy() end
	end
	local indicator = Instance.new("TextLabel")
	indicator.Name = "RewardPopup"
	indicator.AnchorPoint = Vector2.new(.5, .5)
	indicator.Size = UDim2.fromOffset(110, 38)
	local start = UDim2.fromOffset(position.X + math.random(-15, 15), position.Y)
	indicator.Position = start
	indicator.BackgroundTransparency = 1
	indicator.BorderSizePixel = 0
	indicator.Font = Enum.Font.GothamBlack
	indicator.TextSize = 22
	indicator.Text = "+" .. tostring(amount) .. "$"
	indicator.TextColor3 = Color3.fromRGB(255, 222, 112)
	indicator.TextWrapped = false
	indicator.Active = false
	indicator.ZIndex = 200
	indicator.Parent = CASE_RUNTIME.ClickFeedback.gui
	table.insert(active, indicator)
	local outline = Instance.new("UIStroke")
	outline.Color = Color3.fromRGB(58, 34, 11)
	outline.Thickness = 1.5
	outline.Transparency = .12
	outline.Parent = indicator
	local pop = Instance.new("UIScale")
	pop.Scale = .68
	pop.Parent = indicator
	CASE_RUNTIME.TweenService:Create(pop, TweenInfo.new(.12, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {Scale = 1.13}):Play()
	task.delay(.12, function()
		if pop.Parent then CASE_RUNTIME.TweenService:Create(pop, TweenInfo.new(.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {Scale = 1}):Play() end
	end)
	local flight = CASE_RUNTIME.TweenService:Create(indicator, TweenInfo.new(.75, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {Position = start - UDim2.fromOffset(0, 64)})
	flight:Play()
	CASE_RUNTIME.TweenService:Create(indicator, TweenInfo.new(.47, Enum.EasingStyle.Quad, Enum.EasingDirection.In, 0, false, .28), {TextTransparency = 1}):Play()
	CASE_RUNTIME.TweenService:Create(outline, TweenInfo.new(.47, Enum.EasingStyle.Quad, Enum.EasingDirection.In, 0, false, .28), {Transparency = 1}):Play()
	flight.Completed:Connect(function()
		local index = table.find(active, indicator)
		if index then table.remove(active, index) end
		indicator:Destroy()
	end)
end

CASE_RUNTIME.EarnMoneyEvent.OnClientEvent:Connect(function(clickId, amount)
	if typeof(clickId) ~= "number" then return end
	local pending = CASE_RUNTIME.ClickFeedback.pending[clickId]
	if not pending then return end
	CASE_RUNTIME.ClickFeedback.pending[clickId] = nil
	if typeof(amount) ~= "number" or amount <= 0 then return end
	CASE_RUNTIME.ClickFeedback.show(pending, amount)
end)

-- Только обычный клик мышью/касание игры, не ввод в текст или обработанный GUI.
-- Проверка частоты и начисление денег выполняются исключительно на сервере.
CASE_RUNTIME.UserInputService.InputBegan:Connect(function(input, processed)
	if processed or CASE_RUNTIME.UserInputService:GetFocusedTextBox() then return end
	if input.UserInputType ~= Enum.UserInputType.MouseButton1 and input.UserInputType ~= Enum.UserInputType.Touch then return end
	local feedback = CASE_RUNTIME.ClickFeedback
	local now = os.clock()
	if now - feedback.lastAttempt < 0.08 then return end
	feedback.lastAttempt = now
	local position
	if input.UserInputType == Enum.UserInputType.Touch then
		position = Vector2.new(input.Position.X, input.Position.Y)
	else
		position = CASE_RUNTIME.UserInputService:GetMouseLocation()
	end
	feedback.nextId = (feedback.nextId % 2000000000) + 1
	local clickId = feedback.nextId
	feedback.pending[clickId] = position
	-- Не подтверждённые попытки удаляются, в том числе при сетевой ошибке.
	task.delay(5, function() feedback.pending[clickId] = nil end)
	CASE_RUNTIME.EarnMoneyEvent:FireServer(clickId)
end)

function CASE_RUNTIME.triggerCaseSpin()
	if CASE_RUNTIME.isSpinning then return end

	-- Быстрая проверка баланса на клиенте нужна только для понятной обратной
	-- связи. Серверная проверка в CaseServer остаётся обязательной и главной.
	if CASE_RUNTIME.currentCaseCurrency ~= "Free" then
		local leaderstats = CASE_RUNTIME.player:FindFirstChild("leaderstats")
		local statName = CASE_RUNTIME.currentCaseCurrency == "Crystals" and "Crystals" or "Money"
		local balanceStat = leaderstats and leaderstats:FindFirstChild(statName)
		if balanceStat then
			local basePrice = math.max(0, math.floor(tonumber(CASE_RUNTIME.currentCasePrice) or 0))
			local discount = CASE_RUNTIME.Chrome.activeCaseDiscount()
			local unitPrice = math.max(1, math.floor(basePrice * (1 - discount) + 0.5))
			local totalPrice = unitPrice * CASE_RUNTIME.selectedOpenCount
			if (tonumber(balanceStat.Value) or 0) < totalPrice then
				CASE_RUNTIME.autoSpinRemembered = false
				CASE_RUNTIME.setAutoSpin(false)
				CASE_RUNTIME.refreshOpenButtonState()
				CASE_RUNTIME.resultPill.Visible = true
				CASE_RUNTIME.winBanner.TextColor3 = Color3.fromRGB(255, 102, 102)
				if CASE_RUNTIME.currentCaseCurrency == "Crystals" then
					CASE_RUNTIME.winBanner.Text = "Недостаточно кристаллов! Нужно " .. totalPrice .. " ♦"
				else
					CASE_RUNTIME.winBanner.Text = "Недостаточно монет! Нужно " .. totalPrice .. "$"
				end
				return
			end
		end
	end

	-- Новый прокрут — старое окно дропа убираем принудительно
	if CASE_RUNTIME.UnboxFx.Reveal.Visible then
		CASE_RUNTIME.UnboxFx.Hide(true)
	end
	if not CASE_RUNTIME.isCaseMinimized then
		CASE_RUNTIME.selectorModal.Visible = false
		-- [FIX 15] Фоновый автопрокрут не имеет права закрывать инвентарь игрока.
		if not CASE_RUNTIME.autoSpinEnabled then
			CASE_RUNTIME.invModal.Visible = false
		end
	end
	CASE_RUNTIME.spinGeneration += 1
	local myGen = CASE_RUNTIME.spinGeneration
	CASE_RUNTIME.isSpinning = true
	CASE_RUNTIME.resultPill.Visible = false
	CASE_RUNTIME.winBanner.TextColor3 = CASE_RUNTIME.THEME.TextMain
	CASE_RUNTIME.winBanner.Text = "Открываем кейс..."
	CASE_RUNTIME.refreshOpenButtonState()
	CASE_RUNTIME.OpenCaseEvent:FireServer(CASE_RUNTIME.selectedOpenCount)

	task.delay(6.0, function()
		if CASE_RUNTIME.isSpinning and CASE_RUNTIME.spinGeneration == myGen then
			CASE_RUNTIME.stopPointerTracker()
			CASE_RUNTIME.isSpinning = false
			CASE_RUNTIME.autoSpinRemembered = false -- сервер не ответил → АВТО сбрасываем совсем
			CASE_RUNTIME.setAutoSpin(false)
			CASE_RUNTIME.refreshOpenButtonState()
		end
	end)
end

CASE_RUNTIME.openBtn.MouseButton1Click:Connect(CASE_RUNTIME.triggerCaseSpin)

CASE_RUNTIME.autoSpinBtn.MouseButton1Click:Connect(function()
	if CASE_RUNTIME.autoSpinEnabled then
		CASE_RUNTIME.autoSpinRemembered = false -- игрок сам выключил → забываем
		CASE_RUNTIME.setAutoSpin(false)
	else
		if CASE_RUNTIME.currentCaseCurrency == "Free" then
			CASE_RUNTIME.resultPill.Visible = true
			CASE_RUNTIME.winBanner.TextColor3 = Color3.fromRGB(255, 195, 85)
			CASE_RUNTIME.winBanner.Text = "Автопрокрут недоступен для бесплатного кейса."
			return
		end
		CASE_RUNTIME.setAutoSpin(true)
		if not CASE_RUNTIME.isSpinning then
			CASE_RUNTIME.triggerCaseSpin()
		end
	end
end)

CASE_RUNTIME.OpenCaseEvent.OnClientEvent:Connect(function(wonData, dataOrError, meta)
	CASE_RUNTIME.spinGeneration += 1
	local myGen = CASE_RUNTIME.spinGeneration

	if not wonData then
		CASE_RUNTIME.stopPointerTracker()
		CASE_RUNTIME.isSpinning = false
		CASE_RUNTIME.autoSpinRemembered = false -- прокрут не прошёл → АВТО сбрасываем совсем
		CASE_RUNTIME.setAutoSpin(false)
		-- Сначала обновляем кнопку: эта функция также перезаписывает winBanner.
		CASE_RUNTIME.refreshOpenButtonState()
		if CASE_RUNTIME.rebuildPreviewLanes then
			CASE_RUNTIME.rebuildPreviewLanes(CASE_RUNTIME.selectedOpenCount, CASE_RUNTIME.currentCaseId)
		end
		-- Показываем ответ сервера ПОСЛЕ обновления интерфейса.
		CASE_RUNTIME.resultPill.Visible = true
		CASE_RUNTIME.winBanner.TextColor3 = Color3.fromRGB(255, 102, 102)
		CASE_RUNTIME.winBanner.Text = tostring(dataOrError or "Не удалось открыть кейс.")
		return
	end

	local wonList = (typeof(wonData) == "table" and wonData[1] ~= nil) and wonData or { wonData }
	local lanesCount = math.clamp(#wonList, 1, 3)
	local allItems = dataOrError
	meta = typeof(meta) == "table" and meta or {}

	CASE_RUNTIME.selectedOpenCount = lanesCount
	CASE_RUNTIME.updateModeButtonsVisual()
	CASE_RUNTIME.applyCasePanelLayout(lanesCount, false)

	CASE_RUNTIME.stopPointerTracker()
	CASE_RUNTIME.reelsHolder:ClearAllChildren()

	local preset = CASE_RUNTIME.CASE_LAYOUT_PRESETS[lanesCount] or CASE_RUNTIME.CASE_LAYOUT_PRESETS[1]
	local holderWidth = preset.PanelW - (CASE_RUNTIME.CASE_CONTENT_MARGIN * 2)
	local laneHeight = preset.LaneH
	local laneGap = preset.LaneGap
	local cardHeight = preset.CardH
	local reelHalfWidth = holderWidth * 0.5
	local cardCenter = (CASE_RUNTIME.WIN_INDEX - 1) * (CASE_RUNTIME.CARD_WIDTH + CASE_RUNTIME.CARD_GAP) + (CASE_RUNTIME.CARD_WIDTH * 0.5)
	local maxJitter = math.floor(CASE_RUNTIME.CARD_WIDTH * 0.22)

	-- [FIX 15] Если окно кейсов скрыто (инвентарь/каталог/свёрнуто) — витрину
	-- никто не смотрит, поэтому не ждём полную анимацию.
	local backgroundSpin = (not CASE_RUNTIME.casePanel.Visible) and (not CASE_RUNTIME.isCaseMinimized)
	local spinDuration = backgroundSpin and 0.35
		or (CASE_RUNTIME.isCaseMinimized and 0.9 or (CASE_RUNTIME.autoSpinEnabled and 2.6 or 4.5))
	local wonCards = {}

	local poolItems = (typeof(allItems) == "table" and #allItems > 0) and allItems or wonList

	for lane = 1, lanesCount do
		local laneDur = spinDuration + (lane - 1) * 0.14
		local _, laneStrip, ptr = CASE_RUNTIME.createLaneContainer(
			CASE_RUNTIME.reelsHolder,
			lane,
			lanesCount,
			laneHeight,
			laneGap,
			CASE_RUNTIME.currentAccentColor
		)

		local targetItem = wonList[lane]
		for i = 1, CASE_RUNTIME.TOTAL_CARDS do
			local itemData
			if i == CASE_RUNTIME.WIN_INDEX then
				itemData = targetItem
			else
				local rawFiller = poolItems[math.random(1, #poolItems)]
				local randomWearId = CASE_RUNTIME.WEAR_ORDER[math.random(1, #CASE_RUNTIME.WEAR_ORDER)]
				itemData = CASE_RUNTIME.makePreviewItemWithWear(rawFiller, randomWearId)
			end
			local card = CASE_RUNTIME.createCard(laneStrip, itemData, i, CASE_RUNTIME.currentCaseId, cardHeight)
			if i == CASE_RUNTIME.WIN_INDEX then
				wonCards[lane] = { Card = card, Item = targetItem }
			end
		end

		local targetX = reelHalfWidth - cardCenter + math.random(-maxJitter, maxJitter)
		local tweenInfo = TweenInfo.new(laneDur, Enum.EasingStyle.Quart, Enum.EasingDirection.Out)
		local tween = CASE_RUNTIME.TweenService:Create(laneStrip, tweenInfo, { Position = UDim2.new(0, targetX, 0, 0) })
		tween:Play()

		if lane == 1 and CASE_RUNTIME.casePanel.Visible then
			CASE_RUNTIME.startPointerTracker(laneStrip, ptr, laneDur)
		end
	end

	task.wait(spinDuration + (lanesCount - 1) * 0.14 + 0.05)
	if myGen ~= CASE_RUNTIME.spinGeneration then return end

	CASE_RUNTIME.stopPointerTracker()

	for lane = 1, lanesCount do
		local entry = wonCards[lane]
		if entry then
			CASE_RUNTIME.highlightWonCard(entry.Card, entry.Item)
		end
	end

	CASE_RUNTIME.resultPill.Visible = true
	local autoSoldCount = tonumber(meta.AutoSoldCount) or 0
	local autoSoldMoney = tonumber(meta.AutoSoldMoney) or 0
	local autoSoldSuffix = autoSoldCount > 0 and string.format("  |  ♻️ Автопродано (%d): +$%s", autoSoldCount, CASE_RUNTIME.formatCompactMoney(autoSoldMoney)) or ""

	if lanesCount == 1 then
		local wonItem = wonList[1]
		local wonMutation = CASE_RUNTIME.getMutation(wonItem)
		local wonWear = CASE_RUNTIME.getWear(wonItem)
		CASE_RUNTIME.winBanner.TextColor3 = wonMutation and wonMutation.Color or (wonWear and wonWear.Color or (CASE_RUNTIME.RarityColors[wonItem.Rarity] or CASE_RUNTIME.THEME.TextMain))
		local bonusText = CASE_RUNTIME.currentCaseId == "FreeDaily" and " + 1 ♦" or ""
		local wearText = wonWear and (" [" .. wonWear.Short .. "]") or ""
		if wonMutation then
			CASE_RUNTIME.winBanner.Text = "✦ " .. wonMutation.Name .. " ×" .. tostring(wonMutation.Multiplier) .. " — " .. wonItem.Name .. wearText .. " ($" .. CASE_RUNTIME.formatCompactMoney(wonItem.Price) .. bonusText .. ")" .. autoSoldSuffix
		else
			CASE_RUNTIME.winBanner.Text = "ВЫПАЛО: " .. wonItem.Name .. wearText .. " ($" .. CASE_RUNTIME.formatCompactMoney(wonItem.Price) .. bonusText .. ")" .. autoSoldSuffix
		end
	else
		local bestItem = wonList[1]
		local totalWinPrice = 0
		for _, it in ipairs(wonList) do
			totalWinPrice += math.max(0, tonumber(it.Price) or 0)
			if (tonumber(it.Price) or 0) > (tonumber(bestItem.Price) or 0) then
				bestItem = it
			end
		end
		local bestMut = CASE_RUNTIME.getMutation(bestItem)
		local bestWear = CASE_RUNTIME.getWear(bestItem)
		local bestWearTag = bestWear and (" [" .. bestWear.Short .. "]") or ""
		CASE_RUNTIME.winBanner.TextColor3 = bestMut and bestMut.Color or (bestWear and bestWear.Color or (CASE_RUNTIME.RarityColors[bestItem.Rarity] or CASE_RUNTIME.THEME.Gold))
		CASE_RUNTIME.winBanner.Text = string.format("×%d ЛУЧШИЙ: %s%s ($%s)  •  Сумма: $%s%s", lanesCount, bestItem.Name, bestWearTag, CASE_RUNTIME.formatCompactMoney(bestItem.Price), CASE_RUNTIME.formatCompactMoney(totalWinPrice), autoSoldSuffix)
	end

	if CASE_RUNTIME.isCaseMinimized and CASE_RUNTIME.showMiniDropFeed then
		CASE_RUNTIME.showMiniDropFeed(wonList, CASE_RUNTIME.currentCaseId, autoSoldSuffix)
	end

	-- ⭐ ОКНО ВЫПАВШЕГО СКИНА ПО ЦЕНТРУ РУЛЕТКИ
	-- Показываем только когда панель кейса на экране (в свёрнутом режиме есть мини-фид).
	if CASE_RUNTIME.casePanel.Visible then
		-- Показываем ВСЕ выпавшие скины (1..3 медальона), а не только один
		CASE_RUNTIME.UnboxFx.Show(wonList, CASE_RUNTIME.currentCaseId)
	end

	CASE_RUNTIME.isSpinning = false
	CASE_RUNTIME.refreshOpenButtonState()

	-- [FIX 15] ГЛАВНАЯ ПРИЧИНА БАГА: здесь стояло условие
	--   autoSpinEnabled and (casePanel.Visible or isCaseMinimized)
	-- Скрыл окно кейсов / открыл инвентарь — цепочка обрывалась и больше
	-- никогда не возобновлялась (setAutoSpin(false) вызывался выше).
	-- Теперь цикл живёт в фоне и не зависит от того, какое окно открыто.
	if CASE_RUNTIME.autoSpinEnabled then
		local onScreen = CASE_RUNTIME.casePanel.Visible
		-- витрина дропа держится 1.5 с — ждём её только там, где её видно
		local nextDelay = onScreen and 1.95 or (CASE_RUNTIME.isCaseMinimized and 3.1 or 2.0)

		-- Защита от двух петель: новое продолжение отменяет все предыдущие.
		CASE_RUNTIME.autoSpinNextToken = (CASE_RUNTIME.autoSpinNextToken or 0) + 1
		local myNext = CASE_RUNTIME.autoSpinNextToken

		task.delay(nextDelay, function()
			if myNext ~= CASE_RUNTIME.autoSpinNextToken then return end -- цепочку заменили
			if myGen ~= CASE_RUNTIME.spinGeneration then return end -- прокрут отменён
			if not CASE_RUNTIME.autoSpinEnabled then return end -- игрок выключил АВТО
			if CASE_RUNTIME.isSpinning then return end -- уже крутит кто-то другой
			CASE_RUNTIME.triggerCaseSpin()
		end)
	end
end)

-- =========================================================================
-- АДМИН-ПАНЕЛЬ (ВСТРОЕНА В ЕДИНЫЙ МЕНЕДЖЕР ОКОН БЕЗ ПЕРЕКРЫТИЙ)
-- =========================================================================
CASE_RUNTIME.ADMIN_USER_IDS = {
	[9335780533] = true,
	[1307447529] = true,
}
if CASE_RUNTIME.ADMIN_USER_IDS[CASE_RUNTIME.player.UserId] then
	--[[ Тело админ-панели вынесено в отдельную функцию.
		ПРИЧИНА: в главной части CaseClient почти 200 локальных переменных —
		это жёсткий предел Luau. Внутри этого блока предел превышался уже
		от пары новых строк («Out of local registers»), и Roblox не запустил
		бы ВЕСЬ скрипт кейсов. У функции свой запас в 200 регистров,
		внешние переменные она видит как обычно. Вызов синхронный —
		поведение то же, что было. ]]
	local function buildAdminPanel()
		local AdminCommandEvent = CASE_RUNTIME.ReplicatedStorage:WaitForChild("AdminCommandEvent")
		local GlobalAdminRequest = CASE_RUNTIME.ReplicatedStorage:WaitForChild("GlobalAdminRequest")

		local adminButton = Instance.new("TextButton")
		adminButton.Name = "AdminOpenButton"
		-- ADMIND PRO: раньше стояла справа сверху (1,-18, 0,18) — ровно там,
		-- где начинается колонка меню, и на невысоких экранах они наезжали.
		-- Переносим в ЛЕВЫЙ ВЕРХНИЙ угол: там пусто, и кнопка не спорит
		-- с правой колонкой ни на одном разрешении.
		adminButton.AnchorPoint = Vector2.new(0, 0)
		--[[ ADMIN PRO — под панелью Roblox.

			БЫЛ БАГ: кнопка стояла на жёстких 18px от верха, а панель Roblox
			(меню, чат, микрофон) занимает 36px на десктопе и до 58px на
			телефоне — ADMIN PRO уходила под неё.

			Теперь позиция считается от реальной высоты панели.
		]]
		local ADMIN_GAP = 10
		local function adminSafeTop()
			if CASE_RUNTIME.ResponsiveUI and type(CASE_RUNTIME.ResponsiveUI.SafeTop) == "function" then
				local ok, top = pcall(CASE_RUNTIME.ResponsiveUI.SafeTop, ADMIN_GAP)
				if ok and type(top) == "number" and top > 0 then return top end
			end
			local inset = 0
			pcall(function()
				local v = game:GetService("GuiService"):GetGuiInset()
				if v and v.Y then inset = v.Y end
			end)
			return math.max(inset, 36) + ADMIN_GAP
		end

		adminButton.Size = UDim2.new(0, 138, 0, 38)

		--[[ ПОЗИЦИЯ ADMIN PRO БЕЗ ПЕРЕСЕЧЕНИЙ.

			На широких экранах кнопка остаётся слева под панелью Roblox.
			На узких экранах баннер события занимает почти всю ширину, поэтому
			ADMIN PRO опускается под него и под кнопку «КОНТРАКТЫ И ДЕНЬ».
			Так верх экрана становится аккуратным вертикальным стеком, а не
			кучей перекрывающихся элементов.
		]]
		-- баннер события из LiveEngagementClient (другой ScreenGui, без масштаба)
		local function liveBanner()
			local pg = CASE_RUNTIME.player:FindFirstChild("PlayerGui")
			local lg = pg and pg:FindFirstChild("LiveEngagementGui")
			local b = lg and lg:FindFirstChild("LiveEventBanner")
			if b and b:IsA("GuiObject") and b.Visible and b.AbsoluteSize.X > 0 then
				return b
			end
			return nil
		end

		-- свой компенсирующий масштаб (как у HUD): на экране кнопка = 138×38 × chromeK
		local adminChromeScale = Instance.new("UIScale")
		adminChromeScale.Name = "ChromeFix"
		adminChromeScale.Parent = adminButton

		local function layoutAdminButton()
			local w, h = CASE_RUNTIME.Chrome.guiSize()
			if w <= 0 or h <= 0 then return end
			local sc = math.max(CASE_RUNTIME.uiScale.Scale, 0.05)
			local k = CASE_RUNTIME.Chrome.k()
			adminChromeScale.Scale = k / sc

			--[[ ВСЁ В ЭКРАННЫХ ПИКСЕЛЯХ. Баннер события и «КОНТРАКТЫ И ДЕНЬ»
				живут в GUI без масштаба (LiveEngagementClient), поэтому сравниваем
				с ними именно экранные координаты. Раньше здесь не учитывался
				uiScale: на телефоне (0.45) кнопка вставала на 31px — ПОД панель
				Roblox — и налезала на баннер. ]]
			local topY = adminSafeTop()
			local adminLeft = 18
			local adminRight = adminLeft + 138 * k
			local adminH = 38 * k

			-- Настоящий прямоугольник баннера (он может сдвигаться влево, чтобы
			-- не заезжать под колонку меню). Если баннера нет — считаем по формуле.
			local bannerL, bannerT, bannerR, bannerB
			local banner = liveBanner()
			if banner then
				local p = banner.AbsolutePosition - CASE_RUNTIME.screenGui.AbsolutePosition
				local sz = banner.AbsoluteSize
				bannerL, bannerT, bannerR, bannerB = p.X, p.Y, p.X + sz.X, p.Y + sz.Y
			else
				local bannerW = math.min(440, math.floor(w * 0.92))
				bannerT = topY + 4 -- SafeTop(14) против SafeTop(10) у кнопки
				bannerB = bannerT + ((h < 430) and 42 or 52)
				bannerL = (w - bannerW) / 2
				bannerR = bannerL + bannerW
			end

			local overlapsBanner = bannerL < adminRight and bannerR > adminLeft
				and topY < bannerB and (topY + adminH) > bannerT

			local y = topY
			if overlapsBanner then
				-- под баннером и под «КОНТРАКТЫ И ДЕНЬ» (46px + зазоры по 10)
				y = bannerB + 10 + 46 + 10
			end

			-- смещение внутри GUI умножается на uiScale → делим
			adminButton.Position = UDim2.new(0, adminLeft / sc, 0, y / sc)
		end
		CASE_RUNTIME.Chrome.on(layoutAdminButton)
		-- баннер раскладывается в своём скрипте — следим за ним
		task.spawn(function()
			local pg = CASE_RUNTIME.player:WaitForChild("PlayerGui")
			local lg = pg:WaitForChild("LiveEngagementGui", 30)
			local b = lg and lg:WaitForChild("LiveEventBanner", 10)
			if b then
				b:GetPropertyChangedSignal("AbsolutePosition"):Connect(layoutAdminButton)
				b:GetPropertyChangedSignal("AbsoluteSize"):Connect(layoutAdminButton)
				layoutAdminButton()
			end
		end)

		layoutAdminButton()
		task.defer(function()
			local cam = workspace.CurrentCamera
			if cam then
				cam:GetPropertyChangedSignal("ViewportSize"):Connect(layoutAdminButton)
			end
		end)
		adminButton.BackgroundColor3 = CASE_RUNTIME.THEME.Purple
		adminButton.BorderSizePixel = 0
		adminButton.Font = CASE_RUNTIME.FONT_BOLD
		adminButton.Text = "⚙ ADMIN PRO"
		adminButton.TextSize = 14
		adminButton.TextColor3 = CASE_RUNTIME.THEME.TextMain
		adminButton.ZIndex = 15
		adminButton.Parent = CASE_RUNTIME.screenGui
		CASE_RUNTIME.addCorner(adminButton, 10)
		CASE_RUNTIME.addStroke(adminButton, Color3.fromRGB(215, 175, 255), 1.5, 0.15)
		CASE_RUNTIME.bindHover(adminButton, CASE_RUNTIME.THEME.Purple, Color3.fromRGB(160, 96, 240))
		CASE_RUNTIME.adminButtonRef = adminButton

		local adminPanel = Instance.new("Frame")
		adminPanel.Name = "AdminPanelPro"
		adminPanel.AnchorPoint = Vector2.new(0.5, 0.5)
		adminPanel.Position = UDim2.new(0.5, 0, 0.5, 0)
		adminPanel.Size = UDim2.new(0, 568, 0, 504)
		adminPanel.BackgroundColor3 = CASE_RUNTIME.THEME.BgDeep
		adminPanel.BackgroundTransparency = CASE_RUNTIME.THEME.GlassPanel
		adminPanel.BorderSizePixel = 0
		adminPanel.Visible = false
		adminPanel.ZIndex = 40
		adminPanel.Parent = CASE_RUNTIME.screenGui
		CASE_RUNTIME.addCorner(adminPanel, 16)
		CASE_RUNTIME.addStroke(adminPanel, Color3.fromRGB(168, 118, 255), 2, 0.08)
		CASE_RUNTIME.adminPanelRef = adminPanel

		local title = Instance.new("TextLabel")
		title.Size = UDim2.new(1, -64, 0, 38)
		title.Position = UDim2.new(0, 18, 0, 10)
		title.BackgroundTransparency = 1
		title.Font = CASE_RUNTIME.FONT_BLACK
		title.Text = "👑 ГЛОБАЛЬНАЯ АДМИН-ПАНЕЛЬ"
		title.TextSize = 18
		title.TextColor3 = Color3.fromRGB(240, 225, 255)
		title.TextXAlignment = Enum.TextXAlignment.Left
		title.ZIndex = 41
		title.Parent = adminPanel

		local closeBtnAdmin = Instance.new("TextButton")
		closeBtnAdmin.Size = UDim2.new(0, 32, 0, 32)
		closeBtnAdmin.Position = UDim2.new(1, -46, 0, 12)
		closeBtnAdmin.BackgroundColor3 = CASE_RUNTIME.THEME.Red
		closeBtnAdmin.BorderSizePixel = 0
		closeBtnAdmin.Font = CASE_RUNTIME.FONT_BOLD
		closeBtnAdmin.Text = "X"
		closeBtnAdmin.TextSize = 16
		closeBtnAdmin.TextColor3 = CASE_RUNTIME.THEME.TextMain
		closeBtnAdmin.ZIndex = 42
		closeBtnAdmin.Parent = adminPanel
		CASE_RUNTIME.addCorner(closeBtnAdmin, 8)
		CASE_RUNTIME.bindHover(closeBtnAdmin, CASE_RUNTIME.THEME.Red, Color3.fromRGB(235, 78, 84))

		local statusLbl = Instance.new("TextLabel")
		statusLbl.Size = UDim2.new(1, -36, 0, 22)
		statusLbl.Position = UDim2.new(0, 18, 1, -28)
		statusLbl.BackgroundTransparency = 1
		statusLbl.Font = CASE_RUNTIME.FONT_BOLD
		statusLbl.Text = "Готово к управлению всеми серверами."
		statusLbl.TextSize = 12
		statusLbl.TextTruncate = Enum.TextTruncate.AtEnd
		statusLbl.TextColor3 = Color3.fromRGB(135, 245, 175)
		statusLbl.TextXAlignment = Enum.TextXAlignment.Left
		statusLbl.ZIndex = 42
		statusLbl.Parent = adminPanel

		local tabBar = Instance.new("Frame")
		tabBar.Size = UDim2.new(1, -36, 0, 34)
		tabBar.Position = UDim2.new(0, 18, 0, 52)
		tabBar.BackgroundTransparency = 1
		tabBar.ZIndex = 41
		tabBar.Parent = adminPanel

		local pages = {}
		local tabButtons = {}
		local tabNames = { "Ивенты", "Бусты всем", "Экран и опросы", "Валюта и удача" }

		local function selectTab(idx)
			for i, page in ipairs(pages) do
				page.Visible = (i == idx)
				tabButtons[i].BackgroundColor3 = (i == idx) and CASE_RUNTIME.THEME.Purple or CASE_RUNTIME.THEME.BgInput
			end
		end

		for i, name in ipairs(tabNames) do
			local tBtn = Instance.new("TextButton")
			tBtn.Size = UDim2.new(0.25, -6, 1, 0)
			tBtn.Position = UDim2.new((i - 1) * 0.25, (i - 1) * 2, 0, 0)
			tBtn.BackgroundColor3 = CASE_RUNTIME.THEME.BgInput
			tBtn.BorderSizePixel = 0
			tBtn.Font = CASE_RUNTIME.FONT_BOLD
			tBtn.TextSize = 12
			tBtn.TextColor3 = CASE_RUNTIME.THEME.TextMain
			tBtn.Text = name
			tBtn.ZIndex = 42
			tBtn.Parent = tabBar
			CASE_RUNTIME.addCorner(tBtn, 8)
			tabButtons[i] = tBtn

			local page = Instance.new("ScrollingFrame")
			page.Size = UDim2.new(1, -36, 1, -132)
			page.Position = UDim2.new(0, 18, 0, 94)
			page.BackgroundColor3 = CASE_RUNTIME.THEME.BgCard
			page.BorderSizePixel = 0
			page.ScrollBarThickness = 5
			page.ScrollBarImageColor3 = CASE_RUNTIME.THEME.Border
			page.Visible = false
			page.ZIndex = 41
			page.Parent = adminPanel
			CASE_RUNTIME.addCorner(page, 11)
			pages[i] = page

			tBtn.MouseButton1Click:Connect(function()
				selectTab(i)
			end)
		end

		local function makeLabel(parent, text, y, color)
			local l = Instance.new("TextLabel")
			l.Size = UDim2.new(1, -24, 0, 20)
			l.Position = UDim2.new(0, 12, 0, y)
			l.BackgroundTransparency = 1
			l.Font = CASE_RUNTIME.FONT_BOLD
			l.Text = text
			l.TextSize = 12
			l.TextColor3 = color or CASE_RUNTIME.THEME.TextMain
			l.TextXAlignment = Enum.TextXAlignment.Left
			l.ZIndex = 42
			l.Parent = parent
			return l
		end

		local function makeBox(parent, placeholder, x, y, w)
			local b = Instance.new("TextBox")
			b.Size = UDim2.new(0, w, 0, 32)
			b.Position = UDim2.new(0, x, 0, y)
			b.BackgroundColor3 = CASE_RUNTIME.THEME.BgInput
			b.BorderSizePixel = 0
			b.Font = CASE_RUNTIME.FONT_MAIN
			b.Text = ""
			b.PlaceholderText = placeholder
			b.PlaceholderColor3 = CASE_RUNTIME.THEME.TextMuted
			b.TextColor3 = CASE_RUNTIME.THEME.TextMain
			b.TextSize = 13
			b.ClearTextOnFocus = false
			b.ZIndex = 42
			b.Parent = parent
			CASE_RUNTIME.addCorner(b, 7)
			return b
		end

		local function makeBtn(parent, text, x, y, w, color, cb)
			local b = Instance.new("TextButton")
			b.Size = UDim2.new(0, w, 0, 32)
			b.Position = UDim2.new(0, x, 0, y)
			b.BackgroundColor3 = color
			b.BorderSizePixel = 0
			b.Font = CASE_RUNTIME.FONT_BOLD
			b.Text = text
			b.TextSize = 12
			b.TextColor3 = CASE_RUNTIME.THEME.TextMain
			b.ZIndex = 42
			b.Parent = parent
			CASE_RUNTIME.addCorner(b, 7)
			b.MouseButton1Click:Connect(cb)
			return b
		end

		local function handleGlobalRes(res)
			if typeof(res) == "table" and res.Message then
				statusLbl.Text = tostring(res.Message)
				statusLbl.TextColor3 = res.Success and Color3.fromRGB(135, 245, 175) or Color3.fromRGB(255, 105, 105)
			end
		end

		local p1 = pages[1]
		p1.CanvasSize = UDim2.new(0, 0, 0, 400)
		makeLabel(p1, "Быстрый запуск готового ивента на ВСЕ сервера:", 10, CASE_RUNTIME.THEME.Gold)
		local presetMinsBox = makeBox(p1, "Длительность в минутах (напр. 15)", 12, 34, 244)
		makeBtn(p1, "⚡ Всплеск мутаций", 12, 74, 246, Color3.fromRGB(135, 65, 200), function()
			handleGlobalRes(GlobalAdminRequest:InvokeServer("StartPresetEvent", { EventId = "MutationSurge", Minutes = tonumber(presetMinsBox.Text) or 15 }))
		end)
		makeBtn(p1, "👑 Золотой час", 268, 74, 246, Color3.fromRGB(195, 145, 35), function()
			handleGlobalRes(GlobalAdminRequest:InvokeServer("StartPresetEvent", { EventId = "GoldenHour", Minutes = tonumber(presetMinsBox.Text) or 15 }))
		end)
		makeBtn(p1, "🔥 Скидка −20% на кейсы", 12, 112, 246, Color3.fromRGB(195, 65, 60), function()
			handleGlobalRes(GlobalAdminRequest:InvokeServer("StartPresetEvent", { EventId = "BlackMarketSale", Minutes = tonumber(presetMinsBox.Text) or 15 }))
		end)
		makeBtn(p1, "🌀 Аномалия удачи ×2.5", 268, 112, 246, Color3.fromRGB(40, 155, 150), function()
			handleGlobalRes(GlobalAdminRequest:InvokeServer("StartPresetEvent", { EventId = "AnomalyFever", Minutes = tonumber(presetMinsBox.Text) or 15 }))
		end)

		makeLabel(p1, "Управление текущим ивентом (продлить / остановить):", 156, CASE_RUNTIME.THEME.Cyan)
		local extendMinsBox = makeBox(p1, "+ минут (напр. 10)", 12, 180, 160)
		makeBtn(p1, "⏱ ПРОДЛИТЬ ИВЕНТ", 182, 180, 166, Color3.fromRGB(40, 155, 95), function()
			handleGlobalRes(GlobalAdminRequest:InvokeServer("ExtendEvent", { Minutes = tonumber(extendMinsBox.Text) or 10 }))
		end)
		makeBtn(p1, "🛑 ОСТАНОВИТЬ", 358, 180, 156, Color3.fromRGB(175, 55, 60), function()
			handleGlobalRes(GlobalAdminRequest:InvokeServer("StopEvent"))
		end)

		makeLabel(p1, "Свой кастомный ивент на все сервера:", 224, Color3.fromRGB(255, 195, 110))
		local customNameBox = makeBox(p1, "Название (напр. МЕГА НОЧЬ УДАЧИ)", 12, 248, 246)
		local customDescBox = makeBox(p1, "Описание для игроков", 268, 248, 246)
		local customLuckBox = makeBox(p1, "Удача (напр. 3)", 12, 286, 120)
		local customDiscBox = makeBox(p1, "Скидка % (0-75)", 140, 286, 120)
		local customClickBox = makeBox(p1, "Клик × (напр. 2)", 268, 286, 120)
		local customMinBox = makeBox(p1, "Минуты (напр. 20)", 396, 286, 118)
		makeBtn(p1, "🚀 ЗАПУСТИТЬ СВОЙ ИВЕНТ НА ВСЕ СЕРВЕРА", 12, 326, 502, Color3.fromRGB(115, 70, 210), function()
			handleGlobalRes(GlobalAdminRequest:InvokeServer("StartCustomEvent", {
				Name = customNameBox.Text,
				Description = customDescBox.Text,
				Luck = tonumber(customLuckBox.Text) or 2,
				DiscountPercent = tonumber(customDiscBox.Text) or 0,
				ClickMultiplier = tonumber(customClickBox.Text) or 1,
				Minutes = tonumber(customMinBox.Text) or 20,
			}))
		end)

		local p2 = pages[2]
		p2.CanvasSize = UDim2.new(0, 0, 0, 280)
		makeLabel(p2, "🍀 Выдать общую УДАЧУ всем игрокам на всех серверах:", 12, Color3.fromRGB(125, 250, 155))
		local gLuckMult = makeBox(p2, "Множитель удачи (1–50×)", 12, 38, 246)
		local gLuckMins = makeBox(p2, "Срок в минутах (напр. 15)", 268, 38, 246)
		makeBtn(p2, "ВКЛЮЧИТЬ УДАЧУ ВСЕМ", 12, 78, 322, Color3.fromRGB(40, 155, 95), function()
			handleGlobalRes(GlobalAdminRequest:InvokeServer("SetGlobalLuck", {
				Multiplier = tonumber(gLuckMult.Text) or 2,
				Minutes = tonumber(gLuckMins.Text) or 10,
			}))
		end)
		makeBtn(p2, "СБРОСИТЬ (1×)", 344, 78, 170, Color3.fromRGB(75, 82, 102), function()
			handleGlobalRes(GlobalAdminRequest:InvokeServer("SetGlobalLuck", { Multiplier = 1, Minutes = 1 }))
		end)

		makeLabel(p2, "⚡ Включить буст ШАНСА МУТАЦИЙ на всех серверах:", 134, Color3.fromRGB(215, 145, 255))
		local gMutMult = makeBox(p2, "Множитель шанса мутаций (1–50×)", 12, 160, 246)
		local gMutMins = makeBox(p2, "Срок в минутах (напр. 15)", 268, 160, 246)
		makeBtn(p2, "ВКЛЮЧИТЬ БУСТ МУТАЦИЙ", 12, 200, 322, Color3.fromRGB(130, 65, 205), function()
			handleGlobalRes(GlobalAdminRequest:InvokeServer("SetGlobalMutations", {
				Multiplier = tonumber(gMutMult.Text) or 2,
				Minutes = tonumber(gMutMins.Text) or 10,
			}))
		end)
		makeBtn(p2, "СБРОСИТЬ (1×)", 344, 200, 170, Color3.fromRGB(75, 82, 102), function()
			handleGlobalRes(GlobalAdminRequest:InvokeServer("SetGlobalMutations", { Multiplier = 1, Minutes = 1 }))
		end)

		local p3 = pages[3]
		p3.CanvasSize = UDim2.new(0, 0, 0, 360)
		makeLabel(p3, "📢 Написать сообщение игрокам на экран (все сервера):", 10, CASE_RUNTIME.THEME.Gold)
		local msgTextBox = makeBox(p3, "Текст сообщения для всех игроков...", 12, 34, 372)
		local msgSecBox = makeBox(p3, "Сек (12)", 394, 34, 120)
		makeBtn(p3, "ОТПРАВИТЬ СООБЩЕНИЕ ВСЕМ ИГРОКАМ", 12, 74, 502, Color3.fromRGB(45, 130, 215), function()
			handleGlobalRes(GlobalAdminRequest:InvokeServer("BroadcastMessage", {
				Text = msgTextBox.Text,
				Duration = tonumber(msgSecBox.Text) or 12,
			}))
		end)

		makeLabel(p3, "🗳 Запустить голосование на экране у всех игроков:", 124, CASE_RUNTIME.THEME.Cyan)
		local pollQBox = makeBox(p3, "Вопрос (напр. Какой ивент включить следующим?)", 12, 148, 372)
		local pollMinBox = makeBox(p3, "Мин (3)", 394, 148, 120)
		local opt1Box = makeBox(p3, "Вариант 1 (обязательно)", 12, 188, 246)
		local opt2Box = makeBox(p3, "Вариант 2 (обязательно)", 268, 188, 246)
		local opt3Box = makeBox(p3, "Вариант 3 (необязательно)", 12, 226, 246)
		local opt4Box = makeBox(p3, "Вариант 4 (необязательно)", 268, 226, 246)
		makeBtn(p3, "ЗАПУСТИТЬ ГОЛОСОВАНИЕ", 12, 266, 322, Color3.fromRGB(46, 175, 95), function()
			handleGlobalRes(GlobalAdminRequest:InvokeServer("StartPoll", {
				Question = pollQBox.Text,
				Minutes = tonumber(pollMinBox.Text) or 3,
				Options = { opt1Box.Text, opt2Box.Text, opt3Box.Text, opt4Box.Text },
			}))
		end)
		makeBtn(p3, "ЗАКРЫТЬ ОПРОС", 344, 266, 170, Color3.fromRGB(175, 55, 60), function()
			handleGlobalRes(GlobalAdminRequest:InvokeServer("ClosePoll"))
		end)

		local p4 = pages[4]
		p4.CanvasSize = UDim2.new(0, 0, 0, 240)
		makeLabel(p4, "Себе (монеты, кристаллы и личная удача):", 10, Color3.fromRGB(100, 255, 140))
		local moneyInput = makeBox(p4, "Монеты целым числом", 12, 34, 246)
		makeBtn(p4, "+ ВЫДАТЬ $", 268, 34, 120, Color3.fromRGB(35, 145, 82), function()
			AdminCommandEvent:FireServer("AddMoney", tonumber(moneyInput.Text))
		end)
		makeBtn(p4, "− ЗАБРАТЬ $", 396, 34, 118, Color3.fromRGB(155, 65, 65), function()
			AdminCommandEvent:FireServer("RemoveMoney", tonumber(moneyInput.Text))
		end)

		local crystalInput = makeBox(p4, "Кристаллы целым числом", 12, 74, 246)
		makeBtn(p4, "+ ВЫДАТЬ ◆", 268, 74, 120, Color3.fromRGB(35, 125, 165), function()
			AdminCommandEvent:FireServer("AddCrystals", tonumber(crystalInput.Text))
		end)
		makeBtn(p4, "− ЗАБРАТЬ ◆", 396, 74, 118, Color3.fromRGB(65, 95, 155), function()
			AdminCommandEvent:FireServer("RemoveCrystals", tonumber(crystalInput.Text))
		end)

		local luckInput = makeBox(p4, "Личная удача (1–1000×)", 12, 114, 246)
		makeBtn(p4, "ПРИМЕНИТЬ", 268, 114, 120, Color3.fromRGB(111, 70, 185), function()
			AdminCommandEvent:FireServer("SetLuck", tonumber(luckInput.Text))
		end)
		makeBtn(p4, "СБРОС 1×", 396, 114, 118, Color3.fromRGB(65, 72, 91), function()
			AdminCommandEvent:FireServer("ResetLuck")
		end)

		selectTab(1)

		adminButton.MouseButton1Click:Connect(function()
			if CASE_RUNTIME.isSpinning then return end
			if adminPanel.Visible then
				CASE_RUNTIME.closeAllModals()
			else
				CASE_RUNTIME.openExclusiveModal(adminPanel)
				AdminCommandEvent:FireServer("GetLuck")
				handleGlobalRes(GlobalAdminRequest:InvokeServer("GetState"))
			end
		end)
		closeBtnAdmin.MouseButton1Click:Connect(CASE_RUNTIME.closeAllModals)

		AdminCommandEvent.OnClientEvent:Connect(function(kind, message, luckValue)
			if kind == "Result" then
				statusLbl.Text = tostring(message)
				statusLbl.TextColor3 = Color3.fromRGB(135, 245, 255)
			elseif kind == "Luck" then
				luckInput.Text = tostring(luckValue)
			end
		end)
	end
	buildAdminPanel()
end

-- ═══ ESC: закрывает окно выпавшего скина (и окно деталей поверх него) ═══
CASE_RUNTIME.UserInputService.InputBegan:Connect(function(input, processed)
	if processed then return end
	if input.KeyCode == Enum.KeyCode.Escape then
		if CASE_RUNTIME.skinDetailsOverlay.Visible then
			CASE_RUNTIME.skinDetailsOverlay.Visible = false
		elseif CASE_RUNTIME.UnboxFx.Reveal.Visible then
			CASE_RUNTIME.UnboxFx.Hide()
		end
	end
end)

CASE_RUNTIME.rebuildCaseButtons()
CASE_RUNTIME.rebuildPreviewLanes(CASE_RUNTIME.selectedOpenCount, CASE_RUNTIME.currentCaseId)
