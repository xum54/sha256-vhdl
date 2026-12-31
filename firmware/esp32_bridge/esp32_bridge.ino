// Arduino-ESP32, classic ESP32. Serial Monitor: 115200, CR, LF or CR+LF.
// "10 abc" hashes the three bytes abc ten times. "2:00FF" sends binary.
// The FPGA does all hashing. Only one request can be in flight.
#include <Arduino.h>

static constexpr int FPGA_RX = 16;  // ESP32 input from FPGA uart_tx
static constexpr int FPGA_TX = 17;  // ESP32 output to FPGA uart_rx
static constexpr uint32_t BAUD = 115200;
static constexpr size_t MAX_BYTES = 65535;
static uint8_t *payload;
static size_t used = 0;
static uint32_t iterations = 0;
static char mode = 0; // 0 = count, space = raw text, colon = hexadecimal
static int highNibble = -1;
static bool invalid = false;
static bool hasDigits = false;

static uint16_t crc16(uint16_t crc, const uint8_t *data, size_t len) {
  while (len--) {
    crc ^= uint16_t(*data++) << 8;
    for (int i = 0; i < 8; ++i)
      crc = (crc & 0x8000) ? (crc << 1) ^ 0x1021 : crc << 1;
  }
  return crc;
}

static bool getReply(uint32_t timeoutMs, uint8_t *body) {
  // Find the response prefix, then receive status, 32 bytes and CRC.
  uint32_t started = millis();
  size_t n = 0;
  uint32_t received = 0;
  while (uint32_t(millis() - started) < timeoutMs) {
    int c = Serial2.read();
    if (c < 0) {
      delay(1);
      continue;
    }
    ++received;
    if (n == 0) {
      if (c == 0x5A) n = 1;
    } else if (n == 1) {
      n = (c == 0xA5) ? 2 : (c == 0x5A ? 1 : 0);
    } else {
      body[n - 2] = uint8_t(c);
      if (++n == 37) return true;
    }
  }
  if (received == 0) {
    Serial.println("ERROR: no FPGA reply. Check GPIO17 -> uart_rx, uart_tx -> GPIO16 and GND.");
  } else {
    Serial.printf("ERROR: received %lu bytes without a complete frame. Check the FPGA image and baud rate.\n",
                  (unsigned long)received);
  }
  return false;
}

static void runRequest(const uint8_t *data, size_t len, uint32_t count) {
  Serial.println("[TX] GPIO17 sending request...");
  uint8_t header[] = {
    0xA5, 0x5A, uint8_t(count >> 24), uint8_t(count >> 16),
    uint8_t(count >> 8), uint8_t(count), uint8_t(len >> 8), uint8_t(len)
  };
  uint16_t crc = crc16(0xFFFF, header + 2, 6);
  crc = crc16(crc, data, len);
  uint8_t tail[] = {uint8_t(crc >> 8), uint8_t(crc)};
  while (Serial2.available()) Serial2.read();
  if (Serial2.write(header, sizeof(header)) != sizeof(header) ||
      (len && Serial2.write(data, len) != len) ||
      Serial2.write(tail, sizeof(tail)) != sizeof(tail)) {
    Serial.println("ERROR: UART write failed");
    return;
  }
  Serial2.flush(); // wait for last request bit before timing the reply
  Serial.print("MESSAGE = ");
  if (!len) Serial.print("(empty)");
  else if (mode == ':') {
    Serial.print("0x");
    for (size_t i = 0; i < len; ++i) Serial.printf("%02X", unsigned(data[i]));
  } else {
    Serial.write(data, len);
  }
  Serial.printf("\r\nITERATIONS = %lu\r\n", (unsigned long)count);
  Serial.println("SENT TO FPGA");
  Serial.println("Waiting for FPGA reply...");

  // 125 clocks per additional hash at 50 MHz. Allow 4 us each plus 1 s.
  const uint32_t limit = 1000u + uint32_t((uint64_t(count) * 4 + 999) / 1000);
  uint8_t body[35];
  if (!getReply(limit, body)) return;
  Serial.println("[RX] GPIO16 received 37-byte frame");
  if (crc16(0xFFFF, body, 33) != ((uint16_t(body[33]) << 8) | body[34])) {
    Serial.println("ERROR: reply CRC mismatch");
    return;
  }
  if (body[0] != 0) {
    Serial.printf("ERROR: FPGA status %u\n", unsigned(body[0]));
    return;
  }
  const char hex[] = "0123456789abcdef";
  char out[65];
  for (int i = 0; i < 32; ++i) {
    out[2*i] = hex[body[i+1] >> 4];
    out[2*i+1] = hex[body[i+1] & 15];
  }
  out[64] = 0;
  Serial.print("SHA-256 = ");
  Serial.println(out);
}

