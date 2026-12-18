--[[
	LoadingScreen.client.luau (ReplicatedFirst > LocalScript)
	Аккуратный экран загрузки в едином зимнем стиле проекта (UITheme / SettingsClient).
	- Показывается мгновенно при входе (ReplicatedFirst:RemoveDefaultLoadingScreen).
	- Не блокирует вход навсегда: жёсткие таймауты на каждом этапе + глобальный watchdog
	  + кнопка «Продолжить» при долгой загрузке.
	- Этапы:
	  1) Готовность клиента/игры (game:IsLoaded).
	  2) Синхронизация серверных данных (PlayerDataLoaded, SettingsLoaded, ZoneStateBound).
	  3) Выборочная батчевая предзагрузка ключевых UI/кейсовых иконок, атласов и коротких SFX
	     через ContentProvider:PreloadAsync (в pcall с таймаутами).
	  4) Мягкий фоновый прогрев вторичных атласов скинов уже ПОСЛЕ закрытия экрана.
	- Полная локализация RU / UK / EN (синхронизируется с Setting_Language и даёт сменить язык прямо на экране).
	- Безопасность: ResetOnSpawn = false, DisplayOrder = 1000, защита от дубликатов,
	  NoAutoIcon + _LocSkipTree, чистая отмена всех твинов и подключений при закрытии.
]]

local ContentProvider = game:GetService("ContentProvider")
local LocalizationService = game:GetService("LocalizationService")
local Players = game:GetService("Players")
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

-- Снимаем стандартный серый экран Roblox сразу при старте
pcall(function()
	ReplicatedFirst:RemoveDefaultLoadingScreen()
end)

local player = Players.LocalPlayer
if not player then
	local waited = 0
	while not Players.LocalPlayer and waited < 5 do
		waited += task.wait(0.05)
	end
	player = Players.LocalPlayer
end
if not player then
	return
end

-- Защита от повторного запуска в той же сессии
if player:GetAttribute("_LoadingScreenCompleted") == true then
	return
end

local playerGui = player:FindFirstChildOfClass("PlayerGui") or player:WaitForChild("PlayerGui", 10)
if not playerGui then
	player:SetAttribute("_LoadingScreenCompleted", true)
	return
end

local GUI_NAME = "GameLoadingScreenGui"
local existingGui = playerGui:FindFirstChild(GUI_NAME)
if existingGui then
	existingGui:Destroy()
end

-- ── Конфигурация таймаутов и этапов ──────────────────────────────────────────
local MIN_DISPLAY_SECONDS = 1.15   -- чтобы экран не мигал на 1 кадр при быстром входе
local GAME_LOAD_TIMEOUT = 6.0      -- ожидание game:IsLoaded()
local DATA_TIMEOUT = 10.0          -- ожидание PlayerDataLoaded
local SETTINGS_TIMEOUT = 6.0       -- ожидание SettingsLoaded
local ZONE_TIMEOUT = 4.5           -- мягкое ожидание ZoneStateBound (после данных)
local DATA_SETTLE_DELAY = 0.15     -- короткая пауза для репликации leaderstats/выбранного кейса
local PRELOAD_TOTAL_TIMEOUT = 7.5  -- общий бюджет на ключевые батчи
local PRELOAD_BATCH_TIMEOUT = 2.8  -- максимум на один батч ContentProvider:PreloadAsync
local SKIP_SHOW_AFTER = 6.5        -- когда показать кнопку «Продолжить» на медленном соединении
local HARD_MAX_TOTAL_SECONDS = 18.0 -- жёсткий watchdog: экран гарантированно закроется
local FADE_DURATION = 0.45

-- ── Самостоятельная локализация RU / UK / EN (работает с кадра 0 до репликации модулей) ──
local function normalizeLang(code)
	local s = string.lower(tostring(code or ""))
	local p2 = string.sub(s, 1, 2)
	if p2 == "ru" then return "ru" end
	if p2 == "uk" or p2 == "ua" then return "uk" end
	if p2 == "en" then return "en" end
	return "ru"
end

local function detectInitialLang()
	local attr = player:GetAttribute("Setting_Language")
	if typeof(attr) == "string" and attr ~= "" then
		return normalizeLang(attr)
	end
	local ok, locale = pcall(function()
		return LocalizationService.RobloxLocaleId
	end)
	if ok and typeof(locale) == "string" and locale ~= "" then
		return normalizeLang(locale)
	end
	return "ru"
end

local STRINGS = {
	ru = {
		title = "ЗИМНИЙ СИМУЛЯТОР КЕЙСОВ",
		subtitle = "Подготавливаем профиль, интерфейс и награды",
		chipData = "Данные",
		chipSettings = "Настройки",
		chipAssets = "Ассеты",
		stInit = "Подключение к серверу…",
		stData = "Загрузка профиля и инвентаря…",
		stSettings = "Синхронизация языка и настроек…",
		stAssets = "Предзагрузка иконок и звуков (%d/%d)…",
		stAssetsStart = "Предзагрузка интерфейса и кейсов…",
		stFinishing = "Почти готово…",
		stReady = "Готово! Добро пожаловать",
		stTimeout = "Вход без задержки…",
		skipBtn = "Продолжить →",
		tips = {
			"Совет: открывай бесплатные кейсы каждый час и каждый день!",
			"Совет: новые зоны повышают удачу на редкий дроп.",
			"Совет: выполняй задания Батл-Пасса, чтобы забирать награды.",
			"Совет: есть идея? Подойди к доске «ДАЙ ИДЕЮ!» в лобби.",
		},
	},
	uk = {
		title = "ЗИМОВИЙ СИМУЛЯТОР КЕЙСІВ",
		subtitle = "Готуємо профіль, інтерфейс і нагороди",
		chipData = "Дані",
		chipSettings = "Налаштування",
		chipAssets = "Асети",
		stInit = "Підключення до сервера…",
		stData = "Завантаження профілю та інвентарю…",
		stSettings = "Синхронізація мови та налаштувань…",
		stAssets = "Попереднє завантаження іконок і звуків (%d/%d)…",
		stAssetsStart = "Завантаження інтерфейсу та кейсів…",
		stFinishing = "Майже готово…",
		stReady = "Готово! Ласкаво просимо",
		stTimeout = "Вхід без затримки…",
		skipBtn = "Продовжити →",
		tips = {
			"Порада: відкривай безкоштовні кейси щогодини та щодня!",
			"Порада: нові зони підвищують удачу на рідкісний дроп.",
			"Порада: виконуй завдання Батл-Пасу, щоб забирати нагороди.",
			"Порада: маєш ідею? Підійди до дошки «ДАЙ ІДЕЮ!» у лобі.",
		},
	},
	en = {
		title = "WINTER CASE SIMULATOR",
		subtitle = "Preparing your profile, UI and rewards",
		chipData = "Data",
		chipSettings = "Settings",
		chipAssets = "Assets",
		stInit = "Connecting to server…",
		stData = "Loading profile and inventory…",
		stSettings = "Syncing language and settings…",
		stAssets = "Preloading icons and sounds (%d/%d)…",
		stAssetsStart = "Preloading UI and cases…",
		stFinishing = "Almost ready…",
		stReady = "Ready! Welcome",
		stTimeout = "Entering now…",
		skipBtn = "Continue →",
		tips = {
			"Tip: open free cases every hour and every day!",
			"Tip: unlocking new zones boosts your drop luck.",
			"Tip: complete Battle Pass quests to claim rewards.",
			"Tip: got an idea? Visit the \"SHARE AN IDEA!\" board in the lobby.",
		},
	},
}

