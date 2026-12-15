--[[
	MutationMachineClient.lua
	Тип: LocalScript
	Где лежит: StarterPlayer > StarterPlayerScripts > MutationMachineClient

	════════════════════════════════════════════════════════════════════════
	«МУТАЦИОННАЯ МАШИНА» — клиентская часть
	════════════════════════════════════════════════════════════════════════
	• Окно в едином стиле игры: тёмная основа, скругления, обводки,
	  без лишнего свечения (блик в шапке выключен флагом ENABLE_SHIMMER),
	  HUD просвечивает позади окна.
	• 6 живых карточек: градиент мутации, шанс, требуемое перерождение,
	  статус «открыто/закрыто».
	• Выбор карточки окрашивает слоты и кнопку запуска.
	• 1–3 скина: список инвентаря, слоты, суммарная комиссия.
	• Плавная анимация ролла (лента) и внятный показ успеха/неудачи.
	• Клиент НИЧЕГО не решает: только показывает ответ сервера.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local Config = require(ReplicatedStorage:WaitForChild("MutationMachineConfig"))
local Theme = Config.Theme
local Rules = Config.Rules

local GetRemote = ReplicatedStorage:WaitForChild("MutationMachine_Get", 30)
local RollRemote = ReplicatedStorage:WaitForChild("MutationMachine_Roll", 30)
local WorldRemote = ReplicatedStorage:WaitForChild("MutationMachine_World", 30)
-- [AUTOROLL] сервер сам присылает результат сюда: окно может быть закрыто
local AutorollRemote = ReplicatedStorage:WaitForChild("MutationMachine_Autoroll", 30)
-- [BATCH44] переключатель автопрокрута и цель автостопа
local AutoRemote = ReplicatedStorage:WaitForChild("MutationMachine_Auto", 30)
-- [BATCH46] ручной забор мутированного скина из слота
local PickupRemote = ReplicatedStorage:WaitForChild("MutationMachine_Pickup", 30)
if not (GetRemote and RollRemote) then
	warn("[MutationMachine] Не найдены ремоуты — клиент остановлен.")
	return
end

-- Безопасные проверки классов (свои, чтобы клиент работал и со старым конфигом):
-- .Transparency есть только у BasePart, у Attachment/Highlight его нет вообще.
local function safeIsA(instance, className)
	if instance == nil then
		return false
	end
	local ok, result = pcall(function()
		return instance:IsA(className)
	end)
	return ok and result == true
end

-- ══════════════════════════════════════════════════════════════════════════
--  [BATCH45] БЕЗОПАСНЫЙ ЗАПУСК КОРУТИНЫ
--  Раньше в одном месте в task.spawn передавалась функция, объявленная НИЖЕ
--  файла (fetchState), — на момент вызова там был nil, и клиент падал с
--  «invalid argument #1 to 'spawn' (function or thread expected)».
--  Теперь: функция обязана существовать (проверяем тип), ошибка внутри
--  корутины не убивает поток клиента, а просто пишется в warn.
-- ══════════════════════════════════════════════════════════════════════════
local function safeSpawn(label, callback, ...)
	if type(callback) == "thread" then
		-- уже готовый поток: просто будим
		local ok, err = coroutine.resume(callback, ...)
		if not ok then
			warn(string.format("[MutationMachine] %s: %s", tostring(label), tostring(err)))
		end
		return ok
	end
	if type(callback) ~= "function" then
		warn(string.format(
			"[MutationMachine] %s: в spawn передано %s вместо функции — вызов пропущен",
			tostring(label), typeof(callback)
			))
		return false
	end
	local ok, err = pcall(task.spawn, callback, ...)
	if not ok then
		warn(string.format("[MutationMachine] %s: не удалось запустить задачу — %s", tostring(label), tostring(err)))
		return false
	end
	return true
end

-- forward-декларация: используется в safeRollTimeout ВЫШЕ, чем объявлена
local fetchState
-- то же для обработчика событий автопрокрута (см. блок в конце файла)
local bindAutorollEvents

local function isVisibleBasePart(instance)
	if not safeIsA(instance, "BasePart") then
		return false
	end
	local ok, transparency = pcall(function()
		return instance.Transparency
	end)
	if not ok then
		return false
	end
	return (tonumber(transparency) or 0) < 0.9
end

-- ══════════════════════════════════════════════════════════════════════════
--  МЕЛОЧИ
-- ══════════════════════════════════════════════════════════════════════════
local function fmtMoney(value)
	local number = math.floor(tonumber(value) or 0)
	local text = tostring(math.abs(number))
	local formatted = text:reverse():gsub("(%d%d%d)", "%1 "):reverse():gsub("^%s+", "")
	return (number < 0 and "-$" or "$") .. formatted
end

local function fmtNumber(value)
	return tostring(math.floor(tonumber(value) or 0)):reverse():gsub("(%d%d%d)", "%1 "):reverse():gsub("^%s+", "")
end

local function mixColor(a, b, t)
	return a:Lerp(b, math.clamp(t, 0, 1))
end

-- Реальные иконки оружия: тот же IconsAtlas, что в инвентаре и кейсах
local IconsAtlas = nil
do
	local module = ReplicatedStorage:FindFirstChild("IconsAtlas")
	if module then
		local ok, res = pcall(require, module)
		if ok and typeof(res) == "table" then
			IconsAtlas = res
		end
	end
end

local function applySkinIcon(image, item)
	if not image or type(item) ~= "table" then
		return false
	end
	if IconsAtlas then
		local ok, applied = pcall(function()
			if typeof(IconsAtlas.ApplySkin) == "function" and IconsAtlas.ApplySkin(image, item.Name) then
				return true
			end
			if typeof(IconsAtlas.ApplyAny) == "function" and IconsAtlas.ApplyAny(image, item.Name) then
				return true
			end
			return false
		end)
		if ok and applied then
			return true
		end
	end
	image.Image = ""
	return false
end

local function create(className, props, children)
	local instance = Instance.new(className)
	for key, value in pairs(props or {}) do
		if key ~= "Parent" then
			instance[key] = value
		end
	end
	for _, child in ipairs(children or {}) do
		child.Parent = instance
	end
	if props and props.Parent then
		instance.Parent = props.Parent
	end
	return instance
end

local function corner(radius)
	return create("UICorner", { CornerRadius = UDim.new(0, radius or 12) })
end

local function stroke(color, thickness, transparency)
	return create("UIStroke", {
		Color = color or Theme.Border,
		Thickness = thickness or 1,
		Transparency = transparency or 0,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	})
end

local function padding(amount)
	return create("UIPadding", {
		PaddingTop = UDim.new(0, amount),
		PaddingBottom = UDim.new(0, amount),
		PaddingLeft = UDim.new(0, amount),
		PaddingRight = UDim.new(0, amount),
	})
end

-- ══════════════════════════════════════════════════════════════════════════
--  ЭКРАН
-- ══════════════════════════════════════════════════════════════════════════
local gui = create("ScreenGui", {
	Name = "MutationMachineGui",
	ResetOnSpawn = false,
	IgnoreGuiInset = false,
	DisplayOrder = Theme.DisplayOrder,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	Parent = playerGui,
})

local backdrop = create("TextButton", {
	Name = "Backdrop",
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = Theme.Bg,
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	AutoButtonColor = false,
	Text = "",
	Visible = false,
	Parent = gui,
})

local root = create("Frame", {
	Name = "Window",
	-- [BATCH51] окно выросло: под слоты, иконки скинов и ленты нужно больше места
	Size = UDim2.fromOffset(1000, 660),
	Position = UDim2.fromScale(0.5, 0.5),
	AnchorPoint = Vector2.new(0.5, 0.5),
	BackgroundColor3 = Theme.Bg,
	BorderSizePixel = 0,
	Visible = false,
	Parent = gui,
}, {
	corner(18),
	stroke(Theme.Border, 1.5, 0.1),
})

local uiScale = create("UIScale", { Scale = 1, Parent = root })

local function updateScale()
	local viewport = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(1280, 720)
	local scale = math.min(viewport.X / 1000, viewport.Y / 660)
	uiScale.Scale = math.clamp(scale, 0.55, 1)
end
updateScale()
if workspace.CurrentCamera then
	workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(updateScale)
end

-- ══════════════════════════════════════════════════════════════════════════
--  ШАПКА (тёмная основа + градиент мутации + блик)
-- ══════════════════════════════════════════════════════════════════════════
local header = create("Frame", {
	Name = "Header",
	Size = UDim2.new(1, 0, 0, 66),
	BackgroundColor3 = Theme.BgCard,
	BorderSizePixel = 0,
	Parent = root,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 18) }),
})

-- «заглушка» нижних скруглений шапки, чтобы она стыковалась с телом окна
local headerMask = create("Frame", {
	Name = "HeaderMask",
	Size = UDim2.new(1, 0, 0, 18),
	Position = UDim2.new(0, 0, 1, -18),
	BackgroundColor3 = Theme.BgCard,
	BorderSizePixel = 0,
	Parent = header,
})

local headerTint = create("Frame", {
	Name = "HeaderTint",
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = Theme.BgCard,
	BackgroundTransparency = 0.35,
	BorderSizePixel = 0,
	Parent = header,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 18) }),
	create("UIGradient", {
		Rotation = 0,
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Theme.BgCard),
			ColorSequenceKeypoint.new(0.55, mixColor(Theme.BgCard, Config.Mutations[1].Color, 0.35)),
			ColorSequenceKeypoint.new(1, Config.Mutations[1].Color),
		}),
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.15),
			NumberSequenceKeypoint.new(1, 0.75),
		}),
	}),
})

-- блик в шапке: узкая полоса, у которой по краям прозрачность 100%,
-- поэтому никакой «белой плашки» не видно — только бегущая искра
local shimmerHolder = create("Frame", {
	Name = "ShimmerHolder",
	Size = UDim2.new(1, 0, 1, 0),
	BackgroundTransparency = 1,
	ClipsDescendants = true,
	Parent = header,
}, {
	create("UICorner", { CornerRadius = UDim.new(0, 18) }),
})

-- сам блик: узкая полоса, у краёв полностью прозрачная, в центре 92% прозрачности,
-- поэтому это именно «искра», а не белая плашка поверх шапки
local shimmer = create("Frame", {
	Name = "ShimmerBand",
	Size = UDim2.new(0.22, 0, 1, 0),
	Position = UDim2.new(-0.4, 0, 0, 0),
	BackgroundColor3 = Color3.fromRGB(255, 255, 255),
	BackgroundTransparency = 0,
	BorderSizePixel = 0,
	Parent = shimmerHolder,
}, {
	create("UIGradient", {
		Rotation = 0,
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.42, 0.985),
			NumberSequenceKeypoint.new(0.5, 0.92),
			NumberSequenceKeypoint.new(0.58, 0.985),
			NumberSequenceKeypoint.new(1, 1),
		}),
	}),
})

-- Блик в шапке по умолчанию ВЫКЛЮЧЕН: это была лишняя светящаяся полоса.
-- Нужен обратно — поставь true, код блика остался на месте.
local ENABLE_SHIMMER = false

local function startShimmer()
	if not ENABLE_SHIMMER then
		return
	end
	shimmer.Position = UDim2.new(-0.45, 0, 0, 0)
	local tween = TweenService:Create(
		shimmer,
		TweenInfo.new(3.6, Enum.EasingStyle.Linear, Enum.EasingDirection.Out, -1, false, 0.4),
		{ Position = UDim2.new(1.45, 0, 0, 0) }
	)
	tween:Play()
end
startShimmer()
shimmerHolder.Visible = ENABLE_SHIMMER

local titleLabel = create("TextLabel", {
	Name = "Title",
	Size = UDim2.new(1, -160, 0, 26),
	Position = UDim2.new(0, 20, 0, 12),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBlack,
	TextSize = 21,
	TextColor3 = Theme.Text,
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "МУТАЦИОННАЯ МАШИНА",
	Parent = header,
})

local subtitleLabel = create("TextLabel", {
	Name = "Subtitle",
	Size = UDim2.new(1, -160, 0, 18),
	Position = UDim2.new(0, 20, 0, 38),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamMedium,
	TextSize = 12,
	TextColor3 = Theme.TextDim,
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "Выбери мутацию, положи 1–3 скина и запусти машину",
	Parent = header,
})

local rebirthChip = create("Frame", {
	Name = "RebirthChip",
	Size = UDim2.fromOffset(148, 30),
	Position = UDim2.new(1, -212, 0, 18),
	BackgroundColor3 = Theme.BgInput,
	BorderSizePixel = 0,
	Parent = header,
}, {
	corner(10),
	stroke(mixColor(Theme.Border, Config.Mutations[1].Color, 0.4), 1, 0.2),
})

local rebirthLabel = create("TextLabel", {
	Name = "Text",
	Size = UDim2.fromScale(1, 1),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBold,
	TextSize = 13,
	TextColor3 = Theme.Text,
	Text = "Перерождений: 0",
	Parent = rebirthChip,
})

local closeButton = create("TextButton", {
	Name = "Close",
	Size = UDim2.fromOffset(30, 30),
	Position = UDim2.new(1, -46, 0, 18),
	BackgroundColor3 = Theme.BgInput,
	BorderSizePixel = 0,
	AutoButtonColor = false,
	Font = Enum.Font.GothamBold,
	TextSize = 16,
	TextColor3 = Theme.TextDim,
	Text = "✕",
	Parent = header,
}, {
	corner(10),
	stroke(Theme.Border, 1, 0.35),
})

