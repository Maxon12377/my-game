--[[
	UITheme.lua  («UITheme»)  — версия 3
	Тип: ModuleScript
	Где лежит: ReplicatedStorage > UITheme

	ЧТО НОВОГО В v3
	  • ТЕМЫ: у каждого раздела свой цвет шапки и акцента (см. UITheme.Themes).
		Тёмная основа, скругления и обводка — единые; различается только цвет.
	  • Исправлен НАЕЗД ШАПКИ НА КОНТЕНТ: высота ленты теперь считается
		в ЛОКАЛЬНЫХ пикселях окна (раньше — в экранных, из-за чего при UIScale > 1
		лента получалась выше свободного места и накрывала вкладки).
	  • Лента создаётся только в свободной полосе сверху; иначе окно получает
		основу + рамку + оформленный заголовок без всякой ленты.
	  • Ничего не удаляется и не переименовывается; Size/Position скроллов,
		UIListLayout/UIGridLayout, RemoteEvent и обработчики не затрагиваются.

	Использование:
		UITheme.StyleWindowTree(window)                     -- тема по умолчанию (Cases)
		UITheme.StyleWindowTree(window, { theme = "Shop" }) -- фиолетовая тема
]]

local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")

local UITheme = {}

local function rgb(r, g, b)
	return Color3.fromRGB(r, g, b)
end

-- ══════════════════════════════════════════════════════════════════════════
-- ТЕМЫ РАЗДЕЛОВ
--   HeaderA/HeaderB — градиент шапки (сверху вниз)
--   Edge            — светлая кромка под шапкой
--   Accent          — цвет обводки окна и ключевых акцентов
-- ══════════════════════════════════════════════════════════════════════════
UITheme.Themes = {
	-- Кейсы / каталог: тёплый янтарно-оранжевый
	Cases = {
		HeaderA = rgb(255, 128, 36),
		HeaderB = rgb(255, 194, 62),
		Edge    = rgb(255, 236, 190),
		Accent  = rgb(255, 205, 85),
	},
	-- Магазин: глубокий фиолетово-синий / неон-фиолетовый
	Shop = {
		HeaderA = rgb(84, 54, 188),
		HeaderB = rgb(176, 116, 255),
		Edge    = rgb(226, 208, 255),
		Accent  = rgb(150, 116, 255),
	},
	-- Инвентарь: изумрудно-бирюзовый / мятный
	Inventory = {
		HeaderA = rgb(12, 130, 108),
		HeaderB = rgb(86, 226, 188),
		Edge    = rgb(206, 255, 238),
		Accent  = rgb(94, 224, 178),
	},
	-- Аукцион: золотисто-бирюзовый
	Auction = {
		HeaderA = rgb(16, 104, 124),
		HeaderB = rgb(96, 208, 214),
		Edge    = rgb(228, 240, 176),
		Accent  = rgb(240, 200, 96),
	},
	-- Обмен: насыщенный сине-золотой
	Trade = {
		HeaderA = rgb(28, 82, 164),
		HeaderB = rgb(104, 180, 250),
		Edge    = rgb(230, 236, 186),
		Accent  = rgb(242, 200, 104),
	},
	-- Зоны / локации: тёплый оранжево-коралловый
	Zones = {
		HeaderA = rgb(212, 78, 56),
		HeaderB = rgb(255, 152, 96),
		Edge    = rgb(255, 226, 198),
		Accent  = rgb(255, 138, 88),
	},
	-- Профиль игрока: бронза → золото
	Profile = {
		HeaderA = rgb(148, 100, 30),
		HeaderB = rgb(255, 208, 110),
		Edge    = rgb(255, 240, 198),
		Accent  = rgb(244, 200, 116),
	},
	-- Копилка: розовое золото
	Piggy = {
		HeaderA = rgb(174, 62, 122),
		HeaderB = rgb(255, 158, 196),
		Edge    = rgb(255, 226, 238),
		Accent  = rgb(255, 150, 190),
	},
	-- Апгрейдер: холодная сталь с голубым
	Upgrader = {
		HeaderA = rgb(48, 66, 112),
		HeaderB = rgb(126, 158, 226),
		Edge    = rgb(216, 232, 255),
		Accent  = rgb(140, 178, 250),
	},
	-- Ивенты / контракты: неоновая магента
	Events = {
		HeaderA = rgb(146, 40, 116),
		HeaderB = rgb(230, 120, 200),
		Edge    = rgb(255, 214, 244),
		Accent  = rgb(236, 132, 210),
	},
}

function UITheme.ResolveTheme(name)
	if type(name) == "table" then
		return name
	end
	return UITheme.Themes[name or "Cases"] or UITheme.Themes.Cases
end

