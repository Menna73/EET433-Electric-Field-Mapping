// EET433: Arduino UNO version (16 probes -> 2x CD4051B -> 2x buffer -> A0/A1)
// Commands, one per line (Serial Monitor: "Newline", 115200 baud):
//   S      = plates off
//   R      = plates on
//   F<Hz>  = drive frequency (e.g., F2000, F1000, F500)
//
// Keep plate-to-plate water resistance high enough (roughly 500 ohm .. 5 kohm)
// so UNO GPIO pins (D7/D8) don't drop too much of the 5 V or exceed safe current (~20 mA).

const int PLATE_A = 8;               // J3 pin 1 (top plate)
const int PLATE_B = 7;               // J3 pin 2 (bottom plate)
const int INH[2]  = {2, 3};          // INH (pin 6) of muxes. Use -1 if tied to GND
const int SEL[3]  = {4, 5, 6};       // A(pin 11), B(pin 10), C(pin 9) of BOTH muxes
const int ADC_PIN[2] = {A1, A0};     // A1 = MUX1 -> P0..P7, A0 = MUX2 -> P8..P15

// جهد مرجع الـ ADC = الجهد على رجل 5V في الأردوينو (قيسه بالملتيميتر)
// ده مش جهد الألواح تحت الحمل: جهد الألواح بيتكتب في MATLAB (Va, Vb)
const float VREF_MV = 5000.0;
const long CHANNEL_US = 16000L;      // averaging time per mux channel (us)

bool running = true;
long halfUs = 250L;                  // half period of the plate drive (us)
long readUs = 70L;                   // calibrated time to read both ADCs (us)

// PROBE[n] = mux * 8 + channel for grid position n (0..15, top row first).
// هنا الترتيب المباشر زي كودك الأصلي. لو البوردة بتاعتك نفس ترتيب PCB زميلك بالظبط،
// بدّل المصفوفة دي بمصفوفته: {4,3,12,11, 6,0,14,8, 7,1,15,9, 5,2,13,10}
const uint8_t PROBE[16] = {
  0,  1,  2,  3,
  4,  5,  6,  7,
  8,  9, 10, 11,
 12, 13, 14, 15
};

float v[16];  // mV

void plates(int a, int b) {
  // Break-before-make: نفصل اللوح اللي رايح LOW الأول قبل ما نرفع التاني HIGH
  if (!a) digitalWrite(PLATE_A, LOW);
  if (!b) digitalWrite(PLATE_B, LOW);
  if (a)  digitalWrite(PLATE_A, HIGH);
  if (b)  digitalWrite(PLATE_B, HIGH);
}

// بنقرأ الجهد في آخر كل نصف دورة بعد ما المية والـ buffer يستقروا
void half(int a, int b, int sign, long acc[2]) {
  uint32_t t0 = micros();
  plates(a, b);
  while ((long)(micros() - t0) < halfUs - readUs) {}
  for (int m = 0; m < 2; m++) acc[m] += sign * (long)analogRead(ADC_PIN[m]);
  while ((long)(micros() - t0) < halfUs) {}
}

// V = VREF/2 + (V_fwd - V_rev)/2 يلغي الـ electrode offset
// والاتجاهين متساويين في الزمن فالمتوسط = صفر (مفيش تحليل كهربائي)
void scan() {
  float ch[16];
  long npairRaw = CHANNEL_US / (2L * halfUs);
  int npair = (int)constrain(npairRaw, 2L, 32L);

  for (int c = 0; c < 8; c++) {
    for (int k = 0; k < 3; k++) digitalWrite(SEL[k], (c >> k) & 1);
    long diff[2] = {0, 0};  // لازم long (32-bit) عشان متعملش overflow على الـ UNO
    for (int i = 0; i < npair; i++) {
      half(HIGH, LOW,  1, diff);
      half(LOW, HIGH, -1, diff);
    }
    for (int m = 0; m < 2; m++) {
      ch[m * 8 + c] = VREF_MV / 2.0f + (diff[m] / (2.0f * npair)) * (VREF_MV / 1023.0f);
    }
  }
  plates(LOW, LOW);
  for (int n = 0; n < 16; n++) v[n] = ch[PROBE[n]];
}