-- ══════════════════════════════════════════════════════════════════════════
--  КОЛОНКИ
-- ══════════════════════════════════════════════════════════════════════════
local leftPanel = create("Frame", {
	Name = "CardsPanel",
	Size = UDim2.new(0, 560, 1, -160),
	Position = UDim2.new(0, 18, 0, 78),
	BackgroundColor3 = Theme.BgInput,
	BackgroundTransparency = 0.35,
	BorderSizePixel = 0,
	Parent = root,
}, {
	corner(14),
	stroke(Theme.Border, 1, 0.55),
	padding(10),
	create("UIGridLayout", {
		Name = "Grid",
		CellSize = UDim2.fromOffset(174, 196),
		CellPadding = UDim2.fromOffset(8, 8),
		FillDirectionMaxCells = 3,
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

local rightPanel = create("Frame", {
	Name = "ControlPanel",
	-- [BATCH51] панель шире: 3 слота по 112 px вместо 92
	Size = UDim2.new(0, 376, 1, -160),
	Position = UDim2.new(0, 606, 0, 78),
	BackgroundColor3 = Theme.BgInput,
	BackgroundTransparency = 0.35,
	BorderSizePixel = 0,
	Parent = root,
}, {
	corner(14),
	stroke(Theme.Border, 1, 0.55),
	padding(12),
})

-- ── слоты ────────────────────────────────────────────────────────────────
local slotsTitle = create("TextLabel", {
	Name = "SlotsTitle",
	Size = UDim2.new(1, 0, 0, 16),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBold,
	TextSize = 12,
	TextColor3 = Theme.TextDim,
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "СЛОТЫ · 1–3 СКИНА",
	Parent = rightPanel,
})

local slotsRow = create("Frame", {
	Name = "Slots",
	-- [BATCH51] было 112 px — слоты стали заметно выше
	Size = UDim2.new(1, 0, 0, 170),
	Position = UDim2.new(0, 0, 0, 20),
	BackgroundTransparency = 1,
	Parent = rightPanel,
}, {
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

local slotFrames = {}
for index = 1, Rules.MaxSlots do
	local slot = create("TextButton", {
		Name = "Slot" .. index,
		Size = UDim2.fromOffset(112, 170), -- [BATCH51] было 92×112
		LayoutOrder = index,
		BackgroundColor3 = Theme.BgCard,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Font = Enum.Font.GothamMedium,
		TextSize = 10,
		TextWrapped = true,
		TextColor3 = Theme.TextDim,
		Text = "ПУСТО",
		Parent = slotsRow,
	}, {
		corner(10),
		stroke(Theme.Border, 1, 0.3),
	})
	-- [BATCH51] иконка skins занимает максимум слота: 104×134 из 112×170
	-- (было 84×78 из 92×112)
	create("ImageLabel", {
		Name = "Icon",
		Size = UDim2.new(1, -8, 0, 134),
		Position = UDim2.new(0, 4, 0, 4),
		BackgroundTransparency = 1,
		ScaleType = Enum.ScaleType.Fit,
		ZIndex = 3,
		Parent = slot,
	})

	-- [BATCH51] подписи компактные: иконка забирает всё место, текст — две строки снизу
	create("TextLabel", {
		Name = "Caption",
		Size = UDim2.new(1, -8, 0, 13),
		Position = UDim2.new(0, 4, 0, 140),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamMedium,
		TextSize = 9,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextColor3 = Theme.Text,
		Text = "",
		ZIndex = 3,
		Parent = slot,
	})

	-- цена скина
	create("TextLabel", {
		Name = "Price",
		Size = UDim2.new(1, -8, 0, 12),
		Position = UDim2.new(0, 4, 0, 155),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextSize = 9,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextColor3 = Theme.TextDim,
		Text = "",
		ZIndex = 3,
		Parent = slot,
	})

	-- бейдж «МУТ»: виден, когда скин в слоте уже мутирован
	create("TextLabel", {
		Name = "MutationBadge",
		Size = UDim2.fromOffset(36, 16),
		Position = UDim2.new(1, -42, 0, 6),
		BackgroundColor3 = Theme.Success,
		BackgroundTransparency = 0.15,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		TextSize = 10,
		TextColor3 = Theme.Bg,
		Text = "МУТ",
		Visible = false,
		ZIndex = 6,
		Parent = slot,
	}, { corner(4) })

	-- [BATCH46] название выпавшей мутации прямо на слоте (внизу иконки)
	create("TextLabel", {
		Name = "MutationName",
		Size = UDim2.new(1, -8, 0, 18),
		Position = UDim2.new(0, 4, 0, 118),
		BackgroundColor3 = Theme.Bg,
		BackgroundTransparency = 0.2,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		TextSize = 9,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextColor3 = Theme.Text,
		Text = "",
		Visible = false,
		ZIndex = 6,
		Parent = slot,
	}, { corner(4) })

	-- [BATCH46] подсказка: скин лежит в слоте, пока его не заберут
	create("TextLabel", {
		Name = "PickupLabel",
		Size = UDim2.fromOffset(62, 16),
		Position = UDim2.new(0, 6, 0, 6),
		BackgroundColor3 = Theme.Success,
		BackgroundTransparency = 0.1,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		TextSize = 10,
		TextColor3 = Theme.Bg,
		Text = "ЗАБРАТЬ",
		Visible = false,
		ZIndex = 6,
		Parent = slot,
	}, { corner(4) })

	-- компактная надпись пустого слота: по центру, не забивает высоту
	create("TextLabel", {
		Name = "Empty",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextSize = 10,
		TextColor3 = Theme.TextDim,
		Text = "ПУСТО",
		ZIndex = 4,
		Parent = slot,
	})

	slot.Text = ""
	slotFrames[index] = slot
end

-- ── деньги и комиссия ────────────────────────────────────────────────────
local feePanel = create("Frame", {
	Name = "Fee",
	Size = UDim2.new(1, 0, 0, 48),
	Position = UDim2.new(0, 0, 0, 200), -- [BATCH51] сдвинуто вниз из-за высоких слотов
	BackgroundColor3 = Theme.BgCard,
	BorderSizePixel = 0,
	Parent = rightPanel,
}, {
	corner(10),
	stroke(Theme.Border, 1, 0.4),
})

local feeLabel = create("TextLabel", {
	Name = "FeeText",
	Size = UDim2.new(1, -20, 0, 16),
	Position = UDim2.new(0, 10, 0, 6),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamMedium,
	TextSize = 11,
	TextColor3 = Theme.TextDim,
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "Комиссия за ролл: $0",
	Parent = feePanel,
})

local moneyLabel = create("TextLabel", {
	Name = "MoneyText",
	Size = UDim2.new(1, -20, 0, 16),
	Position = UDim2.new(0, 10, 0, 22),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBold,
	TextSize = 12,
	TextColor3 = Theme.Text,
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "Баланс: $0",
	Parent = feePanel,
})

-- ── кнопка запуска ───────────────────────────────────────────────────────
local launchButton = create("TextButton", {
	Name = "Launch",
	Size = UDim2.new(1, 0, 0, 56),
	Position = UDim2.new(0, 0, 0, 256),
	BackgroundColor3 = Theme.BgCard2,
	BorderSizePixel = 0,
	AutoButtonColor = false,
	Font = Enum.Font.GothamBlack,
	TextSize = 17,
	TextColor3 = Theme.Text,
	Text = "ЗАПУСТИТЬ",
	Parent = rightPanel,
}, {
	corner(12),
	stroke(Theme.Border, 1.5, 0.15),
	create("UIGradient", {
		Rotation = 0,
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Theme.BgCard2),
			ColorSequenceKeypoint.new(1, mixColor(Theme.BgCard2, Config.Mutations[1].Color, 0.55)),
		}),
	}),
})

-- ── инвентарь ────────────────────────────────────────────────────────────
-- forward-декларация: список скинов рисуется ниже, а кнопка уже нужна здесь
local refreshInventory

-- ── кнопка «ДОБАВИТЬ СКИН» (открывает окно выбора скинов) ────────────────
-- Дублирующего списка «ТВОИ СКИНЫ БЕЗ МУТАЦИЙ» больше нет: он мешал и
-- повторял выбор. Список живёт в отдельном окне (skinPicker) и открывается
-- этой кнопкой.
local addSkinButton = create("TextButton", {
	Name = "AddSkin",
	Size = UDim2.new(1, 0, 0, 40),
	Position = UDim2.new(0, 0, 0, 320),
	BackgroundColor3 = Theme.BgCard2,
	BorderSizePixel = 0,
	AutoButtonColor = false,
	Font = Enum.Font.GothamBold,
	TextSize = 13,
	TextColor3 = Theme.Text,
	Text = "ДОБАВИТЬ СКИН",
	Parent = rightPanel,
}, {
	corner(10),
	stroke(Theme.Border, 1, 0.4),
})

-- ── [BATCH44] переключатель автопрокрута ─────────────────────────────────
-- Живёт рядом с кнопкой запуска. Сервер сам запускает следующий цикл после
-- предыдущего, поэтому автопрокрут продолжается при закрытом окне и вне зоны.
local autoButton = create("TextButton", {
	Name = "AutoSpin",
	Size = UDim2.new(1, 0, 0, 42),
	Position = UDim2.new(0, 0, 0, 368),
	BackgroundColor3 = Theme.BgCard2,
	BorderSizePixel = 0,
	AutoButtonColor = false,
	Font = Enum.Font.GothamBlack,
	TextSize = 13,
	TextColor3 = Theme.TextDim,
	Text = "АВТОПРОКРУТ: ВЫКЛ",
	Parent = rightPanel,
}, {
	corner(10),
	stroke(Theme.Border, 1, 0.35),
	create("UIGradient", {
		Rotation = 0,
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Theme.BgCard2),
			ColorSequenceKeypoint.new(1, Theme.BgCard2),
		}),
	}),
})

local autoStatusLabel = create("TextLabel", {
	Name = "AutoStatus",
	Size = UDim2.new(1, 0, 0, 34),
	Position = UDim2.new(0, 0, 0, 416),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamMedium,
	TextSize = 11,
	TextWrapped = true,
	TextYAlignment = Enum.TextYAlignment.Top,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextColor3 = Theme.TextDim,
	Text = "Крутит сам, пока есть скины и деньги",
	Parent = rightPanel,
})

