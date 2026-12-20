print("Hello world!")
--[[
	ZoneClient.lua  («ZoneClient»)
	Тип: LocalScript
	Где лежит: StarterPlayer > StarterPlayerScripts
	Назначение: клиент зон — окно «КУПИТЬ ЗОНУ» при подходе к вратам, анимация открытия врат
	(барьер + посты + BillboardGui становятся прозрачными), окно «ПЕРЕРОДИТЬСЯ» на плите,
	живые сообщения через ZoneMessage, цена с учётом ребёрнов (+X% текстом).
	Реплики: ZoneMessage (RE, от сервера), ZonePurchaseRequest (RE: zoneIndex), RebirthRequest (RE).
	Работает по атрибутам UnlockedZone / Rebirths и по именам объектов, созданных ZoneServer:
	Workspace.ZoneGates.Gate_N > EnergyBarrier (PrimaryPart, атрибуты ZoneName/ZonePrice), Workspace.RebirthPad.
	Константы совпадают с ZoneServer: зоны -2…-599, цены 0/10k/30k/100k/250k/600k/1M, REBIRTH x1.15,
	плита (-630, 300.65, 4). Вход в радиус покупки — 6.5, показа rebirth — 13.5 / выход 16.5.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
-- Адаптер мобильных профилей (Phone/Tablet). На ПК — откат к оригиналам.
local MobileUI
do
	local mod = ReplicatedStorage:FindFirstChild("MobileUIAdapter")
	if mod and mod:IsA("ModuleScript") then
		local ok, res = pcall(require, mod)
		if ok and typeof(res) == "table" then MobileUI = res end
	end
end
if not MobileUI then
	MobileUI = { ApplySafeInsets = function() return false end, FitWindow = function() return nil end, CompactScale = function() return nil end, Lift = function() return false end, TouchTarget = function() return false end, GridColumns = function() return false end, FitText = function() return false end, FitTexts = function() return 0 end, LockScrollY = function() return false end, Debounced = function(fn) return fn end, IsMobile = function() return false end, GetProfile = function() return "Desktop" end }
end


-- Единый модуль адаптации (масштаб, безопасные зоны, поворот экрана)
-- Модуль адаптации. Если его ещё не залили в ReplicatedStorage —
-- игра не должна падать: подставляем пустую заглушку.
local ResponsiveUI
do
	local mod = ReplicatedStorage:FindFirstChild("ResponsiveUI")
	if mod and mod:IsA("ModuleScript") then
		local ok, result = pcall(require, mod)
		ResponsiveUI = ok and result or nil
	end
	if not ResponsiveUI then
		ResponsiveUI = {
			Setup = function() end,
			Attach = function() end,
			ApplySafeArea = function() end,
			GetInfo = function() return {scale = 1} end,
			SafeTop = function(extra) return 44 + (extra or 0) end,
			OnChanged = function() end,
		}
	end
end

local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local player = Players.LocalPlayer
local ZoneMessage = ReplicatedStorage:WaitForChild("ZoneMessage")
local ZonePurchaseRequest = ReplicatedStorage:WaitForChild("ZonePurchaseRequest")
local RebirthRequest = ReplicatedStorage:WaitForChild("RebirthRequest")
-- 15 с таймаутом: если сервер не создал RemoteEvent, клиент не зависает
local ZoneTeleportRequest = ReplicatedStorage:WaitForChild("ZoneTeleportRequest", 15)
local gateFolder = workspace:WaitForChild("ZoneGates")

--[[ [FIX 14] ГЛАВНАЯ ПРИЧИНА БАГА С ЗОНАМИ.

	ZoneServer при старте удаляет старую папку Workspace.ZoneGates и создаёт новую.
	Клиент запоминал ссылку один раз (WaitForChild), и после пересоздания папки
	работал с УНИЧТОЖЕННЫМ объектом: GetChildren() возвращал пустой список,
	поэтому ни одни ворота никогда не открывались и все зоны, кроме первой,
	выглядели закрытыми — при этом телепорт по списку работал, потому что он
	читает атрибут UnlockedZone, а не ворота.

	Теперь ссылка всегда актуальная, а все обходы идут через getGateModels(). ]]
local gateFolderBound = nil

local function currentGateFolder()
	if gateFolder and gateFolder.Parent then
		return gateFolder
	end
	local fresh = workspace:FindFirstChild("ZoneGates")
	if fresh then
		gateFolder = fresh
	end
	return gateFolder
end

local function getGateModels()
	local models = {}
	local folder = currentGateFolder()
	if not folder then
		return models
	end
	for _, child in ipairs(folder:GetChildren()) do
		if child:IsA("Model") then
			table.insert(models, child)
		end
	end
	return models
end

local REBIRTH_PRICE_MULTIPLIER = 1.15
local OPEN_ANIM_DURATION = 0.75

local animatingGates = {}

local function getRebirthCount()
	return math.max(0, math.floor(tonumber(player:GetAttribute("Rebirths")) or 0))
end

local function getPriceMultiplier()
	return REBIRTH_PRICE_MULTIPLIER ^ getRebirthCount()
end

local function getAdjustedPrice(basePrice)
	return math.floor((tonumber(basePrice) or 0) * getPriceMultiplier() + 0.5)
end

local function getBonusPercentText()
	local percent = (getPriceMultiplier() - 1) * 100
	local result = string.format("%.2f", percent)
	result = result:gsub("0+$", ""):gsub("%.$", "")
	return result
end

local function formatNumber(value)
	local formatted = tostring(math.floor(tonumber(value) or 0))
	while true do
		local result, count = formatted:gsub("^(-?%d+)(%d%d%d)", "%1 %2")
		formatted = result
		if count == 0 then
			break
		end
	end
	return formatted
end

local function formatAdjustedPrice(basePrice)
	local price = formatNumber(getAdjustedPrice(basePrice))
	local rebirths = getRebirthCount()
	if rebirths > 0 then
		return price .. " $ (+" .. getBonusPercentText() .. "%)"
	end
	return price .. " $"
end

--[[ [FIX 17] Бонусы удачи по зонам. Источник правды — таблица ZONES
	в ZoneServer: он публикует её в ReplicatedStorage атрибутом ZonesLuckJson.
	Локальный список ниже — только запасной вариант, если сервер ещё старый. ]]
local ZONE_LUCK_FALLBACK = { 0.00, 0.05, 0.10, 0.15, 0.20, 0.25, 0.30 }

local function readZoneLuckBonuses()
	local bonuses = {}
	local raw = ReplicatedStorage:GetAttribute("ZonesLuckJson")
	if typeof(raw) == "string" and #raw > 0 then
		local ok, decoded = pcall(function()
			return game:GetService("HttpService"):JSONDecode(raw)
		end)
		if ok and typeof(decoded) == "table" then
			for index, value in ipairs(decoded) do
				bonuses[index] = tonumber(value) or 0
			end
		end
	end
	return bonuses
end

local zoneLuckBonuses = readZoneLuckBonuses()

local function getZoneLuckPercent(index)
	local bonus = zoneLuckBonuses[index]
	if bonus == nil then
		bonus = ZONE_LUCK_FALLBACK[index] or 0
	end
	return math.floor(bonus * 100 + 0.5)
end

local function formatZoneLuck(index)
	return "🍀+" .. tostring(getZoneLuckPercent(index)) .. "%"
end

local function getCurrentZoneIndex()
	return tonumber(player:GetAttribute("CurrentZoneIndex")) or 0
end

local function setGateInstantState(model, isOpened)
	for _, object in ipairs(model:GetDescendants()) do
		if object:IsA("BasePart") then
			object.LocalTransparencyModifier = isOpened and 1 or 0
			object.CanCollide = not isOpened
			object.CanQuery = not isOpened
			if isOpened then
				object.Transparency = 0
			end
		elseif object:IsA("BillboardGui") then
			object.Enabled = not isOpened
		elseif object:IsA("Light") then
			object.Enabled = not isOpened
		end
	end
end

local function playGateOpenAnimation(model)
	if not model or not model.Parent then
		return
	end
	if animatingGates[model] then
		return
	end

	animatingGates[model] = true

	for _, object in ipairs(model:GetDescendants()) do
		if object:IsA("BasePart") then
			object.CanCollide = false
			object.CanQuery = false
		elseif object:IsA("BillboardGui") then
			object.Enabled = false
		end
	end

	local tweenInfo = TweenInfo.new(OPEN_ANIM_DURATION, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
	local lastTween

	for _, object in ipairs(model:GetDescendants()) do
		if object:IsA("BasePart") then
			object.LocalTransparencyModifier = math.max(0, (object.LocalTransparencyModifier or 0) - 0.15)
			local t = TweenService:Create(object, tweenInfo, {
				LocalTransparencyModifier = 1,
			})
			t:Play()
			lastTween = t
		elseif object:IsA("PointLight") then
			local t = TweenService:Create(object, tweenInfo, {
				Brightness = 0,
			})
			t:Play()
		end
	end

	if lastTween then
		lastTween.Completed:Wait()
	else
		task.wait(OPEN_ANIM_DURATION)
	end

	animatingGates[model] = nil

	local unlockedZone = tonumber(player:GetAttribute("UnlockedZone")) or 1
	local zoneIndex = tonumber(model:GetAttribute("ZoneIndex")) or math.huge
	if zoneIndex <= unlockedZone and model.Parent then
		setGateInstantState(model, true)
	end
end

local prevUnlockedZone = tonumber(player:GetAttribute("UnlockedZone")) or 1

local function updateOpenedGates(animateNewlyOpened)
	local unlockedZone = tonumber(player:GetAttribute("UnlockedZone")) or 1

	for _, model in ipairs(getGateModels()) do
		if model:IsA("Model") then
			local zoneIndex = tonumber(model:GetAttribute("ZoneIndex")) or math.huge
			local isOpened = zoneIndex <= unlockedZone

			if isOpened then
				local wasClosedBefore = animateNewlyOpened and (zoneIndex > prevUnlockedZone)
				if wasClosedBefore then
					task.spawn(playGateOpenAnimation, model)
				elseif not animatingGates[model] then
					setGateInstantState(model, true)
				end
			else
				animatingGates[model] = nil
				setGateInstantState(model, false)
			end
		end
	end

	prevUnlockedZone = unlockedZone
end

local function updateGatePriceDisplays()
	for _, model in ipairs(getGateModels()) do
		if model:IsA("Model") then
			local basePrice = tonumber(model:GetAttribute("ZonePrice"))
			if basePrice then
				for _, object in ipairs(model:GetDescendants()) do
					if object:IsA("TextLabel") then
						local labelName = string.lower(object.Name)
						if labelName == "zoneprice"
							or labelName == "pricelabel"
							or labelName == "price" then
							object.Text = formatAdjustedPrice(basePrice)
						end
					end
				end
			end
		end
	end
end

local function refreshGateDisplays(animateNewlyOpened)
	updateOpenedGates(animateNewlyOpened == true)
	updateGatePriceDisplays()
end

refreshGateDisplays(false)
task.delay(0.5, function()
	refreshGateDisplays(false)
end)
task.delay(1.5, function()
	refreshGateDisplays(false)
end)

-- [FIX 14] Если папку пересоздали, ChildAdded нужно переподключить к новой.
local function bindGateFolder()
	local folder = currentGateFolder()
	if not folder or gateFolderBound == folder then
		return
	end
	gateFolderBound = folder
	folder.ChildAdded:Connect(function(model)
		if not model:IsA("Model") then
			return
		end
		task.defer(function()
			refreshGateDisplays(false)
		end)
		model.DescendantAdded:Connect(function(desc)
			if animatingGates[model] then
				return
			end
			local unlockedZone = tonumber(player:GetAttribute("UnlockedZone")) or 1
			local zoneIndex = tonumber(model:GetAttribute("ZoneIndex")) or math.huge
			local isOpened = zoneIndex <= unlockedZone
			if desc:IsA("BasePart") then
				desc.LocalTransparencyModifier = isOpened and 1 or 0
				desc.CanCollide = not isOpened
				desc.CanQuery = not isOpened
			elseif desc:IsA("BillboardGui") then
				desc.Enabled = not isOpened
			elseif desc:IsA("Light") then
				desc.Enabled = not isOpened
			end
		end)
	end)
end

bindGateFolder()

player:GetAttributeChangedSignal("UnlockedZone"):Connect(function()
	refreshGateDisplays(true)
end)

player.CharacterAdded:Connect(function()
	prevUnlockedZone = tonumber(player:GetAttribute("UnlockedZone")) or 1
	task.defer(function()
		refreshGateDisplays(false)
	end)
	task.delay(0.5, function()
		refreshGateDisplays(false)
	end)
end)

-- Плавная анимация закрытых барьеров на клиенте
local zoneBarrierCache = setmetatable({}, {__mode = "k"}) -- [QA] кеш частей барьера по модели: без FindFirstChild каждый кадр
local zoneWriteAcc = 0
local zoneMobile = MobileUI.IsMobile()
local animTime = 0
RunService.RenderStepped:Connect(function(dt)
	animTime += dt
	zoneWriteAcc += dt
	if zoneMobile and zoneWriteAcc < 1/30 then return end -- [QA] на телефонах пишем прозрачности в 30fps (фаза animTime не страдает)
	zoneWriteAcc = 0
	local unlockedZone = tonumber(player:GetAttribute("UnlockedZone")) or 1

	for _, model in ipairs(getGateModels()) do
		if model:IsA("Model") and not animatingGates[model] then
			local zoneIndex = tonumber(model:GetAttribute("ZoneIndex")) or math.huge
			if zoneIndex > unlockedZone then
				local phase = animTime * 2.4 + zoneIndex * 0.7
				local wave = (math.sin(phase) + 1) * 0.5

				local cached = zoneBarrierCache[model]
				if not cached or (cached.barrier and not cached.barrier.Parent) then -- [QA] searched-кеш: у модели без барьера не ищем заново каждый кадр
					local barrier = model:FindFirstChild("EnergyBarrier")
					local posts = {}
					for _, child in ipairs(model:GetChildren()) do
						if child.Name == "BarrierPost" and child:IsA("BasePart") then
							table.insert(posts, child)
						end
					end
					cached = {
						barrier = (barrier and barrier:IsA("BasePart")) and barrier or nil,
						light = barrier and barrier:FindFirstChildOfClass("PointLight"),
						beam = model:FindFirstChild("BarrierTopBeam"),
						posts = posts,
						searched = true,
					}
					zoneBarrierCache[model] = cached
				end
				if cached.barrier then
					cached.barrier.Transparency = 0.12 + wave * 0.18
					if cached.light then
						cached.light.Brightness = 1.1 + wave * 1.1
					end
				end
				if cached.beam and cached.beam:IsA("BasePart") then
					cached.beam.Transparency = 0.05 + (1 - wave) * 0.2
				end
				for _, post in ipairs(cached.posts) do
					if post.Parent then
						post.Transparency = 0.04 + wave * 0.16
					end
				end
			end
		end
	end
end)

local ENTER_PROMPT_DISTANCE = 6.5
local EXIT_PROMPT_DISTANCE = 13.5
local ENTER_REBIRTH_DISTANCE = 13.5
local EXIT_REBIRTH_DISTANCE = 16.5
local CHECK_INTERVAL = 0.12

local playerGui = player:WaitForChild("PlayerGui")
local previousZoneGui = playerGui:FindFirstChild("ZoneNotifications")
if previousZoneGui then
	previousZoneGui:Destroy()
end
local gui = Instance.new("ScreenGui")
--safe area (вырез экрана, панель Roblox)
ResponsiveUI.ApplySafeArea(gui)
gui.Name = "ZoneNotifications"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 50
gui.Parent = playerGui

local toast = Instance.new("Frame")
toast.Name = "Toast"
toast.AnchorPoint = Vector2.new(0.5, 0)
toast.Position = UDim2.fromOffset(0, 0)
toast.Size = UDim2.fromOffset(360, 64)
toast.BackgroundColor3 = Color3.fromRGB(46, 98, 126)
toast.BackgroundTransparency = 1
toast.BorderSizePixel = 0
toast.ZIndex = 60
toast.Visible = false
toast.Parent = gui

local toastCorner = Instance.new("UICorner")
toastCorner.CornerRadius = UDim.new(0, 15)
toastCorner.Parent = toast

local toastGradient = Instance.new("UIGradient")
toastGradient.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(36, 84, 112)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(59, 128, 151)),
})
toastGradient.Rotation = 12
toastGradient.Parent = toast

