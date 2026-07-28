--!nonstrict
--[[
	CheetoBridge -- supplies the two shared helpers the game calls but never
	defines.

	`shared.teleportPlayer` and `shared.applyGrace` are called from WindHandler,
	DashAbility, Swap, the teleport Cmdr command and the Teleport tool, but no
	script in the place assigns them, so every one of those paths was erroring.
	They exist here because both are really anti-cheat concerns: a server-driven
	teleport looks exactly like a CFrame exploit unless the client's movement
	detectors are told to pause scoring across it.

	Grace is advisory and client-side by design: the movement detectors are
	client-side self-correction, so the grace that suppresses them is too. It
	cannot be used to bypass a server-side check, because there isn't one here.

	Source of truth: C:\dev\cheeto\integrations\aura-battles-recode\security\CheetoBridge.server.luau
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Security = ReplicatedStorage:WaitForChild("CheetoSecurity")
local MovementConfig = require(Security.MovementConfig)

local Network = require(ReplicatedStorage:WaitForChild("ModuleScripts"):WaitForChild("Network"))
local Control = Network:GetRemote("SecControl")

local function applyGrace(player: Player, seconds: number?)
	if typeof(player) ~= "Instance" or not player:IsA("Player") then
		return
	end
	Control:FireClient(player, "grace", seconds or MovementConfig.TeleportGraceSeconds)
end

--> Grace goes out BEFORE the move so the detector is already paused when the
--> position jumps; a message arriving after the jump would be too late.
local function teleportPlayer(player: Player, target: CFrame)
	if typeof(player) ~= "Instance" or not player:IsA("Player") then
		return
	end
	if typeof(target) ~= "CFrame" then
		return
	end

	local character = player.Character
	if not character then
		return
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if not root then
		return
	end

	applyGrace(player, MovementConfig.TeleportGraceSeconds)
	character:PivotTo(target)
	--> a carried-over velocity would fling the player straight back out
	root.AssemblyLinearVelocity = Vector3.zero
end

shared.applyGrace = applyGrace
shared.teleportPlayer = teleportPlayer
