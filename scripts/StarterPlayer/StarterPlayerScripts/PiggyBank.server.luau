--[[
	PiggyBankClient.lua  (в проекте называется "PiggyBank")
	Тип: LocalScript
	Где лежит: StarterPlayer > StarterPlayerScripts
	Назначение: интерфейс копилки — до 6 скинов в банке, пассивный доход в час,
	кнопка «забрать доход», списки «в копилке» и «инвентарь», таймер цикла.
	Показ — по событию PiggyBankOpen от сервера (т.е. открывается при подходе к объекту-копилке).

	[FIX 20] Окно больше не остаётся пустым:
	  • окно рисует данные, даже если сервер ответил отказом/«данные грузятся»:
	    нет Bank в ответе — показываем предыдущее состояние, а не «—» и 0/6;
	  • Get повторяется автоматически, пока профиль не загрузился (до 8 раз);
	  • «далеко от копилки» — это подсказка в статусной строке, а не пустой UI;
	  • иконки: сначала общий атлас ReplicatedStorage.IconsAtlas (как Инвентарь
	    и Каталог кейсов), затем старая нарезка листа, затем символ оружия —
	    пустых квадратов нет;
	  • CasesData/ремоуты больше не блокируют запуск скрипта (WaitForChild с
	    таймаутом + аккуратная заглушка);
	  • круг у модели рисуется по геометрии сервера (атрибуты PiggyInteract*).
]]

-- Интерфейс копилки. Place as a LocalScript in StarterPlayer > StarterPlayerScripts.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- Единый модуль адаптации (масштаб, безопасные зоны, поворот экрана)
-- Модуль адаптации. Если его ещё не залили в ReplicatedStorage —
-- игра не должна падать: подставляем пустую заглушку.
local ResponsiveUI
do
	local mod = ReplicatedStorage:FindFirstChild("ResponsiveUI")
	if mod and mod:IsA("ModuleScript") then
		local ok, result = pcall(require, mod)
		ResponsiveUI = ok and result or nil
	end
	if not ResponsiveUI then
		ResponsiveUI = {
			Setup = function() end,
			Attach = function() end,
			ApplySafeArea = function() end,
			GetInfo = function() return {scale = 1} end,
			OnChanged = function() end,
		}
	end
end

local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
-- [FIX 20] Раньше здесь были WaitForChild без таймаута и require(CasesData).
-- Если объект не появился (сервер упал/переименовали) — скрипт молча висел
-- навсегда, и окно копилки не работало вообще.
local PiggyBankOpen = ReplicatedStorage:WaitForChild("PiggyBankOpen", 15)
local PiggyBankRequest = ReplicatedStorage:WaitForChild("PiggyBankRequest", 15)
if not PiggyBankOpen then
	warn("[PiggyBank] ReplicatedStorage.PiggyBankOpen не найден — окно не откроется по событию.")
elseif not PiggyBankRequest then
	warn("[PiggyBank] ReplicatedStorage.PiggyBankRequest не найден — данные копилки недоступны.")
end

local function safeRequire(name)
	local module = ReplicatedStorage:FindFirstChild(name)
	if not module or not module:IsA("ModuleScript") then
		return nil
	end
	local ok, result = pcall(require, module)
	if not ok then
		warn("[PiggyBank] не удалось загрузить " .. name .. ": " .. tostring(result))
		return nil
	end
	return result
end

local CasesData = safeRequire("CasesData")
local IconsAtlas = safeRequire("IconsAtlas")

local SHEET = "rbxassetid://79330220548847"
local CELL_SIZE = 80
local CASE_ROWS = {
	Starter = 1, Rifle = 2, Elite = 3, Cyberpunk = 4, Shadow = 5, Magma = 6,
	Toxic = 7, Syndicate = 8, Phantom = 9, Royale = 10, Abyss = 11, Immortal = 12,
}
local RARITY_COLORS = {
	["Ширпотреб"] = Color3.fromRGB(95, 145, 255),
	["Засекреченное"] = Color3.fromRGB(205, 91, 245),
	["Тайное"] = Color3.fromRGB(255, 91, 105),
	["Редкий предмет"] = Color3.fromRGB(255, 210, 75),
}
local GLASS = 0.34 -- прозрачность окон
local COLORS = {
	Background = Color3.fromRGB(14, 18, 28),
	Panel = Color3.fromRGB(23, 29, 43),
	PanelLight = Color3.fromRGB(32, 40, 58),
	Text = Color3.fromRGB(245, 247, 255),
	Muted = Color3.fromRGB(154, 166, 188),
	Gold = Color3.fromRGB(255, 198, 75),
	Green = Color3.fromRGB(93, 226, 153),
	Red = Color3.fromRGB(255, 102, 114),
	Blue = Color3.fromRGB(96, 168, 255),
}

