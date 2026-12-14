--[[
	PlayerSpeedClient.lua  («PlayerSpeedClient»)
	Тип: LocalScript — НОВЫЙ файл
	Где лежит: StarterPlayer > StarterPlayerScripts
	Назначение: базовая скорость передвижения игрока.

	[FIX 18] Раньше скорость нигде не задавалась скриптами: работал дефолт
	Roblox — Humanoid.WalkSpeed = 16 (и свойство StarterPlayer.CharacterWalkSpeed = 16
	в Studio). В присланных файлах проекта WalkSpeed не трогает ни один скрипт:
	ни зоны, ни античит, ни CharacterAdded, ни спринт (спринта в проекте нет).
	Поэтому базовая скорость теперь задаётся здесь — в одной константе.

	КАК ПОМЕНЯТЬ СКОРОСТЬ: изменить BASE_WALK_SPEED ниже и всё.
	Значение применяется при каждом спавне и само «лечится», если кто-то
	вернёт старые 16 (например, если в Studio в StarterPlayer стоит
	CharacterWalkSpeed = 16). Реальные бонусы/замедления других систем
	(если появятся) не ломаются: мы не перебиваем любую нестандартную
	скорость, а только возвращаем базу вместо устаревших 16.
]]

local Players = game:GetService("Players")

local player = Players.LocalPlayer

-- ══════════════════════════════════════════════════════════════════════════
--  НАСТРОЙКА: базовая скорость ходьбы (стандарт Roblox — 26 у NPC, 16 у игрока)
-- ══════════════════════════════════════════════════════════════════════════
local BASE_WALK_SPEED = 28

-- Сколько секунд после спавна следим за «откатом» скорости к старому дефолту
local SPAWN_GUARD_SECONDS = 6
-- Старое значение Roblox, которое считаем «сбросом к дефолту»
local LEGACY_WALK_SPEED = 16

local function applySpeed(humanoid)
	if not humanoid or not humanoid.Parent then
		return
	end
	if humanoid.Health <= 0 then
		return
	end
	if math.abs(humanoid.WalkSpeed - BASE_WALK_SPEED) < 0.01 then
		return
	end
	humanoid.WalkSpeed = BASE_WALK_SPEED
end

local function bindHumanoid(humanoid)
	if not humanoid then
		return
	end

	applySpeed(humanoid)
	-- Некоторые системы выставляют скорость чуть позже спавна — дублируем.
	task.delay(0.2, function()
		applySpeed(humanoid)
	end)
	task.delay(1, function()
		applySpeed(humanoid)
	end)

	local guardUntil = os.clock() + SPAWN_GUARD_SECONDS
	humanoid:GetPropertyChangedSignal("WalkSpeed"):Connect(function()
		if os.clock() > guardUntil then
			return
		end
		-- Уважаем чужие значения (ускорения/замедления), но не старый дефолт 16.
		if humanoid.WalkSpeed == LEGACY_WALK_SPEED then
			humanoid.WalkSpeed = BASE_WALK_SPEED
		end
	end)
end

local function onCharacter(character)
	local humanoid = character:FindFirstChildOfClass("Humanoid") or character:WaitForChild("Humanoid", 10)
	bindHumanoid(humanoid)
end

if player.Character then
	task.spawn(onCharacter, player.Character)
end
player.CharacterAdded:Connect(onCharacter)

-- Страховка: если скорость всё же кто-то вернул к 16 (сброс персонажа,
-- пересоздание Humanoid, чужой скрипт), возвращаем базовую.
task.spawn(function()
	while true do
		task.wait(5)
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if humanoid and humanoid.Health > 0 and humanoid.WalkSpeed == LEGACY_WALK_SPEED then
			humanoid.WalkSpeed = BASE_WALK_SPEED
		end
	end
end)