local toastStroke = Instance.new("UIStroke")
toastStroke.Color = Color3.fromRGB(154, 227, 244)
toastStroke.Thickness = 1.35
toastStroke.Transparency = 1
toastStroke.Parent = toast

local toastIconFrame = Instance.new("Frame")
toastIconFrame.Name = "FrostIcon"
toastIconFrame.AnchorPoint = Vector2.new(0, 0.5)
toastIconFrame.Position = UDim2.new(0, 10, 0.5, 0)
toastIconFrame.Size = UDim2.fromOffset(36, 36)
toastIconFrame.BackgroundColor3 = Color3.fromRGB(48, 113, 140)
toastIconFrame.BackgroundTransparency = 1
toastIconFrame.BorderSizePixel = 0
toastIconFrame.ZIndex = 61
toastIconFrame.Parent = toast

local toastIconCorner = Instance.new("UICorner")
toastIconCorner.CornerRadius = UDim.new(0, 11)
toastIconCorner.Parent = toastIconFrame

local toastIconGradient = Instance.new("UIGradient")
toastIconGradient.Color = ColorSequence.new(
	Color3.fromRGB(70, 153, 177),
	Color3.fromRGB(31, 76, 105)
)
toastIconGradient.Rotation = 45
toastIconGradient.Parent = toastIconFrame

