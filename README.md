# Edge AI : assistant IA embarqué, 100 % hors ligne

**Edge Computing & IA.** Un assistant vocal Android qui comprend le français, exécute des actions sur le téléphone, répond avec un LLM local et reconnaît des images, sans réseau et sans qu'aucune donnée personnelle ne quitte l'appareil.

Projet académique (PFM), cycle ingénieur Génie Informatique (GINF 3), ENIAD Berkane, module *Interconnexion et Sécurité des Réseaux*, 2026-2027. Réalisé par **Oumar Bah Touré** et **Hortice Adognibo**.

![AI & Edge Computing](docs/media/title.webp)

## En bref

- **Trois modèles d'IA tournent sur un smartphone d'entrée de gamme** : reconnaissance vocale (Vosk), LLM Qwen3.5-0.8B (llama.cpp) et classification d'images EfficientNet-Lite0, tous hors ligne.
- **Les modèles sont quantifiés pour tenir dans le téléphone** : LLM en 4 bits (Q4_K_M, 522 Mo, environ 3 fois plus léger qu'en F16), vision en int8 (poids 4 fois plus compacts qu'en float32).
- **Mesuré sur un appareil réel** (Tecno Spark 10) : commande vocale exécutée en 53 ms, 4,3 à 4,7 jetons/s, 1,3 Go de RAM en pointe, classification d'une photo en 100 ms environ.
- **Architecture hexagonale** contrôlée en CI, 13 ports, suites de contrats pour chaque port, 10 décisions d'architecture (ADR) documentées.
- **Privacy by design** : le cloud n'est qu'un repli, jamais utilisé pour une commande ni pour un texte contenant une donnée personnelle.

## Démonstration

<p>
  <img src="docs/media/app-screens.webp" alt="Assistant vocal hors ligne et classification d'images sur l'appareil" width="100%">
</p>

<p>
  <img src="docs/media/vision-snow-leopard.webp" alt="Classification hors ligne : snow leopard, confiance 82 %, 99 ms" width="270">
  &nbsp;
  <img src="docs/media/vision-incertain.webp" alt="Résultat incertain signalé à l'utilisateur, avec les autres possibilités" width="270">
</p>

Vision en mode hors ligne : *snow leopard* reconnu à 82 % en 99 ms. Quand la confiance est faible, l'application le signale au lieu d'affirmer un mauvais résultat, et propose les autres possibilités (top 3).

## Fonctionnalités

| Domaine | Ce que fait l'application |
|---|---|
| Assistant vocal | Mot d'éveil « Hey ENIAD », transcription hors ligne, réponse lue phrase par phrase, annulation à tout moment |
| Commandes Android | Ouvrir une application, régler une alarme, ouvrir le panneau Wi-Fi : exécutées localement, sans appeler le LLM |
| Questions | LLM local Qwen3.5-0.8B en streaming, repli cloud seulement si nécessaire et autorisé |
| Vision | Classification ImageNet (1 000 classes) depuis la caméra ou la galerie, top 3 et seuil d'incertitude |
| Routage | Local d'abord, cloud en repli, avec circuit breaker et repli automatique |
| Confidentialité | Détection des données personnelles : le texte concerné reste sur le téléphone |
| Mesures | Chaque inférence est mesurée, stockée hors ligne, synchronisée vers Supabase et analysée dans un back-office |

![Fonctionnalités](docs/media/features.webp)

## Traitement du langage (NLP)

Le pipeline vocal enchaîne plusieurs étapes de traitement du langage, toutes exécutées sur le téléphone :

