--[[
    =========================================================================
    UNIVERSAL TOOLS — ÍNDICE DE NAVEGAÇÃO (use Ctrl+F com o código [XX])
    =========================================================================
    [01] SERVIÇOS, MODAL E SETTINGS
    [02] VARIÁVEIS DE ESTADO GLOBAL
    [03] MÓDULOS POR JOGO (GameModules)  <-- Adicione novos jogos aqui
    [04] SAVE / LOAD AUTOMÁTICO (JSON)
    [05] TEAM WHITELIST
    [06] HITBOX EXPANDER
    [07] ESP & PVP INDICATOR
    [08] FOV CIRCLE & AIMASSIST
    [09] INTERFACE (MODAL UI)
         [09.1] Aba: Main
         [09.2] Aba: Visuals
         [09.3] Aba: Hitbox
         [09.4] Aba: Jogo Atual (Dinâmica)
         [09.5] Aba: Outros
    [10] LOOPS E EVENTOS (RenderStepped / InputBegan)
    [11] UNLOAD E BOTÕES DA TOPBAR (- = Pílula | X = Unload)
    =========================================================================
]]

-- =========================================================================
-- [01] SERVIÇOS, MODAL E SETTINGS
-- =========================================================================

local UniversalToolsVersion = "0.9.1"

local EncodingService = game:GetService("EncodingService")
local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")
local Teams = game:GetService("Teams")
local HttpService = game:GetService("HttpService")
local MarketplaceService = game:GetService("MarketplaceService")

local LocalPlayer = Players.LocalPlayer
local Camera = Workspace.CurrentCamera

local Modal = loadstring(game:HttpGet(
    "https://github.com/lxte/Modal/releases/latest/download/main.lua"
))()

local CONFIG_FOLDER = "UniversalTools"
local CONFIG_FILE = CONFIG_FOLDER .. "/config.json"

local Settings = {
    -- Visuals / AimAssist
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

    -- Hitbox
    HitboxEnabled = false,
    HitboxVisuals = false,
    HitboxPart = "HumanoidRootPart",
    HitboxSize = 12,
    HitboxMaxHeadSize = 6,      -- Limite seguro quando HitboxPart == "Head"
    HitboxColorMode = "Custom", -- "Custom" (cor específica) ou "Team" (cor do time)
    HitboxColor = Color3.fromRGB(110, 225, 255),

    -- Configurações específicas por jogo: [tostring(id)] = { ... }
    GameConfigs = {},

    -- Whitelist de times: [Team] = true
    TeamWhitelist = {},
}

-- =========================================================================
-- [02] VARIÁVEIS DE ESTADO GLOBAL
-- =========================================================================

local ESPDrawings = {}
local PVPIndicatorCircles = {}
local FOVCircle = nil
local LastAimNotification = 0
local LockedAimTarget = nil
local Window
local ScriptConnections = {}
local IsUnloaded = false
local IsLoadingConfig = false
local PendingSaveThread = nil
local GameNameCache = {}

local HitboxVisualFolder = Instance.new("Folder")
HitboxVisualFolder.Name = "UniversalHitboxVisuals"
HitboxVisualFolder.Parent = Workspace

local HitboxRecords = {} -- [Player] = { root, size, alpha, color, material, collide, box, visualSize, visualColor }
local HitboxBlue = BrickColor.new("Really blue").Color

-- Declarações antecipadas (funções usadas entre seções)
local UnloadScript
local UpdateAllHitboxes
local UpdateAllPVPIndicators
local RemovePlayerPVPIndicator
local ClearAllPVPIndicators
local ScheduleAutoSave

local function SafeNotify(opts)
    if IsUnloaded or not Window then
        return
    end
    pcall(function()
        Window:Notify(opts)
    end)
end

-- =========================================================================
-- [03] MÓDULOS POR JOGO (GameModules)
-- =========================================================================

local function WorldToScreen(position)
    local screenPosition, isOnScreen = Camera:WorldToViewportPoint(position)
    return Vector2.new(screenPosition.X, screenPosition.Y), isOnScreen
end

local function GetCurrentGameKey()
    local placeId = 0
    local gameId = 0

    pcall(function() placeId = tonumber(game.PlaceId) or 0 end)
    pcall(function() gameId = tonumber(game.GameId) or 0 end)

    if placeId > 0 then
        return tostring(placeId), placeId, gameId
    end
    return tostring(gameId), placeId, gameId
end

local _CurrentGameKey, CurrentPlaceId, CurrentUniverseId = GetCurrentGameKey()

local function FetchGameName(id)
    local numericId = tonumber(id)
    if not numericId or numericId <= 0 then
        return nil
    end

    if GameNameCache[numericId] then
        return GameNameCache[numericId]
    end

    local fetchedName = nil
    local okAsync, infoAsync = pcall(function()
        return MarketplaceService:GetProductInfoAsync(numericId, Enum.InfoType.Asset)
    end)
    if okAsync and type(infoAsync) == "table" and type(infoAsync.Name) == "string" and infoAsync.Name ~= "" then
        fetchedName = infoAsync.Name
    else
        local okLegacy, infoLegacy = pcall(function()
            return MarketplaceService:GetProductInfo(numericId)
        end)
        if okLegacy and type(infoLegacy) == "table" and type(infoLegacy.Name) == "string" and infoLegacy.Name ~= "" then
            fetchedName = infoLegacy.Name
        end
    end

    if fetchedName then
        GameNameCache[numericId] = fetchedName
    end
    return fetchedName
end

local function EnsureGameConfig(gameKey)
    if type(Settings.GameConfigs) ~= "table" then
        Settings.GameConfigs = {}
    end
    if type(Settings.GameConfigs[gameKey]) ~= "table" then
        Settings.GameConfigs[gameKey] = {}
    end
    return Settings.GameConfigs[gameKey]
end

-- Helper usado pelo jogo 73283852203739
local function HasPlayerPVPEnabled(player)
    if not player or player.Parent ~= Players then
        return false
    end

    local ok, pvpEnabled, forcePvpEnabled, safezone = pcall(function()
        return player:GetAttribute("PVPAtivado"),
            player:GetAttribute("Force_PVPAtivado"),
            player:GetAttribute("Safezone")
    end)
    if not ok then
        return false
    end

    if type(safezone) == "string" and safezone ~= "" then
        return false
    end

    return pvpEnabled == true or forcePvpEnabled == true
end

local GameGuns = {
    "Nenhuma",

    "AK-47",
    "FAMAS",
    "G36C",
    "HK416",
    "M16",
    "M4A1",
    "MP40",
    "MP5",
    "P90",
    "Remington 870",
    "SKS",
    "Saiga-12",

    "BERETTA",
    "DEAGLE",
    "G19",
    "Revolver",
    "Sawed-Off"
}

local function AntiAfkFunction()
    -- game:GetService("ReplicatedStorage").Remotes.Events.AFK.Estado:FireServer(false)
    local remote = game:GetService("ReplicatedStorage")
        :WaitForChild("Remotes")
        :WaitForChild("Events")
        :WaitForChild("AFK")
        :WaitForChild("Estado")
        
    if remote:IsA("RemoteEvent") then
        remote:FireServer(false)
    end
end

local backpackConn: RBXScriptConnection? = nil
local respawnConn: RBXScriptConnection? = nil

local function CheckIfIsGun(Instance)
    if not Instance:IsA("Tool") then
        --print("Não tool")
        return false
    end 
    local Gun: Tool = Instance
    local Points = 0
    local Attributes = { "Ammo", "FireMode", "FireRate", "Spread", "RecoilX", "RecoilY" }
    for _, Name in pairs(Attributes) do
        --print("Verificando ", Name)
        if Gun:GetAttribute(Name) ~= nil then
            Points += 1
        end
    end

    if Points >= #Attributes-2 then
        return true
    else
        return false
    end
end
local function AttachToBackpack(gameCfg)
    if backpackConn then
        backpackConn:Disconnect()
        backpackConn = nil
    end

    local backpack = LocalPlayer:WaitForChild("Backpack", 10)
    if not backpack or IsUnloaded or not gameCfg.GunModifierEnabled then
        return
    end

    backpackConn = backpack.ChildAdded:Connect(function(item)
        if IsUnloaded or not gameCfg.GunModifierEnabled then
            return
        end
        print(item)
        if item.Name == gameCfg.SelectedGun then
            print(CheckIfIsGun(item))
            if CheckIfIsGun(item) then
                item:SetAttribute("Ammo",       gameCfg.GunAmmoConfig)
                item:SetAttribute("MaxAmmo",    gameCfg.GunAmmoConfig)
                item:SetAttribute("FireMode",   gameCfg.GunFireModeConfig)
                item:SetAttribute("FireRate",   gameCfg.GunFireRateConfig)
                item:SetAttribute("Spread",     gameCfg.GunSpreadConfig)
                item:SetAttribute("RecoilX",    gameCfg.GunRecoilXConfig)
                item:SetAttribute("RecoilY",    gameCfg.GunRecoilYConfig)
            end
        end
    end)
end
local function StopBackpackListener()
    if backpackConn then
        backpackConn:Disconnect()
        backpackConn = nil
    end
    if respawnConn then
        respawnConn:Disconnect()
        respawnConn = nil
    end
end
local function StartBackpackListener(gameCfg)
    StopBackpackListener()

    task.spawn(AttachToBackpack, gameCfg)

    respawnConn = LocalPlayer.CharacterAdded:Connect(function()
        if not IsUnloaded and gameCfg.WatchBackpack then
            task.spawn(AttachToBackpack, gameCfg)
        end
    end)
end

local function UpdateGunNow(gameCfg)
    local item = LocalPlayer:WaitForChild("Backpack", 10)
    if not item then return end
    if item:FindFirstChild(gameCfg.SelectedGun) then
        if CheckIfIsGun(item) then
            item:SetAttribute("Ammo",       gameCfg.GunAmmoConfig)
            item:SetAttribute("MaxAmmo",    gameCfg.GunAmmoConfig)
            item:SetAttribute("FireMode",   gameCfg.GunFireModeConfig)
            item:SetAttribute("FireRate",   gameCfg.GunFireRateConfig)
            item:SetAttribute("Spread",     gameCfg.GunSpreadConfig)
            item:SetAttribute("RecoilX",    gameCfg.GunRecoilXConfig)
            item:SetAttribute("RecoilY",    gameCfg.GunRecoilYConfig)
        end
    end
end

-- >>> ADICIONE NOVOS JOGOS DENTRO DESTA TABELA <<<

-- ================= SINUCA HINT (SOLVER LOCAL + CLIQUE) =================
local SINUCA_DISTANCIA_MAXIMA = 18
local SINUCA_INTERVALO_CHECK = 0 -- 0 = acompanha a câmera suavemente todo frame

local SinucaMesaAtual: Model? = nil
local SinucaBolaAlvo = "Ball5"
local SinucaLastCheck = 0
local SinucaClickConn: RBXScriptConnection? = nil