local toastIcon = Instance.new("TextLabel")
toastIcon.Name = "Snowflake"
toastIcon.Size = UDim2.fromScale(1, 1)
toastIcon.BackgroundTransparency = 1
toastIcon.Font = Enum.Font.GothamBold
toastIcon.Text = "❄"
toastIcon.TextColor3 = Color3.fromRGB(245, 253, 255)
toastIcon.TextSize = 21
toastIcon.TextTransparency = 1
toastIcon.ZIndex = 62
toastIcon.Parent = toastIconFrame

local toastKicker = Instance.new("TextLabel")
toastKicker.Name = "Kicker"
toastKicker.Position = UDim2.fromOffset(57, 9)
toastKicker.Size = UDim2.new(1, -76, 0, 10)
toastKicker.BackgroundTransparency = 1
toastKicker.Font = Enum.Font.GothamBold
toastKicker.Text = "ЗОНА ОБНОВЛЕНА"
toastKicker.TextColor3 = Color3.fromRGB(150, 225, 239)
toastKicker.TextSize = 8
toastKicker.TextXAlignment = Enum.TextXAlignment.Left
toastKicker.TextYAlignment = Enum.TextYAlignment.Center
toastKicker.TextTransparency = 1
toastKicker.ZIndex = 61
toastKicker.Parent = toast

local toastTitle = Instance.new("TextLabel")
toastTitle.Name = "ZoneName"
toastTitle.Position = UDim2.fromOffset(57, 21)
toastTitle.Size = UDim2.new(1, -76, 0, 18)
toastTitle.BackgroundTransparency = 1
toastTitle.Font = Enum.Font.GothamBold
toastTitle.TextColor3 = Color3.fromRGB(241, 250, 255)
toastTitle.TextSize = 13
toastTitle.TextTruncate = Enum.TextTruncate.AtEnd
toastTitle.TextWrapped = false
toastTitle.TextXAlignment = Enum.TextXAlignment.Left
toastTitle.TextYAlignment = Enum.TextYAlignment.Center
toastTitle.TextTransparency = 1
toastTitle.ZIndex = 61
toastTitle.Parent = toast

local toastStatus = Instance.new("TextLabel")
toastStatus.Name = "LuckStatus"
toastStatus.Position = UDim2.fromOffset(57, 41)
toastStatus.Size = UDim2.new(1, -76, 0, 14)
toastStatus.BackgroundTransparency = 1
toastStatus.Font = Enum.Font.GothamMedium
toastStatus.Text = "Бонус удачи не активен"
toastStatus.TextColor3 = Color3.fromRGB(185, 211, 224)
toastStatus.TextSize = 10
toastStatus.TextTransparency = 1
toastStatus.TextTruncate = Enum.TextTruncate.AtEnd
toastStatus.TextXAlignment = Enum.TextXAlignment.Left
toastStatus.TextYAlignment = Enum.TextYAlignment.Center
toastStatus.ZIndex = 61
toastStatus.Parent = toast

local function layoutZoneToast(isZoneEntry)
	local viewport = gui.AbsoluteSize
	if viewport.X <= 0 or viewport.Y <= 0 then
		local camera = workspace.CurrentCamera
		viewport = (camera and camera.ViewportSize) or Vector2.new(1280, 720)
	end

	local maxWidth = math.max(180, math.floor(viewport.X - 16))
	local toastWidth = math.min(390, math.max(180, math.floor(viewport.X * 0.9)), maxWidth)
	local toastHeight = 64
	local topInset = 36
	if type(ResponsiveUI.Insets) == "function" then
		local ok, insets = pcall(ResponsiveUI.Insets)
		if ok and type(insets) == "table" and type(insets.top) == "number" then
			topInset = insets.top
		end
	elseif type(ResponsiveUI.SafeTop) == "function" then
		local ok, value = pcall(ResponsiveUI.SafeTop, 0)
		if ok and type(value) == "number" then
			topInset = value
		end
	end
	-- Keep the toast close to the top safe area, not halfway down the screen.
	local topScreenY = math.max(topInset + 6, math.floor(viewport.Y * 0.12))
	local topY = math.max(8, math.floor(topScreenY - gui.AbsolutePosition.Y))

	local liveGui = playerGui:FindFirstChild("LiveEngagementGui")
	local liveBanner = liveGui and liveGui:FindFirstChild("LiveEventBanner")
	if liveBanner and liveBanner:IsA("GuiObject") and liveBanner.AbsoluteSize.Y > 0 then
		if isZoneEntry then
			-- Use the event banner's slot while it is hidden for this toast.
			topY = math.floor(liveBanner.AbsolutePosition.Y - gui.AbsolutePosition.Y)
		elseif liveBanner.Visible then
			local bannerBottom = liveBanner.AbsolutePosition.Y + liveBanner.AbsoluteSize.Y
			topY = math.floor(bannerBottom - gui.AbsolutePosition.Y + 8)
		end
	end
	local maxTop = math.max(8, math.floor(viewport.Y - toastHeight - 8))
	topY = math.clamp(topY, 8, maxTop)
	toast.Size = UDim2.fromOffset(toastWidth, toastHeight)
	toast.Position = UDim2.fromOffset(math.floor(viewport.X / 2), topY)
end

local messageToken = 0

ZoneMessage.OnClientEvent:Connect(function(message, success)
	messageToken += 1
	local thisToken = messageToken
	local messageText = tostring(message)
	local zoneName, zoneStatus = messageText:match("^🍀%s*(.-):%s*(.*)$")
	local isZoneEntry = zoneName ~= nil

	if isZoneEntry then
		toastKicker.Text = "ЗОНА ОБНОВЛЕНА"
		toastTitle.Position = UDim2.fromOffset(57, 21)
		toastTitle.Size = UDim2.new(1, -76, 0, 18)
		toastTitle.TextSize = 13
		toastTitle.TextWrapped = false
		toastTitle.Text = zoneName
		toastStatus.Visible = true
		toastStatus.Position = UDim2.fromOffset(57, 41)
		toastStatus.Size = UDim2.new(1, -76, 0, 14)
		if string.find(zoneStatus, "без бонуса", 1, true) then
			toastStatus.Text = "Бонус удачи не активен"
			toastStatus.TextColor3 = Color3.fromRGB(185, 211, 224)
		else
			local bonusText = zoneStatus:match("%+%d+%%")
			toastStatus.Text = bonusText and (bonusText .. " к удаче") or zoneStatus
			toastStatus.TextColor3 = Color3.fromRGB(150, 239, 211)
		end
		toastStatus.TextWrapped = false
		toastIcon.Text = "❄"
	else
		toastKicker.Text = success and "СООБЩЕНИЕ" or "УВЕДОМЛЕНИЕ"
		toastTitle.Position = UDim2.fromOffset(57, 23)
		toastTitle.Size = UDim2.new(1, -72, 0, 32)
		toastTitle.TextSize = 12
		toastTitle.TextWrapped = true
		toastTitle.Text = messageText
		toastStatus.Visible = false
		toastIcon.Text = success and "❄" or "!"
	end

	layoutZoneToast(isZoneEntry)
	toast.Visible = true

	local fadeInInfo = TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	TweenService:Create(toast, fadeInInfo, {BackgroundTransparency = 0.18}):Play()
	TweenService:Create(toastStroke, fadeInInfo, {Transparency = 0.12}):Play()
	TweenService:Create(toastIconFrame, fadeInInfo, {BackgroundTransparency = 0}):Play()
	TweenService:Create(toastIcon, fadeInInfo, {TextTransparency = 0}):Play()
	TweenService:Create(toastKicker, fadeInInfo, {TextTransparency = 0}):Play()
	TweenService:Create(toastTitle, fadeInInfo, {TextTransparency = 0}):Play()
	TweenService:Create(toastStatus, fadeInInfo, {
		TextTransparency = toastStatus.Visible and 0 or 1,
	}):Play()

	task.delay(2.5, function()
		if thisToken ~= messageToken then
			return
		end

		local fadeInfo = TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		local fade = TweenService:Create(toast, fadeInfo, {BackgroundTransparency = 1})
		TweenService:Create(toastStroke, fadeInfo, {Transparency = 1}):Play()
		TweenService:Create(toastIconFrame, fadeInfo, {BackgroundTransparency = 1}):Play()
		TweenService:Create(toastIcon, fadeInfo, {TextTransparency = 1}):Play()
		TweenService:Create(toastKicker, fadeInfo, {TextTransparency = 1}):Play()
		TweenService:Create(toastTitle, fadeInfo, {TextTransparency = 1}):Play()
		TweenService:Create(toastStatus, fadeInfo, {TextTransparency = 1}):Play()
		fade:Play()
		fade.Completed:Wait()

		if thisToken == messageToken then
			toast.Visible = false
		end
	end)
end)

