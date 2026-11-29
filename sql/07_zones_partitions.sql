-- ============================================================================
-- Script 07 : Schémas des zones zone1 & zone2, partitionnement MENSUEL et IDs
-- Mini-projet CABDD (ING 4 GL) — Variante A
-- Binôme : Merzouk Amine & Megharba Samou
-- Responsable : Megharba Samou (partitions + schéma) & Merzouk Amine (IDs)
-- Exécution :
--   psql -d zone1 -v zone_num=1 -f sql/07_zones_partitions.sql
--   psql -d zone2 -v zone_num=2 -f sql/07_zones_partitions.sql
-- ============================================================================

-- Rejouer 07 sur une zone qui contient deja des mesures ne constitue pas une
-- migration des anciennes sequences miroir. Interdire ce cas avant toute
-- modification : reconstruire les bases de test ou preparer une migration
-- specifique apres sauvegarde, sans ecritures concurrentes.
DO $$
DECLARE
    v_table text;
    v_existe boolean;
BEGIN
    FOREACH v_table IN ARRAY ARRAY['mesure_temperature', 'mesure_air', 'mesure_hydro'] LOOP
        IF to_regclass('public.' || v_table) IS NOT NULL THEN
            EXECUTE format('SELECT EXISTS (SELECT 1 FROM public.%I)', v_table) INTO v_existe;
            IF v_existe THEN
                RAISE EXCEPTION 'La zone contient deja des mesures : ne pas rejouer 07 sans migration et sauvegarde';
            END IF;
        END IF;
    END LOOP;
END $$;

-- ----------------------------------------------------------------------------
-- 1. Types composes + copie locale du referentiel
-- ----------------------------------------------------------------------------
-- Types idempotents pour une zone sans mesures.
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 't_position') THEN
    CREATE TYPE t_position AS (latitude NUMERIC(9,6), longitude NUMERIC(9,6), altitude NUMERIC(7,2));
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 't_qualite_air') THEN
    CREATE TYPE t_qualite_air AS (pm25 NUMERIC(7,2), pm10 NUMERIC(7,2), no2 NUMERIC(7,2));
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 't_hydrometrie') THEN
    CREATE TYPE t_hydrometrie AS (humidite NUMERIC(5,2), pluie NUMERIC(7,2));
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'borne_seuil_enum') THEN
    CREATE TYPE borne_seuil_enum AS ENUM ('min','max');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'motif_rejet_enum') THEN
    CREATE TYPE motif_rejet_enum AS ENUM ('valeur_impossible','valeur_manquante','format_invalide','capteur_inconnu','doublon');
  END IF;
END $$;

CREATE TABLE IF NOT EXISTS station (code_station VARCHAR(10) PRIMARY KEY, nom VARCHAR(100) NOT NULL,
  wilaya VARCHAR(60) NOT NULL, zone SMALLINT NOT NULL CHECK (zone IN (1,2)), position t_position NOT NULL,
  CONSTRAINT pos_ok CHECK ((position).latitude BETWEEN -90 AND 90 AND (position).longitude BETWEEN -180 AND 180));
CREATE TABLE IF NOT EXISTS capteur (code_capteur VARCHAR(15) PRIMARY KEY, code_station VARCHAR(10) NOT NULL REFERENCES station(code_station),
  type_capteur VARCHAR(20) NOT NULL CHECK (type_capteur IN ('temperature','air','hydro')),
  date_mise_en_service DATE NOT NULL, date_retrait DATE, etat VARCHAR(30) NOT NULL);
DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_class WHERE relname='capteur_temperature') THEN CREATE TABLE capteur_temperature () INHERITS (capteur); END IF; END $$;
DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_class WHERE relname='capteur_air') THEN CREATE TABLE capteur_air () INHERITS (capteur); END IF; END $$;
DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_class WHERE relname='capteur_hydro') THEN CREATE TABLE capteur_hydro () INHERITS (capteur); END IF; END $$;
CREATE TABLE IF NOT EXISTS seuil_alerte (id_seuil SERIAL PRIMARY KEY, type_capteur VARCHAR(20) NOT NULL,
  grandeur VARCHAR(30) NOT NULL, borne borne_seuil_enum NOT NULL, valeur NUMERIC(10,2) NOT NULL, unite VARCHAR(20) NOT NULL);

-- ----------------------------------------------------------------------------
-- 2. Séquence d'identifiants UNIQUE sur tout le réseau (Merzouk Amine) :
--    zone1 -> IDs IMPAIRS (INCREMENT 2 START 1), zone2 -> IDs PAIRS (START 2)
-- ----------------------------------------------------------------------------
CREATE SEQUENCE IF NOT EXISTS seq_mesure INCREMENT BY 2 START WITH :zone_num;
SELECT set_config('cabdd.zone_num', :'zone_num', false);
DO $$
DECLARE
    v_zone integer := current_setting('cabdd.zone_num')::integer;
    v_increment bigint;
    v_cycle boolean;
    v_last bigint;