local SinucaHintSolver = {}
local SinucaDrawings = {
    CueLine = nil,      -- Bola Branca -> Bola Fantasma
    TargetLine = nil,   -- Bola Alvo -> Caçapa (ou Bola Alvo -> Tabela)
    BankLine = nil,     -- Tabela -> Caçapa (usado só em jogada de tabela)
    GhostCircle = nil,  -- Onde a bola branca precisa bater
    TargetCircle = nil, -- Destaque na bola alvo
    StatusText = nil,   -- Texto: "Direta", "Tabela" ou "Impossível"
}

local VirtualInputManager = game:GetService("VirtualInputManager")

local LastAimScreenPos: Vector2? = nil

local function AlignMouseToGhostBall(gameCfg)
    if not gameCfg.SinucaAutoAlignEnabled then
        return
    end
    if not LastAimScreenPos then
        return
    end
    if not UserInputService:IsKeyDown(Enum.KeyCode.LeftAlt) then
        return
    end

    local mousePos = UserInputService:GetMouseLocation()
    local smooth = math.clamp(tonumber(gameCfg.SinucaAlignSmooth) or 0.45, 0.05, 1)
    local nextPos = mousePos:Lerp(LastAimScreenPos, smooth)

    -- Método 1: VirtualInputManager (coordenadas exatas da viewport do Roblox)
    local ok = pcall(function()
        VirtualInputManager:SendMouseMoveEvent(nextPos.X, nextPos.Y, game)
    end)

    -- Método 2 (fallback): mousemoveabs se o executor bloquear VIM
    if not ok and type(mousemoveabs) == "function" then
        pcall(mousemoveabs, math.floor(nextPos.X + 0.5), math.floor(nextPos.Y + 0.5))
    end
end

local function EnsureSinucaDrawings()
    if not SinucaDrawings.CueLine then
        local line = Drawing.new("Line")
        line.Thickness = 2
        line.Color = Color3.fromRGB(255, 255, 255)
        line.Transparency = 0.9
        SinucaDrawings.CueLine = line
    end

    if not SinucaDrawings.TargetLine then
        local line = Drawing.new("Line")
        line.Thickness = 2
        line.Color = Color3.fromRGB(0, 255, 120)
        line.Transparency = 0.9
        SinucaDrawings.TargetLine = line
    end

    if not SinucaDrawings.BankLine then
        local line = Drawing.new("Line")
        line.Thickness = 2
        line.Color = Color3.fromRGB(255, 165, 0)
        line.Transparency = 0.9
        SinucaDrawings.BankLine = line
    end

    if not SinucaDrawings.GhostCircle then
        local circle = Drawing.new("Circle")
        circle.NumSides = 24
        circle.Thickness = 2
        circle.Filled = false
        circle.Color = Color3.fromRGB(255, 200, 0)
        circle.Transparency = 0.9
        SinucaDrawings.GhostCircle = circle
    end

    if not SinucaDrawings.TargetCircle then
        local circle = Drawing.new("Circle")
        circle.NumSides = 24
        circle.Thickness = 2.5
        circle.Filled = false
        circle.Color = Color3.fromRGB(0, 220, 255)
        circle.Transparency = 1
        SinucaDrawings.TargetCircle = circle
    end

    if not SinucaDrawings.StatusText then
        local text = Drawing.new("Text")
        text.Size = 15
        text.Center = true
        text.Outline = true
        text.Font = 2
        text.Transparency = 1
        SinucaDrawings.StatusText = text
    end
end

local function HideShotLinesOnly()
    if SinucaDrawings.CueLine then SinucaDrawings.CueLine.Visible = false end
    if SinucaDrawings.TargetLine then SinucaDrawings.TargetLine.Visible = false end
    if SinucaDrawings.BankLine then SinucaDrawings.BankLine.Visible = false end
    if SinucaDrawings.GhostCircle then SinucaDrawings.GhostCircle.Visible = false end
end

function SinucaHintSolver.ClearVisuals()
    for key, drawing in pairs(SinucaDrawings) do
        if drawing then
            pcall(function()
                drawing:Remove()
            end)
            SinucaDrawings[key] = nil
        end
    end
end

local function DistPointToSegmentXZ(p: Vector3, a: Vector3, b: Vector3): number
    local ax, az = a.X, a.Z
    local bx, bz = b.X, b.Z
    local px, pz = p.X, p.Z

    local abx, abz = bx - ax, bz - az
    local abLenSq = abx * abx + abz * abz
    if abLenSq < 1e-6 then
        return math.sqrt((px - ax) ^ 2 + (pz - az) ^ 2)
    end

    local t = math.clamp(((px - ax) * abx + (pz - az) * abz) / abLenSq, 0, 1)
    local cx, cz = ax + abx * t, az + abz * t
    return math.sqrt((px - cx) ^ 2 + (pz - cz) ^ 2)
end

local function IsPathBlocked(
    startPos: Vector3,
    endPos: Vector3,
    ballsList: { BasePart },
    ignoreA: BasePart,
    ignoreB: BasePart?,
    minClearance: number
): boolean
    for _, ball in ipairs(ballsList) do
        if ball ~= ignoreA and ball ~= ignoreB then
            if DistPointToSegmentXZ(ball.Position, startPos, endPos) < minClearance then
                return true
            end
        end
    end
    return false
end

local function GetPlayableHalfBounds(mesa: Model, felt: BasePart, ballRadius: number): (number, number)
    local feltCF = felt.CFrame
    local innerHalfX = felt.Size.X * 0.5
    local innerHalfZ = felt.Size.Z * 0.5

    local corners = {
        Vector3.new(1, 0, 1), Vector3.new(1, 0, -1),
        Vector3.new(-1, 0, 1), Vector3.new(-1, 0, -1),
    }

    for _, desc in ipairs(mesa:GetDescendants()) do
        if desc:IsA("BasePart") and desc.Name == "Cushion" then
            local half = desc.Size * 0.5
            local minX, maxX = math.huge, -math.huge
            local minZ, maxZ = math.huge, -math.huge

            for _, c in ipairs(corners) do
                local worldCorner = desc.CFrame:PointToWorldSpace(Vector3.new(c.X * half.X, 0, c.Z * half.Z))
                local localCorner = feltCF:PointToObjectSpace(worldCorner)
                minX = math.min(minX, localCorner.X)
                maxX = math.max(maxX, localCorner.X)
                minZ = math.min(minZ, localCorner.Z)
                maxZ = math.max(maxZ, localCorner.Z)
            end

            local sizeX = maxX - minX
            local sizeZ = maxZ - minZ

            -- Tabela fina no eixo X = parede esquerda/direita | fina no eixo Z = parede cima/baixo
            if sizeX < sizeZ then
                local innerFace = math.min(math.abs(minX), math.abs(maxX))
                if innerFace > 0.5 then
                    innerHalfX = math.min(innerHalfX, innerFace)
                end
            else
                local innerFace = math.min(math.abs(minZ), math.abs(maxZ))
                if innerFace > 0.5 then
                    innerHalfZ = math.min(innerHalfZ, innerFace)
                end
            end
        end
    end

    return innerHalfX - ballRadius, innerHalfZ - ballRadius
end


local function FindBestBankShot(
    mesa: Model,
    felt: BasePart,
    cueBall: BasePart,
    targetBall: BasePart,
    ballsList: { BasePart },
    pockets: { BasePart },
    ballRadius: number
)
    local rCue = math.max(cueBall.Size.X, cueBall.Size.Z) * 0.5
    local rTarget = math.max(targetBall.Size.X, targetBall.Size.Z) * 0.5
    local diameter = rCue + rTarget

    local cuePos = cueBall.Position
    local targetPos = targetBall.Position
    local tableY = targetPos.Y

    local feltCF = felt.CFrame
    local feltCenter = felt.Position
    local halfX, halfZ = GetPlayableHalfBounds(mesa, felt, ballRadius)
    if halfX <= 0 or halfZ <= 0 then
        return nil
    end

    local tableLength = math.max(felt.Size.X, felt.Size.Z)
    local targetLocal = feltCF:PointToObjectSpace(targetPos)

    -- 4 paredes no espaço local do Felt
    local walls = {
        { axis = "X", coord = halfX },
        { axis = "X", coord = -halfX },
        { axis = "Z", coord = halfZ },
        { axis = "Z", coord = -halfZ },
    }

    local bestBank = nil
    local bestScore = -math.huge

    for _, pocket in ipairs(pockets) do
        -- Recua o alvo da caçapa ligeiramente para dentro do feltro
        local rawPocketPos = Vector3.new(pocket.Position.X, tableY, pocket.Position.Z)
        local toCenter = Vector3.new(feltCenter.X - rawPocketPos.X, 0, feltCenter.Z - rawPocketPos.Z)
        local pocketPos = if toCenter.Magnitude > 0.1
            then rawPocketPos + toCenter.Unit * 0.25
            else rawPocketPos

        local pocketLocal = feltCF:PointToObjectSpace(pocketPos)

        for _, wall in ipairs(walls) do
            -- Espelha a caçapa através da parede atual
            local mirroredLocal: Vector3
            if wall.axis == "X" then
                mirroredLocal = Vector3.new(2 * wall.coord - pocketLocal.X, pocketLocal.Y, pocketLocal.Z)
            else
                mirroredLocal = Vector3.new(pocketLocal.X, pocketLocal.Y, 2 * wall.coord - pocketLocal.Z)
            end

            -- Interseção do segmento (targetLocal -> mirroredLocal) com a parede
            local t: number
            if wall.axis == "X" then
                local denom = mirroredLocal.X - targetLocal.X
                if math.abs(denom) < 1e-4 then continue end
                t = (wall.coord - targetLocal.X) / denom
            else
                local denom = mirroredLocal.Z - targetLocal.Z
                if math.abs(denom) < 1e-4 then continue end
                t = (wall.coord - targetLocal.Z) / denom
            end

            if t <= 0.02 or t >= 0.98 then
                continue
            end

            local bounceLocal = targetLocal:Lerp(mirroredLocal, t)

            -- Garante que o ponto de batida está dentro dos limites do feltro
            if math.abs(bounceLocal.X) > halfX + 0.05 or math.abs(bounceLocal.Z) > halfZ + 0.05 then
                continue
            end

            local bounceWorld = feltCF:PointToWorldSpace(bounceLocal)
            local bouncePos = Vector3.new(bounceWorld.X, tableY, bounceWorld.Z)

            local targetToBounce = Vector3.new(bouncePos.X - targetPos.X, 0, bouncePos.Z - targetPos.Z)
            local distTargetToBounce = targetToBounce.Magnitude
            if distTargetToBounce < 0.2 then continue end
            local dirTargetToBounce = targetToBounce.Unit

            local ghostPos = targetPos - dirTargetToBounce * diameter
            local cueToGhost = Vector3.new(ghostPos.X - cuePos.X, 0, ghostPos.Z - cuePos.Z)
            local distCueToGhost = cueToGhost.Magnitude
            if distCueToGhost < 0.05 then continue end
            local dirCueToGhost = cueToGhost.Unit

            -- 1. Corte mínimo mais rígido para garantir transferência de força (0.55 ≈ máx 56°)
            local alignment = dirCueToGhost:Dot(dirTargetToBounce)
            if alignment < 0.55 then
                continue
            end

            -- 2. Limita a distância total da bola alvo (perda de força no feltro + tabela)
            local distBounceToPocket = Vector3.new(pocketPos.X - bouncePos.X, 0, pocketPos.Z - bouncePos.Z).Magnitude
            local totalTargetDist = distTargetToBounce + distBounceToPocket
            local maxReach = tableLength * 1.15 * alignment
            if totalTargetDist > maxReach then
                continue
            end

            -- 3. Verifica obstrução nos 3 trechos
            local blockedCue = IsPathBlocked(cuePos, ghostPos, ballsList, cueBall, targetBall, diameter * 0.95)
            local blockedToWall = IsPathBlocked(targetPos, bouncePos, ballsList, targetBall, cueBall, diameter * 0.95)
            local blockedToPocket = IsPathBlocked(bouncePos, pocketPos, ballsList, targetBall, cueBall, diameter * 0.95)
            if blockedCue or blockedToWall or blockedToPocket then
                continue
            end

            -- 4. Evita "beijo" (bola branca interferindo no retorno da tabela)
            if DistPointToSegmentXZ(ghostPos, bouncePos, pocketPos) < diameter * 1.15 then
                continue
            end

            local score = (alignment * 100) - (distCueToGhost + totalTargetDist * 1.35) * 1.5
            if score > bestScore then
                bestScore = score
                bestBank = {
                    isBank = true,
                    cuePos = cuePos,
                    ghostPos = ghostPos,
                    targetPos = targetPos,
                    bouncePos = bouncePos,
                    pocketPos = pocketPos,
                }
            end
        end
    end

    return bestBank
