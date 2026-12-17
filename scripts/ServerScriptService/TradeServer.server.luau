local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local remote = ReplicatedStorage:FindFirstChild("TradeRemote")
if not remote then
	remote = Instance.new("RemoteEvent")
	remote.Name = "TradeRemote"
	remote.Parent = ReplicatedStorage
end

-- [FIX 0] Мост создаёт CaseServer. Ждём с таймаутом: если его нет,
-- обмен раньше «тихо висел» без единой строчки в Output. Поведение то же,
-- но причина теперь видна в логе.
local bridge = ServerStorage:WaitForChild("TradeInventoryBridge", 60)
if not bridge then
	warn("[Trade] ServerStorage.TradeInventoryBridge не появился за 60 с. Ждём дальше — проверь, что CaseServer стартовал без ошибок.")
	bridge = ServerStorage:WaitForChild("TradeInventoryBridge")
end

local sessionsByUserId = {}
local pendingInvites = {}
local lastInviteAt = {}
local lastReceivedInviteAt = {}
local actionCooldownsAt = {}
local playerTradeBusy = {}

local MAX_OFFER_ITEMS = 20
local INVITE_COOLDOWN = 8
local RECEIVE_COOLDOWN = 8
local INVITE_LIFETIME = 30
local FINAL_COUNTDOWN_SECONDS = 3
local ACTION_COOLDOWNS = {
	RequestPlayers = 0.6,
	Invite = 0.4,
	AcceptInvite = 0.35,
	DeclineInvite = 0.3,
	UpdateOffer = 0.12,
	Ready = 0.2,
	Cancel = 0.2,
}

