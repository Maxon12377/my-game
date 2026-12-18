--[[
	UpgraderFactoryScript.lua  («UpgraderFactoryScript»)
	Тип: Script (сервер)
	Где лежит: ServerScriptService
	Назначение: «⚙️ Апгрейдер» — 3 слота на игрока, апгрейд износа скина на ступень выше
	(BS→WW→FT→MW→FN) за 30% цены скина и 4 часа реального времени. Своя модель в Workspace
	(Zone3_UpgraderFactory): BillboardGui со статусом + ProximityPrompt «E».
	Реплики: создаёт UpgraderFactory_Open (RemoteEvent, сервер→клиент «открой окно»),
	UpgraderFactory_Action (RemoteFunction: Get / Start(uid) / Cancel(slotId) / Claim(slotId)).
	Хранилище: DataStore "UpgraderFactory_v1", ключ FactoryUser_<userId> (ReadySkins, Slots).
	Деньги: ЧИТАЕТ И ПИШЕТ player.leaderstats.Money напрямую (общая валюта с CaseServer).
	Клиентская часть: UpgraderFactoryClient.lua (StarterPlayerScripts) — строит
	ScreenGui "UpgraderFactoryGui" и работает с этими же ремоутами.

	[FIX 21] Хранилище больше не спамит запросами в DataStore
	(варнинг «DataStore request was added to queue… Key = FactoryUser_…»):
	  • GetAsync — ровно ОДИН раз за сессию, в PlayerAdded; параллельные
	    загрузки одного ключа склеиваются (loadInFlight), есть ретраи;
	  • все игровые действия меняют только таблицу в памяти и зовут markDirty();
	  • запись — единственная функция saveUserIdState(): дебаунс SAVE_DEBOUNCE,
	    кулдаун SAVE_COOLDOWN на ключ, флаг saveInFlight, pcall + 3 попытки;
	  • автосейв AUTOSAVE_INTERVAL только для dirty-профилей;
	  • PlayerRemoving — принудительное сохранение, кэш чистится после успеха;
	  • BindToClose — сохранение всех dirty-профилей.
	Структура сохранения прежняя (ReadySkins, Slots) — старые сейвы читаются как есть.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")
local HttpService = game:GetService("HttpService")
local DataStoreService = game:GetService("DataStoreService")

-- =========================================================================
-- НАСТРОЙКИ АПГРЕЙДЕРА
-- =========================================================================
local WORKSPACE_MODEL_NAME = "Zone3_UpgraderFactory"
local DISABLE_MODEL_LIGHTS_AND_NEON = true
local UPGRADE_DURATION = 4 * 60 * 60 -- 4 часа (14400 сек)
-- [ECONOMY 10] 42% от цены скина. Максимальный шаг износа даёт +36%
-- (0.55 → 0.75), значит ни один шаг апгрейдера не приносит прибыли —
-- арбитража «купить дешёвый BS → проапгрейдить → продать» больше нет.
local COST_PERCENT = 0.42
local MAX_SLOTS = 3
local INTERACT_RADIUS = 24
-- AUTOSAVE_INTERVAL и остальные параметры сохранения — в блоке [FIX 21] ниже
-- (одно место, чтобы не было двух разных значений)

local function ensureRemote(name, className)
	local existing = ReplicatedStorage:FindFirstChild(name)
	if existing and existing:IsA(className) then
		return existing
	end
	if existing then
		warn(("[UpgraderFactory] Replacing ReplicatedStorage.%s with required class %s"):format(name, className))
		existing:Destroy()
	end
	local remote = Instance.new(className)
	remote.Name = name
	remote.Parent = ReplicatedStorage
	return remote
end

local function ensureRemoteEvent(name)
	return ensureRemote(name, "RemoteEvent")
end

local function ensureRemoteFunction(name)
	return ensureRemote(name, "RemoteFunction")
end

-- Register client-facing remotes before loading optional Cash Upgrade code.
local OpenUpgraderRemote = ensureRemoteEvent("UpgraderFactory_Open")
local ActionUpgraderRemote = ensureRemoteFunction("UpgraderFactory_Action")

local function makeCashUpgradeFallback()
	return {
		GetUpgradeModifiers = function()
			return { UpgraderDiscount = 0 }
		end,
	}
end

local function loadCashUpgradeService()
	local fallback = makeCashUpgradeFallback()
	local deadline = os.clock() + 15
	local serviceModule = ServerScriptService:FindFirstChild("CashUpgradeService")
	if not serviceModule then
		serviceModule = ServerScriptService:WaitForChild("CashUpgradeService", math.max(0, deadline - os.clock()))
	end
	if not serviceModule or not serviceModule:IsA("ModuleScript") then
		return fallback
	end

	-- Service требует конфиг внутри require; дождаться его с тем же общим
	-- дедлайном, чтобы не зависнуть на старте при неполной публикации.
	local configModule = ReplicatedStorage:FindFirstChild("CashUpgradeTreeConfig")
	if not configModule then
		configModule = ReplicatedStorage:WaitForChild("CashUpgradeTreeConfig", math.max(0, deadline - os.clock()))
	end
	if not configModule or not configModule:IsA("ModuleScript") then
		return fallback
	end

	local ok, service = pcall(require, serviceModule)
	if ok and typeof(service) == "table" and typeof(service.GetUpgradeModifiers) == "function" then
		return service
	end
	return fallback
end

-- Интеграция необязательна: при сбое используем базовую цену, не засыпая
-- Output предупреждениями и не останавливая запуск самого апгрейдера.
local CashUpgradeService = loadCashUpgradeService()

local UpgraderDS = DataStoreService:GetDataStore("UpgraderFactory_v1")

-- Общий мост к реальному инвентарю игрока (CaseServer, ServerStorage.PiggyBankBridge —
-- тот же мост используют PiggyBankServer и MutationMachineServer).
local inventoryBridge = ServerStorage:FindFirstChild("PiggyBankBridge")
task.spawn(function()
	if not inventoryBridge then
		local found = ServerStorage:WaitForChild("PiggyBankBridge", 60)
		if found and found:IsA("BindableFunction") then
			inventoryBridge = found
		elseif not found then
			warn("[UpgraderFactoryScript] Не найден ServerStorage.PiggyBankBridge — будет доступен только локальный кэш ReadySkins.")
		end
	end
end)

local function getInventoryBridge()
	if inventoryBridge and inventoryBridge.Parent then
		return inventoryBridge
	end
	local found = ServerStorage:FindFirstChild("PiggyBankBridge")
	if found and found:IsA("BindableFunction") then
		inventoryBridge = found
		return found
	end
	return nil
end

local function bridgeCall(action, player, extra)
	local bridge = getInventoryBridge()
	if not bridge then
		return nil
	end
	local ok, res = pcall(function()
		return bridge:Invoke(action, player, extra)
	end)
	if not ok then
		warn("[UpgraderFactoryScript] PiggyBankBridge error (" .. tostring(action) .. "): " .. tostring(res))
		return nil
	end
	return res
end

local function isCaseInventoryLoaded(player)
	return bridgeCall("IsLoaded", player) == true
end

local function getCaseInventory(player)
	local inv = bridgeCall("GetInventory", player)
	if typeof(inv) == "table" then
		return inv
	end
	return {}
end

local function cloneItemShallow(item)
	local copy = {}
	for k, v in pairs(item) do
		copy[k] = v
	end
	return copy
end

local WEAR_TIERS = {
	{ Id = "BS", Short = "BS", Name = "Battle-Scarred (BS)", Mult = 0.55, Color = Color3.fromRGB(245, 118, 108) },
	{ Id = "WW", Short = "WW", Name = "Well-Worn (WW)", Mult = 0.75, Color = Color3.fromRGB(255, 196, 92) },
	{ Id = "FT", Short = "FT", Name = "Field-Tested (FT)", Mult = 1.00, Color = Color3.fromRGB(228, 234, 246) },
	{ Id = "MW", Short = "MW", Name = "Minimal Wear (MW)", Mult = 1.20, Color = Color3.fromRGB(122, 218, 255) },
	{ Id = "FN", Short = "FN", Name = "Factory New (FN)", Mult = 1.50, Color = Color3.fromRGB(102, 248, 162) },
}

local WEAR_INDEX = {}
for i, tier in ipairs(WEAR_TIERS) do
	WEAR_INDEX[tier.Id] = i
	WEAR_INDEX[tier.Short] = i
end

local function getNextTier(skin)
	local cur = string.upper(tostring((skin and (skin.WearShort or skin.WearId)) or "BS"))
	local idx = WEAR_INDEX[cur]
	if not idx then
		local wearName = string.upper(tostring((skin and skin.WearName) or ""))
		local paren = string.match(wearName, "%(([A-Z]+)%)")
		if paren and WEAR_INDEX[paren] then
			idx = WEAR_INDEX[paren]
		end
	end
	if not idx then
		return WEAR_TIERS[1], 1
	end
	if idx >= #WEAR_TIERS then
		return nil, idx
	end
	return WEAR_TIERS[idx + 1], idx + 1
end

local function getSkinPrice(skin)
	return math.max(1, math.floor(tonumber(skin.Price) or tonumber(skin.BasePrice) or 100))
end

local function getUpgradeCost(skin, player)
	local discount = 0
	if player and CashUpgradeService then
		discount = CashUpgradeService.GetUpgradeModifiers(player).UpgraderDiscount or 0
	end
	discount = math.clamp(tonumber(discount) or 0, 0, 0.25)
	return math.max(1, math.floor(getSkinPrice(skin) * COST_PERCENT * (1 - discount) + 0.5))
end

local function makeUpgradedSkin(skin)
	local nextTier = getNextTier(skin)
	if not nextTier then
		return nil
	end
	local copy = table.clone(skin)
	local basePrice = math.max(1, tonumber(copy.BasePrice) or tonumber(copy.Price) or 100)
	local mutMult = math.max(1, tonumber(copy.MutationMultiplier) or 1)
	copy.BasePrice = basePrice
	copy.WearId = nextTier.Id
	copy.WearShort = nextTier.Short
	copy.WearName = nextTier.Name
	copy.WearMultiplier = nextTier.Mult
	if nextTier.Color then
		copy.WearColor = { nextTier.Color.R, nextTier.Color.G, nextTier.Color.B }
	end
	copy.Price = math.max(1, math.floor(basePrice * nextTier.Mult * mutMult + 0.5))
	return copy
end

-- =========================================================================
-- ПОДКЛЮЧЕНИЕ К МОДЕЛИ БЕЗ СВЕЧЕНИЯ И БЕЗ ПРИНУДИТЕЛЬНОГО СДВИГА
-- =========================================================================
local factoryInstance: Instance? = nil
local corePart: BasePart? = nil
local billboardStatus: TextLabel? = nil

local function getFactoryWorldPosition(): Vector3?
	if not factoryInstance or not factoryInstance.Parent then
		return nil
	end
	if factoryInstance:IsA("Model") then
		return factoryInstance:GetPivot().Position
	elseif factoryInstance:IsA("BasePart") then
		return factoryInstance.Position
	end
	if corePart and corePart.Parent then
		return corePart.Position
	end
	return nil
end

local function stripGlowFromModel(root: Instance)
	for _, desc in ipairs(root:GetDescendants()) do
		if desc:IsA("PointLight") or desc:IsA("SpotLight") or desc:IsA("SurfaceLight") then
			desc.Enabled = false
		elseif desc:IsA("BasePart") and desc.Material == Enum.Material.Neon then
			desc.Material = Enum.Material.SmoothPlastic
		end
	end
	if root:IsA("BasePart") and root.Material == Enum.Material.Neon then
		root.Material = Enum.Material.SmoothPlastic
	end
end

local function attachUpgraderControls(targetInstance: Instance, adorneePart: BasePart)
	local oldBb = targetInstance:FindFirstChild("UpgraderBillboard")
	if oldBb then
		oldBb:Destroy()
	end
	local oldPrompt = adorneePart:FindFirstChild("OpenUpgraderPrompt")
	if oldPrompt then
		oldPrompt:Destroy()
	end

	local bb = Instance.new("BillboardGui")
	bb.Name = "UpgraderBillboard"
	bb.Adornee = adorneePart
	bb.Size = UDim2.fromOffset(250, 60)
	bb.StudsOffset = Vector3.new(0, (adorneePart.Size.Y * 0.5) + 3.2, 0)
	bb.AlwaysOnTop = false
	bb.MaxDistance = 85
	bb.Parent = targetInstance

	local title = Instance.new("TextLabel")
	title.Size = UDim2.new(1, 0, 0.6, 0)
	title.BackgroundColor3 = Color3.fromRGB(16, 20, 30)
	title.BackgroundTransparency = 0.12
	title.BorderSizePixel = 0
	title.Font = Enum.Font.GothamBlack
	title.TextSize = 15
	title.TextColor3 = Color3.fromRGB(245, 185, 45)
	title.Text = "⚙️ Апгрейдер"
	title.Parent = bb

	local tc = Instance.new("UICorner")
	tc.CornerRadius = UDim.new(0, 8)
	tc.Parent = title

	billboardStatus = Instance.new("TextLabel")
	billboardStatus.Size = UDim2.new(1, 0, 0.36, 0)
	billboardStatus.Position = UDim2.new(0, 0, 0.64, 0)
	billboardStatus.BackgroundColor3 = Color3.fromRGB(20, 26, 38)
	billboardStatus.BackgroundTransparency = 0.2
	billboardStatus.BorderSizePixel = 0
	billboardStatus.Font = Enum.Font.GothamBold
	billboardStatus.TextSize = 11
	billboardStatus.TextColor3 = Color3.fromRGB(65, 215, 255)
	billboardStatus.Text = "30% • 4Ч • ДО FN"
	billboardStatus.Parent = bb

	local sc = Instance.new("UICorner")
	sc.CornerRadius = UDim.new(0, 6)
	sc.Parent = billboardStatus

	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "OpenUpgraderPrompt"
	prompt.ActionText = "Открыть"
	prompt.ObjectText = "⚙️ Апгрейдер"
	prompt.KeyboardKeyCode = Enum.KeyCode.E
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = 12
	prompt.RequiresLineOfSight = false
	prompt.Parent = adorneePart

	prompt.Triggered:Connect(function(player)
		OpenUpgraderRemote:FireClient(player)
	end)
end

local function bindWorkspaceFactory()
	local model = Workspace:FindFirstChild(WORKSPACE_MODEL_NAME)
	if not model then
		warn("[Upgrader] В Workspace не найдена модель '" .. WORKSPACE_MODEL_NAME .. "'.")
		return
	end

	factoryInstance = model

	if DISABLE_MODEL_LIGHTS_AND_NEON then
		stripGlowFromModel(model)
	end

	local targetPart: BasePart? = nil
	if model:IsA("BasePart") then
		targetPart = model
	else
		for _, desc in ipairs(model:GetDescendants()) do
			if desc:IsA("BasePart") and desc.CanCollide then
				targetPart = desc
				break
			end
		end
		if not targetPart then
			targetPart = model:FindFirstChildWhichIsA("BasePart", true)
		end
	end

	if targetPart then
		corePart = targetPart
		attachUpgraderControls(model, targetPart)
	end
end

bindWorkspaceFactory()

-- =========================================================================
-- [FIX 21] ДАННЫЕ ИГРОКОВ: ОДНА ЗАГРУЗКА, ПАМЯТЬ СЕССИИ, БЕЗОПАСНОЕ СОХРАНЕНИЕ
-- -------------------------------------------------------------------------
-- Причина варнинга «DataStore request was added to queue… Key = FactoryUser_…»:
--   • ensurePlayerState() вызывался из PlayerAdded, из стартового цикла,
--     из buildPayload (то есть на КАЖДЫЙ Get и на каждый отказ) и из
--     обработчика действий. Запись в playerData появлялась только ПОСЛЕ
--     ответа GetAsync, поэтому параллельные вызовы запускали параллельные
--     GetAsync на один и тот же ключ → очередь DataStore переполнялась;
--   • saveUserIdState() писал SetAsync откуда угодно (автосейв 45 с + выход +
--     BindToClose) без кулдауна на ключ и без флага «запись уже идёт» —
--     запросы на один ключ уходили пачкой.
-- Стало:
--   • GetAsync — строго один раз за сессию (PlayerAdded), с защитой от
--     параллельной загрузки и ретраями;
--   • действия меняют только таблицу в памяти и зовут markDirty();
--   • запись — единственная функция saveUserIdState() с дебаунсом, кулдауном,
--     isSaving-флагом, pcall и ретраями;
--   • автосейв раз в AUTOSAVE_INTERVAL только для dirty-профилей;
--   • PlayerRemoving — принудительное сохранение + очистка кэша после успеха;
--   • BindToClose — сохранение всех dirty-профилей.
-- Структура сейва не менялась: { ReadySkins = {...}, Slots = {...} }.
-- =========================================================================
local SAVE_DEBOUNCE = 12      -- через сколько секунд после изменения писать
local SAVE_COOLDOWN = 12      -- не чаще одного SetAsync на ключ в N секунд
local AUTOSAVE_INTERVAL = 75  -- страховочный автосейв (60-90 с)
local SAVE_MAX_RETRIES = 3    -- попыток на одну запись
local SAVE_RETRY_DELAY = 1.5  -- пауза между попытками (умножается на номер)
local LOAD_MAX_RETRIES = 3    -- попыток на загрузку профиля
local LOAD_RETRY_DELAY = 2
local SAVE_KEY_PREFIX = "FactoryUser_"

local playerData = {}       -- [userId] = { ReadySkins = {...}, Slots = {...} } — кэш сессии
local playerDirty = {}      -- [userId] = true → есть несохранённые изменения
local playerLoaded = {}     -- [userId] = true → данные пришли из DataStore
local playerLoadFailed = {} -- [userId] = true → загрузка не удалась (писать НЕЛЬЗЯ)
local loadInFlight = {}     -- [userId] = true → GetAsync уже идёт
local saveInFlight = {}     -- [userId] = true → SetAsync уже идёт
local saveQueued = {}       -- [userId] = true → просили сохранить во время записи
local saveScheduled = {}    -- [userId] = true → отложенный сейв уже запланирован
local lastSaveAt = {}       -- [userId] = os.clock() последней успешной записи
local playerLocks = {}
local lastActionAt = {}

local EMPTY_STATE = { ReadySkins = {}, Slots = {} }

-- forward-объявление: markDirty зовётся из loadPlayerState (ниже), а сама
-- функция определяется дальше. Без этого в момент вызова это был бы global nil.
local markDirty

local function saveKey(userId)
	return SAVE_KEY_PREFIX .. tostring(userId)
end

-- Поверхностная копия списка предметов: пока SetAsync отправляет данные,
-- игровые действия не могут незаметно поменять уже отправляемый снимок.
local function copyItemList(list)
	local out = {}
	for index, item in ipairs(list or {}) do
		if typeof(item) == "table" then
			local copy = {}
			for key, value in pairs(item) do
				copy[key] = value
			end
			out[index] = copy
		else
			out[index] = item
		end
	end
	return out
end

local function defaultSkinsForTest()
	return {
		{ Uid = HttpService:GenerateGUID(false), Name = "AK-47 | Rust Coat", BasePrice = 1000, Price = 550, WearId = "BS", WearShort = "BS", MutationMultiplier = 1 },
		{ Uid = HttpService:GenerateGUID(false), Name = "AWP | Desert Storm", BasePrice = 2000, Price = 1500, WearId = "WW", WearShort = "WW", MutationMultiplier = 1 },
		{ Uid = HttpService:GenerateGUID(false), Name = "M4A1-S | Night Ops", BasePrice = 1500, Price = 1500, WearId = "FT", WearShort = "FT", MutationMultiplier = 1 },
		{ Uid = HttpService:GenerateGUID(false), Name = "Glock-18 | Neon Core", BasePrice = 1200, Price = 1440, WearId = "MW", WearShort = "MW", MutationMultiplier = 1 },
	}
end

-- Разбор сохранения. Структура сейва прежняя, старые профили читаются как есть.
local function buildStateFromSaved(uid, ok, saved)
	local state = {
		ReadySkins = {},
		Slots = {},
	}
	local usedDefaults = false

	if ok and typeof(saved) == "table" then
		if typeof(saved.ReadySkins) == "table" then
			for _, item in ipairs(saved.ReadySkins) do
				if typeof(item) == "table" and item.Name then
					table.insert(state.ReadySkins, item)
				end
			end
		end
		if typeof(saved.Slots) == "table" then
			for _, slot in ipairs(saved.Slots) do
				if typeof(slot) == "table" and typeof(slot.Item) == "table" then
					local fallbackFee = getUpgradeCost(slot.Item)
					table.insert(state.Slots, {
						SlotId = tostring(slot.SlotId or HttpService:GenerateGUID(false)),
						StartedAt = tonumber(slot.StartedAt) or os.time(),
						Duration = tonumber(slot.Duration) or UPGRADE_DURATION,
						PaidFee = math.max(0, math.floor(tonumber(slot.PaidFee) or fallbackFee)),
						FromCaseInventory = slot.FromCaseInventory == true,
						Item = slot.Item,
					})
				end
			end
		end
	else
		usedDefaults = true
	end

	if usedDefaults then
		-- Реальный инвентарь игрока берётся напрямую из CaseServer через PiggyBankBridge,
		-- поэтому новым профилям не подмешиваем 4 тестовых скина.
		state.ReadySkins = {}
	end
	return state
end

-- [FIX 21] Единственная точка GetAsync: один запрос на игрока за сессию.
-- Параллельные вызовы (PlayerAdded + стартовый цикл + запоздавший запрос
-- клиента) склеиваются через loadInFlight — второго GetAsync не будет.
local function loadPlayerState(player)
	local uid = player.UserId
	if playerData[uid] then
		return playerData[uid]
	end
	if loadInFlight[uid] then
		local waited = 0
		while loadInFlight[uid] and waited < 60 do
			task.wait(0.1)
			waited += 1
		end
		return playerData[uid]
	end

	loadInFlight[uid] = true
	local ok, saved, lastErr = false, nil, nil
	for attempt = 1, LOAD_MAX_RETRIES do
		ok, saved = pcall(function()
			return UpgraderDS:GetAsync(saveKey(uid))
		end)
		if ok then
			lastErr = nil
			break
		end
		lastErr = saved
		if attempt < LOAD_MAX_RETRIES then
			task.wait(LOAD_RETRY_DELAY * attempt)
		end
	end

	local state = buildStateFromSaved(uid, ok, saved)
	playerData[uid] = state
	playerLoaded[uid] = ok == true
	playerLoadFailed[uid] = ok ~= true
	loadInFlight[uid] = nil

	if ok then
		-- новый профиль: сейва ещё нет — запишем дефолт при первом изменении
		if playerDirty[uid] then
			markDirty(uid)
		end
	else
		warn("[UpgraderFactoryScript] Не удалось загрузить профиль '" .. saveKey(uid)
			.. "': " .. tostring(lastErr) .. ". Сохранение для игрока отключено, чтобы не затереть данные.")
	end

	return state
end

-- Доступ ТОЛЬКО из памяти: никаких DataStore-запросов из игровых действий.
local function getPlayerState(player)
	if not player then
		return nil
	end
	return playerData[player.UserId]
end

local function clearPlayerSession(uid)
	playerData[uid] = nil
	playerDirty[uid] = nil
	playerLoaded[uid] = nil
	playerLoadFailed[uid] = nil
	loadInFlight[uid] = nil
	saveInFlight[uid] = nil
	saveQueued[uid] = nil
	saveScheduled[uid] = nil
	lastSaveAt[uid] = nil
	playerLocks[uid] = nil
	lastActionAt[uid] = nil
end

-- [FIX 21] ЕДИНСТВЕННАЯ точка записи в DataStore.
-- Ключ FactoryUser_<userId>: не чаще одного SetAsync в SAVE_COOLDOWN секунд,
-- вторая параллельная запись невозможна (saveInFlight), запрос идёт из
-- снимка данных (copyItemList), ошибки повторяются SAVE_MAX_RETRIES раз.
-- force = true используется только при выходе игрока и закрытии сервера.
local saveUserIdState

-- Пометить профиль изменённым и запланировать отложенное сохранение.
-- Игровые действия зовут ТОЛЬКО это — в DataStore отсюда ничего не уходит.
markDirty = function(userId)
	if not userId then
		return
	end
	playerDirty[userId] = true
	if not playerData[userId] or playerLoadFailed[userId] then
		return
	end
	if saveScheduled[userId] or saveInFlight[userId] then
		return
	end
	saveScheduled[userId] = true
	task.delay(SAVE_DEBOUNCE, function()
		saveScheduled[userId] = nil
		if playerDirty[userId] then
			saveUserIdState(userId, false)
		end
	end)
end

local function scheduleSaveAfterCooldown(userId, seconds)
	if saveScheduled[userId] then
		return
	end
	saveScheduled[userId] = true
	task.delay(math.max(0.5, seconds), function()
		saveScheduled[userId] = nil
		if playerDirty[userId] then
			saveUserIdState(userId, false)
		end
	end)
end

saveUserIdState = function(userId, force)
	local state = playerData[userId]
	if not state then
		return false, "no_state"
	end
	if playerLoadFailed[userId] or not playerLoaded[userId] then
		-- профиль не пришёл из DataStore: писать нельзя, иначе затрём живой сейв
		return false, "not_loaded"
	end
	if not force and not playerDirty[userId] then
		return true, "clean"
	end
	if saveInFlight[userId] then
		-- запись уже идёт: не запускаем вторую, а попросим повторить после неё
		saveQueued[userId] = true
		return false, "in_flight"
	end
	if not force then
		local since = os.clock() - (lastSaveAt[userId] or -math.huge)
		if since < SAVE_COOLDOWN then
			scheduleSaveAfterCooldown(userId, SAVE_COOLDOWN - since + 0.1)
			return false, "cooldown"
		end
	end

	saveInFlight[userId] = true
	local key = saveKey(userId)
	local payload = {
		ReadySkins = copyItemList(state.ReadySkins),
		Slots = copyItemList(state.Slots),
	}

	local ok, lastErr = false, nil
	for attempt = 1, SAVE_MAX_RETRIES do
		ok, lastErr = pcall(function()
			UpgraderDS:SetAsync(key, payload)
		end)
		if ok then
			lastErr = nil
			break
		end
		if attempt < SAVE_MAX_RETRIES then
			task.wait(SAVE_RETRY_DELAY * attempt)
		end
	end

	saveInFlight[userId] = nil

	if ok then
		playerDirty[userId] = nil
		lastSaveAt[userId] = os.clock()
	else
		warn("[UpgraderFactoryScript] Save failed for " .. key .. " после "
			.. tostring(SAVE_MAX_RETRIES) .. " попыток: " .. tostring(lastErr))
	end

	-- пока шла запись, профиль могли изменить ещё раз — сохраним ещё разок
	if saveQueued[userId] then
		saveQueued[userId] = nil
		if playerDirty[userId] then
			scheduleSaveAfterCooldown(userId, SAVE_COOLDOWN)
		end
	end

	return ok
end

local function getMoneyValue(player)
	local ls = player:FindFirstChild("leaderstats")
	return ls and ls:FindFirstChild("Money")
end

local function refreshFactoryStatusText()
	if not billboardStatus then
		return
	end
	local busy = 0
	for _, st in pairs(playerData) do
		busy += #(st.Slots or {})
	end

	if busy > 0 then
		billboardStatus.Text = "В РАБОТЕ: " .. tostring(busy) .. " СЛОТ(А)"
		billboardStatus.TextColor3 = Color3.fromRGB(255, 210, 95)
	else
		billboardStatus.Text = "30% • 4Ч • ДО FN"
		billboardStatus.TextColor3 = Color3.fromRGB(165, 185, 215)
	end
end

task.spawn(function()
	while true do
		task.wait(2)
		refreshFactoryStatusText()
	end
end)

-- [FIX 21] Страховочный автосейв: раз в AUTOSAVE_INTERVAL и ТОЛЬКО для
-- профилей с несохранёнными изменениями. Между ключами пауза, чтобы запросы
-- не уходили пачкой.
task.spawn(function()
	while true do
		task.wait(AUTOSAVE_INTERVAL)
		local pending = {}
		for userId, isDirty in pairs(playerDirty) do
			if isDirty and playerData[userId] and not playerLoadFailed[userId] then
				table.insert(pending, userId)
			end
		end
		for _, userId in ipairs(pending) do
			saveUserIdState(userId, false)
			task.wait(0.4)
		end
	end
end)

local function appendSkinEntry(skinsOut, seenUids, item, source, player)
	if typeof(item) ~= "table" then
		return
	end
	local uidStr = item.Uid ~= nil and tostring(item.Uid) or ""
	if uidStr ~= "" then
		if seenUids[uidStr] then
			return
		end
		seenUids[uidStr] = true
	end

	local nextTier = getNextTier(item)
	local nextItem = makeUpgradedSkin(item)
	table.insert(skinsOut, {
		Uid = uidStr,
		Name = tostring(item.Name or "Неизвестный предмет"),
		-- [FIX 18] редкость и кейс нужны клиенту, чтобы нарисовать иконку
		-- (атлас IconsAtlas) и подкрасить карточку по редкости. Только данные.
		Rarity = item.Rarity,
		CaseId = item.CaseId,
		CaseName = item.CaseName,
		WearId = item.WearId,
		WearShort = tostring(item.WearShort or item.WearId or "BS"),
		WearName = item.WearName,
		WearMultiplier = item.WearMultiplier,
		WearColor = item.WearColor,
		MutationId = item.MutationId,
		MutationName = item.MutationName,
		MutationMultiplier = item.MutationMultiplier,
		BasePrice = item.BasePrice,
		Price = getSkinPrice(item),
		CanUpgrade = nextTier ~= nil,
		NextWearShort = nextTier and nextTier.Short or "MAX",
		NextPrice = nextItem and getSkinPrice(nextItem) or getSkinPrice(item),
		Cost30 = getUpgradeCost(item, player),
		Source = source,
	})
end

local function buildPayload(player, message, success)
	-- [FIX 21] Только память сессии. Раньше здесь звался ensurePlayerState(),
	-- который на каждый Get/отказ мог запустить GetAsync → очередь DataStore.
	local memState = getPlayerState(player)
	local state = memState or EMPTY_STATE
	local caseLoaded = isCaseInventoryLoaded(player)
	if not memState and (message == nil or message == "") then
		message = "Данные апгрейдера загружаются…"
		success = false
	elseif memState and not caseLoaded and getInventoryBridge() ~= nil and (message == nil or message == "") then
		message = "Инвентарь игрока ещё загружается…"
	end
	local now = os.time()
	local moneyObj = getMoneyValue(player)
	local money = moneyObj and tonumber(moneyObj.Value) or 0

	local slotsOut = {}
	for _, slot in ipairs(state.Slots) do
		local dur = math.max(1, tonumber(slot.Duration) or UPGRADE_DURATION)
		local started = tonumber(slot.StartedAt) or now
		local rem = math.max(0, dur - math.max(0, now - started))
		local refund = math.max(0, math.floor(tonumber(slot.PaidFee) or getUpgradeCost(slot.Item)))
		table.insert(slotsOut, {
			SlotId = slot.SlotId,
			StartedAt = started,
			Duration = dur,
			Remaining = rem,
			Ready = rem <= 0,
			Refund = refund,
			Item = slot.Item,
			NextItem = makeUpgradedSkin(slot.Item),
		})
	end

	-- Собираем ПОЛНЫЙ список скинов без скрытых фильтров и лимитов:
	-- 1) все скины из реального инвентаря игрока (CaseServer через PiggyBankBridge);
	-- 2) любые старые скины из UpgraderFactory_v1.ReadySkins (без дублей по Uid и без потери предметов).
	local skinsOut = {}
	local seenUids = {}
	local caseInv = getCaseInventory(player)
	for _, item in ipairs(caseInv) do
		appendSkinEntry(skinsOut, seenUids, item, "CaseInventory", player)
	end
	for _, item in ipairs(state.ReadySkins) do
		appendSkinEntry(skinsOut, seenUids, item, "LegacyReady", player)
	end

	return {
		Success = success ~= false,
		Loaded = (memState ~= nil) and (caseLoaded or getInventoryBridge() == nil),
		Message = message or "",
		Money = money,
		MaxSlots = MAX_SLOTS,
		Slots = slotsOut,
		Skins = skinsOut,
	}
