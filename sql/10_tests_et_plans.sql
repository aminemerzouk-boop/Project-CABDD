-- ============================================================================
-- Script 10 : Tests d'integration et plans d'execution - Variante A
-- A executer avec psql apres les scripts 01 a 09, sur une base de test.
-- Exemple : psql -h 127.0.0.1 -U postgres -d centre -v ON_ERROR_STOP=1
--           -P pager=off -f sql/10_tests_et_plans.sql
-- Les tests d'ecriture sont annules par ROLLBACK. Les sequences PostgreSQL
-- ne sont pas transactionnelles : les tests d'insertion avancent quand meme
-- les sequences des zones. Ne pas lancer en parallele avec des ecritures.
-- Une erreur de validation interrompt le script si ON_ERROR_STOP=1.
-- ============================================================================

\set ON_ERROR_STOP on
\connect centre
\echo '=== 1. Referentiel et operations relationnelles-objet ==='

DO $$
DECLARE
    v_distance numeric;
BEGIN
    IF (SELECT count(*) FROM station) <> 12 OR
       (SELECT count(*) FROM capteur) <> 36 OR
       (SELECT count(*) FROM seuil_alerte) <> 6 THEN
        RAISE EXCEPTION 'ECHEC : effectifs inattendus dans le referentiel du centre';
    END IF;
    v_distance := distance_stations_km('BJ-01', 'SE-01');
    IF v_distance IS NULL OR v_distance <= 0 OR v_distance > 500 THEN
        RAISE EXCEPTION 'ECHEC : distance BJ-01 / SE-01 invalide : %', v_distance;
    END IF;
    IF depasse_seuil_temperature(41.2) IS DISTINCT FROM true OR
       depasse_seuil_temperature(20) IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'ECHEC : verification des seuils de temperature';
    END IF;
    IF celsius_vers_fahrenheit(0) IS DISTINCT FROM 32::numeric OR
       celsius_vers_fahrenheit(100) IS DISTINCT FROM 212::numeric THEN
        RAISE EXCEPTION 'ECHEC : conversion Celsius / Fahrenheit';
    END IF;
    RAISE NOTICE 'OK : 12 stations, 36 capteurs, 6 seuils ; distance % km ; seuils et conversions', v_distance;
END $$;

-- Verifie un CHECK sans modifier durablement les donnees.
DO $$
BEGIN
    BEGIN
        UPDATE station SET position = ROW(999, 0, 0)::t_position
        WHERE code_station = 'BJ-01';
        RAISE EXCEPTION 'ECHEC : latitude impossible acceptee';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'OK : latitude impossible refusee';
    END;
END $$;

\echo '=== 2. Conservation des mesures et interrogation XML ==='
-- Le script 09 ajoute une mesure de demonstration sans id_lot. On la compte
-- separement : elle ne provient pas du fichier XML et ne doit pas etre comparee
-- aux lots bruts. Le controle ci-dessous verifie aussi chaque lot individuellement.
SELECT (SELECT count(*) FROM lot_brut) AS lots,
       (SELECT coalesce(sum(nb_mesures), 0) FROM compter_mesures_par_lot()) AS mesures_xml,
       (SELECT count(*) FROM mesure WHERE id_lot IS NOT NULL) AS mesures_valides_des_lots,
       (SELECT count(*) FROM mesure_isolee) AS mesures_isolees,
       (SELECT count(*) FROM mesure WHERE id_lot IS NULL) AS mesures_hors_lots;

SELECT motif, count(*) AS nb_rejets FROM mesure_isolee GROUP BY motif ORDER BY motif;
SELECT count(*) AS nb_lots_bj_02_a1 FROM lots_contenant_capteur('BJ-02-A1');
SELECT * FROM compter_mesures_par_lot() ORDER BY id_lot LIMIT 5;

DO $$
DECLARE
    v_lots bigint;
    v_ecarts bigint;
