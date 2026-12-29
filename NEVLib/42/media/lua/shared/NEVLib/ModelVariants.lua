-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: a car shows one of several models on a part, picked once when the car is spawned. A model pack declares in
--     Register.lua
--     modelVariants = { { name = "cabin", parts = { "GloveBox" }, models = { White = 1, Brown = 1 }, legacy = "White" } }
-- `parts` share one pick (the four tires of an optional wheel); `models` are model ids of those parts with their
-- weights; `legacy` is what a car read from a save made before the declaration shows. The part scripts set
-- setAllModelsVisible = false, so the engine shows none of them on its own and this module shows exactly one.
-- The pick is made where the car is made (single player, the server) and kept in the car's modData under KEY; a
-- client never picks, it shows what the server's modData says. The engine never saves which models show: every
-- createPhysics (spawn, load, a client receiving the car) re-applies (OnSpawnVehicleEnd). A multiplayer server sends
-- its whole visible-model list with the car's updates and the client takes it over (VehiclePartModels), so the server's
-- list has to stay right: install, uninstall and a blown tire re-apply there (NEVLib/ModelVariantsHooks);
-- the client also re-applies when a part's item changes (client/NEVLib/ModelVariantsModels.lua). A car without a
-- declaration is never touched.
require "NEVLib/Util"
require "NEVLib/HideWhenOpen"
require "NEVLib/Registry"
require "NEVLib/Armor"       -- the cross checks of validate (bull bar parts, the charge gun part) always run
require "NEVLib/ChargeGun"

NEVLib = NEVLib or {}
local Util, Registry = NEVLib.Util, NEVLib.Registry
local ModelVariants = {}
NEVLib.ModelVariants = ModelVariants

ModelVariants.KEY = "NEVLibVariants"   -- vehicle modData: { [entry name] = model id }

local function isList(t)
    return type(t) == "table" and #t > 0
end

