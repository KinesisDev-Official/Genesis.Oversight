-- ==========================================
-- Services
-- ==========================================
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer
local camera = Workspace.CurrentCamera

-- ==========================================
-- Chargement Rayfield
-- ==========================================
local Rayfield = loadstring(game:HttpGet("https://sirius.menu/rayfield"))()

local Window = Rayfield:CreateWindow({
	Name = "NexusVR Mobile",
	Icon = 0,
	LoadingTitle = "NexusVR Loader",
	LoadingSubtitle = "Scan du jeu en cours...",
	Theme = "Default",
	DisableRayfieldPrompts = true,
	DisableBuildWarnings = true,
	ConfigurationSaving = { Enabled = false },
})

local function notifyRayfield(title, content, duration)
	Rayfield:Notify({
		Title = title,
		Content = content,
		Duration = duration or 4,
	})
end

-- ==========================================
-- Scan unique souple (insensible a la casse)
-- ==========================================
local function scanGameOnce()
	local nexusModel = nil
	local updateRemote = nil
	local replicationRemote = nil

	for _, obj in ipairs(game:GetDescendants()) do
		local lowerName = string.lower(obj.Name)
		if not nexusModel and string.find(lowerName, "nexusvr", 1, true) then
			nexusModel = obj
		end
		if obj:IsA("RemoteEvent") then
			if not updateRemote and string.find(lowerName, "updateinput", 1, true) then
				updateRemote = obj
			elseif not replicationRemote and string.find(lowerName, "replicationready", 1, true) then
				replicationRemote = obj
			end
		end
	end

	-- On autorise l'envoi des que updateRemote existe
	local vrAvailable = (updateRemote ~= nil)
	return vrAvailable, nexusModel, updateRemote, replicationRemote
end

local isVRAvailable, nexusFound, updateInputsRemote, replicationReadyRemote = scanGameOnce()

local function triggerReplicationReady()
	if replicationReadyRemote then
		pcall(function()
			replicationReadyRemote:FireServer()
		end)
	end
end

if isVRAvailable then
	notifyRayfield("NexusVR", "Remote trouve ! Envoi actif vers le serveur.", 5)
	triggerReplicationReady()
else
	notifyRayfield("NexusVR", "Aucun remote UpdateInputs trouve sur ce jeu.", 5)
end

player.CharacterAdded:Connect(function()
	task.wait(0.5)
	triggerReplicationReady()
end)

-- ==========================================
-- Etats & Configuration
-- ==========================================
local leftJoyMove = Vector2.new(0, 0)
local rightJoyMove = Vector2.new(0, 0)
local leftZMove = 0
local rightZMove = 0

local leftDragging = false
local rightDragging = false

local showLocalPOV = false
local showTouchPads = true
local reachMultiplier = 1.0
local isCrouched = false
local uiGhostMode = false

local lastSendTime = 0
local SEND_INTERVAL = 1 / 30
local headCF = CFrame.new()
local leftHandCF = CFrame.new()
local rightHandCF = CFrame.new()

-- ==========================================
-- GUI Tactile
-- ==========================================
local parentGui
local okCore, coreGui = pcall(function()
	return game:GetService("CoreGui")
end)
if gethui then
	parentGui = gethui()
elseif okCore and coreGui and coreGui:FindFirstChild("RobloxGui") then
	parentGui = coreGui:FindFirstChild("RobloxGui")
else
	parentGui = player:WaitForChild("PlayerGui")
end

if parentGui:FindFirstChild("NexusVR_Mobile_UI") then
	parentGui["NexusVR_Mobile_UI"]:Destroy()
end

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "NexusVR_Mobile_UI"
screenGui.ResetOnSpawn = false
screenGui.DisplayOrder = 99999
screenGui.IgnoreGuiInset = true
screenGui.Parent = parentGui

local touchElements = {}
local joystickFrames = {}

local function addCorner(parent, radius)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius or 8)
	corner.Parent = parent
	return corner
end

local function addStroke(parent, color, thickness)
	local stroke = Instance.new("UIStroke")
	stroke.Color = color or Color3.fromRGB(60, 60, 75)
	stroke.Thickness = thickness or 1
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = parent
	return stroke
end

-- Apercu POV Local
local povFrame = Instance.new("ViewportFrame")
povFrame.Name = "Local_POV_Window"
povFrame.Size = UDim2.new(0, 170, 0, 170)
povFrame.Position = UDim2.new(0.5, -85, 0, 52)
povFrame.BackgroundColor3 = Color3.fromRGB(12, 12, 16)
povFrame.BackgroundTransparency = 0.1
povFrame.Visible = false
povFrame.Parent = screenGui
addCorner(povFrame, 12)
addStroke(povFrame, Color3.fromRGB(0, 170, 255), 1.5)
povFrame.Ambient = Color3.fromRGB(180, 180, 190)
povFrame.LightColor = Color3.fromRGB(255, 255, 255)
povFrame.LightDirection = Vector3.new(-1, -2, -1)

