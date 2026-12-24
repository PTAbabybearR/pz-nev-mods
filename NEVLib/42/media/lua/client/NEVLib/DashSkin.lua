-- Copyright (c) 2026 熊叔
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

-- NEV Lib: the looks of the driver's screen (#438, docs/design/ui/l6-screen-hud-design.md 8). What there is to show and
-- what a click does come from the library (NEVLib/DashInfo, NEVLib/Cockpit); how it looks goes with the car. A model
-- pack registers its look here and names it in its Registry entry (dashSkin); a car without one keeps the library's
-- dashboard (NEVLib/Dashboard).
-- A look is a table of functions on the panel (NEVLib/DashPanel):
--   applyLayout(panel)    size and place: a car was bound, the resolution changed
--   drawFrame(panel)      prerender: the background; follows a changed size
--   drawContents(panel)   render: everything else, and the panel's hit areas (nevHits)
--   click(panel, x, y)    true = consumed
--   contains(panel, x, y) optional, for a look that is no full rectangle: false = beside it, the mouse is the game's
--   close(panel)          optional: the car was unbound, or the panel changes to another look
--   showsRefuel           true: the driver sees refuelling on it (else the bar above the car, NEVLib/ChargeUI)
--   trip                  true: this trip is counted (NEVLib/Cockpit)
--   small                 the same look for the sandbox option "Dashboard size: small", about as large as vanilla's
--                         dashboard. Every look has one: the same functions with other measures (panel.nevSkin has them)
--   icons                 true: uses the panel's vanilla icons (else they are hidden)
require "NEVLib/Config"
require "NEVLib/Registry"
require "NEVLib/Dashboard"

local DashSkin = {}
NEVLib.DashSkin = DashSkin

local skins = {}

function DashSkin.register(name, skin) skins[name] = skin end

function DashSkin.of(vehicle)
    local cfg = NEVLib.Registry.get(vehicle)
    local skin = cfg and cfg.dashSkin and skins[cfg.dashSkin] or NEVLib.Dashboard
    return NEVLib.Config.get("DashSize") == 2 and skin.small or skin
end

return DashSkin
