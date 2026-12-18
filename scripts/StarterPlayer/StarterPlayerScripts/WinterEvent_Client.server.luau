--[[
	WinterEvent_Client.lua
	Тип: LocalScript (клиент)
	Где лежит: StarterPlayer > StarterPlayerScripts > WinterEvent_Client

	════════════════════════════════════════════════════════════════════════
	ПОЛНАЯ ЗИМНЯЯ АДАПТАЦИЯ — ОДИН АВТОНОМНЫЙ СКРИПТ
	════════════════════════════════════════════════════════════════════════
	Скрипт НИЧЕГО не меняет в существующих скриптах и объектах игры:
	весь декор создаётся программно, живёт в своих контейнерах и в любой
	момент убирается целиком.

	ЧТО ДЕЛАЕТ
	  1. Снегопад в мире: невидимый ParticleEmitter, который плавно летит
	     за камерой (папка Workspace._WinterDecor).
	  2. Холодный оттенок/дымка: свой ColorCorrectionEffect (и Atmosphere,
	     только если его ещё нет) — существующее освещение не трогается.
	  3. Снежные шапки на карточках кейсов: `_WinterSnowCap` поверх верхней
	     грани каждой карточки `CaseCard_*` в каталоге (и на большом превью
	     кейса, если включено) + редкие мини-снежинки внутри карточки.
	     Новые карточки отслеживаются через DescendantAdded.
	  4. Зимние эффекты на окнах: `_WinterOverlay_<имя окна>` (падающие
	     снежинки) и `_WinterFrost` (иней по верхним углам шапки) для
	     Каталога, Инвентаря, Магазина, Аукциона, Копилки, Апгрейдера,
	     Трейда и любого другого окна с шапкой.
	     Всё с Active = false — клики мышью НИКОГДА не блокируются.

	КАК ВЫКЛЮЧИТЬ / УДАЛИТЬ
	  • `Disabled = true` у скрипта — декор убирается (см. блок «УБОРКА»);
	  • удалить скрипт — тоже уборка (script.Destroying);
	  • если что-то осталось (например, Studio «Stop» без выхода), при
	    следующем запуске скрипт СНАЧАЛА выметает свои следы (sweepLeftovers).
	  • руками: удалить `Workspace._WinterDecor`, объекты с тегом
	    `_WinterDecor`, и всё с именами `_WinterSnowCap`, `_WinterFrost`,
	    `_WinterOverlay_*` в PlayerGui.

	ВСЁ НАСТРАИВАЕТСЯ В CONFIG НИЖЕ (строки 40–150).
]]