end

function SinucaHintSolver.ShowHint(mesa: Model, targetBallName: string, allowBankShots: boolean?)
    local ballsFolder = mesa:FindFirstChild("Balls")
    if not ballsFolder then
        SinucaHintSolver.ClearVisuals()
        LastAimScreenPos = nil
        return
    end

    local cueBall = ballsFolder:FindFirstChild("Ball0")
    local targetBall = ballsFolder:FindFirstChild(targetBallName)
    if not (cueBall and cueBall:IsA("BasePart") and targetBall and targetBall:IsA("BasePart")) then
        SinucaHintSolver.ClearVisuals()
        LastAimScreenPos = nil
        return
    end

    EnsureSinucaDrawings()

    local targetScreenBase, targetOnBase = WorldToScreen(targetBall.Position)
    if targetOnBase then
        SinucaDrawings.TargetCircle.Position = targetScreenBase
        SinucaDrawings.TargetCircle.Radius = 12
        SinucaDrawings.TargetCircle.Visible = true
    else
        SinucaDrawings.TargetCircle.Visible = false
        SinucaDrawings.StatusText.Visible = false
    end

    local ballsList: { BasePart } = {}
    for _, child in ipairs(ballsFolder:GetChildren()) do
        if child:IsA("BasePart") then
            table.insert(ballsList, child)
        end
    end

    local pockets: { BasePart } = {}
    for _, desc in ipairs(mesa:GetDescendants()) do
        if desc:IsA("BasePart") and desc.Name == "Pocket" then
            table.insert(pockets, desc)
        end
    end

    if #pockets == 0 then
        HideShotLinesOnly()
        LastAimScreenPos = nil
        return
    end

    local rCue = math.max(cueBall.Size.X, cueBall.Size.Z) * 0.5
    local rTarget = math.max(targetBall.Size.X, targetBall.Size.Z) * 0.5
    local contactDist = rCue + rTarget

    local cuePos = cueBall.Position
    local targetPos = targetBall.Position
    local tableY = targetPos.Y

    local felt = mesa:FindFirstChild("Felt")
    local feltCenter = if felt and felt:IsA("BasePart") then felt.Position else targetPos

    -- 1. Tenta jogada direta primeiro
    local bestShot: any = nil
    local bestScore = -math.huge

    for _, pocket in ipairs(pockets) do
        local rawPocketPos = Vector3.new(pocket.Position.X, tableY, pocket.Position.Z)
        local toCenter = Vector3.new(feltCenter.X - rawPocketPos.X, 0, feltCenter.Z - rawPocketPos.Z)
        local pocketPos = if toCenter.Magnitude > 0.1
            then rawPocketPos + toCenter.Unit * 0.25
            else rawPocketPos

        local targetToPocket = pocketPos - targetPos
        local distTargetToPocket = Vector3.new(targetToPocket.X, 0, targetToPocket.Z).Magnitude
        if distTargetToPocket < 0.05 then
            continue
        end
        local dirTargetToPocket = Vector3.new(targetToPocket.X, 0, targetToPocket.Z).Unit

        local ghostPos = targetPos - dirTargetToPocket * contactDist

        local cueToGhost = ghostPos - cuePos
        local distCueToGhost = Vector3.new(cueToGhost.X, 0, cueToGhost.Z).Magnitude
        if distCueToGhost < 0.05 then
            continue
        end
        local dirCueToGhost = Vector3.new(cueToGhost.X, 0, cueToGhost.Z).Unit

        local alignment = dirCueToGhost:Dot(dirTargetToPocket)
        if alignment <= 0.15 then
            continue
        end

        local blockedCue = IsPathBlocked(cuePos, ghostPos, ballsList, cueBall, targetBall, contactDist * 0.95)
        local blockedTarget = IsPathBlocked(targetPos, pocketPos, ballsList, targetBall, cueBall, contactDist * 0.95)
        if blockedCue or blockedTarget then
            continue
        end

        local score = (alignment * 100) - (distCueToGhost + distTargetToPocket) * 1.5
        if score > bestScore then
            bestScore = score
            bestShot = {
                isBank = false,
                cuePos = cuePos,
                ghostPos = ghostPos,
                targetPos = targetPos,
                pocketPos = pocketPos,
            }
        end
    end

    -- 2. Se não houver jogada direta e "Tabela" estiver ativa, tenta jogada de 1 tabela
    if not bestShot and allowBankShots == true and felt and felt:IsA("BasePart") then
        bestShot = FindBestBankShot(mesa, felt, cueBall, targetBall, ballsList, pockets, rCue)
    end

    -- 3. Nenhuma jogada possível -> marca como "Impossível" em vermelho
    if not bestShot then
        HideShotLinesOnly()
        LastAimScreenPos = nil
        if targetOnBase then
            SinucaDrawings.TargetCircle.Color = Color3.fromRGB(255, 70, 70)
            SinucaDrawings.StatusText.Text = "Impossível"
            SinucaDrawings.StatusText.Color = Color3.fromRGB(255, 70, 70)
            SinucaDrawings.StatusText.Position = targetScreenBase - Vector2.new(0, 26)
            SinucaDrawings.StatusText.Visible = true
        end
        return
    end

    -- 4. Desenha a jogada encontrada (Direta ou Tabela)
    local cueScreen, cueOn = WorldToScreen(bestShot.cuePos)
    local ghostScreen, ghostOn = WorldToScreen(bestShot.ghostPos)
    local targetScreen, targetOn = WorldToScreen(bestShot.targetPos)
    local pocketScreen, pocketOn = WorldToScreen(bestShot.pocketPos)

    if not (cueOn and ghostOn and targetOn and pocketOn) then
        HideShotLinesOnly()
        LastAimScreenPos = nil
        return
    end

    -- Estende o ponto de mira 6 studs na direção da tacada para melhorar a precisão angular
    local shotDir = Vector3.new(bestShot.ghostPos.X - bestShot.cuePos.X, 0, bestShot.ghostPos.Z - bestShot.cuePos.Z).Unit
    local extendedAimWorld = bestShot.cuePos + shotDir * 6
    local extendedAimScreen, aimOnScreen = WorldToScreen(extendedAimWorld)
    LastAimScreenPos = if aimOnScreen then extendedAimScreen else ghostScreen

    SinucaDrawings.CueLine.From = cueScreen
    SinucaDrawings.CueLine.To = ghostScreen
    SinucaDrawings.CueLine.Visible = true

    SinucaDrawings.GhostCircle.Position = ghostScreen
    SinucaDrawings.GhostCircle.Radius = 7
    SinucaDrawings.GhostCircle.Visible = true

    if bestShot.isBank then
        local bounceScreen, bounceOn = WorldToScreen(bestShot.bouncePos)
        if not bounceOn then
            HideShotLinesOnly()
            LastAimScreenPos = nil
            return
        end

        SinucaDrawings.TargetLine.From = targetScreen
        SinucaDrawings.TargetLine.To = bounceScreen
        SinucaDrawings.TargetLine.Color = Color3.fromRGB(255, 165, 0)
        SinucaDrawings.TargetLine.Visible = true

        SinucaDrawings.BankLine.From = bounceScreen
        SinucaDrawings.BankLine.To = pocketScreen
        SinucaDrawings.BankLine.Color = Color3.fromRGB(0, 255, 120)
        SinucaDrawings.BankLine.Visible = true

        SinucaDrawings.TargetCircle.Color = Color3.fromRGB(255, 165, 0)
        SinucaDrawings.StatusText.Text = "Tabela"
        SinucaDrawings.StatusText.Color = Color3.fromRGB(255, 165, 0)
        SinucaDrawings.StatusText.Position = targetScreenBase - Vector2.new(0, 26)
        SinucaDrawings.StatusText.Visible = targetOnBase
    else
        SinucaDrawings.TargetLine.From = targetScreen
        SinucaDrawings.TargetLine.To = pocketScreen
        SinucaDrawings.TargetLine.Color = Color3.fromRGB(0, 255, 120)
        SinucaDrawings.TargetLine.Visible = true

        SinucaDrawings.BankLine.Visible = false

        SinucaDrawings.TargetCircle.Color = Color3.fromRGB(0, 220, 255)
        SinucaDrawings.StatusText.Text = "Direta"
        SinucaDrawings.StatusText.Color = Color3.fromRGB(0, 255, 120)
        SinucaDrawings.StatusText.Position = targetScreenBase - Vector2.new(0, 26)
        SinucaDrawings.StatusText.Visible = targetOnBase
    end
end

local function ObterMesaMaisProxima(posicaoJogador: Vector3): Model?
    local map = Workspace:FindFirstChild("Map")
    local sistemas = map and map:FindFirstChild("Sistemas")
    local sinucaFolder = sistemas and sistemas:FindFirstChild("Sinuca")
    if not sinucaFolder then
        return nil
    end

    local maisProxima: Model? = nil
    local menorDistancia = SINUCA_DISTANCIA_MAXIMA

    for _, obj in ipairs(sinucaFolder:GetChildren()) do
        if obj:IsA("Model") and obj.Name == "Mesa de Sinuca" then
            local felt = obj:FindFirstChild("Felt")
            local refPos = if felt and felt:IsA("BasePart")
                then felt.Position
                else obj:GetPivot().Position

            local dist = (posicaoJogador - refPos).Magnitude
            if dist < menorDistancia then
                menorDistancia = dist
                maisProxima = obj
            end
        end
    end

    return maisProxima
