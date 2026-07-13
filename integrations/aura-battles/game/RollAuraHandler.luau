--!nonstrict
-- Crate roll reel: a centred, CS:GO / Sol's-RNG style horizontal spinner.
-- The strip of rarity-coloured cards scrolls and decelerates under a gold marker,
-- ticking per card as it slows, then pops + flashes + reveals the winning aura.
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ModuleScripts = ReplicatedStorage:WaitForChild("ModuleScripts")
local Network = require(ModuleScripts:WaitForChild("Network"))
local AuraIndex = require(ModuleScripts:WaitForChild("AuraIndex"))

local RollAura = Network:GetRemote("RollAura")
local SetWindow = Network:GetBindable("SetWindow")

local ScreenGui = script.Parent
local AuraTitles = script:WaitForChild("AuraTitles")

-- ---------------- config ----------------
local CARD_W, CARD_H, GAP = 148, 148, 16
local PITCH = CARD_W + GAP
local VIEW_H = 190
local TOTAL = 52          -- cards on the strip
local WINNER = 46         -- winner lands on this card (1-based)
local SPIN_TIME = 5.0
local HOLD_TIME = 2.6
local DIM = Color3.fromRGB(11, 13, 19)

local SOUND_TICK = "rbxassetid://7148585764"    -- in-game ClickSound
local SOUND_REVEAL = "rbxassetid://10066947742" -- in-game PurchaseSound

-- rarity -> {bright, deep}
local RARITY = {
	Common    = { Color3.fromRGB(154, 162, 176), Color3.fromRGB(92, 100, 114) },
	Uncommon  = { Color3.fromRGB(96, 216, 132),  Color3.fromRGB(36, 118, 68) },
	Rare      = { Color3.fromRGB(80, 152, 255),  Color3.fromRGB(28, 72, 168) },
	Epic      = { Color3.fromRGB(182, 104, 248), Color3.fromRGB(94, 40, 152) },
	Legendary = { Color3.fromRGB(255, 184, 54),  Color3.fromRGB(168, 102, 8) },
	Mythical  = { Color3.fromRGB(255, 82, 98),   Color3.fromRGB(150, 26, 42) },
	Insane    = { Color3.fromRGB(255, 74, 206),  Color3.fromRGB(150, 20, 122) },
}
local REVEAL_PITCH = {
	Common = 1.06, Uncommon = 1.03, Rare = 1.0, Epic = 0.96,
	Legendary = 0.92, Mythical = 0.88, Insane = 0.84,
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
	if name ~= "Default" then POOL[#POOL + 1] = name end
end

-- ---------------- helpers ----------------
local function playSound(id, volume, speed)
	local s = Instance.new("Sound")
	s.SoundId = id
	s.Volume = volume or 0.5
	s.PlaybackSpeed = speed or 1
	s.Parent = SoundService
	s:Play()
	s.Ended:Once(function() s:Destroy() end)
	task.delay(5, function() if s.Parent then s:Destroy() end end)
end

local function corner(inst, r)
	local c = Instance.new("UICorner"); c.CornerRadius = UDim.new(0, r or 12); c.Parent = inst
end

local function makeCard(name, parent, index)
	local cols = colorsOf(name)
	local card = Instance.new("Frame")
	card.Size = UDim2.fromOffset(CARD_W, CARD_H)
	card.AnchorPoint = Vector2.new(0.5, 0.5) -- centred so the winner pop grows from the middle, not rightward
	card.Position = UDim2.new(0, (index - 1) * PITCH + CARD_W / 2, 0.5, 0)
	card.BackgroundColor3 = cols[1]
	card.BorderSizePixel = 0
	card.ZIndex = 52
	card.Parent = parent
	corner(card, 12)

	local grad = Instance.new("UIGradient")
	grad.Rotation = 90
	grad.Color = ColorSequence.new(cols[1], cols[2])
	grad.Parent = card

	local stroke = Instance.new("UIStroke")
	stroke.Color = cols[1]
	stroke.Thickness = 2
	stroke.Transparency = 0.15
	stroke.Parent = card

	local gloss = Instance.new("Frame")
	gloss.Size = UDim2.new(1, 0, 0.4, 0)
	gloss.BackgroundColor3 = Color3.new(1, 1, 1)
	gloss.BackgroundTransparency = 0.87
	gloss.BorderSizePixel = 0
	gloss.ZIndex = 53
	gloss.Parent = card
	corner(gloss, 12)

	local bar = Instance.new("Frame")
	bar.AnchorPoint = Vector2.new(0.5, 1)
	bar.Position = UDim2.new(0.5, 0, 1, -8)
	bar.Size = UDim2.new(1, -22, 0, 6)
	bar.BackgroundColor3 = cols[1]
	bar.BorderSizePixel = 0
	bar.ZIndex = 54
	bar.Parent = card
	corner(bar, 3)

	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.AnchorPoint = Vector2.new(0.5, 0.5)
	label.Position = UDim2.new(0.5, 0, 0.5, -4)
	label.Size = UDim2.new(1, -14, 0, 42)
	label.Font = Enum.Font.GothamBold
	label.TextScaled = true
	label.TextColor3 = Color3.new(1, 1, 1)
	label.Text = name
	label.ZIndex = 54
	label.Parent = card
	local ls = Instance.new("UIStroke"); ls.Thickness = 2; ls.Color = Color3.new(0, 0, 0); ls.Transparency = 0.3; ls.Parent = label
	local lc = Instance.new("UITextSizeConstraint"); lc.MaxTextSize = 21; lc.Parent = label

	return card
end

local function edgeFade(parent, side)
	local f = Instance.new("Frame")
	f.Size = UDim2.new(0.16, 0, 1, 0)
	f.BackgroundColor3 = DIM
	f.BorderSizePixel = 0
	f.ZIndex = 56
	f.Parent = parent
	if side == "left" then
		f.Position = UDim2.fromScale(0, 0)
	else
		f.AnchorPoint = Vector2.new(1, 0)
		f.Position = UDim2.fromScale(1, 0)
	end
	local g = Instance.new("UIGradient")
	g.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, side == "left" and 0 or 1),
		NumberSequenceKeypoint.new(1, side == "left" and 1 or 0),
	})
	g.Parent = f
