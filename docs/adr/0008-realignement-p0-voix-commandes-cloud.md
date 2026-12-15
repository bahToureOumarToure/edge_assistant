# ADR 0008 : Réalignement P0 (voix non bloquante, catalogue de commandes, cloud non configuré)

- **Statut** : Proposé (à valider après la CI complète sur le poste de développement)
- **Date** : 2026-12-15
- **Portée** : `domain`, `application`, `adapters`, `ui`, `app`, `supabase/functions/llm-proxy`

## Contexte

L'audit du code réel a relevé cinq écarts qui faussent des mesures ou trompent l'utilisateur :

1. `VoicePipeline` attendait la fin de chaque phrase lue avant de consommer le jeton suivant. La lecture vocale freinait donc le flux du LLM : l'affichage se figeait pendant la lecture, et la durée totale comme le débit mesurés en mode vocal incluaient le temps de lecture.
2. Le classifieur à règles transformait en commande toute phrase commençant par un verbe générique (« montre », « affiche », « show », « run »). « Montre-moi comment faire une pâte à crêpes » produisait un refus « hors liste blanche » au lieu d'une réponse.
3. Tant que `llm-proxy` répond `503 cloud_llm_unconfigured`, l'adaptateur cloud se déclarait prêt. Les routes cloud (thermique, complexité, mode test) payaient un aller-retour réseau avant le repli local, et le mode test enregistrait des mesures « cloud » qui étaient des replis.
4. L'écran Vision proposait « Préférer le cloud » alors qu'aucun port de vision cloud n'est branché en production.
5. Plusieurs textes visibles étaient écrits en dur dans les contrôleurs, et les messages d'erreur techniques (parfois en anglais) étaient affichés tels quels.

## Décisions

1. **File de lecture vocale non bloquante (`application`).** `VoicePipeline` confie les phrases à une file séquentielle interne. Les jetons continuent d'arriver pendant la lecture. La file est vidée avant `VoiceQuestionFinished` et avant la fin du flux, ce qui garantit que le mot d'éveil ne reprend qu'après la dernière phrase. Une annulation saute les phrases en attente.
2. **Catalogue pur des applications autorisées (`domain`).** `PhoneAppCatalog` (règle pure, sans dépendance) porte la liste blanche et la résolution tolérante (alias exacts, espaces ignorés, mot entier, distance de Levenshtein bornée). L'adaptateur `AndroidPhoneActionAdapter` l'utilise pour autoriser une action, et le classifieur pour décider qu'une phrase est une commande : les deux ne peuvent plus diverger. Règle du classifieur :
   - verbe fort (« ouvre », « lance », « démarre », « open », « launch ») : commande si l'application est autorisée, ou si son nom est court (trois mots au plus), afin de garder le refus clair « hors liste blanche » ;
   - verbe faible : commande seulement si le nom est court **et** autorisé ; sinon la phrase part au LLM.
   La sécurité est inchangée : l'adaptateur refuse toujours toute application absente de la liste.
3. **Cloud non configuré (`domain`, `application`, `adapters`, `app`, `llm-proxy`).**
   - `DeviceState` gagne `isCloudConfigured` (vrai par défaut) et l'accesseur `isCloudReachable` (réseau, disjoncteur fermé, cloud configuré).
   - La règle 3 du routeur (disponibilité) garde la requête en local avec la raison « Cloud non configuré sur le serveur ». La règle 2 (mode test) ne cible plus le cloud dans ce cas. `RunBenchmark` saute la partie cloud et relit l'état de l'appareil avant chaque question, pour que chaque mesure porte son propre état thermique et réseau.
   - `CloudLlmAdapter` détecte `503 cloud_llm_unconfigured`, se déclare non configuré pour la session et n'émet plus aucune requête. Avec `probeOnPreload`, le préchargement envoie `{"probe": true}` au proxy, qui répond `{"configured": bool}` sans appeler le modèle. Un proxy plus ancien répond 400 : l'adaptateur reste alors disponible et la détection du 503 en cours de requête prend le relais.
   - `CircuitAwareDeviceStatePort` projette cet état sur `DeviceState`.
4. **Vision.** L'interrupteur cloud n'est affiché que si un port de vision cloud est branché. Sinon, une note indique que la classification s'exécute sur le téléphone.
5. **Textes et erreurs (`ui`).** Les contrôleurs émettent des `EaFeedback` typés, traduits par les widgets via `app_fr.arb`. `localizeFailure` associe chaque type de `Failure` à une phrase claire. Les `ValidationFailure`, déjà rédigées pour l'utilisateur, restent affichées telles quelles et sont désormais toutes en français.

## Conséquences

- Les mesures du mode vocal ne contiennent plus le temps de lecture.
- Aucun octet n'est envoyé vers un proxy dont on sait qu'il ne peut pas répondre. La trace « Pourquoi local ? » explique pourquoi.
- Le proxy `llm-proxy` doit être redéployé pour bénéficier de la sonde. Sans redéploiement, le comportement reste correct dès le premier 503.
- Les fichiers générés de localisation ont été complétés à la main. Il faut lancer `flutter gen-l10n` dans `packages/ui` sur le poste de développement pour les régénérer.
- L'ordre réel des décorateurs cloud reste `Metered → Cached → Fallback → CircuitBreaker → Cloud`. Le repli doit envelopper le disjoncteur pour qu'un circuit ouvert bascule sur le local : cet écart à la section 3.5 est assumé et documenté ici.
