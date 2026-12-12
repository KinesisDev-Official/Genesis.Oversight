-- R / E (maintenu) + souris : bras gauche / droit (hauteur & écart)
-- LeftShift (maintenu) + souris Y (ou K / L maintenu) : éloigner / rapprocher les bras du corps (avec limite)
-- I (maintenu) : zoom caméra   |   O (maintenu) : dézoom caméra
-- F (maintenu) : plier le coude   |   Clic gauche (maintenu) : tendre les bras devant
-- G : coup / poussée naturelle vers l'avant (avec aide sur cible proche)
-- P (toggle) : pointer du doigt   |   B (toggle) : s'asseoir   |   T (toggle) : regarder autour
-- H (toggle) : geste main vers la tête   |   U (toggle) : poser les bras devant soi
-- Numpad0 ou Delete (Supp) : Shadow Box   |   Numpad1..9 : emotes (ou via Settings -> Emotes)
-- C (toggle) + LeftAlt + souris Y : s'accroupir à la hauteur voulue (avec limite)
-- X : tout réinitialiser   |   V : aperçu (caché par défaut)

if _G.FakeVR_Cleanup then
	pcall(_G.FakeVR_Cleanup)
end

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")

local player = Players.LocalPlayer
local active = true
local connections = {}

-- ===== Réglages =====
local SENSIBILITE = 0.007
local SENSIBILITE_PORTEE = 0.0045
local LISSAGE_SOURIS = 40
local RAIDEUR, AMORTI = 340, 24
local VITESSE_MAX_BRAS = 22.0
local INERTIE_MEMBRE = 26.0
local SOUPLESSE_TETE = 16.5
local INTERVALLE_ENVOI = 1 / 40
local BATTEMENT = 0.15
local SEUIL_POSITION = 0.006
local SEUIL_ANGLE = 0.99997
local INTERVALLE_APERCU = 1 / 30
local INTERVALLE_CIBLE = 1 / 20

-- Tutoriel
local AFFICHER_TUTO = true
local VITESSE_DEFILEMENT_TUTO = 16.0
local PAUSE_AVANT_DEFILEMENT = 1.4

-- Zoom / Dézoom (touches I et O)
local VITESSE_ZOOM = 18.0
local ZOOM_MIN = 0.5
local ZOOM_MAX = 65.0

-- Hauteur accroupi (avec limites)
local ACCROUPI_DEFAUT = 0.85
local ACCROUPI_MIN = 0.15
local ACCROUPI_MAX = 1.35

-- Éloignement des bras par rapport au corps (avec limites)
local PORTEE_MIN = 0.65
local PORTEE_MAX = 1.65
local VITESSE_PORTEE_TOUCHES = 0.85

local ASSIS_HAUTEUR = 0.72
local GARDER_POSE = false

-- Aide au toucher / frappe naturelle
local PORTEE_CIBLE = 5.5
local FORCE_AIMANT_CIBLE = 0.42
local DUREE_COUP = 0.24

-- Constantes angulaires pré-calculées
local DEG_35 = math.rad(35)
local DEG_82 = math.rad(82)
local DEG_88 = math.rad(88)
local DEG_112 = math.rad(112)
local DEG_132 = math.rad(132)
local DEG_142 = math.rad(142)
local DEG_148 = math.rad(148)
local DEG_165 = math.rad(165)
local DEG_68 = math.rad(68)
local DEG_48 = math.rad(48)
local DEG_85 = math.rad(85)
local DEG_95 = math.rad(95)
local DEG_64 = math.rad(64)
local DEG_22 = math.rad(22)
local DEG_16 = math.rad(16)
local HALF_PI = math.pi * 0.5
local MAX_RAISE = math.pi * 0.85

local nexus = ReplicatedStorage:FindFirstChild("NexusVRCharacterModel")
local updateInputs = nexus and nexus:FindFirstChild("UpdateInputs", true) or nil
local replicationReady = nexus and nexus:FindFirstChild("ReplicationReady", true) or nil

local function smooth(speed, dt)
	return 1 - math.exp(-speed * dt)
end

local function newArm(side, key, name)
	return {
		side = side, key = key, name = name, held = false,
		targetRaise = 0, targetSpread = 0,
		raise = 0, spread = 0,
		targetReachMult = 1.0,
		reachMult = 1.0,
		pos = Vector3.zero, vel = Vector3.zero,
		smoothElbowAngle = 0,
		smoothWristPitch = 0,
		smoothWristRoll = 0,
		handCF = nil,
		sentHandCF = nil,
		strikeTimer = 0,
		strikeDir = 1,
		length = 1.5,
		joint = nil,
		elbowJoint = nil,
		wristJoint = nil,
		previewPart = nil,
		marker = nil,
	}
end

local left = newArm(-1, Enum.KeyCode.R, "Left")
local right = newArm(1, Enum.KeyCode.E, "Right")
local arms = { left, right }

local clicking, crouched, seated, bending, mouseLockedByUs = false, false, false, false, false
local shiftHeld, altHeld, extendHeld, retractHeld = false, false, false, false
local zoomInHeld, zoomOutHeld = false, false
local lookAroundMode, headTouchMode, frontArmsMode = false, false, false
local presetMode = nil
local frozenRotation, frozenOffset
local char, hum, root, lowerTorsoRoot, neck, waist, eyeHeight, scale = nil, nil, nil, nil, nil, nil, 1.5, 1
local leftHip, rightHip, leftKnee, rightKnee
local crouchTargetLevel = ACCROUPI_DEFAUT
local crouchAmount, seatAmount, walkPhase, walkAmount = 0, 0, 0, 0
local lastYaw, yawVelocity = 0, 0
local smoothHeadPitch, smoothHeadYawLag, smoothHeadRoll = 0, 0, 0
local sendTimer, lastSendTime, lastUpdateTime = 0, 0, 0
local sentHeadCF = nil
local lastHeadCFrame = nil
local cachedTargetPos = nil
local targetScanTimer = 0

local netPayload = {
	HeadCFrame = nil,
	LeftHandCFrame = nil,
	RightHandCFrame = nil,
	CurrentWalkspeed = 0,
	UpdateTime = 0,
}

local EMOTE_LIST = {
	{ id = "ShadowBox", label = "Shadow Box", hint = "Numpad0 / Supp" },
	{ id = "Wave", label = "Bonjour / Coucou", hint = "Numpad2" },
	{ id = "TakeTheL", label = "Take The L (Dance)", hint = "Menu" },
	{ id = "OrangeJustice", label = "Orange Justice (Dance)", hint = "Menu" },
	{ id = "Hype", label = "Hype Dance", hint = "Menu" },
	{ id = "Floss", label = "Floss", hint = "Numpad4" },
	{ id = "Bounce", label = "Bounce / Groove", hint = "Numpad5" },
	{ id = "Dance", label = "Danse Alternée", hint = "Numpad8" },
	{ id = "Hug", label = "Câlin", hint = "Numpad1" },
	{ id = "Dab", label = "Dab", hint = "Numpad3" },
	{ id = "Clap", label = "Applaudissements", hint = "Numpad6" },
	{ id = "Victory", label = "Victoire", hint = "Numpad7" },
	{ id = "Flex", label = "Flex", hint = "Numpad9" },
}

local function unlockMouse()
	frozenRotation, frozenOffset = nil, nil
	if mouseLockedByUs then
		pcall(function()
			UserInputService.MouseBehavior = Enum.MouseBehavior.Default
		end)
		mouseLockedByUs = false
	end
end

local function adjustArmsReach(deltaMult)
	local anyHeld = left.held or right.held
	for i = 1, #arms do
		local arm = arms[i]
		if (not anyHeld) or arm.held then
			arm.targetReachMult = math.clamp(arm.targetReachMult + deltaMult, PORTEE_MIN, PORTEE_MAX)
		end
	end
end

-- ===== UI Moderne : Bienvenue + Tuto Défilant Lent + Settings (Controls, Emotes & Patch Logs) =====
local playerGui = player:WaitForChild("PlayerGui")

local gui = Instance.new("ScreenGui")
gui.Name = "FakeVR_Apercu"
gui.ResetOnSpawn = false
gui.Parent = playerGui

local tutoGui = Instance.new("ScreenGui")
tutoGui.Name = "FakeVR_TutoUI"
tutoGui.ResetOnSpawn = false
tutoGui.DisplayOrder = 50
tutoGui.Parent = playerGui

local tutoCancelled = false

local GUIDE_LINES = table.concat({
	"• étape 1 : Maintenez E + souris pour bouger ou lever le bras droit",
	"• étape 2 : Maintenez R + souris pour contrôler le bras gauche",
	"• étape 3 : Maintenez Shift + souris (ou K / L) pour éloigner ou rapprocher les bras",
	"• étape 4 : Maintenez Clic gauche pour tendre les bras devant, ou F pour plier le coude",
	"• étape 5 : C pour s'accroupir (+ Alt + souris pour régler la hauteur), B pour s'asseoir",
	"• étape 6 : I pour zoomer la caméra, O pour dézoomer",
	"• étape 7 : G pour frapper / toucher une cible proche, P pour pointer du doigt",
	"• étape 8 : T regarder autour, H main à la tête, U bras posés devant",
	"• étape 9 : Numpad0 / Supp pour Shadow Box, ou ouvrez Settings -> Emotes (fonctionne sans Numpad)",
	"• étape 10 : X pour tout réinitialiser, V pour afficher/cacher l'aperçu",
}, "\n\n")

