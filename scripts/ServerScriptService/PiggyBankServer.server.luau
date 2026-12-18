--[[
	PiggyBankServer.lua
	Тип: Script (сервер)
	Где лежит: ServerScriptService
	Назначение: копилка — до 6 предметов, доход 0.002×стоимости/час (постоянный ×3 и временный ×2 перемножаются),
	цикл 24 часа, начисление и «ЗАБРАТЬ ДОХОД». Модель в Workspace (`PiggyBankModel`),
	BillboardGui + ProximityPrompt (E), открывается игрокам зоны ≥ 2.
	Реплики: создаёт PiggyBankOpen (RE: сервер→клиент «открой окно»), PiggyBankRequest
	(RF: Get / Deposit(uid) / Withdraw(uid) / Collect), PiggyBankBridge (BindableFunction в ServerStorage).
	ВАЖНО: PiggyBankBridge.OnInvoke назначается ЗДЕСЬ и в CaseServer — кто загрузился последним, тот и владелец.
	Данные копилки НЕ в своём DataStore: CaseServer сам зовёт bridge Serialize/Load при сохранении профиля.

	[FIX 20] Окно копилки больше не остаётся пустым:
	  • геометрия «игрок рядом» считается ОДИН раз здесь и публикуется в
	    атрибутах модели (PiggyInteractCenter / PiggyInteractRadius), клиент
	    рисует круг по ним — сервер и клиент не могут разойтись;
	  • Get (чтение своего банка) НЕ блокируется дистанцией/зоной и всегда
	    возвращает Bank + Inventory, поэтому списки и цифры заполняются;
	  • фикс pcall-проверки IsLoaded (раньше проверялся статус pcall, а не ответ);
	  • копилка-модель может быть MeshPart/Union, а не только Model, и
	    дооснащается промптом, если появилась в workspace позже скрипта.
	Механика (6 слотов, доход 0.002×стоимости/час, 24ч цикл, Claim/Cancel,
	списание/выдача, сохранение через bridge) не изменялась.
]]

-- Отдельный серверный скрипт копилки. Place as a Script in ServerScriptService.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local HttpService = game:GetService("HttpService")

local CUSTOM_PIGGY_MODEL_NAME = "PiggyBankModel" -- Имя твоей модели копилки в workspace
local PIGGY_BANK_POSITION = Vector3.new(-101, 300.2, -34) -- Подстрой под координаты своей модели
local PIGGY_INTERACT_RADIUS = 22

local PIGGY_RATE_PER_HOUR = 0.002
local PIGGY_MAX_SECONDS = 24 * 60 * 60
local PIGGY_MAX_SLOTS = 6

local function getOrCreateInstance(name, className, parent)
	local existing = parent:FindFirstChild(name)
	if existing and existing:IsA(className) then
		return existing
	end
	if existing then
		warn(("[PiggyBank] Replacing %s.%s with required class %s"):format(parent:GetFullName(), name, className))
		existing:Destroy()
	end
	local created = Instance.new(className)
	created.Name = name
	created.Parent = parent
	return created
end

local function getOrCreateRemoteEvent(name)
	return getOrCreateInstance(name, "RemoteEvent", ReplicatedStorage)
end

local function getOrCreateRemoteFunction(name)
	return getOrCreateInstance(name, "RemoteFunction", ReplicatedStorage)
end

local function getOrCreateBindableFunction(name)
	return getOrCreateInstance(name, "BindableFunction", ServerStorage)
end

local PiggyBankOpenEvent = getOrCreateRemoteEvent("PiggyBankOpen")
local PiggyBankRequest = getOrCreateRemoteFunction("PiggyBankRequest")
local PiggyBankBridge = getOrCreateBindableFunction("PiggyBankBridge")

-- Загружает единственный серверный модуль дерева. Пока он появляется при старте,
-- копилка безопасно использует базовый множитель; отсутствие опционального бонуса
-- не создаёт Output warning и не останавливает остальные серверные системы.
local function loadCashUpgradeService()
	local fallback = {
		GetUpgradeModifiers = function()
			return { PiggyRateBonus = 0 }
		end,
	}
	local serviceModule = ServerScriptService:FindFirstChild("CashUpgradeService")
	if not serviceModule then
		serviceModule = ServerScriptService:WaitForChild("CashUpgradeService", 15)
	end
	local configModule = ReplicatedStorage:FindFirstChild("CashUpgradeTreeConfig")
	if not serviceModule or not serviceModule:IsA("ModuleScript")
		or not configModule or not configModule:IsA("ModuleScript") then
		return fallback
	end
	local ok, service = pcall(require, serviceModule)
	if ok and typeof(service) == "table" and typeof(service.GetUpgradeModifiers) == "function" then
		return service
	end
	return fallback
