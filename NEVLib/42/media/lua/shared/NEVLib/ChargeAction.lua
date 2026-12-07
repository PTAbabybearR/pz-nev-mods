-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: "plug in the charger" (DESIGN 6.1, user decision 2026-10-07).
-- Like vanilla refuelling (ISVehiclePartMenu.onPumpGasoline): the character
-- first walks to the vehicle's charging port area, then does a short action
-- there, and only then charging starts. The one-sided feel of vanilla
-- refuelling comes from this walk; the distance rule itself is the same box.
--
-- A B42 network timed action (M1-3 issue 6): an action table with complete()
-- is run by the server in multiplayer - the client's start() hands it over
-- (ActionManager.createNetTimedAction) and the server rebuilds it by calling
-- new() with the client's fields named like new()'s parameters
-- (NetTimedAction.set). So the class lives in shared/, new() takes only
-- values that travel (no callback), and complete() does the real work:
-- on the server in multiplayer, right after perform() in single player
-- (IsoGameCharacter: perform(); if not client then complete()).
require "NEVLib/Util"
require "NEVLib/Net"
require "NEVLib/Charging"
require "TimedActions/ISBaseTimedAction"

local Util = NEVLib.Util

NEVConnectChargerAction = ISBaseTimedAction:derive("NEVConnectChargerAction")

NEVConnectChargerAction.TIME = 60 -- action time units (vanilla car battery uninstall: 100)

local giveUp -- 15.1b: says why an action cannot go on, once (defined below)

-- #402 15.1 step 5: the cable's way must still be clear (someone may have shut a door on the way); 15.1b: saying why
function NEVConnectChargerAction:isValid()
    if self.vehicle == nil then return false end
    if not self.vehicle:isInArea(self.area, self.character) then return giveUp(self, "IGUI_NEV_NotAtPort") end
    local sq = getCell() and getCell():getGridSquare(self.sx, self.sy, self.sz)
    if sq and NEVLib.Charging and NEVLib.Charging.cableBlocked(self.vehicle, sq) then
        return giveUp(self, "IGUI_NEV_Reason_CableBlocked")
    end
    return true
end

function NEVConnectChargerAction:waitToStart()
    self.character:faceThisObject(self.vehicle)
    return self.character:shouldBeTurning()
end

function NEVConnectChargerAction:update()
    self.character:faceThisObject(self.vehicle)
end

function NEVConnectChargerAction:start()
    self:setActionAnim("VehicleWorkOnMid")
end

-- Client side: the charge bar picks the vehicle up at once.
function NEVConnectChargerAction:perform()
    if NEVLib.ChargeUI then pcall(NEVLib.ChargeUI.rescan) end
    ISBaseTimedAction.perform(self)
end

function NEVConnectChargerAction:chargeArgs()
    return { kind = self.kind, x = self.sx, y = self.sy, z = self.sz }
end

-- Server (multiplayer) / single player: start charging. The server checks
-- the same rules as the startCharge client command (Net.allowed).
function NEVConnectChargerAction:complete()
    local Net = NEVLib.Net
    local args = self:chargeArgs()
    if isServer and isServer() then
        local ok, why = Net.allowed("startCharge", self.character, self.vehicle, args)
        if not ok then
            Util.log("NET", { event = "refused", command = "startCharge", why = why, via = "action" })
            return false
        end
    end
    local ok, err = pcall(Net.actions.startCharge, self.vehicle, args, self.character)
    if not ok then Util.log("ERROR", { where = "connectCharger", msg = tostring(err) }) end
    if isServer and isServer() then self.vehicle:transmitModData() end
    return true
end

function NEVConnectChargerAction:getDuration()
    return NEVConnectChargerAction.TIME
end

-- kind: "fast" | "slow"; sx, sy, sz: the charging source's square.
function NEVConnectChargerAction:new(character, vehicle, area, kind, sx, sy, sz)
    local o = ISBaseTimedAction.new(self, character)
    o.vehicle = vehicle
    o.area = area
    o.kind = kind
    o.sx, o.sy, o.sz = sx, sy, sz
    o.maxTime = o:getDuration()
    return o
end

