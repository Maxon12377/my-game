--[[
	UpgraderFactoryClient.lua  («UpgraderfactoryClient»)
	Тип: LocalScript
	Где лежит: StarterPlayer > StarterPlayerScripts (создаёт ScreenGui "UpgraderFactoryGui", DisplayOrder 60)
	Назначение: окно ⚙️ Апгрейдера — 3 слота с живыми таймерами (Heartbeat), список скинов игрока,
	выбор скина → confirm-бокс → Start; у слота кнопки Claim (по готовности) и Cancel (с возвратом).
	Реплики: ReplicatedStorage.UpgraderFactory_Open (RE, сервер→клиент «открой»),
	UpgraderFactory_Action (RF: Get / Start(uid) / Cancel(slotId) / Claim(slotId)).
	Данные из payload: Money, MaxSlots, Slots[{SlotId,StartedAt,Duration,Remaining,Ready,Refund,Item,NextItem}],
	Skins[{Uid,Name,Price,WearShort,CanUpgrade,NextWearShort,NextPrice,Cost30}], Success, Message.
	Парный сервер: scripts/UpgraderFactoryScript.lua.

	[FIX 18] Оформление: иконки скинов (общий атлас ReplicatedStorage.IconsAtlas)
	в строках списка и в занятых слотах, тёмные карточки с UICorner + UIStroke
	по редкости/статусу, подсветка «идёт таймер» / «готово». Механика (30%,
	4 часа, слоты #1–#3, Claim/Cancel, списание) не изменялась.

	[FIX 19] Окно 780×620, главный упор — на крупные картинки скинов:
	большое превью выбранного скина (112 px с подсветкой редкости), слоты #1–#3
	с иконкой 60 px, список — сетка из двух колонок с карточками 86 px и иконкой
	60 px. Картинка ищется так: имя скина в атласе → любой скин того же оружия
	из CasesData → глиф оружия (🔫 / 🎯 / 🗡 / 🧤). Логика не менялась.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local OpenUpgraderRemote = ReplicatedStorage:WaitForChild("UpgraderFactory_Open")
local ActionUpgraderRemote = ReplicatedStorage:WaitForChild("UpgraderFactory_Action")

-- ══════════════════════════════════════════════════════════════════════════
--  [FIX 18] ИКОНКИ СКИНОВ
--  Картинки скинов в проекте лежат в общем атласе ReplicatedStorage.IconsAtlas
--  (13 листов 1024×1024, сетка 6×6). Через него рисует иконки и инвентарь
--  в CaseClient, поэтому здесь используем тот же источник, а не свои ID.
--  Модуль необязателен: если его нет или он упал — окно работает без иконок.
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
	["Ширпотреб"] = Color3.fromRGB(100, 116, 139),
	["Армейское"] = Color3.fromRGB(59, 130, 246),
	["Армейское качество"] = Color3.fromRGB(59, 130, 246),
	["Запрещённое"] = Color3.fromRGB(168, 85, 247),
	["Запрещенное"] = Color3.fromRGB(168, 85, 247),
	["Засекреченное"] = Color3.fromRGB(236, 72, 153),
	["Тайное"] = Color3.fromRGB(239, 68, 68),
	["Нож/Перчатки"] = Color3.fromRGB(245, 158, 11),
	["Нож/перчатки"] = Color3.fromRGB(245, 158, 11),
	["Ножи/перчатки"] = Color3.fromRGB(245, 158, 11),
	["Нож"] = Color3.fromRGB(245, 158, 11),
	["Перчатки"] = Color3.fromRGB(245, 158, 11),
	["Легендарное"] = Color3.fromRGB(239, 68, 68),
	["Эпическое"] = Color3.fromRGB(168, 85, 247),
}
local RARITY_FALLBACK = Color3.fromRGB(90, 102, 128)

local function getItemAccent(item)
	if typeof(item) ~= "table" then
		return RARITY_FALLBACK
	end
	if typeof(item.WearColor) == "Color3" then
		return item.WearColor
	end
	return RARITY_COLORS[item.Rarity] or RARITY_FALLBACK
end

-- ══════════════════════════════════════════════════════════════════════════
--  [FIX 19] ПОИСК КАРТИНКИ СКИНА: три уровня, чтобы вместо буквы была картинка
--   1) точное имя скина в атласе (и по паре «кейс + имя»);
--   2) картинка любого скина того же оружия из CasesData
--      («AK-47 | Rust Coat» -> иконка AK-47 из атласа);
--   3) аккуратный глиф оружия (🔫 / 🎯 / 🗡 / 🧤), если и этого нет.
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

-- «AK-47 | Rust Coat» -> «AK-47»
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

-- Глиф оружия по названию (только для совсем «безымянных» предметов)
local function weaponGlyph(name)
	local n = string.lower(tostring(name or ""))
	if string.find(n, "нож") or string.find(n, "knife") or string.find(n, "karambit")
		or string.find(n, "bayonet") or string.find(n, "daggers") or string.find(n, "talon") then
		return "🗡"
	end
	if string.find(n, "перчат") or string.find(n, "glove") or string.find(n, "wraps") then
		return "🧤"
	end
	if string.find(n, "awp") or string.find(n, "ssg") or string.find(n, "sniper") then
		return "🎯"
	end
	return "🔫"
end

-- Один раз собираем карту «оружие -> спрайт» из CasesData через атлас.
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

