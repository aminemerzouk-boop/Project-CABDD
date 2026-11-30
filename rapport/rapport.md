# Mini-projet CABDD — Réseau de capteurs environnementaux

**Université de Béjaïa — ING 4 Génie logiciel — 2026/2027**

**Binôme :** Merzouk Amine et Megharba Samou. **Variante A :** Béjaïa et Jijel en zone 1 ; Sétif et Bordj Bou Arréridj en zone 2.

## Introduction et méthode

Le projet modélise 12 stations et 36 capteurs de température, de qualité de l’air et d’hydrométrie. Les lots XML sont chargés au centre, puis les mesures valides sont réparties entre deux zones. Chaque zone conserve une copie du référentiel et des mesures partitionnées par mois. Les vues et `postgres_fdw` permettent une interrogation depuis le centre.

La version corrigée des scripts 01 à 10, ainsi que les tests complémentaires avant et après distribution, ont été exécutés sur une base de test PostgreSQL 18.7 sous Linux. Les plans Windows cités plus bas proviennent d’une exécution antérieure aux corrections et ne prouvent pas les nouveaux contrôles. Les observations sont limitées aux scénarios effectivement testés.

## 1. Modélisation relationnelle-objet

### 1.1 Types composés et héritage

`t_position` regroupe latitude, longitude et altitude ; `t_qualite_air` regroupe PM2.5, PM10 et NO2 ; `t_hydrometrie` regroupe humidité et pluie. Les champs des composites sont explicitement contrôlés, car un composite non nul peut contenir un attribut nul. Les bornes physiques sont vérifiées au centre et dans les zones. Les identifiants, dates et liens restent des colonnes relationnelles afin de faciliter les recherches et le partitionnement.

La table `capteur` contient les attributs communs et les tables héritées ajoutent des propriétés spécifiques. PostgreSQL n’étend pas automatiquement les clés et les clés étrangères à toute la hiérarchie `INHERITS`. Un registre de codes, maintenu par triggers et doté d’une clé primaire, assure l’unicité des capteurs entre les tables, y compris dans le test concurrent effectué. Les clés étrangères protègent les mesures contre la suppression d’un capteur référencé ; les triggers vérifient également leur type et leur période de service. Avant distribution, la table mère des mesures sert à interroger la hiérarchie : une insertion directe dans cette table est refusée au profit des tables typées.

Oracle dispose de types objets avec sous-typage, de tables d’objets, de références `REF` et de méthodes associées ; PostgreSQL utilise ici composites, héritage de tables et fonctions externes. Ces mécanismes ne sont pas strictement équivalents et leurs contraintes doivent être vérifiées séparément.

### 1.2 Référentiel et opérations

Les trois CSV fournissent 12 stations, 36 capteurs et 6 seuils. `BJ-02-A1` entre en service le 2 février 2026 et `JJ-02-T1` est retiré le 17 mars 2026. Les fonctions en base calculent une distance Haversine, évaluent les seuils et convertissent les unités. Les tests donnent 71,265 km entre `BJ-01` et `SE-01`, 32 °F pour 0 °C et un dépassement du seuil de température pour 41,2 °C.

## 2. Entrée et sortie XML

### 2.1 Ingestion et qualité

`psql` importe `lots_A.xml` avec `\lo_import` ; PostgreSQL extrait les lots et mesures avec `XMLTABLE`, sans transformation externe du fichier. Les lots bruts sont conservés ; les mesures rejetées sont isolées avec leur lot, leur XML et un motif. La qualification vérifie notamment capteur, type, station du lot, attributs, format, bornes physiques, période de service et doublons.

| Résultat des lots fournis, après correction | Nombre |
| --- | ---: |
| Mesures lues dans 1 440 lots | 33 974 |
| Valides : température / air / hydro | 10 952 / 11 043 / 11 285 |
| Total valide | 33 280 |
| Isolées : valeur impossible / manquante | 296 / 194 |
| Isolées : format invalide / capteur inconnu / doublon | 174 / 15 / 15 |
| Total isolé | 694 |

La comparaison effectuée lot par lot confirme **33 280 + 694 = 33 974**. Le script 09 ajoute une mesure de démonstration sans `id_lot`, hors de ce total. `lots_contenant_capteur` retrouve 88 lots pour `BJ-02-A1` ; `compter_mesures_par_lot` compte les balises sans interroger les mesures extraites.

La qualification attribue les écarts de station et de période au motif `format_invalide`, en l’absence de motif dédié. Un doublon utilise le couple `(code_capteur, instant_mesure)`. Si une insertion ensembliste rencontre une violation de données prévue, elle est retentée ligne par ligne ; un doublon concurrent est isolé comme `doublon`, les autres violations interceptées comme `valeur_impossible`. Une panne de connexion ou une autre erreur non prévue est propagée et ne doit pas être présentée comme une valeur invalide. Les lots bruts restent consultables pour audit et retraitement.

### 2.2 Bilan journalier

`generer_bilan_journalier_xml` produit une racine `bilanjournalier`, puis des éléments `jour`, `station` et `grandeur` contenant nombre de mesures, minimum, maximum et moyenne. Les scripts 06 et 09 écrivent le XML complet indenté dans `bilan_journalier_genere.xml`.

