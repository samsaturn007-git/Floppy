#!/usr/bin/env python3
"""Negative checks for M2 power evidence. Only a generated local profile is used."""
from pathlib import Path
import subprocess
import time
import uuid


def main():
    runner = str(Path(__file__).resolve().with_name('test-m2-field.sh'))
    subprocess.run([runner, 'check-boot'], check=True, timeout=20)
    result = subprocess.check_output([runner, 'new', 'local'], text=True, timeout=30)
    profile = result.strip().splitlines()[-1].split()
    if len(profile) != 3 or profile[0] != 'PROFILE' or profile[2] != 'local':
        raise RuntimeError('Expected a generated local profile')
    ident = str(uuid.UUID(profile[1])).upper()

    def run(verb, *args):
        return subprocess.run([runner, verb, ident, *args], capture_output=True, text=True, timeout=30)

    def reject(result, reason):
        if result.returncode != 1 or reason not in result.stdout:
            raise RuntimeError('Missing guard against ' + reason)
        print('PASS rejected', reason)

    try:
        reject(run('verify'), 'No single armed observation')
        reject(run('renew'), 'cannot change a service grant')
        reject(run('renew-fixture'), 'Renew only between completed loopback')
        reject(run('observe', 'partial'), 'requires a chunked upload')
        # End only the observer once it has durably armed a synthetic job.
        # Verification in another process must reject the unchanged boot.
        observer = subprocess.Popen([runner, 'observe', ident, 'queued'],
                                    stdout=subprocess.PIPE, text=True)
        try:
            ready = observer.stdout.readline().split()
            if ready[:4] != ['READY', 'FOR', 'EXTERNAL', 'OBSERVATION'] or ready[-2:] != ['local', 'queued']:
                raise RuntimeError('Did not reach the observation window')
            reject(run('process', 'queued'), 'already running')
        finally:
            if observer.poll() is None:
                observer.terminate()
                observer.wait(timeout=10)
        reject(run('verify'), 'no change in the boot session')
        reject(run('finish'), 'Unfinished checks')
        if 'awaiting-verification' not in run('report').stdout:
            raise RuntimeError('Unverified case did not remain open')
    finally:
        for _ in range(3):
            if run('discard-fixture').returncode == 0:
                break
            time.sleep(1)
        else:
            raise RuntimeError('Check the local test profile ' + ident)
    print('PASS same-boot interruption rejected. No power test counted.')


if __name__ == '__main__':
    main()