local currentLang = detectInitialLang()
local userPickedLang = false
local userPickedAt = 0

local function tr(key, ...)
	local pack = STRINGS[currentLang] or STRINGS.ru
	local val = pack[key] or STRINGS.ru[key] or key
	local argc = select("#", ...)
	if argc > 0 and typeof(val) == "string" then
		local ok, res = pcall(string.format, val, ...)
		if ok then return res end
	end
	return val
end

-- ── Ключевые ассеты проекта (выборочно, без попытки качать всю карту) ────────
local function isValidAssetId(id)
	return typeof(id) == "string"
		and id ~= "rbxassetid://0"
		and string.match(id, "^rbxassetid://%d+$") ~= nil
end

local function buildCoreBatches()
	-- Динамически подхватываем актуальные ID из конфигов, если они уже доступны
	local bpAtlasId = "rbxassetid://124429212853954"
	local mysteryIcon = "rbxassetid://104199196070625"
	local bpMod = ReplicatedStorage:FindFirstChild("BattlePassAtlasConfig")
	if bpMod and bpMod:IsA("ModuleScript") then
		local ok, res = pcall(require, bpMod)
		if ok and typeof(res) == "table" and isValidAssetId(res.BATTLE_PASS_ATLAS_ID) then
			bpAtlasId = res.BATTLE_PASS_ATLAS_ID
		end
	end
	local ultraMod = ReplicatedStorage:FindFirstChild("UltraSkinsConfig")
	if ultraMod and ultraMod:IsA("ModuleScript") then
		local ok, res = pcall(require, ultraMod)
		if ok and typeof(res) == "table" and isValidAssetId(res.MYSTERY_ICON) then
			mysteryIcon = res.MYSTERY_ICON
		end
	end

	return {
		-- Батч 1: иконки бокового меню (видны сразу после входа)
		{
			{ kind = "image", id = "rbxassetid://96793225755412" }, -- Cases
			{ kind = "image", id = "rbxassetid://76942269879479" }, -- Inventory
			{ kind = "image", id = "rbxassetid://96255152185249" }, -- Auction
			{ kind = "image", id = "rbxassetid://97059517788564" }, -- Shop
			{ kind = "image", id = "rbxassetid://109154591060685" }, -- Trade
		},
		-- Батч 2: ключевые атласы кейсов
		{
			{ kind = "image", id = "rbxassetid://134770841372850" }, -- IconsAtlas SHEETS[1] (Кейсы 1–36)
			{ kind = "image", id = "rbxassetid://106762302778654" }, -- IconsAtlas SHEETS[2] (Кейсы 37–41 + скины)
			{ kind = "image", id = "rbxassetid://132333352246777" }, -- NEW_CASE_SHEETS[1]
			{ kind = "image", id = "rbxassetid://125710162719737" }, -- NEW_CASE_SHEETS[2]
		},
		-- Батч 3: атласы дропа, кристаллов, mystery и Батл-Пасса
		{
			{ kind = "image", id = "rbxassetid://91004448513446" }, -- DROP_ATLAS_ID (монеты/дроп)
			{ kind = "image", id = "rbxassetid://139636852862759" }, -- иконка кристалла/HUD
			{ kind = "image", id = "rbxassetid://76795207636031" }, -- CaseClient UI atlas
			{ kind = "image", id = mysteryIcon },
			{ kind = "image", id = bpAtlasId },
		},
		-- Батч 4: короткие ключевые UI/кейсовые звуки
		{
			{ kind = "sound", id = "rbxassetid://5852470908" },      -- ButtonTap
			{ kind = "sound", id = "rbxassetid://134329097481839" }, -- CaseTick
			{ kind = "sound", id = "rbxassetid://137872392480008" }, -- WindowClose
		},
	}
end

-- Вторичный мягкий прогрев атласов скинов (только ПОСЛЕ закрытия загрузочного экрана!)
local SECONDARY_SKIN_SHEETS = {
	"rbxassetid://132613655168958",
	"rbxassetid://118714566016167",
	"rbxassetid://89501232823790",
	"rbxassetid://107869366477776",
	"rbxassetid://101666198251738",
	"rbxassetid://89323446926111",
	"rbxassetid://104361979260863",
	"rbxassetid://119384941739513",
	"rbxassetid://101468450393321",
	"rbxassetid://119891842316817",
	"rbxassetid://103285224192104",
	"rbxassetid://96913303357421",
	"rbxassetid://91261411319962",
	"rbxassetid://75454216735960",
	"rbxassetid://72998408348324",
}

-- ── Палитра и шрифты (в едином стиле UITheme + SettingsClient) ───────────────
local FONT_BOLD = Enum.Font.GothamBold
local FONT_MED = Enum.Font.GothamMedium

local C = {
	bgTop = Color3.fromRGB(5, 12, 27),
	bgMid = Color3.fromRGB(9, 24, 46),
	bgBot = Color3.fromRGB(4, 11, 25),
	card = Color3.fromRGB(8, 17, 32),
	cardDeep = Color3.fromRGB(7, 14, 27),
	cyan = Color3.fromRGB(103, 232, 249),
	amber = Color3.fromRGB(255, 194, 62),
	orange = Color3.fromRGB(255, 134, 48),
	green = Color3.fromRGB(52, 211, 153),
	text = Color3.fromRGB(246, 250, 255),
	muted = Color3.fromRGB(190, 207, 228),
	track = Color3.fromRGB(23, 39, 64),
	chipBg = Color3.fromRGB(17, 32, 54),
	chipStroke = Color3.fromRGB(74, 105, 145),
	pillBg = Color3.fromRGB(11, 25, 45),
}

local function addCorner(inst, r)
	local u = Instance.new("UICorner")
	u.CornerRadius = UDim.new(0, r)
	u.Parent = inst
	return u
end

local function addStroke(inst, color, thickness, transparency)
	local s = Instance.new("UIStroke")
	s.Color = color
	s.Thickness = thickness or 1.2
	s.Transparency = transparency or 0
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = inst
	return s
end

-- ── Состояние для безопасной очистки ──────────────────────────────────────────
local conns = {}
local tweens = {}
local cleaned = false
local finished = false
local skipRequested = false
local startClock = os.clock()
local tipIndex = 1
local currentStatusKey = "stInit"
local currentStatusArgs = nil
local preloadFolder = nil
local lastProgress = 0

local function trackConn(c)
	if c then table.insert(conns, c) end
	return c
end

local function trackTween(tw)
	if tw then
		table.insert(tweens, tw)
	end
	return tw
end

-- ── Построение UI без CanvasGroup: текст и векторные элементы рендерятся напрямую ──
local screenGui = Instance.new("ScreenGui")
screenGui.Name = GUI_NAME
screenGui.ResetOnSpawn = false
screenGui.IgnoreGuiInset = true
screenGui.DisplayOrder = 1000
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
-- Отключаем автоматическую подмену иконок и автоперевод из сторонних клиентских скриптов
screenGui:SetAttribute("NoAutoIcon", true)
screenGui:SetAttribute("_LocSkipTree", true)
screenGui.Parent = playerGui

local canvas = Instance.new("Frame")
canvas.Name = "RootCanvas"
canvas.Size = UDim2.fromScale(1, 1)
canvas.BackgroundTransparency = 1
canvas.BorderSizePixel = 0
canvas.Parent = screenGui

