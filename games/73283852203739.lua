local Players = game:GetService("Players")
local LocalPlayer = Players.LocalPlayer

local GameModule = {
    TabName = nil, -- nil = busca o nome real do jogo via MarketplaceService
}

local Circles = {}

local function HasPVPEnabled(player)
    if not player or player.Parent ~= Players then
        return false
    end

    local ok, pvpEnabled, forcePvpEnabled, safezone = pcall(function()
        return player:GetAttribute("PVPAtivado"),
            player:GetAttribute("Force_PVPAtivado"),
            player:GetAttribute("Safezone")
    end)
    if not ok then return false end

    if type(safezone) == "string" and safezone ~= "" then
        return false
    end

    return pvpEnabled == true or forcePvpEnabled == true
end

local function RemoveCircle(player)
    local circle = Circles[player]
    if not circle then return end
    pcall(function() circle:Remove() end)
    Circles[player] = nil
end

local function ClearAllCircles()
    for player in pairs(Circles) do
        RemoveCircle(player)
    end
end

local function UpdatePlayer(ctx, gameCfg, player)
    if ctx.State.IsUnloaded or gameCfg.PVPIndicatorEnabled ~= true then
        RemoveCircle(player)
        return
    end

    if not ctx.IsPlayerTeamWhitelisted(player) or not HasPVPEnabled(player) then
        RemoveCircle(player)
        return
    end

    local char = player.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    local anchor = char and (char:FindFirstChild("Head") or char:FindFirstChild("HumanoidRootPart"))

    if not char or not hum or hum.Health <= 0 or not anchor then
        RemoveCircle(player)
        return
    end

    local screenPos, isOnScreen = ctx.WorldToScreen(anchor.Position + Vector3.new(0, 2.2, 0))
    if not isOnScreen then
        if Circles[player] then
            Circles[player].Visible = false
        end
        return
    end

    local circle = Circles[player]
    if not circle then
        circle = Drawing.new("Circle")
        circle.NumSides = 24
        circle.Filled = true
        circle.Color = Color3.fromRGB(0, 255, 0)
        circle.Transparency = 0.9
        circle.Thickness = 1
        Circles[player] = circle
    end

    local localChar = LocalPlayer.Character
    local localRoot = localChar and localChar:FindFirstChild("HumanoidRootPart")
    local radius = 7
    if localRoot then
        local dist = (localRoot.Position - anchor.Position).Magnitude
        radius = math.clamp(110 / math.max(dist, 12), 4, 10)
    end

    circle.Position = screenPos
    circle.Radius = radius
    circle.Visible = true
end

function GameModule.OnInit(gameCfg)
    if gameCfg.PVPIndicatorEnabled == nil then
        gameCfg.PVPIndicatorEnabled = false
    end
end

function GameModule.BuildUI(tab, gameCfg, ctx)
    tab:New("Title")({ Title = "PVP Check (Atributos do Player)" })

    tab:New("Toggle")({
        Title = "PVP Indicator",
        Description = "Bolinha verde se PVPAtivado/Force_PVPAtivado e Safezone vazio",
        DefaultValue = gameCfg.PVPIndicatorEnabled == true,
        Callback = function(enabled)
            gameCfg.PVPIndicatorEnabled = enabled == true
            if not gameCfg.PVPIndicatorEnabled then
                ClearAllCircles()
            end
            ctx.ScheduleAutoSave()
        end,
    })
end

function GameModule.OnRender(gameCfg, ctx)
    if gameCfg.PVPIndicatorEnabled ~= true then
        ClearAllCircles()
        return
    end

    for player in pairs(Circles) do
        if player.Parent ~= Players then
            RemoveCircle(player)
        end
    end

    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer then
            UpdatePlayer(ctx, gameCfg, player)
        end
    end
end

function GameModule.OnPlayerRemoving(player)
    RemoveCircle(player)
end

function GameModule.OnTeamWhitelistChanged(gameCfg, ctx)
    GameModule.OnRender(gameCfg, ctx)
end

function GameModule.OnReset(gameCfg)
    gameCfg.PVPIndicatorEnabled = false
    ClearAllCircles()
end

function GameModule.OnUnload()
    ClearAllCircles()
end

return GameModule
