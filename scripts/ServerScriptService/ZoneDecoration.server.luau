--[[
	ZoneDecoration.lua  («ZoneDecoration_ColumnsOnly.server.lua»)
	Тип: Script (сервер)
	Где лежит: ServerScriptService
	Назначение: декорации арены — КОЛОННЫ на границах 7 зон + ГИРЛЯНДЫ между ними.
	Папка Workspace.GeneratedZoneDecorations пересоздаётся при каждом старте.

	ГИРЛЯНДЫ:
	· Провис по параболе — как у настоящей гирлянды, а не прямая палка.
	· Лампочки стоят РАВНОМЕРНО по длине дуги (не по X), поэтому не сбиваются в кучу.
	· Цвета: тёплое золото + акцент зоны, в шахматном порядке.
	· По центру каждой арки — крупный «подвесок» в цвете акцента.
	· Точечные источники света — только на каждой 5-й лампочке (экономия).
	· Мигание вынесено на клиент (ZoneGarlandTwinkle) — сервер ничего не рассылает.

	Геометрия колонны: база 6×1.4×6 + ствол 3.6×20×3.6 + вставка 0.18×14×3.7 +
	капитель 5.2×1.4×5.2 + трим 4.8×0.22×4.8. Низ на TILE_TOP_Y = 300.2.
]]

local Workspace = game:GetService("Workspace")

local FOLDER_NAME = "GeneratedZoneDecorations"
local old = Workspace:FindFirstChild(FOLDER_NAME)
if old then old:Destroy() end

local folder = Instance.new("Folder")
folder.Name = FOLDER_NAME
folder.Parent = Workspace

local TILE_TOP_Y = 300.2
local TILE_Z = 4

-- ══════════════════════════════════════════════════════════════════
--  НАСТРОЙКИ ГИРЛЯНД — крутить здесь
-- ══════════════════════════════════════════════════════════════════
local GARLAND_ENABLED = true   -- false → только колонны, как раньше
local SIDE_RUNS       = true   -- true  → ещё и продольные гирлянды вдоль арены
--        (colонна → колонна по X, две линии)

-- ── РАДУЖНАЯ ПАЛИТРА: лампочки идут строго по порядку ─────────
-- Порядок: красный → оранжевый → жёлтый → зелёный → голубой → синий → фиолетовый
-- и снова по кругу. Счёт идёт НЕПРЕРЫВНО через все гирлянды арены,
-- поэтому вдоль дорожки цвет плавно «переливается» от зоны к зоне.
local PARTY = {
	Color3.fromRGB(255,  72,  72),  -- 1 красный
	Color3.fromRGB(255, 138,  58),  -- 2 оранжевый
	Color3.fromRGB(255, 214,  78),  -- 3 жёлтый
	Color3.fromRGB(118, 236, 118),  -- 4 зелёный
	Color3.fromRGB( 86, 228, 255),  -- 5 голубой
	Color3.fromRGB(108, 148, 255),  -- 6 синий
	Color3.fromRGB(204, 122, 255),  -- 7 фиолетовый
}

local WIRE_COLOR = Color3.fromRGB(34, 36, 44)     -- тёмный провод

local G = {
	-- ВЫШЕ: мачты поверх капителей + меньше провис.
	-- Было: крепление 321.3, провис 10 → низ 311.3
	-- Стало: крепление 325.8, провис 8  → низ 317.8 (+6.5 стада)
	MastHeight  = 2.6,               -- надставка-штырь над колонной
	MastRadius  = 0.22,
	AnchorY     = TILE_TOP_Y + 23.01 + 2.6, -- верх штыря = 325.81
	SagArch     = 8.0,               -- провис арки над дорожкой, стадов
	SagRun      = 7.0,               -- провис продольной гирлянды
	Segments    = 26,                -- сегментов провода на одну гирлянду
	WireThick   = 0.13,
	BulbSize    = 0.62,
	PendantSize = 1.05,
	SpacingArch = 4.6,               -- шаг лампочек по дуге, стадов
	SpacingRun  = 6.2,
	LightEvery  = 5,                 -- PointLight на каждой N-й лампочке
	EndPad      = 0.04,              -- не лепим лампочку вплотную к колонне
}