local backdrop = Instance.new("Frame")
backdrop.Name = "Backdrop"
backdrop.Size = UDim2.fromScale(1, 1)
backdrop.BackgroundColor3 = C.bgMid
backdrop.BorderSizePixel = 0
backdrop.Active = true -- поглощает случайные клики до готовности HUD; снимается при закрытии
backdrop.Parent = canvas

local bgGrad = Instance.new("UIGradient")
bgGrad.Rotation = 135
bgGrad.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0, C.bgTop),
	ColorSequenceKeypoint.new(0.5, C.bgMid),
	ColorSequenceKeypoint.new(1, C.bgBot),
})
bgGrad.Parent = backdrop

-- Атмосферный зимний фон: мягкие северные сияния без BlurEffect и внешних текстур.
-- UIGradient с плавно затухающими краями сохраняет чёткий силуэт карточки и не даёт фону выглядеть плоским.
local auroraA = Instance.new("Frame")
auroraA.Name = "AuroraTeal"
auroraA.AnchorPoint = Vector2.new(0.5, 0.5)
auroraA.Position = UDim2.new(0.5, 0, 0.27, 0)
auroraA.Size = UDim2.new(1.2, 0, 0, 220)
auroraA.Rotation = -13
auroraA.BackgroundColor3 = Color3.new(1, 1, 1)
auroraA.BackgroundTransparency = 0.18
auroraA.BorderSizePixel = 0
auroraA.ZIndex = 1
auroraA.Parent = backdrop
local auroraAGrad = Instance.new("UIGradient")
auroraAGrad.Rotation = 90
auroraAGrad.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(18, 76, 111)),
	ColorSequenceKeypoint.new(0.38, Color3.fromRGB(23, 132, 145)),
	ColorSequenceKeypoint.new(0.68, Color3.fromRGB(38, 104, 131)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(13, 44, 87)),
})
auroraAGrad.Transparency = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 1),
	NumberSequenceKeypoint.new(0.2, 0.94),
	NumberSequenceKeypoint.new(0.5, 0.74),
	NumberSequenceKeypoint.new(0.8, 0.94),
	NumberSequenceKeypoint.new(1, 1),
})
auroraAGrad.Parent = auroraA

local auroraB = Instance.new("Frame")
auroraB.Name = "AuroraBlue"
auroraB.AnchorPoint = Vector2.new(0.5, 0.5)
auroraB.Position = UDim2.new(0.48, 0, 0.43, 0)
auroraB.Size = UDim2.new(1.1, 0, 0, 150)
auroraB.Rotation = 10
auroraB.BackgroundColor3 = Color3.new(1, 1, 1)
auroraB.BackgroundTransparency = 0.2
auroraB.BorderSizePixel = 0
auroraB.ZIndex = 1
auroraB.Parent = backdrop
local auroraBGrad = Instance.new("UIGradient")
auroraBGrad.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(30, 64, 140)),
	ColorSequenceKeypoint.new(0.5, Color3.fromRGB(26, 105, 125)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(23, 47, 110)),
})
auroraBGrad.Rotation = 90
auroraBGrad.Transparency = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 1),
	NumberSequenceKeypoint.new(0.22, 0.97),
	NumberSequenceKeypoint.new(0.5, 0.84),
	NumberSequenceKeypoint.new(0.78, 0.97),
	NumberSequenceKeypoint.new(1, 1),
})
auroraBGrad.Parent = auroraB

local glowTop = Instance.new("Frame")
glowTop.Name = "NorthGlow"
glowTop.AnchorPoint = Vector2.new(0.5, 0.5)
glowTop.Position = UDim2.new(0.12, 0, 0.16, 0)
glowTop.Size = UDim2.fromOffset(560, 560)
glowTop.BackgroundColor3 = Color3.fromRGB(24, 133, 164)
glowTop.BackgroundTransparency = 0.94
glowTop.BorderSizePixel = 0
glowTop.ZIndex = 1
glowTop.Parent = backdrop
addCorner(glowTop, 280)
local glowTopGrad = Instance.new("UIGradient")
glowTopGrad.Rotation = 45
glowTopGrad.Transparency = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 0.45),
	NumberSequenceKeypoint.new(0.5, 0.96),
	NumberSequenceKeypoint.new(1, 0.45),
})
glowTopGrad.Parent = glowTop

local glowBot = Instance.new("Frame")
glowBot.Name = "IceGlow"
glowBot.AnchorPoint = Vector2.new(0.5, 0.5)
glowBot.Position = UDim2.new(0.92, 0, 0.92, 0)
glowBot.Size = UDim2.fromOffset(500, 500)
glowBot.BackgroundColor3 = Color3.fromRGB(38, 91, 158)
glowBot.BackgroundTransparency = 0.95
glowBot.BorderSizePixel = 0
glowBot.ZIndex = 1
glowBot.Parent = backdrop
addCorner(glowBot, 250)
local glowBotGrad = Instance.new("UIGradient")
glowBotGrad.Rotation = 135
glowBotGrad.Transparency = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 0.45),
	NumberSequenceKeypoint.new(0.5, 0.97),
	NumberSequenceKeypoint.new(1, 0.45),
})
glowBotGrad.Parent = glowBot

-- Лёгкий фоновый снегопад (учитывает Setting_SnowEnabled)
local snowLayer = Instance.new("Frame")
snowLayer.Name = "SnowLayer"
snowLayer.Size = UDim2.fromScale(1, 1)
snowLayer.BackgroundTransparency = 1
snowLayer.ClipsDescendants = true
snowLayer.ZIndex = 2
snowLayer.Parent = backdrop

local snowflakes = {}
local rng = Random.new()
for i = 1, 30 do
	local sz = rng:NextInteger(2, 5)
	local dot = Instance.new("Frame")
	dot.Size = UDim2.fromOffset(sz, sz)
	dot.BackgroundColor3 = Color3.fromRGB(230, 247, 255)
	dot.BackgroundTransparency = rng:NextNumber(0.28, 0.66)
	dot.BorderSizePixel = 0
	dot.ZIndex = 2
	dot.Position = UDim2.fromScale(rng:NextNumber(0, 1), rng:NextNumber(0, 1))
	dot.Parent = snowLayer
	addCorner(dot, sz)
	table.insert(snowflakes, {
		obj = dot,
		x = rng:NextNumber(0, 1),
		y = rng:NextNumber(0, 1),
		speed = rng:NextNumber(0.035, 0.085),
		drift = rng:NextNumber(-0.012, 0.012),
		phase = rng:NextNumber(0, math.pi * 2),
	})
end
snowLayer.Visible = (player:GetAttribute("Setting_SnowEnabled") ~= false)

-- Верхний правый переключатель языка RU / UK / EN
local langBar = Instance.new("Frame")
langBar.Name = "LanguageBar"
langBar.AnchorPoint = Vector2.new(1, 0)
langBar.Position = UDim2.new(1, -20, 0, 20)
langBar.Size = UDim2.fromOffset(152, 34)
langBar.BackgroundColor3 = C.pillBg
langBar.BackgroundTransparency = 0.15
langBar.BorderSizePixel = 0
langBar.ZIndex = 10
langBar.Parent = backdrop
addCorner(langBar, 17)
addStroke(langBar, C.chipStroke, 1.2, 0.1)
local langPad = Instance.new("UIPadding")
langPad.PaddingLeft = UDim.new(0, 4)
langPad.PaddingRight = UDim.new(0, 4)
langPad.PaddingTop = UDim.new(0, 3)
langPad.PaddingBottom = UDim.new(0, 3)
langPad.Parent = langBar

