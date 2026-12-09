#!/usr/bin/env python3
"""Serve the CABDD dashboard and read-only PostgreSQL endpoints."""
import json
import os
import re
import subprocess
from datetime import date
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

ROOT = Path(__file__).resolve().parent
STATIC = ROOT / "static"
PSQL = os.environ.get("PSQL", "psql")
PGHOST = os.environ.get("PGHOST", "127.0.0.1")
PGPORT = os.environ.get("PGPORT", "5432")
PGUSER = os.environ.get("PGUSER", "postgres")
PGPASSWORD = os.environ.get("PGPASSWORD", "postgres")
PORT = int(os.environ.get("PORT", "8000"))
BIND_HOST = os.environ.get("BIND_HOST", "127.0.0.1")


class DatabaseError(Exception):
    pass


class InputError(Exception):
    pass


def query(sql, db="centre"):
    env = dict(os.environ, PGPASSWORD=PGPASSWORD, PGCLIENTENCODING="UTF8", PGCONNECT_TIMEOUT="5")
    try:
        proc = subprocess.run(
            [PSQL, "-X", "-h", PGHOST, "-p", PGPORT, "-U", PGUSER, "-d", db,
             "-t", "-A", "-v", "ON_ERROR_STOP=1", "-c", sql],
            capture_output=True, text=True, encoding="utf-8", errors="replace", env=env, timeout=60,
        )
    except FileNotFoundError as exc:
        raise DatabaseError("Client psql introuvable. V\u00e9rifiez le PATH ou la variable PSQL.") from exc
    except subprocess.TimeoutExpired as exc:
        raise DatabaseError("La requ\u00eate a expir\u00e9. V\u00e9rifiez PostgreSQL et les zones.") from exc
    except OSError as exc:
        raise DatabaseError("Impossible de lancer le client psql.") from exc
    if proc.returncode:
        raise DatabaseError("Requ\u00eate PostgreSQL impossible. V\u00e9rifiez la connexion et les scripts 01 \u00e0 09.")
    return proc.stdout.strip()


def json_query(sql, db="centre"):
    return json.loads(query(sql, db))


def api_kpi():
    return json_query("""
        SELECT json_build_object(
          'valides', (SELECT count(*) FROM mesure),
          'valides_lots', (SELECT count(*) FROM mesure WHERE id_lot IS NOT NULL),
          'isolees', (SELECT count(*) FROM mesure_isolee),
          'stations', (SELECT count(*) FROM station),
          'capteurs', (SELECT count(*) FROM capteur),
          'lots', (SELECT count(*) FROM lot_brut))::text
    """)


def api_zones():
    return json_query("""
        WITH totaux AS (
          SELECT 1 AS zone, 'temperature' AS type, count(*) AS n FROM z1_mes.mesure_temperature
          UNION ALL SELECT 1, 'air', count(*) FROM z1_mes.mesure_air
          UNION ALL SELECT 1, 'hydro', count(*) FROM z1_mes.mesure_hydro
          UNION ALL SELECT 2, 'temperature', count(*) FROM z2_mes.mesure_temperature
          UNION ALL SELECT 2, 'air', count(*) FROM z2_mes.mesure_air
          UNION ALL SELECT 2, 'hydro', count(*) FROM z2_mes.mesure_hydro
        ), zones AS (
          SELECT zone, sum(n) AS total, json_object_agg(type, n) AS types
          FROM totaux GROUP BY zone
        )
        SELECT json_object_agg('zone' || zone, json_build_object('total', total, 'types', types))::text FROM zones
    """)


def api_stations():
    return json_query("""
        SELECT coalesce(json_agg(json_build_object(
          'code', s.code_station, 'nom', s.nom, 'wilaya', s.wilaya,
          'zone', s.zone, 'capteurs', s.capteurs) ORDER BY s.zone, s.code_station), '[]'::json)::text
        FROM (
          SELECT st.code_station, st.nom, st.wilaya, st.zone, count(c.code_capteur) AS capteurs
          FROM station st LEFT JOIN capteur c ON c.code_station = st.code_station
          GROUP BY st.code_station, st.nom, st.wilaya, st.zone
        ) s
    """)



ISOLATION_MOTIFS = frozenset(("valeur_impossible", "valeur_manquante", "format_invalide", "capteur_inconnu", "doublon"))
PAGE_SIZE = 20


def one_param(params, key, default=""):
    values = params.get(key, [default])
    if len(values) != 1:
        raise InputError("Parametre invalide.")
    return values[0]


def api_station(params):
    code = one_param(params, "code")
    if not code or len(code) > 10 or "\x00" in code:
        raise InputError("Code station invalide.")
    # Encode user input as hex, then decode inside PostgreSQL, without SQL quoting.
    code_hex = code.encode("utf-8").hex()
    return json_query("""
        SELECT COALESCE((SELECT json_build_object(
          'code', s.code_station, 'nom', s.nom, 'wilaya', s.wilaya, 'zone', s.zone,
          'capteurs', COALESCE((SELECT json_agg(json_build_object(
              'code', c.code_capteur, 'type', c.type_capteur, 'etat', c.etat,
              'mise_en_service', c.date_mise_en_service, 'retrait', c.date_retrait
            ) ORDER BY c.code_capteur) FROM capteur c WHERE c.code_station = s.code_station), '[]'::json)
        ) FROM station s WHERE s.code_station = convert_from(decode('%s', 'hex'), 'UTF8')), 'null'::json)::text
    """ % code_hex)