local currentState = nil
local stateReceivedAt = 0
local opened = false
local busy = false
local timerToken = 0

local function formatMoney(value)
	local n = math.floor(tonumber(value) or 0)
	local s = tostring(n)
	local out = s:reverse():gsub("(%d%d%d)", "%1 "):reverse():gsub("^ ", "")
	return out .. "$"
end

local function formatLiveMoney(value)
	local n = math.max(0, tonumber(value) or 0)
	local whole = math.floor(n)
	local fraction = math.floor(((n - whole) * 1000) + 0.0001)
	local s = tostring(whole)
	local out = s:reverse():gsub("(%d%d%d)", "%1 "):reverse():gsub("^ ", "")
	return out .. string.format(".%03d$", fraction)
end

local function formatTime(seconds)
	seconds = math.max(0, math.floor(tonumber(seconds) or 0))
	local hours = math.floor(seconds / 3600)
	local minutes = math.floor((seconds % 3600) / 60)
	local secs = seconds % 60
	return string.format("%02d:%02d:%02d", hours, minutes, secs)
end

local function getSkinCell(item)
	if not CasesData or not item then return nil, nil end
	local function search(caseId)
		local case = CasesData.GetCaseById(caseId)
		if not case or not case.Items then return nil end
		for index, entry in ipairs(case.Items) do
			if entry.Name == item.Name then
				return CASE_ROWS[caseId], index
			end
		end
	end
	if item.CaseId then
		local row, column = search(item.CaseId)
		if row then return row, column end
	end
	for caseId in pairs(CASE_ROWS) do
		local row, column = search(caseId)
		if row then return row, column end
	end
	return nil, nil
end

local function create(className, properties, parent)
	local object = Instance.new(className)
	for key, value in pairs(properties or {}) do
		object[key] = value
	end
	object.Parent = parent
	return object
end

local function addCorner(object, radius)
	create("UICorner", {CornerRadius = UDim.new(0, radius or 10)}, object)
end