local langLayout = Instance.new("UIListLayout")
langLayout.FillDirection = Enum.FillDirection.Horizontal
langLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
langLayout.VerticalAlignment = Enum.VerticalAlignment.Center
langLayout.Padding = UDim.new(0, 4)
langLayout.Parent = langBar

local langButtons = {}
local langButtonStrokes = {}
local applyLocalization -- forward declaration

local languagePersistRunning = false
local languagePersistVersion = 0
local function persistPickedLanguage(_lang)
	languagePersistVersion += 1
	if languagePersistRunning then return end
	languagePersistRunning = true
	task.spawn(function()
		local settingsWaited = 0
		while not cleaned and player.Parent == Players
			and player:GetAttribute("SettingsLoaded") ~= true and settingsWaited < 8 do
			settingsWaited += task.wait(0.15)
		end
		if cleaned or player.Parent ~= Players or not userPickedLang then
			languagePersistRunning = false
			return
		end

		local remote = ReplicatedStorage:FindFirstChild("PlayerSettingsRequest")
			or ReplicatedStorage:WaitForChild("PlayerSettingsRequest", 4)
		if not remote or not remote:IsA("RemoteFunction") then
			languagePersistRunning = false
			return
		end

		-- Сериализуем вызовы: при быстрых кликах сервер получает только последний выбор,
		-- поэтому старый ответ/запрос не может откатить язык в настройках профиля.
		local sentVersion = 0
		while not cleaned and player.Parent == Players do
			local version = languagePersistVersion
			if version == sentVersion then break end
			sentVersion = version
			local chosenLang = currentLang
			pcall(function()
				remote:InvokeServer("Set", "Language", chosenLang)
			end)
			if languagePersistVersion == sentVersion then break end
		end
		languagePersistRunning = false
	end)
end

for _, info in ipairs({
	{ code = "ru", label = "RU" },
	{ code = "uk", label = "UK" },
	{ code = "en", label = "EN" },
	}) do
	local btn = Instance.new("TextButton")
	btn.Name = "Lang_" .. string.upper(info.code)
	btn.Size = UDim2.fromOffset(44, 26)
	btn.BackgroundColor3 = C.track
	btn.BackgroundTransparency = 1
	btn.BorderSizePixel = 0
	btn.AutoButtonColor = false
	btn.Font = FONT_BOLD
	btn.TextSize = 13
	btn.TextScaled = true
	btn.Text = info.label
	btn.TextColor3 = C.muted
	btn.ZIndex = 11
	btn.Parent = langBar
	local langTextConstraint = Instance.new("UITextSizeConstraint")
	langTextConstraint.MinTextSize = 10
	langTextConstraint.MaxTextSize = 13
	langTextConstraint.Parent = btn
	addCorner(btn, 13)
	local btnStroke = addStroke(btn, C.cyan, 1, 1)
	langButtons[info.code] = btn
	langButtonStrokes[info.code] = btnStroke

	trackConn(btn.MouseButton1Click:Connect(function()
		if finished or cleaned then return end
		userPickedLang = true
		userPickedAt = os.clock()
		currentLang = info.code
		player:SetAttribute("Setting_Language", info.code)
		if applyLocalization then
			applyLocalization()
		end
		persistPickedLanguage(info.code)
	end))
end

-- Центральная карточка загрузки с отдельной чёткой тенью для отделения от сияющего фона.
local cardShadow = Instance.new("Frame")
cardShadow.Name = "LoadingCardShadow"
cardShadow.AnchorPoint = Vector2.new(0.5, 0.5)
cardShadow.Position = UDim2.new(0.5, 0, 0.5, 8)
cardShadow.Size = UDim2.new(0.88, 12, 0, 324)
cardShadow.BackgroundColor3 = Color3.fromRGB(0, 5, 15)
cardShadow.BackgroundTransparency = 0.22
cardShadow.BorderSizePixel = 0
cardShadow.ZIndex = 4
cardShadow.Parent = backdrop
addCorner(cardShadow, 24)

local card = Instance.new("Frame")
card.Name = "LoadingCard"
card.AnchorPoint = Vector2.new(0.5, 0.5)
card.Position = UDim2.fromScale(0.5, 0.5)
card.Size = UDim2.new(0.88, 0, 0, 316)
card.BackgroundColor3 = C.card
card.BackgroundTransparency = 0.015
card.BorderSizePixel = 0
card.ZIndex = 5
card.Parent = backdrop
addCorner(card, 20)

local cardSizeConstraint = Instance.new("UISizeConstraint")
cardSizeConstraint.MinSize = Vector2.new(280, 290)
cardSizeConstraint.MaxSize = Vector2.new(540, 340)
cardSizeConstraint.Parent = card

local cardScale = Instance.new("UIScale")
cardScale.Scale = 1
cardScale.Parent = card

local function updateCardScale()
	local camera = workspace.CurrentCamera
	if not camera then return end
	local viewport = camera.ViewportSize
	if viewport.X <= 0 or viewport.Y <= 0 then return end
	local fit = math.min(viewport.X / 340, viewport.Y / 370, 1)
	cardScale.Scale = math.clamp(fit, 0.78, 1)
end
updateCardScale()
local viewportConn = nil
local function bindViewport(camera)
	if viewportConn then
		viewportConn:Disconnect()
		viewportConn = nil
	end
	if camera then
		viewportConn = camera:GetPropertyChangedSignal("ViewportSize"):Connect(updateCardScale)
		updateCardScale()
	end
end
bindViewport(workspace.CurrentCamera)
trackConn(workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
	bindViewport(workspace.CurrentCamera)
end))

local cardGrad = Instance.new("UIGradient")
cardGrad.Rotation = 90
cardGrad.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0, C.card),
	ColorSequenceKeypoint.new(1, C.cardDeep),
})
cardGrad.Parent = card

local cardStroke = addStroke(card, C.cyan, 1.8, 0.04)
local strokeGrad = Instance.new("UIGradient")
strokeGrad.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0, C.cyan),
	ColorSequenceKeypoint.new(0.5, C.amber),
	ColorSequenceKeypoint.new(1, C.cyan),
})
strokeGrad.Parent = cardStroke

local cardPad = Instance.new("UIPadding")
cardPad.PaddingTop = UDim.new(0, 22)
cardPad.PaddingBottom = UDim.new(0, 20)
cardPad.PaddingLeft = UDim.new(0, 24)
cardPad.PaddingRight = UDim.new(0, 24)
cardPad.Parent = card

-- Верхняя эмблема (мягкое вращающееся кольцо + иконка кейса)
local crestWrap = Instance.new("Frame")
crestWrap.Name = "Crest"
crestWrap.AnchorPoint = Vector2.new(0.5, 0)
crestWrap.Position = UDim2.new(0.5, 0, 0, 0)
crestWrap.Size = UDim2.fromOffset(66, 66)
crestWrap.BackgroundColor3 = Color3.fromRGB(22, 38, 62)
crestWrap.BorderSizePixel = 0
crestWrap.ZIndex = 6
crestWrap.Parent = card
addCorner(crestWrap, 33)

local crestRing = Instance.new("UIStroke")
crestRing.Color = C.amber
crestRing.Thickness = 2
crestRing.Transparency = 0.08
crestRing.Parent = crestWrap