-- Базовая палитра (тёмная основа у всех разделов одинаковая)
UITheme.Palette = {
	WindowBg       = rgb(26, 32, 46),
	WindowBgDeep   = rgb(15, 20, 30),
	TextMain       = rgb(246, 249, 255),
	TextMuted      = rgb(166, 181, 205),
	CloseBg        = rgb(206, 66, 60),
	CloseBgHover   = rgb(238, 92, 84),
	CloseStroke    = rgb(255, 148, 138),
}

local P = UITheme.Palette

--[[ Безопасный вызов необязательной функции: если модуль новее/старее, чем
	вызывающий код, и метода нет — просто ничего не делаем (fallback),
	вместо ошибки «attempt to call a nil value». ]]
local function safeCall(fn, ...)
	if typeof(fn) ~= "function" then
		return nil
	end
	local ok, result = pcall(fn, ...)
	if not ok then
		return nil
	end
	return result
end

-- ══════════════════════════════════════════════════════════════════════════
-- ПЕРЕЛИВ (батч 12): мягкие лучи в шапке + светящийся контур окна
--   • Новые слои ставятся с ZIndex САМОЙ ШАПКИ, то есть всегда НИЖЕ заголовка,
--     счётчиков и кнопок: текст и [X] остаются читаемыми.
--   • Анимация — сдвиг UIGradient.Offset в одном RenderStepped на все окна.
--   • У каждого окна своя фаза, поэтому переливаются не синхронно.
-- ══════════════════════════════════════════════════════════════════════════
local shineItems = {}
local shineClock = 0
local shineConn = nil
local shineSeed = 0

local function kp(position, transparency)
	return NumberSequenceKeypoint.new(position, transparency)
end

local function shineLoop()
	if shineConn then
		return
	end
	shineConn = RunService.RenderStepped:Connect(function(dt)
		shineClock = shineClock + dt
		for idx = #shineItems, 1, -1 do
			local item = shineItems[idx]
			local window = item.Window
			local gradient = item.Gradient
			if not (gradient and gradient.Parent) or not (window and window.Parent) then
				table.remove(shineItems, idx) -- [QA] окно/градиент уничтожены: запись больше не нужна
			elseif window.Visible then
				local phase = (shineClock * item.Speed + item.Phase) % 1
				gradient.Offset = Vector2.new(-1 + phase * 2, 0)
			end
		end
	end)
end

local function registerShine(gradient, speed, window)
	shineLoop()
	shineSeed = shineSeed + 1
	table.insert(shineItems, {
		Gradient = gradient,
		Speed = speed,
		Phase = (shineSeed * 0.37) % 1,
		Window = window,
	})
end

--[[ Слои-блики внутри шапки. Радиус берётся у самой шапки, чтобы свечение
	не вылезало за скруглённые углы. ]]
function UITheme.AddHeaderShine(header, theme, opts)
	if not header or not header:IsA("GuiObject") then
		return
	end
	if header:GetAttribute("UIThemeShine") then
		return
	end
	header:SetAttribute("UIThemeShine", true)
	theme = UITheme.ResolveTheme(theme)
	opts = opts or {}
	local window = opts.window or header.Parent or header

	local corner = header:FindFirstChildOfClass("UICorner")
	local radius = 12
	if corner and corner.CornerRadius.Scale == 0 then
		radius = corner.CornerRadius.Offset
	end
	local baseZ = header.ZIndex

	local function addLayer(name, color, rotation, keypoints, speed)
		local layer = Instance.new("Frame")
		layer.Name = name
		layer.Position = UDim2.new(0, 0, 0, 0)
		layer.Size = UDim2.new(1, 0, 1, 0)
		layer.BackgroundColor3 = color
		layer.BackgroundTransparency = 0
		layer.BorderSizePixel = 0
		layer.Active = false
		layer.Selectable = false
		layer.ZIndex = baseZ

		local layerCorner = Instance.new("UICorner")
		layerCorner.CornerRadius = UDim.new(0, radius)
		layerCorner.Parent = layer

		local grad = Instance.new("UIGradient")
		grad.Name = "UIThemeShineGradient"
		grad.Rotation = rotation
		grad.Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.new(1, 1, 1))
		grad.Transparency = NumberSequence.new(keypoints)
		grad.Parent = layer
		layer.Parent = header

		if speed and speed > 0 then
			registerShine(grad, speed, window)
		end
		return layer
	end

	local accent = theme.Accent

	-- постоянная мягкая подсветка: тёплая слева, холодная справа
	-- (шапка перестаёт выглядеть «чёрной полосой»)
	addLayer("UIThemeGlowWarm", accent, 0, {
		kp(0.00, 0.40), kp(0.30, 0.86), kp(0.66, 1.00), kp(1.00, 1.00),
	}, 0)
	addLayer("UIThemeGlowCool", Color3.fromRGB(132, 192, 255), 180, {
		kp(0.00, 0.52), kp(0.26, 0.88), kp(0.62, 1.00), kp(1.00, 1.00),
	}, 0)

	-- два бегущих диагональных луча
	addLayer("UIThemeBeamSoft", Color3.new(1, 1, 1), 20, {
		kp(0.00, 1.00), kp(0.34, 1.00), kp(0.44, 0.920),
		kp(0.50, 0.875), kp(0.56, 0.920), kp(0.66, 1.00), kp(1.00, 1.00),
	}, 0.11)
	addLayer("UIThemeBeamAccent", accent:Lerp(Color3.new(1, 1, 1), 0.45), 20, {
		kp(0.00, 1.00), kp(0.46, 1.00), kp(0.50, 0.935),
		kp(0.54, 1.00), kp(1.00, 1.00),
	}, 0.055)