end
local CashUpgradeService = loadCashUpgradeService()

local playerPiggyBanks = {}
local piggyRequestTimes = {}

local function makeDefaultPiggyBank()
	return {
		Items = {},
		CycleStartedAt = 0,
		LastUpdateAt = 0,
		Accrued = 0,
	}
end

local function getPiggyBank(userId)
	if not playerPiggyBanks[userId] then
		playerPiggyBanks[userId] = makeDefaultPiggyBank()
	end
	return playerPiggyBanks[userId]
end

local function hasPiggyX3(player)
	local ok, result = pcall(function()
		return PiggyBankBridge:Invoke("HasPiggyX3", player)
	end)
	return ok and result == true
end

local function hasVIP(player)
	local ok, result = pcall(function()
		return PiggyBankBridge:Invoke("HasVIP", player)
	end)
	if ok and result == true then
		return true
	end
	return player and player:GetAttribute("IsVIP") == true or false
end

local function getPiggyBankTotalValue(bank)
	local total = 0
	for _, item in ipairs(bank.Items or {}) do
		total += math.max(0, tonumber(item.Price) or 0)
	end
	return total
end

local function getPiggyRateMultiplier(player, includeTimedBoost)
	local treeBonus = CashUpgradeService and CashUpgradeService.GetUpgradeModifiers(player).PiggyRateBonus or 0
	local permanentMultiplier = (hasPiggyX3(player) and 3 or 1) * (hasVIP(player) and 1.5 or 1) * (1 + math.clamp(tonumber(treeBonus) or 0, 0, 0.6))
	if includeTimedBoost == false then
		return permanentMultiplier
	end
	local boostEndsAt = tonumber(player:GetAttribute("ShopPiggyX2EndAt")) or 0
	local timedMultiplier = boostEndsAt > os.time() and 2 or 1
	return permanentMultiplier * timedMultiplier
end

local function updatePiggyBank(player, bank, now, includeTimedBoost)
	now = tonumber(now) or os.time()
	if (tonumber(bank.CycleStartedAt) or 0) <= 0 then
		return
	end
	local capAt = bank.CycleStartedAt + PIGGY_MAX_SECONDS
	local effectiveNow = math.min(now, capAt)
	local lastUpdate = tonumber(bank.LastUpdateAt) or bank.CycleStartedAt
	local elapsed = math.max(0, effectiveNow - lastUpdate)
	local totalValue = getPiggyBankTotalValue(bank)
	if elapsed > 0 and totalValue > 0 then
		bank.Accrued = math.max(0, tonumber(bank.Accrued) or 0)
		local treeBonus = CashUpgradeService and CashUpgradeService.GetUpgradeModifiers(player).PiggyRateBonus or 0
		local permanentMultiplier = (hasPiggyX3(player) and 3 or 1) * (hasVIP(player) and 1.5 or 1) * (1 + math.clamp(tonumber(treeBonus) or 0, 0, 0.6))
		local timedSeconds = 0
		if includeTimedBoost ~= false then
			local boostEndsAt = tonumber(player:GetAttribute("ShopPiggyX2EndAt")) or 0
			if boostEndsAt > lastUpdate then
				local timedUntil = math.min(effectiveNow, boostEndsAt)
				timedSeconds = math.clamp(timedUntil - lastUpdate, 0, elapsed)
			end
		end
		-- Временный x2 применяется только к отрезку, пока игрок онлайн и буст активен.
		-- Базовый постоянный x3 действует также на офлайн-доход.
		local effectiveSeconds = elapsed + timedSeconds
		bank.Accrued += totalValue * PIGGY_RATE_PER_HOUR * permanentMultiplier * (effectiveSeconds / 3600)
	end
	bank.LastUpdateAt = math.max(lastUpdate, effectiveNow)
end

