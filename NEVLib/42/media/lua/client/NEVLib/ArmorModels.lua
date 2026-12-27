-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: armour models follow the car's state (shared/NEVLib/Armor.lua Armor.applyModels): bull bars the installed
-- item (cat-ear easter egg; the part scripts set setAllModelsVisible = false, so nothing shows a bull bar but
-- this), window armour the window (hidden while its window is rolled down). The NEVs around the local player
-- come from the shared scan (NEVLib.Nearby, every 500 ms of real time).
-- Re-applied only when an input of Armor.applyModels changed, found without building a key string: with 30 cars
-- around, a key per car per check is the biggest client cost of the library. A client gets no Lua event when a part,
-- door or window state arrives from the server, so it still has to look; what it looks at is cached when the car enters
-- the scan list:
--   every FAST_MS (Schedule)  the openable windows with fitted, movable armour of the cars within Nearby.NEAR (10
--                             tiles) of the player: isOpen() against the last value - a rolled-down window shows its
--                             gap at once;
--   every scan (500 ms)       the bull bar parts, their parent parts and the window armour parts: the installed item
--                             object against the last one - install, uninstall and a multiplayer item resync (which
--                             makes vanilla show every model of the part again) all put a new object there; and the
--                             windows with fitted, movable armour of the cars 10-30 tiles away (checking those as often costs too much with many
-- cars around; a far car's gap shows within 500 ms). A car entering the list is applied once in full (spawned,
-- loaded, came back in range). The scan reads the item parts above (Nearby.watchParts); this looks at its own only
-- when the scan saw one change.
require "NEVLib/Util"
require "NEVLib/Armor"
require "NEVLib/CabinView"
require "NEVLib/Nearby"
require "NEVLib/Schedule"

local Util, Armor, Nearby, Schedule = NEVLib.Util, NEVLib.Armor, NEVLib.Nearby, NEVLib.Schedule

local FAST_MS = 80
local watched = setmetatable({}, { __mode = "k" })       -- vehicle -> what is looked at (watch(v))
local near = {}                                          -- watched cars with active windows within Nearby.NEAR (last scan)

-- The item scan already knows which grilles are fitted. An empty armour part has no visible model to move,
-- and a meshWindow plate stays in place even with the window down. Rebuild the fast list only on item changes.
-- On install/resync the full apply below uses the current window state, so there is no missed initial change.
local function refreshWindows(w)
    local wins, open = {}, {}
    for i = 1, #w.allWins do
        local e = w.allWins[i]
        if w.items[e.itemIndex] then
            wins[#wins + 1] = e.win
            open[#wins] = e.win:isOpen()
        end
    end
    w.wins, w.open = wins, open
end

-- lookOnly: only the item parts are wanted (Nearby.watchParts), nothing is read; cfg: the car's Registry entry when
-- the caller has it (the scan read it)
local function watch(v, lookOnly, cfg)
    local w = { vehicle = v, parts = {}, items = {}, allWins = {} }
    local function part(p)
        if p then
            w.parts[#w.parts + 1] = p
            if not lookOnly then w.items[#w.parts] = p:getInventoryItem() end
            return #w.parts
        end
    end
    for _, id in ipairs(Armor.MODEL_PARTS) do
        local p = v:getPartById(id)
        if p then
            part(p)
            part(p:getParent())
        end
    end
    local decl
    if cfg then decl = cfg.armor else decl = Armor.declOf(v) end
    for _, a in ipairs(decl or {}) do
        if a.window then
            local itemIndex = part(v:getPartById(a.part))
            if itemIndex and a.meshWindow ~= true and not lookOnly then
                local wp = v:getPartById(a.window)
                local win = wp and wp:getWindow()
                if win and win:isOpenable() then
                    w.allWins[#w.allWins + 1] = { win = win, itemIndex = itemIndex }
                end
            end
        end
    end
    if not lookOnly then refreshWindows(w) end
    return w
end

-- Whether an installed item changed since the last look (and remember the new ones).
local function itemsChanged(w)
    local changed = false
    local parts, items = w.parts, w.items
    for i = 1, #parts do
        local item = parts[i]:getInventoryItem()
        if item ~= items[i] then
            items[i] = item
            changed = true
        end
    end
    return changed
end

-- Whether a window's open state changed since the last look (and remember the new ones).
local function windowsChanged(w)
    local changed = false
    local wins, states = w.wins, w.open
    for i = 1, #wins do
        local open = wins[i]:isOpen()
        if open ~= states[i] then
            states[i] = open
            changed = true
        end
    end
    return changed
end

-- The windows watched here all have a guard fitted, so either change puts something in front of the panes.
local function apply(v)
    Armor.applyModels(v)
    local cfg = Nearby.cfg(v)
    if cfg and cfg.cabinView then NEVLib.CabinView.reshown[v] = true end
end

Nearby.watchParts("armorModelsParts", function(v, cfg) return watch(v, true, cfg).parts end)

Nearby.onScan(Util.guardKeep("armorModels", function(found, player, cfgOf, _, changedOf)
    local nearNow = {}
    for i = 1, #found do
        local v = found[i]
        local w = watched[v]
        local isNear = Nearby.near(v)
        if not w then
            w = watch(v)
            watched[v] = w
            apply(v)
        else
            local changed = (not changedOf or changedOf[v]) and itemsChanged(w)
            if changed then
                refreshWindows(w)
            elseif not isNear and windowsChanged(w) then
                changed = true
            end
            if changed then apply(v) end
        end
        if isNear and w.wins[1] then nearNow[#nearNow + 1] = w end
    end
    near = nearNow
    for v in pairs(watched) do
        if not cfgOf[v] then watched[v] = nil end
    end
end))

Schedule.every("armorModelsFast", FAST_MS, function()
    for i = 1, #near do
        local w = near[i]
        if windowsChanged(w) then apply(w.vehicle) end
    end
end)