end

local function StopSinucaClickSelector()
    if SinucaClickConn then
        SinucaClickConn:Disconnect()
        SinucaClickConn = nil
    end
end

local function StartSinucaClickSelector(gameCfg)
    StopSinucaClickSelector()

    SinucaClickConn = UserInputService.InputBegan:Connect(function(input)
        if IsUnloaded or not gameCfg.SinucaHintEnabled then
            return
        end
        if input.UserInputType ~= Enum.UserInputType.MouseButton1 then
            return
        end
        if not SinucaMesaAtual then
            return
        end

        local ballsFolder = SinucaMesaAtual:FindFirstChild("Balls")
        if not ballsFolder then
            return
        end

        local mousePos = UserInputService:GetMouseLocation()
        local bestBallName: string? = nil
        local bestPixelDist = 35 -- Raio de tolerância em pixels ao redor do cursor

        for _, obj in ipairs(ballsFolder:GetChildren()) do
            if obj.Name ~= "Ball0" then
                local pos: Vector3? = nil
                if obj:IsA("BasePart") then
                    pos = obj.Position
                elseif obj:IsA("Model") then
                    pos = obj:GetPivot().Position
                end

                if pos then
                    local screenPos, isOnScreen = WorldToScreen(pos)
                    if isOnScreen then
                        local dist = (screenPos - mousePos).Magnitude
                        if dist < bestPixelDist then
                            bestPixelDist = dist
                            bestBallName = obj.Name
                        end
                    end
                end
            end
        end

        if bestBallName then
            SinucaBolaAlvo = bestBallName
            gameCfg.SinucaTargetBall = bestBallName
            ScheduleAutoSave()

            SafeNotify({
                Title = "Sinuca",
                Description = "Bola alvo: " .. bestBallName,
                Duration = 2,
                Type = "Success",
            })

            SinucaHintSolver.ShowHint(SinucaMesaAtual, SinucaBolaAlvo)
        end
    end)
end

local function UpdateSinucaHint(gameCfg)
    if not gameCfg.SinucaHintEnabled then
        if SinucaMesaAtual ~= nil then
            SinucaMesaAtual = nil
            SinucaHintSolver.ClearVisuals()
        end
        return
    end

    if SINUCA_INTERVALO_CHECK > 0 then
        local now = os.clock()
        if now - SinucaLastCheck < SINUCA_INTERVALO_CHECK then
            return
        end
        SinucaLastCheck = now
    end

    local character = LocalPlayer.Character
    local root = character and character:FindFirstChild("HumanoidRootPart")
    if not root or not root:IsA("BasePart") then
        SinucaMesaAtual = nil
        SinucaHintSolver.ClearVisuals()
        return
    end

    local mesa = ObterMesaMaisProxima(root.Position)
    SinucaMesaAtual = mesa

    if mesa then
        SinucaHintSolver.ShowHint(mesa, SinucaBolaAlvo, gameCfg.SinucaBankShotsEnabled == true)
    else
        SinucaHintSolver.ClearVisuals()
    end
end

-- ================= GAMEMODULES =================
local GameModules
GameModules = {
    [73283852203739] = {
        TabName = nil, -- nil = busca o nome real via MarketplaceService
        Defaults = {
            AntiAFKEnabled = false,
            PVPIndicatorEnabled = false,
            SelectedGun = "Nenhuma",
            GunModifierEnabled = false,
            GunAmmoConfig = 30,
            GunFireModeConfig = "Auto",
            GunFireRateConfig = 0.11,
            GunSpreadConfig = 0,
            GunRecoilXConfig = 0,
            GunRecoilYConfig = 0,
            SinucaHintEnabled = false,
            SinucaTargetBall = "Ball5",
            SinucaBankShotsEnabled = false,
            SinucaAutoAlignEnabled = false,
            SinucaAlignSmooth = 0.35,
        },
        OnInit = function(gameCfg)
            local selfModule = GameModules[73283852203739]
            for ConfigName, DefaultValue in pairs(selfModule.Defaults) do
                if gameCfg[ConfigName] == nil then
                    gameCfg[ConfigName] = DefaultValue
                end
            end

            SinucaBolaAlvo = tostring(gameCfg.SinucaTargetBall or "Ball5")

            if gameCfg.GunModifierEnabled == true then
                StartBackpackListener(gameCfg)
                UpdateGunNow(gameCfg)
            end

            if gameCfg.SinucaHintEnabled == true then
                StartSinucaClickSelector(gameCfg)
            end
        end,
        BuildUI = function(tab, gameCfg)
            tab:New("Toggle")({
                Title = "Anti AFK",
                Description = "Impede que seu boneco apareça como ausente",
                DefaultValue = gameCfg.AntiAFKEnabled == true,
                Callback = function(enabled)
                    gameCfg.AntiAFKEnabled = enabled == true
                    ScheduleAutoSave()
                end,
            })

            tab:New("Toggle")({
                Title = "PVP Indicator",
                Description = "Bolinha verde se PVPAtivado/Force_PVPAtivado e Safezone vazio",
                DefaultValue = gameCfg.PVPIndicatorEnabled == true,
                Callback = function(enabled)
                    gameCfg.PVPIndicatorEnabled = enabled == true
                    if not gameCfg.PVPIndicatorEnabled then
                        ClearAllPVPIndicators()
                    end
                    ScheduleAutoSave()
                end,
            })

            tab:New("Title")({ Title = "Modificar Armas" })

            tab:New("Dropdown")({
                Title = "Arma Selecionada",
                Description = "A arma que sofrerá as alterações abaixo",
                Default = gameCfg.SelectedGun or "Nenhuma",
                Options = GameGuns,
                Callback = function(option)
                    gameCfg.SelectedGun = option or "Nenhuma"
                    if gameCfg.GunModifierEnabled == true then
                        UpdateGunNow(gameCfg)
                    end
                    ScheduleAutoSave()
                end
            })

            tab:New("Toggle")({
                Title = "Aplicar as alterações?",
                DefaultValue = gameCfg.GunModifierEnabled == true,
                Callback = function(enabled)
                    gameCfg.GunModifierEnabled = enabled == true
                    if gameCfg.GunModifierEnabled == true then
                        StartBackpackListener(gameCfg)
                    else
                        StopBackpackListener()
                    end
                    ScheduleAutoSave()
                end
            })

            tab:New("Slider")({
                Title = "(VISUAL) Munição",
                Default = gameCfg.GunAmmoConfig or 30,
                Minimum = 0,
                Maximum = 2000,
                DecimalCount = 10,
                Callback = function(num)
                    gameCfg.GunAmmoConfig = num or 30
                    if gameCfg.GunModifierEnabled == true then
                        UpdateGunNow(gameCfg)
                    end
                    ScheduleAutoSave()
                end
            })

            tab:New("Dropdown")({
                Title = "(VISUAL) Modo de tiro",
                Description = "Muda a forma que a arma atira",
                Default = gameCfg.GunFireModeConfig or "Auto",
                Options = {"Auto", "Semi", "Shotgun"},
                Callback = function(option)
                    gameCfg.GunFireModeConfig = option or "Auto"
                    if gameCfg.GunModifierEnabled == true then
                        UpdateGunNow(gameCfg)
                    end
                    ScheduleAutoSave()
                end
            })

            tab:New("Slider")({
                Title = "(VISUAL) Fire Rate (100 = 1s / 1 = 0.01)",
                Default = (gameCfg.GunFireRateConfig)*100 or 11,
                Minimum = 0,
                Maximum = 100,
                DecimalCount = 1,
                Callback = function(num)
                    gameCfg.GunFireRateConfig = (num/100) or 0.11
                    if gameCfg.GunModifierEnabled == true then
                        UpdateGunNow(gameCfg)
                    end
                    ScheduleAutoSave()
                end
            })

            tab:New("Slider")({
                Title = "Spread (10 = 1 / 1 = 0.1)",
                Default = (gameCfg.GunSpreadConfig)*10 or 0,
                Minimum = 0,
                Maximum = 50,
                DecimalCount = 1,
                Callback = function(num)
                    gameCfg.GunSpreadConfig = (num/10) or 0
                    if gameCfg.GunModifierEnabled == true then
                        UpdateGunNow(gameCfg)
                    end
                    ScheduleAutoSave()
                end
            })

            tab:New("Slider")({
                Title = "Recoil Lados (10 = 1 / 1 = 0.1)",
                Default = (gameCfg.GunRecoilXConfig)*10 or 0,
                Minimum = 0,
                Maximum = 50,
                DecimalCount = 1,
                Callback = function(num)
                    gameCfg.GunRecoilXConfig = (num/10) or 0
                    if gameCfg.GunModifierEnabled == true then
                        UpdateGunNow(gameCfg)
                    end
                    ScheduleAutoSave()
                end
            })

            tab:New("Slider")({
                Title = "Recoil Cima/Baixo (10 = 1 / 1 = 0.1)",
                Default = (gameCfg.GunRecoilYConfig)*10 or 0,
                Minimum = 0,
                Maximum = 50,
                DecimalCount = 1,
                Callback = function(num)
                    gameCfg.GunRecoilYConfig = (num/10) or 0
                    if gameCfg.GunModifierEnabled == true then
                        UpdateGunNow(gameCfg)
                    end
                    ScheduleAutoSave()
                end
            })

            tab:New("Title")({ Title = "Sinuca" })

            tab:New("Toggle")({
                Title = "Sinuca Hint",
                Description = "Mostra a jogada na mesa próxima (clique em uma bola para selecionar)",
                DefaultValue = gameCfg.SinucaHintEnabled == true,
                Callback = function(enabled)
                    gameCfg.SinucaHintEnabled = enabled == true
                    if gameCfg.SinucaHintEnabled then
                        StartSinucaClickSelector(gameCfg)
                    else
                        StopSinucaClickSelector()
                        SinucaMesaAtual = nil
                        SinucaHintSolver.ClearVisuals()
                    end
                    ScheduleAutoSave()
                end,
            })

            tab:New("Toggle")({
                Title = "Calcular Tabela (1 tabela)",
                Description = "Busca jogada na tabela quando não houver jogada direta",
                DefaultValue = gameCfg.SinucaBankShotsEnabled == true,
                Callback = function(enabled)
                    gameCfg.SinucaBankShotsEnabled = enabled == true
                    ScheduleAutoSave()
                end,
            })

            tab:New("Toggle")({
                Title = "Auto Alinhar Mouse (Segure Alt)",
                Description = "Move o cursor até a bola fantasma enquanto segura LeftAlt",
                DefaultValue = gameCfg.SinucaAutoAlignEnabled == true,
                Callback = function(enabled)
                    gameCfg.SinucaAutoAlignEnabled = enabled == true
                    ScheduleAutoSave()
                end,
            })

            tab:New("Slider")({
                Title = "Suavidade do Alinhamento",
                Description = "0.1 = bem suave | 1.0 = instantâneo",
                Default = gameCfg.SinucaAlignSmooth,
                Minimum = 0.1,
                Maximum = 1,
                DecimalCount = 2,
                Callback = function(value)
                    gameCfg.SinucaAlignSmooth = value
                    ScheduleAutoSave()
                end,
            })
        end,
        OnRender = function(gameCfg)
            if gameCfg.AntiAFKEnabled == true then
                AntiAfkFunction()
            end

            if gameCfg.PVPIndicatorEnabled == true then
                UpdateAllPVPIndicators()
            else
                ClearAllPVPIndicators()
            end

            UpdateSinucaHint(gameCfg)
            AlignMouseToGhostBall(gameCfg)
        end,
        OnTeamWhitelistChanged = function(gameCfg)
            if gameCfg.PVPIndicatorEnabled == true then
                UpdateAllPVPIndicators()
            else
                ClearAllPVPIndicators()
            end
        end,
        OnReset = function(gameCfg)
            gameCfg.SinucaAutoAlignEnabled = false
            LastAimScreenPos = nil
            gameCfg.AntiAFKEnabled = false
            gameCfg.PVPIndicatorEnabled = false
            gameCfg.SinucaHintEnabled = false
            gameCfg.SinucaTargetBall = "Ball5"
            SinucaBolaAlvo = "Ball5"
            SinucaMesaAtual = nil
            StopSinucaClickSelector()
            SinucaHintSolver.ClearVisuals()
            ClearAllPVPIndicators()
        end,
        OnUnload = function()
            SinucaMesaAtual = nil
            StopSinucaClickSelector()
            SinucaHintSolver.ClearVisuals()
            ClearAllPVPIndicators()
        end,
    },
}