local invList = create("ScrollingFrame", {
	Name = "Inventory",
	Size = UDim2.new(1, 0, 1, -254),
	Position = UDim2.new(0, 0, 0, 222),
	BackgroundColor3 = Theme.BgCard,
	BackgroundTransparency = 0.35,
	BorderSizePixel = 0,
	ScrollBarThickness = 4,
	ScrollBarImageColor3 = Theme.Border,
	CanvasSize = UDim2.new(0, 0, 0, 0),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
	Parent = rightPanel,
}, {
	corner(10),
	stroke(Theme.Border, 1, 0.5),
	padding(6),
	create("UIListLayout", {
		Padding = UDim.new(0, 5),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

local invEmpty = create("TextLabel", {
	Name = "Empty",
	Size = UDim2.new(1, -12, 0, 40),
	Position = UDim2.new(0, 6, 0, 12),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamMedium,
	TextSize = 11,
	TextColor3 = Theme.TextDim,
	TextWrapped = true,
	Text = "Пока нет доступных скинов — открой кейс.",
	Parent = invList,
})

-- ── окно выбора скинов (открывается кнопкой «ДОБАВИТЬ СКИН») ─────────────
local skinPicker = create("Frame", {
	Name = "SkinPicker",
	-- [BATCH51] окно выбора стало просторным: 900×620 вместо 620×470
	Size = UDim2.fromOffset(900, 620),
	Position = UDim2.fromScale(0.5, 0.5),
	AnchorPoint = Vector2.new(0.5, 0.5),
	BackgroundColor3 = Theme.BgCard,
	BorderSizePixel = 0,
	Visible = false,
	ZIndex = 15,
	Parent = root,
}, {
	corner(16),
	stroke(Theme.Border, 1.5, 0.2),
})

create("TextLabel", {
	Name = "PickerTitle",
	Size = UDim2.new(1, -120, 0, 40),
	Position = UDim2.fromOffset(20, 16),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBlack,
	TextSize = 18,
	TextColor3 = Theme.Text,
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "ВЫБЕРИ СКИН ДЛЯ МУТАЦИИ", -- [BATCH50] мутированные тоже подходят
	ZIndex = 16,
	Parent = skinPicker,
})

local pickerClose = create("TextButton", {
	Name = "PickerClose",
	Size = UDim2.fromOffset(36, 36),
	Position = UDim2.new(1, -52, 0, 18),
	BackgroundColor3 = Theme.BgCard2,
	BorderSizePixel = 0,
	AutoButtonColor = false,
	Font = Enum.Font.GothamBold,
	TextSize = 14,
	TextColor3 = Theme.Text,
	Text = "✕",
	ZIndex = 17,
	Parent = skinPicker,
}, { corner(9), stroke(Theme.Border, 1, 0.4) })

pickerClose.MouseButton1Click:Connect(function()
	skinPicker.Visible = false
end)

-- сам список инвентаря (его наполняет refreshInventory) переезжает в пикер
invList.Parent = skinPicker
invList.Size = UDim2.new(1, -28, 1, -96)
invList.Position = UDim2.fromOffset(14, 78)
invList.ZIndex = 16

-- крупные карточки: 4 в ряд, иконка 116×84 (было 38×26 в строке)
do
	local oldLayout = invList:FindFirstChildOfClass("UIListLayout")
	if oldLayout then
		oldLayout:Destroy()
	end
	create("UIGridLayout", {
		Name = "PickerGrid",
		-- [BATCH51] карточки выбора 204×230 вместо 128×138 — оружие видно крупно
		-- (4 в ряд: 4×204 + 3×10 = 846 ≤ 856 доступных пикселей)
		CellSize = UDim2.fromOffset(204, 230),
		CellPadding = UDim2.fromOffset(10, 10),
		FillDirectionMaxCells = 4,
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = invList,
	})
end

-- «пусто» больше не ячейка сетки, а отдельная надпись по центру окна
invEmpty.Parent = skinPicker
invEmpty.Size = UDim2.new(1, -80, 0, 70)
invEmpty.Position = UDim2.new(0, 40, 0.5, -24)
invEmpty.TextSize = 14
invEmpty.TextYAlignment = Enum.TextYAlignment.Center
invEmpty.ZIndex = 17

addSkinButton.MouseButton1Click:Connect(function()
	refreshInventory()
	skinPicker.Visible = true
end)

-- ── нижняя плашка: правила и последняя удача ─────────────────────────────
local footer = create("Frame", {
	Name = "Footer",
	Size = UDim2.new(1, -36, 0, 60),
	Position = UDim2.new(0, 18, 1, -76),
	BackgroundColor3 = Theme.BgInput,
	BackgroundTransparency = 0.25,
	BorderSizePixel = 0,
	Parent = root,
}, {
	corner(12),
	stroke(Theme.Border, 1, 0.6),
})

create("TextLabel", {
	Name = "Rule1",
	Size = UDim2.new(1, -300, 0, 14),
	Position = UDim2.fromOffset(14, 12),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBold,
	TextSize = 11,
	TextColor3 = Theme.Text,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextTruncate = Enum.TextTruncate.AtEnd,
	Text = "Прокрут: 1% от стоимости скинов (мин. " .. fmtMoney(Rules.RollFeeMinimum or 0)
		.. "), дешевле с каждым тиром мутации",
	Parent = footer,
})

create("TextLabel", {
	Name = "Rule2",
	Size = UDim2.new(1, -300, 0, 14),
	Position = UDim2.fromOffset(14, 32),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamMedium,
	TextSize = 10,
	TextColor3 = Theme.TextDim,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextTruncate = Enum.TextTruncate.AtEnd,
	Text = tostring(Rules.OnFailure) == "ConsumeItems"
		and "При неудаче скины сгорают — забирай только то, чем готов рискнуть"
		or "При неудаче скины возвращаются без изменений — теряется только комиссия",
	Parent = footer,
})

local lastChip = create("Frame", {
	Name = "LastChip",
	Size = UDim2.fromOffset(190, 32),
	Position = UDim2.new(1, -204, 0, 14),
	BackgroundColor3 = Theme.BgCard,
	BorderSizePixel = 0,
	Parent = footer,
}, {
	corner(9),
	stroke(Theme.Border, 1, 0.4),
})

local lastChipLabel = create("TextLabel", {
	Name = "LastText",
	Size = UDim2.new(1, -14, 1, 0),
	Position = UDim2.fromOffset(7, 0),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBold,
	TextSize = 10,
	TextColor3 = Theme.TextDim,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextTruncate = Enum.TextTruncate.AtEnd,
	Text = "ПОСЛЕДНЯЯ УДАЧА: —",
	Parent = lastChip,
})

-- ══════════════════════════════════════════════════════════════════════════
--  СОСТОЯНИЕ
-- ══════════════════════════════════════════════════════════════════════════
local buildCardsIfNeeded -- объявляем заранее (используется в openWindow)

local state = {
	open = false,
	loaded = false,
	rolling = false,
	rebirths = 0,
	unlocked = {},
	mutations = {},
	inventory = {},
	slots = {},          -- массив uid (только активные скины БЕЗ мутации)
	-- [BATCH46] скины, получившие мутацию: лежат в своём слоте и ждут,
	-- пока игрок сам нажмёт «ЗАБРАТЬ». В прокрутах они не участвуют.
	held = {},           -- [номер слота] = предмет
	selected = nil,      -- id мутации
	money = 0,
	fee = 0,
	lastMutationId = "",
	cards = {},          -- [id] = { frame = ..., stroke = ..., ... }
	animating = false,
	-- [BATCH49] результат получен, но посадка лент ещё не доиграла: именно эта
	-- отложенная задача вернёт управление (и при автопрокруте тоже)
	resultPending = false,
	-- батч 42: пока идёт прокрут, скины лежат у сервера, поэтому слоты
	-- показывают локальную копию скина из этого кэша (без «ПУСТО»)
	slotCache = {},      -- [uid] = item
	lastResultAt = 0,
	-- [BATCH44] автопрокрут живёт на сервере: клиент только отражает его
	autoEnabled = false,
	autoTarget = nil,    -- id мутации, выбранной как цель автостопа
}

local function mutationById(mutationId)
	for _, mutation in ipairs(state.mutations) do
		if mutation.Id == mutationId then
			return mutation
		end
	end
	return Config.GetById(mutationId)
end

local function itemByUid(uid)
	for _, item in ipairs(state.inventory) do
		if item.Uid == uid then
			return item
		end
	end
	-- скин уже забран сервером на время прокрута — показываем копию
	return state.slotCache[uid]
end

-- положить скин в слот: запоминаем копию, чтобы слот не пустел во время ролла
local function rememberSlotItem(item)
	if typeof(item) ~= "table" or item.Uid == nil then
		return
	end
	state.slotCache[item.Uid] = item
end

-- оставить в слотах только реально занятые uid'ы и почистить кэш
local function syncSlotCache()
	local keep = {}
	for _, uid in ipairs(state.slots) do
		keep[uid] = true
		local live = nil
		for _, item in ipairs(state.inventory) do
			if item.Uid == uid then
				live = item
				break
			end
		end
		if live then
			state.slotCache[uid] = live
		end
	end
	for uid in pairs(state.slotCache) do
		if not keep[uid] then
			state.slotCache[uid] = nil
		end
	end
end

-- ── ЕСТЬ ЛИ НА СКИНЕ МУТАЦИЯ ─────────────────────────────────────────────
-- [BATCH50] фильтр «только скины без мутации» снят: скин с уже наложенной
-- мутацией можно положить в слот и мутировать повторно — новая мутация
-- заменит прежнюю (название/цвет/цена обновляются на сервере).
-- Экипировка, замок, аукцион и обмен тоже не блокируют выбор — сервер
-- возвращает скин в инвентарь после прокрута.
local function itemHasMutation(item)
	if typeof(item) ~= "table" then
		return false
	end
	local mutationId = tostring(item.MutationId or "None")
	if mutationId ~= "" and mutationId ~= "None" then
		return true
	end
	return (tonumber(item.MutationMultiplier) or 1) > 1.0001
end

local function slotsValue()
	local total = 0
	for _, uid in ipairs(state.slots) do
		local item = itemByUid(uid)
		if item then
			total += tonumber(item.Price) or 0
		end
	end
	return total
end

-- ══════════════════════════════════════════════════════════════════════════
--  [BATCH46] ДВА ВИДА СЛОТОВ
--   • активные  — state.slots (плотный список uid без мутации), их крутит ролл
--   • занятые   — state.held [номер слота] = мутированный скин, ждёт забора
--  Мутированный скин в прокруте не участвует и денег за него не списывают.
-- ══════════════════════════════════════════════════════════════════════════
local function heldCount()
	local count = 0
	for index = 1, Rules.MaxSlots do
		if state.held[index] then
			count += 1
		end
	end
	return count
end

-- номера свободных (без мутированного скина) слотов по возрастанию
local function freeSlotNumbers()
	local list = {}
	for index = 1, Rules.MaxSlots do
		if not state.held[index] then
			list[#list + 1] = index
		end
	end
	return list
end

-- номер слота, в котором показывается k-й активный скин
local function visualSlotOf(k)
	local free = freeSlotNumbers()
	return free[k] or k
end

-- { [номер слота] = uid } для активных скинов
local function activeBySlot()
	local map = {}
	local free = freeSlotNumbers()
	for k, uid in ipairs(state.slots) do
		local slotIndex = free[k]
		if slotIndex then
			map[slotIndex] = uid
		end
	end
	return map
end

local function heldUidSet()
	local set = {}
	for index = 1, Rules.MaxSlots do
		local item = state.held[index]
		if typeof(item) == "table" and item.Uid then
			set[item.Uid] = true
		end
	end
	return set
end

-- [BATCH50] Скин доступен для выбора, если ЭТОТ экземпляр ещё не занят
-- в машине: не стоит в слоте 1–3 и не ждёт забора после мутации.
-- Наличие мутации на скине больше не блокирует выбор.
local function isItemSelectable(item)
	if typeof(item) ~= "table" then
		return false
	end
	local uid = tostring(item.Uid or "")
	if uid == "" then
		return false
	end
	if table.find(state.slots, uid) then
		return false -- уже стоит в слоте 1–3
	end
	return heldUidSet()[uid] ~= true -- мутированный скин ждёт забора в машине
end

-- сколько всего слотов занято (активные + ожидающие забора)
local function usedSlotCount()
	return #state.slots + heldCount()
end

-- убрать uid из активного списка (без сдвига остальных)
local function removeActiveUid(uid)
	local position = table.find(state.slots, uid)
	if position then
		table.remove(state.slots, position)
		return true
	end
	return false
end

-- [BATCH47] цвет из любого вида: Color3, "#RRGGBB" или {r, g, b}
local function colorFrom(value, fallback)
	if typeof(value) == "Color3" then
		return value
	end
	if typeof(value) == "string" then
		local red, green, blue = string.match(value, "^#(%x%x)(%x%x)(%x%x)$")
		if red then
			return Color3.fromRGB(tonumber(red, 16), tonumber(green, 16), tonumber(blue, 16))
		end
	end
	if typeof(value) == "table" then
		local red, green, blue = tonumber(value[1]), tonumber(value[2]), tonumber(value[3])
		if red and green and blue then
			return Color3.new(red, green, blue)
		end
		if tonumber(value.R) and tonumber(value.G) and tonumber(value.B) then
			return value -- уже готовый цвет (Color3)
		end
	end
	return fallback or Theme.Success
end

-- [BATCH50] текущая мутация скина: цвет из Color3 / "#RRGGBB" / конфига
local function itemMutationColor(item, fallback)
	if typeof(item) ~= "table" then
		return fallback or Theme.Success
	end
	local mutation = mutationById(item.MutationId)
	local fromConfig = mutation and colorFrom(mutation.Color, nil) or nil
	return colorFrom(item.MutationColor or item.Color, fromConfig or fallback or Theme.Success)
end

-- [BATCH50] подпись мутации на карточке: название, иначе «МУТ»
local function itemMutationLabel(item)
	if typeof(item) ~= "table" then
		return ""
	end
	local name = tostring(item.MutationName or "")
	if name ~= "" and name ~= "None" and name ~= "Без мутации" then
		return name
	end
	local mutation = mutationById(item.MutationId)
	return mutation and tostring(mutation.Name) or "МУТ"
end

-- положить мутированный скин в слот по данным сервера
local function setHeld(slotIndex, entry)
	slotIndex = math.floor(tonumber(slotIndex) or 0)
	if slotIndex < 1 or slotIndex > Rules.MaxSlots then
		return
	end
	state.held[slotIndex] = {
		Uid = tostring(entry.Uid or ""),
		Name = tostring(entry.Name or ""),
		Rarity = tostring(entry.Rarity or ""),
		Price = math.max(1, math.floor(tonumber(entry.Price) or 1)),
		BasePrice = math.max(1, math.floor(tonumber(entry.BasePrice) or tonumber(entry.Price) or 1)),
		MutationId = tostring(entry.MutationId or "None"),
		MutationName = tostring(entry.MutationName or "Мутация"),
		MutationMultiplier = tonumber(entry.MutationMultiplier or entry.Multiplier) or 1,
		MutationColor = colorFrom(entry.MutationColor or entry.Color, Theme.Success),
		Icon = entry.Icon,
		MachineMutation = true,
	}
end

-- полный список ожидающих слотов с сервера → state.held
local function applyPendingSlots(list)
	state.held = {}
	if typeof(list) == "table" then
		for _, entry in ipairs(list) do
			if typeof(entry) == "table" then
				setHeld(entry.Slot, entry)
			end
		end
	end
	-- [BATCH46] мутированный скин не может одновременно быть активным:
	-- вычищаем его uid из списка прокрута (за него денег не списывают)
	local heldIds = heldUidSet()
	local cleaned = {}
	for _, uid in ipairs(state.slots) do
		if not heldIds[uid] then
			cleaned[#cleaned + 1] = uid
		end
	end
	state.slots = cleaned
end

-- стоимость прокрута считается той же формулой из конфига, что и на сервере:
-- 1% от суммы цен скинов в слотах, со скидкой за тир выбранной мутации
local function computeFee()
	return Config.CalculateRollFee(slotsValue(), state.selected)
end

-- ══════════════════════════════════════════════════════════════════════════
--  КАРТОЧКИ МУТАЦИЙ
-- ══════════════════════════════════════════════════════════════════════════
local function buildCard(mutation, order)
	local isUnlocked = table.find(state.unlocked, mutation.Id) ~= nil

	local card = create("TextButton", {
		Name = "Card_" .. mutation.Id,
		LayoutOrder = order,
		Size = UDim2.fromOffset(174, 196),
		BackgroundColor3 = Theme.BgCard,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Text = "",
		Parent = leftPanel,
	}, {
		corner(12),
		stroke(mixColor(Theme.Border, mutation.Color, isUnlocked and 0.55 or 0.2), isUnlocked and 1.5 or 1, isUnlocked and 0.15 or 0.55),
	})

	-- подложка-градиент
	local tint = create("Frame", {
		Name = "Tint",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Theme.BgCard,
		BorderSizePixel = 0,
		Parent = card,
	}, {
		create("UICorner", { CornerRadius = UDim.new(0, 12) }),
		create("UIGradient", {
			Rotation = 90,
			Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, mixColor(Theme.BgCard, mutation.Color, isUnlocked and 0.16 or 0.05)),
				ColorSequenceKeypoint.new(1, Theme.BgCard),
			}),
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.05),
				NumberSequenceKeypoint.new(1, 0.35),
			}),
		}),
	})

	-- иконка с градиентом мутации
	local iconBox = create("Frame", {
		Name = "Icon",
		Size = UDim2.fromOffset(36, 36),
		Position = UDim2.fromOffset(10, 10),
		BackgroundColor3 = mutation.Color,
		BorderSizePixel = 0,
		Parent = card,
	}, {
		corner(9),
		create("UIGradient", {
			Rotation = 45,
			Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, mutation.Color),
				ColorSequenceKeypoint.new(1, mutation.Color2),
			}),
		}),
		stroke(Color3.fromRGB(255, 255, 255), 1, 0.75),
	})

	create("TextLabel", {
		Name = "IconGlyph",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextSize = 18,
		TextColor3 = Color3.fromRGB(255, 255, 255),
		Text = mutation.Icon or "✦",
		Parent = iconBox,
	})

	-- название: до трёх строк, сжимается по ширине карточки
	local nameLabel = create("TextLabel", {
		Name = "Name",
		Size = UDim2.new(1, -52, 0, 38),
		Position = UDim2.fromOffset(52, 6),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = isUnlocked and Theme.Text or mixColor(Theme.Text, Theme.BgCard, 0.45),
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		TextWrapped = true,
		Text = mutation.Name,
		Parent = card,
	})

	-- теглайн одной строкой
	local taglineLabel = create("TextLabel", {
		Name = "Tagline",
		Size = UDim2.new(1, -20, 0, 12),
		Position = UDim2.fromOffset(10, 50),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamMedium,
		TextSize = 9,
		TextColor3 = Theme.TextDim,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Text = mutation.Tagline or "",
		Parent = card,
	})

	-- полоса-градиент мутации (Color → Color2): видно даже боковым зрением
	local stripe = create("Frame", {
		Name = "Stripe",
		Size = UDim2.new(1, -20, 0, 8),
		Position = UDim2.fromOffset(10, 66),
		BackgroundColor3 = mutation.Color,
		BorderSizePixel = 0,
		Parent = card,
	}, {
		corner(4),
		create("UIGradient", {
			Rotation = 0,
			Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, mutation.Color),
				ColorSequenceKeypoint.new(1, mutation.Color2),
			}),
		}),
	})

	-- шанс: «ШАНС 1 / 10 000»
	local chanceChip = create("Frame", {
		Name = "Chance",
		Size = UDim2.new(1, -20, 0, 22),
		Position = UDim2.fromOffset(10, 80),
		BackgroundColor3 = Theme.BgInput,
		BorderSizePixel = 0,
		Parent = card,
	}, {
		corner(8),
		stroke(mixColor(Theme.Border, mutation.Color, 0.6), 1, 0.35),
	})

	create("TextLabel", {
		Name = "ChanceText",
		Size = UDim2.new(1, -12, 1, 0),
		Position = UDim2.fromOffset(6, 0),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextSize = 10,
		TextColor3 = isUnlocked and mutation.Color or mixColor(Theme.TextDim, mutation.Color, 0.4),
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "ШАНС " .. (mutation.ChanceText or ("1 / " .. fmtNumber(mutation.Chance))),
		Parent = chanceChip,
	})

	-- множитель: «ЦЕНА ×9.0»
	local multChip = create("Frame", {
		Name = "Mult",
		Size = UDim2.new(1, -20, 0, 22),
		Position = UDim2.fromOffset(10, 106),
		BackgroundColor3 = Theme.BgInput,
		BorderSizePixel = 0,
		Parent = card,
	}, {
		corner(8),
		stroke(Theme.Border, 1, 0.45),
	})

	create("TextLabel", {
		Name = "MultText",
		Size = UDim2.new(1, -12, 1, 0),
		Position = UDim2.fromOffset(6, 0),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextSize = 10,
		TextColor3 = isUnlocked and Theme.Text or mixColor(Theme.Text, Theme.BgCard, 0.45),
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "ЦЕНА ×" .. tostring(mutation.Multiplier),
		Parent = multChip,
	})

	-- требование перерождения / статус (всегда низ карточки)
	local statusBar = create("Frame", {
		Name = "Status",
		Size = UDim2.new(1, -20, 0, 28),
		Position = UDim2.new(0, 10, 1, -40),
		BackgroundColor3 = Theme.BgInput,
		BorderSizePixel = 0,
		Parent = card,
	}, {
		corner(9),
		stroke(isUnlocked and mixColor(Theme.Border, mutation.Color, 0.5) or Theme.Border, 1, 0.5),
	})

	local statusLabel = create("TextLabel", {
		Name = "StatusText",
		Size = UDim2.new(1, -12, 1, 0),
		Position = UDim2.fromOffset(6, 0),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextSize = 9,
		TextColor3 = isUnlocked and mutation.Color or Theme.TextDim,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Text = isUnlocked and "ОТКРЫТО" or ("ЗАКРЫТО · " .. mutation.Rebirth .. " перерожд."),
		Parent = statusBar,
	})

	-- тонкая полоска-акцент снизу, видна у выбранной карточки
	local accent = create("Frame", {
		Name = "Accent",
		Size = UDim2.new(1, -20, 0, 3),
		Position = UDim2.new(0, 10, 1, -7),
		BackgroundColor3 = mutation.Color,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Parent = card,
	}, {
		corner(2),
	})

	local entry = {
		Frame = card,
		Stripe = stripe,
		Stroke = card:FindFirstChildOfClass("UIStroke"),
		Accent = accent,
		Status = statusLabel,
		Mutation = mutation,
		Unlocked = isUnlocked,
		Tint = tint,
	}
	state.cards[mutation.Id] = entry
	return entry
end

-- ══════════════════════════════════════════════════════════════════════════
--  РЕНДЕР
-- ══════════════════════════════════════════════════════════════════════════
-- [BATCH44] вид переключателя автопрокрута
local function refreshAutoButton()
	local enabled = state.autoEnabled == true
	local target = state.selected and mutationById(state.selected) or nil
	local accent = target and target.Color or Theme.TextDim

	autoButton.Text = enabled and "АВТОПРОКРУТ: ВКЛ" or "АВТОПРОКРУТ: ВЫКЛ"
	autoButton.TextColor3 = enabled and Theme.Text or Theme.TextDim
	autoButton.Active = state.loaded and #state.slots >= Rules.MinSlots

	local strokeObj = autoButton:FindFirstChildOfClass("UIStroke")
	if strokeObj then
		strokeObj.Color = enabled and mixColor(Theme.Border, accent, 0.85) or Theme.Border
		strokeObj.Thickness = enabled and 2 or 1
		strokeObj.Transparency = enabled and 0.05 or 0.35
	end
	local gradient = autoButton:FindFirstChildOfClass("UIGradient")
	if gradient then
		gradient.Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Theme.BgCard2),
			ColorSequenceKeypoint.new(1, enabled and mixColor(Theme.BgCard2, accent, 0.6) or Theme.BgCard2),
		})
	end

	if enabled then
		autoStatusLabel.Text = target
			and string.format("Автостоп: %s · работает в фоне", target.Name)
			or "Автостоп: без цели · крутит любую мутацию"
		autoStatusLabel.TextColor3 = accent
	else
		autoStatusLabel.Text = "Крутит сам, пока есть скины и деньги"
		autoStatusLabel.TextColor3 = Theme.TextDim
	end
end

local function refreshCards()
	for _, mutation in ipairs(state.mutations) do
		local entry = state.cards[mutation.Id]
		if entry then
			local unlocked = table.find(state.unlocked, mutation.Id) ~= nil
			entry.Unlocked = unlocked
			local isSelected = state.selected == mutation.Id
			-- [BATCH44] выбранная карточка = «целевая мутация для автостопа»
			if isSelected then
				entry.Status.Text = "ЦЕЛЬ АВТОСТОПА"
			else
				entry.Status.Text = unlocked and "ОТКРЫТО"
					or ("ЗАКРЫТО · " .. tostring(mutation.Rebirth) .. " перерожд.")
			end
			entry.Status.TextColor3 = isSelected and mutation.Color
				or (unlocked and mutation.Color or Theme.TextDim)
			local strokeObj = entry.Frame:FindFirstChildOfClass("UIStroke")
			if strokeObj then
				strokeObj.Color = isSelected and mutation.Color
					or (unlocked and mixColor(Theme.Border, mutation.Color, 0.55) or Theme.Border)
				strokeObj.Thickness = isSelected and 2.5 or (unlocked and 1.5 or 1)
				strokeObj.Transparency = isSelected and 0 or (unlocked and 0.15 or 0.55)
			end
			entry.Accent.BackgroundTransparency = isSelected and 0.05 or 1
		end
	end