-- Плавный оверлей анимации телепортации между зонами
local tpOverlay = Instance.new("Frame")
tpOverlay.Name = "TeleportFade"
tpOverlay.Size = UDim2.fromScale(1, 1)
tpOverlay.BackgroundColor3 = Color3.fromRGB(10, 16, 28)
tpOverlay.BackgroundTransparency = 1
tpOverlay.Visible = false
tpOverlay.ZIndex = 45
tpOverlay.Parent = gui

local tpBannerLabel = Instance.new("TextLabel")
tpBannerLabel.AnchorPoint = Vector2.new(0.5, 0.5)
tpBannerLabel.Position = UDim2.fromScale(0.5, 0.46)
tpBannerLabel.Size = UDim2.new(0.75, 0, 0, 62)
tpBannerLabel.BackgroundTransparency = 1
tpBannerLabel.Font = Enum.Font.GothamBlack
tpBannerLabel.Text = ""
tpBannerLabel.TextColor3 = Color3.fromRGB(245, 250, 255)
tpBannerLabel.TextTransparency = 1
tpBannerLabel.TextSize = 28
tpBannerLabel.TextScaled = true
tpBannerLabel.ZIndex = 46
tpBannerLabel.Parent = tpOverlay

local isTeleporting = false
local tpToken = 0

local function playZoneTeleport(info)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not character or not humanoid or not root or humanoid.Health <= 0 then
		return
	end

	tpToken += 1
	local thisToken = tpToken
	isTeleporting = true

	tpBannerLabel.Text = string.upper(tostring(info.Icon or "")) .. "  " .. string.upper(tostring(info.Name))
	tpBannerLabel.Position = UDim2.fromScale(0.5, 0.53)
	tpOverlay.BackgroundColor3 = info.Color or Color3.fromRGB(20, 35, 55)
	tpOverlay.Visible = true
	tpOverlay.BackgroundTransparency = 1
	tpBannerLabel.TextTransparency = 1

	local fadeInBg = TweenService:Create(tpOverlay, TweenInfo.new(0.28, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
		BackgroundTransparency = 0.32,
	})
	local fadeInText = TweenService:Create(tpBannerLabel, TweenInfo.new(0.28, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
		TextTransparency = 0,
		Position = UDim2.fromScale(0.5, 0.49),
	})
	fadeInBg:Play()
	fadeInText:Play()
	fadeInBg.Completed:Wait()

	if thisToken ~= tpToken then
		return
	end

	character = player.Character
	humanoid = character and character:FindFirstChildOfClass("Humanoid")
	root = character and character:FindFirstChild("HumanoidRootPart")
	if character and humanoid and root and humanoid.Health > 0 then
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
		local spawnPosition = Vector3.new(info.X + 35, 304, 4)
		character:PivotTo(CFrame.lookAt(spawnPosition, spawnPosition + Vector3.new(-1, 0, 0)))
	end

	task.wait(0.25)

	if thisToken ~= tpToken then
		return
	end

	local fadeOutBg = TweenService:Create(tpOverlay, TweenInfo.new(0.32, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), {
		BackgroundTransparency = 1,
	})
	local fadeOutText = TweenService:Create(tpBannerLabel, TweenInfo.new(0.28, Enum.EasingStyle.Sine, Enum.EasingDirection.In), {
		TextTransparency = 1,
		Position = UDim2.fromScale(0.5, 0.45),
	})
	fadeOutBg:Play()
	fadeOutText:Play()
	fadeOutBg.Completed:Wait()

	if thisToken == tpToken then
		tpOverlay.Visible = false
		isTeleporting = false
	end
end

local overlay = Instance.new("Frame")
overlay.Name = "ConfirmOverlay"
overlay.Size = UDim2.fromScale(1, 1)
overlay.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
overlay.BackgroundTransparency = 1
overlay.Visible = false
overlay.Parent = gui
overlay.ZIndex = 30

local card = Instance.new("Frame")
card.Name = "ConfirmCard"
card.AnchorPoint = Vector2.new(0.5, 0.5)
card.Position = UDim2.fromScale(0.5, 0.5)
card.Size = UDim2.new(0.86, 0, 0, 238)
card.BackgroundColor3 = Color3.fromRGB(18, 27, 35)
card.BorderSizePixel = 0
card.Parent = overlay
card.ZIndex = 31

local sizeLimit = Instance.new("UISizeConstraint")
sizeLimit.MaxSize = Vector2.new(430, 238)
sizeLimit.MinSize = Vector2.new(280, 238)
sizeLimit.Parent = card

local cardCorner = Instance.new("UICorner")
cardCorner.CornerRadius = UDim.new(0, 16)
cardCorner.Parent = card

local cardStroke = Instance.new("UIStroke")
cardStroke.Color = Color3.fromRGB(76, 160, 174)
cardStroke.Thickness = 1.5
cardStroke.Transparency = 0.12
cardStroke.Parent = card

local accent = Instance.new("Frame")
accent.Size = UDim2.new(1, 0, 0, 5)
accent.BackgroundColor3 = Color3.fromRGB(70, 190, 190)
accent.BorderSizePixel = 0
accent.Parent = card
accent.ZIndex = 32

local accentCorner = Instance.new("UICorner")
accentCorner.CornerRadius = UDim.new(0, 16)
accentCorner.Parent = accent

local heading = Instance.new("TextLabel")
heading.BackgroundTransparency = 1
heading.Position = UDim2.new(0, 18, 0, 24)
heading.Size = UDim2.new(1, -36, 0, 34)
heading.Font = Enum.Font.GothamBold
heading.Text = "ПОКУПКА НОВОЙ ЗОНЫ"
heading.TextColor3 = Color3.fromRGB(235, 246, 247)
heading.TextSize = 19
heading.TextWrapped = true
heading.Parent = card
heading.ZIndex = 32

local question = Instance.new("TextLabel")
question.BackgroundTransparency = 1
question.Position = UDim2.new(0, 20, 0, 67)
question.Size = UDim2.new(1, -40, 0, 48)
question.Font = Enum.Font.GothamMedium
question.Text = "Вы точно хотите купить эту зону?"
question.TextColor3 = Color3.fromRGB(205, 220, 224)
question.TextSize = 16
question.TextWrapped = true
question.Parent = card
question.ZIndex = 32

local zoneInfo = Instance.new("TextLabel")
zoneInfo.BackgroundTransparency = 1
zoneInfo.Position = UDim2.new(0, 18, 0, 116)
zoneInfo.Size = UDim2.new(1, -36, 0, 38)
zoneInfo.Font = Enum.Font.GothamBold
zoneInfo.Text = "ЗОНА\n0 $"
zoneInfo.TextColor3 = Color3.fromRGB(105, 220, 205)
zoneInfo.TextSize = 16
zoneInfo.TextWrapped = true
zoneInfo.Parent = card
zoneInfo.ZIndex = 32

local function makeButton(name, text, color, position)
	local button = Instance.new("TextButton")
	button.Name = name
	button.Position = position
	button.Size = UDim2.new(0.5, -27, 0, 43)
	button.BackgroundColor3 = color
	button.BorderSizePixel = 0
	button.AutoButtonColor = true
	button.Font = Enum.Font.GothamBold
	button.Text = text
	button.TextColor3 = Color3.fromRGB(245, 250, 250)
	button.TextSize = 14
	button.Parent = card
	button.ZIndex = 32

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 9)
	corner.Parent = button

	return button
end

