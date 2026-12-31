#!/usr/bin/env python3
"""Offline Mac release review. Reads a closed set of counters and sign-offs. Never uploads."""
import argparse
import json
import math
from pathlib import Path
import plistlib
import sys

PROVIDERS = ("Google Drive", "Dropbox", "OneDrive", "Box", "Nextcloud", "WebDAV")
STAGES = ("Browse only", "Verified copy", "Reviewed move")
APPROVALS = ("distributionLicense", "independentPrivacy", "extensionReview", "securityPartnerReview",
             "hardwareMatrix", "rollback", "recoveryAfterExpiry", "incidentResponse", "pilotConsent")
TESTS = ("rightDisk", "rightAccount", "offlinePrediction", "trashExplanation", "unaidedRestore")
METRICS = ("activated", "verifiedReopen", "moves", "restores", "week4Eligible", "week4Repeat",
           "day14Eligible", "day14Purchases", "purchases", "refunds", "supportContacts")


def template():
    version = plistlib.loads(Path(__file__).with_name("Info.plist").read_bytes())
    return {
        "platform": "Mac", "build": version["CFBundleVersion"],
        "review": dict.fromkeys(APPROVALS, False),
        "providers": {p: {"stage": STAGES[0], "approved": False, "listing": False,
                          "readback": False, "interruptions": False, "restore": False,
                          "retirement": False} for p in PROVIDERS},
        "soak": {"hours": 0, "networkChanges": 0, "sleepCycles": 0, "longEdit": False,
                 "addRemove": False, "upgradeRollback": False},
        "incidents": {"integrity": 0, "privacy": 0, "onlyCopyDeleted": 0},
        "beta": {"pilotCompleted": False, "consentingSessions": 0, "crashedSessions": 0},
        "usability": [],
        "experiment": {"consent": False, "preRegistered": False, "targetPerArm": 0,
                       **{offer: dict.fromkeys(METRICS, 0) for offer in ("mac19", "mixed29")}},
    }


def strict(value, shape):
    if type(value) is not type(shape):
        raise ValueError
    if type(shape) is dict:
        if value.keys() != shape.keys():
            raise ValueError
        for key in shape:
            strict(value[key], shape[key])
    elif type(shape) is int and not 0 <= value <= 10**9:
        raise ValueError
    elif type(shape) is str and (value not in STAGES if shape in STAGES else value != shape):
        raise ValueError


def unique(items):
    obj = dict(items)
    if len(obj) != len(items):
        raise ValueError
    return obj


def read(path):
    if path.stat().st_size > 65536:
        raise ValueError
    obj = json.loads(path.read_bytes(), object_pairs_hook=unique)
    strict(obj, template())
    return obj


def rate(n, total):
    if total == 0:
        return "unmeasured (0/0)"
    # Wilson 95% interval for an independent binomial sample.
    z = 1.96
    p = n / total
    mid = (p + z*z/(2*total)) / (1 + z*z/total)
    radius = z * math.sqrt(p*(1-p)/total + z*z/(4*total*total)) / (1 + z*z/total)
    return f"{100*p:.3f}% ({n}/{total}, 95% interval {max(0,mid-radius):.2%} to {min(1,mid+radius):.2%})"


def experiment(values):
    report = []
    enough = values["consent"] and values["preRegistered"] and values["targetPerArm"] > 0
    for arm in ("mac19", "mixed29"):
        a = values[arm]
        count = a["activated"]
        if (not a["refunds"] <= a["purchases"] <= count or
                not a["day14Purchases"] <= min(a["purchases"], a["day14Eligible"]) or
                not a["week4Repeat"] <= a["week4Eligible"] <= count or
                a["day14Eligible"] > count or a["verifiedReopen"] > count or
                a["restores"] > a["moves"] or (not count and any(a.values())) or
                (count and not values["consent"])):
            raise ValueError
        report.append(arm)
        for label, numerator, denominator in (
            ("First verified reopen", "verifiedReopen", "activated"),
            ("Restores per move", "restores", "moves"),
            ("Week four repeat", "week4Repeat", "week4Eligible"),
            ("Purchase by day 14", "day14Purchases", "day14Eligible"),
            ("Refunds", "refunds", "purchases")):
            report.append("  " + label + " · " + rate(a[numerator], a[denominator]))
        contacts = f"{100*a['supportContacts']/count:.2f}" if count else "unmeasured"
        report.append(f"  Support contacts per 100 activations · {contacts}")
        if min(count, a["day14Eligible"], a["week4Eligible"]) < values["targetPerArm"] or not a["purchases"]:
            enough = False
        if count and a["day14Eligible"] and a["purchases"]:
            meets = (a["verifiedReopen"]*5 >= 3*count and a["day14Purchases"]*10 >= a["day14Eligible"]
                     and a["refunds"]*20 < a["purchases"])
            report.append("  Point targets " + ("met" if meets else "missed"))
    report.append("Commercial evidence · " + ("review results and uncertainty" if enough else "insufficient, extend the test"))
    return report