local crestRingGrad = Instance.new("UIGradient")
crestRingGrad.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0, C.amber),
	ColorSequenceKeypoint.new(0.5, C.cyan),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(24, 42, 68)),
})
crestRingGrad.Parent = crestRing

-- Векторная эмблема кейса: только нативные Frames/UIStroke, без низкоразрешённых растровых картинок.
local crestHandle = Instance.new("Frame")
crestHandle.Name = "CaseHandle"
crestHandle.AnchorPoint = Vector2.new(0.5, 0)
crestHandle.Position = UDim2.new(0.5, 0, 0, 12)
crestHandle.Size = UDim2.fromOffset(14, 8)
crestHandle.BackgroundColor3 = Color3.fromRGB(24, 39, 59)
crestHandle.BorderSizePixel = 0
crestHandle.ZIndex = 8
crestHandle.Parent = crestWrap
addCorner(crestHandle, 4)
addStroke(crestHandle, C.amber, 1.4, 0.08)

local crestLid = Instance.new("Frame")
crestLid.Name = "CaseLid"
crestLid.AnchorPoint = Vector2.new(0.5, 0)
crestLid.Position = UDim2.new(0.5, 0, 0, 20)
crestLid.Size = UDim2.fromOffset(34, 9)
crestLid.BackgroundColor3 = Color3.fromRGB(42, 54, 72)
crestLid.BorderSizePixel = 0
crestLid.ZIndex = 9
crestLid.Parent = crestWrap
addCorner(crestLid, 3)
addStroke(crestLid, C.amber, 1.4, 0.04)

local crestBody = Instance.new("Frame")
crestBody.Name = "CaseBody"
crestBody.AnchorPoint = Vector2.new(0.5, 0)
crestBody.Position = UDim2.new(0.5, 0, 0, 27)
crestBody.Size = UDim2.fromOffset(38, 19)
crestBody.BackgroundColor3 = Color3.fromRGB(31, 44, 61)
crestBody.BorderSizePixel = 0
crestBody.ZIndex = 9
crestBody.Parent = crestWrap
addCorner(crestBody, 4)
addStroke(crestBody, C.amber, 1.5, 0.04)

local crestPanel = Instance.new("Frame")
crestPanel.Name = "CaseFrontPanel"
crestPanel.AnchorPoint = Vector2.new(0.5, 0.5)
crestPanel.Position = UDim2.fromScale(0.5, 0.5)
crestPanel.Size = UDim2.fromOffset(13, 11)
crestPanel.BackgroundColor3 = Color3.fromRGB(49, 65, 83)
crestPanel.BorderSizePixel = 0
crestPanel.ZIndex = 10
crestPanel.Parent = crestBody
addCorner(crestPanel, 2)
addStroke(crestPanel, C.cyan, 1, 0.12)

local crestLock = Instance.new("Frame")
crestLock.Name = "CaseLock"
crestLock.AnchorPoint = Vector2.new(0.5, 0.5)
crestLock.Position = UDim2.fromScale(0.5, 0.5)
crestLock.Size = UDim2.fromOffset(4, 6)
crestLock.BackgroundColor3 = C.amber
crestLock.BorderSizePixel = 0
crestLock.ZIndex = 11
crestLock.Parent = crestPanel
addCorner(crestLock, 1)

-- Заголовок и подзаголовок
local titleLbl = Instance.new("TextLabel")
titleLbl.Name = "Title"
titleLbl.Position = UDim2.new(0, 0, 0, 76)
titleLbl.Size = UDim2.new(1, 0, 0, 28)
titleLbl.BackgroundTransparency = 1
titleLbl.Font = FONT_BOLD
titleLbl.TextSize = 24
titleLbl.TextScaled = true
titleLbl.TextColor3 = C.text
titleLbl.TextWrapped = false
titleLbl.ZIndex = 6
titleLbl.Parent = card

local titleConstraint = Instance.new("UITextSizeConstraint")
titleConstraint.MinTextSize = 14
titleConstraint.MaxTextSize = 24
titleConstraint.Parent = titleLbl

local subLbl = Instance.new("TextLabel")
subLbl.Name = "Subtitle"
subLbl.Position = UDim2.new(0, 0, 0, 106)
subLbl.Size = UDim2.new(1, 0, 0, 20)
subLbl.BackgroundTransparency = 1
subLbl.Font = FONT_MED
subLbl.TextSize = 14
subLbl.TextScaled = true
subLbl.TextColor3 = Color3.fromRGB(218, 231, 246)
subLbl.TextWrapped = false
subLbl.ZIndex = 6
subLbl.Parent = card

local subConstraint = Instance.new("UITextSizeConstraint")
subConstraint.MinTextSize = 10
subConstraint.MaxTextSize = 14
subConstraint.Parent = subLbl

-- Три индикатора этапов: Данные / Настройки / Ассеты
local chipsRow = Instance.new("Frame")
chipsRow.Name = "StageChips"
chipsRow.Position = UDim2.new(0, 0, 0, 138)
chipsRow.Size = UDim2.new(1, 0, 0, 26)
chipsRow.BackgroundTransparency = 1
chipsRow.ZIndex = 6
chipsRow.Parent = card

local chipsLayout = Instance.new("UIListLayout")
chipsLayout.FillDirection = Enum.FillDirection.Horizontal
chipsLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
chipsLayout.VerticalAlignment = Enum.VerticalAlignment.Center
chipsLayout.Padding = UDim.new(0, 8)
chipsLayout.Parent = chipsRow

local function makeChip(name)
	local f = Instance.new("Frame")
	f.Name = name
	f.Size = UDim2.new(0.31, 0, 1, 0)
	f.BackgroundColor3 = C.chipBg
	f.BorderSizePixel = 0
	f.ZIndex = 6
	f.Parent = chipsRow
	addCorner(f, 13)
	local st = addStroke(f, C.chipStroke, 1, 0.3)

	local lbl = Instance.new("TextLabel")
	lbl.Size = UDim2.new(1, -10, 1, 0)
	lbl.Position = UDim2.fromOffset(5, 0)
	lbl.BackgroundTransparency = 1
	lbl.Font = FONT_BOLD
	lbl.TextSize = 12
	lbl.TextScaled = true
	lbl.TextColor3 = C.muted
	lbl.ZIndex = 7
	lbl.Parent = f

	local lc = Instance.new("UITextSizeConstraint")
	lc.MinTextSize = 9
	lc.MaxTextSize = 12
	lc.Parent = lbl

	return { frame = f, stroke = st, label = lbl, state = "idle", key = name }
end

local chipData = makeChip("chipData")
local chipSettings = makeChip("chipSettings")
local chipAssets = makeChip("chipAssets")
local allChips = { chipAssets, chipData, chipSettings }

local function refreshChip(chip)
	local base = tr(chip.key)
	if chip.state == "done" then
		chip.label.Text = "✓ " .. base
		chip.label.TextColor3 = C.green
		chip.stroke.Color = C.green
		chip.stroke.Transparency = 0.25
		chip.frame.BackgroundColor3 = Color3.fromRGB(16, 48, 42)
	elseif chip.state == "active" then
		chip.label.Text = "• " .. base
		chip.label.TextColor3 = C.amber
		chip.stroke.Color = C.amber
		chip.stroke.Transparency = 0.2
		chip.frame.BackgroundColor3 = Color3.fromRGB(42, 38, 22)
	elseif chip.state == "warn" then
		chip.label.Text = "~ " .. base
		chip.label.TextColor3 = C.cyan
		chip.stroke.Color = C.cyan
		chip.stroke.Transparency = 0.35
		chip.frame.BackgroundColor3 = Color3.fromRGB(20, 40, 56)
	else
		chip.label.Text = base
		chip.label.TextColor3 = C.muted
		chip.stroke.Color = C.chipStroke
		chip.stroke.Transparency = 0.4
		chip.frame.BackgroundColor3 = C.chipBg
	end