BEGIN
    SELECT count(*) INTO v_lots FROM lot_brut;
    IF v_lots <> 1440 THEN
        RAISE EXCEPTION 'ECHEC : nombre de lots inattendu : % (attendu 1440)', v_lots;
    END IF;
    WITH valides AS (
        SELECT id_lot, count(*) AS nb FROM mesure WHERE id_lot IS NOT NULL GROUP BY id_lot
    ), isolees AS (
        SELECT id_lot, count(*) AS nb FROM mesure_isolee GROUP BY id_lot
    )
    SELECT count(*) INTO v_ecarts
    FROM compter_mesures_par_lot() x
    LEFT JOIN valides v ON v.id_lot = x.id_lot
    LEFT JOIN isolees i ON i.id_lot = x.id_lot
    WHERE x.nb_mesures <> coalesce(v.nb, 0) + coalesce(i.nb, 0);
    IF v_ecarts <> 0 THEN
        RAISE EXCEPTION 'ECHEC : % lots ont un total de mesures incoherent', v_ecarts;
    END IF;
    IF EXISTS (SELECT 1 FROM mesure m LEFT JOIN lot_brut l ON l.id_lot = m.id_lot
               WHERE m.id_lot IS NOT NULL AND l.id_lot IS NULL) THEN
        RAISE EXCEPTION 'ECHEC : mesure associee a un lot inexistant';
    END IF;
    IF (SELECT count(*) FROM lots_contenant_capteur('BJ-02-A1')) <> 88 THEN
        RAISE EXCEPTION 'ECHEC : resultat XPath inattendu pour BJ-02-A1';
    END IF;
    RAISE NOTICE 'OK : aucun ecart par lot et XPath BJ-02-A1';
END $$;

\echo '=== 3. Referentiel distribue et identifiants actuels ==='
SELECT 'centre' AS base, (SELECT count(*) FROM station) AS stations,
       (SELECT count(*) FROM capteur) AS capteurs, (SELECT count(*) FROM seuil_alerte) AS seuils
UNION ALL
SELECT 'zone1', (SELECT count(*) FROM z1_ref.station),
       (SELECT count(*) FROM z1_ref.capteur), (SELECT count(*) FROM z1_ref.seuil_alerte)
UNION ALL
SELECT 'zone2', (SELECT count(*) FROM z2_ref.station),
       (SELECT count(*) FROM z2_ref.capteur), (SELECT count(*) FROM z2_ref.seuil_alerte);

DO $$
BEGIN
    IF (SELECT count(*) FROM z1_ref.station) <> 12 OR (SELECT count(*) FROM z2_ref.station) <> 12 OR
       (SELECT count(*) FROM z1_ref.capteur) <> 36 OR (SELECT count(*) FROM z2_ref.capteur) <> 36 OR
       (SELECT count(*) FROM z1_ref.seuil_alerte) <> 6 OR (SELECT count(*) FROM z2_ref.seuil_alerte) <> 6 THEN
        RAISE EXCEPTION 'ECHEC : effectifs du referentiel distribue inattendus';
    END IF;
    IF EXISTS (SELECT id_mesure FROM mesure GROUP BY id_mesure HAVING count(*) > 1) THEN
        RAISE EXCEPTION 'ECHEC : identifiant de mesure duplique dans le reseau';
    END IF;
    IF EXISTS (SELECT 1 FROM z1_mes.mesure_temperature WHERE mod(id_mesure, 2) <> 1)
       OR EXISTS (SELECT 1 FROM z1_mes.mesure_air WHERE mod(id_mesure, 2) <> 1)
       OR EXISTS (SELECT 1 FROM z1_mes.mesure_hydro WHERE mod(id_mesure, 2) <> 1)
       OR EXISTS (SELECT 1 FROM z2_mes.mesure_temperature WHERE mod(id_mesure, 2) <> 0)
       OR EXISTS (SELECT 1 FROM z2_mes.mesure_air WHERE mod(id_mesure, 2) <> 0)
       OR EXISTS (SELECT 1 FROM z2_mes.mesure_hydro WHERE mod(id_mesure, 2) <> 0) THEN
        RAISE EXCEPTION 'ECHEC : un identifiant ne respecte pas la parite de sa zone';
    END IF;
    IF EXISTS (
        SELECT 1 FROM (
            SELECT 1 AS zone_stockage, code_capteur FROM z1_mes.mesure_temperature
            UNION ALL SELECT 1, code_capteur FROM z1_mes.mesure_air
            UNION ALL SELECT 1, code_capteur FROM z1_mes.mesure_hydro
            UNION ALL SELECT 2, code_capteur FROM z2_mes.mesure_temperature
            UNION ALL SELECT 2, code_capteur FROM z2_mes.mesure_air
            UNION ALL SELECT 2, code_capteur FROM z2_mes.mesure_hydro
        ) m LEFT JOIN capteur c ON c.code_capteur = m.code_capteur
            LEFT JOIN station s ON s.code_station = c.code_station
        WHERE s.zone IS DISTINCT FROM m.zone_stockage
    ) THEN
        RAISE EXCEPTION 'ECHEC : mesure stockee dans la mauvaise zone ou capteur inconnu';
    END IF;
    RAISE NOTICE 'OK : effectifs, identifiants actuels, parite et zones de stockage';