end

local function refreshSlots()
	local mutation = state.selected and mutationById(state.selected) or nil
	local accent = mutation and mutation.Color or Theme.Border
	-- [BATCH46] какой uid показывается в каком слоте: занятые слоты пропускаем
	local active = activeBySlot()

	for index = 1, Rules.MaxSlots do
		local slot = slotFrames[index]
		local held = state.held[index]
		local uid = active[index]
		local item = held or (uid and itemByUid(uid) or nil)
		local isHeld = typeof(held) == "table"
		local mutated = itemHasMutation(item)
		local mutationColor = itemMutationColor(item, Theme.Success)

		local icon = slot:FindFirstChild("Icon")
		local caption = slot:FindFirstChild("Caption")
		local price = slot:FindFirstChild("Price")
		local empty = slot:FindFirstChild("Empty")
		local badge = slot:FindFirstChild("MutationBadge")
		local nameLabel = slot:FindFirstChild("MutationName")
		local pickupLabel = slot:FindFirstChild("PickupLabel")

		if item then
			-- реальная иконка скина крупно (та же, что в инвентаре)
			applySkinIcon(icon, item)
			if caption then
				caption.Text = tostring(item.Name)
				caption.TextColor3 = mutated and mutationColor or Theme.Text
			end
			if price then
				price.Text = fmtMoney(item.Price)
				price.TextColor3 = mutated and mutationColor or Theme.Text
			end
			if badge then
				badge.Visible = mutated
				badge.BackgroundColor3 = mutationColor
				badge.Text = mutated and "МУТ" or ""
			end
			-- [BATCH46] название мутации прямо на слоте
			if nameLabel then
				local mutationTitle = itemMutationLabel(item)
				local multiplier = tonumber(item.MutationMultiplier) or 1
				nameLabel.Visible = mutated
				nameLabel.Text = mutated
					and string.format("%s ×%.2f", string.upper(mutationTitle), multiplier)
					or ""
				nameLabel.TextColor3 = mutationColor
			end
			if pickupLabel then
				pickupLabel.Visible = isHeld
				pickupLabel.BackgroundColor3 = mutationColor
			end
			if empty then
				empty.Visible = false
			end
			-- светящаяся обводка иконки в цвете мутации
			if icon then
				local glow = icon:FindFirstChildOfClass("UIStroke")
				if mutated then
					if not glow then
						glow = Instance.new("UIStroke")
						glow.Name = "MutationGlow"
						glow.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
						glow.Parent = icon
					end
					glow.Color = mutationColor
					glow.Thickness = 3
					glow.Transparency = isHeld and 0 or 0.15
				elseif glow then
					glow.Thickness = 0
					glow.Transparency = 1
				end
			end
			slot.BackgroundColor3 = isHeld and mixColor(Theme.BgCard2, mutationColor, 0.18) or Theme.BgCard2
			local strokeObj = slot:FindFirstChildOfClass("UIStroke")
			if strokeObj then
				if isHeld then
					-- занятый слот: обводка цветом выпавшей мутации
					strokeObj.Color = mutationColor
					strokeObj.Thickness = 2.5
					strokeObj.Transparency = 0
				else
					strokeObj.Color = accent
					strokeObj.Thickness = 1.5
					strokeObj.Transparency = 0.2
				end
			end
		else
			if icon then
				icon.Image = ""
				local glow = icon:FindFirstChildOfClass("UIStroke")
				if glow then
					glow.Thickness = 0
					glow.Transparency = 1
				end
			end
			if caption then
				caption.Text = ""
			end
			if price then
				price.Text = ""
			end
			if empty then
				empty.Visible = true
			end
			if badge then
				badge.Visible = false
			end
			if nameLabel then
				nameLabel.Visible = false
			end
			if pickupLabel then
				pickupLabel.Visible = false
			end
			slot.BackgroundColor3 = Theme.BgCard
			local strokeObj = slot:FindFirstChildOfClass("UIStroke")
			if strokeObj then
				strokeObj.Color = mixColor(Theme.Border, accent, 0.35)
				strokeObj.Thickness = 1
				strokeObj.Transparency = 0.45
			end
		end
	end

	state.fee = computeFee()
	local feeDiscount = Config.GetRollFeeDiscountPercent(state.selected)
	feeLabel.Text = string.format(
		"Стоимость прокрута: %s · %.0f%% от скинов%s",
		fmtMoney(state.fee),
		(Rules.RollFeePercent or 0) * 100,
		feeDiscount > 0 and string.format(" (−%d%% за тир)", feeDiscount) or ""
	)
	moneyLabel.Text = "Баланс: " .. fmtMoney(state.money)

	local mutation = state.selected and mutationById(state.selected) or nil

	-- [BATCH50] скин с мутацией в слоте больше НЕ блокирует запуск: его можно
	-- мутировать повторно — новая мутация заменит прежнюю.
	-- [BATCH44] цель автостопа необязательна: крутить можно и без выбора
	local canRoll = #state.slots >= Rules.MinSlots
		and state.loaded
		and not state.rolling
		and (state.money >= state.fee)

	launchButton.AutoButtonColor = false
	launchButton.TextColor3 = canRoll and Theme.Text or Theme.TextDim
	launchButton.Text = state.rolling and "КРУТИМ…"
		or (#state.slots < Rules.MinSlots and (heldCount() > 0
			and "СЛОТЫ ЗАНЯТЫ — ЗАБЕРИ МУТАНТА"
			or "СЛОТЫ ПУСТЫ"))
		or (state.money < state.fee and "НЕ ХВАТАЕТ ДЕНЕГ")
		or "ЗАПУСТИТЬ"
	launchButton.Active = canRoll

	refreshAutoButton()

	local accent = mutation and mutation.Color or Theme.BgCard2
	local gradient = launchButton:FindFirstChildOfClass("UIGradient")
	if gradient then
		gradient.Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, mixColor(Theme.BgCard2, accent, 0.12)),
			ColorSequenceKeypoint.new(1, mixColor(Theme.BgCard2, accent, canRoll and 0.72 or 0.35)),
		})
	end
	local strokeObj = launchButton:FindFirstChildOfClass("UIStroke")
	if strokeObj then
		strokeObj.Color = canRoll and accent or Theme.Border
		strokeObj.Thickness = canRoll and 2 or 1.5
		strokeObj.Transparency = canRoll and 0 or 0.3
	end
end

refreshInventory = function()
	for _, child in ipairs(invList:GetChildren()) do
		if child:IsA("TextButton") then
			child:Destroy()
		end
	end

	-- [BATCH50] в окно выбора попадают ВСЕ скины, включая уже мутированные:
	-- их можно мутировать повторно. Скрыт только экземпляр, который уже
	-- занят в машине (стоит в слоте 1–3 или ждёт забора после мутации).
	local shown = 0
	local selectableTotal = 0
	for _, item in ipairs(state.inventory) do
		if isItemSelectable(item) then
			selectableTotal += 1
		end
	end
	for _, item in ipairs(state.inventory) do
		if isItemSelectable(item) then
			shown += 1
			local hasMutation = itemHasMutation(item)
			local badgeColor = hasMutation and itemMutationColor(item, Theme.Success) or Theme.Border

			-- крупная карточка выбора: иконка 116×84 + название + цена
			local card = create("TextButton", {
				Name = "Item_" .. tostring(shown),
				LayoutOrder = shown,
				Size = UDim2.fromOffset(204, 230), -- [BATCH51] было 128×138
				BackgroundColor3 = Theme.BgCard2,
				BorderSizePixel = 0,
				AutoButtonColor = false,
				Text = "",
				Parent = invList,
			}, {
				corner(10),
				stroke(hasMutation and badgeColor or Theme.Border, hasMutation and 2 or 1,
					hasMutation and 0.15 or 0.5),
			})

			-- [BATCH51] бейдж мутации живёт под иконкой (карточка стала выше)
			create("TextLabel", {
				Name = "MutationBadge",
				Size = UDim2.new(1, -20, 0, 20),
				Position = UDim2.fromOffset(10, 164),
				BackgroundColor3 = badgeColor,
				BackgroundTransparency = 0.08,
				BorderSizePixel = 0,
				Font = Enum.Font.GothamBold,
				TextSize = 11,
				TextColor3 = hasMutation and Theme.Text or Theme.TextDim,
				TextXAlignment = Enum.TextXAlignment.Center,
				TextTruncate = Enum.TextTruncate.AtEnd,
				Text = hasMutation and itemMutationLabel(item) or "БЕЗ МУТАЦИИ",
				Visible = hasMutation,
				ZIndex = 5,
				Parent = card,
			}, { corner(6) })

			-- [BATCH51] превью оружия — почти вся карточка: 190×150 вместо 116×84
			local cardIcon = create("ImageLabel", {
				Name = "Icon",
				Size = UDim2.new(1, -20, 0, 150),
				Position = UDim2.fromOffset(10, 10),
				BackgroundTransparency = 1,
				ScaleType = Enum.ScaleType.Fit,
				ZIndex = 3,
				Parent = card,
			})
			applySkinIcon(cardIcon, item)

			create("TextLabel", {
				Name = "Title",
				Size = UDim2.new(1, -20, 0, 28),
				Position = UDim2.fromOffset(10, 186),
				BackgroundTransparency = 1,
				Font = Enum.Font.GothamMedium,
				TextSize = 13,
				TextWrapped = true,
				TextTruncate = Enum.TextTruncate.AtEnd,
				TextXAlignment = Enum.TextXAlignment.Left,
				TextYAlignment = Enum.TextYAlignment.Top,
				TextColor3 = Theme.Text,
				Text = tostring(item.Name),
				ZIndex = 3,
				Parent = card,
			})

			create("TextLabel", {
				Name = "Price",
				Size = UDim2.new(1, -20, 0, 16),
				Position = UDim2.fromOffset(10, 212),
				BackgroundTransparency = 1,
				Font = Enum.Font.GothamBold,
				TextSize = 12,
				TextTruncate = Enum.TextTruncate.AtEnd,
				TextXAlignment = Enum.TextXAlignment.Right,
				TextColor3 = Theme.Text,
				Text = fmtMoney(item.Price),
				ZIndex = 3,
				Parent = card,
			})

			local full = usedSlotCount() >= Rules.MaxSlots
			card.AutoButtonColor = not full
			card.BackgroundTransparency = full and 0.35 or 0
			card.MouseButton1Click:Connect(function()
				if usedSlotCount() >= Rules.MaxSlots then
					return
				end
				table.insert(state.slots, item.Uid)
				rememberSlotItem(item)
				refreshInventory()
				refreshSlots()
				-- как только слоты заполнены — окно выбора закрывается само
				if usedSlotCount() >= Rules.MaxSlots then
					skinPicker.Visible = false
				end
			end)
		end
	end

	invEmpty.Visible = shown == 0
	if shown == 0 then
		if selectableTotal == 0 then
			invEmpty.Text = "Нет доступных скинов — открой кейс или дождись нового скина."
		else
			invEmpty.Text = string.format(
				"Все скины уже в слотах (максимум %d). Нажми на слот: обычный скин вернётся в инвентарь, мутированный — заберётся.",
				Rules.MaxSlots
			)
		end
	end
end

local function refreshAll()
	refreshCards()
	refreshSlots()
	refreshInventory()
end

-- ══════════════════════════════════════════════════════════════════════════
--  ШАПКА / АКЦЕНТ ПРИ СМЕНЕ ВЫБОРА
-- ══════════════════════════════════════════════════════════════════════════
local function applyHeaderAccent(mutation)
	if not mutation then
		-- [BATCH44] цель не выбрана — крутится любая мутация
		local gradientNone = headerTint:FindFirstChildOfClass("UIGradient")
		if gradientNone then
			gradientNone.Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, Theme.BgCard),
				ColorSequenceKeypoint.new(1, Theme.BgCard),
			})
		end
		local strokeNone = rebirthChip:FindFirstChildOfClass("UIStroke")
		if strokeNone then
			strokeNone.Color = Theme.Border
		end
		subtitleLabel.Text = "Цель автостопа: не выбрана (любая мутация)"
		subtitleLabel.TextColor3 = Theme.TextDim
		return
	end
	-- ВАЖНО: UIGradient.Color — это ColorSequence, TweenService его НЕ анимирует
	-- ("Color is not a data type that can be tweened"). Присваиваем сразу.
	local gradient = headerTint:FindFirstChildOfClass("UIGradient")
	if gradient then
		gradient.Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Theme.BgCard),
			ColorSequenceKeypoint.new(0.55, mixColor(Theme.BgCard, mutation.Color, 0.35)),
			ColorSequenceKeypoint.new(1, mutation.Color),
		})
	end
	local strokeObj = rebirthChip:FindFirstChildOfClass("UIStroke")
	if strokeObj then
		strokeObj.Color = mixColor(Theme.Border, mutation.Color, 0.5)
	end
	subtitleLabel.TextColor3 = Theme.TextDim
	subtitleLabel.Text = string.format(
		"Цель автостопа: %s · шанс %s · цена ×%s",
		mutation.Name,
		mutation.ChanceText,
		tostring(mutation.Multiplier)
	)
end

local function selectMutation(mutationId)
	local mutation = mutationById(mutationId)
	if not mutation then
		return
	end
	if table.find(state.unlocked, mutation.Id) == nil then
		-- закрытая карточка: мягко дёргаем и не выбираем
		local entry = state.cards[mutation.Id]
		if entry then
			local card = entry.Frame
			card.Rotation = 0
			TweenService:Create(card, TweenInfo.new(0.07), { Rotation = -1.4 }):Play()
			task.delay(0.08, function()
				TweenService:Create(card, TweenInfo.new(0.09), { Rotation = 1.1 }):Play()
			end)
			task.delay(0.18, function()
				TweenService:Create(card, TweenInfo.new(0.12), { Rotation = 0 }):Play()
			end)
		end
		return
	end
	-- [BATCH44] повторный клик по той же карточке снимает цель:
	-- цель автостопа необязательна, крутить можно «за любую мутацию»
	if state.selected == mutation.Id then
		state.selected = nil
		state.autoTarget = nil
		applyHeaderAccent(nil)
		refreshAll()
		if state.autoEnabled and AutoRemote then
			AutoRemote:FireServer(true, nil, table.clone(state.slots))
		end
		return
	end
	state.selected = mutation.Id
	state.autoTarget = mutation.Id
	applyHeaderAccent(mutation)
	refreshAll()
	if state.autoEnabled and AutoRemote then
		AutoRemote:FireServer(true, mutation.Id, table.clone(state.slots))
	end
end

-- клики по карточкам
local function bindCards()
	for _, mutation in ipairs(state.mutations) do
		local entry = state.cards[mutation.Id]
		if entry then
			entry.Frame.MouseButton1Click:Connect(function()
				if state.rolling then
					return
				end
				selectMutation(mutation.Id)
			end)
			entry.Frame.MouseEnter:Connect(function()
				if state.rolling or not entry.Unlocked then
					return
				end
				-- без «светящейся» анимации: аккуратная статичная обводка на ховере
				local strokeObj = entry.Frame:FindFirstChildOfClass("UIStroke")
				if strokeObj and state.selected ~= mutation.Id then
					strokeObj.Color = mixColor(Theme.Border, mutation.Color, 0.8)
					strokeObj.Transparency = 0
				end
			end)
			entry.Frame.MouseLeave:Connect(function()
				refreshCards()
			end)
		end
	end
end

-- ══════════════════════════════════════════════════════════════════════════
--  [BATCH46] РУЧНОЙ ЗАБОР
--  Мутированный скин лежит в слоте, пока игрок сам не заберёт его кликом.
--  Только это действие отправляет скин в инвентарь.
-- ══════════════════════════════════════════════════════════════════════════
local pickupBusy = false

local function flashSlotHint(slotIndex, text)
	local slot = slotFrames[slotIndex]
	local hint = slot and slot:FindFirstChild("PickupLabel")
	if hint then
		hint.Text = text
	end