local function serializeItemList(list)
	local result = {}
	for _, item in ipairs(list or {}) do
		if typeof(item) == "table" then
			local saved = {
				Uid = tostring(item.Uid or HttpService:GenerateGUID(false)),
				Name = tostring(item.Name or "Неизвестный предмет"),
				Rarity = tostring(item.Rarity or ""),
				BasePrice = tonumber(item.BasePrice) or 0,
				Price = tonumber(item.Price) or 0,
				WearId = tostring(item.WearId or "FT"),
				WearShort = tostring(item.WearShort or "FT"),
				WearName = tostring(item.WearName or "Field-Tested (FT)"),
				WearMultiplier = tonumber(item.WearMultiplier) or 1,
				MutationId = tostring(item.MutationId or "None"),
				MutationName = tostring(item.MutationName or ""),
				MutationMultiplier = tonumber(item.MutationMultiplier) or 1,
				CaseId = tostring(item.CaseId or ""),
				CaseName = tostring(item.CaseName or ""),
			}
			if typeof(item.WearColor) == "Color3" then
				saved.WearColor = {item.WearColor.R, item.WearColor.G, item.WearColor.B}
			elseif typeof(item.WearColor) == "table" then
				saved.WearColor = item.WearColor
			end
			if typeof(item.MutationColor) == "Color3" then
				saved.MutationColor = {item.MutationColor.R, item.MutationColor.G, item.MutationColor.B}
			elseif typeof(item.MutationColor) == "table" then
				saved.MutationColor = item.MutationColor
			end
			table.insert(result, saved)
		end
	end
	return result
end

local function deserializeItemList(list)
	local result = {}
	if typeof(list) ~= "table" then return result end
	for _, item in ipairs(list) do
		if typeof(item) == "table" then
			local restored = {}
			for key, value in pairs(item) do
				if key ~= "MutationColor" and key ~= "WearColor" then
					restored[key] = value
				end
			end
			local color = item.MutationColor
			if typeof(color) == "table" and #color >= 3 then
				restored.MutationColor = Color3.new(
					math.clamp(tonumber(color[1]) or 1, 0, 1),
					math.clamp(tonumber(color[2]) or 1, 0, 1),
					math.clamp(tonumber(color[3]) or 1, 0, 1)
				)
			end
			local wearColor = item.WearColor
			if typeof(wearColor) == "table" and #wearColor >= 3 then
				restored.WearColor = {
					math.clamp(tonumber(wearColor[1]) or 1, 0, 1),
					math.clamp(tonumber(wearColor[2]) or 1, 0, 1),
					math.clamp(tonumber(wearColor[3]) or 1, 0, 1),
				}
			end
			table.insert(result, restored)
		end
	end
	return result
end

local function serializePiggyBank(bank)
	bank = bank or makeDefaultPiggyBank()
	return {
		Items = serializeItemList(bank.Items),
		CycleStartedAt = math.max(0, math.floor(tonumber(bank.CycleStartedAt) or 0)),
		LastUpdateAt = math.max(0, math.floor(tonumber(bank.LastUpdateAt) or 0)),
		Accrued = math.max(0, tonumber(bank.Accrued) or 0),
	}
end

local function deserializePiggyBank(data)
	if typeof(data) ~= "table" then
		return makeDefaultPiggyBank()
	end
	local bank = {
		Items = deserializeItemList(data.Items),
		CycleStartedAt = math.max(0, math.floor(tonumber(data.CycleStartedAt) or 0)),
		LastUpdateAt = math.max(0, math.floor(tonumber(data.LastUpdateAt) or 0)),
		Accrued = math.max(0, tonumber(data.Accrued) or 0),
	}
	while #bank.Items > PIGGY_MAX_SLOTS do
		table.remove(bank.Items)
	end
	if bank.CycleStartedAt > 0 and bank.LastUpdateAt <= 0 then
		bank.LastUpdateAt = bank.CycleStartedAt
	end
	return bank
end

-- [FIX 20] Правильная проверка загрузки профиля: pcall возвращает
-- (статус, результат), а не сам результат. Раньше в переменную попадал
-- статус — то есть «загружено» было всегда true, даже когда CaseServer
-- ещё не поднял данные игрока.
local function isPlayerDataLoaded(player)
	if not player then return false end
	local ok, loaded = pcall(function()
		return PiggyBankBridge:Invoke("IsLoaded", player)
	end)
	return ok and loaded == true
end

