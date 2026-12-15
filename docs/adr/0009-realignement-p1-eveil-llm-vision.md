# ADR 0009 : Réalignement P1 (mot d'éveil, réponses du LLM, vision)

- **Statut** : Proposé (à valider après la CI complète sur le poste de développement)
- **Date** : 2026-12-15
- **Portée** : `domain`, `application`, `engine_vosk`, `engine_llamacpp`, `engine_tflite`, `ui`, `app`

## Contexte

Après le lot P0, l'audit relevait des défauts de qualité perçue, sans risque de sécurité :

1. Après « Hey ENIAD », le micro était fermé puis rouvert. Les premiers mots d'une question dite d'une traite étaient perdus, et la transcription pouvait commencer par « hey eniad ».
2. Le mot isolé « eniac » déclenchait le mot d'éveil dans une conversation normale.
3. Qwen3.5-0.8B, décodé de façon gloutonne, répétait parfois la même phrase en boucle. Il répondait aussi en markdown, que la synthèse vocale lisait tel quel (« dièse », « astérisque »).
4. La vision recevait des photos de portrait couchées (orientation EXIF ignorée) et écrasées en 224x224. Le modèle renvoyait toujours une classe ImageNet, même absurde, sans signaler une confiance faible.
5. Une commande était classée deux fois : une fois pour choisir entre commande et question, puis de nouveau dans `ExecuteCommand`.

## Décisions

1. **Passage de relais du micro (`engine_vosk`).** Quand le mot d'éveil s'arrête moins de 3 s après une détection, l'adaptateur demande au plugin natif de garder la capture ouverte jusqu'à 2 s. Le mode commande réutilise alors le même `AudioRecord`, son AGC et sa réduction de bruit, et rejoue d'abord l'audio mis en mémoire (40 blocs au plus). Hors de cette fenêtre, le micro est libéré comme avant. La transcription de la commande retire un « hey eniad » placé en tête (deux premiers mots seulement), et le jeton isolé « eniac » ne déclenche plus l'éveil.
2. **Réglages du LLM (`domain`, `application`, `engine_llamacpp`).** `GenerationParams` gagne `repeatPenalty` (1.0 par défaut, donc contrats inchangés), transmis à `FllamaInferenceRequest.penaltyRepeat`. `AskQuestion` et `RunBenchmark` partagent `defaultAssistantSystemPrompt` et `generationParamsFromConfig` : réponses courtes en français, sans mise en forme, « je ne sais pas » assumé, pénalité de répétition 1.1. La température reste à 0.0 dans tous les modes pour garder des séries de mesures reproductibles. La clé du cache intègre la pénalité.
3. **Lecture vocale sans markdown (`application`).** `SpeechTextSanitizer` retire titres, citations, puces, numéros de liste, emphase, code, liens et barres de tableau avant chaque phrase lue. Une phrase vide après nettoyage n'est pas lue. `SentenceSplitter` garde « 1. » avec son élément de liste.
4. **Vision fiable (`engine_tflite`, `app`, `domain`, `ui`).**
   - `VisionImageBridge` applique l'orientation EXIF (rotation et miroir) aux images de la galerie et de l'appareil photo.
   - Le plugin classe le carré central de l'image, nettoie les noms ImageNet (« golden_retriever » devient « golden retriever », « tabby, tabby cat » devient « tabby ») et renvoie les deux suivants du top 3.
   - `ImageLabel` gagne `alternatives` et `isUncertain` (confiance inférieure à 0.4). La carte de résultat affiche « Résultat incertain » et les autres possibilités.
   - Un fichier facultatif `imagenet_labels_fr.txt`, copié à côté du modèle, est préféré à la liste anglaise.
5. **Classification unique (`application`, `ui`).** `ExecuteCommand.executeIntent` exécute une intention déjà classée, avec la même liste blanche. `VoicePipeline` et `AssistantController` l'utilisent.

## Conséquences

- La liste blanche et le routage de confidentialité ne changent pas.
- Les réponses du cache produites avec l'ancien prompt ne sont plus servies, puisque la clé change avec le prompt.
- Les séries de mesures enregistrées avant ce lot ne sont pas directement comparables aux nouvelles : le prompt système et la pénalité de répétition diffèrent.
- La photo prise par l'appareil photo reste la vignette renvoyée par l'intention système (pas de `EXTRA_OUTPUT`). Passer à la photo pleine résolution demande un `FileProvider` : reporté.
- `MeteredLlmPort` déduit encore la règle de routage enregistrée au lieu de lire la décision réelle du routeur. La corriger demande de faire porter la décision par le contrat `LlmPort` : reporté au lot P2.
