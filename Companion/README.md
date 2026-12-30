# Ari · Mac

Ari s’ouvre sur Aujourd’hui. Les données restent dans `~/Library/Application Support/The Brain/Memo`. Les listes, personnes et missions sont des fichiers locaux.

## De la voix aux actions

- Après la transcription, le modèle Apple installé sur le Mac propose un titre, des tâches, des idées et des personnes. Rien n’est ajouté sans validation : « Tout garder », ou ✓ et ✕ ligne par ligne, dans la prise ou dans Aujourd’hui. Chaque ligne se corrige sur place : texte, type, date, format et projet. Un message permet d’annuler pendant quelques secondes. Le modèle peut se tromper ou oublier un élément.
- Il n’y a pas de mode à choisir. Après la transcription, Ari reconnaît une note à voix haute, un échange de travail ou un échange personnel. Un échange de travail donne un compte rendu : constats, décisions, points débattus, à faire, questions ouvertes. Un échange personnel tient en deux phrases et ce qu’il ne faut pas oublier. Les rubriques vides ne s’affichent pas. Le type se change au-dessus de la prise, et le compte rendu est refait.
- Dans un compte rendu, un chiffre qui n’a pas été prononcé est écarté. Si le modèle le reformule mal, Ari cite la phrase et son minutage. Le modèle peut encore se tromper sur le reste.
- Si un rendez-vous à plusieurs a lieu au même moment et que l’échange en parle, la prise reprend son titre et ses participants. Sinon Ari demande « C’était… ? » sans rien changer.
- Quand une app d’appel du Mac (WhatsApp, FaceTime, Zoom, Teams, navigateur…) utilise le micro et le son, Ari propose d’enregistrer. Il n’enregistre jamais seul et n’écoute rien pour le savoir. Un appel passé sur le téléphone n’est pas détecté : le mettre sur haut-parleur près du Mac et lancer la prise. Les voix ne sont alors pas séparées. Se coupe dans Réglages › Audio.
- macOS refuse parfois son modèle pendant quelques minutes. Ari attend et réessaie.
- Corriger un nom dans une proposition l’apprend au dictionnaire et le remplace partout : prises, tâches, fiches et dépôt The Brain. Si le mot remplacé existe en français, Ari demande avant de le retenir. Dans une prise, « Corriger un mot » liste les noms incertains. Le dictionnaire se gère dans les réglages. Il connaît déjà « Ari » : « Aris » ou « Arri » sont corrigés partout, « Harry », « Harris » ou « Alice » seulement après « l’application » ou « l’assistant ». La sortie brute reste dans passages.json.
- Après une note vocale, Ari revient sur Aujourd’hui, où les propositions arrivent. Une prise avec le son du Mac reste ouverte.
- Une échéance n’est proposée que si elle a été prononcée. Un titre saisi à la main n’est jamais remplacé.
- Les idées portent un format : vidéo, article, post LinkedIn, post Instagram ou fonctionnalité.
- Une personne gardée crée un profil, ou complète celui qui porte le même nom. « C’est moi » désigne son propre profil et lui attribue les notes vocales.
- L’ajout rapide comprend « appeler Camille demain 15h #Studio p1 » : date, heure, projet et priorité. Un `#nom` inconnu crée le projet. Une heure explicite pose une alarme. Les tournures parlées marchent aussi : « aujourd’hui, je dois finaliser le site avant 16 heures pour le projet Studio, c’est urgent ». Dit à voix haute, un projet n’est reconnu que s’il existe déjà.
- Sans projet dans la phrase, Ari le devine si deux mots au moins y mènent nettement. Sinon il demande « Quel projet ? » avec les trois réponses les plus probables (⌘1 à ⌘3 dans l’ajout rapide). Entrée sans répondre laisse la tâche sans projet.
- « Nouveau projet », puis « Importer depuis The Brain… » propose les projets vus dans les échanges. `ari projet "Nom" --description … --entendu … --mots …` crée ou complète un projet.
- Les projets se créent avec + dans la barre latérale et se modifient depuis leur page ou par clic droit. « Entendu aussi comme » aide à reconnaître un nom mal transcrit.

## Au quotidien

- Le point du matin et le point du soir résument la journée et font décider de chaque tâche restante. Les rappels à heure fixe sont facultatifs.
- « Préparer » sur un rendez-vous réunit profils, engagements, derniers échanges et passages de The Brain.
- ⇧⌥ Espace ouvre l’ajout rapide depuis n’importe quelle app. Un second appui dicte. Une phrase courte revient en texte modifiable, un propos plus long devient une note triée.

## Actions rapides

Chaque ligne a un menu : clic droit, ou « … » au bout de la ligne.

| Élément | Actions |
| --- | --- |
| Enregistrement | écouter, garder ou ignorer les propositions, créer une tâche, renommer, classer, copier, transcrire, corbeille |
| Tâche | terminer, aujourd’hui, demain, lundi, sans date, priorité, attente, projet, supprimer |
| Idée | créer une tâche, format, projet, copier, supprimer |
| Personne | enregistrer un échange, créer une tâche, modifier, supprimer |
| Mission | statut, copier, supprimer |
| Rendez-vous | rejoindre, préparer, enregistrer, créer une tâche |
| Projet | nouvelle tâche, nouvelle idée, couleur, modifier |

Une suppression est immédiate et « Annuler » reste affiché quelques secondes. Un enregistrement part à la corbeille du Mac, même sans transcription ou pendant son traitement. « Supprimer » pendant une prise l’arrête et la jette sans la transcrire. Le texte déjà déposé dans The Brain n’est pas retiré.

## Commandes

