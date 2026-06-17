#!/usr/bin/env python3
"""Analyze Canon LBP-1120 USBPcap captures made with the Windows XP driver.

The script uses only the Python standard library. It reconstructs the bulk OUT
CAPT stream, records bulk IN replies, and prints the job command sequence.
"""

from __future__ import annotations

import argparse
import collections
import dataclasses
import pathlib
import struct
from typing import Iterable


@dataclasses.dataclass
class Record:
    index: int
    timestamp: float
    info: int
    device: int
    endpoint: int
    transfer: int
    payload: bytes


@dataclasses.dataclass
class Command:
    offset: int
    timestamp: float
    code: int
    data: bytes

    @property
    def name(self) -> str:
        return COMMAND_NAMES.get(self.code, "UNKNOWN")


COMMAND_NAMES = {
    0xA0A0: "NOP",
    0xA0A1: "CHK_JOB_STATUS",
    0xA0A2: "JOB_BEGIN",
    0xA1A0: "IEEE_IDENT",
    0xA1A1: "IDENT",
    0xA2A0: "START_0",
    0xC0A0: "PRINT_DATA",
    0xC0A4: "PRINT_DATA_END",
    0xD0A0: "SET_PAGE",
    0xD0A1: "SET_PARAM_1",
    0xD0A2: "SET_PARAM_2",
    0xE0A0: "CHECK_STATUS",
    0xE0A2: "START_2",
    0xE0A4: "START_3",
    0xE0A5: "UPLOAD_2",
    0xE0A9: "JOB_END",
}


def read_capture(path: pathlib.Path) -> list[Record]:
    data = path.read_bytes()
    if data[:4] != b"\xd4\xc3\xb2\xa1":
        raise ValueError(f"{path}: expected little-endian pcap")
    records: list[Record] = []
    offset = 24
    index = 0
    while offset + 16 <= len(data):
        sec, usec, captured, _original = struct.unpack_from("<IIII", data, offset)
        offset += 16
        packet = data[offset : offset + captured]
        offset += captured
        index += 1
        if len(packet) < 27:
            continue
        header_length = struct.unpack_from("<H", packet, 0)[0]
        if header_length < 27 or header_length > len(packet):
            continue
        records.append(
            Record(
                index=index,
                timestamp=sec + usec / 1_000_000.0,
                info=packet[16],
                device=struct.unpack_from("<H", packet, 19)[0],
                endpoint=packet[21],
                transfer=packet[22],
                payload=packet[header_length:],
            )
        )
    return records


def bulk_records(records: Iterable[Record], device: int) -> list[Record]:
    return [r for r in records if r.device == device and r.transfer == 3]


def reconstruct_out(records: Iterable[Record]) -> tuple[bytes, list[tuple[int, float]]]:
    stream = bytearray()
    offsets: list[tuple[int, float]] = []
    for record in records:
        if record.endpoint == 0x01 and record.info == 0 and record.payload:
            offsets.append((len(stream), record.timestamp))
            stream.extend(record.payload)
    return bytes(stream), offsets


def timestamp_at(offsets: list[tuple[int, float]], wanted: int) -> float:
    result = offsets[0][1] if offsets else 0.0
    for offset, timestamp in offsets:
        if offset > wanted:
            break
        result = timestamp
    return result


def parse_commands(stream: bytes, offsets: list[tuple[int, float]]) -> list[Command]:
    commands: list[Command] = []
    offset = 0
    while offset + 4 <= len(stream):
        length = stream[offset + 2] | (stream[offset + 3] << 8)
        if length < 4 or offset + length > len(stream):
            raise ValueError(
                f"invalid CAPT command at stream offset {offset}: length={length}, "
                f"remaining={len(stream) - offset}"
            )
        code = stream[offset] | (stream[offset + 1] << 8)
        commands.append(Command(offset, timestamp_at(offsets, offset), code, stream[offset : offset + length]))
        offset += length
    if offset != len(stream):
        raise ValueError(f"{len(stream) - offset} trailing byte(s) after CAPT stream")
    return commands


def runs(values: Iterable[str]) -> list[tuple[str, int]]:
    result: list[tuple[str, int]] = []
    for value in values:
        if result and result[-1][0] == value:
            result[-1] = (value, result[-1][1] + 1)
        else:
            result.append((value, 1))
    return result


def compact_hex(data: bytes, maximum: int = 24) -> str:
    shown = data[:maximum].hex(" ").upper()
    return shown + (" ..." if len(data) > maximum else "")


def transaction_status(records: list[Record]) -> None:
    transactions: list[tuple[float, int, bytes, list[bytes]]] = []
    active: tuple[float, int, bytes, list[bytes]] | None = None
    raster_remaining = 0
    for record in records:
        if record.endpoint == 0x01 and record.info == 0 and record.payload:
            payload = record.payload
            if raster_remaining:
                raster_remaining -= len(payload)
                continue
            if len(payload) >= 4:
                length = payload[2] | (payload[3] << 8)
                code = payload[0] | (payload[1] << 8)
                if code in (0xC0A0, 0xC0A4) and length > len(payload):
                    raster_remaining = length - len(payload)
                active = (record.timestamp, code, payload, [])
                transactions.append(active)
        elif record.endpoint == 0x82 and record.info == 1 and record.payload and active is not None:
            active[3].append(record.payload)

    print("state-changing transactions:")
    started = False
    last_poll: dict[int, bytes] = {}
    for timestamp, code, request, parts in transactions:
        if code == 0xA2A0:
            started = True
        if not started:
            continue
        reply = b"".join(parts)
        poll = code in (0xA0A0, 0xA0A1, 0xE0A0)
        changed = last_poll.get(code) != reply
        if poll:
            last_poll[code] = reply
        if not poll or changed:
            name = COMMAND_NAMES.get(code, f"0x{code:04X}")
            print(
                f"  +{timestamp - transactions[0][0]:9.3f}s {name:<18} "
                f"out={compact_hex(request, 16):<52} in={compact_hex(reply, 48)}"
            )
        if code == 0xE0A9:
            break


