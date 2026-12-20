-- @AI-SCRIPT path=StarterPlayer/StarterPlayerScripts/ZoneGarlandTwinkle class=Script
--[[
	ZoneGarlandTwinkle.lua
	Тип: LocalScript
	Где лежит: StarterPlayer → StarterPlayerScripts
	Назначение: живое мигание гирлянд между колоннами.

	Как работает:
	· Сервер создал лампочки (Neon-шарики) с атрибутом GarlandPhase.
	· Этот скрипт ОДНИМ RenderStepped обходит все лампочки и плавно
	  качает Transparency — единый цикл на весь сервер, а не 200 отдельных потоков.
	· Фаза у каждой лампочки смещена вдоль гирлянды, поэтому огоньки
	  «бегут» волной по проводу, как у настоящей гирлянды.
	· Точечные источники света внутри лампочек пульсируют в такт.

	Производительность: обход ~200 объектов за кадр — дёшево.
	Если лампочек станет больше 600, поставь UPDATE_EVERY = 2.
]]

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local RunService = game:GetService("RunService")
local localPlayer = Players.LocalPlayer

local FOLDER_NAME = "GeneratedZoneDecorations"

-- ── настройки «дыхания» ─────────────────────────────────────────
local BASE_OPACITY  = 0.12   -- прозрачность в тёмной фазе (0 = ярко горит)
local SWING         = 0.36   -- амплитуда мигания
local SPEED         = 1.55   -- скорость волны, рад/с (период ~4с)
local PENDANT_SPEED = 0.85   -- подвески дышат медленнее
local PENDANT_SWING = 0.20
local LIGHT_MIN     = 0.30   -- яркость лампочки в тёмной фазе
local LIGHT_MAX     = 0.75
local UPDATE_EVERY  = 1      -- обновлять каждые N кадров

local bulbs = {}
local folderRef = nil
local frame = 0

local function collect()
	bulbs = {}
	folderRef = Workspace:FindFirstChild(FOLDER_NAME)
	if not folderRef then return end
	for _, obj in ipairs(folderRef:GetDescendants()) do
		if obj:IsA("BasePart")
			and obj.Name == "GarlandBulb"
			and obj:GetAttribute("GarlandPhase") ~= nil
		then
			table.insert(bulbs, {
				part    = obj,
				phase   = obj:GetAttribute("GarlandPhase"),
				pendant = obj:GetAttribute("GarlandKind") == "pendant",
				light   = obj:FindFirstChildOfClass("PointLight"),
				baseBri = (obj:FindFirstChildOfClass("PointLight")
					and obj:FindFirstChildOfClass("PointLight").Brightness) or nil,
				last    = -1,
			})
		end
	end
end

collect()

-- Сервер пересоздаёт папку при старте — подхватываем новую.
if folderRef then
	folderRef.AncestryChanged:Connect(function()
		task.wait(0.6)
		collect()
	end)
end
Workspace.ChildAdded:Connect(function(child)
	if child.Name == FOLDER_NAME then
		task.wait(0.6)
		collect()
	end
end)

local garlandsDisabledApplied = false
RunService.RenderStepped:Connect(function()
	local enabled = (not localPlayer) or (localPlayer:GetAttribute("Setting_GarlandsEnabled") ~= false)
	if not enabled then
		if not garlandsDisabledApplied then
			garlandsDisabledApplied = true
			for _, b in ipairs(bulbs) do
				if b.part and b.part.Parent then
					b.part.Transparency = 0.55
					b.last = 0.55
				end
				if b.light and b.light.Parent then
					b.light.Brightness = 0
				end
			end
		end
		return
	end
	if garlandsDisabledApplied then
		garlandsDisabledApplied = false
	end
	frame = frame + 1
	if frame % UPDATE_EVERY ~= 0 then return end
	if #bulbs == 0 then
		frame = 0
		collect() -- папка могла появиться позже
		return
	end

	local now = os.clock()
	for _, b in ipairs(bulbs) do
		local speed = b.pendant and PENDANT_SPEED or SPEED
		local swing = b.pendant and PENDANT_SWING or SWING

		-- 0…1 — синус с индивидуальной фазой вдоль гирлянды
		local wave = (math.sin(now * speed + b.phase) + 1) * 0.5
		local alpha = BASE_OPACITY + (1 - wave) * swing
		if alpha < 0 then alpha = 0 elseif alpha > 0.95 then alpha = 0.95 end

		-- Не пишем свойство, если изменение меньше 0.01 —
		-- это режет лишние записи в 3–4 раза.
		if math.abs(alpha - b.last) > 0.01 then
			b.part.Transparency = alpha
			b.last = alpha

			if b.light and b.baseBri then
				b.light.Brightness = LIGHT_MIN + wave * (LIGHT_MAX - LIGHT_MIN) * (b.baseBri / 1.0)
			end
		end
	end
end)

-- @AI-END