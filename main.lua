local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")
local MarketplaceService = game:GetService("MarketplaceService")

local LocalPlayer = Players.LocalPlayer

local BASE_URL = "https://raw.githubusercontent.com/JhonathanMulti/UniversalTools/refs/heads/main/"
local ModuleCache = {}

local function import(relativePath)
    if ModuleCache[relativePath] ~= nil then
        return ModuleCache[relativePath]
    end

    local url = BASE_URL .. relativePath
    local ok, source = pcall(game.HttpGet, game, url)
    assert(ok and type(source) == "string" and source ~= "", "Falha ao baixar módulo: " .. relativePath)

    local loader, err = loadstring(source, "@" .. relativePath)
    assert(loader, "Erro de sintaxe em " .. relativePath .. ": " .. tostring(err))

    local result = loader()
    ModuleCache[relativePath] = result
    return result
end

local function TryImportGameModule(gameId)
    if not gameId or gameId <= 0 then
        return nil
    end

    local relativePath = "games/" .. tostring(gameId) .. ".lua"
    local ok, source = pcall(game.HttpGet, game, BASE_URL .. relativePath)
    -- GitHub retorna "404: Not Found" se o arquivo do jogo não existir
    if not ok or type(source) ~= "string" or source:sub(1, 3) == "404" then
        return nil
    end

    local loader = loadstring(source, "@" .. relativePath)
    if not loader then
        return nil
    end

    local okRun, moduleResult = pcall(loader)
    return okRun and moduleResult or nil
end

local ActiveGameId, ActiveGameModule = nil, nil
local placeModule = TryImportGameModule(CurrentPlaceId)
if placeModule then
    ActiveGameId = CurrentPlaceId
    ActiveGameModule = placeModule
else
    local universeModule = TryImportGameModule(CurrentUniverseId)
    if universeModule then
        ActiveGameId = CurrentUniverseId
        ActiveGameModule = universeModule
    end
end

local Modal = loadstring(game:HttpGet(
    "https://github.com/lxte/Modal/releases/latest/download/main.lua"
))()

local Config = import("config.lua")
local ESP = import("modules/esp.lua")
local AimAssist = import("modules/aimassist.lua")
local Hitbox = import("modules/hitbox.lua")

-- Detecta e carrega automaticamente games/<PlaceId>.lua ou games/<GameId>.lua
local CurrentPlaceId, CurrentUniverseId = 0, 0
pcall(function() CurrentPlaceId = tonumber(game.PlaceId) or 0 end)
pcall(function() CurrentUniverseId = tonumber(game.GameId) or 0 end)

local ActiveGameId, ActiveGameModule = nil, nil
if CurrentPlaceId > 0 and FileExists("games/" .. tostring(CurrentPlaceId) .. ".lua") then
    ActiveGameId = CurrentPlaceId
    ActiveGameModule = import("games/" .. tostring(CurrentPlaceId) .. ".lua")
elseif CurrentUniverseId > 0 and FileExists("games/" .. tostring(CurrentUniverseId) .. ".lua") then
    ActiveGameId = CurrentUniverseId
    ActiveGameModule = import("games/" .. tostring(CurrentUniverseId) .. ".lua")
end

Config.LoadFromDisk(ActiveGameId)
Config.BuildTeamOptions()

local ActiveGameCfg = nil
if ActiveGameModule and ActiveGameId then
    ActiveGameCfg = Config.EnsureGameConfig(ActiveGameId)
    if ActiveGameModule.OnInit then
        ActiveGameModule.OnInit(ActiveGameCfg)
    end
end

local State = { IsUnloaded = false }
local ScriptConnections = {}
local Window = nil

local Ctx = {
    State = State,
    Settings = Config.Settings,
    IsPlayerTeamWhitelisted = Config.IsPlayerTeamWhitelisted,
    WorldToScreen = function(position)
        local cam = Workspace.CurrentCamera
        if not cam then return Vector2.zero, false end
        local screenPos, isOnScreen = cam:WorldToViewportPoint(position)
        return Vector2.new(screenPos.X, screenPos.Y), isOnScreen
    end,
    ScheduleAutoSave = function()
        Config.ScheduleAutoSave(function() return State.IsUnloaded end)
    end,
    SafeNotify = function(opts)
        if State.IsUnloaded or not Window then return end
        pcall(function() Window:Notify(opts) end)
    end,
}

