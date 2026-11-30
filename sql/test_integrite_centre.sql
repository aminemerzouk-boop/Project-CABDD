-- Tests sur centre apres 05 et avant 09, sur une base de test.
-- Les transactions sont annulees, mais les sequences continuent d'avancer.
\set ON_ERROR_STOP on
\connect centre
BEGIN;
CREATE FUNCTION pg_temp.attendre_erreur(commande text, etat text) RETURNS void AS $$
DECLARE obtenu text;
BEGIN
    BEGIN EXECUTE commande; EXCEPTION WHEN OTHERS THEN GET STACKED DIAGNOSTICS obtenu = RETURNED_SQLSTATE; END;
    IF obtenu IS DISTINCT FROM etat THEN RAISE EXCEPTION 'ECHEC : attendu %, obtenu % pour %', etat, coalesce(obtenu,'SUCCES'), commande; END IF;
END $$ LANGUAGE plpgsql;
INSERT INTO mesure_temperature (code_capteur, instant_mesure, temperature) VALUES ('JJ-02-T1', '2026-03-17 23:59:58', 20);
INSERT INTO mesure_temperature (code_capteur, instant_mesure, temperature) VALUES ('JJ-02-T1', '2025-10-07 00:00:00', 20);
SELECT pg_temp.attendre_erreur($q$INSERT INTO mesure (code_capteur,instant_mesure) VALUES ('JJ-02-T1','2026-03-17 23:59:58')$q$, '23514');
SELECT pg_temp.attendre_erreur($q$INSERT INTO mesure_temperature (code_capteur,instant_mesure,temperature) VALUES ('JJ-02-T1','2026-03-17 23:59:58',20)$q$, '23505');
SELECT pg_temp.attendre_erreur($q$INSERT INTO mesure_temperature (code_capteur,instant_mesure,temperature) VALUES ('JJ-02-T1','2026-03-18 00:00:00',20)$q$, '23514');
SELECT pg_temp.attendre_erreur($q$INSERT INTO mesure_temperature (code_capteur,instant_mesure,temperature) VALUES ('JJ-02-T1','2025-10-06 23:59:59',20)$q$, '23514');
SELECT pg_temp.attendre_erreur($q$UPDATE mesure_temperature SET instant_mesure='2026-03-18' WHERE code_capteur='JJ-02-T1' AND instant_mesure='2026-03-17 23:59:58'$q$, '23514');
SELECT pg_temp.attendre_erreur($q$UPDATE capteur_temperature SET date_retrait='2026-03-16' WHERE code_capteur='JJ-02-T1'$q$, '23514');
SELECT pg_temp.attendre_erreur($q$DELETE FROM capteur_temperature WHERE code_capteur='JJ-02-T1'$q$, '23503');
SELECT pg_temp.attendre_erreur($q$INSERT INTO mesure_temperature (code_capteur,instant_mesure,temperature) VALUES ('BJ-01-A1','2026-02-01 23:59:58',20)$q$, '23514');
SELECT pg_temp.attendre_erreur($q$INSERT INTO mesure_hydro (code_capteur,instant_mesure,valeurs_hydro) VALUES ('BJ-01-H1','2026-02-01 23:59:58',ROW(NULL,0)::t_hydrometrie)$q$, '23514');
SELECT pg_temp.attendre_erreur($q$INSERT INTO mesure_temperature (code_capteur,instant_mesure,temperature) VALUES ('XX-00-T1','2026-02-01 23:59:58',20)$q$, '23503');
SELECT pg_temp.attendre_erreur($q$INSERT INTO capteur_temperature (code_capteur,code_station,type_capteur,date_mise_en_service,etat) VALUES ('BJ-01-A1','BJ-01','temperature','2025-01-01','actif')$q$, '23505');
DO $$ BEGIN RAISE NOTICE 'OK : controles du centre avant distribution'; END $$;
ROLLBACK;
