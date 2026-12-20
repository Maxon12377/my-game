--[[
	LiveEngagementClient.lua
	Тип: LocalScript
	Где лежит: StarterPlayer > StarterPlayerScripts (создаёт ScreenGui "LiveEngagementGui")
	Назначение: клиент вовлечения — верхний баннер ивента и таймер, кнопка «КОНТРАКТЫ И ДЕНЬ»,
	модалка с 7-дневным стриком и ежедневными контрактами, баннер объявлений сервера,
	окно живого голосования (GlobalPollVoteEvent).
	Зависимости: ReplicatedStorage.EngagementRequest, EngagementNotify, GlobalPollVoteEvent;
	атрибуты ReplicatedStorage: ActiveLiveEventName, ActiveLiveEventDesc, ActiveLiveEventEndsAt, NextLiveEventAt.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Lighting = game:GetService("Lighting")

local player = Players.LocalPlayer
-- Do not let an unavailable contracts/polls remote block the whole HUD.
-- The event timer and server-boost toast must still be created if an optional
-- feature remote appears late or the engagement server has a startup error.
local EngagementRequest = ReplicatedStorage:FindFirstChild("EngagementRequest")
local EngagementNotify = ReplicatedStorage:FindFirstChild("EngagementNotify")
local GlobalPollVoteEvent = ReplicatedStorage:FindFirstChild("GlobalPollVoteEvent")

-- Адаптер мобильных профилей (Phone/Tablet). На ПК — заглушка no-op.
local MobileUI
do
	local mod = ReplicatedStorage:FindFirstChild("MobileUIAdapter")
	if mod and mod:IsA("ModuleScript") then
		local ok, res = pcall(require, mod)
		if ok and typeof(res) == "table" then MobileUI = res end
	end
end
if not MobileUI then
	MobileUI = { ApplySafeInsets = function() return false end, FitWindow = function() return nil end, TouchTarget = function() return false end, GridColumns = function() return false end, FitText = function() return false end, IsMobile = function() return false end, GetProfile = function() return "Desktop" end, CompactScale = function() return nil end, Lift = function() return false end, LockScrollY = function() return false end, FitTexts = function() return 0 end, Debounced = function(fn) return fn end }
end


local function findEngagementRemote(name, className, cached)
	if cached and cached.Parent == ReplicatedStorage and cached:IsA(className) then
		return cached
	end
	local remote = ReplicatedStorage:FindFirstChild(name)
	if remote and remote:IsA(className) then
		return remote
	end
	return nil
end

local function invokeEngagement(action, argument)
	local remote = findEngagementRemote("EngagementRequest", "RemoteFunction", EngagementRequest)
	if not remote then
		warn("[LiveEngagementClient] RemoteFunction EngagementRequest is missing; contracts request skipped:", action)
		return nil
	end
	EngagementRequest = remote
	local ok, result = pcall(function()
		return remote:InvokeServer(action, argument)
	end)
	if not ok then
		warn("[LiveEngagementClient] EngagementRequest failed:", action, result)
		return nil
	end
	return result
end

local function firePollVote(pollId, optionIndex)
	local remote = findEngagementRemote("GlobalPollVoteEvent", "RemoteEvent", GlobalPollVoteEvent)
	if not remote then
		warn("[LiveEngagementClient] RemoteEvent GlobalPollVoteEvent is missing; vote skipped.")
		return false
	end
	GlobalPollVoteEvent = remote
	local ok, err = pcall(function()
		remote:FireServer(pollId, optionIndex)
	end)
	if not ok then warn("[LiveEngagementClient] Global poll vote failed:", err) end
	return ok
end

local GLASS = 0.34 -- прозрачность окон
--[[ Единый модуль адаптации. Необязателен: если его не залили —
	подставляется заглушка, игра работает как раньше (не падает). ]]
local ResponsiveUI
do
	local mod = ReplicatedStorage:FindFirstChild("ResponsiveUI")
	if mod and mod:IsA("ModuleScript") then
		local ok, result = pcall(require, mod)
		if ok and type(result) == "table" then ResponsiveUI = result end
	end
	if not ResponsiveUI then
		ResponsiveUI = {
			ApplySafeArea = function() end,
			Setup = function() end,
			Attach = function() end,
			GetInfo = function() return { scale = 1, topBar = 0 } end,
			OnChanged = function() end,
			SafeTop = function(extra) return 44 + (extra or 0) end,
			ClampSize = function() end,
		}
	end
end

local playerGui = player:WaitForChild("PlayerGui")
local previousGui = playerGui:FindFirstChild("LiveEngagementGui")
if previousGui then previousGui:Destroy() end
local previousAlertGui = playerGui:FindFirstChild("LiveEngagementAnnouncementGui")
if previousAlertGui then previousAlertGui:Destroy() end

local gui = Instance.new("ScreenGui")
gui.Name = "LiveEngagementGui"
gui.ResetOnSpawn = false
gui.DisplayOrder = 35 -- keep the event banner above the unified side menu (25)
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Parent = playerGui
MobileUI.ApplySafeInsets(gui) -- [MOBILE] только Phone/Tablet
print("[LiveEngagementClient] ScreenGui created; event banner initialization continues.")

-- Безопасные зоны: полоса события не должна уходить под панель Roblox
ResponsiveUI.ApplySafeArea(gui)

local FONT_BOLD = Enum.Font.GothamBold
local FONT_MAIN = Enum.Font.GothamMedium
local FONT_BTN = Enum.Font.GothamBlack

local function formatClock(sec)
	sec = math.max(0, math.floor(tonumber(sec) or 0))
	local h = math.floor(sec / 3600)
	local m = math.floor((sec % 3600) / 60)
	local s = sec % 60
	return string.format("%02d:%02d:%02d", h, m, s)
end

local function formatShortClock(sec)
	sec = math.max(0, math.floor(tonumber(sec) or 0))
	local m = math.floor(sec / 60)
	local s = sec % 60
	return string.format("%02d:%02d", m, s)
end

-- 1. Верхний живой баннер серверного события
--[[ ОТСТУП СВЕРХУ ДЛЯ КНОПКИ.

	БЫЛ ПОЗОР: кнопка уходила ПОД панель Roblox (скриншот).
	Причина: на ПК высота панели считалась равной 0, поэтому
	отступ был 12px — панель ложилась прямо на кнопку.

	Теперь ResponsiveUI.SafeTop всегда возвращает РЕАЛЬНУЮ высоту
	панели (36 на десктопе, до 58 на телефоне) + зазор.
]]
local TOP_GAP = 14

local function safeTopOffset()
	if ResponsiveUI and type(ResponsiveUI.SafeTop) == "function" then
		local ok, top = pcall(ResponsiveUI.SafeTop, TOP_GAP)
		if ok and type(top) == "number" and top > 0 then
			return top
		end
	end
	-- страховка, если модуль недоступен
	local inset = 0
	pcall(function()
		local v = game:GetService("GuiService"):GetGuiInset()
		if v and v.Y then inset = v.Y end
	end)
	return math.max(inset, 36) + TOP_GAP
end

--[[ Размер области GUI (безопасная зона устройства). На iPhone с вырезом
	она меньше экрана — центрируем и вписываем по ней, а не по камере. ]]
local function guiArea()
	local cam = workspace.CurrentCamera
	local vp = (cam and cam.ViewportSize) or Vector2.new(1280, 720)
	local abs = gui.AbsoluteSize
	if abs.X > vp.X * 0.6 and abs.X <= vp.X + 1 and abs.Y > vp.Y * 0.6 and abs.Y <= vp.Y + 1 then
		return abs
	end
	return vp
end

local eventBanner = Instance.new("Frame")
eventBanner.Name = "LiveEventBanner"
eventBanner.AnchorPoint = Vector2.new(0.5, 0)
eventBanner.Position = UDim2.new(0.5, 0, 0, 12)
--[[ АДАПТАЦИЯ: было жёстко 440x52. На телефоне в портрете (390px)
	полоса шириной 440 вылезала за оба края экрана — текст обрезался.
	Теперь ширина = min(440, 92% экрана), высота ужимается на низких
	экранах, а отступ сверху учитывает панель Roblox. ]]
-- нижняя граница верхних элементов (для стека баннер → кнопка)
local topStackBottom = 0

--[[ Колонка меню справа (SideMenuController) в координатах этого GUI.
	Нужна, чтобы баннер не заезжал под плитки на маленьких телефонах. ]]
local function menuRailRect()
	local pg = player:FindFirstChild("PlayerGui")
	local menuGui = pg and pg:FindFirstChild("UnifiedRightMenuGui")
	local rail = menuGui and menuGui:FindFirstChild("ButtonsColumn")
	if not (rail and rail:IsA("GuiObject") and rail.Visible) then return nil end
	local size = rail.AbsoluteSize
	if size.X <= 0 or size.Y <= 0 then return nil end
	local pos = rail.AbsolutePosition - gui.AbsolutePosition
	return pos.X, pos.Y, pos.Y + size.Y
end

local function layoutEventBanner()
	local vp = guiArea()
	if vp.X <= 0 or vp.Y <= 0 then return end
	local w = math.min(440, math.floor(vp.X * 0.92))
	local low = vp.Y < 430
	local bannerH = low and 42 or 52
	local bannerProfile = MobileUI.GetProfile() -- [MOBILE] компактная капсула на телефоне; Desktop — как было
	if bannerProfile == "Phone" then
		w = math.min(340, math.floor(vp.X * 0.84))
		bannerH = 34
	elseif bannerProfile == "Tablet" then
		w = math.min(400, math.floor(vp.X * 0.88))
		bannerH = math.min(bannerH, 44)
	end
	--[[ БЫЛ БАГ: 6-12px от верха — баннер уходил под панель Roblox.
		Теперь отступ считается от реальной высоты панели. ]]
	local topY = safeTopOffset()
	if bannerProfile == "Desktop" then topY = math.max(0, topY - 10) end -- [PC] баннер событий выше на 10px: зазор под панелью Roblox 4px вместо 14 (панель по-прежнему выше баннера). Телефон/планшет — без изменений; кнопка «КОНТРАКТЫ» снизу следует за стеком (topStackBottom ниже), зазор 10px сохранён
	topStackBottom = topY + bannerH + 10

	--[[ БЫЛ БАГ: на маленьких телефонах (iPhone SE, Android 360,
		ландшафт 667–740px) правый край баннера уходил ПОД колонку меню.
		Если по центру экрана не помещается — центрируем баннер в свободном
		месте слева от колонки (и при необходимости сужаем). ]]
	local shifted = false
	local cx = vp.X / 2
	local railL, railT, railB = menuRailRect()
	if railL and railT < topY + bannerH and railB > topY then
		local right = railL - 10
		if cx + w / 2 > right then
			w = math.max(160, math.min(w, math.floor(right - 12)))
			cx = 12 + w / 2
			shifted = true
		end
	end

	eventBanner.Size = UDim2.new(0, w, 0, bannerH)
	if shifted then
		eventBanner.Position = UDim2.new(0, math.floor(cx), 0, topY)
	else
		-- обычный случай: точно по центру, как раньше
		eventBanner.Position = UDim2.new(0.5, 0, 0, topY)
	end
	if MobileUI.IsMobile() then MobileUI.FitTexts(eventBanner) end -- [MOBILE] таймер/подпись не вылезают из компактной капсулы
end

layoutEventBanner()
task.defer(function()
	local cam = workspace.CurrentCamera
	if cam then
		cam:GetPropertyChangedSignal("ViewportSize"):Connect(layoutEventBanner)
	end
end)
task.spawn(function()
	local pg = player:WaitForChild("PlayerGui")
	local menuGui = pg:WaitForChild("UnifiedRightMenuGui", 30)
	local rail = menuGui and menuGui:WaitForChild("ButtonsColumn", 10)
	if rail then
		rail:GetPropertyChangedSignal("AbsolutePosition"):Connect(layoutEventBanner)
		rail:GetPropertyChangedSignal("AbsoluteSize"):Connect(layoutEventBanner)
		layoutEventBanner()
	end
end)
eventBanner.BackgroundColor3 = Color3.fromRGB(18, 22, 33)
eventBanner.BackgroundTransparency = 0.3
eventBanner.BorderSizePixel = 0
eventBanner.Parent = gui

local eventBannerHiddenForAnnouncement = false
local eventBannerHiddenForZoneToast = false
local eventBannerHiddenForSplash = false
local splashBannerHideToken = 0
local zoneBannerHideToken = 0

local function updateEventBannerVisibility()
	local shouldShow = not eventBannerHiddenForAnnouncement
		and not eventBannerHiddenForZoneToast
		and not eventBannerHiddenForSplash
	if eventBanner.Visible ~= shouldShow then
		eventBanner.Visible = shouldShow
		if shouldShow then
			layoutEventBanner()
		end
	end
end

local function hideEventBannerForZoneToast()
	zoneBannerHideToken += 1
	local thisToken = zoneBannerHideToken
	eventBannerHiddenForZoneToast = true
	updateEventBannerVisibility()

	-- ZoneClient displays this toast for 2.5s, then fades it for 0.2s.
	task.delay(2.7, function()
		if thisToken ~= zoneBannerHideToken then
			return
		end
		eventBannerHiddenForZoneToast = false
		updateEventBannerVisibility()
	end)
end

task.spawn(function()
	local zoneMessage = ReplicatedStorage:FindFirstChild("ZoneMessage")
	if not (zoneMessage and zoneMessage:IsA("RemoteEvent")) then
		zoneMessage = ReplicatedStorage:WaitForChild("ZoneMessage", 30)
	end
	if not (zoneMessage and zoneMessage:IsA("RemoteEvent")) then
		return
	end

	zoneMessage.OnClientEvent:Connect(function(message)
		-- ZoneServer uses this prefix only when the player's current zone changes.
		if typeof(message) ~= "string" or string.find(message, "🍀 ", 1, true) ~= 1 then
			return
		end

		hideEventBannerForZoneToast()
	end)
end)

Instance.new("UICorner", eventBanner).CornerRadius = UDim.new(0, 12)
local bannerStroke = Instance.new("UIStroke")
bannerStroke.Color = Color3.fromRGB(95, 130, 190)
bannerStroke.Thickness = 1.6
bannerStroke.Parent = eventBanner

local LocalizationConfig
do
	local lmod = ReplicatedStorage:FindFirstChild("LocalizationConfig")
	if lmod and lmod:IsA("ModuleScript") then
		local ok, res = pcall(require, lmod)
		if ok and typeof(res) == "table" then
			LocalizationConfig = res
		end
	end
end

local function locTr(rawText)
	if LocalizationConfig and LocalizationConfig.TranslateAny then
		local lang = player:GetAttribute("Setting_Language")
		if lang == nil and LocalizationConfig.DetectDefaultLanguage then
			lang = LocalizationConfig.DetectDefaultLanguage()
		end
		return LocalizationConfig.TranslateAny(lang or "ru", tostring(rawText or ""))
	end
	return tostring(rawText or "")
end

local eventTitle = Instance.new("TextLabel")
eventTitle:SetAttribute("_LocManaged", true)
eventTitle.Size = UDim2.new(1, -20, 0, 23)
eventTitle.Position = UDim2.new(0, 10, 0, 4)
eventTitle.BackgroundTransparency = 1
eventTitle.Font = FONT_BOLD
eventTitle.TextSize = 14
-- на узком баннере длинный заголовок («⏳ ДО СЛЕДУЮЩЕГО СОБЫТИЯ: 01:24»)
-- ужимается сам, а не вылезает за край; на широком остаётся 14
eventTitle.TextScaled = true
do
	local cap = Instance.new("UITextSizeConstraint")
	cap.MaxTextSize = 14
	cap.MinTextSize = 9
	cap.Parent = eventTitle
end
eventTitle.TextColor3 = Color3.fromRGB(255, 220, 95)
eventTitle.Text = locTr("СЛЕДУЮЩЕЕ СОБЫТИЕ СКОРО...")
eventTitle.Parent = eventBanner

local eventSub = Instance.new("TextLabel")
eventSub:SetAttribute("_LocManaged", true)
eventSub.Size = UDim2.new(1, -20, 0, 19)
eventSub.Position = UDim2.new(0, 10, 0, 27)
eventSub.BackgroundTransparency = 1
eventSub.Font = FONT_MAIN
eventSub.TextSize = 11
eventSub.TextColor3 = Color3.fromRGB(190, 202, 225)
eventSub.TextTruncate = Enum.TextTruncate.AtEnd
eventSub.Text = ""
eventSub.Parent = eventBanner

-- 2. Кнопка «КОНТРАКТЫ И ДЕНЬ» по финальному макету.
-- Кнопка остаётся TextButton: GameSfx читает её свойство Text при нажатии.
-- PNG уже содержит рамку, свиток и надпись; рамку и блик делаем отдельными слоями.
local BUTTON_ART_IMAGE_ID = "rbxassetid://97604018882761"
local openContractsBtn = Instance.new("TextButton")
openContractsBtn.Name = "ContractsButton"
openContractsBtn.AnchorPoint = Vector2.new(0, 0)
openContractsBtn.BackgroundTransparency = 1
openContractsBtn.BorderSizePixel = 0
openContractsBtn.AutoButtonColor = false
openContractsBtn.Text = "КОНТРАКТЫ И ДЕНЬ"
openContractsBtn.TextTransparency = 1
openContractsBtn.TextSize = 14
openContractsBtn.TextColor3 = Color3.new(1, 1, 1)
openContractsBtn.Font = FONT_BTN
openContractsBtn.ZIndex = 10
openContractsBtn.Parent = gui

local buttonArt = {}
buttonArt.image = Instance.new("ImageLabel")
buttonArt.image.Name = "ContractsButtonArtwork"
buttonArt.image.BackgroundTransparency = 1
buttonArt.image.BorderSizePixel = 0
buttonArt.image.Position = UDim2.fromScale(0, 0)
buttonArt.image.Size = UDim2.fromScale(1, 1)
buttonArt.image.Image = BUTTON_ART_IMAGE_ID
buttonArt.image.ImageColor3 = Color3.new(1, 1, 1)
buttonArt.image.ImageTransparency = 0
buttonArt.image.ScaleType = Enum.ScaleType.Stretch
buttonArt.image.ZIndex = 10
buttonArt.image.Active = false
buttonArt.image.Parent = openContractsBtn
local baseBtnSize = UDim2.new(0, 240, 0, 70)
local function layoutContractsButton()
	local cam = workspace.CurrentCamera
	if not cam then return end
	local vp = cam.ViewportSize
	if vp.X <= 0 or vp.Y <= 0 then return end

	local top = safeTopOffset()
	local contractsProfile = MobileUI.GetProfile() -- [MOBILE] на телефоне кнопка компактнее; Desktop — прежние 240/0.63
	local maxFrac, capW, minW = 0.63, 240, 120
	if contractsProfile == "Phone" then
		maxFrac, capW, minW = 0.44, 168, 124
	elseif contractsProfile == "Tablet" then
		maxFrac, capW, minW = 0.52, 210, 120
	end
	local maxW = math.floor(vp.X * maxFrac)
	local w = math.min(capW, math.max(minW, maxW))
	local h = math.floor(w * 140 / 480 + 0.5)

	-- Слот кнопки не зависит от Visible баннера и поэтому не прыгает.
	local y = top
	if topStackBottom > y then
		y = topStackBottom
	end
	-- У PNG есть прозрачные поля; выравниваем видимый обод, а не край холста.
	local imageInsetX = math.floor(w * 6 / 480 + 0.5)
	local imageInsetY = math.floor(h * 16 / 140 + 0.5)
	openContractsBtn.Position = UDim2.new(0, 18 - imageInsetX, 0, y - imageInsetY)
	openContractsBtn.Size = UDim2.new(0, w, 0, h)
	baseBtnSize = openContractsBtn.Size

	if buttonArt.frameShimmer then
		local cornerRadius = math.max(8, math.floor(h * 0.21))
		buttonArt.frameShimmerCorner.CornerRadius = UDim.new(0, cornerRadius)
		local badgeSize = math.clamp(math.floor(h * 0.28), 16, 22)
		buttonArt.alertBadge.Size = UDim2.fromOffset(badgeSize, badgeSize)
	end
end

-- Отдельный прозрачный слой точно совпадает с видимой частью рамки PNG.
buttonArt.frameShimmer = Instance.new("Frame")
buttonArt.frameShimmer.Name = "ContractsFrameShimmer"
buttonArt.frameShimmer.Position = UDim2.new(6 / 480, 0, 16 / 140, 0)
buttonArt.frameShimmer.Size = UDim2.new(468 / 480, 0, 108 / 140, 0)
buttonArt.frameShimmer.BackgroundTransparency = 1
buttonArt.frameShimmer.BorderSizePixel = 0
buttonArt.frameShimmer.ZIndex = 11
buttonArt.frameShimmer.Active = false
buttonArt.frameShimmer.Parent = openContractsBtn
buttonArt.frameShimmerCorner = Instance.new("UICorner")
buttonArt.frameShimmerCorner.CornerRadius = UDim.new(0, 14)
buttonArt.frameShimmerCorner.Parent = buttonArt.frameShimmer

-- Бегущий блик закреплён на UIStroke этого прозрачного слоя:
-- рамка светится, а изображение, заливка, текст и свиток остаются неподвижны.
local btnShimmerStroke = Instance.new("UIStroke")
btnShimmerStroke.Name = "ContractsButtonShimmerStroke"
btnShimmerStroke.Color = Color3.new(1, 1, 1)
btnShimmerStroke.Thickness = 1.6
btnShimmerStroke.Transparency = 0
btnShimmerStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
btnShimmerStroke.Parent = buttonArt.frameShimmer

local btnShimmerGradient = Instance.new("UIGradient")
btnShimmerGradient.Name = "ContractsButtonShimmerGradient"
btnShimmerGradient.Rotation = 0
btnShimmerGradient.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.new(1, 1, 1)),
	ColorSequenceKeypoint.new(1, Color3.new(1, 1, 1)),
})
btnShimmerGradient.Transparency = NumberSequence.new({
	NumberSequenceKeypoint.new(0.00, 1.00),
	NumberSequenceKeypoint.new(0.42, 1.00),
	NumberSequenceKeypoint.new(0.47, 0.72),
	NumberSequenceKeypoint.new(0.50, 0.08),
	NumberSequenceKeypoint.new(0.53, 0.72),
	NumberSequenceKeypoint.new(0.58, 1.00),
	NumberSequenceKeypoint.new(1.00, 1.00),
})
btnShimmerGradient.Offset = Vector2.new(-1, 0)
btnShimmerGradient.Parent = btnShimmerStroke

