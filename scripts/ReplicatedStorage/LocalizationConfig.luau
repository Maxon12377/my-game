--[[
	LocalizationConfig.luau (ReplicatedStorage > ModuleScript)
	Единый централизованный модуль локализации: Русский (RU), Українська (UK), English (EN).
	- 100% паритет ключей и спецификаторов формата (%d/%s) для RU / UK / EN.
	- Покрывает Settings, Battle Pass (окно, HUD, 10 ежедневных + 8 еженедельных квестов, ПРО-ПАСС 300 R$),
	  лидерборды, «Контракты и день», Копилку, Апгрейдер, Машину мутаций, UpgradeShop, Аукцион,
	  Обмен, Профиль, Зоны, Кейсы, Хранилища, Уведомления, ProximityPrompt, BillboardGui и SurfaceGui.
	- Memoized TranslateAny(lang, text) — быстрый и идемпотентный перевод от исходной строки.
]]

local LocalizationService = game:GetService("LocalizationService")

local LocalizationConfig = {}

LocalizationConfig.DEFAULT_LANG = "ru"
LocalizationConfig.SUPPORTED = { "ru", "uk", "en" }

function LocalizationConfig.Normalize(code)
	local s = string.lower(tostring(code or ""))
	local p2 = string.sub(s, 1, 2)
	if p2 == "ru" then return "ru" end
	if p2 == "uk" or p2 == "ua" then return "uk" end
	if p2 == "en" then return "en" end
	return LocalizationConfig.DEFAULT_LANG
end

function LocalizationConfig.DetectDefaultLanguage()
	local ok, locale = pcall(function()
		return LocalizationService.RobloxLocaleId
	end)
	if ok and typeof(locale) == "string" and locale ~= "" then
		local p2 = string.sub(string.lower(locale), 1, 2)
		if p2 == "ru" then return "ru" end
		if p2 == "uk" or p2 == "ua" then return "uk" end
		if p2 == "en" then return "en" end
	end
	return LocalizationConfig.DEFAULT_LANG
end

LocalizationConfig.STRINGS = {
	ru = {
		["settings.title"] = "НАСТРОЙКИ",
		["settings.subtitle"] = "Язык и производительность",
		["settings.lang_section"] = "ЯЗЫК ИНТЕРФЕЙСА",
		["settings.lang_ru"] = "Русский",
		["settings.lang_uk"] = "Українська",
		["settings.lang_en"] = "English",
		["settings.lang_hint"] = "Мгновенно переводит всю игру и сохраняется в профиле.",
		["settings.options_section"] = "ЗВУК И ГРАФИКА",
		["settings.sfx.title"] = "Звуковые эффекты (SFX)",
		["settings.sfx.desc"] = "Клики кнопок, открытие кейсов и звуки наград",
		["settings.music.title"] = "Музыка событий и фон",
		["settings.music.desc"] = "Фоновый звук во время серверных ивентов",
		["settings.snow.title"] = "Снегопад",
		["settings.snow.desc"] = "3D-снег в мире и зимнее оформление окон",
		["settings.garlands.title"] = "Гирлянды в зонах",
		["settings.garlands.desc"] = "Мерцание праздничных лампочек и света",
		["settings.vfx.title"] = "Свечение и RGB-эффекты",
		["settings.vfx.desc"] = "Анимированный радужный перелив кнопки Батл-Пасса",
		["settings.on"] = "ВКЛ",
		["settings.off"] = "ВЫКЛ",
		["settings.toast_lang"] = "Язык изменён на Русский (RU)",
		["settings.toast_saved"] = "Настройки сохранены",
		["settings.toast_local"] = "Применено на эту сессию (DataStore недоступен)",
		["settings.gear_tooltip"] = "Настройки",
		["bp.hud_title"] = "БАТЛ-ПАСС",
		["bp.hud_level"] = "Ур. %d/%d",
		["bp.window_title"] = "НОВОГОДНИЙ БАТЛ-ПАСС",
		["bp.season_timer"] = "СЕЗОН %d • %s",
		["bp.daily_reset"] = "До сброса дня: %s",
		["bp.level_pill"] = "УР. %d/%d",
		["bp.pro_btn_buy"] = "ПРО-ПАСС • %d дн.\n%d Robux",
		["bp.pro_btn_active"] = "✓ ПРО-ПАСС\n%s",
		["bp.claim_all"] = "ЗАБРАТЬ\nВСЁ",
		["bp.claim_all_count"] = "ЗАБРАТЬ ВСЁ\n(%d)",
		["bp.tab_rewards"] = "НАГРАДЫ (1-%d)",
		["bp.tab_quests"] = "ЗАДАНИЯ (%d + %d)",
		["bp.legend_free"] = "● Бесплатная ветка",
		["bp.legend_paid_buy"] = "● ПРО-ПАСС • %d R$ / %d дн.",
		["bp.legend_paid_active"] = "● ПРО-ПАСС ✓  %s",
		["bp.row_free"] = "БЕСПЛАТН.\nВЕТКА",
		["bp.row_paid_buy"] = "ПРО-ПАСС\n%d R$ / %d дн.",
		["bp.row_paid_active"] = "ПРО-ПАСС\n%s",
		["bp.row_level"] = "УРОВЕНЬ",
		["bp.go_contracts"] = "Контракты →",
		["bp.progress_text"] = "%s / %s  •  Всего: %s / %s",
		["bp.progress_max"] = "МАКС. УРОВЕНЬ %d!  •  %s ⭐",
		["bp.cell_claim"] = "ЗАБРАТЬ",
		["bp.cell_claimed"] = "✓ ЗАБРАНО",
		["bp.cell_locked"] = "ЗАКРЫТО",
		["bp.cell_level"] = "УР. %d",
		["bp.cell_buy_price"] = "%d R$",
		["bp.loading"] = "Загрузка данных Батл-Пасса...",
		["bp.wait"] = "Выдача наград...",
		["bp.pro_hint"] = "Ур. %d «%s» — открой ПРО-ПАСС за %d Robux!",
		["bp.already_claimed"] = "Ур. %d «%s»: награда уже забрана.",
		["bp.remaining_hint"] = "Ур. %d «%s»: осталось %d %s (%s ⭐)!",
		["bp.level_singular"] = "уровень",
		["bp.level_few"] = "уровня",
		["bp.level_many"] = "уровней",
		["bp.buy_error"] = "Не удалось открыть окно покупки.",
		["bp.buy_no_id"] = "Задай BATTLE_PASS_PRODUCT_ID в ReplicatedStorage.BattlePassConfig",
		["bp.pro_studio_unlocked"] = "ПРО-ПАСС (тест Studio) активирован на %d дн.!",
		["bp.pro_activating"] = "Оплата прошла! Активируем ПРО-ПАСС на %d дн...",
		["bp.pro_activated"] = "ПРО-ПАСС активирован на %d дн.!",
		["bp.pro_pending"] = "Оплата прошла — ожидаем подтверждение сервера...",
		["bp.pro_cancelled"] = "Покупка ПРО-ПАССА отменена.",
		["bp.status_default"] = "Выполняй 5 ежедневных и 3 еженедельных задания — 30 ур. за 14 дн. (сезон 20 дн.)!",
		["bp.status_max"] = "МАКС. УРОВЕНЬ! Можно забрать все %d наград.",
		["bp.status_ready"] = "Готово наград к получению: %d!",
		["bp.status_claimed_one"] = "Ур. %d (%s): %s",
		["bp.track_free_name"] = "Бесплатно",
		["bp.track_paid_name"] = "ПРО",
		["bp.daily_header"] = "ЕЖЕДНЕВНЫЕ ЗАДАНИЯ (%d/%d)  •  +%d ⭐ ЗА КАЖДОЕ  •  +%d ⭐ ЗА %d/%d",
		["bp.daily_sub"] = "Сброс через %s  •  До %s ⭐ в день",
		["bp.weekly_header"] = "ЕЖЕНЕДЕЛЬНЫЕ — НЕДЕЛЯ %d/%d (%d/%d)  •  +%d ⭐ ЗА КАЖДОЕ  •  +%d ⭐ ЗА %d/%d",
		["bp.weekly_sub"] = "Сброс через %s  •  Цель: %d дн. / Сезон: %d дн.",
		["bp.quest_claim"] = "ЗАБРАТЬ\n+%d ⭐",
		["bp.quest_claimed"] = "✓ ЗАБРАНО",
		["bp.quest_in_progress"] = "%s / %s",
		["bp.bonus_daily_title"] = "БОНУС ДНЯ %d/%d",
		["bp.bonus_weekly_title"] = "БОНУС НЕДЕЛИ %d/%d",
		["bp.bonus_claim"] = "ЗАБРАТЬ +%d ⭐",
		["bp.bonus_claimed"] = "✓ БОНУС ЗАБРАН",
		["bp.bonus_progress"] = "ВЫПОЛНЕНО %d/%d",
		["bp.reward_stars_fmt"] = "+%d ⭐",
		["lb.weekly_suffix"] = "  •  НЕДЕЛЬНЫЙ ТОП-50",
		["lb.Money.title"] = "ТОП БОГАЧЕЙ",
		["lb.Money.subtitle"] = "БАЛАНС МОНЕТ",
		["lb.Time.title"] = "ТОП ПО ВРЕМЕНИ",
		["lb.Time.subtitle"] = "ВРЕМЯ В ИГРЕ",
		["lb.BestDrop.title"] = "ТОП ДРОПОВ",
		["lb.BestDrop.subtitle"] = "ЛУЧШАЯ НАХОДКА",
		["lb.Cases.title"] = "ТОП ОТКРЫТИЙ",
		["lb.Cases.subtitle"] = "ОТКРЫТО КЕЙСОВ",
		["lb.player_fallback"] = "Игрок %s",
		["lb.time_fmt"] = "%dч %02dм",
		["unit.days_short"] = "дн.",
		["unit.hours_short"] = "ч",
		["unit.min_short"] = "мин",
		["unit.min_tiny"] = "м",
	},
	uk = {
		["settings.title"] = "НАЛАШТУВАННЯ",
		["settings.subtitle"] = "Мова та швидкодія",
		["settings.lang_section"] = "МОВА ІНТЕРФЕЙСУ",
		["settings.lang_ru"] = "Русский",
		["settings.lang_uk"] = "Українська",
		["settings.lang_en"] = "English",
		["settings.lang_hint"] = "Миттєво перекладає всю гру та зберігається у профілі.",
		["settings.options_section"] = "ЗВУК ТА ГРАФІКА",
		["settings.sfx.title"] = "Звукові ефекти (SFX)",
		["settings.sfx.desc"] = "Кліки кнопок, відкриття кейсів і звуки нагород",
		["settings.music.title"] = "Музика подій та фон",
		["settings.music.desc"] = "Фоновий звук під час серверних івентів",
		["settings.snow.title"] = "Снігопад",
		["settings.snow.desc"] = "3D-сніг у світі та зимове оформлення вікон",
		["settings.garlands.title"] = "Гірлянди у зонах",
		["settings.garlands.desc"] = "Мерехтіння святкових лампочок і світла",
		["settings.vfx.title"] = "Сяйво та RGB-ефекти",
		["settings.vfx.desc"] = "Анімований райдужний перелив кнопки Батл-Пасу",
		["settings.on"] = "УВІМК",
		["settings.off"] = "ВИМК",
		["settings.toast_lang"] = "Мову змінено на українську (UK)",
		["settings.toast_saved"] = "Налаштування збережено",
		["settings.toast_local"] = "Застосовано на цю сесію (DataStore недоступний)",
		["settings.gear_tooltip"] = "Налаштування",
		["bp.hud_title"] = "БАТЛ-ПАС",
		["bp.hud_level"] = "Рів. %d/%d",
		["bp.window_title"] = "НОВОРІЧНИЙ БАТЛ-ПАС",
		["bp.season_timer"] = "СЕЗОН %d • %s",
		["bp.daily_reset"] = "До скидання дня: %s",
		["bp.level_pill"] = "РІВ. %d/%d",
		["bp.pro_btn_buy"] = "ПРО-ПАС • %d дн.\n%d Robux",
		["bp.pro_btn_active"] = "✓ ПРО-ПАС\n%s",
		["bp.claim_all"] = "ЗАБРАТИ\nВСЕ",
		["bp.claim_all_count"] = "ЗАБРАТИ ВСЕ\n(%d)",
		["bp.tab_rewards"] = "НАГОРОДИ (1-%d)",
		["bp.tab_quests"] = "ЗАВДАННЯ (%d + %d)",
		["bp.legend_free"] = "● Безкоштовна гілка",
		["bp.legend_paid_buy"] = "● ПРО-ПАС • %d R$ / %d дн.",
		["bp.legend_paid_active"] = "● ПРО-ПАС ✓  %s",
		["bp.row_free"] = "БЕЗКОШТ.\nГІЛКА",
		["bp.row_paid_buy"] = "ПРО-ПАС\n%d R$ / %d дн.",
		["bp.row_paid_active"] = "ПРО-ПАС\n%s",
		["bp.row_level"] = "РІВЕНЬ",
		["bp.go_contracts"] = "Контракти →",
		["bp.progress_text"] = "%s / %s  •  Всього: %s / %s",
		["bp.progress_max"] = "МАКС. РІВЕНЬ %d!  •  %s ⭐",
		["bp.cell_claim"] = "ЗАБРАТИ",
		["bp.cell_claimed"] = "✓ ЗАБРАНО",
		["bp.cell_locked"] = "ЗАКРИТО",
		["bp.cell_level"] = "РІВ. %d",
		["bp.cell_buy_price"] = "%d R$",
		["bp.loading"] = "Завантаження даних Батл-Пасу...",
		["bp.wait"] = "Видача нагород...",
		["bp.pro_hint"] = "Рів. %d «%s» — відкрий ПРО-ПАС за %d Robux!",
		["bp.already_claimed"] = "Рів. %d «%s»: нагороду вже забрано.",
		["bp.remaining_hint"] = "Рів. %d «%s»: залишилось %d %s (%s ⭐)!",
		["bp.level_singular"] = "рівень",
		["bp.level_few"] = "рівні",
		["bp.level_many"] = "рівнів",
		["bp.buy_error"] = "Не вдалося відкрити вікно покупки.",
		["bp.buy_no_id"] = "Вкажи BATTLE_PASS_PRODUCT_ID у ReplicatedStorage.BattlePassConfig",
		["bp.pro_studio_unlocked"] = "ПРО-ПАС (тест Studio) активовано на %d дн.!",
		["bp.pro_activating"] = "Оплата пройшла! Активуємо ПРО-ПАС на %d дн...",
		["bp.pro_activated"] = "ПРО-ПАС активовано на %d дн.!",
		["bp.pro_pending"] = "Оплата пройшла — очікуємо підтвердження сервера...",
		["bp.pro_cancelled"] = "Покупку ПРО-ПАСУ скасовано.",
		["bp.status_default"] = "Виконуй 5 щоденних і 3 щотижневих завдання — 30 рів. за 14 дн. (сезон 20 дн.)!",
		["bp.status_max"] = "МАКС. РІВЕНЬ! Можна забрати всі %d нагород.",
		["bp.status_ready"] = "Готово нагород до отримання: %d!",
		["bp.status_claimed_one"] = "Рів. %d (%s): %s",
		["bp.track_free_name"] = "Безкоштовно",
		["bp.track_paid_name"] = "ПРО",
		["bp.daily_header"] = "ЩОДЕННІ ЗАВДАННЯ (%d/%d)  •  +%d ⭐ ЗА КОЖНЕ  •  +%d ⭐ ЗА %d/%d",
		["bp.daily_sub"] = "Оновлення через %s  •  До %s ⭐ за день",
		["bp.weekly_header"] = "ЩОТИЖНЕВІ — ТИЖДЕНЬ %d/%d (%d/%d)  •  +%d ⭐ ЗА КОЖНЕ  •  +%d ⭐ ЗА %d/%d",
		["bp.weekly_sub"] = "Оновлення через %s  •  Ціль: %d дн. / Сезон: %d дн.",
		["bp.quest_claim"] = "ЗАБРАТИ\n+%d ⭐",
		["bp.quest_claimed"] = "✓ ЗАБРАНО",
		["bp.quest_in_progress"] = "%s / %s",
		["bp.bonus_daily_title"] = "БОНУС ДНЯ %d/%d",
		["bp.bonus_weekly_title"] = "БОНУС ТИЖНЯ %d/%d",
		["bp.bonus_claim"] = "ЗАБРАТИ +%d ⭐",
		["bp.bonus_claimed"] = "✓ БОНУС ЗАБРАНО",
		["bp.bonus_progress"] = "ВИКОНАНО %d/%d",
		["bp.reward_stars_fmt"] = "+%d ⭐",
		["lb.weekly_suffix"] = "  •  ТИЖНЕВИЙ ТОП-50",
		["lb.Money.title"] = "ТОП БАГАТІЇВ",
		["lb.Money.subtitle"] = "БАЛАНС МОНЕТ",
		["lb.Time.title"] = "ТОП ЗА ЧАСОМ",
		["lb.Time.subtitle"] = "ЧАС У ГРІ",
		["lb.BestDrop.title"] = "ТОП ДРОПІВ",
		["lb.BestDrop.subtitle"] = "НАЙКРАЩА ЗНАХІДКА",
		["lb.Cases.title"] = "ТОП ВІДКРИТТІВ",
		["lb.Cases.subtitle"] = "ВІДКРИТО КЕЙСІВ",
		["lb.player_fallback"] = "Гравець %s",
		["lb.time_fmt"] = "%dгод %02dхв",
		["unit.days_short"] = "дн.",
		["unit.hours_short"] = "год",
		["unit.min_short"] = "хв",
		["unit.min_tiny"] = "хв",
	},
	en = {
		["settings.title"] = "SETTINGS",
		["settings.subtitle"] = "Language & Performance",
		["settings.lang_section"] = "LANGUAGE",
		["settings.lang_ru"] = "Русский",
		["settings.lang_uk"] = "Українська",
		["settings.lang_en"] = "English",
		["settings.lang_hint"] = "Updates the entire game instantly and saves to your profile.",
		["settings.options_section"] = "AUDIO & VISUALS",
		["settings.sfx.title"] = "Sound Effects (SFX)",
		["settings.sfx.desc"] = "Button clicks, case unboxing & reward sounds",
		["settings.music.title"] = "Event Music & Ambience",
		["settings.music.desc"] = "Background music during live server events",
		["settings.snow.title"] = "Snowfall Effects",
		["settings.snow.desc"] = "3D falling snow & winter window overlay",
		["settings.garlands.title"] = "Zone Garland Lights",
		["settings.garlands.desc"] = "Twinkling holiday bulbs & glow in zones",
		["settings.vfx.title"] = "UI Glow & RGB Effects",
		["settings.vfx.desc"] = "Animated rainbow Battle Pass button & shimmer",
		["settings.on"] = "ON",
		["settings.off"] = "OFF",
		["settings.toast_lang"] = "Language switched to English (EN)",
		["settings.toast_saved"] = "Settings saved",
		["settings.toast_local"] = "Applied for this session (DataStore unavailable)",
		["settings.gear_tooltip"] = "Settings",
		["bp.hud_title"] = "BATTLE PASS",
		["bp.hud_level"] = "Lv. %d/%d",
		["bp.window_title"] = "NEW YEAR BATTLE PASS",
		["bp.season_timer"] = "SEASON %d • %s",
		["bp.daily_reset"] = "Daily reset: %s",
		["bp.level_pill"] = "LV. %d/%d",
		["bp.pro_btn_buy"] = "PRO PASS • %dd\n%d Robux",
		["bp.pro_btn_active"] = "✓ PRO PASS\n%s",
		["bp.claim_all"] = "CLAIM\nALL",
		["bp.claim_all_count"] = "CLAIM ALL\n(%d)",
		["bp.tab_rewards"] = "REWARDS (1-%d)",
		["bp.tab_quests"] = "QUESTS (%d + %d)",
		["bp.legend_free"] = "● Free track",
		["bp.legend_paid_buy"] = "● PRO PASS • %d R$ / %dd",
		["bp.legend_paid_active"] = "● PRO PASS ✓  %s",
		["bp.row_free"] = "FREE\nTRACK",
		["bp.row_paid_buy"] = "PRO PASS\n%d R$ / %dd",
		["bp.row_paid_active"] = "PRO PASS\n%s",
		["bp.row_level"] = "LEVEL",
		["bp.go_contracts"] = "Contracts →",
		["bp.progress_text"] = "%s / %s  •  Total: %s / %s",
		["bp.progress_max"] = "MAX LEVEL %d!  •  %s ⭐",
		["bp.cell_claim"] = "CLAIM",
		["bp.cell_claimed"] = "✓ CLAIMED",
		["bp.cell_locked"] = "LOCKED",
		["bp.cell_level"] = "LV. %d",
		["bp.cell_buy_price"] = "%d R$",
		["bp.loading"] = "Loading Battle Pass data...",
		["bp.wait"] = "Claiming rewards...",
		["bp.pro_hint"] = "Lv. %d «%s» — unlock PRO PASS for %d Robux!",
		["bp.already_claimed"] = "Lv. %d «%s»: reward already claimed.",
		["bp.remaining_hint"] = "Lv. %d «%s»: %d more %s (%s ⭐) needed!",
		["bp.level_singular"] = "level",
		["bp.level_few"] = "levels",
		["bp.level_many"] = "levels",
		["bp.buy_error"] = "Could not open the purchase dialog.",
		["bp.buy_no_id"] = "Set BATTLE_PASS_PRODUCT_ID in ReplicatedStorage.BattlePassConfig",
		["bp.pro_studio_unlocked"] = "PRO PASS (Studio test) activated for %d days!",
		["bp.pro_activating"] = "Payment received! Activating PRO PASS for %d days...",
		["bp.pro_activated"] = "PRO PASS activated for %d days!",
		["bp.pro_pending"] = "Payment received — awaiting server confirmation...",
		["bp.pro_cancelled"] = "PRO PASS purchase cancelled.",
		["bp.status_default"] = "Complete 5 daily & 3 weekly quests — reach Lv. 30 in 14d (season 20d)!",
		["bp.status_max"] = "MAX LEVEL! All %d rewards can be claimed.",
		["bp.status_ready"] = "Rewards ready to claim: %d!",
		["bp.status_claimed_one"] = "Lv. %d (%s): %s",
		["bp.track_free_name"] = "Free",
		["bp.track_paid_name"] = "PRO",
		["bp.daily_header"] = "DAILY QUESTS (%d/%d)  •  +%d ⭐ EACH  •  +%d ⭐ FOR %d/%d",
		["bp.daily_sub"] = "Resets in %s  •  Up to %s ⭐ per day",
		["bp.weekly_header"] = "WEEKLY QUESTS — WEEK %d/%d (%d/%d)  •  +%d ⭐ EACH  •  +%d ⭐ FOR %d/%d",
		["bp.weekly_sub"] = "Resets in %s  •  Goal: %dd / Season: %dd",
		["bp.quest_claim"] = "CLAIM\n+%d ⭐",
		["bp.quest_claimed"] = "✓ CLAIMED",
		["bp.quest_in_progress"] = "%s / %s",
		["bp.bonus_daily_title"] = "DAILY BONUS %d/%d",
		["bp.bonus_weekly_title"] = "WEEKLY BONUS %d/%d",
		["bp.bonus_claim"] = "CLAIM +%d ⭐",
		["bp.bonus_claimed"] = "✓ BONUS CLAIMED",
		["bp.bonus_progress"] = "DONE %d/%d",
		["bp.reward_stars_fmt"] = "+%d ⭐",
		["lb.weekly_suffix"] = "  •  WEEKLY TOP-50",
		["lb.Money.title"] = "TOP RICHEST",
		["lb.Money.subtitle"] = "COIN BALANCE",
		["lb.Time.title"] = "TOP PLAYTIME",
		["lb.Time.subtitle"] = "TIME PLAYED",
		["lb.BestDrop.title"] = "TOP DROPS",
		["lb.BestDrop.subtitle"] = "BEST FIND",
		["lb.Cases.title"] = "TOP OPENINGS",
		["lb.Cases.subtitle"] = "CASES OPENED",
		["lb.player_fallback"] = "Player %s",
		["lb.time_fmt"] = "%dh %02dm",
		["unit.days_short"] = "d",
		["unit.hours_short"] = "h",
		["unit.min_short"] = "min",
		["unit.min_tiny"] = "m",
	},
}

