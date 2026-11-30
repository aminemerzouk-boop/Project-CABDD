-- ============================================================================
-- Script 07 : Schémas des zones zone1 & zone2, partitionnement MENSUEL et IDs
-- Mini-projet CABDD (ING 4 GL) — Variante A
-- Binôme : Merzouk Amine & Megharba Samou
-- Responsable : Megharba Samou (partitions + schéma) & Merzouk Amine (IDs)
-- Exécution :
--   psql -d zone1 -v zone_num=1 -f sql/07_zones_partitions.sql
--   psql -d zone2 -v zone_num=2 -f sql/07_zones_partitions.sql
-- ============================================================================

-- Les nouvelles contraintes doivent etre installees sur une zone vierge.
-- Ne pas presenter CREATE TABLE IF NOT EXISTS comme une migration des schemas
-- existants : une mise a niveau des donnees exige une procedure specifique.
DO $$
DECLARE v_table text;
BEGIN
    FOREACH v_table IN ARRAY ARRAY['station', 'capteur', 'registre_capteur',
                                    'mesure_temperature', 'mesure_air', 'mesure_hydro'] LOOP
        IF to_regclass('public.' || v_table) IS NOT NULL THEN
            RAISE EXCEPTION 'Schema de zone existant : sauvegarder et reconstruire ou preparer une migration';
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
  CONSTRAINT pos_ok CHECK ((position).latitude IS NOT NULL AND (position).latitude BETWEEN -90 AND 90 AND
    (position).longitude IS NOT NULL AND (position).longitude BETWEEN -180 AND 180 AND
    (position).altitude IS NOT NULL AND (position).altitude BETWEEN -500 AND 9000));
CREATE TABLE IF NOT EXISTS capteur (code_capteur VARCHAR(15) PRIMARY KEY, code_station VARCHAR(10) NOT NULL REFERENCES station(code_station),
  type_capteur VARCHAR(20) NOT NULL CHECK (type_capteur IN ('temperature','air','hydro')),
  date_mise_en_service DATE NOT NULL, date_retrait DATE, etat VARCHAR(30) NOT NULL,
  CHECK (date_retrait IS NULL OR date_retrait >= date_mise_en_service),
  CHECK (etat IN ('actif', 'hors_service', 'maintenance', 'retire', 'defaillant')));
DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_class WHERE relname='capteur_temperature') THEN CREATE TABLE capteur_temperature (CHECK (type_capteur = 'temperature')) INHERITS (capteur); END IF; END $$;
DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_class WHERE relname='capteur_air') THEN CREATE TABLE capteur_air (CHECK (type_capteur = 'air')) INHERITS (capteur); END IF; END $$;
DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_class WHERE relname='capteur_hydro') THEN CREATE TABLE capteur_hydro (CHECK (type_capteur = 'hydro')) INHERITS (capteur); END IF; END $$;

-- Les cles etrangeres ne ciblent pas les descendants INHERITS. Un registre
-- local unique contient donc l'identite de chaque capteur de la hierarchie.
CREATE TABLE IF NOT EXISTS registre_capteur (
    code_capteur VARCHAR(15) PRIMARY KEY,
    code_station VARCHAR(10) NOT NULL REFERENCES station(code_station),
    type_capteur VARCHAR(20) NOT NULL CHECK (type_capteur IN ('temperature','air','hydro'))
);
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
    id_mesure BIGINT NOT NULL,
    code_capteur VARCHAR(15) NOT NULL REFERENCES registre_capteur(code_capteur),
    instant_mesure TIMESTAMP NOT NULL,
    temperature NUMERIC(5,2) NOT NULL CHECK (temperature BETWEEN -60 AND 60),
    id_lot BIGINT,
    PRIMARY KEY (id_mesure, instant_mesure),
    UNIQUE (code_capteur, instant_mesure)
) PARTITION BY RANGE (instant_mesure);

