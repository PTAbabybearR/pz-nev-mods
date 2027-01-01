-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- 护杠放电的画面和声音：电弧、闪光、电流声、僵尸第一下踉跄。只在本机，不存档，不碰血量。
require "NEVLib/Util"
require "NEV_LiL6_Extra/Bullbar"

local Util, Bullbar = NEVLib.Util, NEV_LiL6_Extra.Bullbar
NEV_LiL6_Extra = NEV_LiL6_Extra or {}
local ShockLook = {}
NEV_LiL6_Extra.ShockLook = ShockLook

ShockLook.MAX_ARCS = 6           -- 同时画的电弧，尸群里再多也看不清
ShockLook.ARC_MS = 220
ShockLook.BURST_MS = 250         -- 闪光和声音最短隔这么久，挨在一起的合成一次
ShockLook.SOUND = "RadioZap"
ShockLook.FLASH = { r = 0.35, g = 0.55, b = 1, radius = 5, life = 4 }   -- life 约 1/30 秒一格，到时游戏自己收掉
ShockLook.SEGMENTS, ShockLook.JITTER = 6, 0.13
ShockLook.BAR_H, ShockLook.BODY_H = 0.22, 0.38      -- 电弧两头离地多高，单位是层

local arcs = {}          -- { vehicle, x, y, z, untilMs }
local burstAt = {}       -- 车 -> 上次闪光的时刻
local drawing = false
ShockLook.arcs = function() return arcs end
local p0, p1

local function line(x0, y0, z0, x1, y1, z1)
    renderIsoLine(x0, y0, z0, x1, y1, z1, 4, 0.35, 0.55, 1, 0.45)
    renderIsoLine(x0, y0, z0, x1, y1, z1, 1, 0.9, 0.96, 1, 1)
end

-- 从护杠上离目标最近的一点折着连到目标身上，每帧折得都不一样
function ShockLook.drawArc(a)
    p0, p1 = p0 or Vector3f.new(), p1 or Vector3f.new()
    local zone = Bullbar.ZONE
    local lx = Util.clamp(a.vehicle:getLocalPos(a.x, a.y, 0, p0):x(), -zone.half, zone.half)
    local s = a.vehicle:getWorldPos(lx, 0, zone.front, p1)
    local x0, y0, z0 = s:x(), s:y(), a.z + ShockLook.BAR_H
    local dx, dy, dz = a.x - x0, a.y - y0, a.z + ShockLook.BODY_H - z0
    local n, j = ShockLook.SEGMENTS, ShockLook.JITTER
    local px, py, pz = x0, y0, z0
    for i = 1, n do
        local t, k = i / n, i < n and j or 0
        local x = x0 + dx * t + ZombRandFloat(-k, k)
        local y = y0 + dy * t + ZombRandFloat(-k, k)
        local z = z0 + dz * t + ZombRandFloat(-k, k) / 2
        line(px, py, pz, x, y, z)
        px, py, pz = x, y, z
    end
end

function ShockLook.draw()
    local now, keep = getTimestampMs(), {}
    for _, a in ipairs(arcs) do
        if now < a.untilMs and not a.vehicle:isRemovedFromWorld() then keep[#keep + 1] = a end
    end
    arcs = keep
    if #arcs == 0 then return ShockLook.setDrawing(false) end
    for _, a in ipairs(arcs) do ShockLook.drawArc(a) end
end

-- 画线出错只记日志：电弧到时间照样清掉，随后停画
local drawHandler = Util.guardKeep("extraShockDraw", ShockLook.draw)
function ShockLook.setDrawing(on)
    if on == drawing then return end
    drawing = on
    if on then Events.OnPostRender.Add(drawHandler) else Events.OnPostRender.Remove(drawHandler) end
end

local function burst(vehicle, hit, now)
    if burstAt[vehicle] and now - burstAt[vehicle] < ShockLook.BURST_MS then return end
    burstAt = { [vehicle] = now }
    local f = ShockLook.FLASH
    getCell():addLamppost(IsoLightSource.new(math.floor(hit.x), math.floor(hit.y), math.floor(hit.z), f.r, f.g, f.b, f.radius, f.life))
    local emitter, sq = vehicle:getEmitter(), vehicle:getSquare()
    if emitter and sq then emitter:playSoundImpl(ShockLook.SOUND, sq) end
end

-- 踉跄由管这只僵尸的那一端来做，游戏会告诉别人。倒在地上的不做
local function stagger(hit)
    local sq = getCell():getGridSquare(math.floor(hit.x), math.floor(hit.y), math.floor(hit.z))
    if not sq then return end
    for dx = -1, 1 do
        for dy = -1, 1 do
            local near = getCell():getGridSquare(sq:getX() + dx, sq:getY() + dy, sq:getZ())
            local list = near and near:getMovingObjects()
            for i = 0, list and list:size() - 1 or -1 do
                local o = list:get(i)
                -- 单机的编号都一样，再对一下位置
                if instanceof(o, "IsoZombie") and o:getOnlineID() == hit.id
                    and (isClient() or (o:getX() == hit.x and o:getY() == hit.y)) then
                    if not o:isDead() and not o:isRemoteZombie() and not o:isCrawling() and not o:isOnFloor() then
                        o:setStaggerBack(true)
                    end
                    return
                end
            end
        end
    end
end

function ShockLook.show(args)
    local vehicle = getVehicleById(args.vehicle)
    if not vehicle or #args.hits == 0 then return end
    local now = getTimestampMs()
    for _, hit in ipairs(args.hits) do
        if #arcs < ShockLook.MAX_ARCS then
            arcs[#arcs + 1] = { vehicle = vehicle, x = hit.x, y = hit.y, z = hit.z, untilMs = now + ShockLook.ARC_MS }
        end
        if hit.id and hit.first and not hit.dead then stagger(hit) end
    end
    ShockLook.setDrawing(true)
    burst(vehicle, args.hits[1], now)
end

Events.OnServerCommand.Add(Util.guard("extraShockCommand", function(module, command, args)
    if module == Bullbar.MODULE and command == "shock" then ShockLook.show(args) end
end))

return ShockLook
