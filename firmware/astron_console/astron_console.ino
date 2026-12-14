// =====================================================================
//  ASTRON console firmware v2  -  Teensy 4.1
// ---------------------------------------------------------------------
//  USB Type: Serial (no keyboard: everything goes to the console server
//  over USB serial, so keyboard focus on the PC never matters).
//
//  The firmware only REPORTS what the panel does. All meaning (STAGE = go,
//  stick centre, dead zone, invert) lives in console/astron_server.py and
//  its console_config.json, so calibration never needs a re-flash.
//
//  Lines sent to the PC (115200 baud, one per line):
//    HELLO ASTRON-CONSOLE 2          at start and on request "?"
//    B <NAME> <0|1>                  a switch changed (debounced, 1 = closed)
//    S <NAME>=<0|1> ...              all switches (start, "?" and every 2 s)
//    A <v0> .. <v6>                  raw analog 0..1023: ROT X Y Z, TRN X Y Z,
//                                    THROTTLE (when changed, max 25/s; and every 1 s)
//    LCD <0x27|0x3F|none>            ORBITAL PARAMETERS display found at start (I2C)
//  Lines the PC may send:
//    ?                               hello + full state
//    L1 <text> / L2 <text>           LCD line 1 / 2 (16 characters)
//
//  LCD1602 with I2C backpack: SDA pin 18, SCL pin 19 THROUGH A LEVEL SHIFTER
//  (the backpack runs on 5 V and pulls SDA/SCL up to 5 V; the Teensy is 3.3 V).
//
//  Wiring: every switch between its pin and GND (internal pull-up).
//  Pots: ends to 3.3 V and GND, wiper to the analog pin. NEVER 5 V or 12 V.
// =====================================================================

#include <Wire.h>
#include <LiquidCrystal_I2C.h>

// PIN PLAN = the team's wiring diagram (20 Nov), see firmware/WIRING.md.
// Both Teensy boards are wired the same way.

// ---------------- analog (pots, 3.3 V only) ----------------
// The ORDER matters (the console server names them L_X L_Y L_TW R_X R_Y R_TW THROTTLE).
const int NUM_AX = 7;
const uint8_t AX_PIN[NUM_AX] = {
  15,   // A1  LEFT stick (TRANSLATION) X      look left / right   - wired
  16,   // A2  LEFT stick (TRANSLATION) Y      zoom                - wired
  21,   // A7  LEFT stick (TRANSLATION) twist  look up / down      - wired
  14,   // A0  RIGHT stick (ROTATION) X        fly: roll           - not wired yet
  17,   // A3  RIGHT stick (ROTATION) Y        fly: pitch          - not wired yet
  20,   // A6  RIGHT stick (ROTATION) twist    fly: yaw            - not wired yet
  22,   // A8  THROTTLE slider                                     - not wired yet
};
// pins 18/19 stay free for the LCD (I2C), 10-13 for the 74HC595 LED bars.

// ---------------- switches (other leg to the GND bus) ----------------
struct Sw { const char *name; uint8_t pin; bool state, raw; uint32_t t; };
Sw sw[] = {
  // --- wired per the diagram ---
  {"ARM_R",    0},                      // right ARMED safety toggle
  {"STAGE",    1},                      // GO: counts only while ARM_R is on
  {"ARM_L",    2},                      // left ARMED safety toggle
  {"ABORT",    3},                      // RESET: counts only while ARM_L is on
  {"VIEW",     4},                      // mini toggle: outside view <-> cockpit
  {"GEARS",   26},                      // LAND
  {"A1",      32}, {"A2",      33}, {"A3",      34}, {"A4",      35},
  {"A5",      36}, {"A6",      37}, {"A7",      38}, {"A8",      39},
  // --- not in the diagram yet: free pins reserved for later ---
  {"RCS",      5}, {"SAS",      6},
  {"BRAKES",   7}, {"SOLAR",    8}, {"CHUTES",   9}, {"LADDER",  24}, {"LIGHTS",  25},
  {"PAGE_X",  27}, {"PAGE_Y",  28}, {"PAGE_Z",  29},
  {"ROT_BTN", 30}, {"TRN_BTN", 31},
  // SAS MODE rotary selector, 3-bit code
  {"MODE_B0", 40}, {"MODE_B1", 41}, {"MODE_B2", 23},
};
const int NUM_SW = sizeof(sw) / sizeof(sw[0]);
const uint32_t DEBOUNCE_MS = 15;

int lastAx[NUM_AX];
char rx[48]; int rxLen = 0;

// ---------------- LCD1602 (optional, found automatically) ----------------
LiquidCrystal_I2C *lcd = nullptr;
uint8_t lcdAddr = 0;
char lcdText[2][17] = {"ASTRON Sim", "Standing by"};   // what should be on it
void drawLine(int row);

bool wireStarted = false;