-- ══════════════════════════════════════════════════════════════════════════
--  CONFIG — единственное место, где что-то крутится
-- ══════════════════════════════════════════════════════════════════════════
local CONFIG = {
	-- ГЛАВНЫЙ ВЫКЛЮЧАТЕЛЬ: false — скрипт не создаёт ничего вообще
	Enabled = true,

	-- ── 1. СНЕГ С НЕБА (3D) ────────────────────────────────────────────
	Snow3D = {
		Enabled = true,          -- включить снегопад в мире
		Rate = 190,              -- сколько снежинок рождается в секунду (густота)
		Lifetime = 5.5,          -- сколько живёт одна снежинка (сек)
		Speed = 4,               -- начальная скорость падения
		Gravity = 6,             -- ускорение вниз
		Wind = 2.5,              -- боковой ветер (X/Z, стадов)
		SizeMin = 0.10,          -- минимальный размер снежинки
		SizeMax = 0.24,          -- максимальный размер снежинки
		SpawnSpread = 34,        -- радиус разброса эмиттера (стадов)
		HeightAbove = 22,        -- насколько выше камеры рождается снег
		DepthAhead = 6,          -- насколько впереди камеры
		FollowSpeed = 12,        -- плавность следования за камерой (0 = жёстко)
		Color = Color3.fromRGB(255, 255, 255),
		-- Пусто = стандартный спрайт частицы. Можно вставить свой ID:
		-- Texture = "rbxassetid://1234567890"
		Texture = "",
	},

	-- ── 2. ЗИМНЯЯ ДЫМКА / ХОЛОДНЫЙ ОТТЕНЕК ─────────────────────────────
	Haze = {
		Enabled = true,
		TintColor = Color3.fromRGB(216, 231, 255), -- холодный оттенок
		Saturation = 0.88,        -- 0.8–1.0 (ниже — «зимняя» приглушённость)
		Contrast = 0.03,          -- лёгкий контраст
		Brightness = 0.01,
		AtmosphereEnabled = true, -- добавить Atmosphere, если его нет в Lighting
		AtmosphereDensity = 0.14,
		AtmosphereHaze = 1.6,
		AtmosphereColor = Color3.fromRGB(198, 216, 245),
	},

	-- ── 3. СНЕЖНЫЕ ШАПКИ НА КАРТОЧКАХ КЕЙСОВ ────────────────────────────
	CaseCaps = {
		Enabled = true,          -- зимние эффекты на карточках кейсов
		-- Белый сугроб-плашка по верхнему краю карточки. ВЫКЛЮЧЕНО: это и была
		-- белая полоса поверх карточки. true — вернуть сугроб (Height/Drips/IceGlints).
		ShowSnowBar = false,
		Height = 14,             -- высота сугроба, только если ShowSnowBar = true
		Opacity = 0.10,          -- его прозрачность
		Drips = 3,               -- «капли» сугроба
		IceGlints = true,        -- блики льда (тоже только при ShowSnowBar = true)
		MiniFlakes = 2,          -- лёгкие снежинки внутри карточки (0 = выкл)
		MiniFlakeSpeed = 26,     -- скорость мини-снежинок (px/сек)
		MiniFlakeTransparency = 0.55, -- прозрачность мини-снежинок
		IncludePreview = true,   -- снежинки и на большом превью кейса
		-- Имена карточек, к которым добавляется шапка
		CardNamePatterns = { "^CaseCard_" }, -- сюда можно дописать "^SkinCard_", "^InvCard_" и т.п.
		PreviewNames = { "CaseIcon" },
	},

	-- ── 4. СНЕЖИНКИ И ИНЕЙ НА ОКНАХ ────────────────────────────────────
	WindowEffects = {
		Enabled = true,          -- снежинки внутри открытых окон (не поверх HUD)
		FlakesPerWindow = 4,     -- сколько снежинок на одно окно (0 = выкл)
		FlakeSpeedMin = 26,      -- px/сек
		FlakeSpeedMax = 62,
		FlakeSizeMin = 9,        -- размер глифа (TextSize)
		FlakeSizeMax = 15,
		FlakeTransparency = 0.6,
		FlakeGlyph = "❄",        -- если глиф не отображается — поставь "•" или "*"
		SnowArea = 0.62,         -- доля высоты окна, где падают снежинки (1 = всё окно)
		OverlayZIndex = 400,     -- ZIndex наших накладок (выше содержимого окна)
		DisplayOrder = 190,      -- ScreenGui нашего слоя (выше всех окон игры)
		MaxOverlays = 8,         -- максимум окон с эффектами одновременно

		-- Кого НЕ трогаем никогда: HUD, баннеры, таймеры событий, меню,
		-- уведомления, чат, лидерборд. Это защита верхней части экрана.
		BlacklistNames = {
			"hud", "banner", "feed", "event", "timer", "contract", "toast",
			"notify", "splash", "announce", "menu", "admin", "chat",
			"leaderboard", "tutorial", "hint", "warn", "sidebar",
		},
		-- Окна, которые узнаём по имени (плюс любое реально большое окно)
		NameHints = {
			"window", "modal", "catalog", "inventory", "shop", "auction",
			"trade", "piggy", "upgrader", "bank", "case", "panel",
		},
		ModalSizeFraction = 0.45, -- окно должно быть ≥45% ширины И высоты экрана
	},

	Frost = {
		-- ВЫКЛЮЧЕНО по умолчанию: в шапке «КАТАЛОГ КЕЙСОВ» это читалось как
		-- белые полосы. true — вернуть два маленьких уголка (CornerWidth x CornerHeight).
		Enabled = false,
		-- ниже — параметры на случай Enabled = true
		Opacity = 0.16,          -- прозрачность инея
		CornerWidth = 150,       -- ширина «языка» в углу, px (это НЕ полоса на весь экран)
		CornerHeight = 22,       -- высота, px
		MaxWidthFraction = 0.22, -- но не шире 22% ширины окна
		MinHeaderWidth = 220,    -- шапка уже этого — окно не ищем
	},

	Debug = false,               -- true — печатать в Output, что скрипт нашёл
	SweepInterval = 1.5,         -- как часто (сек) искать новые окна/карточки
}

-- ══════════════════════════════════════════════════════════════════════════
--  СЛУЖБЫ И КОНСТАНТЫ ИМЁН (менять не нужно)
-- ══════════════════════════════════════════════════════════════════════════
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local Workspace = game:GetService("Workspace")
local CollectionService = game:GetService("CollectionService")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local TAG = "_WinterDecor"
local WS_FOLDER = "_WinterDecor"
local OVERLAY_GUI = "WinterEventOverlay"
local CAP_NAME = "_WinterSnowCap"
local FROST_NAME = "_WinterFrost"
local OVERLAY_PREFIX = "_WinterOverlay_"

local WINDOW_EFFECTS = CONFIG.Enabled and CONFIG.WindowEffects.Enabled
local CAPS_ON = CONFIG.Enabled and CONFIG.CaseCaps.Enabled

local function log(...)
	if CONFIG.Debug then
		print("[Winter]", ...)
	end
end

-- ══════════════════════════════════════════════════════════════════════════
--  РЕЕСТР СОЗДАННОГО (чтобы убрать всё до последнего объекта)
-- ══════════════════════════════════════════════════════════════════════════
local tracked = {}
local connections = {}
local tornDown = false

local function track(instance)
	if not instance then
		return instance
	end
	tracked[instance] = true
	pcall(function()
		instance:SetAttribute("_WinterCreated", true)
	end)
	pcall(function()
		CollectionService:AddTag(instance, TAG)
	end)
	return instance
end

local function connect(signal, callback)
	if not signal then
		return nil
	end
	local ok, connection = pcall(function()
		return signal:Connect(callback)
	end)
	if ok and connection then
		table.insert(connections, connection)
		return connection
	end
	return nil
end

local function safe(fn, ...)
	local ok, result = pcall(fn, ...)
	if not ok then
		log("ошибка:", tostring(result))
	end
	return result
end

