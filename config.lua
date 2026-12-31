local Players = game:GetService("Players")
local Teams = game:GetService("Teams")
local HttpService = game:GetService("HttpService")

local LocalPlayer = Players.LocalPlayer

local Config = {}

Config.FOLDER = "UniversalTools"
Config.FILE = Config.FOLDER .. "/config.json"

Config.Settings = {
    ESPEnabled = false,
    AimAssistEnabled = false,
    AimAssistMode = "Hold",
    AimAssistActive = false,

    VisibleOnly = false,
    ShowFOVCircle = false,
    AimPart = "Head",
    AimKey = Enum.UserInputType.MouseButton2,

    FOVRadius = 200,
    MaxRange = 500,
    SnapFactor = 0.6,

    HitboxEnabled = false,
    HitboxVisuals = false,
    HitboxPart = "HumanoidRootPart",
    HitboxSize = 12,
    HitboxMaxHeadSize = 6,
    HitboxColorMode = "Custom",
    HitboxColor = Color3.fromRGB(110, 225, 255),

    GameConfigs = {},
    TeamWhitelist = {},
}

Config.HasSavedConfig = false
Config.IsLoading = false
Config.PendingSaveThread = nil
Config.TeamByDisplayName = {}
Config.TeamDropdownOptions = {}
Config.DefaultWhitelistedTeams = {}

local function CanUseConfigFiles()
    return type(isfile) == "function"
        and type(readfile) == "function"
        and type(writefile) == "function"
        and type(makefolder) == "function"
end

local function SerializeAimKey(aimKey)
    if typeof(aimKey) == "EnumItem" then
        return {
            EnumType = tostring(aimKey.EnumType),
            Name = aimKey.Name,
        }
    end
    return { EnumType = "UserInputType", Name = "MouseButton2" }
end

local function DeserializeAimKey(data)
    if type(data) ~= "table" or type(data.Name) ~= "string" then
        return Enum.UserInputType.MouseButton2
    end

    if data.EnumType == "UserInputType" then
        local ok, item = pcall(function() return Enum.UserInputType[data.Name] end)
        if ok and item then return item end
    elseif data.EnumType == "KeyCode" then
        local ok, item = pcall(function() return Enum.KeyCode[data.Name] end)
        if ok and item then return item end
    end

    return Enum.UserInputType.MouseButton2
end

function Config.EnsureGameConfig(gameKey)
    local key = tostring(gameKey)
    if type(Config.Settings.GameConfigs) ~= "table" then
        Config.Settings.GameConfigs = {}
    end
    if type(Config.Settings.GameConfigs[key]) ~= "table" then
        Config.Settings.GameConfigs[key] = {}
    end
    return Config.Settings.GameConfigs[key]
end

function Config.BuildPayload()
    local S = Config.Settings
    local whitelistedNames = {}
    for team, allowed in pairs(S.TeamWhitelist) do
        if allowed and typeof(team) == "Instance" and team:IsA("Team") then
            table.insert(whitelistedNames, team.Name)
        end
    end

    local gameConfigsCopy = {}
    if type(S.GameConfigs) == "table" then
        for gameKey, cfg in pairs(S.GameConfigs) do
            if type(cfg) == "table" then
                local entry = {}
                for k, v in pairs(cfg) do
                    if type(v) == "boolean" or type(v) == "number" or type(v) == "string" then
                        entry[k] = v
                    end
                end
                gameConfigsCopy[tostring(gameKey)] = entry
            end
        end
    end

    return {
        ESPEnabled = S.ESPEnabled == true,
        AimAssistEnabled = S.AimAssistEnabled == true,
        AimAssistMode = S.AimAssistMode == "Toggle" and "Toggle" or "Hold",
        VisibleOnly = S.VisibleOnly == true,
        ShowFOVCircle = S.ShowFOVCircle == true,
        AimPart = tostring(S.AimPart or "Head"),
        AimKey = SerializeAimKey(S.AimKey),
        FOVRadius = math.clamp(tonumber(S.FOVRadius) or 200, 50, 500),
        MaxRange = math.clamp(tonumber(S.MaxRange) or 500, 50, 2000),
        SnapFactor = math.clamp(tonumber(S.SnapFactor) or 0.6, 0.1, 1),
        HitboxEnabled = S.HitboxEnabled == true,
        HitboxVisuals = S.HitboxVisuals == true,
        HitboxPart = tostring(S.HitboxPart or "HumanoidRootPart"),
        HitboxSize = math.clamp(tonumber(S.HitboxSize) or 12, 1, 15),
        HitboxColorMode = S.HitboxColorMode == "Team" and "Team" or "Custom",
        HitboxColor = {
            R = math.clamp(math.floor((S.HitboxColor.R * 255) + 0.5), 0, 255),
            G = math.clamp(math.floor((S.HitboxColor.G * 255) + 0.5), 0, 255),
            B = math.clamp(math.floor((S.HitboxColor.B * 255) + 0.5), 0, 255),
        },
        GameConfigs = gameConfigsCopy,
        TeamWhitelistNames = whitelistedNames,
    }