local PATCH_LOGS_TEXT = table.concat({
	"[v1.7 — Emotes Dynamiques & Mouvement Libre des Bras]",
	"• Les emotes animent désormais les bras en mouvement continu (plus de pose fixe)",
	"• Reprise immédiate du contrôle des bras avec E, R, Clic gauche, G ou X",
	"",
	"[v1.6 — Onglet Emotes, Shadow Box & Articulations]",
	"• Ajout de l'onglet Emotes dans Settings (cliquable sans Numpad)",
	"• Ajout de Shadow Box (Numpad0 / Supp) et danses (Take The L, Orange Justice, Hype)",
	"• Amélioration des articulations coudes/poignets et gestes de salutation/boxe",
	"",
	"[v1.5 — Mouvement de Tête Plus Réaliste]",
	"• Inertie naturelle du cou et suivi souple du regard sans bloquer la caméra",
	"• Micro-inclinaisons vivantes à la rotation, respiration et accroupissement",
	"",
	"[v1.4 — Patch Logs]",
	"• Ajout de l'onglet Patch Logs dans Settings pour suivre toutes les maj",
	"• Défilement du tuto ralenti et plus lisible avec bouton Settings persistant",
	"",
	"[v1.3 — Caméra I/O & Optimisation]",
	"• Touches I (zoom) et O (dézoom) ajoutées sans bloquer la molette",
	"• Pré-calcul des angles, réutilisation de la table réseau et scan cible cadencé",
	"",
	"[v1.2 — Hauteur Accroupi & Portée des Bras]",
	"• Hauteur d'accroupissement réglable avec limites (C + Alt + souris Y)",
	"• Éloignement / rapprochement des bras avec limites (Shift + souris Y ou K / L)",
	"",
	"[v1.1 — UI Moderne & Stabilité Bras en Marche]",
	"• Carte d'accueil 'Bienvenue dans le monde VR PC' + tuto défilant + Skip Tuto",
	"• Suppression du balancement automatique des bras pendant la marche",
	"• Ajout de l'inertie coude/poignet, limite de vitesse angulaire et 9 emotes Numpad",
}, "\n")

-- 1. Carte d'accueil centrale
local welcomeCard = Instance.new("Frame")
welcomeCard.Name = "WelcomeCard"
welcomeCard.Size = UDim2.fromOffset(490, 108)
welcomeCard.AnchorPoint = Vector2.new(0.5, 0.5)
welcomeCard.Position = UDim2.fromScale(0.5, 0.5)
welcomeCard.BackgroundColor3 = Color3.fromRGB(11, 13, 20)
welcomeCard.BackgroundTransparency = 1
welcomeCard.BorderSizePixel = 0
welcomeCard.Visible = false
welcomeCard.Parent = tutoGui
Instance.new("UICorner", welcomeCard).CornerRadius = UDim.new(0, 20)

local welcomeGrad = Instance.new("UIGradient")
welcomeGrad.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(16, 20, 32)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(10, 12, 18)),
})
welcomeGrad.Rotation = 135
welcomeGrad.Parent = welcomeCard

local welcomeStroke = Instance.new("UIStroke")
welcomeStroke.Color = Color3.fromRGB(125, 110, 255)
welcomeStroke.Thickness = 1.4
welcomeStroke.Transparency = 1
welcomeStroke.Parent = welcomeCard

local welcomeTag = Instance.new("TextLabel")
welcomeTag.Size = UDim2.new(1, -36, 0, 22)
welcomeTag.Position = UDim2.fromOffset(18, 14)
welcomeTag.BackgroundTransparency = 1
welcomeTag.Font = Enum.Font.GothamBold
welcomeTag.TextSize = 11
welcomeTag.TextXAlignment = Enum.TextXAlignment.Left
welcomeTag.TextColor3 = Color3.fromRGB(130, 215, 255)
welcomeTag.TextTransparency = 1
welcomeTag.Text = "SYSTEME IMMERSIF  •  PC"
welcomeTag.Parent = welcomeCard

local welcomeLabel = Instance.new("TextLabel")
welcomeLabel.Size = UDim2.new(1, -36, 0, 38)
welcomeLabel.Position = UDim2.fromOffset(18, 42)
welcomeLabel.BackgroundTransparency = 1
welcomeLabel.Font = Enum.Font.GothamBold
welcomeLabel.TextSize = 23
welcomeLabel.TextXAlignment = Enum.TextXAlignment.Left
welcomeLabel.TextColor3 = Color3.fromRGB(248, 250, 255)
welcomeLabel.TextTransparency = 1
welcomeLabel.Text = "Bienvenue dans le monde VR PC"
welcomeLabel.Parent = welcomeCard

-- 2. Panneau tutoriel défilant (lent et lisible)
local scrollPanel = Instance.new("Frame")
scrollPanel.Name = "ScrollPanel"
scrollPanel.Size = UDim2.fromOffset(530, 275)
scrollPanel.AnchorPoint = Vector2.new(0.5, 0.5)
scrollPanel.Position = UDim2.fromScale(0.5, 0.5)
scrollPanel.BackgroundColor3 = Color3.fromRGB(11, 13, 20)
scrollPanel.BackgroundTransparency = 0.08
scrollPanel.BorderSizePixel = 0
scrollPanel.ClipsDescendants = true
scrollPanel.Visible = false
scrollPanel.Parent = tutoGui
Instance.new("UICorner", scrollPanel).CornerRadius = UDim.new(0, 20)

local panelGrad = Instance.new("UIGradient")
panelGrad.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(16, 19, 30)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(9, 11, 17)),
})
panelGrad.Rotation = 135
panelGrad.Parent = scrollPanel

local scrollStroke = Instance.new("UIStroke")
scrollStroke.Color = Color3.fromRGB(125, 110, 255)
scrollStroke.Thickness = 1.4
scrollStroke.Transparency = 0.25
scrollStroke.Parent = scrollPanel

local topAccent = Instance.new("Frame")
topAccent.Size = UDim2.new(1, 0, 0, 3)
topAccent.Position = UDim2.fromOffset(0, 0)
topAccent.BackgroundColor3 = Color3.fromRGB(115, 200, 255)
topAccent.BorderSizePixel = 0
topAccent.Parent = scrollPanel

local accentGrad = Instance.new("UIGradient")
accentGrad.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(95, 185, 255)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(165, 110, 255)),
})
accentGrad.Parent = topAccent

local scrollTitle = Instance.new("TextLabel")
scrollTitle.Size = UDim2.new(1, -36, 0, 44)
scrollTitle.Position = UDim2.fromOffset(18, 12)
scrollTitle.BackgroundTransparency = 1
scrollTitle.Font = Enum.Font.GothamBold
scrollTitle.TextSize = 20
scrollTitle.TextXAlignment = Enum.TextXAlignment.Left
scrollTitle.TextColor3 = Color3.fromRGB(248, 250, 255)
scrollTitle.Text = "Comment Utiliser la VR sur pc ?"
scrollTitle.Parent = scrollPanel

local divider = Instance.new("Frame")
divider.Size = UDim2.new(1, -36, 0, 1)
divider.Position = UDim2.fromOffset(18, 58)
divider.BackgroundColor3 = Color3.fromRGB(140, 160, 210)
divider.BackgroundTransparency = 0.75
divider.BorderSizePixel = 0
divider.Parent = scrollPanel

local clipArea = Instance.new("Frame")
clipArea.Size = UDim2.new(1, -36, 1, -74)
clipArea.Position = UDim2.fromOffset(18, 66)
clipArea.BackgroundTransparency = 1
clipArea.ClipsDescendants = true
clipArea.Parent = scrollPanel

local scrollText = Instance.new("TextLabel")
scrollText.Size = UDim2.new(1, 0, 0, 620)
scrollText.Position = UDim2.fromOffset(0, 12)
scrollText.BackgroundTransparency = 1
scrollText.Font = Enum.Font.GothamMedium
scrollText.TextSize = 15
scrollText.LineHeight = 1.42
scrollText.TextColor3 = Color3.fromRGB(224, 231, 246)
scrollText.TextXAlignment = Enum.TextXAlignment.Left
scrollText.TextYAlignment = Enum.TextYAlignment.Top
scrollText.TextWrapped = true
scrollText.Text = GUIDE_LINES
scrollText.Parent = clipArea

-- 3. Fenêtre Settings avec onglets Controls, Emotes & Patch Logs
local settingsPanel = Instance.new("Frame")
settingsPanel.Name = "SettingsPanel"
settingsPanel.Size = UDim2.fromOffset(560, 430)
settingsPanel.AnchorPoint = Vector2.new(0.5, 0.5)
settingsPanel.Position = UDim2.fromScale(0.5, 0.5)
settingsPanel.BackgroundColor3 = Color3.fromRGB(11, 13, 20)
settingsPanel.BackgroundTransparency = 0.05
settingsPanel.BorderSizePixel = 0
settingsPanel.Visible = false
settingsPanel.ZIndex = 10
settingsPanel.Parent = tutoGui
Instance.new("UICorner", settingsPanel).CornerRadius = UDim.new(0, 20)

local settingsGrad = Instance.new("UIGradient")
settingsGrad.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(16, 20, 32)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(9, 11, 17)),
})
settingsGrad.Rotation = 135
settingsGrad.Parent = settingsPanel

local settingsStroke = Instance.new("UIStroke")
settingsStroke.Color = Color3.fromRGB(125, 110, 255)
settingsStroke.Thickness = 1.4
settingsStroke.Transparency = 0.2
settingsStroke.Parent = settingsPanel

local settingsTopAccent = Instance.new("Frame")
settingsTopAccent.Size = UDim2.new(1, 0, 0, 3)
settingsTopAccent.BackgroundColor3 = Color3.fromRGB(115, 200, 255)
settingsTopAccent.BorderSizePixel = 0
settingsTopAccent.ZIndex = 11
settingsTopAccent.Parent = settingsPanel

local settingsAccentGrad = Instance.new("UIGradient")
settingsAccentGrad.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(95, 185, 255)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(165, 110, 255)),
})
settingsAccentGrad.Parent = settingsTopAccent

