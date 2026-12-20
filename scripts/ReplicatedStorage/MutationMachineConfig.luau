-- @AI-SCRIPT path=ReplicatedStorage/MutationMachineConfig class=ModuleScript
--[[
	MutationMachineConfig.lua
	Тип: ModuleScript
	Где лежит: ReplicatedStorage > MutationMachineConfig

	════════════════════════════════════════════════════════════════════════
	«МУТАЦИОННАЯ МАШИНА» — конфиг (все цифры и цвета здесь)
	════════════════════════════════════════════════════════════════════════
	6 мутаций, каждая со своим порогом перерождения (максимум — 15),
	своим шансом, множителем цены и фирменным цветом/градиентом.

	Шанс выпадения считается ТОЛЬКО на сервере (MutationMachineServer):
	1 / Chance за один ролл выбранной мутации. Игрок выбирает, за какую
	мутацию крутить, поэтому «шанс» — это шанс конкретной карточки.

	Пороги перерождений: 2 → 4 → 7 → 10 → 13 → 15 (шестая открывается
	ровно на 15-м перерождении, выше не уходим).
]]

local MutationMachineConfig = {}

MutationMachineConfig.Version = "mutation-machine-1.0"
MutationMachineConfig.ModelName = "MutationModel"   -- имя модели в Workspace
MutationMachineConfig.ModelAssetId = 2864435336      -- ID модели (InsertService, если её нет)

-- Правила машины
MutationMachineConfig.Rules = {
	MinSlots = 1,             -- в слоты можно положить от 1 до 3 скинов
	MaxSlots = 3,
	RollFeePercent = 0.01,    -- стоимость прокрута: 1% от суммы цен скинов в слотах
	RollFeeMinimum = 5,       -- но не меньше 5$ (порог > 0: копеечные скины не дают бесплатный ролл)
	RollFeeTierStep = 0.05,   -- каждый следующий тир мутации дешевле на 5% (1.00 / 0.95 / 0.90 …)
	RollFeeTierFloor = 0.50,  -- но не дешевле 50% от базовой стоимости прокрута
	OnFailure = "ReturnItems",-- "ReturnItems" — скины вернутся, "ConsumeItems" — сгорят
	RollCooldown = 1.2,       -- антиспам между роллами, сек
	RollDuration = 3.0,       -- [BATCH46] длительность прокрута: ≈3 секунды
	AutorollSeconds = 3,      -- [BATCH46] один цикл прокрута на сервере: ≈3 секунды
	AutoSpinDelay = 0.9,      -- [BATCH44] пауза между циклами автопрокрута, сек
	AutorollNoReels = true,   -- рулеток нет: клиент показывает только прогресс
	-- [BATCH46] скин, получивший мутацию, ОСТАЁТСЯ в своём слоте и ждёт
	-- ручного забора (клик по слоту / кнопка «ЗАБРАТЬ»). В повторных
	-- прокрутах он не участвует и денег за него не списывают.
	HoldMutatedSlots = true,
	MaxRollsPerMinute = 30,   -- жёсткий предохранитель на игрока
	PromptText = "Настроить мутации", -- текст подсказки (нужен только при Open.ByPrompt = true)
}