static int hexValue(int c) {
  if (c >= '0' && c <= '9') return c - '0';
  if (c >= 'a' && c <= 'f') return c - 'a' + 10;
  if (c >= 'A' && c <= 'F') return c - 'A' + 10;
  return -1;
}

static void consume(int c) {
  if (c == '\r' || c == '\n') {
    if (invalid || highNibble >= 0 || (iterations == 0 && (mode || hasDigits))) {
      Serial.println("ERROR: use N text or N:hex, N=1..4294967295, max 65535 bytes");
    } else if (iterations) {
      runRequest(payload, used, iterations);
    }
    iterations = 0;
    used = 0;
    highNibble = -1;
    mode = 0;
    invalid = false;
    hasDigits = false;
    return;
  }
  if (invalid) return;
  if (!mode) {
    if (c == ' ' || c == ':') {
      mode = char(c);
    } else if (c >= '0' && c <= '9') {
      hasDigits = true;
      uint32_t digit = c - '0';
      if (iterations > (UINT32_MAX - digit) / 10) invalid = true;
      else iterations = iterations * 10 + digit;
    } else {
      invalid = true;
    }
    return;
  }
  if (used >= MAX_BYTES) {
    invalid = true;
    return;
  }
  if (mode == ' ') {
    payload[used++] = uint8_t(c);
  } else {
    int nibble = hexValue(c);
    if (nibble < 0) invalid = true;
    else if (highNibble < 0) highNibble = nibble;
    else {
      payload[used++] = uint8_t((highNibble << 4) | nibble);
      highNibble = -1;
    }
  }
}

void setup() {
  Serial.begin(BAUD);
  Serial2.begin(BAUD, SERIAL_8N1, FPGA_RX, FPGA_TX);
  payload = static_cast<uint8_t *>(malloc(MAX_BYTES));
  if (!payload) {
    Serial.println("ERROR: insufficient RAM");
    while (true) delay(1000);
  }
  delay(150); // allow a partial frame from a previous session to expire
  Serial.println("ESP32 SHA-256 BRIDGE | 4 examples, then manual | D = repeat | ? = help");
}

void loop() {
  static const char *const demo[] = {"1 abc", "1 hello", "2 abc", "10 Hello World"};
  static const size_t total = sizeof(demo) / sizeof(demo[0]);
  static size_t next = 0;
  static bool pending = false;
  static uint32_t last = millis();
  int c = Serial.read();
  if (c >= 0) {
    const bool end = c == '\r' || c == '\n';
    if (!pending && end) return;
    next = total; // A manual command cancels any remaining demo requests.
    if (!pending && (c == 'D' || c == 'd')) {
      next = 0;
      Serial.println("Demo restarting in 3 seconds");
    } else if (!pending && c == '?') {
      Serial.println("PC -> ESP32 OK | Send: 1 hello | 2 abc | 10 Hello World | D = repeat demo");
    } else {
      if (!pending) Serial.println("[USB] command input detected");
      pending = !end;
      consume(c);
    }
    last = millis();
  } else if (next < total && millis()-last >= 3000) {
    Serial.print("AUTO ");
    const char *cmd = demo[next++];
    Serial.println(cmd);
    while (*cmd) consume(*cmd++);
    consume('\n');
    if (next == total) Serial.println("READY | Send N message or D to repeat");
    last = millis();
  } else if (pending && millis()-last >= 5000) {
    Serial.println("Input pending: send CR or LF");
    last = millis();
  } else delay(1);
}
