--[[
	PlayerSettingsServer.server.luau (ServerScriptService > Script)
	Серверное хранение настроек игрока (язык EN/UK, звук, музыка, снег, гирлянды, UI-эффекты).
	- Отдельный DataStore: CaseSimulator_PlayerSettings_v1 (ключ User_<userId>).
	- Та же защита от очереди DataStore: SAVE_COOLDOWN = 10с, MIN_FORCE_GAP = 6.2с, saveInFlight,
	  счётчик версий stateVersion, saveAllowed при ошибке GetAsync и сброс dirty-профилей в BindToClose.
	- Все настройки мгновенно зеркалируются в атрибуты игрока (Setting_*).
]]

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local LocalizationConfig
do
	local mod = ReplicatedStorage:FindFirstChild("LocalizationConfig")
	if mod and mod:IsA("ModuleScript") then
		local ok, res = pcall(require, mod)
		if ok and typeof(res) == "table" then
			LocalizationConfig = res
		end
	end
end

local STORE_NAME = "CaseSimulator_PlayerSettings_v1"
local SettingsStore = nil
do
	local ok, res = pcall(function()
		return DataStoreService:GetDataStore(STORE_NAME)
	end)
	if ok then
		SettingsStore = res
	else
		warn("[PlayerSettings] DataStore unavailable (session-only mode):", tostring(res))
	end
end

local function ensureRemote(name, className)
	local existing = ReplicatedStorage:FindFirstChild(name)
	if existing and existing.ClassName == className then
		return existing
	end
	if existing then existing:Destroy() end
	local r = Instance.new(className)
	r.Name = name
	r.Parent = ReplicatedStorage
	return r
end

local SettingsRemote = ensureRemote("PlayerSettingsRequest", "RemoteFunction")

local SAVE_DEBOUNCE = 2.0
local SAVE_COOLDOWN = 10.0
local MIN_FORCE_GAP = 6.2
local REQUEST_MIN_GAP = 0.15

local VALID_BOOL_KEYS = {
	SfxEnabled = "Setting_SfxEnabled",
	MusicEnabled = "Setting_MusicEnabled",
	SnowEnabled = "Setting_SnowEnabled",
	GarlandsEnabled = "Setting_GarlandsEnabled",
	VfxEnabled = "Setting_VfxEnabled",
}

local playerData = {}       -- [uid] = settings table
local playerLoaded = {}     -- [uid] = boolean
local saveAllowed = {}      -- [uid] = boolean
local dirtyUsers = {}       -- [uid] = boolean
local saveInFlight = {}     -- [uid] = boolean
local saveScheduled = {}    -- [uid] = boolean
local saveQueued = {}       -- [uid] = boolean
local stateVersion = {}     -- [uid] = number
local lastSaveAt = {}       -- [uid] = os.clock()
local requestAt = {}        -- [uid] = os.clock()
local closingServer = false

local function normalizeLang(code)
	if LocalizationConfig and LocalizationConfig.Normalize then
		return LocalizationConfig.Normalize(code)
	end
	local s = string.lower(tostring(code or ""))
	local p2 = string.sub(s, 1, 2)
	if p2 == "ru" then return "ru" end
	if p2 == "uk" or p2 == "ua" then return "uk" end
	if p2 == "en" then return "en" end
	return "ru"
end

local function defaultSettings()
	return {
		Language = "ru",
		LanguageChosen = false,
		SfxEnabled = true,
		MusicEnabled = true,
		SnowEnabled = true,
		GarlandsEnabled = true,
		VfxEnabled = true,
	}
end

local function sanitizeSettings(raw)
	local s = defaultSettings()
	if typeof(raw) ~= "table" then
		return s
	end
	if raw.Language ~= nil then
		s.Language = normalizeLang(raw.Language)
		s.LanguageChosen = (raw.LanguageChosen == true) or true
	end
	for key in pairs(VALID_BOOL_KEYS) do
		if typeof(raw[key]) == "boolean" then
			s[key] = raw[key]
		end
	end
	return s
end

