--[[
	AdminAuth.luau (ServerScriptService > ModuleScript)
	Единая серверная точка авторизации, валидации параметров, антиспама и аудита
	для всех админских RemoteEvent / RemoteFunction проекта.
	Находится в ServerScriptService — недоступен клиентам и не реплицируется.
]]

local Players = game:GetService("Players")

local AdminAuth = {}

-- Явный белый список администраторов (совпадает с проектом)
AdminAuth.USER_IDS = {
	[9335780533] = true,
	[1307447529] = true,
}

-- Опциональная проверка роли в группе (0 = выключено)
AdminAuth.GROUP_ID = 0
AdminAuth.MIN_GROUP_RANK = 254

local GROUP_CACHE_TTL = 300.0   -- кэш ранга в группе на 5 минут
local WARN_COOLDOWN = 30.0      -- антиспам [SECURITY]-логов (1 варнинг / 30с на нарушителя)

local groupCache = {}           -- [uid] = { allowed = bool, expiresAt = os.clock() }
local warnCooldowns = {}        -- [uid .. "::" .. scope] = os.clock()

Players.PlayerRemoving:Connect(function(player)
	local uid = player.UserId
	groupCache[uid] = nil
	local prefix = tostring(uid) .. "::"
	for k in pairs(warnCooldowns) do
		if string.sub(k, 1, #prefix) == prefix then
			warnCooldowns[k] = nil
		end
	end
end)

function AdminAuth.IsAdminUserId(userId)
	return typeof(userId) == "number"
		and userId == userId
		and userId > 0
		and AdminAuth.USER_IDS[userId] == true
end

function AdminAuth.IsAdmin(player)
	if typeof(player) ~= "Instance" or not player:IsA("Player") then
		return false
	end
	local uid = player.UserId
	if typeof(uid) ~= "number" or uid <= 0 then
		return false
	end
	if AdminAuth.USER_IDS[uid] == true then
		return true
	end

	if AdminAuth.GROUP_ID > 0 then
		local nowClock = os.clock()
		local cached = groupCache[uid]
		if cached and nowClock < cached.expiresAt then
			return cached.allowed
		end
		local ok, rank = pcall(function()
			return player:GetRankInGroup(AdminAuth.GROUP_ID)
		end)
		local allowed = (ok and typeof(rank) == "number" and rank >= AdminAuth.MIN_GROUP_RANK)
		groupCache[uid] = {
			allowed = allowed,
			expiresAt = nowClock + GROUP_CACHE_TTL,
		}
		return allowed
	end

	return false
end

function AdminAuth.IsFiniteNumber(value)
	return typeof(value) == "number"
		and value == value
		and value ~= math.huge
		and value ~= -math.huge
end

function AdminAuth.CleanNumber(value, minVal, maxVal, fallback)
	local n = tonumber(value)
	if not AdminAuth.IsFiniteNumber(n) then
		n = fallback
	end
	if not AdminAuth.IsFiniteNumber(n) then
		return minVal
	end
	return math.clamp(n, minVal, maxVal)
end

function AdminAuth.CleanInt(value, minVal, maxVal, fallback)
	local n = AdminAuth.CleanNumber(value, minVal, maxVal, fallback)
	return math.clamp(math.floor(n), minVal, maxVal)
end

function AdminAuth.CleanString(raw, maxLen)
	if typeof(raw) ~= "string" then
		return ""
	end
	local s = string.gsub(raw, "[%c]", " ")
	s = string.gsub(s, "^%s+", "")
	s = string.gsub(s, "%s+$", "")
	if maxLen and maxLen > 0 then
		local len = utf8.len(s)
		if not len then
			return ""
		end
		if len > maxLen then
			local cut = utf8.offset(s, maxLen + 1)
			if cut then
				s = string.sub(s, 1, cut - 1)
			end
		end
	end
	return s
end

function AdminAuth.IsValidId(raw)
	return typeof(raw) == "string"
		and #raw >= 8
		and #raw <= 64
		and string.match(raw, "^[%w%-]+$") ~= nil
end

function AdminAuth.WarnUnauthorized(scope, player, action)
	local uid = (typeof(player) == "Instance" and player:IsA("Player")) and player.UserId or 0
	local name = (typeof(player) == "Instance" and player:IsA("Player")) and player.Name or "unknown"
	local key = tostring(uid) .. "::" .. tostring(scope or "Admin")
	local nowClock = os.clock()
	if warnCooldowns[key] and (nowClock - warnCooldowns[key]) < WARN_COOLDOWN then
		return
	end
	warnCooldowns[key] = nowClock
	local safeAct = (typeof(action) == "string") and string.sub(action, 1, 32) or typeof(action)
	warn(string.format("[SECURITY][%s] Отказ в доступе: %s (%d), action=%s", tostring(scope), name, uid, tostring(safeAct)))
end

function AdminAuth.LogAction(scope, player, action, details)
	local uid = (typeof(player) == "Instance" and player:IsA("Player")) and player.UserId or 0
	local name = (typeof(player) == "Instance" and player:IsA("Player")) and player.Name or "unknown"
	local safeDetails = (details and details ~= "") and (" | " .. tostring(details)) or ""
	print(string.format("[ADMIN][%s] %s (%d) -> %s%s", tostring(scope), name, uid, tostring(action), safeDetails))
end

return AdminAuth