end

--[[ Обводка с бегущим цветным градиентом. Чужая (авторская) обводка
	с атрибутом UIThemeStrokeManual не трогается — у неё свой перелив. ]]
function UITheme.AnimateStroke(stroke, theme, opts)
	if not stroke or not stroke:IsA("UIStroke") then
		return
	end
	if stroke:GetAttribute("UIThemeStrokeManual") or stroke:GetAttribute("UIThemeShine") then
		return
	end
	stroke:SetAttribute("UIThemeShine", true)
	theme = UITheme.ResolveTheme(theme)
	opts = opts or {}

	local grad = stroke:FindFirstChildOfClass("UIGradient")
	if not grad then
		-- ВАЖНО: не через ensure() — этот блок стоит выше его объявления,
		-- поэтому имя резолвилось в nil («attempt to call a nil value»).
		grad = Instance.new("UIGradient")
		grad.Name = "UIThemeShineGradient"
		grad.Parent = stroke
	end
	grad.Enabled = true
	grad.Rotation = 0

	local accent = theme.Accent
	local hi = accent:Lerp(Color3.new(1, 1, 1), 0.78)
	local cool = Color3.fromRGB(150, 214, 255)
	grad.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0.00, accent),
		ColorSequenceKeypoint.new(0.26, hi),
		ColorSequenceKeypoint.new(0.50, cool),
		ColorSequenceKeypoint.new(0.74, hi),
		ColorSequenceKeypoint.new(1.00, accent),
	})

	local transparency = tonumber(stroke.Transparency) or 0
	if transparency > 0.15 then
		stroke.Transparency = 0.15
	end

	registerShine(grad, 0.075, opts.window or stroke.Parent)
end


-- ══════════════════════════════════════════════════════════════════════════
-- ХЕЛПЕРЫ
-- ══════════════════════════════════════════════════════════════════════════
local DECO_PREFIX = "UITheme"

