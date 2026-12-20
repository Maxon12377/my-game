-- @AI-SCRIPT path=StarterPlayer/StarterPlayerScripts/SideMenuController class=Script
--[[
	SideMenuController.lua
	Тип: LocalScript
	Где лежит: StarterPlayer > StarterPlayerScripts (создаёт ScreenGui "UnifiedRightMenuGui", DisplayOrder 25)
	Назначение: ЕДИНАЯ правая колонка меню (5 плиток: Кейсы, Инвентарь, Аукцион, Магазин, Обмен).
	Каталог и инвентарь переключаются эксклюзивно через CaseModalRouter.
	Плитки рисуются настоящими 3D-предметами (PNG с прозрачностью) поверх
	глянцевой «стеклянной» подложки — без эмодзи и без глухого чёрного фона.
	и скрытие старых кнопок других GUI (AuctionSquareButton, ShopSquareButton, TradeOpenButton,
	CasesSquareButton, InventorySquareButton). Плюс счётчик предметов на плитке инвентаря.
	Зависимости: ReplicatedStorage.InventoryEvent (OnClientEvent "Sync", items);
	ReplicatedStorage.TradeRemote (FireServer "RequestPlayers").
	Открывает модалки по именам внутри чужих ScreenGui:
	  CaseSelectorModal + ModalBackdrop, InventoryModal + ModalBackdrop (кейсовый GUI),
	  CaseAuctionGui > AuctionWindow + AuctionBackdrop,
	  UpgradeShopGui > UpgradeWindow + Shade,
	  TradeGui > TradePlayerPicker + TradeBackdrop.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

--[[ Единый модуль адаптации (масштаб, безопасные зоны, поворот экрана).

	ВАЖНО: модуль НЕОБЯЗАТЕЛЕН. Если его не залили в ReplicatedStorage
	или он сломан — подставляем заглушку, игра работает как раньше.
	Раньше здесь стоял прямой вызов ResponsiveUI.ApplySafeArea без
	этого блока → скрипт падал на строке 47 и меню не строилось.
]]
local ResponsiveUI
do
	local mod = ReplicatedStorage:FindFirstChild("ResponsiveUI")
	if mod and mod:IsA("ModuleScript") then
		local ok, result = pcall(require, mod)
		if ok and type(result) == "table" then
			ResponsiveUI = result
		end
	end
	if not ResponsiveUI then
		ResponsiveUI = {
			Setup = function() end,
			Attach = function() end,
			ApplySafeArea = function() end,
			GetInfo = function() return { scale = 1 } end,
			OnChanged = function() end,
			ClampSize = function() end,
			SafeTop = function() return 0 end,
		}
	end
end

local THEME = {
	Panel = Color3.fromRGB(19, 23, 34),
	PanelHover = Color3.fromRGB(32, 39, 58),
	Text = Color3.fromRGB(245, 248, 255),
	Gold = Color3.fromRGB(255, 205, 85),
	Cyan = Color3.fromRGB(88, 214, 255),
	Purple = Color3.fromRGB(157, 112, 255),
	Blue = Color3.fromRGB(76, 174, 255),
}

local oldMenu = playerGui:FindFirstChild("UnifiedRightMenuGui")
if oldMenu then oldMenu:Destroy() end

local menuGui = Instance.new("ScreenGui")
menuGui.Name = "UnifiedRightMenuGui"
menuGui.ResetOnSpawn = false
menuGui.IgnoreGuiInset = true
menuGui.DisplayOrder = 25
menuGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
menuGui.Parent = playerGui
--safe area (вырез экрана, панель Roblox)
ResponsiveUI.ApplySafeArea(menuGui)

local menuScale = Instance.new("UIScale")
menuScale.Name = "MenuScale"
menuScale.Parent = menuGui

--[[ РАЗМЕТКА КОЛОНКИ — жёсткая и предсказуемая.

	Раньше стояло AutomaticSize.Y, но он посчитал высоту неправильно:
	нижняя плитка (ЗОНЫ) вылезала за границу рамки и прилипала к ОБМЕНУ.
	AutomaticSize в Roblox не учитывает размеры, заданные в UDim из scale —
	только offset. Поэтому считаем высоту сами.

	6 плиток по 120px + 5 отступов по 12px = 780.
]]
local TILE_W, TILE_H, TILE_GAP = 127, 120, 12
-- Общий безопасный отступ правого дока от края экрана (в координатах GUI,
-- до UIScale). Тот же 24 стоит в SettingsClient (UIPaddingRight шестерёнки) —
-- это единый контракт: шестерёнка и колонка выровнены по одному правому краю
-- и не липнут к краю ни на одном разрешении. Менять только в обоих файлах.
local DOCK_RIGHT_INSET = 24
local TILE_COUNT = 6
local RAIL_H = TILE_COUNT * TILE_H + (TILE_COUNT - 1) * TILE_GAP   -- 780

local rail = Instance.new("Frame")
rail.Name = "ButtonsColumn"
rail.AnchorPoint = Vector2.new(1, 0.5)
rail.Position = UDim2.new(1, -DOCK_RIGHT_INSET, 0.5, 0)
rail.Size = UDim2.new(0, TILE_W + 4, 0, RAIL_H)
rail.BackgroundTransparency = 1
rail.ZIndex = 25
rail.Parent = menuGui


--[[ РАСКЛАДКА ПЛИТОК: 1 или 2 колонки.

	На телефоне в ЛАНДШАФТЕ (844x390, 800x360) вертикальная колонка из
	6 плиток по 100px физически не влезает читаемо: масштаб падал до 0.43,
	текст становился 5.6px — нечитаемо.

	Решение: при малой доступной высоте раскладываем плитки в 2 колонки
	(3 ряда вместо 5). Колонка получается 226x320 вместо 110x540 —
	масштаб поднимается с 0.48 до 0.81, текст с 6.2px до 10.5px.
]]
local listLayout = Instance.new("UIGridLayout")
listLayout.FillDirection = Enum.FillDirection.Horizontal
listLayout.FillDirectionMaxCells = 1
listLayout.SortOrder = Enum.SortOrder.LayoutOrder
listLayout.CellSize = UDim2.new(0, TILE_W, 0, TILE_H)
listLayout.CellPadding = UDim2.new(0, TILE_GAP, 0, TILE_GAP)
listLayout.Parent = rail

-- текущее число рядов/колонок (меняется в updateMenuScale)
local gridCols, gridRows = 1, TILE_COUNT

local function applyGridLayout(cols)
	if cols == gridCols then return end
	gridCols = cols
	gridRows = math.ceil(TILE_COUNT / cols)
	listLayout.FillDirectionMaxCells = cols
	rail.Size = UDim2.new(0, cols * TILE_W + (cols - 1) * TILE_GAP, 0,
		gridRows * TILE_H + (gridRows - 1) * TILE_GAP)
end

--[[ РАЗМЕР КОЛОНКИ — ЕДИНАЯ ТОЧКА.

	БЫЛ БАГ: масштаб задавался в ДВУХ местах одновременно —
	  • menuScale (UIScale на ScreenGui)
	  • railScale (UIScale на самой колонке, из syncRail)
	Два вложенных UIScale ПЕРЕМНОЖАЮТСЯ. На 844x390 получалось
	0.65 * 0.57 = 0.37 — плитки становились крошечными и текст
	не читался. Убираем railScale, оставляем ОДИН menuScale.

	Масштаб считается от ДОСТУПНОЙ высоты (экран минус верх/низ-резервы),
	а не от всего экрана — иначе колонка вылезает под кнопку зон.
]]
--[[ РЕЗЕРВЫ СВЕРХУ И СНИЗУ.

	Снизу резерв ОБЯЗАН покрывать круглую кнопку ЗОНЫ: она стоит в
	ZoneClient с anchor (1,1), pos (1,-22,1,-22), размер 62 →
	занимает нижние 84px экрана. Если резерв меньше — колонка меню
	наезжает на кнопку (баг со скриншота: наезд 42px в ландшафте).

	Сверху резерв покрывает кнопку ADMIN PRO.
]]
--[[ РАЗМЕР ОБЛАСТИ МЕНЮ.
	GUI живёт в безопасной зоне устройства (DeviceSafeInsets): на iPhone
	с вырезом она на ~80px ниже экрана в портрете и уже в ландшафте.
	Раньше колонка считалась от размера КАМЕРЫ — на таких телефонах
	её низ уезжал на кнопку ЗОНЫ. Берём реальный размер GUI
	(на ПК и Android без выреза он совпадает с камерой). ]]
local function menuArea()
	local cam = workspace.CurrentCamera
	local vp = (cam and cam.ViewportSize) or Vector2.new(1280, 720)
	local abs = menuGui.AbsoluteSize
	if abs.X > vp.X * 0.6 and abs.X <= vp.X + 1 and abs.Y > vp.Y * 0.6 and abs.Y <= vp.Y + 1 then
		return abs
	end
	return vp
end

--[[ ШЕСТЕРЁНКА НАСТРОЕК — ОТДЕЛЬНЫЙ ВЕРХНИЙ СЛОТ НАД КОЛОНКОЙ.

	Шестерёнка живёт в SettingsClient (ScreenGui
	SettingsHudGui > SettingsCorner > SettingsGearButton, 48x48,
	UIPaddingTop 10 / PaddingRight 18) — это ОБЩИЙ КОНТРАКТ двух скриптов,
	значения 10 / 48 / 18 менять только синхронно в обоих файлах.

	Раньше верхний резерв был жёсткой константой 104px — она считалась
	под панель Roblox высотой 36px. На телефоне панель занимает 57-58px,
	низ шестерёнки уходил на 57+10+48 = 115px, а плитка «КЕЙСЫ» начиналась
	на 104px → наезд ~14px (видно на скриншоте: шестерёнка перекрывает
	верхний правый угол первой плитки, хитбоксы пересекаются).

	Поэтому НЕ гадаем высоту панели по константе, а каждый пересчёт
	замеряем РЕАЛЬНЫЙ низ шестерёнки. AbsolutePosition/AbsoluteSize у обоих
	ScreenGui — в одних физических пикселях экрана (несмотря на разный
	IgnoreGuiInset), поэтому разность даёт точный отступ в системе меню
	на любом разрешении и на любом устройстве.
]]
local GEAR_GAP_BELOW = 14 -- явный зазор: низ шестерёнки -> верх первой плитки

local function findSettingsGear()
	local settingsGui = playerGui:FindFirstChild("SettingsHudGui")
	local gear = settingsGui and settingsGui:FindFirstChild("SettingsGearButton", true)
	if gear and gear:IsA("GuiObject") and gear.Visible then return gear end
	return nil
end

local function settingsGearBottom()
	local gear = findSettingsGear()
	if not gear then return nil end
	local size = gear.AbsoluteSize
	if size.X <= 0 or size.Y <= 0 then return nil end
	--[[ Номинальная высота (Size.Y.Offset = 48), а НЕ живая AbsoluteSize:
		при наведении шестерёнка растёт через UIScale 1.07 и замер «подпрыгнул»
		бы» на 3px, дёргая всю колонку. Верхний край (anchor Y=0) от UIScale
		не двигается, поэтому AbsolutePosition.Y + 48 стабилен при любом ховере,
		а зазор 14px с запасом покрывает ховер-рост в 3.4px. ]]
	local gearH = gear.Size.Y.Offset
	if gearH <= 0 then gearH = size.Y end
	return (gear.AbsolutePosition.Y + gearH) - menuGui.AbsolutePosition.Y
end

local function reservedV()
	local h = menuArea().Y
	local isLow = h < 500
	local top = isLow and math.floor(h * 0.10) or 104
	--[[ Верх колонки НИКОГДА не выше шестерёнки: как минимум зазор 14px
		под её реальным низом. Старый базовый резерв (104 / 10% высоты)
		остаётся минимумом на случай, если шестерёнка ещё не создана
		или SettingsClient отключён — поведение без неё не меняется. ]]
	local gearBottom = settingsGearBottom()
	if gearBottom then
		top = math.max(top, math.floor(gearBottom + GEAR_GAP_BELOW + 0.5))
	end
	-- 22 (отступ) + 62 (кнопка) + 8 (зазор) = 92 — минимум
	local bottom = math.max(isLow and math.floor(h * 0.11) or 96, 92)
	return top, bottom
end

local function updateMenuScale()
	local vp = menuArea()
	if vp.X <= 0 or vp.Y <= 0 then return end

	local rTop, rBot = reservedV()
	local availH = vp.Y - rTop - rBot

	--[[ ОГРАНИЧЕНИЕ ПО ШИРИНЕ.

		БЫЛО: byWidth = vp.X / 1280. На телефоне в ПОРТРЕТЕ (390px)
		это давало 0.30 → колонка усыхала до 216px, текст 5px —
		нечитаемо (проверено расчётом).

		Колонке нужно всего ~110px ширины. Сколько процентов экрана
		она занимает — неважно, важно чтобы влезла по высоте и не
		была больше трети ширины экрана.
	]]
	--[[ ВЫБОР РАСКЛАДКИ: 1 или 2 колонки.

		Если вертикальная колонка (6 рядов) не влезает с читаемым
		масштабом (>= 0.62) — перекладываем плитки в 2 колонки по 3 ряда.
		Это поднимает масштаб с 0.48 до 0.81 на 844x390.
	]]
	local oneColH = TILE_COUNT * TILE_H + (TILE_COUNT - 1) * TILE_GAP   -- 780

	if availH > 0 and (availH / oneColH) < 0.62 then
		applyGridLayout(2)
	else
		applyGridLayout(1)
	end

	local railW = gridCols * TILE_W + (gridCols - 1) * TILE_GAP
	local railH = gridRows * TILE_H + (gridRows - 1) * TILE_GAP

	local byWidth = vp.X / railW
	local byHeight = (availH > 0) and (availH / railH) or 1

	local sc = math.min(byWidth, byHeight, 1.05)
	-- нижняя граница 0.55: плитка 55px, текст 7px — читаемо на телефоне
	sc = math.clamp(sc, 0.55, 1.05)

	--[[ НО ПОРОГ УСТУПАЕТ ФИЗИКЕ.

		Порог читаемости не должен ломать вёрстку: если влезает только
		меньше — вписываемся, а не обрезаем.
	]]
	if byHeight > 0 and byHeight < sc then
		sc = byHeight
	end

	menuScale.Scale = sc

	--[[ ПОЗИЦИЯ КОЛОНКИ.

		БАГ: раньше позиция считалась как 0.5 + (rTop-rBot)/2 в координатах
		ЭКРАНА и делилась на масштаб. Но UIScale сжимает ВСЁ вокруг
		центра экрана, поэтому низ колонки уезжал ниже, чем ожидалось:
		на iPhone 390 он оказывался на 348px при кнопке зон на 306px —
		НАЕЗД на 42px (видно на скриншоте).

		Считаем в ФИЗИЧЕСКИХ пикселях и переводим обратно в координаты
		GUI (делим на масштаб), с якорем (1, 0):
		  • верх  = середина доступной зоны − половина высоты колонки
		  • низ   = верх + высота колонки  (гарантированно выше зон)
	]]
	local railPhys = railH * sc
	local availTop = rTop
	local availBot = vp.Y - rBot
	local centerPhys = (availTop + availBot) / 2
	local topPhys = centerPhys - railPhys / 2

	-- страховка: не выходим за доступную зону сверху/снизу
	if topPhys < availTop then topPhys = availTop end
	if topPhys + railPhys > availBot then topPhys = availBot - railPhys end
	if topPhys < 0 then topPhys = 0 end

	rail.AnchorPoint = Vector2.new(1, 0)
	rail.Position = UDim2.fromScale(1, 0) + UDim2.fromOffset(-DOCK_RIGHT_INSET, topPhys / sc)
end

updateMenuScale()
if workspace.CurrentCamera then
	workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(updateMenuScale)
end
-- размер безопасной зоны может прийти на кадр позже камеры (поворот телефона)
menuGui:GetPropertyChangedSignal("AbsoluteSize"):Connect(updateMenuScale)

--[[ Шестерёнка может появиться ПОСЛЕ меню: SettingsClient ждёт свои
	конфиги/Remote и создаёт SettingsGearButton позже первого расчёта.
	Как только она создана или сдвинулась (ресайз/поворот) — колонка сразу
	пересчитывается под её реальный низ, наезд не успевает остаться. ]]
playerGui.DescendantAdded:Connect(function(desc)
	if desc.Name ~= "SettingsGearButton" then return end
	task.defer(updateMenuScale)
	-- Только AbsolutePosition (верхний край): AbsoluteSize меняется при
	-- ховер-uScale шестерёнки и заставил бы колонку дёргаться на 3px.
	desc:GetPropertyChangedSignal("AbsolutePosition"):Connect(updateMenuScale)
end)
-- шестерёнка могла быть создана ДО этого скрипта — цепляемся и к готовой
local existingGear = findSettingsGear()
if existingGear then
	task.defer(updateMenuScale)
	existingGear:GetPropertyChangedSignal("AbsolutePosition"):Connect(updateMenuScale)
end



--[[ ────────────────────────────────────────────────────────────────────
	Иконки меню.

	КАК ПОДСТИТЬ СВОИ КАРТИНКИ
	Исходники лежат в assets/menu_icons/ (256x256, PNG с прозрачностью).
	Загрузи файл в Roblox (Create > Upload) и вставь номер вместо текущего.
	Если картинка не загрузилась или её заблокировала модерация, плитка
	сама подменится аккуратным векторным силуэтом и проявит картинку,
	как только модерация её пропустит.
──────────────────────────────────────────────────────────────────── ]]
local ICONS = {
	Cases = "rbxassetid://96793225755412",      -- золотой кейс с замком
	Inventory = "rbxassetid://76942269879479",  -- рюкзак
	Auction = "rbxassetid://96255152185249",    -- весы
	Shop = "rbxassetid://97059517788564",       -- тележка
	Trade = "rbxassetid://109154591060685",     -- две стрелки по кругу
}

--[[ Цветные ОРЕОЛЫ под предметами. Мягкий силуэт предмета в его цвете —
	он лежит под иконкой и отделяет её от тёмной плитки. Без него тёмные
	предметы (рюкзак, тележка) сливаются с фоном.
	Пока ID нулевые — ореол рисуется градиентом, этого достаточно. ]]
local GLOWS = {
	Cases = "rbxassetid://0",
	Inventory = "rbxassetid://0",
	Auction = "rbxassetid://0",
	Shop = "rbxassetid://0",
	Trade = "rbxassetid://0",
}

--[[ Запасные векторные иконки. Показываются ТОЛЬКО пока настоящая картинка
	не загрузилась: Roblox проверяет загруженные изображения модерацией, и
	какое-то время после аплоада они недоступны (state = "Pending").
	Рисуем узнаваемые силуэты примитивами, чтобы плитка никогда не
	выглядела сломанной. Как только картинка готова — она плавно проявляется,
	а заглушка удаляется. ]]
local function makeFallbackIcon(kind, parent, accent)
	local dark = accent:Lerp(Color3.new(0, 0, 0), 0.45)
	local light = accent:Lerp(Color3.new(1, 1, 1), 0.38)

	local holder = Instance.new("Frame")
	holder.Name = "Placeholder"
	holder.AnchorPoint = Vector2.new(0.5, 0.5)
	holder.Position = UDim2.new(0.5, 0, 0.37, 0)
	holder.Size = UDim2.fromOffset(52, 52)
	holder.BackgroundTransparency = 1
	holder.ZIndex = 27
	holder.Parent = parent

	local function shape(px, py, w, h, col, rot, radius)
		local f = Instance.new("Frame")
		f.AnchorPoint = Vector2.new(0.5, 0.5)
		f.Position = UDim2.new(px, 0, py, 0)
		f.Size = UDim2.fromOffset(w, h)
		f.BackgroundColor3 = col
		f.BorderSizePixel = 0
		f.Rotation = rot or 0
		f.ZIndex = 28
		f.Parent = holder
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0, radius or 2)
		c.Parent = f
		return f
	end

	if kind == "Cases" then
		shape(0.5, 0.66, 36, 18, accent, 0, 4)   -- корпус
		shape(0.5, 0.52, 36, 10, light, 0, 4)    -- крышка
		shape(0.5, 0.64, 7, 8, dark, 0, 2)       -- замок
	elseif kind == "Inventory" then
		shape(0.5, 0.35, 11, 5, light, 0, 2)     -- ручка
		shape(0.5, 0.62, 28, 26, accent, 0, 8)   -- корпус
		shape(0.5, 0.50, 29, 12, light, 0, 6)    -- клапан
		shape(0.5, 0.68, 12, 8, dark, 0, 2)      -- карман
	elseif kind == "Auction" then
		shape(0.5, 0.40, 36, 3, accent, 0, 1)    -- перекладина
		shape(0.5, 0.56, 3, 20, accent, 0, 1)    -- стойка
		shape(0.5, 0.72, 18, 4, accent, 0, 2)    -- основание
		shape(0.24, 0.56, 12, 7, light, 0, 2)    -- левая чаша
		shape(0.76, 0.56, 12, 7, light, 0, 2)    -- правая чаша
	elseif kind == "Shop" then
		shape(0.56, 0.50, 26, 15, accent, 0, 3)  -- корзина
		shape(0.28, 0.42, 3, 16, light, 30, 1)   -- ручка
		shape(0.44, 0.65, 6, 6, light, 0, 3)     -- колесо
		shape(0.70, 0.65, 6, 6, light, 0, 3)     -- колесо
	elseif kind == "Trade" then
		shape(0.46, 0.34, 24, 4, accent, 0, 2)   -- верхняя стрелка
		shape(0.80, 0.34, 8, 8, accent, 45, 1)   -- наконечник вправо
		shape(0.54, 0.62, 24, 4, light, 0, 2)    -- нижняя стрелка
		shape(0.20, 0.62, 8, 8, light, 45, 1)    -- наконечник влево
	elseif kind == "Zones" then
		shape(0.5, 0.44, 20, 20, accent, 0, 10)
		shape(0.5, 0.44, 8, 8, Color3.fromRGB(24, 18, 40), 0, 4)
		shape(0.5, 0.60, 13, 13, accent, 45, 2)
	end

	return holder
end

-- ═══════════════════════════════════════════════════════════════════════════
-- ПЕРЕЛИВАЮЩИЙСЯ ГЛЯНЦЕВЫЙ БЛИК ПО КОНТУРУ ПЛИТОК (UIStroke + UIGradient)
--
-- Как это работает:
--   • внутрь каждой UIStroke кладётся UIGradient с ColorSequence: по краям —
--     БАЗОВЫЙ цвет рамки (золотой / голубой / фиолетовый / синий), в середине —
--     почти белый пик. Поэтому рамка никогда не становится чёрной или
--     невидимой: вне блика она ровно того цвета, что и была;
--   • Rotation градиента непрерывно растёт (полный оборот за SHINE_PERIOD
--     секунд) — яркая полоса бежит по периметру рамки;
--   • у каждой следующей плитки сверху вниз начальная фаза сдвинута на
--     SHINE_PHASE_STEP градусов — блики идут волной, а не синхронно;
--   • при наведении скорость перелива плавно ускоряется до SHINE_HOVER_SPEED,
--     при уводе курсора возвращается к базовой (толщину обводки уже
--     увеличивает существующий ховер-твин: 1.8 → 2.4);
--   • всё считается ОДНИМ подключением к Heartbeat на все 5 плиток.
-- ═══════════════════════════════════════════════════════════════════════════
local SHINE_PERIOD = 1.6          -- секунд на полный оборот (быстрый, 1.4–1.8 с)
local SHINE_PHASE_STEP = 54       -- сдвиг фазы между плитками, градусы
local SHINE_BASE_SPEED = 1        -- обычная скорость перелива
local SHINE_HOVER_SPEED = 2.6     -- скорость перелива при наведении курсора

-- Толщина обводки (масштабируется вместе с колонкой через UIScale).
local STROKE_THICKNESS = 2.8       -- обычная
local STROKE_THICKNESS_HOVER = 3.6 -- при наведении
local STROKE_TRANSPARENCY = 0.05   -- рамка почти непрозрачная: блик должен читаться

local shineTiles = {}

-- Сильный контраст: насыщенный ЦВЕТ ТЕМЫ по краям и почти белый неоновый пик
-- в центре. Плечи узкие (0.18 / 0.82) — блик получается резким и заметным,
-- а не размазанным. Затемнения в серый/чёрный нет вообще: край = чистый акцент,
-- поэтому рамка никогда не выглядит тусклой.
local WHITE = Color3.fromRGB(255, 255, 255)
local function makeShineColorSequence(baseColor, boosted)
	local peak = baseColor:Lerp(WHITE, boosted and 0.97 or 0.88)
	local shoulder = baseColor:Lerp(WHITE, boosted and 0.66 or 0.46)
	local edge = boosted and baseColor:Lerp(WHITE, 0.10) or baseColor
	return ColorSequence.new({
		ColorSequenceKeypoint.new(0.00, edge),
		ColorSequenceKeypoint.new(0.18, shoulder),
		ColorSequenceKeypoint.new(0.50, peak),
		ColorSequenceKeypoint.new(0.82, shoulder),
		ColorSequenceKeypoint.new(1.00, edge),
	})
end

local function registerShine(button, stroke, baseColor, phaseDegrees)
	local gradient = Instance.new("UIGradient")
	gradient.Name = "ShineGradient"
	gradient.Color = makeShineColorSequence(baseColor)
	gradient.Rotation = phaseDegrees % 360
	gradient.Parent = stroke

	local entry = {
		Button = button,
		Stroke = stroke,
		Gradient = gradient,
		Angle = phaseDegrees % 360,
		Speed = SHINE_BASE_SPEED,
		SpeedTarget = SHINE_BASE_SPEED,
		-- палитры: обычная и «вспыхнувшая» (ховер)
		NormalColor = makeShineColorSequence(baseColor, false),
		HoverColor = makeShineColorSequence(baseColor, true),
	}
	table.insert(shineTiles, entry)
	return entry
end

local function makeTile(order, name, iconKey, titleText, accentColor)
	local btn = Instance.new("TextButton")
	btn.Name = name
	btn.LayoutOrder = order
	btn.Size = UDim2.new(0, TILE_W, 0, TILE_H)
	btn.BackgroundColor3 = THEME.Panel
	btn.BorderSizePixel = 0
	btn.Text = ""
	btn.AutoButtonColor = false
	btn.ClipsDescendants = false
	btn.ZIndex = 26
	btn.Parent = rail

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 14)
	corner.Parent = btn

	-- ПОДЛОЖКА 50% ПРОЗРАЧНОСТИ: сквозь плитку видно мир, но текст
	-- и предмет остаются читаемыми за счёт тонкой обводки и свечения снизу.
	btn.BackgroundTransparency = 0.5

	local grad = Instance.new("UIGradient")
	grad.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(38, 46, 68)),
		ColorSequenceKeypoint.new(0.55, Color3.fromRGB(24, 30, 44)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(14, 18, 27)),
	})
	grad.Rotation = 90
	grad.Parent = btn

	-- Внутреннее свечение снизу, тонированное в акцент
	local innerGlow = Instance.new("Frame")
	innerGlow.Name = "AccentGlow"
	innerGlow.AnchorPoint = Vector2.new(0.5, 1)
	innerGlow.Position = UDim2.new(0.5, 0, 1, 0)
	innerGlow.Size = UDim2.new(1, 0, 0.62, 0)
	innerGlow.BackgroundColor3 = accentColor
	innerGlow.BackgroundTransparency = 0.72
	innerGlow.BorderSizePixel = 0
	innerGlow.ZIndex = 26
	innerGlow.Parent = btn

	local glowCorner = Instance.new("UICorner")
	glowCorner.CornerRadius = UDim.new(0, 14)
	glowCorner.Parent = innerGlow

	local glowGrad = Instance.new("UIGradient")
	glowGrad.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(0, 0, 0)),
		ColorSequenceKeypoint.new(1, accentColor),
	})
	glowGrad.Rotation = 90
	glowGrad.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(1, 0.15),
	})
	glowGrad.Parent = innerGlow

	-- Стеклянный блик по верхней кромке
	local sheen = Instance.new("Frame")
	sheen.Name = "Sheen"
	sheen.AnchorPoint = Vector2.new(0.5, 0)
	sheen.Position = UDim2.new(0.5, 0, 0, 1)
	sheen.Size = UDim2.new(1, -14, 0, 22)
	sheen.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	sheen.BackgroundTransparency = 0.9
	sheen.BorderSizePixel = 0
	sheen.ZIndex = 26
	sheen.Parent = btn

	local sheenCorner = Instance.new("UICorner")
	sheenCorner.CornerRadius = UDim.new(0, 11)
	sheenCorner.Parent = sheen

	local sheenGrad = Instance.new("UIGradient")
	sheenGrad.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.25),
		NumberSequenceKeypoint.new(1, 1),
	})
	sheenGrad.Rotation = 90
	sheenGrad.Parent = sheen

	local stroke = Instance.new("UIStroke")
	stroke.Color = accentColor
	stroke.Thickness = STROKE_THICKNESS
	stroke.Transparency = STROKE_TRANSPARENCY
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = btn

	-- Бегущий блик по контуру: UIGradient внутри самой UIStroke.
	-- Фаза сдвигается вниз по колонке (order 1..5) — блики идут волной.
	local shine = registerShine(btn, stroke, accentColor, (order - 1) * SHINE_PHASE_STEP)

	-- ── Сам предмет ────────────────────────────────────────────────────
	local iconId = ICONS[iconKey]
	local hasId = iconId ~= nil and iconId ~= "" and iconId ~= "rbxassetid://0"

	-- ── ОРЕОЛ ──────────────────────────────────────────────────────────
	-- Раньше под предметом лежал тёмный радиальный круг (UIGradient на
	-- Frame) — на скриншоте он читался как грязное пятно под рюкзаком и
	-- тележкой. Убран.
	-- Теперь свечение повторяет ФОРМУ предмета: та же картинка, увеличенная,
	-- размытая и залитая цветом акцента. Никаких кругов и пятен.
	local halo = Instance.new("ImageLabel")
	halo.Name = "Halo"
	halo.AnchorPoint = Vector2.new(0.5, 0.5)
	halo.Position = UDim2.new(0.5, 0, 0.37, 0)
	halo.Size = UDim2.fromOffset(112, 112)
	halo.BackgroundTransparency = 1
	halo.BorderSizePixel = 0
	halo.ImageTransparency = 0.55
	halo.ImageColor3 = accentColor
	halo.ScaleType = Enum.ScaleType.Fit
	halo.ZIndex = 26
	halo.Visible = false
	halo.Parent = btn

	local iconImage = Instance.new("ImageLabel")
	iconImage.Name = "Icon"
	iconImage.AnchorPoint = Vector2.new(0.5, 0.5)
	-- Плитка выросла на 20% (127x120), иконка — пропорционально (84→101):
	-- относительная посадка прежняя (центр 0.35, низ в ~1.5px над подписью,
	-- верх рамки внутри зазора 12px между плитками). Подпись тоже ×1.2 ниже.
	iconImage.Position = UDim2.new(0.5, 0, 0.35, 0)
	iconImage.Size = UDim2.fromOffset(101, 101)
	iconImage.BackgroundTransparency = 1
	iconImage.ScaleType = Enum.ScaleType.Fit
	iconImage.ImageTransparency = 1
	iconImage.ZIndex = 29

	-- ── Логика показа ──────────────────────────────────────────────────
	-- ВАЖНО: картинка видима СРАЗУ. ImageLabel сам подгружает ассет и
	-- покажет его, как только Roblox отдаст файл. Никаких проверок
	-- IsLoaded — на клиенте он может не переключиться вовсе, и тогда
	-- плитка навсегда оставалась бы с заглушкой.
	--
	-- Заглушка нужна только на случай, если картинки реально нет
	-- (заблокирована модерацией). Она лежит ПОД картинкой и видна,
	-- только пока та прозрачна/пустая.
	local placeholder = nil

	if hasId then
		iconImage.Image = iconId
		iconImage.ImageTransparency = 0
		iconImage.Parent = btn

		-- ореол = та же картинка, размытая и в цвете акцента
		halo.Image = iconId
		halo.Visible = true

		-- страховка: если через 6с картинка так и не появилась,
		-- аккуратно показываем силуэт (и убираем, когда картинка придёт)
		placeholder = makeFallbackIcon(iconKey, btn, accentColor)
		placeholder.ZIndex = 27

		local settled = false
		local function onLoaded()
			if settled then return end
			settled = true
			if placeholder then
				placeholder.Visible = false
				task.delay(0.3, function()
					if placeholder then placeholder:Destroy() end
				end)
			end
		end

		if iconImage.IsLoaded then
			onLoaded()
		else
			iconImage:GetPropertyChangedSignal("IsLoaded"):Connect(function()
				if iconImage.IsLoaded then onLoaded() end
			end)
		end
		-- даже если сигнал не придёт — через 6с просто прячем заглушку:
		-- картинка к этому моменту либо есть, либо её нет навсегда
		task.delay(6, function()
			if settled then return end
			settled = true
			if placeholder then
				placeholder.Visible = false
				task.delay(0.45, function()
					if placeholder then placeholder:Destroy() end
				end)
			end
		end)
	else
		halo.Visible = false
		placeholder = makeFallbackIcon(iconKey, btn, accentColor)
	end

	-- ── Подпись ────────────────────────────────────────────────────────
	local cap = Instance.new("TextLabel")
	cap.Name = "Caption"
	cap.AnchorPoint = Vector2.new(0.5, 1)
	cap.Size = UDim2.new(1, -10, 0, 18)
	cap.Position = UDim2.new(0.5, 0, 1, -8)
	cap.BackgroundTransparency = 1
	cap.Font = Enum.Font.GothamBlack
	cap.TextSize = 15
	cap.TextWrapped = true
	cap.TextColor3 = accentColor
	cap.Text = titleText
	cap.ZIndex = 29
	cap.Parent = btn

	-- ── Наведение / нажатие ────────────────────────────────────────────
	btn.MouseEnter:Connect(function()
		TweenService:Create(btn, TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			BackgroundColor3 = THEME.PanelHover,
		}):Play()
		TweenService:Create(stroke, TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Transparency = 0,
			Thickness = STROKE_THICKNESS_HOVER,
		}):Play()
		if shine then
			shine.SpeedTarget = SHINE_HOVER_SPEED      -- перелив ускоряется
			shine.Gradient.Color = shine.HoverColor    -- и вспыхивает ярче
		end
		TweenService:Create(innerGlow, TweenInfo.new(0.16), { BackgroundTransparency = 0.74 }):Play()
		if iconImage.Parent then
			TweenService:Create(iconImage, TweenInfo.new(0.18, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
				Size = UDim2.fromOffset(109, 109),
				Rotation = 3,
			}):Play()
			if halo.Visible then
				TweenService:Create(halo, TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
					ImageTransparency = 0.28,
					Size = UDim2.fromOffset(126, 126),
				}):Play()
			end
		end
	end)

	btn.MouseLeave:Connect(function()
		TweenService:Create(btn, TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			BackgroundColor3 = THEME.Panel,
		}):Play()
		TweenService:Create(stroke, TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Transparency = STROKE_TRANSPARENCY,
			Thickness = STROKE_THICKNESS,
		}):Play()
		if shine then
			shine.SpeedTarget = SHINE_BASE_SPEED
			shine.Gradient.Color = shine.NormalColor
		end
		TweenService:Create(innerGlow, TweenInfo.new(0.16), { BackgroundTransparency = 0.88 }):Play()
		if iconImage.Parent then
			TweenService:Create(iconImage, TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				Size = UDim2.fromOffset(98, 98),
				Rotation = 0,
			}):Play()
			if halo.Visible then
				TweenService:Create(halo, TweenInfo.new(0.24, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
					ImageTransparency = 0.55,
					Size = UDim2.fromOffset(112, 112),
				}):Play()
			end
		end
	end)

	btn.MouseButton1Down:Connect(function()
		if iconImage.Parent then
			TweenService:Create(iconImage, TweenInfo.new(0.08), { Size = UDim2.fromOffset(90, 90) }):Play()
		end
	end)
	btn.MouseButton1Up:Connect(function()
		if iconImage.Parent then
			TweenService:Create(iconImage, TweenInfo.new(0.16, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
				Size = UDim2.fromOffset(109, 109),
			}):Play()
		end
	end)

	return btn, cap
