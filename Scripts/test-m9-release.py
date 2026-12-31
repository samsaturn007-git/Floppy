#!/usr/bin/env python3
"""Synthetic inputs only. These numbers must never be used as field evidence."""
from pathlib import Path
import importlib.util
import json
import os
import subprocess
import tempfile
import unittest

script = Path(__file__).with_name("m9-release.py")
spec = importlib.util.spec_from_file_location("macreview", script)
review = importlib.util.module_from_spec(spec)
spec.loader.exec_module(review)


def fixture():
    d = review.template()
    d["review"] = dict.fromkeys(review.APPROVALS, True)
    for item in d["providers"].values():
        item.update(approved=True, listing=True)
    d["soak"].update(hours=72, networkChanges=20, sleepCycles=20, longEdit=True,
                     addRemove=True, upgradeRollback=True)
    d["beta"].update(pilotCompleted=True, consentingSessions=10000, crashedSessions=5)
    d["usability"] = [{k: dict.fromkeys(review.TESTS, i < 10) for k in ("standard", "assistedKeyboard")}
                      for i in range(12)]
    return d


class Gates(unittest.TestCase):
    def test_missing(self):
        self.assertTrue(review.assess(review.template(), "pilot")[0])
        self.assertFalse(review.assess(fixture(), "broad")[0])
        for field in review.APPROVALS:
            d = fixture()
            d["review"][field] = False
            d["beta"]["consentingSessions"] = d["beta"]["crashedSessions"] = 0
            self.assertTrue(review.assess(d, "pilot")[0])

    def test_soak(self):
        for field, value in fixture()["soak"].items():
            d = fixture()
            d["soak"][field] = False if type(value) is bool else value-1
            self.assertTrue(review.assess(d, "pilot")[0])

    def test_beta(self):
        for sessions, crashes, completed in ((9999, 0, True), (10000, 6, True), (10000, 0, False)):
            d = fixture()
            d["beta"].update(pilotCompleted=completed, consentingSessions=sessions, crashedSessions=crashes)
            self.assertFalse(review.assess(d, "pilot")[0])
            self.assertTrue(review.assess(d, "broad")[0])

    def test_stop(self):
        for reason in fixture()["incidents"]:
            d = fixture()
            d["incidents"][reason] = 1
            self.assertIn("STOP", review.assess(d, "pilot")[0][0])

    def test_providers(self):
        for name in review.PROVIDERS:
            d = fixture()
            p = d["providers"][name]
            p["stage"] = "Verified copy"
            self.assertTrue(review.assess(d, "pilot")[0])
            p.update(readback=True, interruptions=True, restore=True)
            self.assertFalse(review.assess(d, "pilot")[0])
            p["stage"] = "Reviewed move"
            self.assertTrue(review.assess(d, "pilot")[0])
            p["retirement"] = True
            self.assertFalse(review.assess(d, "pilot")[0])

    def test_both_routes_same_people(self):
        for mode in ("standard", "assistedKeyboard"):
            for step in review.TESTS:
                d = fixture()
                d["usability"][0][mode][step] = False
                self.assertTrue(review.assess(d, "pilot")[0])
        d = fixture()
        d["usability"].pop()
        self.assertTrue(review.assess(d, "pilot")[0])

    def test_unknown_rejected_without_echo(self):
        with tempfile.TemporaryDirectory() as tmp:
            data = Path(tmp)/"review.json"
            output = Path(tmp)/"stages"
            for payload in [dict(fixture(), path="PRIVATE"), dict(fixture(), platform="Windows"),
                            dict(fixture(), build="35"), dict(fixture(), usability=[{}])]:
                data.write_text(json.dumps(payload))
                result = subprocess.run([script, "broad", data, "--stages", output], capture_output=True)
                self.assertEqual(result.returncode, 2)
                self.assertNotIn(b"PRIVATE", result.stdout+result.stderr)
                self.assertFalse(output.exists())
            data.write_text('{"build":"35","build":"36"}')
            with self.assertRaises(ValueError):
                review.read(data)
            data.write_text(json.dumps(fixture()))
            subprocess.run([script, "pilot", data, "--stages", output], capture_output=True, check=True)
            self.assertEqual(json.loads(output.read_text()), dict.fromkeys(review.PROVIDERS, "Browse only"))

    def test_commercial(self):
        exp = fixture()["experiment"]
        self.assertIn("insufficient", review.experiment(exp)[-1])
        exp.update(consent=True, preRegistered=True, targetPerArm=500)
        for arm in ("mac19", "mixed29"):
            exp[arm].update(activated=500, verifiedReopen=300, moves=600, restores=520,
                            week4Eligible=500, week4Repeat=250, day14Eligible=500,
                            day14Purchases=50, purchases=60, refunds=2, supportContacts=4)
        result = review.experiment(exp)
        self.assertEqual(result.count("  Point targets met"), 2)
        self.assertIn("review results", result[-1])
        exp["mac19"]["refunds"] = 3
        self.assertIn("  Point targets missed", review.experiment(exp))
        exp["mac19"]["activated"] = 0
        with self.assertRaises(ValueError):
            review.experiment(exp)

    def test_private_material_outside_source_archive(self):
        # Execute the packaging script's source builder in a synthetic checkout.
        source = script.with_name("package.sh").read_text().split("<<'PYTHON'\n", 1)[1].split("\nPYTHON", 1)[0]
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for name in ("Scripts", "Docs", "Samples/RestoreDrill", "BoxService", "GuideService"):
                (root/name).mkdir(parents=True)
            for name in ("Package.swift", "README.md", ".gitignore", "Samples/RestoreDrill/Sample.floppykit"):
                (root/name).touch()
            def archive():
                return subprocess.run(["python3", "-", "sample.zip"], cwd=tmp, text=True,
                                      input=source, capture_output=True)
            self.assertEqual(archive().returncode, 0)
            for file in ("private.floppykit", "GoogleDesktop.json", ".env.local", "client_secret_abc.json",
                         "certificate.p12", "review.log", "key.p8", "history.sqlite"):
                test = root/"Scripts"/file
                test.touch()
                result = archive()
                self.assertNotEqual(result.returncode, 0)
                self.assertNotIn(file, result.stderr)
                test.unlink()

    def test_no_upload_without_prerequisites(self):
        # Discard all signing environment variables before exercising the guard.
        result = subprocess.run([script.with_name("m9-distribute.sh"), "--submit", "/dev/null"],
                                env={"PATH": os.environ["PATH"], "FLOPPY_M9_LOW_PRIORITY": "1"}, capture_output=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b"HOLD", result.stderr)


if __name__ == "__main__":
    unittest.main(verbosity=2)