local function addStroke(object, color, thickness, transparency)
	create("UIStroke", {
		Color = color or Color3.fromRGB(72, 88, 116),
		Thickness = thickness or 1,
		Transparency = transparency or 0.25,
		-- The stroke is for the button/panel border, never for glyphs.
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, object)
end

local function makeLabel(parent, text, position, size, fontSize, color, bold)
	return create("TextLabel", {
		BackgroundTransparency = 1,
		Position = position,
		Size = size,
		Font = bold and Enum.Font.GothamBold or Enum.Font.GothamMedium,
		Text = text,
		TextSize = fontSize or 14,
		TextColor3 = color or COLORS.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Center,
		TextWrapped = false,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, parent)
end

local gui = create("ScreenGui", {
	Name = "PiggyBankGui",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	DisplayOrder = 95,
	Enabled = true,
}, playerGui)

-- Безопасные зоны (вырез экрана, панель Roblox)
ResponsiveUI.ApplySafeArea(gui)

local overlay = create("Frame", {
	Name = "Overlay",
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = Color3.new(0, 0, 0),
	BackgroundTransparency = 0.42,
	Visible = false,
	Active = true,
}, gui)

local panel = create("Frame", {
	Name = "MainPanel",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromScale(0.86, 0.88),
	BackgroundColor3 = COLORS.Background,
	BackgroundTransparency = GLASS,
	BorderSizePixel = 0,
}, overlay)
addCorner(panel, 20)
addStroke(panel, COLORS.Gold, 1.5, 0.18)
--[[ АДАПТАЦИЯ: MinSize (330,500) не влезал на телефон в ландшафте
	(например 780x360 — высота всего 360). Панель упиралась в минимум
	и вылезала за экран. Constraint снят, вместо него — расчёт от
	вьюпорта в applyResponsiveLayout. ]]

local header = create("Frame", {
	Name = "Header",
	Size = UDim2.new(1, 0, 0, 62),
	BackgroundColor3 = Color3.fromRGB(27, 34, 49),
	BorderSizePixel = 0,
}, panel)
addCorner(header, 18)
addStroke(header, Color3.fromRGB(68, 82, 110), 1, 0.45)

makeLabel(header, "КОПИЛКА", UDim2.fromOffset(18, 8), UDim2.new(1, -86, 0, 26), 21, COLORS.Gold, true)
makeLabel(header, "ПОЛОЖИ ДО 6 СКИНОВ И ПОЛУЧАЙ ПАССИВНЫЙ ДОХОД", UDim2.fromOffset(19, 35), UDim2.new(1, -92, 0, 17), 10, COLORS.Muted, true)

local closeButton = create("TextButton", {
	Name = "CloseButton",
	AnchorPoint = Vector2.new(1, 0.5),
	Position = UDim2.new(1, -12, 0.5, 0),
	Size = UDim2.fromOffset(40, 40),
	BackgroundColor3 = Color3.fromRGB(52, 58, 76),
	Text = "X",
	TextColor3 = COLORS.Text,
	TextSize = 26,
	Font = Enum.Font.GothamBold,
	AutoButtonColor = true,
	ZIndex = 5,
}, header)
addCorner(closeButton, 11)
addStroke(closeButton, Color3.fromRGB(115, 126, 154), 1, 0.35)

local statsFrame = create("Frame", {
	Name = "Stats",
	Position = UDim2.fromOffset(12, 72),
	Size = UDim2.new(1, -24, 0, 58),
	BackgroundTransparency = 1,
}, panel)

local function makeStatCard(name, title, xScale, widthScale, accent)
	local card = create("Frame", {
		Name = name,
		Position = UDim2.new(xScale, xScale > 0 and 4 or 0, 0, 0),
		Size = UDim2.new(widthScale, xScale == 0.666 and -4 or -6, 1, 0),
		BackgroundColor3 = COLORS.Panel,
		BorderSizePixel = 0,
	}, statsFrame)
	addCorner(card, 11)
	addStroke(card, accent, 1, 0.58)
	makeLabel(card, title, UDim2.fromOffset(11, 5), UDim2.new(1, -20, 0, 16), 9, COLORS.Muted, true)
	local value = makeLabel(card, "—", UDim2.fromOffset(11, 23), UDim2.new(1, -20, 0, 26), 15, accent, true)
	return value
end

local incomeValue = makeStatCard("Income", "ДОХОД В ЧАС", 0, 0.333, COLORS.Green)
local accruedValue = makeStatCard("Accrued", "НАКОПЛЕНО", 0.333, 0.333, COLORS.Gold)
local timerValue = makeStatCard("Timer", "ДО ОСТАНОВКИ", 0.666, 0.334, COLORS.Blue)

local collectButton = create("TextButton", {
	Name = "CollectButton",
	Position = UDim2.fromOffset(12, 138),
	Size = UDim2.new(1, -24, 0, 40),
	BackgroundColor3 = Color3.fromRGB(255, 200, 60),
	Text = "ЗАБРАТЬ ДОХОД",
	TextColor3 = Color3.fromRGB(18, 22, 32),
	TextSize = 14,
	TextStrokeTransparency = 1,
	Font = Enum.Font.GothamBold,
	AutoButtonColor = false,
}, panel)
addCorner(collectButton, 11)
addStroke(collectButton, Color3.fromRGB(255, 240, 170), 1.3, 0.25)

local statusLabel = makeLabel(panel, "Подойди к копилке и положи скины.", UDim2.fromOffset(14, 181), UDim2.new(1, -28, 0, 18), 10, COLORS.Muted, true)
statusLabel.TextXAlignment = Enum.TextXAlignment.Center

local function makeSection(name, title)
	local frame = create("Frame", {
		Name = name,
		BackgroundColor3 = COLORS.Panel,
		BorderSizePixel = 0,
		ClipsDescendants = true,
	}, panel)
	addCorner(frame, 14)
	addStroke(frame, Color3.fromRGB(68, 82, 110), 1, 0.45)

	local headerBar = create("Frame", {
		Name = "SectionHeader",
		Size = UDim2.new(1, 0, 0, 32),
		BackgroundColor3 = Color3.fromRGB(28, 35, 51),
		BorderSizePixel = 0,
	}, frame)

	local titleLabel = makeLabel(headerBar, title, UDim2.fromOffset(12, 0), UDim2.new(0.68, -12, 1, 0), 11, COLORS.Text, true)
	titleLabel.Name = "TitleLabel"

	local metaLabel = makeLabel(headerBar, "", UDim2.new(0.68, 0, 0, 0), UDim2.new(0.32, -12, 1, 0), 10, COLORS.Gold, true)
	metaLabel.Name = "MetaLabel"
	metaLabel.TextXAlignment = Enum.TextXAlignment.Right

	local scroll = create("ScrollingFrame", {
		Name = "List",
		Position = UDim2.fromOffset(8, 38),
		Size = UDim2.new(1, -16, 1, -46),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = Color3.fromRGB(108, 126, 160),
		CanvasSize = UDim2.new(0, 0, 0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
	}, frame)
	create("UIListLayout", {Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder}, scroll)
	return frame, scroll, titleLabel, metaLabel
end

local bankPanel, bankList, bankTitleLabel, bankMetaLabel = makeSection("BankPanel", "В КОПИЛКЕ • 0/6")
local inventoryPanel, inventoryList, invTitleLabel, invMetaLabel = makeSection("InventoryPanel", "ИНВЕНТАРЬ")

local function applyResponsiveLayout()
	local camera = workspace.CurrentCamera
	local viewport = camera and camera.ViewportSize or Vector2.new(1000, 700)
	local w, h = viewport.X, viewport.Y

	local headerH = 62

	if w < 640 then
		-- ОЧЕНЬ узкий экран (телефон в портрете): всё в одну колонку,
		-- панели делят высоту пополам вместо фиксированных отступов
		panel.Size = UDim2.new(1, -12, 1, -16)
		panel.Position = UDim2.fromScale(0.5, 0.5)

		local avail = h - headerH - 24
		local half = math.max(90, math.floor(avail * 0.44))

		bankPanel.Position = UDim2.new(0, 8, 0, headerH + 6)
		bankPanel.Size = UDim2.new(1, -16, 0, half)

		inventoryPanel.Position = UDim2.new(0, 8, 0, headerH + 12 + half)
		inventoryPanel.Size = UDim2.new(1, -16, 1, -(headerH + 20 + half))
	elseif w < 740 or UserInputService.TouchEnabled then
		-- телефон в ландшафте / планшет: короткие панели, высота от экрана
		panel.Size = UDim2.new(1, -16, 1, -20)

		local avail = h - headerH - 28
		local bankH = math.clamp(math.floor(avail * 0.42), 96, 192)

		bankPanel.Position = UDim2.new(0, 8, 0, headerH + 6)
		bankPanel.Size = UDim2.new(1, -16, 0, bankH)

		inventoryPanel.Position = UDim2.new(0, 8, 0, headerH + 12 + bankH)
		inventoryPanel.Size = UDim2.new(1, -16, 1, -(headerH + 20 + bankH))
	else
		-- десктоп: две колонки, как было
		panel.Size = UDim2.fromScale(0.86, 0.88)
		bankPanel.Position = UDim2.new(0, 12, 0, 203)
		bankPanel.Size = UDim2.new(0.49, -8, 1, -215)
		inventoryPanel.Position = UDim2.new(0.51, -4, 0, 203)
		inventoryPanel.Size = UDim2.new(0.49, -8, 1, -215)
	end
end
applyResponsiveLayout()
if workspace.CurrentCamera then
	workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(applyResponsiveLayout)
end

local function clearList(list)
	for _, child in ipairs(list:GetChildren()) do
		if child:IsA("GuiObject") and not child:IsA("UIListLayout") then
			child:Destroy()
		end
	end
end

-- [FIX 20] Символ оружия для самых «безнадёжных» предметов.
local function weaponGlyph(itemName)
	local name = tostring(itemName or ""):lower()
	if name:find("knife") or name:find("bayonet") or name:find("нож") or name:find("karambit") then
		return "🗡"
	end
	if name:find("glove") or name:find("hand wrap") or name:find("перчат") then
		return "🧤"
	end
	if name:find("awp") or name:find("ssg") or name:find("scar-20") or name:find("sniper") then
		return "🎯"
	end
	return "🔫"
end

local function addSkinImage(parent, item, position, size)
	local image = create("ImageLabel", {
		Name = "SkinImage",
		Position = position,
		Size = size,
		BackgroundColor3 = Color3.fromRGB(14, 18, 28),
		BorderSizePixel = 0,
		Image = SHEET,
		ScaleType = Enum.ScaleType.Fit,
	}, parent)
	addCorner(image, 8)

	-- [FIX 20] 1) общий атлас (тот же, что у Инвентаря и Каталога кейсов)
	local applied = false
	if IconsAtlas then
		local ok, res = pcall(function()
			return IconsAtlas.ApplySkin(image, item.Name, item.CaseId)
		end)
		applied = ok and res == true
		if not applied then
			local okAny, resAny = pcall(function()
				return IconsAtlas.ApplyAny(image, tostring(item.Name or ""), item.CaseId)
			end)
			applied = okAny and resAny == true
		end
	end

	-- 2) старая нарезка листа 80×80 (если атласа нет или скина в нём нет)
	if not applied then
		local row, column = getSkinCell(item)
		if row and column then
			image.Image = SHEET
			image.ImageRectOffset = Vector2.new((column - 1) * CELL_SIZE, (row - 1) * CELL_SIZE)
			image.ImageRectSize = Vector2.new(CELL_SIZE, CELL_SIZE)
			applied = true
		end
	end

	-- 3) совсем нет картинки — крупный символ оружия, а не пустой квадрат
	if not applied then
		image.Image = ""
		local glyph = create("TextLabel", {
			Name = "SkinGlyph",
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Font = Enum.Font.GothamBlack,
			TextScaled = true,
			Text = weaponGlyph(item.Name),
			TextColor3 = RARITY_COLORS[tostring(item.Rarity)] or COLORS.Blue,
			TextTransparency = 0.1,
		}, image)
		local pad = create("UIPadding", {
			PaddingTop = UDim.new(0, 8),
			PaddingBottom = UDim.new(0, 8),
			PaddingLeft = UDim.new(0, 8),
			PaddingRight = UDim.new(0, 8),
		}, glyph)
		pad.Name = "GlyphPadding"
	end
	return image