end

function Config.SaveNow()
    if not CanUseConfigFiles() then
        return false
    end

    local okFolder = pcall(function()
        if not isfolder or not isfolder(Config.FOLDER) then
            makefolder(Config.FOLDER)
        end
    end)
    if not okFolder then return false end

    local okEncode, encoded = pcall(function()
        return HttpService:JSONEncode(Config.BuildPayload())
    end)
    if not okEncode or type(encoded) ~= "string" then return false end

    local okWrite = pcall(function()
        writefile(Config.FILE, encoded)
    end)
    return okWrite == true
end

function Config.ScheduleAutoSave(isUnloadedFn)
    if (isUnloadedFn and isUnloadedFn()) or Config.IsLoading or not CanUseConfigFiles() then
        return
    end

    if Config.PendingSaveThread then
        task.cancel(Config.PendingSaveThread)
        Config.PendingSaveThread = nil
    end

    Config.PendingSaveThread = task.delay(0.35, function()
        Config.PendingSaveThread = nil
        if not (isUnloadedFn and isUnloadedFn()) then
            Config.SaveNow()
        end
    end)
end

function Config.CancelPendingSave()
    if Config.PendingSaveThread then
        task.cancel(Config.PendingSaveThread)
        Config.PendingSaveThread = nil
    end
end

function Config.LoadFromDisk(activeGameId)
    if not CanUseConfigFiles() then
        return false
    end

    local okExists, exists = pcall(function() return isfile(Config.FILE) end)
    if not (okExists and exists == true) then
        return false
    end

    local okRead, raw = pcall(function() return readfile(Config.FILE) end)
    if not okRead or type(raw) ~= "string" or raw == "" then
        return false
    end

    local okDecode, data = pcall(function() return HttpService:JSONDecode(raw) end)
    if not okDecode or type(data) ~= "table" then
        return false
    end

    local S = Config.Settings
    Config.IsLoading = true

    S.ESPEnabled = data.ESPEnabled == true
    S.AimAssistEnabled = data.AimAssistEnabled == true
    S.AimAssistMode = data.AimAssistMode == "Toggle" and "Toggle" or "Hold"
    S.VisibleOnly = data.VisibleOnly == true
    S.ShowFOVCircle = data.ShowFOVCircle == true

    local validParts = {
        Head = true,
        HumanoidRootPart = true,
        UpperTorso = true,
        LowerTorso = true,
        Torso = true,
    }
    if validParts[data.AimPart] then S.AimPart = data.AimPart end
    if validParts[data.HitboxPart] then S.HitboxPart = data.HitboxPart end

    S.AimKey = DeserializeAimKey(data.AimKey)
    S.FOVRadius = math.clamp(tonumber(data.FOVRadius) or 200, 50, 500)
    S.MaxRange = math.clamp(tonumber(data.MaxRange) or 500, 50, 2000)
    S.SnapFactor = math.clamp(tonumber(data.SnapFactor) or 0.6, 0.1, 1)

    S.HitboxEnabled = data.HitboxEnabled == true
    S.HitboxVisuals = data.HitboxVisuals == true
    S.HitboxSize = math.clamp(tonumber(data.HitboxSize) or 12, 1, 15)
    S.HitboxColorMode = data.HitboxColorMode == "Team" and "Team" or "Custom"

    if type(data.HitboxColor) == "table" then
        local r = math.clamp(tonumber(data.HitboxColor.R) or 110, 0, 255)
        local g = math.clamp(tonumber(data.HitboxColor.G) or 225, 0, 255)
        local b = math.clamp(tonumber(data.HitboxColor.B) or 255, 0, 255)
        S.HitboxColor = Color3.fromRGB(r, g, b)
    end

    S.GameConfigs = {}
    if type(data.GameConfigs) == "table" then
        for gameKey, cfg in pairs(data.GameConfigs) do
            if type(cfg) == "table" then
                local entry = {}
                for k, v in pairs(cfg) do
                    if type(v) == "boolean" or type(v) == "number" or type(v) == "string" then
                        entry[k] = v
                    end
                end
                S.GameConfigs[tostring(gameKey)] = entry
            end
        end
    end

    if activeGameId and data.PVPIndicatorEnabled ~= nil then
        local activeEntry = Config.EnsureGameConfig(activeGameId)
        if activeEntry.PVPIndicatorEnabled == nil then
            activeEntry.PVPIndicatorEnabled = data.PVPIndicatorEnabled == true
        end
    end

    if type(data.TeamWhitelistNames) == "table" then
        local nameSet = {}
        for _, teamName in ipairs(data.TeamWhitelistNames) do
            if type(teamName) == "string" then
                nameSet[teamName] = true
            end
        end

        S.TeamWhitelist = {}
        for _, team in ipairs(Teams:GetTeams()) do
            if nameSet[team.Name] then
                S.TeamWhitelist[team] = true
            end
        end
    end

    Config.IsLoading = false
    Config.HasSavedConfig = true
    return true