-- Ставит картинку скина в ImageLabel. true — картинка есть, false — нет.
local function applySkinIcon(image, item)
	if not image or typeof(item) ~= "table" then
		return false
	end

	local name = tostring(item.Name or "")
	local caseId = item.CaseId

	-- 1) точная картинка скина в атласе
	if IconsAtlas and name ~= "" and name ~= "nil" then
		local ok, applied = pcall(function()
			return IconsAtlas.ApplySkin(image, name, caseId)
				or IconsAtlas.ApplyAny(image, name, caseId)
		end)
		if ok and applied then
			return true
		end
	end

	-- 2) картинка другого скина того же оружия
	buildWeaponSprites()
	local base = weaponBaseName(name)
	if base then
		local sprite = weaponSprites[base]
		if not sprite then
			-- мягкое совпадение: «M4A1» против «M4A1-S», «Desert Eagle» и т.п.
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

-- Тёмная плитка с иконкой скина и обводкой в цвет редкости/статуса.
-- Если картинки нет вообще — глиф оружия и подпись, а не буква.
local function makeSkinIconTile(parent, size, position, item, accent)
	local tile = Instance.new("Frame")
	tile.Name = "SkinIconTile"
	tile.Size = size
	tile.Position = position
	tile.BackgroundColor3 = Color3.fromRGB(13, 17, 26)
	tile.BackgroundTransparency = 0.02
	tile.BorderSizePixel = 0
	tile.ZIndex = 3
	tile.ClipsDescendants = true
	tile.Parent = parent

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, math.max(8, math.floor((size.Y.Offset or 40) * 0.22)))
	corner.Parent = tile

	local stroke = Instance.new("UIStroke")
	stroke.Color = accent or getItemAccent(item)
	stroke.Thickness = 1.5
	stroke.Transparency = 0.1
	stroke.Parent = tile

	local gradient = Instance.new("UIGradient")
	gradient.Color = ColorSequence.new(Color3.fromRGB(32, 40, 58), Color3.fromRGB(12, 16, 24))
	gradient.Rotation = 90
	gradient.Parent = tile

	local image = Instance.new("ImageLabel")
	image.Name = "SkinIcon"
	image.Size = UDim2.new(1, -8, 1, -8)
	image.Position = UDim2.fromOffset(4, 4)
	image.BackgroundTransparency = 1
	image.BorderSizePixel = 0
	image.ScaleType = Enum.ScaleType.Fit
	image.ZIndex = 4
	image.Parent = tile

	if not applySkinIcon(image, item) then
		image.Visible = false
		local glyph = Instance.new("TextLabel")
		glyph.Name = "SkinIconGlyph"
		glyph.Size = UDim2.fromScale(1, 1)
		glyph.BackgroundTransparency = 1
		glyph.Font = Enum.Font.GothamBlack
		glyph.TextScaled = false
		glyph.TextSize = math.max(14, math.floor((size.Y.Offset or 40) * 0.42))
		glyph.TextColor3 = accent or getItemAccent(item)
		glyph.TextTransparency = 0.08
		glyph.Text = weaponGlyph(item and item.Name)
		glyph.ZIndex = 5
		glyph.Parent = tile
	end

	return tile
end

local GLASS = 0.34 -- прозрачность окон

-- ══════════════════════════════════════════════════════════════════════════
--  [FIX 19] Окно 780×620. Раскладка по вертикали:
--    0–52    шапка (название + [X])
--    56–76   подсказка-карточка
--    80–224  БОЛЬШОЕ ПРЕВЬЮ выбранного скина (картинка 112 px)
--    230–250 заголовок слотов
--    252–402 КРУПНЫЕ слоты #1–#3 (картинка 60 px + статус)
--    408–428 заголовок списка
--    430–610 список скинов — сетка 2 колонки, карточки 86 px (картинка 60 px)
--  Вся механика (30%, 4 часа, слоты, Claim/Cancel) не менялась.
-- ══════════════════════════════════════════════════════════════════════════
local WIN_W, WIN_H = 780, 620

