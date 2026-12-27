-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: the NEVs around the local player, found by one scan that the client modules share.
-- One scan every SCAN_MS of real time (not every so many frames, which would cost more the higher the frame rate),
-- and each module gets the list (Nearby.onScan). The scan walks the cell's vehicles (a Java Set: iterator(), no get)
-- and keeps the NEVs within RADIUS on the player's level - about a third of the cost of a scan square by square with
-- 30 cars around; run by NEVLib/Schedule.
require "NEVLib/Util"
require "NEVLib/Registry"
require "NEVLib/Schedule"
require "NEVLib/State"

local Util, Registry, Schedule, State = NEVLib.Util, NEVLib.Registry, NEVLib.Schedule, NEVLib.State
local Nearby = {}
NEVLib.Nearby = Nearby

Nearby.RADIUS = 30
Nearby.SCAN_MS = 500
Nearby.NEAR = 10                                         -- The cars the armour fast check still looks at

local list = {}
local cfgs = {}                                          -- vehicle -> its Registry entry, for the last scan's list
local nears = {}                                         -- vehicle -> true: within NEAR of the player at the last scan
local listeners = {}
-- vehicle -> its Registry entry, or false for a car that is none of ours: a car's script never changes, so the scan reads it
-- (a Java call and a string cut) once a car, not once a car every scan.
-- The one exception is the vanilla debug menu (ISVehicleMenu.onDebugSetScript / reloadVehicles), which swaps a car's script:
-- not handled, debug only.
local cfgMemo = setmetatable({}, { __mode = "k" })
-- Part items. A client gets no Lua event when a part's item changes (the server's sync, another mod, the debug menus),
-- so the listeners that follow items have to look, and several follow the same parts (the seats and doors: the picked
-- models, the panes drawn after them). Each declares its parts (Nearby.watchParts); the scan reads every such part of a
-- listed car once and passes changedOf (vehicle -> true: one of them changed, or the car is new to the list), so a
-- listener reads its own parts only then. The part lists are made when a car enters the list (part objects stay for
-- the car's life).
local partFns = {}
local partWatch = setmetatable({}, { __mode = "k" })     -- vehicle -> { parts, items, always } while it is listed

-- The NEVs of the last scan, each once.
function Nearby.list() return list end

-- fn(list, player, cfgOf, stateOf, changedOf) after every scan. The last three arguments are optional to use:
-- membership/configuration, the lazy state lookup shared by the synchronous listeners of this scan, and which cars may
-- have a changed part item (see partWatch).
function Nearby.onScan(fn) listeners[#listeners + 1] = fn end

-- fn(vehicle, cfg) -> a list of the car's VehiclePart whose item a listener follows (or nil), asked once a car enters
-- the scan list. A part declared by two listeners is read once.
function Nearby.watchParts(name, fn) partFns[#partFns + 1] = Util.guardKeep(name, fn) end

local function watchOf(v, cfg)
    local w = { parts = {}, items = {} }
    local seen = {}
    for i = 1, #partFns do
        local list = partFns[i](v, cfg)
        if list == nil then
            w.always = true                              -- not known (none declared, or it failed): always look
        else
            for j = 1, #list do
                local p = list[j]
                if not seen[p] then
                    seen[p] = true
                    w.parts[#w.parts + 1] = p
                    w.items[#w.parts] = p:getInventoryItem()
                end
            end
        end
    end
    return w
end

-- The Registry entry of a car in the last scan's list, read once by the scan (a listener asking Registry.get again
-- would pay a Java call a car every scan); any other car: Registry.get.
function Nearby.cfg(v) return cfgs[v] or Registry.get(v) end

-- Whether a car of the last scan's list was within NEAR (the same square box as RADIUS) of the player then (read from
-- the scan's own coordinates, no Java call).
function Nearby.near(v) return nears[v] == true end

function Nearby.scan(player)
    local cell = getCell()
    if not cell or not player then return list end
    local px, py, pz = player:getX(), player:getY(), math.floor(player:getZ())
    local r = Nearby.RADIUS
    local near = Nearby.NEAR
    local found, cfgOf, nearOf = {}, {}, {}
    local it = cell:getVehicles():iterator()
    while it:hasNext() do
        local v = it:next()
        if math.floor(v:getZ()) == pz then
            local dx, dy = math.abs(v:getX() - px), math.abs(v:getY() - py)
            if dx <= r and dy <= r then
                local cfg = cfgMemo[v]
                if cfg == nil then
                    cfg = Registry.get(v) or false
                    cfgMemo[v] = cfg
                end
                if cfg then
                    found[#found + 1] = v
                    cfgOf[v] = cfg
                    if dx <= near and dy <= near then nearOf[v] = true end
                end
            end
        end
    end
    list, cfgs, nears = found, cfgOf, nearOf
    local changedOf = {}
    for i = 1, #found do
        local v = found[i]
        local w = partWatch[v]
        if not w then
            partWatch[v] = watchOf(v, cfgOf[v])
            changedOf[v] = true
        else
            local parts, items = w.parts, w.items
            for j = 1, #parts do
                local item = parts[j]:getInventoryItem()
                if item ~= items[j] then
                    items[j] = item
                    changedOf[v] = true
                end
            end
            if w.always then changedOf[v] = true end
        end
    end
    for v in pairs(partWatch) do
        if not cfgOf[v] then partWatch[v] = nil end
    end
    -- ChargeUI and RexSound both need the vehicle's modData state. Read it once in this scan, never retain
    -- it into the next one (a multiplayer state sync may replace the table).
    local states = {}
    local function stateOf(v)
        local state = states[v]
        if not state then
            state = State.get(v)
            states[v] = state
        end
        return state
    end
    for i = 1, #listeners do listeners[i](found, player, cfgOf, stateOf, changedOf) end
    return found
end

local function scanTask()
    local player = getPlayer()
    if player then Nearby.scan(player) end
end

-- tests: one client tick (the scan when it is due, with the other scheduled work)
Nearby.tick = Schedule.tick

-- Scan now (a charge started from the menu shows its bar at once, ChargeUI.rescan).
function Nearby.rescan()
    Schedule.restart("nearbyNEVs")
    scanTask()
end

-- tests
function Nearby.reset()
    list = {}; cfgs = {}; nears = {}; cfgMemo = setmetatable({}, { __mode = "k" })
    partWatch = setmetatable({}, { __mode = "k" })
    Schedule.reset()
end

Schedule.every("nearbyNEVs", Nearby.SCAN_MS, scanTask)

return Nearby
