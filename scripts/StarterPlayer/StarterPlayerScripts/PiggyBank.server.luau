--[[
	PiggyBankClient.lua  (в проекте называется "PiggyBank")
	Тип: LocalScript
	Где лежит: StarterPlayer > StarterPlayerScripts
	Назначение: интерфейс копилки — 6 широких слотов на всю ширину окна (сетка 3×2
	с крупными превью скинов), блок статистики («ДОХОД В ЧАС», «НАКОПЛЕНО»,
	«ДО ОСТАНОВКИ»), кнопка «ЗАБРАТЬ ДОХОД» и отдельное полупрозрачное окно
	инвентаря с живым поиском и сортировкой по клику на свободный слот.
	Показ — по событию PiggyBankOpen от сервера или при входе в круг у копилки.

	Серверная логика (PiggyBankServer: Get / Deposit / Withdraw / Collect,
	пассивный доход, таймер цикла 24ч, начисление и снятие скинов) не изменялась.
	[FIX 20] Сохранена устойчивость к загрузке профиля, fallback иконок
	(IconsAtlas → лист 80×80 → символ оружия) и контур по атрибутам сервера.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")

-- Единый модуль адаптации (если ещё не загружен — безопасная заглушка)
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
			GetInfo = function() return { scale = 1 } end,
			OnChanged = function() end,
		}
	end
end

local player = Players.LocalPlayer
if not player then
	warn("[PiggyBank] Это клиентский скрипт (StarterPlayer/StarterPlayerScripts/PiggyBank). В ServerScriptService/PiggyBankServer должен находиться серверный скрипт scripts/ServerScriptService/PiggyBankServer.server.luau.")
	return
end
local playerGui = player:WaitForChild("PlayerGui")

local PiggyBankOpen = ReplicatedStorage:WaitForChild("PiggyBankOpen", 15)
local PiggyBankRequest = ReplicatedStorage:WaitForChild("PiggyBankRequest", 15)
if not PiggyBankOpen then
	warn("[PiggyBank] ReplicatedStorage.PiggyBankOpen не найден — жду появления события.")
elseif not PiggyBankRequest then
	warn("[PiggyBank] ReplicatedStorage.PiggyBankRequest не найден — жду появления функции.")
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

-- ══════════════════════════════════════════════════════════════════════════
--  НОВЫЙ ЧИСТЫЙ ПРОЗРАЧНЫЙ БАННЕР-ШАПКА И СНЕЖНЫЙ PNG-АТЛАС «КОПИЛКА»
--  • Баннер-шапка: ID 88633586679944 (2816×352 RGBA → 1024×128, 8:1)
--  • Снежный лист: ID 104602950459893 (1740×544 RGBA → 1024×320, 18 спрайтов)
--  Все старые атласы (102780435355002 / 101190518711251) полностью удалены.
-- ══════════════════════════════════════════════════════════════════════════
local HEADER_BANNER_IMAGE = "rbxassetid://88633586679944"
local SNOW_ATLAS_IMAGE = "rbxassetid://104602950459893"

local SNOW_ATLAS_RECTS = {
	LongCapWide   = {  29,  23, 417, 90 },
	LongCapMed    = { 487,  26, 295, 81 },
	LongCapShort  = { 824,  32, 171, 68 },
	SmoothCapA    = {  29, 129, 140, 41 },
	SmoothCapB    = { 194, 125, 139, 42 },
	SmoothCapC    = { 359, 124, 140, 40 },
	IcicleCapA    = { 524, 120, 140, 70 },
	IcicleCapB    = { 690, 124, 139, 63 },
	IcicleCapC    = { 855, 125, 140, 53 },
	CornerTL      = {  30, 205,  90, 88 },
	CornerTR      = { 144, 205,  89, 88 },
	CornerBL      = { 258, 208,  90, 89 },
	CornerBR      = { 372, 208,  90, 89 },
	IcicleA       = { 710, 205,  81, 83 },
	IcicleB       = { 818, 205,  67, 92 },
	IcicleC       = { 911, 205,  83, 69 },
}

-- ══════════════════════════════════════════════════════════════════════════
--  КОНСТАНТЫ, ЛЕДЯНО-ЗОЛОТАЯ ПАЛИТРА И ПОЛУПРОЗРАЧНОЕ СТЕКЛО
-- ══════════════════════════════════════════════════════════════════════════
local SHEET = "rbxassetid://79330220548847"
local CELL_SIZE = 80
local MAX_SLOTS = 6
local GET_RETRY_LIMIT = 8

local WIN_W, WIN_H = 880, 612
local PICKER_W, PICKER_H = 820, 600

local CASE_ROWS = {
	Starter = 1, Rifle = 2, Elite = 3, Cyberpunk = 4, Shadow = 5, Magma = 6,
	Toxic = 7, Syndicate = 8, Phantom = 9, Royale = 10, Abyss = 11, Immortal = 12,
}

local RARITY_COLORS = {
	["Ширпотреб"] = Color3.fromRGB(122, 152, 198),
	["Армейское"] = Color3.fromRGB(82, 154, 255),
	["Армейское качество"] = Color3.fromRGB(82, 154, 255),
	["Запрещённое"] = Color3.fromRGB(178, 102, 255),
	["Запрещенное"] = Color3.fromRGB(178, 102, 255),
	["Засекреченное"] = Color3.fromRGB(224, 92, 240),
	["Тайное"] = Color3.fromRGB(255, 92, 104),
	["Редкий предмет"] = Color3.fromRGB(255, 208, 72),
	["Ультра-редкий"] = Color3.fromRGB(255, 94, 247),
	["Нож/Перчатки"] = Color3.fromRGB(255, 188, 56),
}

local RARITY_RANK = {
	["Ширпотреб"] = 1,
	["Армейское"] = 2,
	["Армейское качество"] = 2,
	["Запрещённое"] = 3,
	["Запрещенное"] = 3,
	["Засекреченное"] = 4,
	["Тайное"] = 5,
	["Редкий предмет"] = 6,
	["Ультра-редкий"] = 7,
	["Нож/Перчатки"] = 6,
}

local GLASS = {
	Backdrop = 1, -- [NO-DIM]        затемнение за окном копилки убрано полностью
	Window = 0.34,          -- полупрозрачный ледяной фон основного окна
	TopBar = 0.24,          -- морозная шапка окон
	StatCard = 0.38,        -- карточки статистики
	SlotEmpty = 0.42,       -- свободный слот копилки
	SlotActive = 0.32,      -- занятый слот копилки
	Tile = 0.60,            -- светлая полупрозрачная подложка превью (без глухой черноты)
	PickerBackdrop = 1, -- [NO-DIM]  затемнение основного окна под инвентарём убрано
	PickerWindow = 0.26,    -- окно выбора скина
	PickerList = 0.44,      -- подложка сетки карточек
	PickerCard = 0.34,      -- карточка скина в инвентаре
	Input = 0.28,           -- поле поиска
	Chip = 0.32,            -- неактивные кнопки сортировки
	ChipActive = 0.14,      -- активная кнопка сортировки
	Button = 0.10,          -- акцентные кнопки действий
}

local COL = {
	backdrop = Color3.fromRGB(10, 20, 38),
	win = Color3.fromRGB(34, 58, 92),
	winTop = Color3.fromRGB(58, 96, 146),
	winBottom = Color3.fromRGB(24, 42, 70),
	topA = Color3.fromRGB(62, 108, 162),
	topB = Color3.fromRGB(34, 64, 104),
	panel = Color3.fromRGB(42, 72, 114),
	panelTop = Color3.fromRGB(66, 108, 160),
	panelDeep = Color3.fromRGB(30, 52, 86),
	card = Color3.fromRGB(46, 78, 122),
	cardTop = Color3.fromRGB(70, 112, 166),
	cardDeep = Color3.fromRGB(32, 56, 90),
	tile = Color3.fromRGB(64, 102, 148),
	tileTop = Color3.fromRGB(92, 138, 194),
	tileBottom = Color3.fromRGB(48, 80, 120),
	input = Color3.fromRGB(28, 48, 78),
	text = Color3.fromRGB(248, 252, 255),
	muted = Color3.fromRGB(190, 214, 240),
	dim = Color3.fromRGB(148, 174, 208),
	gold = Color3.fromRGB(255, 208, 82),
	goldBright = Color3.fromRGB(255, 238, 170),
	goldDeep = Color3.fromRGB(218, 148, 28),
	cyan = Color3.fromRGB(128, 228, 255),
	ice = Color3.fromRGB(224, 244, 255),
	snowTop = Color3.fromRGB(248, 252, 255),
	snowEdge = Color3.fromRGB(178, 214, 248),
	green = Color3.fromRGB(88, 232, 152),
	blue = Color3.fromRGB(110, 192, 255),
	red = Color3.fromRGB(216, 56, 64),
	stroke = Color3.fromRGB(128, 176, 226),
	strokeBright = Color3.fromRGB(178, 224, 255),
	textStroke = Color3.fromRGB(10, 20, 36),
}

-- ══════════════════════════════════════════════════════════════════════════
--  УТИЛИТЫ ФОРМАТИРОВАНИЯ, ПОИСКА И UI (все объявлены ДО использования)
-- ══════════════════════════════════════════════════════════════════════════
local function create(className, properties, parent)
	local object = Instance.new(className)
	for key, value in pairs(properties or {}) do
		object[key] = value
	end
	object.Parent = parent
	return object
end

local function addCorner(object, radius)
	return create("UICorner", { CornerRadius = UDim.new(0, radius or 10) }, object)
end

local function addStroke(object, color, thickness, transparency)
	return create("UIStroke", {
		Color = color or COL.stroke,
		Thickness = thickness or 1.2,
		Transparency = transparency or 0.3,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, object)
end

local function addGradient(object, top, bottom, rotation)
	return create("UIGradient", {
		Color = ColorSequence.new(top, bottom),
		Rotation = rotation or 90,
	}, object)
end

local function addButtonSheen(btn, transparency)
	local sheen = create("Frame", {
		Name = "ButtonSheen",
		Size = UDim2.new(1, -16, 0, 2),
		Position = UDim2.fromOffset(8, 3),
		BackgroundColor3 = Color3.fromRGB(215, 242, 255),
		BackgroundTransparency = transparency or 0.68,
		BorderSizePixel = 0,
		Active = false,
		Selectable = false,
		ZIndex = btn.ZIndex + 1,
	}, btn)
	addCorner(sheen, 2)
	return sheen
end

-- Геометрический крестик двумя полосками под ±45° (не зависит от наличия U+2715 в шрифте)
local function addCrossIcon(parentBtn, length, thickness, color, zIndex)
	if parentBtn:IsA("TextButton") then
		parentBtn.Text = ""
	end
	local iconColor = color or Color3.fromRGB(255, 255, 255)
	local baseZ = zIndex or (parentBtn.ZIndex + 1)

	local function makeBar(name, angle)
		local bar = create("Frame", {
			Name = name,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(length, thickness),
			Rotation = angle,
			BackgroundColor3 = iconColor,
			BackgroundTransparency = 0,
			BorderSizePixel = 0,
			Active = false,
			Selectable = false,
			ZIndex = baseZ,
		}, parentBtn)
		addCorner(bar, math.max(1, math.ceil(thickness / 2)))
		return bar
	end

	makeBar("CrossBarA", 45)
	makeBar("CrossBarB", -45)
end

local function attachCloseHover(btn, stroke, imgOverlay)
	btn.MouseEnter:Connect(function()
		if imgOverlay then
			TweenService:Create(imgOverlay, TweenInfo.new(0.12), {
				ImageColor3 = Color3.fromRGB(255, 224, 224),
			}):Play()
		else
			TweenService:Create(btn, TweenInfo.new(0.12), {
				BackgroundColor3 = Color3.fromRGB(248, 86, 94),
				BackgroundTransparency = 0,
			}):Play()
		end
		if stroke then
			TweenService:Create(stroke, TweenInfo.new(0.12), { Transparency = 0.02 }):Play()
		end
	end)
	btn.MouseLeave:Connect(function()
		if imgOverlay then
			TweenService:Create(imgOverlay, TweenInfo.new(0.14), {
				ImageColor3 = Color3.fromRGB(255, 255, 255),
			}):Play()
		else
			TweenService:Create(btn, TweenInfo.new(0.14), {
				BackgroundColor3 = COL.red,
				BackgroundTransparency = 0.04,
			}):Play()
		end
		if stroke then
			TweenService:Create(stroke, TweenInfo.new(0.14), { Transparency = 0.16 }):Play()
		end
	end)
end

-- ── хелперы зимнего декора с точными медальонами из атласа 102780435355002 ─
-- UICorner вешаем прямо на ImageLabel: Roblox обрезает саму текстуру ровно в круг/скругление
-- ── хелперы чистого прозрачного снежного декора (ID 104602950459893) ────────
local function addSnowSprite(parent, name, rectKey, position, size, zIndex, rotation, transparency, anchor)
	local rect = SNOW_ATLAS_RECTS[rectKey]
	if not rect then
		return nil
	end
	local img = create("ImageLabel", {
		Name = name,
		AnchorPoint = anchor or Vector2.new(0, 0),
		Position = position,
		Size = size,
		Rotation = rotation or 0,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Image = SNOW_ATLAS_IMAGE,
		ImageRectOffset = Vector2.new(rect[1], rect[2]),
		ImageRectSize = Vector2.new(rect[3], rect[4]),
		ImageTransparency = transparency or 0.02,
		ScaleType = Enum.ScaleType.Stretch,
		Active = false,
		Selectable = false,
		ZIndex = zIndex or 8,
	}, nil)
	img:SetAttribute("NoAutoIcon", true)
	img.Parent = parent
	return img
end

-- Снежная шапка строго НАД верхней гранью карточки/кнопки (текст и цифры не перекрываются)
local function addWinterSnowCap(parent, insetX, offsetY, height, zIndex, rectKey, transparency)
	return addSnowSprite(
		parent,
		"WinterSnowCap",
		rectKey or "SmoothCapB",
		UDim2.new(0, insetX or 16, 0, offsetY or -9),
		UDim2.new(1, -((insetX or 16) * 2), 0, height or 16),
		zIndex or 8,
		0,
		transparency or 0.04
	)
end

-- Снежная корона окна (для окна инвентаря InventoryPicker): 2 чистые шапки слева/справа от центра, не задевают «✕»
local function addWindowCrown(parent, offsetY, zIndex)
	local y = offsetY or -20
	local z = zIndex or 29
	addSnowSprite(parent, "WinterCrownLeft", "LongCapWide", UDim2.fromOffset(14, y), UDim2.fromOffset(396, 36), z, 0, 0.02)
	addSnowSprite(parent, "WinterCrownRight", "LongCapShort", UDim2.new(1, -242, 0, y + 3), UDim2.fromOffset(176, 30), z, 0, 0.02)
end

-- Родные морозные уголки (BL/BR) и сосульки вдоль нижней кромки окна (верх не перекрывает баннер и «✕»)
local function addWinterFrostCorners(parent, size, zIndex, includeMiddleIcicle)
	local s = size or 52
	local z = zIndex or 8
	addSnowSprite(parent, "FrostCornerBL", "CornerBL", UDim2.new(0, -2, 1, -(s - 2)), UDim2.fromOffset(s, s), z, 0, 0.06)
	addSnowSprite(parent, "FrostCornerBR", "CornerBR", UDim2.new(1, -(s - 2), 1, -(s - 2)), UDim2.fromOffset(s, s), z, 0, 0.06)
	addSnowSprite(parent, "BottomIcicleLeft", "IcicleA", UDim2.new(0, 82, 1, -4), UDim2.fromOffset(38, 34), z, 0, 0.08)
	if includeMiddleIcicle ~= false then
		addSnowSprite(parent, "BottomIcicleMid", "IcicleB", UDim2.new(0.5, -16, 1, -4), UDim2.fromOffset(32, 36), z, 0, 0.10)
	end
	addSnowSprite(parent, "BottomIcicleRight", "IcicleC", UDim2.new(1, -120, 1, -4), UDim2.fromOffset(40, 32), z, 0, 0.08)
end

-- Чёткая красная кнопка закрытия с белым геометрическим крестиком «✕» по центру (без атласов)
local function styleBaubleClose(btn, stroke, zIndex)
	btn.BackgroundColor3 = COL.red
	btn.BackgroundTransparency = 0.02
	btn.Text = ""
	addCorner(btn, 19)
	addGradient(btn, Color3.fromRGB(246, 76, 86), Color3.fromRGB(168, 24, 34))
	addCrossIcon(btn, 16, 3, Color3.fromRGB(255, 255, 255), zIndex + 1)
	attachCloseHover(btn, stroke, nil)
end

local function makeLabel(parent, name, text, position, size, fontSize, color, bold, alignX, zIndex)
	return create("TextLabel", {
		Name = name or "Label",
		BackgroundTransparency = 1,
		Position = position,
		Size = size,
		Font = bold and Enum.Font.GothamBold or Enum.Font.GothamMedium,
		Text = text or "",
		TextSize = fontSize or 14,
		TextColor3 = color or COL.text,
		TextStrokeColor3 = COL.textStroke,
		TextStrokeTransparency = 0.65,
		TextXAlignment = alignX or Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Center,
		TextWrapped = false,
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = zIndex or 5,
	}, parent)
end

local function lowerUtf8(str)
	local s = tostring(str or "")
	local ok, result = pcall(function()
		local chars = {}
		for _, code in utf8.codes(s) do
			if code >= 65 and code <= 90 then
				code += 32
			elseif code >= 0x410 and code <= 0x42F then
				code += 32
			elseif code == 0x401 then
				code = 0x451
			elseif code == 0x404 then
				code = 0x454
			elseif code == 0x406 then
				code = 0x456
			elseif code == 0x407 then
				code = 0x457
			elseif code == 0x490 then
				code = 0x491
			end
			table.insert(chars, utf8.char(code))
		end
		return table.concat(chars)
	end)
	if ok and result then
		return result
	end
	return string.lower(s)
end

local function trimText(str)
	return (tostring(str or ""):match("^%s*(.-)%s*$")) or ""
end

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

local function getRarityColor(rarity)
	return RARITY_COLORS[tostring(rarity or "")] or COL.blue
end

local function getRarityRank(rarity)
	return RARITY_RANK[tostring(rarity or "")] or 0
end

local function getItemDetails(item)
	local rarity = tostring(item.Rarity or "Без редкости")
	local mutation = tostring(item.MutationName or "")
	local multiplier = tonumber(item.MutationMultiplier) or 1
	if mutation == "" or mutation == "None" then
		if multiplier > 1 then
			mutation = "×" .. tostring(multiplier)
		else
			mutation = ""
		end
	else
		mutation = mutation .. " ×" .. tostring(multiplier)
	end
	local wear = tostring(item.WearShort or item.WearId or "")
	local details = rarity
	if wear ~= "" then
		details = details .. " • " .. wear
	end
	if mutation ~= "" then
		details = details .. " • " .. mutation
	end
	return rarity, details
end

local function getSkinCell(item)
	if not CasesData or not item then
		return nil, nil
	end
	local function search(caseId)
		local case = CasesData.GetCaseById and CasesData.GetCaseById(caseId)
		if not case or not case.Items then
			return nil
		end
		for index, entry in ipairs(case.Items) do
			if entry.Name == item.Name then
				return CASE_ROWS[caseId], index
			end
		end
	end
	if item.CaseId then
		local row, column = search(item.CaseId)
		if row then
			return row, column
		end
	end
	for caseId in pairs(CASE_ROWS) do
		local row, column = search(caseId)
		if row then
			return row, column
		end
	end
	return nil, nil
end

local function weaponGlyph(itemName)
	local name = lowerUtf8(itemName)
	if name:find("knife", 1, true) or name:find("bayonet", 1, true) or name:find("нож", 1, true)
		or name:find("karambit", 1, true) or name:find("карамбит", 1, true) or name:find("керамбит", 1, true) or name:find("talon", 1, true) or name:find("daggers", 1, true) then
		return "🗡"
	end
	if name:find("glove", 1, true) or name:find("hand wrap", 1, true) or name:find("перчат", 1, true) then
		return "🧤"
	end
	if name:find("awp", 1, true) or name:find("awx", 1, true) or name:find("ssg", 1, true) or name:find("scar-20", 1, true) or name:find("scar-21", 1, true) or name:find("sniper", 1, true) then
		return "🎯"
	end
	return "🔫"
end

-- Крупная полупрозрачная витрина с иконкой скина (IconsAtlas → нарезка 80×80 → символ оружия)
local function makeSkinTile(parent, item, position, size, accent, zIndex)
	local baseZ = zIndex or 5
	local tile = create("Frame", {
		Name = "SkinTile",
		Position = position,
		Size = size,
		BackgroundColor3 = COL.tile,
		BackgroundTransparency = GLASS.Tile,
		BorderSizePixel = 0,
		ClipsDescendants = true,
		ZIndex = baseZ,
	}, nil)
	tile:SetAttribute("NoAutoIcon", true)
	tile.Parent = parent

	local tileW = size.X.Offset or 80
	local tileH = size.Y.Offset or 80
	local minSide = math.min(tileW, tileH)
	addCorner(tile, math.clamp(math.floor(minSide * 0.13), 9, 13))
	addStroke(tile, accent or COL.blue, 1.3, 0.30)
	addGradient(tile, COL.tileTop, COL.tileBottom)

	local pad = minSide >= 80 and 4 or 3
	local image = create("ImageLabel", {
		Name = "SkinImage",
		Position = UDim2.fromOffset(pad, pad),
		Size = UDim2.new(1, -(pad * 2), 1, -(pad * 2)),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Image = "",
		ScaleType = Enum.ScaleType.Fit,
		ZIndex = baseZ + 1,
	}, nil)
	image:SetAttribute("NoAutoIcon", true)
	image.Parent = tile

	local applied = false
	local itemName = tostring((item and item.Name) or "")
	local itemCaseId = item and item.CaseId
	if IconsAtlas and itemName ~= "" and itemName ~= "nil" then
		-- Назначаем строго спрайт самого скина оружия (без отката к ApplyAny / иконке кейса).
		local ok, res = pcall(function()
			return IconsAtlas.ApplySkin(image, itemName, itemCaseId)
		end)
		applied = ok and res == true
		if not applied then
			local okByName, resByName = pcall(function()
				return IconsAtlas.ApplySkin(image, itemName)
			end)
			applied = okByName and resByName == true
		end
	end

	if not applied then
		local row, column = getSkinCell(item)
		if row and column then
			image.Image = SHEET
			image.ImageRectOffset = Vector2.new((column - 1) * CELL_SIZE, (row - 1) * CELL_SIZE)
			image.ImageRectSize = Vector2.new(CELL_SIZE, CELL_SIZE)
			applied = true
		end
	end

	if not applied then
		image.Visible = false
		local glyph = create("TextLabel", {
			Name = "SkinGlyph",
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Font = Enum.Font.GothamBlack,
			TextScaled = false,
			TextSize = math.clamp(math.floor(minSide * 0.46), 18, 48),
			Text = weaponGlyph(item.Name),
			TextColor3 = accent or COL.blue,
			TextTransparency = 0.08,
			ZIndex = baseZ + 1,
		}, tile)
		glyph.Name = "SkinGlyph"
	end

	return tile
end

-- ══════════════════════════════════════════════════════════════════════════
--  СОСТОЯНИЕ КЛИЕНТА
-- ══════════════════════════════════════════════════════════════════════════
local currentState = nil
local stateReceivedAt = 0
local opened = false
local pickerOpened = false
local targetSlotIndex = nil
local busy = false
local timerToken = 0
local getRetries = 0
local searchQuery = ""
local sortMode = "price_desc" -- price_desc | price_asc | name_asc | name_desc | rarity_desc

-- ══════════════════════════════════════════════════════════════════════════
--  SCREEN GUI
-- ══════════════════════════════════════════════════════════════════════════
local gui = create("ScreenGui", {
	Name = "PiggyBankGui",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	DisplayOrder = 95,
	Enabled = true,
}, nil)
gui:SetAttribute("NoAutoIcon", true)
gui.Parent = playerGui

ResponsiveUI.ApplySafeArea(gui)

local overlay = create("Frame", {
	Name = "Overlay",
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = COL.backdrop,
	BackgroundTransparency = GLASS.Backdrop,
	Visible = false,
	Active = true,
	ZIndex = 1,
}, gui)

-- ══════════════════════════════════════════════════════════════════════════
--  ОСНОВНОЕ ОКНО «КОПИЛКА» (880×612 — 6 слотов на всю ширину, сетка 3×2)
--    0–56    шапка (название + подзаголовок + [X])
--    66–124  статистика (ДОХОД В ЧАС | НАКОПЛЕНО | ДО ОСТАНОВКИ)
--    132–174 кнопка «ЗАБРАТЬ ДОХОД»
--    178–198 статусная строка
--    204–228 заголовок слотов + общая стоимость скинов
--    234–594 6 крупных слотов на всю ширину (3×2, каждый 273×174, витрина 253×92)
-- ══════════════════════════════════════════════════════════════════════════
local panel = create("Frame", {
	Name = "MainPanel",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.new(0.5, 0, 0.5, 22),
	Size = UDim2.fromOffset(WIN_W, WIN_H),
	BackgroundColor3 = COL.win,
	BackgroundTransparency = GLASS.Window,
	BorderSizePixel = 0,
	Active = true,
	ClipsDescendants = false,
	ZIndex = 2,
}, overlay)
-- Защита от перезаписи полупрозрачности модулем UIThemeApplier
panel:SetAttribute("UIThemeStyled", true)
addCorner(panel, 18)
addStroke(panel, COL.gold, 1.8, 0.22)
addGradient(panel, COL.winTop, COL.winBottom)
addWinterFrostCorners(panel, 52, 8, true)

-- Новогодний прозрачный баннер-шапка (ID 88633586679944, 2816×352 → 8:1, 928×116px)
local headerBannerImg = create("ImageLabel", {
	Name = "HeaderChristmasBanner",
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, -70),
	Size = UDim2.new(1, 48, 0, 116),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	Image = HEADER_BANNER_IMAGE,
	ScaleType = Enum.ScaleType.Fit,
	Active = false,
	Selectable = false,
	ZIndex = 10,
}, nil)
headerBannerImg:SetAttribute("NoAutoIcon", true)
headerBannerImg.Parent = panel

local panelScale = create("UIScale", {
	Name = "WindowScale",
	Scale = 1,
}, panel)

-- ── шапка основного окна (текст ниже баннера, полный контраст и читаемость) ─
local header = create("Frame", {
	Name = "Header",
	Size = UDim2.new(1, 0, 0, 62),
	BackgroundColor3 = COL.topA,
	BackgroundTransparency = GLASS.TopBar,
	BorderSizePixel = 0,
	ZIndex = 4,
}, panel)
header:SetAttribute("UIThemeStyled", true)
addCorner(header, 18)
addGradient(header, COL.topA, COL.topB)

local headerLine = create("Frame", {
	Name = "HeaderLine",
	Size = UDim2.new(1, -36, 0, 2),
	Position = UDim2.new(0, 18, 1, -2),
	BackgroundColor3 = COL.gold,
	BackgroundTransparency = 0.28,
	BorderSizePixel = 0,
	ZIndex = 5,
}, header)
addGradient(headerLine, COL.gold, COL.cyan, 0)

local titleLbl = makeLabel(header, "TitleLabel", "КОПИЛКА", UDim2.new(0.5, -220, 0, 14), UDim2.fromOffset(440, 26), 25, COL.goldBright, true, Enum.TextXAlignment.Center, 13)
titleLbl.TextStrokeTransparency = 0.18
local subLbl = makeLabel(header, "SubtitleLabel", "ПОЛОЖИ ДО 6 СКИНОВ И ПОЛУЧАЙ ПАССИВНЫЙ ДОХОД", UDim2.new(0.5, -260, 0, 41), UDim2.fromOffset(520, 15), 10, COL.ice, true, Enum.TextXAlignment.Center, 13)
subLbl.TextStrokeTransparency = 0.28

local closeButton = create("TextButton", {
	Name = "CloseButton",
	AnchorPoint = Vector2.new(1, 0.5),
	Position = UDim2.new(1, -14, 0.5, 2),
	Size = UDim2.fromOffset(38, 38),
	BackgroundColor3 = COL.red,
	BackgroundTransparency = 0.02,
	BorderSizePixel = 0,
	Active = true,
	AutoButtonColor = false,
	Text = "",
	ZIndex = 16,
}, header)
local closeStroke = addStroke(closeButton, COL.goldBright, 1.8, 0.08)
styleBaubleClose(closeButton, closeStroke, 17)

-- ── блок статистики (3 полупрозрачные карточки со снежными шапками) ─────────
local statsFrame = create("Frame", {
	Name = "Stats",
	Position = UDim2.fromOffset(18, 70),
	Size = UDim2.new(1, -36, 0, 56),
	BackgroundTransparency = 1,
	ZIndex = 3,
}, panel)

local function makeStatCard(name, title, posX, cardW, accent, snowCapKey)
	local card = create("Frame", {
		Name = name,
		Position = UDim2.fromOffset(posX, 0),
		Size = UDim2.fromOffset(cardW, 56),
		BackgroundColor3 = COL.panel,
		BackgroundTransparency = GLASS.StatCard,
		BorderSizePixel = 0,
		ZIndex = 4,
	}, statsFrame)
	addCorner(card, 12)
	addStroke(card, accent, 1.3, 0.34)
	addGradient(card, COL.panelTop, COL.panelDeep)
	addWinterSnowCap(card, 16, -10, 18, 7, snowCapKey or "SmoothCapB", 0.04)

	makeLabel(card, "StatTitle", title, UDim2.fromOffset(14, 9), UDim2.new(1, -28, 0, 14), 10, COL.muted, true, Enum.TextXAlignment.Left, 5)
	local val = makeLabel(card, "StatValue", "—", UDim2.fromOffset(14, 24), UDim2.new(1, -28, 0, 26), 19, accent, true, Enum.TextXAlignment.Left, 5)
	return val
end

local statGap = 12
local statW = math.floor((WIN_W - 36 - statGap * 2) / 3)
local incomeValue = makeStatCard("Income", "ДОХОД В ЧАС", 0, statW, COL.green, "SmoothCapA")
local accruedValue = makeStatCard("Accrued", "НАКОПЛЕНО", statW + statGap, statW, COL.gold, "SmoothCapB")
local timerValue = makeStatCard("Timer", "ДО ОСТАНОВКИ", (statW + statGap) * 2, statW, COL.cyan, "SmoothCapC")

-- ── кнопка сбора прибыли (чистая золотая кнопка со снежными акцентами) ──────
local collectButton = create("TextButton", {
	Name = "CollectButton",
	Position = UDim2.fromOffset(18, 134),
	Size = UDim2.new(1, -36, 0, 42),
	BackgroundColor3 = Color3.fromRGB(255, 204, 68),
	BackgroundTransparency = 0.06,
	BorderSizePixel = 0,
	Text = "ЗАБРАТЬ ДОХОД  •  0$",
	TextColor3 = Color3.fromRGB(24, 28, 40),
	TextSize = 15,
	Font = Enum.Font.GothamBlack,
	AutoButtonColor = false,
	Active = true,
	ZIndex = 5,
}, panel)
addCorner(collectButton, 12)
local collectStroke = addStroke(collectButton, COL.goldBright, 1.5, 0.16)
local collectGradient = addGradient(collectButton, Color3.fromRGB(255, 224, 114), Color3.fromRGB(224, 152, 26))
addButtonSheen(collectButton, 0.56)
addSnowSprite(collectButton, "CollectSnowLeft", "SmoothCapB", UDim2.fromOffset(14, -8), UDim2.fromOffset(130, 16), 7, 0, 0.06)
addSnowSprite(collectButton, "CollectSnowRight", "SmoothCapA", UDim2.new(1, -144, 0, -8), UDim2.fromOffset(130, 16), 7, 0, 0.06)

-- ── строка статуса / подсказка сервера ─────────────────────────────────────
local statusLabel = makeLabel(
	panel,
	"StatusLabel",
	"Подойди к копилке и нажми на любой свободный слот.",
	UDim2.fromOffset(18, 181),
	UDim2.new(1, -36, 0, 20),
	11,
	COL.muted,
	true,
	Enum.TextXAlignment.Center,
	4
)

-- ── заголовок блока 6 слотов ───────────────────────────────────────────────
local slotsHeader = create("Frame", {
	Name = "SlotsHeader",
	Position = UDim2.fromOffset(18, 204),
	Size = UDim2.new(1, -36, 0, 24),
	BackgroundTransparency = 1,
	ZIndex = 3,
}, panel)

local bankTitleLabel = makeLabel(slotsHeader, "SlotsTitle", "СЛОТЫ КОПИЛКИ • 0 / 6", UDim2.fromOffset(2, 0), UDim2.new(0.62, 0, 1, 0), 13, COL.gold, true, Enum.TextXAlignment.Left, 4)
local bankMetaLabel = makeLabel(slotsHeader, "SlotsSum", "В банке: 0$", UDim2.new(0.62, 0, 0, 0), UDim2.new(0.38, -2, 1, 0), 12, COL.green, true, Enum.TextXAlignment.Right, 4)

-- ── область 6 слотов на всю ширину окна (сетка 3×2) ────────────────────────
local bankPanel = create("Frame", {
	Name = "BankSlotsArea",
	Position = UDim2.fromOffset(18, 234),
	Size = UDim2.new(1, -36, 0, 360),
	BackgroundTransparency = 1,
	ZIndex = 3,
}, panel)

-- ══════════════════════════════════════════════════════════════════════════
--  ОТДЕЛЬНОЕ ОКНО ИНВЕНТАРЯ С ПОИСКОМ И СОРТИРОВКОЙ (820×600)
--    0–54    шапка (заголовок + целевой слот + [X])
--    62–100  поиск по названию предмета + очистка + счётчик
--    106–138 сортировка (ЦЕНА ↓/↑, А–Я, Я–А, РЕДКОСТЬ)
--    146–564 сетка карточек 3 колонки с крупными превью 224×124
--    568–590 строка статуса/подсказки
-- ══════════════════════════════════════════════════════════════════════════
local pickerBackdrop = create("TextButton", {
	Name = "PickerBackdrop",
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = COL.backdrop,
	BackgroundTransparency = GLASS.PickerBackdrop,
	BorderSizePixel = 0,
	AutoButtonColor = false,
	Selectable = false,
	Text = "",
	Active = true,
	Visible = false,
	ZIndex = 20,
}, overlay)

local pickerWin = create("Frame", {
	Name = "InventoryPicker",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.new(0.5, 0, 0.5, 16),
	Size = UDim2.fromOffset(PICKER_W, PICKER_H),
	BackgroundColor3 = COL.win,
	BackgroundTransparency = GLASS.PickerWindow,
	BorderSizePixel = 0,
	Active = true,
	Visible = false,
	ClipsDescendants = false,
	ZIndex = 21,
}, overlay)
pickerWin:SetAttribute("UIThemeStyled", true)
addCorner(pickerWin, 18)
addStroke(pickerWin, COL.gold, 1.7, 0.24)
addGradient(pickerWin, COL.winTop, COL.winBottom)
addWindowCrown(pickerWin, -20, 29)
addWinterFrostCorners(pickerWin, 46, 28, false)

local pickerScale = create("UIScale", {
	Name = "PickerScale",
	Scale = 1,
}, pickerWin)

-- ── шапка окна инвентаря ───────────────────────────────────────────────────
local pickerTopBar = create("Frame", {
	Name = "PickerTopBar",
	Size = UDim2.new(1, 0, 0, 54),
	BackgroundColor3 = COL.topA,
	BackgroundTransparency = GLASS.TopBar,
	BorderSizePixel = 0,
	ZIndex = 23,
}, pickerWin)
pickerTopBar:SetAttribute("UIThemeStyled", true)
addCorner(pickerTopBar, 18)
addGradient(pickerTopBar, COL.topA, COL.topB)

local pickerTopLine = create("Frame", {
	Name = "PickerHeaderLine",
	Size = UDim2.new(1, -36, 0, 2),
	Position = UDim2.new(0, 18, 1, -2),
	BackgroundColor3 = COL.cyan,
	BackgroundTransparency = 0.28,
	BorderSizePixel = 0,
	ZIndex = 24,
}, pickerTopBar)
addGradient(pickerTopLine, COL.cyan, COL.gold, 0)

local pickerTitleX = 20
makeLabel(pickerTopBar, "PickerTitle", "ИНВЕНТАРЬ • ВЫБОР СКИНА", UDim2.fromOffset(pickerTitleX, 0), UDim2.new(1, -(pickerTitleX + 240), 1, 0), 18, COL.goldBright, true, Enum.TextXAlignment.Left, 25)

local targetSlotBadge = create("TextLabel", {
	Name = "TargetSlotBadge",
	AnchorPoint = Vector2.new(1, 0.5),
	Position = UDim2.new(1, -64, 0.5, 0),
	Size = UDim2.fromOffset(152, 30),
	BackgroundColor3 = Color3.fromRGB(46, 98, 166),
	BackgroundTransparency = GLASS.ChipActive,
	BorderSizePixel = 0,
	Font = Enum.Font.GothamBlack,
	TextSize = 11,
	TextColor3 = COL.cyan,
	Text = "→ СЛОТ #1",
	ZIndex = 26,
}, pickerTopBar)
addCorner(targetSlotBadge, 9)
addStroke(targetSlotBadge, COL.cyan, 1.2, 0.34)

local pickerClose = create("TextButton", {
	Name = "PickerClose",
	AnchorPoint = Vector2.new(1, 0.5),
	Position = UDim2.new(1, -14, 0.5, 0),
	Size = UDim2.fromOffset(38, 38),
	BackgroundColor3 = COL.red,
	BackgroundTransparency = 0.02,
	BorderSizePixel = 0,
	Active = true,
	AutoButtonColor = false,
	Text = "",
	ZIndex = 40,
}, pickerTopBar)
local pickerCloseStroke = addStroke(pickerClose, COL.goldBright, 1.8, 0.08)
styleBaubleClose(pickerClose, pickerCloseStroke, 41)

-- ── строка поиска + счётчик результатов ────────────────────────────────────
local searchRow = create("Frame", {
	Name = "SearchRow",
	Position = UDim2.fromOffset(18, 62),
	Size = UDim2.new(1, -36, 0, 38),
	BackgroundTransparency = 1,
	ZIndex = 23,
}, pickerWin)

local searchFrame = create("Frame", {
	Name = "SearchFrame",
	Size = UDim2.new(1, -196, 1, 0),
	BackgroundColor3 = COL.input,
	BackgroundTransparency = GLASS.Input,
	BorderSizePixel = 0,
	ZIndex = 24,
}, searchRow)
addCorner(searchFrame, 10)
local searchStroke = addStroke(searchFrame, COL.stroke, 1.2, 0.36)

makeLabel(searchFrame, "SearchIcon", "🔍", UDim2.fromOffset(10, 0), UDim2.fromOffset(22, 38), 14, COL.cyan, false, Enum.TextXAlignment.Center, 25)

local searchBox = create("TextBox", {
	Name = "SearchBox",
	Position = UDim2.fromOffset(34, 0),
	Size = UDim2.new(1, -70, 1, 0),
	BackgroundTransparency = 1,
	ClearTextOnFocus = false,
	Font = Enum.Font.GothamMedium,
	TextSize = 13,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextColor3 = COL.text,
	PlaceholderColor3 = COL.dim,
	PlaceholderText = "Поиск по названию, редкости или кейсу...",
	Text = "",
	ZIndex = 25,
}, searchFrame)

local clearSearchBtn = create("TextButton", {
	Name = "ClearSearchButton",
	AnchorPoint = Vector2.new(1, 0.5),
	Position = UDim2.new(1, -7, 0.5, 0),
	Size = UDim2.fromOffset(24, 24),
	BackgroundColor3 = Color3.fromRGB(72, 92, 128),
	BackgroundTransparency = 0.2,
	BorderSizePixel = 0,
	AutoButtonColor = false,
	Text = "",
	Visible = false,
	ZIndex = 26,
}, searchFrame)
addCorner(clearSearchBtn, 7)
addCrossIcon(clearSearchBtn, 11, 2, Color3.fromRGB(255, 255, 255), 27)

local countBadge = create("TextLabel", {
	Name = "ResultCountBadge",
	AnchorPoint = Vector2.new(1, 0.5),
	Position = UDim2.new(1, 0, 0.5, 0),
	Size = UDim2.fromOffset(184, 38),
	BackgroundColor3 = COL.panel,
	BackgroundTransparency = GLASS.Chip,
	BorderSizePixel = 0,
	Font = Enum.Font.GothamBold,
	TextSize = 11,
	TextColor3 = COL.muted,
	Text = "Найдено: 0",
	TextTruncate = Enum.TextTruncate.AtEnd,
	ZIndex = 24,
}, searchRow)
addCorner(countBadge, 10)
addStroke(countBadge, COL.stroke, 1.1, 0.44)

-- ── панель сортировки ──────────────────────────────────────────────────────
local sortRow = create("Frame", {
	Name = "SortRow",
	Position = UDim2.fromOffset(18, 106),
	Size = UDim2.new(1, -36, 0, 32),
	BackgroundTransparency = 1,
	ZIndex = 23,
}, pickerWin)

makeLabel(sortRow, "SortLabel", "СОРТ:", UDim2.fromOffset(0, 0), UDim2.fromOffset(52, 32), 11, COL.muted, true, Enum.TextXAlignment.Left, 24)

local SORT_OPTIONS = {
	{ Id = "price_desc", Label = "ЦЕНА ↓", Width = 104 },
	{ Id = "price_asc", Label = "ЦЕНА ↑", Width = 104 },
	{ Id = "name_asc", Label = "НАЗВАНИЕ А–Я", Width = 148 },
	{ Id = "name_desc", Label = "НАЗВАНИЕ Я–А", Width = 148 },
	{ Id = "rarity_desc", Label = "РЕДКОСТЬ ↓", Width = 132 },
}

local sortButtons = {}
do
	local sx = 54
	for _, opt in ipairs(SORT_OPTIONS) do
		local btn = create("TextButton", {
			Name = "Sort_" .. opt.Id,
			Position = UDim2.fromOffset(sx, 0),
			Size = UDim2.fromOffset(opt.Width, 32),
			BackgroundColor3 = COL.panel,
			BackgroundTransparency = GLASS.Chip,
			BorderSizePixel = 0,
			AutoButtonColor = false,
			Font = Enum.Font.GothamBold,
			TextSize = 11,
			TextColor3 = COL.muted,
			Text = opt.Label,
			ZIndex = 24,
		}, sortRow)
		addCorner(btn, 9)
		local st = addStroke(btn, COL.stroke, 1.1, 0.42)
		sortButtons[opt.Id] = { Button = btn, Stroke = st }
		sx += opt.Width + 8
	end
end

-- ── сетка карточек инвентаря (3 колонки, крупные превью 224×124) ───────────
local pickerList = create("ScrollingFrame", {
	Name = "InventoryList",
	Position = UDim2.fromOffset(18, 146),
	Size = UDim2.new(1, -36, 0, 418),
	BackgroundColor3 = COL.panel,
	BackgroundTransparency = GLASS.PickerList,
	BorderSizePixel = 0,
	ScrollBarThickness = 5,
	ScrollBarImageColor3 = COL.cyan,
	ScrollBarImageTransparency = 0.25,
	CanvasSize = UDim2.new(0, 0, 0, 0),
	ZIndex = 23,
}, pickerWin)
pickerList:SetAttribute("UIThemeListStyled", true)
addCorner(pickerList, 13)
addStroke(pickerList, COL.stroke, 1.1, 0.46)

create("UIPadding", {
	PaddingTop = UDim.new(0, 10),
	PaddingBottom = UDim.new(0, 12),
	PaddingLeft = UDim.new(0, 10),
	PaddingRight = UDim.new(0, 10),
}, pickerList)

local pickerGrid = create("UIGridLayout", {
	Name = "InventoryGridLayout",
	CellSize = UDim2.fromOffset(244, 238),
	CellPadding = UDim2.fromOffset(10, 12),
	FillDirectionMaxCells = 3,
	SortOrder = Enum.SortOrder.LayoutOrder,
	HorizontalAlignment = Enum.HorizontalAlignment.Left,
}, pickerList)

pickerGrid:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(function()
	pickerList.CanvasSize = UDim2.new(0, 0, 0, pickerGrid.AbsoluteContentSize.Y + 24)
end)

local pickerEmptyLabel = makeLabel(
	pickerWin,
	"PickerEmptyLabel",
	"Инвентарь пуст — открой кейс, чтобы положить скин в копилку.",
	UDim2.fromOffset(36, 310),
	UDim2.new(1, -72, 0, 56),
	14,
	COL.muted,
	true,
	Enum.TextXAlignment.Center,
	25
)
pickerEmptyLabel.TextWrapped = true
pickerEmptyLabel.Visible = false

local pickerStatus = makeLabel(
	pickerWin,
	"PickerStatus",
	"Нажми на предмет или кнопку «ПОЛОЖИТЬ», чтобы отправить скин в выбранный слот.",
	UDim2.fromOffset(20, 568),
	UDim2.new(1, -40, 0, 22),
	11,
	COL.muted,
	true,
	Enum.TextXAlignment.Center,
	24
)

-- ══════════════════════════════════════════════════════════════════════════
--  АДАПТИВНОЕ МАСШТАБИРОВАНИЕ ПОД ЛЮБОЙ ЭКРАН
-- ══════════════════════════════════════════════════════════════════════════
local function updateWindowScales()
	local cam = workspace.CurrentCamera
	local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
	if vp.X <= 0 or vp.Y <= 0 then
		return
	end
	-- Запас сверху +70px под баннер-шапку, по бокам под свес баннера (928px) и снизу под сосульки
	panelScale.Scale = math.clamp(math.min((vp.X - 40) / (WIN_W + 56), (vp.Y - 40) / (WIN_H + 114)), 0.34, 1.0)
	pickerScale.Scale = math.clamp(math.min((vp.X - 24) / PICKER_W, (vp.Y - 64) / (PICKER_H + 62)), 0.34, 1.0)
end
updateWindowScales()
do
	local lastVp = Vector2.zero
	RunService.Heartbeat:Connect(function()
		local cam = workspace.CurrentCamera
		local vp = cam and cam.ViewportSize
		if vp and vp ~= lastVp then
			lastVp = vp
			updateWindowScales()
		end
	end)
end

-- ══════════════════════════════════════════════════════════════════════════
--  ОБНОВЛЕНИЕ СВОДКИ, СТАТУСА И СОРТИРОВКИ
-- ══════════════════════════════════════════════════════════════════════════
local requestState
local renderPickerList
local closePicker

local function updateSummary()
	if not currentState or not currentState.Bank then
		return
	end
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
		collectButton.BackgroundColor3 = Color3.fromRGB(255, 204, 68)
		collectButton.BackgroundTransparency = 0.04
		collectButton.TextColor3 = Color3.fromRGB(24, 28, 40)
		collectGradient.Color = ColorSequence.new(Color3.fromRGB(255, 224, 114), Color3.fromRGB(224, 152, 26))
		collectStroke.Color = COL.goldBright
		collectStroke.Transparency = 0.14
		collectButton.Active = not busy
	else
		collectButton.Text = "ЗАБРАТЬ ДОХОД  •  0$"
		collectButton.BackgroundColor3 = Color3.fromRGB(62, 88, 126)
		collectButton.BackgroundTransparency = 0.24
		collectButton.TextColor3 = COL.ice
		collectGradient.Color = ColorSequence.new(Color3.fromRGB(82, 118, 166), Color3.fromRGB(52, 78, 116))
		collectStroke.Color = COL.stroke
		collectStroke.Transparency = 0.38
		collectButton.Active = false
	end
end

local function applyAccessHint()
	if not currentState then
		return
	end
	if currentState.Near == false then
		if currentState.ZoneOk == false then
			statusLabel.Text = "Копилка доступна со второй зоны — открой её в меню зон."
		else
			statusLabel.Text = "Ты не у копилки: слоты и доход видны, а положить/забрать скин можно рядом с ней."
		end
		statusLabel.TextColor3 = COL.muted
		return
	end
	if currentState.Loaded == false then
		statusLabel.Text = "Загружаем данные профиля…"
		statusLabel.TextColor3 = COL.muted
		return
	end
	if type(currentState.Message) == "string" and currentState.Message ~= "" then
		statusLabel.Text = currentState.Message
		statusLabel.TextColor3 = currentState.Success and COL.green or COL.red
	end
end

local function updateSortVisuals()
	for id, entry in pairs(sortButtons) do
		local active = (id == sortMode)
		entry.Button.BackgroundColor3 = active and Color3.fromRGB(52, 118, 194) or COL.panel
		entry.Button.BackgroundTransparency = active and GLASS.ChipActive or GLASS.Chip
		entry.Button.TextColor3 = active and Color3.fromRGB(255, 255, 255) or COL.muted
		entry.Stroke.Color = active and COL.cyan or COL.stroke
		entry.Stroke.Transparency = active and 0.14 or 0.42
	end
end

local function clearChildrenOfClass(container, skipLayouts)
	for _, child in ipairs(container:GetChildren()) do
		if child:IsA("GuiObject") then
			child:Destroy()
		elseif not skipLayouts and (child:IsA("UIGridLayout") or child:IsA("UIListLayout")) then
			child:Destroy()
		end
	end
end

-- ══════════════════════════════════════════════════════════════════════════
--  ОТКРЫТИЕ / ЗАКРЫТИЕ ОКНА ИНВЕНТАРЯ И ФИЛЬТРАЦИЯ/СОРТИРОВКА
-- ══════════════════════════════════════════════════════════════════════════
local function openPicker(slotIndex)
	local bank = currentState and currentState.Bank
	local bankItems = bank and bank.Items or {}
	if #bankItems >= MAX_SLOTS then
		statusLabel.Text = "Все 6 слотов копилки заняты."
		statusLabel.TextColor3 = COL.gold
		return
	end
	targetSlotIndex = slotIndex or (#bankItems + 1)
	pickerOpened = true
	targetSlotBadge.Text = "→ СЛОТ #" .. tostring(targetSlotIndex)
	pickerStatus.Text = "Нажми на предмет или кнопку «ПОЛОЖИТЬ», чтобы отправить скин в слот #" .. tostring(targetSlotIndex) .. "."
	pickerStatus.TextColor3 = COL.muted
	clearSearchBtn.Visible = trimText(searchBox.Text) ~= ""
	updateSortVisuals()
	renderPickerList()

	pickerBackdrop.Visible = true
	pickerWin.Visible = true
	pickerWin.Position = UDim2.fromScale(0.5, 0.53)
	pickerWin.BackgroundTransparency = GLASS.PickerWindow + 0.10
	TweenService:Create(pickerWin, TweenInfo.new(0.16, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
		Position = UDim2.fromScale(0.5, 0.5),
		BackgroundTransparency = GLASS.PickerWindow,
	}):Play()
end

closePicker = function()
	if not pickerOpened then
		return
	end
	pickerOpened = false
	targetSlotIndex = nil
	pickerBackdrop.Visible = false
	pickerWin.Visible = false
end

local function matchesQuery(item, q)
	if q == "" then
		return true
	end
	local name = lowerUtf8(item.Name)
	local rarity = lowerUtf8(item.Rarity)
	local wear = lowerUtf8(item.WearShort or item.WearId or "")
	local caseName = lowerUtf8(item.CaseName or item.CaseId or "")
	local mutation = lowerUtf8(item.MutationName or "")
	return (string.find(name, q, 1, true) ~= nil)
		or (string.find(rarity, q, 1, true) ~= nil)
		or (string.find(wear, q, 1, true) ~= nil)
		or (string.find(caseName, q, 1, true) ~= nil)
		or (string.find(mutation, q, 1, true) ~= nil)
end

local function sortInventoryItems(list)
	table.sort(list, function(a, b)
		local pa = tonumber(a.Price) or 0
		local pb = tonumber(b.Price) or 0
		local na = lowerUtf8(a.Name)
		local nb = lowerUtf8(b.Name)
		if sortMode == "price_asc" then
			if pa ~= pb then return pa < pb end
			return na < nb
		elseif sortMode == "name_asc" then
			if na ~= nb then return na < nb end
			return pa > pb
		elseif sortMode == "name_desc" then
			if na ~= nb then return na > nb end
			return pa > pb
		elseif sortMode == "rarity_desc" then
			local ra = getRarityRank(a.Rarity)
			local rb = getRarityRank(b.Rarity)
			if ra ~= rb then return ra > rb end
			if pa ~= pb then return pa > pb end
			return na < nb
		else -- price_desc
			if pa ~= pb then return pa > pb end
			return na < nb
		end
	end)
end

renderPickerList = function()
	clearChildrenOfClass(pickerList, true)
	local inventory = (currentState and currentState.Inventory) or {}
	local q = lowerUtf8(trimText(searchQuery))

	local filtered = {}
	local filteredSum = 0
	for _, item in ipairs(inventory) do
		if typeof(item) == "table" and matchesQuery(item, q) then
			table.insert(filtered, item)
			filteredSum += math.max(0, tonumber(item.Price) or 0)
		end
	end
	sortInventoryItems(filtered)

	if q == "" then
		countBadge.Text = string.format("Скинов: %d • %s", #filtered, formatMoney(filteredSum))
	else
		countBadge.Text = string.format("Найдено: %d / %d", #filtered, #inventory)
	end

	if #inventory == 0 then
		pickerEmptyLabel.Text = "Инвентарь пуст — открой кейс, чтобы положить скин в копилку."
		pickerEmptyLabel.Visible = true
		pickerList.CanvasSize = UDim2.new(0, 0, 0, 0)
		return
	elseif #filtered == 0 then
		pickerEmptyLabel.Text = "Ничего не найдено по запросу «" .. trimText(searchQuery) .. "».\nПопробуй другое слово или очисти поиск."
		pickerEmptyLabel.Visible = true
		pickerList.CanvasSize = UDim2.new(0, 0, 0, 0)
		return
	end
	pickerEmptyLabel.Visible = false

	local function doDeposit(uid)
		if busy or not uid then
			return
		end
		pickerStatus.Text = "Кладём скин в копилку..."
		pickerStatus.TextColor3 = COL.muted
		local ok, response = requestState("Deposit", uid)
		if ok and response and response.Success then
			closePicker()
		else
			local msg = (response and response.Message) or "Не удалось положить скин."
			pickerStatus.Text = msg
			pickerStatus.TextColor3 = COL.red
		end
	end

	for order, item in ipairs(filtered) do
		local rarity, detailText = getItemDetails(item)
		local accent = getRarityColor(rarity)

		local card = create("TextButton", {
			Name = "InvCard_" .. tostring(item.Uid or order),
			Size = UDim2.fromOffset(244, 238),
			BackgroundColor3 = COL.card,
			BackgroundTransparency = GLASS.PickerCard,
			BorderSizePixel = 0,
			AutoButtonColor = false,
			Text = "",
			LayoutOrder = order,
			ZIndex = 24,
		}, nil)
		card:SetAttribute("NoAutoIcon", true)
		card:SetAttribute("ItemName", tostring(item.Name or ""))
		card:SetAttribute("SkinName", tostring(item.Name or ""))
		card:SetAttribute("CaseId", tostring(item.CaseId or ""))
		card.Parent = pickerList
		addCorner(card, 13)
		addGradient(card, COL.cardTop, COL.cardDeep)
		local cardStroke = addStroke(card, accent, 1.3, 0.26)
		-- Чистая снежная шапка у верхней кромки карточки инвентаря (не обрезается ScrollingFrame и не мешает витрине)
		addWinterSnowCap(card, 16, 0, 10, 26, (order % 2 == 0) and "SmoothCapB" or "SmoothCapA", 0.12)

		-- Крупная витрина скина (224×124)
		makeSkinTile(card, item, UDim2.fromOffset(10, 10), UDim2.fromOffset(224, 124), accent, 25)

		makeLabel(card, "SkinName", tostring(item.Name or "Неизвестный скин"), UDim2.fromOffset(10, 142), UDim2.fromOffset(224, 19), 13, COL.text, true, Enum.TextXAlignment.Left, 25)
		makeLabel(card, "SkinDetails", detailText, UDim2.fromOffset(10, 162), UDim2.fromOffset(224, 16), 10, accent, false, Enum.TextXAlignment.Left, 25)
		makeLabel(card, "SkinPrice", formatMoney(item.Price), UDim2.fromOffset(10, 192), UDim2.fromOffset(108, 20), 13, COL.gold, true, Enum.TextXAlignment.Left, 25)
		local caseLbl = makeLabel(card, "SkinCase", tostring(item.CaseName or item.CaseId or ""), UDim2.fromOffset(10, 212), UDim2.fromOffset(108, 14), 9, COL.dim, false, Enum.TextXAlignment.Left, 25)
		caseLbl:SetAttribute("NoAutoIcon", true)

		local depositBtn = create("TextButton", {
			Name = "DepositButton",
			Position = UDim2.fromOffset(122, 194),
			Size = UDim2.fromOffset(112, 32),
			BackgroundColor3 = Color3.fromRGB(48, 152, 96),
			BackgroundTransparency = GLASS.Button,
			BorderSizePixel = 0,
			AutoButtonColor = false,
			Font = Enum.Font.GothamBlack,
			TextSize = 11,
			TextColor3 = Color3.fromRGB(255, 255, 255),
			Text = "ПОЛОЖИТЬ",
			ZIndex = 27,
		}, card)
		addCorner(depositBtn, 9)
		local btnStroke = addStroke(depositBtn, COL.green, 1.2, 0.28)
		addGradient(depositBtn, Color3.fromRGB(58, 184, 114), Color3.fromRGB(36, 126, 76))
		addButtonSheen(depositBtn, 0.68)

		card.MouseEnter:Connect(function()
			TweenService:Create(card, TweenInfo.new(0.11), {
				BackgroundTransparency = math.max(0.18, GLASS.PickerCard - 0.14),
			}):Play()
			TweenService:Create(cardStroke, TweenInfo.new(0.11), { Transparency = 0.08 }):Play()
		end)
		card.MouseLeave:Connect(function()
			TweenService:Create(card, TweenInfo.new(0.13), {
				BackgroundTransparency = GLASS.PickerCard,
			}):Play()
			TweenService:Create(cardStroke, TweenInfo.new(0.13), { Transparency = 0.30 }):Play()
		end)
		depositBtn.MouseEnter:Connect(function()
			TweenService:Create(btnStroke, TweenInfo.new(0.10), { Transparency = 0.04 }):Play()
		end)
		depositBtn.MouseLeave:Connect(function()
			TweenService:Create(btnStroke, TweenInfo.new(0.12), { Transparency = 0.28 }):Play()
		end)

		card.Activated:Connect(function()
			doDeposit(item.Uid)
		end)
		depositBtn.Activated:Connect(function()
			doDeposit(item.Uid)
		end)
	end

	-- Мгновенный расчёт высоты скролла
	local rows = math.ceil(#filtered / 3)
	pickerList.CanvasSize = UDim2.new(0, 0, 0, rows * 250 + 26)
end

-- ══════════════════════════════════════════════════════════════════════════
--  ОТРИСОВКА 6 ШИРОКИХ СЛОТОВ КОПИЛКИ (3×2 НА ВСЮ ШИРИНУ ОКНА)
-- ══════════════════════════════════════════════════════════════════════════
local function renderSlots(bank)
	clearChildrenOfClass(bankPanel, false)
	local bankItems = bank.Items or {}
	local bankSum = 0
	for _, item in ipairs(bankItems) do
		bankSum += math.max(0, tonumber(item.Price) or 0)
	end
	bankTitleLabel.Text = string.format("СЛОТЫ КОПИЛКИ • %d / %d", #bankItems, MAX_SLOTS)
	bankMetaLabel.Text = "В банке: " .. formatMoney(bankSum)

	local innerW = WIN_W - 36
	local innerH = 360
	local cols, rows = 3, 2
	local colGap, rowGap = 12, 12
	local cardW = math.floor((innerW - colGap * (cols - 1)) / cols)
	local cardH = math.floor((innerH - rowGap * (rows - 1)) / rows)

	for slot = 1, MAX_SLOTS do
		local colIdx = (slot - 1) % cols
		local rowIdx = math.floor((slot - 1) / cols)
		local posX = colIdx * (cardW + colGap)
		local posY = rowIdx * (cardH + rowGap)
		local item = bankItems[slot]

		if item then
			-- ── занятый слот с крупным превью 253×92 и кнопкой «ЗАБРАТЬ» ──
			local rarity, detailText = getItemDetails(item)
			local accent = getRarityColor(rarity)

			local card = create("Frame", {
				Name = "BankSlot_" .. tostring(slot),
				Position = UDim2.fromOffset(posX, posY),
				Size = UDim2.fromOffset(cardW, cardH),
				BackgroundColor3 = COL.card,
				BackgroundTransparency = GLASS.SlotActive,
				BorderSizePixel = 0,
				ZIndex = 4,
			}, nil)
			card:SetAttribute("NoAutoIcon", true)
			card:SetAttribute("ItemName", tostring(item.Name or ""))
			card:SetAttribute("SkinName", tostring(item.Name or ""))
			card:SetAttribute("CaseId", tostring(item.CaseId or ""))
			card.Parent = bankPanel
			addCorner(card, 14)
			addGradient(card, COL.cardTop, COL.cardDeep)
			addStroke(card, COL.gold, 1.6, 0.18)
			local slotCapList = { "IcicleCapA", "IcicleCapB", "IcicleCapC", "SmoothCapA", "SmoothCapB", "SmoothCapC" }
			addWinterSnowCap(card, 18, -9, (slot <= 3) and 22 or 15, 8, slotCapList[slot] or "SmoothCapB", 0.04)

			-- Крупная витрина скина (253×92 — на всю ширину карточки)
			makeSkinTile(card, item, UDim2.fromOffset(10, 10), UDim2.fromOffset(cardW - 20, 92), accent, 5)

			-- Золотой бейдж номера слота поверх левого угла карточки
			local badge = create("TextLabel", {
				Name = "SlotBadge",
				Position = UDim2.fromOffset(14, 14),
				Size = UDim2.fromOffset(32, 20),
				BackgroundColor3 = COL.goldDeep,
				BackgroundTransparency = 0.08,
				BorderSizePixel = 0,
				Font = Enum.Font.GothamBlack,
				TextSize = 11,
				TextColor3 = COL.snowTop,
				Text = "#" .. tostring(slot),
				ZIndex = 7,
			}, card)
			addCorner(badge, 10)
			addStroke(badge, COL.goldBright, 1.3, 0.14)
			addGradient(badge, COL.gold, COL.goldDeep)

			makeLabel(card, "SlotName", tostring(item.Name or "Неизвестный скин"), UDim2.fromOffset(10, 106), UDim2.fromOffset(cardW - 20, 18), 13, COL.text, true, Enum.TextXAlignment.Left, 5)
			makeLabel(card, "SlotDetails", detailText, UDim2.fromOffset(10, 124), UDim2.fromOffset(cardW - 108, 15), 10, accent, false, Enum.TextXAlignment.Left, 5)
			makeLabel(card, "SlotPrice", formatMoney(item.Price), UDim2.fromOffset(cardW - 96, 124), UDim2.fromOffset(86, 15), 11, COL.gold, true, Enum.TextXAlignment.Right, 5)

			local withdrawBtn = create("TextButton", {
				Name = "WithdrawButton",
				Position = UDim2.fromOffset(10, 142),
				Size = UDim2.fromOffset(cardW - 20, 24),
				BackgroundColor3 = Color3.fromRGB(238, 186, 56),
				BackgroundTransparency = 0.08,
				BorderSizePixel = 0,
				AutoButtonColor = false,
				Font = Enum.Font.GothamBlack,
				TextSize = 11,
				TextColor3 = Color3.fromRGB(26, 32, 46),
				Text = "ЗАБРАТЬ",
				ZIndex = 6,
			}, card)
			addCorner(withdrawBtn, 8)
			local wStroke = addStroke(withdrawBtn, COL.goldBright, 1.2, 0.22)
			addGradient(withdrawBtn, Color3.fromRGB(255, 224, 118), Color3.fromRGB(218, 154, 34))

			withdrawBtn.MouseEnter:Connect(function()
				TweenService:Create(withdrawBtn, TweenInfo.new(0.11), { BackgroundTransparency = 0 }):Play()
				TweenService:Create(wStroke, TweenInfo.new(0.11), { Transparency = 0.04 }):Play()
			end)
			withdrawBtn.MouseLeave:Connect(function()
				TweenService:Create(withdrawBtn, TweenInfo.new(0.13), { BackgroundTransparency = 0.08 }):Play()
				TweenService:Create(wStroke, TweenInfo.new(0.13), { Transparency = 0.22 }):Play()
			end)
			withdrawBtn.Activated:Connect(function()
				if not busy then
					requestState("Withdraw", item.Uid)
				end
			end)
		else
			-- ── свободный слот (кликабельная карточка → открывает окно инвентаря) ──
			local card = create("TextButton", {
				Name = "EmptySlot_" .. tostring(slot),
				Position = UDim2.fromOffset(posX, posY),
				Size = UDim2.fromOffset(cardW, cardH),
				BackgroundColor3 = COL.card,
				BackgroundTransparency = GLASS.SlotEmpty,
				BorderSizePixel = 0,
				AutoButtonColor = false,
				Text = "",
				ZIndex = 4,
			}, bankPanel)
			addCorner(card, 14)
			addGradient(card, COL.cardTop, COL.cardDeep)
			local slotStroke = addStroke(card, COL.cyan, 1.3, 0.36)
			local emptyCapList = { "IcicleCapA", "IcicleCapB", "IcicleCapC", "SmoothCapA", "SmoothCapB", "SmoothCapC" }
			addWinterSnowCap(card, 18, -9, (slot <= 3) and 22 or 15, 8, emptyCapList[slot] or "SmoothCapB", 0.04)

			local plusTile = create("Frame", {
				Name = "EmptyPreviewTile",
				Position = UDim2.fromOffset(10, 10),
				Size = UDim2.fromOffset(cardW - 20, 92),
				BackgroundColor3 = COL.tile,
				BackgroundTransparency = GLASS.Tile,
				BorderSizePixel = 0,
				ZIndex = 5,
			}, card)
			addCorner(plusTile, 13)
			addStroke(plusTile, COL.strokeBright, 1.2, 0.34)
			addGradient(plusTile, COL.tileTop, COL.tileBottom)

			-- Чистый крупный белый «+» на полупрозрачном фоне слота (без старых обрезок)
			create("TextLabel", {
				Name = "PlusIcon",
				Size = UDim2.fromScale(1, 1),
				BackgroundTransparency = 1,
				Font = Enum.Font.GothamBlack,
				TextSize = 42,
				TextColor3 = COL.snowTop,
				TextStrokeColor3 = COL.textStroke,
				TextStrokeTransparency = 0.42,
				TextTransparency = 0.04,
				Text = "+",
				ZIndex = 7,
			}, plusTile)

			makeLabel(card, "EmptySlotName", "СЛОТ #" .. tostring(slot), UDim2.fromOffset(10, 108), UDim2.fromOffset(120, 18), 13, COL.text, true, Enum.TextXAlignment.Left, 5)
			makeLabel(card, "EmptySlotState", "СВОБОДЕН", UDim2.fromOffset(132, 108), UDim2.fromOffset(cardW - 142, 18), 11, COL.cyan, true, Enum.TextXAlignment.Right, 5)

			local addPill = create("TextLabel", {
				Name = "AddSkinPill",
				Position = UDim2.fromOffset(10, 131),
				Size = UDim2.fromOffset(cardW - 20, 33),
				BackgroundColor3 = Color3.fromRGB(48, 122, 198),
				BackgroundTransparency = GLASS.Button,
				BorderSizePixel = 0,
				Font = Enum.Font.GothamBlack,
				TextSize = 12,
				TextColor3 = Color3.fromRGB(255, 255, 255),
				TextStrokeColor3 = COL.textStroke,
				TextStrokeTransparency = 0.56,
				Text = "+ ПОЛОЖИТЬ СКИН",
				ZIndex = 5,
			}, card)
			addCorner(addPill, 10)
			local pillStroke = addStroke(addPill, COL.cyan, 1.3, 0.24)
			addGradient(addPill, Color3.fromRGB(66, 152, 236), Color3.fromRGB(36, 94, 164))
			addButtonSheen(addPill, 0.64)

			card.MouseEnter:Connect(function()
				TweenService:Create(card, TweenInfo.new(0.12), {
					BackgroundTransparency = math.max(0.20, GLASS.SlotEmpty - 0.14),
				}):Play()
				TweenService:Create(slotStroke, TweenInfo.new(0.12), {
					Color = COL.cyan,
					Transparency = 0.12,
				}):Play()
				TweenService:Create(addPill, TweenInfo.new(0.12), {
					BackgroundTransparency = 0.02,
				}):Play()
				TweenService:Create(pillStroke, TweenInfo.new(0.12), { Transparency = 0.04 }):Play()
			end)
			card.MouseLeave:Connect(function()
				TweenService:Create(card, TweenInfo.new(0.14), {
					BackgroundTransparency = GLASS.SlotEmpty,
				}):Play()
				TweenService:Create(slotStroke, TweenInfo.new(0.14), {
					Color = COL.cyan,
					Transparency = 0.36,
				}):Play()
				TweenService:Create(addPill, TweenInfo.new(0.14), {
					BackgroundTransparency = GLASS.Button,
				}):Play()
				TweenService:Create(pillStroke, TweenInfo.new(0.14), { Transparency = 0.24 }):Play()
			end)
			card.Activated:Connect(function()
				openPicker(slot)
			end)
		end
	end
end

-- ══════════════════════════════════════════════════════════════════════════
--  ОБНОВЛЕНИЕ ДАННЫХ И ЗАПРОСЫ К СЕРВЕРУ
-- ══════════════════════════════════════════════════════════════════════════
local function render(response)
	if typeof(response) ~= "table" then
		return
	end
	local bank = response.Bank or (currentState and currentState.Bank)
	local inventory = response.Inventory or (currentState and currentState.Inventory) or {}
	if not bank then
		return
	end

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

	renderSlots(bank)
	if pickerOpened then
		renderPickerList()
	end
	updateSummary()
	applyAccessHint()
end

requestState = function(action, uid)
	if busy then
		return false, nil
	end
	if not PiggyBankRequest then
		statusLabel.Text = "Сервер копилки не загрузился — окно только для просмотра."
		statusLabel.TextColor3 = COL.red
		return false, nil
	end

	busy = true
	collectButton.Active = false
	local ok, response = pcall(function()
		return PiggyBankRequest:InvokeServer(action, uid)
	end)
	busy = false

	if not ok or typeof(response) ~= "table" then
		statusLabel.Text = "Не удалось связаться с копилкой. Попробуй ещё раз."
		statusLabel.TextColor3 = COL.red
		warn("[PiggyBank] запрос '" .. tostring(action) .. "' не выполнен: " .. tostring(response))
		updateSummary()
		return false, nil
	end

	-- Профиль ещё грузится — повторяем Get автоматически
	if response.Loaded == false and action == "Get" and opened and getRetries < GET_RETRY_LIMIT then
		getRetries += 1
		render(response)
		task.delay(0.7, function()
			if opened then
				requestState("Get")
			end
		end)
		return true, response
	end
	if action == "Get" then
		getRetries = 0
	end

	render(response)
	return true, response
end

-- ══════════════════════════════════════════════════════════════════════════
--  УПРАВЛЕНИЕ ПОИСКОМ, СОРТИРОВКОЙ И ЗАКРЫТИЕМ ОКОН
-- ══════════════════════════════════════════════════════════════════════════
searchBox:GetPropertyChangedSignal("Text"):Connect(function()
	searchQuery = searchBox.Text
	clearSearchBtn.Visible = trimText(searchQuery) ~= ""
	if pickerOpened then
		renderPickerList()
	end
end)

searchBox.Focused:Connect(function()
	TweenService:Create(searchStroke, TweenInfo.new(0.12), {
		Color = COL.cyan,
		Transparency = 0.08,
	}):Play()
end)

searchBox.FocusLost:Connect(function()
	TweenService:Create(searchStroke, TweenInfo.new(0.14), {
		Color = COL.stroke,
		Transparency = 0.36,
	}):Play()
end)

clearSearchBtn.Activated:Connect(function()
	searchBox.Text = ""
	searchQuery = ""
	clearSearchBtn.Visible = false
	if pickerOpened then
		renderPickerList()
	end
end)

for id, entry in pairs(sortButtons) do
	entry.Button.Activated:Connect(function()
		if sortMode == id then
			return
		end
		sortMode = id
		updateSortVisuals()
		if pickerOpened then
			renderPickerList()
		end
	end)
end

local function closeBank()
	if not opened then
		return
	end
	closePicker()
	opened = false
	timerToken += 1
	overlay.Visible = false
end

collectButton.Activated:Connect(function()
	if busy then
		return
	end
	local bank = currentState and currentState.Bank
	if not bank then
		return
	end
	local elapsed = math.min(math.max(0, os.clock() - stateReceivedAt), tonumber(bank.RemainingSeconds) or 0)
	local estimated = (tonumber(bank.Accrued) or 0) + (tonumber(bank.IncomePerHour) or 0) * elapsed / 3600
	if math.floor(estimated) >= 1 then
		requestState("Collect")
	end
end)

closeButton.Activated:Connect(closeBank)
pickerClose.Activated:Connect(closePicker)

UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if not opened then
		return
	end
	if gameProcessed or UserInputService:GetFocusedTextBox() ~= nil then
		return
	end
	if input.KeyCode == Enum.KeyCode.Escape then
		if pickerOpened then
			closePicker()
		else
			closeBank()
		end
	end
end)

-- Подложки не закрывают ни основное окно «КОПИЛКА», ни окно инвентаря:
-- закрытие выполняется только кнопкой «✕», клавишей Escape или при выходе из зоны копилки.

local function openBank()
	opened = true
	overlay.Visible = true
	closePicker()
	updateWindowScales()
	panel.Position = UDim2.fromScale(0.5, 0.54)
	panel.BackgroundTransparency = GLASS.Window + 0.10
	TweenService:Create(panel, TweenInfo.new(0.18, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
		Position = UDim2.fromScale(0.5, 0.5),
		BackgroundTransparency = GLASS.Window,
	}):Play()

	if currentState and currentState.Bank then
		renderSlots(currentState.Bank)
		updateSummary()
	end
	statusLabel.Text = "Загружаем копилку..."
	statusLabel.TextColor3 = COL.muted
	getRetries = 0
	requestState("Get")

	timerToken += 1
	local myToken = timerToken
	task.spawn(function()
		while opened and timerToken == myToken do
			task.wait(0.1)
			if opened and timerToken == myToken then
				updateSummary()
			end
		end
	end)
end

local piggyOpenConn = nil
local function bindPiggyBankOpen(remote)
	if piggyOpenConn or not (remote and remote:IsA("RemoteEvent")) then
		return
	end
	PiggyBankOpen = remote
	piggyOpenConn = remote.OnClientEvent:Connect(function()
		if not opened then
			openBank()
		end
	end)
end

if PiggyBankOpen then
	bindPiggyBankOpen(PiggyBankOpen)
end

if not PiggyBankOpen or not PiggyBankRequest then
	local waitConn
	waitConn = ReplicatedStorage.ChildAdded:Connect(function(child)
		if child.Name == "PiggyBankOpen" and child:IsA("RemoteEvent") then
			bindPiggyBankOpen(child)
		elseif child.Name == "PiggyBankRequest" and child:IsA("RemoteFunction") then
			PiggyBankRequest = child
		end
		if piggyOpenConn and PiggyBankRequest and waitConn then
			waitConn:Disconnect()
			waitConn = nil
		end
	end)
end

-- ══════════════════════════════════════════════════════════════════════════
--  КОНТУР У МОДЕЛИ КОПИЛКИ В МИРЕ (сохранён без изменений)
-- ══════════════════════════════════════════════════════════════════════════
do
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
		for _, part in ipairs(segments) do
			part.Transparency = 1
		end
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
		if prompt and prompt:IsA("ProximityPrompt") then
			prompt.Enabled = false
		end
		local frame, size
		if model:IsA("Model") then
			frame, size = model:GetBoundingBox()
		else
			frame, size = model.CFrame, model.Size
		end
		local oldLabel = model:FindFirstChild("PiggyBankName")
		if oldLabel and oldLabel:IsA("BillboardGui") then
			oldLabel.Enabled = false
		end
		local adornee, largest = nil, -1
		local function consider(part)
			if part:IsA("BasePart") and part.Transparency < 0.9 and part.Material ~= Enum.Material.Neon then
				local v = part.Size.X * part.Size.Y * part.Size.Z
				if v > largest then
					largest, adornee = v, part
				end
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
			local halfHeight = (math.abs(cf.RightVector.Y) * sz.X + math.abs(cf.UpVector.Y) * sz.Y + math.abs(cf.LookVector.Y) * sz.Z) / 2
			label.StudsOffsetWorldSpace = Vector3.new(0, halfHeight + 2.5, 0)
			label.Enabled = true
		else
			label.Enabled = false
		end
		local serverRadius = model:GetAttribute("PiggyInteractRadius")
		local serverCenter = model:GetAttribute("PiggyInteractCenter")
		radius = math.clamp(math.sqrt(size.X * size.X + size.Z * size.Z) / 2 + margin, 16, 60)
		if type(serverRadius) == "number" and serverRadius > 0 then
			radius = math.clamp(serverRadius, 8, 80)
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
		local ground = floorAt(frame.Position.X, frame.Position.Z)
		if not ground then
			ground = floorAt(frame.Position.X + radius, frame.Position.Z)
		end
		if not ground then
			hide()
			return
		end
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
	RunService.Heartbeat:Connect(function(dt)
		elapsed += dt
		if elapsed >= 1 then
			elapsed = 0
			updateRing()
		end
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
				task.spawn(function()
					if inside and not opened then
						openBank()
					end
				end)
			else
				closeBank()
			end
		end
	end)
end