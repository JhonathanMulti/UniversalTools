local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local LocalPlayer = Players.LocalPlayer

local Hitbox = {}
local Ctx = nil
local Records = {}
local VisualFolder = nil
local HitboxBlue = BrickColor.new("Really blue").Color
local HitboxRgb = { R = 110, G = 225, B = 255 }

function Hitbox.Init(ctx)
    Ctx = ctx
    VisualFolder = Instance.new("Folder")
    VisualFolder.Name = "UniversalHitboxVisuals"
    VisualFolder.Parent = Workspace

    local c = Ctx.Settings.HitboxColor
    HitboxRgb.R = math.clamp(math.floor((c.R * 255) + 0.5), 0, 255)
    HitboxRgb.G = math.clamp(math.floor((c.G * 255) + 0.5), 0, 255)
    HitboxRgb.B = math.clamp(math.floor((c.B * 255) + 0.5), 0, 255)
end

local function GetEffectiveSize(partName)
    local S = Ctx.Settings
    local size = math.clamp(S.HitboxSize, 1, 15)
    if partName == "Head" then
        size = math.min(size, S.HitboxMaxHeadSize)
    end
    return size
end

local function GetEffectiveColor(player)
    local S = Ctx.Settings
    if S.HitboxColorMode == "Team" and player and player.Team then
        local ok, teamColor = pcall(function() return player.Team.TeamColor.Color end)
        if ok and typeof(teamColor) == "Color3" then
            return teamColor
        end
    end
    return S.HitboxColor
end

local function RemoveVisual(record)
    if record and record.box then
        pcall(function() record.box:Destroy() end)
        record.box = nil
        record.visualSize = nil
        record.visualColor = nil
    end
end

local function UpdateVisual(record, root, effectiveSize, targetColor)
    if not Ctx.Settings.HitboxVisuals or not root or not root.Parent or not VisualFolder then
        RemoveVisual(record)
        return
    end

    if not record.box then
        local box = Instance.new("SelectionBox")
        box.Name = "UniversalHitboxVisual"
        box.Adornee = root
        box.Transparency = 0.08
        box.SurfaceTransparency = 0.89
        box.Parent = VisualFolder
        record.box = box
    elseif record.box.Adornee ~= root then
        record.box.Adornee = root
    end

    if record.visualColor ~= targetColor then
        record.box.Color3 = targetColor
        record.box.SurfaceColor3 = targetColor
        record.visualColor = targetColor
    end

    if record.visualSize ~= effectiveSize then
        record.box.LineThickness = math.clamp(effectiveSize * 0.006, 0.008, 0.12)
        record.visualSize = effectiveSize
    end
end

function Hitbox.RestorePlayer(player)
    local record = Records[player]
    if not record then return end

    RemoveVisual(record)

    local root = record.root
    if root and root.Parent then
        pcall(function()
            root.Size = record.size
            root.Transparency = record.alpha
            root.Color = record.color
            root.Material = record.material
            root.CanCollide = record.collide
        end)
    end

    Records[player] = nil
end

function Hitbox.ClearAll()
    for player in pairs(Records) do
        Hitbox.RestorePlayer(player)
    end
end

function Hitbox.UpdateAll()
    local S = Ctx.Settings
    if Ctx.State.IsUnloaded or not S.HitboxEnabled then
        Hitbox.ClearAll()
        return
    end

    local effectiveSize = GetEffectiveSize(S.HitboxPart)
    local targetSize = Vector3.new(effectiveSize, effectiveSize, effectiveSize)
    local isHead = S.HitboxPart == "Head"

    for player, record in pairs(Records) do
        if player.Parent ~= Players or not Ctx.IsPlayerTeamWhitelisted(player) then
            Hitbox.RestorePlayer(player)
        else
            local char = player.Character
            local hum = char and char:FindFirstChildOfClass("Humanoid")
            local part = (char and hum and hum.Health > 0) and char:FindFirstChild(S.HitboxPart) or nil
            if part and not part:IsA("BasePart") then part = nil end

            if record.root ~= part then
                Hitbox.RestorePlayer(player)
            end
        end
    end

    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer and Ctx.IsPlayerTeamWhitelisted(player) then
            local char = player.Character
            local hum = char and char:FindFirstChildOfClass("Humanoid")
            local part = (char and hum and hum.Health > 0) and char:FindFirstChild(S.HitboxPart) or nil

            if part and part:IsA("BasePart") then
                local record = Records[player]
                if not record then
                    record = {
                        root = part,
                        size = part.Size,
                        alpha = part.Transparency,
                        color = part.Color,
                        material = part.Material,
                        collide = part.CanCollide,
                    }
                    Records[player] = record
                end

                pcall(function()
                    if part.Size ~= targetSize then part.Size = targetSize end

                    if isHead then
                        if part.Transparency ~= 1 then part.Transparency = 1 end
                    else
                        if part.Transparency ~= 1 then part.Transparency = 1 end
                        if part.Color ~= HitboxBlue then part.Color = HitboxBlue end
                        if part.Material ~= Enum.Material.Neon then part.Material = Enum.Material.Neon end
                        if part.CanCollide then part.CanCollide = false end
                    end
                end)

                UpdateVisual(record, part, effectiveSize, GetEffectiveColor(player))
            else
                Hitbox.RestorePlayer(player)
            end
        end
    end
