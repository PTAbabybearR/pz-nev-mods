-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: the client's safety net for the picked models (shared/NEVLib/ModelVariants.lua). Spawn,
-- load, install, uninstall and a blown tire are handled where they happen (OnSpawnVehicleEnd,
-- NEVLib/ModelVariantsHooks), and a multiplayer client takes over the server's visible-model list. A part
-- item changed some other way (another mod, the debug menus) gets no Lua event on the client, so the NEVs around the
-- player that declare modelVariants are looked at with the shared scan (NEVLib.Nearby, every 500 ms; the
-- NEVLib/ArmorModels and NEVLib/HideWhenOpenModels way): a car entering the list is applied once in full, then
-- only when the item object of one of its declared parts that take an item changed. The scan reads those parts
-- (Nearby.watchParts) and this looks at its own only when the scan saw one change.
require "NEVLib/Util"
require "NEVLib/ModelVariants"
require "NEVLib/Nearby"

local Util, ModelVariants, Nearby = NEVLib.Util, NEVLib.ModelVariants, NEVLib.Nearby

local watched = setmetatable({}, { __mode = "k" })       -- vehicle -> { parts, items }

-- the declared parts that take an item
local function partsOf(v, decl)
    local parts = {}
    for _, e in ipairs(decl) do
        for _, pid in ipairs(e.parts) do
            local p = v:getPartById(pid)
            local types = p and p:getItemType()
            if types and not types:isEmpty() then parts[#parts + 1] = p end
        end
    end
    return parts
end

local function watch(v, decl)
    local w = { parts = partsOf(v, decl), items = {} }
    for i, p in ipairs(w.parts) do w.items[i] = p:getInventoryItem() end
    return w
end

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

Nearby.watchParts("modelVariantsParts", function(v, cfg)
    local decl = cfg and cfg.modelVariants
    return decl and partsOf(v, decl) or {}
end)

Nearby.onScan(Util.guardKeep("modelVariantsScan", function(found, player, cfgOf, _, changedOf)
    for i = 1, #found do
        local v = found[i]
        local cfg = cfgOf[v]                             -- the scan read it
        local decl = cfg and cfg.modelVariants
        if decl then
            local w = watched[v]
            if not w then
                watched[v] = watch(v, decl)
                ModelVariants.apply(v)
            elseif (not changedOf or changedOf[v]) and itemsChanged(w) then
                ModelVariants.apply(v)
            end
        end
    end
    for v in pairs(watched) do
        if not cfgOf[v] or not cfgOf[v].modelVariants then watched[v] = nil end
    end
end))
