local ContractsConfig = {}

ContractsConfig.DailySlotsCount = 3

-- Базовые награды 7-дневного цикла (дополнительно масштабируются по прогрессии игрока)
ContractsConfig.StreakRewards = {
	{ Day = 1, Money = 250,   Crystals = 2,  Label = "250$ + 2 ♦" },
	{ Day = 2, Money = 600,   Crystals = 4,  Label = "600$ + 4 ♦" },
	{ Day = 3, Money = 1500,  Crystals = 6,  Label = "1 500$ + 6 ♦" },
	{ Day = 4, Money = 3500,  Crystals = 10, Label = "3 500$ + 10 ♦" },
	{ Day = 5, Money = 8000,  Crystals = 15, Label = "8 000$ + 15 ♦" },
	{ Day = 6, Money = 18000, Crystals = 22, Label = "18 000$ + 22 ♦" },
	{ Day = 7, Money = 45000, Crystals = 35, Label = "45 000$ + 35 ♦" },
}

-- Пул контрактов (выбираются DailySlotsCount разных на каждый день)
ContractsConfig.ContractPool = {
	{
		Id = "OpenCases_10",
		Title = "Разминка",
		Description = "Открой 10 любых кейсов",
		GoalType = "OpenCase",
		Target = 10,
		RewardMoney = 450,
		RewardCrystals = 3,
	},
	{
		Id = "OpenCases_35",
		Title = "Серьёзный заход",
		Description = "Открой 35 любых кейсов",
		GoalType = "OpenCase",
		Target = 35,
		RewardMoney = 2200,
		RewardCrystals = 8,
	},
	{
		Id = "OpenCases_80",
		Title = "Марафон открытий",
		Description = "Открой 80 любых кейсов за день",
		GoalType = "OpenCase",
		Target = 80,
		RewardMoney = 6500,
		RewardCrystals = 15,
	},
	{
		Id = "CatchMutation_1",
		Title = "Охотник за аномалией",
		Description = "Выбей 1 предмет с любой мутацией",
		GoalType = "CatchMutation",
		Target = 1,
		RewardMoney = 1200,
		RewardCrystals = 6,
	},
	{
		Id = "CatchMutation_3",
		Title = "Коллекционер мутаций",
		Description = "Выбей 3 предмета с мутацией за день",
		GoalType = "CatchMutation",
		Target = 3,
		RewardMoney = 5000,
		RewardCrystals = 16,
	},
	{
		Id = "CatchRare_2",
		Title = "На гребне удачи",
		Description = "Выбей 2 предмета редкости «Тайное» или выше",
		GoalType = "CatchHighRarity",
		Target = 2,
		RewardMoney = 3200,
		RewardCrystals = 12,
	},
	{
		Id = "SellItems_8",
		Title = "Оборот капитала",
		Description = "Продай 8 предметов из инвентаря",
		GoalType = "SellItem",
		Target = 8,
		RewardMoney = 700,
		RewardCrystals = 4,
	},
	{
		Id = "SellItems_25",
		Title = "Крупный сбыт",
		Description = "Продай 25 предметов из инвентаря",
		GoalType = "SellItem",
		Target = 25,
		RewardMoney = 2600,
		RewardCrystals = 9,
	},
	{
		Id = "ClickEarn_40",
		Title = "Быстрые пальцы",
		Description = "Нажми кнопку заработка 40 раз",
		GoalType = "EarnClick",
		Target = 40,
		RewardMoney = 500,
		RewardCrystals = 3,
	},
	{
		Id = "ClickEarn_120",
		Title = "Турбо-клик",
		Description = "Нажми кнопку заработка 120 раз",
		GoalType = "EarnClick",
		Target = 120,
		RewardMoney = 1800,
		RewardCrystals = 7,
	},
}

function ContractsConfig.GetContractById(id)
	for _, c in ipairs(ContractsConfig.ContractPool) do
		if c.Id == id then
			return c
		end
	end
	return nil
end

return ContractsConfig