local buyButton = makeButton(
	"ConfirmBuy",
	"КУПИТЬ",
	Color3.fromRGB(35, 145, 126),
	UDim2.new(0, 18, 1, -59)
)

local cancelButton = makeButton(
	"CancelBuy",
	"ОТМЕНА",
	Color3.fromRGB(63, 76, 88),
	UDim2.new(0.5, 9, 1, -59)
)

local activeZone = nil
local activeGateModel = nil
local dismissedZone = nil
local promptPinned = false
local purchasePending = false
local purchaseTimeoutTask = nil

local function updatePromptPrice()
	if not activeGateModel or not activeZone then
		return
	end

	local zoneName = activeGateModel:GetAttribute("ZoneName") or ("ЗОНА " .. tostring(activeZone))
	local basePrice = tonumber(activeGateModel:GetAttribute("ZonePrice")) or 0

	-- [FIX 17] при покупке сразу видно, что даёт зона: цену и бонус удачи
	local luckPercent = math.floor((tonumber(activeGateModel:GetAttribute("ZoneLuckBonus")) or 0) * 100 + 0.5)
	if luckPercent <= 0 then
		luckPercent = getZoneLuckPercent(tonumber(activeGateModel:GetAttribute("ZoneIndex")) or 0)
	end
	zoneInfo.Text = string.upper(tostring(zoneName))
		.. "\n"
		.. formatAdjustedPrice(basePrice)
		.. "   •   🍀+" .. tostring(luckPercent) .. "%"
end

local function closePrompt()
	if purchaseTimeoutTask then
		task.cancel(purchaseTimeoutTask)
		purchaseTimeoutTask = nil
	end

	overlay.Visible = false
	overlay.BackgroundTransparency = 1
	card.Size = UDim2.new(0.86, 0, 0, 238)

	activeZone = nil
	activeGateModel = nil
	promptPinned = false
	purchasePending = false

	buyButton.Active = true
	buyButton.Text = "КУПИТЬ"
end

local function showPrompt(model, zoneIndex, keepOpen)
	activeZone = zoneIndex
	activeGateModel = model
	promptPinned = keepOpen == true
	purchasePending = false
	buyButton.Active = true
	buyButton.Text = "КУПИТЬ"

	updatePromptPrice()

	overlay.Visible = true
	overlay.BackgroundTransparency = 1
	card.Size = UDim2.new(0.82, 0, 0, 215)

	TweenService:Create(overlay, TweenInfo.new(0.16), {
		BackgroundTransparency = 0.42,
	}):Play()

	TweenService:Create(card, TweenInfo.new(0.18, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
		Size = UDim2.new(0.86, 0, 0, 238),
	}):Play()
end

cancelButton.Activated:Connect(function()
	if activeZone then
		dismissedZone = activeZone
	end
	closePrompt()
end)

buyButton.Activated:Connect(function()
	if not activeZone or purchasePending then
		return
	end

	purchasePending = true
	buyButton.Active = false
	buyButton.Text = "ПОКУПКА..."

	ZonePurchaseRequest:FireServer(activeZone)

	purchaseTimeoutTask = task.delay(1.2, function()
		if overlay.Visible and purchasePending then
			purchasePending = false
			buyButton.Active = true
			buyButton.Text = "КУПИТЬ"
		end
	end)
end)

player:GetAttributeChangedSignal("UnlockedZone"):Connect(function()
	closePrompt()
	dismissedZone = nil
end)

local ZONES = {
	{Name = "Стартовая зона", X = -2, Price = 0, Icon = "🏠", Color = Color3.fromRGB(255, 205, 85)},
	{Name = "Лесная зона", X = -101, Price = 10000, Icon = "🌲", Color = Color3.fromRGB(93, 190, 112)},
	{Name = "Ледяная зона", X = -201, Price = 30000, Icon = "❄", Color = Color3.fromRGB(105, 195, 255)},
	{Name = "Пустынная зона", X = -301, Price = 100000, Icon = "🏜", Color = Color3.fromRGB(235, 183, 91)},
	{Name = "Огненная зона", X = -400, Price = 250000, Icon = "🔥", Color = Color3.fromRGB(255, 105, 72)},
	{Name = "Космическая зона", X = -500, Price = 600000, Icon = "🚀", Color = Color3.fromRGB(159, 126, 255)},
	{Name = "Галактическая зона", X = -599, Price = 1000000, Icon = "🌌", Color = Color3.fromRGB(205, 125, 255)},
}

local function getNextGate()
	local nextZone = (tonumber(player:GetAttribute("UnlockedZone")) or 1) + 1
	if nextZone > #ZONES then
		return nil, nextZone
	end

	for _, model in ipairs(getGateModels()) do
		if model:IsA("Model") and tonumber(model:GetAttribute("ZoneIndex")) == nextZone then
			local barrier = model.PrimaryPart or model:FindFirstChild("EnergyBarrier")
			if barrier and barrier:IsA("BasePart") then
				return model, nextZone, barrier
			end
		end
	end

	return nil, nextZone, nil
end

-- У серверного BillboardGui есть видимая кнопка покупки, но само нажатие
-- нужно обрабатывать на клиенте. Раньше у PurchaseButton вообще не было
-- Activated-обработчика, поэтому по кнопке в мире нельзя было кликнуть.
local boundGatePurchaseButtons = setmetatable({}, {__mode = "k"})

local function bindGatePurchaseButtons()
	for _, model in ipairs(getGateModels()) do
		if not boundGatePurchaseButtons[model] then
			local button = model:FindFirstChild("PurchaseButton", true)
			if button and button:IsA("TextButton") then
				boundGatePurchaseButtons[model] = true
				button.Activated:Connect(function()
					if not model:IsDescendantOf(workspace) then
						return
					end
					local zoneIndex = tonumber(model:GetAttribute("ZoneIndex"))
					if not zoneIndex or zoneIndex < 2 then
						return
					end
					-- Открываем штатное окно подтверждения; покупку и баланс
					-- по-прежнему проверяет сервер через ZonePurchaseRequest.
					dismissedZone = nil
					showPrompt(model, zoneIndex, true)
				end)
			end
		end
	end
end

bindGatePurchaseButtons()

--[[ Кнопка «ЗОНЫ» — компактная, в ПРАВОМ НИЖНЕМ углу.

	Раньше она была размером с плитку меню (100x96) и висела прямо под
	колонкой, из-за чего казалась шестой плиткой и наезжала на неё.
	Теперь это отдельная круглая кнопка 62x62 с иконкой 38px — она
	читается как вспомогательная, а не часть меню.

	Колонка меню заканчивается выше, поэтому зазор гарантирован.
]]
local ZONE_BTN_SIZE = 62

local teleportButton = Instance.new("TextButton")
teleportButton.Name = "ZoneTeleportButton"
teleportButton.AnchorPoint = Vector2.new(1, 1)
teleportButton.Position = UDim2.new(1, -22, 1, -22)
teleportButton.Size = UDim2.fromOffset(ZONE_BTN_SIZE, ZONE_BTN_SIZE)
teleportButton.BackgroundColor3 = Color3.fromRGB(30, 36, 54)
teleportButton.BackgroundTransparency = 0.35
teleportButton.BorderSizePixel = 0
teleportButton.Text = ""
teleportButton.AutoButtonColor = false
teleportButton.ZIndex = 10
teleportButton.Parent = gui

local teleportGradient = Instance.new("UIGradient")
teleportGradient.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(58, 42, 96)),
	ColorSequenceKeypoint.new(0.55, Color3.fromRGB(36, 30, 62)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(18, 16, 32)),
})
teleportGradient.Rotation = 90
teleportGradient.Parent = teleportButton

local teleportCorner = Instance.new("UICorner")
teleportCorner.CornerRadius = UDim.new(1, 0)
teleportCorner.Parent = teleportButton

local teleportStroke = Instance.new("UIStroke")
teleportStroke.Color = Color3.fromRGB(206, 122, 255)
teleportStroke.Thickness = 1.8
teleportStroke.Transparency = 0.1
teleportStroke.Parent = teleportButton

-- Иконка «Зоны»: 3D-глобус с меткой. Тот же файл, что и в правом меню
-- (assets/menu_icons/zones.png). Пока ID равен нулю — рисуем запасной
-- вариант дугой, чтобы кнопка не была пустой.
local ZONE_ICON_ID = "rbxassetid://73761469132548"

