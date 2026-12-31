-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib：模拟声浪的音色表和混音规则。只有数据和算式，不碰游戏对象；播放在 client/NEVLib/EngineSound.lua。
-- 放在 shared：服务器收到玩家的选择时要核对有没有这一种。
--
-- 一种音色是几条循环声叠起来的。同一个发声器里的循环同升同降（游戏的变调管整个发声器），所以按发声器分组：
--   emitters[i] = { pitch = 折线, by = "v" 按车速 }；燃油机写 { ref = 录在多少转 }，音高＝转速 / ref
--   layers[i]   = { 循环名, 发声器序号, 音量折线, { 松油门, 踩油门, 刹车 } 的倍数, gain, by = "v" }
-- master 是循环声的总音量；上电音默认也按它放，startVol 给了就按 startVol 放。
-- 折线的横轴：燃油机是转速，其余是「感觉到的车速」x（踩油门时可以比真车速大一点），by = "v" 的用真车速。
-- 这里的每个数都是用户听着样本定下来的，改之前要请用户再听。
require "NEVLib/Util"

local EngineSounds = {}
NEVLib.EngineSounds = EngineSounds

EngineSounds.DEFAULT = "v6"
EngineSounds.OFF = "off"

local exp, max, min, abs = math.exp, math.max, math.min, math.abs

-- 折线插值，两头取端点
local function curve(pts, x)
    local a = pts[1]
    if x <= a[1] then return a[2] end
    for i = 2, #pts do
        local c = pts[i]
        if x <= c[1] then return a[2] + (c[2] - a[2]) * (x - a[1]) / (c[1] - a[1]) end
        a = c
    end
    return a[2]
end
EngineSounds.curve = curve

-- 从 a 到 b、先快后慢的音高线
local function rising(a, b, top)
    local pts = {}
    for i = 0, 8 do pts[i + 1] = { (top or 120) * i / 8, a * (b / a) ^ ((i / 8) ^ 0.8) } end
    return pts
end

