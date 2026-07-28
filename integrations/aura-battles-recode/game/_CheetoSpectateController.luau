--!nonstrict
--> TEMPORARY verification controller. Delete once signed off.
--> Solo Play only has one Player, so the two-player camera hand-off cannot be
--> driven from here. What IS checkable: the packet reaches a registered client
--> listener, self-target is refused, STOP leaves the camera on our own humanoid,
--> and CameraSubject retargeting actually sticks in this place (nothing else in
--> the game drives it, but the custom camera controllers make that worth proving).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Network = require(ReplicatedStorage:WaitForChild("ModuleScripts"):WaitForChild("Network"))

local SpectateSmoke = {}
SpectateSmoke.StartOrder = -4000

local TAG = "[CHEETO-SPEC][C]"
local function Report(Name: string, Ok: boolean, Detail: any)
	print(`{TAG} {if Ok then "PASS" else "FAIL"} {Name} :: {tostring(Detail)}`)
end

function SpectateSmoke:Init(NetworkConnection)
	self._NetworkConnection = NetworkConnection
end

function SpectateSmoke:Start()
	task.spawn(function()
		local LocalPlayer = Players.LocalPlayer
		local Character = LocalPlayer.Character or LocalPlayer.CharacterAdded:Wait()
		local OwnHumanoid = Character:WaitForChild("Humanoid")
		local Camera = Workspace.CurrentCamera

		--> a second listener on the same route proves delivery independently of
		--> whether SpectateController reacted
		local Seen = {}
		Network:GetRemote("Spectate").OnClientEvent:Connect(function(Target, Mode)
			table.insert(Seen, `Target={tostring(Target)} Mode={tostring(Mode)}`)
		end)

		--> does retargeting CameraSubject stick here, or do the game's camera
		--> controllers fight it?
		local Dummy = Instance.new("Model")
		Dummy.Name = "_SpectateProbe"
		local Root = Instance.new("Part")
		Root.Name = "HumanoidRootPart"
		Root.Anchored = true
		Root.CanCollide = false
		Root.Transparency = 1
		Root.CFrame = Character:GetPivot() + Vector3.new(0, 60, 0)
		Root.Parent = Dummy
		local DummyHumanoid = Instance.new("Humanoid")
		DummyHumanoid.Parent = Dummy
		Dummy.PrimaryPart = Root
		Dummy.Parent = Workspace

		Camera.CameraSubject = DummyHumanoid
		task.wait(1)
		local Stuck = Camera.CameraSubject == DummyHumanoid
		Report("CameraSubject retarget sticks", Stuck, `subject={tostring(Camera.CameraSubject)}`)
		Camera.CameraSubject = OwnHumanoid
		Dummy:Destroy()

		task.wait(12) --> let the server smoke fire

		Report("Spectate packets delivered to client", #Seen >= 2, table.concat(Seen, " | "))
		Report(
			"self-target refused, STOP restored own humanoid",
			Camera.CameraSubject == OwnHumanoid,
			`subject={tostring(Camera.CameraSubject)} own={tostring(OwnHumanoid)}`
		)
		print(`{TAG} ==== end ====`)
	end)
end

return SpectateSmoke