local function isOurDeco(obj)
	return string.sub(obj.Name, 1, #DECO_PREFIX) == DECO_PREFIX
end

local function ensure(parent, className, name)
	local found = parent:FindFirstChild(name)
	if found and found:IsA(className) then
		return found
	end
	local obj = Instance.new(className)
	obj.Name = name
	obj.Parent = parent
	return obj
end

local function hookHover(btn, onEnter, onLeave, tag)
	if btn:GetAttribute(tag) then
		return
	end
	btn:SetAttribute(tag, true)
	btn.MouseEnter:Connect(onEnter)
	btn.MouseLeave:Connect(onLeave)
end

-- Коэффициент масштабирования окна (UIScale / ResponsiveUI).
-- Нужен, чтобы высота шапки в локальных пикселях совпадала со свободным местом,
-- измеренным в экранных пикселях.
local function windowScale(window)
	local abs, size, parent = window.AbsoluteSize, window.Size, window.Parent
	local parentY
	if parent and parent:IsA("GuiObject") then
		parentY = parent.AbsoluteSize.Y
	else
		local camera = workspace.CurrentCamera
		parentY = camera and camera.ViewportSize.Y or abs.Y
	end

	local localHeight = size.Y.Scale * parentY + size.Y.Offset
	local localWidth = size.X.Scale * (parent and parent:IsA("GuiObject") and parent.AbsoluteSize.X or abs.X) + size.X.Offset

	local sy = (localHeight > 1) and (abs.Y / localHeight) or 0
	local sx = (localWidth > 1) and (abs.X / localWidth) or 0
	local scale = math.max(sx, sy)
	if scale <= 0.05 or scale > 5 then
		return 1
	end
	return scale
end

-- ══════════════════════════════════════════════════════════════════════════
-- ОКНО: тёмная основа + скругление + обводка в цвете темы
-- ══════════════════════════════════════════════════════════════════════════
function UITheme.StyleWindow(window, opts)
	if not window or not window:IsA("GuiObject") then
		return
	end
	opts = opts or {}
	local theme = UITheme.ResolveTheme(opts.theme)

	window.BackgroundColor3 = P.WindowBg
	-- Ровный тёмный фон: убираем «стеклянность» (GLASS 0.3–0.5), из-за которой
	-- сквозь окно просвечивал мир и читались кривые слои.
	if window.BackgroundTransparency > 0.06 then
		window.BackgroundTransparency = 0.04
	end
	window.BorderSizePixel = 0

	local corner = window:FindFirstChildOfClass("UICorner")
	if not corner then
		corner = ensure(window, "UICorner", "UIThemeCorner")
	end
	corner.CornerRadius = UDim.new(0, opts.cornerRadius or 16)

	local bgGrad = window:FindFirstChildOfClass("UIGradient")
	if not bgGrad then
		bgGrad = ensure(window, "UIGradient", "UIThemeWindowGradient")
	end
	bgGrad.Rotation = 90
	bgGrad.Enabled = true
	bgGrad.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, P.WindowBg),
		ColorSequenceKeypoint.new(1, P.WindowBgDeep),
	})

	-- обводка в цвете акцента раздела
	local stroke = window:FindFirstChildOfClass("UIStroke")
	-- Авторская (анимированная) обводка: только толщина и режим, без перекраски.
	if stroke and stroke:GetAttribute("UIThemeStrokeManual") then
		stroke.Thickness = opts.strokeThickness or 1.8
		stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		window:SetAttribute("UIThemeStyled", true)
		return
	end
	if not stroke then
		stroke = ensure(window, "UIStroke", "UIThemeStroke")
	end
	stroke.Color = theme.Accent
	stroke.Thickness = opts.strokeThickness or 1.8
	stroke.Transparency = 0
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border

	local accent = theme.Accent
	local accentHi = accent:Lerp(Color3.new(1, 1, 1), 0.55)
	local accentLow = accent:Lerp(Color3.new(0, 0, 0), 0.35)

	local strokeGrad = stroke:FindFirstChildOfClass("UIGradient")
	if not strokeGrad then
		strokeGrad = ensure(stroke, "UIGradient", "UIThemeStrokeGradient")
	end
	strokeGrad.Enabled = true
	strokeGrad.Rotation = 90
	strokeGrad.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0.00, accentLow),
		ColorSequenceKeypoint.new(0.35, accentHi),
		ColorSequenceKeypoint.new(0.65, accentHi),
		ColorSequenceKeypoint.new(1.00, accentLow),
	})

	window:SetAttribute("UIThemeStyled", true)
end

-- ══════════════════════════════════════════════════════════════════════════
-- СУЩЕСТВУЮЩАЯ ШАПКА: только перекраска в цвета темы
-- ══════════════════════════════════════════════════════════════════════════
function UITheme.ApplyHeaderLook(header, opts)
	if not header or not header:IsA("GuiObject") then
		return
	end
	opts = opts or {}
	local theme = UITheme.ResolveTheme(opts.theme)

	-- Тёмная шапка (батч 10): фон и градиент остаются авторскими,
	-- аппликатор только выравнивает радиус и приводит текст к общему виду.
	if header:GetAttribute("UIThemeHeaderDark") then
		header.BackgroundTransparency = 0
		header.BorderSizePixel = 0
		local darkCorner = header:FindFirstChildOfClass("UICorner")
		if not darkCorner then
			darkCorner = ensure(header, "UICorner", "UIThemeCorner")
		end
		darkCorner.CornerRadius = UDim.new(0, header:GetAttribute("UIThemeHeaderCorner") or 16)
		for _, desc in ipairs(header:GetDescendants()) do
			if desc:IsA("TextLabel") then
				desc.TextColor3 = P.TextMain
				desc.Font = Enum.Font.GothamBlack
				desc.TextStrokeColor3 = Color3.fromRGB(20, 14, 30)
				desc.TextStrokeTransparency = 0.6
			end
		end
		header:SetAttribute("UIThemeStyled", true)
		return
	end

	header.BackgroundColor3 = theme.HeaderA
	header.BackgroundTransparency = 0
	header.BorderSizePixel = 0

	local corner = header:FindFirstChildOfClass("UICorner")
	if not corner then
		corner = ensure(header, "UICorner", "UIThemeCorner")
	end
	-- радиус можно задать атрибутом: шапка вровень с углами окна
	corner.CornerRadius = UDim.new(0, opts.cornerRadius or header:GetAttribute("UIThemeHeaderCorner") or 12)

	local grad = header:FindFirstChildOfClass("UIGradient")
	if not grad then
		grad = ensure(header, "UIGradient", "UIThemeHeaderGradient")
	end
	grad.Enabled = true
	grad.Rotation = 90
	grad.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0.00, theme.HeaderA),
		ColorSequenceKeypoint.new(1.00, theme.HeaderB),
	})

	for _, desc in ipairs(header:GetDescendants()) do
		if desc:IsA("TextLabel") then
			desc.TextColor3 = P.TextMain
			desc.Font = Enum.Font.GothamBlack
			desc.TextStrokeColor3 = Color3.fromRGB(20, 14, 30)
			desc.TextStrokeTransparency = 0.6
		end
	end

	header:SetAttribute("UIThemeStyled", true)