END $$;

\echo '=== 4. Propagation station et capteur (annulee en fin de test) ==='
BEGIN;
UPDATE station SET nom = 'Station test propagation CABDD' WHERE code_station = 'BJ-01';
UPDATE capteur_temperature SET etat = 'maintenance' WHERE code_capteur = 'BJ-01-T1';
UPDATE seuil_alerte SET valeur = valeur + 1 WHERE id_seuil = (SELECT min(id_seuil) FROM seuil_alerte);
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM z1_ref.station WHERE code_station = 'BJ-01' AND nom = 'Station test propagation CABDD') OR
       NOT EXISTS (SELECT 1 FROM z2_ref.station WHERE code_station = 'BJ-01' AND nom = 'Station test propagation CABDD') OR
       NOT EXISTS (SELECT 1 FROM z1_ref.capteur WHERE code_capteur = 'BJ-01-T1' AND etat = 'maintenance') OR
       NOT EXISTS (SELECT 1 FROM z2_ref.capteur WHERE code_capteur = 'BJ-01-T1' AND etat = 'maintenance') OR
       NOT EXISTS (SELECT 1 FROM seuil_alerte s JOIN z1_ref.seuil_alerte z USING (id_seuil)
                   WHERE s.id_seuil = (SELECT min(id_seuil) FROM seuil_alerte) AND s.valeur = z.valeur) OR
       NOT EXISTS (SELECT 1 FROM seuil_alerte s JOIN z2_ref.seuil_alerte z USING (id_seuil)
                   WHERE s.id_seuil = (SELECT min(id_seuil) FROM seuil_alerte) AND s.valeur = z.valeur) THEN
        RAISE EXCEPTION 'ECHEC : propagation station, capteur ou seuil vers les deux zones';
    END IF;
    RAISE NOTICE 'OK : station, capteur et seuil propages aux deux zones';
END $$;
-- Insertion puis suppression d'une station et d'un capteur temporaires.
-- Ne pas ecraser un objet existant si le code de test est deja utilise.
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM station WHERE code_station = 'TS-99') OR
       EXISTS (SELECT 1 FROM z1_ref.station WHERE code_station = 'TS-99') OR
       EXISTS (SELECT 1 FROM z2_ref.station WHERE code_station = 'TS-99') OR
       EXISTS (SELECT 1 FROM capteur WHERE code_capteur = 'TS-99-T1') OR
       EXISTS (SELECT 1 FROM z1_ref.capteur WHERE code_capteur = 'TS-99-T1') OR
       EXISTS (SELECT 1 FROM z2_ref.capteur WHERE code_capteur = 'TS-99-T1') THEN
        RAISE EXCEPTION 'ECHEC : code de test TS-99 deja utilise';
    END IF;
    INSERT INTO station (code_station, nom, wilaya, zone, position)
    VALUES ('TS-99', 'Station temporaire', 'Test', 1, ROW(36, 5, 0)::t_position);
    INSERT INTO capteur_temperature (code_capteur, code_station, type_capteur, date_mise_en_service, etat)
    VALUES ('TS-99-T1', 'TS-99', 'temperature', DATE '2026-01-01', 'actif');
    IF NOT EXISTS (SELECT 1 FROM z1_ref.station WHERE code_station = 'TS-99') OR
       NOT EXISTS (SELECT 1 FROM z2_ref.station WHERE code_station = 'TS-99') OR
       NOT EXISTS (SELECT 1 FROM z1_ref.capteur WHERE code_capteur = 'TS-99-T1') OR
       NOT EXISTS (SELECT 1 FROM z2_ref.capteur WHERE code_capteur = 'TS-99-T1') THEN
        RAISE EXCEPTION 'ECHEC : insertion du referentiel non propagee';
    END IF;
    DELETE FROM capteur_temperature WHERE code_capteur = 'TS-99-T1';
    DELETE FROM station WHERE code_station = 'TS-99';
    IF EXISTS (SELECT 1 FROM z1_ref.station WHERE code_station = 'TS-99') OR
       EXISTS (SELECT 1 FROM z2_ref.station WHERE code_station = 'TS-99') OR
       EXISTS (SELECT 1 FROM z1_ref.capteur WHERE code_capteur = 'TS-99-T1') OR
       EXISTS (SELECT 1 FROM z2_ref.capteur WHERE code_capteur = 'TS-99-T1') THEN
        RAISE EXCEPTION 'ECHEC : suppression du referentiel non propagee';
    END IF;
    RAISE NOTICE 'OK : insertion et suppression propagees aux deux zones';
