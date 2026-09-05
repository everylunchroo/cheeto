--!strict
-- The one always-present client runtime. Visual UI stays in ServerStorage until
-- this authenticated, rate-limited request succeeds.

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local Network = require(ReplicatedStorage:WaitForChild("CheetoNetwork"):WaitForChild("Client"))
local phaseValue = ReplicatedStorage:WaitForChild("RoundState"):WaitForChild("Phase")

local readinessRoot = ReplicatedStorage:WaitForChild("LoadingReadiness")
local ReadinessService = require(readinessRoot:WaitForChild("ReadinessService"))
local clientBootstrap = ReadinessService.RegisterSystem("ClientBootstrap", "Client")
local characterReady = ReadinessService.RegisterSystem("CharacterReady", "Client")
local initialWorldReady = ReadinessService.RegisterSystem("InitialWorldReady", "Client")
readinessRoot.ClientRegistrationComplete.Value = false
clientBootstrap.Value = false
characterReady.Value = false
initialWorldReady.Value = false
RunService.Heartbeat:Wait()
clientBootstrap.Value = true
task.spawn(function()
	local character = player.Character or player.CharacterAdded:Wait()
	local humanoid = character:WaitForChild("Humanoid", 20)
	local rootPart = character:WaitForChild("HumanoidRootPart", 20)
	if humanoid and rootPart then
		characterReady.Value = true
		if Workspace.StreamingEnabled then
			pcall(player.RequestStreamAroundAsync, player, rootPart.Position, 12)
		end
		initialWorldReady.Value = true
	end
	RunService.Heartbeat:Wait()
	RunService.Heartbeat:Wait()
	readinessRoot.ClientRegistrationComplete.Value = true
end)

Network.Security.OnIntegritySample(function()
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	return playerGui.Parent == player and (not humanoid or humanoid.Health >= 0)
end)

local function requestUI()
	local hasVisuals = playerGui:FindFirstChild("Interface") ~= nil and playerGui:FindFirstChild("Frames") ~= nil
	local runtime = playerGui:FindFirstChild("BombBattlesClientRuntime")
	local hasRuntime = runtime ~= nil
		and runtime:FindFirstChild("BombBattlesGuiController") ~= nil
		and runtime:FindFirstChild("BombBattlesGuiConfig") ~= nil
	if not hasVisuals or not hasRuntime then
		Network.RequestUI.Fire("All")
	end
end

requestUI()
task.delay(2.5, requestUI)
player.CharacterAdded:Connect(function()
	task.delay(0.5, requestUI)
end)

local function swing(_, inputState: Enum.UserInputState)
	if inputState == Enum.UserInputState.Begin and phaseValue.Value == "FinalDuel" then
		Network.DuelSwingRequest.Fire(nil)
	end
	return Enum.ContextActionResult.Pass
end

ContextActionService:BindAction(
	"BombBattlesDuelSwing",
	swing,
	true,
	Enum.UserInputType.MouseButton1,
	Enum.KeyCode.ButtonR2,
	Enum.KeyCode.F
)
ContextActionService:SetTitle("BombBattlesDuelSwing", "SWING")
ContextActionService:SetPosition("BombBattlesDuelSwing", UDim2.fromScale(0.82, 0.72))