local btnShimmerTween = TweenService:Create(
	btnShimmerGradient,
	TweenInfo.new(3.4, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
	{ Offset = Vector2.new(1, 0) }
)
btnShimmerTween:Play()

-- Красный «!» управляется состоянием ContractReady, независимо от PNG.
buttonArt.alertBadge = Instance.new("Frame")
buttonArt.alertBadge.Name = "ContractsAlertBadge"
buttonArt.alertBadge.AnchorPoint = Vector2.new(0.5, 0.5)
buttonArt.alertBadge.Position = UDim2.new(0.94, 0, 0.16, 0)
buttonArt.alertBadge.Size = UDim2.fromOffset(20, 20)
buttonArt.alertBadge.BackgroundColor3 = Color3.fromHex("#E3342B")
buttonArt.alertBadge.BorderSizePixel = 0
buttonArt.alertBadge.Visible = false
buttonArt.alertBadge.ZIndex = 20
buttonArt.alertBadge.Active = false
buttonArt.alertBadge.Parent = openContractsBtn
Instance.new("UICorner", buttonArt.alertBadge).CornerRadius = UDim.new(1, 0)
local contractsAlertStroke = Instance.new("UIStroke")
contractsAlertStroke.Color = Color3.fromHex("#FFF1C5")
contractsAlertStroke.Thickness = 2
contractsAlertStroke.Parent = buttonArt.alertBadge
local alertGlyph = Instance.new("TextLabel")
alertGlyph.Name = "AlertGlyph"
alertGlyph.Size = UDim2.fromScale(1, 1)
alertGlyph.BackgroundTransparency = 1
alertGlyph.Font = Enum.Font.GothamBlack
alertGlyph.Text = "!"
alertGlyph.TextScaled = true
alertGlyph.TextColor3 = Color3.new(1, 1, 1)
alertGlyph.TextStrokeColor3 = Color3.fromHex("#9C2019")
alertGlyph.TextStrokeTransparency = 0.08
alertGlyph.ZIndex = 21
alertGlyph.Parent = buttonArt.alertBadge

local function setContractsButtonReady(isReady)
	buttonArt.alertBadge.Visible = isReady == true
end

-- Размер/место задаются до подписки на события экрана.
layoutContractsButton()
task.defer(function()
	local cam = workspace.CurrentCamera
	if cam then
		cam:GetPropertyChangedSignal("ViewportSize"):Connect(layoutContractsButton)
	end
end)

-- Hover/press animation keeps the image's 480:140 aspect ratio and the TextButton API used by GameSfx.
local function offsetBy(dw, dh)
	local cur = openContractsBtn.Size
	return UDim2.new(
		cur.X.Scale, math.max(60, cur.X.Offset + dw),
		cur.Y.Scale, math.max(28, cur.Y.Offset + dh)
	)
end

openContractsBtn.MouseEnter:Connect(function()
	TweenService:Create(openContractsBtn, TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Size = offsetBy(4, 2),
	}):Play()
end)

openContractsBtn.MouseLeave:Connect(function()
	TweenService:Create(openContractsBtn, TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Size = baseBtnSize,
	}):Play()
end)

openContractsBtn.MouseButton1Down:Connect(function()
	TweenService:Create(openContractsBtn, TweenInfo.new(0.08), {
		Size = offsetBy(-6, -2),
	}):Play()
end)

openContractsBtn.MouseButton1Up:Connect(function()
	TweenService:Create(openContractsBtn, TweenInfo.new(0.1), {
		Size = offsetBy(4, 2),
	}):Play()
end)

-- 3. Модальное окно «КОНТРАКТЫ И ДЕНЬ» по утверждённому макету.
-- Загрузи contracts_ui_atlas.png в Roblox и подставь его ID в эту строку перед запуском.
local CONTRACTS_UI_ATLAS_ID = "rbxassetid://105153834150063" -- Uploaded approved mockup atlas
local CONTRACTS_SPRITES = {
	Header = { Offset = Vector2.new(0, 0), Size = Vector2.new(794, 144) },
	MoneyCrystal = { Offset = Vector2.new(0, 160), Size = Vector2.new(52, 49) },
	CoinStack = { Offset = Vector2.new(72, 160), Size = Vector2.new(63, 54) },
	CoinsCrystal = { Offset = Vector2.new(156, 160), Size = Vector2.new(61, 54) },
	CashBundle = { Offset = Vector2.new(240, 160), Size = Vector2.new(33, 31) },
	Crystal = { Offset = Vector2.new(292, 160), Size = Vector2.new(23, 30) },
}

local function setAtlasSprite(image, sprite)
	image.Image = CONTRACTS_UI_ATLAS_ID
	image.ImageRectOffset = sprite.Offset
	image.ImageRectSize = sprite.Size
	image.ScaleType = Enum.ScaleType.Fit
	image.ImageColor3 = Color3.new(1, 1, 1)
	image.ImageTransparency = 0
end

local function addCorner(parent, radius)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = parent
	return corner
end

local function addOutline(parent, color, thickness, transparency)
	local stroke = Instance.new("UIStroke")
	stroke.Color = color
	stroke.Thickness = thickness
	stroke.Transparency = transparency or 0
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = parent
	return stroke
end

local function addGradient(parent, topColor, bottomColor, rotation)
	-- UIGradient multiplies its color stops by BackgroundColor3; white preserves the exact palette.
	parent.BackgroundColor3 = Color3.new(1, 1, 1)
	local gradient = Instance.new("UIGradient")
	gradient.Color = ColorSequence.new(topColor, bottomColor)
	gradient.Rotation = rotation or 90
	gradient.Parent = parent
	return gradient
end

-- Цвет/прозрачность градиента по внешнему контуру UIStroke.
local function addStrokeGradient(stroke, topColor, bottomColor, topTransparency, bottomTransparency, rotation)
	-- UIGradient tint multiplies the base stroke color. White keeps the requested stops exact.
	stroke.Color = Color3.new(1, 1, 1)
	local gradient = Instance.new("UIGradient")
	gradient.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, topColor),
		ColorSequenceKeypoint.new(1, bottomColor),
	})
	gradient.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, topTransparency),
		NumberSequenceKeypoint.new(1, bottomTransparency),
	})
	gradient.Rotation = rotation or 90
	gradient.Parent = stroke
	return gradient
end

-- Единая полупрозрачная стеклянная подложка для карточек меню.
local function applyGlassSurface(parent, backgroundTransparency)
	-- UIGradient colors multiply BackgroundColor3, so white is the neutral base tint.
	parent.BackgroundColor3 = Color3.new(1, 1, 1)
	parent.BackgroundTransparency = backgroundTransparency or 0.12
	parent.BorderSizePixel = 0
	local fillGradient = addGradient(parent, Color3.fromHex("#17263B"), Color3.fromHex("#111B2C"), 110)
	local stroke = addOutline(parent, Color3.fromHex("#475569"), 1.2, 0)
	local strokeGradient = addStrokeGradient(
		stroke,
		Color3.fromHex("#475569"),
		Color3.fromHex("#1E293B"),
		0.3,
		0.7,
		90
	)
	return fillGradient, stroke, strokeGradient
end

local function newLabel(parent, name, text, font, color, zIndex)
	local label = Instance.new("TextLabel")
	label.Name = name
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.Font = font
	label.Text = text or ""
	label.TextColor3 = color or Color3.new(1, 1, 1)
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.TextWrapped = false
	label.TextTruncate = Enum.TextTruncate.AtEnd
	label.ZIndex = zIndex or 42
	label.Parent = parent
	return label
end

-- Затемнение и размытие сцены за модальным окном. При открытии весь GUI
-- временно поднимается над игровым HUD, чтобы нижние кнопки не перекрывали окно.
local modalBackdrop = Instance.new("Frame")
modalBackdrop.Name = "ContractsModalBackdrop"
modalBackdrop.Position = UDim2.new(0, 0, 0, 0)
modalBackdrop.Size = UDim2.new(1, 0, 1, 0)
modalBackdrop.BackgroundColor3 = Color3.fromRGB(4, 10, 19)
modalBackdrop.BackgroundTransparency = 1 -- [NO-DIM] затемнение за окном контрактов убрано
modalBackdrop.BorderSizePixel = 0
modalBackdrop.Active = true
modalBackdrop.Visible = false
modalBackdrop.ZIndex = 39
modalBackdrop.Parent = gui

local modalBlur = Lighting:FindFirstChild("ContractsModalBlur")
if not (modalBlur and modalBlur:IsA("BlurEffect")) then
	if modalBlur then modalBlur:Destroy() end
	modalBlur = Instance.new("BlurEffect")
	modalBlur.Name = "ContractsModalBlur"
end
modalBlur.Size = 0
modalBlur.Enabled = false
modalBlur.Parent = Lighting

local modal = Instance.new("Frame")
modal.Name = "ContractsModal"
modal.AnchorPoint = Vector2.new(0.5, 0.5)
-- Keep the custom amber/blue palette; the global Events theme would tint the
-- base almost black and replace this gold border with neon magenta.
modal:SetAttribute("UIThemeStyled", true)
modal.BackgroundColor3 = Color3.new(1, 1, 1)
modal.BackgroundTransparency = 0.02
modal.BorderSizePixel = 0
modal.ClipsDescendants = true
modal.Visible = false
modal.ZIndex = 40
modal.Parent = gui
local modalCorner = addCorner(modal, 16)
local modalStroke = addOutline(modal, Color3.fromHex("#FBBF24"), 2, 0.02)
MobileUI.FitWindow(modal) -- [MOBILE] только Phone/Tablet
MobileUI.FitTexts(modal) -- [MOBILE] только Phone/Tablet (тексты только вниз)
local modalStrokeGradient = addStrokeGradient(
	modalStroke,
	Color3.fromHex("#FBBF24"),
	Color3.fromHex("#78350F"),
	0.02,
	0.12,
	90
)
-- A continuous metallic-gold sweep with a warm ivory highlight; the first and last
-- stops match so the full rotation loops without a visible jump.
modalStrokeGradient.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0.00, Color3.fromHex("#9C6018")),
	ColorSequenceKeypoint.new(0.12, Color3.fromHex("#D9901E")),
	ColorSequenceKeypoint.new(0.26, Color3.fromHex("#F7BC3A")),
	ColorSequenceKeypoint.new(0.36, Color3.fromHex("#FFF2C2")),
	ColorSequenceKeypoint.new(0.44, Color3.fromHex("#FFE28A")),
	ColorSequenceKeypoint.new(0.56, Color3.fromHex("#C88220")),
	ColorSequenceKeypoint.new(0.68, Color3.fromHex("#F3B73C")),
	ColorSequenceKeypoint.new(0.78, Color3.fromHex("#FFF0B6")),
	ColorSequenceKeypoint.new(0.88, Color3.fromHex("#D89024")),
	ColorSequenceKeypoint.new(1.00, Color3.fromHex("#9C6018")),
})
modalStrokeGradient.Transparency = NumberSequence.new({
	NumberSequenceKeypoint.new(0.00, 0.12),
	NumberSequenceKeypoint.new(0.12, 0.04),
	NumberSequenceKeypoint.new(0.26, 0.02),
	NumberSequenceKeypoint.new(0.36, 0.00),
	NumberSequenceKeypoint.new(0.44, 0.02),
	NumberSequenceKeypoint.new(0.56, 0.10),
	NumberSequenceKeypoint.new(0.68, 0.04),
	NumberSequenceKeypoint.new(0.78, 0.00),
	NumberSequenceKeypoint.new(0.88, 0.04),
	NumberSequenceKeypoint.new(1.00, 0.12),
})
modalStrokeGradient.Rotation = 0
local modalBorderShimmer = TweenService:Create(
	modalStrokeGradient,
	TweenInfo.new(8, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, -1, false),
	{ Rotation = 360 }
)
addGradient(modal, Color3.fromHex("#2A4662"), Color3.fromHex("#1D3550"), 110)

-- Световая подложка под контентом (ZIndex 41), карточки и текст остаются выше (42+).
local modalTexture = Instance.new("Frame")
modalTexture.Name = "NightBlueTexture"
modalTexture.Position = UDim2.new(0, 0, 0.206, 0)
modalTexture.Size = UDim2.new(1, 0, 0.794, 0)
modalTexture.BackgroundTransparency = 1
modalTexture.BorderSizePixel = 0
modalTexture.ClipsDescendants = true
modalTexture.Active = false
modalTexture.ZIndex = 41
modalTexture.Parent = modal

for stripeIndex = 1, 7 do
	local stripe = Instance.new("Frame")
	stripe.Name = "BlueFacet" .. tostring(stripeIndex)
	stripe.AnchorPoint = Vector2.new(0.5, 0.5)
	stripe.Position = UDim2.new(-0.13 + stripeIndex * 0.19, 0, 0.52, 0)
	stripe.Size = UDim2.new(0.075, 0, 1.42, 0)
	stripe.Rotation = 17
	stripe.BackgroundColor3 = Color3.fromRGB(103, 151, 190)
	stripe.BackgroundTransparency = 0.975
	stripe.BorderSizePixel = 0
	stripe.ZIndex = 41
	stripe.Active = false
	stripe.Parent = modalTexture
end

local function addAtmosphereGlow(parent, name, position, size, color, backgroundTransparency, zIndex)
	local glow = Instance.new("Frame")
	glow.Name = name
	glow.Position = position
	glow.Size = size
	glow.BackgroundColor3 = color
	glow.BackgroundTransparency = backgroundTransparency
	glow.BorderSizePixel = 0
	glow.Active = false
	glow.ZIndex = zIndex or 41
	glow.Parent = parent
	local glowCorner = Instance.new("UICorner")
	glowCorner.CornerRadius = UDim.new(1, 0)
	glowCorner.Parent = glow
	local fade = Instance.new("UIGradient")
	fade.Rotation = 90
	fade.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.22, 0.54),
		NumberSequenceKeypoint.new(0.5, 0),
		NumberSequenceKeypoint.new(0.78, 0.54),
		NumberSequenceKeypoint.new(1, 1),
	})
	fade.Parent = glow
	return glow
end

-- Тёплое пятно за заголовком ежедневного входа.
local amberDailyGlow = addAtmosphereGlow(
	modalTexture,
	"AmberDailyGlow",
	UDim2.new(0.03, 0, 0.015, 0),
	UDim2.new(0.94, 0, 0.38, 0),
	Color3.fromHex("#F59E0B"),
	0.86
)

-- Холодное бирюзово-голубое пятно за нижней секцией контрактов.
local cyanContractsGlow = addAtmosphereGlow(
	modalTexture,
	"CyanContractsGlow",
	UDim2.new(0.03, 0, 0.57, 0),
	UDim2.new(0.94, 0, 0.40, 0),
	Color3.fromHex("#0EA5E9"),
	0.90
)

-- Компактные bloom-слои усиливают два пятна через полупрозрачные карточки.
-- Они остаются на ZIndex 41: поверх подложки, но ниже карточек и текста.
local amberDailyBloom = addAtmosphereGlow(
	modalTexture,
	"AmberDailyBloom",
	UDim2.new(0.12, 0, 0.055, 0),
	UDim2.new(0.76, 0, 0.30, 0),
	Color3.fromHex("#F59E0B"),
	0.85
)

local cyanContractsBloom = addAtmosphereGlow(
	modalTexture,
	"CyanContractsBloom",
	UDim2.new(0.12, 0, 0.615, 0),
	UDim2.new(0.76, 0, 0.31, 0),
	Color3.fromHex("#0EA5E9"),
	0.84
)

-- Центрируем компактное окно и оставляем свободной зону Roblox CoreGui.
-- На обычном ландшафтном экране окно занимает около 68% ширины; в портрете — 91%.
local function layoutContractsModal()
	local vp = guiArea()
	if vp.X <= 0 or vp.Y <= 0 then return end
	local portrait = vp.X < vp.Y * 0.75
	local widthFraction = portrait and 0.91 or 0.68
	local safeTop = math.max(0, safeTopOffset())
	local panelRatio = 1.145
	local maxW = math.min(980, math.floor(vp.X * widthFraction))
	local usableH = math.max(220, vp.Y - safeTop - 8)
	local maxH = math.min(900, math.floor(usableH * 0.94))
	local w = math.min(maxW, math.floor(maxH * panelRatio))
	local h = math.floor(w / panelRatio)
	local y = math.max(math.floor((vp.Y - h) / 2), math.floor(safeTop + 5))
	if y + h > vp.Y - 4 then y = math.max(math.floor(safeTop + 3), math.floor(vp.Y - h - 4)) end
	modal.Size = UDim2.fromOffset(w, h)
	modal.Position = UDim2.fromOffset(math.floor(vp.X / 2), math.floor(y + h / 2))
end

modal.Size = UDim2.new(0, 560, 0, 490)
layoutContractsModal()
task.defer(function()
	local cam = workspace.CurrentCamera
	if cam then
		cam:GetPropertyChangedSignal("ViewportSize"):Connect(layoutContractsModal)
	end
end)
gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
	layoutEventBanner()
	layoutContractsButton()
	layoutContractsModal()
end)

local headerArt = Instance.new("ImageLabel")
headerArt.Name = "ContractsHeaderArtwork"
headerArt.BackgroundTransparency = 1
headerArt.BorderSizePixel = 0
headerArt.Position = UDim2.new(0, 0, 0, 0)
headerArt.Size = UDim2.new(1, 0, 0.206, 0)
headerArt.ZIndex = 41
headerArt.Parent = modal
setAtlasSprite(headerArt, CONTRACTS_SPRITES.Header)

-- Прозрачная кнопка поверх уже нарисованного крестика в верхнем арте.
local closeModalBtn = Instance.new("TextButton")
closeModalBtn.Name = "CloseContractsModal"
closeModalBtn.AnchorPoint = Vector2.new(0.5, 0.5)
closeModalBtn.Position = UDim2.new(0.899, 0, 0.10, 0)
closeModalBtn.Size = UDim2.new(0.08, 0, 0.09, 0)
closeModalBtn.BackgroundTransparency = 1
closeModalBtn.BorderSizePixel = 0
closeModalBtn.AutoButtonColor = false
-- The header artwork already contains the white close glyph; keep this as a
-- transparent hit target so a second X is not painted over the original.
closeModalBtn.Text = ""
closeModalBtn.TextTransparency = 1
closeModalBtn.ZIndex = 46
closeModalBtn.Parent = modal

local content = Instance.new("Frame")
content.Name = "ContractsModalContent"
content.Position = UDim2.new(0, 0, 0.206, 0)
content.Size = UDim2.new(1, 0, 0.794, 0)
content.BackgroundTransparency = 1
content.BorderSizePixel = 0
content.ZIndex = 41
content.Parent = modal

-- Секция ежедневного входа.
local dailyBlock = Instance.new("Frame")
dailyBlock.Name = "DailyRewardsSection"
dailyBlock.Position = UDim2.new(0.034, 0, 0.0135, 0)
dailyBlock.Size = UDim2.new(0.932, 0, 0.43, 0)
dailyBlock.BackgroundTransparency = 1
dailyBlock.BorderSizePixel = 0
dailyBlock.ZIndex = 42
dailyBlock.Parent = content

local daySectionHeader = newLabel(dailyBlock, "DailySectionTitle", "ДЕНЬ · ЕЖЕДНЕВНЫЙ ВХОД", FONT_BTN, Color3.fromRGB(246, 194, 91), 42)
daySectionHeader.Position = UDim2.new(0.04, 0, 0, 0)
daySectionHeader.Size = UDim2.new(0.55, 0, 0.16, 0)
daySectionHeader.TextStrokeTransparency = 0.75
daySectionHeader.TextStrokeColor3 = Color3.fromRGB(91, 58, 24)

local daySectionDot = Instance.new("Frame")
daySectionDot.Name = "DailySectionDot"
daySectionDot.AnchorPoint = Vector2.new(0, 0.5)
daySectionDot.Position = UDim2.new(0, 0, 0.08, 0)
daySectionDot.Size = UDim2.new(0, 8, 0, 8)
daySectionDot.BackgroundColor3 = Color3.fromRGB(255, 211, 94)
daySectionDot.BorderSizePixel = 0
daySectionDot.ZIndex = 43
daySectionDot.Parent = dailyBlock
addCorner(daySectionDot, 8)
local daySectionDotStroke = addOutline(daySectionDot, Color3.fromRGB(255, 225, 143), 1, 0.15)

local daySectionRule = Instance.new("Frame")
daySectionRule.Name = "DailySectionRule"
daySectionRule.Position = UDim2.new(0.56, 0, 0.077, 0)
daySectionRule.Size = UDim2.new(0.43, 0, 0, 1)
daySectionRule.BackgroundColor3 = Color3.fromRGB(171, 124, 51)
daySectionRule.BackgroundTransparency = 0.25
daySectionRule.BorderSizePixel = 0
daySectionRule.ZIndex = 42
daySectionRule.Parent = dailyBlock