local COL = {
	win = Color3.fromRGB(16, 20, 31),
	winTop = Color3.fromRGB(23, 29, 44),
	panel = Color3.fromRGB(19, 24, 36),
	card = Color3.fromRGB(26, 32, 47),
	cardTop = Color3.fromRGB(34, 42, 60),
	cardDeep = Color3.fromRGB(16, 21, 31),
	tile = Color3.fromRGB(13, 17, 26),
	empty = Color3.fromRGB(212, 100, 40),
	text = Color3.fromRGB(245, 248, 255),
	muted = Color3.fromRGB(165, 180, 210),
	dim = Color3.fromRGB(120, 134, 162),
	gold = Color3.fromRGB(245, 185, 45),
	cyan = Color3.fromRGB(115, 225, 255),
	green = Color3.fromRGB(72, 219, 130),
	blue = Color3.fromRGB(95, 195, 255),
	red = Color3.fromRGB(214, 58, 68),
	stroke = Color3.fromRGB(70, 82, 110),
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
	s.Parent = obj
	return s
end

local function addGradient(obj, top, bottom)
	local g = Instance.new("UIGradient")
	g.Color = ColorSequence.new(top, bottom)
	g.Rotation = 90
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

local gui = Instance.new("ScreenGui")
gui.Name = "UpgraderFactoryGui"
gui.ResetOnSpawn = false
gui.DisplayOrder = 60
gui.Parent = playerGui

-- ── затемнение ─────────────────────────────────────────────────────────────
local bg = Instance.new("Frame")
bg.Name = "UpgraderBackdrop"
bg.Size = UDim2.fromScale(1, 1)
bg.BackgroundColor3 = Color3.fromRGB(6, 9, 15)
bg.BackgroundTransparency = 0.45
bg.BorderSizePixel = 0
bg.Active = true
bg.Visible = false
bg.Parent = gui

-- ── окно ───────────────────────────────────────────────────────────────────
local win = Instance.new("Frame")
win.Name = "UpgraderWindow"
win.AnchorPoint = Vector2.new(0.5, 0.5)
win.Position = UDim2.fromScale(0.5, 0.5)
win.Size = UDim2.fromOffset(WIN_W, WIN_H)
win.BackgroundColor3 = COL.win
win.BackgroundTransparency = GLASS
win.BorderSizePixel = 0
win.Parent = bg
addCorner(win, 18)
addStroke(win, COL.gold, 2, 0.04)
addGradient(win, COL.winTop, Color3.fromRGB(11, 14, 22))

-- ── шапка ──────────────────────────────────────────────────────────────────
local topBar = Instance.new("Frame")
topBar.Name = "TopBar"
topBar.Size = UDim2.new(1, 0, 0, 52)
topBar.BackgroundColor3 = COL.winTop
topBar.BackgroundTransparency = 0.08
topBar.BorderSizePixel = 0
topBar.Parent = win
addCorner(topBar, 18)
addGradient(topBar, Color3.fromRGB(28, 35, 51), Color3.fromRGB(18, 23, 34))

local topLine = Instance.new("Frame")
topLine.Size = UDim2.new(1, -36, 0, 2)
topLine.Position = UDim2.new(0, 18, 1, -2)
topLine.BackgroundColor3 = COL.gold
topLine.BackgroundTransparency = 0.45
topLine.BorderSizePixel = 0
topLine.Parent = topBar

local header = Instance.new("TextLabel")
header.Name = "Title"
header.Size = UDim2.new(1, -120, 1, 0)
header.Position = UDim2.new(0, 18, 0, 0)
header.BackgroundTransparency = 1
header.Font = Enum.Font.GothamBlack
header.TextSize = 19
header.TextXAlignment = Enum.TextXAlignment.Left
header.TextColor3 = COL.gold
header.Text = "⚙️ Апгрейдер • 30% • 4Ч"
header.Parent = topBar

local closeBtn = Instance.new("TextButton")
closeBtn.Name = "CloseButton"
closeBtn.AnchorPoint = Vector2.new(1, 0.5)
closeBtn.Size = UDim2.fromOffset(36, 36)
closeBtn.Position = UDim2.new(1, -14, 0.5, 0)
closeBtn.BackgroundColor3 = COL.red
closeBtn.BorderSizePixel = 0
closeBtn.Font = Enum.Font.GothamBlack
closeBtn.TextSize = 18
closeBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
closeBtn.Text = "X"
closeBtn.Parent = topBar
addCorner(closeBtn, 10)
addStroke(closeBtn, Color3.fromRGB(255, 130, 138), 1, 0.1)

-- ── подсказка ──────────────────────────────────────────────────────────────
local infoLbl = Instance.new("TextLabel")
infoLbl.Name = "Hint"
infoLbl.Size = UDim2.new(1, -36, 0, 20)
infoLbl.Position = UDim2.new(0, 18, 0, 56)
infoLbl.BackgroundColor3 = Color3.fromRGB(20, 26, 40)
infoLbl.BackgroundTransparency = 0.08
infoLbl.BorderSizePixel = 0
infoLbl.Font = Enum.Font.GothamBold
infoLbl.TextSize = 12
infoLbl.TextXAlignment = Enum.TextXAlignment.Left
infoLbl.TextTruncate = Enum.TextTruncate.AtEnd
infoLbl.TextColor3 = COL.cyan
infoLbl.Text = "Нажми на скин в списке ниже, чтобы посмотреть стоимость и подтвердить апгрейд."
infoLbl.ZIndex = 2
infoLbl.Parent = win
addCorner(infoLbl, 9)
addStroke(infoLbl, Color3.fromRGB(70, 150, 200), 1.2, 0.25)
do
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 10)
	pad.PaddingRight = UDim.new(0, 10)
	pad.Parent = infoLbl
end

-- ── БОЛЬШОЕ ПРЕВЬЮ ВЫБРАННОГО СКИНА ───────────────────────────────────────
local confirmBox = Instance.new("Frame")
confirmBox.Name = "PreviewCard"
confirmBox.Size = UDim2.new(1, -36, 0, 144)
confirmBox.Position = UDim2.new(0, 18, 0, 80)
confirmBox.BackgroundColor3 = COL.card
confirmBox.BackgroundTransparency = 0.04
confirmBox.BorderSizePixel = 0
confirmBox.Visible = true
confirmBox.Parent = win
addCorner(confirmBox, 14)
addGradient(confirmBox, Color3.fromRGB(30, 37, 54), Color3.fromRGB(16, 21, 31))
local confirmStroke = addStroke(confirmBox, COL.stroke, 1.4, 0.3)

local previewGlow = Instance.new("Frame")
previewGlow.Name = "PreviewGlow"
previewGlow.Size = UDim2.fromOffset(126, 126)
previewGlow.Position = UDim2.fromOffset(9, 9)
previewGlow.BackgroundColor3 = RARITY_FALLBACK
previewGlow.BackgroundTransparency = 0.82
previewGlow.BorderSizePixel = 0
previewGlow.ZIndex = 2
previewGlow.Parent = confirmBox
addCorner(previewGlow, 20)