end

-- подгоняем колонку под экран (вызывается после сборки плиток)
--[[ ПОДГОНКА КОЛОНКИ ПОД ЭКРАН (единая точка — updateMenuScale выше).

	Раньше здесь создавался ВТОРОЙ UIScale (railScale) поверх menuScale —
	масштабы перемножались и колонка разваливалась. Теперь весь расчёт
	живёт в updateMenuScale, а syncRail оставлен как совместимый вход.
]]
local function syncRail()
	updateMenuScale()
end


local btnCases = makeTile(1, "MenuCases", "Cases", "КЕЙСЫ", THEME.Gold)
local btnInv, lblInv = makeTile(2, "MenuInventory", "Inventory", "ИНВЕНТАРЬ 0", THEME.Cyan)
local btnAuction = makeTile(3, "MenuAuction", "Auction", "АУКЦИОН", THEME.Gold)
local btnShop = makeTile(4, "MenuShop", "Shop", "МАГАЗИН", THEME.Purple)
local btnTrade = makeTile(5, "MenuTrade", "Trade", "ОБМЕН", THEME.Blue)

-- Один Heartbeat на все плитки: двигаем Rotation градиента.
-- Отдельные циклы на каждую кнопку не нужны — 5 итераций за кадр это дёшево.
RunService.Heartbeat:Connect(function(deltaTime)
	local dt = math.clamp(deltaTime, 0, 0.1)
	for index = #shineTiles, 1, -1 do
		local entry = shineTiles[index]
		local button = entry.Button
		if not button or not button.Parent then
			table.remove(shineTiles, index)
		else
			-- плавно подтягиваем скорость к целевой (ховер / обычное состояние)
			entry.Speed += (entry.SpeedTarget - entry.Speed) * math.min(1, dt * 9)
			entry.Angle = (entry.Angle + dt * (360 / SHINE_PERIOD) * entry.Speed) % 360
			entry.Gradient.Rotation = entry.Angle
		end
	end
end)

