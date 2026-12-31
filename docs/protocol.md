# FPGA serial protocol

The ESP32 converts console commands to binary frames. A host with a compatible UART can also send frames directly to the FPGA. The Python console verifier expects the ESP32 bridge.

The link is idle high at 115200 baud, 8N1. Each UART byte travels least significant bit first. Multi-byte integer fields use big-endian byte order. The receiver accepts one request at a time.

## Request

| Byte offset | Size | Field |
| --- | ---: | --- |
| 0 | 2 | Sync bytes `A5 5A` |
| 2 | 4 | Unsigned iteration count, minimum 1 |
| 6 | 2 | Message length L in bytes |
| 8 | L | Raw message, without SHA-256 padding |
| 8 + L | 2 | CRC over count, length and message |

## Response

| Byte offset | Size | Field |
| --- | ---: | --- |
| 0 | 2 | Sync bytes `5A A5` |
| 2 | 1 | Status |
| 3 | 32 | Final digest in SHA-256 byte order |
| 35 | 2 | CRC over status and digest |

Status `00` indicates success, `01` a request CRC mismatch and `02` a zero iteration count. Error frames carry a zero-filled digest. A framing error or a 100 ms receive gap discards an incomplete request. The controller ignores new requests while computing or preparing the reply.

Both frames use CRC-16/CCITT-FALSE with polynomial `0x1021`, initial value `0xFFFF`, no reflection and final XOR `0x0000`. The CRC excludes the sync bytes and the CRC field itself. It detects transmission errors and provides no authentication.

## Example exchange

The command `2 abc` generates a 13-byte request.

```text
A5 5A  00 00 00 02  00 03  61 62 63  95 38
```

The FPGA returns a 37-byte response. The last two bytes are the CRC.

```text
5A A5 00
4F 8B 42 C2 2D D3 72 9B 51 9B A6 F6 8D 2D A7 CC
5B 2D 60 6D 05 DA ED 5A D5 12 8C C0 3E 6C 63 58
96 F5
```