-- ══════════════════════════════════════════════════════════════════════════
--  ШЕСТЬ МУТАЦИЙ
--  Chance      — «1 / Chance» шанс за ролл
--  Rebirth     — минимальное перерождение для доступа (максимум 15)
--  Multiplier  — во сколько раз дороже становится скин
--  Color/Color2 — фирменный градиент
--  Glow        — цвет свечения/частиц в мире
-- ══════════════════════════════════════════════════════════════════════════
MutationMachineConfig.Mutations = {
	{
		Id = "ChromeShift",
		Name = "Хромовый сдвиг",
		Chance = 10,
		ChanceText = "1 / 10",
		Rebirth = 2,
		Multiplier = 2,
		Color = Color3.fromRGB(214, 236, 255),
		Color2 = Color3.fromRGB(108, 150, 200),
		Glow = Color3.fromRGB(190, 226, 255),
		Icon = "⚙",
		Tagline = "Зеркальная сталь",
	},
	{
		Id = "CryoRift",
		Name = "Крио-разлом",
		Chance = 100,
		ChanceText = "1 / 100",
		Rebirth = 4,
		Multiplier = 3,
		Color = Color3.fromRGB(96, 224, 255),
		Color2 = Color3.fromRGB(26, 104, 255),
		Glow = Color3.fromRGB(120, 230, 255),
		Icon = "❄",
		Tagline = "Абсолютный ноль",
	},
	{
		Id = "PlasmaResonance",
		Name = "Плазменный резонанс",
		Chance = 1000,
		ChanceText = "1 / 1 000",
		Rebirth = 7,
		Multiplier = 4,
		Color = Color3.fromRGB(200, 92, 255),
		Color2 = Color3.fromRGB(255, 56, 196),
		Glow = Color3.fromRGB(214, 120, 255),
		Icon = "⚡",
		Tagline = "Четвёртое состояние",
	},
	{
		Id = "Singularity",
		Name = "Сингулярность",
		Chance = 10000,
		ChanceText = "1 / 10 000",
		Rebirth = 10,
		Multiplier = 5,
		Color = Color3.fromRGB(255, 176, 48),
		Color2 = Color3.fromRGB(124, 40, 214),
		Glow = Color3.fromRGB(255, 150, 70),
		Icon = "🌌",
		Tagline = "Горизонт событий",
	},
	{
		Id = "AstralFracture",
		Name = "Астральный излом",
		Chance = 15000,
		ChanceText = "1 / 15 000",
		Rebirth = 13,
		Multiplier = 6,
		Color = Color3.fromRGB(120, 255, 196),
		Color2 = Color3.fromRGB(0, 168, 152),
		Glow = Color3.fromRGB(120, 255, 210),
		Icon = "✦",
		Tagline = "Трещина между слоями",
	},
	{
		Id = "NullMatter",
		Name = "Нуль-материя",
		Chance = 20000,
		ChanceText = "1 / 20 000",
		Rebirth = 15,
		Multiplier = 7,
		Color = Color3.fromRGB(232, 255, 60),
		Color2 = Color3.fromRGB(0, 226, 140),
		Glow = Color3.fromRGB(210, 255, 80),
		Icon = "◈",
		Tagline = "Материя с обратным знаком",
	},
}

-- Максимальный порог перерождения (жёсткое требование: не выше 15)
MutationMachineConfig.MaxRebirthThreshold = 15

-- ══════════════════════════════════════════════════════════════════════════
--  UI-тема (единый стиль игры: тёмная основа, скругления, обводки)
-- ══════════════════════════════════════════════════════════════════════════
MutationMachineConfig.Theme = {
	Bg = Color3.fromRGB(13, 16, 24),
	BgCard = Color3.fromRGB(22, 27, 38),
	BgCard2 = Color3.fromRGB(30, 36, 50),
	BgInput = Color3.fromRGB(17, 21, 30),
	Border = Color3.fromRGB(48, 58, 82),
	Text = Color3.fromRGB(232, 240, 255),
	TextDim = Color3.fromRGB(150, 164, 190),
	Success = Color3.fromRGB(104, 240, 168),
	Fail = Color3.fromRGB(255, 96, 112),
	HighlightFillTransparency = 0.88,   -- у Highlight НЕТ Transparency — только эти два
	HighlightOutlineTransparency = 0.25,
	DisplayOrder = 62,          -- выше HUD/меню, но ниже алертов (80)
	BackdropTransparency = 0.45,-- HUD просвечивает позади окна
}