LocalizationConfig.QUESTS = {
	ru = {
		Daily = {
			D_OpenCases_10 = { Title = "Открытие кейсов", Description = "Открой 10 любых кейсов" },
			D_OpenCases_25 = { Title = "Серия открытий", Description = "Открой 25 любых кейсов" },
			D_EarnClick_35 = { Title = "Быстрые пальцы", Description = "Нажми кнопку заработка 35 раз" },
			D_EarnClick_80 = { Title = "Ударный клик", Description = "Нажми кнопку заработка 80 раз" },
			D_SellItems_6 = { Title = "Оборот склада", Description = "Продай 6 предметов из инвентаря" },
			D_SellItems_15 = { Title = "Выгодная продажа", Description = "Продай 15 предметов из инвентаря" },
			D_CatchMutation_1 = { Title = "Охотник за мутацией", Description = "Выбей 1 предмет с мутацией" },
			D_CatchRare_1 = { Title = "Редкая находка", Description = "Выбей 1 скин «Тайное» или выше" },
			D_PiggyCollect_1 = { Title = "Сбор с Копилки", Description = "Собери прибыль с Копилки 1 раз" },
			D_UpgraderStart_1 = { Title = "Работа на заводе", Description = "Запусти 1 апгрейд скина" },
		},
		Weekly = {
			W_OpenCases_120 = { Title = "Марафон кейсов", Description = "Открой 120 любых кейсов за неделю" },
			W_OpenCases_200 = { Title = "Коллекционер недели", Description = "Открой 200 любых кейсов за неделю" },
			W_SellItems_60 = { Title = "Торговый оборот", Description = "Продай 60 предметов за неделю" },
			W_EarnClick_350 = { Title = "Трудоголик", Description = "Нажми кнопку заработка 350 раз" },
			W_CatchMutation_5 = { Title = "Мастер аномалий", Description = "Выбей 5 предметов с мутацией" },
			W_CatchRare_4 = { Title = "Охота за золотом", Description = "Выбей 4 скина «Тайное» или выше" },
			W_PiggyCollect_4 = { Title = "Умная копилка", Description = "Собери прибыль с Копилки 4 раза" },
			W_UpgraderStart_3 = { Title = "Инженер недели", Description = "Запусти 3 апгрейда на заводе" },
		},
	},
	uk = {
		Daily = {
			D_OpenCases_10 = { Title = "Відкриття кейсів", Description = "Відкрий 10 будь-яких кейсів" },
			D_OpenCases_25 = { Title = "Серія відкриттів", Description = "Відкрий 25 будь-яких кейсів" },
			D_EarnClick_35 = { Title = "Швидкі пальці", Description = "Натисни кнопку заробітку 35 разів" },
			D_EarnClick_80 = { Title = "Ударний клік", Description = "Натисни кнопку заробітку 80 разів" },
			D_SellItems_6 = { Title = "Обіг складу", Description = "Продай 6 предметів з інвентарю" },
			D_SellItems_15 = { Title = "Вигідний продаж", Description = "Продай 15 предметів з інвентарю" },
			D_CatchMutation_1 = { Title = "Мисливець за мутацією", Description = "Вибий 1 предмет із мутацією" },
			D_CatchRare_1 = { Title = "Рідкісна знахідка", Description = "Вибий 1 скін «Таємне» або вище" },
			D_PiggyCollect_1 = { Title = "Збір зі Скарбнички", Description = "Збери прибуток зі Скарбнички 1 раз" },
			D_UpgraderStart_1 = { Title = "Робота на заводі", Description = "Запусти 1 апгрейд скіна" },
		},
		Weekly = {
			W_OpenCases_120 = { Title = "Марафон кейсів", Description = "Відкрий 120 будь-яких кейсів за тиждень" },
			W_OpenCases_200 = { Title = "Колекціонер тижня", Description = "Відкрий 200 будь-яких кейсів за тиждень" },
			W_SellItems_60 = { Title = "Торговий обіг", Description = "Продай 60 предметів за тиждень" },
			W_EarnClick_350 = { Title = "Трудоголік", Description = "Натисни кнопку заробітку 350 разів" },
			W_CatchMutation_5 = { Title = "Майстер аномалій", Description = "Вибий 5 предметів із мутацією" },
			W_CatchRare_4 = { Title = "Полювання на золото", Description = "Вибий 4 скіни «Таємне» або вище" },
			W_PiggyCollect_4 = { Title = "Розумна скарбничка", Description = "Збери прибуток зі Скарбнички 4 рази" },
			W_UpgraderStart_3 = { Title = "Інженер тижня", Description = "Запусти 3 апгрейди на заводі" },
		},
	},
	en = {
		Daily = {
			D_OpenCases_10 = { Title = "Open Cases", Description = "Open any 10 cases" },
			D_OpenCases_25 = { Title = "Opening Streak", Description = "Open any 25 cases" },
			D_EarnClick_35 = { Title = "Quick Fingers", Description = "Tap the earn button 35 times" },
			D_EarnClick_80 = { Title = "Power Clicker", Description = "Tap the earn button 80 times" },
			D_SellItems_6 = { Title = "Storage Turnover", Description = "Sell 6 items from inventory" },
			D_SellItems_15 = { Title = "Profitable Sale", Description = "Sell 15 items from inventory" },
			D_CatchMutation_1 = { Title = "Mutation Hunter", Description = "Unbox 1 item with a mutation" },
			D_CatchRare_1 = { Title = "Rare Find", Description = "Unbox 1 Secret-tier skin or higher" },
			D_PiggyCollect_1 = { Title = "Piggy Bank Collect", Description = "Collect profit from Piggy Bank once" },
			D_UpgraderStart_1 = { Title = "Factory Shift", Description = "Start 1 skin upgrade at the factory" },
		},
		Weekly = {
			W_OpenCases_120 = { Title = "Case Marathon", Description = "Open any 120 cases this week" },
			W_OpenCases_200 = { Title = "Weekly Collector", Description = "Open any 200 cases this week" },
			W_SellItems_60 = { Title = "Trade Turnover", Description = "Sell 60 items this week" },
			W_EarnClick_350 = { Title = "Workaholic", Description = "Tap the earn button 350 times" },
			W_CatchMutation_5 = { Title = "Anomaly Master", Description = "Unbox 5 mutated items" },
			W_CatchRare_4 = { Title = "Gold Hunt", Description = "Unbox 4 Secret-tier skins or higher" },
			W_PiggyCollect_4 = { Title = "Smart Piggy Bank", Description = "Collect from Piggy Bank 4 times" },
			W_UpgraderStart_3 = { Title = "Factory Engineer", Description = "Start 3 upgrades at the factory" },
		},
	},
}

