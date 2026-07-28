--!nonstrict
--> TEMPORARY verification script. Delete once the migration is signed off.
--> Checks the bridge and the legit-teleport path. IY-detection and walkspeed
--> self-correction are exercised client-side by _CheetoSmokeController.

local Players = game:GetService("Players")

local TAG = "[CHEETO-SEC][S]"
local function Report(Name: string, Ok: boolean, Detail: any)
	print(`{TAG} {if Ok then "PASS" else "FAIL"} {Name} :: {tostring(Detail)}`)
end

local Player = Players:GetPlayers()[1] or Players.PlayerAdded:Wait()
if not Player.Character then
	Player.CharacterAdded:Wait()
end
task.wait(6)

print(`{TAG} ==== begin ====`)

--> the two helpers the game calls but never defined
Report("shared.applyGrace defined", type(shared.applyGrace) == "function", type(shared.applyGrace))
Report("shared.teleportPlayer defined", type(shared.teleportPlayer) == "function", type(shared.teleportPlayer))

local Root = Player.Character and Player.Character:FindFirstChild("HumanoidRootPart")
if Root then
	local Before = Root.Position
	local Target = Before + Vector3.new(0, 150, 0)

	local Ok = pcall(function()
		shared.teleportPlayer(Player, CFrame.new(Target))
	end)
	task.wait(0.5)
	local Moved = (Root.Position - Before).Magnitude
	Report("teleportPlayer moved the character", Ok and Moved > 100, `moved {string.format("%.1f", Moved)} studs`)

	--> put them back so the rest of the session is normal
	task.wait(1)
	pcall(function()
		shared.teleportPlayer(Player, CFrame.new(Before))
	end)
end

Report(
	"applyGrace accepts a bad argument safely",
	pcall(function()
		shared.applyGrace(nil, 1)
	end),
	"no error"
)

print(`{TAG} ==== end ==== (watch for a kick: none should happen)`)

--> If the movement AC were false-flagging the teleport, the player would be
--> kicked within the report window. Report survival after that window.
task.wait(20)
local Survived = Player.Parent ~= nil
Report(
	"player survived 20s after a server teleport",
	Survived,
	if Survived then "not kicked" else "KICKED -- false positive"
)