local previewTile = Instance.new("Frame")
previewTile.Name = "PreviewTile"
previewTile.Size = UDim2.fromOffset(112, 112)
previewTile.Position = UDim2.fromOffset(16, 16)
previewTile.BackgroundColor3 = COL.tile
previewTile.BorderSizePixel = 0
previewTile.ClipsDescendants = true
previewTile.ZIndex = 3
previewTile.Parent = confirmBox
addCorner(previewTile, 14)
local previewStroke = addStroke(previewTile, RARITY_FALLBACK, 2, 0.05)
addGradient(previewTile, Color3.fromRGB(32, 40, 58), Color3.fromRGB(10, 13, 20))

local previewImage = Instance.new("ImageLabel")
previewImage.Name = "PreviewImage"
previewImage.Size = UDim2.new(1, -12, 1, -12)
previewImage.Position = UDim2.fromOffset(6, 6)
previewImage.BackgroundTransparency = 1
previewImage.BorderSizePixel = 0
previewImage.ScaleType = Enum.ScaleType.Fit
previewImage.ZIndex = 4
previewImage.Parent = previewTile

local previewGlyph = Instance.new("TextLabel")
previewGlyph.Name = "PreviewGlyph"
previewGlyph.Size = UDim2.new(1, 0, 1, -22)
previewGlyph.Position = UDim2.fromOffset(0, 4)
previewGlyph.BackgroundTransparency = 1
previewGlyph.Font = Enum.Font.GothamBlack
previewGlyph.TextSize = 42
previewGlyph.TextTransparency = 0.06
previewGlyph.Text = ""
previewGlyph.Visible = false
previewGlyph.ZIndex = 4
previewGlyph.Parent = previewTile

local previewGlyphName = Instance.new("TextLabel")
previewGlyphName.Name = "PreviewGlyphName"
previewGlyphName.Size = UDim2.new(1, -10, 0, 16)
previewGlyphName.Position = UDim2.new(0, 5, 1, -20)
previewGlyphName.BackgroundTransparency = 1
previewGlyphName.Font = Enum.Font.GothamBold
previewGlyphName.TextSize = 10
previewGlyphName.TextColor3 = COL.muted
previewGlyphName.TextTruncate = Enum.TextTruncate.AtEnd
previewGlyphName.Text = ""
previewGlyphName.Visible = false
previewGlyphName.ZIndex = 5
previewGlyphName.Parent = previewTile

local cfTitle = Instance.new("TextLabel")
cfTitle.Name = "PreviewName"
cfTitle.Size = UDim2.new(1, -310, 0, 24)
cfTitle.Position = UDim2.new(0, 140, 0, 10)
cfTitle.BackgroundTransparency = 1
cfTitle.Font = Enum.Font.GothamBlack
cfTitle.TextSize = 17
cfTitle.TextXAlignment = Enum.TextXAlignment.Left
cfTitle.TextTruncate = Enum.TextTruncate.AtEnd
cfTitle.TextColor3 = COL.text
cfTitle.Text = ""
cfTitle.ZIndex = 3
cfTitle.Parent = confirmBox

local cfWear = Instance.new("TextLabel")
cfWear.Name = "PreviewWear"
cfWear.Size = UDim2.new(1, -310, 0, 18)
cfWear.Position = UDim2.new(0, 140, 0, 34)
cfWear.BackgroundTransparency = 1
cfWear.Font = Enum.Font.GothamBold
cfWear.TextSize = 12
cfWear.TextXAlignment = Enum.TextXAlignment.Left
cfWear.TextTruncate = Enum.TextTruncate.AtEnd
cfWear.TextColor3 = COL.cyan
cfWear.Text = ""
cfWear.ZIndex = 3
cfWear.Parent = confirmBox

local cfDetails = Instance.new("TextLabel")
cfDetails.Name = "PreviewDetails"
cfDetails.Size = UDim2.new(1, -310, 0, 74)
cfDetails.Position = UDim2.new(0, 140, 0, 56)
cfDetails.BackgroundTransparency = 1
cfDetails.Font = Enum.Font.GothamBold
cfDetails.TextSize = 12
cfDetails.TextXAlignment = Enum.TextXAlignment.Left
cfDetails.TextYAlignment = Enum.TextYAlignment.Top
cfDetails.TextWrapped = true
cfDetails.TextColor3 = Color3.fromRGB(255, 212, 95)
cfDetails.Text = ""
cfDetails.ZIndex = 3
cfDetails.Parent = confirmBox

local confirmBtn = Instance.new("TextButton")
confirmBtn.Name = "ConfirmUpgrade"
confirmBtn.Size = UDim2.fromOffset(150, 42)
confirmBtn.Position = UDim2.new(1, -164, 0, 24)
confirmBtn.BackgroundColor3 = Color3.fromRGB(45, 188, 102)
confirmBtn.BorderSizePixel = 0
confirmBtn.Font = Enum.Font.GothamBlack
confirmBtn.TextSize = 12
confirmBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
confirmBtn.Text = "ПОДТВЕРДИТЬ"
confirmBtn.ZIndex = 3
confirmBtn.Parent = confirmBox
addCorner(confirmBtn, 11)
addStroke(confirmBtn, Color3.fromRGB(120, 240, 170), 1.2, 0.15)
addGradient(confirmBtn, Color3.fromRGB(58, 208, 118), Color3.fromRGB(32, 150, 80))

