--!nonstrict
--[[
	ARCHIVE ONLY -- NOT INSTALLED, NOT REQUIRED BY ANYTHING.

	This is ajbeaver's hand-rolled `ReplicatedStorage.Packets` exactly as it stood
	in the live place on 2026-07-29, captured verbatim before the Cheeto-backed shim
	(game/Packets.luau) replaced it in place.

	It is kept because ServerStorage.StaleCheetos preserved everything else that was
	swapped out -- Network, IYGuard, Policies, Bridge, ServerConnections, CheetoNet,
	CheetoSecurity -- but NOT this module, so overwriting it left no copy anywhere.
	Saving the place would have made that permanent.

	To roll back to the Packet library: restore this as ReplicatedStorage.Packets and
	move the StaleCheetos children back out. Note that rolling back also restores the
	six live bugs the audit found (see the reinstall commit message): the ~12 scripts
	requiring the deleted ModuleScripts.Network, the two `:FireServer` calls this
	library has no method for, the dropped second argument on UpdateInventory /
	UpdateClasses / Spectate, and the undeclared AuraGain.

	Two bugs are visible in the source below on their own terms:
	  - `UpdateClasses` and `GetClasses` are both declared with the wire name
	    "GetClasses", and the library keys packets by name, so one overwrites the
	    other in its registry.
	  - `Spectate` declares a single type while /unview sends (nil, "STOP") and the
	    client listener takes (Target, Mode).
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ModuleScripts = ReplicatedStorage:WaitForChild("ModuleScripts")
local Packet = require(ModuleScripts:WaitForChild("Packet"))

return {
	-- Events --
	UpdateUI = Packet("UpdateUI", Packet.Any),
	UpdateInventory = Packet("UpdateInventory", Packet.Any),
	RegisterKill = Packet("RegisterKill"),
	Jail = Packet("Jail"),
	EquipAura = Packet("EquipAura", Packet.String),
	CratesReady = Packet("CratesReady", Packet.Any),
	DeathOptions = Packet("DeathOptions", Packet.Any),
	EquipClass = Packet("EquipClass", Packet.String),
	PowerGain = Packet("PowerGain", Packet.NumberF32),
	RollAura = Packet("RollAura", Packet.Any),
	RevengeStrikeFX = Packet("RevengeStrikeFX", Packet.Any),
	PaintTerritory = Packet("PaintTerritory", Packet.Any),
	TerritoryCells = Packet("TerritoryCells", Packet.Any, Packet.BufferLong, Packet.String),
	TerritoryReady = Packet("TerritoryReady"),
	GlobalMessage = Packet("GlobalMessage", Packet.StringLong),
	ServerMessage = Packet("ServerMessage", Packet.StringLong),
	Spectate = Packet("Spectate", Packet.Instance),
	Track = Packet("Track", Packet.Any),
	Untrack = Packet("Untrack", Packet.Any),
	UpdateClasses = Packet("GetClasses", Packet.Any),

	-- Functions --
	GetBalance = Packet("GetBalance"):Response(Packet.Any),
	GetInventory = Packet("GetInventory"):Response(Packet.Any),
	GetClasses = Packet("GetClasses"):Response(Packet.Any),
}
