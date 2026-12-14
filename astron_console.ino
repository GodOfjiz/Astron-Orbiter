// =====================================================================
//  ASTRON SPACE LAB console firmware v1  —  Teensy 4.1  —  for Orbiter 2024
// ---------------------------------------------------------------------
//  Arduino IDE settings (Tools menu):
//    Board:            Teensy 4.1
//    USB Type:         Serial + Keyboard + Mouse + Joystick
//    Keyboard Layout:  US English
//
//  Serial Monitor (115200) commands:
//    d  = debug on/off (prints every switch change and raw analog values)
//    c  = re-centre both sticks (hands off the sticks first)
//    t  = run the LED self-test again
//
//  From the PC script later (one line each):
//    B a b c d e     = LED bars 1..5, each 0..10
//    L1 text         = LCD line 1      L2 text = LCD line 2
// =====================================================================

// Set to 1 only AFTER the I2C level shifter is fitted.
// Then install "LiquidCrystal I2C" by Frank de Brabander (Library Manager).
#define USE_LCD 1

#if USE_LCD
#include <Wire.h>
#include <LiquidCrystal_I2C.h>
LiquidCrystal_I2C lcd(0x27, 16, 2);   // if the screen stays blank, try 0x3F
#endif

// ---------------- settings you may change ----------------
const bool USE_MASTER      = true;   // false = ignore the MASTER rocker (handy while testing)
const bool INVERT_THROTTLE = false;  // true if the throttle works backwards
const int  STICK_DEADZONE  = 15;     // stick centre dead zone, 0..1023 units
int ledBrightness          = 60;     // 0..255; keep low, the LEDs run from the 3.3 V rail

// Throttle calibration: raw value (debug mode) at ZERO, 25%, 50%, 75%, FULL marks.
// Fill these in after the first test to make the A-taper slider linear.
int thrCal[5] = {0, 256, 512, 768, 1023};

// ---------------- analog pins ----------------
const int PIN_THROTTLE = 14;                               // A0
const int PIN_ROT_X = 15, PIN_ROT_Y = 16, PIN_ROT_Z = 17;  // A1 A2 A3
const int PIN_TRN_X = 20, PIN_TRN_Y = 21, PIN_TRN_Z = 22;  // A6 A7 A8

// ---------------- 74HC595 chain ----------------
const int PIN_595_DATA = 11, PIN_595_CLK = 13, PIN_595_LATCH = 10, PIN_595_OE = 12;
const int NUM_595 = 7;          // 56 outputs, 50 used (5 bars x 10)
const int NUM_BARS = 5;

// ---------------- switches and buttons ----------------
// Every switch: one leg to its pin, the other leg to GND.
enum Role { TOGGLE, ON_ONLY, STAGE, ARM, MASTER, PAGE, NOKEY };

struct Input {
  const char* name; uint8_t pin; uint16_t mod; uint16_t key; uint8_t role;
  bool state; bool raw; uint32_t t;
};

Input in[] = {
  // name         pin  modifier           key              role
  {"MASTER",       5,  0,                 0,               MASTER},
  {"ARM",          0,  0,                 0,               ARM},
  {"ABORT",        1,  0,                 KEYPAD_ASTERIX,  ON_ONLY},  // kill main engines
  {"STAGE",        2,  0,                 KEY_J,           STAGE},    // jettison
  {"SAS",          3,  0,                 KEYPAD_5,        ON_ONLY},  // kill rotation
  {"RCS",          4,  MODIFIERKEY_CTRL,  KEYPAD_SLASH,    TOGGLE},   // RCS on/off
  {"RCS MODE",     6,  0,                 KEYPAD_SLASH,    TOGGLE},   // rotation / linear
  {"PAGE X",       7,  0,                 0,               PAGE},
  {"PAGE Y",       8,  0,                 0,               PAGE},
  {"PAGE Z",       9,  0,                 0,               PAGE},
  {"ROT BTN",     24,  0,                 0,               NOKEY},
  {"TRN BTN",     25,  0,                 0,               NOKEY},
  {"GEAR",        26,  0,                 KEY_G,           TOGGLE},
  {"AIRBRAKE",    27,  MODIFIERKEY_CTRL,  KEY_B,           TOGGLE},   // verify in Orbiter
  {"LEVEL",       28,  0,                 KEY_L,           TOGGLE},
  {"HOLD ALT",    29,  0,                 KEY_A,           TOGGLE},
  {"VIEW",        30,  0,                 KEY_F1,          TOGGLE},
  {"PAUSE",       31,  MODIFIERKEY_CTRL,  KEY_P,           TOGGLE},
  {"PROGRADE",    32,  0,                 KEY_LEFT_BRACE,  TOGGLE},
  {"RETROGRADE",  33,  0,                 KEY_RIGHT_BRACE, TOGGLE},
  {"NORMAL",      34,  0,                 KEY_SEMICOLON,   TOGGLE},
  {"ANTINORMAL",  35,  0,                 KEY_QUOTE,       TOGGLE},
};
const int NUM_IN = sizeof(in) / sizeof(in[0]);

