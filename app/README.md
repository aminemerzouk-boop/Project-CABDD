# CABDD — Interface de démonstration

Cette interface consulte les données réelles du projet. La vue principale montre
le centre et les deux zones : cliquer sur un site affiche ses indicateurs et ses
stations. Cliquez sur le nom d’une station pour afficher ses capteurs, leur état
et leurs dates de service depuis le référentiel du centre. Le centre consulte les
mesures par les vues globales ; les mesures sont stockées dans les zones. Le nombre de mesures stockées peut comprendre des
mesures hors lots, indiquées séparément sous l'indicateur.

L’écran « Mesures isolées » présente les totaux par motif, un filtre, une liste
paginée et le détail avec le XML d’origine. Ces informations sont lues dans
`mesure_isolee` au centre, sans modification des données.

Les parcours interactifs complémentaires :

- **Mesures** : depuis une station, cliquez sur « Voir » à côté d'un capteur,
  ou sélectionnez l’un des capteurs du référentiel et une période. Un code
  personnalisé reste possible. Les valeurs affichent la zone réellement
  interrogée et le lien vers leur lot lorsqu’il existe.
- **Opérations objet** : la distance, la conversion et le dépassement de seuil
  utilisent les fonctions SQL et les seuils du centre. On peut aussi calculer
  la distance entre deux positions, tester les seuils de température, d’air
  et d’hydrométrie, voir les seuils franchis et les seuils configurés, convertir
  la pluie en pouces et calculer le point de rosée. Avec une humidité nulle,
  le point de rosée est indéfini. Les dépassements ne portent que sur les seuils
  configurés et pris en compte par les fonctions correspondantes.
- **Lots XML** : un identifiant affiche le XML brut et les mesures portant cet
  identifiant de lot. Chaque liste montre au maximum 100 lignes ; les totaux
  restent complets. Le lien `id_lot` des zones n'a pas de clé étrangère distante.
- **Test de routage** : choisissez un capteur du référentiel ou saisissez un
  code personnalisé. Son type est présélectionné, mais il peut être modifié pour
  tester un refus. Une insertion de température, d’air ou d’hydrométrie est tentée via
  le centre, sa présence dans chaque zone est vérifiée avant un `ROLLBACK`, puis
  le résultat est affiché. La réponse de succès n'est envoyée qu'après l'annulation.
  Aucune ligne de test n'est conservée en cas de succès ; les séquences peuvent
  avancer même après annulation. Une panne distribuée ne garantit pas l'atomicité
  parfaite : exécuter cette démonstration uniquement sur des bases de test.

Les autres écrans permettent de générer et télécharger le bilan XML, puis de
comparer trois plans : vue globale, accès FDW explicite à la zone 1 et plan local
de la zone 1. La vue globale peut consulter **les deux zones**, même avec un
filtre qui ne renvoie des lignes que pour la zone 1. Chaque plan possède un
bouton **Aide** : il explique ses étapes et ses mots-clés. Après exécution,
l'encadré bleu signale les noms de zones ou de partitions et le temps repérés
dans le texte du plan. Ce repérage est indicatif : il ne remplace pas la lecture
du plan, notamment des boucles et des étapes effectivement exécutées.

## Préparer la démonstration sous Windows 11

1. Démarrer PostgreSQL et vérifier que les bases `centre`, `zone1` et `zone2`
   existent et que les scripts 01 à 09 ont été exécutés avec succès. **Ne pas
   relancer `run_all.ps1` à la légère : il supprime et reconstruit ces bases.**
2. Dans PowerShell, à la racine du dépôt, démarrer l'application :

   ```powershell
   # Uniquement si psql n'est pas déjà dans le PATH :
   $env:PSQL = 'C:\Program Files\PostgreSQL\18\bin\psql.exe'
   $env:PGHOST = '127.0.0.1'
   $env:PGPORT = '5432'
   $env:PGUSER = 'postgres'
   $env:PGPASSWORD = 'postgres'
   python app/server.py
   ```

3. Garder ce terminal ouvert et visiter **http://127.0.0.1:8080** dans le
   navigateur. Pour arrêter le serveur : `Ctrl+C` dans le terminal.
4. Vérifier l'indicateur de connexion, cliquer sur les trois sites et une station, vérifier les mesures isolées, puis tester
   un bilan et les plans avant la démonstration. En cas d'erreur, vérifier le
   service PostgreSQL, les identifiants et les bases, puis cliquer sur actualiser.

`config.local.ps1` configure le script PowerShell de chargement mais n'est pas lu
par ce serveur Python. Utilisez les variables ci-dessus si nécessaire. Python 3
et le client `psql` sont requis ; aucun paquet Python supplémentaire n'est
nécessaire pour lancer l'interface.

## Configuration et sécurité

Variables : `PSQL` (commande ou chemin de `psql`), `PGHOST` (127.0.0.1),
`PGPORT` (5432), `PGUSER` (postgres), `PGPASSWORD` (postgres), `PORT` (8080)
et `BIND_HOST` (127.0.0.1). Les données sont relues au démarrage et au clic sur
le bouton d'actualisation ; le bilan et les plans sont calculés à la demande.
Les dates du bilan sont inclusives et la période maximale est de 367 jours inclus.

Par défaut le serveur écoute uniquement sur la machine locale. Les entrées des requêtes sont
validées côté serveur, mais l'application ne possède ni
authentification ni chiffrement : **ne pas l'exposer sur Internet ou sur un
réseau non fiable**. Ne pas utiliser les identifiants par défaut en production.

## Tests

Depuis la racine du dépôt :

```powershell
python -m unittest discover -s app/tests -v
# Pour inclure les tests HTTP, lancer d'abord le serveur dans un autre terminal :
$env:CABDD_TEST_BASE_URL = 'http://127.0.0.1:8080'
python -m unittest discover -s app/tests -v
```

Les tests HTTP nécessitent les bases de test chargées. Le test de routage tente
une insertion temporaire annulée et peut faire avancer les séquences.
Les tests d'interface dans un navigateur et sur le poste de démonstration restent
à effectuer après toute modification de configuration locale.