local povCamera = Instance.new("Camera")
povFrame.CurrentCamera = povCamera
povCamera.Parent = povFrame

local povWorld = Instance.new("WorldModel")
povWorld.Parent = povFrame

local trackedClone = nil

local function rebuildPOVClone()
	if trackedClone then
		trackedClone:Destroy()
		trackedClone = nil
	end
	local char = player.Character
	if char then
		char.Archivable = true
		trackedClone = char:Clone()
		char.Archivable = false
		for _, obj in ipairs(trackedClone:GetDescendants()) do
			if obj:IsA("Script") or obj:IsA("LocalScript") then
				obj:Destroy()
			end
		end
		trackedClone.Parent = povWorld
	end
end

local function updateLocalPOV()
	if not showLocalPOV or not trackedClone then return end
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if not char or not root then return end

	for _, part in ipairs(char:GetDescendants()) do
		if part:IsA("BasePart") then
			local clonePart = trackedClone:FindFirstChild(part.Name, true)
			if clonePart and clonePart:IsA("BasePart") then
				clonePart.CFrame = root.CFrame:ToObjectSpace(part.CFrame)
			end
		end
	end

	povCamera.CFrame = CFrame.lookAt(Vector3.new(0, 1.2, -5.5), Vector3.new(0, 0.4, 0))
end

-- Pads tactiles Gauche / Droite
local function createArmPad(name, anchor, pos, color, isRight)
	local pad = Instance.new("Frame")
	pad.Name = name .. "_Pad"
	pad.Size = UDim2.new(0, 136, 0, 136)
	pad.AnchorPoint = anchor
	pad.Position = pos
	pad.BackgroundColor3 = Color3.fromRGB(18, 18, 24)
	pad.BackgroundTransparency = 0.35
	pad.BorderSizePixel = 0
	pad.Active = true
	pad.Parent = screenGui
	addCorner(pad, 68)
	addStroke(pad, color, 1.5)

	local thumb = Instance.new("ImageButton")
	thumb.Name = "Thumb"
	thumb.Size = UDim2.new(0, 50, 0, 50)
	thumb.Position = UDim2.new(0.5, -25, 0.5, -25)
	thumb.BackgroundColor3 = color
	thumb.BackgroundTransparency = 0.15
	thumb.BorderSizePixel = 0
	thumb.Parent = pad
	addCorner(thumb, 25)

	table.insert(touchElements, pad)
	table.insert(joystickFrames, {
		Frame = pad,
		BaseSize = Vector2.new(136, 136),
		Thumb = thumb,
		BaseThumbSize = Vector2.new(50, 50),
	})

	local dragging = false
	local activeInput = nil

	local function updateInput(input)
		local center = pad.AbsolutePosition + (pad.AbsoluteSize / 2)
		local delta = Vector2.new(input.Position.X, input.Position.Y) - center
		local maxDist = math.max((pad.AbsoluteSize.X / 2) - 14, 1)
		local dist = math.clamp(delta.Magnitude, 0, maxDist)
		local dir = delta.Magnitude > 0 and delta.Unit or Vector2.new(0, 0)

		thumb.Position = UDim2.new(
			0.5,
			(-thumb.AbsoluteSize.X / 2) + (dir.X * dist),
			0.5,
			(-thumb.AbsoluteSize.Y / 2) + (dir.Y * dist)
		)

		local intensity = dist / maxDist
		local moveVec = Vector2.new(dir.X * intensity, -dir.Y * intensity)
		if isRight then
			rightJoyMove = moveVec
		else
			leftJoyMove = moveVec
		end
	end

	thumb.InputBegan:Connect(function(input)
		if (input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1) and not dragging then
			dragging = true
			activeInput = input
			if isRight then rightDragging = true else leftDragging = true end
			updateInput(input)
		end
	end)

	UserInputService.InputChanged:Connect(function(input)
		if dragging and (input == activeInput or input.UserInputType == Enum.UserInputType.MouseMovement) then
			updateInput(input)
		end
	end)

	UserInputService.InputEnded:Connect(function(input)
		if dragging and (input == activeInput or input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1) then
			if input == activeInput or input.UserInputType == Enum.UserInputType.MouseButton1 then
				dragging = false
				activeInput = nil
				thumb.Position = UDim2.new(0.5, -thumb.AbsoluteSize.X / 2, 0.5, -thumb.AbsoluteSize.Y / 2)
				if isRight then
					rightDragging = false
					rightJoyMove = Vector2.new(0, 0)
				else
					leftDragging = false
					leftJoyMove = Vector2.new(0, 0)
				end
			end
		end
	end)
