--[[
    SPECTRES BLADE v9.1 - Forsaken Killer AI
    Strictly Modular Architecture
    Loop Confidence System - Pathway History Analysis
    Full Syntax Verified
]]

-- ================================================
-- SERVICES
-- ================================================
local Players            = game:GetService("Players")
local RunService         = game:GetService("RunService")
local PathfindingService = game:GetService("PathfindingService")
local CoreGui            = game:GetService("CoreGui")
local TweenService       = game:GetService("TweenService")
local UserInputService   = game:GetService("UserInputService")
local Workspace          = game:GetService("Workspace")
local VIM                = game:GetService("VirtualInputManager")
local LocalPlayer        = Players.LocalPlayer

-- ================================================
-- CLEANUP
-- ================================================
for _, n in ipairs({"SpectresBlade", "SB_Reappear"}) do
    local o = CoreGui:FindFirstChild(n)
    if o then o:Destroy() end
end

local IsMobile = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

-- ================================================
-- SAFE WRAPPERS
-- ================================================
local function SafeCall(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then warn("[SB9] " .. tostring(err)) end
end

local function SafeGet(fn)
    local ok, v = pcall(fn)
    return ok and v or nil
end

local function Dist(a, b)
    return SafeGet(function() return (a - b).Magnitude end) or 9999
end

local function Jitter(mn, mx)
    return math.random() * ((mx or 0.07) - (mn or 0.02)) + (mn or 0.02)
end

-- ================================================
-- WIKI-ACCURATE KILLER SPEEDS
-- ================================================
local KillerSpeeds = {
    Slasher     = { walk = 9,    sprint = 28    },
    C00lkidd    = { walk = 7.5,  sprint = 28    },
    JohnDoe     = { walk = 10,   sprint = 27.25 },
    ["1x1x1x1"] = { walk = 8,    sprint = 26.75 },
    Noli        = { walk = 7,    sprint = 26    },
    Guest666    = { walk = 9,    sprint = 28.5  },
    Nosferatu   = { walk = 7.25, sprint = 27.5  },
}

-- ================================================
-- CONFIG
-- ================================================
local CONFIG = {
    STAMINA_STOP         = 22,
    STAMINA_RESUME       = 82,
    STAMINA_MAX          = 110,
    STAMINA_DRAIN        = 9.5,
    STAMINA_REGEN        = 21,

    ATTACK_RANGE         = 7.2,
    DODGE_RANGE          = 15,
    DODGE_RETREAT        = 14,
    DODGE_CD             = 2.0,

    BRAIN_INTERVAL       = 0.8,
    PATH_COOLDOWN        = 0.6,
    PATH_TARGET_MOVED    = 6,
    PATH_STUCK_TIME      = 2.2,
    WAYPOINT_REACH       = 2.6,
    TASK_RANGE           = 45,
    SWITCH_DELAY         = 4.0,

    -- Loop confidence system
    LOOP_SAMPLE_INTERVAL = 0.4,   -- seconds between position samples
    LOOP_MAX_SAMPLES     = 48,    -- how many samples to keep
    LOOP_REVISIT_DIST    = 10,    -- studs: within this = revisit
    LOOP_CONFIRM_SCORE   = 65,    -- confidence score to confirm looping (0-100)
    LOOP_BUILD_RATE      = 14,    -- confidence gained per second when pattern found
    LOOP_DECAY_RATE      = 10,    -- confidence lost per second when no pattern
    LOOP_REGION_MAX      = 28,    -- max region radius to still count as looping
    LOOP_DIST_STABLE_TOL = 6,     -- studs: distance change below this = stable chase
    LOOP_ESCAPE_DIST     = 12,    -- studs gained by target in 1s = escaping, decay fast
    LOOP_RESET_ON_ESCAPE = true,

    M1_CD                = 0.44,
    PUNISH_WINDOW        = 1.8,

    TRAP_COUNT_TARGET    = 3,
    TRAP_PREDICT_TIME    = 1.8,
    TRAP_MIN_SPACING     = 8,

    MAP_MIN   = Vector3.new(-2000, -500, -2000),
    MAP_MAX   = Vector3.new( 2000,  1000,  2000),
    LOBBY_MIN = Vector3.new(-400,   -50,  -400),
    LOBBY_MAX = Vector3.new( 400,    200,   400),
}

-- ================================================
-- SHARED STATE
-- Only channel between systems
-- ================================================
local State = {
    enabled          = false,
    forceKiller      = false,

    isKiller         = false,
    isSurvivor       = false,
    roundActive      = false,
    killerName       = "Slasher",

    mainTarget       = nil,
    targetPos        = nil,
    targetHP         = 100,
    targetMoving     = false,
    targetDist       = 9999,

    waypoints        = nil,
    waypointIndex    = 1,
    pathDest         = nil,
    pathBlocked      = false,
    shouldRepath     = false,

    isMoving         = false,
    currentSpeed     = 16,
    exhausted        = false,
    stamina          = 110,

    inAttackRange    = false,
    lastM1           = 0,

    abilityCooldowns = {},
    trapPhase        = "IDLE",
    trapsPlaced      = 0,
    trapPositions    = {},

    dodging          = false,
    dodgeDir         = nil,
    lastDodge        = 0,
    threatPos        = nil,

    punishWindow     = false,
    punishTimer      = 0,

    brainMode        = "IDLE",

    -- Loop confidence (written by LoopTracker, read by Brain)
    loopConfidence   = 0,
    loopConfirmed    = false,
    loopCenter       = nil,

    lastBrainTick    = 0,

    scanDone         = false,
    scanField        = nil,
    scanLoc          = nil,
    scanVal          = nil,

    pathParts        = {},
}

-- ================================================
-- HELPERS
-- ================================================
local function GetChar()
    return SafeGet(function() return LocalPlayer.Character end)
end

local function GetMyHRP()
    local c = GetChar()
    return c and SafeGet(function() return c:FindFirstChild("HumanoidRootPart") end)
end

local function GetMyHum()
    local c = GetChar()
    return c and SafeGet(function() return c:FindFirstChildOfClass("Humanoid") end)
end

local function GetHRP(p)
    return SafeGet(function()
        return p and p.Character and p.Character:FindFirstChild("HumanoidRootPart")
    end)
end

local function GetHum(p)
    return SafeGet(function()
        return p and p.Character and p.Character:FindFirstChildOfClass("Humanoid")
    end)
end

local function GetHP(p)
    local h = GetHum(p)
    return h and (SafeGet(function() return h.Health end) or 0) or 0
end

local function GetMaxHP(p)
    local h = GetHum(p)
    return h and (SafeGet(function() return h.MaxHealth end) or 100) or 100
end

local function IsValid(p)
    if not p then return false end
    return SafeGet(function()
        return p.Parent ~= nil
           and p.Character ~= nil
           and GetHP(p) > 0
           and GetHRP(p) ~= nil
    end) or false
end

local function InLobby(pos)
    local mn, mx = CONFIG.LOBBY_MIN, CONFIG.LOBBY_MAX
    return pos.X > mn.X and pos.X < mx.X
       and pos.Y > mn.Y and pos.Y < mx.Y
       and pos.Z > mn.Z and pos.Z < mx.Z
end

local function InMap(pos)
    local mn, mx = CONFIG.MAP_MIN, CONFIG.MAP_MAX
    return pos.X > mn.X and pos.X < mx.X
       and pos.Y > mn.Y and pos.Y < mx.Y
       and pos.Z > mn.Z and pos.Z < mx.Z
end

local function LineOfSight(from, to)
    local rp = RaycastParams.new()
    rp.FilterDescendantsInstances = {GetChar()}
    rp.FilterType = Enum.RaycastFilterType.Exclude
    local dir = to - from
    local result = SafeGet(function()
        return Workspace:Raycast(from, dir.Unit * math.min(dir.Magnitude, 60), rp)
    end)
    return result == nil
end

local function GetSurvivors()
    local list = {}
    for _, p in ipairs(Players:GetPlayers()) do
        if p == LocalPlayer then continue end
        if not IsValid(p) then continue end
        local hrp = GetHRP(p)
        if not hrp then continue end
        local pos = hrp.Position
        if not InMap(pos) or InLobby(pos) then continue end
        table.insert(list, p)
    end
    return list
end

local function GetSpeed()
    return KillerSpeeds[State.killerName] or {walk = 9, sprint = 28}
end

-- ================================================
-- KILLER PROFILES
-- decideAbility has NO self parameter
-- ================================================
local KillerProfiles = {

    Slasher = {
        abilities = {
            {name = "GashingWound", key = Enum.KeyCode.Q, cd = 10},
            {name = "Behead",       key = Enum.KeyCode.E, cd = 14},
            {name = "RagingPace",   key = Enum.KeyCode.R, cd = 25},
        },
        m1range  = 7.5,
        punish   = "GashingWound",
        taskHit  = "GashingWound",
        loopResp = "CUT",
        decideAbility = function(dist, hp, stam, punishWindow)
            if stam < 38 and (tick() - (State.abilityCooldowns["RagingPace"] or 0)) >= 25 then
                return "RagingPace"
            end
            if dist > 28 and stam < 65 and (tick() - (State.abilityCooldowns["RagingPace"] or 0)) >= 25 then
                return "RagingPace"
            end
            if punishWindow and dist < 9 then return "Behead" end
            if dist < 9 and hp < 55 then return "Behead" end
            if dist < 8.5 then return "GashingWound" end
            return nil
        end,
    },

    C00lkidd = {
        abilities = {
            {name = "CorruptNature",     key = Enum.KeyCode.Q, cd = 8},
            {name = "WalkspeedOverride", key = Enum.KeyCode.E, cd = 15},
            {name = "PizzaDelivery",     key = Enum.KeyCode.R, cd = 20},
        },
        m1range  = 6.2,
        punish   = "WalkspeedOverride",
        taskHit  = "PizzaDelivery",
        loopResp = "ZONE",
        decideAbility = function(dist, hp, stam, punishWindow)
            if dist > 16 and (tick() - (State.abilityCooldowns["CorruptNature"] or 0)) >= 8 then
                return "CorruptNature"
            end
            if stam < 40 and (tick() - (State.abilityCooldowns["WalkspeedOverride"] or 0)) >= 15 then
                return "WalkspeedOverride"
            end
            if dist < 30 and dist > 7 and (tick() - (State.abilityCooldowns["PizzaDelivery"] or 0)) >= 20 then
                return "PizzaDelivery"
            end
            return nil
        end,
    },

    JohnDoe = {
        abilities = {
            {name = "DigitalFootprint", key = Enum.KeyCode.Q, cd = 10},
            {name = "CorruptEnergy",    key = Enum.KeyCode.E, cd = 18},
            {name = "Error404",         key = Enum.KeyCode.R, cd = 28},
        },
        m1range  = 7,
        punish   = "CorruptEnergy",
        taskHit  = "CorruptEnergy",
        loopResp = "TRAP",
        -- DigitalFootprint handled exclusively by TrapSystem
        decideAbility = function(dist, hp, stam, punishWindow)
            if dist < 20 and (tick() - (State.abilityCooldowns["CorruptEnergy"] or 0)) >= 18 then
                return "CorruptEnergy"
            end
            if dist > 20 and (tick() - (State.abilityCooldowns["Error404"] or 0)) >= 28 then
                return "Error404"
            end
            return nil
        end,
    },

    ["1x1x1x1"] = {
        abilities = {
            {name = "MassInfection", key = Enum.KeyCode.Q, cd = 12},
            {name = "Entanglement",  key = Enum.KeyCode.E, cd = 16},
            {name = "UnstableEye",   key = Enum.KeyCode.R, cd = 22},
            {name = "Corruption",    key = Enum.KeyCode.F, cd = 30},
        },
        m1range  = 7,
        punish   = "Entanglement",
        taskHit  = "MassInfection",
        loopResp = "PROJECTILE",
        decideAbility = function(dist, hp, stam, punishWindow)
            if dist > 25 and (tick() - (State.abilityCooldowns["UnstableEye"] or 0)) >= 22 then
                return "UnstableEye"
            end
            if dist > 13 and (tick() - (State.abilityCooldowns["MassInfection"] or 0)) >= 12 then
                return "MassInfection"
            end
            if dist < 17 and (tick() - (State.abilityCooldowns["Entanglement"] or 0)) >= 16 then
                return "Entanglement"
            end
            if dist < 22 and (tick() - (State.abilityCooldowns["Corruption"] or 0)) >= 30 then
                return "Corruption"
            end
            return nil
        end,
    },

    Noli = {
        abilities = {
            {name = "Stab",      key = Enum.KeyCode.Q, cd = 8},
            {name = "VoidRush",  key = Enum.KeyCode.E, cd = 20},
            {name = "Observant", key = Enum.KeyCode.R, cd = 18},
        },
        m1range  = 6.5,
        punish   = "Stab",
        taskHit  = "VoidRush",
        loopResp = "VOID",
        decideAbility = function(dist, hp, stam, punishWindow)
            if dist > 18 and (tick() - (State.abilityCooldowns["VoidRush"] or 0)) >= 20 then
                return "VoidRush"
            end
            if dist > 36 and (tick() - (State.abilityCooldowns["Observant"] or 0)) >= 18 then
                return "Observant"
            end
            if dist < 8 and (tick() - (State.abilityCooldowns["Stab"] or 0)) >= 8 then
                return "Stab"
            end
            return nil
        end,
    },

    Guest666 = {
        abilities = {
            {name = "Hemorrhage",     key = Enum.KeyCode.Q, cd = 8},
            {name = "DemonicPursuit", key = Enum.KeyCode.E, cd = 12},
            {name = "InfernalCry",    key = Enum.KeyCode.R, cd = 35},
        },
        m1range  = 7,
        punish   = "Hemorrhage",
        taskHit  = "Hemorrhage",
        loopResp = "BLEED",
        decideAbility = function(dist, hp, stam, punishWindow)
            if dist < 14 and (tick() - (State.abilityCooldowns["Hemorrhage"] or 0)) >= 8 then
                return "Hemorrhage"
            end
            if (stam < 46 or dist > 20) and (tick() - (State.abilityCooldowns["DemonicPursuit"] or 0)) >= 12 then
                return "DemonicPursuit"
            end
            if dist < 42 and (tick() - (State.abilityCooldowns["InfernalCry"] or 0)) >= 35 then
                return "InfernalCry"
            end
            return nil
        end,
    },

    Nosferatu = {
        abilities = {
            {name = "Bloodhook",    key = Enum.KeyCode.Q, cd = 10},
            {name = "Ascension",    key = Enum.KeyCode.E, cd = 18},
            {name = "Dive",         key = Enum.KeyCode.R, cd = 14},
            {name = "TerrorShriek", key = Enum.KeyCode.F, cd = 22},
        },
        m1range  = 7.5,
        punish   = "TerrorShriek",
        taskHit  = "TerrorShriek",
        loopResp = "DIVE",
        decideAbility = function(dist, hp, stam, punishWindow)
            if dist > 13 and dist < 28 and (tick() - (State.abilityCooldowns["Bloodhook"] or 0)) >= 10 then
                return "Bloodhook"
            end
            if dist > 16 and (tick() - (State.abilityCooldowns["Dive"] or 0)) >= 14 then
                local myHRP = GetMyHRP()
                local tHRP  = State.mainTarget and GetHRP(State.mainTarget)
                if myHRP and tHRP and LineOfSight(myHRP.Position, tHRP.Position) then
                    return "Dive"
                end
            end
            if stam < 36 and (tick() - (State.abilityCooldowns["Ascension"] or 0)) >= 18 then
                return "Ascension"
            end
            if dist < 17 and (tick() - (State.abilityCooldowns["TerrorShriek"] or 0)) >= 22 then
                return "TerrorShriek"
            end
            return nil
        end,
    },
}

-- ================================================
-- PATH VISUALIZER
-- ================================================
local function ClearPathViz()
    for _, p in ipairs(State.pathParts) do
        if p and p.Parent then SafeCall(function() p:Destroy() end) end
    end
    State.pathParts = {}
end

local function DrawPathViz(wps)
    ClearPathViz()
    if not wps then return end
    local prev = nil
    for _, wp in ipairs(wps) do
        SafeCall(function()
            local dot = Instance.new("Part")
            dot.Size        = Vector3.new(0.22, 0.22, 0.22)
            dot.CFrame      = CFrame.new(wp.Position)
            dot.Anchored    = true
            dot.CanCollide  = false
            dot.CanQuery    = false
            dot.CanTouch    = false
            dot.CastShadow  = false
            dot.Material    = Enum.Material.Neon
            dot.Color       = Color3.fromRGB(180, 0, 255)
            dot.Parent      = Workspace
            table.insert(State.pathParts, dot)
            if prev then
                local d = Dist(wp.Position, prev)
                if d > 0.4 then
                    local ln = Instance.new("Part")
                    ln.Size       = Vector3.new(0.06, 0.06, d)
                    ln.CFrame     = CFrame.new((wp.Position + prev) / 2, wp.Position)
                    ln.Anchored   = true
                    ln.CanCollide = false
                    ln.CanQuery   = false
                    ln.CanTouch   = false
                    ln.CastShadow = false
                    ln.Material   = Enum.Material.Neon
                    ln.Color      = Color3.fromRGB(90, 0, 190)
                    ln.Parent     = Workspace
                    table.insert(State.pathParts, ln)
                end
            end
            prev = wp.Position
        end)
    end
end

-- ================================================
-- LOOP TRACKER
-- Pathway history confidence system.
-- Samples target position on interval, analyses
-- patterns over time, builds/decays confidence.
-- Does NOT trigger on single turns or escapes.
-- ================================================
local LoopTracker = {
    samples      = {},      -- {pos=Vector3, time=number}
    lastSample   = 0,
    lastUpdate   = 0,
    -- Snapshot of killer-to-target distance for efficiency check
    distSnapshot      = nil,
    distSnapshotTime  = 0,
    distSnapshotInterval = 1.5,
}

function LoopTracker:Reset()
    self.samples         = {}
    self.lastSample      = 0
    self.distSnapshot    = nil
    self.distSnapshotTime = 0
    State.loopConfidence = 0
    State.loopConfirmed  = false
    State.loopCenter     = nil
end

function LoopTracker:Sample(targetPos)
    local now = tick()
    if (now - self.lastSample) < CONFIG.LOOP_SAMPLE_INTERVAL then return end
    self.lastSample = now
    table.insert(self.samples, {pos = targetPos, time = now})
    if #self.samples > CONFIG.LOOP_MAX_SAMPLES then
        table.remove(self.samples, 1)
    end
end

-- Returns 0.0-1.0: fraction of recent samples that revisit earlier positions
function LoopTracker:RevisitRatio()
    local count = #self.samples
    if count < 8 then return 0 end
    local revisits = 0
    -- Compare second half of history against first half
    local halfLen  = math.floor(count / 2)
    local firstHalf = {}
    for i = 1, halfLen do
        table.insert(firstHalf, self.samples[i].pos)
    end
    for i = halfLen + 1, count do
        local pos = self.samples[i].pos
        for _, earlier in ipairs(firstHalf) do
            if Dist(pos, earlier) < CONFIG.LOOP_REVISIT_DIST then
                revisits += 1
                break
            end
        end
    end
    return revisits / math.max(count - halfLen, 1)
end

-- Returns radius of the region the target has occupied recently
function LoopTracker:RegionRadius()
    local count = #self.samples
    if count < 4 then return 9999 end
    local center = Vector3.new(0, 0, 0)
    for _, s in ipairs(self.samples) do
        center = center + s.pos
    end
    center = center / count
    local maxDist = 0
    for _, s in ipairs(self.samples) do
        local d = Dist(s.pos, center)
        if d > maxDist then maxDist = d end
    end
    return maxDist, center
end

-- Returns true if chase efficiency is stalled:
-- killer is NOT closing the gap despite being nearby
function LoopTracker:ChaseStalled(killerPos, targetPos)
    local now      = tick()
    local currDist = Dist(killerPos, targetPos)

    -- Take a new snapshot periodically
    if not self.distSnapshot
    or (now - self.distSnapshotTime) >= self.distSnapshotInterval then
        self.distSnapshot     = currDist
        self.distSnapshotTime = now
        return false
    end

    local change = self.distSnapshot - currDist  -- positive = killer closing in
    -- Target is actively escaping if distance grew by ESCAPE_DIST
    if change < -CONFIG.LOOP_ESCAPE_DIST then
        return false  -- target escaping, not looping
    end

    -- Chase stalled: distance is stable and target is nearby
    local stable = math.abs(change) < CONFIG.LOOP_DIST_STABLE_TOL
    return stable and currDist < 40
end

-- Returns true if target is actively gaining distance (escaping)
function LoopTracker:TargetEscaping(killerPos, targetPos)
    local now      = tick()
    local currDist = Dist(killerPos, targetPos)
    if not self.distSnapshot then return false end
    local change = currDist - self.distSnapshot   -- positive = target gaining dist
    return change > CONFIG.LOOP_ESCAPE_DIST
end

-- Main update: builds or decays confidence, sets State.loopConfidence
function LoopTracker:Update(dt)
    if not State.mainTarget then
        self:Reset()
        return
    end

    local tHRP  = GetHRP(State.mainTarget)
    local myHRP = GetMyHRP()
    if not tHRP or not myHRP then return end

    local targetPos = tHRP.Position
    local killerPos = myHRP.Position

    -- Only analyse during active chase
    if State.brainMode ~= "CHASE" and State.brainMode ~= "LOOP" then
        -- Decay confidence passively when not chasing
        State.loopConfidence = math.max(0,
            State.loopConfidence - CONFIG.LOOP_DECAY_RATE * dt)
        if State.loopConfidence < CONFIG.LOOP_CONFIRM_SCORE then
            State.loopConfirmed = false
        end
        return
    end

    -- Sample position
    self:Sample(targetPos)

    -- Not enough data yet: direct pursuit only
    if #self.samples < 12 then
        State.loopConfidence = math.max(0,
            State.loopConfidence - CONFIG.LOOP_DECAY_RATE * dt)
        State.loopConfirmed  = false
        return
    end

    -- Check if target is escaping: decay fast and reset
    if self:TargetEscaping(killerPos, targetPos) then
        if CONFIG.LOOP_RESET_ON_ESCAPE then
            State.loopConfidence = math.max(0,
                State.loopConfidence - CONFIG.LOOP_DECAY_RATE * 2.5 * dt)
        end
        State.loopConfirmed = false
        return
    end

    -- Compute analysis factors
    local revisitRatio          = self:RevisitRatio()
    local regionRadius, center  = self:RegionRadius()
    local stalled               = self:ChaseStalled(killerPos, targetPos)

    -- Determine build or decay this frame
    local buildScore  = 0

    -- Factor 1: high revisit ratio
    if revisitRatio > 0.45 then
        buildScore = buildScore + CONFIG.LOOP_BUILD_RATE * 0.45
    elseif revisitRatio > 0.30 then
        buildScore = buildScore + CONFIG.LOOP_BUILD_RATE * 0.20
    end

    -- Factor 2: tight region
    if regionRadius < CONFIG.LOOP_REGION_MAX then
        buildScore = buildScore + CONFIG.LOOP_BUILD_RATE * 0.35
    elseif regionRadius < CONFIG.LOOP_REGION_MAX * 1.5 then
        buildScore = buildScore + CONFIG.LOOP_BUILD_RATE * 0.10
    end

    -- Factor 3: chase stalled
    if stalled then
        buildScore = buildScore + CONFIG.LOOP_BUILD_RATE * 0.20
    end

    -- Apply build or decay
    if buildScore > 0 then
        State.loopConfidence = math.min(100,
            State.loopConfidence + buildScore * dt)
    else
        State.loopConfidence = math.max(0,
            State.loopConfidence - CONFIG.LOOP_DECAY_RATE * dt)
    end

    -- Update confirmed flag
    if State.loopConfidence >= CONFIG.LOOP_CONFIRM_SCORE then
        State.loopConfirmed = true
        -- Store centroid for movement system to cut toward
        if center then State.loopCenter = center end
    elseif State.loopConfidence < CONFIG.LOOP_CONFIRM_SCORE * 0.7 then
        -- Only un-confirm when confidence drops well below threshold
        State.loopConfirmed = false
    end
end

-- ================================================
-- SYSTEM 1: ROLE DETECTION SYSTEM
-- ================================================
local RoleSystem = {}

function RoleSystem:Scan()
    local char = GetChar()
    local pgui = LocalPlayer:FindFirstChild("PlayerGui")
    if not char then return end

    local kw = {
        "killer", "slasher", "jason", "c00lkidd", "johndoe",
        "1x1x1x1", "noli", "guest666", "nosferatu",
    }

    local function tryObj(obj, loc)
        local ok, v = pcall(function() return obj.Value end)
        if not ok or v == nil then return false end
        local n  = obj.Name:lower()
        local vs = tostring(v):lower()
        local isRole = n:find("role") or n:find("iskiller")
            or n:find("team") or n:find("playerrole")
        if isRole then
            for _, k in ipairs(kw) do
                if vs:find(k, 1, true) then
                    State.scanField = obj.Name
                    State.scanLoc   = loc
                    State.scanVal   = tostring(v)
                    State.scanDone  = true
                    print("[SB9] Found: [" .. loc .. "] " .. obj.Name .. " = " .. tostring(v))
                    return true
                end
            end
            if vs == "true" and n:find("iskiller") then
                State.scanField = obj.Name
                State.scanLoc   = loc
                State.scanVal   = "true"
                State.scanDone  = true
                print("[SB9] Found bool killer: " .. obj.Name)
                return true
            end
        end
        return false
    end

    print("[SB9] === ROLE SCAN ===")

    for _, obj in ipairs(LocalPlayer:GetChildren()) do
        if tryObj(obj, "Player") then return end
    end

    local safeChar = GetChar()
    if safeChar then
        for _, obj in ipairs(safeChar:GetChildren()) do
            if tryObj(obj, "Character") then return end
        end
    end

    if pgui then
        for _, obj in ipairs(pgui:GetChildren()) do
            if obj.Name:lower():find("killer") then
                State.scanField = obj.Name
                State.scanLoc   = "GUI"
                State.scanVal   = "gui_exists"
                State.scanDone  = true
                print("[SB9] Found killer GUI: " .. obj.Name)
                return
            end
        end
    end

    print("[SB9] Not found. All values:")
    for _, obj in ipairs(LocalPlayer:GetChildren()) do
        local ok, v = pcall(function() return obj.Value end)
        if ok and v ~= nil then
            print("  [P] " .. obj.Name .. " = " .. tostring(v))
        end
    end

    local debugChar = GetChar()
    if debugChar then
        for _, obj in ipairs(debugChar:GetChildren()) do
            local ok, v = pcall(function() return obj.Value end)
            if ok and v ~= nil then
                print("  [C] " .. obj.Name .. " = " .. tostring(v))
            end
        end
    end

    if pgui then
        for _, obj in ipairs(pgui:GetChildren()) do
            print("  [G] " .. obj.Name)
        end
    end

    print("[SB9] Use Force Killer if not found.")
end

function RoleSystem:Update()
    if State.forceKiller then
        State.isKiller   = true
        State.isSurvivor = false
    else
        local foundKiller = false

        if State.scanDone and State.scanField then
            local char = GetChar()
            local obj  = nil
            if State.scanLoc == "Player" then
                obj = LocalPlayer:FindFirstChild(State.scanField)
            elseif State.scanLoc == "Character" and char then
                obj = char:FindFirstChild(State.scanField)
            elseif State.scanLoc == "GUI" then
                local pg = LocalPlayer:FindFirstChild("PlayerGui")
                if pg then obj = pg:FindFirstChild(State.scanField, true) end
            end
            if obj then
                if State.scanVal == "gui_exists" then
                    foundKiller = true
                else
                    local ok, v = pcall(function() return obj.Value end)
                    if ok and tostring(v):lower() == State.scanVal:lower() then
                        foundKiller = true
                    end
                end
            end
        end

        if not foundKiller then
            local char = GetChar()
            if char then
                local killerKW = {
                    "slasher","jason","c00lkidd","johndoe","1x1x1x1",
                    "noli","guest666","nosferatu",
                }
                for _, obj in ipairs(char:GetChildren()) do
                    if obj:IsA("Tool") or obj:IsA("LocalScript") or obj:IsA("Script") then
                        local n = obj.Name:lower()
                        for _, k in ipairs(killerKW) do
                            if n:find(k, 1, true) then
                                foundKiller = true
                                break
                            end
                        end
                    end
                    if foundKiller then break end
                end
            end
        end

        if not foundKiller then
            local pg = LocalPlayer:FindFirstChild("PlayerGui")
            if pg then
                for _, obj in ipairs(pg:GetChildren()) do
                    if obj.Name:lower():find("killer") then
                        foundKiller = true
                        break
                    end
                end
            end
        end

        local foundSurvivor = false
        local pg = LocalPlayer:FindFirstChild("PlayerGui")
        if pg then
            for _, obj in ipairs(pg:GetChildren()) do
                if obj.Name:lower():find("survivor") then
                    foundSurvivor = true
                    break
                end
            end
        end

        State.isKiller   = foundKiller
        State.isSurvivor = foundSurvivor and not foundKiller
    end

    -- Killer name
    local char = GetChar()
    if char then
        local function chk(s)
            local n = s:lower()
            if n:find("slasher") or n:find("jason")     then return "Slasher"   end
            if n:find("c00lkidd") or n:find("coolkidd") then return "C00lkidd"  end
            if n:find("johndoe") or n:find("john_doe")  then return "JohnDoe"   end
            if n:find("1x1x1x1")                        then return "1x1x1x1"   end
            if n:find("noli")                            then return "Noli"      end
            if n:find("guest666") or n:find("guest_666") then return "Guest666"  end
            if n:find("nosferatu")                      then return "Nosferatu" end
            return nil
        end
        local r = chk(char.Name)
        if not r then
            for _, obj in ipairs(char:GetChildren()) do
                r = chk(obj.Name)
                if r then break end
            end
        end
        State.killerName = r or State.killerName
    end

    -- Round active
    State.roundActive = false
    for _, p in ipairs(Players:GetPlayers()) do
        if p == LocalPlayer then continue end
        local hrp = GetHRP(p)
        if hrp and InMap(hrp.Position) and not InLobby(hrp.Position) then
            State.roundActive = true
            break
        end
    end
end

-- ================================================
-- SYSTEM 2: TARGET SYSTEM
-- ================================================
local TargetSystem       = {}
TargetSystem.switchTimer = 0

function TargetSystem:Score(p)
    local hrp   = GetHRP(p)
    local myHRP = GetMyHRP()
    if not hrp or not myHRP then return 9999 end
    local d     = Dist(hrp.Position, myHRP.Position)
    local ratio = GetMaxHP(p) > 0 and (GetHP(p) / GetMaxHP(p)) or 1
    local los   = LineOfSight(myHRP.Position, hrp.Position) and 0 or 20
    return (ratio * 75) + (d * 0.18) + los
end

function TargetSystem:Update()
    local survivors = GetSurvivors()

    local mainValid = IsValid(State.mainTarget) and GetHRP(State.mainTarget) ~= nil
    if not mainValid then
        local best, bs = nil, 9999
        for _, p in ipairs(survivors) do
            local s = self:Score(p)
            if s < bs then bs = s best = p end
        end
        State.mainTarget         = best
        TargetSystem.switchTimer = tick()
        LoopTracker:Reset()
    end

    if State.mainTarget and #survivors > 1 then
        local now = tick()
        if (now - TargetSystem.switchTimer) > CONFIG.SWITCH_DELAY then
            local currentScore = self:Score(State.mainTarget)
            local best, bs     = State.mainTarget, currentScore
            for _, p in ipairs(survivors) do
                if p == State.mainTarget then continue end
                local s = self:Score(p)
                if s < (currentScore - 20) and s < bs then
                    bs   = s
                    best = p
                end
            end
            if best ~= State.mainTarget then
                State.mainTarget         = best
                TargetSystem.switchTimer = now
                LoopTracker:Reset()
            end
        end
    end

    if State.mainTarget then
        local hrp   = GetHRP(State.mainTarget)
        local hum   = GetHum(State.mainTarget)
        local myHRP = GetMyHRP()
        if hrp then
            State.targetPos  = hrp.Position
            State.targetHP   = GetHP(State.mainTarget)
            State.targetDist = myHRP and Dist(hrp.Position, myHRP.Position) or 9999
            if hum then
                local ws           = SafeGet(function() return hum.WalkSpeed end) or 16
                State.targetMoving = ws > 3.5
            end
        end
    else
        State.targetPos    = nil
        State.targetDist   = 9999
        State.targetMoving = false
    end
end

-- ================================================
-- SYSTEM 3: BRAIN SYSTEM
-- Runs on fixed 0.8s interval
-- ================================================
local BrainSystem = {}

function BrainSystem:Update()
    local now = tick()
    if (now - State.lastBrainTick) < CONFIG.BRAIN_INTERVAL then return end
    State.lastBrainTick = now

    if not State.enabled or not State.isKiller or not State.roundActive then
        State.brainMode = "IDLE"
        return
    end

    if State.isSurvivor then
        State.brainMode = "IDLE"
        return
    end

    local survivors = GetSurvivors()

    if #survivors == 0 then
        State.brainMode = "PATROL"
        return
    end

    if State.killerName == "JohnDoe"
    and State.trapPhase == "IDLE"
    and State.trapsPlaced < CONFIG.TRAP_COUNT_TARGET then
        State.brainMode = "TRAP_PHASE"
        return
    end

    -- Loop confirmed by LoopTracker confidence system
    if State.loopConfirmed then
        State.brainMode = "LOOP"
        return
    end

    -- Default: direct pursuit
    State.brainMode = "CHASE"

    if State.mainTarget and State.waypoints then
        local myHRP = GetMyHRP()
        if myHRP and State.pathDest then
            local destMoved = State.targetPos
                and Dist(State.pathDest, State.targetPos) > CONFIG.PATH_TARGET_MOVED
            if destMoved then
                State.shouldRepath = true
            end
        end
    end
end

-- ================================================
-- SYSTEM 4: PATHFINDING SYSTEM
-- ================================================
local PathSystem         = {}
PathSystem.lastCompute   = 0
PathSystem.stuckStart    = nil
PathSystem.patrolDest    = nil
PathSystem.trapDest      = nil

function PathSystem:ShouldRepath()
    local now = tick()
    if (now - self.lastCompute) < CONFIG.PATH_COOLDOWN then return false end
    if not State.waypoints then return true end
    if State.shouldRepath then return true end
    if State.pathBlocked then return true end

    local myHRP = GetMyHRP()
    if myHRP then
        if not self.stuckStart then
            self.stuckStart = {pos = myHRP.Position, time = now}
        else
            local moved = Dist(myHRP.Position, self.stuckStart.pos)
            if moved < 1.0 then
                if (now - self.stuckStart.time) > CONFIG.PATH_STUCK_TIME then
                    self.stuckStart = nil
                    return true
                end
            else
                self.stuckStart = {pos = myHRP.Position, time = now}
            end
        end
    end

    return false
end

function PathSystem:Compute(dest)
    local myHRP = GetMyHRP()
    if not myHRP or not dest then return end

    local path = PathfindingService:CreatePath({
        AgentHeight     = 5,
        AgentRadius     = 2,
        AgentCanJump    = true,
        AgentCanClimb   = true,
        WaypointSpacing = 3,
        Costs           = {Water = 1000},
    })

    local ok = pcall(function() path:ComputeAsync(myHRP.Position, dest) end)
    if ok and path.Status == Enum.PathStatus.Success then
        State.waypoints     = path:GetWaypoints()
        State.waypointIndex = 1
        State.pathDest      = dest
        State.pathBlocked   = false
        State.shouldRepath  = false
        self.lastCompute    = tick()
        DrawPathViz(State.waypoints)
    else
        State.pathBlocked = true
        State.waypoints   = nil
        ClearPathViz()
    end
end

function PathSystem:Update()
    if not State.enabled or not State.isKiller then return end
    if State.brainMode == "IDLE" then return end
    if State.dodging then return end

    local dest = nil
    if State.brainMode == "CHASE" then
        dest = State.targetPos
    elseif State.brainMode == "LOOP" then
        -- Cut toward loop centroid
        dest = State.loopCenter or State.targetPos
    elseif State.brainMode == "PATROL" then
        dest = PathSystem.patrolDest
    elseif State.brainMode == "TRAP_PHASE" then
        dest = PathSystem.trapDest
    end

    if dest and self:ShouldRepath() then
        self:Compute(dest)
    end
end

-- ================================================
-- SYSTEM 5: MOVEMENT SYSTEM
-- Runs every RenderStepped. Never blocks.
-- ================================================
local MovementSystem = {}

function MovementSystem:Update(dt)
    if not State.enabled or not State.isKiller then return end
    if not State.roundActive then return end
    if State.dodging then return end
    if State.brainMode == "IDLE" then return end

    local hum   = GetMyHum()
    local myHRP = GetMyHRP()
    if not hum or not myHRP then return end

    local dest = nil
    if State.brainMode == "CHASE" and State.targetPos then
        dest = State.targetPos
    elseif State.brainMode == "LOOP" then
        dest = State.loopCenter or State.targetPos
    elseif State.brainMode == "PATROL" and PathSystem.patrolDest then
        dest = PathSystem.patrolDest
    elseif State.brainMode == "TRAP_PHASE" and PathSystem.trapDest then
        dest = PathSystem.trapDest
    end

    if not dest then return end

    if not State.waypoints or #State.waypoints == 0 then
        hum:MoveTo(dest)
        State.isMoving = true
        return
    end

    local myPos = myHRP.Position

    -- Advance past reached waypoints
    while State.waypointIndex <= #State.waypoints do
        local wp = State.waypoints[State.waypointIndex]
        if not wp then break end
        if Dist(myPos, wp.Position) <= CONFIG.WAYPOINT_REACH then
            State.waypointIndex += 1
        else
            break
        end
    end

    if State.waypointIndex > #State.waypoints then
        State.waypoints     = nil
        State.waypointIndex = 1
        ClearPathViz()
        hum:MoveTo(dest)
        State.isMoving = true
        return
    end

    local wp = State.waypoints[State.waypointIndex]
    if not wp then return end

    if wp.Action == Enum.PathWaypointAction.Jump then
        hum.Jump = true
    end

    local dir = Vector3.new(wp.Position.X, myPos.Y, wp.Position.Z) - myPos
    if dir.Magnitude > 0.5 then
        SafeCall(function()
            myHRP.CFrame = myHRP.CFrame:Lerp(
                CFrame.lookAt(myPos, myPos + dir),
                math.min(dt * 18, 1)
            )
        end)
    end

    hum:MoveTo(wp.Position)
    State.isMoving = true
end

-- ================================================
-- SYSTEM 6: STAMINA SYSTEM
-- ================================================
local StaminaSystem      = {}
StaminaSystem.lastUpdate = tick()

function StaminaSystem:Update(isSprinting)
    local now = tick()
    local dt  = math.min(now - self.lastUpdate, 0.2)
    self.lastUpdate = now

    if isSprinting and not State.exhausted then
        State.stamina = math.max(0, State.stamina - CONFIG.STAMINA_DRAIN * dt)
    else
        State.stamina = math.min(CONFIG.STAMINA_MAX, State.stamina + CONFIG.STAMINA_REGEN * dt)
    end

    SafeCall(function()
        local gui = LocalPlayer.PlayerGui
        local bar = gui:FindFirstChild("StaminaBar", true)
        if bar and bar:IsA("Frame") then
            local real    = bar.Size.X.Scale * CONFIG.STAMINA_MAX
            State.stamina = State.stamina + (real - State.stamina) * 0.25
            return
        end
        local sv = LocalPlayer:FindFirstChild("Stamina", true)
            or LocalPlayer:FindFirstChild("StaminaValue", true)
        if sv and sv:IsA("NumberValue") then
            State.stamina = State.stamina + (sv.Value - State.stamina) * 0.25
        end
    end)

    if State.stamina <= CONFIG.STAMINA_STOP  then State.exhausted = true  end
    if State.stamina >= CONFIG.STAMINA_RESUME then State.exhausted = false end

    local hum = GetMyHum()
    if not hum then return end

    local spd        = GetSpeed()
    local wantSprint = isSprinting and not State.exhausted
    local targetSpd  = wantSprint and spd.sprint or spd.walk
    State.currentSpeed = State.currentSpeed + (targetSpd - State.currentSpeed) * 0.4
    SafeCall(function() hum.WalkSpeed = State.currentSpeed end)
end

-- ================================================
-- SYSTEM 7: COMBAT SYSTEM
-- ================================================
local CombatSystem = {}

function CombatSystem:Update()
    if not State.enabled or not State.isKiller then return end
    if State.brainMode ~= "CHASE" and State.brainMode ~= "LOOP" then return end
    if not State.mainTarget then return end

    local myHRP = GetMyHRP()
    local tHRP  = GetHRP(State.mainTarget)
    if not myHRP or not tHRP then return end

    local dist = Dist(myHRP.Position, tHRP.Position)
    local prof = KillerProfiles[State.killerName]
    if not prof then return end

    State.inAttackRange = dist <= prof.m1range

    local now = tick()
    if State.inAttackRange and (now - State.lastM1) >= CONFIG.M1_CD then
        State.lastM1 = now
        SafeCall(function()
            task.delay(Jitter(0.01, 0.05), function()
                VIM:SendMouseButtonEvent(0, 0, 0, true, game, 0)
                task.delay(0.08, function()
                    VIM:SendMouseButtonEvent(0, 0, 0, false, game, 0)
                end)
            end)
        end)
    end
end

-- ================================================
-- SYSTEM 8: ABILITY SYSTEM
-- ================================================
local AbilitySystem = {}

function AbilitySystem:Fire(name)
    local prof = KillerProfiles[State.killerName]
    if not prof then return false end
    for _, ab in ipairs(prof.abilities) do
        if ab.name == name then
            local last = State.abilityCooldowns[name] or 0
            if (tick() - last) < ab.cd then return false end
            State.abilityCooldowns[name] = tick()
            SafeCall(function()
                task.delay(Jitter(0.02, 0.07), function()
                    VIM:SendKeyEvent(true, ab.key, false, game)
                    task.delay(0.07, function()
                        VIM:SendKeyEvent(false, ab.key, false, game)
                    end)
                end)
            end)
            return true
        end
    end
    return false
end

function AbilitySystem:Update()
    if not State.enabled or not State.isKiller then return end
    if State.brainMode == "IDLE" or State.brainMode == "PATROL" then return end
    if State.dodging then return end

    local prof = KillerProfiles[State.killerName]
    if not prof or not prof.decideAbility then return end

    local ab = prof.decideAbility(
        State.targetDist,
        State.targetHP,
        State.stamina,
        State.punishWindow
    )

    -- DigitalFootprint managed exclusively by TrapSystem
    if ab and ab ~= "DigitalFootprint" then
        self:Fire(ab)
    end

    if State.brainMode == "LOOP" then
        local resp = prof.loopResp or "CUT"
        if resp == "BLEED" then
            self:Fire("Hemorrhage")
        elseif resp == "ZONE" then
            self:Fire("PizzaDelivery")
            self:Fire("CorruptNature")
        elseif resp == "PROJECTILE" then
            self:Fire("UnstableEye")
            self:Fire("MassInfection")
        elseif resp == "VOID" then
            self:Fire("VoidRush")
        elseif resp == "DIVE" then
            local myHRP = GetMyHRP()
            local tHRP  = State.mainTarget and GetHRP(State.mainTarget)
            if myHRP and tHRP and LineOfSight(myHRP.Position, tHRP.Position) then
                self:Fire("Dive")
            end
        elseif resp == "TRAP" then
            self:Fire("DigitalFootprint")
            self:Fire("CorruptEnergy")
        end
    end
end

-- ================================================
-- SYSTEM 9: JOHN DOE TRAP SYSTEM
-- ================================================
local TrapSystem        = {}
TrapSystem.lastTrapTime = 0

function TrapSystem:PredictPosition(target)
    local hrp = GetHRP(target)
    local hum = GetHum(target)
    if not hrp or not hum then return nil end
    local ws        = SafeGet(function() return hum.WalkSpeed end) or 16
    local fwd       = hrp.CFrame.LookVector
    local predicted = hrp.Position + fwd * ws * CONFIG.TRAP_PREDICT_TIME
    predicted = Vector3.new(predicted.X, hrp.Position.Y, predicted.Z)
    return predicted
end

function TrapSystem:IsTrapSpotValid(pos)
    for _, tp in ipairs(State.trapPositions) do
        if Dist(pos, tp) < CONFIG.TRAP_MIN_SPACING then return false end
    end
    return InMap(pos) and not InLobby(pos)
end

function TrapSystem:Update()
    if not State.enabled then return end
    if State.killerName ~= "JohnDoe" then return end
    if State.brainMode ~= "TRAP_PHASE" then return end
    if not State.mainTarget then return end

    local now   = tick()
    local myHRP = GetMyHRP()
    if not myHRP then return end

    if State.trapsPlaced >= CONFIG.TRAP_COUNT_TARGET then
        State.trapPhase     = "DONE"
        State.brainMode     = "CHASE"
        PathSystem.trapDest = nil
        return
    end

    if (now - TrapSystem.lastTrapTime) < 3.5 then return end

    local predicted = self:PredictPosition(State.mainTarget)
    if not predicted then return end

    local trapPos = nil
    if self:IsTrapSpotValid(predicted) then
        trapPos = predicted
    else
        local offsets = {45, 90, 135, 180, 225, 270, 315}
        for _, angle in ipairs(offsets) do
            local rad    = math.rad(angle)
            local offset = Vector3.new(math.cos(rad) * 10, 0, math.sin(rad) * 10)
            local alt    = (State.targetPos or myHRP.Position) + offset
            if self:IsTrapSpotValid(alt) then
                trapPos = alt
                break
            end
        end
    end

    if not trapPos then return end

    local distToTrap = Dist(myHRP.Position, trapPos)
    if distToTrap > 4 then
        PathSystem.trapDest = trapPos
        return
    end

    SafeCall(function()
        local faceDir = trapPos - myHRP.Position
        if faceDir.Magnitude > 0.5 then
            myHRP.CFrame = CFrame.lookAt(myHRP.Position, myHRP.Position + faceDir)
        end
    end)

    local fired = AbilitySystem:Fire("DigitalFootprint")
    if fired then
        State.trapsPlaced += 1
        table.insert(State.trapPositions, trapPos)
        TrapSystem.lastTrapTime = now
        print("[SB9] Trap " .. tostring(State.trapsPlaced) .. "/" .. tostring(CONFIG.TRAP_COUNT_TARGET)
            .. " at (" .. tostring(math.floor(trapPos.X)) .. ", " .. tostring(math.floor(trapPos.Z)) .. ")")
    end
end

-- ================================================
-- SYSTEM 10: REACTIVE DEFENSE SYSTEM
-- ================================================
local DefenseSystem    = {}
DefenseSystem.lastScan = 0

function DefenseSystem:DetectThreat()
    if (tick() - DefenseSystem.lastScan) < 0.1 then return nil, nil end
    DefenseSystem.lastScan = tick()

    if (tick() - State.lastDodge) < CONFIG.DODGE_CD then return nil, nil end

    local myHRP = GetMyHRP()
    if not myHRP then return nil, nil end

    for _, p in ipairs(GetSurvivors()) do
        local hrp = GetHRP(p)
        local hum = GetHum(p)
        if not hrp or not hum then continue end

        local d = Dist(hrp.Position, myHRP.Position)
        if d > CONFIG.DODGE_RANGE then continue end

        local char = p.Character
        if not char then continue end

        local anim = char:FindFirstChildOfClass("Animator")
        if anim then
            local ok, tracks = pcall(function() return anim:GetPlayingAnimationTracks() end)
            if ok and tracks then
                for _, t in ipairs(tracks) do
                    local n = t.Name:lower()
                    if n:find("attack") or n:find("stun")   or n:find("hit")
                    or n:find("swing")  or n:find("charge")  or n:find("cast")
                    or n:find("smash")  or n:find("punch")   or n:find("slam")
                    or n:find("lunge")  or n:find("dash")    or n:find("rush")
                    or n:find("stab")   or n:find("use")     or n:find("throw") then
                        return p, hrp.Position
                    end
                end
            end
        end

        local lok, lv = pcall(function() return hrp.CFrame.LookVector end)
        local tok, tk = pcall(function() return (myHRP.Position - hrp.Position).Unit end)
        local wok, ws = pcall(function() return hum.WalkSpeed end)
        if lok and tok and wok and ws > 14 and lv:Dot(tk) > 0.87 then
            return p, hrp.Position
        end
    end

    return nil, nil
end

function DefenseSystem:FindSafestDir(attackerPos)
    local myHRP = GetMyHRP()
    if not myHRP then return Vector3.new(1, 0, 0) end

    local away = myHRP.Position - attackerPos
    away = Vector3.new(away.X, 0, away.Z)
    if away.Magnitude < 0.1 then away = Vector3.new(1, 0, 0) end

    local dirs = {
        away.Unit,
        Vector3.new(-away.Z, 0,  away.X).Unit,
        Vector3.new( away.Z, 0, -away.X).Unit,
    }

    local rp = RaycastParams.new()
    rp.FilterDescendantsInstances = {GetChar()}
    rp.FilterType = Enum.RaycastFilterType.Exclude

    local best, bestDist = dirs[1], 0
    for _, dir in ipairs(dirs) do
        local result = SafeGet(function()
            return Workspace:Raycast(myHRP.Position, dir * CONFIG.DODGE_RETREAT, rp)
        end)
        local clearDist = result and result.Distance or CONFIG.DODGE_RETREAT
        if clearDist > bestDist then
            bestDist = clearDist
            best     = dir
        end
    end

    return best
end

function DefenseSystem:Update()
    if not State.enabled or not State.isKiller then return end
    if State.dodging then return end

    local _, aPos = self:DetectThreat()
    if not aPos then return end

    State.dodging   = true
    State.lastDodge = tick()
    State.threatPos = aPos

    local myHRP = GetMyHRP()
    local hum   = GetMyHum()
    if not myHRP or not hum then State.dodging = false return end

    local safeDir   = self:FindSafestDir(aPos)
    local retreatTo = myHRP.Position + safeDir * CONFIG.DODGE_RETREAT

    task.spawn(function()
        SafeCall(function()
            local ok, path = pcall(function()
                local p = PathfindingService:CreatePath({
                    AgentHeight     = 5,
                    AgentRadius     = 2,
                    AgentCanJump    = true,
                    AgentCanClimb   = true,
                    WaypointSpacing = 3,
                })
                p:ComputeAsync(myHRP.Position, retreatTo)
                return p
            end)
            if ok and path and path.Status == Enum.PathStatus.Success then
                local wps = path:GetWaypoints()
                for _, wp in ipairs(wps) do
                    if not State.enabled then break end
                    hum:MoveTo(wp.Position)
                    hum.MoveToFinished:Wait(0.5)
                end
            else
                hum:MoveTo(retreatTo)
                task.wait(0.2)
            end
        end)

        State.punishWindow = true
        State.punishTimer  = tick()
        State.dodging      = false
        State.waypoints    = nil
        State.shouldRepath = true
    end)
end

-- ================================================
-- SYSTEM 11: PUNISH SYSTEM
-- ================================================
local PunishSystem = {}

function PunishSystem:Update()
    if not State.enabled or not State.isKiller then return end
    if not State.punishWindow then return end

    local now = tick()
    if (now - State.punishTimer) > CONFIG.PUNISH_WINDOW then
        State.punishWindow = false
        return
    end

    local prof = KillerProfiles[State.killerName]
    if not prof or not prof.punish then return end

    if State.targetDist < 12 then
        AbilitySystem:Fire(prof.punish)
    end
end

-- ================================================
-- SYSTEM 12: PATROL SYSTEM
-- ================================================
local PatrolSystem      = {}
PatrolSystem.genList    = {}
PatrolSystem.genThreat  = {}
PatrolSystem.lastScan   = 0

function PatrolSystem:ScanGens()
    local now = tick()
    if (now - self.lastScan) < 5 then return end
    self.lastScan = now

    local found = {}
    SafeCall(function()
        for _, obj in ipairs(Workspace:GetDescendants()) do
            if obj:IsA("Model") then
                local n = obj.Name:lower()
                if n:find("generator") or n:find("gen") then
                    local ok, cf = pcall(function() return obj:GetModelCFrame() end)
                    if ok and InMap(cf.Position) and not InLobby(cf.Position) then
                        table.insert(found, {pos = cf.Position, model = obj})
                    end
                end
            end
        end
    end)
    self.genList = found
end

function PatrolSystem:UpdateThreat()
    for _, g in ipairs(self.genList) do
        for _, p in ipairs(GetSurvivors()) do
            local hrp = GetHRP(p)
            if hrp and Dist(hrp.Position, g.pos) < 10 then
                self.genThreat[tostring(g.pos)] = tick()
            end
        end
    end
end

function PatrolSystem:Update()
    if State.brainMode ~= "PATROL" then return end
    self:ScanGens()
    self:UpdateThreat()
    if #self.genList == 0 then return end

    local sorted = {}
    for _, g in ipairs(self.genList) do
        table.insert(sorted, {
            pos    = g.pos,
            threat = self.genThreat[tostring(g.pos)] or 0,
        })
    end
    table.sort(sorted, function(a, b) return a.threat > b.threat end)

    local myHRP = GetMyHRP()
    if not myHRP then return end

    for _, g in ipairs(sorted) do
        if Dist(myHRP.Position, g.pos) > 8 then
            PathSystem.patrolDest = g.pos
            return
        end
    end
end

-- ================================================
-- GUI LABELS
-- ================================================
local StatusLbl, KillerLbl, ModeLbl, TargetLbl, FPSLbl, RoleLbl, ScanLbl

-- ================================================
-- GUI UPDATE
-- ================================================
local function UpdateGUI()
    if not StatusLbl then return end
    SafeCall(function()
        if not State.enabled then
            StatusLbl.Text       = "Status: AI Disabled"
            StatusLbl.TextColor3 = Color3.fromRGB(180, 180, 180)
        elseif State.isSurvivor and not State.forceKiller then
            StatusLbl.Text       = "Status: Survivor - standby"
            StatusLbl.TextColor3 = Color3.fromRGB(255, 80, 80)
        elseif not State.isKiller then
            StatusLbl.Text       = "Status: Waiting for Killer turn..."
            StatusLbl.TextColor3 = Color3.fromRGB(255, 200, 50)
        elseif not State.roundActive then
            StatusLbl.Text       = "Status: Waiting for round..."
            StatusLbl.TextColor3 = Color3.fromRGB(200, 200, 50)
        elseif State.dodging then
            StatusLbl.Text       = "Status: Dodging!"
            StatusLbl.TextColor3 = Color3.fromRGB(255, 60, 60)
        elseif State.brainMode == "TRAP_PHASE" then
            StatusLbl.Text       = "Status: Placing traps (" .. tostring(State.trapsPlaced) .. "/" .. tostring(CONFIG.TRAP_COUNT_TARGET) .. ")"
            StatusLbl.TextColor3 = Color3.fromRGB(255, 200, 50)
        elseif State.brainMode == "LOOP" then
            StatusLbl.Text       = "Status: Countering loop! [" .. tostring(math.floor(State.loopConfidence)) .. "]"
            StatusLbl.TextColor3 = Color3.fromRGB(255, 165, 0)
        elseif State.brainMode == "CHASE" then
            StatusLbl.Text       = "Status: Chasing"
            StatusLbl.TextColor3 = Color3.fromRGB(100, 255, 100)
        elseif State.brainMode == "PATROL" then
            StatusLbl.Text       = "Status: Patrolling gens..."
            StatusLbl.TextColor3 = Color3.fromRGB(100, 180, 255)
        else
            StatusLbl.Text       = "Status: IDLE"
            StatusLbl.TextColor3 = Color3.fromRGB(180, 180, 180)
        end

        if KillerLbl then KillerLbl.Text = "Killer: " .. tostring(State.killerName) end
        if RoleLbl then
            RoleLbl.Text = "Role: " .. (State.isKiller and "Killer" or (State.isSurvivor and "Survivor" or "Unknown"))
        end
        if ModeLbl then ModeLbl.Text = "Mode: " .. tostring(State.brainMode) end
        if TargetLbl then
            if State.mainTarget then
                TargetLbl.Text = "Target: " .. tostring(State.mainTarget.Name) .. " [" .. tostring(math.floor(State.targetDist)) .. "]"
            else
                TargetLbl.Text = "Target: None"
            end
        end
    end)
end

-- ================================================
-- GUI SETUP
-- ================================================
local FW = IsMobile and 0.58 or 0.22
local FH = IsMobile and 0.90 or 0.90
local FX = IsMobile and 0.02 or 0.39
local FY = IsMobile and 0.05 or 0.05

local ScreenGui = Instance.new("ScreenGui")
ScreenGui.Name           = "SpectresBlade"
ScreenGui.ResetOnSpawn   = false
ScreenGui.IgnoreGuiInset = true
ScreenGui.Parent         = CoreGui

local MainFrame = Instance.new("Frame")
MainFrame.Size             = UDim2.new(FW, 0, FH, 0)
MainFrame.Position         = UDim2.new(FX, 0, FY, 0)
MainFrame.BackgroundColor3 = Color3.fromRGB(16, 16, 24)
MainFrame.BorderSizePixel  = 0
MainFrame.Active           = true
MainFrame.Draggable        = true
MainFrame.Parent           = ScreenGui

local function AC(p, r)
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(r or 0.05, 0)
    c.Parent = p
end

local function AS(p, col, th)
    local s = Instance.new("UIStroke")
    s.Color     = col or Color3.fromRGB(160, 0, 220)
    s.Thickness = th or 2
    s.Parent    = p
end

AC(MainFrame, 0.03)
AS(MainFrame, Color3.fromRGB(160, 0, 220), 2)

local function MkL(parent, text, sx, py, ts, col, font)
    local l = Instance.new("TextLabel")
    l.Size               = UDim2.new(sx or 0.96, 0, 0.042, 0)
    l.Position           = UDim2.new(0.02, 0, py, 0)
    l.Text               = text
    l.TextSize           = IsMobile and (ts + 3) or ts
    l.TextColor3         = col or Color3.fromRGB(230, 230, 230)
    l.BackgroundTransparency = 1
    l.Font               = font or Enum.Font.Gotham
    l.TextXAlignment     = Enum.TextXAlignment.Left
    l.TextScaled         = false
    l.Parent             = parent
    return l
end

local function MkD(parent, py)
    local d = Instance.new("Frame")
    d.Size             = UDim2.new(0.9, 0, 0.003, 0)
    d.Position         = UDim2.new(0.05, 0, py, 0)
    d.BackgroundColor3 = Color3.fromRGB(100, 0, 160)
    d.BorderSizePixel  = 0
    d.Parent           = parent
end

local HideBtn = Instance.new("TextButton")
HideBtn.Size             = UDim2.new(0.16, 0, 0.048, 0)
HideBtn.Position         = UDim2.new(0.82, 0, 0.003, 0)
HideBtn.Text             = "HIDE"
HideBtn.TextSize         = IsMobile and 15 or 11
HideBtn.TextColor3       = Color3.fromRGB(255, 255, 255)
HideBtn.BackgroundColor3 = Color3.fromRGB(100, 0, 150)
HideBtn.Font             = Enum.Font.GothamBold
HideBtn.BorderSizePixel  = 0
HideBtn.Parent           = MainFrame
AC(HideBtn, 0.25)

MkL(MainFrame, "SPECTRES BLADE",             0.80, 0.003, 16, Color3.fromRGB(190, 80, 255), Enum.Font.GothamBold)
MkL(MainFrame, "Forsaken AI v9.1 | Modular", 0.96, 0.055, 10, Color3.fromRGB(130, 130, 150))
MkD(MainFrame, 0.105)

StatusLbl = MkL(MainFrame, "Status: AI Disabled",   0.96, 0.115, 11, Color3.fromRGB(180, 180, 180))
KillerLbl = MkL(MainFrame, "Killer: None",           0.96, 0.158, 11, Color3.fromRGB(255, 100, 100))
RoleLbl   = MkL(MainFrame, "Role: unknown",          0.96, 0.200, 11, Color3.fromRGB(180, 180, 100))
ModeLbl   = MkL(MainFrame, "Mode: IDLE",             0.96, 0.242, 11, Color3.fromRGB(100, 200, 255))
TargetLbl = MkL(MainFrame, "Target: None",           0.96, 0.284, 11, Color3.fromRGB(200, 200, 100))
ScanLbl   = MkL(MainFrame, "Scan: Not run",          0.96, 0.326, 10, Color3.fromRGB(150, 255, 150))
FPSLbl    = MkL(MainFrame, "FPS: 0 | Stam: 110",    0.96, 0.368, 10, Color3.fromRGB(150, 150, 150))
MkD(MainFrame, 0.415)

local BtnCon = Instance.new("Frame")
BtnCon.Size               = UDim2.new(0.90, 0, 0.56, 0)
BtnCon.Position           = UDim2.new(0.05, 0, 0.425, 0)
BtnCon.BackgroundTransparency = 1
BtnCon.ClipsDescendants   = true
BtnCon.Parent             = MainFrame

local UIL = Instance.new("UIListLayout")
UIL.FillDirection = Enum.FillDirection.Vertical
UIL.Padding       = UDim.new(0.014, 0)
UIL.Parent        = BtnCon

local function MkNav(text, posX)
    local b = Instance.new("TextButton")
    b.Size             = UDim2.new(0.48, 0, 0.044, 0)
    b.Position         = UDim2.new(posX, 0, 0.958, 0)
    b.Text             = text
    b.BackgroundColor3 = Color3.fromRGB(50, 50, 70)
    b.TextColor3       = Color3.fromRGB(255, 255, 255)
    b.Font             = Enum.Font.GothamBold
    b.TextSize         = IsMobile and 16 or 12
    b.BorderSizePixel  = 0
    b.Parent           = MainFrame
    AC(b, 0.3)
    return b
end

local PageLeft  = MkNav("PREV", 0.01)
local PageRight = MkNav("NEXT", 0.51)

-- ================================================
-- REAPPEAR BUTTON
-- ================================================
local ReGui = Instance.new("ScreenGui")
ReGui.Name           = "SB_Reappear"
ReGui.ResetOnSpawn   = false
ReGui.IgnoreGuiInset = true
ReGui.Parent         = CoreGui

local ReBtn = Instance.new("TextButton")
ReBtn.Size             = UDim2.new(0, IsMobile and 115 or 88, 0, IsMobile and 48 or 36)
ReBtn.Position         = UDim2.new(0, 5, 0.48, 0)
ReBtn.Text             = "SHOW"
ReBtn.TextSize         = IsMobile and 18 or 14
ReBtn.TextColor3       = Color3.fromRGB(255, 255, 255)
ReBtn.BackgroundColor3 = Color3.fromRGB(120, 0, 180)
ReBtn.Font             = Enum.Font.GothamBold
ReBtn.BorderSizePixel  = 0
ReBtn.Visible          = false
ReBtn.Parent           = ReGui
AC(ReBtn, 0.2)
AS(ReBtn, Color3.fromRGB(220, 100, 255), 2.5)

task.spawn(function()
    while true do
        if ReBtn.Visible then
            TweenService:Create(ReBtn, TweenInfo.new(0.55, Enum.EasingStyle.Sine),
                {BackgroundColor3 = Color3.fromRGB(200, 0, 255)}):Play()
            task.wait(0.55)
            TweenService:Create(ReBtn, TweenInfo.new(0.55, Enum.EasingStyle.Sine),
                {BackgroundColor3 = Color3.fromRGB(70, 0, 130)}):Play()
            task.wait(0.55)
        else
            task.wait(0.4)
        end
    end
end)

local function HideGUI() MainFrame.Visible = false ReBtn.Visible = true  end
local function ShowGUI() MainFrame.Visible = true  ReBtn.Visible = false end
HideBtn.MouseButton1Click:Connect(HideGUI)
ReBtn.MouseButton1Click:Connect(ShowGUI)

-- ================================================
-- BUTTONS
-- ================================================
local buttons = {
    {
        name = "Killer AI",
        type = "toggle",
        on   = function()
            State.enabled       = true
            State.trapsPlaced   = 0
            State.trapPositions = {}
            State.trapPhase     = "IDLE"
            LoopTracker:Reset()
        end,
        off  = function()
            State.enabled      = false
            State.brainMode    = "IDLE"
            State.mainTarget   = nil
            State.targetPos    = nil
            State.dodging      = false
            State.waypoints    = nil
            State.shouldRepath = false
            LoopTracker:Reset()
            ClearPathViz()
            local h = GetMyHum()
            if h then SafeCall(function() h.WalkSpeed = 16 end) end
        end,
    },
    {
        name = "Force Killer Mode",
        type = "toggle",
        on   = function()
            State.forceKiller = true
            if ScanLbl then
                ScanLbl.Text       = "Scan: FORCE ON"
                ScanLbl.TextColor3 = Color3.fromRGB(255, 200, 50)
            end
        end,
        off  = function()
            State.forceKiller = false
            if ScanLbl then
                ScanLbl.Text       = "Scan: Force off"
                ScanLbl.TextColor3 = Color3.fromRGB(150, 255, 150)
            end
        end,
    },
    {
        name     = "Scan Role Data",
        type     = "button",
        callback = function()
            if ScanLbl then
                ScanLbl.Text       = "Scan: Running..."
                ScanLbl.TextColor3 = Color3.fromRGB(255, 200, 50)
            end
            task.spawn(function()
                RoleSystem:Scan()
                if ScanLbl then
                    if State.scanDone then
                        ScanLbl.Text       = "Scan: Found - " .. tostring(State.scanField or "?")
                        ScanLbl.TextColor3 = Color3.fromRGB(100, 255, 100)
                    else
                        ScanLbl.Text       = "Scan: Not found - use Force Mode"
                        ScanLbl.TextColor3 = Color3.fromRGB(255, 100, 100)
                    end
                end
            end)
        end,
    },
    {
        name     = "Reset Targets",
        type     = "button",
        callback = function()
            State.mainTarget    = nil
            State.targetPos     = nil
            State.waypoints     = nil
            State.trapsPlaced   = 0
            State.trapPositions = {}
            State.trapPhase     = "IDLE"
            LoopTracker:Reset()
            ClearPathViz()
            if TargetLbl then TargetLbl.Text = "Target: None" end
        end,
    },
    {
        name     = "Reset Cooldowns",
        type     = "button",
        callback = function()
            State.abilityCooldowns = {}
        end,
    },
    {
        name     = "Clear Path Lines",
        type     = "button",
        callback = function()
            ClearPathViz()
        end,
    },
    {
        name     = "Debug Info",
        type     = "button",
        callback = function()
            print("=== SB v9.1 DEBUG ===")
            print("enabled:        " .. tostring(State.enabled))
            print("forceKiller:    " .. tostring(State.forceKiller))
            print("isKiller:       " .. tostring(State.isKiller))
            print("isSurvivor:     " .. tostring(State.isSurvivor))
            print("roundActive:    " .. tostring(State.roundActive))
            print("killerName:     " .. tostring(State.killerName))
            print("brainMode:      " .. tostring(State.brainMode))
            print("target:         " .. tostring(State.mainTarget and State.mainTarget.Name or "None"))
            print("targetDist:     " .. tostring(math.floor(State.targetDist)))
            print("stamina:        " .. tostring(math.floor(State.stamina)))
            print("exhausted:      " .. tostring(State.exhausted))
            print("dodging:        " .. tostring(State.dodging))
            print("loopConfidence: " .. tostring(math.floor(State.loopConfidence)))
            print("loopConfirmed:  " .. tostring(State.loopConfirmed))
            print("loopSamples:    " .. tostring(#LoopTracker.samples))
            print("trapPhase:      " .. tostring(State.trapPhase))
            print("trapsPlaced:    " .. tostring(State.trapsPlaced))
            print("survivors:      " .. tostring(#GetSurvivors()))
            print("scanDone:       " .. tostring(State.scanDone))
            print("scanField:      " .. tostring(State.scanField))
            print("=====================")
        end,
    },
}

-- ================================================
-- PAGE RENDERER
-- ================================================
local curPage = 1
local perPage = 4

local function MkBtn(item)
    local btn = Instance.new("TextButton")
    btn.Size             = UDim2.new(1, 0, 0.12, 0)
    btn.Text             = item.name
    btn.BackgroundColor3 = Color3.fromRGB(40, 40, 60)
    btn.TextColor3       = Color3.fromRGB(230, 230, 230)
    btn.Font             = Enum.Font.GothamBold
    btn.TextSize         = IsMobile and 16 or 12
    btn.BorderSizePixel  = 0
    btn.AutoButtonColor  = false
    btn.Parent           = BtnCon
    AC(btn, 0.15)
    AS(btn, Color3.fromRGB(100, 0, 160), 1.5)

    if item.type == "button" then
        btn.MouseButton1Click:Connect(function()
            TweenService:Create(btn, TweenInfo.new(0.1),
                {BackgroundColor3 = Color3.fromRGB(80, 0, 130)}):Play()
            task.delay(0.2, function()
                TweenService:Create(btn, TweenInfo.new(0.1),
                    {BackgroundColor3 = Color3.fromRGB(40, 40, 60)}):Play()
            end)
            SafeCall(item.callback)
        end)
    elseif item.type == "toggle" then
        local tog = false
        btn.MouseButton1Click:Connect(function()
            tog = not tog
            if tog then
                TweenService:Create(btn, TweenInfo.new(0.15),
                    {BackgroundColor3 = Color3.fromRGB(25, 115, 55)}):Play()
                btn.Text = item.name .. "  [ON]"
                SafeCall(item.on)
            else
                TweenService:Create(btn, TweenInfo.new(0.15),
                    {BackgroundColor3 = Color3.fromRGB(40, 40, 60)}):Play()
                btn.Text = item.name
                SafeCall(item.off)
            end
        end)
    end

    return btn
end

local function RenderPage(page)
    for _, child in ipairs(BtnCon:GetChildren()) do
        if child:IsA("TextButton") then child:Destroy() end
    end
    local s = (page - 1) * perPage + 1
    local e = math.min(page * perPage, #buttons)
    for i = s, e do MkBtn(buttons[i]) end
end

PageLeft.MouseButton1Click:Connect(function()
    if curPage > 1 then
        curPage -= 1
        RenderPage(curPage)
    end
end)

PageRight.MouseButton1Click:Connect(function()
    if curPage < math.ceil(#buttons / perPage) then
        curPage += 1
        RenderPage(curPage)
    end
end)

RenderPage(curPage)

-- ================================================
-- FPS + STAMINA DISPLAY
-- ================================================
RunService.RenderStepped:Connect(function(dt)
    if dt > 0 and FPSLbl then
        SafeCall(function()
            FPSLbl.Text = string.format("FPS: %d | Stam: %d | Loop: %d",
                math.floor(1 / dt),
                math.floor(State.stamina),
                math.floor(State.loopConfidence))
        end)
    end
end)

-- ================================================
-- SYSTEM RUNNERS
-- ================================================

-- Movement: RenderStepped, never blocks
RunService.RenderStepped:Connect(function(dt)
    if not State.enabled then return end
    SafeCall(function() MovementSystem:Update(dt) end)
end)

-- Fast systems: every Heartbeat
RunService.Heartbeat:Connect(function(dt)
    if not State.enabled then return end
    SafeCall(function()
        local prof      = KillerProfiles[State.killerName]
        local m1range   = prof and prof.m1range or 10
        local wantSprint = State.brainMode == "CHASE"
            and State.targetDist > (m1range * 1.3)
            and not State.dodging

        StaminaSystem:Update(wantSprint)
        CombatSystem:Update()
        DefenseSystem:Update()
        PunishSystem:Update()
        PathSystem:Update()
        PatrolSystem:Update()
        TrapSystem:Update()

        -- Loop tracker runs on Heartbeat with dt
        if State.brainMode == "CHASE" or State.brainMode == "LOOP" then
            LoopTracker:Update(dt)
        end
    end)
end)

-- Slow systems: ~0.15s interval
local slowTimer = 0
RunService.Heartbeat:Connect(function(dt)
    slowTimer += dt
    if slowTimer < 0.15 then return end
    slowTimer = 0

    SafeCall(function()
        RoleSystem:Update()

        if State.enabled and State.isKiller and State.roundActive then
            TargetSystem:Update()
        end

        BrainSystem:Update()

        if State.enabled and State.isKiller then
            AbilitySystem:Update()
        end

        UpdateGUI()
    end)
end)

-- ================================================
-- STARTUP
-- ================================================
task.spawn(function()
    if not LocalPlayer.Character then
        LocalPlayer.CharacterAdded:Wait()
    end
    task.wait(2)
    print("[SB v9.1] Loaded | Mobile: " .. tostring(IsMobile))
    print("[SB v9.1] 12 systems + Loop Confidence Tracker active.")
    print("[SB v9.1] HOW TO USE:")
    print("  1. Enter a round as Killer")
    print("  2. Press 'Scan Role Data'")
    print("  3. If Found: toggle 'Killer AI' ON")
    print("  4. If Not Found: toggle 'Force Killer Mode' ON first, then 'Killer AI' ON")
    print("  JohnDoe places " .. tostring(CONFIG.TRAP_COUNT_TARGET) .. " traps before chasing.")
end)