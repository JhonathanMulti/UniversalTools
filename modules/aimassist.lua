local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local LocalPlayer = Players.LocalPlayer

local AimAssist = {}
local Ctx = nil
local FOVCircle = nil
local LockedTarget = nil
local LastNotification = 0

function AimAssist.Init(ctx)
    Ctx = ctx
end

local function IsPositionVisible(targetPosition, targetCharacter)
    local cam = Workspace.CurrentCamera
    if not cam then return false end

    local origin = cam.CFrame.Position
    local direction = targetPosition - origin

    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Blacklist
    params.FilterDescendantsInstances = { LocalPlayer.Character }

    local result = Workspace:Raycast(origin, direction, params)
    if not result then return true end
    return result.Instance:IsDescendantOf(targetCharacter)
end

local function IsAimKeyPressed()
    local aimKey = Ctx.Settings.AimKey
    if aimKey.EnumType == Enum.UserInputType then
        return UserInputService:IsMouseButtonPressed(aimKey)
    end
    return UserInputService:IsKeyDown(aimKey)
end

local function IsTargetValid(player)
    local S = Ctx.Settings
    if not player or player == LocalPlayer or not Ctx.IsPlayerTeamWhitelisted(player) then
        return false
    end

    local char = player.Character
    if not char then return false end

    local aimPart = char:FindFirstChild(S.AimPart)
    local rootPart = char:FindFirstChild("HumanoidRootPart")
    local humanoid = char:FindFirstChildOfClass("Humanoid")
    if not aimPart or not rootPart or not humanoid or humanoid.Health <= 0 then
        return false
    end

    local localChar = LocalPlayer.Character
    local localRoot = localChar and localChar:FindFirstChild("HumanoidRootPart")
    if not localRoot then return false end

    return (localRoot.Position - rootPart.Position).Magnitude <= S.MaxRange
end

local function GetBestTarget()
    local cam = Workspace.CurrentCamera
    if not cam then return nil end

    local S = Ctx.Settings
    local viewport = cam.ViewportSize
    local screenCenter = Vector2.new(viewport.X / 2, viewport.Y / 2)

    local localChar = LocalPlayer.Character
    local localRoot = localChar and localChar:FindFirstChild("HumanoidRootPart")
    if not localRoot then return nil end

    local bestTarget = nil
    local bestDistance = math.huge

    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer and Ctx.IsPlayerTeamWhitelisted(player) then
            local char = player.Character
            if char then
                local aimPart = char:FindFirstChild(S.AimPart)
                local rootPart = char:FindFirstChild("HumanoidRootPart")
                local humanoid = char:FindFirstChildOfClass("Humanoid")

                if aimPart and rootPart and humanoid and humanoid.Health > 0 then
                    local screenPos, isOnScreen = Ctx.WorldToScreen(aimPart.Position)
                    local screenDist = (screenPos - screenCenter).Magnitude
                    local worldDist = (localRoot.Position - rootPart.Position).Magnitude

                    if isOnScreen and screenDist <= S.FOVRadius and worldDist <= S.MaxRange then
                        local blocked = S.VisibleOnly and not IsPositionVisible(aimPart.Position, char)
                        if not blocked and worldDist < bestDistance then
                            bestDistance = worldDist
                            bestTarget = player
                        end
                    end
                end
            end
        end
    end

    return bestTarget
end

function AimAssist.UpdateFOVCircle()
    local cam = Workspace.CurrentCamera
    if not cam then return end

    local S = Ctx.Settings
    local viewport = cam.ViewportSize
    local center = Vector2.new(viewport.X / 2, viewport.Y / 2)

    if S.ShowFOVCircle then
        if not FOVCircle then
            FOVCircle = Drawing.new("Circle")
            FOVCircle.NumSides = 64
            FOVCircle.Thickness = 3
            FOVCircle.Color = Color3.fromRGB(0, 255, 0)
            FOVCircle.Transparency = 0.7
            FOVCircle.Filled = false
        end
        FOVCircle.Position = center
        FOVCircle.Radius = S.FOVRadius
        FOVCircle.Visible = true
    elseif FOVCircle then
        pcall(function() FOVCircle:Remove() end)
        FOVCircle = nil
    end
end

function AimAssist.Update()
    AimAssist.UpdateFOVCircle()

    local S = Ctx.Settings
    if not S.AimAssistEnabled then
        LockedTarget = nil
        return
    end

    local shouldAim = (S.AimAssistMode == "Toggle" and S.AimAssistActive)
        or (S.AimAssistMode == "Hold" and IsAimKeyPressed())

    if not shouldAim then
        LockedTarget = nil
        return
    end

    if not IsTargetValid(LockedTarget) then
        LockedTarget = nil
    end
    if not LockedTarget then
        LockedTarget = GetBestTarget()
    end

    local targetPlayer = LockedTarget
    if not targetPlayer then return end

    local cam = Workspace.CurrentCamera
    local char = targetPlayer.Character
    local targetPart = char and char:FindFirstChild(S.AimPart)
    local rootPart = char and char:FindFirstChild("HumanoidRootPart")
    local localChar = LocalPlayer.Character
    local localRoot = localChar and localChar:FindFirstChild("HumanoidRootPart")

    if not cam or not targetPart or not rootPart or not localRoot then
        LockedTarget = nil
        return
    end

    if S.VisibleOnly and not IsPositionVisible(targetPart.Position, char) then
        return
    end

    local targetDist = (localRoot.Position - rootPart.Position).Magnitude
    local targetCFrame = CFrame.lookAt(cam.CFrame.Position, targetPart.Position)
    cam.CFrame = cam.CFrame:Lerp(targetCFrame, S.SnapFactor)

    if tick() - LastNotification > 1 then
        Ctx.SafeNotify({
            Title = "AimAssist",
            Description = "Snapping to " .. targetPlayer.Name .. " (" .. math.floor(targetDist) .. "m)",
            Duration = 1.5,
            Type = "Success",
        })
        LastNotification = tick()
    end