---------------------------------------------------------------------------
-- #402 (charge-gun-design.md 15.1, user 11-17: "walk to the charger, a short 'take the gun' action, then walk to the
-- charging port and plug in"). Both are plain client actions: no complete(), so not network actions - they change no
-- state and send nothing; the gun stays on the charger until the plug-in action has started charging (no gun in hand,
-- user 11-17 item 4).
---------------------------------------------------------------------------

local function tellBad(character, key)
    if HaloTextHelper and HaloTextHelper.addBadText then HaloTextHelper.addBadText(character, Util.text(key)) end
end

-- 15.1b (5-6 fix, X316 193401): "walk there?" and "still by the charger?" are two checks, a strict one and a wide one,
-- so a small step after the first (turning to face the charger) never fails the second. canReachTo stays in both: it
-- only takes neighbouring squares (IsoGridSquare.java:940-945) and keeps a wall charger's back square out (review 250 e).
local NEAR_CENTRE = 0.35   -- strict: no walk only this close to the centre of a square next to the charger
local NEAR_CHARGER = 2.0   -- wide: vanilla walkAdj's 1.6 (luautils.walkAdj:138-142) + 0.4; the strict one lets through
                           -- at most 1.41 + 0.35 = 1.76 from the charger square's centre, 0.24 inside this

local function dist(ax, ay, bx, by)
    return math.sqrt((ax - bx) * (ax - bx) + (ay - by) * (ay - by))
end

-- strict: on one of the charger square's 8 neighbours, that square reaches it and the character is near its centre
local function besideCharger(character, sq)
    local here = character:getCurrentSquare()
    if not here or not sq or here:getZ() ~= sq:getZ() then return false end
    if math.max(math.abs(here:getX() - sq:getX()), math.abs(here:getY() - sq:getY())) ~= 1 then return false end
    return here:canReachTo(sq) and dist(character:getX(), character:getY(), here:getX() + 0.5, here:getY() + 0.5) <= NEAR_CENTRE
end