BEGIN
    SELECT seqincrement, seqcycle INTO STRICT v_increment, v_cycle
    FROM pg_sequence WHERE seqrelid = 'public.seq_mesure'::regclass;
    SELECT last_value INTO v_last FROM public.seq_mesure;
    IF v_zone NOT IN (1, 2) OR v_increment <> 2 OR v_cycle OR mod(v_last, 2) <> mod(v_zone, 2) THEN
        RAISE EXCEPTION 'Sequence seq_mesure incompatible avec la zone % : verifier parite, increment et absence de cycle', v_zone;
    END IF;
END $$;

-- ----------------------------------------------------------------------------
-- 3. Tables de mesures PARTITIONNÉES PAR MOIS (Variante A)
--    Trois tables typées, partitionnées par RANGE sur instant_mesure.
--    La clé primaire inclut la clé de partition (exigence PostgreSQL).
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS mesure_temperature (
    id_mesure BIGINT NOT NULL DEFAULT nextval('seq_mesure'),
    code_capteur VARCHAR(15) NOT NULL,  -- FK vers parent INHERITS non fiable : verif_zone() + CHECK couvrent l'intégrité
    instant_mesure TIMESTAMP NOT NULL,
    temperature NUMERIC(5,2) CHECK (temperature BETWEEN -60 AND 65),
    id_lot INT,
    PRIMARY KEY (id_mesure, instant_mesure)
) PARTITION BY RANGE (instant_mesure);

CREATE TABLE IF NOT EXISTS mesure_air (
    id_mesure BIGINT NOT NULL DEFAULT nextval('seq_mesure'),
    code_capteur VARCHAR(15) NOT NULL,  -- FK vers parent INHERITS non fiable : verif_zone() + CHECK couvrent l'intégrité
    instant_mesure TIMESTAMP NOT NULL,
    valeurs_air t_qualite_air,
    id_lot INT,
    PRIMARY KEY (id_mesure, instant_mesure),
    CONSTRAINT air_ok CHECK ((valeurs_air).pm25 >= 0 AND (valeurs_air).pm10 >= 0 AND (valeurs_air).no2 >= 0)
) PARTITION BY RANGE (instant_mesure);

CREATE TABLE IF NOT EXISTS mesure_hydro (
    id_mesure BIGINT NOT NULL,
    code_capteur VARCHAR(15) NOT NULL,  -- FK vers parent INHERITS non fiable : verif_zone() + CHECK couvrent l'intégrité
    instant_mesure TIMESTAMP NOT NULL,
    valeurs_hydro t_hydrometrie,
    id_lot INT,
    PRIMARY KEY (id_mesure, instant_mesure),
    CONSTRAINT hydro_ok CHECK ((valeurs_hydro).humidite BETWEEN 0 AND 100 AND (valeurs_hydro).pluie >= 0)
) PARTITION BY RANGE (instant_mesure);

-- Partitions mensuelles 2026_01 .. 2026_04 + DEFAULT (démonstrations futures)
DO $$
DECLARE
    t text;                  -- nom de la table typée
    m text;                  -- nom de la partition
    d date;                  -- début du mois
    fin date;
BEGIN
    FOREACH t IN ARRAY ARRAY['mesure_temperature','mesure_air','mesure_hydro'] LOOP
        d := DATE '2026-01-01';
        WHILE d < DATE '2026-05-01' LOOP
            fin := d + INTERVAL '1 month';
            m := t || '_2026_' || to_char(d, 'MM');
            IF NOT EXISTS (SELECT 1 FROM pg_class WHERE relname = m) THEN
                EXECUTE format('CREATE TABLE %I PARTITION OF %I FOR VALUES FROM (%L) TO (%L)',
                               m, t, d, fin);
            END IF;
            d := fin;
        END LOOP;
        IF NOT EXISTS (SELECT 1 FROM pg_class WHERE relname = t || '_default') THEN
            EXECUTE format('CREATE TABLE %I_default PARTITION OF %I DEFAULT', t, t);
        END IF;
    END LOOP;
END $$;

-- Une seule source d'IDs par zone pour toutes les insertions, y compris celles
-- provenant de postgres_fdw. Le trigger remplace aussi un ID fourni explicitement :
-- aucun client ne peut choisir un ID qui contourne la sequence locale.
-- Les valeurs consommees par nextval ne sont pas annulees par ROLLBACK.
-- Les ALTER permettent aussi de supprimer l'ancien DEFAULT si le schema existe.
ALTER TABLE mesure_temperature ALTER COLUMN id_mesure DROP DEFAULT;
ALTER TABLE mesure_air ALTER COLUMN id_mesure DROP DEFAULT;
ALTER TABLE mesure_hydro ALTER COLUMN id_mesure DROP DEFAULT;

CREATE OR REPLACE FUNCTION attribuer_id_mesure_zone() RETURNS trigger AS $$
BEGIN
    NEW.id_mesure := nextval('public.seq_mesure');
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_attribuer_id ON mesure_temperature;
CREATE TRIGGER trg_attribuer_id BEFORE INSERT ON mesure_temperature
    FOR EACH ROW EXECUTE FUNCTION attribuer_id_mesure_zone();