1. **Détection du mot d'éveil** : reconnaissance par mots-clés avec Vosk (`VoskWakeWordAdapter`) et un comparateur tolérant (`WakeWordMatcher`). Un délai de garde évite les doubles déclenchements et les faux positifs observés sont filtrés.
2. **Reconnaissance vocale (STT)** : modèle Vosk français hors ligne. Le micro passe directement du mot d'éveil à la commande, avec rejeu de l'audio en mémoire tampon, pour ne perdre aucun mot.
3. **Normalisation du texte** : minuscules, suppression des accents, apostrophes uniformisées.
4. **Classification d'intention** (`RuleBasedIntentClassifier`) : séparation déterministe entre *commande* et *question*. Un filtre interrogatif passe en premier (« comment fonctionne », « pourquoi », « qu'est-ce que »…), si bien que « Comment fonctionne le Wi-Fi ? » n'ouvre jamais les réglages.
5. **Extraction d'entités** : l'application visée est résolue sur une liste blanche avec des alias, une correspondance par mot entier et une **distance de Levenshtein bornée**, pour tolérer les erreurs de transcription.
6. **Génération et synthèse** : sortie du LLM en streaming, **découpage en phrases** et synthèse vocale phrase par phrase pour réduire la latence perçue.

## Optimisation des modèles pour l'edge

Faire tourner un LLM sur un téléphone de 8 Go impose de réduire la taille des modèles, la mémoire et le calcul.

| Technique | Mise en œuvre |
|---|---|
| **Quantification du LLM** | Qwen3.5-0.8B quantifié en **Q4_K_M** (4 bits par blocs, format GGUF) : 522 Mo sur l'appareil. La version **F16**, servie côté cloud, sert de référence de qualité |
| **Quantification de la vision** | EfficientNet-Lite0 **int8** sur le téléphone, **float32** comme référence cloud. Le script [`tools/vision/prepareEfficientnet.py`](tools/vision/prepareEfficientnet.py) vérifie les deux modèles (types de tenseurs, paramètres de quantification, latence, prédiction top 1) sur des images réelles |
| **Architecture compacte** | EfficientNet-Lite, variante conçue pour le mobile : sans squeeze-and-excitation, activations ReLU6 adaptées à l'int8 |
| **Runtimes natifs** | llama.cpp pour arm64, TensorFlow Lite avec le délégué **XNNPACK**, Vosk (Kaldi) |
| **Ordonnancement** | Préchargement du LLM non bloquant, contexte limité à 2 048 jetons, inférences lourdes sérialisées dans une file FIFO : le LLM et la vision ne se disputent jamais les cœurs ni la RAM |
| **Adaptation au matériel** | Un profil matériel choisit le nombre de threads (2 à 4) et les budgets mémoire selon la RAM libre. L'état thermique est surveillé : la chauffe pèse plus que le nombre de threads (jusqu'à -30 % de débit en fin de série) |
| **Prétraitement vision** | Orientation EXIF, recadrage centré, redimensionnement en 224 x 224 |

## Architecture

Monorepo Dart/Flutter en **architecture hexagonale** (ports et adaptateurs). Le domaine est en Dart pur, toutes les dépendances du code pointent vers le centre, et la CI le vérifie.

![Architecture hexagonale : ports primaires, ports secondaires, adaptateurs locaux et cloud](docs/media/architecture-hexagonale.webp)

| Package | Rôle |
|---|---|
| `packages/domain` | Entités immuables, erreurs typées (`sealed Failure`), 13 ports, règles métier pures (`PrivacyPolicy`, priorités du routeur) |
| `packages/application` | Cas d'usage `ExecuteCommand`, `AskQuestion`, `ClassifyImage`, `RunBenchmark`, `SyncMeasurements`, routeur en chaîne de responsabilité, pipeline vocal |
| `packages/adapters` | Intents Android, stockage Drift (cache, métriques, outbox), synthèse vocale, client cloud |
| `packages/engine_llamacpp` | Moteur LLM local (llama.cpp) |
| `packages/engine_vosk` | Mot d'éveil et reconnaissance vocale |
| `packages/engine_tflite` | Classification d'images (TensorFlow Lite) |
| `packages/ui` | Design system, écrans Assistant et Vision, traductions |
| `app` | Composition : décorateurs `Metered → Cached → CircuitBreaker → Fallback` autour de chaque adaptateur |
| `supabase/` | Migrations (RLS en insertion seule côté téléphone) et Edge Function `llm-proxy` |
| `tools/` | CI, back-office Streamlit, préparation du modèle de vision |

Décisions : [`docs/adr/`](docs/adr) (10 ADR). Logique métier et sécurité : [`docs/logique-metier-securite-et-use-cases.md`](docs/logique-metier-securite-et-use-cases.md).

