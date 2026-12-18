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
local CashUpgradeService

-- Единый серверный генератор: клиент не влияет на результат ролла ничем
local RNG = Random.new()

local ModelName = Config.ModelName
local Rules = Config.Rules
local Theme = Config.Theme

-- [BATCH56] Единая шкала множителей денег по порядку от 1-й к 6-й мутации (×2..×7)
local MUTATION_MULTIPLIERS = {
	ChromeShift = 2,      -- 1) Хромовый сдвиг -> ×2
	CryoRift = 3,         -- 2) Крио-разлом -> ×3
	PlasmaResonance = 4,  -- 3) Плазменный резонанс -> ×4
	Singularity = 5,      -- 4) Сингулярность -> ×5
	AstralFracture = 6,   -- 5) Астральный излом -> ×6
	NullMatter = 7,       -- 6) Нуль-материя -> ×7
}

local function mutationMultiplier(mutation)
	if typeof(mutation) == "table" then
		local id = tostring(mutation.Id or "")
		if MUTATION_MULTIPLIERS[id] then
			return MUTATION_MULTIPLIERS[id]
		end
		return math.max(1, tonumber(mutation.Multiplier) or 1)
	elseif typeof(mutation) == "string" then
		if MUTATION_MULTIPLIERS[mutation] then
			return MUTATION_MULTIPLIERS[mutation]
		end
		local found = Config.GetById(mutation)
		return found and math.max(1, tonumber(found.Multiplier) or 1) or 1
	end
	return 1
end

-- синхронизируем Config.Mutations сразу при старте (страховка на случай старого Config)
for index, mutation in ipairs(Config.Mutations or {}) do
	local canonical = MUTATION_MULTIPLIERS[mutation.Id] or (index + 1)
	mutation.Multiplier = canonical
end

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

local function loadCashUpgradeService()
	local fallback = {
		GetUpgradeModifiers = function()
			return { MutationChanceMultiplier = 1 }
		end,
	}
	local serviceModule = ServerScriptService:FindFirstChild("CashUpgradeService")
	if not serviceModule then
		serviceModule = ServerScriptService:WaitForChild("CashUpgradeService", 15)
	end
	local treeConfigModule = ReplicatedStorage:FindFirstChild("CashUpgradeTreeConfig")
	if not serviceModule or not serviceModule:IsA("ModuleScript")
		or not treeConfigModule or not treeConfigModule:IsA("ModuleScript") then
		return fallback
	end
	local ok, service = pcall(require, serviceModule)
	if ok and typeof(service) == "table" and typeof(service.GetUpgradeModifiers) == "function" then
		return service
	end
	return fallback
end
CashUpgradeService = loadCashUpgradeService()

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
		-- [BATCH46] скины, получившие мутацию, ОСТАЮТСЯ в машине в своём слоте
		-- и ждут, пока игрок сам их заберёт ([номер слота] = предмет)
		PendingSlots = {},
		-- [BATCH56] история выпавших мутаций по Uid конкретного экземпляра скина:
		-- { [uid] = { "ChromeShift", "CryoRift", ... } } — не смешивается между слотами
		ItemHistory = {},
	}
end

local MAX_SAVED_ITEM_HISTORY = 200