La convention retenue conserve celle du rapport initial : le jour de mise en service et celui de retrait sont **inclusifs**. Une mesure après le retrait ou avant la mise en service est refusée à l’insertion ou isolée lors de l’ingestion ; un changement de dates incompatible avec l’historique est refusé. Un test accepte le 17 mars 2026 à 23 h 59 et refuse le 18 mars pour `JJ-02-T1`. Les dates sont des dates locales sans fuseau horaire, conformément au type `timestamp` utilisé dans le projet.

## 3. Distribution, tests et limites

### 3.1 Propagation et intégrité des zones

Le référentiel maître est dans `centre` et copié dans les deux zones. Le script 08 synchronise les stations, capteurs et seuils, puis des triggers propagent leurs modifications depuis le centre. Le test d’intégration vérifie des mises à jour et l’ajout puis la suppression d’objets temporaires, avant annulation. La propagation est à sens unique : une modification directement effectuée dans une zone ne remonte pas au centre. Les attributs propres aux sous-types et les changements de structure ne sont pas propagés automatiquement. Après distribution, `id_lot` est conservé dans les zones mais aucune clé étrangère locale ne le relie au lot brut du centre ; les insertions directes en zone exigent donc une discipline applicative pour ce lien.

Les zones contrôlent existence et type du capteur, station et zone, champs obligatoires des composites, bornes physiques, période de service et unicité du couple capteur/instant. Une modification incompatible du rattachement, de la zone ou des dates d’un capteur ayant des mesures est refusée. Les tests complémentaires vérifient des insertions locales et routées, des modifications et suppressions, et des rejets précis. Des essais concurrents ont également vérifié le rejet d’un code capteur dupliqué entre tables héritées, d’un couple capteur/instant dupliqué et d’une modification de date incompatible avec une insertion simultanée. Ces essais ne constituent pas une preuve exhaustive de tous les scénarios concurrents.

Une séquence commune aux trois types de mesures attribue des identifiants impairs en zone 1 et pairs en zone 2. Le trigger local remplace même un identifiant fourni ; le routage restitue l’identifiant par `RETURNING`. Cette propriété suppose que les séquences ne sont pas réinitialisées et que les triggers restent actifs. Un `ROLLBACK` n’annule pas l’avancement d’une séquence. Les zones comptent respectivement 16 323 et 16 957 mesures issues des lots, plus une mesure de démonstration en zone 1.

### 3.2 Partitions et plans

Chaque table de mesures possède des partitions mensuelles de janvier à avril 2026 et une partition par défaut. Au centre, les vues réunissent les deux zones avec `UNION ALL` ; des triggers `INSTEAD OF INSERT` routent vers la zone appropriée. Les vues globales ne proposent pas ici de routage transparent des modifications et suppressions de mesures ; celles-ci doivent être effectuées dans la zone concernée.

Les plans ci-dessous proviennent de l’exécution Windows **antérieure aux corrections**, pour les capteurs `BJ-%` en février 2026. Ils illustrent le comportement observé, sans certifier les performances de la version corrigée ; les temps dépendent du poste et du cache.

```text
Vue globale au centre : 2 Foreign Scan, zone 1 : 656 lignes ; zone 2 : 0
  Execution Time : 4.060 ms
Accès explicite à z1_mes.mesure_hydro : 656 lignes
  Execution Time : 2.149 ms
Plan local : Seq Scan sur mesure_hydro_2026_02 ; 656 lignes
  Execution Time : 0.278 ms
```

Après correction, le même test sur PostgreSQL 18.7 sous Linux a de nouveau consulté les deux zones (656 et 0 lignes ; 1,726 ms) ; l’accès explicite à zone 1 a pris 1,090 ms. Le plan local n’a lu que la partition de février, cette fois par `Index Only Scan` (0,344 ms). Ces temps sont des observations ponctuelles, non comparables directement aux temps Windows.

Le plan global consultait les deux zones, même si la seconde ne retournait aucune ligne. L’accès explicite à zone 1 ne contacte que celle-ci. Le plan local ne lisait que la partition de février. L’élimination automatique de la zone inutile dans la vue globale reste à améliorer et à mesurer sur le déploiement réel.

### 3.3 Panne et précautions

Sur PostgreSQL 18.7, un essai a temporairement remplacé le port de `srv_zone2` par un port fermé, dans une transaction annulée. L’accès explicitement limité à zone 1 a retourné 656 lignes ; la vue globale, le bilan et une modification du référentiel ont échoué avec `08001`. Il s’agit d’une simulation de connexion impossible, non d’un arrêt réel de serveur. Aucun résultat partiel ni mécanisme de rattrapage automatique n’est garanti. `postgres_fdw` ne garantit pas une atomicité parfaite multisite dans tous les cas de panne.

Les scripts de régression sont `sql/test_integrite_centre.sql` après 05 et avant 09, puis `sql/diagnostic_complementaire.sql` après 10. Ils annulent leurs écritures mais font avancer les séquences. La reconstruction par 01 supprime les trois bases. Le nouveau script 07 exige une zone vierge : une ancienne installation doit être sauvegardée puis reconstruite ou migrée par une procédure spécifique ; les nouvelles contraintes ne constituent pas une migration automatique des données existantes. Un déploiement sur serveurs distincts, la reprise après panne et des tests de concurrence plus larges restent à valider.