END $$;
ROLLBACK;

\echo '=== 5. Insertions directes et transparentes dans les deux zones (annulees) ==='
-- Alterner les insertions directes et depuis le centre verifie qu'elles
-- consomment bien la meme sequence. Les ID fournis sont volontairement deja
-- utilises : le trigger de zone doit les remplacer. ROLLBACK ne remet pas la
-- sequence en arriere, y compris pour les tests ci-dessous.
\connect zone1
BEGIN;
INSERT INTO mesure_temperature (id_mesure, code_capteur, instant_mesure, temperature)
VALUES (1, 'BJ-01-T1', TIMESTAMP '2090-01-01 00:00:00' + pg_backend_pid() * interval '1 second', 20)
RETURNING id_mesure AS direct \gset z1_
ROLLBACK;
\connect zone2
BEGIN;
INSERT INTO mesure_temperature (id_mesure, code_capteur, instant_mesure, temperature)
VALUES (2, 'SE-01-T1', TIMESTAMP '2090-01-01 00:00:00' + pg_backend_pid() * interval '1 second', 21)
RETURNING id_mesure AS direct \gset z2_
ROLLBACK;
\connect centre
SELECT set_config('cabdd.test_id_z1', :'z1_direct', false),
       set_config('cabdd.test_id_z2', :'z2_direct', false);
BEGIN;
DO $$
DECLARE
    v_instant timestamp := timestamp '2090-01-01 00:00:00' + pg_backend_pid() * interval '1 second';
    v_id1 bigint;
    v_id2 bigint;
    v_retour1 bigint;
    v_retour2 bigint;
