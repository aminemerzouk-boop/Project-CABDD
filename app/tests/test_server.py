"""Run with: python -m unittest discover -s app/tests -v

Set CABDD_TEST_BASE_URL to test a running local dashboard as well.
"""
import importlib.util
import json
import os
import unittest
from html.parser import HTMLParser
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
from pathlib import Path
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("cabdd_server", Path(__file__).resolve().parents[1] / "server.py")
server = importlib.util.module_from_spec(spec)
spec.loader.exec_module(server)


class PlanHelpMarkupTests(unittest.TestCase):
    def test_each_plan_has_a_collapsed_help_panel(self):
        class Collector(HTMLParser):
            def __init__(self):
                super().__init__()
                self.buttons = []
                self.ids = set()

            def handle_starttag(self, tag, attrs):
                attrs = dict(attrs)
                if "id" in attrs:
                    self.ids.add(attrs["id"])
                if tag == "button" and "plan-help-button" in attrs.get("class", "").split():
                    self.buttons.append(attrs)

        collector = Collector()
        collector.feed((Path(__file__).resolve().parents[1] / "static" / "index.html").read_text(encoding="utf-8"))
        self.assertEqual({button["data-help"] for button in collector.buttons}, {"global", "zone1", "local"})
        for button in collector.buttons:
            self.assertEqual(button.get("aria-expanded"), "false")
            self.assertIn(button.get("aria-controls"), collector.ids)
            self.assertIn("observation-" + button["data-help"], collector.ids)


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


class NewEndpointValidationTests(unittest.TestCase):
    def test_station_code_is_hex_encoded_in_sql(self):
        code = "a' OR '1"
        with patch.object(server, "json_query", return_value=None) as query:
            server.api_station({"code": [code]})
            sql = query.call_args.args[0]
            self.assertNotIn(code, sql)
            self.assertIn(code.encode("utf-8").hex(), sql)

    def test_invalid_station_or_filter_never_calls_database(self):
        cases = (
            (server.api_station, {}),
            (server.api_station, {"code": ["X" * 11]}),
            (server.api_station, {"code": ["a", "b"]}),
            (server.api_isolees, {"motif": ["doublon' OR true --"]}),
            (server.api_isolees, {"offset": ["-1"]}),
            (server.api_isolees, {"offset": ["0; SELECT 1"]}),
            (server.api_isolees, {"motif": ["tous", "doublon"]}),
        )
        for function, params in cases:
            with self.subTest(params=params), patch.object(server, "json_query") as query:
                with self.assertRaises(server.InputError):
                    function(params)
                query.assert_not_called()


class DemoValidationTests(unittest.TestCase):
    def test_routing_sql_is_rollback_only_and_escapes_code(self):
        code = "x' OR 1=1"
        with patch.object(server, "json_query", return_value={}) as query:
            server.api_test_routage({"capteur": code, "instant": "2026-02-01T23:58", "temperature": "20"})
            sql = query.call_args.args[0]
            self.assertNotIn(code, sql)
            self.assertIn(code.encode().hex(), sql)
            self.assertIn("BEGIN;", sql)
            self.assertTrue(sql.strip().endswith("ROLLBACK;"))

    def test_reject_invalid_inputs_without_query(self):
        cases = (
            (server.api_test_routage, {"capteur": "BJ-01-T1", "instant": "bad", "temperature": "20"}),
            (server.api_test_routage, {"capteur": "BJ-01-T1", "instant": "2026-02-01T23:58", "temperature": "20; DROP TABLE station"}),
            (server.api_test_routage, {"capteur": "BJ-01-T1", "instant": "2026-02-01T23:58", "temperature": "NaN"}),
            (server.api_test_routage, {"capteur": "BJ-01-T1", "instant": "2026-02-01T23:58", "temperature": 20}),
            (server.api_lot, {"id": ["1; SELECT 1"]}),
            (server.api_mesures, {"capteur": ["BJ-01-T1"], "debut": ["2026-02-01"], "fin": ["2026-02-03"], "offset": ["-1"]}),
            (server.api_operations, {"station1": ["BJ-01"], "station2": ["SE-01"], "temperature": ["1e99"]}),
        )
        for function, params in cases:
            with self.subTest(params=params), patch.object(server, "json_query") as query:
                with self.assertRaises(server.InputError):
                    function(params)
                query.assert_not_called()


