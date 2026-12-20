--[[
	MobileUIAdapter.luau (ReplicatedStorage > ModuleScript)
	Тип: клиентский модуль компактной адаптации ТОЛЬКО под телефоны и планшеты.

	ЖЁСТКОЕ ПРАВИЛО: на ПК (профиль "Desktop") ВСЁ обратимо до исходного
	состояния: размеры, позиции и свойства GUI возвращаются к сохранённым
	оригиналам, служебные UIScale/Constraint уничтожаются. ПК-вёрстка
	остаётся на 100% нетронутой. Работает только при profile ~= "Desktop".

	Профиль: UserInputService.TouchEnabled + Camera.ViewportSize.
	  Desktop — TouchEnabled == false (мышь/клавиатура);
	  Phone   — touch и короткая сторона экрана < 600 px;
	  Tablet  — touch и короткая сторона >= 600 px (iPad и подобные).

	Реакция на смену экрана: ОДНО соединение на GetPropertyChangedSignal
	("ViewportSize") камеры + дебаунс 0.15с. Без Heartbeat-спама, без утечек:
	мёртвые записи реестра чистятся при каждом переприменении.
	Базовые значения хранятся в реестре и атрибутах (_Mob*) — повторные
	вызовы и переключения Desktop <-> Phone не накапливают ошибок.

	Использование:
	  Mobile.ApplySafeInsets(screenGui)        -- safe area (чёлка, Dynamic Island)
	  Mobile.FitWindow(frame, 0.96)            -- окно вписывается в экран (только меньше)
	  Mobile.CompactScale(frame, 0.85, 0.95)   -- HUD: фикс. компактный масштаб Phone/Tablet
	  Mobile.Lift(frame, 110, 48)              -- отступ от нижнего края (зона джойстика)
	  Mobile.TouchTarget(button, 44)           -- минимальный хитбокс под палец
	  Mobile.GridColumns(grid, 2, 3)           -- колонок сетки на Phone/Tablet
	  Mobile.FitText(label, 26)                -- TextScaled + потолок (один элемент)
	  Mobile.FitTexts(rootGui)                 -- свип текстов по всему окну
	  Mobile.LockScrollY(frame, 6, 5)          -- вертикальный скролл + широкая полоса
	  Mobile.Debounced(fn, 0.4)                -- антидабл-тап (только на мобильных!)
]]

local UserInputService = game:GetService("UserInputService")

local Mobile = {}

local function viewport()
	local cam = workspace.CurrentCamera
	if cam then
		local vp = cam.ViewportSize
		if vp.X > 0 and vp.Y > 0 then
			return vp
		end
	end
	return Vector2.new(1280, 720)
end

function Mobile.GetProfile()
	if not UserInputService.TouchEnabled then
		return "Desktop"
	end
	local vp = viewport()
	if math.min(vp.X, vp.Y) < 600 then
		return "Phone"
	end
	return "Tablet"
end

function Mobile.IsMobile()
	return Mobile.GetProfile() ~= "Desktop"
end

-- Суммарный масштаб всех UIScale-предков (ResponsiveUI, свои UIScale окон):
-- считаем локальный масштаб так, чтобы НЕ двоить уже применённый глобальный.
local function ancestorScale(inst)
	local scale = 1
	local node = inst and inst.Parent
	while node do
		if node:IsA("UIScale") then
			scale *= math.max(node.Scale, 0.001)
		end
		node = node.Parent
	end
	return scale
end

-- ══════════ Реестры (инстанс -> сохранённые оригиналы + параметры) ══════════
local fits = {}       -- FitWindow:     {inst, scaleObj, margin, maxScale, designW, designH}
local compacts = {}   -- CompactScale:  {inst, scaleObj, phone, tablet}
local grids = {}      -- GridColumns:   {inst, phoneCols, tabletCols, origMaxCells, origCellSize}
local texts = {}      -- FitText(s):    {inst, origScaled, maxSize, ourConstraint}
local targets = {}    -- TouchTarget:   {inst, origSize, minPx}
local locks = {}      -- LockScrollY:   {inst, origDir, origBar, phoneBar, tabletBar}
local lifts = {}      -- Lift:          {inst, origPos, phonePx, tabletPx}
local insetGuis = {}  -- ApplySafeInsets: {inst}

