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
	Size = UDim2.fromOffset(920, 600),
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
	Size = UDim2.new(0, 320, 1, -160),
	Position = UDim2.new(0, 586, 0, 78),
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
	Size = UDim2.new(1, 0, 0, 66),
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
		Size = UDim2.fromOffset(92, 66),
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
	slotFrames[index] = slot
end

-- ── деньги и комиссия ────────────────────────────────────────────────────
local feePanel = create("Frame", {
	Name = "Fee",
	Size = UDim2.new(1, 0, 0, 44),
	Position = UDim2.new(0, 0, 0, 92),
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
	Size = UDim2.new(1, 0, 0, 50),
	Position = UDim2.new(0, 0, 0, 144),
	BackgroundColor3 = Theme.BgCard2,
	BorderSizePixel = 0,
	AutoButtonColor = false,
	Font = Enum.Font.GothamBlack,
	TextSize = 16,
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
local invTitle = create("TextLabel", {
	Name = "InvTitle",
	Size = UDim2.new(1, 0, 0, 16),
	Position = UDim2.new(0, 0, 0, 202),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBold,
	TextSize = 11,
	TextColor3 = Theme.TextDim,
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "ТВОИ СКИНЫ БЕЗ МУТАЦИЙ",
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
	Text = "Пока нет скинов без мутации — открой кейс.",
	Parent = invList,
})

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
	Text = "Мутация ложится на все скины в слотах · комиссия 10% (мин. " .. fmtMoney(Rules.RollFeeMinimum or 0) .. ")",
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
	slots = {},          -- массив uid
	selected = nil,      -- id мутации
	money = 0,
	fee = 0,
	lastMutationId = "",
	cards = {},          -- [id] = { frame = ..., stroke = ..., ... }
	animating = false,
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
	return nil
end

-- ── «ДОСТУПНЫЙ СКИН» (то же условие, что на сервере) ────────────────────
-- В слоты можно брать только скин БЕЗ мутации и без «занятых» статусов:
-- не экипирован, не заблокирован, не выставлен на аукцион, не в обмене.
-- Сервер уже отдаёт отфильтрованный список (Available = true), но проверяем
-- и здесь: список в окне не должен показывать то, что сервер отклонит.
local function isItemAvailable(item)
	if typeof(item) ~= "table" then
		return false
	end
	if item.Available == false then
		return false
	end
	if item.Equipped == true or item.IsEquipped == true then
		return false
	end
	if item.Locked == true or item.IsLocked == true then
		return false
	end
	if item.OnAuction == true or item.IsOnAuction == true or item.Auctioned == true then
		return false
	end
	local auctionId = item.AuctionId
	if auctionId ~= nil and tostring(auctionId) ~= "" and tostring(auctionId) ~= "None" then
		return false
	end
	if item.InTrade == true or item.IsInTrade == true or item.TradeLock == true or item.Reserved == true then
		return false
	end
	local mutationId = tostring(item.MutationId or "None")
	if mutationId ~= "" and mutationId ~= "None" then
		return false
	end
	if (tonumber(item.MutationMultiplier) or 1) > 1.0001 then
		return false
	end
	return true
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

local function computeFee()
	local value = slotsValue()
	local minFee = tonumber(Rules.RollFeeMinimum) or 0
	local percentFee = math.floor(value * (tonumber(Rules.RollFeePercent) or 0) + 0.5)
	return math.max(minFee, percentFee)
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
local function refreshCards()
	for _, mutation in ipairs(state.mutations) do
		local entry = state.cards[mutation.Id]
		if entry then
			local unlocked = table.find(state.unlocked, mutation.Id) ~= nil
			entry.Unlocked = unlocked
			entry.Status.Text = unlocked and "ОТКРЫТО"
				or ("ЗАКРЫТО · " .. tostring(mutation.Rebirth) .. " перерожд.")
			entry.Status.TextColor3 = unlocked and mutation.Color or Theme.TextDim
			local isSelected = state.selected == mutation.Id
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
	for index = 1, Rules.MaxSlots do
		local slot = slotFrames[index]
		local uid = state.slots[index]
		local item = uid and itemByUid(uid) or nil
		local mutation = state.selected and mutationById(state.selected) or nil
		local accent = mutation and mutation.Color or Theme.Border

		if item then
			slot.Text = string.format("%s\n%s", item.Name, fmtMoney(item.Price))
			slot.TextColor3 = Theme.Text
			slot.BackgroundColor3 = Theme.BgCard2
			local strokeObj = slot:FindFirstChildOfClass("UIStroke")
			if strokeObj then
				strokeObj.Color = accent
				strokeObj.Thickness = 1.5
				strokeObj.Transparency = 0.2
			end
		else
			slot.Text = "ПУСТО\nнажми скин ниже"
			slot.TextColor3 = Theme.TextDim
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
	feeLabel.Text = string.format(
		"Комиссия за ролл (%.0f%%, мин. %s): %s",
		(Rules.RollFeePercent or 0) * 100,
		fmtMoney(Rules.RollFeeMinimum or 0),
		fmtMoney(state.fee)
	)
	moneyLabel.Text = "Баланс: " .. fmtMoney(state.money)

	local mutation = state.selected and mutationById(state.selected) or nil
	local canRoll = mutation ~= nil
		and #state.slots >= Rules.MinSlots
		and state.loaded
		and not state.rolling
		and (state.money >= state.fee)
		and table.find(state.unlocked, mutation.Id) ~= nil

	launchButton.AutoButtonColor = false
	launchButton.TextColor3 = canRoll and Theme.Text or Theme.TextDim
	launchButton.Text = state.rolling and "КРУТИМ…"
		or (mutation and not (table.find(state.unlocked, mutation.Id)) and "НУЖНО БОЛЬШЕ ПЕРЕРОЖДЕНИЙ")
		or (#state.slots < Rules.MinSlots and "ДОБАВЬ СКИН")
		or (state.money < state.fee and "НЕ ХВАТАЕТ ДЕНЕГ")
		or "ЗАПУСТИТЬ"
	launchButton.Active = canRoll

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

local function refreshInventory()
	for _, child in ipairs(invList:GetChildren()) do
		if child:IsA("TextButton") then
			child:Destroy()
		end
	end

	local shown = 0
	local availableTotal = 0
	for _, item in ipairs(state.inventory) do
		if isItemAvailable(item) then
			availableTotal += 1
		end
	end
	for _, item in ipairs(state.inventory) do
		-- только доступные и ещё не занятые текущими слотами
		if isItemAvailable(item) and not table.find(state.slots, item.Uid) then
			shown += 1
			local row = create("TextButton", {
				Name = "Item_" .. tostring(shown),
				LayoutOrder = shown,
				Size = UDim2.new(1, 0, 0, 34),
				BackgroundColor3 = Theme.BgCard2,
				BorderSizePixel = 0,
				AutoButtonColor = false,
				Text = "",
				Parent = invList,
			}, {
				corner(8),
				stroke(Theme.Border, 1, 0.55),
			})

			local rarityDot = create("Frame", {
				Size = UDim2.fromOffset(3, 20),
				Position = UDim2.fromOffset(6, 7),
				BackgroundColor3 = mutationById(state.selected or "") and mutationById(state.selected).Color or Theme.Border,
				BackgroundTransparency = 0.15,
				BorderSizePixel = 0,
				Parent = row,
			}, { corner(2) })

			create("TextLabel", {
				Size = UDim2.new(1, -96, 0, 14),
				Position = UDim2.fromOffset(14, 3),
				BackgroundTransparency = 1,
				Font = Enum.Font.GothamMedium,
				TextSize = 11,
				TextColor3 = Theme.Text,
				TextXAlignment = Enum.TextXAlignment.Left,
				TextTruncate = Enum.TextTruncate.AtEnd,
				Text = item.Name,
				Parent = row,
			})

			create("TextLabel", {
				Size = UDim2.new(1, -96, 0, 12),
				Position = UDim2.fromOffset(14, 18),
				BackgroundTransparency = 1,
				Font = Enum.Font.GothamMedium,
				TextSize = 9,
				TextColor3 = Theme.TextDim,
				TextXAlignment = Enum.TextXAlignment.Left,
				Text = string.format("%s · %s", tostring(item.WearShort or "FT"), tostring(item.Rarity or "")),
				Parent = row,
			})

			create("TextLabel", {
				Size = UDim2.fromOffset(74, 34),
				Position = UDim2.new(1, -78, 0, 0),
				BackgroundTransparency = 1,
				Font = Enum.Font.GothamBold,
				TextSize = 11,
				TextColor3 = Theme.Text,
				TextXAlignment = Enum.TextXAlignment.Right,
				Text = fmtMoney(item.Price),
				Parent = row,
			})

			local full = #state.slots >= Rules.MaxSlots
			row.AutoButtonColor = not full
			row.BackgroundTransparency = full and 0.35 or 0
			row.MouseButton1Click:Connect(function()
				if #state.slots >= Rules.MaxSlots then
					return
				end
				table.insert(state.slots, item.Uid)
				refreshInventory()
				refreshSlots()
			end)
		end
	end

	invEmpty.Visible = shown == 0
	if shown == 0 then
		invEmpty.LayoutOrder = 1
		if availableTotal == 0 then
			invEmpty.Text = "Нет доступных скинов: нужен скин без мутации, "
				.. "не экипированный, не на аукционе и не в обмене."
		else
			invEmpty.Text = string.format(
				"Все доступные скины уже в слотах (максимум %d). Нажми на слот, чтобы вернуть скин.",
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
	subtitleLabel.Text = string.format(
		"Твой выбор: %s · шанс %s · цена ×%s",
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
	state.selected = mutation.Id
	applyHeaderAccent(mutation)
	refreshAll()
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

-- клик по слоту — убрать скин
for index = 1, Rules.MaxSlots do
	slotFrames[index].MouseButton1Click:Connect(function()
		if state.rolling then
			return
		end
		if state.slots[index] then
			table.remove(state.slots, index)
			refreshInventory()
			refreshSlots()
		end
	end)
end

-- ══════════════════════════════════════════════════════════════════════════
--  ОВЕРЛЕЙ РОЛЛА
-- ══════════════════════════════════════════════════════════════════════════
local overlay = create("Frame", {
	Name = "RollOverlay",
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = Theme.Bg,
	BackgroundTransparency = 0.12,
	BorderSizePixel = 0,
	Visible = false,
	ZIndex = 20,
	Parent = root,
}, { corner(18) })

local reelHolder = create("Frame", {
	Name = "ReelHolder",
	Size = UDim2.fromOffset(760, 96),
	Position = UDim2.new(0.5, 0, 0.5, -70),
	AnchorPoint = Vector2.new(0.5, 0.5),
	BackgroundColor3 = Theme.BgCard,
	BorderSizePixel = 0,
	ClipsDescendants = true,
	ZIndex = 22,
	Parent = overlay,
}, {
	corner(14),
	stroke(Theme.Border, 1, 0.3),
})

local reelStrip = create("Frame", {
	Name = "Strip",
	Size = UDim2.fromOffset(0, 96),
	BackgroundTransparency = 1,
	ZIndex = 23,
	Parent = reelHolder,
}, {
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 0),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

local reelCenterLine = create("Frame", {
	Name = "CenterLine",
	Size = UDim2.new(0, 3, 0, 84),
	Position = UDim2.new(0.5, 0, 0.5, 0),
	AnchorPoint = Vector2.new(0.5, 0.5),
	BackgroundColor3 = Theme.Text,
	BackgroundTransparency = 0.35,
	BorderSizePixel = 0,
	ZIndex = 24,
	Parent = reelHolder,
}, { corner(2) })

local rollStatus = create("TextLabel", {
	Name = "Status",
	Size = UDim2.new(1, -40, 0, 30),
	Position = UDim2.new(0.5, 0, 0.5, 26),
	AnchorPoint = Vector2.new(0.5, 0.5),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBlack,
	TextSize = 18,
	TextColor3 = Theme.Text,
	Text = "МАШИНА РАБОТАЕТ…",
	ZIndex = 25,
	Parent = overlay,
})

local rollSub = create("TextLabel", {
	Name = "Sub",
	Size = UDim2.new(1, -40, 0, 18),
	Position = UDim2.new(0.5, 0, 0.5, 52),
	AnchorPoint = Vector2.new(0.5, 0.5),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamMedium,
	TextSize = 12,
	TextColor3 = Theme.TextDim,
	Text = "",
	ZIndex = 25,
	Parent = overlay,
})

local CHIP_WIDTH = 132
local CHIP_REPEAT = 4

local function buildReel()
	for _, child in ipairs(reelStrip:GetChildren()) do
		if child:IsA("Frame") then
			child:Destroy()
		end
	end
	local order = 0
	for repeatIndex = 1, CHIP_REPEAT do
		for _, mutation in ipairs(state.mutations) do
			order += 1
			local chip = create("Frame", {
				Name = "Chip" .. order,
				LayoutOrder = order,
				Size = UDim2.fromOffset(CHIP_WIDTH, 96),
				BackgroundColor3 = Theme.BgCard2,
				BackgroundTransparency = 0.55,
				BorderSizePixel = 0,
				ZIndex = 23,
				Parent = reelStrip,
			}, {
				create("UIGradient", {
					Rotation = 90,
					Color = ColorSequence.new({
						ColorSequenceKeypoint.new(0, mixColor(Theme.BgCard2, mutation.Color, 0.35)),
						ColorSequenceKeypoint.new(1, Theme.BgCard2),
					}),
				}),
			})

			create("TextLabel", {
				Size = UDim2.fromOffset(132, 40),
				Position = UDim2.fromOffset(0, 18),
				BackgroundTransparency = 1,
				Font = Enum.Font.GothamBold,
				TextSize = 26,
				TextColor3 = mutation.Color,
				Text = mutation.Icon or "✦",
				ZIndex = 23,
				Parent = chip,
			})

			create("TextLabel", {
				Size = UDim2.fromOffset(132, 16),
				Position = UDim2.fromOffset(0, 62),
				BackgroundTransparency = 1,
				Font = Enum.Font.GothamBold,
				TextSize = 10,
				TextColor3 = mutation.Color,
				Text = mutation.Name,
				TextTruncate = Enum.TextTruncate.AtEnd,
				ZIndex = 23,
				Parent = chip,
			})

			create("Frame", {
				Size = UDim2.new(0, 1, 0, 60),
				Position = UDim2.new(1, -1, 0.5, -30),
				BackgroundColor3 = Theme.Border,
				BackgroundTransparency = 0.4,
				BorderSizePixel = 0,
				ZIndex = 23,
				Parent = chip,
			})
		end
	end
	reelStrip.Size = UDim2.fromOffset(CHIP_WIDTH * order, 96)
end

local reelTween = nil

-- убрать оверлей и его временные элементы (после закрытия окна, перед новым роллом)
local function clearOverlay()
	for _, child in ipairs(overlay:GetChildren()) do
		if child.Name == "ResultItem" or child.Name == "Done" then
			child:Destroy()
		end
	end
	overlay.Visible = false
	state.animating = false
end

local function startReelAnimation(mutation)
	overlay.Visible = true
	rollStatus.Text = "МАШИНА РАБОТАЕТ…"
	rollStatus.TextColor3 = Theme.Text
	rollSub.Text = string.format("Шанс %s · цена ×%s", mutation.ChanceText, tostring(mutation.Multiplier))
	reelCenterLine.BackgroundColor3 = mutation.Color
	reelCenterLine.BackgroundTransparency = 0.15
	do
		local holderStroke = reelHolder:FindFirstChildOfClass("UIStroke")
		if holderStroke then
			holderStroke.Color = mixColor(Theme.Border, mutation.Color, 0.6)
			holderStroke.Thickness = 1
		end
	end

	buildReel()

	-- цель: копия выбранной мутации (не первая, чтобы проехало заметно)
	local targetIndex = 1
	local order = 0
	for repeatIndex = 1, CHIP_REPEAT do
		for _, item in ipairs(state.mutations) do
			order += 1
			if item.Id == mutation.Id and repeatIndex >= 2 then
				targetIndex = order
				break
			end
		end
		if targetIndex > 1 then
			break
		end
	end

	local holderWidth = reelHolder.AbsoluteSize.X
	if holderWidth <= 0 then
		holderWidth = 760
	end
	local finalX = -(targetIndex - 1) * CHIP_WIDTH - CHIP_WIDTH / 2 + holderWidth / 2
	reelStrip.Position = UDim2.fromOffset(0, 0)

	if reelTween then
		reelTween:Cancel()
	end
	local duration = math.max(0.8, tonumber(Rules.RollDuration) or 2.4)
	reelTween = TweenService:Create(
		reelStrip,
		TweenInfo.new(duration, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
		{ Position = UDim2.fromOffset(finalX, 0) }
	)
	reelTween:Play()
	state.animating = true
end

-- показ результата
local function showResult(result)
	state.animating = false
	local mutation = mutationById(result.MutationId) or mutationById(state.selected) or state.mutations[1]
	local success = result.Success == true
	local color = success and (mutation.Color or Theme.Success) or Theme.Fail

	overlay.Visible = true
	rollStatus.Text = success and "МУТАЦИЯ ПОЛУЧЕНА" or "НЕ УДАЛОСЬ"
	rollStatus.TextColor3 = success and (mutation.Color or Theme.Success) or Theme.Fail
	rollSub.Text = success
		and string.format("%s · цена ×%s", mutation.Name, tostring(result.Multiplier or mutation.Multiplier))
		or string.format("Скины возвращены, списана комиссия %s", fmtMoney(result.Fee or 0))

	-- перекрашиваем рамку ленты и линию
	local holderStroke = reelHolder:FindFirstChildOfClass("UIStroke")
	if holderStroke then
		holderStroke.Color = success and color or Theme.Fail
		holderStroke.Thickness = 2
	end
	reelCenterLine.BackgroundColor3 = success and (mutation.Color or Theme.Success) or Theme.Fail
	reelCenterLine.BackgroundTransparency = 0

	-- лёгкая вспышка рамки
	reelHolder.BackgroundColor3 = mixColor(Theme.BgCard, color, success and 0.32 or 0.16)
	TweenService:Create(reelHolder, TweenInfo.new(0.5), { BackgroundColor3 = Theme.BgCard }):Play()

	-- список скинов с новыми ценами (только при успехе)
	if success and typeof(result.Items) == "table" then
		local y = 96
		for _, item in ipairs(result.Items) do
			local row = create("TextLabel", {
				Name = "ResultItem",
				Size = UDim2.fromOffset(520, 18),
				Position = UDim2.new(0.5, 0, 0.5, y),
				AnchorPoint = Vector2.new(0.5, 0),
				BackgroundTransparency = 1,
				Font = Enum.Font.GothamMedium,
				TextSize = 12,
				TextColor3 = Theme.Text,
				Text = string.format("%s — %s", tostring(item.Name), fmtMoney(item.Price)),
				TextTransparency = 1,
				ZIndex = 25,
				Parent = overlay,
			})
			TweenService:Create(row, TweenInfo.new(0.3), { TextTransparency = 0 }):Play()
			y += 20
		end
	end

	-- кнопка «закрыть» оверлея
	local doneButton = create("TextButton", {
		Name = "Done",
		Size = UDim2.fromOffset(200, 42),
		Position = UDim2.new(0.5, 0, 1, -70),
		AnchorPoint = Vector2.new(0.5, 0),
		BackgroundColor3 = mixColor(Theme.BgCard2, color, 0.35),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Font = Enum.Font.GothamBlack,
		TextSize = 14,
		TextColor3 = Theme.Text,
		Text = "ПРОДОЛЖИТЬ",
		ZIndex = 26,
		Parent = overlay,
	}, {
		corner(12),
		stroke(color, 1.5, 0.15),
	})

	doneButton.MouseButton1Click:Connect(function()
		overlay.Visible = false
		doneButton:Destroy()
		for _, child in ipairs(overlay:GetChildren()) do
			if child.Name == "ResultItem" then
				child:Destroy()
			end
		end
		-- синхронизируем инвентарь с сервером
		task.spawn(function()
			local ok, newState = pcall(function()
				return GetRemote:InvokeServer()
			end)
			if ok and typeof(newState) == "table" and newState.Loaded then
				state.inventory = newState.Inventory or {}
				state.money = newState.Money or state.money
				state.slots = {}
				refreshAll()
			end
		end)
	end)
end

-- СТРАХОВКА: если сервер не ответил за отведённое время — снимаем блокировку
local function safeRollTimeout(token)
	task.delay(math.max(6, (tonumber(Rules.RollDuration) or 2.4) + 6), function()
		if state.rolling and state.rollToken == token then
			state.rolling = false
			state.animating = false
			overlay.Visible = false
			if reelTween then
				pcall(function()
					reelTween:Cancel()
				end)
			end
			rollStatus.Text = "СЕРВЕР НЕ ОТВЕТИЛ"
			rollSub.Text = "Попробуй ещё раз — скины не тронуты."
			refreshSlots()
		end
	end)
end

-- ══════════════════════════════════════════════════════════════════════════
--  ЗАПУСК РОЛЛА
-- ══════════════════════════════════════════════════════════════════════════
launchButton.MouseButton1Click:Connect(function()
	if state.rolling or not state.open then
		return
	end
	local mutation = state.selected and mutationById(state.selected) or nil
	if not mutation then
		return
	end
	if #state.slots < Rules.MinSlots then
		return
	end
	if table.find(state.unlocked, mutation.Id) == nil then
		return
	end

	state.rolling = true
	state.rollToken = (state.rollToken or 0) + 1
	local token = state.rollToken
	startReelAnimation(mutation)
	refreshSlots()
	safeRollTimeout(token)

	local startedAt = os.clock()
	local uids = table.clone(state.slots)

	task.spawn(function()
		local ok, result = pcall(function()
			return RollRemote:InvokeServer(mutation.Id, uids)
		end)
		if not ok or typeof(result) ~= "table" then
			state.rolling = false
			state.animating = false
			overlay.Visible = false
			rollSub.Text = "Соединение прервано, попробуй снова."
			refreshSlots()
			return
		end

		-- дождаться окончания анимации, чтобы показ был синхронным
		local minimum = math.max(0.8, tonumber(Rules.RollDuration) or 2.4)
		while os.clock() - startedAt < minimum do
			if state.rollToken ~= token then
				return
			end
			task.wait(0.05)
		end

		if state.rollToken ~= token then
			return
		end

		state.rolling = false
		state.slots = {}

		if result.Success then
			state.money = tonumber(result.Money) or state.money
			state.lastMutationId = result.LastMutationId or mutation.Id
			local lastWon = mutationById(state.lastMutationId)
			if lastWon then
				lastChipLabel.Text = "ПОСЛЕДНЯЯ УДАЧА: " .. lastWon.Name
				lastChipLabel.TextColor3 = lastWon.Color
				local lastStroke = lastChip:FindFirstChildOfClass("UIStroke")
				if lastStroke then
					lastStroke.Color = mixColor(Theme.Border, lastWon.Color, 0.55)
				end
			end
			if result.MutationId then
				applyHeaderAccent(mutationById(result.MutationId) or mutation)
			end
			-- забираем выигранные скины из локального списка
			local used = {}
			for _, item in ipairs(typeof(result.Items) == "table" and result.Items or {}) do
				used[tostring(item.Uid)] = true
			end
			local kept = {}
			for _, item in ipairs(state.inventory) do
				if not used[item.Uid] then
					kept[#kept + 1] = item
				end
			end
			state.inventory = kept
		else
			if result.Money then
				state.money = tonumber(result.Money) or state.money
			end
			if result.Message and result.Message ~= "" then
				rollSub.Text = tostring(result.Message)
			end
		end

		showResult(result)
		refreshAll()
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
	state.loaded = newState.Loaded == true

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
	if not state.selected then
		-- по умолчанию — самая высокая доступная мутация
		local best = nil
		for _, mutation in ipairs(state.mutations) do
			if table.find(state.unlocked, mutation.Id) then
				best = mutation
			end
		end
		if best then
			state.selected = best.Id
			applyHeaderAccent(best)
		end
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

local function fetchState()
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
	state.slots = {}
	clearOverlay()
	backdrop.Visible = true
	root.Visible = true

	backdrop.BackgroundTransparency = 1
	TweenService:Create(backdrop, TweenInfo.new(0.18), { BackgroundTransparency = Theme.BackdropTransparency }):Play()

	root.Size = UDim2.fromOffset(900, 588)
	TweenService:Create(root, TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Size = UDim2.fromOffset(920, 600),
	}):Play()

	buildCardsIfNeeded()
	refreshAll()
	watchMoney()

	task.spawn(function()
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
	state.slots = {}
	if not state.rolling then
		clearOverlay()
	end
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
	if input.KeyCode == Enum.KeyCode.Escape and state.open and not state.rolling then
		closeWindow(false)
	end
end)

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
		zoneState.rolling = state.rolling

		local actions = Config.ZoneStep(zoneState, active, os.clock())
		if actions.open then
			openWindow()
		elseif actions.close then
			closeWindow(true)
		end
	end)
end

print("[MutationMachine] Клиент готов")
