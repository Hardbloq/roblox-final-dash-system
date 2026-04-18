-- Features I added to show my understanding:
-- 1. Physics based movement: I used CFrame tweening so the dash looks smooth and doesn't just snap, and I made the direction based off the camera but flattened it so you always dash sideways and not up into the sky.
-- 2. State Management: I used an OOP Controller class so when the player respawns or dies it cleans everything up and doesn't cause memory leaks.
-- 3. Trail System: Instead of making new parts every time you dash, I reuse the same ones over and over and just fade them with tweens, which runs way better on low end devices.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

-- These are the constants used all over the module
local CONFIG = {
	DashKey = Enum.KeyCode.Q,
	DashDistance = 32,
	DashDuration = 0.22,
	UpwardBoost = 4,
	DashCooldown = 2,
	TrailLifetime = 0.45,
	TrailSpawnInterval = 0.02,
	BarIdleColor = Color3.fromRGB(120, 210, 255),
	BarReadyColor = Color3.fromRGB(140, 255, 170),
	MinInputMagnitude = 0.05,
}

local mathclamp, mathhuge = math.clamp, math.huge
local vector, newcframe = Vector3.new, CFrame.new

local DashController = {}
DashController.__index = DashController

-- This is the main controller class
-- It handles character binding, dash logic, and UI
-- It also manages the trail pool and UI animations
-- I also constructed a connections table so all connections can be placed in one area , and cleaned all at once when necessary
function DashController.new()
	local self = setmetatable({}, DashController)

	self.Player = Players.LocalPlayer
	self.Character = nil
	self.Root = nil
	self.Humanoid = nil

	self.IsDashing = false
	self.LastDashTime = -mathhuge
	self.ActiveTween = nil

	self.TrailPool = {}
	self.TrailIndex = 1
	self.TrailAccumulator = 0
	self.OriginalTrailSize = nil

	self.Gui = nil
	self.BarFill = nil

	self.Connections = {}
	self.IsDestroyed = false

	return self
end

-- This adds connections to the connections table I mentioned earlier
function DashController:AddConnection(conn)
	if conn then
		table.insert(self.Connections, conn)
	end
	return conn
end

-- This remove connections in the connections table I mentioned earlier. Saves the user from memory leaks
function DashController:DisconnectAll()
	for i = #self.Connections, 1, -1 do
		local conn = self.Connections[i]
		self.Connections[i] = nil
		if conn and conn.Disconnect then
			conn:Disconnect()
		end
	end
end

-- This binds the local character to the controller
function DashController:BindToCharacter(character)
	self.Character = character
	self.Root = nil
	self.Humanoid = nil

	if not character or not character.Parent then
		return
	end

	self.Root = character:WaitForChild("HumanoidRootPart")
	self.Humanoid = character:FindFirstChildOfClass("Humanoid")

	if self.Humanoid then
		self:AddConnection(self.Humanoid.Died:Connect(function()
			self:OnCharacterDied()
		end))
	end
end

function DashController:OnCharacterAdded(character)
	self:BindToCharacter(character)
end

-- Removes lingering instances including tweens and parts , resets variables to escape the dash breaking
function DashController:OnCharacterDied()
	if self.ActiveTween then
		self.ActiveTween:Cancel()
		self.ActiveTween = nil
	end

	self.IsDashing = false

	for _, part in ipairs(self.TrailPool) do
		part.Transparency = 1
		part.Parent = nil
	end
end

-- Connects UI
function DashController:LoadUI()
	local playerGui = self.Player:WaitForChild("PlayerGui")
	if not playerGui then return end

	self.Gui = playerGui:WaitForChild("DashAbilityUI")
	if not self.Gui then return end

	local bg = self.Gui:WaitForChild("CooldownBackground")
	self.BarFill = bg and bg:WaitForChild("CooldownFill") or nil
end

-- Creates trail pool
function DashController:LoadTrailPool()
	local pool = ReplicatedStorage:WaitForChild("DashTrailPool")
	if not pool then return end

	for _, part in ipairs(pool:GetChildren()) do
		if part:IsA("BasePart") then
			table.insert(self.TrailPool, part)
			if not self.OriginalTrailSize then
				self.OriginalTrailSize = part.Size
			end
		end
	end
end