def api_isolees(params):
    motif = one_param(params, "motif", "tous")
    offset_text = one_param(params, "offset", "0")
    if motif != "tous" and motif not in ISOLATION_MOTIFS:
        raise InputError("Motif invalide.")
    if not re.fullmatch(r"[0-9]{1,8}", offset_text):
        raise InputError("Position de page invalide.")
    offset = int(offset_text)
    # The only interpolated SQL fragment comes from a fixed allowlist.
    condition = "TRUE" if motif == "tous" else "motif = '%s'" % motif
    return json_query("""
        WITH counts AS (SELECT motif::text AS motif, count(*) AS n FROM mesure_isolee GROUP BY motif),
        page AS (
          SELECT id_rejet, id_lot, code_station_lot, code_capteur_txt, instant_txt,
                 motif::text AS motif, detail_motif, mesure_xml::text AS mesure_xml
          FROM mesure_isolee WHERE %s ORDER BY id_rejet LIMIT %d OFFSET %d
        )
        SELECT json_build_object(
          'total', (SELECT count(*) FROM mesure_isolee WHERE %s),
          'comptes', COALESCE((SELECT json_object_agg(motif, n) FROM counts), '{}'::json),
          'lignes', COALESCE((SELECT json_agg(row_to_json(page) ORDER BY id_rejet) FROM page), '[]'::json),
          'offset', %d, 'limite', %d)::text
    """ % (condition, PAGE_SIZE, offset, condition, offset, PAGE_SIZE))

def parse_bilan_dates(params):
    values = []
    for name in ("debut", "fin"):
        value = params.get(name, [""])
        if len(value) != 1 or not re.fullmatch(r"\d{4}-\d{2}-\d{2}", value[0]):
            raise InputError("Indiquez deux dates valides au format AAAA-MM-JJ.")
        try:
            values.append(date.fromisoformat(value[0]))
        except ValueError as exc:
            raise InputError("Indiquez deux dates valides au format AAAA-MM-JJ.") from exc
    if values[0] > values[1]:
        raise InputError("La date de d\u00e9but doit pr\u00e9c\u00e9der ou \u00eatre \u00e9gale \u00e0 la date de fin.")
    if (values[1] - values[0]).days > 366:
        raise InputError("La p\u00e9riode ne doit pas d\u00e9passer 367 jours inclus.")
    return [d.isoformat() for d in values]


def api_bilan(params):
    debut, fin = parse_bilan_dates(params)
    # Only canonical ISO dates, parsed by datetime, reach this SQL statement.
    return json_query(
        "SELECT json_build_object('debut', DATE '%s', 'fin', DATE '%s', 'xml', "
        "generer_bilan_journalier_xml(DATE '%s', DATE '%s')::text)::text"
        % (debut, fin, debut, fin)
    )


def api_explain():
    period = " WHERE code_capteur LIKE 'BJ-%' AND instant_mesure >= DATE '2026-02-01' AND instant_mesure < DATE '2026-03-01'"
    explain = "EXPLAIN (ANALYZE, VERBOSE, BUFFERS) SELECT count(*) FROM "
    return {
        "global": query(explain + "mesure_hydro" + period),
        "zone1": query(explain + "z1_mes.mesure_hydro" + period),
        "local": query(explain + "mesure_hydro" + period, "zone1"),
    }


CONTENT_TYPES = {".html": "text/html; charset=utf-8", ".css": "text/css; charset=utf-8",
                 ".js": "text/javascript; charset=utf-8", ".svg": "image/svg+xml"}


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def _json(self, obj, code=200):
        body = json.dumps(obj, ensure_ascii=True).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _static(self, path):
        name = {"/": "index.html", "/index.html": "index.html", "/style.css": "style.css", "/app.js": "app.js"}.get(path)
        if not name:
            self.send_error(404)
            return
        f = STATIC / name
        body = f.read_bytes()
        self.send_response(200)
        self.send_header("Content-Type", CONTENT_TYPES[f.suffix])
        self.send_header("Content-Length", str(len(body)))
        self.send_header("X-Content-Type-Options", "nosniff")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        url = urlparse(self.path)
        try:
            if url.path == "/api/kpi":
                self._json(api_kpi())
            elif url.path == "/api/zones":
                self._json(api_zones())
            elif url.path == "/api/stations":
                self._json(api_stations())
            elif url.path == "/api/station":
                result = api_station(parse_qs(url.query, keep_blank_values=True))
                if result is None:
                    self._json({"error": "Station introuvable."}, 404)
                else:
                    self._json(result)
            elif url.path == "/api/isolees":
                self._json(api_isolees(parse_qs(url.query, keep_blank_values=True)))
            elif url.path == "/api/bilan":
                self._json(api_bilan(parse_qs(url.query, keep_blank_values=True)))
            elif url.path == "/api/explain":
                self._json(api_explain())
            elif url.path.startswith("/api/"):
                self._json({"error": "Endpoint inconnu."}, 404)
            else:
                self._static(url.path)
        except InputError as exc:
            self._json({"error": str(exc)}, 400)
        except (DatabaseError, ValueError) as exc:
            self._json({"error": str(exc)}, 503)


if __name__ == "__main__":
    print(f"CABDD dashboard: http://{BIND_HOST}:{PORT} (PG {PGHOST}:{PGPORT}/{PGUSER})")
    ThreadingHTTPServer((BIND_HOST, PORT), Handler).serve_forever()