local streakCard = Instance.new("Frame")
streakCard.Name = "DailyRewardCard"
streakCard.Position = UDim2.new(0, 0, 0.17, 0)
streakCard.Size = UDim2.new(1, 0, 0.83, 0)
streakCard.ZIndex = 42
streakCard.Parent = dailyBlock
addCorner(streakCard, 12)
local streakCardGradient, streakCardStroke, streakCardStrokeGradient = applyGlassSurface(streakCard)

-- Place the amber bloom inside the daily glass card: it sits above the card fill and below all UI.
local streakCardAmberGlow = addAtmosphereGlow(
	streakCard,
	"DailyCardAmberGlow",
	UDim2.new(0.025, 0, 0.04, 0),
	UDim2.new(0.86, 0, 0.91, 0),
	Color3.fromHex("#F59E0B"),
	0.70,
	42
)
local streakCardAmberCore = addAtmosphereGlow(
	streakCard,
	"DailyCardAmberCore",
	UDim2.new(0.12, 0, 0.12, 0),
	UDim2.new(0.68, 0, 0.73, 0),
	Color3.fromHex("#FDBA35"),
	0.78,
	42
)

local streakAccent = Instance.new("Frame")
streakAccent.Name = "DailyGoldAccent"
streakAccent.Position = UDim2.new(0, 0, 0.10, 0)
streakAccent.Size = UDim2.new(0, 4, 0.80, 0)
streakAccent.BackgroundColor3 = Color3.fromRGB(255, 200, 74)
streakAccent.BorderSizePixel = 0
streakAccent.ZIndex = 43
streakAccent.Parent = streakCard
addCorner(streakAccent, 4)
addGradient(streakAccent, Color3.fromRGB(255, 226, 131), Color3.fromRGB(214, 135, 36), 90)

local streakInfo = newLabel(streakCard, "DailyRewardStatus", "Награда за день получена", FONT_BOLD, Color3.fromRGB(247, 248, 251), 44)
streakInfo.Position = UDim2.new(0.03, 0, 0.055, 0)
streakInfo.Size = UDim2.new(0.66, 0, 0.145, 0)
streakInfo.RichText = true

local dayTimerLabel = newLabel(streakCard, "NextDayCountdown", "Новый день начнётся через 00:00:00", FONT_MAIN, Color3.fromRGB(185, 198, 215), 44)
-- Сдвиг вверх на 2 px относительно предыдущей позиции по просьбе пользователя.
dayTimerLabel.Position = UDim2.new(0.03, 0, 0.205, -2)
dayTimerLabel.Size = UDim2.new(0.67, 0, 0.12, 0)

local streakRewardPill = Instance.new("Frame")
streakRewardPill.Name = "DailyRewardAmountPill"
streakRewardPill.Position = UDim2.new(0.70, 0, 0.06, 0)
streakRewardPill.Size = UDim2.new(0.27, 0, 0.19, 0)
streakRewardPill.BackgroundColor3 = Color3.fromRGB(34, 49, 68)
streakRewardPill.BackgroundTransparency = 0.24
streakRewardPill.BorderSizePixel = 0
streakRewardPill.ZIndex = 43
streakRewardPill.Parent = streakCard
addCorner(streakRewardPill, 9)
local rewardPillStroke = addOutline(streakRewardPill, Color3.fromRGB(169, 128, 63), 1, 0.05)
addGradient(streakRewardPill, Color3.fromRGB(39, 55, 74), Color3.fromRGB(28, 42, 61), 90)

local streakCashIcon = Instance.new("ImageLabel")
streakCashIcon.Name = "CashIcon"
streakCashIcon.BackgroundTransparency = 1
streakCashIcon.Position = UDim2.new(0.035, 0, 0.16, 0)
streakCashIcon.Size = UDim2.new(0.19, 0, 0.68, 0)
streakCashIcon.ZIndex = 44
streakCashIcon.Parent = streakRewardPill
setAtlasSprite(streakCashIcon, CONTRACTS_SPRITES.CashBundle)

local streakRewardMoney = newLabel(streakRewardPill, "DailyMoneyAmount", "+0$", FONT_BTN, Color3.fromRGB(255, 203, 94), 44)
streakRewardMoney.Position = UDim2.new(0.225, 0, 0.08, 0)
streakRewardMoney.Size = UDim2.new(0.43, 0, 0.84, 0)
streakRewardMoney.TextXAlignment = Enum.TextXAlignment.Center

local rewardDivider = newLabel(streakRewardPill, "RewardDivider", "·", FONT_BOLD, Color3.fromRGB(231, 187, 88), 44)
rewardDivider.Position = UDim2.new(0.655, 0, 0.08, 0)
rewardDivider.Size = UDim2.new(0.08, 0, 0.84, 0)
rewardDivider.TextXAlignment = Enum.TextXAlignment.Center

local streakCrystalIcon = Instance.new("ImageLabel")
streakCrystalIcon.Name = "CrystalIcon"
streakCrystalIcon.BackgroundTransparency = 1
streakCrystalIcon.Position = UDim2.new(0.735, 0, 0.19, 0)
streakCrystalIcon.Size = UDim2.new(0.095, 0, 0.60, 0)
streakCrystalIcon.ZIndex = 44
streakCrystalIcon.Parent = streakRewardPill
setAtlasSprite(streakCrystalIcon, CONTRACTS_SPRITES.Crystal)

local streakRewardCrystals = newLabel(streakRewardPill, "DailyCrystalAmount", "+0", FONT_BTN, Color3.fromRGB(101, 220, 244), 44)
streakRewardCrystals.Position = UDim2.new(0.83, 0, 0.08, 0)
streakRewardCrystals.Size = UDim2.new(0.16, 0, 0.84, 0)
streakRewardCrystals.TextXAlignment = Enum.TextXAlignment.Left

local dayGrid = Instance.new("Frame")
dayGrid.Name = "StreakDays"
dayGrid.Position = UDim2.new(0.025, 0, 0.315, 0)
dayGrid.Size = UDim2.new(0.95, 0, 0.385, 0)
dayGrid.BackgroundTransparency = 1
dayGrid.BorderSizePixel = 0
dayGrid.ZIndex = 43
dayGrid.Parent = streakCard
local dayGridLayout = Instance.new("UIListLayout")
dayGridLayout.FillDirection = Enum.FillDirection.Horizontal
dayGridLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
dayGridLayout.VerticalAlignment = Enum.VerticalAlignment.Center
dayGridLayout.SortOrder = Enum.SortOrder.LayoutOrder
dayGridLayout.Padding = UDim.new(0, 5)
dayGridLayout.Parent = dayGrid

local dayTiles = {}
for dayIndex = 1, 7 do
	local tile = Instance.new("Frame")
	tile.Name = "Day" .. tostring(dayIndex)
	tile.LayoutOrder = dayIndex
	tile.Size = UDim2.new(1 / 7, -5, 1, 0)
	tile.BackgroundColor3 = Color3.fromRGB(35, 54, 77)
	tile.BackgroundTransparency = 0.24
	tile.BorderSizePixel = 0
	tile.ZIndex = 43
	tile.Parent = dayGrid
	addCorner(tile, 9)
	local tileStroke = addOutline(tile, Color3.fromRGB(79, 108, 140), 1.3, 0.02)
	local tileGradient = addGradient(tile, Color3.fromRGB(43, 65, 91), Color3.fromRGB(27, 44, 65), 90)

	local dayName = newLabel(tile, "DayName", "ДЕНЬ " .. tostring(dayIndex), FONT_BTN, Color3.fromRGB(194, 208, 224), 45)
	dayName.Position = UDim2.new(0, 2, 0.04, 0)
	dayName.Size = UDim2.new(1, -4, 0.20, 0)
	dayName.TextXAlignment = Enum.TextXAlignment.Center

	local icon = Instance.new("ImageLabel")
	icon.Name = "RewardIcon"
	icon.BackgroundTransparency = 1
	icon.Position = UDim2.new(0.13, 0, 0.24, 0)
	icon.Size = UDim2.new(0.74, 0, 0.58, 0)
	icon.ZIndex = 45
	icon.Parent = tile

	local check = newLabel(tile, "ClaimedCheck", "✓", FONT_BTN, Color3.fromRGB(90, 220, 135), 46)
	check.Position = UDim2.new(0, 0, 0.30, 0)
	check.Size = UDim2.new(1, 0, 0.43, 0)
	check.TextXAlignment = Enum.TextXAlignment.Center
	check.TextStrokeColor3 = Color3.fromRGB(37, 136, 74)
	check.TextStrokeTransparency = 0.18
	check.Visible = false

	local state = newLabel(tile, "DayState", "", FONT_BTN, Color3.fromRGB(150, 226, 170), 46)
	state.Position = UDim2.new(0, 1, 0.79, 0)
	state.Size = UDim2.new(1, -2, 0.16, 0)
	state.TextXAlignment = Enum.TextXAlignment.Center

	dayTiles[dayIndex] = {
		Frame = tile,
		Stroke = tileStroke,
		Gradient = tileGradient,
		Name = dayName,
		Icon = icon,
		Check = check,
		State = state,
	}
end

local streakBtn = Instance.new("TextButton")
streakBtn.Name = "DailyRewardClaimButton"
streakBtn.Position = UDim2.new(0.03, 0, 0.765, 0)
streakBtn.Size = UDim2.new(0.26, 0, 0.205, 0)
streakBtn.BackgroundColor3 = Color3.fromRGB(41, 154, 79)
streakBtn.BorderSizePixel = 0
streakBtn.AutoButtonColor = false
streakBtn.Font = FONT_BTN
streakBtn.Text = "ПОЛУЧЕНО ✓"
streakBtn.TextColor3 = Color3.fromRGB(244, 255, 245)
streakBtn.TextStrokeColor3 = Color3.fromRGB(25, 91, 50)
streakBtn.TextStrokeTransparency = 0.22
streakBtn.ZIndex = 45
streakBtn.Parent = streakCard
addCorner(streakBtn, 10)
local streakBtnStroke = addOutline(streakBtn, Color3.fromRGB(244, 213, 124), 2, 0.02)
local streakBtnGradient = addGradient(streakBtn, Color3.fromRGB(99, 214, 124), Color3.fromRGB(24, 113, 66), 90)

-- Заголовок и прокручиваемый список ежедневных контрактов.
local contractsSectionHeader = newLabel(content, "ContractsSectionTitle", "КОНТРАКТЫ НА СЕГОДНЯ", FONT_BTN, Color3.fromRGB(102, 218, 241), 42)
contractsSectionHeader.Position = UDim2.new(0.065, 0, 0.456, 0)
contractsSectionHeader.Size = UDim2.new(0.58, 0, 0.06, 0)
contractsSectionHeader.TextStrokeColor3 = Color3.fromRGB(25, 71, 92)
contractsSectionHeader.TextStrokeTransparency = 0.75

local contractsDiamond = Instance.new("Frame")
contractsDiamond.Name = "ContractsTitleDiamond"
contractsDiamond.AnchorPoint = Vector2.new(0.5, 0.5)
contractsDiamond.Position = UDim2.new(0.042, 0, 0.486, 0)
contractsDiamond.Size = UDim2.new(0, 8, 0, 8)
contractsDiamond.Rotation = 45
contractsDiamond.BackgroundColor3 = Color3.fromRGB(79, 216, 239)
contractsDiamond.BorderSizePixel = 0
contractsDiamond.ZIndex = 43
contractsDiamond.Parent = content

local contractCountPill = Instance.new("Frame")
contractCountPill.Name = "ContractsCompletedPill"
contractCountPill.AnchorPoint = Vector2.new(1, 0.5)
contractCountPill.Position = UDim2.new(0.966, 0, 0.486, 0)
contractCountPill.Size = UDim2.new(0.28, 0, 0.052, 0)
contractCountPill.BackgroundColor3 = Color3.fromRGB(93, 220, 240)
contractCountPill.BorderSizePixel = 0
contractCountPill.ZIndex = 43
contractCountPill.Parent = content
addCorner(contractCountPill, 20)
local countPillStroke = addOutline(contractCountPill, Color3.fromRGB(132, 241, 252), 1.2, 0.04)
addGradient(contractCountPill, Color3.fromRGB(127, 239, 248), Color3.fromRGB(57, 192, 220), 90)
local contractCountLabel = newLabel(contractCountPill, "CompletedCount", "0 ИЗ 0 ВЫПОЛНЕНО", FONT_BTN, Color3.fromRGB(7, 52, 68), 44)
contractCountLabel.Position = UDim2.new(0.04, 0, 0, 0)
contractCountLabel.Size = UDim2.new(0.92, 0, 1, 0)
contractCountLabel.TextXAlignment = Enum.TextXAlignment.Center

-- Cyan bloom is a sibling behind the transparent ScrollingFrame; it cannot affect list layout.
local contractsCyanGlow = addAtmosphereGlow(
	content,
	"ContractsSurfaceCyanGlow",
	UDim2.new(0.055, 0, 0.525, 0),
	UDim2.new(0.87, 0, 0.43, 0),
	Color3.fromHex("#0EA5E9"),
	0.70,
	42
)
local contractsCyanCore = addAtmosphereGlow(
	content,
	"ContractsSurfaceCyanCore",
	UDim2.new(0.15, 0, 0.59, 0),
	UDim2.new(0.70, 0, 0.30, 0),
	Color3.fromHex("#38BDF8"),
	0.79,
	42
)

local contractsScroll = Instance.new("ScrollingFrame")
contractsScroll.Name = "ContractsScroll"
contractsScroll.Position = UDim2.new(0.034, 0, 0.516, 0)
contractsScroll.Size = UDim2.new(0.932, 0, 0.463, 0)
contractsScroll.BackgroundColor3 = Color3.fromHex("#141E30")
contractsScroll.BackgroundTransparency = 1
contractsScroll.BorderSizePixel = 0
contractsScroll.ScrollBarThickness = 4
contractsScroll.ScrollBarImageColor3 = Color3.fromHex("#38BDF8")
contractsScroll.ScrollBarImageTransparency = 0
contractsScroll.VerticalScrollBarPosition = Enum.VerticalScrollBarPosition.Right
contractsScroll.VerticalScrollBarInset = Enum.ScrollBarInset.ScrollBar
contractsScroll.ScrollingDirection = Enum.ScrollingDirection.Y
contractsScroll.ElasticBehavior = Enum.ElasticBehavior.WhenScrollable
contractsScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
contractsScroll.ClipsDescendants = true
contractsScroll.ZIndex = 42
contractsScroll.Parent = content
addCorner(contractsScroll, 11)
local contractsScrollStroke = addOutline(contractsScroll, Color3.fromHex("#475569"), 1.2, 0)
local contractsScrollStrokeGradient = addStrokeGradient(
	contractsScrollStroke,
	Color3.fromHex("#475569"),
	Color3.fromHex("#1E293B"),
	0.3,
	0.7,
	90
)

local listPadding = Instance.new("UIPadding")
listPadding.PaddingTop = UDim.new(0, 6)
listPadding.PaddingBottom = UDim.new(0, 7)
listPadding.PaddingLeft = UDim.new(0, 7)
listPadding.PaddingRight = UDim.new(0, 11)
listPadding.Parent = contractsScroll

local contractsLayout = Instance.new("UIListLayout")
contractsLayout.Padding = UDim.new(0, 7)
contractsLayout.SortOrder = Enum.SortOrder.LayoutOrder
contractsLayout.Parent = contractsScroll

local statusLbl = newLabel(content, "ContractsStatus", "", FONT_MAIN, Color3.fromRGB(141, 226, 167), 52)
statusLbl.Position = UDim2.new(0.04, 0, 0.958, 0)
statusLbl.Size = UDim2.new(0.90, 0, 0.035, 0)
statusLbl.TextXAlignment = Enum.TextXAlignment.Left

local nextDaySeconds = 0
local lastSyncClock = os.clock()
local latestSnapshot = nil

local function updateDayTimerLabel(currentDay, rewardMoney, rewardCrystals, claimed)
	local elapsed = math.max(0, os.clock() - lastSyncClock)
	local rem = math.max(0, nextDaySeconds - elapsed)
	if claimed then
		streakInfo.Text = 'Награда за день получена <font color="#62d58d">✓</font>'
	else
		streakInfo.Text = 'Награда доступна!'
	end
	dayTimerLabel.Text = "Новый день начнётся через " .. formatClock(rem)
	streakRewardMoney.Text = string.format("+%d$", math.max(0, math.floor(tonumber(rewardMoney) or 0)))
	streakRewardCrystals.Text = string.format("+%d", math.max(0, math.floor(tonumber(rewardCrystals) or 0)))
end

local function streakSpriteForDay(dayIndex)
	if dayIndex == 6 then return CONTRACTS_SPRITES.CoinStack end
	if dayIndex >= 7 then return CONTRACTS_SPRITES.CoinsCrystal end
	return CONTRACTS_SPRITES.MoneyCrystal
end

local function updateStreakTiles(currentDay, claimedToday)
	currentDay = math.clamp(math.floor(tonumber(currentDay) or 1), 1, 7)
	for dayIndex, tile in ipairs(dayTiles) do
		local isCurrent = dayIndex == currentDay
		local isCollected = dayIndex < currentDay or (isCurrent and claimedToday == true)
		tile.Name.Text = "ДЕНЬ " .. tostring(dayIndex)
		tile.Check.Visible = isCollected
		tile.Icon.Visible = not isCollected
		tile.State.Visible = isCollected
		tile.State.Text = isCollected and "ПОЛУЧЕНО" or ""
		if isCollected then
			tile.Gradient.Color = ColorSequence.new(Color3.fromRGB(46, 103, 70), Color3.fromRGB(26, 60, 52))
			tile.Stroke.Color = isCurrent and Color3.fromRGB(227, 188, 84) or Color3.fromRGB(76, 181, 111)
			tile.Name.TextColor3 = isCurrent and Color3.fromRGB(255, 222, 143) or Color3.fromRGB(154, 225, 171)
			tile.State.TextColor3 = Color3.fromRGB(147, 222, 164)
		else
			setAtlasSprite(tile.Icon, streakSpriteForDay(dayIndex))
			if isCurrent then
				tile.Gradient.Color = ColorSequence.new(Color3.fromRGB(103, 78, 41), Color3.fromRGB(37, 53, 74))
				tile.Stroke.Color = Color3.fromRGB(226, 184, 77)
				tile.Name.TextColor3 = Color3.fromRGB(255, 225, 145)
			else
				tile.Gradient.Color = ColorSequence.new(Color3.fromRGB(42, 64, 89), Color3.fromRGB(25, 43, 64))
				tile.Stroke.Color = Color3.fromRGB(77, 106, 139)
				tile.Name.TextColor3 = Color3.fromRGB(190, 207, 225)
			end
		end
	end
end

local function escapeRichText(value)
	return tostring(value or "")
		:gsub("&", "&amp;")
		:gsub("<", "&lt;")
		:gsub(">", "&gt;")
		:gsub('"', "&quot;")
end

