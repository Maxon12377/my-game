--[[
	UIThemeApplier.lua  — версия 3
	Тип: LocalScript
	Где лежит: StarterPlayer > StarterPlayerScripts

	Наводит единый премиальный стиль на окна игры через модуль ReplicatedStorage.UITheme.
	Каждому разделу — своя тема (цвет шапки и акцента), основа у всех тёмная.

	  Кейсы      → янтарно-оранжевый
	  Магазин    → фиолетово-неоновый
	  Инвентарь  → изумрудно-мятный
	  Аукцион    → золотисто-бирюзовый
	  Обмен      → сине-золотой
	  Зоны       → оранжево-коралловый
	  Профиль    → бронза-золото
	  Копилка    → розовое золото
	  Апгрейдер  → сталь-голубой
	  Контракты  → неоновая магента

	Безопасность:
	  • ничего не переименовываем и не удаляем;
	  • Size/Position/CanvasPosition скроллов, UIListLayout/UIGridLayout,
		RemoteEvent и обработчики кнопок не затрагиваются;
	  • шапка-лента появляется только в свободной полосе сверху, высота
		считается в локальных пикселях (с учётом UIScale/ResponsiveUI);
	  • ZIndex поднимается только у заголовка и крестика.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local UITheme
do
	local module = ReplicatedStorage:WaitForChild("UITheme", 20)
	if module and module:IsA("ModuleScript") then
		local ok, result = pcall(require, module)
		if ok and type(result) == "table" then
			UITheme = result
		else
			warn("[UIThemeApplier] UITheme не загрузился: " .. tostring(result))
			return
		end
	else
		warn("[UIThemeApplier] В ReplicatedStorage нет ModuleScript «UITheme» — единый стиль пропущен.")
		return
	end
end

-- ── ЦЕЛИ: ScreenGui → список окон + тема раздела ───────────────────────────
local TARGETS = {
	{ Gui = "CaseAuctionGui",     Theme = "Auction",  Frames = { "AuctionWindow", "AuctionItemDetails", "CreateListing" } },
	{ Gui = "UpgradeShopGui",     Theme = "Shop",     Frames = { "UpgradeWindow" } },
	{ Gui = "TradeGui",           Theme = "Trade",    Frames = { "TradeWindow", "TradePlayerPicker", "TradeInvitePopup" } },
	{ Gui = "PlayerProfileGui",   Theme = "Profile",  Frames = { "ProfilePanel", "SkinDetailPanel" } },
	{ Gui = "PiggyBankGui",       Theme = "Piggy",    Frames = { "MainPanel" } },
	{ Gui = "LiveEngagementGui",  Theme = "Events",   Frames = { "ContractsModal" } },
	{ Gui = "ZoneNotifications",  Theme = "Zones",    Frames = { "ZoneTeleportPanel" } },
	{ Gui = "UpgraderFactoryGui", Theme = "Upgrader", Frames = {} },
}

-- Окна, которые ищем по имени в ЛЮБОМ ScreenGui (каталог/инвентарь кейсов
-- строит CaseClient, имя его ScreenGui заранее неизвестно).
local GLOBAL_TARGETS = {
	{ Name = "InventoryModal", Theme = "Inventory" },
}

local MAX_TRIES = 12
local RETRY_DELAY = 0.15

local watched = {}

local function isReady(window)
	local size = window.AbsoluteSize
	return size.X >= 80 and size.Y >= 60
end

local function styleWindow(window, themeName, tries)
	tries = tries or 0
	if not window or not window.Parent then
		return
	end
	if window:GetAttribute("UIThemeStyled") then
		return
	end
	if not window.Visible then
		return -- скрытое окно ещё не разложено, оформим при открытии
	end

	if not isReady(window) then
		if tries < MAX_TRIES then
			task.delay(RETRY_DELAY, function()
				styleWindow(window, themeName, tries + 1)
			end)
		end
		return
	end

	local ok, err = pcall(UITheme.StyleWindowTree, window, { theme = themeName })
	if not ok then
		warn("[UIThemeApplier] не удалось оформить " .. window:GetFullName() .. ": " .. tostring(err))
	end
end

local function watchWindow(window, themeName)
	if not window or not window:IsA("Frame") then
		return
	end
	local key = window
	if watched[key] then
		return
	end
	watched[key] = themeName

	styleWindow(window, themeName)

	window:GetPropertyChangedSignal("Visible"):Connect(function()
		if window.Visible then
			styleWindow(window, themeName)
		end
	end)

	window.Destroying:Connect(function()
		watched[key] = nil
	end)
end

local function findMainPanel(gui)
	local best, bestArea = nil, 0
	for _, desc in ipairs(gui:GetDescendants()) do
		if desc:IsA("Frame") and desc.Visible and desc:FindFirstChildOfClass("UICorner") then
			local size = desc.AbsoluteSize
			local area = size.X * size.Y
			if area > bestArea and size.X >= 260 and size.Y >= 200 then
				best, bestArea = desc, area
			end
		end
	end
	return best
end

local function applyTarget(target)
	local gui = playerGui:FindFirstChild(target.Gui)
	if not gui then
		return
	end

	local found = false
	if #target.Frames > 0 then
		for _, frameName in ipairs(target.Frames) do
			local window = gui:FindFirstChild(frameName, true)
			if window and window:IsA("Frame") then
				found = true
				watchWindow(window, target.Theme)
			end
		end
	end

	if not found then
		local panel = findMainPanel(gui)
		if panel then
			watchWindow(panel, target.Theme)
		end
	end
end

local function applyGlobalTargets()
	for _, target in ipairs(GLOBAL_TARGETS) do
		local window = playerGui:FindFirstChild(target.Name, true)
		if window and window:IsA("Frame") then
			watchWindow(window, target.Theme)
		end
	end
end

local function applyAll()
	for _, target in ipairs(TARGETS) do
		applyTarget(target)
	end
	applyGlobalTargets()
end

-- ── СТАРТ ──────────────────────────────────────────────────────────────────
task.defer(applyAll)

task.spawn(function()
	for _ = 1, 20 do
		task.wait(0.5)
		applyAll()
	end
end)

local function scheduleRescan()
	if playerGui:GetAttribute("UIThemeRescanQueued") then
		return
	end
	playerGui:SetAttribute("UIThemeRescanQueued", true)
	task.delay(0.35, function()
		playerGui:SetAttribute("UIThemeRescanQueued", false)
		applyAll()
	end)
end

playerGui.DescendantAdded:Connect(function(desc)
	if desc:IsA("ScreenGui") or desc:IsA("Frame") then
		if string.sub(desc.Name, 1, 8) ~= "UITheme" then
			scheduleRescan()
		end
	end
end)
