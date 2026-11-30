-- Tests complementaires facultatifs apres 01..10, sur une BASE DE TEST.
-- Exemple : psql -h 127.0.0.1 -U postgres -d centre -v ON_ERROR_STOP=1
--           -P pager=off -f sql/diagnostic_complementaire.sql
-- Les ecritures sont annulees, mais les sequences des zones avancent quand meme.
-- Ne pas executer pendant d'autres operations. Le test de panne change
-- temporairement les options de srv_zone2 et peut bloquer d'autres sessions.
-- Le port 1 de localhost doit etre ferme. La commande exige les droits pour
-- modifier le serveur FDW. Elle ne teste pas une coupure reseau reelle.
\set ON_ERROR_STOP on
\connect centre

\echo '=== Simulation : srv_zone2 inaccessible (options annulees ensuite) ==='
BEGIN;
ALTER SERVER srv_zone2 OPTIONS (SET port '1', ADD connect_timeout '2');
DO $$
DECLARE v_nb bigint; v_echec boolean;
BEGIN
    SELECT count(*) INTO v_nb FROM z1_mes.mesure_hydro
    WHERE code_capteur LIKE 'BJ-%' AND instant_mesure >= TIMESTAMP '2026-02-01'
      AND instant_mesure < TIMESTAMP '2026-03-01';
    RAISE NOTICE 'Zone 1 ciblee explicitement : % lignes', v_nb;

    v_echec := false;
    BEGIN
        PERFORM count(*) FROM mesure_hydro
        WHERE code_capteur LIKE 'BJ-%' AND instant_mesure >= TIMESTAMP '2026-02-01'
          AND instant_mesure < TIMESTAMP '2026-03-01';
    EXCEPTION WHEN SQLSTATE '08001' OR SQLSTATE '08006' THEN
        v_echec := true;
        RAISE NOTICE 'Vue globale : echec de connexion attendu, SQLSTATE %', SQLSTATE;
    END;
    IF NOT v_echec THEN RAISE EXCEPTION 'Le serveur de test sur le port 1 a repondu'; END IF;

    v_echec := false;
    BEGIN
        PERFORM generer_bilan_journalier_xml(DATE '2026-02-01', DATE '2026-02-01');
    EXCEPTION WHEN SQLSTATE '08001' OR SQLSTATE '08006' THEN
        v_echec := true;
        RAISE NOTICE 'Rapport global : echec de connexion attendu, SQLSTATE %', SQLSTATE;
    END;
    IF NOT v_echec THEN RAISE EXCEPTION 'Le rapport a abouti malgre la panne simulee'; END IF;

    v_echec := false;
    BEGIN
        UPDATE station SET nom = 'Test panne CABDD' WHERE code_station = 'BJ-01';
    EXCEPTION WHEN SQLSTATE '08001' OR SQLSTATE '08006' THEN
        v_echec := true;
        RAISE NOTICE 'Modification du referentiel : echec de connexion attendu, SQLSTATE %', SQLSTATE;
    END;
    IF NOT v_echec THEN RAISE EXCEPTION 'La propagation a abouti malgre la panne simulee'; END IF;
END $$;
ROLLBACK;

\echo '=== Controles locaux en zone1 (ecritures annulees) ==='
\connect zone1
BEGIN;
CREATE FUNCTION pg_temp.attendre_erreur(commande text, etat text) RETURNS void AS $$
DECLARE obtenu text;
BEGIN
    BEGIN
        EXECUTE commande;
    EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS obtenu = RETURNED_SQLSTATE;
    END;
    IF obtenu IS DISTINCT FROM etat THEN
        RAISE EXCEPTION 'ECHEC : attendu %, obtenu % pour %', etat, coalesce(obtenu, 'SUCCES'), commande;
    END IF;
END $$ LANGUAGE plpgsql;

