--[[
	ResponsiveUI.lua
	Тип: ModuleScript
	Где лежит: ReplicatedStorage

	ЕДИНЫЙ МОДУЛЬ АДАПТАЦИИ ПОД ЭКРАНЫ И УСТРОЙСТВА.

	Зачем: раньше каждый клиент считал масштаб сам, формула была
	одинаковая и не учитывала:
	  • телефоны (узкий и высокий экран — «портрет»);
	  • планшеты;
	  • широкие мониторы (21:9);
	  • панель навигации Roblox на мобилке (перекрывает верх);
	  • систему «безопасной зоны» на устройствах с вырезом (iPhone).

	Как пользоваться:

		local Responsive = require(game.ReplicatedStorage.ResponsiveUI)

		-- 1) Один раз в начале: повесить масштаб на весь GUI
		Responsive.Attach(screenGui)

		-- 2) Узнать текущий профиль устройства
		local info = Responsive.GetInfo()
		-- info.isPhone, info.isTablet, info.isDesktop,
		-- info.isPortrait, info.scale, info.safeInset

		-- 3) Подписаться на изменения (поворот экрана, ресайз окна)
		Responsive.OnChanged(function(info) ... end)
]]

local GuiService = game:GetService("GuiService")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")

local Responsive = {}

-- База, под которую нарисованы все окна проекта
local BASE_W, BASE_H = 1280, 720

local listeners = {}
local cachedInfo = nil
local watchedGui = nil
local guiScale = nil
local connection = nil

local function viewport()
	local cam = workspace.CurrentCamera
	if cam then
		local vp = cam.ViewportSize
		if vp.X > 0 and vp.Y > 0 then
			return vp
		end
	end
	return Vector2.new(BASE_W, BASE_H)
end

--[[ Главная функция: считает масштаб и профиль устройства.

	Логика отличается от прежней (min(vp.X/1280, vp.Y/720)) в двух местах:

	1. На телефоне в портретной ориентации min() давал очень мелкий
	   масштаб — всё окно сжималось в нечитаемую полоску. Теперь для
	   портрета считаем по ШИРИНЕ, а высоту ограничиваем отдельно.

	2. На широких мониторах (21:9) высота 1080 давала scale > 1, и окна
	   становились огромными. Верхний предел теперь 1.0, а не 1.08.
]]
function Responsive.GetInfo()
	local vp = viewport()
	local w, h = vp.X, vp.Y

	local isPortrait = h > w
	local isTouch = UserInputService.TouchEnabled and not UserInputService.MouseEnabled
	local isPhone = isTouch and math.min(w, h) < 700
	local isTablet = isTouch and not isPhone
	local isDesktop = not isTouch

	local safeInset = GuiService:GetGuiInset()

	-- ── Расчёт масштаба ──────────────────────────────────────────────
	local scale
	if isPhone and isPortrait then
		-- Портрет: считаем по ширине, иначе всё сплющится
		scale = w / BASE_W
		scale = math.clamp(scale, 0.52, 0.94)
	elseif isPhone then
		-- Телефон в ландшафте: по высоте, ширина важнее
		scale = math.min(w / BASE_W, h / BASE_H)
		scale = math.clamp(scale, 0.46, 0.86)
	elseif isTablet then
		scale = math.min(w / BASE_W, h / BASE_H)
		scale = math.clamp(scale, 0.72, 1.0)
	else
		-- Десктоп: не даём окнам раздуваться на 4K и 21:9
		scale = math.min(w / BASE_W, h / BASE_H)
		scale = math.clamp(scale, 0.6, 1.0)
	end

	-- На телефоне верхняя панель Roblox (кнопка меню, чат) перекрывает
	-- интерфейс. Возвращаем запас, который надо отступить сверху.
	local topBar = (isTouch and safeInset.Y > 0) and safeInset.Y or 0

	cachedInfo = {
		width = w,
		height = h,
		scale = scale,
		isPortrait = isPortrait,
		isPhone = isPhone,
		isTablet = isTablet,
		isDesktop = isDesktop,
		isTouch = UserInputService.TouchEnabled,
		safeInset = safeInset,
		topBar = topBar,
		aspect = w / math.max(1, h),
	}
	return cachedInfo
end

--[[ Вешает UIScale на ScreenGui и обновляет его при ресайзе/повороте. ]]
function Responsive.Attach(screenGui)
	if not screenGui then return nil end
	watchedGui = screenGui

	local existing = screenGui:FindFirstChild("ResponsiveUIScale")
	if existing then
		guiScale = existing
	else
		guiScale = Instance.new("UIScale")
		guiScale.Name = "ResponsiveUIScale"
		guiScale.Parent = screenGui
	end

	local function apply()
		local info = Responsive.GetInfo()
		guiScale.Scale = info.scale
		for _, fn in ipairs(listeners) do
			task.spawn(fn, info)
		end
	end

	apply()

	--[[ БАГ: здесь стояло disconnect(connection), но такой функции
		в модуле НЕТ → при повторном Attach модуль падал с
		"attempt to call a nil value". Теперь рвём связь правильно:
		у RBXScriptConnection есть метод :Disconnect(). ]]
	if connection then
		pcall(function() connection:Disconnect() end)
		connection = nil
	end
	connection = RunService.Heartbeat:Connect((function()
		local lastW, lastH = 0, 0
		return function()
			local vp = viewport()
			if vp.X ~= lastW or vp.Y ~= lastH then
				lastW, lastH = vp.X, vp.Y
				apply()
			end
		end
	end)())

	return guiScale
end