end

createArmPad("Left", Vector2.new(0, 1), UDim2.new(0, 16, 1, -68), Color3.fromRGB(255, 75, 75), false)
createArmPad("Right", Vector2.new(1, 1), UDim2.new(1, -16, 1, -68), Color3.fromRGB(60, 140, 255), true)

-- Barre rapide en bas
local quickBar = Instance.new("Frame")
quickBar.Name = "QuickActionBar"
quickBar.Size = UDim2.new(1, -24, 0, 44)
quickBar.Position = UDim2.new(0, 12, 1, -50)
quickBar.BackgroundTransparency = 1
quickBar.Parent = screenGui
table.insert(touchElements, quickBar)

local function makeQuickBtn(text, xPos, width, color, callback)
	local btn = Instance.new("TextButton")
	btn.Size = UDim2.new(0, width, 0, 40)
	btn.Position = UDim2.new(0, xPos, 0, 0)
	btn.BackgroundColor3 = color
	btn.TextColor3 = Color3.fromRGB(255, 255, 255)
	btn.Text = text
	btn.Font = Enum.Font.GothamBold
	btn.TextSize = 11
	btn.Parent = quickBar
	addCorner(btn, 8)
	addStroke(btn, Color3.fromRGB(70, 70, 90), 1)
	btn.MouseButton1Click:Connect(callback)
	return btn
end

makeQuickBtn("Lever Bras", 0, 78, Color3.fromRGB(35, 95, 160), function()
	leftJoyMove = Vector2.new(0, 0.85)
	rightJoyMove = Vector2.new(0, 0.85)
	leftZMove = 0.2
	rightZMove = 0.2
end)

makeQuickBtn("Tend Avant", 84, 78, Color3.fromRGB(35, 130, 110), function()
	leftJoyMove = Vector2.new(0.15, 0.25)
	rightJoyMove = Vector2.new(-0.15, 0.25)
	leftZMove = 0.85
	rightZMove = 0.85
end)

makeQuickBtn("Baisser", 168, 70, Color3.fromRGB(130, 65, 65), function()
	leftJoyMove = Vector2.new(0, -0.75)
	rightJoyMove = Vector2.new(0, -0.75)
	leftZMove = -0.2
	rightZMove = -0.2
end)

makeQuickBtn("Reset", 244, 68, Color3.fromRGB(45, 45, 60), function()
	leftJoyMove = Vector2.new(0, 0)
	rightJoyMove = Vector2.new(0, 0)
	leftZMove = 0
	rightZMove = 0
end)

-- ==========================================
-- Onglets Rayfield
-- ==========================================
local Tab = Window:CreateTab("Mobile VR", 4483362458)
Tab:CreateSection("Diagnostic & Controle")

Tab:CreateLabel(isVRAvailable and "Remote UpdateInputs : TROUVE" or "Remote UpdateInputs : INTROUVABLE")
Tab:CreateLabel(replicationReadyRemote and "Remote ReplicationReady : TROUVE" or "Remote ReplicationReady : ABSENT")

Tab:CreateButton({
	Name = "Renvoyer ReplicationReady",
	Callback = function()
		triggerReplicationReady()
		notifyRayfield("NexusVR", "ReplicationReady envoye au serveur.", 3)
	end,
})

Tab:CreateToggle({
	Name = "Afficher Pads & Boutons Tactiles",
	CurrentValue = true,
	Callback = function(Value)
		showTouchPads = Value
		for _, el in ipairs(touchElements) do
			el.Visible = Value
		end
	end,
})

Tab:CreateToggle({
	Name = "Apercu POV Local",
	CurrentValue = false,
	Callback = function(Value)
		showLocalPOV = Value
		povFrame.Visible = Value
		if Value then
			rebuildPOVClone()
		elseif trackedClone then
			trackedClone:Destroy()
			trackedClone = nil
		end
	end,
})

Tab:CreateToggle({
	Name = "Accroupi (Floor Crouch)",
	CurrentValue = false,
	Callback = function(Value)
		isCrouched = Value
		local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
		if hum then
			hum.HipHeight = isCrouched and -0.8 or 2.0
		end
	end,
})

