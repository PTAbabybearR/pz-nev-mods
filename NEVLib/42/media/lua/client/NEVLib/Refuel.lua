-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: which NEVs near the player are being refuelled. Vanilla has no "being
-- refuelled" state, and its two actions (pump, petrol can) write the tank in whole litres; so a tank whose reading went
-- up counts as being refuelled, for HOLD_MS after the last rise. Client only, read from the shared scan
-- (NEVLib/Nearby): no network messages, nothing saved. The level shown glides to the new reading.
require "NEVLib/Util"
require "NEVLib/Nearby"

local Util, Nearby = NEVLib.Util, NEVLib.Nearby
local Refuel = {}
NEVLib.Refuel = Refuel

Refuel.HOLD_MS = 2000
Refuel.GLIDE_MS = 800        -- a whole litre spread over this
Refuel.RISE_L = 0.05         -- a smaller rise is rounding
Refuel.STALE_MS = 3000       -- a car not read for this long starts over: it may have been filled out of sight

local cars = {}              -- vehicle -> { gas, litres, cap, at, from, since, till }
local active = {}            -- the cars being refuelled at the last scan

-- The bar renderer subscribes to empty/non-empty transitions, including refuel-only cars.
local function setActive(list)
    local changed = (active[1] ~= nil) ~= (list[1] ~= nil)
    active = list
    if changed and Refuel.onActivityChanged then Refuel.onActivityChanged() end
end

function Refuel.scan(found, player, cfgOf)
    local now = getTimestampMs()
    local seen, list = {}, {}
    for i = 1, #found do
        local v = found[i]
        local cfg = cfgOf and cfgOf[v] or Nearby.cfg(v)
        if cfg and cfg.powertrain == "EREV" then
            local old = cars[v]
            -- A part belongs to the car's script; remember it while the car remains in the scan, just like
            -- ArmorModels. Read the item and amount on every scan, as DashInfo.fuel does. Only an active bar
            -- consumes the capacity, so a parked car need not read it.
            local gas = old and old.gas or v:getPartById("GasTank")
            local installed = gas and gas:getInventoryItem()
            local litres = installed and gas:getContainerContentAmount() or 0
            local c = old
            if not c or now - c.at > Refuel.STALE_MS then c = { litres = litres, till = 0 } end
            if litres > c.litres + Refuel.RISE_L then
                c.from, c.since, c.till = Refuel.shown(c, now), now, now + Refuel.HOLD_MS
            end
            c.gas, c.litres, c.at = gas, litres, now
            seen[v] = c
            if now < c.till then
                c.cap = installed and gas:getContainerCapacity() or 0
                list[#list + 1] = v
            end
        end
    end
    cars = seen
    setActive(list)
end

-- The litres to draw now: gliding from the level before the last rise to the reading.
function Refuel.shown(c, now)
    if not c.since then return c.litres end
    local k = Util.clamp((now - c.since) / Refuel.GLIDE_MS, 0, 1)
    return c.from + (c.litres - c.from) * k
end

-- The cars being refuelled (last scan); { litres, cap } of one, or nil.
function Refuel.list() return active end
function Refuel.of(vehicle)
    local c = cars[vehicle]
    local now = getTimestampMs()
    if not c or now >= c.till then return nil end
    return { litres = Refuel.shown(c, now), cap = c.cap }
end

function Refuel.reset() cars = {}; setActive({}) end   -- tests

Nearby.onScan(Util.guard("refuelScan", Refuel.scan))

return Refuel