-- Точный словарь фраз (исходная RU-строка -> UK / EN)
LocalizationConfig.PHRASES = {
	["КЕЙСЫ"] = { uk = "КЕЙСИ", en = "CASES" },
	["ИНВЕНТАРЬ"] = { uk = "ІНВЕНТАР", en = "INVENTORY" },
	["ИНВЕНТАРЬ 0"] = { uk = "ІНВЕНТАР 0", en = "INVENTORY 0" },
	["ИНВЕНТАРЬ\n(0)"] = { uk = "ІНВЕНТАР\n(0)", en = "INVENTORY\n(0)" },
	["АУКЦИОН"] = { uk = "АУКЦІОН", en = "AUCTION" },
	["МАГАЗИН"] = { uk = "МАГАЗИН", en = "SHOP" },
	["ОБМЕН"] = { uk = "ОБМІН", en = "TRADE" },
	["БАТЛ-ПАСС"] = { uk = "БАТЛ-ПАС", en = "BATTLE PASS" },
	["КОНТРАКТЫ И ДЕНЬ"] = { uk = "КОНТРАКТИ Й ДЕНЬ", en = "CONTRACTS & DAY" },
	["КОПИЛКА"] = { uk = "СКАРБНИЧКА", en = "PIGGY BANK" },
	["АПГРЕЙДЕР"] = { uk = "АПГРЕЙДЕР", en = "UPGRADER" },
	["ЗОНЫ"] = { uk = "ЗОНИ", en = "ZONES" },
	["ПРОФИЛЬ ИГРОКА"] = { uk = "ПРОФІЛЬ ГРАВЦЯ", en = "PLAYER PROFILE" },
	["Открыть Батл-Пасс"] = { uk = "Відкрити Батл-Пас", en = "Open Battle Pass" },
	["Новогодний Батл-Пасс"] = { uk = "Новорічний Батл-Пас", en = "New Year Battle Pass" },
	["Открыть копилку"] = { uk = "Відкрити скарбничку", en = "Open Piggy Bank" },
	["Копилка"] = { uk = "Скарбничка", en = "Piggy Bank" },
	["Открыть"] = { uk = "Відкрити", en = "Open" },
	["Настроить мутации"] = { uk = "Налаштувати мутації", en = "Configure Mutations" },
	["Мутационная машина"] = { uk = "Мутаційна машина", en = "Mutation Machine" },
	["МУТАЦИОННАЯ МАШИНА"] = { uk = "МУТАЦІЙНА МАШИНА", en = "MUTATION MACHINE" },
	["⚙️ Апгрейдер"] = { uk = "⚙️ Апгрейдер", en = "⚙️ Upgrader" },
	["30% • 4Ч • ДО FN"] = { uk = "30% • 4ГОД • ДО FN", en = "30% • 4H • TO FN" },
	["⚙️ АПГРЕЙДЕР • 30% • 4Ч"] = { uk = "⚙️ АПГРЕЙДЕР • 30% • 4ГОД", en = "⚙️ UPGRADER • 30% • 4H" },
	["ОТКРЫТЬ ЗОНУ"] = { uk = "ВІДКРИТИ ЗОНУ", en = "UNLOCK ZONE" },
	["ПЕРЕРОЖДЕНИЕ"] = { uk = "ПЕРЕРОДЖЕННЯ", en = "REBIRTH" },
	["ЦЕНЫ ЗОН +15% ЗА ПЕРЕРОЖДЕНИЕ"] = { uk = "ЦІНИ ЗОН +15% ЗА ПЕРЕРОДЖЕННЯ", en = "ZONE PRICES +15% PER REBIRTH" },
	["КУПИТЬ"] = { uk = "КУПИТИ", en = "BUY" },
	["ПРОДАТЬ"] = { uk = "ПРОДАТИ", en = "SELL" },
	["ПРОДАТЬ ВСЁ"] = { uk = "ПРОДАТИ ВСЕ", en = "SELL ALL" },
	["ОТМЕНА"] = { uk = "СКАСУВАТИ", en = "CANCEL" },
	["ОТМЕНИТЬ"] = { uk = "СКАСУВАТИ", en = "CANCEL" },
	["ПОДТВЕРДИТЬ"] = { uk = "ПІДТВЕРДИТИ", en = "CONFIRM" },
	["ЗАКРЫТЬ"] = { uk = "ЗАКРИТИ", en = "CLOSE" },
	["НАЗАД"] = { uk = "НАЗАД", en = "BACK" },
	["ПРИМЕНИТЬ"] = { uk = "ЗАСТОСУВАТИ", en = "APPLY" },
	["СБРОСИТЬ"] = { uk = "СКИНУТИ", en = "RESET" },
	["СБРОСИТЬ (1×)"] = { uk = "СКИНУТИ (1×)", en = "RESET (1×)" },
	["СБРОС 1×"] = { uk = "СКИДАННЯ 1×", en = "RESET 1×" },
	["СБРОС (3)"] = { uk = "СКИДАННЯ (3)", en = "RESET (3)" },
	["ПОВТОРИТЬ"] = { uk = "ПОВТОРИТИ", en = "RETRY" },
	["ОБРАБОТКА..."] = { uk = "ОБРОБКА...", en = "PROCESSING..." },
	["ПОКУПКА..."] = { uk = "ПОКУПКА...", en = "BUYING..." },
	["ЗАГРУЗКА..."] = { uk = "ЗАВАНТАЖЕННЯ...", en = "LOADING..." },
	["ЗАГРУЖАЕМ..."] = { uk = "ЗАВАНТАЖУЄМО...", en = "LOADING..." },
	["ЗАБРАТЬ"] = { uk = "ЗАБРАТИ", en = "CLAIM" },
	["ЗАБРАНО ✓"] = { uk = "ЗАБРАНО ✓", en = "CLAIMED ✓" },
	["ПОЛУЧЕНО"] = { uk = "ОТРИМАНО", en = "CLAIMED" },
	["ПОЛУЧЕНО ✓"] = { uk = "ОТРИМАНО ✓", en = "CLAIMED ✓" },
	["✓ КУПЛЕНО"] = { uk = "✓ КУПЛЕНО", en = "✓ OWNED" },
	["✓ ВЫБРАНО"] = { uk = "✓ ОБРАНО", en = "✓ SELECTED" },
	["ВЫБРАНО"] = { uk = "ОБРАНО", en = "SELECTED" },
	["ВЫБРАН"] = { uk = "ОБРАНО", en = "SELECTED" },
	["В ПРОЦЕССЕ"] = { uk = "В ПРОЦЕСІ", en = "IN PROGRESS" },
	["АКТИВЕН"] = { uk = "АКТИВНИЙ", en = "ACTIVE" },
	["ЗАПУСТИТЬ"] = { uk = "ЗАПУСТИТИ", en = "START" },
	["ЗАПУСК..."] = { uk = "ЗАПУСК...", en = "STARTING..." },
	["ОСТАНОВИТЬ"] = { uk = "ЗУПИНИТИ", en = "STOP" },
	["СТОП"] = { uk = "СТОП", en = "STOP" },
	["ОЖИДАНИЕ"] = { uk = "ОЧІКУВАННЯ", en = "WAITING" },
	["ПУСТО"] = { uk = "ПОРОЖНЬО", en = "EMPTY" },
	["ПОКА ПУСТО"] = { uk = "ПОКИ ПОРОЖНЬО", en = "EMPTY FOR NOW" },
	["СВОБОДЕН"] = { uk = "ВІЛЬНИЙ", en = "EMPTY" },
	["ЗАКРЫТО"] = { uk = "ЗАКРИТО", en = "LOCKED" },
	["ОТКРЫТО"] = { uk = "ВІДКРИТО", en = "UNLOCKED" },
	["СКОРО"] = { uk = "НЕЗАБАРОМ", en = "SOON" },
	["БЕСПЛАТНО"] = { uk = "БЕЗКОШТОВНО", en = "FREE" },
	["ВКЛ"] = { uk = "УВІМК", en = "ON" },
	["ВЫКЛ"] = { uk = "ВИМК", en = "OFF" },
	["ВКЛЮЧИТЬ"] = { uk = "УВІМКНУТИ", en = "ENABLE" },
	["ВКЛЮЧЕНА"] = { uk = "УВІМКНЕНА", en = "ENABLED" },
	["ВЫКЛЮЧЕНА"] = { uk = "ВИМКНЕНА", en = "DISABLED" },
	["ПОДРОБНЕЕ"] = { uk = "ДЕТАЛЬНІШЕ", en = "DETAILS" },
	["СМЕНИТЬ"] = { uk = "ЗМІНИТИ", en = "CHANGE" },
	["ДРУГОЙ СКИН"] = { uk = "ІНШИЙ СКІН", en = "OTHER SKIN" },
	["ВЫБРАТЬ"] = { uk = "ОБРАТИ", en = "SELECT" },
	["ПРЕДМЕТ"] = { uk = "ПРЕДМЕТ", en = "ITEM" },
	["Предмет"] = { uk = "Предмет", en = "Item" },
	["Скин"] = { uk = "Скін", en = "Skin" },
	["Кейс"] = { uk = "Кейс", en = "Case" },
	["Игрок"] = { uk = "Гравець", en = "Player" },
	["Название"] = { uk = "Назва", en = "Name" },
	["Редкость"] = { uk = "Рідкість", en = "Rarity" },
	["Нет"] = { uk = "Ні", en = "None" },
	["Отсутствует"] = { uk = "Відсутній", en = "None" },
	["Неизвестен"] = { uk = "Невідомий", en = "Unknown" },
	["Неизвестный скин"] = { uk = "Невідомий скін", en = "Unknown skin" },
	["Неизвестный предмет"] = { uk = "Невідомий предмет", en = "Unknown item" },
	["Неизвестный кейс"] = { uk = "Невідомий кейс", en = "Unknown case" },
	["неизвестен"] = { uk = "невідомий", en = "unknown" },
	["не указана"] = { uk = "не вказана", en = "unspecified" },
	["не указан"] = { uk = "не вказано", en = "unspecified" },
	["неизвестна"] = { uk = "невідома", en = "unknown" },
	["Без редкости"] = { uk = "Без рідкості", en = "No rarity" },
	["Без мутации"] = { uk = "Без мутації", en = "No mutation" },
	["без мутации"] = { uk = "без мутації", en = "no mutation" },
	["Нет мутации"] = { uk = "Немає мутації", en = "No mutation" },
	["Без мутации\n×1"] = { uk = "Без мутації\n×1", en = "No mutation\n×1" },
	["Обычный"] = { uk = "Звичайний", en = "Normal" },
	["Мутация"] = { uk = "Мутація", en = "Mutation" },
	["мутация"] = { uk = "мутація", en = "mutation" },
	["скин"] = { uk = "скін", en = "skin" },
	["СОРТ:"] = { uk = "СОРТ:", en = "SORT:" },
	["СОРТИРОВКА"] = { uk = "СОРТУВАННЯ", en = "SORT" },
	["СОРТИРОВКА:"] = { uk = "СОРТУВАННЯ:", en = "SORT:" },
	["ЦЕНА ↓"] = { uk = "ЦІНА ↓", en = "PRICE ↓" },
	["ЦЕНА ↑"] = { uk = "ЦІНА ↑", en = "PRICE ↑" },
	["Цена ↓"] = { uk = "Ціна ↓", en = "Price ↓" },
	["Цена ↑"] = { uk = "Ціна ↑", en = "Price ↑" },
	["А–Я"] = { uk = "А–Я", en = "A–Z" },
	["НАЗВАНИЕ А–Я"] = { uk = "НАЗВА А–Я", en = "NAME A–Z" },
	["НАЗВАНИЕ Я–А"] = { uk = "НАЗВА Я–А", en = "NAME Z–A" },
	["РЕДКОСТЬ ↓"] = { uk = "РІДКІСТЬ ↓", en = "RARITY ↓" },
	["ИЗНОС BS→FN"] = { uk = "ЗНОС BS→FN", en = "WEAR BS→FN" },
	["Цена: дороже"] = { uk = "Ціна: дорожче", en = "Price: High–Low" },
	["Цена: дешевле"] = { uk = "Ціна: дешевше", en = "Price: Low–High" },
	["ПО ВОЗРАСТАНИЮ"] = { uk = "ЗА ЗРОСТАННЯМ", en = "ASCENDING" },
	["ПО УБЫВАНИЮ"] = { uk = "ЗА СПАДАННЯМ", en = "DESCENDING" },
	["ПО АЛФАВИТУ"] = { uk = "ЗА АЛФАВІТОМ", en = "ALPHABETICAL" },
	["МУТАЦИИ ПЕРВЫМИ"] = { uk = "МУТАЦІЇ ПЕРШИМИ", en = "MUTATIONS FIRST" },
	["ПО НАЗВАНИЮ"] = { uk = "ЗА НАЗВОЮ", en = "BY NAME" },
	["СНАЧАЛА С МУТАЦИЕЙ"] = { uk = "СПОЧАТКУ З МУТАЦІЄЮ", en = "MUTATED FIRST" },
	["РЕДКОСТЬ: ТОП"] = { uk = "РІДКІСТЬ: ТОП", en = "RARITY: TOP" },
	["РЕДКОСТЬ: БАЗА"] = { uk = "РІДКІСТЬ: БАЗА", en = "RARITY: BASE" },
	["ЦЕНА: ДОРОГИЕ"] = { uk = "ЦІНА: ДОРОГІ", en = "PRICE: HIGH" },
	["ЦЕНА: ДЕШЕВЛЕ"] = { uk = "ЦІНА: ДЕШЕВІ", en = "PRICE: LOW" },
	["от топовых к базовым"] = { uk = "від топових до базових", en = "top to basic" },
	["от дорогих к дешёвым"] = { uk = "від дорогих до дешевих", en = "high to low" },
	["от базовых к топовым"] = { uk = "від базових до топових", en = "basic to top" },
	["от дешёвых к дорогим"] = { uk = "від дешевих до дорогих", en = "low to high" },
	["мутированные сверху"] = { uk = "мутовані зверху", en = "mutated on top" },
	["по алфавиту"] = { uk = "за алфавітом", en = "alphabetically" },
	["ПОТОК"] = { uk = "ПОТІК", en = "STREAM" },
	["РЕДКОСТЬ"] = { uk = "РІДКІСТЬ", en = "RARITY" },
	["ЦЕНА"] = { uk = "ЦІНА", en = "PRICE" },
	["МУТАЦИИ"] = { uk = "МУТАЦІЇ", en = "MUTATIONS" },
	["НАЗВАНИЕ"] = { uk = "НАЗВА", en = "NAME" },
	["МНОЖИТЕЛЬ"] = { uk = "МНОЖНИК", en = "MULTIPLIER" },
	["ИЗНОС"] = { uk = "ЗНОС", en = "WEAR" },
	["КРИСТАЛЛЫ"] = { uk = "КРИСТАЛИ", en = "CRYSTALS" },
	["ДЕНЬГИ"] = { uk = "ГРОШІ", en = "MONEY" },
	["МОНЕТЫ $"] = { uk = "МОНЕТИ $", en = "COINS $" },
	["БАЛАНС МОНЕТ"] = { uk = "БАЛАНС МОНЕТ", en = "COIN BALANCE" },
	["ПЕРЕРОЖДЕНИЯ"] = { uk = "ПЕРЕРОДЖЕННЯ", en = "REBIRTHS" },
	["ОТКРЫТО ЗОН"] = { uk = "ВІДКРИТО ЗОН", en = "ZONES UNLOCKED" },
	["ПРЕДМЕТОВ"] = { uk = "ПРЕДМЕТІВ", en = "ITEMS" },
	["шт."] = { uk = "шт.", en = "pcs." },
	["ХИТ"] = { uk = "ХІТ", en = "HOT" },
	["ТЫ"] = { uk = "ТИ", en = "YOU" },
	["ПАРТНЁР"] = { uk = "ПАРТНЕР", en = "PARTNER" },
	["СЕРВЕР"] = { uk = "СЕРВЕР", en = "SERVER" },
	["СОБЫТИЕ"] = { uk = "ПОДІЯ", en = "EVENT" },
	["УДАЧА"] = { uk = "УДАЧА", en = "LUCK" },
	["Ширпотреб"] = { uk = "Ширвжиток", en = "Consumer" },
	["ШИРПОТРЕБ"] = { uk = "ШИРВЖИТОК", en = "CONSUMER" },
	["Армейское"] = { uk = "Армійське", en = "Mil-Spec" },
	["Армейское качество"] = { uk = "Армійська якість", en = "Mil-Spec Grade" },
	["АРМЕЙСКОЕ"] = { uk = "АРМІЙСЬКЕ", en = "MIL-SPEC" },
	["Запрещённое"] = { uk = "Заборонене", en = "Restricted" },
	["Запрещенное"] = { uk = "Заборонене", en = "Restricted" },
	["ЗАПРЕЩ."] = { uk = "ЗАБОР.", en = "RESTR." },
	["Засекреченное"] = { uk = "Засекречене", en = "Classified" },
	["ЗАСЕКРЕЧ."] = { uk = "ЗАСЕКР.", en = "CLASS." },
	["Тайное"] = { uk = "Таємне", en = "Covert" },
	["ТАЙНОЕ"] = { uk = "ТАЄМНЕ", en = "COVERT" },
	["Редкий предмет"] = { uk = "Рідкісний предмет", en = "Rare Item" },
	["Редкий"] = { uk = "Рідкісний", en = "Rare" },
	["РЕДКИЙ"] = { uk = "РІДКІСНИЙ", en = "RARE" },
	["Эпический"] = { uk = "Епічний", en = "Epic" },
	["Эпическое"] = { uk = "Епічне", en = "Epic" },
	["Мифический"] = { uk = "Міфічний", en = "Mythic" },
	["Мифик"] = { uk = "Міфік", en = "Mythic" },
	["Легендарный"] = { uk = "Легендарний", en = "Legendary" },
	["Легендарное"] = { uk = "Легендарне", en = "Legendary" },
	["Ультра-редкий"] = { uk = "Ультра-рідкісний", en = "Ultra-Rare" },
	["Ультра"] = { uk = "Ультра", en = "Ultra" },
	["Апекс"] = { uk = "Апекс", en = "Apex" },
	["Реликт"] = { uk = "Релікт", en = "Relic" },
	["Трофей"] = { uk = "Трофей", en = "Trophy" },
	["Нож/Перчатки"] = { uk = "Ніж/Рукавички", en = "Knife/Gloves" },
	["Нож/перчатки"] = { uk = "Ніж/рукавички", en = "Knife/Gloves" },
	["Ножи/перчатки"] = { uk = "Ножі/рукавички", en = "Knives/Gloves" },
	["Нож"] = { uk = "Ніж", en = "Knife" },
	["НОЖ"] = { uk = "НІЖ", en = "KNIFE" },
	["Перчатки"] = { uk = "Рукавички", en = "Gloves" },
	["ПЕРЧАТКИ"] = { uk = "РУКАВИЧКИ", en = "GLOVES" },
	["Тёмная"] = { uk = "Темна", en = "Dark" },
	["Светлая"] = { uk = "Світла", en = "Light" },
	["Святая"] = { uk = "Свята", en = "Holy" },
	["Импульсивная"] = { uk = "Імпульсивна", en = "Impulse" },
	["Радужная"] = { uk = "Райдужна", en = "Rainbow" },
	["Неопознанная"] = { uk = "Непізнана", en = "Unknown" },
	["Хромовый сдвиг"] = { uk = "Хромовий зсув", en = "Chromatic Shift" },
	["Зеркальная сталь"] = { uk = "Дзеркальна сталь", en = "Mirror Steel" },
	["Крио-разлом"] = { uk = "Кріо-розлом", en = "Cryo Rift" },
	["Абсолютный ноль"] = { uk = "Абсолютний нуль", en = "Absolute Zero" },
	["Плазменный резонанс"] = { uk = "Плазмовий резонанс", en = "Plasma Resonance" },
	["Четвёртое состояние"] = { uk = "Четвертий стан", en = "Fourth State" },
	["Сингулярность"] = { uk = "Сингулярність", en = "Singularity" },
	["Горизонт событий"] = { uk = "Горизонт подій", en = "Event Horizon" },
	["Астральный излом"] = { uk = "Астральний злам", en = "Astral Fracture" },
	["Трещина между слоями"] = { uk = "Тріщина між шарами", en = "Rift Between Layers" },
	["Нуль-материя"] = { uk = "Нуль-матерія", en = "Null Matter" },
	["Материя с обратным знаком"] = { uk = "Матерія зі зворотним знаком", en = "Antimatter" },
	["Заводское состояние"] = { uk = "Заводський стан", en = "Factory New" },
	["Немного изношено"] = { uk = "Трохи зношений", en = "Minimal Wear" },
	["После полевых испытаний"] = { uk = "Після польових випробувань", en = "Field-Tested" },
	["Поношенное"] = { uk = "Поношений", en = "Well-Worn" },
	["Закалённое в боях"] = { uk = "Загартований у боях", en = "Battle-Scarred" },
	["Убитый (BS)"] = { uk = "Знищений (BS)", en = "Battle-Scarred (BS)" },
	["Поношенный (WW)"] = { uk = "Поношений (WW)", en = "Well-Worn (WW)" },
	["После битв (FT)"] = { uk = "Після битв (FT)", en = "Field-Tested (FT)" },
	["Почти новый (MW)"] = { uk = "Майже новий (MW)", en = "Minimal Wear (MW)" },
	["Идеальный (FN)"] = { uk = "Ідеальний (FN)", en = "Factory New (FN)" },
	["Стандарт (×1.00)"] = { uk = "Стандарт (×1.00)", en = "Standard (×1.00)" },
	["Стартовая зона"] = { uk = "Стартова зона", en = "Starter Zone" },
	["Лесная зона"] = { uk = "Лісова зона", en = "Forest Zone" },
	["Ледяная зона"] = { uk = "Крижана зона", en = "Ice Zone" },
	["Пустынная зона"] = { uk = "Пустельна зона", en = "Desert Zone" },
	["Огненная зона"] = { uk = "Вогняна зона", en = "Fire Zone" },
	["Космическая зона"] = { uk = "Космічна зона", en = "Space Zone" },
	["Галактическая зона"] = { uk = "Галактична зона", en = "Galactic Zone" },
	["ЗОНА ОБНОВЛЕНА"] = { uk = "ЗОНУ ОНОВЛЕНО", en = "ZONE UPDATED" },
	["Бонус удачи не активен"] = { uk = "Бонус удачі не активний", en = "Luck bonus inactive" },
	["без бонуса"] = { uk = "без бонусу", en = "no bonus" },
	["СООБЩЕНИЕ"] = { uk = "ПОВІДОМЛЕННЯ", en = "MESSAGE" },
	["УВЕДОМЛЕНИЕ"] = { uk = "СПОВІЩЕННЯ", en = "NOTIFICATION" },
	["ПОКУПКА НОВОЙ ЗОНЫ"] = { uk = "ПОКУПКА НОВОЇ ЗОНИ", en = "BUY NEW ZONE" },
	["Вы точно хотите купить эту зону?"] = { uk = "Ви точно хочете купити цю зону?", en = "Are you sure you want to buy this zone?" },
	["ВЫБЕРИ ЛОКАЦИЮ"] = { uk = "ОБЕРИ ЛОКАЦІЮ", en = "SELECT LOCATION" },
	["Начать путь заново и получить +1 к счётчику перерождений?"] = { uk = "Почати шлях заново та отримати +1 до лічильника перероджень?", en = "Start over and gain +1 Rebirth?" },
	["СОХРАНИТСЯ\n✓ Все скины и предметы\n✓ Кристаллы\n\nСБРОСИТСЯ\nX Деньги и открытые зоны"] = { uk = "ЗБЕРЕЖЕТЬСЯ\n✓ Усі скіни та предмети\n✓ Кристали\n\nСКИНЕТЬСЯ\nX Гроші та відкриті зони", en = "KEPT\n✓ All skins & items\n✓ Crystals\n\nRESET\nX Money & unlocked zones" },
	["ПЕРЕРОДИТЬСЯ"] = { uk = "ПЕРЕРОДИТИСЯ", en = "REBIRTH" },
	["ПЕРЕРОДИТЬСЯ?"] = { uk = "ПЕРЕРОДИТИСЯ?", en = "REBIRTH?" },
	["Не удалось загрузить прогресс зон. Попробуй зайти ещё раз."] = { uk = "Не вдалося завантажити прогрес зон. Спробуй зайти ще раз.", en = "Failed to load zone progress. Please rejoin." },
	["Не удалось загрузить перерождения. Попробуй зайти ещё раз."] = { uk = "Не вдалося завантажити переродження. Спробуй зайти ще раз.", en = "Failed to load rebirths. Please rejoin." },
	["Подожди, загружаются твои данные."] = { uk = "Зачекай, завантажуються твої дані.", en = "Please wait, your data is loading." },
	["Эта зона уже открыта."] = { uk = "Ця зона вже відкрита.", en = "This zone is already unlocked." },
	["Сначала открой предыдущую зону."] = { uk = "Спочатку відкрий попередню зону.", en = "Unlock the previous zone first." },
	["Не удалось найти баланс денег."] = { uk = "Не вдалося знайти баланс грошей.", en = "Could not find your coin balance." },
	["Эта зона ещё закрыта. Сначала открой предыдущую."] = { uk = "Ця зона ще закрита. Спочатку відкрий попередню.", en = "This zone is locked. Unlock the previous one first." },
	["Сначала открой Галактическую зону."] = { uk = "Спочатку відкрий Галактичну зону.", en = "Unlock the Galactic Zone first." },
	["Встань на площадку перерождения."] = { uk = "Стань на майданчик переродження.", en = "Stand on the rebirth pad." },
	["Не удалось сохранить перерождение. Попробуй ещё раз."] = { uk = "Не вдалося зберегти переродження. Спробуй ще раз.", en = "Could not save rebirth. Please try again." },
	["Не удалось сбросить зоны. Ничего не изменено, попробуй ещё раз."] = { uk = "Не вдалося скинути зони. Нічого не змінено, спробуй ще раз.", en = "Could not reset zones. Nothing was changed, please try again." },
	["Инвентарь:"] = { uk = "Інвентар:", en = "Inventory:" },
	["Удача сервера:"] = { uk = "Удача сервера:", en = "Server Luck:" },
	["Твоя удача:"] = { uk = "Твоя удача:", en = "Your Luck:" },
	["Шанс мутации:"] = { uk = "Шанс мутації:", en = "Mutation Chance:" },
	["КРИСТАЛЛЫ:"] = { uk = "КРИСТАЛИ:", en = "CRYSTALS:" },
	["Награда:"] = { uk = "Нагорода:", en = "Reward:" },
	["Загрузка..."] = { uk = "Завантаження...", en = "Loading..." },
	["Ожидание задания..."] = { uk = "Очікування завдання...", en = "Waiting for quest..." },
	["Всплески мутаций, Золотой час и скидки -20% на кейсы"] = { uk = "Сплески мутацій, Золота година та знижки −20% на кейси", en = "Mutation Surges, Golden Hour & −20% off cases" },
	["ДО СЛЕДУЮЩЕГО СОБЫТИЯ"] = { uk = "ДО НАСТУПНОЇ ПОДІЇ", en = "NEXT EVENT IN" },
	["СЛЕДУЮЩЕЕ СОБЫТИЕ СКОРО..."] = { uk = "НАСТУПНА ПОДІЯ НЕЗАБАРОМ...", en = "NEXT EVENT SOON..." },
	["ДЕНЬ · ЕЖЕДНЕВНЫЙ ВХОД"] = { uk = "ДЕНЬ · ЩОДЕННИЙ ВХІД", en = "DAY · DAILY LOGIN" },
	["Награда за день получена"] = { uk = "Нагороду за день отримано", en = "Daily reward claimed" },
	["Новый день начнётся через 00:00:00"] = { uk = "Новий день почнеться через 00:00:00", en = "New day starts in 00:00:00" },
	["КОНТРАКТЫ НА СЕГОДНЯ"] = { uk = "КОНТРАКТИ НА СЬОГОДНІ", en = "TODAY'S CONTRACTS" },
	["0 ИЗ 0 ВЫПОЛНЕНО"] = { uk = "0 З 0 ВИКОНАНО", en = "0 OF 0 COMPLETED" },
	["СЕРВЕРНЫЙ БУСТ · АКТИВЕН"] = { uk = "СЕРВЕРНИЙ БУСТ · АКТИВНИЙ", en = "SERVER BOOST · ACTIVE" },
	["Удача сервера продлена"] = { uk = "Удачу сервера продовжено", en = "Server luck extended" },
	["Удача сервера активирована"] = { uk = "Удачу сервера активовано", en = "Server luck activated" },
	["СЕРВЕРНОЕ СООБЩЕНИЕ"] = { uk = "СЕРВЕРНЕ ПОВІДОМЛЕННЯ", en = "SERVER MESSAGE" },
	["Объявление сервера"] = { uk = "Оголошення сервера", en = "Server announcement" },
	["🗳 ГОЛОСОВАНИЕ СЕРВЕРА"] = { uk = "🗳 ГОЛОСУВАННЯ СЕРВЕРА", en = "🗳 SERVER POLL" },
	["АКТИВНОЕ НА СЕРВЕРЕ"] = { uk = "АКТИВНЕ НА СЕРВЕРІ", en = "ACTIVE ON SERVER" },
	["Открытие кейсов"] = { uk = "Відкриття кейсів", en = "Case Opening" },
	["Всплески мутаций, Золотой час и скидки −20% на кейсы"] = { uk = "Сплески мутацій, Золота година та знижки −20% на кейси", en = "Mutation Surges, Golden Hour & −20% case discounts" },
	["⚡ ВСПЛЕСК МУТАЦИЙ"] = { uk = "⚡ СПЛЕСК МУТАЦІЙ", en = "⚡ MUTATION SURGE" },
	["Шанс на мутации и редкие проки увеличен в 2 раза!"] = { uk = "Шанс на мутації та рідкісні проки збільшено у 2 рази!", en = "Mutation & rare proc chance doubled (×2)!" },
	["👑 ЗОЛОТОЙ ЧАС"] = { uk = "👑 ЗОЛОТА ГОДИНА", en = "👑 GOLDEN HOUR" },
	["Удача сервера +65%!"] = { uk = "Удача сервера +65%!", en = "Server luck +65%!" },
	["🔥 СКИДКА НА ВСЕ КЕЙСЫ −20%"] = { uk = "🔥 ЗНИЖКА НА ВСІ КЕЙСИ −20%", en = "🔥 −20% OFF ALL CASES" },
	["Все денежные кейсы дешевле на 20%! Лови момент!"] = { uk = "Усі грошові кейси дешевші на 20%! Лови момент!", en = "All coin cases are 20% cheaper! Grab the deal!" },
	["🌀 АНОМАЛИЯ УДАЧИ"] = { uk = "🌀 АНОМАЛІЯ УДАЧІ", en = "🌀 LUCK ANOMALY" },
	["Удача сервера взлетела до ×2.5 на 4 минуты!"] = { uk = "Удача сервера злетіла до ×2.5 на 4 хвилини!", en = "Server luck surged to ×2.5 for 4 minutes!" },
	["Создатель включил буст удачи для всех игроков!"] = { uk = "Творець увімкнув буст удачі для всіх гравців!", en = "Creator enabled a luck boost for everyone!" },
	["Шанс на мутации увеличен на всех серверах!"] = { uk = "Шанс на мутації збільшено на всіх серверах!", en = "Mutation chance boosted across all servers!" },
	["Загрузка заданий..."] = { uk = "Завантаження завдань...", en = "Loading quests..." },
	["Контракт ещё не выполнен."] = { uk = "Контракт ще не виконано.", en = "Contract is not complete yet." },
	["Доступ запрещён."] = { uk = "Доступ заборонено.", en = "Access denied." },
	["Подожди долю секунды."] = { uk = "Зачекай мить.", en = "Wait a split second." },
	["Актуальный статус загружен."] = { uk = "Актуальний статус завантажено.", en = "Latest status loaded." },
	["Разминка"] = { uk = "Розминка", en = "Warm-Up" },
	["Открой 10 любых кейсов"] = { uk = "Відкрий 10 будь-яких кейсів", en = "Open any 10 cases" },
	["Серьёзный заход"] = { uk = "Серйозний захід", en = "Serious Run" },
	["Открой 35 любых кейсов"] = { uk = "Відкрий 35 будь-яких кейсів", en = "Open any 35 cases" },
	["Марафон открытий"] = { uk = "Марафон відкриттів", en = "Opening Marathon" },
	["Открой 80 любых кейсов за день"] = { uk = "Відкрий 80 будь-яких кейсів за день", en = "Open 80 cases in a day" },
	["Охотник за аномалией"] = { uk = "Мисливець за аномалією", en = "Anomaly Hunter" },
	["Выбей 1 предмет с любой мутацией"] = { uk = "Вибий 1 предмет із будь-якою мутацією", en = "Unbox 1 mutated item" },
	["Коллекционер мутаций"] = { uk = "Колекціонер мутацій", en = "Mutation Collector" },
	["Выбей 3 предмета с мутацией за день"] = { uk = "Вибий 3 предмети з мутацією за день", en = "Unbox 3 mutated items today" },
	["На гребне удачи"] = { uk = "На гребені удачі", en = "Lucky Streak" },
	["Выбей 2 предмета редкости «Тайное» или выше"] = { uk = "Вибий 2 предмети рідкості «Таємне» або вище", en = "Unbox 2 Covert+ items" },
	["Оборот капитала"] = { uk = "Обіг капіталу", en = "Capital Flow" },
	["Продай 8 предметов из инвентаря"] = { uk = "Продай 8 предметів з інвентарю", en = "Sell 8 items from inventory" },
	["Крупный сбыт"] = { uk = "Великий продаж", en = "Big Sale" },
	["Продай 25 предметов из инвентаря"] = { uk = "Продай 25 предметів з інвентарю", en = "Sell 25 items from inventory" },
	["Быстрые пальцы"] = { uk = "Швидкі пальці", en = "Quick Fingers" },
	["Нажми кнопку заработка 40 раз"] = { uk = "Натисни кнопку заробітку 40 разів", en = "Tap the earn button 40 times" },
	["Турбо-клик"] = { uk = "Турбо-клік", en = "Turbo Click" },
	["Нажми кнопку заработка 120 раз"] = { uk = "Натисни кнопку заробітку 120 разів", en = "Tap the earn button 120 times" },
	["УДАЧА +20%"] = { uk = "УДАЧА +20%", en = "LUCK +20%" },
	["Удача +20%"] = { uk = "Удача +20%", en = "Luck +20%" },
	["Больше шансов на редкий дроп"] = { uk = "Більше шансів на рідкісний дроп", en = "Higher chance for rare drops" },
	["Увеличивает множитель удачи при открытии кейсов на 20%. Работает вместе с твоими админскими настройками удачи."] = { uk = "Збільшує множник удачі при відкритті кейсів на 20%. Працює разом з адмін-налаштуваннями удачі.", en = "Increases your case luck multiplier by 20%. Stacks with server & admin boosts." },
	["АУКЦИОН: СВОИ УСЛОВИЯ"] = { uk = "АУКЦІОН: ВЛАСНІ УМОВИ", en = "AUCTION: CUSTOM RULES" },
	["Аукцион без ограничений"] = { uk = "Аукціон без обмежень", en = "Unlimited Auction" },
	["Своя цена и срок до 48 часов"] = { uk = "Своя ціна й термін до 48 годин", en = "Custom price & duration up to 48h" },
	["Снимает минимальную цену лота и позволяет выбрать любой срок объявления от 1 минуты до 48 часов."] = { uk = "Знімає мінімальну ціну лота й дозволяє вибрати термін від 1 хвилини до 48 годин.", en = "Removes minimum listing price and allows any duration from 1 min to 48 hours." },
	["КОПИЛКА ×3"] = { uk = "СКАРБНИЧКА ×3", en = "PIGGY BANK ×3" },
	["Копилка ×3"] = { uk = "Скарбничка ×3", en = "Piggy Bank ×3" },
	["Тройной доход каждый час"] = { uk = "Потрійний дохід щогодини", en = "Triple hourly income" },
	["Утроит скорость начисления дохода от предметов в бомбе-копилке. Уже накопленная сумма не умножается задним числом."] = { uk = "Потроїть швидкість доходу від предметів у скарбничці. Уже накопичена сума не множиться.", en = "Triples Piggy Bank hourly income rate. Already stored profit is unchanged." },
	["VIP-СТАТУС"] = { uk = "VIP-СТАТУС", en = "VIP STATUS" },
	["VIP-Статус"] = { uk = "VIP-Статус", en = "VIP Status" },
	["Премиум-пакет навсегда"] = { uk = "Преміум-пакет назавжди", en = "Permanent Premium Bundle" },
	["+25% удачи, +25% мутации, копилка ×1.5, −15% скидка на кейсы, +50 слотов и золотой тег [VIP] в чате и топах."] = { uk = "+25% удачі, +25% мутації, скарбничка ×1.5, знижка −15% на кейси, +50 слотів та золотий тег [VIP].", en = "+25% luck, +25% mutation, ×1.5 Piggy Bank, −15% case discount, +50 slots & gold [VIP] tag." },
	["ТУРБО-ПРОКРУТ"] = { uk = "ТУРБО-ПРОКРУТ", en = "TURBO SPIN" },
	["Турбо-прокрут навсегда"] = { uk = "Турбо-прокрут назавжди", en = "Permanent Turbo Spin" },
	["Навсегда ×2.5 быстрее"] = { uk = "Назавжди ×2.5 швидше", en = "Permanent ×2.5 faster" },
	["Постоянно ускоряет анимацию прокрута всех кейсов и машины мутаций в 2.5 раза без ожидания."] = { uk = "Постійно прискорює анімацію прокруту кейсів і машини мутацій у 2.5 раза.", en = "Permanently speeds up all case and mutation machine animations by 2.5×." },
	["БЕЗДОННЫЙ ИНВЕНТАРЬ"] = { uk = "БЕЗДОННИЙ ІНВЕНТАР", en = "MEGA INVENTORY" },
	["Бездонный инвентарь (+150)"] = { uk = "Бездонний інвентар (+150)", en = "Mega Inventory (+150)" },
	["+150 слотов навсегда"] = { uk = "+150 слотів назавжди", en = "+150 permanent slots" },
	["Расширяет вместимость инвентаря на 150 предметов навсегда (складывается с бонусом VIP: до 700 слотов)."] = { uk = "Розширює місткість інвентарю на 150 предметів назавжди (разом із VIP: до 700 слотів).", en = "Expands inventory capacity by 150 slots permanently (stacks with VIP up to 700)." },
	["УМНЫЙ АВТО-ПРОДАВЕЦ"] = { uk = "РОЗУМНИЙ АВТОПРОДАВЕЦЬ", en = "SMART AUTO-SELLER" },
	["Умный авто-продавец"] = { uk = "Розумний автопродавець", en = "Smart Auto-Seller" },
	["Фильтр по редкости и цене"] = { uk = "Фільтр за рідкістю та ціною", en = "Rarity & price filter" },
	["Открывает в инвентаре фильтр автопродажи дешёвых скинов по редкости сразу в баланс (редкие не трогает)."] = { uk = "Відкриває в інвентарі фільтр автопродажу дешевих скінів одразу в баланс (рідкісні не чіпає).", en = "Unlocks inventory auto-sell filter by rarity straight to coins (keeps rare items)." },
	["МАСТЕР АПГРЕЙДА"] = { uk = "МАЙСТЕР АПГРЕЙДУ", en = "UPGRADE MASTER" },
	["Мастер апгрейда (+8%)"] = { uk = "Майстер апгрейду (+8%)", en = "Upgrade Master (+8%)" },
	["+8% бонус к шансу"] = { uk = "+8% бонус до шансу", en = "+8% chance bonus" },
	["Навсегда добавляет +8% к базовому шансу успеха апгрейда (резерв и атрибут для системы шансов; завод 4ч гарантирует +1 тир)."] = { uk = "Назавжди додає +8% до базового шансу успіху апгрейду (завод 4год гарантує +1 тір).", en = "Permanently adds +8% base upgrade chance (4h factory guarantees +1 tier)." },
	["МУЛЬТИ-ОТКРЫТИЕ +2"] = { uk = "МУЛЬТИ-ВІДКРИТТЯ +2", en = "MULTI-OPEN +2" },
	["Мульти-открытие (+2 кейса)"] = { uk = "Мульти-відкриття (+2 кейси)", en = "Multi-Open (+2 cases)" },
	["До 10 кейсов за раз"] = { uk = "До 10 кейсів за раз", en = "Up to 10 cases at once" },
	["Увеличивает твой личный лимит одновременного открытия кейсов на +2 (совместимо с серверным лимитом, максимум 10)."] = { uk = "Збільшує твій особистий ліміт одночасного відкриття кейсів на +2 (максимум 10).", en = "Increases your personal multi-open limit by +2 (up to server cap of 10)." },
	["УДАЧА x2"] = { uk = "УДАЧА x2", en = "LUCK x2" },
	["Удача x2"] = { uk = "Удача x2", en = "Luck x2" },
	["ЛИЧНЫЙ БУСТ РЕДКОГО ДРОПА"] = { uk = "ОСОБИСТИЙ БУСТ РІДКІСНОГО ДРОПУ", en = "PERSONAL RARE DROP BOOST" },
	["Удваивает личную удачу при выпадении редких предметов. Таймер идёт только пока ты находишься в игре."] = { uk = "Подвоює особисту удачу на рідкісні предмети. Таймер іде лише поки ти в грі.", en = "Doubles your personal luck for rare drops. Timer counts only while online." },
	["15 МИН"] = { uk = "15 ХВ", en = "15 MIN" },
	["20 МИН"] = { uk = "20 ХВ", en = "20 MIN" },
	["30 МИН"] = { uk = "30 ХВ", en = "30 MIN" },
	["КОПИЛКА x2"] = { uk = "СКАРБНИЧКА x2", en = "PIGGY BANK x2" },
	["Копилка x2"] = { uk = "Скарбничка x2", en = "Piggy Bank x2" },
	["СКЛАДЫВАЕТСЯ С ПОСТОЯННЫМ x3"] = { uk = "СКЛАДАЄТЬСЯ З ПОСТІЙНИМ x3", en = "STACKS WITH PERMANENT x3" },
	["Удваивает доход бомбы-копилки. Вместе с постоянным x3 общий множитель составит x6."] = { uk = "Подвоює дохід скарбнички. Разом із постійним x3 загальний множник буде x6.", en = "Doubles Piggy Bank income. With permanent x3, total multiplier becomes x6." },
	["УДАЧА СЕРВЕРА x2"] = { uk = "УДАЧА СЕРВЕРА x2", en = "SERVER LUCK x2" },
	["Удача сервера x2"] = { uk = "Удача сервера x2", en = "Server Luck x2" },
	["ДЛЯ ВСЕХ ИГРОКОВ ЭТОГО СЕРВЕРА"] = { uk = "ДЛЯ ВСІХ ГРАВЦІВ ЦЬОГО СЕРВЕРА", en = "FOR EVERYONE ON THIS SERVER" },
	["Удваивает удачу всему серверу. В общем объявлении появится ник игрока, запустившего буст."] = { uk = "Подвоює удачу всьому серверу. В оголошенні з'явиться нік гравця, який запустив буст.", en = "Doubles luck for the entire server and announces your name!" },
	["БЫСТРЫЙ ПРОКРУТ"] = { uk = "ШВИДКИЙ ПРОКРУТ", en = "FAST SPIN" },
	["Быстрый прокрут"] = { uk = "Швидкий прокрут", en = "Fast Spin" },
	["ЛИЧНО ×2.5 СКОРОСТИ"] = { uk = "ОСОБИСТО ×2.5 ШВИДКОСТІ", en = "PERSONAL ×2.5 SPEED" },
	["Ускоряет анимацию прокрута кейсов и машины мутаций в 2.5 раза на 20 минут. Повторная покупка продлевает таймер."] = { uk = "Прискорює анімацію кейсів і машини мутацій у 2.5 раза на 20 хв. Повторна покупка подовжує таймер.", en = "Speeds up case & mutation animations by 2.5× for 20 min. Re-buying extends timer." },
	["ВСПЛЕСК МУТАЦИЙ x2"] = { uk = "СПЛЕСК МУТАЦІЙ x2", en = "MUTATION SURGE x2" },
	["Всплеск мутаций x2"] = { uk = "Сплеск мутацій x2", en = "Mutation Surge x2" },
	["ЛИЧНЫЙ ШАНС МУТАЦИЙ ×2"] = { uk = "ОСОБИСТИЙ ШАНС МУТАЦІЙ ×2", en = "PERSONAL MUTATION CHANCE ×2" },
	["Удваивает твой личный шанс мутации при открытии кейсов на 15 минут. Складывается с VIP и серверным бустом."] = { uk = "Подвоює твій особистий шанс мутації на 15 хв. Складається з VIP та серверним бустом.", en = "Doubles your mutation chance for 15 min. Stacks with VIP & server boosts." },
	["ФОКУС АПГРЕЙДА +10%"] = { uk = "ФОКУС АПГРЕЙДУ +10%", en = "UPGRADE FOCUS +10%" },
	["Фокус апгрейда +10%"] = { uk = "Фокус апгрейду +10%", en = "Upgrade Focus +10%" },
	["ЛИЧНЫЙ БОНУС НА 20 МИН"] = { uk = "ОСОБИСТИЙ БОНУС НА 20 ХВ", en = "PERSONAL BONUS FOR 20 MIN" },
	["Добавляет +10% бонуса к шансу апгрейда на 20 минут (складывается с «Мастер апгрейда +8%» — итого +18%)."] = { uk = "Додає +10% бонусу до шансу апгрейду на 20 хв (разом із «Майстер +8%» — усього +18%).", en = "Adds +10% upgrade chance for 20 min (stacks with Upgrade Master +8% = +18%)." },
	["МЕГА-МУТАЦИИ СЕРВЕРА x2"] = { uk = "МЕГА-МУТАЦІЇ СЕРВЕРА x2", en = "SERVER MEGA-MUTATIONS x2" },
	["Мега-мутации сервера x2"] = { uk = "Мега-мутації сервера x2", en = "Server Mega-Mutations x2" },
	["ДЛЯ ВСЕХ ИГРОКОВ СЕРВЕРА"] = { uk = "ДЛЯ ВСІХ ГРАВЦІВ СЕРВЕРА", en = "FOR ALL SERVER PLAYERS" },
	["Удваивает шанс мутаций всему серверу на 15 минут. Глобальное объявление с твоим ником и строка в левом виджете."] = { uk = "Подвоює шанс мутацій усьому серверу на 15 хв. Оголошення з твоїм ніком та рядок у віджеті.", en = "Doubles mutation chance server-wide for 15 min with global announcement!" },
	["КРИСТАЛЛЫ • ВРЕМЕННЫЕ БУСТЫ • ПОСТОЯННЫЕ УЛУЧШЕНИЯ"] = { uk = "КРИСТАЛИ • ТИМЧАСОВІ БУСТИ • ПОСТІЙНІ ПОКРАЩЕННЯ", en = "CRYSTALS • TEMP BOOSTS • PERMANENT UPGRADES" },
	["Временные бусты продлеваются при повторной покупке."] = { uk = "Тимчасові бусти подовжуються при повторній покупці.", en = "Temporary boosts stack when purchased again." },
	["ПОПОЛНЕНИЕ КРИСТАЛЛОВ"] = { uk = "ПОПОВНЕННЯ КРИСТАЛІВ", en = "TOP UP CRYSTALS" },
	["💎 ПОПОЛНЕНИЕ КРИСТАЛЛОВ"] = { uk = "💎 ПОПОВНЕННЯ КРИСТАЛІВ", en = "💎 TOP UP CRYSTALS" },
	["ВРЕМЕННЫЕ БУСТЫ"] = { uk = "ТИМЧАСОВІ БУСТИ", en = "TEMP BOOSTS" },
	["НАВСЕГДА / УЛУЧШЕНИЯ"] = { uk = "НАЗАВЖДИ / ПОКРАЩЕННЯ", en = "PERMANENT / UPGRADES" },
	["ПОСТОЯННЫЕ УЛУЧШЕНИЯ"] = { uk = "ПОСТІЙНІ ПОКРАЩЕННЯ", en = "PERMANENT UPGRADES" },
	["ГОТОВ К ПОКУПКЕ"] = { uk = "ГОТОВИЙ ДО ПОКУПКИ", en = "READY TO BUY" },
	["✓ УЖЕ КУПЛЕНО"] = { uk = "✓ ВЖЕ КУПЛЕНО", en = "✓ ALREADY OWNED" },
	["✓ НАВСЕГДА ТВОЁ"] = { uk = "✓ НАЗАВЖДИ ТВОЄ", en = "✓ YOURS FOREVER" },
	["ТОЛЬКО ЗА ROBUX"] = { uk = "ЛИШЕ ЗА ROBUX", en = "ROBUX ONLY" },
	["КУПИТЬ ЗА ROBUX"] = { uk = "КУПИТИ ЗА ROBUX", en = "BUY FOR ROBUX" },
	["ЗАГРУЖАЕМ ЦЕНУ..."] = { uk = "ЗАВАНТАЖУЄМО ЦІНУ...", en = "LOADING PRICE..." },
	["PRODUCT ID НЕ ЗАДАН"] = { uk = "PRODUCT ID НЕ ВКАЗАНО", en = "PRODUCT ID NOT SET" },
	["GAME PASS ID НЕ ЗАДАН"] = { uk = "GAME PASS ID НЕ ВКАЗАНО", en = "GAME PASS ID NOT SET" },
	["Не удалось связаться с магазином. Попробуй ещё раз."] = { uk = "Не вдалося зв'язатися з магазином. Спробуй ще раз.", en = "Could not reach the shop. Please try again." },
	["Покупка отменена."] = { uk = "Покупку скасовано.", en = "Purchase cancelled." },
	["Улучшение куплено навсегда!"] = { uk = "Покращення куплено назавжди!", en = "Permanent upgrade unlocked!" },
	["Загружаем данные магазина..."] = { uk = "Завантажуємо дані магазину...", en = "Loading shop data..." },
	["Проверяем покупку…"] = { uk = "Перевіряємо покупку…", en = "Verifying purchase…" },
	["Покупка подтверждена! Улучшение активировано."] = { uk = "Покупку підтверджено! Покращення активовано.", en = "Purchase confirmed! Upgrade activated." },
	["Буст запущен. Повторная покупка продлит таймер."] = { uk = "Буст запущено. Повторна покупка подовжить таймер.", en = "Boost started. Buying again extends the timer." },
	["Оплата подтверждена. Буст активирован и таймер продлён."] = { uk = "Оплату підтверджено. Буст активовано та таймер подовжено.", en = "Payment confirmed. Boost activated & extended." },
	["Не удалось открыть покупку. Попробуй ещё раз."] = { uk = "Не вдалося відкрити покупку. Спробуй ще раз.", en = "Could not open purchase prompt. Try again." },
	["ПОЛОЖИ ДО 6 СКИНОВ И ПОЛУЧАЙ ПАССИВНЫЙ ДОХОД"] = { uk = "ПОКЛАДИ ДО 6 СКІНІВ ТА ОТРИМУЙ ПАСИВНИЙ ДОХІД", en = "PUT UP TO 6 SKINS FOR PASSIVE INCOME" },
	["ДОХОД В ЧАС"] = { uk = "ДОХІД ЗА ГОДИНУ", en = "INCOME / HOUR" },
	["НАКОПЛЕНО"] = { uk = "НАКОПИЧЕНО", en = "ACCUMULATED" },
	["ДО ОСТАНОВКИ"] = { uk = "ДО ЗУПИНКИ", en = "TIME LEFT" },
	["ЗАБРАТЬ ДОХОД  •  0$"] = { uk = "ЗАБРАТИ ДОХІД  •  0$", en = "COLLECT  •  0$" },
	["Подойди к копилке и нажми на любой свободный слот."] = { uk = "Підійди до скарбнички й натисни на будь-який вільний слот.", en = "Walk up to Piggy Bank and tap an empty slot." },
	["СЛОТЫ КОПИЛКИ • 0 / 6"] = { uk = "СЛОТИ СКАРБНИЧКИ • 0 / 6", en = "PIGGY SLOTS • 0 / 6" },
	["В банке: 0$"] = { uk = "У банку: 0$", en = "In bank: 0$" },
	["ИНВЕНТАРЬ • ВЫБОР СКИНА"] = { uk = "ІНВЕНТАР • ВИБІР СКІНА", en = "INVENTORY • PICK SKIN" },
	["Поиск по названию, редкости или кейсу..."] = { uk = "Пошук за назвою, рідкістю або кейсом...", en = "Search by name, rarity or case..." },
	["Найдено: 0"] = { uk = "Знайдено: 0", en = "Found: 0" },
	["ПОЛОЖИТЬ"] = { uk = "ПОКЛАСТИ", en = "DEPOSIT" },
	["+ ПОЛОЖИТЬ СКИН"] = { uk = "+ ПОКЛАСТИ СКІН", en = "+ ADD SKIN" },
	["Загружаем копилку..."] = { uk = "Завантажуємо скарбничку...", en = "Loading Piggy Bank..." },
	["Загружаем данные профиля…"] = { uk = "Завантажуємо дані профілю…", en = "Loading profile data…" },
	["Кладём скин в копилку..."] = { uk = "Кладемо скін у скарбничку...", en = "Depositing skin..." },
	["Не удалось положить скин."] = { uk = "Не вдалося покласти скін.", en = "Could not deposit skin." },
	["Все 6 слотов копилки заняты."] = { uk = "Усі 6 слотів скарбнички зайняті.", en = "All 6 Piggy Bank slots are full." },
	["Инвентарь пуст — открой кейс, чтобы положить скин в копилку."] = { uk = "Інвентар порожній — відкрий кейс, щоб покласти скін у скарбничку.", en = "Inventory empty — open a case first." },
	["Нажми на предмет или кнопку «ПОЛОЖИТЬ», чтобы отправить скин в выбранный слот."] = { uk = "Натисни на предмет або кнопку «ПОКЛАСТИ», щоб відправити скін у слот.", en = "Tap an item or DEPOSIT to place it in the selected slot." },
	["Копилка доступна со второй зоны — открой её в меню зон."] = { uk = "Скарбничка доступна з другої зони — відкрий її в меню зон.", en = "Piggy Bank unlocks in Zone 2 — unlock it in Zones menu." },
	["Ты не у копилки: слоты и доход видны, а положить/забрать скин можно рядом с ней."] = { uk = "Ти не біля скарбнички: слоти видно, а змінювати їх можна поруч із нею.", en = "Move closer to the Piggy Bank to add or remove skins." },
	["Скин положен в копилку!"] = { uk = "Скін покладено у скарбничку!", en = "Skin added to Piggy Bank!" },
	["Скин возвращён в инвентарь. Прибыль сохранена."] = { uk = "Скін повернуто в інвентар. Прибуток збережено.", en = "Skin returned to inventory. Profit kept." },
	["Пока нет прибыли для вывода. Подожди немного."] = { uk = "Поки немає прибутку для виведення. Зачекай трохи.", en = "No profit to collect yet. Wait a bit." },
	["Нажми на любой свободный слот ниже, чтобы выбрать скин из инвентаря."] = { uk = "Натисни на будь-який вільний слот нижче, щоб вибрати скін.", en = "Tap any empty slot below to pick a skin." },
	["Скин не выбран"] = { uk = "Скін не вибрано", en = "No skin selected" },
	["Нажми «+ ДОБАВИТЬ В СЛОТ #1 / #2 / #3» ниже — откроется окно инвентаря с поиском и сортировкой скинов."] = { uk = "Натисни «+ ДОДАТИ В СЛОТ #1 / #2 / #3» нижче, щоб відкрити інвентар.", en = "Tap + ADD TO SLOT #1 / #2 / #3 below to pick a skin." },
	["СЛОТЫ АПГРЕЙДЕРА (0 / 3)"] = { uk = "СЛОТИ АПГРЕЙДЕРА (0 / 3)", en = "UPGRADER SLOTS (0 / 3)" },
	["🎒 ИНВЕНТАРЬ • ВЫБОР СКИНА"] = { uk = "🎒 ІНВЕНТАР • ВИБІР СКІНА", en = "🎒 INVENTORY • PICK SKIN" },
	["Поиск по названию скина (AK-47, AWP, Glock...)"] = { uk = "Пошук за назвою скіна (AK-47, AWP, Glock...)", en = "Search skin name (AK-47, AWP, Glock...)" },
	["Показано: 0 из 0"] = { uk = "Показано: 0 з 0", en = "Showing: 0 of 0" },
	["○ ТОЛЬКО ПОДХОДЯЩИЕ"] = { uk = "○ ЛИШЕ ВІДПОВІДНІ", en = "○ ELIGIBLE ONLY" },
	["✓ ТОЛЬКО ПОДХОДЯЩИЕ"] = { uk = "✓ ЛИШЕ ВІДПОВІДНІ", en = "✓ ELIGIBLE ONLY" },
	["ИДЁТ АПГРЕЙД"] = { uk = "ЙДЕ АПГРЕЙД", en = "UPGRADING" },
	["✅ ГОТОВО"] = { uk = "✅ ГОТОВО", en = "✅ READY" },
	["ЗАБРАТЬ СКИН"] = { uk = "ЗАБРАТИ СКІН", en = "CLAIM SKIN" },
	["УЖЕ FN"] = { uk = "ВЖЕ FN", en = "MAX FN" },
	["НЕТ СЛОТА"] = { uk = "НЕМАЄ СЛОТА", en = "NO SLOT" },
	["Нельзя улучшить"] = { uk = "Не можна покращити", en = "Cannot upgrade" },
	["СЛОТЫ ЗАНЯТЫ"] = { uk = "СЛОТИ ЗАЙНЯТІ", en = "SLOTS FULL" },
	["Все слоты заняты"] = { uk = "Усі слоти зайняті", en = "All slots full" },
	["Загрузка инвентаря..."] = { uk = "Завантаження інвентарю...", en = "Loading inventory..." },
	["Загрузка слотов и инвентаря..."] = { uk = "Завантаження слотів та інвентарю...", en = "Loading slots & inventory..." },
	["Инвентарь пуст"] = { uk = "Інвентар порожній", en = "Inventory empty" },
	["Ничего не найдено"] = { uk = "Нічого не знайдено", en = "Nothing found" },
	["Нет подходящих скинов"] = { uk = "Немає відповідних скінів", en = "No eligible skins" },
	["Все твои скины уже достигли максимального качества (FN)."] = { uk = "Усі твої скіни вже максимальної якості (FN).", en = "All your skins are already Factory New (FN)." },
	["Ошибка связи с сервером. Попробуй ещё раз."] = { uk = "Помилка зв'язку з сервером. Спробуй ще раз.", en = "Server connection error. Please try again." },
	["ОЖИДАЕТ ПОДТВЕРЖДЕНИЯ\n(нажми, чтобы заменить)"] = { uk = "ОЧІКУЄ ПІДТВЕРДЖЕННЯ\n(натисни, щоб замінити)", en = "PENDING CONFIRMATION\n(tap to replace)" },
	["Скин уже максимального качества (FN)!"] = { uk = "Скін уже максимальної якості (FN)!", en = "Skin is already Factory New (FN)!" },
	["Подойди ближе к ⚙️ Апгрейдеру."] = { uk = "Підійди ближче до ⚙️ Апгрейдера.", en = "Move closer to ⚙️ Upgrader." },
	["Выбери мутацию, положи 1–3 скина и запусти машину"] = { uk = "Обери мутацію, поклади 1–3 скіни та запусти машину", en = "Pick a mutation, add 1–3 skins & spin" },
	["Перерождений: 0"] = { uk = "Перероджень: 0", en = "Rebirths: 0" },
	["СЛОТЫ · 1–3 СКИНА"] = { uk = "СЛОТИ · 1–3 СКІНИ", en = "SLOTS · 1–3 SKINS" },
	["МУТ"] = { uk = "МУТ", en = "MUT" },
	["✕ СНЯТЬ"] = { uk = "✕ ЗНЯТИ", en = "✕ REMOVE" },
	["Комиссия за ролл: $0"] = { uk = "Комісія за рол: $0", en = "Roll fee: $0" },
	["Баланс: $0"] = { uk = "Баланс: $0", en = "Balance: $0" },
	["АВТОПРОКРУТ: ВЫКЛ"] = { uk = "АВТОПРОКРУТ: ВИМК", en = "AUTO-SPIN: OFF" },
	["АВТОПРОКРУТ: ВКЛ"] = { uk = "АВТОПРОКРУТ: УВІМК", en = "AUTO-SPIN: ON" },
	["Крутит сам, пока есть скины и деньги"] = { uk = "Крутить сам, поки є скіни та гроші", en = "Spins automatically while skins & coins last" },
	["Пока нет доступных скинов — открой кейс."] = { uk = "Поки немає доступних скінів — відкрий кейс.", en = "No skins available — open a case first." },
	["ВЫБЕРИ СКИН ДЛЯ МУТАЦИИ"] = { uk = "ОБЕРИ СКІН ДЛЯ МУТАЦІЇ", en = "PICK SKIN TO MUTATE" },
	["БЕЗ МУТАЦИИ"] = { uk = "БЕЗ МУТАЦІЇ", en = "NO MUTATION" },
	["С МУТАЦИЕЙ"] = { uk = "З МУТАЦІЄЮ", en = "MUTATED" },
	["ПОСЛЕДНЯЯ УДАЧА: —"] = { uk = "ОСТАННЯ УДАЧА: —", en = "LAST DROP: —" },
	["ЦЕЛЬ АВТОСТОПА"] = { uk = "ЦІЛЬ АВТОСТОПУ", en = "AUTO-STOP TARGET" },
	["КРУТИМ…"] = { uk = "КРУТИМО…", en = "SPINNING…" },
	["СЛОТЫ ПУСТЫ"] = { uk = "СЛОТИ ПОРОЖНІ", en = "SLOTS EMPTY" },
	["НЕ ХВАТАЕТ ДЕНЕГ"] = { uk = "БРАКУЄ ГРОШЕЙ", en = "NOT ENOUGH COINS" },
	["ЗАБИРАЕМ…"] = { uk = "ЗАБИРАЄМО…", en = "CLAIMING…" },
	["МУТАЦИЯ ИДЁТ…"] = { uk = "МУТАЦІЯ ЙДЕ…", en = "MUTATING…" },
	["МУТАЦИЯ ВЫПАЛА"] = { uk = "МУТАЦІЯ ВИПАЛА", en = "MUTATION HIT" },
	["МУТАЦИЯ ВЫПАЛА ЧАСТИЧНО"] = { uk = "МУТАЦІЯ ВИПАЛА ЧАСТКОВО", en = "PARTIAL MUTATION HIT" },
	["НОВЫХ МУТАЦИЙ НЕТ"] = { uk = "НОВИХ МУТАЦІЙ НЕМАЄ", en = "NO NEW MUTATIONS" },
	["АВТОСТОП · ЦЕЛЬ ПОЙМАНА"] = { uk = "АВТОСТОП · ЦІЛЬ СПІЙМАНА", en = "AUTO-STOP · TARGET HIT" },
	["АВТОПРОКРУТ ОСТАНОВЛЕН"] = { uk = "АВТОПРОКРУТ ЗУПИНЕНО", en = "AUTO-SPIN STOPPED" },
	["СЕРВЕР НЕ ОТВЕТИЛ"] = { uk = "СЕРВЕР НЕ ВІДПОВІВ", en = "SERVER TIMEOUT" },
	["ПРОКРУТ НЕ НАЧАТ"] = { uk = "ПРОКРУТ НЕ ПОЧАТО", en = "SPIN NOT STARTED" },
	["Не хватает денег на следующий прокрут"] = { uk = "Бракує грошей на наступний прокрут", en = "Not enough coins for next spin" },
	["Скины с мутацией ждут в слотах"] = { uk = "Скіни з мутацією чекають у слотах", en = "Mutated skins waiting in slots" },
	["Цель автостопа: не выбрана (любая мутация)"] = { uk = "Ціль автостопу: не обрана (будь-яка)", en = "Auto-stop target: any mutation" },
	["Автостоп: без цели · крутит любую мутацию"] = { uk = "Автостоп: без цілі · крутить будь-яку", en = "Auto-stop: any mutation" },
	["ЗОЛОТО И ЛЁД"] = { uk = "ЗОЛОТО Й ЛІД", en = "GOLD & ICE" },
	["0 КРИСТАЛЛОВ"] = { uk = "0 КРИСТАЛІВ", en = "0 CRYSTALS" },
	["ВСЕ ЛОТЫ"] = { uk = "ВСІ ЛОТИ", en = "ALL LOTS" },
	["МОИ ЛОТЫ"] = { uk = "МОЇ ЛОТИ", en = "MY LOTS" },
	["ИСТОРИЯ ПРОДАЖ"] = { uk = "ІСТОРІЯ ПРОДАЖІВ", en = "SALES HISTORY" },
	["+ ВЫСТАВИТЬ"] = { uk = "+ ВИСТАВИТИ", en = "+ LIST ITEM" },
	["НА АУКЦИОНЕ ПОКА ПУСТО"] = { uk = "НА АУКЦІОНІ ПОКИ ПОРОЖНЬО", en = "AUCTION IS EMPTY" },
	["Выставь первый предмет!"] = { uk = "Вистав перший предмет!", en = "List the first item!" },
	["ВЫСТАВИТЬ ПРЕДМЕТ"] = { uk = "ВИСТАВИТИ ПРЕДМЕТ", en = "LIST AN ITEM" },
	["ВЫСТАВИТЬ"] = { uk = "ВИСТАВИТИ", en = "LIST" },
	["1. Выбери предмет"] = { uk = "1. Обери предмет", en = "1. Pick an item" },
	["Поиск предмета..."] = { uk = "Пошук предмета...", en = "Search item..." },
	["2. Цена и валюта (минимум — рыночная стоимость)"] = { uk = "2. Ціна й валюта (мінімум — ринкова вартість)", en = "2. Price & currency (min = market value)" },
	["Цена"] = { uk = "Ціна", en = "Price" },
	["3. Срок объявления"] = { uk = "3. Термін оголошення", en = "3. Listing duration" },
	["СВОЙ СРОК (МИН.)"] = { uk = "СВІЙ ТЕРМІН (ХВ)", en = "CUSTOM DURATION (MIN)" },
	["1–2880 минут"] = { uk = "1–2880 хвилин", en = "1–2880 minutes" },
	["ПОДРОБНОСТИ ПРЕДМЕТА"] = { uk = "ДЕТАЛІ ПРЕДМЕТА", en = "ITEM DETAILS" },
	["Итоговая цена:"] = { uk = "Підсумкова ціна:", en = "Total price:" },
	["Сумма ставки"] = { uk = "Сума ставки", en = "Bid amount" },
	["СДЕЛАТЬ СТАВКУ"] = { uk = "ЗРОБИТИ СТАВКУ", en = "PLACE BID" },
	["ОСТАЛОСЬ ДО КОНЦА ТОРГОВ: --:--:--"] = { uk = "ДО КІНЦЯ ТОРГІВ: --:--:--", en = "TIME LEFT: --:--:--" },
	["ИДУТ ТОРГИ"] = { uk = "ЙДУТЬ ТОРГИ", en = "LIVE BIDDING" },
	["СНЯТЬ ЛОТ"] = { uk = "ЗНЯТИ ЛОТ", en = "CANCEL LOT" },
	["ПРОДАНО ЗА"] = { uk = "ПРОДАНО ЗА", en = "SOLD FOR" },
	["ЗАВЕРШЁННЫЙ АУКЦИОН"] = { uk = "ЗАВЕРШЕНИЙ АУКЦІОН", en = "ENDED AUCTION" },
	["ЗАВЕРШЁННЫХ ПРОДАЖ ПОКА НЕТ"] = { uk = "ЗАВЕРШЕНИХ ПРОДАЖІВ ПОКИ НЕМАЄ", en = "NO COMPLETED SALES YET" },
	["Здесь появятся завершённые аукционы."] = { uk = "Тут з'являться завершені аукціони.", en = "Completed auctions will appear here." },
	["У ТЕБЯ ПОКА НЕТ АКТИВНЫХ ЛОТОВ"] = { uk = "У ТЕБЕ ПОКИ НЕМАЄ АКТИВНИХ ЛОТІВ", en = "NO ACTIVE LOTS YET" },
	["Выставь предмет, чтобы начать торги."] = { uk = "Вистав предмет, щоб почати торги.", en = "List an item to start bidding." },
	["Рыночная стоимость:"] = { uk = "Ринкова вартість:", en = "Market value:" },
	["Базовая стоимость:"] = { uk = "Базова вартість:", en = "Base value:" },
	["Множитель мутации:"] = { uk = "Множник мутації:", en = "Mutation mult.:" },
	["Стартовая цена:"] = { uk = "Стартова ціна:", en = "Starting price:" },
	["Текущая ставка:"] = { uk = "Поточна ставка:", en = "Current bid:" },
	["Следующая минимальная ставка:"] = { uk = "Наступна мінімальна ставка:", en = "Next minimum bid:" },
	["Количество ставок:"] = { uk = "Кількість ставок:", en = "Bids:" },
	["Продавец:"] = { uk = "Продавець:", en = "Seller:" },
	["Покупатель:"] = { uk = "Покупець:", en = "Buyer:" },
	["Текущий лидер:"] = { uk = "Поточний лідер:", en = "Leading bidder:" },
	["ставок пока нет"] = { uk = "ставок поки немає", en = "no bids yet" },
	["Окончание:"] = { uk = "Закінчення:", en = "Ends:" },
	["Цена продажи:"] = { uk = "Ціна продажу:", en = "Sale price:" },
	["Продавец получил:"] = { uk = "Продавець отримав:", en = "Seller received:" },
	["Дата продажи:"] = { uk = "Дата продажу:", en = "Sold date:" },
	["Кейс:"] = { uk = "Кейс:", en = "Case:" },
	["30 мин"] = { uk = "30 хв", en = "30 min" },
	["1 час"] = { uk = "1 год", en = "1 hour" },
	["2 часа"] = { uk = "2 год", en = "2 hours" },
	["5 часов"] = { uk = "5 год", en = "5 hours" },
	["12 часов"] = { uk = "12 год", en = "12 hours" },
	["24 часа"] = { uk = "24 год", en = "24 hours" },
	["48 часов"] = { uk = "48 год", en = "48 hours" },
	["Время не указано"] = { uk = "Час не вказано", en = "No time set" },
	["Сначала выбери предмет"] = { uk = "Спочатку обери предмет", en = "Select an item first" },
	["Сначала выбери предмет."] = { uk = "Спочатку обери предмет.", en = "Select an item first." },
	["Введи сумму ставки."] = { uk = "Введи суму ставки.", en = "Enter a bid amount." },
	["Введи целую сумму больше нуля."] = { uk = "Введи цілу суму більше нуля.", en = "Enter a whole number > 0." },
	["Цена ниже минимальной для этого предмета."] = { uk = "Ціна нижча за мінімальну для цього предмета.", en = "Price is below item minimum." },
	["Срок: от 1 до 2880 минут (48 часов)."] = { uk = "Термін: від 1 до 2880 хвилин (48 год).", en = "Duration: 1 to 2880 min (48h)." },
	["Предмет выставлен на аукцион!"] = { uk = "Предмет виставлено на аукціон!", en = "Item listed on auction!" },
	["Ставка принята! Ты лидируешь."] = { uk = "Ставку прийнято! Ти лідируєш.", en = "Bid placed! You are leading." },
	["Объявление снято. Предмет возвращён."] = { uk = "Оголошення знято. Предмет повернуто.", en = "Listing cancelled. Item returned." },
	["⇄ ВЫБЕРИ ИГРОКА"] = { uk = "⇄ ОБЕРИ ГРАВЦЯ", en = "⇄ PICK PLAYER" },
	["ПРИГЛАШЕНИЕ НА ОБМЕН"] = { uk = "ЗАПРОШЕННЯ НА ОБМІН", en = "TRADE INVITE" },
	["✓ ПРИНЯТЬ"] = { uk = "✓ ПРИЙНЯТИ", en = "✓ ACCEPT" },
	["X ОТКЛОНИТЬ"] = { uk = "X ВІДХИЛИТИ", en = "X DECLINE" },
	["ТВОЙ ИНВЕНТАРЬ"] = { uk = "ТВІЙ ІНВЕНТАР", en = "YOUR INVENTORY" },
	["ПРЕДЛОЖЕНИЕ ИГРОКА"] = { uk = "ПРОПОЗИЦІЯ ГРАВЦЯ", en = "PARTNER OFFER" },
	["Пока ничего не предложено"] = { uk = "Поки нічого не запропоновано", en = "Nothing offered yet" },
	["В твоём предложении: 0"] = { uk = "У твоїй пропозиції: 0", en = "In your offer: 0" },
	["Предлагает игрок: 0"] = { uk = "Пропонує гравець: 0", en = "Partner offers: 0" },
	["Сумма: 0$"] = { uk = "Сума: 0$", en = "Total: 0$" },
	["ГОТОВ К ОБМЕНУ"] = { uk = "ГОТОВИЙ ДО ОБМІНУ", en = "READY TO TRADE" },
	["ОТМЕНИТЬ ГОТОВНОСТЬ"] = { uk = "СКАСУВАТИ ГОТОВНІСТЬ", en = "UNREADY" },
	["ОТМЕНИТЬ ОБМЕН"] = { uk = "СКАСУВАТИ ОБМІН", en = "CANCEL TRADE" },
	["Выполняется обмен..."] = { uk = "Виконується обмін...", en = "Completing trade..." },
	["Обмен успешно завершён!"] = { uk = "Обмін успішно завершено!", en = "Trade completed!" },
	["Отправляем приглашение..."] = { uk = "Надсилаємо запрошення...", en = "Sending invite..." },
	["Пока нет свободных игроков"] = { uk = "Поки немає вільних гравців", en = "No available players" },
	["Можно добавить максимум 20 предметов"] = { uk = "Можна додати максимум 20 предметів", en = "Max 20 items allowed" },
	["Обмен отменён"] = { uk = "Обмін скасовано", en = "Trade cancelled" },
	["Предложение изменено — готовность сброшена!"] = { uk = "Пропозицію змінено — готовність скинуто!", en = "Offer changed — ready reset!" },
	["СТАТИСТИКА  •  КОЛЛЕКЦИЯ  •  ДОСТИЖЕНИЯ"] = { uk = "СТАТИСТИКА  •  КОЛЕКЦІЯ  •  ДОСЯГНЕННЯ", en = "STATS  •  COLLECTION  •  ACHIEVEMENTS" },
	["ХАРАКТЕРИСТИКИ ПРЕДМЕТА"] = { uk = "ХАРАКТЕРИСТИКИ ПРЕДМЕТА", en = "ITEM DETAILS" },
	["Название предмета"] = { uk = "Назва предмета", en = "Item name" },
	["БАЗОВАЯ СТОИМОСТЬ"] = { uk = "БАЗОВА ВАРТІСТЬ", en = "BASE VALUE" },
	["МУТАЦИЯ"] = { uk = "МУТАЦІЯ", en = "MUTATION" },
	["ИТОГОВАЯ СТОИМОСТЬ"] = { uk = "ПІДСУМКОВА ВАРТІСТЬ", en = "FINAL VALUE" },
	["КЕЙС"] = { uk = "КЕЙС", en = "CASE" },
	["ХАРАКТЕРИСТИКИ"] = { uk = "ХАРАКТЕРИСТИКИ", en = "STATISTICS" },
	["ЦЕНА КОЛЛЕКЦИИ"] = { uk = "ЦІНА КОЛЕКЦІЇ", en = "COLLECTION VALUE" },
	["ЛУЧШИЕ ПРЕДМЕТЫ"] = { uk = "НАЙКРАЩІ ПРЕДМЕТИ", en = "BEST ITEMS" },
	["Топ-6 по стоимости с учётом мутаций"] = { uk = "Топ-6 за вартістю з урахуванням мутацій", en = "Top 6 items by mutated value" },
	["ПРЕДМЕТЫ"] = { uk = "ПРЕДМЕТИ", en = "ITEMS" },
	["ИСТОРИЯ АУКЦИОНОВ"] = { uk = "ІСТОРІЯ АУКЦІОНІВ", en = "AUCTION HISTORY" },
	["ПОСЛЕДНИЕ ПОКУПКИ · 5"] = { uk = "ОСТАННІ ПОКУПКИ · 5", en = "RECENT BUYS · 5" },
	["Покупок пока нет"] = { uk = "Покупок поки немає", en = "No purchases yet" },
	["ПОСЛЕДНИЕ ПРОДАЖИ · 10"] = { uk = "ОСТАННІ ПРОДАЖІ · 10", en = "RECENT SALES · 10" },
	["Продаж пока нет"] = { uk = "Продажів поки немає", en = "No sales yet" },
	["Последние покупки и продажи игрока"] = { uk = "Останні покупки та продажі гравця", en = "Player's latest buys & sales" },
	["ПОКА НЕТ ПРЕДМЕТОВ\n\nОткрой кейсы, чтобы здесь\nпоявились твои лучшие находки"] = { uk = "ПОКИ НЕМАЄ ПРЕДМЕТІВ\n\nВідкрий кейси, щоб тут\nз'явилися найкращі знахідки", en = "NO ITEMS YET\n\nOpen cases to display\nyour best pulls here" },
	["Стартовый кейс"] = { uk = "Стартовий кейс", en = "Starter Case" },
	["📦 ОКНО КЕЙСА"] = { uk = "📦 ВІКНО КЕЙСА", en = "📦 CASE WINDOW" },
	["ВЫПАВШИЙ ДРОП"] = { uk = "ВИПАВШИЙ ДРОП", en = "DROPPED ITEM" },
	["СТОП АВТО"] = { uk = "СТОП АВТО", en = "STOP AUTO" },
	["АВТО: ВЫКЛ"] = { uk = "АВТО: ВИМК", en = "AUTO: OFF" },
	["АВТО: ВКЛ"] = { uk = "АВТО: УВІМК", en = "AUTO: ON" },
	["СОДЕРЖИМОЕ КЕЙСА (НАЖМИ НА СКИН ДЛЯ ДЕТАЛЕЙ)"] = { uk = "ВМІСТ КЕЙСА (НАТИСНИ НА СКІН ДЛЯ ДЕТАЛЕЙ)", en = "CASE CONTENTS (TAP SKIN FOR DETAILS)" },
	["ОТКРЫТЬ (БЕСПЛАТНО)"] = { uk = "ВІДКРИТИ (БЕЗКОШТОВНО)", en = "OPEN (FREE)" },
	["Стоимость открытия: БЕСПЛАТНО"] = { uk = "Вартість відкриття: БЕЗКОШТОВНО", en = "Open cost: FREE" },
	["ГОТОВО • БЕСПЛАТНО"] = { uk = "ГОТОВО • БЕЗКОШТОВНО", en = "READY • FREE" },
	["Информация о скине"] = { uk = "Інформація про скін", en = "Skin Info" },
	["ШАНС ВЫПАДЕНИЯ"] = { uk = "ШАНС ВИПАДІННЯ", en = "DROP CHANCE" },
	["СТОИМОСТЬ ПРОДАЖИ"] = { uk = "ВАРТІСТЬ ПРОДАЖУ", en = "SELL VALUE" },
	["ИЗ КАКОГО КЕЙСА"] = { uk = "З ЯКОГО КЕЙСА", en = "SOURCE CASE" },
	["Из инвентаря"] = { uk = "З інвентарю", en = "From inventory" },
	["Секретный скин"] = { uk = "Секретний скін", en = "Secret Skin" },
	["Вторая лента: BS–FN (×0.55..×1.50)"] = { uk = "Друга стрічка: BS–FN (×0.55..×1.50)", en = "2nd reel: BS–FN (×0.55..×1.50)" },
	["Вторая лента: без мутации или ×2–×15"] = { uk = "Друга стрічка: без мутації або ×2–×15", en = "2nd reel: none or ×2–×15" },
	["Раскроется при выпадении: BS–FN (×0.55..×1.50)"] = { uk = "Розкриється при випадінні: BS–FN (×0.55..×1.50)", en = "Revealed on drop: BS–FN (×0.55..×1.50)" },
	["КАТАЛОГ КЕЙСОВ"] = { uk = "КАТАЛОГ КЕЙСІВ", en = "CASE CATALOG" },
	["Автопродажа хлама: ВЫКЛЮЧЕНА"] = { uk = "Автопродаж мотлоху: ВИМКНЕНО", en = "Junk auto-sell: OFF" },
	["АВТОПРОДАЖА"] = { uk = "АВТОПРОДАЖ", en = "AUTO-SELL" },
	["Порог ($)"] = { uk = "Поріг ($)", en = "Threshold ($)" },
	["ПРЕСЕТЫ И ФИЛЬТР СРАЗУ ПРОДАЮТ ПОДХОДЯЩИЕ СКИНЫ"] = { uk = "ПРЕСЕТИ Й ФІЛЬТР ОДРАЗУ ПРОДАЮТЬ СКІНИ", en = "PRESETS & FILTER SELL MATCHING SKINS" },
	["Сумма"] = { uk = "Сума", en = "Amount" },
	["АВТОПРОДАЖА ВЫКЛ. Пороги и умный фильтр сразу продают подходящие скины."] = { uk = "АВТОПРОДАЖ ВИМК. Пороги й розумний фільтр одразу продають скіни.", en = "AUTO-SELL OFF. Threshold & smart filter sell matching skins." },
	["ШИРП+АРМ."] = { uk = "ШИРВ+АРМ.", en = "CONS+MIL" },
	["ДО ЗАСЕКР."] = { uk = "ДО ЗАСЕКР.", en = "UP TO CLASS." },
	["ДО ТАЙНОГО"] = { uk = "ДО ТАЄМНОГО", en = "UP TO COVERT" },
	["Умный фильтр:"] = { uk = "Розумний фільтр:", en = "Smart filter:" },
	["Купи в магазине"] = { uk = "Купи в магазині", en = "Buy in shop" },
	["По редкости:"] = { uk = "За рідкістю:", en = "By rarity:" },
	["Введи сумму больше 0$!"] = { uk = "Введи суму більше 0$!", en = "Enter amount > 0$!" },
	["Продажа за $  |  Автопродажа: порог цены и фильтр редкости. Применение продаёт подходящие скины сразу."] = { uk = "Продаж за $  |  Автопродаж: поріг ціни та фільтр рідкості.", en = "Sell for $  |  Auto-sell: price cap & rarity filter." },
	["Инвентарь пока пуст — открой кейс, чтобы выбить первый скин!"] = { uk = "Інвентар поки порожній — відкрий кейс, щоб вибити перший скін!", en = "Inventory is empty — open a case for your first skin!" },
	["ХРАНИЛИЩЕ"] = { uk = "СХОВИЩЕ", en = "VAULT" },
	["ЗАПОЛНЕНИЕ   0 / 50"] = { uk = "ЗАПОВНЕННЯ   0 / 50", en = "USED   0 / 50" },
	["ДОБАВИТЬ ПРЕДМЕТЫ"] = { uk = "ДОДАТИ ПРЕДМЕТИ", en = "ADD ITEMS" },
	["ВЫНУТЬ (0)"] = { uk = "ВИЙНЯТИ (0)", en = "WITHDRAW (0)" },
	["Добавь скины из своего инвентаря"] = { uk = "Додай скіни зі свого інвентарю", en = "Add skins from your inventory" },
	["ВЫБЕРИ ПРЕДМЕТЫ"] = { uk = "ОБЕРИ ПРЕДМЕТИ", en = "PICK ITEMS" },
	["СТАРТОВОЕ ХРАНИЛИЩЕ"] = { uk = "СТАРТОВЕ СХОВИЩЕ", en = "STARTER VAULT" },
	["СТАРТОВОЕ\nХРАНИЛИЩЕ"] = { uk = "СТАРТОВЕ\nСХОВИЩЕ", en = "STARTER\nVAULT" },
	["ПРЕМИУМ\nХРАНИЛИЩЕ"] = { uk = "ПРЕМІУМ\nСХОВИЩЕ", en = "PREMIUM\nVAULT" },
	["ЭЛИТНОЕ\nХРАНИЛИЩЕ"] = { uk = "ЕЛІТНЕ\nСХОВИЩЕ", en = "ELITE\nVAULT" },
	["В ИНВЕНТАРЬ"] = { uk = "В ІНВЕНТАР", en = "TO INVENTORY" },
	["ОТКРЫТИЕ ПОЗЖЕ"] = { uk = "ВІДКРИТТЯ ПІЗНІШЕ", en = "UNLOCKS LATER" },
	["В хранилище не хватает места."] = { uk = "У сховищі бракує місця.", en = "Not enough space in vault." },
	["Нечего продавать"] = { uk = "Нічого продавати", en = "Nothing to sell" },
	["КЕЙСЫ ЗА КРИСТАЛЛЫ 💎"] = { uk = "КЕЙСИ ЗА КРИСТАЛИ 💎", en = "CRYSTAL CASES 💎" },
	["БЕСПЛАТНЫЕ КЕЙСЫ 🎁"] = { uk = "БЕЗКОШТОВНІ КЕЙСИ 🎁", en = "FREE CASES 🎁" },
	["СТАРТОВАЯ КОЛЛЕКЦИЯ"] = { uk = "СТАРТОВА КОЛЕКЦІЯ", en = "STARTER COLLECTION" },
	["КОЛЛЕКЦИЯ «СПЕКТР»"] = { uk = "КОЛЕКЦІЯ «СПЕКТР»", en = "SPECTRUM COLLECTION" },
	["КОЛЛЕКЦИЯ «ГАММА»"] = { uk = "КОЛЕКЦІЯ «ГАММА»", en = "GAMMA COLLECTION" },
	["КОЛЛЕКЦИЯ «ХРОМ»"] = { uk = "КОЛЕКЦІЯ «ХРОМ»", en = "CHROME COLLECTION" },
	["ТЕНЕВАЯ СЕРИЯ"] = { uk = "ТІНЬОВА СЕРІЯ", en = "SHADOW SERIES" },
	["КОЛЛЕКЦИЯ «ЛЕГЕНДЫ»"] = { uk = "КОЛЕКЦІЯ «ЛЕГЕНДИ»", en = "LEGENDS COLLECTION" },
	["КОЛЛЕКЦИЯ «СТИХИИ»"] = { uk = "КОЛЕКЦІЯ «СТИХІЇ»", en = "ELEMENTS COLLECTION" },
	["ДРУГИЕ КОЛЛЕКЦИИ"] = { uk = "ІНШІ КОЛЕКЦІЇ", en = "OTHER COLLECTIONS" },
	["КОЛЛЕКЦИЯ «ТРОФЕИ»"] = { uk = "КОЛЕКЦІЯ «ТРОФЕЇ»", en = "TROPHY COLLECTION" },
	["КОЛЛЕКЦИЯ «АРСЕНАЛ»"] = { uk = "КОЛЕКЦІЯ «АРСЕНАЛ»", en = "ARSENAL COLLECTION" },
	["БЕСПЛАТНЫЕ"] = { uk = "БЕЗКОШТОВНІ", en = "FREE" },
	["СТАРТОВАЯ"] = { uk = "СТАРТОВА", en = "STARTER" },
	["КОЛЛЕКЦИЯ"] = { uk = "КОЛЕКЦІЯ", en = "COLLECTION" },
	["ТЕНЕВАЯ"] = { uk = "ТІНЬОВА", en = "SHADOW" },
	["ДРУГИЕ"] = { uk = "ІНШІ", en = "OTHER" },
	["Открываем кейс..."] = { uk = "Відкриваємо кейс...", en = "Opening case..." },
	["Автопрокрут недоступен для бесплатного кейса."] = { uk = "Автопрокрут недоступний для безкоштовного кейса.", en = "Auto-spin unavailable for free case." },
	["✦ УЛЬТРА-РЕДКИЙ ТРОФЕЙ ✦"] = { uk = "✦ УЛЬТРА-РІДКІСНИЙ ТРОФЕЙ ✦", en = "✦ ULTRA-RARE TROPHY ✦" },
	["✦ УЛЬТРА-РЕДКИЙ ТРОФЕЙ"] = { uk = "✦ УЛЬТРА-РІДКІСНИЙ ТРОФЕЙ", en = "✦ ULTRA-RARE TROPHY" },
	["Повторный прокрут: скин, износ и мутация..."] = { uk = "Повторний прокрут: скін, знос і мутація...", en = "Re-spin: skin, wear & mutation..." },
	["Ожидание остановки лент..."] = { uk = "Очікування зупинки стрічок...", en = "Waiting for reels..." },
	["Знак вопроса выпал! Повторный прокрут: скин, износ и мутация..."] = { uk = "Знак питання випав! Повторний прокрут...", en = "Mystery dropped! Re-spinning skin, wear & mutation..." },
	["1. СКИН (СЕКРЕТНЫЙ ТРОФЕЙ)"] = { uk = "1. СКІН (СЕКРЕТНИЙ ТРОФЕЙ)", en = "1. SKIN (SECRET TROPHY)" },
	["2. ИЗНОС"] = { uk = "2. ЗНОС", en = "2. WEAR" },
	["3. МУТАЦИЯ"] = { uk = "3. МУТАЦІЯ", en = "3. MUTATION" },
	["Определяем мутацию..."] = { uk = "Визначаємо мутацію...", en = "Rolling mutation..." },
	["Предмет подтверждён сервером и добавлен в инвентарь!"] = { uk = "Предмет підтверджено сервером і додано в інвентар!", en = "Item confirmed & added to inventory!" },
	["Не удалось открыть кейс."] = { uk = "Не вдалося відкрити кейс.", en = "Failed to open case." },
	["КРУТИМ..."] = { uk = "КРУТИМО...", en = "SPINNING..." },
	["👑 ГЛОБАЛЬНАЯ АДМИН-ПАНЕЛЬ"] = { uk = "👑 ГЛОБАЛЬНА АДМІН-ПАНЕЛЬ", en = "👑 GLOBAL ADMIN PANEL" },
	["💡 Идеи"] = { uk = "💡 Ідеї", en = "💡 Ideas" },
	["Модуль предложений ещё загружается..."] = { uk = "Модуль пропозицій ще завантажується...", en = "Suggestions module is still loading..." },
	["Готово к управлению всеми серверами."] = { uk = "Готово до керування всіма серверами.", en = "Ready to control all servers." },
	["Ивенты"] = { uk = "Івенти", en = "Events" },
	["Бусты всем"] = { uk = "Бусти всім", en = "Global Boosts" },
	["Экран и опросы"] = { uk = "Екран і опитування", en = "Screen & Polls" },
	["Валюта и удача"] = { uk = "Валюта й удача", en = "Currency & Luck" },
	["🎯 Личная подкрутка (только мне)"] = { uk = "🎯 Особиста підкрутка (лише мені)", en = "🎯 Personal Rig (Self Only)" },
	["ПРИМЕНИТЬ ПОДКРУТКУ (МНЕ)"] = { uk = "ЗАСТОСУВАТИ (МЕНІ)", en = "APPLY RIG (SELF)" },
	["Авто / Обычный ролл"] = { uk = "Авто / Звичайний рол", en = "Auto / Normal Roll" },
	["Режим: Авто / Обычный ролл"] = { uk = "Режим: Авто / Звичайний рол", en = "Mode: Auto / Normal Roll" },
	["Статус: ВЫКЛ • не влияет на других игроков"] = { uk = "Статус: ВИМК • не впливає на інших гравців", en = "Status: OFF • self only" },
	["Статус: ВЫКЛ • работают честные шансы и удача"] = { uk = "Статус: ВИМК • чесні шанси й удача", en = "Status: OFF • fair odds active" },
	["Статус прокрута: стандартная скорость (×1)"] = { uk = "Статус прокруту: стандартна швидкість (×1)", en = "Spin status: normal speed (×1)" },
	["ЗАПУСТИТЬ ГОЛОСОВАНИЕ"] = { uk = "ЗАПУСТИТИ ГОЛОСУВАННЯ", en = "START POLL" },
	["ЗАКРЫТЬ ОПРОС"] = { uk = "ЗАКРИТИ ОПИТУВАННЯ", en = "END POLL" },
	["ОТПРАВИТЬ СООБЩЕНИЕ ВСЕМ ИГРОКАМ"] = { uk = "НАДІСЛАТИ ВСІМ ГРАВЦЯМ", en = "BROADCAST TO ALL" },
	["⏱ ПРОДЛИТЬ ИВЕНТ"] = { uk = "⏱ ПОДОВЖИТИ ІВЕНТ", en = "⏱ EXTEND EVENT" },
	["🛑 ОСТАНОВИТЬ"] = { uk = "🛑 ЗУПИНИТИ", en = "🛑 STOP" },
	["ВКЛЮЧИТЬ УДАЧУ ВСЕМ"] = { uk = "УВІМКНУТИ УДАЧУ ВСІМ", en = "ENABLE GLOBAL LUCK" },
	["ВКЛЮЧИТЬ БУСТ МУТАЦИЙ"] = { uk = "УВІМКНУТИ БУСТ МУТАЦІЙ", en = "ENABLE MUTATION BOOST" },
	["ВКЛЮЧИТЬ БЫСТРЫЙ ПРОКРУТ (×3)"] = { uk = "УВІМКНУТИ ШВИДКИЙ ПРОКРУТ (×3)", en = "ENABLE FAST SPIN (×3)" },
	["СТОП / НОРМА"] = { uk = "СТОП / НОРМА", en = "STOP / NORMAL" },
	["ПРИМЕНИТЬ ЛИМИТ"] = { uk = "ЗАСТОСУВАТИ ЛІМІТ", en = "APPLY LIMIT" },
	["Удача сброшена до 1×"] = { uk = "Удачу скинуто до 1×", en = "Luck reset to 1×" },
	["Личная подкрутка сброшена и выключена"] = { uk = "Особисту підкрутку скинуто й вимкнено", en = "Personal rig cleared" },
	["TOP БОГАЧЕЙ"] = { uk = "ТОП БАГАТІЇВ", en = "TOP RICHEST" },
	["TOP ПО ВРЕМЕНИ"] = { uk = "ТОП ЗА ЧАСОМ", en = "TOP PLAYTIME" },
	["ВРЕМЯ В ИГРЕ"] = { uk = "ЧАС У ГРІ", en = "TIME PLAYED" },
	["TOP ДРОПОВ"] = { uk = "ТОП ДРОПІВ", en = "TOP DROPS" },
	["ЛУЧШАЯ НАХОДКА"] = { uk = "НАЙКРАЩА ЗНАХІДКА", en = "BEST FIND" },
	["TOP ОТКРЫТИЙ"] = { uk = "ТОП ВІДКРИТТІВ", en = "TOP OPENINGS" },
	["ОТКРЫТО КЕЙСОВ"] = { uk = "ВІДКРИТО КЕЙСІВ", en = "CASES OPENED" },
	["Кейс «Спектр света»"] = { uk = "Кейс «Спектр світла»", en = "Spectrum Light Case" },
	["Кейс «Двойной спектр»"] = { uk = "Кейс «Подвійний спектр»", en = "Dual Spectrum Case" },
	["Кейс «Сны и тени»"] = { uk = "Кейс «Сни й тіні»", en = "Dreams & Shadows Case" },
	["Кейс «Вольтаж»"] = { uk = "Кейс «Вольтаж»", en = "Voltage Case" },
	["Кейс «Переворот»"] = { uk = "Кейс «Переворот»", en = "Revolution Case" },
	["Кейс «Трещина»"] = { uk = "Кейс «Тріщина»", en = "Fracture Case" },
	["Кейс «Гадюка»"] = { uk = "Кейс «Гадюка»", en = "Viper Case" },
	["Кейс «Последний раунд»"] = { uk = "Кейс «Останній раунд»", en = "Final Round Case" },
	["Кейс «Линия огня»"] = { uk = "Кейс «Лінія вогню»", en = "Line of Fire Case" },
	["Кейс «Закрытый сектор»"] = { uk = "Кейс «Закритий сектор»", en = "Restricted Sector Case" },
	["Кейс «Призрачный спектр»"] = { uk = "Кейс «Примарний спектр»", en = "Ghost Spectrum Case" },
	["Кейс «Тёмный спектр»"] = { uk = "Кейс «Темний спектр»", en = "Dark Spectrum Case" },
	["Кейс «Гамма-импульс»"] = { uk = "Кейс «Гамма-імпульс»", en = "Gamma Pulse Case" },
	["Кейс «Гамма-взрыв»"] = { uk = "Кейс «Гамма-вибух»", en = "Gamma Burst Case" },
	["Кейс «Хром»"] = { uk = "Кейс «Хром»", en = "Chrome Case" },
	["Кейс «Хром II»"] = { uk = "Кейс «Хром II»", en = "Chrome II Case" },
	["Кейс «Хром III»"] = { uk = "Кейс «Хром III»", en = "Chrome III Case" },
	["Кейс «Сумеречный»"] = { uk = "Кейс «Сутінковий»", en = "Twilight Case" },
	["Кейс «Барабан»"] = { uk = "Кейс «Барабан»", en = "Revolver Case" },
	["Кейс «Каратель»"] = { uk = "Кейс «Каратель»", en = "Punisher Case" },
	["Кейс «Следопыт»"] = { uk = "Кейс «Слідопит»", en = "Pathfinder Case" },
	["Кейс «Перчаточный»"] = { uk = "Кейс «Рукавичковий»", en = "Glove Case" },
	["Кейс «Морозный натиск»"] = { uk = "Кейс «Морозний натиск»", en = "Frost Rush Case" },
	["Кейс «Пламя феникса»"] = { uk = "Кейс «Полум'я фенікса»", en = "Phoenix Flame Case" },
	["Кейс «Прорыв»"] = { uk = "Кейс «Прорив»", en = "Breakout Case" },
	["Кейс «Авангард»"] = { uk = "Кейс «Авангард»", en = "Vanguard Case" },
	["Кейс «Огненный рубеж»"] = { uk = "Кейс «Вогняний рубіж»", en = "Firefront Case" },
	["Кейс «Раскол»"] = { uk = "Кейс «Розкол»", en = "Shattered Case" },
	["Кейс «Клык»"] = { uk = "Кейс «Ікло»", en = "Fang Case" },
	["Кейс «Глубокий прилив»"] = { uk = "Кейс «Глибокий приплив»", en = "Deep Tide Case" },
	["Кейс «Юбилейный»"] = { uk = "Кейс «Ювілейний»", en = "Anniversary Case" },
	["Кейс «Турнирный»"] = { uk = "Кейс «Турнірний»", en = "Tournament Case" },
	["Кейс «Зимний трофей»"] = { uk = "Кейс «Зимовий трофей»", en = "Winter Trophy Case" },
	["Кейс «Летний трофей»"] = { uk = "Кейс «Літній трофей»", en = "Summer Trophy Case" },
	["Кейс «Арсенал III»"] = { uk = "Кейс «Арсенал III»", en = "Arsenal III Case" },
	["Кейс «Арсенал II»"] = { uk = "Кейс «Арсенал II»", en = "Arsenal II Case" },
	["Кейс «Тёмный союз»"] = { uk = "Кейс «Темний союз»", en = "Dark Alliance Case" },
	["Кейс «Жар»"] = { uk = "Кейс «Жар»", en = "Heatwave Case" },
	["Кейс «Выставка»"] = { uk = "Кейс «Виставка»", en = "Gallery Case" },
	["Кейс «Храбрый клинок»"] = { uk = "Кейс «Хоробрий клинок»", en = "Bravo Blade Case" },
	["Кейс «Классика»"] = { uk = "Кейс «Класика»", en = "Classic Case" },
	["Сет I — «Аурелия»"] = { uk = "Сет I — «Аурелія»", en = "Set I — «Aurelia»" },
	["Сет II — «Серафина»"] = { uk = "Сет II — «Серафіна»", en = "Set II — «Seraphina»" },
	["Сет III — «Амброзия»"] = { uk = "Сет III — «Амброзія»", en = "Set III — «Ambrosia»" },
	["Сет IV — «Фантазма»"] = { uk = "Сет IV — «Фантазма»", en = "Set IV — «Phantasma»" },
	["Мега-мутации: "] = { uk = "Мега-мутації: ", en = "Mega-Mutations: " },
	["Лимит: ×"] = { uk = "Ліміт: ×", en = "Limit: ×" },
}