// من 10 Hz لحد أسرع تردد يسيب هامش 20 us استقرار قبل القراءة
void setFreq(long hz) {
  long target = 500000L / (hz > 10L ? hz : 10L);
  halfUs = constrain(target, readUs + 20L, 50000L);
}

void status() {
  Serial.print("I,");
  Serial.print(running ? 1 : 0);
  Serial.print(",");
  Serial.println(500000L / halfUs);
}

void commands() {
  static char buf[12];
  static int len = 0;
  while (Serial.available()) {
    char c = Serial.read();
    if (c != '\n' && c != '\r') {
      if (len < (int)sizeof(buf) - 1) buf[len++] = c;
      continue;
    }
    if (len == 0) continue;
    buf[len] = 0;
    len = 0;
    char k = toupper(buf[0]);
    if (k == 'S') {
      running = false;
      plates(LOW, LOW);
    }
    if (k == 'R') running = true;
    if (k == 'F') setFreq(atol(buf + 1));
    status();
  }
}

void setup() {
  Serial.begin(115200);
  pinMode(PLATE_A, OUTPUT);
  pinMode(PLATE_B, OUTPUT);
  plates(LOW, LOW);

  for (int k = 0; k < 3; k++) pinMode(SEL[k], OUTPUT);
  for (int m = 0; m < 2; m++) {
    if (INH[m] >= 0) {
      pinMode(INH[m], OUTPUT);
      digitalWrite(INH[m], LOW);  // LOW = enabled
    }
  }

  // تسريع الـ ADC على UNO: prescaler = 32 (500 kHz) -> قراءة واحدة تقريباً ~30 us
  // ده ضروري عشان نلحق نقرأ A0 و A1 ولسه فيه ~180 us استقرار عند 2000 Hz
  ADCSRA = (ADCSRA & ~0x07) | (1 << ADPS2) | (1 << ADPS0);

  // معايرة زمن القراءة الفعلي للـ ADCين مع بعض
  for (int m = 0; m < 2; m++) analogRead(ADC_PIN[m]);
  uint32_t t0 = micros();
  for (int i = 0; i < 16; i++)
    for (int m = 0; m < 2; m++) analogRead(ADC_PIN[m]);
  readUs = (long)((micros() - t0) / 16) + 10;

  setFreq(2000);

  // التحقق إن مصفوفة PROBE[] فيها الأرقام 0..15 كل رقم مرة واحدة بالظبط
  uint32_t used = 0;
  for (int n = 0; n < 16; n++)
    if (PROBE[n] < 16) used |= 1UL << PROBE[n];
  while (used != 0xFFFF) {
    Serial.println("PROBE[] map error: every value 0..15 must appear once");
    delay(1000);
  }
  status();
}

void loop() {
  commands();
  if (!running) {
    static uint32_t last = 0;
    if (millis() - last >= 500) {
      last = millis();
      status();
    }
    delay(10);
    return;
  }

  scan();

  Serial.println("Probe voltages in mV (top row first)");
  for (int n = 0; n < 16; n++) {
    char num[10];
    dtostrf(v[n], 6, 0, num);
    Serial.print(num);
    if (n % 4 == 3) Serial.println();
  }
  status();  // قبل سطر D عشان MATLAB بيتجاهله وياخد D بس
  Serial.print("D");
  for (int n = 0; n < 16; n++) {
    long rounded = (v[n] >= 0) ? (long)(v[n] + 0.5f) : (long)(v[n] - 0.5f);
    Serial.print(",");
    Serial.print(rounded);
  }
  Serial.println();
  delay(250);
}