-- ══════════════════════════════════════════════════════════════════════════
--  УБОРКА: возвращаем игру в исходное состояние
-- ══════════════════════════════════════════════════════════════════════════
local function destroyAll()
	if tornDown then
		return
	end
	tornDown = true

	for _, connection in ipairs(connections) do
		pcall(function()
			connection:Disconnect()
		end)
	end
	table.clear(connections)

	for instance in pairs(tracked) do
		if typeof(instance) == "Instance" then
			pcall(function()
				CollectionService:RemoveTag(instance, TAG)
			end)
			pcall(function()
				instance:Destroy()
			end)
		end
	end
	table.clear(tracked)

	-- страховка: контейнеры и накладки, даже если реестр почему-то пуст
	for _, object in ipairs(Workspace:GetChildren()) do
		if object.Name == WS_FOLDER then
			pcall(function()
				object:Destroy()
			end)
		end
	end
	for _, object in ipairs(playerGui:GetChildren()) do
		if object.Name == OVERLAY_GUI then
			pcall(function()
				object:Destroy()
			end)
		end
	end
	for _, object in ipairs(playerGui:GetDescendants()) do
		if object.Name == CAP_NAME or object.Name == FROST_NAME or string.sub(object.Name, 1, #OVERLAY_PREFIX) == OVERLAY_PREFIX then
			pcall(function()
				object:Destroy()
			end)
		end
	end
	for _, instance in ipairs(CollectionService:GetTagged(TAG)) do
		pcall(function()
			instance:Destroy()
		end)
	end

	log("уборка завершена — игра в исходном виде")
end

-- Выметаем следы предыдущего запуска (Studio Stop, удалённый скрипт и т.п.)
local function sweepLeftovers()
	for _, object in ipairs(Workspace:GetChildren()) do
		if object.Name == WS_FOLDER then
			pcall(function()
				object:Destroy()
			end)
		end
	end
	for _, object in ipairs(playerGui:GetChildren()) do
		if object.Name == OVERLAY_GUI then
			pcall(function()
				object:Destroy()
			end)
		end
	end
	for _, instance in ipairs(CollectionService:GetTagged(TAG)) do
		pcall(function()
			instance:Destroy()
		end)
	end
	for _, object in ipairs(playerGui:GetDescendants()) do
		if object.Name == CAP_NAME or object.Name == FROST_NAME or string.sub(object.Name, 1, #OVERLAY_PREFIX) == OVERLAY_PREFIX then
			pcall(function()
				object:Destroy()
			end)
		end
	end
end

-- ══════════════════════════════════════════════════════════════════════════
--  ВСПОМОГАТЕЛЬНОЕ ДЛЯ UI
-- ══════════════════════════════════════════════════════════════════════════
local function newCorner(parent, radius)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius or 8)
	corner.Parent = parent
	return corner
end

local function newGradient(parent, from, to, rotation, transparency)
	local gradient = Instance.new("UIGradient")
	gradient.Rotation = rotation or 90
	gradient.Color = ColorSequence.new(from, to)
	if transparency then
		gradient.Transparency = transparency
	end
	gradient.Parent = parent
	return gradient
end

-- Координаты чужого ScreenGui. Нужны два «пробника» (0,0 и 100,0):
--   origin — экранная точка (0,0) этого слоя (учитывает IgnoreGuiInset);
--   scale  — во сколько раз слой растянут (UIScale / ResponsiveUI).
-- Тогда позиция окна в локальных координатах слоя = (AbsPos - origin) / scale.
-- Накладка живёт прямо в ScreenGui, поэтому чужие раскладки не ломаются.
local guiProbes = {}

local function probeFor(gui)
	local pair = guiProbes[gui]
	if pair and pair.a.Parent and pair.b.Parent then
		return pair
	end
	if pair then
		for _, probe in ipairs({ pair.a, pair.b }) do
			if probe.Parent then
				pcall(function()
					probe:Destroy()
				end)
			end
			tracked[probe] = nil
		end
	end

	local function make(offsetX)
		local probe = track(Instance.new("Frame"))
		probe.Name = "_WinterOriginProbe"
		probe.Size = UDim2.fromOffset(1, 1)
		probe.Position = UDim2.fromOffset(offsetX, 0)
		probe.BackgroundTransparency = 1
		probe.BorderSizePixel = 0
		probe.Active = false
		probe.ZIndex = 0
		probe.Parent = gui
		return probe
	end

	pair = { a = make(0), b = make(100) }
	guiProbes[gui] = pair
	return pair
end

local function guiMetrics(gui)
	if not gui then
		return Vector2.new(0, 0), 1
	end
	local pair = probeFor(gui)
	local origin = pair.a.AbsolutePosition
	local spread = pair.b.AbsolutePosition.X - origin.X
	local scale = 1
	if spread and spread > 1 then
		scale = spread / 100
	end
	return origin, scale
end

local function clearDeadProbes()
	for gui, pair in pairs(guiProbes) do
		local alive = gui.Parent ~= nil and pair.a.Parent ~= nil
		if not alive then
			for _, probe in ipairs({ pair.a, pair.b }) do
				if probe.Parent then
					pcall(function()
						probe:Destroy()
					end)
				end
				tracked[probe] = nil
			end
			guiProbes[gui] = nil
		end
	end
end

-- ══════════════════════════════════════════════════════════════════════════
--  1. СНЕГ С НЕБА (3D)
-- ══════════════════════════════════════════════════════════════════════════
local snowPart, snowEmitter

local function buildSnow3D()
	if not CONFIG.Enabled or not CONFIG.Snow3D.Enabled then
		return
	end
	local cfg = CONFIG.Snow3D

	local folder = track(Instance.new("Folder"))
	folder.Name = WS_FOLDER
	folder.Parent = Workspace

	local part = track(Instance.new("Part"))
	part.Name = "_WinterSnowEmitter"
	-- Размер этой невидимой плоскости = площадь, с которой сыпется снег
	part.Size = Vector3.new(math.max(4, cfg.SpawnSpread), 0.5, math.max(4, cfg.SpawnSpread))
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.CastShadow = false
	part.Transparency = 1
	part.Locked = true
	part.Massless = true
	part.Parent = folder

	local emitter = track(Instance.new("ParticleEmitter"))
	emitter.Name = "_WinterSnowParticles"
	emitter.Enabled = true
	emitter.Rate = cfg.Rate
	emitter.Lifetime = NumberRange.new(math.max(1, cfg.Lifetime * 0.7), math.max(1.5, cfg.Lifetime * 1.3))
	emitter.Speed = NumberRange.new(math.max(0.5, cfg.Speed * 0.6), math.max(1, cfg.Speed * 1.2))
	emitter.SpreadAngle = Vector2.new(18, 18)
	emitter.EmissionDirection = Enum.NormalId.Bottom
	emitter.Acceleration = Vector3.new(cfg.Wind * 0.5, -math.abs(cfg.Gravity), cfg.Wind * 0.35)
	emitter.Drag = 0.35
	emitter.Rotation = NumberRange.new(0, 360)
	emitter.RotSpeed = NumberRange.new(-24, 24)
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, cfg.SizeMin),
		NumberSequenceKeypoint.new(0.35, cfg.SizeMax),
		NumberSequenceKeypoint.new(1, cfg.SizeMin * 0.8),
	})
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.12, 0.25),
		NumberSequenceKeypoint.new(0.82, 0.3),
		NumberSequenceKeypoint.new(1, 1),
	})
	emitter.LightInfluence = 0
	emitter.Color = ColorSequence.new(cfg.Color)
	emitter.ZOffset = 0.5
	emitter.LockedToPart = false
	if cfg.Texture and cfg.Texture ~= "" then
		emitter.Texture = cfg.Texture
	end
	emitter.Parent = part

	-- начальная позиция — над камерой, чтобы снег был виден сразу
	local camera = Workspace.CurrentCamera
	if camera then
		part.CFrame = camera.CFrame * CFrame.new(0, cfg.HeightAbove, cfg.DepthAhead)
	end

	snowPart, snowEmitter = part, emitter
	log("снег 3D создан, Rate =", cfg.Rate)