-- Градиент отдельно от текста: UIGradient на TextButton затемняет и надпись.
local function polishClaimButton(button, gradient, outline)
	local face = Instance.new("Frame")
	face.Name = "ClaimButtonFace"
	face.Position = UDim2.fromOffset(2, 2)
	face.Size = UDim2.new(1, -4, 1, -4)
	face.BackgroundColor3 = Color3.new(1, 1, 1)
	face.BorderSizePixel = 0 face.Active = false face.ZIndex = button.ZIndex + 1 face.Parent = button
	addCorner(face, 8)
	gradient.Parent = face
	local shine = Instance.new("Frame")
	shine.Name = "ClaimButtonShine" shine.Position = UDim2.fromOffset(7, 3)
	shine.Size = UDim2.new(1, -14, 0, 2) shine.BackgroundColor3 = Color3.new(1, 1, 1)
	shine.BackgroundTransparency = .65 shine.BorderSizePixel = 0 shine.Active = false
	shine.ZIndex = button.ZIndex + 2 shine.Parent = face addCorner(shine, 2)
	local label = Instance.new("TextLabel")
	label.Name = "ClaimButtonLabel" label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1 label.BorderSizePixel = 0 label.Active = false
	label.TextXAlignment = Enum.TextXAlignment.Center label.TextYAlignment = Enum.TextYAlignment.Center
	label.ZIndex = button.ZIndex + 3 label.Parent = button
	local function syncLabel()
		label.Text = button.Text label.Font = button.Font label.TextSize = button.TextSize
		label.TextColor3 = button.TextColor3 label.TextStrokeColor3 = button.TextStrokeColor3
		label.TextStrokeTransparency = button.TextStrokeTransparency
	end
	for _, property in ipairs({"Text", "Font", "TextSize", "TextColor3", "TextStrokeColor3", "TextStrokeTransparency"}) do
		button:GetPropertyChangedSignal(property):Connect(syncLabel)
	end
	button.TextTransparency = 1
	syncLabel()
	local size = Instance.new("UIScale") size.Name = "ClaimHoverScale" size.Parent = button
	local hovered = false
	local function animate(target, edgeAlpha, shineAlpha)
		TweenService:Create(size, TweenInfo.new(.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {Scale = target}):Play()
		TweenService:Create(outline, TweenInfo.new(.14), {Transparency = edgeAlpha}):Play()
		TweenService:Create(shine, TweenInfo.new(.14), {BackgroundTransparency = shineAlpha}):Play()
	end
	button.MouseEnter:Connect(function()
		hovered = true
		if button.Active then animate(1.035, 0, .25) end
	end)
	button.MouseLeave:Connect(function()
		hovered = false animate(1, .02, .65)
	end)
	button.MouseButton1Down:Connect(function()
		if button.Active then animate(.97, .05, .4) end
	end)
	button.MouseButton1Up:Connect(function()
		if button.Active then animate(hovered and 1.035 or 1, hovered and 0 or .02, hovered and .25 or .65) end
	end)
	button:GetPropertyChangedSignal("Active"):Connect(function()
		if not button.Active then animate(1, .02, .65) end
	end)
end

polishClaimButton(streakBtn, streakBtnGradient, streakBtnStroke)
MobileUI.TouchTarget(streakBtn, 44) -- [MOBILE] только Phone/Tablet

local function setStatusButton(button, outline, gradient, state, scale)
	if state == "claimed" then
		button.Text = "ЗАБРАНО ✓"
		button.Active = false
		button.AutoButtonColor = false
		button.BackgroundColor3 = Color3.fromRGB(36, 109, 67)
		outline.Color = Color3.fromRGB(244, 211, 120)
		gradient.Color = ColorSequence.new(Color3.fromRGB(103, 218, 129), Color3.fromRGB(26, 111, 66))
		button.TextColor3 = Color3.fromRGB(242, 255, 243)
		button.TextStrokeColor3 = Color3.fromRGB(25, 93, 53)
	elseif state == "ready" then
		button.Text = "ЗАБРАТЬ"
		button.Active = true
		button.AutoButtonColor = false
		button.BackgroundColor3 = Color3.fromRGB(180, 125, 39)
		outline.Color = Color3.fromRGB(250, 222, 145)
		gradient.Color = ColorSequence.new(Color3.fromRGB(255, 213, 102), Color3.fromRGB(133, 83, 28))
		button.TextColor3 = Color3.fromRGB(255, 246, 218)
		button.TextStrokeColor3 = Color3.fromRGB(100, 63, 24)
	else
		button.Text = "В ПРОЦЕССЕ"
		button.Active = false
		button.AutoButtonColor = false
		button.BackgroundColor3 = Color3.fromRGB(29, 111, 166)
		outline.Color = Color3.fromRGB(160, 216, 242)
		gradient.Color = ColorSequence.new(Color3.fromRGB(83, 194, 237), Color3.fromRGB(17, 83, 139))
		button.TextColor3 = Color3.fromRGB(242, 251, 255)
		button.TextStrokeColor3 = Color3.fromRGB(12, 69, 115)
	end
	button.TextStrokeTransparency = 0.3
	button.TextSize = math.max(9, math.floor(11 * scale))
end

local function renderSnapshot(snap)
	if not snap or not snap.Success then return end
	latestSnapshot = snap
	local scale = math.clamp(modal.AbsoluteSize.X / 560, 0.65, 1.6)

	local day = math.clamp(math.floor(tonumber(snap.StreakDay) or 1), 1, 7)
	local sMoney = tonumber(snap.StreakRewardMoney) or 0
	local sCrystals = tonumber(snap.StreakRewardCrystals) or 0
	local claimedToday = snap.StreakClaimedToday == true
	nextDaySeconds = tonumber(snap.SecondsToNextDay) or 0
	lastSyncClock = os.clock()
	updateDayTimerLabel(day, sMoney, sCrystals, claimedToday)
	updateStreakTiles(day, claimedToday)

	if claimedToday then
		streakBtn.Text = "ПОЛУЧЕНО ✓"
		streakBtn.Active = false
		streakBtn.BackgroundColor3 = Color3.fromRGB(47, 151, 79)
		streakBtnGradient.Color = ColorSequence.new(Color3.fromRGB(103, 218, 129), Color3.fromRGB(26, 111, 66))
	else
		streakBtn.Text = "ЗАБРАТЬ"
		streakBtn.Active = true
		streakBtn.BackgroundColor3 = Color3.fromRGB(46, 160, 80)
		streakBtnGradient.Color = ColorSequence.new(Color3.fromRGB(106, 223, 132), Color3.fromRGB(24, 111, 65))
	end
	streakBtn.TextSize = math.max(10, math.floor(13 * scale))

	local allContracts = snap.Contracts or {}
	local totalContracts = #allContracts
	local completedContracts = 0
	for _, contract in ipairs(allContracts) do
		local progress = tonumber(contract.Progress) or 0
		local target = math.max(1, tonumber(contract.Target) or 1)
		if contract.Claimed or progress >= target then
			completedContracts += 1
		end
	end
	contractCountLabel.Text = string.format("%d ИЗ %d ВЫПОЛНЕНО", completedContracts, totalContracts)

	for _, child in ipairs(contractsScroll:GetChildren()) do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end

	local rowHeight = math.max(58, math.floor(74 * scale))
	local gap = math.max(5, math.floor(7 * scale))
	contractsLayout.Padding = UDim.new(0, gap)
	listPadding.PaddingTop = UDim.new(0, math.floor(6 * scale))
	listPadding.PaddingBottom = UDim.new(0, math.floor(7 * scale))
	listPadding.PaddingLeft = UDim.new(0, math.floor(7 * scale))
	listPadding.PaddingRight = UDim.new(0, math.floor(11 * scale))

	for index, contract in ipairs(allContracts) do
		local progress = math.max(0, tonumber(contract.Progress) or 0)
		local target = math.max(1, tonumber(contract.Target) or 1)
		local ratio = math.clamp(progress / target, 0, 1)
		local isClaimed = contract.Claimed == true
		local isReady = not isClaimed and progress >= target

		local row = Instance.new("Frame")
		row.Name = "ContractRow"
		row.LayoutOrder = index
		row.Size = UDim2.new(1, -math.floor(5 * scale), 0, rowHeight)
		row.ZIndex = 44
		row.Parent = contractsScroll
		addCorner(row, math.floor(11 * scale))
		local rowGlassGradient, rowGlassStroke, rowGlassStrokeGradient = applyGlassSurface(row, 0.24)

		local accent = Instance.new("Frame")
		accent.Name = "StatusAccent"
		accent.Position = UDim2.new(0, 0, 0.12, 0)
		accent.Size = UDim2.new(0, math.max(3, math.floor(4 * scale)), 0.76, 0)
		accent.BackgroundColor3 = isClaimed and Color3.fromRGB(95, 224, 133) or Color3.fromRGB(94, 204, 231)
		accent.BorderSizePixel = 0
		accent.ZIndex = 45
		accent.Parent = row
		addCorner(accent, math.floor(4 * scale))
		addGradient(accent, accent.BackgroundColor3, isClaimed and Color3.fromRGB(45, 166, 96) or Color3.fromRGB(49, 149, 195), 90)

		local title = newLabel(row, "ContractTitle", "", FONT_BTN, Color3.fromRGB(247, 249, 253), 46)
		title.Position = UDim2.new(0.035, 0, 0.08, 0)
		title.Size = UDim2.new(0.69, 0, 0.25, 0)
		title.TextSize = math.max(11, math.floor(14 * scale))
		title.RichText = true
		title.Text = string.format("%s  <font color=\"#bac6d6\">%d / %d</font>", escapeRichText(contract.Title), progress, target)

		local desc = newLabel(row, "ContractDescription", tostring(contract.Description or ""), FONT_MAIN, Color3.fromRGB(174, 190, 211), 46)
		desc.Position = UDim2.new(0.035, 0, 0.34, 0)
		desc.Size = UDim2.new(0.69, 0, 0.19, 0)
		desc.TextSize = math.max(9, math.floor(11 * scale))

		local rewardLine = Instance.new("Frame")
		rewardLine.Name = "RewardLine"
		rewardLine.Position = UDim2.new(0.035, 0, 0.55, 0)
		rewardLine.Size = UDim2.new(0.68, 0, 0.22, 0)
		rewardLine.BackgroundTransparency = 1
		rewardLine.BorderSizePixel = 0
		rewardLine.ZIndex = 46
		rewardLine.Parent = row
		local rewardLayout = Instance.new("UIListLayout")
		rewardLayout.FillDirection = Enum.FillDirection.Horizontal
		rewardLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
		rewardLayout.VerticalAlignment = Enum.VerticalAlignment.Center
		rewardLayout.Padding = UDim.new(0, math.max(2, math.floor(3 * scale)))
		rewardLayout.Parent = rewardLine

		local rew = newLabel(rewardLine, "ContractReward", "", FONT_BTN, Color3.fromRGB(101, 214, 238), 47)
		rew.Size = UDim2.new(0, 0, 1, 0)
		rew.AutomaticSize = Enum.AutomaticSize.X
		rew.TextSize = math.max(9, math.floor(11 * scale))
		rew.RichText = true
		rew.Text = string.format('Награда: <font color="#67dc8e">+%d$</font> · <font color="#71dff1">+%d</font>', tonumber(contract.RewardMoney) or 0, tonumber(contract.RewardCrystals) or 0)

		local rewardGem = Instance.new("ImageLabel")
		rewardGem.Name = "RewardCrystalIcon"
		rewardGem.BackgroundTransparency = 1
		rewardGem.Size = UDim2.new(0, math.max(10, math.floor(14 * scale)), 0, math.max(12, math.floor(16 * scale)))
		rewardGem.ZIndex = 47
		rewardGem.Parent = rewardLine
		setAtlasSprite(rewardGem, CONTRACTS_SPRITES.Crystal)

		local progressTrack = Instance.new("Frame")
		progressTrack.Name = "ProgressTrack"
		progressTrack.Position = UDim2.new(0.035, 0, 1, -math.floor(10 * scale))
		progressTrack.Size = UDim2.new(0.70, 0, 0, math.max(4, math.floor(5 * scale)))
		progressTrack.BackgroundColor3 = Color3.fromRGB(9, 20, 34)
		progressTrack.BorderSizePixel = 0
		progressTrack.ZIndex = 46
		progressTrack.Parent = row
		addCorner(progressTrack, math.floor(6 * scale))

		local progressFill = Instance.new("Frame")
		progressFill.Name = "ProgressFill"
		progressFill.Size = UDim2.new(ratio, 0, 1, 0)
		progressFill.BackgroundColor3 = isClaimed and Color3.fromRGB(99, 222, 122) or Color3.fromRGB(73, 196, 224)
		progressFill.BorderSizePixel = 0
		progressFill.ZIndex = 47
		progressFill.Parent = progressTrack
		addCorner(progressFill, math.floor(6 * scale))
		addGradient(progressFill, isClaimed and Color3.fromRGB(131, 242, 135) or Color3.fromRGB(101, 227, 244), isClaimed and Color3.fromRGB(58, 196, 101) or Color3.fromRGB(43, 158, 202), 0)

		local claimBtn = Instance.new("TextButton")
		claimBtn.Name = "ContractStatusButton"
		claimBtn.AnchorPoint = Vector2.new(1, 0.5)
		claimBtn.Position = UDim2.new(0.975, 0, 0.50, 0)
		claimBtn.Size = UDim2.new(0.235, 0, 0.52, 0)
		claimBtn.BorderSizePixel = 0
		claimBtn.AutoButtonColor = false
		claimBtn.Font = FONT_BTN
		claimBtn.TextColor3 = Color3.new(1, 1, 1)
		claimBtn.ZIndex = 47
		claimBtn.Parent = row
		addCorner(claimBtn, math.floor(10 * scale))
		local claimStroke = addOutline(claimBtn, Color3.fromRGB(244, 211, 120), 2 * scale, 0.02)
		local claimGradient = addGradient(claimBtn, Color3.fromRGB(103, 218, 129), Color3.fromRGB(26, 111, 66), 90)
		polishClaimButton(claimBtn, claimGradient, claimStroke)

		if isClaimed then
			setStatusButton(claimBtn, claimStroke, claimGradient, "claimed", scale)
		elseif isReady then
			setStatusButton(claimBtn, claimStroke, claimGradient, "ready", scale)
			local contractId = contract.Id
			claimBtn.Activated:Connect(function()
				claimBtn.Active = false
				local res = invokeEngagement("ClaimContract", contractId)
				if res and res.Message then statusLbl.Text = res.Message end
				renderSnapshot(res)
			end)
		else
			setStatusButton(claimBtn, claimStroke, claimGradient, "progress", scale)
		end
	end

	task.defer(function()
		local totalH = contractsLayout.AbsoluteContentSize.Y + math.floor(14 * scale)
		contractsScroll.CanvasSize = UDim2.new(0, 0, 0, totalH)
	end)
end

local function applyModalScale()
	local scale = math.clamp(modal.AbsoluteSize.X / 560, 0.65, 1.6)
	modalCorner.CornerRadius = UDim.new(0, 16)
	modalStroke.Thickness = 2
	daySectionHeader.TextSize = math.max(10, math.floor(14 * scale))
	daySectionDot.Size = UDim2.new(0, math.max(6, math.floor(8 * scale)), 0, math.max(6, math.floor(8 * scale)))
	daySectionDotStroke.Thickness = math.max(1, scale)
	streakCardStroke.Thickness = 1.2
	streakInfo.TextSize = math.max(10, math.floor(14 * scale))
	dayTimerLabel.TextSize = math.max(9, math.floor(12 * scale))
	rewardPillStroke.Thickness = math.max(1, scale)
	streakRewardMoney.TextSize = math.max(9, math.floor(11 * scale))
	streakRewardCrystals.TextSize = math.max(9, math.floor(11 * scale))
	streakBtnStroke.Thickness = 2 * scale
	streakBtn.TextSize = math.max(9, math.floor(13 * scale))
	for _, tile in ipairs(dayTiles) do
		tile.Stroke.Thickness = 1.25 * scale
		tile.Name.TextSize = math.max(6, math.floor(9 * scale))
		tile.Check.TextSize = math.max(13, math.floor(22 * scale))
		tile.State.TextSize = math.max(5, math.floor(7 * scale))
	end
	contractsSectionHeader.TextSize = math.max(10, math.floor(14 * scale))
	countPillStroke.Thickness = 1.1 * scale
	contractCountLabel.TextSize = math.max(7, math.floor(10 * scale))
	contractsScrollStroke.Thickness = 1.2
	contractsScroll.ScrollBarThickness = 4
	local rowHeight = math.max(58, math.floor(74 * scale))
	for _, child in ipairs(contractsScroll:GetChildren()) do
		if child:IsA("Frame") and child.Name == "ContractRow" then
			child.Size = UDim2.new(1, -math.floor(5 * scale), 0, rowHeight)
			local title = child:FindFirstChild("ContractTitle")
			local desc = child:FindFirstChild("ContractDescription")
			local rewardLine = child:FindFirstChild("RewardLine")
			local claimBtn = child:FindFirstChild("ContractStatusButton")
			if title then title.TextSize = math.max(11, math.floor(14 * scale)) end
			if desc then desc.TextSize = math.max(9, math.floor(11 * scale)) end
			if rewardLine then
				local reward = rewardLine:FindFirstChild("ContractReward")
				local gem = rewardLine:FindFirstChild("RewardCrystalIcon")
				if reward then reward.TextSize = math.max(9, math.floor(11 * scale)) end
				if gem then gem.Size = UDim2.new(0, math.max(10, math.floor(14 * scale)), 0, math.max(12, math.floor(16 * scale))) end
			end
			if claimBtn then claimBtn.TextSize = math.max(9, math.floor(11 * scale)) end
		end
	end
	if latestSnapshot then
		local day = math.clamp(math.floor(tonumber(latestSnapshot.StreakDay) or 1), 1, 7)
		updateStreakTiles(day, latestSnapshot.StreakClaimedToday == true)
	end
end

contractsLayout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(function()
	local scale = math.clamp(modal.AbsoluteSize.X / 560, 0.65, 1.6)
	contractsScroll.CanvasSize = UDim2.new(0, 0, 0, contractsLayout.AbsoluteContentSize.Y + math.floor(14 * scale))
end)
modal:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
	task.defer(applyModalScale)
end)
task.defer(applyModalScale)


local function setContractsModalOpen(isOpen)
	modal.Visible = isOpen
	modalBackdrop.Visible = isOpen
	if isOpen then
		-- Case HUD/boosts live in DisplayOrder 40 and were drawing over this
		-- DisplayOrder 35 window. Raise this layer only while the modal is open.
		gui.DisplayOrder = 200
		modalBlur.Enabled = false -- [NO-DIM] блюр за модалкой полностью убран
		modalBlur.Size = 0 -- [NO-DIM]
		modalBorderShimmer:Play()
		setContractsButtonReady(false)
		statusLbl.Text = ""
		renderSnapshot(invokeEngagement("Get"))
	else
		modalBorderShimmer:Pause()
		modalBlur.Size = 0
		modalBlur.Enabled = false
		gui.DisplayOrder = 35
	end
end

do
	local oldB = playerGui:FindFirstChild("OpenContractsModalBindable")
	if oldB then oldB:Destroy() end
	local openBind = Instance.new("BindableEvent")
	openBind.Name = "OpenContractsModalBindable"
	openBind.Parent = playerGui
	openBind.Event:Connect(function()
		setContractsModalOpen(true)
	end)
end

openContractsBtn.Activated:Connect(function()
	setContractsModalOpen(not modal.Visible)
end)

closeModalBtn.Activated:Connect(function()
	setContractsModalOpen(false)
end)

streakBtn.Activated:Connect(function()
	if not streakBtn.Active then return end
	streakBtn.Active = false
	local res = invokeEngagement("ClaimStreak")
	if res and res.Message then
		statusLbl.Text = res.Message
	end
	renderSnapshot(res)
end)

-- Dedicated top-layer alert: a shop overlay (DisplayOrder 60) must not hide
-- the purchase confirmation while the player is buying the server boost.
local alertGui = Instance.new("ScreenGui")
alertGui.Name = "LiveEngagementAnnouncementGui"
alertGui.ResetOnSpawn = false
alertGui.IgnoreGuiInset = gui.IgnoreGuiInset
alertGui.DisplayOrder = 80
alertGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
alertGui.Parent = playerGui

-- Уведомление сервера: компактная карточка, адаптированная к серверным бустам и обычным объявлениям.
local serverAlert = Instance.new("Frame")
serverAlert.Name = "ServerAnnouncement"
serverAlert.AnchorPoint = Vector2.new(0.5, 0)
serverAlert.Position = UDim2.new(0.5, 0, 0, safeTopOffset())
serverAlert.Size = UDim2.new(0, 650, 0, 96)
serverAlert.BackgroundColor3 = Color3.fromRGB(42, 31, 61)
serverAlert.BackgroundTransparency = 0.18
serverAlert.BorderSizePixel = 0
serverAlert.Visible = false
serverAlert.ZIndex = 70
serverAlert.ClipsDescendants = true
serverAlert.Parent = alertGui
Instance.new("UICorner", serverAlert).CornerRadius = UDim.new(0, 17)

local alertGradient = Instance.new("UIGradient")
alertGradient.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(48, 32, 72)),
	ColorSequenceKeypoint.new(0.55, Color3.fromRGB(39, 45, 72)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(30, 55, 72)),
})
alertGradient.Rotation = 0
alertGradient.Parent = serverAlert

local alertStroke = Instance.new("UIStroke")
alertStroke.Color = Color3.fromRGB(255, 205, 95)
alertStroke.Thickness = 1.3
alertStroke.Transparency = 0.12
alertStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
alertStroke.Parent = serverAlert

local alertAccent = Instance.new("Frame")
alertAccent.Name = "AccentLine"
alertAccent.Position = UDim2.fromOffset(0, 15)
alertAccent.Size = UDim2.new(0, 3, 1, -30)
alertAccent.BackgroundColor3 = Color3.fromRGB(255, 205, 95)
alertAccent.BorderSizePixel = 0
alertAccent.ZIndex = 71
alertAccent.Parent = serverAlert
Instance.new("UICorner", alertAccent).CornerRadius = UDim.new(1, 0)

local alertIcon = Instance.new("Frame")
alertIcon.Name = "IconBadge"
alertIcon.AnchorPoint = Vector2.new(0, 0.5)
alertIcon.Position = UDim2.new(0, 16, 0.5, 0)
alertIcon.Size = UDim2.fromOffset(48, 48)
alertIcon.BackgroundColor3 = Color3.fromRGB(47, 35, 75)
alertIcon.BorderSizePixel = 0
alertIcon.ZIndex = 71
alertIcon.Parent = serverAlert
Instance.new("UICorner", alertIcon).CornerRadius = UDim.new(0, 15)
local alertIconStroke = Instance.new("UIStroke")
alertIconStroke.Color = Color3.fromRGB(181, 145, 255)
alertIconStroke.Thickness = 1
alertIconStroke.Transparency = 0.52
alertIconStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
alertIconStroke.Parent = alertIcon

local alertIconGlyph = Instance.new("TextLabel")
alertIconGlyph.Name = "Glyph"
alertIconGlyph.Size = UDim2.fromScale(1, 1)
alertIconGlyph.BackgroundTransparency = 1
alertIconGlyph.Font = Enum.Font.GothamBlack
alertIconGlyph.Text = "⚡"
alertIconGlyph.TextSize = 25
alertIconGlyph.TextColor3 = Color3.fromRGB(255, 211, 110)
alertIconGlyph.TextStrokeTransparency = 1
alertIconGlyph.ZIndex = 72
alertIconGlyph.Parent = alertIcon

local alertTitle = Instance.new("TextLabel")
alertTitle.Name = "Eyebrow"
alertTitle.Position = UDim2.fromOffset(76, 13)
alertTitle.Size = UDim2.new(1, -164, 0, 15)
alertTitle.BackgroundTransparency = 1
alertTitle.Font = FONT_BOLD
alertTitle.TextSize = 10
alertTitle.TextColor3 = Color3.fromRGB(255, 211, 110)
alertTitle.TextXAlignment = Enum.TextXAlignment.Left
alertTitle.TextYAlignment = Enum.TextYAlignment.Center
alertTitle.TextWrapped = false
alertTitle.TextTruncate = Enum.TextTruncate.AtEnd
alertTitle.TextStrokeTransparency = 1
alertTitle.Text = "СЕРВЕРНЫЙ БУСТ · АКТИВЕН"
alertTitle.ZIndex = 72
alertTitle.Parent = serverAlert