task.defer(syncRail)
if workspace.CurrentCamera then
	workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(syncRail)
end

local function lockHidden(btn)
	if not btn:IsA("GuiButton") then return end
	btn.Visible = false
	btn.Active = false
	if not btn:GetAttribute("LockedByUnifiedMenu") then
		btn:SetAttribute("LockedByUnifiedMenu", true)
		btn:GetPropertyChangedSignal("Visible"):Connect(function()
			if btn.Visible then
				btn.Visible = false
			end
		end)
	end
end

local legacyButtonNames = {
	AuctionSquareButton = true,
	ShopSquareButton = true,
	TradeOpenButton = true,
	CasesSquareButton = true,
	InventorySquareButton = true,
}

local function hideLegacyButtons()
	for _, guiObj in ipairs(playerGui:GetChildren()) do
		if guiObj ~= menuGui and guiObj:IsA("ScreenGui") then
			for _, desc in ipairs(guiObj:GetDescendants()) do
				if desc:IsA("GuiButton") and legacyButtonNames[desc.Name] then
					lockHidden(desc)
				end
			end
		end
	end
end

playerGui.DescendantAdded:Connect(function(desc)
	if desc:IsA("GuiButton") and legacyButtonNames[desc.Name] and not desc:IsDescendantOf(menuGui) then
		task.defer(lockHidden, desc)
	end
end)