local settingsTitle = Instance.new("TextLabel")
settingsTitle.Size = UDim2.new(1, -90, 0, 38)
settingsTitle.Position = UDim2.fromOffset(18, 12)
settingsTitle.BackgroundTransparency = 1
settingsTitle.Font = Enum.Font.GothamBold
settingsTitle.TextSize = 19
settingsTitle.TextXAlignment = Enum.TextXAlignment.Left
settingsTitle.TextColor3 = Color3.fromRGB(248, 250, 255)
settingsTitle.Text = "Settings"
settingsTitle.ZIndex = 11
settingsTitle.Parent = settingsPanel

local tabControlsBtn = Instance.new("TextButton")
tabControlsBtn.Size = UDim2.fromOffset(96, 28)
tabControlsBtn.Position = UDim2.fromOffset(18, 52)
tabControlsBtn.BackgroundColor3 = Color3.fromRGB(30, 40, 66)
tabControlsBtn.BorderSizePixel = 0
tabControlsBtn.Font = Enum.Font.GothamBold
tabControlsBtn.TextSize = 12
tabControlsBtn.TextColor3 = Color3.fromRGB(130, 215, 255)
tabControlsBtn.Text = "Controls"
tabControlsBtn.ZIndex = 12
tabControlsBtn.Parent = settingsPanel
Instance.new("UICorner", tabControlsBtn).CornerRadius = UDim.new(0, 8)

local tabEmotesBtn = Instance.new("TextButton")
tabEmotesBtn.Size = UDim2.fromOffset(92, 28)
tabEmotesBtn.Position = UDim2.fromOffset(122, 52)
tabEmotesBtn.BackgroundColor3 = Color3.fromRGB(18, 22, 34)
tabEmotesBtn.BorderSizePixel = 0
tabEmotesBtn.Font = Enum.Font.GothamBold
tabEmotesBtn.TextSize = 12
tabEmotesBtn.TextColor3 = Color3.fromRGB(185, 195, 220)
tabEmotesBtn.Text = "Emotes"
tabEmotesBtn.ZIndex = 12
tabEmotesBtn.Parent = settingsPanel
Instance.new("UICorner", tabEmotesBtn).CornerRadius = UDim.new(0, 8)

local tabPatchBtn = Instance.new("TextButton")
tabPatchBtn.Size = UDim2.fromOffset(110, 28)
tabPatchBtn.Position = UDim2.fromOffset(222, 52)
tabPatchBtn.BackgroundColor3 = Color3.fromRGB(18, 22, 34)
tabPatchBtn.BorderSizePixel = 0
tabPatchBtn.Font = Enum.Font.GothamBold
tabPatchBtn.TextSize = 12
tabPatchBtn.TextColor3 = Color3.fromRGB(185, 195, 220)
tabPatchBtn.Text = "Patch Logs"
tabPatchBtn.ZIndex = 12
tabPatchBtn.Parent = settingsPanel
Instance.new("UICorner", tabPatchBtn).CornerRadius = UDim.new(0, 8)

local closeSettingsBtn = Instance.new("TextButton")
closeSettingsBtn.Size = UDim2.fromOffset(34, 30)
closeSettingsBtn.AnchorPoint = Vector2.new(1, 0)
closeSettingsBtn.Position = UDim2.new(1, -16, 0, 16)
closeSettingsBtn.BackgroundColor3 = Color3.fromRGB(22, 27, 42)
closeSettingsBtn.BorderSizePixel = 0
closeSettingsBtn.Font = Enum.Font.GothamBold
closeSettingsBtn.TextSize = 14
closeSettingsBtn.TextColor3 = Color3.fromRGB(235, 240, 255)
closeSettingsBtn.Text = "✕"
closeSettingsBtn.ZIndex = 12
closeSettingsBtn.Parent = settingsPanel
Instance.new("UICorner", closeSettingsBtn).CornerRadius = UDim.new(0, 8)

local settingsDivider = Instance.new("Frame")
settingsDivider.Size = UDim2.new(1, -36, 0, 1)
settingsDivider.Position = UDim2.fromOffset(18, 88)
settingsDivider.BackgroundColor3 = Color3.fromRGB(140, 160, 210)
settingsDivider.BackgroundTransparency = 0.75
settingsDivider.BorderSizePixel = 0
settingsDivider.ZIndex = 11
settingsDivider.Parent = settingsPanel

local settingsScroll = Instance.new("ScrollingFrame")
settingsScroll.Size = UDim2.new(1, -32, 1, -102)
settingsScroll.Position = UDim2.fromOffset(16, 94)
settingsScroll.BackgroundTransparency = 1
settingsScroll.BorderSizePixel = 0
settingsScroll.ScrollBarThickness = 4
settingsScroll.ScrollBarImageColor3 = Color3.fromRGB(125, 195, 255)
settingsScroll.CanvasSize = UDim2.fromOffset(0, 620)
settingsScroll.ZIndex = 11
settingsScroll.Parent = settingsPanel

local settingsContent = Instance.new("TextLabel")
settingsContent.Size = UDim2.new(1, -12, 0, 540)
settingsContent.Position = UDim2.fromOffset(4, 2)
settingsContent.BackgroundTransparency = 1
settingsContent.Font = Enum.Font.GothamMedium
settingsContent.TextSize = 14
settingsContent.LineHeight = 1.38
settingsContent.TextColor3 = Color3.fromRGB(228, 234, 248)
settingsContent.TextXAlignment = Enum.TextXAlignment.Left
settingsContent.TextYAlignment = Enum.TextYAlignment.Top
settingsContent.TextWrapped = true
settingsContent.Text = GUIDE_LINES
settingsContent.ZIndex = 12
settingsContent.Parent = settingsScroll

local emotesContainer = Instance.new("Frame")
emotesContainer.Size = UDim2.new(1, -12, 0, 560)
emotesContainer.Position = UDim2.fromOffset(4, 2)
emotesContainer.BackgroundTransparency = 1
emotesContainer.Visible = false
emotesContainer.ZIndex = 12
emotesContainer.Parent = settingsScroll

local emoteGrid = Instance.new("UIGridLayout")
emoteGrid.CellSize = UDim2.fromOffset(248, 38)
emoteGrid.CellPadding = UDim2.fromOffset(10, 8)
emoteGrid.SortOrder = Enum.SortOrder.LayoutOrder
emoteGrid.Parent = emotesContainer

local function togglePreset(modeName)
	if presetMode == modeName then
		presetMode = nil
	else
		presetMode = modeName
		frontArmsMode = false
		headTouchMode = false
	end
end

for i, info in ipairs(EMOTE_LIST) do
	local btn = Instance.new("TextButton")
	btn.LayoutOrder = i
	btn.BackgroundColor3 = Color3.fromRGB(18, 23, 38)
	btn.BorderSizePixel = 0
	btn.Font = Enum.Font.GothamBold
	btn.TextSize = 12
	btn.TextColor3 = Color3.fromRGB(238, 244, 255)
	btn.Text = info.label .. "  [" .. info.hint .. "]"
	btn.ZIndex = 13
	btn.Parent = emotesContainer
	Instance.new("UICorner", btn).CornerRadius = UDim.new(0, 8)

	table.insert(connections, btn.MouseButton1Click:Connect(function()
		togglePreset(info.id)
	end))
end

local function styleTab(btn, activeTab)
	btn.BackgroundColor3 = activeTab and Color3.fromRGB(30, 40, 66) or Color3.fromRGB(18, 22, 34)
	btn.TextColor3 = activeTab and Color3.fromRGB(130, 215, 255) or Color3.fromRGB(185, 195, 220)
end