end

local function requestPickup(slotIndex)
	if pickupBusy then
		return
	end
	if typeof(state.held[slotIndex]) ~= "table" then
		return
	end
	if not PickupRemote then
		warn("[MutationMachine] Нет MutationMachine_Pickup — забор недоступен.")
		return
	end

	pickupBusy = true
	flashSlotHint(slotIndex, "ЗАБИРАЕМ…")
	local ok, reply = pcall(function()
		return PickupRemote:InvokeServer(slotIndex)
	end)
	pickupBusy = false

	if ok and typeof(reply) == "table" and reply.Success == true then
		state.held[slotIndex] = nil
		if typeof(reply.PendingSlots) == "table" then
			applyPendingSlots(reply.PendingSlots)
		end
		refreshSlots()
		refreshInventory()
		syncSlotCache()
		safeSpawn("обновление после забора скина", function()
			fetchState()
		end)
	else
		flashSlotHint(slotIndex, "ЗАБРАТЬ")
		local reason = ok and (typeof(reply) == "table" and (reply.Message or reply.Reason) or reply) or reply
		warn("[MutationMachine] Забор не удался: " .. tostring(reason))
		safeSpawn("повторное чтение состояния", function()
			fetchState()
		end)
	end
end

-- клик по слоту: обычный скин — снять, мутированный — забрать в инвентарь
for index = 1, Rules.MaxSlots do
	slotFrames[index].MouseButton1Click:Connect(function()
		if state.rolling then
			return
		end
		-- [BATCH46] слот занят мутированным скином: только ручной забор
		if state.held[index] then
			requestPickup(index)
			return
		end
		local uid = activeBySlot()[index]
		if uid and removeActiveUid(uid) then
			-- снять обычный скин может только игрок (клик по слоту)
			syncSlotCache()
			refreshInventory()
			refreshSlots()
		end
	end)
end

-- ══════════════════════════════════════════════════════════════════════════
--  ОВЕРЛЕЙ РОЛЛА
-- ══════════════════════════════════════════════════════════════════════════
-- ══════════════════════════════════════════════════════════════════════════
--  РУЛЕТКА В СТИЛЕ ОТКРЫТИЯ КЕЙСОВ (батч 42)
--  Полупрозрачного «загрузочного» оверлея с прогресс-баром больше нет:
--  панель полностью непрозрачная, интерфейс сквозь неё не просвечивает,
--  а внутри едет горизонтальная лента карточек мутаций — иконка, название,
--  шанс и фирменный градиент каждой мутации.
-- ══════════════════════════════════════════════════════════════════════════
-- ══════════════════════════════════════════════════════════════════════════
--  ТРИ РУЛЕТКИ — ПО ОДНОЙ НА СЛОТ (батч 43)
--  • Панель непрозрачная: интерфейс сквозь неё не просвечивает.
--  • Своя лента у каждого занятого слота (1–3); пустой слот ленту не показывает.
--  • В карточке ленты — иконка САМОГО скина из этого слота, оформленная под
--    конкретную мутацию (цвет, рамка, градиент, название), и нейтральная
--    карточка «Без мутации».
--  • Исход по каждому слоту считает сервер отдельно (payload.Slots).
-- ══════════════════════════════════════════════════════════════════════════
local overlay = create("Frame", {
	Name = "RollOverlay",
	Size = UDim2.new(0, 560, 1, -160),
	Position = UDim2.new(0, 18, 0, 78),
	BackgroundColor3 = Theme.BgInput,
	BackgroundTransparency = 0, -- сплошная подложка: никаких «дыр» и просветов
	BorderSizePixel = 0,
	ClipsDescendants = true,
	Visible = false,
	ZIndex = 20,
	Parent = root,
}, {
	corner(14),
	stroke(Theme.Border, 1, 0.5),
})

local reelTitle = create("TextLabel", {
	Name = "Title",
	Size = UDim2.new(1, -40, 0, 26),
	Position = UDim2.fromOffset(20, 16),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBlack,
	TextSize = 18,
	TextColor3 = Theme.Text,
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "МУТАЦИЯ ИДЁТ…",
	ZIndex = 21,
	Parent = overlay,
})

local rollStatus = create("TextLabel", {
	Name = "Status",
	Size = UDim2.new(1, -40, 0, 20),
	Position = UDim2.fromOffset(20, 412), -- [BATCH51] под тремя высокими лентами
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBold,
	TextSize = 14,
	TextColor3 = Theme.Text,
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "",
	ZIndex = 21,
	Parent = overlay,
})

local rollSub = create("TextLabel", {
	Name = "Sub",
	Size = UDim2.new(1, -40, 0, 18),
	Position = UDim2.fromOffset(20, 442),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamMedium,
	TextSize = 12,
	TextColor3 = Theme.TextDim,
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "",
	ZIndex = 21,
	Parent = overlay,
})

-- [BATCH51] параметры лент: карточка 156 + зазор 14 = шаг 170
-- (было: карточка 106×54, шаг 118, высота окна ленты 64)
local LANE_STEP = 170
local LANE_CHIP_W = 156
local LANE_CHIP_H = 92
local LANE_HOLDER_H = 106
local LANE_TOP = 62
local LANE_GAP = 118
local LANE_COPIES = 5

local reelLanes = {}
-- [BATCH44] плавная посадка: лента НЕ телепортируется, а доезжает по кривой
local LANE_LAND_TARGET = 1.15   -- желаемая длительность посадки, сек
local LANE_LAND_MIN = 0.8
local LANE_LAND_MAX = 1.6
-- [BATCH49] полная посадка всех лент: максимум + разбег по слотам + запас
local LANDING_TOTAL = LANE_LAND_MAX + (tonumber(Rules.MaxSlots) or 3) * 0.12

local function reelMutations()
	if #state.mutations > 0 then
		return state.mutations
	end
	return Config.Mutations
end

-- пул карточек одной ленты: все мутации + нейтральная «Без мутации»
local function lanePool()
	local pool = {}
	for _, mutation in ipairs(reelMutations()) do
		pool[#pool + 1] = { Kind = "mutation", Mutation = mutation }
	end
	pool[#pool + 1] = { Kind = "none" }
	return pool
end

local function laneIsSpinning()
	for _, lane in ipairs(reelLanes) do
		if lane.spinning then
			return true
		end
	end
	return false
end

local function createReelLane(slotIndex)
	local top = LANE_TOP + (slotIndex - 1) * LANE_GAP

	local label = create("TextLabel", {
		Name = "LaneLabel" .. slotIndex,
		Size = UDim2.fromOffset(52, LANE_HOLDER_H),
		Position = UDim2.fromOffset(18, top),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = Theme.TextDim,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Center,
		Text = "СЛОТ " .. slotIndex,
		Visible = false,
		ZIndex = 22,
		Parent = overlay,
	})

	local holder = create("Frame", {
		Name = "Lane" .. slotIndex,
		Size = UDim2.new(1, -94, 0, LANE_HOLDER_H),
		Position = UDim2.fromOffset(74, top),
		BackgroundColor3 = Theme.BgCard,
		BorderSizePixel = 0,
		ClipsDescendants = true,
		Visible = false,
		ZIndex = 22,
		Parent = overlay,
	}, {
		corner(10),
		stroke(Theme.Border, 1, 0.35),
	})

	local strip = create("Frame", {
		Name = "Strip",
		Size = UDim2.fromOffset(0, LANE_HOLDER_H),
		BackgroundTransparency = 1,
		ZIndex = 23,
		Parent = holder,
	})

	local marker = create("Frame", {
		Name = "CenterLine",
		Size = UDim2.new(0, 2, 1, -12),
		Position = UDim2.new(0.5, 0, 0.5, 0),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = Theme.Text,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		ZIndex = 24,
		Parent = holder,
	}, { corner(2) })

	return {
		index = slotIndex,
		label = label,
		holder = holder,
		strip = strip,
		marker = marker,
		offset = 0,
		spinning = false,
		speed = 1500 + (slotIndex - 1) * 180, -- лёгкое смещение по скорости
		poolSize = 0,
		item = nil,
	}
end

for slotIndex = 1, Rules.MaxSlots do
	reelLanes[slotIndex] = createReelLane(slotIndex)
end

-- карточка ленты: иконка скина из этого слота + мутация (или «Без мутации»)
local function addLaneChip(lane, entry, order, item)
	local isMutation = entry.Kind == "mutation"
	local mutation = entry.Mutation
	local accent = isMutation and (mutation.Color or Theme.Border) or Theme.Border
	local accent2 = isMutation and (mutation.Color2 or accent) or Theme.BgCard

	local chip = create("Frame", {
		Name = string.format("Chip_%03d_%s", order, isMutation and tostring(mutation.Id) or "None"),
		Size = UDim2.fromOffset(LANE_CHIP_W, LANE_CHIP_H),
		Position = UDim2.fromOffset((order - 1) * LANE_STEP + 7, 7),
		BackgroundColor3 = Theme.BgCard2,
		BorderSizePixel = 0,
		ZIndex = 23,
		Parent = lane.strip,
	}, {
		corner(9),
		stroke(accent, 1.2, isMutation and 0.15 or 0.55),
		create("UIGradient", {
			Rotation = 90,
			Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, mixColor(Theme.BgCard2, accent, isMutation and 0.12 or 0.02)),
				ColorSequenceKeypoint.new(1, mixColor(Theme.BgCard2, accent2, isMutation and 0.42 or 0.10)),
			}),
		}),
	})

	-- превью самого скина (тот же спрайт, что в инвентаре)
	local skinIcon = create("ImageLabel", {
		Name = "Skin",
		-- [BATCH51] превью скина в карточке ленты: было 32×26
		Size = UDim2.fromOffset(62, 54),
		Position = UDim2.fromOffset(8, 8),
		BackgroundTransparency = 1,
		ScaleType = Enum.ScaleType.Fit,
		ZIndex = 25,
		Parent = chip,
	})
	if item then
		applySkinIcon(skinIcon, item)
	end

	create("TextLabel", {
		Name = "Mutation",
		Size = UDim2.new(1, -86, 0, 44),
		Position = UDim2.fromOffset(78, 8),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextWrapped = true,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		TextColor3 = isMutation and accent or Theme.TextDim,
		Text = isMutation and tostring(mutation.Name) or "Без мутации",
		ZIndex = 24,
		Parent = chip,
	})

	create("TextLabel", {
		Name = "Hint",
		Size = UDim2.new(1, -24, 0, 16),
		Position = UDim2.new(0, 10, 1, -28),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamMedium,
		TextSize = 10,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextColor3 = Theme.TextDim,
		Text = isMutation and tostring(mutation.ChanceText or "") or "скин без изменений",
		ZIndex = 24,
		Parent = chip,
	})

	return chip
end

local function buildLane(lane, item)
	for _, child in ipairs(lane.strip:GetChildren()) do
		child:Destroy()
	end
	local pool = lanePool()
	lane.poolSize = #pool
	local order = 0
	for _ = 1, LANE_COPIES do
		for _, entry in ipairs(pool) do
			order += 1
			addLaneChip(lane, entry, order, item)
		end
	end
	lane.strip.Size = UDim2.fromOffset(order * LANE_STEP, LANE_HOLDER_H)
	lane.strip.Position = UDim2.fromOffset(0, 0)
	lane.offset = 0
end

local function setLaneAccent(lane, color, transparency)
	lane.marker.BackgroundColor3 = color or Theme.Text
	lane.marker.BackgroundTransparency = transparency or 0.25
	local holderStroke = lane.holder:FindFirstChildOfClass("UIStroke")
	if holderStroke then
		holderStroke.Color = mixColor(Theme.Border, color or Theme.Border, 0.55)
		holderStroke.Thickness = 1.5
		holderStroke.Transparency = 0.15
	end
end

-- [BATCH49] forward-декларация: итог рисуется НИЖЕ по коду, а сбрасывается
-- из startReelSpin, который объявлен раньше (иначе hideSummary = nil)
local hideSummary

-- убрать панель рулеток и её временные элементы
local function clearOverlay()
	for _, child in ipairs(overlay:GetChildren()) do
		if child.Name == "ResultItem" or child.Name == "SlotResult" then
			child:Destroy()
		end
	end
	for _, lane in ipairs(reelLanes) do
		lane.spinning = false
		lane.landing = false
		lane.holder.Visible = false
		lane.label.Visible = false
	end
	overlay.Visible = false
	state.animating = false
	state.showingResult = false
	state.autorollEndsAt = nil
	state.reelUsedLanes = 0
end

-- старт: у каждого занятого слота своя лента, которая крутится до ответа сервера
local function startReelSpin(mutation)
	for _, child in ipairs(overlay:GetChildren()) do
		if child.Name == "ResultItem" or child.Name == "SlotResult" then
			child:Destroy()
		end
	end

	-- [BATCH46] слот с мутированным скином НЕ крутится: лента есть только
	-- у активных слотов, а номер слота на ленте — его реальный номер
	for slotIndex = 1, Rules.MaxSlots do
		local lane = reelLanes[slotIndex]
		lane.spinning = false
		lane.landing = false
		lane.item = nil
		lane.resultIndex = nil
		lane.holder.Visible = false
		lane.label.Visible = false
	end

	local used = 0
	for k, uid in ipairs(state.slots) do
		local slotIndex = visualSlotOf(k)
		local lane = reelLanes[slotIndex]
		local item = uid and itemByUid(uid) or nil
		if lane then
			lane.resultIndex = k
		end

		if lane and item then
			used += 1
			lane.item = item
			lane.label.Text = "СЛОТ " .. tostring(slotIndex)
			lane.label.Visible = true
			lane.holder.Visible = true
			buildLane(lane, item)
			lane.landing = false
			lane.spinning = true
			setLaneAccent(lane, mutation and mutation.Color or Theme.Text, 0.25)
		else
			lane.item = nil
			lane.spinning = false
			lane.holder.Visible = false
			lane.label.Visible = false
		end
	end

	state.reelUsedLanes = used
	overlay.Visible = true
	state.animating = true
	state.showingResult = false
	state.autorollHint = mutation and mutation.Name or ""

	reelTitle.Text = "МУТАЦИЯ ИДЁТ…"
	reelTitle.TextColor3 = Theme.Text
	rollStatus.Text = mutation
		and string.format("%s · цена ×%s", tostring(mutation.Name), tostring(mutation.Multiplier))
		or ""
	rollStatus.TextColor3 = Theme.TextDim
	rollSub.Text = used > 1
		and string.format("%d ленты — по одной на слот. Скины останутся в слотах.", used)
		or "Скины останутся в слотах после прокрута."
end

-- тикер: двигает все ленты; у каждого слота своя скорость (лёгкое смещение).
-- [BATCH44] Посадка считается ЗДЕСЬ ЖЕ, по времени: смещение ведёт себя как
-- 1 − (1 − p)^4 (Quart Out) от текущей точки до точной координаты указателя,
-- поэтому лента не «прыгает» и не дёргается — только плавно тормозит.
safeSpawn("тикер лент", function()
	local last = os.clock()
	while true do
		task.wait(0.016)
		local now = os.clock()
		local dt = math.clamp(now - last, 0, 0.1)
		last = now
		for _, lane in ipairs(reelLanes) do
			if lane.poolSize > 0 then
				local cycle = lane.poolSize * LANE_STEP
				if lane.landing then
					local p = math.clamp((now - lane.landStart) / lane.landDuration, 0, 1)
					local eased = 1 - (1 - p) * (1 - p) * (1 - p) * (1 - p)
					lane.offset = lane.landFrom + lane.landDelta * eased
					lane.strip.Position = UDim2.fromOffset(-(lane.offset % cycle), 0)
					if p >= 1 then
						lane.offset = lane.landFrom + lane.landDelta
						lane.strip.Position = UDim2.fromOffset(-(lane.offset % cycle), 0)
						lane.landing = false
						lane.spinning = false
					end
				elseif lane.spinning then
					lane.offset += lane.speed * dt
					lane.strip.Position = UDim2.fromOffset(-(lane.offset % cycle), 0)
				end
			end
		end
	end
end)

-- исход слота из ответа сервера (payload.Slots[i])
local function laneOutcome(result, slotIndex)
	if typeof(result.Slots) == "table" and typeof(result.Slots[slotIndex]) == "table" then
		local entry = result.Slots[slotIndex]
		return entry.Success == true, entry
	end
	-- страховка для старых ответов: один общий исход
	return result.Success == true, nil
