"""Validate one field monitor log against its archived desktop binary."""
from datetime import datetime
import argparse
import hashlib
import json
import math
from pathlib import Path
from statistics import median


def check(ok, why):
    if not ok:
        raise ValueError(why)


def summarize(rows, expected, route, probe):
    start, previous, last, host = None, None, 0, None
    delays, memory, handles = [], [], []
    for row in rows:
        check(row["route"] == route and row["binary"].lower() == expected, "Wrong drive route or binary")
        check(row["sample"].lower() == probe, "Probe digest changed")
        if host is None:
            host = row["hostBuild"]
        check(host and host == row["hostBuild"], "Windows build changed")
        stamp = datetime.fromisoformat(row["utc"].replace("Z", "+00:00"))
        check(stamp.utcoffset() is not None, "Missing UTC offset")
        elapsed = row["seconds"]
        check(math.isfinite(elapsed) and 0 <= elapsed - last <= 120, "Nonmonotonic or missing sample")
        if previous is not None:
            check(elapsed > last and 0 < (stamp - previous).total_seconds() <= 120, "Clock jump or missing sample")
        else:
            start = stamp
        for series, field in [(delays, "readMs"), (memory, "privateBytes"), (handles, "handles")]:
            value = row[field]
            check(type(value) in (int, float) and math.isfinite(value) and value >= 0, "Invalid " + field)
            series.append(value)
        previous, last = stamp, elapsed
    check(start and last >= 72 * 3600 and (previous - start).total_seconds() >= 72 * 3600 - 120,
          "Less than 72 hours of continuous monitoring")
    return dict(binary=expected, sample=probe, windows=host, route=route, readings=len(delays),
                hours=last / 3600, readP95ms=sorted(delays)[math.ceil(len(delays) * .95) - 1],
                peakPrivateBytes=max(memory), peakHandles=max(handles),
                firstToLastHourBytes=median(memory[-60:]) - median(memory[:60]),
                firstToLastHourHandles=median(handles[-60:]) - median(handles[:60]))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=Path)
    parser.add_argument("exe", type=Path)
    parser.add_argument("route", choices=["WinFsp", "CloudFiles"])
    parser.add_argument("probe", help="Expected SHA-256 of the generated read probe")
    args = parser.parse_args()
    check(len(args.probe) == 64 and len(bytes.fromhex(args.probe)) == 32, "Invalid SHA-256")
    digest = hashlib.sha256(args.exe.read_bytes()).hexdigest()
    with args.log.open(encoding="utf-8-sig") as source:
        print(json.dumps(summarize((json.loads(line) for line in source), digest, args.route, args.probe.lower()), indent=2))