local function cloneSettings(src)
	return {
		Language = normalizeLang(src.Language),
		LanguageChosen = src.LanguageChosen == true,
		SfxEnabled = src.SfxEnabled ~= false,
		MusicEnabled = src.MusicEnabled ~= false,
		SnowEnabled = src.SnowEnabled ~= false,
		GarlandsEnabled = src.GarlandsEnabled ~= false,
		VfxEnabled = src.VfxEnabled ~= false,
	}
end

local function syncAttributes(player, data)
	if not player or not data then return end
	if data.LanguageChosen then
		player:SetAttribute("Setting_Language", normalizeLang(data.Language))
	end
	for key, attrName in pairs(VALID_BOOL_KEYS) do
		player:SetAttribute(attrName, data[key] ~= false)
	end
	player:SetAttribute("SettingsLoaded", true)
end

local function markDirty(uid)
	stateVersion[uid] = (stateVersion[uid] or 0) + 1
	dirtyUsers[uid] = true
end

local savePlayer

local function scheduleSave(player, delaySec)
	if not player or closingServer then return end
	local uid = player.UserId
	if not SettingsStore or not playerLoaded[uid] or not saveAllowed[uid] then return end
	if saveScheduled[uid] or saveInFlight[uid] then return end
	local since = os.clock() - (lastSaveAt[uid] or -math.huge)
	local waitFor = math.max(delaySec or SAVE_DEBOUNCE, SAVE_COOLDOWN - since + 0.25)
	saveScheduled[uid] = true
	task.delay(waitFor, function()
		saveScheduled[uid] = nil
		if player.Parent ~= Players then return end
		if dirtyUsers[uid] and playerData[uid] and playerLoaded[uid] and saveAllowed[uid] then
			savePlayer(player, false)
		end
	end)
end

savePlayer = function(player, force)
	local uid = player.UserId
	if not SettingsStore or not playerLoaded[uid] or not saveAllowed[uid] then return false end
	if not playerData[uid] then return false end
	if not dirtyUsers[uid] then return true end

	if saveInFlight[uid] then
		if force then
			local ws = os.clock()
			while saveInFlight[uid] and (os.clock() - ws) < 12 do
				task.wait(0.05)
			end
			if not dirtyUsers[uid] or not playerData[uid] then
				return not dirtyUsers[uid]
			end
		else
			saveQueued[uid] = true
			return false
		end
	end

	local since = os.clock() - (lastSaveAt[uid] or -math.huge)
	if not force and since < SAVE_COOLDOWN then
		scheduleSave(player, SAVE_COOLDOWN - since + 0.25)
		return false
	end

	saveInFlight[uid] = true
	if force and since < MIN_FORCE_GAP then
		task.wait(MIN_FORCE_GAP - since)
	end

	local data = playerData[uid]
	if not data or not dirtyUsers[uid] then
		saveInFlight[uid] = nil
		return not dirtyUsers[uid]
	end

	local targetVersion = stateVersion[uid] or 0
	local payload = cloneSettings(data)
	local ok, err = pcall(function()
		SettingsStore:SetAsync("User_" .. tostring(uid), payload)
	end)
	lastSaveAt[uid] = os.clock()
	saveInFlight[uid] = nil

	if not ok then
		dirtyUsers[uid] = true
		warn("[PlayerSettings] Save failed for " .. tostring(player.Name) .. ":", tostring(err))
		saveQueued[uid] = nil
		if not closingServer and player.Parent == Players then
			scheduleSave(player, SAVE_COOLDOWN)
		end
		return false
	end

	if (stateVersion[uid] or 0) == targetVersion then
		dirtyUsers[uid] = nil
	else
		dirtyUsers[uid] = true
	end

	if saveQueued[uid] or dirtyUsers[uid] then
		saveQueued[uid] = nil
		if dirtyUsers[uid] and not closingServer and player.Parent == Players then
			scheduleSave(player, SAVE_COOLDOWN)
		end
	end
	return true
end