end

function AimAssist.OnInputBegan(input, gameProcessed)
    if gameProcessed then return end
    local S = Ctx.Settings

    if S.AimAssistEnabled and S.AimAssistMode == "Toggle" then
        local pressed = (S.AimKey.EnumType == Enum.UserInputType and input.UserInputType == S.AimKey)
            or (S.AimKey.EnumType ~= Enum.UserInputType and input.KeyCode == S.AimKey)

        if pressed then
            S.AimAssistActive = not S.AimAssistActive
            if not S.AimAssistActive then
                LockedTarget = nil
            end

            Ctx.SafeNotify({
                Title = "Assist Toggle",
                Description = S.AimAssistActive and "Locked ON" or "Locked OFF",
                Duration = 2,
                Type = S.AimAssistActive and "Success" or "Info",
            })
        end
    end
end

function AimAssist.ClearAll()
    LockedTarget = nil
    if FOVCircle then
        pcall(function() FOVCircle:Remove() end)
        FOVCircle = nil
    end
end

function AimAssist.BuildMainUI(mainTab)
    local S = Ctx.Settings

    mainTab:New("Title")({ Title = "AimAssist Settings" })

    mainTab:New("Toggle")({
        Title = "Enable AimAssist",
        Description = "Enable AimAssist (Hold or Toggle mode)",
        DefaultValue = S.AimAssistEnabled,
        Callback = function(enabled)
            S.AimAssistEnabled = enabled
            if not enabled then
                S.AimAssistActive = false
                LockedTarget = nil
            end
            Ctx.ScheduleAutoSave()
            Ctx.SafeNotify({
                Title = "AimAssist",
                Description = enabled and "Enabled" or "Disabled",
                Duration = 2,
                Type = enabled and "Success" or "Info",
            })
        end,
    })

    mainTab:New("Dropdown")({
        Title = "AimAssist Mode",
        Description = "Hold = hold key | Toggle = press once to lock/unlock",
        Options = { "Hold", "Toggle" },
        Default = S.AimAssistMode,
        Callback = function(mode)
            S.AimAssistMode = mode
            Ctx.ScheduleAutoSave()
        end,
    })

    mainTab:New("Keybind")({
        Title = "Aim Key",
        Description = "Hold/Toggle key (default: Right Click)",
        DefaultKeybind = S.AimKey.Name,
        Callback = function(key)
            S.AimKey = key
            Ctx.ScheduleAutoSave()
        end,
    })

    mainTab:New("Dropdown")({
        Title = "Aim Part",
        Options = { "Head", "HumanoidRootPart", "UpperTorso", "LowerTorso", "Torso" },
        Default = S.AimPart,
        Callback = function(partName)
            S.AimPart = partName
            Ctx.ScheduleAutoSave()
        end,
    })

    mainTab:New("Slider")({
        Title = "FOV Radius (px)",
        Description = "Circle size at screen center",
        Default = S.FOVRadius,
        Minimum = 50,
        Maximum = 500,
        DecimalCount = 0,
        Callback = function(value)
            S.FOVRadius = value
            Ctx.ScheduleAutoSave()
        end,
    })

    mainTab:New("Slider")({
        Title = "Max Range (studs)",
        Description = "Maximum 3D distance",
        Default = S.MaxRange,
        Minimum = 50,
        Maximum = 2000,
        DecimalCount = 0,
        Callback = function(value)
            S.MaxRange = value
            Ctx.ScheduleAutoSave()
        end,
    })

    mainTab:New("Slider")({
        Title = "Snap Speed",
        Description = "0.2 = smooth, 1.0 = instant snap",
        Default = S.SnapFactor,
        Minimum = 0.1,
        Maximum = 1,
        DecimalCount = 1,
        Callback = function(value)
            S.SnapFactor = value
            Ctx.ScheduleAutoSave()
        end,
    })

    mainTab:New("Toggle")({
        Title = "Visible Only",
        Description = "ON: Cannot aim through walls",
        DefaultValue = S.VisibleOnly,
        Callback = function(enabled)
            S.VisibleOnly = enabled
            Ctx.ScheduleAutoSave()
        end,
    })
end

function AimAssist.BuildVisualsUI(visualsTab)
    local S = Ctx.Settings
    visualsTab:New("Title")({ Title = "FOV Circle" })

    visualsTab:New("Toggle")({
        Title = "Show FOV Circle",
        Description = "Green circle at screen center",
        DefaultValue = S.ShowFOVCircle,
        Callback = function(enabled)
            S.ShowFOVCircle = enabled
            Ctx.ScheduleAutoSave()
        end,
    })
end

return AimAssist