end

-- ---------------- roll ----------------
local rolling = false
local queue = {}

local function runRoll(DataTable)
	rolling = true
	local camera = workspace.CurrentCamera
	local centerX = camera.ViewportSize.X / 2
	local winnerName = DataTable[#DataTable]
	local cols = colorsOf(winnerName)

	SetWindow:Fire("RollAura")

	local root = Instance.new("Frame")
	root.Name = "ReelRoot"
	root.Size = UDim2.fromScale(1, 1)
	root.BackgroundColor3 = Color3.new(0, 0, 0)
	root.BackgroundTransparency = 1
	root.BorderSizePixel = 0
	root.ZIndex = 50
	root.Parent = ScreenGui
	TweenService:Create(root, TweenInfo.new(0.35), { BackgroundTransparency = 0.5 }):Play()

	local view = Instance.new("Frame")
	view.Name = "Viewport"
	view.AnchorPoint = Vector2.new(0.5, 0.5)
	view.Position = UDim2.fromScale(0.5, 0.5)
	view.Size = UDim2.new(1, 0, 0, VIEW_H)
	view.BackgroundColor3 = DIM
	view.BackgroundTransparency = 0.12
	view.BorderSizePixel = 0
	view.ClipsDescendants = true
	view.ZIndex = 51
	view.Parent = root

	local topLine = Instance.new("Frame")
	topLine.Size = UDim2.new(1, 0, 0, 3); topLine.BackgroundColor3 = cols[1]; topLine.BorderSizePixel = 0; topLine.ZIndex = 57; topLine.Parent = view
	local botLine = topLine:Clone(); botLine.AnchorPoint = Vector2.new(0, 1); botLine.Position = UDim2.fromScale(0, 1); botLine.Parent = view

	local strip = Instance.new("Frame")
	strip.Name = "Strip"
	strip.AnchorPoint = Vector2.new(0, 0.5)
	strip.Position = UDim2.new(0, 0, 0.5, 0)
	strip.Size = UDim2.fromOffset(TOTAL * PITCH, CARD_H)
	strip.BackgroundTransparency = 1
	strip.ZIndex = 52
	strip.Parent = view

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
		cards[i] = makeCard(name, strip, i)
	end

	edgeFade(view, "left")
	edgeFade(view, "right")

	-- center marker (in root, so it isn't clipped)
	local marker = Instance.new("Frame")
	marker.AnchorPoint = Vector2.new(0.5, 0.5)
	marker.Position = UDim2.fromScale(0.5, 0.5)
	marker.Size = UDim2.new(0, 4, 0, VIEW_H + 20)
	marker.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	marker.BorderSizePixel = 0
	marker.ZIndex = 60
	marker.Parent = root
	corner(marker, 2)
	local function diamond(atTop)
		local d = Instance.new("Frame")
		d.AnchorPoint = Vector2.new(0.5, 0.5)
		d.Size = UDim2.fromOffset(18, 18)
		d.Rotation = 45
		d.BackgroundColor3 = Color3.fromRGB(255, 210, 80)
		d.BorderSizePixel = 0
		d.ZIndex = 61
		d.Position = UDim2.new(0.5, 0, 0.5, (atTop and -1 or 1) * (VIEW_H / 2 + 10))
		d.Parent = root
	end
	diamond(true); diamond(false)

	-- offsets so a given card centers under the marker
	local function offsetForCard(i, extra)
		return centerX - ((i - 1) * PITCH + CARD_W / 2) + (extra or 0)
	end
	local startX = offsetForCard(3)
	local landJitter = (math.random() - 0.5) * CARD_W * 0.5
	local endX = offsetForCard(WINNER, landJitter)
	strip.Position = UDim2.new(0, startX, 0.5, 0)

	-- per-card tick as the marker crosses card centres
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

	local tween = TweenService:Create(strip,
		TweenInfo.new(SPIN_TIME, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
		{ Position = UDim2.new(0, endX, 0.5, 0) })
	tween:Play()
	tween.Completed:Wait()
	conn:Disconnect()

	-- reveal
	local winCard = cards[WINNER]
	TweenService:Create(winCard, TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
		{ Size = UDim2.fromOffset(CARD_W * 1.18, CARD_H * 1.18) }):Play()
	local ws = winCard:FindFirstChildOfClass("UIStroke")
	if ws then ws.Thickness = 5; ws.Transparency = 0 end

	local flash = Instance.new("Frame")
	flash.Size = UDim2.fromScale(1, 1); flash.BackgroundColor3 = cols[1]
	flash.BackgroundTransparency = 0.4; flash.BorderSizePixel = 0; flash.ZIndex = 70; flash.Parent = root
	TweenService:Create(flash, TweenInfo.new(0.55), { BackgroundTransparency = 1 }):Play()

	playSound(SOUND_REVEAL, 0.7, REVEAL_PITCH[rarityOf(winnerName)] or 1)

	-- big styled name (reuse the fancy AuraTitle when it exists)
	local big
	local styled = AuraTitles:FindFirstChild(winnerName)
	if styled then
		big = styled:Clone()
	else
		big = Instance.new("TextLabel")
		big.Font = Enum.Font.GothamBlack
		big.TextColor3 = Color3.new(1, 1, 1)
		big.Text = winnerName
		local st = Instance.new("UIStroke"); st.Thickness = 3; st.Parent = big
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
	TweenService:Create(big, TweenInfo.new(0.38, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
		{ Size = finalSize, TextTransparency = 0 }):Play()

	local sub = Instance.new("TextLabel")
	sub.AnchorPoint = Vector2.new(0.5, 0.5)
	sub.Position = UDim2.new(0.5, 0, 0.5, VIEW_H / 2 + 46)
	sub.Size = UDim2.fromScale(0.4, 0.05)
	sub.BackgroundTransparency = 1
	sub.TextScaled = true
	sub.Font = Enum.Font.GothamBold
	sub.TextColor3 = cols[1]
	sub.Text = string.upper(rarityOf(winnerName))
	sub.ZIndex = 66
	sub.Parent = root
	local ss = Instance.new("UIStroke"); ss.Thickness = 2; ss.Transparency = 0.2; ss.Parent = sub
	local sc = Instance.new("UITextSizeConstraint"); sc.MaxTextSize = 26; sc.Parent = sub

	task.wait(HOLD_TIME)

	SetWindow:Fire("Auto")
	for _, d in root:GetDescendants() do
		if d:IsA("GuiObject") then
			pcall(function() TweenService:Create(d, TweenInfo.new(0.35), { BackgroundTransparency = 1 }):Play() end)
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
	if type(DataTable) ~= "table" or #DataTable == 0 then return end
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