end

local function updateSnow3D(dt)
	if not snowPart or not snowEmitter or not snowPart.Parent then
		return
	end
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	local cfg = CONFIG.Snow3D
	local target = camera.CFrame * CFrame.new(0, cfg.HeightAbove, cfg.DepthAhead)
	if cfg.FollowSpeed and cfg.FollowSpeed > 0 then
		local alpha = math.clamp(dt * cfg.FollowSpeed, 0, 1)
		snowPart.CFrame = snowPart.CFrame:Lerp(target, alpha)
	else
		snowPart.CFrame = target
	end
end

-- ══════════════════════════════════════════════════════════════════════════
--  2. ХОЛОДНЫЙ ОТТЕНЕК / ДЫМКА (свои эффекты, чужие не трогаем)
-- ══════════════════════════════════════════════════════════════════════════
local function buildHaze()
	if not CONFIG.Enabled or not CONFIG.Haze.Enabled then
		return
	end
	local cfg = CONFIG.Haze

	local grade = track(Instance.new("ColorCorrectionEffect"))
	grade.Name = "_WinterColorGrade"
	grade.TintColor = cfg.TintColor
	grade.Saturation = cfg.Saturation
	grade.Contrast = cfg.Contrast
	grade.Brightness = cfg.Brightness
	grade.Parent = Lighting

	if cfg.AtmosphereEnabled and not Lighting:FindFirstChildOfClass("Atmosphere") then
		local atmosphere = track(Instance.new("Atmosphere"))
		atmosphere.Name = "_WinterAtmosphere"
		atmosphere.Density = cfg.AtmosphereDensity
		atmosphere.Haze = cfg.AtmosphereHaze
		atmosphere.Color = cfg.AtmosphereColor
		atmosphere.Decay = Color3.fromRGB(112, 130, 168)
		atmosphere.Glare = 0
		atmosphere.Offset = 0.15
		atmosphere.Parent = Lighting
	end
	log("зимний оттенок включён")
end

-- ══════════════════════════════════════════════════════════════════════════
--  3. КАРТОЧКИ КЕЙСОВ — СНЕЖНЫЕ ШАПКИ
-- ══════════════════════════════════════════════════════════════════════════
local caps = {} -- [карточка] = накладка
local capFlakes = {} -- { label = ..., y = ..., speed = ..., phase = ..., area = ... }

local function hasLayout(parent)
	for _, child in ipairs(parent:GetChildren()) do
		if child:IsA("UILayout") then
			return true
		end
	end
	return false
end

