# The Brain, le moteur de mémoire

Facultatif : Ari fonctionne sans lui. Il lit des conversations et des
transcriptions locales, en tire des fiches sourcées et répond en ligne de commande.

## Installation

Il faut macOS, Python 3.12 ou plus récent, Git et [Ollama](https://ollama.com).
Depuis la racine du dépôt :

```sh
python3 -m brain.install
python3 -m brain.install --model
OLLAMA_HOST=127.0.0.1:11437 ollama pull qwen2.5:3b
python3 -m brain.install --pipeline
```

La première commande crée le dossier privé et la commande `brain`. La dernière
planifie le traitement de nuit. **Elle ajoute aussi un bloc à `~/.claude/CLAUDE.md`
et `~/.codex/AGENTS.md`, et un hook à `~/.claude/settings.json`**, pour que ces
agents consultent la mémoire. L’original est copié dans `backups/`. Pour ne pas
toucher à ces fichiers, s’arrêter avant et lancer `brain run` à la main.

La recherche hybride est facultative ; sans elle, `brain search` cherche dans le texte :

```sh
npm install --prefix "$HOME/Library/Application Support/The Brain Runtime/qmd" @tobilu/qmd
```

Un projet se décrit dans `taxonomies/` : partir de
[exemple.json.modele](../taxonomies/exemple.json.modele) et enregistrer la copie dans
`~/Library/Application Support/The Brain/taxonomies/studio.json`. Pour regrouper
plusieurs dossiers sous un même nom, remplir `project_aliases` dans `config.json` :
`{"studio": ["studio*", "*studio-site*"]}`.

## Projets

`brain projects` liste les projets vus dans les échanges, du plus actif au moins actif,
avec leurs mots distinctifs. Les dossiers de passage sont écartés. Ari s’en sert pour l’import.

## Fonctionnement

Mémoire locale sur macOS. Le coffre Obsidian dédié se trouve dans
`~/Library/Application Support/The Brain/Vault`. Les fiches de `Fiches/` pointent
vers les pages de `Projets/`. Chaque assertion cite sa plateforme, sa date et une
référence résoluble. Le dépôt Git du coffre n’a pas de remote.

La note `Carte.md` relie les sources aux périodes, aux projets archivés et aux
fiches sourcées. La vue Graphe d’Obsidian affiche ces liens. Les pages de la
carte contiennent les nombres de messages et de sessions des projets.

## Exploitation

La CLI est installée dans `~/.local/bin/brain`.

| Commande | Usage |
| --- | --- |
| `brain doctor` | État du modèle, de QMD, de Git et de launchd |
| `brain status` | Conversations, messages et file d’analyse par source |
| `brain import --dry-run` | Répertoires, exclusions et nombre d’entrées détectées |
| `brain run --dry-run --limit 4` | Simulation d’import et de consolidation sans écrire dans le coffre |
| `brain run` | Import, consolidation, publication Git, indexation et rapport |
| `brain catch-up` | Rattrapage immédiat de Claude Code et Codex, jusqu’à vider la file |
| `brain codex-backfill --role all --budget 18000 --limit 10000` | Rattrapage ponctuel via GPT‑6 Luna avec l’accès Codex existant |
| `brain search "projet sujet"` | Recherche QMD avec repli textuel et aperçu global pour les questions générales sur un projet |
| `brain context "question"` | Passages de plusieurs fiches liées, avec dates et références contrôlées |
| `brain publish --dry-run` / `brain publish` | Inspecter ou publier les dossiers et réindexer sans relancer l’analyse |
| `brain purge --plan FICHIER --dry-run` | Inspecter les retraits d’un lot relu |
| `brain purge --plan FICHIER` / `brain purge --restore LOT` | Appliquer ou rétablir ce lot et mettre à jour l’index |
| `brain read ID` / `brain source RÉF` | Fiche ou métadonnées de la source |
| `brain schedule 03:00` | Horaire local de l’agent utilisateur |

`com.aristide.the-brain` est le service de traitement. Le calendrier déclenche le
traitement à 03 h. L’ouverture de session et une relance toutes les 15 minutes
couvrent aussi le rattrapage et les lots du premier import. Le service Ollama
`com.aristide.the-brain.ollama` écoute sur `127.0.0.1:11437`, en mode local,
avec le modèle configuré dans `config.json`. Le premier traitement des historiques se poursuit par lots
après la copie de l’archive. Un rattrapage demandé enchaîne les lots et publie
les fiches au fil de l’analyse. L’agent redémarre Ollama si son API locale
cesse de répondre. Le dernier rapport se trouve dans
`~/Library/Application Support/The Brain/reports/latest.json`. Les sorties
launchd et les rapports précédents sont dans `logs/` et `reports/`.

`codex-backfill` transmet les extraits admissibles à Codex sur demande explicite.
Il commence par les messages utilisateur et maintient les propositions au
statut proposé. Il vérifie le quota avant chaque lot et s’arrête au seuil de
90 % sur l’une des fenêtres ou à la fin du budget de temps. Le rapport agrégé
est dans `reports/codex-backfill.latest.json`.

La configuration privée `config.json` contient les chemins des sources et les
motifs glob de `exclude.sources`, `exclude.projects` et `exclude.conversations`.
Les règles s’appliquent à l’import. Modifier une exclusion n’efface pas
l’historique déjà écrit. Validations, corrections et propositions gardent leur
source. Un changement local dans une fiche ou une page projet reste en place
et apparaît sous `conflits_écriture`. La CLI continue de lire sa dernière version
publiée jusqu’à résolution. Une sauvegarde des consignes d’agents existantes
se trouve dans `backups/`.

## Transcriptions de réunions, d’appels et d’événements

Le dossier privé `~/Library/Application Support/The Brain/Transcriptions à traiter`
accepte les fichiers UTF-8 `.txt`, `.md`, `.srt` et `.vtt`. Le dépôt déclenche
le traitement local. Le passage de rattrapage planifié couvre aussi les sous-dossiers.
Un texte peut commencer par les champs facultatifs `Titre`, `Date` (AAAA-MM-JJ),
`Projet`, `Participants`, `Client`, `Type` et `Sujets`. Une date au début
du nom de fichier et un sous-dossier suffisent pour classer l’échange dans un projet.

Les synthèses se trouvent dans `Sources/Echanges/`. Elles relient les échanges
aux projets, personnes, clients et sujets connus. Les engagements explicites
forment des tâches. `brain source RÉF` retrouve le fichier et la ligne ou
l’horodatage d’une citation. Les transcriptions intégrales restent en dehors du
coffre Git et de l’index QMD.

## Dossiers de synthèse

Les dossiers relus sont stockés dans `dossiers/*.json` à la racine privée de
l’installation. Chaque assertion porte des références de messages du projet.
Le champ `aliases` fait remonter le dossier pour les formulations courantes qui
nomment ce projet. La publication suit les règles habituelles du coffre pour
préserver les modifications manuelles et signaler les conflits.

## Aperçus de projets

Les projets configurés dans `taxonomies/*.json` ont une page globale dans
`Projets/`, des pages thématiques dans `Chantiers/` et un index détaillé dans
`Archives/`. Les aperçus et chantiers sont projetés dans l’index de recherche;
les index détaillés restent dans le coffre. `brain read ID` lit aussi ces pages
à partir de leur identifiant. Une recherche limitée au nom du projet ou une
question générale à son sujet fait remonter l’aperçu; une recherche précise
continue de privilégier les fiches et dossiers correspondants.

La taxonomie privée peut rattacher des identifiants de projet fragmentés à un
chantier. Les fichiers privés `syntheses/*.json` contiennent les synthèses
relues, leurs statuts et leurs références. Le traitement ordinaire actualise
les regroupements, les liens, les repères extraits et la couverture publiée.
Une synthèse relue garde sa propre date de couverture. Les fiches ambiguës
restent consultables par la recherche et dans l’index des archives.

La page `Suivi/<projet>-suivi.md` réunit les décisions, les étapes ouvertes
et leur historique. Une question sur les engagements ou l’avancement la fait
remonter en premier. Les événements relus se trouvent dans `suivi/*.json`
à la racine privée. Le pipeline y rapproche les signaux importés depuis la
position enregistrée dans ce fichier. Il affiche une correction ou un résultat
rapporté comme élément à relire, avec sa source. Les clôtures relues demandent
une source utilisateur ou participant. L’échéance et le responsable sont
facultatifs et s’affichent seulement si la source permet de les renseigner.

`brain context` suit au plus un saut de liens parmi les fiches publiées qui
correspondent à la question. Il borne le nombre de passages, conserve leurs
statuts et contrôle chaque citation dans l’archive locale. `--jusqu-au AAAA-MM-JJ`
limite les résultats par date des sources. La commande signale une couverture
partielle ou l’absence de preuve pour un résultat demandé. Claude Code utilise
ce même contexte via son hook. Voir les [sources de recherche](../docs/recherche-memoire.md).

Une purge porte sur des faits identifiés par leur fiche, leur source et leur
empreinte. Les faits masqués restent dans SQLite. Quand une fiche perd son
dernier fait actif, sa version publiée rejoint `archives-fiches/` hors du
coffre et de QMD. Les modifications manuelles bloquent les retraits de la
fiche concernée. Le rapport du lot se trouve dans `reports/`.

## Sources et confidentialité

Claude Code et Codex sont lus depuis leurs journaux JSONL locaux. Les dossiers
d’exports et d’entrée AI ChatBridge attendent du JSON structuré. Ils sont privés,
hors du coffre, et permettent de brancher une collecte authentifiée séparément.
Un dossier vide apparaît comme une source indisponible. Les échanges collectés,
leurs identifiants et leurs positions durables se trouvent dans
`archive.sqlite`. Seules les fiches, les aperçus de projet et les chantiers
générés sont projetés dans `search/` et indexés par QMD. Le traitement par
défaut fonctionne en local avec Ollama.
Les instructions de rappel des clients CLI demandent une recherche et des
citations courtes lorsque leur tâche dépend d’un contexte passé. Le hook
Claude Code ajoute un extrait sourcé pour une demande liée à une fiche connue.

Le verrou évite les traitements simultanés. Les messages et positions sont
inscrits dans la même transaction SQLite. La publication des fiches journalise
les empreintes attendues avant l’écriture pour reprendre après interruption.
Les changements Git sont locaux.

Pour redéployer après une modification du code, relancer
`python3 -m brain.install --model --pipeline` recopie la CLI et laisse chargés
les agents dont la configuration est identique.
