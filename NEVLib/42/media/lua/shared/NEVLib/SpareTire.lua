require "NEVLib/Registry"

local Registry, Util = NEVLib.Registry, NEVLib.Util
local SpareTire = {}
NEVLib.SpareTire = SpareTire

local CREATE = "NEVLib.SpareTire.create"
local warned = setmetatable({}, { __mode = "k" })
local spawning = setmetatable({}, { __mode = "k" })
local tracked = setmetatable({}, { __mode = "k" })
local PRESSURE = "NEVSpareTirePressure"
local PROVISIONED = "NEVSpareTireProvisioned"

local function warn(cfg, id, problem)
    if warned[cfg] then return end
    warned[cfg] = true
    Util.log("WARN", { where = "SpareTire", model = cfg.scriptName, side = cfg.spareTire.side, part = id, problem = problem })
end

local function declaredPart(vehicle, cfg)
    local id = cfg.spareTire.part
    local part = vehicle:getPartById(id)
    local items = part and part:getItemType()
    if part and part:getWheelIndex() == -1 and not part:isContainer()
            and part:getLuaFunction("create") == CREATE and items and not items:isEmpty() then
        return part
    end
    warn(cfg, id, "missing or invalid spare tire part (expected NEVSpareTire with itemType)")
end

local function damageSources(vehicle, cfg)
    local sources = {}
    for _, id in ipairs(cfg.spareTire.damageParts) do
        local body = vehicle:getPartById(id)
        if not body or body:getWheelIndex() ~= -1 then
            warn(cfg, id, "missing or invalid spare tire damage source (expected a body part)")
            return
        end
        sources[#sources + 1] = { part = body, item = body:getInventoryItem(), condition = body:getCondition() }
    end
    return sources
end

-- B42 applies crash damage directly in Java. Each model names the body parts that indicate
-- a hit on its declared side. Use the largest loss since the last tick so that a hit
-- affecting several parts only charges the spare once, at the original damage scale.
local function checkDamage(entry)
    local spare = entry.part
    local fitted = spare:getInventoryItem()
    local loss = 0
    local sources = entry.sources
    for i = 1, #sources do
        local source = sources[i]
        local part = source.part
        local item = part:getInventoryItem()
        local condition = part:getCondition()
        -- Replacing a body part with a more worn one is maintenance, not damage.
        -- Most cars have no new damage on this tick. Still refresh the
        -- item identities so a later hit is distinguished from a replacement.
        if condition < source.condition and (item == source.item or (not item and condition == 0)) then
            loss = math.max(loss, source.condition - condition)
        end
        source.item, source.condition = item, condition
    end
    if loss > 0 and fitted and fitted == entry.fitted and spare:getCondition() > 0 then
        spare:damage(loss)
    end
    entry.fitted = fitted
end

function SpareTire.checkDamage(vehicle)
    local entry = tracked[vehicle]
    if entry then checkDamage(entry) end
end

local damageTick = Util.guardKeep("SpareTire.damage", function()
    for vehicle, entry in pairs(tracked) do
        if vehicle:isRemovedFromWorld() then
            tracked[vehicle] = nil
        else
            checkDamage(entry)
        end
    end
end)
local ticking = false

-- Only the authoritative side (server or single player) ever tracks a vehicle, so register
-- the per-tick check on the first tracked vehicle; MP clients never pay for an idle tick.
local function track(vehicle, entry)
    tracked[vehicle] = entry
    if not ticking then
        ticking = true
        Events.OnTick.Add(damageTick)
    end
end

local function provision(vehicle, part)
    -- Vehicles.Create.Tire calls this same helper before inflating the road tire.
    -- It picks the item tier and rolls its condition using the original zone and sandbox rules.
    local item = VehicleUtils.createPartInventoryItem(part)
    local capacity = item and item:getMaxCapacity() or 0
    if capacity > 0 then
        local minimum = vehicle:isGoodCar() and capacity / 1.5 or capacity - capacity / 3
        item:setItemCapacity(ZombRand(minimum, capacity))
        SpareTire.installed(vehicle, part)
    end
    return item
end

function SpareTire.create(vehicle, part)
    if not spawning[vehicle] or vehicle:getModData()[PROVISIONED] then return end
    SpareTire.refill(vehicle, part)
end

-- "Repair vehicle" / "repair part" on an empty spare (NEVLib/Repair): a new one, as vanilla's repair does for the
-- road tires. create() cannot do it: it only answers while a new car spawns.
function SpareTire.refill(vehicle, part)
    local cfg = Registry.get(vehicle)
    if not cfg or not cfg.spareTire or cfg.spareTire.part ~= part:getId() then return end
    if not declaredPart(vehicle, cfg) or not damageSources(vehicle, cfg) then return end
    provision(vehicle, part)
end

function SpareTire.installed(vehicle, part)
    part:getModData()[PRESSURE] = part:getInventoryItem():getItemCapacity()
    if not isClient() then SpareTire.checkDamage(vehicle) end
end

function SpareTire.uninstalled(_, part, item)
    -- Vanilla uninstall copies the part's content amount (zero without a container) into the item.
    local data = part:getModData()
    item:setItemCapacity(data[PRESSURE] or 0)
    data[PRESSURE] = nil
end

Events.OnSpawnVehicleStart.Add(Util.guardKeep("SpareTire.spawnStart", function(vehicle)
    local cfg = Registry.get(vehicle)
    -- New vehicles generate their spare during createParts with the other tires.
    spawning[vehicle] = cfg and cfg.spareTire and not isClient() and not vehicle:isCreated() or nil
end))

-- A typo in the declared id can leave no create callback to report it.
Events.OnSpawnVehicleEnd.Add(Util.guardKeep("SpareTire.validatePart", function(vehicle)
    spawning[vehicle] = nil
    tracked[vehicle] = nil
    local cfg = Registry.get(vehicle)
    if not cfg or not cfg.spareTire then return end
    local part = declaredPart(vehicle, cfg)
    local sources = part and damageSources(vehicle, cfg)
    if sources and not isClient() then
        local data = vehicle:getModData()
        local fitted = part:getInventoryItem()
        -- Saved parts can skip createParts callbacks. Give cars saved before the spare tire existed their spare
        -- here and remember issuance even after the player removes it.
        if not data[PROVISIONED] then
            if not fitted then
                fitted = provision(vehicle, part)
                if fitted and isServer() then
                    vehicle:transmitPartItem(part)
                    vehicle:transmitPartCondition(part)
                    vehicle:transmitPartModData(part)
                end
            end
            if fitted then data[PROVISIONED] = true end
        end
        track(vehicle, { part = part, fitted = fitted, sources = sources })
    end
end))


return SpareTire
