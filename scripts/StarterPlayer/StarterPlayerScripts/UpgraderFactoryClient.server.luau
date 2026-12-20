--[[
	UpgraderFactoryClient.lua  («UpgraderfactoryClient»)
	Тип: LocalScript / Client Script
	Где лежит: StarterPlayer > StarterPlayerScripts (создаёт ScreenGui "UpgraderFactoryGui", DisplayOrder 60)
	Назначение: окно ⚙️ Апгрейдера — 3 слота с живыми таймерами (Heartbeat),
	превью выбранного скина → подтверждение → Start; у слота кнопки Claim (по готовности)
	и Cancel (с возвратом). Выбор скина вынесен в отдельное полупрозрачное окно инвентаря
	с живым поиском, сортировкой и фильтром «Только подходящие».
	Реплики: ReplicatedStorage.UpgraderFactory_Open (RE, сервер→клиент «открой»),
	UpgraderFactory_Action (RF: Get / Start(uid) / Cancel(slotId) / Claim(slotId)).
	Данные из payload: Money, MaxSlots, Slots[{SlotId,StartedAt,Duration,Remaining,Ready,Refund,Item,NextItem}],
	Skins[{Uid,Name,Price,WearShort,CanUpgrade,NextWearShort,NextPrice,Cost30}], Success, Message.
	Парный сервер: scripts/UpgraderFactoryScript.lua.

	[UI v2] Полупрозрачное матовое стекло (защищено от перезаписи UIThemeApplier),
	убран нижний список скинов из основного окна, добавлено отдельное окно выбора
	из инвентаря с поиском (включая кириллицу), сортировкой и фильтром подходящих скинов.
	Серверная логика апгрейда, таймера и комиссии не изменялась.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local OpenUpgraderRemote = ReplicatedStorage:WaitForChild("UpgraderFactory_Open")
local ActionUpgraderRemote = ReplicatedStorage:WaitForChild("UpgraderFactory_Action")

-- Безопасная поддержка безопасных зон (если модуль есть в ReplicatedStorage)
local ResponsiveUI
do
	local mod = ReplicatedStorage:FindFirstChild("ResponsiveUI")
	if mod and mod:IsA("ModuleScript") then
		local ok, result = pcall(require, mod)
		if ok and typeof(result) == "table" then
			ResponsiveUI = result
		end
	end
end

-- ══════════════════════════════════════════════════════════════════════════
--  НОВОГОДНИЙ АТЛАС И СНЕЖНЫЙ ДЕКОР
--  По умолчанию сразу работают УЖЕ загруженные в Roblox прозрачные атласы
--  проекта (те же, что в UpgradeShop, MutationMachineClient и AuctionClient):
--    • rbxassetid://139636852862759 — сосульки, снег, остролист, колпак, снежинки
--    • rbxassetid://137110586032183 — ледяная кромка, морозные и золотые уголки
--    • rbxassetid://98258179908235  — еловая гирлянда
--
--  Дополнительно подготовлен новый прозрачный лист UpgraderWinterAtlas_1024x576.png
--  (1024×576, вырезан из присланного макета без потери прозрачности и без авто-ресайза
--  Roblox). После загрузки в Asset Manager достаточно вставить его ID сюда —
--  остальной код переключится на новый атлас автоматически.
-- ══════════════════════════════════════════════════════════════════════════
local CUSTOM_WINTER_ATLAS_ID = "116784481688088" -- загруженный UpgraderWinterAtlas_1024x576.png

local function normalizeAssetId(raw)
	local s = string.gsub(tostring(raw or ""), "%s+", "")
	if s == "" then
		return nil
	end
	if string.match(s, "^%d+$") then
		s = "rbxassetid://" .. s
	end
	if string.match(s, "^rbxassetid://%d+$") and s ~= "rbxassetid://0" then
		return s
	end
	return nil
end

local CUSTOM_WINTER_ATLAS = normalizeAssetId(CUSTOM_WINTER_ATLAS_ID)
local SHOP_WINTER_ATLAS = "rbxassetid://139636852862759"    -- 1024×352
local AUCTION_WINTER_ATLAS = "rbxassetid://137110586032183" -- зимние уголки/кромка
local GARLAND_WINTER_ATLAS = "rbxassetid://98258179908235"  -- 512×710 ветки

-- Точные координаты на готовом UpgraderWinterAtlas_1024x576.png (проверены попиксельно)
local CUSTOM_WINTER_RECTS = {
	Header_Banner   = { Offset = { 22, 36 },  Size = { 980, 99 } },
	Snow_Smooth_Top = { Offset = { 26, 163 }, Size = { 250, 32 } },
	Snow_Smooth_Bot = { Offset = { 26, 209 }, Size = { 250, 43 } },
	Icicle_Long_Top = { Offset = { 300, 158 }, Size = { 251, 53 } },
	Icicle_Long_Bot = { Offset = { 300, 213 }, Size = { 251, 41 } },
	Snow_Ledge_Top  = { Offset = { 574, 163 }, Size = { 215, 52 } },
	Snow_Ledge_Bot  = { Offset = { 578, 215 }, Size = { 210, 34 } },
	Frost_Corner_L  = { Offset = { 814, 165 }, Size = { 84, 81 } },
	Frost_Corner_R  = { Offset = { 915, 166 }, Size = { 83, 80 } },
	Snowflake_1     = { Offset = { 817, 292 }, Size = { 55, 62 } },
	Snowflake_2     = { Offset = { 884, 292 }, Size = { 51, 63 } },
	Snowflake_3     = { Offset = { 946, 292 }, Size = { 52, 63 } },
	Pinecone        = { Offset = { 817, 360 }, Size = { 53, 59 } },
	Holly_Berries   = { Offset = { 880, 358 }, Size = { 64, 61 } },
	Ice_Crystal     = { Offset = { 943, 359 }, Size = { 56, 60 } },
	Gift_1          = { Offset = { 817, 428 }, Size = { 54, 54 } },
	Gift_2          = { Offset = { 885, 427 }, Size = { 49, 55 } },
	Close_Ornament  = { Offset = { 554, 473 }, Size = { 63, 80 } },
}

-- Координаты на уже загруженных прозрачных атласах игры
local SHOP_WINTER_RECTS = {
	Icicle_Short  = { Offset = { 4, 4 },   Size = { 160, 74 } },
	Icicle_Long   = { Offset = { 182, 4 }, Size = { 240, 88 } },
	Holly_Garland = { Offset = { 440, 4 }, Size = { 169, 63 } },
	Santa_Hat     = { Offset = { 627, 4 }, Size = { 99, 86 } },
	Holly_Bells   = { Offset = { 744, 4 }, Size = { 110, 65 } },
	Snowflakes    = { Offset = { 95, 110 }, Size = { 116, 80 } },
}

local AUCTION_WINTER_RECTS = {
	headerIce       = { Offset = { 104, 708 }, Size = { 818, 164 } },
	frostCorner     = { Offset = { 548, 432 }, Size = { 252, 230 } },
	goldCornerLeft  = { Offset = { 54, 426 },  Size = { 240, 236 } },
	goldCornerRight = { Offset = { 294, 426 }, Size = { 236, 236 } },
	crystal         = { Offset = { 780, 438 }, Size = { 192, 212 } },
}

local GARLAND_WINTER_RECTS = {
	Top = { Offset = { 0, 0 }, Size = { 407, 107 } },
}

local function makeAtlasImage(parent, imageId, rect, size, position, zIndex, name, alpha, scaleType)
	if not parent or not imageId or not rect then
		return nil
	end
	local img = Instance.new("ImageLabel")
	img.Name = name or "WinterDecor"
	img.Size = size
	img.Position = position
	img.BackgroundTransparency = 1
	img.BorderSizePixel = 0
	img.Image = imageId
	img.ImageRectOffset = Vector2.new(rect.Offset[1], rect.Offset[2])
	img.ImageRectSize = Vector2.new(rect.Size[1], rect.Size[2])
	img.ImageTransparency = alpha or 0
	img.ScaleType = scaleType or Enum.ScaleType.Fit
	img.Active = false
	img.Selectable = false
	img.ZIndex = zIndex or 3
	img.Parent = parent
	return img
end

-- Снежные шапки / сосульки вдоль верхнего края окна или карточки (Active = false)
local function addSnowLedge(parent, width, zIndex, topOffset, cornerOnly, alpha, capHeight)
	topOffset = topOffset or -9
	capHeight = capHeight or (cornerOnly and 18 or 20)
	local imgId = CUSTOM_WINTER_ATLAS or SHOP_WINTER_ATLAS
	local longRect = CUSTOM_WINTER_ATLAS and CUSTOM_WINTER_RECTS.Icicle_Long_Top or SHOP_WINTER_RECTS.Icicle_Long
	local shortRect = CUSTOM_WINTER_ATLAS and CUSTOM_WINTER_RECTS.Snow_Smooth_Top or SHOP_WINTER_RECTS.Icicle_Short

	if cornerOnly then
		local capW = math.min(92, math.max(58, math.floor(width * 0.30)))
		makeAtlasImage(parent, imgId, shortRect, UDim2.fromOffset(capW, capHeight), UDim2.fromOffset(1, topOffset), zIndex, "WinterSnowLeft", alpha or 0.14, Enum.ScaleType.Stretch)
		makeAtlasImage(parent, imgId, shortRect, UDim2.fromOffset(capW, capHeight), UDim2.new(1, -capW - 1, 0, topOffset), zIndex, "WinterSnowRight", alpha or 0.14, Enum.ScaleType.Stretch)
	else
		local count = width >= 760 and 4 or 3
		local segW = math.ceil(width / count)
		for i = 1, count do
			local x = (i - 1) * segW
			makeAtlasImage(parent, imgId, longRect, UDim2.fromOffset(segW + 2, capHeight), UDim2.fromOffset(x, topOffset), zIndex, "WinterSnowSeg_" .. tostring(i), alpha or 0.08, Enum.ScaleType.Stretch)
		end
	end
end

-- Полупрозрачные морозные уголки снизу (под картинками скинов / контентом)
local function addFrostBottomCorners(parent, cornerW, cornerH, zIndex, alpha)
	alpha = alpha or 0.72
	if CUSTOM_WINTER_ATLAS then
		local bl = makeAtlasImage(parent, CUSTOM_WINTER_ATLAS, CUSTOM_WINTER_RECTS.Frost_Corner_L, UDim2.fromOffset(cornerW, cornerH), UDim2.new(0, 0, 1, -cornerH), zIndex, "FrostCornerBL", alpha, Enum.ScaleType.Fit)
		if bl then bl.Rotation = 270 end
		local br = makeAtlasImage(parent, CUSTOM_WINTER_ATLAS, CUSTOM_WINTER_RECTS.Frost_Corner_R, UDim2.fromOffset(cornerW, cornerH), UDim2.new(1, -cornerW, 1, -cornerH), zIndex, "FrostCornerBR", alpha, Enum.ScaleType.Fit)
		if br then br.Rotation = 90 end
	else
		local bl = makeAtlasImage(parent, AUCTION_WINTER_ATLAS, AUCTION_WINTER_RECTS.frostCorner, UDim2.fromOffset(cornerW, cornerH), UDim2.new(0, -4, 1, -cornerH + 4), zIndex, "FrostCornerBL", alpha, Enum.ScaleType.Fit)
		if bl then bl.Rotation = 270 end
		local br = makeAtlasImage(parent, AUCTION_WINTER_ATLAS, AUCTION_WINTER_RECTS.frostCorner, UDim2.fromOffset(cornerW, cornerH), UDim2.new(1, -cornerW + 4, 1, -cornerH + 4), zIndex, "FrostCornerBR", alpha, Enum.ScaleType.Fit)
		if br then br.Rotation = 180 end
	end
end

-- Аккуратные фоновые снежинки (не перекрывают текст и кнопки)
local function addSnowflakeAccents(parent, items, zIndex)
	for idx, entry in ipairs(items) do
		local x, y, w, h, alpha, rot = entry[1], entry[2], entry[3], entry[4], entry[5], entry[6]
		local imgId, rect
		if CUSTOM_WINTER_ATLAS then
			local keys = { "Snowflake_1", "Snowflake_2", "Snowflake_3" }
			imgId = CUSTOM_WINTER_ATLAS
			rect = CUSTOM_WINTER_RECTS[keys[((idx - 1) % #keys) + 1]]
		else
			imgId = SHOP_WINTER_ATLAS
			rect = SHOP_WINTER_RECTS.Snowflakes
		end
		local flake = makeAtlasImage(parent, imgId, rect, UDim2.fromOffset(w, h), UDim2.fromOffset(x, y), zIndex, "WinterSnowflake_" .. tostring(idx), alpha or 0.68, Enum.ScaleType.Fit)
		if flake and rot then
			flake.Rotation = rot
		end
	end
end

-- Тонкий ледяной блик по верхнему краю акцентных кнопок
local function addButtonSheen(btn, transparency)
	local sheen = Instance.new("Frame")
	sheen.Name = "ButtonSheen"
	sheen.Size = UDim2.new(1, -16, 0, 2)
	sheen.Position = UDim2.fromOffset(8, 3)
	sheen.BackgroundColor3 = Color3.fromRGB(205, 240, 255)
	sheen.BackgroundTransparency = transparency or 0.66
	sheen.BorderSizePixel = 0
	sheen.Active = false
	sheen.Selectable = false
	sheen.ZIndex = btn.ZIndex + 1
	sheen.Parent = btn
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, 2)
	c.Parent = sheen
	return sheen
end

-- ══════════════════════════════════════════════════════════════════════════
--  ИКОНКИ СКИНОВ (общий атлас ReplicatedStorage.IconsAtlas)
-- ══════════════════════════════════════════════════════════════════════════
local IconsAtlas
do
	local mod = ReplicatedStorage:FindFirstChild("IconsAtlas")
	if mod and mod:IsA("ModuleScript") then
		local ok, result = pcall(require, mod)
		IconsAtlas = ok and result or nil
	end
end

-- Цвета редкостей — та же палитра, что в CaseClient (RarityColors).
local RARITY_COLORS = {
	["Ширпотреб"] = Color3.fromRGB(120, 138, 165),
	["Армейское"] = Color3.fromRGB(68, 142, 250),
	["Армейское качество"] = Color3.fromRGB(68, 142, 250),
	["Запрещённое"] = Color3.fromRGB(174, 96, 250),
	["Запрещенное"] = Color3.fromRGB(174, 96, 250),
	["Засекреченное"] = Color3.fromRGB(240, 82, 160),
	["Тайное"] = Color3.fromRGB(242, 78, 78),
	["Нож/Перчатки"] = Color3.fromRGB(248, 172, 34),
	["Нож/перчатки"] = Color3.fromRGB(248, 172, 34),
	["Ножи/перчатки"] = Color3.fromRGB(248, 172, 34),
	["Нож"] = Color3.fromRGB(248, 172, 34),
	["Перчатки"] = Color3.fromRGB(248, 172, 34),
	["Легендарное"] = Color3.fromRGB(242, 78, 78),
	["Эпическое"] = Color3.fromRGB(174, 96, 250),
}
local RARITY_FALLBACK = Color3.fromRGB(115, 138, 178)

local WEAR_ORDER = {
	BS = 1,
	WW = 2,
	FT = 3,
	MW = 4,
	FN = 5,
}

local function getItemAccent(item)
	if typeof(item) ~= "table" then
		return RARITY_FALLBACK
	end
	if typeof(item.WearColor) == "Color3" then
		return item.WearColor
	end
	return RARITY_COLORS[item.Rarity] or RARITY_FALLBACK
end

local function getWearRank(skin)
	if typeof(skin) ~= "table" then
		return 99
	end
	local wear = string.upper(tostring(skin.WearShort or skin.WearId or ""))
	if WEAR_ORDER[wear] then
		return WEAR_ORDER[wear]
	end
	return skin.CanUpgrade and 90 or 99
end

-- UTF-8 нижний регистр (латиница + кириллица + украинские буквы) для поиска и сортировки А–Я
local function lowerUtf8(str)
	local s = tostring(str or "")
	local ok, result = pcall(function()
		local chars = {}
		for _, code in utf8.codes(s) do
			if code >= 0x41 and code <= 0x5A then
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

-- ══════════════════════════════════════════════════════════════════════════
--  ПАЛИТРА И СТЕКЛЯННАЯ ПОЛУПРОЗРАЧНОСТЬ
--  Единый аккуратный стиль: светлее и воздушнее глухой черноты, при этом
--  текст, иконки и кнопки остаются контрастными на любом фоне мира.
-- ══════════════════════════════════════════════════════════════════════════
local WIN_W, WIN_H = 880, 568
local PICKER_W, PICKER_H = 820, 600

local GLASS = {
	Backdrop = 0.56,        -- мягкая вуаль за основным окном
	Window = 0.36,          -- полупрозрачный фон основного окна Апгрейдера
	TopBar = 0.32,          -- шапка окон
	Hint = 0.42,            -- плашка подсказки/статуса
	Panel = 0.44,           -- превью-панель сверху
	SlotEmpty = 0.48,       -- пустой слот
	SlotActive = 0.36,      -- занятый или выбранный слот
	Tile = 0.66,            -- лёгкая полупрозрачная подложка превью/иконки (без глухой черноты)
	Input = 0.34,           -- строка поиска
	Chip = 0.36,            -- неактивные чипы/кнопки сортировки
	ChipActive = 0.16,      -- активный чип сортировки / фильтра
	PickerBackdrop = 0.52,  -- мягкое затемнение основного окна под инвентарём
	PickerWindow = 0.30,    -- фон окна инвентаря (чуть плотнее для читаемости)
	PickerList = 0.48,      -- область сетки скинов
	PickerCard = 0.38,      -- карточка подходящего скина
	PickerCardDim = 0.56,   -- карточка недоступного скина (УЖЕ FN)
	Button = 0.14,          -- акцентные кнопки действий
}

local COL = {
	backdrop = Color3.fromRGB(10, 16, 28),
	win = Color3.fromRGB(30, 44, 70),
	winTop = Color3.fromRGB(48, 70, 106),
	winBottom = Color3.fromRGB(24, 36, 58),
	topA = Color3.fromRGB(52, 76, 116),
	topB = Color3.fromRGB(32, 48, 78),
	panel = Color3.fromRGB(38, 56, 86),
	panelTop = Color3.fromRGB(56, 80, 118),
	panelDeep = Color3.fromRGB(30, 44, 70),
	card = Color3.fromRGB(42, 62, 96),
	cardTop = Color3.fromRGB(62, 88, 130),
	cardDeep = Color3.fromRGB(32, 46, 74),
	cardSelected = Color3.fromRGB(50, 78, 122),
	cardSelectedTop = Color3.fromRGB(68, 104, 158),
	tile = Color3.fromRGB(58, 84, 124),
	tileTop = Color3.fromRGB(82, 118, 168),
	tileBottom = Color3.fromRGB(46, 68, 102),
	input = Color3.fromRGB(28, 42, 68),
	text = Color3.fromRGB(246, 250, 255),
	muted = Color3.fromRGB(182, 200, 230),
	dim = Color3.fromRGB(140, 158, 192),
	gold = Color3.fromRGB(252, 204, 78),
	cyan = Color3.fromRGB(115, 226, 255),
	green = Color3.fromRGB(68, 220, 134),
	blue = Color3.fromRGB(98, 188, 255),
	red = Color3.fromRGB(220, 68, 76),
	stroke = Color3.fromRGB(114, 144, 196),
	strokeBright = Color3.fromRGB(156, 204, 248),
	textStroke = Color3.fromRGB(10, 16, 28),
}

local function addCorner(obj, radius)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = obj
	return c
end

local function addStroke(obj, color, thickness, transparency)
	local s = Instance.new("UIStroke")
	s.Color = color
	s.Thickness = thickness or 1.2
	s.Transparency = transparency or 0
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = obj
	return s
end

local function addGradient(obj, top, bottom, rotation)
	local g = Instance.new("UIGradient")
	g.Color = ColorSequence.new(top, bottom)
	g.Rotation = rotation or 90
	g.Parent = obj
	return g
end

local function makeLabel(parent, name, size, position, textSize, color, bold)
	local lbl = Instance.new("TextLabel")
	lbl.Name = name
	lbl.Size = size
	lbl.Position = position
	lbl.BackgroundTransparency = 1
	lbl.BorderSizePixel = 0
	lbl.Font = bold and Enum.Font.GothamBlack or Enum.Font.GothamBold
	lbl.TextSize = textSize
	lbl.TextColor3 = color
	lbl.TextStrokeColor3 = COL.textStroke
	lbl.TextStrokeTransparency = bold and 0.65 or 0.78
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.TextYAlignment = Enum.TextYAlignment.Center
	lbl.Text = ""
	lbl.Parent = parent
	return lbl
end

local function formatMoney(value)
	local s = tostring(math.floor(tonumber(value) or 0))
	local formatted = s:reverse():gsub("(%d%d%d)", "%1 "):reverse():gsub("^ ", "")
	return formatted
end

local function fmtTime(sec)
	sec = math.max(0, math.ceil(sec))
	local h = math.floor(sec / 3600)
	local m = math.floor((sec % 3600) / 60)
	local s = sec % 60
	return string.format("%02d:%02d:%02d", h, m, s)
end

local function attachCloseHover(btn, stroke)
	btn.MouseEnter:Connect(function()
		TweenService:Create(btn, TweenInfo.new(0.12), {
			BackgroundColor3 = Color3.fromRGB(242, 90, 96),
			BackgroundTransparency = 0,
		}):Play()
		if stroke then
			TweenService:Create(stroke, TweenInfo.new(0.12), { Transparency = 0.02 }):Play()
		end
	end)
	btn.MouseLeave:Connect(function()
		TweenService:Create(btn, TweenInfo.new(0.15), {
			BackgroundColor3 = COL.red,
			BackgroundTransparency = 0.06,
		}):Play()
		if stroke then
			TweenService:Create(stroke, TweenInfo.new(0.15), { Transparency = 0.16 }):Play()
		end
	end)
end

-- Рисует ровный крестик «✕» двумя скруглёнными полосками под ±45°:
-- не зависит от наличия символа U+2715 в шрифте клиента и всегда идеально
-- отцентрирован по вертикали и горизонтали на любом устройстве.
local function addCrossIcon(parentBtn, length, thickness, color, zIndex)
	if parentBtn:IsA("TextButton") then
		parentBtn.Text = ""
	end
	local iconColor = color or Color3.fromRGB(255, 255, 255)
	local baseZ = zIndex or (parentBtn.ZIndex + 1)

	local function makeBar(name, angle)
		local bar = Instance.new("Frame")
		bar.Name = name
		bar.AnchorPoint = Vector2.new(0.5, 0.5)
		bar.Position = UDim2.fromScale(0.5, 0.5)
		bar.Size = UDim2.fromOffset(length, thickness)
		bar.Rotation = angle
		bar.BackgroundColor3 = iconColor
		bar.BackgroundTransparency = 0
		bar.BorderSizePixel = 0
		bar.Active = false
		bar.Selectable = false
		bar.ZIndex = baseZ
		bar.Parent = parentBtn
		addCorner(bar, math.max(1, math.ceil(thickness / 2)))
		return bar
	end

	makeBar("CrossBarA", 45)
	makeBar("CrossBarB", -45)
end

-- ══════════════════════════════════════════════════════════════════════════
--  ПОИСК КАРТИНКИ СКИНА (атлас -> то же оружие из CasesData -> глиф оружия)
-- ══════════════════════════════════════════════════════════════════════════
local weaponSprites = {}
local weaponSpritesBuilt = false

local function rememberSprite(image)
	return {
		Image = image.Image,
		ImageRectOffset = image.ImageRectOffset,
		ImageRectSize = image.ImageRectSize,
	}
end

local function applyStoredSprite(image, sprite)
	if not (image and sprite and sprite.Image and sprite.Image ~= "") then
		return false
	end
	image.Image = sprite.Image
	image.ImageRectOffset = sprite.ImageRectOffset
	image.ImageRectSize = sprite.ImageRectSize
	image.ScaleType = Enum.ScaleType.Fit
	return true
end

local function weaponBaseName(name)
	local base = string.match(tostring(name or ""), "^%s*([^|]+)")
	if not base then
		return nil
	end
	base = string.gsub(base, "^%s+", "")
	base = string.gsub(base, "%s+$", "")
	if base == "" then
		return nil
	end
	return base
end

local function weaponGlyph(name)
	local n = lowerUtf8(name)
	if string.find(n, "нож", 1, true) or string.find(n, "knife", 1, true) or string.find(n, "karambit", 1, true)
		or string.find(n, "карамбит", 1, true) or string.find(n, "керамбит", 1, true) or string.find(n, "bayonet", 1, true) or string.find(n, "daggers", 1, true) or string.find(n, "talon", 1, true) then
		return "🗡"
	end
	if string.find(n, "перчат", 1, true) or string.find(n, "glove", 1, true) or string.find(n, "wraps", 1, true) then
		return "🧤"
	end
	if string.find(n, "awp", 1, true) or string.find(n, "awx", 1, true) or string.find(n, "ssg", 1, true) or string.find(n, "sniper", 1, true) then
		return "🎯"
	end
	return "🔫"
end

local function buildWeaponSprites()
	if weaponSpritesBuilt or not IconsAtlas then
		return
	end
	weaponSpritesBuilt = true

	local casesModule = ReplicatedStorage:FindFirstChild("CasesData")
	if not (casesModule and casesModule:IsA("ModuleScript")) then
		return
	end
	local okCases, CasesData = pcall(require, casesModule)
	if not (okCases and typeof(CasesData) == "table" and typeof(CasesData.Cases) == "table") then
		return
	end

	local probe = Instance.new("ImageLabel")
	for _, caseEntry in ipairs(CasesData.Cases) do
		local caseId = caseEntry.Id
		for _, item in ipairs(caseEntry.Items or {}) do
			local base = weaponBaseName(item.Name)
			if base and caseId and not weaponSprites[base] then
				local okApply, applied = pcall(function()
					return IconsAtlas.ApplySkin(probe, item.Name, caseId)
				end)
				if okApply and applied and probe.Image ~= "" then
					weaponSprites[base] = rememberSprite(probe)
				end
			end
		end
	end
	probe:Destroy()
end

local function applySkinIcon(image, item)
	if not image or typeof(item) ~= "table" then
		return false
	end

	image:SetAttribute("NoAutoIcon", true)
	local name = tostring(item.Name or "")
	local caseId = item.CaseId

	if IconsAtlas and name ~= "" and name ~= "nil" then
		-- Назначаем строго спрайт самого скина оружия (без отката к ApplyAny / иконке кейса).
		local ok, applied = pcall(function()
			return IconsAtlas.ApplySkin(image, name, caseId)
		end)
		if ok and applied then
			return true
		end
		local okByName, appliedByName = pcall(function()
			return IconsAtlas.ApplySkin(image, name)
		end)
		if okByName and appliedByName then
			return true
		end
	end

	buildWeaponSprites()
	local base = weaponBaseName(name)
	if base then
		local sprite = weaponSprites[base]
		if not sprite then
			for key, value in pairs(weaponSprites) do
				if string.find(base, key, 1, true) == 1 or string.find(key, base, 1, true) == 1 then
					sprite = value
					break
				end
			end
		end
		if applyStoredSprite(image, sprite) then
			return true
		end
	end

	image.Image = ""
	return false
end

-- Полупрозрачная плитка с иконкой скина и цветной обводкой редкости
local function makeSkinIconTile(parent, size, position, item, accent, zIndex)
	local baseZ = zIndex or 4
	local tile = Instance.new("Frame")
	tile.Name = "SkinIconTile"
	tile.Size = size
	tile.Position = position
	tile.BackgroundColor3 = COL.tile
	tile.BackgroundTransparency = GLASS.Tile
	tile.BorderSizePixel = 0
	tile.ZIndex = baseZ
	tile.ClipsDescendants = true
	tile:SetAttribute("NoAutoIcon", true)
	tile.Parent = parent

	local tileH = size.Y.Offset or 40
	local tileW = size.X.Offset or tileH
	local minSide = math.min(tileW, tileH)
	local imgPad = minSide >= 96 and 3 or 4

	addCorner(tile, math.clamp(math.floor(minSide * 0.14), 8, 14))
	addStroke(tile, accent or getItemAccent(item), 1.3, 0.28)
	addGradient(tile, COL.tileTop, COL.tileBottom)

	local image = Instance.new("ImageLabel")
	image.Name = "SkinIcon"
	image.Size = UDim2.new(1, -(imgPad * 2), 1, -(imgPad * 2))
	image.Position = UDim2.fromOffset(imgPad, imgPad)
	image.BackgroundTransparency = 1
	image.BorderSizePixel = 0
	image.ScaleType = Enum.ScaleType.Fit
	image.ZIndex = baseZ + 1
	image:SetAttribute("NoAutoIcon", true)
	image.Parent = tile

	if not applySkinIcon(image, item) then
		image.Visible = false
		local glyph = Instance.new("TextLabel")
		glyph.Name = "SkinIconGlyph"
		glyph.Size = UDim2.fromScale(1, 1)
		glyph.BackgroundTransparency = 1
		glyph.Font = Enum.Font.GothamBlack
		glyph.TextScaled = false
		glyph.TextSize = math.clamp(math.floor(minSide * 0.46), 16, 56)
		glyph.TextColor3 = accent or getItemAccent(item)
		glyph.TextTransparency = 0.06
		glyph.Text = weaponGlyph(item and item.Name)
		glyph.ZIndex = baseZ + 1
		glyph.Parent = tile
	end

	return tile
end

-- ══════════════════════════════════════════════════════════════════════════
--  SCREEN GUI И АДАПТАЦИЯ МАСШТАБА
-- ══════════════════════════════════════════════════════════════════════════
local gui = Instance.new("ScreenGui")
gui.Name = "UpgraderFactoryGui"
gui.ResetOnSpawn = false
gui.DisplayOrder = 60
gui.IgnoreGuiInset = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui:SetAttribute("NoAutoIcon", true)
gui.Parent = playerGui

if ResponsiveUI and typeof(ResponsiveUI.ApplySafeArea) == "function" then
	pcall(ResponsiveUI.ApplySafeArea, gui)
end

-- ── затемнение основного окна (лёгкая полупрозрачная вуаль) ───────────────
local bg = Instance.new("Frame")
bg.Name = "UpgraderBackdrop"
bg.Size = UDim2.fromScale(1, 1)
bg.BackgroundColor3 = COL.backdrop
bg.BackgroundTransparency = GLASS.Backdrop
bg.BorderSizePixel = 0
bg.Active = true
bg.Visible = false
bg.ZIndex = 1
bg.Parent = gui

-- ══════════════════════════════════════════════════════════════════════════
--  ОСНОВНОЕ ОКНО «АПГРЕЙДЕР» (880×568 — компактное, крупные превью скинов)
--    0–54    шапка (название + баланс + [✕])
--    62–90   строка подсказки / ответа сервера
--    98–274  крупное превью выбранного скина (витрина 238×142)
--    284–308 заголовок слотов
--    314–550 3 крупных слота (#1–#3) с витриной скина 249×108 и большими кнопками
-- ══════════════════════════════════════════════════════════════════════════
local win = Instance.new("Frame")
win.Name = "UpgraderWindow"
win.AnchorPoint = Vector2.new(0.5, 0.5)
win.Position = CUSTOM_WINTER_ATLAS and UDim2.new(0.5, 0, 0.5, 22) or UDim2.fromScale(0.5, 0.5)
win.Size = UDim2.fromOffset(WIN_W, WIN_H)
win.BackgroundColor3 = COL.win
win.BackgroundTransparency = GLASS.Window
win.BorderSizePixel = 0
win.Active = true
win.ZIndex = 2
-- Защита от перезаписи полупрозрачности модулем UIThemeApplier (он ставит Transparency = 0.04)
win:SetAttribute("UIThemeStyled", true)
win.Parent = bg
addCorner(win, 18)
addStroke(win, COL.strokeBright, 1.8, 0.22)
addGradient(win, COL.winTop, COL.winBottom)

-- Чистый фоновый зимний акцент только по внешним нижним углам окна (без мелких снежинок и шишек у текста)
addFrostBottomCorners(win, 92, 84, 3, 0.78)
if not CUSTOM_WINTER_ATLAS then
	makeAtlasImage(win, AUCTION_WINTER_ATLAS, AUCTION_WINTER_RECTS.goldCornerLeft, UDim2.fromOffset(52, 50), UDim2.fromOffset(0, 0), 3, "WinGoldCornerTL", 0.52, Enum.ScaleType.Fit)
	makeAtlasImage(win, AUCTION_WINTER_ATLAS, AUCTION_WINTER_RECTS.goldCornerRight, UDim2.fromOffset(52, 50), UDim2.new(1, -52, 0, 0), 3, "WinGoldCornerTR", 0.52, Enum.ScaleType.Fit)
end

local winScale = Instance.new("UIScale")
winScale.Name = "WindowScale"
winScale.Scale = 1
winScale.Parent = win

-- ── шапка основного окна ───────────────────────────────────────────────────
local topBar = Instance.new("Frame")
topBar.Name = "TopBar"
topBar.Size = UDim2.new(1, 0, 0, 56)
topBar.BackgroundColor3 = COL.topA
topBar.BackgroundTransparency = GLASS.TopBar
topBar.BorderSizePixel = 0
topBar.ZIndex = 4
topBar:SetAttribute("UIThemeStyled", true)
topBar.Parent = win
addCorner(topBar, 18)
addGradient(topBar, COL.topA, COL.topB)

-- Новогодняя гирлянда вынесена короной строго НАД строкой заголовка (y = -56..+8),
-- поэтому текст «АПГРЕЙДЕР • 30% • 4Ч», баланс и кнопка закрытия полностью открыты
if CUSTOM_WINTER_ATLAS then
	makeAtlasImage(topBar, CUSTOM_WINTER_ATLAS, CUSTOM_WINTER_RECTS.Header_Banner, UDim2.new(1, 10, 0, 64), UDim2.fromOffset(-5, -56), 6, "HeaderBannerDecor", 0.02, Enum.ScaleType.Stretch)
else
	makeAtlasImage(topBar, AUCTION_WINTER_ATLAS, AUCTION_WINTER_RECTS.headerIce, UDim2.new(1, -12, 0, 24), UDim2.fromOffset(6, -4), 4, "HeaderIceTrim", 0.56, Enum.ScaleType.Stretch)
	makeAtlasImage(topBar, GARLAND_WINTER_ATLAS, GARLAND_WINTER_RECTS.Top, UDim2.fromOffset(220, 52), UDim2.fromOffset(396, -18), 5, "HeaderGarlandBranch", 0.16, Enum.ScaleType.Fit)
	makeAtlasImage(topBar, SHOP_WINTER_ATLAS, SHOP_WINTER_RECTS.Holly_Bells, UDim2.fromOffset(74, 44), UDim2.fromOffset(470, -16), 6, "HeaderHollyBells", 0.06, Enum.ScaleType.Fit)
	local hat = makeAtlasImage(topBar, SHOP_WINTER_ATLAS, SHOP_WINTER_RECTS.Santa_Hat, UDim2.fromOffset(48, 42), UDim2.fromOffset(-18, -20), 11, "HeaderSantaHat", 0.04, Enum.ScaleType.Fit)
	if hat then hat.Rotation = -12 end
	addSnowLedge(topBar, WIN_W, 6, -11, false, 0.08, 20)
end

local topLine = Instance.new("Frame")
topLine.Name = "HeaderLine"
topLine.Size = UDim2.new(1, -36, 0, 2)
topLine.Position = UDim2.new(0, 18, 1, -2)
topLine.BackgroundColor3 = COL.cyan
topLine.BackgroundTransparency = 0.45
topLine.BorderSizePixel = 0
topLine.ZIndex = 7
topLine.Parent = topBar
addGradient(topLine, COL.gold, COL.cyan, 0)

local header = Instance.new("TextLabel")
header.Name = "Title"
header.BackgroundTransparency = 1
header.Font = Enum.Font.GothamBlack
header.TextColor3 = COL.gold
header.TextStrokeColor3 = COL.textStroke
header.Text = "⚙️ АПГРЕЙДЕР • 30% • 4Ч"
header.ZIndex = 9
if CUSTOM_WINTER_ATLAS then
	header.AnchorPoint = Vector2.new(0, 0.5)
	header.Size = UDim2.new(1, -292, 0, 36)
	header.Position = UDim2.fromOffset(22, 31)
	header.TextSize = 18
	header.TextXAlignment = Enum.TextXAlignment.Left
	header.TextStrokeTransparency = 0.36
else
	header.Size = UDim2.new(1, -292, 1, 0)
	header.Position = UDim2.fromOffset(32, 0)
	header.TextSize = 19
	header.TextXAlignment = Enum.TextXAlignment.Left
	header.TextStrokeTransparency = 0.50
end
header.Parent = topBar

local balanceBadge = Instance.new("TextLabel")
balanceBadge.Name = "BalanceBadge"
balanceBadge.AnchorPoint = Vector2.new(1, 0.5)
balanceBadge.Size = UDim2.fromOffset(CUSTOM_WINTER_ATLAS and 168 or 178, 32)
balanceBadge.Position = UDim2.new(1, CUSTOM_WINTER_ATLAS and -62 or -64, 0, CUSTOM_WINTER_ATLAS and 31 or 28)
balanceBadge.BackgroundColor3 = COL.panel
balanceBadge.BackgroundTransparency = GLASS.Chip
balanceBadge.BorderSizePixel = 0
balanceBadge.Font = Enum.Font.GothamBlack
balanceBadge.TextSize = 13
balanceBadge.TextColor3 = COL.green
balanceBadge.TextStrokeColor3 = COL.textStroke
balanceBadge.TextStrokeTransparency = 0.65
balanceBadge.TextTruncate = Enum.TextTruncate.AtEnd
balanceBadge.Text = "💰 $0"
balanceBadge.ZIndex = 10
balanceBadge.Parent = topBar
addCorner(balanceBadge, 10)
addStroke(balanceBadge, COL.green, 1.2, 0.45)

local closeBtn = Instance.new("TextButton")
closeBtn.Name = "CloseButton"
closeBtn.AnchorPoint = Vector2.new(1, 0.5)
closeBtn.Size = UDim2.fromOffset(36, 36)
closeBtn.Position = UDim2.new(1, -14, 0, CUSTOM_WINTER_ATLAS and 31 or 28)
closeBtn.BackgroundColor3 = COL.red
closeBtn.BackgroundTransparency = 0.06
closeBtn.BorderSizePixel = 0
closeBtn.Active = true
closeBtn.AutoButtonColor = false
closeBtn.Text = ""
closeBtn.ZIndex = 12
closeBtn.Parent = topBar
addCorner(closeBtn, 10)
local closeBtnStroke = addStroke(closeBtn, Color3.fromRGB(255, 160, 166), 1.3, 0.16)
addCrossIcon(closeBtn, 18, 3, Color3.fromRGB(255, 255, 255), 13)
attachCloseHover(closeBtn, closeBtnStroke)

-- ── подсказка / статус сервера ─────────────────────────────────────────────
local infoLbl = Instance.new("TextLabel")
infoLbl.Name = "Hint"
infoLbl.Size = UDim2.new(1, -36, 0, 28)
infoLbl.Position = UDim2.fromOffset(18, 62)
infoLbl.BackgroundColor3 = COL.panel
infoLbl.BackgroundTransparency = GLASS.Hint
infoLbl.BorderSizePixel = 0
infoLbl.Font = Enum.Font.GothamBold
infoLbl.TextSize = 12
infoLbl.TextXAlignment = Enum.TextXAlignment.Left
infoLbl.TextTruncate = Enum.TextTruncate.AtEnd
infoLbl.TextColor3 = COL.cyan
infoLbl.TextStrokeColor3 = COL.textStroke
infoLbl.TextStrokeTransparency = 0.72
infoLbl.Text = "Нажми на любой свободный слот ниже, чтобы выбрать скин из инвентаря."
infoLbl.ZIndex = 4
infoLbl.Parent = win
addCorner(infoLbl, 9)
addStroke(infoLbl, COL.cyan, 1.1, 0.55)
do
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 12)
	pad.PaddingRight = UDim.new(0, 12)
	pad.Parent = infoLbl
end

-- ── БОЛЬШОЕ ПРЕВЬЮ ВЫБРАННОГО СКИНА ───────────────────────────────────────
local confirmBox = Instance.new("Frame")
confirmBox.Name = "PreviewCard"
confirmBox.Size = UDim2.new(1, -36, 0, 176)
confirmBox.Position = UDim2.fromOffset(18, 98)
confirmBox.BackgroundColor3 = COL.panel
confirmBox.BackgroundTransparency = GLASS.Panel
confirmBox.BorderSizePixel = 0
confirmBox.ZIndex = 3
confirmBox.Parent = win
addCorner(confirmBox, 14)
addGradient(confirmBox, COL.panelTop, COL.panelDeep)
local confirmStroke = addStroke(confirmBox, COL.stroke, 1.4, 0.4)
-- Компактные снежные карнизы по углам верхнего блока превью (центр чистый)
addSnowLedge(confirmBox, WIN_W - 36, 7, -7, true, 0.14, 16)

local previewGlow = Instance.new("Frame")
previewGlow.Name = "PreviewGlow"
previewGlow.Size = UDim2.fromOffset(252, 156)
previewGlow.Position = UDim2.fromOffset(10, 10)
previewGlow.BackgroundColor3 = RARITY_FALLBACK
previewGlow.BackgroundTransparency = 0.80
previewGlow.BorderSizePixel = 0
previewGlow.Visible = false
previewGlow.ZIndex = 4
previewGlow.Parent = confirmBox
addCorner(previewGlow, 18)

local previewTile = Instance.new("Frame")
previewTile.Name = "PreviewTile"
previewTile.Size = UDim2.fromOffset(238, 142)
previewTile.Position = UDim2.fromOffset(17, 17)
previewTile.BackgroundColor3 = COL.tile
previewTile.BackgroundTransparency = GLASS.Tile
previewTile.BorderSizePixel = 0
previewTile.ClipsDescendants = true
previewTile.Visible = false
previewTile.ZIndex = 5
previewTile:SetAttribute("NoAutoIcon", true)
previewTile.Parent = confirmBox
addCorner(previewTile, 14)
local previewStroke = addStroke(previewTile, RARITY_FALLBACK, 1.6, 0.24)
addGradient(previewTile, COL.tileTop, COL.tileBottom)

local previewImage = Instance.new("ImageLabel")
previewImage.Name = "PreviewImage"
previewImage.Size = UDim2.new(1, -8, 1, -8)
previewImage.Position = UDim2.fromOffset(4, 4)
previewImage.BackgroundTransparency = 1
previewImage.BorderSizePixel = 0
previewImage.ScaleType = Enum.ScaleType.Fit
previewImage.ZIndex = 6
previewImage:SetAttribute("NoAutoIcon", true)
previewImage.Parent = previewTile

local previewGlyph = Instance.new("TextLabel")
previewGlyph.Name = "PreviewGlyph"
previewGlyph.Size = UDim2.new(1, 0, 1, -24)
previewGlyph.Position = UDim2.fromOffset(0, 4)
previewGlyph.BackgroundTransparency = 1
previewGlyph.Font = Enum.Font.GothamBlack
previewGlyph.TextSize = 62
previewGlyph.TextTransparency = 0.06
previewGlyph.Text = ""
previewGlyph.Visible = false
previewGlyph.ZIndex = 6
previewGlyph.Parent = previewTile

local previewGlyphName = Instance.new("TextLabel")
previewGlyphName.Name = "PreviewGlyphName"
previewGlyphName.Size = UDim2.new(1, -12, 0, 18)
previewGlyphName.Position = UDim2.new(0, 6, 1, -22)
previewGlyphName.BackgroundTransparency = 1
previewGlyphName.Font = Enum.Font.GothamBold
previewGlyphName.TextSize = 11
previewGlyphName.TextColor3 = COL.muted
previewGlyphName.TextTruncate = Enum.TextTruncate.AtEnd
previewGlyphName.Text = ""
previewGlyphName.Visible = false
previewGlyphName.ZIndex = 7
previewGlyphName.Parent = previewTile

local cfTitle = makeLabel(confirmBox, "PreviewName", UDim2.new(1, -460, 0, 26), UDim2.fromOffset(274, 22), 18, COL.text, true)
cfTitle.TextTruncate = Enum.TextTruncate.AtEnd
cfTitle.Visible = false
cfTitle.ZIndex = 5

local cfSlotBadge = Instance.new("TextLabel")
cfSlotBadge.Name = "PreviewSlotBadge"
cfSlotBadge.Size = UDim2.fromOffset(96, 22)
cfSlotBadge.Position = UDim2.fromOffset(274, 54)
cfSlotBadge.BackgroundColor3 = Color3.fromRGB(48, 108, 184)
cfSlotBadge.BackgroundTransparency = GLASS.ChipActive
cfSlotBadge.BorderSizePixel = 0
cfSlotBadge.Font = Enum.Font.GothamBlack
cfSlotBadge.TextSize = 11
cfSlotBadge.TextColor3 = COL.text
cfSlotBadge.Text = "→ СЛОТ #1"
cfSlotBadge.Visible = false
cfSlotBadge.ZIndex = 5
cfSlotBadge.Parent = confirmBox
addCorner(cfSlotBadge, 6)
addStroke(cfSlotBadge, COL.cyan, 1.1, 0.35)

local cfWear = makeLabel(confirmBox, "PreviewWear", UDim2.new(1, -564, 0, 22), UDim2.fromOffset(378, 54), 13, COL.cyan, false)
cfWear.TextTruncate = Enum.TextTruncate.AtEnd
cfWear.Visible = false
cfWear.ZIndex = 5

local cfDetails = makeLabel(confirmBox, "PreviewDetails", UDim2.new(1, -460, 0, 62), UDim2.fromOffset(274, 88), 14, Color3.fromRGB(255, 218, 108), false)
cfDetails.TextYAlignment = Enum.TextYAlignment.Top
cfDetails.TextWrapped = true
cfDetails.Visible = false
cfDetails.ZIndex = 5

local confirmBtn = Instance.new("TextButton")
confirmBtn.Name = "ConfirmUpgrade"
confirmBtn.Size = UDim2.fromOffset(156, 44)
confirmBtn.Position = UDim2.new(1, -172, 0, 26)
confirmBtn.BackgroundColor3 = Color3.fromRGB(42, 186, 102)
confirmBtn.BackgroundTransparency = GLASS.Button
confirmBtn.BorderSizePixel = 0
confirmBtn.AutoButtonColor = false
confirmBtn.Font = Enum.Font.GothamBlack
confirmBtn.TextSize = 12
confirmBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
confirmBtn.TextStrokeColor3 = COL.textStroke
confirmBtn.TextStrokeTransparency = 0.65
confirmBtn.Text = "ПОДТВЕРДИТЬ"
confirmBtn.Visible = false
confirmBtn.ZIndex = 6
confirmBtn.Parent = confirmBox
addCorner(confirmBtn, 10)
addStroke(confirmBtn, Color3.fromRGB(122, 244, 172), 1.3, 0.2)
addGradient(confirmBtn, Color3.fromRGB(58, 212, 120), Color3.fromRGB(30, 148, 78))
addButtonSheen(confirmBtn, 0.62)

local changeSkinBtn = Instance.new("TextButton")
changeSkinBtn.Name = "ChangeSkinButton"
changeSkinBtn.Size = UDim2.fromOffset(156, 34)
changeSkinBtn.Position = UDim2.new(1, -172, 0, 78)
changeSkinBtn.BackgroundColor3 = Color3.fromRGB(52, 92, 148)
changeSkinBtn.BackgroundTransparency = GLASS.Chip
changeSkinBtn.BorderSizePixel = 0
changeSkinBtn.AutoButtonColor = false
changeSkinBtn.Font = Enum.Font.GothamBold
changeSkinBtn.TextSize = 11
changeSkinBtn.TextColor3 = COL.text
changeSkinBtn.Text = "ДРУГОЙ СКИН"
changeSkinBtn.Visible = false
changeSkinBtn.ZIndex = 6
changeSkinBtn.Parent = confirmBox
addCorner(changeSkinBtn, 9)
addStroke(changeSkinBtn, COL.blue, 1.1, 0.35)

local cancelSelectBtn = Instance.new("TextButton")
cancelSelectBtn.Name = "CancelSelection"
cancelSelectBtn.Size = UDim2.fromOffset(156, 32)
cancelSelectBtn.Position = UDim2.new(1, -172, 0, 120)
cancelSelectBtn.BackgroundColor3 = Color3.fromRGB(62, 74, 102)
cancelSelectBtn.BackgroundTransparency = GLASS.Chip
cancelSelectBtn.BorderSizePixel = 0
cancelSelectBtn.AutoButtonColor = false
cancelSelectBtn.Font = Enum.Font.GothamBold
cancelSelectBtn.TextSize = 11
cancelSelectBtn.TextColor3 = COL.muted
cancelSelectBtn.Text = "ОТМЕНА"
cancelSelectBtn.Visible = false
cancelSelectBtn.ZIndex = 6
cancelSelectBtn.Parent = confirmBox
addCorner(cancelSelectBtn, 9)
addStroke(cancelSelectBtn, COL.stroke, 1.1, 0.45)

-- Состояние «скин не выбран»
local previewPlaceholder = Instance.new("Frame")
previewPlaceholder.Name = "PreviewPlaceholder"
previewPlaceholder.Size = UDim2.fromScale(1, 1)
previewPlaceholder.BackgroundTransparency = 1
previewPlaceholder.Visible = true
previewPlaceholder.ZIndex = 4
previewPlaceholder.Parent = confirmBox

local placeholderGlyph = Instance.new("TextLabel")
placeholderGlyph.Size = UDim2.fromOffset(238, 142)
placeholderGlyph.Position = UDim2.fromOffset(17, 17)
placeholderGlyph.BackgroundColor3 = COL.tile
placeholderGlyph.BackgroundTransparency = GLASS.Tile
placeholderGlyph.BorderSizePixel = 0
placeholderGlyph.Font = Enum.Font.GothamBlack
placeholderGlyph.TextSize = 52
placeholderGlyph.TextColor3 = COL.cyan
placeholderGlyph.TextTransparency = 0.25
placeholderGlyph.Text = "🎯"
placeholderGlyph.ClipsDescendants = true
placeholderGlyph.ZIndex = 5
placeholderGlyph.Parent = previewPlaceholder
addCorner(placeholderGlyph, 14)
addStroke(placeholderGlyph, COL.cyan, 1.2, 0.44)
addGradient(placeholderGlyph, COL.tileTop, COL.tileBottom)

local placeholderTitle = makeLabel(previewPlaceholder, "PlaceholderTitle", UDim2.new(1, -296, 0, 28), UDim2.fromOffset(274, 48), 18, COL.text, true)
placeholderTitle.Text = "Скин не выбран"
placeholderTitle.ZIndex = 5

local placeholderText = makeLabel(previewPlaceholder, "PlaceholderText", UDim2.new(1, -296, 0, 56), UDim2.fromOffset(274, 82), 13, COL.muted, false)
placeholderText.TextYAlignment = Enum.TextYAlignment.Top
placeholderText.TextWrapped = true
placeholderText.Text = "Нажми «+ ДОБАВИТЬ В СЛОТ #1 / #2 / #3» ниже — откроется окно инвентаря с поиском и сортировкой скинов."
placeholderText.ZIndex = 5

-- ── ЗАГОЛОВОК СЛОТОВ ───────────────────────────────────────────────────────
local slotsHeader = Instance.new("Frame")
slotsHeader.Name = "SlotsHeader"
slotsHeader.Size = UDim2.new(1, -36, 0, 24)
slotsHeader.Position = UDim2.fromOffset(18, 284)
slotsHeader.BackgroundTransparency = 1
slotsHeader.ZIndex = 3
slotsHeader.Parent = win

local slotsLbl = makeLabel(slotsHeader, "SlotsTitle", UDim2.new(1, 0, 1, 0), UDim2.fromOffset(0, 0), 12, COL.gold, true)
slotsLbl.Text = "СЛОТЫ АПГРЕЙДЕРА (0 / 3)"
slotsLbl.ZIndex = 4

-- ── СЛОТЫ #1–#3 (крупные карточки с широкими превью скинов) ────────────────
local slotsRow = Instance.new("Frame")
slotsRow.Name = "SlotsRow"
slotsRow.Size = UDim2.new(1, -36, 0, 236)
slotsRow.Position = UDim2.fromOffset(18, 314)
slotsRow.BackgroundTransparency = 1
slotsRow.ZIndex = 3
slotsRow.Parent = win

-- ══════════════════════════════════════════════════════════════════════════
--  ОТДЕЛЬНОЕ ПОЛУПРОЗРАЧНОЕ ОКНО ИНВЕНТАРЯ (820×600, крупные превью скинов)
--    0–54    шапка (заголовок + целевой слот + кнопка [✕])
--    62–100  поиск по названию скина (живая фильтрация) + счётчик
--    108–142 сортировка (ЦЕНА ↓ / ЦЕНА ↑ / А–Я / ИЗНОС BS→FN) + «ТОЛЬКО ПОДХОДЯЩИЕ»
--    150–556 сетка карточек скинов (3 колонки, карточки 244×240, иконка 224×126)
--    564–588 строка подсказки
-- ══════════════════════════════════════════════════════════════════════════
local pickerBackdrop = Instance.new("TextButton")
pickerBackdrop.Name = "InventoryBackdrop"
pickerBackdrop.Size = UDim2.fromScale(1, 1)
pickerBackdrop.BackgroundColor3 = COL.backdrop
pickerBackdrop.BackgroundTransparency = GLASS.PickerBackdrop
pickerBackdrop.BorderSizePixel = 0
pickerBackdrop.AutoButtonColor = false
pickerBackdrop.Text = ""
pickerBackdrop.Active = true
pickerBackdrop.Visible = false
pickerBackdrop.ZIndex = 20
pickerBackdrop.Parent = bg

local pickerWin = Instance.new("Frame")
pickerWin.Name = "InventoryPicker"
pickerWin.AnchorPoint = Vector2.new(0.5, 0.5)
pickerWin.Position = CUSTOM_WINTER_ATLAS and UDim2.new(0.5, 0, 0.5, 22) or UDim2.fromScale(0.5, 0.5)
pickerWin.Size = UDim2.fromOffset(PICKER_W, PICKER_H)
pickerWin.BackgroundColor3 = COL.win
pickerWin.BackgroundTransparency = GLASS.PickerWindow
pickerWin.BorderSizePixel = 0
pickerWin.Active = true
pickerWin.Visible = false
pickerWin.ZIndex = 21
pickerWin:SetAttribute("UIThemeStyled", true)
pickerWin.Parent = bg
addCorner(pickerWin, 18)
addStroke(pickerWin, COL.cyan, 1.8, 0.2)
addGradient(pickerWin, COL.winTop, COL.winBottom)

-- Чистый фоновый морозный акцент только по внешним нижним углам окна инвентаря
addFrostBottomCorners(pickerWin, 88, 80, 22, 0.78)
if not CUSTOM_WINTER_ATLAS then
	makeAtlasImage(pickerWin, AUCTION_WINTER_ATLAS, AUCTION_WINTER_RECTS.goldCornerLeft, UDim2.fromOffset(48, 46), UDim2.fromOffset(0, 0), 22, "PickerGoldCornerTL", 0.54, Enum.ScaleType.Fit)
	makeAtlasImage(pickerWin, AUCTION_WINTER_ATLAS, AUCTION_WINTER_RECTS.goldCornerRight, UDim2.fromOffset(48, 46), UDim2.new(1, -48, 0, 0), 22, "PickerGoldCornerTR", 0.54, Enum.ScaleType.Fit)
end

local pickerScale = Instance.new("UIScale")
pickerScale.Name = "PickerScale"
pickerScale.Scale = 1
pickerScale.Parent = pickerWin

-- ── шапка окна инвентаря ───────────────────────────────────────────────────
local pickerTopBar = Instance.new("Frame")
pickerTopBar.Name = "PickerTopBar"
pickerTopBar.Size = UDim2.new(1, 0, 0, 56)
pickerTopBar.BackgroundColor3 = COL.topA
pickerTopBar.BackgroundTransparency = GLASS.TopBar
pickerTopBar.BorderSizePixel = 0
pickerTopBar.ZIndex = 23
pickerTopBar:SetAttribute("UIThemeStyled", true)
pickerTopBar.Parent = pickerWin
addCorner(pickerTopBar, 18)
addGradient(pickerTopBar, COL.topA, COL.topB)

-- Гирлянда вынесена короной строго НАД строкой заголовка окна инвентаря (y = -54..+8)
if CUSTOM_WINTER_ATLAS then
	makeAtlasImage(pickerTopBar, CUSTOM_WINTER_ATLAS, CUSTOM_WINTER_RECTS.Header_Banner, UDim2.new(1, 10, 0, 62), UDim2.fromOffset(-5, -54), 24, "PickerBannerDecor", 0.02, Enum.ScaleType.Stretch)
else
	makeAtlasImage(pickerTopBar, AUCTION_WINTER_ATLAS, AUCTION_WINTER_RECTS.headerIce, UDim2.new(1, -12, 0, 24), UDim2.fromOffset(6, -4), 23, "PickerHeaderIceTrim", 0.56, Enum.ScaleType.Stretch)
	makeAtlasImage(pickerTopBar, SHOP_WINTER_ATLAS, SHOP_WINTER_RECTS.Holly_Bells, UDim2.fromOffset(66, 39), UDim2.fromOffset(478, -15), 24, "PickerHollyBells", 0.08, Enum.ScaleType.Fit)
	local pHat = makeAtlasImage(pickerTopBar, SHOP_WINTER_ATLAS, SHOP_WINTER_RECTS.Santa_Hat, UDim2.fromOffset(44, 38), UDim2.fromOffset(-16, -18), 28, "PickerSantaHat", 0.05, Enum.ScaleType.Fit)
	if pHat then pHat.Rotation = -12 end
	addSnowLedge(pickerTopBar, PICKER_W, 24, -11, false, 0.08, 20)
end

local pickerTopLine = Instance.new("Frame")
pickerTopLine.Size = UDim2.new(1, -36, 0, 2)
pickerTopLine.Position = UDim2.new(0, 18, 1, -2)
pickerTopLine.BackgroundColor3 = COL.cyan
pickerTopLine.BackgroundTransparency = 0.42
pickerTopLine.BorderSizePixel = 0
pickerTopLine.ZIndex = 24
pickerTopLine.Parent = pickerTopBar
addGradient(pickerTopLine, COL.cyan, COL.blue, 0)

local pickerTitle
if CUSTOM_WINTER_ATLAS then
	pickerTitle = makeLabel(pickerTopBar, "PickerTitle", UDim2.new(1, -276, 0, 36), UDim2.fromOffset(22, 31), 17, COL.text, true)
	pickerTitle.AnchorPoint = Vector2.new(0, 0.5)
	pickerTitle.TextXAlignment = Enum.TextXAlignment.Left
	pickerTitle.TextStrokeTransparency = 0.36
	pickerTitle.Text = "🎒 ИНВЕНТАРЬ • ВЫБОР СКИНА"
else
	pickerTitle = makeLabel(pickerTopBar, "PickerTitle", UDim2.new(1, -270, 1, 0), UDim2.fromOffset(30, 0), 18, COL.text, true)
	pickerTitle.Text = "🎒 ИНВЕНТАРЬ • ВЫБОР СКИНА"
end
pickerTitle.ZIndex = 25

local targetSlotBadge = Instance.new("TextLabel")
targetSlotBadge.Name = "TargetSlotBadge"
targetSlotBadge.AnchorPoint = Vector2.new(1, 0.5)
targetSlotBadge.Size = UDim2.fromOffset(156, 30)
targetSlotBadge.Position = UDim2.new(1, CUSTOM_WINTER_ATLAS and -62 or -64, 0, CUSTOM_WINTER_ATLAS and 31 or 28)
targetSlotBadge.BackgroundColor3 = Color3.fromRGB(44, 96, 162)
targetSlotBadge.BackgroundTransparency = GLASS.ChipActive
targetSlotBadge.BorderSizePixel = 0
targetSlotBadge.Font = Enum.Font.GothamBlack
targetSlotBadge.TextSize = 11
targetSlotBadge.TextColor3 = COL.cyan
targetSlotBadge.Text = "→ СЛОТ #1"
targetSlotBadge.ZIndex = 26
targetSlotBadge.Parent = pickerTopBar
addCorner(targetSlotBadge, 9)
local targetSlotBadgeStroke = addStroke(targetSlotBadge, COL.cyan, 1.2, 0.35)

local pickerClose = Instance.new("TextButton")
pickerClose.Name = "PickerClose"
pickerClose.AnchorPoint = Vector2.new(1, 0.5)
pickerClose.Size = UDim2.fromOffset(36, 36)
pickerClose.Position = UDim2.new(1, -14, 0, CUSTOM_WINTER_ATLAS and 31 or 28)
pickerClose.BackgroundColor3 = COL.red
pickerClose.BackgroundTransparency = 0.06
pickerClose.BorderSizePixel = 0
pickerClose.Active = true
pickerClose.AutoButtonColor = false
pickerClose.Text = ""
pickerClose.ZIndex = 40
pickerClose.Parent = pickerTopBar
addCorner(pickerClose, 10)
local pickerCloseStroke = addStroke(pickerClose, Color3.fromRGB(255, 160, 166), 1.3, 0.16)
addCrossIcon(pickerClose, 18, 3, Color3.fromRGB(255, 255, 255), 41)
attachCloseHover(pickerClose, pickerCloseStroke)

-- ── строка поиска + счётчик результатов ────────────────────────────────────
local searchRow = Instance.new("Frame")
searchRow.Name = "SearchRow"
searchRow.Size = UDim2.new(1, -36, 0, 38)
searchRow.Position = UDim2.fromOffset(18, 62)
searchRow.BackgroundTransparency = 1
searchRow.ZIndex = 23
searchRow.Parent = pickerWin

local searchWrap = Instance.new("Frame")
searchWrap.Name = "SearchBoxWrap"
searchWrap.Size = UDim2.new(1, -198, 1, 0)
searchWrap.BackgroundColor3 = COL.input
searchWrap.BackgroundTransparency = GLASS.Input
searchWrap.BorderSizePixel = 0
searchWrap.ZIndex = 23
searchWrap.Parent = searchRow
addCorner(searchWrap, 10)
local searchStroke = addStroke(searchWrap, COL.stroke, 1.2, 0.38)

local searchIcon = Instance.new("TextLabel")
searchIcon.Name = "SearchIcon"
searchIcon.Size = UDim2.fromOffset(26, 38)
searchIcon.Position = UDim2.fromOffset(8, 0)
searchIcon.BackgroundTransparency = 1
searchIcon.Font = Enum.Font.GothamBold
searchIcon.TextSize = 14
searchIcon.TextColor3 = COL.cyan
searchIcon.Text = "🔍"
searchIcon.ZIndex = 24
searchIcon.Parent = searchWrap

local searchInput = Instance.new("TextBox")
searchInput.Name = "SearchInput"
searchInput.Size = UDim2.new(1, -72, 1, 0)
searchInput.Position = UDim2.fromOffset(36, 0)
searchInput.BackgroundTransparency = 1
searchInput.BorderSizePixel = 0
searchInput.ClearTextOnFocus = false
searchInput.Font = Enum.Font.GothamMedium
searchInput.TextSize = 13
searchInput.TextXAlignment = Enum.TextXAlignment.Left
searchInput.TextColor3 = COL.text
searchInput.PlaceholderColor3 = COL.dim
searchInput.PlaceholderText = "Поиск по названию скина (AK-47, AWP, Glock...)"
searchInput.Text = ""
searchInput.ZIndex = 25
searchInput.Parent = searchWrap

searchInput.Focused:Connect(function()
	searchStroke.Color = COL.cyan
	searchStroke.Transparency = 0.08
	searchStroke.Thickness = 1.5
end)
searchInput.FocusLost:Connect(function()
	searchStroke.Color = COL.stroke
	searchStroke.Transparency = 0.38
	searchStroke.Thickness = 1.2
end)

local clearSearchBtn = Instance.new("TextButton")
clearSearchBtn.Name = "ClearSearchButton"
clearSearchBtn.AnchorPoint = Vector2.new(1, 0.5)
clearSearchBtn.Size = UDim2.fromOffset(24, 24)
clearSearchBtn.Position = UDim2.new(1, -8, 0.5, 0)
clearSearchBtn.BackgroundColor3 = Color3.fromRGB(72, 88, 120)
clearSearchBtn.BackgroundTransparency = 0.25
clearSearchBtn.BorderSizePixel = 0
clearSearchBtn.Active = true
clearSearchBtn.AutoButtonColor = false
clearSearchBtn.Text = ""
clearSearchBtn.Visible = false
clearSearchBtn.ZIndex = 26
clearSearchBtn.Parent = searchWrap
addCorner(clearSearchBtn, 7)
addCrossIcon(clearSearchBtn, 12, 2, COL.text, 27)

local resultCountPill = Instance.new("TextLabel")
resultCountPill.Name = "ResultCountPill"
resultCountPill.AnchorPoint = Vector2.new(1, 0)
resultCountPill.Size = UDim2.fromOffset(188, 38)
resultCountPill.Position = UDim2.new(1, 0, 0, 0)
resultCountPill.BackgroundColor3 = COL.panel
resultCountPill.BackgroundTransparency = GLASS.Chip
resultCountPill.BorderSizePixel = 0
resultCountPill.Font = Enum.Font.GothamBold
resultCountPill.TextSize = 11
resultCountPill.TextColor3 = COL.muted
resultCountPill.TextTruncate = Enum.TextTruncate.AtEnd
resultCountPill.Text = "Показано: 0 из 0"
resultCountPill.ZIndex = 23
resultCountPill.Parent = searchRow
addCorner(resultCountPill, 10)
addStroke(resultCountPill, COL.stroke, 1.1, 0.48)

-- ── панель сортировки и быстрого фильтра ───────────────────────────────────
local sortRow = Instance.new("Frame")
sortRow.Name = "SortRow"
sortRow.Size = UDim2.new(1, -36, 0, 34)
sortRow.Position = UDim2.fromOffset(18, 108)
sortRow.BackgroundTransparency = 1
sortRow.ZIndex = 23
sortRow.Parent = pickerWin

local sortLbl = makeLabel(sortRow, "SortLabel", UDim2.fromOffset(92, 34), UDim2.fromOffset(0, 0), 11, COL.dim, false)
sortLbl.Text = "СОРТИРОВКА:"
sortLbl.ZIndex = 24

local SORT_MODES = {
	{ Id = "price_desc", Label = "ЦЕНА ↓", Width = 78 },
	{ Id = "price_asc", Label = "ЦЕНА ↑", Width = 78 },
	{ Id = "name_asc", Label = "А–Я", Width = 58 },
	{ Id = "wear_asc", Label = "ИЗНОС BS→FN", Width = 122 },
}

local sortButtons = {}
do
	local sx = 98
	for _, mode in ipairs(SORT_MODES) do
		local btn = Instance.new("TextButton")
		btn.Name = "Sort_" .. mode.Id
		btn.Size = UDim2.fromOffset(mode.Width, 34)
		btn.Position = UDim2.fromOffset(sx, 0)
		btn.BackgroundColor3 = COL.card
		btn.BackgroundTransparency = GLASS.Chip
		btn.BorderSizePixel = 0
		btn.AutoButtonColor = false
		btn.Font = Enum.Font.GothamBold
		btn.TextSize = 11
		btn.TextColor3 = COL.muted
		btn.Text = mode.Label
		btn.ZIndex = 24
		btn.Parent = sortRow
		addCorner(btn, 9)
		addStroke(btn, COL.stroke, 1.1, 0.5)
		sortButtons[mode.Id] = btn
		sx += mode.Width + 6
	end
end

local filterUpgradableBtn = Instance.new("TextButton")
filterUpgradableBtn.Name = "FilterUpgradableButton"
filterUpgradableBtn.AnchorPoint = Vector2.new(1, 0)
filterUpgradableBtn.Size = UDim2.fromOffset(224, 34)
filterUpgradableBtn.Position = UDim2.new(1, 0, 0, 0)
filterUpgradableBtn.BackgroundColor3 = COL.card
filterUpgradableBtn.BackgroundTransparency = GLASS.Chip
filterUpgradableBtn.BorderSizePixel = 0
filterUpgradableBtn.AutoButtonColor = false
filterUpgradableBtn.Font = Enum.Font.GothamBold
filterUpgradableBtn.TextSize = 11
filterUpgradableBtn.TextColor3 = COL.muted
filterUpgradableBtn.Text = "○ ТОЛЬКО ПОДХОДЯЩИЕ"
filterUpgradableBtn.ZIndex = 24
filterUpgradableBtn.Parent = sortRow
addCorner(filterUpgradableBtn, 9)
local filterUpgradableStroke = addStroke(filterUpgradableBtn, COL.stroke, 1.1, 0.48)

-- ── сетка скинов инвентаря (3 колонки) ─────────────────────────────────────
local pickerList = Instance.new("ScrollingFrame")
pickerList.Name = "InventoryGrid"
pickerList.Size = UDim2.new(1, -36, 0, 406)
pickerList.Position = UDim2.fromOffset(18, 150)
pickerList.BackgroundColor3 = COL.panel
pickerList.BackgroundTransparency = GLASS.PickerList
pickerList.BorderSizePixel = 0
pickerList.ScrollBarThickness = 5
pickerList.ScrollBarImageColor3 = COL.cyan
pickerList.ScrollBarImageTransparency = 0.25
pickerList.CanvasSize = UDim2.new(0, 0, 0, 0)
pickerList.ZIndex = 23
pickerList:SetAttribute("UIThemeListStyled", true)
pickerList.Parent = pickerWin
addCorner(pickerList, 13)
addStroke(pickerList, COL.stroke, 1.1, 0.48)

do
	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, 16)
	pad.PaddingBottom = UDim.new(0, 14)
	pad.PaddingLeft = UDim.new(0, 10)
	pad.PaddingRight = UDim.new(0, 10)
	pad.Parent = pickerList
end

local pickerGrid = Instance.new("UIGridLayout")
pickerGrid.Name = "InventoryGridLayout"
pickerGrid.CellSize = UDim2.fromOffset(244, 240)
pickerGrid.CellPadding = UDim2.fromOffset(10, 16)
pickerGrid.FillDirectionMaxCells = 3
pickerGrid.SortOrder = Enum.SortOrder.LayoutOrder
pickerGrid.HorizontalAlignment = Enum.HorizontalAlignment.Left
pickerGrid.Parent = pickerList

pickerGrid:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(function()
	pickerList.CanvasSize = UDim2.new(0, 0, 0, pickerGrid.AbsoluteContentSize.Y + 34)
end)

-- Пустое состояние — поверх pickerList (не внутри UIGridLayout, чтобы не сжималось в ячейку)
local pickerEmpty = Instance.new("Frame")
pickerEmpty.Name = "PickerEmpty"
pickerEmpty.Size = UDim2.new(1, -36, 0, 406)
pickerEmpty.Position = UDim2.fromOffset(18, 150)
pickerEmpty.BackgroundTransparency = 1
pickerEmpty.Visible = false
pickerEmpty.ZIndex = 26
pickerEmpty.Parent = pickerWin

local pickerEmptyTitle = makeLabel(pickerEmpty, "EmptyTitle", UDim2.new(1, -40, 0, 28), UDim2.new(0, 20, 0.5, -24), 16, COL.text, true)
pickerEmptyTitle.TextXAlignment = Enum.TextXAlignment.Center
pickerEmptyTitle.ZIndex = 27

local pickerEmptyHint = makeLabel(pickerEmpty, "EmptyHint", UDim2.new(1, -60, 0, 34), UDim2.new(0, 30, 0.5, 8), 12, COL.muted, false)
pickerEmptyHint.TextXAlignment = Enum.TextXAlignment.Center
pickerEmptyHint.TextWrapped = true
pickerEmptyHint.ZIndex = 27

local pickerFooter = makeLabel(pickerWin, "PickerFooter", UDim2.new(1, -36, 0, 24), UDim2.fromOffset(18, 564), 11, COL.dim, false)
pickerFooter.TextTruncate = Enum.TextTruncate.AtEnd
pickerFooter.Text = "Нажми на карточку скина, чтобы добавить его в слот и перейти к подтверждению апгрейда."
pickerFooter.ZIndex = 24

-- ══════════════════════════════════════════════════════════════════════════
--  АДАПТИВНЫЙ МАСШТАБ ПОД РАЗМЕР ЭКРАНА
-- ══════════════════════════════════════════════════════════════════════════
local function updateWindowScales()
	local cam = workspace.CurrentCamera
	local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
	if vp.X <= 0 or vp.Y <= 0 then
		return
	end
	local extraH = CUSTOM_WINTER_ATLAS and 112 or 36
	winScale.Scale = math.clamp(math.min((vp.X - 24) / WIN_W, (vp.Y - 24) / (WIN_H + extraH)), 0.45, 1.0)
	pickerScale.Scale = math.clamp(math.min((vp.X - 24) / PICKER_W, (vp.Y - 24) / (PICKER_H + extraH)), 0.45, 1.0)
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
--  СОСТОЯНИЕ КЛИЕНТА И ВСПОМОГАТЕЛЬНЫЕ ФУНКЦИИ
-- ══════════════════════════════════════════════════════════════════════════
local latestData = nil
local selectedSkin = nil
local pendingSlotIndex = nil    -- индекс пустого слота, в который добавлен выбранный скин (для превью)
local pickerTargetSlot = nil    -- какой слот нажал игрок для открытия инвентаря
local pickerSortMode = "price_desc"
local pickerOnlyUpgradable = false
local searchQuery = ""
local timers = {}
local actionBusy = false
local pickerRefreshSeq = 0

local function getFirstFreeSlot(data)
	if typeof(data) ~= "table" then
		return 1
	end
	local slots = data.Slots or {}
	local maxSlots = tonumber(data.MaxSlots) or 3
	for i = 1, maxSlots do
		if not slots[i] then
			return i
		end
	end
	return nil
end

local function resolveTargetSlot(data, preferred)
	if typeof(data) ~= "table" then
		return preferred
	end
	local slots = data.Slots or {}
	local maxSlots = tonumber(data.MaxSlots) or 3
	if typeof(preferred) == "number" and preferred >= 1 and preferred <= maxSlots and not slots[preferred] then
		return preferred
	end
	return getFirstFreeSlot(data)
end

local function paintSortControls()
	for id, btn in pairs(sortButtons) do
		local active = (id == pickerSortMode)
		btn.BackgroundColor3 = active and Color3.fromRGB(48, 108, 184) or COL.card
		btn.BackgroundTransparency = active and GLASS.ChipActive or GLASS.Chip
		btn.TextColor3 = active and COL.text or COL.muted
		local st = btn:FindFirstChildOfClass("UIStroke")
		if st then
			st.Color = active and COL.cyan or COL.stroke
			st.Thickness = active and 1.5 or 1.1
			st.Transparency = active and 0.12 or 0.5
		end
	end

	if pickerOnlyUpgradable then
		filterUpgradableBtn.BackgroundColor3 = Color3.fromRGB(36, 136, 98)
		filterUpgradableBtn.BackgroundTransparency = GLASS.ChipActive
		filterUpgradableBtn.TextColor3 = COL.text
		filterUpgradableBtn.Text = "✓ ТОЛЬКО ПОДХОДЯЩИЕ"
		filterUpgradableStroke.Color = COL.green
		filterUpgradableStroke.Thickness = 1.5
		filterUpgradableStroke.Transparency = 0.12
	else
		filterUpgradableBtn.BackgroundColor3 = COL.card
		filterUpgradableBtn.BackgroundTransparency = GLASS.Chip
		filterUpgradableBtn.TextColor3 = COL.muted
		filterUpgradableBtn.Text = "○ ТОЛЬКО ПОДХОДЯЩИЕ"
		filterUpgradableStroke.Color = COL.stroke
		filterUpgradableStroke.Thickness = 1.1
		filterUpgradableStroke.Transparency = 0.48
	end
end

local function setPreview(item)
	if not item then
		return
	end
	local accent = getItemAccent(item)
	confirmBox:SetAttribute("NoAutoIcon", true)
	confirmBox:SetAttribute("ItemName", tostring(item.Name or ""))
	confirmBox:SetAttribute("SkinName", tostring(item.Name or ""))
	confirmBox:SetAttribute("CaseId", tostring(item.CaseId or ""))
	previewTile:SetAttribute("NoAutoIcon", true)
	previewStroke.Color = accent
	previewGlow.BackgroundColor3 = accent
	previewGlow.BackgroundTransparency = 0.78
	confirmStroke.Color = accent
	confirmStroke.Transparency = 0.35

	if applySkinIcon(previewImage, item) then
		previewImage.Visible = true
		previewGlyph.Visible = false
		previewGlyphName.Visible = false
	else
		previewImage.Visible = false
		previewGlyph.Visible = true
		previewGlyphName.Visible = true
		previewGlyph.Text = weaponGlyph(item.Name)
		previewGlyph.TextColor3 = accent
		previewGlyphName.Text = tostring(weaponBaseName(item.Name) or item.Name or "")
	end
end

local function updateConfirmBox()
	local freeSlot = latestData and getFirstFreeSlot(latestData) or 1
	local hasFreeSlot = freeSlot ~= nil

	if not selectedSkin or not selectedSkin.CanUpgrade or not hasFreeSlot then
		previewPlaceholder.Visible = true
		previewGlow.Visible = false
		previewTile.Visible = false
		cfTitle.Visible = false
		cfSlotBadge.Visible = false
		cfWear.Visible = false
		cfDetails.Visible = false
		confirmBtn.Visible = false
		changeSkinBtn.Visible = false
		cancelSelectBtn.Visible = false
		confirmStroke.Color = COL.stroke
		confirmStroke.Transparency = 0.4

		if hasFreeSlot then
			placeholderTitle.Text = "Скин не выбран"
			placeholderText.Text = "Нажми «+ ДОБАВИТЬ В СЛОТ #1 / #2 / #3» ниже — откроется окно инвентаря с поиском и сортировкой скинов."
		else
			placeholderTitle.Text = "Все слоты заняты"
			placeholderText.Text = "Дождись завершения апгрейда или отмени один из активных слотов ниже, чтобы освободить место."
		end
		return
	end

	local targetSlot = resolveTargetSlot(latestData, pendingSlotIndex) or freeSlot
	pendingSlotIndex = targetSlot

	previewPlaceholder.Visible = false
	previewGlow.Visible = true
	previewTile.Visible = true
	cfTitle.Visible = true
	cfSlotBadge.Visible = true
	cfWear.Visible = true
	cfDetails.Visible = true
	confirmBtn.Visible = true
	changeSkinBtn.Visible = true
	cancelSelectBtn.Visible = true

	local wear = tostring(selectedSkin.WearShort or "?")
	local nextWear = tostring(selectedSkin.NextWearShort or "FN")
	cfTitle.Text = tostring(selectedSkin.Name or "Скин")
	cfSlotBadge.Text = "→ СЛОТ #" .. tostring(targetSlot)
	cfWear.Text = "Качество: " .. wear .. "  →  " .. nextWear
	cfDetails.Text = string.format(
		"Цена: $%s  →  ~$%s\nАпгрейд (30%%): $%s   •   Время: 4ч",
		formatMoney(selectedSkin.Price),
		formatMoney(selectedSkin.NextPrice),
		formatMoney(selectedSkin.Cost30)
	)
	confirmBtn.Text = actionBusy and "ЗАПУСК..." or "ПОДТВЕРДИТЬ"
	setPreview(selectedSkin)
end

local function updateTimerVisuals()
	local now = os.time()
	for _, t in ipairs(timers) do
		local rem = math.max(0, t.EndAt - now)
		local timerKey = rem > 0 and math.floor(rem) or -1
		if t._timerKey == timerKey then
			-- [QA] секунда не изменилась: не перезаписываем тексты/цвета каждый кадр
		else
			t._timerKey = timerKey
			if rem > 0 then
				t.Label.Text = "⏳ " .. fmtTime(rem)
				t.Label.TextColor3 = COL.gold
				t.MainBtn.BackgroundColor3 = Color3.fromRGB(64, 78, 108)
				t.MainBtn.BackgroundTransparency = 0.25
				t.MainBtn.Text = "ИДЁТ АПГРЕЙД"
				t.CancelBtn.Visible = true
				if t.Stroke then
					t.Stroke.Color = COL.gold
					t.Stroke.Transparency = 0.18
				end
			else
				t.Label.Text = "✅ ГОТОВО"
				t.Label.TextColor3 = COL.green
				t.MainBtn.BackgroundColor3 = Color3.fromRGB(42, 186, 102)
				t.MainBtn.BackgroundTransparency = GLASS.Button
				t.MainBtn.Text = "ЗАБРАТЬ СКИН"
				t.CancelBtn.Visible = false
				if t.Stroke then
					t.Stroke.Color = COL.green
					t.Stroke.Transparency = 0.08
				end
			end
		end
	end
end

local render
local renderSlots
local renderPickerList
local openPicker
local closePicker

local function invokeAction(cmd, param)
	if actionBusy then
		return
	end
	actionBusy = true
	if cmd == "Start" then
		confirmBtn.Text = "ЗАПУСК..."
	end
	local ok, data = pcall(function()
		return ActionUpgraderRemote:InvokeServer(cmd, param)
	end)
	actionBusy = false
	if ok and typeof(data) == "table" then
		render(data)
	else
		confirmBtn.Text = "ПОДТВЕРДИТЬ"
		infoLbl.Text = "Ошибка связи с сервером. Попробуй ещё раз."
		infoLbl.TextColor3 = Color3.fromRGB(255, 118, 118)
	end
end

closePicker = function()
	pickerWin.Visible = false
	pickerBackdrop.Visible = false
	pickerTargetSlot = nil
end

local function closeWindow()
	closePicker()
	selectedSkin = nil
	pendingSlotIndex = nil
	updateConfirmBox()
	bg.Visible = false
end

local function compareSkins(a, b)
	local priceA = tonumber(a.Price) or 0
	local priceB = tonumber(b.Price) or 0
	local nameA = lowerUtf8(a.Name)
	local nameB = lowerUtf8(b.Name)

	if pickerSortMode == "price_asc" then
		if priceA ~= priceB then return priceA < priceB end
	elseif pickerSortMode == "name_asc" then
		if nameA ~= nameB then return nameA < nameB end
	elseif pickerSortMode == "wear_asc" then
		local upA = a.CanUpgrade and 1 or 0
		local upB = b.CanUpgrade and 1 or 0
		if upA ~= upB then return upA > upB end
		local wrA = getWearRank(a)
		local wrB = getWearRank(b)
		if wrA ~= wrB then return wrA < wrB end
		if priceA ~= priceB then return priceA > priceB end
	else
		-- price_desc (по умолчанию)
		if priceA ~= priceB then return priceA > priceB end
	end

	local upA = a.CanUpgrade and 1 or 0
	local upB = b.CanUpgrade and 1 or 0
	if upA ~= upB then return upA > upB end
	if nameA ~= nameB then return nameA < nameB end
	return tostring(a.Uid or "") < tostring(b.Uid or "")
end

renderPickerList = function()
	for _, child in ipairs(pickerList:GetChildren()) do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end

	local allSkins = (latestData and latestData.Skins) or {}
	local totalCount = #allSkins
	local upgradableCount = 0
	for _, sk in ipairs(allSkins) do
		if sk.CanUpgrade then
			upgradableCount += 1
		end
	end

	local query = lowerUtf8(trimText(searchQuery))
	local filtered = {}
	for _, sk in ipairs(allSkins) do
		local matchesFilter = (not pickerOnlyUpgradable) or (sk.CanUpgrade == true)
		local matchesSearch = (query == "") or (string.find(lowerUtf8(sk.Name), query, 1, true) ~= nil)
		if matchesFilter and matchesSearch then
			table.insert(filtered, sk)
		end
	end
	table.sort(filtered, compareSkins)

	local targetSlot = latestData and resolveTargetSlot(latestData, pickerTargetSlot) or pickerTargetSlot
	if targetSlot then
		targetSlotBadge.Text = pickerTargetSlot and ("→ СЛОТ #" .. tostring(targetSlot)) or ("СВОБОДЕН СЛОТ #" .. tostring(targetSlot))
		targetSlotBadge.TextColor3 = COL.cyan
		targetSlotBadge.BackgroundColor3 = Color3.fromRGB(44, 96, 162)
		targetSlotBadgeStroke.Color = COL.cyan
		pickerFooter.Text = "Нажми на карточку скина, чтобы добавить его в слот #" .. tostring(targetSlot) .. " и перейти к подтверждению."
		pickerFooter.TextColor3 = COL.dim
	else
		targetSlotBadge.Text = "СЛОТЫ ЗАНЯТЫ"
		targetSlotBadge.TextColor3 = COL.gold
		targetSlotBadge.BackgroundColor3 = Color3.fromRGB(92, 74, 42)
		targetSlotBadgeStroke.Color = COL.gold
		pickerFooter.Text = "Все слоты сейчас заняты — дождись завершения или отмени один из апгрейдов."
		pickerFooter.TextColor3 = COL.gold
	end

	resultCountPill.Text = string.format("%d / %d  •  подх.: %d", #filtered, totalCount, upgradableCount)
	clearSearchBtn.Visible = (searchQuery ~= "")

	local order = 0
	for _, skin in ipairs(filtered) do
		order += 1
		local canUp = skin.CanUpgrade == true
		local canPick = canUp and (targetSlot ~= nil)
		local isStaged = selectedSkin and selectedSkin.Uid == skin.Uid
		local accent = getItemAccent(skin)

		local card = Instance.new("TextButton")
		card.Name = "InvSkin_" .. tostring(skin.Uid or order)
		card.Size = UDim2.fromOffset(244, 240)
		card.BackgroundColor3 = isStaged and COL.cardSelected or COL.card
		card.BackgroundTransparency = canUp and GLASS.PickerCard or GLASS.PickerCardDim
		card.BorderSizePixel = 0
		card.Text = ""
		card.AutoButtonColor = false
		card.LayoutOrder = order
		card.ClipsDescendants = false
		card.ZIndex = 24
		card:SetAttribute("NoAutoIcon", true)
		card:SetAttribute("ItemName", tostring(skin.Name or ""))
		card:SetAttribute("SkinName", tostring(skin.Name or ""))
		card:SetAttribute("CaseId", tostring(skin.CaseId or ""))
		card.Parent = pickerList
		addCorner(card, 12)
		addGradient(
			card,
			isStaged and COL.cardSelectedTop or (canUp and COL.cardTop or Color3.fromRGB(36, 44, 62)),
			COL.cardDeep
		)
		local cardStroke = addStroke(
			card,
			isStaged and COL.cyan or (canUp and accent or COL.stroke),
			isStaged and 2 or 1.3,
			isStaged and 0.05 or (canUp and 0.28 or 0.62)
		)

		-- Компактные снежные карнизы по верхним углам карточки инвентаря (центр открыт)
		addSnowLedge(card, 244, 26, -6, true, 0.18, 14)

		-- Крупная витрина скина (224×126 — в ~7 раз больше по площади прежнего квадрата 64×64)
		makeSkinIconTile(card, UDim2.fromOffset(224, 126), UDim2.fromOffset(10, 10), skin, canUp and accent or COL.stroke, 25)

		local nameLbl = makeLabel(card, "SkinName", UDim2.fromOffset(224, 20), UDim2.fromOffset(10, 144), 13, canUp and COL.text or COL.muted, true)
		nameLbl.TextTruncate = Enum.TextTruncate.AtEnd
		nameLbl.Text = tostring(skin.Name or "Скин")
		nameLbl.ZIndex = 25

		local wearLbl = makeLabel(card, "SkinWear", UDim2.fromOffset(104, 16), UDim2.fromOffset(10, 166), 11, canUp and COL.cyan or COL.green, false)
		wearLbl.TextTruncate = Enum.TextTruncate.AtEnd
		if canUp then
			wearLbl.Text = tostring(skin.WearShort or "?") .. "  →  " .. tostring(skin.NextWearShort or "FN")
		else
			wearLbl.Text = tostring(skin.WearShort or "FN") .. " • МАКС"
		end
		wearLbl.ZIndex = 25

		local rarityLbl = makeLabel(card, "SkinRarity", UDim2.fromOffset(120, 16), UDim2.fromOffset(114, 166), 10, canUp and accent or COL.dim, false)
		rarityLbl.TextXAlignment = Enum.TextXAlignment.Right
		rarityLbl.TextTruncate = Enum.TextTruncate.AtEnd
		rarityLbl.Text = tostring(skin.Rarity or "—")
		rarityLbl.ZIndex = 25

		local priceLine = makeLabel(card, "SkinPrice", UDim2.fromOffset(116, 18), UDim2.fromOffset(10, 192), 12, canUp and COL.text or COL.muted, true)
		priceLine.TextTruncate = Enum.TextTruncate.AtEnd
		if canUp then
			priceLine.Text = string.format("$%s → ~$%s", formatMoney(skin.Price), formatMoney(skin.NextPrice))
		else
			priceLine.Text = "$" .. formatMoney(skin.Price)
		end
		priceLine.ZIndex = 25

		local feeLine = makeLabel(card, "SkinFee", UDim2.fromOffset(116, 16), UDim2.fromOffset(10, 211), 10, canUp and COL.gold or COL.dim, false)
		feeLine.TextTruncate = Enum.TextTruncate.AtEnd
		if canUp then
			feeLine.Text = "Апгр.: $" .. formatMoney(skin.Cost30)
		else
			feeLine.Text = "Нельзя улучшить"
		end
		feeLine.ZIndex = 25

		local addBtn = Instance.new("TextButton")
		addBtn.Name = "AddToSlotBtn"
		addBtn.Size = UDim2.fromOffset(106, 34)
		addBtn.Position = UDim2.fromOffset(128, 194)
		addBtn.BorderSizePixel = 0
		addBtn.AutoButtonColor = false
		addBtn.Font = Enum.Font.GothamBlack
		addBtn.TextSize = 11
		addBtn.TextTruncate = Enum.TextTruncate.AtEnd
		addBtn.ZIndex = 26
		addBtn.Parent = card
		addCorner(addBtn, 9)

		if not canUp then
			addBtn.BackgroundColor3 = Color3.fromRGB(58, 66, 86)
			addBtn.BackgroundTransparency = 0.35
			addBtn.TextColor3 = COL.dim
			addBtn.Text = "УЖЕ FN"
			addStroke(addBtn, COL.stroke, 1, 0.55)
		elseif not targetSlot then
			addBtn.BackgroundColor3 = Color3.fromRGB(68, 72, 92)
			addBtn.BackgroundTransparency = 0.35
			addBtn.TextColor3 = COL.dim
			addBtn.Text = "НЕТ СЛОТА"
			addStroke(addBtn, COL.stroke, 1, 0.55)
		elseif isStaged then
			addBtn.BackgroundColor3 = Color3.fromRGB(54, 134, 224)
			addBtn.BackgroundTransparency = GLASS.Button
			addBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
			addBtn.Text = "ВЫБРАНО"
			addStroke(addBtn, Color3.fromRGB(165, 220, 255), 1.2, 0.1)
		else
			addBtn.BackgroundColor3 = Color3.fromRGB(46, 118, 192)
			addBtn.BackgroundTransparency = GLASS.Button
			addBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
			addBtn.Text = "+ В СЛОТ #" .. tostring(targetSlot)
			addStroke(addBtn, COL.cyan, 1.1, 0.25)
		end

		local function chooseSkin()
			if not canUp then
				pickerFooter.Text = "Этот скин уже максимального качества (FN) и не подходит для апгрейда."
				pickerFooter.TextColor3 = COL.gold
				return
			end
			local slotIdx = resolveTargetSlot(latestData, pickerTargetSlot)
			if not slotIdx then
				pickerFooter.Text = "Все слоты сейчас заняты — освободи слот, чтобы добавить скин."
				pickerFooter.TextColor3 = COL.gold
				return
			end
			selectedSkin = skin
			pendingSlotIndex = slotIdx
			closePicker()
			updateConfirmBox()
			if latestData then
				renderSlots(latestData)
			end
		end

		card.Activated:Connect(chooseSkin)
		addBtn.Activated:Connect(chooseSkin)

		if canPick then
			card.MouseEnter:Connect(function()
				TweenService:Create(card, TweenInfo.new(0.12), {
					BackgroundTransparency = math.max(0.08, GLASS.PickerCard - 0.1),
				}):Play()
				TweenService:Create(cardStroke, TweenInfo.new(0.12), { Transparency = 0.04 }):Play()
			end)
			card.MouseLeave:Connect(function()
				TweenService:Create(card, TweenInfo.new(0.15), {
					BackgroundTransparency = GLASS.PickerCard,
				}):Play()
				TweenService:Create(cardStroke, TweenInfo.new(0.15), {
					Transparency = isStaged and 0.05 or 0.28,
				}):Play()
			end)
		end
	end

	-- Мгновенный расчёт высоты скролла (подстраховка до обновления AbsoluteContentSize)
	local rows = math.ceil(#filtered / 3)
	pickerList.CanvasSize = UDim2.new(0, 0, 0, rows * 256 + 32)

	if #filtered == 0 then
		pickerEmpty.Visible = true
		if not latestData or latestData.Loaded == false then
			pickerEmptyTitle.Text = "Загрузка инвентаря..."
			pickerEmptyHint.Text = "Подожди секунду — сервер передаёт полный список твоих скинов."
		elseif totalCount == 0 then
			pickerEmptyTitle.Text = "Инвентарь пуст"
			pickerEmptyHint.Text = "В инвентаре пока нет скинов — открой кейс, чтобы добавить их в апгрейдер."
		elseif query ~= "" or pickerOnlyUpgradable then
			pickerEmptyTitle.Text = "Ничего не найдено"
			pickerEmptyHint.Text = "Очисти строку поиска или отключи фильтр «Только подходящие», чтобы увидеть остальные скины."
		else
			pickerEmptyTitle.Text = "Нет подходящих скинов"
			pickerEmptyHint.Text = "Все твои скины уже достигли максимального качества (FN)."
		end
	else
		pickerEmpty.Visible = false
	end
end

openPicker = function(slotIndex)
	if not bg.Visible then
		return
	end
	pickerTargetSlot = resolveTargetSlot(latestData, slotIndex)
	searchQuery = ""
	searchInput.Text = ""
	paintSortControls()
	renderPickerList()
	pickerBackdrop.Visible = true
	pickerWin.Visible = true

	-- Подтягиваем свежий полный инвентарь с сервера при каждом открытии окна выбора.
	if not actionBusy then
		pickerRefreshSeq += 1
		local mySeq = pickerRefreshSeq
		task.spawn(function()
			local ok, data = pcall(function()
				return ActionUpgraderRemote:InvokeServer("Get")
			end)
			if ok and mySeq == pickerRefreshSeq and not actionBusy and bg.Visible and pickerWin.Visible and typeof(data) == "table" then
				render(data)
			end
		end)
	end
end

renderSlots = function(data)
	table.clear(timers)
	for _, c in ipairs(slotsRow:GetChildren()) do
		c:Destroy()
	end

	local slots = data.Slots or {}
	local maxSlots = tonumber(data.MaxSlots) or 3
	local pendingNote = ""
	if selectedSkin and pendingSlotIndex and not slots[pendingSlotIndex] then
		pendingNote = "   •   Выбран в слот #" .. tostring(pendingSlotIndex)
	end
	slotsLbl.Text = string.format("СЛОТЫ АПГРЕЙДЕРА (%d / %d)%s", #slots, maxSlots, pendingNote)

	local innerW = WIN_W - 36
	local gap = 12
	local w = math.floor((innerW - gap * (maxSlots - 1)) / maxSlots)

	for i = 1, maxSlots do
		local s = slots[i]
		local isStagedHere = (not s) and (selectedSkin ~= nil) and (pendingSlotIndex == i)
		local posX = (i - 1) * (w + gap)

		if not s and not isStagedHere then
			-- ── пустой слот (кликабельная карточка с крупной кнопкой → открывает инвентарь) ──
			local card = Instance.new("TextButton")
			card.Name = "SlotCard" .. tostring(i)
			card.Size = UDim2.new(0, w, 1, 0)
			card.Position = UDim2.fromOffset(posX, 0)
			card.BackgroundColor3 = COL.card
			card.BackgroundTransparency = GLASS.SlotEmpty
			card.BorderSizePixel = 0
			card.AutoButtonColor = false
			card.Text = ""
			card.ClipsDescendants = false
			card.ZIndex = 4
			card.Parent = slotsRow
			addCorner(card, 13)
			addGradient(card, COL.cardTop, COL.cardDeep)
			local slotStroke = addStroke(card, COL.stroke, 1.4, 0.42)
			addSnowLedge(card, w, 7, -7, true, 0.14, 15)

			local plusTile = Instance.new("Frame")
			plusTile.Size = UDim2.new(1, -24, 0, 108)
			plusTile.Position = UDim2.fromOffset(12, 12)
			plusTile.BackgroundColor3 = COL.tile
			plusTile.BackgroundTransparency = GLASS.Tile
			plusTile.BorderSizePixel = 0
			plusTile.ClipsDescendants = true
			plusTile.ZIndex = 5
			plusTile.Parent = card
			addCorner(plusTile, 13)
			addStroke(plusTile, COL.cyan, 1.2, 0.42)
			addGradient(plusTile, COL.tileTop, COL.tileBottom)

			local plus = Instance.new("TextLabel")
			plus.Size = UDim2.fromScale(1, 1)
			plus.BackgroundTransparency = 1
			plus.Font = Enum.Font.GothamBlack
			plus.TextSize = 44
			plus.TextColor3 = COL.cyan
			plus.Text = "+"
			plus.ZIndex = 6
			plus.Parent = plusTile

			local nm = makeLabel(card, "SlotEmptyName", UDim2.new(0, 120, 0, 20), UDim2.fromOffset(12, 126), 15, COL.text, true)
			nm.Text = "СЛОТ #" .. tostring(i)
			nm.ZIndex = 5

			local st = makeLabel(card, "SlotEmptyState", UDim2.new(1, -148, 0, 20), UDim2.new(0, 136, 0, 126), 12, COL.cyan, false)
			st.TextXAlignment = Enum.TextXAlignment.Right
			st.Text = "СВОБОДЕН"
			st.ZIndex = 5

			-- Крупная симметричная кнопка «+ ДОБАВИТЬ В СЛОТ #N» в две ровные строки, без обрезки
			local addPill = Instance.new("TextLabel")
			addPill.Name = "SlotAddPill"
			addPill.Size = UDim2.new(1, -24, 0, 70)
			addPill.Position = UDim2.fromOffset(12, 154)
			addPill.BackgroundColor3 = Color3.fromRGB(48, 120, 196)
			addPill.BackgroundTransparency = GLASS.Button
			addPill.BorderSizePixel = 0
			addPill.Font = Enum.Font.GothamBlack
			addPill.TextSize = 15
			addPill.LineHeight = 1.12
			addPill.TextWrapped = false
			addPill.TextXAlignment = Enum.TextXAlignment.Center
			addPill.TextYAlignment = Enum.TextYAlignment.Center
			addPill.TextColor3 = Color3.fromRGB(255, 255, 255)
			addPill.TextStrokeColor3 = COL.textStroke
			addPill.TextStrokeTransparency = 0.58
			addPill.Text = "+ ДОБАВИТЬ\nВ СЛОТ #" .. tostring(i)
			addPill.ZIndex = 5
			addPill.Parent = card
			addCorner(addPill, 12)
			local pillStroke = addStroke(addPill, COL.cyan, 1.5, 0.22)
			addGradient(addPill, Color3.fromRGB(68, 152, 236), Color3.fromRGB(36, 92, 162))
			addButtonSheen(addPill, 0.62)
			do
				local pillPad = Instance.new("UIPadding")
				pillPad.PaddingLeft = UDim.new(0, 8)
				pillPad.PaddingRight = UDim.new(0, 8)
				pillPad.PaddingTop = UDim.new(0, 4)
				pillPad.PaddingBottom = UDim.new(0, 4)
				pillPad.Parent = addPill
			end

			card.MouseEnter:Connect(function()
				TweenService:Create(card, TweenInfo.new(0.12), {
					BackgroundTransparency = math.max(0.14, GLASS.SlotEmpty - 0.14),
				}):Play()
				TweenService:Create(addPill, TweenInfo.new(0.12), {
					BackgroundTransparency = 0.04,
				}):Play()
				TweenService:Create(slotStroke, TweenInfo.new(0.12), {
					Color = COL.cyan,
					Transparency = 0.1,
				}):Play()
				TweenService:Create(pillStroke, TweenInfo.new(0.12), { Transparency = 0.02 }):Play()
			end)
			card.MouseLeave:Connect(function()
				TweenService:Create(card, TweenInfo.new(0.15), {
					BackgroundTransparency = GLASS.SlotEmpty,
				}):Play()
				TweenService:Create(addPill, TweenInfo.new(0.15), {
					BackgroundTransparency = GLASS.Button,
				}):Play()
				TweenService:Create(slotStroke, TweenInfo.new(0.15), {
					Color = COL.stroke,
					Transparency = 0.42,
				}):Play()
				TweenService:Create(pillStroke, TweenInfo.new(0.15), { Transparency = 0.22 }):Play()
			end)
			card.Activated:Connect(function()
				openPicker(i)
			end)

		elseif isStagedHere then
			-- ── слот с выбранным скином (ожидает нажатия «ПОДТВЕРДИТЬ» в превью) ──
			local accent = getItemAccent(selectedSkin)
			local card = Instance.new("TextButton")
			card.Name = "SlotCard" .. tostring(i)
			card.Size = UDim2.new(0, w, 1, 0)
			card.Position = UDim2.fromOffset(posX, 0)
			card.BackgroundColor3 = COL.cardSelected
			card.BackgroundTransparency = GLASS.SlotActive
			card.BorderSizePixel = 0
			card.AutoButtonColor = false
			card.Text = ""
			card.ClipsDescendants = false
			card.ZIndex = 4
			card:SetAttribute("NoAutoIcon", true)
			card:SetAttribute("ItemName", tostring(selectedSkin.Name or ""))
			card:SetAttribute("SkinName", tostring(selectedSkin.Name or ""))
			card:SetAttribute("CaseId", tostring(selectedSkin.CaseId or ""))
			card.Parent = slotsRow
			addCorner(card, 13)
			addGradient(card, COL.cardSelectedTop, COL.cardDeep)
			addStroke(card, COL.cyan, 1.9, 0.08)
			addSnowLedge(card, w, 7, -7, true, 0.14, 15)

			-- Крупная витрина скина в слоте (249×108 вместо прежних 62×62)
			makeSkinIconTile(card, UDim2.fromOffset(w - 24, 108), UDim2.fromOffset(12, 12), selectedSkin, accent, 5)

			local clearPendingBtn = Instance.new("TextButton")
			clearPendingBtn.Name = "ClearPendingButton"
			clearPendingBtn.Size = UDim2.fromOffset(24, 24)
			clearPendingBtn.Position = UDim2.new(1, -40, 0, 16)
			clearPendingBtn.BackgroundColor3 = COL.red
			clearPendingBtn.BackgroundTransparency = 0.08
			clearPendingBtn.BorderSizePixel = 0
			clearPendingBtn.Active = true
			clearPendingBtn.AutoButtonColor = false
			clearPendingBtn.Text = ""
			clearPendingBtn.ZIndex = 8
			clearPendingBtn.Parent = card
			addCorner(clearPendingBtn, 7)
			addStroke(clearPendingBtn, Color3.fromRGB(255, 160, 166), 1, 0.25)
			addCrossIcon(clearPendingBtn, 11, 2, Color3.fromRGB(255, 255, 255), 9)

			local nm = makeLabel(card, "SlotPendingName", UDim2.new(1, -24, 0, 19), UDim2.fromOffset(12, 126), 13, COL.text, true)
			nm.Text = tostring(selectedSkin.Name or "Скин")
			nm.TextTruncate = Enum.TextTruncate.AtEnd
			nm.ZIndex = 5

			local qLbl = makeLabel(card, "SlotPendingWear", UDim2.new(0, 116, 0, 16), UDim2.fromOffset(12, 146), 11, COL.cyan, false)
			qLbl.Text = tostring(selectedSkin.WearShort or "?") .. "  →  " .. tostring(selectedSkin.NextWearShort or "FN")
			qLbl.TextTruncate = Enum.TextTruncate.AtEnd
			qLbl.ZIndex = 5

			local tagLbl = makeLabel(card, "SlotPendingTag", UDim2.new(1, -140, 0, 16), UDim2.fromOffset(128, 146), 10, COL.blue, true)
			tagLbl.TextXAlignment = Enum.TextXAlignment.Right
			tagLbl.Text = "ВЫБРАНО • СЛОТ #" .. tostring(i)
			tagLbl.TextTruncate = Enum.TextTruncate.AtEnd
			tagLbl.ZIndex = 5

			local priceLbl = makeLabel(card, "SlotPendingPrice", UDim2.new(1, -24, 0, 17), UDim2.fromOffset(12, 164), 12, COL.gold, true)
			priceLbl.Text = string.format("Апгрейд: $%s   •   4ч", formatMoney(selectedSkin.Cost30))
			priceLbl.ZIndex = 5

			local hintPill = Instance.new("TextLabel")
			hintPill.Name = "SlotPendingHint"
			hintPill.Size = UDim2.new(1, -24, 0, 40)
			hintPill.Position = UDim2.fromOffset(12, 184)
			hintPill.BackgroundColor3 = Color3.fromRGB(48, 108, 184)
			hintPill.BackgroundTransparency = 0.24
			hintPill.BorderSizePixel = 0
			hintPill.Font = Enum.Font.GothamBold
			hintPill.TextSize = 11
			hintPill.LineHeight = 1.15
			hintPill.TextColor3 = COL.text
			hintPill.Text = "ОЖИДАЕТ ПОДТВЕРЖДЕНИЯ\n(нажми, чтобы заменить)"
			hintPill.ZIndex = 5
			hintPill.Parent = card
			addCorner(hintPill, 10)
			addStroke(hintPill, COL.cyan, 1.2, 0.3)

			card.Activated:Connect(function()
				openPicker(i)
			end)
			clearPendingBtn.Activated:Connect(function()
				selectedSkin = nil
				pendingSlotIndex = nil
				updateConfirmBox()
				if latestData then
					renderSlots(latestData)
				end
			end)

		else
			-- ── занятый / готовый слот с сервера ──
			local item = s.Item or {}
			local nextItem = s.NextItem or item
			local refund = tonumber(s.Refund) or 0
			local accent = getItemAccent(item)
			local statusColor = s.Ready and COL.green or COL.gold

			local card = Instance.new("Frame")
			card.Name = "SlotCard" .. tostring(i)
			card.Size = UDim2.new(0, w, 1, 0)
			card.Position = UDim2.fromOffset(posX, 0)
			card.BackgroundColor3 = COL.card
			card.BackgroundTransparency = GLASS.SlotActive
			card.BorderSizePixel = 0
			card.ClipsDescendants = false
			card.ZIndex = 4
			card:SetAttribute("NoAutoIcon", true)
			card:SetAttribute("ItemName", tostring(item.Name or ""))
			card:SetAttribute("SkinName", tostring(item.Name or ""))
			card:SetAttribute("CaseId", tostring(item.CaseId or ""))
			card.Parent = slotsRow
			addCorner(card, 13)
			addGradient(card, COL.cardTop, COL.cardDeep)
			local slotStroke = addStroke(card, statusColor, 1.7, s.Ready and 0.08 or 0.18)
			addSnowLedge(card, w, 7, -7, true, 0.14, 15)

			-- Крупная витрина скина в активном слоте (249×108 вместо прежних 62×62)
			makeSkinIconTile(card, UDim2.fromOffset(w - 24, 108), UDim2.fromOffset(12, 12), item, accent, 5)

			local nLbl = makeLabel(card, "SlotName", UDim2.new(1, -24, 0, 19), UDim2.fromOffset(12, 126), 13, COL.text, true)
			nLbl.Text = tostring(item.Name or "Скин")
			nLbl.TextTruncate = Enum.TextTruncate.AtEnd
			nLbl.ZIndex = 5

			local qLbl = makeLabel(card, "SlotWear", UDim2.new(0, 112, 0, 16), UDim2.fromOffset(12, 146), 11, COL.cyan, false)
			qLbl.Text = tostring(item.WearShort or "?") .. "  →  " .. tostring(nextItem.WearShort or "FN")
			qLbl.TextTruncate = Enum.TextTruncate.AtEnd
			qLbl.ZIndex = 5

			local rLbl = makeLabel(card, "SlotRarity", UDim2.new(1, -136, 0, 16), UDim2.fromOffset(124, 146), 10, accent, false)
			rLbl.TextXAlignment = Enum.TextXAlignment.Right
			rLbl.Text = tostring(item.Rarity or "—")
			rLbl.TextTruncate = Enum.TextTruncate.AtEnd
			rLbl.ZIndex = 5

			local tLbl = makeLabel(card, "SlotTimer", UDim2.new(1, -24, 0, 17), UDim2.fromOffset(12, 163), 12, COL.gold, true)
			tLbl.ZIndex = 5

			local mainBtn = Instance.new("TextButton")
			mainBtn.Name = "SlotMain"
			mainBtn.Size = UDim2.new(1, -24, 0, 24)
			mainBtn.Position = UDim2.fromOffset(12, 183)
			mainBtn.BorderSizePixel = 0
			mainBtn.AutoButtonColor = false
			mainBtn.Font = Enum.Font.GothamBlack
			mainBtn.TextSize = 11
			mainBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
			mainBtn.Text = ""
			mainBtn.ZIndex = 6
			mainBtn.Parent = card
			addCorner(mainBtn, 8)

			local cancelBtn = Instance.new("TextButton")
			cancelBtn.Name = "SlotCancel"
			cancelBtn.Size = UDim2.new(1, -24, 0, 18)
			cancelBtn.Position = UDim2.fromOffset(12, 210)
			cancelBtn.BackgroundColor3 = Color3.fromRGB(178, 56, 66)
			cancelBtn.BackgroundTransparency = GLASS.Button
			cancelBtn.BorderSizePixel = 0
			cancelBtn.AutoButtonColor = false
			cancelBtn.Font = Enum.Font.GothamBold
			cancelBtn.TextSize = 10
			cancelBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
			cancelBtn.Text = "ОТМЕНИТЬ (+$" .. formatMoney(refund) .. ")"
			cancelBtn.ZIndex = 6
			cancelBtn.Parent = card
			addCorner(cancelBtn, 7)
			addStroke(cancelBtn, Color3.fromRGB(238, 134, 142), 1, 0.4)

			local endAt = (tonumber(s.StartedAt) or os.time()) + (tonumber(s.Duration) or 14400)
			table.insert(timers, {
				Label = tLbl,
				MainBtn = mainBtn,
				CancelBtn = cancelBtn,
				EndAt = endAt,
				Stroke = slotStroke,
			})

			mainBtn.Activated:Connect(function()
				if os.time() < endAt then
					return
				end
				invokeAction("Claim", s.SlotId)
			end)

			cancelBtn.Activated:Connect(function()
				if os.time() >= endAt then
					return
				end
				invokeAction("Cancel", s.SlotId)
			end)
		end
	end

	updateTimerVisuals()
end

render = function(data)
	if typeof(data) ~= "table" then
		return
	end
	latestData = data

	balanceBadge.Text = "💰 $" .. formatMoney(data.Money)

	if data.Message and data.Message ~= "" then
		infoLbl.Text = data.Message
		infoLbl.TextColor3 = data.Success and COL.green or Color3.fromRGB(255, 118, 118)
	else
		infoLbl.Text = "Нажми на любой свободный слот ниже, чтобы выбрать скин из инвентаря."
		infoLbl.TextColor3 = COL.cyan
	end

	if selectedSkin then
		local stillExists = false
		for _, sk in ipairs(data.Skins or {}) do
			if sk.Uid == selectedSkin.Uid and sk.CanUpgrade then
				selectedSkin = sk
				stillExists = true
				break
			end
		end
		if not stillExists then
			selectedSkin = nil
			pendingSlotIndex = nil
		else
			pendingSlotIndex = resolveTargetSlot(data, pendingSlotIndex)
			if not pendingSlotIndex then
				selectedSkin = nil
			end
		end
	end

	updateConfirmBox()
	renderSlots(data)

	if pickerWin.Visible then
		renderPickerList()
	end
end

-- ══════════════════════════════════════════════════════════════════════════
--  ОБРАБОТЧИКИ СОБЫТИЙ
-- ══════════════════════════════════════════════════════════════════════════
confirmBtn.Activated:Connect(function()
	if actionBusy or not selectedSkin or not selectedSkin.CanUpgrade then
		return
	end
	invokeAction("Start", selectedSkin.Uid)
end)

changeSkinBtn.Activated:Connect(function()
	openPicker(pendingSlotIndex)
end)

cancelSelectBtn.Activated:Connect(function()
	selectedSkin = nil
	pendingSlotIndex = nil
	updateConfirmBox()
	if latestData then
		renderSlots(latestData)
	end
end)

pickerClose.Activated:Connect(closePicker)
pickerBackdrop.Activated:Connect(closePicker)

searchInput:GetPropertyChangedSignal("Text"):Connect(function()
	searchQuery = searchInput.Text
	if pickerWin.Visible then
		renderPickerList()
	end
end)

clearSearchBtn.Activated:Connect(function()
	searchInput.Text = ""
	searchQuery = ""
	if pickerWin.Visible then
		renderPickerList()
	end
end)

for id, btn in pairs(sortButtons) do
	btn.Activated:Connect(function()
		pickerSortMode = id
		paintSortControls()
		if pickerWin.Visible then
			renderPickerList()
		end
	end)
end

filterUpgradableBtn.Activated:Connect(function()
	pickerOnlyUpgradable = not pickerOnlyUpgradable
	paintSortControls()
	if pickerWin.Visible then
		renderPickerList()
	end
end)

UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if gameProcessed then
		return
	end
	if input.KeyCode == Enum.KeyCode.Escape and bg.Visible then
		if pickerWin.Visible then
			closePicker()
		else
			closeWindow()
		end
	end
end)

RunService.Heartbeat:Connect(function()
	if not bg.Visible then
		return
	end
	updateTimerVisuals()
end)

local function openUpgrader()
	if bg.Visible then
		return
	end
	closePicker()
	selectedSkin = nil
	pendingSlotIndex = nil
	infoLbl.Text = "Загрузка слотов и инвентаря..."
	infoLbl.TextColor3 = COL.cyan
	updateConfirmBox()
	if latestData then
		balanceBadge.Text = "💰 $" .. formatMoney(latestData.Money)
		renderSlots(latestData)
	end
	updateWindowScales()
	bg.Visible = true
	local ok, data = pcall(function()
		return ActionUpgraderRemote:InvokeServer("Get")
	end)
	if ok and bg.Visible and typeof(data) == "table" then
		render(data)
	end
end
OpenUpgraderRemote.OnClientEvent:Connect(openUpgrader)

closeBtn.Activated:Connect(closeWindow)

-- Начальная покраска кнопок сортировки
paintSortControls()

-- Тонкий контур вокруг модели без заливки. Создаётся только для этого игрока.
do
	local RunLoop = game:GetService("RunService")
	local modelName, promptName = "Zone3_UpgraderFactory", "OpenUpgraderPrompt"
	local color = Color3.fromRGB(88, 214, 255)
	local count, margin = 64, 2
	local zoneRequired = 0
	local inside, center, radius, currentModel = false, nil, 0, nil
	local elapsed = 2
	local ring = Instance.new("Folder")
	ring.Name = "UpgraderContour"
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
	-- Оформление совпадает с надписью копилки; видна только вблизи.
	local label = Instance.new("BillboardGui")
	label.Name = "UpgraderLocalLabel"
	label.Size = UDim2.fromOffset(160, 42)
	label.AlwaysOnTop = true
	label.MaxDistance = 65
	label.Enabled = false
	label.Parent = playerGui
	local title = Instance.new("TextLabel")
	title.Size = UDim2.fromScale(1, 1)
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBlack
	title.Text = "АПГРЕЙДЕР"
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
		-- Скрываем старую табличку только у этого игрока, без изменения сервера.
		local oldLabel = model:FindFirstChild("UpgraderBillboard")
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
		-- Диагональ охватывает даже повёрнутую модель.
		radius = math.sqrt(size.X * size.X + size.Z * size.Z) / 2 + margin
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
		center = Vector3.new(frame.Position.X, ground.Position.Y, frame.Position.Z)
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
				task.spawn(function() if inside then openUpgrader() end end)
			else
				closeWindow()
			end
		end
	end)
end