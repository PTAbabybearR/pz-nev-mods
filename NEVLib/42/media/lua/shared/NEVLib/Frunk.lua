-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: the frunk, every NEV's second storage box. A car pack adds
-- it with two script lines: `template = NEVFrunk,` (the library's vehicle template, scripts/vehicles/nev_frunk.txt)
-- and the part's container capacity, plus `template! = NEVFrunkUse,` for the E keys. This is the template's container
-- test and the E key handlers.
NEVLib = NEVLib or {}
local Frunk = {}
NEVLib.Frunk = Frunk

-- The lid in front of the box (vanilla's bonnet part; a front bull bar rides on it and does not block it).
Frunk.LID = "EngineDoor"

-- Reachable on foot in the part's own area (Engine: in front of the car) while the lid is open or not fitted - the
-- vanilla trunk's rule behind its tailgate (Vehicles.ContainerAccess.TruckBed) with the lid in place of the
-- tailgate. Not from inside a car (the frunk does not open into the cabin), and only with the frunk item in the part:
-- the part keeps its container when the item is gone (like the roof rack, NEVLib.Armor.roofRackAccess).
function Frunk.access(vehicle, part, chr)
    if chr:getVehicle() then return false end
    if not part:getInventoryItem() then return false end
    if not vehicle:isInArea(part:getArea(), chr) then return false end
    local lid = vehicle:getPartById(Frunk.LID)
    if lid and lid:getDoor() and lid:getInventoryItem() and not lid:getDoor():isOpen() then return false end
    return true
end

-- E in front of the car (the lid's area): open or close the lid, nothing else. Vanilla's bonnet
-- (Vehicles.Use.EngineDoor) follows the lid with the mechanics window and its read; a frunk is opened to take
-- things out, so the window moves to the front wheels (useSide). Locked lid and missing key as vanilla's E; a lid
-- that is not fitted has nothing to open.
function Frunk.useLid(vehicle, part, chr)
    local door = part:getDoor()
    if not door or not part:getInventoryItem() then return end
    if door:isOpen() then
        ISTimedActionQueue.add(ISCloseVehicleDoor:new(chr, vehicle, part))
        return
    end
    if door:isLocked() and VehicleUtils.RequiredKeyNotFound(part, chr) then
        ISTimedActionQueue.add(ISUnlockVehicleDoor:new(chr, part))
    end
    ISTimedActionQueue.add(ISOpenVehicleDoor:new(chr, vehicle, part))
end

-- E at either front wheel (with or without the tire): the mechanics window, as vanilla's E at a car without a
-- bonnet - opened with its usual read, closed again if it is showing. No lid is passed, so the window leaves the
-- lid as it is.
function Frunk.useSide(vehicle, part, chr)
    local ui = getPlayerMechanicsUI(chr:getPlayerNum())
    if not ui then return end
    if ui:isReallyVisible() then
        ui:close()
    else
        ISTimedActionQueue.add(ISOpenMechanicsUIAction:new(chr, vehicle, nil))
    end
end

return Frunk
