# Contributing to Aris · Contribuer à Aris

Issues and pull requests are welcome, in French or English. For a large change, open an issue first.

## Before a pull request

```sh
python3 -m unittest discover -s tests
Companion/Tests/run.sh
```

Try the app with `Companion/build.sh demo`: it uses sample data and leaves yours alone. After a visible change, `Companion/Tests/captures.sh` renders the README images again.

- Never commit real recordings, transcripts, names or a `config.json`.
- Interface text is in French and speaks to the user as « tu ».
- The app is the only writer of its data. The `aris` command drops orders for it.
- Destructive actions can be undone, or ask first.

## Rights on your contribution

Aris is distributed under [PolyForm Noncommercial 1.0.0](LICENSE). By submitting a contribution, you confirm that you have the right to submit it. You keep your copyright, and you grant Aristide KARBOU a perpetual, worldwide, non-exclusive, royalty-free and irrevocable license to use, modify, distribute and relicense it as part of Aris, including commercially.

En proposant une contribution, tu confirmes en avoir le droit. Tu gardes tes droits d’auteur et tu accordes à Aristide KARBOU une licence perpétuelle, mondiale, non exclusive, gratuite et irrévocable pour l’utiliser, la modifier, la distribuer et la placer sous une autre licence au sein d’Aris, y compris commercialement.
