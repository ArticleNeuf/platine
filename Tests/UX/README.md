# Parcours de test de Platine

Les trois projets XCUITest pilotent l’app de démonstration déjà installée sur le simulateur. Les tests ont été exécutés avec Xcode et les simulateurs 27 en français. Aucune connexion à un serveur personnel n’est nécessaire.

1. Choisir un simulateur de test sans profil enregistré et y lancer le build Debug de Platine ou de PlatineTV. L’identifiant de l’application est `fr.cbrunie.platter`. Les fichiers binaires de `Demo/media` doivent être disponibles à la compilation pour la lecture hors ligne.
2. Ouvrir le projet `PlatineUX.xcodeproj` du format choisi et sélectionner le même simulateur. Choisir le schéma PlatineUX puis lancer Product → Test.
3. En cas de nouvelle exécution des parcours de connexion, repartir d’une installation sans session.

| Dossier | Format essayé | Parcours |
| --- | --- | --- |
| uitests | iPhone SE (3e génération) | Première connexion, recherche avec accents omis dans la démo, liste de douze morceaux, fin de file et fermeture du lecteur |
| padtests | iPad mini (A17 Pro) | Saisie puis rotation, ouverture d’un album et retour en portrait |
| tvtests | Apple TV 1080p | Accès démo à la télécommande, lancement d’un morceau, progression, pause et reprise |

Le test Apple TV joue brièvement un MP3 de démonstration. La vérification porte sur les commandes et la progression visible du lecteur.