local function makeSnowCapVisual(capFrame, height, width, opacity)
	-- Белая плашка-сугроб. По умолчанию ВЫКЛЮЧЕНА (CONFIG.CaseCaps.ShowSnowBar),
	-- потому что читается как белая полоса поверх карточки. Ниже — код на случай,
	-- если её захотят вернуть.
	if not CONFIG.CaseCaps.ShowSnowBar then
		return
	end
	-- основной сугроб: белая полоса с мягким низом
	local body = Instance.new("Frame")
	body.Name = "_WinterCapBody"
	body.Size = UDim2.new(1, 0, 0, height)
	body.Position = UDim2.fromOffset(0, 0)
	body.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	body.BackgroundTransparency = math.clamp(opacity, 0, 0.95)
	body.BorderSizePixel = 0
	body.ZIndex = 1
	body.Parent = capFrame
	newCorner(body, height)
	newGradient(body, Color3.fromRGB(255, 255, 255), Color3.fromRGB(214, 230, 255), 90, NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.55, 0.15),
		NumberSequenceKeypoint.new(1, 1),
	}))

	-- «капли» сугроба снизу
	local drips = math.max(0, math.floor(CONFIG.CaseCaps.Drips))
	for index = 1, drips do
		local drop = Instance.new("Frame")
		drop.Name = "_WinterCapDrip" .. index
		local w = width * (0.10 + 0.06 * ((index * 37) % 5) / 5)
		drop.Size = UDim2.fromOffset(w, height * 0.8)
		drop.Position = UDim2.fromOffset(
			width * (index / (drips + 1)) - w / 2,
			height * 0.55
		)
		drop.BackgroundColor3 = Color3.fromRGB(248, 252, 255)
		drop.BackgroundTransparency = math.clamp(opacity + 0.08, 0, 0.95)
		drop.BorderSizePixel = 0
		drop.ZIndex = 1
		drop.Parent = capFrame
		newCorner(drop, height)
	end

	-- блики льда
	if CONFIG.CaseCaps.IceGlints then
		for index = 1, 2 do
			local glint = Instance.new("Frame")
			glint.Name = "_WinterCapGlint" .. index
			glint.Size = UDim2.new(0.42, 0, 0, 2)
			glint.Position = UDim2.new(0.08 + 0.4 * (index - 1), 0, 0, height * 0.35)
			glint.Rotation = -12
			glint.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
			glint.BackgroundTransparency = 0.35
			glint.BorderSizePixel = 0
			glint.ZIndex = 2
			glint.Parent = capFrame
			newCorner(glint, 2)
		end
	end
end

local function addSnowCap(card)
	if not CAPS_ON or not card or card:FindFirstChild(CAP_NAME) then
		return
	end
	if not card:IsA("GuiObject") then
		return
	end
	local size = card.AbsoluteSize
	local minWidth, minHeight = 70, 50
	if size.X < minWidth or size.Y < minHeight then
		return -- карточка ещё скрыта/не отрисована
	end
	if hasLayout(card) then
		return -- не ломаем UIListLayout/UIGridLayout внутри карточки
	end

	local flakeCount = math.max(0, math.floor(CONFIG.CaseCaps.MiniFlakes))
	local showBar = CONFIG.CaseCaps.ShowSnowBar and true or false
	if not showBar and flakeCount == 0 then
		return -- нечего рисовать — не создаём даже пустой контейнер
	end

	local opacity = math.clamp(CONFIG.CaseCaps.Opacity, 0, 0.9)
	local capHeight = math.clamp(CONFIG.CaseCaps.Height, 6, math.floor(size.Y * 0.4))

	-- Вся накладка = карточка целиком (Active=false, клики пропускает),
	-- сверху внутри неё — сам сугроб, ниже — редкие мини-снежинки.
	local cap = track(Instance.new("Frame"))
	cap.Name = CAP_NAME
	cap.Size = UDim2.fromScale(1, 1)
	cap.Position = UDim2.fromOffset(0, 0)
	cap.BackgroundTransparency = 1
	cap.BorderSizePixel = 0
	cap.Active = false
	-- Карточка кейса: ZIndex 37; арт 38–40, название 39, бейдж скидки 43.
	-- +5 = 42: снег ложится поверх арта, но НЕ поверх бейджа и не мешает тексту.
	cap.ZIndex = math.max(card.ZIndex + 5, 2)
	cap.Parent = card

	makeSnowCapVisual(cap, capHeight, size.X, opacity)

	for index = 1, flakeCount do
		local flake = Instance.new("TextLabel")
		flake.Name = "_WinterMiniFlake" .. index
		flake.BackgroundTransparency = 1
		flake.Font = Enum.Font.GothamBold
		flake.Text = CONFIG.WindowEffects.FlakeGlyph
		flake.TextSize = math.random(8, 11)
		flake.TextColor3 = Color3.fromRGB(255, 255, 255)
		flake.TextTransparency = math.clamp(CONFIG.CaseCaps.MiniFlakeTransparency, 0, 1)
		flake.Size = UDim2.fromOffset(14, 14)
		flake.ZIndex = 2
		flake.Active = false
		flake.Parent = cap
		table.insert(capFlakes, {
			label = flake,
			y = math.random(0, math.max(1, size.Y - 20)),
			speed = CONFIG.CaseCaps.MiniFlakeSpeed * (0.6 + math.random() * 0.9),
			phase = math.random() * math.pi * 2,
			area = size.Y,
			x = math.random(4, math.max(5, math.floor(size.X - 18))),
			width = size.X,
		})
	end

	caps[card] = cap
	log("снежок на карточке", card.Name)
end