local function buildPiggyBankState(player)
	-- До загрузки профиля НЕ создаём запись в playerPiggyBanks: иначе пустой
	-- банк мог бы уехать в сохранение вместо настоящего.
	local bank
	if isPlayerDataLoaded(player) then
		bank = getPiggyBank(player.UserId)
	else
		bank = makeDefaultPiggyBank()
	end
	local now = os.time()
	updatePiggyBank(player, bank, now)
	local totalValue = getPiggyBankTotalValue(bank)
	local remaining = 0
	if bank.CycleStartedAt > 0 then
		remaining = math.max(0, bank.CycleStartedAt + PIGGY_MAX_SECONDS - now)
	end
	return {
		Items = bank.Items,
		Slots = PIGGY_MAX_SLOTS,
		TotalValue = totalValue,
		Accrued = math.max(0, tonumber(bank.Accrued) or 0),
		Claimable = math.floor(math.max(0, tonumber(bank.Accrued) or 0)),
		IncomePerHour = totalValue * PIGGY_RATE_PER_HOUR * getPiggyRateMultiplier(player, true),
		RemainingSeconds = remaining,
		IsCapped = bank.CycleStartedAt > 0 and remaining <= 0,
		CycleStartedAt = bank.CycleStartedAt,
		Loaded = isPlayerDataLoaded(player),
	}
end

-- ══════════════════════════════════════════════════════════════════════════
--  [FIX 20] ГЕОМЕТРИЯ КОПИЛКИ — ОДНА НА СЕРВЕР И КЛИЕНТ
--  Раньше сервер сравнивал игрока с PrimaryPart.Position, а если его нет —
--  с захардкоженной PIGGY_BANK_POSITION (Vector3.new(-101, 300.2, -34)).
--  Клиент же рисовал круг по GetBoundingBox(). Любое расхождение (модель
--  без PrimaryPart, MeshPart вместо Model, крупная модель, деталь-«мусор»)
--  давало «клиент рядом → окно открылось», а сервер отвечал
--  «Подойди ближе к копилке во второй зоне.» и UI оставался пустым.
--  Теперь центр — самая крупная ВИДИМАЯ деталь (как в клиенте), радиус —
--  габарит модели, зажатый в [PIGGY_INTERACT_RADIUS, PIGGY_MAX_INTERACT_RADIUS].
-- ══════════════════════════════════════════════════════════════════════════
local PIGGY_GEOMETRY_REFRESH = 2        -- сек, как часто пересчитывать
local PIGGY_MAX_INTERACT_RADIUS = 60    -- потолок (защита от разлетевшихся деталей)
local PIGGY_VERTICAL_TOLERANCE = 26     -- по высоте: рост персонажа + запас

local piggyGeometry = {
	center = PIGGY_BANK_POSITION,
	radius = PIGGY_INTERACT_RADIUS,
	halfHeight = 6,
	hasModel = false,
}
local piggyGeometryClock = -math.huge
local piggyMissingWarned = false

local function isVisiblePiggyPart(part)
	return part:IsA("BasePart") and part.Transparency < 0.95
end

-- Самая крупная видимая деталь — тот же якорь, что и у надписи на клиенте.
local function findPiggyAnchorPart(object)
	if not object then return nil end
	if object:IsA("BasePart") then return object end
	if not object:IsA("Model") then return nil end
	local best, bestVolume = nil, -1
	for _, desc in ipairs(object:GetDescendants()) do
		if isVisiblePiggyPart(desc) then
			local volume = desc.Size.X * desc.Size.Y * desc.Size.Z
			if volume > bestVolume then
				best, bestVolume = desc, volume
			end
		end
	end
	return best or object.PrimaryPart or object:FindFirstChildWhichIsA("BasePart", true)
end