local function ResolveActiveGameModule()
    if CurrentPlaceId and GameModules[CurrentPlaceId] then
        return CurrentPlaceId, GameModules[CurrentPlaceId]
    end
    if CurrentUniverseId and GameModules[CurrentUniverseId] then
        return CurrentUniverseId, GameModules[CurrentUniverseId]
    end
    return nil, nil
end

local ActiveGameId, ActiveGameModule = ResolveActiveGameModule()
local ActiveGameCfg = ActiveGameModule and EnsureGameConfig(tostring(ActiveGameId)) or nil
if ActiveGameModule and ActiveGameModule.OnInit then
    ActiveGameModule.OnInit(ActiveGameCfg)
end

local function ResolveGameTabTitle(gameId, gameModule)
    if gameModule and type(gameModule.TabName) == "string" and gameModule.TabName ~= "" then
        return gameModule.TabName
    end

    local fetched = FetchGameName(gameId)
    if fetched then
        return fetched
    end

    if gameModule and type(gameModule.TabTitle) == "string" and gameModule.TabTitle ~= "" then
        return gameModule.TabTitle
    end

    return "Jogo " .. tostring(gameId)
end

-- =========================================================================
-- [04] SAVE / LOAD AUTOMÁTICO (JSON)
-- =========================================================================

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
    return {
        EnumType = "UserInputType",
        Name = "MouseButton2",
    }
end

local function DeserializeAimKey(data)
    if type(data) ~= "table" then
        return Enum.UserInputType.MouseButton2
    end

    local enumType = data.EnumType
    local name = data.Name
    if type(name) ~= "string" then
        return Enum.UserInputType.MouseButton2
    end

    if enumType == "UserInputType" then
        local ok, item = pcall(function()
            return Enum.UserInputType[name]
        end)
        if ok and item then
            return item
        end
    elseif enumType == "KeyCode" then
        local ok, item = pcall(function()
            return Enum.KeyCode[name]
        end)
        if ok and item then
            return item
        end
    end

    return Enum.UserInputType.MouseButton2
end

local function BuildConfigPayload()
    local whitelistedNames = {}
    for team, allowed in pairs(Settings.TeamWhitelist) do
        if allowed and typeof(team) == "Instance" and team:IsA("Team") then
            table.insert(whitelistedNames, team.Name)
        end
    end

    local gameConfigsCopy = {}
    if type(Settings.GameConfigs) == "table" then
        for gameKey, cfg in pairs(Settings.GameConfigs) do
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
        ESPEnabled = Settings.ESPEnabled == true,
        AimAssistEnabled = Settings.AimAssistEnabled == true,
        AimAssistMode = Settings.AimAssistMode == "Toggle" and "Toggle" or "Hold",
        VisibleOnly = Settings.VisibleOnly == true,
        ShowFOVCircle = Settings.ShowFOVCircle == true,
        AimPart = tostring(Settings.AimPart or "Head"),
        AimKey = SerializeAimKey(Settings.AimKey),
        FOVRadius = math.clamp(tonumber(Settings.FOVRadius) or 200, 50, 500),
        MaxRange = math.clamp(tonumber(Settings.MaxRange) or 500, 50, 2000),
        SnapFactor = math.clamp(tonumber(Settings.SnapFactor) or 0.6, 0.1, 1),
        HitboxEnabled = Settings.HitboxEnabled == true,
        HitboxVisuals = Settings.HitboxVisuals == true,
        HitboxPart = tostring(Settings.HitboxPart or "HumanoidRootPart"),
        HitboxSize = math.clamp(tonumber(Settings.HitboxSize) or 12, 1, 15),
        HitboxColorMode = Settings.HitboxColorMode == "Team" and "Team" or "Custom",
        HitboxColor = {
            R = math.clamp(math.floor((Settings.HitboxColor.R * 255) + 0.5), 0, 255),
            G = math.clamp(math.floor((Settings.HitboxColor.G * 255) + 0.5), 0, 255),
            B = math.clamp(math.floor((Settings.HitboxColor.B * 255) + 0.5), 0, 255),
        },
        GameConfigs = gameConfigsCopy,
        TeamWhitelistNames = whitelistedNames,
    }
end

local function SaveConfigNow()
    if not CanUseConfigFiles() then
        return false
    end

    local okFolder = pcall(function()
        if not isfolder or not isfolder(CONFIG_FOLDER) then
            makefolder(CONFIG_FOLDER)
        end
    end)
    if not okFolder then
        return false
    end

    local okEncode, encoded = pcall(function()
        return HttpService:JSONEncode(BuildConfigPayload())
    end)
    if not okEncode or type(encoded) ~= "string" then
        return false
    end

    local okWrite = pcall(function()
        writefile(CONFIG_FILE, encoded)
    end)
    return okWrite == true
end

ScheduleAutoSave = function()
    if IsUnloaded or IsLoadingConfig or not CanUseConfigFiles() then
        return
    end

    if PendingSaveThread then
        task.cancel(PendingSaveThread)
        PendingSaveThread = nil
    end

    PendingSaveThread = task.delay(0.35, function()
        PendingSaveThread = nil
        if not IsUnloaded then
            SaveConfigNow()
        end
    end)
end

local function LoadConfigFromDisk()
    if not CanUseConfigFiles() then
        return false
    end

    local exists = false
    local okExists, resExists = pcall(function()
        return isfile(CONFIG_FILE)
    end)
    exists = okExists and resExists == true
    if not exists then
        return false
    end

    local okRead, raw = pcall(function()
        return readfile(CONFIG_FILE)
    end)
    if not okRead or type(raw) ~= "string" or raw == "" then
        return false
    end

    local okDecode, data = pcall(function()
        return HttpService:JSONDecode(raw)
    end)
    if not okDecode or type(data) ~= "table" then
        return false
    end

    IsLoadingConfig = true

    Settings.ESPEnabled = data.ESPEnabled == true
    Settings.AimAssistEnabled = data.AimAssistEnabled == true
    Settings.AimAssistMode = data.AimAssistMode == "Toggle" and "Toggle" or "Hold"
    Settings.VisibleOnly = data.VisibleOnly == true
    Settings.ShowFOVCircle = data.ShowFOVCircle == true

    local validParts = {
        Head = true,
        HumanoidRootPart = true,
        UpperTorso = true,
        LowerTorso = true,
        Torso = true,
    }
    if validParts[data.AimPart] then
        Settings.AimPart = data.AimPart
    end
    if validParts[data.HitboxPart] then
        Settings.HitboxPart = data.HitboxPart
    end

    Settings.AimKey = DeserializeAimKey(data.AimKey)
    Settings.FOVRadius = math.clamp(tonumber(data.FOVRadius) or 200, 50, 500)
    Settings.MaxRange = math.clamp(tonumber(data.MaxRange) or 500, 50, 2000)
    Settings.SnapFactor = math.clamp(tonumber(data.SnapFactor) or 0.6, 0.1, 1)

    Settings.HitboxEnabled = data.HitboxEnabled == true
    Settings.HitboxVisuals = data.HitboxVisuals == true
    Settings.HitboxSize = math.clamp(tonumber(data.HitboxSize) or 12, 1, 15)
    Settings.HitboxColorMode = data.HitboxColorMode == "Team" and "Team" or "Custom"

    if type(data.HitboxColor) == "table" then
        local r = math.clamp(tonumber(data.HitboxColor.R) or 110, 0, 255)
        local g = math.clamp(tonumber(data.HitboxColor.G) or 225, 0, 255)
        local b = math.clamp(tonumber(data.HitboxColor.B) or 255, 0, 255)
        Settings.HitboxColor = Color3.fromRGB(r, g, b)
    end

    Settings.GameConfigs = {}
    if type(data.GameConfigs) == "table" then
        for gameKey, cfg in pairs(data.GameConfigs) do
            if type(cfg) == "table" then
                local entry = {}
                for k, v in pairs(cfg) do
                    if type(v) == "boolean" or type(v) == "number" or type(v) == "string" then
                        entry[k] = v
                    end
                end
                Settings.GameConfigs[tostring(gameKey)] = entry
            end
        end
    end

    if ActiveGameId and data.PVPIndicatorEnabled ~= nil then
        local activeEntry = EnsureGameConfig(tostring(ActiveGameId))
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

        Settings.TeamWhitelist = {}
        for _, team in ipairs(Teams:GetTeams()) do
            if nameSet[team.Name] then
                Settings.TeamWhitelist[team] = true
            end
        end
    end

    IsLoadingConfig = false
    return true
end

local HasSavedConfig = LoadConfigFromDisk()
if ActiveGameModule then
    ActiveGameCfg = EnsureGameConfig(tostring(ActiveGameId))
    if ActiveGameModule.OnInit then
        ActiveGameModule.OnInit(ActiveGameCfg)
    end
end

-- =========================================================================
-- [05] TEAM WHITELIST
-- =========================================================================

local function IsPlayerTeamWhitelisted(player)
    local playerTeam = player.Team
    return playerTeam ~= nil and Settings.TeamWhitelist[playerTeam] == true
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
    elseif red < 80 and green < 80 and blue < 80 then
        colorSquare = "⬛"
    end

    return string.format("%s %s", colorSquare, team.Name)
end

