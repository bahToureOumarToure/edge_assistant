# Rapport QA : lot P0 de réalignement

- **Date** : 2026-12-15
- **Référence** : `docs/adr/0008-realignement-p0-voix-commandes-cloud.md`
- **Environnement de rédaction** : conteneur sans Flutter, sans Android SDK et sans appareil. Seuls les tests Node du proxy ont pu y être exécutés.

## 1. Exécuté dans le conteneur

| Contrôle | Commande | Résultat |
|---|---|---|
| Tests du proxy `llm-proxy` | `node --test supabase/functions/llm-proxy/handler.test.ts` (Node 24) | 8/8 réussis, dont le nouveau test de sonde |

## 2. À exécuter sur le poste de développement (obligatoire avant fusion)

```powershell
cd c:\dev\edge_assistant\packages\ui
flutter gen-l10n
cd c:\dev\edge_assistant
dart run tools/ci/ci.dart
```

Attendu : `ALL CI CHECKS PASSED.` Les fichiers de `packages/ui/lib/src/l10n/generated/` ont été complétés à la main. `flutter gen-l10n` doit les régénérer sans différence notable.

Puis, pour la validation sur le Tecno Spark 10 :

```powershell
cd c:\dev\edge_assistant\app
flutter build apk --debug --dart-define-from-file=c:\dev\edge_assistant\config\dev.json
adb install -r build\app\outputs\flutter-apk\app-debug.apk
```

Le redéploiement de `llm-proxy` est facultatif. Il active la sonde de configuration au démarrage :

```powershell
npx supabase functions deploy llm-proxy
```

## 3. Scénarios à vérifier sur l'appareil

1. **Voix** : poser une question longue à l'oral. Le texte continue de s'afficher pendant la lecture, et la mesure « Total » ne doit plus inclure la durée de lecture.
2. **Annulation** : appuyer sur « Annuler » pendant la lecture. La voix s'arrête en moins de 500 ms et les phrases restantes ne sont pas lues.
3. **Commandes** : « Montre-moi comment faire une pâte à crêpes » donne une réponse du LLM. « Affiche YouTube » ouvre YouTube. « Ouvre Instagram » affiche le refus « hors liste blanche ».
4. **Cloud non configuré** : avec le mode test activé et un téléphone chaud simulé, la trace « Pourquoi local ? » affiche la règle 3 et « Cloud non configuré sur le serveur ». Aucune requête ne doit partir vers `llm-proxy` après la première détection.
5. **Vision** : l'interrupteur « Préférer le cloud » n'apparaît plus et une note explique que la classification reste sur le téléphone.
6. **Textes** : les messages de synchronisation, d'export CSV, de fin de série et d'erreur sont en français et ne contiennent plus de détail technique (sauf les messages de validation, déjà rédigés pour l'utilisateur).

## 4. Risques restants

- Le code Dart de `ui` et `app` n'a été ni analysé ni compilé dans le conteneur. Une erreur de typage reste possible et sera visible au premier `ci.dart`.
- La sonde du proxy n'existe qu'après redéploiement. Sans redéploiement, la détection se fait au premier 503 en cours de requête.
