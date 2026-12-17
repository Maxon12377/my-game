--[[
	IconsAtlas.lua  («IconsAtlas»)
	Тип: ModuleScript
	Где лежит: ReplicatedStorage > IconsAtlas (нужен require(ReplicatedStorage:WaitForChild("IconsAtlas")))
	Назначение: атлас иконок — 13 листов 1024×1024, сетка 6×6 (36 ячеек/лист).
	Лист 1 = кейсы 1–36; дальше скины потоком (410 шт. = 41 кейс × 10).
	API (только три функции): ApplyCase(imageObj, caseIdOrName), ApplySkin(imageObj, itemName, caseId?, slotIndex?),
	ApplyAny(imageObj, key, caseId?, slotIndex?). Возвращают true/false — применилась ли картинка.
	Внутреннее: applyData, CASE_SLOT_MAP / SKIN_SLOT_MAP (пустые), ITEM_OVERRIDES (пустые),
	SHEET1_CENTERS_1BASED (36 точных центров), getWeaponHeuristic для листов 2–13.
	Зависимость: ReplicatedStorage.CasesData (обязательна — без неё модуль не загрузится вовсе).
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CasesData = require(ReplicatedStorage:WaitForChild("CasesData"))
local UltraSkinsConfig
do
	local mod = ReplicatedStorage:FindFirstChild("UltraSkinsConfig")
	if mod and mod:IsA("ModuleScript") then
		local ok, res = pcall(require, mod)
		if ok and typeof(res) == "table" then UltraSkinsConfig = res end
	end
end

local IconsAtlas = {}

local function applyUltraSkin(imageObj, itemName)
	if not (imageObj and UltraSkinsConfig and typeof(itemName) == "string" and itemName ~= "") then
		return false
	end
	if not (imageObj:IsA("ImageLabel") or imageObj:IsA("ImageButton")) then
		return false
	end
	local skin = UltraSkinsConfig.GetSkinByName(itemName) or UltraSkinsConfig.GetSkinById(itemName)
	if not skin then return false end
	local sheetId, offset, size = UltraSkinsConfig.GetSheetRect(skin)
	if not sheetId then return false end
	local key = "ULTRA::" .. tostring(UltraSkinsConfig.SHEET_LAYOUT_MODE or "clean") .. "::" .. tostring(skin.Id)
	if imageObj:GetAttribute("_LastIconKey") == key and imageObj.Image == sheetId and imageObj.ImageRectOffset == offset and imageObj.ImageRectSize == size then
		return true
	end
	imageObj.Image = sheetId
	imageObj.ImageRectOffset = offset
	imageObj.ImageRectSize = size
	imageObj.ScaleType = Enum.ScaleType.Fit
	imageObj:SetAttribute("_LastIconKey", key)
	return true
end

-- 13 листов 1024x1024 (сетка 6x6 = 36 ячеек на лист; 13-й заполнен частично)
local SHEETS = {
	"rbxassetid://134770841372850", -- 1: Кейсы 1–36
	"rbxassetid://106762302778654", -- 2: Кейсы 37–41 + Скины 1–31
	"rbxassetid://132613655168958", -- 3: Скины 32–67
	"rbxassetid://118714566016167", -- 4: Скины 68–103
	"rbxassetid://89501232823790",  -- 5: Скины 104–139
	"rbxassetid://107869366477776", -- 6: Скины 140–175
	"rbxassetid://101666198251738", -- 7: Скины 176–211
	"rbxassetid://89323446926111",  -- 8: Скины 212–247
	"rbxassetid://104361979260863", -- 9: Скины 248–283
	"rbxassetid://119384941739513", -- 10: Скины 284–319
	"rbxassetid://101468450393321", -- 11: Скины 320–355
	"rbxassetid://119891842316817", -- 12: Скины 356–391
	"rbxassetid://103285224192104", -- 13: Скины 392–410 (наполовину пуст)
}

local TEX_SIZE = 1024
local COLS = 6
local ROWS = 6
local CELLS_PER_SHEET = COLS * ROWS
local CELL = TEX_SIZE / COLS -- ~170.67 px

local BASE_PROFILE = {
	cropSize = 128,
	ox = 0,
	oy = 2,
	cx = nil,
	cy = nil,
	scaleType = Enum.ScaleType.Fit,
}

-- Точные центры (cx, cy) по 1-му листу (ячейки 1..36 в 1-based формате)
local SHEET1_CENTERS_1BASED = {
	[1]  = { cx = 85.3,  cy = 88.5,  cropSize = 132 },
	[2]  = { cx = 256.0, cy = 89.0,  cropSize = 132 },
	[3]  = { cx = 426.7, cy = 89.0,  cropSize = 132 },
	[4]  = { cx = 597.3, cy = 88.0,  cropSize = 128 },
	[5]  = { cx = 768.0, cy = 88.0,  cropSize = 128 },
	[6]  = { cx = 938.7, cy = 88.0,  cropSize = 128 },

	[7]  = { cx = 85.3,  cy = 258.5, cropSize = 126 },
	[8]  = { cx = 256.0, cy = 258.5, cropSize = 126 },
	[9]  = { cx = 426.7, cy = 258.5, cropSize = 126 },
	[10] = { cx = 597.3, cy = 258.5, cropSize = 126 },
	[11] = { cx = 768.0, cy = 258.5, cropSize = 126 },
	[12] = { cx = 938.7, cy = 258.5, cropSize = 126 },

	[13] = { cx = 85.3,  cy = 429.5, cropSize = 128 },
	[14] = { cx = 256.0, cy = 429.5, cropSize = 128 },
	[15] = { cx = 426.7, cy = 429.5, cropSize = 128 },
	[16] = { cx = 597.3, cy = 429.5, cropSize = 128 },
	[17] = { cx = 768.0, cy = 429.5, cropSize = 128 },
	[18] = { cx = 938.7, cy = 429.5, cropSize = 128 },

	[19] = { cx = 85.3,  cy = 601.0, cropSize = 132 },
	[20] = { cx = 256.0, cy = 600.0, cropSize = 128 },
	[21] = { cx = 426.7, cy = 601.0, cropSize = 132 },
	[22] = { cx = 597.3, cy = 600.0, cropSize = 128 },
	[23] = { cx = 768.0, cy = 600.0, cropSize = 128 },
	[24] = { cx = 938.7, cy = 600.0, cropSize = 128 },

	[25] = { cx = 85.3,  cy = 770.5, cropSize = 128 },
	[26] = { cx = 256.0, cy = 770.5, cropSize = 128 },
	[27] = { cx = 426.7, cy = 771.5, cropSize = 132 },
	[28] = { cx = 597.3, cy = 770.5, cropSize = 128 },
	[29] = { cx = 768.0, cy = 770.5, cropSize = 128 },
	[30] = { cx = 938.7, cy = 770.5, cropSize = 128 },

	[31] = { cx = 85.3,  cy = 941.0, cropSize = 128 },
	[32] = { cx = 256.0, cy = 941.0, cropSize = 128 },
	[33] = { cx = 426.7, cy = 941.0, cropSize = 128 },
	[34] = { cx = 597.3, cy = 941.0, cropSize = 128 },
	[35] = { cx = 768.0, cy = 941.0, cropSize = 128 },
	[36] = { cx = 938.7, cy = 941.0, cropSize = 128 },
}

-- Прямая привязка кейсов к листу и ячейке (1..36 на лист)
local CASE_SLOT_MAP = {
	-- ["Starter"] = { sheet = 1, cell = 10 },
}

-- Прямая привязка скинов к листу (sheet 1..13) и ячейке (cell 1..36).
-- Ключи: "CaseId::SlotIndex", "CaseId::ItemName" или "ItemName".
local SKIN_SLOT_MAP = {
	-- ["Starter::8"] = { sheet = 2, cell = 12 },
	-- ["Starter::AK-47 | Азимов"] = { sheet = 2, cell = 12 },
}

-- Ручные поправки центров/размера по ключу ("CaseId::SlotIndex", "CaseId::ItemName", "ItemName", "CaseId" или "CaseName")
local ITEM_OVERRIDES = {
	-- ["Starter::8"] = { ox = 0, oy = 1, cropSize = 132 },
}

local function getWeaponHeuristic(itemName, isCase)
	if isCase then
		return { cropSize = 128, ox = 0, oy = 2 }
	end

	local name = tostring(itemName or ""):lower()
	if name:find("нож") or name:find("керамбит") or name:find("бабочк") or name:find("катана")
		or name:find("коготь") or name:find("штык") or name:find("стилет") or name:find("перчат") then
		return { cropSize = 132, ox = 0, oy = 1 }
	end

	if name:find("awp") or name:find("ak%-47") or name:find("m4a4") or name:find("m4a1%-s")
		or name:find("galil") or name:find("sg 553") or name:find("aug") or name:find("famas") then
		return { cropSize = 130, ox = 0, oy = 1 }
	end

	return { cropSize = 124, ox = 0, oy = 2 }
end

local function mergeProfile(base, override)
	local out = {
		cropSize = base.cropSize,
		ox = base.ox,
		oy = base.oy,
		cx = base.cx,
		cy = base.cy,
		scaleType = base.scaleType,
	}
	if typeof(override) == "table" then
		if override.cropSize ~= nil then out.cropSize = override.cropSize end
		if override.ox ~= nil then out.ox = override.ox end
		if override.oy ~= nil then out.oy = override.oy end
		if override.cx ~= nil then out.cx = override.cx end
		if override.cy ~= nil then out.cy = override.cy end
		if override.scaleType ~= nil then out.scaleType = override.scaleType end
	end
	return out
end

local function findEntry(mapTable, keys)
	for _, key in ipairs(keys) do
		if key and mapTable[key] then
			return mapTable[key]
		end
	end
	return nil
end

local function resolveSheetAndCell(globalIndex, slotMap, keys)
	local mapped = findEntry(slotMap, keys)
	if typeof(mapped) == "table" and mapped.sheet and mapped.cell then
		local sheetNum = math.clamp(tonumber(mapped.sheet) or 1, 1, #SHEETS)
		local cellNum = math.clamp(tonumber(mapped.cell) or 1, 1, CELLS_PER_SHEET)
		return sheetNum, cellNum - 1
	end

	local sheetNum = math.floor(globalIndex / CELLS_PER_SHEET) + 1
	local idxInSheet = globalIndex % CELLS_PER_SHEET
	return sheetNum, idxInSheet
end

local function getDefaultCenter(sheetNum, idxInSheet, itemName, isCase)
	local col = idxInSheet % COLS
	local row = math.floor(idxInSheet / COLS)

	if sheetNum == 1 and SHEET1_CENTERS_1BASED[idxInSheet + 1] then
		local entry = SHEET1_CENTERS_1BASED[idxInSheet + 1]
		return entry.cx, entry.cy, entry.cropSize
	end

	local h = getWeaponHeuristic(itemName, isCase)
	local cx = col * CELL + CELL * 0.5 + h.ox
	local cy = row * CELL + CELL * 0.5 + h.oy
	return cx, cy, h.cropSize
end

local function makeSpriteFromSlot(sheetNum, idxInSheet, itemName, isCase, customOverride, cacheKey)
	local sheetAsset = SHEETS[sheetNum]
	if not sheetAsset then
		return nil
	end

	local baseCx, baseCy, baseCrop = getDefaultCenter(sheetNum, idxInSheet, itemName, isCase)
	local cfg = mergeProfile(BASE_PROFILE, {
		cx = baseCx,
		cy = baseCy,
		cropSize = baseCrop,
	})
	cfg = mergeProfile(cfg, customOverride)

	local size = math.clamp(tonumber(cfg.cropSize) or BASE_PROFILE.cropSize, 24, CELL)
	local centerX = (tonumber(cfg.cx) or baseCx) + ((customOverride and customOverride.cx == nil and tonumber(customOverride.ox)) or 0)
	local centerY = (tonumber(cfg.cy) or baseCy) + ((customOverride and customOverride.cy == nil and tonumber(customOverride.oy)) or 0)

	local maxOffset = TEX_SIZE - size
	local x = math.clamp(centerX - size * 0.5, 0, maxOffset)
	local y = math.clamp(centerY - size * 0.5, 0, maxOffset)

	return {
		_key = cacheKey,
		Image = sheetAsset,
		ImageRectOffset = Vector2.new(x, y),
		ImageRectSize = Vector2.new(size, size),
		ScaleType = cfg.scaleType,
	}
end

-- Новые листы ТОЛЬКО для кейсов: 1020×1020, ровная сетка 6×6 по 170px.
-- Старые SHEETS остаются неизменными: на втором из них лежат скины.
-- Ключ — стабильный Id из CasesData, а не порядковый номер кейса.
local NEW_CASE_SHEETS = {
	"rbxassetid://132333352246777",
	"rbxassetid://125710162719737",
}
local NEW_CASE_CELLS = {
	["CrystalTier1"] = { 1, 1 },
	["CrystalTier2"] = { 1, 2 },
	["CrystalTier3"] = { 1, 3 },
	["FreeRescue"] = { 1, 4 },
	["FreeHourly"] = { 1, 5 },
	["FreeDaily"] = { 1, 6 },
	["Micro"] = { 1, 7 },
	["Pocket"] = { 1, 8 },
	["Budget"] = { 1, 9 },
	["Starter"] = { 1, 10 },
	["Rifle"] = { 1, 11 },
	["Elite"] = { 1, 12 },
	["Cyberpunk"] = { 1, 13 },
	["Shadow"] = { 1, 14 },
	["Magma"] = { 1, 15 },
	["Toxic"] = { 1, 16 },
	["Syndicate"] = { 1, 17 },
	["Phantom"] = { 1, 18 },
	["Royale"] = { 1, 19 },
	["Abyss"] = { 1, 20 },
	["Immortal"] = { 1, 21 },
	["Neon"] = { 1, 22 },
	["Inferno"] = { 1, 23 },
	["Frost"] = { 1, 24 },
	["Venom"] = { 1, 25 },
	["Galaxy"] = { 1, 26 },
	["Samurai"] = { 1, 27 },
	["Blood"] = { 1, 28 },
	["Ancient"] = { 1, 29 },
	["Ocean"] = { 1, 30 },
	["Stealth"] = { 1, 31 },
	["Dragon"] = { 1, 32 },
	["Diamond"] = { 1, 33 },
	["Glitch"] = { 1, 34 },
	["Titan"] = { 1, 35 },
	["Pharaoh"] = { 1, 36 },
	["Eclipse"] = { 2, 1 },
	["Infernal"] = { 2, 2 },
	["Divine"] = { 2, 3 },
	["Universe"] = { 2, 4 },
	["Ultimate"] = { 2, 5 },
}

local function makeNewCaseSprite(caseId)
	local slot = NEW_CASE_CELLS[caseId]
	if not slot then return nil end
	local asset, cell = NEW_CASE_SHEETS[slot[1]], slot[2] - 1
	if not asset then return nil end
	return {
		_key = "CASE::" .. tostring(caseId),
		Image = asset,
		ImageRectOffset = Vector2.new((cell % 6) * 170, math.floor(cell / 6) * 170),
		ImageRectSize = Vector2.new(170, 170),
		ScaleType = Enum.ScaleType.Fit,
	}
end

local NEW_SKIN_SHEETS = {
	"rbxassetid://103553286316686", -- Лист 01: СКИНЫ_ЛИСТ_01.png
	"rbxassetid://124381853710338", -- Лист 02: СКИНЫ_ЛИСТ_02.png
	"rbxassetid://123872302551771", -- Лист 03: СКИНЫ_ЛИСТ_03.png
	"rbxassetid://134449131057269", -- Лист 04: СКИНЫ_ЛИСТ_04.png
	"rbxassetid://119427108099693", -- Лист 05: СКИНЫ_ЛИСТ_05.png
	"rbxassetid://84998341745973",  -- Лист 06: СКИНЫ_ЛИСТ_06.png
	"rbxassetid://98011160368456",  -- Лист 07: СКИНЫ_ЛИСТ_07.png
	"rbxassetid://122607952177895", -- Лист 08: СКИНЫ_ЛИСТ_08.png
	"rbxassetid://138529517688957", -- Лист 09: СКИНЫ_ЛИСТ_09.png
	"rbxassetid://70629578917631",  -- Лист 10: СКИНЫ_ЛИСТ_10.png
}
local NEW_SKIN_CELLS = {
	["P250 | Неоновое пламя"] = { 1, 1 },
	["MAC-10 | Белый медведь"] = { 1, 2 },
	["MP9 | Модульный"] = { 1, 3 },
	["FAMAS | Высший порядок"] = { 1, 4 },
	["AUG | Сквозь время"] = { 1, 5 },
	["M4A4 | Император"] = { 1, 6 },
	["AWP | Азимов"] = { 1, 7 },
	["Five-SeveN | Разъярённая толпа"] = { 1, 8 },
	["AK-47 | Императрица"] = { 1, 9 },
	["Нож с лезвием-крюком | Градиент"] = { 1, 10 },
	["Glock-18 | Пулевая королева"] = { 1, 11 },
	["MAG-7 | Престиж"] = { 1, 12 },
	["SG 553 | Апокалипсис"] = { 1, 13 },
	["MP5-SD | Неоновый принц"] = { 1, 14 },
	["M4A1-S | Игрок два"] = { 1, 15 },
	["Desert Eagle | Код красный"] = { 1, 16 },
	["AWP | Поток информации"] = { 1, 17 },
	["M4A4 | Звёздный крейсер"] = { 1, 18 },
	["AK-47 | Неоновая революция"] = { 1, 19 },
	["Нож-бабочка | Градиент"] = { 1, 20 },
	["Five-SeveN | Каракули"] = { 1, 21 },
	["MAC-10 | Заточение"] = { 1, 22 },
	["USP-S | Билет в ад"] = { 1, 23 },
	["PP-Bizon | Космокот"] = { 1, 24 },
	["Dual Berettas | Плод воображения"] = { 1, 25 },
	["FAMAS | Быстрый взгляд"] = { 1, 26 },
	["MP7 | Дух бездны"] = { 1, 27 },
	["MP9 | Звёздный защитник"] = { 1, 28 },
	["AK-47 | Ночной кошмар"] = { 1, 29 },
	["Нож-бабочка | Изумрудная волна"] = { 1, 30 },
	["Dual Berettas | Убежище"] = { 1, 31 },
	["MAC-10 | Световой короб"] = { 1, 32 },
	["Nova | Тёмная сигила"] = { 1, 33 },
	["Glock-18 | Блок-18"] = { 1, 34 },
	["M4A1-S | Чёрный лотос"] = { 1, 35 },
	["Zeus x27 | Олимп"] = { 1, 36 },
	["USP-S | Зубоскал"] = { 2, 1 },
	["AWP | Хромовая пушка"] = { 2, 2 },
	["AK-47 | Наследство"] = { 2, 3 },
	["Нож Кукри | Градиент"] = { 2, 4 },
	["SG 553 | Киберсила"] = { 2, 5 },
	["P250 | Реконструкция"] = { 2, 6 },
	["MP9 | Пуховик"] = { 2, 7 },
	["Glock-18 | Умбра"] = { 2, 8 },
	["MAC-10 | Саккуба"] = { 2, 9 },
	["AWP | Двойственность"] = { 2, 10 },
	["M4A1-S | Эмфорозавр-S"] = { 2, 11 },
	["M4A4 | Темукау"] = { 2, 12 },
	["AK-47 | Выстрел в голову"] = { 2, 13 },
	["Специальные перчатки | Порок"] = { 2, 14 },
	["P90 | Призрак"] = { 2, 15 },
	["SG 553 | Виртуальный мир"] = { 2, 16 },
	["SSG 08 | Главное событие"] = { 2, 17 },
	["P2000 | Дождь из пуль"] = { 2, 18 },
	["AK-47 | Легион Анубиса"] = { 2, 19 },
	["M4A4 | Зубная фея"] = { 2, 20 },
	["MP9 | Поток информации"] = { 2, 21 },
	["Desert Eagle | Печатная плата"] = { 2, 22 },
	["AK-47 | Кровавый спорт"] = { 2, 23 },
	["Скелетный нож | Градиент"] = { 2, 24 },
	["CZ75-Auto | Вектор"] = { 2, 25 },
	["Glock-18 | Очищение"] = { 2, 26 },
	["P250 | Черпак"] = { 2, 27 },
	["M4A4 | В ролях"] = { 2, 28 },
	["USP-S | Захват"] = { 2, 29 },
	["M4A1-S | Контроль"] = { 2, 30 },
	["Перчатки спецназа | Кровавое стекло"] = { 2, 31 },
	["MP9 | Чёрный песок"] = { 2, 32 },
	["SG 553 | Алоха"] = { 2, 33 },
	["Glock-18 | Лунная ночь"] = { 2, 34 },
	["USP-S | Кортекс"] = { 2, 35 },
	["AUG | Стимфалий"] = { 2, 36 },
	["AWP | Мортис"] = { 3, 1 },
	["UMP-45 | Арктический волк"] = { 3, 2 },
	["MP7 | Кровавый спорт"] = { 3, 3 },
	["M4A4 | Нео-нуар"] = { 3, 4 },
	["Водительские перчатки | Королевский змей"] = { 3, 5 },
	["MP9 | Рулетка"] = { 3, 6 },
	["Glock-18 | Водяная книга"] = { 3, 7 },
	["P90 | Покинутый"] = { 3, 8 },
	["Dual Berettas | Кобра"] = { 3, 9 },
	["M4A1-S | Кошмар"] = { 3, 10 },
	["Sawed-Off | Пожиратель"] = { 3, 11 },
	["CZ75-Auto | Красный ястреб"] = { 3, 12 },
	["Нож с лезвием-крюком | Волны"] = { 3, 13 },
	["Glock-18 | Оксид"] = { 3, 14 },
	["P250 | Никогда не отступай"] = { 3, 15 },
	["FAMAS | Глаз Афины"] = { 3, 16 },
	["Desert Eagle | Меха-промышленность"] = { 3, 17 },
	["MP5-SD | Оксид"] = { 3, 18 },
	["UMP-45 | Восхождение"] = { 3, 19 },
	["AK-47 | Азимов"] = { 3, 20 },
	["AWP | Нео-нуар"] = { 3, 21 },
	["Медвежий нож | Градиент"] = { 3, 22 },
	["MAC-10 | Последнее слово"] = { 3, 23 },
	["Desert Eagle | Оксид"] = { 3, 24 },
	["P250 | Реальность"] = { 3, 25 },
	["SCAR-20 | Кровавый спорт"] = { 3, 26 },
	["M4A1-S | Декодер"] = { 3, 27 },
	["UMP-45 | Механическая пушка"] = { 3, 28 },
	["Galil AR | Синий титан"] = { 3, 29 },
	["USP-S | Неонуар"] = { 3, 30 },
	["Керамбит | Градиент"] = { 3, 31 },
	["Glock-18 | Высший порядок"] = { 3, 32 },
	["TEC-9 | Авария"] = { 3, 33 },
	["MP9 | Goo"] = { 3, 34 },
	["M4A4 | Безлюдный космос"] = { 3, 35 },
	["PP-Bizon | Фантом"] = { 3, 36 },
	["SG 553 | Фантом"] = { 4, 1 },
	["P250 | Видение"] = { 4, 2 },
	["Нож-бабочка | Мраморный градиент"] = { 4, 3 },
	["Five-SeveN | Взлом"] = { 4, 4 },
	["P90 | Граффити"] = { 4, 5 },
	["MAC-10 | Карнавал"] = { 4, 6 },
	["Nova | Exo"] = { 4, 7 },
	["M4A1-S | Мгновение"] = { 4, 8 },
	["P2000 | Империал"] = { 4, 9 },
	["SG 553 | Ядерный сад"] = { 4, 10 },
	["Штык-нож M9 | Гамма-волны"] = { 4, 11 },
	["FAMAS | Скрытый ход"] = { 4, 12 },
	["CZ75-Auto | Империал"] = { 4, 13 },
	["XM1014 | Slipstream"] = { 4, 14 },
	["AUG | Сидакшн"] = { 4, 15 },
	["MP9 | Воздушный замок"] = { 4, 16 },
	["SCAR-20 | Скрытый ход"] = { 4, 17 },
	["Керамбит | Изумрудная волна"] = { 4, 18 },
	["Glock-18 | Катакомбы"] = { 4, 19 },
	["M249 | Система безопасности"] = { 4, 20 },
	["MP9 | Смертельный яд"] = { 4, 21 },
	["XM1014 | Квазар"] = { 4, 22 },
	["Dual Berettas | Городской шок"] = { 4, 23 },
	["MAC-10 | Малахит"] = { 4, 24 },
	["AK-47 | Пустынный повстанец"] = { 4, 25 },
	["AWP | Ман-о'-вар"] = { 4, 26 },
	["Galil AR | Chatterbox"] = { 4, 27 },
	["Нож-бабочка | Сапфировая волна"] = { 4, 28 },
	["P250 | Валентность"] = { 4, 29 },
	["UMP-45 | Бунт"] = { 4, 30 },
	["AK-47 | Элитное снаряжение"] = { 4, 31 },
	["AWP | Червь"] = { 4, 32 },
	["MAG-7 | Heat"] = { 4, 33 },
	["Five-SeveN | Обезьянье дело"] = { 4, 34 },
	["M4A1-S | Гипербест"] = { 4, 35 },
	["M4A4 | День и ночь"] = { 4, 36 },
	["MAC-10 | Неоновый гонщик"] = { 5, 1 },
	["Штык-нож M9 | Рубиновая волна"] = { 5, 2 },
	["SG 553 | Атлас"] = { 5, 3 },
	["Dual Berettas | Дуэлянты"] = { 5, 4 },
	["P2000 | Пособие по выживанию"] = { 5, 5 },
	["AUG | Сайрекс"] = { 5, 6 },
	["Galil AR | Огненный"] = { 5, 7 },
	["M4A1-S | Золотая спираль"] = { 5, 8 },
	["PP-Bizon | Суд"] = { 5, 9 },
	["AK-47 | Поинт-дизаррей"] = { 5, 10 },
	["Керамбит | Мраморный градиент"] = { 5, 11 },
	["MAG-7 | Нео-нуар"] = { 5, 12 },
	["FAMAS | Выживший"] = { 5, 13 },
	["Glock-18 | Призрак"] = { 5, 14 },
	["P250 | Бумажный змей"] = { 5, 15 },
	["G3SG1 | Палач"] = { 5, 16 },
	["SSG 08 | Большая игра"] = { 5, 17 },
	["AK-47 | Вулкан"] = { 5, 18 },
	["USP-S | Убийство подтверждено"] = { 5, 19 },
	["Нож-бабочка | Кровавая паутина"] = { 5, 20 },
	["R8 Револьвер | Багровый веб"] = { 5, 21 },
	["SG 553 | Полосатый узор"] = { 5, 22 },
	["Desert Eagle | Коринфский"] = { 5, 23 },
	["SCAR-20 | Гром"] = { 5, 24 },
	["PP-Bizon | Осиное гнездо"] = { 5, 25 },
	["P90 | Азимов"] = { 5, 26 },
	["M4A4 | Королевский паладин"] = { 5, 27 },
	["R8 Револьвер | Выцветание"] = { 5, 28 },
	["Керамбит | Выцветание"] = { 5, 29 },
	["Glock-18 | Гриль"] = { 5, 30 },
	["USP-S | Защитный сет"] = { 5, 31 },
	["P90 | Элитное снаряжение"] = { 5, 32 },
	["FAMAS | Нейронная сеть"] = { 5, 33 },
	["M4A4 | Злобный даймё"] = { 5, 34 },
	["AK-47 | Аквамариновая месть"] = { 5, 35 },
	["AWP | Гипербест"] = { 5, 36 },
	["Нож с лезвием-крюком | Выцветание"] = { 6, 1 },
	["TEC-9 | Исаак"] = { 6, 2 },
	["CZ75-Auto | Искажение"] = { 6, 3 },
	["P90 | Модульный"] = { 6, 4 },
	["Galil AR | Ками"] = { 6, 5 },
	["M4A1-S | Атомный сплав"] = { 6, 6 },
	["XM1014 | Небесный защитник"] = { 6, 7 },
	["USP-S | Кайман"] = { 6, 8 },
	["M4A4 | Азимов"] = { 6, 9 },
	["Охотничий нож | Выцветание"] = { 6, 10 },
	["P90 | Теневая игра"] = { 6, 11 },
	["MP7 | Cirrus"] = { 6, 12 },
	["CZ75-Auto | Поляна"] = { 6, 13 },
	["Galil AR | Чёрный песок"] = { 6, 14 },
	["M4A1-S | Флешбэк"] = { 6, 15 },
	["P2000 | Море в огне"] = { 6, 16 },
	["USP-S | Сайрекс"] = { 6, 17 },
	["SSG 08 | Драконий огонь"] = { 6, 18 },
	["M4A4 | Базз Кулер"] = { 6, 19 },
	["Спортивные перчатки | Суперанпроводник"] = { 6, 20 },
	["FAMAS | Размерность"] = { 6, 21 },
	["P250 | Рентген"] = { 6, 22 },
	["Five-SeveN | Ками"] = { 6, 23 },
	["M249 | Магма"] = { 6, 24 },
	["M4A1-S | Страж"] = { 6, 25 },
	["Dual Berettas | Кобальтовый кварц"] = { 6, 26 },
	["Sawed-Off | Модерн"] = { 6, 27 },
	["AWP | Красная линия"] = { 6, 28 },
	["Керамбит | Багровая паутина"] = { 6, 29 },
	["Negev | Островное сокровище"] = { 6, 30 },
	["UMP-45 | Кость"] = { 6, 31 },
	["MAG-7 | Небесный защитник"] = { 6, 32 },
	["MAC-10 | Медный монолит"] = { 6, 33 },
	["AK-47 | Красная линия"] = { 6, 34 },
	["SG 553 | Пульс"] = { 6, 35 },
	["Nova | Антиквариат"] = { 6, 36 },
	["AUG | Хамелеон"] = { 7, 1 },
	["Нож-бабочка | Выцветание"] = { 7, 2 },
	["MP7 | Городской риск"] = { 7, 3 },
	["Negev | Пустынный удар"] = { 7, 4 },
	["P250 | Сверхновая"] = { 7, 5 },
	["SSG 08 | Бездна"] = { 7, 6 },
	["Desert Eagle | Заговор"] = { 7, 7 },
	["Nova | Койот"] = { 7, 8 },
	["PP-Bizon | Антиквариат"] = { 7, 9 },
	["M4A1-S | Сайрекс"] = { 7, 10 },
	["AK-47 | Огненный змей"] = { 7, 11 },
	["MAG-7 | Firestarter"] = { 7, 12 },
	["MP9 | Мёртвый налёт"] = { 7, 13 },
	["Five-SeveN | Городская опасность"] = { 7, 14 },
	["M4A1-S | Василиск"] = { 7, 15 },
	["P250 | Картель"] = { 7, 16 },
	["Штык-нож M9 | Выцветание"] = { 7, 17 },
	["MAC-10 | Лейтенант"] = { 7, 18 },
	["Tec-9 | Джеймсон"] = { 7, 19 },
	["Five-SeveN | Ретробутив"] = { 7, 20 },
	["Desert Eagle | Кумчо Дракона"] = { 7, 21 },
	["MP7 | Император"] = { 7, 22 },
	["AK-47 | Топливный инжектор"] = { 7, 23 },
	["AWP | Кровавый спорт"] = { 7, 24 },
	["Нож Боуи | Градиент"] = { 7, 25 },
	["MP7 | Неоновый принц"] = { 7, 26 },
	["PP-Bizon | Осёл"] = { 7, 27 },
	["Nova | Полярный узор"] = { 7, 28 },
	["P250 | Азимов"] = { 7, 29 },
	["MAC-10 | Сталкер"] = { 7, 30 },
	["Dual Berettas | Код красный"] = { 7, 31 },
	["AWP | Заражение"] = { 7, 32 },
	["AK-47 | Дикий лотос"] = { 7, 33 },
	["Galil AR | Восстание"] = { 7, 34 },
	["P90 | Космокот"] = { 7, 35 },
	["USP-S | Предатель"] = { 7, 36 },
	["Five-SeveN | Высший порядок"] = { 8, 1 },
	["SSG 08 | Хищник"] = { 8, 2 },
	["M4A1-S | Печатная плата"] = { 8, 3 },
	["Перчатки «Клык» | Нефрит"] = { 8, 4 },
	["MP9 | Старый друг"] = { 8, 5 },
	["Glock-18 | Зеркальный лабиринт"] = { 8, 6 },
	["XM1014 | Смокинг"] = { 8, 7 },
	["AK-47 | Ночной пламень"] = { 8, 8 },
	["SSG 08 | Безжалостный"] = { 8, 9 },
	["M4A4 | The Coalition"] = { 8, 10 },
	["Desert Eagle | Океанский привод"] = { 8, 11 },
	["AK-47 | Топ-секрет"] = { 8, 12 },
	["Нож-бабочка | Гамма-волны"] = { 8, 13 },
	["P250 | Инферно"] = { 8, 14 },
	["Dual Berettas | Элитный"] = { 8, 15 },
	["MAC-10 | Классика"] = { 8, 16 },
	["Glock-18 | Жертва"] = { 8, 17 },
	["MP5-SD | Агент"] = { 8, 18 },
	["FAMAS | Коммандос"] = { 8, 19 },
	["AUG | Коммандос"] = { 8, 20 },
	["AWP | Дикий огонь"] = { 8, 21 },
	["FAMAS | Коммандос (Тайное)"] = { 8, 22 },
	["Классический нож | Выцветание"] = { 8, 23 },
	["MAG-7 | Мементо"] = { 8, 24 },
	["FAMAS | Doomkitty"] = { 8, 25 },
	["Sawed-Off | Оранжевый DDPAT"] = { 8, 26 },
	["P90 | Слепой спот"] = { 8, 27 },
	["Desert Eagle | Гипнотический"] = { 8, 28 },
	["AWP | Удар молнии"] = { 8, 29 },
	["Штык-нож M9 | Градиент"] = { 8, 30 },
	["Nova | Восходящий поток"] = { 8, 31 },
	["MP9 | Ультрафиолет"] = { 8, 32 },
	["M4A1-S | Тёмная вода"] = { 8, 33 },
	["FAMAS | Пульс"] = { 8, 34 },
	["Штык-нож M9 | Багровая паутина"] = { 8, 35 },
	["MP7 | Океанская пена"] = { 8, 36 },
	["CZ75-Auto | Тропический шторм"] = { 9, 1 },
	["Desert Eagle | Койот"] = { 9, 2 },
	["AK-47 | Ягуар"] = { 9, 3 },
	["CZ75-Auto | Багровый веб"] = { 9, 4 },
	["Dual Berettas | Пантера"] = { 9, 5 },
	["CZ75-Auto | Ядовитый укус"] = { 9, 6 },
	["Desert Eagle | Наследник"] = { 9, 7 },
	["AWP | Графит"] = { 9, 8 },
	["AK-47 | Поверхностная закалка"] = { 9, 9 },
	["Керамбит | Поверхностная закалка"] = { 9, 10 },
	["XM1014 | Синий сталь"] = { 9, 11 },
	["MP9 | Гипнотический"] = { 9, 12 },
	["Glock-18 | Синий трещины"] = { 9, 13 },
	["Nova | Графит"] = { 9, 14 },
	["M4A1-S | Кровавый тигр"] = { 9, 15 },
	["SSG 08 | Кровавая вода"] = { 9, 16 },
	["MAG-7 | Hard Water"] = { 9, 17 },
	["FAMAS | Macabre"] = { 9, 18 },
	["USP-S | Blueprint"] = { 9, 19 },
	["Dual Berettas | Cobra Strike"] = { 9, 20 },
	["P90 | Death Grip"] = { 9, 21 },
	["AK-47 | Орбитальный путь"] = { 9, 22 },
	["M4A4 | Hellfire"] = { 9, 23 },
	["AWP | Они"] = { 9, 24 },
	["Five-SeveN | Гиперзверь"] = { 9, 25 },
	["Перчатки «Гидра» | Изумруд"] = { 9, 26 },
	["Glock-18 | Неоновый узор"] = { 9, 27 },
	["MP9 | Горячий поток"] = { 9, 28 },
	["P250 | Тёмный курс"] = { 9, 29 },
	["FAMAS | Пламенный шторм"] = { 9, 30 },
	["AK-47 | Лавовый вихрь"] = { 9, 31 },
	["M4A4 | Пылающий ястреб"] = { 9, 32 },
	["AWP | Испепелитель"] = { 9, 33 },
	["USP-S | Магма"] = { 9, 34 },
	["P250 | Галерея"] = { 9, 35 },
	["MP7 | Акварель"] = { 9, 36 },
	["Glock-18 | Эскиз"] = { 10, 1 },
	["MAC-10 | Полотно"] = { 10, 2 },
	["AK-47 | Картина"] = { 10, 3 },
	["M4A1-S | Шедевр"] = { 10, 4 },
	["AWP | Вернисаж"] = { 10, 5 },
	["Desert Eagle | Галерея"] = { 10, 6 },
	["AK-47 | Золотой холст"] = { 10, 7 },
	["SG 553 | Ультрафиолет"] = { 10, 8 },
	["Dual Berettas | Гемоглобин"] = { 10, 9 },
	["M4A4 | Зиккурат"] = { 10, 10 },
	["AK-47 | Огненный змей (Тайное)"] = { 10, 11 },
	["MP7 | Черепа"] = { 10, 12 },
	["AUG | Крылья"] = { 10, 13 },
	["Glock-18 | Татуировка дракона"] = { 10, 14 },
	["AK-47 | Поверхностная закалка (Тайное)"] = { 10, 15 },
}

local function makeNewSkinSprite(itemName)
	local slot = NEW_SKIN_CELLS[itemName]
	if not slot then return nil end
	local asset = NEW_SKIN_SHEETS[slot[1]]
	if not asset or asset == "" or asset == "rbxassetid://0" then return nil end
	local cell = slot[2] - 1
	return {
		_key = "NEWSKIN::" .. tostring(itemName),
		Image = asset,
		ImageRectOffset = Vector2.new((cell % 6) * 170, math.floor(cell / 6) * 170),
		ImageRectSize = Vector2.new(170, 170),
		ScaleType = Enum.ScaleType.Fit,
	}
end

local CaseById = {}
local CaseByName = {}
local SkinBySlotKey = {}
local SkinByExactKey = {}
local SkinByName = {}

local totalCasesCount = #(CasesData.Cases or {})
local skinStartGlobalIndex = totalCasesCount

local skinIdx = 0
for cIdx, caseEntry in ipairs(CasesData.Cases or {}) do
	local caseGlobalIdx = cIdx - 1
	local caseKeys = { caseEntry.Id, caseEntry.Name }
	local cSheet, cIdxInSheet = resolveSheetAndCell(caseGlobalIdx, CASE_SLOT_MAP, caseKeys)
	local caseSprite = makeNewCaseSprite(caseEntry.Id) or makeSpriteFromSlot(
		cSheet,
		cIdxInSheet,
		caseEntry.Name,
		true,
		findEntry(ITEM_OVERRIDES, caseKeys),
		"CASE::" .. tostring(caseEntry.Id or cIdx)
	)

	if caseSprite then
		if caseEntry.Id then
			CaseById[caseEntry.Id] = caseSprite
		end
		if caseEntry.Name then
			CaseByName[caseEntry.Name] = caseSprite
		end
	end

	for slotPos, item in ipairs(caseEntry.Items or {}) do
		local slotIndex = tonumber(item.SlotIndex) or slotPos
		local skinGlobalIdx = skinStartGlobalIndex + skinIdx
		local slotKey = tostring(caseEntry.Id or cIdx) .. "::" .. tostring(slotIndex)
		local exactKey = tostring(caseEntry.Id or "") .. "::" .. tostring(item.Name or "")
		local skinKeys = { slotKey, exactKey, item.Name }
		local sSheet, sIdxInSheet = resolveSheetAndCell(skinGlobalIdx, SKIN_SLOT_MAP, skinKeys)
		local skinSprite = makeNewSkinSprite(item.Name) or makeSpriteFromSlot(
			sSheet,
			sIdxInSheet,
			item.Name,
			false,
			findEntry(ITEM_OVERRIDES, skinKeys),
			"SKIN::" .. slotKey
		)

		if skinSprite then
			SkinBySlotKey[slotKey] = skinSprite
			SkinByExactKey[exactKey] = skinSprite
			if item.Name and not SkinByName[item.Name] then
				SkinByName[item.Name] = skinSprite
			end
		end
		skinIdx += 1
	end
end

local function applyData(imageObj, data)
	if not (imageObj and data) then
		return false
	end
	if imageObj:IsA("ImageLabel") or imageObj:IsA("ImageButton") then
		if data._key and imageObj:GetAttribute("_LastIconKey") == data._key and imageObj.Image == data.Image then
			return true
		end
		imageObj.Image = data.Image
		imageObj.ImageRectOffset = data.ImageRectOffset
		imageObj.ImageRectSize = data.ImageRectSize
		imageObj.ScaleType = data.ScaleType or Enum.ScaleType.Fit
		if data._key then
			imageObj:SetAttribute("_LastIconKey", data._key)
		end
		return true
	end
	return false
end

function IconsAtlas.ApplyCase(imageObj, caseIdOrName)
	return applyData(imageObj, CaseById[caseIdOrName] or CaseByName[caseIdOrName])
end

function IconsAtlas.ApplySkin(imageObj, itemName, optionalCaseId, optionalSlotIndex)
	if applyUltraSkin(imageObj, itemName) then
		return true
	end
	local slotData = (optionalCaseId and optionalSlotIndex)
		and SkinBySlotKey[tostring(optionalCaseId) .. "::" .. tostring(optionalSlotIndex)]
		or nil
	local exactData = optionalCaseId
		and SkinByExactKey[tostring(optionalCaseId) .. "::" .. tostring(itemName)]
		or nil
	return applyData(imageObj, slotData or exactData or SkinByName[itemName])
end

function IconsAtlas.ApplyAny(imageObj, key, optionalCaseId, optionalSlotIndex)
	if not key or key == "" then
		return false
	end
	if applyUltraSkin(imageObj, key) then
		return true
	end
	local slotData = (optionalCaseId and optionalSlotIndex)
		and SkinBySlotKey[tostring(optionalCaseId) .. "::" .. tostring(optionalSlotIndex)]
		or nil
	local exactData = optionalCaseId
		and SkinByExactKey[tostring(optionalCaseId) .. "::" .. tostring(key)]
		or nil
	local data = slotData
		or exactData
		or SkinByName[key]
		or CaseById[key]
		or CaseByName[key]
	return applyData(imageObj, data)
end

return IconsAtlas