end

local function isNearFactory(player)
	local factoryPos = getFactoryWorldPosition()
	if not factoryPos then
		return false
	end
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if not root then
		return false
	end
	if (root.Position - factoryPos).Magnitude <= INTERACT_RADIUS then
		return true
	end
	-- Допускаем взаимодействие внутри контура модели, но не дальше него.
	if factoryInstance and factoryInstance.Parent then
		local frame, size
		if factoryInstance:IsA("Model") then
			frame, size = factoryInstance:GetBoundingBox()
		elseif factoryInstance:IsA("BasePart") then
			frame, size = factoryInstance.CFrame, factoryInstance.Size
		end
		if frame and size then
			local radius = math.sqrt(size.X * size.X + size.Z * size.Z) / 2 + 2.5
			local delta = root.Position - frame.Position
			return radius <= 80 and Vector2.new(delta.X, delta.Z).Magnitude <= radius
				and math.abs(delta.Y) <= size.Y / 2 + 12
		end
	end
	return false
end

ActionUpgraderRemote.OnServerInvoke = function(player, cmd, param)
	if not player or not player:IsA("Player") then
		return { Success = false, Message = "Ошибка игрока." }
	end

	if cmd == "Get" then
		return buildPayload(player, "", true)
	end

	if not isNearFactory(player) then
		return buildPayload(player, "Подойди ближе к ⚙️ Апгрейдеру.", false)
	end

	local uid = player.UserId
	local nowClock = os.clock()
	if nowClock - (lastActionAt[uid] or 0) < 0.25 then
		return buildPayload(player, "Не так быстро.", false)
	end
	lastActionAt[uid] = nowClock

	if playerLocks[uid] then
		return buildPayload(player, "Подожди секунду...", false)
	end
	playerLocks[uid] = true

	local out
	local ok, err = pcall(function()
		-- [FIX 21] Никакого GetAsync по каждому действию: состояние уже в памяти.
		-- Если профиль ещё грузится — дождёмся текущей загрузки (второй запрос
		-- не создаётся) и только потом работаем.
		local state = getPlayerState(player) or loadPlayerState(player)
		if not state then
			out = buildPayload(player, "Данные ещё загружаются, попробуй через секунду.", false)
			return
		end
		if playerLoadFailed[uid] then
			out = buildPayload(player, "Не удалось загрузить профиль апгрейдера. Не сохраняю, чтобы не потерять данные.", false)
			return
		end
		local now = os.time()

		if cmd == "Start" then
			if typeof(param) ~= "string" or param == "" then
				out = buildPayload(player, "Выбери скин.", false)
				return
			end
			if #state.Slots >= MAX_SLOTS then
				out = buildPayload(player, "Все слоты (" .. MAX_SLOTS .. "/" .. MAX_SLOTS .. ") заняты.", false)
				return
			end

			-- Сначала ищем скин в основном инвентаре игрока (CaseServer через PiggyBankBridge).
			local caseInv = getCaseInventory(player)
			local casePreview = nil
			for _, item in ipairs(caseInv) do
				if typeof(item) == "table" and tostring(item.Uid or "") == param then
					casePreview = item
					break
				end
			end

			if casePreview then
				local nextTierPreview = getNextTier(casePreview)
				if not nextTierPreview then
					out = buildPayload(player, "Скин уже максимального качества (FN)!", false)
					return
				end
				local feePreview = getUpgradeCost(casePreview, player)
				local moneyObj = getMoneyValue(player)
				if not moneyObj or tonumber(moneyObj.Value) < feePreview then
					out = buildPayload(player, "Не хватает денег! Нужно $" .. tostring(feePreview) .. ".", false)
					return
				end

				local removed = bridgeCall("RemoveItemByUid", player, param)
				if typeof(removed) ~= "table" then
					out = buildPayload(player, "Скина уже нет в инвентаре.", false)
					return
				end

				local nextTier = getNextTier(removed)
				local fee = getUpgradeCost(removed, player)
				if not nextTier then
					bridgeCall("AddItem", player, removed)
					out = buildPayload(player, "Скин уже максимального качества (FN)!", false)
					return
				end
				if not moneyObj or tonumber(moneyObj.Value) < fee then
					bridgeCall("AddItem", player, removed)
					out = buildPayload(player, "Не хватает денег! Нужно $" .. tostring(fee) .. ".", false)
					return
				end

				moneyObj.Value -= fee
				table.insert(state.Slots, {
					SlotId = HttpService:GenerateGUID(false),
					StartedAt = now,
					Duration = UPGRADE_DURATION,
					PaidFee = fee,
					FromCaseInventory = true,
					Item = cloneItemShallow(removed),
				})
				bridgeCall("MarkDirty", player)
				markDirty(uid) -- [FIX 21] только в память, запись — дебаунсом
				refreshFactoryStatusText()
				local engHook = ServerStorage:FindFirstChild("EngagementHook")
				if engHook and engHook:IsA("BindableEvent") then
					engHook:Fire("UpgraderStart", player, 1)
				end
				out = buildPayload(player, string.format("Подтверждено! Апгрейд до %s запущен на 4ч (-$%d).", nextTier.Short, fee), true)
				return
			end

			-- Резервный поиск в старом кэше ReadySkins (для уже лежавших в апгрейдере скинов).
			local foundIdx
			for i, item in ipairs(state.ReadySkins) do
				if tostring(item.Uid or "") == param then
					foundIdx = i
					break
				end
			end
			if not foundIdx then
				out = buildPayload(player, "Скин не найден.", false)
				return
			end

			local item = state.ReadySkins[foundIdx]
			local nextTier = getNextTier(item)
			if not nextTier then
				out = buildPayload(player, "Скин уже максимального качества (FN)!", false)
				return
			end

			local fee = getUpgradeCost(item, player)
			local moneyObj = getMoneyValue(player)
			if not moneyObj or tonumber(moneyObj.Value) < fee then
				out = buildPayload(player, "Не хватает денег! Нужно $" .. tostring(fee) .. ".", false)
				return
			end

			moneyObj.Value -= fee
			table.remove(state.ReadySkins, foundIdx)
			table.insert(state.Slots, {
				SlotId = HttpService:GenerateGUID(false),
				StartedAt = now,
				Duration = UPGRADE_DURATION,
				PaidFee = fee,
				FromCaseInventory = false,
				Item = item,
			})
			markDirty(uid) -- [FIX 21] только в память, запись — дебаунсом
			refreshFactoryStatusText()
			local engHook = ServerStorage:FindFirstChild("EngagementHook")
			if engHook and engHook:IsA("BindableEvent") then
				engHook:Fire("UpgraderStart", player, 1)
			end
			out = buildPayload(player, string.format("Подтверждено! Апгрейд до %s запущен на 4ч (-$%d).", nextTier.Short, fee), true)

		elseif cmd == "Cancel" then
			if typeof(param) ~= "string" then
				out = buildPayload(player, "Неверный слот.", false)
				return
			end
			local slotIdx
			for i, s in ipairs(state.Slots) do
				if s.SlotId == param then
					slotIdx = i
					break
				end
			end
			if not slotIdx then
				out = buildPayload(player, "Слот не найден.", false)
				return
			end

			local slot = state.Slots[slotIdx]
			local elapsed = math.max(0, now - (tonumber(slot.StartedAt) or now))
			local dur = math.max(1, tonumber(slot.Duration) or UPGRADE_DURATION)
			if elapsed >= dur then
				out = buildPayload(player, "Апгрейд уже готов — нажми «Забрать».", false)
				return
			end

			local refund = math.max(0, math.floor(tonumber(slot.PaidFee) or getUpgradeCost(slot.Item)))
			local moneyObj = getMoneyValue(player)
			if moneyObj and refund > 0 then
				moneyObj.Value += refund
			end

			table.remove(state.Slots, slotIdx)
			if slot.FromCaseInventory then
				local added = bridgeCall("AddItem", player, slot.Item)
				if added == true then
					bridgeCall("MarkDirty", player)
				else
					warn("[UpgraderFactoryScript] Не удалось вернуть скин в CaseServer при отмене — сохранён в ReadySkins.")
					table.insert(state.ReadySkins, slot.Item)
				end
			else
				table.insert(state.ReadySkins, slot.Item)
			end
			markDirty(uid) -- [FIX 21] только в память, запись — дебаунсом
			refreshFactoryStatusText()
			out = buildPayload(player, string.format("Апгрейд отменён. Скин возвращён, деньги возвращены (+$%d).", refund), true)

		elseif cmd == "Claim" then
			if typeof(param) ~= "string" then
				out = buildPayload(player, "Неверный слот.", false)
				return
			end
			local slotIdx
			for i, s in ipairs(state.Slots) do
				if s.SlotId == param then
					slotIdx = i
					break
				end
			end
			if not slotIdx then
				out = buildPayload(player, "Слот не найден.", false)
				return
			end

			local slot = state.Slots[slotIdx]
			local elapsed = math.max(0, now - (tonumber(slot.StartedAt) or now))
			local dur = math.max(1, tonumber(slot.Duration) or UPGRADE_DURATION)
			if elapsed < dur then
				out = buildPayload(player, "4 часа ещё не прошли.", false)
				return
			end

			local upgraded = makeUpgradedSkin(slot.Item) or slot.Item
			table.remove(state.Slots, slotIdx)
			if slot.FromCaseInventory then
				local added = bridgeCall("AddItem", player, upgraded)
				if added == true then
					bridgeCall("MarkDirty", player)
				else
					warn("[UpgraderFactoryScript] Не удалось вернуть улучшенный скин в CaseServer — сохранён в ReadySkins.")
					table.insert(state.ReadySkins, upgraded)
				end
			else
				table.insert(state.ReadySkins, upgraded)
			end
			markDirty(uid) -- [FIX 21] только в память, запись — дебаунсом
			refreshFactoryStatusText()
			out = buildPayload(player, "Готово! Качество теперь " .. tostring(upgraded.WearShort) .. ".", true)
		else
			out = buildPayload(player, "Неизвестная команда.", false)
		end
	end)

	playerLocks[uid] = nil

	if not ok then
		warn("[UpgraderFactoryScript] Error: " .. tostring(err))
		return buildPayload(player, "Ошибка сервера.", false)
	end

	return out
