local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Config = require(ReplicatedStorage:WaitForChild("MutationConfig"))

local MutationService = {}
local random = Random.new()

local BASE_NO_MUTATION_WEIGHT = (function()
	local sum = 0
	for _, mutation in ipairs(Config.Mutations or {}) do
		sum += math.max(0, tonumber(mutation.Chance) or 0)
	end
	return math.max(0, (tonumber(Config.RollRange) or 100000) - sum)
end)()

-- [ECONOMY 3] Удача мутаций считается по той же кривой с убывающей отдачей,
-- что и шансы кейсов: «сырые» ×1000 превращаются в ×2.35 максимум.
local EconomyConfig
do
	local module = ReplicatedStorage:FindFirstChild("EconomyConfig")
	if module and module:IsA("ModuleScript") then
		local ok, result = pcall(require, module)
		if ok and typeof(result) == "table" then
			EconomyConfig = result
		end
	end
end

local LUCK_POWER = (EconomyConfig and tonumber(EconomyConfig.MutationLuckPower)) or (tonumber(Config.LuckPower) or 0.2)
local ADMIN_LUCK_POWER = 0.45
local MAX_BOOST = (EconomyConfig and tonumber(EconomyConfig.MaxGlobalMutationBoost)) or (tonumber(Config.MaxGlobalBoost) or 3)

local function safeLuck(value, bypassSoftCap)
	value = tonumber(value) or 1
	if value ~= value or value == math.huge or value == -math.huge then
		return 1
	end
	if bypassSoftCap then
		local maxRaw = (EconomyConfig and EconomyConfig.Luck and tonumber(EconomyConfig.Luck.MaxRaw)) or 1000
		return math.clamp(value, 0.5, maxRaw)
	end
	if EconomyConfig and EconomyConfig.EffectiveLuck then
		return EconomyConfig.EffectiveLuck(value)
	end
	return math.clamp(value, 0.5, 1000)
end

-- [ECONOMY 3] Раньше здесь были степени 0.5…1.5: при удаче ×1000 редкая
-- мутация «Неопознанная» (×15) выпадала в 31% роллов. Теперь сила удачи
-- общая и маленькая (LUCK_POWER = 0.2), а редкие мутации остаются редкими.

function MutationService.Roll(luckMultiplier, bypassSoftCap, extraMult)
	local luck = safeLuck(luckMultiplier, bypassSoftCap)
	local globalMutationBoost = tonumber(ReplicatedStorage:GetAttribute("GlobalMutationBoost")) or 1
	local boostEndsAt = tonumber(ReplicatedStorage:GetAttribute("GlobalMutationBoostEndsAt")) or 0
	if boostEndsAt <= os.time() then
		globalMutationBoost = 1
	end
	-- [ECONOMY 3] Потолок ивентового буста: было до ×100 (мутации выпадали
	-- почти всегда), стало MAX_BOOST (по умолчанию ×3).
	globalMutationBoost = math.clamp(globalMutationBoost, 1, MAX_BOOST)

	local totalChance = 0
	local weightedMutations = {}

	for index, mutation in ipairs(Config.Mutations) do
		local baseChance = math.max(0, tonumber(mutation.Chance) or 0)
		local power = bypassSoftCap and ADMIN_LUCK_POWER or LUCK_POWER
		local safeExtra = math.clamp(tonumber(extraMult) or 1, 1, 10)
		local adjustedChance = baseChance * (luck ^ power) * globalMutationBoost * safeExtra
		totalChance += adjustedChance
		table.insert(weightedMutations, {
			Mutation = mutation,
			Chance = adjustedChance,
		})
	end

	local totalWeight = BASE_NO_MUTATION_WEIGHT + totalChance
	if totalWeight <= 0 then
		return nil
	end

	local roll = random:NextNumber(0, totalWeight)
	local current = 0

	for index = #weightedMutations, 1, -1 do
		local entry = weightedMutations[index]
		current += entry.Chance
		if roll < current then
			return entry.Mutation
		end
	end

	return nil
end

function MutationService.Apply(item, luckMultiplier, bypassSoftCap, extraMult)
	local mutation = MutationService.Roll(luckMultiplier, bypassSoftCap, extraMult)
	local result = {}

	for key, value in pairs(item) do
		result[key] = value
	end

	result.BasePrice = item.Price
	result.Price = item.Price
	result.MutationId = "None"
	result.MutationName = ""
	result.MutationMultiplier = 1
	result.MutationColor = nil

	if mutation then
		result.MutationId = mutation.Id
		result.MutationName = mutation.Name
		result.MutationMultiplier = mutation.Multiplier
		result.MutationColor = mutation.Color
		result.Price = item.Price * mutation.Multiplier
	end

	return result
end

return MutationService