end

-- Строка статуса и проценты
local statusRow = Instance.new("Frame")
statusRow.Position = UDim2.new(0, 0, 0, 178)
statusRow.Size = UDim2.new(1, 0, 0, 20)
statusRow.BackgroundTransparency = 1
statusRow.ZIndex = 6
statusRow.Parent = card

local statusLbl = Instance.new("TextLabel")
statusLbl.Name = "Status"
statusLbl.Size = UDim2.new(1, -54, 1, 0)
statusLbl.BackgroundTransparency = 1
statusLbl.Font = FONT_MED
statusLbl.TextSize = 14
statusLbl.TextScaled = true
statusLbl.TextXAlignment = Enum.TextXAlignment.Left
statusLbl.TextColor3 = C.text
statusLbl.TextWrapped = false
statusLbl.ZIndex = 6
statusLbl.Parent = statusRow

local statusConstraint = Instance.new("UITextSizeConstraint")
statusConstraint.MinTextSize = 9
statusConstraint.MaxTextSize = 14
statusConstraint.Parent = statusLbl

local percentLbl = Instance.new("TextLabel")
percentLbl.Name = "Percent"
percentLbl.AnchorPoint = Vector2.new(1, 0)
percentLbl.Position = UDim2.fromScale(1, 0)
percentLbl.Size = UDim2.fromOffset(48, 20)
percentLbl.BackgroundTransparency = 1
percentLbl.Font = FONT_BOLD
percentLbl.TextSize = 14
percentLbl.TextXAlignment = Enum.TextXAlignment.Right
percentLbl.TextColor3 = C.amber
percentLbl.Text = "0%"
percentLbl.ZIndex = 6
percentLbl.Parent = statusRow

-- Полоса прогресса с плавным бликом
local barTrack = Instance.new("Frame")
barTrack.Name = "ProgressTrack"
barTrack.Position = UDim2.new(0, 0, 0, 204)
barTrack.Size = UDim2.new(1, 0, 0, 12)
barTrack.BackgroundColor3 = C.track
barTrack.BorderSizePixel = 0
barTrack.ClipsDescendants = true
barTrack.ZIndex = 6
barTrack.Parent = card
addCorner(barTrack, 6)
addStroke(barTrack, C.chipStroke, 1, 0.45)

local barFill = Instance.new("Frame")
barFill.Name = "Fill"
barFill.Size = UDim2.new(0, 0, 1, 0)
barFill.BackgroundColor3 = Color3.new(1, 1, 1)
barFill.BorderSizePixel = 0
barFill.ClipsDescendants = true
barFill.ZIndex = 7
barFill.Parent = barTrack
addCorner(barFill, 6)

local barGrad = Instance.new("UIGradient")
barGrad.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0, C.orange),
	ColorSequenceKeypoint.new(0.55, C.amber),
	ColorSequenceKeypoint.new(1, C.cyan),
})
barGrad.Parent = barFill

local barSheen = Instance.new("Frame")
barSheen.Size = UDim2.new(0.28, 0, 1, 0)
barSheen.Position = UDim2.new(-0.3, 0, 0, 0)
barSheen.BackgroundColor3 = Color3.new(1, 1, 1)
barSheen.BackgroundTransparency = 0.65
barSheen.BorderSizePixel = 0
barSheen.ZIndex = 8
barSheen.Parent = barFill

-- Совет внизу карточки
local tipLbl = Instance.new("TextLabel")
tipLbl.Name = "Tip"
tipLbl.Position = UDim2.new(0, 0, 0, 232)
tipLbl.Size = UDim2.new(1, 0, 0, 32)
tipLbl.BackgroundTransparency = 1
tipLbl.Font = FONT_MED
tipLbl.TextSize = 13
tipLbl.TextWrapped = true
tipLbl.TextColor3 = Color3.fromRGB(218, 230, 245)
tipLbl.TextXAlignment = Enum.TextXAlignment.Center
tipLbl.TextYAlignment = Enum.TextYAlignment.Center
tipLbl.ZIndex = 6
tipLbl.Parent = card
local tipConstraint = Instance.new("UITextSizeConstraint")
tipConstraint.MinTextSize = 10
tipConstraint.MaxTextSize = 13
tipConstraint.Parent = tipLbl
local tipPad = Instance.new("UIPadding")
tipPad.PaddingLeft = UDim.new(0, 6)
tipPad.PaddingRight = UDim.new(0, 6)
tipPad.Parent = tipLbl

-- Кнопка «Продолжить» (появляется только при долгой загрузке после SKIP_SHOW_AFTER)
local skipBtn = Instance.new("TextButton")
skipBtn.Name = "SkipButton"
skipBtn.AnchorPoint = Vector2.new(0.5, 1)
skipBtn.Position = UDim2.new(0.5, 0, 1, -26)
skipBtn.Size = UDim2.fromOffset(168, 36)
skipBtn.BackgroundColor3 = Color3.fromRGB(28, 46, 72)
skipBtn.BackgroundTransparency = 1
skipBtn.TextTransparency = 1
skipBtn.BorderSizePixel = 0
skipBtn.Font = FONT_BOLD
skipBtn.TextSize = 13
skipBtn.TextColor3 = C.text
skipBtn.AutoButtonColor = false
skipBtn.Visible = false
skipBtn.ZIndex = 10
skipBtn.Parent = backdrop
addCorner(skipBtn, 18)
local skipStroke = addStroke(skipBtn, C.cyan, 1.2, 1)

-- ── Функции обновления UI и локализации ───────────────────────────────────────
local progressTween = nil
local function setProgress(value)
	if cleaned then return end
	local clamped = math.clamp(value or 0, lastProgress, 1)
	if clamped < 1 and (clamped - lastProgress) < 0.005 then
		return
	end
	lastProgress = clamped
	percentLbl.Text = string.format("%d%%", math.floor(clamped * 100 + 0.5))
	if progressTween then
		pcall(function() progressTween:Cancel() end)
		progressTween = nil
	end
	progressTween = TweenService:Create(
		barFill,
		TweenInfo.new(0.26, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Size = UDim2.new(clamped, 0, 1, 0) }
	)
	progressTween:Play()
end

local function refreshStatusText()
	if currentStatusArgs then
		statusLbl.Text = tr(currentStatusKey, table.unpack(currentStatusArgs))
	else
		statusLbl.Text = tr(currentStatusKey)
	end
end

local function setStatus(key, ...)
	if cleaned then return end
	currentStatusKey = key
	local argc = select("#", ...)
	currentStatusArgs = (argc > 0) and { ... } or nil
	refreshStatusText()
end

