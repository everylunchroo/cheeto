--!nonstrict
--[[
	SpectateController -- the missing client half of the Spectate event.

	`viewServer` / `unviewServer` (the Cmdr view/unview commands) have always
	fired Spectate at the executor, but nothing on the client listened, so both
	commands reported success and did nothing. This handles the payload:

		Spectate(targetPlayer)      -- start watching
		Spectate(nil, "STOP")       -- stop

	Camera only, like an admin "view": the local character still takes input, it
	just is not what the camera follows. Anything more would need a design
	decision (freeze the body? hide it?) that the commands do not imply.
]]

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local SpectateController = {}
SpectateController.StartOrder = 1

local LocalPlayer = Players.LocalPlayer

function SpectateController:Init(NetworkConnection)
	self._NetworkConnection = NetworkConnection

	-- Hide module --
	getfenv().script.Name = "\0"
	getfenv().script.Parent = Instance.new("Decal")
	getfenv().script = nil
end

function SpectateController:Start()
	local Connection = self._NetworkConnection

	task.spawn(function()
		local Watching: Player? = nil
		local Links: { RBXScriptConnection } = {}

		local function ReleaseLinks()
			for _, Link in Links do
				Link:Disconnect()
			end
			table.clear(Links)
		end

		local function SubjectFor(Player: Player?): Humanoid?
			local Character = Player and Player.Character
			return Character and Character:FindFirstChildOfClass("Humanoid")
		end

		--> Re-asserted rather than set once: respawns and camera swaps both reset
		--> CameraSubject back to the local character.
		local function PointCamera()
			local Camera = Workspace.CurrentCamera
			if not Camera then
				return
			end
			local Subject = SubjectFor(Watching or LocalPlayer)
			if Subject then
				Camera.CameraSubject = Subject
			end
		end

		local function StopWatching()
			if not Watching then
				return
			end
			Watching = nil
			ReleaseLinks()
			PointCamera()
		end

		local function BeginWatching(Target: Player)
			--> the server already refuses this, but the client should not trust it
			if Target == LocalPlayer then
				return
			end

			ReleaseLinks()
			Watching = Target
			PointCamera()

			table.insert(
				Links,
				Target.CharacterAdded:Connect(function()
					task.wait(0.25)
					if Watching == Target then
						PointCamera()
					end
				end)
			)

			--> our own respawn hands the camera back to us mid-spectate
			table.insert(
				Links,
				LocalPlayer.CharacterAdded:Connect(function()
					task.wait(0.25)
					if Watching == Target then
						PointCamera()
					end
				end)
			)

			--> never leave the camera on a player who left
			table.insert(
				Links,
				Players.PlayerRemoving:Connect(function(Leaving: Player)
					if Leaving == Target then
						StopWatching()
					end
				end)
			)
		end

		Connection:On("Spectate", function(Target: Player?, Mode: string?)
			if Mode == "STOP" or Target == nil then
				StopWatching()
			else
				BeginWatching(Target)
			end
		end)

		Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
			if Watching then
				task.wait()
				PointCamera()
			end
		end)
	end)
end

return SpectateController