end

-- ══════════════════════════════════════════════════════════════════════════
-- ЗАМЕР СВОБОДНОГО МЕСТА СВЕРХУ (в экранных пикселях)
-- ══════════════════════════════════════════════════════════════════════════
local HEADER_BUTTON_MAX_H = 46
local HEADER_MAX_HEIGHT = 50      -- жёсткий лимит: шапка никогда не выше
local HEADER_MIN_GAP = 8          -- обязательный зазор до контента, px

local function isBlockingContent(window, child)
	if isOurDeco(child) or not child.Visible then
		return false
	end

	local topOffset = child.AbsolutePosition.Y - window.AbsolutePosition.Y
	local height = child.AbsoluteSize.Y

	if child:IsA("GuiButton") then
		if height <= HEADER_BUTTON_MAX_H and topOffset <= 50 then
			return false -- мелкая кнопка шапки (крестик, обновление)
		end
		return true
	end

	if child:IsA("TextLabel") or child:IsA("ImageLabel") then
		local bottom = topOffset + height
		if topOffset <= 46 and bottom <= 58 then
			return false -- это сама строка заголовка
		end
		return true
	end

	if child:IsA("ScrollingFrame") or child:IsA("TextBox") then
		return true
	end

	-- небольшая панель в верхней строке (счётчик кристаллов и пр.) — часть шапки
	if child:IsA("Frame") and height <= 44 and topOffset <= 50 then
		return false
	end

	if child:IsA("Frame") and #child:GetChildren() > 0 and height > 3 then
		return true
	end

	return false
end

local function measureFreeTop(window)
	local winAbs = window.AbsoluteSize
	local freeY = math.min(winAbs.Y, 260)
	for _, child in ipairs(window:GetChildren()) do
		if child:IsA("GuiObject") and isBlockingContent(window, child) then
			local topOffset = child.AbsolutePosition.Y - window.AbsolutePosition.Y
			if topOffset >= 0 and topOffset < freeY then
				freeY = topOffset
			end
		end
	end
	return freeY
end

-- ══════════════════════════════════════════════════════════════════════════
-- ПОИСК ШАПОК
-- ══════════════════════════════════════════════════════════════════════════
local HEADER_NAMES = { "header", "titlebar", "topbar", "headerbar", "topbarbg", "titlebarframe", "shopheader" }

local function findNamedHeader(window)
	for _, child in ipairs(window:GetChildren()) do
		if child:IsA("Frame") and not isOurDeco(child) then
			local lower = string.lower(child.Name)
			for _, name in ipairs(HEADER_NAMES) do
				if lower == name then
					return child
				end
			end
		end
	end
	return nil
end

local function findStructuralHeader(window)
	local winAbs = window.AbsoluteSize
	if winAbs.X < 120 then
		return nil
	end
	for _, child in ipairs(window:GetChildren()) do
		if child:IsA("Frame") and child.Visible and not isOurDeco(child) then
			local size = child.AbsoluteSize
			local topOffset = child.AbsolutePosition.Y - window.AbsolutePosition.Y
			local wide = size.X >= winAbs.X * 0.6
			local short = size.Y >= 28 and size.Y <= 96
			if wide and short and topOffset <= 10 then
				for _, desc in ipairs(child:GetDescendants()) do
					if desc:IsA("TextLabel") and desc.TextSize >= 14 then
						return child
					end
				end
			end
		end
	end
	return nil
end

