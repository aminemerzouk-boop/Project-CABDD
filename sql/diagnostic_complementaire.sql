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

\echo '=== Diagnostic : contraintes locales de zone1 (insertions annulees) ==='
\connect zone1
BEGIN;
DO $$
DECLARE v_instant timestamp := timestamp '2091-01-01' + pg_backend_pid() * interval '1 second';
BEGIN
    BEGIN
        INSERT INTO mesure_hydro (code_capteur, instant_mesure, valeurs_hydro)
        VALUES ('XX-00-H9', v_instant, ROW(50, 0)::t_hydrometrie);
        RAISE NOTICE 'Capteur inconnu en zone1 : ACCEPTE (limitation)';
    EXCEPTION WHEN foreign_key_violation OR check_violation OR raise_exception THEN
        RAISE NOTICE 'Capteur inconnu en zone1 : refuse (SQLSTATE %)', SQLSTATE;
    END;
    BEGIN
        INSERT INTO mesure_hydro (code_capteur, instant_mesure, valeurs_hydro)
        VALUES ('BJ-01-H1', v_instant, ROW(NULL, 0)::t_hydrometrie);
        RAISE NOTICE 'Humidite manquante en zone1 : ACCEPTEE (limitation)';
    EXCEPTION WHEN not_null_violation OR check_violation OR raise_exception THEN
        RAISE NOTICE 'Humidite manquante en zone1 : refusee (SQLSTATE %)', SQLSTATE;
    END;
    BEGIN
        INSERT INTO mesure_temperature (code_capteur, instant_mesure, temperature)
        VALUES ('BJ-01-A1', v_instant, 20);
        RAISE NOTICE 'Capteur air dans table temperature en zone1 : ACCEPTE (limitation)';
    EXCEPTION WHEN foreign_key_violation OR check_violation OR raise_exception THEN
        RAISE NOTICE 'Capteur air dans table temperature : refuse (SQLSTATE %)', SQLSTATE;
    END;
    BEGIN
        INSERT INTO mesure_temperature (code_capteur, instant_mesure, temperature)
        VALUES ('BJ-01-T1', v_instant, 20), ('BJ-01-T1', v_instant, 21);
        RAISE NOTICE 'Doublon capteur/instant en zone1 : ACCEPTE (limitation)';
    EXCEPTION WHEN unique_violation OR check_violation OR raise_exception THEN
        RAISE NOTICE 'Doublon capteur/instant : refuse (SQLSTATE %)', SQLSTATE;
    END;
END $$;
ROLLBACK;

\echo '=== Diagnostic : mesure apres la date de retrait (insertion annulee) ==='
\connect centre
BEGIN;
SELECT * FROM charger_lots_xml(xmlparse(DOCUMENT
    '<lots><lot station="JJ-02" envoi="2026-03-19T00:05:00"><mesure capteur="JJ-02-T1" instant="2026-03-18T21:00:00" type="temperature" valeur="20"/></lot></lots>'
));
SELECT code_capteur, instant_mesure
FROM mesure_temperature WHERE code_capteur = 'JJ-02-T1'
  AND instant_mesure = TIMESTAMP '2026-03-18 21:00:00';
ROLLBACK;
\echo 'Fin des diagnostics. Les modifications ont ete annulees ; les sequences ont avance.'