local TeamByDisplayName = {}
local TeamDropdownOptions = {}
local DefaultWhitelistedTeams = {}

for _, team in ipairs(Teams:GetTeams()) do
    local displayName = GetTeamDisplayName(team)

    while TeamByDisplayName[displayName] do
        displayName = displayName .. " "
    end

    TeamByDisplayName[displayName] = team
    table.insert(TeamDropdownOptions, displayName)

    if HasSavedConfig then
        if Settings.TeamWhitelist[team] then
            table.insert(DefaultWhitelistedTeams, displayName)
        end
    else
        if team ~= LocalPlayer.Team then
            table.insert(DefaultWhitelistedTeams, displayName)
            Settings.TeamWhitelist[team] = true
        end
    end
end

local function UpdateTeamWhitelist(selectedDisplayNames)
    Settings.TeamWhitelist = {}

    for _, displayName in ipairs(selectedDisplayNames) do
        local team = TeamByDisplayName[displayName]
        if team then
            Settings.TeamWhitelist[team] = true
        end
    end

    if ActiveGameModule and ActiveGameModule.OnTeamWhitelistChanged then
        ActiveGameModule.OnTeamWhitelistChanged(ActiveGameCfg)
    end

    ScheduleAutoSave()
end

-- =========================================================================
-- [06] HITBOX EXPANDER
-- =========================================================================

local function GetEffectiveHitboxSize(partName)
    local size = math.clamp(Settings.HitboxSize, 1, 15)
    if partName == "Head" then
        size = math.min(size, Settings.HitboxMaxHeadSize)
    end
    return size
end

local function GetEffectiveHitboxColor(player)
    if Settings.HitboxColorMode == "Team" and player and player.Team then
        local ok, teamColor = pcall(function()
            return player.Team.TeamColor.Color
        end)
        if ok and typeof(teamColor) == "Color3" then
            return teamColor
        end
    end
    return Settings.HitboxColor
end

local function RemoveHitboxVisual(record)
    if record and record.box then
        pcall(function()
            record.box:Destroy()
        end)
        record.box = nil
        record.visualSize = nil
        record.visualColor = nil
    end
end

local function UpdateHitboxVisual(record, root, effectiveSize, targetColor)
    if not Settings.HitboxVisuals or not root or not root.Parent then
        RemoveHitboxVisual(record)
        return
    end

    if not record.box then
        local box = Instance.new("SelectionBox")
        box.Name = "UniversalHitboxVisual"
        box.Adornee = root
        box.Transparency = 0.08
        box.SurfaceTransparency = 0.89
        box.Parent = HitboxVisualFolder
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

local function RestorePlayerHitbox(player)
    local record = HitboxRecords[player]
    if not record then
        return
    end

    RemoveHitboxVisual(record)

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

    HitboxRecords[player] = nil
end

local function ClearAllHitboxes()
    for player in pairs(HitboxRecords) do
        RestorePlayerHitbox(player)
    end
end

UpdateAllHitboxes = function()
    if IsUnloaded or not Settings.HitboxEnabled then
        ClearAllHitboxes()
        return
    end

    local effectiveSize = GetEffectiveHitboxSize(Settings.HitboxPart)
    local targetSize = Vector3.new(effectiveSize, effectiveSize, effectiveSize)
    local isHead = Settings.HitboxPart == "Head"

    for player, record in pairs(HitboxRecords) do
        if player.Parent ~= Players or not IsPlayerTeamWhitelisted(player) then
            RestorePlayerHitbox(player)
        else
            local char = player.Character
            local hum = char and char:FindFirstChildOfClass("Humanoid")
            local part = (char and hum and hum.Health > 0) and char:FindFirstChild(Settings.HitboxPart) or nil
            if part and not part:IsA("BasePart") then
                part = nil
            end

            if record.root ~= part then
                RestorePlayerHitbox(player)
            end
        end
    end

    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer and IsPlayerTeamWhitelisted(player) then
            local char = player.Character
            local hum = char and char:FindFirstChildOfClass("Humanoid")
            local part = (char and hum and hum.Health > 0) and char:FindFirstChild(Settings.HitboxPart) or nil

            if part and part:IsA("BasePart") then
                local record = HitboxRecords[player]
                if not record then
                    record = {
                        root = part,
                        size = part.Size,
                        alpha = part.Transparency,
                        color = part.Color,
                        material = part.Material,
                        collide = part.CanCollide,
                    }
                    HitboxRecords[player] = record
                end

                pcall(function()
                    if part.Size ~= targetSize then
                        part.Size = targetSize
                    end

                    if isHead then
                        if part.Transparency ~= 1 then
                            part.Transparency = 1
                        end
                    else
                        if part.Transparency ~= 1 then part.Transparency = 1 end
                        if part.Color ~= HitboxBlue then part.Color = HitboxBlue end
                        if part.Material ~= Enum.Material.Neon then part.Material = Enum.Material.Neon end
                        if part.CanCollide then part.CanCollide = false end
                    end
                end)

                local targetColor = GetEffectiveHitboxColor(player)
                UpdateHitboxVisual(record, part, effectiveSize, targetColor)
            else
                RestorePlayerHitbox(player)
            end
        end
    end
end

table.insert(ScriptConnections, Players.PlayerRemoving:Connect(RestorePlayerHitbox))

-- =========================================================================
-- [07] ESP & PVP INDICATOR
-- =========================================================================

local function IsPositionVisible(targetPosition, targetCharacter)
    local origin = Camera.CFrame.Position
    local direction = targetPosition - origin

    local raycastParams = RaycastParams.new()
    raycastParams.FilterType = Enum.RaycastFilterType.Exclude
    raycastParams.FilterDescendantsInstances = { LocalPlayer.Character }

    local raycastResult = Workspace:Raycast(origin, direction, raycastParams)
    if not raycastResult then
        return true
    end

    return raycastResult.Instance:IsDescendantOf(targetCharacter)
end

local function RemovePlayerESP(player)
    local drawings = ESPDrawings[player]
    if not drawings then
        return
    end

    for _, drawing in ipairs(drawings) do
        pcall(function()
            drawing:Remove()
        end)
    end

    ESPDrawings[player] = nil
end

local function UpdatePlayerESP(player)
    if not Settings.ESPEnabled then
        RemovePlayerESP(player)
        return
    end

    local character = player.Character
    if not character then
        RemovePlayerESP(player)
        return
    end

    local rootPart = character:FindFirstChild("HumanoidRootPart")
    local humanoid = character:FindFirstChildOfClass("Humanoid")

    if not rootPart or not humanoid or humanoid.Health <= 0 then
        RemovePlayerESP(player)
        return
    end

    if not IsPlayerTeamWhitelisted(player) then
        RemovePlayerESP(player)
        return
    end

    local localCharacter = LocalPlayer.Character
    local localRootPart = localCharacter and localCharacter:FindFirstChild("HumanoidRootPart")
    if not localRootPart then
        return
    end

    local boundingCFrame, boundingSize = character:GetBoundingBox()
    local halfSize = boundingSize / 2

    local boundingCorners = {
        Vector3.new(1, 1, 1), Vector3.new(1, 1, -1),
        Vector3.new(1, -1, 1), Vector3.new(1, -1, -1),
        Vector3.new(-1, 1, 1), Vector3.new(-1, 1, -1),
        Vector3.new(-1, -1, 1), Vector3.new(-1, -1, -1),
    }

    local screenCorners = {}
    local allCornersVisible = true

    for _, corner in ipairs(boundingCorners) do
        local localCorner = Vector3.new(
            corner.X * halfSize.X,
            corner.Y * halfSize.Y,
            corner.Z * halfSize.Z
        )
        local worldCorner = boundingCFrame.Position + boundingCFrame:VectorToWorldSpace(localCorner)
        local screenPosition, isOnScreen = WorldToScreen(worldCorner)

        if isOnScreen then
            table.insert(screenCorners, screenPosition)
        else
            allCornersVisible = false
        end
    end

    if #screenCorners ~= 8 or not allCornersVisible then
        if ESPDrawings[player] then
            for _, drawing in ipairs(ESPDrawings[player]) do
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

    if not ESPDrawings[player] then
        ESPDrawings[player] = {}

        local box = Drawing.new("Quad")
        box.Thickness = 2
        box.Transparency = 1
        box.Filled = false
        table.insert(ESPDrawings[player], box)

        local infoText = Drawing.new("Text")
        infoText.Size = 16
        infoText.Outline = true
        infoText.Center = true
        infoText.Font = 2
        table.insert(ESPDrawings[player], infoText)
    end

    local teamColor = player.Team and player.Team.TeamColor.Color or Color3.new(1, 1, 1)

    local box = ESPDrawings[player][1]
    box.Color = teamColor
    box.PointA = Vector2.new(maxX, minY)
    box.PointB = Vector2.new(minX, minY)
    box.PointC = Vector2.new(minX, maxY)
    box.PointD = Vector2.new(maxX, maxY)
    box.Visible = true

    local infoText = ESPDrawings[player][2]
    infoText.Color = teamColor
    infoText.Text = tostring(distance) .. "m\n" .. tostring(healthPercent) .. "%"
    infoText.Position = Vector2.new((minX + maxX) / 2, maxY + 20)
    infoText.Visible = true
end

local function UpdateAllPlayerESP()
    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer then
            UpdatePlayerESP(player)
        end
    end
end

RemovePlayerPVPIndicator = function(player)
    local circle = PVPIndicatorCircles[player]
    if not circle then
        return
    end

    pcall(function()
        circle:Remove()
    end)
    PVPIndicatorCircles[player] = nil
end

ClearAllPVPIndicators = function()
    for player in pairs(PVPIndicatorCircles) do
        RemovePlayerPVPIndicator(player)
    end
end

local function UpdatePlayerPVPIndicator(player)
    local enabled = ActiveGameCfg and ActiveGameCfg.PVPIndicatorEnabled == true
    if IsUnloaded or not enabled then
        RemovePlayerPVPIndicator(player)
        return
    end

    if not IsPlayerTeamWhitelisted(player) or not HasPlayerPVPEnabled(player) then
        RemovePlayerPVPIndicator(player)
        return
    end

    local character = player.Character
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    local anchorPart = character and (character:FindFirstChild("Head") or character:FindFirstChild("HumanoidRootPart"))

    if not character or not humanoid or humanoid.Health <= 0 or not anchorPart then
        RemovePlayerPVPIndicator(player)
        return
    end

    local worldPos = anchorPart.Position + Vector3.new(0, 2.2, 0)
    local screenPos, isOnScreen = WorldToScreen(worldPos)

    if not isOnScreen then
        if PVPIndicatorCircles[player] then
            PVPIndicatorCircles[player].Visible = false
        end
        return
    end

    local circle = PVPIndicatorCircles[player]
    if not circle then
        circle = Drawing.new("Circle")
        circle.NumSides = 24
        circle.Filled = true
        circle.Color = Color3.fromRGB(0, 255, 0)
        circle.Transparency = 0.9
        circle.Thickness = 1
        PVPIndicatorCircles[player] = circle
    end

    local localCharacter = LocalPlayer.Character
    local localRootPart = localCharacter and localCharacter:FindFirstChild("HumanoidRootPart")
    local radius = 7
    if localRootPart then
        local dist = (localRootPart.Position - anchorPart.Position).Magnitude
        radius = math.clamp(110 / math.max(dist, 12), 4, 10)
    end

    circle.Position = screenPos
    circle.Radius = radius
    circle.Color = Color3.fromRGB(0, 255, 0)
    circle.Filled = true
    circle.Visible = true