local cancelSelectBtn = Instance.new("TextButton")
cancelSelectBtn.Name = "CancelSelection"
cancelSelectBtn.Size = UDim2.fromOffset(150, 34)
cancelSelectBtn.Position = UDim2.new(1, -164, 0, 74)
cancelSelectBtn.BackgroundColor3 = Color3.fromRGB(56, 64, 84)
cancelSelectBtn.BorderSizePixel = 0
cancelSelectBtn.Font = Enum.Font.GothamBold
cancelSelectBtn.TextSize = 12
cancelSelectBtn.TextColor3 = Color3.fromRGB(235, 240, 250)
cancelSelectBtn.Text = "ОТМЕНА"
cancelSelectBtn.ZIndex = 3
cancelSelectBtn.Parent = confirmBox
addCorner(cancelSelectBtn, 11)
addStroke(cancelSelectBtn, Color3.fromRGB(110, 122, 150), 1.1, 0.35)

-- состояние «ничего не выбрано»
local previewPlaceholder = Instance.new("Frame")
previewPlaceholder.Name = "PreviewPlaceholder"
previewPlaceholder.Size = UDim2.fromScale(1, 1)
previewPlaceholder.BackgroundTransparency = 1
previewPlaceholder.Visible = true
previewPlaceholder.ZIndex = 2
previewPlaceholder.Parent = confirmBox

local placeholderGlyph = Instance.new("TextLabel")
placeholderGlyph.Size = UDim2.fromOffset(112, 112)
placeholderGlyph.Position = UDim2.fromOffset(16, 16)
placeholderGlyph.BackgroundColor3 = COL.tile
placeholderGlyph.BackgroundTransparency = 0.25
placeholderGlyph.BorderSizePixel = 0
placeholderGlyph.Font = Enum.Font.GothamBlack
placeholderGlyph.TextSize = 38
placeholderGlyph.TextColor3 = Color3.fromRGB(96, 110, 138)
placeholderGlyph.Text = "🎯"
placeholderGlyph.ZIndex = 3
placeholderGlyph.Parent = previewPlaceholder
addCorner(placeholderGlyph, 14)
addStroke(placeholderGlyph, COL.stroke, 1.4, 0.5)

local placeholderText = Instance.new("TextLabel")
placeholderText.Size = UDim2.new(1, -320, 0, 60)
placeholderText.Position = UDim2.new(0, 140, 0.5, -30)
placeholderText.BackgroundTransparency = 1
placeholderText.Font = Enum.Font.GothamBold
placeholderText.TextSize = 13
placeholderText.TextXAlignment = Enum.TextXAlignment.Left
placeholderText.TextYAlignment = Enum.TextYAlignment.Center
placeholderText.TextWrapped = true
placeholderText.TextColor3 = Color3.fromRGB(140, 156, 186)
placeholderText.Text = "Скин не выбран.\nВыбери карточку в списке ниже — здесь появится большое превью, качество и цена до/после апгрейда."
placeholderText.ZIndex = 3
placeholderText.Parent = previewPlaceholder

-- ── СЛОТЫ ──────────────────────────────────────────────────────────────────
local slotsLbl = Instance.new("TextLabel")
slotsLbl.Name = "SlotsTitle"
slotsLbl.Size = UDim2.new(1, -36, 0, 20)
slotsLbl.Position = UDim2.new(0, 18, 0, 230)
slotsLbl.BackgroundTransparency = 1
slotsLbl.Font = Enum.Font.GothamBold
slotsLbl.TextSize = 12
slotsLbl.TextXAlignment = Enum.TextXAlignment.Left
slotsLbl.TextColor3 = Color3.fromRGB(255, 210, 95)
slotsLbl.Text = "СЛОТЫ ⚙️ АПГРЕЙДЕРА"
slotsLbl.Parent = win

local slotsRow = Instance.new("Frame")
slotsRow.Name = "SlotsRow"
slotsRow.Size = UDim2.new(1, -36, 0, 150)
slotsRow.Position = UDim2.new(0, 18, 0, 252)
slotsRow.BackgroundTransparency = 1
slotsRow.Parent = win

-- ── СПИСОК СКИНОВ ──────────────────────────────────────────────────────────
local listHeaderLbl = Instance.new("TextLabel")
listHeaderLbl.Name = "ListTitle"
listHeaderLbl.Size = UDim2.new(1, -36, 0, 20)
listHeaderLbl.Position = UDim2.new(0, 18, 0, 408)
listHeaderLbl.BackgroundTransparency = 1
listHeaderLbl.Font = Enum.Font.GothamBold
listHeaderLbl.TextSize = 12
listHeaderLbl.TextXAlignment = Enum.TextXAlignment.Left
listHeaderLbl.TextColor3 = COL.muted
listHeaderLbl.Text = "ВЫБЕРИ СКИН ДЛЯ АПГРЕЙДА"
listHeaderLbl.Parent = win

local listBox = Instance.new("ScrollingFrame")
listBox.Name = "SkinList"
listBox.Size = UDim2.new(1, -36, 1, -440)
listBox.Position = UDim2.new(0, 18, 0, 430)
listBox.BackgroundColor3 = COL.panel
listBox.BackgroundTransparency = 0.25
listBox.BorderSizePixel = 0
listBox.ScrollBarThickness = 5
listBox.ScrollBarImageTransparency = 0.35
listBox.CanvasSize = UDim2.new(0, 0, 0, 0)
listBox.Parent = win
addCorner(listBox, 12)
addStroke(listBox, Color3.fromRGB(58, 70, 96), 1.1, 0.5)

do
	local listPad = Instance.new("UIPadding")
	listPad.PaddingTop = UDim.new(0, 6)
	listPad.PaddingBottom = UDim.new(0, 6)
	listPad.PaddingLeft = UDim.new(0, 6)
	listPad.PaddingRight = UDim.new(0, 6)
	listPad.Parent = listBox