// ---------------- state ----------------
bool debug = false, master = true, armed = false;
int  centre[6];                         // rest values of the 6 stick axes
const int stickPins[6] = {PIN_ROT_X, PIN_ROT_Y, PIN_ROT_Z, PIN_TRN_X, PIN_TRN_Y, PIN_TRN_Z};
uint8_t bars[NUM_BARS];
uint8_t lastOut[NUM_595];
uint32_t lastBarMsg = 0;                // when the PC last sent bar data
int lastTrn[3] = {9999, 9999, 9999};
char rxBuf[64]; int rxLen = 0;

// =====================================================================
void setup() {
  Serial.begin(115200);
  analogReadResolution(10);
  analogReadAveraging(16);

  for (int i = 0; i < NUM_IN; i++) {
    pinMode(in[i].pin, INPUT_PULLUP);
  }
  delay(20);
  for (int i = 0; i < NUM_IN; i++) {         // take starting positions, send nothing
    in[i].raw = in[i].state = (digitalRead(in[i].pin) == LOW);
    if (in[i].role == MASTER) master = in[i].state;
    if (in[i].role == ARM)    armed  = in[i].state;
  }
  if (!USE_MASTER) master = true;

  pinMode(PIN_595_DATA, OUTPUT); pinMode(PIN_595_CLK, OUTPUT);
  pinMode(PIN_595_LATCH, OUTPUT); pinMode(PIN_595_OE, OUTPUT);
  memset(lastOut, 0xAA, sizeof(lastOut));   // force first write
  analogWrite(PIN_595_OE, 255 - ledBrightness);

  Joystick.useManualSend(true);
  centreSticks();

#if USE_LCD
  Wire.begin();
  lcd.init(); lcd.backlight();
  lcd.setCursor(0, 0); lcd.print("ASTRON SYSTEM");
  lcd.setCursor(0, 1); lcd.print("READY");
#endif

  ledSelfTest();
  Serial.println("ASTRON console v1 ready. Type d for debug.");
  if (!master) Serial.println("MASTER switch is OFF: keys and LEDs disabled.");
}

// =====================================================================
void loop() {
  uint32_t now = millis();
  readInputs(now);
  readSerial();

  static uint32_t lastJoy = 0;
  if (now - lastJoy >= 10) { lastJoy = now; sendJoystick(); }

  static uint32_t lastLed = 0;
  if (now - lastLed >= 30) { lastLed = now; updateBars(now); }

  static uint32_t lastDbg = 0;
  if (debug && now - lastDbg >= 500) { lastDbg = now; printAnalog(); }
}

// ---------------- switches ----------------
void readInputs(uint32_t now) {
  for (int i = 0; i < NUM_IN; i++) {
    Input &b = in[i];
    bool r = (digitalRead(b.pin) == LOW);
    if (r != b.raw) { b.raw = r; b.t = now; }
    if (r != b.state && now - b.t >= 15) {     // 15 ms debounce
      b.state = r;
      onChange(b);
    }
  }
}

void onChange(Input &b) {
  if (debug) Serial.printf("IN  %-11s %s\n", b.name, b.state ? "ON" : "OFF");
  switch (b.role) {
    case MASTER:  master = USE_MASTER ? b.state : true;
                  Serial.println(master ? "MASTER ON" : "MASTER OFF"); break;
    case ARM:     armed = b.state; break;
    case PAGE:    sendPage(); break;
    case TOGGLE:  if (master) tap(b); break;
    case ON_ONLY: if (master && b.state) tap(b); break;
    case STAGE:   if (master && armed) tap(b);
                  else if (debug) Serial.println("    STAGE ignored: ARM is off");
                  break;
    default: break;
  }
}

void tap(Input &b) {
  if (!b.key) return;
  if (debug) Serial.printf("    key sent for %s\n", b.name);
  if (b.mod) Keyboard.press(b.mod);
  Keyboard.press(b.key);
  delay(40);
  Keyboard.release(b.key);
  if (b.mod) Keyboard.release(b.mod);
}

void sendPage() {
  // PAGE switches pick what the LCD shows; the PC script reads this line.
  int p = 0;
  for (int i = 0; i < NUM_IN; i++)
    if (in[i].role == PAGE && in[i].state) p |= 1 << (in[i].pin - 7);
  Serial.printf("P %d\n", p);
}

// ---------------- analog ----------------
int readThrottle() {
  int raw = analogRead(PIN_THROTTLE);
  if (INVERT_THROTTLE) raw = 1023 - raw;
  if (raw <= thrCal[0]) return 0;
  for (int i = 0; i < 4; i++) {
    if (raw <= thrCal[i + 1]) {
      int span = max(1, thrCal[i + 1] - thrCal[i]);
      return min(1023, i * 256 + (long)(raw - thrCal[i]) * 256 / span);
    }
  }
  return 1023;
}