end

UpdateAllPVPIndicators = function()
    local enabled = ActiveGameCfg and ActiveGameCfg.PVPIndicatorEnabled == true
    if IsUnloaded or not enabled then
        ClearAllPVPIndicators()
        return
    end

    for player in pairs(PVPIndicatorCircles) do
        if player.Parent ~= Players then
            RemovePlayerPVPIndicator(player)
        end
    end

    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer then
            UpdatePlayerPVPIndicator(player)
        end
    end
end

table.insert(ScriptConnections, Players.PlayerRemoving:Connect(function(player)
    RemovePlayerESP(player)
    RemovePlayerPVPIndicator(player)
end))

-- =========================================================================
-- [08] FOV CIRCLE & AIMASSIST
-- =========================================================================

local function UpdateFOVCircle()
    local viewportSize = Camera.ViewportSize
    local screenCenter = Vector2.new(viewportSize.X / 2, viewportSize.Y / 2)

    if Settings.ShowFOVCircle then
        if not FOVCircle then
            FOVCircle = Drawing.new("Circle")
            FOVCircle.NumSides = 64
            FOVCircle.Thickness = 3
            FOVCircle.Color = Color3.fromRGB(0, 255, 0)
            FOVCircle.Transparency = 0.7
            FOVCircle.Filled = false
        end

        FOVCircle.Position = screenCenter
        FOVCircle.Radius = Settings.FOVRadius
        FOVCircle.Visible = true
    elseif FOVCircle then
        pcall(function()
            FOVCircle:Remove()
        end)
        FOVCircle = nil
    end
end

local function IsAimKeyPressed()
    if Settings.AimKey.EnumType == Enum.UserInputType then
        return UserInputService:IsMouseButtonPressed(Settings.AimKey)
    end
    return UserInputService:IsKeyDown(Settings.AimKey)
end

local function IsAimTargetValid(player)
    if not player or player == LocalPlayer or not IsPlayerTeamWhitelisted(player) then
        return false
    end

    local character = player.Character
    if not character then
        return false
    end

    local aimPart = character:FindFirstChild(Settings.AimPart)
    local rootPart = character:FindFirstChild("HumanoidRootPart")
    local humanoid = character:FindFirstChildOfClass("Humanoid")

    if not aimPart or not rootPart or not humanoid or humanoid.Health <= 0 then
        return false
    end

    local localCharacter = LocalPlayer.Character
    local localRootPart = localCharacter and localCharacter:FindFirstChild("HumanoidRootPart")
    if not localRootPart then
        return false
    end

    return (localRootPart.Position - rootPart.Position).Magnitude <= Settings.MaxRange
end

local function GetBestAimTarget()
    local viewportSize = Camera.ViewportSize
    local screenCenter = Vector2.new(viewportSize.X / 2, viewportSize.Y / 2)

    local localCharacter = LocalPlayer.Character
    local localRootPart = localCharacter and localCharacter:FindFirstChild("HumanoidRootPart")
    if not localRootPart then
        return nil, nil
    end

    local bestTarget = nil
    local bestDistance = math.huge

    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer and IsPlayerTeamWhitelisted(player) then
            local character = player.Character
            if character then
                local aimPart = character:FindFirstChild(Settings.AimPart)
                local rootPart = character:FindFirstChild("HumanoidRootPart")
                local humanoid = character:FindFirstChildOfClass("Humanoid")

                if aimPart and rootPart and humanoid and humanoid.Health > 0 then
                    local screenPosition, isOnScreen = WorldToScreen(aimPart.Position)
                    local screenDistance = (screenPosition - screenCenter).Magnitude
                    local worldDistance = (localRootPart.Position - rootPart.Position).Magnitude

                    if isOnScreen
                        and screenDistance <= Settings.FOVRadius
                        and worldDistance <= Settings.MaxRange
                    then
                        local blockedByWall = Settings.VisibleOnly
                            and not IsPositionVisible(aimPart.Position, character)

                        if not blockedByWall and worldDistance < bestDistance then
                            bestDistance = worldDistance
                            bestTarget = player
                        end
                    end
                end
            end
        end
    end

    return bestTarget, bestDistance
end

local function UpdateAimAssist()
    if not Settings.AimAssistEnabled then
        LockedAimTarget = nil
        return
    end

    local shouldAim = false
    if Settings.AimAssistMode == "Toggle" then
        shouldAim = Settings.AimAssistActive
    elseif Settings.AimAssistMode == "Hold" then
        shouldAim = IsAimKeyPressed()
    end

    if not shouldAim then
        LockedAimTarget = nil
        return
    end

    if not IsAimTargetValid(LockedAimTarget) then
        LockedAimTarget = nil
    end

    if not LockedAimTarget then
        LockedAimTarget = GetBestAimTarget()
    end

    local targetPlayer = LockedAimTarget
    if not targetPlayer then
        return
    end

    local character = targetPlayer.Character
    local targetPart = character and character:FindFirstChild(Settings.AimPart)
    local rootPart = character and character:FindFirstChild("HumanoidRootPart")
    local localCharacter = LocalPlayer.Character
    local localRootPart = localCharacter and localCharacter:FindFirstChild("HumanoidRootPart")

    if not targetPart or not rootPart or not localRootPart then
        LockedAimTarget = nil
        return
    end

    local targetDistance = (localRootPart.Position - rootPart.Position).Magnitude

    if Settings.VisibleOnly and not IsPositionVisible(targetPart.Position, character) then
        return
    end

    local targetCFrame = CFrame.lookAt(Camera.CFrame.Position, targetPart.Position)
    Camera.CFrame = Camera.CFrame:Lerp(targetCFrame, Settings.SnapFactor)

    if tick() - LastAimNotification > 1 then
        SafeNotify({
            Title = "AimAssist",
            Description = "Snapping to " .. targetPlayer.Name
                .. " (" .. math.floor(targetDistance) .. "m)",
            Duration = 1.5,
            Type = "Success",
        })
        LastAimNotification = tick()
    end
end

-- =========================================================================
-- [09] INTERFACE (MODAL UI)
-- =========================================================================

Window = Modal:CreateWindow({
    Title = "Universal Tools " .. UniversalToolsVersion,
    SubTitle = "",
    Size = UDim2.fromOffset(450, 600),
    MinimumSize = Vector2.new(250, 200),
    Transparency = 0,
})

-- ---------- [09.1] Aba: Main ----------
local MainTab = Window:AddTab("Main")

MainTab:New("Title")({ Title = "AimAssist Settings" })

MainTab:New("Toggle")({
    Title = "Enable AimAssist",
    Description = "Enable AimAssist (Hold or Toggle mode)",
    DefaultValue = Settings.AimAssistEnabled,
    Callback = function(enabled)
        Settings.AimAssistEnabled = enabled
        if not enabled then
            Settings.AimAssistActive = false
            LockedAimTarget = nil
        end
        ScheduleAutoSave()
        SafeNotify({
            Title = "AimAssist",
            Description = enabled and "Enabled" or "Disabled",
            Duration = 2,
            Type = enabled and "Success" or "Info",
        })
    end,
})

MainTab:New("Dropdown")({
    Title = "AimAssist Mode",
    Description = "Hold = hold key | Toggle = press once to lock/unlock",
    Options = { "Hold", "Toggle" },
    Default = Settings.AimAssistMode,
    Callback = function(mode)
        Settings.AimAssistMode = mode
        ScheduleAutoSave()
    end,
})

MainTab:New("Keybind")({
    Title = "Aim Key",
    Description = "Hold/Toggle key (default: Right Click)",
    DefaultKeybind = Settings.AimKey.Name,
    Callback = function(key)
        Settings.AimKey = key
        ScheduleAutoSave()
    end,
})

MainTab:New("Dropdown")({
    Title = "Aim Part",
    Options = { "Head", "HumanoidRootPart", "UpperTorso", "LowerTorso", "Torso" },
    Default = Settings.AimPart,
    Callback = function(partName)
        Settings.AimPart = partName
        ScheduleAutoSave()
    end,
})

MainTab:New("Slider")({
    Title = "FOV Radius (px)",
    Description = "Circle size at screen center",
    Default = Settings.FOVRadius,
    Minimum = 50,
    Maximum = 500,
    DecimalCount = 0,
    Callback = function(value)
        Settings.FOVRadius = value
        ScheduleAutoSave()
    end,
})

MainTab:New("Slider")({
    Title = "Max Range (studs)",
    Description = "Maximum 3D distance",
    Default = Settings.MaxRange,
    Minimum = 50,
    Maximum = 2000,
    DecimalCount = 0,
    Callback = function(value)
        Settings.MaxRange = value
        ScheduleAutoSave()
    end,
})

MainTab:New("Slider")({
    Title = "Snap Speed",
    Description = "0.2 = smooth, 1.0 = instant snap",
    Default = Settings.SnapFactor,
    Minimum = 0.1,
    Maximum = 1,
    DecimalCount = 1,
    Callback = function(value)
        Settings.SnapFactor = value
        ScheduleAutoSave()
    end,
})

MainTab:New("Toggle")({
    Title = "Visible Only",
    Description = "ON: Cannot aim through walls",
    DefaultValue = Settings.VisibleOnly,
    Callback = function(enabled)
        Settings.VisibleOnly = enabled
        ScheduleAutoSave()
    end,
})

MainTab:New("MultiDropdown")({
    Title = "Team Whitelist",
    Description = "Selecione os times para ESP, AimAssist, Hitbox e módulos do jogo.",
    Options = TeamDropdownOptions,
    Default = DefaultWhitelistedTeams,
    Callback = function(selectedTeams)
        UpdateTeamWhitelist(selectedTeams)
        UpdateAllHitboxes()
    end,
})

-- ---------- [09.2] Aba: Visuals ----------
local VisualsTab = Window:AddTab("Visuals")

VisualsTab:New("Title")({ Title = "ESP" })

VisualsTab:New("Toggle")({
    Title = "Enable ESP",
    Description = "Box + Distance + Health",
    DefaultValue = Settings.ESPEnabled,
    Callback = function(enabled)
        Settings.ESPEnabled = enabled
        if not enabled then
            for player in pairs(ESPDrawings) do
                RemovePlayerESP(player)
            end
        end
        ScheduleAutoSave()
    end,
})

VisualsTab:New("Title")({ Title = "FOV Circle" })

