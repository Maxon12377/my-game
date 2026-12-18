--[[
	CashUpgradeTreeClient.client.luau (StarterPlayer > StarterPlayerScripts > LocalScript)
	Интерактивное локализованное дерево прокачки за деньги.
	Узлы и связи создаются один раз; смена языка/уровней обновляет UI на месте.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local Config = require(ReplicatedStorage:WaitForChild("CashUpgradeTreeConfig"))
local ICON_ATLAS_IMAGE = "rbxassetid://125642560475897"
local ICON_CELL_SIZE = 256
local LOCK_ICON_CELL = { Column = 4, Row = 3 }
local Request = ReplicatedStorage:WaitForChild("CashUpgradeTreeRequest", 20)
local Sync = ReplicatedStorage:WaitForChild("CashUpgradeTreeSync", 20)
if not Request or not Request:IsA("RemoteFunction") or not Sync or not Sync:IsA("RemoteEvent") then
	warn("[CashUpgradeTreeClient] Tree remotes are missing or have the wrong class")
	return
end

local TEXT = {
	ru = {
		title = "ВЕТКА ПРОКАЧКИ", balance = "БАЛАНС", reset = "ВНИМАНИЕ: все уровни ветки сбрасываются при перерождении. Перерождение открывает новые мутации.",
		filterAll = "ВСЕ", selected = "ВЫБРАННЫЙ УЗЕЛ", level = "Уровень %d / %d", cost = "Следующий уровень: $%s", maxLevel = "МАКСИМАЛЬНЫЙ УРОВЕНЬ",
		buy = "КУПИТЬ", buyMax = "МАКС.", selectHint = "Выбери узел на схеме, чтобы посмотреть цену и эффект.",
		locked = "Сначала выполни требования предыдущих узлов.", available = "Узел доступен для покупки.", insufficient = "Не хватает денег на следующий уровень.",
		loading = "Синхронизация с сервером…", ready = "Состояние сохранено сервером.", buySuccess = "Уровень куплен и сохранён.", buyMaxSuccess = "Куплено уровней: %d.",
		error_NOT_READY = "Данные игрока ещё загружаются.", error_INVALID_NODE = "Такого узла нет.", error_PREREQUISITE = "Сначала прокачай предыдущие узлы.",
		error_MAX_LEVEL = "Узел уже прокачан до максимума.", error_NOT_ENOUGH_CASH = "Недостаточно денег.", error_BUSY = "Запрос уже обрабатывается. Подожди немного.",
		error_SAVE_FAILED = "Не удалось надёжно сохранить перерождение. Попробуй ещё раз.", error_RATE_LIMIT = "Слишком часто. Подожди секунду.", error_generic = "Не удалось выполнить покупку.",
		zoom = "Масштаб %d%%", close = "ЗАКРЫТЬ", menu = "ВЕТКА",
	},
	uk = {
		title = "ГІЛКА ПРОКАЧУВАННЯ", balance = "БАЛАНС", reset = "УВАГА: усі рівні гілки скидаються під час переродження. Переродження відкриває нові мутації.",
		filterAll = "УСІ", selected = "ОБРАНИЙ ВУЗОЛ", level = "Рівень %d / %d", cost = "Наступний рівень: $%s", maxLevel = "МАКСИМАЛЬНИЙ РІВЕНЬ",
		buy = "КУПИТИ", buyMax = "МАКС.", selectHint = "Обери вузол на схемі, щоб переглянути ціну та ефект.",
		locked = "Спочатку виконай вимоги попередніх вузлів.", available = "Вузол доступний для купівлі.", insufficient = "Не вистачає грошей на наступний рівень.",
		loading = "Синхронізація із сервером…", ready = "Стан збережено сервером.", buySuccess = "Рівень придбано та збережено.", buyMaxSuccess = "Придбано рівнів: %d.",
		error_NOT_READY = "Дані гравця ще завантажуються.", error_INVALID_NODE = "Такого вузла немає.", error_PREREQUISITE = "Спочатку прокачай попередні вузли.",
		error_MAX_LEVEL = "Вузол уже прокачаний до максимуму.", error_NOT_ENOUGH_CASH = "Недостатньо грошей.", error_BUSY = "Запит уже обробляється. Зачекай трохи.",
		error_SAVE_FAILED = "Не вдалося надійно зберегти переродження. Спробуй ще раз.", error_RATE_LIMIT = "Надто часто. Зачекай секунду.", error_generic = "Не вдалося виконати купівлю.",
		zoom = "Масштаб %d%%", close = "ЗАКРИТИ", menu = "ГІЛКА",
	},
	en = {
		title = "CASH UPGRADE TREE", balance = "BALANCE", reset = "WARNING: all tree levels reset on Rebirth. Rebirth unlocks additional mutations.",
		filterAll = "ALL", selected = "SELECTED NODE", level = "Level %d / %d", cost = "Next level: $%s", maxLevel = "MAX LEVEL",
		buy = "BUY", buyMax = "MAX", selectHint = "Select a node on the graph to view its cost and effect.",
		locked = "Meet the prerequisite node levels first.", available = "This node is available to purchase.", insufficient = "Not enough cash for the next level.",
		loading = "Syncing with server…", ready = "State is saved by the server.", buySuccess = "Level purchased and saved.", buyMaxSuccess = "Levels purchased: %d.",
		error_NOT_READY = "Player data is still loading.", error_INVALID_NODE = "That node does not exist.", error_PREREQUISITE = "Upgrade the prerequisite nodes first.",
		error_MAX_LEVEL = "This node is already at max level.", error_NOT_ENOUGH_CASH = "Not enough cash.", error_BUSY = "A request is already processing. Please wait.",
		error_SAVE_FAILED = "The Rebirth reset could not be safely prepared. Try again.", error_RATE_LIMIT = "Too many requests. Wait a moment.", error_generic = "Purchase failed.",
		zoom = "Zoom %d%%", close = "CLOSE", menu = "TREE",
	},
}

local locale = "ru"
local function getLocale()
	local raw = string.lower(tostring(player:GetAttribute("Setting_Language") or "ru"))
	local short = string.sub(raw, 1, 2)
	if short == "uk" or short == "ua" then return "uk" end
	if short == "en" then return "en" end
	return "ru"
end
local function tr(key)
	return (TEXT[locale] and TEXT[locale][key]) or TEXT.ru[key] or key
end
local function localized(value)
	if typeof(value) == "table" then return tostring(value[locale] or value.ru or value.en or "") end
	return tostring(value or "")
end
local function formatMoney(value)
	local number = math.max(0, math.floor(tonumber(value) or 0))
	local digits = tostring(number)
	local out = digits:reverse():gsub("(%d%d%d)", "%1 "):reverse():gsub("^ ", "")
	return out
end

local oldGui = playerGui:FindFirstChild("CashUpgradeTreeGui")
if oldGui then oldGui:Destroy() end
local gui = Instance.new("ScreenGui")
gui.Name = "CashUpgradeTreeGui"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 68
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Enabled = true
gui.Parent = playerGui

local overlay = Instance.new("Frame")
overlay.Name = "TreeBackdrop"
overlay.Size = UDim2.fromScale(1, 1)
overlay.BackgroundColor3 = Color3.fromRGB(3, 8, 18)
overlay.BackgroundTransparency = 0.28
overlay.BorderSizePixel = 0
overlay.Visible = false
overlay.Active = true
overlay.ZIndex = 1
overlay.Parent = gui

local window = Instance.new("Frame")
window.Name = "CashUpgradeTreeWindow"
window.AnchorPoint = Vector2.new(0.5, 0.5)
window.Position = UDim2.fromScale(0.5, 0.5)
window.Size = UDim2.new(0.94, 0, 0.9, 0)
window.BackgroundColor3 = Color3.fromRGB(10, 19, 34)
window.BackgroundTransparency = 0.02
window.BorderSizePixel = 0
window.ZIndex = 2
window.Parent = overlay
Instance.new("UICorner", window).CornerRadius = UDim.new(0, 16)
local windowStroke = Instance.new("UIStroke")
windowStroke.Color = Color3.fromRGB(100, 180, 225)
windowStroke.Thickness = 2
windowStroke.Transparency = 0.12
windowStroke.Parent = window
local sizeConstraint = Instance.new("UISizeConstraint")
sizeConstraint.MinSize = Vector2.new(300, 360)
sizeConstraint.MaxSize = Vector2.new(1280, 900)
sizeConstraint.Parent = window
local rootPadding = Instance.new("UIPadding")
rootPadding.PaddingTop = UDim.new(0, 12)
rootPadding.PaddingBottom = UDim.new(0, 12)
rootPadding.PaddingLeft = UDim.new(0, 14)
rootPadding.PaddingRight = UDim.new(0, 14)
rootPadding.Parent = window
local uiScale = Instance.new("UIScale")
uiScale.Name = "ResponsiveTreeScale"
uiScale.Parent = window

local function makeLabel(parent, name, text, size, position, fontSize, color, z)
	local label = Instance.new("TextLabel")
	label.Name = name
	label.Text = text or ""
	label.Size = size
	label.Position = position
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.Font = Enum.Font.GothamSemibold
	label.TextSize = fontSize or 14
	label.TextColor3 = color or Color3.fromRGB(235, 242, 255)
	label.TextWrapped = true
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.ZIndex = z or 3
	label.Parent = parent
	local limit = Instance.new("UITextSizeConstraint")
	limit.MinTextSize = math.max(9, math.floor((fontSize or 14) * 0.72))
	limit.MaxTextSize = fontSize or 14
	limit.Parent = label
	return label
end

local header = Instance.new("Frame")
header.Name = "Header"
header.Size = UDim2.new(1, 0, 0, 46)
header.BackgroundTransparency = 1
header.ZIndex = 3
header.Parent = window
local title = makeLabel(header, "Title", "", UDim2.new(0.55, 0, 1, 0), UDim2.new(0, 2, 0, 0), 23, Color3.fromRGB(240, 247, 255), 3)
title.Font = Enum.Font.GothamBlack
local balance = makeLabel(header, "Balance", "", UDim2.new(0.29, 0, 1, 0), UDim2.new(0.57, 0, 0, 0), 17, Color3.fromRGB(255, 213, 111), 3)
balance.TextXAlignment = Enum.TextXAlignment.Right
local closeButton = Instance.new("TextButton")
closeButton.Name = "CloseTree"
closeButton.AnchorPoint = Vector2.new(1, 0)
closeButton.Position = UDim2.new(1, 0, 0, 0)
closeButton.Size = UDim2.fromOffset(40, 40)
closeButton.BackgroundColor3 = Color3.fromRGB(83, 35, 46)
closeButton.Text = "×"
closeButton.TextColor3 = Color3.fromRGB(255, 236, 238)
closeButton.TextSize = 28
closeButton.Font = Enum.Font.GothamBlack
closeButton.BorderSizePixel = 0
closeButton.ZIndex = 4
closeButton.Parent = header
Instance.new("UICorner", closeButton).CornerRadius = UDim.new(0, 10)
local closeStroke = Instance.new("UIStroke")
closeStroke.Color = Color3.fromRGB(255, 111, 124)
closeStroke.Thickness = 1
closeStroke.Parent = closeButton

local warning = makeLabel(window, "RebirthWarning", "", UDim2.new(1, 0, 0, 36), UDim2.new(0, 0, 0, 48), 12, Color3.fromRGB(255, 210, 125), 3)
warning.BackgroundColor3 = Color3.fromRGB(60, 42, 21)
warning.BackgroundTransparency = 0.12
warning.BorderSizePixel = 0
warning.TextXAlignment = Enum.TextXAlignment.Center
Instance.new("UICorner", warning).CornerRadius = UDim.new(0, 8)
local warnStroke = Instance.new("UIStroke")
warnStroke.Color = Color3.fromRGB(255, 189, 83)
warnStroke.Transparency = 0.35
warnStroke.Parent = warning

local filterBar = Instance.new("Frame")
filterBar.Name = "BranchFilters"
filterBar.BackgroundTransparency = 1
filterBar.Size = UDim2.new(1, 0, 0, 34)
filterBar.Position = UDim2.new(0, 0, 0, 89)
filterBar.ZIndex = 3
filterBar.Parent = window
local filterButtons = {}
local selectedFilter = "All"
local filterDefs = {
	{ Id = "All", Accent = Color3.fromRGB(200, 218, 238) },
	{ Id = "Speed", Accent = Config.Branches.Speed.Accent },
	{ Id = "Economy", Accent = Config.Branches.Economy.Accent },
	{ Id = "Luck", Accent = Config.Branches.Luck.Accent },
}
for index, branch in ipairs(filterDefs) do
	local button = Instance.new("TextButton")
	button.Name = "Filter_" .. branch.Id
	button.Size = UDim2.new(0.235, 0, 1, 0)
	button.Position = UDim2.new((index - 1) * 0.255, 0, 0, 0)
	button.BackgroundColor3 = Color3.fromRGB(20, 34, 54)
	button.TextColor3 = branch.Accent
	button.TextSize = 12
	button.Font = Enum.Font.GothamBold
	button.BorderSizePixel = 0
	button.ZIndex = 3
	button.Parent = filterBar
	Instance.new("UICorner", button).CornerRadius = UDim.new(0, 8)
	local stroke = Instance.new("UIStroke")
	stroke.Color = branch.Accent
	stroke.Transparency = 0.35
	stroke.Parent = button
	filterButtons[branch.Id] = { Button = button, Stroke = stroke, Accent = branch.Accent }
end

local body = Instance.new("Frame")
body.Name = "TreeBody"
body.BackgroundTransparency = 1
body.Position = UDim2.new(0, 0, 0, 128)
body.Size = UDim2.new(1, 0, 1, -130)
body.ZIndex = 3
body.Parent = window

local graph = Instance.new("ScrollingFrame")
graph.Name = "UpgradeGraph"
graph.BackgroundColor3 = Color3.fromRGB(7, 14, 27)
graph.BackgroundTransparency = 0.12
graph.BorderSizePixel = 0
graph.ScrollBarThickness = 7
graph.ScrollBarImageColor3 = Color3.fromRGB(107, 171, 218)
graph.ScrollingDirection = Enum.ScrollingDirection.XY
graph.CanvasPosition = Vector2.zero
graph.ZIndex = 3
graph.Parent = body
Instance.new("UICorner", graph).CornerRadius = UDim.new(0, 12)
local graphStroke = Instance.new("UIStroke")
graphStroke.Color = Color3.fromRGB(50, 88, 125)
graphStroke.Transparency = 0.25
graphStroke.Parent = graph
local graphPadding = Instance.new("UIPadding")
graphPadding.PaddingLeft = UDim.new(0, 8)
graphPadding.PaddingRight = UDim.new(0, 8)
graphPadding.PaddingTop = UDim.new(0, 8)
graphPadding.PaddingBottom = UDim.new(0, 8)
graphPadding.Parent = graph

local graphContent = Instance.new("Frame")
graphContent.Name = "GraphContent"
graphContent.BackgroundTransparency = 1
graphContent.Size = UDim2.fromOffset(680, 780)
graphContent.ZIndex = 3
graphContent.Parent = graph
local graphScale = Instance.new("UIScale")
graphScale.Name = "GraphZoom"
graphScale.Scale = 0.9
graphScale.Parent = graphContent

local zoomOut = Instance.new("TextButton")
zoomOut.Name = "ZoomOut"
zoomOut.Size = UDim2.fromOffset(34, 30)
zoomOut.Position = UDim2.new(0, 10, 0, 9)
zoomOut.Text = "−"
zoomOut.TextSize = 20
zoomOut.Font = Enum.Font.GothamBold
zoomOut.TextColor3 = Color3.fromRGB(224, 239, 255)
zoomOut.BackgroundColor3 = Color3.fromRGB(23, 39, 61)
zoomOut.BorderSizePixel = 0
zoomOut.ZIndex = 10
zoomOut.Parent = graph
Instance.new("UICorner", zoomOut).CornerRadius = UDim.new(0, 7)
local zoomIn = zoomOut:Clone()
zoomIn.Name = "ZoomIn"
zoomIn.Position = UDim2.new(0, 50, 0, 9)
zoomIn.Text = "+"
zoomIn.Parent = graph
local zoomLabel = makeLabel(graph, "ZoomLabel", "", UDim2.fromOffset(88, 30), UDim2.new(0, 91, 0, 9), 10, Color3.fromRGB(205, 222, 241), 10)
zoomLabel.TextXAlignment = Enum.TextXAlignment.Center
zoomLabel.BackgroundColor3 = Color3.fromRGB(15, 28, 46)
zoomLabel.BackgroundTransparency = 0.05
Instance.new("UICorner", zoomLabel).CornerRadius = UDim.new(0, 7)

local details = Instance.new("Frame")
details.Name = "SelectedNodePanel"
details.BackgroundColor3 = Color3.fromRGB(15, 27, 44)
details.BackgroundTransparency = 0.04
details.BorderSizePixel = 0
details.ZIndex = 4
details.Parent = body
Instance.new("UICorner", details).CornerRadius = UDim.new(0, 12)
local detailsStroke = Instance.new("UIStroke")
detailsStroke.Color = Color3.fromRGB(70, 116, 157)
detailsStroke.Transparency = 0.25
detailsStroke.Parent = details
local detailsPadding = Instance.new("UIPadding")
detailsPadding.PaddingTop = UDim.new(0, 12)
detailsPadding.PaddingBottom = UDim.new(0, 10)
detailsPadding.PaddingLeft = UDim.new(0, 12)
detailsPadding.PaddingRight = UDim.new(0, 12)
detailsPadding.Parent = details
local sectionTitle = makeLabel(details, "SectionTitle", "", UDim2.new(1, 0, 0, 20), UDim2.new(), 11, Color3.fromRGB(139, 179, 217), 5)
sectionTitle.Font = Enum.Font.GothamBold
local nodeTitle = makeLabel(details, "NodeTitle", "", UDim2.new(1, 0, 0, 38), UDim2.new(0, 0, 0, 24), 17, Color3.fromRGB(246, 249, 255), 5)
nodeTitle.Font = Enum.Font.GothamBlack
local nodeDescription = makeLabel(details, "NodeDescription", "", UDim2.new(1, 0, 0, 66), UDim2.new(0, 0, 0, 66), 12, Color3.fromRGB(199, 215, 232), 5)
nodeDescription.TextYAlignment = Enum.TextYAlignment.Top
local nodeLevelLabel = makeLabel(details, "NodeLevel", "", UDim2.new(1, 0, 0, 24), UDim2.new(0, 0, 0, 132), 13, Color3.fromRGB(240, 246, 255), 5)
local nodeCost = makeLabel(details, "NodeCost", "", UDim2.new(1, 0, 0, 25), UDim2.new(0, 0, 0, 158), 13, Color3.fromRGB(255, 211, 119), 5)
local nodeStatus = makeLabel(details, "NodeStatus", "", UDim2.new(1, 0, 0, 34), UDim2.new(0, 0, 0, 184), 11, Color3.fromRGB(165, 205, 239), 5)
nodeStatus.TextYAlignment = Enum.TextYAlignment.Top
local buyButton = Instance.new("TextButton")
buyButton.Name = "BuyUpgrade"
buyButton.Size = UDim2.new(0.62, -4, 0, 42)
buyButton.Position = UDim2.new(0, 0, 1, -44)
buyButton.BackgroundColor3 = Color3.fromRGB(35, 134, 102)
buyButton.TextColor3 = Color3.fromRGB(241, 255, 249)
buyButton.Text = ""
buyButton.TextSize = 14
buyButton.Font = Enum.Font.GothamBlack
buyButton.BorderSizePixel = 0
buyButton.ZIndex = 6
buyButton.Parent = details
Instance.new("UICorner", buyButton).CornerRadius = UDim.new(0, 9)
local buyStroke = Instance.new("UIStroke")
buyStroke.Color = Color3.fromRGB(110, 236, 188)
buyStroke.Thickness = 1.2
buyStroke.Parent = buyButton
local buyMaxButton = buyButton:Clone()
buyMaxButton.Name = "BuyMaxUpgrade"
buyMaxButton.Size = UDim2.new(0.38, -4, 0, 42)
buyMaxButton.Position = UDim2.new(0.62, 4, 1, -44)
buyMaxButton.Parent = details
buyMaxButton.Text = ""

local snapshot = { Ready = false, Levels = {}, Money = 0, Modifiers = {} }
local selectedNodeId = nil
local nodeButtons = {}
local nodeLabels = {}
local connectionFrames = {}
local zoom = 0.9
local busy = false
local messageKey = "loading"
local noticeKey = nil
local noticeCount = 0
local refreshDetails
local destroyed = false
local uiConnections = {}
local function track(connection)
	if connection then table.insert(uiConnections, connection) end
	return connection
end

local function nodeLevel(nodeId)
	return math.max(0, math.floor(tonumber(snapshot.Levels and snapshot.Levels[nodeId]) or 0))
end
local function prerequisitesMet(node)
	for _, prerequisite in ipairs(node.Prerequisites or {}) do
		if nodeLevel(prerequisite.Id) < (tonumber(prerequisite.Level) or 1) then return false end
	end
	return true
end
local function nodePosition(node)
	local nodeW, nodeH, stepX, stepY = 170, 72, 205, 116
	return 24 + ((node.Column or Config.Branches[node.Branch].Column) - 1) * stepX,
		42 + ((node.Row or 1) - 1) * stepY, nodeW, nodeH
end
local function nodeAccent(node)
	return node.Accent or Config.Branches[node.Branch].Accent
end
local function currentNodeCost(node)
	local level = nodeLevel(node.Id)
	return (level < node.MaxLevel) and math.max(1, math.floor(node.BaseCost * (node.CostMultiplier ^ level) + 0.5)) or nil
end

local nodeById = Config.NodeById
for _, node in ipairs(Config.Nodes) do
	for _, prerequisite in ipairs(node.Prerequisites or {}) do
		local source = nodeById[prerequisite.Id]
		if source then
			local x1, y1, w1, h1 = nodePosition(source)
			local x2, y2 = nodePosition(node)
			local dx, dy = (x2 - (x1 + w1 / 2)), (y2 - (y1 + h1 / 2))
			local line = Instance.new("Frame")
			line.Name = "Link_" .. source.Id .. "_" .. node.Id
			line.AnchorPoint = Vector2.new(0.5, 0.5)
			line.Position = UDim2.fromOffset(x1 + w1 / 2 + dx / 2, y1 + h1 / 2 + dy / 2)
			line.Size = UDim2.fromOffset(math.sqrt(dx * dx + dy * dy), 3)
			line.Rotation = math.deg(math.atan2(dy, dx))
			line.BackgroundColor3 = Color3.fromRGB(53, 70, 92)
			line.BorderSizePixel = 0
			line.ZIndex = 3
			line.Parent = graphContent
			table.insert(connectionFrames, { Frame = line, From = source.Id, To = node.Id, Required = prerequisite.Level or 1, Branch = node.Branch })
		end
	end
end

for _, node in ipairs(Config.Nodes) do
	local x, y, w, h = nodePosition(node)
	local button = Instance.new("TextButton")
	button.Name = "Node_" .. node.Id
	button.Position = UDim2.fromOffset(x, y)
	button.Size = UDim2.fromOffset(w, h)
	button.BackgroundColor3 = Color3.fromRGB(23, 34, 50)
	button.BackgroundTransparency = 0.02
	button.Text = ""
	button.BorderSizePixel = 0
	button.AutoButtonColor = false
	button.ZIndex = 5
	button.Parent = graphContent
	Instance.new("UICorner", button).CornerRadius = UDim.new(0, 10)
	local stroke = Instance.new("UIStroke")
	stroke.Color = nodeAccent(node)
	stroke.Thickness = 1.3
	stroke.Transparency = 0.25
	stroke.Parent = button
	local iconCell = node.AtlasCell or { Column = 1, Row = 1 }
	local icon = Instance.new("ImageLabel")
	icon.Name = "Icon"
	icon.Size = UDim2.fromOffset(40, 40)
	icon.Position = UDim2.new(0, 2, 0, 1)
	icon.BackgroundTransparency = 1
	icon.BorderSizePixel = 0
	icon.Image = ICON_ATLAS_IMAGE
	icon.ImageRectOffset = Vector2.new((iconCell.Column - 1) * ICON_CELL_SIZE, (iconCell.Row - 1) * ICON_CELL_SIZE)
	icon.ImageRectSize = Vector2.new(ICON_CELL_SIZE, ICON_CELL_SIZE)
	icon.ScaleType = Enum.ScaleType.Fit
	icon.ZIndex = 6
	icon.Parent = button
	local lockIcon = Instance.new("ImageLabel")
	lockIcon.Name = "LockedBadge"
	lockIcon.Size = UDim2.fromOffset(20, 20)
	lockIcon.Position = UDim2.new(0, 22, 0, 22)
	lockIcon.BackgroundTransparency = 1
	lockIcon.BorderSizePixel = 0
	lockIcon.Image = ICON_ATLAS_IMAGE
	lockIcon.ImageRectOffset = Vector2.new((LOCK_ICON_CELL.Column - 1) * ICON_CELL_SIZE, (LOCK_ICON_CELL.Row - 1) * ICON_CELL_SIZE)
	lockIcon.ImageRectSize = Vector2.new(ICON_CELL_SIZE, ICON_CELL_SIZE)
	lockIcon.ScaleType = Enum.ScaleType.Fit
	lockIcon.ZIndex = 8
	lockIcon.Visible = false
	lockIcon.Parent = button
	local name = makeLabel(button, "NodeName", localized(node.Name), UDim2.new(1, -48, 0, 36), UDim2.new(0, 43, 0, 4), 11, Color3.fromRGB(239, 246, 255), 6)
	name.Font = Enum.Font.GothamBold
	local badge = makeLabel(button, "NodeLevel", "0/" .. tostring(node.MaxLevel), UDim2.new(1, -12, 0, 18), UDim2.new(0, 6, 1, -20), 10, Color3.fromRGB(179, 204, 228), 6)
	badge.TextXAlignment = Enum.TextXAlignment.Right
	nodeButtons[node.Id] = { Button = button, Stroke = stroke, LockIcon = lockIcon, Node = node }
	nodeLabels[node.Id] = { Name = name, Level = badge }
	button.Activated:Connect(function()
		selectedNodeId = node.Id
		messageKey = "ready"
		noticeKey = nil
		for id, state in pairs(nodeButtons) do
			state.Stroke.Thickness = id == selectedNodeId and 2.5 or 1.3
		end
		refreshDetails()
	end)
end

local function setZoom(nextZoom)
	zoom = math.clamp(nextZoom, 0.55, 1.25)
	graphScale.Scale = zoom
	graph.CanvasSize = UDim2.fromOffset(math.floor(680 * zoom), math.floor(780 * zoom))
	zoomLabel.Text = string.format(tr("zoom"), math.floor(zoom * 100 + 0.5))
end

local function refreshLocalizedTexts()
	locale = getLocale()
	title.Text = tr("title")
	warning.Text = tr("reset")
	sectionTitle.Text = tr("selected")
	buyButton.Text = tr("buy")
	buyMaxButton.Text = tr("buyMax")
	for id, row in pairs(filterButtons) do
		if id == "All" then
			row.Button.Text = tr("filterAll")
		else
			row.Button.Text = localized(Config.BranchText[id])
		end
	end
	local menuGui = playerGui:FindFirstChild("UnifiedRightMenuGui")
	local menuButton = menuGui and menuGui:FindFirstChild("MenuCashUpgrades", true)
	local caption = menuButton and menuButton:FindFirstChild("Caption")
	if caption and caption:IsA("TextLabel") then caption.Text = tr("menu") end
	for id, row in pairs(nodeLabels) do
		local node = nodeById[id]
		row.Name.Text = localized(node.Name)
	end
	setZoom(zoom)
end

local function updateTreeVisuals()
	for id, state in pairs(nodeButtons) do
		local node = state.Node
		local level = nodeLevel(id)
		local maxed = level >= node.MaxLevel
		local canBuy = snapshot.Ready == true and prerequisitesMet(node) and not maxed
		local owned = level > 0
		local color = nodeAccent(node)
		state.Button.BackgroundColor3 = maxed and Color3.fromRGB(26, 67, 57)
			or owned and Color3.fromRGB(22, 53, 52)
			or canBuy and Color3.fromRGB(27, 43, 63)
			or Color3.fromRGB(23, 31, 43)
		state.Stroke.Color = maxed and Color3.fromRGB(101, 230, 169)
			or owned and Color3.fromRGB(75, 203, 151)
			or canBuy and color
			or Color3.fromRGB(64, 78, 96)
		state.Stroke.Transparency = (canBuy or owned or maxed) and 0.08 or 0.48
		local label = nodeLabels[id]
		label.Level.Text = string.format("%d/%d%s", level, node.MaxLevel, maxed and "  ✓" or "")
		local visible = selectedFilter == "All" or node.Branch == selectedFilter or (node.Id == "winter_core" and selectedFilter == "Luck")
		state.LockIcon.Visible = not prerequisitesMet(node)
		state.Button.Visible = visible
	end
	for _, entry in ipairs(connectionFrames) do
		local met = nodeLevel(entry.From) >= entry.Required
		local visible = selectedFilter == "All" or entry.Branch == selectedFilter
		entry.Frame.Visible = visible
		entry.Frame.BackgroundColor3 = met and Color3.fromRGB(77, 205, 157) or Color3.fromRGB(55, 72, 94)
		entry.Frame.BackgroundTransparency = met and 0.08 or 0.22
	end
	for id, row in pairs(filterButtons) do
		local active = selectedFilter == id
		row.Button.BackgroundColor3 = active and Color3.fromRGB(33, 54, 79) or Color3.fromRGB(20, 34, 54)
		row.Stroke.Transparency = active and 0.03 or 0.45
		row.Stroke.Thickness = active and 1.8 or 1
	end
end

refreshDetails = function()
	local node = selectedNodeId and nodeById[selectedNodeId]
	if not node then
		nodeTitle.Text = ""
		nodeDescription.Text = tr("selectHint")
		nodeLevelLabel.Text = ""
		nodeCost.Text = ""
		nodeStatus.Text = snapshot.Ready and tr("ready") or tr("loading")
		buyButton.Active = false
		buyMaxButton.Active = false
		buyButton.Visible = false
		buyMaxButton.Visible = false
		buyButton.BackgroundTransparency = 0.45
		buyMaxButton.BackgroundTransparency = 0.45
		return
	end
	buyButton.Visible = true
	local level = nodeLevel(node.Id)
	local maxed = level >= node.MaxLevel
	local requirements = prerequisitesMet(node)
	local cost = currentNodeCost(node)
	nodeTitle.Text = localized(node.Name)
	nodeTitle.TextColor3 = nodeAccent(node)
	nodeDescription.Text = localized(node.Description)
	nodeLevelLabel.Text = string.format(tr("level"), level, node.MaxLevel)
	nodeCost.Text = maxed and tr("maxLevel") or string.format(tr("cost"), formatMoney(cost))
	local affordable = cost ~= nil and (tonumber(snapshot.Money) or 0) >= cost
	local canBuy = snapshot.Ready == true and requirements and not maxed and affordable and not busy
	if not snapshot.Ready then nodeStatus.Text = tr("loading")
	elseif maxed then nodeStatus.Text = tr("maxLevel")
	elseif not requirements then nodeStatus.Text = tr("locked")
	elseif not affordable then nodeStatus.Text = tr("insufficient")
	else nodeStatus.Text = tr("available") end
	if noticeKey then
		if noticeKey == "buyMaxSuccess" then
			nodeStatus.Text = string.format(tr(noticeKey), noticeCount)
		else
			nodeStatus.Text = tr(noticeKey)
		end
	end
	buyButton.Active = canBuy
	buyButton.BackgroundTransparency = canBuy and 0 or 0.48
	buyButton.BackgroundColor3 = canBuy and Color3.fromRGB(35, 134, 102) or Color3.fromRGB(44, 58, 74)
	buyMaxButton.Active = canBuy and level < node.MaxLevel - 1
	buyMaxButton.Visible = level < node.MaxLevel - 1
	buyMaxButton.BackgroundTransparency = buyMaxButton.Active and 0 or 0.48
end

local function refreshAll()
	locale = getLocale()
	balance.Text = tr("balance") .. "  $" .. formatMoney(snapshot.Money)
	refreshLocalizedTexts()
	updateTreeVisuals()
	refreshDetails()
end

local function applySnapshot(data)
	if typeof(data) ~= "table" then return end
	if typeof(data.Levels) == "table" then snapshot.Levels = data.Levels end
	if typeof(data.Modifiers) == "table" then snapshot.Modifiers = data.Modifiers end
	if tonumber(data.Money) then snapshot.Money = math.max(0, tonumber(data.Money)) end
	snapshot.Ready = data.Ready == true
	refreshAll()
end

local moneyValueConnection
local function bindMoneyValue()
	if moneyValueConnection then
		moneyValueConnection:Disconnect()
		moneyValueConnection = nil
	end
	local leaderstats = player:FindFirstChild("leaderstats")
	local money = leaderstats and leaderstats:FindFirstChild("Money")
	if money and money:IsA("ValueBase") then
		snapshot.Money = math.max(0, tonumber(money.Value) or 0)
		moneyValueConnection = money:GetPropertyChangedSignal("Value"):Connect(function()
			snapshot.Money = math.max(0, tonumber(money.Value) or 0)
			if overlay.Visible then refreshAll() end
		end)
		track(moneyValueConnection)
	end
end
bindMoneyValue()
track(player.ChildAdded:Connect(function(child)
	if child.Name == "leaderstats" then
		bindMoneyValue()
		track(child.ChildAdded:Connect(function(value)
			if value.Name == "Money" then bindMoneyValue() end
		end))
	end
end))

local function getSnapshotAsync()
	local generation = os.clock()
	task.spawn(function()
		local done, result = false, nil
		task.spawn(function()
			local ok, response = pcall(function() return Request:InvokeServer("Snapshot") end)
			if ok then result = response end
			done = true
		end)
		local deadline = os.clock() + 6
		while not done and os.clock() < deadline and overlay.Visible and not destroyed do task.wait(0.08) end
		if destroyed or not overlay.Visible then return end
		if done and result then applySnapshot(result) else
			snapshot.Ready = player:GetAttribute("CashUpgradeReady") == true
			messageKey = "loading"
			refreshAll()
		end
	end)
end

local function closeTree()
	overlay.Visible = false
end
local function closeOtherModals()
	for _, screen in ipairs(playerGui:GetChildren()) do
		if screen:IsA("ScreenGui") and screen ~= gui and screen.Name ~= "UnifiedRightMenuGui" then
			local caseRouter = screen:FindFirstChild("CaseModalRouter", true)
			if caseRouter and caseRouter:IsA("BindableEvent") then pcall(function() caseRouter:Fire("CloseForExternalWindow") end) end
			local auctionRouter = screen:FindFirstChild("AuctionModalRouter", true)
			if auctionRouter and auctionRouter:IsA("BindableEvent") then pcall(function() auctionRouter:Fire("CloseForExternalWindow") end) end
			for _, name in ipairs({ "CaseSelectorModal", "CasePanel", "InventoryModal", "AuctionWindow", "UpgradeWindow", "TradePlayerPicker", "TradeWindow" }) do
				local modal = screen:FindFirstChild(name, true)
				if modal and modal:IsA("GuiObject") then modal.Visible = false end
			end
			for _, name in ipairs({ "ModalBackdrop", "AuctionBackdrop", "Shade", "TradeBackdrop" }) do
				local backdrop = screen:FindFirstChild(name, true)
				if backdrop and backdrop:IsA("GuiObject") then backdrop.Visible = false end
			end
		end
	end
end
local function openTree()
	closeOtherModals()
	overlay.Visible = true
	messageKey = "loading"
	noticeKey = nil
	refreshAll()
	getSnapshotAsync()
end
local function toggleTree()
	if overlay.Visible then closeTree() else openTree() end
end

for id, row in pairs(filterButtons) do
	row.Button.Activated:Connect(function()
		selectedFilter = id
		updateTreeVisuals()
	end)
end
zoomOut.Activated:Connect(function() setZoom(zoom - 0.1) end)
zoomIn.Activated:Connect(function() setZoom(zoom + 0.1) end)
closeButton.Activated:Connect(closeTree)
buyButton.Activated:Connect(function()
	if not selectedNodeId or busy then return end
	busy = true
	refreshDetails()
	task.spawn(function()
		local ok, result = pcall(function() return Request:InvokeServer("Buy", selectedNodeId) end)
		busy = false
		if ok and typeof(result) == "table" then
			if result.Snapshot then applySnapshot(result.Snapshot) end
			messageKey = result.Success and "buySuccess" or ("error_" .. tostring(result.Code or "generic"))
			if result.Success then
				noticeKey = "buySuccess"
			else
				noticeKey = TEXT[locale][messageKey] and messageKey or "error_generic"
			end
			refreshDetails()
		else
			messageKey = "error_generic"
			noticeKey = "error_generic"
			refreshDetails()
		end
	end)
end)
buyMaxButton.Activated:Connect(function()
	if not selectedNodeId or busy then return end
	busy = true
	refreshDetails()
	task.spawn(function()
		local ok, result = pcall(function() return Request:InvokeServer("BuyMax", selectedNodeId) end)
		busy = false
		if ok and typeof(result) == "table" then
			if result.Snapshot then applySnapshot(result.Snapshot) end
			if result.Success then
				messageKey = "buyMaxSuccess"
				noticeKey = "buyMaxSuccess"
				noticeCount = math.max(0, math.floor(tonumber(result.Purchased) or 0))
			else
				messageKey = "error_" .. tostring(result.Code or "generic")
				messageKey = TEXT[locale][messageKey] and messageKey or "error_generic"
				noticeKey = messageKey
			end
			refreshDetails()
		else
			messageKey = "error_generic"
			noticeKey = "error_generic"
			refreshDetails()
		end
	end)
end)

for _, node in ipairs(Config.Nodes) do
	local data = nodeButtons[node.Id]
	data.Button.Activated:Connect(function()
		refreshDetails()
	end)
end

track(closeButton.MouseEnter:Connect(function()
	TweenService:Create(closeButton, TweenInfo.new(0.12), { BackgroundColor3 = Color3.fromRGB(120, 42, 55) }):Play()
end))
track(closeButton.MouseLeave:Connect(function()
	TweenService:Create(closeButton, TweenInfo.new(0.12), { BackgroundColor3 = Color3.fromRGB(83, 35, 46) }):Play()
end))

track(UserInputService.InputBegan:Connect(function(input, processed)
	if processed or not overlay.Visible then return end
	if input.KeyCode == Enum.KeyCode.Escape then closeTree() end
end))
track(UserInputService.InputChanged:Connect(function(input)
	if not overlay.Visible or not graph.Visible then return end
	if input.UserInputType == Enum.UserInputType.MouseWheel then
		local mouse = UserInputService:GetMouseLocation()
		local pos, size = graph.AbsolutePosition, graph.AbsoluteSize
		if mouse.X >= pos.X and mouse.X <= pos.X + size.X and mouse.Y >= pos.Y and mouse.Y <= pos.Y + size.Y then
			setZoom(zoom + (input.Position.Z > 0 and 0.05 or -0.05))
		end
	end
end))
track(player:GetAttributeChangedSignal("Setting_Language"):Connect(function()
	refreshAll()
end))
track(Sync.OnClientEvent:Connect(function(data)
	applySnapshot(data)
end))
track(player:GetAttributeChangedSignal("CashUpgradeReady"):Connect(function()
	snapshot.Ready = player:GetAttribute("CashUpgradeReady") == true
	if overlay.Visible then refreshAll() end
end))

local function updateResponsive()
	local camera = workspace.CurrentCamera
	local viewport = camera and camera.ViewportSize or Vector2.new(1280, 720)
	local narrow = viewport.X < 760
	local short = viewport.Y < 540
	if narrow then
		graph.Position = UDim2.new(0, 0, 0, 0)
		graph.Size = UDim2.new(1, 0, short and 0.48 or 0.54, -4)
		details.Position = UDim2.new(0, 0, short and 0.50 or 0.56, 0)
		details.Size = UDim2.new(1, 0, short and 0.50 or 0.44, 0)
		uiScale.Scale = math.clamp(viewport.X / 430, 0.72, 1)
		sectionTitle.Position = UDim2.new(0, 0, 0, 0)
		sectionTitle.Size = UDim2.new(1, 0, 0, short and 14 or 16)
		nodeTitle.Position = UDim2.new(0, 0, 0, short and 15 or 18)
		nodeTitle.Size = UDim2.new(1, 0, 0, short and 22 or 26)
		nodeDescription.Position = UDim2.new(0, 0, 0, short and 38 or 46)
		nodeDescription.Size = UDim2.new(1, 0, 0, short and 22 or 34)
		nodeLevelLabel.Position = UDim2.new(0, 0, 0, short and 61 or 82)
		nodeLevelLabel.Size = UDim2.new(1, 0, 0, short and 16 or 18)
		nodeCost.Position = UDim2.new(0, 0, 0, short and 77 or 101)
		nodeCost.Size = UDim2.new(1, 0, 0, short and 16 or 18)
		nodeStatus.Position = UDim2.new(0, 0, 0, short and 94 or 121)
		nodeStatus.Size = UDim2.new(1, 0, 0, short and 20 or 26)
		buyButton.Size = UDim2.new(0.62, -4, 0, short and 30 or 34)
		buyButton.Position = UDim2.new(0, 0, 1, short and -32 or -36)
		buyMaxButton.Size = UDim2.new(0.38, -4, 0, short and 30 or 34)
		buyMaxButton.Position = UDim2.new(0.62, 4, 1, short and -32 or -36)
	else
		graph.Position = UDim2.new(0, 0, 0, 0)
		graph.Size = UDim2.new(0.66, -7, 1, 0)
		details.Position = UDim2.new(0.67, 0, 0, 0)
		details.Size = UDim2.new(0.33, 0, 1, 0)
		uiScale.Scale = math.clamp(math.min(viewport.X / 1180, viewport.Y / 760), 0.76, 1)
		sectionTitle.Position = UDim2.new(0, 0, 0, 0)
		sectionTitle.Size = UDim2.new(1, 0, 0, 20)
		nodeTitle.Position = UDim2.new(0, 0, 0, 24)
		nodeTitle.Size = UDim2.new(1, 0, 0, 38)
		nodeDescription.Position = UDim2.new(0, 0, 0, 66)
		nodeDescription.Size = UDim2.new(1, 0, 0, 66)
		nodeLevelLabel.Position = UDim2.new(0, 0, 0, 132)
		nodeLevelLabel.Size = UDim2.new(1, 0, 0, 24)
		nodeCost.Position = UDim2.new(0, 0, 0, 158)
		nodeCost.Size = UDim2.new(1, 0, 0, 25)
		nodeStatus.Position = UDim2.new(0, 0, 0, 184)
		nodeStatus.Size = UDim2.new(1, 0, 0, 34)
		buyButton.Size = UDim2.new(0.62, -4, 0, 42)
		buyButton.Position = UDim2.new(0, 0, 1, -44)
		buyMaxButton.Size = UDim2.new(0.38, -4, 0, 42)
		buyMaxButton.Position = UDim2.new(0.62, 4, 1, -44)
	end
	warning.Size = UDim2.new(1, 0, 0, short and 30 or 36)
	body.Position = UDim2.new(0, 0, 0, short and 122 or 128)
	body.Size = UDim2.new(1, 0, 1, -(short and 124 or 130))
end
updateResponsive()
if workspace.CurrentCamera then
	track(workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(updateResponsive))
end
track(workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
	if workspace.CurrentCamera then track(workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(updateResponsive)) end
	updateResponsive()
end))

graphScale:GetPropertyChangedSignal("Scale"):Connect(function() setZoom(graphScale.Scale) end)

local function attachMenuButton(menu)
	local button = menu and menu:FindFirstChild("MenuCashUpgrades", true)
	if button and button:IsA("GuiButton") and not button:GetAttribute("CashTreeBound") then
		button:SetAttribute("CashTreeBound", true)
		button.Activated:Connect(toggleTree)
		local caption = button:FindFirstChild("Caption")
		if caption and caption:IsA("TextLabel") then caption.Text = tr("menu") end
		return true
	end
	return false
end

local menuGui = playerGui:FindFirstChild("UnifiedRightMenuGui")
if not attachMenuButton(menuGui) then
	task.spawn(function()
		for _ = 1, 120 do
			if destroyed then return end
			menuGui = playerGui:FindFirstChild("UnifiedRightMenuGui")
			if attachMenuButton(menuGui) then return end
			task.wait(0.1)
		end
		warn("[CashUpgradeTreeClient] Main menu button was not found; open the tree from the CashUpgradeTreeGui only after the menu script is restored")
	end)
end

track(playerGui.ChildAdded:Connect(function(child)
	if child.Name == "UnifiedRightMenuGui" then task.defer(attachMenuButton, child) end
end))

track(gui.Destroying:Connect(function()
	destroyed = true
	for index = #uiConnections, 1, -1 do
		local connection = uiConnections[index]
		if connection then pcall(function() connection:Disconnect() end) end
		uiConnections[index] = nil
	end
end))

refreshAll()
setZoom(zoom)