end

function Hitbox.ResetRgb()
    HitboxRgb.R, HitboxRgb.G, HitboxRgb.B = 110, 225, 255
end

function Hitbox.Unload()
    Hitbox.ClearAll()
    if VisualFolder then
        pcall(function() VisualFolder:Destroy() end)
        VisualFolder = nil
    end
end

function Hitbox.BuildUI(hitboxTab)
    local S = Ctx.Settings

    hitboxTab:New("Title")({ Title = "Hitbox Expander" })

    hitboxTab:New("Toggle")({
        Title = "Enable Hitbox",
        Description = "Aplica nos times marcados na Team Whitelist",
        DefaultValue = S.HitboxEnabled,
        Callback = function(enabled)
            S.HitboxEnabled = enabled
            if not enabled then
                Hitbox.ClearAll()
            end
            Ctx.ScheduleAutoSave()
        end,
    })

    hitboxTab:New("Toggle")({
        Title = "Hitbox Visuals",
        Description = "Exibe SelectionBox na parte expandida",
        DefaultValue = S.HitboxVisuals,
        Callback = function(enabled)
            S.HitboxVisuals = enabled
            if not enabled then
                for _, record in pairs(Records) do
                    RemoveVisual(record)
                end
            end
            Ctx.ScheduleAutoSave()
        end,
    })

    hitboxTab:New("Dropdown")({
        Title = "Hitbox Color Mode",
        Description = "Custom = cor específica | Team = cor do time",
        Options = { "Custom", "Team" },
        Default = S.HitboxColorMode,
        Callback = function(mode)
            S.HitboxColorMode = mode == "Team" and "Team" or "Custom"
            for _, record in pairs(Records) do
                record.visualColor = nil
            end
            Ctx.ScheduleAutoSave()
        end,
    })

    hitboxTab:New("Dropdown")({
        Title = "Hitbox Part",
        Options = { "HumanoidRootPart", "Head", "UpperTorso", "LowerTorso", "Torso" },
        Default = S.HitboxPart,
        Callback = function(partName)
            S.HitboxPart = partName
            Hitbox.ClearAll()
            Ctx.ScheduleAutoSave()
        end,
    })

    hitboxTab:New("Slider")({
        Title = "Hitbox Size (studs)",
        Description = "1-15 studs (Head limitada a 6 para evitar freeze)",
        Default = S.HitboxSize,
        Minimum = 1,
        Maximum = 15,
        DecimalCount = 1,
        Callback = function(value)
            S.HitboxSize = math.clamp(value, 1, 15)
            Ctx.ScheduleAutoSave()
        end,
    })

    local function syncColor()
        S.HitboxColor = Color3.fromRGB(HitboxRgb.R, HitboxRgb.G, HitboxRgb.B)
        Ctx.ScheduleAutoSave()
    end

    hitboxTab:New("Slider")({
        Title = "Visual R",
        Default = HitboxRgb.R,
        Minimum = 0,
        Maximum = 255,
        DecimalCount = 0,
        Callback = function(v)
            HitboxRgb.R = v
            syncColor()
        end,
    })

    hitboxTab:New("Slider")({
        Title = "Visual G",
        Default = HitboxRgb.G,
        Minimum = 0,
        Maximum = 255,
        DecimalCount = 0,
        Callback = function(v)
            HitboxRgb.G = v
            syncColor()
        end,
    })

    hitboxTab:New("Slider")({
        Title = "Visual B",
        Default = HitboxRgb.B,
        Minimum = 0,
        Maximum = 255,
        DecimalCount = 0,
        Callback = function(v)
            HitboxRgb.B = v
            syncColor()
        end,
    })
end

return Hitbox
