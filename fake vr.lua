-- ==========================================
-- Services
-- ==========================================
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer
local camera = Workspace.CurrentCamera
local isMobile = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

-- ==========================================
-- Chargement Rayfield
-- ==========================================
local Rayfield = loadstring(game:HttpGet("https://sirius.menu/rayfield"))()

local Window = Rayfield:CreateWindow({
	Name = "NexusVR Mobile",
	Icon = 0,
	LoadingTitle = "NexusVR Mobile Loader",
	LoadingSubtitle = "Scan unique du jeu en cours...",
	Theme = "Default",
	DisableRayfieldPrompts = true,
	DisableBuildWarnings = true,
	ConfigurationSaving = {
		Enabled = false,
	},
})

local function notifyRayfield(title, content, duration)
	Rayfield:Notify({
		Title = title,
		Content = content,
		Duration = duration or 4,
	})
end

-- ==========================================
-- Scan unique partout dans le jeu
-- ==========================================
local function scanGameOnce()
	local nexusModel = nil
	local updateRemote = nil
	local replicationRemote = nil

	for _, obj in ipairs(game:GetDescendants()) do
		if not nexusModel and obj.Name == "NexusVRCharacterModel" then
			nexusModel = obj
		end
		if obj:IsA("RemoteEvent") then
			if not updateRemote and obj.Name == "UpdateInputs" then
				updateRemote = obj
			elseif not replicationRemote and obj.Name == "ReplicationReady" then
				replicationRemote = obj
			end
		end
		if nexusModel and updateRemote and replicationRemote then
			break
		end
	end

	local vrAvailable = (nexusModel ~= nil) and (updateRemote ~= nil) and (replicationRemote ~= nil)
	return vrAvailable, nexusModel, updateRemote, replicationRemote
end

local isVRAvailable, nexusFound, updateInputsRemote, replicationReadyRemote = scanGameOnce()

if isVRAvailable then
	notifyRayfield("NexusVR Mobile", "VR detectee ! Mode VR actif sur ce jeu.", 5)
	if replicationReadyRemote then
		pcall(function()
			replicationReadyRemote:FireServer()
		end)
	end
else
	notifyRayfield("NexusVR Mobile", "pas de VR sur ce jeux", 5)
end

-- ==========================================
-- Etats & Configuration
-- ==========================================
local leftJoyMove = Vector2.new(0, 0)
local rightJoyMove = Vector2.new(0, 0)
local leftZMove = 0
local rightZMove = 0

local leftTiltPitch = 0
local rightTiltPitch = 0

local leftDragging = false
local rightDragging = false

local showLocalPOV = false
local reachMultiplier = 1.0
local mouseEmulationMode = not isMobile
local isCrouched = false
local uiGhostMode = false

local activeKeys = {
	LeftArm = false,
	RightArm = false,
}
local leftMouseStartPos = Vector2.new(0, 0)
local rightMouseStartPos = Vector2.new(0, 0)

local controllerInputs = {
	LeftTrigger = false, LeftGrip = false,
	RightTrigger = false, RightGrip = false,
	ButtonA = false, ButtonB = false,
}

local lastSendTime = 0
local SEND_INTERVAL = 1 / 30
local headCF = CFrame.new()
local leftHandCF = CFrame.new()
local rightHandCF = CFrame.new()

-- ==========================================
-- GUI Tactile (Joysticks, Boutons & POV)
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
povFrame.Size = UDim2.new(0, 190, 0, 190)
povFrame.Position = UDim2.new(0.5, -95, 0, 56)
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

