--[[
	MutationConfig.lua
	Тип: ModuleScript
	Где лежит: ReplicatedStorage > MutationConfig

	[ECONOMY 2] Все шансы и множители мутаций теперь живут в
	EconomyConfig (ReplicatedStorage > EconomyConfig), чтобы баланс крутился
	в одном месте. Этот модуль оставлен ради совместимости: MutationService
	и другие скрипты продолжают читать MutationConfig.RollRange / .Mutations.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local MutationConfig = {}

local EconomyConfig
do
	local module = ReplicatedStorage:FindFirstChild("EconomyConfig")
	if module and module:IsA("ModuleScript") then
		local ok, result = pcall(require, module)
		if ok and typeof(result) == "table" then
			EconomyConfig = result
		else
			warn("[MutationConfig] EconomyConfig не загрузился: " .. tostring(result))
		end
	end
end

-- Аварийный набор (совпадает с EconomyConfig): если модуля нет, мутации
-- работают по старым правилам, но игра не падает.
local FALLBACK_ROLL_RANGE = 100000
local FALLBACK_MUTATIONS = {
	{ Id = "Dark", Name = "Тёмная", Multiplier = 2, Chance = 1200, Color = Color3.fromRGB(100, 100, 120) },
	{ Id = "Light", Name = "Светлая", Multiplier = 3, Chance = 300, Color = Color3.fromRGB(220, 240, 255) },
	{ Id = "Holy", Name = "Святая", Multiplier = 5, Chance = 60, Color = Color3.fromRGB(255, 220, 100) },
	{ Id = "Impulsive", Name = "Импульсивная", Multiplier = 7, Chance = 12, Color = Color3.fromRGB(255, 90, 50) },
	{ Id = "Rainbow", Name = "Радужная", Multiplier = 10, Chance = 2, Color = Color3.fromRGB(200, 80, 255) },
	{ Id = "Unknown", Name = "Неопознанная", Multiplier = 15, Chance = 0.5, Color = Color3.fromRGB(80, 255, 220) },
}

MutationConfig.RollRange = (EconomyConfig and tonumber(EconomyConfig.MutationRollRange)) or FALLBACK_ROLL_RANGE
MutationConfig.Mutations = (EconomyConfig and EconomyConfig.Mutations) or FALLBACK_MUTATIONS

-- [ECONOMY 2] Кривая удачи для мутаций (убывающая отдача) и потолок буста
MutationConfig.LuckPower = (EconomyConfig and tonumber(EconomyConfig.MutationLuckPower)) or 0.2
MutationConfig.MaxGlobalBoost = (EconomyConfig and tonumber(EconomyConfig.MaxGlobalMutationBoost)) or 3

return MutationConfig