SELECT pg_temp.attendre_erreur($q$UPDATE station SET position=ROW(NULL,5,0)::t_position WHERE code_station='BJ-01'$q$, '23514');
SELECT pg_temp.attendre_erreur($q$UPDATE station SET position=ROW(36,5,9001)::t_position WHERE code_station='BJ-01'$q$, '23514');
-- Un instant libre, sur la periode de service des capteurs BJ.
INSERT INTO mesure_temperature (code_capteur, instant_mesure, temperature)
VALUES ('BJ-01-T1', '2026-02-01 23:59:58', 20);
SELECT pg_temp.attendre_erreur($q$INSERT INTO mesure_hydro (code_capteur, instant_mesure, valeurs_hydro) VALUES ('XX-00-H9', '2026-02-01 23:59:58', ROW(50,0)::t_hydrometrie)$q$, '23503');
SELECT pg_temp.attendre_erreur($q$INSERT INTO mesure_hydro (code_capteur, instant_mesure, valeurs_hydro) VALUES ('BJ-01-H1', '2026-02-01 23:59:58', ROW(NULL,0)::t_hydrometrie)$q$, '23514');
SELECT pg_temp.attendre_erreur($q$INSERT INTO mesure_air (code_capteur, instant_mesure, valeurs_air) VALUES ('BJ-01-A1', '2026-02-01 23:59:58', ROW(1,NULL,2)::t_qualite_air)$q$, '23514');
SELECT pg_temp.attendre_erreur($q$INSERT INTO mesure_hydro (code_capteur, instant_mesure, valeurs_hydro) VALUES ('BJ-01-H1', '2026-02-01 23:59:58', ROW(101,0)::t_hydrometrie)$q$, '23514');
SELECT pg_temp.attendre_erreur($q$INSERT INTO mesure_air (code_capteur, instant_mesure, valeurs_air) VALUES ('BJ-01-A1', '2026-02-01 23:59:58', ROW(-1,2,3)::t_qualite_air)$q$, '23514');
SELECT pg_temp.attendre_erreur($q$INSERT INTO mesure_temperature (code_capteur, instant_mesure, temperature) VALUES ('BJ-01-T1', '2026-02-01 23:59:57', 61)$q$, '23514');
SELECT pg_temp.attendre_erreur($q$INSERT INTO mesure_temperature (code_capteur, instant_mesure, temperature) VALUES ('BJ-01-A1', '2026-02-01 23:59:58', 20)$q$, '23514');
SELECT pg_temp.attendre_erreur($q$INSERT INTO mesure_temperature (code_capteur, instant_mesure, temperature) VALUES ('BB-01-T1', '2026-02-01 23:59:58', 20)$q$, '23514');
SELECT pg_temp.attendre_erreur($q$INSERT INTO mesure_temperature (code_capteur, instant_mesure, temperature) VALUES ('BJ-01-T1', '2026-02-01 23:59:58', 21)$q$, '23505');
SELECT pg_temp.attendre_erreur($q$INSERT INTO mesure_temperature (code_capteur, instant_mesure, temperature) VALUES ('JJ-02-T1', '2026-03-18 00:00:00', 20)$q$, '23514');
SELECT pg_temp.attendre_erreur($q$INSERT INTO mesure_temperature (code_capteur, instant_mesure, temperature) VALUES ('JJ-02-T1', '2025-10-06 23:59:59', 20)$q$, '23514');
INSERT INTO mesure_temperature (code_capteur, instant_mesure, temperature) VALUES ('JJ-02-T1', '2026-03-17 23:59:58', 20);
SELECT pg_temp.attendre_erreur($q$UPDATE mesure_temperature SET temperature = 61 WHERE code_capteur='BJ-01-T1' AND instant_mesure='2026-02-01 23:59:58'$q$, '23514');
SELECT pg_temp.attendre_erreur($q$UPDATE mesure_temperature SET instant_mesure='2026-02-02' WHERE code_capteur='BJ-01-T1' AND instant_mesure='2026-02-01 23:59:58'$q$, '23514');
SELECT pg_temp.attendre_erreur($q$DELETE FROM capteur_temperature WHERE code_capteur='BJ-01-T1'$q$, '23503');
SELECT pg_temp.attendre_erreur($q$UPDATE capteur_temperature SET date_retrait='2026-01-01' WHERE code_capteur='BJ-01-T1'$q$, '23514');
SELECT pg_temp.attendre_erreur($q$UPDATE station SET zone=2 WHERE code_station='BJ-01'$q$, '23503');
SELECT pg_temp.attendre_erreur($q$INSERT INTO capteur_temperature (code_capteur, code_station, type_capteur, date_mise_en_service, etat) VALUES ('BJ-01-A1','BJ-01','temperature','2025-01-01','actif')$q$, '23505');
DELETE FROM mesure_temperature WHERE code_capteur='BJ-01-T1' AND instant_mesure='2026-02-01 23:59:58';
DO $$ BEGIN IF EXISTS (SELECT 1 FROM mesure_temperature WHERE code_capteur='BJ-01-T1' AND instant_mesure='2026-02-01 23:59:58') THEN RAISE EXCEPTION 'ECHEC suppression'; END IF; END $$;
ROLLBACK;

