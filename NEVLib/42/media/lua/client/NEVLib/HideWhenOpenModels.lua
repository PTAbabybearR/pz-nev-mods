-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: apply hideWhenOpen (shared/NEVLib/HideWhenOpen.lua) on the client. The NEVs around the local
-- player that declare it come from the shared scan (NEVLib.Nearby, every 500 ms). A model is re-applied only when an
-- input of HideWhenOpen.visible changed (as
-- NEVLib/ArmorModels): every FAST_MS (Schedule) the declared doors' isOpen(), every scan the item objects of the door
-- parts and model parts; a car entering the scan list is applied once in full. The fast check walks only the
-- cars with a door to look at (a showOpen entry has none), and a model part with no item slot is not looked at (its
-- item never matters to HideWhenOpen.visible, and neither vanilla nor NEVLib ever gives it one).
-- 只有写了 poweredAnim 的车每次扫描还要多做一件事：再摆一次模型、按通没通电摆姿势或播动画（animate）。
require "NEVLib/Util"
require "NEVLib/Registry"
require "NEVLib/HideWhenOpen"
require "NEVLib/Battery"
require "NEVLib/Nearby"
require "NEVLib/Schedule"

local Util, Registry, HideWhenOpen, Nearby, Schedule =
    NEVLib.Util, NEVLib.Registry, NEVLib.HideWhenOpen, NEVLib.Nearby, NEVLib.Schedule

local FAST_MS = 80                                       -- about 5 frames at 60 fps
local watched = setmetatable({}, { __mode = "k" })       -- vehicle -> what is looked at (watch(v, decl))
local fast = setmetatable({}, { __mode = "k" })          -- the cars of `watched` with doors to look at

local function watch(v, decl)
    local w = { decl = decl, parts = {}, items = {}, doors = {}, open = {}, pose = {} }
    local function part(p)
        if p then
            w.parts[#w.parts + 1] = p
            w.items[#w.parts] = p:getInventoryItem()
        end
    end
    for _, e in ipairs(decl) do
        if e.poweredAnim then w.anim = true end
        local dp = v:getPartById(e.door)
        part(dp)
        local mp = e.part and e.part ~= e.door and v:getPartById(e.part)
        local types = mp and mp:getItemType()                 -- as HideWhenOpen.visible: only an item slot counts
        if types and not types:isEmpty() then part(mp) end
        local d = not e.showOpen and dp and dp:getDoor()
        if d then
            w.doors[#w.doors + 1] = d
            w.open[#w.doors] = d:isOpen()
        end
    end
    return w
end

local function itemsChanged(w)
    local changed = false
    for i, p in ipairs(w.parts) do
        local item = p:getInventoryItem()
        if item ~= w.items[i] then
            w.items[i] = item
            changed = true
        end
    end
    return changed
end

local ANIM_SPARE_MS = 500                                -- 帧率低时动画会晚一点播完，多等这么久再摆静止姿势

local later = setmetatable({}, { __mode = "k" })         -- 第一次看到时还说不准通没通电的车，下次快速检查再摆

-- 随上电播的动画（poweredAnim）。显示着的模型每次都再摆一次（HideWhenOpen.keepModel，已经在就什么都不做）：服务器的
-- 清单不知道它，联机时一到就把它收掉。第一次看到车时直接摆成现在的状态，不播。
-- 读档时原版给存档前通着电的车重放一次启动，座位检查随后才恢复通电；这期间读到没电不算数，先不摆，
-- 不然重进时会先摆成收起，再从头升一遍。返回 true：有这样没摆的，要尽快再看一次。
-- 播到一半又通断电：等这一段播完再往回播，因为引擎不能从中间接着播，马上倒放会跳一下。
-- 静止时每次都重摆：模型还没读完时引擎不理会，也不告诉我们；厢盖拆下再装、模型被收掉再放出来，姿势也会丢。
local function animate(v, w)
    local now, on = getTimestampMs(), NEVLib.Battery.isPowered(v) == true
    local wait = false
    for i, e in ipairs(w.decl) do
        if e.poweredAnim then
            local part, s = v:getPartById(e.part), w.pose[i]
            if not part or not HideWhenOpen.visible(v, e) then
                w.pose[i] = nil
            else
                HideWhenOpen.keepModel(v, part, e.model)
                if not s and not on and v:isEngineStarted() then
                    wait = true
                elseif not s then
                    w.pose[i] = { on = on }
                    v:playPartAnim(part, on and "Opened" or "Closed")
                elseif not s.till or now >= s.till then
                    s.till = nil
                    if s.on ~= on then
                        s.on, s.till = on, now + e.poweredAnim + ANIM_SPARE_MS
                        v:playPartAnim(part, on and "Open" or "Close")
                    else
                        v:playPartAnim(part, on and "Opened" or "Closed")
                    end
                end
            end
        end
    end
    return wait
end

Nearby.onScan(Util.guardKeep("hideWhenOpenScan", function(found)
    local inList = {}
    for _, v in ipairs(found) do
        local cfg = Nearby.cfg(v)                        -- the scan read it
        local decl = cfg and cfg.hideWhenOpen
        if decl then
            inList[v] = true
            local w = watched[v]
            if not w then
                w = watch(v, decl)
                watched[v] = w
                if #w.doors > 0 then fast[v] = w end
                HideWhenOpen.apply(v, decl)
            elseif itemsChanged(w) then
                HideWhenOpen.apply(v, decl)
            end
            if w.anim then later[v] = animate(v, w) and w or nil end
        end
    end
    for v in pairs(watched) do
        if not inList[v] then watched[v] = nil; fast[v] = nil end
    end
end))

Schedule.every("hideWhenOpen", FAST_MS, function()
    for v, w in pairs(later) do
        if watched[v] ~= w or not animate(v, w) then later[v] = nil end
    end
    for v, w in pairs(fast) do
        local changed = false
        for i, d in ipairs(w.doors) do
            local open = d:isOpen()
            if open ~= w.open[i] then
                w.open[i] = open
                changed = true
            end
        end
        if changed then HideWhenOpen.apply(v, w.decl) end
    end
end)
