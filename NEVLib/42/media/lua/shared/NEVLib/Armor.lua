-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: armour add-ons.
-- A model pack declares which armour part protects which parts (Registry key `armor`); the library does
-- the rest. Vanilla B42 has no hook before a part loses condition (every path is Java), so armour works
-- after the fact: the server (single player: the same code) checks the armoured
-- cars it knows every ARMOR_SWEEP_MS, puts the condition a protected part lost back and takes 0..10 points
-- off the armour by the hit's strength (Armor.cost; a Fine piece / 1.2); a window the hit smashed (its item is gone) is put
-- back. A protected part that gained condition was repaired: its snapshot follows. Clients only display what
-- the server sends.
-- 玩家自己用「砸车窗」砸碎的窗例外：不补回，保持碎着（Armor.beforeSmash / Armor.afterSmash）。
require "NEVLib/Util"
require "NEVLib/HideWhenOpen"
require "NEVLib/Config"
require "NEVLib/Registry"

local Util, Config, Registry = NEVLib.Util, NEVLib.Config, NEVLib.Registry
local Armor = {}
NEVLib.Armor = Armor

Armor.SNAP_KEY = "nevArmorSnap"   -- protected part modData: the condition it should have
Armor.WEAR_KEY = "nevArmorWear"   -- armour part modData: wear below one condition point, carried over
Armor.SWEEP_MS = 250              -- real ms between checks of the known armoured cars