local teleportIcon = Instance.new("ImageLabel")
teleportIcon.Name = "ZoneIcon"
teleportIcon.AnchorPoint = Vector2.new(0.5, 0.5)
teleportIcon.Position = UDim2.fromScale(0.5, 0.5)
teleportIcon.Size = UDim2.fromOffset(40, 40)
teleportIcon.BackgroundTransparency = 1
teleportIcon.ScaleType = Enum.ScaleType.Fit
teleportIcon.ZIndex = 12

local zoneIconReady = false
if ZONE_ICON_ID ~= "" and ZONE_ICON_ID ~= "rbxassetid://0" then
	teleportIcon.Image = ZONE_ICON_ID
	teleportIcon.Parent = teleportButton
	zoneIconReady = true

	-- ВАЖНО: убран прежний баг. Раньше стояла проверка IsLoaded, которая на
	-- клиенте не переключается надёжно — картинка гасилась навсегда, и плитка
	-- оставалась пустой. Теперь картинка просто видима, ImageLabel сам её
	-- подгрузит.
else
	-- запасная векторная метка-пин
	local pinBody = Instance.new("Frame")
	pinBody.Name = "PinBody"
	pinBody.AnchorPoint = Vector2.new(0.5, 0.5)
	pinBody.Position = UDim2.fromScale(0.5, 0.42)
	pinBody.Size = UDim2.fromOffset(18, 18)
	pinBody.BackgroundColor3 = Color3.fromRGB(206, 122, 255)
	pinBody.BorderSizePixel = 0
	pinBody.ZIndex = 11
	pinBody.Parent = teleportButton

	local pinCorner = Instance.new("UICorner")
	pinCorner.CornerRadius = UDim.new(1, 0)
	pinCorner.Parent = pinBody

	local pinHole = Instance.new("Frame")
	pinHole.AnchorPoint = Vector2.new(0.5, 0.5)
	pinHole.Position = UDim2.fromScale(0.5, 0.42)
	pinHole.Size = UDim2.fromOffset(7, 7)
	pinHole.BackgroundColor3 = Color3.fromRGB(38, 26, 58)
	pinHole.BorderSizePixel = 0
	pinHole.ZIndex = 12
	pinHole.Parent = teleportButton

	local pinHoleCorner = Instance.new("UICorner")
	pinHoleCorner.CornerRadius = UDim.new(1, 0)
	pinHoleCorner.Parent = pinHole

	local pinTip = Instance.new("Frame")
	pinTip.AnchorPoint = Vector2.new(0.5, 0.5)
	pinTip.Position = UDim2.fromScale(0.5, 0.62)
	pinTip.Size = UDim2.fromOffset(11, 11)
	pinTip.BackgroundColor3 = Color3.fromRGB(206, 122, 255)
	pinTip.BorderSizePixel = 0
	pinTip.Rotation = 45
	pinTip.ZIndex = 10
	pinTip.Parent = teleportButton

	local pinTipCorner = Instance.new("UICorner")
	pinTipCorner.CornerRadius = UDim.new(0, 2)
	pinTipCorner.Parent = pinTip
end

-- Подпись. Кнопка круглая и маленькая — текст внутри неё не влезет,
-- поэтому подпись всплывает СЛЕВА от кнопки при наведении и появляется
-- всегда при первом показе на пару секунд, чтобы игрок её заметил.
local teleportCaption = Instance.new("TextLabel")
teleportCaption.Name = "ZoneCaption"
teleportCaption.AnchorPoint = Vector2.new(1, 0.5)
teleportCaption.Position = UDim2.new(0, -8, 0.5, 0)
teleportCaption.Size = UDim2.fromOffset(72, 26)
teleportCaption.BackgroundColor3 = Color3.fromRGB(20, 16, 34)
teleportCaption.BackgroundTransparency = 0.15
teleportCaption.Font = Enum.Font.GothamBlack
teleportCaption.Text = "ЗОНЫ"
teleportCaption.TextSize = 12
teleportCaption.TextColor3 = Color3.fromRGB(215, 165, 255)
teleportCaption.ZIndex = 11
teleportCaption.TextTransparency = 1
teleportCaption.BackgroundTransparency = 1
teleportCaption.Parent = teleportButton

local captionCorner = Instance.new("UICorner")
captionCorner.CornerRadius = UDim.new(0, 8)
captionCorner.Parent = teleportCaption

local captionStroke = Instance.new("UIStroke")
captionStroke.Color = Color3.fromRGB(206, 122, 255)
captionStroke.Thickness = 1
captionStroke.Transparency = 1
captionStroke.Parent = teleportCaption

local captionShown = false
local function showCaption(on)
	if on == captionShown then return end
	captionShown = on
	TweenService:Create(teleportCaption, TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		TextTransparency = on and 0 or 1,
		BackgroundTransparency = on and 0.15 or 1,
	}):Play()
	TweenService:Create(captionStroke, TweenInfo.new(0.16), {
		Transparency = on and 0.25 or 1,
	}):Play()
end

-- Один обработчик наведения: масштаб через UIScale, а не через Size.
-- Менять Size у кнопки, привязанной к правому нижнему углу анкором,
-- плохо: она «прыгает». UIScale растит её от центра — аккуратно.
local zoneScale = Instance.new("UIScale")
zoneScale.Scale = 1
zoneScale.Parent = teleportButton

teleportButton.MouseEnter:Connect(function()
	showCaption(true)
	TweenService:Create(teleportStroke, TweenInfo.new(0.18, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
		Transparency = 0,
		Thickness = 2.5,
	}):Play()
	TweenService:Create(zoneScale, TweenInfo.new(0.18, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
		Scale = 1.1,
	}):Play()
end)

teleportButton.MouseLeave:Connect(function()
	showCaption(false)
	TweenService:Create(teleportStroke, TweenInfo.new(0.18, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
		Transparency = 0.15,
		Thickness = 2,
	}):Play()
	TweenService:Create(zoneScale, TweenInfo.new(0.18, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
		Scale = 1,
	}):Play()
end)

teleportButton.MouseButton1Down:Connect(function()
	TweenService:Create(zoneScale, TweenInfo.new(0.08, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
		Scale = 0.94,
	}):Play()
end)

teleportButton.MouseButton1Up:Connect(function()
	TweenService:Create(zoneScale, TweenInfo.new(0.16, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
		Scale = 1.1,
	}):Play()
end)

local teleportPanel = Instance.new("Frame")
teleportPanel.Name = "ZoneTeleportPanel"
teleportPanel.AnchorPoint = Vector2.new(1, 1)
--[[ АДАПТАЦИЯ: панель зон была жёстко 264x354 в правом низу, кнопка
	зон — 62x62 там же. На телефоне в ландшафте (например 780x360) панель
	высотой 354 не влезала и уезжала за верхний край.

	Теперь размер считается от экрана: не выше, чем остаётся над кнопкой,
	и не шире трети экрана. Позиция — над круглой кнопкой с зазором. ]]
local function layoutTeleportPanel()
	local cam = workspace.CurrentCamera
	if not cam then return end
	local vp = cam.ViewportSize
	if vp.X <= 0 or vp.Y <= 0 then return end
	-- реальная область GUI (на iPhone с вырезом она меньше камеры)
	local abs = gui.AbsoluteSize
	if abs.X > vp.X * 0.6 and abs.X <= vp.X + 1 and abs.Y > vp.Y * 0.6 and abs.Y <= vp.Y + 1 then
		vp = abs
	end

	--[[ БЫЛ БАГ: на телефоне в ландшафте (390px) верх списка зон
		вставал на 16px — под панель Roblox. Теперь сверху оставляем
		высоту панели + 8px. ]]
	local topInset = 58
	pcall(function()
		local v = game:GetService("GuiService"):GetGuiInset()
		if v and v.Y > 0 then topInset = v.Y end
	end)

	local btnTop = 22 + 62            -- отступ кнопки + её высота
	local gap = 12
	local maxH = vp.Y - btnTop - gap - (topInset + 8)
	local maxW = math.min(300, vp.X * 0.86)

	local panelW = math.min(264, maxW)
	local panelH = math.min(354, math.max(180, maxH))
	if MobileUI.GetProfile() == "Phone" then -- [MOBILE] верх панели не выше GuiInset+8, низ — над кнопкой зон (как было); пол высоты 140, чтобы не уезжать под верхнюю панель даже на коротких экранах
		local bottomY = vp.Y - (btnTop + gap)
		panelH = math.min(panelH, math.max(140, bottomY - (topInset + 8)))
	end

	teleportPanel.Size = UDim2.fromOffset(math.floor(panelW), math.floor(panelH))
	teleportPanel.Position = UDim2.new(1, -22, 1, -(btnTop + gap))
