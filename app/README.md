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

Par défaut le serveur écoute uniquement sur la machine locale. Les dates sont
validées côté serveur avant toute requête SQL, mais l'application ne possède ni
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

Les tests HTTP nécessitent les bases chargées ; ils n'écrivent pas dans la base.
Les tests d'interface dans un navigateur et sur le poste de démonstration restent
à effectuer après toute modification de configuration locale.