-- ══════════════════════════════════════════════════════════════════════════
--  ЭФФЕКТЫ ВОКРУГ МОДЕЛИ (по умолчанию ВЫКЛЮЧЕНЫ)
--  Раньше машина светилась как гирлянда: неоновая обводка Highlight,
--  PointLight («фонарик» вокруг корпуса) и ParticleEmitter (искры/шарик,
--  поднимавшийся над машиной). Теперь всё это выключено — MutationModel
--  выглядит спокойно и естественно на карте.
--  Нужен прежний эффект — поставь Enabled = true и включи нужные пункты:
--  сервер сам создаст объекты, а при Enabled = false — удалит их.
-- ══════════════════════════════════════════════════════════════════════════
MutationMachineConfig.WorldEffects = {
	Enabled = false,       -- главный выключатель всех эффектов вокруг модели
	Highlight = false,     -- неоновая обводка модели (Highlight)
	Light = false,         -- PointLight — яркий ореол вокруг корпуса
	Particles = false,     -- ParticleEmitter — искры/«шарик» над машиной
	Label = false,         -- подпись «МУТАЦИОННАЯ МАШИНА» над моделью (BillboardGui)
	LightBrightness = 1.4, -- яркость, если Light включён
	LightRange = 13,
	ParticleRate = 14,
	AnchorName = "_MutationMachineAnchor", -- невидимая точка (нужна только если включён E/клик)
}

-- ══════════════════════════════════════════════════════════════════════════
--  КАК ОТКРЫВАЕТСЯ ОКНО
--  Единственный триггер — ВХОД В КРУГ/ЗОНУ на земле вокруг MutationModel.
--  Подсказка [E] (ProximityPrompt) и клик по машине выключены: сервер при
--  старте удаляет все ProximityPrompt у модели — и наши, и пришедшие с самой
--  моделью, — поэтому «[E]» больше не появляется.
--  Нужен клик/подсказка обратно — поставь true (не рекомендуется: окно
--  должно открываться только входом в круг).
-- ══════════════════════════════════════════════════════════════════════════
MutationMachineConfig.Open = {
	ByZone = true,         -- вход в круг на земле (главный и единственный способ)
	ByPrompt = false,      -- ProximityPrompt [E] — ВЫКЛЮЧЕНО
	ByClick = false,       -- клик мышью по машине — ВЫКЛЮЧЕНО
}

-- ══════════════════════════════════════════════════════════════════════════
--  ВСПОМОГАТЕЛЬНЫЕ ФУНКЦИИ (одинаковы на клиенте и сервере)
-- ══════════════════════════════════════════════════════════════════════════
local byId = {}
local byName = {}
for _, mutation in ipairs(MutationMachineConfig.Mutations) do
	byId[mutation.Id] = mutation
	local name = tostring(mutation.Name or "")
	if name ~= "" then
		byName[name] = mutation
		byName[string.lower(name)] = mutation
	end
end

function MutationMachineConfig.GetById(mutationId)
	return byId[tostring(mutationId or "")]
end

-- [BATCH52] Проверка принадлежности мутации самой Мутационной машине.
-- Только мутации из MutationMachineConfig.Mutations считаются «своими»;
-- кейсовые («Святая» / Holy, Тёмная / Dark, Светлая / Light, Импульсивная /
-- Impulsive, Радужная / Rainbow, Неопознанная / Unknown и любые чужие) — нет.
function MutationMachineConfig.IsMachineMutation(mutationId)
	local id = tostring(mutationId or "")
	if id == "" or id == "None" then
		return false
	end
	return byId[id] ~= nil
end

-- [BATCH52] Классификация мутации на скине (единая для клиента и сервера):
--   "none"    — чистый скин без мутации (разрешён в машине)
--   "machine" — мутация из списка самой машины Config.Mutations (разрешён)
--   "foreign" — чужая / кейсовая мутация (например «Святая» / Holy) — ЗАПРЕЩЁН
function MutationMachineConfig.ClassifyItemMutation(item)
	if typeof(item) ~= "table" then
		return "none"
	end
	local mutationId = tostring(item.MutationId or "None")
	if mutationId ~= "" and mutationId ~= "None" then
		return byId[mutationId] ~= nil and "machine" or "foreign"
	end
	-- подстраховка: если MutationId пуст/"None", но заполнено название или множитель > 1
	local rawName = tostring(item.MutationName or "")
	local trimmed = rawName:gsub("^%s+", ""):gsub("%s+$", "")
	local lowered = string.lower(trimmed)
	local hasName = lowered ~= "" and lowered ~= "none" and trimmed ~= "Без мутации" and lowered ~= "без мутации"
	if hasName then
		return (byName[trimmed] ~= nil or byName[lowered] ~= nil) and "machine" or "foreign"
	end
	local multiplier = tonumber(item.MutationMultiplier) or 1
	if multiplier > 1.0001 then
		return "foreign"
	end
	return "none"
