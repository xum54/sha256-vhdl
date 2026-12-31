# Hardware setup

## FPGA

The default configuration targets a 50 MHz clock. In Quartus Prime, select the exact FPGA device and VHDL-2008. Set the top-level entity to `sha256_uart_top`. Quartus analyzes the synthesis sources in the following order.

1. [sha256_pkg.vhd](../rtl/sha256_pkg.vhd)
2. [sha256_core.vhd](../rtl/sha256_core.vhd)
3. [sha256_stream.vhd](../rtl/sha256_stream.vhd)
4. [uart_8n1.vhd](../rtl/uart_8n1.vhd)
5. [sha256_uart_top.vhd](../rtl/sha256_uart_top.vhd)

Add [clock.sdc](../constraints/clock.sdc) for the 20 ns clock target. Assign physical pins and I/O standards using the board schematic. The SDC covers the clock only. Review the asynchronous UART input, check unconstrained paths and verify setup and hold after fitting. Program the generated SOF with Quartus Programmer.

| FPGA signal | Direction at FPGA | Board connection |
| --- | --- | --- |
| `clk_50` | Input | 50 MHz oscillator |
| `uart_rx` | Input | ESP32 GPIO17 / TX2 |
| `uart_tx` | Output | ESP32 GPIO16 / RX2 |
| Ground | Common reference | ESP32 GND |

Use compatible 3.3 V UART levels and a shared ground. Confirm that the ESP32 module exposes both GPIOs without conflicts with PSRAM. The FPGA initializes a 16-stage shift register at configuration to release the internal reset after 16 clocks. It waits for a request before transmitting.

## ESP32

The [Arduino sketch](../firmware/esp32_bridge/esp32_bridge.ino) targets a classic ESP32 with two serial interfaces. Arduino IDE uses the Espressif ESP32 board package. The [PlatformIO configuration](../platformio.ini) provides an alternative build for the generic ESP32 development board.

```sh
pio run
pio run -t upload
pio device monitor -b 115200
```

Both links use 115200 baud, 8 data bits, no parity and one stop bit. On startup, the bridge runs four examples at three-second intervals. A manual command cancels the remaining examples. The Python verifier uses the local help command to stop this sequence before testing.

## Console

Terminate each command with CR, LF or CRLF. Wait for a response before sending another request.

| Input | Action |
| --- | --- |
| `1 abc` | Hash three ASCII bytes once |
| `10 Hello World` | Hash the message ten times, including the space |
| `1` | Hash the empty message |
| `2:00ff0a` | Hash three binary bytes twice |
| `?` | Check the USB connection to the ESP32 |
| `D` | Replay the four examples |

The first space separates the count from the text. Additional spaces are data. Hex mode accepts pairs of digits without separators. The bridge echoes submitted data to the console. Use public test messages.

## Diagnostics

- **No response to `?`** — check the USB port, baud rate and firmware upload.
- **No FPGA reply** — check the common ground, TX/RX directions, oscillator and active FPGA image. The sent message confirms local UART transmission only.
- **Port busy** — only one application can own the serial port during verification.
- **Unexpected result** — check whitespace, character encoding and the use of raw digest bytes between passes.

## Hardware verification results

A hardware run sent the [100 test vectors](../verification/vectors.csv) through the ESP32 bridge to the FPGA at 115200 baud. For each request, the host compared the final 256-bit digest with a Python `hashlib` calculation using the same message and iteration count.

| Metric | Result |
| --- | ---: |
| Final digests matched | 100 of 100 |
| Digest mismatches | 0 |
| Protocol or communication errors reported | 0 |
| Distinct iteration counts | 100, spanning 1–200 |
| Total SHA-256 passes | 9,879 |
| Message lengths | 1–257 bytes |
| Messages requiring multiple padded blocks | 27 |

The suite includes messages of 55 and 56 bytes, where the padding first requires a second block, and 63, 64 and 65 bytes, where the input crosses a block boundary.

### Console summary

```text
PASS=100 FAIL=0 ERROR=0 | results.csv
```

The console log records one verdict per request. The iteration total and length statistics come from the corresponding vectors. The run checks final digests only. It does not measure throughput or establish timing closure.

[Run the hardware suite](../README.md#hardware-verification)