local function refreshCards()
	if not CAPS_ON then
		return
	end
	-- чистим записи об уничтоженных карточках/накладках
	for card, cap in pairs(caps) do
		if not card.Parent or not cap.Parent then
			caps[card] = nil
		elseif hasLayout(card) then
			-- внутри карточки появилась раскладка — свою накладку убираем
			pcall(function()
				cap:Destroy()
			end)
			tracked[cap] = nil
			caps[card] = nil
		end
	end

	local playerGuiRoot = playerGui
	for _, object in ipairs(playerGuiRoot:GetDescendants()) do
		local name = object.Name
		local matched = false
		for _, pattern in ipairs(CONFIG.CaseCaps.CardNamePatterns) do
			if string.match(name, pattern) then
				matched = true
				break
			end
		end
		if not matched and CONFIG.CaseCaps.IncludePreview then
			for _, previewName in ipairs(CONFIG.CaseCaps.PreviewNames) do
				if name == previewName then
					matched = true
					break
				end
			end
		end
		if matched then
			safe(addSnowCap, object)
		end
	end
end

local function updateCardFlakes(dt)
	for index = #capFlakes, 1, -1 do
		local flake = capFlakes[index]
		local label = flake.label
		if not label or not label.Parent then
			table.remove(capFlakes, index)
		else
			flake.y = flake.y + flake.speed * dt
			flake.phase = flake.phase + dt * 1.6
			local sway = math.sin(flake.phase) * 4
			if flake.y > flake.area then
				flake.y = -10
				flake.x = math.random(4, math.max(5, math.floor(flake.width - 18)))
			end
			label.Position = UDim2.fromOffset(flake.x + sway, flake.y)
		end
	end
end

-- ══════════════════════════════════════════════════════════════════════════
--  4. ОКНА — СНЕЖИНКИ + ИНЕЙ НА ШАПКАХ
-- ══════════════════════════════════════════════════════════════════════════
local overlayGui
local windowStates = {} -- [окно] = { frame=..., frost=..., flakes={...}, gui=..., header=... }

local function ensureOverlayGui()
	if overlayGui and overlayGui.Parent then
		return overlayGui
	end
	overlayGui = track(Instance.new("ScreenGui"))
	overlayGui.Name = OVERLAY_GUI
	overlayGui.ResetOnSpawn = false
	overlayGui.IgnoreGuiInset = true
	overlayGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	overlayGui.DisplayOrder = CONFIG.WindowEffects.DisplayOrder
	overlayGui.Enabled = true
	overlayGui.Parent = playerGui
	return overlayGui
end

local function looksLikeHeader(object)
	if not object:IsA("GuiObject") then
		return false
	end
	local name = string.lower(object.Name)
	if string.find(name, "header", 1, true) == nil
		and string.find(name, "topbar", 1, true) == nil
		and string.find(name, "titlebar", 1, true) == nil then
		return false
	end
	local size = object.AbsoluteSize
	if size.X < CONFIG.Frost.MinHeaderWidth or size.Y < 20 or size.Y > 150 then
		return false
	end
	return true
end

-- Видимо ли что-то на самом деле: проверяем ВСЮ цепочку предков.
-- Без этого скрытые окна (Visible = false у контейнера) рисовали иней
-- по устаревшим координатам — это и давало белую полосу поверх HUD.
local function isVisibleChain(object)
	local node = object
	while node do
		if node:IsA("ScreenGui") then
			if node.Enabled == false then
				return false
			end
		elseif node:IsA("GuiObject") then
			if node.Visible == false then
				return false
			end
		end
		node = node.Parent
	end
	return true
end

local function nameMatches(text, list)
	local lower = string.lower(tostring(text))
	for _, fragment in ipairs(list) do
		if string.find(lower, fragment, 1, true) then
			return true
		end
	end
	return false
end

local function viewportSize()
	local size = playerGui.AbsoluteSize
	if typeof(size) == "Vector2" and size.X > 0 and size.Y > 0 then
		return size
	end
	local camera = Workspace.CurrentCamera
	if camera and typeof(camera.ViewportSize) == "Vector2" and camera.ViewportSize.X > 0 then
		return camera.ViewportSize
	end
	return Vector2.new(1280, 720)
end

-- Настоящее окно (модалка), а не HUD/баннер: то, что стоит красить.
local function isModalWindow(window)
	if not window or not window:IsA("GuiObject") then
		return false
	end
	if nameMatches(window.Name, CONFIG.WindowEffects.BlacklistNames) then
		return false
	end
	local size = window.AbsoluteSize
	if size.X < 280 or size.Y < 200 then
		return false
	end
	if nameMatches(window.Name, CONFIG.WindowEffects.NameHints) then
		return true
	end
	local viewport = viewportSize()
	local fraction = math.clamp(CONFIG.WindowEffects.ModalSizeFraction, 0.2, 0.95)
	return size.X >= viewport.X * fraction and size.Y >= viewport.Y * fraction
end

local function isBigWindow(object)
	if not object:IsA("GuiObject") then
		return false
	end
	local size = object.AbsoluteSize
	return size.X >= 280 and size.Y >= 200
end

local function collectWindows()
	local found = {}
	local seenWindows = {}

	for _, gui in ipairs(playerGui:GetChildren()) do
		if gui:IsA("ScreenGui") and gui ~= overlayGui and gui.Name ~= OVERLAY_GUI and gui.Enabled then
			for _, object in ipairs(gui:GetDescendants()) do
				if looksLikeHeader(object) then
					local window = object.Parent
					if window
						and window:IsA("GuiObject")
						and isBigWindow(window)
						and isModalWindow(window)
						and isVisibleChain(window)
						and not seenWindows[window] then
						seenWindows[window] = true
						table.insert(found, {
							gui = gui,
							window = window,
							header = object,
						})
					end
				end
			end
		end
	end

	-- если окно вложено в другое окно — оставляем внутреннее (это и есть окно)
	local result = {}
	for _, candidate in ipairs(found) do
		local nested = false
		for _, other in ipairs(found) do
			if other ~= candidate and other.window ~= candidate.window then
				if candidate.window:IsDescendantOf(other.window) then
					nested = true
					break
				end
			end
		end
		if not nested then
			table.insert(result, candidate)
		end
	end
	return result