-- Joysticks tactiles
local function createJoystick(name, anchor, pos, color, isRight)
	local pad = Instance.new("Frame")
	pad.Name = name .. "_Pad"
	pad.Size = UDim2.new(0, 150, 0, 150)
	pad.AnchorPoint = anchor
	pad.Position = pos
	pad.BackgroundColor3 = Color3.fromRGB(18, 18, 24)
	pad.BackgroundTransparency = 0.35
	pad.BorderSizePixel = 0
	pad.Active = true
	pad.Parent = screenGui
	addCorner(pad, 75)
	addStroke(pad, color, 1.5)

	local thumb = Instance.new("ImageButton")
	thumb.Name = "Thumb"
	thumb.Size = UDim2.new(0, 54, 0, 54)
	thumb.Position = UDim2.new(0.5, -27, 0.5, -27)
	thumb.BackgroundColor3 = color
	thumb.BackgroundTransparency = 0.15
	thumb.BorderSizePixel = 0
	thumb.Parent = pad
	addCorner(thumb, 27)

	table.insert(joystickFrames, {
		Frame = pad,
		BaseSize = Vector2.new(150, 150),
		Thumb = thumb,
		BaseThumbSize = Vector2.new(54, 54),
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
		if dragging and (input == activeInput or input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseMovement) then
			if input == activeInput or input.UserInputType == Enum.UserInputType.MouseMovement then
				updateInput(input)
			end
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

local function createDepthJoystick(name, anchor, pos, color, isRight)
	local pad = Instance.new("Frame")
	pad.Name = name .. "_Z_Pad"
	pad.Size = UDim2.new(0, 56, 0, 150)
	pad.AnchorPoint = anchor
	pad.Position = pos
	pad.BackgroundColor3 = Color3.fromRGB(18, 18, 24)
	pad.BackgroundTransparency = 0.35
	pad.BorderSizePixel = 0
	pad.Active = true
	pad.Parent = screenGui
	addCorner(pad, 12)
	addStroke(pad, color, 1.5)

	local thumb = Instance.new("ImageButton")
	thumb.Name = "Thumb"
	thumb.Size = UDim2.new(0, 44, 0, 34)
	thumb.Position = UDim2.new(0.5, -22, 0.5, -17)
	thumb.BackgroundColor3 = color
	thumb.BackgroundTransparency = 0.15
	thumb.BorderSizePixel = 0
	thumb.Parent = pad
	addCorner(thumb, 8)

	table.insert(joystickFrames, {
		Frame = pad,
		BaseSize = Vector2.new(56, 150),
		Thumb = thumb,
		BaseThumbSize = Vector2.new(44, 34),
	})

	local dragging = false
	local activeInput = nil

	local function updateDepth(input)
		local centerY = pad.AbsolutePosition.Y + (pad.AbsoluteSize.Y / 2)
		local relativeY = input.Position.Y - centerY
		local maxDist = math.max((pad.AbsoluteSize.Y / 2) - 22, 1)
		local clampedY = math.clamp(relativeY, -maxDist, maxDist)

		thumb.Position = UDim2.new(0.5, -thumb.AbsoluteSize.X / 2, 0.5, (-thumb.AbsoluteSize.Y / 2) + clampedY)

		local intensity = -clampedY / maxDist
		if isRight then rightZMove = intensity else leftZMove = intensity end
	end

	thumb.InputBegan:Connect(function(input)
		if (input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1) and not dragging then
			dragging = true
			activeInput = input
			updateDepth(input)
		end
	end)

	UserInputService.InputChanged:Connect(function(input)
		if dragging and (input == activeInput or input.UserInputType == Enum.UserInputType.MouseMovement) then
			updateDepth(input)
		end
	end)

	UserInputService.InputEnded:Connect(function(input)
		if dragging and (input == activeInput or input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1) then
			if input == activeInput or input.UserInputType == Enum.UserInputType.MouseButton1 then
				dragging = false
				activeInput = nil
				thumb.Position = UDim2.new(0.5, -thumb.AbsoluteSize.X / 2, 0.5, -thumb.AbsoluteSize.Y / 2)
				if isRight then rightZMove = 0 else leftZMove = 0 end
			end
		end
	end)
end

createJoystick("Left", Vector2.new(0, 1), UDim2.new(0, 14, 1, -56), Color3.fromRGB(255, 75, 75), false)
createDepthJoystick("Left", Vector2.new(0, 1), UDim2.new(0, 174, 1, -56), Color3.fromRGB(255, 120, 120), false)
createJoystick("Right", Vector2.new(1, 1), UDim2.new(1, -14, 1, -56), Color3.fromRGB(60, 140, 255), true)
createDepthJoystick("Right", Vector2.new(1, 1), UDim2.new(1, -174, 1, -56), Color3.fromRGB(120, 180, 255), true)

local function createButton(text, pos, size, parent, callback)
	local btn = Instance.new("TextButton")
	btn.Size = size
	btn.Position = pos
	btn.BackgroundColor3 = Color3.fromRGB(24, 24, 32)
	btn.TextColor3 = Color3.fromRGB(255, 255, 255)
	btn.Text = text
	btn.Font = Enum.Font.GothamBold
	btn.TextSize = 11
	btn.Parent = parent
	addCorner(btn, 6)
	addStroke(btn, Color3.fromRGB(55, 55, 70), 1)
	btn.MouseButton1Click:Connect(function()
		callback(btn)
	end)
	return btn
end

local function toggleState(btn, stateKey, onAction, offAction)
	controllerInputs[stateKey] = not controllerInputs[stateKey]
	local isActive = controllerInputs[stateKey]
	btn.BackgroundColor3 = isActive and Color3.fromRGB(0, 170, 100) or Color3.fromRGB(24, 24, 32)
	if isActive and onAction then
		onAction()
	elseif not isActive and offAction then
		offAction()
	end
end

local function createVRControlButtons()
	local btnContainer = Instance.new("Frame")
	btnContainer.Size = UDim2.new(1, 0, 0, 48)
	btnContainer.Position = UDim2.new(0, 0, 1, -48)
	btnContainer.BackgroundTransparency = 1
	btnContainer.Parent = screenGui

	createButton("L-Trig", UDim2.new(0, 14, 0, 4), UDim2.new(0, 50, 0, 38), btnContainer, function(btn)
		toggleState(btn, "LeftTrigger", function()
			local tool = player.Character and player.Character:FindFirstChildOfClass("Tool")
			if tool then tool:Activate() end
		end, function()
			local tool = player.Character and player.Character:FindFirstChildOfClass("Tool")
			if tool then tool:Deactivate() end
		end)
	end)

	createButton("L-Grip", UDim2.new(0, 70, 0, 4), UDim2.new(0, 50, 0, 38), btnContainer, function(btn)
		toggleState(btn, "LeftGrip", function()
			local tool = player.Character and player.Character:FindFirstChildOfClass("Tool")
			if tool then tool.Parent = Workspace end
		end)
	end)

	createButton("R-Trig", UDim2.new(1, -64, 0, 4), UDim2.new(0, 50, 0, 38), btnContainer, function(btn)
		toggleState(btn, "RightTrigger", function()
			local tool = player.Character and player.Character:FindFirstChildOfClass("Tool")
			if tool then tool:Activate() end
		end, function()
			local tool = player.Character and player.Character:FindFirstChildOfClass("Tool")
			if tool then tool:Deactivate() end
		end)
	end)

	createButton("R-Grip", UDim2.new(1, -120, 0, 4), UDim2.new(0, 50, 0, 38), btnContainer, function(btn)
		toggleState(btn, "RightGrip")
	end)

	createButton("A", UDim2.new(1, -152, 0, 4), UDim2.new(0, 28, 0, 38), btnContainer, function(btn)
		toggleState(btn, "ButtonA", function()
			local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
			if hum then hum.Jump = true end
		end)
	end)

	createButton("B", UDim2.new(1, -184, 0, 4), UDim2.new(0, 28, 0, 38), btnContainer, function(btn)
		toggleState(btn, "ButtonB", function()
			local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
			if hum then hum:UnequipTools() end
		end)
	end)
end
createVRControlButtons()

-- ==========================================
-- Onglets Rayfield
-- ==========================================
local MobileTab = Window:CreateTab("Mobile VR", 4483362458)
MobileTab:CreateSection("Etat du scan (unique)")

MobileTab:CreateLabel(isVRAvailable and "Statut : VR detectee sur ce jeu" or "Statut : pas de VR sur ce jeux")

MobileTab:CreateToggle({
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

MobileTab:CreateToggle({
	Name = "Position Accroupie (Floor Crouch)",
	CurrentValue = false,
	Callback = function(Value)
		isCrouched = Value
		local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
		if hum then
			hum.HipHeight = isCrouched and -0.8 or 2.0
		end
	end,
})

MobileTab:CreateDropdown({
	Name = "Multiplicateur de Portee (Reach)",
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

		local scale = math.clamp(reachMultiplier * 0.85, 1, 1.35)
		for _, joy in ipairs(joystickFrames) do
			joy.Frame.Size = UDim2.new(0, joy.BaseSize.X * scale, 0, joy.BaseSize.Y * scale)
			joy.Thumb.Size = UDim2.new(0, joy.BaseThumbSize.X * scale, 0, joy.BaseThumbSize.Y * scale)
			joy.Thumb.Position = UDim2.new(0.5, -(joy.BaseThumbSize.X * scale) / 2, 0.5, -(joy.BaseThumbSize.Y * scale) / 2)
		end
	end,
})

MobileTab:CreateToggle({
	Name = "Transparence UI (Ghost Mode)",
	CurrentValue = false,
	Callback = function(Value)
		uiGhostMode = Value
		local transparencyVal = uiGhostMode and 0.75 or 0.35
		for _, joy in ipairs(joystickFrames) do
			joy.Frame.BackgroundTransparency = transparencyVal
		end
	end,
})

MobileTab:CreateButton({
	Name = "Recentrer les Mains",
	Callback = function()
		leftJoyMove = Vector2.new(0, 0)
		rightJoyMove = Vector2.new(0, 0)
		leftTiltPitch = 0
		rightTiltPitch = 0
		notifyRayfield("Recentrer", "Positions des mains reinitialisees.", 3)
	end,
})

-- ==========================================
-- Clavier optionnel (si clavier connecte)
-- ==========================================
UserInputService.InputBegan:Connect(function(input, processed)
	if not mouseEmulationMode or processed then return end
	if input.KeyCode == Enum.KeyCode.R then
		activeKeys.LeftArm = true
		leftMouseStartPos = UserInputService:GetMouseLocation()
	elseif input.KeyCode == Enum.KeyCode.E then
		activeKeys.RightArm = true
		rightMouseStartPos = UserInputService:GetMouseLocation()
	end
end)

UserInputService.InputEnded:Connect(function(input)
	if input.KeyCode == Enum.KeyCode.R then
		activeKeys.LeftArm = false
		leftJoyMove = Vector2.new(0, 0)
	elseif input.KeyCode == Enum.KeyCode.E then
		activeKeys.RightArm = false
		rightJoyMove = Vector2.new(0, 0)
	end
end)

-- ==========================================
-- Boucle de calcul & envoi
-- ==========================================
RunService.RenderStepped:Connect(function()
	if mouseEmulationMode then
		local currentMouse = UserInputService:GetMouseLocation()
		if activeKeys.LeftArm then
			local deltaLeft = (currentMouse - leftMouseStartPos) / 65
			leftJoyMove = Vector2.new(math.clamp(deltaLeft.X, -1, 1), math.clamp(-deltaLeft.Y, -1, 1))
		end
		if activeKeys.RightArm then
			local deltaRight = (currentMouse - rightMouseStartPos) / 65
			rightJoyMove = Vector2.new(math.clamp(deltaRight.X, -1, 1), math.clamp(-deltaRight.Y, -1, 1))
		end
	end

	if not leftDragging and not activeKeys.LeftArm then
		leftJoyMove = leftJoyMove:Lerp(Vector2.new(0, 0), 0.14)
	end
	if not rightDragging and not activeKeys.RightArm then
		rightJoyMove = rightJoyMove:Lerp(Vector2.new(0, 0), 0.14)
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
			* CFrame.Angles(math.rad((leftJoyMove.Y * 65) + leftTiltPitch), math.rad(-leftJoyMove.X * 50), math.rad(-leftJoyMove.X * 35))

		rightHandCF = rootCF
			* CFrame.new(1.2 + (rightJoyMove.X * maxReach), rightYPos, currentZ_Right)
			* CFrame.Angles(math.rad((rightJoyMove.Y * 65) + rightTiltPitch), math.rad(-rightJoyMove.X * 50), math.rad(rightJoyMove.X * 35))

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
