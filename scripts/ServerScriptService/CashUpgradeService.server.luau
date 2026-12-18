--[[
	CashUpgradeService.luau (ServerScriptService > ModuleScript)
	Только серверное состояние/расчёт бонусов денежной ветки.
	Запись профиля остаётся в CaseServer (общий профиль игроков).
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Config = require(ReplicatedStorage:WaitForChild("CashUpgradeTreeConfig"))

local Service = {}
local levelsByUserId = {}

local function safeUserId(playerOrUserId)
	if typeof(playerOrUserId) == "Instance" and playerOrUserId:IsA("Player") then
		return playerOrUserId.UserId
	end
	local id = tonumber(playerOrUserId)
	if id and id == id and id > 0 and id % 1 == 0 then return id end
	return nil
end

function Service.SanitizeLevels(raw)
	local clean = {}
	if typeof(raw) ~= "table" then return clean end
	for _, node in ipairs(Config.Nodes) do
		local value = raw[node.Id]
		if typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge then
			local level = math.clamp(math.floor(value), 0, node.MaxLevel)
			if level > 0 then clean[node.Id] = level end
		end
	end
	return clean
end

function Service.LoadLevels(playerOrUserId, raw)
	local userId = safeUserId(playerOrUserId)
	if not userId then return {} end
	local clean = Service.SanitizeLevels(raw)
	levelsByUserId[userId] = clean
	return table.clone(clean)
end

function Service.SetLevels(playerOrUserId, raw)
	local userId = safeUserId(playerOrUserId)
	if not userId then return false end
	levelsByUserId[userId] = Service.SanitizeLevels(raw)
	return true
end

function Service.GetLevels(playerOrUserId)
	local userId = safeUserId(playerOrUserId)
	return userId and table.clone(levelsByUserId[userId] or {}) or {}
end

function Service.GetLevel(playerOrUserId, nodeId)
	local userId = safeUserId(playerOrUserId)
	if not userId or not Config.NodeById[nodeId] then return 0 end
	return math.max(0, math.floor(tonumber((levelsByUserId[userId] or {})[nodeId]) or 0))
end

function Service.SetLevel(playerOrUserId, nodeId, level)
	local userId = safeUserId(playerOrUserId)
	local node = Config.NodeById[nodeId]
	if not userId or not node or typeof(level) ~= "number" or level % 1 ~= 0 then return false end
	local cleanLevel = math.clamp(level, 0, node.MaxLevel)
	levelsByUserId[userId] = levelsByUserId[userId] or {}
	if cleanLevel == 0 then
		levelsByUserId[userId][nodeId] = nil
	else
		levelsByUserId[userId][nodeId] = cleanLevel
	end
	return true
end

function Service.HasPrerequisites(playerOrUserId, node)
	if typeof(node) ~= "table" then return false end
	for _, requirement in ipairs(node.Prerequisites or {}) do
		local requiredNode = Config.NodeById[requirement.Id]
		local requiredLevel = math.max(1, math.floor(tonumber(requirement.Level) or 1))
		if not requiredNode or Service.GetLevel(playerOrUserId, requirement.Id) < requiredLevel then
			return false
		end
	end
	return true
end

function Service.GetPrice(nodeOrId, currentLevel)
	local node = typeof(nodeOrId) == "table" and nodeOrId or Config.NodeById[nodeOrId]
	if not node then return nil end
	local level = math.max(0, math.floor(tonumber(currentLevel) or 0))
	if level >= node.MaxLevel then return nil end
	local cost = (tonumber(node.BaseCost) or 0) * ((tonumber(node.CostMultiplier) or 1) ^ level)
	if cost ~= cost or cost == math.huge or cost < 0 then return nil end
	return math.max(1, math.floor(cost + 0.5))
end

function Service.GetUpgradeModifiers(playerOrUserId)
	local levels = Service.GetLevels(playerOrUserId)
	local result = {
		SpinTimeMultiplier = 1,
		MaxOpenBonus = 0,
		AutoOpenIntervalMultiplier = 1,
		BonusSpinChance = 0,
		ComboCashbackPerStack = 0,
		SaleMultiplier = 1,
		HighTierSaleBonus = 0,
		CaseDiscount = 0,
		OpeningCashback = 0,
		PiggyRateBonus = 0,
		RareWeightMultiplier = 1,
		MutationChanceMultiplier = 1,
		UpgraderDiscount = 0,
		UltraChanceMultiplier = 1,
	}

	for _, node in ipairs(Config.Nodes) do
		local level = levels[node.Id] or 0
		if level > 0 then
			if node.EffectType == "Capstone" then
				local effects = node.EffectPerLevel or {}
				for effectName, value in pairs(effects) do
					local amount = (tonumber(value) or 0) * level
					if effectName == "RareWeightBonus" then
						result.RareWeightMultiplier += amount
					elseif effectName == "MutationChanceBonus" then
						result.MutationChanceMultiplier += amount
					elseif effectName == "UltraChanceBonus" then
						result.UltraChanceMultiplier += amount
					elseif effectName == "SpinSpeed" then
						result.SpinTimeMultiplier -= amount
					elseif effectName == "AutoIntervalReduction" then
						result.AutoOpenIntervalMultiplier -= amount
					elseif result[effectName] ~= nil then
						result[effectName] += amount
					end
				end
			elseif node.EffectType == "SpinSpeed" then result.SpinTimeMultiplier -= node.EffectPerLevel * level
			elseif node.EffectType == "MaxOpenBonus" then result.MaxOpenBonus += node.EffectPerLevel * level
			elseif node.EffectType == "AutoIntervalReduction" then result.AutoOpenIntervalMultiplier -= node.EffectPerLevel * level
			elseif node.EffectType == "BonusSpinChance" then result.BonusSpinChance += node.EffectPerLevel * level
			elseif node.EffectType == "ComboCashbackPerStack" then result.ComboCashbackPerStack += node.EffectPerLevel * level
			elseif node.EffectType == "SaleMultiplier" then result.SaleMultiplier += node.EffectPerLevel * level
			elseif node.EffectType == "HighTierSaleBonus" then result.HighTierSaleBonus += node.EffectPerLevel * level
			elseif node.EffectType == "CaseDiscount" then result.CaseDiscount += node.EffectPerLevel * level
			elseif node.EffectType == "OpeningCashback" then result.OpeningCashback += node.EffectPerLevel * level
			elseif node.EffectType == "PiggyRateBonus" then result.PiggyRateBonus += node.EffectPerLevel * level
			elseif node.EffectType == "RareWeightBonus" then result.RareWeightMultiplier += node.EffectPerLevel * level
			elseif node.EffectType == "MutationChanceBonus" then result.MutationChanceMultiplier += node.EffectPerLevel * level
			elseif node.EffectType == "UpgraderDiscount" then result.UpgraderDiscount += node.EffectPerLevel * level
			elseif node.EffectType == "UltraChanceBonus" then result.UltraChanceMultiplier += node.EffectPerLevel * level
			end
		end
	end

	result.SpinTimeMultiplier = math.clamp(result.SpinTimeMultiplier, 0.58, 1)
	result.MaxOpenBonus = math.clamp(math.floor(result.MaxOpenBonus), 0, 4)
	result.AutoOpenIntervalMultiplier = math.clamp(result.AutoOpenIntervalMultiplier, 0.68, 1)
	result.BonusSpinChance = math.clamp(result.BonusSpinChance, 0, 0.16)
	result.ComboCashbackPerStack = math.clamp(result.ComboCashbackPerStack, 0, 0.06)
	result.SaleMultiplier = math.clamp(result.SaleMultiplier, 1, 1.5)
	result.HighTierSaleBonus = math.clamp(result.HighTierSaleBonus, 0, 0.65)
	result.CaseDiscount = math.clamp(result.CaseDiscount, 0, 0.20)
	result.OpeningCashback = math.clamp(result.OpeningCashback, 0, 0.15)
	result.PiggyRateBonus = math.clamp(result.PiggyRateBonus, 0, 0.60)
	result.RareWeightMultiplier = math.clamp(result.RareWeightMultiplier, 1, 1.35)
	result.MutationChanceMultiplier = math.clamp(result.MutationChanceMultiplier, 1, 1.5)
	result.UpgraderDiscount = math.clamp(result.UpgraderDiscount, 0, 0.25)
	result.UltraChanceMultiplier = math.clamp(result.UltraChanceMultiplier, 1, 1.15)
	return result
end

function Service.ClearUser(playerOrUserId)
	local userId = safeUserId(playerOrUserId)
	if userId then levelsByUserId[userId] = nil end
end

return Service