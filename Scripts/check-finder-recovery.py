#!/usr/bin/env python3
"""Measure R4 after the isolated destination comes back, excluding the long edit."""
from pathlib import Path
import re
import sys


def summarize(log):
    rounds = re.split(r"^Isolated Finder recovery (\d+) of 20$", log, flags=re.M)
    if rounds[1::2] != [str(i) for i in range(1, 21)]:
        raise ValueError("Expected 20 ordered, independent recovery drills")
    remount, drain = [], []
    for number, part in enumerate(rounds[2::2], 1):
        samples = re.findall(r"Local recovery · remounted (\d+\.\d+) s · verified and drained (\d+\.\d+) s", part)
        required = ("PASS offline export after helper kill", "PASS automatic remount after helper crash",
                    "PASS intentional eject from Floppy and Finder", "PASS lapsed trial, account add/remove")
        if len(samples) != 1 or not all(part.count(s) == 1 for s in required):
            raise ValueError(f"Incomplete recovery drill {number}")
        connected, verified = map(float, samples[0])
        if not 0 < connected <= verified:
            raise ValueError(f"Inconsistent timings in drill {number}")
        remount.append(connected)
        drain.append(verified)
    # Nearest rank p95 of 20 observations is the 19th smallest value.
    return sorted(remount)[18], sorted(drain)[18]


if __name__ == "__main__":
    try:
        online, verified = summarize(Path(sys.argv[1]).read_text())
    except (IndexError, ValueError, OSError) as error:
        raise SystemExit(f"Invalid Finder recovery evidence · {error}")
    print(f"20 local drains · p95 remount {online:.3f} s · verified {verified:.3f} s")
    if verified > 30:
        raise SystemExit("Missed the local 30-second recovery target")
    print("PASS local R4 recovery timing after destination availability")
