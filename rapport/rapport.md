# Mini-projet CABDD - Reseau de capteurs environnementaux

**Universite de Bejaia - ING 4 Genie Logiciel - 2026/2027**

**Binome :** Merzouk Amine et Megharba Samou

**Variante A :** Bejaia et Jijel en zone 1 ; Setif et Bordj Bou Arreridj en zone 2.

## Introduction

Le projet modelise 12 stations et 36 capteurs de temperature, de qualite de l'air et d'hydrometrie. Les lots XML journaliers sont charges dans `centre`, puis les mesures valides sont reparties entre deux bases de zones. Le referentiel reste maitre dans `centre`, avec une copie dans chaque zone. Les mesures sont partitionnees par mois et interrogeables depuis le centre par des vues et `postgres_fdw`.

Les scripts 01 a 10 se sont executes sur PostgreSQL 18 sous Windows. Les resultats ci-dessous distinguent les observations effectuees sur ce jeu de donnees des limites trouvees par des tests complementaires. Une execution sans erreur ne suffit pas a prouver que toutes les contraintes sont garanties pour toutes les insertions futures.

## 1. Modelisation relationnelle-objet

### 1.1 Choix des objets composes

La position `(latitude, longitude, altitude)` est regroupee dans `t_position` : elle represente une localisation et se transmet en bloc a l'operation de distance. Une observation d'air est representee par `t_qualite_air(pm25, pm10, no2)` ; une observation hydrometrique par `t_hydrometrie(humidite, pluie)`. Ces types regroupent des valeurs relevees au meme instant et clarifient les parametres des fonctions. Les controles explicites restent indispensables : un type composite, a lui seul, ne garantit pas que chacun de ses champs est renseigne ou physiquement valide.

Les informations utilisees comme identifiants, dates ou liens, telles que `code_capteur`, `instant_mesure` et `id_lot`, restent des colonnes relationnelles. Cela facilite la recherche et, pour les mesures de zones, le partitionnement temporel.

### 1.2 Hierarchie et integrite

Au centre, `capteur` contient les attributs communs ; les tables filles `capteur_temperature`, `capteur_air` et `capteur_hydro` ajoutent leurs attributs. Avec `INHERITS`, interroger la table mere restitue les capteurs des trois types : 36 lignes sont attendues. Avant distribution, les mesures sont egalement organisees en tables filles selon le type.

Avec `INHERITS`, PostgreSQL ne generalise pas automatiquement les cles primaires, l'unicite et les cles etrangeres a l'ensemble de la hierarchie. Le schema initial combine donc des contraintes sur les tables filles et des triggers qui verifient notamment l'existence et le type du capteur, l'unicite des codes et la protection d'un capteur reference. Cette solution ne doit pas etre consideree comme une contrainte d'unicite globale native sous concurrence : le controle par recherche dans un trigger n'est pas une preuve d'unicite entre transactions concurrentes.

Sur une base de test PostgreSQL 18, avant distribution, quatre essais annules ont refuse : un capteur sans station, une latitude de 999, une humidite de 130 % et une mesure pour un capteur inconnu. Ces tests valident ces cas precis, pas tous les cas possibles. Les controles des zones apres distribution sont moins complets ; les limites observees sont presentees en section 3.4.

### 1.3 Oracle, chargement du referentiel et operations

Oracle propose des types objets avec sous-typage, tables d'objets, references `REF` et methodes associees aux types. PostgreSQL utilise ici des types composites, `INHERITS`, des fonctions externes et des triggers. Les mecanismes ne sont pas strictement equivalents : les contraintes et le comportement concurrent doivent etre examines pour chaque implementation.

Les trois CSV alimentent 12 stations, 36 capteurs et 6 seuils. Parmi eux, `BJ-02-A1` entre en service le 2 fevrier 2026 et `JJ-02-T1` possede une date de retrait au 17 mars 2026. Les fonctions en base calculent la distance par Haversine, evaluent des seuils et convertissent les unites. Le test entre `BJ-01` et `SE-01` donne **71,265 km** ; 0 degre Celsius donne 32 degres Fahrenheit, et 41,2 degres depasse le seuil maximal de temperature du referentiel.

## 2. Entree et sortie XML

### 2.1 Chargement et bilan de qualite

Le fichier `lots_A.xml` est lu par `psql` avec `\lo_import`, puis analyse dans PostgreSQL par `XMLTABLE`, sans conversion externe des donnees. Les 1 440 lots sont conserves dans `lot_brut` ; chaque mesure est qualifiee et, selon le cas, inseree ou conservee dans `mesure_isolee` avec son lot, sa forme XML et un motif.

