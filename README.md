# Presse-papiers

Gestionnaire de presse-papiers gratuit et open source pour macOS 26 et plus, sur les Mac à puce Apple. L'interface est en français.

![Panneau rapide](Captures/panneau-rapide.png)

- Historique des textes, images et fichiers copiés, avec recherche, y compris dans le texte des images.
- Panneau rapide au clavier (⇧⌘V), à déplacer avec le curseur, dans le Dock et dans la barre des menus.
- Pile pour coller plusieurs éléments dans l'ordre, éléments épinglés et collections.
- Verrouillage par Touch ID et raccourcis modifiables.
- Type de contenu en évidence, première page des PDF et icône de l'app d'origine.

![Bibliothèque](Captures/bibliotheque.png)

## Installer

1. Télécharge `Presse-papiers.zip` dans la [dernière version](https://github.com/Rnj-t/presse-papiers-macos/releases/latest), ouvre-le, puis place l'app dans Applications.
2. Au premier lancement, macOS prévient qu'il ne peut pas vérifier l'app : elle n'est pas validée par Apple, ce qui demande un abonnement payant. Pour l'ouvrir quand même : Réglages Système, Confidentialité et sécurité, « Ouvrir quand même ». Tu peux aussi lire le code et la compiler toi-même.
3. Pour coller directement dans une autre app, macOS demande une autorisation. Depuis macOS 27.3, elle se donne app par app, dans Confidentialité et sécurité, « Ignorer les protections du système et des apps ». Sans elle, l'app copie et tu colles avec ⌘V.

Ensuite, l'app installe elle-même ses mises à jour quand elle ne sert pas. Si une fenêtre ouverte, la pile ou une pause la retient, elle l'indique dans ses panneaux. « Rechercher les mises à jour… » ouvre une fenêtre qui montre chaque étape. Cela se désactive dans Réglages, Général.

## Tes données

- **L'app enregistre ce que tu copies**, sauf ce que les autres apps marquent comme confidentiel et les apps que tu exclus. Un mot de passe copié depuis une app qui ne le signale pas est donc enregistré.
- L'historique reste sur ton Mac, dans `~/Library/Application Support/Presse-papiers`. Seule ta session peut le lire, mais **il n'est pas chiffré par l'app** : un programme lancé dans ta session peut le lire, même avec l'option « Demander Touch ID », qui le cache seulement à l'écran.
- La seule connexion de l'app va vers GitHub, pour chercher et télécharger les mises à jour. Rien n'est envoyé sur toi ni sur tes copies.
- Pour montrer la première page des PDF copiés, l'app lit ces fichiers. macOS peut demander ton accord pour le Bureau, Documents ou Téléchargements. Si tu refuses, une icône PDF la remplace.
- Le journal `~/Library/Logs/Presse-papiers.log` ne contient jamais le contenu des copies.

## Désinstaller

Dans l'app : Réglages, Général, « Désinstaller… ». L'app se ferme et va dans la corbeille, ses autorisations et son ouverture à la connexion sont retirées. Tu choisis de garder ou de supprimer ton historique et tes réglages. **« Tout supprimer » est définitif** : l'historique ne passe pas par la corbeille.

À la main, si l'app ne s'ouvre plus ou si ta version n'a pas ce bouton :

1. Désactive « Ouvrir à la connexion » dans Réglages, Général, puis quitte l'app avec ⌘Q. Si elle ne s'ouvre plus, retire-la dans Réglages Système, Général, Ouverture.
2. Dans Réglages Système, Confidentialité et sécurité, retire Presse-papiers des autorisations accordées.
3. Mets `Presse-papiers` à la corbeille depuis Applications.
4. Pour effacer aussi tes données, ouvre le Finder, fais ⇧⌘G et supprime :
   - `~/Library/Application Support/Presse-papiers` : l'historique ;
   - `~/Library/Application Support/Presse-papiers-mises-a-jour` : les mises à jour téléchargées ;
   - `~/Library/Preferences/app.pressepapiers.mac.plist` : les réglages ;
   - `~/Library/Logs/Presse-papiers.log` : le journal.

Si tu publies ta propre version, garde `~/Library/Application Support/Presse-papiers-signature` : ce dossier contient l'original de ton certificat. L'app n'y touche jamais.

## Développer

- `Sources/Noyau` : la logique, sans interface. Testée par `swift test`, aussi sous Linux.
- `Sources/PressePapiers` : l'app (AppKit et SwiftUI).
- `./construire.sh` : compile et prépare `dist/Presse-papiers.app`. Une app compilée ainsi, sans le certificat des versions publiées, ne se met pas à jour toute seule.

Chaque pull request est testée, compilée et essayée par GitHub. Chaque envoi sur `main` publie en plus une version numérotée, comme `v0.2-57`, que les apps installées récupèrent.

**Signature.** Toutes les versions sont signées par le même certificat, gardé dans le secret `CERTIFICAT` de l'environnement GitHub « publication ». Seul le travail qui publie y a accès, après les essais. L'app refuse une mise à jour signée autrement. Pour publier sa propre version : lancer une fois `Outils/creer-certificat.sh`, créer l'environnement « publication », réservé à `main`, y coller le résultat dans ce secret, et changer l'adresse du dépôt dans `Updater.swift`.

## Licence

[MIT](LICENSE)
