--[[
	SuggestionsClient.server.luau (StarterPlayer > StarterPlayerScripts > LocalScript)
	Клиентский интерфейс системы предложений от игроков:
	- Окно отправки идеи (открывается через борд Workspace.SuggestionsBoard: [E] или клик).
	- Живые индикаторы: 1 час игрового времени (3600с) и лимит «1 раз в день» (24ч UTC).
	- Локализация RU / UK / EN (подписан на Setting_Language; на ScreenGui выставлен _LocSkipTree = true).
	- Также переводит табличку и ProximityPrompt самого борда на язык игрока.
	- Окно просмотра предложений для админов (открывается из AdminPanelPro кнопкой «💡 Идеи»
	  через BindableEvent ReplicatedStorage.OpenAdminSuggestionsModal).
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

-- Адаптер мобильных профилей (Phone/Tablet). На ПК — откат к оригиналам.
local MobileUI
do
	local mod = ReplicatedStorage:FindFirstChild("MobileUIAdapter")
	if mod and mod:IsA("ModuleScript") then
		local ok, res = pcall(require, mod)
		if ok and typeof(res) == "table" then MobileUI = res end
	end
end
if not MobileUI then
	MobileUI = { ApplySafeInsets = function() return false end, FitWindow = function() return nil end, CompactScale = function() return nil end, Lift = function() return false end, TouchTarget = function() return false end, GridColumns = function() return false end, FitText = function() return false end, FitTexts = function() return 0 end, LockScrollY = function() return false end, Debounced = function(fn) return fn end, IsMobile = function() return false end, GetProfile = function() return "Desktop" end }
end


local LocalizationConfig
do
	local lmod = ReplicatedStorage:FindFirstChild("LocalizationConfig")
	if lmod and lmod:IsA("ModuleScript") then
		local ok, res = pcall(require, lmod)
		if ok and typeof(res) == "table" then
			LocalizationConfig = res
		end
	end
end

local SuggestionsRequest = ReplicatedStorage:WaitForChild("SuggestionsRequest")
local SuggestionsNotify = ReplicatedStorage:WaitForChild("SuggestionsNotify")

-- Связка для кнопки «💡 Идеи» в существующем AdminPanelPro (CaseClient).
local OpenAdminEvent = ReplicatedStorage:FindFirstChild("OpenAdminSuggestionsModal")
if not (OpenAdminEvent and OpenAdminEvent:IsA("BindableEvent")) then
	if OpenAdminEvent then OpenAdminEvent:Destroy() end
	OpenAdminEvent = Instance.new("BindableEvent")
	OpenAdminEvent.Name = "OpenAdminSuggestionsModal"
	OpenAdminEvent.Parent = ReplicatedStorage
end

-- ── Локализация (RU / UK / EN) ───────────────────────────────────────────────
local function getLang()
	local raw = player:GetAttribute("Setting_Language")
	if LocalizationConfig and LocalizationConfig.Normalize then
		if raw ~= nil then
			return LocalizationConfig.Normalize(raw)
		end
		if LocalizationConfig.DetectDefaultLanguage then
			return LocalizationConfig.DetectDefaultLanguage()
		end
	end
	local s = string.lower(tostring(raw or "ru"))
	if string.sub(s, 1, 2) == "uk" or string.sub(s, 1, 2) == "ua" then return "uk" end
	if string.sub(s, 1, 2) == "en" then return "en" end
	return "ru"
end

local TEXTS = {
	ru = {
		boardTitle = "💡 ДАЙ ИДЕЮ!",
		boardSub = "Поделись идеей для обновления игры!",
		boardInfo = "⏳ От 1 ч игры  •  1 раз в день",
		boardCta = "[E] НАПИСАТЬ",
		promptAction = "Написать идею",
		promptObject = "Дай идею!",

		title = "💡 ДАЙ ИДЕЮ!",
		subtitle = "Опиши идею для обновления, скина или баланса. Сообщения проходят фильтр Roblox.",
		placeholder = "Напиши свою идею здесь (от 5 до 400 символов)...",
		send = "ОТПРАВИТЬ ИДЕЮ",
		sending = "ОТПРАВКА...",
		lockedPlaytime = "НУЖЕН 1 ЧАС ИГРЫ",
		lockedDaily = "ЛИМИТ 1 РАЗ В ДЕНЬ",

		playOk = "✓ 1 час игры выполнен (%d мин)",
		playNeed = "⏳ Наиграно: %d / 60 мин • осталось %s",
		dailyOk = "✓ Доступно сейчас (1 раз в день)",
		dailyUsed = "⏳ Лимит 1 раз в день: осталось %s",
		hint = "Минимум %d символов • максимум %d • проверяется фильтром Roblox",

		errNeedPlay = "Отправка откроется после 1 часа игры. Осталось: %s.",
		errDaily = "Ты уже отправлял идею сегодня (лимит 1 раз в день). Осталось: %s.",
		errShort = "Напиши минимум %d символов (без пустого текста и одних знаков).",
		errLong = "Слишком длинный текст! Максимум %d символов.",
		errFilter = "Не удалось проверить текст фильтром Roblox. Попробуй позже.",
		errBusy = "Подожди секунду перед повторной отправкой.",
		errRate = "Слишком много попыток. Подожди минуту и попробуй снова.",
		errSave = "Ошибка сохранения. Попробуй ещё раз чуть позже.",
		errForbidden = "Недостаточно прав для просмотра предложений.",
		errLoad = "Не удалось загрузить список предложений.",
		sentOk = "✓ Спасибо! Твоя идея отправлена администрации.",

		adminTitle = "📥 ПРЕДЛОЖЕНИЯ ИГРОКОВ",
		adminStats = "Всего: %d  •  Новых: %d",
		filterAll = "Все",
		filterUnread = "Новые",
		filterRead = "Прочитанные",
		refresh = "↻",
		loading = "Загрузка предложений...",
		empty = "Пока нет предложений в этой категории.",
		markRead = "Прочитано",
		markUnread = "В новые",
		deleteBtn = "Удалить",
		confirmDel = "Точно?",
		badgeNew = "НОВОЕ",
		badgeRead = "ПРОЧИТАНО",
		playTag = "Играл: %d мин",
		ttlTag = "Удаление через: %s",
		dShort = "д",
		expandBtn = "Открыть полностью",
		readerTitle = "📄 ПРОСМОТР ПРЕДЛОЖЕНИЯ",
		readerBack = "НАЗАД",
		hShort = "ч",
		mShort = "мин",
		sShort = "с",
	},
	uk = {
		boardTitle = "💡 ДАЙ ІДЕЮ!",
		boardSub = "Поділися ідеєю для оновлення гри!",
		boardInfo = "⏳ Від 1 год гри  •  1 раз на день",
		boardCta = "[E] НАПИСАТИ",
		promptAction = "Написати ідею",
		promptObject = "Дай ідею!",

		title = "💡 ДАЙ ІДЕЮ!",
		subtitle = "Опиши ідею для оновлення, скіна чи балансу. Повідомлення проходять фільтр Roblox.",
		placeholder = "Напиши свою ідею тут (від 5 до 400 символів)...",
		send = "НАДІСЛАТИ ІДЕЮ",
		sending = "НАДСИЛАННЯ...",
		lockedPlaytime = "ПОТРІБНА 1 ГОД ГРИ",
		lockedDaily = "ЛІМІТ 1 РАЗ НА ДЕНЬ",

		playOk = "✓ 1 годину гри виконано (%d хв)",
		playNeed = "⏳ Награно: %d / 60 хв • залишилось %s",
		dailyOk = "✓ Доступно зараз (1 раз на день)",
		dailyUsed = "⏳ Ліміт 1 раз на день: залишилось %s",
		hint = "Мінімум %d символів • максимум %d • перевіряється фільтром Roblox",

		errNeedPlay = "Надсилання відкриється після 1 години гри. Залишилось: %s.",
		errDaily = "Ти вже надсилав ідею сьогодні (ліміт 1 раз на день). Залишилось: %s.",
		errShort = "Напиши мінімум %d символів (без порожнього тексту та самих знаків).",
		errLong = "Занадто довгий текст! Максимум %d символів.",
		errFilter = "Не вдалося перевірити текст фільтром Roblox. Спробуй пізніше.",
		errBusy = "Зачекай секунду перед повторним надсиланням.",
		errRate = "Занадто багато спроб. Зачекай хвилину і спробуй ще раз.",
		errSave = "Помилка збереження. Спробуй ще раз трохи пізніше.",
		errForbidden = "Недостатньо прав для перегляду пропозицій.",
		errLoad = "Не вдалося завантажити список пропозицій.",
		sentOk = "✓ Дякуємо! Твою ідею надіслано адміністрації.",

		adminTitle = "📥 ПРОПОЗИЦІЇ ГРАВЦІВ",
		adminStats = "Всього: %d  •  Нових: %d",
		filterAll = "Усі",
		filterUnread = "Нові",
		filterRead = "Прочитані",
		refresh = "↻",
		loading = "Завантаження пропозицій...",
		empty = "Поки немає пропозицій у цій категорії.",
		markRead = "Прочитано",
		markUnread = "В нові",
		deleteBtn = "Видалити",
		confirmDel = "Точно?",
		badgeNew = "НОВЕ",
		badgeRead = "ПРОЧИТАНО",
		playTag = "Грав: %d хв",
		ttlTag = "Видалення через: %s",
		dShort = "д",
		expandBtn = "Відкрити повністю",
		readerTitle = "📄 ПЕРЕГЛЯД ПРОПОЗИЦІЇ",
		readerBack = "НАЗАД",
		hShort = "год",
		mShort = "хв",
		sShort = "с",
	},
	en = {
		boardTitle = "💡 SHARE AN IDEA!",
		boardSub = "Share an idea for the next update!",
		boardInfo = "⏳ 1h playtime  •  Once per day",
		boardCta = "[E] WRITE",
		promptAction = "Submit idea",
		promptObject = "Share an Idea!",

		title = "💡 SHARE AN IDEA!",
		subtitle = "Share an idea for updates, skins, or balance. Messages are filtered by Roblox.",
		placeholder = "Write your idea here (5 to 400 characters)...",
		send = "SEND IDEA",
		sending = "SENDING...",
		lockedPlaytime = "1 HOUR PLAYTIME REQUIRED",
		lockedDaily = "ONCE PER DAY LIMIT",

		playOk = "✓ 1 hour playtime reached (%d min)",
		playNeed = "⏳ Played: %d / 60 min • %s left",
		dailyOk = "✓ Available now (once per day)",
		dailyUsed = "⏳ Daily limit reached: %s left",
		hint = "Min %d chars • max %d • filtered by Roblox TextService",

		errNeedPlay = "Sending unlocks after 1 hour of playtime. Remaining: %s.",
		errDaily = "You already sent an idea today (once per day limit). Remaining: %s.",
		errShort = "Please write at least %d meaningful characters.",
		errLong = "Text is too long! Maximum %d characters.",
		errFilter = "Could not filter text via Roblox. Please try again later.",
		errBusy = "Please wait a moment before trying again.",
		errRate = "Too many attempts. Please wait a minute and try again.",
		errSave = "Could not save suggestion. Please try again later.",
		errForbidden = "You don't have permission to view suggestions.",
		errLoad = "Failed to load suggestions list.",
		sentOk = "✓ Thanks! Your idea has been sent to admins.",

		adminTitle = "📥 PLAYER SUGGESTIONS",
		adminStats = "Total: %d  •  New: %d",
		filterAll = "All",
		filterUnread = "New",
		filterRead = "Read",
		refresh = "↻",
		loading = "Loading suggestions...",
		empty = "No suggestions in this category yet.",
		markRead = "Mark Read",
		markUnread = "Mark New",
		deleteBtn = "Delete",
		confirmDel = "Sure?",
		badgeNew = "NEW",
		badgeRead = "READ",
		playTag = "Played: %d min",
		ttlTag = "Expires in: %s",
		dShort = "d",
		expandBtn = "Read full",
		readerTitle = "📄 FULL SUGGESTION",
		readerBack = "BACK",
		hShort = "h",
		mShort = "m",
		sShort = "s",
	},
}

local function tr(key, ...)
	local lang = getLang()
	local pack = TEXTS[lang] or TEXTS.ru
	local s = pack[key] or TEXTS.ru[key] or key
	if select("#", ...) > 0 then
		local ok, fmt = pcall(string.format, s, ...)
		if ok then return fmt end
	end
	return s
end

local function formatDuration(sec)
	sec = math.max(0, math.floor(tonumber(sec) or 0))
	local h = math.floor(sec / 3600)
	local m = math.floor((sec % 3600) / 60)
	local s = sec % 60
	if h > 0 then
		return string.format("%d %s %02d %s", h, tr("hShort"), m, tr("mShort"))
	elseif m > 0 then
		return string.format("%d %s %02d %s", m, tr("mShort"), s, tr("sShort"))
	else
		return string.format("%d %s", s, tr("sShort"))
	end
end

local function utf8LenSafe(str)
	local n = utf8.len(str)
	if n then return n end
	return #str
end

local function formatTimestamp(ts)
	ts = tonumber(ts) or 0
	if ts <= 0 then return "—" end
	local ok, s = pcall(os.date, "%d.%m.%Y %H:%M", ts)
	return ok and s or "—"
end

-- ── Локализация борда в Workspace (локально для игрока) ──────────────────────
local function localizeBoardModel(board)
	if not (board and board:IsA("Model")) then return end
	local lamp = board:FindFirstChild("LampBar")
	local bb = lamp and lamp:FindFirstChild("BoardHeaderBillboard")
	local pill = bb and bb:FindFirstChild("Pill")
	local bbTitle = pill and pill:FindFirstChild("TitleLabel")
	if bbTitle and bbTitle:IsA("TextLabel") then
		bb:SetAttribute("_LocSkipTree", true)
		bbTitle.Text = tr("boardTitle")
	end
	local panel = board:FindFirstChild("BoardPanel")
	if panel then
		for _, guiName in ipairs({ "BoardGuiFront", "BoardGuiBack" }) do
			local sg = panel:FindFirstChild(guiName)
			local card = sg and sg:FindFirstChild("Card")
			if card then
				sg:SetAttribute("_LocSkipTree", true)
				local badge = card:FindFirstChild("HeaderPill")
				local title = badge and badge:FindFirstChild("TitleLabel")
				if title and title:IsA("TextLabel") then title.Text = tr("boardTitle") end
				local sub = card:FindFirstChild("SubtitleLabel")
				if sub and sub:IsA("TextLabel") then sub.Text = tr("boardSub") end
				local info = card:FindFirstChild("InfoLabel")
				if info and info:IsA("TextLabel") then info.Text = tr("boardInfo") end
				local cta = card:FindFirstChild("CtaPill")
				local ctaLbl = cta and cta:FindFirstChild("CtaLabel")
				if ctaLbl and ctaLbl:IsA("TextLabel") then ctaLbl.Text = tr("boardCta") end
			end
		end
		local prompt = panel:FindFirstChild("OpenSuggestionsPrompt")
		if prompt and prompt:IsA("ProximityPrompt") then
			prompt:SetAttribute("_LocManaged", true)
			prompt.ActionText = tr("promptAction")
			prompt.ObjectText = tr("promptObject")
		end
	end
end

task.spawn(function()
	local b = Workspace:FindFirstChild("SuggestionsBoard")
	if b then localizeBoardModel(b) end
end)
Workspace.ChildAdded:Connect(function(child)
	if child.Name == "SuggestionsBoard" then
		task.wait(0.25)
		localizeBoardModel(child)
	end
end)

-- ── UI-утилиты ───────────────────────────────────────────────────────────────
local oldGui = playerGui:FindFirstChild("SuggestionsGui")
if oldGui then oldGui:Destroy() end

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "SuggestionsGui"
screenGui.ResetOnSpawn = false
screenGui.IgnoreGuiInset = true
screenGui.DisplayOrder = 65
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui:SetAttribute("_LocSkipTree", true)
screenGui.Parent = playerGui
MobileUI.ApplySafeInsets(screenGui) -- [MOBILE] только Phone/Tablet

local function addCorner(inst, r)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, r)
	c.Parent = inst
	return c
end

local function addStroke(inst, color, thickness, transparency)
	local s = Instance.new("UIStroke")
	s.Color = color
	s.Thickness = thickness or 1.4
	s.Transparency = transparency or 0.15
	s.Parent = inst
	return s
end

local THEME = {
	Backdrop = Color3.fromRGB(4, 8, 16),
	Panel = Color3.fromRGB(14, 24, 42),
	Card = Color3.fromRGB(20, 32, 54),
	Input = Color3.fromRGB(10, 17, 30),
	BorderGold = Color3.fromRGB(245, 185, 58),
	BorderCyan = Color3.fromRGB(80, 210, 240),
	BorderSoft = Color3.fromRGB(64, 88, 126),
	TextMain = Color3.fromRGB(238, 244, 255),
	TextSub = Color3.fromRGB(162, 180, 208),
	Green = Color3.fromRGB(34, 170, 96),
	GreenText = Color3.fromRGB(134, 248, 178),
	Amber = Color3.fromRGB(217, 138, 24),
	AmberText = Color3.fromRGB(253, 224, 118),
	Red = Color3.fromRGB(198, 56, 62),
	RedText = Color3.fromRGB(255, 148, 152),
	BtnDisabled = Color3.fromRGB(58, 68, 86),
	Purple = Color3.fromRGB(122, 74, 206),
}

local function attachResponsiveScale(frame, baseW, baseH)
	local sc = Instance.new("UIScale")
	sc.Parent = frame
	local function update()
		local cam = Workspace.CurrentCamera
		if not cam then return end
		local vp = cam.ViewportSize
		local k = math.min((vp.X - 24) / baseW, (vp.Y - 24) / baseH, 1)
		sc.Scale = math.clamp(k, 0.48, 1)
	end
	update()
	task.defer(function()
		local cam = Workspace.CurrentCamera
		if cam then
			cam:GetPropertyChangedSignal("ViewportSize"):Connect(update)
		end
	end)
	return sc
end

-- Общее затемнение (закрывает активное окно при клике вне панели).
local backdrop = Instance.new("TextButton")
backdrop.Name = "Backdrop"
backdrop.Size = UDim2.new(1, 0, 1, 0)
backdrop.BackgroundColor3 = THEME.Backdrop
backdrop.BackgroundTransparency = 1 -- [NO-DIM] затемнение убрано; клик-закрытие по фону (TextButton) сохранено
backdrop.BorderSizePixel = 0
backdrop.AutoButtonColor = false
backdrop.Text = ""
backdrop.Visible = false
backdrop.ZIndex = 1
backdrop.Parent = screenGui

-- ── 1. ОКНО ОТПРАВКИ ПРЕДЛОЖЕНИЯ (ДЛЯ ВСЕХ ИГРОКОВ) ──────────────────────────
local composer = Instance.new("Frame")
composer.Name = "SuggestionComposerModal"
composer.AnchorPoint = Vector2.new(0.5, 0.5)
composer.Position = UDim2.new(0.5, 0, 0.5, 0)
composer.Size = UDim2.new(0, 500, 0, 416)
composer.BackgroundColor3 = THEME.Panel
composer.BackgroundTransparency = 0.04
composer.BorderSizePixel = 0
composer.Active = true
composer.Visible = false
composer.ZIndex = 10
composer.Parent = screenGui
addCorner(composer, 16)
addStroke(composer, THEME.BorderGold, 2, 0.14)
attachResponsiveScale(composer, 500, 416)

local compTitle = Instance.new("TextLabel")
compTitle.Size = UDim2.new(1, -68, 0, 34)
compTitle.Position = UDim2.new(0, 20, 0, 14)
compTitle.BackgroundTransparency = 1
compTitle.Font = Enum.Font.GothamBlack
compTitle.TextSize = 19
compTitle.TextColor3 = Color3.fromRGB(253, 224, 71)
compTitle.TextXAlignment = Enum.TextXAlignment.Left
compTitle.ZIndex = 12
compTitle.Parent = composer

local compClose = Instance.new("TextButton")
compClose.Size = UDim2.new(0, 34, 0, 34)
compClose.Position = UDim2.new(1, -50, 0, 14)
compClose.BackgroundColor3 = THEME.Red
compClose.BorderSizePixel = 0
compClose.Font = Enum.Font.GothamBlack
compClose.TextSize = 18
compClose.TextColor3 = THEME.TextMain
compClose.Text = "×"
compClose.ZIndex = 12
compClose.Parent = composer
addCorner(compClose, 9)

local compSub = Instance.new("TextLabel")
compSub.Size = UDim2.new(1, -40, 0, 34)
compSub.Position = UDim2.new(0, 20, 0, 48)
compSub.BackgroundTransparency = 1
compSub.Font = Enum.Font.GothamMedium
compSub.TextSize = 12
compSub.TextWrapped = true
compSub.TextColor3 = THEME.TextSub
compSub.TextXAlignment = Enum.TextXAlignment.Left
compSub.TextYAlignment = Enum.TextYAlignment.Top
compSub.ZIndex = 12
compSub.Parent = composer

local statusRow = Instance.new("Frame")
statusRow.Size = UDim2.new(1, -40, 0, 62)
statusRow.Position = UDim2.new(0, 20, 0, 86)
statusRow.BackgroundTransparency = 1
statusRow.ZIndex = 12
statusRow.Parent = composer

local function makePill(yPos)
	local f = Instance.new("Frame")
	f.Size = UDim2.new(1, 0, 0, 28)
	f.Position = UDim2.new(0, 0, 0, yPos)
	f.BackgroundColor3 = THEME.Card
	f.BorderSizePixel = 0
	f.ZIndex = 12
	f.Parent = statusRow
	addCorner(f, 8)
	local st = addStroke(f, THEME.BorderSoft, 1.2, 0.3)
	local lbl = Instance.new("TextLabel")
	lbl.Size = UDim2.new(1, -20, 1, 0)
	lbl.Position = UDim2.new(0, 10, 0, 0)
	lbl.BackgroundTransparency = 1
	lbl.Font = Enum.Font.GothamBold
	lbl.TextSize = 12
	lbl.TextTruncate = Enum.TextTruncate.AtEnd
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.TextColor3 = THEME.TextMain
	lbl.ZIndex = 13
	lbl.Parent = f
	return f, st, lbl
end

local _, playPillStroke, playPillLbl = makePill(0)
local _, dailyPillStroke, dailyPillLbl = makePill(34)

local inputWrap = Instance.new("Frame")
inputWrap.Size = UDim2.new(1, -40, 0, 140)
inputWrap.Position = UDim2.new(0, 20, 0, 158)
inputWrap.BackgroundColor3 = THEME.Input
inputWrap.BorderSizePixel = 0
inputWrap.ZIndex = 12
inputWrap.Parent = composer
addCorner(inputWrap, 10)
addStroke(inputWrap, THEME.BorderCyan, 1.3, 0.45)

local inputBox = Instance.new("TextBox")
inputBox.Size = UDim2.new(1, -20, 1, -20)
inputBox.Position = UDim2.new(0, 10, 0, 10)
inputBox.BackgroundTransparency = 1
inputBox.Font = Enum.Font.GothamMedium
inputBox.TextSize = 14
inputBox.TextColor3 = THEME.TextMain
inputBox.PlaceholderColor3 = Color3.fromRGB(110, 130, 160)
inputBox.TextXAlignment = Enum.TextXAlignment.Left
inputBox.TextYAlignment = Enum.TextYAlignment.Top
inputBox.TextWrapped = true
inputBox.MultiLine = true
inputBox.ClearTextOnFocus = false
inputBox.Text = ""
inputBox.ZIndex = 13
inputBox.Parent = inputWrap

local metaRow = Instance.new("Frame")
metaRow.Size = UDim2.new(1, -40, 0, 20)
metaRow.Position = UDim2.new(0, 20, 0, 302)
metaRow.BackgroundTransparency = 1
metaRow.ZIndex = 12
metaRow.Parent = composer

local hintLbl = Instance.new("TextLabel")
hintLbl.Size = UDim2.new(1, -80, 1, 0)
hintLbl.BackgroundTransparency = 1
hintLbl.Font = Enum.Font.GothamMedium
hintLbl.TextSize = 11
hintLbl.TextTruncate = Enum.TextTruncate.AtEnd
hintLbl.TextColor3 = THEME.TextSub
hintLbl.TextXAlignment = Enum.TextXAlignment.Left
hintLbl.ZIndex = 12
hintLbl.Parent = metaRow

local countLbl = Instance.new("TextLabel")
countLbl.Size = UDim2.new(0, 74, 1, 0)
countLbl.Position = UDim2.new(1, -74, 0, 0)
countLbl.BackgroundTransparency = 1
countLbl.Font = Enum.Font.GothamBold
countLbl.TextSize = 11
countLbl.TextColor3 = THEME.BorderCyan
countLbl.TextXAlignment = Enum.TextXAlignment.Right
countLbl.Text = "0 / 400"
countLbl.ZIndex = 12
countLbl.Parent = metaRow

local feedbackLbl = Instance.new("TextLabel")
feedbackLbl.Size = UDim2.new(1, -40, 0, 24)
feedbackLbl.Position = UDim2.new(0, 20, 0, 326)
feedbackLbl.BackgroundTransparency = 1
feedbackLbl.Font = Enum.Font.GothamBold
feedbackLbl.TextSize = 12
feedbackLbl.TextWrapped = true
feedbackLbl.TextColor3 = THEME.GreenText
feedbackLbl.TextXAlignment = Enum.TextXAlignment.Left
feedbackLbl.Text = ""
feedbackLbl.ZIndex = 12
feedbackLbl.Parent = composer

local sendBtn = Instance.new("TextButton")
sendBtn.Size = UDim2.new(1, -40, 0, 44)
sendBtn.Position = UDim2.new(0, 20, 1, -58)
sendBtn.BackgroundColor3 = THEME.Green
sendBtn.BorderSizePixel = 0
sendBtn.Font = Enum.Font.GothamBlack
sendBtn.TextSize = 15
sendBtn.TextColor3 = THEME.TextMain
sendBtn.ZIndex = 12
sendBtn.Parent = composer
addCorner(sendBtn, 11)
addStroke(sendBtn, Color3.fromRGB(160, 255, 195), 1.4, 0.35)

-- ── 2. ОКНО ПРОСМОТРА ПРЕДЛОЖЕНИЙ (ТОЛЬКО ДЛЯ АДМИНОВ) ───────────────────────
local adminModal = Instance.new("Frame")
adminModal.Name = "AdminSuggestionsModal"
adminModal.AnchorPoint = Vector2.new(0.5, 0.5)
adminModal.Position = UDim2.new(0.5, 0, 0.5, 0)
adminModal.Size = UDim2.new(0, 620, 0, 520)
adminModal.BackgroundColor3 = THEME.Panel
adminModal.BackgroundTransparency = 0.03
adminModal.BorderSizePixel = 0
adminModal.Active = true
adminModal.Visible = false
adminModal.ZIndex = 20
adminModal.Parent = screenGui
addCorner(adminModal, 16)
addStroke(adminModal, THEME.Purple, 2, 0.1)
attachResponsiveScale(adminModal, 620, 520)

local admTitle = Instance.new("TextLabel")
admTitle.Size = UDim2.new(1, -180, 0, 32)
admTitle.Position = UDim2.new(0, 20, 0, 12)
admTitle.BackgroundTransparency = 1
admTitle.Font = Enum.Font.GothamBlack
admTitle.TextSize = 18
admTitle.TextColor3 = Color3.fromRGB(238, 224, 255)
admTitle.TextXAlignment = Enum.TextXAlignment.Left
admTitle.ZIndex = 22
admTitle.Parent = adminModal

local admStats = Instance.new("TextLabel")
admStats.Size = UDim2.new(1, -180, 0, 18)
admStats.Position = UDim2.new(0, 20, 0, 42)
admStats.BackgroundTransparency = 1
admStats.Font = Enum.Font.GothamBold
admStats.TextSize = 12
admStats.TextColor3 = THEME.BorderCyan
admStats.TextXAlignment = Enum.TextXAlignment.Left
admStats.ZIndex = 22
admStats.Parent = adminModal

local admRefresh = Instance.new("TextButton")
admRefresh.Size = UDim2.new(0, 36, 0, 34)
admRefresh.Position = UDim2.new(1, -94, 0, 14)
admRefresh.BackgroundColor3 = THEME.Card
admRefresh.BorderSizePixel = 0
admRefresh.Font = Enum.Font.GothamBlack
admRefresh.TextSize = 18
admRefresh.TextColor3 = THEME.TextMain
admRefresh.Text = "↻"
admRefresh.ZIndex = 22
admRefresh.Parent = adminModal
addCorner(admRefresh, 9)
addStroke(admRefresh, THEME.BorderSoft, 1.2, 0.25)

local admClose = Instance.new("TextButton")
admClose.Size = UDim2.new(0, 34, 0, 34)
admClose.Position = UDim2.new(1, -50, 0, 14)
admClose.BackgroundColor3 = THEME.Red
admClose.BorderSizePixel = 0
admClose.Font = Enum.Font.GothamBlack
admClose.TextSize = 18
admClose.TextColor3 = THEME.TextMain
admClose.Text = "×"
admClose.ZIndex = 22
admClose.Parent = adminModal
addCorner(admClose, 9)

local filterBar = Instance.new("Frame")
filterBar.Size = UDim2.new(1, -40, 0, 32)
filterBar.Position = UDim2.new(0, 20, 0, 68)
filterBar.BackgroundTransparency = 1
filterBar.ZIndex = 22
filterBar.Parent = adminModal

local filterBtns = {}
local activeFilter = "all"
for i, fKey in ipairs({ "all", "unread", "read" }) do
	local btn = Instance.new("TextButton")
	btn.Size = UDim2.new(1/3, -6, 1, 0)
	btn.Position = UDim2.new((i - 1) / 3, (i - 1) * 3, 0, 0)
	btn.BackgroundColor3 = THEME.Card
	btn.BorderSizePixel = 0
	btn.Font = Enum.Font.GothamBold
	btn.TextSize = 12
	btn.TextColor3 = THEME.TextMain
	btn.ZIndex = 22
	btn.Parent = filterBar
	addCorner(btn, 8)
	filterBtns[fKey] = btn
end

local admList = Instance.new("ScrollingFrame")
admList.Size = UDim2.new(1, -40, 1, -124)
admList.Position = UDim2.new(0, 20, 0, 108)
admList.BackgroundColor3 = THEME.Input
admList.BorderSizePixel = 0
admList.ScrollBarThickness = 6
admList.ScrollBarImageColor3 = THEME.BorderSoft
admList.AutomaticCanvasSize = Enum.AutomaticSize.Y
admList.CanvasSize = UDim2.new(0, 0, 0, 0)
admList.ZIndex = 21
admList.Parent = adminModal
addCorner(admList, 10)
addStroke(admList, THEME.BorderSoft, 1.1, 0.45)

local listPad = Instance.new("UIPadding")
listPad.PaddingTop = UDim.new(0, 10)
listPad.PaddingBottom = UDim.new(0, 10)
listPad.PaddingLeft = UDim.new(0, 10)
listPad.PaddingRight = UDim.new(0, 12)
listPad.Parent = admList

local listLayout = Instance.new("UIListLayout")
listLayout.Padding = UDim.new(0, 8)
listLayout.SortOrder = Enum.SortOrder.LayoutOrder
listLayout.Parent = admList

local admEmptyLbl = Instance.new("TextLabel")
admEmptyLbl.Size = UDim2.new(1, -40, 0, 80)
admEmptyLbl.Position = UDim2.new(0, 20, 0.5, -20)
admEmptyLbl.BackgroundTransparency = 1
admEmptyLbl.Font = Enum.Font.GothamBold
admEmptyLbl.TextSize = 14
admEmptyLbl.TextWrapped = true
admEmptyLbl.TextColor3 = THEME.TextSub
admEmptyLbl.Visible = false
admEmptyLbl.ZIndex = 23
admEmptyLbl.Parent = adminModal

-- Встроенное окно полного чтения одной идеи (внутри adminModal).
local readerOverlay = Instance.new("Frame")
readerOverlay.Size = UDim2.new(1, 0, 1, 0)
readerOverlay.BackgroundColor3 = THEME.Panel
readerOverlay.BackgroundTransparency = 0.02
readerOverlay.BorderSizePixel = 0
readerOverlay.Active = true
readerOverlay.Visible = false
readerOverlay.ZIndex = 30
readerOverlay.Parent = adminModal
addCorner(readerOverlay, 16)

local readerTitle = Instance.new("TextLabel")
readerTitle.Size = UDim2.new(1, -130, 0, 32)
readerTitle.Position = UDim2.new(0, 20, 0, 14)
readerTitle.BackgroundTransparency = 1
readerTitle.Font = Enum.Font.GothamBlack
readerTitle.TextSize = 17
readerTitle.TextColor3 = Color3.fromRGB(253, 224, 71)
readerTitle.TextXAlignment = Enum.TextXAlignment.Left
readerTitle.ZIndex = 31
readerTitle.Parent = readerOverlay

local readerBack = Instance.new("TextButton")
readerBack.Size = UDim2.new(0, 96, 0, 32)
readerBack.Position = UDim2.new(1, -116, 0, 14)
readerBack.BackgroundColor3 = THEME.Card
readerBack.BorderSizePixel = 0
readerBack.Font = Enum.Font.GothamBold
readerBack.TextSize = 12
readerBack.TextColor3 = THEME.TextMain
readerBack.ZIndex = 31
readerBack.Parent = readerOverlay
addCorner(readerBack, 8)
addStroke(readerBack, THEME.BorderSoft, 1.2, 0.25)

local readerMeta = Instance.new("TextLabel")
readerMeta.Size = UDim2.new(1, -40, 0, 24)
readerMeta.Position = UDim2.new(0, 20, 0, 56)
readerMeta.BackgroundTransparency = 1
readerMeta.Font = Enum.Font.GothamBold
readerMeta.TextSize = 12
readerMeta.TextColor3 = THEME.BorderCyan
readerMeta.TextXAlignment = Enum.TextXAlignment.Left
readerMeta.ZIndex = 31
readerMeta.Parent = readerOverlay

local readerScroll = Instance.new("ScrollingFrame")
readerScroll.Size = UDim2.new(1, -40, 1, -108)
readerScroll.Position = UDim2.new(0, 20, 0, 88)
readerScroll.BackgroundColor3 = THEME.Input
readerScroll.BorderSizePixel = 0
readerScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
readerScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
readerScroll.ScrollBarThickness = 6
readerScroll.ZIndex = 31
readerScroll.Parent = readerOverlay
addCorner(readerScroll, 10)
addStroke(readerScroll, THEME.BorderSoft, 1.1, 0.45)

local readerPad = Instance.new("UIPadding")
readerPad.PaddingTop = UDim.new(0, 14)
readerPad.PaddingBottom = UDim.new(0, 14)
readerPad.PaddingLeft = UDim.new(0, 14)
readerPad.PaddingRight = UDim.new(0, 14)
readerPad.Parent = readerScroll

local readerText = Instance.new("TextLabel")
readerText.Size = UDim2.new(1, 0, 0, 0)
readerText.AutomaticSize = Enum.AutomaticSize.Y
readerText.BackgroundTransparency = 1
readerText.Font = Enum.Font.GothamMedium
readerText.TextSize = 15
readerText.TextWrapped = true
readerText.TextXAlignment = Enum.TextXAlignment.Left
readerText.TextYAlignment = Enum.TextYAlignment.Top
readerText.TextColor3 = THEME.TextMain
readerText.ZIndex = 32
readerText.Parent = readerScroll

-- ── Состояние клиента ────────────────────────────────────────────────────────
local statusState = {
	totalPlaySeconds = 0,
	minPlaySeconds = 3600,
	playRemainingSeconds = 3600,
	nextSubmitAt = 0,
	cooldownRemainingSeconds = 0,
	minLen = 5,
	maxLen = 400,
	fetchedAtClock = os.clock(),
	fetchedServerTime = os.time(),
}
local sending = false
local adminItems = {}
local adminUnreadCount = 0
local pendingDeleteId = nil

local function computeLiveStatus()
	local elapsed = math.max(0, math.floor(os.clock() - statusState.fetchedAtClock))
	local totalPlay = statusState.totalPlaySeconds + elapsed
	local playLeft = math.max(0, statusState.minPlaySeconds - totalPlay)
	local nowServer = statusState.fetchedServerTime + elapsed
	local cdLeft = (statusState.nextSubmitAt > 0) and math.max(0, statusState.nextSubmitAt - nowServer) or 0
	return totalPlay, playLeft, cdLeft
end

local function updateComposerUI()
	compTitle.Text = tr("title")
	compSub.Text = tr("subtitle")
	inputBox.PlaceholderText = tr("placeholder")
	hintLbl.Text = tr("hint", statusState.minLen, statusState.maxLen)

	local curLen = utf8LenSafe(inputBox.Text)
	countLbl.Text = string.format("%d / %d", curLen, statusState.maxLen)
	if curLen > statusState.maxLen then
		countLbl.TextColor3 = THEME.RedText
	elseif curLen >= statusState.minLen then
		countLbl.TextColor3 = THEME.GreenText
	else
		countLbl.TextColor3 = THEME.BorderCyan
	end

	local totalPlay, playLeft, cdLeft = computeLiveStatus()
	local playedMin = math.floor(totalPlay / 60)

	if playLeft > 0 then
		playPillLbl.Text = tr("playNeed", playedMin, formatDuration(playLeft))
		playPillLbl.TextColor3 = THEME.AmberText
		playPillStroke.Color = THEME.Amber
	else
		playPillLbl.Text = tr("playOk", playedMin)
		playPillLbl.TextColor3 = THEME.GreenText
		playPillStroke.Color = THEME.Green
	end

	if cdLeft > 0 then
		dailyPillLbl.Text = tr("dailyUsed", formatDuration(cdLeft))
		dailyPillLbl.TextColor3 = THEME.RedText
		dailyPillStroke.Color = THEME.Red
	else
		dailyPillLbl.Text = tr("dailyOk")
		dailyPillLbl.TextColor3 = THEME.GreenText
		dailyPillStroke.Color = THEME.Green
	end

	if sending then
		sendBtn.Text = tr("sending")
		sendBtn.BackgroundColor3 = THEME.BtnDisabled
		sendBtn.Active = false
	elseif playLeft > 0 then
		sendBtn.Text = tr("lockedPlaytime")
		sendBtn.BackgroundColor3 = THEME.BtnDisabled
		sendBtn.Active = true
	elseif cdLeft > 0 then
		sendBtn.Text = tr("lockedDaily")
		sendBtn.BackgroundColor3 = THEME.BtnDisabled
		sendBtn.Active = true
	else
		sendBtn.Text = tr("send")
		sendBtn.BackgroundColor3 = (curLen >= statusState.minLen and curLen <= statusState.maxLen) and THEME.Green or THEME.BtnDisabled
		sendBtn.Active = true
	end
end

local function applyServerStatus(res)
	if typeof(res) ~= "table" then return end
	statusState.totalPlaySeconds = tonumber(res.totalPlaySeconds) or statusState.totalPlaySeconds
	statusState.minPlaySeconds = tonumber(res.minPlaySeconds) or 3600
	statusState.playRemainingSeconds = tonumber(res.playRemainingSeconds) or 0
	statusState.nextSubmitAt = tonumber(res.nextSubmitAt) or 0
	statusState.cooldownRemainingSeconds = tonumber(res.cooldownRemainingSeconds) or 0
	statusState.minLen = tonumber(res.minLen) or 5
	statusState.maxLen = tonumber(res.maxLen) or 400
	statusState.fetchedAtClock = os.clock()
	statusState.fetchedServerTime = tonumber(res.serverTime) or os.time()
	updateComposerUI()
end

local function refreshStatusFromServer()
	local ok, res = pcall(function()
		return SuggestionsRequest:InvokeServer("GetStatus")
	end)
	if ok and typeof(res) == "table" and res.ok then
		applyServerStatus(res)
	end
end

-- Ограничение ввода по длине (чтобы не терять текст при наборе).
inputBox:GetPropertyChangedSignal("Text"):Connect(function()
	local t = inputBox.Text
	if utf8LenSafe(t) > statusState.maxLen then
		-- Аккуратно обрезаем ровно до maxLen UTF-8 символов.
		local cutPos = utf8.offset(t, statusState.maxLen + 1)
		if cutPos then
			inputBox.Text = string.sub(t, 1, cutPos - 1)
			return
		end
	end
	updateComposerUI()
end)

local function setFeedback(text, color)
	feedbackLbl.Text = text or ""
	feedbackLbl.TextColor3 = color or THEME.TextMain
end

local function closeAll()
	composer.Visible = false
	adminModal.Visible = false
	readerOverlay.Visible = false
	backdrop.Visible = false
	pendingDeleteId = nil
end

local function openComposer()
	adminModal.Visible = false
	readerOverlay.Visible = false
	backdrop.Visible = true
	composer.Visible = true
	setFeedback("", THEME.TextMain)
	updateComposerUI()
	task.spawn(refreshStatusFromServer)
end

-- ── Админ-список предложений ─────────────────────────────────────────────────
local function updateFilterVisuals()
	filterBtns.all.Text = tr("filterAll")
	filterBtns.unread.Text = tr("filterUnread")
	filterBtns.read.Text = tr("filterRead")
	for key, btn in pairs(filterBtns) do
		btn.BackgroundColor3 = (key == activeFilter) and THEME.Purple or THEME.Card
	end
end

local renderAdminList

local function fetchAdminList(forceReload)
	admEmptyLbl.Text = tr("loading")
	admEmptyLbl.Visible = true
	local ok, res = pcall(function()
		return SuggestionsRequest:InvokeServer("AdminGetList", forceReload == true)
	end)
	if not (ok and typeof(res) == "table") then
		admEmptyLbl.Text = tr("errLoad")
		return
	end
	if not res.ok then
		if res.err == "FORBIDDEN" then
			adminItems = {}
			adminUnreadCount = 0
			closeAll()
			return
		end
		admEmptyLbl.Text = tr("errLoad")
		return
	end
	adminItems = (typeof(res.items) == "table") and res.items or {}
	adminUnreadCount = tonumber(res.unreadCount) or 0
	renderAdminList()
end

renderAdminList = function()
	admTitle.Text = tr("adminTitle")
	admStats.Text = tr("adminStats", #adminItems, adminUnreadCount)
	readerTitle.Text = tr("readerTitle")
	readerBack.Text = tr("readerBack")
	updateFilterVisuals()

	for _, ch in ipairs(admList:GetChildren()) do
		if ch:IsA("GuiObject") then
			ch:Destroy()
		end
	end

	local shown = 0
	for idx, item in ipairs(adminItems) do
		local isRead = (item.Read == true)
		local matches = (activeFilter == "all")
			or (activeFilter == "unread" and not isRead)
			or (activeFilter == "read" and isRead)

		if matches then
			shown += 1
			local card = Instance.new("Frame")
			card.LayoutOrder = idx
			card.Size = UDim2.new(1, 0, 0, 0)
			card.AutomaticSize = Enum.AutomaticSize.Y
			card.BackgroundColor3 = isRead and Color3.fromRGB(18, 28, 46) or Color3.fromRGB(24, 38, 66)
			card.BorderSizePixel = 0
			card.ZIndex = 22
			card.Parent = admList
			addCorner(card, 10)
			addStroke(card, isRead and THEME.BorderSoft or THEME.BorderCyan, isRead and 1.0 or 1.4, isRead and 0.55 or 0.2)

			local pad = Instance.new("UIPadding")
			pad.PaddingTop = UDim.new(0, 10)
			pad.PaddingBottom = UDim.new(0, 10)
			pad.PaddingLeft = UDim.new(0, 12)
			pad.PaddingRight = UDim.new(0, 12)
			pad.Parent = card

			local vList = Instance.new("UIListLayout")
			vList.Padding = UDim.new(0, 6)
			vList.SortOrder = Enum.SortOrder.LayoutOrder
			vList.Parent = card

			-- Верхняя строка: статус, автор, дата
			local topRow = Instance.new("Frame")
			topRow.LayoutOrder = 1
			topRow.Size = UDim2.new(1, 0, 0, 20)
			topRow.BackgroundTransparency = 1
			topRow.ZIndex = 23
			topRow.Parent = card

			local badge = Instance.new("TextLabel")
			badge.Size = UDim2.new(0, 86, 1, 0)
			badge.BackgroundColor3 = isRead and Color3.fromRGB(48, 62, 86) or Color3.fromRGB(22, 118, 168)
			badge.BorderSizePixel = 0
			badge.Font = Enum.Font.GothamBlack
			badge.TextSize = 10
			badge.TextColor3 = THEME.TextMain
			badge.Text = isRead and tr("badgeRead") or tr("badgeNew")
			badge.ZIndex = 23
			badge.Parent = topRow
			addCorner(badge, 6)

			local authorLbl = Instance.new("TextLabel")
			authorLbl.Size = UDim2.new(1, -210, 1, 0)
			authorLbl.Position = UDim2.new(0, 94, 0, 0)
			authorLbl.BackgroundTransparency = 1
			authorLbl.Font = Enum.Font.GothamBold
			authorLbl.TextSize = 12
			authorLbl.TextTruncate = Enum.TextTruncate.AtEnd
			authorLbl.TextColor3 = Color3.fromRGB(253, 224, 118)
			authorLbl.TextXAlignment = Enum.TextXAlignment.Left
			local dName = tostring(item.DisplayName or item.Username or "?")
			local uName = tostring(item.Username or "")
			authorLbl.Text = (uName ~= "" and uName ~= dName) and string.format("%s (@%s)", dName, uName) or dName
			authorLbl.ZIndex = 23
			authorLbl.Parent = topRow

			local dateLbl = Instance.new("TextLabel")
			dateLbl.Size = UDim2.new(0, 112, 1, 0)
			dateLbl.Position = UDim2.new(1, -112, 0, 0)
			dateLbl.BackgroundTransparency = 1
			dateLbl.Font = Enum.Font.GothamMedium
			dateLbl.TextSize = 10
			dateLbl.TextColor3 = THEME.TextSub
			dateLbl.TextXAlignment = Enum.TextXAlignment.Right
			dateLbl.Text = formatTimestamp(item.CreatedAt)
			dateLbl.ZIndex = 23
			dateLbl.Parent = topRow

			-- Текст предложения (полностью, с переносами)
			local bodyLbl = Instance.new("TextLabel")
			bodyLbl.LayoutOrder = 2
			bodyLbl.Size = UDim2.new(1, 0, 0, 0)
			bodyLbl.AutomaticSize = Enum.AutomaticSize.Y
			bodyLbl.BackgroundTransparency = 1
			bodyLbl.Font = Enum.Font.GothamMedium
			bodyLbl.TextSize = 13
			bodyLbl.TextWrapped = true
			bodyLbl.TextXAlignment = Enum.TextXAlignment.Left
			bodyLbl.TextYAlignment = Enum.TextYAlignment.Top
			bodyLbl.TextColor3 = THEME.TextMain
			bodyLbl.Text = tostring(item.Text or "")
			bodyLbl.ZIndex = 23
			bodyLbl.Parent = card

			-- Нижняя панель действий
			local actRow = Instance.new("Frame")
			actRow.LayoutOrder = 3
			actRow.Size = UDim2.new(1, 0, 0, 26)
			actRow.BackgroundTransparency = 1
			actRow.ZIndex = 23
			actRow.Parent = card

			local metaLbl = Instance.new("TextLabel")
			metaLbl.Size = UDim2.new(1, -296, 1, 0)
			metaLbl.BackgroundTransparency = 1
			metaLbl.Font = Enum.Font.GothamMedium
			metaLbl.TextSize = 11
			metaLbl.TextColor3 = THEME.TextSub
			metaLbl.TextXAlignment = Enum.TextXAlignment.Left
			metaLbl.TextTruncate = Enum.TextTruncate.AtEnd
			local pMin = math.floor((tonumber(item.PlaySecondsAtSubmit) or 0) / 60)
			local expTs = tonumber(item.ExpiresAt) or ((tonumber(item.CreatedAt) or 0) + 172800)
			local leftSec = math.max(0, expTs - os.time())
			local leftDays = math.floor(leftSec / 86400)
			local leftHours = math.floor((leftSec % 86400) / 3600)
			local leftStr = (leftDays > 0) and string.format("%d%s %d%s", leftDays, tr("dShort"), leftHours, tr("hShort")) or string.format("%d%s", math.max(1, leftHours), tr("hShort"))
			metaLbl.Text = string.format("ID: %s  •  %s  •  %s", tostring(item.UserId or 0), tr("playTag", pMin), tr("ttlTag", leftStr))
			metaLbl.ZIndex = 23
			metaLbl.Parent = actRow

			local expandBtn = Instance.new("TextButton")
			expandBtn.Size = UDim2.new(0, 108, 1, 0)
			expandBtn.Position = UDim2.new(1, -290, 0, 0)
			expandBtn.BackgroundColor3 = Color3.fromRGB(40, 56, 86)
			expandBtn.BorderSizePixel = 0
			expandBtn.Font = Enum.Font.GothamBold
			expandBtn.TextSize = 11
			expandBtn.TextColor3 = THEME.TextMain
			expandBtn.Text = tr("expandBtn")
			expandBtn.ZIndex = 23
			expandBtn.Parent = actRow
			addCorner(expandBtn, 6)

			local toggleReadBtn = Instance.new("TextButton")
			toggleReadBtn.Size = UDim2.new(0, 92, 1, 0)
			toggleReadBtn.Position = UDim2.new(1, -176, 0, 0)
			toggleReadBtn.BackgroundColor3 = isRead and Color3.fromRGB(48, 86, 138) or THEME.Green
			toggleReadBtn.BorderSizePixel = 0
			toggleReadBtn.Font = Enum.Font.GothamBold
			toggleReadBtn.TextSize = 11
			toggleReadBtn.TextColor3 = THEME.TextMain
			toggleReadBtn.Text = isRead and tr("markUnread") or tr("markRead")
			toggleReadBtn.ZIndex = 23
			toggleReadBtn.Parent = actRow
			addCorner(toggleReadBtn, 6)

			local delBtn = Instance.new("TextButton")
			delBtn.Size = UDim2.new(0, 78, 1, 0)
			delBtn.Position = UDim2.new(1, -78, 0, 0)
			local armed = (pendingDeleteId == item.Id)
			delBtn.BackgroundColor3 = armed and Color3.fromRGB(220, 42, 48) or Color3.fromRGB(130, 46, 54)
			delBtn.BorderSizePixel = 0
			delBtn.Font = Enum.Font.GothamBold
			delBtn.TextSize = 11
			delBtn.TextColor3 = THEME.TextMain
			delBtn.Text = armed and tr("confirmDel") or tr("deleteBtn")
			delBtn.ZIndex = 23
			delBtn.Parent = actRow
			addCorner(delBtn, 6)

			expandBtn.MouseButton1Click:Connect(function()
				readerMeta.Text = string.format(
					"%s  •  ID: %s  •  %s  •  %s",
					authorLbl.Text,
					tostring(item.UserId or 0),
					formatTimestamp(item.CreatedAt),
					tr("playTag", pMin)
				)
				readerText.Text = tostring(item.Text or "")
				readerScroll.CanvasPosition = Vector2.new(0, 0)
				readerOverlay.Visible = true
			end)

			toggleReadBtn.MouseButton1Click:Connect(function()
				local targetRead = not isRead
				local ok, res = pcall(function()
					return SuggestionsRequest:InvokeServer("AdminMarkRead", item.Id, targetRead)
				end)
				if ok and typeof(res) == "table" and res.ok then
					item.Read = targetRead
					adminUnreadCount = tonumber(res.unreadCount) or adminUnreadCount
					pendingDeleteId = nil
					renderAdminList()
				end
			end)

			delBtn.MouseButton1Click:Connect(function()
				if pendingDeleteId ~= item.Id then
					pendingDeleteId = item.Id
					renderAdminList()
					return
				end
				pendingDeleteId = nil
				local ok, res = pcall(function()
					return SuggestionsRequest:InvokeServer("AdminDelete", item.Id)
				end)
				if ok and typeof(res) == "table" and res.ok then
					for i = #adminItems, 1, -1 do
						if adminItems[i].Id == item.Id then
							table.remove(adminItems, i)
							break
						end
					end
					adminUnreadCount = tonumber(res.unreadCount) or adminUnreadCount
					renderAdminList()
				end
			end)
		end
	end

	admEmptyLbl.Text = tr("empty")
	admEmptyLbl.Visible = (shown == 0)
end

local function openAdminModal()
	-- Клиентская защита (главная проверка всегда на сервере в SuggestionsServer / AdminAuth).
	if player:GetAttribute("Suggest_IsAdmin") == false then
		return
	end
	composer.Visible = false
	readerOverlay.Visible = false
	pendingDeleteId = nil
	backdrop.Visible = true
	adminModal.Visible = true
	renderAdminList()
	task.spawn(fetchAdminList)
end

-- ── Обработка отправки ───────────────────────────────────────────────────────
sendBtn.MouseButton1Click:Connect(function()
	if sending then return end

	local _, playLeft, cdLeft = computeLiveStatus()
	if playLeft > 0 then
		setFeedback(tr("errNeedPlay", formatDuration(playLeft)), THEME.AmberText)
		return
	end
	if cdLeft > 0 then
		setFeedback(tr("errDaily", formatDuration(cdLeft)), THEME.RedText)
		return
	end

	local raw = inputBox.Text
	local trimmed = string.gsub(raw, "^%s+", "")
	trimmed = string.gsub(trimmed, "%s+$", "")
	local len = utf8LenSafe(trimmed)
	if len < statusState.minLen or string.gsub(trimmed, "[%p%s]+", "") == "" then
		setFeedback(tr("errShort", statusState.minLen), THEME.AmberText)
		return
	end
	if len > statusState.maxLen then
		setFeedback(tr("errLong", statusState.maxLen), THEME.RedText)
		return
	end

	sending = true
	updateComposerUI()
	setFeedback("", THEME.TextMain)

	local ok, res = pcall(function()
		return SuggestionsRequest:InvokeServer("Submit", trimmed)
	end)
	sending = false

	if not (ok and typeof(res) == "table") then
		setFeedback(tr("errSave"), THEME.RedText)
		updateComposerUI()
		return
	end
	if res.status then
		applyServerStatus(res.status)
	end

	if res.ok then
		inputBox.Text = ""
		setFeedback(tr("sentOk"), THEME.GreenText)
	else
		local err = tostring(res.err or "")
		if err == "NEED_PLAYTIME" then
			local _, pL = computeLiveStatus()
			setFeedback(tr("errNeedPlay", formatDuration(pL)), THEME.AmberText)
		elseif err == "DAILY_LIMIT" then
			local _, _, cL = computeLiveStatus()
			setFeedback(tr("errDaily", formatDuration(cL)), THEME.RedText)
		elseif err == "TOO_SHORT" or err == "INVALID_TEXT" then
			setFeedback(tr("errShort", statusState.minLen), THEME.AmberText)
		elseif err == "TOO_LONG" then
			setFeedback(tr("errLong", statusState.maxLen), THEME.RedText)
		elseif err == "FILTER_FAILED" then
			setFeedback(tr("errFilter"), THEME.RedText)
		elseif err == "BUSY" or err == "DEBOUNCE" then
			setFeedback(tr("errBusy"), THEME.AmberText)
		elseif err == "RATE_LIMITED" then
			setFeedback(tr("errRate"), THEME.RedText)
		else
			setFeedback(tr("errSave"), THEME.RedText)
		end
	end
	updateComposerUI()
end)

-- ── Подключения кнопок и событий ─────────────────────────────────────────────
compClose.MouseButton1Click:Connect(closeAll)
admClose.MouseButton1Click:Connect(closeAll)
backdrop.MouseButton1Click:Connect(closeAll)
admRefresh.MouseButton1Click:Connect(function()
	pendingDeleteId = nil
	task.spawn(fetchAdminList, true)
end)
readerBack.MouseButton1Click:Connect(function()
	readerOverlay.Visible = false
end)

for fKey, btn in pairs(filterBtns) do
	btn.MouseButton1Click:Connect(function()
		activeFilter = fKey
		pendingDeleteId = nil
		renderAdminList()
	end)
end

SuggestionsNotify.OnClientEvent:Connect(function(kind, payload)
	if kind == "OpenComposer" then
		openComposer()
	elseif kind == "UnreadCount" then
		adminUnreadCount = math.max(0, math.floor(tonumber(payload) or 0))
		if adminModal.Visible then
			admStats.Text = tr("adminStats", #adminItems, adminUnreadCount)
		end
	end
end)

OpenAdminEvent.Event:Connect(function()
	openAdminModal()
end)

UserInputService.InputBegan:Connect(function(input, gp)
	if gp then return end
	if input.KeyCode == Enum.KeyCode.Escape then
		if readerOverlay.Visible then
			readerOverlay.Visible = false
		elseif composer.Visible or adminModal.Visible then
			closeAll()
		end
	end
end)

player:GetAttributeChangedSignal("Setting_Language"):Connect(function()
	updateComposerUI()
	if adminModal.Visible then
		renderAdminList()
	end
	local b = Workspace:FindFirstChild("SuggestionsBoard")
	if b then localizeBoardModel(b) end
end)

-- Живое обновление таймеров (1с), пока открыто окно отправки.
task.spawn(function()
	while true do
		task.wait(1)
		if composer.Visible then
			updateComposerUI()
		end
	end
end)

-- Начальная инициализация локализованных подписей.
updateComposerUI()
updateFilterVisuals()