local function refreshPiggyGeometry(force)
	local nowClock = os.clock()
	if not force and (nowClock - piggyGeometryClock) < PIGGY_GEOMETRY_REFRESH then
		return piggyGeometry
	end
	piggyGeometryClock = nowClock

	local object = workspace:FindFirstChild(CUSTOM_PIGGY_MODEL_NAME)
	local anchor = findPiggyAnchorPart(object)
	if not anchor then
		piggyGeometry = {
			center = PIGGY_BANK_POSITION,
			radius = PIGGY_INTERACT_RADIUS,
			halfHeight = 6,
			hasModel = false,
		}
		if not piggyMissingWarned then
			piggyMissingWarned = true
			warn("[PiggyBankServer] Модель '" .. CUSTOM_PIGGY_MODEL_NAME
				.. "' не найдена — дистанция считается от PIGGY_BANK_POSITION "
				.. tostring(PIGGY_BANK_POSITION) .. ". Проверь имя модели в workspace.")
		end
		return piggyGeometry
	end

	local center = anchor.Position
	local footprint, halfHeight = 0, anchor.Size.Y / 2
	local function consider(part)
		if not isVisiblePiggyPart(part) then return end
		local delta = part.Position - center
		local horizontal = Vector2.new(delta.X, delta.Z).Magnitude
			+ Vector2.new(part.Size.X, part.Size.Z).Magnitude / 2
		if horizontal > footprint then footprint = horizontal end
		local vertical = math.abs(delta.Y) + part.Size.Y / 2
		if vertical > halfHeight then halfHeight = vertical end
	end
	if object:IsA("BasePart") then
		consider(object)
	else
		for _, desc in ipairs(object:GetDescendants()) do consider(desc) end
	end

	local radius = math.clamp(footprint + 4, PIGGY_INTERACT_RADIUS, PIGGY_MAX_INTERACT_RADIUS)
	piggyGeometry = {
		center = center,
		radius = radius,
		halfHeight = math.max(4, halfHeight),
		hasModel = true,
	}
	piggyMissingWarned = false

	-- Публикуем геометрию в атрибутах модели: клиент строит круг ровно по ним,
	-- поэтому «клиент рядом, а сервер далеко» больше невозможно.
	if object then
		pcall(function()
			object:SetAttribute("PiggyInteractCenter", center)
			object:SetAttribute("PiggyInteractRadius", radius)
		end)
	end
	return piggyGeometry
end

local function getBankAnchorPosition()
	-- оставлено для совместимости: якорь = центр интерактивной зоны
	return refreshPiggyGeometry(false).center
end

-- Возвращает (рядом?, причина). Причина нужна, чтобы различать «не та зона»
-- и «далеко» — и чтобы писать это в Output.
local function isPlayerNearPiggyBank(player)
	if not player then return false, "no_player" end
	if (tonumber(player:GetAttribute("UnlockedZone")) or 1) < 2 then
		return false, "zone"
	end
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not root then return false, "no_root" end
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.Health <= 0 then return false, "dead" end

	local geometry = refreshPiggyGeometry(false)
	local delta = root.Position - geometry.center
	local horizontal = Vector2.new(delta.X, delta.Z).Magnitude
	if horizontal > geometry.radius then
		return false, "distance"
	end
	if math.abs(delta.Y) > geometry.halfHeight + PIGGY_VERTICAL_TOLERANCE then
		return false, "height"
	end
	return true, "ok"
end

