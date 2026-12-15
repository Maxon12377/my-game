--[[
	MutationMachineServer.lua
	Тип: Script (серверный)
	Где лежит: ServerScriptService > MutationMachineServer

	════════════════════════════════════════════════════════════════════════
	«МУТАЦИОННАЯ МАШИНА» — серверная часть
	════════════════════════════════════════════════════════════════════════
	• Ролл, проверка шансов и выдача мутации считаются ТОЛЬКО здесь.
	  Клиент присылает: id мутации + uid скинов. Всё остальное — на сервере.
	• Инвентарь берётся/меняется через существующий мост PiggyBankBridge
	  (ServerStorage), который создаёт CaseServer: GetInventory / RemoveItemByUid /
	  AddItem / MarkDirty. Поэтому сейв идёт через кэш сессии CaseServer —
	  без спама в DataStore и без правки самого CaseServer.
	• Свой маленький профиль машины (последняя удачная мутация, счётчики)
	  сохраняется отдельным DataStore с дебаунсом и автосейвом.
	• Мир: БЕЗ свечения — только подсказка E и клик по машине,
	  плюс геометрия круга входа (эффекты можно вернуть через Config.WorldEffects)
	  удачной мутации. Модель MutationModel не изменяется — только свои объекты.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local ServerStorage = game:GetService("ServerStorage")
local DataStoreService = game:GetService("DataStoreService")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local InsertService = game:GetService("InsertService")

local Config = require(ReplicatedStorage:WaitForChild("MutationMachineConfig"))

-- Единый серверный генератор: клиент не влияет на результат ролла ничем
local RNG = Random.new()

local ModelName = Config.ModelName
local Rules = Config.Rules
local Theme = Config.Theme

-- ══════════════════════════════════════════════════════════════════════════
--  РЕМОУТЫ
-- ══════════════════════════════════════════════════════════════════════════
local function ensureRemote(className, name)
	local existing = ReplicatedStorage:FindFirstChild(name)
	if existing and existing:IsA(className) then
		return existing
	end
	local remote = Instance.new(className)
	remote.Name = name
	remote.Parent = ReplicatedStorage
	-- старый объект с тем же именем, но другим классом — убираем
	if existing and existing ~= remote then
		existing:Destroy()
	end
	return remote
end

local GetRemote = ensureRemote("RemoteFunction", "MutationMachine_Get")
local RollRemote = ensureRemote("RemoteFunction", "MutationMachine_Roll")
local WorldRemote = ensureRemote("RemoteEvent", "MutationMachine_World")
-- [AUTOROLL] отдельный канал: сервер сам присылает результат, даже если окно закрыто
local AutorollRemote = ensureRemote("RemoteEvent", "MutationMachine_Autoroll")

-- Результаты, которые игрок ещё не видел (перезаход/смена зоны не теряют уведомление)
local PENDING_RESULT = {}

-- ══════════════════════════════════════════════════════════════════════════
--  МОСТ ИНВЕНТАРЯ (создаётся CaseServer; ждём с таймаутом)
-- ══════════════════════════════════════════════════════════════════════════
local bridge = ServerStorage:WaitForChild("PiggyBankBridge", 30)
if not bridge then
	warn("[MutationMachine] Не найден ServerStorage.PiggyBankBridge — машина не сможет работать с инвентарём.")
end

local function bridgeCall(action, player, extra)
	if not bridge then
		return nil
	end
	local ok, result = pcall(function()
		return bridge:Invoke(action, player, extra)
	end)
	if not ok then
		warn("[MutationMachine] Мост инвентаря: " .. tostring(result))
		return nil
	end
	return result
end

local function isInventoryReady(player)
	return bridgeCall("IsLoaded", player) == true
end

-- ══════════════════════════════════════════════════════════════════════════
--  ДЕНЬГИ (leaderstats.Money — тот же IntValue, что пишет CaseServer,
--  поэтому смена значения автоматически помечает профиль dirty)
-- ══════════════════════════════════════════════════════════════════════════
local function getMoneyValue(player)
	local leaderstats = player:FindFirstChild("leaderstats")
	local money = leaderstats and leaderstats:FindFirstChild("Money")
	if money and money:IsA("IntValue") then
		return money
	end
	return nil
end

local function waitForMoney(player, timeout)
	local deadline = os.clock() + (timeout or 2)
	repeat
		local money = getMoneyValue(player)
		if money then
			return money
		end
		task.wait(0.1)
	until os.clock() > deadline
	return nil
end

-- ══════════════════════════════════════════════════════════════════════════
--  ПРОФИЛЬ МАШИНЫ: кэш сессии + дебаунс-сейв (без спама в DataStore)
-- ══════════════════════════════════════════════════════════════════════════
local Store
do
	local ok, result = pcall(function()
		return DataStoreService:GetDataStore("CaseSimulator_MutationMachine_v1")
	end)
	if ok then
		Store = result
	else
		warn("[MutationMachine] DataStore недоступен: " .. tostring(result))
	end
end

local SAVE_DEBOUNCE = 8
local SAVE_RETRY_DELAY = 2
local SAVE_MAX_RETRIES = 3
local AUTOSAVE_INTERVAL = 90

local sessions = {} -- [userId] = { Data = {...}, Loaded = bool, Dirty = bool, SaveQueued = ..., Saving = ... }

local function makeEmptyProfile()
	return {
		LastMutationId = "",
		Rolls = 0,
		Success = 0,
	}
end

local function getSession(player)
	local userId = player.UserId
	local session = sessions[userId]
	if not session then
		session = {
			Data = makeEmptyProfile(),
			Loaded = false,
			Dirty = false,
			Saving = false,
			SaveQueued = false,
			LastSaveAt = 0,
			CooldownUntil = 0,
			Rolling = false,
			RollTimes = {},
			-- [BATCH44] автопрокрут: живёт на сервере, независимо от окна
			AutoSpin = { Enabled = false, Target = nil, Uids = {} },
		}
		sessions[userId] = session
	end
	return session
end

local function sanitizeProfile(raw)
	local profile = makeEmptyProfile()
	if typeof(raw) ~= "table" then
		return profile
	end
	local lastId = tostring(raw.LastMutationId or "")
	if Config.GetById(lastId) then
		profile.LastMutationId = lastId
	end
	profile.Rolls = math.clamp(math.floor(tonumber(raw.Rolls) or 0), 0, 1e9)
	profile.Success = math.clamp(math.floor(tonumber(raw.Success) or 0), 0, 1e9)
	return profile
end

local function saveNow(userId, force)
	local session = sessions[userId]
	if not session or not session.Loaded or not Store then
		return
	end
	if not force and not session.Dirty then
		return
	end
	if session.Saving then
		session.SaveQueued = true
		return
	end

	session.Saving = true
	session.Dirty = false
	local payload = sanitizeProfile(session.Data)

	task.spawn(function()
		local saved = false
		local lastError = nil
		for attempt = 1, SAVE_MAX_RETRIES do
			local ok, err = pcall(function()
				Store:SetAsync("Player_" .. userId, payload)
			end)
			if ok then
				saved = true
				break
			end
			lastError = err
			if attempt < SAVE_MAX_RETRIES then
				task.wait(SAVE_RETRY_DELAY * attempt)
			end
		end

		session.Saving = false
		session.LastSaveAt = os.clock()

		if not saved then
			-- не теряем данные: вернём флаг dirty, автосейв попробует ещё раз
			session.Dirty = true
			warn("[MutationMachine] Сохранение не удалось: " .. tostring(lastError))
		end

		if session.SaveQueued then
			session.SaveQueued = false
			if session.Dirty then
				saveNow(userId, true)
			end
		end
	end)
end

local function markDirty(player)
	local session = getSession(player)
	session.Dirty = true
	task.delay(SAVE_DEBOUNCE, function()
		local current = sessions[player.UserId]
		if current and current.Dirty then
			saveNow(player.UserId, false)
		end
	end)
end

local function loadProfile(player)
	local session = getSession(player)
	if not Store then
		session.Loaded = true
		return
	end
	local ok, data = pcall(function()
		return Store:GetAsync("Player_" .. player.UserId)
	end)
	if ok then
		session.Data = sanitizeProfile(data)
	else
		warn("[MutationMachine] Загрузка не удалась (стартуем с пустого профиля): " .. tostring(data))
	end
	session.Loaded = true
end

-- автосейв только для dirty-профилей
task.spawn(function()
	while true do
		task.wait(AUTOSAVE_INTERVAL)
		for userId, session in pairs(sessions) do
			if session.Dirty and session.Loaded then
				saveNow(userId, false)
				task.wait(0.4)
			end
		end
	end
end)

-- ══════════════════════════════════════════════════════════════════════════
--  МИР: модель машины, подсветка под мутацию (свои объекты, модель не трогаем)
-- ══════════════════════════════════════════════════════════════════════════
local world = {
	Model = nil,
	Highlight = nil,
	Light = nil,
	Emitter = nil,
	Attachment = nil,
	Prompt = nil,
}

local function findModel()
	local direct = workspace:FindFirstChild(ModelName, true)
	if direct and direct:IsA("Model") then
		return direct
	end
	return nil
end

-- ══════════════════════════════════════════════════════════════════════════
--  БЕЗОПАСНАЯ РАБОТА С ОБЪЕКТАМИ
--  .Transparency есть только у BasePart (у ParticleEmitter/Beam это
--  NumberSequence). У Attachment, Highlight, ProximityPrompt, ClickDetector,
--  Folder и Model такого свойства НЕТ — обращение к нему в Roblox бросает
--  ошибку "Transparency is not a valid member of Attachment". Поэтому сначала
--  проверяем класс, и только потом читаем свойства — и каждое чтение в pcall.
--  Хелперы локальные: сервер работает даже со старым конфигом.
-- ══════════════════════════════════════════════════════════════════════════
local function safeIsA(instance, className)
	if instance == nil then
		return false
	end
	local ok, result = pcall(function()
		return instance:IsA(className)
	end)
	return ok and result == true
end

-- Значение свойства или nil, если его нет / прочитать нельзя
local function safeRead(instance, property)
	if instance == nil then
		return nil
	end
	local ok, value = pcall(function()
		return instance[property]
	end)
	if not ok then
		return nil
	end
	return value
end

-- «Деталь, которую видно»: строго BasePart, прозрачность читается ТОЛЬКО после
-- проверки класса. Attachment/Highlight/ParticleEmitter сюда не попадают.
local function isVisibleBasePart(instance)
	if not safeIsA(instance, "BasePart") then
		return false
	end
	local transparency = safeRead(instance, "Transparency")
	if transparency == nil then
		return false
	end
	return (tonumber(transparency) or 0) < 0.9
end

-- Подсветка: версия из конфига, а если конфиг старый — своя.
-- Никакого .Transparency у Highlight здесь нет и быть не может.
local function configureHighlight(highlight, color, glow)
	if not safeIsA(highlight, "Highlight") then
		return false
	end
	if typeof(Config.ConfigureHighlight) == "function" then
		local ok, result = pcall(Config.ConfigureHighlight, highlight, color, glow)
		if ok then
			return result == true
		end
	end
	local properties = {
		FillColor = glow or color,
		OutlineColor = color or glow,
		FillTransparency = tonumber(Theme.HighlightFillTransparency) or 0.88,
		OutlineTransparency = tonumber(Theme.HighlightOutlineTransparency) or 0.25,
	}
	for name, value in pairs(properties) do
		if value ~= nil then
			pcall(function()
				highlight[name] = value
			end)
		end
	end
	return true
end

local MODEL_RETRY_COOLDOWN = 30
local lastModelAttempt = -math.huge

local function ensureModel()
	if world.Model and world.Model.Parent then
		return world.Model
	end
	local existing = findModel()
	if existing then
		world.Model = existing
		return existing
	end

	-- неудачную загрузку не повторяем чаще, чем раз в 30 секунд
	if os.clock() - lastModelAttempt < MODEL_RETRY_COOLDOWN then
		return nil
	end
	lastModelAttempt = os.clock()

	-- модели нет — пробуем вставить по ID (может не сработать в чужом проекте,
	-- поэтому всё в pcall: без модели машина просто не имеет 3D-подсветки)
	local ok, loaded = pcall(function()
		return InsertService:LoadAsset(Config.ModelAssetId)
	end)
	if ok and loaded then
		local model = loaded:IsA("Model") and loaded or loaded:FindFirstChildWhichIsA("Model", true)
		if model then
			model.Name = ModelName
			model.Parent = workspace
			world.Model = model
			print("[MutationMachine] Модель загружена из AssetId " .. tostring(Config.ModelAssetId))
			return model
		end
		loaded:Destroy()
	end
	warn("[MutationMachine] Модель " .. ModelName .. " не найдена — работаем без 3D-подсветки (повтор через "
		.. MODEL_RETRY_COOLDOWN .. " с).")
	return nil
end

-- Крупнейшая видимая деталь модели: на неё вешаем подсказку (E) и клик мышью,
-- чтобы взаимодействовать можно было по самой машине, а не по невидимому якорю.
local function findMachineTargetPart(model)
	if not model then
		return nil
	end
	if model:IsA("BasePart") then
		return model
	end
	local best, bestVolume = nil, -1
	for _, desc in ipairs(model:GetDescendants()) do
		-- Сначала класс, потом свойства: у Attachment/Highlight/ParticleEmitter
		-- нет Transparency, и «слепое» чтение роняло сервер на старте.
		if isVisibleBasePart(desc)
			and not tostring(desc.Name or ""):match("^_MutationMachine")
		then
			local size = safeRead(desc, "Size")
			local volume = size and (size.X * size.Y * size.Z) or 0
			if volume > bestVolume then
				best, bestVolume = desc, volume
			end
		end
	end
	return best or model.PrimaryPart or model:FindFirstChildWhichIsA("BasePart", true)
end

-- Геометрия круга входа публикуется в атрибутах модели: клиент строит контур
-- ровно по этим числам (как PiggyInteractCenter / PiggyInteractRadius у копилки),
-- поэтому «круг нарисован здесь, а сервер считает иначе» невозможно.
local function publishMachineGeometry(model)
	if not model then
		return
	end
	-- Центр и радиус считаем по ЯКОРНОЙ детали (корпус машины), а не по габариту
	-- всей модели: крупная деталь-основание раздувала радиус до 60 studs, и круг
	-- уезжал в центр площадки.
	local anchor = Config.PickAnchor(model) or findMachineTargetPart(model)
	local center, size
	if anchor then
		center, size = Config.GetAnchorCenter(anchor) or anchor.Position, anchor.Size
	elseif model:IsA("BasePart") then
		center, size = model.Position, model.Size
	else
		local ok, boundingCFrame, boundingSize = pcall(function()
			return model:GetBoundingBox()
		end)
		if ok and boundingCFrame then
			center, size = boundingCFrame.Position, boundingSize
		end
	end
	if not center then
		return
	end
	pcall(function()
		model:SetAttribute("MachineInteractCenter", center)
		model:SetAttribute("MachineInteractRadius", Config.GetRingRadius(size))
	end)
end

local function modelCenter(model)
	if model.PrimaryPart then
		return model.PrimaryPart.Position
	end
	local ok, cf = pcall(function()
		return model:GetBoundingBox()
	end)
	if ok and cf then
		return cf.Position
	end
	if model:FindFirstChildWhichIsA("BasePart") then
		return model:FindFirstChildWhichIsA("BasePart").Position
	end
	return Vector3.zero
end

-- ══════════════════════════════════════════════════════════════════════════
--  ЭФФЕКТЫ ВОКРУГ МОДЕЛИ — ВЫКЛЮЧЕНЫ
--  Раньше машина светилась как гирлянда: Highlight (неоновая обводка корпуса),
--  PointLight (яркий «фонарик» вокруг неё) и ParticleEmitter (искры/«шарик»
--  над машиной). Всё это убрано: MutationModel выглядит спокойно и естественно.
--  Включить обратно можно в конфиге — Config.WorldEffects (Enabled = true).
--  Круг входа на земле, подсказка E и клик по машине остаются как были.
-- ══════════════════════════════════════════════════════════════════════════
local FX_FOLDER_NAME = "MutationMachineFx"

-- Имена наших объектов: их надо убирать и из модели, и из workspace —
-- на сохранённых картах они остались от предыдущих версий.
local GLOW_OBJECT_NAMES = {
	"_MutationMachineHighlight",
	"_MutationMachineLight",
	"_MutationMachineParticles",
	"_MutationMachineGlowAnchor",
	"_MutationMachineAnchor",
	FX_FOLDER_NAME,
}

local function destroyByNameIn(root, name)
	if not root then
		return
	end
	local found = root:FindFirstChild(name, true)
	local guard = 0
	while found and guard < 50 do
		guard += 1
		found:Destroy()
		found = root:FindFirstChild(name, true)
	end
end

-- Убираем всё свечение, что могло остаться на карте от прежних версий
local function cleanupWorldGlow(model)
	for _, name in ipairs(GLOW_OBJECT_NAMES) do
		pcall(function()
			destroyByNameIn(model, name)
		end)
		pcall(function()
			destroyByNameIn(workspace, name)
		end)
	end
	world.Highlight = nil
	world.Light = nil
	world.Emitter = nil
	world.Attachment = nil
	world.Anchor = nil
end

local function worldEffectsConfig()
	local effects = Config.WorldEffects
	if typeof(effects) ~= "table" then
		-- конфиг старой версии без этого блока — значит всё выключено
		return { Enabled = false }
	end
	return effects
end

-- ══════════════════════════════════════════════════════════════════════════
--  ВЗАИМОДЕЙСТВИЕ: только круг на земле
--  Подсказка [E] (ProximityPrompt) и клик по машине ВЫКЛЮЧЕНЫ (Config.Open).
--  При старте сервер удаляет ВСЕ ProximityPrompt у модели — и наши, и те,
--  что пришли вместе с самой моделью (AssetId 2864435336), — поэтому «[E]»
--  больше не появляется.
-- ══════════════════════════════════════════════════════════════════════════
local function openOptions()
	local options = Config.Open
	if typeof(options) ~= "table" then
		return { ByZone = true, ByPrompt = false, ByClick = false }
	end
	return options
end

local function purgeMachinePrompts(model)
	if not model then
		return
	end
	local guard = 0
	local prompt = model:FindFirstChildWhichIsA("ProximityPrompt", true)
	while prompt and guard < 100 do
		guard += 1
		prompt:Destroy()
		prompt = model:FindFirstChildWhichIsA("ProximityPrompt", true)
	end
	world.Prompt = nil
end

local function purgeClickDetectors(model)
	if not model then
		return
	end
	local guard = 0
	local click = model:FindFirstChild("_MutationMachineClick", true)
	while click and guard < 50 do
		guard += 1
		click:Destroy()
		click = model:FindFirstChild("_MutationMachineClick", true)
	end
end

local function ensureInteractionAnchor(model)
	if world.Anchor and world.Anchor.Parent then
		return world.Anchor
	end
	local anchor = model:FindFirstChild("_MutationMachineAnchor")
	if not safeIsA(anchor, "BasePart") then
		anchor = Instance.new("Part")
		anchor.Name = "_MutationMachineAnchor"
		anchor.Size = Vector3.new(0.2, 0.2, 0.2)
		anchor.Anchored = true
		anchor.CanCollide = false
		anchor.CanTouch = false
		anchor.CanQuery = false
		anchor.CastShadow = false
		anchor.Massless = true
		pcall(function()
			anchor.Parent = model
		end)
	end
	pcall(function()
		anchor.Transparency = 1
		anchor.CFrame = CFrame.new(modelCenter(model))
	end)
	world.Anchor = anchor
	return anchor
end

-- Единственный триггер — зона/круг. По умолчанию здесь только чистка.
local function syncInteraction(model)
	local options = openOptions()

	-- Подсказка [E]: выключена → удаляем всё, что может её показать
	if options.ByPrompt ~= true then
		pcall(purgeMachinePrompts, model)
	end

	-- Клик по машине: выключен → удаляем наш ClickDetector
	if options.ByClick ~= true then
		pcall(purgeClickDetectors, model)
	end

	if options.ByPrompt ~= true and options.ByClick ~= true then
		-- Ничего не создаём: окно открывается только входом в круг.
		return
	end

	local anchor = ensureInteractionAnchor(model)
	local promptPart = findMachineTargetPart(model) or anchor

	if options.ByPrompt == true and promptPart then
		if not world.Prompt or not world.Prompt.Parent or world.Prompt.Parent ~= promptPart then
			if world.Prompt then
				world.Prompt:Destroy()
			end
			local prompt = Instance.new("ProximityPrompt")
			prompt.Name = "_MutationMachinePrompt"
			prompt.ActionText = Rules.PromptText
			prompt.ObjectText = "Мутационная машина"
			prompt.HoldDuration = 0
			prompt.MaxActivationDistance = 14
			prompt.RequiresLineOfSight = false
			prompt.Triggered:Connect(function(player)
				WorldRemote:FireClient(player, "Open")
			end)
			pcall(function()
				prompt.Parent = promptPart
			end)
			world.Prompt = prompt
		end
	end

	if options.ByClick == true and promptPart and not promptPart:FindFirstChild("_MutationMachineClick") then
		local click = Instance.new("ClickDetector")
		click.Name = "_MutationMachineClick"
		click.MaxActivationDistance = 22
		click.MouseClick:Connect(function(player)
			WorldRemote:FireClient(player, "Open")
		end)
		pcall(function()
			click.Parent = promptPart
		end)
	end
end

local worldEffectsErrorLogged = false
local glowCleaned = false

-- Внутренняя часть: любая неожиданная ошибка тут больше не убивает сервер,
-- её ловит обёртка ensureWorldEffects ниже.
local function ensureWorldEffectsInner()
	local model = ensureModel()
	if not model then
		return
	end

	-- один раз за запуск снимаем со сцены старое свечение (гирлянду)
	if not glowCleaned then
		glowCleaned = true
		cleanupWorldGlow(model)
	end

	local effects = worldEffectsConfig()
	local effectsOn = effects.Enabled == true

	if not effectsOn then
		-- Свечение выключено: гарантируем, что наших объектов нет на сцене
		if world.Highlight then
			pcall(function() world.Highlight:Destroy() end)
			world.Highlight = nil
		end
		if world.Light then
			pcall(function() world.Light:Destroy() end)
			world.Light = nil
		end
		if world.Emitter then
			pcall(function() world.Emitter:Destroy() end)
			world.Emitter = nil
		end
		world.Attachment = nil
		pcall(function()
			local folder = workspace:FindFirstChild(FX_FOLDER_NAME)
			if folder then
				folder:Destroy()
			end
		end)

		-- [E] и клик выключены: всё, что могло их показать, уже убрано
		syncInteraction(model)
		return
	end

	-- ── дальше только если эффекты включены в конфиге ────────────────────
	local folder = workspace:FindFirstChild(FX_FOLDER_NAME)
	if not safeIsA(folder, "Folder") then
		folder = Instance.new("Folder")
		folder.Name = FX_FOLDER_NAME
		folder.Parent = workspace
	end

	if effects.Highlight == true and (not world.Highlight or not world.Highlight.Parent) then
		local highlight = Instance.new("Highlight")
		highlight.Name = "_MutationMachineHighlight"
		-- у Highlight нет Transparency — только эти два свойства
		highlight.FillTransparency = Theme.HighlightFillTransparency or 0.88
		highlight.OutlineTransparency = Theme.HighlightOutlineTransparency or 0.25
		highlight.DepthMode = Enum.HighlightDepthMode.Occluded
		highlight.Adornee = model
		highlight.Parent = folder
		world.Highlight = highlight
	end

	if effects.Light == true then
		if not world.Attachment or not world.Attachment.Parent then
			local attachment = Instance.new("Attachment")
			attachment.Name = "_MutationMachineGlowAnchor"
			attachment.Parent = world.Anchor
			world.Attachment = attachment
		end
		if not world.Light or not world.Light.Parent then
			local light = Instance.new("PointLight")
			light.Name = "_MutationMachineLight"
			light.Brightness = tonumber(effects.LightBrightness) or 2.5
			light.Range = tonumber(effects.LightRange) or 18
			light.Shadows = false
			light.Parent = world.Attachment
			world.Light = light
		end
	end

	if effects.Particles == true then
		if not world.Attachment or not world.Attachment.Parent then
			local attachment = Instance.new("Attachment")
			attachment.Name = "_MutationMachineGlowAnchor"
			attachment.Parent = world.Anchor
			world.Attachment = attachment
		end
		if not world.Emitter or not world.Emitter.Parent then
			local emitter = Instance.new("ParticleEmitter")
			emitter.Name = "_MutationMachineParticles"
			emitter.Rate = tonumber(effects.ParticleRate) or 14
			emitter.Lifetime = NumberRange.new(1.4, 2.6)
			emitter.Speed = NumberRange.new(1.5, 4)
			emitter.SpreadAngle = Vector2.new(35, 35)
			emitter.Size = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.35),
				NumberSequenceKeypoint.new(0.4, 0.55),
				NumberSequenceKeypoint.new(1, 0),
			})
			emitter.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.15, 0.25),
				NumberSequenceKeypoint.new(1, 1),
			})
			emitter.LightEmission = 0.6
			emitter.LightInfluence = 0
			emitter.Acceleration = Vector3.new(0, 2.2, 0)
			emitter.Rotation = NumberRange.new(0, 360)
			emitter.RotSpeed = NumberRange.new(-40, 40)
			emitter.Parent = world.Attachment
			world.Emitter = emitter
		end
	end

	-- [E] и клик: по умолчанию выключены (единственный триггер — круг)
	syncInteraction(model)
