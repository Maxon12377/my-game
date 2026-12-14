local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local IconsAtlas = require(ReplicatedStorage:WaitForChild("IconsAtlas"))

local function findTargetImage(container)
	local named = container:FindFirstChild("Icon", true)
		or container:FindFirstChild("ItemIcon", true)
		or container:FindFirstChild("CaseIcon", true)
		or container:FindFirstChild("SkinImage", true)
		or container:FindFirstChild("Preview", true)
	if named and (named:IsA("ImageLabel") or named:IsA("ImageButton")) then
		return named
	end

	for _, child in ipairs(container:GetDescendants()) do
		if (child:IsA("ImageLabel") or child:IsA("ImageButton")) and child.Name ~= "Background" and child.Name ~= "Shadow" then
			return child
		end
	end
	return nil
end

local function tryBindFromLabel(label)
	if not label:IsA("TextLabel") then
		return
	end

	local parentCard = label.Parent
	if not parentCard then
		return
	end

	for _, container in ipairs({ parentCard, parentCard.Parent }) do
		if container and container:IsA("GuiObject") then
			local caseId = container:GetAttribute("CaseId")
			local slotIndex = container:GetAttribute("SlotIndex")
			local itemName = container:GetAttribute("ItemName") or container:GetAttribute("SkinName") or label.Text
			local img = findTargetImage(container)

			if img then
				if itemName and IconsAtlas.ApplyAny(img, itemName, caseId, slotIndex) then
					return
				end
				if caseId and IconsAtlas.ApplyCase(img, caseId) then
					return
				end
			end
		end
	end
end

local function watchGuiObject(obj)
	if obj:IsA("TextLabel") then
		tryBindFromLabel(obj)
		obj:GetPropertyChangedSignal("Text"):Connect(function()
			tryBindFromLabel(obj)
		end)
	elseif obj:IsA("GuiObject") then
		obj.AttributeChanged:Connect(function(attrName)
			if attrName == "CaseId" or attrName == "ItemName" or attrName == "SkinName" or attrName == "SlotIndex" then
				local img = findTargetImage(obj)
				if img then
					local caseId = obj:GetAttribute("CaseId")
					local slotIndex = obj:GetAttribute("SlotIndex")
					local itemName = obj:GetAttribute("ItemName") or obj:GetAttribute("SkinName")
					IconsAtlas.ApplyAny(img, itemName or caseId, caseId, slotIndex)
				end
			end
		end)
	end
end

for _, desc in ipairs(playerGui:GetDescendants()) do
	watchGuiObject(desc)
end

playerGui.DescendantAdded:Connect(watchGuiObject)