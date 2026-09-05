--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local player = Players.LocalPlayer
local state = ReplicatedStorage:WaitForChild("RoundState")
local phase = state:WaitForChild("Phase") :: StringValue
local bombHolder = state:WaitForChild("BombHolder") :: StringValue
local bombTime = state:WaitForChild("BombTime") :: NumberValue
local Network = require(ReplicatedStorage:WaitForChild("CheetoNetwork"):WaitForChild("Client"))

local gui = script.Parent :: ScreenGui
local container = gui:WaitForChild("Container") :: GuiObject
local holderLabel = container:WaitForChild("Holder") :: TextLabel
local timerLabel = container:WaitForChild("Timer") :: TextLabel
local stroke = container:FindFirstChildOfClass("UIStroke")
local danger = gui:WaitForChild("DangerVignette") :: CanvasGroup
local greenFlash = gui:WaitForChild("GreenFlash") :: Frame
local successSound = gui:WaitForChild("SuccessSound") :: Sound

-- CanvasGroup transparency can briefly fail to suppress descendants while a
-- cloned ScreenGui is settling. Keep the whole vignette disabled unless this
-- client is actively in the low-time bomb-holder state.
danger.Visible = false
danger.GroupTransparency = 1

local flashSerial = 0
local function flashGreen(strength: number)
	flashSerial += 1
	local serial = flashSerial
	greenFlash.BackgroundTransparency = 1
	greenFlash.Visible = true
	TweenService:Create(greenFlash, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		BackgroundTransparency = math.clamp(0.62 - strength, 0.18, 0.56),
	}):Play()
	task.delay(0.28, function()
		if serial ~= flashSerial or not greenFlash.Parent then
			return
		end
		local tween =
			TweenService:Create(greenFlash, TweenInfo.new(0.65, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
				BackgroundTransparency = 1,
			})
		tween:Play()
		tween.Completed:Wait()
		if serial == flashSerial then
			greenFlash.Visible = false
		end
	end)
end

local function timerColor(remaining: number): Color3
	if remaining <= 2.5 then
		return Color3.fromRGB(255, 67, 75)
	elseif remaining <= 5 then
		return Color3.fromRGB(255, 205, 66)
	end
	return Color3.fromRGB(101, 255, 133)
end

local function localHasBomb(): boolean
	return bombHolder.Value == player.DisplayName or bombHolder.Value == player.Name
end

local function refresh()
	local holder = bombHolder.Value
	local remaining = math.max(0, bombTime.Value)
	container.Visible = phase.Value == "Round" and holder ~= "" and remaining > 0
	holderLabel.Text = string.upper(holder) .. " HAS THE BOMB"
	timerLabel.Text = string.format("%.1f", remaining)
	local color = timerColor(remaining)
	timerLabel.TextColor3 = color
	if stroke then
		stroke.Color = color
	end
end

Network.CombatFeed.On(function(_, victimName)
	if victimName ~= player.Name then
		flashGreen(0.16)
	end
end)

Network.RoundResult.On(function(_, isWinner)
	if isWinner then
		flashGreen(0.34)
		successSound.TimePosition = 0
		successSound:Play()
	end
end)

RunService.RenderStepped:Connect(function()
	local remaining = math.max(0, bombTime.Value)
	local active = phase.Value == "Round" and localHasBomb() and remaining > 0 and remaining <= 6
	if not active then
		danger.GroupTransparency = 1
		danger.Visible = false
		return
	end
	danger.Visible = true
	local urgency = 1 - math.clamp(remaining / 6, 0, 1)
	local pulse = if remaining <= 2.5 then (math.sin(os.clock() * (6 + urgency * 8)) + 1) * 0.06 else 0
	danger.GroupTransparency = math.clamp(0.94 - urgency * 0.78 - pulse, 0.08, 0.96)
	local thickness = 0.12 + urgency * 0.27
	local top = danger:FindFirstChild("Top") :: Frame?
	local bottom = danger:FindFirstChild("Bottom") :: Frame?
	local left = danger:FindFirstChild("Left") :: Frame?
	local right = danger:FindFirstChild("Right") :: Frame?
	if top and bottom and left and right then
		top.Size = UDim2.fromScale(1, thickness)
		bottom.Size = UDim2.fromScale(1, thickness)
		bottom.Position = UDim2.fromScale(0, 1 - thickness)
		left.Size = UDim2.fromScale(thickness, 1)
		right.Size = UDim2.fromScale(thickness, 1)
		right.Position = UDim2.fromScale(1 - thickness, 0)
	end
end)

phase.Changed:Connect(refresh)
bombHolder.Changed:Connect(refresh)
bombTime.Changed:Connect(refresh)
refresh()