hideLegacyButtons()

-- Синхронизация счётчика инвентаря
local invEvent = ReplicatedStorage:WaitForChild("InventoryEvent", 15)
if invEvent then
	invEvent.OnClientEvent:Connect(function(mode, items)
		if mode == "Sync" and typeof(items) == "table" then
			lblInv.Text = "ИНВЕНТАРЬ " .. tostring(#items)
		end
	end)
end

-- Переключение окон кейсов/инвентаря без наложения друг на друга.
local NAV_CASE_MODAL_NAMES = {
	"CaseSelectorModal",
	"CaseOpeningPanel",
	"InventoryModal",
	"SkinDetailsOverlay",
	"AdminPanelPro",
}

local function isVisibleGuiObject(obj)
	return obj ~= nil and obj:IsA("GuiObject") and obj.Visible
end

local function findCaseScreenGuiForSwitch(targetName)
	local fallback
	local alreadyOpen
	for _, sg in ipairs(playerGui:GetChildren()) do
		if sg:IsA("ScreenGui") and sg ~= menuGui then
			local selector = sg:FindFirstChild("CaseSelectorModal", true)
			local inventory = sg:FindFirstChild("InventoryModal", true)
			local casePanel = sg:FindFirstChild("CaseOpeningPanel", true)
			if selector or inventory then
				fallback = fallback or sg
				if targetName == "InventoryModal" then
					-- Приоритет GUI с открытым каталогом/кейсом: инвентарь
					-- должен переключить именно это окно, а не соседний дубликат.
					if isVisibleGuiObject(selector) or isVisibleGuiObject(casePanel) then
						return sg
					end
					if isVisibleGuiObject(inventory) then alreadyOpen = alreadyOpen or sg end
				else
					-- Приоритет уже открытого инвентаря — повторный клик закроет его.
					if isVisibleGuiObject(inventory) then return sg end
					if isVisibleGuiObject(selector) or isVisibleGuiObject(casePanel) then
						alreadyOpen = alreadyOpen or sg
					end
				end
			end
		end
	end
	return alreadyOpen or fallback
end

local function closeCaseModalsOutside(keepGui)
	-- Если в PlayerGui осталась старая копия окна, она не должна лежать
	-- под инвентарём отдельным ScreenGui.
	for _, sg in ipairs(playerGui:GetChildren()) do
		if sg:IsA("ScreenGui") and sg ~= menuGui and sg ~= keepGui then
			for _, modalName in ipairs(NAV_CASE_MODAL_NAMES) do
				local modal = sg:FindFirstChild(modalName, true)
				if modal and modal:IsA("GuiObject") then modal.Visible = false end
			end
			local back = sg:FindFirstChild("ModalBackdrop", true)
			if back and back:IsA("GuiObject") then back.Visible = false end
		end
	end
end

local function fallbackExclusiveCaseSwitch(targetGui, targetName)
	local target = targetGui and targetGui:FindFirstChild(targetName, true)
	if not (target and target:IsA("GuiObject")) then return end
	local shouldOpen = not target.Visible

	for _, sg in ipairs(playerGui:GetChildren()) do
		if sg:IsA("ScreenGui") and sg ~= menuGui then
			for _, modalName in ipairs(NAV_CASE_MODAL_NAMES) do
				local modal = sg:FindFirstChild(modalName, true)
				if modal and modal:IsA("GuiObject") then
					modal.Visible = shouldOpen and modal == target
				end
			end
			local back = sg:FindFirstChild("ModalBackdrop", true)
			if back and back:IsA("GuiObject") then back.Visible = false end
		end
	end

	if shouldOpen then target.Visible = true end
	local targetBack = targetGui:FindFirstChild("ModalBackdrop", true)
	if targetBack and targetBack:IsA("GuiObject") then targetBack.Visible = shouldOpen end
end

local function closeAuctionForCaseSwitch()
	local auctionGui = playerGui:FindFirstChild("CaseAuctionGui")
	if not auctionGui then return end
	local router = auctionGui:FindFirstChild("AuctionModalRouter", true)
	if router and router:IsA("BindableEvent") then
		router:Fire("Close")
		return
	end
	for _, name in ipairs({"AuctionWindow", "AuctionBackdrop", "CreateListing", "AuctionDetailsOverlay", "AuctionItemDetails"}) do
		local obj = auctionGui:FindFirstChild(name, true)
		if obj and obj:IsA("GuiObject") then obj.Visible = false end
	end
	local openButton = auctionGui:FindFirstChild("AuctionSquareButton", true)
	if openButton and openButton:IsA("GuiObject") then openButton.Visible = true end
end

local function requestCaseModalFromMenu(targetName)
	local caseGui = findCaseScreenGuiForSwitch(targetName)
	if not caseGui then
		warn("[UNIFIED MENU] Case UI not found for", targetName)
		return
	end
	if targetName == "InventoryModal" then
		closeAuctionForCaseSwitch()
	end

	closeCaseModalsOutside(caseGui)
	local router = caseGui:FindFirstChild("CaseModalRouter", true)
	if router and router:IsA("BindableEvent") then
		router:Fire(targetName)
	else
		-- Совместимость со старой версией CaseClient.
		fallbackExclusiveCaseSwitch(caseGui, targetName)
	end
end

btnCases.MouseButton1Click:Connect(function()
	requestCaseModalFromMenu("CaseSelectorModal")
end)

btnInv.MouseButton1Click:Connect(function()
	requestCaseModalFromMenu("InventoryModal")
end)

btnAuction.MouseButton1Click:Connect(function()
	local ag = playerGui:FindFirstChild("CaseAuctionGui")
	if not ag then return end
	local auctionRouter = ag:FindFirstChild("AuctionModalRouter", true)
	if auctionRouter and auctionRouter:IsA("BindableEvent") then
		auctionRouter:Fire("Toggle")
		return
	end

	local win = ag:FindFirstChild("AuctionWindow", true)
	local back = ag:FindFirstChild("AuctionBackdrop", true)
	if not win then return end
	local shouldOpen = not win.Visible
	if shouldOpen then
		-- Older AuctionClient fallback: close case/inventory windows first.
		for _, sg in ipairs(playerGui:GetChildren()) do
			if sg:IsA("ScreenGui") and sg ~= menuGui and sg ~= ag then
				local caseRouter = sg:FindFirstChild("CaseModalRouter", true)
				if caseRouter and caseRouter:IsA("BindableEvent") then
					caseRouter:Fire("CloseForExternalWindow")
				end
			end
		end
		closeCaseModalsOutside(ag)
	end
	win.Visible = shouldOpen
	if back then back.Visible = shouldOpen end
end)

btnShop.MouseButton1Click:Connect(function()
	local us = playerGui:FindFirstChild("UpgradeShopGui")
	if us then
		local win = us:FindFirstChild("UpgradeWindow", true)
		local shade = us:FindFirstChild("Shade", true)
		if win then
			win.Visible = not win.Visible
			if shade then shade.Visible = win.Visible end
		end
	end
end)

btnTrade.MouseButton1Click:Connect(function()
	local tg = playerGui:FindFirstChild("TradeGui")
	if tg then
		local picker = tg:FindFirstChild("TradePlayerPicker", true)
		local back = tg:FindFirstChild("TradeBackdrop", true)
		local rem = ReplicatedStorage:FindFirstChild("TradeRemote")
		if picker then
			picker.Visible = not picker.Visible
			if back then back.Visible = picker.Visible end
			if picker.Visible and rem then
				rem:FireServer("RequestPlayers")
			end
		end
	end
end)
-- @AI-END
