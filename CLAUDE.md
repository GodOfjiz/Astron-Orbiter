# Astron Space Lab console — project brief for Claude Code

Put this file in the project folder on the Windows PC. It carries everything decided so far in the planning chat.

## Goal NOW (urgent): a 1-minute visitor experience in Orbiter 2024
- Phase 1 (~20 s): look at Earth (China / Hong Kong in daylight), the ISS nearby, the Moon in the sky. Visitor moves the camera with a stick.
- Phase 2 (~20 s): visitor presses a button and "flies to the Moon".
- Phase 3 (~20 s): visitor presses a button and the ship lands on the Moon automatically.
- Then reset for the next visitor with one button.

A real Earth-to-Moon flight takes ~3 days and a trained pilot, so the experience is scripted: the visitor controls the camera and presses the phase buttons; a Lua script does the flying.

Everything else (LED bars, LCD telemetry, throttle, translation plugin) waits until this demo works.

## Software
- Orbiter 2024 stable: https://cdn.openorbiter.space/orbiter-releases/Orbiter-2024.zip (not the "latest" development build).
- Teensyduino + Arduino IDE 2 (or arduino-cli). Board Teensy 4.1, USB Type "Serial + Keyboard + Mouse + Joystick", keyboard layout US English.
- Orbiter 2024 Lua: scripts go in `Orbiter/Scripts`, a scenario line starts them. Known functions (from orbiter-forum, verify against the install's own docs): `oapi.create_annotation()` + `:set_text()` for on-screen text, `oapi.set_tacc(x)` time acceleration, `proc.wait_sysdt(s)` / `proc.wait_simdt(s)` timing, `proc.bg()` background tasks, `oapi.simulatebufferedkey(OAPI_KEY.G)` to press a key. Key detection from Lua is the open question: `oapi.keydown` inside a key callback was suggested but untested.

## Verify first, in the installed Orbiter (Doc/ folder, keymap.cfg, Scripts/ examples)
1. Exact scenario syntax that runs a Lua script on load.
2. How a Lua script can react to a key press (or another trigger the Teensy can cause).
3. Camera keys: cockpit look-around (Alt+arrows per keymap.cfg), external camera rotate and zoom, F9 / Alt+F9 labels, Z/X field of view.
4. Can a script move the ship (set position/velocity relative to Moon) and switch camera target/mode?

## STATUS (19 Nov, handed over from the Mac to the Windows laptop)
- Phase 1 scenario + script are written. First PC run failed: `set_rotationmatrix: argument 1: invalid type (expec` (Orbiter bug, see below). The script in this folder ALREADY CONTAINS THE FIX (uses `set_globalorientation`) but it has NOT been tested in Orbiter yet.
- NEXT STEPS:
  1. Copy `Orbiter\Scenarios\Astron\` and `Orbiter\Script\Astron\` from this project into the Orbiter install folder (the one with Orbiter.exe), replacing old files.
  2. Run Orbiter.exe → Scenarios → Astron → "Phase1 - Earth ISS Moon". Expect: external view of the DG, sunlit Earth, yellow "PHASE 1" text, blue debug line ≈ lat 24, lng 113, Sun 49, Moon 44.
  3. Key test: `]` ignored; `[` → PHASE 2 text; `]` → PHASE 3 text; `;` → back to PHASE 1. On error: read the end of `Orbiter.log`.
  4. Tune camera (CAM_* at top of the script; Ctrl+arrows/PgUp/PgDn, Ctrl+S quicksave to read values). Read `keymap.cfg` for the labels key (A1/A2).
  5. Then build phase 2 (fly to Moon) and phase 3 (landing).
- Offline test: `tools\mock_orbiter.lua` is a fake Orbiter API. Run `luajit tools\mock_orbiter.lua Orbiter\Script\Astron\AstronDemo.lua` (needs LuaJIT, Lua 5.1 syntax like Orbiter's lua.dll). Keep it in sync when the script uses new API calls.

## STATUS (20 Nov, ~3 AM, tested on the Windows laptop)
- Phase 1 WORKS in Orbiter: sunlit Earth below, ISS ahead, DG upright (debug line roof-up 1.00, nose-vel 1.00, Sun 48, Moon 45).
- Run with `Orbiter_ng.exe` + D3D9Client, NOT `Orbiter.exe` (the built-in DX7 one now crashes at start, 0xC0000409, likely the second monitor). D3D9Client needed the Microsoft DirectX End-User Runtime (d3dx9_43.dll), now installed. `Orbiter_NG.cfg` has `ACTIVE_MODULES D3D9Client END_MODULES` (backup in `Astron_backup_old\`). Direct launch: `Orbiter_ng.exe -s "Astron/Astron Sim - Mission 1"`.
- Displays (20 Nov): laptop DISPLAY6 (main, 1536x864 at 125%), TV DISPLAY7 1920x1080 above it, a USB-C screen planned for a virtual control panel. D3D9Client video modes: Windowed / Full Screen Window / True Full Screen; full screen opens on the Windows MAIN display, so make the TV the main display. Set in `Orbiter_NG.cfg`: `Fullscreen = TRUE` + `Style = 1` (0 true full screen, 1 full screen window, 2 window with taskbar); tested 20 Nov, fills the main display with no title bar. Windowed backup: `Astron_backup_old\Orbiter_NG.cfg.windowed`.
- On-screen names are now MISSION 1/2/3 (user request); scenario renamed `Astron Sim - Mission 1.scn`.
- GO and RESET logic verified in Orbiter with the self-test (`ASTRON_AUTOTEST=1` env var: GO at 8 s, RESET at 16 s). RESET used to fling the ships away (black screen): fixed by `set_simmjd(MJD0, PROP.ORBITAL_FIXEDSTATE + PROP.SORBITAL_FIXEDSTATE)` and 5 frames' wait before placing.
- `Modules\Server\Config` is a junction to `Config` (fixes D3D9Client's "Config folder not present" warning).
- Real-key path (`[` `;` toggling nav modes) still to be confirmed by hand: SendKeys from a script did not reach Orbiter (DirectInput).
- Phase 2 must be INTERACTIVE: the visitor steers to the Moon with the joystick (user request 20 Nov), not a button-only scripted flight.

## Three-screen setup (built 20 Nov, tested end to end)
- TV: Orbiter (make the TV the Windows main display; Video tab "Full Screen Window").
- USB-C screen: TOUCH PANEL `console/web/panel.html` (look stick, zoom, one action button per mission; no reset on purpose).
- Laptop: OPERATOR PAGE `console/web/operator.html` (mission, GO/LAND/RESET, checks, values, recent commands).
- `console/astron_server.py` (Thonny's Python 3.14, has pyserial) on http://127.0.0.1:8060 talks to the script through files in `Orbiter-2024\Astron_io\` (cmd.txt, cam.txt, status.json), NOT keyboard keys: touching the panel steals keyboard focus from Orbiter. For the same reason the Teensy should later send its buttons/sticks over USB serial to this server instead of (or as well as) HID keys.
- No touch screen for now (20 Nov): the small USB-C screen shows the display-only MISSION CONTROL page `console/web/display.html` (`/display`): live altitude, speed, distance to Hong Kong and the Moon, lap time, mission time; rotating "What you're learning" cards per mission (texts in the FACTS table at the top of the script part, matched to the 60Pins brochure: Newton's laws, orbital mechanics, planetary motion); NEXT instruction. Logo from `/brand/astron_logo.png`. Script status now also sends alt_km, speed, moon_km, hk_km, view_cockpit. Starter param `-PanelPage display|panel`.
- LOGOS (20 Nov): `console/brand/60pins_logo.png` done (cropped from the user's image into a white rounded badge). `astron_logo.png` DONE 20 Nov from the user's pasted image (images\7.png); to redo it use `tools\make_astron_logo.ps1 "<pdf or png>"` (renders the PDF with Windows' PDF engine, cuts the round patch out with a transparent background; tested with a dummy PDF). Placement: loading covers (patch big centre, 60Pins badge bottom), Mission Control display (patch top-left, badge bottom-right, both on its waiting screen). TV during the game: logos ARE shown since 20 Nov (guests photograph the TV): `console/tv_overlay.ps1` = click-through, per-pixel-alpha, always-on-top window over the simulator, ASTRON badge bottom-left, 60Pins bottom-right; started by the starter after the reveal, closes with the simulator. Tested on the TV. Attached PDFs are NOT saved to disk (pasted images are), so ask for a pasted image or a saved file. Mission text no longer mentions the touch screen.
- DESKTOP SHORTCUT "ASTRON Sim" (20 Nov, icon `console\brand\astron.ico`) runs `start_astron.bat`. USB-C screen = DISPLAY8 1280x720 right of the laptop; `-PanelDisplay` default is now `auto` (the screen that is neither main nor TV); an earlier run's kiosk Edge (AstronPanelEdge profile) is closed first. ABORT accepts either ARMED toggle too.
- `start_astron.bat` -> `console\start_astron.ps1` starts all four. Params: `-SimDisplay DISPLAY7` (TV, default; the starter moves the full-screen simulator window there, both screens are 1920x1080 physical), `-PanelDisplay DISPLAYn` (USB-C screen; panel only opens when set), test flags `-NoPanel -NoOperator`. Runs per-monitor DPI aware (laptop is 125 %). Covers go on EVERY screen during loading, with logos from `console\brand\astron_logo.png` and `60pins_logo.png` when present (user will supply them). Tested 20 Nov.
- RULE: visitors/guests must NEVER see "Orbiter" or "Teensy" (no logo, window title, console window, path). The starter keeps a black topmost "ASTRON SIM - Preparing your mission..." cover on the main display until the script writes status.json, minimizes the simulator's text console, then reveals. The loading logo is built into D3D9Client.dll, so start before visitors arrive; RESET never reloads. Server refuses a second copy on port 8060 (SO_EXCLUSIVEADDRUSE).

- SOUND: XRSound module enabled in `Orbiter_NG.cfg` (20 Nov; loads cleanly, no on-screen text). Music folder `XRSound\Default\Music` (ships "Solar Serenity.ogg"); `XRSound\XRSound.cfg`: MusicVolume 0.70, MusicOrder random, MusicPlayExternal = space, MusicPlayInternal = off. Backup without sound: `Astron_backup_old\Orbiter_NG.cfg.nosound`.

- MISSION 1 VIEW (changed 20 Nov ~4:30 AM so the Moon and Hong Kong are in view): MJD0 61479.18745 (12:30 HKT), start 22N 107E (Guangxi), heading east; Sun 64 up, Moon 9 up / 26 deg left, Hong Kong 865 km ahead / 32 deg down. Camera FOV 56, tht -0.17. Chosen with the `ASTRON_SCAN=1` scan; scenario RPOS/RVEL/AROT from `ASTRON_DUMP=1` + `tools\calc_arot.lua` (redo both whenever MJD0/LAT/LNG change).
- BIG LABELS: script annotations projected every frame (`update_labels`): HONG KONG (+ mark), SOUTHERN CHINA (centred, point 24.5N 116E, must be further than HK to be in view), MOON (side "< MOON", a + would hide the 10 px Moon), ISS (above). Built-in markers off (`Planetarium = 0`, `SurfMarkers = 0`; `Config\Earth\Marker\City.mkr` set InitialState off, backup in `Astron_backup_old`). Mission text moved to the top-right, size 1.0.

## MISSIONS 2 AND 3 (built and tested end to end 20 Nov, in AstronDemo.lua "MISSIONS 2 AND 3")
- Mission 2 (STAGE/GO, ~36 s): 3 s trans-lunar burn (main engine flame) -> ship placed 60,000 km from the Moon (Earth side, 40 deg toward the Sun) -> "journey": every frame the position is moved along the NOSE ("3 days in 30 seconds", M2_TIME), so the visitor steers with the RIGHT stick; autopilot points at the Moon after 3 s without input; hint "Turn LEFT/RIGHT/UP/DOWN toward the Moon!" -> at 7,000 km: lunar orbit 60 km, 2.5 deg west of Tranquility Base, flying east. GEARS/LAND only accepted in lunar orbit.
- Mission 3 (GEARS/LAND, ~40 s): gear down (DG `ship:Gear(1)`), align, then ONE defset 2 km above Apollo 11 Tranquility Base (23.473E 0.674N; Sun 21 deg, Earth 62 deg up at MJD0 - the Chang'e sites are dark at this time) sinking 90 m/s, then REALLY FLOWN: hover engines PI-control a sink-rate profile v = min(90, sqrt(2*4.2*(h-5)), 1.2+0.35(h-5)), h = ALTMODE.GROUND; touchdown ~1.1 m/s upright -> 'touch' (3 s attitude hold) -> 'landed'. Labels: EARTH (M2/3), APOLLO 11 SITE (only at the Moon), MOON hidden at the Moon. LCD + Mission Control follow every stage (status mstate 1 burn .. 6 landed, moon_alt_m, land_h, land_vz, speed_moon, earth_km).
- Hard-won facts (all measured 20 Nov): (1) AUTOPILOT STEERING SIGN IS -1 (want = -w): with +1 it settles exactly 180 deg off; mission 1's early auto-level only worked because a sign-flip heuristic found -1 (heuristic removed). (2) Per-axis BRAKING CURVE v = sqrt(2 a angle) with a = 0.09/0.045/0.13 rad/s^2 (pitch/yaw/roll) - higher rate limits overshoot and tumble. (3) defset_status every frame must NOT pass vrot (vrot=0 made the controller see no spin -> tumbling); position/attitude are kept by defset. (4) A free-flight defset position BELOW THE MEAN RADIUS is rejected (ship ended up 174 km away): low maria are below it, so the touchdown must be flown, not set. (5) get_surfaceelevation gave ~172 km (wrong body); use get_altitude(MEANRAD) - get_altitude(GROUND). (6) Landing on a random spot hit a 28 deg slope.
- Test switches (env vars): ASTRON_FAST=1 (8 s journey), ASTRON_M2LOG=1 (Astron_io\m2log.txt / m3log.txt), ASTRON_SITETEST, ASTRON_DEFTEST, ASTRON_RCSTEST, ASTRON_SCAN, ASTRON_DUMP, ASTRON_AUTOTEST.

## Teensy / physical console (started 20 Nov ~4:30 AM)
- Firmware v2 `firmware/astron_console/astron_console.ino`, USB Type **Serial** (no HID keyboard). Only reports raw values: `HELLO`, `B <NAME> 0|1`, `S` full state every 2 s, `A` 7 raw analog. Uploaded and verified on the Teensy 4.1 (COM3); it replaced a "HELLO WORLD" test sketch.
- Pin map and wiring steps: `firmware/WIRING.md` (demo set first: STAGE 2, ARM_R 3, ABORT 4, ARM_L 5, GEARS 6, VIEW 7, ROT X/Y 14/15, TRN Y 20). Nothing is wired yet.
- `console/teensy_bridge.py` (in the server): finds the Teensy by USB VID 0x16C0, applies the rules (STAGE change + ARM_R -> GO, ABORT change + ARM_L -> RESET, GEARS -> LAND, VIEW -> VIEW), sticks -> camera via `console/console_config.json` (axes disabled until ticked on the operator page; centre/dead zone/invert). Touch panel wins over sticks while touched. Rules tested offline; live link tested (no switches wired yet).
- STICKS (user, 20 Nov): LEFT stick = camera (X look left/right, Y zoom, twist look up/down; pins 14/15/16), RIGHT stick = FLY the ship (Y pitch, X roll, twist yaw; pins 17/20/21). Bridge axis names L_X L_Y L_TW R_X R_Y R_TW THROTTLE; server writes `Astron_io\fly.txt` "pitch yaw roll".
- FLY-BY-WIRE in the script (tested in Orbiter 20 Nov): stick = wanted turn rate, rotation thrusters fired via `set_thrustergrouplevel` (works from a script; measured: PITCHUP +x, YAWLEFT +y, BANKRIGHT +z in ship axes). Stick centred = ship steadies itself. RESET starts an autopilot that flies back to the start attitude (~6 s, roof-up/nose-vel back to 1.000). Test mode `ASTRON_RCSTEST=1` writes `Astron_io\rcs.txt`.
- Script: VIEW toggles outside camera <-> virtual cockpit; in cockpit the look input turns the head (`set_cameracockpitdir`; which argument is left/right is NOT verified yet).
- Toolchain: arduino-cli 1.1.1 in `%LOCALAPPDATA%\Programs\arduino-cli`, core teensy:avr 1.62.0. FQBN `teensy:avr:teensy41:usb=serial`. Stop the server before uploading (it holds the port).
- 20 Nov ~7 AM: GND bus connected -> buttons work (pins 0,1,2,3 confirmed live; VIEW 4, GEARS 26, A1-A8 not yet confirmed). Console firmware loaded. Left stick (15/16/21) enabled. Right stick: pin 17 rested at 852 (not centre) and pitched the ship by itself -> R_X/R_Y/R_TW all DISABLED until the right stick is checked; pin 14 is loose.
- ENGINE (mission 1, tested 20 Nov): A1 (pin 32) toggles the main engine (action ENGINE, each press in or out toggles); THROTTLE slider (pin 22, not wired yet, axis disabled) sets power 0..1 x ENGINE_MAX 0.4 (~2.7 m/s per s at 50%). fly.txt now "pitch yaw roll throttle". RESET / leaving mission 1 switches the engine off. Operator page: ENGINE button + "Test throttle" slider (/api/throttle?t=0..1 | off). LCD line 1 shows "M1 ENGINE  50%"; Mission Control speed tile shows engine state; TV text line "A1 + THROTTLE: engine power."
- 20 Nov later: A1 NOT wired -> engine is THROTTLE ONLY (on above 5 %); after start/RESET it stays locked until the slider is pulled to zero (LCD "THROTTLE TO 0"; operator button UNLOCK THROTTLE = action ENGINE). STAGE now accepts EITHER ARMED toggle (the toggle used next to STAGE reads as ARM_L, pin 2); ABORT still needs ARM_L.
- CAMHOME action (camera back to start): operator page button CAMERA HOME + left/translation stick push-button (TRN_BTN, pin 31). RE-CENTRE renamed CALIBRATE CENTRE (it only sets each axis's rest value; it worked in tests). Right stick X (pin 14) is noisy at rest (519-686): loose wire.
- LCD1602 (I2C backpack, 4 wires) support in firmware v2: auto-detects 0x27/0x3F on Wire (SDA 18, SCL 19), shows "ASTRON Sim / Standing by", takes `L1 <text>` / `L2 <text>` lines; reports `LCD 0x27|none`. Server sends live text every 0.5 s ("MISSION 1  ORBIT" / "ALT 410km V27.6k"; mission 2/3: distance to Moon); operator page shows an LCD preview. CONNECTED 20 Nov: found at 0x27, live text confirmed on the operator page. Firmware re-scans for the LCD every 3 s until found (it was plugged in after boot). Level shifter required (backpack is 5 V and pulls SDA/SCL to 5 V; Teensy is 3.3 V only). Library: LiquidCrystal I2C 1.1.2 (arduino-cli lib).
- BUG FIXED: os.replace of cam/fly/cmd files fails with "Access is denied" while the Lua script has the file open -> stale "full nose up" stayed in fly.txt. Server now retries writes and a 0.1 s watchdog (`resync_files`) rewrites any file that differs from the wanted state; bridge callbacks no longer drop the USB link on errors. Tested (held-open reproduction).
- The simulator was closed by something 3x today ("Fast process shutdown" in Orbiter.log, no crash event): unknown cause, ask the user.
- PIN PLAN = THE TEAM'S DIAGRAM (user photo 20 Nov, now in firmware v2, WIRING.md, operator page): ARM_R 0, STAGE 1, ARM_L 2, ABORT 3, VIEW 4, GEARS 26, A1 32, A2-A8 33-39; LEFT stick = TRANSLATION on 15 (X look), 16 (Y zoom), 21 (twist look up/down) - wired; RIGHT stick = ROTATION planned 14/17/20, throttle 22 (not wired). Firmware analog order unchanged (L_X L_Y L_TW R_X R_Y R_TW THROTTLE). Root cause of "no buttons": the switch GND bus is not connected to a Teensy GND terminal (photo: only the pot GND is wired); A2-A8 not wired yet. Console firmware with this map compiled; Teensy still runs the pin finder until the GND bus is connected.
- NEW WIRED TEENSY (20 Nov ~6 AM): wired by the team NOT per WIRING.md. Pin finder (`firmware/pin_finder`, every pin with pull-up, reports `D/A <pin> <v>`, `SNAP`) found only 3 pots: pins 15, 16, 21 (= old v1 plan ROT X/Y, TRN Y). NO digital pin ever changed while buttons were pressed, and the Teensy reset 3x during button presses -> suspect buttons wired across 3.3 V/5 V-GND instead of pin-GND; user asked to check / send photo. Goal (user): adapt firmware + WIRING.md to the real wiring so old and new boards are identical. The Teensy currently runs the PIN FINDER (panel does not control the sim). A steady red light on the Teensy was the pin-13 LED glowing from the pull-up (pin finder now leaves pin 13 alone; light went off, confirmed by user). Operator page has a TEENSY PINS board view (both rows like the real board, plan label per pin, live state).
- SAS MODE rotary: 3 signal wires + red + black (likely a 3-bit code); pins 0, 1, 23 reserved, not used yet.

## Orbiter 2024 Lua facts found by testing (20 Nov)
- A script CANNOT change attitude or spin: `set_rotationmatrix` errors; `set_globalorientation`, `arot` in `defset_status` and `set_angvel` all hold for ONE frame, then reset. Position/velocity via `defset_status` do stick. So attitude comes from the scenario `AROT` (degrees, computed by `tools\calc_arot.lua`; the VesselAPI.h Euler formula is correct). Rotating the ship in phase 2 must go through thrusters/RCS (forces integrate normally), not setters.
- Annotation text: a DOUBLE space starts a new line. Use single spaces and `\n`.
- Camera track mode: NEGATIVE `tht` = camera above the ship looking down.
- `io.open` works in scripts (relative paths = Orbiter folder), useful for diagnostics.

## Verified 19 Nov (from the install's docs and Lua interpreter source, not yet run)
1. Scenario runs a script with `Script Folder/Name` inside `BEGIN_ENVIRONMENT` (folder is `Orbiter\Script\`, not `Scripts`; no `.lua`).
2. Key callbacks (`clbk_consumebufferedkey` + `oapi.keydown`) reach only Lua *vessels* (ScriptVessel), not scenario scripts. Working trigger: Teensy taps a nav-mode key, script polls `v:get_navmode()` and switches it off. Mapping: `[` prograde = GO, `]` retrograde = LAND, `;` orbit-normal = RESET. Open question: do nav modes toggle while LANDED (matters for RESET after phase 3)?
3. Default camera keys (User Manual 7.1): F1 cockpit/external; external: Ctrl+arrows rotate, PgUp/PgDn distance; cockpit: Alt+arrows look, Home reset; Z/X FOV (Ctrl+Z/X 10° steps); F9 planetarium; Ctrl+F9 visual-helpers (labels) dialog. No default Alt+F9; `keymap.cfg` only appears after the first run.
4. Yes: `v:defset_status{version=1, rbody=, rpos=, rvel=, status=}`, `v:set_rotationmatrix`, `v:set_angvel`, `oapi.equ_to_global`, `oapi.set_simmjd`, `oapi.set_cameratarget(h, 1)`, `oapi.set_cameramode{mode='track', trackmode='relative', reldist=, phi=, tht=}`. `proc.skip/wait_simdt/bg` come from `Script/oapi_init.lua`. Lua API reference: `Orbitersdk/doc/orbiter_lua.chm`, source `Orbitersdk/samples/LuaInterpreter/`.
- BUG in Orbiter 2024 Lua: `v:set_rotationmatrix()` always fails ("invalid type (expec", AssertPrmType has no matrix case; confirmed on the PC). Use `v:set_globalorientation(_V(a,b,g))` with a=atan2(R23,R33), b=-asin(R13), g=atan2(R12,R11). Any other API taking a matrix argument will fail the same way.
- ISS class is `ProjectAlpha_ISS`.
- Phase 1 date: MJD 61479.2812 (15 Mar 2027 14:45 HKT): Sun 49° up, half Moon 44° up at azimuth 74° over 24N 113E.
- Files: `Orbiter/Scenarios/Astron/Astron Sim - Mission 1.scn`, `Orbiter/Script/Astron/AstronDemo.lua` (copy both folders into the install).

## Plan
1. Phase 1 scenario: Delta-Glider in low orbit beside the ISS, over China in daylight, Moon visible. Start from the junior's `PlanetTour.scn` (it puts a DG in geostationary orbit at ~105°E at midday: MJD 61484.2083 = 05:00 UTC near the March equinox, ship on the +x axis toward the Sun) but move to ISS altitude and add the ISS.
2. Lua script `AstronDemo.lua`: on-screen phase text; on GO, move the ship onto a lunar approach (or warp), external camera on the Moon; on LAND, a simple descent autopilot on the DG hover engines (vertical speed controller) to touchdown; on RESET, return to phase 1 state.
3. Fallback for phase 3 if the autopilot is not reliable in time: record one landing with Orbiter's flight recorder and play it back.
4. Teensy firmware: keyboard-only kiosk (like the junior's `orbit.ino`): sticks become camera keys, buttons become single key taps. No Launchpad joystick setup needed for the demo.

## Hardware as built (from photos, 19 Nov)
Front panel: ROTATION and TRANSLATION sticks; 8 LED bars (SF LF OX EL MP OX EL MP); ORBITAL PARAMETERS LCD1602 with X/Y/Z mini toggles; ABORT metal button + ARMED safety toggle (left); A1–A8 blue buttons; STAGE metal button + ARMED safety toggle (right); VIEW / RCS / SAS toggles; SAS MODE rotary selector (8 positions, small green PCB behind); GEARS BRAKES SOLAR CHUTES LADDER LIGHTS (red, red, orange, orange, green, green) LA16 latching buttons; THROTTLE slide pot (SL608N A10K); an LED strip around the panel (type unknown).
Wiring status: dupont leads attached to parts, not yet connected to the Teensy.

Parts notes:
- Teensy 4.1 is 3.3 V: pots and logic on 3.3 V only. 5 V (VIN) only for ring LEDs and the LCD's 5 V side. No 12 V anywhere near it (LA16 and ASW07 lamps are 12 V: leave unwired).
- ALL buttons are latching (自锁, push on / push again off), including STAGE, ABORT, GEARS and A1–A8. Rules for the firmware:
  - Treat every change of state (pushed in OR popped out) as one "press" and send one key tap. Never act on the button's position.
  - Ignore the positions at power-up; only changes count.
  - The phase logic lives in the script, not in the button position: a button left pushed in by the last visitor must still work for the next one.
  - STAGE and ABORT only count while their ARMED toggle is on (the ARMED toggles are normal on/off switches and their position does matter).
- Sticks: 4-axis joysticks, 5 kΩ pots (X, Y, twist) + 1 switch.
- LCD1602A is 5 V: needs I2C backpack + I2C level shifter (level shifter still to buy).
- Shift registers: 74HC595 ×20 on hand. 8 bars × 10 = 80 segments needs 10 chips.
- The earlier pin table (BOM workbook "接线 Pinout" tab, firmware `astron_console.ino`) was for 4 blue buttons and 5 bars; update it for 8 + 8 and the rotary selector. Rough count still fits the 42 edge pins.

## Demo control mapping (proposal, wire these first)
| Panel control | Demo action |
|---|---|
| ROTATION stick X/Y | look around (camera) |
| TRANSLATION stick Y | zoom in / out |
| STAGE (only with right ARMED on) | Phase 2: go to the Moon |
| GEARS | Phase 3: land |
| ABORT (only with left ARMED on) | reset for next visitor |
| VIEW toggle | cockpit / external view |
| A1 / A2 | planet labels / star labels |
| A3–A8 | spare (e.g. camera target Earth / ISS / Moon) |

## Files from the planning chat
- `astron_console.ino`: full-console firmware v1 (old pin map; reuse its debounce, latching and serial-debug parts).
- Junior's `orbit.ino` and `PlanetTour.scn`.
- Wiring diagram page and BOM workbook are claude.ai artifacts (owner's account).