end

-- Обёртка: старт сервера и ролл не должны падать из-за декора мира
local function ensureWorldEffects()
	local ok, err = pcall(ensureWorldEffectsInner)
	if not ok and not worldEffectsErrorLogged then
		worldEffectsErrorLogged = true
		warn("[MutationMachine] Декор мира пропущен: " .. tostring(err))
	end
	return ok
end

-- Подсветка машины в цвет мутации
local function applyWorldAccent(mutationId)
	-- Всё внутри pcall: ошибка в декоре не должна ронять ни машину, ни круг
	local ok, err = pcall(function()
		ensureWorldEffects()
		publishMachineGeometry(world.Model)

		local mutation = Config.GetById(mutationId) or Config.Mutations[1]
		if not mutation then
			return
		end
		local color = mutation.Glow or mutation.Color

		-- Highlight: ТОЛЬКО FillColor / OutlineColor / FillTransparency /
		-- OutlineTransparency — свойства Transparency у него не существует.
		configureHighlight(world.Highlight, mutation.Color, color)

		-- класс проверяем ДО обращения к свойствам (IsA), запись — в pcall
		if safeIsA(world.Light, "PointLight") then
			pcall(function()
				world.Light.Color = color or Color3.new(1, 1, 1)
			end)
		end
		if safeIsA(world.Emitter, "ParticleEmitter") then
			pcall(function()
				world.Emitter.Color = ColorSequence.new(color)
			end)
		end
		if safeIsA(world.Prompt, "ProximityPrompt") then
			pcall(function()
				world.Prompt.ObjectText = "Мутационная машина · " .. tostring(mutation.Name)
			end)
		end
	end)
	if not ok then
		warn("[MutationMachine] Декор мира: " .. tostring(err))
	end
