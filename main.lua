local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")
local MarketplaceService = game:GetService("MarketplaceService")

local LocalPlayer = Players.LocalPlayer

local BASE_URL = "https://raw.githubusercontent.com/JhonathanMulti/UniversalTools/main/"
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

Config.LoadFromDisk(ActiveGameId)
Config.BuildTeamOptions()
