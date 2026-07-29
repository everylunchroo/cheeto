--!nonstrict
-- Crate roll reel. The visuals live as editable GUI in StarterGui.RollAura:
--   * CardTemplate  - one reel card (cloned per aura, recoloured by rarity)
--   * ReelTemplate  - the container (Viewport/Strip/Marker/Diamonds/Fades/Flash/RaritySub)
-- This script only clones those templates, fills per-aura content, and runs the
-- decelerating spin + per-card ticks + winner reveal.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")

local ModuleScripts = ReplicatedStorage:WaitForChild("ModuleScripts")
local AuraIndex = require(ModuleScripts:WaitForChild("AuraIndex"))
local Network = require(ModuleScripts:WaitForChild("Network"))

local RollAura = Network:GetRemote("RollAura")
local SetWindow = Network:GetBindable("SetWindow")

local ScreenGui = script.Parent
local AuraTitles = script:WaitForChild("AuraTitles")
local ReelTemplate = ScreenGui:WaitForChild("ReelTemplate")
local CardTemplate = ScreenGui:WaitForChild("CardTemplate")

-- must match the templates
local CARD_W, PITCH, VIEW_H = 148, 164, 190
local TOTAL, WINNER = 52, 46
local SPIN_TIME, HOLD_TIME = 5.0, 2.6
local SOUND_TICK = "rbxassetid://7148585764"
local SOUND_REVEAL = "rbxassetid://10066947742"

local RARITY = {
	Common = { Color3.fromRGB(154, 162, 176), Color3.fromRGB(92, 100, 114) },
	Uncommon = { Color3.fromRGB(96, 216, 132), Color3.fromRGB(36, 118, 68) },
	Rare = { Color3.fromRGB(80, 152, 255), Color3.fromRGB(28, 72, 168) },
	Epic = { Color3.fromRGB(182, 104, 248), Color3.fromRGB(94, 40, 152) },
	Legendary = { Color3.fromRGB(255, 184, 54), Color3.fromRGB(168, 102, 8) },
	Mythical = { Color3.fromRGB(255, 82, 98), Color3.fromRGB(150, 26, 42) },
	Insane = { Color3.fromRGB(255, 74, 206), Color3.fromRGB(150, 20, 122) },
}
local REVEAL_PITCH = {
	Common = 1.06,
	Uncommon = 1.03,
	Rare = 1.0,
	Epic = 0.96,
	Legendary = 0.92,
	Mythical = 0.88,
	Insane = 0.84,
}
local function rarityOf(name)
	local d = AuraIndex.Data[name]
	return (d and d.Rarity) or "Common"
end
local function colorsOf(name)
	return RARITY[rarityOf(name)] or RARITY.Common
end