-- Handles dash logic and direction as well based off keys
function DashController:GetDashDirection()
	if not self.Root then
		return vector(0, 0, 0)
	end

	local camera = Workspace.CurrentCamera
	local camCF = camera and camera.CFrame or self.Root.CFrame

	local camLook = camCF.LookVector
	local flatLook = vector(camLook.X, 0, camLook.Z)
	if flatLook.Magnitude < 1e-3 then
		flatLook = self.Root.CFrame.LookVector
	end
	flatLook = flatLook.Unit

	local flatRight = vector(-flatLook.Z, 0, flatLook.X)

	local input = vector(0, 0, 0)
	if UserInputService:IsKeyDown(Enum.KeyCode.W) then input = input + flatLook end
	if UserInputService:IsKeyDown(Enum.KeyCode.S) then input = input - flatLook end
	if UserInputService:IsKeyDown(Enum.KeyCode.D) then input = input + flatRight end
	if UserInputService:IsKeyDown(Enum.KeyCode.A) then input = input - flatRight end

	if input.Magnitude < CONFIG.MinInputMagnitude then
		input = flatLook
	end

	return input.Unit
end

-- Handles the tweening of the dash parts and constructs the trail parts
function DashController:SpawnTrailPart(position)
	local part = self.TrailPool[self.TrailIndex]
	self.TrailIndex = (self.TrailIndex % #self.TrailPool) + 1

	if not part then return end

	part.CFrame = newcframe(position)
	part.Transparency = 0.2
	part.Size = self.OriginalTrailSize or part.Size
	part.Parent = Workspace

	local fadeInfo = TweenInfo.new(CONFIG.TrailLifetime, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	local fadeTween = TweenService:Create(part, fadeInfo, {
		Transparency = 1,
		Size = part.Size * 0.4,
	})
	fadeTween:Play()
end

-- Handles the actual dash
function DashController:StartDash()
	if self.IsDashing or not self.Root then
		return
	end

	local now = tick()
	if now - self.LastDashTime < CONFIG.DashCooldown then
		return
	end

	self.IsDashing = true
	self.LastDashTime = now
	self.TrailAccumulator = 0

	local direction = self:GetDashDirection()
	local startPos = self.Root.Position
	local endPos = startPos + direction * CONFIG.DashDistance + vector(0, CONFIG.UpwardBoost, 0)

	local dashInfo = TweenInfo.new(CONFIG.DashDuration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	local tween = TweenService:Create(self.Root, dashInfo, {
		CFrame = newcframe(endPos) * (self.Root.CFrame - self.Root.CFrame.Position),
	})

	self.ActiveTween = tween
	tween:Play()

	tween.Completed:Connect(function()
		self.IsDashing = false
		if self.ActiveTween == tween then
			self.ActiveTween = nil
		end
	end)
end

-- Ensures ui is up to date
function DashController:UpdateUI()
	if not self.BarFill then return end

	local since = tick() - self.LastDashTime
	local progress = mathclamp(since / CONFIG.DashCooldown, 0, 1)

	self.BarFill.Size = UDim2.new(progress, 0, 1, 0)
	self.BarFill.BackgroundColor3 = CONFIG.BarIdleColor:Lerp(CONFIG.BarReadyColor, progress)
end

-- Puts all the updating functions under one function so it is consistent from one source.
function DashController:Update(dt)
	if self.IsDestroyed then return end

	if self.IsDashing and self.Root then
		self.TrailAccumulator = self.TrailAccumulator + dt
		while self.TrailAccumulator >= CONFIG.TrailSpawnInterval do
			self.TrailAccumulator = self.TrailAccumulator - CONFIG.TrailSpawnInterval
			self:SpawnTrailPart(self.Root.Position)
		end
	end

	self:UpdateUI()
end

-- The input function with if statements that initiates or rejects the dash input
function DashController:OnInputBegan(input, gameProcessed)
	if gameProcessed then return end
	if input.KeyCode ~= CONFIG.DashKey then return end
	self:StartDash()
end

-- Sets up everything for immediate use
function DashController:Init()
	self.Character = self.Player.Character or self.Player.CharacterAdded:Wait()
	self:BindToCharacter(self.Character)

	self:LoadUI()
	self:LoadTrailPool()

	self:AddConnection(RunService.RenderStepped:Connect(function(dt)
		self:Update(dt)
	end))

	self:AddConnection(UserInputService.InputBegan:Connect(function(input, processed)
		self:OnInputBegan(input, processed)
	end))

	self:AddConnection(self.Player.CharacterAdded:Connect(function(char)
		self:OnCharacterAdded(char)
	end))
end

-- Handles active tween cancellation, trailpool clean up, and disconnects all connections to prevent memory leaks
function DashController:Destroy()
	if self.IsDestroyed then return end
	self.IsDestroyed = true

	if self.ActiveTween then
		self.ActiveTween:Cancel()
		self.ActiveTween = nil
	end

	self:DisconnectAll()
	self.TrailPool = {}
end

local app = DashController.new()
app:Init()