local function normalizeHistoryList(rawList)
	local out = {}
	local seen = {}
	if typeof(rawList) ~= "table" then
		return out
	end
	for _, rawId in ipairs(rawList) do
		local id = tostring(rawId or "")
		if id ~= "" and id ~= "None" and Config.GetById(id) and not seen[id] then
			seen[id] = true
			out[#out + 1] = id
		end
	end
	return out
end

local function itemHistoryForUid(profile, uid, item)
	local set = {}
	local list = {}
	local function addId(rawId)
		local id = tostring(rawId or "")
		if id ~= "" and id ~= "None" and Config.GetById(id) and not set[id] then
			set[id] = true
			list[#list + 1] = id
		end
	end
	if typeof(profile) == "table" and typeof(profile.ItemHistory) == "table" and typeof(uid) == "string" and uid ~= "" then
		local stored = profile.ItemHistory[uid]
		if typeof(stored) == "table" then
			for _, id in ipairs(stored) do
				addId(id)
			end
		end
	end
	if typeof(item) == "table" then
		if typeof(item.MutationHistory) == "table" then
			for _, id in ipairs(item.MutationHistory) do
				addId(id)
			end
		end
		addId(item.MutationId)
	end
	return set, list
end

local function recordItemMutationHistory(session, item, ...)
	if typeof(session) ~= "table" or typeof(session.Data) ~= "table" or typeof(item) ~= "table" then
		return {}
	end
	local uid = tostring(item.Uid or "")
	if uid == "" then
		return {}
	end
	session.Data.ItemHistory = session.Data.ItemHistory or {}
	local set, list = itemHistoryForUid(session.Data, uid, item)
	local extra = { ... }
	for _, rawId in ipairs(extra) do
		local id = tostring(rawId or "")
		if id ~= "" and id ~= "None" and Config.GetById(id) and not set[id] then
			set[id] = true
			list[#list + 1] = id
		end
	end
	if #list > 0 then
		session.Data.ItemHistory[uid] = list
		item.MutationHistory = table.clone(list)
	end
	return list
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

-- ══════════════════════════════════════════════════════════════════════════
--  [BATCH47] ОЧИСТКА ДАННЫХ ПЕРЕД SetAsync — лечим ошибку 104
--  "DataStoreService: CantStoreValue: Cannot store Dictionary in data store".
--
--  DataStore принимает ТОЛЬКО: string / number / boolean и обычные таблицы,
--  где ключи — либо строка, либо целые числа 1..N (сплошной массив).
--  Нельзя: Color3 и прочие Roblox-типы (Color3 внутри записи даёт как раз
--  ошибку «Cannot store Dictionary»), Instance, функции, потоки, NaN/inf,
--  а также таблицы со «смешанными» ключами и дырами в массиве.
-- ══════════════════════════════════════════════════════════════════════════
local SAVE_MAX_DEPTH = 5

local function isFiniteNumber(value)
	return typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- Color3 → "#RRGGBB" (в тестовом стенде Color3 — таблица {R, G, B})
local function isColorLike(value)
	if typeof(value) == "Color3" then
		return true
	end
	if typeof(value) ~= "table" then
		return false
	end
	local red, green, blue = rawget(value, "R"), rawget(value, "G"), rawget(value, "B")
	if not (isFiniteNumber(red) and isFiniteNumber(green) and isFiniteNumber(blue)) then
		return false
	end
	for key in pairs(value) do
		if key ~= "R" and key ~= "G" and key ~= "B" then
			return false
		end
	end
	return true
end

local function colorToHex(color)
	local function channel(value)
		return string.format("%02X", math.clamp(math.floor((tonumber(value) or 0) * 255 + 0.5), 0, 255))
	end
	return "#" .. channel(color.R) .. channel(color.G) .. channel(color.B)
end

local function hexToColor(text)
	if typeof(text) ~= "string" then
		return nil
	end
	local red, green, blue = string.match(text, "^#(%x%x)(%x%x)(%x%x)$")
	if not red then
		return nil
	end
	return Color3.fromRGB(tonumber(red, 16), tonumber(green, 16), tonumber(blue, 16))
end

-- {r, g, b} (0..1) → Color3
local function tripletToColor(value)
	if typeof(value) ~= "table" or #value < 3 then
		return nil
	end
	local red, green, blue = tonumber(value[1]), tonumber(value[2]), tonumber(value[3])
	if not (red and green and blue) then
		return nil
	end
	return Color3.new(red, green, blue)
end

-- Одно значение → примитив, который DataStore точно примет.
-- nil = значение сохранить нельзя (тогда поле просто выпадает).
local function toStorableValue(value, depth)
	depth = depth or 0
	if depth > SAVE_MAX_DEPTH then
		return nil
	end

	local kind = typeof(value)
	if kind == "string" then
		return value
	elseif kind == "number" then
		if not isFiniteNumber(value) then
			return nil -- NaN / inf DataStore не принимает
		end
		return value
	elseif kind == "boolean" then
		return value
	end

	if isColorLike(value) then
		return colorToHex(value) -- Color3 → "#RRGGBB"
	end

	if kind ~= "table" then
		-- Instance, function, thread, Vector3, EnumItem, userdata — не сохраняем
		return nil
	end

	-- таблица: считаем ключи, чтобы понять массив это или словарь
	local numericKeys, stringKeys, badKey = 0, 0, false
	for key in pairs(value) do
		local keyType = typeof(key)
		if keyType == "number" then
			numericKeys += 1
		elseif keyType == "string" then
			stringKeys += 1
		else
			badKey = true
			break
		end
	end
	if badKey or (numericKeys > 0 and stringKeys > 0) then
		-- смешанная таблица: именно она даёт «Cannot store Dictionary»
		return nil
	end

	if stringKeys > 0 then
		local copy = {}
		for key, inner in pairs(value) do
			local cleaned = toStorableValue(inner, depth + 1)
			if cleaned ~= nil then
				copy[key] = cleaned
			end
		end
		return copy
	end

	-- массив должен быть сплошным 1..N, без дыр
	local contiguous = 0
	for _ in ipairs(value) do
		contiguous += 1
	end
	if contiguous ~= numericKeys then
		return nil
	end
	local array = {}
	for index = 1, contiguous do
		local cleaned = toStorableValue(value[index], depth + 1)
		if cleaned == nil then
			return nil
		end
		array[index] = cleaned
	end
	return array
end

-- Последний рубеж перед SetAsync: наверху всегда таблица-словарь.
local function sanitizeForSave(payload)
	local cleaned = toStorableValue(payload, 0)
	if typeof(cleaned) ~= "table" then
		return {}
	end
	return cleaned
end

-- [BATCH46/47] слоты с мутированными скинами → ЧИСТЫЙ массив 1..N.
-- Внутри только примитивы: цвет мутации хранится строкой "#RRGGBB".
local function pendingSlotsForSave(profile)
	local list = {}
	local held = profile.PendingSlots
	if typeof(held) ~= "table" then
		return list
	end
	for slotIndex = 1, Rules.MaxSlots do
		local item = held[slotIndex]
		if typeof(item) == "table" and typeof(item.Uid) == "string" and item.Uid ~= "" then
			local mutationId = tostring(item.MutationId or "None")
			local colorHex = nil
			if isColorLike(item.MutationColor) then
				colorHex = colorToHex(item.MutationColor)
			elseif typeof(item.MutationColor) == "string" then
				colorHex = item.MutationColor
			else
				local mutation = Config.GetById(mutationId)
				if mutation and isColorLike(mutation.Color) then
					colorHex = colorToHex(mutation.Color)
				end
			end

			local color2Hex = nil
			if isColorLike(item.MutationColor2) then
				color2Hex = colorToHex(item.MutationColor2)
			elseif typeof(item.MutationColor2) == "string" then
				color2Hex = item.MutationColor2
			else
				local mutation = Config.GetById(mutationId)
				if mutation and isColorLike(mutation.Color2) then
					color2Hex = colorToHex(mutation.Color2)
				end
			end

			local wearColor = item.WearColor
			local wearTriplet = nil
			if typeof(wearColor) == "table" and #wearColor >= 3 then
				wearTriplet = {
					tonumber(wearColor[1]) or 1,
					tonumber(wearColor[2]) or 1,
					tonumber(wearColor[3]) or 1,
				}
			end

			list[#list + 1] = {
				Slot = slotIndex,
				Uid = tostring(item.Uid),
				Name = tostring(item.Name or ""),
				Rarity = tostring(item.Rarity or ""),
				Price = math.max(1, math.floor(tonumber(item.Price) or 1)),
				BasePrice = math.max(1, math.floor(tonumber(item.BasePrice) or tonumber(item.Price) or 1)),
				WearId = typeof(item.WearId) == "string" and item.WearId or nil,
				WearShort = typeof(item.WearShort) == "string" and item.WearShort or nil,
				WearName = typeof(item.WearName) == "string" and item.WearName or nil,
				WearMultiplier = tonumber(item.WearMultiplier) or 1,
				WearColor = wearTriplet,
				MutationId = mutationId,
				MutationName = tostring(item.MutationName or "Без мутации"),
				MutationMultiplier = tonumber(item.MutationMultiplier) or 1,
				MutationColor = colorHex,
				MutationColor2 = color2Hex,
				MutationHistory = (function()
					local _, hist = itemHistoryForUid(profile, tostring(item.Uid), item)
					return #hist > 0 and hist or nil
				end)(),
			}
		end
	end
	return list
end

local function itemHistoryForSave(profile)
	local out = {}
	if typeof(profile) ~= "table" or typeof(profile.ItemHistory) ~= "table" then
		return out
	end
	local count = 0
	-- сначала гарантированно сохраняем историю всех предметов, лежащих в PendingSlots
	local held = profile.PendingSlots
	if typeof(held) == "table" then
		for slotIndex = 1, Rules.MaxSlots do
			local item = held[slotIndex]
			if typeof(item) == "table" and typeof(item.Uid) == "string" and item.Uid ~= "" then
				local _, list = itemHistoryForUid(profile, item.Uid, item)
				if #list > 0 and not out[item.Uid] then
					out[item.Uid] = list
					count += 1
				end
			end
		end
	end
	for rawUid, rawList in pairs(profile.ItemHistory) do
		if count >= MAX_SAVED_ITEM_HISTORY then
			break
		end
		if typeof(rawUid) == "string" and rawUid ~= "" and not out[rawUid] then
			local list = normalizeHistoryList(rawList)
			if #list > 0 then
				out[rawUid] = list
				count += 1
			end
		end
	end
	return out
end

-- Профиль целиком → безопасная для DataStore таблица
local function toSaveProfile(profile)
	if typeof(profile) ~= "table" then
		return sanitizeForSave(makeEmptyProfile())
	end
	local payload = {
		Version = 2,
		LastMutationId = tostring(profile.LastMutationId or ""),
		Rolls = math.clamp(math.floor(tonumber(profile.Rolls) or 0), 0, 1e9),
		Success = math.clamp(math.floor(tonumber(profile.Success) or 0), 0, 1e9),
		PendingSlots = pendingSlotsForSave(profile),
		ItemHistory = itemHistoryForSave(profile),
	}
	local cleaned = sanitizeForSave(payload)
	if typeof(cleaned.PendingSlots) ~= "table" then
		cleaned.PendingSlots = {}
	end
	if typeof(cleaned.ItemHistory) ~= "table" then
		cleaned.ItemHistory = {}
	end
	return cleaned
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
	-- [BATCH56] история выпавших мутаций по Uid скина
	profile.ItemHistory = {}
	if typeof(raw.ItemHistory) == "table" then
		local histCount = 0
		for rawUid, rawList in pairs(raw.ItemHistory) do
			if histCount >= MAX_SAVED_ITEM_HISTORY then
				break
			end
			if typeof(rawUid) == "string" and rawUid ~= "" then
				local cleanedList = normalizeHistoryList(rawList)
				if #cleanedList > 0 then
					profile.ItemHistory[rawUid] = cleanedList
					histCount += 1
				end
			end
		end
	end

	-- [BATCH46/47] задержанные в слотах скины: только валидные записи.
	-- Читаем ЛЮБОЙ формат: новый массив {Slot=..., Uid=...} и старый
	-- «словарь по номеру слота». Цвет из "#RRGGBB" снова становится Color3.
	profile.PendingSlots = {}
	local taken = {}
	local seen = {}

	local function placeEntry(rawEntry, wantedSlot)
		if typeof(rawEntry) ~= "table" or seen[rawEntry] then
			return
		end
		seen[rawEntry] = true
		local uid = rawEntry.Uid
		if typeof(uid) ~= "string" or uid == "" then
			return
		end

		local mutationId = tostring(rawEntry.MutationId or "None")
		local mutation = Config.GetById(mutationId)
		local entry = {
			Uid = uid,
			Name = tostring(rawEntry.Name or ""),
			Rarity = tostring(rawEntry.Rarity or ""),
			Price = math.max(1, math.floor(tonumber(rawEntry.Price) or 1)),
			BasePrice = math.max(1, math.floor(tonumber(rawEntry.BasePrice) or tonumber(rawEntry.Price) or 1)),
			WearId = typeof(rawEntry.WearId) == "string" and rawEntry.WearId or nil,
			WearShort = typeof(rawEntry.WearShort) == "string" and rawEntry.WearShort or nil,
			WearName = typeof(rawEntry.WearName) == "string" and rawEntry.WearName or nil,
			WearMultiplier = tonumber(rawEntry.WearMultiplier) or 1,
			MutationId = mutationId,
			MutationName = tostring(rawEntry.MutationName or (mutation and mutation.Name) or "Мутация"),
			MutationMultiplier = tonumber(rawEntry.MutationMultiplier) or 1,
			MutationHistory = normalizeHistoryList(rawEntry.MutationHistory),
			MachineMutation = true,
		}

		-- цвет: "#RRGGBB" (новый формат), {r,g,b} или Color3 (старый)
		local color = hexToColor(rawEntry.MutationColor)
			or tripletToColor(rawEntry.MutationColor)
			or (isColorLike(rawEntry.MutationColor) and rawEntry.MutationColor or nil)
			or hexToColor(rawEntry.Color)
			or (mutation and isColorLike(mutation.Color) and mutation.Color or nil)
			or Color3.fromRGB(63, 191, 118)
		entry.MutationColor = color
		entry.MutationColor2 = hexToColor(rawEntry.MutationColor2)
			or (isColorLike(rawEntry.MutationColor2) and rawEntry.MutationColor2 or nil)
			or (mutation and isColorLike(mutation.Color2) and mutation.Color2 or nil)

		local wearColor = rawEntry.WearColor
		if typeof(wearColor) == "table" and #wearColor >= 3 then
			entry.WearColor = { tonumber(wearColor[1]) or 1, tonumber(wearColor[2]) or 1, tonumber(wearColor[3]) or 1 }
		elseif isColorLike(wearColor) then
			entry.WearColor = { wearColor.R, wearColor.G, wearColor.B }
		end

		-- номер слота: из записи, иначе — первый свободный
		local slotIndex = math.floor(tonumber(wantedSlot) or 0)
		if slotIndex < 1 or slotIndex > Rules.MaxSlots or taken[slotIndex] then
			slotIndex = nil
			for candidate = 1, Rules.MaxSlots do
				if not taken[candidate] then
					slotIndex = candidate
					break
				end
			end
		end
		if not slotIndex then
			return
		end
		taken[slotIndex] = true
		profile.PendingSlots[slotIndex] = entry
	end

	local rawSlots = raw.PendingSlots
	if typeof(rawSlots) == "table" then
		-- новый формат: сплошной массив записей
		for index, rawEntry in ipairs(rawSlots) do
			if typeof(rawEntry) == "table" then
				placeEntry(rawEntry, rawEntry.Slot or index)
			end
		end
		-- старый формат: [номер слота] = запись (числовой или строковый ключ)
		for key, rawEntry in pairs(rawSlots) do
			local numericKey = tonumber(key)
			if numericKey and typeof(rawEntry) == "table" then
				placeEntry(rawEntry, numericKey)
			end
		end
	end
	return profile
end

-- [BATCH46] сколько слотов занято «ожидающими» мутированными скинами
local function heldSlotCount(session)
	local count = 0
	for index = 1, Rules.MaxSlots do
		if session.Data.PendingSlots and session.Data.PendingSlots[index] then
			count += 1
		end
	end
	return count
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
	-- [BATCH47] в DataStore уходит только очищенная копия профиля:
	-- PendingSlots → массив 1..N, Color3 → "#RRGGBB", без Instance/функций
	local payload = toSaveProfile(session.Data)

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
			local reason = tostring(lastError)
			if string.find(reason, "104", 1, true) or string.find(reason, "CantStoreValue", 1, true) then
				-- данные уже очищаются в toSaveProfile: сюда попадать не должны
				reason = reason .. " → в профиле остались данные, которые DataStore не принимает"
			end
			warn("[MutationMachine] Сохранение не удалось: " .. reason)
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

-- [BATCH50] цвет текущей мутации скина (Color3) — для бейджа в окне выбора
local function itemMutationColor(item)
	if typeof(item) ~= "table" then
		return nil
	end
	if isColorLike(item.MutationColor) then
		return item.MutationColor
	end
	local fromHex = hexToColor(item.MutationColor)
	if fromHex then
		return fromHex
	end
	local mutation = Config.GetById(tostring(item.MutationId or "None"))
	if mutation and isColorLike(mutation.Color) then
		return mutation.Color
	end
	return nil
end

-- ── ПРОВЕРКА СКИНА ДЛЯ СЛОТОВ ────────────────────────────────────────────
-- [BATCH50] Скины с мутацией самой машины можно положить и мутировать
-- повторно — новая мутация заменит прежнюю.
-- [BATCH52] Чужие / кейсовые мутации (например «Святая» / Holy, Тёмная / Dark,
-- Светлая / Light, Импульсивная / Impulsive, Радужная / Rainbow, Неопознанная /
-- Unknown и любые иные id не из Config.Mutations) отклоняются на сервере
-- (ForeignMutation) и скрываются из списка окна выбора.
-- Причины отказа:
--   • скина нет в инвентаре (ItemMissing);
--   • на скине чужая/кейсовая мутация не из Config.Mutations (ForeignMutation);
--   • этот же uid уже занят в машине: в другом слоте (Duplicate) или ждёт
--     забора после мутации (ItemInMachine) — проверяется в startRoll.
local function itemBlockReason(item)
	if typeof(item) ~= "table" then
		return "ItemMissing"
	end
	if not Config.IsItemAllowedInMachine(item) then
		return "ForeignMutation"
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
			Multiplier = mutationMultiplier(mutation),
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
	local session = getSession(player)
	local inventory = bridgeCall("GetInventory", player)
	local list = {}
	local hiddenForeign = 0
	if typeof(inventory) ~= "table" then
		return list, hiddenForeign
	end
	for _, item in ipairs(inventory) do
		-- [BATCH52] в список попадают только скины без мутации либо с мутацией
		-- самой Мутационной машины (Config.Mutations). Скины с кейсовыми
		-- мутациями (например «Святая» / Holy) скрываются и считаются отдельно.
		if typeof(item) == "table" and item.Uid then
			local reason = itemBlockReason(item)
			if reason == "ForeignMutation" then
				hiddenForeign += 1
			elseif reason == nil then
				local kind = Config.ClassifyItemMutation(item)
				local mutationId = tostring(item.MutationId or "None")
				local mutated = kind == "machine" or isItemMutated(item)
				local mutation = Config.GetById(mutationId)
				list[#list + 1] = {
					Uid = tostring(item.Uid),
					Name = tostring(item.Name or "Скин"),
					Rarity = tostring(item.Rarity or ""),
					Price = math.max(0, math.floor(tonumber(item.Price) or 0)),
					WearShort = tostring(item.WearShort or "FT"),
					WearColor = item.WearColor,
					Available = true, -- список уже отфильтрован (только доступные)
					-- [BATCH50] текущая мутация скина: бейдж и цвет в окне выбора
					Mutated = mutated,
					MutationKind = kind, -- [BATCH52] "none" или "machine"
					MutationId = mutated and mutationId or "None",
					MutationName = mutated
						and tostring(item.MutationName or (mutation and mutation.Name) or "Мутация")
						or nil,
					MutationMultiplier = mutated and (tonumber(item.MutationMultiplier) or 1) or 1,
					MutationColor = mutated and itemMutationColor(item) or nil,
					MutationHistory = (function()
						local _, hist = itemHistoryForUid(session.Data, tostring(item.Uid), item)
						return hist
					end)(),
				}
			end
		end
	end
	table.sort(list, function(a, b)
		return a.Price > b.Price
	end)
	return list, hiddenForeign
end

-- [BATCH46] снимок слотов, в которых лежат уже мутированные скины
local function pendingSlotsSnapshot(session)
	local list = {}
	local held = session.Data.PendingSlots or {}
	for slotIndex = 1, Rules.MaxSlots do
		local item = held[slotIndex]
		if typeof(item) == "table" then
			list[#list + 1] = {
				Slot = slotIndex,
				Uid = tostring(item.Uid or ""),
				Name = tostring(item.Name or ""),
				Rarity = tostring(item.Rarity or ""),
				Price = math.max(1, math.floor(tonumber(item.Price) or 1)),
				BasePrice = math.max(1, math.floor(tonumber(item.BasePrice) or tonumber(item.Price) or 1)),
				MutationId = tostring(item.MutationId or "None"),
				MutationName = tostring(item.MutationName or "Мутация"),
				MutationMultiplier = tonumber(item.MutationMultiplier) or 1,
				MutationColor = item.MutationColor,
				MutationHistory = (function()
					local _, hist = itemHistoryForUid(session.Data, tostring(item.Uid or ""), item)
					return hist
				end)(),
				Icon = item.Icon,
				MachineMutation = true,
			}
		end
	end
	return list
end

local function buildState(player)
	local session = getSession(player)
	local rebirths = getRebirths(player)
	local lastId = session.Data.LastMutationId
	local money = getMoneyValue(player)
	local invList, hiddenForeign = publicInventory(player)
	return {
		Loaded = session.Loaded and isInventoryReady(player),
		Money = money and math.max(0, math.floor(money.Value)) or 0,
		Rebirths = rebirths,
		Unlocked = Config.GetUnlocked(rebirths),
		Mutations = publicMutationSnapshot(),
		Inventory = invList,
		HiddenForeignCount = hiddenForeign, -- [BATCH52] сколько скинов скрыто из-за кейсовой мутации
		LastMutationId = lastId,
		Rolls = session.Data.Rolls,
		Success = session.Data.Success,
		-- [AUTOROLL] прогресс активного ролла: окно можно закрыть и открыть снова.
		-- [BATCH45] Цель автостопа может быть nil (крутим «за любую мутацию»),
		-- поэтому все поля мутации читаются через защиту — иначе Get падал бы
		-- на активном автопрокруте без цели.
		Roll = session.Autoroll and (function()
			local activeRoll = session.Autoroll
			local targetMutation = activeRoll.Mutation
			return {
				Active = true,
				EndsAt = activeRoll.EndsAt,
				Duration = activeRoll.Duration,
				IsAuto = activeRoll.IsAuto == true,
				MutationId = targetMutation and targetMutation.Id or nil,
				MutationName = targetMutation and targetMutation.Name or nil,
				Color = targetMutation and targetMutation.Color or nil,
				Fee = activeRoll.Fee,
				Uids = activeRoll.Uids,
			}
		end)() or nil,
		-- [BATCH45] состояние автопрокрута: окно закрыли/открыли — тумблер не врёт
		AutoSpin = {
			Enabled = session.AutoSpin and session.AutoSpin.Enabled == true,
			Target = session.AutoSpin and session.AutoSpin.Target or nil,
			Uids = session.AutoSpin and session.AutoSpin.Uids or {},
		},
		-- [BATCH46] скины с мутацией, которые лежат в слотах и ждут забора
		PendingSlots = pendingSlotsSnapshot(session),
		HeldCount = heldSlotCount(session),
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
			AutoSpinDelay = Rules.AutoSpinDelay,
			HoldMutatedSlots = Rules.HoldMutatedSlots ~= false,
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
	-- [BATCH46]
	ItemInMachine = "Этот скин уже лежит в машине с мутацией — сначала забери его.",
	NoPending = "В этом слоте нет мутированного скина.",
	-- [BATCH52]
	ForeignMutation = "Скин с чужой (кейсовой) мутацией нельзя положить в Мутационную машину.",
	-- [BATCH56]
	NoMutationsLeft = "Для скинов в слотах уже выпадали все открытые мутации — текущая мутация сохранена.",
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

-- [BATCH56] Проверяет, осталась ли для конкретного экземпляра скина хотя бы одна
-- открытая по перерождениям мутация, которой нет в его excludedSet.
local function hasRemainingMutationsForItem(player, session, item)
	local rebirths = getRebirths(player)
	local excluded = itemHistoryForUid(session and session.Data, typeof(item) == "table" and tostring(item.Uid or "") or "", item)
	for _, mutation in ipairs(Config.Mutations) do
		if Config.IsUnlocked(mutation, rebirths) and not excluded[mutation.Id] then
			local chance = tonumber(mutation.Chance) or 0
			if chance > 0 then
				return true, excluded
			end
		end
	end
	return false, excluded
end

-- [BATCH56] Взвешенный бросок по открытым по перерождениям мутациям
-- С ИСКЛЮЧЕНИЕМ мутаций, которые уже стоят или выпадали этому конкретному скину.
-- Второй возврат exhausted = true, если невыпавших открытых мутаций не осталось.
local function rollMutationForPlayer(player, excludedSet)
	local rebirths = getRebirths(player)
	local mutationChanceMultiplier = CashUpgradeService.GetUpgradeModifiers(player).MutationChanceMultiplier
	local candidates = {}
	local total = 0
	for _, mutation in ipairs(Config.Mutations) do
		if Config.IsUnlocked(mutation, rebirths) and not (excludedSet and excludedSet[mutation.Id]) then
			local chance = tonumber(mutation.Chance) or 0
			if chance > 0 then
				local weight = (1 / chance) * math.clamp(tonumber(mutationChanceMultiplier) or 1, 1, 1.5)
				candidates[#candidates + 1] = { Mutation = mutation, Weight = weight }
				total += weight
			end
		end
	end
	if #candidates == 0 or total <= 0 then
		return nil, true
	end
	local point = RNG:NextNumber()
	if point >= total then
		return nil, false -- «Без мутации»
	end
	for _, entry in ipairs(candidates) do
		point -= entry.Weight
		if point <= 0 then
			return entry.Mutation, false
		end
	end
	return candidates[#candidates].Mutation, false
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
	local targetId = (auto and auto.Enabled) and auto.Target or nil
	-- [BATCH54] Режим автопрокрута С конкретной целью:
	-- промежуточные мутации (≠ targetId) НЕ замораживают слот и НЕ останавливают
	-- автопрокрут — фиксируется только слот, где выпала именно целевая мутация.
	local autoWithTarget = (auto and auto.Enabled and targetId ~= nil)

	-- ══════════════════════════════════════════════════════════════════════
	--  [BATCH43/44] Исход считается ОТДЕЛЬНО для каждого слота, причём
	--  цель автостопа НЕ ограничивает выпадение: подходит любая открытая
	--  по перерождениям мутация по своему шансу, иначе — «Без мутации».
	-- ══════════════════════════════════════════════════════════════════════
	local rolledItems = {}
	local slotResults = {}
	local successCount = 0
	local exhaustedCount = 0
	local firstMutation = nil

	for index, item in ipairs(active.Taken) do
		local copy = table.clone(item)
		local uid = tostring(copy.Uid or item.Uid or "")
		local previousMutationId = tostring(copy.MutationId or "None")
		local previousMutationName = tostring(copy.MutationName or "")
		local previousMultiplier = math.max(1, tonumber(copy.MutationMultiplier) or 1)

		-- [BATCH56] персональный пул для этого конкретного экземпляра скина (Uid):
		-- исключаем текущую и все ранее выпадавшие именно этому скину мутации
		local excludedSet = itemHistoryForUid(session.Data, uid, copy)
		local dropped, exhausted = rollMutationForPlayer(player, excludedSet)
		if exhausted then
			exhaustedCount += 1
		end

		local updatedHistory
		if dropped then
			successCount += 1
			firstMutation = firstMutation or dropped
			-- [BATCH50/56] базовая цена берётся из BasePrice, иначе «размутировываем»
			-- текущую цену по прошлому множителю, затем применяем новую шкалу ×2..×7
			local basePrice = tonumber(copy.BasePrice)
			if not basePrice or basePrice < 1 then
				local currentPrice = math.max(1, math.floor(tonumber(copy.Price) or 1))
				basePrice = math.max(1, math.floor(currentPrice / previousMultiplier + 0.5))
			else
				basePrice = math.floor(basePrice)
			end
			local wearMultiplier = tonumber(copy.WearMultiplier) or 1
			local multiplier = mutationMultiplier(dropped)
			copy.BasePrice = basePrice
			copy.MutationId = dropped.Id
			copy.MutationName = dropped.Name
			copy.MutationMultiplier = multiplier
			copy.MutationColor = dropped.Color
			copy.MutationColor2 = dropped.Color2
			copy.MutationChanceText = dropped.ChanceText
			copy.Price = math.max(1, math.floor(basePrice * wearMultiplier * multiplier + 0.5))
			copy.MachineMutation = true
			updatedHistory = recordItemMutationHistory(session, copy, previousMutationId, dropped.Id)
		else
			updatedHistory = recordItemMutationHistory(session, copy, previousMutationId)
			if typeof(active.Taken[index]) == "table" and #updatedHistory > 0 then
				active.Taken[index].MutationHistory = table.clone(updatedHistory)
			end
		end

		rolledItems[index] = copy
		slotResults[index] = {
			Slot = index,
			Uid = uid,
			Name = tostring(item.Name or ""),
			Success = dropped ~= nil,
			Exhausted = exhausted == true,
			MutationId = dropped and dropped.Id or "None",
			MutationName = dropped and dropped.Name or "Без мутации",
			Multiplier = dropped and mutationMultiplier(dropped) or 1,
			Color = dropped and dropped.Color or nil,
			Color2 = dropped and dropped.Color2 or nil,
			Price = copy.Price,
			BasePrice = copy.BasePrice,
			MutationHistory = table.clone(updatedHistory),
		}
		-- [BATCH50/56] новая мутация не выпала (обычный промах или пул исчерпан),
		-- но у скина уже была своя — прежняя мутация сохраняется
		if not dropped and previousMutationId ~= "None" and previousMultiplier > 1.0001 then
			local kept = slotResults[index]
			kept.KeptMutation = true
			kept.KeptMutationName = previousMutationName ~= "" and previousMutationName
				or (Config.GetById(previousMutationId) and Config.GetById(previousMutationId).Name)
				or "прежняя мутация"
			kept.KeptMutationColor = itemMutationColor(copy) or nil
		end
	end

	local success = successCount > 0

	-- ══════════════════════════════════════════════════════════════════════
	--  [BATCH46] ГЛАВНОЕ ПРАВИЛО СЛОТОВ:
	--  скин, который получил мутацию, НЕ улетает в инвентарь — он остаётся
	--  в своём слоте машины и ждёт, пока игрок сам его заберёт (PickupRemote).
	--  Пока он там лежит, он не участвует в новых прокрутах и не списывает
	--  деньги за повторную мутацию. Обычные скины (без мутации) возвращаются
	--  в инвентарь как раньше — их автопрокрут может крутить дальше.
	-- ══════════════════════════════════════════════════════════════════════
	session.Data.PendingSlots = session.Data.PendingSlots or {}
	local takenHeldSlots = {}
	for slotIndex = 1, Rules.MaxSlots do
		if session.Data.PendingSlots[slotIndex] then
			takenHeldSlots[slotIndex] = true
		end
	end
	local function freeHeldSlot(preferredSlot)
		if type(preferredSlot) == "number"
			and preferredSlot >= 1
			and preferredSlot <= Rules.MaxSlots
			and not takenHeldSlots[preferredSlot]
		then
			takenHeldSlots[preferredSlot] = true
			return preferredSlot
		end
		for slotIndex = 1, Rules.MaxSlots do
			if not takenHeldSlots[slotIndex] then
				takenHeldSlots[slotIndex] = true
				return slotIndex
			end
		end
		return nil
	end

	local holdMutated = Rules.HoldMutatedSlots ~= false
	-- [BATCH54] Замораживаем слот в PendingSlots:
	--   • автопрокрут С целью (targetId ~= nil) → ТОЛЬКО если выпала именно targetId;
	--     промежуточная мутация возвращается в инвентарь и продолжает крутиться дальше;
	--   • автопрокрут БЕЗ цели («любая мутация») или ручной прокрут → любая выпавшая мутация.
	local function shouldHoldSlot(slotResult)
		if not (slotResult and slotResult.Success and holdMutated) then
			return false
		end
		if autoWithTarget then
			return slotResult.MutationId == targetId
		end
		return true
	end

	local takenSources = active.TakenSources or {}
	for index, item in ipairs(rolledItems) do
		local slotResult = slotResults[index]
		if shouldHoldSlot(slotResult) then
			local preferred = type(takenSources[index]) == "number" and takenSources[index] or index
			local heldSlot = freeHeldSlot(preferred)
			if heldSlot then
				-- скин остаётся В МАШИНЕ: в инвентарь не отдаём
				session.Data.PendingSlots[heldSlot] = table.clone(item)
				slotResult.Held = true
				slotResult.HeldSlot = heldSlot
			else
				-- все слоты уже заняты ожидающими — отдаём в инвентарь
				bridgeCall("AddItem", player, item)
			end
		elseif slotResult and slotResult.Success then
			-- промежуточная мутация при заданной цели автостопа (или HoldMutatedSlots=false):
			-- возвращаем обновлённый скин в инвентарь — слот продолжает крутиться в автопрокруте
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

	local allExhausted = (#slotResults > 0 and exhaustedCount >= #slotResults)
	local result = {
		Success = success,
		Finished = true,
		AllExhausted = allExhausted,
		MutationId = firstMutation and firstMutation.Id or "None",
		MutationName = firstMutation and firstMutation.Name or "Без мутации",
		Multiplier = firstMutation and mutationMultiplier(firstMutation) or 1,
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
		-- [BATCH46] клиент по этим данным кладёт мутировавший скин в слот
		HeldCount = heldSlotCount(session),
		PendingSlots = pendingSlotsSnapshot(session),
		Message = success and ""
			or (allExhausted
				and "Новых мутаций не осталось: все открытые мутации уже выпадали этим скинам, текущая мутация сохранена."
				or "Без мутации: скины возвращены, списана стоимость прокрута."),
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
				Slot = hitSlot.HeldSlot or hitSlot.Slot,
			})
		else
			-- цель ещё не поймана: продолжаем цикл (списание и проверки — в tryAutoRoll).
			-- [BATCH54] Промежуточные мутации при заданной цели НЕ уходили в PendingSlots,
			-- поэтому их uid остаются в slotUids и спокойно крутятся в следующем цикле.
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

	-- [BATCH46/54] Скины, ожидающие забора в PendingSlots:
	--   • Ручной запуск (not isAuto): игрок может как забрать скин кнопкой «ЗАБРАТЬ»,
	--     так и продолжить мутировать его дальше вручную (PendingSlots не блокирует запуск).
	--   • Автопрокрут (isAuto):
	--       - без цели (mutationId == nil, «любая мутация»): PendingSlots зафиксированы и
	--         ждут ручного забора (ItemInMachine);
	--       - с целью (mutationId ~= nil): если в PendingSlots уже лежит целевая мутация
	--         (== mutationId), автопрокрут её не перезаписывает (ItemInMachine); промежуточную
	--         мутацию (≠ mutationId) автопрокрут может подхватить и крутить до цели.
	local heldNow = session.Data.PendingSlots or {}
	local heldByUid = {}
	for slotIndex = 1, Rules.MaxSlots do
		local heldItem = heldNow[slotIndex]
		if typeof(heldItem) == "table" then
			heldByUid[tostring(heldItem.Uid or "")] = { Slot = slotIndex, Item = heldItem }
		end
	end
	local usedHeldCount = 0
	for _, uid in ipairs(ordered) do
		local heldEntry = heldByUid[uid]
		if heldEntry then
			if isAuto then
				local heldMutId = tostring(heldEntry.Item.MutationId or "None")
				if mutationId == nil or heldMutId == mutationId then
					return reject("ItemInMachine")
				end
			end
			usedHeldCount += 1
		end
	end
	local remainingHeldCount = math.max(0, heldSlotCount(session) - usedHeldCount)
	if #ordered + remainingHeldCount > Rules.MaxSlots then
		return reject("BadSlots")
	end

	-- [BATCH50/54] скины должны существовать в инвентаре или в PendingSlots машины;
	-- наличие мутации машины прокрут НЕ блокирует — повторная мутация заменит прежнюю
	local inventory = bridgeCall("GetInventory", player)
	if typeof(inventory) ~= "table" then
		return reject("NotLoaded")
	end
	local found = {}
	local totalValue = 0
	for _, uid in ipairs(ordered) do
		local match = nil
		local heldEntry = heldByUid[uid]
		if heldEntry then
			match = heldEntry.Item
		else
			for _, item in ipairs(inventory) do
				if typeof(item) == "table" and item.Uid == uid then
					match = item
					break
				end
			end
		end
		if not match then
			return reject("ItemMissing")
		end
		-- тот же фильтр, что и для списка: скин должен существовать и не иметь чужой мутации
		local blockReason = itemBlockReason(match)
		if blockReason then
			return reject(blockReason)
		end
		found[uid] = match
		totalValue += math.max(0, math.floor(tonumber(match.Price) or 0))
	end

	-- [BATCH56] Крайний случай: если ни у одного из выбранных скинов больше не осталось
	-- невыпавших открытых мутаций, не сжигаем деньги впустую — сохраняем текущую мутацию
	-- и возвращаем понятный отказ NoMutationsLeft.
	local anyHasRemaining = false
	for _, uid in ipairs(ordered) do
		local hasLeft = hasRemainingMutationsForItem(player, session, found[uid])
		if hasLeft then
			anyHasRemaining = true
			break
		end
	end
	if not anyHasRemaining then
		return reject("NoMutationsLeft")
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

	-- забираем скины: из PendingSlots (если мутант в слоте) или из инвентаря через мост
	local taken = {}
	local takenSources = {}
	local takeFailed = false
	for _, uid in ipairs(ordered) do
		local heldEntry = heldByUid[uid]
		if heldEntry then
			local slotIndex = heldEntry.Slot
			local currentHeld = session.Data.PendingSlots and session.Data.PendingSlots[slotIndex]
			if typeof(currentHeld) == "table" and tostring(currentHeld.Uid or "") == uid then
				session.Data.PendingSlots[slotIndex] = nil
				taken[#taken + 1] = table.clone(currentHeld)
				takenSources[#takenSources + 1] = slotIndex
			else
				takeFailed = true
				break
			end
		else
			local removed = bridgeCall("RemoveItemByUid", player, uid)
			if typeof(removed) ~= "table" then
				takeFailed = true
				break
			end
			taken[#taken + 1] = removed
			takenSources[#takenSources + 1] = "inventory"
		end
	end

	if takeFailed then
		session.Data.PendingSlots = session.Data.PendingSlots or {}
		for i, item in ipairs(taken) do
			local src = takenSources[i]
			if type(src) == "number" then
				session.Data.PendingSlots[src] = item
			else
				bridgeCall("AddItem", player, item)
			end
		end
		session.Rolling = false
		return reject("Aborted")
	end
	if usedHeldCount > 0 then
		markDirty(player)
	end

	-- списываем стоимость прокрута (1% от скинов со скидкой за тир)
	money.Value = math.max(0, money.Value - fee)

	-- [AUTOROLL] Вместо рулетки — серверный таймер: клиент получает только
	-- «старт» и момент окончания, исход считается в finishAutoroll.
	local fastPersonal = (player:GetAttribute("HasTurboSpin") == true)
		or ((tonumber(player:GetAttribute("ShopFastSpinEndAt")) or 0) > os.time())
	local speedDiv = fastPersonal and 2.5 or 1
	local duration = math.max(1, (tonumber(Rules.AutorollSeconds) or 6) / speedDiv)
	session.AutorollToken = (session.AutorollToken or 0) + 1
	session.Autoroll = {
		Token = session.AutorollToken,
		Mutation = mutation,      -- цель автостопа (может быть nil)
		IsAuto = isAuto == true,
		Fee = fee,
		Uids = ordered,
		Taken = taken,
		TakenSources = takenSources,
		Duration = duration,
		EndsAt = workspace:GetServerTimeNow() + duration,
	}

	task.delay(duration, finishAutoroll, player, session.Autoroll.Token)

	return {
		Success = true,
		Started = true, -- ролл запущен, результат придёт событием "Result"
		MutationId = mutation and mutation.Id or nil,   -- цель автостопа
		MutationName = mutation and mutation.Name or nil,
		Multiplier = mutation and mutationMultiplier(mutation) or nil,
		Color = mutation and mutation.Color or nil,
		Fee = fee,
		Money = money.Value,
		EndsAt = session.Autoroll.EndsAt,
		Duration = duration,
		Uids = ordered,
		IsAuto = isAuto == true,
		HeldCount = heldSlotCount(session),
		PendingSlots = pendingSlotsSnapshot(session),
		Message = "",
	}
end

RollRemote.OnServerInvoke = function(player, mutationId, uids)
	return startRoll(player, mutationId, uids, false)
end

-- ══════════════════════════════════════════════════════════════════════════
--  [BATCH46] РУЧНОЙ ЗАБОР ИЗ СЛОТА
--  Мутированный скин лежит в своём слоте и не участвует в прокрутах.
--  В инвентарь он попадает ТОЛЬКО здесь — когда игрок сам нажал «Забрать».
-- ══════════════════════════════════════════════════════════════════════════
local PickupRemote = ensureRemote("RemoteFunction", "MutationMachine_Pickup")

PickupRemote.OnServerInvoke = function(player, slotIndex)
	if typeof(slotIndex) ~= "number" then
		return reject("BadSlots")
	end
	slotIndex = math.floor(slotIndex)
	if slotIndex < 1 or slotIndex > Rules.MaxSlots then
		return reject("BadSlots")
	end

	local session = getSession(player)
	if not session.Loaded or not isInventoryReady(player) then
		return reject("NotLoaded")
	end
	if session.Rolling then
		return reject("Busy")
	end

	local pending = session.Data.PendingSlots or {}
	local item = pending[slotIndex]
	if typeof(item) ~= "table" then
		return reject("NoPending")
	end

	local added = bridgeCall("AddItem", player, table.clone(item))
	if added == false then
		return reject("NotLoaded")
	end

	pending[slotIndex] = nil
	markDirty(player)

	-- слот освободился: если автопрокрут был включён — продолжаем остальные слоты
	if session.AutoSpin and session.AutoSpin.Enabled then
		task.delay(math.max(0.2, tonumber(Rules.AutoSpinDelay) or 0.9), function()
			tryAutoRoll(player)
		end)
	end

	return {
		Success = true,
		Slot = slotIndex,
		Uid = tostring(item.Uid or ""),
		Name = tostring(item.Name or ""),
		MutationId = tostring(item.MutationId or "None"),
		MutationName = tostring(item.MutationName or ""),
		Price = math.max(1, math.floor(tonumber(item.Price) or 1)),
		HeldCount = heldSlotCount(session),
		PendingSlots = pendingSlotsSnapshot(session),
		Message = "",
	}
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

	-- [BATCH50/52/54] в автопрокрут берём доступные скины из auto.Uids:
	--   • из инвентаря: чистые скины и скины с мутацией машины (чужие/кейсовые отсекаются);
	--   • из PendingSlots: ТОЛЬКО если задана цель auto.Target ~= nil и мутация этого
	--     скина НЕ равна цели (промежуточные мутации не замораживают автопрокрут).
	--     При auto.Target == nil («любая мутация») PendingSlots ждут ручного забора.
	local targetId = auto.Target
	local heldNow = session.Data.PendingSlots or {}
	local heldByUid = {}
	for slotIndex = 1, Rules.MaxSlots do
		local heldItem = heldNow[slotIndex]
		if typeof(heldItem) == "table" then
			heldByUid[tostring(heldItem.Uid or "")] = heldItem
		end
	end

	local eligible = {}
	local totalValue = 0
	local exhaustedSkipped = 0
	for _, uid in ipairs(auto.Uids) do
		local picked = nil
		for _, item in ipairs(inventory) do
			if typeof(item) == "table" and item.Uid == uid and isItemAvailable(item) then
				picked = item
				break
			end
		end
		if not picked and targetId ~= nil then
			local heldItem = heldByUid[tostring(uid)]
			if typeof(heldItem) == "table"
				and tostring(heldItem.MutationId or "None") ~= tostring(targetId)
				and isItemAvailable(heldItem)
			then
				picked = heldItem
			end
		end
		if picked then
			local hasLeft, excludedSet = hasRemainingMutationsForItem(player, session, picked)
			local targetAlreadyHad = (targetId ~= nil and excludedSet[targetId] == true)
			if hasLeft and not targetAlreadyHad then
				eligible[#eligible + 1] = uid
				totalValue += math.max(0, math.floor(tonumber(picked.Price) or 0))
			else
				exhaustedSkipped += 1
			end
		end
	end

	if #eligible < math.max(1, tonumber(Rules.MinSlots) or 1) then
		auto.Enabled = false
		local heldMany = heldSlotCount(session) > 0
		local stopReason = (exhaustedSkipped > 0) and "NoMutationsLeft"
			or (heldMany and "NeedPickup" or "AllMutated")
		local stopMessage = stopReason == "NoMutationsLeft"
			and "Для скинов в слотах не осталось новых мутаций (или выбранная цель уже выпадала) — текущая мутация сохранена"
			or (heldMany
				and "Скины с мутацией ждут в слотах — забери их, чтобы крутить дальше"
				or "В слотах не осталось скинов, доступных для прокрута")
		AutorollRemote:FireClient(player, "Auto", {
			Enabled = false,
			Reason = stopReason,
			Message = stopMessage,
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
			Reason = reason == "NoMutationsLeft" and "NoMutationsLeft" or "Stopped",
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
	-- [BATCH46] скины, ждавшие забора в слотах, при выходе отдаём в инвентарь,
	-- иначе они останутся «внутри машины» навсегда
	local pendingSlots = session.Data and session.Data.PendingSlots
	if typeof(pendingSlots) == "table" then
		for slotIndex = 1, Rules.MaxSlots do
			local heldItem = pendingSlots[slotIndex]
			if typeof(heldItem) == "table" then
				bridgeCall("AddItem", player, table.clone(heldItem))
				pendingSlots[slotIndex] = nil
			end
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