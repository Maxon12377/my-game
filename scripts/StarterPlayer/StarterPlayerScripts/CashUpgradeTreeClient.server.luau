-- @AI-SCRIPT path=StarterPlayer/StarterPlayerScripts/CashUpgradeTreeClient class=LocalScript
--[[
	CashUpgradeTreeClient (StarterPlayer > StarterPlayerScripts > LocalScript)
	Hex canvas for the localized cash upgrade tree.
	The display-only sprite atlas has a native-text fallback if it is not loaded.
	The server remains the authority for snapshots, prices, prerequisites and purchases.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local configModule = ReplicatedStorage:WaitForChild("CashUpgradeTreeConfig", 20)
if not configModule or not configModule:IsA("ModuleScript") then
	warn("[CashUpgradeTreeClient] CashUpgradeTreeConfig is missing or is not a ModuleScript")
	return
end
local configOk, Config = pcall(require, configModule)
if not configOk or typeof(Config) ~= "table" or typeof(Config.Nodes) ~= "table" or typeof(Config.NodeById) ~= "table" then
	warn("[CashUpgradeTreeClient] CashUpgradeTreeConfig could not be loaded: " .. tostring(Config))
	return
end
local Request = ReplicatedStorage:WaitForChild("CashUpgradeTreeRequest", 20)
local Sync = ReplicatedStorage:WaitForChild("CashUpgradeTreeSync", 20)
if not Request or not Request:IsA("RemoteFunction") or not Sync or not Sync:IsA("RemoteEvent") then
	warn("[CashUpgradeTreeClient] Tree remotes are missing or have the wrong class")
	return
end

local TEXT = {
	ru = {
		resetCompact = "Перерождение сбрасывает уровни ветки.",
		title = "ВЕТКА ПРОКАЧКИ", balance = "БАЛАНС", reset = "ВНИМАНИЕ: все уровни ветки сбрасываются при перерождении. Перерождение открывает новые мутации.",
		filterAll = "ВСЕ", selected = "ВЫБРАННЫЙ УЗЕЛ", level = "Уровень %d / %d", cost = "Следующий уровень: $%s", maxLevel = "МАКСИМАЛЬНЫЙ УРОВЕНЬ",
		buy = "КУПИТЬ", buyMax = "МАКС.", selectHint = "Выбери hex на схеме, чтобы посмотреть цену и эффект.",
		locked = "Сначала выполни требования предыдущих узлов.", available = "Узел доступен для покупки.", insufficient = "Не хватает денег на следующий уровень.",
		loading = "Синхронизация с сервером…", ready = "Состояние сохранено сервером.", buySuccess = "Уровень куплен и сохранён.", buyMaxSuccess = "Куплено уровней: %d.",
		error_NOT_READY = "Данные игрока ещё загружаются.", error_INVALID_NODE = "Такого узла нет.", error_PREREQUISITE = "Сначала прокачай предыдущие узлы.",
		error_MAX_LEVEL = "Узел уже прокачан до максимума.", error_NOT_ENOUGH_CASH = "Недостаточно денег.", error_BUSY = "Запрос уже обрабатывается. Подожди немного.",
		error_SAVE_FAILED = "Не удалось надёжно сохранить перерождение. Попробуй ещё раз.", error_RATE_LIMIT = "Слишком часто. Подожди секунду.", error_generic = "Не удалось выполнить покупку.",
		syncTimeout = "Сервер не ответил на запрос состояния ветки. Нажми «Повторить».",
		syncUnavailable = "Серверная служба ветки недоступна. Проверь CashUpgradeService в Studio.",
		syncPending = "Ожидается завершение перерождения. Состояние ветки будет обновлено автоматически.",
		nextStep = "СЛЕДУЮЩИЙ ШАГ", prereq = "Сначала прокачай: %s",
		teaserHint = "Прокачай предыдущий узел, чтобы открыть этот шаг.", teaserStatus = "Узел пока закрыт.",
		unknownCost = "Цена откроется после прокачки",
		progressHint = "Прокачай доступный узел — следующий шаг откроется автоматически.",
		close = "ЗАКРЫТЬ", menu = "ВЕТКА",
	},
	uk = {
		resetCompact = "Переродження скидає рівні гілки.",
		title = "ГІЛКА ПРОКАЧУВАННЯ", balance = "БАЛАНС", reset = "УВАГА: усі рівні гілки скидаються під час переродження. Переродження відкриває нові мутації.",
		filterAll = "УСІ", selected = "ОБРАНИЙ ВУЗОЛ", level = "Рівень %d / %d", cost = "Наступний рівень: $%s", maxLevel = "МАКСИМАЛЬНИЙ РІВЕНЬ",
		buy = "КУПИТИ", buyMax = "МАКС.", selectHint = "Обери hex на схемі, щоб переглянути ціну та ефект.",
		locked = "Спочатку виконай вимоги попередніх вузлів.", available = "Вузол доступний для купівлі.", insufficient = "Не вистачає грошей на наступний рівень.",
		loading = "Синхронізація із сервером…", ready = "Стан збережено сервером.", buySuccess = "Рівень придбано та збережено.", buyMaxSuccess = "Придбано рівнів: %d.",
		error_NOT_READY = "Дані гравця ще завантажуються.", error_INVALID_NODE = "Такого вузла немає.", error_PREREQUISITE = "Спочатку прокачай попередні вузли.",
		error_MAX_LEVEL = "Вузол уже прокачаний до максимуму.", error_NOT_ENOUGH_CASH = "Недостатньо грошей.", error_BUSY = "Запит уже обробляється. Зачекай трохи.",
		error_SAVE_FAILED = "Не вдалося надійно зберегти переродження. Спробуй ще раз.", error_RATE_LIMIT = "Надто часто. Зачекай секунду.", error_generic = "Не вдалося виконати купівлю.",
		syncTimeout = "Сервер не відповів на запит стану гілки. Натисни «Повторити».",
		syncUnavailable = "Серверна служба гілки недоступна. Перевір CashUpgradeService у Studio.",
		syncPending = "Очікується завершення переродження. Стан гілки оновиться автоматично.",
		nextStep = "НАСТУПНИЙ КРОК", prereq = "Спочатку прокачай: %s",
		teaserHint = "Прокачай попередній вузол, щоб відкрити цей крок.", teaserStatus = "Вузол поки закритий.",
		unknownCost = "Ціна відкриється після прокачки",
		progressHint = "Прокачай доступний вузол — наступний крок відкриється автоматично.",
		close = "ЗАКРИТИ", menu = "ГІЛКА",
	},
	en = {
		resetCompact = "Rebirth resets all tree levels.",
		title = "CASH UPGRADE TREE", balance = "BALANCE", reset = "WARNING: all tree levels reset on Rebirth. Rebirth unlocks additional mutations.",
		filterAll = "ALL", selected = "SELECTED NODE", level = "Level %d / %d", cost = "Next level: $%s", maxLevel = "MAX LEVEL",
		buy = "BUY", buyMax = "MAX", selectHint = "Select a hex on the graph to view its cost and effect.",
		locked = "Meet the prerequisite node levels first.", available = "This node is available to purchase.", insufficient = "Not enough cash for the next level.",
		loading = "Syncing with server…", ready = "State is saved by the server.", buySuccess = "Level purchased and saved.", buyMaxSuccess = "Levels purchased: %d.",
		error_NOT_READY = "Player data is still loading.", error_INVALID_NODE = "That node does not exist.", error_PREREQUISITE = "Upgrade the prerequisite nodes first.",
		error_MAX_LEVEL = "This node is already at max level.", error_NOT_ENOUGH_CASH = "Not enough cash.", error_BUSY = "A request is already processing. Please wait.",
		error_SAVE_FAILED = "The Rebirth reset could not be safely prepared. Try again.", error_RATE_LIMIT = "Too many requests. Wait a moment.", error_generic = "Purchase failed.",
		syncTimeout = "The server did not respond to the tree snapshot request. Press Retry.",
		syncUnavailable = "The tree service is unavailable on the server. Check CashUpgradeService in Studio.",
		syncPending = "Waiting for Rebirth to finish. The tree will update automatically.",
		nextStep = "NEXT STEP", prereq = "Upgrade first: %s",
		teaserHint = "Upgrade the previous node to unlock this step.", teaserStatus = "This node is still locked.",
		unknownCost = "Price unlocks after upgrading",
		progressHint = "Upgrade an available node — the next step will open automatically.",
		close = "CLOSE", menu = "TREE",
	},
}

-- Extra labels are kept separate so the original RU/UK/EN text remains intact.
local EXTRA_TEXT = {
	ru = {
		retry = "ПОВТОРИТЬ", purchased = "КУПЛЕНО", unknown = "?",
		panHint = "Перетаскивай canvas • колесо или +/- для зума",
		zoomIn = "Приблизить", zoomOut = "Отдалить", zoomReset = "Показать всю ветку",
	},
	uk = {
		retry = "ПОВТОРИТИ", purchased = "КУПЛЕНО", unknown = "?",
		panHint = "Перетягуй canvas • колесо або +/- для зуму",
		zoomIn = "Наблизити", zoomOut = "Віддалити", zoomReset = "Показати всю гілку",
	},
	en = {
		retry = "RETRY", purchased = "OWNED", unknown = "?",
		panHint = "Drag the canvas • wheel or +/- to zoom",
		zoomIn = "Zoom in", zoomOut = "Zoom out", zoomReset = "Fit the whole tree",
	},
}
for language, values in pairs(EXTRA_TEXT) do
	for key, value in pairs(values) do
		TEXT[language][key] = value
	end
end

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
window.Size = UDim2.new(0.98, 0, 0.96, 0)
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
sizeConstraint.MinSize = Vector2.new(320, 400)
sizeConstraint.MaxSize = Vector2.new(1600, 1000)
sizeConstraint.Parent = window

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
	label.TextScaled = false
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.Active = false
	label.Interactable = false
	label.ZIndex = z or 3
	label.Parent = parent
	local stroke = Instance.new("UIStroke")
	stroke.Name = "ReadabilityStroke"
	stroke.Color = Color3.fromRGB(3, 8, 16)
	stroke.Thickness = 0.8
	stroke.Transparency = 0.3
	stroke.Parent = label
	local limit = Instance.new("UITextSizeConstraint")
	limit.Name = "TextSizeLimit"
	limit.MinTextSize = math.max(8, math.floor((fontSize or 14) * 0.65))
	limit.MaxTextSize = fontSize or 14
	limit.Parent = label
	return label
end

local function singleLine(label)
	label.TextWrapped = false
	label.TextScaled = true
	local limit = label:FindFirstChild("TextSizeLimit")
	if limit then limit.MinTextSize = math.min(limit.MinTextSize, 8) end
	return label
end

local header = Instance.new("Frame")
header.Name = "Header"
header.Size = UDim2.new(1, 0, 0, 46)
header.BackgroundTransparency = 1
header.ZIndex = 3
header.Parent = window
local title = makeLabel(header, "Title", "", UDim2.new(0.62, 0, 1, 0), UDim2.new(0, 2, 0, 0), 23, Color3.fromRGB(240, 247, 255), 3)
title.Font = Enum.Font.GothamBlack
local balance = makeLabel(header, "Balance", "", UDim2.new(0.36, 0, 1, 0), UDim2.new(0.62, 0, 0, 0), 17, Color3.fromRGB(255, 213, 111), 3)
balance.TextXAlignment = Enum.TextXAlignment.Right

local warning = makeLabel(window, "RebirthWarning", "", UDim2.new(1, 0, 0, 34), UDim2.new(0, 0, 0, 50), 12, Color3.fromRGB(255, 210, 125), 3)
warning.BackgroundColor3 = Color3.fromRGB(60, 42, 21)
warning.BackgroundTransparency = 0.12
warning.BorderSizePixel = 0
warning.TextXAlignment = Enum.TextXAlignment.Center
Instance.new("UICorner", warning).CornerRadius = UDim.new(0, 8)
local warnStroke = Instance.new("UIStroke")
warnStroke.Color = Color3.fromRGB(255, 189, 83)
warnStroke.Transparency = 0.35
warnStroke.Parent = warning

local uiConnections = {}
local function track(connection)
	if connection then table.insert(uiConnections, connection) end
	return connection
end

singleLine(title)
singleLine(balance)
warning.TextWrapped = true
warning.TextScaled = false

local body = Instance.new("Frame")
body.Name = "TreeBody"
body.BackgroundTransparency = 1
body.Position = UDim2.new(0, 0, 0, 94)
body.Size = UDim2.new(1, 0, 1, -136)
body.ZIndex = 3
body.Parent = window

local graph = Instance.new("ScrollingFrame")
graph.Name = "UpgradeGraph"
graph.BackgroundColor3 = Color3.fromRGB(7, 14, 27)
graph.BackgroundTransparency = 0.12
graph.BorderSizePixel = 0
-- The ScrollingFrame is a viewport, not an input consumer. Custom pointer
-- handling below provides pan/click so a short click is never eaten by scrolling.
graph.Active = false
graph.ScrollingEnabled = false
graph.ScrollingDirection = Enum.ScrollingDirection.XY
graph.ScrollBarThickness = 0
graph.CanvasPosition = Vector2.zero
graph.CanvasSize = UDim2.fromOffset(1000, 700)
graph.ClipsDescendants = true
graph.ZIndex = 3
graph.Parent = body
Instance.new("UICorner", graph).CornerRadius = UDim.new(0, 12)
local graphStroke = Instance.new("UIStroke")
graphStroke.Color = Color3.fromRGB(50, 88, 125)
graphStroke.Transparency = 0.25
graphStroke.Parent = graph

local graphContent = Instance.new("Frame")
graphContent.Name = "GraphContent"
graphContent.BackgroundTransparency = 1
graphContent.BorderSizePixel = 0
graphContent.Active = false
graphContent.Size = UDim2.fromOffset(1000, 700)
graphContent.ZIndex = 3
graphContent.Parent = graph

-- The inspector has a reserved bottom lane and can be dismissed without
-- moving the canvas or changing the hex hitboxes underneath the pointer.
local details = Instance.new("Frame")
details.Name = "SelectedNodePanel"
details.BackgroundColor3 = Color3.fromRGB(15, 27, 44)
details.BackgroundTransparency = 0.04
details.BorderSizePixel = 0
details.Active = true
details.ZIndex = 10
details.Parent = body
Instance.new("UICorner", details).CornerRadius = UDim.new(0, 12)
local detailsStroke = Instance.new("UIStroke")
detailsStroke.Color = Color3.fromRGB(70, 116, 157)
detailsStroke.Transparency = 0.25
detailsStroke.Parent = details

local detailsClose = Instance.new("TextButton")
detailsClose.Name = "CloseInspector"
detailsClose.AnchorPoint = Vector2.new(1, 0)
detailsClose.Position = UDim2.new(1, -5, 0, 5)
detailsClose.Size = UDim2.fromOffset(25, 25)
detailsClose.BackgroundColor3 = Color3.fromRGB(40, 45, 58)
detailsClose.Text = "×"
detailsClose.TextColor3 = Color3.fromRGB(220, 230, 242)
detailsClose.TextSize = 18
detailsClose.Font = Enum.Font.GothamBold
detailsClose.BorderSizePixel = 0
detailsClose.ZIndex = 12
detailsClose.Parent = details
Instance.new("UICorner", detailsClose).CornerRadius = UDim.new(0, 7)

local detailsContent = Instance.new("ScrollingFrame")
detailsContent.Name = "DetailsContent"
detailsContent.BackgroundTransparency = 1
detailsContent.BorderSizePixel = 0
detailsContent.ScrollBarThickness = 4
detailsContent.ScrollBarImageColor3 = Color3.fromRGB(107, 171, 218)
detailsContent.ScrollingDirection = Enum.ScrollingDirection.Y
detailsContent.CanvasSize = UDim2.fromOffset(0, 300)
detailsContent.Position = UDim2.new(0, 10, 0, 8)
detailsContent.Size = UDim2.new(1, -44, 1, -66)
detailsContent.ZIndex = 11
detailsContent.Parent = details
local detailsLayout = Instance.new("UIListLayout")
detailsLayout.FillDirection = Enum.FillDirection.Vertical
detailsLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
detailsLayout.VerticalAlignment = Enum.VerticalAlignment.Top
detailsLayout.SortOrder = Enum.SortOrder.LayoutOrder
detailsLayout.Padding = UDim.new(0, 5)
detailsLayout.Parent = detailsContent
local function updateDetailsCanvas()
	detailsContent.CanvasSize = UDim2.fromOffset(0, math.max(1, detailsLayout.AbsoluteContentSize.Y))
end
track(detailsLayout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(updateDetailsCanvas))
track(detailsContent:GetPropertyChangedSignal("AbsoluteSize"):Connect(updateDetailsCanvas))

local sectionTitle = makeLabel(detailsContent, "SectionTitle", "", UDim2.new(1, -30, 0, 18), UDim2.new(), 12, Color3.fromRGB(159, 193, 224), 11)
sectionTitle.Font = Enum.Font.GothamBold
sectionTitle.LayoutOrder = 1
singleLine(sectionTitle)
local nodeTitle = makeLabel(detailsContent, "NodeTitle", "", UDim2.new(1, 0, 0, 30), UDim2.new(), 19, Color3.fromRGB(246, 249, 255), 11)
nodeTitle.Font = Enum.Font.GothamBlack
nodeTitle.LayoutOrder = 2
singleLine(nodeTitle)
local nodeDescription = makeLabel(detailsContent, "NodeDescription", "", UDim2.new(1, 0, 0, 72), UDim2.new(), 13, Color3.fromRGB(199, 215, 232), 11)
nodeDescription.TextYAlignment = Enum.TextYAlignment.Top
nodeDescription.TextWrapped = true
nodeDescription.AutomaticSize = Enum.AutomaticSize.Y
nodeDescription.Size = UDim2.new(1, 0, 0, 0)
nodeDescription.LayoutOrder = 3
local nodeLevelLabel = makeLabel(detailsContent, "NodeLevel", "", UDim2.new(1, 0, 0, 22), UDim2.new(), 14, Color3.fromRGB(240, 246, 255), 11)
nodeLevelLabel.LayoutOrder = 4
singleLine(nodeLevelLabel)
local nodeCost = makeLabel(detailsContent, "NodeCost", "", UDim2.new(1, 0, 0, 26), UDim2.new(), 14, Color3.fromRGB(255, 211, 119), 11)
nodeCost.LayoutOrder = 5
singleLine(nodeCost)
local nodeStatus = makeLabel(detailsContent, "NodeStatus", "", UDim2.new(1, 0, 0, 58), UDim2.new(), 13, Color3.fromRGB(184, 216, 241), 11)
nodeStatus.TextYAlignment = Enum.TextYAlignment.Top
nodeStatus.TextWrapped = true
nodeStatus.AutomaticSize = Enum.AutomaticSize.Y
nodeStatus.Size = UDim2.new(1, 0, 0, 0)
nodeStatus.LayoutOrder = 6

local buttonRow = Instance.new("Frame")
buttonRow.Name = "PurchaseButtons"
buttonRow.BackgroundTransparency = 1
buttonRow.Position = UDim2.new(0, 10, 1, -54)
buttonRow.Size = UDim2.new(1, -20, 0, 42)
buttonRow.ZIndex = 12
buttonRow.Parent = details

local function stylePurchaseButton(button)
	button.BackgroundColor3 = Color3.fromRGB(35, 134, 102)
	button.TextColor3 = Color3.fromRGB(241, 255, 249)
	button.Text = ""
	button.TextSize = 15
	button.TextScaled = true
	button.TextWrapped = false
	button.Font = Enum.Font.GothamBlack
	button.BorderSizePixel = 0
	button.ZIndex = 12
	Instance.new("UICorner", button).CornerRadius = UDim.new(0, 9)
	local textLimit = Instance.new("UITextSizeConstraint")
	textLimit.MinTextSize = 10
	textLimit.MaxTextSize = 15
	textLimit.Parent = button
	local stroke = Instance.new("UIStroke")
	stroke.Name = "PurchaseStroke"
	stroke.Color = Color3.fromRGB(110, 236, 188)
	stroke.Thickness = 1.2
	stroke.Parent = button
	return button
end

local function newPurchaseButton(name)
	local button = stylePurchaseButton(Instance.new("TextButton"))
	button.Name = name
	return button
end
local buyButton = newPurchaseButton("BuyUpgrade")
buyButton.Size = UDim2.new(0.62, -4, 1, 0)
buyButton.Position = UDim2.new(0, 0, 0, 0)
buyButton.Parent = buttonRow
local buyStroke = buyButton:FindFirstChild("PurchaseStroke")
local buyMaxButton = newPurchaseButton("BuyMaxUpgrade")
buyMaxButton.Size = UDim2.new(0.38, -4, 1, 0)
buyMaxButton.Position = UDim2.new(0.62, 4, 0, 0)
buyMaxButton.Parent = buttonRow
local buyMaxStroke = buyMaxButton:FindFirstChild("PurchaseStroke")
local retryButton = newPurchaseButton("RetrySnapshot")
retryButton.Size = UDim2.new(1, 0, 1, 0)
retryButton.Position = UDim2.new(0, 0, 0, 0)
retryButton.BackgroundColor3 = Color3.fromRGB(117, 76, 30)
retryButton.Parent = buttonRow
retryButton.Visible = false
local retryStroke = retryButton:FindFirstChild("PurchaseStroke")
retryStroke.Color = Color3.fromRGB(255, 190, 100)

-- Compact zoom controls remain outside the draggable canvas input region.
local zoomControls = Instance.new("Frame")
zoomControls.Name = "HexZoomControls"
zoomControls.BackgroundTransparency = 1
zoomControls.Active = true
zoomControls.Size = UDim2.fromOffset(104, 34)
zoomControls.Position = UDim2.new(1, -112, 0, 8)
zoomControls.ZIndex = 20
zoomControls.Parent = body
local function makeZoomButton(name, textValue, x)
	local button = Instance.new("TextButton")
	button.Name = name
	button.Position = UDim2.fromOffset(x, 0)
	button.Size = UDim2.fromOffset(32, 34)
	button.BackgroundColor3 = Color3.fromRGB(25, 43, 62)
	button.Text = textValue
	button.TextColor3 = Color3.fromRGB(220, 239, 255)
	button.TextSize = 20
	button.Font = Enum.Font.GothamBold
	button.BorderSizePixel = 0
	button.ZIndex = 21
	button.Parent = zoomControls
	Instance.new("UICorner", button).CornerRadius = UDim.new(0, 8)
	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(91, 151, 196)
	stroke.Thickness = 1
	stroke.Parent = button
	return button
end
local zoomOutButton = makeZoomButton("ZoomOut", "−", 0)
local zoomInButton = makeZoomButton("ZoomIn", "+", 36)
local zoomResetButton = makeZoomButton("ZoomReset", "⌂", 72)

local panHint = makeLabel(window, "PanHint", "", UDim2.new(0.7, 0, 0, 24), UDim2.new(0, 10, 1, -34), 10, Color3.fromRGB(137, 169, 198), 4)
singleLine(panHint)
local closeButton = Instance.new("TextButton")
closeButton.Name = "CloseTree"
closeButton.AnchorPoint = Vector2.new(0.5, 1)
closeButton.Position = UDim2.new(0.5, 0, 1, -4)
closeButton.Size = UDim2.fromOffset(46, 30)
closeButton.BackgroundColor3 = Color3.fromRGB(83, 35, 46)
closeButton.Text = "×"
closeButton.TextColor3 = Color3.fromRGB(255, 236, 238)
closeButton.TextSize = 24
closeButton.Font = Enum.Font.GothamBlack
closeButton.BorderSizePixel = 0
closeButton.ZIndex = 5
closeButton.Parent = window
Instance.new("UICorner", closeButton).CornerRadius = UDim.new(0, 9)
local closeStroke = Instance.new("UIStroke")
closeStroke.Color = Color3.fromRGB(255, 111, 124)
closeStroke.Thickness = 1
closeStroke.Parent = closeButton
local closeTextLimit = Instance.new("UITextSizeConstraint")
closeTextLimit.MinTextSize = 16
closeTextLimit.MaxTextSize = 24
closeTextLimit.Parent = closeButton

local snapshot = { Ready = false, Levels = {}, Money = 0, Modifiers = {} }
local syncStatusKey = "loading"
local snapshotRequestSerial = 0
local LOADING_RETRY_LIMIT = 4
local LOADING_RETRY_DELAY = 0.5
local loadingRetryCount = 0
local selectedNodeId = nil
local nodeButtons = {}
local connectionFrames = {}
local busy = false
local messageKey = "loading"
local noticeKey = nil
local noticeCount = 0
local refreshDetails
local updateTreeVisuals
local layoutGraph
local resetView
local DRAG_THRESHOLD = 8
local dragState = nil
local clickCandidate = nil
local inspectorHeight = 164
local bodyHeightOverride = nil
local GRAPH_TOP_INSET = 44
local destroyed = false
local hasOpened = false

-- Atlas metadata is presentation-only. Invalid or unloaded images leave the
-- original native-text icon/fog fallback visible.
local atlasConfig = Config.Atlas
local function validAtlasCell(cell)
	if typeof(atlasConfig) ~= "table" or typeof(cell) ~= "table" then return false end
	local col, row = tonumber(cell.Column), tonumber(cell.Row)
	local columns, rows = tonumber(atlasConfig.Columns), tonumber(atlasConfig.Rows)
	if not col or not row or not columns or not rows then return false end
	return col >= 0 and row >= 0 and col < columns and row < rows
		and col % 1 == 0 and row % 1 == 0
end
local function applyAtlasCell(image, cell)
	if not image or typeof(atlasConfig) ~= "table" or typeof(atlasConfig.AssetId) ~= "string" then return false end
	if not validAtlasCell(cell) then return false end
	local cellW, cellH = tonumber(atlasConfig.CellWidth), tonumber(atlasConfig.CellHeight)
	if not cellW or not cellH or cellW <= 0 or cellH <= 0 then return false end
	local col, row = tonumber(cell.Column), tonumber(cell.Row)
	local offset = Vector2.new(col * cellW, row * cellH)
	local size = Vector2.new(cellW, cellH)
	if image.Image ~= atlasConfig.AssetId then image.Image = atlasConfig.AssetId end
	if image.ImageRectOffset ~= offset then image.ImageRectOffset = offset end
	if image.ImageRectSize ~= size then image.ImageRectSize = size end
	if image.ScaleType ~= Enum.ScaleType.Fit then image.ScaleType = Enum.ScaleType.Fit end
	return true
end
local function makeAtlasIcon(parent, node)
	if not validAtlasCell(node.AtlasCell) then return nil end
	local image = Instance.new("ImageLabel")
	image.Name = "AtlasIcon"
	image.BackgroundTransparency = 1
	image.BorderSizePixel = 0
	image.Active = false
	image.Interactable = false
	-- Keep the image eligible for loading while it is transparent. Hiding it
	-- until IsLoaded can otherwise create a circular wait in Studio.
	image.Visible = true
	image.ZIndex = 5 -- below labels (6) and the node hitbox (9)
	image.ImageTransparency = 1
	if not applyAtlasCell(image, node.AtlasCell) then return nil end
	image.Parent = parent
	return image
end
local function atlasImageLoaded(image)
	if not image then return false end
	local ok, loaded = pcall(function() return image.IsLoaded end)
	return ok and loaded == true
end
local function refreshAtlasState(state)
	if not state or not state.AtlasIcon then return end
	state.AtlasReady = atlasImageLoaded(state.AtlasIcon)
	if layoutGraph then layoutGraph() end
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
local nodeById = Config.NodeById

local function nodeAccent(node)
	return node.Accent or Config.Branches[node.Branch].Accent
end
local function currentNodeCost(node)
	local level = nodeLevel(node.Id)
	return (level < node.MaxLevel) and math.max(1, math.floor(node.BaseCost * (node.CostMultiplier ^ level) + 0.5)) or nil
end

-- Fog of war: starters are open; a parent at level >= 1 opens its child.
-- A visible but unopened child is a single ??? teaser, never a deep spoiler.
local function isStartNode(node)
	return (node.Row or 1) == 1 or #(node.Prerequisites or {}) == 0
end
local function isNodeOpen(node)
	if nodeLevel(node.Id) > 0 or isStartNode(node) then return true end
	for _, prerequisite in ipairs(node.Prerequisites or {}) do
		if nodeLevel(prerequisite.Id) >= 1 then return true end
	end
	return false
end
local function isNodeVisible(node)
	if isNodeOpen(node) then return true end
	for _, prerequisite in ipairs(node.Prerequisites or {}) do
		local parent = nodeById[prerequisite.Id]
		if parent and isNodeOpen(parent) then return true end
	end
	return false
end
local function isNodeTeaser(node)
	return isNodeVisible(node) and not isNodeOpen(node)
end
local function missingPrerequisiteText(node)
	local names = {}
	for _, prerequisite in ipairs(node.Prerequisites or {}) do
		local required = math.max(1, math.floor(tonumber(prerequisite.Level) or 1))
		if nodeLevel(prerequisite.Id) < required then
			local parent = nodeById[prerequisite.Id]
			if parent then table.insert(names, localized(parent.Name)) end
		end
	end
	if #names == 0 then return "" end
	return string.format(tr("prereq"), table.concat(names, ", "))
end

local function shortText(ru, uk, en)
	return { ru = ru, uk = uk, en = en }
end
-- Short hex labels are separate from the full names/descriptions in the config.
local HEX_SHORT = {
	quick_hands = { name = shortText("БЫСТРЫЕ РУКИ", "ШВИДКІ РУКИ", "QUICK HANDS"), bonus = shortText("+8% скорость спина", "+8% швидкість спіна", "+8% spin speed") },
	multi_open = { name = shortText("ЗАЛП", "ЗАЛП", "BURST"), bonus = shortText("+1 кейс за уровень", "+1 кейс за рівень", "+1 case per level") },
	auto_chain = { name = shortText("АВТОЦЕПОЧКА", "АВТОЛАНЦЮЖОК", "AUTO CHAIN"), bonus = shortText("-8% пауза", "-8% пауза", "-8% auto delay") },
	bonus_spin = { name = shortText("БОНУС-SPIN", "БОНУС-СПІН", "BONUS SPIN"), bonus = shortText("+3,5% бонус-спина", "+3,5% бонус-спіна", "+3.5% bonus spin") },
	combo_engine = { name = shortText("КОМБО", "КОМБО", "COMBO"), bonus = shortText("+1,25% кэшбэк", "+1,25% кешбек", "+1.25% cashback") },
	skin_broker = { name = shortText("СКУПЩИК", "СКУПНИК", "BROKER"), bonus = shortText("+6% продажа", "+6% продаж", "+6% sales") },
	premium_appraiser = { name = shortText("ОЦЕНЩИК", "ОЦІНЮВАЧ", "APPRAISER"), bonus = shortText("+12% редкие тиры", "+12% рідкісні тири", "+12% rare tiers") },
	case_coupon = { name = shortText("КУПОН", "КУПОН", "COUPON"), bonus = shortText("-2,5% цена кейса", "-2,5% ціна кейса", "-2.5% case price") },
	opening_cashback = { name = shortText("КЭШБЕК", "КЕШБЕК", "CASHBACK"), bonus = shortText("+2,5% кэшбэк", "+2,5% кешбек", "+2.5% cashback") },
	piggy_clock = { name = shortText("КОПИЛКА", "СКАРБНИЧКА", "PIGGY"), bonus = shortText("+8% копилка", "+8% скарбничка", "+8% Piggy Bank") },
	keen_eye = { name = shortText("ВЗГЛЯД", "ОКО", "KEEN EYE"), bonus = shortText("+4% редкие тиры", "+4% рідкісні тири", "+4% rare weights") },
	mutation_spark = { name = shortText("МУТАЦИЯ", "МУТАЦІЯ", "MUTATION"), bonus = shortText("+8% мутация", "+8% мутація", "+8% mutation") },
	upgrader_edge = { name = shortText("АПГРЕЙДЕР", "АПГРЕЙДЕР", "UPGRADER"), bonus = shortText("-4% апгрейдер", "-4% апгрейдер", "-4% Upgrader") },
	ultra_compass = { name = shortText("КОМПАС", "КОМПАС", "COMPASS"), bonus = shortText("+4% ультра", "+4% ультра", "+4% ultra") },
	frost_fortune = { name = shortText("ФОРТУНА", "ФОРТUNА", "FORTUNE"), bonus = shortText("+3,5% редкие тиры", "+3,5% рідкісні тири", "+3.5% rare weights") },
	winter_core = { name = shortText("СЕРДЦЕ", "СЕРЦЕ", "CORE"), bonus = shortText("Финальный перк", "Фінальний перк", "Final perk") },
}
local function hexShortName(node)
	local entry = HEX_SHORT[node.Id]
	return entry and localized(entry.name) or localized(node.Name)
end
local function hexShortBonus(node)
	local entry = HEX_SHORT[node.Id]
	return entry and localized(entry.bonus) or localized(node.Description)
end

-- Flat-top axial coordinates. Every prerequisite is one hex step away.
-- winter_core=(0,0) touches combo_engine=(1,-1), piggy_clock=(0,-1)
-- and frost_fortune=(-1,0), its three upper neighboring hexes.
local NODE_AXIAL = {
	quick_hands = { q = 5, r = -4 },
	multi_open = { q = 4, r = -3 },
	auto_chain = { q = 3, r = -2 },
	bonus_spin = { q = 2, r = -2 },
	combo_engine = { q = 1, r = -1 },
	skin_broker = { q = 2, r = -5 },
	premium_appraiser = { q = 1, r = -4 },
	case_coupon = { q = 0, r = -3 },
	opening_cashback = { q = 0, r = -2 },
	piggy_clock = { q = 0, r = -1 },
	keen_eye = { q = -5, r = 1 },
	mutation_spark = { q = -4, r = 1 },
	upgrader_edge = { q = -3, r = 0 },
	ultra_compass = { q = -2, r = 0 },
	frost_fortune = { q = -1, r = 0 },
	winter_core = { q = 0, r = 0 },
}
local HEX_RADIUS = 52
local GRID_RADIUS = 64 -- wider seams make every parent/child connector visible
local CANVAS_PADDING = 64
local SQRT3 = math.sqrt(3)
local MIN_ZOOM = 0.2 -- narrow screens can still fit the complete hex map
local MAX_ZOOM = 1.65
local function axialToPixel(q, r)
	return Vector2.new(1.5 * GRID_RADIUS * q, SQRT3 * GRID_RADIUS * (r + q / 2))
end
local rawCenters = {}
local minRawX, maxRawX, minRawY, maxRawY = math.huge, -math.huge, math.huge, -math.huge
for _, node in ipairs(Config.Nodes) do
	local axial = NODE_AXIAL[node.Id] or { q = 0, r = 0 }
	local point = axialToPixel(axial.q, axial.r)
	rawCenters[node.Id] = point
	minRawX, maxRawX = math.min(minRawX, point.X), math.max(maxRawX, point.X)
	minRawY, maxRawY = math.min(minRawY, point.Y), math.max(maxRawY, point.Y)
end
local BASE_CENTERS = {}
for id, point in pairs(rawCenters) do
	BASE_CENTERS[id] = Vector2.new(
		point.X - minRawX + CANVAS_PADDING + HEX_RADIUS,
		point.Y - minRawY + CANVAS_PADDING + SQRT3 * HEX_RADIUS / 2
	)
end
local BASE_CANVAS_SIZE = Vector2.new(
	maxRawX - minRawX + 2 * HEX_RADIUS + 2 * CANVAS_PADDING,
	maxRawY - minRawY + SQRT3 * HEX_RADIUS + 2 * CANVAS_PADDING
)
local zoom = 1
local currentContentSize = Vector2.zero
local contentOffset = Vector2.zero

-- Links are decorative and hidden together with deep fog nodes.
for _, node in ipairs(Config.Nodes) do
	for _, prerequisite in ipairs(node.Prerequisites or {}) do
		local source = nodeById[prerequisite.Id]
		if source then
			local line = Instance.new("Frame")
			line.Name = "Link_" .. source.Id .. "_" .. node.Id
			line.AnchorPoint = Vector2.new(0.5, 0.5)
			line.Position = UDim2.fromOffset(0, 0)
			line.Size = UDim2.fromOffset(1, 3)
			line.BackgroundColor3 = Color3.fromRGB(55, 72, 94)
			line.BorderSizePixel = 0
			line.Active = false
			line.Interactable = false
			-- Connectors sit above the hex fills but below node labels/hitboxes.
			-- Their endpoints stop at the hex boundaries, so they do not cross text.
			line.ZIndex = 5
			line.Visible = false
			line.Parent = graphContent
			Instance.new("UICorner", line).CornerRadius = UDim.new(0, 1)
			table.insert(connectionFrames, {
				Frame = line,
				From = source.Id,
				To = node.Id,
				Required = math.max(1, math.floor(tonumber(prerequisite.Level) or 1)),
			})
		end
	end
end

local flatVertices = {
	Vector2.new(HEX_RADIUS, 0),
	Vector2.new(HEX_RADIUS / 2, SQRT3 * HEX_RADIUS / 2),
	Vector2.new(-HEX_RADIUS / 2, SQRT3 * HEX_RADIUS / 2),
	Vector2.new(-HEX_RADIUS, 0),
	Vector2.new(-HEX_RADIUS / 2, -SQRT3 * HEX_RADIUS / 2),
	Vector2.new(HEX_RADIUS / 2, -SQRT3 * HEX_RADIUS / 2),
}

local function placeNodeLabel(label, center, size, fontSize, z)
	label.AnchorPoint = Vector2.new(0.5, 0.5)
	label.Position = UDim2.new(0.5, center.X * z, 0.5, center.Y * z)
	label.Size = UDim2.fromOffset(size.X * z, size.Y * z)
	label.TextSize = math.max(7, fontSize * z)
	label.Active = false
	label.ZIndex = 6
	local limit = label:FindFirstChild("TextSizeLimit")
	if limit then
		limit.MinTextSize = math.max(6, fontSize * z * 0.65)
		limit.MaxTextSize = math.max(8, fontSize * z)
	end
end

local function placeNodeImage(image, center, size, z)
	if not image then return end
	image.AnchorPoint = Vector2.new(0.5, 0.5)
	image.Position = UDim2.new(0.5, center.X * z, 0.5, center.Y * z)
	image.Size = UDim2.fromOffset(size.X * z, size.Y * z)
	image.Active = false
	image.Interactable = false
	image.ZIndex = 5
end

local function setRootLine(frame, a, b, thickness)
	local delta = b - a
	local length = math.sqrt(delta.X * delta.X + delta.Y * delta.Y)
	frame.AnchorPoint = Vector2.new(0.5, 0.5)
	-- Root edges are positioned relative to their root's center.
	frame.Position = UDim2.new(0.5, (a.X + b.X) / 2, 0.5, (a.Y + b.Y) / 2)
	frame.Size = UDim2.fromOffset(math.max(1, length), math.max(1, thickness))
	frame.Rotation = math.deg(math.atan2(delta.Y, delta.X))
end

local function setCanvasLine(frame, a, b, thickness)
	local delta = b - a
	local length = math.sqrt(delta.X * delta.X + delta.Y * delta.Y)
	frame.AnchorPoint = Vector2.new(0.5, 0.5)
	-- Canvas links use content-offset coordinates, not the parent's half-size.
	frame.Position = UDim2.fromOffset((a.X + b.X) / 2, (a.Y + b.Y) / 2)
	frame.Size = UDim2.fromOffset(math.max(1, length), math.max(1, thickness))
	frame.Rotation = math.deg(math.atan2(delta.Y, delta.X))
end

for _, node in ipairs(Config.Nodes) do
	local root = Instance.new("Frame")
	root.Name = "Node_" .. node.Id
	root.AnchorPoint = Vector2.new(0.5, 0.5)
	root.Position = UDim2.fromOffset(0, 0)
	root.Size = UDim2.fromOffset(2 * HEX_RADIUS, SQRT3 * HEX_RADIUS)
	root.BackgroundTransparency = 1
	root.BorderSizePixel = 0
	root.Active = false
	root.ZIndex = 3
	root.Visible = false
	root.Parent = graphContent

	-- Three 1:sqrt(3) rectangles rotated by 0/60/120 degrees have the exact
	-- union of a flat-top regular hexagon. They are opaque to avoid alpha seams.
	local fills = {}
	for index = 0, 2 do
		local fill = Instance.new("Frame")
		fill.Name = "HexFill" .. index
		fill.AnchorPoint = Vector2.new(0.5, 0.5)
		fill.Position = UDim2.fromScale(0.5, 0.5)
		fill.Size = UDim2.fromOffset(HEX_RADIUS, SQRT3 * HEX_RADIUS)
		fill.Rotation = index * 60
		fill.BackgroundColor3 = Color3.fromRGB(23, 31, 43)
		fill.BackgroundTransparency = 0
		fill.BorderSizePixel = 0
		fill.Active = false
		fill.Interactable = false
		fill.ZIndex = 3
		fill.Parent = root
		table.insert(fills, fill)
	end

	-- Six native rectangular edges provide a crisp outline and a UIStroke glow.
	local edges = {}
	for index = 0, 5 do
		local a = flatVertices[index + 1]
		local b = flatVertices[(index % 6) + 1]
		local edge = Instance.new("Frame")
		edge.Name = "HexEdge" .. index
		edge.AnchorPoint = Vector2.new(0.5, 0.5)
		edge.BackgroundColor3 = nodeAccent(node)
		edge.BackgroundTransparency = 0
		edge.BorderSizePixel = 0
		edge.Active = false
		edge.Interactable = false
		edge.ZIndex = 4
		edge.Parent = root
		local stroke = Instance.new("UIStroke")
		stroke.Name = "HexEdgeStroke"
		stroke.Color = nodeAccent(node)
		stroke.Thickness = 3
		stroke.Transparency = 0.35
		stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		stroke.Parent = edge
		table.insert(edges, { Frame = edge, Stroke = stroke, A = a, B = b })
	end

	-- Native text is the supported fallback: no unverified external atlas or
	-- SVG/data-URI dependency is needed for the tree to remain usable.
	local iconGlyph = tostring(node.Icon or "")
	if iconGlyph == "" then iconGlyph = string.sub(node.Branch or "?", 1, 1) end
	local icon = makeLabel(root, "Icon", iconGlyph, UDim2.fromOffset(30, 30), UDim2.new(), 18, nodeAccent(node), 6)
	icon.AnchorPoint = Vector2.new(0.5, 0.5)
	icon.Font = Enum.Font.GothamBlack
	icon.TextXAlignment = Enum.TextXAlignment.Center
	icon.TextYAlignment = Enum.TextYAlignment.Center
	singleLine(icon)

	local unknownIcon = makeLabel(root, "UnknownIcon", "?", UDim2.fromOffset(70, 46), UDim2.new(), 34, Color3.fromRGB(205, 214, 228), 7)
	unknownIcon.AnchorPoint = Vector2.new(0.5, 0.5)
	unknownIcon.TextXAlignment = Enum.TextXAlignment.Center
	singleLine(unknownIcon)
	unknownIcon.Visible = false

	local atlasIcon = makeAtlasIcon(root, node)

	local name = makeLabel(root, "NodeName", "", UDim2.fromOffset(70, 18), UDim2.new(), 11, Color3.fromRGB(239, 246, 255), 6)
	name.AnchorPoint = Vector2.new(0.5, 0.5)
	name.TextXAlignment = Enum.TextXAlignment.Center
	singleLine(name)
	local bonus = makeLabel(root, "NodeBonus", "", UDim2.fromOffset(74, 16), UDim2.new(), 9, nodeAccent(node), 6)
	bonus.AnchorPoint = Vector2.new(0.5, 0.5)
	bonus.TextXAlignment = Enum.TextXAlignment.Center
	singleLine(bonus)
	local price = makeLabel(root, "NodePrice", "", UDim2.fromOffset(74, 16), UDim2.new(), 10, Color3.fromRGB(255, 211, 119), 6)
	price.AnchorPoint = Vector2.new(0.5, 0.5)
	price.TextXAlignment = Enum.TextXAlignment.Center
	singleLine(price)
	local badge = makeLabel(root, "NodeLevel", "", UDim2.fromOffset(70, 14), UDim2.new(), 10, Color3.fromRGB(199, 220, 239), 6)
	badge.AnchorPoint = Vector2.new(0.5, 0.5)
	badge.TextXAlignment = Enum.TextXAlignment.Center
	singleLine(badge)
	local teaser = makeLabel(root, "Teaser", "", UDim2.fromOffset(74, 14), UDim2.new(), 9, Color3.fromRGB(155, 166, 182), 6)
	teaser.AnchorPoint = Vector2.new(0.5, 0.5)
	teaser.TextXAlignment = Enum.TextXAlignment.Center
	singleLine(teaser)
	teaser.Visible = false

	-- One transparent button fills the complete hex bounds. Decorative frames
	-- and labels stay Active=false; this is the node-specific input target.
	-- The geometric router used by its events rejects the rectangular corners,
	-- so overlapping bounds can never select a neighbouring hex.
	local hitbox = Instance.new("TextButton")
	hitbox.Name = "NodeHitbox"
	hitbox.Position = UDim2.new()
	hitbox.Size = UDim2.new(1, 0, 1, 0)
	hitbox.BackgroundTransparency = 1
	hitbox.Text = ""
	hitbox.TextTransparency = 1
	hitbox.BorderSizePixel = 0
	hitbox.Active = true
	hitbox.Interactable = true
	hitbox.AutoButtonColor = false
	hitbox.ZIndex = 9
	hitbox.Visible = true
	hitbox.Parent = root

	nodeButtons[node.Id] = {
		Root = root, Hitbox = hitbox, Fills = fills, Edges = edges, Icon = icon, UnknownIcon = unknownIcon,
		AtlasIcon = atlasIcon, AtlasReady = false,
		Name = name, Bonus = bonus, Price = price, Badge = badge, Teaser = teaser,
		Node = node, Center = Vector2.zero, Mode = "hidden",
	}
	local state = nodeButtons[node.Id]
	if state.AtlasIcon then
		local ok, signal = pcall(function()
			return state.AtlasIcon:GetPropertyChangedSignal("IsLoaded")
		end)
		if ok and signal then
			track(signal:Connect(function() refreshAtlasState(state) end))
		end
		refreshAtlasState(state)
	end
end

local function refreshLocalizedTexts()
	locale = getLocale()
	title.Text = tr("title")
	warning.Text = tr("reset")
	sectionTitle.Text = tr("selected")
	buyButton.Text = tr("buy")
	buyMaxButton.Text = tr("buyMax")
	retryButton.Text = tr("retry")
	panHint.Text = tr("panHint")
	zoomInButton:SetAttribute("Tooltip", tr("zoomIn"))
	zoomOutButton:SetAttribute("Tooltip", tr("zoomOut"))
	zoomResetButton:SetAttribute("Tooltip", tr("zoomReset"))
	local menuGui = playerGui:FindFirstChild("UnifiedRightMenuGui")
	local menuButton = menuGui and menuGui:FindFirstChild("MenuCashUpgrades", true)
	local caption = menuButton and menuButton:FindFirstChild("Caption")
	if caption and caption:IsA("TextLabel") then caption.Text = tr("menu") end
end

local function graphMetrics()
	local camera = workspace.CurrentCamera
	local viewport = camera and camera.ViewportSize or Vector2.new(1280, 720)
	local width = graph.AbsoluteSize.X
	local height = graph.AbsoluteSize.Y
	if width <= 1 then width = viewport.X * 0.9 end
	if height <= 1 then height = viewport.Y * 0.7 end
	return math.max(1, width), math.max(1, height)
end

local function clampCanvasPosition(position)
	local viewportW, viewportH = graphMetrics()
	return Vector2.new(
		math.clamp(position.X, 0, math.max(0, currentContentSize.X - viewportW)),
		math.clamp(position.Y, 0, math.max(0, currentContentSize.Y - viewportH))
	)
end

local function layoutNodeContent(state, z)
	local compact = z < 0.62
	local mode = state.Mode
	local teaserMode = mode == "teaser"
	local atlasCell = state.Node.AtlasCell
	if teaserMode and typeof(atlasConfig) == "table" then
		atlasCell = atlasConfig.PlaceholderCell or atlasCell
	end
	local atlasApplied = state.AtlasIcon and applyAtlasCell(state.AtlasIcon, atlasCell) or false
	local atlasReady = atlasApplied and state.AtlasReady == true
	local rootVisible = state.Root.Visible ~= false
	state.Icon.Visible = rootVisible and not teaserMode and not compact and not atlasReady
	state.UnknownIcon.Visible = rootVisible and teaserMode and not atlasReady
	state.Teaser.Visible = teaserMode
	state.Name.Visible = not teaserMode
	state.Bonus.Visible = not teaserMode and not compact
	state.Price.Visible = false
	state.Badge.Visible = not teaserMode and not compact
	if state.AtlasIcon then
		local atlasTransparency = 1
		if atlasReady then
			atlasTransparency = teaserMode and 0.35 or 0
		end
		state.AtlasIcon.ImageTransparency = atlasTransparency
		-- Transparent while loading, opaque only after IsLoaded. This keeps the
		-- image in the render tree so Studio can actually fetch its content.
		state.AtlasIcon.Visible = rootVisible and (not compact or teaserMode)
	end
	if teaserMode then
		placeNodeLabel(state.UnknownIcon, Vector2.new(0, -5), Vector2.new(70, 46), 34, z)
		placeNodeImage(state.AtlasIcon, Vector2.new(0, -5), Vector2.new(70, 46), z)
		placeNodeLabel(state.Teaser, Vector2.new(0, 27), Vector2.new(74, 14), 9, z)
		return
	end
	if mode == "owned" or mode == "max" then
		placeNodeLabel(state.Icon, Vector2.new(0, -29), Vector2.new(20, 20), 12, z)
		placeNodeImage(state.AtlasIcon, Vector2.new(0, -29), Vector2.new(20, 20), z)
		placeNodeLabel(state.Name, Vector2.new(0, -9), Vector2.new(76, 18), 11, z)
		placeNodeLabel(state.Badge, Vector2.new(0, 9), Vector2.new(76, 18), 14, z)
		placeNodeLabel(state.Bonus, Vector2.new(0, 26), Vector2.new(76, 14), 9, z)
		state.Price.Visible = mode ~= "max" and not compact
		placeNodeLabel(state.Price, Vector2.new(0, 39), Vector2.new(76, 12), 9, z)
	else
		placeNodeLabel(state.Icon, Vector2.new(0, -30), Vector2.new(20, 20), 12, z)
		placeNodeImage(state.AtlasIcon, Vector2.new(0, -30), Vector2.new(20, 20), z)
		placeNodeLabel(state.Name, Vector2.new(0, -10), Vector2.new(76, 18), 11, z)
		placeNodeLabel(state.Bonus, Vector2.new(0, 8), Vector2.new(78, 14), 9, z)
		placeNodeLabel(state.Price, Vector2.new(0, 25), Vector2.new(78, 14), 10, z)
		state.Price.Visible = not compact
		placeNodeLabel(state.Badge, Vector2.new(0, 39), Vector2.new(74, 12), 9, z)
	end
end

layoutGraph = function()
	if destroyed then return end
	local viewportW, viewportH = graphMetrics()
	local scaledBase = Vector2.new(BASE_CANVAS_SIZE.X * zoom, BASE_CANVAS_SIZE.Y * zoom)
	local contentW = math.max(viewportW, scaledBase.X)
	local contentH = math.max(viewportH, scaledBase.Y)
	currentContentSize = Vector2.new(contentW, contentH)
	contentOffset = Vector2.new((contentW - scaledBase.X) / 2, (contentH - scaledBase.Y) / 2)
	graphContent.Size = UDim2.fromOffset(contentW, contentH)
	graph.CanvasSize = UDim2.fromOffset(contentW, contentH)

	for _, node in ipairs(Config.Nodes) do
		local state = nodeButtons[node.Id]
		if state then
			local base = BASE_CENTERS[node.Id]
			local center = Vector2.new(base.X * zoom + contentOffset.X, base.Y * zoom + contentOffset.Y)
			state.Center = center
			state.Root.Position = UDim2.fromOffset(center.X, center.Y)
			state.Root.Size = UDim2.fromOffset(2 * HEX_RADIUS * zoom, SQRT3 * HEX_RADIUS * zoom)
			for _, fill in ipairs(state.Fills) do
				fill.Size = UDim2.fromOffset(HEX_RADIUS * zoom, SQRT3 * HEX_RADIUS * zoom)
			end
			for _, edge in ipairs(state.Edges) do
				setRootLine(edge.Frame, edge.A * zoom, edge.B * zoom, math.max(1, 2 * zoom))
				edge.Stroke.Thickness = math.max(1, 3 * zoom)
			end
			layoutNodeContent(state, zoom)
		end
	end

	for _, entry in ipairs(connectionFrames) do
		local from = nodeButtons[entry.From]
		local to = nodeButtons[entry.To]
		local visible = from and to and from.Root.Visible and to.Root.Visible
		entry.Frame.Visible = false
		if visible then
			local delta = to.Center - from.Center
			local length = delta.Magnitude
			if length > 0.001 then
				-- Every prerequisite is an adjacent flat-top hex. Stop each line
				-- at the two apothem boundaries, leaving a real visible bridge
				-- in the seam instead of hiding a center-to-center line underneath.
				local direction = delta / length
				local inset = SQRT3 * HEX_RADIUS * zoom / 2
				local a = from.Center + direction * inset
				local b = to.Center - direction * inset
				entry.Frame.Visible = (b - a).Magnitude > 0.5
				if entry.Frame.Visible then
					setCanvasLine(entry.Frame, a, b, math.max(1, 3 * zoom))
				end
			end
			local met = nodeLevel(entry.From) >= entry.Required
			local active = met and nodeLevel(entry.To) > 0
			if active then
				entry.Frame.BackgroundColor3 = Color3.fromRGB(101, 230, 169)
				entry.Frame.BackgroundTransparency = 0.05
			elseif met then
				entry.Frame.BackgroundColor3 = nodeAccent(to.Node)
				entry.Frame.BackgroundTransparency = 0.18
			else
				entry.Frame.BackgroundColor3 = Color3.fromRGB(75, 100, 130)
				entry.Frame.BackgroundTransparency = 0.28
			end
		end
	end
	graph.CanvasPosition = clampCanvasPosition(graph.CanvasPosition)
end

updateTreeVisuals = function()
	local selectedNode = selectedNodeId and nodeById[selectedNodeId]
	if selectedNodeId and (not selectedNode or not isNodeVisible(selectedNode)) then
		selectedNodeId = nil
		noticeKey = nil
	end

	for id, state in pairs(nodeButtons) do
		local node = state.Node
		local visible = isNodeVisible(node)
		local teaser = visible and isNodeTeaser(node)
		local open = visible and isNodeOpen(node)
		local level = nodeLevel(id)
		local maxed = level >= node.MaxLevel
		local owned = level > 0
		local requirements = prerequisitesMet(node)
		local cost = currentNodeCost(node)
		local affordable = cost ~= nil and (tonumber(snapshot.Money) or 0) >= cost
		local mode = "hidden"
		if teaser then
			mode = "teaser"
		elseif maxed then
			mode = "max"
		elseif owned then
			mode = "owned"
		elseif open and requirements then
			mode = "available"
		elseif open then
			mode = "locked"
		end
		state.Mode = mode
		state.Root.Visible = visible

		local fillColor = Color3.fromRGB(23, 31, 43)
		local edgeColor = Color3.fromRGB(64, 78, 96)
		local strokeTransparency = 0.35
		local edgeThickness = 1.5
		if mode == "teaser" then
			fillColor = Color3.fromRGB(25, 30, 40)
			edgeColor = Color3.fromRGB(105, 116, 132)
			strokeTransparency = 0.2
		elseif mode == "max" then
			fillColor = Color3.fromRGB(139, 94, 25)
			edgeColor = Color3.fromRGB(255, 218, 126)
			strokeTransparency = 0
			edgeThickness = 3
		elseif mode == "owned" then
			fillColor = Color3.fromRGB(82, 60, 25)
			edgeColor = Color3.fromRGB(255, 190, 85)
			strokeTransparency = 0.05
			edgeThickness = 2.5
		elseif mode == "available" then
			fillColor = Color3.fromRGB(22, 48, 65)
			edgeColor = affordable and nodeAccent(node) or Color3.fromRGB(255, 183, 77)
			strokeTransparency = 0.12
			edgeThickness = 3
		elseif mode == "locked" then
			fillColor = Color3.fromRGB(28, 35, 47)
			edgeColor = Color3.fromRGB(120, 132, 148)
			strokeTransparency = 0.25
		end
		if selectedNodeId == id and visible then
			edgeColor = Color3.fromRGB(255, 239, 184)
			edgeThickness = math.max(edgeThickness, 4)
			strokeTransparency = 0
		end
		for _, fill in ipairs(state.Fills) do
			fill.BackgroundColor3 = fillColor
			fill.BackgroundTransparency = 0
		end
		for _, edge in ipairs(state.Edges) do
			edge.Frame.BackgroundColor3 = edgeColor
			edge.Stroke.Color = edgeColor
			edge.Stroke.Transparency = strokeTransparency
			edge.Stroke.Thickness = edgeThickness * zoom
		end

		state.UnknownIcon.Text = tr("unknown")
		state.Teaser.Text = tr("nextStep")
		state.Name.Text = hexShortName(node)
		state.Bonus.Text = hexShortBonus(node)
		state.Price.Text = cost and ("$" .. formatMoney(cost)) or tr("unknownCost")
		if mode == "max" then
			state.Badge.Text = tr("purchased")
		elseif mode == "teaser" then
			state.Badge.Text = ""
		else
			state.Badge.Text = string.format("%d/%d", level, node.MaxLevel)
		end
		state.Name.TextColor3 = mode == "max" and Color3.fromRGB(255, 235, 170)
			or mode == "owned" and Color3.fromRGB(255, 220, 150)
			or mode == "teaser" and Color3.fromRGB(190, 201, 216)
			or Color3.fromRGB(239, 246, 255)
		state.Bonus.TextColor3 = mode == "teaser" and Color3.fromRGB(155, 166, 182) or nodeAccent(node)
		state.Price.TextColor3 = mode == "max" and Color3.fromRGB(255, 235, 170) or Color3.fromRGB(255, 211, 119)
		state.Badge.TextColor3 = mode == "max" and Color3.fromRGB(255, 235, 170)
			or mode == "owned" and Color3.fromRGB(255, 220, 150)
			or Color3.fromRGB(199, 220, 239)
	end
	layoutGraph()
end

local function setRetryState(visible)
	buttonRow.Visible = visible
	retryButton.Visible = visible
	retryButton.Active = visible and not busy
	buyButton.Visible = false
	buyMaxButton.Visible = false
	buyButton.Active = false
	buyMaxButton.Active = false
end

refreshDetails = function()
	local node = selectedNodeId and nodeById[selectedNodeId]
	if not node then
		nodeTitle.Text = ""
		nodeDescription.Text = tr("selectHint")
		nodeLevelLabel.Text = ""
		nodeCost.Text = ""
		nodeStatus.Text = snapshot.Ready and tr("ready") or tr(syncStatusKey)
		setRetryState(not snapshot.Ready)
		return
	end

	if isNodeTeaser(node) then
		setRetryState(not snapshot.Ready)
		nodeTitle.Text = "???"
		nodeTitle.TextColor3 = Color3.fromRGB(190, 201, 216)
		local hint = missingPrerequisiteText(node)
		nodeDescription.Text = hint ~= "" and hint or tr("teaserHint")
		nodeLevelLabel.Text = ""
		nodeCost.Text = tr("unknownCost")
		nodeStatus.Text = snapshot.Ready and tr("teaserStatus") or tr(syncStatusKey)
		return
	end

	local level = nodeLevel(node.Id)
	local maxed = level >= node.MaxLevel
	local requirements = prerequisitesMet(node)
	local missingText = missingPrerequisiteText(node)
	local cost = currentNodeCost(node)
	local money = tonumber(snapshot.Money) or 0
	local affordable = cost ~= nil and money >= cost
	nodeTitle.Text = localized(node.Name)
	nodeTitle.TextColor3 = maxed and Color3.fromRGB(255, 225, 145)
		or level > 0 and Color3.fromRGB(255, 220, 150)
		or nodeAccent(node)
	nodeDescription.Text = localized(node.Description)
	nodeLevelLabel.Text = string.format(tr("level"), level, node.MaxLevel)
	nodeCost.Text = maxed and tr("maxLevel") or (cost and string.format(tr("cost"), formatMoney(cost)) or tr("unknownCost"))
	local canBuy = snapshot.Ready == true and isNodeOpen(node) and requirements and not maxed and affordable and not busy

	if not snapshot.Ready then
		nodeStatus.Text = tr(syncStatusKey)
	elseif maxed then
		nodeStatus.Text = tr("maxLevel")
	elseif not requirements then
		nodeStatus.Text = missingText ~= "" and missingText or tr("locked")
	elseif not affordable then
		nodeStatus.Text = tr("insufficient")
	else
		nodeStatus.Text = tr("available")
	end
	if noticeKey and snapshot.Ready then
		if noticeKey == "buyMaxSuccess" then
			nodeStatus.Text = string.format(tr(noticeKey), noticeCount)
		else
			nodeStatus.Text = tr(noticeKey)
		end
	end

	if not snapshot.Ready then
		setRetryState(true)
		return
	end
	buttonRow.Visible = true
	retryButton.Visible = false
	buyButton.Visible = true
	buyMaxButton.Visible = not maxed and level < node.MaxLevel - 1
	buyButton.Active = canBuy
	buyMaxButton.Active = canBuy and buyMaxButton.Visible
	buyButton.BackgroundTransparency = canBuy and 0 or 0.48
	buyMaxButton.BackgroundTransparency = buyMaxButton.Active and 0 or 0.48
	buyButton.BackgroundColor3 = canBuy and Color3.fromRGB(35, 134, 102) or Color3.fromRGB(44, 58, 74)
	buyMaxButton.BackgroundColor3 = buyButton.BackgroundColor3
	buyStroke.Color = canBuy and Color3.fromRGB(110, 236, 188) or Color3.fromRGB(92, 110, 130)
	buyMaxStroke.Color = buyMaxButton.Active and Color3.fromRGB(110, 236, 188) or Color3.fromRGB(92, 110, 130)
	buyButton.Size = buyMaxButton.Visible and UDim2.new(0.62, -4, 1, 0) or UDim2.new(1, 0, 1, 0)
end

local function refreshAll()
	locale = getLocale()
	balance.Text = tr("balance") .. "  $" .. formatMoney(snapshot.Money)
	refreshLocalizedTexts()
	updateTreeVisuals()
	refreshDetails()
end

track(overlay:GetPropertyChangedSignal("Visible"):Connect(function()
	if overlay.Visible then task.defer(function() if layoutGraph then layoutGraph() end end) end
end))
track(graph:GetPropertyChangedSignal("AbsoluteSize"):Connect(function() if layoutGraph then layoutGraph() end end))

local function statusKeyForServerStatus(status)
	if status == "LOADING" then return "loading" end
	if status == "SERVICE_UNAVAILABLE" then return "syncUnavailable" end
	if status == "PENDING_REBIRTH" then return "syncPending" end
	return "error_NOT_READY"
end

local function applySnapshot(data)
	if typeof(data) ~= "table" then return false end
	if typeof(data.Snapshot) == "table" then data = data.Snapshot end
	local isSnapshot = typeof(data.Levels) == "table"
		or typeof(data.Modifiers) == "table"
		or typeof(data.Money) == "number"
		or typeof(data.Ready) == "boolean"
		or typeof(data.Status) == "string"
	if not isSnapshot then return false end

	if typeof(data.Levels) == "table" then
		local clean = {}
		for _, node in ipairs(Config.Nodes) do
			local value = tonumber(data.Levels[node.Id])
			if value and value == value and value ~= math.huge and value ~= -math.huge then
				local level = math.clamp(math.floor(value), 0, node.MaxLevel)
				if level > 0 then clean[node.Id] = level end
			end
		end
		snapshot.Levels = clean
	end
	if typeof(data.Modifiers) == "table" then snapshot.Modifiers = data.Modifiers end
	if tonumber(data.Money) then snapshot.Money = math.max(0, tonumber(data.Money)) end
	snapshot.Ready = data.Ready == true
	syncStatusKey = snapshot.Ready and "ready" or statusKeyForServerStatus(data.Status or data.Code)
	refreshAll()
	return true
end

local moneyValueConnection
local leaderstatsConnection
local function bindMoneyValue()
	if moneyValueConnection then
		moneyValueConnection:Disconnect()
		moneyValueConnection = nil
	end
	if leaderstatsConnection then
		leaderstatsConnection:Disconnect()
		leaderstatsConnection = nil
	end
	local leaderstats = player:FindFirstChild("leaderstats")
	if leaderstats then
		leaderstatsConnection = leaderstats.ChildAdded:Connect(function(value)
			if value.Name == "Money" then bindMoneyValue() end
		end)
		track(leaderstatsConnection)
	end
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
	if child.Name == "leaderstats" then bindMoneyValue() end
end))