local function setSettingsTab(tabName)
	styleTab(tabControlsBtn, tabName == "Controls")
	styleTab(tabEmotesBtn, tabName == "Emotes")
	styleTab(tabPatchBtn, tabName == "PatchLogs")

	if tabName == "Emotes" then
		settingsContent.Visible = false
		emotesContainer.Visible = true
		local rows = math.ceil(#EMOTE_LIST / 2)
		local h = rows * 46 + 12
		emotesContainer.Size = UDim2.new(1, -12, 0, h)
		settingsScroll.CanvasSize = UDim2.fromOffset(0, h + 16)
	elseif tabName == "PatchLogs" then
		emotesContainer.Visible = false
		settingsContent.Visible = true
		settingsContent.Text = PATCH_LOGS_TEXT
		settingsContent.Size = UDim2.new(1, -12, 0, 840)
		settingsScroll.CanvasSize = UDim2.fromOffset(0, 850)
	else
		emotesContainer.Visible = false
		settingsContent.Visible = true
		settingsContent.Text = GUIDE_LINES
		settingsContent.Size = UDim2.new(1, -12, 0, 540)
		settingsScroll.CanvasSize = UDim2.fromOffset(0, 550)
	end
	settingsScroll.CanvasPosition = Vector2.zero
end

table.insert(connections, tabControlsBtn.MouseButton1Click:Connect(function()
	setSettingsTab("Controls")
end))

table.insert(connections, tabEmotesBtn.MouseButton1Click:Connect(function()
	setSettingsTab("Emotes")
end))

table.insert(connections, tabPatchBtn.MouseButton1Click:Connect(function()
	setSettingsTab("PatchLogs")
end))

-- 4. Boutons en bas à droite : "Settings" + "Skip Tuto"
local settingsBtn = Instance.new("TextButton")
settingsBtn.Name = "SettingsButton"
settingsBtn.Size = UDim2.fromOffset(108, 40)
settingsBtn.AnchorPoint = Vector2.new(1, 1)
settingsBtn.Position = UDim2.new(1, -22, 1, -22)
settingsBtn.BackgroundColor3 = Color3.fromRGB(13, 16, 25)
settingsBtn.BorderSizePixel = 0
settingsBtn.TextColor3 = Color3.fromRGB(235, 242, 255)
settingsBtn.Font = Enum.Font.GothamBold
settingsBtn.TextSize = 13
settingsBtn.Text = "⚙ Settings"
settingsBtn.AutoButtonColor = false
settingsBtn.ZIndex = 8
settingsBtn.Parent = tutoGui
Instance.new("UICorner", settingsBtn).CornerRadius = UDim.new(0, 12)

local settingsBtnStroke = Instance.new("UIStroke")
settingsBtnStroke.Color = Color3.fromRGB(125, 110, 255)
settingsBtnStroke.Thickness = 1.2
settingsBtnStroke.Transparency = 0.25
settingsBtnStroke.Parent = settingsBtn

local skipBtn = Instance.new("TextButton")
skipBtn.Name = "SkipTutoButton"
skipBtn.Size = UDim2.fromOffset(128, 40)
skipBtn.AnchorPoint = Vector2.new(1, 1)
skipBtn.Position = UDim2.new(1, -140, 1, -22)
skipBtn.BackgroundColor3 = Color3.fromRGB(13, 16, 25)
skipBtn.BorderSizePixel = 0
skipBtn.TextColor3 = Color3.fromRGB(245, 248, 255)
skipBtn.Font = Enum.Font.GothamBold
skipBtn.TextSize = 13
skipBtn.Text = "Skip Tuto  →"
skipBtn.AutoButtonColor = false
skipBtn.ZIndex = 8
skipBtn.Parent = tutoGui
Instance.new("UICorner", skipBtn).CornerRadius = UDim.new(0, 12)

local skipStroke = Instance.new("UIStroke")
skipStroke.Color = Color3.fromRGB(125, 195, 255)
skipStroke.Thickness = 1.2
skipStroke.Transparency = 0.25
skipStroke.Parent = skipBtn

local function bindHover(btn, stroke)
	table.insert(connections, btn.MouseEnter:Connect(function()
		TweenService:Create(btn, TweenInfo.new(0.16), { BackgroundColor3 = Color3.fromRGB(26, 33, 52) }):Play()
		TweenService:Create(stroke, TweenInfo.new(0.16), { Transparency = 0 }):Play()
	end))
	table.insert(connections, btn.MouseLeave:Connect(function()
		TweenService:Create(btn, TweenInfo.new(0.16), { BackgroundColor3 = Color3.fromRGB(13, 16, 25) }):Play()
		TweenService:Create(stroke, TweenInfo.new(0.16), { Transparency = 0.25 }):Play()
	end))
end

bindHover(settingsBtn, settingsBtnStroke)
bindHover(skipBtn, skipStroke)

local function stopTutorialUI()
	tutoCancelled = true
	welcomeCard.Visible = false
	scrollPanel.Visible = false
	skipBtn.Visible = false
end

table.insert(connections, skipBtn.MouseButton1Click:Connect(function()
	stopTutorialUI()
end))

table.insert(connections, settingsBtn.MouseButton1Click:Connect(function()
	settingsPanel.Visible = not settingsPanel.Visible
	if settingsPanel.Visible then
		stopTutorialUI()
	end
end))

table.insert(connections, closeSettingsBtn.MouseButton1Click:Connect(function()
	settingsPanel.Visible = false
end))

if AFFICHER_TUTO then
	task.spawn(function()
		welcomeCard.Visible = true
		TweenService:Create(welcomeCard, TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			BackgroundTransparency = 0.08
		}):Play()
		TweenService:Create(welcomeStroke, TweenInfo.new(0.45), { Transparency = 0.2 }):Play()
		TweenService:Create(welcomeTag, TweenInfo.new(0.45), { TextTransparency = 0 }):Play()
		TweenService:Create(welcomeLabel, TweenInfo.new(0.45), { TextTransparency = 0 }):Play()

		task.wait(2.2)
		if not active or tutoCancelled then return end

		local outCard = TweenService:Create(welcomeCard, TweenInfo.new(0.35), { BackgroundTransparency = 1 })
		local outStroke = TweenService:Create(welcomeStroke, TweenInfo.new(0.35), { Transparency = 1 })
		local outTag = TweenService:Create(welcomeTag, TweenInfo.new(0.35), { TextTransparency = 1 })
		local outLabel = TweenService:Create(welcomeLabel, TweenInfo.new(0.35), { TextTransparency = 1 })
		outCard:Play()
		outStroke:Play()
		outTag:Play()
		outLabel:Play()
		outCard.Completed:Wait()
		welcomeCard.Visible = false

		if not active or tutoCancelled then return end
		scrollPanel.Visible = true
		local startY = 8
		scrollText.Position = UDim2.fromOffset(0, startY)

		task.wait(PAUSE_AVANT_DEFILEMENT)
		if not active or tutoCancelled then return end

		local textHeight = math.max(scrollText.TextBounds.Y, 440)
		local viewHeight = clipArea.AbsoluteSize.Y > 0 and clipArea.AbsoluteSize.Y or 200
		local endY = -(textHeight - viewHeight + 24)
		local distance = math.max(120, startY - endY)
		local duration = distance / VITESSE_DEFILEMENT_TUTO
		local elapsed = 0

		while active and not tutoCancelled and elapsed < duration do
			local stepDt = RunService.RenderStepped:Wait()
			if tutoCancelled or not active then break end
			elapsed += stepDt
			local alpha = math.clamp(elapsed / duration, 0, 1)
			local curY = startY + (endY - startY) * alpha
			scrollText.Position = UDim2.fromOffset(0, curY)
		end

		if active and not tutoCancelled then
			task.wait(1.0)
			stopTutorialUI()
		end
	end)
else
	stopTutorialUI()
end

-- ===== Aperçu VR moderne (vu de face) =====
local frame = Instance.new("ViewportFrame")
frame.Size = UDim2.fromOffset(268, 308)
frame.AnchorPoint = Vector2.new(1, 0)
frame.Position = UDim2.new(1, -18, 0, 18)
frame.BackgroundColor3 = Color3.fromRGB(11, 13, 20)
frame.BackgroundTransparency = 0.08
frame.BorderSizePixel = 0
frame.Ambient = Color3.fromRGB(200, 205, 220)
frame.Visible = false
frame.Parent = gui
Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 18)

local previewStroke = Instance.new("UIStroke")
previewStroke.Color = Color3.fromRGB(125, 110, 255)
previewStroke.Thickness = 1.2
previewStroke.Transparency = 0.3
previewStroke.Parent = frame

local previewBadge = Instance.new("TextLabel")
previewBadge.Size = UDim2.fromOffset(92, 22)
previewBadge.Position = UDim2.fromOffset(12, 12)
previewBadge.BackgroundColor3 = Color3.fromRGB(22, 27, 42)
previewBadge.BorderSizePixel = 0
previewBadge.Font = Enum.Font.GothamBold
previewBadge.TextSize = 11
previewBadge.TextColor3 = Color3.fromRGB(130, 215, 255)
previewBadge.Text = "APERÇU VR"
previewBadge.ZIndex = 3
previewBadge.Parent = frame
Instance.new("UICorner", previewBadge).CornerRadius = UDim.new(0, 8)

local previewCamera = Instance.new("Camera")
previewCamera.FieldOfView = 50
previewCamera.CFrame = CFrame.lookAt(Vector3.new(0, 0.7, 7.5), Vector3.new(0, 0.2, 0))
previewCamera.Parent = frame
frame.CurrentCamera = previewCamera

local world = Instance.new("WorldModel")
world.Parent = frame

local pairsList = {}
local previewHead = nil
local previewChar = nil
local previewToken = 0
local previewTimer = 0

local function makeHandMarker(color)
	local m = Instance.new("Part")
	m.Size = Vector3.new(0.4, 0.4, 0.4)
	m.Shape = Enum.PartType.Ball
	m.Material = Enum.Material.Neon
	m.Color = color
	m.Anchored = true
	m.CanCollide = false
	m.Parent = world
	return m
end

local function clearPreview()
	previewToken += 1
	previewChar = nil
	previewHead = nil
	left.previewPart, right.previewPart = nil, nil
	left.marker, right.marker = nil, nil
	table.clear(pairsList)
	world:ClearAllChildren()
end