local function findEntry(list, inst)
	for _, e in ipairs(list) do
		if e.inst == inst then
			return e
		end
	end
	return nil
end

local function measureDesign(entry)
	local size = entry.inst.Size
	local w, h = size.X.Offset, size.Y.Offset
	if w < 1 or h < 1 then
		local anc = math.max(ancestorScale(entry.inst), 0.001)
		if w < 1 then w = math.floor(entry.inst.AbsoluteSize.X / anc) end
		if h < 1 then h = math.floor(entry.inst.AbsoluteSize.Y / anc) end
	end
	entry.designW, entry.designH = w, h
end

local function getOurScale(entry, name)
	if entry.scaleObj and entry.scaleObj.Parent == entry.inst then
		return entry.scaleObj
	end
	local found = entry.inst:FindFirstChild(name)
	if found and found:IsA("UIScale") then
		entry.scaleObj = found
		return found
	end
	local scaleObj = Instance.new("UIScale")
	scaleObj.Name = name
	scaleObj.Parent = entry.inst
	entry.scaleObj = scaleObj
	return scaleObj
end

local function dropOurScale(entry)
	if entry.scaleObj and entry.scaleObj.Parent == entry.inst then
		entry.scaleObj:Destroy()
	end
	entry.scaleObj = nil
end

local function hasForeignScale(inst)
	for _, child in ipairs(inst:GetChildren()) do
		if child:IsA("UIScale") then
			return true
		end
	end
	return false
end

-- ══════════ Применение по профилю (Desktop = полный откат) ══════════
local function applyFit(entry)
	if not entry.inst.Parent then return end
	if not Mobile.IsMobile() then
		dropOurScale(entry)
		return
	end
	if entry.designW < 1 or entry.designH < 1 then
		measureDesign(entry)
	end
	if entry.designW < 1 or entry.designH < 1 then return end
	local vp = viewport()
	local anc = math.max(ancestorScale(entry.inst), 0.001)
	local availW = vp.X / anc
	local availH = vp.Y / anc
	local margin = entry.margin or 0.96
	local maxScale = entry.maxScale or 1
	local sc = math.min(availW * margin / entry.designW, availH * margin / entry.designH, maxScale)
	getOurScale(entry, "MobileUIScale").Scale = math.clamp(sc, 0.25, maxScale)
end

local function applyCompact(entry)
	if not entry.inst.Parent then return end
	if not Mobile.IsMobile() then
		dropOurScale(entry)
		return
	end
	local factor = (Mobile.GetProfile() == "Phone") and entry.phone or entry.tablet
	local anc = math.max(ancestorScale(entry.inst), 0.001)
	-- Локальный масштаб такой, чтобы ИТОГОВЫЙ визуальный был = factor
	getOurScale(entry, "MobileCompactScale").Scale = math.clamp(factor / anc, 0.25, 1.5)
end

local function applyGrid(entry)
	local grid = entry.inst
	if not grid.Parent then return end
	local profile = Mobile.GetProfile()
	local cols = nil
	if profile == "Phone" then
		cols = entry.phoneCols
	elseif profile == "Tablet" then
		cols = entry.tabletCols
	end
	if grid.FillDirection == Enum.FillDirection.Horizontal then
		grid.FillDirectionMaxCells = cols or entry.origMaxCells
	else
		if not cols then
			grid.CellSize = entry.origCellSize
			return
		end
		local container = grid.Parent
		local localW = container.AbsoluteSize.X / math.max(ancestorScale(container), 0.001)
		if localW < 10 then return end
		local padX = grid.CellPadding.X.Offset
		local cellW = math.floor((localW - padX * (cols - 1)) / cols)
		if cellW < 10 then return end
		local cellH = entry.origCellSize.Y.Offset
		if cellH < 1 then
			cellH = math.floor(cellW * 0.75)
		end
		grid.CellSize = UDim2.fromOffset(cellW, cellH)
	end