local function getSnapshotAsync(isLoadingRetry)
	if not isLoadingRetry then loadingRetryCount = 0 end
	snapshotRequestSerial = snapshotRequestSerial + 1
	local serial = snapshotRequestSerial
	syncStatusKey = "loading"
	noticeKey = nil
	if overlay.Visible then
		details.Visible = true
		refreshDetails()
	end

	task.spawn(function()
		local lastError = "no response"
		local lastStatusKey = "syncTimeout"
		for attempt = 1, 3 do
			if serial ~= snapshotRequestSerial or destroyed or not overlay.Visible then return end
			local done, result, invokeError = false, nil, nil
			task.spawn(function()
				local ok, response = pcall(function() return Request:InvokeServer("Snapshot") end)
				if ok then result = response else invokeError = tostring(response) end
				done = true
			end)
			local deadline = os.clock() + 1.25
			while not done and os.clock() < deadline do
				if serial ~= snapshotRequestSerial or destroyed or not overlay.Visible then return end
				task.wait(0.05)
			end
			if serial ~= snapshotRequestSerial or destroyed or not overlay.Visible then return end

			if done then
				local response = result
				if typeof(response) == "table" and typeof(response.Snapshot) == "table" then
					response = response.Snapshot
				end
				if applySnapshot(response) then
					if response.Ready == true then return end
					lastStatusKey = syncStatusKey
					lastError = response.Status or response.Code or "NOT_READY"
					if response.Status == "SERVICE_UNAVAILABLE" or response.Status == "PENDING_REBIRTH" then
						warn("[CashUpgradeTreeClient] Snapshot status: " .. tostring(lastError))
						return
					end
				else
					lastError = (typeof(response) == "table" and response.Code) or invokeError or "invalid response"
					if typeof(response) == "table" and (response.Code == "LOADING" or response.Status == "LOADING") then
						lastStatusKey = "loading"
					elseif typeof(response) == "table" and response.Code == "NOT_READY" then
						lastStatusKey = "error_NOT_READY"
					else
						lastStatusKey = "syncTimeout"
					end
				end
			else
				lastError = "timeout after 1.25s"
				lastStatusKey = "syncTimeout"
			end
			if attempt < 3 then task.wait(0.25) end
		end

		if serial ~= snapshotRequestSerial or destroyed or not overlay.Visible then return end
		snapshot.Ready = false
		syncStatusKey = lastStatusKey
		noticeKey = nil
		-- LOADING is a normal profile-loading state, not a failed tree request.
		-- PlayerDataLoaded/CashUpgradeReady will trigger a fresh request below.
		if lastStatusKey == "loading" then
			-- Profile loading can outlive the normal three-attempt request. Poll
			-- a bounded number of times, then stay in loading state until an
			-- attribute change or the manual Retry starts a new bounded cycle.
			if loadingRetryCount < LOADING_RETRY_LIMIT then
				loadingRetryCount = loadingRetryCount + 1
				local retrySerial = snapshotRequestSerial
				task.delay(LOADING_RETRY_DELAY, function()
					if not destroyed and retrySerial == snapshotRequestSerial
						and overlay.Visible and not snapshot.Ready then
						getSnapshotAsync(true)
					end
				end)
			end
		else
			warn("[CashUpgradeTreeClient] Snapshot failed after 3 attempts: " .. tostring(lastError))
		end
		details.Visible = true
		refreshAll()
	end)