end

local function getItemDetails(item)
	local rarity = tostring(item.Rarity or "Без редкости")
	local mutation = tostring(item.MutationName or "")
	local multiplier = tonumber(item.MutationMultiplier) or 1
	if mutation == "" or mutation == "None" then
		if multiplier > 1 then mutation = "×" .. tostring(multiplier) else mutation = "" end
	else
		mutation = mutation .. " ×" .. tostring(multiplier)
	end
	local wear = tostring(item.WearShort or item.WearId or "")
	local details = rarity
	if wear ~= "" then details = details .. " • " .. wear end
	if mutation ~= "" then details = details .. " • " .. mutation end
	return rarity, details
end

local function makeItemRow(parent, item, index, actionText, actionCallback, accent)
	local row = create("Frame", {
		Name = "Item_" .. tostring(index),
		Size = UDim2.new(1, -4, 0, 60),
		BackgroundColor3 = COLORS.PanelLight,
		BorderSizePixel = 0,
		LayoutOrder = index,
	}, parent)
	addCorner(row, 10)
	addStroke(row, Color3.fromRGB(62, 76, 104), 1, 0.55)

	local rarity, detailText = getItemDetails(item)
	local rarityColor = RARITY_COLORS[rarity] or COLORS.Blue
	addSkinImage(row, item, UDim2.fromOffset(6, 6), UDim2.fromOffset(48, 48))

	makeLabel(row, tostring(item.Name or "Неизвестный скин"), UDim2.fromOffset(61, 6), UDim2.new(1, -154, 0, 18), 11, COLORS.Text, true)
	makeLabel(row, detailText, UDim2.fromOffset(61, 24), UDim2.new(1, -154, 0, 15), 9, rarityColor, false)
	makeLabel(row, formatMoney(item.Price), UDim2.fromOffset(61, 40), UDim2.new(1, -154, 0, 15), 10, COLORS.Gold, true)

	local button = create("TextButton", {
		Name = "ActionButton",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -8, 0.5, 0),
		Size = UDim2.fromOffset(80, 34),
		BackgroundColor3 = accent,
		Text = actionText,
		TextColor3 = Color3.fromRGB(255, 255, 255),
		TextSize = 10,
		Font = Enum.Font.GothamBold,
		AutoButtonColor = true,
	}, row)
	addCorner(button, 9)
	button.Activated:Connect(function()
		if not busy then actionCallback(item.Uid) end
	end)
	return row