end

-- [BATCH52] Можно ли положить скин в слоты Мутационной машины:
-- допускаются только скины без мутации либо с мутацией самой машины.
function MutationMachineConfig.IsItemAllowedInMachine(item)
	if typeof(item) ~= "table" then
		return false
	end
	local kind = MutationMachineConfig.ClassifyItemMutation(item)
	return kind == "none" or kind == "machine"
end

function MutationMachineConfig.IsUnlocked(mutation, rebirths)
	if not mutation then
		return false
	end
	local count = math.max(0, math.floor(tonumber(rebirths) or 0))
	return count >= math.floor(tonumber(mutation.Rebirth) or 0)
end

function MutationMachineConfig.GetUnlocked(rebirths)
	local unlocked = {}
	for _, mutation in ipairs(MutationMachineConfig.Mutations) do
		if MutationMachineConfig.IsUnlocked(mutation, rebirths) then
			unlocked[#unlocked + 1] = mutation.Id
		end
	end
	return unlocked
end

-- Проверка ролла: 1 / Chance. Вынесено сюда, чтобы клиент и сервер
-- считали одинаково (сервер вызывает только её).
function MutationMachineConfig.RollSuccess(mutation, randomValue)
	if not mutation then
		return false
	end
	local chance = math.max(1, math.floor(tonumber(mutation.Chance) or 1))
	local roll = tonumber(randomValue) or math.random()
	return roll * chance < 1
end

-- ══════════════════════════════════════════════════════════════════════════
--  ЗОНА ВХОДА (круг на земле) — те же параметры, что у копилки и апгрейдера
-- ══════════════════════════════════════════════════════════════════════════
MutationMachineConfig.Zone = {
	Enabled = true,
	SegmentCount = 64,          -- как у копилки/апгрейдера: 64 тонких сегмента
	SegmentSize = Vector3.new(0.16, 0.065, 0.16), -- длина считается по радиусу
	SegmentLift = 0.09,         -- подъём над полом, чтобы не тонул в снегу/текстуре
	SegmentTransparency = 0.08, -- как у копилки (0.08)
	RadiusMin = 8,              -- компактный круг: от 8…
	RadiusMax = 22,             -- …до 22 studs (было 16…60 — из-за этого круг был гигантским)
	RadiusPad = 3,              -- запас от габарита самой крупной детали модели
	FixedRadius = nil,          -- если задать число — круг ровно такого радиуса всегда
	AnchorDriftMax = 8,         -- серверный центр принимается, только если он рядом с моделью
	AnchorName = nil,           -- имя детали-основания машины (если знаешь — самый точный вариант)
	CenterOffset = Vector2.new(0, 0), -- сдвиг центра круга по X/Z, studs (если нужно подвинуть)
	FlatPartPenalty = 0.05,     -- широкая плоская плита (снежная площадка) не должна быть якорем
	RefreshInterval = 1,        -- перестройка контура, сек
	Hysteresis = 0.5,           -- запас внутрь, чтобы не дребезжало на границе
	VerticalMin = -2,           -- по высоте: как у копилки
	VerticalMax = 10,
	MaxFloorStep = 8,           -- максимальный перепад пола между соседними сегментами
	MinFloorNormalY = 0.45,     -- пол считается полом только если не круче 63°
	ReenterCooldown = 0.6,      -- пауза после выхода из круга
	CloseOnLeave = true,        -- выходить из круга = закрывать окно (как у копилки)
}

-- Радиус круга по габариту ЯКОРНОЙ детали модели (не всей модели:
-- крупная деталь-основание раздувала круг до 60 studs и он уезжал на поляну).
function MutationMachineConfig.GetZoneRadius(size)
	local zone = MutationMachineConfig.Zone
	local width = math.max(0, tonumber(size and size.X) or 0)
	local depth = math.max(0, tonumber(size and size.Z) or 0)
	local diagonal = math.sqrt(width * width + depth * depth) / 2
	return math.clamp(
		diagonal + (tonumber(zone.RadiusPad) or 3),
		tonumber(zone.RadiusMin) or 8,
		tonumber(zone.RadiusMax) or 22
	)
end

-- Итоговый радиус круга: жёстко заданный (FixedRadius) или по якорной детали.
function MutationMachineConfig.GetRingRadius(anchorSize)
	local fixed = tonumber(MutationMachineConfig.Zone.FixedRadius)
	if fixed and fixed > 0 then
		return fixed
	end
	return MutationMachineConfig.GetZoneRadius(anchorSize)
end

-- ══════════════════════════════════════════════════════════════════════════
--  БЕЗОПАСНАЯ РАБОТА С INSTANCE
--  У класса Highlight НЕТ свойства Transparency (есть FillTransparency,
--  OutlineTransparency, FillColor, OutlineColor). Обращение к несуществующему
--  свойству в Roblox выбрасывает ошибку, и раньше из-за этого падал контур
--  круга: Highlight лежал внутри модели и попадал в GetDescendants().
--  Теперь любые чтения идут через проверки, а чтение свойства — в pcall.
-- ══════════════════════════════════════════════════════════════════════════
function MutationMachineConfig.IsA(instance, className)
	if instance == nil then
		return false
	end
	local ok, result = pcall(function()
		return instance:IsA(className)
	end)
	return ok and result == true
end

-- Деталь, которую видно (и можно считать частью машины): только BasePart,
-- и только если у неё реально читается Transparency.
function MutationMachineConfig.IsVisiblePart(instance)
	if not MutationMachineConfig.IsA(instance, "BasePart") then
		return false
	end
	local ok, transparency = pcall(function()
		return instance.Transparency
	end)
	if not ok then
		return false
	end
	local value = tonumber(transparency)
	if value == nil then
		value = 0
	end
	return value < 0.9
end

-- Настройка подсветки ТОЛЬКО существующими свойствами Highlight.
-- Никакого .Transparency здесь нет и быть не может.
function MutationMachineConfig.ConfigureHighlight(highlight, color, glow)
	if not MutationMachineConfig.IsA(highlight, "Highlight") then
		return false
	end
	local theme = MutationMachineConfig.Theme
	local properties = {
		FillColor = glow or color,
		OutlineColor = color or glow,
		FillTransparency = tonumber(theme.HighlightFillTransparency) or 0.88,
		OutlineTransparency = tonumber(theme.HighlightOutlineTransparency) or 0.25,
	}
	for name, value in pairs(properties) do
		if value ~= nil then
			pcall(function()
				highlight[name] = value
			end)
		end
	end
	return true
end

-- ══════════════════════════════════════════════════════════════════════════
--  ЯКОРЬ КРУГА: деталь машины, по которой центрируется круг на земле
--  Порядок: деталь по имени (Zone.AnchorName) → PrimaryPart → корпус модели.
--  Широкие плоские плиты (снежная площадка / основание) намеренно проигрывают:
--  из-за них круг раньше центрировался посреди поляны, а не под машиной.
-- ══════════════════════════════════════════════════════════════════════════
function MutationMachineConfig.PickAnchor(model)
	if not model then
		return nil
	end
	if model:IsA("BasePart") then
		return model
	end

	local zone = MutationMachineConfig.Zone
	local anchorName = zone.AnchorName
	if anchorName then
		local named = model:FindFirstChild(anchorName, true)
		if named and named:IsA("BasePart") then
			return named
		end
	end

	local primary = model.PrimaryPart
	if primary and primary:IsA("BasePart") then
		return primary
	end

	local penalty = tonumber(zone.FlatPartPenalty) or 0.05
	local best, bestScore = nil, -math.huge
	for _, part in ipairs(model:GetDescendants()) do
		-- СНАЧАЛА проверяем, что это BasePart, и только потом читаем свойства:
		-- у Highlight / ParticleEmitter / ProximityPrompt нет Transparency,
		-- и обращение к нему в Roblox выбрасывает ошибку.
		if MutationMachineConfig.IsVisiblePart(part)
			and not tostring(part.Name):match("^_MutationMachine")
		then
			local size = part.Size
			local sx = tonumber(size and size.X) or 0
			local sy = tonumber(size and size.Y) or 0
			local sz = tonumber(size and size.Z) or 0
			local volume = sx * sy * sz
			local isFlatPlate = sy > 0 and sy <= math.min(sx, sz) * 0.15 and math.max(sx, sz) >= 25
			local score = volume * (isFlatPlate and penalty or 1)
			if score > bestScore then
				best, bestScore = part, score
			end
		end
	end
	return best
end

-- Центр круга по X/Z: позиция якоря + необязательный сдвиг из конфига
function MutationMachineConfig.GetAnchorCenter(anchor)
	if not anchor then
		return nil
	end
	local position = anchor.Position
	if not position then
		return nil
	end
	local offset = MutationMachineConfig.Zone.CenterOffset
	local dx = tonumber(offset and offset.X) or 0
	local dz = tonumber(offset and offset.Y) or 0
	return Vector3.new(position.X + dx, position.Y, position.Z + dz)
end

-- Проверка «это похоже на Vector3» без жёсткой привязки к typeof
local function isVectorLike(value)
	if not value then
		return false
	end
	local kind = typeof and typeof(value) or type(value)
	if kind == "Vector3" or kind == "vector" then
		return true
	end
	return type(value) == "table" and tonumber(value.X) ~= nil and tonumber(value.Z) ~= nil
end

-- Сверка с серверными атрибутами: принимаем их, только если они разумны и
-- действительно относятся к этой машине. Иначе — считаем сами.
-- Возвращает radius, acceptedFromServer.
function MutationMachineConfig.ResolveRingRadius(anchorSize, anchorPosition, serverRadius, serverCenter)
	local zone = MutationMachineConfig.Zone
	local localRadius = MutationMachineConfig.GetRingRadius(anchorSize)

	local radius = tonumber(serverRadius)
	if not radius or radius <= 0 then
		return localRadius, false
	end
	-- 1) радиус должен быть в компактном диапазоне
	if radius < (tonumber(zone.RadiusMin) or 8) * 0.5 or radius > (tonumber(zone.RadiusMax) or 22) then
		return localRadius, false
	end
	-- 2) центр должен совпадать с моделью, а не с центром площадки
	if not isVectorLike(serverCenter) or not isVectorLike(anchorPosition) then
		return localRadius, false
	end
	local drift = math.sqrt(
		(serverCenter.X - anchorPosition.X) ^ 2 + (serverCenter.Z - anchorPosition.Z) ^ 2
	)
	if drift > (tonumber(zone.AnchorDriftMax) or 8) then
		return localRadius, false
	end

	return math.clamp(radius, tonumber(zone.RadiusMin) or 8, tonumber(zone.RadiusMax) or 22), true
