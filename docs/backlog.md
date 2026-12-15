# Backlog Produit — Edge Assistant (MVP)

- **Référence** : `docs/prompt-implementation-multi-agents.md` (sections 0, 5, 6 et 7)
- **Périmètre strict** : 2 cas d'usage uniquement (Assistant vocal/texte + Classification d'images) et mesures associées. Toute fonctionnalité hors périmètre est refusée dans cette phase.

---

## 1. Assistant vocal

### US-A1 — Poser une question à voix
- **Statut** : Validé (I1–I3, durci I6)
- **Critère (Étant donné / Quand / Alors)** :
  - **Étant donné** que l'application est prête et que le modèle vocal/LLM est chargé,
  - **Quand** j'appuie sur l'orbe, parle puis relâche,
  - **Alors** la transcription s'affiche en direct, la réponse arrive en streaming et est lue à voix haute phrase par phrase, avec un badge de provenance (`Local` / `Cloud` / `Repli local`) et le temps avant le 1er mot.
- **Tests associés** : `packages/application/test/voice_pipeline_test.dart`, `app/test/i3_acceptance_test.dart`, `app/test/i6_e2e_protocol_dry_run_test.dart`, `app/integration_test/i6_hardening_device_test.dart`.

### US-A2 — Exécuter une commande téléphone
- **Statut** : Validé (I1–I3, durci I6)
- **Critère (Étant donné / Quand / Alors)** :
  - **Étant donné** une phrase correspondant à une commande de la liste blanche (`Ouvre WhatsApp`, `mets une alarme à 7 h`, `ouvre le Wi-Fi`),
  - **Quand** l'utilisateur la dicte ou la saisit,
  - **Alors** la commande est exécutée directement via Intent Android **sans appeler le LLM**, en **moins de 200 ms après la transcription** (hors lancement de l'application cible). Une commande non reconnue affiche un message clair.
- **Tests associés** : `packages/application/test/execute_command_test.dart`, `packages/adapters/test/intent_classifier_adapter_test.dart`, `packages/adapters/test/android_phone_action_adapter_test.dart`, `app/test/i3_acceptance_test.dart`, `app/test/i6_e2e_protocol_dry_run_test.dart`.

### US-A3 — Confidentialité
- **Statut** : Validé (I1–I5)
- **Critère (Étant donné / Quand / Alors)** :
  - **Étant donné** une requête contenant une donnée personnelle (numéro, e-mail, nom, mot-clé sensible) ou un doute détecté par `PrivacyPolicy`,
  - **Quand** la requête est routée (quel que soit le mode, y compris en mode test),
  - **Alors** la requête **ne quitte jamais le téléphone** (`bytesSentToCloud == 0`) et une mention « Gardé en local » s'affiche.
- **Tests associés** : `packages/domain/test/privacy_policy_test.dart`, `packages/application/test/request_router_test.dart`, `packages/application/test/ask_question_test.dart`, `app/test/i3_acceptance_test.dart`, `app/test/i6_e2e_protocol_dry_run_test.dart`.

### US-A4 — Hors ligne
- **Statut** : Validé (I1–I3, durci I6)
- **Critère (Étant donné / Quand / Alors)** :
  - **Étant donné** que le téléphone est hors ligne (mode avion),
  - **Quand** l'utilisateur pose une question,
  - **Alors** l'assistant répond en local sans message d'erreur alarmant et indique le mode hors ligne.
- **Tests associés** : `packages/application/test/request_router_test.dart`, `packages/ui/test/screens_test.dart`, `app/test/i3_acceptance_test.dart`, `app/test/i6_e2e_protocol_dry_run_test.dart`.

### US-A5 — « Pourquoi local ? »
- **Statut** : Validé (I2, I5)
- **Critère (Étant donné / Quand / Alors)** :
  - **Étant donné** une réponse terminée dans le fil de conversation,
  - **Quand** j'ouvre « Pourquoi local ? »,
  - **Alors** une feuille du bas (`WhyLocalSheet`) affiche la trace du routeur (règle décisive et règles évaluées), les octets envoyés au cloud et les mesures complètes (1er mot, débit, latence totale, durée serveur si cloud).
- **Tests associés** : `packages/ui/test/screens_test.dart`, `packages/ui/test/accessibility_test.dart`, `app/test/i5_acceptance_test.dart`, `app/test/i6_e2e_protocol_dry_run_test.dart`.

### US-A6 — Annuler
- **Statut** : Validé (I1–I3, durci I6)
- **Critère (Étant donné / Quand / Alors)** :
  - **Étant donné** une génération ou lecture vocale en cours,
  - **Quand** l'utilisateur appuie sur « Annuler »,
  - **Alors** la génération (`fllamaCancelInference`) et la synthèse vocale s'arrêtent en moins de 500 ms.
- **Tests associés** : `packages/application/test/ask_question_test.dart`, `packages/engine_llamacpp/test/llama_cpp_llm_adapter_test.dart`, `app/test/i3_acceptance_test.dart`, `app/test/i6_e2e_protocol_dry_run_test.dart`, `app/integration_test/i6_hardening_device_test.dart`.

### US-A7 — Mode test
- **Statut** : Validé (I4–I5)
- **Critère (Étant donné / Quand / Alors)** :
  - **Étant donné** le mode test activé dans Réglages,
  - **Quand** l'utilisateur lance une série test,
  - **Alors** la sphère `EaVoiceOrb` reste statique, chaque question sans donnée personnelle est envoyée en local et dans le cloud, et chaque résultat est enregistré dans un `BenchmarkRun`.
- **Tests associés** : `packages/application/test/run_benchmark_test.dart`, `packages/ui/test/ea_components_test.dart`, `app/test/i4_acceptance_test.dart`.

---

## 2. Vision (moteur `engine_tflite` réalisé par l'utilisateur)

### US-V1 — Classifier une photo
- **Statut** : Moteur réel `engine_tflite` branché (EfficientNet-Lite0 int8, XNNPACK) ; orientation EXIF, recadrage centré, top 3 et seuil d'incertitude ajoutés au lot P1 (ADR 0009). **Budget matériel `< 200 ms` à mesurer sur le Tecno Spark 10.**
- **Critère (Étant donné / Quand / Alors)** :
  - **Étant donné** une photo prise ou choisie dans l'onglet Vision,
  - **Quand** la classification s'exécute via `ClassifyImage` (`VisionPort`),
  - **Alors** le libellé, le score de confiance, la provenance et la latence s'affichent (cible `< 200 ms` en local sur Tecno Spark 10). Sous 40 % de confiance, le résultat est présenté comme incertain avec deux autres possibilités.
- **Tests associés** : `packages/domain/lib/src/testing/vision_port_contract.dart`, `packages/application/test/classify_image_test.dart`, `packages/engine_tflite/test/tflite_vision_adapter_test.dart`, `packages/ui/test/screens_test.dart`, `app/test/stabilization_bridges_test.dart`, `app/test/i6_e2e_protocol_dry_run_test.dart`.

### US-V2 — Vision hors ligne
- **Statut** : Validé sur faux port et adaptateur TFLite réel ; aucun port de vision cloud n'est branché en production, donc l'interrupteur cloud est masqué (ADR 0008). Mode avion à vérifier sur l'appareil.
- **Critère (Étant donné / Quand / Alors)** :
  - **Étant donné** le téléphone en mode avion,
  - **Quand** l'utilisateur classe une image,
  - **Alors** la classification s'exécute sur le téléphone sans appel réseau.
- **Tests associés** : `packages/application/test/classify_image_test.dart`, `packages/ui/test/screens_test.dart`, `app/test/i6_e2e_protocol_dry_run_test.dart`.

---

## 3. Histoires transverses

### US-T1 — Mesures & export CSV
- **Statut** : Validé (I4, durci I6)
- **Critère (Étant donné / Quand / Alors)** :
  - **Étant donné** une inférence terminée,
  - **Quand** la mesure est enregistrée via `Metered*Port` vers `DriftMetricsAdapter`,
  - **Alors** tous les champs requis (UUIDv7, cas d'usage, provenance, modèle, quantification, threads, 1er token, total, tokens générés, t/s, temps serveur, réseau, thermique, règle de routage, série) sont persistés en SQLite WAL sans inclure l'I/O dans le chronomètre, et l'export CSV est disponible en secours (presse-papiers + fichier local).
- **Tests associés** : `packages/adapters/test/drift_storage_adapter_test.dart`, `app/test/metered_and_cached_decorators_test.dart`, `app/test/stabilization_bridges_test.dart`, `packages/ui/test/stabilization_features_test.dart`.

### US-T2 — Démarrage & préchargement non bloquant
- **Statut** : Validé (I3, durci I6)
- **Critère (Étant donné / Quand / Alors)** :
  - **Étant donné** le lancement de l'application,
  - **Quand** le profil matériel est détecté (`HardwareProfileSelector`),
  - **Alors** le modèle LLM se précharge en arrière-plan (avec état visible « Modèle en chargement… » ou erreur actionnable « Réessayer »), et l'interface reste utilisable immédiatement.
- **Tests associés** : `packages/adapters/test/local_config_adapter_test.dart`, `app/test/i3_acceptance_test.dart`, `packages/ui/test/stabilization_features_test.dart`.

### US-T3 — Synchronisation hors ligne d'abord (Outbox + WorkManager)
- **Statut** : Validé (I4) ; depuis le lot P2 (ADR 0010), la synchronisation manuelle publie aussi les séries terminées, sans quoi le back-office masquait leurs mesures jusqu'au passage de la tâche de fond.
- **Critère (Étant donné / Quand / Alors)** :
  - **Étant donné** des mesures accumulées hors ligne dans l'outbox SQLite,
  - **Quand** le Wi-Fi revient hors série de mesures (`benchmark_running == false`),
  - **Alors** les lots sont envoyés vers Supabase de façon idempotente (upsert sur UUIDv7), supprimés de l'outbox uniquement après confirmation serveur, avec reprise sans perte ni doublon en cas de coupure mi-envoi.
- **Tests associés** : `packages/application/test/sync_measurements_test.dart`, `packages/adapters/test/supabase_measurement_store_adapter_test.dart`, `app/test/background_sync_scheduler_test.dart`, `app/test/i4_acceptance_test.dart`, `app/test/i6_e2e_protocol_dry_run_test.dart`.

### US-T4 — Back-office Streamlit (lecture seule)
- **Statut** : Validé (I4)
- **Critère (Étant donné / Quand / Alors)** :
  - **Étant donné** le tableau de bord Streamlit connecté à Supabase en lecture seule (`service_role_key` hors du code),
  - **Quand** les données sont affichées (rafraîchissement toutes les 30 s),
  - **Alors** seules les séries au statut `completed` sont affichées, triées par horodatage extrait de l'UUIDv7 (jamais par `received_at`), avec latences p50/p95, précision, disponibilité, octets envoyés au cloud et courbe latence/longueur.
- **Tests associés** : `tools/backoffice/tests/test_backoffice.py` (incluant contrôle AST lecture seule).