-- Исходные английские строки -> RU / UK
LocalizationConfig.PHRASES_EN = {
	["⚙ ADMIN PRO"] = { ru = "⚙ АДМИН PRO", uk = "⚙ АДМІН PRO" },
	["ADMIN PRO"] = { ru = "АДМИН PRO", uk = "АДМІН PRO" },
	["AZ"] = { ru = "АЯ", uk = "АЯ" },
}

-- Упорядоченные Lua-шаблоны динамических строк (UTF-8 безопасные)
LocalizationConfig.PATTERNS = {
	{ "^ИНВЕНТАРЬ%s*%((%d+)%)$", "ІНВЕНТАР (%1)", "INVENTORY (%1)" },
	{ "^ИНВЕНТАРЬ\\n%((%d+)%)$", "ІНВЕНТАР\n(%1)", "INVENTORY\n(%1)" },
	{ "^ИНВЕНТАРЬ%s+(%d+)$", "ІНВЕНТАР %1", "INVENTORY %1" },
	{ "^ДЕНЬ%s+(%d+)$", "ДЕНЬ %1", "DAY %1" },
	{ "^ЗОНА%s+(%d+)$", "ЗОНА %1", "ZONE %1" },
	{ "^ЗОНА\\n(.+)$", "ЗОНА\n%1", "ZONE\n%1" },
	{ "^СЛОТ #(%d+)$", "СЛОТ #%1", "SLOT #%1" },
	{ "^→ СЛОТ #(%d+)$", "→ СЛОТ #%1", "→ SLOT #%1" },
	{ "^%+(%d+)%% к удаче$", "+%1%% до удачі", "+%1%% luck" },
	{ "^%+ В СЛОТ #(%d+)$", "+ У СЛОТ #%1", "+ TO SLOT #%1" },
	{ "^%+ В СЛОТ (%d+)$", "+ У СЛОТ %1", "+ TO SLOT %1" },
	{ "^ВЫБРАН СЛОТ (%d+)$", "ОБРАНО СЛОТ %1", "SELECTED SLOT %1" },
	{ "^СВОБОДЕН СЛОТ #?(%d+)$", "ВІЛЬНИЙ СЛОТ #%1", "FREE SLOT #%1" },
	{ "^ВЫБРАНО • СЛОТ #(%d+)$", "ОБРАНО • СЛОТ #%1", "SELECTED • SLOT #%1" },
	{ "^СЛОТЫ КОПИЛКИ • (%d+) / (%d+)$", "СЛОТИ СКАРБНИЧКИ • %1 / %2", "PIGGY SLOTS • %1 / %2" },
	{ "^СЛОТЫ АПГРЕЙДЕРА %((%d+) / (%d+)%)(.*)$", "СЛОТИ АПГРЕЙДЕРА (%1 / %2)%3", "UPGRADER SLOTS (%1 / %2)%3" },
	{ "^В банке: (.*)$", "У банку: %1", "In bank: %1" },
	{ "^Найдено: (%d+) / (%d+)$", "Знайдено: %1 / %2", "Found: %1 / %2" },
	{ "^Найдено: (%d+)$", "Знайдено: %1", "Found: %1" },
	{ "^Показано: (%d+) из (%d+)$", "Показано: %1 з %2", "Showing: %1 of %2" },
	{ "^Скинов: (%d+) • (.*)$", "Скінів: %1 • %2", "Skins: %1 • %2" },
	{ "^В РАБОТЕ: (%d+) СЛОТ%(А%)$", "В РОБОТІ: %1 СЛОТ(И)", "ACTIVE: %1 SLOT(S)" },
	{ "^ОТМЕНИТЬ %(%+%$(.+)%)$", "СКАСУВАТИ (+$%1)", "CANCEL (+$%1)" },
	{ "^АКТИВНЫЕ БУСТЫ: (%d+)$", "АКТИВНІ БУСТИ: %1", "ACTIVE BOOSTS: %1" },
	{ "^КРИСТАЛЛЫ: (.*)$", "КРИСТАЛИ: %1", "CRYSTALS: %1" },
	{ "^КУПИТЬ ЗА (.*)$", "КУПИТИ ЗА %1", "BUY FOR %1" },
	{ "^ПРОДЛИТЬ ЗА (.*)$", "ПОДОВЖИТИ ЗА %1", "EXTEND FOR %1" },
	{ "^ПРОДЛИТЬ • ◆ (.*)$", "ПОДОВЖИТИ • ◆ %1", "EXTEND • ◆ %1" },
	{ "^✓ АКТИВЕН: (.*)$", "✓ АКТИВНИЙ: %1", "✓ ACTIVE: %1" },
	{ "^ДО КОНЦА: (.*)$", "ДО КІНЦЯ: %1", "TIME LEFT: %1" },
	{ "^ПРО%-ПАСС %((%d+) ДН%.?%)$", "ПРО-ПАС (%1 ДН.)", "PRO PASS (%1D)" },
	{ "^ОТКРЫТЬ ×(%d+) %((.*)%)$", "ВІДКРИТИ ×%1 (%2)", "OPEN ×%1 (%2)" },
	{ "^ОТКРЫТЬ %((.*)%)$", "ВІДКРИТИ (%1)", "OPEN (%1)" },
	{ "^КРУТИМ ×(%d+)%.%.%.$", "КРУТИМО ×%1...", "SPINNING ×%1..." },
	{ "^КЕЙС: (.*)$", "КЕЙС: %1", "CASE: %1" },
	{ "^Стоимость открытия ×(%d+): (.*)$", "Вартість відкриття ×%1: %2", "Open cost ×%1: %2" },
	{ "^Стоимость открытия: (.*)$", "Вартість відкриття: %1", "Open cost: %1" },
	{ "^Доступно через: (.*)$", "Доступно через: %1", "Available in: %1" },
	{ "^ЖДИ: (.*)$", "ЧЕКАЙ: %1", "WAIT: %1" },
	{ "^ПРОДАТЬ   (.*)$", "ПРОДАТИ   %1", "SELL   %1" },
	{ "^Продано предметов: (%d+)$", "Продано предметів: %1", "Items sold: %1" },
	{ "^ЗАПОЛНЕНИЕ   (%d+) / (%d+)$", "ЗАПОВНЕННЯ   %1 / %2", "USED   %1 / %2" },
	{ "^ДОБАВИТЬ %((%d+)%)$", "ДОДАТИ (%1)", "ADD (%1)" },
	{ "^ВЫНУТЬ %((%d+)%)$", "ВИЙНЯТИ (%1)", "WITHDRAW (%1)" },
	{ "^ВЫБРАНО  •  (.*)$", "ОБРАНО  •  %1", "SELECTED  •  %1" },
	{ "^СТОИМОСТЬ   (.*)$", "ВАРТІСТЬ   %1", "VALUE   %1" },
	{ "^СТАРТОВОЕ  •  (%d+) / (%d+) предметов  •  Стоимость: (.*)$", "СТАРТОВЕ  •  %1 / %2 предметів  •  Вартість: %3", "STARTER  •  %1 / %2 items  •  Value: %3" },
	{ "^(%d+) ИЗ (%d+) ВЫПОЛНЕНО$", "%1 З %2 ВИКОНАНО", "%1 OF %2 COMPLETED" },
	{ "^Новый день начнётся через (.*)$", "Новий день почнеться через %1", "New day starts in %1" },
	{ "^⏳%s*ДО СЛЕДУЮЩЕГО СОБЫТИЯ:%s*(.*)$", "⏳ ДО НАСТУПНОЇ ПОДІЇ: %1", "⏳ NEXT EVENT IN: %1" },
	{ "^ДО СЛЕДУЮЩЕГО СОБЫТИЯ:%s*(.*)$", "ДО НАСТУПНОЇ ПОДІЇ: %1", "NEXT EVENT IN: %1" },
	{ "^(.-)%s+•%s+(%d+:%d+:%d+)$", "%1  •  %2", "%1  •  %2" },
	{ "^(.-)%s+•%s+(%d+:%d+)$", "%1  •  %2", "%1  •  %2" },
	{ "^(.-)%s+добавил ещё%s+(%d+)%s+минут$", "%1 додав ще %2 хв", "%1 added %2 more min" },
	{ "^(.-)%s+включил серверный буст$", "%1 увімкнув серверний буст", "%1 enabled a server boost" },
	{ "^♦%s*(.-)%s*КРИСТАЛЛОВ$", "♦ %1 КРИСТАЛІВ", "♦ %1 CRYSTALS" },
	{ "^◆%s*(.-)%s*КРИСТАЛЛОВ$", "◆ %1 КРИСТАЛІВ", "◆ %1 CRYSTALS" },
	{ "^КУПИТЬ ЗА%s+(%d+)%s+ROBUX(.*)$", "КУПИТИ ЗА %1 ROBUX%2", "BUY FOR %1 ROBUX%2" },
	{ "^ПРОДЛИТЬ ЗА%s+(%d+)%s+ROBUX(.*)$", "ПОДОВЖИТИ ЗА %1 ROBUX%2", "EXTEND FOR %1 ROBUX%2" },
	{ "^Мутационная машина%s*·%s*(.*)$", "Мутаційна машина · %1", "Mutation Machine · %1" },
	{ "^(%d+)%s*/%s*(%d+)%s+•%s+подх%.:%s*(%d+)$", "%1 / %2  •  підх.: %3", "%1 / %2  •  elig.: %3" },
	{ "^Качество:%s*(.-)%s+→%s+(.*)$", "Якість: %1  →  %2", "Quality: %1  →  %2" },
	{ "^%+ ДОБАВИТЬ\nВ СЛОТ #(%d+)$", "+ ДОДАТИ\nУ СЛОТ #%1", "+ ADD\nTO SLOT #%1" },
	{ "^❄ ЕЖЕДНЕВНЫЕ %((%d+)%)$", "❄ ЩОДЕННІ (%1)", "❄ DAILY (%1)" },
	{ "^★ ЕЖЕНЕДЕЛЬНЫЕ %((%d+)%)$", "★ ЩОТИЖНЕВІ (%1)", "★ WEEKLY (%1)" },
	{ "^БОНУС (%d+/%d+): %+(%d+) ⭐$", "БОНУС %1: +%2 ⭐", "BONUS %1: +%2 ⭐" },
	{ "^Неделя (%d+/%d+) • (.*)$", "Тиждень %1 • %2", "Week %1 • %2" },
	{ "^СЕЗОН (%d+) • (.*)$", "СЕЗОН %1 • %2", "SEASON %1 • %2" },
	{ "^⚠  СОБЫТИЕ ЧЕРЕЗ (%d+)%.%.%.$", "⚠  ПОДІЯ ЧЕРЕЗ %1...", "⚠  EVENT IN %1..." },
	{ "^⏳ ДО СЛЕДУЮЩЕГО СОБЫТИЯ: (.*)$", "⏳ ДО НАСТУПНОЇ ПОДІЇ: %1", "⏳ NEXT EVENT IN: %1" },
	{ "^🗳 ГОЛОСОВАНИЕ СЕРВЕРА %((.*)%)$", "🗳 ГОЛОСУВАННЯ СЕРВЕРА (%1)", "🗳 SERVER POLL (%1)" },
	{ "^Скидка на кейсы: −(%d+)%%$", "Знижка на кейси: −%1%%", "Case discount: −%1%%" },
	{ "^Доход кликов: (.*)$", "Дохід кліків: %1", "Click income: %1" },
	{ "^Удача всем: (.*)$", "Удача всім: %1", "Global luck: %1" },
	{ "^Удача ивента: (.*)$", "Удача івенту: %1", "Event luck: %1" },
	{ "^Мутации %(админ%): (.*)$", "Мутації (адмін): %1", "Mutations (admin): %1" },
	{ "^Мутации ивента: (.*)$", "Мутації івенту: %1", "Event mutations: %1" },
	{ "^Мутации: (.*)$", "Мутації: %1", "Mutations: %1" },
	{ "^Сервер буст: (.*)$", "Сервер буст: %1", "Server boost: %1" },
	{ "^Мега%-мутации: (.*)$", "Мега-мутації: %1", "Mega-mutations: %1" },
	{ "^Быстрый прокрут: (.*)$", "Швидкий прокрут: %1", "Fast spin: %1" },
	{ "^ОСТАЛОСЬ (%d+:%d+:%d+)$", "ЗАЛИШИЛОСЬ %1", "LEFT %1" },
	{ "^ДО КОНЦА ТОРГОВ: (%d+:%d+:%d+)$", "ДО КІНЦЯ ТОРГІВ: %1", "ENDS IN: %1" },
	{ "^ОСТАЛОСЬ ДО КОНЦА ТОРГОВ: (%d+:%d+:%d+)$", "ДО КІНЦЯ ТОРГІВ: %1", "TIME LEFT: %1" },
	{ "^В твоём предложении: (%d+)$", "У твоїй пропозиції: %1", "In your offer: %1" },
	{ "^Предлагает игрок: (%d+)$", "Пропонує гравець: %1", "Partner offers: %1" },
	{ "^Сумма: (.*)$", "Сума: %1", "Total: %1" },
	{ "^ВХОДЯЩИЙ ОБМЕН · (%d+)$", "ВХІДНИЙ ОБМІН · %1", "INCOMING TRADE · %1" },
	{ "^ОБМЕН С (.*)$", "ОБМІН З %1", "TRADE WITH %1" },
	{ "^(.*): НЕ ГОТОВ$", "%1: НЕ ГОТОВИЙ", "%1: NOT READY" },
	{ "^(.*): ГОТОВ$", "%1: ГОТОВИЙ", "%1: READY" },
	{ "^Перерождений: (%d+)$", "Перероджень: %1", "Rebirths: %1" },
	{ "^Перерождение №(%d+)$", "Переродження №%1", "Rebirth #%1" },
	{ "^Баланс: (.*)$", "Баланс: %1", "Balance: %1" },
	{ "^Комиссия за ролл: (.*)$", "Комісія за рол: %1", "Roll fee: %1" },
	{ "^ПОСЛЕДНЯЯ УДАЧА: (.*)$", "ОСТАННЯ УДАЧА: %1", "LAST DROP: %1" },
	{ "^Последняя удача: (.*)$", "Остання удача: %1", "Last drop: %1" },
	{ "^ШАНС (.*)$", "ШАНС %1", "CHANCE %1" },
	{ "^ЦЕНА ×(.*)$", "ЦІНА ×%1", "VALUE ×%1" },
	{ "^ЗАКРЫТО · (%d+) перерожд%.$", "ЗАКРИТО · %1 переродж.", "LOCKED · %1 rebirths" },
	{ "^Автостоп: (.*) · работает в фоне$", "Автостоп: %1 · працює у фоні", "Auto-stop: %1 · runs in background" },
	{ "^КУПЛЕНО ЗА (.*)$", "КУПЛЕНО ЗА %1", "BOUGHT FOR %1" },
	{ "^ПРОДАНО ЗА (.*)$", "ПРОДАНО ЗА %1", "SOLD FOR %1" },
	{ "^Продавец: (.*)$", "Продавець: %1", "Seller: %1" },
	{ "^Покупатель: (.*)$", "Покупець: %1", "Buyer: %1" },
	{ "^Победитель: (.*)$", "Переможець: %1", "Winner: %1" },
	{ "^Ставок: (%d+)$", "Ставок: %1", "Bids: %1" },
	{ "^Продавцу: (.*)$", "Продавцю: %1", "To seller: %1" },
	{ "^Редкость: (.*)$", "Рідкість: %1", "Rarity: %1" },
	{ "^Мутация: (.*)$", "Мутація: %1", "Mutation: %1" },
	{ "^Минимум: (.*)$", "Мінімум: %1", "Minimum: %1" },
	{ "^Минимум (.*)$", "Мінімум %1", "Minimum %1" },
	{ "^Апгр%.: (.*)$", "Апгр.: %1", "Upg.: %1" },
	{ "^Качество: (.*)$", "Якість: %1", "Quality: %1" },
	{ "^Не хватает денег! Нужно (.*)$", "Бракує грошей! Потрібно %1", "Not enough coins! Need %1" },
	{ "^Не хватает денег%. Нужно (.*)$", "Бракує грошей. Потрібно %1", "Not enough coins. Need %1" },
	{ "^Недостаточно монет! Нужно (.*)$", "Недостатньо монет! Потрібно %1", "Not enough coins! Need %1" },
	{ "^Недостаточно кристаллов! Нужно (.*)$", "Недостатньо кристалів! Потрібно %1", "Not enough crystals! Need %1" },
	{ "^Инвентарь полон %((%d+/%d+)%)!.*$", "Інвентар повний (%1)! Звільни місце або розшир слоти.", "Inventory full (%1)! Free space or expand slots." },
	{ "^Выведено (.*)%$! Новый цикл запущен%.$", "Виведено %1$! Новий цикл запущено.", "Collected %1$! New cycle started." },
	{ "^Открыта зона: (.*)$", "Відкрито зону: %1", "Zone unlocked: %1" },
	{ "^Подтверждение обмена через (%d+).*$", "Підтвердження обміну через %1 с...", "Confirming trade in %1s..." },
	{ "^Приглашение отправлено: (.*)$", "Запрошення надіслано: %1", "Invite sent to: %1" },
	{ "^(.*) приглашает тебя на обмен$", "%1 запрошує тебе на обмін", "%1 invited you to trade" },
	{ "^(.*) отклонил приглашение$", "%1 відхилив запрошення", "%1 declined the invite" },
	{ "^(.*) отменил обмен$", "%1 скасував обмін", "%1 cancelled the trade" },
	{ "^(.*) вышел из игры$", "%1 вийшов із гри", "%1 left the game" },
	{ "^Игрок (%d+)$", "Гравець %1", "Player %1" },
	{ "^1 из (.*)$", "1 з %1", "1 in %1" },
	{ "^✦ УЛЬТРА%-РЕДКИЙ ДРОП  •  (.*)$", "✦ УЛЬТРА-РІДКІСНИЙ ДРОП  •  %1", "✦ ULTRA-RARE DROP  •  %1" },
	{ "^ВЫПАЛО: (.*)$", "ВИПАЛО: %1", "DROPPED: %1" },
	{ "^Личная удача: (.*)$", "Особиста удача: %1", "Personal luck: %1" },
	{ "^Множитель удачи установлен: (.*)$", "Множник удачі встановлено: %1", "Luck multiplier set: %1" },
	{ "^Текущий лимит открытия: до ×(%d+) за раз$", "Поточний ліміт відкриття: до ×%1 за раз", "Current open limit: up to ×%1 at once" },
	{ "^Статус прокрута: БЫСТРЫЙ ×(%d+) • осталось (.*)$", "Статус прокруту: ШВИДКИЙ ×%1 • залишилось %2", "Spin status: FAST ×%1 • %2 left" },
	{ "^Автопродажа ВКЛ: всё до %$(.*) продаётся сразу$", "Автопродаж УВІМК: усе до $%1 продається одразу", "Auto-sell ON: items under $%1 sell instantly" },
	{ "^ЗАБРАТЬ (.*)$", "ЗАБРАТИ %1", "COLLECT %1" },
	{ "^Слот (%d+): (.*)$", "Слот %1: %2", "Slot %1: %2" },
	{ "^Действует ещё (%d+) сек%..*$", "Діє ще %1 с.  •  − згорнути", "Expires in %1s  •  − minimize" },
	{ "^Подожди (%d+) сек%. перед новым приглашением$", "Зачекай %1 с. перед новим запрошенням", "Wait %1s before sending another invite" },
	{ "^Повторная отправка через (%d+) сек%.$", "Повторне надсилання через %1 с.", "Resend in %1s" },
	{ "^Кулдаун: ещё (.*)$", "Кулдаун: ще %1", "Cooldown: %1 left" },
	{ "^⏳ (%d+)ч (%d+)м (%d+)с$", "⏳ %1год %2хв %3с", "⏳ %1h %2m %3s" },
	{ "^(%d+)ч (%d+)м (%d+)с$", "%1год %2хв %3с", "%1h %2m %3s" },
	{ "^(%d+)д (%d+)ч$", "%1д %2год", "%1d %2h" },
	{ "^(%d+)ч (%d+)м$", "%1год %2хв", "%1h %2m" },
	{ "^(%d+)м (%d+)с$", "%1хв %2с", "%1m %2s" },
	{ "^⏳ (%d+)м (%d+)с$", "⏳ %1хв %2с", "⏳ %1m %2s" },
	{ "^⏳ (%d+)с$", "⏳ %1с", "⏳ %1s" },
	{ "^ПРО%-ПАСС активирован на (%d+) дн%.!.*$", "ПРО-ПАС активовано на %1 дн.!", "PRO PASS activated for %1 days!" },
	{ "^Оплата прошла%. Активируем ПРО%-ПАСС на (%d+) дн%.%.%.$", "Оплата пройшла. Активуємо ПРО-ПАС на %1 дн...", "Payment received. Activating PRO PASS for %1d..." },
	{ "^Открылось окно покупки ПРО%-ПАССА на (%d+) дней%.$", "Відкрилося вікно покупки ПРО-ПАСУ на %1 дн.", "Opened PRO PASS purchase prompt (%1d)." },
	{ "^Открылось окно покупки набора (.*) кристаллов%.$", "Відкрилося вікно покупки набору %1 кристалів.", "Opened purchase prompt for %1 crystals." },
	{ "^Награда за задание уже забрана%.$", "Нагороду за завдання вже забрано.", "Quest reward already claimed." },
	{ "^Задание ещё не выполнено%.$", "Завдання ще не виконано.", "Quest not completed yet." },
	{ "^Бонус дня 5/5: %+(%d+) ⭐!$", "Бонус дня 5/5: +%1 ⭐!", "Daily Bonus 5/5: +%1 ⭐!" },
	{ "^Бонус недели 3/3: %+(%d+) ⭐!$", "Бонус тижня 3/3: +%1 ⭐!", "Weekly Bonus 3/3: +%1 ⭐!" },
	{ "^Забрано наград: (%d+) %((.*)%)$", "Забрано нагород: %1 (%2)", "Claimed rewards: %1 (%2)" },
	{ "^(.-) добавил ещё (%d+) минут серверной удачи x2%.$", "%1 додав ще %2 хв серверної удачі x2.", "%1 added %2 more min of server luck x2." },
	{ "^(.-) включил удачу x2 для всего этого сервера на (%d+) минут!$", "%1 увімкнув удачу x2 для всього сервера на %2 хв!", "%1 enabled server luck x2 for %2 min!" },
	{ "^(.-) продлил МЕГА%-МУТАЦИИ x2 на этом сервере ещё на (%d+) минут!$", "%1 подовжив МЕГА-МУТАЦІЇ x2 на сервері ще на %2 хв!", "%1 extended server MEGA-MUTATIONS x2 by %2 min!" },
	{ "^(.-) включил МЕГА%-МУТАЦИИ x2 для всего этого сервера на (%d+) минут!$", "%1 увімкнув МЕГА-МУТАЦІЇ x2 для всього сервера на %2 хв!", "%1 enabled server MEGA-MUTATIONS x2 for %2 min!" },
	{ "^(%d+)%% к удаче$", "%1%% до удачі", "%1%% luck" },
	{ "^ к удаче$", " до удачі", " luck" },
	{ "^(.*): без бонуса к удаче$", "%1: без бонусу до удачі", "%1: no luck bonus" },
}