-- ══════════════════════════════════════════════════════════════════════════
-- СВОЯ ЛЕНТА ШАПКИ
-- ══════════════════════════════════════════════════════════════════════════
local function buildHeaderBand(window, bandHeight, theme)
	local band = ensure(window, "Frame", "UIThemeHeader")
	band.AnchorPoint = Vector2.new(0, 0)
	band.Position = UDim2.fromScale(0, 0)
	band.Size = UDim2.new(1, 0, 0, bandHeight)
	band.BackgroundColor3 = theme.HeaderA
	band.BackgroundTransparency = 0
	band.BorderSizePixel = 0
	band.ZIndex = window.ZIndex
	band.ClipsDescendants = true

	local corner = ensure(band, "UICorner", "UIThemeCorner")
	corner.CornerRadius = UDim.new(0, 14)

	local grad = ensure(band, "UIGradient", "UIThemeHeaderGradient")
	grad.Enabled = true
	grad.Rotation = 90
	grad.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0.00, theme.HeaderA),
		ColorSequenceKeypoint.new(1.00, theme.HeaderB),
	})

	local stripes = ensure(band, "Frame", "UIThemeStripes")
	stripes.Size = UDim2.fromScale(1, 1)
	stripes.BackgroundColor3 = Color3.new(1, 1, 1)
	stripes.BackgroundTransparency = 0
	stripes.BorderSizePixel = 0
	stripes.ZIndex = band.ZIndex + 1

	local stripeGrad = ensure(stripes, "UIGradient", "UIThemeStripeGradient")
	stripeGrad.Enabled = true
	stripeGrad.Rotation = 20
	stripeGrad.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0.00, 1.00),
		NumberSequenceKeypoint.new(0.08, 0.82),
		NumberSequenceKeypoint.new(0.16, 1.00),
		NumberSequenceKeypoint.new(0.24, 0.90),
		NumberSequenceKeypoint.new(0.32, 1.00),
		NumberSequenceKeypoint.new(0.40, 0.82),
		NumberSequenceKeypoint.new(0.48, 1.00),
		NumberSequenceKeypoint.new(0.56, 0.90),
		NumberSequenceKeypoint.new(0.64, 1.00),
		NumberSequenceKeypoint.new(0.72, 0.82),
		NumberSequenceKeypoint.new(0.80, 1.00),
		NumberSequenceKeypoint.new(0.88, 0.90),
		NumberSequenceKeypoint.new(1.00, 1.00),
	})

	local edge = ensure(band, "Frame", "UIThemeHeaderEdge")
	edge.AnchorPoint = Vector2.new(0, 1)
	edge.Position = UDim2.fromScale(0, 1)
	edge.Size = UDim2.new(1, 0, 0, 2)
	edge.BackgroundColor3 = theme.Edge
	edge.BackgroundTransparency = 0.35
	edge.BorderSizePixel = 0
	edge.ZIndex = band.ZIndex + 1

	return band
end

-- ══════════════════════════════════════════════════════════════════════════
-- ЗАГОЛОВОК / КРЕСТИК
-- ══════════════════════════════════════════════════════════════════════════
local function findTitleLabel(window, maxTop)
	local winAbs, winPos = window.AbsoluteSize, window.AbsolutePosition
	local best, bestScore = nil, -math.huge
	for _, desc in ipairs(window:GetDescendants()) do
		if desc:IsA("TextLabel") and desc.Visible and not isOurDeco(desc) then
			local size = desc.AbsoluteSize
			local topGap = desc.AbsolutePosition.Y - winPos.Y
			local leftGap = desc.AbsolutePosition.X - winPos.X
			if size.Y >= 12 and size.Y <= 60 and topGap >= -4 and topGap <= maxTop
				and leftGap >= -4 and leftGap <= winAbs.X * 0.6 then
				local score = desc.TextSize + (desc.Font == Enum.Font.GothamBlack and 6 or 0)
				if score > bestScore then
					best, bestScore = desc, score
				end
			end
		end
	end
	return best
end

local function findCloseButton(window)
	local winAbs, winPos = window.AbsoluteSize, window.AbsolutePosition
	for _, desc in ipairs(window:GetDescendants()) do
		if desc:IsA("GuiButton") and not isOurDeco(desc) then
			local name = string.lower(desc.Name)
			local text = desc:IsA("TextButton") and string.upper(desc.Text) or ""
			local isClose = string.find(name, "close") ~= nil
				or text == "X" or text == "✕" or text == "×" or text == "Х"
			if isClose then
				local pos = desc.AbsolutePosition
				local rightGap = (winPos.X + winAbs.X) - (pos.X + desc.AbsoluteSize.X)
				local topGap = pos.Y - winPos.Y
				if topGap <= winAbs.Y * 0.25 and rightGap <= winAbs.X * 0.3 then
					return desc
				end
			end
		end
	end
	return nil
end

function UITheme.StyleCloseButton(btn)
	if not btn or not btn:IsA("GuiButton") then
		return
	end

	btn.BackgroundColor3 = P.CloseBg
	btn.BackgroundTransparency = 0
	btn.BorderSizePixel = 0
	if btn:IsA("TextButton") then
		btn.TextColor3 = Color3.new(1, 1, 1)
		btn.Font = Enum.Font.GothamBlack
	end

	local corner = btn:FindFirstChildOfClass("UICorner")
	if not corner then
		corner = ensure(btn, "UICorner", "UIThemeCorner")
	end
	corner.CornerRadius = UDim.new(0, 9)

	local stroke = btn:FindFirstChildOfClass("UIStroke")
	if not stroke then
		stroke = ensure(btn, "UIStroke", "UIThemeStroke")
	end
	stroke.Color = P.CloseStroke
	stroke.Thickness = 1.4
	stroke.Transparency = 0.45

	hookHover(btn, function()
		TweenService:Create(btn, TweenInfo.new(0.12), { BackgroundColor3 = P.CloseBgHover }):Play()
		TweenService:Create(stroke, TweenInfo.new(0.12), { Transparency = 0.1 }):Play()
	end, function()
		TweenService:Create(btn, TweenInfo.new(0.16), { BackgroundColor3 = P.CloseBg }):Play()
		TweenService:Create(stroke, TweenInfo.new(0.16), { Transparency = 0.45 }):Play()
	end, "UIThemeCloseHooked")