class ExtendedOperationsTests(unittest.TestCase):
    def test_position_coordinates_and_object_queries_are_validated(self):
        positions = {key: [value] for key, value in {"lat1": "36.123456", "lon1": "5.123456", "alt1": "0", "lat2": "36.2", "lon2": "5.4", "alt2": "0"}.items()}
        objects = {key: [value] for key, value in {"temperature": "20", "pm25": "30.5", "pm10": "60", "no2": "80", "humidite": "0", "pluie": "25.4"}.items()}
        with patch.object(server, "json_query", return_value={}) as query:
            server.api_distance_positions(positions)
            self.assertIn("36.123456", query.call_args.args[0])
            server.api_operations_objets(objects)
            self.assertIn("point_de_rosee", query.call_args.args[0])
            self.assertIn("seuils_franchis", query.call_args.args[0])
        for function, valid, field, bad in ((server.api_distance_positions, positions, "lat1", "91"),
                                             (server.api_distance_positions, positions, "lat1", "1;DROP TABLE station"),
                                             (server.api_distance_positions, positions, "lat1", "1.1234567"),
                                             (server.api_operations_objets, objects, "humidite", "101"),
                                             (server.api_operations_objets, objects, "pm25", "NaN")):
            invalid = dict(valid, **{field: [bad]})
            with self.subTest(field=field, bad=bad), patch.object(server, "json_query") as query:
                with self.assertRaises(server.InputError):
                    function(invalid)
                query.assert_not_called()

    def test_routing_types_are_allowlisted_and_transaction_rolled_back(self):
        for kind, values, table in (("air", {"pm25": "20", "pm10": "40", "no2": "30"}, "mesure_air"),
                                     ("hydro", {"humidite": "55", "pluie": "0"}, "mesure_hydro")):
            with self.subTest(kind=kind), patch.object(server, "json_query", return_value={}) as query:
                server.api_test_routage({"capteur": "BJ-01-A1", "instant": "2026-02-01T23:58", "type": kind, "valeurs": values})
                sql = query.call_args.args[0]
                self.assertIn("INSERT INTO " + table, sql)
                self.assertTrue(sql.strip().endswith("ROLLBACK;"))
        for kind, values in (("air; DROP TABLE station", {}), ("air", {"pm25": "1; SELECT 1", "pm10": "2", "no2": "3"}),
                             ("hydro", {"humidite": "55"})):
            with self.subTest(kind=kind), patch.object(server, "json_query") as query:
                with self.assertRaises(server.InputError):
                    server.api_test_routage({"capteur": "BJ-01-A1", "instant": "2026-02-01T23:58", "type": kind, "valeurs": values})
                query.assert_not_called()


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

    def test_station_sensors_match_centre_reference(self):
        stations = self.get_json("/api/stations")
        self.assertGreater(len(stations), 0)
        station = stations[0]
        details = self.get_json("/api/station?" + urllib.parse.urlencode({"code": station["code"]}))
        self.assertEqual(details["code"], station["code"])
        self.assertEqual(details["zone"], station["zone"])
        self.assertEqual(len(details["capteurs"]), station["capteurs"])
        self.assertTrue(all(sensor["code"] and sensor["type"] for sensor in details["capteurs"]))

    def test_isolation_counts_filter_and_pagination(self):
        first = self.get_json("/api/isolees?motif=tous&offset=0")
        kpi = self.get_json("/api/kpi")
        self.assertEqual(first["total"], kpi["isolees"])
        self.assertEqual(sum(first["comptes"].values()), first["total"])
        self.assertLessEqual(len(first["lignes"]), first["limite"])
        if first["total"] > first["limite"]:
            second = self.get_json("/api/isolees?motif=tous&offset=20")
            self.assertTrue({row["id_rejet"] for row in first["lignes"]}.isdisjoint(
                {row["id_rejet"] for row in second["lignes"]}))
        for motif, count in first["comptes"].items():
            filtered = self.get_json("/api/isolees?" + urllib.parse.urlencode({"motif": motif, "offset": 0}))
            self.assertEqual(filtered["total"], count)
            self.assertTrue(all(row["motif"] == motif and row["mesure_xml"] for row in filtered["lignes"]))
        empty = self.get_json("/api/isolees?motif=tous&offset=999999")
        self.assertEqual(empty["lignes"], [])

    def test_station_not_found_and_invalid_parameters(self):
        for path, status in (("/api/station?code=NO-STATION", 404),
                             ("/api/station?code=", 400),
                             ("/api/isolees?motif=bad", 400),
                             ("/api/isolees?offset=-1", 400),
                             ("/api/isolees?motif=tous&motif=doublon", 400)):
            with self.subTest(path=path), self.assertRaises(urllib.error.HTTPError) as caught:
                self.get_json(path)
            self.assertEqual(caught.exception.code, status)

    def post_json(self, path, data):
        url = os.environ["CABDD_TEST_BASE_URL"].rstrip("/") + path
        request = urllib.request.Request(url, data=json.dumps(data).encode("utf-8"), headers={"Content-Type": "application/json"})
        with urllib.request.urlopen(request, timeout=90) as response:
            return json.load(response)

    def test_mesures_and_operations(self):
        sensors = self.get_json("/api/capteurs")
        self.assertTrue(any(sensor["code"] == "BJ-01-H1" for sensor in sensors))
        first = self.get_json("/api/mesures?capteur=BJ-01-H1&debut=2026-02-01&fin=2026-02-07&offset=0")
        second = self.get_json("/api/mesures?capteur=BJ-01-H1&debut=2026-02-01&fin=2026-02-07&offset=20")
        self.assertTrue(first["suivant"])
        self.assertEqual(len(first["lignes"]), 20)
        self.assertTrue(all(row["zone"] == 1 and row["type"] == "hydro" and "humidite" in row["valeurs"] for row in first["lignes"]))
        self.assertTrue({row["id"] for row in first["lignes"]}.isdisjoint({row["id"] for row in second["lignes"]}))
        ops = self.get_json("/api/operations?station1=BJ-01&station2=SE-01&temperature=41.2")
        self.assertEqual(ops["distance_km"], 71.265)
        self.assertEqual(ops["fahrenheit"], 106.16)
        self.assertTrue(ops["depasse"])

    def test_lot_counts_and_xml(self):
        lot = self.get_json("/api/lot?id=1")
        root = ET.fromstring(lot["xml"])
        self.assertEqual(root.tag, "lot")
        self.assertEqual(lot["station"], root.get("station"))
        self.assertEqual(lot["valides_total"] + lot["isolees_total"], len(root.findall("mesure")))
        self.assertEqual((lot["valides_total"], lot["isolees_total"]), (22, 2))
        with self.assertRaises(urllib.error.HTTPError) as caught:
            self.get_json("/api/lot?id=99999999")
        self.assertEqual(caught.exception.code, 404)

    def test_routing_rollback_and_rejections(self):
        before = self.get_json("/api/kpi")["valides"]
        for code, zone in (("BJ-01-T1", 1), ("BB-01-T1", 2)):
            payload = {"capteur": code, "instant": "2026-02-01T23:58:09", "temperature": "20"}
            result = self.post_json("/api/test-routage", payload)
            self.assertTrue(result["acceptee"])
            self.assertEqual((result["zone1"], result["zone2"]), (zone == 1, zone == 2))
            after = self.get_json("/api/mesures?" + urllib.parse.urlencode({"capteur": code, "debut": "2026-02-01", "fin": "2026-02-01"}))
            self.assertNotIn(result["id"], {row["id"] for row in after["lignes"]})
        for code, instant, value, expected in (
            ("BJ-01-T1", "2026-02-01T23:58:09", "61", "23514"),
            ("BJ-01-A1", "2026-02-01T23:58:09", "20", "23514"),
            ("UNKNOWN", "2026-02-01T23:58:09", "20", "23503"),
            ("BJ-01-T1", "2026-01-01T00:00:00", "20", "23505"),
            ("JJ-02-T1", "2026-03-18T21:00:00", "20", "23514"),
        ):
            with self.subTest(code=code, instant=instant, value=value):
                result = self.post_json("/api/test-routage", {"capteur": code, "instant": instant, "temperature": value})
                self.assertFalse(result["acceptee"])
                self.assertEqual(result["sqlstate"], expected)
        self.assertEqual(self.get_json("/api/kpi")["valides"], before)

    def test_extended_object_functions_and_positions(self):
        params = {"temperature": "20", "pm25": "30.5", "pm10": "60", "no2": "80", "humidite": "60", "pluie": "25.4"}
        result = self.get_json("/api/operations-objets?" + urllib.parse.urlencode(params))
        self.assertTrue(result["air_depasse"])
        self.assertTrue(result["hydro_depasse"])
        self.assertEqual(result["pluie_pouces"], 1)
        self.assertEqual(result["point_rosee"], 11.99)
        self.assertTrue(any(item["type"] == "air" and item["grandeur"] == "pm25" for item in result["franchis"]))
        params["humidite"] = "0"
        self.assertIsNone(self.get_json("/api/operations-objets?" + urllib.parse.urlencode(params))["point_rosee"])
        coords = {"lat1": "36.700001", "lon1": "5.1", "alt1": "0", "lat2": "36.2", "lon2": "5.4", "alt2": "0"}
        self.assertAlmostEqual(self.get_json("/api/distance-positions?" + urllib.parse.urlencode(coords))["distance_km"], 61.734, places=2)
        coords["lon2"] = "181"
        with self.assertRaises(urllib.error.HTTPError) as caught:
            self.get_json("/api/distance-positions?" + urllib.parse.urlencode(coords))
        self.assertEqual(caught.exception.code, 400)

    def test_extended_routing_both_zones_and_rejections(self):
        before = self.get_json("/api/kpi")["valides"]
        cases = (("BJ-01-A1", "air", {"pm25": "20", "pm10": "40", "no2": "30"}, 1),
                 ("BB-01-A1", "air", {"pm25": "20", "pm10": "40", "no2": "30"}, 2),
                 ("BJ-01-H1", "hydro", {"humidite": "55", "pluie": "0"}, 1),
                 ("BB-01-H1", "hydro", {"humidite": "55", "pluie": "0"}, 2))
        for code, kind, values, zone in cases:
            with self.subTest(code=code):
                result = self.post_json("/api/test-routage", {"capteur": code, "instant": "2026-02-01T23:58:19", "type": kind, "valeurs": values})
                self.assertTrue(result["acceptee"])
                self.assertEqual((result["zone1"], result["zone2"]), (zone == 1, zone == 2))
                rows = self.get_json("/api/mesures?" + urllib.parse.urlencode({"capteur": code, "debut": "2026-02-01", "fin": "2026-02-01"}))["lignes"]
                self.assertNotIn(result["id"], {row["id"] for row in rows})
        for code, kind, values in (("BJ-01-A1", "air", {"pm25": "501", "pm10": "40", "no2": "30"}),
                                    ("BB-01-H1", "hydro", {"humidite": "101", "pluie": "0"}),
                                    ("BJ-01-T1", "air", {"pm25": "20", "pm10": "40", "no2": "30"})):
            with self.subTest(code=code, kind=kind):
                result = self.post_json("/api/test-routage", {"capteur": code, "instant": "2026-02-01T23:58:19", "type": kind, "valeurs": values})
                self.assertFalse(result["acceptee"])
                self.assertEqual(result["sqlstate"], "23514")
        self.assertEqual(self.get_json("/api/kpi")["valides"], before)

    def test_demo_invalid_request_and_json_content_type(self):
        base = os.environ["CABDD_TEST_BASE_URL"].rstrip("/")
        for path in ("/api/lot?id=0", "/api/operations?station1=BJ-01&station2=SE-01&temperature=NaN", "/api/mesures?capteur=BJ-01-T1&debut=2026-02-03&fin=2026-02-01"):
            with self.subTest(path=path), self.assertRaises(urllib.error.HTTPError) as caught:
                self.get_json(path)
            self.assertEqual(caught.exception.code, 400)
        request = urllib.request.Request(base + "/api/test-routage", data=b"x", headers={"Content-Type": "text/plain"})
        with self.assertRaises(urllib.error.HTTPError) as caught:
            urllib.request.urlopen(request)
        self.assertEqual(caught.exception.code, 415)

    def test_zone_plan_is_explicit_and_local_plan_exists(self):
        plans = self.get_json("/api/explain")
        self.assertIn("Foreign Scan", plans["global"])
        self.assertIn("z1_mes", plans["zone1"])
        self.assertNotIn("z2_mes", plans["zone1"])
        self.assertIn("mesure_hydro_2026_02", plans["local"])


if __name__ == "__main__":
    unittest.main()
