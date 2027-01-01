# NEV electric vehicle mods: player guide

中文：[GUIDE.md](GUIDE.md)

The Steam Workshop pages only carry a short introduction; how everything works, compatibility, saves and uninstalling, and permissions are all on this page. The guide is released with the mods: it describes the newest release in this repository.

## Installing
- The core library and every vehicle pack are in one collection — click "Subscribe to all" to get them together: [NEV 新能源车合集 NEV Electric Vehicles](https://steamcommunity.com/sharedfiles/filedetails/?id=3825816101)
- NEV Lib is the core library shared by every NEV vehicle; it adds no vehicles by itself — use it with a vehicle pack: [Li Auto L6](https://steamcommunity.com/sharedfiles/filedetails/?id=3818327486), [Tesla Cybertruck](https://steamcommunity.com/sharedfiles/filedetails/?id=3823960349), [Li Auto L8](https://steamcommunity.com/sharedfiles/filedetails/?id=3866051316).
- [Li Auto L6 HOME Build](https://steamcommunity.com/sharedfiles/filedetails/?id=3867628410) is an add-on: subscribe to and enable it together with the regular Li Auto L6 and NEV Lib, and place it below them.
- The vehicle packs require [NEV Lib](https://steamcommunity.com/sharedfiles/filedetails/?id=3818326067) — subscribe and enable both, with NEV Lib above the vehicle packs in the mod list.

## What the core library NEV Lib does
Everything the NEV cars share lives in the core library.
- Powers up when you get in, off when the last person leaves; carry the key, or "Hack the Car Computer".
- Near-silent on electric power; a range-extended car only sounds like a generator when its range extender runs. A simulated engine sound plays inside the car only: pick from nine sounds (V6, V8, V10, ion, hover and more) on the dashboard. Zombies cannot hear it, and you can turn it off.
- Energy modes for range-extended cars: **EV** for stealth, **Hybrid** quiet in town and charging on the road, **Fuel priority** keeps the battery up while driving or camping.
- No gear shifts; lifting off and braking recover charge, and how hard the car slows when you lift off has four levels (off, light, medium, strong); on a flat battery the range extender keeps you going, just slower.
- **Car fridge**: cool, freeze or heat; it keeps working for a while after you leave — that ice cream you found finally stays frozen.
- **Camping mode**: heater / A/C stay on while parked; sleep well in the car.
- **Lights stay on**: a vehicle setting keeps the headlights on after you get out, to light up your camp; they switch off when the battery runs low.
- **Cabin air filter**: close up and the corpse stench stays out.
- **Zombie watch**: while you sit in the car, the mini-map marks nearby zombies (the mini-map is off in vanilla sandbox — turn it on first); asleep in the car, zombies close by wake you up.
- **Infotainment screen**: TV and VHS.
- **DC fast charge**: gas stations have DC fast chargers. For more, set the sandbox option "Fast chargers" to "More" (painted parking at malls, supermarkets, schools, hospitals and other public places too) or "Many" (every painted car park). Park beside one and right-click the charger or the car to "Start fast charging". A charger needs power. The pumps only refuel; they do not charge.
- **Home charger**: find or build one, move it home, sleep one night and it is full; after the power goes out, run it off a generator, which burns fuel by the energy the car takes in (grid power costs no fuel). Place it with its back to a wall and it hangs on the wall — out of the way, and zombies cannot break it. Park with the car's charge port close to the charger and it charges.
- **Portable power station**: like a vanilla gas can — fill it, carry it, pour it in; or right-click the car to charge from it.
- **One car at a time**: a fast charger, a home charger or a power station charges one car at a time; when it is in use you see "Another car is plugged in here, unplug it first" or "This power station is already charging another car".
- **Vehicle-to-load**: a parked car becomes a mobile power source for nearby buildings and appliances, like a silent generator; unlock it first with a vanilla generator.
- **Parked recharge**: a parked range-extended car low on charge and with fuel starts its range extender by itself (audible).
- **Armour and add-ons**: window grilles, windshield armour and front / rear bull bars take crashes and zombie attacks on the windows, front and rear and slowly wear down; with a grille on, zombies cannot grab that seat - roll the window down to shoot out (the grille then stands aside and does not protect); a roof rack adds a big container. One set per vehicle class (e.g. SUV), swappable between those cars.
- **Modification manual**: read the "NEV SUV Modification Manual" to weld the armour and the roof rack (found at mechanics, car supply and book stores); armour comes in normal and Fine grades — Fine stops more and can only be made by hand; a repair recipe needs no book.
- **Traction batteries by grade**: BEV / EREV / PHEV, each low / mid / high, swappable between cars of the same kind; a higher grade goes further and charges longer.
- **Spawning**: by price class - cheaper cars are more common on streets and parking lots, expensive ones mostly in rich areas; NEVs make up 40-50 % of the cars in middle-class and rich areas. Other vehicle mods do not crowd them out.
- **Smart driving**: no driving-assist module of our own yet — use **Minidoracat AutoDrive** for now: the autopilot installs, plans routes and drives, drawing from the traction battery; tested in single player with its latest version at release.
- **Dedicated dashboard**: charge, fuel, range, energy mode and status at a glance, styled after the real car's screens.
- **Sandbox options**: the "New Energy Vehicles" page sets spawn rate, energy use, charge times, fast chargers, range-extender noise, dashboard size and more.

## The vehicles

### Li Auto L6 (2026)
A range-extended electric SUV. Introduction video on Bilibili (in Chinese): https://www.bilibili.com/video/BV15WSszqEEP/
- Modelled from scratch after the real car: every door, window, the hood and the tailgate open.
- All official paint colours; it rusts and shows crash damage.
- Range-extended: quiet on electric power, the range extender charges when needed and keeps you going on a flat battery.
- **Its own centre screen and HUD**: speed, gear, battery, fuel and range at a glance from the driver's seat.
- Car fridge between the front seats, three rear seats, a roomy trunk.
- **Spare tire**: stored under the trunk floor without using trunk capacity; taking it out or putting it back needs only a lug wrench, no jack.
- Traction battery and range extender can be swapped in the mechanics screen; range extender and body parts can be repaired.
- **Add-ons**: window grilles, windshield armour front and rear, front / rear bull bars, a roof rack and tire guards; spawned cars sometimes come with a roof rack or a bull bar.
- **Spawns**: streets, parking lots, traffic jams and middle-class and wealthy areas, most often middle-class ones; not in poor areas, trailer parks or sports car lots.

### Li Auto L8 (2026)
A large five-seat range-extended electric SUV.
- Modelled from scratch after the real car: every door, window, the hood and the tailgate open.
- Ten official paint colours, four of them two-tone; it rusts and shows crash damage.
- Range-extended: quiet on electric power and goes further on it than the L6; the range extender charges when needed.
- Car fridge between the front seats, three rear seats, a roomy trunk with a spare tire under the floor.
- **Smooth ride**: driving over corpses, dead animals and downed zombies no longer jolts or flips the car. Standing zombies, live animals, trees and walls still hit as usual.
  - Known issue: in single-player, running over a downed but still living zombie at high speed may tilt the car or suddenly cut its speed. Corpses are not affected.
- **Zero-gravity seats**: switch one on while parked and powered; stiffness and stress fade faster, and fatigue and boredom stop rising. It does not replace sleep.
- **Easy tire change**: no jack needed while the car is parked and empty with at least 3% battery. You still need a lug wrench.
- **In-car socket**: charges batteries and ordinary car batteries you have removed; each charge slightly lowers a small battery's maximum.
- **Welcome lights**: walk up with the key and the lights come on and the doors unlock. Can be turned off.
- **Rear entertainment screen**: all three rear seats can watch TV, change channels and play VHS tapes, separately from the front screen. The car must be powered on.
- Traction battery and range extender can be swapped in the mechanics screen; range extender and body parts can be repaired.
- **Add-ons**: window grilles, windshield armour front and rear, front / rear bull bars, a roof rack and tire guards, shared with the L6.
- **Charge port at the rear left, fuel filler at the rear right** - the other way round from the L6.
- **Spawns**: in ordinary parking spots and highway traffic jams, with better odds in middle-class and wealthy areas; rarer than the L6 overall. Junkyards only have burnt wrecks.

### Li Auto L6 HOME Build
A Li Auto L6 rebuilt by hand for the apocalypse by an electrical engineer from Kentucky. A separate add-on: it needs the regular Li Auto L6 and NEV Lib, loaded above it.
- **The only one on the map**: it never spawns at random, and in multiplayer the whole server shares it. Vanilla map only; in an old save it appears when you come near, unless a player building or a safehouse is found there at that moment. It is placed once per save.
- **Electrified front bull bar**: while the car is powered, zombies and animals touching the bar are shocked, even when parked; players are not. It uses charge, slowly wears the bar and stops at 10% battery. Switch it off on the centre screen. The bar is not electrified on any other car.
- **Its own 100 kWh battery**: about 1920 km on a full charge, fits only this car; ordinary range-extender batteries fit too.
- Trunk 150, roof rack 100. The rack cannot be removed; repair it on the car.
- Fully equipped: all armour, bull bars and tire guards, full battery and tank, every part at 100%.
- Speed, handling and consumption are the same as the regular L6.

### Tesla Cybertruck
A battery-electric pickup. Introduction video on Bilibili (in Chinese): https://www.bilibili.com/video/BV1PEnB6TEXz/
- Modelled from scratch after the real car: all four doors, the windows, the hood and the tailgate open; the bed's tonneau cover rolls away and back with the tailgate.
- Bare stainless steel, plus a few wraps you will now and then come across; it rusts and shows crash damage.
- Dual-motor electric: near-silent, so zombies hardly hear it; lifting off and braking recover charge.
- All-wheel drive with front and rear locking differentials: off-road it matches vanilla's proper four-wheel drives.
- **Its own centre screen**: speed, gear, battery and range from the driver's seat; when parked it shows which doors and lids are open.
- Two front seats, three rear seats; the bed has a tonneau cover — open the tailgate to reach it.
- Camping mode and cabin air filter (the real car has a "Bioweapon Defense Mode" — close up and the corpse stench stays out).
- The traction battery can be swapped in the mechanics screen; electric batteries come in low / mid / high grades.
- Takes the apocalypse armour of the core library's pickup class: door armour plates, windshield armour front and rear, front / rear bull bars, a roof rack and tire guards (with the guards on, tires do not blow out from low condition); they look like gunmetal steel plates with rivets, and the recipes are in the "NEV Pickup Modification Manual".
- Front trunk: stand at the front of the car and open the front trunk lid to reach it.
- **Spawns**: mostly in wealthy areas, now and then in middle-class areas, streets, parking lots and traffic jams; not in poor areas, trailer parks or sports car lots.
- **How is it different from other Cybertruck mods**: more than "a battery instead of a fuel tank" — gas-station fast charging, home chargers, the power station, camping, air filter, infotainment screen, the dashboard and smart-driving compatibility all come from the core library, shared by every NEV car to come.

## Compatibility
- Build 42 (42.22) single player: ✅ fully tested.
- Build 42 (42.22) multiplayer: written server-authoritative and smoke-tested on a dedicated server (power on, driving, fridge, camping, energy modes, slow charging, power station, reconnect); **not fully tested yet** — please report problems in the comments.
- The Li Auto L8 was tested on 42.23: single player ✅, multiplayer on a dedicated server.
- Li Auto L8 with the 3D view mod Viewpoint: supported, but there may be problems. If the view looks wrong, we recommend turning the 3D mod off.
  - Known issue: with the 3D view mod Viewpoint, the door and window on your side may not show when you look that way from your seat, and doors, hood or tailgate may vanish when seen from close up outside. They are still there; this is a Viewpoint issue and has been reported to its author.
- The Li Auto L6 HOME Build was tested on 42.23: single player ✅, multiplayer on a dedicated server.
- Build 41: ❌ not supported.
- Multiplayer servers cap vehicle speed by default (server option SpeedLimit), so the cars cannot reach their top speed; server owners can raise it.
- Mods replacing the whole vanilla dashboard (e.g. Realistic Dashboard & Gauges, Retro Dashboard Digitals, Banger's Retro Car Dashboard): ✅ work together. In the driver's seat of an NEV you see our dashboard; in other vehicles or other seats you see theirs; load order does not matter. If you installed the player patch "NEV-Realistic Dashboard Fix", it is no longer needed — please disable it.

## Saves and uninstalling
- **Saves**: start a new game after adding these mods (added mid-save, the cars only appear in areas not generated yet - except the Li Auto L6 HOME Build, which also appears in an old save when you come near its spot; chargers / power stations only in containers opened for the first time); once enabled, do not turn the mods off in that save; if you stop using them, turn them off and start a new game.
- **Uninstalling**: saves still load, but the mods' items disappear, NEV cars turn into random vanilla vehicles (sometimes a wreck) and placed chargers become invisible objects that still block the tile. **Pick up your chargers and empty the cars first**; re-enabling does not bring them back.
- **Uninstalling while a car powers the area (vehicle-to-load)**: that tile becomes an invisible vanilla generator that keeps running for about 1-2 in-game hours before it stops by itself; like any vanilla generator it attracts zombies, and indoors the whole building is toxic. With the sandbox "Generator Fuel Consumption" at 0 it never stops (as in vanilla) and starts backfiring after about 50 in-game days, then may catch fire. After it stops, an invisible empty generator stays on the tile (right-clicking may give you a vanilla generator back). **Stop vehicle-to-load before uninstalling.**

## For authors who want to build a vehicle pack
- The library's interface is still v1 and **not stable yet** — a later major version will change it incompatibly, so please get in touch in the comments first.

## Permissions
- The code is open source under the Mozilla Public License (MPL); the author keeps the rights to the art (models, textures, icons, interface images and other media). Full terms: LICENSE.txt, LICENSE-ART.txt and NOTICE.txt in the mod folder (plus LICENSE-HOME-BUILD.txt for the Li Auto L6 HOME Build).
- Source code: https://github.com/PTAbabybearR/pz-nev-mods — the official versions are only the items in the collection above; each version's code is the repository tag of the same version, to compare modified copies against.
- Add it to collections and server lists — please spread it!
- Videos, screenshots, streams and guides: go ahead, also for money.
- The code (Lua, game scripts, translations, mod.info) may be changed and redistributed under the MPL; changed code files stay under the MPL.
- Skin add-ons are welcome: paint your own skin on these mods' textures / UV layout and publish it as a separate mod that requires the mod it is for, contains only the textures you painted or changed, and says which mod it is based on — no need to ask.
- Not without the author's written permission: re-uploading the models, textures, icons or a whole mod (also not the whole set of textures / models with only the colours changed), putting the art in another mod or a modpack, or using it in other games or works. Ask in the comments.

## Reporting problems
- Comment on the Workshop pages, or report bugs in this repository's [Issues](https://github.com/PTAbabybearR/pz-nev-mods/issues) (what to include: see the [README](README.md)).

---

Not affiliated with any vehicle manufacturer; vehicle names only identify the real vehicles the mods are modelled after.