local function loadPlayer(player)
	local uid = player.UserId
	if playerLoaded[uid] then return end
	local data = defaultSettings()
	local loadedOk = (SettingsStore ~= nil)

	if SettingsStore then
		local ok, saved = pcall(function()
			return SettingsStore:GetAsync("User_" .. tostring(uid))
		end)
		if ok then
			if typeof(saved) == "table" then
				data = sanitizeSettings(saved)
			end
		else
			loadedOk = false
			warn("[PlayerSettings] Load failed for " .. tostring(player.Name) .. ":", tostring(saved))
		end
	end

	if player.Parent ~= Players then return end
	playerData[uid] = data
	playerLoaded[uid] = true
	saveAllowed[uid] = loadedOk
	syncAttributes(player, data)
end

Players.PlayerAdded:Connect(loadPlayer)
for _, p in ipairs(Players:GetPlayers()) do
	task.spawn(loadPlayer, p)
end

Players.PlayerRemoving:Connect(function(player)
	local uid = player.UserId
	if dirtyUsers[uid] then
		savePlayer(player, true)
	elseif saveInFlight[uid] then
		local ws = os.clock()
		while saveInFlight[uid] and (os.clock() - ws) < 12 do
			task.wait(0.05)
		end
		if dirtyUsers[uid] then
			savePlayer(player, true)
		end
	end
	playerData[uid] = nil
	playerLoaded[uid] = nil
	saveAllowed[uid] = nil
	dirtyUsers[uid] = nil
	saveInFlight[uid] = nil
	saveScheduled[uid] = nil
	saveQueued[uid] = nil
	stateVersion[uid] = nil
	lastSaveAt[uid] = nil
	requestAt[uid] = nil
end)

game:BindToClose(function()
	closingServer = true
	local remaining = 0
	for _, p in ipairs(Players:GetPlayers()) do
		local uid = p.UserId
		if (dirtyUsers[uid] or saveInFlight[uid]) and playerData[uid] and playerLoaded[uid] and saveAllowed[uid] then
			remaining += 1
			task.spawn(function()
				if dirtyUsers[uid] then
					savePlayer(p, true)
				elseif saveInFlight[uid] then
					local ws = os.clock()
					while saveInFlight[uid] and (os.clock() - ws) < 12 do
						task.wait(0.05)
					end
					if dirtyUsers[uid] then
						savePlayer(p, true)
					end
				end
				remaining -= 1
			end)
		end
	end
	local start = os.clock()
	while remaining > 0 and (os.clock() - start) < 25 do
		task.wait(0.05)
	end
end)

SettingsRemote.OnServerInvoke = function(player, action, key, value)
	local uid = player.UserId
	if not playerLoaded[uid] then
		return { Success = false, DataStoreAvailable = (SettingsStore ~= nil and saveAllowed[uid] == true) }
	end
	local now = os.clock()
	if action ~= "Get" and (now - (requestAt[uid] or 0) < REQUEST_MIN_GAP) then
		return { Success = false, RateLimited = true, Settings = cloneSettings(playerData[uid]) }
	end
	if action ~= "Get" then
		requestAt[uid] = now
	end

	local data = playerData[uid]
	if action == "Get" then
		return {
			Success = true,
			DataStoreAvailable = (SettingsStore ~= nil and saveAllowed[uid] == true),
			Settings = cloneSettings(data),
		}
	elseif action == "Set" then
		local changed = false
		if key == "Language" then
			local norm = normalizeLang(value)
			if not data.LanguageChosen or data.Language ~= norm then
				data.Language = norm
				data.LanguageChosen = true
				player:SetAttribute("Setting_Language", norm)
				changed = true
			end
		elseif VALID_BOOL_KEYS[key] and typeof(value) == "boolean" then
			if data[key] ~= value then
				data[key] = value
				player:SetAttribute(VALID_BOOL_KEYS[key], value)
				changed = true
			end
		else
			return { Success = false, Settings = cloneSettings(data) }
		end

		if changed then
			markDirty(uid)
			scheduleSave(player)
		end

		return {
			Success = true,
			DataStoreAvailable = (SettingsStore ~= nil and saveAllowed[uid] == true),
			Settings = cloneSettings(data),
		}
	end

	return { Success = false, Settings = cloneSettings(data) }
end