- ⌘ N ouvre une tâche. Un clic sur une tâche l’ouvre sur place, un clic sur sa date la replanifie. 
- ⌘ K ouvre la recherche. ⌘ 0 ramène la fenêtre principale. Fermer la fenêtre laisse les alarmes en service tant que l’application tourne.
- ⌘ R lance ou arrête une prise. Dans la barre des menus, le clic affiche les actions rapides, Option-clic bascule la capture et le clic droit ouvre Ari.
- En haut à droite, le micro permet de choisir les sources avant la capture. Prévenir les participants et obtenir leur accord. La pause interrompt les deux pistes. Un repère permet de revenir au passage en lecture.
- Dans le Centre de contrôle, ouvrir Modifier les commandes et chercher Ari. Si le contrôle WidgetKit ne figure pas dans la galerie, ajouter la commande Raccourcis et lui assigner le raccourci existant « Mémo — Enregistrer ». La vérification des réglages Ari détecte seulement les contrôles déjà ajoutés.

## Données et confidentialité

- Calendrier et Rappels sont facultatifs. La lecture couvre environ un mois passé et trois mois à venir pour les événements. Rappels affiche les éléments incomplets en lecture seule.
- Les alarmes nécessitent une session ouverte, le Mac éveillé, un volume audible et Ari en cours d’exécution. Les événements refusés, annulés et à la journée ne déclenchent pas de sonnerie. Le report de cinq minutes conserve la date de la tâche.
- La reconnaissance Apple s’effectue sur le Mac après téléchargement des ressources de la langue. La file traite une prise à la fois et peut attendre entre les pistes ou avant la synthèse. Une reprise manuelle est disponible. Les fichiers passages.json conservent la sortie horodatée par piste de chaque nouvelle transcription réussie. Une retranscription remplace cette version. Aucune identification biométrique.
- Enregistrer une idée ou créer une tâche depuis le menu d’un passage conserve le contexte. Les annotations de personnes restent manuelles.
- Chaque prise transcrite est déposée dans The Brain, qui l’analyse la nuit. Ce dépôt se coupe dans Réglages › Mémoire et reste possible depuis le menu d’une prise. Après correction d’une prise, la déposer à nouveau.
- Le lieu des prises est désactivé par défaut. S’il est activé, la position est envoyée au service Plans d’Apple pour obtenir un nom de lieu.
- Aucun démarrage d’Ollama. Copier une mission n’envoie rien à Dot : il la trouve avec `ari missions`, ou on la lui colle. OpenAI ne fournit pas de flux de son activité, Ari affiche donc ce que Dot y note.
- La mise à la corbeille d’une prise laisse les extraits déjà conservés ailleurs, les tâches et les exports intacts.

## Agents locaux

Les agents locaux disposant d’un terminal peuvent utiliser ces commandes avec Python 3.9 ou plus récent. Remplacer la date d’exemple par l’échéance voulue.

```sh
~/.local/bin/ari add "Envoyer le compte rendu" --at 2027-01-15T09:00
~/.local/bin/ari list
```

Le premier appel dépose un rappel et ouvre Ari. Le second renvoie du JSON. Les heures sans décalage sont locales au Mac. Aucun serveur MCP n’est nécessaire. `ari --help` liste les commandes : point du jour, tâches, idées, projets, missions et suivi. L’app exécute les ordres déposés dans `Memo/Ordres` et reste seule à écrire ses données. Ni suppression ni enregistrement à distance. Notes et profils ne sont lisibles qu’après activation dans Réglages › Mémoire et accès. `./build.sh install` copie aussi `dot/SKILL.md` dans `~/.codex/skills/ari`, lu par les tâches locales de ChatGPT. Elle ne limite pas les autres droits du compte utilisateur.

## iPhone

Dans Memo.xcodeproj, sélectionner la cible Mobile, choisir son équipe Apple dans Signing & Capabilities et un iPhone comme destination. Installer via Xcode. La compilation générique sans signature ne suffit pas pour installer l’application. L’iPhone enregistre son micro, pas la piste audio interne des appels téléphoniques. Les fichiers restent sur le téléphone tant qu’ils ne sont pas supprimés. Le dossier est exclu des sauvegardes iCloud automatiques.

Pour transférer une prise, garder les deux applications ouvertes sur le même réseau local de confiance. Autoriser le réseau local sur les deux appareils. Sur Mac, choisir **Recevoir de l’iPhone**. Dans l’application iPhone, sélectionner la prise, saisir le code temporaire de 12 caractères et toucher **Envoyer au Mac**. Bonjour assure la découverte. La connexion utilise TLS avec une clé partagée dérivée du code. Le code expire après deux minutes d’attente. Une seule prise par session, 512 Mo maximum. Conserver l’original jusqu’à confirmation de la réception et de la lecture. Ce mécanisme ne donne aucun accès à distance au microphone ni à la bibliothèque.

Autre possibilité sans installer Mobile, partager une note de Dictaphone par AirDrop puis l’importer dans Ari sur Mac.

## Compilation

`./build.sh demo` ouvre une copie séparée avec des données fictives. La variable `ARI_HOME` fait pointer l’app et la commande `ari` vers un autre dossier de données. `Tests/run.sh` lance les tests de l’app, `Tests/modele.sh` montre ce que le modèle Apple tire de conversations inventées, `Tests/captures.sh` refait les images de `docs/captures`.

Depuis ce dossier avec Xcode 27 ou ultérieur et les SDK correspondants, lancer `./build.sh` pour macOS, `./build.sh install` pour compiler et installer dans le compte courant, ou `./build.sh mobile` pour compiler sans signature iOS. Quitter Ari avant une réinstallation. Le script réutilise la signature Apple Development de la version installée pour conserver les autorisations. La variable MEMO_SIGN_IDENTITY permet de sélectionner une identité locale. Sans identité disponible, le script utilise une signature ad hoc et macOS peut redemander les autorisations.
