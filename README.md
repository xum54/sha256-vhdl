# SHA-256 on FPGA
[![Verification](https://github.com/xum54/sha256-vhdl/actions/workflows/checks.yml/badge.svg)](https://github.com/xum54/sha256-vhdl/actions/workflows/checks.yml)
![VHDL](https://img.shields.io/badge/VHDL-2008-blue)
![FPGA](https://img.shields.io/badge/FPGA-Cyclone%20IV-purple)
![Hardware Verification](https://img.shields.io/badge/Hardware%20Verification-100%2F100-brightgreen)
[![License](https://img.shields.io/badge/License-MIT-yellow)](LICENSE)

A VHDL-2008 SHA-256 engine with a UART interface for single and repeated hashing. The FPGA handles padding, block chaining and every hash iteration. An ESP32 bridges a USB serial console to the FPGA. A Python verifier compares the returned digests with `hashlib`.

[Simulation](#simulation) · [Hardware setup](docs/hardware.md) · [UART protocol](docs/protocol.md) · [Test vectors](verification/vectors.csv)

**Hardware verification · 100/100 passed.** The FPGA returned the expected final digest for all 100 messages across 9,879 SHA-256 passes. The verifier reported zero digest mismatches and zero communication errors. [View the hardware run](docs/hardware.md#hardware-verification-results).

## Example

The command `2 abc` hashes the bytes `61 62 63` once, then hashes the **32 raw digest bytes** a second time. The final result appears on the serial console.

```text
MESSAGE = abc
ITERATIONS = 2
SENT TO FPGA
Waiting for FPGA reply...
[RX] GPIO16 received 37-byte frame
SHA-256 = 4f8b42c22dd3729b519ba6f68d2da7cc5b2d606d05daed5ad5128cc03e6c6358
```

The same operation in Python takes two calls to SHA-256. Hexadecimal conversion occurs only after the last pass.

```python
from hashlib import sha256

digest = b"abc"
for _ in range(2):
    digest = sha256(digest).digest()
print(digest.hex())
```

## Architecture

```mermaid
flowchart LR
    PC[Terminal or Python] <-->|USB serial| ESP[ESP32]
    ESP <-->|115200 baud| UART
    subgraph FPGA
        UART[UART RX and TX] <--> CTRL[Frame and iteration control]
        CTRL -->|Message bytes| PAD[Padding and block assembly]
        PAD -->|512 bits| CORE[SHA-256 compression]
        CORE -->|256 bits| CTRL
        CTRL -->|Next pass| PAD
    end
```

| Parameter | Implementation |
| --- | --- |
| FPGA top level | [`sha256_uart_top`](rtl/sha256_uart_top.vhd) |
| Clock target | 50 MHz, single clock domain |
| Serial link | 115200 baud, 8N1, CRC-16/CCITT-FALSE |
| Message length | 0–65,535 bytes per UART request |
| Iteration count | 1–4,294,967,295, including the first hash |
| Compression | One round per clock, 64 rounds per block |
| Message schedule | Sliding window of 16 × 32-bit words |

The [compression core](rtl/sha256_core.vhd) captures a padded block on clock edge N, executes rounds 0–63 on the next 64 edges, and adds the working state to the saved chaining value on N+65. The [stream wrapper](rtl/sha256_stream.vhd) appends the padding and 64-bit big-endian length. It can process long messages with a single block buffer.

At 50 MHz, each additional 32-byte hash takes 125 cycles, or 2.5 µs. A 37-byte response alone takes about 3.21 ms on the serial link. For short requests, UART transfer time dominates. These are cycle and wire-time calculations. Achievable clock frequency depends on the fitted device.

## Simulation

Run from the repository root with GNU Make, GHDL and Python 3. The offline tests use the Python standard library and require no board.

```sh
make test
make synth
```

| Target | Coverage |
| --- | --- |
| `make core` | Padded `abc`, exact latency, busy requests, reset and restart |
| `make stream` | 290 byte-stream cases, including padding boundaries, multiblock messages and backpressure |
| `make uart` | 10 full request/response cases at 115200 baud, including malformed CRC, zero count and recovery |
| `make reference` | Recompute 100 expected digests with Python and validate the CSV |
| `make synth` | Run GHDL synthesis on the UART top level and write `build/netlist.vhd` |

The [GitHub Actions workflow](.github/workflows/checks.yml) runs the offline tests and builds the ESP32 firmware. Device fitting and live serial verification run separately.

## Hardware verification

The [setup guide](docs/hardware.md) covers Quartus compilation, pin assignments, ESP32 upload and serial commands. The FPGA exposes only `clk_50`, `uart_rx` and `uart_tx`.

With the bridge running and the serial monitor closed, install pySerial and select the port reported by the operating system. The following commands use Bash.

```sh
python3 -m venv .venv
. .venv/bin/activate
python -m pip install -r verification/requirements.txt
python -m serial.tools.list_ports
read -r -p "ESP32 serial port: " PORT
python verification/verify.py --port "$PORT" --out results.csv
```

The [verifier](verification/verify.py) sends 100 distinct messages with 100 distinct iteration counts spanning 1–200. It checks the echoed message, count and digest. The report separates digest mismatches (`FAIL`) from transport or format errors (`ERROR`). A complete match returns exit code zero.

[`verification/vectors.csv`](verification/vectors.csv) contains reproducible reference values. Each hardware run writes its own local report. The default `results.csv` is excluded from version control.

## Design references

- [NIST FIPS 180-4, Secure Hash Standard](https://doi.org/10.6028/NIST.FIPS.180-4) — SHA-256 operations, constants, padding and compression.
- [Python hashlib](https://docs.python.org/3/library/hashlib.html) — independent digest calculation.

## License

This project is licensed under the [MIT License](LICENSE).