## Sécurité et confidentialité

- **Aucune commande n'est envoyée au cloud ni au LLM** : les Intents Android sont résolus localement, sur liste blanche.
- **`PrivacyPolicy`** détecte e-mails, numéros de téléphone, IBAN, cartes bancaires, numéros de sécurité sociale et noms de personnes : un texte concerné est toujours traité sur l'appareil.
- **Cloud en repli seulement**, derrière une Edge Function Supabase. Le circuit breaker coupe les appels après des échecs répétés.
- **Supabase en RLS insertion seule** : le téléphone envoie ses mesures, sans pouvoir lire celles des autres.
- **Aucun secret dans le dépôt** : la configuration locale `config/dev.json` est ignorée par Git.

## Mesures sur appareil réel

Tecno Spark 10 (Android 13, 8 Go de RAM). Rapports complets dans [`docs/qa/`](docs/qa).

| Critère | Objectif | Mesuré |
|---|---|---|
| Commande vocale (« Ouvre WhatsApp ») | < 200 ms | **53 ms** |
| Annulation pendant la génération | < 500 ms | **9 ms** |
| Débit du LLM local à chaud | environ 5 jetons/s | **4,3 à 4,7 jetons/s** |
| Chargement à froid du LLM | non bloquant | **6,9 s** |
| Mémoire en pointe, LLM chargé | < 3 Go | **1,3 Go** |
| Fluidité pendant la génération | aucun gel > 100 ms | **79,6 ms** au maximum |
| Classification d'une image | interactive | **99 à 101 ms** |
| Accessibilité | WCAG 2.1 AA | 18/18 contrastes conformes, cibles ≥ 48 dp |

Chaque inférence enregistre son identifiant (UUIDv7), le cas d'usage, la provenance (local, cloud ou repli), le modèle, la quantification, les threads, le temps avant le premier jeton, le débit, le réseau, l'état thermique et la règle de routage appliquée.

## Démarrer

Prérequis : Flutter (Dart ≥ 3.14), Android SDK, un appareil arm64.

```bash
# 1. Configuration locale (jamais versionnée)
cp config/dev.example.json config/dev.json   # SUPABASE_URL, SUPABASE_ANON_KEY

# 2. Dépendances du workspace
flutter pub get

# 3. Lancer sur l'appareil
cd app && flutter run --dart-define-from-file=../config/dev.json
```

Les modèles ne sont pas versionnés. Copier le GGUF sur l'appareil (détails dans [`docs/qa/i6-final-hardening-and-tecno-report.md`](docs/qa/i6-final-hardening-and-tecno-report.md)) :

```bash
adb push qwen-q4_k_m.gguf /data/local/tmp/model.gguf
adb shell "run-as com.edgeassistant.edge_assistant cp /data/local/tmp/model.gguf files/model.gguf"
```

## Qualité

```bash
dart run tools/ci/ci.dart                    # analyse, tests, seuils de couverture, dépendances
dart run tools/ci/check_dependencies.dart    # règles de l'architecture hexagonale
```

Chaque port dispose d'une suite de contrats exécutée à la fois sur son faux adaptateur et sur l'adaptateur réel : les tests de l'application ne dépendent d'aucun moteur natif.

## Stack

**Mobile** : Flutter, Dart, Riverpod, Kotlin (Intents Android)<br>
**IA embarquée** : llama.cpp, Qwen3.5-0.8B (GGUF Q4_K_M), Vosk, TensorFlow Lite, EfficientNet-Lite0 int8, XNNPACK<br>
**Données** : Drift (SQLite WAL), outbox, Supabase (Postgres, RLS, Edge Functions)<br>
**Outillage** : Python (TensorFlow, préparation des modèles), Streamlit, CI Dart

## Auteurs

**Oumar Bah Touré**, Software & AI Engineer : [Portfolio](https://bahoumartoure.vercel.app) · [LinkedIn](https://www.linkedin.com/in/bahoumartoure) · [GitHub](https://github.com/omarbahtoure)<br>
**Hortice Adognibo**
