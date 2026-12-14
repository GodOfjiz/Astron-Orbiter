#include <Bounce.h>

// Paste your video link here (typed with a US keyboard layout)
// Change for offline video
// const char VIDEO_URL[] = "\"C:\\Videos\\moonlanding.mp4\"";
const char VIDEO_URL[] = "https://PUT-YOUR-VIDEO-LINK-HERE";
const uint8_t VIDEO_PIN = 0;             // Blue 1

struct Btn {
  uint8_t pin;
  uint16_t key;
  uint16_t modifier;   // 0 = none
  uint16_t holdMs;     // how long the key is held per push
};

const Btn buttons[] = {
  {1,  KEY_Z,        0,                250}, // Blue 2: zoom in
  {2,  KEY_X,        0,                250}, // Blue 3: zoom out
  {3,  KEYPAD_PLUS,  MODIFIERKEY_CTRL, 250}, // Blue 4: thruster increase
  {4,  KEYPAD_MINUS, MODIFIERKEY_CTRL, 250}, // Blue 5: thruster decrease
  {10, KEY_F9,       0,                60},  // Yellow 1: view stars
  {11, KEY_F9,       MODIFIERKEY_ALT,  60},  // Yellow 2: view planet box
  {12, KEYPAD_5,     0,                60},  // Red 1: Numpad 5
  {24, KEYPAD_5,     0,                60}   // Red 2: Numpad 5
};
const int NUM_BTNS = sizeof(buttons) / sizeof(buttons[0]);
Bounce* debouncers[NUM_BTNS];
Bounce videoBtn = Bounce(VIDEO_PIN, 20);

// Joystick pins
const int J1_X = A0, J1_Y = A1, J2_X = A2, J2_Y = A3;

// Flip these if a direction is backwards
const bool INVERT_J1_X = false;
const bool INVERT_J1_Y = false;
const bool INVERT_J2_X = false;
const bool INVERT_J2_Y = false;

const int LOW_T = 300, HIGH_T = 724;   // stick thresholds (0-1023)

int lookX = 0, lookY = 0;              // joystick 1 state: -1, 0, +1
int steerX = 0, steerY = 0;            // joystick 2 state
bool altHeld = false;

int readAxis(int pin, bool invert) {
  int v = analogRead(pin);
  return invert ? 1023 - v : v;
}

int direction(int value) {
  return (value < LOW_T) ? -1 : (value > HIGH_T) ? 1 : 0;
}

// Joystick 1: Alt + arrow keys (look around)
void updateLook(int nx, int ny) {
  if (nx == lookX && ny == lookY) return;

  Keyboard.release(KEY_LEFT);
  Keyboard.release(KEY_RIGHT);
  Keyboard.release(KEY_UP);
  Keyboard.release(KEY_DOWN);

  if (nx != 0 || ny != 0) {
    if (!altHeld) { Keyboard.press(MODIFIERKEY_ALT); altHeld = true; }
    if (nx == -1) Keyboard.press(KEY_LEFT);
    if (nx == 1)  Keyboard.press(KEY_RIGHT);
    if (ny == -1) Keyboard.press(KEY_UP);
    if (ny == 1)  Keyboard.press(KEY_DOWN);
  } else if (altHeld) {
    Keyboard.release(MODIFIERKEY_ALT);
    altHeld = false;
  }
  lookX = nx;
  lookY = ny;
}

// Joystick 2: hold lowKey or highKey while pushed
void axisToKeys(int newState, uint16_t lowKey, uint16_t highKey, int &state) {
  if (newState == state) return;
  if (state == -1) Keyboard.release(lowKey);
  if (state == 1)  Keyboard.release(highKey);
  if (newState == -1) Keyboard.press(lowKey);
  if (newState == 1)  Keyboard.press(highKey);
  state = newState;
}

// Let go of all stick keys so they can't mix with a button's keys.
// The loop presses them again afterwards if the sticks are still pushed.
void releaseStickKeys() {
  updateLook(0, 0);
  axisToKeys(0, KEYPAD_1, KEYPAD_3, steerX);
  axisToKeys(0, KEYPAD_8, KEYPAD_2, steerY);
}

void tapKey(const Btn &b) {
  releaseStickKeys();
  if (b.modifier) Keyboard.press(b.modifier);
  Keyboard.press(b.key);
  delay(b.holdMs);
  Keyboard.release(b.key);
  if (b.modifier) Keyboard.release(b.modifier);
}

// Blue 1: open the Moon landing video (Windows: Win+R, link, Enter)
void openVideo() {
  releaseStickKeys();
  Keyboard.press(MODIFIERKEY_GUI);
  Keyboard.press(KEY_R);
  delay(60);
  Keyboard.release(KEY_R);
  Keyboard.release(MODIFIERKEY_GUI);
  delay(600);                          // wait for the Run box
  Keyboard.print(VIDEO_URL);
  delay(100);
  Keyboard.press(KEY_ENTER);
  delay(60);
  Keyboard.release(KEY_ENTER);
}

void setup() {
  pinMode(VIDEO_PIN, INPUT_PULLUP);
  for (int i = 0; i < NUM_BTNS; i++) {
    pinMode(buttons[i].pin, INPUT_PULLUP);
    debouncers[i] = new Bounce(buttons[i].pin, 20);
  }
  delay(100);
  videoBtn.update();                                          // ignore start-up state
  for (int i = 0; i < NUM_BTNS; i++) debouncers[i]->update();
}

void loop() {
  // Blue 1: open the video only when pushed in
  if (videoBtn.update() && videoBtn.fallingEdge()) {
    openVideo();
  }

  // Other latching buttons: one key pulse on every change, in or out
  for (int i = 0; i < NUM_BTNS; i++) {
    if (debouncers[i]->update()) {
      tapKey(buttons[i]);
    }
  }

  // Joystick 2: Numpad 1 / 3 (X) and Numpad 8 / 2 (Y)
  int sx = direction(readAxis(J2_X, INVERT_J2_X));
  int sy = direction(readAxis(J2_Y, INVERT_J2_Y));

  // Joystick 1: look around, paused while joystick 2 is pushed
  if (sx != 0 || sy != 0) {
    updateLook(0, 0);
  } else {
    updateLook(direction(readAxis(J1_X, INVERT_J1_X)),
               direction(readAxis(J1_Y, INVERT_J1_Y)));
  }

  axisToKeys(sx, KEYPAD_1, KEYPAD_3, steerX);
  axisToKeys(sy, KEYPAD_8, KEYPAD_2, steerY);

  delay(5);
}