end

-- [BATCH44] Плавная посадка каждой ленты на СВОЁМ результате слота.
-- Раньше лента сначала «переезжала» в конечную точку (скачок), а потом
-- доезжала твином — отсюда дёрганье. Теперь лента продолжает движение из
-- текущей точки и плавно тормозит по кривой до центра указателя.
local function landReels(result)
	local now = os.clock()
	for slotIndex = 1, Rules.MaxSlots do
		local lane = reelLanes[slotIndex]
		if lane.spinning and lane.poolSize > 0 then
			-- [BATCH46] исход слота ищем по индексу в запросе (lane.resultIndex):
			-- занятые мутированные слоты в прокруте не участвуют
			local success, entry = laneOutcome(result, lane.resultIndex or slotIndex)

			local pool = lanePool()
			local targetIndex = #pool -- последняя карточка — «Без мутации»
			if success and entry then
				for index, card in ipairs(pool) do
					if card.Kind == "mutation" and card.Mutation and card.Mutation.Id == entry.MutationId then
						targetIndex = index
						break
					end
				end
			end

			local cycle = lane.poolSize * LANE_STEP
			local viewWidth = lane.holder.AbsoluteSize.X
			if not viewWidth or viewWidth <= 0 then
				viewWidth = 480
			end
			local chipCenter = (targetIndex - 1) * LANE_STEP + LANE_STEP / 2
			local desired = ((chipCenter - viewWidth / 2) % cycle + cycle) % cycle

			local accent = (success and entry and entry.Color) or Theme.Border
			setLaneAccent(lane, accent, success and 0 or 0.45)

			-- лёгкая задержка по номеру слота: ленты встают по очереди
			local delay = (slotIndex - 1) * 0.12
			task.delay(delay, function()
				if not lane.spinning then
					return
				end
				local speed = math.max(400, lane.speed)
				local fromMod = lane.offset % cycle
				local base = (desired - fromMod) % cycle
				-- выбираем, добирать ли лишний круг: главное — успеть погасить
				-- скорость, поэтому дистанция не должна быть слишком короткой
				local delta, bestErr = base, math.abs(4 * base / speed - LANE_LAND_TARGET)
				for extra = 1, 2 do
					local candidate = base + cycle * extra
					local err = math.abs(4 * candidate / speed - LANE_LAND_TARGET)
					if err < bestErr then
						delta, bestErr = candidate, err
					end
				end
				lane.landFrom = lane.offset
				lane.landDelta = delta
				lane.landDuration = math.clamp(4 * delta / speed, LANE_LAND_MIN, LANE_LAND_MAX)
				lane.landStart = os.clock()
				lane.landing = true
			end)
		end
	end
end

-- ══════════════════════════════════════════════════════════════════════════
--  [BATCH49] КРАТКИЙ ИТОГ БЕЗ ОКНА «ПРОДОЛЖИТЬ»
--  Раньше после посадки лент открывалась панель «МУТАЦИЯ ВЫПАЛА ЧАСТИЧНО» с
--  обязательной кнопкой «ПРОДОЛЖИТЬ»: пока игрок её не нажмёт, клиент держал
--  state.showingResult = true и ничего не показывал/не перезапускал.
--  Теперь итог — лёгкая плашка, которая исчезает сама и ничего не блокирует:
--  слоты 1–3, «ЗАПУСТИТЬ», «ДОБАВИТЬ СКИН», «ЗАБРАТЬ» и автопрокрут работают
--  сразу после того, как ленты встали.
-- ══════════════════════════════════════════════════════════════════════════
local SUMMARY_SECONDS = 4.5        -- сколько висит краткий итог (ручной прокрут)
local SUMMARY_SECONDS_AUTO = 2.2   -- при автопрокруте — короче, чтобы не мешать
local summarySerial = 0

hideSummary = function()
	local existing = root and root:FindFirstChild("QuickSummary")
	if existing then
		existing:Destroy()
	end
end

local function showResultSummary(result)
	if typeof(result) ~= "table" then
		return
	end
	-- никакого ожидания клика: экран не блокируется
	state.animating = false
	state.showingResult = false
	hideSummary()

	local successTotal = tonumber(result.SuccessCount) or (result.Success == true and 1 or 0)
	local totalSlots = tonumber(result.TotalSlots)
		or (typeof(result.Slots) == "table" and #result.Slots or 0)
		or math.max(1, state.reelUsedLanes or 1)
	if totalSlots < 1 then
		totalSlots = math.max(1, state.reelUsedLanes or 1)
	end
	local anySuccess = successTotal > 0
	local headlineMutation = mutationById(result.MutationId)
	local accent = anySuccess and ((headlineMutation and headlineMutation.Color) or Theme.Success) or Theme.TextDim

	summarySerial += 1
	local token = summarySerial

	local frame = create("Frame", {
		Name = "QuickSummary",
		Size = UDim2.new(0, 560, 0, 104),
		Position = UDim2.new(0, 18, 0, 78),
		BackgroundColor3 = Theme.BgInput,
		BackgroundTransparency = 0.04,
		BorderSizePixel = 0,
		Active = false, -- клики проходят сквозь: карточки под плашкой доступны
		ZIndex = 30,
		Parent = root,
	}, {
		corner(12),
		stroke(accent, 1.5, 0.15),
	})

	create("TextLabel", {
		Name = "Headline",
		Size = UDim2.new(1, -24, 0, 16),
		Position = UDim2.fromOffset(12, 8),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBlack,
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = accent,
		Text = anySuccess
			and (successTotal >= totalSlots and "МУТАЦИЯ ВЫПАЛА" or "МУТАЦИЯ ВЫПАЛА ЧАСТИЧНО")
			or "БЕЗ МУТАЦИИ",
		ZIndex = 31,
		Parent = frame,
	})

	create("TextLabel", {
		Name = "Sub",
		Size = UDim2.new(1, -24, 0, 14),
		Position = UDim2.fromOffset(12, 26),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamMedium,
		TextSize = 10,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextColor3 = Theme.TextDim,
		Text = anySuccess
			and string.format("С мутацией: %d из %d слотов · мутированные скины остались в слотах — нажми на слот, чтобы забрать",
				successTotal, totalSlots)
			or string.format("Ни один слот не изменился · списано %s · можно запускать снова",
				fmtMoney(result.Fee or 0)),
		ZIndex = 31,
		Parent = frame,
	})

	-- ── строка на каждый слот: мутация или явное «Без мутации» ──
	-- номера берём с лент (у каждой свой слот); если лент уже нет — из ответа
	local lines = {}
	for slotIndex = 1, Rules.MaxSlots do
		local lane = reelLanes[slotIndex]
		if lane and lane.holder.Visible then
			local resultIndex = lane.resultIndex or slotIndex
			if typeof(result.Slots) ~= "table" or typeof(result.Slots[resultIndex]) == "table" then
				lines[#lines + 1] = {
					slot = visualSlotOf(resultIndex) or slotIndex,
					resultIndex = resultIndex,
				}
			end
		end
	end
	if #lines == 0 and typeof(result.Slots) == "table" then
		for index, entry in ipairs(result.Slots) do
			if typeof(entry) == "table" then
				lines[#lines + 1] = {
					slot = tonumber(entry.Slot) or index,
					resultIndex = index,
				}
			end
		end
	end

	local y = 46
	for _, line in ipairs(lines) do
		local success, entry = laneOutcome(result, line.resultIndex)
		local text, color
		if success and entry then
			text = string.format("Слот %d: %s · цена ×%s", line.slot,
				tostring(entry.MutationName or "мутация"), tostring(entry.Multiplier or 1))
			color = entry.Color or Theme.Success
		elseif typeof(entry) == "table" and entry.KeptMutation == true then
			-- [BATCH50] у скина уже была мутация, новая не выпала — старая цела
			text = string.format("Слот %d: без новой мутации · осталась %s", line.slot,
				tostring(entry.KeptMutationName or "прежняя"))
			color = colorFrom(entry.KeptMutationColor or entry.Color, Theme.TextDim)
		else
			text = string.format("Слот %d: Без мутации", line.slot)
			color = Theme.TextDim
		end
		create("TextLabel", {
			Name = "SlotResult",
			Size = UDim2.new(1, -24, 0, 14),
			Position = UDim2.fromOffset(12, y),
			BackgroundTransparency = 1,
			Font = Enum.Font.GothamBold,
			TextSize = 10,
			TextColor3 = color,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Text = text,
			ZIndex = 31,
			Parent = frame,
		})
		y += 15
	end

	-- плашка убирается сама — ничего нажимать не нужно
	-- (при автопрокруте короче: новый итог придёт уже через пару секунд)
	local lifeSeconds = state.autoEnabled == true and SUMMARY_SECONDS_AUTO or SUMMARY_SECONDS
	task.delay(lifeSeconds, function()
		if summarySerial == token then
			hideSummary()
		end
	end)
end

-- ── ненавязчивое уведомление о результате ────────────────────────────────
-- Живёт в PlayerGui (не в окне): видно, даже если машина закрыта и игрок
-- ушёл в другую зону. Цвет — цвет выпавшей мутации.
local toastSerial = 0
local function showToast(result)
	if typeof(result) ~= "table" then
		return
	end
	local success = result.Success == true
	-- [BATCH45] берём КОНКРЕТНЫЙ слот, где выпала мутация: в фоне нужно
	-- показать, какой именно скин что поймал (и его цвет)
	local slotHit = nil
	if typeof(result.Slots) == "table" then
		for _, slot in ipairs(result.Slots) do
			if typeof(slot) == "table" and slot.Success == true then
				slotHit = slot
				break
			end
		end
	end
	local mutation = mutationById(result.MutationId)
		or (slotHit and mutationById(slotHit.MutationId))
		or mutationById(state.selected)
	local accent = (slotHit and typeof(slotHit.Color) == "Color3" and slotHit.Color)
		or (mutation and mutation.Color)
		or (success and Theme.Success or Theme.Fail)
	local item = (typeof(result.Items) == "table" and result.Items[1]) or nil
	local skinName = (slotHit and slotHit.Name and tostring(slotHit.Name))
		or (item and tostring(item.Name))
		or "Скин"

	toastSerial += 1
	local toast = create("Frame", {
		Name = "MutationToast" .. toastSerial,
		Size = UDim2.fromOffset(330, 78),
		Position = UDim2.new(1, 350, 1, -300),
		BackgroundColor3 = Theme.BgCard,
		BorderSizePixel = 0,
		ZIndex = 60,
		Parent = playerGui,
	}, {
		corner(14),
		stroke(accent, 1.5, 0.1),
	})

	create("ImageLabel", {
		Name = "Icon",
		Size = UDim2.fromOffset(74, 52),
		Position = UDim2.fromOffset(12, 13),
		BackgroundTransparency = 1,
		ScaleType = Enum.ScaleType.Fit,
		ZIndex = 61,
		Parent = toast,
	})
	applySkinIcon(toast:FindFirstChild("Icon"), item or { Name = skinName })

	create("TextLabel", {
		Name = "Title",
		Size = UDim2.new(1, -104, 0, 16),
		Position = UDim2.fromOffset(94, 12),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBlack,
		TextSize = 12,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextColor3 = Theme.Text,
		Text = skinName,
		ZIndex = 61,
		Parent = toast,
	})

	create("TextLabel", {
		Name = "Mutation",
		Size = UDim2.new(1, -104, 0, 18),
		Position = UDim2.fromOffset(94, 30),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = accent,
		Text = (function()
			local count = tonumber(result.SuccessCount) or (success and 1 or 0)
			local total = tonumber(result.TotalSlots) or 1
			local mutationName = tostring((slotHit and slotHit.MutationName) or result.MutationName or "мутация")
			if count > 0 then
				if total > 1 then
					return string.format("→ %s (%d из %d)", mutationName, count, total)
				end
				return "→ " .. mutationName
			end
			return "Без мутации"
		end)(),
		ZIndex = 61,
		Parent = toast,
	})

	create("TextLabel", {
		Name = "Note",
		Size = UDim2.new(1, -104, 0, 14),
		Position = UDim2.fromOffset(94, 50),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamMedium,
		TextSize = 10,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = Theme.TextDim,
		Text = (function()
			local count = tonumber(result.SuccessCount) or (success and 1 or 0)
			if count <= 0 then
				return "скины возвращены"
			end
			local priceText = string.format("цена ×%s", tostring((slotHit and slotHit.Multiplier) or result.Multiplier or 1))
			if slotHit and slotHit.Slot then
				return string.format("слот %s · %s", tostring(slotHit.Slot), priceText)
			end
			return priceText
		end)(),
		ZIndex = 61,
		Parent = toast,
	})

	local target = UDim2.new(1, -350, 1, -300)
	toast.Position = UDim2.new(1, 350, 1, -300)
	TweenService:Create(toast, TweenInfo.new(0.28, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Position = target,
	}):Play()

	task.delay(6, function()
		if toast.Parent then
			local hide = TweenService:Create(toast, TweenInfo.new(0.25), {
				Position = UDim2.new(1, 350, 1, -300),
			})
			hide:Play()
			hide.Completed:Connect(function()
				toast:Destroy()
			end)
		end
	end)
end

-- ── [BATCH44] аккуратное уведомление автопрокрута ────────────────────────
-- Тот же стиль, что и тост результата, но с цветом ПОЙМАННОЙ мутации:
-- автостоп по цели, кончились деньги или все слоты уже с мутацией.
local function showAutoToast(payload)
	if typeof(payload) ~= "table" then
		return
	end
	local accent = typeof(payload.Color) == "Color3" and payload.Color or Theme.Text
	local reason = tostring(payload.Reason or "")
	local headline, line, note
	if reason == "Target" then
		headline = "АВТОСТОП · ЦЕЛЬ ПОЙМАНА"
		line = "→ " .. tostring(payload.TargetName or "мутация")
		note = string.format(
			"Скин «%s» · слот %s",
			tostring(payload.SkinName or "скин"),
			tostring(payload.Slot or "—")
		)
	elseif reason == "NoMoney" then
		headline = "АВТОПРОКРУТ ОСТАНОВЛЕН"
		line = "Не хватает денег на следующий прокрут"
		note = string.format("Нужно %s · на счету %s", fmtMoney(payload.Fee or 0), fmtMoney(payload.Money or 0))
	elseif reason == "NeedPickup" then
		-- [BATCH50] мутант ждёт забора в слоте — без него цикл не продолжить
		headline = "АВТОПРОКРУТ ОСТАНОВЛЕН"
		line = tostring(payload.Message or "Скины с мутацией ждут в слотах")
		note = "Забери их кликом по слоту и включи автопрокрут снова"
	elseif reason == "AllMutated" then
		headline = "АВТОПРОКРУТ ОСТАНОВЛЕН"
		line = tostring(payload.Message or "Нет скинов, доступных для прокрута")
		note = "Положи скины в слоты и включи автопрокрут снова"
	else
		return
	end

	toastSerial += 1
	local toast = create("Frame", {
		Name = "AutoToast" .. toastSerial,
		Size = UDim2.fromOffset(320, 66),
		Position = UDim2.new(1, 350, 0, 96),
		BackgroundColor3 = Theme.BgCard,
		BorderSizePixel = 0,
		ZIndex = 60,
		Parent = playerGui,
	}, {
		corner(14),
		stroke(accent, 1.5, 0.1),
		create("Frame", {
			Name = "AccentBar",
			Size = UDim2.new(0, 4, 1, -16),
			Position = UDim2.fromOffset(8, 8),
			BackgroundColor3 = accent,
			BorderSizePixel = 0,
			ZIndex = 61,
		}, { corner(2) }),
	})

	create("TextLabel", {
		Name = "Headline",
		Size = UDim2.new(1, -30, 0, 14),
		Position = UDim2.fromOffset(20, 10),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBlack,
		TextSize = 11,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = Theme.Text,
		Text = headline,
		ZIndex = 61,
		Parent = toast,
	})

	create("TextLabel", {
		Name = "Mutation",
		Size = UDim2.new(1, -30, 0, 18),
		Position = UDim2.fromOffset(20, 26),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextColor3 = accent,
		Text = line,
		ZIndex = 61,
		Parent = toast,
	})

	create("TextLabel", {
		Name = "Note",
		Size = UDim2.new(1, -30, 0, 14),
		Position = UDim2.fromOffset(20, 45),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamMedium,
		TextSize = 10,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextColor3 = Theme.TextDim,
		Text = note,
		ZIndex = 61,
		Parent = toast,
	})

	toast.Position = UDim2.new(1, 350, 0, 96)
	TweenService:Create(toast, TweenInfo.new(0.28, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Position = UDim2.new(1, -350, 0, 96),
	}):Play()

	task.delay(7, function()
		if toast.Parent then
			local hide = TweenService:Create(toast, TweenInfo.new(0.25), {
				Position = UDim2.new(1, 350, 0, 96),
			})
			hide:Play()
			hide.Completed:Connect(function()
				toast:Destroy()
			end)
		end
	end)
end

-- СТРАХОВКА: если сервер не ответил за отведённое время — снимаем блокировку
local function safeRollTimeout(token)
	local waitTime = math.max(8, (tonumber(Rules.AutorollSeconds) or 6) + 6)
	task.delay(waitTime, function()
		if state.rolling and state.rollToken == token then
			state.rolling = false
			state.animating = false
			for _, lane in ipairs(reelLanes) do
				lane.spinning = false
			end
			overlay.Visible = false
			rollStatus.Text = "СЕРВЕР НЕ ОТВЕТИЛ"
			rollSub.Text = "Попробуй ещё раз — скины вернутся сами."
			refreshSlots()
			safeSpawn("обновление состояния после таймаута", fetchState)
		end
	end)
end

-- ══════════════════════════════════════════════════════════════════════════
--  ЗАПУСК РОЛЛА
-- ══════════════════════════════════════════════════════════════════════════
-- ── [BATCH44] переключатель автопрокрута ────────────────────────────────
autoButton.MouseButton1Click:Connect(function()
	if not state.loaded then
		return
	end
	if #state.slots < Rules.MinSlots then
		autoStatusLabel.Text = "Сначала положи скин в слот"
		autoStatusLabel.TextColor3 = Theme.Fail
		return
	end
	state.autoEnabled = not state.autoEnabled
	if AutoRemote then
		AutoRemote:FireServer(state.autoEnabled, state.selected, table.clone(state.slots))
	end
	refreshAutoButton()
	if state.autoEnabled and not laneIsSpinning() and not state.showingResult then
		-- сервер уже запускает первый цикл — показываем ленты
		state.rolling = true
		startReelSpin(state.selected and mutationById(state.selected) or nil)
	end
end)

launchButton.MouseButton1Click:Connect(function()
	if state.rolling or not state.open then
		return
	end
	-- [BATCH44] цель автостопа необязательна: без выбора крутится любая
	local mutation = state.selected and mutationById(state.selected) or nil
	if mutation and table.find(state.unlocked, mutation.Id) == nil then
		mutation = nil
		state.selected = nil
		applyHeaderAccent(nil)
	end
	if #state.slots < Rules.MinSlots then
		return
	end

	state.rolling = true
	state.rollToken = (state.rollToken or 0) + 1
	local token = state.rollToken
	local uids = table.clone(state.slots)

	-- Ленты показываем сразу: скины уже лежат в слотах, а ответ сервера
	-- определит исход по каждому слоту отдельно.
	skinPicker.Visible = false
	hideSummary() -- [BATCH49] ручной прокрут начинается — прошлый итог снимаем
	startReelSpin(mutation)

	-- автопрокрут: освежаем слоты и цель на сервере перед ручным запуском
	if state.autoEnabled and AutoRemote then
		AutoRemote:FireServer(true, state.selected, table.clone(uids))
	end

	safeSpawn("запрос прокрута", function()
		local ok, result = pcall(function()
			return RollRemote:InvokeServer(mutation and mutation.Id or nil, uids)
		end)
		if state.rollToken ~= token then
			return
		end

		local function fail(title, text, sub)
			state.rolling = false
			for _, lane in ipairs(reelLanes) do
				lane.spinning = false
			end
			reelTitle.Text = title
			reelTitle.TextColor3 = Theme.Fail
			rollStatus.Text = text
			rollStatus.TextColor3 = Theme.Fail
			rollSub.Text = sub or ""
			refreshSlots()
			task.delay(2, function()
				if not state.rolling and not state.showingResult then
					clearOverlay()
				end
			end)
		end

		if not ok or typeof(result) ~= "table" then
			fail("СЕРВЕР НЕ ОТВЕТИЛ", "Скины не тронуты, попробуй ещё раз.")
			return
		end
		if result.Started ~= true then
			-- отказ валидации: скины остаются в слотах, деньги не списаны
			fail("ПРОКРУТ НЕ НАЧАТ", tostring(result.Message or "Ролл отклонён."), "Слоты и деньги не тронуты.")
			return
		end

		state.money = tonumber(result.Money) or state.money
		-- слоты НЕ очищаем: скины остаются на месте и после прокрута
		syncSlotCache()
		refreshAll()
		safeRollTimeout(token)
	end)
end)

-- ══════════════════════════════════════════════════════════════════════════
--  ЗАГРУЗКА СОСТОЯНИЯ
-- ══════════════════════════════════════════════════════════════════════════
local function applyState(newState)
	state.rebirths = tonumber(newState.Rebirths) or 0
	state.unlocked = newState.Unlocked or {}
	state.mutations = newState.Mutations or Config.Mutations
	state.money = tonumber(newState.Money) or state.money
	state.lastMutationId = tostring(newState.LastMutationId or "")
	state.fee = tonumber(newState.Fee) or state.fee
	if newState.Inventory then
		state.inventory = newState.Inventory
	end
	-- [BATCH46] скины с мутацией, ждущие забора в слотах машины
	if typeof(newState.PendingSlots) == "table" then
		applyPendingSlots(newState.PendingSlots)
	end
	state.loaded = newState.Loaded == true

	-- [AUTOROLL] Если ролл уже идёт на сервере — показываем его прогресс
	-- (окно могли закрыть, игрок мог выйти из круга или перезайти).
	syncSlotCache()

	-- ══════════════════════════════════════════════════════════════════════
	--  [BATCH48] СНАЧАЛА состояние автопрокрута: от него зависит, как
	--  показать ролл после повторного открытия окна (окно могли закрыть
	--  крестиком, игрок мог выйти из круга и вернуться).
	-- ══════════════════════════════════════════════════════════════════════
	if typeof(newState.AutoSpin) == "table" then
		state.autoEnabled = newState.AutoSpin.Enabled == true
		state.autoTarget = newState.AutoSpin.Target
		if state.autoEnabled and state.autoTarget then
			state.selected = state.autoTarget
		end
		refreshAutoButton()
	end

	-- [BATCH45] цель автостопа может быть не выбрана (Roll.MutationId = nil):
	-- ролл всё равно активен и его надо показать, когда окно открыли заново
	local rollActive = typeof(newState.Roll) == "table" and newState.Roll.Active == true
	if rollActive then
		local rollMutation = mutationById(newState.Roll.MutationId)
		state.rolling = true
		if state.open and not laneIsSpinning() and not state.showingResult then
			-- [BATCH48] окно открыли заново во время прокрута — поднимаем ленты
			startReelSpin(rollMutation)
		end
	elseif not state.animating and not state.showingResult then
		-- активного ролла нет: снимаем «зависшие» флаги и пустые ленты
		state.rolling = state.autoEnabled == true
		if state.open then
			clearOverlay()
		else
			overlay.Visible = false
		end
	end

	-- Результат, который игрок ещё не видел (перезаход / смена зоны)
	if typeof(newState.PendingResult) == "table" then
		showToast(newState.PendingResult)
	end

	rebirthLabel.Text = "Перерождений: " .. fmtNumber(state.rebirths)

	local lastMutation = mutationById(state.lastMutationId)
	if lastMutation then
		lastChipLabel.Text = "ПОСЛЕДНЯЯ УДАЧА: " .. lastMutation.Name
		lastChipLabel.TextColor3 = lastMutation.Color
		local lastStroke = lastChip:FindFirstChildOfClass("UIStroke")
		if lastStroke then
			lastStroke.Color = mixColor(Theme.Border, lastMutation.Color, 0.55)
		end
	else
		lastChipLabel.Text = "ПОСЛЕДНЯЯ УДАЧА: —"
		lastChipLabel.TextColor3 = Theme.TextDim
	end

	if state.selected and table.find(state.unlocked, state.selected) == nil then
		state.selected = nil
	end
	-- [BATCH44] цель автостопа по умолчанию НЕ выбрана: крутится любая мутация
	if not state.selected then
		applyHeaderAccent(nil)
	else
		applyHeaderAccent(mutationById(state.selected))
	end
	refreshAll()
end

-- живой баланс: подхватываем изменения leaderstats.Money, пока окно открыто
local moneyConnection = nil
local function watchMoney()
	local leaderstats = player:WaitForChild("leaderstats", 15)
	local moneyValue = leaderstats and leaderstats:WaitForChild("Money", 10)
	if not moneyValue then
		return
	end
	state.money = tonumber(moneyValue.Value) or 0
	if moneyConnection then
		moneyConnection:Disconnect()
	end
	moneyConnection = moneyValue:GetPropertyChangedSignal("Value"):Connect(function()
		state.money = tonumber(moneyValue.Value) or 0
		if state.open and not state.rolling then
			refreshSlots()
		end
	end)
end

-- [BATCH45] присваиваем forward-декларации (см. `local fetchState` выше),
-- чтобы ссылки ДО этого места (safeRollTimeout) получали рабочую функцию
function fetchState()
	local ok, newState = pcall(function()
		return GetRemote:InvokeServer()
	end)
	if ok and typeof(newState) == "table" then
		applyState(newState)
		return newState.Loaded == true
	end
	return false
end

-- ══════════════════════════════════════════════════════════════════════════
--  ОТКРЫТИЕ / ЗАКРЫТИЕ
-- ══════════════════════════════════════════════════════════════════════════
-- Состояние круга входа. Поля ровно те, что ждёт MutationMachineConfig.ZoneStep.
local zoneState = {
	wasInside = false,
	open = false,
	rolling = false,
	suppressUntilLeave = false, -- игрок сам закрыл окно, стоя в круге
	openedByZone = false,
	cooldownUntil = 0,
}

local function openWindow()
	if state.open then
		return
	end
	state.open = true

	-- ══════════════════════════════════════════════════════════════════════
	--  [BATCH48] Окно открывается ВСЕГДА — и во время ручного прокрута,
	--  и при включённом автопрокруте. Раньше вход в круг блокировался
	--  проверкой zone.rolling, и после закрытия окна игрок не мог вернуться.
	--  Если прокрут уже идёт — анимацию не сбрасываем: ленты продолжаются
	--  или перезапускаются по состоянию сервера в applyState.
	-- ══════════════════════════════════════════════════════════════════════
	if not state.rolling then
		-- слоты сохраняются между открытиями окна: игрок не собирает скины заново
		clearOverlay()
	end
	backdrop.Visible = true
	root.Visible = true

	backdrop.BackgroundTransparency = 1
	TweenService:Create(backdrop, TweenInfo.new(0.18), { BackgroundTransparency = Theme.BackdropTransparency }):Play()

	-- [BATCH51] окно 1000×660: старт анимации чуть меньше финального размера
	root.Size = UDim2.fromOffset(978, 646)
	TweenService:Create(root, TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Size = UDim2.fromOffset(1000, 660),
	}):Play()

	buildCardsIfNeeded()
	refreshAll()          -- слоты 1–3 из локального состояния
	refreshAutoButton()   -- «АВТОПРОКРУТ: ВКЛ/ВЫКЛ» без ожидания сервера
	watchMoney()

	safeSpawn("первичная загрузка состояния", function()
		if not fetchState() then
			-- данные ещё грузятся: повторяем мягко, максимум ~15 сек
			for _ = 1, 25 do
				task.wait(0.6)
				if not state.open then
					return
				end
				if fetchState() then
					return
				end
			end
		end
	end)