end

layoutTeleportPanel()
if workspace.CurrentCamera then
	workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(layoutTeleportPanel)
end
gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(layoutTeleportPanel)
teleportPanel.BackgroundColor3 = Color3.fromRGB(16, 20, 30)
teleportPanel.BorderSizePixel = 0
teleportPanel.Visible = false
teleportPanel.ZIndex = 20
teleportPanel.Parent = gui
if MobileUI.IsMobile() then teleportPanel.ClipsDescendants = true end -- [MOBILE] строки списка обрезаются рамкой окна, за край/скругления не вылезают

local panelCorner = Instance.new("UICorner")
panelCorner.CornerRadius = UDim.new(0, 16)
panelCorner.Parent = teleportPanel

local panelStroke = Instance.new("UIStroke")
panelStroke.Color = Color3.fromRGB(105, 195, 255)
panelStroke.Thickness = 1.5
panelStroke.Parent = teleportPanel

local panelTitle = Instance.new("TextLabel")
panelTitle.BackgroundTransparency = 1
panelTitle.Position = UDim2.new(0, 14, 0, 8)
panelTitle.Size = UDim2.new(1, -52, 0, 32)
panelTitle.Font = Enum.Font.GothamBold
panelTitle.Text = "ВЫБЕРИ ЛОКАЦИЮ"
panelTitle.TextColor3 = Color3.fromRGB(245, 248, 255)
panelTitle.TextSize = 15
panelTitle.TextXAlignment = Enum.TextXAlignment.Left
panelTitle.ZIndex = 21
panelTitle.Parent = teleportPanel

local panelClose = Instance.new("TextButton")
panelClose.Size = UDim2.fromOffset(28, 28)
panelClose.Position = UDim2.new(1, -36, 0, 8)
panelClose.BackgroundColor3 = Color3.fromRGB(55, 62, 78)
panelClose.BorderSizePixel = 0
panelClose.Text = "X"
panelClose.TextColor3 = Color3.fromRGB(245, 248, 255)
panelClose.TextSize = 22
panelClose.Font = Enum.Font.GothamBold
panelClose.ZIndex = 22
panelClose.Parent = teleportPanel
if MobileUI.IsMobile() then -- [MOBILE] тач-зона крестика 36x36 с отступом 8px от правого края окна
	panelClose.Size = UDim2.fromOffset(36, 36)
	panelClose.Position = UDim2.new(1, -44, 0, 6)
end

local closeCorner = Instance.new("UICorner")
closeCorner.CornerRadius = UDim.new(0, 8)
closeCorner.Parent = panelClose

local zoneListIsMobile = MobileUI.IsMobile()
local zoneList = Instance.new(zoneListIsMobile and "ScrollingFrame" or "Frame") -- [MOBILE] на телефонах/планшетах — настоящий скролл списка; Desktop — прежний Frame
zoneList.BackgroundTransparency = 1
if zoneListIsMobile then -- [MOBILE] обрезка по рамке списка + холст по высоте контента (нижние локации доскролливаются целиком)
	zoneList.ClipsDescendants = true
	zoneList.ScrollingDirection = Enum.ScrollingDirection.Y
	zoneList.AutomaticCanvasSize = Enum.AutomaticSize.Y
	zoneList.CanvasSize = UDim2.new(0, 0, 0, 0)
	zoneList.ScrollBarThickness = 5
	zoneList.BorderSizePixel = 0
end
zoneList.Position = UDim2.new(0, 10, 0, 48)
zoneList.Size = UDim2.new(1, -20, 1, -58)
zoneList.ZIndex = 21
zoneList.Parent = teleportPanel

local listLayout = Instance.new("UIListLayout")
listLayout.Padding = UDim.new(0, MobileUI.GetProfile() == "Phone" and 4 or 5) -- [MOBILE] плотнее строки на телефоне; Desktop — прежние 5
listLayout.SortOrder = Enum.SortOrder.LayoutOrder
listLayout.Parent = zoneList
if zoneListIsMobile then -- [MOBILE] нижний запас холста: последняя строка не прилипает к рамке окна при скролле до конца
	local zoneListPadding = Instance.new("UIPadding")
	zoneListPadding.PaddingTop = UDim.new(0, 2)
	zoneListPadding.PaddingBottom = UDim.new(0, 6)
	zoneListPadding.Parent = zoneList
end

local zoneButtons = {}

local function refreshTeleportButtons()
	local unlockedZone = tonumber(player:GetAttribute("UnlockedZone")) or 1

	for index, info in ipairs(ZONES) do
		local button = zoneButtons[index]
		if button then
			local unlocked = index <= unlockedZone
			button.Active = unlocked
			button.AutoButtonColor = unlocked
			button.BackgroundColor3 = unlocked and Color3.fromRGB(29, 44, 62) or Color3.fromRGB(27, 29, 38)
			button.TextColor3 = unlocked and info.Color or Color3.fromRGB(112, 119, 132)

			-- [FIX 17] В списке видно, какой бонус удачи даёт каждая локация.
			-- Цена/галочка идут ПЕРВЫМИ: если текст не влезет, обрежется хвост.
			local state = unlocked and "✓" or formatAdjustedPrice(info.Price)
			button.Text = info.Icon .. "   " .. info.Name .. "   •   " .. state .. "   •   " .. formatZoneLuck(index)

			-- Текущая зона (её бонус сейчас и действует) подсвечена зеленее
			if index == getCurrentZoneIndex() then
				button.BackgroundColor3 = Color3.fromRGB(30, 62, 46)
			elseif unlocked then
				button.BackgroundColor3 = Color3.fromRGB(29, 44, 62)
			else
				button.BackgroundColor3 = Color3.fromRGB(27, 29, 38)
			end
		end
	end
end

for index, info in ipairs(ZONES) do
	local button = Instance.new("TextButton")
	button.Name = "TeleportToZone" .. index
	button.Size = UDim2.new(1, 0, 0, MobileUI.GetProfile() == "Phone" and 34 or 38) -- [MOBILE] компактнее строки на телефоне; Desktop/Tablet — прежние 38
	button.BackgroundColor3 = Color3.fromRGB(29, 44, 62)
	button.BorderSizePixel = 0
	button.Font = Enum.Font.GothamBold
	button.TextSize = 11
	button.TextWrapped = false
	button.TextTruncate = Enum.TextTruncate.AtEnd
	button.TextXAlignment = Enum.TextXAlignment.Left
	button.ZIndex = 22
	button.LayoutOrder = index
	button.Parent = zoneList
	if MobileUI.IsMobile() then MobileUI.FitText(button, 11) end -- [MOBILE] TextScaled + UITextSizeConstraint (max 11): длинные названия/цены RU/UK/EN ужатся, а не вылезут из строки

	local buttonCorner = Instance.new("UICorner")
	buttonCorner.CornerRadius = UDim.new(0, 8)
	buttonCorner.Parent = button

	local buttonPadding = Instance.new("UIPadding")
	buttonPadding.PaddingLeft = UDim.new(0, 10)
	buttonPadding.PaddingRight = UDim.new(0, 6)
	buttonPadding.Parent = button

	zoneButtons[index] = button

	button.Activated:Connect(function()
		if isTeleporting then
			return
		end
		local unlockedZone = tonumber(player:GetAttribute("UnlockedZone")) or 1
		if index > unlockedZone then
			return
		end

		teleportPanel.Visible = false
		-- [FIX 14] единое честное правило: подтверждает сервер
		if ZoneTeleportRequest then
			ZoneTeleportRequest:FireServer(index)
		end
		task.spawn(playZoneTeleport, info)
	end)
end

refreshTeleportButtons()

player:GetAttributeChangedSignal("UnlockedZone"):Connect(refreshTeleportButtons)
-- [FIX 17] сменилась зона (бонус удачи) или сервер прислал таблицу бонусов
player:GetAttributeChangedSignal("CurrentZoneIndex"):Connect(refreshTeleportButtons)
ReplicatedStorage:GetAttributeChangedSignal("ZonesLuckJson"):Connect(function()
	zoneLuckBonuses = readZoneLuckBonuses()
	refreshTeleportButtons()
end)
player:GetAttributeChangedSignal("Rebirths"):Connect(function()
	refreshTeleportButtons()
	updateGatePriceDisplays()
	updatePromptPrice()
end)

teleportButton.Activated:Connect(function()
	teleportPanel.Visible = not teleportPanel.Visible
	if teleportPanel.Visible then
		refreshTeleportButtons()
		if zoneList:IsA("ScrollingFrame") then zoneList.CanvasPosition = Vector2.new(0, 0) end -- [MOBILE] открытие всегда с первой локации
	end
end)