def assess(data, phase):
    strict(data, template())
    blocked, report = [], []
    incidents = data["incidents"]
    if any(incidents.values()):
        blocked.append("STOP new placements and distribution. Investigate the incident before resuming.")
    blocked += [f"Missing review · {k}" for k, ok in data["review"].items() if not ok]
    for name, p in data["providers"].items():
        i = STAGES.index(p["stage"])
        required = ["approved", "listing"]
        if i >= 1:
            required += ["readback", "interruptions", "restore"]
        if i >= 2:
            required += ["retirement"]
        missing = [key for key in required if not p[key]]
        if missing:
            blocked.append("Missing provider evidence · " + name + " · " + ", ".join(missing))
        report.append(name + " · " + p["stage"])
    soak = data["soak"]
    if (soak["hours"] < 72 or soak["sleepCycles"] < 20 or soak["networkChanges"] < 20
            or not all(soak[k] for k in ("longEdit", "addRemove", "upgradeRollback"))):
        blocked.append("R5 physical soak incomplete")
    participants = data["usability"]
    if len(participants) > 12:
        raise ValueError
    completed = 0
    for row in participants:
        strict(row, {mode: dict.fromkeys(TESTS, False) for mode in ("standard", "assistedKeyboard")})
        completed += all(all(run.values()) for run in row.values())
    report.append(f"R6 · {completed} passed both routes among {len(participants)} of 12 first-time participants")
    if len(participants) != 12 or completed < 10:
        blocked.append("R6 requires 10 of 12 on both routes")
    beta = data["beta"]
    total, crashes = beta["consentingSessions"], beta["crashedSessions"]
    if crashes > total or (total and not data["review"]["pilotConsent"]):
        raise ValueError
    report.append("R5 crash-free consenting beta sessions · " + rate(total-crashes, total))
    if phase == "broad":
        if not beta["pilotCompleted"]:
            blocked.append("Complete the staged pilot first")
        if total < 10000 or 2000*crashes > total:
            blocked.append("R5 requires at least 99.95% crash-free over at least 10,000 sessions")
    report.extend(experiment(data["experiment"]))
    return blocked, report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("phase", choices=["template", "participant", "pilot", "broad"])
    parser.add_argument("record", type=Path, nargs="?")
    parser.add_argument("--stages", type=Path)
    args = parser.parse_args()
    if args.phase == "template":
        print(json.dumps(template(), indent=2))
        return 0
    if args.phase == "participant":
        print(json.dumps({mode: dict.fromkeys(TESTS, False) for mode in ("standard", "assistedKeyboard")}, indent=2))
        return 0
    try:
        obj = read(args.record) if args.record else template()
        blocked, report = assess(obj, args.phase)
        print("Mac build", obj["build"], "·", args.phase, "· supplied evidence only")
        print(*report, sep="\n")
        if blocked:
            print("HOLD", *blocked, sep="\n")
            return 1
        if args.stages:
            with args.stages.open("x") as stream:
                json.dump({k: p["stage"] for k, p in obj["providers"].items()}, stream, sort_keys=True)
        print("Evidence thresholds met. Verify signatures, tickets and reviewer records before release.")
        return 0
    except (OSError, ValueError, RecursionError):
        print("Invalid Mac evidence, unsupported fields, inconsistent counts or unavailable output.", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