end

task.spawn(function()
	ensureWorldEffects()
	publishMachineGeometry(world.Model)
	applyWorldAccent(nil)
end)

-- ══════════════════════════════════════════════════════════════════════════
--  ХЕЛПЕРЫ
-- ══════════════════════════════════════════════════════════════════════════
local function getRebirths(player)
	local value = player:GetAttribute("Rebirths")
	if value == nil then
		local leaderstats = player:FindFirstChild("leaderstats")
		local stat = leaderstats and leaderstats:FindFirstChild("Rebirths")
		if stat then
			value = stat.Value
		end
	end
	return math.max(0, math.floor(tonumber(value) or 0))
end

-- Насколько далеко от машины ещё разрешён ролл. Специально с большим запасом:
-- у самой машины проверка физически не может сработать, она нужна только чтобы
-- нельзя было крутить машину удалённым вызовом с другого конца карты.
local MAX_ROLL_DISTANCE = 150

local function isPlayerNearMachine(player)
	local model = world.Model
	if not model then
		return true -- модели нет — не блокируем игрока из-за декора
	end
	local center = model:GetAttribute("MachineInteractCenter")
	if typeof(center) ~= "Vector3" then
		center = modelCenter(model)
	end
	if not center then
		return true
	end
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not root then
		return true -- персонаж грузится/респавнится
	end
	return (root.Position - center).Magnitude <= MAX_ROLL_DISTANCE
