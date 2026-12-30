-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: what the multiplayer server sends one player:
--   tell   { key, bad }   a notice (NEVLib.Power.tell on the server)
--   reason { vehicle, why, command } a refused / failed command (NEVLib.Net.reply)
-- and every client:
--   radio  { vehicle, part, on, channel, volume } the radio / screen the power state switched (NEVLib.Power.applyRadio)
--   v2lClear { x, y } the server cleared the building whose centre square this is (NEVLib.V2L.onServerClear)
--   genRange { range, vertical } the generator range the server reads (NEVLib.Charging.setServerRange)
--   carRoom { vehicle, x, y } a parked car the server moved off a charger's square (NEVLib.FastChargers.onCarRoom)
require "NEVLib/Util"
require "NEVLib/FastChargers"
require "NEVLib/Menu"
require "NEVLib/Power"
require "NEVLib/WelcomeWatch"

local Util = NEVLib.Util
local ServerCommands = {}
NEVLib.ServerCommands = ServerCommands

local function halo(text, bad)
    local player = getPlayer()
    if not player or not text or not HaloTextHelper then return end
    if bad then HaloTextHelper.addBadText(player, text) else HaloTextHelper.addText(player, text) end
end

function ServerCommands.on(module, command, args)
    if module ~= "NEVLib" or type(args) ~= "table" then return end
    if command == "tell" and type(args.key) == "string" then
        halo(Util.text(args.key), args.bad == true)
    elseif command == "reason" and type(args.why) == "string" then
        local vehicle = type(args.vehicle) == "number" and getVehicleById and getVehicleById(args.vehicle) or nil
        -- only reasons the player can act on have a text; anti-cheat refusals stay silent
        halo(NEVLib.Menu.reasonText(vehicle, args.why), true)
        if vehicle and args.command == "welcome" and args.why == "tooFar" then NEVLib.WelcomeWatch.refused(vehicle) end
    elseif command == "radio" then
        NEVLib.Power.applyRadio(args)
    elseif command == "v2lClear" and type(args.x) == "number" and type(args.y) == "number" and NEVLib.V2L then
        NEVLib.V2L.onServerClear(args.x, args.y)
    elseif command == "genRange" and NEVLib.Charging then
        NEVLib.Charging.setServerRange(args)
    elseif command == "carRoom" and type(args.vehicle) == "number" and type(args.x) == "number" and type(args.y) == "number" then
        NEVLib.FastChargers.onCarRoom(args)
    end
end

Events.OnServerCommand.Add(Util.guard("serverCommand", ServerCommands.on))
Events.OnTick.Add(Util.guard("carRoomTick", NEVLib.FastChargers.shiftWaiting))

return ServerCommands