-- 每种音色都垫一层路噪：第 n 个发声器
local ROAD_PITCH = { pitch = { { 0, 0.8 }, { 120, 1.2 } }, by = "v" }
local function withRoad(emitters, layers, gain)
    emitters[#emitters + 1] = ROAD_PITCH
    layers[#layers + 1] = { "road_low", #emitters, { { 0, 0 }, { 15, 0.12 }, { 60, 0.5 }, { 120, 1 } }, { 1, 1, 1 }, gain, by = "v" }
    layers[#layers + 1] = { "road_wind", #emitters, { { 0, 0 }, { 40, 0.05 }, { 80, 0.3 }, { 120, 0.7 } }, { 1, 1, 1 }, gain * 0.6, by = "v" }
end

local function electric(id, t)
    withRoad(t.emitters, t.layers, t.road)
    t.id, t.start = id, t.start or id .. "_start"
    t.startVol = t.startVol or t.master
    t.fadeAt, t.fadeIn = t.fadeAt or 1.0, 0.9
    return t
end

-- 燃油机：四个转速段，每段松、踩油门各一条循环，按转速交叉过渡
local function fuel(id, t)
    local refs = t.refs
    t.emitters, t.layers = {}, {}
    for i, r in ipairs(refs) do
        t.emitters[i] = { ref = r }
        local corners = {}
        if i > 1 then corners[1] = { refs[i - 1] * 1.08, 0 } end
        corners[#corners + 1] = { i > 1 and r * 0.92 or 0, 1 }
        corners[#corners + 1] = { i < #refs and r * 1.08 or 99999, 1 }
        if i < #refs then corners[#corners + 1] = { refs[i + 1] * 0.92, 0 } end
        -- 两种循环不相关，按 0.7 次方过渡，中间才不会凹下去；转速越高整体越响
        local xs = { t.idle, t.red }
        for k = 1, #corners - 1 do
            local a, b = corners[k][1], corners[k + 1][1]
            for q = 0, 6 do
                local x = a + (b - a) * q / 6
                if x > t.idle and x < t.red then xs[#xs + 1] = x end
            end
        end
        NEVLib.Util.sortKeys(xs)
        local pts = {}
        for _, x in ipairs(xs) do
            if #pts == 0 or x > pts[#pts][1] then
                local loud = 0.42 + 0.58 * ((x - t.idle) / (t.red - t.idle)) ^ 0.8
                pts[#pts + 1] = { x, max(0, curve(corners, x)) ^ 0.7 * loud }
            end
        end
        t.layers[#t.layers + 1] = { id .. "_" .. (i - 1) .. "a", i, pts, { 0.62, 0.25, 0.62 }, 1 }
        t.layers[#t.layers + 1] = { id .. "_" .. (i - 1) .. "b", i, pts, { 0.05, 1, 0.05 }, 1 }
    end
    withRoad(t.emitters, t.layers, 0.25)
    t.id, t.start, t.fadeAt, t.fadeIn = id, id .. "_start", 1.2, 0.7
    t.startVol = t.master
    return t
end

local byId = {
    -- 换挡：top 是各挡到红线时的车速
    v6 = fuel("v6", { idle = 850, red = 6600, refs = { 1050, 2000, 3500, 5600 }, top = { 34, 58, 84, 112, 165 }, master = 1.669 }),
    v8 = fuel("v8", { idle = 720, red = 6000, refs = { 900, 1750, 3100, 5000 }, top = { 38, 64, 92, 122, 175 }, master = 1.69 }),
    v10 = fuel("v10", { idle = 1000, red = 8400, refs = { 1300, 2600, 4500, 7000 }, top = { 36, 60, 86, 114, 165 }, master = 1.638 }),
    ion = electric("ion", { road = 0.3, master = 1.503,
        emitters = { { pitch = rising(0.75, 2.1) }, { pitch = rising(0.45, 2.5) } },
        layers = {
            { "ion_core", 1, { { 0, 0.02 }, { 4, 0.25 }, { 30, 0.65 }, { 120, 0.9 } }, { 0.55, 1, 0.6 }, 1 },
            { "ion_bright", 1, { { 0, 0 }, { 5, 0.12 }, { 50, 0.6 }, { 120, 0.85 } }, { 0.08, 1, 0.2 }, 1 },
            { "ion_whine", 2, { { 0, 0 }, { 8, 0.08 }, { 60, 0.2 }, { 120, 0.26 } }, { 0.35, 1, 0.6 }, 1 },
        } }),
    hover = electric("hover", { road = 0.3, master = 1.582,
        emitters = { { pitch = rising(0.88, 1.45) }, { pitch = rising(0.45, 2) } },
        layers = {
            { "hover_pad", 1, { { 0, 0.025 }, { 4, 0.3 }, { 30, 0.7 }, { 120, 0.9 } }, { 0.75, 1, 0.75 }, 1 },
            { "hover_air", 1, { { 0, 0 }, { 8, 0.12 }, { 60, 0.45 }, { 120, 0.65 } }, { 0.15, 1, 0.25 }, 1 },
            { "hover_pulse", 2, { { 0, 0 }, { 4, 0.35 }, { 50, 0.5 }, { 120, 0.45 } }, { 0.5, 1, 0.6 }, 1 },
        } }),
    motor = electric("motor", { road = 0.5, master = 1.854, fadeAt = 0.2,
        emitters = { { pitch = { { 0, 0.04 }, { 120, 2 } } }, { pitch = { { 0, 1 } } } },
        layers = {
            { "motor_whine", 1, { { 0, 0 }, { 3, 0.15 }, { 30, 0.5 }, { 80, 0.7 }, { 120, 0.6 } }, { 0.22, 1, 0.7 }, 1 },
            { "motor_gear", 1, { { 0, 0 }, { 5, 0.25 }, { 40, 0.5 }, { 120, 0.6 } }, { 0.5, 1, 0.8 }, 1 },
            { "motor_carrier", 2, { { 0, 0.012 }, { 2, 0.06 }, { 15, 0.07 }, { 40, 0 } }, { 0.3, 1, 0.8 }, 1 },
        } }),
    heavy = electric("heavy", { road = 0.35, master = 1.359,
        emitters = { { pitch = rising(0.7, 2) }, { pitch = rising(0.8, 1.35) } },
        layers = {
            { "heavy_core", 1, { { 0, 0.02 }, { 4, 0.35 }, { 30, 0.75 }, { 120, 0.9 } }, { 0.5, 1, 0.6 }, 1 },
            { "heavy_grit", 1, { { 0, 0 }, { 5, 0.2 }, { 40, 0.6 }, { 120, 0.8 } }, { 0.06, 1, 0.15 }, 1 },
            { "heavy_sub", 2, { { 0, 0.02 }, { 5, 0.4 }, { 120, 0.5 } }, { 0.7, 1, 0.7 }, 1 },
        } }),
    -- 涡轮转速比踏板慢半拍：lag 秒；踩着油门时像快了 boost km/h
    jet = electric("jet", { road = 0.2, master = 1.705, fadeAt = 1.7, lag = 0.55, boost = 25,
        emitters = { { pitch = rising(0.4, 1.6, 145) }, { pitch = rising(0.75, 1.35, 145) } },
        layers = {
            { "jet_turbine", 1, { { 0, 0.012 }, { 8, 0.15 }, { 60, 0.4 }, { 145, 0.5 } }, { 0.55, 1, 0.5 }, 1 },
            { "jet_roar", 2, { { 0, 0.01 }, { 8, 0.2 }, { 60, 0.7 }, { 145, 1 } }, { 0.6, 1, 0.6 }, 1 },
            { "jet_burn", 2, { { 0, 0 }, { 20, 0.1 }, { 80, 0.4 }, { 145, 0.6 } }, { 0.05, 1, 0.05 }, 1 },
        } }),
    -- 每 3.5 km/h 上一个音，唱完一段音阶后转成啸叫。借「真电机」的上电音，按它的音量放：按自己的 master 放会过满音量
    metro = electric("metro", { road = 0.5, master = 2.708, fadeAt = 0.2, start = "motor_start", startVol = 1.854,
        emitters = { { by = "v", pitch = (function()
            local pts = {}
            for i, semi in ipairs({ 0, 1, 3, 5, 7, 8, 10, 12 }) do
                pts[#pts + 1] = { (i - 1) * 3.5 + 0.01, 2 ^ (semi / 12) }
                pts[#pts + 1] = { i * 3.5, 2 ^ (semi / 12) }
            end
            for _, p in ipairs({ { 28.01, 1.2 }, { 55, 2.2 }, { 55.01, 1.3 }, { 120, 2.4 } }) do pts[#pts + 1] = p end
            return pts
        end)() }, { pitch = { { 0, 0.04 }, { 120, 2 } } } },
        layers = {
            { "metro_tone", 1, { { 0, 0 }, { 0.6, 0.6 }, { 28, 0.7 }, { 60, 0.4 }, { 120, 0.25 } }, { 0.03, 1, 0.8 }, 1 },
            { "motor_whine", 2, { { 0, 0 }, { 20, 0.1 }, { 60, 0.35 }, { 120, 0.4 } }, { 0.25, 1, 0.6 }, 1 },
        } }),
}
EngineSounds.byId = byId

-- 选单里的顺序，默认的在最前
EngineSounds.ORDER = { "v6", "v8", "v10", "ion", "hover", "motor", "heavy", "jet", "metro" }

-- 车上记着的选择 -> 音色编号，关掉时是 OFF。st 是车的 NEVLib 表，可以没有。认不出的编号（以后删掉的音色）按默认。
function EngineSounds.chosen(st)
    if type(st) ~= "table" then return EngineSounds.DEFAULT end
    if st.engineSoundOff == true then return EngineSounds.OFF end
    return byId[st.engineSound] and st.engineSound or EngineSounds.DEFAULT
end

function EngineSounds.valid(id) return id == EngineSounds.OFF or byId[id] ~= nil end

---------------------------------------------------------------------------
-- 混音：每步喂车速和踏板，算出每个发声器的音高、每条循环的音量
---------------------------------------------------------------------------
local function toward(a, b, dt, tau) return b + (a - b) * exp(-dt / tau) end

-- cold：带上电音，循环声等它响一阵再进来；不然马上淡入。kmh 是现在的车速
function EngineSounds.newMix(theme, cold, kmh)
    local m = { t = theme, v = kmh, dv = 0, load = 0, brake = 0, gear = 1, shift = 0, wait = 0, steady = 0, off = 0,
                power = 0, silent = cold and theme.fadeAt or 0, fadeIn = cold and theme.fadeIn or 0.3,
                x = kmh, pitch = {}, vol = {} }
    if theme.idle then
        -- 开着的时候才开始放：直接落在巡航会用的那一挡
        while m.gear < #theme.top and kmh / theme.top[m.gear] > 0.5 do m.gear = m.gear + 1 end
        m.x = max(theme.idle, kmh / theme.top[m.gear] * theme.red)
    end
    return m
end

-- 换挡和转速。返回这一刻的负载：换挡那一下松开
local function gearbox(m, t, dt, kmh, gas)
    local top, red, idle = t.top, t.red, t.idle
    m.shift, m.wait = max(0, m.shift - dt), max(0, m.wait - dt)
    m.steady = abs(m.dv) < 3 and m.steady + dt or 0
    m.off = gas > 0 and 0 or m.off + dt
    local rpm = kmh / top[m.gear] * red
    local easy = m.steady > 0.7 or m.off > 2.5           -- 匀速或滑行：升到省油的挡
    if m.wait == 0 then
        if m.gear < #top and rpm > (easy and red * 0.5 or red * 0.95) then
            m.gear, m.shift, m.wait = m.gear + 1, 0.16, 0.45
        elseif m.gear > 1 and (rpm < idle * 1.75
                or (gas > 0 and not easy and m.dv > 4 and kmh / top[m.gear - 1] * red < red * 0.72)) then
            m.gear, m.wait = m.gear - 1, 0.3
        end
    end
    -- 起步时油门先把转速带起来
    local want = max(idle + gas * idle * 0.9 * max(0, 1 - kmh / 40), kmh / top[m.gear] * red)
    m.x = toward(m.x, want, dt, 0.07)
    return m.shift > 0 and 0 or gas
end

-- 走一步。dt 秒，kmh 取正，gas 0 或 1。结果在 m.pitch[发声器]、m.vol[循环]
function EngineSounds.step(m, dt, kmh, gas)
    local t = m.t
    m.dv = toward(m.dv, (kmh - m.v) / dt, dt, 0.12)
    m.v = kmh
    if m.silent > 0 then m.silent = m.silent - dt else m.power = min(1, m.power + dt / m.fadeIn) end
    local load = gas
    if t.idle then
        load = gearbox(m, t, dt, kmh, gas)
    else
        m.x = toward(m.x, kmh + (t.boost or 0) * gas * min(1, kmh / 5), dt, t.lag or 0.05)
    end
    m.load = toward(m.load, load, dt, load > m.load and 0.09 or 0.16)
    m.brake = toward(m.brake, gas == 0 and m.dv < -10 and 1 or 0, dt, 0.15)
    for i = 1, #t.emitters do
        local e = t.emitters[i]
        m.pitch[i] = e.ref and m.x / e.ref or curve(e.pitch, e.by and kmh or m.x)
    end
    local all = m.power * t.master
    for i = 1, #t.layers do
        local l = t.layers[i]
        local lift, press, brake = l[4][1], l[4][2], l[4][3]
        m.vol[i] = all * l[5] * curve(l[3], l.by and kmh or m.x)
            * (lift + (press - lift) * m.load + (brake - lift) * m.brake)
    end
end

return EngineSounds