end

-- byZone = true, когда окно закрывает сам круг (игрок вышел).
-- Если игрок закрыл окно кнопкой/кликом по фону, стоя в круге, — помечаем
-- подавление: окно не откроется снова, пока он не выйдет из круга и не вернётся.
local function closeWindow(byZone)
	if not state.open then
		return
	end
	if not byZone and zoneState.wasInside then
		zoneState.suppressUntilLeave = true
	end
	zoneState.openedByZone = false
	state.open = false
	-- слоты НЕ очищаем: скины остаются в машине, пока игрок сам их не снимет
	-- [BATCH48] окно закрыли — гасим ТОЛЬКО визуал (ленты, панель итога),
	-- а state.rolling оставляем: прокрут продолжается на сервере. Иначе
	-- после закрытия оставались «зависшие» state.animating/state.showingResult
	clearOverlay()
	TweenService:Create(backdrop, TweenInfo.new(0.15), { BackgroundTransparency = 1 }):Play()
	TweenService:Create(root, TweenInfo.new(0.15), { Size = UDim2.fromOffset(890, 580) }):Play()
	task.delay(0.16, function()
		if not state.open then
			backdrop.Visible = false
			root.Visible = false
		end
	end)
end

closeButton.MouseButton1Click:Connect(function() closeWindow(false) end)
backdrop.MouseButton1Click:Connect(function() closeWindow(false) end)

-- Клавиши больше НЕ открывают машину: меню открывается только входом в круг
-- вокруг MutationModel или кликом/подсказкой E по самой модели.
-- Здесь остаётся единственное — закрыть окно по Escape.
UserInputService.InputBegan:Connect(function(input, processed)
	if processed then
		return
	end
	-- окно можно закрыть и во время автопрокрута: он идёт на сервере
	if input.KeyCode == Enum.KeyCode.Escape and state.open then
		closeWindow(false)
	end
end)

-- [AUTOROLL] Результат приходит с сервера отдельным событием.
-- [BATCH45] Обработчик живёт на уровне клиента (PlayerScripts), а не окна:
-- окно закрыто / игрок вне зоны — события всё равно обрабатываются, а тост
-- показывается в PlayerGui (не в скрываемом окне машины).
local autorollBound = false

