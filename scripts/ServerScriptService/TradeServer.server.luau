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
local MAX_OFFER_ITEMS = 20
local INVITE_COOLDOWN = 8
local RECEIVE_COOLDOWN = 8
local INVITE_LIFETIME = 30

local function getInventory(player)
	local ok, result = pcall(function()
		return bridge:Invoke("GetInventory", player)
	end)
	if ok and typeof(result) == "table" then return result end
	return nil
end

local function getOfferItems(player, uids)
	local inventory = getInventory(player)
	if not inventory then return nil end
	local byUid = {}
	for _, item in ipairs(inventory) do byUid[item.Uid] = item end
	local result = {}
	for _, uid in ipairs(uids) do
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
	sessionsByUserId[session.A.UserId] = nil
	sessionsByUserId[session.B.UserId] = nil
end

local function sendState(session)
	local itemsA = getOfferItems(session.A, session.Offers[session.A.UserId])
	local itemsB = getOfferItems(session.B, session.Offers[session.B.UserId])
	if not itemsA or not itemsB then
		remote:FireClient(session.A, "Error", "Предмет из предложения больше не находится в инвентаре")
		remote:FireClient(session.B, "Error", "Предмет из предложения больше не находится в инвентаре")
		return false
	end
	local function sendTo(player, partner, ownItems, otherItems)
		remote:FireClient(player, "TradeState", {
			PartnerUserId = partner.UserId,
			PartnerName = partner.DisplayName,
			OwnItems = ownItems,
			OtherItems = otherItems,
			OwnReady = session.Ready[player.UserId] == true,
			OtherReady = session.Ready[partner.UserId] == true,
		})
	end
	sendTo(session.A, session.B, itemsA, itemsB)
	sendTo(session.B, session.A, itemsB, itemsA)
	return true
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
		Completing = false,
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

	if action == "RequestPlayers" then
		local list = {}
		for _, other in ipairs(Players:GetPlayers()) do
			if other ~= player and not sessionsByUserId[other.UserId] then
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
		if typeof(value) ~= "number" or value % 1 ~= 0 or value == player.UserId then return end
		if sessionsByUserId[player.UserId] then
			remote:FireClient(player, "Error", "Ты уже участвуешь в обмене")
			return
		end
		local now = os.clock()
		if lastInviteAt[player.UserId] and now - lastInviteAt[player.UserId] < INVITE_COOLDOWN then return end
		lastInviteAt[player.UserId] = now
		local target = Players:GetPlayerByUserId(value)
		if not target or sessionsByUserId[target.UserId] then
			remote:FireClient(player, "Error", "Игрок уже вышел или занят")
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
		lastReceivedInviteAt[target.UserId] = now
		local invite = {From = player.UserId, ExpiresAt = now + INVITE_LIFETIME}
		pendingInvites[target.UserId] = invite
		task.delay(INVITE_LIFETIME, function()
			if pendingInvites[target.UserId] == invite then
				pendingInvites[target.UserId] = nil
				if target.Parent == Players then remote:FireClient(target, "InviteExpired", invite.From) end
			end
		end)
		remote:FireClient(target, "InviteReceived", player.UserId, player.DisplayName)
		remote:FireClient(player, "InviteSent", target.DisplayName)
		return
	end

	if action == "AcceptInvite" or action == "DeclineInvite" then
		if typeof(value) ~= "number" then return end
		local invite = pendingInvites[player.UserId]
		if not invite or invite.From ~= value or invite.ExpiresAt < os.clock() then
			pendingInvites[player.UserId] = nil
			remote:FireClient(player, "Error", "Приглашение уже истекло")
			return
		end
		pendingInvites[player.UserId] = nil
		local inviter = Players:GetPlayerByUserId(value)
		if not inviter then return end
		if action == "DeclineInvite" then
			remote:FireClient(inviter, "InviteDeclined", player.DisplayName)
			return
		end
		if sessionsByUserId[player.UserId] or sessionsByUserId[inviter.UserId] then
			remote:FireClient(player, "Error", "Один из игроков уже занят")
			return
		end
		startTrade(inviter, player)
		return
	end

	local session = sessionsByUserId[player.UserId]
	if not session or session.Completing then return end
	local partner = partnerOf(session, player)
	if not partner then return end

	if action == "UpdateOffer" then
		if typeof(value) ~= "table" or #value > MAX_OFFER_ITEMS then return end
		local seen = {}
		for _, uid in ipairs(value) do
			if typeof(uid) ~= "string" or seen[uid] then
				remote:FireClient(player, "Error", "Некорректный список предметов")
				return
			end
			seen[uid] = true
		end
		if not getOfferItems(player, value) then
			remote:FireClient(player, "Error", "Некоторые предметы уже отсутствуют в инвентаре")
			return
		end
		session.Offers[player.UserId] = value
		session.Ready[player.UserId] = false
		session.Ready[partner.UserId] = false
		sendState(session)
	elseif action == "Ready" then
		if typeof(value) ~= "boolean" then return end
		session.Ready[player.UserId] = value
		if session.Ready[session.A.UserId] and session.Ready[session.B.UserId] then
			session.Completing = true
			local result
			local ok, err = pcall(function()
				result = bridge:Invoke("ExecuteTrade", session.A, session.B,
					session.Offers[session.A.UserId], session.Offers[session.B.UserId])
			end)
			if ok and result and result.ok then
				clearSession(session)
				remote:FireClient(session.A, "TradeCompleted")
				remote:FireClient(session.B, "TradeCompleted")
			else
				session.Completing = false
				session.Ready[session.A.UserId] = false
				session.Ready[session.B.UserId] = false
				local reason = (ok and result and result.reason) or tostring(err or "Не удалось выполнить обмен")
				remote:FireClient(session.A, "Error", reason)
				remote:FireClient(session.B, "Error", reason)
				sendState(session)
			end
		else
			sendState(session)
		end
	elseif action == "Cancel" then
		clearSession(session)
		remote:FireClient(partner, "TradeCancelled", player.DisplayName)
		remote:FireClient(player, "TradeCancelled", "Ты")
	end
end)

Players.PlayerRemoving:Connect(function(player)
	local session = sessionsByUserId[player.UserId]
	if session then
		local partner = partnerOf(session, player)
		clearSession(session)
		if partner and partner.Parent == Players then
			remote:FireClient(partner, "TradeCancelled", player.DisplayName .. " вышел из игры")
		end
	end
	pendingInvites[player.UserId] = nil
	lastInviteAt[player.UserId] = nil
	lastReceivedInviteAt[player.UserId] = nil
	for targetId, invite in pairs(pendingInvites) do
		if invite.From == player.UserId then
			pendingInvites[targetId] = nil
			local target = Players:GetPlayerByUserId(targetId)
			if target then remote:FireClient(target, "InviteExpired", player.UserId) end
		end
	end
end)
