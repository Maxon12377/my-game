print("[Zones] SCRIPT STARTED on placeId:", game.PlaceId)

local Players = game:GetService("Players")
local DataStoreService = game:GetService("DataStoreService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local RunService = game:GetService("RunService")

-- [ECONOMY 9] Цены зон, удача за зону и множитель ребёрна берутся из
-- ReplicatedStorage.EconomyConfig: прогресс, цены кейсов и доход считаются
-- из одной таблицы баланса.
local EconomyConfig
do
	local module = ReplicatedStorage:FindFirstChild("EconomyConfig")
	if module and module:IsA("ModuleScript") then
		local ok, result = pcall(require, module)
		if ok and typeof(result) == "table" then
			EconomyConfig = result
		else
			warn("[Zones] EconomyConfig не загрузился: " .. tostring(result))
		end
	end
end

local ZONE_SETTINGS = (EconomyConfig and EconomyConfig.Zones) or {}
local ZONE_PRICES = ZONE_SETTINGS.Prices or { 0, 10000, 30000, 100000, 250000, 600000, 1000000 }
local ZONE_LUCK_STEP = tonumber(ZONE_SETTINGS.LuckPerZone) or 0.05
local HttpService = game:GetService("HttpService")

local ZoneStore = DataStoreService:GetDataStore("CaseSimulator_Zones_v1")
local RebirthStore = DataStoreService:GetDataStore("CaseSimulator_Rebirths_v1")

local function getOrCreateRemote(name)
	local remote = ReplicatedStorage:FindFirstChild(name)
	if not remote then
		remote = Instance.new("RemoteEvent")
		remote.Name = name
		remote.Parent = ReplicatedStorage
	end
	return remote
end

local ZoneMessage = getOrCreateRemote("ZoneMessage")
local ZonePurchaseRequest = getOrCreateRemote("ZonePurchaseRequest")
local ZoneTeleportRequest = getOrCreateRemote("ZoneTeleportRequest")
local RebirthRequest = getOrCreateRemote("RebirthRequest")

local function invokeCashUpgradeBridge(action, player, value)
	local bridge = ServerStorage:FindFirstChild("CashUpgradeRebirthBridge")
	if not bridge then bridge = ServerStorage:WaitForChild("CashUpgradeRebirthBridge", 12) end
	if not bridge or not bridge:IsA("BindableFunction") then
		return { Success = false, Code = "BRIDGE_MISSING" }
	end
	local ok, result = pcall(function()
		return bridge:Invoke(action, player, value)
	end)
	if not ok then
		warn("[Rebirth] Cash upgrade bridge failed (" .. tostring(action) .. "): " .. tostring(result))
		return { Success = false, Code = "BRIDGE_ERROR" }
	end
	return typeof(result) == "table" and result or { Success = false, Code = "BRIDGE_ERROR" }
end

--[[ [FIX 17] ЗОНЫ И ИХ БОНУС УДАЧИ.

	LuckBonus — прибавка к ЛИЧНОЙ удаче игрока («Твоя удача»), пока он
	находится именно в этой зоне. Множитель зоны = 1 + LuckBonus:
		0.00 → ×1.00 (без бонуса, стартовая зона)
		0.05 → ×1.05 и т.д.

	Это ЕДИНСТВЕННОЕ место, где настраиваются бонусы: отсюда значение
	уходит и в расчёт дропа (через атрибут ZoneLuckMultiplier), и в HUD,
	и в список локаций у клиента (публикуется в ReplicatedStorage).
	Шаг 0.05 повторяет прежнюю схему (максимум +30% на Галактической),
	поэтому экономика не меняется — меняется только привязка к зоне. ]]
-- [ECONOMY 9] Цена — из EconomyConfig.Zones.Prices, шаг удачи — из LuckPerZone.
-- Порядок и координаты зон не меняются.
local ZONES = {
	{Name = "Стартовая зона", X = -2, Price = ZONE_PRICES[1] or 0, LuckBonus = ZONE_LUCK_STEP * 0},
	{Name = "Лесная зона", X = -101, Price = ZONE_PRICES[2] or 10000, LuckBonus = ZONE_LUCK_STEP * 1},
	{Name = "Ледяная зона", X = -201, Price = ZONE_PRICES[3] or 30000, LuckBonus = ZONE_LUCK_STEP * 2},
	{Name = "Пустынная зона", X = -301, Price = ZONE_PRICES[4] or 100000, LuckBonus = ZONE_LUCK_STEP * 3},
	{Name = "Огненная зона", X = -400, Price = ZONE_PRICES[5] or 250000, LuckBonus = ZONE_LUCK_STEP * 4},
	{Name = "Космическая зона", X = -500, Price = ZONE_PRICES[6] or 600000, LuckBonus = ZONE_LUCK_STEP * 5},
	{Name = "Галактическая зона", X = -599, Price = ZONE_PRICES[7] or 1000000, LuckBonus = ZONE_LUCK_STEP * 6},
}

local FLOOR_TOP_Y = 300.2
local CENTER_Z = 4
local PLATFORM_WIDTH = 100
local GATE_HEIGHT = 26
local GATE_THICKNESS = 0.8
local AUTOSAVE_INTERVAL = 60
local REBIRTH_PRICE_MULTIPLIER = tonumber(ZONE_SETTINGS.RebirthPriceMultiplier) or 1.15 -- [ECONOMY 9]
-- [FIX 17] Полоса у границы зон, в которой бонус удачи НЕ переключается
-- (иначе игрок, стоящий ровно на границе, мигал бы между двумя бонусами).
local ZONE_LUCK_DEADBAND = 0.6
local REBIRTH_PAD_POSITION = Vector3.new(-630, 300.65, 4)

local unlocked = {}
local loaded = {}
local zoneDirty = {}
local savingZone = {}
local purchaseBusy = {}
local rebirthBusy = {}
local rebirths = {}

local oldFolder = workspace:FindFirstChild("ZoneGates")
if oldFolder then
	oldFolder:Destroy()
end

local gateFolder = Instance.new("Folder")
gateFolder.Name = "ZoneGates"
gateFolder.Parent = workspace

local function sendMessage(player, message, success)
	if player and player.Parent then
		ZoneMessage:FireClient(player, message, success == true)
	end
end

local function formatMoney(value)
	local s = tostring(math.floor(tonumber(value) or 0))
	local formatted = s:reverse():gsub("(%d%d%d)", "%1 "):reverse():gsub("^ ", "")
	return formatted .. " $"
end

local function getZonePrice(zoneIndex, userId)
	local rebirthCount = math.max(0, math.floor(tonumber(rebirths[userId]) or 0))
	return math.floor(ZONES[zoneIndex].Price * (REBIRTH_PRICE_MULTIPLIER ^ rebirthCount) + 0.5)
end

-- ═══════════════════════════════════════════════════════════════════════
--  [FIX 17] БОНУС УДАЧИ ЗА ТЕКУЩУЮ ЗОНУ
--  Бонус даёт та зона, в которой игрок находится СЕЙЧАС (X персонажа),
--  а не количество купленных зон. Переход/телепорт переключает бонус.
-- ═══════════════════════════════════════════════════════════════════════
local currentZone = {}

local function getZoneLuckBonus(zoneIndex)
	local index = math.clamp(math.floor(tonumber(zoneIndex) or 1), 1, #ZONES)
	local zone = ZONES[index]
	return math.max(0, tonumber(zone and zone.LuckBonus) or 0)
end

-- Индекс зоны по координате X (те же границы, что у ворот: середина между X).
local function zoneIndexFromX(x)
	for index = #ZONES, 2, -1 do
		local boundary = (ZONES[index - 1].X + ZONES[index].X) / 2
		if x <= boundary then
			return index
		end
	end
	return 1
end

-- Зона по позиции + гистерезис: пока игрок не отошёл от границы на
-- ZONE_LUCK_DEADBAND, текущая зона (и её бонус) не меняется.
local function resolveZoneFromX(x, previousZone)
	local raw = zoneIndexFromX(x)
	if raw == previousZone then
		return raw
	end
	if previousZone then
		for index = 2, #ZONES do
			local boundary = (ZONES[index - 1].X + ZONES[index].X) / 2
			if math.abs(x - boundary) < ZONE_LUCK_DEADBAND then
				return previousZone
			end
		end
	end
	return raw
end

-- Публикуем бонусы клиентам: список локаций показывает «🍀+N%».
local function publishZoneLuckTable()
	local luck = {}
	for index, zone in ipairs(ZONES) do
		luck[index] = tonumber(zone.LuckBonus) or 0
	end
	local ok, encoded = pcall(function()
		return HttpService:JSONEncode(luck)
	end)
	if ok then
		ReplicatedStorage:SetAttribute("ZonesLuckJson", encoded)
	end
end

publishZoneLuckTable()

-- Пересчёт атрибутов удачи от ТЕКУЩЕЙ зоны. ZoneLuckMultiplier читает
-- CaseServer (syncLuckAttributes → PersonalLuckMultiplier → HUD и дроп).
local function refreshZoneLuck(player)
	if not player or not player.Parent then
		return
	end
	local userId = player.UserId
	local unlockedZone = math.clamp(math.floor(tonumber(unlocked[userId]) or 1), 1, #ZONES)
	local index = math.clamp(math.floor(tonumber(currentZone[userId]) or 1), 1, unlockedZone)
	local bonus = getZoneLuckBonus(index)

	player:SetAttribute("CurrentZoneIndex", index)
	player:SetAttribute("CurrentZoneName", ZONES[index].Name)
	player:SetAttribute("ZoneLuckBonus", bonus)
	player:SetAttribute("ZoneLuckPercent", math.floor(bonus * 100 + 0.5))
	-- Бонус только прибавляет: множитель никогда не опускается ниже ×1.00
	player:SetAttribute("ZoneLuckMultiplier", 1 + bonus)
end

-- Смена текущей зоны. Возвращает итоговый индекс; атрибуты пишутся только
-- при реальном изменении — повторного начисления при входе в ту же зону нет.
local function setCurrentZone(player, zoneIndex, notify)
	if not player or not player.Parent then
		return 1
	end
	local userId = player.UserId
	local unlockedZone = math.clamp(math.floor(tonumber(unlocked[userId]) or 1), 1, #ZONES)
	local index = math.clamp(math.floor(tonumber(zoneIndex) or 1), 1, unlockedZone)
	local previous = currentZone[userId]

	currentZone[userId] = index
	refreshZoneLuck(player)

	if notify and previous and previous ~= index then
		local bonus = getZoneLuckBonus(index)
		if bonus > 0 then
			sendMessage(player, "🍀 " .. ZONES[index].Name .. ": +" .. math.floor(bonus * 100 + 0.5) .. "% к удаче", true)
		else
			sendMessage(player, "🍀 " .. ZONES[index].Name .. ": без бонуса к удаче", false)
		end
	end
	return index
end

-- Пересчёт текущей зоны по позиции персонажа (вызывается из Heartbeat).
local function refreshCurrentZoneFromPosition(player)
	if not player or not player.Parent then
		return
	end
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not root then
		return
	end
	local userId = player.UserId
	local resolved = resolveZoneFromX(root.Position.X, currentZone[userId])
	if resolved ~= currentZone[userId] then
		setCurrentZone(player, resolved, true)
	else
		refreshZoneLuck(player)
	end
end

local function applyZoneState(player, zoneIndex)
	if not player or not player.Parent then
		return
	end
	local clamped = math.clamp(math.floor(tonumber(zoneIndex) or 1), 1, #ZONES)
	unlocked[player.UserId] = clamped
	player:SetAttribute("UnlockedZone", clamped)

	-- [FIX 17] Удача зоны больше НЕ равна «числу открытых зон × 5%».
	-- После смены UnlockedZone пересчитываем бонус от ТЕКУЩЕЙ зоны игрока
	-- (при сбросе прогресса/ребёрне она сама сползёт до доступной).
	refreshZoneLuck(player)

	-- [FIX 14] Синхронизируем статус каждой зоны на самих воротах:
	-- ворота, клиент и окно телепорта читают один и тот же UnlockedZone.
	for _, gate in ipairs(gateFolder:GetChildren()) do
		if gate:IsA("Model") then
			local gateIndex = tonumber(gate:GetAttribute("ZoneIndex")) or math.huge
			gate:SetAttribute("Unlocked", gateIndex <= clamped)
		end
	end
end

local function makeText(parent, name, text, size, position, fontSize, color, bold)
	local label = Instance.new("TextLabel")
	label.Name = name
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.Size = size
	label.Position = position
	label.Font = bold and Enum.Font.GothamBold or Enum.Font.GothamMedium
	label.Text = text
	label.TextSize = fontSize
	label.TextColor3 = color
	label.TextXAlignment = Enum.TextXAlignment.Center
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.Parent = parent
	return label
end

local function createGate(zoneIndex)
	local zone = ZONES[zoneIndex]
	local previousZone = ZONES[zoneIndex - 1]
	local boundaryX = (previousZone.X + zone.X) / 2

	local model = Instance.new("Model")
	model.Name = "Gate_" .. zoneIndex
	model:SetAttribute("ZoneIndex", zoneIndex)
	model:SetAttribute("ZoneName", zone.Name)
	model:SetAttribute("ZonePrice", zone.Price)

	local barrier = Instance.new("Part")
	barrier.Name = "EnergyBarrier"
	barrier.Anchored = true
	barrier.CanCollide = true
	barrier.CanTouch = false
	barrier.CanQuery = true
	barrier.CastShadow = false
	barrier.Material = Enum.Material.ForceField
	barrier.Color = Color3.fromRGB(45, 215, 245)
	barrier.Transparency = 0.18
	barrier.Size = Vector3.new(GATE_THICKNESS, GATE_HEIGHT, PLATFORM_WIDTH)
	barrier.Position = Vector3.new(boundaryX, FLOOR_TOP_Y + GATE_HEIGHT / 2, CENTER_Z)
	barrier.Parent = model
	model.PrimaryPart = barrier

	local glow = Instance.new("PointLight")
	glow.Color = Color3.fromRGB(65, 225, 255)
	glow.Brightness = 1.6
	glow.Range = 18
	glow.Shadows = false
	glow.Parent = barrier

	for _, offsetZ in ipairs({-PLATFORM_WIDTH / 2 + 2, PLATFORM_WIDTH / 2 - 2}) do
		local post = Instance.new("Part")
		post.Name = "BarrierPost"
		post.Anchored = true
		post.CanCollide = false
		post.CanTouch = false
		post.CanQuery = false
		post.CastShadow = false
		post.Material = Enum.Material.Neon
		post.Color = Color3.fromRGB(50, 210, 255)
		post.Transparency = 0.05
		post.Size = Vector3.new(0.8, GATE_HEIGHT, 0.8)
		post.Position = Vector3.new(boundaryX, FLOOR_TOP_Y + GATE_HEIGHT / 2, CENTER_Z + offsetZ)
		post.Parent = model
	end

	local topBeam = Instance.new("Part")
	topBeam.Name = "BarrierTopBeam"
	topBeam.Anchored = true
	topBeam.CanCollide = false
	topBeam.CanTouch = false
	topBeam.CanQuery = false
	topBeam.CastShadow = false
	topBeam.Material = Enum.Material.Neon
	topBeam.Color = Color3.fromRGB(80, 225, 255)
	topBeam.Transparency = 0.1
	topBeam.Size = Vector3.new(0.65, 0.65, PLATFORM_WIDTH - 4)
	topBeam.Position = Vector3.new(boundaryX, FLOOR_TOP_Y + GATE_HEIGHT, CENTER_Z)
	topBeam.Parent = model

	local billboard = Instance.new("BillboardGui")
	billboard.Name = "PurchaseBanner"
	billboard.Adornee = barrier
	billboard.Size = UDim2.fromOffset(214, 94)
	billboard.StudsOffset = Vector3.new(0, GATE_HEIGHT / 2 + 4.5, 0)
	billboard.AlwaysOnTop = true
	billboard.Active = true
	billboard.LightInfluence = 0
	billboard.MaxDistance = 100
	billboard.Parent = model

	local card = Instance.new("Frame")
	card.Name = "Card"
	card.Size = UDim2.fromScale(1, 1)
	card.BackgroundColor3 = Color3.fromRGB(16, 25, 31)
	card.BackgroundTransparency = 0.16
	card.BorderSizePixel = 0
	card.Active = true
	card.Parent = billboard

	local cardCorner = Instance.new("UICorner")
	cardCorner.CornerRadius = UDim.new(0, 9)
	cardCorner.Parent = card

	local cardStroke = Instance.new("UIStroke")
	cardStroke.Color = Color3.fromRGB(90, 160, 170)
	cardStroke.Thickness = 1
	cardStroke.Transparency = 0.28
	cardStroke.Parent = card

	makeText(card, "ZoneName", string.upper(zone.Name), UDim2.new(1, -12, 0, 23), UDim2.fromOffset(6, 5), 14, Color3.fromRGB(220, 238, 238), true)
	makeText(card, "ZonePrice", formatMoney(zone.Price), UDim2.new(1, -12, 0, 19), UDim2.fromOffset(6, 27), 12, Color3.fromRGB(165, 205, 205), false)

	local button = Instance.new("TextButton")
	button.Name = "PurchaseButton"
	button.Size = UDim2.new(1, -22, 0, 34)
	button.Position = UDim2.fromOffset(11, 53)
	button.BackgroundColor3 = Color3.fromRGB(49, 105, 112)
	button.BackgroundTransparency = 0.08
	button.BorderSizePixel = 0
	button.AutoButtonColor = true
	button.Active = true
	button.Selectable = true
	button.Font = Enum.Font.GothamSemibold
	button.Text = "ОТКРЫТЬ ЗОНУ"
	button.TextSize = 12
	button.TextColor3 = Color3.fromRGB(239, 249, 248)
	button.Parent = card

	local buttonCorner = Instance.new("UICorner")
	buttonCorner.CornerRadius = UDim.new(0, 7)
	buttonCorner.Parent = button

	model.Parent = gateFolder
end

for zoneIndex = 2, #ZONES do
	createGate(zoneIndex)
end

local rebirthPad = Instance.new("Part")
rebirthPad.Name = "RebirthPad"
rebirthPad.Anchored = true
rebirthPad.Size = Vector3.new(12, 0.5, 12)
rebirthPad.Position = REBIRTH_PAD_POSITION
rebirthPad.Material = Enum.Material.Neon
rebirthPad.Color = Color3.fromRGB(170, 95, 255)
rebirthPad.Transparency = 0.12
rebirthPad.CanCollide = true
rebirthPad.Parent = workspace

local padCorner = Instance.new("Part")
padCorner.Name = "RebirthPadCore"
padCorner.Anchored = true
padCorner.CanCollide = false
padCorner.CanTouch = false
padCorner.Material = Enum.Material.Neon
padCorner.Color = Color3.fromRGB(225, 190, 255)
padCorner.Size = Vector3.new(5, 0.15, 5)
padCorner.Position = REBIRTH_PAD_POSITION + Vector3.new(0, 0.34, 0)
padCorner.Parent = workspace

local padLight = Instance.new("PointLight")
padLight.Color = rebirthPad.Color
padLight.Brightness = 2
padLight.Range = 18
padLight.Parent = rebirthPad

local padBillboard = Instance.new("BillboardGui")
padBillboard.Name = "RebirthBanner"
padBillboard.Adornee = rebirthPad
padBillboard.Size = UDim2.fromOffset(230, 72)
padBillboard.StudsOffset = Vector3.new(0, 4, 0)
padBillboard.AlwaysOnTop = true
padBillboard.MaxDistance = 110
padBillboard.Parent = rebirthPad

makeText(padBillboard, "Title", "ПЕРЕРОЖДЕНИЕ", UDim2.fromScale(1, 0.55), UDim2.fromScale(0, 0), 20, Color3.fromRGB(235, 215, 255), true)
makeText(padBillboard, "Subtitle", "ЦЕНЫ ЗОН +15% ЗА ПЕРЕРОЖДЕНИЕ", UDim2.fromScale(1, 0.35), UDim2.fromScale(0, 0.55), 10, Color3.fromRGB(205, 175, 255), false)

--"" [FIX 14] Разбор сохранённого значения. Раньше было
-- `math.floor(tonumber(value) or 1)`: любое не-число (старый формат таблицей,
-- строка, nil) превращалось в 1 — и весь прогресс «схлопывался» в первую зону.
local function parseStoredZone(value)
	local best = 1

	local function consider(candidate)
		local number = tonumber(candidate)
		if number and number >= 1 then
			best = math.max(best, math.floor(number))
		end
	end

	if typeof(value) == "table" then
		consider(value.Unlocked)
		consider(value.UnlockedZone)
		consider(value.Zone)
		consider(value.ZoneIndex)
		if typeof(value.Zones) == "table" then
			for index, flag in ipairs(value.Zones) do
				if flag == true or flag == 1 then
					consider(index)
				end
			end
		end
	elseif typeof(value) == "string" then
		consider(value)
	else
		consider(value)
	end

	return math.clamp(best, 1, #ZONES)
end

local function saveZoneNow(playerOrUserId, zoneValue, playerName, force)
	local userId = typeof(playerOrUserId) == "Instance" and playerOrUserId.UserId or playerOrUserId
	local name = typeof(playerOrUserId) == "Instance" and playerOrUserId.Name or (playerName or tostring(userId))
	if not userId or savingZone[userId] then
		return false
	end
	savingZone[userId] = true
	local clamped = math.clamp(math.floor(tonumber(zoneValue) or 1), 1, #ZONES)
	-- [FIX 14] Никогда не пишем в DataStore меньше, чем уже открыто в памяти.
	-- Иначе случайный вызов с zoneValue = nil/1 обнулял покупки (кроме ребёрна,
	-- где сброс принудительный: force = true).
	local known = math.clamp(math.floor(tonumber(unlocked[userId]) or 1), 1, #ZONES)
	if not force and clamped < known then
		clamped = known
	end
	local ok, err = pcall(function()
		ZoneStore:SetAsync("Player_" .. tostring(userId), clamped)
	end)
	savingZone[userId] = nil
	if not ok then
		zoneDirty[userId] = true
		warn("[Zones] Save failed for " .. name .. ": " .. tostring(err))
	else
		zoneDirty[userId] = nil
		print("[Zones] Saved zone=" .. tostring(clamped) .. " for " .. name)
	end
	return ok
end

-- [FIX 14] Атрибут UnlockedZone — единственный источник правды для клиента,
-- ворот и UI. Если какая-то система сбросит его при респавне/пересоздании
-- персонажа, перевыставляем его из серверного значения, чтобы «снова открыта
-- только первая зона» не повторялось.
local function bindCharacterState(player)
	if not player or player:GetAttribute("ZoneStateBound") then
		return
	end
	player:SetAttribute("ZoneStateBound", true)
	player.CharacterAdded:Connect(function()
		task.delay(0.35, function()
			local zoneValue = unlocked[player.UserId]
			if zoneValue and player.Parent then
				applyZoneState(player, zoneValue)
				-- [FIX 17] после респавна бонус удачи берём из той зоны, где игрок оказался
				refreshCurrentZoneFromPosition(player)
			end
		end)
	end)
end

local function finishZoneReconciliation(player, rebirthCount, requestedZone, treeReconcile)
	if not player or not player.Parent or not treeReconcile or not treeReconcile.Success then return false end
	local userId = player.UserId
	local targetZone = requestedZone
	if treeReconcile.RebirthCommitted then
		local zoneSaved = false
		for attempt = 1, 3 do
			if saveZoneNow(player, 1, player.Name, true) then
				zoneSaved = true
				break
			end
			task.wait(attempt * 0.4)
		end
		if not zoneSaved then return false end
		targetZone = 1
		local finalized = invokeCashUpgradeBridge("FinalizeReconcile", player, rebirthCount)
		if not finalized.Success or finalized.Persisted ~= true then return false end
	end
	unlocked[userId] = targetZone
	loaded[userId] = true
	applyZoneState(player, targetZone)
	bindCharacterState(player)
	print("[Zones] Loaded zone=" .. tostring(targetZone) .. " for " .. player.Name)
	return true
end

local function loadPlayer(player)
	if not player or not player.Parent then
		return
	end

	local ok, value
	for attempt = 1, 3 do
		ok, value = pcall(function()
			return ZoneStore:GetAsync("Player_" .. player.UserId)
		end)
		if ok then
			break
		end
		task.wait(attempt * 0.5)
	end

	if not ok then
		warn("[Zones] Load failed for " .. player.Name .. ": " .. tostring(value))
		if player.Parent then
			player:Kick("Не удалось загрузить прогресс зон. Попробуй зайти ещё раз.")
		end
		return
	end

	local rebirthOk, rebirthValue
	for attempt = 1, 3 do
		rebirthOk, rebirthValue = pcall(function()
			return RebirthStore:GetAsync("Player_" .. player.UserId)
		end)
		if rebirthOk then
			break
		end
		task.wait(attempt * 0.5)
	end

	if not rebirthOk then
		warn("[Rebirth] Load failed for " .. player.Name .. ": " .. tostring(rebirthValue))
		if player.Parent then
			player:Kick("Не удалось загрузить перерождения. Попробуй зайти ещё раз.")
		end
		return
	end

	if not player.Parent then
		return
	end

	local rCount = math.max(0, math.floor(tonumber(rebirthValue) or 0))
	-- [FIX 14] терпимый разбор: число / строка / таблица
	local loadedZone = parseStoredZone(value)
	rebirths[player.UserId] = rCount
	player:SetAttribute("Rebirths", rCount)
	loaded[player.UserId] = false
	zoneDirty[player.UserId] = nil

	-- Resolve the durable Rebirth marker only after both stores are read.
	-- Incomplete/new profiles retry safely instead of being kicked on first join.
	local userId = player.UserId
	local reconciled = false
	for attempt = 1, 300 do
		if not player.Parent then return end
		local treeReconcile = invokeCashUpgradeBridge("Reconcile", player, rCount)
		if treeReconcile.Success and finishZoneReconciliation(player, rCount, loadedZone, treeReconcile) then
			reconciled = true
			break
		end
		if not treeReconcile.Success and treeReconcile.Code ~= "NOT_READY" then break end
		task.wait(0.1)
	end
	if reconciled then
		return
	end

	warn("[Rebirth] Cash Upgrade reconciliation is pending for " .. player.Name .. "; using safe starter-zone fallback and retrying without a kick")
	unlocked[userId] = 1
	applyZoneState(player, 1)
	task.spawn(function()
		while player.Parent == Players and not loaded[userId] do
			task.wait(2)
			local treeReconcile = invokeCashUpgradeBridge("Reconcile", player, rCount)
			if treeReconcile.Success and finishZoneReconciliation(player, rCount, loadedZone, treeReconcile) then
				return
			end
		end
	end)
end

Players.PlayerAdded:Connect(loadPlayer)
for _, player in ipairs(Players:GetPlayers()) do
	task.spawn(loadPlayer, player)
end

local function tryPurchase(player, zoneIndex)
	if not loaded[player.UserId] then
		sendMessage(player, "Подожди, загружаются твои данные.", false)
		return
	end
	if typeof(zoneIndex) ~= "number" or zoneIndex % 1 ~= 0 or zoneIndex < 2 or zoneIndex > #ZONES then
		return
	end

	local userId = player.UserId
	if purchaseBusy[userId] then
		return
	end

	local current = math.clamp(math.floor(tonumber(unlocked[userId]) or 1), 1, #ZONES)
	if current >= zoneIndex then
		applyZoneState(player, current)
		sendMessage(player, "Эта зона уже открыта.", true)
		return
	end
	if current ~= zoneIndex - 1 then
		sendMessage(player, "Сначала открой предыдущую зону.", false)
		return
	end

	local leaderstats = player:FindFirstChild("leaderstats")
	local money = leaderstats and leaderstats:FindFirstChild("Money")
	if not money then
		sendMessage(player, "Не удалось найти баланс денег.", false)
		return
	end

	local price = getZonePrice(zoneIndex, userId)
	if money.Value < price then
		sendMessage(player, "Не хватает денег. Нужно " .. formatMoney(price), false)
		return
	end

	purchaseBusy[userId] = true
	money.Value -= price
	applyZoneState(player, zoneIndex)
	zoneDirty[userId] = true
	-- [FIX 14] Пишем в DataStore сразу после покупки, а не только автосейвом
	-- раз в минуту: иначе быстрый перезаход «терял» купленную зону.
	task.spawn(function()
		saveZoneNow(player, zoneIndex)
	end)
	purchaseBusy[userId] = nil
	sendMessage(player, "Открыта зона: " .. ZONES[zoneIndex].Name .. "!", true)
end

ZonePurchaseRequest.OnServerEvent:Connect(function(player, zoneIndex)
	tryPurchase(player, zoneIndex)
end)

--[[ [FIX 14] Телепорт по зонам идёт через сервер и проверяется ТЕМ ЖЕ правилом,
	что и проход через барьер: зона доступна, если её индекс <= UnlockedZone.
	Раньше телепорт был чисто клиентским — отсюда «в закрытые зоны можно
	телепортироваться, а пройти нельзя». ]]
ZoneTeleportRequest.OnServerEvent:Connect(function(player, zoneIndex)
	local userId = player.UserId
	if not loaded[userId] then
		return
	end
	local index = math.floor(tonumber(zoneIndex) or 0)
	if index < 1 or index > #ZONES then
		return
	end
	local current = math.clamp(math.floor(tonumber(unlocked[userId]) or 1), 1, #ZONES)
	if index > current then
		sendMessage(player, "Эта зона ещё закрыта. Сначала открой предыдущую.", false)
		return
	end
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not character or not humanoid or humanoid.Health <= 0 then
		return
	end
	local spawnPosition = Vector3.new(ZONES[index].X + 35, 304, CENTER_Z)
	character:PivotTo(CFrame.lookAt(spawnPosition, spawnPosition + Vector3.new(-1, 0, 0)))
	-- [FIX 17] Телепорт = смена зоны: сразу переключаем бонус удачи
	setCurrentZone(player, index, true)
end)

RebirthRequest.OnServerEvent:Connect(function(player)
	local userId = player.UserId
	if rebirthBusy[userId] then
		return
	end
	if not loaded[userId] then
		sendMessage(player, "Подожди, загружаются твои данные.", false)
		return
	end
	if (unlocked[userId] or 1) ~= #ZONES then
		sendMessage(player, "Сначала открой Галактическую зону.", false)
		return
	end

	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not root or (root.Position - REBIRTH_PAD_POSITION).Magnitude > 13 then
		sendMessage(player, "Встань на площадку перерождения.", false)
		return
	end

	local leaderstats = player:FindFirstChild("leaderstats")
	local money = leaderstats and leaderstats:FindFirstChild("Money")
	if not money then
		sendMessage(player, "Не удалось найти баланс денег.", false)
		return
	end

	rebirthBusy[userId] = true
	local oldRebirths = rebirths[userId] or 0
	local newRebirths = oldRebirths + 1
	local oldZone = math.clamp(math.floor(tonumber(unlocked[userId]) or #ZONES), 1, #ZONES)

	-- Stage 1 writes a recoverable pending marker into the shared player profile.
	local prepared = invokeCashUpgradeBridge("Prepare", player, newRebirths)
	if not prepared.Success then
		rebirthBusy[userId] = nil
		sendMessage(player, "Не удалось подготовить сброс ветки прокачки. Перерождение не выполнено.", false)
		return
	end

	local savedRebirths, saveError = pcall(function()
		RebirthStore:SetAsync("Player_" .. userId, newRebirths)
	end)
	if not savedRebirths then
		invokeCashUpgradeBridge("Rollback", player, newRebirths)
		rebirthBusy[userId] = nil
		warn("[Rebirth] Could not save count for " .. player.Name .. ": " .. tostring(saveError))
		sendMessage(player, "Не удалось сохранить перерождение. Прогресс ветки восстановлен.", false)
		return
	end

	local savedZone = saveZoneNow(player, 1, player.Name, true) -- force: ребёрн сбрасывает зоны
	if not savedZone then
		local countRolledBack = pcall(function()
			RebirthStore:SetAsync("Player_" .. userId, oldRebirths)
		end)
		if countRolledBack then
			pcall(function() saveZoneNow(player, oldZone, player.Name, true) end)
			invokeCashUpgradeBridge("Rollback", player, newRebirths)
			rebirthBusy[userId] = nil
			sendMessage(player, "Не удалось сбросить зоны. Перерождение отменено, ветка сохранена.", false)
			return
		end

		-- Counter rollback also failed: the durable rebirth is now authoritative.
		-- Keep the tree's pending marker and retry zone persistence before proceeding.
		warn("[Rebirth] Counter rollback failed; completing the committed rebirth for " .. player.Name)
		for attempt = 1, 3 do
			if saveZoneNow(player, 1, player.Name, true) then
				savedZone = true
				break
			end
			task.wait(attempt * 0.5)
		end
		if not savedZone then
			rebirthBusy[userId] = nil
			if player.Parent then player:Kick("Перерождение сохранено, но синхронизация зон не завершилась. Перезайди для восстановления.") end
			return
		end
	end

	money.Value = 0
	rebirths[userId] = newRebirths
	player:SetAttribute("Rebirths", newRebirths)
	applyZoneState(player, 1)
	local treeCommit = invokeCashUpgradeBridge("Commit", player, newRebirths)
	if not treeCommit.Success then
		warn("[Rebirth] Tree commit remains recoverable for " .. player.Name .. "; profile marker will reconcile on join")
	end
	rebirthBusy[userId] = nil

	local spawn = Vector3.new(ZONES[1].X + 35, 304, CENTER_Z)
	if character and character.Parent then
		character:PivotTo(CFrame.lookAt(spawn, spawn + Vector3.new(-1, 0, 0)))
	end
	sendMessage(player, "Перерождение №" .. newRebirths .. "! Деньги и ветка прокачки сброшены, инвентарь и кристаллы сохранены.", true)
end)

Players.PlayerRemoving:Connect(function(player)
	local userId = player.UserId
	if loaded[userId] and zoneDirty[userId] then
		saveZoneNow(userId, unlocked[userId] or 1, player.Name)
	end
	unlocked[userId] = nil
	currentZone[userId] = nil
	loaded[userId] = nil
	zoneDirty[userId] = nil
	savingZone[userId] = nil
	purchaseBusy[userId] = nil
	rebirthBusy[userId] = nil
	rebirths[userId] = nil
end)

local checkTimer = 0
RunService.Heartbeat:Connect(function(dt)
	checkTimer += dt
	if checkTimer < 0.12 then
		return
	end
	checkTimer = 0

	for _, player in ipairs(Players:GetPlayers()) do
		if loaded[player.UserId] then
			local character = player.Character
			local root = character and character:FindFirstChild("HumanoidRootPart")
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			if root and humanoid and humanoid.Health > 0 then
				local current = math.clamp(math.floor(tonumber(unlocked[player.UserId]) or 1), 1, #ZONES)
				local blockedAt
				for targetZone = current + 1, #ZONES do
					local boundaryX = (ZONES[targetZone - 1].X + ZONES[targetZone].X) / 2
					if root.Position.X < boundaryX - 0.35 then
						blockedAt = boundaryX
						break
					end
				end
				if blockedAt then
					root.CFrame = CFrame.new(blockedAt + 4.5, root.Position.Y, root.Position.Z)
					root.AssemblyLinearVelocity = Vector3.zero
				end

				-- [FIX 17] Бонус личной удачи привязан к зоне, в которой игрок
				-- находится сейчас. Выход за барьер уже не пускает в чужие зоны,
				-- поэтому здесь только переключаем бонус (без повторного сложения).
				local zoneNow = resolveZoneFromX(root.Position.X, currentZone[player.UserId])
				if zoneNow ~= currentZone[player.UserId] then
					setCurrentZone(player, zoneNow, true)
				end
			end
		end
	end
end)

task.spawn(function()
	while true do
		task.wait(AUTOSAVE_INTERVAL)
		for _, player in ipairs(Players:GetPlayers()) do
			local userId = player.UserId
			if loaded[userId] and zoneDirty[userId] and not savingZone[userId] then
				saveZoneNow(player, unlocked[userId] or 1)
				task.wait(0.25)
			end
		end
	end
end)

game:BindToClose(function()
	for _, player in ipairs(Players:GetPlayers()) do
		local userId = player.UserId
		if loaded[userId] and zoneDirty[userId] and not savingZone[userId] then
			saveZoneNow(player, unlocked[userId] or 1)
		end
	end
end)