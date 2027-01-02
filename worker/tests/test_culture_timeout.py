"""Culture-portal wall-clock budget: a hanging portal must not wipe anything.

Timeout test: monkeypatched HTTP (_curl) simulates the 문화포털 API hanging past
the deadline (each call advances a fake clock by its connect timeout and then
fails). The collector must stop within its budget, leave the previously
published culture rows byte-for-byte, and exit 0 so later workflow steps and
the commit step still run.

Normal test: fixture responses refresh culture rows as before.
"""

from __future__ import annotations

import json
import os
import tempfile
import unittest
from datetime import date, timedelta
from pathlib import Path

from loond_worker import config
from loond_worker import culture_collect as cc
from loond_worker import publish_regions


def _future(days: int) -> str:
    return (date.today() + timedelta(days=days)).strftime("%Y%m%d")


def _xml_page(items: list[dict[str, str]]) -> bytes:
    rows = "".join(
        "<item>" + "".join(f"<{k}>{v}</{k}>" for k, v in it.items()) + "</item>"
        for it in items
    )
    return (
        "<response><header><resultCode>00</resultCode><resultMsg>OK</resultMsg></header>"
        f"<body><totalCount>{len(items)}</totalCount><items>{rows}</items></body></response>"
    ).encode("utf-8")


def _seoul_item() -> dict[str, str]:
    return {
        "seq": "900001",
        "title": "서울 테스트 공연",
        "area": "서울",
        "sigungu": "",
        "place": "서울시립미술관",
        "realmName": "공연",
        "startDate": _future(10),
        "endDate": _future(30),
    }


def _published_doc() -> dict:
    return {
        "schemaVersion": 1,
        "region": "multi",
        "regions": ["seoul", "chungju"],
        "updatedAt": "2026-12-31T09:00:00+09:00",
        "opportunities": [
            {
                "id": "seoul-culture-old",
                "region": "seoul",
                "type": "ENJOY",
                "title": "서울 이전 공연",
                "meta": {"source": "culture_portal"},
            },
            {
                "id": "chungju-culture-old",
                "region": "chungju",
                "type": "ENJOY",
                "title": "충주 이전 공연",
                "meta": {"source": "culture_portal"},
            },
            {
                "id": "seoul-tour-1",
                "region": "seoul",
                "type": "ENJOY",
                "title": "서울 축제 TourAPI",
                "meta": {"source": "tour_api"},
            },
        ],
    }