--[[ Подписка на изменения. Можно звать до Attach — тогда вызовы
	накопятся и сработают после первого обновления. ]]
function Responsive.OnChanged(fn)
	table.insert(listeners, fn)
	local info = cachedInfo or Responsive.GetInfo()
	task.spawn(fn, info)
end

--[[ Удобные хелперы для размеров с учётом масштаба.

	Проблема, которую решает:
	  UIScale растягивает ВСЁ, включая offset-размеры. В итоге окно,
	  рассчитанное на 1280x720, на телефоне занимает больше физических
	  пикселей, чем есть. Эти функции дают размер, который в экран влезет.

	Responsive.ClampSize(UDim2, maxScale) — уменьшает offset-часть, если
	окно вылезает за экран.
]]
function Responsive.ClampSize(size, padding)
	padding = padding or 24
	local info = cachedInfo or Responsive.GetInfo()
	local vp = Vector2.new(info.width, info.height)
	-- переводим scale-часть в пиксели и ограничиваем
	local x = size.X.Scale * vp.X + size.X.Offset
	local y = size.Y.Scale * vp.Y + size.Y.Offset
	local maxX = vp.X - padding * 2
	local maxY = vp.Y - padding * 2
	x = math.min(x, maxX)
	y = math.min(y, maxY)
	return UDim2.fromOffset(math.floor(x), math.floor(y))
end

--[[ Безопасная позиция: не заезжает под верхнюю панель телефона. ]]
--[[ ВЕРХНЕЕ БЕЗОПАСНОЕ СМЕЩЕНИЕ.

	БЫЛ БАГ: на ПК topBar был 0 (считался только для тача), поэтому
	SafeTop(12) возвращал 12px — кнопка вставала почти вплотную к верху
	и уходила ПОД панель Roblox (скриншот пользователя).

	Теперь ВСЕГДА берём реальную высоту панели и добавляем зазор.
]]
function Responsive.SafeTop(extra)
	local insets = Responsive.Insets()
	return insets.top + (extra or 0)
end

--[[ ═══════════════════════════════════════════════════════════════════
	БЕЗОПАСНЫЕ ЗОНЫ (вырез камеры, панель Roblox)

	Проблема: почти все ScreenGui в проекте имеют IgnoreGuiInset = true.
	Значит интерфейс начинается с физического (0,0) экрана — под панелью
	Roblox сверху и под «челкой» на iPhone.

	Решение: ScreenGui.ScreenInsets = DeviceSafeInsets — содержимое отступает
	от выреза камеры и home-индикатора. Панель Roblox сверху этим режимом
	НЕ покрывается, её учитывает Responsive.SafeTop().

	Важно: если на ScreenGui висит свой UIScale, ScreenInsets всё равно
	работает — он применяется до масштабирования.
──────────────────────────────────────────────────────────────────── ]]
function Responsive.ApplySafeArea(screenGui)
	if not screenGui or not screenGui:IsA("ScreenGui") then return false end

	--[[ РЕЖИМ ОТСТУПОВ: DeviceSafeInsets.

		Что он делает: держит интерфейс вне выреза камеры, скруглённых углов
		и полоски home-индикатора на телефонах. Панель Roblox сверху он
		НЕ учитывает — её высоту мы прибавляем сами через SafeTop().

		В прошлой версии здесь стояло None — это снимало и защиту выреза:
		на iPhone в ландшафте HUD и кнопки слева уходили бы под «чёлку».
		На ПК None и DeviceSafeInsets одинаковы, поэтому в студии разницы
		не видно. Вернул DeviceSafeInsets.
	]]
	local ok = pcall(function()
		screenGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	end)
	if not ok then
		-- очень старый клиент без ScreenInsets: ведём себя как раньше
		pcall(function() screenGui.IgnoreGuiInset = true end)
	end

	-- FullscreenExtension: рисуем на весь экран, не обрезаясь
	pcall(function()
		screenGui.SafeAreaCompatibility = Enum.SafeAreaCompatibility.FullscreenExtension
	end)

	return true
end

--[[ РАЗМЕР БЕЗОПАСНЫХ ОТСТУПОВ В ПИКСЕЛЯХ.

	top    — панель Roblox сверху (меню, чат, микрофон). На десктопе 36,
	         на телефоне до 58. Именно её не учли, из-за чего кнопка
	         «КОНТРАКТЫ И ДЕНЬ» уходила под панель.
	bottom — полоска жестов / home-индикатор (на телефонах)
]]
function Responsive.Insets()
	local top, bottom = 0, 0

	-- GetGuiInset — высота панели Roblox (58 у новой панели, 36 у старой).
	-- (Ветку с GuiService.TopbarInset убрал: там стояла проверка
	--  type(v) == "Vector2", а это Rect и type() даёт "userdata" —
	--  ветка никогда не срабатывала.)
	pcall(function()
		local v = GuiService:GetGuiInset()
		if v and v.Y then top = v.Y end
	end)

	-- Если клиент ещё не успел отдать высоту панели (самый первый кадр),
	-- берём высоту современной панели — лучше лишний отступ, чем наезд.
	if top <= 0 then top = 58 end

	-- На тач-устройствах верхняя панель может быть выше — берём запас
	pcall(function()
		if UserInputService.TouchEnabled then
			top = math.max(top, 44)
		end
	end)

	return { top = top, bottom = bottom }
end

--[[ Универсальная установка: масштаб + безопасная зона одним вызовом. ]]
function Responsive.Setup(screenGui)
	Responsive.ApplySafeArea(screenGui)
	return Responsive.Attach(screenGui)
end

return Responsive
