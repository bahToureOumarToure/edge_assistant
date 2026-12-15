# Rapport QA : lot P1 de réalignement

- **Date** : 2026-12-15
- **Référence** : `docs/adr/0009-realignement-p1-eveil-llm-vision.md`
- **Environnement de rédaction** : conteneur sans Flutter, sans Android SDK et sans appareil. Aucun fichier Dart ni Kotlin de ce lot n'a pu y être compilé ni exécuté.

## 1. Vérifié dans le conteneur

| Contrôle | Méthode | Résultat |
|---|---|---|
| Expressions régulières de `SpeechTextSanitizer` | Simulation équivalente en Python sur 15 phrases | Conforme aux attentes des tests, après correction du cas « 42. » |
| Correspondance `repeatPenalty` vers le moteur natif | Lecture du code source de `fllama_cpp` 1.5.1 | `penaltyRepeat` est bien transmis à `llama.cpp` |
| Longueur des lignes Dart ajoutées | `awk` sur les fichiers modifiés | Aucune nouvelle ligne de plus de 80 caractères hors fichiers générés |

## 2. À exécuter sur le poste de développement (obligatoire avant fusion)

```powershell
cd c:\dev\edge_assistant\packages\ui
flutter gen-l10n
cd c:\dev\edge_assistant
dart run tools/ci/ci.dart
```

Attendu : `ALL CI CHECKS PASSED.` Deux clés ont été ajoutées à la main dans les fichiers générés (`visionUncertainNote`, `visionAlternativesLabel`).

Puis la construction et l'installation habituelles sur le Tecno Spark 10 :

```powershell
cd c:\dev\edge_assistant\app
flutter build apk --debug --dart-define-from-file=c:\dev\edge_assistant\config\dev.json
adb install -r build\app\outputs\flutter-apk\app-debug.apk
```

## 3. Scénarios à vérifier sur l'appareil

1. **Mot d'éveil d'une traite** : dire « Hey ENIAD, quelle heure est-il à Tokyo ? » sans pause. La question transcrite doit être complète et ne pas commencer par « hey eniad ».
2. **Mot d'éveil puis pause** : dire « Hey ENIAD », attendre le signal, puis poser la question. Le comportement doit être identique à avant.
3. **Faux positif** : dire « l'ENIAC était un ordinateur » avec l'éveil actif. L'assistant ne doit pas se déclencher.
4. **Micro libéré** : couper l'écoute continue dans les réglages. L'indicateur de micro Android doit s'éteindre dans les 2 s.
5. **Réponse vocale** : demander « Quels sont les avantages du edge computing ? ». La réponse doit être courte, sans « dièse » ni « astérisque » lus à voix haute, et sans phrase répétée en boucle.
6. **Vision portrait** : classer une photo de la galerie prise en mode portrait. Le résultat doit être cohérent avec l'objet.
7. **Vision incertaine** : classer une photo d'un objet hors ImageNet (une facture, un visage). La carte doit afficher « Résultat incertain » et deux autres possibilités.
8. **Étiquettes françaises (facultatif)** : copier un fichier `imagenet_labels_fr.txt` de 1000 lignes dans `files/` et relancer l'application. Les étiquettes doivent apparaître en français.

```powershell
adb push imagenet_labels_fr.txt /data/local/tmp/
adb shell "run-as com.edgeassistant.edge_assistant cp /data/local/tmp/imagenet_labels_fr.txt files/"
```

## 4. Risques restants

- Le passage de relais du micro modifie la boucle de capture Kotlin. Une erreur de compilation ou de concurrence n'apparaîtra qu'à la construction de l'APK ou à l'usage sur l'appareil.
- Le prompt système plus directif peut raccourcir des réponses que l'utilisateur voudrait plus détaillées. La limite de 256 jetons reste inchangée.
- Le seuil d'incertitude de 0.4 est une valeur de départ. Il faut le confirmer sur une dizaine de photos réelles.
- Aucun fichier `imagenet_labels_fr.txt` n'est fourni dans ce lot : sans lui, les étiquettes restent en anglais (nettoyées).