local function isFiniteInt(v, minVal, maxVal)
	if typeof(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then
		return false
	end
	if v % 1 ~= 0 then return false end
	if minVal ~= nil and v < minVal then return false end
	if maxVal ~= nil and v > maxVal then return false end
	return true
end

local function isValidUid(uid)
	return typeof(uid) == "string" and uid ~= "" and #uid <= 80
end

local function checkActionCooldown(userId, action)
	local limit = ACTION_COOLDOWNS[action] or 0.15
	local map = actionCooldownsAt[userId]
	if not map then map = {}; actionCooldownsAt[userId] = map end
	local now = os.clock()
	if now - (map[action] or 0) < limit then
		return false
	end
	map[action] = now
	return true
end

local function getInventory(player)
	local ok, result = pcall(function()
		return bridge:Invoke("GetInventory", player)
	end)
	if ok and typeof(result) == "table" then return result end
	return nil
end

local function setTradeLocks(player, uids)
	local ok, result = pcall(function()
		return bridge:Invoke("SetTradeLocks", player, uids)
	end)
	if not ok then
		return false, "Ошибка блокировки предметов"
	end
	if typeof(result) == "table" and result.ok then
		return true
	end
	return false, (typeof(result) == "table" and result.reason) or "Предмет недоступен для обмена"
end

local function clearTradeLocks(userId)
	if not userId then return end
	pcall(function()
		bridge:Invoke("ClearTradeLocks", userId)
	end)
end

local function getOfferItems(player, uids)
	local inventory = getInventory(player)
	if not inventory then return nil end
	local byUid = {}
	for _, item in ipairs(inventory) do
		if typeof(item) == "table" and isValidUid(item.Uid) then
			byUid[item.Uid] = item
		end
	end
	local result = {}
	for _, uid in ipairs(uids or {}) do
		local item = byUid[uid]
		if not item then return nil end
		table.insert(result, item)
	end
	return result
end

local function partnerOf(session, player)
	if session.A == player then return session.B end
	if session.B == player then return session.A end
	return nil
end

local function clearSession(session)
	if not session then return end
	session.Closed = true
	session.CountdownToken = nil
	session.CountdownEndsAt = nil
	local idA = session.A and session.A.UserId
	local idB = session.B and session.B.UserId
	if idA and sessionsByUserId[idA] == session then sessionsByUserId[idA] = nil end
	if idB and sessionsByUserId[idB] == session then sessionsByUserId[idB] = nil end
	if idA then clearTradeLocks(idA) end
	if idB then clearTradeLocks(idB) end
end

local function cancelSession(session, reasonForA, reasonForB)
	if not session or session.Closed then return end
	clearSession(session)
	if session.A and session.A.Parent == Players then
		remote:FireClient(session.A, "TradeCancelled", reasonForA or "Обмен отменён")
	end
	if session.B and session.B.Parent == Players then
		remote:FireClient(session.B, "TradeCancelled", reasonForB or reasonForA or "Обмен отменён")
	end
end

local function resetReadyState(session, notice)
	session.Ready[session.A.UserId] = false
	session.Ready[session.B.UserId] = false
	session.CountdownToken = nil
	session.CountdownEndsAt = nil
	if notice then
		session.PendingNotice = notice
	end
end

local function sendState(session)
	if not session or session.Closed then return false end
	if session.A.Parent ~= Players or session.B.Parent ~= Players then
		cancelSession(session, "Партнёр вышел из игры", "Партнёр вышел из игры")
		return false
	end
	local itemsA = getOfferItems(session.A, session.Offers[session.A.UserId])
	local itemsB = getOfferItems(session.B, session.Offers[session.B.UserId])
	if not itemsA or not itemsB then
		cancelSession(session, "Предмет из предложения больше недоступен", "Предмет из предложения больше недоступен")
		return false
	end
	local notice = session.PendingNotice
	session.PendingNotice = nil
	local function sendTo(player, partner, ownItems, otherItems)
		remote:FireClient(player, "TradeState", {
			PartnerUserId = partner.UserId,
			PartnerName = partner.DisplayName,
			OwnItems = ownItems,
			OtherItems = otherItems,
			OwnReady = session.Ready[player.UserId] == true,
			OtherReady = session.Ready[partner.UserId] == true,
			OfferRevision = session.OfferRevision,
			CountdownEndsAt = session.CountdownEndsAt,
			CountdownSeconds = session.CountdownEndsAt and FINAL_COUNTDOWN_SECONDS or nil,
			ResetNotice = notice,
		})
	end
	sendTo(session.A, session.B, itemsA, itemsB)
	sendTo(session.B, session.A, itemsB, itemsA)
	return true
end

local function beginFinalCountdown(session)
	if session.Closed or session.Completing then return end
	if not (session.Ready[session.A.UserId] and session.Ready[session.B.UserId]) then return end
	if session.CountdownToken ~= nil then return end

	local token = {}
	local lockedRevision = session.OfferRevision
	session.CountdownToken = token
	session.CountdownEndsAt = workspace:GetServerTimeNow() + FINAL_COUNTDOWN_SECONDS
	if not sendState(session) then return end

	task.delay(FINAL_COUNTDOWN_SECONDS, function()
		if session.Closed or session.Completing then return end
		if session.CountdownToken ~= token or session.OfferRevision ~= lockedRevision then return end
		if not (session.Ready[session.A.UserId] and session.Ready[session.B.UserId]) then
			session.CountdownToken = nil
			session.CountdownEndsAt = nil
			return
		end
		if session.A.Parent ~= Players or session.B.Parent ~= Players then
			cancelSession(session, "Партнёр вышел из игры", "Партнёр вышел из игры")
			return
		end
		if sessionsByUserId[session.A.UserId] ~= session or sessionsByUserId[session.B.UserId] ~= session then
			return
		end

		session.Completing = true
		session.CountdownToken = nil
		session.CountdownEndsAt = nil

		local offerA = table.clone(session.Offers[session.A.UserId] or {})
		local offerB = table.clone(session.Offers[session.B.UserId] or {})
		local result
		local ok, err = pcall(function()
			result = bridge:Invoke("ExecuteTrade", session.A, session.B, offerA, offerB, {Money = 0, Crystals = 0}, {Money = 0, Crystals = 0})
		end)
		if ok and typeof(result) == "table" and result.ok then
			clearSession(session)
			if session.A.Parent == Players then remote:FireClient(session.A, "TradeCompleted") end
			if session.B.Parent == Players then remote:FireClient(session.B, "TradeCompleted") end
		else
			session.Completing = false
			local reason = (ok and typeof(result) == "table" and result.reason) or tostring(err or "Не удалось выполнить обмен")
			resetReadyState(session, "Обмен остановлен: " .. reason)
			if session.A.Parent == Players then remote:FireClient(session.A, "Error", reason) end
			if session.B.Parent == Players then remote:FireClient(session.B, "Error", reason) end
			sendState(session)
		end
	end)
end

local function startTrade(playerA, playerB)
	-- Нельзя оставить заявку на игрока, уже начавшего другой обмен.
	for targetId, invite in pairs(pendingInvites) do
		if targetId == playerA.UserId or targetId == playerB.UserId or invite.From == playerA.UserId or invite.From == playerB.UserId then
			pendingInvites[targetId] = nil
			local target = Players:GetPlayerByUserId(targetId)
			if target then remote:FireClient(target, "InviteExpired", invite.From) end
		end
	end
	local session = {
		A = playerA,
		B = playerB,
		Offers = {[playerA.UserId] = {}, [playerB.UserId] = {}},
		Ready = {[playerA.UserId] = false, [playerB.UserId] = false},
		OfferRevision = 0,
		CountdownToken = nil,
		CountdownEndsAt = nil,
		PendingNotice = nil,
		Completing = false,
		Closed = false,
	}
	sessionsByUserId[playerA.UserId] = session
	sessionsByUserId[playerB.UserId] = session
	remote:FireClient(playerA, "TradeStarted", playerB.DisplayName, playerB.UserId)
	remote:FireClient(playerB, "TradeStarted", playerA.DisplayName, playerA.UserId)
	remote:FireClient(playerA, "TradeInventory", getInventory(playerA) or {})
	remote:FireClient(playerB, "TradeInventory", getInventory(playerB) or {})
	sendState(session)
end

remote.OnServerEvent:Connect(function(player, action, value)
	if typeof(action) ~= "string" then return end
	local userId = player.UserId
	if not checkActionCooldown(userId, action) then return end

	if action == "RequestPlayers" then
		local list = {}
		for _, other in ipairs(Players:GetPlayers()) do
			if other ~= player and not sessionsByUserId[other.UserId] and other:GetAttribute("PlayerDataLoaded") == true then
				table.insert(list, {
					UserId = other.UserId,
					Name = other.Name,
					DisplayName = other.DisplayName,
				})
			end
		end
		table.sort(list, function(a, b) return a.DisplayName:lower() < b.DisplayName:lower() end)
		remote:FireClient(player, "Players", list)
		return
	end

	if action == "Invite" then
		-- Разрешаем отрицательные UserId (в Roblox Studio Local Server Player1 = -1, Player2 = -2),
		-- но по-прежнему отсекаем NaN, ±math.huge, дроби, 0 и самого себя.
		if not isFiniteInt(value) or value == 0 or value == userId then return end
		if player:GetAttribute("PlayerDataLoaded") ~= true then
			remote:FireClient(player, "Error", "Данные ещё загружаются")
			return
		end
		if sessionsByUserId[userId] then
			remote:FireClient(player, "Error", "Ты уже участвуешь в обмене")
			return
		end
		local now = os.clock()
		if lastInviteAt[userId] and now - lastInviteAt[userId] < INVITE_COOLDOWN then
			local waitSec = math.max(1, math.ceil(INVITE_COOLDOWN - (now - lastInviteAt[userId])))
			remote:FireClient(player, "Error", "Подожди " .. waitSec .. " сек. перед новым приглашением")
			return
		end
		local target = Players:GetPlayerByUserId(value)
		if not target or target.Parent ~= Players or target:GetAttribute("PlayerDataLoaded") ~= true or sessionsByUserId[target.UserId] then
			remote:FireClient(player, "Error", "Игрок уже вышел, загружается или занят")
			return
		end
		local existing = pendingInvites[target.UserId]
		if existing and existing.ExpiresAt > now then
			remote:FireClient(player, "Error", "У игрока уже есть приглашение")
			return
		end
		if lastReceivedInviteAt[target.UserId] and now - lastReceivedInviteAt[target.UserId] < RECEIVE_COOLDOWN then
			remote:FireClient(player, "Error", "Подожди немного перед новым приглашением этому игроку")
			return
		end
		lastInviteAt[userId] = now
		lastReceivedInviteAt[target.UserId] = now
		local invite = {From = userId, ExpiresAt = now + INVITE_LIFETIME}
		pendingInvites[target.UserId] = invite
		task.delay(INVITE_LIFETIME, function()
			if pendingInvites[target.UserId] == invite then
				pendingInvites[target.UserId] = nil
				if target.Parent == Players then remote:FireClient(target, "InviteExpired", invite.From) end
			end
		end)
		remote:FireClient(target, "InviteReceived", userId, player.DisplayName)
		remote:FireClient(player, "InviteSent", target.DisplayName)
		return
	end

	if action == "AcceptInvite" or action == "DeclineInvite" then
		if not isFiniteInt(value) or value == 0 then return end
		local invite = pendingInvites[userId]
		if not invite or invite.From ~= value or invite.ExpiresAt < os.clock() then
			pendingInvites[userId] = nil
			remote:FireClient(player, "Error", "Приглашение уже истекло")
			return
		end
		pendingInvites[userId] = nil
		local inviter = Players:GetPlayerByUserId(value)
		if not inviter or inviter.Parent ~= Players then return end
		if action == "DeclineInvite" then
			remote:FireClient(inviter, "InviteDeclined", player.DisplayName)
			return
		end
		if player:GetAttribute("PlayerDataLoaded") ~= true or inviter:GetAttribute("PlayerDataLoaded") ~= true then
			remote:FireClient(player, "Error", "Данные одного из игроков ещё загружаются")
			return
		end
		if sessionsByUserId[userId] or sessionsByUserId[inviter.UserId] then
			remote:FireClient(player, "Error", "Один из игроков уже занят")
			return
		end
		startTrade(inviter, player)
		return
	end

	local session = sessionsByUserId[userId]
	if not session or session.Closed or session.Completing then return end
	local partner = partnerOf(session, player)
	if not partner then return end

	if playerTradeBusy[userId] then return end
	playerTradeBusy[userId] = true

	local okAction, errAction = pcall(function()
		if action == "UpdateOffer" then
			if typeof(value) ~= "table" or #value > MAX_OFFER_ITEMS then
				remote:FireClient(player, "Error", "Некорректный список предметов")
				return
			end
			local cleanList = {}
			local seen = {}
			for i = 1, #value do
				local uid = value[i]
				if not isValidUid(uid) or seen[uid] then
					remote:FireClient(player, "Error", "Некорректный или дублирующийся предмет")
					return
				end
				seen[uid] = true
				table.insert(cleanList, uid)
			end
			-- Также отвергаем любые неожиданные строковые ключи от эксплойта.
			for k in pairs(value) do
				if typeof(k) ~= "number" or k < 1 or k > #cleanList or k % 1 ~= 0 then
					remote:FireClient(player, "Error", "Некорректный формат предложения")
					return
				end
			end

			local lockedOk, lockReason = setTradeLocks(player, cleanList)
			if not lockedOk then
				remote:FireClient(player, "Error", lockReason or "Один из предметов недоступен")
				return
			end
			if session.Closed or session.Completing then
				clearTradeLocks(userId)
				return
			end
			local hadReady = session.Ready[session.A.UserId] or session.Ready[session.B.UserId] or session.CountdownToken ~= nil
			session.Offers[userId] = cleanList
			session.OfferRevision += 1
			resetReadyState(session, hadReady and "Предложение изменено — готовность сброшена!" or nil)
			sendState(session)
		elseif action == "Ready" then
			if typeof(value) ~= "boolean" then return end
			if value then
				-- Повторно проверяем блокировку и наличие всех предметов перед подтверждением.
				local lockedOk, lockReason = setTradeLocks(player, session.Offers[userId])
				if not lockedOk then
					resetReadyState(session, lockReason or "Предмет недоступен")
					remote:FireClient(player, "Error", lockReason or "Предмет недоступен")
					sendState(session)
					return
				end
				if session.Closed or session.Completing then
					clearTradeLocks(userId)
					return
				end
				session.Ready[userId] = true
				if session.Ready[session.A.UserId] and session.Ready[session.B.UserId] then
					beginFinalCountdown(session)
				else
					sendState(session)
				end
			else
				local hadCountdown = session.CountdownToken ~= nil
				session.Ready[userId] = false
				session.CountdownToken = nil
				session.CountdownEndsAt = nil
				if hadCountdown then
					session.PendingNotice = "Обратный отсчёт остановлен: готовность снята"
				end
				sendState(session)
			end
		elseif action == "Cancel" then
			if session.A == player then
				cancelSession(session, "Ты отменил обмен", player.DisplayName .. " отменил обмен")
			else
				cancelSession(session, player.DisplayName .. " отменил обмен", "Ты отменил обмен")
			end
		end
	end)

	playerTradeBusy[userId] = nil
	if not okAction then
		warn("[Trade] Error handling " .. tostring(action) .. ": " .. tostring(errAction))
		if sessionsByUserId[userId] == session and not session.Closed then
			cancelSession(session, "Ошибка обмена — все предметы сохранены", "Ошибка обмена — все предметы сохранены")
		end
	end
end)

Players.PlayerRemoving:Connect(function(player)
	local userId = player.UserId
	local session = sessionsByUserId[userId]
	if session then
		if session.A == player then
			cancelSession(session, "Ты вышел из игры", player.DisplayName .. " вышел из игры")
		else
			cancelSession(session, player.DisplayName .. " вышел из игры", "Ты вышел из игры")
		end
	else
		clearTradeLocks(userId)
	end
	pendingInvites[userId] = nil
	lastInviteAt[userId] = nil
	lastReceivedInviteAt[userId] = nil
	actionCooldownsAt[userId] = nil
	playerTradeBusy[userId] = nil
	for targetId, invite in pairs(pendingInvites) do
		if invite.From == userId then
			pendingInvites[targetId] = nil
			local target = Players:GetPlayerByUserId(targetId)
			if target then remote:FireClient(target, "InviteExpired", userId) end
		end
	end
end)