end

local function makeEmptySlot(parent, index)
	local row = create("Frame", {
		Name = "EmptySlot_" .. tostring(index),
		Size = UDim2.new(1, -4, 0, 46),
		BackgroundColor3 = Color3.fromRGB(27, 34, 49),
		BorderSizePixel = 0,
		LayoutOrder = index,
	}, parent)
	addCorner(row, 10)
	addStroke(row, Color3.fromRGB(58, 70, 96), 1, 0.65)
	makeLabel(row, "＋  СЛОТ " .. tostring(index) .. "  •  Свободно", UDim2.fromOffset(12, 0), UDim2.new(1, -24, 1, 0), 10, COLORS.Muted, true)
end

local function updateSummary()
	if not currentState or not currentState.Bank then return end
	local bank = currentState.Bank
	local elapsed = math.max(0, os.clock() - stateReceivedAt)
	local earnedSeconds = math.min(elapsed, tonumber(bank.RemainingSeconds) or 0)
	local accrued = (tonumber(bank.Accrued) or 0) + (tonumber(bank.IncomePerHour) or 0) * earnedSeconds / 3600
	local remaining = math.max(0, (tonumber(bank.RemainingSeconds) or 0) - elapsed)

	incomeValue.Text = formatMoney(bank.IncomePerHour) .. "/ч"
	accruedValue.Text = formatLiveMoney(accrued)

	if bank.CycleStartedAt and bank.CycleStartedAt > 0 then
		timerValue.Text = remaining <= 0 and "СТОП" or formatTime(remaining)
	else
		timerValue.Text = "ОЖИДАНИЕ"
	end

	if math.floor(accrued) > 0 then
		collectButton.Text = "ЗАБРАТЬ " .. formatMoney(accrued)
		collectButton.BackgroundColor3 = Color3.fromRGB(255, 200, 60)
		collectButton.TextColor3 = Color3.fromRGB(18, 22, 32)
		collectButton.Active = true
	else
		collectButton.Text = "ЗАБРАТЬ ДОХОД  •  0$"
		collectButton.BackgroundColor3 = Color3.fromRGB(46, 54, 72)
		collectButton.TextColor3 = Color3.fromRGB(178, 190, 212)
		collectButton.Active = false
	end
