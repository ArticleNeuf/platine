# Platine

Application iOS native (SwiftUI) pour [DroppedNeedle](https://github.com/DroppedNeedle/DroppedNeedle) :
suggestions, recherche et demandes d'albums, suivi des demandes et du Wanted.

- iOS 26+, Swift 6, interface partagée avec [Coulisse](../coulisse/README.md).
- La lecture passe par `/api/v1/stream/local/{id}` (bibliothèque locale de DroppedNeedle) ;
  le lecteur est dans `Shared/Player/`, avec la platine (`Turntable.swift`).
- L'API de DroppedNeedle est dans `Shared/API/DroppedNeedle.swift`, seul fichier
  qui connaît le préfixe `/api/v1` (la v3 passera à `/api/v3`).
- Un dossier par plateforme, synchronisés avec le `.xcodeproj` (un fichier ajouté
  est compilé sans toucher au projet) :
  - `Shared/` : API, lecteur, thème, polices, assets — compilé partout ;
  - `iOS/` : iPhone et iPad (une seule app, l'iPad s'adapte par size class) ;
  - `Mac/` : Mac Catalyst, même target `Platine` que `iOS/` ;
  - `TV/` : Apple TV, target `PlatineTV`.

## Accès aux profils

Un seul compte connecté s’ouvre directement. Avec plusieurs comptes, ouvrir celui à utiliser
au démarrage puis activer « Profil par défaut » dans les réglages du compte. Désactiver
l’option pour retrouver le choix au lancement.

« Créer un code PIN » protège ce profil avec quatre chiffres, y compris au démarrage
et lors d’un changement de profil. « Verrouiller maintenant » ferme la session de lecture
et conserve le compte sur cet appareil.

Avant d’activer le mode enfant, configurer sur DroppedNeedle un compte avec les droits souhaités
puis le connecter à l’app. L’espace enfant donne accès aux albums et morceaux de sa bibliothèque. Les suggestions du catalogue, les demandes et l’écoute en groupe sont désactivées.
Tout ce que le serveur autorise pour cette bibliothèque peut être affiché. L’app ne change
aucun droit sur le serveur.

Le premier profil enfant permet de créer le code parental. Il ouvre « Espace parents »
et protège les profils adultes sans PIN personnel. Pour désactiver le mode enfant,
ouvrir « Espace parents » depuis la bibliothèque de l’enfant. Ces réglages sont propres
à chaque appareil et à chaque application.

## Écouter ensemble

Dans Réglages, activer « Écouter ensemble » et cocher les autres comptes du même serveur.
Sur Apple TV, choisir « Ensemble » dans « Qui écoute ? » puis valider les profils.
Chaque profil reçoit son historique et sa présence, avec les écoutes transmises à ses services
selon ses réglages. Un ajout prend effet au prochain morceau et un retrait dès la désélection.
Le groupe se dissout au changement de profil principal ou à la fermeture de l’app.

Pour commencer sans serveur, choisir « Essayer la démo » sur l’écran de connexion.
Pour tester l’écoute ensemble, ajouter le second profil sur le serveur `demo` avec
l’identifiant `demo2` et un mot de passe de démonstration au choix. Le premier profil est `demo`.

Les morceaux et les pochettes de la démo sont inclus dans les deux cibles depuis `Demo/media`.
Exécuter `git lfs pull` avant de compiler pour pouvoir écouter hors ligne.
Si les fichiers sont de simples pointeurs Git LFS, Platine tente de charger les médias à distance.
Les [crédits des artistes](Demo/CREDITS.md) accompagnent les fichiers dans l’app.

## Interface partagée

Placer le dépôt [coulisse](https://github.com/cbrunie/coulisse) dans `../coulisse` avec une
révision qui fournit `rootPageHeader`, `NavigationAvatar.menu`, `ServerUnavailable` et `SavedProfileButton`
en plus de `CollectionPage` et `ProfilePage`. Xcode utilise le paquet local pour iOS, Mac Catalyst et tvOS.
Le projet de cette app s’ouvre seul avec ce voisin. Pour travailler sur les deux apps,
placer `projecteur`, `platine` et `coulisse` côte à côte et ouvrir
`projecteur/Coulisse.xcworkspace`. Les changements du kit s’appliquent à la recompilation.

Depuis `projecteur`, `python3 outils/verifier_coulisse.py --build` vérifie les usages partagés,
exécute les tests de Coulisse sur Mac Catalyst et compile les six variantes des apps.

Compiler pour le simulateur :

    xcodebuild -project Platine.xcodeproj -scheme Platine \
      -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build

Logos des services (réglages) : [dashboard-icons](https://github.com/homarr-labs/dashboard-icons)
pour les logos en couleur, [Simple Icons](https://simpleicons.org) (CC0) pour Last.fm et
MusicBrainz. Les marques appartiennent à leurs propriétaires.
