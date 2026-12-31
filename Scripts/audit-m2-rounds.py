#!/usr/bin/env python3
"""Reconcile process exits, journal observations and round-level server checks."""
import argparse
import hashlib
import math
from pathlib import Path
import re
from statistics import median

STATES = ('finderSave', 'queued', 'uploading', 'lostReply', 'checking', 'verified', 'retiring', 'complete')


def require(condition, message):
    if not condition:
        raise ValueError(message)


def audit(paths, target, expected, helper_path=None):
    ids, profiles, helpers = set(), set(), set()
    times = {state: [] for state in STATES}
    folder = target == 'local'
    marker = 'Isolated folder profile ' if folder else 'Isolated DAV profile '
    copies = len(STATES) - int(folder)
    require(expected > 0, "Expected a positive round count")
    for path in paths:
        lines = path.read_text().splitlines()
        report = path.with_name(path.stem + '-report.log')
        results = report.read_text().splitlines() if report.exists() else lines
        profiles_in_log = [line.split()[3] for line in lines if line.startswith(marker)]
        headers = [line.split() for line in results if line.startswith('Profile ')]
        require(len(profiles_in_log) == len(headers) == 1, f'{path}: missing or mixed profiles')
        _, profile, adapter, _, _, helper = headers[0]
        require(profile == profiles_in_log[0] and profile not in profiles and adapter == target,
                f'{path}: profile or adapter mismatch')
        profiles.add(profile)
        require(re.fullmatch(r'[a-f0-9]{64}', helper), f'{path}: invalid helper fingerprint')
        helpers.add(helper)
        journal = {}
        for line in results:
            if re.fullmatch(r'[A-F0-9-]{36} process \w+ [\w-]+ \d+\.\d+ s', line):
                uid, _, state, outcome, elapsed, _ = line.split()
                require(uid not in journal, f'{path}: repeated journal ID')
                journal[uid] = state, outcome, elapsed
        pending, confirmed = [], 0
        for line in lines:
            if line.startswith('INJECTED PROCESS EXIT '):
                _, _, _, uid, adapter, state = line.split()
                require(adapter == target and uid not in ids and len(pending) < 8
                        and state == STATES[len(pending)], f'{path}: mixed, out of order or duplicate exit')
                ids.add(uid)
                pending.append((uid, state))
            elif line.startswith('PASS process interruption '):
                _, _, _, adapter, state, result, seconds, _ = line.split()
                require(pending and len(pending[-1]) == 2, f'{path}: unmatched recovery')
                uid, event = pending[-1]
                outcome = 'review-trash' if state == 'retiring' else 'verified'
                if folder and state == 'uploading':
                    outcome = 'review-missing-copy'
                require(adapter == target and event == state and journal.get(uid) == (state, result, seconds)
                        and result == outcome,
                        f'{path}: recovery does not match journal for {uid}')
                pending[-1] = (uid, state, float(seconds))
            elif line.startswith('Confirmed '):
                confirmed += 1
                require(len(pending) == len(STATES) and line == f'Confirmed {copies*confirmed} files across {confirmed} rounds',
                        f'{path}: bad server count')
                for _, state, seconds in pending:
                    times[state].append(seconds)
                pending.clear()
        require(confirmed > 0, f'{path}: zero complete rounds')
        # The historical Apache logs allow independently confirmed prefixes.
        # For a particular build, require complete journals and final readback.
        if folder or target == 'loopbackNextcloud' or helper_path is not None:
            destination = 'folder' if folder else 'server'
            require(not pending and len(journal) == confirmed * len(STATES) and
                    f'PASS {copies*confirmed} independent {destination} confirmations with earlier versions intact' in lines,
                    f'{path}: missing final {destination} or journal check')
        if target == 'loopbackNextcloud':
            require('PASS earlier Nextcloud text and binary retained across restarts' in lines,
                    f'{path}: earlier files were not verified')
        unit = 'round' if confirmed == 1 else 'rounds'
        print(f'{path.name} · {confirmed} {unit} · {len(pending)} incomplete observations excluded')
    require(len(helpers) == 1 and len(times[STATES[0]]) == expected, 'Helper mismatch or incorrect round count')
    helper = helpers.pop()
    if helper_path is not None:
        require(hashlib.sha256(helper_path.read_bytes()).hexdigest() == helper,
                'Journal helper does not match the supplied binary')
    print('Helper SHA-256', helper)
    for state, values in times.items():
        print(f'| {state} | {len(values)} | {median(values):.3f} | {sorted(values)[math.ceil(.95*len(values))-1]:.3f} |')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('target', choices=['local', 'loopback', 'loopbackNextcloud'])
    parser.add_argument('logs', nargs='+', type=Path)
    parser.add_argument('--expected', type=int, default=100)
    parser.add_argument('--helper', type=Path, help='Require complete logs matching this packaged helper')
    opts = parser.parse_args()
    audit(opts.logs, opts.target, opts.expected, opts.helper)