CREATE TABLE IF NOT EXISTS mesure_air (
    id_mesure BIGINT NOT NULL,
    code_capteur VARCHAR(15) NOT NULL REFERENCES registre_capteur(code_capteur),
    instant_mesure TIMESTAMP NOT NULL,
    valeurs_air t_qualite_air NOT NULL,
    id_lot BIGINT,
    PRIMARY KEY (id_mesure, instant_mesure),
    UNIQUE (code_capteur, instant_mesure),
    CONSTRAINT air_ok CHECK (
        (valeurs_air).pm25 IS NOT NULL AND (valeurs_air).pm25 BETWEEN 0 AND 500 AND
        (valeurs_air).pm10 IS NOT NULL AND (valeurs_air).pm10 BETWEEN 0 AND 1000 AND
        (valeurs_air).no2 IS NOT NULL AND (valeurs_air).no2 BETWEEN 0 AND 1000
    )
) PARTITION BY RANGE (instant_mesure);

CREATE TABLE IF NOT EXISTS mesure_hydro (
    id_mesure BIGINT NOT NULL,
    code_capteur VARCHAR(15) NOT NULL REFERENCES registre_capteur(code_capteur),
    instant_mesure TIMESTAMP NOT NULL,
    valeurs_hydro t_hydrometrie NOT NULL,
    id_lot BIGINT,
    PRIMARY KEY (id_mesure, instant_mesure),
    UNIQUE (code_capteur, instant_mesure),
    CONSTRAINT hydro_ok CHECK (
        (valeurs_hydro).humidite IS NOT NULL AND (valeurs_hydro).humidite BETWEEN 0 AND 100 AND
        (valeurs_hydro).pluie IS NOT NULL AND (valeurs_hydro).pluie BETWEEN 0 AND 500
    )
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

-- Maintenir la cle unique et le rattachement du capteur sur toutes les tables
-- de la hierarchie. La FK des mesures protege le registre contre la suppression.
CREATE OR REPLACE FUNCTION maintenir_registre_capteur() RETURNS trigger AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        INSERT INTO public.registre_capteur (code_capteur, code_station, type_capteur)
        VALUES (NEW.code_capteur, NEW.code_station, NEW.type_capteur);
    ELSIF TG_OP = 'DELETE' THEN
        DELETE FROM public.registre_capteur WHERE code_capteur = OLD.code_capteur;
        RETURN OLD;
    ELSIF NEW.code_capteur IS DISTINCT FROM OLD.code_capteur OR
          NEW.code_station IS DISTINCT FROM OLD.code_station OR
          NEW.type_capteur IS DISTINCT FROM OLD.type_capteur THEN
        IF EXISTS (SELECT 1 FROM public.mesure_temperature WHERE code_capteur = OLD.code_capteur) OR
           EXISTS (SELECT 1 FROM public.mesure_air WHERE code_capteur = OLD.code_capteur) OR
           EXISTS (SELECT 1 FROM public.mesure_hydro WHERE code_capteur = OLD.code_capteur) THEN
            RAISE EXCEPTION 'Modification refusee : le capteur % possede des mesures', OLD.code_capteur
                USING ERRCODE = 'foreign_key_violation';
        END IF;
        UPDATE public.registre_capteur
        SET code_capteur = NEW.code_capteur, code_station = NEW.code_station,
            type_capteur = NEW.type_capteur
        WHERE code_capteur = OLD.code_capteur;
    END IF;
    IF TG_OP = 'UPDATE' AND (NEW.date_mise_en_service IS DISTINCT FROM OLD.date_mise_en_service OR
       NEW.date_retrait IS DISTINCT FROM OLD.date_retrait) AND EXISTS (
        SELECT 1 FROM (
            SELECT instant_mesure FROM public.mesure_temperature WHERE code_capteur = OLD.code_capteur
            UNION ALL SELECT instant_mesure FROM public.mesure_air WHERE code_capteur = OLD.code_capteur
            UNION ALL SELECT instant_mesure FROM public.mesure_hydro WHERE code_capteur = OLD.code_capteur
        ) m WHERE m.instant_mesure::date < NEW.date_mise_en_service OR
             (NEW.date_retrait IS NOT NULL AND m.instant_mesure::date > NEW.date_retrait)
    ) THEN
        RAISE EXCEPTION 'Periode incompatible avec les mesures du capteur %', OLD.code_capteur
            USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
END $$ LANGUAGE plpgsql;

CREATE TRIGGER trg_registre_capteur BEFORE INSERT OR UPDATE OR DELETE ON capteur
    FOR EACH ROW EXECUTE FUNCTION maintenir_registre_capteur();
CREATE TRIGGER trg_registre_capteur BEFORE INSERT OR UPDATE OR DELETE ON capteur_temperature
    FOR EACH ROW EXECUTE FUNCTION maintenir_registre_capteur();
CREATE TRIGGER trg_registre_capteur BEFORE INSERT OR UPDATE OR DELETE ON capteur_air
    FOR EACH ROW EXECUTE FUNCTION maintenir_registre_capteur();
CREATE TRIGGER trg_registre_capteur BEFORE INSERT OR UPDATE OR DELETE ON capteur_hydro
    FOR EACH ROW EXECUTE FUNCTION maintenir_registre_capteur();

-- Le changement de zone d'une station avec historique exige une migration
-- explicite ; on refuse sinon de rendre incoherentes les mesures existantes.
CREATE OR REPLACE FUNCTION proteger_zone_station() RETURNS trigger AS $$
BEGIN
    IF NEW.zone IS DISTINCT FROM OLD.zone AND (
       EXISTS (SELECT 1 FROM public.registre_capteur c JOIN public.mesure_temperature m USING (code_capteur) WHERE c.code_station = OLD.code_station) OR
       EXISTS (SELECT 1 FROM public.registre_capteur c JOIN public.mesure_air m USING (code_capteur) WHERE c.code_station = OLD.code_station) OR
       EXISTS (SELECT 1 FROM public.registre_capteur c JOIN public.mesure_hydro m USING (code_capteur) WHERE c.code_station = OLD.code_station)) THEN
        RAISE EXCEPTION 'Changement de zone refuse : la station % possede des mesures', OLD.code_station
            USING ERRCODE = 'foreign_key_violation';
    END IF;
    RETURN NEW;
END $$ LANGUAGE plpgsql;
CREATE TRIGGER trg_proteger_zone_station BEFORE UPDATE OF zone ON station
    FOR EACH ROW EXECUTE FUNCTION proteger_zone_station();

-- Verifier existence, type et zone, sans confondre NULL et une comparaison
-- fausse. Le verrou SHARE protege le referentiel pendant l'insertion locale.
CREATE OR REPLACE FUNCTION verif_zone() RETURNS trigger AS $$
DECLARE
    v_type VARCHAR(20);
    v_zone SMALLINT;
    v_debut DATE;
    v_fin DATE;
BEGIN
    IF TG_OP = 'UPDATE' AND (NEW.id_mesure IS DISTINCT FROM OLD.id_mesure OR
       NEW.code_capteur IS DISTINCT FROM OLD.code_capteur OR
       NEW.instant_mesure IS DISTINCT FROM OLD.instant_mesure) THEN
        RAISE EXCEPTION 'Les cles d une mesure ne peuvent pas etre modifiees'
            USING ERRCODE = 'check_violation';
    END IF;
    SELECT r.type_capteur, s.zone, c.date_mise_en_service, c.date_retrait
    INTO v_type, v_zone, v_debut, v_fin
    FROM public.registre_capteur r JOIN public.station s ON s.code_station = r.code_station
    JOIN public.capteur c ON c.code_capteur = r.code_capteur
    WHERE r.code_capteur = NEW.code_capteur
    FOR SHARE OF r, s, c;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Capteur % inconnu', NEW.code_capteur USING ERRCODE = 'foreign_key_violation';
    END IF;
    IF NEW.instant_mesure::date < v_debut OR (v_fin IS NOT NULL AND NEW.instant_mesure::date > v_fin) THEN
        RAISE EXCEPTION 'Mesure hors periode de service du capteur %', NEW.code_capteur
            USING ERRCODE = 'check_violation';
    END IF;
    IF v_type <> TG_ARGV[0] THEN
        RAISE EXCEPTION 'Type incompatible pour le capteur %', NEW.code_capteur USING ERRCODE = 'check_violation';
    END IF;
    IF v_zone IS DISTINCT FROM (SELECT zone_num FROM public.config_zone) THEN
        RAISE EXCEPTION 'La mesure du capteur % appartient a une autre zone', NEW.code_capteur
            USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
END $$ LANGUAGE plpgsql;

CREATE TRIGGER trg_zone_temperature BEFORE INSERT OR UPDATE ON mesure_temperature
    FOR EACH ROW EXECUTE FUNCTION verif_zone('temperature');
CREATE TRIGGER trg_zone_air BEFORE INSERT OR UPDATE ON mesure_air
    FOR EACH ROW EXECUTE FUNCTION verif_zone('air');
CREATE TRIGGER trg_zone_hydro BEFORE INSERT OR UPDATE ON mesure_hydro
    FOR EACH ROW EXECUTE FUNCTION verif_zone('hydro');

-- ----------------------------------------------------------------------------
-- 5. Vue aplatie locale (réutilisée par la tâche 09 pour la fédération)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_mesure_plat AS
SELECT mt.instant_mesure::date AS jour, c.code_station, 'temperature' AS grandeur,
       '°C' AS unite, mt.temperature AS valeur
FROM mesure_temperature mt JOIN capteur c ON c.code_capteur = mt.code_capteur
WHERE mt.instant_mesure::date >= c.date_mise_en_service
  AND (c.date_retrait IS NULL OR mt.instant_mesure::date <= c.date_retrait)
UNION ALL
SELECT ma.instant_mesure::date, c.code_station, 'pm25', 'µg/m3', (ma.valeurs_air).pm25
FROM mesure_air ma JOIN capteur c ON c.code_capteur = ma.code_capteur
WHERE ma.instant_mesure::date >= c.date_mise_en_service
  AND (c.date_retrait IS NULL OR ma.instant_mesure::date <= c.date_retrait)
UNION ALL
SELECT ma.instant_mesure::date, c.code_station, 'pm10', 'µg/m3', (ma.valeurs_air).pm10
FROM mesure_air ma JOIN capteur c ON c.code_capteur = ma.code_capteur
WHERE ma.instant_mesure::date >= c.date_mise_en_service
  AND (c.date_retrait IS NULL OR ma.instant_mesure::date <= c.date_retrait)
UNION ALL
SELECT ma.instant_mesure::date, c.code_station, 'no2', 'µg/m3', (ma.valeurs_air).no2
FROM mesure_air ma JOIN capteur c ON c.code_capteur = ma.code_capteur
WHERE ma.instant_mesure::date >= c.date_mise_en_service
  AND (c.date_retrait IS NULL OR ma.instant_mesure::date <= c.date_retrait)
UNION ALL
SELECT mh.instant_mesure::date, c.code_station, 'humidite', '%', (mh.valeurs_hydro).humidite
FROM mesure_hydro mh JOIN capteur c ON c.code_capteur = mh.code_capteur
WHERE mh.instant_mesure::date >= c.date_mise_en_service
  AND (c.date_retrait IS NULL OR mh.instant_mesure::date <= c.date_retrait)
UNION ALL
SELECT mh.instant_mesure::date, c.code_station, 'pluie', 'mm', (mh.valeurs_hydro).pluie
FROM mesure_hydro mh JOIN capteur c ON c.code_capteur = mh.code_capteur
WHERE mh.instant_mesure::date >= c.date_mise_en_service
  AND (c.date_retrait IS NULL OR mh.instant_mesure::date <= c.date_retrait);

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