BEGIN
    IF EXISTS (SELECT 1 FROM mesure_temperature
               WHERE code_capteur IN ('BJ-01-T1', 'SE-01-T1') AND instant_mesure = v_instant) THEN
        RAISE EXCEPTION 'ECHEC : les mesures de test existent deja';
    END IF;
    INSERT INTO mesure_temperature (id_mesure, code_capteur, instant_mesure, temperature)
    VALUES (1, 'BJ-01-T1', v_instant, 20) RETURNING id_mesure INTO v_retour1;
    INSERT INTO mesure_temperature (id_mesure, code_capteur, instant_mesure, temperature)
    VALUES (2, 'SE-01-T1', v_instant, 21) RETURNING id_mesure INTO v_retour2;
    -- Les trois types partagent la sequence de chaque zone.
    INSERT INTO mesure_air (id_mesure, code_capteur, instant_mesure, valeurs_air)
    VALUES (1, 'BJ-01-A1', v_instant, ROW(10, 20, 30)::t_qualite_air),
           (2, 'SE-01-A1', v_instant, ROW(10, 20, 30)::t_qualite_air);
    INSERT INTO mesure_hydro (id_mesure, code_capteur, instant_mesure, valeurs_hydro)
    VALUES (1, 'BJ-01-H1', v_instant, ROW(55, 2)::t_hydrometrie),
           (2, 'SE-01-H1', v_instant, ROW(55, 2)::t_hydrometrie);
    SELECT id_mesure INTO STRICT v_id1 FROM z1_mes.mesure_temperature
      WHERE code_capteur = 'BJ-01-T1' AND instant_mesure = v_instant;
    SELECT id_mesure INTO STRICT v_id2 FROM z2_mes.mesure_temperature
      WHERE code_capteur = 'SE-01-T1' AND instant_mesure = v_instant;
    IF mod(v_id1, 2) <> 1 OR mod(v_id2, 2) <> 0 OR v_id1 = v_id2 OR
       v_id1 <> v_retour1 OR v_id2 <> v_retour2 OR
       current_setting('cabdd.test_id_z1')::bigint = 1 OR
       current_setting('cabdd.test_id_z2')::bigint = 2 OR
       EXISTS (SELECT 1 FROM mesure WHERE id_mesure IN (
           current_setting('cabdd.test_id_z1')::bigint,
           current_setting('cabdd.test_id_z2')::bigint)) OR
       v_id1 <= current_setting('cabdd.test_id_z1')::bigint OR
       v_id2 <= current_setting('cabdd.test_id_z2')::bigint OR
       (SELECT count(*) FROM mesure WHERE instant_mesure = v_instant AND
           code_capteur IN ('BJ-01-T1', 'SE-01-T1', 'BJ-01-A1', 'SE-01-A1', 'BJ-01-H1', 'SE-01-H1')) <> 6 OR
       (SELECT count(DISTINCT id_mesure) FROM mesure WHERE instant_mesure = v_instant AND
           code_capteur IN ('BJ-01-T1', 'SE-01-T1', 'BJ-01-A1', 'SE-01-A1', 'BJ-01-H1', 'SE-01-H1')) <> 6 OR
       (SELECT count(*) FROM mesure WHERE id_mesure IN (
           SELECT id_mesure FROM mesure WHERE instant_mesure = v_instant AND
           code_capteur IN ('BJ-01-T1', 'SE-01-T1', 'BJ-01-A1', 'SE-01-A1', 'BJ-01-H1', 'SE-01-H1'))) <> 6 OR
       EXISTS (SELECT 1 FROM mesure WHERE instant_mesure = v_instant AND
           ((code_capteur IN ('BJ-01-T1', 'BJ-01-A1', 'BJ-01-H1') AND mod(id_mesure, 2) <> 1) OR
            (code_capteur IN ('SE-01-T1', 'SE-01-A1', 'SE-01-H1') AND mod(id_mesure, 2) <> 0))) OR
       EXISTS (SELECT 1 FROM z2_mes.mesure_temperature WHERE code_capteur = 'BJ-01-T1' AND instant_mesure = v_instant) OR
       EXISTS (SELECT 1 FROM z1_mes.mesure_temperature WHERE code_capteur = 'SE-01-T1' AND instant_mesure = v_instant) OR
       (SELECT count(*) FROM mesure WHERE id_mesure = v_id1) <> 1 OR
       (SELECT count(*) FROM mesure WHERE id_mesure = v_id2) <> 1 THEN
        RAISE EXCEPTION 'ECHEC : routage ou unicite des deux mesures de test';
    END IF;
    RAISE NOTICE 'OK : insertions directes puis 6 mesures routees, IDs distincts ; temperature zone1 % / zone2 %', v_id1, v_id2;
END $$;
ROLLBACK;

\echo '=== 6. Diagnostic des prochaines valeurs des sequences LOCALES ==='
-- Lecture seule : si la prochaine valeur est deja utilisee, une insertion
-- directe dans la zone peut produire un ID duplique. Cela ne teste que la
-- prochaine valeur, pas toute la plage future. Aucune sequence n'est avancee.
\connect zone1
SELECT last_value + CASE WHEN is_called THEN 2 ELSE 0 END AS prochain FROM seq_mesure \gset z1_
\connect zone2
SELECT last_value + CASE WHEN is_called THEN 2 ELSE 0 END AS prochain FROM seq_mesure \gset z2_
\connect centre
SELECT 'zone1' AS zone, :'z1_prochain'::bigint AS prochain_id_local,
       EXISTS (SELECT 1 FROM mesure WHERE id_mesure = :'z1_prochain'::bigint) AS deja_utilise
UNION ALL
SELECT 'zone2', :'z2_prochain'::bigint,
       EXISTS (SELECT 1 FROM mesure WHERE id_mesure = :'z2_prochain'::bigint);
\echo 'ATTENTION : deja_utilise = true signale un risque de collision a corriger ; ce diagnostic ne garantit pas les insertions futures.'

\echo '=== 7. Rapport XML depuis le centre ==='
DO $$
DECLARE v_xml xml;
BEGIN
    v_xml := generer_bilan_journalier_xml(DATE '2026-02-01', DATE '2026-02-01');
    IF NOT xpath_exists('/bilanjournalier/jour/station/grandeur', v_xml) THEN
        RAISE EXCEPTION 'ECHEC : rapport XML vide ou structure inattendue';
    END IF;
    RAISE NOTICE 'OK : rapport XML non vide pour le 2026-02-01';