local POOL = {}
for name in pairs(AuraIndex.Data) do
	if name ~= "Default" then
		POOL[#POOL + 1] = name
	end
end

local function playSound(id, volume, speed)
	local s = Instance.new("Sound")
	s.SoundId = id
	s.Volume = volume or 0.5
	s.PlaybackSpeed = speed or 1
	s.Parent = SoundService
	s:Play()
	s.Ended:Once(function()
		s:Destroy()
	end)
	task.delay(5, function()
		if s.Parent then
			s:Destroy()
		end
	end)
end

-- recolour a cloned CardTemplate for its aura and place it on the strip
local function styleCard(card, name, index)
	local cols = colorsOf(name)
	-- fixed px: the reel pitch math needs exact card widths (a Studio auto-scale
	-- plugin rewrites the stored template size to scale; re-assert at runtime).
	card.Size = UDim2.fromOffset(CARD_W, CARD_W)
	card.Position = UDim2.new(0, (index - 1) * PITCH + CARD_W / 2, 0.5, 0)
	card.BackgroundColor3 = cols[1]
	local grad = card:FindFirstChildOfClass("UIGradient")
	if grad then
		grad.Color = ColorSequence.new(cols[1], cols[2])
	end
	local stroke = card:FindFirstChildOfClass("UIStroke")
	if stroke then
		stroke.Color = cols[1]
	end
	local bar = card:FindFirstChild("Bar")
	if bar then
		bar.BackgroundColor3 = cols[1]
	end
	local label = card:FindFirstChild("Label")
	if label then
		label.Text = name
	end
	card.Visible = true
end

local rolling = false
local queue = {}

local function runRoll(DataTable)
	rolling = true
	local camera = workspace.CurrentCamera
	local centerX = camera.ViewportSize.X / 2
	local winnerName = DataTable[#DataTable]
	local cols = colorsOf(winnerName)

	SetWindow:Fire("RollAura")

	local root = ReelTemplate:Clone()
	root.Name = "ReelRoot"
	root.BackgroundTransparency = 1
	root.Visible = true
	root.Parent = ScreenGui
	TweenService:Create(root, TweenInfo.new(0.35), { BackgroundTransparency = 0.5 }):Play()

	local view = root.Viewport
	local strip = view.Strip
	view.TopLine.BackgroundColor3 = cols[1]
	view.BottomLine.BackgroundColor3 = cols[1]

	local cards = {}
	for i = 1, TOTAL do
		local name
		if i == WINNER then
			name = winnerName
		elseif i >= WINNER - 8 and i < WINNER then
			name = DataTable[i - (WINNER - 9)] or POOL[math.random(1, #POOL)]
		else
			name = POOL[math.random(1, #POOL)]
		end
		local card = CardTemplate:Clone()
		styleCard(card, name, i)
		card.Parent = strip
		cards[i] = card
	end

	local function offsetForCard(i, extra)
		return centerX - ((i - 1) * PITCH + CARD_W / 2) + (extra or 0)
	end
	local startX = offsetForCard(3)
	local landJitter = (math.random() - 0.5) * CARD_W * 0.5
	local endX = offsetForCard(WINNER, landJitter)
	strip.Position = UDim2.new(0, startX, 0.5, 0)

	local lastIdx
	local conn = RunService.RenderStepped:Connect(function()
		local x = strip.Position.X.Offset
		local idx = math.floor((centerX - x - CARD_W / 2) / PITCH + 0.5) + 1
		if lastIdx == nil then
			lastIdx = idx
		elseif idx ~= lastIdx then
			lastIdx = idx
			playSound(SOUND_TICK, 0.32, 0.92 + math.random() * 0.16)
		end
	end)

	local tween = TweenService:Create(
		strip,
		TweenInfo.new(SPIN_TIME, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
		{ Position = UDim2.new(0, endX, 0.5, 0) }
	)
	tween:Play()
	tween.Completed:Wait()
	conn:Disconnect()

	-- reveal
	local winCard = cards[WINNER]
	TweenService:Create(
		winCard,
		TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
		{ Size = UDim2.fromOffset(CARD_W * 1.18, CARD_W * 1.18) }
	):Play()
	local ws = winCard:FindFirstChildOfClass("UIStroke")
	if ws then
		ws.Thickness = 5
		ws.Transparency = 0
	end

	local flash = root.Flash
	flash.BackgroundColor3 = cols[1]
	flash.BackgroundTransparency = 0.4
	flash.Visible = true
	TweenService:Create(flash, TweenInfo.new(0.55), { BackgroundTransparency = 1 }):Play()

	playSound(SOUND_REVEAL, 0.7, REVEAL_PITCH[rarityOf(winnerName)] or 1)

	local big
	local styled = AuraTitles:FindFirstChild(winnerName)
	if styled then
		big = styled:Clone()
	else
		big = Instance.new("TextLabel")
		big.Font = Enum.Font.GothamBlack
		big.TextColor3 = Color3.new(1, 1, 1)
		big.Text = winnerName
		local st = Instance.new("UIStroke")
		st.Thickness = 3
		st.Parent = big
	end
	big.AnchorPoint = Vector2.new(0.5, 0.5)
	big.Position = UDim2.new(0.5, 0, 0.5, -VIEW_H / 2 - 66)
	big.Size = UDim2.fromScale(0.62, 0.11)
	big.TextScaled = true
	big.Visible = true
	big.ZIndex = 66
	big.TextTransparency = 1
	big.Parent = root
	local finalSize = big.Size
	big.Size = UDim2.fromScale(finalSize.X.Scale * 0.6, finalSize.Y.Scale * 0.6)
	TweenService:Create(
		big,
		TweenInfo.new(0.38, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
		{ Size = finalSize, TextTransparency = 0 }
	):Play()

	local sub = root.RaritySub
	sub.Text = string.upper(rarityOf(winnerName))
	sub.TextColor3 = cols[1]
	sub.Visible = true

	task.wait(HOLD_TIME)

	SetWindow:Fire("Auto")
	for _, d in root:GetDescendants() do
		if d:IsA("GuiObject") then
			pcall(function()
				TweenService:Create(d, TweenInfo.new(0.35), { BackgroundTransparency = 1 }):Play()
			end)
			if d:IsA("TextLabel") then
				TweenService:Create(d, TweenInfo.new(0.35), { TextTransparency = 1 }):Play()
			end
		end
	end
	local fade = TweenService:Create(root, TweenInfo.new(0.4), { BackgroundTransparency = 1 })
	fade:Play()
	fade.Completed:Wait()
	root:Destroy()
	rolling = false
end

RollAura.OnClientEvent:Connect(function(DataTable)
	if type(DataTable) ~= "table" or #DataTable == 0 then
		return
	end
	table.insert(queue, DataTable)
	if not rolling then
		task.spawn(function()
			while #queue > 0 do
				local dt = table.remove(queue, 1)
				local ok, err = pcall(runRoll, dt)
				if not ok then
					warn("[RollReel] " .. tostring(err))
					rolling = false
				end
			end
		end)
	end
end)