void findLcd() {
  if (!wireStarted) {
    Wire.begin();                     // pins 18 (SDA) / 19 (SCL)
    Wire.setClock(50000);             // slow = safer on long leads / weak level shifting
    wireStarted = true;
  }
  const uint8_t addrs[] = {0x27, 0x3F};
  for (uint8_t a : addrs) {
    Wire.beginTransmission(a);
    if (Wire.endTransmission() == 0) { lcdAddr = a; break; }
  }
  if (!lcdAddr) return;
  lcd = new LiquidCrystal_I2C(lcdAddr, 16, 2);
  lcd->init();
  lcd->backlight();
  drawLine(0);
  drawLine(1);
}

void drawLine(int row) {
  char line[17];
  snprintf(line, sizeof(line), "%-16s", lcdText[row]);   // pad / cut to exactly 16
  lcd->setCursor(0, row);
  lcd->print(line);
}

void lcdLine(int row, const char *text) {
  snprintf(lcdText[row], sizeof(lcdText[row]), "%s", text);
  if (lcd) drawLine(row);
}

// One glitch on the I2C wires puts the LCD's 4-bit interface out of step and
// every later character comes out as garbage (seen 20 Nov). init() re-syncs it
// from any state, so do that regularly and redraw the remembered text.
void lcdRefresh() {
  if (!lcd) return;
  Wire.beginTransmission(lcdAddr);
  if (Wire.endTransmission() != 0) return;       // not answering: try next time
  lcd->init();
  lcd->backlight();
  drawLine(0);
  drawLine(1);
}

void reportLcd() {
  Serial.print("LCD ");
  if (lcdAddr) { Serial.print("0x"); Serial.println(lcdAddr, HEX); } else Serial.println("none");
}

void sendState() {
  Serial.print("S");
  for (int i = 0; i < NUM_SW; i++) { Serial.print(' '); Serial.print(sw[i].name); Serial.print('='); Serial.print(sw[i].state ? 1 : 0); }
  Serial.println();
}

void sendAnalog() {
  Serial.print("A");
  for (int i = 0; i < NUM_AX; i++) { Serial.print(' '); Serial.print(lastAx[i]); }
  Serial.println();
}

void hello() {
  Serial.println("HELLO ASTRON-CONSOLE 2");
  reportLcd();
  sendState();
  sendAnalog();
}

void setup() {
  Serial.begin(115200);
  analogReadResolution(10);
  analogReadAveraging(16);
  for (int i = 0; i < NUM_SW; i++) pinMode(sw[i].pin, INPUT_PULLUP);
  delay(20);
  for (int i = 0; i < NUM_SW; i++) {          // starting positions: reported, never a "press"
    sw[i].raw = sw[i].state = (digitalRead(sw[i].pin) == LOW);
    sw[i].t = 0;
  }
  for (int i = 0; i < NUM_AX; i++) lastAx[i] = analogRead(AX_PIN[i]);
  findLcd();
  hello();
}

void loop() {
  uint32_t now = millis();

  // switches: debounced, report every change
  for (int i = 0; i < NUM_SW; i++) {
    Sw &s = sw[i];
    bool r = (digitalRead(s.pin) == LOW);
    if (r != s.raw) { s.raw = r; s.t = now; }
    if (r != s.state && now - s.t >= DEBOUNCE_MS) {
      s.state = r;
      Serial.print("B "); Serial.print(s.name); Serial.print(' '); Serial.println(r ? 1 : 0);
    }
  }

  // analog: when anything moved more than 2 counts (max 25/s), and every second
  static uint32_t tAx = 0, tAxAlive = 0;
  if (now - tAx >= 40) {
    tAx = now;
    bool changed = false;
    for (int i = 0; i < NUM_AX; i++) {
      int v = analogRead(AX_PIN[i]);
      if (abs(v - lastAx[i]) > 2) { lastAx[i] = v; changed = true; }
    }
    if (changed || now - tAxAlive >= 1000) { tAxAlive = now; sendAnalog(); }
  }

  // LCD plugged in later? look for it again every 3 s until found
  static uint32_t tLcd = 0;
  if (!lcd && now - tLcd >= 3000) {
    tLcd = now;
    findLcd();
    if (lcd) reportLcd();
  }
  // re-sync the LCD every 10 s (clears garbage left by a glitch)
  static uint32_t tLcdFix = 0;
  if (lcd && now - tLcdFix >= 10000) { tLcdFix = now; lcdRefresh(); }

  // full switch state every 2 s (lets the PC resync after a reconnect)
  static uint32_t tState = 0;
  if (now - tState >= 2000) { tState = now; sendState(); }

  // commands from the PC
  while (Serial.available()) {
    char c = Serial.read();
    if (c == '\r') continue;
    if (c != '\n' && rxLen < (int)sizeof(rx) - 1) { rx[rxLen++] = c; continue; }
    rx[rxLen] = 0; rxLen = 0;
    if (rx[0] == '?') hello();
    else if (strcmp(rx, "LR") == 0) lcdRefresh();   // re-sync the LCD now
    else if (rx[0] == 'L' && (rx[1] == '1' || rx[1] == '2') && rx[2] == ' ') lcdLine(rx[1] - '1', rx + 3);
  }
}
