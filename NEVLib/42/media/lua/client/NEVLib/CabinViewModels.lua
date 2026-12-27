-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: apply cabinView (shared/NEVLib/CabinView.lua) on the client.
-- Panes: the engine draws a car's models in the order they were shown, and a pane writes depth, so whatever is shown
--   after it is cut out behind it. A car entering the scan list, and one whose seats, doors, cabin, armour or screen
--   changed, gets its panes hidden and shown again: that puts them last. The window's position comes back by itself on the
--   next frame (BaseVehicle.updateAnimationPlayer).
-- Screen: its lit model follows Battery.isPowered; the dark screen under it belongs to the cabin.
-- People: standing up to aim goes through the roof, getting in and out happens beside the door. Only those moves
--   hide the person, and only a person hidden here is shown again.
-- setModelVisible and setDoRender change this side only: nothing is sent or saved.
require "NEVLib/Util"
require "NEVLib/CabinView"
require "NEVLib/Battery"
require "NEVLib/Nearby"
require "NEVLib/Schedule"
-- their scan handlers show models: they have to run before the panes are put last
require "NEVLib/ModelVariantsModels"
require "NEVLib/HideWhenOpenModels"
require "NEVLib/ArmorModels"

local Util, CabinView, Battery, Nearby, Schedule =
    NEVLib.Util, NEVLib.CabinView, NEVLib.Battery, NEVLib.Nearby, NEVLib.Schedule
local Models = {}
NEVLib.CabinViewModels = Models

Models.PEOPLE_MS = 50
Models.MOVES = { "bEnteringVehicle", "bExitingVehicle", "bSwitchingSeat" }

local watched = setmetatable({}, { __mode = "k" })       -- vehicle -> { behind, items, screen, screenModel, lit }
local hidden = setmetatable({}, { __mode = "k" })        -- character -> true: hidden here

local function behindOf(v)
    local parts = {}
    for _, id in ipairs(CabinView.BEHIND) do
        local p = v:getPartById(id)
        if p then parts[#parts + 1] = p end
    end
    return parts
end

-- What the scan reads for this module (Nearby.watchParts): the parts behind the panes, and with a screen its part and
-- the battery (whether it is fitted is half of Battery.isPowered).
local function partsOf(v, decl)
    local parts = behindOf(v)
    if decl.screen then
        parts[#parts + 1] = v:getPartById(CabinView.SCREEN_PART)
        parts[#parts + 1] = Battery.part(v)
    end
    return parts
end

-- The screen's and the battery's items, read again only when the scan saw a part item change.
local function readScreen(w)
    w.screenItem = w.screen:getInventoryItem()
    w.batteryItem = w.battery and w.battery:getInventoryItem() or false
end

local function watch(v, decl)
    local w = { behind = behindOf(v), items = {} }
    for i, p in ipairs(w.behind) do w.items[i] = p:getInventoryItem() end
    local radio = decl.screen and v:getPartById(CabinView.SCREEN_PART)
    w.screenModel = radio and radio:getScriptPart():getModelById(decl.screen)
    w.screen = w.screenModel and radio or nil
    if w.screen then
        w.battery = Battery.part(v)
        readScreen(w)
    end
    return w
end

local function behindChanged(w)
    local changed = false
    for i, p in ipairs(w.behind) do
        local item = p:getInventoryItem()
        if item ~= w.items[i] then
            w.items[i] = item
            changed = true
        end
    end
    return changed
end

-- The lit model is known to this side only, so a server's visible-model list takes it off without a word: it is asked
-- for at every scan (nothing happens when it is already there), and the object that comes back is a new one when it had
-- been taken off.
-- -> true when the lit model was put on: it is behind the panes too.
local function setScreen(v, w, state)
    if not w.screen then return false end
    if w.screenItem ~= nil and Battery.isPowered(v, state, w.batteryItem) then
        local info = v:setModelVisible(w.screen, w.screenModel, true)
        local new = info ~= w.lit
        w.lit = info
        return new
    end
    if w.lit ~= false then                               -- nil: not looked at yet, it may be lit from an earlier visit
        w.lit = false
        v:setModelVisible(w.screen, w.screenModel, false)
    end
    return false
end

-- The parts are looked at here only when the scan saw one of them change.
Nearby.watchParts("cabinViewParts", function(v, cfg)
    local decl = cfg and cfg.cabinView
    return decl and partsOf(v, decl) or {}
end)

function Models.onScan(found, _, cfgOf, stateOf, changedOf)
    local inList = {}
    for _, v in ipairs(found) do
        local cfg = cfgOf and cfgOf[v] or Nearby.cfg(v)  -- the scan read it
        local decl = cfg and cfg.cabinView
        if decl then
            inList[v] = true
            local w = watched[v]
            local new = not w
            if new then
                w = watch(v, decl)
                watched[v] = w
            end
            local look = not changedOf or changedOf[v]
            if look and w.screen and not new then readScreen(w) end
            local moved = (look and behindChanged(w)) or CabinView.reshown[v]
            CabinView.reshown[v] = nil
            if setScreen(v, w, stateOf and stateOf(v)) or moved or new then CabinView.panesLast(v, decl) end
        end
    end
    local near = false
    for v in pairs(watched) do
        if not inList[v] then watched[v] = nil else near = true end
    end
    if near then Models.readPeople() end
end

-- Whether this person must not be drawn now.
function Models.mustHide(chr)
    local v = chr:getVehicle()
    if not v or not watched[v] then return false end
    if chr:isAiming() then return true end
    for _, name in ipairs(Models.MOVES) do
        if chr:getVariableBoolean(name) then return true end
    end
    return false
end

local function person(chr)
    if not chr then return end
    local hide = Models.mustHide(chr)
    if hide and not hidden[chr] and chr:getDoRender() then
        hidden[chr] = true
        chr:setDoRender(false)
    elseif not hide and hidden[chr] then
        hidden[chr] = nil
        chr:setDoRender(true)
    end
end

local active = false                                     -- such a car is near, or was at the last look
-- The players looked at every PEOPLE_MS, read again at every scan while such a car is near: building the online
-- player list is the dearest part of a look, and who is online changes far less often than every 50 ms. A player who
-- joins is looked at from the next scan on, and the car they could sit in only counts once a scan has listed it.
local people = {}

function Models.readPeople()
    local list = {}
    if isClient() then
        local online = getOnlinePlayers()
        for i = 0, online:size() - 1 do list[#list + 1] = online:get(i) end
    else
        for i = 0, getNumActivePlayers() - 1 do
            local p = getSpecificPlayer(i)
            if p then list[#list + 1] = p end
        end
    end
    people = list
end

function Models.people()
    local near = false
    for _ in pairs(watched) do near = true; break end
    if not near and not active then return end
    active = near                                        -- one more look after the last car left: shows its people
    for i = 1, #people do person(people[i]) end
    if not near then
        for chr in pairs(hidden) do person(chr) end      -- one hidden here who left the list is shown again too
    end
end

Nearby.onScan(Util.guardKeep("cabinViewScan", Models.onScan))
Schedule.every("cabinViewPeople", Models.PEOPLE_MS, Models.people)

return Models