end

local function isItemMutated(item)
	local mutationId = tostring(item.MutationId or "None")
	local multiplier = tonumber(item.MutationMultiplier) or 1
	return (mutationId ~= "" and mutationId ~= "None") or multiplier > 1.0001
end

-- ── ФИЛЬТР СКИНА ДЛЯ СЛОТОВ ──────────────────────────────────────────────
-- В слоты можно положить ЛЮБОЙ скин из инвентаря, у которого ещё нет мутации.
-- Никаких дополнительных ограничений (экипировка, замок, аукцион, обмен)
-- больше нет — единственные причины отказа:
--   • скина нет в инвентаре (ItemMissing);
--   • у скина уже есть мутация (AlreadyMutated);
--   • этот же uid уже стоит в другом слоте (Duplicate, проверяется в ролле).
local function itemBlockReason(item)
	if typeof(item) ~= "table" then
		return "ItemMissing"
	end
	if isItemMutated(item) then
		return "AlreadyMutated"
	end
	return nil
end

-- Скин доступен для мутации (для клиентского списка)
local function isItemAvailable(item)
	return itemBlockReason(item) == nil
end

local function publicMutationSnapshot()
	local list = {}
	for _, mutation in ipairs(Config.Mutations) do
		list[#list + 1] = {
			Id = mutation.Id,
			Name = mutation.Name,
			Chance = mutation.Chance,
			ChanceText = mutation.ChanceText,
			Rebirth = mutation.Rebirth,
			Multiplier = mutation.Multiplier,
			Color = mutation.Color,
			Color2 = mutation.Color2,
			Glow = mutation.Glow,
			Icon = mutation.Icon,
			Tagline = mutation.Tagline,
		}
	end
	return list