local function attachPiggyBankToModel(model)
	-- [FIX 20] Копилка может быть MeshPart/Union/BasePart, а не только Model:
	-- раньше в этом случае не создавались ни ProximityPrompt, ни ZoneIndex,
	-- и открыть окно было нечем.
	if not model then return end
	if not (model:IsA("Model") or model:IsA("BasePart")) then return end
	if model:GetAttribute("PiggyBankAttached") == true then return end
	model:SetAttribute("PiggyBankAttached", true)

	local adornee
	if model:IsA("BasePart") then
		adornee = model
	else
		adornee = findPiggyAnchorPart(model) or model.PrimaryPart
		if adornee and not model.PrimaryPart then
			model.PrimaryPart = adornee
		end
	end
	if not adornee then
		model:SetAttribute("PiggyBankAttached", nil)
		return
	end

	model:SetAttribute("ZoneIndex", 2)

	local oldPrompt = adornee:FindFirstChild("OpenPiggyBankPrompt")
	if oldPrompt then oldPrompt:Destroy() end
	local oldBillboard = model:FindFirstChild("PiggyBankName")
	if oldBillboard then oldBillboard:Destroy() end

	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "OpenPiggyBankPrompt"
	prompt.ActionText = "Открыть копилку"
	prompt.ObjectText = "Копилка"
	prompt.KeyboardKeyCode = Enum.KeyCode.E
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = 12
	prompt.RequiresLineOfSight = false
	prompt.Parent = adornee
	prompt.Triggered:Connect(function(player)
		-- [FIX 20] Окно открывается по зоне; данные всё равно придут (Get не
		-- зависит от загрузки профиля), поэтому лишних «молчаливых» отказов нет.
		local near, reason = isPlayerNearPiggyBank(player)
		print(string.format(
			"[PiggyBank] prompt %s | UnlockedZone=%s | near=%s (%s)",
			player.Name,
			tostring(player:GetAttribute("UnlockedZone")),
			tostring(near),
			tostring(reason)
			))
		if (tonumber(player:GetAttribute("UnlockedZone")) or 1) >= 2 then
			PiggyBankOpenEvent:FireClient(player)
		end
	end)

	local billboard = Instance.new("BillboardGui")
	billboard.Name = "PiggyBankName"
	billboard.Adornee = adornee
	billboard.Size = UDim2.fromOffset(148, 36)
	billboard.StudsOffset = Vector3.new(0, 3.1, 0)
	billboard.AlwaysOnTop = false
	billboard.MaxDistance = 52
	billboard.Parent = model

	local box = Instance.new("Frame")
	box.Size = UDim2.fromScale(1, 1)
	box.BackgroundColor3 = Color3.fromRGB(16, 20, 30)
	box.BackgroundTransparency = 0.14
	box.BorderSizePixel = 0
	box.Parent = billboard

	local boxCorner = Instance.new("UICorner")
	boxCorner.CornerRadius = UDim.new(0, 10)
	boxCorner.Parent = box

	local boxStroke = Instance.new("UIStroke")
	boxStroke.Color = Color3.fromRGB(255, 205, 70)
	boxStroke.Thickness = 1.5
	boxStroke.Parent = box

	local coin = Instance.new("Frame")
	coin.AnchorPoint = Vector2.new(0, 0.5)
	coin.Position = UDim2.new(0, 8, 0.5, 0)
	coin.Size = UDim2.fromOffset(23, 23)
	coin.BackgroundColor3 = Color3.fromRGB(255, 208, 48)
	coin.BorderSizePixel = 0
	coin.Parent = box

	local coinCorner = Instance.new("UICorner")
	coinCorner.CornerRadius = UDim.new(1, 0)
	coinCorner.Parent = coin

	local coinStroke = Instance.new("UIStroke")
	coinStroke.Color = Color3.fromRGB(185, 120, 10)
	coinStroke.Thickness = 1.4
	coinStroke.Parent = coin

	local coinSymbol = Instance.new("TextLabel")
	coinSymbol.BackgroundTransparency = 1
	coinSymbol.Size = UDim2.fromScale(1, 1)
	coinSymbol.Font = Enum.Font.GothamBlack
	coinSymbol.Text = "$"
	coinSymbol.TextColor3 = Color3.fromRGB(130, 78, 0)
	coinSymbol.TextScaled = true
	coinSymbol.Parent = coin

	local title = Instance.new("TextLabel")
	title.BackgroundTransparency = 1
	title.Position = UDim2.fromOffset(37, 5)
	title.Size = UDim2.new(1, -43, 1, -10)
	title.Font = Enum.Font.GothamBlack
	title.Text = "КОПИЛКА"
	title.TextColor3 = Color3.fromRGB(255, 224, 102)
	title.TextScaled = true
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.Parent = box

	local textStroke = Instance.new("UIStroke")
	textStroke.Color = Color3.fromRGB(20, 14, 0)
	textStroke.Thickness = 1.5
	textStroke.Parent = title
end

local function setupCustomPiggyBank()
	local oldCow = workspace:FindFirstChild("PiggyBankCow")
	if oldCow then oldCow:Destroy() end
	local oldBomb = workspace:FindFirstChild("PiggyBankBomb")
	if oldBomb then oldBomb:Destroy() end

	local customModel = workspace:FindFirstChild(CUSTOM_PIGGY_MODEL_NAME)
	if customModel and (customModel:IsA("Model") or customModel:IsA("BasePart")) then
		attachPiggyBankToModel(customModel)
		refreshPiggyGeometry(true)
		return true
	end
	return false
end

-- [FIX 20] Если модель подгрузилась позже скрипта (StreamingEnabled,
-- создаётся другим скриптом) — дооснащаем её, а не «теряем» копилку.
if not setupCustomPiggyBank() then
	warn("[PiggyBankServer] Модель '" .. CUSTOM_PIGGY_MODEL_NAME .. "' пока не найдена — ждём её в workspace.")
	workspace.ChildAdded:Connect(function(child)
		if child.Name == CUSTOM_PIGGY_MODEL_NAME then
			task.wait(0.1)
			setupCustomPiggyBank()
			refreshPiggyGeometry(true)
		end
	end)
	task.spawn(function()
		for _ = 1, 30 do
			task.wait(2)
			if setupCustomPiggyBank() then
				refreshPiggyGeometry(true)
				break
			end
		end
	end)
end
refreshPiggyGeometry(true)