end

-- [FIX 21] Загрузка профиля: РОВНО один GetAsync на игрока за сессию.
local function onPlayerAdded(player)
	task.spawn(function()
		loadPlayerState(player)
		refreshFactoryStatusText()
	end)
end

Players.PlayerAdded:Connect(onPlayerAdded)

-- Игроки, которые уже были на сервере к моменту запуска скрипта
for _, plr in ipairs(Players:GetPlayers()) do
	onPlayerAdded(plr)
end

Players.PlayerRemoving:Connect(function(player)
	local uid = player.UserId
	local saved, reason = saveUserIdState(uid, true)

	-- Если в этот момент уже шла запись — дождёмся её и сохраним ещё раз,
	-- чтобы в DataStore уехали самые свежие данные.
	if saved ~= true and reason == "in_flight" then
		local waited = 0
		while saveInFlight[uid] and waited < 30 do
			task.wait(0.1)
			waited += 1
		end
		saved, reason = saveUserIdState(uid, true)
	end

	if saved == true or reason == "clean" then
		-- сохранилось (или сохранять было нечего) — кэш сессии больше не нужен
		clearPlayerSession(uid)
	elseif playerData[uid] then
		-- не сохранилось: НЕ выбрасываем данные, автосейв попробует ещё раз
		if playerLoadFailed[uid] then
			clearPlayerSession(uid)
		else
			warn("[UpgraderFactoryScript] Профиль " .. tostring(player.Name)
				.. " не сохранён при выходе (" .. tostring(reason)
				.. ") — оставлен в памяти, автосейв повторит попытку.")
		end
	else
		clearPlayerSession(uid)
	end

	playerLocks[uid] = nil
	lastActionAt[uid] = nil
	refreshFactoryStatusText()
end)

game:BindToClose(function()
	local pending = {}
	for userId, isDirty in pairs(playerDirty) do
		if isDirty and playerData[userId] and not playerLoadFailed[userId] then
			table.insert(pending, userId)
		end
	end
	if #pending == 0 then
		return
	end
	print("[UpgraderFactoryScript] Сервер закрывается — сохраняю " .. tostring(#pending) .. " профилей…")
	for _, userId in ipairs(pending) do
		-- незавершённую запись сначала дождёмся, иначе данные уедут устаревшими
		local waited = 0
		while saveInFlight[userId] and waited < 20 do
			task.wait(0.1)
			waited += 1
		end
		saveUserIdState(userId, true)
		task.wait(0.2)
	end
end)