end

local function makeFrost(parent, windowSize)
	-- ВАЖНО: здесь НЕТ и не должно быть ничего шириной во всё окно.
	-- Только два небольших морозных «языка» в верхних углах — они читаются
	-- как иней на кромке и физически не могут превратиться в белую полосу
	-- поверх HUD/таймера события.
	local frost = Instance.new("Frame")
	frost.Name = FROST_NAME
	frost.Size = UDim2.fromScale(1, 1)
	frost.BackgroundTransparency = 1
	frost.BorderSizePixel = 0
	frost.Active = false
	frost.ZIndex = 3
	frost.ClipsDescendants = true
	frost.Parent = parent

	local wispWidth = math.max(40, CONFIG.Frost.CornerWidth)
	local maxWidth = math.floor(math.max(40, windowSize.X) * math.clamp(CONFIG.Frost.MaxWidthFraction, 0.05, 0.4))
	wispWidth = math.min(wispWidth, maxWidth)
	local wispHeight = math.clamp(CONFIG.Frost.CornerHeight, 6, 48)
	local opacity = math.clamp(CONFIG.Frost.Opacity, 0, 0.9)

	for side = 1, 2 do
		local wisp = Instance.new("Frame")
		wisp.Name = "_WinterFrostWisp" .. side
		wisp.Size = UDim2.fromOffset(wispWidth, wispHeight)
		wisp.AnchorPoint = Vector2.new(side == 1 and 0 or 1, 0)
		wisp.Position = UDim2.new(side == 1 and 0 or 1, 0, 0, 0)
		wisp.BackgroundColor3 = Color3.fromRGB(240, 248, 255)
		wisp.BackgroundTransparency = opacity
		wisp.BorderSizePixel = 0
		wisp.ZIndex = 3
		wisp.Active = false
		wisp.Parent = frost
		newCorner(wisp, math.max(4, math.floor(wispHeight * 0.6)))
		-- плавно растворяется к центру окна
		newGradient(wisp, Color3.fromRGB(255, 255, 255), Color3.fromRGB(214, 233, 255), side == 1 and 0 or 180, NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(0.45, 0.35),
			NumberSequenceKeypoint.new(1, 1),
		}))
	end

	return frost
end

local function createWindowState(candidate)
	local window = candidate.window
	local gui = candidate.gui
	local header = candidate.header

	local state = {
		window = window,
		gui = gui,
		header = header,
		flakes = {},
		frostHeight = 0,
	}

	local frame = track(Instance.new("Frame"))
	frame.Name = OVERLAY_PREFIX .. window.Name
	frame.BackgroundTransparency = 1
	frame.BorderSizePixel = 0
	frame.ClipsDescendants = true
	frame.Active = false
	frame.ZIndex = CONFIG.WindowEffects.OverlayZIndex
	frame.Visible = false
	frame.Parent = gui
	state.frame = frame

	if CONFIG.Frost.Enabled then
		state.frost = makeFrost(frame, window.AbsoluteSize)
	end

	-- снежинки окна
	local count = math.max(0, math.floor(CONFIG.WindowEffects.FlakesPerWindow))
	for index = 1, count do
		local flake = Instance.new("TextLabel")
		flake.Name = "_WinterFlake" .. index
		flake.BackgroundTransparency = 1
		flake.Font = Enum.Font.GothamBold
		flake.Text = CONFIG.WindowEffects.FlakeGlyph
		flake.TextSize = math.random(CONFIG.WindowEffects.FlakeSizeMin, CONFIG.WindowEffects.FlakeSizeMax)
		flake.TextColor3 = Color3.fromRGB(255, 255, 255)
		flake.TextTransparency = CONFIG.WindowEffects.FlakeTransparency
		flake.Size = UDim2.fromOffset(20, 20)
		flake.Active = false
		flake.ZIndex = 5
		flake.Parent = frame
		table.insert(state.flakes, {
			label = flake,
			x = 0.5,
			y = math.random() * 100,
			speed = math.random(CONFIG.WindowEffects.FlakeSpeedMin, CONFIG.WindowEffects.FlakeSpeedMax),
			phase = math.random() * math.pi * 2,
		})
	end

	return state
end

local function updateWindowState(state, dt)
	local window = state.window
	local frame = state.frame
	if not window or not window.Parent then
		return
	end
	local size = window.AbsoluteSize
	-- видимость по ВСЕЙ цепочке: скрытое окно не рисуем вообще
	local visible = size.X > 40 and size.Y > 40 and isVisibleChain(window)
	if not visible then
		frame.Visible = false
		return
	end

	local origin, scale = guiMetrics(state.gui)
	if scale <= 0 then
		scale = 1
	end
	local position = (window.AbsolutePosition - origin) / scale
	frame.Visible = true
	frame.Position = UDim2.fromOffset(position.X, position.Y)
	frame.Size = UDim2.fromOffset(size.X / scale, size.Y / scale)

	-- снежинки: падают в верхней части окна и появляются заново
	local area = math.max(40, size.Y * math.clamp(CONFIG.WindowEffects.SnowArea, 0.1, 1))
	for _, flake in ipairs(state.flakes) do
		local label = flake.label
		if label and label.Parent then
			flake.y = flake.y + flake.speed * dt
			flake.phase = flake.phase + dt * 1.5
			if flake.y > area then
				flake.y = -math.random(10, 60)
				flake.x = math.random(4, math.max(6, math.floor(size.X) - 22))
			end
			local sway = math.sin(flake.phase) * 6
			label.Position = UDim2.fromOffset(flake.x + sway, flake.y)
		end
	end