local alertStatusDot = Instance.new("Frame")
alertStatusDot.Name = "ActiveStatusDot"
alertStatusDot.Size = UDim2.fromOffset(6, 6)
alertStatusDot.BackgroundColor3 = Color3.fromRGB(104, 227, 162)
alertStatusDot.BorderSizePixel = 0
alertStatusDot.ZIndex = 73
alertStatusDot.Parent = serverAlert
Instance.new("UICorner", alertStatusDot).CornerRadius = UDim.new(1, 0)
local alertStatusGlow = Instance.new("UIStroke")
alertStatusGlow.Color = Color3.fromRGB(104, 227, 162)
alertStatusGlow.Thickness = 1
alertStatusGlow.Transparency = 0.45
alertStatusGlow.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
alertStatusGlow.Parent = alertStatusDot

local alertBody = Instance.new("TextLabel")
alertBody.Name = "Message"
alertBody.Position = UDim2.fromOffset(76, 32)
alertBody.Size = UDim2.new(1, -164, 0, 31)
alertBody.BackgroundTransparency = 1
alertBody.Font = FONT_BOLD
alertBody.TextSize = 15
alertBody.TextWrapped = true
alertBody.TextXAlignment = Enum.TextXAlignment.Left
alertBody.TextYAlignment = Enum.TextYAlignment.Center
alertBody.TextColor3 = Color3.fromRGB(246, 247, 255)
alertBody.TextStrokeTransparency = 1
alertBody.Text = ""
alertBody.ZIndex = 72
alertBody.Parent = serverAlert

local alertSub = Instance.new("TextLabel")
alertSub.Name = "Subtitle"
alertSub.Position = UDim2.fromOffset(76, 65)
alertSub.Size = UDim2.new(1, -164, 0, 14)
alertSub.BackgroundTransparency = 1
alertSub.Font = FONT_BOLD
alertSub.TextSize = 10
alertSub.TextColor3 = Color3.fromRGB(174, 184, 210)
alertSub.TextXAlignment = Enum.TextXAlignment.Left
alertSub.TextYAlignment = Enum.TextYAlignment.Center
alertSub.TextWrapped = false
alertSub.TextTruncate = Enum.TextTruncate.AtEnd
alertSub.TextStrokeTransparency = 1
alertSub.Text = ""
alertSub.ZIndex = 72
alertSub.Parent = serverAlert

local alertBadge = Instance.new("Frame")
alertBadge.Name = "MultiplierBadge"
alertBadge.AnchorPoint = Vector2.new(1, 0.5)
alertBadge.Position = UDim2.new(1, -16, 0.5, 0)
alertBadge.Size = UDim2.fromOffset(56, 56)
alertBadge.BackgroundColor3 = Color3.fromRGB(53, 43, 67)
alertBadge.BackgroundTransparency = 0.12
alertBadge.BorderSizePixel = 0
alertBadge.ZIndex = 71
alertBadge.Parent = serverAlert
Instance.new("UICorner", alertBadge).CornerRadius = UDim.new(0, 16)
local alertBadgeStroke = Instance.new("UIStroke")
alertBadgeStroke.Color = Color3.fromRGB(255, 211, 110)
alertBadgeStroke.Thickness = 1
alertBadgeStroke.Transparency = 0.46
alertBadgeStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
alertBadgeStroke.Parent = alertBadge

local alertBadgeValue = Instance.new("TextLabel")
alertBadgeValue.Name = "Value"
alertBadgeValue.Position = UDim2.new(0, 2, 0, 7)
alertBadgeValue.Size = UDim2.new(1, -4, 0, 25)
alertBadgeValue.BackgroundTransparency = 1
alertBadgeValue.Font = Enum.Font.GothamBlack
alertBadgeValue.Text = "×2"
alertBadgeValue.TextSize = 21
alertBadgeValue.TextColor3 = Color3.fromRGB(255, 218, 134)
alertBadgeValue.TextStrokeTransparency = 1
alertBadgeValue.ZIndex = 72
alertBadgeValue.Parent = alertBadge

local alertBadgeCaption = Instance.new("TextLabel")
alertBadgeCaption.Name = "Caption"
alertBadgeCaption.Position = UDim2.new(0, 2, 0, 33)
alertBadgeCaption.Size = UDim2.new(1, -4, 0, 12)
alertBadgeCaption.BackgroundTransparency = 1
alertBadgeCaption.Font = FONT_BOLD
alertBadgeCaption.Text = "УДАЧА"
alertBadgeCaption.TextSize = 8
alertBadgeCaption.TextColor3 = Color3.fromRGB(205, 209, 225)
alertBadgeCaption.TextStrokeTransparency = 1
alertBadgeCaption.ZIndex = 72
alertBadgeCaption.Parent = alertBadge

local alertProgressBack = Instance.new("Frame")
alertProgressBack.Name = "ProgressBack"
alertProgressBack.Position = UDim2.new(0, 16, 1, -4)
alertProgressBack.Size = UDim2.new(1, -32, 0, 2)
alertProgressBack.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
alertProgressBack.BackgroundTransparency = 0.88
alertProgressBack.BorderSizePixel = 0
alertProgressBack.ZIndex = 73
alertProgressBack.Parent = serverAlert
Instance.new("UICorner", alertProgressBack).CornerRadius = UDim.new(1, 0)
local alertProgressFill = Instance.new("Frame")
alertProgressFill.Name = "ProgressFill"
alertProgressFill.Size = UDim2.fromScale(1, 1)
alertProgressFill.BackgroundColor3 = Color3.fromRGB(255, 211, 110)
alertProgressFill.BorderSizePixel = 0
alertProgressFill.ZIndex = 74
alertProgressFill.Parent = alertProgressBack
Instance.new("UICorner", alertProgressFill).CornerRadius = UDim.new(1, 0)
local alertProgressGradient = Instance.new("UIGradient")
alertProgressGradient.Color = ColorSequence.new(Color3.fromRGB(255, 211, 110), Color3.fromRGB(174, 137, 255))
alertProgressGradient.Parent = alertProgressFill

local function layoutServerAlert()
	local cam = workspace.CurrentCamera
	if not cam then return end
	local vp = cam.ViewportSize
	if vp.X <= 0 or vp.Y <= 0 then return end
	local width = math.min(650, math.floor(vp.X * 0.94))
	local compact = width < 440
	local height = compact and 88 or 96
	local iconSize = compact and 38 or 48
	local contentLeft = compact and 61 or 76
	local badgeSize = compact and 44 or 56
	local rightInset = compact and 12 or 16
	local contentRight = badgeSize + rightInset + (compact and 13 or 16)
	local contentWidth = math.max(90, width - contentLeft - contentRight)

	serverAlert.Size = UDim2.new(0, width, 0, height)
	serverAlert.Position = UDim2.new(0.5, 0, 0, safeTopOffset())
	alertAccent.Position = UDim2.fromOffset(0, 13)
	alertAccent.Size = UDim2.new(0, 3, 1, -26)
	alertIcon.Position = UDim2.new(0, compact and 12 or 16, 0.5, 0)
	alertIcon.Size = UDim2.fromOffset(iconSize, iconSize)
	alertStatusDot.Position = UDim2.fromOffset(contentLeft, 15)
	alertTitle.Position = UDim2.fromOffset(contentLeft + 11, 11)
	alertTitle.Size = UDim2.new(0, math.max(40, contentWidth - 11), 0, compact and 13 or 15)
	alertTitle.TextSize = compact and 8 or 10
	alertStatusDot.Size = UDim2.fromOffset(compact and 5 or 6, compact and 5 or 6)
	alertBody.Position = UDim2.fromOffset(contentLeft, compact and 28 or 31)
	alertBody.Size = UDim2.new(0, contentWidth, 0, compact and 31 or 33)
	alertBody.TextSize = compact and 12 or 15
	alertSub.Position = UDim2.fromOffset(contentLeft, compact and 61 or 65)
	alertSub.Size = UDim2.new(0, contentWidth, 0, 13)
	alertSub.TextSize = compact and 8 or 10
	alertBadge.Position = UDim2.new(1, -rightInset, 0.5, 0)
	alertBadge.Size = UDim2.fromOffset(badgeSize, badgeSize)
	alertProgressBack.Position = UDim2.new(0, compact and 10 or 16, 1, -4)
	alertProgressBack.Size = UDim2.new(1, -(compact and 20 or 32), 0, 2)
end

layoutServerAlert()
task.defer(function()
	local cam = workspace.CurrentCamera
	if cam then cam:GetPropertyChangedSignal("ViewportSize"):Connect(layoutServerAlert) end
end)
workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
	if workspace.CurrentCamera then
		workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(layoutServerAlert)
		layoutServerAlert()
	end
end)

local alertHideToken = 0
local alertProgressTween
local alertEntranceTween
local function showAnnouncement(data)
	if typeof(data) ~= "table" then return end
	local message = tostring(data.Text or "")
	if message == "" then return end

	local normalizedMessage = string.lower(message)
	local hasLuck = string.find(normalizedMessage, "удач", 1, true) ~= nil
	local hasServer = string.find(normalizedMessage, "сервер", 1, true) ~= nil
	local isServerLuckBoost = hasLuck and hasServer
		and (normalizedMessage:match("x%s*(%d+)") ~= nil or normalizedMessage:match("×%s*(%d+)") ~= nil)

	if isServerLuckBoost then
		alertTitle.Text = "СЕРВЕРНЫЙ БУСТ · АКТИВЕН"
		alertStatusDot.BackgroundColor3 = Color3.fromRGB(104, 227, 162)
		alertStatusGlow.Color = Color3.fromRGB(104, 227, 162)
		local sender, minutes = message:match("^(.-)%s+добавил ещё%s+(%d+)%s+минут")
		if sender and minutes then
			alertBody.Text = sender .. " добавил ещё " .. minutes .. " минут"
			alertSub.Text = "Удача сервера продлена"
		else
			local startingSender = message:match("^(.-)%s+включил удачу")
			if startingSender then
				alertBody.Text = startingSender .. " включил серверный буст"
				alertSub.Text = "Удача сервера активирована"
			else
				alertBody.Text = message
				alertSub.Text = "Удача сервера продлена"
			end
		end
		local multiplier = normalizedMessage:match("x%s*(%d+)") or normalizedMessage:match("×%s*(%d+)") or "2"
		alertBadgeValue.Text = "×" .. multiplier
		alertBadgeCaption.Text = "УДАЧА"
		alertIconGlyph.Text = "⚡"
		alertIconGlyph.TextColor3 = Color3.fromRGB(255, 211, 110)
		alertIcon.BackgroundColor3 = Color3.fromRGB(47, 35, 75)
		alertIconStroke.Color = Color3.fromRGB(181, 145, 255)
		alertBadge.BackgroundColor3 = Color3.fromRGB(53, 43, 67)
		alertBadgeStroke.Color = Color3.fromRGB(255, 211, 110)
		alertSub.TextColor3 = Color3.fromRGB(174, 184, 210)
	else
		alertTitle.Text = tostring(data.Title or "СЕРВЕРНОЕ СООБЩЕНИЕ")
		alertStatusDot.BackgroundColor3 = Color3.fromRGB(115, 195, 255)
		alertStatusGlow.Color = Color3.fromRGB(115, 195, 255)
		alertBody.Text = message
		alertSub.Text = "Объявление сервера"
		alertBadgeValue.Text = "!"
		alertBadgeCaption.Text = "СЕРВЕР"
		alertIconGlyph.Text = "📢"
		alertIconGlyph.TextColor3 = Color3.fromRGB(255, 211, 110)
		alertIcon.BackgroundColor3 = Color3.fromRGB(34, 49, 76)
		alertIconStroke.Color = Color3.fromRGB(115, 195, 255)
		alertBadge.BackgroundColor3 = Color3.fromRGB(36, 47, 65)
		alertBadgeStroke.Color = Color3.fromRGB(115, 195, 255)
		alertSub.TextColor3 = Color3.fromRGB(174, 184, 210)
	end

	-- Any large server announcement temporarily takes the event banner's slot,
	-- so two messages never compete for the same top-center area. The latest
	-- overlapping announcement restores the persistent event ticker on expiry.
	if not eventBannerHiddenForAnnouncement then
		eventBannerHiddenForAnnouncement = true
		updateEventBannerVisibility()
	end

	layoutServerAlert()
	alertHideToken += 1
	local myToken = alertHideToken
	local dur = math.clamp(tonumber(data.Duration) or 10, 3, 60)
	if alertProgressTween then alertProgressTween:Cancel() end
	alertProgressFill.Size = UDim2.fromScale(1, 1)
	alertProgressTween = TweenService:Create(alertProgressFill, TweenInfo.new(dur, Enum.EasingStyle.Linear), {
		Size = UDim2.new(0, 0, 1, 0),
	})
	alertProgressTween:Play()

	if alertEntranceTween then alertEntranceTween:Cancel() end
	local targetPosition = UDim2.new(0.5, 0, 0, safeTopOffset())
	serverAlert.Position = UDim2.new(targetPosition.X.Scale, targetPosition.X.Offset, targetPosition.Y.Scale, targetPosition.Y.Offset - 8)
	serverAlert.BackgroundTransparency = 0.32
	serverAlert.Visible = true
	alertEntranceTween = TweenService:Create(serverAlert, TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Position = targetPosition,
		BackgroundTransparency = 0.18,
	})
	alertEntranceTween:Play()

	task.delay(dur, function()
		if alertHideToken == myToken then
			serverAlert.Visible = false
			if alertProgressTween then alertProgressTween:Cancel() end
			if eventBannerHiddenForAnnouncement then
				eventBannerHiddenForAnnouncement = false
				updateEventBannerVisibility()
			end
		end
	end)
end


-- Окно живого голосования
local pollBox = Instance.new("Frame")
pollBox.Name = "LivePollBox"
pollBox.Position = UDim2.new(0, 18, 0, 108)
pollBox.Size = UDim2.new(0, 290, 0, 210)
pollBox.BackgroundColor3 = Color3.fromRGB(18, 22, 34)
pollBox.BackgroundTransparency = GLASS
pollBox.BorderSizePixel = 0
pollBox.Visible = false
pollBox.ZIndex = 65
pollBox.Parent = gui
Instance.new("UICorner", pollBox).CornerRadius = UDim.new(0, 12)
local pollStroke = Instance.new("UIStroke")
pollStroke.Color = Color3.fromRGB(115, 195, 255)
pollStroke.Thickness = 1.8
pollStroke.Parent = pollBox

local pollHeader = Instance.new("TextLabel")
pollHeader.Size = UDim2.new(1, -20, 0, 20)
pollHeader.Position = UDim2.new(0, 10, 0, 6)
pollHeader.BackgroundTransparency = 1
pollHeader.Font = FONT_BOLD
pollHeader.TextSize = 11
pollHeader.TextXAlignment = Enum.TextXAlignment.Left
pollHeader.TextColor3 = Color3.fromRGB(115, 215, 255)
pollHeader.Text = "🗳 ГОЛОСОВАНИЕ СЕРВЕРА"
pollHeader.ZIndex = 66
pollHeader.Parent = pollBox

local pollQuestion = Instance.new("TextLabel")
pollQuestion.Size = UDim2.new(1, -20, 0, 36)
pollQuestion.Position = UDim2.new(0, 10, 0, 26)
pollQuestion.BackgroundTransparency = 1
pollQuestion.Font = FONT_BOLD
pollQuestion.TextSize = 13
pollQuestion.TextWrapped = true
pollQuestion.TextXAlignment = Enum.TextXAlignment.Left
pollQuestion.TextColor3 = Color3.fromRGB(255, 255, 255)
pollQuestion.Text = ""
pollQuestion.ZIndex = 66
pollQuestion.Parent = pollBox

local pollOptionsHolder = Instance.new("Frame")
pollOptionsHolder.Size = UDim2.new(1, -20, 0, 136)
pollOptionsHolder.Position = UDim2.new(0, 10, 0, 66)
pollOptionsHolder.BackgroundTransparency = 1
pollOptionsHolder.ZIndex = 66
pollOptionsHolder.Parent = pollBox

Instance.new("UIListLayout", pollOptionsHolder).Padding = UDim.new(0, 6)

local activePoll = nil
local votedPollId = nil
local votedOptionIdx = nil

local function updatePollTimerLabel(now)
	if not activePoll or typeof(activePoll) ~= "table" then return end
	local endsAt = tonumber(activePoll.EndsAt) or 0
	local rem = math.max(0, endsAt - now)
	pollHeader.Text = string.format("🗳 ГОЛОСОВАНИЕ СЕРВЕРА (%s)", formatShortClock(rem))
	if rem <= 0 then
		activePoll = nil
		pollBox.Visible = false
	end
end