end

-- [FIX 19] список — сетка 2 колонки: карточки вдвое крупнее прежних строк
local listLayout = Instance.new("UIGridLayout")
listLayout.Name = "SkinGrid"
listLayout.CellSize = UDim2.new(0.5, -7, 0, 86)
listLayout.CellPadding = UDim2.new(0, 6, 0, 6)
listLayout.SortOrder = Enum.SortOrder.LayoutOrder
listLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
listLayout.Parent = listBox

local latestData = nil
local selectedSkin = nil
local timers = {}

local function fmtTime(sec)
	sec = math.max(0, math.ceil(sec))
	local h = math.floor(sec / 3600)
	local m = math.floor((sec % 3600) / 60)
	local s = sec % 60
	return string.format("%02d:%02d:%02d", h, m, s)
end

-- Большая картинка в превью + цвет подсветки по редкости
local function setPreview(item)
	if not item then
		return
	end
	local accent = getItemAccent(item)
	previewStroke.Color = accent
	previewGlow.BackgroundColor3 = accent
	previewGlow.BackgroundTransparency = 0.82
	confirmStroke.Color = accent
	confirmStroke.Transparency = 0.45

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
	if not selectedSkin or not selectedSkin.CanUpgrade then
		-- карточка остаётся на месте: показываем состояние «скин не выбран»
		confirmBox.Visible = true
		previewPlaceholder.Visible = true
		previewGlow.Visible = false
		previewTile.Visible = false
		cfTitle.Visible = false
		cfWear.Visible = false
		cfDetails.Visible = false
		confirmBtn.Visible = false
		cancelSelectBtn.Visible = false
		confirmStroke.Color = COL.stroke
		confirmStroke.Transparency = 0.3
		return
	end

	confirmBox.Visible = true
	previewPlaceholder.Visible = false
	previewGlow.Visible = true
	previewTile.Visible = true
	cfTitle.Visible = true
	cfWear.Visible = true
	cfDetails.Visible = true
	confirmBtn.Visible = true
	cancelSelectBtn.Visible = true

	local wear = tostring(selectedSkin.WearShort or "?")
	local nextWear = tostring(selectedSkin.NextWearShort or "FN")
	cfTitle.Text = tostring(selectedSkin.Name or "Скин")
	cfWear.Text = "Качество: " .. wear .. "  →  " .. nextWear
	cfDetails.Text = string.format(
		"Цена: $%s  →  ~$%s\nАпгрейд (30%%): $%s   •   Время: 4ч",
		formatMoney(selectedSkin.Price),
		formatMoney(selectedSkin.NextPrice),
		formatMoney(selectedSkin.Cost30)
	)
	setPreview(selectedSkin)
end

local function closeWindow()
	selectedSkin = nil
	confirmBox.Visible = false
	bg.Visible = false
end