| Resultat pour les lots fournis | Nombre |
| --- | ---: |
| Mesures lues dans les 1 440 lots | 33 974 |
| Mesures valides : temperature / air / hydro | 10 952 / 11 043 / 11 285 |
| Total valide | 33 280 |
| Isolees : valeur impossible | 296 |
| Isolees : valeur manquante | 194 |
| Isolees : format invalide | 174 |
| Isolees : capteur inconnu / doublon | 15 / 15 |
| Total isole | 694 |

Le controle realise apres repartition donne **33 280 + 694 = 33 974**, y compris une comparaison lot par lot. Le script 09 ajoute par ailleurs une mesure de demonstration sans `id_lot` : elle porte le total des mesures a 33 281, mais ne fait pas partie des 33 974 mesures du fichier.

Un doublon est identifie pendant le chargement par le couple `(code_capteur, instant_mesure)`, soit par comparaison avec les mesures presentes, soit par classement des occurrences valides dans le flux ; seule la premiere est retenue. Conserver les lots bruts permet de retrouver le contenu transmis, de l'auditer, de l'interroger directement et d'envisager un retraitement. `lots_contenant_capteur` retrouve 88 lots pour `BJ-02-A1` ; `compter_mesures_par_lot` compte les balises sans passer par les tables de mesures.

Si une insertion ensembliste de mesures prequalifiees echoue, le bloc PL/pgSQL revient en arriere et tente les mesures individuellement ; une insertion fautive est placee en isolement avec le message d'erreur. Le repli classe cette erreur sous `valeur_impossible`, meme si sa cause n'est pas physique. Il ne garantit pas la poursuite du chargement si l'erreur survient avant cette etape ou si l'enregistrement en isolement echoue lui-meme.

### 2.2 Bilan journalier XML

La fonction parametree `generer_bilan_journalier_xml` produit une racine `bilanjournalier`, contenant des elements `jour`, puis `station` et `grandeur`. Les attributs identifient la periode, la station, la grandeur, l'unite et le nombre de mesures ; les elements `min`, `max` et `moyenne` portent les statistiques. La structure permet de retrouver directement les resultats d'une station a une date. Les scripts 06 et 09 enregistrent le rapport indente complet dans `bilan_journalier_genere.xml`.

Extrait simplifie, issu du bilan du 1er fevrier 2026 :

```xml
<bilanjournalier debut="2026-02-01" fin="2026-02-01">
  <jour date="2026-02-01">
    <station code="BB-01" nom="Bordj Bou Arr&#xE9;ridj Port"
             wilaya="Bordj Bou Arr&#xE9;ridj" zone="2">
      <grandeur nom="temperature" unite="&#xB0;C" nbmesures="8">
        <min>0.40</min><max>12.60</max><moyenne>7.05</moyenne>
      </grandeur>
    </station>
  </jour>
</bilanjournalier>
```

La requete du bilan filtre les dates : jour de mesure superieur ou egal a la mise en service et, si elle existe, inferieur ou egal a la date de retrait. Cette borne de retrait est donc **inclusive dans le code actuel**. Le chargeur, lui, n'applique pas ce filtre a l'insertion ; cette limite est testee en section 3.4.

## 3. Distribution et vue d'ensemble

### 3.1 Referentiel et identifiants

Les deux zones disposent de copies des stations, des capteurs et des seuils. Depuis `centre`, `postgres_fdw` donne acces aux tables etrangeres `z1_ref` et `z2_ref`. Le script 08 effectue une synchronisation initiale, puis des triggers sur la station, les seuils et chaque table de capteurs propagent les insertions, mises a jour et suppressions tentees depuis le centre. Une mise a jour est effectuee en place ; si aucune ligne n'existe, une insertion est tentee. Les contraintes et l'etat des serveurs peuvent toutefois refuser une operation.

Sur les donnees fournies, les trois bases affichent chacune **12 stations, 36 capteurs et 6 seuils**. Le script 10 a verifie la modification d'une station, d'un capteur et d'un seuil, ainsi que l'ajout et la suppression d'une station et d'un capteur de test ; les changements ont ete annules. La propagation est a sens unique : une modification directe d'une zone ne remonte pas au centre. Les changements de structure SQL et les attributs propres aux sous-types de capteurs ne sont pas automatiquement propages par ces procedures.

`zone1` utilise une sequence impaire, `zone2` une sequence paire. Dans chaque zone, un trigger attribue l'ID en puisant dans la meme sequence pour les trois types de mesures, que l'insertion soit locale ou transmise depuis le centre. Il remplace tout ID fourni par le client ; le routage restitue l'ID genere avec `RETURNING`. L'unicite ainsi obtenue suppose que les sequences ne sont pas reinitialisees et que les triggers ne sont pas desactives. Une sequence n'est pas annulee par `ROLLBACK` : des trous dans la numerotation sont normaux.