DROP TRIGGER IF EXISTS trg_attribuer_id ON mesure_air;
CREATE TRIGGER trg_attribuer_id BEFORE INSERT ON mesure_air
    FOR EACH ROW EXECUTE FUNCTION attribuer_id_mesure_zone();
DROP TRIGGER IF EXISTS trg_attribuer_id ON mesure_hydro;
CREATE TRIGGER trg_attribuer_id BEFORE INSERT ON mesure_hydro
    FOR EACH ROW EXECUTE FUNCTION attribuer_id_mesure_zone();

CREATE INDEX IF NOT EXISTS idx_mes_temp ON mesure_temperature (code_capteur, instant_mesure);
CREATE INDEX IF NOT EXISTS idx_mes_air  ON mesure_air         (code_capteur, instant_mesure);
CREATE INDEX IF NOT EXISTS idx_mes_hydro ON mesure_hydro       (code_capteur, instant_mesure);

-- ----------------------------------------------------------------------------
-- 4. Contrainte de ZONE : aucune mesure d'une station hors de la zone
--    (la zone ne stocke que ses propres mesures)
-- ----------------------------------------------------------------------------
-- la zone courante est stockée dans une table de config (persistante)
CREATE TABLE IF NOT EXISTS config_zone (zone_num INT PRIMARY KEY);
INSERT INTO config_zone VALUES (:'zone_num') ON CONFLICT (zone_num) DO UPDATE SET zone_num = EXCLUDED.zone_num;

CREATE OR REPLACE FUNCTION verif_zone() RETURNS trigger AS $$
BEGIN
    IF (SELECT s.zone FROM public.station s JOIN public.capteur c ON c.code_station = s.code_station
        WHERE c.code_capteur = NEW.code_capteur) <> (SELECT zone_num FROM public.config_zone) THEN
        RAISE EXCEPTION 'La mesure du capteur % appartient à une autre zone', NEW.code_capteur;
    END IF;
    RETURN NEW;
END $$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_zone_temperature ON mesure_temperature;
CREATE TRIGGER trg_zone_temperature BEFORE INSERT ON mesure_temperature
    FOR EACH ROW EXECUTE FUNCTION verif_zone();
DROP TRIGGER IF EXISTS trg_zone_air ON mesure_air;
CREATE TRIGGER trg_zone_air BEFORE INSERT ON mesure_air
    FOR EACH ROW EXECUTE FUNCTION verif_zone();
DROP TRIGGER IF EXISTS trg_zone_hydro ON mesure_hydro;
CREATE TRIGGER trg_zone_hydro BEFORE INSERT ON mesure_hydro
    FOR EACH ROW EXECUTE FUNCTION verif_zone();

-- ----------------------------------------------------------------------------
-- 5. Vue aplatie locale (réutilisée par la tâche 09 pour la fédération)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_mesure_plat AS
SELECT mt.instant_mesure::date AS jour, c.code_station, 'temperature' AS grandeur,
       '°C' AS unite, mt.temperature AS valeur
FROM mesure_temperature mt JOIN capteur c ON c.code_capteur = mt.code_capteur
UNION ALL
SELECT ma.instant_mesure::date, c.code_station, 'pm25', 'µg/m3', (ma.valeurs_air).pm25
FROM mesure_air ma JOIN capteur c ON c.code_capteur = ma.code_capteur
UNION ALL
SELECT ma.instant_mesure::date, c.code_station, 'pm10', 'µg/m3', (ma.valeurs_air).pm10
FROM mesure_air ma JOIN capteur c ON c.code_capteur = ma.code_capteur
UNION ALL
SELECT ma.instant_mesure::date, c.code_station, 'no2', 'µg/m3', (ma.valeurs_air).no2
FROM mesure_air ma JOIN capteur c ON c.code_capteur = ma.code_capteur
UNION ALL
SELECT mh.instant_mesure::date, c.code_station, 'humidite', '%', (mh.valeurs_hydro).humidite
FROM mesure_hydro mh JOIN capteur c ON c.code_capteur = mh.code_capteur
UNION ALL
SELECT mh.instant_mesure::date, c.code_station, 'pluie', 'mm', (mh.valeurs_hydro).pluie
FROM mesure_hydro mh JOIN capteur c ON c.code_capteur = mh.code_capteur;

-- ----------------------------------------------------------------------------
-- 6. Vérification : partitions créées + élagage (partition pruning)
-- ----------------------------------------------------------------------------
SELECT inhparent::regclass AS table_mere, inhrelid::regclass AS partition
FROM pg_inherits WHERE inhparent::regclass::text LIKE 'mesure_%'
ORDER BY 1, 2;

-- Une requête sur UN mois ne lit QUE la partition de ce mois :
EXPLAIN (COSTS OFF)
SELECT count(*) FROM mesure_hydro
WHERE instant_mesure >= '2026-02-01' AND instant_mesure < '2026-03-01';