-- Токенные замены для составных строк (оружие, кейсы, единицы времени, термины)
LocalizationConfig.TOKENS = {
	{ "(Тайное)", "(Таємне)", "(Covert)" },
	{ "Нож с лезвием-крючком", "Ніж із лезом-гачком", "Gut Knife" },
	{ "Нож с лезвием-крюком", "Ніж із лезом-гаком", "Gut Knife" },
	{ "Штык-нож M8", "Багнет-ніж M8", "M8 Bayonet" },
	{ "Перчатки «Гидры»", "Рукавички «Гідри»", "Hydra Gloves" },
	{ "Перчатки «Клыки»", "Рукавички «Ікла»", "Broken Fang Gloves" },
	{ "R8 Револьвег", "R8 Револьвег", "R8 Revolveg" },
	{ "Специальные перчатки", "Спеціальні рукавички", "Specialist Gloves" },
	{ "Водительские перчатки", "Водійські рукавички", "Driver Gloves" },
	{ "Перчатки спецназа", "Рукавички спецназу", "Moto Gloves" },
	{ "Скелетный ножик", "Скелетний ножик", "Skeleton Knife" },
	{ "Скелетный нож", "Скелетний ніж", "Skeleton Knife" },
	{ "Медвежий ножик", "Ведмежий ножик", "Ursus Knife" },
	{ "Медвежий нож", "Ведмежий ніж", "Ursus Knife" },
	{ "админ-панель", "адмін-панель", "admin panel" },
	{ "минимальная цена", "мінімальна ціна", "minimum price" },
	{ "Изумрудная волнаа", "Смарагдова хвиля", "Gamma Emerald" },
	{ "Изумрудная волна", "Смарагдова хвиля", "Gamma Emerald" },
	{ "Поверхностная закалкаа", "Поверхневе загартування", "Case Hardened" },
	{ "Поверхностная закалка", "Поверхневе загартування", "Case Hardened" },
	{ "Поток инфармации", "Потік інформації", "Printstream" },
	{ "Поток информации", "Потік інформації", "Printstream" },
	{ "Кровавый спорг", "Кривавий спорт", "Bloodsport" },
	{ "Кровавый спорт", "Кривавий спорт", "Bloodsport" },
	{ "Кровавая водаа", "Кривава вода", "Blood in the Water" },
	{ "Кровавая вода", "Кривава вода", "Blood in the Water" },
	{ "Ночной кашмар", "Нічний кошмар", "Nightwish" },
	{ "Ночной кошмар", "Нічний кошмар", "Nightwish" },
	{ "Огненный змеи", "Вогняний змій", "Fire Serpent" },
	{ "Огненный змей", "Вогняний змій", "Fire Serpent" },
	{ "Ультрафиолеп", "Ультрафіолет", "Ultraviolet" },
	{ "Ультрафиолет", "Ультрафіолет", "Ultraviolet" },
	{ "Чёрный лотоз", "Чорний лотос", "Black Lotus" },
	{ "Чёрный лотос", "Чорний лотос", "Black Lotus" },
	{ "Код красныйй", "Код червоний", "Code Red" },
	{ "Код красный", "Код червоний", "Code Red" },
	{ "Императрицаа", "Імператриця", "The Empress" },
	{ "Императрица", "Імператриця", "The Empress" },
	{ "ГиперзверЬ", "Гіперзвір", "Hyper Beast" },
	{ "Гиперзверь", "Гіперзвір", "Hyper Beast" },
	{ "Зубная фее", "Зубна фея", "Tooth Fairy" },
	{ "Зубная фея", "Зубна фея", "Tooth Fairy" },
	{ "Наследствоо", "Спадок", "Inheritance" },
	{ "Наследство", "Спадок", "Inheritance" },
	{ "Императог", "Імператор", "The Emperor" },
	{ "Император", "Імператор", "The Emperor" },
	{ "Нео-нуаг", "Нео-нуар", "Neo-Noir" },
	{ "Нео-нуар", "Нео-нуар", "Neo-Noir" },
	{ "Градиенг", "Градієнг", "Gradient" },
	{ "Градиент", "Градієнт", "Gradient" },
	{ "Азимоф", "Азімоф", "Asiimof" },
	{ "Азимов", "Азімов", "Asiimov" },
	{ "Волныы", "Хвилі", "Doppler" },
	{ "Волны", "Хвилі", "Doppler" },
	{ "Нож-бабочкай", "Ніж-метелик", "Butterfly Knife" },
	{ "Нож-бабочка", "Ніж-метелик", "Butterfly Knife" },
	{ "Охотничий ножик", "Мисливський ножик", "Huntsman Knife" },
	{ "Классический ножик", "Класичний ножик", "Classic Knife" },
	{ "Нож Кукрий", "Ніж Кукрі", "Kukri Knife" },
	{ "Нож Боуий", "Ніж Боуї", "Bowie Knife" },
	{ "Нож Кукри", "Ніж Кукрі", "Kukri Knife" },
	{ "Карамбит", "Карамбіт", "Karambit" },
	{ "Керамбит", "Керамбіт", "Karambit" },
	{ "Перчатки", "Рукавички", "Gloves" },
	{ "перчатки", "рукавички", "gloves" },
	{ "Снайперка", "Снайперка", "Sniper" },
	{ "Дробовик", "Дробовик", "Shotgun" },
	{ "Револьвер", "Револьвер", "Revolver" },
	{ "Пистолет", "Пістолет", "Pistol" },
	{ "Автомат", "Автомат", "Rifle" },
	{ "Кинжал", "Кинджал", "Dagger" },
	{ "Нож", "Ніж", "Knife" },
	{ "Стартовая зона", "Стартова зона", "Starter Zone" },
	{ "Лесная зона", "Лісова зона", "Forest Zone" },
	{ "Ледяная зона", "Крижана зона", "Ice Zone" },
	{ "Пустынная зона", "Пустельна зона", "Desert Zone" },
	{ "Огненная зона", "Вогняна зона", "Fire Zone" },
	{ "Космическая зона", "Космічна зона", "Space Zone" },
	{ "Галактическая зона", "Галактична зона", "Galactic Zone" },
	{ "КРИСТАЛЛОВ", "КРИСТАЛІВ", "CRYSTALS" },
	{ "кристаллов", "кристалів", "crystals" },
	{ "ПРЕДМЕТОВ", "ПРЕДМЕТІВ", "ITEMS" },
	{ "предметов", "предметів", "items" },
	{ "Мега-набор", "Мега-набір", "Mega Bundle" },
	{ "Зимний набор", "Зимовий набір", "Winter Bundle" },
	{ "ФИНАЛ", "ФІНАЛ", "FINALE" },
	{ "Мутации", "Мутації", "Mutations" },
	{ "Удача", "Удача", "Luck" },
	{ "НЕДЕЛЬНЫЙ ТОП-50", "ТИЖНЕВИЙ ТОП-50", "WEEKLY TOP-50" },
	{ "Сброс через:", "Оновлення через:", "Resets in:" },
	{ "Бесплатно", "Безкоштовно", "Free" },
	{ "Ежедневное:", "Щоденне:", "Daily:" },
	{ "Еженедельное:", "Щотижневе:", "Weekly:" },
	{ "Неделя", "Тиждень", "Week" },
	{ "МИН", "ХВ", "MIN" },
	{ "мин.", "хв.", "min" },
	{ "мин", "хв", "min" },
	{ "сек.", "с.", "s" },
	{ "дней", "дн.", "days" },
	{ "дн.", "дн.", "d" },
	{ "/ч", "/год", "/h" },
	{ "Апгрейд:", "Апгрейд:", "Upgrade:" },
	{ "Время:", "Час:", "Time:" },
	{ "Кейс «", "Кейс «", "Case «" },
	{ "• МАКС", "• МАКС", "• MAX" },
	{ "Автопродано", "Автопродано", "Auto-sold" },
	{ "ЛУЧШИЙ:", "НАЙКРАЩИЙ:", "BEST:" },
	{ "Сумма:", "Сума:", "Total:" },
	{ "База", "База", "Base" },
	{ "Удачи!", "Удачі!", "Good luck!" },
	{ "откр.", "відкр.", "opens" },
	{ "навсегда", "назавжди", "forever" },
}

