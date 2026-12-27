-- lang: Luau · file: block_wars_hub.lua · target: Block Wars (132768098780837) · OS: Android/iOS/Windows · executor: Delta/mobile
-- v1.5 LOADER-SAFE: mesmo core da v1.4; entregue junto com loader pequeno (<20k) que le o core do Delta/Workspace via readfile (o executor/paste cortava o fonte em 20.000 chars -> erro "Expected then ... got eof" na linha 478).
-- v1.6 UI REDESIGN: cleaner mobile-first layout (bigger touch targets, clearer tabs, live status, better contrast/accent, ON/OFF labels, compact header, BW float button with active dot). Keeps v1.4 boot hardening intact (PlayerGui-first, per-prop pcall, window+float before tabs, isolated tab build, watchdog rebuild, connection cleanup).
-- v1.6 keeps everything from v1.5: client-side only, English UI, team ESP for players AND BrainBot bots, enemy core/resource/shop ESP, own camera aimbot with ADS/zoom pause and axis-angle rotation, movement/vision, loader-safe delivery.
-- No hooks, no remotes, no auto-farm, no key, no auto-load. Reads only client-visible state (Players/Team/Character/attributes/CollectionService tags) + Camera.CFrame + GUI.
-- v1.2 (game research): bots live in Workspace as Models with Humanoid + TeamId attribute; tools carry WeaponType ("Sword"...); pickaxe is not a weapon.
--   -> bots now appear in ESP/aimbot ("[BOT]"), aimbot can skip unarmed targets, world objects discovered by tags + bounded name/attribute scan fallback, TP to nearest generator.
-- v1.1: UI parented with fallback chain (PlayerGui -> gethui -> PlayerGui:WaitForChild), non-blocking place check, full traceback log on UI error.

local function __bwBootNotify(msg, col)
    pcall(function()
        local g = game
        local lp = g:GetService("Players").LocalPlayer
        local pg = lp and (lp:FindFirstChildOfClass("PlayerGui") or lp:FindFirstChild("PlayerGui"))
        local sg = Instance.new("ScreenGui")
        sg.Name = "BWBootStatus"; sg.ResetOnSpawn = false; sg.DisplayOrder = 999
        pcall(function() sg.Parent = pg end)
        if not sg.Parent then pcall(function() sg.Parent = (type(gethui)=="function" and gethui()) or g:GetService("CoreGui") end) end
        local f = Instance.new("Frame")
        f.Size = UDim2.new(0, 320, 0, 72); f.Position = UDim2.new(0.5,-160,0,18)
        f.BackgroundColor3 = Color3.fromRGB(18,21,28); f.BorderSizePixel = 0; f.Parent = sg
        pcall(function() local c=Instance.new("UICorner") c.CornerRadius=UDim.new(0,12) c.Parent=f end)
        pcall(function() local st=Instance.new("UIStroke") st.Color=col or Color3.fromRGB(88,226,166) st.Thickness=1 st.Parent=f end)
        local t = Instance.new("TextLabel")
        t.Size=UDim2.new(1,-16,1,-16); t.Position=UDim2.new(0,8,0,8); t.BackgroundTransparency=1
        t.TextColor3=Color3.fromRGB(236,240,246); t.TextWrapped=true; t.TextXAlignment=Enum.TextXAlignment.Left; t.TextYAlignment=Enum.TextYAlignment.Top
        t.TextSize=13; t.Font=Enum.Font.Gotham; t.Text=tostring(msg); t.Parent=f
        task.delay(8, function() pcall(function() sg:Destroy() end) end)
    end)
end