ESP.Init(Ctx)
AimAssist.Init(Ctx)
Hitbox.Init(Ctx)

local function FetchGameName(id)
    local numericId = tonumber(id)
    if not numericId or numericId <= 0 then return nil end

    local okAsync, infoAsync = pcall(function()
        return MarketplaceService:GetProductInfoAsync(numericId, Enum.InfoType.Asset)
    end)
    if okAsync and type(infoAsync) == "table" and type(infoAsync.Name) == "string" and infoAsync.Name ~= "" then
        return infoAsync.Name
    end

    local okLegacy, infoLegacy = pcall(function()
        return MarketplaceService:GetProductInfo(numericId)
    end)
    if okLegacy and type(infoLegacy) == "table" and type(infoLegacy.Name) == "string" and infoLegacy.Name ~= "" then
        return infoLegacy.Name
    end

    return nil
end

local function ResolveGameTabTitle(gameId, gameModule)
    if gameModule and type(gameModule.TabName) == "string" and gameModule.TabName ~= "" then
        return gameModule.TabName
    end
    return FetchGameName(gameId) or ("Jogo " .. tostring(gameId))
end

local function UnloadScript()
    if State.IsUnloaded then return end

    Config.CancelPendingSave()
    Config.SaveNow()

    State.IsUnloaded = true
    Config.Settings.ESPEnabled = false
    Config.Settings.AimAssistEnabled = false
    Config.Settings.AimAssistActive = false
    Config.Settings.ShowFOVCircle = false
    Config.Settings.HitboxEnabled = false
    Config.Settings.HitboxVisuals = false

    if ActiveGameModule and ActiveGameModule.OnUnload then
        ActiveGameModule.OnUnload()
    end

    for _, conn in ipairs(ScriptConnections) do
        if conn and conn.Connected then
            conn:Disconnect()
        end
    end
    table.clear(ScriptConnections)

    Hitbox.Unload()
    ESP.ClearAll()
    AimAssist.ClearAll()

    if Window then
        pcall(function() Window:Destroy() end)
        Window = nil
    end
end

-- ================= UI MODAL =================

Window = Modal:CreateWindow({
    Title = "Universal Tools",
    SubTitle = "",
    Size = UDim2.fromOffset(450, 600),
    MinimumSize = Vector2.new(250, 200),
    Transparency = 0,
})

local MainTab = Window:AddTab("Main")
AimAssist.BuildMainUI(MainTab)

MainTab:New("MultiDropdown")({
    Title = "Team Whitelist",
    Description = "Selecione os times para ESP, AimAssist, Hitbox e módulos do jogo.",
    Options = Config.TeamDropdownOptions,
    Default = Config.DefaultWhitelistedTeams,
    Callback = function(selectedTeams)
        Config.UpdateTeamWhitelist(selectedTeams)
        Hitbox.UpdateAll()
        if ActiveGameModule and ActiveGameModule.OnTeamWhitelistChanged then
            ActiveGameModule.OnTeamWhitelistChanged(ActiveGameCfg, Ctx)
        end
        Ctx.ScheduleAutoSave()
    end,
})

local VisualsTab = Window:AddTab("Visuals")
ESP.BuildUI(VisualsTab)
AimAssist.BuildVisualsUI(VisualsTab)

local HitboxTab = Window:AddTab("Hitbox")
Hitbox.BuildUI(HitboxTab)

if ActiveGameModule and ActiveGameCfg then
    local GameTab = Window:AddTab(ResolveGameTabTitle(ActiveGameId, ActiveGameModule))
    if ActiveGameModule.BuildUI then
        ActiveGameModule.BuildUI(GameTab, ActiveGameCfg, Ctx)
    end
end

local OutrosTab = Window:AddTab("Outros")
OutrosTab:New("Title")({ Title = "Controle da Interface" })

OutrosTab:New("Button")({
    Title = "Salvar Config Agora",
    Description = "Salva em " .. Config.FILE,
    Callback = function()
        local ok = Config.SaveNow()
        Ctx.SafeNotify({
            Title = "Config",
            Description = ok and "Configuração salva com sucesso." or "Executor sem suporte a arquivos.",
            Duration = 2.5,
            Type = ok and "Success" or "Info",
        })
    end,
})

