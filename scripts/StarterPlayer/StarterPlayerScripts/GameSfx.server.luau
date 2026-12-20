--[[
	GameSfx.lua  («GameSfx»)
	Тип: LocalScript
	Где лежит: StarterPlayer > StarterPlayerScripts
	Назначение: единый клиентский звуковой слой — конфиг звуков в SoundService.SfxBank,
	глобальный перехват кликов по ВСЕМ GuiButton в PlayerGui (ButtonTap/WindowClose + эвристики
	по тексту кнопки), звуки событий вовлечения (EngagementNotify), открытие копилки (PiggyBankOpen),
	а также канал ReplicatedStorage.PlaySfxEvent (если его нет — создаётся BindableEvent).
	Особые имена: "CaseTick" (extraArg = прогресс 0..1 → затухание и тон), "CaseSpinStop" (глушит тики).
]]

-- Единый клиентский скрипт звуков UI и событий (GameSfx).
-- Положи как LocalScript в StarterPlayer > StarterPlayerScripts.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local ContentProvider = game:GetService("ContentProvider")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local SoundConfig = {
	Muted = (player:GetAttribute("Setting_SfxEnabled") == false),

	Items = {
		ButtonTap = {
			Id = "rbxassetid://5852470908",
			Volume = 0.25,
			Cooldown = 0.06,
			PitchRange = { 0.96, 1.04 },
		},
		-- Короткий тик при заходе полосы на ячейку предмета
		CaseTick = {
			Id = "rbxassetid://134329097481839",
			Volume = 0.38,
			Cooldown = 0.02,
			PitchRange = { 1.34, 1.44 },
		},
		WindowOpen = {
			Id = "",
			Volume = 0.30,
			Cooldown = 0.25,
			PitchRange = { 0.98, 1.02 },
		},
		WindowClose = {
			Id = "rbxassetid://137872392480008",
			Volume = 0.30,
			Cooldown = 0.15,
			PitchRange = { 0.98, 1.02 },
		},
		ClaimReward = {
			Id = "",
			Volume = 0.45,
			Cooldown = 0.30,
			PitchRange = { 0.97, 1.03 },
		},
		ContractReady = {
			Id = "",
			Volume = 0.38,
			Cooldown = 1.50,
			PitchRange = { 1.00, 1.00 },
		},
		BankDeposit = {
			Id = "",
			Volume = 0.32,
			Cooldown = 0.14,
			PitchRange = { 0.96, 1.04 },
		},
		BankWithdraw = {
			Id = "",
			Volume = 0.30,
			Cooldown = 0.14,
			PitchRange = { 0.96, 1.04 },
		},
		BankCollect = {
			Id = "",
			Volume = 0.50,
			Cooldown = 0.40,
			PitchRange = { 0.98, 1.02 },
		},
		EventStart = {
			Id = "",
			Volume = 0.42,
			Cooldown = 2.00,
			PitchRange = { 1.00, 1.00 },
		},
		Announcement = {
			Id = "rbxassetid://120472581568111",
			Volume = 0.45,
			Cooldown = 2.00,
			PitchRange = { 1.00, 1.00 },
		},
		PollStart = {
			Id = "",
			Volume = 0.35,
			Cooldown = 2.00,
			PitchRange = { 1.00, 1.00 },
		},

		-- ═══════════════════════════════════════════════════════════════════
		-- ⭐ ВЫПАДЕНИЕ ПРЕДМЕТА ИЗ КЕЙСА (CS:GO-style)
		-- Сюда можно вставить СВОИ SoundId (rbxassetid://ЧИСЛО) из Creator Store.
		-- Пока Id = "" — играется ФОЛБЭК-композиция из уже существующих звуков
		-- (см. CASE_UNBOX_RECIPES ниже). Так работает сразу, без загрузки ассетов.
		-- Уровни: обычный → редкий → эпик → легендарка (мутация).
		-- ═══════════════════════════════════════════════════════════════════
		-- ═══════════════════════════════════════════════════════════════
		-- ЗВУКИ ВЫПАДЕНИЯ — КИНЕМАТОГРАФИЧНАЯ ПАЛИТРА (как в CS:GO/CS2)
		-- Никаких джинглов и «получил предмет». Только:
		--   райзеры (build-up), свуши (whoosh), импакты (impact/bass)
		-- Все ID из Creator Store / партнёрские Pro Sound Effects + Roblox.
		-- ═══════════════════════════════════════════════════════════════

		-- РАЙЗЕР: восходящий свуш перед импактом (главный «свууп» CS:GO)
		UnboxRiser = {
			Id = "rbxassetid://9125805579", -- Rising Whoosh Hissing Build Up Ascending
			Volume = 0.50,
			Cooldown = 0.10,
			PitchRange = { 1.00, 1.00 },
		},
		-- СВУШ: короткий пролёт воздуха
		UnboxSwoosh = {
			Id = "rbxassetid://9126229255", -- Whoosh By Fast Airy Swooshing
			Volume = 0.46,
			Cooldown = 0.10,
			PitchRange = { 1.00, 1.00 },
		},
		-- ИМПАКТ: низкий бас-удар (Sonic Boom Low End) — сердце звука
		UnboxBoom = {
			Id = "rbxassetid://9120769331", -- Wind Whoosh Sonic Boom Low End Impact
			Volume = 0.62,
			Cooldown = 0.10,
			PitchRange = { 1.00, 1.00 },
		},
		-- БОЛЬШОЙ ВЗРЫВ: для редких дропов
		UnboxBlast = {
			Id = "rbxassetid://9120705982", -- Whoosh Explosion 1
			Volume = 0.58,
			Cooldown = 0.10,
			PitchRange = { 1.00, 1.00 },
		},
		-- СИНТ-СВЕЛЛ: холодный «райзер» для эпика
		UnboxSynthSwell = {
			Id = "rbxassetid://9119803633", -- Synth Cicada Fuzzy Shimmer Rizzy Swell
			Volume = 0.40,
			Cooldown = 0.10,
			PitchRange = { 1.00, 1.00 },
		},
		-- СИНТ-РИП: резкий разрыв для легендарки
		UnboxSynthRip = {
			Id = "rbxassetid://9117299680", -- Phasey Synth Rip By Rizzy Static
			Volume = 0.44,
			Cooldown = 0.10,
			PitchRange = { 1.00, 1.00 },
		},
		-- ДРОБЬ: нарастание перед легендаркой
		UnboxDrumRoll = {
			Id = "rbxassetid://1840444182", -- Drum Rolls (A) — APM Music
			Volume = 0.42,
			Cooldown = 0.10,
			PitchRange = { 1.00, 1.00 },
		},
		-- ТЯЖЁЛЫЙ ТОЛЧОК: финальный удар по земле
		UnboxThud = {
			Id = "rbxassetid://9113500760", -- Body Hit Metal Pipe Impacts 7
			Volume = 0.44,
			Cooldown = 0.10,
			PitchRange = { 1.00, 1.00 },
		},
		-- МЕТАЛЛИЧЕСКИЙ ЛЯЗГ: «затвор кейса» — CS:GO-деталь
		UnboxMetal = {
			Id = "rbxassetid://9116746283", -- Metal Pipe Drop 4
			Volume = 0.38,
			Cooldown = 0.10,
			PitchRange = { 1.00, 1.00 },
		},

		-- ═══════════════════════════════════════════════════════════════
		-- ЗВУКИ ОБЪЯВЛЕНИЙ ИВЕНТОВ (играют ОДИН РАЗ перед началом)
		-- Кинематографичные: брам, гонг, колокол, райзер. Без мелодий.
		-- ═══════════════════════════════════════════════════════════════

		-- БРАМ: тот самый трейлерный «DUNNN» — низкий духовой удар
		Braam = {
			Id = "rbxassetid://1837834066", -- APM: 4.8с, 75% энергии в низких
			Volume = 0.85,
			Cooldown = 0.20,
			PitchRange = { 1.00, 1.00 },
		},
		-- КОРОТКИЙ БРАМ: двойной «ДУН-ДУН» для скидки
		BraamShort = {
			Id = "rbxassetid://1837834212", -- APM: 1.7с
			Volume = 0.72,
			Cooldown = 0.20,
			PitchRange = { 1.00, 1.00 },
		},
		-- БРАМ РАЗВЁРНУТЫЙ: для золотого часа
		BraamLong = {
			Id = "rbxassetid://1837831782", -- APM: 8с, пик в самом начале
			Volume = 0.80,
			Cooldown = 0.20,
			PitchRange = { 1.00, 1.00 },
		},
		-- ОРКЕСТРОВЫЙ ХИТ: тот самый «царский» аккорд для золотого часа
		RoyalHit = {
			Id = "rbxassetid://1844567848", -- APM: оркестровый удар, 81% низа
			Volume = 1.00,                  -- сам по себе тихий, усилен наложением
			Cooldown = 0.20,
			PitchRange = { 1.00, 1.00 },
		},
		-- МАГИЧЕСКИЙ ШАЙМЕР: мерцающая подложка, тянется долго
		MagicShimmer = {
			Id = "rbxassetid://1838221720", -- APM: 13с, мягкие блики
			Volume = 0.72,
			Cooldown = 0.20,
			PitchRange = { 1.00, 1.00 },
		},
		-- МЯГКИЙ СВЭЛЛ: тёплое нарастание без резкой атаки.
		-- Заменил ГОНГ: он долбил в уши (+9дБ над остальными объявлениями)
		SoftSwell = {
			Id = "rbxassetid://1841700692", -- APM: 6.9с, мягкая атака
			Volume = 1.30,                  -- сам по себе тихий, компенсируем
			Cooldown = 0.20,
			PitchRange = { 1.00, 1.00 },
		},
		-- ГОНГ оставлен в конфиге, но больше не используется в объявлениях
		Gong = {
			Id = "rbxassetid://1836376248", -- APM: 20с, пик 0.95с
			Volume = 0.62,
			Cooldown = 0.20,
			PitchRange = { 1.00, 1.00 },
		},
		-- КОЛОКОЛ: короткий звон (6с)
		Bell = {
			Id = "rbxassetid://1835336539", -- APM
			Volume = 0.70,
			Cooldown = 0.20,
			PitchRange = { 1.00, 1.00 },
		},
		-- РАЙЗЕР ДЛИННЫЙ: 19.6с, кульминация на 8.55с — для «Аномалии»
		RiserLong = {
			Id = "rbxassetid://1845262222", -- APM
			Volume = 0.70,
			Cooldown = 0.20,
			PitchRange = { 1.00, 1.00 },
		},
		-- РАЙЗЕР СРЕДНИЙ: 11.8с, пик 7.94с
		RiserMid = {
			Id = "rbxassetid://1843028140", -- APM
			Volume = 0.66,
			Cooldown = 0.20,
			PitchRange = { 1.00, 1.00 },
		},
		-- НАМЁК: тихий суб-бас пульс за 10с до старта.
		-- Это НЕ объявление — просто «что-то будет». Тише в 4 раза.
		EventHint = {
			Id = "rbxassetid://9120769331", -- тот же Sonic Boom Low End, но приглушённый
			Volume = 0.13,
			Cooldown = 0.50,
			PitchRange = { 0.80, 0.80 },
		},
		-- ФОНОВЫЙ ГУЛ ИВЕНТА: 129с дрона, играет ЛУПОМ всё время ивента
		-- (тихо, 0.055 — чтобы не мешать, но создавать «атмосферу»)
		EventDrone = {
			Id = "rbxassetid://1843769319", -- APM: 129с, ровный дрон
			Volume = 0.06,
			Cooldown = 0.50,
			PitchRange = { 1.00, 1.00 },
		},
		-- БОЛЬШОЙ ИМПАКТ для объявлений (31с, но берём начало)
		ImpactBig = {
			Id = "rbxassetid://1841407641", -- APM: 55% низа
			Volume = 0.62,
			Cooldown = 0.20,
			PitchRange = { 1.00, 1.00 },
		},
	},
}

local folder = SoundService:FindFirstChild("SfxBank")
if not folder then
	folder = Instance.new("Folder")
	folder.Name = "SfxBank"
	folder.Parent = SoundService
end

-- ═══════════════════════════════════════════════════════════════════════
-- SoundGroup «EventAnnounce» — с компрессором.
-- Зачем: объявления собираются из 3-5 слоёв, которые складываются.
-- Без компрессора тихий удар «тонет», а громкий — бьёт в уши.
-- Компрессор выравнивает: тихое подтягивает, громкое придерживает.
-- Параметры подобраны 1-в-1 под audio/events/*.mp3.
-- ═══════════════════════════════════════════════════════════════════════
local announceGroup = SoundService:FindFirstChild("EventAnnounceGroup")
if not announceGroup then
	announceGroup = Instance.new("SoundGroup")
	announceGroup.Name = "EventAnnounceGroup"
	-- ГРОМКОСТЬ ОБЪЯВЛЕНИЙ: 0.42 — объявление должно ПРЕДУПРЕЖДАТЬ,
	-- а не пугать. Поднимать/опускать только здесь, один параметр на всё.
	announceGroup.Volume = 0.42
	announceGroup.Parent = SoundService

	-- Компрессор
	local comp = Instance.new("CompressorSoundEffect")
	comp.Name = "AnnounceCompressor"
	comp.Threshold = -16      -- = линейный 0.158, как в собранном mp3
	comp.Ratio = 2.5
	comp.Attack = 0.006
	comp.Release = 0.20
	comp.GainMakeup = 3       -- = ×1.4, подтягиваем тихое обратно
	comp.Parent = announceGroup

	-- Эквалайзер: убираем «долбёжку» в низах, добавляем тела
	local eq = Instance.new("EqualizerSoundEffect")
	eq.Name = "AnnounceEQ"
	eq.LowGain = -4           -- убирает бум в уши
	eq.MidGain = 2.5          -- разборчивость
	eq.HighGain = 0
	eq.Parent = announceGroup

	-- Лёгкий реверб для «зала», как в mp3
	local rev = Instance.new("ReverbSoundEffect")
	rev.Name = "AnnounceReverb"
	rev.DecayTime = 2.6
	rev.Density = 0.72
	rev.Diffusion = 0.85
	rev.DryLevel = -3
	rev.WetLevel = -8
	rev.Parent = announceGroup
end

local sounds = {}
local toPreload = {}

for name, entry in pairs(SoundConfig.Items) do
	if typeof(entry.Id) == "string" and string.match(entry.Id, "^rbxassetid://%d+$") then
		local s = Instance.new("Sound")
		s.Name = name
		s.SoundId = entry.Id
		s.Volume = tonumber(entry.Volume) or 0.3
		s.SoundGroup = nil
		s.Parent = folder
		sounds[name] = s
		table.insert(toPreload, s)
	end
end

if #toPreload > 0 then
	task.spawn(function()
		pcall(function()
			ContentProvider:PreloadAsync(toPreload)
		end)
	end)
end

local lastTime = {}
local rng = Random.new()

local function stopSound(name)
	local s = sounds[name]
	if s then
		s:Stop()
		s.TimePosition = 0
	end
end

local function play(name, volumeOverride, pitchOverride)
	if SoundConfig.Muted then return end
	local entry = SoundConfig.Items[name]
	local s = sounds[name]
	if not entry or not s then return end

	local now = os.clock()
	local cd = tonumber(entry.Cooldown) or 0.06
	if now - (lastTime[name] or -100) < cd then
		return
	end
	lastTime[name] = now

	local vol = typeof(volumeOverride) == "number" and volumeOverride or (tonumber(entry.Volume) or 0.3)
	s.Volume = math.clamp(vol, 0, 1)

	if typeof(pitchOverride) == "number" then
		s.PlaybackSpeed = math.clamp(pitchOverride, 0.25, 4)
	else
		local pMin = (typeof(entry.PitchRange) == "table" and tonumber(entry.PitchRange[1])) or 1
		local pMax = (typeof(entry.PitchRange) == "table" and tonumber(entry.PitchRange[2])) or pMin
		s.PlaybackSpeed = rng:NextNumber(math.min(pMin, pMax), math.max(pMin, pMax))
	end

	s:Stop()
	s.TimePosition = 0
	s:Play()
end

-- ═══════════════════════════════════════════════════════════════════════
-- ВЫПАДЕНИЕ ИЗ КЕЙСА: слоистый звук CS:GO-style
-- ═══════════════════════════════════════════════════════════════════════
-- Проигрывает ОДИН слой, клонируя Sound: слои не глушат друг друга и
-- не упираются в Cooldown обычного play().
local activeLayers = 0
local MAX_LAYERS = 14

-- playLayer: проигрывает ОДИН слой композиции.
-- opts:
--   TimePosition — с какой секунды начать (взять САМЫЙ ГРОМКИЙ кусок сэмпла)
--   Duration     — сколько играть, потом стоп (чтобы хвост 5-7с не замазывал кадр)
--   FadeOut      — плавное затухание в конце (сек)
-- КРИТИЧНО: райзер длится 1.14с и кульминирует на 0.71с. Мы стартуем его
-- заранее и обрезаем ровно на ударе — «свуп» приходит прямо в импакт, как в CS:GO.
local function playLayer(name, volume, pitch, isClone, opts)
	if SoundConfig.Muted then return end
	local src = sounds[name]
	if not src then return end

	if not isClone and activeLayers >= MAX_LAYERS then return end

	local layer
	if isClone then
		layer = src
	else
		layer = src:Clone()
		layer.Name = name .. "_UnboxLayer"
		layer.Parent = folder
		activeLayers += 1
	end

	layer.Volume = math.clamp(tonumber(volume) or 0.4, 0, 1)
	layer.PlaybackSpeed = math.clamp(tonumber(pitch) or 1, 0.25, 4)
	-- Слои объявлений идут через компрессор+эквалайзер+реверб
	if opts and opts.Group then
		layer.SoundGroup = announceGroup
	end

	local lifetime = 6

	local function startPlayback()
		if not layer or not layer.Parent then return end
		if opts and tonumber(opts.TimePosition) and tonumber(opts.TimePosition) > 0 then
			pcall(function() layer.TimePosition = tonumber(opts.TimePosition) end)
		end
		layer:Play()

		if opts and tonumber(opts.Duration) then
			local dur = tonumber(opts.Duration)
			local fade = tonumber(opts.FadeOut) or 0
			if dur > 0 then lifetime = dur + 0.25 end
			if dur > 0 and fade > 0 then
				task.delay(math.max(0, dur - fade), function()
					if not layer or not layer.Parent then return end
					TweenService:Create(layer, TweenInfo.new(fade, Enum.EasingStyle.Linear), { Volume = 0 }):Play()
				end)
			end
		end
	end

	if layer.IsLoaded then
		startPlayback()
	else
		local played = false
		local loadConn
		loadConn = layer.Loaded:Connect(function()
			if played then return end
			played = true
			if loadConn then loadConn:Disconnect() end
			startPlayback()
		end)
		layer:Play()
		task.delay(0.35, function()
			if played then return end
			played = true
			if loadConn then loadConn:Disconnect() end
			startPlayback()
		end)
	end

	task.delay(lifetime, function()
		if isClone then
			if layer and layer.Parent then
				layer.Volume = 0
				pcall(function() layer:Stop() end)
				task.delay(0.3, function()
					if layer and layer.Parent then pcall(function() layer:Destroy() end) end
				end)
			end
		else
			activeLayers = math.max(0, activeLayers - 1)
			if layer and layer.Parent then
				pcall(function() layer:Stop() end)
				layer:Destroy()
			end
		end
	end)
end

-- ═══════════════════════════════════════════════════════════════════════
-- КОМПОЗИЦИИ ВЫПАДЕНИЯ — как в CS:GO/CS2.
-- Формат слоя: { задержка, имя, громкость, тон, opts }
--   opts.TimePosition — с какой секунды взять сэмпл
--   opts.Duration     — сколько играть (обрезаем хвост)
--   opts.FadeOut      — мягкое затухание в конце
--   opts.Looped       — зациклить (для длинного райзера)
--
-- Реальные длительности сэмплов (замерено на живых ассетах):
--   Riser 1.14с (кульминация 0.71с) | Swoosh 1.02с (пик 0.18с)
--   Boom 5.83с (пик 0.30с) | Blast 1.75с (пик 0.11с) | Thud 0.71с (пик 0.01с)
--   Metal 4.11с | SynthRip 3.02с | DrumRoll 8.28с | SynthSwell 6.89с
-- ═══════════════════════════════════════════════════════════════════════
local CASE_UNBOX_RECIPES = {

	-- ─── ТИР 1 · ШИРПОТРЕБ · 0.95с ───────────────────────────────────────
	-- Коротко и сдержанно: свуш → низкий удар → металлический клинк.
	-- Никакой мелодии — просто «предмет материализовался».
	CaseUnbox = {
		{ 0.00, "UnboxSwoosh", 0.46, 1.20, { TimePosition = 0.00, Duration = 0.32, FadeOut = 0.10 } },
		{ 0.22, "UnboxBoom",   0.62, 1.05, { TimePosition = 0.28, Duration = 0.55, FadeOut = 0.30 } },
		{ 0.30, "UnboxMetal",  0.30, 1.30, { TimePosition = 0.52, Duration = 0.34, FadeOut = 0.14 } },
	},

	-- ─── ТИР 2 · ЗАСЕКРЕЧЕННОЕ · 1.25с ───────────────────────────────────
	-- Райзер обрезается РОВНО на своём пике (0.71с) — туда же бьёт удар.
	-- Свууп «влетает» в импакт, а не живёт отдельно, как раньше.
	CaseUnboxRare = {
		{ 0.00, "UnboxRiser",  0.62, 1.06, { Duration = 0.72, FadeOut = 0.05 } },
		{ 0.70, "UnboxBoom",   0.80, 1.00, { TimePosition = 0.28, Duration = 0.62, FadeOut = 0.35 } },
		{ 0.72, "UnboxBlast",  0.52, 1.08, { TimePosition = 0.08, Duration = 0.40, FadeOut = 0.18 } },
		{ 0.86, "UnboxMetal",  0.26, 1.22, { TimePosition = 0.52, Duration = 0.30, FadeOut = 0.12 } },
	},

	-- ─── ТИР 3 · ТАЙНОЕ · 1.65с ──────────────────────────────────────────
	-- Двойной райзер (воздух + синт) → БОЛЬШОЙ удар → взрыв → толчок.
	-- SynthSwell сам по себе очень тихий (RMS 0.011) — громкость поднята до 0.55.
	CaseUnboxEpic = {
		{ 0.00, "UnboxRiser",      0.66, 1.00, { Duration = 0.74, FadeOut = 0.05 } },
		{ 0.05, "UnboxSynthSwell", 0.55, 1.04, { TimePosition = 0.60, Duration = 0.66, FadeOut = 0.25 } },
		{ 0.72, "UnboxBoom",       0.92, 0.94, { TimePosition = 0.28, Duration = 0.80, FadeOut = 0.45 } },
		{ 0.74, "UnboxBlast",      0.62, 1.00, { TimePosition = 0.08, Duration = 0.50, FadeOut = 0.22 } },
		{ 0.92, "UnboxThud",       0.52, 0.98, { TimePosition = 0.00, Duration = 0.40, FadeOut = 0.18 } },
	},

	-- ─── ТИР 4 · РЕДКИЙ / МУТАЦИЯ · 2.45с ────────────────────────────────
	-- Дробь → ризенг → синт-рип → МАКСИМАЛЬНЫЙ удар → взрыв → толчок → клинк.
	-- Восемь слоёв, но это всё ОДИН удар, а не мелодия.
	CaseUnboxLegendary = {
		{ 0.00, "UnboxDrumRoll",   0.44, 1.00, { TimePosition = 1.20, Duration = 0.78, FadeOut = 0.18 } },
		{ 0.02, "UnboxRiser",      0.72, 0.94, { Duration = 1.06, FadeOut = 0.08 } },
		{ 0.10, "UnboxSynthSwell", 0.62, 0.98, { TimePosition = 0.55, Duration = 0.98, FadeOut = 0.30 } },
		{ 0.86, "UnboxSynthRip",   0.50, 0.92, { TimePosition = 1.55, Duration = 0.44, FadeOut = 0.16 } },
		{ 1.08, "UnboxBoom",       1.00, 0.86, { TimePosition = 0.28, Duration = 1.10, FadeOut = 0.60 } },
		{ 1.10, "UnboxBlast",      0.72, 0.94, { TimePosition = 0.08, Duration = 0.65, FadeOut = 0.28 } },
		{ 1.30, "UnboxThud",       0.62, 0.92, { TimePosition = 0.00, Duration = 0.50, FadeOut = 0.20 } },
		{ 1.44, "UnboxMetal",      0.34, 1.06, { TimePosition = 0.52, Duration = 0.55, FadeOut = 0.25 } },
	},
}

-- ═══════════════════════════════════════════════════════════════════════
-- ОБЪЯВЛЕНИЯ ИВЕНТОВ — играют ОДИН РАЗ перед стартом, как в трейлере.
-- Формат тот же: { задержка, имя, громкость, тон, opts }
-- Каждое ~2.3-4.4с. Задача: заставить игрока поднять голову.
-- ═══════════════════════════════════════════════════════════════════════
local LIVE_EVENT_ANNOUNCE = {

	-- ⚡ ВСПЛЕСК МУТАЦИЙ — райзер влетает в брам, сверху синт-удар.
	--   Райзер обрезан на 2.30с (до пика 8.55с), удар точно на браме.
	MutationSurge = {
		{ 0.00, "RiserLong",  0.46, 1.00, { Duration = 2.22, FadeOut = 0.10 } },
		{ 1.90, "Braam",      0.58, 0.96, { Duration = 1.65, FadeOut = 0.45 } },
		{ 2.05, "UnboxBlast", 0.34, 1.00, { TimePosition = 0.08, Duration = 1.20, FadeOut = 0.40 } },
	},

	-- 👑 ЗОЛОТОЙ ЧАС — колокол → мягкий свэлл. «Царский», но БЕЗ долбёжки.
	-- Раньше здесь били одновременно брам и гонг → пик 0.368 RMS (в 2 раза
	-- громче остальных). Теперь плавное нарастание и тихий колокол.
	GoldenHour = {
		-- Подложка стартует сразу и «мерцает», удар приходит на 0.18с.
		-- Хвост тянется до ~3.9с — самый длинный из всех объявлений,
		-- потому что золотой час и должен чувствоваться «царственно».
		{ 0.00, "MagicShimmer", 1.00, 1.00, { TimePosition = 0.45, Duration = 3.40, FadeOut = 1.30 } },
		-- Удар идёт ТРЕМЯ наложениями по 14мс: Roblox не даёт Volume > 1,
		-- поэтому «толщина» набирается суммой, а не одним громким слоем.
		-- Собрано 1-в-1 как audio/events/GoldenHour.mp3 (RMS 0.090, как у мутаций).
		{ 0.180, "RoyalHit", 0.90, 1.00, { Duration = 2.40, FadeOut = 0.60 } },
		{ 0.194, "RoyalHit", 0.78, 1.00, { Duration = 2.40, FadeOut = 0.60 } },
		{ 0.208, "RoyalHit", 0.66, 1.00, { Duration = 2.40, FadeOut = 0.60 } },
		{ 0.222, "RoyalHit", 0.54, 1.00, { Duration = 2.40, FadeOut = 0.60 } },
	},

	-- 🔥 СКИДКА НА КЕЙСЫ — двойной брам «ДУН-ДУН», как стук в дверь.
	BlackMarketSale = {
		{ 0.00, "BraamShort", 0.60, 1.04, { Duration = 0.55, FadeOut = 0.18 } },
		{ 0.62, "Braam",      0.70, 0.98, { Duration = 1.70, FadeOut = 0.45 } },
		{ 1.10, "UnboxThud",  0.52, 1.06, { TimePosition = 0.00, Duration = 0.50, FadeOut = 0.18 } },
	},

	-- 🌀 АНОМАЛИЯ — длинный райзер, потом МАКСИМАЛЬНЫЙ брам + огромный импакт.
	AnomalyFever = {
		{ 0.00, "RiserMid",  0.46, 1.00, { Duration = 2.70, FadeOut = 0.10 } },
		{ 2.30, "Braam",     0.56, 0.92, { Duration = 2.10, FadeOut = 0.55 } },
		{ 2.40, "ImpactBig", 0.36, 0.94, { Duration = 1.40, FadeOut = 0.50 } },
	},
}

-- ═══════════════════════════════════════════════════════════════════════
-- ГРОМКОСТЬ ОБЪЯВЛЕНИЙ ИВЕНТОВ
-- Единый множитель на событие: применяется в playLiveEventAnnounce при
-- каждом запуске, поэтому повторный старт ивента не возвращает звук
-- на максимум. Все объявления событий — мягкие: остальные ивенты 0.65,
-- «Золотой час» глушил уши стеком RoyalHit ×4 — теперь минус 85% (0.15).
local LIVE_EVENT_VOLUME_MULT = {
	MutationSurge = 0.65,
	GoldenHour = 0.15,
	BlackMarketSale = 0.65,
	AnomalyFever = 0.65,
}

-- Общее объявление (не ивент, а сообщение сервера) — тоже «объявление»
local ANNOUNCE_GENERIC = {
	{ 0.00, "BraamShort", 0.48, 1.00, { Duration = 0.50, FadeOut = 0.15 } },
	{ 0.58, "Braam",      0.52, 0.90, { Duration = 1.20, FadeOut = 0.40 } },
}

local function playUnboxFallback(kind)
	local recipe = CASE_UNBOX_RECIPES[kind]
	if not recipe then return end
	for _, layer in ipairs(recipe) do
		local delay, sndName, vol, pitch, opts = layer[1], layer[2], layer[3], layer[4], layer[5]
		if delay <= 0 then
			playLayer(sndName, vol, pitch, nil, opts)
		else
			task.delay(delay, function()
				playLayer(sndName, vol, pitch, nil, opts)
			end)
		end
	end
end

local function playUnbox(kind)
	if SoundConfig.Muted then return end
	playUnboxFallback(kind)
end

-- [LIVE EVENTS] Отдельный стартовый звук события по asset-id из конфига
-- (StartSfxId в LiveEventsConfig): один мягкий слой через ту же группу
-- объявления (компрессор+эквалайзер+реверб), что и рецепты выше.
-- Пустой/битый ID сюда не попадает — вызывающий код уходит в рецепт.
local function playEventStingById(soundId, volume)
	if SoundConfig.Muted then return end
	if typeof(soundId) ~= "string" or string.sub(soundId, 1, 11) ~= "rbxassetid://" or #soundId > 64 then return end
	local snd = Instance.new("Sound")
	snd.Name = "LiveEventSting"
	snd.SoundId = soundId
	snd.Volume = math.clamp(tonumber(volume) or 0.4, 0, 1)
	snd.Looped = false
	if announceGroup then
		snd.SoundGroup = announceGroup
	end
	snd.Parent = folder
	snd:Play()
	local destroyed = false
	local function destroySting()
		if destroyed then return end
		destroyed = true
		if snd.Parent then snd:Destroy() end
	end
	snd.Ended:Connect(destroySting)
	task.delay(15, destroySting)
end

-- Проигрывает объявление ивента (один раз, перед стартом).
-- Если для ивента нет своего звука — играет общее объявление.
-- payload — данные ивента с сервера (StartSfxId/VolumeScale из конфига):
-- отсутствующие поля = текущее поведение (масштаб 1, рецепт по Id).
local function playLiveEventAnnounce(eventId, payload)
	if SoundConfig.Muted then return end
	local scale = 1
	if typeof(payload) == "table" then
		local s = tonumber(payload.VolumeScale)
		if s and s == s and s ~= math.huge and s ~= -math.huge then
			scale = math.clamp(s, 0.05, 2)
		end
	end
	if typeof(payload) == "table" and typeof(payload.StartSfxId) == "string" and payload.StartSfxId ~= "" then
		playEventStingById(payload.StartSfxId, 0.55 * (LIVE_EVENT_VOLUME_MULT[eventId] or 1) * scale)
		return
	end
	local recipe = LIVE_EVENT_ANNOUNCE[eventId] or ANNOUNCE_GENERIC
	local mult = (LIVE_EVENT_VOLUME_MULT[eventId] or 1) * scale
	if not LIVE_EVENT_ANNOUNCE[eventId] then
		mult *= 0.65 -- общее объявление без своего рецепта — тоже негромкое
	end
	for _, layer in ipairs(recipe) do
		local delay, sndName, vol, pitch, opts = layer[1], layer[2], layer[3], layer[4], layer[5]
		-- копируем opts, чтобы не мутировать общий рецепт
		local o = {}
		if opts then
			for k, v in pairs(opts) do o[k] = v end
		end
		o.Group = true -- → компрессор + эквалайзер + реверб
		if delay <= 0 then
			playLayer(sndName, vol * mult, pitch, nil, o)
		else
			task.delay(delay, function()
				playLayer(sndName, vol * mult, pitch, nil, o)
			end)
		end
	end
end

local playSfxEvent = ReplicatedStorage:FindFirstChild("PlaySfxEvent")
if not playSfxEvent then
	playSfxEvent = Instance.new("BindableEvent")
	playSfxEvent.Name = "PlaySfxEvent"
	playSfxEvent.Parent = ReplicatedStorage
end
playSfxEvent.Event:Connect(function(soundName, extraArg, extraArg2)
	if typeof(soundName) ~= "string" then return end
	if soundName == "CaseSpinStop" then
		stopSound("CaseTick")
	elseif soundName == "CaseUnbox" or soundName == "CaseUnboxRare" or soundName == "CaseUnboxEpic" or soundName == "CaseUnboxLegendary" then
		playUnbox(soundName)
	elseif soundName == "CaseTick" then
		-- extraArg может передавать прогресс крутки (0..1) для плавного затухания/тона
		local progress = tonumber(extraArg)
		local baseVol = (SoundConfig.Items.CaseTick and tonumber(SoundConfig.Items.CaseTick.Volume)) or 0.38
		if progress then
			progress = math.clamp(progress, 0, 1)
			local fade = math.clamp(1 - (progress ^ 1.4) * 0.75, 0.18, 1)
			local pitch = 1.42 - progress * 0.22 + rng:NextNumber(-0.02, 0.02)
			play("CaseTick", baseVol * fade, pitch)
		else
			play("CaseTick", extraArg, extraArg2)
		end
	else
		play(soundName)
	end
end)

local engagementNotify = ReplicatedStorage:WaitForChild("EngagementNotify", 10)
if engagementNotify and engagementNotify:IsA("RemoteEvent") then
	engagementNotify.OnClientEvent:Connect(function(kind, payload)
		if kind == "ContractReady" then
			play("ContractReady")
		elseif kind == "EventStarted" then
			-- payload = данные ивента; играем объявление именно для него
			local evId = ""
			if typeof(payload) == "table" then
				evId = tostring(payload.Id or "")
			end
			playLiveEventAnnounce(evId, payload)
		elseif kind == "EventIncoming" then
			-- За 10с до старта: два ОЧЕНЬ тихих низких удара «тук... тук».
			-- Громкость нарочно низкая (0.13 + питч 0.80) — это намёк, а не событие.
			play("EventHint")
			task.delay(0.72, function()
				play("EventHint")
			end)
		elseif kind == "Announcement" then
			play("Announcement")
		elseif kind == "PollStarted" then
			play("PollStart")
		end
	end)
end

local piggyOpen = ReplicatedStorage:WaitForChild("PiggyBankOpen", 10)
if piggyOpen and piggyOpen:IsA("RemoteEvent") then
	piggyOpen.OnClientEvent:Connect(function()
		play("WindowOpen")
	end)
end

-- [QA] Свойство Text есть только у TextButton. Чтение btn.Text на ImageButton
-- (например, JumpButton в TouchGui на телефоне) бросает ошибку в Output.
local function buttonText(btn)
	if btn:IsA("TextButton") then
		return btn.Text or ""
	end
	return ""
end

-- Кор-элементы Roblox (TouchGui: прыжок, джойстик) — не наши кнопки:
-- UI-звук им не нужен, и биндить их незачем.
local function isTouchCoreButton(btn)
	local node = btn.Parent
	while node do
		if node.Name == "TouchGui" then return true end
		node = node.Parent
	end
	return false
end

local function isCloseButton(btn)
	local bName = string.lower(tostring(btn.Name or ""))
	local bText = string.gsub(string.lower(buttonText(btn)), "%s+", "")
	if string.find(bName, "close", 1, true) then
		return true
	end
	return bText == "×" or bText == "✕" or bText == "x" or bText == "✖" or bText == "❌"
end

local hooked = setmetatable({}, { __mode = "k" })

local function bindButton(btn)
	if not btn:IsA("GuiButton") or hooked[btn] or isTouchCoreButton(btn) then return end -- [QA] кор-тач кнопки пропускаем
	hooked[btn] = true

	local triggeredThisClick = false

	local function onPress()
		if triggeredThisClick then return end
		triggeredThisClick = true
		task.delay(0.05, function()
			triggeredThisClick = false
		end)

		local bName = string.lower(tostring(btn.Name or ""))
		local bText = string.lower(buttonText(btn))

		if isCloseButton(btn) then
			play("WindowClose")
			return
		end

		play("ButtonTap")

		if bName == "collectbutton" or string.find(bText, "забрать доход", 1, true) then
			play("BankCollect")
		elseif string.find(bText, "положить", 1, true) then
			play("BankDeposit")
		elseif string.find(bText, "забрать", 1, true) and btn.Parent and string.find(string.lower(btn.Parent.Name), "item_", 1, true) then
			play("BankWithdraw")
		elseif string.find(bText, "забрать", 1, true) then
			play("ClaimReward")
		end
	end

	btn.Activated:Connect(onPress)
	btn.MouseButton1Click:Connect(onPress)
end

for _, obj in ipairs(playerGui:GetDescendants()) do
	if obj:IsA("GuiButton") then
		bindButton(obj)
	end
end
playerGui.DescendantAdded:Connect(function(obj)
	if obj:IsA("GuiButton") then
		bindButton(obj)
	end
end)

-- Связь с переключателем «Звуковые эффекты (SFX)» в окне настроек
player:GetAttributeChangedSignal("Setting_SfxEnabled"):Connect(function()
	local enabled = (player:GetAttribute("Setting_SfxEnabled") ~= false)
	SoundConfig.Muted = not enabled
	if not enabled then
		for _, s in pairs(sounds) do
			if s and s.IsPlaying then
				pcall(function() s:Stop() end)
			end
		end
	end
end)