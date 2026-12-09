# Mini-Projet CABDD — Réseau de Capteurs Environnementaux (Variante A)

- **Module :** Concepts Avancés de Bases de Données (CABDD) — Dr S. Chabane - Mechiouri
- **Formation :** ING 4 Génie Logiciel (2026/2027) — Université de Béjaïa
- **Binôme :** **Merzouk Amine** & **Megharba Samou**
- **Variante retenue :** **Variante A**

![Vue d'ensemble du Mini-Projet CABDD — Variante A](docs/schema_resume_projet.png)

> Guide visuel complet : [`docs/guide_visuel_projet.md`](docs/guide_visuel_projet.md)  
> Installation Windows 11 + PostgreSQL + VS Code & Bilan de `main` : [`docs/guide_installation_windows11.md`](docs/guide_installation_windows11.md)

---

## 1. Caractéristiques de notre Variante A

| Paramètre | Spécification Variante A |
| :--- | :--- |
| **Zone 1** | **Béjaïa**, **Jijel** (6 stations, 18 capteurs) |
| **Zone 2** | **Sétif**, **Bordj Bou Arréridj** (6 stations, 18 capteurs) |
| **Capteurs communs** | Température (`-T1`, en `°C`) & Qualité de l'air (`-A1`, `PM2.5`, `PM10`, `NO2` en `µg/m³`) |
| **Capteur spécifique** | **Hydrométrie (`-H1`)** : humidité relative (`%`) et pluie tombée depuis la mesure précédente (`mm`) |
| **Format XML entrant (`lots_A.xml`)** | Mesures **à plat**, valeurs en **attributs** (`<mesure capteur="..." instant="..." type="hydro" humidite="55" pluie="0.0"/>`) |
| **Organisation temporelle (Étape 3)** | Partitionnement **par mois** (`PARTITION BY RANGE` sur l'instant de mesure) |
| **Rapport XML sortant** | **Bilan journalier** : par jour, station et grandeur $\rightarrow$ `min`, `max`, `moyenne` et `nb_mesures` valides |

---

## 2. Répartition des Taches (50 % Merzouk Amine / 50 % Megharba Samou)

Afin d'avancer **en parallèle sans blocage** et de **maîtriser chacun les 3 étapes** pour le contrôle continu (50 %) et la soutenance (50 %), le travail est réparti par sous-systèmes complémentaires sur des scripts SQL séparés (zéro conflit Git) :

### Merzouk Amine — *Modèle Relationnel-Objet, Qualité/Ingestion XML & Propagation*
- **Étape 1 (`sql/02_schema_ro.sql`) ✅ fait :**
  - Définition des types composés (`t_position`, `t_qualite_air`, `t_hydrometrie`) et des énumérations métier.
  - Hiérarchie d'héritage des capteurs (`capteur` $\rightarrow$ `capteur_temperature`, `capteur_air`, `capteur_hydro`).
  - Contraintes `CHECK` d'intégrité physique (humidité $\in [0,100]$, pluie $\ge 0$, PM $\ge 0$, etc.) et **triggers PL/pgSQL** garantissant l'unicité de clé primaire et les clés étrangères sur toute la hiérarchie `INHERITS`.
- **Étape 2 (`sql/05_chargement_xml.sql`) ✅ fait :**
  - Chargement 100 % SQL de `data/lots_A.xml` et conservation intacte dans `lot_brut`.
  - Requêtes XPath directes sur les lots bruts (lots contenant un capteur donné, nombre de mesures par lot).
  - Pipeline de validation et d'isolement dans `mesure_isolee` selon les **5 motifs** (`valeur_impossible`, `valeur_manquante`, `format_invalide`, `capteur_inconnu`, `doublon`) avec preuve `valides + isolées = total XML`.
- **Étape 3 (`sql/08_propagation_referentiel.sql`) ✅ fait :**
  - Stratégie d'identifiants uniques à l'échelle du réseau (séquences impaires sur `zone1`, paires sur `zone2`).
  - Serveurs `postgres_fdw` et triggers de **propagation automatique du référentiel** de `centre` vers `zone1` et `zone2`.

---

### Megharba Samou — *Référentiel CSV & Méthodes Objet, Rapport XML & Distribution/Partitions*
- **Étape 1 (`sql/01_init_bases.sql`, `sql/03_operations_ro.sql`, `sql/04_referentiel_csv.sql`) ✅ fait :**
  - Création des 3 bases (`centre`, `zone1`, `zone2`) et chargement des 3 fichiers CSV (`stations_A.csv`, `capteurs_A.csv`, `seuils_A.csv`) vers les objets composés et sous-tables de capteurs.
  - Opérations en base sur les types composés :
    1. `distance_km(t_position, t_position)` (formule de Haversine entre deux stations) ;
    2. `depasse_seuil_*` (test de franchissement des seuils du référentiel) ;
    3. conversions d'unités adaptées à la Variante A (`°C` $\rightarrow$ `°F`, `mm` $\rightarrow$ `pouces`, point de rosée).
  - Jeux de tests prouvant le rejet des valeurs impossibles et des capteurs inexistants.
- **Étape 2 (`sql/06_rapport_xml.sql`) ✅ fait :**
  - Conception et justification de la structure XML du **Bilan journalier** (Variante A).
  - Fonction SQL/XML `generer_bilan_journalier_xml(p_date_debut, p_date_fin)` calculant `min`, `max`, `moyenne` et `nb_mesures` par jour, station et grandeur en tenant compte des dates de mise en service et de retrait.
- **Étape 3 (`sql/07_zones_partitions.sql` ✅ fait & `sql/09_centre_transparent.sql` ✅ fait) :**
  - Partitionnement temporel **par mois** dans `zone1` et `zone2`.
  - Vues globales transparentes sur `centre`, routage automatique des insertions (`INSTEAD OF INSERT`) vers la bonne zone, exécution du rapport XML depuis `centre` et analyse des plans `EXPLAIN (ANALYZE, VERBOSE)`.

---

## 3. Ordre d'Exécution des Scripts SQL Livrables

Sur une instance PostgreSQL vierge (depuis la racine du dépôt, après dépôt des fichiers dans `data/`) :

| Ordre | Fichier | Responsable | Statut | Rôle |
| :---: | :--- | :--- | :---: | :--- |
| **01** | `sql/01_init_bases.sql` | Megharba Samou | ✅ Prêt | Création des bases `centre`, `zone1`, `zone2` et extensions |
| **02** | `sql/02_schema_ro.sql` | Merzouk Amine | ✅ Prêt | Types composés, hiérarchie `capteur*`, tables et triggers d'intégrité |
| **03** | `sql/03_operations_ro.sql` | Megharba Samou | ✅ Prêt | Fonctions sur objets (distance km, seuils, conversions Variante A) |
| **04** | `sql/04_referentiel_csv.sql` | Megharba Samou | ✅ Prêt | Transformation des 3 CSV plats vers le modèle RO + tests contraintes |
| **05** | `sql/05_chargement_xml.sql` | Merzouk Amine | ✅ Prêt | Lecture SQL de `lots_A.xml`, XPath sur lots bruts, tri valides / isolées |
| **06** | `sql/06_rapport_xml.sql` | Megharba Samou | ✅ Prêt | Requête/fonction SQL/XML du **Bilan journalier** paramétré |
| **07** | `sql/07_zones_partitions.sql` | Samou & Amine | ✅ Contrôles testés | Schémas de zone, partitions mensuelles et séquences pair/impair |
| **08** | `sql/08_propagation_referentiel.sql` | Merzouk Amine | ✅ Prêt | Serveurs FDW et propagation automatique du référentiel `centre` $\rightarrow$ zones |
| **09** | `sql/09_centre_transparent.sql` | Megharba Samou | Optimisation a verifier | Vues globales, routage `INSTEAD OF INSERT`, bilan XML reparti |
| **10** | `sql/10_tests_et_plans.sql` | Amine & Samou | Tests implementes ; anomalies a corriger | Validation, `EXPLAIN ANALYZE` et simulation de panne FDW |

### Interface de démonstration

Après le chargement des bases, lancez `python app/server.py` et ouvrez
`http://127.0.0.1:8000`. Les étapes Windows, la configuration et les tests de
l’interface sont détaillés dans [`app/README.md`](app/README.md). Le lancement
de l’interface ne reconstruit pas les bases.

### Exécution rapide sous Windows 11 (PowerShell)
```powershell
.\run_all.ps1 -StopAt 4   # Tester l'Étape 1 (scripts 01 à 04)
.\run_all.ps1 -StopAt 6   # Tester les Étapes 1 et 2 (scripts 01 à 06)
.\run_all.ps1             # Tout rejouer de 01 à 10
```

Les scripts 06 et 09 affichent seulement un apercu du rapport XML. Le rapport
complet et indente est enregistre dans `bilan_journalier_genere.xml` a la racine
du projet (periode du 1 au 7 fevrier 2026). Chaque execution de 06 ou 09
remplace ce fichier ; le fichier local est ignore par Git. Apres 09, il
contient le rapport genere depuis les mesures reparties.

**Attention :** `run_all.ps1` supprime et reconstruit les trois bases. Pour
relancer uniquement les tests apres une execution reussie des scripts 01 a 09 :

```powershell
psql -h 127.0.0.1 -p 5432 -U postgres -d centre -v ON_ERROR_STOP=1 -P pager=off -f sql/10_tests_et_plans.sql
```

Le script 10 annule ses ecritures de test, mais les sequences des zones
avancent quand meme : PostgreSQL ne les annule pas avec `ROLLBACK`. Executer
sur une base de test, sans ecritures simultanees. La simulation de panne utilise
un serveur FDW distinct sur le port 1 de localhost, suppose ferme.

Pour une installation neuve, chaque zone attribue les IDs avec sa propre
sequence partagee par les insertions locales et celles venant du centre.
Le trigger local remplace aussi les IDs fournis explicitement par un client.
Les IDs impairs appartiennent a zone1, les pairs a zone2. Les tests alternent
insertions directes et routages et verifient le resultat de `RETURNING`.

**Ancienne installation :** le script `07` exige une zone vierge, même vide.
Ne rejouez pas `09` sur des zones déjà utilisées. Sauvegardez les données avant
reconstruction : `run_all.ps1` efface les trois bases. Aucune migration
automatique des anciens schémas et données n'est fournie.

Les contrôles vérifient l'existence et le type du capteur, sa zone, les champs
des composites, les bornes, les doublons et la période de service. Les dates de
mise en service et de retrait sont inclusives. Une mesure XML dont le capteur ne
correspond pas à la station ou dont la date est hors période est isolée sous
`format_invalide`. L'insertion directe dans la table mère des mesures est
refusée avant distribution ; utilisez une table typée. Après distribution, les
vues globales routent les insertions mais pas les modifications ou suppressions.

Pour tester le centre **après 05 et avant 09** :

```powershell
psql -h 127.0.0.1 -p 5432 -U postgres -d centre -v ON_ERROR_STOP=1 -P pager=off -f sql/test_integrite_centre.sql
```

Après 10, exécutez les tests locaux, routés, XML et la simulation de panne :

```powershell
psql -h 127.0.0.1 -p 5432 -U postgres -d centre -v ON_ERROR_STOP=1 -P pager=off -f sql/diagnostic_complementaire.sql
```

Ces tests sont réservés à une base de test, sans opérations simultanées. Leurs
écritures sont annulées mais les séquences avancent. La simulation modifie
provisoirement les options de `srv_zone2`, exige les droits d'administration et
suppose le port local 1 fermé. Elle ne remplace pas un test réel de panne sur
serveurs distincts. La vue globale peut encore consulter les deux zones.

---

## 4. Documentation de Coordination du Binôme

- [`docs/contrat_conception_variante_A.md`](docs/contrat_conception_variante_A.md) : Contrat technique figé entre Amine et Samou (noms exacts des types, colonnes, tables et signatures de fonctions).
- [`docs/plan_rapport_10_pages.md`](docs/plan_rapport_10_pages.md) : Répartition page par page du rapport final (10 pages max) et liste de toutes les questions théoriques/pratiques de l'énoncé.
- [`data/README.md`](data/README.md) : Emplacement des 4 fichiers de la Variante A (`stations_A.csv`, `capteurs_A.csv`, `seuils_A.csv`, `lots_A.xml`).
- [`rapport/rapport.md`](rapport/rapport.md) : Rapport source, resultats, plans et limites constatees.
- [`rapport/rapport.pdf`](rapport/rapport.pdf) : Version PDF. Pour la régénérer après modification du Markdown : `python -m pip install reportlab`, puis `python rapport/generer_pdf.py`. Ce programme ne sert qu'a la mise en page du rapport.

---

## 5. Checklist d'Avancement par Étape

- [x] **Démarrage** : Fichiers officiels `stations_A.csv`, `capteurs_A.csv`, `seuils_A.csv` et `lots_A.xml` déposés dans `data/`.
- [x] **Fin Étape 1** : `01` à `04` prêts à s'exécuter sans erreur (`.\run_all.ps1 -StopAt 4`) ; les 36 capteurs remontent via `SELECT * FROM capteur` ; les valeurs impossibles et capteurs inconnus sont rejetés ; les 3 opérations fonctionnent.
- [x] **Fin Étape 2** : `05` et `06` prêts à s'exécuter (`.\run_all.ps1 -StopAt 6`) ; `lots_A.xml` chargé en pur SQL (`33 280` valides + `694` isolées = `33 974`) ; lots bruts interrogeables en XPath ; Bilan journalier XML généré.
- [x] **Fin Étape 3 (scripts)** : `07` (partitions Samou) ✅, `08` (propagation Amine) ✅, `09` (transparence centre Samou) ✅ — chaîne 01→09 testée de bout en bout (33 280 mesures réparties, unicité des IDs, bilan XML depuis le centre).
- [ ] **Fin Étape 3 (finale)** : contrôles corrigés et tests rejoués ; l’optimisation de la vue globale et les pannes sur serveurs distincts restent à valider.

---

## 6. 🔑 Mot de passe PostgreSQL oublié / mauvais identifiants (Windows)

Symptôme : `FATAL: password authentication failed for user "postgres"` lors de `.\run_all.ps1`.

### Réinitialiser le mot de passe (méthode pg_hba en `trust`)
1. Ouvrir `C:\Program Files\PostgreSQL\18\data\pg_hba.conf` (en admin, ex. Bloc-notes "Exécuter en tant qu'administrateur")
2. Remplacer `scram-sha-256` / `md5` par **`trust`** sur les lignes `local` et `host` :
   ```
   local   all   all                 trust
   host    all   all   127.0.0.1/32  trust
   host    all   all   ::1/128       trust
   ```
3. Redémarrer le service : `services.msc` → **postgresql-x64-18** → Redémarrer
   (ou PowerShell admin : `Restart-Service postgresql-x64-18`)
4. Ouvrir un terminal et définir un nouveau mot de passe :
   ```powershell
   psql -h 127.0.0.1 -U postgres -d postgres
   ALTER USER postgres PASSWORD 'postgres';
   ```
5. Remettre `scram-sha-256` dans `pg_hba.conf`, redémarrer le service → le mot de passe est de nouveau exigé.

### 🔧 Configurer SES identifiants une fois pour toutes (binôme)
Chaque membre du binôme définit **ses propres** identifiants dans un fichier **local et non commité** :
```powershell
# 1. Copier le modèle (une seule fois)
Copy-Item config.example.ps1 config.local.ps1
# 2. Éditer config.local.ps1 et mettre SON user / mot de passe :
#    $PGConfig = @{ HostName="127.0.0.1"; Port=5432; User="postgres"; Password="MON_MDP" }
# 3. Lancer : run_all.ps1 lit automatiquement config.local.ps1
.\run_all.ps1                 # lit config.local.ps1
# ou forcer en ligne de commande (prioritaire sur le fichier) :
.\run_all.ps1 -User postgres -Password 'ton_mot_de_passe'
```
> `config.local.ps1` est dans `.gitignore` : **aucun mot de passe n'est jamais poussé sur GitHub**. Samou met ses identifiants sur sa machine, Amine les siens sur la sienne.

### Lancer le projet avec TES identifiants
```powershell
$env:PGPASSWORD = 'ton_mot_de_passe'   # évite de l'écrire en clair
.\run_all.ps1
```
> Astuce : `psql -U postgres -d postgres` te connecte sans mot de passe si `pg_hba.conf` est en `trust` (pratique en local pour les tests).

---

## 7. 📝 Capturer les résultats dans des fichiers Markdown (pour le rapport)

### a) Toute une session psql dans un fichier (sortie alignée, dans un bloc ```)
```powershell
psql -h 127.0.0.1 -U postgres -d centre -P pager=off -f sql\06_rapport_xml.sql > rapport\captures\06_resultats.md 2>&1
```
Entoure le contenu collé dans le `.md` de clôtures ``` pour un rendu propre.

### b) Un tableau Markdown directement (séparateur `|` + ligne d'en-tête)
```powershell
psql -h 127.0.0.1 -U postgres -d centre -P pager=off -A -F " | " `
  -c "SELECT zone, count(*) AS nb_mesures FROM v_mesure_plat GROUP BY zone ORDER BY zone;"
```
Résultat : un vrai tableau Markdown `| zone | nb_mesures |` copiable tel quel dans le rapport.
Options utiles : `-A` = unaligned, `-F " | "` = séparateur, `--pset=tuples_only=on` (-t) = sans en-tête/foot.

### c) Le bilan XML dans un fichier (pour l'annexe du rapport)
```powershell
psql -h 127.0.0.1 -U postgres -d centre -P pager=off -t -A `
  -c "SELECT generer_bilan_journalier_xml(DATE '2026-02-01', DATE '2026-02-07')::text" > rapport\captures\bilan_2026-02-01_07.xml
```

### d) Un EXPLAIN ANALYZE dans le .md (tâche 10)
```powershell
psql -h 127.0.0.1 -U postgres -d centre -P pager=off -A -t `
  -c "EXPLAIN (ANALYZE, VERBOSE, BUFFERS) SELECT count(*) FROM mesure_hydro WHERE instant_mesure >= '2026-02-01' AND instant_mesure < '2026-03-01';" > rapport\captures\explain_pruning.md
```
Colle le résultat entre ```sql ... ``` dans le rapport.

### e) Depuis l'intérieur de psql : \o (écrire la sortie dans un fichier)
```sql
\o rapport/captures/ma_requete.md
SELECT ... ;
\o
```
(`\o` seul referme le fichier et revient à l'écran.)