def verify_capture(commands: list[Command]) -> None:
    counts = collections.Counter(command.code for command in commands)
    pages = counts[0xD0A0]
    if pages <= 0:
        raise ValueError("capture has no SET_PAGE command")
    required = {0xA2A0: 1, 0xE0A4: 1, 0xE0A5: 1, 0xE0A9: 1}
    for code, count in required.items():
        if counts[code] != count:
            raise ValueError(
                f"expected {COMMAND_NAMES.get(code, hex(code))} x{count}, got {counts[code]}"
            )
    if counts[0xD0A1] != pages or counts[0xD0A2] != pages:
        raise ValueError("SET_PAGE/SET_PARAM_1/SET_PARAM_2 page counts differ")
    raster = [command for command in commands if command.code in (0xC0A0, 0xC0A4)]
    if not raster or max(len(command.data) for command in raster) > 32768:
        raise ValueError("capture raster packet profile is invalid")
    for command in commands:
        if command.code != 0xD0A0:
            continue
        payload = command.data[4:]
        if len(payload) != 34 or struct.unpack_from("<6H", payload, 22) != (
            112,
            120,
            592,
            6778,
            4960,
            7015,
        ):
            raise ValueError("capture A4 geometry differs from the LBP-1120 profile")


def analyze(
    path: pathlib.Path, device: int, verbose: bool, show_status: bool, verify: bool
) -> None:
    records = bulk_records(read_capture(path), device)
    stream, offsets = reconstruct_out(records)
    commands = parse_commands(stream, offsets)
    replies = [r for r in records if r.endpoint == 0x82 and r.info == 1 and r.payload]
    counts = collections.Counter((c.name, len(c.data)) for c in commands)
    raster = [c for c in commands if c.code in (0xC0A0, 0xC0A4)]

    print(f"\n=== {path.name} ===")
    print(
        f"bulk records={len(records)}, OUT={len(stream)} bytes/{len(offsets)} writes, "
        f"IN={sum(len(r.payload) for r in replies)} bytes/{len(replies)} replies"
    )
    print("CAPT command counts:")
    for (name, length), count in sorted(counts.items()):
        print(f"  {name:<18} len={length:<5} count={count}")
    if raster:
        print(
            f"raster packets={len(raster)}, raster bytes={sum(len(c.data) for c in raster)}, "
            f"sizes={collections.Counter(len(c.data) for c in raster).most_common(8)}"
        )

    meaningful = [
        c.name
        for c in commands
        if c.code not in (0xA0A0, 0xA1A0, 0xE0A0, 0xC0A0, 0xC0A4)
    ]
    print("meaningful command runs:")
    print("  " + " -> ".join(f"{name} x{count}" if count > 1 else name for name, count in runs(meaningful)))

    print("job timeline:")
    first_raster = next((i for i, c in enumerate(commands) if c.code in (0xC0A0, 0xC0A4)), None)
    selected: set[int] = set()
    if first_raster is not None:
        selected.update(range(max(0, first_raster - 20), min(len(commands), first_raster + 8)))
        selected.update(range(max(0, len(commands) - 15), len(commands)))
    else:
        selected.update(range(min(40, len(commands))))
    for index in sorted(selected):
        command = commands[index]
        if command.code in (0xA0A0, 0xA1A0) and not verbose:
            continue
        payload = command.data[4:]
        suffix = ""
        if command.code == 0xD0A0 and len(payload) >= 34:
            values = struct.unpack_from("<6H", payload, 22)
            suffix = (
                f" geometry left={values[0]} top={values[1]} bytes/line={values[2]} "
                f"height={values[3]} paper={values[4]}x{values[5]}"
            )
        elif payload and command.code not in (0xC0A0, 0xC0A4):
            suffix = " payload=" + compact_hex(payload)
        print(
            f"  #{index + 1:<4} +{command.timestamp - commands[0].timestamp:9.3f}s "
            f"{command.name:<18} len={len(command.data):<5}{suffix}"
        )

    print("IN reply runs:")
    reply_labels = []
    for reply in replies:
        if len(reply.payload) >= 4:
            code = reply.payload[0] | (reply.payload[1] << 8)
            reply_labels.append(f"{COMMAND_NAMES.get(code, f'0x{code:04X}')}[{len(reply.payload)}]")
        else:
            reply_labels.append(f"SHORT[{len(reply.payload)}]")
    print("  " + " -> ".join(f"{name} x{count}" if count > 1 else name for name, count in runs(reply_labels)))

    if verbose:
        print("IN replies:")
        zero = records[0].timestamp if records else 0.0
        for reply in replies:
            print(f"  +{reply.timestamp - zero:9.3f}s {compact_hex(reply.payload, 64)}")
    if show_status:
        transaction_status(records)
    if verify:
        verify_capture(commands)
        print("capture verification: PASS")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("captures", nargs="+", type=pathlib.Path)
    parser.add_argument("--device", type=int, default=2)
    parser.add_argument("--verbose", action="store_true")
    parser.add_argument("--status-transitions", action="store_true")
    parser.add_argument("--verify", action="store_true")
    args = parser.parse_args()
    for capture in args.captures:
        analyze(capture, args.device, args.verbose, args.status_transitions, args.verify)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