local function onAutorollEvent(action, payload)
	-- [BATCH44] состояние автопрокрута с сервера (вкл/выкл, причина остановки)
	if action == "Auto" then
		if typeof(payload) ~= "table" then
			return
		end
		local wasEnabled = state.autoEnabled
		state.autoEnabled = payload.Enabled == true
		showAutoToast(payload)
		refreshAutoButton()
		if state.autoEnabled and not wasEnabled then
			-- окно открыто — показываем ленты; закрыто — просто ждём уведомлений
			if state.open and not laneIsSpinning() and not state.showingResult then
				state.rolling = true
				startReelSpin(state.selected and mutationById(state.selected) or nil)
			elseif not state.open then
				state.rolling = true
			end
		end
		if not state.autoEnabled and not state.resultPending then
			-- [BATCH49] автостоп: следующих циклов не будет, значит «КРУТИМ…»
			-- и висящие ленты надо снять немедленно (кроме случая, когда
			-- текущий прокрут реально идёт — тогда ждём его Result)
			local reason = tostring(payload.Reason or "")
			local waitingRoll = state.animating and reason == "Off"
			if state.rolling and not waitingRoll then
				state.rolling = false
				state.animating = false
				if state.open then
					clearOverlay()
				end
				refreshAll()
			end
		end
		return
	end
	if action ~= "Result" or typeof(payload) ~= "table" then
		return
	end
	state.rolling = false
	state.autorollEndsAt = nil
	state.lastMutationId = tostring(payload.LastMutationId or state.lastMutationId)
	state.lastResultAt = os.clock()

	-- ══════════════════════════════════════════════════════════════════════
	--  [BATCH46] Мутированные скины НЕ возвращаются в инвентарь: каждый
	--  остаётся в своём слоте и ждёт ручного забора. Обычные скины, как и
	--  раньше, продолжают участвовать в прокрутах.
	-- ══════════════════════════════════════════════════════════════════════
	local heldUids = {}
	if typeof(payload.Slots) == "table" then
		for _, slotResult in ipairs(payload.Slots) do
			if typeof(slotResult) == "table" and slotResult.Held == true and slotResult.HeldSlot then
				setHeld(slotResult.HeldSlot, slotResult)
				if slotResult.Uid then
					heldUids[tostring(slotResult.Uid)] = true
				end
			end
		end
	end
	if typeof(payload.PendingSlots) == "table" then
		applyPendingSlots(payload.PendingSlots)   -- точный снимок с сервера
	end
	local heldAll = heldUidSet()

	-- слоты остаются занятыми: сервер вернул скины под теми же uid
	-- (SlotUids — страховка, если инвентарь пересобрал элементы)
	if typeof(payload.SlotUids) == "table" then
		local kept = {}
		for index = 1, Rules.MaxSlots do
			local uid = payload.SlotUids[index]
			if uid ~= nil and tostring(uid) ~= "" then
				uid = tostring(uid)
				-- занятые (мутированные) в активный список не возвращаем
				if not heldUids[uid] and not heldAll[uid] then
					kept[#kept + 1] = uid
				end
			end
		end
		state.slots = kept
	end
	syncSlotCache()
	refreshSlots()
	refreshInventory()

	-- уведомление в цвете выпавшей мутации.
	-- [BATCH45] В фоне (автопрокрут + закрытое окно) промахи не показываем,
	-- чтобы не спамить: тост приходит только когда мутация реально выпала.
	local droppedCount = tonumber(payload.SuccessCount) or (payload.Success == true and 1 or 0)
	local inBackground = state.autoEnabled == true and not state.open
	if droppedCount > 0 or not inBackground then
		showToast(payload)
	end

	if state.open then
		-- каждая лента плавно встаёт на результат СВОЕГО слота
		landReels(payload)
		state.animating = true
		state.showingResult = false
		state.resultPending = true -- итог покажет отложенная задача ниже
		state.rolling = true -- пока ленты встают, запуск второй раз не нужен

		-- [BATCH49] ждём посадку лент (LANE_LAND_MAX + разбег по слотам) и СРАЗУ
		-- возвращаем управление: никакого окна «ПРОДОЛЖИТЬ» и клика не нужно
		task.delay(LANDING_TOTAL, function()
			state.resultPending = false
			if not state.open then
				clearOverlay()
				state.rolling = state.autoEnabled == true
				return
			end

			if state.autoEnabled == true then
				-- автопрокрут: не ждём клика — следующий цикл уже идёт на сервере
				showResultSummary(payload) -- сначала итог: ленты ещё известны
				clearOverlay()
				state.rolling = true
				state.animating = true
				startReelSpin(state.selected and mutationById(state.selected) or nil)
			else
				-- ручной прокрут: панель убираем сразу, слоты и кнопки свободны
				showResultSummary(payload) -- сначала итог: ленты ещё известны
				clearOverlay()
				state.rolling = false
				refreshAll()
			end
		end)
	else
		-- окно закрыто: панель рулетки не нужна, но автопрокрут на сервере
		-- продолжается — клиент остаётся «занятым», чтобы кнопка не врала
		clearOverlay()
		if state.autoEnabled == true then
			state.rolling = true
		end
	end

	-- подтягиваем инвентарь и деньги из кэша сессии CaseServer
	safeSpawn("обновление после результата", function()
		fetchState()
		syncSlotCache()
		refreshAll()
	end)
end

-- [BATCH45] Подключение обработчика: одно на весь клиент, с повторными
-- попытками, если ремоут появился позже (WaitForChild мог истечь).
bindAutorollEvents = function()
	if autorollBound or not AutorollRemote then
		return false
	end
	autorollBound = true
	AutorollRemote.OnClientEvent:Connect(onAutorollEvent)
	return true
end

if not bindAutorollEvents() then
	safeSpawn("подключение событий автопрокрута", function()
		for _ = 1, 60 do
			task.wait(1)
			if bindAutorollEvents() then
				print("[MutationMachine] Уведомления автопрокрута подключены.")
				return
			end
		end
		warn("[MutationMachine] Ремоут MutationMachine_Autoroll не появился — уведомления недоступны.")
	end)
end

-- Сервер может прислать "Open" (сейчас единственный триггер окна — вход в круг,
-- подсказка [E] и клик по машине отключены в Config.Open)
if WorldRemote then
	WorldRemote.OnClientEvent:Connect(function(action, payload)
		if action == "Open" then
			openWindow()
			fetchState()
		elseif action == "Accent" then
			state.lastMutationId = tostring(payload or "")
			local mutation = mutationById(state.lastMutationId)
			if mutation then
				subtitleLabel.Text = string.format("Последняя удача: %s", mutation.Name)
			end
		end
	end)
end

-- карточки строятся один раз, когда известно состояние
local cardsBuilt = false
buildCardsIfNeeded = function()
	if cardsBuilt then
		return
	end
	if #state.mutations == 0 then
		state.mutations = Config.Mutations
		state.unlocked = Config.GetUnlocked(state.rebirths)
	end
	for order, mutation in ipairs(state.mutations) do
		buildCard(mutation, order)
	end
	bindCards()
	cardsBuilt = true
end

buildCardsIfNeeded()
refreshAll()

-- ══════════════════════════════════════════════════════════════════════════
--  КРУГ ВХОДА НА ЗЕМЛЕ ВОКРУГ MutationModel
--  Сделан точно как у копилки (PiggyBankClient) и апгрейдера
--  (UpgraderFactoryClient): 64 тонких неоновых сегмента, каждый садится на пол
--  своим рейкастом, поэтому контур повторяет рельеф и не висит в воздухе и
--  не уходит под снег. Вход в круг открывает окно, выход — закрывает
--  (если открыл именно круг). Логика перехода — Config.ZoneStep.
-- ══════════════════════════════════════════════════════════════════════════
do
	local RunService = game:GetService("RunService")
	local zoneCfg = Config.Zone or {}
	if zoneCfg.Enabled == false then
		return
	end

	local modelName = Config.ModelName
	local count = math.max(12, math.floor(tonumber(zoneCfg.SegmentCount) or 64))
	local lift = tonumber(zoneCfg.SegmentLift) or 0.09
	local segmentHeight = 0.065
	local segmentThickness = 0.16
	local refreshInterval = math.max(0.25, tonumber(zoneCfg.RefreshInterval) or 1)
	local hysteresis = tonumber(zoneCfg.Hysteresis) or 0.5

	local center, radius, currentModel = nil, 0, nil
	local elapsed = 2
	local ringLogged = false
	local cachedAnchor = nil -- якорь фиксируем: круг не должен прыгать между деталями
	local ringErrorLogged = false

	-- Цвет контура = цвет последней удачной мутации (или первая мутация),
	-- чтобы круг жил в той же палитре, что и подсветка модели.
	local function accentColor()
		local mutation = state.lastMutationId and mutationById(state.lastMutationId) or nil
		mutation = mutation or Config.Mutations[1]
		return mutation.Glow or mutation.Color
	end

	local ring = Instance.new("Folder")
	ring.Name = "MutationMachineContour"
	ring.Parent = workspace

	local segments = {}
	for index = 1, count do
		local part = Instance.new("Part")
		part.Name = "Contour"
		part.Anchored = true
		part.CanCollide = false
		part.CanTouch = false
		part.CanQuery = false
		part.CastShadow = false
		part.Massless = true
		part.Material = Enum.Material.Neon
		part.Color = accentColor()
		part.Size = Vector3.new(segmentThickness, segmentHeight, segmentThickness)
		part.CFrame = CFrame.new(0, -1000, 0)
		part.Transparency = 1
		part.Parent = ring
		segments[index] = part
	end

	-- Подпись над машиной («МУТАЦИОННАЯ МАШИНА») по умолчанию ВЫКЛЮЧЕНА:
	-- у машины не должно быть ничего лишнего и светящегося. Включить —
	-- Config.WorldEffects.Label = true.
	local effectsCfg = Config.WorldEffects
	local SHOW_LABEL = typeof(effectsCfg) == "table" and effectsCfg.Label == true

	-- надпись как у копилки/апгрейдера: видна только вблизи
	local label = Instance.new("BillboardGui")
	label.Name = "MutationMachineLocalLabel"
	label.Size = UDim2.fromOffset(200, 42)
	label.AlwaysOnTop = true
	label.MaxDistance = 65
	label.Enabled = false
	label.Parent = playerGui

	local title = Instance.new("TextLabel")
	title.Size = UDim2.fromScale(1, 1)
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBlack
	title.Text = "МУТАЦИОННАЯ МАШИНА"
	title.TextColor3 = Color3.fromRGB(255, 220, 92)
	title.TextStrokeColor3 = Color3.fromRGB(38, 23, 5)
	title.TextStrokeTransparency = 0
	title.TextScaled = true
	title.Parent = label

	local function hideRing()
		center = nil
		radius = 0
		for _, part in ipairs(segments) do
			part.Transparency = 1
		end
	end

	local function updateRing()
		local model = workspace:FindFirstChild(modelName) or workspace:FindFirstChild(modelName, true)
		if not model or not (model:IsA("Model") or model:IsA("BasePart")) then
			currentModel = nil
			hideRing()
			label.Enabled = false
			return
		end
		currentModel = model

		local frame, size
		if model:IsA("Model") then
			local ok, boundingCFrame, boundingSize = pcall(function()
				return model:GetBoundingBox()
			end)
			if ok and boundingCFrame then
				frame, size = boundingCFrame, boundingSize
			else
				local part = model:FindFirstChildWhichIsA("BasePart", true)
				if not part then
					hideRing()
					label.Enabled = false
					return
				end
				frame, size = part.CFrame, part.Size
			end
		else
			frame, size = model.CFrame, model.Size
		end

		-- якорь надписи — самая крупная видимая деталь (как у копилки)
		local adornee, largest = nil, -1
		local function consider(part)
			-- Сначала класс, потом свойства: у Attachment/Highlight/ParticleEmitter
			-- нет Transparency, и «слепое» чтение роняет клиент.
			if not isVisibleBasePart(part) then
				return
			end
			local okMaterial, material = pcall(function()
				return part.Material
			end)
			if okMaterial and material == Enum.Material.Neon then
				return
			end
			local size3 = part.Size
			local volume = (size3.X or 0) * (size3.Y or 0) * (size3.Z or 0)
			if volume > largest then
				largest, adornee = volume, part
			end
		end
		if model:IsA("BasePart") then
			consider(model)
		else
			for _, part in ipairs(model:GetDescendants()) do
				consider(part)
			end
		end
		adornee = adornee or (model:IsA("BasePart") and model or model:FindFirstChildWhichIsA("BasePart", true))
		if adornee then
			label.Adornee = adornee
			local cf, sz = adornee.CFrame, adornee.Size
			local halfHeight = (math.abs(cf.RightVector.Y) * sz.X
				+ math.abs(cf.UpVector.Y) * sz.Y
				+ math.abs(cf.LookVector.Y) * sz.Z) / 2
			label.StudsOffsetWorldSpace = Vector3.new(0, halfHeight + 2.5, 0)
			label.Enabled = SHOW_LABEL
		else
			label.Enabled = false
		end

		-- Радиус: компактный, по ЯКОРНОЙ детали машины (Config.PickAnchor),
		-- а не по габариту всей модели. Серверные атрибуты принимаются только
		-- если они разумны и центр действительно у машины.
		local anchorPart = nil
		if cachedAnchor and cachedAnchor.Parent and cachedAnchor:IsDescendantOf(model) then
			anchorPart = cachedAnchor
		else
			-- якорь выбираем один раз и держимся за него, чтобы круг не прыгал
			cachedAnchor = Config.PickAnchor(model)
			anchorPart = cachedAnchor
		end
		anchorPart = anchorPart or adornee
		local anchorSize = anchorPart and anchorPart.Size or size
		local anchorPosition = Config.GetAnchorCenter(anchorPart)
			or (anchorPart and anchorPart.Position)
			or frame.Position
		local serverRadius = model:GetAttribute("MachineInteractRadius")
		local serverCenter = model:GetAttribute("MachineInteractCenter")
		local accepted
		radius, accepted = Config.ResolveRingRadius(anchorSize, anchorPosition, serverRadius, serverCenter)
		if not ringLogged then
			ringLogged = true
			print(string.format(
				"[MutationMachine] Круг: радиус %.1f, центр (%.0f, %.0f) — %s, якорь %s",
				radius, anchorPosition.X, anchorPosition.Z,
				accepted and "по серверным атрибутам" or "по модели",
				anchorPart and anchorPart.Name or "—"
				))
		end

		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		local exclusions = { model, ring }
		if player.Character then
			table.insert(exclusions, player.Character)
		end
		params.FilterDescendantsInstances = exclusions

		local startY = frame.Position.Y + size.Y / 2 + 8
		local rayLength = math.max(size.Y + 80, 100)
		local function floorAt(x, z)
			return workspace:Raycast(Vector3.new(x, startY, z), Vector3.new(0, -rayLength, 0), params)
		end

		local ground = floorAt(anchorPosition.X, anchorPosition.Z)
		if not ground then
			-- пола под самой машиной может не быть — берём пол под контуром
			ground = floorAt(anchorPosition.X + radius, anchorPosition.Z)
		end
		if not ground then
			hideRing()
			return
		end

		-- Центр круга — строго по якорной детали модели (основание машины).
		-- Никогда не берём центр габарита всей модели и не принимаем серверный
		-- центр, если он далеко от машины.
		local centerX, centerZ = anchorPosition.X, anchorPosition.Z
		if accepted and typeof(serverCenter) == "Vector3" then
			centerX, centerZ = serverCenter.X, serverCenter.Z
		end
		center = Vector3.new(centerX, ground.Position.Y, centerZ)

		local color = accentColor()
		local length = 2 * radius * math.sin(math.pi / count) + 0.04
		for index, part in ipairs(segments) do
			local angle = (index - 0.5) * 2 * math.pi / count
			local x = center.X + math.cos(angle) * radius
			local z = center.Z + math.sin(angle) * radius
			local hit = floorAt(x, z)
			if hit
				and hit.Normal.Y >= (zoneCfg.MinFloorNormalY or 0.45)
				and math.abs(hit.Position.Y - center.Y) <= (zoneCfg.MaxFloorStep or 8)
			then
				part.Color = color
				part.Size = Vector3.new(segmentThickness, segmentHeight, length)
				part.CFrame = CFrame.new(hit.Position + Vector3.new(0, lift, 0))
					* CFrame.Angles(0, -angle, 0)
				part.Transparency = zoneCfg.SegmentTransparency or 0.08
			else
				part.Transparency = 1
			end
		end
	end

	hideRing()

	RunService.Heartbeat:Connect(function(deltaTime)
		elapsed += deltaTime
		if elapsed >= refreshInterval then
			elapsed = 0
			-- Круг не должен исчезать из-за любой ошибки в расчёте декора:
			-- пересобираем внутри pcall и один раз пишем причину в Output.
			local okRing, ringError = pcall(updateRing)
			if not okRing and not ringErrorLogged then
				ringErrorLogged = true
				warn("[MutationMachine] Круг: " .. tostring(ringError))
			end
		end

		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")

		local active = false
		if center and currentModel and currentModel.Parent and root and humanoid and humanoid.Health > 0 then
			local delta = root.Position - center
			local horizontal = Vector2.new(delta.X, delta.Z).Magnitude
			active = horizontal <= radius + (zoneState.wasInside and hysteresis or 0)
				and delta.Y >= (zoneCfg.VerticalMin or -2)
				and delta.Y <= (zoneCfg.VerticalMax or 10)
		end

		zoneState.open = state.open
		zoneState.rolling = state.rolling -- только для информации

		-- ══════════════════════════════════════════════════════════════════
		--  [BATCH48] ВХОД В КРУГ БОЛЬШЕ НЕ БЛОКИРУЕТСЯ ПРОКРУТОМ.
		--  Было: Config.ZoneStep получал zone.rolling = true, ставил
		--  blocked = ... or zone.rolling и окно не открывалось. Теперь
		--  прокрут/автопрокрут на открытие не влияет вообще.
		--  Остались только две защиты: игрок сам закрыл окно крестиком
		--  (ждём выхода из круга) и антидребезг 0.6 с после выхода.
		-- ══════════════════════════════════════════════════════════════════
		local rolledNowInside = zoneState.rolling
		zoneState.rolling = false
		local actions = Config.ZoneStep(zoneState, active, os.clock())
		zoneState.rolling = rolledNowInside

		if actions.open then
			openWindow()
		elseif actions.close then
			closeWindow(true)
		end

		-- [BATCH48] страховка: игрок стоит в круге, окно закрыто, и сам он
		-- его не закрывал → окно обязано открыться, что бы ни решил ZoneStep
		if active
			and zoneState.wasInside
			and not state.open
			and not zoneState.suppressUntilLeave
			and not actions.close
			and os.clock() >= (zoneState.cooldownUntil or 0)
		then
			openWindow()
		end
	end)
end

print("[MutationMachine] Клиент готов")