VisualsTab:New("Toggle")({
    Title = "Show FOV Circle",
    Description = "Green circle at screen center",
    DefaultValue = Settings.ShowFOVCircle,
    Callback = function(enabled)
        Settings.ShowFOVCircle = enabled
        ScheduleAutoSave()
    end,
})

-- ---------- [09.3] Aba: Hitbox ----------
local HitboxTab = Window:AddTab("Hitbox")

HitboxTab:New("Title")({ Title = "Hitbox Expander" })

HitboxTab:New("Toggle")({
    Title = "Enable Hitbox",
    Description = "Aplica nos times marcados na Team Whitelist",
    DefaultValue = Settings.HitboxEnabled,
    Callback = function(enabled)
        Settings.HitboxEnabled = enabled
        if not enabled then
            ClearAllHitboxes()
        end
        ScheduleAutoSave()
    end,
})

HitboxTab:New("Toggle")({
    Title = "Hitbox Visuals",
    Description = "Exibe SelectionBox na parte expandida",
    DefaultValue = Settings.HitboxVisuals,
    Callback = function(enabled)
        Settings.HitboxVisuals = enabled
        if not enabled then
            for _, record in pairs(HitboxRecords) do
                RemoveHitboxVisual(record)
            end
        end
        ScheduleAutoSave()
    end,
})

HitboxTab:New("Dropdown")({
    Title = "Hitbox Color Mode",
    Description = "Custom = cor específica | Team = cor do time",
    Options = { "Custom", "Team" },
    Default = Settings.HitboxColorMode,
    Callback = function(mode)
        Settings.HitboxColorMode = mode == "Team" and "Team" or "Custom"
        for _, record in pairs(HitboxRecords) do
            record.visualColor = nil
        end
        ScheduleAutoSave()
    end,
})

HitboxTab:New("Dropdown")({
    Title = "Hitbox Part",
    Options = { "HumanoidRootPart", "Head", "UpperTorso", "LowerTorso", "Torso" },
    Default = Settings.HitboxPart,
    Callback = function(partName)
        Settings.HitboxPart = partName
        ClearAllHitboxes()
        ScheduleAutoSave()
    end,
})

HitboxTab:New("Slider")({
    Title = "Hitbox Size (studs)",
    Description = "1-15 studs (Head limitada a 6 para evitar freeze)",
    Default = Settings.HitboxSize,
    Minimum = 1,
    Maximum = 15,
    DecimalCount = 1,
    Callback = function(value)
        Settings.HitboxSize = math.clamp(value, 1, 15)
        ScheduleAutoSave()
    end,
})

local hitboxRgb = {
    R = math.clamp(math.floor((Settings.HitboxColor.R * 255) + 0.5), 0, 255),
    G = math.clamp(math.floor((Settings.HitboxColor.G * 255) + 0.5), 0, 255),
    B = math.clamp(math.floor((Settings.HitboxColor.B * 255) + 0.5), 0, 255),
}

local function syncHitboxColor()
    Settings.HitboxColor = Color3.fromRGB(hitboxRgb.R, hitboxRgb.G, hitboxRgb.B)
    ScheduleAutoSave()
end

HitboxTab:New("Slider")({
    Title = "Visual R",
    Default = hitboxRgb.R,
    Minimum = 0,
    Maximum = 255,
    DecimalCount = 0,
    Callback = function(v)
        hitboxRgb.R = v
        syncHitboxColor()
    end,
})

HitboxTab:New("Slider")({
    Title = "Visual G",
    Default = hitboxRgb.G,
    Minimum = 0,
    Maximum = 255,
    DecimalCount = 0,
    Callback = function(v)
        hitboxRgb.G = v
        syncHitboxColor()
    end,
})

HitboxTab:New("Slider")({
    Title = "Visual B",
    Default = hitboxRgb.B,
    Minimum = 0,
    Maximum = 255,
    DecimalCount = 0,
    Callback = function(v)
        hitboxRgb.B = v
        syncHitboxColor()
    end,
})

-- ---------- [09.4] Aba: Jogo Atual (Dinâmica) ----------
if ActiveGameModule and ActiveGameCfg then
    local gameTabTitle = ResolveGameTabTitle(ActiveGameId, ActiveGameModule)
    local GameTab = Window:AddTab(gameTabTitle)
    if ActiveGameModule.BuildUI then
        ActiveGameModule.BuildUI(GameTab, ActiveGameCfg)
    end
end

-- ---------- [09.5] Aba: Outros ----------
local OutrosTab = Window:AddTab("Outros")

OutrosTab:New("Title")({ Title = "Controle da Interface" })

OutrosTab:New("Button")({
    Title = "Salvar Config Agora",
    Description = "Salva em " .. CONFIG_FILE,
    Callback = function()
        local ok = SaveConfigNow()
        SafeNotify({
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
        IsLoadingConfig = true
        Settings.ESPEnabled = false
        Settings.AimAssistEnabled = false
        Settings.AimAssistActive = false
        Settings.AimAssistMode = "Hold"
        Settings.VisibleOnly = false
        Settings.ShowFOVCircle = false
        Settings.AimPart = "Head"
        Settings.AimKey = Enum.UserInputType.MouseButton2
        Settings.FOVRadius = 200
        Settings.MaxRange = 500
        Settings.SnapFactor = 0.6
        Settings.HitboxEnabled = false
        Settings.HitboxVisuals = false
        Settings.HitboxPart = "HumanoidRootPart"
        Settings.HitboxSize = 12
        Settings.HitboxColorMode = "Custom"
        Settings.HitboxColor = Color3.fromRGB(110, 225, 255)
        hitboxRgb.R, hitboxRgb.G, hitboxRgb.B = 110, 225, 255

        if ActiveGameModule and ActiveGameCfg then
            Settings.GameConfigs[tostring(ActiveGameId)] = {}
            ActiveGameCfg = EnsureGameConfig(tostring(ActiveGameId))
            if ActiveGameModule.OnInit then
                ActiveGameModule.OnInit(ActiveGameCfg)
            end
            if ActiveGameModule.OnReset then
                ActiveGameModule.OnReset(ActiveGameCfg)
            end
        end

        Settings.TeamWhitelist = {}
        for _, team in ipairs(Teams:GetTeams()) do
            if team ~= LocalPlayer.Team then
                Settings.TeamWhitelist[team] = true
            end
        end
        IsLoadingConfig = false

        ClearAllHitboxes()
        for player in pairs(ESPDrawings) do
            RemovePlayerESP(player)
        end
        ClearAllPVPIndicators()
        SaveConfigNow()

        SafeNotify({
            Title = "Config",
            Description = "Padrões restaurados (reabra o script para sincronizar sliders/toggles).",
            Duration = 3.5,
            Type = "Info",
        })
    end,
})

OutrosTab:New("Button")({
    Title = "Exit",
    Description = "Fecha a janela e restaura ESP, FOV, Hitbox e conexões",
    Callback = function()
        UnloadScript()
    end,
})

Window:SetTab("Main")
Window:SetTheme("Dark")

-- =========================================================================
-- [10] LOOPS E EVENTOS (RenderStepped / InputBegan)
-- =========================================================================

table.insert(ScriptConnections, RunService.RenderStepped:Connect(function()
    if IsUnloaded then
        return
    end

    UpdateAllPlayerESP()
    UpdateFOVCircle()
    UpdateAimAssist()
    UpdateAllHitboxes()

    if ActiveGameModule and ActiveGameModule.OnRender then
        ActiveGameModule.OnRender(ActiveGameCfg)
    end
end))

table.insert(ScriptConnections, UserInputService.InputBegan:Connect(function(input, gameProcessed)
    if IsUnloaded or gameProcessed then
        return
    end

    if Settings.AimAssistEnabled and Settings.AimAssistMode == "Toggle" then
        local pressedConfiguredKey
        if Settings.AimKey.EnumType == Enum.UserInputType then
            pressedConfiguredKey = input.UserInputType == Settings.AimKey
        else
            pressedConfiguredKey = input.KeyCode == Settings.AimKey
        end

        if pressedConfiguredKey then
            Settings.AimAssistActive = not Settings.AimAssistActive
            if not Settings.AimAssistActive then
                LockedAimTarget = nil
            end

            SafeNotify({
                Title = "Assist Toggle",
                Description = Settings.AimAssistActive and "Locked ON" or "Locked OFF",
                Duration = 2,
                Type = Settings.AimAssistActive and "Success" or "Info",
            })
        end
    end
end))

-- =========================================================================
-- [11] UNLOAD E BOTÕES DA TOPBAR (- = Pílula | X = Unload)
-- =========================================================================

UnloadScript = function()
    if IsUnloaded then
        return
    end

    if PendingSaveThread then
        task.cancel(PendingSaveThread)
        PendingSaveThread = nil
    end
    SaveConfigNow()

    IsUnloaded = true
    Settings.ESPEnabled = false
    Settings.AimAssistEnabled = false
    Settings.AimAssistActive = false
    Settings.ShowFOVCircle = false
    Settings.HitboxEnabled = false
    Settings.HitboxVisuals = false
    LockedAimTarget = nil

    if ActiveGameModule and ActiveGameModule.OnUnload then
        ActiveGameModule.OnUnload()
    end

    for _, connection in ipairs(ScriptConnections) do
        if connection and connection.Connected then
            connection:Disconnect()
        end
    end
    table.clear(ScriptConnections)

    ClearAllHitboxes()
    if HitboxVisualFolder then
        pcall(function()
            HitboxVisualFolder:Destroy()
        end)
        HitboxVisualFolder = nil
    end

    for player in pairs(ESPDrawings) do
        RemovePlayerESP(player)
    end

    ClearAllPVPIndicators()

    if FOVCircle then
        pcall(function()
            FOVCircle:Remove()
        end)
        FOVCircle = nil
    end

    if Window then
        pcall(function()
            Window:Destroy()
        end)
        Window = nil
    end
end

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

    if not (minimizeBtn and closeBtn) then
        return
    end

    -- 1. Salva a função original do Close (pílula) antes de desativar a conexão dele.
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

        -- 2. Desativa a função original do Minimize (barra fina).
        local okMin, minConns = pcall(getconnections, minimizeBtn.MouseButton1Click)
        if okMin and type(minConns) == "table" then
            for _, conn in ipairs(minConns) do
                pcall(function() conn:Disable() end)
            end
        end
    end

    -- 3. Minimize (-) chama apenas a pílula nativa.
    table.insert(ScriptConnections, minimizeBtn.MouseButton1Click:Connect(function()
        if IsUnloaded then return end
        for _, fn in ipairs(nativePillFunctions) do
            pcall(fn)
        end
    end))

    -- 4. Close (X) chama apenas o unload completo.
    table.insert(ScriptConnections, closeBtn.MouseButton1Click:Connect(function()
        UnloadScript()
    end))
end

HookModalTopbarButtons()

SafeNotify({
    Title = "Universal Tools " .. UniversalToolsVersion,
    Description = HasSavedConfig and "Config carregada automaticamente." or "X faz unload | - recolhe na pílula",
    Duration = 4,
    Type = "Info",
})