local function getPlayerInventory(player)
	local ok, inv = pcall(function()
		return PiggyBankBridge:Invoke("GetInventory", player)
	end)
	return ok and typeof(inv) == "table" and inv or {}
end

local function piggyResponse(player, success, message, nearOverride)
	-- [FIX 20] Полный снимок состояния уезжает ВСЕГДА — даже если действие
	-- отклонено. Раньше отказ возвращал только {Success, Message}, клиент не
	-- вызывал render(), и окно навсегда оставалось с «—» и пустыми списками.
	local near, nearReason
	if nearOverride == nil then
		near, nearReason = isPlayerNearPiggyBank(player)
	else
		near = nearOverride == true
		nearReason = near and "ok" or "distance"
	end
	return {
		Success = success == true,
		Message = message or "",
		Near = near == true,
		NearReason = tostring(nearReason or ""),
		ZoneOk = (tonumber(player and player:GetAttribute("UnlockedZone")) or 1) >= 2,
		Loaded = isPlayerDataLoaded(player),
		Bank = buildPiggyBankState(player),
		Inventory = getPlayerInventory(player),
	}
end

-- Регистрируем свой обработчик в shared-таблице (роутер ставит CaseServer).
-- Если CaseServer ещё не загрузился — сами ставим роутер, чтобы копилка
-- работала даже при обратном порядке загрузки скриптов.
_G.PiggyBridgeHandlers = _G.PiggyBridgeHandlers or {}

_G.PiggyBridgeHandlers.State = function(action, player, extra)
	if not player or not player.UserId then return nil end
	local userId = player.UserId
	if action == "Load" then
		local bank = deserializePiggyBank(extra)
		-- Офлайн-период начисляется только по постоянному множителю.
		-- Временный x2 будет продолжен после входа и не тратится офлайн.
		updatePiggyBank(player, bank, os.time(), false)
		playerPiggyBanks[userId] = bank
		return true
	elseif action == "Serialize" then
		local bank = getPiggyBank(userId)
		updatePiggyBank(player, bank, os.time())
		return serializePiggyBank(bank)
	elseif action == "TouchCycle" then
		local bank = getPiggyBank(userId)
		updatePiggyBank(player, bank, os.time())
		return true
	elseif action == "Cleanup" then
		playerPiggyBanks[userId] = nil
		piggyRequestTimes[userId] = nil
		return true
	end
	return nil
end

local function installPiggyBridgeRouter()
	if _G.PiggyBridgeRouterInstalled then return end
	_G.PiggyBridgeRouterInstalled = true
	PiggyBankBridge.OnInvoke = function(action, player, extra)
		if typeof(action) ~= "string" then return nil end
		local isState = (action == "Load" or action == "Serialize" or action == "TouchCycle" or action == "Cleanup")
		local handler = isState and _G.PiggyBridgeHandlers.State or _G.PiggyBridgeHandlers.Owner
		if not handler then return nil end
		local ok, res = pcall(handler, action, player, extra)
		if ok then return res end
		warn("[PiggyBridge] handler error (" .. tostring(action) .. "): " .. tostring(res))
		return nil
	end
end

installPiggyBridgeRouter()