end

-- ══════════════════════════════════════════════════════════════════════════
--  ЧИСТАЯ ЛОГИКА ВХОДА В КРУГ (одинаково понимается клиентом и тестами)
--  zone = {
--     wasInside   — был ли игрок в круге на прошлом шаге,
--     open        — открыто ли окно сейчас,
--     rolling     — идёт ли ролл (окно нельзя закрывать на середине),
--     suppressUntilLeave — игрок сам закрыл окно, стоя в круге,
--     openedByZone— окно открыл именно круг,
--     cooldownUntil — до какого времени повторный вход игнорируется,
--  }
--  Возвращает { open = bool, close = bool } — что сделать в этом кадре.
-- ══════════════════════════════════════════════════════════════════════════
function MutationMachineConfig.ZoneStep(zone, inside, now)
	local actions = { open = false, close = false }
	now = tonumber(now) or 0

	if inside then
		if not zone.wasInside then
			zone.wasInside = true
			-- [BATCH48] ВАЖНО: прокрут и автопрокрут больше НЕ блокируют вход
			-- в круг. Раньше здесь стояло `or zone.rolling` — из-за этого
			-- после закрытия окна и повторного захода в круг во время
			-- автопрокрута окно уже не открывалось.
			local blocked = zone.suppressUntilLeave
				or now < (zone.cooldownUntil or 0)
			if not blocked and not zone.open then
				actions.open = true
				zone.openedByZone = true
			end
		end
	else
		if zone.wasInside then
			zone.wasInside = false
			-- вышел из круга: запрет «не открывать после крестика» снимается,
			-- но мгновенный повторный заход игнорируется (антидребезг)
			zone.suppressUntilLeave = false
			zone.cooldownUntil = now + (MutationMachineConfig.Zone.ReenterCooldown or 0.6)
			-- [BATCH48] выход из круга закрывает окно и во время прокрута:
			-- окно привязано к кругу, а прокрут продолжается на сервере
			-- (результат придёт уведомлением)
			if zone.openedByZone
				and zone.open
				and MutationMachineConfig.Zone.CloseOnLeave ~= false
			then
				actions.close = true
			end
			zone.openedByZone = false
		end
	end

	return actions