end
retryButton.Activated:Connect(function()
	if not busy then getSnapshotAsync() end
end)

local function closeTree()
	snapshotRequestSerial = snapshotRequestSerial + 1
	dragState = nil
	clickCandidate = nil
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
	details.Visible = true
	snapshot.Ready = false
	syncStatusKey = "loading"
	messageKey = "loading"
	noticeKey = nil
	refreshAll()
	if not hasOpened then
		hasOpened = true
		task.defer(function() if resetView then resetView() end end)
	end
	getSnapshotAsync()
end
local function toggleTree()
	if overlay.Visible then closeTree() else openTree() end
end

closeButton.Activated:Connect(closeTree)
detailsClose.Activated:Connect(function() details.Visible = false end)
buyButton.Activated:Connect(function()
	local nodeId = selectedNodeId
	if not nodeId or busy then return end
	busy = true
	refreshDetails()
	task.spawn(function()
		local ok, result = pcall(function() return Request:InvokeServer("Buy", nodeId) end)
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
			warn("[CashUpgradeTreeClient] Buy request failed: " .. tostring(result))
			messageKey = "error_generic"
			noticeKey = "error_generic"
			refreshDetails()
		end
	end)
end)
buyMaxButton.Activated:Connect(function()
	local nodeId = selectedNodeId
	if not nodeId or busy then return end
	busy = true
	refreshDetails()
	task.spawn(function()
		local ok, result = pcall(function() return Request:InvokeServer("BuyMax", nodeId) end)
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
			warn("[CashUpgradeTreeClient] BuyMax request failed: " .. tostring(result))
			messageKey = "error_generic"
			noticeKey = "error_generic"
			refreshDetails()
		end
	end)
end)