local function escapeLuaPattern(s)
	return (s:gsub("([%%%^%$%(%)%.%[%]%*%+%-%?])", "%%%1"))
end

-- Проверка границы слова для UTF-8 кириллицы/латиницы (чтобы «мин» не заменялось внутри «админ»)
local function isWordByte(b)
	if not b then return false end
	-- ASCII буквы/цифры/_ либо UTF-8 байты кириллицы (0x80..0xBF, 0xD0..0xD3)
	return (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122) or b == 95
		or (b >= 128 and b <= 191) or (b >= 208 and b <= 211)
end

local SHORT_BOUNDARY_TOKENS = {
	["мин"] = true,
	["МИН"] = true,
	["мин."] = true,
	["дн."] = true,
	["сек."] = true,
	["Нож"] = true,
	["откр."] = true,
	["База"] = true,
}

local function replaceTokenSafe(str, needle, repl)
	if not SHORT_BOUNDARY_TOKENS[needle] then
		return string.gsub(str, escapeLuaPattern(needle), repl)
	end
	local nLen = #needle
	local out = {}
	local pos = 1
	local sLen = #str
	while pos <= sLen do
		local i, j = string.find(str, needle, pos, true)
		if not i then
			table.insert(out, string.sub(str, pos))
			break
		end
		local prevB = (i > 1) and string.byte(str, i - 1) or nil
		local nextB = (j < sLen) and string.byte(str, j + 1) or nil
		if (not isWordByte(prevB) or (prevB >= 48 and prevB <= 57)) and not isWordByte(nextB) then
			table.insert(out, string.sub(str, pos, i - 1))
			table.insert(out, repl)
		else
			table.insert(out, string.sub(str, pos, j))
		end
		pos = j + 1
	end
	return table.concat(out)