-- Счётчик цвета: продолжается через ВСЕ гирлянды, поэтому радуга идёт по порядку.
local colorCursor = 0

local zones = {
	{x = -2,   main = Color3.fromRGB(55, 190, 255),  accent = Color3.fromRGB(245, 210, 95),  dark = Color3.fromRGB(32, 53, 75)},
	{x = -101, main = Color3.fromRGB(65, 170, 90),   accent = Color3.fromRGB(190, 235, 125), dark = Color3.fromRGB(42, 88, 55)},
	{x = -201, main = Color3.fromRGB(100, 210, 255), accent = Color3.fromRGB(220, 250, 255), dark = Color3.fromRGB(55, 110, 150)},
	{x = -301, main = Color3.fromRGB(220, 155, 75),  accent = Color3.fromRGB(255, 220, 135), dark = Color3.fromRGB(125, 83, 45)},
	{x = -400, main = Color3.fromRGB(235, 75, 35),   accent = Color3.fromRGB(255, 190, 55),  dark = Color3.fromRGB(105, 35, 25)},
	{x = -500, main = Color3.fromRGB(95, 95, 235),   accent = Color3.fromRGB(90, 225, 255),  dark = Color3.fromRGB(35, 35, 100)},
	{x = -599, main = Color3.fromRGB(165, 80, 235),  accent = Color3.fromRGB(255, 125, 220), dark = Color3.fromRGB(65, 30, 105)},
}

-- ── счётчики для отчёта ─────────────────────────────────────────
local statBulbs, statWire, statLights, statGarlands = 0, 0, 0, 0

local function solidPart(name, size, position, color, material)
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.Position = position
	p.Anchored = true
	p.CanCollide = true
	p.CanTouch = true
	p.CanQuery = true
	p.CastShadow = true
	p.Color = color
	p.Material = material or Enum.Material.Slate
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = folder
	return p
end

-- ── служебная деталь: не мешает ходить и не ловит лучи ──────────
local function decoPart(name, material, color)
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = false
	p.CastShadow = false
	p.Material = material
	p.Color = color
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = folder
	return p
end

-- Точка на дуге: линейная интерполяция + параболический провис вниз.
local function curvePoint(a, b, t, sag)
	local p = a:Lerp(b, t)
	local dip = sag * (1 - (2 * t - 1) ^ 2) -- 0 на концах, максимум в середине
	return Vector3.new(p.X, p.Y - dip, p.Z)
end

