"""Run with: python -m unittest discover -s app/tests -v

Set CABDD_TEST_BASE_URL to test a running local dashboard as well.
"""
import importlib.util
import json
import os
import unittest
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
from pathlib import Path
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("cabdd_server", Path(__file__).resolve().parents[1] / "server.py")
server = importlib.util.module_from_spec(spec)
spec.loader.exec_module(server)


class DateValidationTests(unittest.TestCase):
    def test_valid_dates_and_leap_day(self):
        self.assertEqual(server.parse_bilan_dates({"debut": ["2024-02-29"], "fin": ["2024-03-01"]}),
                         ["2024-02-29", "2024-03-01"])

    def test_reject_invalid_dates_and_injection_before_query(self):
        for params in (
            {},
            {"debut": ["2026-02-30"], "fin": ["2026-03-01"]},
            {"debut": ["2026-02-03"], "fin": ["2026-02-01"]},
            {"debut": ["2026-02-01", "2026-02-02"], "fin": ["2026-02-03"]},
            {"debut": ["2026-02-01'; SELECT pg_sleep(1); --"], "fin": ["2026-02-02"]},
            {"debut": ["2026-01-01"], "fin": ["2030-01-01"]},
        ):
            with self.subTest(params=params), patch.object(server, "json_query") as query:
                with self.assertRaises(server.InputError):
                    server.api_bilan(params)
                query.assert_not_called()

    def test_canonical_dates_only_in_sql(self):
        with patch.object(server, "json_query", return_value={}) as query:
            server.api_bilan({"debut": ["2026-02-01"], "fin": ["2026-02-02"]})
            sql = query.call_args.args[0]
            self.assertIn("DATE '2026-02-01'", sql)
            self.assertIn("DATE '2026-02-02'", sql)

    def test_missing_psql_is_reported(self):
        with patch.object(server, "PSQL", "__cabdd_no_such_executable__"):
            with self.assertRaises(server.DatabaseError):
                server.query("SELECT 1")


@unittest.skipUnless(os.environ.get("CABDD_TEST_BASE_URL"), "Set CABDD_TEST_BASE_URL to run HTTP integration tests")
class HttpIntegrationTests(unittest.TestCase):
    def get_json(self, path):
        with urllib.request.urlopen(os.environ["CABDD_TEST_BASE_URL"].rstrip("/") + path, timeout=90) as response:
            return json.load(response)

    def test_dashboard_data_is_consistent(self):
        kpi = self.get_json("/api/kpi")
        zones = self.get_json("/api/zones")
        stations = self.get_json("/api/stations")
        self.assertEqual(kpi["valides"], zones["zone1"]["total"] + zones["zone2"]["total"])
        self.assertEqual(kpi["stations"], len(stations))
        self.assertEqual(kpi["capteurs"], sum(station["capteurs"] for station in stations))
        for zone in zones.values():
            self.assertEqual(zone["total"], sum(zone["types"].values()))

    def test_bilan_xml(self):
        result = self.get_json("/api/bilan?debut=2026-02-01&fin=2026-02-02")
        root = ET.fromstring(result["xml"])
        self.assertEqual(root.tag, "bilanjournalier")
        self.assertEqual(len(root.findall("jour")), 2)

    def test_invalid_and_injected_dates_return_400(self):
        for debut, fin in (("2026-02-03", "2026-02-01"),
                           ("2026-02-01', DATE '2026-02-01'); SELECT pg_sleep(1); --", "2026-02-02")):
            params = urllib.parse.urlencode({"debut": debut, "fin": fin})
            with self.subTest(debut=debut), self.assertRaises(urllib.error.HTTPError) as caught:
                self.get_json("/api/bilan?" + params)
            self.assertEqual(caught.exception.code, 400)

    def test_zone_plan_is_explicit_and_local_plan_exists(self):
        plans = self.get_json("/api/explain")
        self.assertIn("Foreign Scan", plans["global"])
        self.assertIn("z1_mes", plans["zone1"])
        self.assertNotIn("z2_mes", plans["zone1"])
        self.assertIn("mesure_hydro_2026_02", plans["local"])


if __name__ == "__main__":
    unittest.main()
