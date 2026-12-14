local LiveEventsConfig = {}

LiveEventsConfig.EventIntervalSeconds = 25 * 60 -- новое событие каждые 25 минут
LiveEventsConfig.DefaultDurationSeconds = 6 * 60 -- длится 6 минут

LiveEventsConfig.Events = {
	{
		Id = "MutationSurge",
		Name = "⚡ ВСПЛЕСК МУТАЦИЙ",
		Description = "Шанс на мутации и редкие проки увеличен в 2 раза!",
		AccentColor = Color3.fromRGB(205, 95, 255),
		Duration = 360,
		ServerLuckMultiplier = 2.0,
		-- [FIX 2] Раньше множителя мутаций не было вообще: описание обещало
		-- «шанс на мутации ×2», а сервер и HUD оставляли ×1.
		MutationMultiplier = 2.0,
		CaseDiscount = 0,
		ClickMultiplier = 1,
	},
	{
		Id = "GoldenHour",
		Name = "👑 ЗОЛОТОЙ ЧАС",
		Description = "Удача сервера +65%!",
		AccentColor = Color3.fromRGB(255, 210, 65),
		Duration = 420,
		ServerLuckMultiplier = 1.65,
		CaseDiscount = 0,
		ClickMultiplier = 1.5,
	},
	{
		Id = "BlackMarketSale",
		Name = "🔥 СКИДКА НА ВСЕ КЕЙСЫ −20%",
		Description = "Все денежные кейсы дешевле на 20%! Лови момент!",
		AccentColor = Color3.fromRGB(255, 90, 75),
		Duration = 300,
		ServerLuckMultiplier = 1.15,
		CaseDiscount = 0.20,
		ClickMultiplier = 1,
	},
	{
		Id = "AnomalyFever",
		Name = "🌀 АНОМАЛИЯ УДАЧИ",
		Description = "Удача сервера взлетела до ×2.5 на 4 минуты!",
		AccentColor = Color3.fromRGB(85, 245, 220),
		Duration = 240,
		ServerLuckMultiplier = 2.5,
		CaseDiscount = 0,
		ClickMultiplier = 1,
	},
}

function LiveEventsConfig.GetById(eventId)
	for _, ev in ipairs(LiveEventsConfig.Events) do
		if ev.Id == eventId then
			return ev
		end
	end
	return nil
end

return LiveEventsConfig