end

-- ══════════════════════════════════════════════════════════════════════════
-- КНОПКИ
-- ══════════════════════════════════════════════════════════════════════════
local function hasVisibleContent(btn)
	if btn:IsA("ImageButton") then
		return btn.Image ~= "" and btn.Image ~= nil
	end
	if btn:IsA("TextButton") then
		return #string.gsub(btn.Text or "", "%s", "") >= 2
	end
	return false
end

local function styleActionButton(btn, theme)
	if btn:GetAttribute("UIThemeStyled") then
		return
	end
	if not hasVisibleContent(btn) then
		return
	end
	if (tonumber(btn.BackgroundTransparency) or 0) > 0.6 then
		return
	end
	local size = btn.AbsoluteSize
	if size.X * size.Y < 900 then
		return
	end

	local corner = btn:FindFirstChildOfClass("UICorner")
	if not corner then
		corner = ensure(btn, "UICorner", "UIThemeCorner")
		corner.CornerRadius = UDim.new(0, 9)
	end

	if not btn:FindFirstChildOfClass("UIGradient") then
		local grad = ensure(btn, "UIGradient", "UIThemeButtonGradient")
		grad.Rotation = 90
		grad.Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 255, 255)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(224, 230, 242)),
		})
	end

	local stroke = btn:FindFirstChildOfClass("UIStroke")
	if not stroke then
		stroke = ensure(btn, "UIStroke", "UIThemeButtonStroke")
		stroke.Color = theme and theme.Edge or Color3.new(1, 1, 1)
		stroke.Thickness = 1.1
		stroke.Transparency = 0.72
		stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	end

	hookHover(btn, function()
		TweenService:Create(stroke, TweenInfo.new(0.14), { Transparency = 0.28 }):Play()
	end, function()
		TweenService:Create(stroke, TweenInfo.new(0.2), { Transparency = 0.72 }):Play()
	end, "UIThemeBtnHooked")

	btn:SetAttribute("UIThemeStyled", true)
end

function UITheme.StyleButtons(window, skip, theme)
	if not window then
		return
	end
	skip = skip or {}
	for _, desc in ipairs(window:GetDescendants()) do
		if desc:IsA("GuiButton") and not skip[desc] and not isOurDeco(desc) then
			styleActionButton(desc, theme)
		end
	end
end

-- ══════════════════════════════════════════════════════════════════════════
-- СПИСКИ (ScrollingFrame): ровный тёмный фон + скругление + тонкая рамка.
-- CanvasSize / CanvasPosition / ScrollBarThickness НЕ трогаем.
-- ══════════════════════════════════════════════════════════════════════════
function UITheme.StyleList(scroll, theme)
	if not scroll or not scroll:IsA("ScrollingFrame") then
		return
	end
	if scroll:GetAttribute("UIThemeListStyled") then
		return
	end
	theme = UITheme.ResolveTheme(theme)

	scroll.BackgroundColor3 = Color3.fromRGB(18, 24, 36)
	if (tonumber(scroll.BackgroundTransparency) or 0) > 0.35 then
		scroll.BackgroundTransparency = 0.18
	end
	scroll.BorderSizePixel = 0

	local corner = scroll:FindFirstChildOfClass("UICorner")
	if not corner then
		corner = ensure(scroll, "UICorner", "UIThemeCorner")
	end
	corner.CornerRadius = UDim.new(0, 10)

	if not scroll:FindFirstChildOfClass("UIStroke") then
		local stroke = ensure(scroll, "UIStroke", "UIThemeListStroke")
		stroke.Color = theme.Accent
		stroke.Thickness = 1.2
		stroke.Transparency = 0.72
		stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	end

	scroll:SetAttribute("UIThemeListStyled", true)
end

function UITheme.StyleLists(window, theme)
	if not window then
		return
	end
	for _, child in ipairs(window:GetChildren()) do
		if child:IsA("ScrollingFrame") then
			UITheme.StyleList(child, theme)
		end
	end
end