-- wide: within NEAR_CHARGER of the charger square's centre, and the square stood on now or the one noted when the gun
-- action began reaches it (a step across a square's edge while turning changes the first, not the second)
local function stillByCharger(character, sq, startSq)
    if dist(character:getX(), character:getY(), sq:getX() + 0.5, sq:getY() + 0.5) > NEAR_CHARGER then return false end
    local here = character:getCurrentSquare()
    return (here ~= nil and here:canReachTo(sq)) or (startSq ~= nil and startSq:canReachTo(sq))
end

-- The walk: to the centre of a square next to the charger (not vanilla pathAdjacentToSquares' point, 0.805 from the
-- charger's centre, which the strict check would not take for "beside" on a corner). The squares are vanilla's
-- (ISPathFindAction.lua:202-245: AdjacentFreeTileFinder.isTileOrAdjacent), the sides before the corners
-- (NEVPathFindAction below, #420); nil when there is none.
local SIDES = { { 0, -1 }, { 0, 1 }, { -1, 0 }, { 1, 0 } }
local CORNERS = { { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } }

local function centres(sq, dirs)
    local out, cell = {}, getCell()
    for _, d in ipairs(dirs) do
        local a = cell and cell:getGridSquare(sq:getX() + d[1], sq:getY() + d[2], sq:getZ())
        if a and AdjacentFreeTileFinder.isTileOrAdjacent(sq, a) then
            out[#out + 1] = a:getX() + 0.5
            out[#out + 1] = a:getY() + 0.5
            out[#out + 1] = a:getZ()
        end
    end
    return out
end

-- #420: vanilla 42.22 pathToNearestPreferred never walks its second list: ISPathFindAction:update (:15-33) asks the
-- path finder for it and then fails the same frame (both `if result == Failed` read one result) - onFail, forceStop,
-- the queue emptied. NEVPathFindAction, a subclass of the walk to the nearest of a list (vanilla pathToNearest), keeps
-- every vanilla method, update too (#484: none of vanilla's code in it). It steps in only where vanilla's update, on
-- Failed, calls onFailFunc and then forceStop (forceComplete with runActionsAfterFailing): its own onFailFunc stands
-- before the one setOnFail gave. The first list failing hands the second to the path finder and holds the stop /
-- complete vanilla does next in that frame, so the walk goes on from the next frame. With no second list left the
-- given onFail runs and the walk fails as vanilla's does (none given: stopped even with runActionsAfterFailing, as
-- vanilla, which reads that flag only after an onFail).
-- start() can come twice on one walk: vanilla re-queues the same table after a door opened on the way
-- (ISTimedActionQueue:onCompleted, retriggerLastAction) - the own onFailFunc is made once and never kept as the given
-- one; triedAlt stays, as vanilla's goal[4] and #420 did. setOnFail after start still lands behind the own onFailFunc.
-- Derived on first use: ISPathFindAction is client Lua, loaded after this shared file.
local walkClass
local function pathFindClass()
    if walkClass then return walkClass end
    walkClass = ISPathFindAction:derive("NEVPathFindAction")
    NEVPathFindAction = walkClass
    -- what vanilla update's onFailFunc(args) calls (its args unused: the given ones are kept on the walk)
    local function failed(self)
        local alt = self.locationsAlt
        if alt and #alt > 0 and not self.triedAlt then   -- vanilla pathToNearestPreferred asks #goal > 0 too
            self.triedAlt = true
            self.character:getPathFindBehavior2():pathToNearestTable(alt)
            self.holding = true
            return
        end
        if self.givenFail then
            local a = self.givenFailArgs or {}
            self.givenFail(a[1], a[2], a[3], a[4])
        else
            self.stopNotComplete = true
        end
    end
    -- the own onFailFunc in front: what stands there now (setOnFail's, or nil) becomes the given one, never the own
    local function wrap(self)
        if not self.ownFail then
            local o = self
            self.ownFail = function() failed(o) end
        end
        if self.onFailFunc ~= self.ownFail then
            self.givenFail, self.givenFailArgs = self.onFailFunc, self.onFailArgs
            self.onFailFunc = self.ownFail
        end
        self.onFailArgs = self.onFailArgs or {}   -- vanilla update indexes it (no setOnFail: nil)
    end
    function walkClass:start()
        ISPathFindAction.start(self)
        wrap(self)
    end
    function walkClass:setOnFail(...)
        ISPathFindAction.setOnFail(self, ...)
        if self.ownFail then wrap(self) end   -- after start: behind the own one too
    end
    function walkClass:forceStop()
        if self.holding then self.holding = nil; return end
        ISPathFindAction.forceStop(self)
    end
    function walkClass:forceComplete()
        if self.holding then self.holding = nil; return end
        if self.stopNotComplete then ISPathFindAction.forceStop(self); return end
        ISPathFindAction.forceComplete(self)
    end
    return walkClass
end

-- to the nearest of first; when none of them can be reached, to the nearest of second
local function walkFirstThen(character, first, second)
    local o = ISPathFindAction.pathToNearest(pathFindClass(), character, first)
    o.locationsAlt = second
    return o
end

local function walkToCharger(character, sq)
    if not character:getCurrentSquare() then return nil end
    local sides, corners = centres(sq, SIDES), centres(sq, CORNERS)
    if #sides + #corners == 0 then return nil end
    if #corners == 0 then return ISPathFindAction:pathToNearest(character, sides) end
    if #sides == 0 then return ISPathFindAction:pathToNearest(character, corners) end
    return walkFirstThen(character, sides, corners)
end

-- 15.1b: an action that was going to happen and now cannot says why, once (vanilla calls isValid every tick,
-- LuaTimedActionNew.valid). Quiet when the player walks off or cancels (the keys vanilla ISPathFindAction:update reads)
-- and on a server (no one to show it to).
giveUp = function(action, key)
    if action.told then return false end
    action.told = true
    local c = action.character
    if isServer and isServer() then return false end
    if c.pressedMovement and c:pressedMovement(false) then return false end
    if c.pressedCancelAction and c:pressedCancelAction() then return false end
    tellBad(c, key)
    return false
end

NEVTakeGunAction = ISBaseTimedAction:derive("NEVTakeGunAction")
NEVTakeGunAction.TIME = 20   -- a third of plugging in (15.1 step 3)

function NEVTakeGunAction:sourceSquare()
    return getCell() and getCell():getGridSquare(self.sx, self.sy, self.sz)
end

-- the charger is still there (the kind chosen in the menu) and the character still by it (15.1b wide check; the square
-- stood on at the first call noted)
function NEVTakeGunAction:isValid()
    if not self:source() then return giveUp(self, "IGUI_NEV_ChargerGone") end
    if self.startSq == nil then self.startSq = self.character:getCurrentSquare() or false end
    if not stillByCharger(self.character, self:sourceSquare(), self.startSq or nil) then
        return giveUp(self, "IGUI_NEV_NotByCharger")
    end
    return true
end

-- the charger object (Charging.findSource gives the tile object of that kind on the square)
function NEVTakeGunAction:source()
    local sq = self:sourceSquare()
    return sq and NEVLib.Charging.findSource({ kind = self.kind }, sq)
end

-- facing like vanilla ISActivateGenerator:waitToStart / update
function NEVTakeGunAction:waitToStart()
    local obj = self:source()
    if obj then self.character:faceThisObject(obj) end
    return self.character:shouldBeTurning()
end

function NEVTakeGunAction:update()
    local obj = self:source()
    if obj then self.character:faceThisObject(obj) end
end

function NEVTakeGunAction:start()
    self:setActionAnim("Loot")
    self.character:SetVariable("LootPosition", "Mid")
end

function NEVTakeGunAction:perform()
    ISBaseTimedAction.perform(self)
end

function NEVTakeGunAction:getDuration()
    return NEVTakeGunAction.TIME
end

function NEVTakeGunAction:new(character, kind, sx, sy, sz)
    local o = ISBaseTimedAction.new(self, character)
    o.kind = kind
    o.sx, o.sy, o.sz = sx, sy, sz
    o.maxTime = o:getDuration()
    return o
end

-- 15.1a: "walk there?" is decided when this action's turn comes, from where the character is then - not when the
-- menu opened (the character may still sit in the car, or stand at the port and walk to the charger first). A walk
-- that is needed goes in right after this action (vanilla ISTimedActionQueue.addAfter); none needed adds nothing.
-- Vanilla queueActions is not used: it stops - and so empties the queue - when nothing was added
-- (ISQueueActionsAction:start, ISBaseTimedAction:stop -> resetQueue). target: "charger" (sx, sy, sz) | "port" (area).
NEVApproachAction = ISBaseTimedAction:derive("NEVApproachAction")

function NEVApproachAction:isValid() return true end
function NEVApproachAction:waitToStart() return false end

-- the walk to add, false when none is needed, nil when there is no way (charger: no square to stand on next to it)
function NEVApproachAction:walk()
    local c = self.character
    if self.target == "port" then
        if self.vehicle:isInArea(self.area, c) then return false end
        local a = ISPathFindAction:pathToVehicleArea(c, self.vehicle, self.area)
        if a and a.setOnFail then a:setOnFail(tellBad, c, "IGUI_NEV_NoWayToPort") end
        return a
    end
    local sq = getCell() and getCell():getGridSquare(self.sx, self.sy, self.sz)
    if not sq then return nil end
    if besideCharger(c, sq) then return false end
    local a = walkToCharger(c, sq)
    if a and a.setOnFail then a:setOnFail(tellBad, c, "IGUI_NEV_NoWayToCharger") end
    return a
end

-- Called in start(), while this action is still in the queue: vanilla addAfter (client ISTimedActionQueue.lua:203-222)
-- finds it there (indexOf) and gives nil when it is not, and also when asleep or dragging a corpse - then the walk
-- did not go in, which counts as "no way" too (review 188 after 15.1a), never a silent carry-on.
function NEVApproachAction:start()
    local a = self:walk()
    if a and not ISTimedActionQueue.addAfter(self, a) then a = nil end
    if a == nil then
        tellBad(self.character, self.target == "port" and "IGUI_NEV_NoWayToPort" or "IGUI_NEV_NoWayToCharger")
        self:forceStop()   -- stop() empties the queue: no gun taken, nothing plugged in
        return
    end
    self:forceComplete()
end

-- an error in start(): give up like vanilla ISQueueActionsAction:update
function NEVApproachAction:update()
    self:forceStop()
end

function NEVApproachAction:perform()
    ISBaseTimedAction.perform(self)
end

function NEVApproachAction:new(character, target, vehicle, area, sx, sy, sz)
    local o = ISBaseTimedAction.new(self, character)
    o.target, o.vehicle, o.area = target, vehicle, area
    o.sx, o.sy, o.sz = sx, sy, sz
    o.stopOnWalk, o.stopOnRun, o.stopOnAim = false, false, false
    o.maxTime = -1
    return o
end

return NEVConnectChargerAction