OutrosTab:New("Button")({
    Title = "Resetar Config Padrão",
    Description = "Restaura valores padrão e salva",
    Callback = function()
        Config.ResetDefaults()
        Hitbox.ResetRgb()

        if ActiveGameModule and ActiveGameId then
            Config.Settings.GameConfigs[tostring(ActiveGameId)] = {}
            ActiveGameCfg = Config.EnsureGameConfig(ActiveGameId)
            if ActiveGameModule.OnInit then ActiveGameModule.OnInit(ActiveGameCfg) end
            if ActiveGameModule.OnReset then ActiveGameModule.OnReset(ActiveGameCfg) end
        end

        Hitbox.ClearAll()
        ESP.ClearAll()
        AimAssist.ClearAll()
        Config.SaveNow()

        Ctx.SafeNotify({
            Title = "Config",
            Description = "Padrões restaurados (reabra o script para sincronizar a UI).",
            Duration = 3.5,
            Type = "Info",
        })
    end,
})

OutrosTab:New("Button")({
    Title = "Exit",
    Description = "Fecha a janela e restaura ESP, FOV, Hitbox e conexões",
    Callback = UnloadScript,
})

Window:SetTab("Main")
Window:SetTheme("Dark")

-- ================= CONEXÕES =================

table.insert(ScriptConnections, Players.PlayerRemoving:Connect(function(player)
    ESP.RemovePlayer(player)
    Hitbox.RestorePlayer(player)
    if ActiveGameModule and ActiveGameModule.OnPlayerRemoving then
        ActiveGameModule.OnPlayerRemoving(player)
    end
end))

table.insert(ScriptConnections, RunService.RenderStepped:Connect(function()
    if State.IsUnloaded then return end

    ESP.UpdateAll()
    AimAssist.Update()
    Hitbox.UpdateAll()

    if ActiveGameModule and ActiveGameModule.OnRender then
        ActiveGameModule.OnRender(ActiveGameCfg, Ctx)
    end
end))

table.insert(ScriptConnections, UserInputService.InputBegan:Connect(function(input, gameProcessed)
    if State.IsUnloaded then return end
    AimAssist.OnInputBegan(input, gameProcessed)
end))

-- ================= BOTÕES DA TOPBAR (- = PÍLULA | X = UNLOAD) =================

local function HookModalTopbarButtons()
    local roots = {}
    local okCore, coreGui = pcall(function() return game:GetService("CoreGui") end)
    if okCore and coreGui then table.insert(roots, coreGui) end
    if type(gethui) == "function" then
        local okHui, hui = pcall(gethui)
        if okHui and hui then table.insert(roots, hui) end
    end
    local playerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
    if playerGui then table.insert(roots, playerGui) end

    local minimizeBtn, closeBtn
    for _, root in ipairs(roots) do
        for _, desc in ipairs(root:GetDescendants()) do
            if desc:IsA("TextButton") then
                local topbar = desc.Parent and desc.Parent.Parent
                if topbar and topbar.Name == "Topbar" then
                    if desc.Name == "Minimize" then
                        minimizeBtn = desc
                    elseif desc.Name == "Close" then
                        closeBtn = desc
                    end
                end
            end
        end
    end

    if not (minimizeBtn and closeBtn) then return end

    -- Salva a função original do Close (pílula) antes de desativar
    local nativePillFunctions = {}
    if type(getconnections) == "function" then
        local okClose, closeConns = pcall(getconnections, closeBtn.MouseButton1Click)
        if okClose and type(closeConns) == "table" then
            for _, conn in ipairs(closeConns) do
                if conn.Function then
                    table.insert(nativePillFunctions, conn.Function)
                end
                pcall(function() conn:Disable() end)
            end
        end

        local okMin, minConns = pcall(getconnections, minimizeBtn.MouseButton1Click)
        if okMin and type(minConns) == "table" then
            for _, conn in ipairs(minConns) do
                pcall(function() conn:Disable() end)
            end
        end
    end

    table.insert(ScriptConnections, minimizeBtn.MouseButton1Click:Connect(function()
        if State.IsUnloaded then return end
        for _, fn in ipairs(nativePillFunctions) do
            pcall(fn)
        end
    end))

    table.insert(ScriptConnections, closeBtn.MouseButton1Click:Connect(UnloadScript))
end

HookModalTopbarButtons()

Ctx.SafeNotify({
    Title = "Universal Tools",
    Description = Config.HasSavedConfig and "Config carregada automaticamente." or "X faz unload | - recolhe na pílula",
    Duration = 4,
    Type = "Info",
})