-- ══════════════════════════════════════════════════════════════════
--  ГИРЛЯНДА между двумя точками
-- ══════════════════════════════════════════════════════════════════
local function buildGarland(a, b, sag, accent, spacing, withPendant, phaseOffset)
	if not GARLAND_ENABLED then return end

	-- 1. Точки дуги
	local pts = {}
	for i = 0, G.Segments do
		pts[i + 1] = curvePoint(a, b, i / G.Segments, sag)
	end

	-- 2. Провод — сегментами по дуге
	for i = 1, G.Segments do
		local p1, p2 = pts[i], pts[i + 1]
		local dir = p2 - p1
		local len = dir.Magnitude
		if len > 1e-4 then
			local seg = decoPart("GarlandWire", Enum.Material.Metal, WIRE_COLOR)
			seg.Size = Vector3.new(len + 0.02, G.WireThick, G.WireThick)
			seg.CFrame = CFrame.lookAt((p1 + p2) / 2, p2) * CFrame.Angles(0, math.pi / 2, 0)
			statWire = statWire + 1
		end
	end

	-- 3. Длины дуги — чтобы лампочки легли РАВНОМЕРНО
	local cum = { 0 }
	local total = 0
	for i = 2, #pts do
		total = total + (pts[i] - pts[i - 1]).Magnitude
		cum[i] = total
	end

	local function pointAt(d)
		for i = 2, #pts do
			if cum[i] >= d then
				local segLen = cum[i] - cum[i - 1]
				local alpha = (segLen > 1e-4) and ((d - cum[i - 1]) / segLen) or 0
				return pts[i - 1]:Lerp(pts[i], alpha)
			end
		end
		return pts[#pts]
	end

	-- 4. Крепление — маленький тёмный узел у каждой колонны
	for _, anchor in ipairs({ a, b }) do
		local knot = decoPart("GarlandKnot", Enum.Material.Metal, Color3.fromRGB(58, 60, 72))
		knot.Shape = Enum.PartType.Ball
		knot.Size = Vector3.new(0.52, 0.52, 0.52)
		knot.Position = anchor
	end

	-- 5. Лампочки
	local count = math.max(3, math.floor(total / spacing))
	local startD = total * G.EndPad
	local usable = total * (1 - G.EndPad * 2)
	local centerD = total / 2
	local step = usable / (count - 1)

	local function makeBulb(pos, color, size, phase, isPendant)
		-- радуга строго по порядку, сквозная по ВСЕЙ арене.
		-- Подвесок тоже идёт в общей очереди, иначе на арке появлялся бы
		-- один «чужой» цвет и порядок радуги рвался.
		color = PARTY[(colorCursor % #PARTY) + 1]
		colorCursor = colorCursor + 1
		local bulb = decoPart("GarlandBulb", Enum.Material.Neon, color)
		bulb.Shape = Enum.PartType.Ball
		bulb.Size = Vector3.new(size, size, size)
		bulb.Position = pos - Vector3.new(0, size * 0.42, 0) -- висит под проводом
		bulb:SetAttribute("GarlandPhase", phase)
		if isPendant then
			bulb:SetAttribute("GarlandKind", "pendant")
		end
		statBulbs = statBulbs + 1
		return bulb
	end

	for i = 0, count - 1 do
		local d = startD + step * i
		local nearCenter = math.abs(d - centerD) < step * 0.9
		if not (withPendant and nearCenter) then
			local pos = pointAt(d)
			-- цвет назначит makeBulb — по порядку радуги
			local bulb = makeBulb(pos, accent, G.BulbSize, i * 0.62 + phaseOffset, false)

			if i % G.LightEvery == 0 then
				local lt = Instance.new("PointLight")
				lt.Color = bulb.Color -- берём цвет у самой лампочки, а не из области видимости
				lt.Range = 11
				lt.Brightness = 1.0
				lt.Shadows = false
				lt.Parent = bulb
				statLights = statLights + 1
			end
		end
	end

	-- 6. Подвесок по центру — фокусная точка арки
	if withPendant then
		local pos = pointAt(centerD)
		local pend = makeBulb(pos, accent, G.PendantSize, math.pi, true)
		local lt = Instance.new("PointLight")
		lt.Color = accent
		lt.Range = 16
		lt.Brightness = 1.6
		lt.Shadows = false
		lt.Parent = pend
		statLights = statLights + 1
	end

	statGarlands = statGarlands + 1
end

-- ══════════════════════════════════════════════════════════════════
--  КОЛОННЫ + АРКА
-- ══════════════════════════════════════════════════════════════════
local function makeGate(leftZone, rightZone, x, gateIndex)
	local zPositions = { TILE_Z - 45, TILE_Z + 45 }
	local main = rightZone.main
	local accent = rightZone.accent
	local dark = rightZone.dark

	for _, z in ipairs(zPositions) do
		-- Основание колонны
		solidPart("Column Base", Vector3.new(6, 1.4, 6),
			Vector3.new(x, TILE_TOP_Y + 0.7, z), dark, Enum.Material.Metal)

		-- Основной ствол: достаточно узкий, но высокий и физически твёрдый
		solidPart("Column Shaft", Vector3.new(3.6, 20, 3.6),
			Vector3.new(x, TILE_TOP_Y + 11.4, z), main, Enum.Material.Slate)

		-- Узкая вертикальная вставка на лицевой стороне
		solidPart("Column Accent", Vector3.new(0.18, 14, 3.7),
			Vector3.new(x + 1.9, TILE_TOP_Y + 11.4, z), accent, Enum.Material.Metal)

		-- Верхняя капитель колонны (без перемычки между колоннами)
		solidPart("Column Capital", Vector3.new(5.2, 1.4, 5.2),
			Vector3.new(x, TILE_TOP_Y + 22.1, z), dark, Enum.Material.Metal)
		solidPart("Column Capital Trim", Vector3.new(4.8, 0.22, 4.8),
			Vector3.new(x, TILE_TOP_Y + 22.9, z), accent, Enum.Material.Metal)

		-- ШТЫРЬ под гирлянду: поднимает крепление выше капители,
		-- чтобы провод шёл по воздуху и не резал обзор на уровне глаз.
		local mast = decoPart("GarlandMast", Enum.Material.Metal, Color3.fromRGB(70, 76, 92))
		mast.Size = Vector3.new(G.MastRadius * 2, G.MastHeight, G.MastRadius * 2)
		mast.Position = Vector3.new(x, TILE_TOP_Y + 23.01 + G.MastHeight / 2, z)

		-- Шарик-навершие, чтобы штырь не выглядел обрубком
		local tip = decoPart("GarlandMastTip", Enum.Material.Neon,
			PARTY[(gateIndex % #PARTY) + 1])
		tip.Shape = Enum.PartType.Ball
		tip.Size = Vector3.new(0.5, 0.5, 0.5)
		tip.Position = Vector3.new(x, TILE_TOP_Y + 23.01 + G.MastHeight, z)
	end

	-- Гирлянда-арка: от внутренней грани одной колонны до внутренней грани другой.
	-- 1.9 с каждой стороны — чтобы провод не входил внутрь ствола.
	local zA, zB = zPositions[1] + 1.9, zPositions[2] - 1.9
	buildGarland(
		Vector3.new(x, G.AnchorY, zA),
		Vector3.new(x, G.AnchorY, zB),
		G.SagArch, accent, G.SpacingArch, true, gateIndex * 0.9
	)
end

-- ══════════════════════════════════════════════════════════════════
--  СБОРКА
-- ══════════════════════════════════════════════════════════════════
local gateX = {}
for i = 1, #zones - 1 do
	gateX[i] = (zones[i].x + zones[i + 1].x) / 2
end

for i = 1, #zones - 1 do
	makeGate(zones[i], zones[i + 1], gateX[i], i)
end

-- Продольные гирлянды: соединяют соседние ворота вдоль обеих сторон арены.
if SIDE_RUNS and GARLAND_ENABLED then
	for i = 1, #gateX - 1 do
		local accent = zones[i + 1].accent
		local phase = 20 + i * 1.7
		for _, z in ipairs({ TILE_Z - 45, TILE_Z + 45 }) do
			-- концы продольных — на соседних штырях, чуть внутрь по X
			buildGarland(
				Vector3.new(gateX[i] + G.MastRadius, G.AnchorY - 0.15, z),
				Vector3.new(gateX[i + 1] - G.MastRadius, G.AnchorY - 0.15, z),
				G.SagRun, accent, G.SpacingRun, false, phase
			)
		end
	end
end

print(("[ZoneDecoration] Колонн: %d | гирлянд: %d | лампочек: %d | источников света: %d | сегментов провода: %d")
	:format((#zones - 1) * 2, statGarlands, statBulbs, statLights, statWire))
