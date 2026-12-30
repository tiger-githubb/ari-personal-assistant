# Rappel sourcé dans un coffre Markdown

## Sources publiques

- **LLM Wiki — Andrej Karpathy, 4 avril 2026.** Le modèle proposé conserve les sources originales et maintient des fiches Markdown interliées. L’index oriente vers les fiches pertinentes, puis l’agent les lit pour répondre avec des citations. La revue périodique repère notamment les contradictions, les affirmations périmées et les renvois manquants. [Gist original](https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f)
- **LongMemEval — Wu et al., ICLR 2025.** Le benchmark couvre l’extraction d’information, le raisonnement entre sessions et dans le temps, la mise à jour des connaissances et l’abstention. Les auteurs améliorent le rappel temporel en indexant les dates des événements et en filtrant selon la période demandée. Pour recouper plusieurs sessions, ils extraient d’abord les éléments utiles de chaque passage avant de les synthétiser. [Article, §3 et §5.4–5.5](https://proceedings.iclr.cc/paper_files/paper/2025/file/d813d324dbf0598bbdc9c8e79740ed01-Paper-Conference.pdf)
- **Contextual Retrieval — Anthropic, 19 septembre 2024.** Un court contexte situe chaque extrait dans son document avant l’indexation lexicale (BM25) et sémantique. Dans les expériences publiées, la combinaison avec reclassement a fait passer le taux d’échec de récupération dans les 20 premiers extraits de 5,7 % à 1,9 %. Ce résultat mesure la récupération sur leur corpus. [Article d’Anthropic](https://www.anthropic.com/research/contextual-retrieval)
- **DRIFT Search — Microsoft Research, 31 octobre 2024.** Une première lecture des synthèses pertinentes produit des sous-questions. Des recherches locales bornées remontent ensuite jusqu’aux passages qui les éclairent. Le principe se transpose en partant d’une fiche de synthèse et en ouvrant les quelques notes ou sources qui apportent un élément utile. [Présentation de DRIFT](https://www.microsoft.com/en-us/research/blog/introducing-drift-search-combining-global-and-local-search-methods-to-improve-quality-and-efficiency/)
- **Retour d’usage — Lucas Alvarez, 10 novembre 2026.** L’auteur de `soou` rapporte plusieurs mois d’usage quotidien. Il décrit un contexte partagé avec un budget, une provenance par note et un statut pour les décisions remplacées. Son évaluation porte sur un petit corpus fictif qu’il a lui-même écrit. [Témoignage sur le gist](https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f?permalink_comment_id=6466464) · [Dépôt soou](https://github.com/LucasAlvarezS/soou)

## Proposition pour le coffre

1. **Sélectionner quelques fiches de départ.** Chercher d’abord les titres, noms et expressions exactes. Utiliser la recherche hybride de QMD quand la question est formulée autrement que les notes. Relire les passages retenus avec leur titre et leur section avant de les citer. [Documentation de QMD](https://github.com/tobi/qmd/blob/main/skills/qmd/SKILL.md#how-search-works)
2. **Suivre les liens qui complètent la réponse.** Limiter l’exploration à un saut depuis les fiches de départ. Ajouter une fiche liée si elle répond à une sous-question, documente une mise à jour ou donne accès à une source. Dédupliquer par identifiant ou chemin canonique, plafonner le nombre de fiches et la taille des extraits, puis signaler si le budget a limité la sélection. [DRIFT](https://microsoft.github.io/graphrag/query/drift_search/) · [Contexte borné dans soou](https://github.com/LucasAlvarezS/soou#privacy)
3. **Conserver la provenance et le temps.** Associer chaque affirmation à un passage précis, avec son identifiant ou chemin, sa section et la date de l’événement si elle est connue. Qualifier de « rapporté » un témoignage attribué et de « confirmé » un point directement étayé par une source probante. Dater les évolutions, signaler les contradictions non résolues et s’abstenir de conclure si l’appui manque. [LongMemEval, §3 et §5.4–5.5](https://proceedings.iclr.cc/paper_files/paper/2025/file/d813d324dbf0598bbdc9c8e79740ed01-Paper-Conference.pdf) · [LLM Wiki](https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f)
4. **Signaler les références inutilisables.** Lors de la lecture ou d’une revue du coffre, relever les notes ou références de source introuvables, les cibles ambiguës et les ancres absentes. Une citation doit pouvoir ouvrir le passage qu’elle désigne. [Liens, titres et ancres de blocs dans Obsidian](https://obsidian.md/help/links) · [LLM Wiki](https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f)

## Application dans The Brain

`brain context` part du routage et de la recherche locale existants. Il
sélectionne des passages, complète à un saut avec les fiches liées, puis
confronte les références et dates à l’archive SQLite. Le contexte garde la
rubrique de la fiche, le statut de l’affirmation et le rôle de la source.
Le filtre temporel porte sur les dates des sources. Une demande de
confirmation sans preuve directe aboutit à un contexte partiel.
