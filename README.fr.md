<div align="center">
<img src="Companion/Design/Ari-Symbole.png" width="96" alt="">

# Ari

**Un assistant personnel pour Mac qui transforme ce que tu dis en tâches, en idées et en mémoire.**

[English](README.md) · [Guide](Companion/README.md) · [Moteur de mémoire](brain/README.md) · [Contribuer](CONTRIBUTING.md)

</div>

![L’écran Aujourd’hui](docs/captures/aujourdhui.png)

Enregistre une pensée ou une réunion. Ari la transcrit sur ton Mac, propose les tâches, les idées et les personnes entendues, et n’ajoute que ce que tu valides. Tes enregistrements et leurs transcriptions restent sur ton ordinateur.

## Ce qu’il fait

- **De la voix à l’action.** Chaque prise reçoit un titre, une synthèse et des propositions à corriger sur place, à garder ou à ignorer.
- **Ta journée sur un écran.** Tâches, rendez-vous, et un point du matin et du soir pour décider de ce qui reste.
- **Ajouter depuis n’importe où.** ⇧⌥ Espace ouvre l’ajout rapide. Écris ou dicte « appeler Camille demain 15h #Studio ». Les phrases parlées marchent aussi : le jour, l’heure, le projet existant et l’urgence sont repris de la phrase.
- **Réunions.** Capture le micro et le son du Mac, et prépare-toi avec ce que tu sais déjà des participants.
- **Clic droit partout.** Chaque ligne a ses actions, et une suppression s’annule.
- **Ouvert à tes agents.** La commande `ari` permet à un agent IA local de lire ta journée, d’ajouter des tâches et de noter son travail. Notes et profils restent fermés tant que tu ne les ouvres pas.
- **Mémoire longue, facultative.** [The Brain](brain/README.md) construit des fiches sourcées à partir de tes prises et de tes sessions locales Claude Code et Codex.

| | |
| --- | --- |
| ![Une prise et sa synthèse](docs/captures/prise.png) | ![Les tâches](docs/captures/taches.png) |
| ![Un profil](docs/captures/personne.png) | ![Le mode clair](docs/captures/aujourdhui-clair.png) |

<sub>Les noms et les données de ces images sont fictifs.</sub>

## Installer

Il faut un Mac Apple Silicon sous macOS 26 ou plus récent. Les propositions et les synthèses demandent aussi Apple Intelligence.

1. Télécharge [Ari.dmg](https://github.com/tiger-githubb/ari-personal-assistant/releases/latest/download/Ari.dmg) et glisse Ari dans Applications.
2. Ouvre Ari. macOS le bloque, car cette version n’est pas validée par Apple.
3. Va dans Réglages Système → Confidentialité et sécurité et clique **Ouvrir quand même**.

Le téléchargement contient seulement l’app Mac. La commande `ari` et le moteur de mémoire s’installent depuis le code.

## Compiler soi-même

Il faut Xcode 27.

```sh
git clone https://github.com/tiger-githubb/ari-personal-assistant.git
cd ari-personal-assistant/Companion
./build.sh demo
```

Une copie séparée s’ouvre avec des données d’exemple. Pour installer la vraie app :

```sh
./build.sh install
```

Sans identité de développeur Apple, l’app est signée localement : macOS peut redemander les autorisations après une mise à jour. L’enregistreur iPhone s’installe depuis Xcode, voir le [guide](Companion/README.md#iphone).

## Confidentialité

L’audio, la transcription et les propositions sont traités sur le Mac. Certaines données peuvent en sortir, seulement si tu l’actives ou le lances toi-même :

- nommer le lieu d’une prise envoie la position à Plans d’Apple ;
- un agent en ligne qui utilise `ari` envoie ce qu’il lit à son fournisseur ;
- `brain codex-backfill` envoie des extraits à OpenAI par ton compte Codex.

Préviens les personnes que tu enregistres et obtiens leur accord.

## Licence

[PolyForm Noncommercial 1.0.0](LICENSE). Le code est public, mais ce n’est pas une licence « open source » au sens de l’OSI, car l’usage commercial est exclu.

- Tu peux utiliser, étudier, modifier et partager Ari dans un but non commercial.
- Toute copie ou version modifiée doit transmettre la licence et les lignes de crédit de [NOTICE](NOTICE).
- Vendre Ari ou s’en servir dans un but commercial demande un accord séparé avec [Aristide KARBOU](https://github.com/tiger-githubb).
