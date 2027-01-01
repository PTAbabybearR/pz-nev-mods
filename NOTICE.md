# Notices / 声明

The text below is `NOTICE.txt` as shipped in every mod's Workshop package of this release, word for word. NEV - Li Auto L6 HOME Build also ships `LICENSE-HOME-BUILD.txt` in its mod folder; it lists the game content that mod reuses in addition. Code comments that name game files and line numbers (for example `Food.java:418`) only point to where a behaviour of the game is described; no game code is included except what this notice and that file list.

下面是这一版每个 mod 的工坊包里随附的 `NOTICE.txt`，原文照录。理想 L6 末日改装版的 mod 文件夹里另有一份 `LICENSE-HOME-BUILD.txt`，列出它额外复用的原版内容。代码注释里出现的游戏文件名和行号（例如 `Food.java:418`）只是说明游戏行为出自哪里；除本声明和那份文件列出的部分外，不包含游戏本身的代码。

**Modified versions / 修改版**: we ask (the MPL-2.0 does not require it) that a modified version says it is based on this work and marks what it changed. The official version is what the official Workshop items and the tags of this repository carry; `SHA256SUMS.txt` lists the SHA-256 of every file of this release.

我们请求（MPL-2.0 不强制）：修改版请注明基于本作，并标出改动之处。官方版本以创意工坊的官方条目和本仓库的 tag 为准；`SHA256SUMS.txt` 列出了这一版每个文件的 SHA-256，可以用来比对。

```text
pz-nev mods - Notices
NEV Lib, NEV - Li Auto L6, NEV - Tesla Cybertruck and NEV - Li Auto L8
(Project Zomboid mods)

LICENCES
  Code (Lua files, game scripts, translations, mod.info):
    Mozilla Public License 2.0, see LICENSE.txt.
  Art (models, textures, icons, interface images and other media):
    the author keeps the rights, see LICENSE-ART.txt.
  The parts listed under "Project Zomboid" below are covered by neither.

PROJECT ZOMBOID
Project Zomboid is (c) The Indie Stone. These mods are made for the game and
reuse some of the game's own content. Those parts remain The Indie Stone's;
they are not licensed under the Mozilla Public License or LICENSE-ART.txt:
  - The vehicle scripts (NEV_LiL6: nev_lil6.txt; NEV_Cybertruck:
    nev_cybertruck.txt; NEV_LiL8: nev_lil8.txt) and the shared part
    templates they use (NEVLib: nev_parts.txt) follow the structure of the
    game's own vehicle scripts and reuse parts of their templates and values
    (about 85-90 lines per vehicle), among them the install / uninstall rules of
    vehicle_suv_template.txt, the glove box of template_glovebox.txt, the
    gas tank of template_gastank.txt and, for the Li Auto L6, collision
    boxes derived from template_suv_collision.txt. This is how vehicle mods
    are made for the game.
  - The repair recipes "Fix LiL6 Trunk Welding" (NEV_LiL6:
    nev_lil6_fixing.txt), "Fix LiL8 Trunk Welding" (NEV_LiL8:
    nev_lil8_fixing.txt) and "Fix NEV Roof Rack Welding" (NEVLib:
    nev_fixing.txt) are the game's "Fix Trunk Welding" (vehiclesfixing.txt)
    for other items.
  - The frunk template (NEVLib: nev_frunk.txt) is modelled on the game's
    trunk part (template_trunk.txt, TruckBed).
  - The infotainment screen item (NEVLib: nev_items.txt, InfotainmentScreen)
    copies the device properties of the game's TvBlack.
  - The fridge factors (NEVLib: Fridge.lua, FRIDGE_FACTOR and ROT_SPEED) are
    the values of the game's Food.getFridgeFactor / Food.getFoodRotSpeed.
  - The range extender repair action (NEVLib: RexRepairAction.lua,
    NEVRepairRangeExtenderAction:complete()) is the body of the game's
    ISRepairEngine:complete() (ISRepairEngine.lua) for our part.
  - The vehicle shaders (NEVLib: vehicle_nev_multiuv, vehicle_nev_screen) are
    built on the game's vehicle_multiuv_noreflect: the uniforms, the zone,
    rust, damage, blood, lamp and tint steps and the vertex transforms.
No other game asset (model, texture, sound, decompiled code) is included.
Where the mods show game images or models (for example vanilla icons), they
load them from the game.

TRADEMARKS
Vehicle names are used only to identify the real-world vehicles the mods are
modelled after. All trademarks belong to their respective owners. These mods
are not affiliated with or endorsed by any vehicle manufacturer.

------------------------------------------------------------------------
中文说明（以上英文为准）

声明：NEV Lib、理想L6、Tesla Cybertruck、理想L8（《僵尸毁灭工程》mod）

许可
  代码（Lua 文件、游戏脚本、翻译、mod.info）：Mozilla Public License 2.0，
    见 LICENSE.txt。
  美术（模型、贴图、图标、界面图片及其他媒体）：作者保留权利，
    见 LICENSE-ART.txt。
  下面「僵尸毁灭工程」一节列出的部分，不受这两份许可约束。

僵尸毁灭工程
《僵尸毁灭工程》（Project Zomboid）版权属于 The Indie Stone。本系列 mod 是为
这款游戏做的，复用了游戏本身的一部分内容。这些部分仍归 The Indie Stone 所有，
不按 Mozilla Public License 或 LICENSE-ART.txt 授权：
  - 车辆脚本（NEV_LiL6 的 nev_lil6.txt、NEV_Cybertruck 的 nev_cybertruck.txt、
    NEV_LiL8 的 nev_lil8.txt）和它们用的共用零件模板（NEVLib 的 nev_parts.txt）
    沿用游戏原版车辆脚本的结构，并复用了其中部分模板和数值（每台车约 85–90 行），
    包括 vehicle_suv_template.txt 的拆装规则、template_glovebox.txt 的手套箱、
    template_gastank.txt 的油箱，
    以及理想L6 由 template_suv_collision.txt 换算出的碰撞箱。这是给本游戏做车辆
    mod 的通常做法。
  - 维修配方「Fix LiL6 Trunk Welding」（NEV_LiL6 的 nev_lil6_fixing.txt）、
    「Fix LiL8 Trunk Welding」（NEV_LiL8 的 nev_lil8_fixing.txt）和
    「Fix NEV Roof Rack Welding」（NEVLib 的 nev_fixing.txt）是游戏原版的
    「Fix Trunk Welding」（vehiclesfixing.txt）换成了别的物品。
  - 前备箱模板（NEVLib 的 nev_frunk.txt）照游戏原版的后备箱部件
    （template_trunk.txt 的 TruckBed）写成。
  - 中控屏物品（NEVLib 的 nev_items.txt 里的 InfotainmentScreen）照抄了游戏原版
    TvBlack 的设备属性。
  - 冰箱系数（NEVLib 的 Fridge.lua 里的 FRIDGE_FACTOR、ROT_SPEED）是游戏原版
    Food.getFridgeFactor / Food.getFoodRotSpeed 里的数值。
  - 增程器修理动作（NEVLib 的 RexRepairAction.lua 里的
    NEVRepairRangeExtenderAction:complete()）是游戏原版 ISRepairEngine:complete()
    （ISRepairEngine.lua）的正文，换成了我们的部件。
除此之外不包含游戏的任何其他资源（模型、贴图、声音、反编译代码）。mod 里显示的
游戏图片或模型（例如原版图标）是从游戏本身加载的。

商标
车型名称仅用于说明 mod 参照的真实车型，商标归各自所有者；本系列 mod 与任何汽车
厂商无关，也未获得其认可。
```