end

local function publicInventory(player)
	local inventory = bridgeCall("GetInventory", player)
	local list = {}
	if typeof(inventory) ~= "table" then
		return list
	end
	for _, item in ipairs(inventory) do
		-- только ДОСТУПНЫЕ скины: без мутации, не экипированы, не заблокированы,
		-- не на аукционе и не в обмене (см. itemBlockReason)
		if typeof(item) == "table" and item.Uid and isItemAvailable(item) then
			list[#list + 1] = {
				Uid = tostring(item.Uid),
				Name = tostring(item.Name or "Скин"),
				Rarity = tostring(item.Rarity or ""),
				Price = math.max(0, math.floor(tonumber(item.Price) or 0)),
				WearShort = tostring(item.WearShort or "FT"),
				WearColor = item.WearColor,
				Available = true, -- список уже отфильтрован (только доступные)
			}
		end
	end
	table.sort(list, function(a, b)
		return a.Price > b.Price
	end)
	return list
end

local function buildState(player)
	local session = getSession(player)
	local rebirths = getRebirths(player)
	local lastId = session.Data.LastMutationId
	local money = getMoneyValue(player)
	return {
		Loaded = session.Loaded and isInventoryReady(player),
		Money = money and math.max(0, math.floor(money.Value)) or 0,
		Rebirths = rebirths,
		Unlocked = Config.GetUnlocked(rebirths),
		Mutations = publicMutationSnapshot(),
		Inventory = publicInventory(player),
		LastMutationId = lastId,
		Rolls = session.Data.Rolls,
		Success = session.Data.Success,
		-- [AUTOROLL] прогресс активного ролла: окно можно закрыть и открыть снова
		Roll = session.Autoroll and {
			Active = true,
			EndsAt = session.Autoroll.EndsAt,
			Duration = session.Autoroll.Duration,
			MutationId = session.Autoroll.Mutation.Id,
			MutationName = session.Autoroll.Mutation.Name,
			Color = session.Autoroll.Mutation.Color,
			Fee = session.Autoroll.Fee,
			Uids = session.Autoroll.Uids,
		} or nil,
		-- результат, который ещё не показан (перезаход/смена зоны)
		PendingResult = PENDING_RESULT[player.UserId],
		Rules = {
			MinSlots = Rules.MinSlots,
			MaxSlots = Rules.MaxSlots,
			RollFeePercent = Rules.RollFeePercent,
			RollFeeMinimum = Rules.RollFeeMinimum,
			RollFeeTierStep = Rules.RollFeeTierStep,
			RollFeeTierFloor = Rules.RollFeeTierFloor,
			RollDuration = Rules.RollDuration,
			OnFailure = Rules.OnFailure,
		},
		Version = Config.Version,
	}
end

-- ══════════════════════════════════════════════════════════════════════════
--  РОЛЛ (сервер, единственное место где решается успех)
-- ══════════════════════════════════════════════════════════════════════════
local REASON_TEXT = {
	NotLoaded = "Данные ещё загружаются.",
	UnknownMutation = "Неизвестная мутация.",
	Locked = "Нужно больше перерождений.",
	BadSlots = "Нужно от 1 до 3 скинов.",
	Duplicate = "Один и тот же скин нельзя положить дважды.",
	ItemMissing = "Скин не найден в инвентаре.",
	AlreadyMutated = "Этот скин уже мутирован.",
	Equipped = "Экипированный скин нельзя положить в машину.",
	LockedItem = "Этот скин заблокирован.",
	OnAuction = "Скин выставлен на аукцион — сними его с продажи.",
	InTrade = "Скин участвует в обмене — заверши или отмени обмен.",
	Busy = "Машина уже крутится.",
	Cooldown = "Подожди немного.",
	TooFast = "Слишком много роллов подряд.",
	NotEnoughMoney = "Не хватает денег на прокрут.",
	Far = "Подойди к машине и встань в круг.",
	Aborted = "Ролл отменён, скины возвращены.",
}