-- ══════════════════════════════════════════════════════════════════════════
-- КАРТОЧКА (ручной вызов)
-- ══════════════════════════════════════════════════════════════════════════
function UITheme.StyleCard(frame, opts)
	if not frame or not frame:IsA("GuiObject") then
		return
	end
	if frame:GetAttribute("UIThemeStyled") then
		return
	end
	local theme = UITheme.ResolveTheme((opts or {}).theme)
	local corner = frame:FindFirstChildOfClass("UICorner")
	if not corner then
		corner = ensure(frame, "UICorner", "UIThemeCorner")
		corner.CornerRadius = UDim.new(0, 12)
	end
	if not frame:FindFirstChildOfClass("UIStroke") then
		local stroke = ensure(frame, "UIStroke", "UIThemeCardStroke")
		stroke.Color = theme.Accent
		stroke.Thickness = 1.2
		stroke.Transparency = 0.55
		stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	end
	frame:SetAttribute("UIThemeStyled", true)
end

-- ══════════════════════════════════════════════════════════════════════════
-- ОСНОВНОЙ ВХОД
-- ══════════════════════════════════════════════════════════════════════════
function UITheme.StyleWindowTree(window, opts)
	if not window or not window:IsA("GuiObject") then
		return
	end
	opts = opts or {}
	local theme = UITheme.ResolveTheme(opts.theme)

	UITheme.StyleWindow(window, opts)

	local close = findCloseButton(window)
	local header = findNamedHeader(window) or findStructuralHeader(window)
	local builtBand = nil -- лента, созданная ниже (окна без своей шапки)

	if header then
		UITheme.ApplyHeaderLook(header, opts)
	else
		-- высота свободной полосы: экранные пиксели → локальные
		local scale = windowScale(window)
		local freeTopLocal = measureFreeTop(window) / scale
		local bandHeight = math.floor(math.clamp(freeTopLocal - 4, 0, HEADER_MAX_HEIGHT))

		-- ЖЁСТКОЕ ПРАВИЛО: между низом шапки и первым элементом контента
		-- должно остаться не меньше HEADER_MIN_GAP. Если места не хватает —
		-- шапку не строим (лучше без неё, чем поверх вкладок).
		if bandHeight >= 34 and (bandHeight + HEADER_MIN_GAP) > freeTopLocal then
			bandHeight = 0
		end

		if bandHeight >= 34 then
			local band = buildHeaderBand(window, bandHeight, theme)
			builtBand = band

			-- Поднимаем ВСЮ верхнюю строку (заголовок, «ПРОДАТЬ ВСЁ», [X] и т.п.),
			-- иначе элементы с тем же ZIndex окажутся под полосами ленты.
			for _, child in ipairs(window:GetChildren()) do
				if child:IsA("GuiObject") and not isOurDeco(child) and child.Visible then
					local topLocal = (child.AbsolutePosition.Y - window.AbsolutePosition.Y) / scale
					if topLocal <= bandHeight + 6 and child.ZIndex <= band.ZIndex + 1 then
						child.ZIndex = band.ZIndex + 3
					end
				end
			end

			-- На всю глубину верхней строки: вложенные подписи/кнопки шапки
			for _, desc in ipairs(window:GetDescendants()) do
				if desc:IsA("TextLabel") or desc:IsA("GuiButton") then
					local topLocal = (desc.AbsolutePosition.Y - window.AbsolutePosition.Y) / scale
					if topLocal <= bandHeight + 6 and desc.ZIndex <= band.ZIndex + 1 then
						desc.ZIndex = band.ZIndex + 3
					end
				end
			end

			local title = findTitleLabel(window, bandHeight + 8)
			if title then
				title.TextColor3 = P.TextMain
				title.Font = Enum.Font.GothamBlack
				title.TextStrokeColor3 = Color3.fromRGB(16, 12, 24)
				title.TextStrokeTransparency = 0.55
			end
		else
			-- места под ленту нет — вёрстку не трогаем, оформляем только текст
			local title = findTitleLabel(window, math.max(40, freeTopLocal))
			if title then
				title.TextColor3 = P.TextMain
				title.Font = Enum.Font.GothamBlack
				title.TextStrokeColor3 = Color3.fromRGB(16, 12, 24)
				title.TextStrokeTransparency = 0.6
			end
		end
	end

	-- [FIX 12] перелив: лучи в шапке + светящийся контур окна.
	-- ZIndex существующих объектов не меняем; новые слои идут с ZIndex шапки.
	local shineHeader = header or builtBand
	if shineHeader then
		safeCall(UITheme.AddHeaderShine, shineHeader, theme, { window = window })
		local headerStroke = shineHeader:FindFirstChildOfClass("UIStroke")
		if headerStroke then
			safeCall(UITheme.AnimateStroke, headerStroke, theme, { window = window })
		end
	end
	local windowStroke = window:FindFirstChildOfClass("UIStroke")
	if windowStroke then
		safeCall(UITheme.AnimateStroke, windowStroke, theme, { window = window })
	end

	if close then
		UITheme.StyleCloseButton(close)
	end

	UITheme.StyleLists(window, theme)
	UITheme.StyleButtons(window, close and { [close] = true } or nil, theme)

	window:SetAttribute("UIThemeStyled", true)
end

return UITheme