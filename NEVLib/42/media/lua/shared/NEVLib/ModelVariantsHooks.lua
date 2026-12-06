-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: keep the picked models (NEVLib/ModelVariants, GitHub #452) right where a part's item changes. With
-- setAllModelsVisible = false vanilla shows no model when a part is installed and hides none when it is taken off,
-- and VehicleUtils.RemoveTire (a blown or worn-out tire, Vehicles.Update.Tire) hides only the model with the id
-- InflatedTirePlusWheel (server/Vehicles/Vehicles.lua:1356-1359): another wheel would float where the tire was. So
-- after vanilla's install / uninstall complete and RemoveTire, a declared part of a declared car is re-applied from
-- its current state - not from vanilla's return value, which tells nothing (uninstall returns true on failure too,
-- install returns true on success and failure alike, NEVLib/V2L's refusal returns false). These run where vanilla
-- runs them (single player; the server in multiplayer, whose visible-model list goes to the clients). Vanilla's
-- arguments and result pass through unchanged; a car without a declaration costs one Registry lookup.
-- Wrapped on OnGameBoot, not at load: vanilla's server/Vehicles/Vehicles.lua rebuilds the whole table
-- (VehicleUtils = {}, :1002), and a wrapper put on before that would be lost (the NEVLib/WallCharger way). In single
-- player server/ is not loaded yet at OnGameBoot (NEVLib/WallChargerCursor, #183 probe 11-03), so RemoveTire is
-- missing there: tried again at OnGameStart (single player, clients) and OnServerStarted (the dedicated server). Each
-- is wrapped once (the classes marked, RemoveTire known by its wrapper); one still missing at those last two is
-- skipped with a WARN line (another mod took it away).
require "NEVLib/Util"
require "NEVLib/ModelVariants"

local Util, ModelVariants = NEVLib.Util, NEVLib.ModelVariants
local Hooks = {}
NEVLib.ModelVariantsHooks = Hooks

local after = Util.guardKeep("ModelVariants.afterPartChange", ModelVariants.afterPartChange)

local function wrapComplete(name)
    local cls = rawget(_G, name)
    if type(cls) ~= "table" or type(cls.complete) ~= "function" then return false end
    if cls.nevVariantsWrapped then return true end
    local orig = cls.complete
    cls.complete = function(self, ...)
        local r = orig(self, ...)
        if self then after(self.vehicle, self.part) end
        return r
    end
    cls.nevVariantsWrapped = true
    return true
end

local wrappedRemoveTire                                  -- the wrapper put on VehicleUtils.RemoveTire
local function wrapRemoveTire()
    local vu = rawget(_G, "VehicleUtils")
    if type(vu) ~= "table" or type(vu.RemoveTire) ~= "function" then return false end
    if vu.RemoveTire == wrappedRemoveTire then return true end
    local orig = vu.RemoveTire
    wrappedRemoveTire = function(part, ...)
        local r = orig(part, ...)
        if part then after(part:getVehicle(), part) end
        return r
    end
    vu.RemoveTire = wrappedRemoveTire
    return true
end

-- Whether each of the three is wrapped now (L2 SelfTest, tests): the classes' marks; RemoveTire by being our wrapper
-- (a VehicleUtils rebuilt after the wrap holds vanilla's own again).
function Hooks.installed()
    local i, u, vu = rawget(_G, "ISInstallVehiclePart"), rawget(_G, "ISUninstallVehiclePart"), rawget(_G, "VehicleUtils")
    return {
        install = type(i) == "table" and i.nevVariantsWrapped == true,
        uninstall = type(u) == "table" and u.nevVariantsWrapped == true,
        removeTire = type(vu) == "table" and wrappedRemoveTire ~= nil and vu.RemoveTire == wrappedRemoveTire,
    }
end

-- Wrap what is there and not wrapped yet (OnGameBoot, OnGameStart, OnServerStarted; the tests call it after their
-- stand-ins); `warn`: log the ones still missing. Returns Hooks.installed().
function Hooks.install(warn)
    local got = { install = wrapComplete("ISInstallVehiclePart"), uninstall = wrapComplete("ISUninstallVehiclePart"),
                  removeTire = wrapRemoveTire() }
    for k, ok in pairs(got) do
        if not ok and warn then Util.log("WARN", { where = "ModelVariantsHooks", missing = k }) end
    end
    return Hooks.installed()
end

Events.OnGameBoot.Add(Util.guard("modelVariantsBoot", function() return Hooks.install(false) end))
Events.OnGameStart.Add(Util.guard("modelVariantsStart", function() return Hooks.install(true) end))
Events.OnServerStarted.Add(Util.guard("modelVariantsServer", function() return Hooks.install(true) end))

return Hooks