panelClose.Activated:Connect(function()
	teleportPanel.Visible = false
end)

local rebirthOverlay = Instance.new("Frame")
rebirthOverlay.Name = "RebirthOverlay"
rebirthOverlay.Size = UDim2.fromScale(1, 1)
rebirthOverlay.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
rebirthOverlay.BackgroundTransparency = 1 -- [NO-DIM] затемнение за окном перерождения убрано
rebirthOverlay.Visible = false
rebirthOverlay.ZIndex = 40
rebirthOverlay.Parent = gui

local rebirthCard = Instance.new("Frame")
rebirthCard.Name = "RebirthCard"
rebirthCard.AnchorPoint = Vector2.new(0.5, 0.5)
rebirthCard.Position = UDim2.fromScale(0.5, 0.5)
rebirthCard.Size = UDim2.new(0.86, 0, 0, 300)
rebirthCard.BackgroundColor3 = Color3.fromRGB(22, 20, 34)
rebirthCard.BorderSizePixel = 0
rebirthCard.ZIndex = 41
rebirthCard.Parent = rebirthOverlay

local rebirthLimit = Instance.new("UISizeConstraint")
rebirthLimit.MaxSize = Vector2.new(430, 300)
rebirthLimit.MinSize = Vector2.new(285, 300)
rebirthLimit.Parent = rebirthCard

local rebirthCorner = Instance.new("UICorner")
rebirthCorner.CornerRadius = UDim.new(0, 17)
rebirthCorner.Parent = rebirthCard

local rebirthStroke = Instance.new("UIStroke")
rebirthStroke.Color = Color3.fromRGB(170, 105, 255)
rebirthStroke.Thickness = 2
rebirthStroke.Parent = rebirthCard

local rebirthTitle = Instance.new("TextLabel")
rebirthTitle.BackgroundTransparency = 1
rebirthTitle.Position = UDim2.fromOffset(16, 18)
rebirthTitle.Size = UDim2.new(1, -32, 0, 38)
rebirthTitle.Font = Enum.Font.GothamBlack
rebirthTitle.Text = "ПЕРЕРОЖДЕНИЕ"
rebirthTitle.TextColor3 = Color3.fromRGB(226, 199, 255)
rebirthTitle.TextSize = 22
rebirthTitle.ZIndex = 42
rebirthTitle.Parent = rebirthCard

local rebirthDescription = Instance.new("TextLabel")
rebirthDescription.BackgroundTransparency = 1
rebirthDescription.Position = UDim2.fromOffset(20, 65)
rebirthDescription.Size = UDim2.new(1, -40, 0, 40)
rebirthDescription.Font = Enum.Font.GothamMedium
rebirthDescription.Text = "Начать путь заново и получить +1 к счётчику перерождений?"
rebirthDescription.TextColor3 = Color3.fromRGB(220, 215, 230)
rebirthDescription.TextSize = 14
rebirthDescription.TextWrapped = true
rebirthDescription.ZIndex = 42
rebirthDescription.Parent = rebirthCard

local rebirthKeeps = Instance.new("TextLabel")
rebirthKeeps.BackgroundTransparency = 1
rebirthKeeps.Position = UDim2.fromOffset(22, 115)
rebirthKeeps.Size = UDim2.new(1, -44, 0, 92)
rebirthKeeps.Font = Enum.Font.GothamSemibold
rebirthKeeps.Text = "СОХРАНИТСЯ\n✓ Все скины и предметы\n✓ Кристаллы\n\nСБРОСИТСЯ\nX Деньги и открытые зоны"
rebirthKeeps.TextColor3 = Color3.fromRGB(205, 225, 215)
rebirthKeeps.TextSize = 14
rebirthKeeps.TextXAlignment = Enum.TextXAlignment.Left
rebirthKeeps.TextYAlignment = Enum.TextYAlignment.Top
rebirthKeeps.ZIndex = 42
rebirthKeeps.Parent = rebirthCard

local function makeRebirthButton(name, label, color, xScale)
	local button = Instance.new("TextButton")
	button.Name = name
	button.AnchorPoint = Vector2.new(xScale, 1)
	button.Position = UDim2.new(xScale, xScale == 0 and 18 or -18, 1, -16)
	button.Size = UDim2.new(0.5, -27, 0, 43)
	button.BackgroundColor3 = color
	button.BorderSizePixel = 0
	button.Font = Enum.Font.GothamBold
	button.Text = label
	button.TextColor3 = Color3.fromRGB(250, 248, 255)
	button.TextSize = 13
	button.ZIndex = 42
	button.Parent = rebirthCard

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 9)
	corner.Parent = button

	return button
end

local rebirthConfirm = makeRebirthButton(
	"ConfirmRebirth",
	"ПЕРЕРОДИТЬСЯ",
	Color3.fromRGB(128, 75, 195),
	0
)

local rebirthCancel = makeRebirthButton(
	"CancelRebirth",
	"ОТМЕНА",
	Color3.fromRGB(61, 62, 78),
	1
)

local rebirthPending = false
local rebirthTimeoutTask = nil

local function closeRebirthPrompt()
	if rebirthTimeoutTask then
		task.cancel(rebirthTimeoutTask)
		rebirthTimeoutTask = nil
	end
	rebirthOverlay.Visible = false
	rebirthPending = false
	rebirthConfirm.Active = true
	rebirthConfirm.Text = "ПЕРЕРОДИТЬСЯ"
end

rebirthCancel.Activated:Connect(closeRebirthPrompt)

rebirthConfirm.Activated:Connect(function()
	if rebirthPending then
		return
	end

	rebirthPending = true
	rebirthConfirm.Active = false
	rebirthConfirm.Text = "ОБРАБОТКА..."

	RebirthRequest:FireServer()

	rebirthTimeoutTask = task.delay(2, function()
		if rebirthOverlay.Visible then
			rebirthConfirm.Active = true
			rebirthConfirm.Text = "ПОВТОРИТЬ"
			rebirthPending = false
		end
	end)
end)

ZoneMessage.OnClientEvent:Connect(function(message)
	if string.find(tostring(message), "Перерождение №", 1, true) then
		closeRebirthPrompt()
	end
end)

local REBIRTH_PAD_POS = Vector3.new(-630, 300.65, 4)

task.spawn(function()
	local gateRefreshTimer = 0
	while gui.Parent do
		task.wait(CHECK_INTERVAL)

		-- [FIX 14] Самоповерка: раз в 0.75 с перепроверяем папку ворот,
		-- их состояние и список телепорта. Даже если атрибут или папка были
		-- потеряны, клиент восстановит правильную картинку сам.
		gateRefreshTimer += CHECK_INTERVAL
		if gateRefreshTimer >= 0.75 then
			gateRefreshTimer = 0
			bindGateFolder()
			bindGatePurchaseButtons()
			refreshGateDisplays(false)
			refreshTeleportButtons()
		end

		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local root = character and character:FindFirstChild("HumanoidRootPart")

		if not root or not humanoid or humanoid.Health <= 0 then
			closePrompt()
			closeRebirthPrompt()
			continue
		end

		local atFinalZone = (tonumber(player:GetAttribute("UnlockedZone")) or 1) >= #ZONES
		local padDist = (root.Position - REBIRTH_PAD_POS).Magnitude

		if atFinalZone then
			if not rebirthOverlay.Visible and padDist <= ENTER_REBIRTH_DISTANCE then
				rebirthOverlay.Visible = true
			elseif rebirthOverlay.Visible and padDist > EXIT_REBIRTH_DISTANCE then
				closeRebirthPrompt()
			end
		elseif rebirthOverlay.Visible then
			closeRebirthPrompt()
		end

		local _, zoneIndex, barrier = getNextGate()
		if not barrier then
			closePrompt()
			continue
		end

		local dx = math.abs(root.Position.X - barrier.Position.X)
		local dz = math.abs(root.Position.Z - barrier.Position.Z)

		if dismissedZone == zoneIndex and (dx > EXIT_PROMPT_DISTANCE or dz > 52) then
			dismissedZone = nil
		end

		if not overlay.Visible then
			if dismissedZone ~= zoneIndex and dx <= ENTER_PROMPT_DISTANCE and dz <= 48 then
				showPrompt(barrier.Parent, zoneIndex)
			end
		elseif activeZone == zoneIndex and not promptPinned and (dx > EXIT_PROMPT_DISTANCE or dz > 52) then
			closePrompt()
		end
	end
end)