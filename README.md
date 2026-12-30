<div align="center">
<img src="Companion/Design/Ari-Symbole.png" width="96" alt="">

# Ari

**A personal assistant for your Mac that turns what you say into tasks, ideas and memory.**

[Français](README.fr.md) · [User guide](Companion/README.md) · [Memory engine](brain/README.md) · [Contributing](CONTRIBUTING.md)

![Platform](https://img.shields.io/badge/macOS-26%2B%20·%20Apple%20Silicon-black)
![License](https://img.shields.io/badge/license-PolyForm%20Noncommercial-e8622c)
[![Tests](https://github.com/tiger-githubb/ari-personal-assistant/actions/workflows/tests.yml/badge.svg)](https://github.com/tiger-githubb/ari-personal-assistant/actions/workflows/tests.yml)

</div>

![Ari, the Today screen](docs/captures/aujourdhui.png)

Record a thought or a meeting. Ari transcribes it on your Mac, suggests the tasks, ideas and people it heard, and adds only what you approve. Your recordings and transcripts stay on your computer.

> The interface is in French. Transcription can use other languages. Translations are welcome.

## What it does

- **Voice to action.** Each recording gets a title, a summary and suggestions you can edit in place, then keep or dismiss.
- **Your day on one screen.** Tasks, appointments, and a morning and evening review that settles what is left.
- **Add from anywhere.** ⇧⌥ Space opens a quick entry box. Type or dictate "appeler Camille demain 15h #Studio". Spoken phrasing works too: the day, time, existing project and urgency are read from the sentence.
- **Meetings.** Capture your microphone and the Mac's sound, and prepare with what you already know about the people involved.
- **Right-click everything.** Every row has its actions, and deletions can be undone.
- **Open to your agents.** The `ari` command lets a local AI agent read your day, add tasks and log its work. Notes and people stay closed until you allow access.
- **Long-term memory, optional.** [The Brain](brain/README.md) builds sourced notes from your recordings and your local Claude Code and Codex sessions.

| | |
| --- | --- |
| ![A recording and its summary](docs/captures/prise.png) | ![Tasks](docs/captures/taches.png) |
| ![A person's profile](docs/captures/personne.png) | ![Light mode](docs/captures/aujourdhui-clair.png) |

<sub>All names and data in these images are fictional.</sub>

## Install

You need an Apple Silicon Mac with macOS 26 or later. Suggestions and summaries also need Apple Intelligence.

1. Download [Ari.dmg](https://github.com/tiger-githubb/ari-personal-assistant/releases/latest/download/Ari.dmg) and drag Ari to Applications.
2. Open Ari. macOS blocks it, because this version is not notarized by Apple.
3. Go to System Settings → Privacy & Security and click **Open Anyway**.

The download contains the Mac app only. The `ari` command and the memory engine are installed from the source.

## Build from source

You need Xcode 27.

```sh
git clone https://github.com/tiger-githubb/ari-personal-assistant.git
cd ari-personal-assistant/Companion
./build.sh demo
```

This opens a separate copy filled with sample data. To install the real app:

```sh
./build.sh install
```

Without an Apple developer identity the app is signed locally, so macOS may ask for permissions again after an update. The iPhone recorder is installed from Xcode, as described in the [guide](Companion/README.md#iphone).

## Privacy

Audio, transcription and suggestions are processed on the Mac. A few things can leave it, only if you turn them on or start them yourself:

- naming the place of a recording sends the location to Apple Maps;
- a cloud agent that uses the `ari` command sends what it reads to its provider;
- `brain codex-backfill` sends excerpts to OpenAI through your Codex account.

Tell people before you record them, and get their consent.

## Repository

| Folder | Contents |
| --- | --- |
| [`Companion/`](Companion) | Mac app (SwiftUI), iPhone recorder, widget and `ari` command |
| [`brain/`](brain) | Memory engine in Python, standard library only |
| [`taxonomies/`](taxonomies) | Template to describe your own projects |
| [`tests/`](tests) | Engine and command tests |

## License

[PolyForm Noncommercial 1.0.0](LICENSE). The code is public, but this is not an "open source" license in the OSI sense, because commercial use is not allowed.

- You may use, study, modify and share Ari for noncommercial purposes.
- You must pass on the license and the credit lines in [NOTICE](NOTICE) with every copy or modified version.
- You may not sell it or use it for a commercial purpose without a separate agreement with [Aristide KARBOU](https://github.com/tiger-githubb).
