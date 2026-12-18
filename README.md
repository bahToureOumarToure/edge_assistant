# Edge Assistant — assistant IA embarqué, 100 % hors ligne

> **Edge Computing & IA** · Projet académique (PFM, ENIAD Berkane, GINF 3 — module *Interconnexion et Sécurité des Réseaux*) · réalisé par **Oumar Bah Touré** & **Hortice Adognibo**

Assistant vocal Android qui comprend des commandes, exécute des actions sur le téléphone, répond avec un **LLM local** et classe des images — **sans réseau**. Le cloud n'est sollicité qu'en dernier recours, et jamais pour une donnée personnelle.

![Captures de l'application : assistant hors ligne et classification d'images sur l'appareil](docs/media/app-screens.webp)

## Fonctionnalités

| | |
|---|---|
| 🎙️ **Assistant vocal** | Reconnaissance vocale hors ligne (Vosk, français), synthèse vocale Android, annulation en cours de réponse |
| ⚡ **Actions Android** | « Ouvre WhatsApp » → exécutée localement en **53 ms**, sans appel au LLM |
| 🧠 **LLM local** | Qwen3.5-0.8B (Q4_K_M, 522 Mo) via llama.cpp, réponses en streaming |
| 🖼️ **Vision hors ligne** | Classification d'images EfficientNet-Lite0 int8 (TFLite), ~100 ms par photo |
| ☁️ **Routage intelligent** | Local d'abord ; proxy cloud (Supabase Edge Function) seulement si nécessaire, avec circuit breaker et repli |
| 🔒 **Protection des données** | `PrivacyPolicy` : 6 familles de signaux sensibles bloquent tout envoi au cloud (*Privacy-by-Design*) |
| 📊 **Mesures** | Télémétrie *offline-first* (SQLite WAL + outbox) synchronisée vers Supabase, back-office Streamlit |

![Fonctionnalités](docs/media/features.webp)

## Architecture

Monorepo Dart/Flutter en **architecture hexagonale** (Ports & Adaptateurs), contrôlée en CI : aucun Flutter dans le domaine, aucun import croisé entre adaptateurs, aucun cycle de dépendances.

```mermaid
flowchart LR
    UI["ui<br/>(écrans, Riverpod, design system)"] --> APP["app<br/>(composition)"]
    APP --> USE["application<br/>VoicePipeline · RequestRouter<br/>5 cas d'usage"]
    USE --> DOM["domain (Dart pur)<br/>entités · 13 ports<br/>PrivacyPolicy · RoutingPriority"]
    ADP["adapters<br/>Intents Android · Drift · TTS · cloud"] -.implémente.-> DOM
    LLM["engine_llamacpp<br/>Qwen3.5-0.8B"] -.implémente.-> DOM
    STT["engine_vosk<br/>STT FR"] -.implémente.-> DOM
    VIS["engine_tflite<br/>EfficientNet-Lite"] -.implémente.-> DOM
```

| Package | Rôle |
|---|---|
| `packages/domain` | Entités immuables, erreurs typées (`sealed Failure`), 13 ports, règles métier pures |
| `packages/application` | Cas d'usage `ExecuteCommand`, `AskQuestion`, `ClassifyImage`, `RunBenchmark`, `SyncMeasurements` ; routeur en chaîne de responsabilité ; orchestrateur vocal |
| `packages/adapters` | Intents Android, stockage Drift (cache, métriques, outbox), TTS, client cloud |
| `packages/engine_*` | Moteurs d'inférence : llama.cpp, Vosk, TFLite |
| `packages/ui` | Design system, écrans Assistant et Vision, l10n |
| `app` | Racine de composition : décorateurs `Metered → Cached → CircuitBreaker → Fallback` |
| `supabase/` | Migrations (RLS insert-only côté téléphone) et Edge Function `llm-proxy` |
| `tools/` | CI, back-office Streamlit, préparation du modèle de vision |

Les décisions sont documentées dans [`docs/adr/`](docs/adr) (10 ADR) et la logique métier dans [`docs/logique-metier-securite-et-use-cases.md`](docs/logique-metier-securite-et-use-cases.md).

## Mesures sur appareil réel

Validé sur **Tecno Spark 10** (Android 13, 8 Go RAM) — détails dans [`docs/qa/`](docs/qa).

| Critère | Objectif | Mesuré |
|---|---|---|
| Commande locale (« Ouvre WhatsApp ») | < 200 ms | **53 ms** |
| Annulation pendant la génération | < 500 ms | **9 ms** |
| Débit LLM local à chaud | ~5 jetons/s | **4,3 – 4,7 jetons/s** |
| Chargement à froid du LLM | non bloquant | **6,9 s** |
| Mémoire en pointe (LLM chargé) | < 3 Go | **1,3 Go** |
| Fluidité pendant la génération | aucun gel > 100 ms | max **79,6 ms** |
| Accessibilité | WCAG 2.1 AA | 18/18 contrastes, cibles ≥ 48 dp |

## Démarrer

Prérequis : Flutter (Dart ≥ 3.14), Android SDK, un appareil arm64.

```bash
# 1. Configuration locale (jamais committée)
cp config/dev.example.json config/dev.json   # SUPABASE_URL, SUPABASE_ANON_KEY

# 2. Dépendances du workspace
flutter pub get

# 3. Lancer sur l'appareil
cd app && flutter run --dart-define-from-file=../config/dev.json
```

Les modèles ne sont pas versionnés : pousser le GGUF sur l'appareil (voir [`docs/qa/i6-final-hardening-and-tecno-report.md`](docs/qa/i6-final-hardening-and-tecno-report.md)) :

```bash
adb push qwen-q4_k_m.gguf /data/local/tmp/model.gguf
adb shell "run-as com.edgeassistant.edge_assistant cp /data/local/tmp/model.gguf files/model.gguf"
```

## Qualité

```bash
dart run tools/ci/ci.dart                    # analyse, tests, seuils de couverture, dépendances
dart run tools/ci/check_dependencies.dart    # règles de l'architecture hexagonale
```

## Stack

Flutter · Dart · Riverpod · llama.cpp · Qwen3.5-0.8B · Vosk · TensorFlow Lite · EfficientNet-Lite · Drift (SQLite) · Kotlin (Android Intents) · Supabase (Postgres, Edge Functions) · Streamlit

---

**Oumar Bah Touré** — Software & AI Engineer · [Portfolio](https://www.bahoumartoure.com) · [LinkedIn](https://www.linkedin.com/in/bahoumartoure)