end

local requestState


-- [FIX 20] Сколько раз пробуем получить данные, если профиль ещё грузится.
local GET_RETRY_LIMIT = 8
local getRetries = 0

-- Статусная строка: сначала «рядом ли игрок», потом сообщение сервера.
local function applyAccessHint()
	if not currentState then return end
	if currentState.Near == false then
		if currentState.ZoneOk == false then
			statusLabel.Text = "Копилка доступна со второй зоны — открой её в меню зон."
		else
			statusLabel.Text = "Ты не у копилки: списки и доход видны, а положить/забрать скин можно рядом с ней."
		end
		statusLabel.TextColor3 = COLORS.Muted
		return
	end
	if currentState.Loaded == false then
		statusLabel.Text = "Загружаем данные профиля…"
		statusLabel.TextColor3 = COLORS.Muted
		return
	end
	if type(currentState.Message) == "string" and currentState.Message ~= "" then
		statusLabel.Text = currentState.Message
		statusLabel.TextColor3 = currentState.Success and COLORS.Green or COLORS.Red
	end
end

local function render(response)
	if typeof(response) ~= "table" then return end

	-- [FIX 20] Раньше здесь стояло `if not response.Bank then return end`:
	-- любой ответ без Bank (в том числе «Подойди ближе…») навсегда оставлял
	-- окно с «—», «0/6» и пустым инвентарём. Теперь чего нет в ответе —
	-- берём из прошлого состояния.
	local bank = response.Bank or (currentState and currentState.Bank)
	local inventory = response.Inventory or (currentState and currentState.Inventory) or {}
	if not bank then return end

	currentState = {
		Bank = bank,
		Inventory = inventory,
		Near = response.Near,
		ZoneOk = response.ZoneOk,
		Loaded = response.Loaded,
		Success = response.Success,
		Message = response.Message,
	}
	stateReceivedAt = os.clock()
	clearList(bankList)
	clearList(inventoryList)

	local bankItems = bank.Items or {}
	local bankSum = 0
	for _, item in ipairs(bankItems) do
		bankSum += math.max(0, tonumber(item.Price) or 0)
	end
	bankTitleLabel.Text = "В КОПИЛКЕ • " .. tostring(#bankItems) .. "/6"
	bankMetaLabel.Text = formatMoney(bankSum)

	for slot = 1, 6 do
		local item = bankItems[slot]
		if item then
			makeItemRow(bankList, item, slot, "ЗАБРАТЬ", function(uid)
				requestState("Withdraw", uid)
			end, Color3.fromRGB(76, 106, 152))
		else
			makeEmptySlot(bankList, slot)
		end
	end

	local invSum = 0
	for _, item in ipairs(inventory) do
		invSum += math.max(0, tonumber(item.Price) or 0)
	end
	invTitleLabel.Text = "ИНВЕНТАРЬ • " .. tostring(#inventory)
	invMetaLabel.Text = formatMoney(invSum)

	if #inventory == 0 then
		local empty = makeLabel(inventoryList, "Инвентарь пуст — открой кейс, чтобы положить скин в копилку.", UDim2.fromOffset(10, 10), UDim2.new(1, -20, 0, 38), 10, COLORS.Muted, false)
		empty.TextWrapped = true
	else
		for index, item in ipairs(inventory) do
			makeItemRow(inventoryList, item, index, "ПОЛОЖИТЬ", function(uid)
				requestState("Deposit", uid)
			end, Color3.fromRGB(58, 134, 92))
		end
	end
	updateSummary()
	applyAccessHint()
end

requestState = function(action, uid)
	if busy then return end

	if not PiggyBankRequest then
		statusLabel.Text = "Сервер копилки не загрузился — окно только для просмотра."
		statusLabel.TextColor3 = COLORS.Red
		return
	end

	busy = true
	collectButton.Active = false
	local ok, response = pcall(function()
		return PiggyBankRequest:InvokeServer(action, uid)
	end)
	busy = false

	if not ok or typeof(response) ~= "table" then
		statusLabel.Text = "Не удалось связаться с копилкой. Попробуй ещё раз."
		statusLabel.TextColor3 = COLORS.Red
		warn("[PiggyBank] запрос '" .. tostring(action) .. "' не выполнен: " .. tostring(response))
		return
	end

	-- Профиль ещё грузится — тихо повторяем Get, чтобы окно заполнилось само.
	if response.Loaded == false and action == "Get" and opened and getRetries < GET_RETRY_LIMIT then
		getRetries += 1
		render(response)
		applyAccessHint()
		task.delay(0.7, function()
			if opened then requestState("Get") end
		end)
		return
	end
	if action == "Get" then getRetries = 0 end

	render(response)
	applyAccessHint()
end

local function closeBank()
	if not opened then return end
	opened = false
	timerToken += 1
	overlay.Visible = false
end

collectButton.Activated:Connect(function()
	if busy then return end
	local bank = currentState and currentState.Bank
	if not bank then return end
	local elapsed = math.min(math.max(0, os.clock() - stateReceivedAt), tonumber(bank.RemainingSeconds) or 0)
	local estimated = (tonumber(bank.Accrued) or 0) + (tonumber(bank.IncomePerHour) or 0) * elapsed / 3600
	if math.floor(estimated) >= 1 then
		requestState("Collect")
	end
end)

closeButton.Activated:Connect(closeBank)

UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if opened and not gameProcessed and input.KeyCode == Enum.KeyCode.Escape then
		closeBank()
	end
end)

overlay.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		local position = input.Position
		local objects = playerGui:GetGuiObjectsAtPosition(position.X, position.Y)
		local insidePanel = false
		for _, object in ipairs(objects) do
			if object == panel or object:IsDescendantOf(panel) then
				insidePanel = true
				break
			end
		end
		if not insidePanel then
			closeBank()
		end
	end
end)

