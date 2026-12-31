local Players = game:GetService("Players")
local LocalPlayer = Players.LocalPlayer

local ESP = {}
local Drawings = {}
local Ctx = nil

local BOUNDING_CORNERS = {
    Vector3.new(1, 1, 1), Vector3.new(1, 1, -1),
    Vector3.new(1, -1, 1), Vector3.new(1, -1, -1),
    Vector3.new(-1, 1, 1), Vector3.new(-1, 1, -1),
    Vector3.new(-1, -1, 1), Vector3.new(-1, -1, -1),
}

function ESP.Init(ctx)
    Ctx = ctx
end

function ESP.RemovePlayer(player)
    local drawings = Drawings[player]
    if not drawings then return end

    for _, drawing in ipairs(drawings) do
        pcall(function() drawing:Remove() end)
    end
    Drawings[player] = nil
end

function ESP.ClearAll()
    for player in pairs(Drawings) do
        ESP.RemovePlayer(player)
    end
end

local function UpdatePlayer(player)
    local S = Ctx.Settings
    if not S.ESPEnabled then
        ESP.RemovePlayer(player)
        return
    end

    local character = player.Character
    local rootPart = character and character:FindFirstChild("HumanoidRootPart")
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")

    if not character or not rootPart or not humanoid or humanoid.Health <= 0 then
        ESP.RemovePlayer(player)
        return
    end

    if not Ctx.IsPlayerTeamWhitelisted(player) then
        ESP.RemovePlayer(player)
        return
    end

    local localCharacter = LocalPlayer.Character
    local localRootPart = localCharacter and localCharacter:FindFirstChild("HumanoidRootPart")
    if not localRootPart then return end

    local boundingCFrame, boundingSize = character:GetBoundingBox()
    local halfSize = boundingSize / 2
    local screenCorners = {}
    local allVisible = true

    for _, corner in ipairs(BOUNDING_CORNERS) do
        local localCorner = Vector3.new(
            corner.X * halfSize.X,
            corner.Y * halfSize.Y,
            corner.Z * halfSize.Z
        )
        local worldCorner = boundingCFrame.Position + boundingCFrame:VectorToWorldSpace(localCorner)
        local screenPos, isOnScreen = Ctx.WorldToScreen(worldCorner)

        if isOnScreen then
            table.insert(screenCorners, screenPos)
        else
            allVisible = false
        end
    end

    if #screenCorners ~= 8 or not allVisible then
        if Drawings[player] then
            for _, drawing in ipairs(Drawings[player]) do
                drawing.Visible = false
            end
        end
        return
    end

    local minX, maxX = math.huge, -math.huge
    local minY, maxY = math.huge, -math.huge

    for _, point in ipairs(screenCorners) do
        minX = math.min(minX, point.X)
        maxX = math.max(maxX, point.X)
        minY = math.min(minY, point.Y)
        maxY = math.max(maxY, point.Y)
    end

    local distance = math.floor((localRootPart.Position - rootPart.Position).Magnitude)
    local healthPercent = math.floor((humanoid.Health / humanoid.MaxHealth) * 100)

    if not Drawings[player] then
        Drawings[player] = {}

        local box = Drawing.new("Quad")
        box.Thickness = 2
        box.Transparency = 1
        box.Filled = false
        table.insert(Drawings[player], box)

        local infoText = Drawing.new("Text")
        infoText.Size = 16
        infoText.Outline = true
        infoText.Center = true
        infoText.Font = 2
        table.insert(Drawings[player], infoText)
    end

    local teamColor = player.Team and player.Team.TeamColor.Color or Color3.new(1, 1, 1)

    local box = Drawings[player][1]
    box.Color = teamColor
    box.PointA = Vector2.new(maxX, minY)
    box.PointB = Vector2.new(minX, minY)
    box.PointC = Vector2.new(minX, maxY)
    box.PointD = Vector2.new(maxX, maxY)
    box.Visible = true

    local infoText = Drawings[player][2]
    infoText.Color = teamColor
    infoText.Text = tostring(distance) .. "m\n" .. tostring(healthPercent) .. "%"
    infoText.Position = Vector2.new((minX + maxX) / 2, maxY + 20)
    infoText.Visible = true
end

function ESP.UpdateAll()
    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer then
            UpdatePlayer(player)
        end
    end
end

function ESP.BuildUI(visualsTab)
    local S = Ctx.Settings
    visualsTab:New("Title")({ Title = "ESP" })

    visualsTab:New("Toggle")({
        Title = "Enable ESP",
        Description = "Box + Distance + Health",
        DefaultValue = S.ESPEnabled,
        Callback = function(enabled)
            S.ESPEnabled = enabled
            if not enabled then
                ESP.ClearAll()
            end
            Ctx.ScheduleAutoSave()
        end,
    })
end

return ESP