end

local function applyText(entry)
	local label = entry.inst
	if not label.Parent then return end
	if not Mobile.IsMobile() then
		label.TextScaled = entry.origScaled
		if entry.ourConstraint == true then
			local c = label:FindFirstChild("MobileTextConstraint")
			if c then c:Destroy() end
			entry.ourConstraint = false
		end
		return
	end
	label.TextScaled = true
	local constraint = label:FindFirstChild("MobileTextConstraint")
	if not constraint then
		constraint = Instance.new("UITextSizeConstraint")
		constraint.Name = "MobileTextConstraint"
		constraint.Parent = label
		entry.ourConstraint = true
	end
	constraint.MaxTextSize = entry.maxSize
	constraint.MinTextSize = 8
end

local function applyTarget(entry)
	local button = entry.inst
	if not button.Parent then return end
	if not Mobile.IsMobile() then
		button.Size = entry.origSize
		return
	end
	if button.AbsoluteSize.X >= entry.minPx and button.AbsoluteSize.Y >= entry.minPx then
		return
	end
	local anc = math.max(ancestorScale(button), 0.001)
	local need = math.ceil(entry.minPx / anc)
	local cap = 64 -- не растягивать дизайн больше чем на +64px по оси
	local size = entry.origSize
	local newX, newY = size.X.Offset, size.Y.Offset
	-- Растим только оси с настоящим offset-размером (>0): scale-оси не трогаем,
	-- иначе кнопка вылезет за свою ячейку/строку.
	if newX > 0 and newX < need then newX = math.min(need, newX + cap) end
	if newY > 0 and newY < need then newY = math.min(need, newY + cap) end
	if newX ~= size.X.Offset or newY ~= size.Y.Offset then
		button.Size = UDim2.new(size.X.Scale, newX, size.Y.Scale, newY)
	end
end

local function applyLock(entry)
	local frame = entry.inst
	if not frame.Parent then return end
	if not Mobile.IsMobile() then
		frame.ScrollingDirection = entry.origDir
		frame.ScrollBarThickness = entry.origBar
		return
	end
	frame.ScrollingDirection = Enum.ScrollingDirection.Y
	local bar = (Mobile.GetProfile() == "Phone") and entry.phoneBar or entry.tabletBar
	frame.ScrollBarThickness = math.max(entry.origBar, bar)
end

local function applyLift(entry)
	local frame = entry.inst
	if not frame.Parent then return end
	local orig = entry.origPos
	if not Mobile.IsMobile() then
		frame.Position = orig
		return
	end
	local px = (Mobile.GetProfile() == "Phone") and entry.phonePx or entry.tabletPx
	if px == 0 then
		frame.Position = orig
		return
	end
	-- У нижнего края (ScaleY=1) уезжаем ВВЕРХ на px; у верхнего — вниз.
	local offY = orig.Y.Offset
	if orig.Y.Scale > 0.5 then
		offY -= px
	else
		offY += px
	end
	frame.Position = UDim2.new(orig.X.Scale, orig.X.Offset, orig.Y.Scale, offY)
end

local function applyInsets(entry)
	local gui = entry.inst
	if not gui.Parent then return end
	if Mobile.IsMobile() then
		pcall(function()
			gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
		end)
		pcall(function()
			gui.SafeAreaCompatibility = Enum.SafeAreaCompatibility.FullscreenExtension
		end)
	else
		pcall(function()
			gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
		end)
	end
end

local APPLIERS = {
	{ list = fits, apply = applyFit },
	{ list = compacts, apply = applyCompact },
	{ list = grids, apply = applyGrid },
	{ list = texts, apply = applyText },
	{ list = targets, apply = applyTarget },
	{ list = locks, apply = applyLock },
	{ list = lifts, apply = applyLift },
	{ list = insetGuis, apply = applyInsets },
}

