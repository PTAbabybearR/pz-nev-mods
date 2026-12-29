-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: a car one can look into (media/shaders/vehicle_nev_multiuv.*). A model pack whose skins carry the glass
-- marks declares in Register.lua
--     cabinView = { screen = "Lit", fixed = { { part = "PassengerCompartment", model = "Glass" } } }
-- `screen` (optional): the model id of the "Radio" part that is the lit screen, shown while the car has power.
-- `rearScreen`（可省）：后排娱乐屏零件上的亮面，这块屏开着时才显示。
-- `rearOpen`（可省）：放下来的屏体随内饰换色。收起的屏体写进 modelVariants，放下来的模型 id 是 rearOpen 加上收起那个的
-- id；开着时换成放下来的，关掉换回去。服务器只知道收起的那个，车停着没人开屏时，各端的模型清单一致。
-- `fixed` (optional): panes that cannot be taken out (a glass roof, quarter windows), each a model of a part that takes
-- no item - vanilla never shows such a model. They are shown here at every createPhysics, on the server too: a
-- multiplayer server sends its whole visible-model list with the car's updates and a client hides what is not in it.
-- With it the client (client/NEVLib/CabinViewModels.lua) keeps the panes drawn after the cabin, lights the screen, and
-- hides the people in the car during the moves that would put them through the roof or the door.
require "NEVLib/Util"
require "NEVLib/HideWhenOpen"
require "NEVLib/Registry"
require "NEVLib/ModelVariants"   -- its OnSpawnVehicleEnd shows the seats, doors and cabin: it has to run before ours

NEVLib = NEVLib or {}
local Util, Registry = NEVLib.Util, NEVLib.Registry
local CabinView = {}
NEVLib.CabinView = CabinView

CabinView.SCREEN_PART = "Radio"
CabinView.PANES = { "WindshieldRear", "Windshield", "WindowRearLeft", "WindowRearRight", "WindowFrontLeft",
                    "WindowFrontRight" }
CabinView.PANE_MODEL = "Default"                         -- the model id of every pane
-- A window that opens is drawn by its door's animation player. Hiding the window leaves its track in that player for
-- good, and the player takes 32: after that the window and the door stand still and every frame logs an error. Playing
-- this anim of the window, which names a clip that does not exist, takes the track off and puts none on
-- (BaseVehicle.playPartAnim). The car script gives it to every window that opens.
CabinView.RELEASE_ANIM = "NEVRelease"
-- What is seen through a pane and can be shown again after it: drawn later than the pane it would be cut out.
CabinView.BEHIND = { "SeatFrontLeft", "SeatFrontRight", "SeatRearLeft", "SeatRearRight", "NEVSeatRearMiddle",
                     "GloveBox", "DoorFrontLeft", "DoorFrontRight", "DoorRearLeft", "DoorRearRight", "TrunkDoor" }
-- vehicle -> true: something of it that a pane can cover was shown again (window armour, seen through the opposite
-- pane), so the next scan puts the panes last.
CabinView.reshown = setmetatable({}, { __mode = "k" })
-- The engine gives every car a random colour, which vanilla's shader lays over a skin where its alpha is low. Ours does
-- not, but Viewpoint draws cars its own way and does: clear panes would come out red or green from car to car. This one
-- leaves glass as it is painted: the hue of the panes, and 0.5 = nothing added to saturation and value.
CabinView.COLOR = { 0.59, 0.5, 0.5 }

-- Problems of a declaration (list of strings, empty when fine); nil / false = none declared.
function CabinView.validate(decl)
    if decl == nil or decl == false then return {} end
    if type(decl) ~= "table" or (decl.screen ~= nil and type(decl.screen) ~= "string")
        or (decl.rearScreen ~= nil and type(decl.rearScreen) ~= "string")
        or (decl.rearOpen ~= nil and type(decl.rearOpen) ~= "string")
        or (decl.fixed ~= nil and type(decl.fixed) ~= "table") then
        return { "cabinView: { screen = <model id of the Radio part>, rearScreen = <model id of the NEVRearScreen part>, "
            .. "rearOpen = <prefix of the lowered models of that part>, fixed = { { part, model }, ... } } (all optional)" }
    end
    local problems = {}
    for i, e in ipairs(decl.fixed or {}) do
        if type(e) ~= "table" or type(e.part) ~= "string" or type(e.model) ~= "string" then
            problems[#problems + 1] = "cabinView.fixed[" .. i .. "]: part and model (strings)"
        end
    end
    return problems
end

local function showFixed(vehicle, decl)
    for _, e in ipairs(decl.fixed or {}) do
        local part = vehicle:getPartById(e.part)
        if part then
            NEVLib.HideWhenOpen.setModel(vehicle, part, e.model, false)
            NEVLib.HideWhenOpen.setModel(vehicle, part, e.model, true)
        end
    end
end

-- Hide and show every pane again: the engine puts a model that is shown at the end of what it draws.
function CabinView.panesLast(vehicle, decl)
    for _, id in ipairs(CabinView.PANES) do
        local part = vehicle:getPartById(id)
        if part and part:getInventoryItem() then         -- vanilla shows no model for a pane that is not there
            if part:getWindow() then vehicle:playPartAnim(part, CabinView.RELEASE_ANIM) end
            NEVLib.HideWhenOpen.setModel(vehicle, part, CabinView.PANE_MODEL, false)
            NEVLib.HideWhenOpen.setModel(vehicle, part, CabinView.PANE_MODEL, true)
        end
    end
    showFixed(vehicle, decl)
end

-- A car out of the client's scan list (another floor, a zoomed-out camera) is right from here on too.
function CabinView.onSpawnEnd(vehicle)
    local cfg = vehicle and Registry.get(vehicle)
    local decl = cfg and cfg.cabinView
    if not decl then return end
    vehicle:setColorHSV(CabinView.COLOR[1], CabinView.COLOR[2], CabinView.COLOR[3])
    if isServer() then showFixed(vehicle, decl) else CabinView.panesLast(vehicle, decl) end
end

Events.OnSpawnVehicleEnd.Add(Util.guardKeep("CabinView.onSpawnEnd", CabinView.onSpawnEnd))

return CabinView