local function openBank()
	opened = true
	overlay.Visible = true
	panel.Position = UDim2.fromScale(0.5, 0.55)
	panel.BackgroundTransparency = GLASS + 0.1
	TweenService:Create(panel, TweenInfo.new(0.18, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
		Position = UDim2.fromScale(0.5, 0.5),
		BackgroundTransparency = GLASS,
	}):Play()
	statusLabel.Text = "Загружаем копилку..."
	statusLabel.TextColor3 = COLORS.Muted
	getRetries = 0
	requestState("Get")
	timerToken += 1
	local myToken = timerToken
	task.spawn(function()
		while opened and timerToken == myToken do
			task.wait(0.1)
			if opened and timerToken == myToken then updateSummary() end
		end
	end)
end

if PiggyBankOpen then
	PiggyBankOpen.OnClientEvent:Connect(function()
		if not opened then openBank() end
	end)
end


-- Тонкий контур вокруг модели без заливки. Создаётся только для этого игрока.
do
	local RunLoop = game:GetService("RunService")
	local modelName, promptName = "PiggyBankModel", "OpenPiggyBankPrompt"
	local color = Color3.fromRGB(255, 198, 75)
	local count, margin = 64, 2
	local zoneRequired = 2
	local inside, center, radius, currentModel = false, nil, 0, nil
	local elapsed = 2
	local ring = Instance.new("Folder")
	ring.Name = "PiggyBankContour"
	ring.Parent = workspace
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
		part.Color = color
		part.Transparency = 1
		part.Parent = ring
		segments[i] = part
	end
	local label = Instance.new("BillboardGui")
	label.Name = "PiggyBankLocalLabel"
	label.Size = UDim2.fromOffset(160, 42)
	label.AlwaysOnTop = true
	label.MaxDistance = 65
	label.Enabled = false
	label.Parent = playerGui
	local title = Instance.new("TextLabel")
	title.Size = UDim2.fromScale(1, 1)
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBlack
	title.Text = "КОПИЛКА"
	title.TextColor3 = Color3.fromRGB(255, 220, 92)
	title.TextStrokeColor3 = Color3.fromRGB(38, 23, 5)
	title.TextStrokeTransparency = 0
	title.TextScaled = true
	title.Parent = label
	local function hide()
		center = nil
		for _, part in ipairs(segments) do part.Transparency = 1 end
	end
	local function updateRing()
		local model = workspace:FindFirstChild(modelName)
		if not model or not (model:IsA("Model") or model:IsA("BasePart")) then
			currentModel = nil
			hide()
			label.Enabled = false
			return
		end
		currentModel = model
		local prompt = model:FindFirstChild(promptName, true)
		if prompt and prompt:IsA("ProximityPrompt") then prompt.Enabled = false end
		local frame, size
		if model:IsA("Model") then frame, size = model:GetBoundingBox()
		else frame, size = model.CFrame, model.Size end
		local oldLabel = model:FindFirstChild("PiggyBankName")
		if oldLabel and oldLabel:IsA("BillboardGui") then oldLabel.Enabled = false end
		-- Границы всей модели иногда включают разлетевшиеся детали и сдвигают
		-- надпись в сторону. Привязываем её к самой крупной видимой детали.
		local adornee, largest = nil, -1
		local function consider(part)
			if part:IsA("BasePart") and part.Transparency < 0.9 and part.Material ~= Enum.Material.Neon then
				local v = part.Size.X * part.Size.Y * part.Size.Z
				if v > largest then largest, adornee = v, part end
			end
		end
		if model:IsA("BasePart") then consider(model)
		else
			for _, part in ipairs(model:GetDescendants()) do consider(part) end
		end
		adornee = adornee or (model:IsA("BasePart") and model or model:FindFirstChildWhichIsA("BasePart", true))
		if adornee then
			label.Adornee = adornee
			-- Верх повёрнутой детали в мировых координатах.
			local cf, sz = adornee.CFrame, adornee.Size
			local halfHeight = (math.abs(cf.RightVector.Y) * sz.X + math.abs(cf.UpVector.Y) * sz.Y + math.abs(cf.LookVector.Y) * sz.Z) / 2
			label.StudsOffsetWorldSpace = Vector3.new(0, halfHeight + 2.5, 0)
			label.Enabled = true
		else label.Enabled = false end
		-- [FIX 20] Радиус и центр берём из атрибутов, которые публикует сервер
		-- (PiggyInteractCenter / PiggyInteractRadius). Раньше клиент считал круг
		-- сам по GetBoundingBox(), а сервер — по PrimaryPart/хардкоду, и окно
		-- открывалось там, где сервер считал игрока «далеко».
		local serverRadius = model:GetAttribute("PiggyInteractRadius")
		local serverCenter = model:GetAttribute("PiggyInteractCenter")
		radius = math.clamp(math.sqrt(size.X * size.X + size.Z * size.Z) / 2 + margin, 16, 60)
		if type(serverRadius) == "number" and serverRadius > 0 then
			radius = math.clamp(serverRadius, 8, 80)
		end
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		local exclusions = {model, ring}
		if player.Character then table.insert(exclusions, player.Character) end
		params.FilterDescendantsInstances = exclusions
		local startY = frame.Position.Y + size.Y / 2 + 8
		local rayLength = math.max(size.Y + 80, 100)
		local function floorAt(x, z)
			return workspace:Raycast(Vector3.new(x, startY, z), Vector3.new(0, -rayLength, 0), params)
		end
		local ground = floorAt(frame.Position.X, frame.Position.Z)
		-- Пол под самой моделью может отсутствовать: используем пол под контуром.
		if not ground then ground = floorAt(frame.Position.X + radius, frame.Position.Z) end
		if not ground then hide(); return end
		local centerX, centerZ = frame.Position.X, frame.Position.Z
		if typeof(serverCenter) == "Vector3" then
			centerX, centerZ = serverCenter.X, serverCenter.Z
		end
		center = Vector3.new(centerX, ground.Position.Y, centerZ)
		local length = 2 * radius * math.sin(math.pi / count) + 0.04
		for i, part in ipairs(segments) do
			local angle = (i - 0.5) * 2 * math.pi / count
			local x = center.X + math.cos(angle) * radius
			local z = center.Z + math.sin(angle) * radius
			local hit = floorAt(x, z)
			if hit and hit.Normal.Y >= 0.45 and math.abs(hit.Position.Y - center.Y) <= 8 then
				part.Size = Vector3.new(0.16, 0.065, length)
				part.CFrame = CFrame.new(hit.Position + Vector3.new(0, 0.09, 0)) * CFrame.Angles(0, -angle, 0)
				part.Transparency = 0.08
			else
				part.Transparency = 1
			end
		end

	end
	hide()
	RunLoop.Heartbeat:Connect(function(dt)
		elapsed += dt
		if elapsed >= 1 then elapsed = 0; updateRing() end
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local allowed = zoneRequired == 0 or (tonumber(player:GetAttribute("UnlockedZone")) or 1) >= zoneRequired
		local active = false
		if center and currentModel and currentModel.Parent and root and humanoid and humanoid.Health > 0 and allowed then
			local delta = root.Position - center
			local horizontal = Vector2.new(delta.X, delta.Z).Magnitude
			active = horizontal <= radius + (inside and 0.5 or 0) and delta.Y >= -2 and delta.Y <= 10
		end
		if active ~= inside then
			inside = active
			if inside then
				task.spawn(function() if inside then if not opened then openBank() end end end)
			else
				closeBank()
			end
		end
	end)
end