class CultureDeadlineTests(unittest.TestCase):
    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        root = Path(tmp.name)
        self.pub = root / "published" / "opportunities.json"
        self.raw = root / "raw"
        self.pub.parent.mkdir(parents=True)
        self.raw.mkdir()
        self.pub.write_text(
            json.dumps(_published_doc(), ensure_ascii=False, indent=2) + "\n",
            encoding="utf-8",
        )

        self._pub = config.PUBLISHED_JSON
        self._raw = config.RAW_DIR
        config.PUBLISHED_JSON = self.pub
        config.RAW_DIR = self.raw

        self._curl = cc._curl
        self._mono = cc._monotonic
        self._sync = publish_regions.sync_published_outputs
        publish_regions.sync_published_outputs = lambda **_k: {
            "region_ids": [],
            "manifest": None,
            "app_asset": None,
        }

        self._env_key = os.environ.get("CULTURE_API_SERVICE_KEY")
        self._env_budget = os.environ.get("CULTURE_TIME_BUDGET_SECONDS")
        os.environ["CULTURE_API_SERVICE_KEY"] = "test-key"
        os.environ["CULTURE_TIME_BUDGET_SECONDS"] = "60"

        self.clock = {"t": 0.0}
        cc._monotonic = lambda: self.clock["t"]

    def tearDown(self) -> None:
        config.PUBLISHED_JSON = self._pub
        config.RAW_DIR = self._raw
        cc._curl = self._curl
        cc._monotonic = self._mono
        publish_regions.sync_published_outputs = self._sync
        cc.clear_deadline()
        for name, value in (
            ("CULTURE_API_SERVICE_KEY", self._env_key),
            ("CULTURE_TIME_BUDGET_SECONDS", self._env_budget),
        ):
            if value is None:
                os.environ.pop(name, None)
            else:
                os.environ[name] = value

    def _status(self) -> dict:
        return json.loads((self.raw / "culture_status.json").read_text(encoding="utf-8"))

    def test_hanging_api_stops_in_budget_and_preserves_bytes(self) -> None:
        """Portal hangs: stop within budget, published stays byte-for-byte."""
        calls = {"n": 0}

        def hanging_curl(_path: str, _params: dict[str, str]) -> bytes:
            calls["n"] += 1
            self.clock["t"] += 20.0  # each request burns its ~20s timeout
            raise RuntimeError("curl: (28) Connection timed out after 20004 ms")

        cc._curl = hanging_curl
        before = self.pub.read_bytes()

        code = cc.main([])

        self.assertEqual(code, 0)  # later steps + commit must still run
        self.assertEqual(self.pub.read_bytes(), before)  # byte-for-byte
        # Budget 60s / 20s per call: a handful of calls, not 34 cities' worth.
        self.assertLessEqual(calls["n"], 6)
        status = self._status()
        self.assertEqual(status["status"], "failed")
        self.assertTrue(status["deadlineHit"])
        self.assertEqual(status["refreshed"], [])
        self.assertIn("seoul", status["preserved"])
        self.assertIn("chungju", status["preserved"])
        self.assertEqual(list(self.pub.parent.glob(".*.tmp*")), [])

    def test_partial_refresh_keeps_unrefreshed_cities(self) -> None:
        """Seoul succeeds before the deadline; every hung city is preserved."""

        def fake_curl(path: str, params: dict[str, str]) -> bytes:
            if path == "detail2":
                self.clock["t"] += 1.0
                return _xml_page([])
            token = str(params.get("keyword") or params.get("sido") or "")
            if token.startswith("서울"):
                self.clock["t"] += 1.0
                return _xml_page([_seoul_item()])
            self.clock["t"] += 20.0
            raise RuntimeError("curl: (28) Connection timed out")

        cc._curl = fake_curl
        code = cc.main([])

        self.assertEqual(code, 0)
        doc = json.loads(self.pub.read_text(encoding="utf-8"))
        ids = [o["id"] for o in doc["opportunities"]]
        self.assertIn("seoul-culture-900001", ids)  # refreshed city replaced
        self.assertNotIn("seoul-culture-old", ids)
        self.assertIn("chungju-culture-old", ids)  # hung city preserved
        self.assertIn("seoul-tour-1", ids)  # non-culture rows untouched
        status = self._status()
        self.assertEqual(status["status"], "partial")
        self.assertEqual(status["refreshed"], ["seoul"])
        self.assertIn("chungju", status["preserved"])
        self.assertTrue(status["published"])

    def test_normal_refresh_updates_culture_rows(self) -> None:
        """Healthy portal: culture rows are refreshed normally."""

        def fixture_curl(path: str, params: dict[str, str]) -> bytes:
            self.clock["t"] += 0.01
            if path == "detail2":
                return _xml_page([])
            token = str(params.get("keyword") or params.get("sido") or "")
            if token.startswith("서울"):
                return _xml_page([_seoul_item()])
            return _xml_page([])  # honest empty elsewhere

        cc._curl = fixture_curl
        code = cc.main([])

        self.assertEqual(code, 0)
        doc = json.loads(self.pub.read_text(encoding="utf-8"))
        ids = [o["id"] for o in doc["opportunities"]]
        self.assertIn("seoul-culture-900001", ids)
        self.assertNotIn("seoul-culture-old", ids)
        # chungju refreshed with an honest empty result → old row replaced away
        self.assertNotIn("chungju-culture-old", ids)
        self.assertIn("seoul-tour-1", ids)
        new_row = next(
            o for o in doc["opportunities"] if o["id"] == "seoul-culture-900001"
        )
        self.assertEqual(new_row["type"], "ENJOY")
        self.assertEqual(new_row["category"], "performance")
        self.assertEqual(new_row["title"], "서울 테스트 공연")
        self.assertEqual((new_row["meta"] or {})["source"], "culture_portal")
        status = self._status()
        self.assertEqual(status["status"], "ok")
        self.assertFalse(status["deadlineHit"])
        self.assertEqual(status["preserved"], [])
        self.assertIn("seoul", status["refreshed"])
        self.assertIn("chungju", status["refreshed"])

    def test_start_marker_survives_a_kill(self) -> None:
        """A killed process leaves status=aborted, never a stale ok."""

        def exploding_curl(_path: str, _params: dict[str, str]) -> bytes:
            raise KeyboardInterrupt  # simulate SIGINT/step kill mid-run

        cc._curl = exploding_curl
        before = self.pub.read_bytes()
        with self.assertRaises(KeyboardInterrupt):
            cc.main([])
        self.assertEqual(self.pub.read_bytes(), before)
        self.assertEqual(self._status()["status"], "aborted")


class WorkflowOrderingTests(unittest.TestCase):
    """The commit step must still run when the culture step dies."""

    def _workflow(self) -> str:
        path = (
            Path(__file__).resolve().parents[2]
            / ".github"
            / "workflows"
            / "daily_worker.yml"
        )
        return path.read_text(encoding="utf-8")

    def test_culture_step_is_bounded_and_non_blocking(self) -> None:
        wf = self._workflow()
        culture = wf.index("Run culture-portal collect")
        next_step = wf.index("Run TourAPI experience APPLY collect")
        commit = wf.index("Commit published data if changed")
        self.assertLess(culture, next_step)
        self.assertLess(next_step, commit)
        block = wf[culture:next_step]
        self.assertIn("continue-on-error: true", block)
        self.assertIn("timeout-minutes: 20", block)
        self.assertIn("CULTURE_TIME_BUDGET_SECONDS", block)

    def test_preserve_issue_step_does_not_block_deploy(self) -> None:
        wf = self._workflow()
        dispatch = wf.index("Dispatch deploy-pages")
        preserve_issue = wf.index("Open issue when culture rows were preserved")
        self.assertLess(dispatch, preserve_issue)


if __name__ == "__main__":
    unittest.main()
