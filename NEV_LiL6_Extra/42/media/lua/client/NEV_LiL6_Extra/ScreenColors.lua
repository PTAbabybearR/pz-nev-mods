-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- 这辆车中控屏和抬头显示的颜色（设计第 10 节），键和 NEVLib/CentreScreen 的颜色表一样。底板是灰蓝旧漆，比 L6 的黑底浅，
-- 所以每种颜色都比 L6 的亮；换底板或改颜色后要重新量对比度。
return {
    text = "f6ecd4", dim = "c3c2b4", icon = "e2d8c0", button = "d3cbb6", faint = "929a9d",
    off = "7a8287", mode = "b9b9ac", ok = "4fe58f", warn = "ffc62e", crit = "ff7d6e",
    blue = "86b7dc", blueText = "9cc9ea", ring = "6fa8d8", red = "ff4636", snow = "ff9a2e",
    white = "fff6df", black = "2f363c", track = "1a1f23", edge = "6b4c38", line = "4a535a",
    regen = "7fe6ff", charge = "bff6ff", hacked = "ffa75c",
    pill = "3a2a0c", pillEdge = "c9951e", pillCrit = "3a1512", pillCritEdge = "c0493c",
    modeLine = "f0802e",       -- 选中的能源模式底下那条线：锈橙，L6 的是蓝
}
