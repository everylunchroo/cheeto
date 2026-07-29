--!nonstrict
--[[
	TEMPORARY encode benchmark. Delete once the runtime refactor is signed off.

	Measures the real server send path on this game's own generated modules --
	serialisation plus frame accounting, which is exactly what the shared-runtime
	refactor changes. The repo's CI encodeMs200/decodeMs200 numbers are simulated
	(Traffic * 0.006), so they are useless as a baseline; this is measured.

	Fires are batched across frames so the outgoing buffer flushes normally
	instead of growing into one absurd packet, and only the inner loops are
	timed -- the waits between batches are excluded.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Network = require(ReplicatedStorage:WaitForChild("ModuleScripts"):WaitForChild("Network"))

local TAG = "[CHEETO-BENCH]"
local BATCHES = 40
local PER_BATCH = 100

local Player = Players:GetPlayers()[1] or Players.PlayerAdded:Wait()
if not Player.Character then
	Player.CharacterAdded:Wait()
end
task.wait(8) --> let joins/boot traffic settle

local Struct = {
	TargetName = Player.Name,
	TargetPosition = Vector3.new(1, 2, 3),
	Angle = 1.5,
	TilePositions = { Vector3.new(4, 5, 6), Vector3.new(7, 8, 9), Vector3.new(1, 1, 1) },
	Altitude = 100,
	Distance = 200,
	Speed = 50,
	LockLead = 0.5,
	BombCount = 8,
	BombWindow = 2,
	FallTime = 1,
	PlayerSpread = 3,
	TileSpread = 4,
}

local Cells = buffer.create(64)
for i = 0, 60, 4 do
	buffer.writeu16(Cells, i, i)
	buffer.writeu16(Cells, i + 2, i + 1)
end

--> Each case is one send, so the reported figure is time per event encoded.
local Cases = {
	{
		Name = "PowerGain (single f64)",
		Run = function()
			Network:GetRemote("PowerGain"):FireClient(Player, 1234.5)
		end,
	},
	{
		Name = "UpdateUI (4x f64 tuple)",
		Run = function()
			Network:GetRemote("UpdateUI"):FireClient(Player, 1, 2, 3, 4)
		end,
	},
	{
		Name = "RollAura (string[9])",
		Run = function()
			Network:GetRemote("RollAura"):FireClient(Player, { "a", "b", "c", "d", "e", "f", "g", "h", "Winner" })
		end,
	},
	{
		Name = "TerritoryCells (64-byte buffer + enum)",
		Run = function()
			Network:GetRemote("TerritoryCells"):FireClient(Player, Player.UserId, Cells, "damage")
		end,
	},
	{
		Name = "RevengeStrikeFX (13-field struct + vector[3])",
		Run = function()
			Network:GetRemote("RevengeStrikeFX"):FireClient(Player, Struct)
		end,
	},
}

print(`{TAG} ==== begin ({BATCHES} batches x {PER_BATCH} sends) ====`)

for _, Case in Cases do
	--> warm up so the first-call cost of resolving the proxy is not counted
	for _ = 1, 50 do
		pcall(Case.Run)
	end
	task.wait()

	local Total = 0
	local Count = 0
	local Failed = false

	for _ = 1, BATCHES do
		local Start = os.clock()
		for _ = 1, PER_BATCH do
			local Ok = pcall(Case.Run)
			if not Ok then
				Failed = true
			end
		end
		Total += os.clock() - Start
		Count += PER_BATCH
		task.wait()
	end

	local PerOp = Total / Count
	print(
		`{TAG} {Case.Name}: {string.format("%.3f", PerOp * 1e6)} us/send  `
			.. `({Count} sends, {string.format("%.1f", Total * 1000)} ms total){if Failed
				then "  [SOME SENDS ERRORED]"
				else ""}`
	)
end

print(`{TAG} ==== end ====`)
