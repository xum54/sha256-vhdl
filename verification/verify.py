#!/usr/bin/env python3
"""Validate known answers or compare FPGA results through the ESP32 bridge."""

import argparse
import csv
import hashlib
from pathlib import Path
import re
import time

VECTORS = Path(__file__).with_name("vectors.csv")


def reference(iterations, message):
    value = message.encode("ascii")
    for _ in range(iterations):
        value = hashlib.sha256(value).digest()
    return value.hex()


def read_vectors():
    cases = []
    with VECTORS.open(encoding="ascii", newline="") as source:
        for index, row in enumerate(csv.DictReader(source), start=1):
            count = int(row["iterations"])
            message = row["message"]
            if int(row["id"]) != index or not 1 <= count <= 200:
                raise ValueError(f"Invalid vector at index {index}")
            digest = reference(count, message)
            if digest != row["expected_sha256"]:
                raise ValueError(f"Reference mismatch in case {index}")
            cases.append((count, message, digest))
    if len(cases) != 100 or len({m for _, m, _ in cases}) != 100:
        raise ValueError("Expected 100 distinct messages")
    if len({n for n, _, _ in cases}) != 100:
        raise ValueError("Expected 100 distinct iteration counts")
    return cases


def lines_until(port, seconds):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        line = port.readline()
        if line:
            yield line.decode("ascii", errors="replace").rstrip("\r\n")


def connect(port):
    # Opening USB serial can reboot a classic ESP32. '?' also stops its demo.
    time.sleep(2)
    port.reset_input_buffer()
    for _ in range(3):
        port.write(b"\n?\n")
        for line in lines_until(port, 2):
            if "PC -> ESP32 OK" in line:
                return
    raise RuntimeError("No ESP32 handshake. Check port, 115200 baud and bridge firmware.")


def request(port, n, message):
    port.write(f"{n} {message}\n".encode("ascii"))
    echoed = count = None
    for line in lines_until(port, 4):
        if line.startswith("MESSAGE = "):
            echoed = line[10:]
        elif line.startswith("ITERATIONS = "):
            count = line[13:]
        elif line.startswith("ERROR"):
            return "", line
        elif line.startswith("SHA-256 = "):
            if echoed != message or count != str(n):
                return "", "Message or iteration echo mismatch"
            return line[10:].lower(), ""
    return "", "Timeout"


def check(port, cases, output):
    passed = errors = 0
    with output.open("w", newline="", encoding="utf-8") as report:
        writer = csv.writer(report)
        writer.writerow(["id", "iterations", "message", "expected", "actual", "status", "error"])
        for index, (count, message, expected) in enumerate(cases, start=1):
            actual, error = request(port, count, message)
            if not error and not re.fullmatch("[0-9a-f]{64}", actual):
                error = "Invalid digest format"
            status = "ERROR" if error else "PASS" if actual == expected else "FAIL"
            passed += status == "PASS"
            errors += status == "ERROR"
            writer.writerow([index, count, message, expected, actual, status, error])
            report.flush()
            print(f"[{index:03}/{len(cases)}] {status} N={count:3} {error}", flush=True)
    failed = len(cases) - passed - errors
    print(f"PASS={passed} FAIL={failed} ERROR={errors} | {output}")
    return 0 if passed == len(cases) else 1


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--port", help="USB serial port of the ESP32")
    mode.add_argument("--reference", action="store_true", help="Validate the CSV offline")
    parser.add_argument("--out", type=Path, default=Path("results.csv"),
                        help="Hardware report path (overwritten)")
    args = parser.parse_args()
    try:
        cases = read_vectors()
    except (OSError, ValueError, KeyError, csv.Error) as exc:
        parser.error(str(exc))
    if args.reference:
        print(f"Verified {len(cases)} reference digests with hashlib")
        return 0
    if args.out.resolve() == VECTORS.resolve():
        parser.error("The report cannot replace the reference vectors")
    try:
        import serial
    except ImportError:
        parser.error("Hardware verification requires pyserial")
    try:
        with serial.Serial(args.port, 115200, timeout=0.25, write_timeout=2) as port:
            connect(port)
            return check(port, cases, args.out)
    except (OSError, RuntimeError) as exc:
        parser.error(str(exc))


if __name__ == "__main__":
    raise SystemExit(main())
