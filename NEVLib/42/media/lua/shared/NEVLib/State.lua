-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: per-vehicle state kept in the vehicle's modData (saved with the
-- game). Versioned so later releases can migrate old saves.
require "NEVLib/Util"

local State = {}
NEVLib.State = State

State.VERSION = 1
-- modData key. Never read or move a "nev" table: on a public car it may be another mod's.
State.KEY = "NEVLib"

State.MODES = { "ev", "hybrid", "fuel" } -- EV priority / hybrid / fuel priority

local function fresh()
    return {
        v = State.VERSION,
        mode = "ev",
        exitAllOff = false, -- vehicle setting: leaving the car turns off every device, fridge too
        keepLights = false, -- vehicle setting: the headlights stay as they were at power-off; add-only field, no migration
        engineSoundOff = false, -- vehicle setting: the simulated engine sound is off; add-only field, no migration (nil = on)
        holdSoc = nil,      -- fuel priority: SOC to hold (captured when switching)
        snap = nil,         -- devices remembered at power-off
        camping = false,
        rexOn = false,
        parkedRex = nil,    -- parked recharge running; add-only field, no migration
        charge = nil,       -- { kind = "fast"|"slow", x, y, z, sx, sy, sprite }
        kwhPerKm = nil,     -- moving average for the range estimate
        v2l = nil,          -- vehicle-to-load: { unlocked, wearK, on, gx, gy, gz, fuelW, kw, stop }; add-only field, none = locked
        stationGive = nil,  -- { id, untilH } the power station giving to this car (PowerStation.markGiving); add-only field
        poweredOnce = nil,  -- powered on (drive / camping) at least once; add-only field, old saves: Battery.everPowered
        lastSpeed = 0,
    }
end

function State.get(vehicle)
    local md = vehicle:getModData()
    local s = md[State.KEY]
    if type(s) ~= "table" then
        s = fresh()
        md[State.KEY] = s
    elseif (s.v or 0) < State.VERSION then
        for k, v in pairs(fresh()) do
            if s[k] == nil then s[k] = v end
        end
        s.v = State.VERSION
    end
    return s
end

return State