track(closeButton.MouseEnter:Connect(function()
	TweenService:Create(closeButton, TweenInfo.new(0.12), { BackgroundColor3 = Color3.fromRGB(120, 42, 55) }):Play()
end))
track(closeButton.MouseLeave:Connect(function()
	TweenService:Create(closeButton, TweenInfo.new(0.12), { BackgroundColor3 = Color3.fromRGB(83, 35, 46) }):Play()
end))

-- Input is handled at canvas level, so decorative hex fills never cause a
-- purchase while the player is dragging. A click selects; Buy is explicit.
local function inputPosition(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1
		or input.UserInputType == Enum.UserInputType.MouseMovement
		or input.UserInputType == Enum.UserInputType.MouseWheel then
		return UserInputService:GetMouseLocation()
	end
	local position = input.Position
	return Vector2.new(position.X, position.Y)
end
local function pointInGui(guiObject, point)
	if not guiObject or not guiObject.Visible then return false end
	local topLeft = guiObject.AbsolutePosition
	local size = guiObject.AbsoluteSize
	return point.X >= topLeft.X and point.Y >= topLeft.Y
		and point.X <= topLeft.X + size.X and point.Y <= topLeft.Y + size.Y
end
local function isCanvasPoint(point)
	return pointInGui(graph, point) and not pointInGui(details, point) and not pointInGui(zoomControls, point)
end
local function pointInFlatHex(point, center, radius)
	local dx = math.abs(point.X - center.X)
	local dy = math.abs(point.Y - center.Y)
	return dx <= radius and dy <= SQRT3 * radius / 2
		and SQRT3 * dx + dy <= SQRT3 * radius + 0.01
end
local function nodeAtPosition(point)
	if not isCanvasPoint(point) then return nil end
	local selected = nil
	local bestDistance = math.huge
	for _, node in ipairs(Config.Nodes) do
		local state = nodeButtons[node.Id]
		if state and state.Root.Visible and state.Hitbox.Visible and state.Hitbox.Active then
			-- Use the same content-to-screen transform as layoutGraph. This
			-- keeps hit testing aligned with AbsolutePosition/CanvasPosition at
			-- every zoom instead of testing stale base coordinates.
			local center = graphContent.AbsolutePosition + state.Center
			local radius = HEX_RADIUS * zoom
			if pointInFlatHex(point, center, radius) then
				local delta = point - center
				local distance = delta.X * delta.X + delta.Y * delta.Y
				if distance < bestDistance then
					bestDistance = distance
					selected = node.Id
				end
			end
		end
	end
	return selected
end
local function selectAtPosition(point)
	local selected = nodeAtPosition(point)
	-- A click in a seam or on a rectangular corner is not a node selection.
	-- Keep the current inspector rather than accidentally clearing it.
	if not selected then return nil end
	selectedNodeId = selected
	noticeKey = nil
	details.Visible = true
	updateTreeVisuals()
	refreshDetails()
	return selected
end

local function beginPointer(input)
	if destroyed or not overlay.Visible then return end
	if input.UserInputType ~= Enum.UserInputType.MouseButton1
		and input.UserInputType ~= Enum.UserInputType.Touch then return end
	local position = inputPosition(input)
	if dragState or not isCanvasPoint(position) then return end
	dragState = {
		Input = input,
		Kind = input.UserInputType,
		Start = position,
		Last = position,
		Canvas = graph.CanvasPosition,
		Moved = false,
	}
	clickCandidate = { Start = position, Moved = false, Handled = false }
end

local function updatePointer(input)
	if not dragState then return end
	local sameInput = input == dragState.Input
	local mouseMoved = dragState.Kind == Enum.UserInputType.MouseButton1
		and input.UserInputType == Enum.UserInputType.MouseMovement
	if not sameInput and not mouseMoved then return end
	local position = inputPosition(input)
	if position == dragState.Last then return end
	dragState.Last = position
	local delta = position - dragState.Start
	if delta.Magnitude > DRAG_THRESHOLD then
		dragState.Moved = true
		if clickCandidate then clickCandidate.Moved = true end
	end
	if dragState.Moved then
		graph.CanvasPosition = clampCanvasPosition(dragState.Canvas - delta)
	end
end

local function finishPointer(input)
	if not dragState then return end
	local sameInput = input == dragState.Input
	local mouseEnded = dragState.Kind == Enum.UserInputType.MouseButton1
		and input.UserInputType == Enum.UserInputType.MouseButton1
	if not sameInput and not mouseEnded then return end
	local position = inputPosition(input)
	local delta = position - dragState.Start
	if delta.Magnitude > DRAG_THRESHOLD then dragState.Moved = true end
	local moved = dragState.Moved
	dragState = nil
	if clickCandidate then
		clickCandidate.Moved = moved
		if moved then clickCandidate.Handled = true end
	end
	-- Activated may arrive before or after InputEnded depending on the input
	-- device. Handled makes both paths select exactly once; a drag selects none.
	if not moved and clickCandidate and not clickCandidate.Handled then
		clickCandidate.Handled = true
		selectAtPosition(clickCandidate.Start)
	end
end

local function activateNodeButton(input)
	if destroyed or not overlay.Visible or not clickCandidate then return end
	if clickCandidate.Handled or clickCandidate.Moved then return end
	if input and (input.UserInputType == Enum.UserInputType.MouseButton1
		or input.UserInputType == Enum.UserInputType.Touch) then
		local delta = inputPosition(input) - clickCandidate.Start
		if delta.Magnitude > DRAG_THRESHOLD then
			clickCandidate.Moved = true
			clickCandidate.Handled = true
			return
		end
	end
	clickCandidate.Handled = true
	selectAtPosition(clickCandidate.Start)
end

local function setZoom(newZoom, anchor)
	newZoom = math.clamp(newZoom, MIN_ZOOM, MAX_ZOOM)
	if math.abs(newZoom - zoom) < 0.001 then return end
	local viewportTopLeft = graph.AbsolutePosition
	anchor = anchor or (viewportTopLeft + graph.AbsoluteSize / 2)
	local oldContentPoint = anchor - graphContent.AbsolutePosition
	local basePoint = Vector2.new(
		(oldContentPoint.X - contentOffset.X) / zoom,
		(oldContentPoint.Y - contentOffset.Y) / zoom
	)
	zoom = newZoom
	layoutGraph()
	local desiredContentPoint = Vector2.new(
		basePoint.X * zoom + contentOffset.X,
		basePoint.Y * zoom + contentOffset.Y
	)
	local anchorInViewport = anchor - viewportTopLeft
	graph.CanvasPosition = clampCanvasPosition(desiredContentPoint - anchorInViewport)
end
resetView = function()
	zoom = 1
	layoutGraph()
	local viewportW, viewportH = graphMetrics()
	local fit = math.min(viewportW / BASE_CANVAS_SIZE.X, viewportH / BASE_CANVAS_SIZE.Y)
	zoom = math.clamp(fit, MIN_ZOOM, 1)
	layoutGraph()
	graph.CanvasPosition = clampCanvasPosition(Vector2.new(
		(currentContentSize.X - viewportW) / 2,
		(currentContentSize.Y - viewportH) / 2
		))
end
zoomInButton.Activated:Connect(function()
	setZoom(zoom * 1.15, graph.AbsolutePosition + graph.AbsoluteSize / 2)
end)
zoomOutButton.Activated:Connect(function()
	setZoom(zoom / 1.15, graph.AbsolutePosition + graph.AbsoluteSize / 2)
end)
zoomResetButton.Activated:Connect(resetView)

track(UserInputService.InputBegan:Connect(function(input)
	beginPointer(input)
end))
track(UserInputService.InputChanged:Connect(function(input)
	-- Mouse wheel is delivered through InputChanged; its direction is Position.Z.
	if input.UserInputType == Enum.UserInputType.MouseWheel then
		if overlay.Visible and not dragState then
			local position = inputPosition(input)
			local wheel = input.Position.Z
			if wheel ~= 0 and isCanvasPoint(position) then
				local factor = wheel > 0 and 1.12 or 1 / 1.12
				setZoom(zoom * factor, position)
			end
		end
		return
	end
	updatePointer(input)
end))
track(UserInputService.InputEnded:Connect(function(input)
	finishPointer(input)
end))

-- Node selection belongs to the node button, not to decorative labels/fills.
-- The shared geometric router also covers overlapping rectangular bounds: it
-- chooses the actual hex under the pointer, never merely the button that won
-- Roblox's rectangular hit test. Buy/BuyMax remain explicit inspector requests.
for _id, state in pairs(nodeButtons) do
	local hitbox = state.Hitbox
	track(hitbox.InputBegan:Connect(beginPointer))
	track(hitbox.InputChanged:Connect(updatePointer))
	track(hitbox.InputEnded:Connect(finishPointer))
	track(hitbox.Activated:Connect(activateNodeButton))
end
track(UserInputService.InputBegan:Connect(function(input, processed)
	if processed or not overlay.Visible then return end
	if input.KeyCode == Enum.KeyCode.Escape then closeTree() end
end))
track(player:GetAttributeChangedSignal("Setting_Language"):Connect(function()
	refreshAll()
end))
track(Sync.OnClientEvent:Connect(function(data)
	if not applySnapshot(data) then
		warn("[CashUpgradeTreeClient] Invalid snapshot received from CashUpgradeTreeSync")
	end
end))
track(player:GetAttributeChangedSignal("PlayerDataLoaded"):Connect(function()
	local profileLoaded = player:GetAttribute("PlayerDataLoaded") == true
	-- Invalidate both an in-flight request and an already scheduled loading
	-- retry as soon as the profile state changes.
	snapshotRequestSerial = snapshotRequestSerial + 1
	if not profileLoaded then
		loadingRetryCount = 0
		snapshot.Ready = false
		syncStatusKey = "loading"
	elseif overlay.Visible and not snapshot.Ready then
		-- The server sets PlayerDataLoaded just before CashUpgradeReady. Give
		-- that short server-side sequence a moment, then ask for a fresh snapshot.
		local serial = snapshotRequestSerial
		task.delay(0.15, function()
			if not destroyed and serial == snapshotRequestSerial
				and overlay.Visible and not snapshot.Ready then
				getSnapshotAsync()
			end
		end)
	end
	if overlay.Visible then refreshAll() end
end))
track(player:GetAttributeChangedSignal("CashUpgradeReady"):Connect(function()
	local attributeReady = player:GetAttribute("CashUpgradeReady") == true
	local profileLoaded = player:GetAttribute("PlayerDataLoaded") == true
	-- The attribute is only a hint. A fresh RemoteFunction Snapshot is what
	-- authorizes the client to enable Buy/BuyMax.
	snapshotRequestSerial = snapshotRequestSerial + 1
	if not attributeReady then
		loadingRetryCount = 0
		snapshot.Ready = false
		if not profileLoaded then
			syncStatusKey = "loading"
		elseif syncStatusKey ~= "syncPending" then
			syncStatusKey = "error_NOT_READY"
		end
	elseif overlay.Visible and not snapshot.Ready then
		-- Do not suppress this refresh merely because the previous response was
		-- LOADING: this attribute can become true after that response.
		local serial = snapshotRequestSerial
		task.delay(0.05, function()
			if not destroyed and serial == snapshotRequestSerial
				and overlay.Visible and not snapshot.Ready then
				getSnapshotAsync()
			end
		end)
	end
	if overlay.Visible then refreshAll() end
end))

local function updateGraphViewport()
	local bodyHeight = bodyHeightOverride or body.AbsoluteSize.Y
	if not bodyHeight or bodyHeight <= 1 then
		local camera = workspace.CurrentCamera
		local viewport = camera and camera.ViewportSize or Vector2.new(1280, 720)
		bodyHeight = math.max(1, math.clamp(viewport.Y * 0.96, 400, 1000) - 136)
	end
	-- Keep this lane reserved even when the inspector is hidden. Opening a
	-- node then cannot move the canvas out from under the pointer.
	local bottomInset = inspectorHeight + 16
	local graphHeight = math.max(80, bodyHeight - GRAPH_TOP_INSET - bottomInset)
	graph.Position = UDim2.fromOffset(0, GRAPH_TOP_INSET)
	graph.Size = UDim2.new(1, 0, 0, graphHeight)
	if layoutGraph then layoutGraph() end
end

local function updateResponsive()
	local camera = workspace.CurrentCamera
	local viewport = camera and camera.ViewportSize or Vector2.new(1280, 720)
	local narrow = viewport.X < 760
	local short = viewport.Y < 540
	local compact = viewport.X < 480
	local headerHeight = short and 42 or 46
	local warningY = headerHeight + 4
	local warningHeight = short and 30 or (narrow and 42 or 34)
	local bodyY = warningY + warningHeight + 8
	local footerHeight = short and 36 or 42

	header.Size = UDim2.new(1, 0, 0, headerHeight)
	title.Size = UDim2.new(compact and 0.56 or 0.62, 0, 1, 0)
	title.TextSize = compact and 18 or 23
	balance.Position = UDim2.new(compact and 0.56 or 0.62, 0, 0, 0)
	balance.Size = UDim2.new(compact and 0.42 or 0.36, 0, 1, 0)
	balance.TextSize = compact and 12 or 17
	warning.Position = UDim2.new(0, 0, 0, warningY)
	warning.Size = UDim2.new(1, 0, 0, warningHeight)
	body.Position = UDim2.new(0, 0, 0, bodyY)
	body.Size = UDim2.new(1, 0, 1, -(bodyY + footerHeight))
	local windowHeight = math.clamp(viewport.Y * 0.96, 400, 1000)
	bodyHeightOverride = math.max(1, windowHeight - bodyY - footerHeight)

	local detailsHeight = short and 144 or (narrow and 184 or 164)
	inspectorHeight = detailsHeight
	details.Position = UDim2.new(0, 8, 1, -detailsHeight - 8)
	details.Size = UDim2.new(1, -16, 0, detailsHeight)
	detailsContent.Position = UDim2.new(0, 10, 0, 8)
	detailsContent.Size = UDim2.new(1, -44, 1, -(short and 54 or 66))
	buttonRow.Position = UDim2.new(0, 10, 1, -(short and 46 or 54))
	buttonRow.Size = UDim2.new(1, -20, 0, short and 36 or 42)
	zoomControls.Position = UDim2.new(1, -112, 0, 8)
	panHint.Visible = not compact
	closeButton.Position = UDim2.new(0.5, 0, 1, -4)
	updateGraphViewport()
end
updateResponsive()
if workspace.CurrentCamera then
	track(workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(updateResponsive))
end
track(workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
	if workspace.CurrentCamera then track(workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(updateResponsive)) end
	updateResponsive()
end))