end

-- ══════════════════════════════════════════════════════════════════════════
--  СТОИМОСТЬ ПРОКРУТА
--  База: 1% (Rules.RollFeePercent) от суммарной стоимости скинов в слотах.
--  Скидка: каждый следующий тир мутации дешевле на Rules.RollFeeTierStep,
--  но не ниже Rules.RollFeeTierFloor от базы (0.50 = максимум −50%).
--  Порог: не меньше Rules.RollFeeMinimum (по умолчанию 5$), чтобы дешёвые
--  скины не делали прокрут бесплатным.
--  Формула одна: её используют и сервер (списание), и клиент (показ цены).
-- ══════════════════════════════════════════════════════════════════════════

-- Тир мутации: 1 — базовая (ChromeShift), 6 — высшая (NullMatter).
-- Принимает и таблицу мутации, и её id.
function MutationMachineConfig.GetMutationTier(mutationOrId)
	local targetId = mutationOrId
	if type(mutationOrId) == "table" then
		targetId = mutationOrId.Id
	end
	if targetId ~= nil then
		for index, mutation in ipairs(MutationMachineConfig.Mutations) do
			if mutation.Id == targetId then
				return index
			end
		end
	end
	return 1
end

-- Понижающий множитель стоимости прокрута для выбранной мутации
function MutationMachineConfig.GetRollFeeMultiplier(mutationOrId)
	local rules = MutationMachineConfig.Rules
	local tier = MutationMachineConfig.GetMutationTier(mutationOrId)
	local step = tonumber(rules.RollFeeTierStep) or 0
	local floor = tonumber(rules.RollFeeTierFloor) or 1
	local multiplier = 1 - step * math.max(0, tier - 1)
	if multiplier < floor then
		multiplier = floor
	end
	return multiplier
end

-- Итоговая стоимость прокрута: totalValue — сумма цен скинов в слотах
function MutationMachineConfig.CalculateRollFee(totalValue, mutationOrId)
	local rules = MutationMachineConfig.Rules
	local value = math.max(0, tonumber(totalValue) or 0)
	local percent = tonumber(rules.RollFeePercent) or 0
	local multiplier = MutationMachineConfig.GetRollFeeMultiplier(mutationOrId)

	-- деньги в игре целые: округляем до ближайшего целого
	local fee = math.floor(value * percent * multiplier + 0.5)

	local minimum = math.max(1, math.floor(tonumber(rules.RollFeeMinimum) or 1))
	if fee < minimum then
		fee = minimum
	end
	return fee
end

-- Человеческая подпись скидки для UI: «−15%»
function MutationMachineConfig.GetRollFeeDiscountPercent(mutationOrId)
	local multiplier = MutationMachineConfig.GetRollFeeMultiplier(mutationOrId)
	return math.floor((1 - multiplier) * 100 + 0.5)
end

return MutationMachineConfig
-- @AI-END