local function isAlive(inst)
	local ok, res = pcall(function()
		return inst:IsDescendantOf(game)
	end)
	return ok and res == true
end

local function reapplyAll()
	for _, group in ipairs(APPLIERS) do
		local list = group.list
		for i = #list, 1, -1 do
			local entry = list[i]
			if not entry.inst or not isAlive(entry.inst) then
				table.remove(list, i)
			else
				local ok, err = pcall(group.apply, entry)
				if not ok then
					warn("[MobileUIAdapter] apply failed:", err)
				end
			end
		end
	end
end

-- ══════════ Единственный watcher: ViewportSize + дебаунс 0.15с ══════════
local watchStarted = false
local watchedCam = nil
local reapplyToken = 0

local function ensureWatch()
	local cam = workspace.CurrentCamera
	if not cam or cam == watchedCam then return end
	watchedCam = cam
	watchStarted = true
	cam:GetPropertyChangedSignal("ViewportSize"):Connect(function()
		reapplyToken += 1
		local my = reapplyToken
		task.delay(0.15, function()
			if my == reapplyToken then
				reapplyAll()
			end
		end)
	end)
end

local function register(list, inst)
	local entry = findEntry(list, inst)
	if not entry then
		entry = { inst = inst }
		table.insert(list, entry)
	end
	ensureWatch()
	return entry
end

-- ══════════ Публичный API: регистрируем всегда, применяем по профилю ══════════

-- Safe Area на ScreenGui: содержимое отступает от выреза/Dynamic Island/
-- home-индикатора. На Desktop — откат к CoreUISafeInsets (состояние по умолчанию).
function Mobile.ApplySafeInsets(screenGui)
	if not screenGui or not screenGui:IsA("ScreenGui") then return false end
	local entry = register(insetGuis, screenGui)
	applyInsets(entry)
	return true
end

-- Вписать окно в экран: UIScale ТОЛЬКО в меньшую сторону (<= maxScale),
-- с учётом масштабов предков. Окно с собственным UIScale не трогаем.
-- На Desktop наш UIScale уничтожается (окно как было).
function Mobile.FitWindow(frame, margin, maxScale)
	if not frame then return nil end
	local entry = findEntry(fits, frame)
	if not entry then
		if hasForeignScale(frame) then
			return nil
		end
		entry = register(fits, frame)
		entry.margin = margin or 0.96
		entry.maxScale = maxScale or 1
		entry.designW, entry.designH = 0, 0
		measureDesign(entry)
	else
		if margin then entry.margin = margin end
		if maxScale then entry.maxScale = maxScale end
	end
	applyFit(entry)
	-- Окно могло ещё не получить AbsoluteSize: добиваем расчёт, когда раскладка усядется
	task.delay(0.1, function() applyFit(entry) end)
	task.delay(0.5, function() applyFit(entry) end)
	return entry.scaleObj
end

-- Компактный HUD: фиксированный ИТОГОВЫЙ масштаб (Phone/Tablet по отдельности),
-- компенсирует масштабы предков. На Desktop — откат (UIScale удаляется).
function Mobile.CompactScale(frame, phoneScale, tabletScale)
	if not frame then return nil end
	local entry = register(compacts, frame)
	entry.phone = math.clamp(tonumber(phoneScale) or 0.85, 0.4, 1)
	entry.tablet = math.clamp(tonumber(tabletScale) or 0.95, 0.4, 1)
	applyCompact(entry)
	return entry.scaleObj
end

-- Отступ от края экрана (джойстик слева внизу / кнопка прыжка справа внизу).
-- Оригинал Position сохраняется; на Desktop восстанавливается пиксель-в-пиксель.
function Mobile.Lift(frame, phonePx, tabletPx)
	if not frame then return false end
	local entry = register(lifts, frame)
	if not entry.origPos then
		entry.origPos = frame.Position
	end
	entry.phonePx = math.floor(tonumber(phonePx) or 0)
	entry.tabletPx = math.floor(tonumber(tabletPx) or 0)
	applyLift(entry)
	return true