local function render(data)
	if typeof(data) ~= "table" then
		return
	end
	latestData = data
	table.clear(timers)

	if data.Message and data.Message ~= "" then
		infoLbl.Text = data.Message
		infoLbl.TextColor3 = data.Success and Color3.fromRGB(110, 255, 165) or Color3.fromRGB(255, 110, 110)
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
		end
	end
	updateConfirmBox()

	for _, c in ipairs(slotsRow:GetChildren()) do
		c:Destroy()
	end
	for _, c in ipairs(listBox:GetChildren()) do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end

	local slots = data.Slots or {}
	local maxSlots = tonumber(data.MaxSlots) or 3
	slotsLbl.Text = string.format(
		"СЛОТЫ ⚙️ АПГРЕЙДЕРА (%d / %d)   •   Баланс: $%s",
		#slots, maxSlots, formatMoney(data.Money)
	)

	local innerW = WIN_W - 36
	local gap = 8
	local w = math.floor((innerW - gap * (maxSlots - 1)) / maxSlots)

	for i = 1, maxSlots do
		local s = slots[i]
		local statusColor = COL.stroke
		local statusTransparency = 0.55
		if s then
			statusColor = s.Ready and COL.green or COL.gold
			statusTransparency = s.Ready and 0.05 or 0.15
		end

		local card = Instance.new("Frame")
		card.Name = "SlotCard" .. tostring(i)
		card.Size = UDim2.new(0, w, 1, 0)
		card.Position = UDim2.new(0, (i - 1) * (w + gap), 0, 0)
		card.BackgroundColor3 = s and COL.card or COL.cardDeep
		card.BorderSizePixel = 0
		card.ClipsDescendants = true
		card.Parent = slotsRow
		addCorner(card, 13)
		addGradient(card, s and COL.cardTop or Color3.fromRGB(23, 28, 42), COL.cardDeep)
		local slotStroke = addStroke(card, statusColor, 1.6, statusTransparency)

		if not s then
			-- ── пустой слот ──
			local plusTile = Instance.new("Frame")
			plusTile.Size = UDim2.fromOffset(60, 60)
			plusTile.Position = UDim2.fromOffset(10, 10)
			plusTile.BackgroundColor3 = COL.tile
			plusTile.BackgroundTransparency = 0.35
			plusTile.BorderSizePixel = 0
			plusTile.Parent = card
			addCorner(plusTile, 12)
			addStroke(plusTile, COL.stroke, 1.3, 0.55)

			local plus = Instance.new("TextLabel")
			plus.Size = UDim2.fromScale(1, 1)
			plus.BackgroundTransparency = 1
			plus.Font = Enum.Font.GothamBlack
			plus.TextSize = 28
			plus.TextColor3 = Color3.fromRGB(110, 124, 152)
			plus.Text = "+"
			plus.Parent = plusTile

			local nm = makeLabel(card, "SlotEmptyName", UDim2.new(1, -88, 0, 18), UDim2.fromOffset(78, 12), 13, COL.muted, true)
			nm.Text = "СЛОТ #" .. tostring(i)

			local st = makeLabel(card, "SlotEmptyState", UDim2.new(1, -88, 0, 16), UDim2.fromOffset(78, 32), 11, Color3.fromRGB(110, 124, 152), false)
			st.Text = "СВОБОДЕН"

			local hint = makeLabel(card, "SlotEmptyHint", UDim2.new(1, -20, 0, 16), UDim2.fromOffset(10, 78), 10.5, Color3.fromRGB(120, 134, 162), false)
			hint.Text = "Выбери скин и нажми «ПОДТВЕРДИТЬ»"
			hint.TextTruncate = Enum.TextTruncate.AtEnd
		else
			-- ── занятый слот ──
			local item = s.Item or {}
			local nextItem = s.NextItem or item
			local refund = tonumber(s.Refund) or 0
			local accent = getItemAccent(item)

			makeSkinIconTile(card, UDim2.fromOffset(60, 60), UDim2.fromOffset(10, 10), item, accent)

			local nLbl = makeLabel(card, "SlotName", UDim2.new(1, -88, 0, 18), UDim2.fromOffset(78, 10), 12.5, COL.text, true)
			nLbl.Text = tostring(item.Name or "Скин")
			nLbl.TextTruncate = Enum.TextTruncate.AtEnd

			local qLbl = makeLabel(card, "SlotWear", UDim2.new(1, -88, 0, 15), UDim2.fromOffset(78, 29), 11, COL.cyan, true)
			qLbl.Text = tostring(item.WearShort or "?") .. "  →  " .. tostring(nextItem.WearShort or "FN")
			qLbl.TextTruncate = Enum.TextTruncate.AtEnd

			local rLbl = makeLabel(card, "SlotRarity", UDim2.new(1, -88, 0, 14), UDim2.fromOffset(78, 46), 10, accent, false)
			rLbl.Text = tostring(item.Rarity or "—")
			rLbl.TextTruncate = Enum.TextTruncate.AtEnd

			local tLbl = makeLabel(card, "SlotTimer", UDim2.new(1, -20, 0, 18), UDim2.fromOffset(10, 78), 12.5, Color3.fromRGB(255, 210, 95), true)
			tLbl.Text = "00:00:00"

			local mainBtn = Instance.new("TextButton")
			mainBtn.Name = "SlotMain"
			mainBtn.Size = UDim2.new(1, -20, 0, 24)
			mainBtn.Position = UDim2.fromOffset(10, 100)
			mainBtn.BorderSizePixel = 0
			mainBtn.Font = Enum.Font.GothamBlack
			mainBtn.TextSize = 11
			mainBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
			mainBtn.Text = ""
			mainBtn.Parent = card
			addCorner(mainBtn, 8)

			local cancelBtn = Instance.new("TextButton")
			cancelBtn.Name = "SlotCancel"
			cancelBtn.Size = UDim2.new(1, -20, 0, 18)
			cancelBtn.Position = UDim2.fromOffset(10, 128)
			cancelBtn.BackgroundColor3 = Color3.fromRGB(165, 52, 62)
			cancelBtn.BorderSizePixel = 0
			cancelBtn.Font = Enum.Font.GothamBold
			cancelBtn.TextSize = 10
			cancelBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
			cancelBtn.Text = "ОТМЕНИТЬ (+$" .. tostring(refund) .. ")"
			cancelBtn.Parent = card
			addCorner(cancelBtn, 7)
			addStroke(cancelBtn, Color3.fromRGB(220, 120, 128), 1, 0.45)

			local endAt = (tonumber(s.StartedAt) or os.time()) + (tonumber(s.Duration) or 14400)
			table.insert(timers, {
				Label = tLbl,
				MainBtn = mainBtn,
				CancelBtn = cancelBtn,
				EndAt = endAt,
				Stroke = slotStroke,
			})

			mainBtn.MouseButton1Click:Connect(function()
				if os.time() < endAt then
					return
				end
				render(ActionUpgraderRemote:InvokeServer("Claim", s.SlotId))
			end)

			cancelBtn.MouseButton1Click:Connect(function()
				if os.time() >= endAt then
					return
				end
				render(ActionUpgraderRemote:InvokeServer("Cancel", s.SlotId))
			end)
		end
	end

	-- ── карточки скинов (сетка 2 колонки) ──
	local order = 0
	for _, skin in ipairs(data.Skins or {}) do
		order += 1
		local isSelected = selectedSkin and selectedSkin.Uid == skin.Uid
		local accent = getItemAccent(skin)

		local card = Instance.new("TextButton")
		card.Name = "SkinCard_" .. tostring(skin.Uid or order)
		card.Size = UDim2.new(1, 0, 0, 86)
		card.BackgroundColor3 = isSelected and Color3.fromRGB(36, 48, 74) or COL.card
		card.BorderSizePixel = 0
		card.Text = ""
		card.AutoButtonColor = false
		card.LayoutOrder = order
		card.ClipsDescendants = true
		card.Parent = listBox
		addCorner(card, 12)
		addGradient(
			card,
			isSelected and Color3.fromRGB(46, 60, 90) or COL.cardTop,
			COL.cardDeep
		)
		local cardStroke
		if isSelected then
			cardStroke = addStroke(card, COL.blue, 2, 0)
		elseif skin.CanUpgrade then
			cardStroke = addStroke(card, accent, 1.3, 0.4)
		else
			cardStroke = addStroke(card, COL.stroke, 1.1, 0.6)
		end

		-- [FIX 19] крупная иконка скина
		makeSkinIconTile(card, UDim2.fromOffset(60, 60), UDim2.fromOffset(10, 13), skin, accent)

		local title = makeLabel(card, "SkinName", UDim2.new(1, -230, 0, 18), UDim2.fromOffset(78, 12), 12.5, COL.text, true)
		title.Text = tostring(skin.Name or "")
		title.TextTruncate = Enum.TextTruncate.AtEnd

		local sub = makeLabel(card, "SkinInfo", UDim2.new(1, -230, 0, 16), UDim2.fromOffset(78, 33), 10.5, COL.muted, false)
		if skin.CanUpgrade then
			sub.Text = string.format(
				"%s → %s   •   $%s → $%s   •   30%%: $%s",
				tostring(skin.WearShort or "?"),
				tostring(skin.NextWearShort or "FN"),
				formatMoney(skin.Price),
				formatMoney(skin.NextPrice),
				formatMoney(skin.Cost30)
			)
		else
			sub.TextColor3 = Color3.fromRGB(120, 200, 150)
			sub.Text = tostring(skin.WearShort or "FN") .. " — максимальное качество"
		end
		sub.TextTruncate = Enum.TextTruncate.AtEnd

		local badge = Instance.new("TextLabel")
		badge.Name = "SkinBadge"
		badge.Size = UDim2.fromOffset(128, 30)
		badge.Position = UDim2.new(1, -138, 0.5, -15)
		badge.BackgroundColor3 = skin.CanUpgrade
			and (isSelected and Color3.fromRGB(58, 130, 225) or Color3.fromRGB(45, 54, 78))
			or Color3.fromRGB(55, 60, 75)
		badge.BorderSizePixel = 0
		badge.Font = Enum.Font.GothamBlack
		badge.TextSize = 10.5
		badge.TextColor3 = Color3.fromRGB(255, 255, 255)
		badge.TextTruncate = Enum.TextTruncate.AtEnd
		if skin.CanUpgrade then
			badge.Text = isSelected and "ВЫБРАНО" or ("ВЫБРАТЬ $%s"):format(formatMoney(skin.Cost30))
		else
			badge.Text = "УЖЕ FN"
		end
		badge.Parent = card
		addCorner(badge, 9)
		addStroke(
			badge,
			skin.CanUpgrade and (isSelected and Color3.fromRGB(150, 210, 255) or Color3.fromRGB(110, 140, 200))
				or Color3.fromRGB(110, 120, 140),
			1.1,
			isSelected and 0.05 or 0.5
		)

		if skin.CanUpgrade then
			card.MouseButton1Click:Connect(function()
				selectedSkin = skin
				updateConfirmBox()
				if latestData then
					render(latestData)
				end
			end)
		end
	end

	listBox.CanvasSize = UDim2.new(0, 0, 0, listLayout.AbsoluteContentSize.Y + 16)