---------------------------------------------------------------------------
-- Declarations (Registry key `armor`, an ordered list; when two armours guard one part, the first listed with
-- condition left takes the hit)
--   { part = "NEVBullbarFront", protects = { "EngineDoor", ... } }
--   { part = "NEVArmorWindowFrontLeft", protects = { "WindowFrontLeft" }, window = "WindowFrontLeft" }
-- `window`: the protected window cannot be removed while this armour is on (the car script's requireUninstalled). It
-- can be rolled down: while it is down this armour stands aside - its models
-- are hidden (Armor.applyModels) and it guards nothing (Armor.check).
-- `meshWindow` (optional boolean, requires `window`): the mesh stays in place when the glass rolls down.
-- Fitted armour stays visible, still guards while it has condition left, and leaves the window open on install.
-- `name` (optional): translation key of this car's name for the part, when the shared IGUI_VehiclePart<part> name does
-- not fit it (the pickup's door plates use the part ids of the SUV's window grilles). Used by the
-- mechanics window (client/NEVLib/Mechanics.lua).
-- What armour pays is one library rule for all of it (Armor.cost), not per declaration.
---------------------------------------------------------------------------

-- Problems of one model's armour declaration (list of strings, empty when fine). `hasPart(id)` answers
-- whether the vehicle script has that part (nil: not checked, e.g. before a vehicle exists).
function Armor.validate(decl, hasPart)
    local problems = {}
    if decl == nil or decl == false then return problems end
    if type(decl) ~= "table" then return { "armor is not a list" } end
    local seen = {}
    for i, a in ipairs(decl) do
        local where = "armor[" .. i .. "]"
        if type(a.part) ~= "string" then problems[#problems + 1] = where .. " part" end
        if seen[a.part] then problems[#problems + 1] = where .. " duplicate " .. tostring(a.part) end
        seen[a.part] = true
        -- there is no per-armour factor: one left in a declaration would look like it works
        if a.factor ~= nil then problems[#problems + 1] = where .. " factor (removed: Armor.cost)" end
        if a.name ~= nil and type(a.name) ~= "string" then problems[#problems + 1] = where .. " name" end
        if type(a.protects) ~= "table" or #a.protects == 0 then problems[#problems + 1] = where .. " protects" end
        if a.window ~= nil then
            local listed = false
            for _, p in ipairs(a.protects or {}) do if p == a.window then listed = true end end
            if not listed then problems[#problems + 1] = where .. " window " .. tostring(a.window) .. " not protected" end
        end
        if a.meshWindow ~= nil then
            if type(a.meshWindow) ~= "boolean" then
                problems[#problems + 1] = where .. " meshWindow must be boolean"
            end
            if type(a.window) ~= "string" then
                problems[#problems + 1] = where .. " meshWindow requires window"
            end
        end
        if hasPart then
            if a.part and not hasPart(a.part) then problems[#problems + 1] = where .. " no part " .. a.part end
            for _, p in ipairs(a.protects or {}) do
                if not hasPart(p) then problems[#problems + 1] = where .. " no protected part " .. p end
            end
        end
    end
    return problems
end

-- Protected part id -> armour entries guarding it, in declaration order.
function Armor.guards(decl)
    local by = {}
    for _, a in ipairs(decl or {}) do
        for _, p in ipairs(a.protects) do
            by[p] = by[p] or {}
            by[p][#by[p] + 1] = a
        end
    end
    return by
end

---------------------------------------------------------------------------
-- The arithmetic, on plain numbers (unit tested without game objects)
---------------------------------------------------------------------------

-- What one hit costs the armour that stopped it (after KI5): 0..MAX_COST condition points, not
-- random but in proportion to the hit's strength. Strength = the largest condition loss the hit did to one
-- part this armour guards (a crash takes the hood, the motor and a headlight together: one hit, paid once;
-- a smashed window counts the condition it had). FULL_HIT is about the hardest hit the engine deals at the
-- default CarDamageOnImpact: a wall at the 122.4 km/h cap takes the hood 102 / 1.3 = 78 +- 5; harder hits (other
-- sandbox settings) pay MAX_COST too.
Armor.MAX_COST = 10
Armor.FULL_HIT = 80

function Armor.cost(strength)
    if not strength or strength <= 0 then return 0 end
    return Armor.MAX_COST * math.min(1, strength / Armor.FULL_HIT)
end

-- The Fine grade: it pays a hit / FINE_FACTOR, so it stops 20 % more hits. A
-- vehicle part's condition is capped at 100 by the engine (VehiclePart.setCondition), so the grade is not a
-- higher maximum but a smaller cost on the same 0..100 bar.
Armor.FINE_FACTOR = 1.2

-- An armour piece with condition `cond` and carried wear `wear` (below one point) pays for a hit of `strength`
-- (`fine`: the Fine grade), times the sandbox ArmorWear: whole points come off its condition, the fraction is carried. At 0 the wear is
-- dropped. Returns cond, wear.
function Armor.pay(cond, wear, strength, fine)
    -- x the sandbox armor wear (default 1)
    local cost = Armor.cost(strength) * Config.get("ArmorWear")
    if fine then cost = cost / Armor.FINE_FACTOR end
    cost = (wear or 0) + cost
    local whole = math.floor(cost + 1e-9)
    cond = cond - whole
    wear = cost - whole
    if cond <= 0 then return 0, 0 end
    return cond, wear
end

---------------------------------------------------------------------------
-- Game side
---------------------------------------------------------------------------

-- The grade of an armour item: Fine items end in _Fine (NEVLib.<Class>_<Piece>_Fine, always together with the
-- nev:finearmor tag).
function Armor.isFine(item)
    if not item then return false end
    local t = item:getFullType()
    return t ~= nil and string.sub(t, -5) == "_Fine"
end

function Armor.declOf(vehicle)
    local cfg = Registry.get(vehicle)
    return cfg and cfg.armor or nil
end

-- Guards per declaration table, built once.
local guardCache = setmetatable({}, { __mode = "k" })
local function guardsOf(decl)
    local g = guardCache[decl]
    if not g then
        g = Armor.guards(decl)
        guardCache[decl] = g
    end
    return g
end

-- Armour does its work where the world is simulated: single player and the server;
-- a multiplayer client only shows what the server transmits.
function Armor.serverSide()
    return not (isClient and isClient())
end

local function installed(vehicle, id)
    local p = vehicle:getPartById(id)
    if p and p:getInventoryItem() then return p end
    return nil
end

-- Whether the glass of an armour declaration entry is rolled down.
function Armor.windowDown(vehicle, a)
    if not a.window then return false end
    local w = vehicle:getPartById(a.window)
    local win = w and w:getWindow()
    return win ~= nil and win:isOpen() == true
end

-- Grilles move aside for rolled-down glass. The door plate mesh stays in place.
local function windowArmourAside(vehicle, a)
    return a.meshWindow ~= true and Armor.windowDown(vehicle, a)
end

-- 这个零件此刻实际由哪块护甲挡着：装着、耐久没打光、窗摇下时没让开的第一块；没有就是 nil。
local function activeGuard(vehicle, list)
    for _, a in ipairs(list or {}) do
        local ap = installed(vehicle, a.part)
        if ap and ap:getCondition() > 0 and not windowArmourAside(vehicle, a) then return ap, a end
    end
    return nil, nil
end

-- Part id -> translation key of this car's own name for it (declaration `name`), or nil: the shared name applies.
function Armor.nameKey(vehicle, partId)
    for _, a in ipairs(Armor.declOf(vehicle) or {}) do
        if a.part == partId then return a.name end
    end
    return nil
end

-- The armoured cars this side checks: only cars with at least one armour piece fitted, not every car that declares
-- armour. Filled from the armour parts' init (every load and spawn, VehicleParts.initParts) and their install; a car
-- that left the
-- world, or has no armour left, is dropped at the next sweep. A car that joins gets fresh snapshots of what it guards:
-- what it lost while nothing was fitted is not "put back".
local tracked = {}
Armor.tracked = tracked   -- tests

-- A protected part the vehicle script gives no item: the drive motor (Engine - Vehicles.Create.Engine only sets its
-- condition, which is the part's own: VehiclePart.condition, damage lowers it). Its condition is all there is to guard,
-- so it is checked and put back whether or not an item is there; for every other part "no item" means it came off or
-- broke (a headlight hit to 0, a hood taken off) and is not put back. Without this distinction the front bull bar
-- would never guard the motor. Read once per declaration and part id: the check runs every SWEEP_MS for every guarded
-- part, so a hit is plain Lua. This rests on one declaration table per vehicle script (each Registry.register passes
-- its own table literal; skins share a script, burnt / smashed cars are other scripts and not registered) - two
-- scripts sharing one table with different parts would share these answers.
local conditionOnlyCache = setmetatable({}, { __mode = "k" })   -- declaration -> part id -> true / false
local function conditionOnly(decl, pid, p)
    local byId = conditionOnlyCache[decl]
    if not byId then
        byId = {}
        conditionOnlyCache[decl] = byId
    end
    local c = byId[pid]
    if c == nil then
        local types = p:getItemType()
        c = types == nil or types:isEmpty()
        byId[pid] = c
    end
    return c
end

local function anyFitted(vehicle, decl)
    for _, a in ipairs(decl) do
        if installed(vehicle, a.part) then return true end
    end
    return false
end

function Armor.track(vehicle)
    if not vehicle or not Armor.serverSide() or tracked[vehicle] then return end
    local decl = Armor.declOf(vehicle)
    if not decl or not anyFitted(vehicle, decl) then return end
    for pid in pairs(guardsOf(decl)) do
        local p = vehicle:getPartById(pid)
        if p then p:getModData()[Armor.SNAP_KEY] = p:getInventoryItem() and p:getCondition() or nil end
        if p and conditionOnly(decl, pid, p) then p:getModData()[Armor.SNAP_KEY] = p:getCondition() end
    end
    tracked[vehicle] = true
end

-- One check of one car. Every protected part keeps a snapshot of the condition it should
-- have: unarmoured it follows the part; armoured (the first declared armour with condition left that has not
-- moved aside for an open window), a loss is put
-- back in full, a smashed window (`window` entries: the condition hit 0 and the item went, VehicleWindow.damage)
-- gets a new item at its old condition, and a gain (repaired) moves the snapshot up. Other parts that lost
-- their item (a headlight hit to 0, a hood taken off) are not put back: the snapshot is cleared and restarts
-- when an item is there again - except the parts that never have one (the motor, conditionOnly). Then each
-- armour that stopped something pays once, for the hardest of it (Armor.cost); an armour with any condition left
-- stops the whole hit, as in KI5.
-- Tires (tire guards) are protected parts like any other - wear and hits
-- cannot be told apart, both come back; a tire put back re-derives the car's part stats once, as vanilla
-- Vehicles.LowerCondition does after lowering it: the tire's friction follows its condition (BaseVehicle.updatePartStats).
function Armor.check(vehicle)
    local decl = Armor.declOf(vehicle)
    if not decl then return end
    local hardest, payer = {}, {}
    local tireBack = false
    for pid, list in pairs(guardsOf(decl)) do
        local p = vehicle:getPartById(pid)
        if p and not Armor.smashPending(vehicle, p) then
            local md = p:getModData()
            local snap = md[Armor.SNAP_KEY]
            local item = p:getInventoryItem()
            local held = item ~= nil or conditionOnly(decl, pid, p)   -- The motor has no item and is guarded
            local cur = p:getCondition()
            local guard, entry = activeGuard(vehicle, list)
            local lost = 0
            if guard == nil or snap == nil then
                md[Armor.SNAP_KEY] = held and cur or nil
            elseif not held then
                if entry.window == pid and snap > 0 then
                    VehicleUtils.createPartInventoryItem(p)   -- random condition (Vehicles.lua): set it right below
                    p:setCondition(snap)
                    vehicle:transmitPartItem(p)
                    vehicle:transmitPartCondition(p)
                    if p:getWindow() then vehicle:transmitPartWindow(p) end
                    Util.log("ARMOR", { vehicle = vehicle:getId(), part = pid, restored = snap, smashed = true })
                    lost = snap
                else
                    md[Armor.SNAP_KEY] = nil
                end
            elseif cur < snap then
                lost = snap - cur
                p:setCondition(snap)
                vehicle:transmitPartCondition(p)
                if p:getWheelIndex() ~= -1 then tireBack = true end
            elseif cur > snap then
                md[Armor.SNAP_KEY] = cur
            end
            if lost > 0 then
                payer[entry.part] = guard
                hardest[entry.part] = math.max(hardest[entry.part] or 0, lost)
            end
        end
    end
    if tireBack then vehicle:updatePartStats() end
    for id, ap in pairs(payer) do
        local md = ap:getModData()
        local before = ap:getCondition()
        local cond, wear = Armor.pay(before, md[Armor.WEAR_KEY] or 0, hardest[id], Armor.isFine(ap:getInventoryItem()))
        if cond ~= before then
            ap:setCondition(cond)
            vehicle:transmitPartCondition(ap)
        end
        md[Armor.WEAR_KEY] = wear
    end
end

-- 玩家自己砸车窗：护甲不把这扇窗补回，窗保持碎着，之后和原版碎窗车一样能从这扇窗开锁、开门。护甲是事后补的，
-- sweep 分不出是谁打碎的，所以只认玩家的砸窗动作。原版菜单（ISVehiclePartMenu.onSmashWindow）排的是
-- ISSmashWindow，靠 vehiclePart 区分车窗和建筑窗。单机在 start 里 smashCarWindow，玻璃由动画事件打碎，时点在
-- 动作中途、不在任何 Lua 回调里；服务器在 complete 里 window:hit。所以单机在 start 先结清之前欠的损伤（僵尸刚打的
-- 那几下照旧由护甲付），再把这扇窗记进 pendingSmash：check 跳过它，直到看见它碎了（清快照，不再补），或者超过
-- SMASH_HOLD_MS 还没碎（动作没打到、或没收尾：放回去照常保护）。服务器在 complete 前后结清、清快照。
-- 换上新窗时从新窗重新记快照，护甲恢复保护。只动被砸的那一扇，同车别的零件照旧；护甲不扣耐久，模型不变。
-- 联机客户端不判定。pendingSmash 只在内存里，不进 modData，读档后不会留下。
Armor.SMASH_HOLD_MS = 10000
Armor.pendingSmash = setmetatable({}, { __mode = "k" })   -- 零件 -> 开始砸的时间（getTimestampMs）

function Armor.beforeSmash(vehicle)
    if not vehicle or not Armor.serverSide() or not tracked[vehicle] then return end
    Armor.check(vehicle)
end

function Armor.afterSmash(vehicle, part)
    if not vehicle or not part or not Armor.serverSide() then return false end
    local decl = Armor.declOf(vehicle)
    local list = decl and guardsOf(decl)[part:getId()]
    if not list then return false end
    -- 摇下的窗被砸：原版 hit 只把耐久清零、物品留着，开着的窗又不走它自己的下发，
    -- 别的客户端仍当这扇窗好着（还能关窗、不能从这扇门开锁）。服务器在这里补发。只补实际有护甲挡着的窗：
    -- 没装护甲（或护甲让开、打光）的窗照原版，不多发。
    local synced = false
    if isServer and isServer() and part:getWindow() and part:getInventoryItem() ~= nil and Armor.smashBroken(part)
            and activeGuard(vehicle, list) then
        vehicle:transmitPartCondition(part)
        vehicle:transmitPartWindow(part)
        synced = true
    end
    local md = part:getModData()
    if md[Armor.SNAP_KEY] == nil then return false end
    md[Armor.SNAP_KEY] = nil
    Util.log("ARMOR", { vehicle = vehicle:getId(), part = part:getId(), smashedByPlayer = true,
                        broken = Armor.smashBroken(part), synced = synced or nil })
    return true
end

-- 摇下的窗也能砸（原版机修界面只看 isDestroyed）：开着的窗 VehicleWindow.hit 只把耐久清零、物品留着，
-- 所以「没物品」和「窗已碎、耐久归零」都算砸碎了。
local function broken(part)
    if part:getInventoryItem() == nil or part:getCondition() <= 0 then return true end
    local w = part:getWindow()
    return w ~= nil and w:isDestroyed()
end
Armor.smashBroken = broken

-- 单机：玩家开始砸这扇窗。
function Armor.smashStart(vehicle, part)
    if not vehicle or not part or not Armor.serverSide() then return end
    Armor.beforeSmash(vehicle)
    Armor.pendingSmash[part] = getTimestampMs()
end

-- 动作收尾（perform / complete / stop）：已经碎了就清快照；还没碎的，stop 是被打断了，放回去照常保护，
-- perform / complete 留给 check 再等一会儿（动画打碎可能比动作结束晚）。
function Armor.smashEnd(vehicle, part, interrupted)
    if not part or Armor.pendingSmash[part] == nil then return end
    if broken(part) then
        Armor.pendingSmash[part] = nil
        Armor.afterSmash(vehicle, part)
    elseif interrupted then
        Armor.pendingSmash[part] = nil
    end
end

-- check 用：这扇窗正被玩家砸，跳过不管。碎了就按玩家砸的处理；超时没碎就放回去。
function Armor.smashPending(vehicle, part)
    local started = Armor.pendingSmash[part]
    if started == nil then return false end
    if broken(part) then
        Armor.pendingSmash[part] = nil
        Armor.afterSmash(vehicle, part)
        return true
    end
    if getTimestampMs() - started > Armor.SMASH_HOLD_MS then
        Armor.pendingSmash[part] = nil
        return false
    end
    return true
end

-- Every SWEEP_MS of real time: check the tracked cars, drop the ones that left the world
-- (BaseVehicle.isRemovedFromWorld: set by removeFromWorld - chunk unloaded, car deleted -, cleared by addToWorld) or
-- have no armour left. Not getMovingObjectIndex < 0 - a car gets on a square's moving objects only at its first
-- postupdate, so in the frame it is loaded, when its armour's init tracks it, that is -1: judging by it would drop
-- every armoured car of a save at the first sweep after loading (and now and then one whose chunk was reloaded).
local lastSweep = nil
function Armor.sweep()
    if not Armor.serverSide() then return end
    local now = getTimestampMs()
    if lastSweep and now - lastSweep < Armor.SWEEP_MS then return end
    lastSweep = now
    for vehicle in pairs(tracked) do
        if vehicle:isRemovedFromWorld() or not anyFitted(vehicle, Armor.declOf(vehicle) or {}) then
            tracked[vehicle] = nil
        else
            Armor.check(vehicle)
        end
    end
end

-- Tests only.
function Armor.resetSweep()
    lastSweep = nil
    for v in pairs(tracked) do tracked[v] = nil end
end

---------------------------------------------------------------------------
-- Part Lua functions (vehicle scripts: lua { create / init }, install { complete })
---------------------------------------------------------------------------

-- The normal grade of an armour part: the first entry of its itemType list (the vehicle script lists
-- "normal;Fine"), not any entry (Util.createFirstItem).
function Armor.createNormal(part)
    return Util.createFirstItem(part)
end

-- The cat-ear easter egg (flat top is the common spawn, cat ears the rare one): a part
-- whose itemType lists a <normal>_Cat item gets it for RARE_SHARE of the cars it spawns with (a bull bar: 5 % x 1/10).
-- Never made by hand, never in containers; pays like the normal grade.
Armor.RARE_SHARE = 0.1

-- The item a car spawns with in this part: the normal grade, or now and then the _Cat one if the part has it.
function Armor.createSpawned(part)
    local types = part:getItemType()
    if types then
        for i = 0, types:size() - 1 do
            local t = types:get(i)
            if string.sub(t, -4) == "_Cat" then
                if ZombRandFloat(0, 1) < Armor.RARE_SHARE then return Util.createPartItem(part, t) end
                break
            end
        end
    end
    return Armor.createNormal(part)
end

-- Old saves get nothing fitted afterwards: a part the car's save does not have (an add-on of a later
-- version, e.g. the roof rack on a car saved before it existed) gets `create` when the car is read back, the same
-- call as on a new car (VehicleParts.createParts runs it for every part with created == false). There it stays empty
-- instead of rolling, so a save reads the same every time. The car tells the two apart only before that:
-- createPhysics fires OnSpawnVehicleStart while the car's own `created` is still false for a new car and true for one
-- read from a save, and sets it right after - so it is kept per car from Start to OnSpawnVehicleEnd. A createPhysics
-- that returns early fires Start without End; the car's next Start overwrites what it left.
local fromSave = setmetatable({}, { __mode = "k" })   -- vehicle -> true while a car read from a save is created
Armor.fromSave = fromSave   -- tests

-- cars whose armour part inits of this createPhysics have already looked for fitted armour (Armor.init below);
-- cleared at Start and End, so the next load - or an init outside one (VehiclePart.repair) - looks again.
local initLooked = setmetatable({}, { __mode = "k" })

function Armor.onSpawnStart(vehicle)
    if vehicle then
        fromSave[vehicle] = vehicle:isCreated() or nil
        initLooked[vehicle] = nil
    end
end

function Armor.onSpawnEnd(vehicle)
    if vehicle then
        fromSave[vehicle] = nil
        initLooked[vehicle] = nil
    end
end

-- Spawn with the car at the model pack's chance (Registry key `armorSpawn` = { [part id] = 0..1 }), normal grade
-- only; otherwise the part starts empty - and always empty on a car read from a save (above). Vanilla has no such
-- field: the create function decides (Vehicles.Create.Default always makes the item). The part must have an install
-- table, or VehicleParts resets `created` and rolls again on every load.
function Armor.create(vehicle, part)
    if fromSave[vehicle] then
        part:setInventoryItem(nil)
        return
    end
    local cfg = Registry.get(vehicle)
    local chance = cfg and cfg.armorSpawn and cfg.armorSpawn[part:getId()] or 0
    if chance > 0 and ZombRandFloat(0, 1) < chance then
        Armor.createSpawned(part)
    else
        part:setInventoryItem(nil)
    end
end

-- Bull bar models: the part carries two models, "Default" (the normal / Fine grade: flat
-- top at the rear, a cage at the front) and "Cat" (the cat-ear easter egg). The script sets
-- setAllModelsVisible = false, so the engine shows neither on its own and Lua shows exactly one per installed item.
-- A client only learns of a changed part item through the multiplayer sync (no Lua init there), so the client
-- watches nearby cars (client/NEVLib/ArmorModels.lua) instead of hooking install / load.
Armor.MODEL_NORMAL, Armor.MODEL_CAT = "Default", "Cat"
Armor.MODEL_PARTS = { "NEVBullbarFront", "NEVBullbarRear" }

-- The model a part should show: Cat for a _Cat item, Default for any other item, nil when the part is empty.
function Armor.wantedModel(part)
    local item = part and part:getInventoryItem()
    if not item then return nil end
    return string.sub(item:getFullType(), -4) == "_Cat" and Armor.MODEL_CAT or Armor.MODEL_NORMAL
end

-- Split bull bars (L6 rear): a part with a parent in the car script (parent = TrunkDoor) may carry an
-- upper piece per model, "<model>Trunk", skinned to the lid's bone so it swings with it. Without a lid the engine
-- would leave that piece floating where the closed lid was (the child falls back to its own still animation
-- player), so it shows only while the parent part has an item. Parts without "*Trunk" models are untouched:
-- VehiclePart.setModelVisible returns on an unknown id.
Armor.UPPER_SUFFIX = "Trunk"

-- Whether the part's upper piece may show: it has a parent part and something is installed there.
function Armor.parentInstalled(part)
    local parent = part:getParent()
    return parent ~= nil and parent:getInventoryItem() ~= nil
end

-- Window armour: the parts of the declaration entries with a `window` (the L6's grilles and windshield
-- armour, the Cybertruck's door plates - any car, from its declaration). Their model over the window is bound to the
-- door, not the glass. The WINDOW_MODEL shows while fitted, except when a rolled-down window moves the armour aside.
-- Other models of the part stay as vanilla shows them (with the item): the
-- L6 rear grilles' "Quarter" piece sits on the body over the fixed quarter glass, which never rolls down. Vanilla
-- shows every model again on each VehiclePart.setInventoryItem (load, multiplayer item sync), so the client
-- re-applies whenever this changes (client/NEVLib/ArmorModels.lua).
Armor.WINDOW_MODEL = "Default"

local windowCache = setmetatable({}, { __mode = "k" })   -- declaration -> its entries with a window
local function windowArmour(vehicle)
    local decl = Armor.declOf(vehicle)
    if not decl then return {} end
    local list = windowCache[decl]
    if not list then
        list = {}
        for _, a in ipairs(decl) do
            if a.window then list[#list + 1] = a end
        end
        windowCache[decl] = list
    end
    return list
end

local function windowArmourShown(vehicle, a)
    return installed(vehicle, a.part) ~= nil and not windowArmourAside(vehicle, a)
end

-- One string for what the car's bull bars and window armour should show (the client re-applies only when it changes).
function Armor.modelsKey(vehicle)
    local key = ""
    for _, id in ipairs(Armor.MODEL_PARTS) do
        local part = vehicle:getPartById(id)
        if part then
            key = key .. id .. "=" .. tostring(Armor.wantedModel(part)) .. "," .. tostring(Armor.parentInstalled(part)) .. ";"
        end
    end
    for _, a in ipairs(windowArmour(vehicle)) do
        key = key .. a.part .. "=" .. tostring(windowArmourShown(vehicle, a)) .. ";"
    end
    return key
end

-- 护杠和车窗护栏每个造型该不该显示：{ { part = 零件, id = 模型, on = 显示没有 }, ... }，顺序就是摆的顺序。
-- 摆造型（applyModels）和联机客户端补摆（client/NEVLib/ArmorModels.lua）都从这里取，两边不会各算各的。
function Armor.modelPlan(vehicle)
    local plan = {}
    for _, id in ipairs(Armor.MODEL_PARTS) do
        local part = vehicle:getPartById(id)
        if part then
            local want = Armor.wantedModel(part)
            local upper = Armor.parentInstalled(part)
            for _, m in ipairs({ Armor.MODEL_NORMAL, Armor.MODEL_CAT }) do
                plan[#plan + 1] = { part = part, id = m, on = want == m }
                plan[#plan + 1] = { part = part, id = m .. Armor.UPPER_SUFFIX, on = upper and want == m }
            end
        end
    end
    for _, a in ipairs(windowArmour(vehicle)) do
        local part = vehicle:getPartById(a.part)
        if part then plan[#plan + 1] = { part = part, id = Armor.WINDOW_MODEL, on = windowArmourShown(vehicle, a) } end
    end
    return plan
end

-- Show exactly the wanted model of every bull bar part of the car (none when empty), and its upper piece only
-- while the parent part is installed. Returns the plan it applied (Armor.modelPlan).
function Armor.applyModels(vehicle)
    local plan = Armor.modelPlan(vehicle)
    for _, e in ipairs(plan) do NEVLib.HideWhenOpen.setModel(vehicle, e.part, e.id, e.on) end
    return plan
end

-- The part init of every armour part (13 a car) runs at each load (VehicleParts.initParts). Looking over every
-- declared piece for one fitted (Armor.track) is about 26 Java calls, too much to repeat 13 times for a car without
-- armour. So the first init of a load looks (every declared piece, the Cybertruck's tonneau cover too, which has no
-- init of its own); the later ones of the same load only when their own part has an item - nothing is installed
-- between the inits of one initParts, so the answer is the same. An init outside a load (a repair) looks again.
function Armor.init(vehicle, part)
    if not tracked[vehicle] and (not initLooked[vehicle] or (part and part:getInventoryItem())) then
        initLooked[vehicle] = true
        Armor.track(vehicle)
    end
    Armor.fitRoofRack(vehicle, part)   -- an old save's rack: raised at load
    if NEVLib.Parts then NEVLib.Parts.track(vehicle) end   -- the loaded NEVs of the part-update kick
end

-- Installed: track the car, and roll the guarded window up for grilles that move aside.
function Armor.installComplete(vehicle, part)
    local base = Vehicles and Vehicles.InstallComplete and Vehicles.InstallComplete.Default
    if base then base(vehicle, part) end   -- vanilla: the damage overlay
    Armor.fitRoofRack(vehicle, part)   -- a rack made at the old capacity, moved from another car
    Armor.track(vehicle)
    for _, a in ipairs(Armor.declOf(vehicle) or {}) do
        if a.part == part:getId() and a.window and a.meshWindow ~= true then
            local w = vehicle:getPartById(a.window)
            local win = w and w:getWindow()
            if win and win:isOpen() then
                win:setOpen(false)
                vehicle:transmitPartWindow(w)
            end
        end
    end
end

-- Roof rack container: reachable on foot from behind the car (the part's own area, TruckBed,
-- like an open truck bed) or from either side (the four seat and four wheel areas line both flanks), and only
-- with a rack installed (the part keeps its container when the rack is off). Not from inside, not from in front
-- of the bonnet (Engine area).
Armor.ROOF_RACK_SIDE_AREAS = { "SeatFrontLeft", "SeatFrontRight", "SeatRearLeft", "SeatRearRight",
                               "TireFrontLeft", "TireFrontRight", "TireRearLeft", "TireRearRight" }
-- Roof rack capacity: the car scripts' container capacity (both cars, the selftests and unit tests check it). The
-- capacity travels with the fitted item, as the fridge's (Parts.migrateFridge): a spawned rack's MaxCapacity is the
-- part's at that time and is saved with the item, and every load / install sets the container's from it
-- (VehiclePart.doInventoryItemStats), so a rack made when the capacity was 50 stays 50 whatever the script says - on
-- the car it came with, and on any car it is moved to. A crafted rack has no MaxCapacity and leaves the container at
-- what it was, which an old rack may have left at 50. So at load (the part's init) and at install the server raises
-- the item's to ROOF_RACK_CAPACITY and fits the same item again: the container and what is in it stay. Only up: a
-- rack already holding as much is left alone (a second load does nothing, another mod's bigger rack is kept).
-- Server only (single player: here); a client gets the item from the server.
Armor.ROOF_RACK_PART = "NEVRoofRack"
Armor.ROOF_RACK_CAPACITY = 100

function Armor.fitRoofRack(vehicle, part)
    if isClient and isClient() then return false end
    if not part or part:getId() ~= Armor.ROOF_RACK_PART then return false end
    local item = part:getInventoryItem()
    if not item then return false end
    local want = Armor.ROOF_RACK_CAPACITY
    local from, cap = item:getMaxCapacity() or 0, part:getContainerCapacity() or 0
    if from >= want and cap >= want then return false end
    item:setMaxCapacity(math.max(want, from))
    part:setInventoryItem(item)
    vehicle:transmitPartItem(part)
    Util.log("ROOFRACK", { event = "capacity", item = item:getFullType(), from = from, container = cap,
                           to = item:getMaxCapacity() })
    return true
end

function Armor.roofRackAccess(vehicle, part, chr)
    if not part:getInventoryItem() then return false end
    if chr:getVehicle() then return false end
    if vehicle:isInArea(part:getArea(), chr) then return true end
    for _, id in ipairs(Armor.ROOF_RACK_SIDE_AREAS) do
        if vehicle:isInArea(id, chr) then return true end
    end
    return false
end

-- Library repair recipe NEVRepairArmor: the damaged armour piece (input flag IsDamaged, kept)
-- gains REPAIR_POINTS. craftRecipe OnCreate gets (CraftRecipeData, character), CraftRecipeData.luaCallOnCreate.
Armor.REPAIR_POINTS = 25
function Armor.onRepairCreate(data, character)
    local item = data and data:getFirstInputItemWithFlag("IsDamaged")
    if not item then return end
    item:setCondition(math.min(item:getConditionMax(), item:getCondition() + Armor.REPAIR_POINTS))
    item:syncItemFields()   -- multiplayer: as vanilla RecipeCodeOnCreate.minorCondition does
end

-- 包在原有方法外面一层、调用它，参数和返回值照传：别的 mod 先包过的照样执行；后加载的 mod 再包也会调到这里。
-- 原版类不 require（单独加载核心库时没有这些文件）：加载时已在就包，不在就到 OnGameBoot / OnGameStart /
-- OnServerStarted 再试；每个类、每个方法打一个标记，只包一次。
-- ISSmashVehicleWindow 原版菜单不用，别的 mod 可能排它，碎窗在 complete 里，顺手按服务器那条路包上。
local smashStartGuarded = Util.guard("armorSmashStart", Armor.smashStart)
local smashEndGuarded = Util.guard("armorSmashEnd", Armor.smashEnd)
local beforeSmashGuarded = Util.guard("armorBeforeSmash", Armor.beforeSmash)
local afterSmashGuarded = Util.guard("armorAfterSmash", Armor.afterSmash)

local function wrap(cls, name, around)
    local flag = "nevArmorWrapped_" .. name
    if cls[flag] then return true end
    local orig = cls[name]
    if type(orig) ~= "function" then return false end
    cls[name] = function(self, ...) return around(orig, self, ...) end
    cls[flag] = true
    return true
end

local function vehicleOf(part)
    return part and part:getVehicle()
end

-- 单机才在 start 登记：服务器在 complete 里处理，联机客户端不判定。
local function singlePlayer()
    return Armor.serverSide() and not (isServer and isServer())
end

function Armor.installSmashHook()
    local ok = false
    local cls = rawget(_G, "ISSmashWindow")
    if type(cls) == "table" then
        ok = wrap(cls, "start", function(orig, self, ...)
            local part = self and self.vehiclePart
            if part and singlePlayer() then smashStartGuarded(vehicleOf(part), part) end
            return orig(self, ...)
        end)
        wrap(cls, "complete", function(orig, self, ...)
            local part = self and self.vehiclePart
            local server = part and isServer and isServer()
            if server then beforeSmashGuarded(vehicleOf(part)) end
            local r = orig(self, ...)
            if server then
                Armor.pendingSmash[part] = nil
                afterSmashGuarded(vehicleOf(part), part)
            elseif part then
                smashEndGuarded(vehicleOf(part), part, false)
            end
            return r
        end)
        wrap(cls, "perform", function(orig, self, ...)
            local part = self and self.vehiclePart
            if part then smashEndGuarded(vehicleOf(part), part, false) end
            return orig(self, ...)
        end)
        wrap(cls, "stop", function(orig, self, ...)
            local part = self and self.vehiclePart
            if part then smashEndGuarded(vehicleOf(part), part, true) end
            return orig(self, ...)
        end)
    end
    local old = rawget(_G, "ISSmashVehicleWindow")
    if type(old) == "table" then
        wrap(old, "complete", function(orig, self, ...)
            local part = self and self.part
            local vehicle = self and (self.vehicle or vehicleOf(part))
            if part then beforeSmashGuarded(vehicle) end
            local r = orig(self, ...)
            if part then afterSmashGuarded(vehicle, part) end
            return r
        end)
    end
    return ok
end
Armor.installSmashHook()
local function installSmashLate()
    if not Armor.installSmashHook() then Util.log("WARN", { where = "Armor", missing = "ISSmashWindow" }) end
end
Events.OnGameBoot.Add(Util.guard("armorSmashBoot", Armor.installSmashHook))
Events.OnGameStart.Add(Util.guard("armorSmashLate", installSmashLate))
Events.OnServerStarted.Add(Util.guard("armorSmashServer", installSmashLate))

Events.OnSpawnVehicleStart.Add(Util.guardKeep("Armor.onSpawnStart", Armor.onSpawnStart))
Events.OnSpawnVehicleEnd.Add(Util.guardKeep("Armor.onSpawnEnd", Armor.onSpawnEnd))

return Armor