end

-- Хитбокс под палец: доводит кнопку минимум до minPx в экранных пикселях.
-- Растит только offset-оси (scale-оси не трогает), с капом +64 design px.
function Mobile.TouchTarget(button, minPx)
	if not button then return false end
	local entry = register(targets, button)
	if not entry.origSize then
		entry.origSize = button.Size
	end
	entry.minPx = math.clamp(math.floor(tonumber(minPx) or 44), 32, 64)
	applyTarget(entry)
	return true
end

-- Колонки сетки на мобильных: Phone -> phoneCols, Tablet -> tabletCols.
function Mobile.GridColumns(grid, phoneCols, tabletCols)
	if not grid or not grid.Parent then return false end
	local entry = register(grids, grid)
	if not entry.origMaxCells then
		entry.origMaxCells = grid.FillDirectionMaxCells
		entry.origCellSize = grid.CellSize
	end
	entry.phoneCols = math.clamp(math.floor(tonumber(phoneCols) or 2), 1, 6)
	entry.tabletCols = math.clamp(math.floor(tonumber(tabletCols) or 3), 1, 8)
	applyGrid(entry)
	-- Контейнер мог ещё не получить AbsoluteSize: добиваем расчёт,
	-- когда раскладка усядется (профиль при этом не меняется).
	task.delay(0.1, function() applyGrid(entry) end)
	task.delay(0.5, function() applyGrid(entry) end)
	return true
end

-- Текст только вниз: TextScaled с потолком maxTextSize.
-- Оригинальный TextScaled сохраняется и восстанавливается на Desktop.
function Mobile.FitText(label, maxTextSize)
	if not label then return false end
	local entry = register(texts, label)
	if entry.origScaled == nil then
		entry.origScaled = label.TextScaled
	end
	local floor = label.TextSize or 20
	entry.maxSize = math.clamp(math.floor(tonumber(maxTextSize) or floor), 8, 64)
	applyText(entry)
	return true
end

-- Свип текстов по окну: потолок = текущий TextSize каждого элемента.
-- Длинные RU/UK/EN строки ужатся, а не вылезут. На Desktop всё откатывается.
function Mobile.FitTexts(root)
	if not root then return 0 end
	local count = 0
	for _, desc in ipairs(root:GetDescendants()) do
		if desc:IsA("TextLabel") or desc:IsA("TextButton") then
			if Mobile.FitText(desc) then
				count += 1
			end
		end
	end
	return count
end

-- Честный вертикальный скролл пальцем: ScrollingDirection = Y и широкая
-- полоса прокрутки на мобильных. CanvasSize/AutomaticCanvasSize владельца
-- НЕ трогаем. На Desktop оба свойства восстанавливаются.
function Mobile.LockScrollY(frame, phoneBar, tabletBar)
	if not frame or not frame:IsA("ScrollingFrame") then return false end
	local entry = register(locks, frame)
	if not entry.origDir then
		entry.origDir = frame.ScrollingDirection
		entry.origBar = frame.ScrollBarThickness
	end
	entry.phoneBar = math.clamp(math.floor(tonumber(phoneBar) or 6), 3, 12)
	entry.tabletBar = math.clamp(math.floor(tonumber(tabletBar) or 5), 3, 12)
	applyLock(entry)
	return true
end

-- Антидабл-тап: на мобильных второй вызов раньше чем через sec игнорируется.
-- На Desktop — прозрачная обёртка (поведение ПК не меняется вообще).
function Mobile.Debounced(fn, sec)
	local window = tonumber(sec) or 0.35
	local last = -math.huge
	return function(...)
		if not Mobile.IsMobile() then
			return fn(...)
		end
		local now = os.clock()
		if now - last < window then
			return nil
		end
		last = now
		return fn(...)
	end
end

ensureWatch()

return Mobile