end

confirmBtn.MouseButton1Click:Connect(function()
	if not selectedSkin or not selectedSkin.CanUpgrade then
		return
	end
	local uid = selectedSkin.Uid
	selectedSkin = nil
	confirmBox.Visible = false
	render(ActionUpgraderRemote:InvokeServer("Start", uid))
end)

cancelSelectBtn.MouseButton1Click:Connect(function()
	selectedSkin = nil
	confirmBox.Visible = false
	if latestData then
		render(latestData)
	end
end)

RunService.Heartbeat:Connect(function()
	if not bg.Visible then
		return
	end
	local now = os.time()
	for _, t in ipairs(timers) do
		local rem = math.max(0, t.EndAt - now)
		if rem > 0 then
			t.Label.Text = "⏳ " .. fmtTime(rem)
			t.Label.TextColor3 = Color3.fromRGB(255, 210, 95)
			t.MainBtn.BackgroundColor3 = Color3.fromRGB(68, 76, 98)
			t.MainBtn.Text = "ИДЁТ АПГРЕЙД"
			t.CancelBtn.Visible = true
			-- [FIX 18] пока идёт таймер — янтарная обводка карточки
			if t.Stroke then
				t.Stroke.Color = Color3.fromRGB(245, 185, 45)
				t.Stroke.Transparency = 0.15
			end
		else
			t.Label.Text = "✅ ГОТОВО"
			t.Label.TextColor3 = Color3.fromRGB(110, 255, 165)
			t.MainBtn.BackgroundColor3 = Color3.fromRGB(45, 188, 102)
			t.MainBtn.Text = "ЗАБРАТЬ СКИН"
			t.CancelBtn.Visible = false
			-- и готов — зелёная
			if t.Stroke then
				t.Stroke.Color = Color3.fromRGB(72, 219, 130)
				t.Stroke.Transparency = 0.05
			end
		end
	end
end)

local function openUpgrader()
	if bg.Visible then return end
	bg.Visible = true
	selectedSkin = nil
	confirmBox.Visible = false
	local ok, data = pcall(function() return ActionUpgraderRemote:InvokeServer("Get") end)
	if ok and bg.Visible then render(data) end
end
OpenUpgraderRemote.OnClientEvent:Connect(openUpgrader)

closeBtn.MouseButton1Click:Connect(closeWindow)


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
