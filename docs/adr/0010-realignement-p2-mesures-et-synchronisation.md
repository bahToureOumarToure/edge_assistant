# ADR 0010 : Réalignement P2 (mesures fidèles et synchronisation des séries)

- **Statut** : Proposé (à valider après la CI complète sur le poste de développement)
- **Date** : 2026-12-15
- **Portée** : `domain`, `application`, `ui`, `app`, `docs`

## Contexte

L'audit de la chaîne mesures, synchronisation et back-office a relevé deux écarts qui faussent ce que voit l'analyste dans Streamlit :

1. La vue `completed_measurements_v` n'affiche une mesure de série de test qu'une fois la ligne `benchmark_runs` correspondante présente avec le statut `completed`. Or seule la tâche WorkManager publiait ces lignes. Après une série suivie de « Synchroniser », les mesures partaient tout de suite mais restaient invisibles jusqu'au passage de la tâche de fond. Si la tâche ponctuelle d'après-série échouait, il fallait attendre la tâche périodique, qui exige un téléphone inactif : plusieurs heures en pratique.
2. `MeteredLlmPort` devinait la règle de routage à partir de l'état de l'appareil. En mode test, la réponse locale était enregistrée « defaultLocal » et la réponse cloud « complexity », au lieu de « testMode ».

## Décisions

1. **Publication partagée des séries (`app`, `ui`).** `publishTerminalBenchmarkRuns` publie les séries terminées non encore envoyées. Elle sert à la tâche WorkManager et à la synchronisation manuelle, via le fournisseur optionnel `benchmarkRunPublisherProvider`. Elle ne publie jamais pendant une série : la clé publique peut insérer une ligne mais pas la modifier, donc une série publiée « running » resterait masquée pour toujours. Un échec lors de la synchronisation manuelle est repris par la tâche de fond.
2. **Règle de routage transmise (`domain`, `application`, `app`).** `Prompt` gagne un champ facultatif `routingRule`. `AskQuestion` y place la règle décisive du routeur, et `MeteredLlmPort` l'enregistre telle quelle. L'ancienne déduction ne sert plus qu'aux appelants qui ne fournissent pas de règle. Un repli local après échec du cloud reste enregistré « availability ».
3. **Ordre des décorateurs.** L'ordre réel diffère de la section 3.5 de la spécification. Il est conservé et justifié dans l'ADR 0008 : il est nécessaire pour qu'un disjoncteur ouvert bascule sur le local.
4. **Backlog.** Les statuts US-V1, US-V2 et US-T3 reflètent désormais le code réel.

## Conséquences

- Les séries déjà enregistrées avant ce lot avec une règle devinée gardent leur ancienne étiquette. Seules les nouvelles mesures portent la règle exacte.
- `Prompt` change d'égalité : deux prompts identiques mais routés par des règles différentes ne sont plus égaux. La clé du cache LLM n'en dépend pas, donc le cache n'est pas affecté.