local boundMenuButton
local menuButtonConnection
local function attachMenuButton(menu)
	local button = menu and menu:FindFirstChild("MenuCashUpgrades", true)
	if not button or not button:IsA("GuiButton") then return false end
	if boundMenuButton == button and menuButtonConnection then return true end
	if menuButtonConnection then
		menuButtonConnection:Disconnect()
		menuButtonConnection = nil
	end
	boundMenuButton = button
	button:SetAttribute("CashTreeBound", true)
	menuButtonConnection = button.Activated:Connect(toggleTree)
	track(menuButtonConnection)
	local caption = button:FindFirstChild("Caption")
	if caption and caption:IsA("TextLabel") then caption.Text = tr("menu") end
	return true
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
		warn("[CashUpgradeTreeClient] Main menu button was not found; restore MenuCashUpgrades in Studio")
	end)
end
track(playerGui.DescendantAdded:Connect(function(desc)
	if desc.Name == "UnifiedRightMenuGui" or desc.Name == "MenuCashUpgrades" then
		task.defer(attachMenuButton, playerGui:FindFirstChild("UnifiedRightMenuGui"))
	end
end))

track(gui.Destroying:Connect(function()
	destroyed = true
	dragState = nil
	clickCandidate = nil
	for index = #uiConnections, 1, -1 do
		local connection = uiConnections[index]
		if connection then pcall(function() connection:Disconnect() end) end
		uiConnections[index] = nil
	end
end))

refreshAll()
resetView()

-- @AI-END
