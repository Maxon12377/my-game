-- @AI-SCRIPT path=StarterPlayer/StarterPlayerScripts/VipOverheadClient class=Script
--[[
	VipOverheadClient (StarterPlayer > StarterPlayerScripts > LocalScript)
	Плашки над головами игроков: BillboardGui на Character.Head с ником,
	а для VIP — золотым префиксом [VIP]. Каждый клиент рисует плашки локально
	для всех игроков; стандартный ник движка гасится локально
	(NameDisplayDistance = 0), чтобы не было дублей.
	Обновление: CharacterAdded/респавн + мгновенно по атрибуту IsVIP
	(сервер ставит его при покупке VIP в магазине и при загрузке профиля) —
	префикс появляется сразу после покупки, без перезахода.
]]

local Players = game:GetService("Players")
local localPlayer = Players.LocalPlayer

local GOLD_HEX = "#FFD36E"
local connsByPlayer = {}

local function baseDisplayName(player)
	local dn = tostring(player.DisplayName or player.Name)
	return (dn:gsub("^%[VIP%]%s*", ""))
end

local function bindCharacter(player, character)
	if not character or not character.Parent then return end
	task.spawn(function()
		local head = character:WaitForChild("Head", 10)
		local humanoid = character:WaitForChild("Humanoid", 10)
		if not head or not humanoid or not character.Parent then return end

		-- Гасим стандартный оверлей-ник движка только в своём виде
		humanoid.NameDisplayDistance = 0

		if head:FindFirstChild("VipOverhead") then return end

		local billboard = Instance.new("BillboardGui")
		billboard.Name = "VipOverhead"
		billboard.Adornee = head
		billboard.Size = UDim2.fromOffset(240, 48)
		billboard.StudsOffset = Vector3.new(0, 2.6, 0)
		billboard.MaxDistance = 90
		billboard.AlwaysOnTop = false
		billboard.Enabled = player ~= localPlayer -- свой тег себе не показываем (другие видят)
		billboard.Parent = head

		local label = Instance.new("TextLabel")
		label.Name = "NameLabel"
		label.Size = UDim2.fromScale(1, 1)
		label.BackgroundTransparency = 1
		label.BorderSizePixel = 0
		label.Font = Enum.Font.GothamBold
		label.TextSize = 17
		label.RichText = true
		label.TextColor3 = Color3.fromRGB(245, 248, 255)
		label.Parent = billboard

		local stroke = Instance.new("UIStroke")
		stroke.Name = "NameStroke"
		stroke.Color = Color3.fromRGB(8, 10, 16)
		stroke.Thickness = 1.6
		stroke.Transparency = 0.1
		stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
		stroke.Parent = label

		local function refresh()
			if not label.Parent then return end
			local safe = baseDisplayName(player):gsub("&", "&amp;"):gsub("<", "&lt;")
			if player:GetAttribute("IsVIP") == true then
				label.Text = '<font color="' .. GOLD_HEX .. '">[VIP]</font> ' .. safe
			else
				label.Text = safe
			end
		end
		refresh()

		local conns = connsByPlayer[player]
		if conns then
			table.insert(conns, player:GetAttributeChangedSignal("IsVIP"):Connect(refresh))
			table.insert(conns, player:GetPropertyChangedSignal("DisplayName"):Connect(refresh))
			table.insert(conns, humanoid.HealthChanged:Connect(function(health)
				billboard.Enabled = (player ~= localPlayer) and health > 0
			end))
		end
	end)
end

local function trackPlayer(player)
	if not player then return end
	if not connsByPlayer[player] then
		connsByPlayer[player] = {}
	end
	player.CharacterAdded:Connect(function(character)
		bindCharacter(player, character)
	end)
	if player.Character then
		bindCharacter(player, player.Character)
	end
end

Players.PlayerAdded:Connect(trackPlayer)
for _, p in ipairs(Players:GetPlayers()) do
	trackPlayer(p)
end

Players.PlayerRemoving:Connect(function(player)
	local conns = connsByPlayer[player]
	if conns then
		for _, c in ipairs(conns) do
			pcall(function() c:Disconnect() end)
		end
	end
	connsByPlayer[player] = nil
end)
-- @AI-END