end

-- Компактный кеш TranslateAny (сброс при росте > 2500 записей на язык)
local translateCache = { ru = {}, uk = {}, en = {} }
local cacheCount = { ru = 0, uk = 0, en = 0 }
local MAX_CACHE_PER_LANG = 2500

local function hasCyrillic(s)
	-- Все буквы кириллицы в UTF-8 начинаются с байта 0xD0..0xD3
	return string.find(s, "[\208\209\210\211]") ~= nil
end

local function hasLatinWord(s)
	return string.find(s, "%a%a") ~= nil
end

function LocalizationConfig.GetText(lang, key, fallback, ...)
	local norm = LocalizationConfig.Normalize(lang)
	local dict = LocalizationConfig.STRINGS[norm] or LocalizationConfig.STRINGS[LocalizationConfig.DEFAULT_LANG]
	local tpl = (dict and dict[key])
		or (LocalizationConfig.STRINGS.ru and LocalizationConfig.STRINGS.ru[key])
		or (LocalizationConfig.STRINGS.en and LocalizationConfig.STRINGS.en[key])
		or fallback
		or key
	local argc = select("#", ...)
	if argc > 0 then
		local ok, formatted = pcall(string.format, tpl, ...)
		if ok and typeof(formatted) == "string" then
			return formatted
		end
	end
	return tpl
