-- @AI-SCRIPT path=StarterGui/ScreenGui/CaseClient class=Script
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

-- Адаптер мобильных профилей (Phone/Tablet). На ПК не подключён:
-- подставляем пустые заглушки, все вызовы ниже — no-op.
CASE_RUNTIME.MobileUI = nil
do
	local mod = CASE_RUNTIME.ReplicatedStorage:FindFirstChild("MobileUIAdapter")
	if mod and mod:IsA("ModuleScript") then
		local ok, result = pcall(require, mod)
		CASE_RUNTIME.MobileUI = ok and result or nil
	end
	if not CASE_RUNTIME.MobileUI then
		CASE_RUNTIME.MobileUI = {
			ApplySafeInsets = function() return false end,
			FitWindow = function() return nil end,
			TouchTarget = function() return false end,
			GridColumns = function() return false end,
			FitText = function() return false end,
			IsMobile = function() return false end,
			GetProfile = function() return "Desktop" end,
			CompactScale = function() return nil end,
			Lift = function() return false end,
			LockScrollY = function() return false end,
			FitTexts = function() return 0 end,
			Debounced = function(fn) return fn end,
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

--[[ Атлас каталога кейсов (CaseCatalogAtlasConfig, ReplicatedStorage).
	Модуль НЕОБЯЗАТЕЛЕН (как ResponsiveUI выше): если его ещё не залили
	в Studio, каталог работает на старом градиентном визуале — все вызовы
	ниже идут через CASE_RUNTIME.catalogAtlas* и тихо возвращают nil/false.
	Новые top-level local НЕ добавляем: файл у предела Luau (200), живём
	на полях CASE_RUNTIME. ]]
CASE_RUNTIME.CatalogAtlas = nil
do
	local mod = CASE_RUNTIME.ReplicatedStorage:FindFirstChild("CaseCatalogAtlasConfig")
	if mod and mod:IsA("ModuleScript") then
		local ok, result = pcall(require, mod)
		if ok and typeof(result) == "table" and typeof(result.Apply) == "function" and typeof(result.CreateImage) == "function" then
			CASE_RUNTIME.CatalogAtlas = result
		end
	end
end

function CASE_RUNTIME.catalogAtlasCreate(parent, key, props)
	if not (CASE_RUNTIME.CatalogAtlas and parent and key) then return nil end
	local ok, img = pcall(CASE_RUNTIME.CatalogAtlas.CreateImage, parent, key, props)
	return ok and img or nil
end

function CASE_RUNTIME.catalogAtlasApply(imageObj, key, scaleType)
	if not (CASE_RUNTIME.CatalogAtlas and imageObj and key) then return false end
	local ok, applied = pcall(CASE_RUNTIME.CatalogAtlas.Apply, imageObj, key, scaleType)
	return ok and applied == true
end

function CASE_RUNTIME.catalogPodiumKey(accent)
	if not (CASE_RUNTIME.CatalogAtlas and CASE_RUNTIME.CatalogAtlas.GetPodiumKey) then return nil end
	local ok, key = pcall(CASE_RUNTIME.CatalogAtlas.GetPodiumKey, accent)
	return ok and key or nil
end

function CASE_RUNTIME.catalogCurrencyIconKey(currency, accent)
	if not (CASE_RUNTIME.CatalogAtlas and CASE_RUNTIME.CatalogAtlas.GetCurrencyIconKey) then return nil end
	local ok, key = pcall(CASE_RUNTIME.CatalogAtlas.GetCurrencyIconKey, currency, accent)
	return ok and key or nil
end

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
CASE_RUNTIME.MobileUI.ApplySafeInsets(CASE_RUNTIME.screenGui) -- [MOBILE] только Phone/Tablet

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
	["Ультра-редкий"] = Color3.fromRGB(255, 94, 247),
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
	HUD_W = 304, HUD_H = 186, HUD_MARGIN = 18,
	BOOST_W = 324, BOOST_H = 78, BOOST_GAP = 12, BOOST_BOTTOM_EXTRA = 12,
	HUD_TOTAL_W = 640,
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
	FN = { Name = "Заводское состояние (FN)", Short = "FN", Multiplier = 1.50, Color = Color3.fromRGB(102, 248, 162) },
	MW = { Name = "Немного изношено (MW)", Short = "MW", Multiplier = 1.20, Color = Color3.fromRGB(122, 218, 255) },
	FT = { Name = "После полевых испытаний (FT)", Short = "FT", Multiplier = 1.00, Color = Color3.fromRGB(228, 234, 246) },
	WW = { Name = "Поношенное (WW)", Short = "WW", Multiplier = 0.75, Color = Color3.fromRGB(255, 196, 92) },
	BS = { Name = "Закалённое в боях (BS)", Short = "BS", Multiplier = 0.55, Color = Color3.fromRGB(245, 118, 108) },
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
CASE_RUNTIME.activeSpinTweens = {}
function CASE_RUNTIME.cancelActiveSpinTweens()
	for i = #CASE_RUNTIME.activeSpinTweens, 1, -1 do
		local tw = CASE_RUNTIME.activeSpinTweens[i]
		CASE_RUNTIME.activeSpinTweens[i] = nil
		if tw then
			pcall(function()
				tw:Cancel()
			end)
		end
	end
end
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

--[[ Скидка — ТОЛЬКО из серверных атрибутов, ровно как в CaseServer при списании:
	ActiveCaseDiscount ставит LiveEngagementServer (и сам же сбрасывает в 0,
	когда ивента нет), PersonalCaseDiscount ставит CaseServer из VIP-апгрейда.
	Раньше клиент дополнительно проверял ActiveLiveEventEndsAt по СВОИМ часам:
	в секунду после конца ивента UI уже показывал полную цену, а сервер ещё
	списывал со скидкой до следующего тика атрибута — визуал и списание
	расходились. Теперь источник один, формула ниже совпадает с серверной
	(LiveEngagementServer -> атрибуты -> clamp 0..0.75). ]]
function CASE_RUNTIME.Chrome.activeCaseDiscount()
	local eventDisc = tonumber(CASE_RUNTIME.ReplicatedStorage:GetAttribute("ActiveCaseDiscount")) or 0
	local vipDisc = tonumber(CASE_RUNTIME.player:GetAttribute("PersonalCaseDiscount")) or 0
	return math.clamp(eventDisc + vipDisc, 0, 0.75)
end

function CASE_RUNTIME.formatPriceLabel(price, currency, count)
	count = count or 1
	if currency == "Free" then
		return "БЕСПЛАТНО"
	end
	local discount = CASE_RUNTIME.Chrome.activeCaseDiscount()
	-- Как в CaseServer: сначала floor базовой цены, потом округление за единицу.
	local unit = math.max(1, math.floor(math.floor(tonumber(price) or 0) * (1 - discount) + 0.5))
	if currency == "Crystals" then
		return CASE_RUNTIME.formatCompactMoney(unit * count) .. " ♦"
	end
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
-- Лёгкое затемнение: мир за окном заметно просвечивает, но не мешает чтению.
CASE_RUNTIME.modalBackdrop.BackgroundTransparency = 1 -- [NO-DIM] затемнение за окнами убрано полностью (инвентарь/каталог/кейс/админ)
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

-- Внешняя «коробка» убрана: контейнер полностью прозрачен (без заливки,
-- градиента и обводки по краю). Видимы только текст баланса с его обводкой,
-- тонкий разделитель и pill-строки статистики ниже.
CASE_RUNTIME.hudLeftCard.BackgroundColor3 = Color3.new(1, 1, 1)
CASE_RUNTIME.hudLeftCard.BackgroundTransparency = 1
-- [MOBILE] компакт HUD делается внутри layoutHudCard (mul/lift от профиля), поверх Chrome-масштаба
CASE_RUNTIME.MobileUI.FitTexts(CASE_RUNTIME.hudLeftCard) -- [MOBILE] только Phone/Tablet (суммы не обрезаются)
CASE_RUNTIME.hudLeftCard.BorderSizePixel = 0
CASE_RUNTIME.hudLeftCard.ZIndex = 12
CASE_RUNTIME.hudLeftCard.Parent = CASE_RUNTIME.screenGui
CASE_RUNTIME.addCorner(CASE_RUNTIME.hudLeftCard, 14)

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
CASE_RUNTIME.hudSurfaceSheen.Visible = false -- блик «по стеклу» больше не нужен: коробки нет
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
CASE_RUNTIME.moneyLabel.Size = UDim2.new(1, -16, 0, 38)
CASE_RUNTIME.moneyLabel.Position = UDim2.new(0, 14, 0, 1)
CASE_RUNTIME.moneyLabel.BackgroundTransparency = 1
CASE_RUNTIME.moneyLabel.Font = CASE_RUNTIME.FONT_BLACK
CASE_RUNTIME.moneyLabel.TextSize = 32
CASE_RUNTIME.moneyLabel.TextXAlignment = Enum.TextXAlignment.Left
CASE_RUNTIME.moneyLabel.TextTruncate = Enum.TextTruncate.None
CASE_RUNTIME.moneyLabel.TextScaled = true
CASE_RUNTIME.moneyLabel.ClipsDescendants = false
CASE_RUNTIME.moneyLabel.TextColor3 = Color3.fromRGB(102, 248, 148)
CASE_RUNTIME.moneyLabel.Text = "$  0"
CASE_RUNTIME.moneyLabel.ZIndex = 13
CASE_RUNTIME.moneyLabel.Parent = CASE_RUNTIME.hudLeftCard
CASE_RUNTIME.addTextStroke(CASE_RUNTIME.moneyLabel, 2, Color3.fromRGB(7, 37, 24)).Transparency = 0.12
local hudMoneySizeConstraint = Instance.new("UITextSizeConstraint")
hudMoneySizeConstraint.MaxTextSize = 32
hudMoneySizeConstraint.MinTextSize = 11
hudMoneySizeConstraint.Parent = CASE_RUNTIME.moneyLabel

CASE_RUNTIME.crystalLabel = Instance.new("TextLabel")
CASE_RUNTIME.crystalLabel.Name = "CrystalBalance"
CASE_RUNTIME.crystalLabel.Size = UDim2.new(1, -16, 0, 31)
CASE_RUNTIME.crystalLabel.Position = UDim2.new(0, 14, 0, 40)
CASE_RUNTIME.crystalLabel.BackgroundTransparency = 1
CASE_RUNTIME.crystalLabel.Font = CASE_RUNTIME.FONT_BLACK
CASE_RUNTIME.crystalLabel.TextSize = 26
CASE_RUNTIME.crystalLabel.TextXAlignment = Enum.TextXAlignment.Left
CASE_RUNTIME.crystalLabel.TextTruncate = Enum.TextTruncate.None
CASE_RUNTIME.crystalLabel.TextScaled = true
CASE_RUNTIME.crystalLabel.ClipsDescendants = false
CASE_RUNTIME.crystalLabel.TextColor3 = CASE_RUNTIME.THEME.Cyan
CASE_RUNTIME.crystalLabel.Text = "◆  0"
CASE_RUNTIME.crystalLabel.ZIndex = 13
CASE_RUNTIME.crystalLabel.Parent = CASE_RUNTIME.hudLeftCard
CASE_RUNTIME.addTextStroke(CASE_RUNTIME.crystalLabel, 1.8, Color3.fromRGB(6, 32, 56)).Transparency = 0.12
local hudCrystalSizeConstraint = Instance.new("UITextSizeConstraint")
hudCrystalSizeConstraint.MaxTextSize = 26
hudCrystalSizeConstraint.MinTextSize = 10
hudCrystalSizeConstraint.Parent = CASE_RUNTIME.crystalLabel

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
	local mobileProfile = CASE_RUNTIME.MobileUI.GetProfile() -- [MOBILE] компакт HUD только на Phone/Tablet; Desktop: mul=1, lift=0 (как было)
	local mobileMul = mobileProfile == "Phone" and 0.86 or (mobileProfile == "Tablet" and 0.94 or 1)
	if mobileMul ~= 1 then k = k * mobileMul end
	local mobileLift = mobileProfile == "Phone" and 36 or (mobileProfile == "Tablet" and 16 or 0) -- [MOBILE] у левого нижнего края, чуть выше зоны джойстика (экранные px)
	local marginPx = CASE_RUNTIME.Chrome.HUD_MARGIN * k + mobileLift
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

	CASE_RUNTIME.moneyLabel.TextSize = 32
	CASE_RUNTIME.crystalLabel.TextSize = 26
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
CASE_RUNTIME.hudDivider.Position = UDim2.new(0, 14, 0, 75)
CASE_RUNTIME.hudDivider.BackgroundColor3 = CASE_RUNTIME.THEME.Border
CASE_RUNTIME.hudDivider.BackgroundTransparency = 0.45
CASE_RUNTIME.hudDivider.BorderSizePixel = 0
CASE_RUNTIME.hudDivider.ZIndex = 13
CASE_RUNTIME.hudDivider.Parent = CASE_RUNTIME.hudLeftCard

-- Строки статистики — в отдельном прозрачном контейнере с ровным
-- UIListLayout (шаг 6px); абсолютные подписи баланса в раскладку не входят.
CASE_RUNTIME.hudRowsFrame = Instance.new("Frame")
CASE_RUNTIME.hudRowsFrame.Name = "HudStatusRows"
CASE_RUNTIME.hudRowsFrame.Position = UDim2.new(0, 14, 0, 80)
CASE_RUNTIME.hudRowsFrame.Size = UDim2.new(1, -28, 0, 102)
CASE_RUNTIME.hudRowsFrame.BackgroundTransparency = 1
CASE_RUNTIME.hudRowsFrame.BorderSizePixel = 0
CASE_RUNTIME.hudRowsFrame.ZIndex = 13
CASE_RUNTIME.hudRowsFrame.Parent = CASE_RUNTIME.hudLeftCard
local hudRowsLayout = Instance.new("UIListLayout")
hudRowsLayout.Padding = UDim.new(0, 6)
hudRowsLayout.SortOrder = Enum.SortOrder.LayoutOrder
hudRowsLayout.Parent = CASE_RUNTIME.hudRowsFrame

CASE_RUNTIME.hudStatusRows = {}

function CASE_RUNTIME.makeHudSubRow(name, order, outlineColor, defaultText)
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
	row.Size = UDim2.new(1, 0, 0, 21)
	row.LayoutOrder = order
	row.BackgroundColor3 = Color3.new(1, 1, 1)
	row.BackgroundTransparency = 0.32
	row.BorderSizePixel = 0
	row.ZIndex = 13
	row.Parent = CASE_RUNTIME.hudRowsFrame
	CASE_RUNTIME.addCorner(row, 10)
	local rowGlowStroke = CASE_RUNTIME.addStroke(row, outlineColor, 4, 0.76)
	local rowEdgeStroke = CASE_RUNTIME.addStroke(row, outlineColor, 1.2, 0.30)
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

CASE_RUNTIME.inventoryValueLabel = CASE_RUNTIME.makeHudSubRow("InventoryValue", 1, Color3.fromRGB(255, 91, 101), '<font size="16" color="#FF5965">🎒</font> <font color="#F4F7FF">Инвентарь: </font><font color="#FFD36E">$0</font>')
CASE_RUNTIME.serverLuckLabel = CASE_RUNTIME.makeHudSubRow("ServerLuck", 2, Color3.fromRGB(56, 193, 235), '<font size="16" color="#38BDF8">🌐</font> <font color="#F4F7FF">Удача сервера: </font><font color="#38BDF8">×1</font>')
CASE_RUNTIME.personalLuckLabel = CASE_RUNTIME.makeHudSubRow("PersonalLuck", 3, Color3.fromRGB(77, 220, 129), '<font size="16" color="#4ADE80">🍀</font> <font color="#F4F7FF">Твоя удача: </font><font color="#4ADE80">×1.00</font>')
CASE_RUNTIME.mutationChanceLabel = CASE_RUNTIME.makeHudSubRow("MutationChance", 4, Color3.fromRGB(192, 132, 252), '<font size="16" color="#C084FC">🧬</font> <font color="#F4F7FF">Шанс мутации: </font><font color="#C084FC">×1</font>')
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
		{Id = "FastSpinPersonal", Name = "Спин ×2.5", Scope = "Player", EndAttribute = "ShopFastSpinEndAt", TotalAttribute = "ShopFastSpinTotalSeconds", Accent = Color3.fromRGB(125, 211, 252), Tint = Color3.fromRGB(25, 58, 86), TintBottom = Color3.fromRGB(17, 38, 60)},
		{Id = "MutationSurgeX2", Name = "Мутации x2", Scope = "Player", EndAttribute = "ShopMutationX2EndAt", TotalAttribute = "ShopMutationX2TotalSeconds", Accent = Color3.fromRGB(217, 70, 239), Tint = Color3.fromRGB(68, 30, 82), TintBottom = Color3.fromRGB(46, 20, 58)},
		{Id = "UpgradeFocus", Name = "Апгрейд +10%", Scope = "Player", EndAttribute = "ShopUpgradeFocusEndAt", TotalAttribute = "ShopUpgradeFocusTotalSeconds", Accent = Color3.fromRGB(168, 85, 247), Tint = Color3.fromRGB(58, 34, 88), TintBottom = Color3.fromRGB(38, 22, 62)},
		{Id = "MegaMutationsServer", Name = "Мега-мут x2", Scope = "Server", EndAttribute = "ShopServerMutX2EndAt", TotalAttribute = "ShopServerMutX2TotalSeconds", Accent = Color3.fromRGB(244, 114, 182), Tint = Color3.fromRGB(82, 28, 60), TintBottom = Color3.fromRGB(52, 18, 40)},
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

	-- Внешняя рамка HUD убрана: вращающийся градиент по контуру контейнера
	-- (HUDFrameGradient) больше не создаётся.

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
		FastSpinPersonal = {
			Stroke = {Color3.fromRGB(125, 211, 252), Color3.fromRGB(17, 38, 60), Color3.fromRGB(56, 189, 248)},
			Fill = Color3.fromRGB(125, 211, 252),
			StartAngle = 60,
		},
		MutationSurgeX2 = {
			Stroke = {Color3.fromRGB(217, 70, 239), Color3.fromRGB(46, 20, 58), Color3.fromRGB(240, 171, 252)},
			Fill = Color3.fromRGB(217, 70, 239),
			StartAngle = 180,
		},
		UpgradeFocus = {
			Stroke = {Color3.fromRGB(168, 85, 247), Color3.fromRGB(38, 22, 62), Color3.fromRGB(196, 181, 253)},
			Fill = Color3.fromRGB(168, 85, 247),
			StartAngle = 300,
		},
		MegaMutationsServer = {
			Stroke = {Color3.fromRGB(244, 114, 182), Color3.fromRGB(52, 18, 40), Color3.fromRGB(251, 207, 232)},
			Fill = Color3.fromRGB(244, 114, 182),
			StartAngle = 90,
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

	local hudTick = 0
	local hudMobile = CASE_RUNTIME.MobileUI.IsMobile() -- [QA] на телефонах переливы обновляем через кадр (30fps)
	local animationConnection
	animationConnection = CASE_RUNTIME.RunService.RenderStepped:Connect(function(deltaTime)
		if not CASE_RUNTIME.screenGui.Parent then
			animationConnection:Disconnect()
			return
		end
		elapsed += deltaTime
		hudTick += 1
		if hudMobile and hudTick % 2 == 1 then return end -- [QA] фаза считается от elapsed: картинка не плывёт, просто 30fps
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
	local nowSrv = workspace:GetServerTimeNow()
	local active = endsAt > nowSrv and multiplier > 1
	if not active then multiplier = 1 end
	local vipMut = tonumber(CASE_RUNTIME.player:GetAttribute("PersonalMutationBonus")) or 1
	local pMutEnd = tonumber(CASE_RUNTIME.player:GetAttribute("ShopMutationX2EndAt")) or 0
	local sMutEnd = tonumber(CASE_RUNTIME.ReplicatedStorage:GetAttribute("ShopServerMutX2EndAt")) or 0
	if pMutEnd > nowSrv then multiplier *= 2; active = true end
	if sMutEnd > nowSrv then multiplier *= 2; active = true end
	if vipMut > 1.01 then multiplier *= vipMut; active = true end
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
			if boost.StrokeAnimation then boost.StrokeAnimation.Active = true end
			boost.ProgressFill.Size = UDim2.new(progress, 0, 1, 0)
		else
			boost.Tile.Visible = false
			boost.TimerLabel.Text = "--:--"
			boost.NameLabel.TextColor3 = CASE_RUNTIME.THEME.TextMuted
			boost.TimerLabel.TextColor3 = CASE_RUNTIME.THEME.TextMuted
			boost.Tile.BackgroundTransparency = 0.28
			if boost.StrokeAnimation then boost.StrokeAnimation.Active = false end
			boost.ProgressFill.Size = UDim2.new(0, 0, 1, 0)
		end
	end
	local tileWidth = CASE_RUNTIME.Chrome.boostCards[1] and CASE_RUNTIME.Chrome.boostCards[1].Tile.Size.X.Offset or 0
	local tileGap = 8
	local cols = 3
	local boostRows = math.max(1, math.ceil(activeCount / cols))
	for index, boost in ipairs(activeBoosts) do
		local row = math.floor((index - 1) / cols)
		local col = (index - 1) % cols
		local rowItems = (row == boostRows - 1) and (activeCount - row * cols) or cols
		local rowWidth = rowItems * tileWidth + math.max(0, rowItems - 1) * tileGap
		local firstX = math.floor((CASE_RUNTIME.Chrome.BOOST_W - rowWidth) / 2)
		boost.Tile.Position = UDim2.new(0, firstX + col * (tileWidth + tileGap), 0, 25 + row * 46)
	end
	if CASE_RUNTIME.Chrome.boostCard then
		CASE_RUNTIME.Chrome.boostCard.Size = UDim2.new(0, CASE_RUNTIME.Chrome.BOOST_W, 0, CASE_RUNTIME.Chrome.BOOST_H + (boostRows - 1) * 46)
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
	CASE_RUNTIME.restoreCaseBtn.Visible = false -- кнопку под лентой убрали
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
	local bottomProf = CASE_RUNTIME.MobileUI.GetProfile() -- [MOBILE] только Phone/Tablet
	local mobileBottomPad = bottomProf == "Phone" and 26 or (bottomProf == "Tablet" and 16 or 0)
	if gapW >= 170 then
		-- место есть: по ЦЕНТРУ ЭКРАНА (как в исходном скрипте — под персонажем),
		-- а сдвигаем, только если иначе заденем HUD или кнопку ЗОНЫ
		barW = math.min(420 * k, gapW)
		cx = math.clamp(w / 2, gapL + barW / 2, zoneL - barW / 2)
		bottom = margin + mobileBottomPad -- [MOBILE] полоса не липнет к нижнему краю/жестам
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
CASE_RUNTIME.miniDropFeed.BackgroundColor3 = Color3.new(1, 1, 1)
CASE_RUNTIME.miniDropFeed.BackgroundTransparency = 0
CASE_RUNTIME.miniDropFeed.BorderSizePixel = 0
CASE_RUNTIME.miniDropFeed.Visible = false
CASE_RUNTIME.miniDropFeed.ZIndex = 18
CASE_RUNTIME.miniDropFeed.Parent = CASE_RUNTIME.screenGui
CASE_RUNTIME.addCorner(CASE_RUNTIME.miniDropFeed, 14)
CASE_RUNTIME.addGradient(CASE_RUNTIME.miniDropFeed, Color3.fromRGB(26, 56, 77), Color3.fromRGB(10, 28, 48), 90)
CASE_RUNTIME.miniFeedStroke = CASE_RUNTIME.addStroke(CASE_RUNTIME.miniDropFeed, Color3.fromRGB(232, 193, 108), 1.5, 0.18)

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
	local bottomA = bar.b - 4 * k
	local bottomB = math.min(bar.b, hud.t) - 8 * k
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
CASE_RUNTIME.miniFeedHeader.Size = UDim2.new(1, -132, 0, 24)
CASE_RUNTIME.miniFeedHeader.Position = UDim2.new(0, 12, 0, 6)
CASE_RUNTIME.miniFeedHeader.BackgroundTransparency = 1
CASE_RUNTIME.miniFeedHeader.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.miniDropHeaderText = "ВЫПАВШИЙ ДРОП"
CASE_RUNTIME.miniFeedHeader.Text = CASE_RUNTIME.miniDropHeaderText
CASE_RUNTIME.miniFeedHeader.TextSize = 14
CASE_RUNTIME.miniFeedHeader.RichText = true
CASE_RUNTIME.miniFeedHeader.TextXAlignment = Enum.TextXAlignment.Left
CASE_RUNTIME.miniFeedHeader.TextTruncate = Enum.TextTruncate.AtEnd
CASE_RUNTIME.miniFeedHeader.TextColor3 = CASE_RUNTIME.THEME.Gold
CASE_RUNTIME.miniFeedHeader.ZIndex = 19
CASE_RUNTIME.miniFeedHeader.Parent = CASE_RUNTIME.miniDropFeed

CASE_RUNTIME.miniFeedSaleInfo = Instance.new("TextLabel")
CASE_RUNTIME.miniFeedSaleInfo.Name = "AutoSoldInfo"
CASE_RUNTIME.miniFeedSaleInfo.Position = UDim2.new(0, 10, 1, -19)
CASE_RUNTIME.miniFeedSaleInfo.Size = UDim2.new(1, -20, 0, 15)
CASE_RUNTIME.miniFeedSaleInfo.BackgroundTransparency = 1 CASE_RUNTIME.miniFeedSaleInfo.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.miniFeedSaleInfo.TextSize = 10 CASE_RUNTIME.miniFeedSaleInfo.TextColor3 = Color3.fromRGB(145, 225, 185)
CASE_RUNTIME.miniFeedSaleInfo.TextXAlignment = Enum.TextXAlignment.Left CASE_RUNTIME.miniFeedSaleInfo.TextTruncate = Enum.TextTruncate.AtEnd
CASE_RUNTIME.miniFeedSaleInfo.Visible = false CASE_RUNTIME.miniFeedSaleInfo.ZIndex = 20 CASE_RUNTIME.miniFeedSaleInfo.Parent = CASE_RUNTIME.miniDropFeed

-- Небольшая остановка прямо в ленте: авто не должно оставаться бесконтрольным.
CASE_RUNTIME.miniFeedStop = Instance.new("TextButton")
CASE_RUNTIME.miniFeedStop.Name = "StopAutoSpin"
CASE_RUNTIME.miniFeedStop.Position = UDim2.new(1, -111, 0, 6)
CASE_RUNTIME.miniFeedStop.Size = UDim2.fromOffset(101, 24)
CASE_RUNTIME.miniFeedStop.BackgroundColor3 = Color3.fromRGB(112, 46, 48)
CASE_RUNTIME.miniFeedStop.BorderSizePixel = 0 CASE_RUNTIME.miniFeedStop.AutoButtonColor = false
CASE_RUNTIME.miniFeedStop.Font = CASE_RUNTIME.FONT_BOLD CASE_RUNTIME.miniFeedStop.TextSize = 11
CASE_RUNTIME.miniFeedStop.TextColor3 = Color3.fromRGB(255, 233, 223)
CASE_RUNTIME.miniFeedStop.Text = "СТОП АВТО" CASE_RUNTIME.miniFeedStop.ZIndex = 21
CASE_RUNTIME.miniFeedStop.Visible = false CASE_RUNTIME.miniFeedStop.Parent = CASE_RUNTIME.miniDropFeed
CASE_RUNTIME.miniFeedStop:SetAttribute("UIThemeStyled", true)
CASE_RUNTIME.addCorner(CASE_RUNTIME.miniFeedStop, 7)
CASE_RUNTIME.addStroke(CASE_RUNTIME.miniFeedStop, Color3.fromRGB(239, 151, 127), 1, .25)
CASE_RUNTIME.bindHover(CASE_RUNTIME.miniFeedStop, Color3.fromRGB(112, 46, 48), Color3.fromRGB(158, 63, 60))
CASE_RUNTIME.miniFeedStop.Activated:Connect(function()
	CASE_RUNTIME.autoSpinRemembered = false
	CASE_RUNTIME.setAutoSpin(false)
	CASE_RUNTIME.miniFeedStop.Visible = false
	CASE_RUNTIME.refreshOpenButtonState()
	local token = CASE_RUNTIME.miniFeedToken
	task.delay(3, function()
		if token == CASE_RUNTIME.miniFeedToken and not CASE_RUNTIME.autoSpinEnabled then CASE_RUNTIME.hideMiniDropFeed() end
	end)
end)

CASE_RUNTIME.miniCardsRow = Instance.new("Frame")
CASE_RUNTIME.miniCardsRow.Name = "CardsRow"
CASE_RUNTIME.miniCardsRow.Size = UDim2.new(1, -16, 0, 72)
CASE_RUNTIME.miniCardsRow.Position = UDim2.new(0, 8, 0, 38)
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

	local totalDropCount = math.min(#wonList, CASE_RUNTIME.HARD_MAX_OPEN_COUNT)
	local hasAutoSoldInfo = type(autoSoldSuffix) == "string" and autoSoldSuffix ~= ""
	local multiGrid = (totalDropCount > 3)
	local count, feedW, feedH, gridCols, gridRows
	if multiGrid then
		count = totalDropCount
		gridRows = 2
		gridCols = math.ceil(count / 2)
		feedW = math.min(720, gridCols * 138 + (gridCols - 1) * 6 + 16)
		feedH = 185 + (hasAutoSoldInfo and 18 or 0)
		CASE_RUNTIME.miniDropFeed.Size = UDim2.new(0, feedW, 0, feedH)
		CASE_RUNTIME.miniCardsRow.Size = UDim2.new(1, -16, 0, 138)
		CASE_RUNTIME.Chrome.layoutFeed()
	else
		gridRows = 1
		count, feedW, feedH = 1, 320, 117 + (hasAutoSoldInfo and 18 or 0)
		for c = math.clamp(totalDropCount, 1, 3), 1, -1 do
			count = c
			feedW = (c == 1) and 320 or ((c == 2) and 460 or 590)
			CASE_RUNTIME.miniDropFeed.Size = UDim2.new(0, feedW, 0, feedH)
			CASE_RUNTIME.miniCardsRow.Size = UDim2.new(1, -16, 0, 72)
			local fitK, fullK = CASE_RUNTIME.Chrome.layoutFeed()   -- над кнопкой «Заработать», без наездов
			if fitK and fullK and fitK >= fullK * 0.8 then break end
		end
		gridCols = count
	end

	local totalPrice = 0
	for i = 1, totalDropCount do
		totalPrice += math.max(0, math.floor(tonumber(wonList[i] and wonList[i].Price) or 0))
	end
	CASE_RUNTIME.miniFeedHeader.Text = string.format(
		'ДРОП ×%d   <font color="#819EB3">|</font>   <font color="#D5E6ED">ИТОГО</font>  <font color="#FFE29B">$%s</font>',
		totalDropCount, CASE_RUNTIME.formatCompactMoney(totalPrice))
	CASE_RUNTIME.miniFeedSaleInfo.Visible = hasAutoSoldInfo
	CASE_RUNTIME.miniFeedSaleInfo.Text = hasAutoSoldInfo and autoSoldSuffix or ""

	local gapX = multiGrid and 6 or 8
	local gapY = 6
	local rowW = feedW - 16
	local cardW = math.floor((rowW - gapX * (gridCols - 1)) / gridCols)
	local cardH = multiGrid and 66 or 72

	for i = 1, count do
		local item = wonList[i]
		if item then
			local rColor = CASE_RUNTIME.RarityColors[item.Rarity] or CASE_RUNTIME.THEME.Border
			local mutation = CASE_RUNTIME.getMutation(item)
			local wear = CASE_RUNTIME.getWear(item)
			local accent = mutation and mutation.Color or rColor

			local row = multiGrid and math.floor((i - 1) / gridCols) or 0
			local col = multiGrid and ((i - 1) % gridCols) or (i - 1)

			local card = Instance.new("Frame")
			card.Name = "MiniDropCard_" .. tostring(i)
			card.Size = UDim2.new(0, cardW, 0, cardH)
			card.Position = UDim2.new(0, col * (cardW + gapX), 0, row * (cardH + gapY))
			card.BackgroundColor3 = Color3.fromRGB(13, 32, 52):Lerp(rColor, .12)
			card.BorderSizePixel = 0
			card.ZIndex = 20
			card.Parent = CASE_RUNTIME.miniCardsRow
			CASE_RUNTIME.addCorner(card, multiGrid and 8 or 10)
			CASE_RUNTIME.addStroke(card, accent:Lerp(Color3.new(1, 1, 1), .12), 1.3, 0.14)
			local edge = Instance.new("Frame") edge.Name = "RarityAccent" edge.Position = UDim2.fromOffset(1, 7)
			edge.Size = UDim2.new(0, 3, 1, -14) edge.BackgroundColor3 = accent
			edge.BorderSizePixel = 0 edge.ZIndex = 21 edge.Active = false edge.Parent = card CASE_RUNTIME.addCorner(edge, 3)

			if multiGrid then
				CASE_RUNTIME.addSkinImage(card, item, caseId, UDim2.new(0, 44, 0, 44), UDim2.new(0, 5, 0.5, -22), 21)

				local titleLbl = Instance.new("TextLabel")
				titleLbl.Size = UDim2.new(1, -55, 0, 24)
				titleLbl.Position = UDim2.new(0, 51, 0, 6)
				titleLbl.BackgroundTransparency = 1
				titleLbl.Font = CASE_RUNTIME.FONT_BOLD
				titleLbl.TextSize = 9
				titleLbl.TextWrapped = true
				titleLbl.TextXAlignment = Enum.TextXAlignment.Left
				titleLbl.TextTruncate = Enum.TextTruncate.AtEnd
				titleLbl.TextColor3 = CASE_RUNTIME.THEME.TextMain
				titleLbl.Text = tostring(item.Name or "")
				titleLbl.ZIndex = 21
				titleLbl.Parent = card

				local priceLbl = Instance.new("TextLabel")
				priceLbl.Size = UDim2.new(1, -55, 0, 16)
				priceLbl.Position = UDim2.new(0, 51, 0, 31)
				priceLbl.BackgroundTransparency = 1
				priceLbl.Font = CASE_RUNTIME.FONT_BLACK
				priceLbl.TextSize = 11
				priceLbl.TextXAlignment = Enum.TextXAlignment.Left
				priceLbl.TextTruncate = Enum.TextTruncate.AtEnd
				priceLbl.TextColor3 = Color3.fromRGB(110, 255, 156)
				priceLbl.Text = "$" .. CASE_RUNTIME.formatCompactMoney(item.Price or 0)
				priceLbl.ZIndex = 21
				priceLbl.Parent = card

				local metaLbl = Instance.new("TextLabel")
				metaLbl.Size = UDim2.new(1, -55, 0, 12)
				metaLbl.Position = UDim2.new(0, 51, 0, 48)
				metaLbl.BackgroundTransparency = 1
				metaLbl.Font = CASE_RUNTIME.FONT_BOLD
				metaLbl.TextSize = 8
				metaLbl.TextXAlignment = Enum.TextXAlignment.Left
				metaLbl.TextTruncate = Enum.TextTruncate.AtEnd
				metaLbl.TextColor3 = accent
				metaLbl.Text = wear and wear.Short or (item.Rarity or "")
				metaLbl.ZIndex = 21
				metaLbl.Parent = card
			else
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
		end
	end

	CASE_RUNTIME.miniFeedStroke.Color = Color3.fromRGB(232, 193, 108)
	CASE_RUNTIME.miniFeedStop.Visible = CASE_RUNTIME.autoSpinEnabled
	CASE_RUNTIME.miniDropFeed.Visible = true

	-- Автоскрытие через 3с — но только если фид всё ещё «наш».
	-- Раньше проверялся и токен, и из-за этого при следующем прокруте
	-- (который увеличивал токен) таймер предыдущего вызова мог погасить
	-- уже НОВЫЙ фид. Теперь гасим только если токен не менялся.
	task.delay(3.0, function()
		if myToken == CASE_RUNTIME.miniFeedToken and not CASE_RUNTIME.autoSpinEnabled then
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
		CardH = 186,
	},
	[2] = {
		PanelW = 860,
		PanelH = 670,
		ReelsH = 272,
		LaneH = 132,
		LaneGap = 8,
		CardH = 126,
	},
	[3] = {
		PanelW = 900,
		PanelH = 760,
		ReelsH = 360,
		LaneH = 114,
		LaneGap = 9,
		CardH = 110,
		Cols = 1,
		CardW = 184,
		TotalCards = 55,
		WinIndex = 48,
	},
	[4] = { PanelW = 920, PanelH = 780, ReelsH = 384, LaneH = 91,  LaneGap = 6, ColGap = 10, CardH = 87,  Cols = 1, CardW = 160, TotalCards = 36, WinIndex = 30 },
	[5] = { PanelW = 920, PanelH = 780, ReelsH = 384, LaneH = 124, LaneGap = 6, ColGap = 10, CardH = 118, Cols = 2, CardW = 156, TotalCards = 36, WinIndex = 30 },
	[6] = { PanelW = 920, PanelH = 780, ReelsH = 384, LaneH = 124, LaneGap = 6, ColGap = 10, CardH = 118, Cols = 2, CardW = 156, TotalCards = 36, WinIndex = 30 },
	[7] = { PanelW = 920, PanelH = 780, ReelsH = 384, LaneH = 91,  LaneGap = 6, ColGap = 10, CardH = 87,  Cols = 2, CardW = 156, TotalCards = 36, WinIndex = 30 },
	[8] = { PanelW = 920, PanelH = 780, ReelsH = 384, LaneH = 91,  LaneGap = 6, ColGap = 10, CardH = 87,  Cols = 2, CardW = 156, TotalCards = 36, WinIndex = 30 },
	[9] = { PanelW = 920, PanelH = 780, ReelsH = 384, LaneH = 72,  LaneGap = 6, ColGap = 10, CardH = 68,  Cols = 2, CardW = 172, TotalCards = 36, WinIndex = 30 },
	[10] = { PanelW = 920, PanelH = 780, ReelsH = 384, LaneH = 72, LaneGap = 6, ColGap = 10, CardH = 68,  Cols = 2, CardW = 172, TotalCards = 36, WinIndex = 30 },
}

CASE_RUNTIME.CARD_WIDTH = 184
CASE_RUNTIME.CARD_GAP = 10
CASE_RUNTIME.TOTAL_CARDS = 55
CASE_RUNTIME.WIN_INDEX = 48
CASE_RUNTIME.HARD_MAX_OPEN_COUNT = 10

function CASE_RUNTIME.getMaxOpenCount()
	local baseMax = 3
	local attr = tonumber(CASE_RUNTIME.ReplicatedStorage:GetAttribute("MaxCaseOpenCount"))
	if attr and attr == attr and attr ~= math.huge and attr ~= -math.huge and attr >= 1 then
		baseMax = math.floor(attr)
	end
	local bonus = math.max(0, math.floor(tonumber(CASE_RUNTIME.player:GetAttribute("PersonalOpenBonus")) or 0))
	return math.clamp(baseMax + bonus, 1, CASE_RUNTIME.HARD_MAX_OPEN_COUNT)
end

function CASE_RUNTIME.getActiveFastSpin()
	local now = os.time()
	local endsAt = tonumber(CASE_RUNTIME.ReplicatedStorage:GetAttribute("FastSpinEndsAt")) or 0
	local bestMult = 1
	local bestRem = 0
	if endsAt > now then
		bestMult = math.clamp(tonumber(CASE_RUNTIME.ReplicatedStorage:GetAttribute("FastSpinMultiplier")) or 3, 1, 5)
		bestRem = endsAt - now
	end
	local pFastEnd = tonumber(CASE_RUNTIME.player:GetAttribute("ShopFastSpinEndAt")) or 0
	if pFastEnd > now and 2.5 >= bestMult then
		bestMult = 2.5
		bestRem = pFastEnd - now
	end
	if CASE_RUNTIME.player:GetAttribute("HasTurboSpin") == true and 2.5 >= bestMult then
		bestMult = 2.5
		bestRem = 0
	end
	if bestMult > 1 then
		return true, bestMult, bestRem
	end
	return false, 1, 0
end

function CASE_RUNTIME.formatCountdownMMSS(totalSecs)
	local s = math.max(0, math.floor(tonumber(totalSecs) or 0))
	local h = math.floor(s / 3600)
	local m = math.floor((s % 3600) / 60)
	local r = s % 60
	if h > 0 then
		return string.format("%d:%02d:%02d", h, m, r)
	end
	return string.format("%02d:%02d", m, r)
end

CASE_RUNTIME.casePanelShadow = Instance.new("Frame")
CASE_RUNTIME.casePanelShadow.Name = "CaseOpeningPanelShadow"
CASE_RUNTIME.casePanelShadow.AnchorPoint = Vector2.new(0.5, 0.5)
CASE_RUNTIME.casePanelShadow.Size = UDim2.new(0, 820, 0, 600)
CASE_RUNTIME.casePanelShadow.Position = UDim2.new(0.5, 0, 0.5, 22)
CASE_RUNTIME.casePanelShadow.BackgroundColor3 = Color3.fromRGB(1, 5, 12)
CASE_RUNTIME.casePanelShadow.BackgroundTransparency = 1 -- [NO-DIM] тень-подложка окна открытия кейса убрана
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
CASE_RUNTIME.caseTitleLabel.Size = UDim2.new(1, -172, 1, 0)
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

-- Компактный степпер (− / ×N / +) появляется внутри OpenCountGroup, когда админ ставит лимит > 3
local function createExtraModeBtn(name, labelText, xPos, widthPx, textSize)
	local btn = Instance.new("TextButton")
	btn.Name = name
	btn.Size = UDim2.new(0, widthPx, 1, -10)
	btn.Position = UDim2.new(0, xPos, 0, 5)
	btn.BackgroundTransparency = 1
	btn.BorderSizePixel = 0
	btn.Font = CASE_RUNTIME.FONT_BLACK
	btn.TextSize = textSize or 14
	btn.TextColor3 = Color3.fromRGB(226, 232, 240)
	btn.TextTransparency = 0
	btn.Text = labelText
	btn.ZIndex = 34
	btn.Visible = false
	btn.Parent = CASE_RUNTIME.modeGroup
	CASE_RUNTIME.addButtonTextStroke(btn)
	local bg = CASE_RUNTIME.createControlButtonBackground(CASE_RUNTIME.modeGroup, name .. "Background", btn.Size, btn.Position, 33, 8)
	bg.BackgroundColor3 = Color3.fromHex("#1F2937")
	bg.Visible = false
	CASE_RUNTIME.modeButtonBackgrounds[btn] = bg
	local grad = CASE_RUNTIME.addGradient(bg, CASE_RUNTIME.CONTROL_COLORS.ModeTop, CASE_RUNTIME.CONTROL_COLORS.ModeBottom, 90)
	grad.Enabled = false
	CASE_RUNTIME.modeButtonGradients[btn] = grad
	CASE_RUNTIME.modeButtonStrokes[btn] = CASE_RUNTIME.addStroke(bg, CASE_RUNTIME.CONTROL_COLORS.AutoOffBorder, 1, 0.35)
	CASE_RUNTIME.modeButtonScaleGroups[btn] = {CASE_RUNTIME.createUIScale(bg), CASE_RUNTIME.createUIScale(btn)}
	return btn, bg
end
CASE_RUNTIME.modeMinusBtn, CASE_RUNTIME.modeMinusBg = createExtraModeBtn("OpenCountMinus", "−", 147, 30, 16)
CASE_RUNTIME.modeCustomBtn, CASE_RUNTIME.modeCustomBg = createExtraModeBtn("OpenCountCustom", "×4", 180, 52, 13)
CASE_RUNTIME.modePlusBtn, CASE_RUNTIME.modePlusBg = createExtraModeBtn("OpenCountPlus", "+", 235, 30, 16)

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
CASE_RUNTIME.dropListFrame.ClipsDescendants = true
CASE_RUNTIME.dropListFrame.AutomaticCanvasSize = Enum.AutomaticSize.None
CASE_RUNTIME.dropListFrame.ScrollingDirection = Enum.ScrollingDirection.Y
CASE_RUNTIME.MobileUI.LockScrollY(CASE_RUNTIME.dropListFrame, 6, 5) -- [MOBILE] только Phone/Tablet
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
CASE_RUNTIME.dropListPadding.PaddingRight = UDim.new(0, 10)
CASE_RUNTIME.dropListPadding.Parent = CASE_RUNTIME.dropListFrame

CASE_RUNTIME.dropGridLayout = nil
CASE_RUNTIME.dropContentsCacheKey = nil
CASE_RUNTIME.dropGridLayoutConnection = nil
CASE_RUNTIME.previewLanesCacheKey = nil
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
	local dropH = math.max(148, math.min(160, panelH - dropY - 14))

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
	if CASE_RUNTIME.layoutModeGroupControls then
		CASE_RUNTIME.layoutModeGroupControls()
	end
	CASE_RUNTIME.contentsHeader.Position = UDim2.new(0, CASE_RUNTIME.CASE_CONTENT_MARGIN, 0, headerY)
	CASE_RUNTIME.contentsHeaderLine.Position = UDim2.new(0, 440, 0, headerY + 11)
	CASE_RUNTIME.contentsSurface.Position = UDim2.new(0, CASE_RUNTIME.CASE_CONTENT_MARGIN - 8, 0, headerY - 8)
	CASE_RUNTIME.contentsSurface.Size = UDim2.new(1, -(CASE_RUNTIME.CASE_CONTENT_MARGIN * 2 - 16), 0, dropY + dropH - headerY + 16)
	CASE_RUNTIME.dropListFrame.Position = UDim2.new(0, CASE_RUNTIME.CASE_CONTENT_MARGIN, 0, dropY)
	CASE_RUNTIME.dropListFrame.Size = UDim2.new(1, -(CASE_RUNTIME.CASE_CONTENT_MARGIN * 2), 0, dropH)

	if CASE_RUNTIME.dropGridLayout then
		local innerW = (panelW - (CASE_RUNTIME.CASE_CONTENT_MARGIN * 2)) - 18 - 10
		local gap = 8
		local cols = 3
		if innerW < 340 then cols = 1
		elseif innerW < 540 then cols = 2
		elseif innerW >= 700 then cols = 4 end
		local cellW = math.floor((innerW - gap * (cols - 1)) / cols)
		cellW = math.clamp(cellW, 96, 260)
		CASE_RUNTIME.dropGridLayout.FillDirectionMaxCells = cols
		CASE_RUNTIME.dropGridLayout.CellSize = UDim2.new(0, cellW, 0, 132)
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

	local maxOpen = CASE_RUNTIME.getMaxOpenCount()
	if maxOpen > 3 and not isFree then
		local displayCustom = (CASE_RUNTIME.selectedOpenCount >= 4) and CASE_RUNTIME.selectedOpenCount or maxOpen
		CASE_RUNTIME.modeCustomBtn.Text = "×" .. tostring(displayCustom)
	end

	paintModeButton(CASE_RUNTIME.mode1Btn, CASE_RUNTIME.selectedOpenCount == 1, false)
	paintModeButton(CASE_RUNTIME.mode2Btn, CASE_RUNTIME.selectedOpenCount == 2, isFree or maxOpen < 2)
	paintModeButton(CASE_RUNTIME.mode3Btn, CASE_RUNTIME.selectedOpenCount == 3, isFree or maxOpen < 3)
	if CASE_RUNTIME.modeMinusBtn then
		paintModeButton(CASE_RUNTIME.modeMinusBtn, false, isFree or CASE_RUNTIME.selectedOpenCount <= 1)
		paintModeButton(CASE_RUNTIME.modeCustomBtn, CASE_RUNTIME.selectedOpenCount >= 4, isFree or maxOpen < 4)
		paintModeButton(CASE_RUNTIME.modePlusBtn, false, isFree or CASE_RUNTIME.selectedOpenCount >= maxOpen)
	end
end

function CASE_RUNTIME.layoutModeGroupControls()
	local maxOpen = CASE_RUNTIME.getMaxOpenCount()
	local extended = (maxOpen > 3)
	local groupW = extended and 270 or 184
	CASE_RUNTIME.modeGroup.Size = UDim2.new(0, groupW, 1, 0)

	local function placePair(btn, xPos, wPx, visible)
		local bg = CASE_RUNTIME.modeButtonBackgrounds[btn]
		btn.Visible = visible
		btn.Size = UDim2.new(0, wPx, 1, -10)
		btn.Position = UDim2.new(0, xPos, 0, 5)
		if bg then
			bg.Visible = visible
			bg.Size = btn.Size
			bg.Position = btn.Position
		end
	end

	if extended then
		placePair(CASE_RUNTIME.mode1Btn, 5, 42, true)
		placePair(CASE_RUNTIME.mode2Btn, 51, 42, true)
		placePair(CASE_RUNTIME.mode3Btn, 97, 42, true)
		placePair(CASE_RUNTIME.modeMinusBtn, 145, 32, true)
		placePair(CASE_RUNTIME.modeCustomBtn, 180, 52, true)
		placePair(CASE_RUNTIME.modePlusBtn, 235, 30, true)
	else
		placePair(CASE_RUNTIME.mode1Btn, 5, 54, maxOpen >= 1)
		placePair(CASE_RUNTIME.mode2Btn, 65, 54, maxOpen >= 2)
		placePair(CASE_RUNTIME.mode3Btn, 125, 54, maxOpen >= 3)
		placePair(CASE_RUNTIME.modeMinusBtn, 145, 32, false)
		placePair(CASE_RUNTIME.modeCustomBtn, 180, 52, false)
		placePair(CASE_RUNTIME.modePlusBtn, 235, 30, false)
		if maxOpen == 1 then
			CASE_RUNTIME.modeGroup.Size = UDim2.new(0, 64, 1, 0)
			groupW = 64
		elseif maxOpen == 2 then
			CASE_RUNTIME.modeGroup.Size = UDim2.new(0, 124, 1, 0)
			groupW = 124
		end
	end

	local openX = groupW + 12
	local openWOffset = -(groupW + 12 + 178 + 12)
	CASE_RUNTIME.openBtn.Position = UDim2.new(0, openX, 0, 0)
	CASE_RUNTIME.openBtn.Size = UDim2.new(1, openWOffset, 1, 0)
	if CASE_RUNTIME.openBtnBackground then
		CASE_RUNTIME.openBtnBackground.Position = CASE_RUNTIME.openBtn.Position
		CASE_RUNTIME.openBtnBackground.Size = CASE_RUNTIME.openBtn.Size
	end
end

CASE_RUNTIME.layoutModeGroupControls()
CASE_RUNTIME.updateModeButtonsVisual()
for _, modeButton in ipairs({CASE_RUNTIME.mode1Btn, CASE_RUNTIME.mode2Btn, CASE_RUNTIME.mode3Btn, CASE_RUNTIME.modeMinusBtn, CASE_RUNTIME.modeCustomBtn, CASE_RUNTIME.modePlusBtn}) do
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
		if CASE_RUNTIME.miniFeedStop then CASE_RUNTIME.miniFeedStop.Visible = false end
		local token = CASE_RUNTIME.miniFeedToken
		task.delay(3, function()
			if token == CASE_RUNTIME.miniFeedToken and not CASE_RUNTIME.autoSpinEnabled then CASE_RUNTIME.hideMiniDropFeed() end
		end)
	end
end

function CASE_RUNTIME.refreshOpenButtonState()
	CASE_RUNTIME.updateModeButtonsVisual()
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

-- Живое обновление окна открытия при смене языка: переставляем канонические
-- тексты (глобальный переводчик переведёт их сам), выбранный множитель
-- selectedOpenCount при этом не трогаем — сбросa режима открытия нет.
CASE_RUNTIME.player:GetAttributeChangedSignal("Setting_Language"):Connect(function()
	if CASE_RUNTIME.refreshOpenButtonState then
		pcall(CASE_RUNTIME.refreshOpenButtonState)
	end
	if CASE_RUNTIME.setAutoSpin then
		pcall(function() CASE_RUNTIME.setAutoSpin(CASE_RUNTIME.autoSpinEnabled) end)
	end
	if CASE_RUNTIME.casePanel and CASE_RUNTIME.casePanel.Visible and CASE_RUNTIME.currentCaseId and CASE_RUNTIME.rebuildCaseContents then
		pcall(function() CASE_RUNTIME.rebuildCaseContents(CASE_RUNTIME.currentCaseId) end)
	end
	if CASE_RUNTIME.skinDetailsOverlay and CASE_RUNTIME.skinDetailsOverlay.Visible and CASE_RUNTIME.lastDetailsItem and CASE_RUNTIME.showSkinDetails then
		pcall(function()
			CASE_RUNTIME.showSkinDetails(CASE_RUNTIME.lastDetailsItem, CASE_RUNTIME.lastDetailsCaseId, CASE_RUNTIME.lastDetailsChance)
		end)
	end
end)

function CASE_RUNTIME.setOpenCountMode(count, animated)
	if CASE_RUNTIME.isSpinning then return end
	local maxOpen = CASE_RUNTIME.getMaxOpenCount()
	CASE_RUNTIME.selectedOpenCount = math.clamp(math.floor(tonumber(count) or 1), 1, maxOpen)
	CASE_RUNTIME.layoutModeGroupControls()
	CASE_RUNTIME.updateModeButtonsVisual()
	CASE_RUNTIME.applyCasePanelLayout(CASE_RUNTIME.selectedOpenCount, animated == true)
	CASE_RUNTIME.refreshOpenButtonState()
	if CASE_RUNTIME.rebuildPreviewLanes then
		CASE_RUNTIME.rebuildPreviewLanes(CASE_RUNTIME.selectedOpenCount, CASE_RUNTIME.currentCaseId)
	end
end

CASE_RUNTIME.modeMinusBtn.Activated:Connect(function()
	if CASE_RUNTIME.currentCaseCurrency == "Free" then return end
	CASE_RUNTIME.setOpenCountMode(CASE_RUNTIME.selectedOpenCount - 1, CASE_RUNTIME.casePanel.Visible)
end)
CASE_RUNTIME.modePlusBtn.Activated:Connect(function()
	if CASE_RUNTIME.currentCaseCurrency == "Free" then return end
	CASE_RUNTIME.setOpenCountMode(CASE_RUNTIME.selectedOpenCount + 1, CASE_RUNTIME.casePanel.Visible)
end)
CASE_RUNTIME.modeCustomBtn.Activated:Connect(function()
	if CASE_RUNTIME.currentCaseCurrency == "Free" then return end
	local maxOpen = CASE_RUNTIME.getMaxOpenCount()
	if maxOpen < 4 then return end
	if CASE_RUNTIME.selectedOpenCount < 4 then
		CASE_RUNTIME.setOpenCountMode(maxOpen, CASE_RUNTIME.casePanel.Visible)
	elseif CASE_RUNTIME.selectedOpenCount < maxOpen then
		CASE_RUNTIME.setOpenCountMode(maxOpen, CASE_RUNTIME.casePanel.Visible)
	else
		CASE_RUNTIME.setOpenCountMode(4, CASE_RUNTIME.casePanel.Visible)
	end
end)

CASE_RUNTIME.ReplicatedStorage:GetAttributeChangedSignal("MaxCaseOpenCount"):Connect(function()
	local maxOpen = CASE_RUNTIME.getMaxOpenCount()
	if CASE_RUNTIME.selectedOpenCount > maxOpen then
		CASE_RUNTIME.selectedOpenCount = maxOpen
	end
	if CASE_RUNTIME.layoutModeGroupControls then
		CASE_RUNTIME.layoutModeGroupControls()
	end
	if CASE_RUNTIME.updateModeButtonsVisual then
		CASE_RUNTIME.updateModeButtonsVisual()
	end
	if not CASE_RUNTIME.isSpinning then
		CASE_RUNTIME.applyCasePanelLayout(CASE_RUNTIME.selectedOpenCount, false)
		CASE_RUNTIME.refreshOpenButtonState()
		if CASE_RUNTIME.rebuildPreviewLanes then
			CASE_RUNTIME.rebuildPreviewLanes(CASE_RUNTIME.selectedOpenCount, CASE_RUNTIME.currentCaseId)
		end
	end
end)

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
			-- Атлас каталога: иконка бесплатного кейса — таймер на кулдауне,
			-- подарок когда готов. Текст выше не трогаем (локализация по строке).
			if entry.Icon and entry.Icon.Parent then
				CASE_RUNTIME.catalogAtlasApply(entry.Icon, rem > 0 and "Timer" or "Gift", Enum.ScaleType.Fit)
			end
		end
	end
	CASE_RUNTIME.refreshOpenButtonState()
end

CASE_RUNTIME.mode1Btn.Activated:Connect(function()
	CASE_RUNTIME.setOpenCountMode(1, CASE_RUNTIME.casePanel.Visible)
end)

CASE_RUNTIME.mode2Btn.Activated:Connect(function()
	if CASE_RUNTIME.currentCaseCurrency == "Free" then return end
	CASE_RUNTIME.setOpenCountMode(2, CASE_RUNTIME.casePanel.Visible)
end)

CASE_RUNTIME.mode3Btn.Activated:Connect(function()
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
CASE_RUNTIME.skinDetailsOverlay.BackgroundTransparency = 1 -- [NO-DIM] затемнение за окном осмотра убрано
CASE_RUNTIME.skinDetailsOverlay.BorderSizePixel = 0
CASE_RUNTIME.skinDetailsOverlay.Active = true
CASE_RUNTIME.skinDetailsOverlay.Visible = false
CASE_RUNTIME.skinDetailsOverlay.ZIndex = 70
CASE_RUNTIME.skinDetailsOverlay.Parent = CASE_RUNTIME.screenGui

CASE_RUNTIME.skinDetailsPanel = Instance.new("Frame")
CASE_RUNTIME.skinDetailsPanel.Name = "SkinDetailsPanel"
CASE_RUNTIME.skinDetailsPanel.AnchorPoint = Vector2.new(0.5, 0.5)
CASE_RUNTIME.skinDetailsPanel.Size = UDim2.new(0, 640, 0, 432) -- [BIG] окно осмотра увеличено (было 460x412), скин виден крупнее
CASE_RUNTIME.skinDetailsPanel.Position = UDim2.new(0.5, 0, 0.5, 0)
CASE_RUNTIME.skinDetailsPanel.BackgroundColor3 = CASE_RUNTIME.THEME.BgDeep
CASE_RUNTIME.skinDetailsPanel.BackgroundTransparency = CASE_RUNTIME.THEME.GlassPanel
CASE_RUNTIME.skinDetailsPanel.BorderSizePixel = 0
CASE_RUNTIME.skinDetailsPanel.ZIndex = 71
CASE_RUNTIME.skinDetailsPanel.Parent = CASE_RUNTIME.skinDetailsOverlay
CASE_RUNTIME.addCorner(CASE_RUNTIME.skinDetailsPanel, 16)
CASE_RUNTIME.detailsStroke = CASE_RUNTIME.addStroke(CASE_RUNTIME.skinDetailsPanel, CASE_RUNTIME.THEME.Border, 2, 0.05)
local function computeDetailsFitScale() -- [BIG] окно стало больше: на маленьких экранах вписываем его целиком через существующий DetailsOpenScale (только вниз; обычный ПК = 1, без изменений)
	local panel = CASE_RUNTIME.skinDetailsPanel
	local cam = workspace.CurrentCamera
	if not panel or not cam then return 1 end
	local pw, ph = panel.Size.X.Offset, panel.Size.Y.Offset
	local vw, vh = cam.ViewportSize.X, cam.ViewportSize.Y
	if pw <= 0 or ph <= 0 or vw <= 0 or vh <= 0 then return 1 end
	return math.clamp(math.min((vw * 0.96) / pw, (vh * 0.94) / ph), 0.3, 1)
end

CASE_RUNTIME.detailsTitle = Instance.new("TextLabel")
CASE_RUNTIME.detailsTitle.Name = "SkinTitle"
CASE_RUNTIME.detailsTitle.Size = UDim2.new(1, -76, 0, 40)
CASE_RUNTIME.detailsTitle.Position = UDim2.new(0, 20, 0, 13)
CASE_RUNTIME.detailsTitle.BackgroundTransparency = 1
CASE_RUNTIME.detailsTitle.Font = CASE_RUNTIME.FONT_BLACK
CASE_RUNTIME.detailsTitle.TextSize = 20
CASE_RUNTIME.detailsTitle.TextXAlignment = Enum.TextXAlignment.Left
CASE_RUNTIME.detailsTitle.TextColor3 = CASE_RUNTIME.THEME.TextMain
CASE_RUNTIME.detailsTitle.TextTruncate = Enum.TextTruncate.AtEnd
CASE_RUNTIME.detailsTitle.Text = "Информация о скине"
CASE_RUNTIME.detailsTitle.ZIndex = 72
CASE_RUNTIME.detailsTitle.Parent = CASE_RUNTIME.skinDetailsPanel

CASE_RUNTIME.detailsClose = Instance.new("TextButton")
CASE_RUNTIME.detailsClose.Name = "CloseDetails"
CASE_RUNTIME.detailsClose.Size = UDim2.new(0, 36, 0, 36)
CASE_RUNTIME.detailsClose.Position = UDim2.new(1, -50, 0, 13)
CASE_RUNTIME.detailsClose.BackgroundColor3 = CASE_RUNTIME.THEME.Red
CASE_RUNTIME.detailsClose.BorderSizePixel = 0
CASE_RUNTIME.detailsClose.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.detailsClose.TextSize = 16
CASE_RUNTIME.detailsClose.TextColor3 = CASE_RUNTIME.THEME.TextMain
CASE_RUNTIME.detailsClose.Text = "X"
CASE_RUNTIME.detailsClose.ZIndex = 73
CASE_RUNTIME.detailsClose.Parent = CASE_RUNTIME.skinDetailsPanel
if CASE_RUNTIME.MobileUI.IsMobile() then -- [MOBILE] крестик 40px для пальца; заголовок уже на 80px — не наезжает на него
	CASE_RUNTIME.detailsClose.Size = UDim2.new(0, 40, 0, 40)
	CASE_RUNTIME.detailsClose.Position = UDim2.new(1, -50, 0, 10)
	CASE_RUNTIME.detailsTitle.Size = UDim2.new(1, -80, 0, 38)
end
CASE_RUNTIME.addCorner(CASE_RUNTIME.detailsClose, 8)
CASE_RUNTIME.bindHover(CASE_RUNTIME.detailsClose, CASE_RUNTIME.THEME.Red, Color3.fromRGB(235, 78, 84))

CASE_RUNTIME.detailsImageHolder = Instance.new("Frame")
CASE_RUNTIME.detailsImageHolder.Name = "ImageHolder"
CASE_RUNTIME.detailsImageHolder.Size = UDim2.new(0, 300, 0, 300) -- [BIG] холдер осмотра увеличен (было 192x192): скин заметно крупнее
CASE_RUNTIME.detailsImageHolder.Position = UDim2.new(0, 20, 0, 66)
CASE_RUNTIME.detailsImageHolder.BackgroundColor3 = Color3.fromRGB(11, 14, 21)
CASE_RUNTIME.detailsImageHolder.BorderSizePixel = 0
CASE_RUNTIME.detailsImageHolder.ZIndex = 72
CASE_RUNTIME.detailsImageHolder.Parent = CASE_RUNTIME.skinDetailsPanel
CASE_RUNTIME.addCorner(CASE_RUNTIME.detailsImageHolder, 12)
CASE_RUNTIME.detailsImageStroke = CASE_RUNTIME.addStroke(CASE_RUNTIME.detailsImageHolder, CASE_RUNTIME.THEME.Border, 1.6, 0.1)

-- [3D] Стейдж псевдо-3D осмотра: слои того же спрайта (тень/призраки/контур/арт/блик)
-- смещаются при вращении с разной глубиной — получается объём без 3D-моделей.
CASE_RUNTIME.inspectStage = Instance.new("Frame")
CASE_RUNTIME.inspectStage.Name = "Inspect3DStage"
CASE_RUNTIME.inspectStage.Size = UDim2.new(1, 0, 1, 0)
CASE_RUNTIME.inspectStage.Position = UDim2.new(0, 0, 0, 0)
CASE_RUNTIME.inspectStage.BackgroundTransparency = 1
CASE_RUNTIME.inspectStage.BorderSizePixel = 0
CASE_RUNTIME.inspectStage.ClipsDescendants = true
CASE_RUNTIME.inspectStage.Active = false
CASE_RUNTIME.inspectStage.ZIndex = 74
CASE_RUNTIME.inspectStage.Parent = CASE_RUNTIME.detailsImageHolder

CASE_RUNTIME.inspectFloorShadow = Instance.new("Frame")
CASE_RUNTIME.inspectFloorShadow.Name = "InspectFloorShadow"
CASE_RUNTIME.inspectFloorShadow.AnchorPoint = Vector2.new(0.5, 1)
CASE_RUNTIME.inspectFloorShadow.Position = UDim2.new(0.5, 0, 1, -28)
CASE_RUNTIME.inspectFloorShadow.Size = UDim2.new(0, 150, 0, 15)
CASE_RUNTIME.inspectFloorShadow.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
CASE_RUNTIME.inspectFloorShadow.BackgroundTransparency = 0.55
CASE_RUNTIME.inspectFloorShadow.BorderSizePixel = 0
CASE_RUNTIME.inspectFloorShadow.Active = false
CASE_RUNTIME.inspectFloorShadow.ZIndex = 73
CASE_RUNTIME.inspectFloorShadow.Parent = CASE_RUNTIME.inspectStage
Instance.new("UICorner", CASE_RUNTIME.inspectFloorShadow).CornerRadius = UDim.new(1, 0)
local floorShadowGradient = Instance.new("UIGradient")
floorShadowGradient.Transparency = NumberSequence.new({NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.25, 0.2), NumberSequenceKeypoint.new(0.75, 0.2), NumberSequenceKeypoint.new(1, 1)})
floorShadowGradient.Parent = CASE_RUNTIME.inspectFloorShadow


-- [3D] Настоящий 3D-осмотр: модель ищется в ReplicatedStorage/Assets (SkinModels/Skins) или ReplicatedStorage/SkinModels
-- по имени скина (или item.ModelName). Сейчас скины в проекте — 2D-спрайты атласа, поэтому без файлов моделей сработает фоллбэк ниже.
local function findSkinModel(item)
	if not item then return nil end
	local names = {}
	local function addSkinModelName(value)
		if typeof(value) == "string" and value ~= "" then table.insert(names, value) end
	end
	addSkinModelName(item.ModelName)
	addSkinModelName(item.Name)
	if typeof(item.Name) == "string" then
		addSkinModelName(item.Name:gsub("%s+", ""))
		addSkinModelName(item.Name:gsub("[^%w]+", "_"))
	end
	addSkinModelName(item.Id)
	addSkinModelName(item.SkinId)
	local containers = {}
	local function addSkinModelContainer(container)
		if container then table.insert(containers, container) end
	end
	local replicatedStorage = game:GetService("ReplicatedStorage")
	addSkinModelContainer(replicatedStorage:FindFirstChild("SkinModels"))
	local assetsFolder = replicatedStorage:FindFirstChild("Assets")
	if assetsFolder then
		addSkinModelContainer(assetsFolder:FindFirstChild("SkinModels"))
		addSkinModelContainer(assetsFolder:FindFirstChild("Skins"))
		addSkinModelContainer(assetsFolder)
	end
	for _, container in ipairs(containers) do
		for _, modelName in ipairs(names) do
			local found = container:FindFirstChild(modelName)
			if found then
				if found:IsA("Model") or found:IsA("BasePart") then return found end
				local innerModel = found:FindFirstChildWhichIsA("Model", true)
				if innerModel then return innerModel end
			end
		end
	end
	return nil
end

local function clearInspect3DModel()
	inspectModelActive = false
	if CASE_RUNTIME.inspectWorld then CASE_RUNTIME.inspectWorld:ClearAllChildren() end
	if CASE_RUNTIME.inspectViewport then CASE_RUNTIME.inspectViewport.Visible = false end
end
CASE_RUNTIME.clearInspect3DModel = clearInspect3DModel

local function setupInspect3DModel(template)
	if not template or not CASE_RUNTIME.inspectViewport or not CASE_RUNTIME.inspectWorld then return false end
	local ok, result = pcall(function()
		local clone = template:Clone()
		local bboxCFrame, bboxSize
		if clone:IsA("Model") then
			bboxCFrame, bboxSize = clone:GetBoundingBox()
		elseif clone:IsA("BasePart") then
			bboxCFrame, bboxSize = clone.CFrame, clone.Size
		else
			clone:Destroy()
			return false
		end
		if not bboxSize or bboxSize.Magnitude <= 0 or bboxSize.Magnitude > 5000 then
			clone:Destroy()
			return false
		end
		local radius = math.max(bboxSize.Magnitude * 0.5, 0.1)
		CASE_RUNTIME.inspectWorld:ClearAllChildren()
		clone.Parent = CASE_RUNTIME.inspectWorld
		for _, descendant in ipairs(clone:GetDescendants()) do
			if descendant:IsA("LuaSourceContainer") then
				descendant:Destroy()
			elseif descendant:IsA("BasePart") then
				descendant.Anchored = true
				descendant.LocalTransparencyModifier = 0
			end
		end
		if clone:IsA("BasePart") then
			clone.Anchored = true
			clone.LocalTransparencyModifier = 0
		end
		clone:PivotTo(CFrame.new(-bboxCFrame.Position) * clone:GetPivot())
		inspectCamDist = math.clamp(radius * 3.1, 5, 80)
		inspectYaw, inspectPitch = 0, inspectHomePitch
		inspectYawVel, inspectPitchVel = 0, 0
		inspectModelActive = true
		CASE_RUNTIME.inspectViewport.Visible = true
		return true
	end)
	if not ok or not result then
		clearInspect3DModel()
		return false
	end
	return true
end

CASE_RUNTIME.inspectViewport = Instance.new("ViewportFrame")
CASE_RUNTIME.inspectViewport.Name = "InspectViewport3D"
CASE_RUNTIME.inspectViewport.Size = UDim2.new(1, 0, 1, 0)
CASE_RUNTIME.inspectViewport.Position = UDim2.new(0, 0, 0, 0)
CASE_RUNTIME.inspectViewport.BackgroundTransparency = 1
CASE_RUNTIME.inspectViewport.BorderSizePixel = 0
CASE_RUNTIME.inspectViewport.Ambient = Color3.fromRGB(190, 190, 190)
CASE_RUNTIME.inspectViewport.LightColor = Color3.fromRGB(255, 240, 214)
CASE_RUNTIME.inspectViewport.LightDirection = Vector3.new(-1, -1, -1)
CASE_RUNTIME.inspectViewport.ZIndex = 75
CASE_RUNTIME.inspectViewport.Visible = false
CASE_RUNTIME.inspectViewport.Parent = CASE_RUNTIME.detailsImageHolder
CASE_RUNTIME.inspectWorld = Instance.new("WorldModel")
CASE_RUNTIME.inspectWorld.Parent = CASE_RUNTIME.inspectViewport
CASE_RUNTIME.inspectCamera = Instance.new("Camera")
CASE_RUNTIME.inspectCamera.FieldOfView = 40
CASE_RUNTIME.inspectCamera.Parent = CASE_RUNTIME.inspectViewport
CASE_RUNTIME.inspectViewport.CurrentCamera = CASE_RUNTIME.inspectCamera

-- Скользящий блик для 2D-фоллбэка: одна полупрозрачная полоса с градиентом, едет за углом наклона.
CASE_RUNTIME.inspectShine = Instance.new("Frame")
CASE_RUNTIME.inspectShine.Name = "InspectShine"
CASE_RUNTIME.inspectShine.AnchorPoint = Vector2.new(0.5, 0.5)
CASE_RUNTIME.inspectShine.Position = UDim2.new(0.5, 0, 0.5, 0)
CASE_RUNTIME.inspectShine.Size = UDim2.new(0, 64, 1, 10)
CASE_RUNTIME.inspectShine.BackgroundColor3 = Color3.new(1, 1, 1)
CASE_RUNTIME.inspectShine.BackgroundTransparency = 0.65
CASE_RUNTIME.inspectShine.BorderSizePixel = 0
CASE_RUNTIME.inspectShine.Active = false
CASE_RUNTIME.inspectShine.ZIndex = 95 -- [EXTRUDE] блик поверх всей стопки слоёв
CASE_RUNTIME.inspectShine.Visible = false -- [NO-SHINE] белая полоса-блик убрана по просьбе игрока
CASE_RUNTIME.inspectShine.Parent = CASE_RUNTIME.inspectStage
Instance.new("UICorner", CASE_RUNTIME.inspectShine).CornerRadius = UDim.new(0, 8)
local shineBandGradient = Instance.new("UIGradient")
shineBandGradient.Transparency = NumberSequence.new({NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.5, 0.25), NumberSequenceKeypoint.new(1, 1)})
shineBandGradient.Parent = CASE_RUNTIME.inspectShine


local inspectAngleX, inspectAngleY = 0, 0
local inspectVelX, inspectVelY = 0, 0
local inspectDragging = false
local inspectDragInput = nil
local inspectDragStartPos = Vector2.zero
local inspectDragStartAngleX, inspectDragStartAngleY = 0, 0
local inspectLastInputClock = 0
local inspectLastTapAt = 0
local inspectLastTapPos = nil
local inspectDragConnections = {}
local inspectYaw, inspectPitch = 0, 0.12
local inspectHomePitch = 0.12
local inspectYawVel, inspectPitchVel = 0, 0
local inspectLastDragPos = nil
local inspectModelActive = false
local inspectCamDist = 10

local function disconnectInspectDrag()
	for _, connection in ipairs(inspectDragConnections) do
		pcall(function() connection:Disconnect() end)
	end
	table.clear(inspectDragConnections)
	inspectDragging = false
	inspectDragInput = nil
end

local function resetInspect3D()
	disconnectInspectDrag()
	inspectAngleX, inspectAngleY = 0, 0
	inspectVelX, inspectVelY = 0, 0
	inspectYaw, inspectPitch = 0, inspectHomePitch
	inspectYawVel, inspectPitchVel = 0, 0
	inspectLastDragPos = nil
end
CASE_RUNTIME.resetInspect3D = resetInspect3D
CASE_RUNTIME.disconnectInspectDrag = disconnectInspectDrag

-- Невидимая кнопка-поверхность поверх слоёв: ловит мышь и палец надёжно и не даёт тачу уехать в скролл окна под оверлеем.
local inspectDragSurface = Instance.new("TextButton")
inspectDragSurface.Name = "InspectDragSurface"
inspectDragSurface.Size = UDim2.new(1, 0, 1, 0)
inspectDragSurface.Position = UDim2.new(0, 0, 0, 0)
inspectDragSurface.BackgroundTransparency = 1
inspectDragSurface.BorderSizePixel = 0
inspectDragSurface.Text = ""
inspectDragSurface.AutoButtonColor = false
inspectDragSurface.Active = true
inspectDragSurface.ZIndex = 76
inspectDragSurface.Parent = CASE_RUNTIME.detailsImageHolder
CASE_RUNTIME.inspectDragSurface = inspectDragSurface

local inspectHint = Instance.new("TextLabel")
inspectHint.Name = "InspectHint"
inspectHint.AnchorPoint = Vector2.new(1, 1)
inspectHint.Position = UDim2.new(1, -6, 1, -5)
inspectHint.Size = UDim2.new(0, 122, 0, 15)
inspectHint.BackgroundColor3 = Color3.fromRGB(6, 8, 14)
inspectHint.BackgroundTransparency = 0.45
inspectHint.BorderSizePixel = 0
inspectHint.Font = CASE_RUNTIME.FONT_BOLD
inspectHint.TextSize = 8
inspectHint.TextColor3 = CASE_RUNTIME.THEME.TextMuted
inspectHint.TextTruncate = Enum.TextTruncate.AtEnd
inspectHint.Text = "Тяни • 2× тап — сброс"
inspectHint.Active = false
inspectHint.ZIndex = 80
inspectHint.Parent = CASE_RUNTIME.detailsImageHolder
CASE_RUNTIME.addCorner(inspectHint, 8)

local inspectUIS = game:GetService("UserInputService")
inspectDragSurface.InputBegan:Connect(function(input)
	if not CASE_RUNTIME.skinDetailsOverlay.Visible then return end
	if input.UserInputType ~= Enum.UserInputType.MouseButton1 and input.UserInputType ~= Enum.UserInputType.Touch then return end
	local tapPos = Vector2.new(input.Position.X, input.Position.Y)
	local tapNow = os.clock()
	if tapNow - inspectLastTapAt < 0.35 and inspectLastTapPos and (tapPos - inspectLastTapPos).Magnitude < 30 then
		resetInspect3D() -- двойной тап/клик — угол в исходное положение
		inspectLastTapAt = 0
		inspectLastTapPos = nil
	else
		inspectLastTapAt = tapNow
		inspectLastTapPos = tapPos
	end
	disconnectInspectDrag()
	inspectDragging = true
	inspectDragInput = input
	inspectDragStartPos = tapPos
	inspectLastDragPos = tapPos
	inspectDragStartAngleX = inspectAngleX
	inspectDragStartAngleY = inspectAngleY
	inspectVelX, inspectVelY = 0, 0
	inspectLastInputClock = os.clock()
	table.insert(inspectDragConnections, inspectUIS.InputChanged:Connect(function(changed)
		local dragInput = inspectDragInput
		if not dragInput then return end
		local isMouseMove = dragInput.UserInputType == Enum.UserInputType.MouseButton1 and changed.UserInputType == Enum.UserInputType.MouseMovement
		if changed ~= dragInput and not isMouseMove then return end
		local delta = Vector2.new(changed.Position.X, changed.Position.Y) - inspectDragStartPos
		local prevAngleX, prevAngleY = inspectAngleX, inspectAngleY
		inspectAngleX = math.clamp(inspectDragStartAngleX + delta.X / 105, -1.45, 1.45) -- [ROT+] чувствительность выше (150->105 px/рад), лимит ±1 -> ±1.45 рад (~83°)
		inspectAngleY = math.clamp(inspectDragStartAngleY + delta.Y / 130, -0.8, 0.8) -- [ROT+] чувствительность выше (180->130), лимит ±0.65 -> ±0.8 рад (~46°)
		local changedNow = os.clock()
		local dtInput = math.max(changedNow - inspectLastInputClock, 0.001)
		inspectLastInputClock = changedNow
		inspectVelX = math.clamp(inspectVelX * 0.65 + ((inspectAngleX - prevAngleX) / dtInput) * 0.35, -3.5, 3.5)
		inspectVelY = math.clamp(inspectVelY * 0.65 + ((inspectAngleY - prevAngleY) / dtInput) * 0.35, -3.5, 3.5)
		local stepPos = Vector2.new(changed.Position.X, changed.Position.Y)
		if inspectLastDragPos then
			local stepDelta = stepPos - inspectLastDragPos
			inspectYaw += stepDelta.X * 0.014 -- [ROT+] 3D-чувствительность выше (0.011->0.014 рад/px)
			inspectPitch = math.clamp(inspectPitch + stepDelta.Y * 0.010, -1.2, 1.2) -- [ROT+] (0.008->0.010)
			inspectYawVel = math.clamp(inspectYawVel * 0.65 + ((stepDelta.X * 0.014) / dtInput) * 0.35, -3.5, 3.5)
			inspectPitchVel = math.clamp(inspectPitchVel * 0.65 + ((stepDelta.Y * 0.010) / dtInput) * 0.35, -3.5, 3.5)
		end
		inspectLastDragPos = stepPos
	end))
	table.insert(inspectDragConnections, inspectUIS.InputEnded:Connect(function(ended)
		local dragInput = inspectDragInput
		if dragInput and (ended == dragInput or ended.UserInputType == dragInput.UserInputType) then
			disconnectInspectDrag()
		end
	end))
end)

CASE_RUNTIME.detailsRarity = Instance.new("TextLabel")
CASE_RUNTIME.detailsRarity.Name = "Rarity"
CASE_RUNTIME.detailsRarity.Size = UDim2.new(0, 300, 0, 34)
CASE_RUNTIME.detailsRarity.Position = UDim2.new(0, 20, 0, 376)
CASE_RUNTIME.detailsRarity.BackgroundColor3 = CASE_RUNTIME.THEME.BgCard
CASE_RUNTIME.detailsRarity.BorderSizePixel = 0
CASE_RUNTIME.detailsRarity.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.detailsRarity.TextSize = 15
CASE_RUNTIME.detailsRarity.TextXAlignment = Enum.TextXAlignment.Center
CASE_RUNTIME.detailsRarity.Text = ""
CASE_RUNTIME.detailsRarity.ZIndex = 72
CASE_RUNTIME.detailsRarity.Parent = CASE_RUNTIME.skinDetailsPanel
CASE_RUNTIME.addCorner(CASE_RUNTIME.detailsRarity, 7)

CASE_RUNTIME.detailsInfo = Instance.new("Frame")
CASE_RUNTIME.detailsInfo.Name = "Info"
CASE_RUNTIME.detailsInfo.Size = UDim2.new(1, -358, 0, 344)
CASE_RUNTIME.detailsInfo.Position = UDim2.new(0, 338, 0, 66)
CASE_RUNTIME.detailsInfo.BackgroundColor3 = CASE_RUNTIME.THEME.BgCard
CASE_RUNTIME.detailsInfo.BorderSizePixel = 0
CASE_RUNTIME.detailsInfo.ZIndex = 72
CASE_RUNTIME.detailsInfo.Parent = CASE_RUNTIME.skinDetailsPanel
CASE_RUNTIME.addCorner(CASE_RUNTIME.detailsInfo, 12)
CASE_RUNTIME.addStroke(CASE_RUNTIME.detailsInfo, CASE_RUNTIME.THEME.BorderSoft, 1.2, 0.25)

function CASE_RUNTIME.makeDetailsRow(parent, name, y, labelText)
	local row = Instance.new("Frame")
	row.Name = name
	row.Size = UDim2.new(1, -24, 0, 56)
	row.Position = UDim2.new(0, 12, 0, y)
	row.BackgroundTransparency = 1
	row.ZIndex = 73
	row.Parent = parent

	local label = Instance.new("TextLabel")
	label.Name = "Label"
	label.Size = UDim2.new(1, 0, 0, 18)
	label.Position = UDim2.new(0, 0, 0, 2)
	label.BackgroundTransparency = 1
	label.Font = CASE_RUNTIME.FONT_BOLD
	label.TextSize = 11
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextColor3 = CASE_RUNTIME.THEME.TextMuted
	label.Text = labelText
	label.ZIndex = 74
	label.Parent = row

	local value = Instance.new("TextLabel")
	value.Name = "Value"
	value.Size = UDim2.new(1, 0, 0, 26)
	value.Position = UDim2.new(0, 0, 0, 22)
	value.BackgroundTransparency = 1
	value.Font = CASE_RUNTIME.FONT_BOLD
	value.TextSize = 16
	value.TextXAlignment = Enum.TextXAlignment.Left
	value.TextColor3 = CASE_RUNTIME.THEME.TextMain
	value.TextTruncate = Enum.TextTruncate.AtEnd
	value.Text = "—"
	value.ZIndex = 74
	value.Parent = row
	return value
end

CASE_RUNTIME.detailsChanceValue = CASE_RUNTIME.makeDetailsRow(CASE_RUNTIME.detailsInfo, "ChanceRow", 10, "ШАНС ВЫПАДЕНИЯ")
CASE_RUNTIME.detailsPriceValue = CASE_RUNTIME.makeDetailsRow(CASE_RUNTIME.detailsInfo, "PriceRow", 76, "СТОИМОСТЬ ПРОДАЖИ")
CASE_RUNTIME.detailsCaseValue = CASE_RUNTIME.makeDetailsRow(CASE_RUNTIME.detailsInfo, "CaseRow", 142, "ИЗ КАКОГО КЕЙСА")
CASE_RUNTIME.detailsWearValue = CASE_RUNTIME.makeDetailsRow(CASE_RUNTIME.detailsInfo, "WearRow", 208, "ИЗНОС")
CASE_RUNTIME.detailsMutationValue = CASE_RUNTIME.makeDetailsRow(CASE_RUNTIME.detailsInfo, "MutationRow", 274, "МУТАЦИЯ")
CASE_RUNTIME.detailsMutationValue.TextSize = 15

-- В репозитории скины представлены спрайтами. Пока 3D-моделей нет,
-- оставляем настоящий 2D-спрайт и добавляем деликатное движение превью.
CASE_RUNTIME.detailsOpenScale = Instance.new("UIScale")
CASE_RUNTIME.detailsOpenScale.Name = "DetailsOpenScale"
CASE_RUNTIME.detailsOpenScale.Parent = CASE_RUNTIME.skinDetailsPanel
CASE_RUNTIME.detailsGlow = Instance.new("Frame")
CASE_RUNTIME.detailsGlow.Name = "DetailsGlow"
CASE_RUNTIME.detailsGlow.Size = UDim2.fromScale(1, 1)
CASE_RUNTIME.detailsGlow.BackgroundColor3 = Color3.new(1, 1, 1)
CASE_RUNTIME.detailsGlow.BackgroundTransparency = .35
CASE_RUNTIME.detailsGlow.BorderSizePixel = 0
CASE_RUNTIME.detailsGlow.Active = false
CASE_RUNTIME.detailsGlow.ZIndex = 73
CASE_RUNTIME.detailsGlow.Parent = CASE_RUNTIME.detailsImageHolder
CASE_RUNTIME.addCorner(CASE_RUNTIME.detailsGlow, 12)
CASE_RUNTIME.detailsGlowGradient = Instance.new("UIGradient")
CASE_RUNTIME.detailsGlowGradient.Rotation = 90
CASE_RUNTIME.detailsGlowGradient.Transparency = NumberSequence.new({NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(.25, .72), NumberSequenceKeypoint.new(.5, .25), NumberSequenceKeypoint.new(.75, .72), NumberSequenceKeypoint.new(1, 1)})
CASE_RUNTIME.detailsGlowGradient.Parent = CASE_RUNTIME.detailsGlow
CASE_RUNTIME.detailsRimGradient = Instance.new("UIGradient")
CASE_RUNTIME.detailsRimGradient.Name = "DetailsRimGradient"
CASE_RUNTIME.detailsRimGradient.Color = ColorSequence.new({ColorSequenceKeypoint.new(0, Color3.fromRGB(161, 75, 255)), ColorSequenceKeypoint.new(.45, Color3.fromRGB(255, 180, 253)), ColorSequenceKeypoint.new(.7, Color3.fromRGB(255, 217, 146)), ColorSequenceKeypoint.new(1, Color3.fromRGB(183, 91, 255))})
CASE_RUNTIME.detailsRimGradient.Rotation = 45
CASE_RUNTIME.detailsRimGradient.Enabled = false
CASE_RUNTIME.detailsRimGradient.Parent = CASE_RUNTIME.detailsImageStroke
CASE_RUNTIME.detailsMutationHighlight = Instance.new("Frame")
CASE_RUNTIME.detailsMutationHighlight.Name = "DetailsMutationHighlight"
CASE_RUNTIME.detailsMutationHighlight.Position = UDim2.fromOffset(-6, 0)
CASE_RUNTIME.detailsMutationHighlight.Size = UDim2.new(1, 12, 1, 0)
CASE_RUNTIME.detailsMutationHighlight.BackgroundTransparency = .82
CASE_RUNTIME.detailsMutationHighlight.BorderSizePixel = 0
CASE_RUNTIME.detailsMutationHighlight.Active = false
CASE_RUNTIME.detailsMutationHighlight.ZIndex = 73
CASE_RUNTIME.detailsMutationHighlight.Visible = false
CASE_RUNTIME.detailsMutationHighlight.Parent = CASE_RUNTIME.detailsMutationValue.Parent
CASE_RUNTIME.addCorner(CASE_RUNTIME.detailsMutationHighlight, 7)
local mutationHighlightFade = Instance.new("UIGradient")
mutationHighlightFade.Transparency = NumberSequence.new({NumberSequenceKeypoint.new(0, .2), NumberSequenceKeypoint.new(1, 1)})
mutationHighlightFade.Parent = CASE_RUNTIME.detailsMutationHighlight
CASE_RUNTIME.detailsImageHolder.MouseEnter:Connect(function()
	CASE_RUNTIME.TweenService:Create(CASE_RUNTIME.detailsGlow, TweenInfo.new(.25), {BackgroundTransparency = .24}):Play()
end)
CASE_RUNTIME.detailsImageHolder.MouseLeave:Connect(function()
	CASE_RUNTIME.TweenService:Create(CASE_RUNTIME.detailsGlow, TweenInfo.new(.25), {BackgroundTransparency = .35}):Play()
end)

CASE_RUNTIME.detailsOpenGeneration = 0
CASE_RUNTIME.detailsAnimatedPreview = nil
CASE_RUNTIME.detailsUltraGlow = false
local detailsMotionX, detailsMotionY = 0, 0
game:GetService("RunService").RenderStepped:Connect(function(dt)
	if not CASE_RUNTIME.skinDetailsOverlay.Visible then
		if inspectDragging then disconnectInspectDrag() end -- [3D] окно закрыли посреди перетаскивания — коннекты драга снимаем сразу
		return
	end
	local image = CASE_RUNTIME.detailsAnimatedPreview
	if not image or not image.Parent then return end
	local holder = CASE_RUNTIME.detailsImageHolder
	local pointer = game:GetService("UserInputService"):GetMouseLocation()
	local pos, size = holder.AbsolutePosition, holder.AbsoluteSize
	local dx, dy = 0, 0
	if size.X > 0 and size.Y > 0 and pointer.X >= pos.X and pointer.X <= pos.X + size.X and pointer.Y >= pos.Y and pointer.Y <= pos.Y + size.Y then
		dx = math.clamp((pointer.X - pos.X) / size.X - .5, -.5, .5) * 4
		dy = math.clamp((pointer.Y - pos.Y) / size.Y - .5, -.5, .5) * 4
	end
	local blend = 1 - math.exp(-dt * 5)
	detailsMotionX = detailsMotionX + (dx - detailsMotionX) * blend
	detailsMotionY = detailsMotionY + (dy - detailsMotionY) * blend
	local now = os.clock()
	if inspectModelActive and CASE_RUNTIME.inspectViewport and CASE_RUNTIME.inspectViewport.Visible and CASE_RUNTIME.inspectCamera then
		-- [3D] Камера по орбите: yaw не ограничен (полный круг), pitch мягко возвращается к домашнему после отпускания
		if not inspectDragging then
			local orbitDecay = math.exp(-dt * 3.2)
			inspectYawVel *= orbitDecay
			inspectPitchVel *= orbitDecay
			inspectYaw += inspectYawVel * dt
			inspectPitch += inspectPitchVel * dt
			inspectPitch += (inspectHomePitch - inspectPitch) * (1 - math.exp(-dt * 3))
			inspectPitch = math.clamp(inspectPitch, -1.2, 1.2)
			if math.abs(inspectYawVel) < 0.005 then inspectYawVel = 0 end
			if math.abs(inspectPitchVel) < 0.005 then inspectPitchVel = 0 end
		end
		local orbitOffset = Vector3.new(math.sin(inspectYaw) * math.cos(inspectPitch), math.sin(inspectPitch), math.cos(inspectYaw) * math.cos(inspectPitch)) * inspectCamDist
		CASE_RUNTIME.inspectCamera.CFrame = CFrame.lookAt(orbitOffset, Vector3.zero)
	elseif image.Parent == CASE_RUNTIME.inspectStage then
		-- [2D-фоллбэк] Плотная экструзия: стопка одинаковых слоёв смещается по единому вектору наклона (шаг ~1px/слой), лицо ярче спины; ширина сжимается по cos(угла) — предмет не «разъезжается», а обретает толщину.
		if not inspectDragging then
			local inspectDecay = math.exp(-dt * 3.2)
			inspectVelX *= inspectDecay
			inspectVelY *= inspectDecay
			inspectAngleX = math.clamp(inspectAngleX + inspectVelX * dt, -1.45, 1.45)
			inspectAngleY = math.clamp(inspectAngleY + inspectVelY * dt, -0.8, 0.8)
			local inspectSpring = math.exp(-dt * 1.7)
			inspectAngleX *= inspectSpring
			inspectAngleY *= inspectSpring
			if math.abs(inspectAngleX) < 0.002 and math.abs(inspectVelX) < 0.02 then inspectAngleX, inspectVelX = 0, 0 end
			if math.abs(inspectAngleY) < 0.002 and math.abs(inspectVelY) < 0.02 then inspectAngleY, inspectVelY = 0, 0 end
		end
		local tiltX = inspectAngleX + detailsMotionX * 0.12
		local tiltY = inspectAngleY + detailsMotionY * 0.12
		-- [FIX v4 + ROT+] Строго на месте: ЛИЦО всегда ровно в центре (0.5, 0.5) при любом угле — предмет не уезжает и не смещается.
		-- [ROT+] Углы расширены: X ±1.45 рад (~83°), Y ±0.8 рад (~46°); крен вокруг центра усилен. Мягкая перспектива с ВЫСОКИМ полом: ширина ≥75%, высота ≥85% (пол 0.18 давал «полоску» на старых фото). UIScale по-прежнему всегда 1.
		-- Позади лица всего 5 копий: сдвигаются ПРОТИВ наклона и лишь показывают тёмную толщину за спиной; в покое совпадают с лицом и скрыты за ним.
		local mainRotation = tiltY * 10 + tiltX * 4 -- [ROT+] крен вокруг центра усилен (был 6/2.5, макс ~6°; стал ~14° на диагонали)
		local clampedTiltX = math.clamp(tiltX, -1.55, 1.55) -- [ROT+] (~89°)
		local clampedTiltY = math.clamp(tiltY, -0.95, 0.95)
		local extrudeSinX = math.sin(clampedTiltX) -- [ROT+] монотонно до ~89°: направление глубины не переворачивается
		local extrudeSinY = math.sin(clampedTiltY)
		local extrudeStepX, extrudeStepY = 2.8, 2.0 -- [ROT+] амплитуда экструзии выше (было 2.0/1.4): задняя копия выступает до ~14px вместо ~9px
		local squeezeX = 0.75 + 0.25 * math.abs(math.cos(clampedTiltX)) -- [ROT+] перспектива строго от центра: пол ширины 75%, предмет не схлопывается
		local squeezeY = 0.85 + 0.15 * math.abs(math.cos(clampedTiltY)) -- пол высоты 85%
		image.Position = UDim2.new(0.5, 0, 0.5, 0)
		image.Rotation = mainRotation
		image.Size = UDim2.new(squeezeX, -12 * squeezeX, squeezeY, -12 * squeezeY)
		if CASE_RUNTIME.inspectExtrude then
			for _, layer in ipairs(CASE_RUNTIME.inspectExtrude) do
				local layerInst = layer.inst
				if layerInst and layerInst.Parent then
					local behind = layer.behind or 3 -- 1 = сразу за лицом, 5 = самая задняя копия
					layerInst.Position = UDim2.new(0.5, -extrudeSinX * extrudeStepX * behind, 0.5, -extrudeSinY * extrudeStepY * behind)
					layerInst.Rotation = mainRotation
					layerInst.Size = UDim2.new(squeezeX, -12 * squeezeX, squeezeY, -12 * squeezeY)
				end
			end
		end
		if CASE_RUNTIME.inspectMainScale and CASE_RUNTIME.inspectMainScale.Parent == image then
			CASE_RUNTIME.inspectMainScale.Scale = 1 -- [FIX v4] масштаб всегда 1: предмет при вращении не «удаляется»
		end
		if CASE_RUNTIME.inspectShine then
			CASE_RUNTIME.inspectShine.Position = UDim2.new(0.5, tiltX * 72 - 24, 0.5, 0) -- блик в покое левее центра, при вращении скользит по арту
		end
		if CASE_RUNTIME.inspectFloorShadow then
			CASE_RUNTIME.inspectFloorShadow.Position = UDim2.new(0.5, -tiltX * 8, 1, -28)
		end
	else
		image.Position = UDim2.new(0, 6 + detailsMotionX, 0, 6 + detailsMotionY + math.sin(now * 1.1) * 1.2)
		image.Rotation = math.sin(now * .8) * .7 + detailsMotionX * .18
	end
	local drift = math.sin(now * .5) * .12
	CASE_RUNTIME.detailsGlowGradient.Offset = Vector2.new(detailsMotionX * .025, detailsMotionY * .025 + (CASE_RUNTIME.detailsUltraGlow and drift or 0))
	if CASE_RUNTIME.detailsUltraGlow then
		CASE_RUNTIME.detailsRimGradient.Offset = Vector2.new(drift * 2, 0)
	end
end)

CASE_RUNTIME.discoveredUltraIds = CASE_RUNTIME.discoveredUltraIds or {}
function CASE_RUNTIME.isUltraDiscovered(ultraId)
	if typeof(ultraId) ~= "string" or ultraId == "" then return false end
	if CASE_RUNTIME.discoveredUltraIds[ultraId] then return true end
	local inv = CASE_RUNTIME.currentInventory
	if typeof(inv) == "table" then
		for _, it in ipairs(inv) do
			if typeof(it) == "table" and it.IsUltra and it.UltraId == ultraId then
				CASE_RUNTIME.discoveredUltraIds[ultraId] = true
				return true
			end
		end
	end
	return false
end

function CASE_RUNTIME.showSkinDetails(item, caseId, chancePercent)
	if not item then return end

	local resolvedCaseId = caseId or item.CaseId or CASE_RUNTIME.currentCaseId
	-- Запоминаем показанный скин: при смене языка детали перерисуем заново.
	CASE_RUNTIME.lastDetailsItem = item
	CASE_RUNTIME.lastDetailsCaseId = resolvedCaseId
	CASE_RUNTIME.lastDetailsChance = chancePercent
	local isUltraInfo = (item.IsMysteryInfo == true) or (item.IsUltraPreview == true)
	local rarityColor = CASE_RUNTIME.RarityColors[item.Rarity] or Color3.fromRGB(160, 170, 190)
	local ov = typeof(item.DetailsOverride) == "table" and item.DetailsOverride or nil

	CASE_RUNTIME.detailsTitle.Text = (ov and ov.TitleText) or item.Name or "Неизвестный скин"
	CASE_RUNTIME.detailsRarity.Text = (ov and ov.RarityText) or item.Rarity or "Без редкости"
	CASE_RUNTIME.detailsRarity.TextColor3 = rarityColor

	if ov and ov.ChanceText then
		CASE_RUNTIME.detailsChanceValue.Text = ov.ChanceText
	elseif chancePercent ~= nil then
		if chancePercent < 0.01 then
			CASE_RUNTIME.detailsChanceValue.Text = string.format("%.4f%%", chancePercent)
		elseif chancePercent < 0.1 then
			CASE_RUNTIME.detailsChanceValue.Text = string.format("%.3f%%", chancePercent)
		else
			CASE_RUNTIME.detailsChanceValue.Text = string.format("%.2f%%", chancePercent)
		end
	else
		CASE_RUNTIME.detailsChanceValue.Text = "Из инвентаря"
	end
	CASE_RUNTIME.detailsChanceValue.TextColor3 = CASE_RUNTIME.THEME.Gold
	CASE_RUNTIME.detailsChanceValue.TextSize = isUltraInfo and 12 or 14

	CASE_RUNTIME.detailsPriceValue.Text = (ov and ov.PriceText) or ("$" .. CASE_RUNTIME.formatCompactMoney(item.Price or 0))
	CASE_RUNTIME.detailsPriceValue.TextColor3 = Color3.fromRGB(102, 248, 148)
	CASE_RUNTIME.detailsPriceValue.TextSize = isUltraInfo and 12 or 14

	local caseObj = CASE_RUNTIME.CasesData.GetCaseById(resolvedCaseId)
	CASE_RUNTIME.detailsCaseValue.Text = (ov and ov.CaseText) or ((caseObj and caseObj.Name) or item.CaseName or resolvedCaseId or "Неизвестный кейс")
	CASE_RUNTIME.detailsCaseValue.TextSize = isUltraInfo and 11 or 14

	local wear = CASE_RUNTIME.getWear(item)
	if ov and ov.WearText then
		CASE_RUNTIME.detailsWearValue.Text = ov.WearText
		CASE_RUNTIME.detailsWearValue.TextColor3 = Color3.fromRGB(122, 218, 255)
		CASE_RUNTIME.detailsWearValue.TextSize = 11
	elseif wear then
		CASE_RUNTIME.detailsWearValue.Text = string.format("%s (×%.2f)", wear.Name, wear.Multiplier)
		CASE_RUNTIME.detailsWearValue.TextColor3 = wear.Color
		CASE_RUNTIME.detailsWearValue.TextSize = 14
	else
		CASE_RUNTIME.detailsWearValue.Text = "Стандарт (×1.00)"
		CASE_RUNTIME.detailsWearValue.TextColor3 = CASE_RUNTIME.THEME.TextMuted
		CASE_RUNTIME.detailsWearValue.TextSize = 14
	end

	local mutation = CASE_RUNTIME.getMutation(item)
	if ov and ov.MutationText then
		CASE_RUNTIME.detailsMutationValue.Text = ov.MutationText
		CASE_RUNTIME.detailsMutationValue.TextColor3 = Color3.fromRGB(255, 166, 252)
		CASE_RUNTIME.detailsMutationValue.TextSize = 13
	elseif mutation then
		CASE_RUNTIME.detailsMutationValue.Text = mutation.Name
		CASE_RUNTIME.detailsMutationValue.TextColor3 = mutation.Id == "Light" and Color3.fromRGB(255, 220, 120) or mutation.Id == "Dark" and Color3.fromRGB(206, 155, 255) or mutation.Color
		CASE_RUNTIME.detailsMutationValue.TextSize = 15
	else
		CASE_RUNTIME.detailsMutationValue.Text = "Нет мутации"
		CASE_RUNTIME.detailsMutationValue.TextColor3 = CASE_RUNTIME.THEME.TextMuted
		CASE_RUNTIME.detailsMutationValue.TextSize = 15
	end

	local accent = mutation and mutation.Color or (wear and wear.Color or rarityColor)
	CASE_RUNTIME.detailsImageStroke.Color = mutation and mutation.Color or rarityColor
	CASE_RUNTIME.detailsStroke.Color = accent

	for _, container in ipairs({CASE_RUNTIME.detailsImageHolder, CASE_RUNTIME.inspectStage}) do
		if container then
			for _, child in ipairs(container:GetChildren()) do
				if child.Name == "SkinImage" or child.Name == "WearBadge" or child.Name == "MutationBadge" or child.Name == "MutationStroke" or child.Name == "MysteryBadge" or string.sub(child.Name, 1, 12) == "InspectLayer" then
					child:Destroy()
				end
			end
		end
	end
	CASE_RUNTIME.inspectMainScale = nil
	CASE_RUNTIME.inspectExtrude = nil
	clearInspect3DModel()
	resetInspect3D()
	local previewImg = CASE_RUNTIME.addSkinImage(CASE_RUNTIME.detailsImageHolder, item, resolvedCaseId, UDim2.new(1, -12, 1, -12), UDim2.new(0, 6, 0, 6), 74)
	-- Раньше непрозрачный фон SkinImage закрывал всё свечение под ним.
	previewImg.BackgroundTransparency = 1
	if item.IsSilhouettePreview then
		local okSp = CASE_RUNTIME.applySkinSprite(previewImg, item, resolvedCaseId)
		if okSp then
			previewImg.ImageColor3 = Color3.fromRGB(18, 16, 26)
			local mb = Instance.new("ImageLabel")
			mb.Name = "MysteryBadge"
			mb.AnchorPoint = Vector2.new(0.5, 0.5)
			mb.Position = UDim2.new(0.5, 0, 0.5, 0)
			mb.Size = UDim2.new(0, 48, 0, 48)
			mb.BackgroundTransparency = 1
			mb.BorderSizePixel = 0
			mb.ScaleType = Enum.ScaleType.Fit
			mb.Image = tostring(item.MysteryIcon or "rbxassetid://104199196070625")
			mb.ImageTransparency = 0.14
			mb.ZIndex = 76
			mb:SetAttribute("NoAutoIcon", true)
			mb.Parent = CASE_RUNTIME.detailsImageHolder
		else
			previewImg.Image = tostring(item.MysteryIcon or "rbxassetid://104199196070625")
			previewImg.ImageRectOffset = Vector2.zero
			previewImg.ImageRectSize = Vector2.zero
			previewImg.ScaleType = Enum.ScaleType.Fit
			previewImg.ImageColor3 = Color3.new(1, 1, 1)
			previewImg:SetAttribute("_LastIconKey", "ULTRA_MYSTERY")
		end
	elseif item.IsMysteryInfo then
		previewImg.Image = tostring(item.MysteryIcon or "rbxassetid://104199196070625")
		previewImg.ImageRectOffset = Vector2.zero
		previewImg.ImageRectSize = Vector2.zero
		previewImg.ScaleType = Enum.ScaleType.Fit
		previewImg.ImageColor3 = Color3.new(1, 1, 1)
		previewImg:SetAttribute("_LastIconKey", "ULTRA_MYSTERY")
	else
		previewImg.ImageColor3 = Color3.new(1, 1, 1)
		CASE_RUNTIME.applySkinSprite(previewImg, item, resolvedCaseId)
		CASE_RUNTIME.applyWearVisual(CASE_RUNTIME.detailsImageHolder, item, 76, false)
		CASE_RUNTIME.applyMutationVisual(CASE_RUNTIME.detailsImageHolder, item, 76, false)
		local detailsBadge = CASE_RUNTIME.detailsImageHolder:FindFirstChild("MutationBadge")
		if detailsBadge and mutation then detailsBadge.Text = mutation.Name end
	end

	-- [3D] Сначала настоящий 3D (модель из Assets/SkinModels по имени скина), иначе — чистый 2D-арт с бликом (без дублей-спрайтов).
	resetInspect3D()
	clearInspect3DModel()
	CASE_RUNTIME.inspectMainScale = nil
	local used3DInspect = false
	if not item.IsMysteryInfo and not item.IsSilhouettePreview then
		local skinModelTemplate = findSkinModel(item)
		if skinModelTemplate then
			used3DInspect = setupInspect3DModel(skinModelTemplate)
		end
	end
	if previewImg and previewImg.Parent == CASE_RUNTIME.detailsImageHolder then
		previewImg.AnchorPoint = Vector2.new(0.5, 0.5)
		previewImg.Position = UDim2.new(0.5, 0, 0.5, 0)
		previewImg.ZIndex = 89 -- [EXTRUDE] лицевой слой стопки (5 копий позади: Z84..88)
		previewImg.Parent = CASE_RUNTIME.inspectStage
		local mainArtStroke = previewImg:FindFirstChildOfClass("UIStroke")
		if mainArtStroke then mainArtStroke:Destroy() end -- [FIX] внутренняя жёлтая рамка арта убрана: она вращалась/перекашивалась вместе со слоями. Неподвижная рамка — только холдер (detailsImageStroke)
		previewImg.Visible = not used3DInspect
		if not used3DInspect then
			local inspectMainScaleObj = Instance.new("UIScale")
			inspectMainScaleObj.Name = "InspectMainScale"
			inspectMainScaleObj.Scale = 1
			inspectMainScaleObj.Parent = previewImg
			CASE_RUNTIME.inspectMainScale = inspectMainScaleObj
			-- [FIX v4] Всего 5 копий позади лица (было 15): меньше чёрной «толщины» за спиной. layerIndex 1 = самая задняя (темнее всех), 5 = сразу за лицом.
			-- В покое все копии совпадают с лицом по центру и скрыты за ним; при вращении сдвигаются против наклона.
			CASE_RUNTIME.inspectExtrude = {}
			local backCopyCount = 5
			for layerIndex = 1, backCopyCount do
				local layerT = layerIndex / backCopyCount -- 0.2 (задняя) .. 1 (ближняя к лицу)
				local behind = backCopyCount - layerIndex + 1 -- 5 (зад) .. 1 (сразу за лицом)
				local brightness = 0.15 + 0.5 * (layerT ^ 1.2) -- задняя ~0.22, ближняя ~0.65: тёмная грань без чёрного кома
				local layerImg = Instance.new("ImageLabel")
				layerImg.Name = "InspectLayer" .. layerIndex
				layerImg.AnchorPoint = Vector2.new(0.5, 0.5)
				layerImg.Position = UDim2.new(0.5, 0, 0.5, 0)
				layerImg.Size = UDim2.new(1, -12, 1, -12)
				layerImg.BackgroundTransparency = 1
				layerImg.BorderSizePixel = 0
				layerImg.Active = false
				layerImg.Image = previewImg.Image
				layerImg.ImageRectOffset = previewImg.ImageRectOffset
				layerImg.ImageRectSize = previewImg.ImageRectSize
				layerImg.ScaleType = previewImg.ScaleType
				layerImg.ImageColor3 = Color3.new(brightness, brightness, math.min(brightness * 1.08, 1))
				layerImg.ImageTransparency = (1 - layerT) * 0.22
				layerImg.ZIndex = 83 + layerIndex -- 84..88, лицевая грань 89 поверх
				layerImg.Parent = CASE_RUNTIME.inspectStage
				table.insert(CASE_RUNTIME.inspectExtrude, {inst = layerImg, t = layerT, behind = behind})
			end
		end
	end
	if CASE_RUNTIME.inspectShine then
		CASE_RUNTIME.inspectShine.Visible = false -- [NO-SHINE] полоса убрана (раньше показывалась при 2D-осмотре)
	end

	-- Цвет свечения зависит только от редкости; мутация выделена в строке справа.
	local ultra = item.Rarity == "Ультра-редкий" or item.IsUltra == true
	CASE_RUNTIME.detailsUltraGlow = ultra
	CASE_RUNTIME.detailsRimGradient.Enabled = ultra
	if ultra then CASE_RUNTIME.detailsImageStroke.Color = Color3.new(1, 1, 1) end
	CASE_RUNTIME.detailsMutationHighlight.Visible = mutation ~= nil
	if mutation then
		CASE_RUNTIME.detailsMutationHighlight.BackgroundColor3 = mutation.Id == "Light" and Color3.fromRGB(255, 220, 120) or mutation.Id == "Dark" and Color3.fromRGB(180, 105, 255) or mutation.Color
	end
	CASE_RUNTIME.detailsGlow.BackgroundColor3 = ultra and Color3.new(1, 1, 1) or rarityColor
	CASE_RUNTIME.detailsGlowGradient.Color = ultra and ColorSequence.new({ColorSequenceKeypoint.new(0, Color3.fromRGB(90, 38, 151)), ColorSequenceKeypoint.new(.48, Color3.fromRGB(222, 135, 255)), ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 207, 129))}) or ColorSequence.new(Color3.new(1, 1, 1))
	CASE_RUNTIME.detailsGlowGradient.Offset = Vector2.zero
	CASE_RUNTIME.detailsAnimatedPreview = previewImg
	CASE_RUNTIME.detailsOpenGeneration = CASE_RUNTIME.detailsOpenGeneration + 1
	local generation = CASE_RUNTIME.detailsOpenGeneration
	local overlay, panel = CASE_RUNTIME.skinDetailsOverlay, CASE_RUNTIME.skinDetailsPanel
	local panelTransparency = CASE_RUNTIME.THEME.GlassPanel
	overlay.BackgroundTransparency = 1 panel.BackgroundTransparency = 1
	local detailsFitScale = computeDetailsFitScale()
	CASE_RUNTIME.detailsOpenScale.Scale = .88 * detailsFitScale
	overlay.Visible = true
	CASE_RUNTIME.TweenService:Create(overlay, TweenInfo.new(.22), {BackgroundTransparency = 1}):Play() -- [NO-DIM] цель=1: фейда затемнения больше нет
	CASE_RUNTIME.TweenService:Create(panel, TweenInfo.new(.24), {BackgroundTransparency = panelTransparency}):Play()
	CASE_RUNTIME.TweenService:Create(CASE_RUNTIME.detailsOpenScale, TweenInfo.new(.3, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), {Scale = detailsFitScale}):Play()
	local rows = {CASE_RUNTIME.detailsChanceValue, CASE_RUNTIME.detailsPriceValue, CASE_RUNTIME.detailsCaseValue, CASE_RUNTIME.detailsWearValue, CASE_RUNTIME.detailsMutationValue}
	for index, value in ipairs(rows) do
		local row = value.Parent
		local label = row:FindFirstChild("Label")
		local y = 10 + (index - 1) * 66
		row.Position = UDim2.new(0, 12, 0, y + 7)
		value.TextTransparency = 1
		if label then label.TextTransparency = 1 end
		task.delay((index - 1) * .055, function()
			if generation ~= CASE_RUNTIME.detailsOpenGeneration or not overlay.Visible or not row.Parent then return end
			local easing = TweenInfo.new(.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
			CASE_RUNTIME.TweenService:Create(row, easing, {Position = UDim2.new(0, 12, 0, y)}):Play()
			CASE_RUNTIME.TweenService:Create(value, easing, {TextTransparency = 0}):Play()
			if label then CASE_RUNTIME.TweenService:Create(label, easing, {TextTransparency = 0}):Play() end
		end)
	end
end

function CASE_RUNTIME.closeSkinDetailsAnimated()
	local overlay = CASE_RUNTIME.skinDetailsOverlay
	if not overlay.Visible then return end
	CASE_RUNTIME.lastDetailsItem = nil
	CASE_RUNTIME.detailsOpenGeneration = CASE_RUNTIME.detailsOpenGeneration + 1
	local generation = CASE_RUNTIME.detailsOpenGeneration
	resetInspect3D() -- [3D] закрытие: угол/сброс и снятие drag-коннектов, зависших твинов не остаётся
	clearInspect3DModel() -- [3D] закрытие: клон модели уничтожается, ViewportFrame скрыт — утечек между открытиями нет
	local tween = TweenInfo.new(.18, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	CASE_RUNTIME.TweenService:Create(CASE_RUNTIME.detailsOpenScale, tween, {Scale = .92 * computeDetailsFitScale()}):Play()
	CASE_RUNTIME.TweenService:Create(overlay, tween, {BackgroundTransparency = 1}):Play()
	CASE_RUNTIME.TweenService:Create(CASE_RUNTIME.skinDetailsPanel, tween, {BackgroundTransparency = 1}):Play()
	task.delay(.18, function()
		if generation == CASE_RUNTIME.detailsOpenGeneration then overlay.Visible = false end
	end)
end
CASE_RUNTIME.detailsClose.Activated:Connect(CASE_RUNTIME.MobileUI.Debounced(CASE_RUNTIME.closeSkinDetailsAnimated, 0.3)) -- [MOBILE] только Phone/Tablet (антидабл-тап)

function CASE_RUNTIME.getDropContentsCacheKey(caseId, caseObj)
	local parts = { tostring(caseId), tostring(CASE_RUNTIME.selectedOpenCount), tostring(#(caseObj.Items or {})) }
	for _, item in ipairs(caseObj.Items or {}) do
		table.insert(parts, table.concat({
			tostring(item.Name), tostring(item.Rarity), tostring(item.Weight), tostring(item.Price),
			tostring(item.CaseId), tostring(item.SlotIndex),
		}, "\31"))
	end
	local discoveredIds = {}
	for id, isDiscovered in pairs(CASE_RUNTIME.discoveredUltraIds or {}) do
		if isDiscovered then table.insert(discoveredIds, tostring(id)) end
	end
	table.sort(discoveredIds)
	for _, id in ipairs(discoveredIds) do table.insert(parts, "ULTRA::" .. id) end
	return table.concat(parts, "\30")
end

function CASE_RUNTIME.rebuildCaseContents(caseId)
	local caseObj = CASE_RUNTIME.CasesData.GetCaseById(caseId)
	if not caseObj or not caseObj.Items then
		CASE_RUNTIME.dropContentsCacheKey = nil
		if CASE_RUNTIME.dropGridLayoutConnection then
			pcall(function() CASE_RUNTIME.dropGridLayoutConnection:Disconnect() end)
			CASE_RUNTIME.dropGridLayoutConnection = nil
		end
		for _, child in ipairs(CASE_RUNTIME.dropListFrame:GetChildren()) do
			if child:IsA("GuiObject") or child:IsA("UIGridLayout") or child:IsA("UIListLayout") then
				child:Destroy()
			end
		end
		CASE_RUNTIME.dropListFrame.CanvasPosition = Vector2.new(0, 0)
		CASE_RUNTIME.dropGridLayout = nil
		CASE_RUNTIME.dropListFrame.CanvasSize = UDim2.new(0, 0, 0, 0)
		return
	end

	local dropCacheKey = CASE_RUNTIME.getDropContentsCacheKey(caseId, caseObj)
	if CASE_RUNTIME.dropContentsCacheKey == dropCacheKey
		and CASE_RUNTIME.dropGridLayout
		and CASE_RUNTIME.dropGridLayout.Parent == CASE_RUNTIME.dropListFrame then
		-- Повторное открытие того же кейса: оставляем существующие карточки/иконки.
		CASE_RUNTIME.dropListFrame.CanvasPosition = Vector2.new(0, 0)
		return
	end
	CASE_RUNTIME.dropContentsCacheKey = nil
	if CASE_RUNTIME.dropGridLayoutConnection then
		pcall(function() CASE_RUNTIME.dropGridLayoutConnection:Disconnect() end)
		CASE_RUNTIME.dropGridLayoutConnection = nil
	end
	for _, child in ipairs(CASE_RUNTIME.dropListFrame:GetChildren()) do
		if child:IsA("GuiObject") or child:IsA("UIGridLayout") or child:IsA("UIListLayout") then
			child:Destroy()
		end
	end
	CASE_RUNTIME.dropListFrame.CanvasPosition = Vector2.new(0, 0)
	CASE_RUNTIME.dropGridLayout = nil

	local totalWeight = 0
	for _, item in ipairs(caseObj.Items) do
		totalWeight += item.Weight
	end

	local preset = CASE_RUNTIME.CASE_LAYOUT_PRESETS[CASE_RUNTIME.selectedOpenCount] or CASE_RUNTIME.CASE_LAYOUT_PRESETS[1]
	local innerW = (preset.PanelW - (CASE_RUNTIME.CASE_CONTENT_MARGIN * 2)) - 18 - 10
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
	grid.CellSize = UDim2.new(0, cellW, 0, 132)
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

		CASE_RUNTIME.addSkinImage(card, item, caseId, UDim2.new(1, -14, 0, 64), UDim2.new(0, 7, 0, 6), 33, true)

		local name = Instance.new("TextLabel")
		name.Name = "SkinName"
		name.Size = UDim2.new(1, -14, 0, 17)
		name.Position = UDim2.new(0, 7, 0, 74)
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
		rarity.Position = UDim2.new(0, 7, 0, 92)
		rarity.BackgroundTransparency = 1
		rarity.Font = CASE_RUNTIME.FONT_BOLD
		rarity.TextSize = 9
		rarity.TextTruncate = Enum.TextTruncate.AtEnd
		rarity.TextXAlignment = Enum.TextXAlignment.Left
		rarity.TextColor3 = rColor
		rarity.Text = item.Rarity or "Обычный"
		rarity.ZIndex = 34
		rarity.Parent = card

		local chance = Instance.new("TextLabel")
		chance.Name = "ChanceAndPrice"
		chance.Size = UDim2.new(1, -14, 0, 15)
		chance.Position = UDim2.new(0, 7, 0, 108)
		chance.BackgroundTransparency = 1
		chance.Font = CASE_RUNTIME.FONT_BOLD
		chance.TextSize = 10
		chance.TextTruncate = Enum.TextTruncate.AtEnd
		chance.TextXAlignment = Enum.TextXAlignment.Left
		chance.TextColor3 = CASE_RUNTIME.THEME.Gold
		chance.Text = string.format("%.1f%% • $%s", chancePercent, CASE_RUNTIME.formatCompactMoney(item.Price or 0))
		chance.ZIndex = 34
		chance.Parent = card
		CASE_RUNTIME.addRarityBottomBar(card, rColor, card.ZIndex + 3)

		card.Activated:Connect(function()
			CASE_RUNTIME.showSkinDetails(item, caseId, chancePercent)
		end)
	end

	-- Добавляем СТРОГО 1 закреплённый за кейсом ультра-редкий скин (тёмный силуэт с интригой до выпадения)
	local ultraCfg
	do
		local uMod = CASE_RUNTIME.ReplicatedStorage:FindFirstChild("UltraSkinsConfig")
		if uMod and uMod:IsA("ModuleScript") then
			local okU, resU = pcall(require, uMod)
			if okU and typeof(resU) == "table" then
				ultraCfg = resU
			end
		end
	end
	if ultraCfg and ultraCfg.IsCaseEligible and ultraCfg.IsCaseEligible(caseId) then
		local caseUltra = ultraCfg.GetCaseConfig(caseId)
		local sigSkin = ultraCfg.GetCaseSkin and ultraCfg.GetCaseSkin(caseId) or (ultraCfg.GetCasePool(caseId)[1])
		if sigSkin then
			local baseChancePct = ((caseUltra and tonumber(caseUltra.BaseChance)) or 0) * 100
			local ultraRarityName = ultraCfg.RARITY_NAME or "Ультра-редкий"
			local ultraColor = ultraCfg.RARITY_COLOR or Color3.fromRGB(255, 94, 247)
			local silColor = ultraCfg.SILHOUETTE_COLOR or Color3.fromRGB(18, 16, 26)
			local mysteryIcon = (typeof(ultraCfg.MYSTERY_ICON) == "string" and ultraCfg.MYSTERY_ICON ~= "")
				and ultraCfg.MYSTERY_ICON or "rbxassetid://104199196070625"

			local crystalUnit = 650
			local maxItemPrice = 25000000
			do
				local eMod = CASE_RUNTIME.ReplicatedStorage:FindFirstChild("EconomyConfig")
				if eMod and eMod:IsA("ModuleScript") then
					local okE, econ = pcall(require, eMod)
					if okE and typeof(econ) == "table" then
						crystalUnit = tonumber(econ.CrystalUnit) or 650
						if typeof(econ.Economy) == "table" then
							maxItemPrice = tonumber(econ.Economy.MaxItemPrice) or 25000000
						end
					end
				end
			end
			local caseBase = (caseObj.Currency == "Crystals")
				and math.max(1, math.floor((tonumber(caseObj.Price) or 1) * crystalUnit + 0.5))
				or math.max(1, math.floor(tonumber(caseObj.Price) or 1))
			local skPrice = math.min(maxItemPrice, math.max(1, math.floor(caseBase * (tonumber(sigSkin.CaseMult) or 48) + 0.5)))
			local skAccent = CASE_RUNTIME.getUltraAccentColor and CASE_RUNTIME.getUltraAccentColor(sigSkin.Accent) or ultraColor
			local isDiscovered = CASE_RUNTIME.isUltraDiscovered(sigSkin.Id)

			local sigItem = {
				Name = sigSkin.Name,
				Rarity = ultraRarityName,
				Price = skPrice,
				BasePrice = skPrice,
				CaseId = caseId,
				CaseName = caseObj.Name,
				IconKey = sigSkin.IconKey,
				IsUltra = true,
				IsUltraPreview = true,
				IsSilhouettePreview = (not isDiscovered),
				MysteryIcon = mysteryIcon,
				UltraId = sigSkin.Id,
				UltraSet = sigSkin.SetId,
				UltraSetName = sigSkin.SetName,
				UltraTier = sigSkin.Tier,
				UltraTierLabel = sigSkin.TierLabel,
				UltraAccent = sigSkin.Accent,
				DetailsOverride = isDiscovered and {
					TitleText = tostring(sigSkin.ShortName or sigSkin.Name),
					RarityText = tostring(sigSkin.Weapon or "") .. ((sigSkin.Weapon and sigSkin.Weapon ~= "") and " • " or "") .. ultraRarityName .. " • " .. tostring(sigSkin.TierLabel or ""),
					ChanceText = (ultraCfg.FormatOneIn and ultraCfg.FormatOneIn(caseUltra.OneIn or (1 / math.max(1e-9, caseUltra.BaseChance)), true) or string.format("%.4f%%", baseChancePct)) .. " (база, удача повышает)",
					PriceText = "$" .. CASE_RUNTIME.formatCompactMoney(skPrice) .. " база (до износа/мутации)",
					CaseText = tostring(caseObj.Name) .. " • " .. tostring(sigSkin.SetName or ""),
					WearText = "Вторая лента: BS–FN (×0.55..×1.50)",
					MutationText = "Вторая лента: без мутации или ×2–×15",
				} or {
					TitleText = "Секретный скин",
					RarityText = ultraRarityName .. " • " .. tostring(sigSkin.TierLabel or ""),
					ChanceText = (ultraCfg.FormatOneIn and ultraCfg.FormatOneIn(caseUltra.OneIn or (1 / math.max(1e-9, caseUltra.BaseChance)), true) or string.format("%.4f%%", baseChancePct)) .. " (база, удача повышает)",
					PriceText = "$" .. CASE_RUNTIME.formatCompactMoney(skPrice) .. "+ (до износа/мутации)",
					CaseText = tostring(caseObj.Name),
					WearText = "Раскроется при выпадении: BS–FN (×0.55..×1.50)",
					MutationText = "Вторая лента: без мутации или ×2–×15",
				},
			}

			local sigCard = Instance.new("TextButton")
			sigCard.Name = "Drop_UltraSignature"
			sigCard.LayoutOrder = #caseObj.Items + 1
			sigCard.BackgroundColor3 = isDiscovered and CASE_RUNTIME.CARD_SURFACE:Lerp(skAccent, 0.10) or Color3.fromRGB(20, 14, 34)
			sigCard.BorderSizePixel = 0
			sigCard.Text = ""
			sigCard.AutoButtonColor = false
			sigCard.ClipsDescendants = true
			sigCard.ZIndex = 32
			sigCard.Parent = CASE_RUNTIME.dropListFrame
			CASE_RUNTIME.addCorner(sigCard, 10)
			CASE_RUNTIME.addRarityBottomGlow(sigCard, isDiscovered and skAccent or ultraColor, sigCard.ZIndex + 1, 10)
			local sStroke = CASE_RUNTIME.addStroke(sigCard, Color3.fromRGB(255, 214, 92), 1.7, 0.08)
			local sGrad = Instance.new("UIGradient")
			sGrad.Rotation = 135
			sGrad.Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 94, 247)),
				ColorSequenceKeypoint.new(0.5, Color3.fromRGB(255, 214, 92)),
				ColorSequenceKeypoint.new(1, Color3.fromRGB(94, 232, 255)),
			})
			sGrad.Parent = sStroke
			sigCard.MouseEnter:Connect(function()
				sStroke.Transparency = 0
				sStroke.Thickness = 2.0
			end)
			sigCard.MouseLeave:Connect(function()
				sStroke.Transparency = 0.08
				sStroke.Thickness = 1.7
			end)

			local sigImg = CASE_RUNTIME.addSkinImage(sigCard, sigItem, caseId, UDim2.new(1, -14, 0, 64), UDim2.new(0, 7, 0, 6), 33, true)
			if not isDiscovered then
				sigImg.ImageColor3 = silColor
				local mb = Instance.new("ImageLabel")
				mb.Name = "MysteryBadge"
				mb.AnchorPoint = Vector2.new(1, 0)
				mb.Position = UDim2.new(1, -6, 0, 5)
				mb.Size = UDim2.new(0, 22, 0, 22)
				mb.BackgroundTransparency = 1
				mb.BorderSizePixel = 0
				mb.ScaleType = Enum.ScaleType.Fit
				mb.Image = mysteryIcon
				mb.ImageTransparency = 0.08
				mb.ZIndex = 34
				mb:SetAttribute("NoAutoIcon", true)
				mb.Parent = sigCard
			else
				sigImg.ImageColor3 = Color3.new(1, 1, 1)
			end

			local sName = Instance.new("TextLabel")
			sName.Name = "SkinName"
			sName.Size = UDim2.new(1, -14, 0, 17)
			sName.Position = UDim2.new(0, 7, 0, 74)
			sName.BackgroundTransparency = 1
			sName.Font = CASE_RUNTIME.FONT_BOLD
			sName.TextSize = 11
			sName.TextTruncate = Enum.TextTruncate.AtEnd
			sName.TextXAlignment = Enum.TextXAlignment.Left
			sName.TextColor3 = isDiscovered and CASE_RUNTIME.THEME.TextMain or Color3.fromRGB(255, 224, 132)
			sName.Text = isDiscovered and tostring(sigSkin.ShortName or sigSkin.Name) or "Секретный скин"
			sName.ZIndex = 34
			sName.Parent = sigCard

			local sRarity = Instance.new("TextLabel")
			sRarity.Name = "Rarity"
			sRarity.Size = UDim2.new(1, -14, 0, 14)
			sRarity.Position = UDim2.new(0, 7, 0, 92)
			sRarity.BackgroundTransparency = 1
			sRarity.Font = CASE_RUNTIME.FONT_BOLD
			sRarity.TextSize = 9
			sRarity.TextTruncate = Enum.TextTruncate.AtEnd
			sRarity.TextXAlignment = Enum.TextXAlignment.Left
			sRarity.TextColor3 = ultraColor
			sRarity.Text = isDiscovered and (ultraRarityName .. " • " .. tostring(sigSkin.TierLabel or "")) or ultraRarityName
			sRarity.ZIndex = 34
			sRarity.Parent = sigCard

			local sChance = Instance.new("TextLabel")
			sChance.Name = "ChanceAndPrice"
			sChance.Size = UDim2.new(1, -14, 0, 15)
			sChance.Position = UDim2.new(0, 7, 0, 108)
			sChance.BackgroundTransparency = 1
			sChance.Font = CASE_RUNTIME.FONT_BOLD
			sChance.TextSize = 10
			sChance.TextTruncate = Enum.TextTruncate.AtEnd
			sChance.TextXAlignment = Enum.TextXAlignment.Left
			sChance.TextColor3 = CASE_RUNTIME.THEME.Gold
			local oddsShort = (ultraCfg.FormatShortOneIn and caseUltra) and ultraCfg.FormatShortOneIn(caseUltra.OneIn or (1 / math.max(1e-9, caseUltra.BaseChance)), true) or string.format("%.4f%%", baseChancePct)
			sChance.Text = string.format(isDiscovered and "%s • $%s" or "%s • $%s+", oddsShort, CASE_RUNTIME.formatCompactMoney(skPrice))
			sChance.ZIndex = 34
			sChance.Parent = sigCard
			CASE_RUNTIME.addRarityBottomBar(sigCard, ultraColor, sigCard.ZIndex + 3)

			sigCard.Activated:Connect(function()
				CASE_RUNTIME.showSkinDetails(sigItem, caseId, baseChancePct)
			end)
		end
	end

	updateCanvas()
	CASE_RUNTIME.dropGridLayoutConnection = grid:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(updateCanvas)
	CASE_RUNTIME.dropContentsCacheKey = dropCacheKey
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
CASE_RUNTIME.selectorShadow.BackgroundTransparency = 1 -- [NO-DIM] тень-подложка каталога убрана
CASE_RUNTIME.selectorShadow.BorderSizePixel = 0
CASE_RUNTIME.selectorShadow.Visible = false
CASE_RUNTIME.selectorShadow.ZIndex = 34
CASE_RUNTIME.selectorShadow.Parent = CASE_RUNTIME.screenGui
CASE_RUNTIME.addCorner(CASE_RUNTIME.selectorShadow, 18)

CASE_RUNTIME.selectorModal = Instance.new("Frame")
CASE_RUNTIME.selectorModal.Name = "CaseSelectorModal"
CASE_RUNTIME.selectorModal.AnchorPoint = Vector2.new(0.5, 0.5)
CASE_RUNTIME.selectorModal.Size = UDim2.new(0, 1024, 0, 600)
if CASE_RUNTIME.MobileUI.GetProfile() == "Phone" then CASE_RUNTIME.selectorModal.Size = UDim2.new(0, 1024, 0, 520) end -- [MOBILE] окно ниже: FitWindow (высота — ограничитель) даст заметно крупнее
CASE_RUNTIME.selectorModal.Position = UDim2.new(0.5, 0, 0.5, 0)
-- Glass-эффект окна каталога: полупрозрачный тёмно-синий фон (градиент ниже
-- задаёт те же тона). Прозрачность только у фона — текст/кнопки внутри не тронуты.
CASE_RUNTIME.selectorModal.BackgroundColor3 = Color3.fromRGB(38, 49, 67)
CASE_RUNTIME.selectorModal.BackgroundTransparency = 0.3
CASE_RUNTIME.selectorModal.BorderSizePixel = 0
CASE_RUNTIME.selectorModal.Active = true
CASE_RUNTIME.selectorModal.Visible = false
CASE_RUNTIME.selectorModal.ZIndex = 35
CASE_RUNTIME.selectorModal.Parent = CASE_RUNTIME.screenGui
CASE_RUNTIME.selectorModal:GetPropertyChangedSignal("Visible"):Connect(function()
	if CASE_RUNTIME.MobileUI.IsMobile() then -- [MOBILE] тень-рамку каталога и затемнение на телефоне не показываем (давали тёмный прямоугольник); клики проходят к боковым кнопкам
		CASE_RUNTIME.selectorShadow.Visible = false
		CASE_RUNTIME.modalBackdrop.BackgroundTransparency = 1
		CASE_RUNTIME.modalBackdrop.Active = false
	else
		CASE_RUNTIME.selectorShadow.Visible = CASE_RUNTIME.selectorModal.Visible
	end
end)
CASE_RUNTIME.addCorner(CASE_RUNTIME.selectorModal, 18)
CASE_RUNTIME.catalogWindowStroke = CASE_RUNTIME.addStroke(CASE_RUNTIME.selectorModal, Color3.fromRGB(255, 205, 85), 2.2, 0.08)
CASE_RUNTIME.addGradient(CASE_RUNTIME.selectorModal, Color3.fromRGB(38, 49, 67), Color3.fromRGB(22, 29, 42), 90)
CASE_RUNTIME.MobileUI.FitWindow(CASE_RUNTIME.selectorModal, 0.99) -- [MOBILE] только Phone/Tablet (окно почти до краёв экрана)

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
-- Шапка плотнее окна (0.2 против 0.3), чтобы заголовок и X читались чётко.
CASE_RUNTIME.selectorHeader.BackgroundTransparency = 0.2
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
catalogHeaderFill.BackgroundTransparency = 0.2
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
local catalogShineTick = 0
local catalogShineMobile = CASE_RUNTIME.MobileUI.IsMobile() -- [QA] мобильный шаг блика каталога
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
	catalogShineTick += 1
	if catalogShineMobile and catalogShineTick % 2 == 1 then return end -- [QA] 30fps на мобильных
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
CASE_RUNTIME.MobileUI.FitText(CASE_RUNTIME.modTitle, 26) -- [MOBILE] только Phone/Tablet

--[[ Закрытие каталога: ОДИН объект на кнопке (без дублирующей подложки).
	Раньше тут жили три слоя в одном месте: красный Frame closeFace,
	прозрачный TextButton closeBtn сверху и атласная картинка — углы
	квадратной подложки торчали из круглого спрайта. Подложка убрана:
	остались hitbox closeBtn (единственный обработчик клика ниже) и
	картинка CloseButton из атласа в той же геометрии; текстовый «X» —
	только запаска на время загрузки/отсутствия атласа.
	Геометрия строго по центру шапки (высота шапки 50): центр кнопки
	в 32px от правого края окна (36px кнопка + 14px до края), якорь
	(0.5, 0.5) у hitbox и у картинки — один и тот же. ]]
CASE_RUNTIME.closeBtn = Instance.new("TextButton")
CASE_RUNTIME.closeBtn.AnchorPoint = Vector2.new(0.5, 0.5)
CASE_RUNTIME.closeBtn.Size = UDim2.new(0, 36, 0, 36)
CASE_RUNTIME.closeBtn.Position = UDim2.new(1, -32, 0.5, 0)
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
CASE_RUNTIME.MobileUI.TouchTarget(CASE_RUNTIME.closeBtn, 44) -- [MOBILE] только Phone/Tablet
CASE_RUNTIME.closeBtn.MouseEnter:Connect(function()
	if CASE_RUNTIME.catalogCloseAtlasImage then
		CASE_RUNTIME.catalogCloseAtlasImage.ImageTransparency = 0.12
	end
end)
CASE_RUNTIME.closeBtn.MouseLeave:Connect(function()
	if CASE_RUNTIME.catalogCloseAtlasImage then
		CASE_RUNTIME.catalogCloseAtlasImage.ImageTransparency = 0
	end
end)

--[[ Атлас каталога: круглая кнопка закрытия из спрайта в той же геометрии,
	что hitbox выше (AnchorPoint 0.5/0.5, центр в 32px от правого края,
	36x36, ZIndex 54 под кнопкой 55). Текстовый «X» гаснет только когда
	картинка реально загрузилась (IsLoaded). ]]
CASE_RUNTIME.catalogCloseAtlasImage = CASE_RUNTIME.catalogAtlasCreate(CASE_RUNTIME.selectorHeader, "CloseButton", {
	Name = "CatalogCloseAtlasImage",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.new(1, -32, 0.5, 0),
	Size = UDim2.new(0, 36, 0, 36),
	ZIndex = 54,
	Active = false,
	ScaleType = Enum.ScaleType.Fit,
})
if CASE_RUNTIME.catalogCloseAtlasImage then
	if CASE_RUNTIME.catalogCloseAtlasImage.IsLoaded then
		CASE_RUNTIME.closeBtn.Text = ""
	else
		CASE_RUNTIME.catalogCloseAtlasImage:GetPropertyChangedSignal("IsLoaded"):Connect(function()
			if CASE_RUNTIME.catalogCloseAtlasImage.IsLoaded and CASE_RUNTIME.catalogCloseAtlasImage.Parent then
				CASE_RUNTIME.closeBtn.Text = ""
			end
		end)
	end
end

CASE_RUNTIME.casesContainer = Instance.new("ScrollingFrame")
-- Контент начинается ниже фиксированной шапки; прокрутка не затрагивает её.
CASE_RUNTIME.casesContainer.Size = UDim2.new(1, -28, 1, -(CASE_RUNTIME.CATALOG_HEADER_HEIGHT + CASE_RUNTIME.CATALOG_CONTENT_GAP + CASE_RUNTIME.CATALOG_BOTTOM_MARGIN))
CASE_RUNTIME.casesContainer.Position = UDim2.new(0, 14, 0, CASE_RUNTIME.CATALOG_HEADER_HEIGHT + CASE_RUNTIME.CATALOG_CONTENT_GAP)
CASE_RUNTIME.casesContainer.BackgroundTransparency = 1
CASE_RUNTIME.casesContainer.ClipsDescendants = true
CASE_RUNTIME.casesContainer.ScrollBarThickness = 4
CASE_RUNTIME.casesContainer.ScrollBarImageColor3 = Color3.fromHex("#4ADE80")
CASE_RUNTIME.casesContainer.CanvasSize = UDim2.new(0, 0, 0, 0)
if CASE_RUNTIME.MobileUI.GetProfile() == "Phone" then -- [MOBILE] AutomaticCanvasSize.Y: нижние коллекции не режутся, ручной updateCasesCanvasSize отключён флагом
	CASE_RUNTIME.casesAutoCanvas = true
	CASE_RUNTIME.casesContainer.AutomaticCanvasSize = Enum.AutomaticSize.Y
end
CASE_RUNTIME.casesContainer.ZIndex = 36
CASE_RUNTIME.casesContainer.Parent = CASE_RUNTIME.selectorModal
CASE_RUNTIME.MobileUI.LockScrollY(CASE_RUNTIME.casesContainer, 6, 5) -- [MOBILE] только Phone/Tablet

CASE_RUNTIME.casesPadding = Instance.new("UIPadding")
CASE_RUNTIME.casesPadding.PaddingTop = UDim.new(0, 4)
CASE_RUNTIME.casesPadding.PaddingBottom = UDim.new(0, 12)
CASE_RUNTIME.casesPadding.PaddingLeft = UDim.new(0, 8)
CASE_RUNTIME.casesPadding.PaddingRight = UDim.new(0, 8)
if CASE_RUNTIME.MobileUI.GetProfile() == "Phone" then -- [MOBILE] уже поля: карточки занимают почти всю ширину окна
	CASE_RUNTIME.casesPadding.PaddingLeft = UDim.new(0, 6)
	CASE_RUNTIME.casesPadding.PaddingRight = UDim.new(0, 6)
end
CASE_RUNTIME.casesPadding.Parent = CASE_RUNTIME.casesContainer

CASE_RUNTIME.listLayout = Instance.new("UIListLayout")
CASE_RUNTIME.listLayout.Padding = UDim.new(0, 14)
CASE_RUNTIME.listLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
CASE_RUNTIME.listLayout.SortOrder = Enum.SortOrder.LayoutOrder
CASE_RUNTIME.listLayout.Parent = CASE_RUNTIME.casesContainer

function CASE_RUNTIME.updateCasesCanvasSize()
	if CASE_RUNTIME.casesAutoCanvas then return end -- [MOBILE] Phone: холст ведёт движок (AutomaticCanvasSize.Y)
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

-- [SCROLL-SAVE] Позиция скролла каталога кейсов: сохраняем при каждом изменении CanvasPosition (и перед входом в кейс ниже),
-- восстанавливаем после перестроения списка. catalogScrollLock блокирует сохранение служебных скачков на время перестроения/восстановления.
CASE_RUNTIME.savedCatalogCanvasPosition = Vector2.zero
CASE_RUNTIME.catalogScrollLock = false
local catalogScrollRunService = game:GetService("RunService")
CASE_RUNTIME.casesContainer:GetPropertyChangedSignal("CanvasPosition"):Connect(function()
	if CASE_RUNTIME.catalogScrollLock then return end
	if CASE_RUNTIME.selectorModal and CASE_RUNTIME.selectorModal.Visible then
		CASE_RUNTIME.savedCatalogCanvasPosition = CASE_RUNTIME.casesContainer.CanvasPosition
	end
end)
function CASE_RUNTIME.restoreCatalogScroll()
	local saved = CASE_RUNTIME.savedCatalogCanvasPosition
	task.defer(function()
		local c = CASE_RUNTIME.casesContainer
		for _ = 1, 30 do
			catalogScrollRunService.Heartbeat:Wait()
			if not c or not c.Parent then break end
			if not (CASE_RUNTIME.selectorModal and CASE_RUNTIME.selectorModal.Visible) then break end
			if c.AbsoluteCanvasSize.X > 0 or c.AbsoluteCanvasSize.Y > 0 then
				local maxX = math.max(0, c.AbsoluteCanvasSize.X - c.AbsoluteSize.X)
				local maxY = math.max(0, c.AbsoluteCanvasSize.Y - c.AbsoluteSize.Y)
				c.CanvasPosition = Vector2.new(math.clamp(saved.X, 0, maxX), math.clamp(saved.Y, 0, maxY))
				break
			end
		end
		CASE_RUNTIME.catalogScrollLock = false
	end)
end

CASE_RUNTIME.UnboxFx = (function()
	-- =========================================================================
	-- ⭐ ВЫПАДЕНИЕ СКИНА: СТЕКЛЯННЫЕ КАРТОЧКИ НАГРАД (Drop Result UI)
	--   • Поддержка ×1 (крупная витрина), ×2 и ×3 (карточки в ряд без наложений).
	--   • Полупрозрачный тёмно-синий стеклянный фон RGB(15, 20, 32), мягкое
	--     внешнее свечение и обводка UIStroke (1.5px) под цвет редкости:
	--       Запрещённое → оранжевый, Засекреченное → пурпурный,
	--       Тайное → красный/малиновый, Нож/Редкое → золотистый/янтарный,
	--       Армейское → синий, Ширпотреб → серо-голубой.
	--   • Внутри карточки: мягкий 28-слойный гауссов ореол (0% на краю, без колец)
	--     + редкие искры, бейдж редкости слева и компактный бейдж износа справа,
	--     крупный скин с лёгким наклоном, жирное название и золотая цена.
	--   • Снизу по центру: стеклянная плашка «ОБЩАЯ СТОИМОСТЬ: $...» с монеткой.
	--   • Анимация: scale 0.85 → 1.0, fade-in, лёгкий импульс свечения (bloom burst).
	--   • Нижние кнопки (×2, ×3, ОТКРЫТЬ, АВТО) остаются полностью открытыми.
	-- =========================================================================
	local WHITE = Color3.fromRGB(255, 255, 255)
	local WARM_SPARK = Color3.fromRGB(255, 244, 214)
	local CARD_BG = Color3.fromRGB(16, 22, 36)
	local OVERLAY_BG = Color3.fromRGB(6, 9, 16)
	local OVERLAY_TARGET_ALPHA = 1 -- [NO-DIM] рулетка больше не затемняет экран позади карточек
	local GOLD_PRICE = Color3.fromRGB(255, 216, 82)
	local GOLD_STROKE = Color3.fromRGB(240, 194, 86)
	local GOLD_HEX = "#FFD852"
	local LABEL_HEX = "#F2F6FF"
	local TEXT_MAIN = Color3.fromRGB(246, 249, 255)
	local TEXT_SHADOW = Color3.fromRGB(7, 10, 18)

	-- Палитра редкостей строго по образцу дизайна карточек
	local CARD_RARITY_COLORS = {
		["Ширпотреб"] = Color3.fromRGB(130, 148, 172),
		["Армейское"] = Color3.fromRGB(65, 145, 245),
		["Армейское качество"] = Color3.fromRGB(65, 145, 245),
		["Запрещённое"] = Color3.fromRGB(220, 110, 40),
		["Запрещенное"] = Color3.fromRGB(220, 110, 40),
		["Засекреченное"] = Color3.fromRGB(175, 45, 200),
		["Тайное"] = Color3.fromRGB(215, 55, 65),
		["Нож/Перчатки"] = Color3.fromRGB(235, 175, 50),
		["Нож/перчатки"] = Color3.fromRGB(235, 175, 50),
		["Ножи/перчатки"] = Color3.fromRGB(235, 175, 50),
		["Нож"] = Color3.fromRGB(235, 175, 50),
		["Перчатки"] = Color3.fromRGB(235, 175, 50),
		["Редкий предмет"] = Color3.fromRGB(235, 175, 50),
		["Ультра-редкий"] = Color3.fromRGB(255, 94, 247),
	}

	-- Контрастные цвета бейджей износа (по образцу sprite sheet)
	local WEAR_BADGE_COLORS = {
		FN = Color3.fromRGB(34, 197, 94),
		MW = Color3.fromRGB(56, 189, 248),
		FT = Color3.fromRGB(45, 212, 165),
		WW = Color3.fromRGB(245, 185, 55),
		BS = Color3.fromRGB(225, 100, 95),
	}

	local RARITY_TIER = {
		["Ширпотреб"] = 1,
		["Армейское"] = 1,
		["Армейское качество"] = 1,
		["Запрещённое"] = 2,
		["Запрещенное"] = 2,
		["Засекреченное"] = 2,
		["Тайное"] = 3,
		["Нож/Перчатки"] = 4,
		["Нож/перчатки"] = 4,
		["Ножи/перчатки"] = 4,
		["Нож"] = 4,
		["Перчатки"] = 4,
		["Редкий предмет"] = 4,
		["Ультра-редкий"] = 5,
	}
	local TIER_SOUND = {
		[1] = "CaseUnbox",
		[2] = "CaseUnboxRare",
		[3] = "CaseUnboxEpic",
		[4] = "CaseUnboxLegendary",
		[5] = "CaseUnboxLegendary",
	}
	local TIER_GLOW_MULT = { [1] = 0.68, [2] = 1.08, [3] = 1.26, [4] = 1.42, [5] = 1.65 }
	-- Лёгкость стекла и тонкость рамки зависят от редкости:
	-- обычные карточки воздушные и ненавязчивые, редкие — глубже и выразительнее.
	local TIER_CARD_ALPHA = { [1] = 0.46, [2] = 0.34, [3] = 0.28, [4] = 0.24, [5] = 0.18 }
	local TIER_STROKE_THICK = { [1] = 1.0, [2] = 1.2, [3] = 1.35, [4] = 1.5, [5] = 1.9 }
	local TIER_STROKE_ALPHA = { [1] = 0.56, [2] = 0.28, [3] = 0.16, [4] = 0.10, [5] = 0.04 }
	local TIER_OUTER_WIDE = { [1] = 0.97, [2] = 0.91, [3] = 0.89, [4] = 0.86, [5] = 0.80 }
	local TIER_OUTER_NEAR = { [1] = 0.93, [2] = 0.85, [3] = 0.81, [4] = 0.77, [5] = 0.70 }
	local TIER_BADGE_ALPHA = { [1] = 0.38, [2] = 0.18, [3] = 0.14, [4] = 0.12, [5] = 0.08 }
	local TIER_BADGE_STROKE = { [1] = 0.48, [2] = 0.26, [3] = 0.20, [4] = 0.16, [5] = 0.08 }
	local TIER_BOTTOM_TINT = { [1] = 0.93, [2] = 0.86, [3] = 0.82, [4] = 0.79, [5] = 0.72 }

	-- Ультра-мягкий гауссов ореол внутри карточки: 36 слоёв с точным спадом в 0
	-- (гладкое объёмное свечение изнутри позади оружия, без колец и полос)
	local GLOW_LAYERS = 36
	local GLOW_K = 2.5
	local GLOW_END = math.exp(-GLOW_K)
	local GLOW_NORM = 1 - GLOW_END
	local GLOW_SPECS = {}
	for i = 1, GLOW_LAYERS do
		local frac = 1.0 - (i - 1) / GLOW_LAYERS
		local g = (math.exp(-GLOW_K * frac * frac) - GLOW_END) / GLOW_NORM
		local coreMix = math.clamp((0.52 - frac) / 0.52, 0, 1) * 0.62
		GLOW_SPECS[i] = {
			Scale = frac,
			CoreMix = coreMix,
			BaseOpacity = g * 0.088,
		}
	end

	-- ─── Корневой контейнер поверх области рулетки (не закрывает кнопки внизу) ─
	local dropWonReveal = Instance.new("Frame")
	dropWonReveal.Name = "DropWonReveal"
	dropWonReveal.Position = UDim2.new(0, CASE_RUNTIME.CASE_CONTENT_MARGIN, 0, CASE_RUNTIME.CASE_REELS_Y)
	dropWonReveal.Size = UDim2.new(1, -(CASE_RUNTIME.CASE_CONTENT_MARGIN * 2), 0, 196)
	dropWonReveal.BackgroundTransparency = 1
	dropWonReveal.BorderSizePixel = 0
	dropWonReveal.Active = false
	dropWonReveal.ClipsDescendants = false
	dropWonReveal.Visible = false
	dropWonReveal.ZIndex = 60
	dropWonReveal:SetAttribute("NoAutoIcon", true)
	dropWonReveal.Parent = CASE_RUNTIME.casePanel

	-- Мягкое затемнение рулетки позади карточек
	local backdropOverlay = Instance.new("Frame")
	backdropOverlay.Name = "BackdropOverlay"
	backdropOverlay.Size = UDim2.new(1, 0, 1, 0)
	backdropOverlay.Position = UDim2.new(0, 0, 0, 0)
	backdropOverlay.BackgroundColor3 = OVERLAY_BG
	backdropOverlay.BackgroundTransparency = 1
	backdropOverlay.BorderSizePixel = 0
	backdropOverlay.Active = false
	backdropOverlay.ZIndex = 60
	backdropOverlay.Parent = dropWonReveal
	CASE_RUNTIME.addCorner(backdropOverlay, 12)

	local function makeTextShadow(label, thickness)
		local s = Instance.new("UIStroke")
		s.Thickness = thickness or 1.2
		s.Color = TEXT_SHADOW
		s.Transparency = 1
		s.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
		s.LineJoinMode = Enum.LineJoinMode.Round
		s.Parent = label
		return s
	end

	-- Временно прячет/возвращает золотой указатель рулетки и треугольники
	local function setPointersVisible(visible)
		local holder = CASE_RUNTIME.reelsHolder
		if not holder then return end
		for _, lane in ipairs(holder:GetChildren()) do
			local ptr = lane:FindFirstChild("Pointer")
			if ptr then ptr.Visible = visible end
			local top = lane:FindFirstChild("PointerTopTip")
			if top then top.Visible = visible end
			local bot = lane:FindFirstChild("PointerBottomTip")
			if bot then bot.Visible = visible end
		end
	end

	-- ─── Нижняя стеклянная плашка «ОБЩАЯ СТОИМОСТЬ: $...» с монеткой ─────────
	local pillWrap = Instance.new("Frame")
	pillWrap.Name = "TotalCostPillWrap"
	pillWrap.AnchorPoint = Vector2.new(0.5, 1)
	pillWrap.Position = UDim2.new(0.5, 0, 1, -2)
	pillWrap.Size = UDim2.fromOffset(0, 34)
	pillWrap.AutomaticSize = Enum.AutomaticSize.X
	pillWrap.BackgroundTransparency = 1
	pillWrap.Active = false
	pillWrap.Visible = false
	pillWrap.ZIndex = 66
	pillWrap.Parent = dropWonReveal

	local pillScale = Instance.new("UIScale")
	pillScale.Name = "PillScale"
	pillScale.Scale = 1
	pillScale.Parent = pillWrap

	local totalPill = Instance.new("Frame")
	totalPill.Name = "TotalCostPill"
	totalPill.Size = UDim2.fromOffset(0, 34)
	totalPill.AutomaticSize = Enum.AutomaticSize.X
	totalPill.BackgroundTransparency = 1
	totalPill.BorderSizePixel = 0
	totalPill.Active = false
	totalPill.ZIndex = 66
	totalPill.Parent = pillWrap
	CASE_RUNTIME.addCorner(totalPill, 999)

	local totalPillStroke = Instance.new("UIStroke")
	totalPillStroke.Thickness = 1.5
	totalPillStroke.Color = WHITE
	totalPillStroke.Transparency = 1
	totalPillStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	totalPillStroke.Parent = totalPill
	local pillStrokeGrad = Instance.new("UIGradient")
	pillStrokeGrad.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(190, 200, 215)),
		ColorSequenceKeypoint.new(0.45, GOLD_STROKE),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 232, 148)),
	})
	pillStrokeGrad.Parent = totalPillStroke

	local pillPad = Instance.new("UIPadding")
	pillPad.PaddingLeft = UDim.new(0, 20)
	pillPad.PaddingRight = UDim.new(0, 14)
	pillPad.Parent = totalPill

	local pillLayout = Instance.new("UIListLayout")
	pillLayout.FillDirection = Enum.FillDirection.Horizontal
	pillLayout.SortOrder = Enum.SortOrder.LayoutOrder
	pillLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	pillLayout.Padding = UDim.new(0, 8)
	pillLayout.Parent = totalPill

	local totalLabel = Instance.new("TextLabel")
	totalLabel.Name = "TotalCostText"
	totalLabel.LayoutOrder = 1
	totalLabel.Size = UDim2.fromOffset(0, 28)
	totalLabel.AutomaticSize = Enum.AutomaticSize.X
	totalLabel.BackgroundTransparency = 1
	totalLabel.Active = false
	totalLabel.Font = CASE_RUNTIME.FONT_BOLD
	totalLabel.RichText = true
	totalLabel.TextSize = 15
	totalLabel.TextColor3 = TEXT_MAIN
	totalLabel.TextTransparency = 1
	totalLabel.Text = ""
	totalLabel.ZIndex = 67
	totalLabel.Parent = totalPill
	local totalTextShadow = makeTextShadow(totalLabel, 1.6)

	-- Иконка золотой 3D-монетки «$» из загруженного атласа 91004448513446
	-- (вырезана точно по кругу UICorner — без сетки фона в углах!)
	local DROP_ATLAS_ID = "rbxassetid://91004448513446"
	local coinOuter = Instance.new("ImageLabel")
	coinOuter.Name = "CoinIcon"
	coinOuter.LayoutOrder = 2
	coinOuter.Size = UDim2.fromOffset(22, 22)
	coinOuter.BackgroundTransparency = 1
	coinOuter.BorderSizePixel = 0
	coinOuter.Image = DROP_ATLAS_ID
	coinOuter.ImageRectOffset = Vector2.new(861, 924)
	coinOuter.ImageRectSize = Vector2.new(47, 48)
	coinOuter.ImageTransparency = 1
	coinOuter.ScaleType = Enum.ScaleType.Fit
	coinOuter.Active = false
	coinOuter.ZIndex = 67
	coinOuter:SetAttribute("NoAutoIcon", true)
	coinOuter.Parent = totalPill
	CASE_RUNTIME.addCorner(coinOuter, 999)

	-- Чистая 4-лучевая искорка из Frame (не зависит от глифов шрифта — без ▯!)
	local pillSpark = Instance.new("Frame")
	pillSpark.Name = "PillSpark"
	pillSpark.AnchorPoint = Vector2.new(0.5, 0.5)
	pillSpark.Position = UDim2.new(1, -3, 0, 3)
	pillSpark.Size = UDim2.fromOffset(14, 14)
	pillSpark.BackgroundTransparency = 1
	pillSpark.Active = false
	pillSpark.ZIndex = 68
	pillSpark.Parent = pillWrap

	local pillSparkV = Instance.new("Frame")
	pillSparkV.AnchorPoint = Vector2.new(0.5, 0.5)
	pillSparkV.Position = UDim2.fromScale(0.5, 0.5)
	pillSparkV.Size = UDim2.fromOffset(3, 14)
	pillSparkV.BackgroundColor3 = Color3.fromRGB(255, 228, 122)
	pillSparkV.BackgroundTransparency = 1
	pillSparkV.BorderSizePixel = 0
	pillSparkV.ZIndex = 68
	pillSparkV.Parent = pillSpark
	CASE_RUNTIME.addCorner(pillSparkV, 999)

	local pillSparkH = Instance.new("Frame")
	pillSparkH.AnchorPoint = Vector2.new(0.5, 0.5)
	pillSparkH.Position = UDim2.fromScale(0.5, 0.5)
	pillSparkH.Size = UDim2.fromOffset(14, 3)
	pillSparkH.BackgroundColor3 = Color3.fromRGB(255, 228, 122)
	pillSparkH.BackgroundTransparency = 1
	pillSparkH.BorderSizePixel = 0
	pillSparkH.ZIndex = 68
	pillSparkH.Parent = pillSpark
	CASE_RUNTIME.addCorner(pillSparkH, 999)

	-- ─── Создание карточки награды (по образцу Reference UI) ──────────────────
	local SPARK_OFFSETS = {
		{ x = 0.18, y = 0.25, s = 5, sym = "•" },
		{ x = 0.80, y = 0.22, s = 12, sym = "✦" },
		{ x = 0.14, y = 0.54, s = 10, sym = "✦" },
		{ x = 0.86, y = 0.48, s = 5, sym = "•" },
		{ x = 0.28, y = 0.70, s = 4, sym = "•" },
		{ x = 0.74, y = 0.68, s = 9, sym = "✦" },
		{ x = 0.46, y = 0.16, s = 4, sym = "•" },
		{ x = 0.64, y = 0.30, s = 6, sym = "✦" },
		{ x = 0.34, y = 0.34, s = 5, sym = "•" },
		{ x = 0.82, y = 0.60, s = 4, sym = "•" },
		{ x = 0.24, y = 0.60, s = 6, sym = "✦" },
	}

	local function createDropSlot(index)
		local frame = Instance.new("Frame")
		frame.Name = "DropSlot_" .. tostring(index)
		frame.AnchorPoint = Vector2.new(0.5, 0.5)
		frame.Position = UDim2.new(0.5, 0, 0.5, 0)
		frame.Size = UDim2.fromOffset(246, 304)
		frame.BackgroundTransparency = 1
		frame.BorderSizePixel = 0
		frame.Active = false
		frame.ClipsDescendants = false
		frame.Visible = false
		frame.ZIndex = 61
		frame.Parent = dropWonReveal

		local popScale = Instance.new("UIScale")
		popScale.Name = "PopScale"
		popScale.Scale = 1
		popScale.Parent = frame

		-- Мягкое внешнее свечение за рамкой карточки (2 слоя, как на референсе)
		local outerGlowWide = Instance.new("Frame")
		outerGlowWide.Name = "OuterGlowWide"
		outerGlowWide.AnchorPoint = Vector2.new(0.5, 0.5)
		outerGlowWide.Position = UDim2.fromScale(0.5, 0.5)
		outerGlowWide.Size = UDim2.new(1, 14, 1, 14)
		outerGlowWide.BackgroundColor3 = WHITE
		outerGlowWide.BackgroundTransparency = 1
		outerGlowWide.BorderSizePixel = 0
		outerGlowWide.Active = false
		outerGlowWide.ZIndex = 61
		outerGlowWide.Parent = frame
		CASE_RUNTIME.addCorner(outerGlowWide, 20)

		local outerGlowNear = Instance.new("Frame")
		outerGlowNear.Name = "OuterGlowNear"
		outerGlowNear.AnchorPoint = Vector2.new(0.5, 0.5)
		outerGlowNear.Position = UDim2.fromScale(0.5, 0.5)
		outerGlowNear.Size = UDim2.new(1, 6, 1, 6)
		outerGlowNear.BackgroundColor3 = WHITE
		outerGlowNear.BackgroundTransparency = 1
		outerGlowNear.BorderSizePixel = 0
		outerGlowNear.Active = false
		outerGlowNear.ZIndex = 61
		outerGlowNear.Parent = frame
		CASE_RUNTIME.addCorner(outerGlowNear, 17)

		-- Основная стеклянная карточка
		local card = Instance.new("Frame")
		card.Name = "RewardCard"
		card.Size = UDim2.fromScale(1, 1)
		card.BackgroundColor3 = CARD_BG
		card.BackgroundTransparency = 1
		card.BorderSizePixel = 0
		card.Active = false
		card.ClipsDescendants = true
		card.ZIndex = 62
		card.Parent = frame
		CASE_RUNTIME.addCorner(card, 14)

		local cardStroke = Instance.new("UIStroke")
		cardStroke.Thickness = 1.6
		cardStroke.Color = WHITE
		cardStroke.Transparency = 1
		cardStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		cardStroke.Parent = card

		-- Тонкий стеклянный блик сверху
		local sheen = Instance.new("Frame")
		sheen.Name = "TopSheen"
		sheen.Size = UDim2.new(1, 0, 0.42, 0)
		sheen.BackgroundColor3 = WHITE
		sheen.BackgroundTransparency = 1
		sheen.BorderSizePixel = 0
		sheen.Active = false
		sheen.ZIndex = 62
		sheen.Parent = card
		CASE_RUNTIME.addCorner(sheen, 14)
		local sheenGrad = Instance.new("UIGradient")
		sheenGrad.Rotation = 90
		sheenGrad.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(1, 1),
		})
		sheenGrad.Parent = sheen

		-- Мягкий нижний отсвет цвета редкости внутри стекла (добавляет объём)
		local bottomTint = Instance.new("Frame")
		bottomTint.Name = "BottomRarityTint"
		bottomTint.AnchorPoint = Vector2.new(0, 1)
		bottomTint.Position = UDim2.fromScale(0, 1)
		bottomTint.Size = UDim2.new(1, 0, 0.58, 0)
		bottomTint.BackgroundColor3 = WHITE
		bottomTint.BackgroundTransparency = 1
		bottomTint.BorderSizePixel = 0
		bottomTint.Active = false
		bottomTint.ZIndex = 62
		bottomTint.Parent = card
		CASE_RUNTIME.addCorner(bottomTint, 14)
		local btGrad = Instance.new("UIGradient")
		btGrad.Rotation = 90
		btGrad.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(1, 0),
		})
		btGrad.Parent = bottomTint

		-- Мягкое радиальное свечение внутри карточки (без резких колец)
		local glowHolder = Instance.new("Frame")
		glowHolder.Name = "InnerAmbientGlow"
		glowHolder.AnchorPoint = Vector2.new(0.5, 0.5)
		glowHolder.Position = UDim2.fromScale(0.5, 0.46)
		glowHolder.Size = UDim2.fromOffset(220, 220)
		glowHolder.BackgroundTransparency = 1
		glowHolder.BorderSizePixel = 0
		glowHolder.Active = false
		glowHolder.ZIndex = 62
		glowHolder.Parent = card

		local glowScale = Instance.new("UIScale")
		glowScale.Name = "GlowScale"
		glowScale.Scale = 1
		glowScale.Parent = glowHolder

		local glowLayers = {}
		for i = 1, GLOW_LAYERS do
			local spec = GLOW_SPECS[i]
			local layer = Instance.new("Frame")
			layer.Name = "GlowL" .. tostring(i)
			layer.AnchorPoint = Vector2.new(0.5, 0.5)
			layer.Position = UDim2.fromScale(0.5, 0.5)
			layer.Size = UDim2.fromScale(spec.Scale, spec.Scale)
			layer.BackgroundColor3 = WHITE
			layer.BackgroundTransparency = 1
			layer.BorderSizePixel = 0
			layer.Active = false
			layer.ZIndex = 62
			layer.Parent = glowHolder
			local corner = Instance.new("UICorner")
			corner.CornerRadius = UDim.new(1, 0)
			corner.Parent = layer
			glowLayers[i] = layer
		end

		-- Деликатные искорки/блики внутри карточки из Frame (без шрифтовых ▯!)
		local sparks = {}
		for i, sp in ipairs(SPARK_OFFSETS) do
			local isStar = (sp.sym == "✦")
			if isStar then
				local star = Instance.new("Frame")
				star.Name = "Spark_" .. tostring(i)
				star.AnchorPoint = Vector2.new(0.5, 0.5)
				star.Position = UDim2.fromScale(sp.x, sp.y)
				star.Size = UDim2.fromOffset(sp.s, sp.s)
				star.BackgroundTransparency = 1
				star.Active = false
				star.ZIndex = 63
				star.Parent = card
				local sv = Instance.new("Frame")
				sv.AnchorPoint = Vector2.new(0.5, 0.5)
				sv.Position = UDim2.fromScale(0.5, 0.5)
				sv.Size = UDim2.fromOffset(2, sp.s)
				sv.BackgroundColor3 = Color3.fromRGB(255, 240, 198)
				sv.BackgroundTransparency = 1
				sv.BorderSizePixel = 0
				sv.ZIndex = 63
				sv.Parent = star
				CASE_RUNTIME.addCorner(sv, 999)
				local sh = Instance.new("Frame")
				sh.AnchorPoint = Vector2.new(0.5, 0.5)
				sh.Position = UDim2.fromScale(0.5, 0.5)
				sh.Size = UDim2.fromOffset(sp.s, 2)
				sh.BackgroundColor3 = Color3.fromRGB(255, 240, 198)
				sh.BackgroundTransparency = 1
				sh.BorderSizePixel = 0
				sh.ZIndex = 63
				sh.Parent = star
				CASE_RUNTIME.addCorner(sh, 999)
				sparks[i] = { Root = star, Parts = { sv, sh }, BaseY = sp.y, Speed = 1.4 + (i % 3) * 0.5, Phase = i * 0.9 }
			else
				local dot = Instance.new("Frame")
				dot.Name = "Spark_" .. tostring(i)
				dot.AnchorPoint = Vector2.new(0.5, 0.5)
				dot.Position = UDim2.fromScale(sp.x, sp.y)
				dot.Size = UDim2.fromOffset(sp.s, sp.s)
				dot.BackgroundColor3 = Color3.fromRGB(255, 240, 198)
				dot.BackgroundTransparency = 1
				dot.BorderSizePixel = 0
				dot.Active = false
				dot.ZIndex = 63
				dot.Parent = card
				CASE_RUNTIME.addCorner(dot, 999)
				sparks[i] = { Root = dot, Parts = { dot }, BaseY = sp.y, Speed = 1.4 + (i % 3) * 0.5, Phase = i * 0.9 }
			end
		end

		-- Верхние бейджи внутри карточки: слева редкость, справа износ
		local rarityBadge = Instance.new("Frame")
		rarityBadge.Name = "RarityBadge"
		rarityBadge.Position = UDim2.fromOffset(11, 10)
		rarityBadge.Size = UDim2.fromOffset(0, 21)
		rarityBadge.AutomaticSize = Enum.AutomaticSize.X
		rarityBadge.BackgroundColor3 = WHITE
		rarityBadge.BackgroundTransparency = 1
		rarityBadge.BorderSizePixel = 0
		rarityBadge.Active = false
		rarityBadge.ZIndex = 65
		rarityBadge.Parent = card
		CASE_RUNTIME.addCorner(rarityBadge, 7)

		local rarPad = Instance.new("UIPadding")
		rarPad.PaddingLeft = UDim.new(0, 8)
		rarPad.PaddingRight = UDim.new(0, 8)
		rarPad.Parent = rarityBadge

		local rarStroke = Instance.new("UIStroke")
		rarStroke.Thickness = 1.1
		rarStroke.Color = WHITE
		rarStroke.Transparency = 1
		rarStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		rarStroke.Parent = rarityBadge

		local rarText = Instance.new("TextLabel")
		rarText.Name = "RarityText"
		rarText.Size = UDim2.fromOffset(0, 21)
		rarText.AutomaticSize = Enum.AutomaticSize.X
		rarText.BackgroundTransparency = 1
		rarText.Active = false
		rarText.Font = CASE_RUNTIME.FONT_BOLD
		rarText.TextSize = 10
		rarText.TextColor3 = TEXT_MAIN
		rarText.TextTransparency = 1
		rarText.Text = ""
		rarText.ZIndex = 66
		rarText.Parent = rarityBadge

		local wearBadge = Instance.new("Frame")
		wearBadge.Name = "WearBadge"
		wearBadge.AnchorPoint = Vector2.new(1, 0)
		wearBadge.Position = UDim2.new(1, -11, 0, 10)
		wearBadge.Size = UDim2.fromOffset(0, 21)
		wearBadge.AutomaticSize = Enum.AutomaticSize.X
		wearBadge.BackgroundColor3 = CARD_BG
		wearBadge.BackgroundTransparency = 1
		wearBadge.BorderSizePixel = 0
		wearBadge.Active = false
		wearBadge.Visible = false
		wearBadge.ZIndex = 65
		wearBadge.Parent = card
		CASE_RUNTIME.addCorner(wearBadge, 7)

		local wearPad = Instance.new("UIPadding")
		wearPad.PaddingLeft = UDim.new(0, 7)
		wearPad.PaddingRight = UDim.new(0, 7)
		wearPad.Parent = wearBadge

		local wearStroke = Instance.new("UIStroke")
		wearStroke.Thickness = 1.2
		wearStroke.Color = WHITE
		wearStroke.Transparency = 1
		wearStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		wearStroke.Parent = wearBadge

		local wearText = Instance.new("TextLabel")
		wearText.Name = "WearText"
		wearText.Size = UDim2.fromOffset(0, 21)
		wearText.AutomaticSize = Enum.AutomaticSize.X
		wearText.BackgroundTransparency = 1
		wearText.Active = false
		wearText.Font = CASE_RUNTIME.FONT_BOLD
		wearText.TextSize = 10
		wearText.TextColor3 = TEXT_MAIN
		wearText.TextTransparency = 1
		wearText.Text = ""
		wearText.ZIndex = 66
		wearText.Parent = wearBadge

		-- Крупное оружие по центру с лёгким наклоном
		local icon = Instance.new("ImageLabel")
		icon.Name = "WeaponIcon"
		icon.AnchorPoint = Vector2.new(0.5, 0.5)
		icon.Position = UDim2.fromScale(0.5, 0.44)
		icon.Size = UDim2.new(1, -24, 0, 148)
		icon.BackgroundTransparency = 1
		icon.BorderSizePixel = 0
		icon.ScaleType = Enum.ScaleType.Fit
		icon.ImageTransparency = 1
		icon.Active = false
		icon.ZIndex = 64
		icon:SetAttribute("NoAutoIcon", true)
		icon.Parent = card

		-- Нижний текстовый блок: (мутация) → название → золотая цена
		local info = Instance.new("Frame")
		info.Name = "InfoBlock"
		info.BackgroundTransparency = 1
		info.BorderSizePixel = 0
		info.Active = false
		info.ZIndex = 65
		info.Parent = card

		local mutText = Instance.new("TextLabel")
		mutText.Name = "MutationLabel"
		mutText.BackgroundTransparency = 1
		mutText.Active = false
		mutText.Font = CASE_RUNTIME.FONT_BOLD
		mutText.TextSize = 11
		mutText.TextColor3 = GOLD_PRICE
		mutText.TextTransparency = 1
		mutText.TextTruncate = Enum.TextTruncate.AtEnd
		mutText.TextXAlignment = Enum.TextXAlignment.Center
		mutText.Text = ""
		mutText.Visible = false
		mutText.ZIndex = 65
		mutText.Parent = info
		local mutShadow = makeTextShadow(mutText, 1.0)

		local nameLabel = Instance.new("TextLabel")
		nameLabel.Name = "SkinName"
		nameLabel.BackgroundTransparency = 1
		nameLabel.Active = false
		nameLabel.Font = CASE_RUNTIME.FONT_BOLD
		nameLabel.TextSize = 18
		nameLabel.TextColor3 = TEXT_MAIN
		nameLabel.TextTransparency = 1
		nameLabel.TextWrapped = true
		nameLabel.TextTruncate = Enum.TextTruncate.AtEnd
		nameLabel.TextXAlignment = Enum.TextXAlignment.Center
		nameLabel.TextYAlignment = Enum.TextYAlignment.Center
		nameLabel.Text = ""
		nameLabel.ZIndex = 65
		nameLabel.Parent = info
		local nameShadow = makeTextShadow(nameLabel, 1.2)

		local priceLabel = Instance.new("TextLabel")
		priceLabel.Name = "PriceLabel"
		priceLabel.BackgroundTransparency = 1
		priceLabel.Active = false
		priceLabel.Font = CASE_RUNTIME.FONT_BLACK
		priceLabel.TextSize = 21
		priceLabel.TextColor3 = GOLD_PRICE
		priceLabel.TextTransparency = 1
		priceLabel.TextXAlignment = Enum.TextXAlignment.Center
		priceLabel.TextYAlignment = Enum.TextYAlignment.Center
		priceLabel.Text = ""
		priceLabel.ZIndex = 65
		priceLabel.Parent = info
		local priceShadow = makeTextShadow(priceLabel, 1.2)

		return {
			Frame = frame,
			PopScale = popScale,
			OuterGlowWide = outerGlowWide,
			OuterGlowNear = outerGlowNear,
			Card = card,
			CardStroke = cardStroke,
			Sheen = sheen,
			BottomTint = bottomTint,
			GlowHolder = glowHolder,
			GlowScale = glowScale,
			GlowLayers = glowLayers,
			Sparks = sparks,
			RarityBadge = rarityBadge,
			RarStroke = rarStroke,
			RarText = rarText,
			WearBadge = wearBadge,
			WearStroke = wearStroke,
			WearText = wearText,
			Icon = icon,
			Info = info,
			MutText = mutText,
			MutShadow = mutShadow,
			NameLabel = nameLabel,
			NameShadow = nameShadow,
			PriceLabel = priceLabel,
			PriceShadow = priceShadow,
			BaseX = 0,
			BaseY = 0,
			GlowStrength = 1.0,
			Phase = 0,
		}
	end

	local dropSlots = {
		[1] = createDropSlot(1),
		[2] = createDropSlot(2),
		[3] = createDropSlot(3),
	}

	local function getDropSlot(idx)
		local s = dropSlots[idx]
		if not s then
			s = createDropSlot(idx)
			dropSlots[idx] = s
		end
		return s
	end

	local SHORT_RARITY_LABELS = {
		["Ширпотреб"] = "ШИРПОТРЕБ",
		["Армейское качество"] = "АРМЕЙСКОЕ",
		["Запрещённое"] = "ЗАПРЕЩ.",
		["Засекреченное"] = "ЗАСЕКРЕЧ.",
		["Тайное"] = "ТАЙНОЕ",
		["Редкий предмет"] = "РЕДКИЙ",
		["Нож"] = "НОЖ",
		["Перчатки"] = "ПЕРЧАТКИ",
	}

	local function setGlowAlpha(slot, factor)
		local f = math.clamp(factor or 0, 0, 1.65)
		local layers = slot.GlowLayers
		for i = 1, GLOW_LAYERS do
			local op = GLOW_SPECS[i].BaseOpacity * slot.GlowStrength * f
			layers[i].BackgroundTransparency = math.clamp(1 - op, 0, 1)
		end
	end

	local function setGlowColor(slot, accent)
		local layers = slot.GlowLayers
		for i = 1, GLOW_LAYERS do
			layers[i].BackgroundColor3 = accent:Lerp(WHITE, GLOW_SPECS[i].CoreMix)
		end
	end

	local function getDropTier(item)
		if not item then return 1 end
		if CASE_RUNTIME.getMutation(item) then
			return 4
		end
		return RARITY_TIER[item.Rarity] or 1
	end

	local function getRarityColor(item)
		if not item then return Color3.fromRGB(130, 148, 172) end
		return CARD_RARITY_COLORS[item.Rarity]
			or (CASE_RUNTIME.RarityColors and CASE_RUNTIME.RarityColors[item.Rarity])
			or Color3.fromRGB(130, 148, 172)
	end

	local function getGlowColor(item)
		if not item then return Color3.fromRGB(130, 148, 172) end
		local mut = CASE_RUNTIME.getMutation(item)
		if mut and mut.Color then
			return mut.Color
		end
		return getRarityColor(item)
	end

	-- ─── Состояние и скрытие ─────────────────────────────────────────────────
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

	local function resetSlotVisuals(slot)
		slot.OuterGlowWide.BackgroundTransparency = 1
		slot.OuterGlowNear.BackgroundTransparency = 1
		slot.Card.BackgroundTransparency = 1
		slot.CardStroke.Transparency = 1
		slot.Sheen.BackgroundTransparency = 1
		slot.BottomTint.BackgroundTransparency = 1
		setGlowAlpha(slot, 0)
		slot.GlowScale.Scale = 1
		for _, sp in ipairs(slot.Sparks) do
			for _, pt in ipairs(sp.Parts) do
				pt.BackgroundTransparency = 1
			end
		end
		slot.RarityBadge.BackgroundTransparency = 1
		slot.RarStroke.Transparency = 1
		slot.RarText.TextTransparency = 1
		slot.WearBadge.BackgroundTransparency = 1
		slot.WearStroke.Transparency = 1
		slot.WearText.TextTransparency = 1
		slot.Icon.ImageTransparency = 1
		slot.Icon.Rotation = 0
		slot.MutText.TextTransparency = 1
		slot.MutShadow.Transparency = 1
		slot.NameLabel.TextTransparency = 1
		slot.NameShadow.Transparency = 1
		slot.PriceLabel.TextTransparency = 1
		slot.PriceShadow.Transparency = 1
		slot.PopScale.Scale = 1
	end

	local function resetPillVisuals()
		pillWrap.Visible = false
		pillScale.Scale = 1
		totalPill.BackgroundTransparency = 1
		totalPillStroke.Transparency = 1
		totalLabel.TextTransparency = 1
		totalTextShadow.Transparency = 1
		coinOuter.ImageTransparency = 1
		pillSparkV.BackgroundTransparency = 1
		pillSparkH.BackgroundTransparency = 1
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
		backdropOverlay.BackgroundTransparency = 1
		dropWonReveal.Visible = false
		resetPillVisuals()
		for _, s in pairs(dropSlots) do
			resetSlotVisuals(s)
			s.Frame.Visible = false
		end
		setPointersVisible(true)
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

	-- ─── Показ карточек ВСЕХ выпавших предметов (×1..×10) ─────────────────────
	local function showDropWonModal(items, caseId)
		if not items then return end

		local list = {}
		if typeof(items) == "table" and items[1] ~= nil then
			local maxShow = math.min(#items, CASE_RUNTIME.HARD_MAX_OPEN_COUNT)
			for i = 1, maxShow do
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
		local preset = CASE_RUNTIME.CASE_LAYOUT_PRESETS[n]
			or CASE_RUNTIME.CASE_LAYOUT_PRESETS[CASE_RUNTIME.selectedOpenCount]
			or CASE_RUNTIME.CASE_LAYOUT_PRESETS[1]
		local areaH = preset.ReelsH or 196
		local areaW = (preset.PanelW or 820) - (CASE_RUNTIME.CASE_CONTENT_MARGIN * 2)

		dropWonReveal.Position = UDim2.new(0, CASE_RUNTIME.CASE_CONTENT_MARGIN, 0, CASE_RUNTIME.CASE_REELS_Y)
		dropWonReveal.Size = UDim2.new(1, -(CASE_RUNTIME.CASE_CONTENT_MARGIN * 2), 0, areaH)
		backdropOverlay.BackgroundTransparency = 1
		dropWonReveal.Visible = true
		setPointersVisible(false)
		-- Скрываем тонкую текстовую полоску на время показа красивой плашки ОБЩАЯ СТОИМОСТЬ
		if CASE_RUNTIME.resultPill then
			CASE_RUNTIME.resultPill.Visible = false
		end

		-- Динамическая сумма всех выпавших предметов
		local totalWinPrice = 0
		local maxTier = 1
		local anyHasMutation = false
		for _, it in ipairs(list) do
			totalWinPrice += math.max(0, math.floor(tonumber(it.Price) or 0))
			maxTier = math.max(maxTier, getDropTier(it))
			if CASE_RUNTIME.getMutation(it) then
				anyHasMutation = true
			end
		end
		local bonusText = (caseId == "FreeDaily") and '  <font color="#7DD3FC">+1 ♦</font>' or ""
		totalLabel.Text = string.format(
			'<font color="%s">ОБЩАЯ СТОИМОСТЬ:</font> <font color="%s">$%s</font>%s',
			LABEL_HEX,
			GOLD_HEX,
			CASE_RUNTIME.formatCompactMoney(totalWinPrice),
			bonusText
		)
		local pillH = (areaH <= 220) and 30 or 34
		pillWrap.Size = UDim2.fromOffset(0, pillH)
		totalPill.Size = UDim2.fromOffset(0, pillH)
		totalLabel.TextSize = (areaH <= 220) and 13 or 15
		resetPillVisuals()
		pillWrap.Visible = true

		CASE_RUNTIME.emitSfx(TIER_SOUND[maxTier] or "CaseUnbox")

		-- Мягкое затемнение рулетки позади карточек
		task.defer(function()
			if myToken ~= dropWonState.HideToken then return end
			CASE_RUNTIME.TweenService:Create(backdropOverlay, TweenInfo.new(0.24, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				BackgroundTransparency = OVERLAY_TARGET_ALPHA,
			}):Play()
		end)

		-- Габариты карточек строго в пределах области рулетки (поддержка ×1..×10 без обрезки и наложений!)
		local pillReserve = pillH + 10
		local availH = areaH - pillReserve
		local horizontalMode = (n == 1 and areaH <= 220)
		local compactHoriz = (n == 5 or n == 6)
		local compactVert = (n >= 7)
		local gridCols, gridRows = n, 1
		local gapX, gapY = 20, 0
		local cardW, cardH
		if horizontalMode then
			cardW = math.min(500, areaW - 36)
			cardH = math.min(150, availH)
			gapX = 0
		elseif n == 1 then
			cardW = math.min(300, areaW - 40)
			cardH = math.min(224, availH)
			gapX = 0
		elseif n == 2 then
			gapX = 28
			cardW = math.min(286, math.floor((areaW - 60 - gapX) / 2))
			cardH = math.min(224, availH)
		elseif n == 3 then
			gapX = 20
			cardW = math.min(246, math.floor((areaW - 36 - gapX * 2) / 3))
			cardH = math.min(304, availH - 4)
		elseif n == 4 then
			gapX = 14
			cardW = math.min(206, math.floor((areaW - 24 - gapX * 3) / 4))
			cardH = math.min(264, availH - 6)
		elseif n <= 6 then
			gridCols, gridRows = 3, 2
			gapX, gapY = 14, 10
			cardW = math.min(276, math.floor((areaW - 20 - gapX * (gridCols - 1)) / gridCols))
			cardH = math.min(162, math.floor((availH - 8 - gapY) / 2))
		elseif n <= 8 then
			gridCols, gridRows = 4, 2
			gapX, gapY = 12, 10
			cardW = math.min(210, math.floor((areaW - 18 - gapX * (gridCols - 1)) / gridCols))
			cardH = math.min(162, math.floor((availH - 8 - gapY) / 2))
		else
			gridCols, gridRows = 5, 2
			gapX, gapY = 10, 10
			cardW = math.min(168, math.floor((areaW - 14 - gapX * (gridCols - 1)) / gridCols))
			cardH = math.min(162, math.floor((availH - 8 - gapY) / 2))
		end

		local centerShiftY = -math.floor(pillReserve * 0.5)
		local totalGridH = gridRows * cardH + (gridRows - 1) * gapY
		local startRowY = centerShiftY - totalGridH * 0.5 + cardH * 0.5
		local activeMeta = {}

		-- Скрываем все ранее созданные лишние слоты
		for oldIdx, oldSlot in pairs(dropSlots) do
			if oldIdx > n then
				resetSlotVisuals(oldSlot)
				oldSlot.Frame.Visible = false
			end
		end

		for idx = 1, n do
			local slot = getDropSlot(idx)
			local item = list[idx]
			resetSlotVisuals(slot)

			if item then
				local rarityColor = getRarityColor(item)
				local accent = getGlowColor(item)
				local tier = getDropTier(item)
				local mutation = CASE_RUNTIME.getMutation(item)
				local wear = CASE_RUNTIME.getWear(item)

				local row = math.floor((idx - 1) / gridCols)
				local col = (idx - 1) % gridCols
				local itemsInRow = (row == gridRows - 1) and (n - row * gridCols) or gridCols
				local rowW = itemsInRow * cardW + (itemsInRow - 1) * gapX
				local rowStartX = -rowW * 0.5 + cardW * 0.5

				slot.Frame.Size = UDim2.fromOffset(cardW, cardH)
				slot.BaseX = math.floor(rowStartX + col * (cardW + gapX))
				slot.BaseY = math.floor(startRowY + row * (cardH + gapY))
				slot.Frame.Position = UDim2.new(0.5, slot.BaseX, 0.5, slot.BaseY)
				slot.Frame.Visible = true
				slot.Phase = (idx - 1) * 0.55

				-- Цвета карточки, тонкой рамки, мягкого отсвета, ореола и искр по редкости
				slot.CardStroke.Thickness = TIER_STROKE_THICK[tier] or 1.2
				slot.CardStroke.Color = accent:Lerp(WHITE, (tier == 1) and 0.08 or 0.18)
				slot.OuterGlowWide.BackgroundColor3 = accent
				slot.OuterGlowNear.BackgroundColor3 = accent
				slot.BottomTint.BackgroundColor3 = accent
				slot.GlowStrength = TIER_GLOW_MULT[tier] or 1.0
				setGlowColor(slot, accent)
				local sparkTint = accent:Lerp(WARM_SPARK, 0.62)
				for i, sp in ipairs(slot.Sparks) do
					local sc = (i % 3 == 0) and WARM_SPARK or sparkTint
					for _, pt in ipairs(sp.Parts) do
						pt.BackgroundColor3 = sc
					end
				end

				-- Верхний бейдж редкости слева (деликатнее на ширпотребе/армейском)
				local rarBg = rarityColor:Lerp(CARD_BG, (tier == 1) and 0.42 or 0.18)
				slot.RarityBadge.BackgroundColor3 = rarBg
				slot.RarStroke.Color = rarityColor:Lerp(WHITE, (tier == 1) and 0.18 or 0.34)
				local rawRarStr = tostring(item.Rarity or "ПРЕДМЕТ")
				if compactVert then
					slot.RarText.Text = SHORT_RARITY_LABELS[rawRarStr] or string.upper(rawRarStr)
					slot.RarText.TextSize = (n >= 9) and 8 or 9
				elseif compactHoriz then
					slot.RarText.Text = SHORT_RARITY_LABELS[rawRarStr] or string.upper(rawRarStr)
					slot.RarText.TextSize = 9
				else
					slot.RarText.Text = string.upper(rawRarStr)
					slot.RarText.TextSize = 10
				end

				-- Компактный бейдж износа справа (FN/MW/FT/WW/BS)
				if wear then
					local wShort = tostring(wear.Short or "")
					local wCol = WEAR_BADGE_COLORS[wShort] or wear.Color or Color3.fromRGB(160, 220, 175)
					slot.WearBadge.Visible = true
					slot.WearBadge.BackgroundColor3 = wCol:Lerp(Color3.fromRGB(8, 12, 20), 0.72)
					slot.WearStroke.Color = wCol
					slot.WearText.Text = wShort
					slot.WearText.TextSize = (compactVert and n >= 9) and 8 or (compactVert and 9 or 10)
					slot.WearText.TextColor3 = wCol:Lerp(WHITE, 0.28)
				else
					slot.WearBadge.Visible = false
				end

				-- Позиционирование иконки, свечения и текста внутри карточки
				if horizontalMode then
					local iconZoneW = 216
					slot.GlowHolder.Position = UDim2.fromOffset(math.floor(iconZoneW * 0.5), math.floor(cardH * 0.54))
					slot.GlowHolder.Size = UDim2.fromOffset(210, 176)

					slot.Icon.AnchorPoint = Vector2.new(0.5, 0.5)
					slot.Icon.Position = UDim2.fromOffset(math.floor(iconZoneW * 0.5) + 4, math.floor(cardH * 0.58))
					slot.Icon.Size = UDim2.fromOffset(186, 108)

					local infoX = iconZoneW + 14
					local infoW = cardW - infoX - 18
					local mutH = mutation and 17 or 0
					local mutGap = mutation and 3 or 0
					local nameH = 44
					local priceH = 28
					local blockH = mutH + mutGap + nameH + 2 + priceH
					local blockY = math.floor(cardH * 0.58 - blockH * 0.5)

					slot.Info.Position = UDim2.fromOffset(infoX, blockY)
					slot.Info.Size = UDim2.fromOffset(infoW, blockH)

					slot.MutText.Visible = mutation ~= nil
					slot.MutText.Position = UDim2.fromOffset(0, 0)
					slot.MutText.Size = UDim2.fromOffset(infoW, 17)
					slot.MutText.TextSize = 12
					slot.MutText.TextXAlignment = Enum.TextXAlignment.Left

					slot.NameLabel.Position = UDim2.fromOffset(0, mutH + mutGap)
					slot.NameLabel.Size = UDim2.fromOffset(infoW, nameH)
					slot.NameLabel.TextSize = 20
					slot.NameLabel.TextXAlignment = Enum.TextXAlignment.Left

					slot.PriceLabel.Position = UDim2.fromOffset(0, blockH - priceH)
					slot.PriceLabel.Size = UDim2.fromOffset(infoW, priceH)
					slot.PriceLabel.TextSize = 24
					slot.PriceLabel.TextXAlignment = Enum.TextXAlignment.Left
				elseif compactHoriz then
					local iconZoneW = 112
					slot.GlowHolder.Position = UDim2.fromOffset(math.floor(iconZoneW * 0.5), math.floor(cardH * 0.56))
					slot.GlowHolder.Size = UDim2.fromOffset(108, 108)

					slot.Icon.AnchorPoint = Vector2.new(0.5, 0.5)
					slot.Icon.Position = UDim2.fromOffset(math.floor(iconZoneW * 0.5) + 2, math.floor(cardH * 0.56))
					slot.Icon.Size = UDim2.fromOffset(96, 86)

					local infoX = iconZoneW + 8
					local infoW = cardW - infoX - 10
					local mutH = mutation and 14 or 0
					local nameH = 34
					local priceH = 22
					local blockH = mutH + nameH + 2 + priceH
					local blockY = math.floor(cardH * 0.58 - blockH * 0.5)

					slot.Info.Position = UDim2.fromOffset(infoX, blockY)
					slot.Info.Size = UDim2.fromOffset(infoW, blockH)

					slot.MutText.Visible = mutation ~= nil
					slot.MutText.Position = UDim2.fromOffset(0, 0)
					slot.MutText.Size = UDim2.fromOffset(infoW, 14)
					slot.MutText.TextSize = 10
					slot.MutText.TextXAlignment = Enum.TextXAlignment.Left

					slot.NameLabel.Position = UDim2.fromOffset(0, mutH)
					slot.NameLabel.Size = UDim2.fromOffset(infoW, nameH)
					slot.NameLabel.TextSize = 13
					slot.NameLabel.TextXAlignment = Enum.TextXAlignment.Left

					slot.PriceLabel.Position = UDim2.fromOffset(0, blockH - priceH)
					slot.PriceLabel.Size = UDim2.fromOffset(infoW, priceH)
					slot.PriceLabel.TextSize = 17
					slot.PriceLabel.TextXAlignment = Enum.TextXAlignment.Left
				elseif compactVert then
					local mutH = mutation and 12 or 0
					local nameH = 26
					local priceH = 19
					local infoH = mutH + nameH + 1 + priceH
					local infoBottomPad = 6

					local iconTop = 30
					local iconBottom = cardH - infoBottomPad - infoH - 2
					local iconH = math.max(54, iconBottom - iconTop)
					local iconCenterY = math.floor((iconTop + iconBottom) * 0.5)

					slot.GlowHolder.Position = UDim2.new(0.5, 0, 0, iconCenterY)
					local gSize = math.min(cardW - 14, math.floor(iconH * 1.25))
					slot.GlowHolder.Size = UDim2.fromOffset(gSize, gSize)

					slot.Icon.AnchorPoint = Vector2.new(0.5, 0.5)
					slot.Icon.Position = UDim2.new(0.5, 0, 0, iconCenterY)
					slot.Icon.Size = UDim2.fromOffset(cardW - 18, iconH)

					slot.Info.Position = UDim2.fromOffset(7, cardH - infoBottomPad - infoH)
					slot.Info.Size = UDim2.fromOffset(cardW - 14, infoH)

					slot.MutText.Visible = mutation ~= nil
					slot.MutText.Position = UDim2.fromOffset(0, 0)
					slot.MutText.Size = UDim2.fromOffset(cardW - 14, 12)
					slot.MutText.TextSize = 9
					slot.MutText.TextXAlignment = Enum.TextXAlignment.Center

					slot.NameLabel.Position = UDim2.fromOffset(0, mutH)
					slot.NameLabel.Size = UDim2.fromOffset(cardW - 14, nameH)
					slot.NameLabel.TextSize = (n >= 9) and 10 or 11
					slot.NameLabel.TextXAlignment = Enum.TextXAlignment.Center

					slot.PriceLabel.Position = UDim2.fromOffset(0, infoH - priceH)
					slot.PriceLabel.Size = UDim2.fromOffset(cardW - 14, priceH)
					slot.PriceLabel.TextSize = (n >= 9) and 14 or 16
					slot.PriceLabel.TextXAlignment = Enum.TextXAlignment.Center
				else
					local mutH = anyHasMutation and 16 or 0
					local mutGap = anyHasMutation and 2 or 0
					local nameH = (n == 3) and 38 or 34
					local priceH = 26
					local infoH = mutH + mutGap + nameH + 2 + priceH
					local infoBottomPad = (n == 3) and 12 or 8

					local iconTop = 34
					local iconBottom = cardH - infoBottomPad - infoH - 4
					local iconH = math.max(76, iconBottom - iconTop)
					local iconCenterY = math.floor((iconTop + iconBottom) * 0.5)

					slot.GlowHolder.Position = UDim2.new(0.5, 0, 0, iconCenterY)
					local gSize = math.min(cardW - 12, math.floor(iconH * 1.38))
					slot.GlowHolder.Size = UDim2.fromOffset(gSize, gSize)

					slot.Icon.AnchorPoint = Vector2.new(0.5, 0.5)
					slot.Icon.Position = UDim2.new(0.5, 0, 0, iconCenterY)
					slot.Icon.Size = UDim2.fromOffset(cardW - 26, iconH)

					slot.Info.Position = UDim2.fromOffset(12, cardH - infoBottomPad - infoH)
					slot.Info.Size = UDim2.fromOffset(cardW - 24, infoH)

					slot.MutText.Visible = mutation ~= nil
					slot.MutText.Position = UDim2.fromOffset(0, 0)
					slot.MutText.Size = UDim2.fromOffset(cardW - 24, 16)
					slot.MutText.TextSize = 11
					slot.MutText.TextXAlignment = Enum.TextXAlignment.Center

					slot.NameLabel.Position = UDim2.fromOffset(0, mutH + mutGap)
					slot.NameLabel.Size = UDim2.fromOffset(cardW - 24, nameH)
					slot.NameLabel.TextSize = (n == 3) and 17 or 15
					slot.NameLabel.TextXAlignment = Enum.TextXAlignment.Center

					slot.PriceLabel.Position = UDim2.fromOffset(0, infoH - priceH)
					slot.PriceLabel.Size = UDim2.fromOffset(cardW - 24, priceH)
					slot.PriceLabel.TextSize = (n == 3) and 22 or 20
					slot.PriceLabel.TextXAlignment = Enum.TextXAlignment.Center
				end

				-- Заполнение данными
				local ok = CASE_RUNTIME.applySkinSprite(slot.Icon, item, caseId)
				if not ok then
					slot.Icon.Image = ""
				end

				if mutation then
					slot.MutText.Text = "• " .. tostring(mutation.Name) .. " ×" .. tostring(mutation.Multiplier)
					slot.MutText.TextColor3 = (mutation.Color or GOLD_PRICE):Lerp(WHITE, 0.20)
				end

				slot.NameLabel.Text = tostring(item.Name or "Скин")
				slot.PriceLabel.Text = "$" .. CASE_RUNTIME.formatCompactMoney(item.Price or 0)

				-- Анимация: TweenScale 0.85 → 1.0 + fade + лёгкий bloom burst
				local delayIn = (n >= 5) and ((idx - 1) * 0.03) or ((idx - 1) * 0.07)
				slot.PopScale.Scale = 0.85
				slot.GlowScale.Scale = 0.72
				slot.Icon.Rotation = -8

				activeMeta[idx] = {
					Slot = slot,
					Delay = delayIn,
					HasWear = wear ~= nil,
					HasMut = mutation ~= nil,
				}

				task.delay(delayIn, function()
					if myToken ~= dropWonState.HideToken or not slot.Frame.Visible then return end
					local tiPop = TweenInfo.new(0.36, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
					local tiSoft = TweenInfo.new(0.28, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
					CASE_RUNTIME.TweenService:Create(slot.PopScale, tiPop, { Scale = 1 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.GlowScale, TweenInfo.new(0.42, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), { Scale = 1 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.OuterGlowWide, tiSoft, { BackgroundTransparency = TIER_OUTER_WIDE[tier] or 0.91 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.OuterGlowNear, tiSoft, { BackgroundTransparency = TIER_OUTER_NEAR[tier] or 0.85 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.Card, tiSoft, { BackgroundTransparency = TIER_CARD_ALPHA[tier] or 0.34 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.CardStroke, tiSoft, { Transparency = TIER_STROKE_ALPHA[tier] or 0.28 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.Sheen, tiSoft, { BackgroundTransparency = 0.94 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.BottomTint, tiSoft, { BackgroundTransparency = TIER_BOTTOM_TINT[tier] or 0.86 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.Icon, TweenInfo.new(0.34, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
						ImageTransparency = 0,
						Rotation = -3.5,
					}):Play()
				end)

				task.delay(delayIn + 0.08, function()
					if myToken ~= dropWonState.HideToken or not slot.Frame.Visible then return end
					local ti = TweenInfo.new(0.24, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
					CASE_RUNTIME.TweenService:Create(slot.RarityBadge, ti, { BackgroundTransparency = TIER_BADGE_ALPHA[tier] or 0.18 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.RarStroke, ti, { Transparency = TIER_BADGE_STROKE[tier] or 0.26 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.RarText, ti, { TextTransparency = 0 }):Play()
					if wear then
						CASE_RUNTIME.TweenService:Create(slot.WearBadge, ti, { BackgroundTransparency = 0.18 }):Play()
						CASE_RUNTIME.TweenService:Create(slot.WearStroke, ti, { Transparency = 0.12 }):Play()
						CASE_RUNTIME.TweenService:Create(slot.WearText, ti, { TextTransparency = 0 }):Play()
					end
					if mutation then
						CASE_RUNTIME.TweenService:Create(slot.MutText, ti, { TextTransparency = 0 }):Play()
						CASE_RUNTIME.TweenService:Create(slot.MutShadow, ti, { Transparency = 0.35 }):Play()
					end
					CASE_RUNTIME.TweenService:Create(slot.NameLabel, ti, { TextTransparency = 0 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.NameShadow, ti, { Transparency = 0.30 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.PriceLabel, ti, { TextTransparency = 0 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.PriceShadow, ti, { Transparency = 0.28 }):Play()
				end)
			else
				slot.Frame.Visible = false
			end
		end

		-- Выход нижней прозрачной плашки ОБЩАЯ СТОИМОСТЬ (без чёрного фона)
		pillScale.Scale = 0.88
		task.delay(0.14, function()
			if myToken ~= dropWonState.HideToken or not dropWonReveal.Visible then return end
			local ti = TweenInfo.new(0.28, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
			CASE_RUNTIME.TweenService:Create(pillScale, TweenInfo.new(0.32, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
			CASE_RUNTIME.TweenService:Create(totalPillStroke, ti, { Transparency = 0.16 }):Play()
			CASE_RUNTIME.TweenService:Create(totalLabel, ti, { TextTransparency = 0 }):Play()
			CASE_RUNTIME.TweenService:Create(totalTextShadow, ti, { Transparency = 0.16 }):Play()
			CASE_RUNTIME.TweenService:Create(coinOuter, ti, { ImageTransparency = 0 }):Play()
			CASE_RUNTIME.TweenService:Create(pillSparkV, ti, { BackgroundTransparency = 0.05 }):Play()
			CASE_RUNTIME.TweenService:Create(pillSparkH, ti, { BackgroundTransparency = 0.05 }):Play()
		end)

		local fastHoldActive = CASE_RUNTIME.getActiveFastSpin()
		local holdTime = fastHoldActive
			and (CASE_RUNTIME.autoSpinEnabled and ((n >= 5) and 1.25 or 0.95) or 1.95)
			or (CASE_RUNTIME.autoSpinEnabled and 1.5 or 3.2)
		scheduleHideDropWon(holdTime, myToken)

		-- Плавный bloom burst на раскрытии + мягкое парение и мерцание искр
		local t0 = os.clock()
		local fadeOutStart = holdTime - 0.26
		dropWonState.FloatConn = CASE_RUNTIME.RunService.RenderStepped:Connect(function()
			if not dropWonReveal.Visible then
				stopRevealAnimation()
				return
			end
			local t = os.clock() - t0
			local fadeOut = (t >= fadeOutStart) and (1 - math.clamp((t - fadeOutStart) / 0.24, 0, 1)) or 1

			for idx = 1, n do
				local m = activeMeta[idx]
				if m and m.Slot.Frame.Visible then
					local slot = m.Slot
					local lt = math.max(0, t - m.Delay)
					local fadeIn = math.clamp(lt / 0.26, 0, 1)
					-- Короткий импульс свечения (bloom burst) при появлении карточки
					local burst = (lt < 0.48) and (1 + math.sin(math.clamp(lt / 0.48, 0, 1) * math.pi) * 0.42) or 1
					local pulse = 1 + math.sin(t * 2.2 + slot.Phase) * 0.07
					setGlowAlpha(slot, fadeIn * fadeOut * burst * pulse)

					slot.Frame.Position = UDim2.new(0.5, slot.BaseX, 0.5, slot.BaseY + math.sin(t * 1.9 + slot.Phase) * 2.5)
					if slot.Icon.Image ~= "" and lt > 0.35 then
						slot.Icon.Rotation = -3.5 + math.sin(t * 1.4 + slot.Phase) * 1.4
					end
					for _, sp in ipairs(slot.Sparks) do
						local tw = 0.5 + 0.5 * math.sin(t * sp.Speed + sp.Phase)
						local alpha = math.clamp(1 - (0.28 + tw * 0.64) * fadeIn * fadeOut, 0, 1)
						for _, pt in ipairs(sp.Parts) do
							pt.BackgroundTransparency = alpha
						end
						sp.Root.Position = UDim2.new(sp.Root.Position.X.Scale, 0, sp.BaseY, math.sin(t * 1.15 + sp.Phase) * 4)
					end
				end
			end
			if t < fadeOutStart then
				pillSpark.Rotation = math.sin(t * 2.5) * 12
			end
		end)

		-- Плавное затухание перед возвратом к рулетке
		task.delay(fadeOutStart, function()
			if myToken ~= dropWonState.HideToken or not dropWonReveal.Visible then return end
			local ti = TweenInfo.new(0.24, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
			CASE_RUNTIME.TweenService:Create(backdropOverlay, ti, { BackgroundTransparency = 1 }):Play()
			CASE_RUNTIME.TweenService:Create(pillScale, ti, { Scale = 0.94 }):Play()
			CASE_RUNTIME.TweenService:Create(totalPillStroke, ti, { Transparency = 1 }):Play()
			CASE_RUNTIME.TweenService:Create(totalLabel, ti, { TextTransparency = 1 }):Play()
			CASE_RUNTIME.TweenService:Create(totalTextShadow, ti, { Transparency = 1 }):Play()
			CASE_RUNTIME.TweenService:Create(coinOuter, ti, { ImageTransparency = 1 }):Play()
			CASE_RUNTIME.TweenService:Create(pillSparkV, ti, { BackgroundTransparency = 1 }):Play()
			CASE_RUNTIME.TweenService:Create(pillSparkH, ti, { BackgroundTransparency = 1 }):Play()

			for idx = 1, n do
				local m = activeMeta[idx]
				if m and m.Slot.Frame.Visible then
					local slot = m.Slot
					CASE_RUNTIME.TweenService:Create(slot.PopScale, ti, { Scale = 0.92 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.OuterGlowWide, ti, { BackgroundTransparency = 1 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.OuterGlowNear, ti, { BackgroundTransparency = 1 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.Card, ti, { BackgroundTransparency = 1 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.CardStroke, ti, { Transparency = 1 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.Sheen, ti, { BackgroundTransparency = 1 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.BottomTint, ti, { BackgroundTransparency = 1 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.RarityBadge, ti, { BackgroundTransparency = 1 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.RarStroke, ti, { Transparency = 1 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.RarText, ti, { TextTransparency = 1 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.WearBadge, ti, { BackgroundTransparency = 1 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.WearStroke, ti, { Transparency = 1 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.WearText, ti, { TextTransparency = 1 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.Icon, ti, { ImageTransparency = 1 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.MutText, ti, { TextTransparency = 1 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.MutShadow, ti, { Transparency = 1 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.NameLabel, ti, { TextTransparency = 1 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.NameShadow, ti, { Transparency = 1 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.PriceLabel, ti, { TextTransparency = 1 }):Play()
					CASE_RUNTIME.TweenService:Create(slot.PriceShadow, ti, { Transparency = 1 }):Play()
				end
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
CASE_RUNTIME.invModal:SetAttribute("UIThemeStyled", true)
CASE_RUNTIME.invModal.AnchorPoint = Vector2.new(0.5, 0.5)
CASE_RUNTIME.invModal.Size = UDim2.new(0, 920, 0, 630)
CASE_RUNTIME.invModal.Position = UDim2.new(0.5, 0, 0.5, 0)
CASE_RUNTIME.invModal.BackgroundColor3 = Color3.new(1, 1, 1)
CASE_RUNTIME.invModal.BackgroundTransparency = 0
CASE_RUNTIME.invModal.BorderSizePixel = 0
CASE_RUNTIME.invModal.Visible = false
CASE_RUNTIME.invModal.ZIndex = 35
CASE_RUNTIME.invModal.Parent = CASE_RUNTIME.screenGui
CASE_RUNTIME.addCorner(CASE_RUNTIME.invModal, 16)
CASE_RUNTIME.MobileUI.FitWindow(CASE_RUNTIME.invModal) -- [MOBILE] только Phone/Tablet
-- [MOBILE] на телефоне при открытом инвентаре прячем боковые кнопки (окно дышит, крестик достижим); на ПК не трогаем
do
	local function syncSideHudForInventory()
		if not CASE_RUNTIME.MobileUI.IsMobile() then return end
		local pg = CASE_RUNTIME.player:FindFirstChild("PlayerGui")
		if not pg then return end
		local invOpen = CASE_RUNTIME.invModal.Visible
		local menuGui = pg:FindFirstChild("UnifiedRightMenuGui")
		if menuGui and menuGui:IsA("ScreenGui") then menuGui.Enabled = not invOpen end
		local bpGui = pg:FindFirstChild("BattlePassHudButtonGui")
		if bpGui and bpGui:IsA("ScreenGui") then bpGui.Enabled = not invOpen end
		local leGui = pg:FindFirstChild("LiveEngagementGui")
		local contractsBtn = leGui and leGui:FindFirstChild("ContractsButton", true)
		if contractsBtn and contractsBtn:IsA("GuiObject") then contractsBtn.Visible = not invOpen end
	end
	CASE_RUNTIME.invModal:GetPropertyChangedSignal("Visible"):Connect(syncSideHudForInventory)
	task.spawn(syncSideHudForInventory)
end
do
	local rim = CASE_RUNTIME.addStroke(CASE_RUNTIME.invModal, Color3.new(1, 1, 1), 1.8, .12)
	rim:SetAttribute("UIThemeStrokeManual", true)
	local rimGradient = Instance.new("UIGradient")
	rimGradient.Rotation = 90
	rimGradient.Color = ColorSequence.new({ColorSequenceKeypoint.new(0, Color3.fromRGB(249, 209, 123)), ColorSequenceKeypoint.new(.5, Color3.fromRGB(135, 191, 219)), ColorSequenceKeypoint.new(1, Color3.fromRGB(219, 170, 77))})
	rimGradient.Parent = rim
end
CASE_RUNTIME.addGradient(CASE_RUNTIME.invModal, Color3.fromRGB(23, 57, 96), Color3.fromRGB(4, 17, 38), 90)
-- Мягкое холодное свечение фона; не участвует в обработке нажатий.
do
	local light = Instance.new("Frame") light.Name = "SapphireGlow"
	light.Size = UDim2.new(1, -28, 0, 300) light.Position = UDim2.fromOffset(14, 120)
	light.BackgroundColor3 = Color3.fromRGB(48, 119, 170) light.BackgroundTransparency = .86
	light.BorderSizePixel = 0 light.Active = false light.ZIndex = 35 light.Parent = CASE_RUNTIME.invModal
	CASE_RUNTIME.addCorner(light, 14)
	local fade = Instance.new("UIGradient") fade.Rotation = 90
	fade.Transparency = NumberSequence.new({NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(.45, 0), NumberSequenceKeypoint.new(1, 1)}) fade.Parent = light
end
-- Морозный отблеск по верхней грани: только UI, без растянутых PNG.
do
	local ice = Instance.new("Frame")
	ice.Name = "InventoryFrostHighlight"
	ice.Position = UDim2.fromOffset(18, 2) ice.Size = UDim2.new(1, -36, 0, 2)
	ice.BackgroundColor3 = Color3.fromRGB(193, 233, 246)
	ice.BackgroundTransparency = .3 ice.BorderSizePixel = 0 ice.Active = false
	ice.ZIndex = 38 ice.Parent = CASE_RUNTIME.invModal
	CASE_RUNTIME.addCorner(ice, 2)
	local fade = Instance.new("UIGradient")
	fade.Transparency = NumberSequence.new({NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(.25, .2), NumberSequenceKeypoint.new(.75, .2), NumberSequenceKeypoint.new(1, 1)})
	fade.Parent = ice
end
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
CASE_RUNTIME.invHeader.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
CASE_RUNTIME.invHeader.BackgroundTransparency = 1
CASE_RUNTIME.invHeader.BorderSizePixel = 0
CASE_RUNTIME.invHeader.ZIndex = 36
-- радиус 16 = радиусу окна: верхние углы шапки совпадают с углами окна
CASE_RUNTIME.invHeader:SetAttribute("UIThemeHeaderCorner", 16)
CASE_RUNTIME.invHeader.Parent = CASE_RUNTIME.invModal
CASE_RUNTIME.addCorner(CASE_RUNTIME.invHeader, 16)
CASE_RUNTIME.addGradient(CASE_RUNTIME.invHeader, Color3.fromRGB(24, 58, 59), Color3.fromRGB(11, 32, 45), 90)

-- Низ шапки делаем прямоугольным, чтобы по краям окна не было выреза.
-- Цвета = тот же градиент на отрезке 60%…100% (сшивка без шва).
local invHeaderFill = Instance.new("Frame")
invHeaderFill.Name = "HeaderBottomFill"
invHeaderFill.Position = UDim2.new(0, 0, 1, -20)
invHeaderFill.Size = UDim2.new(1, 0, 0, 20)
invHeaderFill.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
invHeaderFill.BorderSizePixel = 0
invHeaderFill.Active = false
invHeaderFill.Selectable = false
invHeaderFill.ZIndex = 36
invHeaderFill.Parent = CASE_RUNTIME.invHeader
invHeaderFill.Visible = false
CASE_RUNTIME.addGradient(invHeaderFill, Color3.fromRGB(16, 42, 48), Color3.fromRGB(11, 32, 45), 90)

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
invSheen.Visible = false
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
CASE_RUNTIME.invHeaderIcon.Text = ""
CASE_RUNTIME.invHeaderIcon.Visible = false
CASE_RUNTIME.invHeaderIcon.TextColor3 = CASE_RUNTIME.THEME.TextMain
CASE_RUNTIME.invHeaderIcon.ZIndex = 39
CASE_RUNTIME.invHeaderIcon.Parent = CASE_RUNTIME.invHeader


CASE_RUNTIME.invTitle = Instance.new("TextLabel")
-- [FIX 9] заголовок переехал внутрь шапки (x = 54 — сразу после иконки)
-- [SORT] заголовок-счётчик стал уже: справа от него живёт кнопка сортировки
CASE_RUNTIME.invTitle.Size = UDim2.new(0, 270, 0, 34)
CASE_RUNTIME.invTitle.Position = UDim2.new(0, 49, 0, 8)
CASE_RUNTIME.invTitle.BackgroundTransparency = 1
CASE_RUNTIME.invTitle.Font = CASE_RUNTIME.FONT_BLACK
CASE_RUNTIME.invTitle.TextSize = 16
CASE_RUNTIME.invTitle.TextScaled = true
do
	local invTitleSize = Instance.new("UITextSizeConstraint")
	invTitleSize.MinTextSize = 11 invTitleSize.MaxTextSize = 18 invTitleSize.Parent = CASE_RUNTIME.invTitle
end
CASE_RUNTIME.invTitle.TextXAlignment = Enum.TextXAlignment.Left
CASE_RUNTIME.invTitle.TextColor3 = Color3.fromRGB(244, 247, 255)
-- [FIX 9] иконка теперь отдельным элементом шапки, в тексте её нет
CASE_RUNTIME.invTitle.Text = "ИНВЕНТАРЬ"
CASE_RUNTIME.invTitle.ZIndex = 39
CASE_RUNTIME.addTextStroke(CASE_RUNTIME.invTitle, 1.6, Color3.fromRGB(6, 60, 48))
CASE_RUNTIME.invTitle.Parent = CASE_RUNTIME.invHeader
-- Иконка инвентаря из уже используемого игрового атласа, без декора рамки.
do
	local icon = Instance.new("ImageLabel")
	icon.Name = "InventoryChestIcon" icon.BackgroundTransparency = 1
	icon.Position = UDim2.fromOffset(15, 8) icon.Size = UDim2.fromOffset(29, 31)
	icon.Image = "rbxassetid://139636852862759"
	icon.ImageRectOffset = Vector2.new(522, 110) icon.ImageRectSize = Vector2.new(91, 93)
	icon.ScaleType = Enum.ScaleType.Fit icon.Active = false icon.ZIndex = 39 icon.Parent = CASE_RUNTIME.invHeader
end

CASE_RUNTIME.sellAllBtn = Instance.new("TextButton")
CASE_RUNTIME.sellAllBtn.Size = UDim2.new(0, 230, 0, 34)
-- [FIX 9] кнопка внутри шапки; фон белый — его красит градиент ниже
CASE_RUNTIME.sellAllBtn.Position = UDim2.new(0, 580, 0, 8)
CASE_RUNTIME.sellAllBtn.BackgroundColor3 = Color3.fromRGB(218, 112, 35)
CASE_RUNTIME.sellAllBtn:SetAttribute("UIThemeStyled", true)
CASE_RUNTIME.sellAllBtn.BorderSizePixel = 0
CASE_RUNTIME.sellAllBtn.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.sellAllBtn.TextSize = 13
CASE_RUNTIME.sellAllBtn.TextColor3 = Color3.fromRGB(255, 244, 220)
CASE_RUNTIME.sellAllBtn.Text = ""
CASE_RUNTIME.sellAllBtn.ZIndex = 39
CASE_RUNTIME.sellAllBtn.Parent = CASE_RUNTIME.invHeader
CASE_RUNTIME.addCorner(CASE_RUNTIME.sellAllBtn, 8)
do
	local face = Instance.new("Frame")
	face.Name = "GoldenButtonFace" face.Position = UDim2.fromOffset(2, 2) face.Size = UDim2.new(1, -4, 1, -4)
	face.BackgroundColor3 = Color3.new(1, 1, 1) face.BorderSizePixel = 0 face.ZIndex = 40 face.Active = false face.Parent = CASE_RUNTIME.sellAllBtn
	CASE_RUNTIME.addCorner(face, 7) CASE_RUNTIME.addGradient(face, Color3.fromRGB(255, 221, 116), Color3.fromRGB(208, 119, 28), 90)
	CASE_RUNTIME.addStroke(face, Color3.fromRGB(255, 228, 137), 1, .16)
	local shine = Instance.new("Frame") shine.Name = "UpperShine" shine.Position = UDim2.fromOffset(8, 3)
	shine.Size = UDim2.new(1, -16, 0, 2) shine.BackgroundColor3 = Color3.fromRGB(255, 247, 190)
	shine.BackgroundTransparency = .32 shine.BorderSizePixel = 0 shine.ZIndex = 41 shine.Active = false shine.Parent = face CASE_RUNTIME.addCorner(shine, 2)
	local label = Instance.new("TextLabel") label.Name = "SellAllLabel" label.BackgroundTransparency = 1
	label.Position = UDim2.fromOffset(79, 0) label.Size = UDim2.fromOffset(120, 30) label.TextXAlignment = Enum.TextXAlignment.Left label.Font = CASE_RUNTIME.FONT_BLACK
	label.TextSize = 13 label.Text = "ПРОДАТЬ ВСЁ" label.TextColor3 = Color3.fromRGB(78, 43, 12)
	label.ZIndex = 42 label.Parent = face
	-- Та же объёмная монета, которая уже используется в игре.
	local coin = Instance.new("ImageLabel") coin.Name = "SellAllCoinIcon"
	coin.Position = UDim2.fromOffset(53, 4) coin.Size = UDim2.fromOffset(22, 22)
	coin.BackgroundTransparency = 1 coin.BorderSizePixel = 0 coin.Active = false
	coin.Image = "rbxassetid://91004448513446" coin.ImageRectOffset = Vector2.new(861, 924)
	coin.ImageRectSize = Vector2.new(47, 48) coin.ScaleType = Enum.ScaleType.Fit
	coin.ZIndex = 42 coin:SetAttribute("NoAutoIcon", true) coin.Parent = face CASE_RUNTIME.addCorner(coin, 11)
end
-- [FIX 9] золотисто-оранжевый градиент + рамка и подсветка при наведении
-- Не ставим цветной UIGradient на TextButton: он также перекрашивает текст.
local sellAllStroke = CASE_RUNTIME.addStroke(CASE_RUNTIME.sellAllBtn, Color3.fromRGB(255, 240, 196), 1.4, 0.25)
CASE_RUNTIME.bindHover(CASE_RUNTIME.sellAllBtn, Color3.fromRGB(218, 112, 35), Color3.fromRGB(245, 146, 51))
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
CASE_RUNTIME.addCorner(CASE_RUNTIME.closeInvBtn, 18)
CASE_RUNTIME.bindHover(CASE_RUNTIME.closeInvBtn, CASE_RUNTIME.THEME.Red, Color3.fromRGB(235, 78, 84))

CASE_RUNTIME.autoSellBar = Instance.new("Frame")
CASE_RUNTIME.autoSellBar.Name = "AutoSellBar"
CASE_RUNTIME.autoSellBar.Size = UDim2.new(1, -32, 0, 72)
-- [FIX 9] 56 → 62: 12 px ниже шапки
CASE_RUNTIME.autoSellBar.Position = UDim2.new(0, 16, 0, 100)
CASE_RUNTIME.autoSellBar.BackgroundColor3 = Color3.fromRGB(15, 42, 52)
CASE_RUNTIME.autoSellBar.BorderSizePixel = 0
CASE_RUNTIME.autoSellBar.ZIndex = 36
CASE_RUNTIME.autoSellBar.Parent = CASE_RUNTIME.invModal
CASE_RUNTIME.addCorner(CASE_RUNTIME.autoSellBar, 11)
-- Тёплая объёмная рамка: несколько полупрозрачных контуров вместо картинок.
CASE_RUNTIME.asStroke = CASE_RUNTIME.addStroke(CASE_RUNTIME.autoSellBar, Color3.fromRGB(241, 202, 116), 1.7, 0.10)
do
	for i = 1, 3 do
		local halo = Instance.new("Frame")
		halo.Name = "AutoSellGoldGlow" .. i
		halo.Position = UDim2.new(0, -i * 2, 0, -i * 2)
		halo.Size = UDim2.new(1, i * 4, 1, i * 4)
		halo.BackgroundTransparency = 1 halo.BorderSizePixel = 0
		halo.ZIndex = 35 halo.Active = false halo.Parent = CASE_RUNTIME.autoSellBar
		CASE_RUNTIME.addCorner(halo, 11 + i * 2)
		CASE_RUNTIME.addStroke(halo, Color3.fromRGB(244, 198, 95), 2, .77 + (i - 1) * .07)
	end
end

CASE_RUNTIME.autoSellStatusLbl = Instance.new("TextLabel")
CASE_RUNTIME.autoSellStatusLbl.Size = UDim2.new(0, 270, 0, 25)
CASE_RUNTIME.autoSellStatusLbl.Position = UDim2.new(1, -280, 0, 39)
CASE_RUNTIME.autoSellStatusLbl.BackgroundTransparency = 1
CASE_RUNTIME.autoSellStatusLbl.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.autoSellStatusLbl.TextSize = 12
CASE_RUNTIME.autoSellStatusLbl.TextTruncate = Enum.TextTruncate.AtEnd
CASE_RUNTIME.autoSellStatusLbl.TextXAlignment = Enum.TextXAlignment.Left
CASE_RUNTIME.autoSellStatusLbl.TextColor3 = CASE_RUNTIME.THEME.Cyan
CASE_RUNTIME.autoSellStatusLbl.Text = "Автопродажа хлама: ВЫКЛЮЧЕНА"
CASE_RUNTIME.autoSellStatusLbl.ZIndex = 37
CASE_RUNTIME.autoSellStatusLbl.Parent = CASE_RUNTIME.autoSellBar
CASE_RUNTIME.autoSellStatusLbl.Visible = false -- служебная ошибка показывается только при неверной сумме
CASE_RUNTIME.autoSellCaption = Instance.new("TextLabel")
CASE_RUNTIME.autoSellCaption.BackgroundTransparency = 1 CASE_RUNTIME.autoSellCaption.Position = UDim2.fromOffset(34, 8)
CASE_RUNTIME.autoSellCaption.Size = UDim2.fromOffset(102, 27) CASE_RUNTIME.autoSellCaption.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.autoSellCaption.TextSize = 11 CASE_RUNTIME.autoSellCaption.TextColor3 = CASE_RUNTIME.THEME.TextMain
CASE_RUNTIME.autoSellCaption.TextXAlignment = Enum.TextXAlignment.Left CASE_RUNTIME.autoSellCaption.Text = "АВТОПРОДАЖА"
CASE_RUNTIME.autoSellCaption.ZIndex = 37 CASE_RUNTIME.autoSellCaption.Parent = CASE_RUNTIME.autoSellBar
-- Объёмная монета из существующего игрового атласа.
do
	local coin = Instance.new("ImageLabel")
	coin.Name = "AutoSellCoinIcon" coin.Position = UDim2.fromOffset(11, 11)
	coin.Size = UDim2.fromOffset(20, 20) coin.BackgroundTransparency = 1 coin.BorderSizePixel = 0
	coin.Image = "rbxassetid://91004448513446" coin.ImageRectOffset = Vector2.new(861, 924)
	coin.ImageRectSize = Vector2.new(47, 48) coin.ScaleType = Enum.ScaleType.Fit
	coin.Active = false coin.ZIndex = 38 coin:SetAttribute("NoAutoIcon", true)
	coin.Parent = CASE_RUNTIME.autoSellBar CASE_RUNTIME.addCorner(coin, 10)
end
CASE_RUNTIME.autoSellThresholdLabel = Instance.new("TextLabel")
CASE_RUNTIME.autoSellThresholdLabel.BackgroundTransparency = 1 CASE_RUNTIME.autoSellThresholdLabel.Position = UDim2.fromOffset(252, 7)
CASE_RUNTIME.autoSellThresholdLabel.Size = UDim2.fromOffset(68, 27) CASE_RUNTIME.autoSellThresholdLabel.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.autoSellThresholdLabel.TextSize = 12 CASE_RUNTIME.autoSellThresholdLabel.TextColor3 = Color3.fromRGB(172, 201, 220)
CASE_RUNTIME.autoSellThresholdLabel.TextXAlignment = Enum.TextXAlignment.Left CASE_RUNTIME.autoSellThresholdLabel.Text = "Порог ($)"
CASE_RUNTIME.autoSellThresholdLabel.ZIndex = 37 CASE_RUNTIME.autoSellThresholdLabel.Parent = CASE_RUNTIME.autoSellBar
-- Состояние вынесено отдельно: кнопку отключения не путаем с текущим статусом.
CASE_RUNTIME.autoSellStateLabel = Instance.new("TextLabel")
CASE_RUNTIME.autoSellStateLabel.Name = "AutoSellState"
CASE_RUNTIME.autoSellStateLabel.Position = UDim2.fromOffset(136, 7)
CASE_RUNTIME.autoSellStateLabel.Size = UDim2.fromOffset(108, 27)
CASE_RUNTIME.autoSellStateLabel.BackgroundColor3 = Color3.fromRGB(54, 35, 40)
CASE_RUNTIME.autoSellStateLabel.BackgroundTransparency = .12 CASE_RUNTIME.autoSellStateLabel.BorderSizePixel = 0
CASE_RUNTIME.autoSellStateLabel.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.autoSellStateLabel.TextSize = 10 CASE_RUNTIME.autoSellStateLabel.TextXAlignment = Enum.TextXAlignment.Center
CASE_RUNTIME.autoSellStateLabel.TextTruncate = Enum.TextTruncate.AtEnd
CASE_RUNTIME.autoSellStateLabel.ZIndex = 37 CASE_RUNTIME.autoSellStateLabel.Parent = CASE_RUNTIME.autoSellBar
CASE_RUNTIME.addCorner(CASE_RUNTIME.autoSellStateLabel, 12)
CASE_RUNTIME.autoSellStateStroke = CASE_RUNTIME.addStroke(CASE_RUNTIME.autoSellStateLabel, Color3.fromRGB(194, 103, 103), 1, .35)
CASE_RUNTIME.autoSellWarning = Instance.new("TextLabel")
CASE_RUNTIME.autoSellWarning.Name = "ImmediateSaleWarning"
CASE_RUNTIME.autoSellWarning.Position = UDim2.fromOffset(326, 7)
CASE_RUNTIME.autoSellWarning.Size = UDim2.new(1, -338, 0, 27)
CASE_RUNTIME.autoSellWarning.BackgroundColor3 = Color3.fromRGB(71, 57, 32)
CASE_RUNTIME.autoSellWarning.BackgroundTransparency = .2 CASE_RUNTIME.autoSellWarning.BorderSizePixel = 0
CASE_RUNTIME.autoSellWarning.Font = CASE_RUNTIME.FONT_BOLD CASE_RUNTIME.autoSellWarning.TextSize = 10
CASE_RUNTIME.autoSellWarning.TextColor3 = Color3.fromRGB(245, 199, 118)
CASE_RUNTIME.autoSellWarning.TextXAlignment = Enum.TextXAlignment.Center
CASE_RUNTIME.autoSellWarning.TextTruncate = Enum.TextTruncate.AtEnd
CASE_RUNTIME.autoSellWarning.Text = "ПРЕСЕТЫ И ФИЛЬТР СРАЗУ ПРОДАЮТ ПОДХОДЯЩИЕ СКИНЫ"
CASE_RUNTIME.autoSellWarning.ZIndex = 37 CASE_RUNTIME.autoSellWarning.Parent = CASE_RUNTIME.autoSellBar
CASE_RUNTIME.autoSellWarning.Visible = false -- длинная поясняющая полоса убрана
CASE_RUNTIME.addCorner(CASE_RUNTIME.autoSellWarning, 10)
CASE_RUNTIME.addStroke(CASE_RUNTIME.autoSellWarning, Color3.fromRGB(222, 174, 89), 1, .45)

CASE_RUNTIME.autoSellInput = Instance.new("TextBox")
CASE_RUNTIME.autoSellInput.Size = UDim2.new(0, 92, 0, 27)
CASE_RUNTIME.autoSellInput.Position = UDim2.fromOffset(326, 7)
CASE_RUNTIME.autoSellInput.BackgroundColor3 = Color3.fromRGB(17, 43, 62)
CASE_RUNTIME.autoSellInput.BorderSizePixel = 0
CASE_RUNTIME.autoSellInput.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.autoSellInput.TextSize = 13
CASE_RUNTIME.autoSellInput.PlaceholderText = "Сумма"
CASE_RUNTIME.autoSellInput.PlaceholderColor3 = CASE_RUNTIME.THEME.TextMuted
CASE_RUNTIME.autoSellInput.TextColor3 = CASE_RUNTIME.THEME.TextMain
CASE_RUNTIME.autoSellInput.Text = ""
CASE_RUNTIME.autoSellInput.ClearTextOnFocus = false
CASE_RUNTIME.autoSellInput.ZIndex = 37
CASE_RUNTIME.autoSellInput.Parent = CASE_RUNTIME.autoSellBar
CASE_RUNTIME.addCorner(CASE_RUNTIME.autoSellInput, 8)
CASE_RUNTIME.addStroke(CASE_RUNTIME.autoSellInput, Color3.fromRGB(101, 155, 177), 1, .5)

CASE_RUNTIME.applyAutoSellBtn = Instance.new("TextButton")
CASE_RUNTIME.applyAutoSellBtn.Size = UDim2.new(0, 102, 0, 27)
CASE_RUNTIME.applyAutoSellBtn.Position = UDim2.fromOffset(650, 7)
CASE_RUNTIME.applyAutoSellBtn.BackgroundColor3 = CASE_RUNTIME.THEME.Green
CASE_RUNTIME.applyAutoSellBtn.BorderSizePixel = 0
CASE_RUNTIME.applyAutoSellBtn.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.applyAutoSellBtn.TextSize = 12
CASE_RUNTIME.applyAutoSellBtn.TextColor3 = CASE_RUNTIME.THEME.TextMain
CASE_RUNTIME.applyAutoSellBtn.Text = ""
CASE_RUNTIME.applyAutoSellBtn.ZIndex = 37
CASE_RUNTIME.applyAutoSellBtn.Parent = CASE_RUNTIME.autoSellBar
CASE_RUNTIME.addCorner(CASE_RUNTIME.applyAutoSellBtn, 8)
CASE_RUNTIME.addStroke(CASE_RUNTIME.applyAutoSellBtn, Color3.fromRGB(253, 226, 130), 1.8, .12)
CASE_RUNTIME.applyAutoSellBtn:SetAttribute("UIThemeStyled", true)
do
	for i = 1, 2 do
		local glow = Instance.new("Frame") glow.Name = "EnableGlow" .. i
		glow.Position = UDim2.new(0, -i * 2, 0, -i * 2) glow.Size = UDim2.new(1, i * 4, 1, i * 4)
		glow.BackgroundTransparency = 1 glow.BorderSizePixel = 0 glow.ZIndex = 36 glow.Active = false glow.Parent = CASE_RUNTIME.applyAutoSellBtn
		CASE_RUNTIME.addCorner(glow, 8 + i * 2) CASE_RUNTIME.addStroke(glow, Color3.fromRGB(105, 255, 148), 2, .68 + i * .09)
	end
	local face = Instance.new("Frame") face.Name = "EnableFace" face.Position = UDim2.fromOffset(3, 3)
	face.Size = UDim2.new(1, -6, 1, -6) face.BackgroundColor3 = Color3.new(1, 1, 1)
	face.BorderSizePixel = 0 face.ZIndex = 38 face.Active = false face.Parent = CASE_RUNTIME.applyAutoSellBtn
	CASE_RUNTIME.addCorner(face, 5) CASE_RUNTIME.addGradient(face, Color3.fromRGB(78, 220, 122), Color3.fromRGB(11, 111, 60), 90)
	CASE_RUNTIME.addStroke(face, Color3.fromRGB(155, 255, 181), 1, .25)
	local label = Instance.new("TextLabel") label.Name = "EnableLabel" label.Position = UDim2.fromOffset(17, 0)
	label.Size = UDim2.new(1, -18, 1, 0) label.BackgroundTransparency = 1 label.Font = CASE_RUNTIME.FONT_BOLD
	label.Text = "ВКЛЮЧИТЬ" label.TextSize = 11 label.TextColor3 = Color3.fromRGB(245, 255, 239) label.ZIndex = 39 label.Parent = face
	local icon = Instance.new("Frame") icon.Name = "PowerIcon" icon.Position = UDim2.new(0, 6, .5, -6)
	icon.Size = UDim2.fromOffset(11, 11) icon.BackgroundTransparency = 1 icon.BorderSizePixel = 0 icon.ZIndex = 39 icon.Active = false icon.Parent = face
	CASE_RUNTIME.addCorner(icon, 8) CASE_RUNTIME.addStroke(icon, Color3.fromRGB(239, 255, 241), 1.5, .08)
	local stem = Instance.new("Frame") stem.Name = "PowerStem" stem.Position = UDim2.new(.5, -1, 0, -2)
	stem.Size = UDim2.fromOffset(2, 7) stem.BackgroundColor3 = Color3.fromRGB(245, 255, 245)
	stem.BorderSizePixel = 0 stem.ZIndex = 40 stem.Active = false stem.Parent = icon
end

CASE_RUNTIME.disableAutoSellBtn = Instance.new("TextButton")
CASE_RUNTIME.disableAutoSellBtn.Size = UDim2.new(0, 68, 0, 27)
CASE_RUNTIME.disableAutoSellBtn.Position = UDim2.new(0, 250, 0, 7)
CASE_RUNTIME.disableAutoSellBtn.BackgroundColor3 = CASE_RUNTIME.THEME.Red
CASE_RUNTIME.disableAutoSellBtn.BorderSizePixel = 0
CASE_RUNTIME.disableAutoSellBtn.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.disableAutoSellBtn.TextSize = 12
CASE_RUNTIME.disableAutoSellBtn.TextColor3 = CASE_RUNTIME.THEME.TextMain
CASE_RUNTIME.disableAutoSellBtn.Text = "ВЫКЛ"
CASE_RUNTIME.disableAutoSellBtn.ZIndex = 37
CASE_RUNTIME.disableAutoSellBtn.Parent = CASE_RUNTIME.autoSellBar
CASE_RUNTIME.addCorner(CASE_RUNTIME.disableAutoSellBtn, 8)
CASE_RUNTIME.addStroke(CASE_RUNTIME.disableAutoSellBtn, Color3.fromRGB(208, 146, 130), 1, .52)

CASE_RUNTIME.inventoryPresetButtons = {}
CASE_RUNTIME.presets = {
	{ Label = "<=100$", Val = 100 },
	{ Label = "<=1K$", Val = 1000 },
	{ Label = "<=10K$", Val = 10000 },
}
for i, p in ipairs(CASE_RUNTIME.presets) do
	local pBtn = Instance.new("TextButton")
	pBtn.Size = UDim2.new(0, 68, 0, 27)
	pBtn.Position = UDim2.fromOffset(426 + (i - 1) * 74, 7)
	pBtn.BackgroundColor3 = CASE_RUNTIME.THEME.BgInput
	pBtn.BorderSizePixel = 0
	pBtn.Font = CASE_RUNTIME.FONT_BOLD
	pBtn.TextSize = 11
	pBtn.TextColor3 = CASE_RUNTIME.THEME.TextMain
	pBtn.Text = p.Label
	pBtn.ZIndex = 37
	pBtn.Parent = CASE_RUNTIME.autoSellBar
	CASE_RUNTIME.addCorner(pBtn, 8)
	local pStroke = CASE_RUNTIME.addStroke(pBtn, Color3.fromRGB(111, 151, 161), 1, .5)
	table.insert(CASE_RUNTIME.inventoryPresetButtons, {Button = pBtn, Value = p.Val, Stroke = pStroke})
	pBtn.Activated:Connect(function()
		CASE_RUNTIME.autoSellInput.Text = tostring(p.Val)
		CASE_RUNTIME.InventoryEvent:FireServer("SetAutoSell", p.Val)
	end)
end

function CASE_RUNTIME.refreshAutoSellUI()
	local limit = math.max(0, math.floor(tonumber(CASE_RUNTIME.player:GetAttribute("AutoSellMaxPrice")) or 0))
	CASE_RUNTIME.autoSellStatusLbl.Visible = false
	for _, preset in ipairs(CASE_RUNTIME.inventoryPresetButtons) do
		local active = limit > 0 and limit == preset.Value
		preset.Button.BackgroundColor3 = active and Color3.fromRGB(39, 112, 91) or Color3.fromRGB(21, 51, 70)
		preset.Stroke.Color = active and Color3.fromRGB(101, 226, 156) or Color3.fromRGB(111, 151, 161)
		preset.Stroke.Transparency = active and .12 or .5
	end
	CASE_RUNTIME.applyAutoSellBtn.BackgroundColor3 = limit > 0 and Color3.fromRGB(28, 139, 91) or Color3.fromRGB(29, 103, 76)
	CASE_RUNTIME.autoSellStateLabel.Text = limit > 0 and "ВКЛЮЧЕНА" or "ВЫКЛЮЧЕНА"
	CASE_RUNTIME.autoSellStateLabel.TextColor3 = limit > 0 and Color3.fromRGB(150, 255, 193) or Color3.fromRGB(255, 159, 145)
	CASE_RUNTIME.autoSellStateLabel.BackgroundColor3 = limit > 0 and Color3.fromRGB(25, 78, 58) or Color3.fromRGB(67, 34, 43)
	CASE_RUNTIME.autoSellStateStroke.Color = limit > 0 and Color3.fromRGB(100, 218, 152) or Color3.fromRGB(207, 108, 103)
	CASE_RUNTIME.disableAutoSellBtn.BackgroundColor3 = limit == 0 and Color3.fromRGB(114, 69, 64) or Color3.fromRGB(129, 67, 57)
	-- Когда уже выключено, отдельная кнопка «ВЫКЛ» дублирует статус.
	CASE_RUNTIME.disableAutoSellBtn.Visible = limit > 0
	-- Когда кнопка выключения скрыта, её место не остаётся пустым.
	local offset = limit > 0 and 74 or 0
	CASE_RUNTIME.autoSellThresholdLabel.Position = UDim2.fromOffset(252 + offset, 7)
	CASE_RUNTIME.autoSellInput.Position = UDim2.fromOffset(326 + offset, 7)
	for index, preset in ipairs(CASE_RUNTIME.inventoryPresetButtons) do
		preset.Button.Position = UDim2.fromOffset(426 + offset + (index - 1) * 74, 7)
	end
	CASE_RUNTIME.applyAutoSellBtn.Position = UDim2.fromOffset(650 + offset, 7)
	if limit > 0 then
		CASE_RUNTIME.autoSellStatusLbl.Text = "Автопродажа ВКЛ: всё до $" .. CASE_RUNTIME.formatCompactMoney(limit) .. " продаётся сразу"
		CASE_RUNTIME.autoSellStatusLbl.TextColor3 = Color3.fromRGB(115, 255, 165)
		CASE_RUNTIME.asStroke.Color = CASE_RUNTIME.THEME.Green
		if CASE_RUNTIME.autoSellInput.Text == "" then
			CASE_RUNTIME.autoSellInput.Text = tostring(limit)
		end
	else
		CASE_RUNTIME.autoSellStatusLbl.Text = "АВТОПРОДАЖА ВЫКЛ. Пороги и умный фильтр сразу продают подходящие скины."
		CASE_RUNTIME.autoSellStatusLbl.TextColor3 = CASE_RUNTIME.THEME.TextMuted
		CASE_RUNTIME.asStroke.Color = CASE_RUNTIME.THEME.BorderSoft
	end
end

do
	local rarityButtons = {}
	local rarityDefs = {
		{Tier = 0, Label = "ВЫКЛ", W = 72},
		{Tier = 1, Label = "ШИРП+АРМ.", W = 96},
		{Tier = 2, Label = "ДО ЗАСЕКР.", W = 98},
		{Tier = 3, Label = "ДО ТАЙНОГО", W = 102},
	}
	local rx = 34 -- общий левый край с подписью «АВТОПРОДАЖА»
	local smartLbl = Instance.new("TextLabel")
	smartLbl.Size = UDim2.new(0, 124, 0, 25)
	smartLbl.Position = UDim2.new(0, rx, 0, 39)
	smartLbl.BackgroundTransparency = 1
	smartLbl.Font = CASE_RUNTIME.FONT_BOLD
	smartLbl.TextSize = 11
	smartLbl.TextXAlignment = Enum.TextXAlignment.Left
	smartLbl.TextColor3 = CASE_RUNTIME.THEME.TextMuted
	smartLbl.Text = "Умный фильтр:"
	smartLbl.ZIndex = 37
	smartLbl.Parent = CASE_RUNTIME.autoSellBar
	rx += 124
	for _, rDef in ipairs(rarityDefs) do
		local rb = Instance.new("TextButton")
		rb.Size = UDim2.new(0, rDef.W, 0, 25)
		rb.Position = UDim2.new(0, rx, 0, 39)
		rb.BackgroundColor3 = CASE_RUNTIME.THEME.BgInput
		rb.BorderSizePixel = 0
		rb.Font = CASE_RUNTIME.FONT_BOLD
		rb.TextSize = 10
		rb.TextColor3 = CASE_RUNTIME.THEME.TextMain
		rb.Text = rDef.Label
		rb.ZIndex = 37
		rb.Parent = CASE_RUNTIME.autoSellBar
		CASE_RUNTIME.addCorner(rb, 7)
		local rbStroke = CASE_RUNTIME.addStroke(rb, Color3.fromRGB(109, 147, 155), 1, .55)
		rb.Activated:Connect(function()
			if CASE_RUNTIME.player:GetAttribute("HasSmartAutoSell") ~= true then
				smartLbl.Text = "Купи в магазине"
				smartLbl.TextColor3 = Color3.fromRGB(255, 160, 110)
				return
			end
			CASE_RUNTIME.InventoryEvent:FireServer("SetAutoSellRarity", rDef.Tier)
		end)
		table.insert(rarityButtons, {Tier = rDef.Tier, Btn = rb, Stroke = rbStroke})
		rx += rDef.W + 6
	end
	local function refreshSmartRarity()
		local unlocked = CASE_RUNTIME.player:GetAttribute("HasSmartAutoSell") == true
		local curTier = math.clamp(math.floor(tonumber(CASE_RUNTIME.player:GetAttribute("AutoSellRarity")) or 0), 0, 3)
		smartLbl.Text = unlocked and "По редкости:" or "Умный фильтр:"
		smartLbl.TextColor3 = unlocked and CASE_RUNTIME.THEME.Cyan or CASE_RUNTIME.THEME.TextMuted
		for _, item in ipairs(rarityButtons) do
			local active = unlocked and (item.Tier == curTier)
			item.Btn.BackgroundColor3 = active and Color3.fromRGB(105, 56, 153) or Color3.fromRGB(21, 51, 70)
			item.Stroke.Color = active and Color3.fromRGB(213, 153, 255) or Color3.fromRGB(109, 147, 155)
			item.Stroke.Transparency = active and .12 or .55
			item.Btn.TextColor3 = active and Color3.new(1, 1, 1) or (unlocked and CASE_RUNTIME.THEME.TextMain or CASE_RUNTIME.THEME.TextMuted)
			item.Btn.BackgroundTransparency = unlocked and 0 or 0.4
		end
	end
	CASE_RUNTIME.player:GetAttributeChangedSignal("HasSmartAutoSell"):Connect(refreshSmartRarity)
	CASE_RUNTIME.player:GetAttributeChangedSignal("AutoSellRarity"):Connect(refreshSmartRarity)
	refreshSmartRarity()
end

CASE_RUNTIME.player:GetAttributeChangedSignal("AutoSellMaxPrice"):Connect(CASE_RUNTIME.refreshAutoSellUI)
CASE_RUNTIME.refreshAutoSellUI()

CASE_RUNTIME.applyAutoSellBtn.Activated:Connect(function()
	local val = math.floor(tonumber(CASE_RUNTIME.autoSellInput.Text) or 0)
	if val <= 0 then
		CASE_RUNTIME.autoSellStatusLbl.Text = "Введи сумму больше 0$!"
		CASE_RUNTIME.autoSellStatusLbl.TextColor3 = Color3.fromRGB(255, 110, 110)
		CASE_RUNTIME.autoSellStatusLbl.Visible = true
		task.delay(3, function()
			if CASE_RUNTIME.autoSellStatusLbl.Text == "Введи сумму больше 0$!" then
				CASE_RUNTIME.autoSellStatusLbl.Visible = false
			end
		end)
		return
	end
	CASE_RUNTIME.InventoryEvent:FireServer("SetAutoSell", val)
end)

CASE_RUNTIME.disableAutoSellBtn.Activated:Connect(function()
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
	["Ультра-редкий"] = 7,
	["Редкий предмет"] = 6,
	["Нож"] = 6,
	["Перчатки"] = 6,
	["Нож/Перчатки"] = 6,
	["Нож/перчатки"] = 6,
	["Ножи/перчатки"] = 6,
}

-- Режимы по кругу. Пункта «как пришло» нет: порядок всегда осмысленный.
CASE_RUNTIME.InvSortModes = {
	{ Id = "rarity_desc", Label = "РЕДКОСТЬ: ТОП", Hint = "от топовых к базовым" },
	{ Id = "price_desc", Label = "ЦЕНА: ДОРОГИЕ", Hint = "от дорогих к дешёвым" },
	{ Id = "rarity_asc", Label = "РЕДКОСТЬ: БАЗА", Hint = "от базовых к топовым" },
	{ Id = "price_asc", Label = "ЦЕНА: ДЕШЕВЛЕ", Hint = "от дешёвых к дорогим" },
	{ Id = "mutation_first", Label = "СНАЧАЛА С МУТАЦИЕЙ", Hint = "мутированные сверху" },
	{ Id = "name_asc", Label = "ПО НАЗВАНИЮ", Hint = "по алфавиту" },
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
CASE_RUNTIME.invSortBtn.Size = UDim2.new(0, 240, 0, 34)
CASE_RUNTIME.invSortBtn.Position = UDim2.new(0, 328, 0, 8)
CASE_RUNTIME.invSortBtn.BackgroundColor3 = Color3.fromRGB(12, 20, 30)
CASE_RUNTIME.invSortBtn.BackgroundTransparency = 0.12
CASE_RUNTIME.invSortBtn.BorderSizePixel = 0
CASE_RUNTIME.invSortBtn.AutoButtonColor = false
CASE_RUNTIME.invSortBtn:SetAttribute("UIThemeStyled", true)
CASE_RUNTIME.invSortBtn.Font = CASE_RUNTIME.FONT_BLACK
CASE_RUNTIME.invSortBtn.TextSize = 13
CASE_RUNTIME.invSortBtn.TextWrapped = false
CASE_RUNTIME.invSortBtn.TextTruncate = Enum.TextTruncate.AtEnd
CASE_RUNTIME.invSortBtn.TextColor3 = Color3.fromRGB(249, 225, 167)
CASE_RUNTIME.invSortBtn.Text = ""
CASE_RUNTIME.invSortBtn.TextTransparency = 1
CASE_RUNTIME.invSortBtn.Visible = false
CASE_RUNTIME.invSortBtn.ZIndex = 39
CASE_RUNTIME.invSortBtn.Parent = CASE_RUNTIME.invHeader
CASE_RUNTIME.addCorner(CASE_RUNTIME.invSortBtn, 9)
-- Отдельные надписи: режим и его номер не сливаются в одну строку.
CASE_RUNTIME.invSortCaption = Instance.new("TextLabel")
CASE_RUNTIME.invSortCaption.BackgroundTransparency = 1
CASE_RUNTIME.invSortCaption.Position = UDim2.fromOffset(12, 0)
CASE_RUNTIME.invSortCaption.Size = UDim2.new(1, -72, 1, 0)
CASE_RUNTIME.invSortCaption.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.invSortCaption.TextColor3 = Color3.fromRGB(250, 224, 163)
CASE_RUNTIME.invSortCaption.TextSize = 12
CASE_RUNTIME.invSortCaption.TextTruncate = Enum.TextTruncate.AtEnd
CASE_RUNTIME.invSortCaption.TextXAlignment = Enum.TextXAlignment.Center
CASE_RUNTIME.invSortCaption.ZIndex = 40 CASE_RUNTIME.invSortCaption.Parent = CASE_RUNTIME.invSortBtn
CASE_RUNTIME.invSortIndex = Instance.new("TextLabel")
CASE_RUNTIME.invSortIndex.BackgroundColor3 = Color3.fromRGB(32, 59, 75)
CASE_RUNTIME.invSortIndex.BackgroundTransparency = .1 CASE_RUNTIME.invSortIndex.BorderSizePixel = 0
CASE_RUNTIME.invSortIndex.AnchorPoint = Vector2.new(1, .5)
CASE_RUNTIME.invSortIndex.Position = UDim2.new(1, -7, .5, 0)
CASE_RUNTIME.invSortIndex.Size = UDim2.fromOffset(48, 24)
CASE_RUNTIME.invSortIndex.Font = CASE_RUNTIME.FONT_BOLD CASE_RUNTIME.invSortIndex.TextSize = 11
CASE_RUNTIME.invSortIndex.TextColor3 = Color3.fromRGB(201, 230, 240)
CASE_RUNTIME.invSortIndex.ZIndex = 40 CASE_RUNTIME.invSortIndex.Parent = CASE_RUNTIME.invSortBtn
CASE_RUNTIME.addCorner(CASE_RUNTIME.invSortIndex, 8)
CASE_RUNTIME.addStroke(CASE_RUNTIME.invSortIndex, Color3.fromRGB(139, 187, 205), 1, .55)
local invSortBtnStroke = CASE_RUNTIME.addStroke(CASE_RUNTIME.invSortBtn, Color3.fromRGB(194, 165, 100), 1.2, 0.25)
-- Мягкий градиент без перекраски надписи в тёмный цвет.
CASE_RUNTIME.addGradient(CASE_RUNTIME.invSortBtn, Color3.fromRGB(255, 255, 255), Color3.fromRGB(204, 222, 237), 90)
do
	local edge = Instance.new("UIGradient")
	edge.Color = ColorSequence.new({ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 233, 176)), ColorSequenceKeypoint.new(.5, Color3.fromRGB(173, 216, 232)), ColorSequenceKeypoint.new(1, Color3.fromRGB(224, 183, 101))})
	edge.Rotation = 90 edge.Parent = invSortBtnStroke
end

-- Обновляет надпись на кнопке под текущий режим: «РЕДКОСТЬ: ТОП · 1/6 ⟳»
function CASE_RUNTIME.refreshSortButton()
	local modeId = CASE_RUNTIME.invSortMode or "rarity_desc"
	if CASE_RUNTIME.invSortBtn then
		local label = CASE_RUNTIME.getSortModeLabel(modeId)
		local indexText = string.format("%d/%d", CASE_RUNTIME.getSortModeIndex(modeId), #CASE_RUNTIME.InvSortModes)
		CASE_RUNTIME.invSortBtn.Text = label .. " " .. indexText
		CASE_RUNTIME.invSortCaption.Text = label
		CASE_RUNTIME.invSortIndex.Text = indexText
	end
end

-- Один клик = следующий режим по кругу + мгновенная перерисовка сетки
CASE_RUNTIME.invSortBtn.Activated:Connect(function()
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

-- Четыре понятные категории вместо циклической кнопки; сервер и предметы не меняем.
CASE_RUNTIME.inventorySortBar = Instance.new("Frame")
CASE_RUNTIME.inventorySortBar.Name = "InventorySortBar"
CASE_RUNTIME.inventorySortBar.Position = UDim2.fromOffset(16, 53)
CASE_RUNTIME.inventorySortBar.Size = UDim2.new(1, -32, 0, 40)
CASE_RUNTIME.inventorySortBar.BackgroundColor3 = Color3.fromRGB(18, 42, 64)
CASE_RUNTIME.inventorySortBar.BorderSizePixel = 0 CASE_RUNTIME.inventorySortBar.ZIndex = 36 CASE_RUNTIME.inventorySortBar.Parent = CASE_RUNTIME.invModal
CASE_RUNTIME.addCorner(CASE_RUNTIME.inventorySortBar, 9)
CASE_RUNTIME.addStroke(CASE_RUNTIME.inventorySortBar, Color3.fromRGB(100, 150, 175), 1, .45)
CASE_RUNTIME.sortBarTitle = Instance.new("TextLabel")
CASE_RUNTIME.sortBarTitle.BackgroundTransparency = 1 CASE_RUNTIME.sortBarTitle.Position = UDim2.fromOffset(12, 0)
CASE_RUNTIME.sortBarTitle.Size = UDim2.fromOffset(112, 40) CASE_RUNTIME.sortBarTitle.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.sortBarTitle.TextSize = 11 CASE_RUNTIME.sortBarTitle.TextColor3 = Color3.fromRGB(178, 208, 223)
CASE_RUNTIME.sortBarTitle.Text = "СОРТИРОВКА" CASE_RUNTIME.sortBarTitle.TextXAlignment = Enum.TextXAlignment.Left
CASE_RUNTIME.sortBarTitle.ZIndex = 37 CASE_RUNTIME.sortBarTitle.Parent = CASE_RUNTIME.inventorySortBar
CASE_RUNTIME.sortBarButtons = {}
do
	local definitions = {
		{Key="rarity", Label="РЕДКОСТЬ", X=126, W=125},
		{Key="price", Label="ЦЕНА", X=257, W=90},
		{Key="mutation", Label="МУТАЦИИ", X=353, W=118},
		{Key="name", Label="НАЗВАНИЕ", X=477, W=124},
	}
	for _, def in ipairs(definitions) do
		local btn = Instance.new("TextButton")
		btn.Name = "Sort_" .. def.Key btn.Position = UDim2.fromOffset(def.X, 5) btn.Size = UDim2.fromOffset(def.W, 30)
		btn.AutoButtonColor = false btn.Font = CASE_RUNTIME.FONT_BOLD btn.TextSize = 11 btn.Text = ""
		btn.BackgroundColor3 = Color3.fromRGB(15, 34, 52) btn.TextColor3 = Color3.fromRGB(200, 218, 230)
		btn.BorderSizePixel = 0 btn.ZIndex = 37 btn.Parent = CASE_RUNTIME.inventorySortBar
		btn:SetAttribute("UIThemeStyled", true) CASE_RUNTIME.addCorner(btn, 8)
		local edge = CASE_RUNTIME.addStroke(btn, Color3.fromRGB(105, 149, 169), 1, .5)
		CASE_RUNTIME.addGradient(btn, Color3.new(1, 1, 1), Color3.fromRGB(205, 221, 232), 90)
		local caption = Instance.new("TextLabel")
		caption.Name = "Caption" caption.Position = UDim2.fromOffset(24, 0) caption.Size = UDim2.new(1, -27, 1, 0)
		caption.BackgroundTransparency = 1 caption.Font = CASE_RUNTIME.FONT_BOLD caption.TextSize = 11
		caption.Text = def.Label caption.TextTruncate = Enum.TextTruncate.AtEnd caption.ZIndex = 38 caption.Parent = btn
		-- Иконки — простые геометрические формы, не зависят от шрифта или спрайтов.
		if def.Key == "rarity" then
			-- Гранёный камень: тень, цветное тело и светлая грань.
			local shadow = Instance.new("Frame") shadow.Name = "GemShadow" shadow.Position = UDim2.fromOffset(7, 9)
			shadow.Size = UDim2.fromOffset(13, 13) shadow.Rotation = 45 shadow.BackgroundColor3 = Color3.fromRGB(11, 71, 101)
			shadow.BorderSizePixel = 0 shadow.ZIndex = 38 shadow.Active = false shadow.Parent = btn CASE_RUNTIME.addCorner(shadow, 2)
			local gem = Instance.new("Frame") gem.Name = "GemIcon" gem.Position = UDim2.fromOffset(7, 7)
			gem.Size = UDim2.fromOffset(13, 13) gem.Rotation = 45 gem.BorderSizePixel = 0
			gem.BackgroundColor3 = Color3.new(1, 1, 1) gem.ZIndex = 39 gem.Active = false gem.Parent = btn CASE_RUNTIME.addCorner(gem, 2)
			CASE_RUNTIME.addGradient(gem, Color3.fromRGB(200, 252, 255), Color3.fromRGB(20, 143, 203), 90)
			CASE_RUNTIME.addStroke(gem, Color3.fromRGB(131, 234, 255), 1, .2)
			local facet = Instance.new("Frame") facet.Name = "GemFacet" facet.Position = UDim2.fromOffset(1, 1)
			facet.Size = UDim2.new(.55, -1, .55, -1) facet.BackgroundColor3 = Color3.fromRGB(239, 255, 255)
			facet.BackgroundTransparency = .35 facet.BorderSizePixel = 0 facet.ZIndex = 40 facet.Active = false facet.Parent = gem
		elseif def.Key == "price" then
			local coin = Instance.new("ImageLabel") coin.Name = "PriceCoinIcon" coin.Position = UDim2.fromOffset(4, 4)
			coin.Size = UDim2.fromOffset(21, 21) coin.BackgroundTransparency = 1 coin.BorderSizePixel = 0 coin.Active = false
			coin.Image = "rbxassetid://91004448513446" coin.ImageRectOffset = Vector2.new(861, 924)
			coin.ImageRectSize = Vector2.new(47, 48) coin.ScaleType = Enum.ScaleType.Fit
			coin.ZIndex = 39 coin:SetAttribute("NoAutoIcon", true) coin.Parent = btn CASE_RUNTIME.addCorner(coin, 11)
		elseif def.Key == "mutation" then
			-- Связи и сферы с бликами читаются как молекула, а не три плоские точки.
			for i = 1, 2 do
				local link = Instance.new("Frame") link.Name = "MutationBond" link.Position = UDim2.fromOffset(i == 1 and 8 or 12, 13)
				link.Size = UDim2.fromOffset(8, 2) link.Rotation = i == 1 and 35 or -35
				link.BackgroundColor3 = Color3.fromRGB(166, 110, 231) link.BorderSizePixel = 0 link.ZIndex = 38 link.Active = false link.Parent = btn
			end
			for i = 1, 3 do
				local dot = Instance.new("Frame") dot.Name = "MutationOrb" dot.Position = UDim2.fromOffset(4 + (i-1)*6, i == 2 and 15 or 8)
				dot.Size = UDim2.fromOffset(7, 7) dot.BorderSizePixel = 0 dot.BackgroundColor3 = Color3.new(1, 1, 1)
				dot.ZIndex = 39 dot.Active = false dot.Parent = btn CASE_RUNTIME.addCorner(dot, 4)
				CASE_RUNTIME.addGradient(dot, Color3.fromRGB(244, 214, 255), Color3.fromRGB(142, 73, 211), 90)
				local shine = Instance.new("Frame") shine.Name = "OrbShine" shine.Position = UDim2.fromOffset(1, 1)
				shine.Size = UDim2.fromOffset(2, 2) shine.BackgroundColor3 = Color3.fromRGB(255, 246, 255)
				shine.BorderSizePixel = 0 shine.ZIndex = 40 shine.Active = false shine.Parent = dot CASE_RUNTIME.addCorner(shine, 2)
			end
		else
			local azShadow = Instance.new("TextLabel") azShadow.Name = "NameIconShadow" azShadow.Position = UDim2.fromOffset(5, 1)
			azShadow.Size = UDim2.fromOffset(20, 30) azShadow.BackgroundTransparency = 1 azShadow.Font = CASE_RUNTIME.FONT_BLACK
			azShadow.Text = "AZ" azShadow.TextSize = 11 azShadow.TextColor3 = Color3.fromRGB(82, 50, 17) azShadow.ZIndex = 38 azShadow.Parent = btn
			local az = Instance.new("TextLabel") az.Name = "NameIcon" az.Position = UDim2.fromOffset(4, 0)
			az.Size = UDim2.fromOffset(20, 30) az.BackgroundTransparency = 1 az.Font = CASE_RUNTIME.FONT_BLACK
			az.Text = "AZ" az.TextSize = 11 az.TextColor3 = Color3.fromRGB(255, 224, 139) az.ZIndex = 39 az.Parent = btn
		end
		CASE_RUNTIME.sortBarButtons[def.Key] = {Button=btn, Stroke=edge, Caption=caption}
		btn.Activated:Connect(function()
			local old = CASE_RUNTIME.invSortMode
			if def.Key == "rarity" then
				CASE_RUNTIME.invSortMode = old == "rarity_asc" and old or "rarity_desc"
			elseif def.Key == "price" then
				CASE_RUNTIME.invSortMode = old == "price_asc" and old or "price_desc"
			elseif def.Key == "mutation" then CASE_RUNTIME.invSortMode = "mutation_first"
			else CASE_RUNTIME.invSortMode = "name_asc" end
			CASE_RUNTIME.refreshInventorySortBar()
			CASE_RUNTIME.rebuildInventoryList()
		end)
	end
end
CASE_RUNTIME.sortDirection = Instance.new("TextButton")
CASE_RUNTIME.sortDirection.Name = "SortDirection" CASE_RUNTIME.sortDirection.Position = UDim2.new(1, -151, 0, 5)
CASE_RUNTIME.sortDirection.Size = UDim2.fromOffset(143, 30) CASE_RUNTIME.sortDirection.Font = CASE_RUNTIME.FONT_BOLD
CASE_RUNTIME.sortDirection.TextSize = 10 CASE_RUNTIME.sortDirection.AutoButtonColor = false CASE_RUNTIME.sortDirection.BorderSizePixel = 0
CASE_RUNTIME.sortDirection.BackgroundColor3 = Color3.fromRGB(14, 65, 83) CASE_RUNTIME.sortDirection.TextColor3 = Color3.fromRGB(170, 243, 255)
CASE_RUNTIME.sortDirection.ZIndex = 37 CASE_RUNTIME.sortDirection.Parent = CASE_RUNTIME.inventorySortBar
CASE_RUNTIME.sortDirection:SetAttribute("UIThemeStyled", true) CASE_RUNTIME.addCorner(CASE_RUNTIME.sortDirection, 10)
CASE_RUNTIME.addStroke(CASE_RUNTIME.sortDirection, Color3.fromRGB(102, 228, 255), 1.5, .1)
do
	for i = 1, 2 do
		local glow = Instance.new("Frame") glow.Name = "DirectionGlow" .. i
		glow.Position = UDim2.new(0, -i * 2, 0, -i * 2) glow.Size = UDim2.new(1, i * 4, 1, i * 4)
		glow.BackgroundTransparency = 1 glow.BorderSizePixel = 0 glow.ZIndex = 36 glow.Active = false glow.Parent = CASE_RUNTIME.sortDirection
		CASE_RUNTIME.addCorner(glow, 10 + i * 2) CASE_RUNTIME.addStroke(glow, Color3.fromRGB(82, 213, 255), 2, .72 + i * .08)
	end
end
function CASE_RUNTIME.refreshInventorySortBar()
	local mode = CASE_RUNTIME.invSortMode or "rarity_desc"
	local key = string.find(mode, "rarity", 1, true) and "rarity" or string.find(mode, "price", 1, true) and "price" or mode == "mutation_first" and "mutation" or "name"
	for name, ui in pairs(CASE_RUNTIME.sortBarButtons) do
		local active = name == key
		ui.Button.BackgroundColor3 = active and Color3.fromRGB(67, 59, 39) or Color3.fromRGB(15, 34, 52)
		ui.Caption.TextColor3 = active and Color3.fromRGB(255, 237, 178) or Color3.fromRGB(200, 218, 230)
		ui.Stroke.Thickness = active and 1.8 or 1
		ui.Stroke.Color = active and Color3.fromRGB(236, 195, 107) or Color3.fromRGB(105, 149, 169)
		ui.Stroke.Transparency = active and .12 or .5
	end
	local supportsDirection = key == "rarity" or key == "price"
	CASE_RUNTIME.sortDirection.Active = supportsDirection
	CASE_RUNTIME.sortDirection.TextTransparency = supportsDirection and 0 or .35
	CASE_RUNTIME.sortDirection.Text = supportsDirection and (string.find(mode, "_asc", 1, true) and "ПО ВОЗРАСТАНИЮ" or "ПО УБЫВАНИЮ") or (key == "name" and "ПО АЛФАВИТУ" or "МУТАЦИИ ПЕРВЫМИ")
end
CASE_RUNTIME.sortDirection.Activated:Connect(function()
	local m = CASE_RUNTIME.invSortMode
	if m == "rarity_desc" then CASE_RUNTIME.invSortMode = "rarity_asc"
	elseif m == "rarity_asc" then CASE_RUNTIME.invSortMode = "rarity_desc"
	elseif m == "price_desc" then CASE_RUNTIME.invSortMode = "price_asc"
	elseif m == "price_asc" then CASE_RUNTIME.invSortMode = "price_desc"
	else return end
	CASE_RUNTIME.refreshInventorySortBar() CASE_RUNTIME.rebuildInventoryList()
end)
CASE_RUNTIME.refreshInventorySortBar()

-- [SORT] END

CASE_RUNTIME.invContainer = Instance.new("ScrollingFrame")
-- [FIX 9] высота пересчитана: 490 − 148 (y) − 12 (нижнее поле) = 330
-- [GRID] кнопка сортировки переехала в шапку → список снова начинается сразу
-- под блоком автопродажи (148) и занимает всю оставшуюся высоту окна
-- Список начинается сразу за компактной панелью, а заканчивается до статуса.
CASE_RUNTIME.invContainer.Size = UDim2.new(1, -32, 0, 418)
CASE_RUNTIME.invContainer.Position = UDim2.new(0, 16, 0, 180)
CASE_RUNTIME.invContainer.BackgroundTransparency = 1
CASE_RUNTIME.invContainer.ClipsDescendants = true
CASE_RUNTIME.invContainer.ScrollBarThickness = 5
CASE_RUNTIME.invContainer.ScrollBarImageColor3 = CASE_RUNTIME.THEME.Border
CASE_RUNTIME.invContainer.ZIndex = 36
CASE_RUNTIME.invContainer.Parent = CASE_RUNTIME.invModal
-- Подсказка описывает только валюту и реальные настройки автопродажи.
CASE_RUNTIME.inventoryFooter = Instance.new("TextLabel")
CASE_RUNTIME.inventoryFooter.Name = "InventoryFooter"
CASE_RUNTIME.inventoryFooter.Size = UDim2.new(1, -40, 0, 21)
CASE_RUNTIME.inventoryFooter.Position = UDim2.new(0, 20, 1, -28)
CASE_RUNTIME.inventoryFooter.BackgroundColor3 = Color3.fromRGB(11, 34, 47)
CASE_RUNTIME.inventoryFooter.BackgroundTransparency = .12
CASE_RUNTIME.inventoryFooter.BorderSizePixel = 0
CASE_RUNTIME.inventoryFooter.Font = CASE_RUNTIME.FONT_MAIN
CASE_RUNTIME.inventoryFooter.TextSize = 10
CASE_RUNTIME.inventoryFooter.TextColor3 = Color3.fromRGB(177, 201, 208)
CASE_RUNTIME.inventoryFooter.Text = "Продажа за $  |  Автопродажа: порог цены и фильтр редкости. Применение продаёт подходящие скины сразу."
CASE_RUNTIME.inventoryFooter.TextTruncate = Enum.TextTruncate.AtEnd
CASE_RUNTIME.inventoryFooter.ZIndex = 37 CASE_RUNTIME.inventoryFooter.Parent = CASE_RUNTIME.invModal
CASE_RUNTIME.addCorner(CASE_RUNTIME.inventoryFooter, 6)
CASE_RUNTIME.addStroke(CASE_RUNTIME.inventoryFooter, Color3.fromRGB(100, 151, 153), 1, .6)

-- [GRID4] СЕТКА: ровно 4 карточки в ряд, дальше перенос строк вниз.
-- Ширина окна 600, контейнер = 600 − 32 = 568 px (минус ~5 px полоса прокрутки).
-- Ячейка 132 px × 4 + 8 px отступа × 3 = 552 px — влезает с запасом,
-- пятая карточка уже не помещается (FillDirectionMaxCells = 4 это фиксирует).
-- Четыре колонки вместо пяти дали место под крупный скин: иконка 120 × 84.
CASE_RUNTIME.INV_CELL_W = 210
CASE_RUNTIME.INV_CELL_H = 180
CASE_RUNTIME.INV_CELL_PAD = 8
CASE_RUNTIME.INV_COLUMNS = 4

-- [CARD] Вертикальная раскладка карточки, все размеры в одном месте:
-- иконка → название → «редкость • износ • мутация» → кнопка продажи.
-- Блоки идут строго друг под другом с зазором 2-5 px, поэтому текст
-- не наезжает на кнопку и не выходит за границы карточки.
CASE_RUNTIME.INV_CARD_PAD = 6 -- боковые поля карточки (и отступ снизу)
CASE_RUNTIME.INV_ICON_W = 200 -- [GRID4] скин крупно: 120 × 84 на карточке 132
CASE_RUNTIME.INV_ICON_H = 94
CASE_RUNTIME.INV_ICON_Y = 23 -- 6..90
CASE_RUNTIME.INV_NAME_Y = 120 -- 92..118: две строки, TextScaled 9-11
CASE_RUNTIME.INV_NAME_H = 15
CASE_RUNTIME.INV_SUB_Y = 136 -- 119..132: одна строка, TextScaled 7-9
CASE_RUNTIME.INV_SUB_H = 13
CASE_RUNTIME.INV_BTN_Y = 155 -- 138..158: кнопка «ПРОДАТЬ <цена>»
CASE_RUNTIME.INV_BTN_H = 21

do
	local inventoryPadding = Instance.new("UIPadding")
	inventoryPadding.PaddingTop = UDim.new(0, 6)
	inventoryPadding.PaddingBottom = UDim.new(0, 12)
	inventoryPadding.PaddingLeft = UDim.new(0, 4)
	inventoryPadding.Parent = CASE_RUNTIME.invContainer
end
CASE_RUNTIME.invContainer.AutomaticCanvasSize = Enum.AutomaticSize.Y
CASE_RUNTIME.invContainer.CanvasSize = UDim2.new(0, 0, 0, 0)
CASE_RUNTIME.invContainer.ScrollingDirection = Enum.ScrollingDirection.Y
CASE_RUNTIME.MobileUI.LockScrollY(CASE_RUNTIME.invContainer, 6, 5) -- [MOBILE] только Phone/Tablet

CASE_RUNTIME.invGridLayout = Instance.new("UIGridLayout")
CASE_RUNTIME.invGridLayout.Name = "InventoryGrid"
CASE_RUNTIME.invGridLayout.CellSize = UDim2.new(0, CASE_RUNTIME.INV_CELL_W, 0, CASE_RUNTIME.INV_CELL_H)
CASE_RUNTIME.invGridLayout.CellPadding = UDim2.new(0, CASE_RUNTIME.INV_CELL_PAD, 0, CASE_RUNTIME.INV_CELL_PAD)
CASE_RUNTIME.invGridLayout.FillDirection = Enum.FillDirection.Horizontal
CASE_RUNTIME.invGridLayout.FillDirectionMaxCells = CASE_RUNTIME.INV_COLUMNS
CASE_RUNTIME.invGridLayout.SortOrder = Enum.SortOrder.LayoutOrder
CASE_RUNTIME.invGridLayout.StartCorner = Enum.StartCorner.TopLeft
CASE_RUNTIME.invGridLayout.Parent = CASE_RUNTIME.invContainer
CASE_RUNTIME.MobileUI.GridColumns(CASE_RUNTIME.invGridLayout, 3, 4) -- [MOBILE] только Phone/Tablet (Phone: 3 колонки, Tablet: 4)
CASE_RUNTIME.MobileUI.FitTexts(CASE_RUNTIME.invModal) -- [MOBILE] только Phone/Tablet (шапка/фильтры: тексты не вылезают)
-- Открытие всегда начинается с первого ряда; перерисовка при продаже не сбрасывает прокрутку.
CASE_RUNTIME.invModal:GetPropertyChangedSignal("Visible"):Connect(function()
	if CASE_RUNTIME.invModal.Visible then
		CASE_RUNTIME.invContainer.CanvasPosition = Vector2.new(0, 0)
	end
end)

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
CASE_RUNTIME.emptyInvLabel.Position = UDim2.new(0, 16, 0, 194)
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
	if CASE_RUNTIME.MobileUI.IsMobile() then -- [MOBILE] за каталогом чёрный прямоугольник не нужен: затемнение прозрачно, клики проходят к боковым кнопкам
		if CASE_RUNTIME.selectorModal.Visible then
			CASE_RUNTIME.modalBackdrop.BackgroundTransparency = 1
			CASE_RUNTIME.modalBackdrop.Active = false
		else
			CASE_RUNTIME.modalBackdrop.BackgroundTransparency = 1 -- [NO-DIM] затемнение убрано везде; возврат к 0.6 больше не нужен
			CASE_RUNTIME.modalBackdrop.Active = true
		end
	end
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
	-- [FIX] Инвариант-самолечение: затемнение может быть видно ТОЛЬКО при открытом окне.
	-- Если любая ошибка выше оставила backdrop включённым без окон — гасим принудительно, экран не блокируется.
	if CASE_RUNTIME.modalBackdrop.Visible and not anyModalOpen then
		CASE_RUNTIME.modalBackdrop.Visible = false
		CASE_RUNTIME.modalBackdrop.Active = false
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
	-- [FIX] Ошибка внутри syncModalState больше не может оставить затемнение включённым при закрытых окнах:
	-- перехватываем, восстанавливаем инвариант по фактической видимости окон (один warn на вызов, без спама).
	local syncOk, syncErr = pcall(CASE_RUNTIME.syncModalState)
	if not syncOk then
		warn("[CaseClient] syncModalState error:", syncErr)
		local anyWindowVisible = CASE_RUNTIME.casePanel.Visible
			or CASE_RUNTIME.selectorModal.Visible
			or CASE_RUNTIME.invModal.Visible
			or (CASE_RUNTIME.adminPanelRef ~= nil and CASE_RUNTIME.adminPanelRef.Visible)
		CASE_RUNTIME.modalBackdrop.Visible = anyWindowVisible and true or false
		if not anyWindowVisible then
			CASE_RUNTIME.modalBackdrop.Active = false
		end
	end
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
		if CASE_RUNTIME.cancelActiveSpinTweens then CASE_RUNTIME.cancelActiveSpinTweens() end
		if CASE_RUNTIME.stopPointerTracker then CASE_RUNTIME.stopPointerTracker() end
	end
	if closingCaseWindow and CASE_RUNTIME.hideUltraStage2 then
		CASE_RUNTIME.hideUltraStage2()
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



function CASE_RUNTIME.minimizeCaseWindow()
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
end
CASE_RUNTIME.minimizeCaseBtn.Activated:Connect(CASE_RUNTIME.minimizeCaseWindow)

CASE_RUNTIME.restoreCaseBtn.Activated:Connect(function()
	CASE_RUNTIME.savedCatalogCanvasPosition = CASE_RUNTIME.casesContainer.CanvasPosition -- [SCROLL-SAVE] перед входом в кейс
	CASE_RUNTIME.openExclusiveModal(CASE_RUNTIME.casePanel)
end)

-- =========================================================================
-- ПЕРЕСБОРКА ИНВЕНТАРЯ
-- =========================================================================
-- Капс только для подписи; исходное имя остаётся ключом атласа и сортировки.
function CASE_RUNTIME.inventoryDisplayUpper(value)
	local result = string.upper(tostring(value or "Скин"))
	for code = 0x430, 0x44F do
		result = string.gsub(result, utf8.char(code), utf8.char(code - 0x20))
	end
	return (string.gsub(result, "ё", "Ё"))
end

CASE_RUNTIME.inventoryListBuilt = false
CASE_RUNTIME.inventoryListCacheKey = nil

function CASE_RUNTIME.rebuildInventoryList()
	-- [SORT] рисуем отсортированную копию (без дублей по Uid). Сам
	-- currentInventory не трогаем: продажа/детали/другие окна ведут себя как раньше.
	local items = CASE_RUNTIME.sortInventoryItems(CASE_RUNTIME.currentInventory)
	local total = #items
	local maxInvSlots = math.max(50, math.floor(tonumber(CASE_RUNTIME.player:GetAttribute("MaxInventorySlots")) or 500))
	local cacheParts = { tostring(CASE_RUNTIME.invSortMode or "rarity_desc"), tostring(total), tostring(maxInvSlots) }
	for _, item in ipairs(items) do
		table.insert(cacheParts, table.concat({
			tostring(item.Uid), tostring(item.Name), tostring(item.Rarity), tostring(item.Price),
			tostring(item.CaseId), tostring(item.IsUltra), tostring(item.WearId), tostring(item.WearShort),
			tostring(item.WearName), tostring(item.WearMultiplier), tostring(item.WearColor),
			tostring(item.MutationId), tostring(item.MutationName), tostring(item.MutationMultiplier),
			tostring(item.MutationColor), tostring(item.IconKey), tostring(item.SlotIndex),
		}, string.char(31)))
	end
	local inventoryCacheKey = table.concat(cacheParts, string.char(30))

	CASE_RUNTIME.invCaptionLbl.Text = "ИНВЕНТАРЬ\n(" .. total .. "/" .. maxInvSlots .. ")"
	CASE_RUNTIME.invTitle.Text = "ИНВЕНТАРЬ (" .. total .. " / " .. maxInvSlots .. ")"
	if CASE_RUNTIME.refreshSortButton then
		CASE_RUNTIME.refreshSortButton()
	end
	if CASE_RUNTIME.inventoryListBuilt and CASE_RUNTIME.inventoryListCacheKey == inventoryCacheKey then
		CASE_RUNTIME.emptyInvLabel.Visible = (total == 0)
		return
	end

	CASE_RUNTIME.inventoryListBuilt = false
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
		-- Существующие редкости игры сохраняют свою палитру; дополнительные названия
		-- применяются только к оформлению и не меняют серверные данные предмета.
		local extraRarityColors = { ["Редкий"] = Color3.fromRGB(65, 165, 250), ["Эпический"] = Color3.fromRGB(181, 91, 244), ["Мифический"] = Color3.fromRGB(240, 78, 92), ["Легендарный"] = Color3.fromRGB(255, 190, 68) }
		local rColor = item.Rarity == "Ширпотреб" and Color3.fromRGB(37, 174, 153)
			or CASE_RUNTIME.RarityColors[item.Rarity] or extraRarityColors[item.Rarity] or Color3.fromRGB(97, 173, 199)
		local isUltra = item.Rarity == "Ультра-редкий"
		local mutation = CASE_RUNTIME.getMutation(item)
		local wear = CASE_RUNTIME.getWear(item)
		local cardColor = rColor

		local card = Instance.new("TextButton")
		card.Name = "Skin_" .. tostring(order)
		card.LayoutOrder = order
		card.Size = UDim2.new(0, CASE_RUNTIME.INV_CELL_W, 0, CASE_RUNTIME.INV_CELL_H)
		card.BackgroundColor3 = Color3.fromRGB(8, 15, 29):Lerp(rColor, .10)
		card.BorderSizePixel = 0
		card.AutoButtonColor = false
		card.Text = ""
		card.ZIndex = 37
		card.Parent = CASE_RUNTIME.invContainer
		CASE_RUNTIME.addCorner(card, 12)
		-- Редкость видна на верхней левой плашке, как на выбранном превью.
		local rarityBadge = Instance.new("TextLabel")
		rarityBadge.Name = "RarityBadge" rarityBadge.Position = UDim2.fromOffset(6, 3)
		rarityBadge.BackgroundColor3 = Color3.fromRGB(12, 25, 40):Lerp(rColor, .28)
		rarityBadge.BorderSizePixel = 0 rarityBadge.Font = CASE_RUNTIME.FONT_BOLD rarityBadge.TextSize = 11
		rarityBadge.TextColor3 = rColor:Lerp(Color3.new(1, 1, 1), .82)
		rarityBadge.Text = CASE_RUNTIME.inventoryDisplayUpper(item.Rarity or "Предмет")
		local measured = game:GetService("TextService"):GetTextSize(rarityBadge.Text, 11, CASE_RUNTIME.FONT_BOLD, Vector2.new(1000, 21))
		local rarityMaxWidth = mutation and 110 or (CASE_RUNTIME.INV_CELL_W - 12)
		local rarityWidth = math.clamp(math.ceil(measured.X) + 16, 50, rarityMaxWidth)
		rarityBadge.Size = UDim2.fromOffset(rarityWidth, 20)
		-- На карточках с мутацией текст редкости ужимается, а не обрезается.
		if mutation then
			rarityBadge.TextScaled = true
			local rarityTextSize = Instance.new("UITextSizeConstraint") rarityTextSize.MinTextSize = 8 rarityTextSize.MaxTextSize = 11 rarityTextSize.Parent = rarityBadge
		end
		rarityBadge.TextTruncate = Enum.TextTruncate.AtEnd rarityBadge.ZIndex = 39 rarityBadge.Parent = card
		CASE_RUNTIME.addCorner(rarityBadge, 5)
		local rarityStroke = CASE_RUNTIME.addStroke(rarityBadge, rColor:Lerp(Color3.new(1, 1, 1), .25), 1.3, .08)
		if isUltra then
			rarityBadge.BackgroundColor3 = Color3.fromRGB(49, 17, 66)
			rarityBadge.TextColor3 = Color3.fromRGB(255, 242, 253)
			rarityStroke.Color = Color3.fromRGB(255, 218, 155)
			rarityStroke.Thickness = 1.5
		end
		-- один ненавязчивый акцент редкости/мутации на всю карточку
		local cardStroke = CASE_RUNTIME.addStroke(card, cardColor, 1.7, 0.06)
		if isUltra then
			cardStroke.Color = Color3.new(1, 1, 1)
			cardStroke.Thickness = 2.5
			local rim = Instance.new("UIGradient")
			rim.Color = ColorSequence.new({ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 222, 158)), ColorSequenceKeypoint.new(.34, Color3.fromRGB(242, 139, 255)), ColorSequenceKeypoint.new(.7, Color3.fromRGB(168, 91, 235)), ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 211, 154))})
			rim.Rotation = 35 rim.Parent = cardStroke
			local background = Instance.new("UIGradient")
			background.Color = ColorSequence.new({ColorSequenceKeypoint.new(0, Color3.fromRGB(27, 13, 47)), ColorSequenceKeypoint.new(.38, Color3.fromRGB(76, 25, 105)), ColorSequenceKeypoint.new(.68, Color3.fromRGB(31, 16, 55)), ColorSequenceKeypoint.new(1, Color3.fromRGB(17, 13, 31))})
			background.Rotation = 90 background.Parent = card
		else
			CASE_RUNTIME.addGradient(card, Color3.fromRGB(255, 255, 255), Color3.fromRGB(160, 181, 191), 90)
		end

		local cardNormalBg = isUltra and Color3.new(1, 1, 1) or Color3.fromRGB(8, 15, 29):Lerp(rColor, .10)
		local cardHoverBg = isUltra and Color3.fromRGB(255, 236, 255) or cardNormalBg:Lerp(cardColor, 0.14)
		card.BackgroundColor3 = cardNormalBg
		-- Мягкая подсветка при наведении без изменения размеров и положения сетки.
		local hoverLight = Instance.new("Frame")
		hoverLight.Name = "CardHoverLight" hoverLight.Size = UDim2.fromScale(1, 1)
		hoverLight.BackgroundColor3 = isUltra and Color3.fromRGB(245, 188, 255) or rColor:Lerp(Color3.new(1, 1, 1), .35)
		hoverLight.BackgroundTransparency = 1 hoverLight.BorderSizePixel = 0
		hoverLight.Active = false hoverLight.ZIndex = 38 hoverLight.Parent = card
		CASE_RUNTIME.addCorner(hoverLight, 12)
		local hoverFade = Instance.new("UIGradient") hoverFade.Rotation = 90
		hoverFade.Transparency = NumberSequence.new({NumberSequenceKeypoint.new(0, .2), NumberSequenceKeypoint.new(.45, .5), NumberSequenceKeypoint.new(1, 1)})
		hoverFade.Parent = hoverLight
		local normalThickness = isUltra and 2.5 or 1.7
		local hoverTween = TweenInfo.new(.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		card.MouseEnter:Connect(function()
			CASE_RUNTIME.TweenService:Create(card, hoverTween, {BackgroundColor3 = cardHoverBg}):Play()
			CASE_RUNTIME.TweenService:Create(cardStroke, hoverTween, {Transparency = 0, Thickness = normalThickness + .7}):Play()
			CASE_RUNTIME.TweenService:Create(hoverLight, hoverTween, {BackgroundTransparency = .72}):Play()
		end)
		card.MouseLeave:Connect(function()
			CASE_RUNTIME.TweenService:Create(card, hoverTween, {BackgroundColor3 = cardNormalBg}):Play()
			CASE_RUNTIME.TweenService:Create(cardStroke, hoverTween, {Transparency = .06, Thickness = normalThickness}):Play()
			CASE_RUNTIME.TweenService:Create(hoverLight, hoverTween, {BackgroundTransparency = 1}):Play()
		end)
		-- клик по карточке — карточка скина (детали), как раньше
		card.Activated:Connect(function()
			CASE_RUNTIME.showSkinDetails(item, item.CaseId, nil)
		end)

		-- Ледяной блик на верхней грани, без PNG и без перекрытия картинки.
		local ice = Instance.new("Frame")
		ice.Name = "CardFrostHighlight" ice.BackgroundColor3 = Color3.fromRGB(213, 243, 255)
		ice.BackgroundTransparency = .55 ice.BorderSizePixel = 0 ice.Active = false
		ice.Position = UDim2.fromOffset(12, 2) ice.Size = UDim2.new(1, -24, 0, 2)
		ice.ZIndex = 38 ice.Parent = card CASE_RUNTIME.addCorner(ice, 2)
		local iceFade = Instance.new("UIGradient")
		iceFade.Transparency = NumberSequence.new({NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(.5, 0), NumberSequenceKeypoint.new(1, 1)})
		iceFade.Parent = ice

		-- Мягкое внутреннее цветное свечение; изображение оружия остаётся сверху.
		if isUltra then
			-- Полноразмерная мягкая вуаль: без отдельных круглых слоёв.
			local glow = Instance.new("Frame")
			glow.Name = "UltraGlow" glow.Size = UDim2.fromScale(1, 1)
			glow.BackgroundColor3 = Color3.new(1, 1, 1) glow.BackgroundTransparency = .27
			glow.BorderSizePixel = 0 glow.Active = false glow.ZIndex = 38 glow.Parent = card
			CASE_RUNTIME.addCorner(glow, 12)
			local light = Instance.new("UIGradient") light.Rotation = 90
			light.Color = ColorSequence.new({ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 216, 166)), ColorSequenceKeypoint.new(.35, Color3.fromRGB(226, 145, 255)), ColorSequenceKeypoint.new(.65, Color3.fromRGB(177, 95, 234)), ColorSequenceKeypoint.new(1, Color3.fromRGB(94, 44, 140))})
			light.Transparency = NumberSequence.new({NumberSequenceKeypoint.new(0, .95), NumberSequenceKeypoint.new(.16, .70), NumberSequenceKeypoint.new(.36, .24), NumberSequenceKeypoint.new(.58, .58), NumberSequenceKeypoint.new(.82, .95), NumberSequenceKeypoint.new(1, 1)})
			light.Parent = glow
		else
			for layer = 1, 6 do
				-- Полноразмерные градиенты, а не видимые круглые пятна.
				local glow = Instance.new("Frame")
				glow.Name = "RarityAura" .. layer
				glow.Position = UDim2.fromScale(0, 0)
				glow.Size = UDim2.fromScale(1, 1)
				glow.BackgroundColor3 = rColor glow.BackgroundTransparency = .82
				glow.BorderSizePixel = 0 glow.ZIndex = 37 glow.Active = false glow.Parent = card
				CASE_RUNTIME.addCorner(glow, 12)
				local fade = Instance.new("UIGradient")
				fade.Rotation = layer % 2 == 0 and 90 or 0
				if layer % 2 == 0 then
					fade.Transparency = NumberSequence.new({NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(.20, .62), NumberSequenceKeypoint.new(.38, .1), NumberSequenceKeypoint.new(.55, .4), NumberSequenceKeypoint.new(.80, .95), NumberSequenceKeypoint.new(1, 1)})
				else
					fade.Transparency = NumberSequence.new({NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(.22, .8), NumberSequenceKeypoint.new(.5, .12), NumberSequenceKeypoint.new(.78, .8), NumberSequenceKeypoint.new(1, 1)})
				end
				fade.Parent = glow
			end
		end

		-- Перелив на весь фон карточки: края совпадают с карточкой и плавно исчезают.
		-- Никаких локальных круглых слоёв и видимой геометрической границы.
		if mutation then
			local aura = Instance.new("Frame") aura.Name = "MutationAura"
			aura.Position = UDim2.fromScale(0, 0) aura.Size = UDim2.fromScale(1, 1)
			aura.BackgroundColor3 = mutation.Id == "Light" and Color3.fromRGB(255, 220, 120)
				or mutation.Id == "Dark" and Color3.fromRGB(180, 105, 255)
				or mutation.Color:Lerp(Color3.new(1, 1, 1), .12)
			aura.BackgroundTransparency = .67 aura.BorderSizePixel = 0 aura.Active = false
			aura.ZIndex = 38 aura.Parent = card CASE_RUNTIME.addCorner(aura, 12)
			local fade = Instance.new("UIGradient") fade.Name = "MutationAuraFade"
			fade.Rotation = 90
			fade.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, .15),
				NumberSequenceKeypoint.new(.25, .30),
				NumberSequenceKeypoint.new(.60, .65),
				NumberSequenceKeypoint.new(1, 1),
			})
			fade.Parent = aura
		end

		-- Вписываем спрайт целиком: никакого увеличения с обрезкой по краям.
		local iconArea = Instance.new("Frame")
		iconArea.Name = "SkinIconArea" iconArea.BackgroundTransparency = 1 iconArea.BorderSizePixel = 0
		iconArea.Size = UDim2.new(1, -12, 0, CASE_RUNTIME.INV_ICON_H)
		iconArea.Position = UDim2.fromOffset(6, CASE_RUNTIME.INV_ICON_Y)
		iconArea.ClipsDescendants = true iconArea.Active = false iconArea.ZIndex = 38 iconArea.Parent = card
		local skinImage = CASE_RUNTIME.addSkinImage(iconArea, item, item.CaseId,
			UDim2.fromScale(1, 1), UDim2.fromScale(0, 0), 39, true)
		skinImage.ScaleType = Enum.ScaleType.Fit

		-- Бейдж мутации занимает только верхнюю строку и скрыт у обычных скинов.
		local badge = Instance.new("Frame") badge.Name = "MutationBadge"
		badge.AnchorPoint = Vector2.new(1, 0) badge.Position = UDim2.new(1, -4, 0, 3)
		badge.BackgroundTransparency = .18 badge.BorderSizePixel = 0
		badge.Active = false badge.ZIndex = 40 badge.Visible = mutation ~= nil badge.Parent = card
		CASE_RUNTIME.addCorner(badge, 5)
		if mutation then
			local palette = {
				Light = {Color3.fromRGB(105, 66, 16), Color3.fromRGB(255, 215, 90)},
				Dark = {Color3.fromRGB(67, 25, 108), Color3.fromRGB(185, 95, 255)},
				Holy = {Color3.fromRGB(71, 50, 14), Color3.fromRGB(255, 203, 73)},
				Impulsive = {Color3.fromRGB(73, 28, 25), Color3.fromRGB(255, 111, 84)},
				Rainbow = {Color3.fromRGB(58, 26, 71), Color3.fromRGB(255, 132, 224)},
				Unknown = {Color3.fromRGB(14, 61, 62), Color3.fromRGB(90, 242, 218)},
			}
			local colors = palette[tostring(mutation.Id or "")] or {Color3.fromRGB(28, 44, 59), mutation.Color:Lerp(Color3.new(1, 1, 1), .3)}
			local mutationName = tostring(mutation.Name or "")
			if mutationName == "" then mutationName = "Мутация" end
			local plainText = mutationName
			local textWidth = game:GetService("TextService"):GetTextSize(plainText, 10, CASE_RUNTIME.FONT_BOLD, Vector2.new(1000, 18)).X
			badge.Size = UDim2.fromOffset(math.min(CASE_RUNTIME.INV_CELL_W - rarityWidth - 18, math.max(60, math.ceil(textWidth) + 14)), 19)
			badge.BackgroundColor3 = Color3.new(1, 1, 1)
			CASE_RUNTIME.addGradient(badge, colors[1]:Lerp(colors[2], .18), colors[1]:Lerp(Color3.new(0, 0, 0), .22), 90)
			CASE_RUNTIME.addStroke(badge, colors[2], .8, .16)
			local label = Instance.new("TextLabel") label.Name = "MutationText"
			label.Position = UDim2.fromOffset(4, 1) label.Size = UDim2.new(1, -8, 1, -2)
			label.BackgroundTransparency = 1 label.Font = CASE_RUNTIME.FONT_BOLD label.TextScaled = true
			label.TextColor3 = Color3.fromRGB(255, 252, 246)
			label.Text = mutationName
			label.TextXAlignment = Enum.TextXAlignment.Center label.TextYAlignment = Enum.TextYAlignment.Center
			label.ZIndex = 41 label.Parent = badge
			local constraint = Instance.new("UITextSizeConstraint") constraint.MinTextSize = 7 constraint.MaxTextSize = 11 constraint.Parent = label
		end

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
		nameLbl.TextColor3 = isUltra and Color3.fromRGB(255, 229, 251) or rColor:Lerp(Color3.new(1, 1, 1), .26)
		nameLbl.TextTruncate = Enum.TextTruncate.AtEnd
		nameLbl.Text = CASE_RUNTIME.inventoryDisplayUpper(item.Name)
		nameLbl.ZIndex = 39
		nameLbl.Parent = card
		local nameLimit = Instance.new("UITextSizeConstraint")
		nameLimit.Name = "NameSizeLimit"
		nameLimit.MinTextSize = 9
		nameLimit.MaxTextSize = 13
		nameLimit.Parent = nameLbl

		-- 3) одна компактная строка: редкость • износ • мутация (цвет = акцент)
		local subParts = { tostring(item.Rarity or "—") }
		if wear then
			local wearNames = {FN="Заводское состояние", MW="Немного изношено", FT="После полевых испытаний", WW="Поношенное", BS="Закалённое в боях"}
			table.insert(subParts, wearNames[wear.Id] or wear.Name or wear.Short)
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
		subLbl.Text = table.concat(subParts, " / ")
		subLbl.TextColor3 = cardColor:Lerp(Color3.new(1, 1, 1), .22)
		subLbl.ZIndex = 39
		subLbl.Parent = card
		local subLimit = Instance.new("UITextSizeConstraint")
		subLimit.Name = "SubSizeLimit"
		subLimit.MinTextSize = 7
		subLimit.MaxTextSize = 11
		subLimit.Parent = subLbl

		-- 4) единственное место с ценой — кнопка быстрой продажи
		local sellBtn = Instance.new("TextButton")
		sellBtn.Name = "SellButton"
		sellBtn.Size = UDim2.new(1, -16, 0, CASE_RUNTIME.INV_BTN_H)
		sellBtn.Position = UDim2.new(0, 8, 0, CASE_RUNTIME.INV_BTN_Y)
		sellBtn.BackgroundColor3 = rColor
		sellBtn.BorderSizePixel = 0
		sellBtn.AutoButtonColor = false
		sellBtn.Font = CASE_RUNTIME.FONT_BOLD
		sellBtn.TextSize = 12
		sellBtn.TextTruncate = Enum.TextTruncate.AtEnd
		sellBtn.TextColor3 = Color3.new(1, 1, 1)
		sellBtn.TextStrokeColor3 = Color3.fromRGB(7, 12, 22) sellBtn.TextStrokeTransparency = .78
		sellBtn.Text = "ПРОДАТЬ   " .. CASE_RUNTIME.formatCompactMoney(item.Price) .. "$"
		sellBtn.ZIndex = 40
		sellBtn.Parent = card
		CASE_RUNTIME.addCorner(sellBtn, 6)
		CASE_RUNTIME.addStroke(sellBtn, rColor:Lerp(Color3.new(1, 1, 1), .22), 1, .15)
		if CASE_RUNTIME.MobileUI.IsMobile() then -- [MOBILE] карточка: название в одну строку без наезда на редкость, кнопка продажи выше для пальца
			nameLbl.TextWrapped = false
			nameLbl.Position = UDim2.new(0, CASE_RUNTIME.INV_CARD_PAD, 0, 118)
			nameLbl.Size = UDim2.new(1, -CASE_RUNTIME.INV_CARD_PAD * 2, 0, 14)
			subLbl.Position = UDim2.new(0, CASE_RUNTIME.INV_CARD_PAD, 0, 134)
			subLbl.Size = UDim2.new(1, -CASE_RUNTIME.INV_CARD_PAD * 2, 0, 12)
			sellBtn.Position = UDim2.new(0, 8, 0, 148)
			sellBtn.Size = UDim2.new(1, -16, 0, 28)
		end
		local shine = Instance.new("Frame")
		shine.Name = "SaleButtonShine" shine.Size = UDim2.new(1, -16, 0, 1)
		shine.Position = UDim2.fromOffset(8, 3) shine.BackgroundColor3 = Color3.new(1, 1, 1)
		shine.BackgroundTransparency = .58 shine.BorderSizePixel = 0 shine.Active = false
		shine.ZIndex = 41 shine.Parent = sellBtn CASE_RUNTIME.addCorner(shine, 2)
		if isUltra then
			-- Градиент на отдельном фоне, чтобы не окрашивать надпись и цену.
			sellBtn.BackgroundTransparency = 1
			sellBtn.TextStrokeTransparency = .35
			local surface = Instance.new("Frame")
			surface.Name = "UltraSaleSurface" surface.Size = sellBtn.Size surface.Position = sellBtn.Position
			surface.BackgroundColor3 = Color3.new(1, 1, 1) surface.BorderSizePixel = 0
			surface.Active = false surface.ZIndex = 39 surface.Parent = card
			CASE_RUNTIME.addCorner(surface, 6)
			local gradient = Instance.new("UIGradient")
			gradient.Color = ColorSequence.new({ColorSequenceKeypoint.new(0, Color3.fromRGB(111, 38, 153)), ColorSequenceKeypoint.new(.32, Color3.fromRGB(181, 66, 196)), ColorSequenceKeypoint.new(.5, Color3.fromRGB(223, 148, 204)), ColorSequenceKeypoint.new(.68, Color3.fromRGB(181, 66, 196)), ColorSequenceKeypoint.new(1, Color3.fromRGB(111, 38, 153))})
			gradient.Parent = surface
			sellBtn.MouseEnter:Connect(function() CASE_RUNTIME.TweenService:Create(surface, TweenInfo.new(.15), {BackgroundColor3 = Color3.fromRGB(255, 232, 255)}):Play() end)
			sellBtn.MouseLeave:Connect(function() CASE_RUNTIME.TweenService:Create(surface, TweenInfo.new(.15), {BackgroundColor3 = Color3.new(1, 1, 1)}):Play() end)
			-- Один общий цикл на все карточки; обновляем только видимые в прокрутке.
			if not CASE_RUNTIME.ultraSaleGradients then
				CASE_RUNTIME.ultraSaleGradients = setmetatable({}, {__mode = "k"})
				local elapsed = 0
				game:GetService("RunService").RenderStepped:Connect(function(dt)
					elapsed = elapsed + dt
					if elapsed < 1/24 then return end
					elapsed = 0
					if not CASE_RUNTIME.invModal.Visible then return end
					local viewport = CASE_RUNTIME.invContainer
					local top, bottom = viewport.AbsolutePosition.Y, viewport.AbsolutePosition.Y + viewport.AbsoluteSize.Y
					local offset = math.sin(os.clock() * .65) * .35
					for g, c in pairs(CASE_RUNTIME.ultraSaleGradients) do
						if g.Parent and c.Parent and c.AbsolutePosition.Y + c.AbsoluteSize.Y > top and c.AbsolutePosition.Y < bottom then
							g.Offset = Vector2.new(offset, 0)
						end
					end
				end)
			end
			CASE_RUNTIME.ultraSaleGradients[gradient] = card
		else
			CASE_RUNTIME.addGradient(sellBtn, Color3.fromRGB(255, 255, 255), Color3.fromRGB(215, 225, 235), 90)
			CASE_RUNTIME.bindHover(sellBtn, rColor, rColor:Lerp(Color3.new(1, 1, 1), .17))
		end
		sellBtn.Activated:Connect(function()
			CASE_RUNTIME.InventoryEvent:FireServer("SellOne", item.Uid)
		end)
	end

	-- CanvasSize остаётся нулевым: AutomaticCanvasSize учитывает сетку и отступы.
	CASE_RUNTIME.inventoryListCacheKey = inventoryCacheKey
	CASE_RUNTIME.inventoryListBuilt = true
end

-- Хранилище: отдельный слой внутри инвентаря, без изменения его сетки и продажи.
CASE_RUNTIME.Vault = {items = {}, selected = {}, mode = "list", pending = false}
do
	local V = CASE_RUNTIME.Vault
	-- Атлас сейфов: стартовый, премиум и элитный, ячейки 512 × 512.
	V.atlasImage = "rbxassetid://76795207636031"
	local function button(parent, text, pos, size, color, z)
		local b = Instance.new("TextButton") b.Text = text b.Position = pos b.Size = size
		b.Name = "VaultButton" b.BackgroundColor3 = color b.BorderSizePixel = 0
		b.Font = CASE_RUNTIME.FONT_BOLD b.TextSize = 13 b.TextColor3 = Color3.fromRGB(244, 249, 255)
		b.AutoButtonColor = false b.ZIndex = z b.Parent = parent
		CASE_RUNTIME.addCorner(b, 8) CASE_RUNTIME.addStroke(b, Color3.fromRGB(123, 183, 210), 1, .35)
		CASE_RUNTIME.bindHover(b, color, color:Lerp(Color3.new(1, 1, 1), .18))
		return b
	end
	local function label(parent, text, pos, size, fontSize, z)
		local l = Instance.new("TextLabel") l.BackgroundTransparency = 1 l.BorderSizePixel = 0
		l.Position = pos l.Size = size l.Font = CASE_RUNTIME.FONT_BOLD l.TextSize = fontSize
		l.TextColor3 = Color3.fromRGB(239, 247, 255) l.Text = text l.ZIndex = z l.Parent = parent
		l.TextXAlignment = Enum.TextXAlignment.Left l.TextTruncate = Enum.TextTruncate.AtEnd
		return l
	end
	-- Иконка сейфа рисуется обычными 2D-элементами; никаких внешних ассетов.
	local function safeIcon(parent, position, size, z, locked)
		local root = Instance.new("Frame") root.Name = "VaultIcon" root.Position = position root.Size = size
		root.BackgroundColor3 = locked and Color3.fromRGB(43, 67, 85) or Color3.fromRGB(38, 104, 128)
		root.BorderSizePixel = 0 root.Active = false root.ZIndex = z root.Parent = parent
		CASE_RUNTIME.addCorner(root, 8)
		CASE_RUNTIME.addStroke(root, locked and Color3.fromRGB(103, 128, 146) or Color3.fromRGB(249, 206, 121), 1.5, .1)
		CASE_RUNTIME.addGradient(root, Color3.fromRGB(235, 249, 255), Color3.fromRGB(85, 143, 164), 90)
		local door = Instance.new("Frame") door.Name = "SafeDoor" door.Position = UDim2.fromScale(.15, .13) door.Size = UDim2.fromScale(.7, .74)
		door.BackgroundColor3 = locked and Color3.fromRGB(34, 53, 71) or Color3.fromRGB(14, 60, 77)
		door.BorderSizePixel = 0 door.Active = false door.ZIndex = z + 1 door.Parent = root
		CASE_RUNTIME.addCorner(door, 5) CASE_RUNTIME.addStroke(door, Color3.fromRGB(159, 208, 222), 1, .3)
		local dial = Instance.new("Frame") dial.Name = "SafeDial" dial.AnchorPoint = Vector2.new(.5, .5)
		dial.Position = UDim2.fromScale(.5, .5) dial.Size = UDim2.fromScale(.4, .4)
		dial.BackgroundColor3 = locked and Color3.fromRGB(114, 138, 149) or Color3.fromRGB(242, 200, 115)
		dial.BorderSizePixel = 0 dial.Active = false dial.ZIndex = z + 2 dial.Parent = door CASE_RUNTIME.addCorner(dial, 100)
		local center = Instance.new("Frame") center.AnchorPoint = Vector2.new(.5, .5) center.Position = UDim2.fromScale(.5, .5)
		center.Size = UDim2.fromScale(.35, .35) center.BackgroundColor3 = Color3.fromRGB(29, 74, 87)
		center.BorderSizePixel = 0 center.Active = false center.ZIndex = z + 3 center.Parent = dial CASE_RUNTIME.addCorner(center, 100)
		return root
	end
	local function safeArt(parent, index, pos, size, z)
		if V.atlasImage == "" then return safeIcon(parent, pos, size, z, index ~= 1) end
		local icon = Instance.new("ImageLabel") icon.Name = "VaultArtwork"
		icon.BackgroundTransparency = 1 icon.BorderSizePixel = 0 icon.Active = false
		icon.Position = pos icon.Size = size icon.ScaleType = Enum.ScaleType.Fit
		icon.Image = V.atlasImage icon.ImageRectSize = Vector2.new(512, 512)
		icon.ImageRectOffset = index == 1 and Vector2.new(0, 0) or index == 2 and Vector2.new(512, 0) or Vector2.new(0, 512)
		icon.ZIndex = z icon.Parent = parent
		icon:SetAttribute("NoAutoIcon", true)
		return icon
	end
	V.entry = button(CASE_RUNTIME.invHeader, "", UDim2.fromOffset(330, 8), UDim2.fromOffset(150, 34), Color3.fromRGB(19, 71, 93), 40)
	V.entry.BackgroundTransparency = 1
	local entryFace = Instance.new("Frame") entryFace.Name = "VaultEntryFace" entryFace.Size = UDim2.fromScale(1, 1)
	entryFace.BackgroundColor3 = Color3.new(1, 1, 1) entryFace.BorderSizePixel = 0 entryFace.Active = false entryFace.ZIndex = 40 entryFace.Parent = V.entry
	entryFace.AnchorPoint = Vector2.new(.5, .5) entryFace.Position = UDim2.fromScale(.5, .5)
	CASE_RUNTIME.addCorner(entryFace, 8)
	local entryGradient = CASE_RUNTIME.addGradient(entryFace, Color3.fromRGB(35, 120, 158), Color3.fromRGB(12, 55, 91), 20)
	entryGradient.Color = ColorSequence.new({ColorSequenceKeypoint.new(0, Color3.fromRGB(16, 67, 105)), ColorSequenceKeypoint.new(.38, Color3.fromRGB(43, 132, 167)), ColorSequenceKeypoint.new(.52, Color3.fromRGB(103, 184, 190)), ColorSequenceKeypoint.new(.66, Color3.fromRGB(38, 122, 160)), ColorSequenceKeypoint.new(1, Color3.fromRGB(16, 67, 105))})
	entryGradient.Offset = Vector2.new(-.2, 0)
	local sweep = Instance.new("Frame") sweep.Name = "VaultEntrySweep" sweep.Size = UDim2.fromScale(1, 1)
	sweep.BackgroundColor3 = Color3.fromRGB(255, 218, 140) sweep.BackgroundTransparency = .48
	sweep.BorderSizePixel = 0 sweep.Active = false sweep.ZIndex = 41 sweep.Parent = entryFace CASE_RUNTIME.addCorner(sweep, 8)
	local sweepFade = Instance.new("UIGradient") sweepFade.Rotation = 0
	sweepFade.Transparency = NumberSequence.new({NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(.38, 1), NumberSequenceKeypoint.new(.5, .3), NumberSequenceKeypoint.new(.62, 1), NumberSequenceKeypoint.new(1, 1)})
	sweepFade.Offset = Vector2.new(-.45, 0) sweepFade.Parent = sweep
	local sweepTween = CASE_RUNTIME.TweenService:Create(sweepFade, TweenInfo.new(3.5, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {Offset = Vector2.new(.45, 0)})
	local entryShimmer = CASE_RUNTIME.TweenService:Create(entryGradient, TweenInfo.new(3.2, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {Offset = Vector2.new(.2, 0)})
	CASE_RUNTIME.invModal:GetPropertyChangedSignal("Visible"):Connect(function()
		if CASE_RUNTIME.invModal.Visible then entryShimmer:Play() sweepTween:Play() else entryShimmer:Cancel() sweepTween:Cancel() entryGradient.Offset = Vector2.new(-.2, 0) sweepFade.Offset = Vector2.new(-.45, 0) end
	end)
	CASE_RUNTIME.addStroke(entryFace, Color3.fromRGB(255, 222, 151), 1.7, .02)
	local entryScale = Instance.new("UIScale") entryScale.Name = "VaultEntryScale" entryScale.Parent = V.entry
	safeArt(V.entry, 1, UDim2.fromOffset(6, 4), UDim2.fromOffset(26, 26), 41)
	local entryText = label(V.entry, "ХРАНИЛИЩЕ", UDim2.fromOffset(34, 0), UDim2.new(1, -38, 1, 0), 12, 42)
	entryText.TextColor3 = Color3.fromRGB(255, 244, 216)
	V.entry.MouseEnter:Connect(function()
		CASE_RUNTIME.TweenService:Create(entryFace, TweenInfo.new(.2), {BackgroundColor3 = Color3.fromRGB(230, 248, 255)}):Play()
		CASE_RUNTIME.TweenService:Create(entryScale, TweenInfo.new(.2), {Scale = 1.03}):Play()
	end)
	V.entry.MouseLeave:Connect(function()
		CASE_RUNTIME.TweenService:Create(entryFace, TweenInfo.new(.2), {BackgroundColor3 = Color3.new(1, 1, 1)}):Play()
		CASE_RUNTIME.TweenService:Create(entryScale, TweenInfo.new(.2), {Scale = 1}):Play()
	end)
	V.entry.MouseButton1Down:Connect(function() CASE_RUNTIME.TweenService:Create(entryScale, TweenInfo.new(.12), {Scale = .96}):Play() end)
	V.entry.MouseButton1Up:Connect(function() CASE_RUNTIME.TweenService:Create(entryScale, TweenInfo.new(.16), {Scale = 1}):Play() end)
	V.panel = Instance.new("Frame") V.panel.Name = "VaultPanel"
	V.panel.Size = UDim2.fromScale(1, 1) V.panel.BackgroundColor3 = Color3.new(1, 1, 1)
	V.panel.BorderSizePixel = 0 V.panel.Visible = false V.panel.ZIndex = 50 V.panel.Parent = CASE_RUNTIME.invModal
	V.panel:SetAttribute("UIThemeStyled", true) CASE_RUNTIME.addCorner(V.panel, 16)
	CASE_RUNTIME.addGradient(V.panel, Color3.fromRGB(22, 57, 96), Color3.fromRGB(4, 17, 38), 90)
	CASE_RUNTIME.addStroke(V.panel, Color3.fromRGB(242, 207, 137), 2, .06)
	-- Плавная полноразмерная вуаль на фоне; без кругов и отдельных пятен.
	V.ambient = Instance.new("Frame") V.ambient.Name = "VaultAmbient"
	V.ambient.Size = UDim2.fromScale(1, 1) V.ambient.BackgroundColor3 = Color3.fromRGB(66, 169, 200)
	V.ambient.BackgroundTransparency = .68 V.ambient.BorderSizePixel = 0 V.ambient.Active = false
	V.ambient.ZIndex = 50 V.ambient.Parent = V.panel CASE_RUNTIME.addCorner(V.ambient, 16)
	local ambientGradient = Instance.new("UIGradient") ambientGradient.Rotation = 90
	ambientGradient.Transparency = NumberSequence.new({NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(.25, .7), NumberSequenceKeypoint.new(.50, .18), NumberSequenceKeypoint.new(.75, .7), NumberSequenceKeypoint.new(1, 1)})
	ambientGradient.Offset = Vector2.new(0, -.22) ambientGradient.Parent = V.ambient
	local ambientTween = CASE_RUNTIME.TweenService:Create(ambientGradient, TweenInfo.new(5, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {Offset = Vector2.new(0, .22)})
	local goldAmbient = Instance.new("Frame") goldAmbient.Name = "VaultGoldAmbient" goldAmbient.Size = UDim2.fromScale(1, 1)
	goldAmbient.BackgroundColor3 = Color3.fromRGB(230, 177, 101) goldAmbient.BackgroundTransparency = .82
	goldAmbient.BorderSizePixel = 0 goldAmbient.Active = false goldAmbient.ZIndex = 50 goldAmbient.Parent = V.panel CASE_RUNTIME.addCorner(goldAmbient, 16)
	local goldFade = Instance.new("UIGradient") goldFade.Rotation = 0
	goldFade.Transparency = NumberSequence.new({NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(.32, .8), NumberSequenceKeypoint.new(.5, .32), NumberSequenceKeypoint.new(.68, .8), NumberSequenceKeypoint.new(1, 1)})
	goldFade.Offset = Vector2.new(-.25, 0) goldFade.Parent = goldAmbient
	local goldTween = CASE_RUNTIME.TweenService:Create(goldFade, TweenInfo.new(7, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {Offset = Vector2.new(.25, 0)})
	local function updateAmbientMotion()
		if V.panel.Visible and CASE_RUNTIME.invModal.Visible then
			ambientTween:Play() goldTween:Play()
		else
			ambientTween:Cancel() goldTween:Cancel()
			ambientGradient.Offset = Vector2.new(0, -.22) goldFade.Offset = Vector2.new(-.25, 0)
		end
	end
	V.panel:GetPropertyChangedSignal("Visible"):Connect(updateAmbientMotion)
	CASE_RUNTIME.invModal:GetPropertyChangedSignal("Visible"):Connect(updateAmbientMotion)
	V.scale = Instance.new("UIScale") V.scale.Parent = V.panel
	V.titleIcon = safeArt(V.panel, 1, UDim2.fromOffset(22, 11), UDim2.fromOffset(51, 51), 53)
	V.title = label(V.panel, "ХРАНИЛИЩЕ", UDim2.fromOffset(82, 12), UDim2.fromOffset(620, 32), 22, 52)
	V.close = button(V.panel, "X", UDim2.new(1, -52, 0, 12), UDim2.fromOffset(36, 34), Color3.fromRGB(173, 45, 61), 53)
	V.summary = label(V.panel, "", UDim2.fromOffset(82, 44), UDim2.new(1, -388, 0, 26), 12, 52)
	V.summary.TextColor3 = Color3.fromRGB(255, 224, 162)
	V.summary.BackgroundColor3 = Color3.fromRGB(14, 49, 72) V.summary.BackgroundTransparency = .08
	CASE_RUNTIME.addCorner(V.summary, 6) CASE_RUNTIME.addStroke(V.summary, Color3.fromRGB(237, 198, 122), 1.2, .25)
	local summaryPad = Instance.new("UIPadding") summaryPad.PaddingLeft = UDim.new(0, 10) summaryPad.Parent = V.summary
	V.status = label(V.panel, "", UDim2.fromOffset(24, 76), UDim2.new(1, -48, 0, 20), 12, 52)
	V.status.TextColor3 = Color3.fromRGB(221, 245, 252)
	V.status.Position = UDim2.fromOffset(24, 75) V.status.Size = UDim2.fromOffset(290, 25)
	V.status.BackgroundColor3 = Color3.fromRGB(12, 64, 78) V.status.BackgroundTransparency = .15
	V.status.ZIndex = 58 V.status.Visible = false
	CASE_RUNTIME.addCorner(V.status, 7) CASE_RUNTIME.addStroke(V.status, Color3.fromRGB(104, 199, 207), 1, .28)
	local statusPadding = Instance.new("UIPadding") statusPadding.PaddingLeft = UDim.new(0, 10) statusPadding.PaddingRight = UDim.new(0, 10) statusPadding.Parent = V.status
	local noticeGeneration = 0
	V.status:GetPropertyChangedSignal("Text"):Connect(function()
		noticeGeneration += 1
		local generation = noticeGeneration
		if V.status.Text == "" then V.status.Visible = false return end
		V.status.Visible = true V.status.TextTransparency = 1 V.status.BackgroundTransparency = 1
		V.status.Position = UDim2.fromOffset(24, 70)
		local tween = TweenInfo.new(.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		CASE_RUNTIME.TweenService:Create(V.status, tween, {TextTransparency = 0, BackgroundTransparency = .15, Position = UDim2.fromOffset(24, 75)}):Play()
		task.delay(3.5, function()
			if generation ~= noticeGeneration then return end
			CASE_RUNTIME.TweenService:Create(V.status, TweenInfo.new(.25), {TextTransparency = 1, BackgroundTransparency = 1}):Play()
			task.delay(.25, function() if generation == noticeGeneration then V.status.Visible = false end end)
		end)
	end)
	V.capacity = Instance.new("Frame") V.capacity.Name = "VaultCapacity"
	V.capacity.Position = UDim2.new(1, -270, 0, 51) V.capacity.Size = UDim2.fromOffset(235, 31)
	V.capacity.BackgroundColor3 = Color3.fromRGB(9, 35, 54) V.capacity.BackgroundTransparency = .18
	V.capacity.BorderSizePixel = 0 V.capacity.ZIndex = 52 V.capacity.Parent = V.panel
	CASE_RUNTIME.addCorner(V.capacity, 7) CASE_RUNTIME.addStroke(V.capacity, Color3.fromRGB(154, 218, 231), 1.2, .2)
	V.capacityText = label(V.capacity, "ЗАПОЛНЕНИЕ   0 / 50", UDim2.fromOffset(9, 2), UDim2.fromOffset(217, 15), 11, 53)
	V.capacityText.TextColor3 = Color3.fromRGB(237, 245, 247)
	local track = Instance.new("Frame") track.Position = UDim2.fromOffset(9, 20) track.Size = UDim2.fromOffset(217, 7)
	track.BackgroundColor3 = Color3.fromRGB(8, 31, 51) track.BorderSizePixel = 0 track.ZIndex = 52 track.Parent = V.capacity CASE_RUNTIME.addCorner(track, 4)
	V.fill = Instance.new("Frame") V.fill.Size = UDim2.fromScale(0, 1) V.fill.BackgroundColor3 = Color3.new(1, 1, 1)
	V.fill.BorderSizePixel = 0 V.fill.ZIndex = 53 V.fill.Parent = track CASE_RUNTIME.addCorner(V.fill, 4)
	CASE_RUNTIME.addGradient(V.fill, Color3.fromRGB(255, 236, 169), Color3.fromRGB(242, 165, 59), 90)
	V.scroll = Instance.new("ScrollingFrame") V.scroll.Name = "VaultGrid"
	V.scroll.Position = UDim2.fromOffset(20, 102) V.scroll.Size = UDim2.new(1, -40, 1, -166)
	V.scroll.BackgroundTransparency = 1 V.scroll.BorderSizePixel = 0 V.scroll.ClipsDescendants = true
	V.scroll.ScrollBarThickness = 5 V.scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	V.scroll.CanvasSize = UDim2.fromOffset(0, 0) V.scroll.ScrollingDirection = Enum.ScrollingDirection.Y
	V.scroll.ZIndex = 51 V.scroll.Parent = V.panel
	local pad = Instance.new("UIPadding") pad.PaddingLeft = UDim.new(0, 4) pad.PaddingTop = UDim.new(0, 4) pad.PaddingBottom = UDim.new(0, 4) pad.Parent = V.scroll
	local grid = Instance.new("UIGridLayout") grid.CellSize = UDim2.fromOffset(205, 146) grid.CellPadding = UDim2.fromOffset(10, 8)
	grid.FillDirectionMaxCells = 4 grid.SortOrder = Enum.SortOrder.LayoutOrder grid.Parent = V.scroll
	V.back = button(V.panel, "НАЗАД", UDim2.new(0, 22, 1, -50), UDim2.fromOffset(155, 36), Color3.fromRGB(25, 65, 86), 53)
	V.add = button(V.panel, "ДОБАВИТЬ ПРЕДМЕТЫ", UDim2.new(0, 190, 1, -50), UDim2.fromOffset(245, 36), Color3.fromRGB(22, 95, 106), 53)
	V.confirm = button(V.panel, "ВЫНУТЬ (0)", UDim2.new(1, -252, 1, -50), UDim2.fromOffset(230, 36), Color3.fromRGB(127, 82, 24), 53)
	V.confirmPulse = Instance.new("UIScale") V.confirmPulse.Name = "VaultConfirmPulse" V.confirmPulse.Parent = V.confirm
	-- Градиент на отдельной подложке: текст кнопки остаётся ярким и читаемым.
	local function polishControl(control, topColor, bottomColor, outline)
		control.BackgroundTransparency = 1 control.TextTransparency = 1
		local face = Instance.new("Frame") face.Name = "VaultControlFace"
		face.AnchorPoint = Vector2.new(.5, .5) face.Position = UDim2.fromScale(.5, .5) face.Size = UDim2.fromScale(1, 1)
		face.BackgroundColor3 = Color3.new(1, 1, 1) face.BorderSizePixel = 0 face.Active = false face.ZIndex = 54 face.Parent = control
		CASE_RUNTIME.addCorner(face, 8) CASE_RUNTIME.addGradient(face, topColor, bottomColor, 90) CASE_RUNTIME.addStroke(face, outline, 1.4, .08)
		local topShine = Instance.new("Frame") topShine.Name = "VaultControlHighlight" topShine.Position = UDim2.fromOffset(10, 3)
		topShine.Size = UDim2.new(1, -20, 0, 1) topShine.BackgroundColor3 = Color3.fromRGB(224, 250, 255)
		topShine.BackgroundTransparency = .35 topShine.BorderSizePixel = 0 topShine.Active = false topShine.ZIndex = 55 topShine.Parent = face
		local shineFade = Instance.new("UIGradient") shineFade.Transparency = NumberSequence.new({NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(.5, .05), NumberSequenceKeypoint.new(1, 1)}) shineFade.Parent = topShine
		local text = label(control, control.Text, UDim2.fromScale(0, 0), UDim2.fromScale(1, 1), 13, 55)
		text.Name = "VaultControlText" text.TextXAlignment = Enum.TextXAlignment.Center
		control:GetPropertyChangedSignal("Text"):Connect(function() text.Text = control.Text end)
		local function animate(size, color)
			CASE_RUNTIME.TweenService:Create(face, TweenInfo.new(.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {Size = size, BackgroundColor3 = color}):Play()
		end
		control.MouseEnter:Connect(function() animate(UDim2.fromScale(1, 1), Color3.fromRGB(221, 246, 255)) end)
		control.MouseLeave:Connect(function() animate(UDim2.fromScale(1, 1), Color3.new(1, 1, 1)) end)
		control.MouseButton1Down:Connect(function() animate(UDim2.fromScale(.97, .94), Color3.fromRGB(226, 239, 245)) end)
		control.MouseButton1Up:Connect(function() animate(UDim2.fromScale(1, 1), Color3.new(1, 1, 1)) end)
	end
	polishControl(V.back, Color3.fromRGB(70, 139, 164), Color3.fromRGB(18, 61, 90), Color3.fromRGB(159, 217, 232))
	polishControl(V.add, Color3.fromRGB(58, 183, 178), Color3.fromRGB(15, 91, 113), Color3.fromRGB(169, 235, 225))
	polishControl(V.confirm, Color3.fromRGB(236, 178, 92), Color3.fromRGB(151, 89, 37), Color3.fromRGB(255, 226, 160))
	V.empty = Instance.new("Frame") V.empty.Name = "VaultEmptyState" V.empty.AnchorPoint = Vector2.new(.5, .5)
	V.empty.Position = UDim2.new(.5, 0, .51, 0) V.empty.Size = UDim2.fromOffset(430, 270)
	V.empty.BackgroundColor3 = Color3.fromRGB(12, 39, 64) V.empty.BackgroundTransparency = .15
	V.empty.BorderSizePixel = 0 V.empty.Visible = false V.empty.ZIndex = 52 V.empty.Parent = V.panel
	CASE_RUNTIME.addCorner(V.empty, 14) CASE_RUNTIME.addStroke(V.empty, Color3.fromRGB(115, 173, 199), 1, .48)
	local emptyGlow = Instance.new("Frame") emptyGlow.Size = UDim2.fromScale(1, 1) emptyGlow.BackgroundColor3 = Color3.fromRGB(54, 146, 179)
	emptyGlow.BackgroundTransparency = .87 emptyGlow.BorderSizePixel = 0 emptyGlow.Active = false emptyGlow.ZIndex = 52 emptyGlow.Parent = V.empty CASE_RUNTIME.addCorner(emptyGlow, 14)
	local eg = Instance.new("UIGradient") eg.Rotation = 90 eg.Transparency = NumberSequence.new({NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(.5, .2), NumberSequenceKeypoint.new(1, 1)}) eg.Parent = emptyGlow
	safeIcon(V.empty, UDim2.new(.5, -38, 0, 24), UDim2.fromOffset(76, 76), 53, false)
	local emptyTitle = label(V.empty, "ПОКА ПУСТО", UDim2.fromOffset(15, 115), UDim2.new(1, -30, 0, 28), 17, 54) emptyTitle.TextXAlignment = Enum.TextXAlignment.Center
	local emptyHint = label(V.empty, "Добавь скины из своего инвентаря", UDim2.fromOffset(15, 147), UDim2.new(1, -30, 0, 24), 12, 54) emptyHint.TextXAlignment = Enum.TextXAlignment.Center emptyHint.TextColor3 = Color3.fromRGB(174, 207, 220)
	V.emptyAdd = button(V.empty, "ДОБАВИТЬ ПРЕДМЕТЫ", UDim2.new(.5, -125, 0, 190), UDim2.fromOffset(250, 42), Color3.fromRGB(28, 120, 126), 54)
	V.emptyAdd.Activated:Connect(function() V.setMode("add") end)
	function V.clearSelection() V.selected = {} end
	function V.countSelected() local n = 0 for _ in pairs(V.selected) do n += 1 end return n end
	function V.setMode(mode)
		V.mode = mode V.clearSelection() V.scroll.CanvasPosition = Vector2.zero
		if mode == "inside" then V.fill.Size = UDim2.fromScale(0, 1) end
		V.render()
	end
	function V.render()
		local oldY = V.scroll.CanvasPosition.Y
		V.renderSerial = (V.renderSerial or 0) + 1
		local serial = V.renderSerial
		for _, c in ipairs(V.scroll:GetChildren()) do if c:IsA("GuiObject") then c:Destroy() end end
		task.defer(function()
			if serial == V.renderSerial and V.scroll.Parent then V.scroll.CanvasPosition = Vector2.new(0, oldY) end
		end)
		local total = 0 for _, item in ipairs(V.items) do total += math.max(0, tonumber(item.Price) or 0) end
		V.title.Text = V.mode == "list" and "ХРАНИЛИЩЕ" or V.mode == "add" and "ВЫБЕРИ ПРЕДМЕТЫ" or "СТАРТОВОЕ ХРАНИЛИЩЕ"
		V.summary.Text = string.format("СТАРТОВОЕ  •  %d / 50 предметов  •  Стоимость: %s$", #V.items, CASE_RUNTIME.formatCompactMoney(total))
		V.add.Visible = V.mode == "inside"
		V.confirm.Visible = V.mode ~= "list"
		local selectedCount = V.countSelected()
		V.confirm.Text = (V.mode == "add" and "ДОБАВИТЬ (" or "ВЫНУТЬ (") .. selectedCount .. ")"
		if V.mode == "inside" and V.previousMode == "inside" and V.previousCount ~= selectedCount then
			V.pulseGeneration = (V.pulseGeneration or 0) + 1
			local pulseGeneration = V.pulseGeneration
			CASE_RUNTIME.TweenService:Create(V.confirmPulse, TweenInfo.new(.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {Scale = 1.035}):Play()
			task.delay(.12, function()
				if V.pulseGeneration == pulseGeneration then
					CASE_RUNTIME.TweenService:Create(V.confirmPulse, TweenInfo.new(.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {Scale = 1}):Play()
				end
			end)
		end
		V.previousCount, V.previousMode = selectedCount, V.mode
		V.back.Text = V.mode == "list" and "В ИНВЕНТАРЬ" or "НАЗАД"
		V.capacity.Visible = V.mode ~= "list"
		V.capacityText.Text = "ЗАПОЛНЕНИЕ   " .. #V.items .. " / 50"
		CASE_RUNTIME.TweenService:Create(V.fill, TweenInfo.new(.3, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {Size = UDim2.fromScale(math.clamp(#V.items / 50, 0, 1), 1)}):Play()
		V.empty.Visible = V.mode == "inside" and #V.items == 0
		V.scroll.Visible = not V.empty.Visible
		grid.CellSize = V.mode == "list" and UDim2.fromOffset(275, 430) or UDim2.fromOffset(205, 146)
		grid.CellPadding = V.mode == "list" and UDim2.fromOffset(15, 12) or UDim2.fromOffset(10, 8)
		grid.FillDirectionMaxCells = V.mode == "list" and 3 or 4
		if V.mode == "list" then
			for index = 1, 3 do
				local unlocked = index == 1
				local slot = button(V.scroll, "", UDim2.fromOffset(0, 0), UDim2.fromOffset(275, 325), Color3.fromRGB(13, 42, 65), 52)
				slot.Name = "VaultSlot" slot.LayoutOrder = index
				local slotScale = Instance.new("UIScale") slotScale.Name = "VaultSlotScale" slotScale.Parent = slot
				CASE_RUNTIME.addGradient(slot, index == 3 and Color3.fromRGB(222, 213, 255) or Color3.fromRGB(220, 242, 255), Color3.fromRGB(120, 161, 183), 90)
				local rim = slot:FindFirstChildWhichIsA("UIStroke")
				if rim then rim.Color = unlocked and Color3.fromRGB(242, 198, 115) or index == 2 and Color3.fromRGB(124, 198, 232) or Color3.fromRGB(217, 183, 117) rim.Thickness = unlocked and 1.8 or 1.4 end
				local shade = Instance.new("Frame") shade.Name = "VaultSlotGlow" shade.Size = UDim2.fromScale(1, 1)
				shade.BackgroundColor3 = unlocked and Color3.fromRGB(64, 164, 190) or index == 2 and Color3.fromRGB(63, 149, 211) or Color3.fromRGB(166, 128, 88)
				shade.BackgroundTransparency = .55 shade.BorderSizePixel = 0 shade.Active = false shade.ZIndex = 52 shade.Parent = slot CASE_RUNTIME.addCorner(shade, 8)
				local fade = Instance.new("UIGradient") fade.Rotation = 90 fade.Transparency = NumberSequence.new({NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(.20, .8), NumberSequenceKeypoint.new(.45, .05), NumberSequenceKeypoint.new(.68, .65), NumberSequenceKeypoint.new(1, 1)}) fade.Parent = shade
				local heading = label(slot, unlocked and "СТАРТОВОЕ\nХРАНИЛИЩЕ" or index == 2 and "ПРЕМИУМ\nХРАНИЛИЩЕ" or "ЭЛИТНОЕ\nХРАНИЛИЩЕ", UDim2.fromOffset(12, 15), UDim2.new(1, -24, 0, 48), 17, 54)
				heading.TextWrapped = true heading.TextXAlignment = Enum.TextXAlignment.Center
				heading.TextColor3 = unlocked and Color3.fromRGB(255, 226, 164) or Color3.fromRGB(177, 209, 226)
				safeArt(slot, index, UDim2.new(.5, -102, 0, 64), UDim2.fromOffset(204, 204), 53)
				local count = label(slot, unlocked and (tostring(#V.items) .. " / 50 ПРЕДМЕТОВ") or "ЗАКРЫТО", UDim2.fromOffset(12, 276), UDim2.new(1, -24, 0, 25), 15, 54)
				count.TextXAlignment = Enum.TextXAlignment.Center
				local value = label(slot, unlocked and ("СТОИМОСТЬ   " .. CASE_RUNTIME.formatCompactMoney(total) .. "$") or "ОТКРЫТИЕ ПОЗЖЕ", UDim2.fromOffset(12, 306), UDim2.new(1, -24, 0, 24), 13, 54)
				value.TextXAlignment = Enum.TextXAlignment.Center value.TextColor3 = unlocked and Color3.fromRGB(255, 216, 128) or Color3.fromRGB(141, 171, 186)
				local open = button(slot, unlocked and "ОТКРЫТЬ" or "СКОРО", UDim2.new(0, 16, 1, -62), UDim2.new(1, -32, 0, 46), unlocked and Color3.fromRGB(183, 112, 39) or Color3.fromRGB(38, 58, 75), 55)
				if unlocked then
					open.Text = "" open.BackgroundTransparency = 1
					local goldFace = Instance.new("Frame") goldFace.Name = "GoldFace" goldFace.Size = UDim2.fromScale(1, 1)
					goldFace.BackgroundColor3 = Color3.new(1, 1, 1) goldFace.BorderSizePixel = 0 goldFace.Active = false goldFace.ZIndex = 55 goldFace.Parent = open
					CASE_RUNTIME.addCorner(goldFace, 8) CASE_RUNTIME.addStroke(goldFace, Color3.fromRGB(255, 226, 158), 1.5, .05)
					CASE_RUNTIME.addGradient(goldFace, Color3.fromRGB(255, 212, 111), Color3.fromRGB(209, 125, 43), 90)
					local goldText = label(open, "ОТКРЫТЬ", UDim2.fromScale(0, 0), UDim2.fromScale(1, 1), 16, 56)
					goldText.TextXAlignment = Enum.TextXAlignment.Center goldText.TextColor3 = Color3.fromRGB(65, 35, 12)
					open.MouseEnter:Connect(function() CASE_RUNTIME.TweenService:Create(goldFace, TweenInfo.new(.2), {BackgroundColor3 = Color3.fromRGB(255, 239, 211)}):Play() end)
					open.MouseLeave:Connect(function() CASE_RUNTIME.TweenService:Create(goldFace, TweenInfo.new(.2), {BackgroundColor3 = Color3.new(1, 1, 1)}):Play() end)
				end
				if unlocked then
					open.Activated:Connect(function() V.setMode("inside") end)
					slot.Activated:Connect(function() V.setMode("inside") end)
				end
				slot.MouseEnter:Connect(function()
					CASE_RUNTIME.TweenService:Create(shade, TweenInfo.new(.2), {BackgroundTransparency = .40}):Play()
					CASE_RUNTIME.TweenService:Create(slotScale, TweenInfo.new(.2), {Scale = 1.015}):Play()
				end)
				slot.MouseLeave:Connect(function()
					CASE_RUNTIME.TweenService:Create(shade, TweenInfo.new(.2), {BackgroundTransparency = .55}):Play()
					CASE_RUNTIME.TweenService:Create(slotScale, TweenInfo.new(.2), {Scale = 1}):Play()
				end)
			end
			return
		end
		local source = V.mode == "add" and CASE_RUNTIME.currentInventory or V.items
		for order, item in ipairs(source or {}) do
			local color = CASE_RUNTIME.RarityColors[item.Rarity] or Color3.fromRGB(93, 171, 196)
			local ultra = item.Rarity == "Ультра-редкий" or item.IsUltra == true
			local mut = CASE_RUNTIME.getMutation(item)
			local card = Instance.new("TextButton") card.Name = "VaultSkin" card.Text = "" card.LayoutOrder = order
			card.BackgroundColor3 = Color3.fromRGB(8, 16, 30):Lerp(color, V.selected[item.Uid] and .27 or .14) card.BorderSizePixel = 0
			card.AutoButtonColor = false card.ZIndex = 52 card.Parent = V.scroll CASE_RUNTIME.addCorner(card, 10)
			if V.selected[item.Uid] then
				local scale = Instance.new("UIScale") scale.Name = "VaultSelectedScale" scale.Scale = .99 scale.Parent = card
				CASE_RUNTIME.TweenService:Create(scale, TweenInfo.new(.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {Scale = 1.025}):Play()
			end
			local stroke = CASE_RUNTIME.addStroke(card, V.selected[item.Uid] and Color3.fromRGB(255, 227, 133) or color, V.selected[item.Uid] and 3.5 or ultra and 2.3 or 1.5, .03)
			if ultra and not V.selected[item.Uid] then
				stroke.Color = Color3.new(1, 1, 1)
				local g = Instance.new("UIGradient") g.Color = ColorSequence.new({ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 220, 153)), ColorSequenceKeypoint.new(.5, Color3.fromRGB(235, 126, 255)), ColorSequenceKeypoint.new(1, Color3.fromRGB(160, 95, 255))}) g.Parent = stroke
			end
			if mut then
				-- Редкость остаётся видимой под цветным переливом мутации.
				local rarityLight = Instance.new("Frame") rarityLight.Name = "VaultRarityGlow" rarityLight.Size = UDim2.fromScale(1, 1)
				rarityLight.BackgroundColor3 = color rarityLight.BackgroundTransparency = .55 rarityLight.BorderSizePixel = 0
				rarityLight.Active = false rarityLight.ZIndex = 52 rarityLight.Parent = card CASE_RUNTIME.addCorner(rarityLight, 10)
				local rf = Instance.new("UIGradient") rf.Rotation = 90
				rf.Transparency = NumberSequence.new({NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(.4, .15), NumberSequenceKeypoint.new(1, 1)}) rf.Parent = rarityLight
			end
			local glow = Instance.new("Frame") glow.Name = "VaultGlow" glow.Size = UDim2.fromScale(1, 1)
			glow.BackgroundColor3 = mut and (mut.Id == "Light" and Color3.fromRGB(255, 220, 120) or mut.Id == "Dark" and Color3.fromRGB(180, 105, 255) or mut.Color) or color
			glow.BackgroundTransparency = ultra and .25 or .32 glow.BorderSizePixel = 0 glow.Active = false glow.ZIndex = 52 glow.Parent = card CASE_RUNTIME.addCorner(glow, 10)
			local fade = Instance.new("UIGradient") fade.Rotation = 90
			fade.Transparency = NumberSequence.new({NumberSequenceKeypoint.new(0, .6), NumberSequenceKeypoint.new(.38, .08), NumberSequenceKeypoint.new(.72, .68), NumberSequenceKeypoint.new(1, 1)}) fade.Parent = glow
			if V.selected[item.Uid] then
				local selectedLight = Instance.new("Frame") selectedLight.Name = "VaultSelectedLight"
				selectedLight.Size = UDim2.fromScale(1, 1) selectedLight.BackgroundColor3 = Color3.fromRGB(255, 214, 123)
				selectedLight.BackgroundTransparency = 1 selectedLight.BorderSizePixel = 0 selectedLight.Active = false
				selectedLight.ZIndex = 52 selectedLight.Parent = card CASE_RUNTIME.addCorner(selectedLight, 10)
				local selectedFade = Instance.new("UIGradient") selectedFade.Rotation = 90
				selectedFade.Transparency = NumberSequence.new({NumberSequenceKeypoint.new(0, .35), NumberSequenceKeypoint.new(.55, .7), NumberSequenceKeypoint.new(1, 1)}) selectedFade.Parent = selectedLight
				CASE_RUNTIME.TweenService:Create(selectedLight, TweenInfo.new(.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {BackgroundTransparency = .72}):Play()
			end
			local image = CASE_RUNTIME.addSkinImage(card, item, item.CaseId, UDim2.new(1, -14, 0, 80), UDim2.fromOffset(7, 22), 53, true) image.ScaleType = Enum.ScaleType.Fit
			if V.selected[item.Uid] then CASE_RUNTIME.TweenService:Create(image, TweenInfo.new(.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {Position = UDim2.fromOffset(7, 19)}):Play() end
			local rarityText = CASE_RUNTIME.inventoryDisplayUpper(item.Rarity or "ПРЕДМЕТ")
			local measure = game:GetService("TextService"):GetTextSize(rarityText, 9, CASE_RUNTIME.FONT_BOLD, Vector2.new(500, 16)).X
			local rarityWidth = math.clamp(math.ceil(measure) + 14, 48, mut and 99 or 190)
			local rarity = label(card, rarityText, UDim2.fromOffset(5, 4), UDim2.fromOffset(rarityWidth, 17), 9, 54)
			rarity.BackgroundColor3 = Color3.fromRGB(8, 25, 37):Lerp(color, .22) rarity.BackgroundTransparency = .08
			rarity.TextColor3 = color:Lerp(Color3.new(1, 1, 1), .82) rarity.TextXAlignment = Enum.TextXAlignment.Center
			rarity.TextScaled = true CASE_RUNTIME.addCorner(rarity, 4) CASE_RUNTIME.addStroke(rarity, color:Lerp(Color3.new(1, 1, 1), .2), 1, .1)
			local rarityLimit = Instance.new("UITextSizeConstraint") rarityLimit.MinTextSize = 7 rarityLimit.MaxTextSize = 10 rarityLimit.Parent = rarity
			if mut then
				-- Та же палитра, градиент и обводка, что у бейджа в инвентаре.
				local palette = {
					Light = {Color3.fromRGB(105, 66, 16), Color3.fromRGB(255, 215, 90)},
					Dark = {Color3.fromRGB(67, 25, 108), Color3.fromRGB(185, 95, 255)},
					Holy = {Color3.fromRGB(71, 50, 14), Color3.fromRGB(255, 203, 73)},
					Impulsive = {Color3.fromRGB(73, 28, 25), Color3.fromRGB(255, 111, 84)},
					Rainbow = {Color3.fromRGB(58, 26, 71), Color3.fromRGB(255, 132, 224)},
					Unknown = {Color3.fromRGB(14, 61, 62), Color3.fromRGB(90, 242, 218)},
				}
				local colors = palette[tostring(mut.Id or "")] or {Color3.fromRGB(28, 44, 59), mut.Color:Lerp(Color3.new(1, 1, 1), .3)}
				local mutationName = tostring(mut.Name or "")
				if mutationName == "" then mutationName = "Мутация" end
				local textWidth = game:GetService("TextService"):GetTextSize(mutationName, 10, CASE_RUNTIME.FONT_BOLD, Vector2.new(1000, 18)).X
				local badgeWidth = math.min(205 - rarityWidth - 18, math.max(60, math.ceil(textWidth) + 14))
				local badgeBg = Instance.new("Frame") badgeBg.Name = "VaultMutationBackground"
				badgeBg.AnchorPoint = Vector2.new(1, 0) badgeBg.Position = UDim2.new(1, -4, 0, 3)
				badgeBg.Size = UDim2.fromOffset(badgeWidth, 19) badgeBg.BackgroundColor3 = Color3.new(1, 1, 1)
				badgeBg.BackgroundTransparency = .18 badgeBg.BorderSizePixel = 0 badgeBg.Active = false badgeBg.ZIndex = 54 badgeBg.Parent = card
				CASE_RUNTIME.addCorner(badgeBg, 5)
				CASE_RUNTIME.addGradient(badgeBg, colors[1]:Lerp(colors[2], .18), colors[1]:Lerp(Color3.new(0, 0, 0), .22), 90)
				CASE_RUNTIME.addStroke(badgeBg, colors[2], .8, .16)
				local badge = label(badgeBg, mutationName, UDim2.fromOffset(4, 1), UDim2.new(1, -8, 1, -2), 10, 55)
				badge.TextXAlignment = Enum.TextXAlignment.Center badge.TextYAlignment = Enum.TextYAlignment.Center
				badge.TextColor3 = Color3.fromRGB(255, 252, 246) badge.TextScaled = true
				local badgeLimit = Instance.new("UITextSizeConstraint") badgeLimit.MinTextSize = 7 badgeLimit.MaxTextSize = 11 badgeLimit.Parent = badge
			end
			local name = label(card, CASE_RUNTIME.inventoryDisplayUpper(item.Name or ""), UDim2.fromOffset(7, 100), UDim2.new(1, -14, 0, 18), 11, 54)
			name.TextXAlignment = Enum.TextXAlignment.Center name.TextScaled = true name.TextColor3 = color:Lerp(Color3.new(1, 1, 1), .45)
			local wear = CASE_RUNTIME.getWear(item)
			local wearText = wear and (tostring(wear.Short or wear.Name) .. "  •  ") or ""
			local price = label(card, wearText .. CASE_RUNTIME.formatCompactMoney(item.Price or 0) .. "$", UDim2.fromOffset(7, 121), UDim2.new(1, -14, 0, 19), 11, 54)
			price.TextXAlignment = Enum.TextXAlignment.Center price.TextColor3 = V.selected[item.Uid] and Color3.fromRGB(255, 225, 122) or Color3.fromRGB(203, 226, 239)
			if V.selected[item.Uid] then
				price.Text = "ВЫБРАНО  •  " .. price.Text
				price.BackgroundColor3 = Color3.fromRGB(103, 65, 22) price.BackgroundTransparency = .18
				CASE_RUNTIME.addCorner(price, 5) CASE_RUNTIME.addStroke(price, Color3.fromRGB(255, 213, 116), 1, .2)
			end
			card.MouseEnter:Connect(function() CASE_RUNTIME.TweenService:Create(glow, TweenInfo.new(.2), {BackgroundTransparency = ultra and .16 or .22}):Play() end)
			card.MouseLeave:Connect(function() CASE_RUNTIME.TweenService:Create(glow, TweenInfo.new(.2), {BackgroundTransparency = ultra and .25 or .32}):Play() end)
			card.Activated:Connect(function()
				if V.pending then return end
				if V.selected[item.Uid] then V.selected[item.Uid] = nil
				elseif V.mode == "add" and #V.items + V.countSelected() >= 50 then V.status.Text = "В хранилище не хватает места." return
				else V.selected[item.Uid] = true end
				V.render()
			end)
		end
	end
	V.entry.Activated:Connect(function()
		V.pending = false V.status.Text = "" V.panel.Visible = true V.setMode("list") V.scale.Scale = .93
		CASE_RUNTIME.TweenService:Create(V.scale, TweenInfo.new(.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {Scale = 1}):Play()
		CASE_RUNTIME.InventoryEvent:FireServer("VaultRequest")
	end)
	V.close.Activated:Connect(function() V.panel.Visible = false V.clearSelection() end)
	V.back.Activated:Connect(function() if V.mode == "list" then V.panel.Visible = false else V.setMode(V.mode == "add" and "inside" or "list") end end)
	V.add.Activated:Connect(function() V.setMode("add") end)
	V.confirm.Activated:Connect(function()
		if V.pending then return end
		local uids = {} for uid in pairs(V.selected) do table.insert(uids, uid) end
		if #uids == 0 then V.status.Text = "Сначала выбери предметы." return end
		V.pending = true V.status.Text = "Перемещаем предметы..."
		CASE_RUNTIME.InventoryEvent:FireServer(V.mode == "add" and "VaultDeposit" or "VaultWithdraw", uids)
		task.delay(5, function() if V.pending then V.pending = false V.status.Text = "Нет ответа сервера. Обновляем список." CASE_RUNTIME.InventoryEvent:FireServer("VaultRequest") end end)
	end)
end

-- Результат продажи: собственный небольшой ScreenGui не обрезается инвентарём
-- и не имеет полноэкранного слоя, поэтому не перехватывает клики.
CASE_RUNTIME.SellAllFx = {generation = 0, tweens = {}, amount = 0}
do
	local fx = CASE_RUNTIME.SellAllFx
	fx.gui = Instance.new("ScreenGui") fx.gui.Name = "SellAllFeedback"
	fx.gui.IgnoreGuiInset = CASE_RUNTIME.screenGui.IgnoreGuiInset
	fx.gui.ResetOnSpawn = false fx.gui.DisplayOrder = CASE_RUNTIME.screenGui.DisplayOrder + 1
	fx.gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling fx.gui.Parent = CASE_RUNTIME.player:WaitForChild("PlayerGui")
	CASE_RUNTIME.screenGui.Destroying:Connect(function() fx.gui:Destroy() end)
	fx.panel = Instance.new("Frame") fx.panel.Name = "SellAllResultPanel"
	fx.panel.AnchorPoint = Vector2.new(.5, 1) fx.panel.BackgroundColor3 = Color3.new(1, 1, 1)
	fx.panel.BorderSizePixel = 0 fx.panel.Active = false fx.panel.Visible = false fx.panel.ZIndex = 1 fx.panel.Parent = fx.gui
	CASE_RUNTIME.addCorner(fx.panel, 11)
	CASE_RUNTIME.addGradient(fx.panel, Color3.fromRGB(20, 66, 83), Color3.fromRGB(5, 22, 40), 90)
	fx.stroke = CASE_RUNTIME.addStroke(fx.panel, Color3.new(1, 1, 1), 1.8, .05)
	fx.strokeGradient = Instance.new("UIGradient") fx.strokeGradient.Rotation = 0
	fx.strokeGradient.Color = ColorSequence.new({ColorSequenceKeypoint.new(0, Color3.fromRGB(119, 222, 159)), ColorSequenceKeypoint.new(.5, Color3.fromRGB(255, 226, 134)), ColorSequenceKeypoint.new(1, Color3.fromRGB(119, 222, 159))}) fx.strokeGradient.Parent = fx.stroke
	fx.sweep = Instance.new("Frame") fx.sweep.Name = "SellAllSweep" fx.sweep.Size = UDim2.fromScale(1, 1)
	fx.sweep.BackgroundColor3 = Color3.fromRGB(255, 230, 157) fx.sweep.BackgroundTransparency = .45
	fx.sweep.BorderSizePixel = 0 fx.sweep.Active = false fx.sweep.ZIndex = 2 fx.sweep.Parent = fx.panel CASE_RUNTIME.addCorner(fx.sweep, 11)
	fx.sweepGradient = Instance.new("UIGradient") fx.sweepGradient.Rotation = 0
	fx.sweepGradient.Transparency = NumberSequence.new({NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(.38, 1), NumberSequenceKeypoint.new(.5, .1), NumberSequenceKeypoint.new(.62, 1), NumberSequenceKeypoint.new(1, 1)}) fx.sweepGradient.Parent = fx.sweep
	fx.coin = Instance.new("ImageLabel") fx.coin.Name = "SellAllRewardCoin"
	fx.coin.Position = UDim2.new(0, 12, .5, -16) fx.coin.Size = UDim2.fromOffset(32, 32)
	fx.coin.BackgroundTransparency = 1 fx.coin.BorderSizePixel = 0 fx.coin.Active = false fx.coin.ZIndex = 3
	fx.coin.Image = "rbxassetid://91004448513446" fx.coin.ImageRectOffset = Vector2.new(861, 924) fx.coin.ImageRectSize = Vector2.new(47, 48)
	fx.coin.ScaleType = Enum.ScaleType.Fit fx.coin:SetAttribute("NoAutoIcon", true) fx.coin.Parent = fx.panel
	fx.amountLabel = Instance.new("TextLabel") fx.amountLabel.Name = "SellAllRewardAmount"
	fx.amountLabel.Position = UDim2.fromOffset(50, 6) fx.amountLabel.Size = UDim2.new(1, -58, 0, 29)
	fx.amountLabel.BackgroundTransparency = 1 fx.amountLabel.BorderSizePixel = 0 fx.amountLabel.Active = false
	fx.amountLabel.Font = CASE_RUNTIME.FONT_BLACK fx.amountLabel.TextScaled = true fx.amountLabel.TextXAlignment = Enum.TextXAlignment.Left
	fx.amountLabel.TextColor3 = Color3.fromRGB(151, 255, 171) fx.amountLabel.ZIndex = 3 fx.amountLabel.Parent = fx.panel
	local amountLimit = Instance.new("UITextSizeConstraint") amountLimit.MinTextSize = 10 amountLimit.MaxTextSize = 24 amountLimit.Parent = fx.amountLabel
	fx.countLabel = Instance.new("TextLabel") fx.countLabel.Name = "SellAllRewardCount"
	fx.countLabel.Position = UDim2.fromOffset(51, 34) fx.countLabel.Size = UDim2.new(1, -59, 0, 17)
	fx.countLabel.BackgroundTransparency = 1 fx.countLabel.BorderSizePixel = 0 fx.countLabel.Active = false
	fx.countLabel.Font = CASE_RUNTIME.FONT_BOLD fx.countLabel.TextScaled = true fx.countLabel.TextXAlignment = Enum.TextXAlignment.Left
	fx.countLabel.TextColor3 = Color3.fromRGB(215, 234, 220) fx.countLabel.ZIndex = 3 fx.countLabel.Parent = fx.panel
	local countLimit = Instance.new("UITextSizeConstraint") countLimit.MinTextSize = 8 countLimit.MaxTextSize = 11 countLimit.Parent = fx.countLabel
	fx.scale = Instance.new("UIScale") fx.scale.Name = "SellAllRewardScale" fx.scale.Parent = fx.panel
	fx.counter = Instance.new("NumberValue") fx.counter.Name = "SellAllRewardCounter" fx.counter.Parent = fx.panel
	fx.counter:GetPropertyChangedSignal("Value"):Connect(function()
		if fx.amount > 0 then fx.amountLabel.Text = "+$" .. CASE_RUNTIME.formatCompactMoney(fx.counter.Value) end
	end)
	function fx.stop()
		fx.generation += 1
		for _, tween in ipairs(fx.tweens) do tween:Cancel() end
		table.clear(fx.tweens)
		fx.panel.Visible = false
	end
	function fx.play(obj, info, props)
		local tween = CASE_RUNTIME.TweenService:Create(obj, info, props)
		table.insert(fx.tweens, tween) tween:Play() return tween
	end
	function fx.show(credited, soldCount)
		fx.stop()
		if not CASE_RUNTIME.invModal.Visible or (CASE_RUNTIME.Vault and CASE_RUNTIME.Vault.panel.Visible) then return end
		local generation = fx.generation
		credited = math.max(0, math.floor(tonumber(credited) or 0))
		soldCount = math.max(0, math.floor(tonumber(soldCount) or 0))
		fx.amount = soldCount > 0 and credited or 0
		local scale = math.max(.35, tonumber(CASE_RUNTIME.uiScale.Scale) or 1)
		local buttonPos, buttonSize = CASE_RUNTIME.sellAllBtn.AbsolutePosition, CASE_RUNTIME.sellAllBtn.AbsoluteSize
		local camera = workspace.CurrentCamera
		local viewportWidth = camera and camera.ViewportSize.X or 1920
		local width, height = 240 * scale, 58 * scale
		local x = math.clamp(buttonPos.X + buttonSize.X * .5, width * .5 + 6, math.max(width * .5 + 6, viewportWidth - width * .5 - 6))
		-- Если сверху мало места, плашка остаётся в пределах экрана и не ловит ввод.
		local y = math.max(height + 8, buttonPos.Y - 4)
		fx.panel.Size = UDim2.fromOffset(width, height)
		fx.panel.Position = UDim2.fromOffset(x, y + 8 * scale)
		fx.panel.BackgroundTransparency = .04 fx.stroke.Transparency = .05 fx.sweep.BackgroundTransparency = .45
		fx.coin.ImageTransparency = 0 fx.amountLabel.TextTransparency = 0 fx.countLabel.TextTransparency = 0
		fx.coin.Visible = soldCount > 0 fx.countLabel.Visible = soldCount > 0
		-- Отдельный ScreenGui не наследует ResponsiveScale инвентаря.
		fx.coin.Position = UDim2.new(0, 12 * scale, .5, -16 * scale)
		fx.coin.Size = UDim2.fromOffset(32 * scale, 32 * scale)
		fx.countLabel.Position = UDim2.fromOffset(51 * scale, 34 * scale)
		fx.countLabel.Size = UDim2.new(1, -59 * scale, 0, 17 * scale)
		fx.amountLabel.Position = soldCount > 0 and UDim2.fromOffset(50 * scale, 6 * scale) or UDim2.fromOffset(10 * scale, 8 * scale)
		fx.amountLabel.Size = soldCount > 0 and UDim2.new(1, -58 * scale, 0, 29 * scale) or UDim2.new(1, -20 * scale, 1, -16 * scale)
		fx.amountLabel.TextXAlignment = soldCount > 0 and Enum.TextXAlignment.Left or Enum.TextXAlignment.Center
		fx.amountLabel.TextColor3 = soldCount > 0 and Color3.fromRGB(151, 255, 171) or Color3.fromRGB(255, 224, 153)
		fx.amountLabel.Text = soldCount > 0 and "+$0" or "Нечего продавать"
		fx.countLabel.Text = "Продано предметов: " .. tostring(soldCount)
		fx.counter.Value = 0 fx.scale.Scale = .75
		fx.sweepGradient.Offset = Vector2.new(-.6, 0) fx.strokeGradient.Offset = Vector2.new(-.4, 0)
		fx.panel.Visible = true
		fx.play(fx.scale, TweenInfo.new(.17, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {Scale = 1.08})
		fx.play(fx.panel, TweenInfo.new(.24, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {Position = UDim2.fromOffset(x, y - 10 * scale)})
		fx.play(fx.sweepGradient, TweenInfo.new(1.05, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), {Offset = Vector2.new(.6, 0)})
		fx.play(fx.strokeGradient, TweenInfo.new(1.05, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), {Offset = Vector2.new(.4, 0)})
		if soldCount > 0 then fx.play(fx.counter, TweenInfo.new(.42, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {Value = credited}) end
		task.delay(.17, function()
			if generation == fx.generation then fx.play(fx.scale, TweenInfo.new(.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {Scale = 1}) end
		end)
		task.delay(soldCount > 0 and 1.25 or .9, function()
			if generation ~= fx.generation then return end
			local fade = TweenInfo.new(.25, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
			fx.play(fx.panel, fade, {BackgroundTransparency = 1, Position = UDim2.fromOffset(x, y - 24 * scale)})
			fx.play(fx.stroke, fade, {Transparency = 1}) fx.play(fx.sweep, fade, {BackgroundTransparency = 1})
			fx.play(fx.coin, fade, {ImageTransparency = 1}) fx.play(fx.amountLabel, fade, {TextTransparency = 1}) fx.play(fx.countLabel, fade, {TextTransparency = 1})
			task.delay(.26, function() if generation == fx.generation then fx.stop() end end)
		end)
	end
	CASE_RUNTIME.invModal:GetPropertyChangedSignal("Visible"):Connect(function() if not CASE_RUNTIME.invModal.Visible then fx.stop() end end)
	CASE_RUNTIME.Vault.panel:GetPropertyChangedSignal("Visible"):Connect(function() if CASE_RUNTIME.Vault.panel.Visible then fx.stop() end end)
end

CASE_RUNTIME.InventoryEvent.OnClientEvent:Connect(function(mode, items, message)
	if mode == "SellAllResult" then
		CASE_RUNTIME.SellAllFx.show(items, message)
	elseif mode == "VaultSync" and typeof(items) == "table" then
		local v = CASE_RUNTIME.Vault
		v.items = items v.pending = false v.clearSelection()
		v.status.Text = tostring(message or "")
		if v.panel.Visible then v.render() end
	elseif mode == "Sync" and typeof(items) == "table" then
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

CASE_RUNTIME.sellAllBtn.Activated:Connect(function()
	if #CASE_RUNTIME.currentInventory == 0 then
		CASE_RUNTIME.SellAllFx.show(0, 0)
		return
	end
	CASE_RUNTIME.InventoryEvent:FireServer("SellAll")
end)

CASE_RUNTIME.invSquareBtn.Activated:Connect(function()
	if CASE_RUNTIME.isSpinning then return end
	if CASE_RUNTIME.invModal.Visible then
		CASE_RUNTIME.closeAllModals()
	else
		CASE_RUNTIME.refreshAutoSellUI()
		CASE_RUNTIME.rebuildInventoryList()
		CASE_RUNTIME.openExclusiveModal(CASE_RUNTIME.invModal)
	end
end)

CASE_RUNTIME.closeInvBtn.Activated:Connect(CASE_RUNTIME.closeAllModals)

-- =========================================================================
-- КАРТОЧКИ КЕЙСОВ В КАТАЛОГЕ (ЧЕРЕЗ IconsAtlas БЕЗ ЛИШНЕЙ ПОДЛОЖКИ)
-- =========================================================================
function CASE_RUNTIME.buildCaseArtwork(parent, accent, caseId, buttonAccent, isMoneyCase)
	local art = Instance.new("Frame")
	art.Name = "CaseArtwork"
	art.Size = UDim2.new(1, -16, 0, 116)
	art.Position = UDim2.new(0, 8, 0, 5)
	art.BackgroundTransparency = 1
	art.BorderSizePixel = 0
	art.ClipsDescendants = true
	art.ZIndex = 38
	art.Parent = parent

	--[[ Декоративные подложки под кейсом убраны полностью: свечение-кольца
		(aura / outer / inner glow, пьедестал), искра и подиум атласа больше
		не создаются — под иконкой кейса чисто. Картинка кейса ниже (ZIndex 40,
		та же посадка) не тронута, рамка и стекло карточки — как были. ]]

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
CASE_RUNTIME.caseCatalogBuilt = false
CASE_RUNTIME.caseCatalogSignature = nil
CASE_RUNTIME.caseCatalogConnections = {}

function CASE_RUNTIME.getCaseCatalogSignature()
	local parts = { tostring(CASE_RUNTIME.Chrome.activeCaseDiscount()) }
	for _, info in ipairs(CASE_RUNTIME.casesList or {}) do
		table.insert(parts, table.concat({
			tostring(info.Id), tostring(info.Name), tostring(info.Price),
			tostring(info.Currency), tostring(info.Cooldown), tostring(info.AccentColor),
		}, "\31"))
	end
	return table.concat(parts, "\30")
end

function CASE_RUNTIME.trackCaseCatalogConnection(connection)
	if connection then table.insert(CASE_RUNTIME.caseCatalogConnections, connection) end
	return connection
end

function CASE_RUNTIME.disconnectCaseCatalogConnections()
	for i = #CASE_RUNTIME.caseCatalogConnections, 1, -1 do
		local connection = CASE_RUNTIME.caseCatalogConnections[i]
		if connection then pcall(function() connection:Disconnect() end) end
		CASE_RUNTIME.caseCatalogConnections[i] = nil
	end
end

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
	-- [SCROLL-SAVE] фиксируем, где игрок остановился, и блокируем сохранение служебных скачков на время перестроения
	CASE_RUNTIME.savedCatalogCanvasPosition = CASE_RUNTIME.casesContainer.CanvasPosition
	CASE_RUNTIME.catalogScrollLock = true
	if not CASE_RUNTIME.casesList or #CASE_RUNTIME.casesList == 0 then
		CASE_RUNTIME.casesList = CASE_RUNTIME.getFallbackCasesFromModule()
	end

	local catalogSignature = CASE_RUNTIME.getCaseCatalogSignature()
	local cacheValid = CASE_RUNTIME.caseCatalogBuilt
		and CASE_RUNTIME.caseCatalogSignature == catalogSignature
		and #CASE_RUNTIME.caseCardVisuals == #CASE_RUNTIME.casesList
	if cacheValid then
		for _, visual in ipairs(CASE_RUNTIME.caseCardVisuals) do
			if not visual.Card or not visual.Card.Parent then
				cacheValid = false
				break
			end
		end
	end
	if cacheValid then
		-- Карточки, атласные ImageLabel и их обработчики уже живы — повторно
		-- используем их, и освежаем динамические таймеры. Скролл возвращаем на место ([SCROLL-SAVE])..
		CASE_RUNTIME.restoreCatalogScroll() -- [SCROLL-SAVE] скролл НЕ сбрасываем: восстанавливаем сохранённую позицию
		CASE_RUNTIME.updateActiveCaseCardSelection()
		CASE_RUNTIME.refreshFreeTimersUI()
		task.defer(CASE_RUNTIME.updateCasesCanvasSize)
		return
	end

	CASE_RUNTIME.caseCatalogBuilt = false
	CASE_RUNTIME.disconnectCaseCatalogConnections()
	table.clear(CASE_RUNTIME.freeTimerLabels)
	table.clear(CASE_RUNTIME.caseCardVisuals)
	-- [SCROLL-SAVE] CanvasPosition здесь больше не обнуляем: движок сам клампит при пустом холсте, сохранённую позицию вернёт restoreCatalogScroll() после перестроения.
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
				if CASE_RUNTIME.MobileUI.GetProfile() == "Phone" then cols = math.min(3, itemCount) end -- [MOBILE] ровно 3 карточки в ряд на телефоне
				currentCols = cols
				-- [MOBILE] FitTexts(sectionGrid) здесь сознательно НЕ вызываем: его TextScaled ужи́мал шрифт каждой подписи под её длину — цены и названия в карточках были разного размера. Единые фиксированные размеры зафиксированы в шаблоне карточки ниже.

				local gap = CASE_RUNTIME.MobileUI.GetProfile() == "Phone" and 6 or CASE_RUNTIME.CASE_GRID_GAP -- [MOBILE] у́же зазоры на телефоне
				local cardW = math.floor((logicalW - gap * (cols - 1)) / cols)
				local maxLocalW = math.max(CASE_RUNTIME.CASE_CARD_W, math.floor(242 / scale))
				cardW = math.clamp(math.min(cardW, maxLocalW), 108, math.max(108, math.floor(logicalW)))

				gridLayout.FillDirectionMaxCells = cols
				gridLayout.CellSize = UDim2.new(0, cardW, 0, CASE_RUNTIME.CASE_CARD_H)
				gridLayout.CellPadding = UDim2.new(0, gap, 0, gap)
			end

			layoutCaseGrid()
			CASE_RUNTIME.trackCaseCatalogConnection(sectionGrid:GetPropertyChangedSignal("AbsoluteSize"):Connect(layoutCaseGrid))

			local function syncSectionHeight()
				local rowCount = math.ceil(#group.Cases / math.max(currentCols, 1))
				local gridH = rowCount * CASE_RUNTIME.CASE_CARD_H + math.max(0, rowCount - 1) * (CASE_RUNTIME.MobileUI.GetProfile() == "Phone" and 6 or CASE_RUNTIME.CASE_GRID_GAP) -- [MOBILE] зазор как в layoutCaseGrid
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
				-- Glass-эффект карточки: фон полупрозрачный, рамка CardFrame и
				-- акцентная обводка поверх остаются чёткими. Текст, иконки и
				-- кнопка цены внутри НЕ прозрачны (у них свои свойства).
				card.BackgroundTransparency = 0.35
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

				--[[ Атлас каталога: рамка карточки 9-slice (углы не тянутся).
					Картинка на 3px внутри бортика карточки: акцентная обводка
					и её «выбранное» состояние (updateActiveCaseCardSelection)
					остаются видимыми поверх рамки. Градиент карточки ниже —
					подложка на время загрузки спрайта. ]]
				CASE_RUNTIME.catalogAtlasCreate(card, "CardFrame", {
					Name = "CaseCardAtlasFrame",
					AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.new(0.5, 0, 0.5, 0),
					Size = UDim2.new(1, -6, 1, -6),
					ZIndex = 37,
					Active = false,
					ScaleType = Enum.ScaleType.Slice,
				})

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
				if CASE_RUNTIME.MobileUI.IsMobile() then -- [MOBILE] единое название во всех карточках: фикс 14, одна строка, обрезка в конце
					title.TextScaled = false
					title.TextSize = 14
					title.TextWrapped = false
					title.TextTruncate = Enum.TextTruncate.AtEnd
				end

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

				--[[ Атлас каталога: кнопки цены — ЧИСТЫЙ Frame + UIGradient + UIStroke
					как было до атласа (градиент и обводка выше не прячем).
					Спрайт-плашка Button* сюда НЕ ставится: её родное соотношение
					211x95 при ширине плашки до ~300px растягивалось в 3 раза
					(сплющенные торцы и блик). Из атласа в кнопке только иконка
					валюты слева: кристалл / золото, у бесплатных Gift↔Timer
					меняется в refreshFreeTimersUI. Раскладка — жёсткие отступы:
					иконка x=7..29 внутри плашки, зазор 7, текст цены начинается
					следом (см. updatePillIconLayout под priceTag) и не может
					наехать ни на иконку, ни на края. ]]
				local pillIcon = nil
				local iconKey = CASE_RUNTIME.catalogCurrencyIconKey(currency, buttonAccent)
				if iconKey then
					pillIcon = CASE_RUNTIME.catalogAtlasCreate(priceTagBackground, iconKey, {
						Name = "PriceTagAtlasIcon",
						AnchorPoint = Vector2.new(0, 0.5),
						Position = UDim2.new(0, 7, 0.5, 0),
						Size = UDim2.fromOffset(22, 22),
						ZIndex = 41,
						Active = false,
						ScaleType = Enum.ScaleType.Fit,
					})
				end

				local priceTag = Instance.new("TextLabel")
				priceTag.Name = "PriceTag"
				priceTag.AnchorPoint = Vector2.new(0.5, 1)
				priceTag.Size = UDim2.new(1, -20, 0, 36)
				priceTag.Position = UDim2.new(0.5, 0, 1, -8)
				priceTag.BackgroundTransparency = 1
				priceTag.BorderSizePixel = 0
				priceTag.Font = CASE_RUNTIME.FONT_BLACK
				priceTag.TextSize = CASE_RUNTIME.MobileUI.IsMobile() and 16 or (currency == "Free" and 16 or (currency == "Crystals" and 20 or 18)) -- [MOBILE] единая цена 16 для всех валют; Desktop — прежние 16/20/18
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
				if CASE_RUNTIME.MobileUI.IsMobile() then -- [MOBILE] единая цена во всех карточках: фикс 16, без TextScaled-ужатия под длину числа и без личного UIScale
					priceTag.TextScaled = false
					priceTag.TextSize = 16
					priceTag.TextTruncate = Enum.TextTruncate.AtEnd
					for _, scaleChild in ipairs(priceTag:GetChildren()) do
						if scaleChild:IsA("UIScale") then scaleChild:Destroy() end
					end
				end

				--[[ Раскладка «иконка + цена» жёсткими отступами (вместо UIListLayout:
					priceTag не переparent'им и таймеры/локализацию не трогаем).
					Плашка: x=10..cardW-10. Иконка 22px на x=7..29 внутри плашки,
					зазор 7 -> текст от 36 внутри плашки (46 от края карточки)
					до cardW-17 (7 справа). Узкий текст не усекаем молча: если
					карточка уже 200 логических px — иконка прячется, а цена
					возвращается в исходную центрированную геометрию плашки. ]]
				if pillIcon then
					local function updatePillIconLayout()
						local scale = math.max(tonumber(CASE_RUNTIME.uiScale and CASE_RUNTIME.uiScale.Scale) or 1, 0.05)
						local logicalCardW = card.AbsoluteSize.X / scale
						local showIcon = logicalCardW >= 200
						pillIcon.Visible = showIcon
						if showIcon then
							priceTag.AnchorPoint = Vector2.new(0, 1)
							priceTag.Position = UDim2.new(0, 46, 1, -8)
							priceTag.Size = UDim2.new(1, -63, 0, 36)
						else
							priceTag.AnchorPoint = Vector2.new(0.5, 1)
							priceTag.Position = UDim2.new(0.5, 0, 1, -8)
							priceTag.Size = UDim2.new(1, -20, 0, 36)
						end
					end
					updatePillIconLayout()
					CASE_RUNTIME.trackCaseCatalogConnection(card:GetPropertyChangedSignal("AbsoluteSize"):Connect(updatePillIconLayout))
				end

				-- ── СКИДКА: зачёркнутая старая цена + новая ────────────────
				-- Раньше скидка меняла только ЦИФРУ, и то не всегда: карточки
				-- строились один раз и при старте ивента не перерисовывались.
				-- Игрок видел «скидка −20%» и прежние цены.
				local disc = CASE_RUNTIME.Chrome.activeCaseDiscount()
				-- Блок скидки показываем только когда цена реально снизилась
				-- (считаем той же формулой, что formatPriceLabel/сервер: иначе
				-- на мелочах округление даёт final == original, и зачёркнутая
				-- «старая» цена совпадала бы с новой). Без скидки объекты ниже
				-- вообще не создаются — пустых зазоров в карточке не остаётся.
				local basePrice = math.floor(tonumber(cInfo.Price) or 0)
				local finalUnitPrice = math.max(1, math.floor(basePrice * (1 - disc) + 0.5))
				if disc > 0 and currency ~= "Free" and finalUnitPrice < basePrice then
					-- Атлас каталога: ценник DiscountTag под текстом скидки
					-- (badge ниже — с ZIndex 43 поверх картинки; красная заливка
					-- badge остаётся подложкой, пока спрайт грузится).
					local discountAtlasTag = CASE_RUNTIME.catalogAtlasCreate(card, "DiscountTag", {
						Name = "DiscountAtlasTag",
						AnchorPoint = Vector2.new(1, 0),
						Position = UDim2.new(1, -10, 0, 10),
						Size = UDim2.new(0, 56, 0, 20),
						ZIndex = 42,
						Active = false,
						ImageTransparency = 0.08,
						ScaleType = Enum.ScaleType.Stretch,
					})
					if discountAtlasTag then
						local tagAspect = Instance.new("UIAspectRatioConstraint")
						tagAspect.Name = "DiscountTagAspectRatio"
						tagAspect.AspectRatio = 56 / 20
						tagAspect.DominantAxis = Enum.DominantAxis.Width
						tagAspect.Parent = discountAtlasTag
					end
					-- Плашка «−20%» в правом верхнем углу карточки: крупнее
					-- (56x20, шрифт 11) + тёмная обводка текста для контраста
					-- на красном фоне ценника.
					local badge = Instance.new("TextLabel")
					badge.Name = "DiscountBadge"
					badge.AnchorPoint = Vector2.new(1, 0)
					badge.Position = UDim2.new(1, -10, 0, 10)
					badge.Size = UDim2.fromOffset(56, 20)
					badge.BackgroundColor3 = Color3.fromRGB(226, 62, 62)
					badge.BorderSizePixel = 0
					badge.Font = CASE_RUNTIME.FONT_BLACK
					badge.TextSize = 11
					badge.TextColor3 = Color3.fromRGB(255, 245, 245)
					badge.Text = string.format("−%d%%", math.floor(disc * 100 + 0.5))
					if CASE_RUNTIME.MobileUI.IsMobile() then -- [MOBILE] бейдж скидки: единый размер 11 во всех карточках, позиция/размер не меняются
						badge.TextScaled = false
						badge.TextSize = 11
						badge.TextTruncate = Enum.TextTruncate.AtEnd
					end
					badge.ZIndex = 43
					badge.Parent = card
					CASE_RUNTIME.addCorner(badge, 6)
					local badgeStroke = Instance.new("UIStroke")
					badgeStroke.Name = "DiscountBadgeStroke"
					badgeStroke.Color = Color3.fromRGB(36, 6, 10)
					badgeStroke.Thickness = 1.2
					badgeStroke.Transparency = 0.25
					badgeStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
					badgeStroke.Parent = badge
					if discountAtlasTag then
						badge.BackgroundTransparency = 1
					end
					-- Фиксированный размер 56x20 держит UIAspectRatioConstraint:
					-- бейдж целиком внутри карточки (10px от верха/права) и выше
					-- рамки карточки (ZIndex 43 против 37 у CardFrame).
					local badgeAspect = Instance.new("UIAspectRatioConstraint")
					badgeAspect.Name = "DiscountBadgeAspectRatio"
					badgeAspect.AspectRatio = 56 / 20
					badgeAspect.DominantAxis = Enum.DominantAxis.Width
					badgeAspect.Parent = badge

					--[[ Старая цена — отдельной строкой над кнопкой, на своём месте:
						низ строки в 46px от низа карточки (верх кнопки — 44px,
						зазор 2px; раньше строка одним краем залезала на кнопку).
						Серый цвет + тёмная обводка, шрифт 11. Новая цена ниже
						крупнее (увеличиваем priceTag под скидкой на 2px). ]]
					local oldPrice = Instance.new("TextLabel")
					oldPrice.Name = "OldPrice"
					oldPrice.AnchorPoint = Vector2.new(0.5, 1)
					oldPrice.Position = UDim2.new(0.5, 0, 1, -46)
					oldPrice.Size = UDim2.new(1, -14, 0, 14)
					oldPrice.BackgroundTransparency = 1
					oldPrice.Font = CASE_RUNTIME.FONT_BOLD
					oldPrice.TextSize = 11
					oldPrice.TextColor3 = Color3.fromRGB(168, 158, 158)
					oldPrice.Text = CASE_RUNTIME.formatCompactMoney(basePrice) .. (currency == "Crystals" and " ♦" or "$")
					oldPrice.ZIndex = 39
					oldPrice.Parent = card
					if CASE_RUNTIME.MobileUI.IsMobile() then -- [MOBILE] старая цена: единый размер 11 во всех карточках, строка над кнопкой цены не сдвигается
						oldPrice.TextScaled = false
						oldPrice.TextSize = 11
						oldPrice.TextTruncate = Enum.TextTruncate.AtEnd
					end
					local oldPriceStroke = Instance.new("UIStroke")
					oldPriceStroke.Name = "OldPriceStroke"
					oldPriceStroke.Color = Color3.fromRGB(5, 8, 15)
					oldPriceStroke.Thickness = 1
					oldPriceStroke.Transparency = 0.35
					oldPriceStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
					oldPriceStroke.Parent = oldPrice

					--[[ Зачёркивание — отдельным Frame 2px ровно по центру текста.
						Ширину меряем TextService по фактическому тексту (раньше
						было #text*5 и линия не всегда дотягивалась/перекрывала
						буквы несимметрично). Фолбэк — старая оценка по длине. ]]
					local strikeW = math.clamp(#oldPrice.Text * 5, 18, 70)
					local okTextSize, measuredSize = pcall(function()
						return game:GetService("TextService"):GetTextSize(oldPrice.Text, oldPrice.TextSize, oldPrice.Font, Vector2.new(10000, 14))
					end)
					if okTextSize and measuredSize and measuredSize.X > 0 then
						strikeW = math.clamp(math.ceil(measuredSize.X) + 2, 18, 110)
					end
					local strike = Instance.new("Frame")
					strike.Name = "Strike"
					strike.AnchorPoint = Vector2.new(0.5, 0.5)
					strike.Position = UDim2.new(0.5, 0, 0.5, 0)
					strike.Size = UDim2.new(0, strikeW, 0, 2)
					strike.BackgroundColor3 = Color3.fromRGB(205, 135, 135)
					strike.BorderSizePixel = 0
					strike.ZIndex = 40
					strike.Parent = oldPrice
					local strikeC = Instance.new("UICorner")
					strikeC.CornerRadius = UDim.new(1, 0)
					strikeC.Parent = strike

					-- Новая цена при скидке крупнее обычной (текст не меняем —
					-- его уже посчитал formatPriceLabel той же формулой, что сервер).
					priceTag.TextSize = CASE_RUNTIME.MobileUI.IsMobile() and 16 or (currency == "Crystals" and 22 or 20) -- [MOBILE] при скидке цена остаётся единой 16; Desktop — прежние 22/20
				end

				if currency == "Free" then
					CASE_RUNTIME.freeTimerLabels[cInfo.Id] = {Label = priceTag, CaseInfo = cInfo, Icon = pillIcon}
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
				if CASE_RUNTIME.MobileUI.IsMobile() then -- [MOBILE] бейдж «ВЫБРАН»: единый размер 9 во всех карточках
					selected.TextScaled = false
					selected.TextSize = 9
					selected.TextTruncate = Enum.TextTruncate.AtEnd
				end
				CASE_RUNTIME.addCorner(selected, 6)
				CASE_RUNTIME.addStroke(selected, Color3.fromRGB(255, 226, 124), 1, 0.12)
				table.insert(CASE_RUNTIME.caseCardVisuals, {
					Id = cInfo.Id,
					Card = card,
					Stroke = cardStroke,
					BaseStrokeColor = cardAccent,
					Badge = selected,
				})

				card.Activated:Connect(function()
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
					CASE_RUNTIME.savedCatalogCanvasPosition = CASE_RUNTIME.casesContainer.CanvasPosition -- [SCROLL-SAVE] перед входом в кейс
					CASE_RUNTIME.openExclusiveModal(CASE_RUNTIME.casePanel)
				end)
			end

			syncSectionHeight()
			CASE_RUNTIME.trackCaseCatalogConnection(gridLayout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(syncSectionHeight))
		end
	end

	CASE_RUNTIME.updateActiveCaseCardSelection()
	CASE_RUNTIME.refreshFreeTimersUI()
	CASE_RUNTIME.caseCatalogSignature = catalogSignature
	CASE_RUNTIME.caseCatalogBuilt = true
	task.defer(CASE_RUNTIME.updateCasesCanvasSize)
	CASE_RUNTIME.restoreCatalogScroll() -- [SCROLL-SAVE] вернуть позицию скролла после перестроения списка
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

function CASE_RUNTIME.returnToCaseSelector()
	-- Закрытие конкретного кейса крестиком (×): полностью сбрасываем локальное
	-- состояние текущего кейса (твины, трекер, авто-режим, превью/оверлеи) и
	-- возвращаем игрока в меню выбора кейсов.
	CASE_RUNTIME.autoSpinRemembered = false
	CASE_RUNTIME.wasCaseMinimizedOnLeave = false
	CASE_RUNTIME.isCaseMinimized = false
	CASE_RUNTIME.isSpinning = false
	CASE_RUNTIME.spinGeneration += 1
	if CASE_RUNTIME.cancelActiveSpinTweens then CASE_RUNTIME.cancelActiveSpinTweens() end
	if CASE_RUNTIME.stopPointerTracker then CASE_RUNTIME.stopPointerTracker() end
	if CASE_RUNTIME.hideUltraStage2 then CASE_RUNTIME.hideUltraStage2() end
	if CASE_RUNTIME.UnboxFx and CASE_RUNTIME.UnboxFx.Reveal and CASE_RUNTIME.UnboxFx.Reveal.Visible then
		CASE_RUNTIME.UnboxFx.Hide(true)
	end
	if CASE_RUNTIME.skinDetailsOverlay and CASE_RUNTIME.skinDetailsOverlay.Visible then
		CASE_RUNTIME.detailsOpenGeneration = (CASE_RUNTIME.detailsOpenGeneration or 0) + 1
		CASE_RUNTIME.skinDetailsOverlay.Visible = false
	end
	CASE_RUNTIME.setAutoSpin(false)
	if CASE_RUNTIME.hideMiniDropFeed then CASE_RUNTIME.hideMiniDropFeed() end
	CASE_RUNTIME.resultPill.Visible = false
	CASE_RUNTIME.winBanner.TextColor3 = CASE_RUNTIME.THEME.TextMain
	if CASE_RUNTIME.rebuildPreviewLanes then
		CASE_RUNTIME.rebuildPreviewLanes(CASE_RUNTIME.selectedOpenCount, CASE_RUNTIME.currentCaseId)
	end
	CASE_RUNTIME.refreshOpenButtonState()
	local rebuildOk, rebuildErr = pcall(CASE_RUNTIME.rebuildCaseButtons) -- [FIX] как в обработчике CASES: ошибка перестроения не должна блокировать каталог и оставлять затемнение без окна
	if not rebuildOk then
		warn("[CaseClient] rebuildCaseButtons error (returnToCaseSelector):", rebuildErr)
	end
	local openOk, openErr = pcall(CASE_RUNTIME.openExclusiveModal, CASE_RUNTIME.selectorModal)
	if not openOk then
		warn("[CaseClient] openExclusiveModal(selector) error:", openErr)
		pcall(function() CASE_RUNTIME.applyModalVisibility(nil) end)
		CASE_RUNTIME.modalBackdrop.Visible = false
		CASE_RUNTIME.modalBackdrop.Active = false
	end
end

CASE_RUNTIME.closeCaseBtn.Activated:Connect(CASE_RUNTIME.returnToCaseSelector)

CASE_RUNTIME.casesSquareBtn.Activated:Connect(function()
	if CASE_RUNTIME.isSpinning then return end
	if CASE_RUNTIME.selectorModal.Visible then
		CASE_RUNTIME.closeAllModals()
	else
		-- [FIX] Перестроение каталога идёт ДО открытия окна в том же обработчике: любая ошибка внутри
		-- rebuildCaseButtons (атлас/данные) раньше обрывала обработчик, окно не показывалось, а уже
		-- включённое затемнение оставалось висеть поверх всего интерфейса. Теперь: rebuild под pcall
		-- (при ошибке каталог откроется на кэше), открытие — под pcall, при ошибке открытия затемнение
		-- принудительно выключается (экран никогда не остаётся затемнённым без окна).
		local rebuildOk, rebuildErr = pcall(CASE_RUNTIME.rebuildCaseButtons)
		if not rebuildOk then
			warn("[CaseClient] rebuildCaseButtons error (открываю каталог как есть):", rebuildErr)
		end
		local openOk, openErr = pcall(CASE_RUNTIME.openExclusiveModal, CASE_RUNTIME.selectorModal)
		if not openOk then
			warn("[CaseClient] openExclusiveModal(selector) error:", openErr)
			pcall(function() CASE_RUNTIME.applyModalVisibility(nil) end)
			CASE_RUNTIME.modalBackdrop.Visible = false
			CASE_RUNTIME.modalBackdrop.Active = false
		end
	end
end)

CASE_RUNTIME.closeBtn.Activated:Connect(CASE_RUNTIME.closeAllModals)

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

function CASE_RUNTIME.startPointerTracker(laneStrip, pointerFrame, duration, cardWOverride, totalCardsOverride)
	CASE_RUNTIME.stopPointerTracker()

	local step = (cardWOverride or CASE_RUNTIME.CARD_WIDTH) + CASE_RUNTIME.CARD_GAP
	local maxCells = totalCardsOverride or CASE_RUNTIME.TOTAL_CARDS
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
		if cellIndex >= 1 and cellIndex <= maxCells then
			if lastCellIndex ~= nil and cellIndex ~= lastCellIndex then
				local progress = math.clamp((os.clock() - startClock) / totalDur, 0, 1)
				CASE_RUNTIME.emitSfx("CaseTick", progress)
			end
			lastCellIndex = cellIndex
		end
	end)
end

-- Кэш параметров мягкого эллиптического свечения для ячеек рулетки
CASE_RUNTIME.REEL_GLOW_PEAK = {
	["Ширпотреб"] = 0.24,
	["Армейское"] = 0.34,
	["Армейское качество"] = 0.34,
	["Запрещённое"] = 0.38,
	["Запрещенное"] = 0.38,
	["Засекреченное"] = 0.40,
	["Тайное"] = 0.42,
	["Нож/Перчатки"] = 0.46,
	["Нож/перчатки"] = 0.46,
	["Ножи/перчатки"] = 0.46,
	["Нож"] = 0.46,
	["Перчатки"] = 0.46,
	["Редкий предмет"] = 0.46,
	["Ультра-редкий"] = 0.62,
}

CASE_RUNTIME.reelGlowCurves = {}
function CASE_RUNTIME.getReelGlowCurve(layers, peakTotal)
	local key = tostring(layers) .. "_" .. tostring(math.floor(peakTotal * 100 + 0.5))
	local cached = CASE_RUNTIME.reelGlowCurves[key]
	if cached then return cached end
	local k = 2.35
	local expk = math.exp(-k)
	local denom = 1 - expk
	local out = {}
	local prevCum = 0
	for i = layers - 1, 0, -1 do
		local fInner = i / layers
		local g = math.max(0, math.exp(-k * fInner * fInner) - expk) / denom
		local tgt = peakTotal * g
		local a = math.clamp((tgt - prevCum) / math.max(1e-6, 1 - prevCum), 0, 1)
		prevCum = prevCum + a * (1 - prevCum)
		local frac = 0.14 + 0.86 * ((i + 1) / layers)
		table.insert(out, { Frac = frac, Transparency = 1 - a })
	end
	CASE_RUNTIME.reelGlowCurves[key] = out
	return out
end

function CASE_RUNTIME.addReelTextOutline(label, thickness)
	local s = Instance.new("UIStroke")
	s.Thickness = thickness or 1.4
	s.Color = Color3.fromRGB(6, 10, 20)
	s.Transparency = 0.16
	s.LineJoinMode = Enum.LineJoinMode.Round
	s.Parent = label
	return s
end

function CASE_RUNTIME.color3ToHex(col)
	if typeof(col) ~= "Color3" then return "#FFFFFF" end
	return string.format("#%02X%02X%02X", math.clamp(math.floor(col.R * 255 + 0.5), 0, 255), math.clamp(math.floor(col.G * 255 + 0.5), 0, 255), math.clamp(math.floor(col.B * 255 + 0.5), 0, 255))
end

function CASE_RUNTIME.createCard(parentStrip, item, index, caseId, cardHeight, cardWOverride)
	local h = cardHeight or 186
	local mode = (h >= 160) and 1 or ((h >= 120) and 2 or ((h >= 100) and 3 or ((h >= 80) and 4 or 5)))
	local cardW = cardWOverride or CASE_RUNTIME.CARD_WIDTH

	-- Прозрачная ячейка без рамки, двойной обводки и тёмной коробки.
	local card = Instance.new("Frame")
	card.Name = "Card_" .. tostring(index)
	card.Size = UDim2.new(0, cardW, 0, h)
	card.Position = UDim2.new(0, (index - 1) * (cardW + CASE_RUNTIME.CARD_GAP), 0.5, -math.floor(h * 0.5))
	card.BackgroundTransparency = 1
	card.BorderSizePixel = 0
	card.ClipsDescendants = false
	card.ZIndex = 33
	card.Parent = parentStrip

	local isMystery = (item.IsMysteryPreview == true) or (item.IsUltra == true and not item._UltraRevealed)
	local rarityColor = isMystery and Color3.fromRGB(255, 94, 247) or (CASE_RUNTIME.RarityColors[item.Rarity] or Color3.fromRGB(148, 163, 184))
	local mutation = isMystery and nil or CASE_RUNTIME.getMutation(item)
	local wear = isMystery and nil or CASE_RUNTIME.getWear(item)
	local glowColor = isMystery and Color3.fromRGB(255, 198, 72) or (mutation and mutation.Color or rarityColor)

	-- Крупная зона оружия по максимуму высоты ячейки, без зазора снизу под указатель
	local imgW, imgH, imgY, nameY, nameH, nameSize, metaY, metaH, metaSize
	local glowW, glowH, glowLayers, peakAlpha
	if mode == 1 then
		imgW, imgH, imgY = cardW - 4, 140, 2
		nameY, nameH, nameSize = 142, 17, 12
		metaY, metaH, metaSize = 160, 18, 13
		glowW, glowH, glowLayers = cardW - 2, 146, 16
		peakAlpha = mutation and 0.46 or (CASE_RUNTIME.REEL_GLOW_PEAK[item.Rarity] or 0.34)
	elseif mode == 2 then
		imgW, imgH, imgY = cardW - 6, 86, 0
		nameY, nameH, nameSize = 86, 15, 11
		metaY, metaH, metaSize = 102, 16, 12
		glowW, glowH, glowLayers = cardW - 6, 102, 14
		peakAlpha = mutation and 0.44 or (CASE_RUNTIME.REEL_GLOW_PEAK[item.Rarity] or 0.32)
	elseif mode == 3 then
		imgW, imgH, imgY = cardW - 8, 72, -1
		nameY, nameH, nameSize = 71, 15, 11
		metaY, metaH, metaSize = 87, 15, 11
		glowW, glowH, glowLayers = cardW - 8, 88, 12
		peakAlpha = mutation and 0.42 or (CASE_RUNTIME.REEL_GLOW_PEAK[item.Rarity] or 0.30)
	elseif mode == 4 then
		imgW, imgH, imgY = cardW - 8, 52, 1
		nameY, nameH, nameSize = 53, 15, 10
		metaY, metaH, metaSize = 69, 15, 10
		glowW, glowH, glowLayers = cardW - 10, 62, 8
		peakAlpha = mutation and 0.42 or (CASE_RUNTIME.REEL_GLOW_PEAK[item.Rarity] or 0.30)
	else
		imgW, imgH, imgY = 60, 58, 5
		nameY, nameH, nameSize = 11, 28, 10
		metaY, metaH, metaSize = 40, 18, 10
		glowW, glowH, glowLayers = 74, 66, 6
		peakAlpha = mutation and 0.42 or (CASE_RUNTIME.REEL_GLOW_PEAK[item.Rarity] or 0.30)
	end

	-- Мягкий многослойный эллиптический гауссов ореол (без колец, обводок и прямоугольных краёв)
	local glowCenterY = math.floor(imgY + imgH * 0.5)
	local glowHolder = Instance.new("Frame")
	glowHolder.Name = "SoftReelGlow"
	glowHolder.AnchorPoint = Vector2.new(0.5, 0.5)
	glowHolder.Position = (mode == 5) and UDim2.new(0, 34, 0.5, 0) or UDim2.new(0.5, 0, 0, glowCenterY)
	glowHolder.Size = UDim2.new(0, glowW, 0, glowH)
	glowHolder.BackgroundTransparency = 1
	glowHolder.BorderSizePixel = 0
	glowHolder.Active = false
	glowHolder.ZIndex = 33
	glowHolder.Parent = card

	local curve = CASE_RUNTIME.getReelGlowCurve(glowLayers, peakAlpha)
	for i = 1, #curve do
		local layerSpec = curve[i]
		local gLayer = Instance.new("Frame")
		gLayer.AnchorPoint = Vector2.new(0.5, 0.5)
		gLayer.Position = UDim2.fromScale(0.5, 0.5)
		gLayer.Size = UDim2.fromScale(layerSpec.Frac, layerSpec.Frac)
		gLayer.BackgroundColor3 = glowColor
		gLayer.BackgroundTransparency = layerSpec.Transparency
		gLayer.BorderSizePixel = 0
		gLayer.Active = false
		gLayer.ZIndex = 33
		gLayer.Parent = glowHolder
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0.5, 0)
		c.Parent = gLayer
	end

	-- Сам скин крупным планом: прозрачный фон, без рамки и без внутренней коробки
	local image = Instance.new("ImageLabel")
	image.Name = "SkinImage"
	image.AnchorPoint = (mode == 5) and Vector2.new(0, 0.5) or Vector2.new(0.5, 0)
	image.Position = (mode == 5) and UDim2.new(0, 4, 0.5, 0) or UDim2.new(0.5, 0, 0, imgY)
	image.Size = UDim2.new(0, imgW, 0, imgH)
	image.BackgroundTransparency = 1
	image.BorderSizePixel = 0
	image.ScaleType = Enum.ScaleType.Fit
	image.ZIndex = 34
	image:SetAttribute("NoAutoIcon", true)
	if not isMystery then
		image.ImageColor3 = Color3.new(1, 1, 1)
		CASE_RUNTIME.applySkinSprite(image, item, caseId)
	else
		-- В основной ленте прокрута летит строго золотисто-фиолетовый знак вопроса (без спойлера скина и названия)
		local mysteryIcon = "rbxassetid://104199196070625"
		local uMod = CASE_RUNTIME.ReplicatedStorage:FindFirstChild("UltraSkinsConfig")
		if uMod and uMod:IsA("ModuleScript") then
			local okU, resU = pcall(require, uMod)
			if okU and typeof(resU) == "table" and typeof(resU.MYSTERY_ICON) == "string" and resU.MYSTERY_ICON ~= "" then
				mysteryIcon = resU.MYSTERY_ICON
			end
		end
		image.Image = mysteryIcon
		image.ImageRectOffset = Vector2.zero
		image.ImageRectSize = Vector2.zero
		image.ScaleType = Enum.ScaleType.Fit
		image.ImageColor3 = Color3.new(1, 1, 1)
		image:SetAttribute("_LastIconKey", "ULTRA_MYSTERY")
	end
	image.Parent = card

	-- Если есть мутация — лёгкая подпись без коробки слева сверху (центр под стрелку свободен)
	if mutation then
		local mutLbl = Instance.new("TextLabel")
		mutLbl.Name = "MutationTag"
		mutLbl.Position = UDim2.new(0, 6, 0, mode == 3 and 2 or 4)
		mutLbl.Size = UDim2.new(0, math.floor(cardW * 0.56), 0, 14)
		mutLbl.BackgroundTransparency = 1
		mutLbl.Font = CASE_RUNTIME.FONT_BOLD
		mutLbl.TextSize = mode == 1 and 10 or 9
		mutLbl.TextColor3 = mutation.Color
		mutLbl.TextXAlignment = Enum.TextXAlignment.Left
		mutLbl.TextTruncate = Enum.TextTruncate.AtEnd
		mutLbl.Text = "• " .. mutation.Name .. " ×" .. tostring(mutation.Multiplier)
		mutLbl.ZIndex = 35
		mutLbl.Parent = card
		CASE_RUNTIME.addReelTextOutline(mutLbl, 1.3)
	end

	-- Название скина: одна чёткая жирная строка с контуром (или 2 строки в компактном ×9/×10)
	local nameLabel = Instance.new("TextLabel")
	nameLabel.Name = "CardName"
	nameLabel.Size = (mode == 5) and UDim2.new(1, -70, 0, nameH) or UDim2.new(1, -10, 0, nameH)
	nameLabel.Position = (mode == 5) and UDim2.new(0, 66, 0, nameY) or UDim2.new(0, 5, 0, nameY)
	nameLabel.BackgroundTransparency = 1
	nameLabel.Font = CASE_RUNTIME.FONT_BOLD
	nameLabel.TextSize = nameSize
	nameLabel.TextColor3 = Color3.fromRGB(246, 250, 255)
	nameLabel.TextTruncate = Enum.TextTruncate.AtEnd
	nameLabel.TextWrapped = (mode == 5)
	nameLabel.TextXAlignment = (mode == 5) and Enum.TextXAlignment.Left or Enum.TextXAlignment.Center
	nameLabel.TextYAlignment = Enum.TextYAlignment.Center
	nameLabel.Text = isMystery and "???" or tostring(item.Name or "")
	if isMystery then nameLabel.TextColor3 = Color3.fromRGB(255, 224, 132) end
	nameLabel.ZIndex = 35
	nameLabel.Parent = card
	CASE_RUNTIME.addReelTextOutline(nameLabel, mode == 1 and 1.5 or 1.3)

	-- Износ (коротким цветным тегом) + крупная золотая цена без наложений и коробок
	local priceOrRarityLabel = Instance.new("TextLabel")
	priceOrRarityLabel.Name = "BottomMeta"
	priceOrRarityLabel.Size = (mode == 5) and UDim2.new(1, -70, 0, metaH) or UDim2.new(1, -10, 0, metaH)
	priceOrRarityLabel.Position = (mode == 5) and UDim2.new(0, 66, 0, metaY) or UDim2.new(0, 5, 0, metaY)
	priceOrRarityLabel.BackgroundTransparency = 1
	priceOrRarityLabel.Font = CASE_RUNTIME.FONT_BOLD
	priceOrRarityLabel.TextSize = metaSize
	priceOrRarityLabel.RichText = true
	priceOrRarityLabel.TextColor3 = Color3.fromRGB(255, 218, 86)
	priceOrRarityLabel.TextTruncate = Enum.TextTruncate.AtEnd
	priceOrRarityLabel.TextXAlignment = (mode == 5) and Enum.TextXAlignment.Left or Enum.TextXAlignment.Center
	priceOrRarityLabel.TextYAlignment = Enum.TextYAlignment.Center
	local priceStr = "$" .. CASE_RUNTIME.formatCompactMoney(item.Price or 0)
	if isMystery then
		priceOrRarityLabel.Text = '<font color="#FF5EF7">УЛЬТРА-РЕДКИЙ</font>'
	elseif wear then
		priceOrRarityLabel.Text = string.format('<font color="%s">%s</font>  <font color="#FFDA56">%s</font>', CASE_RUNTIME.color3ToHex(wear.Color), wear.Short, priceStr)
	else
		priceOrRarityLabel.Text = priceStr
	end
	priceOrRarityLabel.ZIndex = 35
	priceOrRarityLabel.Parent = card
	CASE_RUNTIME.addReelTextOutline(priceOrRarityLabel, mode == 1 and 1.5 or 1.35)

	return card
end

function CASE_RUNTIME.createLaneContainer(parentHolder, laneIndex, lanesCount, laneHeight, laneGap, borderColor, gridOpts)
	local frame = Instance.new("Frame")
	frame.Name = "RouletteLane_" .. tostring(laneIndex)
	if gridOpts and (gridOpts.Cols or 1) > 1 then
		local cols = gridOpts.Cols
		local colGap = gridOpts.ColGap or 10
		local laneW = gridOpts.LaneW
		local row = math.floor((laneIndex - 1) / cols)
		local col = (laneIndex - 1) % cols
		local rows = math.ceil(lanesCount / cols)
		local isSoloLast = (row == rows - 1) and ((lanesCount % cols) == 1)
		if isSoloLast then
			frame.Size = UDim2.new(1, 0, 0, laneHeight)
			frame.Position = UDim2.new(0, 0, 0, row * (laneHeight + laneGap))
		else
			frame.Size = UDim2.new(0, laneW, 0, laneHeight)
			frame.Position = UDim2.new(0, col * (laneW + colGap), 0, row * (laneHeight + laneGap))
		end
	else
		frame.Size = UDim2.new(1, 0, 0, laneHeight)
		frame.Position = UDim2.new(0, 0, 0, (laneIndex - 1) * (laneHeight + laneGap))
	end
	frame.BackgroundColor3 = Color3.new(1, 1, 1)
	frame.BorderSizePixel = 0
	frame.ClipsDescendants = true
	frame.ZIndex = 31
	frame.Parent = parentHolder
	CASE_RUNTIME.addCorner(frame, lanesCount > 1 and (lanesCount >= 7 and 10 or 12) or 16)
	CASE_RUNTIME.addGradient(frame, CASE_RUNTIME.CASE_UI.ReelSurface, Color3.fromRGB(7, 13, 24), 90)
	CASE_RUNTIME.addStroke(frame, CASE_RUNTIME.CASE_UI.ReelBorder, lanesCount > 1 and 1.2 or 1.8, 0.22)

	-- Линия-указатель центра лежит позади крупных скинов и текста (не режет название и цену)
	local ptr = Instance.new("Frame")
	ptr.Name = "Pointer"
	ptr.Size = UDim2.new(0, 2, 1, 0)
	ptr.Position = UDim2.new(0.5, -1, 0, 0)
	ptr.BackgroundColor3 = Color3.fromRGB(255, 198, 70)
	ptr.BackgroundTransparency = 0.28
	ptr.BorderSizePixel = 0
	ptr.ZIndex = 32
	ptr.Parent = frame

	local stripCardW = (gridOpts and gridOpts.CardW) or CASE_RUNTIME.CARD_WIDTH
	local stripTotalCards = (gridOpts and gridOpts.TotalCards) or CASE_RUNTIME.TOTAL_CARDS
	local laneStrip = Instance.new("Frame")
	laneStrip.Name = "Strip"
	laneStrip.Size = UDim2.new(0, stripTotalCards * (stripCardW + CASE_RUNTIME.CARD_GAP) + 32, 1, 0)
	laneStrip.Position = UDim2.new(0, 0, 0, 0)
	laneStrip.BackgroundTransparency = 1
	laneStrip.ZIndex = 32
	laneStrip.Parent = frame

	local function makeEdgeFade(name, position, transparencySequence)
		local fade = Instance.new("Frame")
		fade.Name = name
		fade.Size = UDim2.new(0, 52, 1, 0)
		fade.Position = position
		fade.BackgroundColor3 = Color3.fromRGB(9, 16, 28)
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
		NumberSequenceKeypoint.new(0, 0.14),
		NumberSequenceKeypoint.new(0.52, 0.54),
		NumberSequenceKeypoint.new(1, 1),
	})
	makeEdgeFade("ReelRightEdgeFade", UDim2.new(1, -52, 0, 0), {
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.48, 0.54),
		NumberSequenceKeypoint.new(1, 0.14),
	})

	local tipH = lanesCount == 1 and 12 or (lanesCount == 2 and 11 or 9)
	local tipSize = lanesCount == 1 and 14 or (lanesCount == 2 and 12 or 10)
	local function makePointerTip(name, symbol, position, anchorPoint)
		local tip = Instance.new("TextLabel")
		tip.Name = name
		tip.AnchorPoint = anchorPoint
		tip.Size = UDim2.new(0, 22, 0, tipH)
		tip.Position = position
		tip.BackgroundTransparency = 1
		tip.Font = CASE_RUNTIME.FONT_BLACK
		tip.Text = symbol
		tip.TextSize = tipSize
		tip.TextColor3 = Color3.fromRGB(255, 206, 84)
		tip.TextStrokeColor3 = Color3.fromRGB(92, 54, 14)
		tip.TextStrokeTransparency = 0.2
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
	local lanesCount = math.clamp(math.floor(tonumber(count) or 1), 1, CASE_RUNTIME.HARD_MAX_OPEN_COUNT)
	local preset = CASE_RUNTIME.CASE_LAYOUT_PRESETS[lanesCount] or CASE_RUNTIME.CASE_LAYOUT_PRESETS[1]
	local holderWidth = preset.PanelW - (CASE_RUNTIME.CASE_CONTENT_MARGIN * 2)
	local laneHeight = preset.LaneH
	local laneGap = preset.LaneGap
	local cardHeight = preset.CardH
	local cols = preset.Cols or 1
	local colGap = preset.ColGap or 10
	local cardW = preset.CardW or CASE_RUNTIME.CARD_WIDTH
	local totalCards = preset.TotalCards or CASE_RUNTIME.TOTAL_CARDS
	local laneW = (cols > 1) and math.floor((holderWidth - colGap * (cols - 1)) / cols) or holderWidth
	local caseObj = CASE_RUNTIME.CasesData.GetCaseById(caseId)
	local items = (caseObj and caseObj.Items and #caseObj.Items > 0) and caseObj.Items or nil
	local keyParts = {
		tostring(caseId), tostring(lanesCount), tostring(preset.PanelW), tostring(preset.PanelH),
		tostring(laneHeight), tostring(laneGap), tostring(cardHeight), tostring(cols),
		tostring(colGap), tostring(cardW), tostring(totalCards), tostring(CASE_RUNTIME.currentAccentColor),
	}
	for _, item in ipairs(items or {}) do
		table.insert(keyParts, table.concat({
			tostring(item.Name), tostring(item.Rarity), tostring(item.Price),
			tostring(item.IconKey), tostring(item.SlotIndex),
		}, "\\31"))
	end
	local previewCacheKey = table.concat(keyParts, "\\30")
	if CASE_RUNTIME.previewLanesCacheKey == previewCacheKey and #CASE_RUNTIME.reelsHolder:GetChildren() > 0 then
		return
	end

	CASE_RUNTIME.previewLanesCacheKey = nil
	CASE_RUNTIME.reelsHolder:ClearAllChildren()

	for lane = 1, lanesCount do
		local rows = math.ceil(lanesCount / cols)
		local row = math.floor((lane - 1) / cols)
		local isSoloLast = (cols > 1) and (row == rows - 1) and ((lanesCount % cols) == 1)
		local effectiveLaneW = isSoloLast and holderWidth or laneW
		local visibleCardsCount = math.ceil(effectiveLaneW / (cardW + CASE_RUNTIME.CARD_GAP)) + 4
		local _, laneStrip = CASE_RUNTIME.createLaneContainer(
			CASE_RUNTIME.reelsHolder,
			lane,
			lanesCount,
			laneHeight,
			laneGap,
			CASE_RUNTIME.currentAccentColor,
			{ Cols = cols, ColGap = colGap, LaneW = laneW, CardW = cardW, TotalCards = totalCards }
		)

		if items then
			for i = 1, visibleCardsCount do
				local sampleItem = items[((i + lane * 2 - 1) % #items) + 1]
				local previewWearId = CASE_RUNTIME.WEAR_ORDER[((i + lane) % #CASE_RUNTIME.WEAR_ORDER) + 1]
				CASE_RUNTIME.createCard(laneStrip, CASE_RUNTIME.makePreviewItemWithWear(sampleItem, previewWearId), i, caseId, cardHeight, cardW)
			end
		end
	end
	CASE_RUNTIME.previewLanesCacheKey = previewCacheKey
end

function CASE_RUNTIME.highlightWonCard(card, item)
	if not card or not card.Parent or not item then return end

	local mutation = CASE_RUNTIME.getMutation(item)
	local wear = CASE_RUNTIME.getWear(item)
	local rarityColor = CASE_RUNTIME.RarityColors[item.Rarity] or CASE_RUNTIME.THEME.Gold
	local accentColor = mutation and mutation.Color or rarityColor
	local priceStr = "$" .. CASE_RUNTIME.formatCompactMoney(item.Price or 0)

	-- Карточка остаётся полностью без рамки и коробки — усиливаем только мягкий ореол и цену
	card.BackgroundTransparency = 1
	local glow = card:FindFirstChild("SoftReelGlow")
	if glow and glow:IsA("Frame") then
		for _, child in ipairs(glow:GetChildren()) do
			if child:IsA("Frame") then
				child.BackgroundColor3 = accentColor
				local curAlpha = 1 - child.BackgroundTransparency
				local nextT = 1 - math.min(0.65, curAlpha * 1.32)
				CASE_RUNTIME.TweenService:Create(child, TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
					BackgroundTransparency = nextT,
				}):Play()
			end
		end
	end

	local isMystery = (item.IsMysteryPreview == true) or (item.IsUltra == true and not item._UltraRevealed)
	local bottomMeta = card:FindFirstChild("BottomMeta")
	if bottomMeta and bottomMeta:IsA("TextLabel") then
		if isMystery then
			bottomMeta.Text = '<font color="#FFE066">★ РАСКРЫТИЕ... ★</font>'
		elseif wear then
			bottomMeta.Text = string.format('<font color="%s">%s</font>  <font color="#7CFFAF">%s</font>', CASE_RUNTIME.color3ToHex(wear.Color), wear.Short, priceStr)
		else
			bottomMeta.Text = string.format('<font color="#7CFFAF">%s</font>', priceStr)
		end
	end
	if not isMystery then
		local qBadge = card:FindFirstChild("MysteryBadge")
		if qBadge and qBadge:IsA("ImageLabel") then
			local fadeTw = CASE_RUNTIME.TweenService:Create(qBadge, TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				ImageTransparency = 1,
			})
			fadeTw:Play()
			task.delay(0.48, function()
				if qBadge and qBadge.Parent then qBadge:Destroy() end
			end)
		elseif qBadge then
			qBadge:Destroy()
		end
		local img = card:FindFirstChild("SkinImage")
		if img and img:IsA("ImageLabel") then
			local wasMysteryIcon = (img:GetAttribute("_LastIconKey") == "ULTRA_MYSTERY")
			local wasDark = (img.ImageColor3.R < 0.35 and img.ImageColor3.G < 0.35 and img.ImageColor3.B < 0.35)
			CASE_RUNTIME.applySkinSprite(img, item, item.CaseId)
			if item.IsUltra and (wasMysteryIcon or wasDark) then
				img.ImageColor3 = Color3.fromRGB(18, 16, 26)
				CASE_RUNTIME.TweenService:Create(img, TweenInfo.new(0.65, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
					ImageColor3 = Color3.new(1, 1, 1),
				}):Play()
			else
				img.ImageColor3 = Color3.new(1, 1, 1)
			end
		end
		if item.IsUltra and mutation and not card:FindFirstChild("MutationTag") then
			local mutLbl = Instance.new("TextLabel")
			mutLbl.Name = "MutationTag"
			mutLbl.Position = UDim2.new(0, 6, 0, 4)
			mutLbl.Size = UDim2.new(0, 120, 0, 14)
			mutLbl.BackgroundTransparency = 1
			mutLbl.Font = CASE_RUNTIME.FONT_BOLD
			mutLbl.TextSize = 10
			mutLbl.TextColor3 = mutation.Color
			mutLbl.TextXAlignment = Enum.TextXAlignment.Left
			mutLbl.TextTruncate = Enum.TextTruncate.AtEnd
			mutLbl.Text = "• " .. mutation.Name .. " ×" .. tostring(mutation.Multiplier)
			mutLbl.ZIndex = 35
			mutLbl.Parent = card
			CASE_RUNTIME.addReelTextOutline(mutLbl, 1.3)
		end
		local nm = card:FindFirstChild("CardName")
		if nm and nm:IsA("TextLabel") then
			nm.Text = tostring(item.Name or "")
			nm.TextColor3 = item.IsUltra and Color3.fromRGB(255, 198, 252) or Color3.fromRGB(246, 250, 255)
		end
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

CASE_RUNTIME.openBtn.Activated:Connect(CASE_RUNTIME.MobileUI.Debounced(CASE_RUNTIME.triggerCaseSpin, 0.4)) -- [MOBILE] только Phone/Tablet (антидабл-тап)

CASE_RUNTIME.autoSpinBtn.Activated:Connect(function()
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


-- =========================================================================
-- ДВУХЭТАПНЫЙ УЛЬТРА-РЕДКИЙ РОЛЛ (ЭТАП 2: СКИН + ИЗНОС + МУТАЦИЯ)
-- Клиент только проигрывает анимацию строго по серверным результатам.
-- =========================================================================
CASE_RUNTIME.ULTRA_MUTATION_POOL = {
	{ Id = "None",      Name = "Без мутации",   Multiplier = 1,  Color = Color3.fromRGB(162, 174, 198) },
	{ Id = "Dark",      Name = "Тёмная",        Multiplier = 2,  Color = Color3.fromRGB(125, 130, 165) },
	{ Id = "Light",     Name = "Светлая",       Multiplier = 3,  Color = Color3.fromRGB(220, 240, 255) },
	{ Id = "Holy",      Name = "Святая",        Multiplier = 5,  Color = Color3.fromRGB(255, 215, 105) },
	{ Id = "Impulsive", Name = "Импульсивная",  Multiplier = 7,  Color = Color3.fromRGB(255, 105, 75) },
	{ Id = "Rainbow",   Name = "Радужная",      Multiplier = 10, Color = Color3.fromRGB(205, 95, 255) },
	{ Id = "Unknown",   Name = "Неопознанная",  Multiplier = 15, Color = Color3.fromRGB(85, 245, 220) },
}

CASE_RUNTIME.ULTRA_WEAR_POOL = {
	{ Id = "BS", Short = "BS", Label = "Убитый (BS)",     Mult = 0.55, Color = Color3.fromRGB(245, 118, 108) },
	{ Id = "WW", Short = "WW", Label = "Поношенный (WW)", Mult = 0.75, Color = Color3.fromRGB(255, 196, 92) },
	{ Id = "FT", Short = "FT", Label = "После битв (FT)", Mult = 1.00, Color = Color3.fromRGB(228, 234, 246) },
	{ Id = "MW", Short = "MW", Label = "Почти новый (MW)",Mult = 1.20, Color = Color3.fromRGB(122, 218, 255) },
	{ Id = "FN", Short = "FN", Label = "Идеальный (FN)",  Mult = 1.50, Color = Color3.fromRGB(102, 248, 162) },
}

function CASE_RUNTIME.getUltraAccentColor(accentTbl)
	if typeof(accentTbl) == "table" and #accentTbl >= 3 then
		return Color3.fromRGB(
			math.clamp(tonumber(accentTbl[1]) or 255, 0, 255),
			math.clamp(tonumber(accentTbl[2]) or 94, 0, 255),
			math.clamp(tonumber(accentTbl[3]) or 247, 0, 255)
		)
	end
	return Color3.fromRGB(255, 94, 247)
end

function CASE_RUNTIME.ensureUltraStage2Overlay()
	if CASE_RUNTIME.ultraOverlay and CASE_RUNTIME.ultraOverlay.Parent then
		return CASE_RUNTIME.ultraOverlay
	end

	local ov = Instance.new("Frame")
	ov.Name = "UltraStage2Overlay"
	ov.AnchorPoint = Vector2.new(0.5, 0.5)
	ov.Position = UDim2.fromScale(0.5, 0.5)
	ov.Size = UDim2.new(1, -32, 1, -32)
	ov.BackgroundColor3 = Color3.fromRGB(13, 18, 30)
	ov.BackgroundTransparency = 0.02
	ov.BorderSizePixel = 0
	ov.Visible = false
	ov.ClipsDescendants = true
	ov.ZIndex = 130
	ov.Parent = CASE_RUNTIME.casePanel
	CASE_RUNTIME.addCorner(ov, 16)
	CASE_RUNTIME.addStroke(ov, Color3.fromRGB(92, 114, 156), 1.2, 0.32)

	local bgGrad = Instance.new("UIGradient")
	bgGrad.Rotation = 90
	bgGrad.Color = ColorSequence.new(Color3.fromRGB(17, 24, 39), Color3.fromRGB(11, 15, 26))
	bgGrad.Parent = ov

	local title = Instance.new("TextLabel")
	title.Name = "StageTitle"
	title.Position = UDim2.new(0, 22, 0, 12)
	title.Size = UDim2.new(1, -44, 0, 24)
	title.BackgroundTransparency = 1
	title.Font = CASE_RUNTIME.FONT_BLACK
	title.TextSize = 17
	title.TextColor3 = Color3.fromRGB(255, 224, 130)
	title.Text = "✦ УЛЬТРА-РЕДКИЙ ТРОФЕЙ ✦"
	title.ZIndex = 132
	title.Parent = ov

	local sub = Instance.new("TextLabel")
	sub.Name = "StageSubtitle"
	sub.Position = UDim2.new(0, 22, 0, 36)
	sub.Size = UDim2.new(1, -44, 0, 16)
	sub.BackgroundTransparency = 1
	sub.Font = CASE_RUNTIME.FONT_BOLD
	sub.TextSize = 11
	sub.TextColor3 = Color3.fromRGB(152, 168, 198)
	sub.Text = "Повторный прокрут: скин, износ и мутация..."
	sub.ZIndex = 132
	sub.Parent = ov

	local content = Instance.new("Frame")
	content.Name = "StripsContainer"
	content.Position = UDim2.new(0, 22, 0, 62)
	content.Size = UDim2.new(1, -44, 0, 276)
	content.BackgroundTransparency = 1
	content.ZIndex = 131
	content.Parent = ov

	local resultBox = Instance.new("Frame")
	resultBox.Name = "ResultBox"
	resultBox.AnchorPoint = Vector2.new(0.5, 1)
	resultBox.Position = UDim2.new(0.5, 0, 1, -14)
	resultBox.Size = UDim2.new(1, -44, 0, 56)
	resultBox.BackgroundColor3 = Color3.fromRGB(17, 23, 38)
	resultBox.BackgroundTransparency = 0.05
	resultBox.BorderSizePixel = 0
	resultBox.ZIndex = 132
	resultBox.Parent = ov
	CASE_RUNTIME.addCorner(resultBox, 10)
	CASE_RUNTIME.addStroke(resultBox, Color3.fromRGB(255, 214, 102), 1.0, 0.52)

	local rName = Instance.new("TextLabel")
	rName.Name = "ResultName"
	rName.Position = UDim2.new(0, 14, 0, 7)
	rName.Size = UDim2.new(0.70, -16, 0, 21)
	rName.BackgroundTransparency = 1
	rName.Font = CASE_RUNTIME.FONT_BLACK
	rName.TextSize = 15
	rName.TextXAlignment = Enum.TextXAlignment.Left
	rName.TextTruncate = Enum.TextTruncate.AtEnd
	rName.TextColor3 = Color3.fromRGB(255, 228, 146)
	rName.Text = "???"
	rName.ZIndex = 133
	rName.Parent = resultBox

	local rMeta = Instance.new("TextLabel")
	rMeta.Name = "ResultMeta"
	rMeta.Position = UDim2.new(0, 14, 0, 29)
	rMeta.Size = UDim2.new(0.70, -16, 0, 20)
	rMeta.BackgroundTransparency = 1
	rMeta.Font = CASE_RUNTIME.FONT_BOLD
	rMeta.TextSize = 11
	rMeta.RichText = true
	rMeta.TextXAlignment = Enum.TextXAlignment.Left
	rMeta.TextTruncate = Enum.TextTruncate.AtEnd
	rMeta.TextColor3 = Color3.fromRGB(186, 198, 224)
	rMeta.Text = "Ожидание остановки лент..."
	rMeta.ZIndex = 133
	rMeta.Parent = resultBox

	local rPrice = Instance.new("TextLabel")
	rPrice.Name = "ResultPrice"
	rPrice.AnchorPoint = Vector2.new(1, 0.5)
	rPrice.Position = UDim2.new(1, -14, 0.5, 0)
	rPrice.Size = UDim2.new(0.28, -10, 0, 28)
	rPrice.BackgroundTransparency = 1
	rPrice.Font = CASE_RUNTIME.FONT_BLACK
	rPrice.TextSize = 17
	rPrice.TextXAlignment = Enum.TextXAlignment.Right
	rPrice.TextColor3 = Color3.fromRGB(124, 255, 175)
	rPrice.Text = "—"
	rPrice.ZIndex = 133
	rPrice.Parent = resultBox

	CASE_RUNTIME.ultraOverlay = ov
	return ov
end

function CASE_RUNTIME.hideUltraStage2()
	if CASE_RUNTIME.ultraOverlay then
		CASE_RUNTIME.ultraOverlay.Visible = false
		local c = CASE_RUNTIME.ultraOverlay:FindFirstChild("StripsContainer")
		if c then c:ClearAllChildren() end
	end
end

function CASE_RUNTIME.buildUltraStripRow(parent, labelText, yPos, rowH, accent, items, winIndex, cardW, totalCards)
	local gap = 8
	local wrap = Instance.new("Frame")
	wrap.Position = UDim2.new(0, 0, 0, yPos)
	wrap.Size = UDim2.new(1, 0, 0, rowH)
	wrap.BackgroundTransparency = 1
	wrap.ZIndex = 132
	wrap.Parent = parent

	local lbl = Instance.new("TextLabel")
	lbl.Size = UDim2.new(1, 0, 0, 16)
	lbl.BackgroundTransparency = 1
	lbl.Font = CASE_RUNTIME.FONT_BOLD
	lbl.TextSize = 11
	lbl.TextColor3 = accent:Lerp(Color3.fromRGB(220, 228, 244), 0.35)
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.Text = labelText
	lbl.ZIndex = 133
	lbl.Parent = wrap

	local vpH = rowH - 18
	local vp = Instance.new("Frame")
	vp.Position = UDim2.new(0, 0, 0, 18)
	vp.Size = UDim2.new(1, 0, 0, vpH)
	vp.BackgroundColor3 = Color3.fromRGB(9, 13, 24)
	vp.BorderSizePixel = 0
	vp.ClipsDescendants = true
	vp.ZIndex = 132
	vp.Parent = wrap
	CASE_RUNTIME.addCorner(vp, 10)
	CASE_RUNTIME.addStroke(vp, Color3.fromRGB(62, 78, 110), 1.0, 0.42)

	-- Мягкое затемнение левого и правого краёв (крайние карточки не обрезаются резко)
	for side = 1, 2 do
		local fade = Instance.new("Frame")
		fade.Name = (side == 1) and "LeftFade" or "RightFade"
		fade.AnchorPoint = Vector2.new(side == 1 and 0 or 1, 0)
		fade.Position = UDim2.new(side == 1 and 0 or 1, 0, 0, 0)
		fade.Size = UDim2.new(0, 34, 1, 0)
		fade.BackgroundColor3 = Color3.fromRGB(9, 13, 24)
		fade.BorderSizePixel = 0
		fade.ZIndex = 138
		fade.Active = false
		fade.Parent = vp
		local fg = Instance.new("UIGradient")
		fg.Rotation = 0
		fg.Transparency = (side == 1)
			and NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.05), NumberSequenceKeypoint.new(1, 1) })
			or NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(1, 0.05) })
		fg.Parent = fade
	end

	local strip = Instance.new("Frame")
	strip.Name = "Strip"
	strip.AnchorPoint = Vector2.new(0, 0)
	strip.Position = UDim2.new(0.5, -math.floor(cardW * 0.5), 0, 0)
	strip.BackgroundTransparency = 1
	strip.Size = UDim2.new(0, totalCards * (cardW + gap) - gap, 1, 0)
	strip.ZIndex = 133
	strip.Parent = vp

	local cellH = vpH - 10
	for i = 1, totalCards do
		local d = items[i]
		local cell = Instance.new("Frame")
		cell.Name = "StripCell_" .. tostring(i)
		cell.Size = UDim2.new(0, cardW, 0, cellH)
		cell.Position = UDim2.new(0, (i - 1) * (cardW + gap), 0.5, -math.floor(cellH * 0.5))
		cell.BackgroundColor3 = Color3.fromRGB(20, 27, 44):Lerp(d.Color, 0.09)
		cell.BorderSizePixel = 0
		cell.ZIndex = 134
		cell.Parent = strip
		CASE_RUNTIME.addCorner(cell, 8)
		CASE_RUNTIME.addStroke(cell, d.Color, 1.0, i == winIndex and 0.35 or 0.62)

		if d.IconName and d.IconName ~= "" then
			local imgH = math.max(24, cellH - 30)
			local img = Instance.new("ImageLabel")
			img.Name = "SkinImage"
			img.Size = UDim2.new(1, -12, 0, imgH)
			img.Position = UDim2.new(0, 6, 0, 4)
			img.BackgroundTransparency = 1
			img.ScaleType = Enum.ScaleType.Fit
			img.ZIndex = 135
			img:SetAttribute("NoAutoIcon", true)
			local okImg = CASE_RUNTIME.IconsAtlas.ApplySkin(img, d.IconName, nil)
			if d.Silhouette and okImg then
				img.ImageColor3 = Color3.fromRGB(18, 16, 26)
				local mb = Instance.new("ImageLabel")
				mb.Name = "MysteryBadge"
				mb.AnchorPoint = Vector2.new(0.5, 0.5)
				mb.Position = UDim2.new(0.5, 0, 0, 4 + math.floor(imgH * 0.5))
				local bSz = math.max(20, math.floor(imgH * 0.68))
				mb.Size = UDim2.new(0, bSz, 0, bSz)
				mb.BackgroundTransparency = 1
				mb.BorderSizePixel = 0
				mb.ScaleType = Enum.ScaleType.Fit
				mb.Image = tostring(d.MysteryIcon or "rbxassetid://104199196070625")
				mb.ImageTransparency = 0.20
				mb.ZIndex = 136
				mb:SetAttribute("NoAutoIcon", true)
				mb.Parent = cell
			end
			img.Parent = cell
			if not okImg then
				local badge = Instance.new("TextLabel")
				badge.Size = UDim2.new(1, -10, 0, imgH)
				badge.Position = UDim2.new(0, 5, 0, 4)
				badge.BackgroundTransparency = 1
				badge.Font = CASE_RUNTIME.FONT_BLACK
				badge.TextSize = 18
				badge.TextColor3 = d.Color
				badge.Text = d.FallbackGlyph or "?"
				badge.ZIndex = 135
				badge.Parent = cell
			end
		end

		local txt = Instance.new("TextLabel")
		txt.Name = "CellTitle"
		txt.AnchorPoint = Vector2.new(0.5, 1)
		txt.Position = UDim2.new(0.5, 0, 1, -4)
		txt.Size = UDim2.new(1, -8, 0, d.IconName and 22 or (cellH - 8))
		txt.BackgroundTransparency = 1
		txt.Font = CASE_RUNTIME.FONT_BOLD
		txt.TextSize = d.TextSize or 11
		txt.TextWrapped = true
		txt.TextTruncate = Enum.TextTruncate.AtEnd
		txt.TextColor3 = d.Color
		txt.Text = d.Title
		txt.ZIndex = 136
		txt.Parent = cell
	end

	-- Идеально отцентрированный маркер (0.5 Scale + 0 Offset = не зависит от UIScale/экрана!)
	local ptr = Instance.new("Frame")
	ptr.Name = "CenterMarker"
	ptr.AnchorPoint = Vector2.new(0.5, 0)
	ptr.Position = UDim2.new(0.5, 0, 0, 0)
	ptr.Size = UDim2.new(0, 2, 1, 0)
	ptr.BackgroundColor3 = Color3.fromRGB(255, 218, 108)
	ptr.BackgroundTransparency = 0.08
	ptr.BorderSizePixel = 0
	ptr.ZIndex = 140
	ptr.Parent = vp

	for t = 1, 2 do
		local pip = Instance.new("Frame")
		pip.AnchorPoint = Vector2.new(0.5, 0.5)
		pip.Position = UDim2.new(0.5, 0, t == 1 and 0 or 1, t == 1 and 2 or -2)
		pip.Size = UDim2.new(0, 7, 0, 7)
		pip.Rotation = 45
		pip.BackgroundColor3 = Color3.fromRGB(255, 224, 128)
		pip.BorderSizePixel = 0
		pip.ZIndex = 141
		pip.Parent = vp
	end

	return vp, strip, gap
end

function CASE_RUNTIME.playUltraStage2(wonItem, ultraPool, idx, totalUltra, fastActive, myGen)
	local ov = CASE_RUNTIME.ensureUltraStage2Overlay()
	local content = ov:FindFirstChild("StripsContainer")
	local title = ov:FindFirstChild("StageTitle")
	local sub = ov:FindFirstChild("StageSubtitle")
	local resultBox = ov:FindFirstChild("ResultBox")
	local rName = resultBox:FindFirstChild("ResultName")
	local rMeta = resultBox:FindFirstChild("ResultMeta")
	local rPrice = resultBox:FindFirstChild("ResultPrice")
	content:ClearAllChildren()

	local counterTag = (totalUltra > 1) and string.format(" (%d/%d)", idx, totalUltra) or ""
	title.Text = "✦ УЛЬТРА-РЕДКИЙ ТРОФЕЙ" .. counterTag .. " ✦"
	sub.Text = "Знак вопроса выпал! Повторный прокрут: скин, износ и мутация..."
	rName.Text = "???"
	rName.TextColor3 = Color3.fromRGB(255, 228, 146)
	rMeta.Text = "Ожидание остановки лент..."
	if rPrice then rPrice.Text = "—" end
	ov.Visible = true

	local pool = (typeof(ultraPool) == "table" and #ultraPool > 0) and ultraPool or {
		{ Id = wonItem.UltraId, Name = wonItem.Name, ShortName = wonItem.Name, Weapon = "Трофей", TierLabel = wonItem.UltraTierLabel or "Реликт", Accent = wonItem.UltraAccent }
	}
	local winSkinColor = CASE_RUNTIME.getUltraAccentColor(wonItem.UltraAccent)
	local winIndexSkin, totalSkin = 24, 32
	local skinItems = {}
	for i = 1, totalSkin do
		local src = (i == winIndexSkin) and {
			Name = wonItem.Name,
			ShortName = wonItem.Name,
			TierLabel = wonItem.UltraTierLabel or "Ультра",
			Accent = wonItem.UltraAccent,
		} or pool[math.random(1, #pool)]
		local col = CASE_RUNTIME.getUltraAccentColor(src.Accent)
		table.insert(skinItems, {
			Title = "???",
			Color = col,
			IconName = tostring(src.Name or ""),
			Silhouette = true,
			MysteryIcon = "rbxassetid://104199196070625",
			FallbackGlyph = "?",
			TextSize = 11,
		})
	end

	local winWearId = tostring(wonItem.WearId or "FT")
	local wearItems = {}
	local winIndexWear, totalWear = 26, 34
	for i = 1, totalWear do
		local wSrc
		if i == winIndexWear then
			for _, w in ipairs(CASE_RUNTIME.ULTRA_WEAR_POOL) do
				if w.Id == winWearId then wSrc = w break end
			end
			wSrc = wSrc or CASE_RUNTIME.ULTRA_WEAR_POOL[3]
		else
			wSrc = CASE_RUNTIME.ULTRA_WEAR_POOL[math.random(1, #CASE_RUNTIME.ULTRA_WEAR_POOL)]
		end
		table.insert(wearItems, {
			Title = string.format("%s\n×%.2f", wSrc.Label, wSrc.Mult),
			Color = wSrc.Color,
			TextSize = 11,
		})
	end

	local winMutId = tostring(wonItem.MutationId or "None")
	local mutItems = {}
	local winIndexMut, totalMut = 28, 36
	for i = 1, totalMut do
		local mSrc
		if i == winIndexMut then
			for _, m in ipairs(CASE_RUNTIME.ULTRA_MUTATION_POOL) do
				if m.Id == winMutId then mSrc = m break end
			end
			mSrc = mSrc or CASE_RUNTIME.ULTRA_MUTATION_POOL[1]
		else
			if math.random() < 0.42 then
				mSrc = CASE_RUNTIME.ULTRA_MUTATION_POOL[1]
			else
				mSrc = CASE_RUNTIME.ULTRA_MUTATION_POOL[math.random(2, #CASE_RUNTIME.ULTRA_MUTATION_POOL)]
			end
		end
		table.insert(mutItems, {
			Title = (mSrc.Multiplier > 1) and string.format("✦ %s\n×%d", mSrc.Name, mSrc.Multiplier) or "Без мутации\n×1",
			Color = mSrc.Color,
			TextSize = 11,
		})
	end

	local skinW, wearW, mutW = 148, 128, 136
	local _, stS, gapS = CASE_RUNTIME.buildUltraStripRow(content, "1. СКИН (СЕКРЕТНЫЙ ТРОФЕЙ)", 0, 114, Color3.fromRGB(255, 206, 102), skinItems, winIndexSkin, skinW, totalSkin)
	local _, stW, gapW = CASE_RUNTIME.buildUltraStripRow(content, "2. ИЗНОС", 122, 72, Color3.fromRGB(112, 212, 255), wearItems, winIndexWear, wearW, totalWear)
	local _, stM, gapM = CASE_RUNTIME.buildUltraStripRow(content, "3. МУТАЦИЯ", 202, 72, Color3.fromRGB(224, 132, 255), mutItems, winIndexMut, mutW, totalMut)

	local durSkin = fastActive and 0.95 or 1.80
	local durWear = fastActive and 1.30 or 2.45
	local durMut  = fastActive and 1.65 or 3.15
	local holdDur = fastActive and 0.75 or 1.45

	task.wait(0.03)
	if myGen ~= CASE_RUNTIME.spinGeneration then
		CASE_RUNTIME.hideUltraStage2()
		return
	end

	-- Математически точная остановка по центру (Scale 0.5 + точный Offset -center, без зависимости от UIScale!)
	local function launch(strip, idxWin, cw, gap, dur)
		local center = (idxWin - 1) * (cw + gap) + (cw * 0.5)
		local tw = CASE_RUNTIME.TweenService:Create(strip, TweenInfo.new(dur, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), {
			Position = UDim2.new(0.5, -center, 0, 0),
		})
		table.insert(CASE_RUNTIME.activeSpinTweens, tw)
		tw:Play()
	end

	launch(stS, winIndexSkin, skinW, gapS, durSkin)
	launch(stW, winIndexWear, wearW, gapW, durWear)
	launch(stM, winIndexMut,  mutW,  gapM, durMut)

	task.wait(durSkin)
	if myGen ~= CASE_RUNTIME.spinGeneration then CASE_RUNTIME.hideUltraStage2() return end
	local winCell = stS:FindFirstChild("StripCell_" .. tostring(winIndexSkin))
	if winCell then
		local wcImg = winCell:FindFirstChild("SkinImage")
		if wcImg and wcImg:IsA("ImageLabel") then
			CASE_RUNTIME.TweenService:Create(wcImg, TweenInfo.new(0.60, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				ImageColor3 = Color3.new(1, 1, 1),
			}):Play()
		end
		local wcBadge = winCell:FindFirstChild("MysteryBadge")
		if wcBadge and wcBadge:IsA("ImageLabel") then
			CASE_RUNTIME.TweenService:Create(wcBadge, TweenInfo.new(0.42, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				ImageTransparency = 1,
			}):Play()
		end
		local wcTxt = winCell:FindFirstChild("CellTitle")
		if wcTxt and wcTxt:IsA("TextLabel") then
			wcTxt.Text = tostring(wonItem.Name or "???")
		end
	end
	rName.Text = tostring(wonItem.Name or "???")
	rName.TextColor3 = winSkinColor

	task.wait(durWear - durSkin)
	if myGen ~= CASE_RUNTIME.spinGeneration then CASE_RUNTIME.hideUltraStage2() return end
	local wMeta = CASE_RUNTIME.getWear(wonItem)
	rMeta.Text = wMeta and string.format('<font color="%s">Износ: %s (×%.2f)</font>  •  Определяем мутацию...', CASE_RUNTIME.color3ToHex(wMeta.Color), wMeta.Short, wMeta.Multiplier) or "Определяем мутацию..."

	task.wait(durMut - durWear + 0.08)
	if myGen ~= CASE_RUNTIME.spinGeneration then CASE_RUNTIME.hideUltraStage2() return end
	local mutMeta = CASE_RUNTIME.getMutation(wonItem)
	local mutText = mutMeta and string.format('<font color="%s">✦ %s ×%d</font>', CASE_RUNTIME.color3ToHex(mutMeta.Color), mutMeta.Name, mutMeta.Multiplier) or '<font color="#94A3B8">Без мутации</font>'
	local wearText = wMeta and string.format('<font color="%s">%s (×%.2f)</font>', CASE_RUNTIME.color3ToHex(wMeta.Color), wMeta.Short, wMeta.Multiplier) or ""
	rMeta.Text = string.format('%s  •  %s', wearText, mutText)
	if rPrice then
		rPrice.Text = "$" .. CASE_RUNTIME.formatCompactMoney(wonItem.Price or 0)
	end
	sub.Text = "Предмет подтверждён сервером и добавлен в инвентарь!"
	wonItem._UltraRevealed = true
	if wonItem.UltraId then
		CASE_RUNTIME.discoveredUltraIds[wonItem.UltraId] = true
		if CASE_RUNTIME.currentCaseId then
			CASE_RUNTIME.rebuildCaseContents(CASE_RUNTIME.currentCaseId)
		end
	end

	task.wait(holdDur)
	if myGen == CASE_RUNTIME.spinGeneration then
		CASE_RUNTIME.hideUltraStage2()
	end
end

CASE_RUNTIME.OpenCaseEvent.OnClientEvent:Connect(function(wonData, dataOrError, meta)
	CASE_RUNTIME.spinGeneration += 1
	local myGen = CASE_RUNTIME.spinGeneration
	CASE_RUNTIME.hideUltraStage2()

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
	local lanesCount = math.clamp(#wonList, 1, CASE_RUNTIME.HARD_MAX_OPEN_COUNT)
	local allItems = dataOrError
	meta = typeof(meta) == "table" and meta or {}

	CASE_RUNTIME.selectedOpenCount = math.min(lanesCount, CASE_RUNTIME.getMaxOpenCount())
	if CASE_RUNTIME.layoutModeGroupControls then CASE_RUNTIME.layoutModeGroupControls() end
	CASE_RUNTIME.updateModeButtonsVisual()
	CASE_RUNTIME.applyCasePanelLayout(lanesCount, false)

	CASE_RUNTIME.cancelActiveSpinTweens()
	CASE_RUNTIME.stopPointerTracker()
	CASE_RUNTIME.previewLanesCacheKey = nil -- финальные карточки прокрутки не являются кэшем превью
	CASE_RUNTIME.reelsHolder:ClearAllChildren()

	local preset = CASE_RUNTIME.CASE_LAYOUT_PRESETS[lanesCount] or CASE_RUNTIME.CASE_LAYOUT_PRESETS[1]
	local holderWidth = preset.PanelW - (CASE_RUNTIME.CASE_CONTENT_MARGIN * 2)
	local laneHeight = preset.LaneH
	local laneGap = preset.LaneGap
	local cardHeight = preset.CardH
	local cols = preset.Cols or 1
	local colGap = preset.ColGap or 10
	local cardW = preset.CardW or CASE_RUNTIME.CARD_WIDTH
	local totalCards = preset.TotalCards or CASE_RUNTIME.TOTAL_CARDS
	local winIndex = preset.WinIndex or CASE_RUNTIME.WIN_INDEX
	local laneW = (cols > 1) and math.floor((holderWidth - colGap * (cols - 1)) / cols) or holderWidth
	local cardCenter = (winIndex - 1) * (cardW + CASE_RUNTIME.CARD_GAP) + (cardW * 0.5)
	local maxJitter = math.floor(cardW * 0.22)

	-- [FIX 15] Если окно кейсов скрыто (инвентарь/каталог/свёрнуто) — витрину
	-- никто не смотрит, поэтому не ждём полную анимацию.
	local backgroundSpin = (not CASE_RUNTIME.casePanel.Visible) and (not CASE_RUNTIME.isCaseMinimized)
	local baseSpinDuration = backgroundSpin and 0.35
		or (CASE_RUNTIME.isCaseMinimized and 0.9 or (CASE_RUNTIME.autoSpinEnabled and 2.6 or 4.5))
	local fastActive, fastMult = CASE_RUNTIME.getActiveFastSpin()
	local spinDuration = (fastActive
		and math.max(backgroundSpin and 0.25 or 0.55, baseSpinDuration / fastMult)
		or baseSpinDuration)
	local laneStep = ((lanesCount > 1)
		and math.min(fastActive and 0.05 or 0.14, 0.42 / math.max(1, lanesCount - 1))
		or 0)
	local wonCards = {}

	local poolItems = (typeof(allItems) == "table" and #allItems > 0) and allItems or wonList

	for lane = 1, lanesCount do
		local rows = math.ceil(lanesCount / cols)
		local row = math.floor((lane - 1) / cols)
		local isSoloLast = (cols > 1) and (row == rows - 1) and ((lanesCount % cols) == 1)
		local reelHalfWidth = (isSoloLast and holderWidth or laneW) * 0.5
		local laneDur = spinDuration + (lane - 1) * laneStep
		local _, laneStrip, ptr = CASE_RUNTIME.createLaneContainer(
			CASE_RUNTIME.reelsHolder,
			lane,
			lanesCount,
			laneHeight,
			laneGap,
			CASE_RUNTIME.currentAccentColor,
			{ Cols = cols, ColGap = colGap, LaneW = laneW, CardW = cardW, TotalCards = totalCards }
		)

		local targetItem = wonList[lane]
		if targetItem and not targetItem.CaseId then targetItem.CaseId = CASE_RUNTIME.currentCaseId end
		local ultraTeasersUsed = 0
		for i = 1, totalCards do
			local itemData
			if i == winIndex then
				itemData = targetItem
			elseif meta.UltraEligible == true and ultraTeasersUsed < 2 and math.random() < 0.07 then
				ultraTeasersUsed += 1
				itemData = { Name = "???", Rarity = "Ультра-редкий", Price = 0, IsMysteryPreview = true }
			else
				local rawFiller = poolItems[math.random(1, #poolItems)]
				local randomWearId = CASE_RUNTIME.WEAR_ORDER[math.random(1, #CASE_RUNTIME.WEAR_ORDER)]
				itemData = CASE_RUNTIME.makePreviewItemWithWear(rawFiller, randomWearId)
			end
			local card = CASE_RUNTIME.createCard(laneStrip, itemData, i, CASE_RUNTIME.currentCaseId, cardHeight, cardW)
			if i == winIndex then
				wonCards[lane] = { Card = card, Item = targetItem }
			end
		end

		local targetX = reelHalfWidth - cardCenter + math.random(-maxJitter, maxJitter)
		local tweenInfo = TweenInfo.new(laneDur, Enum.EasingStyle.Quart, Enum.EasingDirection.Out)
		local tween = CASE_RUNTIME.TweenService:Create(laneStrip, tweenInfo, { Position = UDim2.new(0, targetX, 0, 0) })
		table.insert(CASE_RUNTIME.activeSpinTweens, tween)
		tween:Play()

		if lane == 1 and CASE_RUNTIME.casePanel.Visible then
			CASE_RUNTIME.startPointerTracker(laneStrip, ptr, laneDur, cardW, totalCards)
		end
	end

	task.wait(spinDuration + (lanesCount - 1) * laneStep + 0.05)
	if myGen ~= CASE_RUNTIME.spinGeneration then return end

	CASE_RUNTIME.stopPointerTracker()

	for lane = 1, lanesCount do
		local entry = wonCards[lane]
		if entry then
			CASE_RUNTIME.highlightWonCard(entry.Card, entry.Item)
		end
	end

	-- Этап 2: если выпали ультра-редкие предметы «?», запускаем вторую ленту (скин + износ + мутация)
	local ultraHits = {}
	for lane = 1, lanesCount do
		local it = wonList[lane]
		if it and it.IsUltra then
			table.insert(ultraHits, { Lane = lane, Item = it })
		end
	end
	if #ultraHits > 0 then
		if CASE_RUNTIME.casePanel.Visible and not backgroundSpin and not CASE_RUNTIME.isCaseMinimized then
			for uIdx, uEntry in ipairs(ultraHits) do
				CASE_RUNTIME.playUltraStage2(uEntry.Item, meta.UltraPool, uIdx, #ultraHits, fastActive, myGen)
				if myGen ~= CASE_RUNTIME.spinGeneration then return end
				local wc = wonCards[uEntry.Lane]
				if wc then CASE_RUNTIME.highlightWonCard(wc.Card, uEntry.Item) end
			end
		else
			for _, uEntry in ipairs(ultraHits) do
				uEntry.Item._UltraRevealed = true
				if uEntry.Item.UltraId then
					CASE_RUNTIME.discoveredUltraIds[uEntry.Item.UltraId] = true
				end
				local wc = wonCards[uEntry.Lane]
				if wc then CASE_RUNTIME.highlightWonCard(wc.Card, uEntry.Item) end
			end
			if CASE_RUNTIME.currentCaseId then
				CASE_RUNTIME.rebuildCaseContents(CASE_RUNTIME.currentCaseId)
			end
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
			totalWinPrice += math.max(0, math.floor(tonumber(it.Price) or 0))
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
		local fastNext = CASE_RUNTIME.getActiveFastSpin()
		local nextDelay = (fastNext
			and (onScreen and ((lanesCount >= 5) and 1.55 or 1.25) or (CASE_RUNTIME.isCaseMinimized and 1.8 or 1.2))
			or (onScreen and 1.95 or (CASE_RUNTIME.isCaseMinimized and 3.1 or 2.0))
		)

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
-- [SECURITY] Список админов на клиенте НЕ хранится: сервер (CaseServer
-- по AdminAuth) выставляет атрибут IsAdmin. Панель и её обработчики
-- монтируем лишь при этом флаге — у обычных игроков их просто нет.
-- Сервер при этом перепроверяет права на каждый вызов ремоутов.
CASE_RUNTIME._tryMountAdminPanel = function()
	if CASE_RUNTIME._adminPanelBuilt then return end
	if CASE_RUNTIME.player:GetAttribute("IsAdmin") ~= true then return end
	CASE_RUNTIME._adminPanelBuilt = true
	if CASE_RUNTIME._buildAdminPanel then
		CASE_RUNTIME._buildAdminPanel()
	end
end
do
	--[[ Тело админ-панели вынесено в отдельную функцию.
		ПРИЧИНА: в главной части CaseClient почти 200 локальных переменных —
		это жёсткий предел Luau. Внутри этого блока предел превышался уже
		от пары новых строк («Out of local registers»), и Roblox не запустил
		бы ВЕСЬ скрипт кейсов. У функции свой запас в 200 регистров,
		внешние переменные она видит как обычно. Вызов синхронный —
		поведение то же, что было. ]]
	CASE_RUNTIME._buildAdminPanel = function()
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
				if CASE_RUNTIME.MobileUI.IsMobile() then -- [MOBILE] реальный низ «КОНТРАКТЫ И ДЕНЬ» (её высота плавает от ширины экрана, не 46px)
					local pg = CASE_RUNTIME.player:FindFirstChild("PlayerGui")
					local lg = pg and pg:FindFirstChild("LiveEngagementGui")
					local cb = lg and lg:FindFirstChild("ContractsButton")
					if cb and cb:IsA("GuiObject") and cb.AbsoluteSize.Y > 0 then
						local cp = cb.AbsolutePosition - CASE_RUNTIME.screenGui.AbsolutePosition
						y = math.max(y, cp.Y + cb.AbsoluteSize.Y + 10)
					end
				end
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
		CASE_RUNTIME.MobileUI.FitWindow(adminPanel) -- [MOBILE] только Phone/Tablet

		local title = Instance.new("TextLabel")
		title.Size = UDim2.new(1, -204, 0, 38)
		title.Position = UDim2.new(0, 18, 0, 10)
		title.BackgroundTransparency = 1
		title.Font = CASE_RUNTIME.FONT_BLACK
		title.Text = "👑 ГЛОБАЛЬНАЯ АДМИН-ПАНЕЛЬ"
		title.TextSize = 18
		title.TextTruncate = Enum.TextTruncate.AtEnd
		title.TextColor3 = Color3.fromRGB(240, 225, 255)
		title.TextXAlignment = Enum.TextXAlignment.Left
		title.ZIndex = 41
		title.Parent = adminPanel

		local suggestionsAdminBtn = Instance.new("TextButton")
		suggestionsAdminBtn.Name = "AdminSuggestionsButton"
		suggestionsAdminBtn.Size = UDim2.new(0, 124, 0, 32)
		suggestionsAdminBtn.Position = UDim2.new(1, -178, 0, 12)
		suggestionsAdminBtn.BackgroundColor3 = Color3.fromRGB(38, 66, 108)
		suggestionsAdminBtn.BorderSizePixel = 0
		suggestionsAdminBtn.Font = CASE_RUNTIME.FONT_BOLD
		suggestionsAdminBtn.Text = "💡 Идеи"
		suggestionsAdminBtn.TextSize = 13
		suggestionsAdminBtn.TextColor3 = Color3.fromRGB(253, 224, 118)
		suggestionsAdminBtn.ZIndex = 42
		suggestionsAdminBtn.Parent = adminPanel
		CASE_RUNTIME.addCorner(suggestionsAdminBtn, 8)
		CASE_RUNTIME.addStroke(suggestionsAdminBtn, Color3.fromRGB(80, 210, 240), 1.3, 0.25)
		CASE_RUNTIME.bindHover(suggestionsAdminBtn, Color3.fromRGB(38, 66, 108), Color3.fromRGB(52, 88, 142))

		local suggBadge = Instance.new("TextLabel")
		suggBadge.Name = "UnreadBadge"
		suggBadge.AnchorPoint = Vector2.new(1, 0)
		suggBadge.Position = UDim2.new(1, 6, 0, -6)
		suggBadge.Size = UDim2.new(0, 22, 0, 18)
		suggBadge.BackgroundColor3 = Color3.fromRGB(224, 52, 62)
		suggBadge.BorderSizePixel = 0
		suggBadge.Font = CASE_RUNTIME.FONT_BLACK
		suggBadge.TextSize = 10
		suggBadge.TextColor3 = Color3.new(1, 1, 1)
		suggBadge.Visible = false
		suggBadge.ZIndex = 44
		suggBadge.Parent = suggestionsAdminBtn
		CASE_RUNTIME.addCorner(suggBadge, 9)

		local function refreshSuggBadge()
			local n = math.max(0, math.floor(tonumber(CASE_RUNTIME.player:GetAttribute("Suggest_UnreadCount")) or 0))
			if n > 0 then
				suggBadge.Text = (n > 99) and "99+" or tostring(n)
				suggBadge.Size = UDim2.new(0, (n > 9) and 28 or 20, 0, 18)
				suggBadge.Visible = true
			else
				suggBadge.Visible = false
			end
		end
		refreshSuggBadge()
		CASE_RUNTIME.player:GetAttributeChangedSignal("Suggest_UnreadCount"):Connect(refreshSuggBadge)

		suggestionsAdminBtn.Activated:Connect(function()
			local ev = CASE_RUNTIME.ReplicatedStorage:FindFirstChild("OpenAdminSuggestionsModal")
			if ev and ev:IsA("BindableEvent") then
				CASE_RUNTIME.closeAllModals()
				ev:Fire()
			else
				statusLbl.Text = "Модуль предложений ещё загружается..."
				statusLbl.TextColor3 = Color3.fromRGB(255, 204, 102)
			end
		end)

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
			CASE_RUNTIME.MobileUI.LockScrollY(page, 6, 5) -- [MOBILE] только Phone/Tablet
			CASE_RUNTIME.MobileUI.TouchTarget(tBtn, 44) -- [MOBILE] только Phone/Tablet

			tBtn.Activated:Connect(function()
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
			b.Activated:Connect(cb)
			return b
		end

		local function handleGlobalRes(res)
			if typeof(res) == "table" and res.Message then
				statusLbl.Text = tostring(res.Message)
				statusLbl.TextColor3 = res.Success and Color3.fromRGB(135, 245, 175) or Color3.fromRGB(255, 105, 105)
			end
		end

		local p1 = pages[1]
		p1.CanvasSize = UDim2.new(0, 0, 0, 470)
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
		makeBtn(p1, "🌌 Северное сияние", 12, 150, 246, Color3.fromRGB(55, 140, 160), function()
			handleGlobalRes(GlobalAdminRequest:InvokeServer("StartPresetEvent", { EventId = "AuroraSurge", Minutes = tonumber(presetMinsBox.Text) or 15 }))
		end)
		makeBtn(p1, "🛒 Чёрный рынок", 268, 150, 246, Color3.fromRGB(165, 45, 85), function()
			handleGlobalRes(GlobalAdminRequest:InvokeServer("StartPresetEvent", { EventId = "BlackMarketUpgrader", Minutes = tonumber(presetMinsBox.Text) or 15 }))
		end)
		makeBtn(p1, "💎 Кристальный дождь", 12, 188, 246, Color3.fromRGB(60, 120, 195), function()
			handleGlobalRes(GlobalAdminRequest:InvokeServer("StartPresetEvent", { EventId = "CrystalRain", Minutes = tonumber(presetMinsBox.Text) or 15 }))
		end)
		makeBtn(p1, "🍀 Счастливый дубль", 268, 188, 246, Color3.fromRGB(75, 155, 85), function()
			handleGlobalRes(GlobalAdminRequest:InvokeServer("StartPresetEvent", { EventId = "DoubleDrop", Minutes = tonumber(presetMinsBox.Text) or 15 }))
		end)

		makeLabel(p1, "Управление текущим ивентом (продлить / остановить):", 232, CASE_RUNTIME.THEME.Cyan)
		local extendMinsBox = makeBox(p1, "+ минут (напр. 10)", 12, 256, 160)
		makeBtn(p1, "⏱ ПРОДЛИТЬ ИВЕНТ", 182, 256, 166, Color3.fromRGB(40, 155, 95), function()
			handleGlobalRes(GlobalAdminRequest:InvokeServer("ExtendEvent", { Minutes = tonumber(extendMinsBox.Text) or 10 }))
		end)
		makeBtn(p1, "🛑 ОСТАНОВИТЬ", 358, 256, 156, Color3.fromRGB(175, 55, 60), function()
			handleGlobalRes(GlobalAdminRequest:InvokeServer("StopEvent"))
		end)

		makeLabel(p1, "Свой кастомный ивент на все сервера:", 300, Color3.fromRGB(255, 195, 110))
		local customNameBox = makeBox(p1, "Название (напр. МЕГА НОЧЬ УДАЧИ)", 12, 324, 246)
		local customDescBox = makeBox(p1, "Описание для игроков", 268, 324, 246)
		local customLuckBox = makeBox(p1, "Удача (напр. 3)", 12, 362, 120)
		local customDiscBox = makeBox(p1, "Скидка % (0-75)", 140, 362, 120)
		local customClickBox = makeBox(p1, "Клик × (напр. 2)", 268, 362, 120)
		local customMinBox = makeBox(p1, "Минуты (напр. 20)", 396, 362, 118)
		makeBtn(p1, "🚀 ЗАПУСТИТЬ СВОЙ ИВЕНТ НА ВСЕ СЕРВЕРА", 12, 402, 502, Color3.fromRGB(115, 70, 210), function()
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
		p2.CanvasSize = UDim2.new(0, 0, 0, 560)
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

		makeLabel(p2, "⚡ Включить буст ШАНСА МУТАЦИЙ на всех серверах:", 128, Color3.fromRGB(215, 145, 255))
		local gMutMult = makeBox(p2, "Множитель шанса мутаций (1–50×)", 12, 154, 246)
		local gMutMins = makeBox(p2, "Срок в минутах (напр. 15)", 268, 154, 246)
		makeBtn(p2, "ВКЛЮЧИТЬ БУСТ МУТАЦИЙ", 12, 194, 322, Color3.fromRGB(130, 65, 205), function()
			handleGlobalRes(GlobalAdminRequest:InvokeServer("SetGlobalMutations", {
				Multiplier = tonumber(gMutMult.Text) or 2,
				Minutes = tonumber(gMutMins.Text) or 10,
			}))
		end)
		makeBtn(p2, "СБРОСИТЬ (1×)", 344, 194, 170, Color3.fromRGB(75, 82, 102), function()
			handleGlobalRes(GlobalAdminRequest:InvokeServer("SetGlobalMutations", { Multiplier = 1, Minutes = 1 }))
		end)

		-- Разделитель секции быстрого прокрута
		local divFast = Instance.new("Frame")
		divFast.Size = UDim2.new(1, -24, 0, 1)
		divFast.Position = UDim2.new(0, 12, 0, 242)
		divFast.BackgroundColor3 = CASE_RUNTIME.THEME.Border
		divFast.BackgroundTransparency = 0.4
		divFast.BorderSizePixel = 0
		divFast.ZIndex = 42
		divFast.Parent = p2

		-- ── Быстрый прокрут кейсов по таймеру (онлайн для всех игроков) ──
		makeLabel(p2, "⏩ Быстрый прокрут кейсов ВСЕМ (онлайн-таймер, ×3 скорость):", 252, Color3.fromRGB(96, 224, 255))
		local fastSpinUnit = "sec"
		local fastDurBox = makeBox(p2, "Длительность в СЕКУНДАХ (10–7200)", 12, 278, 344)
		local unitToggleBtn
		unitToggleBtn = makeBtn(p2, "ЕД.: СЕК", 366, 278, 148, Color3.fromRGB(48, 86, 132), function()
			if fastSpinUnit == "sec" then
				fastSpinUnit = "min"
				unitToggleBtn.Text = "ЕД.: МИН"
				fastDurBox.PlaceholderText = "Длительность в МИНУТАХ (1–120)"
			else
				fastSpinUnit = "sec"
				unitToggleBtn.Text = "ЕД.: СЕК"
				fastDurBox.PlaceholderText = "Длительность в СЕКУНДАХ (10–7200)"
			end
		end)

		-- Быстрые пресеты 30с / 1м / 5м / 15м
		local fastPresets = {
			{ Label = "30с", Seconds = 30 },
			{ Label = "1м",  Seconds = 60 },
			{ Label = "5м",  Seconds = 300 },
			{ Label = "15м", Seconds = 900 },
		}
		for i, preset in ipairs(fastPresets) do
			local pw = 119
			local px = 12 + (i - 1) * (pw + 8)
			makeBtn(p2, "⚡ " .. preset.Label, px, 316, pw, Color3.fromRGB(36, 114, 152), function()
				if preset.Seconds < 60 then
					fastSpinUnit = "sec"
					unitToggleBtn.Text = "ЕД.: СЕК"
					fastDurBox.PlaceholderText = "Длительность в СЕКУНДАХ (10–7200)"
					fastDurBox.Text = tostring(preset.Seconds)
				else
					fastSpinUnit = "min"
					unitToggleBtn.Text = "ЕД.: МИН"
					fastDurBox.PlaceholderText = "Длительность в МИНУТАХ (1–120)"
					fastDurBox.Text = tostring(math.floor(preset.Seconds / 60))
				end
				handleGlobalRes(GlobalAdminRequest:InvokeServer("SetFastSpin", {
					Seconds = preset.Seconds,
					SpeedMultiplier = 3,
				}))
			end)
		end

		makeBtn(p2, "ВКЛЮЧИТЬ БЫСТРЫЙ ПРОКРУТ (×3)", 12, 356, 322, Color3.fromRGB(30, 155, 165), function()
			local rawVal = tonumber(fastDurBox.Text)
			if not rawVal or rawVal <= 0 then
				statusLbl.Text = "Введи корректную длительность (больше 0)."
				statusLbl.TextColor3 = Color3.fromRGB(255, 105, 105)
				return
			end
			local seconds = (fastSpinUnit == "min") and (rawVal * 60) or rawVal
			seconds = math.clamp(math.floor(seconds), 10, 7200)
			handleGlobalRes(GlobalAdminRequest:InvokeServer("SetFastSpin", {
				Seconds = seconds,
				SpeedMultiplier = 3,
			}))
		end)
		makeBtn(p2, "СТОП / НОРМА", 344, 356, 170, Color3.fromRGB(165, 62, 72), function()
			handleGlobalRes(GlobalAdminRequest:InvokeServer("StopFastSpin", {}))
		end)

		local fastStatusLbl = makeLabel(p2, "Статус прокрута: стандартная скорость (×1)", 394, Color3.fromRGB(175, 200, 225))
		fastStatusLbl.Name = "FastSpinStatusLbl"

		-- Разделитель секции лимита кейсов
		local divLim = Instance.new("Frame")
		divLim.Size = UDim2.new(1, -24, 0, 1)
		divLim.Position = UDim2.new(0, 12, 0, 424)
		divLim.BackgroundColor3 = CASE_RUNTIME.THEME.Border
		divLim.BackgroundTransparency = 0.4
		divLim.BorderSizePixel = 0
		divLim.ZIndex = 42
		divLim.Parent = p2

		-- ── Лимит одновременного открытия кейсов (1..10) ──
		makeLabel(p2, "🎰 Лимит одновременного открытия кейсов (строго 1–10):", 434, Color3.fromRGB(255, 214, 110))
		local maxOpenBox = makeBox(p2, "От 1 до 10 (сейчас: " .. tostring(CASE_RUNTIME.getMaxOpenCount()) .. ")", 12, 460, 206)
		makeBtn(p2, "ПРИМЕНИТЬ ЛИМИТ", 226, 460, 158, Color3.fromRGB(48, 122, 220), function()
			local rawLim = tonumber(maxOpenBox.Text)
			if not rawLim or rawLim ~= rawLim or rawLim % 1 ~= 0 or rawLim < 1 or rawLim > CASE_RUNTIME.HARD_MAX_OPEN_COUNT then
				statusLbl.Text = "Ошибка: введи целое число от 1 до 10."
				statusLbl.TextColor3 = Color3.fromRGB(255, 105, 105)
				return
			end
			local clampedLim = math.clamp(math.floor(rawLim), 1, CASE_RUNTIME.HARD_MAX_OPEN_COUNT)
			maxOpenBox.Text = tostring(clampedLim)
			handleGlobalRes(GlobalAdminRequest:InvokeServer("SetMaxOpenCount", { Limit = clampedLim }))
		end)
		makeBtn(p2, "СБРОС (3)", 392, 460, 122, Color3.fromRGB(75, 82, 102), function()
			maxOpenBox.Text = "3"
			handleGlobalRes(GlobalAdminRequest:InvokeServer("ResetMaxOpenCount", {}))
		end)

		local maxOpenStatusLbl = makeLabel(p2, "Текущий лимит открытия: до ×" .. tostring(CASE_RUNTIME.getMaxOpenCount()) .. " за раз", 500, Color3.fromRGB(245, 224, 150))
		maxOpenStatusLbl.Name = "MaxOpenStatusLbl"

		-- Живое обновление таймера быстрого прокрута и лимита в админ-панели
		local function refreshAdminGlobalStatusLabels()
			local isFast, fMult, fLeft = CASE_RUNTIME.getActiveFastSpin()
			local curLim = CASE_RUNTIME.getMaxOpenCount()
			if isFast then
				fastStatusLbl.Text = string.format("Статус прокрута: БЫСТРЫЙ ×%.0f • осталось %s", fMult, CASE_RUNTIME.formatCountdownMMSS(fLeft))
				fastStatusLbl.TextColor3 = Color3.fromRGB(95, 248, 210)
			else
				fastStatusLbl.Text = "Статус прокрута: стандартная скорость (×1)"
				fastStatusLbl.TextColor3 = Color3.fromRGB(175, 200, 225)
			end
			maxOpenStatusLbl.Text = "Текущий лимит открытия: до ×" .. tostring(curLim) .. " за раз"
			maxOpenBox.PlaceholderText = "От 1 до 10 (сейчас: " .. tostring(curLim) .. ")"
		end
		refreshAdminGlobalStatusLabels()
		CASE_RUNTIME.ReplicatedStorage:GetAttributeChangedSignal("FastSpinEndsAt"):Connect(refreshAdminGlobalStatusLabels)
		CASE_RUNTIME.ReplicatedStorage:GetAttributeChangedSignal("FastSpinMultiplier"):Connect(refreshAdminGlobalStatusLabels)
		CASE_RUNTIME.ReplicatedStorage:GetAttributeChangedSignal("MaxCaseOpenCount"):Connect(refreshAdminGlobalStatusLabels)
		task.spawn(function()
			while adminPanel.Parent do
				if adminPanel.Visible then
					refreshAdminGlobalStatusLabels()
				end
				task.wait(1)
			end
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

		-- =====================================================================
		-- ЛИЧНАЯ ПОДКРУТКА (ТОЛЬКО МНЕ, ПО UserId НА СЕРВЕРЕ)
		-- =====================================================================
		p4.CanvasSize = UDim2.new(0, 0, 0, 560)
		local rigBox = Instance.new("Frame")
		rigBox.Name = "PersonalRigCard"
		rigBox.Position = UDim2.new(0, 10, 0, 162)
		rigBox.Size = UDim2.new(0, 506, 0, 382)
		rigBox.BackgroundColor3 = Color3.fromRGB(16, 22, 36)
		rigBox.BorderSizePixel = 0
		rigBox.ZIndex = 124
		rigBox.Parent = p4
		CASE_RUNTIME.addCorner(rigBox, 12)
		CASE_RUNTIME.addStroke(rigBox, Color3.fromRGB(124, 96, 198), 1.2, 0.35)

		local rigHeader = Instance.new("TextLabel")
		rigHeader.Position = UDim2.new(0, 14, 0, 10)
		rigHeader.Size = UDim2.new(1, -28, 0, 20)
		rigHeader.BackgroundTransparency = 1
		rigHeader.Font = CASE_RUNTIME.FONT_BLACK
		rigHeader.TextSize = 13
		rigHeader.TextXAlignment = Enum.TextXAlignment.Left
		rigHeader.TextColor3 = Color3.fromRGB(255, 222, 128)
		rigHeader.Text = "🎯 Личная подкрутка (только мне)"
		rigHeader.ZIndex = 125
		rigHeader.Parent = rigBox

		local rigStatusLbl = Instance.new("TextLabel")
		rigStatusLbl.Position = UDim2.new(0, 14, 0, 30)
		rigStatusLbl.Size = UDim2.new(1, -28, 0, 18)
		rigStatusLbl.BackgroundTransparency = 1
		rigStatusLbl.Font = CASE_RUNTIME.FONT_BOLD
		rigStatusLbl.TextSize = 11
		rigStatusLbl.TextXAlignment = Enum.TextXAlignment.Left
		rigStatusLbl.TextColor3 = Color3.fromRGB(164, 178, 206)
		rigStatusLbl.Text = "Статус: ВЫКЛ • не влияет на других игроков"
		rigStatusLbl.ZIndex = 125
		rigStatusLbl.Parent = rigBox

		local rigState = {
			Enabled = false,
			Mode = "Auto",
			SkinId = "AURELIA",
			WearId = "Random",
			MutationId = "Random",
			Remaining = -1,
			RequireHighLuck = false,
			MinLuck = 100,
		}

		local rigSkinsList = {}
		do
			local uMod = CASE_RUNTIME.ReplicatedStorage:FindFirstChild("UltraSkinsConfig")
			if uMod and uMod:IsA("ModuleScript") then
				local okU, resU = pcall(require, uMod)
				if okU and typeof(resU) == "table" and typeof(resU.SETS) == "table" then
					local order = { "AureliaSet", "SeraphinaSet", "AmbroziaSet", "PhantasmaSet" }
					for sIdx, setId in ipairs(order) do
						local setDef = resU.SETS[setId]
						if setDef and typeof(setDef.Skins) == "table" then
							for _, sk in ipairs(setDef.Skins) do
								table.insert(rigSkinsList, {
									Id = sk.Id,
									Label = string.format("[Сет %d] %s (%s)", sIdx, tostring(sk.ShortName or sk.Id), tostring(sk.Weapon or "")),
								})
							end
						end
					end
				end
			end
		end
		if #rigSkinsList == 0 then
			table.insert(rigSkinsList, { Id = "AURELIA", Label = "[Сет 1] Aurelia (Нож-бабочка)" })
		end

		local rigModes = {
			{ Id = "Auto",  Label = "Авто / Обычный ролл" },
			{ Id = "Ultra", Label = "Ультра-трофей (? → 2-я лента)" },
			{ Id = "Skin",  Label = "Конкретный скин из 4 сеток" },
		}
		local rigWears = {
			{ Id = "Random", Label = "Износ: Любой (по шансам)" },
			{ Id = "FN",     Label = "Износ: Идеальный (FN ×1.50)" },
			{ Id = "MW",     Label = "Износ: Почти новый (MW ×1.20)" },
			{ Id = "FT",     Label = "Износ: После битв (FT ×1.00)" },
			{ Id = "WW",     Label = "Износ: Поношенный (WW ×0.75)" },
			{ Id = "BS",     Label = "Износ: Убитый (BS ×0.55)" },
		}
		local rigMuts = {
			{ Id = "Random",    Label = "Мутация: Любая (по шансам)" },
			{ Id = "None",      Label = "Мутация: Без мутации (×1)" },
			{ Id = "Dark",      Label = "Мутация: Тёмная (×2)" },
			{ Id = "Light",     Label = "Мутация: Светлая (×3)" },
			{ Id = "Holy",      Label = "Мутация: Святая (×5)" },
			{ Id = "Impulsive", Label = "Мутация: Импульсивная (×7)" },
			{ Id = "Rainbow",   Label = "Мутация: Радужная (×10)" },
			{ Id = "Unknown",   Label = "Мутация: Неопознанная (×15)" },
		}

		local function findIdx(list, id)
			for i, e in ipairs(list) do if e.Id == id then return i end end
			return 1
		end

		local function makeRigBtn(text, x, y, w, h, col, cb)
			local b = Instance.new("TextButton")
			b.Position = UDim2.new(0, x, 0, y)
			b.Size = UDim2.new(0, w, 0, h)
			b.BackgroundColor3 = col
			b.BorderSizePixel = 0
			b.Font = CASE_RUNTIME.FONT_BOLD
			b.TextSize = 11
			b.TextColor3 = Color3.new(1, 1, 1)
			b.Text = text
			b.TextTruncate = Enum.TextTruncate.AtEnd
			b.AutoButtonColor = true
			b.ZIndex = 126
			b.Parent = rigBox
			CASE_RUNTIME.addCorner(b, 8)
			CASE_RUNTIME.addStroke(b, Color3.new(1, 1, 1), 1, 0.80)
			b.Activated:Connect(cb)
			return b
		end

		local refreshRigUi
		local rigToggleBtn = makeRigBtn("АКТИВНО: ВЫКЛ", 14, 56, 232, 32, Color3.fromRGB(68, 76, 98), function()
			rigState.Enabled = not rigState.Enabled
			refreshRigUi()
		end)
		local rigLuckBtn = makeRigBtn("УЧЁТ УДАЧИ: ПРЯМОЙ", 256, 56, 236, 32, Color3.fromRGB(58, 78, 112), function()
			rigState.RequireHighLuck = not rigState.RequireHighLuck
			refreshRigUi()
		end)

		local rigModeBtn = makeRigBtn("Режим: Авто / Обычный ролл", 14, 96, 478, 30, Color3.fromRGB(36, 46, 72), function()
			local nextI = (findIdx(rigModes, rigState.Mode) % #rigModes) + 1
			rigState.Mode = rigModes[nextI].Id
			refreshRigUi()
		end)

		makeRigBtn("◄", 14, 134, 38, 30, Color3.fromRGB(48, 56, 82), function()
			local nextI = ((findIdx(rigSkinsList, rigState.SkinId) - 2) % #rigSkinsList) + 1
			rigState.SkinId = rigSkinsList[nextI].Id
			rigState.Mode = "Skin"
			refreshRigUi()
		end)
		local rigSkinBtn = makeRigBtn("[Сет 1] Aurelia (Нож-бабочка)", 58, 134, 390, 30, Color3.fromRGB(42, 32, 68), function()
			local nextI = (findIdx(rigSkinsList, rigState.SkinId) % #rigSkinsList) + 1
			rigState.SkinId = rigSkinsList[nextI].Id
			rigState.Mode = "Skin"
			refreshRigUi()
		end)
		makeRigBtn("►", 454, 134, 38, 30, Color3.fromRGB(48, 56, 82), function()
			local nextI = (findIdx(rigSkinsList, rigState.SkinId) % #rigSkinsList) + 1
			rigState.SkinId = rigSkinsList[nextI].Id
			rigState.Mode = "Skin"
			refreshRigUi()
		end)

		local rigWearBtn = makeRigBtn("Износ: Любой (по шансам)", 14, 172, 478, 30, Color3.fromRGB(32, 52, 74), function()
			local nextI = (findIdx(rigWears, rigState.WearId) % #rigWears) + 1
			rigState.WearId = rigWears[nextI].Id
			refreshRigUi()
		end)
		local rigMutBtn = makeRigBtn("Мутация: Любая (по шансам)", 14, 210, 478, 30, Color3.fromRGB(58, 32, 78), function()
			local nextI = (findIdx(rigMuts, rigState.MutationId) % #rigMuts) + 1
			rigState.MutationId = rigMuts[nextI].Id
			refreshRigUi()
		end)

		local rigCountBox = Instance.new("TextBox")
		rigCountBox.Position = UDim2.new(0, 14, 0, 250)
		rigCountBox.Size = UDim2.new(0, 232, 0, 32)
		rigCountBox.BackgroundColor3 = Color3.fromRGB(10, 14, 26)
		rigCountBox.BorderSizePixel = 0
		rigCountBox.Font = CASE_RUNTIME.FONT_BOLD
		rigCountBox.TextSize = 11
		rigCountBox.PlaceholderText = "Срабатываний (0 / пусто = ∞)"
		rigCountBox.PlaceholderColor3 = Color3.fromRGB(118, 130, 158)
		rigCountBox.TextColor3 = Color3.fromRGB(238, 244, 255)
		rigCountBox.Text = ""
		rigCountBox.ClearTextOnFocus = false
		rigCountBox.ZIndex = 126
		rigCountBox.Parent = rigBox
		CASE_RUNTIME.addCorner(rigCountBox, 8)
		CASE_RUNTIME.addStroke(rigCountBox, Color3.fromRGB(76, 92, 128), 1, 0.45)

		makeRigBtn("∞", 254, 250, 52, 32, Color3.fromRGB(48, 56, 82), function()
			rigState.Remaining = -1; rigCountBox.Text = ""; refreshRigUi()
		end)
		makeRigBtn("1", 314, 250, 52, 32, Color3.fromRGB(48, 56, 82), function()
			rigState.Remaining = 1; rigCountBox.Text = "1"; refreshRigUi()
		end)
		makeRigBtn("5", 374, 250, 52, 32, Color3.fromRGB(48, 56, 82), function()
			rigState.Remaining = 5; rigCountBox.Text = "5"; refreshRigUi()
		end)
		makeRigBtn("10", 434, 250, 58, 32, Color3.fromRGB(48, 56, 82), function()
			rigState.Remaining = 10; rigCountBox.Text = "10"; refreshRigUi()
		end)

		local rigHint = Instance.new("TextLabel")
		rigHint.Position = UDim2.new(0, 14, 0, 290)
		rigHint.Size = UDim2.new(1, -28, 0, 32)
		rigHint.BackgroundTransparency = 1
		rigHint.Font = CASE_RUNTIME.FONT_BOLD
		rigHint.TextSize = 10
		rigHint.TextWrapped = true
		rigHint.TextXAlignment = Enum.TextXAlignment.Left
		rigHint.TextColor3 = Color3.fromRGB(142, 158, 188)
		rigHint.Text = "Ультра-режимы крутят ? → вторую ленту (скин/износ/мутация) и серверный анонс. Когда выключено — полностью честные шансы."
		rigHint.ZIndex = 125
		rigHint.Parent = rigBox

		local function readRigCountFromBox()
			local n = tonumber(rigCountBox.Text)
			if n and n > 0 then
				rigState.Remaining = math.clamp(math.floor(n), 1, 999)
			else
				rigState.Remaining = -1
			end
		end

		makeRigBtn("ПРИМЕНИТЬ ПОДКРУТКУ (МНЕ)", 14, 332, 320, 36, Color3.fromRGB(42, 148, 86), function()
			readRigCountFromBox()
			AdminCommandEvent:FireServer("SetPersonalRig", rigState)
		end)
		makeRigBtn("СБРОСИТЬ", 344, 332, 148, 36, Color3.fromRGB(152, 62, 68), function()
			AdminCommandEvent:FireServer("ResetPersonalRig")
		end)

		refreshRigUi = function()
			rigToggleBtn.Text = rigState.Enabled and "АКТИВНО: ВКЛ" or "АКТИВНО: ВЫКЛ"
			rigToggleBtn.BackgroundColor3 = rigState.Enabled and Color3.fromRGB(36, 152, 86) or Color3.fromRGB(68, 76, 98)
			rigLuckBtn.Text = rigState.RequireHighLuck and ("ТОЛЬКО ПРИ ≥ " .. tostring(rigState.MinLuck or 100) .. "×") or "УЧЁТ УДАЧИ: ПРЯМОЙ"
			rigLuckBtn.BackgroundColor3 = rigState.RequireHighLuck and Color3.fromRGB(118, 72, 188) or Color3.fromRGB(58, 78, 112)
			rigModeBtn.Text = "Режим: " .. rigModes[findIdx(rigModes, rigState.Mode)].Label
			rigSkinBtn.Text = rigSkinsList[findIdx(rigSkinsList, rigState.SkinId)].Label
			rigWearBtn.Text = rigWears[findIdx(rigWears, rigState.WearId)].Label
			rigMutBtn.Text = rigMuts[findIdx(rigMuts, rigState.MutationId)].Label
			local cntStr = (rigState.Remaining and rigState.Remaining > 0) and (tostring(rigState.Remaining) .. " откр.") or "∞"
			local condStr = rigState.RequireHighLuck and ("при удаче ≥ " .. tostring(rigState.MinLuck or 100) .. "×") or "всегда"
			if rigState.Enabled then
				rigStatusLbl.Text = "Статус: ВКЛ • осталось: " .. cntStr .. " • " .. condStr
				rigStatusLbl.TextColor3 = Color3.fromRGB(112, 248, 168)
			else
				rigStatusLbl.Text = "Статус: ВЫКЛ • работают честные шансы и удача"
				rigStatusLbl.TextColor3 = Color3.fromRGB(164, 178, 206)
			end
		end
		refreshRigUi()

		selectTab(1)

		adminButton.Activated:Connect(function()
			if CASE_RUNTIME.isSpinning then return end
			if adminPanel.Visible then
				CASE_RUNTIME.closeAllModals()
			else
				CASE_RUNTIME.openExclusiveModal(adminPanel)
				AdminCommandEvent:FireServer("GetLuck")
				AdminCommandEvent:FireServer("GetPersonalRig")
				handleGlobalRes(GlobalAdminRequest:InvokeServer("GetState"))
			end
		end)
		closeBtnAdmin.Activated:Connect(CASE_RUNTIME.closeAllModals)

		AdminCommandEvent.OnClientEvent:Connect(function(kind, message, value)
			if kind == "Result" then
				statusLbl.Text = tostring(message)
				statusLbl.TextColor3 = Color3.fromRGB(135, 245, 255)
			elseif kind == "Luck" then
				luckInput.Text = tostring(value)
			elseif kind == "PersonalRig" and typeof(value) == "table" then
				rigState.Enabled = (value.Enabled == true)
				rigState.Mode = tostring(value.Mode or "Auto")
				rigState.SkinId = tostring(value.SkinId or "AURELIA")
				rigState.WearId = tostring(value.WearId or "Random")
				rigState.MutationId = tostring(value.MutationId or "Random")
				rigState.Remaining = tonumber(value.Remaining) or -1
				rigState.RequireHighLuck = (value.RequireHighLuck == true)
				rigState.MinLuck = tonumber(value.MinLuck) or 100
				rigCountBox.Text = (rigState.Remaining > 0) and tostring(rigState.Remaining) or ""
				refreshRigUi()
			end
		end)
	end
	CASE_RUNTIME._tryMountAdminPanel()
	CASE_RUNTIME.player:GetAttributeChangedSignal("IsAdmin"):Connect(CASE_RUNTIME._tryMountAdminPanel)
end

-- ═══ ESC: закрывает окно выпавшего скина (и окно деталей поверх него) ═══
CASE_RUNTIME.UserInputService.InputBegan:Connect(function(input, processed)
	if processed then return end
	if input.KeyCode == Enum.KeyCode.Escape then
		if CASE_RUNTIME.skinDetailsOverlay.Visible then
			CASE_RUNTIME.closeSkinDetailsAnimated()
		elseif CASE_RUNTIME.UnboxFx.Reveal.Visible then
			CASE_RUNTIME.UnboxFx.Hide()
		end
	end
end)

CASE_RUNTIME.rebuildCaseButtons()
CASE_RUNTIME.rebuildPreviewLanes(CASE_RUNTIME.selectedOpenCount, CASE_RUNTIME.currentCaseId)


-- =========================================================================
-- [MONETIZATION VIP & PERKS SYNC]
-- =========================================================================
do
	CASE_RUNTIME.player:GetAttributeChangedSignal("PersonalMutationBonus"):Connect(CASE_RUNTIME.updateMutationChanceDisplay)
	CASE_RUNTIME.player:GetAttributeChangedSignal("ShopMutationX2EndAt"):Connect(CASE_RUNTIME.updateMutationChanceDisplay)
	CASE_RUNTIME.ReplicatedStorage:GetAttributeChangedSignal("ShopServerMutX2EndAt"):Connect(CASE_RUNTIME.updateMutationChanceDisplay)
	CASE_RUNTIME.player:GetAttributeChangedSignal("PersonalCaseDiscount"):Connect(function()
		if CASE_RUNTIME.onCaseDiscountChanged then pcall(CASE_RUNTIME.onCaseDiscountChanged) end
	end)
	CASE_RUNTIME.player:GetAttributeChangedSignal("MaxInventorySlots"):Connect(function()
		if CASE_RUNTIME.invTitle and CASE_RUNTIME.invCaptionLbl and CASE_RUNTIME.currentInventory then
			local total = #CASE_RUNTIME.currentInventory
			local maxS = math.max(50, math.floor(tonumber(CASE_RUNTIME.player:GetAttribute("MaxInventorySlots")) or 500))
			CASE_RUNTIME.invCaptionLbl.Text = "ИНВЕНТАРЬ\n(" .. total .. "/" .. maxS .. ")"
			CASE_RUNTIME.invTitle.Text = "ИНВЕНТАРЬ (" .. total .. " / " .. maxS .. ")"
		end
	end)
	CASE_RUNTIME.player:GetAttributeChangedSignal("PersonalOpenBonus"):Connect(function()
		local maxOpen = CASE_RUNTIME.getMaxOpenCount()
		if CASE_RUNTIME.selectedOpenCount > maxOpen then
			CASE_RUNTIME.selectedOpenCount = maxOpen
		end
		if CASE_RUNTIME.layoutModeGroupControls then pcall(CASE_RUNTIME.layoutModeGroupControls) end
		if CASE_RUNTIME.updateModeButtonsVisual then pcall(CASE_RUNTIME.updateModeButtonsVisual) end
		if CASE_RUNTIME.refreshOpenButtonState then pcall(CASE_RUNTIME.refreshOpenButtonState) end
	end)

	pcall(function()
		local TextChatService = game:GetService("TextChatService")
		if TextChatService and TextChatService.ChatVersion == Enum.ChatVersion.TextChatService then
			TextChatService.OnIncomingMessage = function(message)
				local props = Instance.new("TextChatMessageProperties")
				if message and message.TextSource then
					local sender = CASE_RUNTIME.Players:GetPlayerByUserId(message.TextSource.UserId)
					if sender and sender:GetAttribute("IsVIP") == true then
						-- DisplayName уже содержит plain "[VIP] " (ставит сервер) — срезаем,
						-- чтобы не было дубля, и добавляем золотой тег сами.
						local prefix = tostring(message.PrefixText or ""):gsub("^%[VIP%]%s*", "")
						props.PrefixText = '<font color="#FFD36E">[VIP]</font> ' .. prefix
					end
				end
				return props
			end
		end
	end)
end


-- =========================================================================
-- СЕРВЕРНОЕ ПРАЗДНОВАНИЕ УЛЬТРА-РЕДКОГО ДРОПА (БАННЕР + ЗВУК + ФЕЙЕРВЕРКИ)
-- =========================================================================
do
	local Debris = game:GetService("Debris")
	local SoundService = game:GetService("SoundService")
	local ultraAnnounceQueue = {}
	local ultraAnnounceRunning = false

	local fxGui = Instance.new("ScreenGui")
	fxGui.Name = "GlobalUltraDropGui"
	fxGui.IgnoreGuiInset = true
	fxGui.ResetOnSpawn = false
	fxGui.DisplayOrder = 180
	fxGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	fxGui.Parent = CASE_RUNTIME.player:WaitForChild("PlayerGui")

	local function isSoundMuted()
		local p = CASE_RUNTIME.player
		return (p:GetAttribute("SoundMuted") == true)
			or (p:GetAttribute("SfxMuted") == true)
			or (p:GetAttribute("MuteAll") == true)
	end

	local function playUltraCelebrationSound()
		if isSoundMuted() then return end
		pcall(function()
			local chime = Instance.new("Sound")
			chime.SoundId = "rbxassetid://120472581568111"
			chime.Volume = 0.48
			chime.Parent = SoundService
			chime:Play()
			Debris:AddItem(chime, 6)

			local boom = Instance.new("Sound")
			boom.SoundId = "rbxassetid://9120705982"
			boom.Volume = 0.24
			boom.Parent = SoundService
			boom:Play()
			Debris:AddItem(boom, 4)
		end)
	end

	local function spawnUiFireworks(accentColor)
		local centers = {
			Vector2.new(0.22, 0.24),
			Vector2.new(0.50, 0.18),
			Vector2.new(0.78, 0.24),
		}
		local palette = {
			accentColor or Color3.fromRGB(255, 118, 248),
			Color3.fromRGB(255, 218, 108),
			Color3.fromRGB(118, 224, 255),
		}
		for bIdx, pos in ipairs(centers) do
			task.delay((bIdx - 1) * 0.22, function()
				local burst = Instance.new("Frame")
				burst.Name = "UiFireworkBurst"
				burst.AnchorPoint = Vector2.new(0.5, 0.5)
				burst.Position = UDim2.fromScale(pos.X, pos.Y)
				burst.Size = UDim2.fromOffset(4, 4)
				burst.BackgroundTransparency = 1
				burst.Active = false
				burst.ZIndex = 179
				burst.Parent = fxGui
				Debris:AddItem(burst, 1.9)

				local count = 16
				for i = 1, count do
					local ang = (i / count) * math.pi * 2 + (math.random() - 0.5) * 0.25
					local dist = math.random(58, 116)
					local sz = math.random(5, 9)
					local spark = Instance.new("Frame")
					spark.AnchorPoint = Vector2.new(0.5, 0.5)
					spark.Position = UDim2.fromOffset(0, 0)
					spark.Size = UDim2.fromOffset(sz, sz)
					spark.BackgroundColor3 = palette[((i + bIdx) % #palette) + 1]
					spark.BackgroundTransparency = 0
					spark.BorderSizePixel = 0
					spark.Active = false
					spark.ZIndex = 179
					spark.Parent = burst
					CASE_RUNTIME.addCorner(spark, 4)

					local dx = math.cos(ang) * dist
					local dy = math.sin(ang) * dist + 28
					local dur = 0.85 + math.random() * 0.45
					CASE_RUNTIME.TweenService:Create(spark, TweenInfo.new(dur, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
						Position = UDim2.fromOffset(dx, dy),
						Size = UDim2.fromOffset(2, 2),
						BackgroundTransparency = 1,
					}):Play()
				end
			end)
		end
	end

	local function formatBannerOdds(oneIn)
		local n = math.max(1, math.floor((tonumber(oneIn) or 100000) + 0.5))
		local s = tostring(n):reverse():gsub("(%d%d%d)", "%1 "):reverse():gsub("^ ", "")
		return "1 из " .. s
	end

	local function showUltraBanner(data)
		local accent = CASE_RUNTIME.getUltraAccentColor and CASE_RUNTIME.getUltraAccentColor(data.UltraAccent) or Color3.fromRGB(255, 118, 248)
		local banner = Instance.new("Frame")
		banner.Name = "GlobalUltraBanner"
		banner.AnchorPoint = Vector2.new(0.5, 0)
		banner.Position = UDim2.new(0.5, 0, 0, -110)
		banner.Size = UDim2.new(0, 560, 0, 78)
		banner.BackgroundColor3 = Color3.fromRGB(13, 18, 30)
		banner.BackgroundTransparency = 0.04
		banner.BorderSizePixel = 0
		banner.Active = false
		banner.ZIndex = 181
		banner.Parent = fxGui
		CASE_RUNTIME.addCorner(banner, 14)
		CASE_RUNTIME.addStroke(banner, accent, 1.4, 0.22)

		-- Праздничные блики из новогоднего атласа (если модуль подключён и ID валиден)
		local bpAtlasMod = CASE_RUNTIME.ReplicatedStorage:FindFirstChild("BattlePassAtlasConfig")
		if bpAtlasMod and bpAtlasMod:IsA("ModuleScript") then
			local okA, bpAtlas = pcall(require, bpAtlasMod)
			if okA and typeof(bpAtlas) == "table" and bpAtlas.IsValid and bpAtlas.IsValid() then
				bpAtlas.CreateImage(banner, "GoldBurst", {
					AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.new(0, 39, 0.5, 0),
					Size = UDim2.fromOffset(96, 96),
					ImageTransparency = 0.28,
					ZIndex = 181,
				})
				bpAtlas.CreateImage(banner, "FourPointStars", {
					AnchorPoint = Vector2.new(1, 0),
					Position = UDim2.new(1, -6, 0, -8),
					Size = UDim2.fromOffset(48, 44),
					ImageTransparency = 0.14,
					ZIndex = 184,
				})
			end
		end

		local bgGrad = Instance.new("UIGradient")
		bgGrad.Rotation = 90
		bgGrad.Color = ColorSequence.new(Color3.fromRGB(20, 26, 44), Color3.fromRGB(11, 15, 26))
		bgGrad.Parent = banner

		local icon = Instance.new("ImageLabel")
		icon.Name = "DropIcon"
		icon.AnchorPoint = Vector2.new(0, 0.5)
		icon.Position = UDim2.new(0, 12, 0.5, 0)
		icon.Size = UDim2.fromOffset(54, 54)
		icon.BackgroundTransparency = 1
		icon.ScaleType = Enum.ScaleType.Fit
		icon.ZIndex = 182
		icon:SetAttribute("NoAutoIcon", true)
		local okI = CASE_RUNTIME.IconsAtlas.ApplySkin(icon, tostring(data.SkinName or ""), tostring(data.CaseId or ""))
		if not okI then
			icon.Image = "rbxassetid://104199196070625"
		end
		icon.Parent = banner

		local hdr = Instance.new("TextLabel")
		hdr.Position = UDim2.new(0, 76, 0, 10)
		hdr.Size = UDim2.new(1, -172, 0, 18)
		hdr.BackgroundTransparency = 1
		hdr.Font = CASE_RUNTIME.FONT_BLACK
		hdr.TextSize = 11
		hdr.TextXAlignment = Enum.TextXAlignment.Left
		hdr.TextColor3 = Color3.fromRGB(255, 224, 128)
		hdr.Text = "✦ УЛЬТРА-РЕДКИЙ ДРОП  •  " .. formatBannerOdds(data.OneIn) .. " ✦"
		hdr.ZIndex = 182
		hdr.Parent = banner

		local mutPart = (data.MutationName and (tonumber(data.MutationMultiplier) or 1) > 1)
			and (tostring(data.MutationName) .. " ×" .. tostring(data.MutationMultiplier))
			or "Без мутации"
		local body = Instance.new("TextLabel")
		body.Position = UDim2.new(0, 76, 0, 29)
		body.Size = UDim2.new(1, -172, 0, 38)
		body.BackgroundTransparency = 1
		body.Font = CASE_RUNTIME.FONT_BOLD
		body.TextSize = 12
		body.TextWrapped = true
		body.TextXAlignment = Enum.TextXAlignment.Left
		body.TextYAlignment = Enum.TextYAlignment.Top
		body.RichText = true
		body.TextColor3 = Color3.fromRGB(236, 242, 255)
		body.Text = string.format(
			'<font color="#FFE082">%s</font> выбил <font color="#FF9AF7">%s</font> (%s / %s) из кейса %s!',
			tostring(data.PlayerName or "Игрок"),
			tostring(data.SkinName or "Скин"),
			tostring(data.WearShort or "FT"),
			mutPart,
			tostring(data.CaseName or "Кейс")
		)
		body.ZIndex = 182
		body.Parent = banner

		local priceLbl = Instance.new("TextLabel")
		priceLbl.AnchorPoint = Vector2.new(1, 0.5)
		priceLbl.Position = UDim2.new(1, -14, 0.5, 0)
		priceLbl.Size = UDim2.fromOffset(82, 32)
		priceLbl.BackgroundTransparency = 1
		priceLbl.Font = CASE_RUNTIME.FONT_BLACK
		priceLbl.TextSize = 16
		priceLbl.TextXAlignment = Enum.TextXAlignment.Right
		priceLbl.TextColor3 = Color3.fromRGB(124, 255, 175)
		priceLbl.Text = "$" .. CASE_RUNTIME.formatCompactMoney(tonumber(data.Price) or 0)
		priceLbl.ZIndex = 182
		priceLbl.Parent = banner

		playUltraCelebrationSound()
		spawnUiFireworks(accent)

		CASE_RUNTIME.TweenService:Create(banner, TweenInfo.new(0.45, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
			Position = UDim2.new(0.5, 0, 0, 22),
		}):Play()

		task.wait(8.0)

		local outTw = CASE_RUNTIME.TweenService:Create(banner, TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
			Position = UDim2.new(0.5, 0, 0, -110),
		})
		outTw:Play()
		outTw.Completed:Wait()
		if banner and banner.Parent then banner:Destroy() end
	end

	local function processQueue()
		if ultraAnnounceRunning then return end
		ultraAnnounceRunning = true
		while #ultraAnnounceQueue > 0 do
			local nextItem = table.remove(ultraAnnounceQueue, 1)
			local ok, err = pcall(showUltraBanner, nextItem)
			if not ok then warn("[GlobalUltraDrop] Banner error: " .. tostring(err)) end
			task.wait(0.25)
		end
		ultraAnnounceRunning = false
	end

	task.spawn(function()
		local rem = CASE_RUNTIME.ReplicatedStorage:WaitForChild("GlobalUltraDropEvent", 20)
		if rem and rem:IsA("RemoteEvent") then
			rem.OnClientEvent:Connect(function(payload)
				if typeof(payload) ~= "table" then return end
				table.insert(ultraAnnounceQueue, payload)
				task.spawn(processQueue)
			end)
		end
	end)
end
-- @AI-END