### 3.2 Partitions, vue globale et plans observes

Dans chaque zone, les tables de mesures sont partitionnees par intervalle de temps : janvier a avril 2026 et une partition par defaut. Sur `centre`, les vues de mesures combinent les deux zones avec `UNION ALL`. Des triggers `INSTEAD OF INSERT` recherchent la zone du capteur et dirigent l'insertion vers la table etrangere correspondante. La migration des lots a donne 16 323 mesures en zone 1 et 16 957 en zone 2, soit 33 280 mesures valides. La requete XML reste executee depuis `centre` sur les vues reparties.

Les plans suivants proviennent de l'execution Windows transmise, pour les capteurs `BJ-%` et le mois de fevrier 2026. Les temps dependent du poste et du cache ; ils ne constituent pas une comparaison generale de performance.

```text
Vue globale sur centre :
  Append
    Foreign Scan sur z1_mes.mesure_hydro : 656 lignes
    Foreign Scan sur z2_mes.mesure_hydro : 0 ligne
  Execution Time : 4.060 ms

Acces explicite a z1_mes.mesure_hydro :
  Foreign Scan sur zone1 ; 656 lignes
  Execution Time : 2.149 ms

Plan local dans zone1 :
  Seq Scan sur mesure_hydro_2026_02 ; 656 lignes
  Execution Time : 0.278 ms
```

Le plan global montre un filtre de capteur et de date transmis dans le `Remote SQL`, mais **les deux zones sont consultees** : le fait que zone 2 retourne zero ligne ne prouve pas qu'elle a ete eliminee. L'acces explicite a `z1_mes` ne contacte que zone 1, mais l'utilisateur doit alors choisir cette zone. Le plan local ne lit que la partition de fevrier : c'est l'elimination des autres partitions pour ce filtre. Une elimination automatique de la zone inutile dans la vue globale reste a ameliorer et a verifier par un nouveau plan.

### 3.3 Zone indisponible et propagation

Un essai complementaire sur PostgreSQL 18 a temporairement modifie, dans une transaction annulee, le port de `srv_zone2` vers un port local ferme. Il s'agit d'une simulation de connexion impossible, pas de l'arret reel d'un serveur. Dans cet essai, l'acces explicitement limite a zone 1 a retourne 656 lignes, tandis que la requete sur la vue globale, le bilan global et une modification du referentiel ont echoue avec `SQLSTATE 08001`. Les vues et la propagation synchrone ne fournissent pas ici de resultat partiel ni de file d'attente pour rejouer automatiquement la modification. Apres `ROLLBACK`, les options du serveur et la modification de test ont ete restaurees.

Ces observations ne prouvent pas le comportement dans tous les cas de panne, notamment pendant une validation distribuee. `postgres_fdw` ne doit pas etre presente ici comme une garantie d'atomicite parfaite entre plusieurs serveurs en toute circonstance.

### 3.4 Limites identifiees et suite du travail

Des diagnostics supplementaires ont ete effectues dans une base de test PostgreSQL 18, avec annulation des insertions. Ils ont mis en evidence les points suivants :

- Dans `zone1`, une mesure d'un capteur inconnu, une humidite manquante dans un composite et une mesure de temperature attribuee a un capteur d'air ont ete acceptees. Le test de zone actuel ne remplace donc pas les controles d'existence, de type et de champs obligatoires du schema initial.
- Deux mesures de temperature ayant le meme couple `(capteur, instant)` ont ete acceptees dans une zone. La cle primaire actuelle inclut `(id_mesure, instant_mesure)` ; elle ne garantit pas cette unicite metier.
- Un lot de test contenant une mesure `JJ-02-T1` au 18 mars 2026, apres la date de retrait du 17 mars, a ete classe valide par le chargeur. Le bilan l'exclut par son filtre, mais le controle de periode n'est pas assure a l'ingestion. Il faut definir la convention de retrait et verifier son application dans toutes les requetes.
- La repartition observee est correcte pour les donnees fournies, mais les contraintes locales doivent etre renforcees et les tests rejoues. Il faut aussi examiner l'elimination de zone dans la vue globale et effectuer des tests de panne adaptes a un deploiement sur serveurs distincts.

Les essais sont reproductibles sur une base de test avec `sql/diagnostic_complementaire.sql`. Ils utilisent `ROLLBACK` pour les lignes et options de test, mais avancent les sequences. En consequence, le pipeline et les resultats chiffrables sont demonstrables ; les points ci-dessus restent a corriger avant d'affirmer une conformite complete du projet.