applyLocalization = function()
	if cleaned then return end
	titleLbl.Text = tr("title")
	subLbl.Text = tr("subtitle")
	skipBtn.Text = tr("skipBtn")
	refreshStatusText()
	for _, chip in ipairs(allChips) do
		refreshChip(chip)
	end
	local tips = (STRINGS[currentLang] or STRINGS.ru).tips
	tipLbl.Text = tips[((tipIndex - 1) % #tips) + 1] or ""
	for code, btn in pairs(langButtons) do
		local active = (code == currentLang)
		btn.BackgroundTransparency = active and 0 or 1
		btn.BackgroundColor3 = active and C.cyan or C.track
		btn.TextColor3 = active and Color3.fromRGB(5, 20, 34) or C.muted
		local stroke = langButtonStrokes[code]
		if stroke then stroke.Transparency = active and 0.02 or 1 end
	end
end

applyLocalization()

trackConn(skipBtn.MouseButton1Click:Connect(function()
	if finished or cleaned then return end
	skipRequested = true
end))

-- Подписка на язык и снег из атрибутов игрока (если профиль уже загрузил их на сервере)
trackConn(player:GetAttributeChangedSignal("Setting_Language"):Connect(function()
	if cleaned or finished then return end
	if userPickedLang and (os.clock() - userPickedAt) < 10 then
		return
	end
	local attr = player:GetAttribute("Setting_Language")
	if typeof(attr) == "string" and attr ~= "" then
		local norm = normalizeLang(attr)
		if norm ~= currentLang then
			currentLang = norm
			applyLocalization()
		end
	end
end))

trackConn(player:GetAttributeChangedSignal("Setting_SnowEnabled"):Connect(function()
	if cleaned then return end
	snowLayer.Visible = (player:GetAttribute("Setting_SnowEnabled") ~= false)
end))

-- ── Лёгкая анимация (кольцо, перелив, снег, советы) ───────────────────────────
local sheenElapsed = 0
local tipElapsed = 0
trackConn(RunService.RenderStepped:Connect(function(dt)
	if cleaned then return end
	dt = math.min(dt, 0.05)
	-- Плавное вращение градиента рамки и эмблемы
	crestRingGrad.Rotation = (crestRingGrad.Rotation + dt * 95) % 360
	strokeGrad.Rotation = (strokeGrad.Rotation + dt * 22) % 360

	-- Блик по полосе прогресса
	sheenElapsed += dt
	local cycle = (sheenElapsed % 1.8) / 1.8
	barSheen.Position = UDim2.new(-0.35 + cycle * 1.45, 0, 0, 0)

	-- Снежинки
	if snowLayer.Visible then
		for _, fl in ipairs(snowflakes) do
			fl.y += fl.speed * dt
			fl.x += (fl.drift + math.sin(sheenElapsed * 1.1 + fl.phase) * 0.008) * dt
			if fl.y > 1.03 then
				fl.y = -0.03
				fl.x = rng:NextNumber(0, 1)
			elseif fl.x < -0.03 then
				fl.x = 1.03
			elseif fl.x > 1.03 then
				fl.x = -0.03
			end
			fl.obj.Position = UDim2.fromScale(fl.x, fl.y)
		end
	end

	-- Смена советов каждые 3.6с
	tipElapsed += dt
	if tipElapsed >= 3.6 and not finished then
		tipElapsed = 0
		local tips = (STRINGS[currentLang] or STRINGS.ru).tips
		tipIndex = (tipIndex % #tips) + 1
		tipLbl.Text = tips[tipIndex] or ""
	end
end))

-- ── Полная очистка всех ресурсов ──────────────────────────────────────────────
local function cleanup()
	if cleaned then return end
	cleaned = true
	if progressTween then
		pcall(function() progressTween:Cancel() end)
		progressTween = nil
	end
	if viewportConn then
		pcall(function() viewportConn:Disconnect() end)
		viewportConn = nil
	end
	for i = #tweens, 1, -1 do
		local tw = tweens[i]
		if tw then
			pcall(function() tw:Cancel() end)
		end
		tweens[i] = nil
	end
	for i = #conns, 1, -1 do
		local c = conns[i]
		if c then
			pcall(function() c:Disconnect() end)
		end
		conns[i] = nil
	end
	if preloadFolder then
		pcall(function() preloadFolder:Destroy() end)
		preloadFolder = nil
	end
end

trackConn(screenGui.Destroying:Connect(cleanup))
trackConn(screenGui.AncestryChanged:Connect(function(_, parent)
	if not parent then cleanup() end
end))

-- ── Мягкий фоновый прогрев вторичных атласов скинов (не блокирует вход) ───────
local function warmSecondarySkinAssets()
	task.spawn(function()
		task.wait(1.2)
		if player.Parent ~= Players then return end
		local folder = Instance.new("Folder")
		folder.Name = "_SkinPreloadWarmup"
		for idx, id in ipairs(SECONDARY_SKIN_SHEETS) do
			if player.Parent ~= Players then break end
			if isValidAssetId(id) then
				local img = Instance.new("ImageLabel")
				img.Name = "Warm_" .. tostring(idx)
				img.Image = id
				img.Parent = folder
				pcall(function()
					ContentProvider:PreloadAsync({ img })
				end)
				task.wait(0.18)
			end
		end
		pcall(function() folder:Destroy() end)
	end)
end

-- ── Плавное завершение и гарантированное освобождение ввода ───────────────────
local function finishLoading(statusKey)
	if finished then return end
	finished = true
	player:SetAttribute("_LoadingScreenCompleted", true)

	if not cleaned then
		backdrop.Active = false -- немедленно возвращаем ввод игроку
		skipBtn.Visible = false
		setProgress(1)
		setStatus(statusKey or "stReady")
		for _, chip in ipairs(allChips) do
			if chip.state == "idle" or chip.state == "active" then
				chip.state = (statusKey == "stTimeout") and "warn" or "done"
				refreshChip(chip)
			end
		end
		task.wait(0.18)
	end

	if not cleaned and screenGui.Parent then
		-- Не сводим весь интерфейс в CanvasGroup-текстуру: так шрифты и контуры
		-- остаются в прямом рендере Roblox, без дополнительного масштабирования слоя.
		local fadeInfo = TweenInfo.new(FADE_DURATION, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		for _, item in ipairs(screenGui:GetDescendants()) do
			local goals = nil
			if item:IsA("GuiObject") then
				goals = { BackgroundTransparency = 1 }
				if item:IsA("TextLabel") or item:IsA("TextButton") or item:IsA("TextBox") then
					goals.TextTransparency = 1
					goals.TextStrokeTransparency = 1
				end
				if item:IsA("ImageLabel") or item:IsA("ImageButton") then
					goals.ImageTransparency = 1
				end
				if item:IsA("ScrollingFrame") then
					goals.ScrollBarImageTransparency = 1
				end
			elseif item:IsA("UIStroke") then
				goals = { Transparency = 1 }
			end

			if goals then
				local ok, fadeTween = pcall(function()
					return TweenService:Create(item, fadeInfo, goals)
				end)
				if ok and fadeTween then
					trackTween(fadeTween)
					fadeTween:Play()
				end
			end
		end

		local waitStart = os.clock()
		while not cleaned and (os.clock() - waitStart) < (FADE_DURATION + 0.08) do
			task.wait(0.04)
		end
	end

	cleanup()
	if screenGui.Parent then
		pcall(function() screenGui:Destroy() end)
	end
	warmSecondarySkinAssets()
end

-- Кнопка «Продолжить» после SKIP_SHOW_AFTER секунд
task.delay(SKIP_SHOW_AFTER, function()
	if finished or cleaned or not screenGui.Parent then return end
	skipBtn.Visible = true
	local twBtn = TweenService:Create(skipBtn, TweenInfo.new(0.28), { BackgroundTransparency = 0.08, TextTransparency = 0 })
	local twStr = TweenService:Create(skipStroke, TweenInfo.new(0.28), { Transparency = 0.25 })
	trackTween(twBtn)
	trackTween(twStr)
	twBtn:Play()
	twStr:Play()
end)

-- Глобальный защитный watchdog: при любых сбоях экран гарантированно закроется
task.delay(HARD_MAX_TOTAL_SECONDS, function()
	if not finished then
		finishLoading("stTimeout")
	end
end)

-- ── Основной пайплайн загрузки ────────────────────────────────────────────────
task.spawn(function()
	-- ЭТАП 0: Базовая готовность клиента / репликации игры
	setStatus("stInit")
	setProgress(0.08)
	if not game:IsLoaded() then
		local t0 = os.clock()
		while not game:IsLoaded() and not skipRequested and not finished and (os.clock() - t0) < GAME_LOAD_TIMEOUT do
			setProgress(0.08 + math.min(0.07, ((os.clock() - t0) / GAME_LOAD_TIMEOUT) * 0.07))
			task.wait(0.08)
		end
	end
	if finished then return end
	setProgress(0.15)

	-- ЭТАП 1: Синхронизация данных игрока, настроек/языка и зоны (параллельный опрос с таймаутами)
	if not skipRequested then
		chipData.state = "active"
		chipSettings.state = "active"
		refreshChip(chipData)
		refreshChip(chipSettings)
		setStatus("stData")

		local waitStart = os.clock()
		local dataDone = (player:GetAttribute("PlayerDataLoaded") == true)
		local settingsDone = (player:GetAttribute("SettingsLoaded") == true)
		local zoneDone = (player:GetAttribute("ZoneStateBound") == true)
		local bothCoreAt = nil

		while not finished and not skipRequested do
			local elapsed = os.clock() - waitStart
			if not dataDone and player:GetAttribute("PlayerDataLoaded") == true then
				dataDone = true
				chipData.state = "done"
				refreshChip(chipData)
			end
			if not settingsDone and player:GetAttribute("SettingsLoaded") == true then
				settingsDone = true
				chipSettings.state = "done"
				refreshChip(chipSettings)
			end
			if not zoneDone and player:GetAttribute("ZoneStateBound") == true then
				zoneDone = true
			end

			if dataDone and not settingsDone then
				setStatus("stSettings")
			elseif not dataDone then
				setStatus("stData")
			end

			local dataFrac = dataDone and 1 or math.min(0.92, elapsed / DATA_TIMEOUT)
			local setFrac = settingsDone and 1 or math.min(0.92, elapsed / SETTINGS_TIMEOUT)
			setProgress(0.15 + (dataFrac * 0.22) + (setFrac * 0.13))

			local dataTimedOut = elapsed >= DATA_TIMEOUT
			local settingsTimedOut = elapsed >= SETTINGS_TIMEOUT
			local zoneTimedOut = elapsed >= ZONE_TIMEOUT

			if dataTimedOut and not dataDone then
				chipData.state = "warn"
				refreshChip(chipData)
			end
			if settingsTimedOut and not settingsDone then
				chipSettings.state = "warn"
				refreshChip(chipSettings)
			end

			if (dataDone or dataTimedOut) and (settingsDone or settingsTimedOut) then
				if zoneDone or zoneTimedOut then
					break
				end
				if not bothCoreAt then
					bothCoreAt = os.clock()
				elseif (os.clock() - bothCoreAt) >= 0.9 then
					break
				end
			end
			task.wait(0.08)
		end

		if dataDone then
			task.wait(DATA_SETTLE_DELAY)
		end
	end
	if finished then return end
	setProgress(0.52)

	-- ЭТАП 2: Выборочная батчевая предзагрузка ключевых ассетов (pcall + таймауты)
	if not skipRequested then
		chipAssets.state = "active"
		refreshChip(chipAssets)
		setStatus("stAssetsStart")

		local batches = buildCoreBatches()
		local seenIds = {}
		local totalAssets = 0
		local filteredBatches = {}

		preloadFolder = Instance.new("Folder")
		preloadFolder.Name = "_CoreAssetPreload"

		for bIdx, rawBatch in ipairs(batches) do
			local objs = {}
			for i, entry in ipairs(rawBatch) do
				if entry and isValidAssetId(entry.id) and not seenIds[entry.id] then
					seenIds[entry.id] = true
					local inst
					if entry.kind == "sound" then
						inst = Instance.new("Sound")
						inst.Name = string.format("PreSnd_%d_%d", bIdx, i)
						inst.SoundId = entry.id
					else
						inst = Instance.new("ImageLabel")
						inst.Name = string.format("PreImg_%d_%d", bIdx, i)
						inst.Image = entry.id
					end
					inst.Parent = preloadFolder
					table.insert(objs, inst)
					totalAssets += 1
				end
			end
			if #objs > 0 then
				table.insert(filteredBatches, objs)
			end
		end

		local preloadStart = os.clock()
		local doneCount = 0
		local processedCount = 0
		local failedAssetAny = false
		local timedOutAny = false

		for _, objs in ipairs(filteredBatches) do
			if finished or skipRequested then break end
			local remainingTotal = PRELOAD_TOTAL_TIMEOUT - (os.clock() - preloadStart)
			if remainingTotal <= 0.15 then
				timedOutAny = true
				break
			end

			local batchDone = false
			local batchOk = false
			local batchCompletedAtStart = processedCount
			task.spawn(function()
				batchOk = pcall(function()
					ContentProvider:PreloadAsync(objs, function(_, fetchStatus)
						processedCount = math.min(totalAssets, processedCount + 1)
						if fetchStatus ~= Enum.AssetFetchStatus.Success then
							failedAssetAny = true
						end
					end)
				end)
				batchDone = true
			end)

			local batchStart = os.clock()
			local batchLimit = math.min(PRELOAD_BATCH_TIMEOUT, remainingTotal)
			while not batchDone and not skipRequested and not finished and (os.clock() - batchStart) < batchLimit do
				doneCount = math.min(totalAssets, processedCount)
				if totalAssets > 0 then
					setStatus("stAssets", doneCount, totalAssets)
					setProgress(0.52 + (doneCount / totalAssets) * 0.42)
				end
				task.wait(0.06)
			end
			if batchDone and batchOk then
				-- PreloadAsync завершился — фиксируем элементы батча,
				-- даже если Roblox не вызвал callback для уже закешированного ресурса.
				processedCount = math.min(totalAssets, math.max(processedCount, batchCompletedAtStart + #objs))
				doneCount = processedCount
			elseif not batchDone then
				timedOutAny = true
				doneCount = math.min(totalAssets, processedCount)
			else
				failedAssetAny = true
				doneCount = math.min(totalAssets, processedCount)
			end
			if totalAssets > 0 then
				setStatus("stAssets", doneCount, totalAssets)
				setProgress(0.52 + (doneCount / totalAssets) * 0.42)
			end
		end

		if preloadFolder then
			pcall(function() preloadFolder:Destroy() end)
			preloadFolder = nil
		end

		if timedOutAny or failedAssetAny then
			chipAssets.state = "warn"
		else
			chipAssets.state = "done"
		end
		refreshChip(chipAssets)
	end
	if finished then return end

	-- ЭТАП 3: Мягкий финиш с минимальной длительностью отображения
	setStatus("stFinishing")
	setProgress(0.97)
	local shownFor = os.clock() - startClock
	if shownFor < MIN_DISPLAY_SECONDS then
		task.wait(MIN_DISPLAY_SECONDS - shownFor)
	end

	finishLoading(skipRequested and "stTimeout" or "stReady")
end)
