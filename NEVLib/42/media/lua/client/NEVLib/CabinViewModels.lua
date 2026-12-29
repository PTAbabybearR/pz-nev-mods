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
require "NEVLib/HideWhenOpen"
require "NEVLib/CabinView"
require "NEVLib/Battery"
require "NEVLib/Screen"
require "NEVLib/Nearby"
require "NEVLib/Schedule"
-- their scan handlers show models: they have to run before the panes are put last
require "NEVLib/ModelVariantsModels"
require "NEVLib/HideWhenOpenModels"
require "NEVLib/ArmorModels"

local Util, CabinView, ModelVariants, Battery, Nearby, Schedule =
    NEVLib.Util, NEVLib.CabinView, NEVLib.ModelVariants, NEVLib.Battery, NEVLib.Nearby, NEVLib.Schedule
local Models = {}
NEVLib.CabinViewModels = Models

Models.PEOPLE_MS = 50
Models.MOVES = { "bEnteringVehicle", "bExitingVehicle", "bSwitchingSeat" }

local watched = setmetatable({}, { __mode = "k" })       -- vehicle -> { behind, items, screens = { { part, rear, on, off } } }
local hidden = setmetatable({}, { __mode = "k" })        -- character -> true: hidden here

local function behindOf(v)
    local parts = {}
    for _, id in ipairs(CabinView.BEHIND) do
        local p = v:getPartById(id)
        if p then parts[#parts + 1] = p end
    end
    return parts
end

-- What the scan reads for this module (Nearby.watchParts): the parts behind the panes, and with a screen (front or
-- rear) its part and the battery (whether it is fitted is half of Battery.isPowered).
local function partsOf(v, decl)
    local parts = behindOf(v)
    if decl.screen then parts[#parts + 1] = v:getPartById(CabinView.SCREEN_PART) end
    if decl.rearScreen then parts[#parts + 1] = v:getPartById(NEVLib.Screen.REAR_PART_ID) end
    if decl.screen or decl.rearScreen then parts[#parts + 1] = Battery.part(v) end
    return parts
end

-- The screens' and the battery's items, read again only when the scan saw a part item change.
local function readScreens(w)
    if #w.screens == 0 then return end
    for _, s in ipairs(w.screens) do s.item = s.part:getInventoryItem() end
    w.batteryItem = w.battery and w.battery:getInventoryItem() or false
end

local function watch(v, decl)
    local w = { behind = behindOf(v), items = {}, screens = {} }
    for i, p in ipairs(w.behind) do w.items[i] = p:getInventoryItem() end
    local function screen(partId, modelId, rear)
        local p = modelId and v:getPartById(partId)
        if not p then return end
        local s = { part = p, rear = rear, on = {}, off = {} }     -- 亮着时显示的、收起时显示的
        local function add(list, id)
            local model = p:getScriptPart():getModelById(id)
            if model then list[#list + 1] = { id = id, model = model } end
        end
        add(s.on, modelId)
        local stowed = rear and decl.rearOpen and ModelVariants.chosenOn(v, partId)
        if stowed then
            add(s.on, decl.rearOpen .. stowed)
            add(s.off, stowed)
        end
        w.screens[#w.screens + 1] = s
    end
    screen(CabinView.SCREEN_PART, decl.screen, false)
    screen(NEVLib.Screen.REAR_PART_ID, decl.rearScreen, true)
    if #w.screens > 0 then
        w.battery = Battery.part(v)
        readScreens(w)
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
-- -> true when a model was put on: it is behind the panes too.
local function put(v, s, m, show)
    if show then
        local info = v:setModelVisible(s.part, m.model, true)
        local new = info ~= m.info
        m.info = info
        if new then v:updateDamageOverlayLater() end
        return new
    end
    if m.info ~= false then                              -- nil: not looked at yet, it may be shown from an earlier visit
        m.info = false
        v:setModelVisible(s.part, m.model, false)
        v:updateDamageOverlayLater()
    end
    return false
end

local function setScreen(v, s, powered)
    local fitted = s.item ~= nil
    local lit = fitted and powered
    if lit and s.rear then                               -- 中控屏通电就亮，后排屏要有人打开才放下来
        local dd = s.part:getDeviceData()
        lit = dd ~= nil and dd:getIsTurnedOn() == true
    end
    local new = false
    for _, m in ipairs(s.on) do new = put(v, s, m, lit) or new end
    for _, m in ipairs(s.off) do
        if lit then
            -- 换零件时重摆整车款式、服务器的清单，都会把收起的屏摆回来，开着时每次都再藏一遍。单机真的藏了才补画；
            -- 联机时 setModel 每次都补，所以直接藏：摆它回来的那一下，或者被一起收掉的亮屏重摆时，已经让引擎补画
            m.info = false
            if isClient() then v:setModelVisible(s.part, m.model, false)
            else NEVLib.HideWhenOpen.setModel(v, s.part, m.id, false) end
        else
            new = put(v, s, m, fitted) or new
        end
    end
    return new
end

-- 没通电的车摆好一次就不用再摆：亮面都收着，留下的是收起的屏体，它在服务器的清单里，不会被收掉。
-- 零件换过（look）要重摆。
local function setScreens(v, w, state, look)
    if #w.screens == 0 then return false end
    local powered = Battery.isPowered(v, state, w.batteryItem)
    if w.dark and not powered and not look then return false end
    w.dark = not powered
    local new = false
    for _, s in ipairs(w.screens) do new = setScreen(v, s, powered) or new end
    return new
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
            if look and not new then readScreens(w) end
            local moved = (look and behindChanged(w)) or CabinView.reshown[v]
            CabinView.reshown[v] = nil
            if setScreens(v, w, stateOf and stateOf(v), look) or moved or new then CabinView.panesLast(v, decl) end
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