-- Problems of a declaration (list of strings, empty when fine); nil / false = none declared. `cfg` (the car's whole
-- registered config, optional) adds the checks against the other modules that set models on parts: the bull bar
-- parts (Armor), the charge gun part (ChargeGun, its models set by client/NEVLib/ChargeLook) and the hideWhenOpen
-- (part, model) pairs.
function ModelVariants.validate(decl, cfg)
    local problems = {}
    if decl == nil or decl == false then return problems end
    if not isList(decl) then
        problems[#problems + 1] = "modelVariants: a list of { name, parts, models, legacy }"
        return problems
    end
    local names, partOf = {}, {}
    for i, e in ipairs(decl) do
        local at = "modelVariants[" .. i .. "]"
        if type(e) ~= "table" then
            problems[#problems + 1] = at .. ": a table"
        else
            if type(e.name) ~= "string" or e.name == "" then
                problems[#problems + 1] = at .. ": name (a string)"
            elseif names[e.name] then
                problems[#problems + 1] = at .. ": name " .. e.name .. " used twice"
            else
                names[e.name] = true
            end
            if not isList(e.parts) then
                problems[#problems + 1] = at .. ": parts (a list of part ids)"
            else
                for _, p in ipairs(e.parts) do
                    if type(p) ~= "string" or p == "" then
                        problems[#problems + 1] = at .. ": parts: a part id (string)"
                    elseif partOf[p] then
                        problems[#problems + 1] = at .. ": part " .. p .. " already in modelVariants[" .. partOf[p] .. "]"
                    else
                        partOf[p] = i
                    end
                end
            end
            local n = 0
            if type(e.models) ~= "table" then
                problems[#problems + 1] = at .. ": models ({ [model id] = weight })"
            else
                for id, w in pairs(e.models) do
                    n = n + 1
                    if type(id) ~= "string" or id == "" then
                        problems[#problems + 1] = at .. ": models: a model id (string)"
                    end
                    -- NaN (w ~= w) said on its own, not as `not (w > 0)`: LuaJIT 2.1, which runs the unit tests, now
                    -- and then compiles that form into a trace that, after one NaN, refuses every later weight, 1
                    -- included. The game runs Kahlua (no JIT): same meaning there.
                    if type(w) ~= "number" or w ~= w or w <= 0 then
                        problems[#problems + 1] = at .. ": models." .. tostring(id) .. " weight " .. tostring(w) .. " (> 0)"
                    end
                end
                if n < 2 then problems[#problems + 1] = at .. ": models: at least 2" end
                if e.legacy == nil or e.models[e.legacy] == nil then
                    problems[#problems + 1] = at .. ": legacy " .. tostring(e.legacy) .. " (one of models)"
                end
            end
        end
    end
    if cfg then
        local armorParts = NEVLib.Armor and NEVLib.Armor.MODEL_PARTS or {}
        for _, p in ipairs(armorParts) do
            if partOf[p] then problems[#problems + 1] = "modelVariants: part " .. p .. " is a bull bar model part (Armor)" end
        end
        local gun = NEVLib.ChargeGun and NEVLib.ChargeGun.PART
        if gun and partOf[gun] then
            problems[#problems + 1] = "modelVariants: part " .. gun .. " is the charge gun part (ChargeGun)"
        end
        for _, h in ipairs(type(cfg.hideWhenOpen) == "table" and cfg.hideWhenOpen or {}) do
            local hp = type(h) == "table" and (h.part or h.door)
            local i = hp and partOf[hp]
            if i and type(decl[i].models) == "table" and decl[i].models[h.model] ~= nil then
                problems[#problems + 1] = "modelVariants: " .. hp .. " model " .. tostring(h.model) .. " is also in hideWhenOpen"
            end
        end
    end
    return problems
end

-- The declaration of a car (nil: none, or not one of ours).
function ModelVariants.declOf(vehicle)
    local cfg = Registry.get(vehicle)
    return cfg and cfg.modelVariants or nil
end

-- The entry's model ids in a fixed order (by id), each with its weight.
local orderCache = setmetatable({}, { __mode = "k" })
local function ordered(e)
    local o = orderCache[e]
    if not o then
        o = {}
        for id in pairs(e.models) do o[#o + 1] = id end
        Util.sort(o, function(a, b) return a < b end)
        orderCache[e] = o
    end
    return o
end

-- The model id a uniform u in [0, 1) lands on, the weights taken in id order.
function ModelVariants.pick(e, u)
    local ids = ordered(e)
    local total = 0
    for _, id in ipairs(ids) do total = total + e.models[id] end
    local acc = 0
    for _, id in ipairs(ids) do
        acc = acc + e.models[id] / total
        if u < acc then return id end
    end
    return ids[#ids]
end

local function store(vehicle)
    local md = vehicle:getModData()
    local s = md[ModelVariants.KEY]
    if type(s) ~= "table" then
        s = {}
        md[ModelVariants.KEY] = s
    end
    return s
end

-- What the car's modData holds for the entry (nil: nothing yet), read without writing.
function ModelVariants.stored(vehicle, e)
    local s = vehicle:getModData()[ModelVariants.KEY]
    return type(s) == "table" and s[e.name] or nil
end

-- The model the entry shows on this car: the stored pick, or `legacy` when there is none or it is no longer declared.
function ModelVariants.chosen(vehicle, e)
    local id = ModelVariants.stored(vehicle, e)
    if id ~= nil and e.models[id] ~= nil then return id end
    return e.legacy
end

-- The model id the part shows on this car (nil: the part is in no entry).
function ModelVariants.chosenOn(vehicle, partId)
    for _, e in ipairs(ModelVariants.declOf(vehicle) or {}) do
        for _, pid in ipairs(e.parts) do
            if pid == partId then return ModelVariants.chosen(vehicle, e) end
        end
    end
    return nil
end

-- Authoritative side (single player, the server): give every entry without a pick one - `legacy` for a car read
-- from a save (fromSave), a weighted random pick for a new one. A pick already there is never changed. Returns the
-- number of picks written.
function ModelVariants.choose(vehicle, fromSave)
    if isClient() then return 0 end
    local decl = ModelVariants.declOf(vehicle)
    if not decl then return 0 end
    local n = 0
    for _, e in ipairs(decl) do
        if ModelVariants.stored(vehicle, e) == nil then
            store(vehicle)[e.name] = fromSave and e.legacy or ModelVariants.pick(e, ZombRand(1000000) / 1000000)
            n = n + 1
        end
    end
    return n
end

-- Whether a part shows its models at all: one that takes an item shows them only with one fitted.
local function fitted(part)
    local types = part:getItemType()
    if types and not types:isEmpty() then return part:getInventoryItem() ~= nil end
    return true
end

-- Should model `id` of the entry show on `part` now?
function ModelVariants.visible(vehicle, e, part, id)
    return id == ModelVariants.chosen(vehicle, e) and fitted(part)
end

local function applyEntry(vehicle, e, onlyPart)
    local want = ModelVariants.chosen(vehicle, e)
    for _, pid in ipairs(e.parts) do
        if onlyPart == nil or onlyPart == pid then
            local part = vehicle:getPartById(pid)
            if part then
                local show = fitted(part)
                for _, id in ipairs(ordered(e)) do NEVLib.HideWhenOpen.setModel(vehicle, part, id, show and id == want) end
            end
        end
    end
end

-- Show exactly the chosen model of every entry (or of the entries with part id `onlyPart`); a car without a
-- declaration is left alone. Returns whether anything was declared.
function ModelVariants.apply(vehicle, onlyPart)
    local decl = vehicle and ModelVariants.declOf(vehicle)
    if not decl then return false end
    for _, e in ipairs(decl) do
        if onlyPart == nil then
            applyEntry(vehicle, e, nil)
        else
            for _, pid in ipairs(e.parts) do
                if pid == onlyPart then applyEntry(vehicle, e, onlyPart) break end
            end
        end
    end
    return true
end

-- Whether the part is in one of the car's entries (the hooks re-apply only those).
function ModelVariants.declares(vehicle, partId)
    for _, e in ipairs(ModelVariants.declOf(vehicle) or {}) do
        for _, pid in ipairs(e.parts) do
            if pid == partId then return true end
        end
    end
    return false
end

-- A part's item changed (install, uninstall, a blown tire): re-apply that part if it is declared.
function ModelVariants.afterPartChange(vehicle, part)
    if not vehicle or not part then return false end
    local id = part:getId()
    if not ModelVariants.declares(vehicle, id) then return false end
    ModelVariants.apply(vehicle, id)
    return true
end

-- Cars whose OnSpawnVehicleStart this createPhysics has fired (kept from Start to End, as Armor.fromSave): End picks at
-- random only for a car that came without one.
local sawStart = setmetatable({}, { __mode = "k" })
ModelVariants.sawStart = sawStart   -- tests

-- OnSpawnVehicleStart: the car's `created` is still false for a new car and true for one read from a save
-- (NEVLib/Armor); createPhysics sets it right after. Pick here, before the parts' init.
function ModelVariants.onSpawnStart(vehicle)
    if not vehicle then return end
    sawStart[vehicle] = true
    if not ModelVariants.declOf(vehicle) then return end
    ModelVariants.choose(vehicle, vehicle:isCreated())
end

-- OnSpawnVehicleEnd: after createParts / initParts. An entry still without a pick: a car that came without
-- OnSpawnVehicleStart (createPhysics(spawnSwap = true) from BaseVehicle.scriptReloaded: rebuilt with its parts
-- cleared, a new car; no caller found in 42.22.2, kept as a defence) is picked at random; one whose Start did run
-- but picked nothing (an error swallowed there) gets `legacy` - never a random look on what may be an old car.
-- Then every side shows the pick.
function ModelVariants.onSpawnEnd(vehicle)
    if not vehicle then return end
    local saw = sawStart[vehicle]
    sawStart[vehicle] = nil
    if not ModelVariants.declOf(vehicle) then return end
    ModelVariants.choose(vehicle, saw == true)
    ModelVariants.apply(vehicle)
end

Events.OnSpawnVehicleStart.Add(Util.guardKeep("ModelVariants.onSpawnStart", ModelVariants.onSpawnStart))
Events.OnSpawnVehicleEnd.Add(Util.guardKeep("ModelVariants.onSpawnEnd", ModelVariants.onSpawnEnd))

return ModelVariants