END $$;
-- Extrait limite : evite de saturer le terminal avec le rapport complet.
SELECT left(generer_bilan_journalier_xml(DATE '2026-02-01', DATE '2026-02-01')::text, 500) AS extrait_xml;

\echo '=== 8. Plans reels : zone 1 et fevrier 2026 ==='
-- La vue globale actuelle peut interroger les DEUX zones. Son plan le montre
-- explicitement ; ne pas conclure a une elimination de zone si deux scans sont
-- visibles. Le second plan cible explicitement la table etrangere de zone1.
EXPLAIN (ANALYZE, VERBOSE, BUFFERS)
SELECT count(*) FROM mesure_hydro
WHERE code_capteur LIKE 'BJ-%'
  AND instant_mesure >= TIMESTAMP '2026-02-01' AND instant_mesure < TIMESTAMP '2026-03-01';
EXPLAIN (ANALYZE, VERBOSE, BUFFERS)
SELECT count(*) FROM z1_mes.mesure_hydro
WHERE code_capteur LIKE 'BJ-%'
  AND instant_mesure >= TIMESTAMP '2026-02-01' AND instant_mesure < TIMESTAMP '2026-03-01';
-- Plan local dans zone1 : verifier que seule la partition 2026_02 est lue.
\connect zone1
EXPLAIN (ANALYZE, VERBOSE, BUFFERS)
SELECT count(*) FROM mesure_hydro
WHERE code_capteur LIKE 'BJ-%'
  AND instant_mesure >= TIMESTAMP '2026-02-01' AND instant_mesure < TIMESTAMP '2026-03-01';
\connect centre

\echo '=== 9. Simulation isolee de serveur distant indisponible ==='
-- On ne modifie pas les vrais serveurs et on ne coupe pas les zones. Ce test
-- utilise un serveur FDW temporaire sur le port 1 de localhost, suppose ferme.
-- L'echec de connexion est attendu ; si le port est occupe, verifier ce cas.
BEGIN;
CREATE SERVER srv_test_panne_cabdd FOREIGN DATA WRAPPER postgres_fdw
    OPTIONS (host '127.0.0.1', port '1', dbname 'zone2', connect_timeout '2');
CREATE USER MAPPING FOR CURRENT_USER SERVER srv_test_panne_cabdd OPTIONS (user 'postgres');
CREATE FOREIGN TABLE pg_temp.fd_test_panne_cabdd (id integer)
    SERVER srv_test_panne_cabdd OPTIONS (schema_name 'public', table_name 'station');
DO $$
BEGIN
    BEGIN
        PERFORM * FROM pg_temp.fd_test_panne_cabdd LIMIT 1;
        RAISE EXCEPTION 'ECHEC : le serveur indisponible a repondu';
    EXCEPTION WHEN OTHERS THEN
        IF left(SQLSTATE, 2) <> '08' THEN RAISE; END IF;
        RAISE NOTICE 'OK : echec de connexion FDW attendu (SQLSTATE %) : %', SQLSTATE, SQLERRM;
    END;
END $$;
ROLLBACK;

\echo '=== 10. Verdict sur les prochaines valeurs des sequences locales ==='
-- On termine par ce controle pour afficher les autres resultats meme si une
-- collision est detectee. La creation est temporaire et reste dans cette session.
CREATE TEMP TABLE tmp_cabdd_test_sequences AS
SELECT 'zone1' AS zone, :'z1_prochain'::bigint AS prochain_id
UNION ALL SELECT 'zone2', :'z2_prochain'::bigint;
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM tmp_cabdd_test_sequences t JOIN mesure m ON m.id_mesure = t.prochain_id) THEN
        RAISE EXCEPTION 'ECHEC : prochaine valeur d''une sequence locale deja utilisee. Verifier la sequence et les donnees de la zone.';
    END IF;
    RAISE NOTICE 'OK : prochaines valeurs locales non encore utilisees (ne garantit pas les valeurs futures)';
END $$;
DROP TABLE tmp_cabdd_test_sequences;
\echo '=== Fin des tests : examiner les plans et verifier la coordination future des sequences ==='
