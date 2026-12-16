local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local IconsAtlas = require(ReplicatedStorage:WaitForChild("IconsAtlas"))

-- Окна, которые полностью сами назначают иконки скинов через IconsAtlas.ApplySkin.
local IGNORED_SCREEN_GUIS = {
	PiggyBankGui = true,
	UpgraderFactoryGui = true,
}

-- Второстепенные подписи (название кейса, цена, редкость, износ, статусы) никогда не должны
-- использоваться как ключ подбора иконки — иначе текст вроде «Кейс «Жар»» перетирает скин оружия.
local IGNORED_LABEL_NAMES = {
	SkinCase = true,
	CaseName = true,
	CaseLabel = true,
	CaseTitle = true,
	CaseValue = true,
	Details = true,
	SkinDetails = true,
	SkinPrice = true,
	SkinFee = true,
	SkinRarity = true,
	SkinWear = true,
	SlotDetails = true,
	SlotPrice = true,
	SlotRarity = true,
	SlotWear = true,
	SlotTimer = true,
	PickerStatus = true,
	StatusLabel = true,
	Hint = true,
}

-- Декоративные/служебные изображения никогда не должны подменяться иконкой предмета или кейса.
local IGNORED_IMAGE_NAMES = {
	Background = true,
	Shadow = true,
	HeaderBannerDecor = true,
	WinterSnowLeft = true,
	WinterSnowRight = true,
	FrostCornerBL = true,
	FrostCornerBR = true,
	IconSheen = true,
	Sheen = true,
	Glow = true,
}

local function isIgnoredHierarchy(obj)
	local current = obj
	while current and current ~= playerGui do
		if current:IsA("ScreenGui") and IGNORED_SCREEN_GUIS[current.Name] then
			return true
		end
		if current:GetAttribute("NoAutoIcon") == true then
			return true
		end
		current = current.Parent
	end
	return false
end

local function isProtectedSkinImage(img)
	if not img then
		return false
	end
	if img:GetAttribute("NoAutoIcon") == true then
		return true
	end
	local lastKey = tostring(img:GetAttribute("_LastIconKey") or "")
	return string.sub(lastKey, 1, 8) == "NEWSKIN:" or string.sub(lastKey, 1, 6) == "SKIN::"
end

local function findTargetImage(container)
	if not container then
		return nil
	end
	for _, candidateName in ipairs({ "SkinImage", "SkinIcon", "ItemIcon", "Icon", "PreviewImage", "Preview", "CaseIcon" }) do
		local named = container:FindFirstChild(candidateName, true)
		if named and (named:IsA("ImageLabel") or named:IsA("ImageButton")) and named:GetAttribute("NoAutoIcon") ~= true then
			return named
		end
	end

	for _, child in ipairs(container:GetDescendants()) do
		if (child:IsA("ImageLabel") or child:IsA("ImageButton"))
			and not IGNORED_IMAGE_NAMES[child.Name]
			and child:GetAttribute("NoAutoIcon") ~= true
		then
			return child
		end
	end
	return nil
end

local function applyToContainer(container, fallbackText)
	if not (container and container:IsA("GuiObject")) then
		return false
	end
	if container:IsA("ScrollingFrame") or isIgnoredHierarchy(container) then
		return false
	end

	local img = findTargetImage(container)
	if not img or isProtectedSkinImage(img) then
		return false
	end

	local caseId = container:GetAttribute("CaseId")
	local slotIndex = container:GetAttribute("SlotIndex")
	local explicitItemName = container:GetAttribute("ItemName") or container:GetAttribute("SkinName")
	if explicitItemName ~= nil and explicitItemName ~= "" then
		-- Явно указан скин: назначаем ТОЛЬКО иконку скина, без подмены на иконку кейса.
		return IconsAtlas.ApplySkin(img, explicitItemName, caseId, slotIndex)
	end

	if caseId ~= nil and caseId ~= "" then
		-- Явный кейс без имени скина: разрешаем кейсовую иконку только для CaseIcon или неподписанной плитки.
		return IconsAtlas.ApplyCase(img, caseId)
	end

	if fallbackText and fallbackText ~= "" then
		-- Текст подписи проверяем как скин; кейс подставляем только если само изображение называется CaseIcon.
		if IconsAtlas.ApplySkin(img, fallbackText, caseId, slotIndex) then
			return true
		end
		if img.Name == "CaseIcon" then
			return IconsAtlas.ApplyCase(img, fallbackText)
		end
	end

	return false
end

local function tryBindFromLabel(label)
	if not label:IsA("TextLabel") then
		return
	end
	if IGNORED_LABEL_NAMES[label.Name] or isIgnoredHierarchy(label) then
		return
	end

	local parentCard = label.Parent
	if not parentCard or parentCard:IsA("ScrollingFrame") or parentCard:IsA("ScreenGui") then
		return
	end

	applyToContainer(parentCard, label.Text)
end

local function watchGuiObject(obj)
	if isIgnoredHierarchy(obj) then
		return
	end
	if obj:IsA("TextLabel") then
		tryBindFromLabel(obj)
		obj:GetPropertyChangedSignal("Text"):Connect(function()
			tryBindFromLabel(obj)
		end)
	elseif obj:IsA("GuiObject") then
		obj.AttributeChanged:Connect(function(attrName)
			if attrName == "CaseId" or attrName == "ItemName" or attrName == "SkinName" or attrName == "SlotIndex" then
				if isIgnoredHierarchy(obj) then
					return
				end
				if attrName == "ItemName" or attrName == "SkinName" then
					local img = findTargetImage(obj)
					local explicitName = obj:GetAttribute("ItemName") or obj:GetAttribute("SkinName")
					if img and img:GetAttribute("NoAutoIcon") ~= true and explicitName and explicitName ~= "" then
						IconsAtlas.ApplySkin(img, explicitName, obj:GetAttribute("CaseId"), obj:GetAttribute("SlotIndex"))
					end
				else
					applyToContainer(obj, nil)
				end
			end
		end)
	end
end

for _, desc in ipairs(playerGui:GetDescendants()) do
	watchGuiObject(desc)
end

playerGui.DescendantAdded:Connect(watchGuiObject)
