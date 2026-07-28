--!nonstrict
--> TEMPORARY verification controller. Delete once the migration is signed off.
--> Client-side security checks: the secure channel must establish, walkspeed
--> cheating must be self-corrected, and an IY fingerprint must get us kicked.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local SecuritySmoke = {}
SecuritySmoke.StartOrder = -2000 --> dead last

local TAG = "[CHEETO-SEC][C]"
local function Report(Name: string, Ok: boolean, Detail: any)
	print(`{TAG} {if Ok then "PASS" else "FAIL"} {Name} :: {tostring(Detail)}`)
end

function SecuritySmoke:Init() end

function SecuritySmoke:Start()
	task.spawn(function()
		local Security = ReplicatedStorage:WaitForChild("CheetoSecurity")
		local SecureChannel = require(Security.SecureChannel)
		local MovementConfig = require(Security.MovementConfig)

		--> handshake must complete over the Cheeto transport
		local Deadline = os.clock() + 20
		repeat
			task.wait(0.25)
		until SecureChannel.established() or os.clock() > Deadline
		Report(
			"secure channel handshake",
			SecureChannel.established(),
			`took {string.format("%.1fs", os.clock() - (Deadline - 20))}`
		)
		if not SecureChannel.established() then
			return
		end

		--> grace hook is wired (the detectors registered a control listener)
		Report("onControl exposed", type(SecureChannel.onControl) == "function", "function")

		local Player = Players.LocalPlayer
		local Character = Player.Character or Player.CharacterAdded:Wait()
		local Humanoid = Character:WaitForChild("Humanoid")

		task.wait(35) --> let the server smoke's teleport test finish first

		--> walkspeed exploit: the AC should pull it back to the cap, not kick
		local Cap = MovementConfig.Basic.MaxWalkSpeed
		Humanoid.WalkSpeed = 250
		local Corrected, Waited = false, 0
		repeat
			task.wait(0.25)
			Waited += 0.25
			if Humanoid.WalkSpeed <= Cap + 0.01 then
				Corrected = true
			end
		until Corrected or Waited > 8
		Report("walkspeed self-corrected", Corrected, `250 -> {Humanoid.WalkSpeed} (cap {Cap}) in {Waited}s`)
		Report("not kicked for one walkspeed spike", Player.Parent ~= nil, "still connected")

		task.wait(3)

		--> IY fingerprint: a verified detection must kick. This ends the session,
		--> so it runs last.
		print(`{TAG} planting an IY fingerprint -- a kick here is a PASS`)
		--> matches the brand-text signal, which keys off .Text (not instance names)
		local Gui = Instance.new("ScreenGui")
		local Label = Instance.new("TextLabel")
		Label.Text = "Infinite Yield"
		Label.Parent = Gui
		Gui.Parent = Player:WaitForChild("PlayerGui")

		task.wait(12)
		Report(
			"IY fingerprint kicked the client",
			Player.Parent == nil,
			if Player.Parent == nil then "kicked" else "STILL CONNECTED (detector missed it)"
		)
	end)
end

return SecuritySmoke
