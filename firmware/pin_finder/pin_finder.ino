// Pin finder - Teensy 4.1. Reads EVERY edge pin (0-41) with the internal
// pull-up and reports changes, so the wiring of the panel can be mapped:
//   D <pin> <0|1>     digital pin changed (1 = closed to GND)
//   A <pin> <value>   analog-capable pin moved more than 40 counts (0..1023)
//   SNAP ...          all analog values, every 5 s
// Nothing is driven: every pin is an input. USB Type: Serial.
const uint8_t ANALOG_PINS[] = {14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 38, 39, 40, 41};
bool isAnalog[42];
int lastA[42];
bool lastD[42], rawD[42];
uint32_t tD[42];
void header();

void snap() {
  Serial.print("SNAP");
  for (uint8_t p : ANALOG_PINS) { Serial.print(' '); Serial.print(p); Serial.print('='); Serial.print(analogRead(p)); }
  Serial.println();
}

void setup() {
  Serial.begin(115200);
  analogReadResolution(10);
  analogReadAveraging(8);
  for (uint8_t p : ANALOG_PINS) isAnalog[p] = true;
  for (int p = 0; p <= 41; p++) pinMode(p, INPUT_PULLUP);
  pinMode(13, INPUT);   // pin 13 has the on-board LED: a pull-up makes it glow (and it is reserved for the LED bars)
  delay(50);
  for (int p = 0; p <= 41; p++) {
    if (isAnalog[p]) lastA[p] = analogRead(p);
    else lastD[p] = rawD[p] = (digitalRead(p) == LOW);
  }
  header();
}

void header() {                     // name + current state (also sent on request "?")
  Serial.println("PINFINDER 1");
  Serial.print("START closed digital pins:");
  for (int p = 0; p <= 41; p++) if (!isAnalog[p] && lastD[p]) { Serial.print(' '); Serial.print(p); }
  Serial.println();
  snap();
}

void loop() {
  uint32_t now = millis();
  for (int p = 0; p <= 41; p++) {
    if (isAnalog[p]) {
      int v = analogRead(p);
      if (abs(v - lastA[p]) > 40) { lastA[p] = v; Serial.print("A "); Serial.print(p); Serial.print(' '); Serial.println(v); }
    } else {
      bool r = (digitalRead(p) == LOW);
      if (r != rawD[p]) { rawD[p] = r; tD[p] = now; }
      if (r != lastD[p] && now - tD[p] >= 20) { lastD[p] = r; Serial.print("D "); Serial.print(p); Serial.print(' '); Serial.println(r ? 1 : 0); }
    }
  }
  static uint32_t tS = 0;
  if (now - tS >= 5000) { tS = now; snap(); }
  while (Serial.available()) { if (Serial.read() == '?') header(); }
}