Tab:CreateDropdown({
	Name = "Portee (Reach)",
	Options = {"1.0x", "1.8x", "2.5x"},
	CurrentOption = {"1.0x"},
	Callback = function(Option)
		local selected = type(Option) == "table" and Option[1] or Option
		if selected == "1.8x" then
			reachMultiplier = 1.8
		elseif selected == "2.5x" then
			reachMultiplier = 2.5
		else
			reachMultiplier = 1.0
		end

		local scale = math.clamp(reachMultiplier * 0.85, 1, 1.3)
		for _, joy in ipairs(joystickFrames) do
			joy.Frame.Size = UDim2.new(0, joy.BaseSize.X * scale, 0, joy.BaseSize.Y * scale)
			joy.Thumb.Size = UDim2.new(0, joy.BaseThumbSize.X * scale, 0, joy.BaseThumbSize.Y * scale)
			joy.Thumb.Position = UDim2.new(0.5, -(joy.BaseThumbSize.X * scale) / 2, 0.5, -(joy.BaseThumbSize.Y * scale) / 2)
		end
	end,
})

Tab:CreateToggle({
	Name = "Transparence UI (Ghost Mode)",
	CurrentValue = false,
	Callback = function(Value)
		uiGhostMode = Value
		local alpha = uiGhostMode and 0.75 or 0.35
		for _, joy in ipairs(joystickFrames) do
			joy.Frame.BackgroundTransparency = alpha
		end
	end,
})

-- ==========================================
-- Boucle de calcul & envoi
-- ==========================================
RunService.RenderStepped:Connect(function()
	if not leftDragging then
		leftJoyMove = leftJoyMove:Lerp(Vector2.new(0, 0), 0.08)
	end
	if not rightDragging then
		rightJoyMove = rightJoyMove:Lerp(Vector2.new(0, 0), 0.08)
	end

	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	local head = char and char:FindFirstChild("Head")
	if char and root and head then
		local rootCF = root.CFrame
		local lookX, lookY, lookZ = camera.CFrame:ToEulerAnglesXYZ()
		local headYOffset = isCrouched and -0.8 or 1.5

		headCF = CFrame.new(rootCF.Position + Vector3.new(0, headYOffset, 0)) * CFrame.Angles(lookX, lookY, lookZ)

		local maxReach = 1.5 * reachMultiplier
		local crouchArmDrop = isCrouched and -1.8 or 0.2

		local leftYPos = math.clamp(crouchArmDrop + (leftJoyMove.Y * maxReach), -3.6, 2.5 * reachMultiplier)
		local rightYPos = math.clamp(crouchArmDrop + (rightJoyMove.Y * maxReach), -3.6, 2.5 * reachMultiplier)

		local currentZ_Left = math.clamp(-1.2 - (leftZMove * 1.2 * reachMultiplier), -2.6 * reachMultiplier, -0.3)
		local currentZ_Right = math.clamp(-1.2 - (rightZMove * 1.2 * reachMultiplier), -2.6 * reachMultiplier, -0.3)

		leftHandCF = rootCF
			* CFrame.new(-1.2 + (leftJoyMove.X * maxReach), leftYPos, currentZ_Left)
			* CFrame.Angles(math.rad(leftJoyMove.Y * 65), math.rad(-leftJoyMove.X * 50), math.rad(-leftJoyMove.X * 35))

		rightHandCF = rootCF
			* CFrame.new(1.2 + (rightJoyMove.X * maxReach), rightYPos, currentZ_Right)
			* CFrame.Angles(math.rad(rightJoyMove.Y * 65), math.rad(-rightJoyMove.X * 50), math.rad(rightJoyMove.X * 35))

		updateLocalPOV()

		local currentTime = os.clock()
		if isVRAvailable and updateInputsRemote and (currentTime - lastSendTime >= SEND_INTERVAL) then
			lastSendTime = currentTime
			pcall(function()
				updateInputsRemote:FireServer(headCF, leftHandCF, rightHandCF)
			end)
		end
	end
end)

-- ==========================================
-- Prediction locale des Motor6D
-- ==========================================
RunService.Stepped:Connect(function()
	local char = player.Character
	if not char then return end

	local neck = char:FindFirstChild("Neck", true)
	local leftShoulder = char:FindFirstChild("Left Shoulder", true) or char:FindFirstChild("LeftShoulder", true)
	local rightShoulder = char:FindFirstChild("Right Shoulder", true) or char:FindFirstChild("RightShoulder", true)

	if neck and neck.Part0 then
		local targetLocal = neck.Part0.CFrame:ToObjectSpace(headCF)
		neck.Transform = neck.C0:Inverse() * targetLocal * neck.C1
	end
	if leftShoulder and leftShoulder.Part0 then
		local targetLocal = leftShoulder.Part0.CFrame:ToObjectSpace(leftHandCF)
		leftShoulder.Transform = leftShoulder.C0:Inverse() * targetLocal * leftShoulder.C1
	end
	if rightShoulder and rightShoulder.Part0 then
		local targetLocal = rightShoulder.Part0.CFrame:ToObjectSpace(rightHandCF)
		rightShoulder.Transform = rightShoulder.C0:Inverse() * targetLocal * rightShoulder.C1
	end
end)
