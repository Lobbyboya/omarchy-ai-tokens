import json
import tempfile
import unittest
from datetime import date
from pathlib import Path

import collect_tokens as ct


class TestCollectTokens(unittest.TestCase):
    def test_empty_buckets_return_empty_providers(self):
        payload = ct.build_payload({}, date(2026, 12, 19))
        self.assertEqual(payload["providers"], [])
        self.assertEqual(payload["todayTotalTokens"], 0)
        self.assertEqual(payload["lifetimeTotalTokens"], 0)
        self.assertEqual(payload["generatedDate"], "2026-12-19")

    def test_streaks_and_heatmap_shape(self):
        today = date(2026, 12, 19)
        active = {"2026-12-17", "2026-12-18", "2026-12-19", "2026-12-10"}
        cur, longest = ct.compute_streaks(active, today)
        self.assertEqual(cur, 3)
        self.assertEqual(longest, 3)

        hm = ct.build_heatmap({"2026-12-19": 5000}, active, today, weeks=52)
        self.assertEqual(hm["weeks"], 52)
        self.assertEqual(len(hm["cells"]), 52 * 7)
        self.assertTrue(all("month" in m and 1 <= m["month"] <= 12 for m in hm["months"]))

    def test_custom_sources_and_markup_bounds(self):
        with tempfile.TemporaryDirectory() as tmp:
            sdir = Path(tmp)
            sample = {
                "id": "custom-ai",
                "name": "<img src=x onerror=alert(1)>" + "A" * 100,
                "daily": {"2026-12-19": 12000, "invalid-date": 9999},
                "models": {"<b>evil-model</b>": {"input": 10000, "output": 2000}},
                "totalSessions": 3,
                "totalPrompts": 15,
            }
            (sdir / "custom.json").write_text(json.dumps(sample), encoding="utf-8")

            buckets = {}
            ct.load_custom_sources(buckets, sources_dirs=[sdir])
            payload = ct.build_payload(buckets, date(2026, 12, 19))

            self.assertEqual(len(payload["providers"]), 2)  # All + custom-ai
            custom = payload["providers"][1]
            self.assertEqual(custom["id"], "custom-ai")
            self.assertLessEqual(len(custom["name"]), 40)
            self.assertEqual(custom["todayTokens"], 12000)
            self.assertEqual(custom["lifetimeTokens"], 12000)
            self.assertEqual(custom["totalSessions"], 3)


if __name__ == "__main__":
    unittest.main()