local function buildPreview(character)
	if not active or not character then return end
	clearPreview()
	previewChar = character
	local token = previewToken

	if not player:HasAppearanceLoaded() then
		player.CharacterAppearanceLoaded:Wait()
	end
	task.wait(0.15)
	if not active or token ~= previewToken then return end

	local originals = {}
	for _, item in ipairs(character:GetDescendants()) do
		if item:IsA("BasePart") then
			table.insert(originals, item)
			item:SetAttribute("ApercuId", #originals)
		end
	end

	local wasArchivable = character.Archivable
	character.Archivable = true
	local ok, copy = pcall(function()
		return character:Clone()
	end)
	character.Archivable = wasArchivable
	if not ok or not copy then return end

	for _, item in ipairs(copy:GetDescendants()) do
		if item:IsA("LuaSourceContainer") or item:IsA("JointInstance") or item:IsA("WeldConstraint") then
			item:Destroy()
		elseif item:IsA("BasePart") then
			item.Anchored = true
			item.CanCollide = false
			local original = originals[item:GetAttribute("ApercuId")]
			if original then
				if item.Name == "Head" then
					previewHead = item
				elseif item.Name == "LeftUpperArm" or item.Name == "Left Arm" then
					left.previewPart = item
				elseif item.Name == "RightUpperArm" or item.Name == "Right Arm" then
					right.previewPart = item
				end
				if item ~= previewHead and item ~= left.previewPart and item ~= right.previewPart then
					table.insert(pairsList, { original, item })
				end
			end
		end
	end

	left.marker = makeHandMarker(Color3.fromRGB(0, 175, 255))
	right.marker = makeHandMarker(Color3.fromRGB(255, 115, 65))
	copy.Parent = world
end

local function updateArmPreview(arm, shoulderLocal, handLocalPos)
	local part = arm.previewPart
	if not part then return end
	local dist = (handLocalPos - shoulderLocal).Magnitude
	local length = math.max(dist, 0.45)
	if math.abs(part.Size.Y - length) > 0.05 then
		part.Size = Vector3.new(part.Size.X, length, part.Size.Z)
	end
	if dist > 0.001 then
		part.CFrame = CFrame.lookAt((shoulderLocal + handLocalPos) * 0.5, handLocalPos) * CFrame.Angles(HALF_PI, 0, 0)
	end
	if arm.marker then
		arm.marker.CFrame = CFrame.new(handLocalPos)
	end
end

table.insert(connections, RunService.PostSimulation:Connect(function(dt)
	if not active or not (frame.Visible and root and root.Parent) then return end
	previewTimer += dt
	if previewTimer < INTERVALLE_APERCU then return end
	previewTimer %= INTERVALLE_APERCU

	local rootCF = root.CFrame
	for i = 1, #pairsList do
		local pair = pairsList[i]
		local orig, clonePart = pair[1], pair[2]
		if orig.Parent and clonePart.Parent then
			clonePart.CFrame = rootCF:ToObjectSpace(orig.CFrame)
		end
	end

	if lastHeadCFrame and previewHead then
		previewHead.CFrame = rootCF:ToObjectSpace(lastHeadCFrame)
	end

	for i = 1, #arms do
		local arm = arms[i]
		if arm.handCF and arm.joint and arm.joint.Part0 then
			local shoulderWorld = (arm.joint.Part0.CFrame * arm.joint.C0).Position
			updateArmPreview(arm, rootCF:PointToObjectSpace(shoulderWorld), rootCF:PointToObjectSpace(arm.handCF.Position))
		end
	end
end))

-- ===== Recherche d'une cible proche pour toucher / taper / pointer plus facilement =====
local function findTargetPoint(originPos, aimDir)
	local bestPos = nil
	local bestScore = math.huge

	for _, model in ipairs(workspace:GetChildren()) do
		if model:IsA("Model") and model ~= char then
			local targetHum = model:FindFirstChildOfClass("Humanoid")
			local targetPart = model:FindFirstChild("UpperTorso")
				or model:FindFirstChild("Torso")
				or model:FindFirstChild("Head")
				or model:FindFirstChild("HumanoidRootPart")

			if targetHum and targetHum.Health > 0 and targetPart and targetPart:IsA("BasePart") then
				local toTarget = targetPart.Position - originPos
				local dist = toTarget.Magnitude
				if dist > 0.25 and dist <= PORTEE_CIBLE then
					local dir = toTarget.Unit
					local align = aimDir:Dot(dir)
					if align > 0.45 then
						local score = dist * (1.35 - align)
						if score < bestScore then
							bestScore = score
							bestPos = targetPart.Position
						end
					end
				end
			end
		end
	end

	return bestPos
end

-- ===== Personnage =====
local function armLength(character, side)
	local upper = character:FindFirstChild(side .. "UpperArm")
	local lower = character:FindFirstChild(side .. "LowerArm")
	if not (upper and lower) then return 1.5 end

	local sAtt = upper:FindFirstChild(side .. "ShoulderRigAttachment")
	local eAtt1 = upper:FindFirstChild(side .. "ElbowRigAttachment")
	local eAtt2 = lower:FindFirstChild(side .. "ElbowRigAttachment")
	local wAtt = lower:FindFirstChild(side .. "WristRigAttachment")

	if sAtt and eAtt1 and eAtt2 and wAtt then
		local a = sAtt.Position - eAtt1.Position
		local b = eAtt2.Position - wAtt.Position
		return math.max(a.Magnitude + b.Magnitude, 0.8)
	end
	return 1.5
end

local function onCharacter(newChar)
	if not active then return end
	char, root, lowerTorsoRoot, neck, waist = newChar, nil, nil, nil, nil
	leftHip, rightHip, leftKnee, rightKnee = nil, nil, nil, nil
	unlockMouse()
	clearPreview()
	hum = newChar:WaitForChild("Humanoid")
	local newRoot = newChar:WaitForChild("HumanoidRootPart")
	local head = newChar:WaitForChild("Head")

	if not player:HasAppearanceLoaded() then
		player.CharacterAppearanceLoaded:Wait()
	end
	if not active or char ~= newChar then return end

	for i = 1, #arms do
		local arm = arms[i]
		arm.length = armLength(newChar, arm.name)
		arm.joint = newChar:FindFirstChild(arm.name .. " Shoulder", true) or newChar:FindFirstChild(arm.name .. "Shoulder", true)
		arm.elbowJoint = newChar:FindFirstChild(arm.name .. "Elbow", true)
		arm.wristJoint = newChar:FindFirstChild(arm.name .. "Wrist", true)
		arm.handCF, arm.sentHandCF = nil, nil
		arm.targetRaise, arm.targetSpread = 0, 0
		arm.raise, arm.spread = 0, 0
		arm.targetReachMult, arm.reachMult = 1.0, 1.0
		arm.pos, arm.vel = Vector3.zero, Vector3.zero
		arm.smoothElbowAngle = 0
		arm.smoothWristPitch = 0
		arm.smoothWristRoll = 0
		arm.strikeTimer = 0
		arm.held = false
	end
	lowerTorsoRoot = newChar:FindFirstChild("Root", true)
	neck = newChar:FindFirstChild("Neck", true)
	waist = newChar:FindFirstChild("Waist", true)
	leftHip = newChar:FindFirstChild("LeftHip", true)
	rightHip = newChar:FindFirstChild("RightHip", true)
	leftKnee = newChar:FindFirstChild("LeftKnee", true)
	rightKnee = newChar:FindFirstChild("RightKnee", true)

	local heightScale = hum:FindFirstChild("BodyHeightScale")
	scale = (heightScale and heightScale.Value and heightScale.Value > 0) and heightScale.Value or 1
	eyeHeight = math.max(head.Position.Y - newRoot.Position.Y + head.Size.Y / 4, 0.5)
	crouched = false
	seated = false
	shiftHeld = false
	altHeld = false
	extendHeld = false
	retractHeld = false
	zoomInHeld = false
	zoomOutHeld = false
	lookAroundMode = false
	headTouchMode = false
	frontArmsMode = false
	crouchTargetLevel = ACCROUPI_DEFAUT
	crouchAmount = 0
	seatAmount = 0
	presetMode = nil
	lastYaw = 0
	yawVelocity = 0
	smoothHeadPitch, smoothHeadYawLag, smoothHeadRoll = 0, 0, 0
	sentHeadCF, lastHeadCFrame = nil, nil
	cachedTargetPos = nil
	targetScanTimer = 0
	hum.AutoRotate = true

	if replicationReady and (replicationReady:IsA("RemoteEvent") or replicationReady:IsA("UnreliableRemoteEvent")) then
		pcall(replicationReady.FireServer, replicationReady)
	end

	if frame.Visible then
		task.spawn(buildPreview, newChar)
	end
	root = newRoot
end

table.insert(connections, player.CharacterAdded:Connect(onCharacter))
if player.Character then
	task.spawn(onCharacter, player.Character)
end

local function triggerStrike()
	local chosen = right.held and right or (left.held and left or right)
	chosen.strikeTimer = DUREE_COUP
	chosen.strikeDir = chosen.side
	presetMode = nil
end

-- ===== Touches (I = Zoom, O = Dézoom, Numpad0 / Delete = Shadow Box, Numpad1..9) =====
table.insert(connections, UserInputService.InputBegan:Connect(function(input, processed)
	if not active or processed then return end
	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		clicking = true
		presetMode = nil
		frontArmsMode = false
	elseif input.KeyCode == Enum.KeyCode.I then
		zoomInHeld = true
	elseif input.KeyCode == Enum.KeyCode.O then
		zoomOutHeld = true
	elseif input.KeyCode == Enum.KeyCode.LeftShift then
		shiftHeld = true
	elseif input.KeyCode == Enum.KeyCode.LeftAlt then
		altHeld = true
	elseif input.KeyCode == Enum.KeyCode.K then
		extendHeld = true
	elseif input.KeyCode == Enum.KeyCode.L then
		retractHeld = true
	elseif input.KeyCode == Enum.KeyCode.G then
		triggerStrike()
	elseif input.KeyCode == Enum.KeyCode.P then
		togglePreset("Point")
	elseif input.KeyCode == Enum.KeyCode.B then
		seated = not seated
		if seated then crouched = false end
	elseif input.KeyCode == Enum.KeyCode.T then
		lookAroundMode = not lookAroundMode
	elseif input.KeyCode == Enum.KeyCode.H then
		headTouchMode = not headTouchMode
		if headTouchMode then
			presetMode = nil
			frontArmsMode = false
		end
	elseif input.KeyCode == Enum.KeyCode.U then
		frontArmsMode = not frontArmsMode
		if frontArmsMode then
			presetMode = nil
			headTouchMode = false
		end
	elseif input.KeyCode == Enum.KeyCode.F then
		bending = true
	elseif input.KeyCode == Enum.KeyCode.KeypadZero or input.KeyCode == Enum.KeyCode.Delete then
		togglePreset("ShadowBox")
	elseif input.KeyCode == Enum.KeyCode.KeypadOne then
		togglePreset("Hug")
	elseif input.KeyCode == Enum.KeyCode.KeypadTwo then
		togglePreset("Wave")
	elseif input.KeyCode == Enum.KeyCode.KeypadThree then
		togglePreset("Dab")
	elseif input.KeyCode == Enum.KeyCode.KeypadFour then
		togglePreset("Floss")
	elseif input.KeyCode == Enum.KeyCode.KeypadFive then
		togglePreset("Bounce")
	elseif input.KeyCode == Enum.KeyCode.KeypadSix then
		togglePreset("Clap")
	elseif input.KeyCode == Enum.KeyCode.KeypadSeven then
		togglePreset("Victory")
	elseif input.KeyCode == Enum.KeyCode.KeypadEight then
		togglePreset("Dance")
	elseif input.KeyCode == Enum.KeyCode.KeypadNine then
		togglePreset("Flex")
	elseif input.KeyCode == Enum.KeyCode.C then
		crouched = not crouched
		if crouched then
			seated = false
			crouchTargetLevel = math.clamp(crouchTargetLevel, ACCROUPI_MIN, ACCROUPI_MAX)
		end
	elseif input.KeyCode == Enum.KeyCode.V then
		frame.Visible = not frame.Visible
		if frame.Visible and char and previewChar ~= char then
			task.spawn(buildPreview, char)
		end
	elseif input.KeyCode == Enum.KeyCode.X then
		presetMode = nil
		crouched = false
		seated = false
		shiftHeld = false
		altHeld = false
		extendHeld = false
		retractHeld = false
		zoomInHeld = false
		zoomOutHeld = false
		lookAroundMode = false
		headTouchMode = false
		frontArmsMode = false
		crouchTargetLevel = ACCROUPI_DEFAUT
		for i = 1, #arms do
			local arm = arms[i]
			arm.targetRaise, arm.targetSpread = 0, 0
			arm.raise, arm.spread = 0, 0
			arm.targetReachMult, arm.reachMult = 1.0, 1.0
			arm.vel = Vector3.zero
			arm.strikeTimer = 0
		end
	else
		for i = 1, #arms do
			local arm = arms[i]
			if input.KeyCode == arm.key then
				arm.held = true
				presetMode = nil
				frontArmsMode = false
			end
		end
	end
end))

table.insert(connections, UserInputService.InputEnded:Connect(function(input)
	if not active then return end
	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		clicking = false
	elseif input.KeyCode == Enum.KeyCode.I then
		zoomInHeld = false
	elseif input.KeyCode == Enum.KeyCode.O then
		zoomOutHeld = false
	elseif input.KeyCode == Enum.KeyCode.LeftShift then
		shiftHeld = false
	elseif input.KeyCode == Enum.KeyCode.LeftAlt then
		altHeld = false
	elseif input.KeyCode == Enum.KeyCode.K then
		extendHeld = false
	elseif input.KeyCode == Enum.KeyCode.L then
		retractHeld = false
	elseif input.KeyCode == Enum.KeyCode.F then
		bending = false
	end
	for i = 1, #arms do
		local arm = arms[i]
		if input.KeyCode == arm.key then
			arm.held = false
			if not GARDER_POSE then
				arm.targetRaise, arm.targetSpread = 0, 0
			end
		end
	end
end))

-- ===== Souris, Zoom (I/O) et Caméra =====
RunService:BindToRenderStep("FakeVR_Mouse", Enum.RenderPriority.Camera.Value + 1, function(dt)
	if not active then return end
	dt = math.min(dt, 1 / 30)
	local camera = workspace.CurrentCamera

	if zoomInHeld or zoomOutHeld then
		local dir = (zoomInHeld and -1 or 0) + (zoomOutHeld and 1 or 0)
		if dir ~= 0 then
			local targetDist = math.clamp(player.CameraMaxZoomDistance + dir * VITESSE_ZOOM * dt, ZOOM_MIN, ZOOM_MAX)
			player.CameraMinZoomDistance = math.clamp(targetDist, ZOOM_MIN, ZOOM_MAX)
			player.CameraMaxZoomDistance = math.clamp(targetDist, ZOOM_MIN, ZOOM_MAX)
			if camera and root then
				local camPos = camera.CFrame.Position
				local lookVec = camera.CFrame.LookVector
				local newDist = math.clamp((camPos - root.Position).Magnitude + dir * VITESSE_ZOOM * dt, ZOOM_MIN, ZOOM_MAX)
				camera.CFrame = CFrame.lookAt(root.Position - lookVec * newDist, root.Position - lookVec * newDist + lookVec)
			end
		end
	end

	local canMove = root and root.Parent and hum and hum.Health > 0 and not hum.Sit
	local anyHeld = canMove and (left.held or right.held)
	local adjustingReach = canMove and shiftHeld
	local adjustingCrouch = canMove and crouched and altHeld
	local lockCamera = anyHeld or adjustingReach or adjustingCrouch

	if lockCamera then
		if not frozenRotation and camera then
			frozenRotation = camera.CFrame.Rotation
			frozenOffset = camera.CFrame.Position - root.Position
		end
		if camera and frozenRotation and frozenOffset then
			camera.CFrame = CFrame.new(root.Position + frozenOffset) * frozenRotation
		end

		if UserInputService.MouseBehavior == Enum.MouseBehavior.Default then
			pcall(function()
				UserInputService.MouseBehavior = Enum.MouseBehavior.LockCurrentPosition
			end)
			mouseLockedByUs = true
		end

		local delta = UserInputService:GetMouseDelta()
		if adjustingCrouch then
			crouchTargetLevel = math.clamp(
				crouchTargetLevel + delta.Y * 0.004,
				ACCROUPI_MIN,
				ACCROUPI_MAX
			)
		elseif adjustingReach then
			adjustArmsReach(-delta.Y * SENSIBILITE_PORTEE)
		end

		for i = 1, #arms do
			local arm = arms[i]
			if arm.held and not adjustingReach and not adjustingCrouch then
				arm.targetRaise = math.clamp(arm.targetRaise - delta.Y * SENSIBILITE, -0.35, MAX_RAISE)
				arm.targetSpread = math.clamp(arm.targetSpread - delta.X * SENSIBILITE * arm.side, -0.45, 1.35)
			end
		end
	else
		unlockMouse()
	end

	if canMove then
		if extendHeld then
			adjustArmsReach(VITESSE_PORTEE_TOUCHES * dt)
		elseif retractHeld then
			adjustArmsReach(-VITESSE_PORTEE_TOUCHES * dt)
		end
	end

	local alpha = smooth(LISSAGE_SOURIS, dt)
	local reachAlpha = smooth(18, dt)
	for i = 1, #arms do
		local arm = arms[i]
		arm.raise += (arm.targetRaise - arm.raise) * alpha
		arm.spread += (arm.targetSpread - arm.spread) * alpha
		arm.reachMult += (arm.targetReachMult - arm.reachMult) * reachAlpha
	end
end)

local function applyJointRotation(joint, worldRotation)
	if joint and joint.Part0 and joint.Part1 then
		local base = (joint.Part0.CFrame * joint.C0).Rotation
		joint.Transform = base:Inverse() * worldRotation * joint.C1.Rotation
	end
end

-- ===== Envoi réseau optimisé =====
local function hasMoved(current, sent)
	if not current then return false end
	return not sent
		or (current.Position - sent.Position).Magnitude > SEUIL_POSITION
		or current.LookVector:Dot(sent.LookVector) < SEUIL_ANGLE
		or current.UpVector:Dot(sent.UpVector) < SEUIL_ANGLE
end

local function replicate(dt, headCFrame, speed)
	if not (updateInputs and updateInputs.Parent and (updateInputs:IsA("RemoteEvent") or updateInputs:IsA("UnreliableRemoteEvent"))) then return end

	sendTimer += dt
	if sendTimer < INTERVALLE_ENVOI then return end
	sendTimer %= INTERVALLE_ENVOI

	local now = os.clock()
	if now - lastSendTime < BATTEMENT
		and not hasMoved(headCFrame, sentHeadCF)
		and not hasMoved(left.handCF, left.sentHandCF)
		and not hasMoved(right.handCF, right.sentHandCF) then
		return
	end

	lastSendTime = now
	sentHeadCF, left.sentHandCF, right.sentHandCF = headCFrame, left.handCF, right.handCF
	lastUpdateTime = math.max(now, lastUpdateTime + 0.001)

	netPayload.HeadCFrame = headCFrame
	netPayload.LeftHandCFrame = left.handCF
	netPayload.RightHandCFrame = right.handCF
	netPayload.CurrentWalkspeed = speed
	netPayload.UpdateTime = lastUpdateTime

	pcall(updateInputs.FireServer, updateInputs, netPayload)
end

-- ===== Pose du corps + Mouvement de tête réaliste + Emotes Dynamiques =====
table.insert(connections, RunService.PreSimulation:Connect(function(dt)
	if not active then return end
	if not (root and root.Parent and hum) or hum.Health <= 0 or hum.Sit then
		unlockMouse()
		return
	end
	dt = math.min(dt, 1 / 30)
	local now = os.clock()
	local anyHeld = left.held or right.held
	local bothRaising = clicking and (not anyHeld) and (presetMode == nil) and (not frontArmsMode)

	local velocity = root.AssemblyLinearVelocity
	local speed = Vector3.new(velocity.X, 0, velocity.Z).Magnitude
	walkAmount += (math.clamp(speed / 16, 0, 1) - walkAmount) * smooth(10, dt)
	walkPhase += dt * speed * 0.55

	local desiredCrouch = crouched and math.clamp(crouchTargetLevel, ACCROUPI_MIN, ACCROUPI_MAX) or 0
	crouchAmount += (desiredCrouch - crouchAmount) * smooth(14, dt)
	seatAmount += ((seated and 1 or 0) - seatAmount) * smooth(10, dt)

	local camera = workspace.CurrentCamera
	local look = camera and camera.CFrame.LookVector or Vector3.new(0, 0, -1)
	local yaw = math.atan2(-look.X, -look.Z)
	local rawPitch = math.clamp(math.asin(math.clamp(look.Y, -1, 1)), -DEG_35, DEG_35)

	local deltaYaw = math.atan2(math.sin(yaw - lastYaw), math.cos(yaw - lastYaw))
	lastYaw = yaw
	local targetYawVel = math.clamp(deltaYaw / math.max(dt, 0.001), -4, 4)
	yawVelocity += (targetYawVel - yawVelocity) * smooth(14, dt)

	local scanYaw, scanPitch = 0, 0
	if lookAroundMode then
		scanYaw = math.sin(now * 1.15) * 0.34 + math.sin(now * 0.43 + 0.8) * 0.14
		scanPitch = math.sin(now * 1.75) * 0.07 - math.abs(math.cos(now * 0.6)) * 0.03
	end

	local bounceWave = (presetMode == "Bounce") and math.abs(math.sin(now * 7.5)) or 0
	local flossPhase = now * 8.2
	local flossWave = (presetMode == "Floss") and math.sin(flossPhase) or 0
	local danceWave = (presetMode == "Dance") and math.sin(now * 6.8) or 0
	local dabPulse = (presetMode == "Dab") and math.sin(now * 6.0) or 0
	local shadowWave = (presetMode == "ShadowBox") and math.sin(now * 9.5) or 0
	local lDanceWave = (presetMode == "TakeTheL") and math.sin(now * 6.2) or 0
	local orangeWave = (presetMode == "OrangeJustice") and math.sin(now * 8.6) or 0
	local hypeWave = (presetMode == "Hype") and math.sin(now * 7.8) or 0

	local breathing = math.sin(now * 1.8)
	local crouchFactor = math.clamp(crouchAmount / ACCROUPI_MAX, 0, 1)

	local headAlpha = smooth(SOUPLESSE_TETE, dt)
	local desiredPitch = rawPitch + scanPitch + breathing * 0.014 - crouchFactor * 0.05 - math.abs(shadowWave) * 0.06
	local desiredYawLag = scanYaw * 0.58 - math.clamp(yawVelocity * 0.045, -0.22, 0.22) + shadowWave * 0.18 + lDanceWave * 0.14
	local desiredRoll = math.cos(walkPhase) * 0.022 * walkAmount
		- math.clamp(yawVelocity * 0.026, -0.14, 0.14)
		+ scanYaw * 0.10
		+ dabPulse * 0.35
		+ flossWave * 0.10
		+ danceWave * 0.08
		+ orangeWave * 0.12

	smoothHeadPitch += (desiredPitch - smoothHeadPitch) * headAlpha
	smoothHeadYawLag += (desiredYawLag - smoothHeadYawLag) * headAlpha
	smoothHeadRoll += (desiredRoll - smoothHeadRoll) * headAlpha

	local bob = math.sin(walkPhase * 2) * 0.045 * walkAmount + breathing * 0.012 + bounceWave * 0.24 + math.abs(flossWave) * 0.08 + math.abs(danceWave) * 0.07 + math.abs(orangeWave) * 0.12 + math.abs(hypeWave) * 0.14
	local totalLowerDrop = crouchAmount * 0.52 + seatAmount * ASSIS_HAUTEUR * 0.55 + bounceWave * 0.16 + math.abs(shadowWave) * 0.14
	local eyes = root.Position + Vector3.new(0, eyeHeight - totalLowerDrop * scale + bob, 0)
	local bodyYaw = yaw + scanYaw * 0.28 + flossWave * 0.28 + danceWave * 0.22 + shadowWave * 0.24 + lDanceWave * 0.18 + hypeWave * 0.20
	local body = CFrame.new(eyes) * CFrame.Angles(0, bodyYaw, 0)
	local headCFrame = body * CFrame.Angles(smoothHeadPitch, smoothHeadYawLag, smoothHeadRoll)

	local hipFlex = math.min(-crouchFactor * 0.95, -seatAmount * 1.48) - bounceWave * 0.24 - math.abs(shadowWave) * 0.18
	local kneeFlex = math.max(crouchFactor * 1.58, seatAmount * 1.52) + bounceWave * 0.42 + math.abs(shadowWave) * 0.30
	local stride = math.sin(walkPhase) * 0.35 * walkAmount * (1 - seatAmount * 0.85) + flossWave * 0.25 + danceWave * 0.22 + orangeWave * 0.32 + hypeWave * 0.26
	if lowerTorsoRoot then
		lowerTorsoRoot.Transform = CFrame.new(
			(flossWave * 0.22 + danceWave * 0.16 + shadowWave * 0.18 + hypeWave * 0.20) * scale,
			-(crouchFactor * 0.40 + seatAmount * 0.42 + bounceWave * 0.12 + math.abs(shadowWave) * 0.10) * scale,
			-(crouchFactor * 0.11 + seatAmount * 0.14) * scale
		)
	end
	if leftHip then
		leftHip.Transform = CFrame.Angles(hipFlex + stride, 0, flossWave * 0.10 + lDanceWave * 0.12)
	end
	if rightHip then
		rightHip.Transform = CFrame.Angles(hipFlex - stride, 0, flossWave * 0.10 - lDanceWave * 0.12)
	end
	if leftKnee then
		leftKnee.Transform = CFrame.Angles(kneeFlex + math.max(0, -math.cos(walkPhase)) * 0.35 * walkAmount * (1 - seatAmount * 0.85), 0, 0)
	end
	if rightKnee then
		rightKnee.Transform = CFrame.Angles(kneeFlex + math.max(0, math.cos(walkPhase)) * 0.35 * walkAmount * (1 - seatAmount * 0.85), 0, 0)
	end

	if waist and waist.Part0 then
		local torsoLean = rawPitch * 0.08 + crouchFactor * 0.14 + seatAmount * 0.06 + math.sin(walkPhase) * 0.02 * walkAmount + bounceWave * 0.12 + math.abs(shadowWave) * 0.10
		local torsoTwist = math.sin(walkPhase) * 0.05 * walkAmount - yawVelocity * 0.03 + scanYaw * 0.18 + flossWave * 0.42 + danceWave * 0.32 + shadowWave * 0.28 + lDanceWave * 0.25
		applyJointRotation(waist, body.Rotation * CFrame.Angles(torsoLean, torsoTwist, smoothHeadRoll * 0.45))
	end

	local pointingArm = left.held and left or right

	targetScanTimer += dt
	local shouldScanTarget = (FORCE_AIMANT_CIBLE > 0) and (targetScanTimer >= INTERVALLE_CIBLE)
	if shouldScanTarget then
		targetScanTimer %= INTERVALLE_CIBLE
	end

	for i = 1, #arms do
		local arm = arms[i]
		if arm.strikeTimer > 0 then
			arm.strikeTimer = math.max(0, arm.strikeTimer - dt)
		end

		local activeArm = arm.held or not anyHeld
		local asymOffset = (arm == right) and 0.05 or -0.03
		local asymPhase = (arm == right) and 0.45 or 0

		local gazeFollow = activeArm and (rawPitch * 0.32) or 0
		local raise = arm.raise + 0.30 + asymOffset + crouchFactor * 0.12 + gazeFollow + bounceWave * 0.22
		local spread = arm.spread + 0.14
		local bendGoal = ((bending and activeArm) and 1 or 0) + 0.26
		local strikeBoost = 0

		if bothRaising then
			raise = math.max(raise, DEG_82 + asymOffset + rawPitch * 0.25 + math.sin(now * 2.2 + asymPhase) * 0.035)
			spread = math.max(spread, 0.14 + ((arm == right) and 0.04 or 0))
			bendGoal = math.max(bendGoal, 0.26 + ((arm == left) and 0.05 or 0))
		elseif clicking and activeArm then
			raise = math.max(raise, DEG_82 + rawPitch * 0.25)
		end

		if arm.strikeTimer > 0 then
			local p = 1 - (arm.strikeTimer / DUREE_COUP)
			local arc = math.sin(p * math.pi)
			raise = math.max(raise, DEG_88 + rawPitch * 0.25)
			spread = spread * (1 - arc * 0.55) + (p - 0.5) * 0.22 * arm.strikeDir
			bendGoal = bendGoal * (1 - arc * 0.65) + 0.15
			strikeBoost = arc * 0.45
		end

		if presetMode == "ShadowBox" then
			-- Enchaînement dynamique de jabs, crochets et garde mobile
			local phase = now * 10.5 + ((arm == right) and math.pi or 0)
			local punch = math.max(0, math.sin(phase))
			local hookSwing = math.cos(phase) * 0.45
			raise = DEG_88 + punch * 0.30 + hookSwing * 0.20
			spread = -0.05 + punch * 0.28 + hookSwing * 0.35
			bendGoal = 0.90 - punch * 0.78
			strikeBoost = punch * 0.62
		elseif presetMode == "TakeTheL" then
			-- Mouvement de bras L en rythme avec balayage et pliage actif
			local lSweep = math.sin(now * 6.2)
			if arm == right then
				raise = DEG_95 + lSweep * 0.24
				spread = 0.24 + math.cos(now * 6.2) * 0.22
				bendGoal = 0.75 - lSweep * 0.25
			else
				raise = DEG_22 + math.abs(lSweep) * 0.42
				spread = 0.22 + lSweep * 0.20
				bendGoal = 0.30 + math.abs(lSweep) * 0.30
			end
		elseif presetMode == "OrangeJustice" then
			-- Bras en balancier dynamique gauche/droite avec extension/repli
			local side = (arm == right) and 1 or -1
			local osc = math.sin(now * 8.6 + side * 1.1)
			raise = DEG_82 + osc * 0.55
			spread = 0.45 + osc * 0.55
			bendGoal = 0.65 - osc * 0.35
		elseif presetMode == "Hype" then
			-- Grands mouvements alternés rapides
			local dir = (arm == right) and 1 or -1
			local osc = math.sin(now * 8.2 + ((arm == right) and 0 or math.pi * 0.65))
			raise = DEG_68 + osc * 0.72 * dir
			spread = 0.55 + math.cos(now * 8.2) * 0.65
			bendGoal = 0.55 + math.abs(osc) * 0.35
		elseif presetMode == "Hug" then
			-- Ouverture puis fermeture vivante des bras
			local hugSwing = math.sin(now * 4.5)
			raise = DEG_82 + hugSwing * 0.25
			spread = -0.15 + hugSwing * 0.55
			bendGoal = 0.55 - hugSwing * 0.40
		elseif presetMode == "Wave" then
			-- Salutation / coucou dynamique avec balayage et poignet vivant
			if arm == right then
				local waveMotion = math.sin(now * 10.5)
				raise = DEG_132 + waveMotion * 0.32
				spread = 0.62 + waveMotion * 0.75
				bendGoal = 0.52 - waveMotion * 0.22
			else
				local leftSwing = math.sin(now * 4.5) * 0.22
				raise = DEG_22 + math.abs(leftSwing)
				spread = 0.22 + leftSwing
				bendGoal = 0.28 + math.abs(leftSwing) * 0.4
			end
		elseif presetMode == "Dab" then
			-- Mouvement de dab dynamique avec balayage et repli
			local sweep = math.sin(now * 6.0)
			if arm == right then
				raise = DEG_148 + sweep * 0.28
				spread = -0.65 + sweep * 0.45
				bendGoal = 0.25 - sweep * 0.20
			else
				raise = DEG_132 - sweep * 0.24
				spread = -0.60 + sweep * 0.35
				bendGoal = 0.85 + sweep * 0.15
			end
		elseif presetMode == "Floss" then
			-- Balayage large d'avant en arrière et sur les côtés
			local sideOsc = math.sin(flossPhase + ((arm == right) and 0 or math.pi))
			local crossOsc = math.cos(flossPhase + ((arm == right) and 0 or math.pi))
			raise = DEG_68 + crossOsc * 0.55
			spread = 0.48 + sideOsc * 1.05
			bendGoal = 0.55 - sideOsc * 0.40
		elseif presetMode == "Bounce" then
			local beat = math.sin(now * 7.5)
			raise = DEG_48 + bounceWave * 0.72 + beat * 0.22
			spread = 0.35 + beat * 0.45
			bendGoal = 0.65 - bounceWave * 0.40
		elseif presetMode == "Clap" then
			-- Mouvement d'aller-retour marqué des mains
			local clapSwing = math.sin(now * 9.5)
			raise = DEG_85 + clapSwing * 0.24
			spread = -0.25 + clapSwing * 0.65
			bendGoal = 0.65 - clapSwing * 0.38
		elseif presetMode == "Victory" then
			-- Bras levés et animés en rythme
			local vicWave = math.sin(now * 6.5)
			raise = DEG_165 + vicWave * 0.25
			spread = 0.58 + vicWave * 0.42
			bendGoal = 0.25 - vicWave * 0.18
		elseif presetMode == "Dance" then
			local dir = (arm == right) and 1 or -1
			local osc = math.sin(now * 7.2 + ((arm == right) and 0 or math.pi))
			raise = DEG_95 + osc * 0.92 * dir
			spread = 0.45 + math.cos(now * 7.2) * 0.68
			bendGoal = 0.45 + math.abs(osc) * 0.42
		elseif presetMode == "Flex" then
			-- Contraction / extension dynamique des bras
			local flexOsc = math.sin(now * 5.2)
			raise = DEG_112 + flexOsc * 0.28
			spread = 0.68 + flexOsc * 0.35
			bendGoal = 0.75 + flexOsc * 0.25
		elseif presetMode == "Point" then
			if arm == pointingArm then
				local pointPulse = math.sin(now * 5.0) * 0.08
				raise = DEG_88 + rawPitch * 0.35 + pointPulse
				spread = 0.08 + pointPulse
				bendGoal = 0.05
				strikeBoost = math.max(strikeBoost, 0.25)
			else
				raise = DEG_16 + breathing * 0.15
				spread = 0.18
				bendGoal = 0.28
			end
		elseif frontArmsMode then
			raise = DEG_64 + asymOffset * 0.5 + breathing * 0.06
			spread = 0.18
			bendGoal = 0.78
		elseif headTouchMode then
			if arm == right then
				raise = DEG_142 + math.sin(now * 7) * 0.08
				spread = 0.28 + math.cos(now * 6) * 0.06
				bendGoal = 0.92
			else
				raise = DEG_16 + breathing * 0.18
				spread = 0.18
				bendGoal = 0.25
			end
		end

		local goal = Vector3.new(raise, spread, bendGoal)
		local accel = (goal - arm.pos) * RAIDEUR - arm.vel * AMORTI
		arm.vel += accel * dt
		if arm.vel.Magnitude > VITESSE_MAX_BRAS then
			arm.vel = arm.vel.Unit * VITESSE_MAX_BRAS
		end
		arm.pos += arm.vel * dt

		local bendFactor = math.clamp(arm.pos.Z, 0, 1)
		local turnLag = -yawVelocity * 0.065 * (arm.held and 0.15 or 1)

		local shoulderPos = body:PointToWorldSpace(Vector3.new(arm.side * 0.95, -1.08, 0.15) * scale)
		local reach = arm.length * arm.reachMult * (1.02 - 0.34 * bendFactor + strikeBoost)
		local aimDir = (body.Rotation * CFrame.Angles(0, turnLag, -(arm.pos.Y * 0.95 + 0.08) * arm.side) * CFrame.Angles(arm.pos.X + breathing * 0.022, 0, 0))
			:VectorToWorldSpace(Vector3.new(0, -1, 0))

		if FORCE_AIMANT_CIBLE > 0 and (arm.held or clicking or arm.strikeTimer > 0 or (presetMode == "Point" and arm == pointingArm)) then
			if shouldScanTarget then
				cachedTargetPos = findTargetPoint(shoulderPos, aimDir)
			end
			if cachedTargetPos then
				local toTarget = (cachedTargetPos - shoulderPos).Unit
				aimDir = aimDir:Lerp(toTarget, FORCE_AIMANT_CIBLE).Unit
			end
		end

		local targetHandPos = shoulderPos + aimDir * reach

		local midPoint = shoulderPos:Lerp(targetHandPos, 0.52)
		local poleOffset = body:VectorToWorldSpace(Vector3.new(
			arm.side * (0.20 + bendFactor * 0.18),
			-(0.20 + bendFactor * 0.28) - strikeBoost * 0.12,
			0.16 + bendFactor * 0.16 + strikeBoost * 0.20
		) * scale)
		local elbowPos = midPoint + poleOffset

		local toElbow = (elbowPos - shoulderPos)
		local upperRot = (toElbow.Magnitude > 0.001)
			and (CFrame.lookAt(shoulderPos, elbowPos) * CFrame.Angles(HALF_PI, 0, 0)).Rotation
			or body.Rotation

		local toHand = (targetHandPos - elbowPos)
		local elbowRot = (toHand.Magnitude > 0.001)
			and (CFrame.lookAt(elbowPos, targetHandPos) * CFrame.Angles(HALF_PI, 0, 0)).Rotation
			or upperRot

		local emoteWrist = 0
		if presetMode == "Wave" and arm == right then
			emoteWrist = math.sin(now * 10.5) * 0.52
		elseif presetMode == "ShadowBox" then
			emoteWrist = math.sin(now * 10.5 + ((arm == right) and math.pi or 0)) * 0.30
		elseif presetMode == "Dance" or presetMode == "Hype" or presetMode == "Floss" then
			emoteWrist = math.sin(now * 8.0 + ((arm == right) and 0 or math.pi)) * 0.28
		end

		local targetElbowAngle = math.clamp(bendFactor * 1.32, 0, 1.65)
		local targetWristPitch = -targetElbowAngle * 0.30 + rawPitch * 0.22 + strikeBoost * 0.28 + emoteWrist * 0.45
		local targetWristRoll = -arm.side * (0.16 + bendFactor * 0.20) + emoteWrist

		local limbAlpha = smooth(INERTIE_MEMBRE, dt)
		arm.smoothElbowAngle += (targetElbowAngle - arm.smoothElbowAngle) * limbAlpha
		arm.smoothWristPitch += (targetWristPitch - arm.smoothWristPitch) * limbAlpha
		arm.smoothWristRoll += (targetWristRoll - arm.smoothWristRoll) * limbAlpha

		local wristRot = elbowRot * CFrame.Angles(arm.smoothWristPitch, 0, arm.smoothWristRoll)

		arm.handCF = CFrame.new(targetHandPos) * wristRot * CFrame.Angles(-HALF_PI, 0, 0)

		applyJointRotation(arm.joint, upperRot)
		if arm.elbowJoint then
			arm.elbowJoint.Transform = CFrame.Angles(arm.smoothElbowAngle, 0, -arm.side * bendFactor * 0.16)
		end
		if arm.wristJoint then
			arm.wristJoint.Transform = CFrame.Angles(arm.smoothWristPitch, 0, arm.smoothWristRoll)
		end
	end

	if neck and neck.Part0 then
		applyJointRotation(neck, headCFrame.Rotation * CFrame.Angles(-(crouchAmount + seatAmount) * 0.05, 0, 0))
	end

	lastHeadCFrame = headCFrame
	replicate(dt, headCFrame, speed)
end))

_G.FakeVR_Cleanup = function()
	active = false
	stopTutorialUI()
	pcall(function()
		RunService:UnbindFromRenderStep("FakeVR_Mouse")
	end)
	for i = 1, #connections do
		pcall(function() connections[i]:Disconnect() end)
	end
	table.clear(connections)
	unlockMouse()
	if gui then
		pcall(function() gui:Destroy() end)
	end
	if tutoGui then
		pcall(function() tutoGui:Destroy() end)
	end
	_G.FakeVR_Cleanup = nil
end
