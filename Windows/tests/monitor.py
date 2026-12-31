"""Unit tests with synthetic timestamps. Never create a field evidence file."""
from datetime import datetime, timedelta, timezone
from pathlib import Path
from runpy import run_path
from unittest import TestCase, main

summarize = run_path(str(Path(__file__).with_name("soak-report.py")))["summarize"]
start = datetime(2026, 1, 1, tzinfo=timezone.utc)


def sample(n):
    return dict(seconds=n * 60, utc=(start + timedelta(minutes=n)).isoformat(), binary="a", sample="b",
                hostBuild="fixture", route="CloudFiles", readMs=2, privateBytes=n, handles=6)


class Monitor(TestCase):
    def test_window(self):
        result = summarize(map(sample, range(4321)), "a", "CloudFiles", "b")
        self.assertEqual(result["hours"], 72)
        self.assertEqual(result["readP95ms"], 2)
        self.assertEqual(result["firstToLastHourBytes"], 4261)

    def test_rejections(self):
        for rows in [[sample(0)], [sample(0), sample(4)], [sample(1), sample(0)],
                     [sample(0), dict(sample(1), sample="x")], [dict(sample(0), binary="x")],
                     [dict(sample(0), route="other")], [dict(sample(0), handles=-1)]]:
            with self.assertRaises(ValueError):
                summarize(rows, "a", "CloudFiles", "b")


if __name__ == "__main__":
    main()
