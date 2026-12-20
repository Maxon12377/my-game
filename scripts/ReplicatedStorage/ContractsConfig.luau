local ContractsConfig = {}

-- Контрактов в день: по сложности (лёгкие / средние / сложные). Всего 5.
ContractsConfig.DailySlots = { "Easy", "Easy", "Medium", "Medium", "Hard" }
ContractsConfig.DailySlotsCount = #ContractsConfig.DailySlots

-- Бонус за выполнение и получение ВСЕХ контрактов дня (масштабируется по прогрессии игрока)
ContractsConfig.AllClearBonus = { Money = 5000, Crystals = 20 }

-- Замена контракта: стоимость в кристаллах (одна замена на контракт в день)
ContractsConfig.RerollCost = 10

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

-- Пул контрактов. Difficulty: Easy / Medium / Hard.
-- Используются только GoalType, которые игра уже считает: OpenCase, EarnClick, SellItem,
-- CatchMutation, CatchHighRarity (CaseServer), PiggyCollect (PiggyBankServer), UpgraderStart (UpgraderFactoryScript).
ContractsConfig.ContractPool = {
	{ Id = "OpenCases_10", Title = "Разминка", Description = "Открой 10 любых кейсов", GoalType = "OpenCase", Target = 10, RewardMoney = 450, RewardCrystals = 3, Difficulty = "Easy" },
	{ Id = "OpenCases_20", Title = "Тёплый старт", Description = "Открой 20 любых кейсов", GoalType = "OpenCase", Target = 20, RewardMoney = 900, RewardCrystals = 4, Difficulty = "Easy" },
	{ Id = "ClickEarn_40", Title = "Быстрые пальцы", Description = "Нажми кнопку заработка 40 раз", GoalType = "EarnClick", Target = 40, RewardMoney = 500, RewardCrystals = 3, Difficulty = "Easy" },
	{ Id = "ClickEarn_70", Title = "Лёгкая разминка", Description = "Нажми кнопку заработка 70 раз", GoalType = "EarnClick", Target = 70, RewardMoney = 800, RewardCrystals = 4, Difficulty = "Easy" },
	{ Id = "SellItems_5", Title = "Быстрая распродажа", Description = "Продай 5 предметов из инвентаря", GoalType = "SellItem", Target = 5, RewardMoney = 450, RewardCrystals = 3, Difficulty = "Easy" },
	{ Id = "SellItems_8", Title = "Оборот капитала", Description = "Продай 8 предметов из инвентаря", GoalType = "SellItem", Target = 8, RewardMoney = 700, RewardCrystals = 4, Difficulty = "Easy" },
	{ Id = "PiggyCollect_1", Title = "Сбор с Копилки", Description = "Собери прибыль с Копилки 1 раз", GoalType = "PiggyCollect", Target = 1, RewardMoney = 600, RewardCrystals = 4, Difficulty = "Easy" },
	{ Id = "UpgraderStart_1", Title = "Работа на заводе", Description = "Запусти 1 апгрейд скина", GoalType = "UpgraderStart", Target = 1, RewardMoney = 900, RewardCrystals = 5, Difficulty = "Easy" },
	{ Id = "OpenCases_35", Title = "Серьёзный заход", Description = "Открой 35 любых кейсов", GoalType = "OpenCase", Target = 35, RewardMoney = 2200, RewardCrystals = 8, Difficulty = "Medium" },
	{ Id = "OpenCases_50", Title = "Рабочая смена", Description = "Открой 50 любых кейсов", GoalType = "OpenCase", Target = 50, RewardMoney = 3500, RewardCrystals = 11, Difficulty = "Medium" },
	{ Id = "ClickEarn_120", Title = "Турбо-клик", Description = "Нажми кнопку заработка 120 раз", GoalType = "EarnClick", Target = 120, RewardMoney = 1800, RewardCrystals = 7, Difficulty = "Medium" },
	{ Id = "ClickEarn_200", Title = "Железные пальцы", Description = "Нажми кнопку заработка 200 раз", GoalType = "EarnClick", Target = 200, RewardMoney = 3000, RewardCrystals = 10, Difficulty = "Medium" },
	{ Id = "SellItems_25", Title = "Крупный сбыт", Description = "Продай 25 предметов из инвентаря", GoalType = "SellItem", Target = 25, RewardMoney = 2600, RewardCrystals = 9, Difficulty = "Medium" },
	{ Id = "SellItems_40", Title = "Торговый день", Description = "Продай 40 предметов из инвентаря", GoalType = "SellItem", Target = 40, RewardMoney = 3800, RewardCrystals = 11, Difficulty = "Medium" },
	{ Id = "CatchMutation_1", Title = "Охотник за аномалией", Description = "Выбей 1 предмет с любой мутацией", GoalType = "CatchMutation", Target = 1, RewardMoney = 1200, RewardCrystals = 6, Difficulty = "Medium" },
	{ Id = "CatchMutation_2", Title = "Мутант-хантер", Description = "Выбей 2 предмета с мутацией", GoalType = "CatchMutation", Target = 2, RewardMoney = 3000, RewardCrystals = 11, Difficulty = "Medium" },
	{ Id = "CatchRare_1", Title = "Редкая находка", Description = "Выбей 1 предмет редкости «Тайное» или выше", GoalType = "CatchHighRarity", Target = 1, RewardMoney = 1800, RewardCrystals = 8, Difficulty = "Medium" },
	{ Id = "OpenCases_80", Title = "Марафон открытий", Description = "Открой 80 любых кейсов за день", GoalType = "OpenCase", Target = 80, RewardMoney = 6500, RewardCrystals = 15, Difficulty = "Hard" },
	{ Id = "OpenCases_120", Title = "Кейсовый король", Description = "Открой 120 любых кейсов за день", GoalType = "OpenCase", Target = 120, RewardMoney = 11000, RewardCrystals = 22, Difficulty = "Hard" },
	{ Id = "ClickEarn_300", Title = "Неутомимый", Description = "Нажми кнопку заработка 300 раз", GoalType = "EarnClick", Target = 300, RewardMoney = 5500, RewardCrystals = 16, Difficulty = "Hard" },
	{ Id = "SellItems_60", Title = "Торговый магнат", Description = "Продай 60 предметов из инвентаря", GoalType = "SellItem", Target = 60, RewardMoney = 7000, RewardCrystals = 18, Difficulty = "Hard" },
	{ Id = "CatchMutation_3", Title = "Коллекционер мутаций", Description = "Выбей 3 предмета с мутацией за день", GoalType = "CatchMutation", Target = 3, RewardMoney = 5000, RewardCrystals = 16, Difficulty = "Hard" },
	{ Id = "CatchMutation_5", Title = "Охота на аномалии", Description = "Выбей 5 предметов с мутацией за день", GoalType = "CatchMutation", Target = 5, RewardMoney = 9000, RewardCrystals = 24, Difficulty = "Hard" },
	{ Id = "CatchRare_2", Title = "На гребне удачи", Description = "Выбей 2 предмета редкости «Тайное» или выше", GoalType = "CatchHighRarity", Target = 2, RewardMoney = 3200, RewardCrystals = 12, Difficulty = "Hard" },
	{ Id = "CatchRare_4", Title = "Гроза редких", Description = "Выбей 4 предмета редкости «Тайное» или выше", GoalType = "CatchHighRarity", Target = 4, RewardMoney = 8500, RewardCrystals = 25, Difficulty = "Hard" },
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