end

local function GetTeamDisplayName(team)
    local color = team.TeamColor.Color
    local red = math.floor(color.R * 255 + 0.5)
    local green = math.floor(color.G * 255 + 0.5)
    local blue = math.floor(color.B * 255 + 0.5)

    local colorSquare = "⬛"
    if red > 200 and green < 100 and blue < 100 then
        colorSquare = "🟥"
    elseif red < 100 and green > 150 and blue < 100 then
        colorSquare = "🟩"
    elseif red < 100 and green < 150 and blue > 180 then
        colorSquare = "🟦"
    elseif red > 180 and green > 150 and blue < 100 then
        colorSquare = "🟨"
    elseif red > 150 and blue > 150 and green < 120 then
        colorSquare = "🟪"
    elseif red > 180 and green > 100 and green < 190 and blue < 100 then
        colorSquare = "🟧"
    elseif red > 180 and green > 180 and blue > 180 then
        colorSquare = "⬜"
    end

    return string.format("%s %s", colorSquare, team.Name)
end

function Config.BuildTeamOptions()
    table.clear(Config.TeamByDisplayName)
    table.clear(Config.TeamDropdownOptions)
    table.clear(Config.DefaultWhitelistedTeams)

    for _, team in ipairs(Teams:GetTeams()) do
        local displayName = GetTeamDisplayName(team)
        while Config.TeamByDisplayName[displayName] do
            displayName = displayName .. " "
        end

        Config.TeamByDisplayName[displayName] = team
        table.insert(Config.TeamDropdownOptions, displayName)

        if Config.HasSavedConfig then
            if Config.Settings.TeamWhitelist[team] then
                table.insert(Config.DefaultWhitelistedTeams, displayName)
            end
        else
            if team ~= LocalPlayer.Team then
                table.insert(Config.DefaultWhitelistedTeams, displayName)
                Config.Settings.TeamWhitelist[team] = true
            end
        end
    end
end

function Config.IsPlayerTeamWhitelisted(player)
    local playerTeam = player and player.Team
    return playerTeam ~= nil and Config.Settings.TeamWhitelist[playerTeam] == true
end

function Config.UpdateTeamWhitelist(selectedDisplayNames)
    Config.Settings.TeamWhitelist = {}
    for _, displayName in ipairs(selectedDisplayNames) do
        local team = Config.TeamByDisplayName[displayName]
        if team then
            Config.Settings.TeamWhitelist[team] = true
        end
    end
end

function Config.ResetDefaults()
    local S = Config.Settings
    Config.IsLoading = true

    S.ESPEnabled = false
    S.AimAssistEnabled = false
    S.AimAssistActive = false
    S.AimAssistMode = "Hold"
    S.VisibleOnly = false
    S.ShowFOVCircle = false
    S.AimPart = "Head"
    S.AimKey = Enum.UserInputType.MouseButton2
    S.FOVRadius = 200
    S.MaxRange = 500
    S.SnapFactor = 0.6
    S.HitboxEnabled = false
    S.HitboxVisuals = false
    S.HitboxPart = "HumanoidRootPart"
    S.HitboxSize = 12
    S.HitboxColorMode = "Custom"
    S.HitboxColor = Color3.fromRGB(110, 225, 255)

    S.TeamWhitelist = {}
    for _, team in ipairs(Teams:GetTeams()) do
        if team ~= LocalPlayer.Team then
            S.TeamWhitelist[team] = true
        end
    end

    Config.IsLoading = false
end

return Config