local function renderPoll(poll)
	if typeof(poll) ~= "table" or (tonumber(poll.EndsAt) or 0) <= os.time() then
		activePoll = nil
		pollBox.Visible = false
		return
	end
	activePoll = poll
	pollBox.Visible = true
	updatePollTimerLabel(os.time())
	pollQuestion.Text = tostring(poll.Question or "")

	for _, c in ipairs(pollOptionsHolder:GetChildren()) do
		if c:IsA("GuiObject") then c:Destroy() end
	end

	local totalVotes = 0
	for _, v in ipairs(poll.Votes or {}) do
		totalVotes += math.max(0, tonumber(v) or 0)
	end

	local options = poll.Options or {}
	pollBox.Size = UDim2.new(0, 290, 0, 76 + #options * 34)

	for i, optText in ipairs(options) do
		local count = math.max(0, tonumber((poll.Votes or {})[i]) or 0)
		local pct = totalVotes > 0 and math.floor((count / totalVotes) * 100 + 0.5) or 0
		local isMine = (votedPollId == poll.Id and votedOptionIdx == i)

		local btn = Instance.new("TextButton")
		btn.Size = UDim2.new(1, 0, 0, 28)
		btn.BackgroundColor3 = isMine and Color3.fromRGB(46, 155, 95) or Color3.fromRGB(30, 37, 54)
		btn.BorderSizePixel = 0
		btn.Font = FONT_BOLD
		btn.TextSize = 12
		btn.TextColor3 = Color3.new(1, 1, 1)
		btn.Text = string.format("%s — %d (%d%%)", tostring(optText), count, pct)
		btn.ZIndex = 67
		btn.Parent = pollOptionsHolder
		Instance.new("UICorner", btn).CornerRadius = UDim.new(0, 7)

		btn.Activated:Connect(function()
			if votedPollId == poll.Id then return end
			votedPollId = poll.Id
			votedOptionIdx = i
			firePollVote(poll.Id, i)
			poll.Votes[i] = count + 1
			renderPoll(poll)
		end)
	end
end


-- ═══════════════════════════════════════════════════════════════════════════
--  📡  ВИДЖЕТ «АКТИВНОЕ НА СЕРВЕРЕ» (слева под голосованием, над HUD баланса)
--  Показывает все активные эффекты сервера/админа с серверным таймером.
-- ═══════════════════════════════════════════════════════════════════════════
local getSyncedServerNow, layoutActiveEffectsPanel, refreshActiveEffectsPanel
do
	getSyncedServerNow = function()
		local ok, t = pcall(function()
			return workspace:GetServerTimeNow()
		end)
		if ok and typeof(t) == "number" and t > 0 then
			return math.floor(t)
		end
		return os.time()
	end

	local function formatEffectRemaining(sec)
		sec = math.max(0, math.floor(tonumber(sec) or 0))
		if sec >= 3600 then
			local h = math.floor(sec / 3600)
			local m = math.floor((sec % 3600) / 60)
			return string.format("%dч %02dм", h, m)
		end
		local m = math.floor(sec / 60)
		local s = sec % 60
		return string.format("%02d:%02d", m, s)
	end

	local function formatMultShort(val)
		local n = tonumber(val) or 1
		if math.abs(n - math.floor(n + 0.5)) < 0.05 then
			return "×" .. tostring(math.floor(n + 0.5))
		end
		return string.format("×%.1f", n):gsub("%.0$", "")
	end

	local EFFECTS_Z = 30
	local effectsPanel = Instance.new("Frame")
	effectsPanel.Name = "LiveActiveEffectsPanel"
	effectsPanel.Position = UDim2.new(0, 18, 0, 128)
	effectsPanel.Size = UDim2.new(0, 272, 0, 64)
	effectsPanel.BackgroundColor3 = Color3.fromRGB(16, 22, 34)
	effectsPanel.BackgroundTransparency = GLASS
	effectsPanel.BorderSizePixel = 0
	effectsPanel.Visible = false
	effectsPanel.ZIndex = EFFECTS_Z
	effectsPanel.Parent = gui
	Instance.new("UICorner", effectsPanel).CornerRadius = UDim.new(0, 12)
	local effectsStroke = Instance.new("UIStroke")
	effectsStroke.Color = Color3.fromRGB(88, 166, 255)
	effectsStroke.Thickness = 1.4
	effectsStroke.Transparency = 0.25
	effectsStroke.Parent = effectsPanel

	local effectsHeader = Instance.new("TextLabel")
	effectsHeader.Name = "Header"
	effectsHeader.Size = UDim2.new(1, -46, 0, 20)
	effectsHeader.Position = UDim2.new(0, 10, 0, 5)
	effectsHeader.BackgroundTransparency = 1
	effectsHeader.Font = FONT_BOLD
	effectsHeader.TextSize = 10
	effectsHeader.TextXAlignment = Enum.TextXAlignment.Left
	effectsHeader.TextColor3 = Color3.fromRGB(130, 205, 255)
	effectsHeader.Text = "АКТИВНОЕ НА СЕРВЕРЕ"
	effectsHeader.ZIndex = EFFECTS_Z + 1
	effectsHeader.Parent = effectsPanel

	local effectsCountBadge = Instance.new("TextLabel")
	effectsCountBadge.Name = "CountBadge"
	effectsCountBadge.AnchorPoint = Vector2.new(1, 0)
	effectsCountBadge.Size = UDim2.new(0, 24, 0, 16)
	effectsCountBadge.Position = UDim2.new(1, -8, 0, 7)
	effectsCountBadge.BackgroundColor3 = Color3.fromRGB(38, 62, 98)
	effectsCountBadge.BackgroundTransparency = 0.2
	effectsCountBadge.BorderSizePixel = 0
	effectsCountBadge.Font = FONT_BOLD
	effectsCountBadge.TextSize = 10
	effectsCountBadge.TextColor3 = Color3.fromRGB(220, 240, 255)
	effectsCountBadge.Text = "0"
	effectsCountBadge.ZIndex = EFFECTS_Z + 1
	effectsCountBadge.Parent = effectsPanel
	Instance.new("UICorner", effectsCountBadge).CornerRadius = UDim.new(1, 0)

	local effectsDivider = Instance.new("Frame")
	effectsDivider.Size = UDim2.new(1, -18, 0, 1)
	effectsDivider.Position = UDim2.new(0, 9, 0, 26)
	effectsDivider.BackgroundColor3 = Color3.fromRGB(115, 165, 230)
	effectsDivider.BackgroundTransparency = 0.65
	effectsDivider.BorderSizePixel = 0
	effectsDivider.ZIndex = EFFECTS_Z + 1
	effectsDivider.Parent = effectsPanel

	local effectsScroll = Instance.new("ScrollingFrame")
	effectsScroll.Name = "EffectsList"
	effectsScroll.Position = UDim2.new(0, 8, 0, 31)
	effectsScroll.Size = UDim2.new(1, -16, 1, -37)
	effectsScroll.BackgroundTransparency = 1
	effectsScroll.BorderSizePixel = 0
	effectsScroll.ScrollBarThickness = 3
	effectsScroll.ScrollBarImageColor3 = Color3.fromRGB(115, 185, 255)
	effectsScroll.ScrollBarImageTransparency = 0.35
	effectsScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
	effectsScroll.AutomaticCanvasSize = Enum.AutomaticSize.None
	effectsScroll.ScrollingDirection = Enum.ScrollingDirection.Y
	effectsScroll.ZIndex = EFFECTS_Z + 1
	effectsScroll.Parent = effectsPanel

	local effectsListLayout = Instance.new("UIListLayout")
	effectsListLayout.SortOrder = Enum.SortOrder.LayoutOrder
	effectsListLayout.Padding = UDim.new(0, 4)
	effectsListLayout.Parent = effectsScroll

	local effectsRowPool = {}
	local lastEffectsCount = 0

	local function getEffectRow(idx)
		local row = effectsRowPool[idx]
		if row then return row end

		local frame = Instance.new("Frame")
		frame.Name = "EffectRow_" .. tostring(idx)
		frame.Size = UDim2.new(1, -4, 0, 24)
		frame.BackgroundColor3 = Color3.fromRGB(24, 33, 50)
		frame.BackgroundTransparency = 0.32
		frame.BorderSizePixel = 0
		frame.LayoutOrder = idx
		frame.Visible = false
		frame.ZIndex = EFFECTS_Z + 2
		frame.Parent = effectsScroll
		Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 7)

		local bar = Instance.new("Frame")
		bar.Name = "AccentBar"
		bar.Size = UDim2.new(0, 3, 1, -8)
		bar.Position = UDim2.new(0, 4, 0, 4)
		bar.BackgroundColor3 = Color3.fromRGB(96, 200, 255)
		bar.BorderSizePixel = 0
		bar.ZIndex = EFFECTS_Z + 3
		bar.Parent = frame
		Instance.new("UICorner", bar).CornerRadius = UDim.new(1, 0)

		local nameLbl = Instance.new("TextLabel")
		nameLbl.Name = "Title"
		nameLbl.Position = UDim2.new(0, 12, 0, 0)
		nameLbl.Size = UDim2.new(1, -84, 1, 0)
		nameLbl.BackgroundTransparency = 1
		nameLbl.Font = FONT_BOLD
		nameLbl.TextSize = 11
		nameLbl.TextXAlignment = Enum.TextXAlignment.Left
		nameLbl.TextTruncate = Enum.TextTruncate.AtEnd
		nameLbl.TextColor3 = Color3.fromRGB(240, 246, 255)
		nameLbl.Text = ""
		nameLbl.ZIndex = EFFECTS_Z + 3
		nameLbl.Parent = frame

		local rightLbl = Instance.new("TextLabel")
		rightLbl.Name = "Timer"
		rightLbl.AnchorPoint = Vector2.new(1, 0)
		rightLbl.Position = UDim2.new(1, -7, 0, 0)
		rightLbl.Size = UDim2.new(0, 68, 1, 0)
		rightLbl.BackgroundTransparency = 1
		rightLbl.Font = FONT_BOLD
		rightLbl.TextSize = 11
		rightLbl.TextXAlignment = Enum.TextXAlignment.Right
		rightLbl.TextColor3 = Color3.fromRGB(145, 232, 255)
		rightLbl.Text = ""
		rightLbl.ZIndex = EFFECTS_Z + 3
		rightLbl.Parent = frame

		row = { Frame = frame, Bar = bar, Name = nameLbl, Right = rightLbl }
		effectsRowPool[idx] = row
		return row
	end

	local cachedStatsHud = nil
	local cachedBoostContainer = nil

	local function getLeftBottomHudTopY(vpH)
		local guiTop = gui.AbsolutePosition.Y
		local topY = vpH - 208

		if not (cachedStatsHud and cachedStatsHud.Parent) then
			cachedStatsHud = playerGui:FindFirstChild("PlayerStatsHud", true)
		end
		if cachedStatsHud and cachedStatsHud.Visible and cachedStatsHud.AbsoluteSize.Y > 10 then
			local cand = cachedStatsHud.AbsolutePosition.Y - guiTop
			if cand > 80 and cand < topY then
				topY = cand
			end
		end

		-- Если карточки бустов стоят НАД PlayerStatsHud (на узких экранах) — не залезаем и на них
		if not (cachedBoostContainer and cachedBoostContainer.Parent) then
			cachedBoostContainer = playerGui:FindFirstChild("BoostCardsContainer", true)
		end
		if cachedBoostContainer and cachedBoostContainer.Visible and cachedBoostContainer.AbsoluteSize.Y > 10 then
			local boostLeft = cachedBoostContainer.AbsolutePosition.X - gui.AbsolutePosition.X
			if boostLeft < 280 then
				local cand = cachedBoostContainer.AbsolutePosition.Y - guiTop
				if cand > 80 and cand < topY then
					topY = cand
				end
			end
		end

		return topY
	end

	layoutActiveEffectsPanel = function()
		if lastEffectsCount <= 0 then
			effectsPanel.Visible = false
			return
		end

		local cam = workspace.CurrentCamera
		local vp = (cam and cam.ViewportSize) or Vector2.new(1280, 720)
		local guiSize = gui.AbsoluteSize
		local vpW = (guiSize.X > 0) and guiSize.X or vp.X
		local vpH = (guiSize.Y > 0) and guiSize.Y or vp.Y
		local guiTop = gui.AbsolutePosition.Y

		local topY = 128
		if openContractsBtn and openContractsBtn.Parent and openContractsBtn.AbsoluteSize.Y > 0 then
			local btnBottom = (openContractsBtn.AbsolutePosition.Y + openContractsBtn.AbsoluteSize.Y) - guiTop
			if btnBottom + 8 > topY then
				topY = math.floor(btnBottom + 8)
			end
		end
		if pollBox and pollBox.Visible and pollBox.AbsoluteSize.Y > 0 then
			local pollBottom = (pollBox.AbsolutePosition.Y + pollBox.AbsoluteSize.Y) - guiTop
			if pollBottom + 10 > topY then
				topY = math.floor(pollBottom + 10)
			end
		end

		local hudTopY = getLeftBottomHudTopY(vpH)
		local maxAvailH = math.floor(hudTopY - topY - 12)
		if maxAvailH < 56 then
			effectsPanel.Visible = false
			return
		end

		local panelW = math.clamp(math.floor(vpW * 0.34), 196, 272)
		local rowH, rowGap = 24, 4
		local contentH = lastEffectsCount * rowH + math.max(0, lastEffectsCount - 1) * rowGap
		local desiredH = 31 + contentH + 6
		local panelH = math.min(desiredH, math.min(206, maxAvailH))

		effectsPanel.Position = UDim2.new(0, 18, 0, topY)
		effectsPanel.Size = UDim2.new(0, panelW, 0, panelH)
		effectsScroll.CanvasSize = UDim2.new(0, 0, 0, contentH)
		effectsPanel.Visible = true
	end

	local function collectActiveServerEffects(now)
		local entries = {}

		-- 1. Активный серверный ивент
		local evName = tostring(ReplicatedStorage:GetAttribute("ActiveLiveEventName") or "")
		local evEnds = tonumber(ReplicatedStorage:GetAttribute("ActiveLiveEventEndsAt")) or 0
		local evActive = (evName ~= "" and evEnds > now)
		if evActive then
			table.insert(entries, {
				Title = evName,
				Right = formatEffectRemaining(evEnds - now),
				Color = Color3.fromRGB(250, 204, 21),
			})
		end

		-- 2. Скидка на кейсы (от активного ивента)
		local disc = tonumber(ReplicatedStorage:GetAttribute("ActiveCaseDiscount")) or 0
		if evActive and disc > 0 then
			table.insert(entries, {
				Title = string.format("Скидка на кейсы: −%d%%", math.floor(disc * 100 + 0.5)),
				Right = formatEffectRemaining(evEnds - now),
				Color = Color3.fromRGB(74, 222, 128),
			})
		end

		-- 3. Множитель кликов (от активного ивента)
		local clickMult = tonumber(ReplicatedStorage:GetAttribute("ActiveClickMultiplier")) or 1
		if evActive and clickMult > 1.01 then
			table.insert(entries, {
				Title = "Доход кликов: " .. formatMultShort(clickMult),
				Right = formatEffectRemaining(evEnds - now),
				Color = Color3.fromRGB(251, 191, 36),
			})
		end

		-- 3b. Бонусы новых лайв-ивентов (значения публикует сервер)
		local sellMult = tonumber(ReplicatedStorage:GetAttribute("ActiveSellMultiplier")) or 1
		if evActive and sellMult > 1.01 then
			table.insert(entries, {
				Title = "Продажа дропа: " .. formatMultShort(sellMult),
				Right = formatEffectRemaining(evEnds - now),
				Color = Color3.fromRGB(110, 230, 200),
			})
		end
		local crystalBonus = math.floor(tonumber(ReplicatedStorage:GetAttribute("ActiveCrystalBonus")) or 0)
		if evActive and crystalBonus > 0 then
			table.insert(entries, {
				Title = string.format("+%d кристаллов за открытие", crystalBonus),
				Right = formatEffectRemaining(evEnds - now),
				Color = Color3.fromRGB(150, 200, 255),
			})
		end
		local doubleStepChance = tonumber(ReplicatedStorage:GetAttribute("ActiveUpgradeDoubleStepChance")) or 0
		if evActive and doubleStepChance > 0 then
			table.insert(entries, {
				Title = string.format("Двойной апгрейд: %d%%", math.floor(doubleStepChance * 100 + 0.5)),
				Right = formatEffectRemaining(evEnds - now),
				Color = Color3.fromRGB(230, 110, 150),
			})
		end
		local extraDropChance = tonumber(ReplicatedStorage:GetAttribute("ActiveExtraDropChance")) or 0
		if evActive and extraDropChance > 0 then
			table.insert(entries, {
				Title = string.format("Бонусный дроп: %d%%", math.floor(extraDropChance * 100 + 0.5)),
				Right = formatEffectRemaining(evEnds - now),
				Color = Color3.fromRGB(140, 230, 140),
			})
		end

		-- 4. Глобальная удача (админ)
		local gLuck = tonumber(ReplicatedStorage:GetAttribute("GlobalLuckBoost")) or 1
		local gLuckEnds = tonumber(ReplicatedStorage:GetAttribute("GlobalLuckBoostEndsAt")) or 0
		if gLuck > 1.01 and gLuckEnds > now then
			table.insert(entries, {
				Title = "Удача всем: " .. formatMultShort(gLuck),
				Right = formatEffectRemaining(gLuckEnds - now),
				Color = Color3.fromRGB(74, 222, 128),
			})
		end

		-- 5. Удача самого ивента (если выше базовой без учёта админ-буста)
		local totalSrvLuck = tonumber(ReplicatedStorage:GetAttribute("ServerLuckMultiplier")) or 1
		local activeAdminLuck = (gLuck > 1.01 and gLuckEnds > now) and gLuck or 1
		local evLuckOnly = totalSrvLuck / math.max(1, activeAdminLuck)
		if evActive and evLuckOnly > 1.01 then
			table.insert(entries, {
				Title = "Удача ивента: " .. formatMultShort(evLuckOnly),
				Right = formatEffectRemaining(evEnds - now),
				Color = Color3.fromRGB(134, 239, 172),
			})
		end

		-- 6. Буст мутаций (отдельно админский ивентовый, с фоллбэком на общий атрибут)
		local rawAdminMut = ReplicatedStorage:GetAttribute("AdminMutationBoost")
		local totalMut = tonumber(ReplicatedStorage:GetAttribute("GlobalMutationBoost")) or 1
		local totalMutEnds = tonumber(ReplicatedStorage:GetAttribute("GlobalMutationBoostEndsAt")) or 0
		if rawAdminMut ~= nil then
			local adminMut = tonumber(rawAdminMut) or 1
			local adminMutEnds = tonumber(ReplicatedStorage:GetAttribute("AdminMutationBoostEndsAt")) or 0
			if adminMut > 1.01 and adminMutEnds > now then
				table.insert(entries, {
					Title = "Мутации (админ): " .. formatMultShort(adminMut),
					Right = formatEffectRemaining(adminMutEnds - now),
					Color = Color3.fromRGB(192, 132, 252),
				})
			end
			local activeAdminMut = (adminMut > 1.01 and adminMutEnds > now) and adminMut or 1
			local evMutOnly = totalMut / math.max(1, activeAdminMut)
			if evActive and evMutOnly > 1.01 then
				table.insert(entries, {
					Title = "Мутации ивента: " .. formatMultShort(evMutOnly),
					Right = formatEffectRemaining(evEnds - now),
					Color = Color3.fromRGB(216, 180, 254),
				})
			end
		elseif totalMut > 1.01 and totalMutEnds > now then
			table.insert(entries, {
				Title = "Мутации: " .. formatMultShort(totalMut),
				Right = formatEffectRemaining(totalMutEnds - now),
				Color = Color3.fromRGB(192, 132, 252),
			})
		end

		-- 7. Серверный буст удачи из магазина (CaseServer)
		local shopLuckMult = tonumber(ReplicatedStorage:GetAttribute("ShopServerLuckX2Multiplier")) or 1
		local shopLuckEnds = tonumber(ReplicatedStorage:GetAttribute("ShopServerLuckX2EndAt")) or 0
		if shopLuckMult > 1.01 and shopLuckEnds > now then
			table.insert(entries, {
				Title = "Сервер буст: " .. formatMultShort(shopLuckMult),
				Right = formatEffectRemaining(shopLuckEnds - now),
				Color = Color3.fromRGB(56, 189, 248),
			})
		end

		-- 7b. Мега-мутации сервера x2 из магазина (CaseServer)
		local shopMutMult = tonumber(ReplicatedStorage:GetAttribute("ShopServerMutX2Multiplier")) or 1
		local shopMutEnds = tonumber(ReplicatedStorage:GetAttribute("ShopServerMutX2EndAt")) or 0
		if shopMutMult > 1.01 and shopMutEnds > now then
			table.insert(entries, {
				Title = "Мега-мутации: " .. formatMultShort(shopMutMult),
				Right = formatEffectRemaining(shopMutEnds - now),
				Color = Color3.fromRGB(244, 114, 182),
			})
		end

		-- 8. Быстрый прокрут кейсов по таймеру
		local fastEnds = tonumber(ReplicatedStorage:GetAttribute("FastSpinEndsAt")) or 0
		local fastMult = tonumber(ReplicatedStorage:GetAttribute("FastSpinMultiplier")) or 1
		if fastEnds > now and fastMult > 1.01 then
			table.insert(entries, {
				Title = "Быстрый прокрут: " .. formatMultShort(fastMult),
				Right = formatEffectRemaining(fastEnds - now),
				Color = Color3.fromRGB(34, 211, 238),
			})
		end

		-- 9. Изменённый лимит одновременного открытия кейсов (без таймера — явный статус)
		local maxOpen = tonumber(ReplicatedStorage:GetAttribute("MaxCaseOpenCount"))
		if maxOpen and maxOpen >= 1 and math.floor(maxOpen) ~= 3 then
			local clamped = math.clamp(math.floor(maxOpen), 1, 10)
			table.insert(entries, {
				Title = "Открытие кейсов",
				Right = "Лимит: ×" .. tostring(clamped),
				Color = Color3.fromRGB(252, 211, 77),
			})
		end

		return entries
	end

	refreshActiveEffectsPanel = function(nowOpt)
		local now = nowOpt or getSyncedServerNow()
		local entries = collectActiveServerEffects(now)
		lastEffectsCount = #entries
		effectsCountBadge.Text = tostring(#entries)

		for i, entry in ipairs(entries) do
			local row = getEffectRow(i)
			row.Bar.BackgroundColor3 = entry.Color
			row.Name.Text = entry.Title
			row.Right.Text = entry.Right
			row.Right.TextColor3 = entry.Color:Lerp(Color3.new(1, 1, 1), 0.35)
			row.Frame.Visible = true
		end
		for i = #entries + 1, #effectsRowPool do
			effectsRowPool[i].Frame.Visible = false
		end

		layoutActiveEffectsPanel()
	end

	local EFFECT_SYNC_ATTRS = {
		"ActiveLiveEventId",
		"ActiveLiveEventName",
		"ActiveLiveEventEndsAt",
		"ActiveCaseDiscount",
		"ActiveClickMultiplier",
		"ServerLuckMultiplier",
		"GlobalLuckBoost",
		"GlobalLuckBoostEndsAt",
		"GlobalMutationBoost",
		"GlobalMutationBoostEndsAt",
		"AdminMutationBoost",
		"AdminMutationBoostEndsAt",
		"ShopServerLuckX2Multiplier",
		"ShopServerLuckX2EndAt",
		"ShopServerMutX2Multiplier",
		"ShopServerMutX2EndAt",
		"FastSpinEndsAt",
		"FastSpinMultiplier",
		"MaxCaseOpenCount",
	}
	for _, attrName in ipairs(EFFECT_SYNC_ATTRS) do
		ReplicatedStorage:GetAttributeChangedSignal(attrName):Connect(function()
			refreshActiveEffectsPanel()
		end)
	end

	pollBox:GetPropertyChangedSignal("Visible"):Connect(layoutActiveEffectsPanel)
	pollBox:GetPropertyChangedSignal("AbsoluteSize"):Connect(layoutActiveEffectsPanel)
	pollBox:GetPropertyChangedSignal("AbsolutePosition"):Connect(layoutActiveEffectsPanel)
	if openContractsBtn then
		openContractsBtn:GetPropertyChangedSignal("AbsoluteSize"):Connect(layoutActiveEffectsPanel)
		openContractsBtn:GetPropertyChangedSignal("AbsolutePosition"):Connect(layoutActiveEffectsPanel)
	end
	do
		local cam = workspace.CurrentCamera
		if cam then
			cam:GetPropertyChangedSignal("ViewportSize"):Connect(layoutActiveEffectsPanel)
		end
	end
	task.defer(refreshActiveEffectsPanel)
end

-- ═══════════════════════════════════════════════════════════════════════════
--  🎬  ВИЗУАЛЬНЫЕ ФИШКИ ИВЕНТОВ
--  У каждого ивента — свой мир-эффект, который включается на время ивента.
--  Всё на клиенте (Lighting, частицы в камере) — сервер не трогаем.
-- ═══════════════════════════════════════════════════════════════════════════
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local EventFx = {}
do
	local LocalPlayer = player
	local cam = Workspace.CurrentCamera

	-- ─── Слои Lighting (создаём один раз, дальше только твиним) ───────────
	local colorCorrection = Lighting:FindFirstChild("EventFxColor")
	if not colorCorrection then
		colorCorrection = Instance.new("ColorCorrectionEffect")
		colorCorrection.Name = "EventFxColor"
		colorCorrection.Parent = Lighting
	end
	local bloomF = MobileUI.IsMobile() and 0.6 or 1
	local bloomFS = MobileUI.IsMobile() and 0.85 or 1 -- [MOBILE] только Phone/Tablet (мягче Bloom на мобильных)
	local bloom = Lighting:FindFirstChild("EventFxBloom")
	if not bloom then
		bloom = Instance.new("BloomEffect")
		bloom.Name = "EventFxBloom"
		bloom.Intensity = 0.4 * bloomF
		bloom.Size = math.floor(24 * bloomFS)
		bloom.Threshold = 1.1
		bloom.Parent = Lighting
	end
	local atmosphere = Lighting:FindFirstChildOfClass("Atmosphere")

	-- ─── Экранный оверлей (снег/клеверы/звёзды) — 2D, поверх всего ───────
	local fxGui = Instance.new("ScreenGui")
	fxGui.Name = "EventFxOverlay"
	fxGui.ResetOnSpawn = false
	fxGui.IgnoreGuiInset = true
	fxGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	fxGui.DisplayOrder = 5
	fxGui.Parent = LocalPlayer:WaitForChild("PlayerGui")

	-- ─── Иконки частиц: рисованные SVG внутри data URI ─────────────────
	-- Ноль зависимостей от ассетов Roblox — грузятся мгновенно и никогда
	-- не «пропадут» из-за модерации. Цвет задаётся через ImageColor3.
	local ICON = {
		clover = "data:image/svg+xml;base64,PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCA2NCA2NCI+CjxnIGZpbGw9IiNmZmZmZmYiPgo8Y2lyY2xlIGN4PSIzMiIgY3k9IjE4IiByPSIxMiIvPjxjaXJjbGUgY3g9IjMyIiBjeT0iNDYiIHI9IjEyIi8+CjxjaXJjbGUgY3g9IjE4IiBjeT0iMzIiIHI9IjEyIi8+PGNpcmNsZSBjeD0iNDYiIGN5PSIzMiIgcj0iMTIiLz4KPC9nPjxjaXJjbGUgY3g9IjMyIiBjeT0iMzIiIHI9IjUiIGZpbGw9IiMwMDAwMDAiIG9wYWNpdHk9IjAuMzUiLz48L3N2Zz4=",
		star   = "data:image/svg+xml;base64,PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCA2NCA2NCI+CjxwYXRoIGZpbGw9IiNmZmZmZmYiIGQ9Ik0zMiAyIEw0MCAyNCBMNjMgMjUgTDQ1IDM5IEw1MSA2MiBMMzIgNDkgTDEzIDYyIEwxOSAzOSBMMSAyNSBMMjQgMjQgWiIvPjwvc3ZnPg==",
		coin   = "data:image/svg+xml;base64,PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCA2NCA2NCI+CjxjaXJjbGUgY3g9IjMyIiBjeT0iMzIiIHI9IjI5IiBmaWxsPSIjZmZmZmZmIi8+CjxjaXJjbGUgY3g9IjMyIiBjeT0iMzIiIHI9IjIyIiBmaWxsPSIjMDAwMDAwIiBvcGFjaXR5PSIwLjE4Ii8+CjxjaXJjbGUgY3g9IjMyIiBjeT0iMzIiIHI9IjE0IiBmaWxsPSIjZmZmZmZmIi8+CjxjaXJjbGUgY3g9IjMyIiBjeT0iMzIiIHI9IjciIGZpbGw9IiMwMDAwMDAiIG9wYWNpdHk9IjAuMjgiLz48L3N2Zz4=",
		spark  = "data:image/svg+xml;base64,PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCA2NCA2NCI+CjxwYXRoIGZpbGw9IiNmZmZmZmYiIGQ9Ik0zMiAwIEMzNSAyMiA0MiAyOSA2NCAzMiBDNDIgMzUgMzUgNDIgMzIgNjQgQzI5IDQyIDIyIDM1IDAgMzIgQzIyIDI5IDI5IDIyIDMyIDAgWiIvPjwvc3ZnPg==",
		coupon = "data:image/svg+xml;base64,PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCA2NCA2NCI+CjxwYXRoIGZpbGw9IiNmZmZmZmYiIGQ9Ik02IDE2IEg1OCBWMjYgQTYgNiAwIDAgMCA1OCAzOCBWNDggSDYgVjM4IEE2IDYgMCAwIDAgNiAyNiBaIi8+CjxjaXJjbGUgY3g9IjIwIiBjeT0iMzIiIHI9IjQiIGZpbGw9IiMwMDAwMDAiIG9wYWNpdHk9IjAuNCIvPgo8cmVjdCB4PSIyOCIgeT0iMjkiIHdpZHRoPSIyMiIgaGVpZ2h0PSI2IiByeD0iMyIgZmlsbD0iIzAwMDAwMCIgb3BhY2l0eT0iMC40Ii8+PC9zdmc+",
	}

	local overlay = Instance.new("Frame")
	overlay.Name = "Particles"
	overlay.BackgroundTransparency = 1
	overlay.Size = UDim2.fromScale(1, 1)
	overlay.ClipsDescendants = true
	overlay.Visible = false
	overlay.Parent = fxGui

	-- Виньетка-виньетка (рамка затемнения по краям) — для ночи
	local nightVignette = Instance.new("Frame")
	nightVignette.Name = "NightVignette"
	nightVignette.BackgroundColor3 = Color3.fromRGB(4, 6, 26)
	nightVignette.BackgroundTransparency = 1
	nightVignette.BorderSizePixel = 0
	nightVignette.Size = UDim2.fromScale(1, 1)
	nightVignette.Visible = false
	nightVignette.Parent = fxGui
	local nightGradient = Instance.new("UIGradient")
	nightGradient.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0.00, 0),
		NumberSequenceKeypoint.new(0.35, 0.55),
		NumberSequenceKeypoint.new(0.50, 1),
		NumberSequenceKeypoint.new(0.65, 0.55),
		NumberSequenceKeypoint.new(1.00, 0),
	})
	nightGradient.Rotation = 90
	nightGradient.Parent = nightVignette

	-- ─── Оригинальные настройки Lighting (чтобы вернуть) ─────────────────
	local baseLighting = {
		Brightness = Lighting.Brightness,
		Ambient = Lighting.Ambient,
		OutdoorAmbient = Lighting.OutdoorAmbient,
		ClockTime = Lighting.ClockTime,
		FogEnd = Lighting.FogEnd,
		FogStart = Lighting.FogStart,
		FogColor = Lighting.FogColor,
	}
	local baseCC = {
		Brightness = colorCorrection.Brightness,
		Contrast = colorCorrection.Contrast,
		Saturation = colorCorrection.Saturation,
		TintColor = colorCorrection.TintColor,
	}
	local baseAtmos = nil
	if atmosphere then
		baseAtmos = { Density = atmosphere.Density, Haze = atmosphere.Haze, Color = atmosphere.Color }
	end

	local activeFxToken = 0
	local currentEventId = nil
	local currentEventPayload = nil
	-- Реестр твинов света/постобработки: при смене или завершении ивента
	-- отменяем активные, чтобы эффекты не наслаивались и не «отпрыгивали» назад.
	local fxLightTweens = {}
	local function cancelFxLightTweens()
		for _, tw in ipairs(fxLightTweens) do
			if tw.PlaybackState == Enum.PlaybackState.Playing then
				pcall(function() tw:Cancel() end)
			end
		end
		table.clear(fxLightTweens)
	end
	local function fxLightTween(target, ti, props)
		local tw = TweenService:Create(target, ti, props)
		table.insert(fxLightTweens, tw)
		return tw
	end
	local activeParticleConns = {}
	local activeAmbient = nil

	-- ─── Утилиты ─────────────────────────────────────────────────────────
	local function clearParticles()
		for _, c in ipairs(activeParticleConns) do
			pcall(function() c:Disconnect() end)
		end
		activeParticleConns = {}
		overlay.Visible = false
		for _, ch in ipairs(overlay:GetChildren()) do
			if ch:IsA("GuiObject") then ch:Destroy() end
		end
	end

	local function stopAmbient()
		if activeAmbient and activeAmbient.Parent then
			local tw = TweenService:Create(activeAmbient, TweenInfo.new(0.8), { Volume = 0 })
			tw:Play()
			task.delay(0.9, function()
				if activeAmbient then activeAmbient:Destroy() end
			end)
		end
		activeAmbient = nil
	end

	-- Громкость фонового гула по событиям (единый конфиг: EventFx.Start берёт
	-- отсюда при каждом запуске ивента — повторный старт не сбрасывает на
	-- максимум). Все гулы приглушены: база 0.04, а «Золотой час» — самый
	-- тихий (0.008; раньше звучал на общей громкости и перебивал игру).
	local EVENT_AMBIENT_VOLUME = {
		GoldenHour = 0.008,
	}
	local DEFAULT_EVENT_AMBIENT_VOLUME = 0.04
	-- Общий лёгкий гул ивентов: фолбэк, когда у события свой EventMusicId
	-- не задан (пустой) — без ошибок и без смены поведения старых ивентов.
	local DEFAULT_EVENT_MUSIC_ID = "rbxassetid://1843769319"

	local activeAmbientTargetVol = 0
	local function playAmbientLoop(soundId, vol)
		stopAmbient()
		activeAmbientTargetVol = vol or 0
		local snd = Instance.new("Sound")
		snd.SoundId = soundId
		snd.Looped = true
		snd.Volume = 0
		snd.Parent = game:GetService("SoundService")
		snd:Play()
		if player:GetAttribute("Setting_MusicEnabled") ~= false then
			TweenService:Create(snd, TweenInfo.new(1.2), { Volume = vol }):Play()
		end
		activeAmbient = snd
	end
	player:GetAttributeChangedSignal("Setting_MusicEnabled"):Connect(function()
		if activeAmbient and activeAmbient.Parent then
			local enabled = (player:GetAttribute("Setting_MusicEnabled") ~= false)
			TweenService:Create(activeAmbient, TweenInfo.new(0.45), { Volume = enabled and activeAmbientTargetVol or 0 }):Play()
		end
	end)

	-- Сброс мира в исходное состояние (плавно)
	local function resetWorld(duration)
		duration = duration or 1.2
		local ti = TweenInfo.new(duration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		fxLightTween(Lighting, ti, {
			Brightness = baseLighting.Brightness,
			Ambient = baseLighting.Ambient,
			OutdoorAmbient = baseLighting.OutdoorAmbient,
			ClockTime = baseLighting.ClockTime,
			FogEnd = baseLighting.FogEnd,
			FogStart = baseLighting.FogStart,
			FogColor = baseLighting.FogColor,
		}):Play()
		fxLightTween(colorCorrection, ti, {
			Brightness = baseCC.Brightness,
			Contrast = baseCC.Contrast,
			Saturation = baseCC.Saturation,
			TintColor = baseCC.TintColor,
		}):Play()
		fxLightTween(bloom, ti, { Intensity = 0.4 * bloomF, Size = math.floor(24 * bloomFS), Threshold = 1.1 }):Play()
		fxLightTween(nightVignette, ti, { BackgroundTransparency = 1 }):Play()
		if atmosphere and baseAtmos then
			fxLightTween(atmosphere, ti, {
				Density = baseAtmos.Density,
				Haze = baseAtmos.Haze,
				Color = baseAtmos.Color,
			}):Play()
		end
		task.delay(duration + 0.05, function()
			nightVignette.Visible = false
		end)
	end

	-- ─── Универсальный «дождь» частиц на экране ──────────────────────────
	-- imageId: картинка частицы;  colors: массив цветов
	local function startScreenParticles(token, cfg)
		clearParticles()
		overlay.Visible = true

		local count = cfg.count or 26
		local parts = {}
		for i = 1, count do
			local p = Instance.new("ImageLabel")
			p.Name = "P" .. i
			p.AnchorPoint = Vector2.new(0.5, 0.5)
			p.BackgroundTransparency = 1
			p.Image = cfg.image or "rbxassetid://7808832401"
			p.ImageColor3 = cfg.colors[((i - 1) % #cfg.colors) + 1]
			p.ImageTransparency = cfg.transparency or 0.15
			p.Rotation = math.random(0, 360)
			local size = cfg.size or 26
			p.Size = UDim2.fromOffset(size, size)
			p.Parent = overlay
			parts[i] = {
				obj = p,
				x = math.random() * 1.0,
				y = -math.random() * 0.6,
				speed = (cfg.speed or 0.06) * (0.66 + math.random() * 0.78),
				sway = math.random() * math.pi * 2,
				swaySpeed = 1.1 + math.random() * 1.6,
				spin = (math.random() - 0.5) * (cfg.spin or 90),
				scale = 0.7 + math.random() * 0.75,
			}
		end

		local conn
		local fxAcc = 0
		local fxMobile = MobileUI.IsMobile() -- [QA] на телефонах частицы двигаем с шагом 1/30
		conn = RunService.RenderStepped:Connect(function(dt)
			if token ~= activeFxToken then
				conn:Disconnect()
				return
			end
			fxAcc += dt
			if fxMobile and fxAcc < 1/30 then return end -- [QA] траектория та же (dt суммируется), обновлений в 2 раза меньше
			local dt = fxAcc
			fxAcc = 0
			local viewport = cam.ViewportSize
			for _, p in ipairs(parts) do
				p.y = p.y + p.speed * dt
				p.sway = p.sway + p.swaySpeed * dt
				if p.y > 1.15 then
					-- перезапуск сверху (для дождя) или снизу (для подъёма)
					if cfg.rise then
						p.y = 1.15
					else
						p.y = -0.15
					end
					p.x = math.random()
				end
				local px = p.x + math.sin(p.sway) * (cfg.swayAmp or 0.02)
				p.obj.Position = UDim2.fromOffset(
					px * viewport.X,
					p.y * viewport.Y
				)
				p.obj.Rotation = p.obj.Rotation + p.spin * dt
			end
		end)
		table.insert(activeParticleConns, conn)
	end

	-- ═════════════════════════════════════════════════════════════════════
	--  КРИСТАЛЬНЫЙ ДОЖДЬ (3D): клиентские кристаллы без физики.
	--  Anchored + CanCollide=false: сами не падают (движет твин), игроков
	--  не толкают и не реплицируются. Одновременно живых — не больше
	--  CRYSTAL_RAIN_MAX_ALIVE. Уважает настройку «Снегопад»: если снег
	--  выключен, дождь не идёт. Чистка — по токену в Start/Stop.
	-- ═════════════════════════════════════════════════════════════════════
	local CRYSTAL_RAIN_MAX_ALIVE = 6
	local crystalRainParts = {}

	local function clearCrystalRain()
		for _, part in ipairs(crystalRainParts) do
			if part and part.Parent then
				part:Destroy()
			end
		end
		crystalRainParts = {}
	end

	local function removeCrystalRainPart(part)
		for i, p in ipairs(crystalRainParts) do
			if p == part then
				table.remove(crystalRainParts, i)
				return
			end
		end
	end

	local function startCrystalRain(token)
		task.spawn(function()
			while token == activeFxToken do
				if player:GetAttribute("Setting_SnowEnabled") ~= false and #crystalRainParts < CRYSTAL_RAIN_MAX_ALIVE then
					local char = player.Character
					local root = char and char:FindFirstChild("HumanoidRootPart")
					if root then
						local part = Instance.new("Part")
						part.Name = "CrystalRainDrop"
						part.Shape = Enum.PartType.Ball
						part.Size = Vector3.new(0.35, 0.35, 0.35)
						part.Material = Enum.Material.SmoothPlastic
						part.Color = (math.random(1, 2) == 1) and Color3.fromRGB(150, 220, 255) or Color3.fromRGB(195, 175, 255)
						part.Transparency = 0.15
						part.Anchored = true
						part.CanCollide = false
						part.CanQuery = false
						part.CanTouch = false
						part.CastShadow = false
						part.Position = root.Position + Vector3.new(math.random(-8, 8), 16, math.random(-8, 8))
						part.Parent = workspace
						table.insert(crystalRainParts, part)
						local fallTween = TweenService:Create(part, TweenInfo.new(4.5, Enum.EasingStyle.Linear), {
							Position = part.Position - Vector3.new(0, 18, 0),
						})
						fallTween:Play()
						task.delay(4.6, function()
							removeCrystalRainPart(part)
							if part.Parent then
								part:Destroy()
							end
						end)
					end
				end
				task.wait(0.9)
			end
			clearCrystalRain()
		end)
	end

	-- ═════════════════════════════════════════════════════════════════════
	--  ЭФФЕКТ 1 · 👑 ЗОЛОТОЙ ЧАС — «золотая ночь»: янтарный свет,
	--  тёплый туман, парящие монеты, усиленный блум.
	-- ═════════════════════════════════════════════════════════════════════
	function EventFx.GoldenHour(token)
		local ti = TweenInfo.new(1.8, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		fxLightTween(Lighting, ti, {
			Brightness = 1.55,
			Ambient = Color3.fromRGB(92, 66, 30),
			OutdoorAmbient = Color3.fromRGB(115, 84, 38),
			ClockTime = 17.62,
			FogEnd = 620,
			FogStart = 40,
			FogColor = Color3.fromRGB(255, 186, 92),
		}):Play()
		fxLightTween(colorCorrection, ti, {
			Brightness = 0.02,
			Contrast = 0.12,
			Saturation = 0.30,
			TintColor = Color3.fromRGB(255, 226, 160),
		}):Play()
		fxLightTween(bloom, ti, { Intensity = 0.65 * bloomF, Size = math.floor(30 * bloomFS), Threshold = 1.15 }):Play()
		if atmosphere then
			fxLightTween(atmosphere, ti, {
				Density = 0.36, Haze = 2.4, Color = Color3.fromRGB(255, 205, 120),
			}):Play()
		end
		-- парящие золотые монеты снизу вверх
		startScreenParticles(token, {
			count = 26,
			colors = { Color3.fromRGB(255, 214, 96), Color3.fromRGB(255, 246, 190),
				Color3.fromRGB(233, 172, 40) },
			image = ICON.coin,
			size = 24, speed = -0.045, rise = true,
			swayAmp = 0.028, spin = 70, transparency = 0.12,
		})
	end

	-- ═════════════════════════════════════════════════════════════════════
	--  ЭФФЕКТ 2 · 🌀 АНОМАЛИЯ УДАЧИ — «разлом»: бирюзовая ночь,
	--  искажённый цвет, звёздный вихрь по кругу.
	-- ═════════════════════════════════════════════════════════════════════
	function EventFx.AnomalyFever(token)
		local ti = TweenInfo.new(1.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		fxLightTween(Lighting, ti, {
			Brightness = 0.42,
			Ambient = Color3.fromRGB(20, 62, 66),        -- зелёная ночь
			OutdoorAmbient = Color3.fromRGB(22, 74, 78),
			ClockTime = 0.4,
			FogEnd = 260,
			FogStart = 10,
			FogColor = Color3.fromRGB(52, 226, 200),
		}):Play()
		fxLightTween(colorCorrection, ti, {
			Brightness = -0.02,
			Contrast = 0.18,
			Saturation = 0.45,
			TintColor = Color3.fromRGB(150, 255, 238),
		}):Play()
		fxLightTween(bloom, ti, { Intensity = 0.75 * bloomF, Size = math.floor(34 * bloomFS), Threshold = 1.20 }):Play()
		if atmosphere then
			fxLightTween(atmosphere, ti, {
				Density = 0.44, Haze = 3.2, Color = Color3.fromRGB(96, 255, 232),
			}):Play()
		end
		-- звёздный вихрь
		startScreenParticles(token, {
			count = 34,
			colors = { Color3.fromRGB(120, 255, 238), Color3.fromRGB(210, 255, 255),
				Color3.fromRGB(40, 200, 190) },
			image = ICON.star,
			size = 19, speed = -0.055, rise = true,
			swayAmp = 0.055, spin = 170, transparency = 0.05,
		})
	end

	-- ═════════════════════════════════════════════════════════════════════
	--  ЭФФЕКТ 3 · ⚡ ВСПЛЕСК МУТАЦИЙ — фиолетовая ночь с «разрядами»:
	--  мрачный свет, пурпурный туман, частицы-искры поднимаются.
	-- ═════════════════════════════════════════════════════════════════════
	function EventFx.MutationSurge(token)
		local ti = TweenInfo.new(1.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		fxLightTween(Lighting, ti, {
			Brightness = 0.48,
			Ambient = Color3.fromRGB(58, 28, 82),
			OutdoorAmbient = Color3.fromRGB(70, 32, 96),
			ClockTime = 1.1,
			FogEnd = 300,
			FogStart = 14,
			FogColor = Color3.fromRGB(150, 74, 224),
		}):Play()
		fxLightTween(colorCorrection, ti, {
			Brightness = -0.03,
			Contrast = 0.18,
			Saturation = 0.40,
			TintColor = Color3.fromRGB(226, 176, 255),
		}):Play()
		fxLightTween(bloom, ti, { Intensity = 0.70 * bloomF, Size = math.floor(32 * bloomFS), Threshold = 1.15 }):Play()
		if atmosphere then
			fxLightTween(atmosphere, ti, {
				Density = 0.40, Haze = 2.8, Color = Color3.fromRGB(180, 120, 255),
			}):Play()
		end
		startScreenParticles(token, {
			count = 30,
			colors = { Color3.fromRGB(205, 95, 255), Color3.fromRGB(255, 190, 255),
				Color3.fromRGB(130, 60, 210) },
			image = ICON.spark,
			size = 18, speed = -0.05, rise = true,
			swayAmp = 0.04, spin = 140, transparency = 0.06,
		})
	end

	-- ═════════════════════════════════════════════════════════════════════
	--  ЭФФЕКТ 4 · 🔥 СКИДКА НА КЕЙСЫ — «распродажа»: алый закат,
	--  падающие банкноты/купоны, пульсирующий блум.
	-- ═════════════════════════════════════════════════════════════════════
	function EventFx.BlackMarketSale(token)
		local ti = TweenInfo.new(1.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		fxLightTween(Lighting, ti, {
			Brightness = 0.92,
			Ambient = Color3.fromRGB(74, 26, 22),
			OutdoorAmbient = Color3.fromRGB(96, 34, 26),
			ClockTime = 17.95,
			FogEnd = 420,
			FogStart = 22,
			FogColor = Color3.fromRGB(255, 108, 72),
		}):Play()
		fxLightTween(colorCorrection, ti, {
			Brightness = 0.012,
			Contrast = 0.16,
			Saturation = 0.36,
			TintColor = Color3.fromRGB(255, 196, 176),
		}):Play()
		fxLightTween(bloom, ti, { Intensity = 0.60 * bloomF, Size = math.floor(28 * bloomFS), Threshold = 1.10 }):Play()
		if atmosphere then
			fxLightTween(atmosphere, ti, {
				Density = 0.30, Haze = 2.0, Color = Color3.fromRGB(255, 140, 105),
			}):Play()
		end
		startScreenParticles(token, {
			count = 24,
			colors = { Color3.fromRGB(255, 96, 78), Color3.fromRGB(255, 208, 120),
				Color3.fromRGB(255, 150, 130) },
			image = ICON.coupon,
			size = 22, speed = 0.075, spin = 50, transparency = 0.16,
		})
	end

	-- ═════════════════════════════════════════════════════════════════════
	--  ЭФФЕКТ 5 · 🌌 СЕВЕРНОЕ СИЯНИЕ — «мягкое небо»: бирюзово-фиолетовые
	--  сумерки без пересвета. Бонус ивента — продажа дропа +15% (сервер).
	-- ═════════════════════════════════════════════════════════════════════
	function EventFx.AuroraSurge(token)
		local ti = TweenInfo.new(1.8, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		fxLightTween(Lighting, ti, {
			Brightness = 1.02,
			Ambient = Color3.fromRGB(52, 88, 92),
			OutdoorAmbient = Color3.fromRGB(64, 110, 104),
			ClockTime = 19.4,
			FogEnd = 640,
			FogStart = 60,
			FogColor = Color3.fromRGB(120, 220, 205),
		}):Play()
		fxLightTween(colorCorrection, ti, {
			Brightness = 0.01,
			Contrast = 0.10,
			Saturation = 0.16,
			TintColor = Color3.fromRGB(205, 248, 240),
		}):Play()
		fxLightTween(bloom, ti, { Intensity = 0.50, Size = 28, Threshold = 1.15 }):Play()
		if atmosphere then
			fxLightTween(atmosphere, ti, {
				Density = 0.24, Haze = 1.4, Color = Color3.fromRGB(130, 230, 215),
			}):Play()
		end
	end

	-- ═════════════════════════════════════════════════════════════════════
	--  ЭФФЕКТ 6 · 💎 КРИСТАЛЬНЫЙ ДОЖДЬ — «холодный свет»: спокойные
	--  сумерки + клиентские кристаллы в мире (см. startCrystalRain).
	-- ═════════════════════════════════════════════════════════════════════
	function EventFx.CrystalRain(token)
		local ti = TweenInfo.new(1.8, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		fxLightTween(Lighting, ti, {
			Brightness = 0.97,
			Ambient = Color3.fromRGB(58, 74, 104),
			OutdoorAmbient = Color3.fromRGB(76, 96, 132),
			ClockTime = 20.2,
			FogEnd = 560,
			FogStart = 45,
			FogColor = Color3.fromRGB(150, 190, 235),
		}):Play()
		fxLightTween(colorCorrection, ti, {
			Brightness = 0.0,
			Contrast = 0.10,
			Saturation = 0.14,
			TintColor = Color3.fromRGB(200, 228, 255),
		}):Play()
		fxLightTween(bloom, ti, { Intensity = 0.50, Size = 28, Threshold = 1.15 }):Play()
		if atmosphere then
			fxLightTween(atmosphere, ti, {
				Density = 0.26, Haze = 1.6, Color = Color3.fromRGB(160, 200, 245),
			}):Play()
		end
		startCrystalRain(token)
	end

	-- ═════════════════════════════════════════════════════════════════════
	--  ЭФФЕКТ 7 · 🛒 ЧЁРНЫЙ РЫНОК — «приглушённая малина»: тёмный
	--  малиновый тон, мягкий блум без слепящего свечения.
	-- ═════════════════════════════════════════════════════════════════════
	function EventFx.BlackMarketUpgrader(token)
		local ti = TweenInfo.new(1.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		fxLightTween(Lighting, ti, {
			Brightness = 0.88,
			Ambient = Color3.fromRGB(66, 26, 42),
			OutdoorAmbient = Color3.fromRGB(86, 36, 54),
			ClockTime = 18.7,
			FogEnd = 380,
			FogStart = 18,
			FogColor = Color3.fromRGB(190, 84, 104),
		}):Play()
		fxLightTween(colorCorrection, ti, {
			Brightness = -0.01,
			Contrast = 0.14,
			Saturation = 0.22,
			TintColor = Color3.fromRGB(255, 192, 206),
		}):Play()
		fxLightTween(bloom, ti, { Intensity = 0.48, Size = 26, Threshold = 1.12 }):Play()
		if atmosphere then
			fxLightTween(atmosphere, ti, {
				Density = 0.30, Haze = 2.0, Color = Color3.fromRGB(205, 100, 122),
			}):Play()
		end
	end

	-- ═════════════════════════════════════════════════════════════════════
	--  ЭФФЕКТ 8 · 🍀 СЧАСТЛИВЫЙ ДУБЛЬ — «тёплый клеверный свет»:
	--  спокойный зелёный тон без пересвета.
	-- ═════════════════════════════════════════════════════════════════════
	function EventFx.DoubleDrop(token)
		local ti = TweenInfo.new(1.8, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		fxLightTween(Lighting, ti, {
			Brightness = 1.02,
			Ambient = Color3.fromRGB(58, 92, 60),
			OutdoorAmbient = Color3.fromRGB(80, 118, 78),
			ClockTime = 19.1,
			FogEnd = 580,
			FogStart = 50,
			FogColor = Color3.fromRGB(150, 220, 150),
		}):Play()
		fxLightTween(colorCorrection, ti, {
			Brightness = 0.01,
			Contrast = 0.10,
			Saturation = 0.16,
			TintColor = Color3.fromRGB(212, 250, 212),
		}):Play()
		fxLightTween(bloom, ti, { Intensity = 0.52, Size = 28, Threshold = 1.15 }):Play()
		if atmosphere then
			fxLightTween(atmosphere, ti, {
				Density = 0.24, Haze = 1.5, Color = Color3.fromRGB(160, 230, 160),
			}):Play()
		end
	end

	-- ═════════════════════════════════════════════════════════════════════
	--  ПУБЛИЧНЫЙ API
	-- ═════════════════════════════════════════════════════════════════════

	-- Звук ивента из payload сервера (EventMusicId/VolumeScale в конфиге
	-- события): пустой/битый ID — общий фолбэк-гул, масштаб клампится.
	local function resolveEventAudio(eventId, payload)
		local musicId = DEFAULT_EVENT_MUSIC_ID
		if typeof(payload) == "table" and typeof(payload.EventMusicId) == "string" and payload.EventMusicId ~= "" then
			musicId = payload.EventMusicId
		end
		local scale = 1
		if typeof(payload) == "table" then
			local s = tonumber(payload.VolumeScale)
			if s and s == s and s ~= math.huge and s ~= -math.huge then
				scale = math.clamp(s, 0.05, 2)
			end
		end
		local vol = (EVENT_AMBIENT_VOLUME[eventId] or DEFAULT_EVENT_AMBIENT_VOLUME) * scale
		return musicId, vol
	end

	-- Включает эффект ивента по Id. Если ивента нет в списке — сбрасывает.
	-- eventPayload — данные ивента (звук/акцент); без него (перезапуск по
	-- тумблерам) переиспользуем сохранённый payload этого же ивента.
	function EventFx.Start(eventId, eventPayload)
		activeFxToken += 1
		local token = activeFxToken
		currentEventId = eventId
		if typeof(eventPayload) == "table" then
			currentEventPayload = eventPayload
		elseif not currentEventPayload or tostring(currentEventPayload.Id or "") ~= tostring(eventId or "") then
			currentEventPayload = nil
		end
		local musicId, musicVol = resolveEventAudio(eventId, eventPayload or currentEventPayload)
		cancelFxLightTweens()
		clearParticles()
		clearCrystalRain()
		stopAmbient()
		-- Настройка VFX выключена: яркий свет, блум и частицы не включаем.
		if player:GetAttribute("Setting_VfxEnabled") == false then
			resetWorld(0.8)
			playAmbientLoop(musicId, musicVol)
			return
		end
		if eventId == "GoldenHour" then
			EventFx.GoldenHour(token)
		elseif eventId == "AnomalyFever" then
			EventFx.AnomalyFever(token)
		elseif eventId == "MutationSurge" then
			EventFx.MutationSurge(token)
		elseif eventId == "BlackMarketSale" then
			EventFx.BlackMarketSale(token)
		elseif eventId == "AuroraSurge" then
			EventFx.AuroraSurge(token)
		elseif eventId == "CrystalRain" then
			EventFx.CrystalRain(token)
		elseif eventId == "BlackMarketUpgrader" then
			EventFx.BlackMarketUpgrader(token)
		elseif eventId == "DoubleDrop" then
			EventFx.DoubleDrop(token)
		else
			resetWorld(1.0)
			return
		end
		-- лёгкий фоновый гул на время ивента (низкий, ненавязчивый)
		-- 129-секундный ровный дрон: не затухает и не «пилит» уши.
		-- Громкость — из EVENT_AMBIENT_VOLUME (по событиям), база 0.04.
		playAmbientLoop(musicId, musicVol)
	end

	-- Выключает эффект, возвращая мир в норму.
	function EventFx.Stop()
		activeFxToken += 1
		currentEventId = nil
		currentEventPayload = nil
		cancelFxLightTweens()
		clearParticles()
		clearCrystalRain()
		stopAmbient()
		resetWorld(1.4)
	end

	-- Настройка VFX на ходу: выключили — гасим свет/блум и частицы;
	-- включили во время ивента — запускаем его эффект заново.
	player:GetAttributeChangedSignal("Setting_VfxEnabled"):Connect(function()
		if player:GetAttribute("Setting_VfxEnabled") == false then
			cancelFxLightTweens()
			clearParticles()
			clearCrystalRain()
			resetWorld(0.8)
		elseif currentEventId then
			EventFx.Start(currentEventId)
		end
	end)

	-- Заставка «ИВЕНТ НАЧИНАЕТСЯ» — короткая, поверх всего.
	-- На время заставки убираем верхний статусный баннер, чтобы одно событие
	-- не показывалось одновременно в двух местах.
	function EventFx.ShowSplash(eventName, accentColor)
		layoutEventBanner()
		splashBannerHideToken += 1
		local thisBannerHideToken = splashBannerHideToken
		eventBannerHiddenForSplash = true
		updateEventBannerVisibility()

		local splash = Instance.new("Frame")
		splash.Name = "EventSplash"
		-- Use the exact top-banner slot and coordinate space. The small ticker is
		-- hidden while this larger title is shown, then restored after the fade.
		splash.AnchorPoint = eventBanner.AnchorPoint
		splash.Position = eventBanner.Position
		splash.Size = UDim2.new(0, 0, 0, eventBanner.Size.Y.Offset)
		splash.BackgroundColor3 = Color3.fromRGB(8, 10, 18)
		splash.BackgroundTransparency = 0.12
		splash.BorderSizePixel = 0
		splash.ZIndex = 90
		splash.Parent = gui
		Instance.new("UICorner", splash).CornerRadius = UDim.new(0, 14)

		local st = Instance.new("UIStroke")
		st.Color = accentColor
		st.Thickness = 2.5
		st.Transparency = 0.15
		st.Parent = splash

		local label = Instance.new("TextLabel")
		label.BackgroundTransparency = 1
		label.Size = UDim2.fromScale(1, 1)
		label.Font = Enum.Font.GothamBlack
		label.Text = locTr(eventName)
		label.TextColor3 = accentColor
		label.TextScaled = true
		label.ZIndex = 91
		label.Parent = splash
		local pad = Instance.new("UIPadding")
		pad.PaddingLeft = UDim.new(0, 22)
		pad.PaddingRight = UDim.new(0, 22)
		pad.PaddingTop = UDim.new(0, 10)
		pad.PaddingBottom = UDim.new(0, 10)
		pad.Parent = label

		-- спавн: расширяется, текст проявляется
		-- (splash — это Frame, у него НЕТ TextTransparency; прозрачностью
		--  управляет BackgroundTransparency, а текст живёт в label)
		TweenService:Create(splash, TweenInfo.new(0.42, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
			Size = eventBanner.Size,
		}):Play()
		TweenService:Create(label, TweenInfo.new(0.42, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			TextTransparency = 0,
		}):Play()

		task.delay(2.6, function()
			local bannerSize = eventBanner.Size
			TweenService:Create(splash, TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
				Size = UDim2.new(0, bannerSize.X.Offset * 0.72, 0, bannerSize.Y.Offset),
				BackgroundTransparency = 1,
			}):Play()
			TweenService:Create(label, TweenInfo.new(0.45), { TextTransparency = 1 }):Play()
			task.delay(0.6, function()
				splash:Destroy()
				if thisBannerHideToken == splashBannerHideToken then
					eventBannerHiddenForSplash = false
					updateEventBannerVisibility()
				end
			end)
		end)
		return splash
	end
end


-- Защита от «двойной заставки», если сервер пришлёт два события подряд.
-- БАГ: переменная была ГЛОБАЛЬНОЙ (без local) — утечка в _G и риск
-- конфликта с другими скриптами. Теперь локальная.
local splashCooldown = 0

local function onEngagementNotify(kind, payload)
	if kind == "StateUpdated" and modal.Visible then
		renderSnapshot(invokeEngagement("Get"))

	elseif kind == "EventIncoming" then
		-- ─── ЗА 10 СЕКУНД ДО СТАРТА ─────────────────────────────────────
		-- Плашка-отсчёт пульсирует, чтобы игрок успел поднять голову.
		local secs = tonumber(payload) or 10
		local warn = Instance.new("Frame")
		warn.Name = "EventIncomingWarn"
		warn.AnchorPoint = Vector2.new(0.5, 0)
		warn.Position = UDim2.new(0.5, 0, 0, 86)
		warn.Size = UDim2.fromOffset(0, 40)
		warn.BackgroundColor3 = Color3.fromRGB(10, 12, 20)
		warn.BackgroundTransparency = 0.15
		warn.BorderSizePixel = 0
		warn.ZIndex = 88
		warn.Parent = gui
		Instance.new("UICorner", warn).CornerRadius = UDim.new(0, 10)
		local ws = Instance.new("UIStroke")
		ws.Color = Color3.fromRGB(255, 120, 90)
		ws.Thickness = 2
		ws.Transparency = 0.2
		ws.Parent = warn
		local wtxt = Instance.new("TextLabel")
		wtxt.BackgroundTransparency = 1
		wtxt.Size = UDim2.fromScale(1, 1)
		wtxt.Font = Enum.Font.GothamBold
		wtxt.TextSize = 15
		wtxt.TextColor3 = Color3.fromRGB(255, 150, 120)
		wtxt.Text = locTr(string.format("⚠  СОБЫТИЕ ЧЕРЕЗ %d...", secs))
		wtxt.ZIndex = 89
		wtxt.Parent = warn
		TweenService:Create(warn, TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
			Size = UDim2.fromOffset(300, 40),
		}):Play()
		local pulseAcc = 0
		local pulseConn
		pulseConn = RunService.RenderStepped:Connect(function(dt)
			pulseAcc += dt
			local a = 0.5 + 0.5 * math.sin(pulseAcc * 7)
			ws.Transparency = 0.15 + a * 0.35
			wtxt.TextTransparency = 0.15 + a * 0.25
		end)
		task.spawn(function()
			for i = secs, 1, -1 do
				if not warn.Parent then break end
				wtxt.Text = locTr(string.format("⚠  СОБЫТИЕ ЧЕРЕЗ %d...", i))
				task.wait(1)
			end
			if pulseConn then pulseConn:Disconnect() end
			if warn.Parent then
				TweenService:Create(warn, TweenInfo.new(0.3), {
					Size = UDim2.fromOffset(0, 40), BackgroundTransparency = 1,
				}):Play()
				TweenService:Create(wtxt, TweenInfo.new(0.25), { TextTransparency = 1 }):Play()
				task.delay(0.4, function() warn:Destroy() end)
			end
		end)

	elseif kind == "EventStarted" and typeof(payload) == "table" then
		-- ─── ИВЕНТ СТАРТОВАЛ ────────────────────────────────────────────
		-- 1) мир перестраивается под тему ивента (ночь/свет/частицы)
		-- 2) через ~1.2с всплывает заставка с названием
		-- Звук объявления играет GameSfx — здесь его НЕ дублируем.
		local evId = tostring(payload.Id or "")
		local evName = tostring(payload.Name or "СОБЫТИЕ")
		local accent = payload.AccentColor or Color3.fromRGB(255, 210, 65)
		EventFx.Start(evId, payload)
		if os.clock() - splashCooldown > 3 then
			splashCooldown = os.clock()
			task.delay(1.2, function()
				EventFx.ShowSplash(evName, accent)
			end)
		end

	elseif kind == "EventEnded" then
		-- Мир плавно возвращается к обычному
		EventFx.Stop()

	elseif kind == "ContractReady" then
		if not modal.Visible then
			setContractsButtonReady(true)
		end
	elseif kind == "Announcement" then
		showAnnouncement(payload)
	elseif kind == "PollStarted" or kind == "PollUpdated" then
		renderPoll(payload)
	elseif kind == "PollEnded" then
		activePoll = nil
		pollBox.Visible = false
		layoutActiveEffectsPanel()
	end
end

task.spawn(function()
	local remote = findEngagementRemote("EngagementNotify", "RemoteEvent", EngagementNotify)
	if not remote then
		remote = ReplicatedStorage:WaitForChild("EngagementNotify")
	end
	if not (remote and remote:IsA("RemoteEvent")) then
		warn("[LiveEngagementClient] EngagementNotify RemoteEvent is unavailable; announcement toast cannot connect.")
		return
	end
	EngagementNotify = remote
	remote.OnClientEvent:Connect(onEngagementNotify)
	print("[LiveEngagementClient] Ready: event banner and server-announcement listener active.")
end)

local function updateEventBannerLocalized()
	local now = os.time()
	local activeName = ReplicatedStorage:GetAttribute("ActiveLiveEventName") or ""
	local endsAt = tonumber(ReplicatedStorage:GetAttribute("ActiveLiveEventEndsAt")) or 0
	if activeName ~= "" and endsAt > now then
		eventTitle.Text = locTr(activeName) .. "  •  " .. formatShortClock(endsAt - now)
		eventTitle.TextColor3 = Color3.fromRGB(255, 215, 75)
		eventSub.Text = locTr(tostring(ReplicatedStorage:GetAttribute("ActiveLiveEventDesc") or ""))
		bannerStroke.Color = Color3.fromRGB(255, 195, 65)
	else
		local nextAt = tonumber(ReplicatedStorage:GetAttribute("NextLiveEventAt")) or 0
		eventTitle.Text = locTr("⏳ ДО СЛЕДУЮЩЕГО СОБЫТИЯ: " .. formatShortClock(nextAt - now))
		eventTitle.TextColor3 = Color3.fromRGB(165, 205, 255)
		eventSub.Text = locTr("Всплески мутаций, Золотой час и скидки −20% на кейсы")
		bannerStroke.Color = Color3.fromRGB(75, 95, 130)
	end
end

player:GetAttributeChangedSignal("Setting_Language"):Connect(function()
	updateEventBannerLocalized()
	if modal.Visible and latestSnapshot and latestSnapshot.Success then
		updateDayTimerLabel(
			tonumber(latestSnapshot.StreakDay) or 1,
			tonumber(latestSnapshot.StreakRewardMoney) or 0,
			tonumber(latestSnapshot.StreakRewardCrystals) or 0,
			latestSnapshot.StreakClaimedToday == true
		)
	end
	if pollBox.Visible then
		updatePollTimerLabel(getSyncedServerNow())
	end
	refreshActiveEffectsPanel(getSyncedServerNow())
end)
updateEventBannerLocalized()

task.spawn(function()
	while true do
		task.wait(1)
		updateEventBannerLocalized()

		if modal.Visible and latestSnapshot and latestSnapshot.Success then
			updateDayTimerLabel(
				tonumber(latestSnapshot.StreakDay) or 1,
				tonumber(latestSnapshot.StreakRewardMoney) or 0,
				tonumber(latestSnapshot.StreakRewardCrystals) or 0,
				latestSnapshot.StreakClaimedToday == true
			)
		end

		if pollBox.Visible then
			local syncedNowPoll = getSyncedServerNow()
			updatePollTimerLabel(syncedNowPoll)
			local pEnds = tonumber(ReplicatedStorage:GetAttribute("ActivePollEndsAt"))
			if pEnds and pEnds <= syncedNowPoll then
				activePoll = nil
				pollBox.Visible = false
			end
		end

		refreshActiveEffectsPanel(getSyncedServerNow())
	end
end)


-- Подключаемся к событиям сервера: объявление + мир-эффект
do
	-- При заходе в игру: если ивент уже идёт — сразу включаем мир-эффект
	task.defer(function()
		task.wait(1.5)
		local id = tostring(ReplicatedStorage:GetAttribute("ActiveLiveEventId") or "")
		local endsAt = tonumber(ReplicatedStorage:GetAttribute("ActiveLiveEventEndsAt")) or 0
		if id ~= "" and endsAt > os.time() then
			EventFx.Start(id, {
				Id = id,
				EventMusicId = ReplicatedStorage:GetAttribute("ActiveLiveEventMusicId") or "",
				VolumeScale = ReplicatedStorage:GetAttribute("ActiveLiveEventVolumeScale") or 1,
			})
		end
	end)
end