int readStick(int idx) {
  int v = analogRead(stickPins[idx]);
  int c = centre[idx];
  int d = v - c;
  if (abs(d) <= STICK_DEADZONE) return 512;
  long out;
  if (d > 0) out = 512 + (long)(d - STICK_DEADZONE) * 511 / max(1, 1023 - c - STICK_DEADZONE);
  else       out = 512 + (long)(d + STICK_DEADZONE) * 512 / max(1, c - STICK_DEADZONE);
  return constrain(out, 0, 1023);
}

void centreSticks() {
  for (int i = 0; i < 6; i++) {
    long s = 0;
    for (int k = 0; k < 8; k++) { s += analogRead(stickPins[i]); delay(2); }
    centre[i] = s / 8;
  }
  Serial.println("Sticks centred.");
}

void sendJoystick() {
  Joystick.X(readStick(0));          // rotation
  Joystick.Y(readStick(1));
  Joystick.Zrotate(readStick(2));
  Joystick.Z(readThrottle());        // throttle
  Joystick.sliderLeft(readStick(3)); // translation
  Joystick.sliderRight(readStick(4));
  for (int i = 0; i < NUM_IN && i < 32; i++) Joystick.button(i + 1, in[i].state);
  Joystick.send_now();

  // translation for the future plugin: send only when it changes
  int t[3] = {readStick(3), readStick(4), readStick(5)};
  if (!debug && (abs(t[0] - lastTrn[0]) > 4 || abs(t[1] - lastTrn[1]) > 4 || abs(t[2] - lastTrn[2]) > 4)) {
    Serial.printf("T %d %d %d\n", t[0] - 512, t[1] - 512, t[2] - 512);
    memcpy(lastTrn, t, sizeof(t));
  }
}

void printAnalog() {
  int raw = analogRead(PIN_THROTTLE);
  if (INVERT_THROTTLE) raw = 1023 - raw;
  Serial.printf("THR raw %4d -> %4d | ROT %4d %4d %4d | TRN %4d %4d %4d | MASTER %d ARM %d\n",
    raw, readThrottle(),
    analogRead(PIN_ROT_X), analogRead(PIN_ROT_Y), analogRead(PIN_ROT_Z),
    analogRead(PIN_TRN_X), analogRead(PIN_TRN_Y), analogRead(PIN_TRN_Z),
    master, armed);
}

// ---------------- LED bars ----------------
void write595(const uint8_t *out) {
  if (memcmp(out, lastOut, NUM_595) == 0) return;
  digitalWrite(PIN_595_LATCH, LOW);
  for (int i = NUM_595 - 1; i >= 0; i--) shiftOut(PIN_595_DATA, PIN_595_CLK, MSBFIRST, out[i]);
  digitalWrite(PIN_595_LATCH, HIGH);
  memcpy(lastOut, out, NUM_595);
}

void updateBars(uint32_t now) {
  uint8_t out[NUM_595] = {0};
  if (master) {
    if (now - lastBarMsg > 3000) {          // no PC data: bar 1 follows the throttle
      memset(bars, 0, sizeof(bars));
      bars[0] = (readThrottle() * 10 + 511) / 1023;
    }
    for (int b = 0; b < NUM_BARS; b++)
      for (int s = 0; s < bars[b] && s < 10; s++) {
        int n = b * 10 + s;
        out[n / 8] |= 1 << (n % 8);
      }
  }
  write595(out);
}

void ledSelfTest() {
  // lights segments 1..50 one at a time: check they climb bar by bar, bottom to top
  uint8_t out[NUM_595];
  for (int n = 0; n < NUM_BARS * 10; n++) {
    memset(out, 0, sizeof(out));
    out[n / 8] = 1 << (n % 8);
    write595(out);
    delay(40);
  }
  memset(out, 0, sizeof(out));
  write595(out);
}

// ---------------- serial commands ----------------
void readSerial() {
  while (Serial.available()) {
    char ch = Serial.read();
    if (ch == '\r') continue;
    if (ch != '\n' && rxLen < (int)sizeof(rxBuf) - 1) { rxBuf[rxLen++] = ch; continue; }
    rxBuf[rxLen] = 0;
    handleLine(rxBuf);
    rxLen = 0;
  }
}

void handleLine(char *s) {
  if (!strcmp(s, "d")) { debug = !debug; Serial.println(debug ? "debug ON" : "debug OFF"); return; }
  if (!strcmp(s, "c")) { centreSticks(); return; }
  if (!strcmp(s, "t")) { ledSelfTest(); return; }
  if (s[0] == 'B' && s[1] == ' ') {
    int v[5] = {0};
    sscanf(s + 2, "%d %d %d %d %d", &v[0], &v[1], &v[2], &v[3], &v[4]);
    for (int i = 0; i < NUM_BARS; i++) bars[i] = constrain(v[i], 0, 10);
    lastBarMsg = millis();
    return;
  }
#if USE_LCD
  if (s[0] == 'L' && (s[1] == '1' || s[1] == '2') && s[2] == ' ') {
    char line[17]; snprintf(line, sizeof(line), "%-16s", s + 3);
    lcd.setCursor(0, s[1] - '1'); lcd.print(line);
  }
#endif
}