end

function LocalizationConfig.GetQuestText(lang, kind, id, field, fallback)
	local norm = LocalizationConfig.Normalize(lang)
	local bucket = LocalizationConfig.QUESTS[norm]
	local group = bucket and bucket[kind]
	local entry = group and group[id]
	if entry and entry[field] then
		return entry[field]
	end
	return fallback or ""
end

function LocalizationConfig.PluralLevels(lang, n)
	local a = math.abs(math.floor(tonumber(n) or 0))
	local norm = LocalizationConfig.Normalize(lang)
	if norm == "en" then
		return (a == 1) and "level" or "levels"
	end
	local m100 = a % 100
	local m10 = a % 10
	if norm == "uk" then
		if m100 >= 11 and m100 <= 14 then return "рівнів" end
		if m10 == 1 then return "рівень" end
		if m10 >= 2 and m10 <= 4 then return "рівні" end
		return "рівнів"
	end
	if m100 >= 11 and m100 <= 14 then return "уровней" end
	if m10 == 1 then return "уровень" end
	if m10 >= 2 and m10 <= 4 then return "уровня" end
	return "уровней"
end

function LocalizationConfig.FormatDuration(lang, seconds)
	local s = math.max(0, math.floor(tonumber(seconds) or 0))
	local d = math.floor(s / 86400)
	local h = math.floor((s % 86400) / 3600)
	local m = math.floor((s % 3600) / 60)
	local sec = s % 60
	local norm = LocalizationConfig.Normalize(lang)
	if d > 0 then
		if norm == "en" then
			return string.format("%dd %02d:%02d:%02d", d, h, m, sec)
		end
		return string.format("%dд %02d:%02d:%02d", d, h, m, sec)
	end
	return string.format("%02d:%02d:%02d", h, m, sec)
end

-- Внутренний переводчик простого текста (без RichText-тегов) с ограниченной рекурсией для захваченных подстрок
local function translatePlainCore(norm, core, depth)
	if core == "" or depth > 2 then return core end
	local enHit = LocalizationConfig.PHRASES_EN[core]
	if enHit then
		if norm == "ru" then return enHit.ru
		elseif norm == "uk" then return enHit.uk
		else return core end
	end
	if norm == "ru" then
		return core
	end
	if not hasCyrillic(core) then
		return core
	end

	-- 1) Точное совпадение
	local exact = LocalizationConfig.PHRASES[core]
	if exact and exact[norm] then
		return exact[norm]
	end

	-- 2) Шаблоны динамических строк + рекурсивный перевод захваченных групп (например, название ивента/зоны/мутации)
	local result = core
	local matched = false
	for i = 1, #LocalizationConfig.PATTERNS do
		local row = LocalizationConfig.PATTERNS[i]
		local tpl = (norm == "uk") and row[2] or row[3]
		local ok, caps = pcall(function()
			return { string.match(core, row[1]) }
		end)
		if ok and caps and #caps > 0 then
			local out = string.gsub(tpl, "%%%%", "\1")
			out = string.gsub(out, "%%([1-9])", function(idxStr)
				local idx = tonumber(idxStr)
				local val = caps[idx]
				if val == nil then return "" end
				if depth < 2 and hasCyrillic(val) then
					local l, c, r = string.match(val, "^(%s*)(.-)(%s*)$")
					if c and c ~= "" then
						return l .. translatePlainCore(norm, c, depth + 1) .. r
					end
				end
				return val
			end)
			out = string.gsub(out, "\1", "%%")
			result = out
			matched = true
			break
		end
	end

	-- 3) Токенный проход (для составных строк, кейсов, скинов Weapon | Skin, уведомлений)
	local tIdx = (norm == "uk") and 2 or 3
	if matched or hasCyrillic(result) then
		for i = 1, #LocalizationConfig.TOKENS do
			local tk = LocalizationConfig.TOKENS[i]
			if string.find(result, tk[1], 1, true) then
				result = replaceTokenSafe(result, tk[1], tk[tIdx])
			end
		end
		-- Единицы времени "15м" / "3ч" (строго после цифры)
		if norm == "uk" then
			result = string.gsub(result, "(%d+)ч", "%1год")
			result = string.gsub(result, "(%d+)м", "%1хв")
		elseif norm == "en" then
			result = string.gsub(result, "(%d+)ч", "%1h")
			result = string.gsub(result, "(%d+)м", "%1m")
			result = string.gsub(result, "(%d+)с", "%1s")
			result = string.gsub(result, "(%d+)д", "%1d")
		end
	end
	return result
end

-- Универсальный переводчик любой строки (включая RichText <font>...</font>!) из исходного текста (RU/EN -> RU/UK/EN)
function LocalizationConfig.TranslateAny(lang, rawText)
	if typeof(rawText) ~= "string" then
		return tostring(rawText or "")
	end
	if rawText == "" then return "" end
	local norm = LocalizationConfig.Normalize(lang)

	-- Кеш-проверка
	local cBucket = translateCache[norm]
	local cached = cBucket and cBucket[rawText]
	if cached ~= nil then
		return cached
	end

	-- Сохраняем ведущие/хвостовые пробелы
	local lead, core, trail = string.match(rawText, "^(%s*)(.-)(%s*)$")
	if not core or core == "" then
		return rawText
	end

	local result
	-- RichText-безопасный проход: переводим только видимые фрагменты вне тегов <...>
	if string.find(core, "<", 1, true) and string.find(core, ">", 1, true) then
		local parts = {}
		local pos = 1
		local len = #core
		while pos <= len do
			local ts, te = string.find(core, "<[^>]+>", pos)
			if not ts then
				local seg = string.sub(core, pos)
				local sl, sc, sr = string.match(seg, "^(%s*)(.-)(%s*)$")
				if sc and sc ~= "" then
					table.insert(parts, sl .. translatePlainCore(norm, sc, 0) .. sr)
				else
					table.insert(parts, seg)
				end
				break
			end
			if ts > pos then
				local seg = string.sub(core, pos, ts - 1)
				local sl, sc, sr = string.match(seg, "^(%s*)(.-)(%s*)$")
				if sc and sc ~= "" then
					table.insert(parts, sl .. translatePlainCore(norm, sc, 0) .. sr)
				else
					table.insert(parts, seg)
				end
			end
			table.insert(parts, string.sub(core, ts, te))
			pos = te + 1
		end
		result = table.concat(parts)
	else
		result = translatePlainCore(norm, core, 0)
	end

	local finalText = lead .. result .. trail
	if cBucket then
		if cacheCount[norm] >= MAX_CACHE_PER_LANG then
			translateCache[norm] = {}
			cacheCount[norm] = 0
		end
		translateCache[norm][rawText] = finalText
		cacheCount[norm] += 1
	end
	return finalText
end

function LocalizationConfig.TranslateRewardText(lang, text)
	local s = tostring(text or "")
	local norm = LocalizationConfig.Normalize(lang)
	if norm == "ru" then return s end
	return LocalizationConfig.TranslateAny(norm, s)
end

function LocalizationConfig.TranslateToast(lang, msg)
	local s = tostring(msg or "")
	local norm = LocalizationConfig.Normalize(lang)
	if norm == "ru" then return s end
	if norm == "uk" then
		s = s:gsub("Срок ПРО%-ПАССА", "Термін ПРО-ПАСУ")
		s = s:gsub("истёк! Купи заново за", "закінчився! Купи знову за")
		s = s:gsub("ПРО%-ПАСС активирован на", "ПРО-ПАС активовано на")
		s = s:gsub("Все 30 золотых наград открыты!", "Усі 30 золотих нагород відкрито!")
		s = s:gsub("Стартовал новый", "Стартував новий")
		s = s:gsub("дневный сезон Батл%-Пасса! Все задания и награды обновлены!", "денний сезон Батл-Пасу! Усі завдання й нагороди оновлено!")
		s = s:gsub("Бонус дня 5/5:", "Бонус дня 5/5:")
		s = s:gsub("Бонус недели 3/3:", "Бонус тижня 3/3:")
		s = s:gsub("Забрано наград:", "Забрано нагород:")
		s = s:gsub("дн%.", "дн.")
	elseif norm == "en" then
		s = s:gsub("⌛ Срок ПРО%-ПАССА %((%d+) дн%.%) истёк! Купи заново за (%d+) Robux%.", "⌛ PRO PASS (%1d) expired! Re-purchase for %2 Robux.")
		s = s:gsub("👑 ПРО%-ПАСС активирован на (%d+) дн%.! Все 30 золотых наград открыты!", "👑 PRO PASS activated for %1d! All 30 gold rewards unlocked!")
		s = s:gsub("🎯 Готово! Ежедневное:", "🎯 Ready! Daily:")
		s = s:gsub("🎯 Готово! Еженедельное:", "🎯 Ready! Weekly:")
		s = s:gsub("Бонус дня 5/5:", "Daily Bonus 5/5:")
		s = s:gsub("Бонус недели 3/3:", "Weekly Bonus 3/3:")
		s = s:gsub("Стартовал новый (%d+)%-дневный сезон Батл%-Пасса! Все задания и награды обновлены!", "A new %1-day Battle Pass season has started! All quests & rewards refreshed!")
		s = s:gsub("Забрано наград:", "Claimed rewards:")
	end
	return LocalizationConfig.TranslateAny(norm, s)
end

function LocalizationConfig.GetBoardLabels(lang, boardKey)
	local norm = LocalizationConfig.Normalize(lang)
	return {
		Title = LocalizationConfig.GetText(norm, "lb." .. tostring(boardKey) .. ".title", tostring(boardKey)),
		Subtitle = LocalizationConfig.GetText(norm, "lb." .. tostring(boardKey) .. ".subtitle", "") .. LocalizationConfig.GetText(norm, "lb.weekly_suffix", ""),
		PlayerFallback = LocalizationConfig.GetText(norm, "lb.player_fallback", "Player %s"),
		TimeFormat = LocalizationConfig.GetText(norm, "lb.time_fmt", "%dh %02dm"),
	}
end

return LocalizationConfig