local __bwOk, __bwRet = pcall(function()
if game.PlaceId ~= 132768098780837 then
    warn("[BLOCK WARS HUB v1.6] placeId is "..tostring(game.PlaceId).." (expected 132768098780837); loading anyway")
end

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local LP = Players.LocalPlayer

local ENV = (type(getgenv) == "function" and getgenv()) or _G
local old = ENV.__BlockWarsHub
if old and old.unload then pcall(old.unload) end

local CONFIG_FOLDER = "BlockWarsHub"
local CONFIG_PATH = CONFIG_FOLDER .. "/config.json"
local RENDER_NAME = "BlockWarsHub_Aim_v1"
local IS_TOUCH = UIS.TouchEnabled == true

-- safe fonts: legacy names if present, plain SourceSans otherwise (never abort boot)
local function pickFont(names)
    for _, n in ipairs(names) do
        local ok, f = pcall(function() return Enum.Font[n] end)
        if ok and f ~= nil then return f end
    end
    local ok, f = pcall(function() return Enum.Font.SourceSans end)
    if ok then return f end
    return nil
end
local FONT_UI = pickFont({"Gotham","SourceSans"})
local FONT_BOLD = pickFont({"GothamBold","SourceSansBold"})
local FONT_MED = pickFont({"GothamMedium","Gotham","SourceSansSemibold"})

local DEFAULTS = {
    -- ESP
    esp = false,
    espBox = true,          -- Highlight (chams)
    espName = true,
    espHealth = true,
    espDist = true,
    espWeapon = true,
    espTeam = false,        -- also show teammates
    espBots = true,         -- show BrainBot models from Workspace
    espTracer = false,      -- Drawing line (needs Drawing)
    espCores = true,        -- BedWarsX_BedSpawn (team cores)
    espResources = true,    -- BedWarsX_Resource (generators / ores)
    espShops = false,       -- BedWarsX_ShopNPC
    teamColors = true,
    maxDistance = 3000,
    -- Aimbot (camera)
    aimbot = false,
    aimFov = 220,
    aimSmooth = 0.80,
    aimPart = "Head",       -- Head | Body
    aimOnlyArmed = false,   -- only aim while a Tool is equipped
    visibleOnly = false,
    hardLock = false,
    sticky = true,
    aimArmedOnly = false,   -- skip enemies holding only a pickaxe
    aimPauseAds = true,     -- pause camera writes while a weapon/scope zooms (ADS)
    showFov = false,
    maxAimDistance = 1200,
    -- Util
    speedEnabled = false,
    walkSpeed = 24,
    jumpEnabled = false,
    jumpPower = 80,
    noclip = false,
    xray = false,
    camFov = 70,
}
local C = {}
for k,v in pairs(DEFAULTS) do C[k]=v end

local M = {
    alive = true,
    config = C,
    connections = {},
    esp = {},          -- [Model] = {hl, bb, tl}
    tracers = {},      -- [Model] = {__obj = line}
    itemEsp = {},      -- [Instance] = {bb, tl, hl, kind}
    cache = {},        -- players
    coreCache = {},
    resCache = {},
    shopCache = {},
    cacheAt = 0, worldAt = 0,
    myTeamName = "", myTeamAt = 0,
    screenGui = nil, overlayGui = nil,
    stats = {players=0, bots=0, enemies=0, shown=0, cores=0, resources=0, shops=0, aim=false, adsPause=false, team="?"},
    saveDirty=false, saveAt=0, statusNext=0,
    noclipConn=nil, xrayOn=false, _noclipParts={},
    _noclipOn=false, _xrayOn=false,
}
ENV.__BlockWarsHub = M

local function connect(sig, fn) local c=sig:Connect(fn) table.insert(M.connections,c) return c end
local function isInstance(o)
    if o == nil then return false end
    local ok, t = pcall(typeof, o)
    if ok and t == "Instance" then return true end
    -- local smoke-test mock instances are plain tables tagged with __class
    local okR, c = pcall(function() return rawget(o, "__class") end)
    return okR and c ~= nil
end
local function localPlayerSafe()
    if isInstance(LP) then return LP end
    local ok, pl = pcall(function() return Players.LocalPlayer end)
    if ok and isInstance(pl) then LP = pl end
    return LP
end
local function guiParentCandidates(waitSeconds)
    local list, seen = {}, {}
    local function add(p)
        if isInstance(p) and not seen[p] then seen[p] = true; list[#list+1] = p end
    end
    local pl = localPlayerSafe()
    if pl then
        local okF, pg = pcall(function() return pl:FindFirstChild("PlayerGui") end)
        if okF then add(pg) end
        if (not okF or pg == nil) and waitSeconds and waitSeconds > 0 then
            local okW, pg2 = pcall(function() return pl:WaitForChild("PlayerGui", waitSeconds) end)
            if okW then add(pg2) end
        end
    end
    local okH, ui = pcall(function() return gethui and gethui() end)
    if okH then add(ui) end
    local okG, cg = pcall(function() return game:GetService("CoreGui") end)
    if okG then add(cg) end
    return list
end
local function getGuiParent()
    local list = guiParentCandidates(0)
    return list[1]
end
local function parentLayer(sg, waitSeconds)
    for _, cand in ipairs(guiParentCandidates(waitSeconds)) do
        local ok = pcall(function() sg.Parent = cand end)
        if ok then
            local okP, par = pcall(function() return sg.Parent end)
            if okP and par ~= nil then return true end
        end
    end
    return false
end
local function makeLayer(name, overlay, displayOrder, waitSeconds)
    local okN, sg = pcall(Instance.new, "ScreenGui")
    if not okN or not sg then return nil end
    pcall(function() sg.Name = name end)
    pcall(function() sg.ResetOnSpawn = false end)
    pcall(function() sg.ZIndexBehavior = Enum.ZIndexBehavior.Sibling end)
    pcall(function() sg.DisplayOrder = displayOrder or 999 end)
    if overlay then
        pcall(function() sg.IgnoreGuiInset = true end)
        pcall(function() sg.ScreenInsets = Enum.ScreenInsets.None end)
        pcall(function() sg.ClipToDeviceSafeArea = false end)
        pcall(function() sg.SafeAreaCompatibility = Enum.SafeAreaCompatibility.None end)
    else
        pcall(function() sg.IgnoreGuiInset = false end)
        pcall(function() sg.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets end)
        pcall(function() sg.ClipToDeviceSafeArea = true end)
    end
    if not parentLayer(sg, waitSeconds) then
        pcall(function() sg:Destroy() end)
        return nil
    end
    return sg
end

local function setText(lbl, txt) if lbl and lbl.Text ~= txt then lbl.Text = txt end end
local function aliveObj(o) if not o then return false end local ok,p=pcall(function() return o.Parent end) return ok and p~=nil end

local function clampToScreen(gui, margin)
    if not gui or not gui.Parent then return false end
    local cam = workspace.CurrentCamera
    local vp = (cam and cam.ViewportSize) or Vector2.new(800,450)
    margin = margin or 8
    local pos,size = gui.AbsolutePosition, gui.AbsoluteSize
    local minX,minY = margin,margin
    local maxX = math.max(minX, vp.X - size.X - margin)
    local maxY = math.max(minY, vp.Y - size.Y - margin)
    local nx,ny = math.clamp(pos.X,minX,maxX), math.clamp(pos.Y,minY,maxY)
    local dx,dy = nx-pos.X, ny-pos.Y
    if math.abs(dx)>0.01 or math.abs(dy)>0.01 then
        local sc=(M.uiScale and M.uiScale.Scale) or 1; if sc<0.05 then sc=1 end
        gui.Position = gui.Position + UDim2.fromOffset(dx/sc, dy/sc)
        return true
    end
    return false
end

local function sanitize()
    C.maxDistance = math.clamp(math.floor(tonumber(C.maxDistance) or 3000), 100, 8000)
    C.aimFov = math.clamp(math.floor(tonumber(C.aimFov) or 220), 30, 700)
    C.aimSmooth = math.clamp(tonumber(C.aimSmooth) or 0.8, 0.01, 1)
    C.maxAimDistance = math.clamp(math.floor(tonumber(C.maxAimDistance) or 1200), 50, 8000)
    C.walkSpeed = math.clamp(math.floor(tonumber(C.walkSpeed) or 24), 16, 150)
    C.jumpPower = math.clamp(math.floor(tonumber(C.jumpPower) or 80), 50, 300)
    C.camFov = math.clamp(math.floor(tonumber(C.camFov) or 70), 60, 120)
    if C.aimPart ~= "Head" and C.aimPart ~= "Body" then C.aimPart = "Head" end
    for k,v in pairs(DEFAULTS) do
        if type(v)=="boolean" and type(C[k])~="boolean" then C[k]=v end
        if type(v)=="number" and type(C[k])~="number" then C[k]=v end
        if type(v)=="string" and type(C[k])~="string" then C[k]=v end
    end
end

-- ===== ATTRIBUTE / TAG HELPERS =====
local function attr(inst, key)
    if not inst then return nil end
    local ok, v = pcall(function() return inst:GetAttribute(key) end)
    if ok then return v end
    return nil
end
local function textOfAttr(inst, keys)
    for _,k in ipairs(keys) do
        local v = attr(inst, k)
        if v ~= nil and v ~= "" and v ~= false and v ~= 0 then
            local okN, n = pcall(function() return v.Name end)
            if okN and type(n) == "string" and n ~= "" then return n end
            return tostring(v)
        end
    end
    return nil
end
local function tagged(tag)
    local ok, list = pcall(function() return CollectionService:GetTagged(tag) end)
    if ok and type(list)=="table" then return list end
    return {}
end
local function partOf(inst)
    if not inst then return nil end
    local okB, isB = pcall(function() return inst:IsA("BasePart") end)
    if okB and isB then return inst end
    local ok, p = pcall(function() return inst.PrimaryPart or inst:FindFirstChildWhichIsA("BasePart", true) end)
    if ok and p then return p end
    -- loose parts in a folder/model without PrimaryPart
    local okD, d = pcall(function() return inst:FindFirstChildWhichIsA("BasePart", true) end)
    if okD then return d end
    return nil
end

-- ===== TEAM (read-only) =====
local TEAM_KEYS = {"BedTeamId","TeamId","TeamName","Team","OwnerTeam"}
local function teamNameOf(pl)
    if not pl then return "" end
    local ok, t = pcall(function() return pl.Team end)
    if ok and t then
        local okN, n = pcall(function() return t.Name end)
        if okN and n ~= nil and n ~= "" then return tostring(n) end
    end
    for _,k in ipairs({"Team","TeamName","TeamId"}) do
        local okA, v = pcall(function() return pl:GetAttribute(k) end)
        if okA and v ~= nil and v ~= "" then return tostring(v) end
    end
    local okC, tc = pcall(function() return pl.TeamColor end)
    if okC and tc then
        local okN, n = pcall(function() return tc.Name end)
        if okN and n then return tostring(n) end
    end
    return ""
end
local function myTeam()
    local now=os.clock()
    if now < (M.myTeamAt or 0) then return M.myTeamName end
    M.myTeamAt = now + 0.5
    M.myTeamName = teamNameOf(LP)
    return M.myTeamName
end
local function charTeam(char)
    if not char then return "" end
    local ok, v = pcall(function() return char:GetAttribute("TeamId") end)
    if ok and v ~= nil and v ~= "" then return tostring(v) end
    return ""
end
local function friendlyOf(char, pl)
    local mine = myTeam()
    if mine == "" then return false end
    local ct = charTeam(char)
    if ct ~= "" then return ct == mine end
    local pt = teamNameOf(pl)
    return pt ~= "" and pt == mine
end

-- ===== HELPERS =====
local function getChar(pl)
    local c = pl and pl.Character
    if c and c.Parent then return c end
    if pl then
        local w = workspace:FindFirstChild(pl.Name)
        if w and w:IsA("Model") then return w end
    end
    return nil
end
local function getPart(char, names)
    if not char then return nil end
    for _,n in ipairs(names) do local p=char:FindFirstChild(n,true); if p and p:IsA("BasePart") then return p end end
    return char:FindFirstChildWhichIsA("BasePart", true)
end
local function isDead(char)
    if not char then return true end
    local ok, dead = pcall(function()
        if char:GetAttribute("Dead") == true then return true end
        local hum = char:FindFirstChildOfClass("Humanoid")
        if hum then
            if hum.Health <= 0 then return true end
            if hum:GetState() == Enum.HumanoidStateType.Dead then return true end
        end
        return false
    end)
    return ok and dead
end
local function scanTool(container)
    if not container then return nil end
    local okL, kids = pcall(function() return container:GetChildren() end)
    if not okL or type(kids) ~= "table" then return nil end
    for _,d in ipairs(kids) do
        local ok, isT = pcall(function() return d:IsA("Tool") end)
        if ok and isT then return d end
    end
    return nil
end
local function isWeaponName(s)
    s = string.lower(tostring(s or ""))
    if s:find("pickaxe") or s:find("pick") or s:find("shovel") or s:find("hammer") then return false end
    return s:find("sword") ~= nil or s:find("blade") ~= nil or s:find("bow") ~= nil
        or s:find("axe") ~= nil or s:find("tnt") ~= nil or s:find("pot") ~= nil
        or s:find("rod") ~= nil or s:find("staff") ~= nil or s:find("spear") ~= nil
end
local function weaponOf(char, pl)
    local tool = scanTool(char)
    if not tool and pl then
        local bp = pl:FindFirstChild("Backpack")
        tool = scanTool(bp)
    end
    if not tool then return nil, false end
    local nm = tostring(tool.Name or "")
    local wt = attr(tool, "WeaponType")
    local label = (wt ~= nil and tostring(wt) ~= "" and tostring(wt)) or nm
    local armed = isWeaponName(nm) or (wt ~= nil and isWeaponName(tostring(wt)))
    return label, armed
end
local function localArmed()
    local ch = getChar(LP)
    if not ch then return false end
    for _,d in ipairs(ch:GetChildren()) do
        local ok, isT = pcall(function() return d:IsA("Tool") end)
        if ok and isT then return true end
    end
    return false
end
local function healthOf(char)
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    if not hum then return nil,nil end
    return hum.Health, hum.MaxHealth
end

-- ===== PLAYER + BOT TARGET CACHE =====
local function facingRoot(char)
    return getPart(char, {"HumanoidRootPart","UpperTorso","Torso","Head"})
end
local function collectPlayers()
    local out = {}
    local enemies, botsN = 0, 0
    local inUse = {}
    local mine = myTeam()
    for _,pl in ipairs(Players:GetPlayers()) do
        local char = getChar(pl)
        if pl == LP then
            if char then inUse[char] = true end
        elseif char then
            inUse[char] = true
            if char.Parent and not isDead(char) then
                local root = facingRoot(char)
                if root then
                    local friendly = friendlyOf(char, pl)
                    if not friendly then enemies = enemies + 1 end
                    local hp, mhp = healthOf(char)
                    local weapon, armed = weaponOf(char, pl)
                    table.insert(out, {kind="player", isBot=false, player=pl, char=char, root=root,
                        friendly=friendly, hp=hp, mhp=mhp, weapon=weapon, armed=armed})
                end
            end
        end
    end
    -- BrainBot models live directly in Workspace (Humanoid + TeamId attribute)
    local okW, wsKids = pcall(function() return workspace:GetChildren() end)
    if okW and type(wsKids) == "table" then
        for _,obj in ipairs(wsKids) do
            if obj ~= nil and not inUse[obj] then
                local okM, isM = pcall(function() return obj:IsA("Model") end)
                if okM and isM then
                    local okH, hum = pcall(function() return obj:FindFirstChildOfClass("Humanoid") end)
                    if okH and hum then
                        local tid = textOfAttr(obj, TEAM_KEYS)
                        local nm = tostring(obj.Name or "")
                        if tid or string.lower(nm):find("bot") then
                            local okHP, hp = pcall(function() return hum.Health end)
                            local okMH, mhp = pcall(function() return hum.MaxHealth end)
                            if okHP and hp and hp > 0 then
                                local root = facingRoot(obj)
                                if root then
                                    local ct = textOfAttr(obj, TEAM_KEYS) or charTeam(obj)
                                    local friendly = (mine ~= "" and ct ~= nil and ct ~= "" and ct == mine)
                                    if not friendly then enemies = enemies + 1 end
                                    botsN = botsN + 1
                                    local weapon, armed = weaponOf(obj, nil)
                                    table.insert(out, {kind="bot", isBot=true, player=nil, char=obj, root=root,
                                        friendly=friendly, hp=hp, mhp=(okMH and mhp) or hp, weapon=weapon, armed=armed})
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    M.cache = out
    M.stats.players = math.max(#Players:GetPlayers()-1, 0)
    M.stats.bots = botsN
    M.stats.enemies = enemies
    M.stats.team = mine ~= "" and mine or "-"
    return out
end
local function refreshCache()
    local now=os.clock()
    if now < (M.cacheAt or 0) then return M.cache end
    M.cacheAt = now + 0.1
    return collectPlayers()
end

-- ===== WORLD CACHE (cores / resources / shops: tags first, bounded scan fallback) =====
local WORLD_TAGS = {
    core = {"BedWarsX_BedSpawn","BlockWars_Core","BlockWars_CoreTeam","Core","TeamCore"},
    res  = {"BedWarsX_Resource","BlockWars_Resource","BlockWars_Generator","Generator","Resource","BlockGenerator"},
    shop = {"BedWarsX_ShopNPC","BlockWars_ShopNPC","ShopNPC","Shop","Vendor"},
}
local function worldTeam(inst)
    local cur = inst
    for _=1,3 do
        if not cur then break end
        local t = textOfAttr(cur, TEAM_KEYS)
        if t then return t end
        cur = cur.Parent
    end
    return ""
end
local function worldHP(inst)
    local cur = inst
    for _=1,2 do
        if not cur then break end
        local h = attr(cur, "HP") or attr(cur, "Health")
        local n = tonumber(h)
        if n and n > 0 then return n end
        cur = cur.Parent
    end
    return nil
end
local function isCharModel(obj)
    local okM, isM = pcall(function() return obj:IsA("Model") end)
    if not okM or not isM then return false end
    local okH, hum = pcall(function() return obj:FindFirstChildOfClass("Humanoid") end)
    if okH and hum then return true end
    local nm = string.lower(tostring(obj.Name or ""))
    return nm:find("bot") ~= nil
end
local function addWorldEntry(list, seen, inst, kind)
    if seen[inst] then return end
    local p = partOf(inst)
    if not p then return end
    seen[inst] = true
    if kind == "core" then
        table.insert(list, {inst=inst, part=p, pos=p.Position, team=worldTeam(inst), hp=worldHP(inst), name=tostring(inst.Name)})
    elseif kind == "res" then
        table.insert(list, {inst=inst, part=p, pos=p.Position, team=worldTeam(inst), hp=worldHP(inst), name=tostring(inst.Name)})
    else
        table.insert(list, {inst=inst, part=p, pos=p.Position, name=tostring(inst.Name)})
    end
end
local function scanWorldFallback(cores, res, shops, seen)
    local budget = 700
    local queue = {}
    local okW, kids = pcall(function() return workspace:GetChildren() end)
    if not okW or type(kids) ~= "table" then return end
    for _,c in ipairs(kids) do queue[#queue+1] = {o=c, d=0} end
    local qi = 1
    local limC, limR, limS = 24, 40, 16
    while qi <= #queue and budget > 0 do
        local item = queue[qi]; qi = qi + 1
        local o, d = item.o, item.d
        budget = budget - 1
        if isCharModel(o) then
            -- skip characters and bots entirely
        else
            local nm = string.lower(tostring(o.Name or ""))
            local isCore = nm:find("core") ~= nil or nm:find("bedspawn") ~= nil
            local isRes = nm:find("generator") ~= nil or nm:find("resource") ~= nil or nm:find("ore") ~= nil
                or nm:find("diamond") ~= nil or nm:find("emerald") ~= nil or nm:find("gold") ~= nil or nm:find("iron") ~= nil
            local isShop = nm:find("shop") ~= nil or nm:find("vendor") ~= nil or nm:find("merchant") ~= nil
            if isCore and #cores < limC then addWorldEntry(cores, seen, o, "core")
            elseif (not isCore) and isRes and #res < limR and (worldHP(o) or worldTeam(o) ~= "" or d > 0) then addWorldEntry(res, seen, o, "res")
            elseif (not isCore) and isShop and #shops < limS then addWorldEntry(shops, seen, o, "shop") end
            if d < 3 then
                local okC, ch = pcall(function() return o:GetChildren() end)
                if okC and type(ch) == "table" then
                    local okP, isP = pcall(function() return o:IsA("BasePart") end)
                    if not (okP and isP) then
                        for _,k in ipairs(ch) do
                            if budget <= 0 then break end
                            queue[#queue+1] = {o=k, d=d+1}
                        end
                    end
                end
            end
        end
    end
end
local function refreshWorld()
    local now=os.clock()
    if now < (M.worldAt or 0) then return end
    local cores, res, shops, seen = {}, {}, {}, {}
    for _,tag in ipairs(WORLD_TAGS.core) do for _,inst in ipairs(tagged(tag)) do addWorldEntry(cores, seen, inst, "core") end end
    for _,tag in ipairs(WORLD_TAGS.res)  do for _,inst in ipairs(tagged(tag)) do addWorldEntry(res, seen, inst, "res") end end
    for _,tag in ipairs(WORLD_TAGS.shop) do for _,inst in ipairs(tagged(tag)) do addWorldEntry(shops, seen, inst, "shop") end end
    local needScan = (#cores == 0) or (#res == 0) or (#shops == 0)
    if needScan then scanWorldFallback(cores, res, shops, seen) end
    M.worldAt = now + (needScan and 2.5 or 1.0)
    M.coreCache, M.resCache, M.shopCache = cores, res, shops
    M.stats.cores = #cores
    M.stats.resources = #res
    M.stats.shops = #shops
end

-- ===== RAYCAST / VISIBILITY =====
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.IgnoreWater = true
local rayEx = {}
local function rayExclude()
    local n=0
    local cam=workspace.CurrentCamera
    if LP.Character then n=n+1; rayEx[n]=LP.Character end
    if cam then n=n+1; rayEx[n]=cam end
    for i=#rayEx,n+1,-1 do rayEx[i]=nil end
    rayParams.FilterDescendantsInstances = rayEx
    return rayParams
end
local function partVisible(origin, part)
    if not part then return false end
    local p = rayExclude()
    local dir = part.Position - origin
    local hit = workspace:Raycast(origin, dir, p)
    return (not hit) or hit.Instance:IsDescendantOf(part.Parent)
end
local function aimPoint(char)
    local head = getPart(char, {"Head"})
    local body = getPart(char, {"UpperTorso","HumanoidRootPart","LowerTorso","Torso"})
    if C.aimPart == "Body" then
        return (body and body.Position or (head and head.Position)), (body or head)
    end
    return (head and head.Position or (body and body.Position)), (head or body)
end

-- ===== AIMBOT (own camera aim, ADS-safe) =====
local function aliveTarget(t)
    if not t or t.friendly or not t.char or not t.root then return false end
    if t.hp and t.hp <= 0 then return false end
    local okH, hum = pcall(function() return t.char:FindFirstChildOfClass("Humanoid") end)
    if okH and hum then
        local okHP, hp = pcall(function() return hum.Health end)
        if okHP and hp and hp <= 0 then return false end
    end
    local okP, anc = pcall(function() return t.char:IsDescendantOf(workspace) end)
    return (not okP) or anc == true
end
local function scoreTarget(t, cam)
    if not aliveTarget(t) then return nil end
    if C.aimArmedOnly and not t.armed then return nil end
    local origin = cam.CFrame.Position
    local aimPos, aimPart = aimPoint(t.char)
    if not aimPos then return nil end
    local sp, on = cam:WorldToViewportPoint(aimPos)
    if not on or sp.Z <= 0 then return nil end
    local dist3 = (t.root.Position - origin).Magnitude
    if dist3 > (tonumber(C.maxAimDistance) or 1200) then return nil end
    local center = Vector2.new(cam.ViewportSize.X/2, cam.ViewportSize.Y/2)
    local d2 = (Vector2.new(sp.X, sp.Y) - center).Magnitude
    local fov = (tonumber(C.aimFov) or 220) + math.clamp((dist3-200)*0.06, 0, 140)
    if d2 > fov then return nil end
    if C.visibleOnly and not partVisible(origin, aimPart or t.root) then return nil end
    local score = d2 + dist3*0.02
    if t.armed then score = score * 0.75 end   -- swords/bows outrank pickaxe bots
    return {score=score, d2=d2, dist3=dist3, char=t.char, root=t.root, player=t.player, pos=aimPos, target=t}
end
local function findAimTarget(cam)
    if C.aimOnlyArmed and not localArmed() then return nil, nil end
    local best, bestScore = nil, math.huge
    local stickyChar = C.sticky and M.stickyChar or nil
    for _, t in ipairs(M.cache) do
        local r = scoreTarget(t, cam)
        if r then
            local s = r.score
            if stickyChar and t.char == stickyChar and M.stickyUntil and os.clock() < M.stickyUntil then
                s = s * 0.85   -- keep the same target briefly, only while it stays in FOV
            end
            if s < bestScore then bestScore = s; best = r end
        end
    end
    if not best then return nil, nil end
    M.stickyChar = best.char
    M.stickyUntil = os.clock() + 0.30
    return best.pos, best
end
local function camIsCustom(cam)
    local ok, ct = pcall(function() return cam.CameraType end)
    if not ok or ct == nil then return true end
    local okC, custom = pcall(function() return Enum.CameraType.Custom end)
    if not okC or custom == nil then return true end
    return ct == custom
end
local function cameraZoomed(cam)
    local ok, curF = pcall(function() return tonumber(cam.FieldOfView) end)
    if not ok or not curF then return false end
    local base = tonumber(M._baseFov) or curF
    local wantRaw = tonumber(C.camFov) or 70
    local expected = base
    if wantRaw ~= 70 and M._camFovApplied then expected = math.clamp(wantRaw, 60, 120) end
    return math.abs(curF - expected) > 1.5
end
local function angleTo(cam, pos)
    local ok, ang = pcall(function()
        local cur = cam.CFrame.LookVector
        local want = (pos - cam.CFrame.Position).Unit
        local d = cur:Dot(want)
        if d > 1 then d = 1 elseif d < -1 then d = -1 end
        return math.acos(d)
    end)
    if ok and type(ang) == "number" then return ang end
    return 0.5
end
-- rotate the camera in place toward pos by at most 'step' radians, around the
-- look x want axis: never resets roll, never snaps/flips on near-180 angles
local function rotateToward(cam, pos, step)
    if not cam or not pos then return false end
    local okR, res = pcall(function()
        local origin = cam.CFrame.Position
        local v = pos - origin
        if v.Magnitude < 1e-3 then return true end
        local want = v.Unit
        local look = cam.CFrame.LookVector
        if not look or look.Magnitude < 1e-3 then return false end
        local dot = look:Dot(want)
        if dot > 1 then dot = 1 elseif dot < -1 then dot = -1 end
        local ang = math.acos(dot)
        if ang < 0.004 then return true end
        local lim = math.min(ang, math.max(step or ang, 0))
        if lim <= 0 then return true end
        local axis = look:Cross(want)
        if axis.Magnitude < 1e-5 then
            local r = cam.CFrame.RightVector
            if r and r.Magnitude > 1e-5 then axis = r.Unit else axis = Vector3.new(1,0,0) end
        else
            axis = axis.Unit
        end
        local delta = CFrame.fromAxisAngle(axis, lim)
        cam.CFrame = CFrame.new(origin) * delta * CFrame.new(-origin) * cam.CFrame
        return true
    end)
    return okR and res == true
end
local function updateAimbot(dt)
    M.stats.adsPause = false
    if not M.alive or not C.aimbot then
        M.stats.aim = false; M.stickyChar = nil; M.stickyUntil = 0; M.aimTarget = nil
        return
    end
    local cam = workspace.CurrentCamera
    if not cam then M.stats.aim = false; return end
    local lch = getChar(LP)
    if lch and isDead(lch) then M.stats.aim = false; M.stickyChar = nil; M.aimTarget = nil; return end
    local okF, fovNow = pcall(function() return tonumber(cam.FieldOfView) end)
    if M._baseFov == nil and okF and fovNow then M._baseFov = fovNow end
    local zoomed = cameraZoomed(cam)
    -- ADS / zoom / game camera takeover: hands off the camera (fixes aim glitches on weapons/items)
    if (not camIsCustom(cam)) or (C.aimPauseAds ~= false and zoomed) then
        M.stats.aim = false; M.stats.adsPause = true
        M.stickyChar = nil; M.stickyUntil = 0; M.aimTarget = nil
        return
    end
    local pos, best = findAimTarget(cam)
    if not pos then
        M.stats.aim = false; M.stickyChar = nil; M.aimTarget = nil
        return
    end
    M.stats.aim = true
    M.aimTarget = best and best.char or nil
    local ang = angleTo(cam, pos)
    if ang < 0.004 then return end               -- already on target: don't touch the camera (no jitter)
    local base = math.clamp(tonumber(C.aimSmooth) or 0.8, 0.01, 1)
    local dtc = math.clamp(dt or 0.016, 0.001, 0.1)
    local step
    if C.hardLock then
        step = ang
    else
        local rate = 3 + 20 * base
        local alpha = 1 - math.exp(-rate * dtc)
        alpha = math.clamp(alpha, 0.02, 0.60)
        -- per-frame angle cap (degrees scale with dt) so a flick never snaps/whips
        local maxStep = math.rad(6 + 30 * base) * math.clamp(dtc / 0.0167, 0.5, 2.0)
        step = math.min(ang * alpha, maxStep)
    end
    local ok = rotateToward(cam, pos, step)
    if not ok then M.stats.aim = false end
end

-- ===== ESP: PLAYERS =====
local COL_ENEMY = Color3.fromRGB(255, 80, 80)
local COL_TEAM = Color3.fromRGB(90, 255, 150)
local COL_NEUTRAL = Color3.fromRGB(235,238,245)
local COL_CORE = Color3.fromRGB(255, 210, 90)
local COL_RES = Color3.fromRGB(90, 190, 255)
local COL_SHOP = Color3.fromRGB(120, 240, 230)
local TEAM_COLORS = {
    red = Color3.fromRGB(255,90,90), blue = Color3.fromRGB(90,150,255),
    green = Color3.fromRGB(90,230,130), yellow = Color3.fromRGB(255,225,90),
    orange = Color3.fromRGB(255,150,70), purple = Color3.fromRGB(190,110,255),
    pink = Color3.fromRGB(255,130,200), cyan = Color3.fromRGB(90,230,230),
}
local function teamColor(name)
    return TEAM_COLORS[string.lower(tostring(name or ""))] or COL_CORE
end
local function colorFor(t)
    if not C.teamColors then return COL_NEUTRAL end
    if t.friendly then return COL_TEAM end
    return COL_ENEMY
end
local function ensureEsp(char)
    local e = M.esp[char]
    if e and e.bb and aliveObj(e.bb) and e.tl and aliveObj(e.tl) and ((not e.hl) or aliveObj(e.hl)) then return e end
    if e then
        pcall(function() if e.bb then e.bb:Destroy() end end)
        pcall(function() if e.hl then e.hl:Destroy() end end)
    end
    e = {}
    local parent = M.screenGui; if not aliveObj(parent) then parent=getGuiParent() end
    local okB,bb = pcall(function()
        local b=Instance.new("BillboardGui")
        b.Name="BW_E" b.AlwaysOnTop=true b.Size=UDim2.new(0,240,0,44) b.StudsOffset=Vector3.new(0,3.2,0) b.Enabled=false b.Parent=parent
        local t=Instance.new("TextLabel") t.Name="T" t.BackgroundTransparency=1 t.Size=UDim2.fromScale(1,1)
        t.TextColor3=Color3.new(1,1,1) t.TextStrokeTransparency=0.2 t.Font=FONT_BOLD t.TextSize=13 t.Text=""
        t.TextWrapped=true t.Parent=b
        e.tl=t; return b
    end)
    if okB then e.bb=bb end
    local okH,hl = pcall(function()
        local h=Instance.new("Highlight") h.Name="BW_H" h.Adornee=char h.FillTransparency=0.55 h.OutlineTransparency=0.05
        h.DepthMode=Enum.HighlightDepthMode.AlwaysOnTop h.Enabled=false h.Parent=parent; return h
    end)
    if okH then e.hl=hl end
    M.esp[char]=e
    return e
end
local function hideEsp(e)
    if not e then return end
    pcall(function() if e.bb then e.bb.Enabled=false end end)
    pcall(function() if e.hl then e.hl.Enabled=false end end)
end
local function clearEspDead()
    for char,e in pairs(M.esp) do
        local ok = false
        pcall(function() ok = char and char.Parent and char:IsDescendantOf(workspace) end)
        if not ok then
            pcall(function() if e.bb then e.bb:Destroy() end end)
            pcall(function() if e.hl then e.hl:Destroy() end end)
            M.esp[char]=nil
        end
    end
end

-- Drawing tracers (optional)
local function canDraw()
    local ok = pcall(function() return typeof(Drawing)=="table" or type(Drawing)=="table" end)
    return ok
end
local function getTracer(char)
    if M.tracers[char] and M.tracers[char].__obj then return M.tracers[char] end
    if not canDraw() then return nil end
    local ok,obj = pcall(function() return Drawing.new("Line") end)
    if not ok or not obj then return nil end
    obj.Visible=false; obj.Thickness=1; obj.Transparency=1
    M.tracers[char] = {__obj=obj}
    return M.tracers[char]
end
local function hideTracer(char)
    local t=M.tracers[char]; if t and t.__obj then pcall(function() t.__obj.Visible=false end) end
end
local function destroyTracer(char)
    local t=M.tracers[char]; if t and t.__obj then pcall(function() t.__obj:Remove() end) end; M.tracers[char]=nil
end

local function rowTextFor(t, dist)
    local parts = {}
    if C.espName then
        local nm
        if t.isBot then nm = "[BOT] "..tostring(t.char.Name or "Bot")
        else nm = (t.player and (t.player.DisplayName or t.player.Name)) or t.char.Name or "?" end
        table.insert(parts, tostring(nm))
    end
    if C.espHealth and t.hp then
        local mhp = t.mhp or 100
        table.insert(parts, string.format("%d/%d HP", math.max(math.floor(t.hp + 0.5), 0), math.floor(mhp + 0.5)))
    end
    if C.espWeapon and t.weapon then table.insert(parts, "["..tostring(t.weapon).."]") end
    if C.espDist then table.insert(parts, tostring(math.floor(dist)).."m") end
    return table.concat(parts, " ")
end

local function updateESP(cam)
    local camPos = cam.CFrame.Position
    clearEspDead()
    for _,e in pairs(M.esp) do hideEsp(e) end
    for char,_ in pairs(M.tracers) do hideTracer(char) end
    if not C.esp then M.stats.shown=0; return end

    local shown=0
    local center = Vector2.new(cam.ViewportSize.X/2, cam.ViewportSize.Y/2)
    for _,t in ipairs(M.cache) do
        if t.char and t.root and t.char.Parent and (not t.friendly or C.espTeam) and (not t.isBot or C.espBots) then
            local dist = (t.root.Position - camPos).Magnitude
            if dist <= C.maxDistance then
                local e = ensureEsp(t.char)
                local col = colorFor(t)
                if e.hl then
                    pcall(function()
                        e.hl.Adornee = t.char
                        e.hl.FillColor = col
                        e.hl.OutlineColor = col
                        e.hl.Enabled = C.espBox == true
                    end)
                end
                if e.bb and e.tl then
                    pcall(function()
                        local txt = rowTextFor(t, dist)
                        e.tl.Text = txt
                        e.tl.TextColor3 = col
                        e.bb.Adornee = t.root
                        e.bb.Enabled = txt ~= ""
                    end)
                end
                if C.espTracer then
                    local tr = getTracer(t.char)
                    if tr and tr.__obj then
                        local sp,on = cam:WorldToViewportPoint(t.root.Position)
                        if on and sp.Z>0 then
                            pcall(function()
                                tr.__obj.From = center
                                tr.__obj.To = Vector2.new(sp.X, sp.Y)
                                tr.__obj.Color = col
                                tr.__obj.Visible = true
                            end)
                        end
                    end
                end
                shown=shown+1
            end
        end
    end
    M.stats.shown = shown
end

-- ===== ESP: WORLD (cores / resources / shops) =====
local function ensureItemEsp(inst, kind, withHl)
    local e = M.itemEsp[inst]
    if e and e.bb and aliveObj(e.bb) and e.tl and aliveObj(e.tl) and e.kind == kind then return e end
    if e then
        pcall(function() if e.bb then e.bb:Destroy() end end)
        pcall(function() if e.hl then e.hl:Destroy() end end)
    end
    e = {kind=kind}
    local parent = M.screenGui; if not aliveObj(parent) then parent=getGuiParent() end
    local okB,bb = pcall(function()
        local b=Instance.new("BillboardGui")
        b.Name="BW_"..kind b.AlwaysOnTop=true b.Size=UDim2.new(0,230,0,28) b.StudsOffset=Vector3.new(0,2.5,0) b.Enabled=false b.Parent=parent
        local t=Instance.new("TextLabel") t.Name="T" t.BackgroundTransparency=1 t.Size=UDim2.fromScale(1,1)
        t.TextColor3=COL_CORE t.TextStrokeTransparency=0.15 t.Font=FONT_BOLD t.TextSize=12 t.Text="" t.Parent=b
        e.tl=t; return b
    end)
    if okB then e.bb=bb end
    if withHl then
        local okH,hl = pcall(function()
            local h=Instance.new("Highlight") h.Name="BW_WH" h.Adornee=inst h.FillTransparency=0.65 h.OutlineTransparency=0.05
            h.DepthMode=Enum.HighlightDepthMode.AlwaysOnTop h.Enabled=false h.Parent=parent; return h
        end)
        if okH then e.hl=hl end
    end
    M.itemEsp[inst]=e
    return e
end
local function updateWorldESP(cam)
    local camPos = cam.CFrame.Position
    -- hide all first
    for _,e in pairs(M.itemEsp) do
        pcall(function() if e.bb then e.bb.Enabled=false end end)
        pcall(function() if e.hl then e.hl.Enabled=false end end)
    end
    local seen = {}
    local nCores, nRes, nShops = 0, 0, 0
    if C.esp then
        if C.espCores then
            for _,c in ipairs(M.coreCache) do
                local dist = (c.pos - camPos).Magnitude
                if dist <= C.maxDistance then
                    seen[c.inst]=true
                    local e = ensureItemEsp(c.inst, "core", true)
                    local col = C.teamColors and teamColor(c.team) or COL_CORE
                    if e.bb then
                        pcall(function()
                            e.bb.Adornee = c.part
                            e.bb.Enabled = true
                            local hp = c.hp and (" · "..tostring(math.floor(c.hp+0.5)).." HP") or ""
                            setText(e.tl, "CORE "..(c.team ~= "" and ("["..c.team.."]") or "")..hp.." · "..tostring(math.floor(dist)).."m")
                            e.tl.TextColor3 = col
                        end)
                    end
                    if e.hl then
                        pcall(function()
                            e.hl.Adornee = c.inst
                            e.hl.FillColor = col
                            e.hl.OutlineColor = col
                            e.hl.Enabled = true
                        end)
                    end
                    nCores = nCores + 1
                end
            end
        end
        if C.espResources then
            for _,r in ipairs(M.resCache) do
                local dist = (r.pos - camPos).Magnitude
                if dist <= C.maxDistance then
                    seen[r.inst]=true
                    local e = ensureItemEsp(r.inst, "res", false)
                    if e.bb then
                        pcall(function()
                            e.bb.Adornee = r.part
                            e.bb.Enabled = true
                            local hp = r.hp and (" · "..tostring(math.floor(r.hp+0.5)).." HP") or ""
                            setText(e.tl, "RES "..(r.name ~= "" and r.name or "Resource")..hp.." · "..tostring(math.floor(dist)).."m")
                            e.tl.TextColor3 = COL_RES
                        end)
                    end
                    nRes = nRes + 1
                end
            end
        end
        if C.espShops then
            for _,s in ipairs(M.shopCache) do
                local dist = (s.pos - camPos).Magnitude
                if dist <= math.min(C.maxDistance, 1500) then
                    seen[s.inst]=true
                    local e = ensureItemEsp(s.inst, "shop", false)
                    if e.bb then
                        pcall(function()
                            e.bb.Adornee = s.part
                            e.bb.Enabled = true
                            setText(e.tl, "SHOP "..(s.name ~= "" and s.name or "").." · "..tostring(math.floor(dist)).."m")
                            e.tl.TextColor3 = COL_SHOP
                        end)
                    end
                    nShops = nShops + 1
                end
            end
        end
    end
    for inst,e in pairs(M.itemEsp) do
        if not seen[inst] or not aliveObj(inst) then
            pcall(function() if e.bb then e.bb:Destroy() end end)
            pcall(function() if e.hl then e.hl:Destroy() end end)
            M.itemEsp[inst]=nil
        end
    end
    M.stats.cores = nCores
    M.stats.resources = nRes
    M.stats.shops = nShops
end

-- ===== UTIL (movement / vision) =====
local function getHumanoid()
    local ch = getChar(LP)
    return ch and ch:FindFirstChildOfClass("Humanoid") or nil
end
local function applyHumanoidMods()
    local hum = getHumanoid()
    if not hum then return end
    pcall(function()
        if C.speedEnabled then
            if not M._baseSpeed then M._baseSpeed = hum.WalkSpeed end
            if hum.WalkSpeed ~= C.walkSpeed then hum.WalkSpeed = C.walkSpeed end
        elseif M._baseSpeed then
            hum.WalkSpeed = M._baseSpeed; M._baseSpeed = nil
        end
    end)
    pcall(function()
        if C.jumpEnabled then
            if not M._baseJump then M._baseJump = hum.JumpPower end
            hum.UseJumpPower = true
            if hum.JumpPower ~= C.jumpPower then hum.JumpPower = C.jumpPower end
        elseif M._baseJump then
            hum.JumpPower = M._baseJump; M._baseJump = nil
        end
    end)
end
local function setNoclip(on)
    if M.noclipConn then pcall(function() M.noclipConn:Disconnect() end) M.noclipConn=nil end
    if not on then
        for p in pairs(M._noclipParts) do pcall(function() p.CanCollide = true end) M._noclipParts[p]=nil end
        return
    end
    M.noclipConn = RunService.Stepped:Connect(function()
        if not M.alive or not C.noclip then return end
        local ch = getChar(LP)
        if not ch then return end
        for _,p in ipairs(ch:GetDescendants()) do
            if p:IsA("BasePart") and p.CanCollide then
                M._noclipParts[p]=true; pcall(function() p.CanCollide = false end)
            end
        end
    end)
    table.insert(M.connections, M.noclipConn)
end
local XRAY_T = 0.6
local function setXray(on)
    M.xrayOn = on == true
    for _,obj in ipairs(workspace:GetDescendants()) do
        local okB, isB = pcall(function() return obj:IsA("BasePart") end)
        if okB and isB and not (LP.Character and obj:IsDescendantOf(LP.Character)) then
            if M.xrayOn then
                if not obj:GetAttribute("__bwhxray") then
                    pcall(function() obj:SetAttribute("__bwhxray", true) obj:SetAttribute("__bwhlt", obj.LocalTransparencyModifier) end)
                end
                pcall(function() obj.LocalTransparencyModifier = XRAY_T end)
            else
                local ok, had = pcall(function() return obj:GetAttribute("__bwhxray") end)
                if ok and had then
                    local ok2, oldT = pcall(function() return obj:GetAttribute("__bwhlt") end)
                    pcall(function() obj.LocalTransparencyModifier = (ok2 and oldT) or 0; obj:SetAttribute("__bwhxray", nil); obj:SetAttribute("__bwhlt", nil) end)
                end
            end
        end
    end
end

local UI = {controls={}, conns={}, status=nil, substatus=nil, toast=nil, toastTok=0, fov=nil, tab="ESP"}
local function uiconnect(sig, fn)
    local ok, c = pcall(function() return sig:Connect(fn) end)
    if ok and c then UI.conns[#UI.conns+1] = c; return c end
    return nil
end
local toast

local function tpToCore(enemy)
    local ch = getChar(LP)
    local hrp = ch and getPart(ch, {"HumanoidRootPart","UpperTorso","Torso"})
    if not hrp then toast("No character") return false end
    local mine = myTeam()
    local best, bestD = nil, math.huge
    for _,c in ipairs(M.coreCache) do
        local ct = c.team
        local ok = false
        if enemy then
            ok = (ct ~= "" and mine ~= "" and ct ~= mine)
        else
            ok = (ct ~= "" and mine ~= "" and ct == mine)
        end
        if ok and (not c.hp or c.hp > 0) then
            local d = (c.pos - hrp.Position).Magnitude
            if d < bestD then bestD = d; best = c end
        end
    end
    if not best then toast(enemy and "No enemy core" or "No own core") return false end
    pcall(function() hrp.CFrame = CFrame.new(best.pos + Vector3.new(0, 6, 0)) end)
    toast((enemy and "TP enemy core [" or "TP own core [")..best.team.."]")
    return true
end
local function tpToResource()
    local ch = getChar(LP)
    local hrp = ch and getPart(ch, {"HumanoidRootPart","UpperTorso","Torso"})
    if not hrp then toast("No character") return false end
    local best, bestD = nil, math.huge
    for _,r in ipairs(M.resCache) do
        if not r.hp or r.hp > 0 then
            local d = (r.pos - hrp.Position).Magnitude
            if d < bestD then bestD = d; best = r end
        end
    end
    if not best then toast("No generator found") return false end
    pcall(function() hrp.CFrame = CFrame.new(best.pos + Vector3.new(0, 4, 0)) end)
    toast("TP generator "..tostring(best.name ~= "" and best.name or ""))
    return true
end

-- ===== UI =====
local COLORS = {
    bg      = Color3.fromRGB(10, 12, 16),
    panel   = Color3.fromRGB(18, 21, 28),
    panel2  = Color3.fromRGB(26, 30, 38),
    panel3  = Color3.fromRGB(34, 40, 52),
    line    = Color3.fromRGB(48, 56, 72),
    accent  = Color3.fromRGB(88, 226, 166),
    accent2 = Color3.fromRGB(120, 170, 255),
    text    = Color3.fromRGB(236, 240, 246),
    dim     = Color3.fromRGB(145, 154, 170),
    muted   = Color3.fromRGB(95, 103, 118),
    green   = Color3.fromRGB(88, 226, 166),
    red     = Color3.fromRGB(255, 96, 110),
    amber   = Color3.fromRGB(255, 196, 92),
    dark    = Color3.fromRGB(10, 12, 16),
    white   = Color3.fromRGB(255,255,255),
}
local function mk(class, props, parent)
    local okI, i = pcall(Instance.new, class)
    if not okI or not i then return nil end
    for k,v in pairs(props or {}) do
        local ok = pcall(function() i[k]=v end)
        if not ok then
            if not M._mkWarnSet then M._mkWarnSet = {} end
            local key = tostring(class).."."..tostring(k)
            if not M._mkWarnSet[key] then M._mkWarnSet[key] = true; warn("[BLOCK WARS HUB v1.6] UI unsupported prop "..key) end
        end
    end
    if parent then pcall(function() i.Parent=parent end) end
    return i
end
local function corner(i,r)
    if not i then return nil end
    local ok,c = pcall(Instance.new,"UICorner"); if not ok or not c then return nil end
    pcall(function() c.CornerRadius=UDim.new(0,r); c.Parent=i end); return c
end
local function stroke(i,col,th,tr)
    if not i then return nil end
    local ok,s = pcall(Instance.new,"UIStroke"); if not ok or not s then return nil end
    pcall(function() s.Color=col; s.Thickness=th or 1; s.Transparency=tr or 0; s.ApplyStrokeMode=Enum.ApplyStrokeMode.Border; s.Parent=i end); return s
end
local function pad(i,l,t,r,b)
    if not i then return nil end
    local ok,p = pcall(Instance.new,"UIPadding"); if not ok or not p then return nil end
    pcall(function()
        p.PaddingLeft=UDim.new(0,l or 0); p.PaddingTop=UDim.new(0,t or 0)
        p.PaddingRight=UDim.new(0,r or l or 0); p.PaddingBottom=UDim.new(0,b or t or 0)
        p.Parent=i
    end)
    return p
end
function toast(msg)
    if not UI.toast then return end
    local t = tostring(msg)
    pcall(function() UI.toast.Text = t; UI.toast.Visible = true; UI.toast.TextTransparency = 0 end)
    UI.toastTok = (UI.toastTok or 0) + 1
    local tok = UI.toastTok
    task.delay(1.8, function()
        if UI.toastTok == tok and UI.toast then
            pcall(function() UI.toast.Visible = false end)
        end
    end)
end
local function markDirty() M.saveDirty=true; M.saveAt=os.clock()+2 end
local function saveCfg(silent)
    if type(writefile)~="function" then if not silent then toast("Save unavailable") end return false end
    local ok=pcall(function()
        if type(isfolder)=="function" and not isfolder(CONFIG_FOLDER) and type(makefolder)=="function" then makefolder(CONFIG_FOLDER) end
        writefile(CONFIG_PATH, HttpService:JSONEncode(C))
    end)
    if not ok then if not silent then toast("Save failed") end return false end
    if not silent then toast("Config saved") end
    return true
end
local function loadCfg(silent)
    if type(readfile)~="function" or type(isfile)~="function" or not isfile(CONFIG_PATH) then if not silent then toast("No config found") end return false end
    local ok,data = pcall(function() return HttpService:JSONDecode(readfile(CONFIG_PATH)) end)
    if not ok or type(data)~="table" then if not silent then toast("Invalid config") end return false end
    for k,v in pairs(DEFAULTS) do if data[k]~=nil and type(data[k])==type(v) then C[k]=data[k] end end
    sanitize(); if UI.refreshAll then UI.refreshAll() end
    if not silent then toast("Config loaded") end
    return true
end
local function resetCfg()
    for k,v in pairs(DEFAULTS) do C[k]=v end
    sanitize(); if UI.refreshAll then UI.refreshAll() end; markDirty(); toast("Settings reset")
end
local function disableAll()
    C.esp=false; C.aimbot=false; C.showFov=false
    C.espBox=false; C.espName=false; C.espHealth=false; C.espDist=false; C.espWeapon=false
    C.espTeam=false; C.espBots=false; C.espTracer=false; C.espCores=false; C.espResources=false; C.espShops=false
    C.aimArmedOnly=false
    C.speedEnabled=false; C.jumpEnabled=false; C.noclip=false; C.xray=false; C.camFov=70
    if UI.refreshAll then UI.refreshAll() end; markDirty(); toast("All features disabled")
end

local BASE_W,BASE_H = 430, 620
local function statusText()
    local aimS = "OFF"
    if C.aimbot then
        if M.stats.adsPause then aimS = "ADS PAUSE"
        elseif M.stats.aim then aimS = "LOCK" else aimS = "NO TARGET" end
    end
    return "Team: "..tostring(M.stats.team)
        .."  |  Players: "..tostring(M.stats.players)
        .."  |  Bots: "..tostring(M.stats.bots or 0)
        .."\nEnemies: "..tostring(M.stats.enemies)
        .."  |  ESP: "..tostring(M.stats.shown)
        .."  |  Cores: "..tostring(M.stats.cores)
        .."  |  Res: "..tostring(M.stats.resources)
        .."  |  Aim: "..aimS
end
local function subStatusText()
    local aimS = "Aim OFF"
    local aimCol = COLORS.muted
    if C.aimbot then
        if M.stats.adsPause then aimS = "Aim: ADS pause"; aimCol = COLORS.amber
        elseif M.stats.aim then aimS = "Aim: LOCK"; aimCol = COLORS.green
        else aimS = "Aim: searching"; aimCol = COLORS.amber end
    end
    local espS = C.esp and "ESP ON" or "ESP OFF"
    return espS, aimS, aimCol
end

local function buildUI()
    UI.controls = {}; UI.status = nil; UI.substatus = nil; UI.toast = nil; UI.fov = nil; UI.refreshAll = nil; UI.floatDot = nil
    local overlay = makeLayer("BlockWarsFov", true, 998, 0)
    M.overlayGui = overlay
    local aimCircle = nil
    if overlay then
        aimCircle = mk("Frame",{AnchorPoint=Vector2.new(0.5,0.5),Position=UDim2.fromScale(0.5,0.5),Size=UDim2.fromOffset(240,240),BackgroundTransparency=1,Visible=false,ZIndex=1}, overlay)
        pcall(function()
            local st=Instance.new("UIStroke") st.Color=Color3.fromRGB(88,226,166) st.Thickness=1.5 st.Transparency=0.2 st.ApplyStrokeMode=Enum.ApplyStrokeMode.Border st.Parent=aimCircle
        end)
        pcall(function()
            local dot = Instance.new("Frame") dot.AnchorPoint=Vector2.new(0.5,0.5) dot.Position=UDim2.fromScale(0.5,0.5) dot.Size=UDim2.fromOffset(2,2) dot.BackgroundColor3=Color3.fromRGB(88,226,166) dot.BackgroundTransparency=0.35 dot.BorderSizePixel=0 dot.Parent=aimCircle
            local c=Instance.new("UICorner") c.CornerRadius=UDim.new(1,0) c.Parent=dot
        end)
    end
    UI.fov = aimCircle

    -- PlayerGui first (always renders); gethui/CoreGui only as fallback. Never fatal.
    local sg = makeLayer("BlockWarsHub", false, 999, 3)
    if not sg then error("could not parent ScreenGui (PlayerGui/gethui unavailable)") end
    M.screenGui = sg
    local uiScale = nil
    pcall(function() uiScale = Instance.new("UIScale"); uiScale.Scale=1; uiScale.Parent=sg end)
    M.uiScale = uiScale
    local function applyScale()
        local cam=workspace.CurrentCamera; local vp = cam and cam.ViewportSize or Vector2.new(390,844)
        local sc = math.clamp(math.min((vp.X-24)/BASE_W,(vp.Y-24)/BASE_H), 0.55, 1.35)
        if uiScale then pcall(function() if math.abs(uiScale.Scale-sc)>0.001 then uiScale.Scale=sc end end) end
        task.defer(function() if M.window then pcall(clampToScreen,M.window,8) end if M.floatBtn then pcall(clampToScreen,M.floatBtn,10) end end)
    end
    pcall(applyScale)
    local vpConn=nil
    local function bindCam(cam)
        if vpConn then pcall(function() vpConn:Disconnect() end) vpConn=nil end
        if not cam then return end
        local okC, c = pcall(function() return cam:GetPropertyChangedSignal("ViewportSize"):Connect(applyScale) end)
        if okC and c then vpConn = c; table.insert(UI.conns, c) end
    end
    pcall(bindCam, workspace.CurrentCamera)
    uiconnect(workspace:GetPropertyChangedSignal("CurrentCamera"), function() task.wait(0.05) pcall(applyScale); pcall(bindCam, workspace.CurrentCamera) end)

    -- window + floating B button exist before any tab/content work
    local win = mk("Frame",{Name="Window",Size=UDim2.fromOffset(BASE_W,BASE_H),AnchorPoint=Vector2.new(0.5,0.5),Position=UDim2.fromScale(0.5,0.5),BackgroundColor3=COLORS.bg,BorderSizePixel=0,Active=true,Visible=true,ZIndex=2,ClipsDescendants=true}, sg)
    corner(win,18); stroke(win,COLORS.line,1,0); M.window=win
    mk("Frame",{Name="TopAccent",Size=UDim2.new(1,0,0,2),BackgroundColor3=COLORS.accent,BorderSizePixel=0,ZIndex=3}, win)

    local floatBtn = mk("TextButton",{Name="BWFloat",Size=UDim2.fromOffset(58,58),Position=UDim2.new(1,-72,0,14),BackgroundColor3=COLORS.panel,Text="",BorderSizePixel=0,Active=true,AutoButtonColor=false,ZIndex=10}, sg)
    corner(floatBtn,16); stroke(floatBtn,COLORS.accent,1.5,0.1); M.floatBtn=floatBtn
    mk("TextLabel",{Size=UDim2.new(1,0,0,22),Position=UDim2.new(0,0,0,10),BackgroundTransparency=1,Text="BW",TextColor3=COLORS.accent,Font=FONT_BOLD,TextSize=18,TextXAlignment=Enum.TextXAlignment.Center,ZIndex=11}, floatBtn)
    local floatDot = mk("Frame",{Size=UDim2.fromOffset(8,8),Position=UDim2.new(0.5,-4,1,-14),BackgroundColor3=COLORS.muted,BorderSizePixel=0,ZIndex=11}, floatBtn)
    corner(floatDot,4)
    UI.floatDot = floatDot

    local header = mk("Frame",{Name="Header",Size=UDim2.new(1,0,0,74),BackgroundColor3=COLORS.panel,BorderSizePixel=0,Active=true,ZIndex=3}, win)
    mk("Frame",{Size=UDim2.new(1,0,0,1),Position=UDim2.new(0,0,1,-1),BackgroundColor3=COLORS.line,BorderSizePixel=0,ZIndex=3}, header)
    mk("TextLabel",{Size=UDim2.new(1,-140,0,24),Position=UDim2.new(0,16,0,10),BackgroundTransparency=1,Text="BLOCK WARS",TextColor3=COLORS.text,Font=FONT_BOLD,TextSize=20,TextXAlignment=Enum.TextXAlignment.Left,ZIndex=4}, header)
    mk("TextLabel",{Size=UDim2.new(0,52,0,18),Position=UDim2.new(0,146,0,14),BackgroundColor3=COLORS.panel3,Text="v1.6",TextColor3=COLORS.accent,Font=FONT_BOLD,TextSize=11,TextXAlignment=Enum.TextXAlignment.Center,ZIndex=4}, header)
    corner(header:FindFirstChildOfClass("TextLabel") and nil or nil, 0)
    -- version pill
    for _,ch in ipairs(header:GetChildren()) do if ch:IsA("TextLabel") and ch.Text=="v1.6" then corner(ch,8) end end
    local subLine = mk("TextLabel",{Name="SubLine",Size=UDim2.new(1,-140,0,16),Position=UDim2.new(0,16,0,36),BackgroundTransparency=1,Text="Client-side · everything OFF by default",TextColor3=COLORS.dim,Font=FONT_UI,TextSize=12,TextXAlignment=Enum.TextXAlignment.Left,ZIndex=4}, header)
    local liveLine = mk("TextLabel",{Name="LiveLine",Size=UDim2.new(1,-140,0,16),Position=UDim2.new(0,16,0,52),BackgroundTransparency=1,Text="ESP OFF · Aim OFF",TextColor3=COLORS.muted,Font=FONT_MED,TextSize=11,TextXAlignment=Enum.TextXAlignment.Left,ZIndex=4}, header)
    UI.substatus = liveLine

    local closeBtn = mk("TextButton",{Size=UDim2.fromOffset(42,42),Position=UDim2.new(1,-54,0,16),BackgroundColor3=COLORS.panel2,Text="×",TextColor3=COLORS.text,Font=FONT_BOLD,TextSize=20,BorderSizePixel=0,AutoButtonColor=false,Active=true,ZIndex=5}, header)
    corner(closeBtn,12); stroke(closeBtn,COLORS.line,1,0)
    local miniBtn = mk("TextButton",{Size=UDim2.fromOffset(42,42),Position=UDim2.new(1,-102,0,16),BackgroundColor3=COLORS.panel2,Text="—",TextColor3=COLORS.dim,Font=FONT_BOLD,TextSize=16,BorderSizePixel=0,AutoButtonColor=false,Active=true,ZIndex=5}, header)
    corner(miniBtn,12); stroke(miniBtn,COLORS.line,1,0)

    local toastLabel = mk("TextLabel",{Name="Toast",AnchorPoint=Vector2.new(0.5,1),Size=UDim2.new(1,-32,0,38),Position=UDim2.new(0.5,0,1,-14),BackgroundColor3=COLORS.panel3,BackgroundTransparency=0.04,Text="",TextColor3=COLORS.text,Font=FONT_BOLD,TextSize=13,BorderSizePixel=0,Visible=false,ZIndex=30}, win)
    corner(toastLabel,12); stroke(toastLabel,COLORS.accent,1,0.35); UI.toast=toastLabel

    -- tabs + controls isolated: one bad property/control cannot abort the window
    local okTabs, tabsErr = pcall(function()
        local tabBar = mk("Frame",{Name="TabBar",Size=UDim2.new(1,-24,0,44),Position=UDim2.new(0,12,0,84),BackgroundColor3=COLORS.panel,BorderSizePixel=0,ZIndex=3}, win)
        corner(tabBar,12); stroke(tabBar,COLORS.line,1,0)
        pad(tabBar,4,4,4,4)
        local pages, tabBtns = {}, {}
        local tabNames = {"ESP","Aimbot","Util","Config"}
        for i,name in ipairs(tabNames) do
            local btn = mk("TextButton",{Size=UDim2.new(0.25,-3,1,0),Position=UDim2.new((i-1)*0.25, (i==1 and 0 or 3), 0, 0),BackgroundColor3=COLORS.panel2,Text=name,TextColor3=COLORS.dim,Font=FONT_BOLD,TextSize=13,BorderSizePixel=0,AutoButtonColor=false,Active=true,ZIndex=4}, tabBar)
            corner(btn,9)
            local page = mk("ScrollingFrame",{Name="Page_"..name,Size=UDim2.new(1,0,1,-140),Position=UDim2.new(0,0,0,136),BackgroundTransparency=1,BorderSizePixel=0,ScrollBarThickness=3,ScrollBarImageColor3=COLORS.accent,CanvasSize=UDim2.new(0,0,0,0),AutomaticCanvasSize=Enum.AutomaticSize.Y,ScrollingDirection=Enum.ScrollingDirection.Y,Visible=false,ZIndex=2}, win)
            local inner = mk("Frame",{Name="Inner",Size=UDim2.new(1,-24,0,0),Position=UDim2.new(0,12,0,6),BackgroundTransparency=1,AutomaticSize=Enum.AutomaticSize.Y}, page)
            local lay = mk("UIListLayout",{}, inner)
            pcall(function() lay.Padding=UDim.new(0,8); lay.SortOrder=Enum.SortOrder.LayoutOrder end)
            mk("Frame",{Size=UDim2.new(1,0,0,10),BackgroundTransparency=1,LayoutOrder=9999}, inner)
            pages[name]={page=page,inner=inner,order=0}; tabBtns[name]=btn
        end

        local function selectTab(name)
            UI.tab = name
            for n,p in pairs(pages) do
                p.page.Visible = (n==name)
                local b=tabBtns[n]
                if b then
                    b.BackgroundColor3 = (n==name) and COLORS.accent or COLORS.panel
                    b.TextColor3 = (n==name) and COLORS.dark or COLORS.dim
                end
            end
        end
        for n,b in pairs(tabBtns) do if b then uiconnect(b.Activated, function() selectTab(n) end) end end

        local function rowOf(tabName,hh) local p=pages[tabName]; p.order=p.order+1; local r=mk("Frame",{Size=UDim2.new(1,0,0,hh),BackgroundColor3=COLORS.panel,BorderSizePixel=0,LayoutOrder=p.order},p.inner); corner(r,12); stroke(r,COLORS.line,1,0.25); return r end
        local function section(tab,text)
            local p=pages[tab]; p.order=p.order+1
            local r=mk("Frame",{Size=UDim2.new(1,0,0,26),BackgroundTransparency=1,LayoutOrder=p.order},p.inner)
            mk("TextLabel",{Size=UDim2.new(1,0,1,0),Position=UDim2.new(0,4,0,0),BackgroundTransparency=1,Text=string.upper(text),TextColor3=COLORS.dim,Font=FONT_BOLD,TextSize=11,TextXAlignment=Enum.TextXAlignment.Left},r)
            return r
        end
        local function toggle(tab,key,title,desc)
            local h = desc and 72 or 52
            local r=rowOf(tab, h)
            local btn=mk("TextButton",{Size=UDim2.new(1,0,1,0),BackgroundTransparency=1,Text="",AutoButtonColor=false,Active=true,ZIndex=4},r)
            mk("TextLabel",{Size=UDim2.new(1,-90,0,20),Position=UDim2.new(0,14,0, desc and 10 or 16),BackgroundTransparency=1,Text=title,TextColor3=COLORS.text,Font=FONT_MED,TextSize=14,TextXAlignment=Enum.TextXAlignment.Left,TextTruncate=Enum.TextTruncate.AtEnd,ZIndex=3},r)
            if desc then mk("TextLabel",{Size=UDim2.new(1,-90,0,30),Position=UDim2.new(0,14,0,32),BackgroundTransparency=1,Text=desc,TextColor3=COLORS.dim,Font=FONT_UI,TextSize=11,TextXAlignment=Enum.TextXAlignment.Left,TextYAlignment=Enum.TextYAlignment.Top,TextWrapped=true,ZIndex=3},r) end
            local sw=mk("Frame",{Size=UDim2.fromOffset(52,30),Position=UDim2.new(1,-66,0.5,-15),BackgroundColor3=COLORS.panel3,BorderSizePixel=0,ZIndex=3},r) corner(sw,15); stroke(sw,COLORS.line,1,0.2)
            local knob=mk("Frame",{Size=UDim2.fromOffset(22,22),Position=UDim2.new(0,4,0.5,-11),BackgroundColor3=COLORS.white,BorderSizePixel=0,ZIndex=4},sw) corner(knob,11)
            local stLbl=mk("TextLabel",{Size=UDim2.fromOffset(34,14),Position=UDim2.new(1,-104,0.5,-7),BackgroundTransparency=1,Text="OFF",TextColor3=COLORS.muted,Font=FONT_BOLD,TextSize=10,TextXAlignment=Enum.TextXAlignment.Right,ZIndex=3},r)
            local function refresh()
                local on=C[key]==true
                sw.BackgroundColor3 = on and COLORS.green or COLORS.panel3
                knob.Position = on and UDim2.new(1,-26,0.5,-11) or UDim2.new(0,4,0.5,-11)
                knob.BackgroundColor3 = on and COLORS.dark or COLORS.white
                stLbl.Text = on and "ON" or "OFF"
                stLbl.TextColor3 = on and COLORS.green or COLORS.muted
            end
            UI.controls[key]={set=function() refresh() end}
            if btn then uiconnect(btn.Activated,function() C[key]=not C[key]; refresh(); markDirty() end) end
            refresh()
        end
        local function slider(tab,key,title,minV,maxV,step,suffix)
            local r=rowOf(tab,88)
            mk("TextLabel",{Size=UDim2.new(1,-110,0,20),Position=UDim2.new(0,14,0,10),BackgroundTransparency=1,Text=title,TextColor3=COLORS.text,Font=FONT_MED,TextSize=14,TextXAlignment=Enum.TextXAlignment.Left,ZIndex=3},r)
            local val=mk("TextLabel",{Size=UDim2.fromOffset(90,20),Position=UDim2.new(1,-104,0,10),BackgroundTransparency=1,Text="",TextColor3=COLORS.accent,Font=FONT_BOLD,TextSize=13,TextXAlignment=Enum.TextXAlignment.Right,ZIndex=3},r)
            local track=mk("Frame",{Size=UDim2.new(1,-28,0,34),Position=UDim2.new(0,14,0,42),BackgroundTransparency=1,Active=true,ZIndex=4},r)
            local bar=mk("Frame",{Size=UDim2.new(1,0,0,8),Position=UDim2.new(0,0,0.5,-4),BackgroundColor3=COLORS.panel3,BorderSizePixel=0,ZIndex=3},track) corner(bar,4)
            local fill=mk("Frame",{Size=UDim2.new(0,0,1,0),BackgroundColor3=COLORS.accent,BorderSizePixel=0,ZIndex=4},bar) corner(fill,4)
            local knob=mk("Frame",{Size=UDim2.fromOffset(22,22),AnchorPoint=Vector2.new(0.5,0.5),Position=UDim2.new(0,0,0.5,0),BackgroundColor3=COLORS.white,BorderSizePixel=0,ZIndex=5},track) corner(knob,11); stroke(knob,COLORS.accent,1,0.4)
            local function fmt(v) if step>=1 then return tostring(math.floor(v+0.5))..(suffix or "") end return string.format("%.2f",v)..(suffix or "") end
            local function set(v) v=math.clamp(tonumber(v) or minV,minV,maxV); if step>=1 then v=math.floor(v/step+0.5)*step else v=math.floor(v/step+0.5)*step end; v=math.clamp(v,minV,maxV); C[key]=v; local a=(v-minV)/math.max(maxV-minV,0.001); fill.Size=UDim2.new(a,0,1,0); knob.Position=UDim2.new(a,0,0.5,0); val.Text=fmt(v) end
            local function fromX(x) local ax=track.AbsolutePosition.X; local aw=math.max(track.AbsoluteSize.X,1); set(minV + math.clamp((x-ax)/aw,0,1)*(maxV-minV)) end
            local dragging=false
            if track then
                uiconnect(track.InputBegan,function(input) if input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch then dragging=true; fromX(input.Position.X); markDirty() end end)
                uiconnect(track.InputEnded,function(input) if input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch then dragging=false end end)
            end
            uiconnect(UIS.InputChanged,function(input) if dragging and (input.UserInputType==Enum.UserInputType.MouseMovement or input.UserInputType==Enum.UserInputType.Touch) then fromX(input.Position.X); markDirty() end end)
            UI.controls[key]={set=set}; set(C[key])
        end
        local function cycle(tab,key,title,options)
            local r=rowOf(tab,54)
            mk("TextLabel",{Size=UDim2.new(1,-170,0,20),Position=UDim2.new(0,14,0,17),BackgroundTransparency=1,Text=title,TextColor3=COLORS.text,Font=FONT_MED,TextSize=14,TextXAlignment=Enum.TextXAlignment.Left,ZIndex=3},r)
            local b=mk("TextButton",{Size=UDim2.fromOffset(146,36),Position=UDim2.new(1,-160,0.5,-18),BackgroundColor3=COLORS.panel2,Text="",TextColor3=COLORS.text,Font=FONT_BOLD,TextSize=13,BorderSizePixel=0,AutoButtonColor=false,Active=true,ZIndex=4},r) corner(b,10); stroke(b,COLORS.line,1,0.1)
            local function idx() for i,v in ipairs(options) do if v==C[key] then return i end end return 1 end
            local function refresh() b.Text=tostring(C[key]).."  ▾" end
            if b then uiconnect(b.Activated,function() local i=idx()%#options+1; C[key]=options[i]; refresh(); markDirty() end) end
            UI.controls[key]={set=function() refresh() end}; refresh()
        end
        local function actionBtn(tab,title,kind,fn)
            local r=rowOf(tab,52)
            r.BackgroundTransparency = 1
            pcall(function() r.UIStroke:Destroy() end)
            local bg,fg=COLORS.panel2,COLORS.text
            if kind=="primary" then bg,fg=COLORS.accent,COLORS.dark
            elseif kind=="danger" then bg,fg=COLORS.red,Color3.fromRGB(255,245,245)
            elseif kind=="warn" then bg,fg=COLORS.amber,COLORS.dark end
            local b=mk("TextButton",{Size=UDim2.new(1,0,1,0),BackgroundColor3=bg,Text=title,TextColor3=fg,Font=FONT_BOLD,TextSize=14,BorderSizePixel=0,AutoButtonColor=false,Active=true,ZIndex=4},r)
            corner(b,12)
            if kind~="primary" and kind~="danger" and kind~="warn" then stroke(b,COLORS.line,1,0.1) end
            if b then uiconnect(b.Activated,function() pcall(fn) end) end
            return b
        end
        local function note(tab,text,hh)
            local r=rowOf(tab,hh or 58)
            r.BackgroundColor3 = COLORS.panel2
            local l=mk("TextLabel",{Size=UDim2.new(1,-24,1,-10),Position=UDim2.new(0,12,0,5),BackgroundTransparency=1,Text=text,TextColor3=COLORS.dim,Font=FONT_UI,TextSize=12,TextWrapped=true,TextXAlignment=Enum.TextXAlignment.Left,TextYAlignment=Enum.TextYAlignment.Top,ZIndex=3},r)
            return l
        end

        section("ESP","Visibility")
        toggle("ESP","esp","Master ESP", "Turn on ESP rendering for enabled categories")
        toggle("ESP","espBox","Enemy highlight / box", "Chams highlight on enemy characters")
        toggle("ESP","espName","Show names", nil)
        toggle("ESP","espHealth","Show health", "Current / max HP")
        toggle("ESP","espDist","Show distance", nil)
        toggle("ESP","espWeapon","Show weapon", "Equipped tool name")
        section("ESP","Filters & world")
        toggle("ESP","espTeam","Show teammates", "Green for your team")
        toggle("ESP","espBots","Show bots (BrainBot)", "Workspace AI bots")
        toggle("ESP","teamColors","Use team colors", "Color by team where possible")
        toggle("ESP","espTracer","Tracer lines", "Needs Drawing; ignored if unavailable")
        toggle("ESP","espCores","Cores / bed spawns", "Team core HP and position")
        toggle("ESP","espResources","Resources / generators", "Breakable resource nodes")
        toggle("ESP","espShops","Shop NPCs", nil)
        slider("ESP","maxDistance","Max ESP distance",100,8000,100," st")

        section("Aimbot","Camera aim")
        toggle("Aimbot","aimbot","Master aimbot", "Camera aim assist (client-side)")
        toggle("Aimbot","aimOnlyArmed","Only while armed", "Aim only when you hold a Tool")
        toggle("Aimbot","aimArmedOnly","Target armed enemies only", "Skip enemies holding only a pickaxe")
        toggle("Aimbot","visibleOnly","Visible targets only", "Skip targets behind walls")
        toggle("Aimbot","sticky","Sticky target", "Stay on current target briefly")
        toggle("Aimbot","hardLock","Hard lock", "Snaps strongly (use lower smooth if needed)")
        toggle("Aimbot","aimPauseAds","Pause on ADS / zoom", "Do not fight weapon zoom/ADS camera")
        toggle("Aimbot","showFov","Show FOV circle", nil)
        section("Aimbot","Tuning")
        slider("Aimbot","aimFov","Aim FOV",30,700,10," px")
        slider("Aimbot","aimSmooth","Smoothness",0.01,1.0,0.01,"")
        slider("Aimbot","maxAimDistance","Max aim distance",50,8000,50," st")
        cycle("Aimbot","aimPart","Aim part", {"Head","Body"})

        section("Util","Movement")
        toggle("Util","speedEnabled","Enable speed", "Sets WalkSpeed while enabled")
        slider("Util","walkSpeed","WalkSpeed",16,150,1,"")
        toggle("Util","jumpEnabled","Enable jump power", "Sets JumpPower while enabled")
        slider("Util","jumpPower","JumpPower",50,300,5,"")
        toggle("Util","noclip","Noclip", "Client-side; server may correct")
        section("Util","Visual / teleport")
        toggle("Util","xray","X-Ray transparency", "Local transparency only")
        slider("Util","camFov","Camera FOV",60,120,1,"°")
        actionBtn("Util","TP to nearest enemy core","primary",function() tpToCore(true) end)
        actionBtn("Util","TP to own core",nil,function() tpToCore(false) end)
        actionBtn("Util","TP to nearest generator",nil,function() tpToResource() end)

        section("Config","Status")
        UI.status = note("Config","Status: loading...", 86)
        section("Config","Actions")
        actionBtn("Config","Save","primary",function() saveCfg(false) end)
        actionBtn("Config","Load",nil,function() loadCfg(false) end)
        actionBtn("Config","Reset","warn",function() resetCfg() end)
        actionBtn("Config","Disable all","warn",function() disableAll() end)
        actionBtn("Config","Unload","danger",function() M.unload() end)
        section("Config","Info")
        note("Config","Mobile: drag the BW button, tap to open/close. PC: RightShift toggles window. Everything stays OFF until you enable it.", 72)

        selectTab(UI.tab or "ESP")
        UI.refreshAll = function()
            sanitize()
            for k,ctrl in pairs(UI.controls) do if ctrl and ctrl.set then pcall(ctrl.set, C[k]) end end
            if UI.status then setText(UI.status, statusText()) end
            if UI.substatus then
                local espS, aimS, aimCol = subStatusText()
                setText(UI.substatus, espS.."  ·  "..aimS)
                pcall(function() UI.substatus.TextColor3 = (C.esp or C.aimbot) and COLORS.dim or COLORS.muted end)
            end
            if floatDot then
                local on = (C.esp==true or C.aimbot==true or C.speedEnabled==true or C.jumpEnabled==true or C.noclip==true or C.xray==true)
                pcall(function() floatDot.BackgroundColor3 = on and COLORS.green or COLORS.muted end)
            end
        end
    end)
    if not okTabs then
        warn("[BLOCK WARS HUB v1.6] tab build error: "..tostring(tabsErr))
        mk("TextLabel",{Size=UDim2.new(1,-32,0,72),Position=UDim2.new(0,16,0,88),BackgroundTransparency=1,Text="UI loaded with limited controls. Check console for the tab build error.",TextColor3=COLORS.red,Font=FONT_BOLD,TextSize=14,TextWrapped=true,TextXAlignment=Enum.TextXAlignment.Left,TextYAlignment=Enum.TextYAlignment.Top}, win)
        -- (tab build failed; window/float button still usable)
    end

    local function drag(handle, target, onTap)
        local dragging,mouseDrag,touch,dragging2,startPos,startUD=false,false,nil,false,nil,nil
        uiconnect(handle.InputBegan,function(input)
            if input.UserInputType==Enum.UserInputType.MouseButton1 then dragging,mouseDrag,touch,dragging2,startPos,startUD=true,true,nil,false,input.Position,target.Position
            elseif input.UserInputType==Enum.UserInputType.Touch then dragging,mouseDrag,touch,dragging2,startPos,startUD=true,false,input,false,input.Position,target.Position end
        end)
        uiconnect(UIS.InputChanged,function(input)
            if not dragging then return end
            local ok=(mouseDrag and input.UserInputType==Enum.UserInputType.MouseMovement) or ((not mouseDrag) and touch~=nil and input==touch)
            if not ok then return end
            local delta=input.Position-startPos
            if not dragging2 and delta.Magnitude>8 then dragging2=true end
            if dragging2 then
                local sc=(M.uiScale and M.uiScale.Scale) or 1; if sc<0.05 then sc=1 end
                target.Position = UDim2.new(startUD.X.Scale, startUD.X.Offset+delta.X/sc, startUD.Y.Scale, startUD.Y.Offset+delta.Y/sc)
            end
        end)
        uiconnect(UIS.InputEnded,function(input)
            if not dragging then return end
            if (mouseDrag and input.UserInputType==Enum.UserInputType.MouseButton1) or ((not mouseDrag) and touch~=nil and input==touch) then
                dragging=false; clampToScreen(target, target==floatBtn and 10 or 8); if not dragging2 and onTap then onTap() end
            end
        end)
    end
    if header then pcall(drag, header, win, nil) end
    if floatBtn then pcall(drag, floatBtn, floatBtn, function() win.Visible = not win.Visible end) end
    if closeBtn then uiconnect(closeBtn.Activated, function() win.Visible=false end) end
    if miniBtn then uiconnect(miniBtn.Activated, function() win.Visible=false end) end
    uiconnect(UIS.InputBegan,function(input,gp) if gp then return end if input.KeyCode==Enum.KeyCode.RightShift then win.Visible=not win.Visible end end)
    task.defer(function() pcall(clampToScreen,floatBtn,10); pcall(clampToScreen,win,8) end)
    return sg
end

local function uiAlive()
    local sg = M.screenGui
    if not sg then return false end
    local ok, par = pcall(function() return sg.Parent end)
    if not ok or par == nil then return false end
    local okD, d = pcall(function() return sg:IsDescendantOf(game) end)
    return (not okD) or d == true
end

local function ensureUI(force)
    if M._uiBuilding then return false end
    if not force and uiAlive() then return true end
    M._uiBuilding = true
    local okCall, res = pcall(function()
        if M.screenGui then pcall(function() M.screenGui:Destroy() end); M.screenGui = nil end
        if M.overlayGui then pcall(function() M.overlayGui:Destroy() end); M.overlayGui = nil end
        for _,c in ipairs(UI.conns) do pcall(function() c:Disconnect() end) end
        UI.conns = {}
        UI.controls = {}; UI.status = nil; UI.substatus = nil; UI.toast = nil; UI.fov = nil; UI.refreshAll = nil; UI.floatDot = nil
        M.window = nil; M.floatBtn = nil; M.uiScale = nil
        local ok, err = pcall(buildUI)
        if not ok then
            local tb = tostring(err)
            pcall(function() if debug and debug.traceback then tb = debug.traceback(tostring(err)) end end)
            local now = os.clock()
            if M._uiErrText ~= tb or now >= (M._uiErrLogAt or 0) then
                M._uiErrText = tb; M._uiErrLogAt = now + 8
                warn("[BLOCK WARS HUB v1.6] UI error: "..tb)
            end
            M.uiError = tb
            return false
        end
        if M.screenGui then
            local parName = "nil"
            pcall(function() parName = tostring(M.screenGui.Parent and M.screenGui.Parent.Name or "nil") end)
            print("[BLOCK WARS HUB v1.6] UI ready · parent="..parName)
            M.uiError = nil; M._uiErrText = nil
            if UI.refreshAll then pcall(UI.refreshAll) end
            return true
        end
        return false
    end)
    M._uiBuilding = false
    if not okCall then
        warn("[BLOCK WARS HUB v1.6] ensureUI: "..tostring(res))
        return false
    end
    return res == true
end

local function updateFov()
    if not UI.fov then return end
    local s=math.clamp(C.aimFov,30,700); local size=s*2
    if UI._fovSize~=size then UI._fovSize=size; UI.fov.Size=UDim2.fromOffset(size,size) end
    local vis=(C.showFov==true and C.aimbot==true)
    if UI._fovVis~=vis then UI._fovVis=vis; UI.fov.Visible=vis end
end

local function applyCameraFov()
    local cam = workspace.CurrentCamera; if not cam then return end
    local okC, curF = pcall(function() return tonumber(cam.FieldOfView) end)
    local cur = (okC and curF) or 70
    local wantRaw = tonumber(C.camFov) or 70
    -- default 70: never touch the game's camera FOV (ADS / bow zoom / items)
    if wantRaw == 70 then
        if M._camFovApplied then
            local restore = tonumber(M._origFov) or tonumber(M._baseFov) or 70
            pcall(function() cam.FieldOfView = restore end)
            M._camFovApplied = false; M._origFov = nil
        end
        return
    end
    local want = math.clamp(wantRaw, 60, 120)
    if not M._camFovApplied then
        M._origFov = tonumber(M._baseFov) or cur
        M._camFovApplied = true
        pcall(function() cam.FieldOfView = want end)
        return
    end
    if math.abs(cur - want) <= 0.05 then return end
    local base = tonumber(M._baseFov) or 70
    -- game is zooming / taking over FOV right now (ADS): leave it alone
    if math.abs(cur - base) > 1.5 then return end
    pcall(function() cam.FieldOfView = want end)
end

local function mainStep()
    if not M.alive then return end
    local cam = workspace.CurrentCamera; if not cam then return end
    if M._baseFov == nil then
        local okB, bf = pcall(function() return tonumber(cam.FieldOfView) end)
        if okB and bf then M._baseFov = bf end
    end
    myTeam(); refreshCache(); refreshWorld(); updateFov(); applyCameraFov()
    pcall(applyHumanoidMods)
    local wantNoclip = C.noclip == true
    if M._noclipOn ~= wantNoclip then M._noclipOn = wantNoclip; pcall(setNoclip, wantNoclip) end
    local wantXray = C.xray == true
    if M._xrayOn ~= wantXray then M._xrayOn = wantXray; pcall(setXray, wantXray) end
    pcall(updateESP, cam)
    pcall(updateWorldESP, cam)
    local now=os.clock()
    if now >= (M.statusNext or 0) then
        M.statusNext = now + 0.25
        if UI.status then setText(UI.status, statusText()) end
        if UI.substatus then
            local espS = C.esp and "ESP ON" or "ESP OFF"
            local aimS = "Aim OFF"
            if C.aimbot then
                if M.stats.adsPause then aimS = "Aim: ADS pause"
                elseif M.stats.aim then aimS = "Aim: LOCK"
                else aimS = "Aim: searching" end
            end
            setText(UI.substatus, espS.."  ·  "..aimS)
        end
        if UI.floatDot then
            local on = (C.esp==true or C.aimbot==true or C.speedEnabled==true or C.jumpEnabled==true or C.noclip==true or C.xray==true)
            pcall(function() UI.floatDot.BackgroundColor3 = on and COLORS.green or COLORS.muted end)
        end
    end
    if M.saveDirty and now >= M.saveAt then M.saveDirty=false; pcall(saveCfg,true) end
    -- UI watchdog: re-parent/rebuild if PlayerGui cleared the hub, lost on load or built before LocalPlayer was ready
    if now >= (M._uiCheckAt or 0) then
        M._uiCheckAt = now + 2
        if not uiAlive() and localPlayerSafe() and now >= (M.uiRetryAt or 0) then
            M.uiRetryAt = now + 4
            pcall(ensureUI, true)
        end
    end
    if C.esp or C.aimbot then
        if now >= (M._dbgAt or 0) then
            M._dbgAt = now+5
            print(string.format("[BLOCK WARS HUB v1.6] team=%s P=%s Bots=%s Enemies=%s ESP=%s Cores=%s Res=%s Shops=%s Aim=%s ADS_pause=%s mode=%s", tostring(M.stats.team), tostring(M.stats.players), tostring(M.stats.bots or 0), tostring(M.stats.enemies), tostring(M.stats.shown), tostring(M.stats.cores), tostring(M.stats.resources), tostring(M.stats.shops), tostring(M.stats.aim), tostring(M.stats.adsPause), C.aimPart))
        end
    end
end

function M.unload()
    if not M.alive then return end
    M.alive=false
    pcall(function() RunService:UnbindFromRenderStep(RENDER_NAME) end)
    pcall(setNoclip, false)
    pcall(setXray, false)
    pcall(function()
        local cam=workspace.CurrentCamera
        if cam and M._camFovApplied then cam.FieldOfView = tonumber(M._origFov) or tonumber(M._baseFov) or 70; M._camFovApplied = false end
    end)
    pcall(function()
        local hum=getHumanoid(); if hum then
            if M._baseSpeed then hum.WalkSpeed=M._baseSpeed end
            if M._baseJump then hum.JumpPower=M._baseJump end
        end
    end)
    for _,c in ipairs(M.connections) do pcall(function() c:Disconnect() end) end
    for _,c in ipairs(UI.conns or {}) do pcall(function() c:Disconnect() end) end
    UI.conns = {}
    for _,e in pairs(M.esp) do pcall(function() if e.hl then e.hl:Destroy() end end) pcall(function() if e.bb then e.bb:Destroy() end end) end
    for _,e in pairs(M.itemEsp) do pcall(function() if e.hl then e.hl:Destroy() end end) pcall(function() if e.bb then e.bb:Destroy() end end) end
    for char,_ in pairs(M.tracers) do destroyTracer(char) end
    if M.screenGui then pcall(function() M.screenGui:Destroy() end) end
    if M.overlayGui then pcall(function() M.overlayGui:Destroy() end) end
    M.screenGui = nil; M.overlayGui = nil; M.window = nil; M.floatBtn = nil
    if ENV.__BlockWarsHub == M then ENV.__BlockWarsHub = nil end
    print("[BLOCK WARS HUB v1.6] unloaded")
end

sanitize()
localPlayerSafe()
print("[BLOCK WARS HUB v1.6] boot · placeId="..tostring(game.PlaceId).." · building UI")
if not ensureUI(true) then
    -- game still loading (LocalPlayer / PlayerGui not ready) or transient UI error: retry in background
    task.spawn(function()
        local tries = 0
        while M.alive and tries < 40 do
            tries = tries + 1
            task.wait(0.5)
            if uiAlive() then return end
            localPlayerSafe()
            if ensureUI(true) then return end
        end
        if M.alive and not uiAlive() then
            warn("[BLOCK WARS HUB v1.6] UI not created after retries (see error above)")
        end
    end)
elseif UI.refreshAll then
    pcall(UI.refreshAll)
end

pcall(function() RunService:UnbindFromRenderStep(RENDER_NAME) end)
pcall(function() RunService:BindToRenderStep(RENDER_NAME, Enum.RenderPriority.Camera.Value+1, function(dt)
    if not M.alive then return end
    pcall(updateAimbot, dt)
end) end)

do
    local acc=0
    connect(RunService.Heartbeat, function(dt)
        if not M.alive then return end
        acc=acc+dt
        if acc < 1/10 then return end
        acc=0
        local ok,err = pcall(mainStep)
        if not ok then warn("[BLOCK WARS HUB v1.6] step: "..tostring(err)) end
    end)
end

print("[BLOCK WARS HUB v1.6] loaded · everything OFF · no hooks/remotes")
if IS_TOUCH then print("[BLOCK WARS HUB v1.6] mobile: B button (drag) | RightShift hides") end
return M

end)
if not __bwOk then
    warn("[BLOCK WARS HUB v1.6] FATAL: "..tostring(__bwRet))
    __bwBootNotify("BLOCK WARS failed to start:\n"..tostring(__bwRet), Color3.fromRGB(255,96,110))
    return nil
end
return __bwRet

