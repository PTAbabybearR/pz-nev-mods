-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: one OnTick for the client's "every N ms of real time" work. The client fires OnTick about 244
-- times a second; with an OnTick of its own each module would pay a call and a clock read every tick even with
-- nothing to do. So one tick compares the clock with the earliest due time and returns; a due task runs under its own
-- guardKeep name (errors kept apart, Util.profile reads each task by name). Pacing: after a run the task is due again
-- `ms` later, missed runs are not made up.
require "NEVLib/Util"

local Util = NEVLib.Util
local Schedule = {}
NEVLib.Schedule = Schedule

local tasks = {}
local nextDue = 0                                        -- the earliest task.next; 0: look at the next tick
local skip = 0                                           -- ticks left that do not read the clock

-- Run fn every `ms` of real time, the first time on the next tick.
function Schedule.every(name, ms, fn)
    tasks[#tasks + 1] = { name = name, ms = ms, fn = Util.guardKeep(name, fn), next = 0 }
    nextDue, skip = 0, 0
end

-- The task just ran outside the schedule (Nearby.rescan): next run `ms` from now.
function Schedule.restart(name)
    local now = getTimestampMs()
    for _, t in ipairs(tasks) do
        if t.name == name then t.next = now + t.ms end
    end
end

local function run(now)
    if now < nextDue then return end
    local due = nil
    for i = 1, #tasks do                                 -- not ipairs: an iterator call per task
        local t = tasks[i]
        if now >= t.next then
            t.next = now + t.ms
            t.fn()
        end
        if not due or t.next < due then due = t.next end
    end
    nextDue = due or now + 1000
end

function Schedule.tick()
    run(getTimestampMs())
end

-- Skipping clock reads. With nothing due, reading the clock is most of an idle tick's cost, and a fast client reads
-- it about 244 times a second. Once the ticks are known to come steadily and fast (the mean over a window of at least
-- RATE_WINDOW_MS is at most FAST_TICK_MS), a tick after a read skips the reads of the ticks it expects before the next
-- due time, one tick short of it and never more than SKIP_SPAN_MS worth. A read that finds the ticks have slowed to
-- more than twice the mean stops the skipping until a new window measures them again: a slowdown makes a task late
-- by what one skip overshoots, once. A slower client (a frame cap, a busy machine) reads the clock every tick as before.
Schedule.FAST_TICK_MS = 8
Schedule.RATE_WINDOW_MS = 1000
Schedule.SKIP_SPAN_MS = 20
local perTick = nil                                      -- mean ms a tick over the last window; nil: not skipping
local winStart, winTicks = nil, 0
local lastRead, sinceRead = nil, 0

local function onTick()
    sinceRead = sinceRead + 1
    if skip > 0 then
        skip = skip - 1
        return
    end
    local now = getTimestampMs()
    if lastRead and winStart then
        if perTick and now - lastRead > 2 * perTick * sinceRead then
            perTick, winStart, winTicks = nil, now, 0     -- slowed down
        else
            winTicks = winTicks + sinceRead
            local span = now - winStart
            if span >= Schedule.RATE_WINDOW_MS then
                local mean = span / winTicks
                if mean <= Schedule.FAST_TICK_MS then perTick = mean else perTick = nil end
                winStart, winTicks = now, 0
            end
        end
    else
        winStart, winTicks = now, 0
    end
    lastRead, sinceRead = now, 0
    run(now)
    if perTick and perTick > 0 then
        local ahead = math.floor((nextDue - now) / perTick) - 1
        local most = math.floor(Schedule.SKIP_SPAN_MS / perTick)
        if ahead > most then ahead = most end
        if ahead > 0 then skip = ahead end
    end
end
Schedule.onTick = onTick

-- tests: every task due on the next tick, the tick rate not known yet
function Schedule.reset()
    for _, t in ipairs(tasks) do t.next = 0 end
    nextDue, skip = 0, 0
    perTick, winStart, winTicks, lastRead, sinceRead = nil, nil, 0, nil, 0
end

Events.OnTick.Add(Util.guardKeep("clientSchedule", onTick))

return Schedule