PiggyBankRequest.OnServerInvoke = function(player, action, itemUid)
	if not player or not player.UserId then return nil end
	if typeof(action) ~= "string" then return nil end

	local loaded = isPlayerDataLoaded(player)
	local near, nearReason = isPlayerNearPiggyBank(player)

	-- [FIX 20] Get — это чтение СВОЕГО банка. Оно не зависит ни от дистанции,
	-- ни от зоны, ни от готовности профиля: окно всегда получает Bank и
	-- Inventory, поэтому списки и цифры заполняются при любом раскладе.
	if action == "Get" then
		if not loaded then
			return piggyResponse(player, false, "Данные профиля ещё загружаются…", near)
		end
		return piggyResponse(player, true, "", near)
	end

	if not loaded then
		return piggyResponse(player, false, "Данные ещё загружаются.", near)
	end

	-- Действия (положить/забрать/собрать доход) по-прежнему требуют быть рядом.
	if not near then
		local message = (nearReason == "zone")
			and "Копилка доступна со второй зоны."
			or "Подойди ближе к копилке во второй зоне."
		print(string.format("[PiggyBank] %s: отказ (%s) для %s", tostring(action), tostring(nearReason), player.Name))
		return piggyResponse(player, false, message, false)
	end

	local nowClock = os.clock()
	local lastRequest = piggyRequestTimes[player.UserId]
	if lastRequest and nowClock - lastRequest < 0.12 then
		return piggyResponse(player, false, "Не так быстро!", true)
	end
	piggyRequestTimes[player.UserId] = nowClock

	local bank = getPiggyBank(player.UserId)
	local now = os.time()
	updatePiggyBank(player, bank, now)

	if action == "Get" then
		return piggyResponse(player, true, "Копилка загружена.")
	elseif action == "Deposit" then
		if typeof(itemUid) ~= "string" then
			return piggyResponse(player, false, "Не удалось найти скин.")
		end
		if #bank.Items >= PIGGY_MAX_SLOTS then
			return piggyResponse(player, false, "Все 6 мест заняты.")
		end
		if bank.CycleStartedAt > 0 and now >= bank.CycleStartedAt + PIGGY_MAX_SECONDS then
			if #bank.Items > 0 then
				return piggyResponse(player, false, "Сначала выведи накопленную прибыль — начнётся новый цикл.")
			end
			bank.CycleStartedAt = now
			bank.LastUpdateAt = now
		end

		local removed = PiggyBankBridge:Invoke("RemoveItemByUid", player, itemUid)
		if typeof(removed) ~= "table" then
			return piggyResponse(player, false, "Этого скина уже нет в инвентаре.")
		end

		table.insert(bank.Items, removed)
		if bank.CycleStartedAt <= 0 then
			bank.CycleStartedAt = now
			bank.LastUpdateAt = now
		end
		PiggyBankBridge:Invoke("MarkDirty", player)
		return piggyResponse(player, true, "Скин положен в копилку!")
	elseif action == "Withdraw" then
		if typeof(itemUid) ~= "string" then
			return piggyResponse(player, false, "Не удалось найти скин.")
		end
		for index, item in ipairs(bank.Items) do
			if item.Uid == itemUid then
				table.remove(bank.Items, index)
				PiggyBankBridge:Invoke("AddItem", player, item)
				if #bank.Items == 0 and (tonumber(bank.Accrued) or 0) <= 0 then
					bank.CycleStartedAt = 0
					bank.LastUpdateAt = 0
				end
				PiggyBankBridge:Invoke("MarkDirty", player)
				return piggyResponse(player, true, "Скин возвращён в инвентарь. Прибыль сохранена.")
			end
		end
		return piggyResponse(player, false, "Этот скин не найден в копилке.")
	elseif action == "Collect" then
		local amount = math.floor(math.max(0, tonumber(bank.Accrued) or 0))
		if amount < 1 then
			return piggyResponse(player, false, "Пока нет прибыли для вывода. Подожди немного.")
		end
		PiggyBankBridge:Invoke("AddMoney", player, amount)
		bank.Accrued = 0
		if #bank.Items > 0 then
			bank.CycleStartedAt = now
			bank.LastUpdateAt = now
		else
			bank.CycleStartedAt = 0
			bank.LastUpdateAt = 0
		end
		PiggyBankBridge:Invoke("MarkDirty", player)
		local engHook = ServerStorage:FindFirstChild("EngagementHook")
		if engHook and engHook:IsA("BindableEvent") then
			engHook:Fire("PiggyCollect", player, 1)
		end
		return piggyResponse(player, true, "Выведено " .. tostring(amount) .. "$! Новый цикл запущен.")
	end

	return piggyResponse(player, false, "Неизвестное действие.")
end

-- Чистим банк с ЗАДЕРЖКОЙ: CaseServer при выходе игрока сохраняет профиль,
-- а для этого он зовёт PiggyBankBridge "Serialize". Если обнулить
-- playerPiggyBanks сразу — Serialize вернёт пустой банк, и предметы
-- в копилке теряются при перезаходе. Ждём 3 секунды, затем чистим,
-- если CaseServer не успел (Cleanup вызывается им же и чистит раньше).
Players.PlayerRemoving:Connect(function(player)
	local uid = player.UserId
	-- Запоминаем ИМЕННО этот объект банка: если игрок успеет перезайти
	-- за эти 3 секунды, в playerPiggyBanks[uid] будет уже другой объект,
	-- и мы его НЕ тронем.
	local captured = playerPiggyBanks[uid]
	task.delay(3, function()
		if captured ~= nil and playerPiggyBanks[uid] == captured then
			playerPiggyBanks[uid] = nil
		end
		piggyRequestTimes[uid] = nil
	end)
end)