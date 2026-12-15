# Rapport QA : lot P2 de réalignement

- **Date** : 2026-12-15
- **Référence** : `docs/adr/0010-realignement-p2-mesures-et-synchronisation.md`
- **Environnement de rédaction** : conteneur sans Flutter, sans Android SDK et sans appareil.

## 1. Exécuté dans le conteneur

| Contrôle | Commande | Résultat |
|---|---|---|
| Tests du back-office Streamlit | `python -m pytest -q` dans `tools/backoffice` (Python 3.13, environnement virtuel avec `requirements.txt`) | 6/6 réussis |
| Tests du proxy `llm-proxy` | `node --test supabase/functions/llm-proxy/handler.test.ts` (Node 24) | 8/8 réussis |
| Cohérence des colonnes | Lecture croisée de `Measurement.toJson`, de la migration Supabase et de `tools/backoffice/src` | Champs alignés ; écart de publication des séries corrigé (ADR 0010) |

Le code Dart de ce lot n'a été ni analysé ni compilé.

## 2. À exécuter sur le poste de développement (obligatoire avant fusion)

```powershell
cd c:\dev\edge_assistant\packages\ui
flutter gen-l10n
cd c:\dev\edge_assistant
dart run tools/ci/ci.dart
```

Attendu : `ALL CI CHECKS PASSED.`

## 3. Scénarios à vérifier sur l'appareil et dans le back-office

1. **Série puis synchronisation manuelle** : sur Wi-Fi, lancer une série en mode test, puis appuyer aussitôt sur « Synchroniser ». Dans Supabase, la table `benchmark_runs` doit déjà contenir la série avec le statut `completed`, et le back-office doit afficher ses mesures sans attendre la tâche de fond.
2. **Règle de routage** : après la série, les mesures du back-office doivent porter la règle `testMode`, aussi bien pour le local que pour le cloud.
3. **Question normale** : une question courte sur un téléphone frais doit être enregistrée `defaultLocal`. Une question contenant un numéro de téléphone doit être enregistrée `privacy`.

## 4. Risques restants

- La publication manuelle suit les mêmes conditions réseau que l'envoi des mesures : elle est sautée hors Wi-Fi, sauf si les données mobiles sont autorisées.
- Les mesures enregistrées avant ce lot conservent leur règle devinée.