\echo '=== Routage et qualification XML sur centre (ecritures annulees) ==='
\connect centre
BEGIN;
CREATE FUNCTION pg_temp.attendre_erreur(commande text, etat text) RETURNS void AS $$
DECLARE obtenu text;
BEGIN
    BEGIN EXECUTE commande; EXCEPTION WHEN OTHERS THEN GET STACKED DIAGNOSTICS obtenu = RETURNED_SQLSTATE; END;
    IF obtenu IS DISTINCT FROM etat THEN RAISE EXCEPTION 'ECHEC : attendu %, obtenu % pour %', etat, coalesce(obtenu,'SUCCES'), commande; END IF;
END $$ LANGUAGE plpgsql;
INSERT INTO mesure_temperature (code_capteur, instant_mesure, temperature) VALUES ('BJ-01-T1','2026-02-01 23:59:58',20);
INSERT INTO mesure_temperature (code_capteur, instant_mesure, temperature) VALUES ('BB-01-T1','2026-02-01 23:59:58',20);
DO $$ BEGIN
 IF NOT EXISTS (SELECT 1 FROM z1_mes.mesure_temperature WHERE code_capteur='BJ-01-T1' AND instant_mesure='2026-02-01 23:59:58') OR
    NOT EXISTS (SELECT 1 FROM z2_mes.mesure_temperature WHERE code_capteur='BB-01-T1' AND instant_mesure='2026-02-01 23:59:58') THEN RAISE EXCEPTION 'ECHEC routage'; END IF;
END $$;
SELECT pg_temp.attendre_erreur($q$INSERT INTO mesure_temperature (code_capteur, instant_mesure, temperature) VALUES ('XX-00-T1','2026-02-01 23:59:58',20)$q$, '23503');
SELECT pg_temp.attendre_erreur($q$INSERT INTO mesure_temperature (code_capteur, instant_mesure, temperature) VALUES ('BJ-01-A1','2026-02-01 23:59:58',20)$q$, '23514');
SELECT pg_temp.attendre_erreur($q$INSERT INTO mesure_hydro (code_capteur, instant_mesure, valeurs_hydro) VALUES ('BJ-01-H1','2026-02-01 23:59:58',ROW(NULL,0)::t_hydrometrie)$q$, '23514');
SELECT pg_temp.attendre_erreur($q$INSERT INTO mesure_temperature (code_capteur, instant_mesure, temperature) VALUES ('BJ-01-T1','2026-02-01 23:59:58',20)$q$, '23505');
SELECT pg_temp.attendre_erreur($q$INSERT INTO mesure_temperature (code_capteur, instant_mesure, temperature) VALUES ('JJ-02-T1','2026-03-18 21:00:00',20)$q$, '23514');
SELECT pg_temp.attendre_erreur($q$UPDATE capteur_temperature SET date_retrait='2026-01-01' WHERE code_capteur='BJ-01-T1'$q$, '23514');

CREATE TEMP TABLE resultat_test AS SELECT * FROM charger_lots_xml(xmlparse(DOCUMENT
'<lots><lot station="JJ-02" envoi="2092-01-01T00:00:00">
<mesure capteur="JJ-02-T1" instant="2026-03-17T23:59:57" type="temperature" valeur="20"/>
<mesure capteur="JJ-02-T1" instant="2026-03-18T21:00:00" type="temperature" valeur="20"/>
<mesure capteur="JJ-02-T1" instant="2025-10-06T21:00:00" type="temperature" valeur="20"/>
<mesure capteur="BJ-01-T1" instant="2026-02-01T23:59:57" type="temperature" valeur="20"/>
</lot></lots>'));
DO $$ BEGIN
 IF NOT EXISTS (SELECT 1 FROM resultat_test WHERE lots_inseres=1 AND mesures_lues=4 AND mesures_valides=1 AND mesures_isolees=3) OR
    (SELECT count(*) FROM mesure_isolee WHERE id_lot IN (SELECT id_lot FROM lot_brut WHERE code_station='JJ-02' AND date_envoi='2092-01-01') AND motif='format_invalide') <> 3 OR
    NOT EXISTS (SELECT 1 FROM mesure_temperature WHERE code_capteur='JJ-02-T1' AND instant_mesure='2026-03-17 23:59:57') THEN
    RAISE EXCEPTION 'ECHEC qualification XML ou borne de retrait inclusive';
 END IF;
 RAISE NOTICE 'OK : qualification XML, routage et controles';
END $$;
ROLLBACK;
\echo 'Fin des tests. Les modifications ont ete annulees ; les sequences ont avance.'
