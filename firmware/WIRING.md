# ASTRON console wiring (firmware v2, Teensy 4.1)

This is the team's wiring diagram (20 Nov). Every Teensy board is wired the
same way, so any board runs the same firmware.

Safety first
- The board is **3.3 V**. Pots and switches use **3.3 V and GND only**.
- **Never** connect 5 V, VIN or 12 V to any pin. The 12 V lamps of the LA16 / ASW07 buttons stay unwired.
- Never connect anything to the **PROGRAM** or **ON/OFF** pins.
- Unplug the USB cable while you wire.

How to wire
- **Switch / button:** one leg to its pin, the other leg to the **GND bus**.
  **The GND bus must be connected to a Teensy GND terminal**, otherwise no button works
  (that was the problem on 20 Nov: buttons wired to their pins, bus not connected to GND).
- **Pot (stick axis, slider):** the two outer legs to **3.3 V** and **GND**, the middle leg (wiper) to the pin.

## Switches (other leg to the GND bus)

| Control | Pin | Does |
|---|---|---|
| Right ARMED toggle (ASW07) | 0 | arms STAGE (position matters) |
| STAGE (metal button) | 1 | GO: ASTRON Sim - Mission 2 (only while right ARMED is on) |
| Left ARMED toggle (ASW07) | 2 | arms ABORT (position matters) |
| ABORT (metal button) | 3 | RESET for the next visitor (only while left ARMED is on) |
| VIEW mini toggle (MTS-102) | 4 | outside view <-> cockpit |
| GEARS (red LA16) | 26 | LAND: ASTRON Sim - Mission 3 |
| A1 (blue LA16) | 32 | spare |
| A2 ... A8 (blue LA16) | 33 ... 39 | spare |

## Sticks and slider (wiper to the pin, ends to 3.3 V and GND)

| Control | Pin | Does | Status |
|---|---|---|---|
| LEFT stick = TRANSLATION, X | 15 (A1) | look left / right | wired |
| LEFT stick = TRANSLATION, Y | 16 (A2) | zoom in / out | wired |
| LEFT stick = TRANSLATION, Z (twist) | 21 (A7) | look up / down | wired |
| RIGHT stick = ROTATION, X | 14 (A0) | FLY: roll | to do |
| RIGHT stick = ROTATION, Y | 17 (A3) | FLY: nose up / down | to do |
| RIGHT stick = ROTATION, Z (twist) | 20 (A6) | FLY: turn left / right | to do |
| THROTTLE slider | 22 (A8) | main engine (later) | to do |

Which axis does what can be changed in `console/console_config.json` ("camera" / "fly")
without re-flashing.

## Not in the diagram yet (free pins reserved)

| Control | Pin | | Control | Pin |
|---|---|---|---|---|
| RCS toggle | 5 | | LADDER | 24 |
| SAS toggle | 6 | | LIGHTS | 25 |
| BRAKES | 7 | | X / Y / Z mini toggles | 27 / 28 / 29 |
| SOLAR | 8 | | ROTATION stick button | 30 |
| CHUTES | 9 | | TRANSLATION stick button | 31 |
| SAS MODE rotary (3 signal wires) | 40, 41, 23 | | | |

Reserved (no switches): 10, 11, 12, 13 = LED bars (74HC595; 13 also has the on-board LED), 18, 19 = LCD (I2C).

## Check your wiring
1. Plug in the USB cable, start `start_astron.bat`.
2. Operator page (laptop): **PHYSICAL CONSOLE** shows "connected" and each switch lights up when used;
   the console log says what it did (e.g. `STAGE in -> GO`, or `STAGE in: ignored, ARM_R is off`).
   For a pin-by-pin view, load `firmware/pin_finder` instead: the **TEENSY PINS** card then shows every pin.
3. Sticks: hands off, click **RE-CENTRE**, tick **Enable** for each wired axis, **Invert** if backwards.

## Uploading firmware
Close the console server first (it holds the USB port), then:
`%LOCALAPPDATA%\Programs\arduino-cli\arduino-cli.exe upload -p COM3 --fqbn teensy:avr:teensy41:usb=serial firmware\astron_console`
(or `firmware\pin_finder` for the wiring check). The server reconnects by itself afterwards.