end

local function refreshWindows()
	if not WINDOW_EFFECTS then
		return
	end
	clearDeadProbes()
	local candidates = collectWindows()
	local active = {}

	for _, candidate in ipairs(candidates) do
		local window = candidate.window
		local state = windowStates[window]
		if state then
			state.header = candidate.header
		else
			if #active >= CONFIG.WindowEffects.MaxOverlays then
				break
			end
			local ok, created = pcall(createWindowState, candidate)
			if ok and created then
				windowStates[window] = created
				state = created
				log("окно под зимним эффектом:", window:GetFullName())
			end
		end
		if state then
			table.insert(active, window)
		end
	end

	-- убираем накладки у окон, которые больше не нужны (закрылись/удалены)
	for window, state in pairs(windowStates) do
		local keep = false
		for _, activeWindow in ipairs(active) do
			if activeWindow == window then
				keep = true
				break
			end
		end
		if not keep then
			if state.frame then
				pcall(function()
					state.frame:Destroy()
				end)
				tracked[state.frame] = nil
			end
			windowStates[window] = nil
		end
	end
end

-- ══════════════════════════════════════════════════════════════════════════
--  ЗАПУСК
-- ══════════════════════════════════════════════════════════════════════════
local started = false

local function start()
	if started or not CONFIG.Enabled or tornDown then
		return
	end
	started = true

	sweepLeftovers()
	safe(buildSnow3D)
	safe(buildHaze)

	if WINDOW_EFFECTS then
		safe(ensureOverlayGui)
		safe(refreshWindows)
	end

	-- Новые окна/карточки появляются динамически — ловим их.
	-- Один общий «отложенный пересбор», иначе открытие инвентаря
	-- (сотни новых объектов за кадр) вызвало бы просадку FPS.
	local refreshQueued = false
	local function queueRefresh()
		if refreshQueued or tornDown then
			return
		end
		refreshQueued = true
		task.defer(function()
			refreshQueued = false
			if tornDown then
				return
			end
			if WINDOW_EFFECTS then
				safe(refreshWindows)
			end
			if CAPS_ON then
				safe(refreshCards)
			end
		end)
	end

	connect(playerGui.DescendantAdded, function(instance)
		if not instance or tornDown then
			return
		end
		local name = instance.Name
		if CAPS_ON then
			for _, pattern in ipairs(CONFIG.CaseCaps.CardNamePatterns) do
				if string.match(name, pattern) then
					safe(addSnowCap, instance) -- дешево и точечно
					return
				end
			end
			for _, previewName in ipairs(CONFIG.CaseCaps.PreviewNames) do
				if name == previewName then
					safe(addSnowCap, instance)
					return
				end
			end
		end
		queueRefresh()
	end)

	if CAPS_ON then
		safe(refreshCards)
	end

	-- главный цикл
	local uiAccumulator = 0
	local sweepAccumulator = 0
	local snowSettingOn = (player:GetAttribute("Setting_SnowEnabled") ~= false)
	local function applySnowSetting()
		snowSettingOn = (player:GetAttribute("Setting_SnowEnabled") ~= false)
		if snowEmitter and snowEmitter.Parent then
			snowEmitter.Enabled = snowSettingOn
		end
		if overlayGui and overlayGui.Parent then
			overlayGui.Enabled = snowSettingOn
		end
	end
	applySnowSetting()
	connect(player:GetAttributeChangedSignal("Setting_SnowEnabled"), applySnowSetting)

	connect(RunService.Heartbeat, function(dt)
		if tornDown or not snowSettingOn then
			return
		end
		safe(updateSnow3D, dt)

		uiAccumulator = uiAccumulator + dt
		if uiAccumulator >= 1 / 30 then
			local step = uiAccumulator
			uiAccumulator = 0
			if WINDOW_EFFECTS then
				for _, state in pairs(windowStates) do
					safe(updateWindowState, state, step)
				end
			end
			if CAPS_ON then
				safe(updateCardFlakes, step)
			end
		end

		sweepAccumulator = sweepAccumulator + dt
		if sweepAccumulator >= math.max(0.5, CONFIG.SweepInterval) then
			sweepAccumulator = 0
			if WINDOW_EFFECTS then
				safe(refreshWindows)
			end
			if CAPS_ON then
				safe(refreshCards)
			end
		end
	end)

	log("зимняя адаптация запущена")
end

-- ══════════════════════════════════════════════════════════════════════════
--  АВТО-УБОРКА ПРИ ОТКЛЮЧЕНИИ / УДАЛЕНИИ
-- ══════════════════════════════════════════════════════════════════════════
pcall(function()
	script.Destroying:Connect(function()
		destroyAll()
	end)
end)

pcall(function()
	script.AncestryChanged:Connect(function(_, parent)
		if not parent then
			destroyAll()
		end
	end)
end)

pcall(function()
	script:GetPropertyChangedSignal("Disabled"):Connect(function()
		if script.Disabled then
			destroyAll()
		end
	end)
end)

safe(start)