local function reject(reason)
	return { Success = false, Reason = reason, Message = REASON_TEXT[reason] or "Не получилось." }
end

-- ══════════════════════════════════════════════════════════════════════════
--  [AUTOROLL] Завершение автопрокрута на сервере
--  Рулетки нет: клиент получает «старт» и таймер, а исход считается здесь.
--  Окно машины может быть закрыто, игрок — вне круга или в другой зоне:
--  таймер всё равно доигрывает и присылает результат через AutorollRemote.
-- ══════════════════════════════════════════════════════════════════════════
-- [BATCH44] Автопрокрут: продолжение цикла и автостоп по цели
local tryAutoRoll

-- Взвешенный бросок по ВСЕМ открытым по перерождениям мутациям:
-- у каждой свой шанс (1 / Chance), суммарная вероятность мутации — их сумма,
-- иначе слот остаётся «Без мутации». Цель автостопа на исход НЕ влияет.
local function rollMutationForPlayer(player)
	local rebirths = getRebirths(player)
	local candidates = {}
	local total = 0
	for _, mutation in ipairs(Config.Mutations) do
		if Config.IsUnlocked(mutation, rebirths) then
			local chance = tonumber(mutation.Chance) or 0
			if chance > 0 then
				local weight = 1 / chance
				candidates[#candidates + 1] = { Mutation = mutation, Weight = weight }
				total += weight
			end
		end
	end
	if #candidates == 0 or total <= 0 then
		return nil
	end
	local point = RNG:NextNumber()
	if point >= total then
		return nil -- «Без мутации»
	end
	for _, entry in ipairs(candidates) do
		point -= entry.Weight
		if point <= 0 then
			return entry.Mutation
		end
	end
	return candidates[#candidates].Mutation
end

local function finishAutoroll(player, token)
	local session = getSession(player)
	local active = session.Autoroll
	if not active then
		return nil
	end
	if token and active.Token ~= token then
		return nil -- ролл перезапущен / отменён
	end
	session.Autoroll = nil

	-- Цель автостопа (может быть nil — тогда крутим «за любую мутацию»)
	local auto = session.AutoSpin
	local targetId = auto and auto.Target or nil

	-- ══════════════════════════════════════════════════════════════════════
	--  [BATCH43/44] Исход считается ОТДЕЛЬНО для каждого слота, причём
	--  цель автостопа НЕ ограничивает выпадение: подходит любая открытая
	--  по перерождениям мутация по своему шансу, иначе — «Без мутации».
	-- ══════════════════════════════════════════════════════════════════════
	local rolledItems = {}
	local slotResults = {}
	local successCount = 0
	local firstMutation = nil

	for index, item in ipairs(active.Taken) do
		local copy = table.clone(item)
		local dropped = rollMutationForPlayer(player)

		if dropped then
			successCount += 1
			firstMutation = firstMutation or dropped
			local basePrice = math.max(1, math.floor(tonumber(copy.BasePrice) or tonumber(copy.Price) or 1))
			local wearMultiplier = tonumber(copy.WearMultiplier) or 1
			local multiplier = tonumber(dropped.Multiplier) or 1
			copy.BasePrice = basePrice
			copy.MutationId = dropped.Id
			copy.MutationName = dropped.Name
			copy.MutationMultiplier = multiplier
			copy.MutationColor = dropped.Color
			copy.Price = math.max(1, math.floor(basePrice * wearMultiplier * multiplier + 0.5))
			copy.MachineMutation = true
		end

		rolledItems[index] = copy
		slotResults[index] = {
			Slot = index,
			Uid = tostring(copy.Uid or item.Uid or ""),
			Name = tostring(item.Name or ""),
			Success = dropped ~= nil,
			MutationId = dropped and dropped.Id or "None",
			MutationName = dropped and dropped.Name or "Без мутации",
			Multiplier = dropped and (tonumber(dropped.Multiplier) or 1) or 1,
			Color = dropped and dropped.Color or nil,
			Color2 = dropped and dropped.Color2 or nil,
			Price = copy.Price,
			BasePrice = copy.BasePrice,
		}
	end

	local success = successCount > 0

	-- возвращаем скины: мутированные — с новой ценой, остальные — как были
	-- (при OnFailure = "ConsumeItems" неудачные слоты сгорают)
	for index, item in ipairs(rolledItems) do
		local slotSuccess = slotResults[index] and slotResults[index].Success
		if slotSuccess then
			bridgeCall("AddItem", player, item)
		elseif tostring(Rules.OnFailure) ~= "ConsumeItems" then
			bridgeCall("AddItem", player, active.Taken[index] or item)
		end
	end

	session.Data.Rolls += 1
	if success and firstMutation then
		session.Data.Success += 1
		session.Data.LastMutationId = firstMutation.Id
		applyWorldAccent(firstMutation.Id)
	end
	markDirty(player)
	bridgeCall("MarkDirty", player)
	session.Rolling = false

	local money = getMoneyValue(player)

	-- [BATCH42/43] Скины остаются в слотах клиента: сервер возвращает их uid
	-- (в инвентаре элемент сохраняет свой Uid, поэтому порядок слотов не рвётся).
	local slotUids = {}
	for index = 1, #active.Uids do
		local added = rolledItems[index]
		local original = active.Taken[index]
		slotUids[index] = tostring((added and added.Uid) or (original and original.Uid) or active.Uids[index] or "")
	end

	local result = {
		Success = success,
		Finished = true,
		MutationId = firstMutation and firstMutation.Id or "None",
		MutationName = firstMutation and firstMutation.Name or "Без мутации",
		Multiplier = firstMutation and firstMutation.Multiplier or 1,
		Color = firstMutation and firstMutation.Color or nil,
		Color2 = firstMutation and firstMutation.Color2 or nil,
		ChanceText = firstMutation and firstMutation.ChanceText or "",
		Fee = active.Fee,
		Items = rolledItems,
		Slots = slotResults,     -- [BATCH43] исход по каждому слоту отдельно
		SuccessCount = successCount,
		TotalSlots = #slotResults,
		SlotUids = slotUids,     -- слоты на клиенте не сбрасываются в «ПУСТО»
		KeptSlots = true,
		Money = money and money.Value or nil,
		LastMutationId = session.Data.LastMutationId,
		Message = success and "" or "Без мутации: скины возвращены, списана стоимость прокрута.",
	}

	-- запоминаем: если игрок перезашёл, уведомление покажется при входе
	PENDING_RESULT[player.UserId] = result
	AutorollRemote:FireClient(player, "Result", result)

	-- ── [BATCH44] логика автопрокрута ────────────────────────────────────
	if auto and auto.Enabled then
		local hitSlot = nil
		if targetId then
			for _, slotResult in ipairs(slotResults) do
				if slotResult.Success and slotResult.MutationId == targetId then
					hitSlot = slotResult
					break
				end
			end
		end

		if hitSlot then
			-- ЦЕЛЬ ДОСТИГНУТА: останавливаем автопрокрут и присылаем уведомление
			auto.Enabled = false
			AutorollRemote:FireClient(player, "Auto", {
				Enabled = false,
				Reason = "Target",
				Target = targetId,
				TargetName = hitSlot.MutationName,
				Color = hitSlot.Color,
				SkinName = hitSlot.Name,
				Slot = hitSlot.Slot,
			})
		else
			-- цель ещё не поймана: продолжаем цикл (списание и проверки — в tryAutoRoll)
			auto.Uids = slotUids
			task.delay(tonumber(Rules.AutoSpinDelay) or 0.9, tryAutoRoll, player)
		end
	end

	return result
end

-- ══════════════════════════════════════════════════════════════════════════
--  [BATCH44] Запуск прокрута. Цель автостопа (mutationId) НЕОБЯЗАТЕЛЬНА:
--  без неё крутим «за любую мутацию», исход всё равно считается по шансам
--  всех открытых мутаций. Цель влияет только на автостоп автопрокрута.
-- ══════════════════════════════════════════════════════════════════════════
local function startRoll(player, mutationId, uids, isAuto)
	if mutationId ~= nil and typeof(mutationId) ~= "string" then
		return reject("UnknownMutation")
	end
	if typeof(uids) ~= "table" then
		return reject("BadSlots")
	end

	local session = getSession(player)
	if not session.Loaded or not isInventoryReady(player) then
		return reject("NotLoaded")
	end
	if session.Rolling then
		return reject("Busy")
	end
	-- автопрокрут идёт в фоне: игрок может быть вне круга и вне зоны
	if not isAuto and not isPlayerNearMachine(player) then
		return reject("Far")
	end

	local now = os.clock()
	if not isAuto and now < session.CooldownUntil then
		return reject("Cooldown")
	end

	-- предохранитель: не больше N роллов в минуту
	local times = session.RollTimes
	for index = #times, 1, -1 do
		if now - times[index] > 60 then
			table.remove(times, index)
		end
	end
	if #times >= Rules.MaxRollsPerMinute then
		return reject("TooFast")
	end

	-- цель автостопа: если задана — проверяем, что такая мутация есть и открыта
	local mutation = nil
	if mutationId ~= nil then
		mutation = Config.GetById(mutationId)
		if not mutation then
			return reject("UnknownMutation")
		end
		if not Config.IsUnlocked(mutation, getRebirths(player)) then
			return reject("Locked")
		end
	end

	-- валидация слотов
	local unique = {}
	local ordered = {}
	for _, uid in ipairs(uids) do
		if typeof(uid) ~= "string" then
			return reject("BadSlots")
		end
		if unique[uid] then
			return reject("Duplicate")
		end
		unique[uid] = true
		ordered[#ordered + 1] = uid
		if #ordered > Rules.MaxSlots then
			return reject("BadSlots")
		end
	end
	if #ordered < Rules.MinSlots then
		return reject("BadSlots")
	end

	-- скины должны существовать и быть без мутации
	local inventory = bridgeCall("GetInventory", player)
	if typeof(inventory) ~= "table" then
		return reject("NotLoaded")
	end
	local found = {}
	local totalValue = 0
	for _, uid in ipairs(ordered) do
		local match = nil
		for _, item in ipairs(inventory) do
			if typeof(item) == "table" and item.Uid == uid then
				match = item
				break
			end
		end
		if not match then
			return reject("ItemMissing")
		end
		-- та же проверка, что и для списка: без мутации, не экипирован,
		-- не заблокирован, не на аукционе, не в обмене
		local blockReason = itemBlockReason(match)
		if blockReason then
			return reject(blockReason)
		end
		found[uid] = match
		totalValue += math.max(0, math.floor(tonumber(match.Price) or 0))
	end

	-- Стоимость прокрута: 1% от суммы цен скинов, со скидкой за тир мутации.
	-- Формула живёт в конфиге (Config.CalculateRollFee), чтобы клиент показывал
	-- ровно ту цену, которую спишет сервер.
	local fee = Config.CalculateRollFee(totalValue, mutation)
	local money = waitForMoney(player, 2)
	if not money then
		return reject("NotLoaded")
	end
	if money.Value < fee then
		return reject("NotEnoughMoney")
	end

	session.Rolling = true
	session.CooldownUntil = now + (tonumber(Rules.RollCooldown) or 1)
	times[#times + 1] = now

	-- забираем скины из инвентаря (через мост, чтобы CaseServer пометил dirty)
	local taken = {}
	local takeFailed = false
	for _, uid in ipairs(ordered) do
		local removed = bridgeCall("RemoveItemByUid", player, uid)
		if typeof(removed) ~= "table" then
			takeFailed = true
			break
		end
		taken[#taken + 1] = removed
	end

	if takeFailed then
		for _, item in ipairs(taken) do
			bridgeCall("AddItem", player, item)
		end
		session.Rolling = false
		return reject("Aborted")
	end

	-- списываем стоимость прокрута (1% от скинов со скидкой за тир)
	money.Value = math.max(0, money.Value - fee)

	-- [AUTOROLL] Вместо рулетки — серверный таймер: клиент получает только
	-- «старт» и момент окончания, исход считается в finishAutoroll.
	local duration = math.max(1, tonumber(Rules.AutorollSeconds) or 6)
	session.AutorollToken = (session.AutorollToken or 0) + 1
	session.Autoroll = {
		Token = session.AutorollToken,
		Mutation = mutation,      -- цель автостопа (может быть nil)
		IsAuto = isAuto == true,
		Fee = fee,
		Uids = ordered,
		Taken = taken,
		Duration = duration,
		EndsAt = workspace:GetServerTimeNow() + duration,
	}

	task.delay(duration, finishAutoroll, player, session.Autoroll.Token)

	return {
		Success = true,
		Started = true, -- ролл запущен, результат придёт событием "Result"
		MutationId = mutation and mutation.Id or nil,   -- цель автостопа
		MutationName = mutation and mutation.Name or nil,
		Multiplier = mutation and mutation.Multiplier or nil,
		Color = mutation and mutation.Color or nil,
		Fee = fee,
		Money = money.Value,
		EndsAt = session.Autoroll.EndsAt,
		Duration = duration,
		Uids = ordered,
		IsAuto = isAuto == true,
		Message = "",
	}
end

RollRemote.OnServerInvoke = function(player, mutationId, uids)
	return startRoll(player, mutationId, uids, false)
end

-- ══════════════════════════════════════════════════════════════════════════
--  [BATCH44] АВТОПРОКРУТ: следующий цикл стартует сам, пока есть
--  не мутированные скины в слотах и хватает денег на прокрут.
--  Останавливается по выпавшей цели (автостоп), по нехватке денег
--  и когда все слоты уже с мутацией.
-- ══════════════════════════════════════════════════════════════════════════
tryAutoRoll = function(player)
	local session = getSession(player)
	local auto = session.AutoSpin
	if not auto or not auto.Enabled then
		return nil
	end
	if session.Rolling or not session.Loaded or not isInventoryReady(player) then
		return nil
	end

	local inventory = bridgeCall("GetInventory", player)
	if typeof(inventory) ~= "table" then
		return nil
	end

	-- берём только те uid, что ещё без мутации (мутированные слоты пропускаем)
	local eligible = {}
	local totalValue = 0
	for _, uid in ipairs(auto.Uids) do
		for _, item in ipairs(inventory) do
			if typeof(item) == "table" and item.Uid == uid and not isItemMutated(item) then
				eligible[#eligible + 1] = uid
				totalValue += math.max(0, math.floor(tonumber(item.Price) or 0))
				break
			end
		end
	end

	if #eligible < math.max(1, tonumber(Rules.MinSlots) or 1) then
		auto.Enabled = false
		AutorollRemote:FireClient(player, "Auto", {
			Enabled = false,
			Reason = "AllMutated",
			Message = "Все скины в слотах уже с мутацией",
		})
		return nil
	end

	local targetMutation = auto.Target and Config.GetById(auto.Target) or nil
	local fee = Config.CalculateRollFee(totalValue, targetMutation)
	local money = getMoneyValue(player)
	if not money or money.Value < fee then
		auto.Enabled = false
		AutorollRemote:FireClient(player, "Auto", {
			Enabled = false,
			Reason = "NoMoney",
			Fee = fee,
			Money = money and money.Value or 0,
			Message = "Не хватает денег на следующий прокрут",
		})
		return nil
	end

	local started = startRoll(player, auto.Target, eligible, true)
	-- если цикл не удалось запустить (антиспам, сессия, инвентарь) — честно
	-- останавливаем автопрокрут с уведомлением, а не «тихо умираем»
	if not (typeof(started) == "table" and started.Started == true) then
		local reason = typeof(started) == "table" and tostring(started.Reason or "") or ""
		if reason == "Busy" then
			return nil -- цикл ещё идёт, подождём следующий вызов
		end
		auto.Enabled = false
		AutorollRemote:FireClient(player, "Auto", {
			Enabled = false,
			Reason = "Stopped",
			Message = (typeof(started) == "table" and tostring(started.Message or "")) or "",
		})
	end
	return started
end

-- переключатель в окне и смена цели автостопа
local AutoRemote = ensureRemote("RemoteEvent", "MutationMachine_Auto")
AutoRemote.OnServerEvent:Connect(function(player, enabled, targetId, uids)
	local session = getSession(player)
	local auto = session.AutoSpin
	if not auto then
		return
	end

	if enabled ~= true then
		auto.Enabled = false
		AutorollRemote:FireClient(player, "Auto", { Enabled = false, Reason = "Off" })
		return
	end

	-- цель: любая существующая мутация или «не выбрана»
	auto.Target = nil
	if typeof(targetId) == "string" and targetId ~= "" and targetId ~= "None" then
		if Config.GetById(targetId) then
			auto.Target = targetId
		end
	end
	if typeof(uids) == "table" and #uids > 0 then
		auto.Uids = uids
	end

	auto.Enabled = true
	AutorollRemote:FireClient(player, "Auto", {
		Enabled = true,
		Reason = "On",
		Target = auto.Target,
	})

	-- если сейчас ничего не крутится — сразу стартуем цикл
	if not session.Rolling then
		tryAutoRoll(player)
	end
end)



GetRemote.OnServerInvoke = function(player)
	local session = getSession(player)
	-- если профиль ещё не загрузился, отдаём состояние без инвентаря
	if not session.Loaded then
		return { Loaded = false, Message = "Данные ещё загружаются." }
	end
	local snapshot = buildState(player)
	PENDING_RESULT[player.UserId] = nil -- уведомление уже ушло клиенту
	return snapshot
end

-- Запрос состояния мира (окно открывается ТОЛЬКО входом в круг; [E] и клик отключены)
WorldRemote.OnServerEvent:Connect(function(player, action)
	if action == "RequestAccent" then
		WorldRemote:FireClient(player, "Accent", getSession(player).Data.LastMutationId)
	end
end)

-- ══════════════════════════════════════════════════════════════════════════
--  ЖИЗНЕННЫЙ ЦИКЛ ИГРОКА
-- ══════════════════════════════════════════════════════════════════════════
local function onPlayerAdded(player)
	local session = getSession(player)
	loadProfile(player)

	-- перерождения приходят из ZoneServer атрибутом — просто ждём готовности
	task.spawn(function()
		local deadline = os.clock() + 20
		while player.Parent and os.clock() < deadline do
			if isInventoryReady(player) then
				break
			end
			task.wait(0.5)
		end
		if player.Parent then
			WorldRemote:FireClient(player, "Accent", session.Data.LastMutationId)
		end
	end)
end

local function onPlayerRemoving(player)
	local userId = player.UserId
	-- [AUTOROLL] если ролл ещё идёт — доигрываем его прямо сейчас,
	-- иначе скины останутся «внутри машины» и потеряются при сохранении
	local session = getSession(player)
	if session.Autoroll then
		local ok, err = pcall(finishAutoroll, player, session.Autoroll.Token)
		if not ok then
			warn("[MutationMachine] finishAutoroll при выходе: " .. tostring(err))
		end
	end
	saveNow(userId, true)
	-- даём записи шанс завершиться
	local deadline = os.clock() + 5
	while sessions[userId] and sessions[userId].Saving and os.clock() < deadline do
		task.wait(0.1)
	end
	sessions[userId] = nil
end

Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, player in ipairs(Players:GetPlayers()) do
	task.spawn(onPlayerAdded, player)
end

game:BindToClose(function()
	for userId, session in pairs(sessions) do
		if session.Dirty and session.Loaded then
			saveNow(userId, true)
		end
	end
	local deadline = os.clock() + 5
	while os.clock() < deadline do
		local busy = false
		for _, session in pairs(sessions) do
			if session.Saving then
				busy = true
				break
			end
		end
		if not busy then
			break
		end
		task.wait(0.1)
	end
end)

if typeof(Config.IsVisiblePart) ~= "function" or typeof(Config.ConfigureHighlight) ~= "function" then
	warn("[MutationMachine] Конфиг старой версии (нет IsVisiblePart/ConfigureHighlight): "
		.. "замени ReplicatedStorage.MutationMachineConfig на версию из батча 30+. "
		.. "Сервер работает на встроенных защитах.")
end

print(("[MutationMachine] Сервер запущен (%s), мутаций: %d"):format(Config.Version, #Config.Mutations))
