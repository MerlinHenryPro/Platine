# Platine — premier jet

Lecteur de musique mobile-first (Android, iOS) qui tourne aussi sur PC (Windows).
On lit sur une **platine vinyle** qu'on peut scratcher (tourner le disque à l'envers recule
dans le morceau), avec l'interface classique juste à côté. On navigue dans une **boutique de
disques** : mur de briques, étagères en bois, pochettes pour les albums et playlists, et un
carton de **cassettes** pour les morceaux hors album.

## Lancer le projet

Prérequis : [Flutter](https://docs.flutter.dev/get-started/install) 3.47 ou plus récent
(stable actuelle : 3.50). Pour Windows : Visual Studio 2022 avec « Développement Desktop en C++ ».

```bash
cd platine
flutter create --platforms=android,ios,windows --org fr.platine --project-name platine .
dart run tool/setup_platforms.dart   # service audio Android, permissions, mode arrière-plan iOS
flutter pub get
flutter run -d windows        # ou : flutter run (téléphone branché en USB)
```

`flutter create .` génère les dossiers natifs sans toucher à `lib/` ni à `pubspec.yaml`.

## Ce qui marche dans ce premier jet

| Fonction | État |
|---|---|
| Import de fichiers ou d'un dossier (mp3, flac, m4a, ogg, opus, wav) | ✅ |
| Lecture des tags et des pochettes intégrées | ✅ |
| Étagères : albums (groupés par tags) et playlists en pochettes | ✅ |
| Carton de cassettes : morceaux sans album | ✅ |
| Pochette ouverte : le disque sort, liste des morceaux en mini-vinyles | ✅ |
| Platine : le disque tourne à 33 ⅓ tours/min, le bras avance avec le morceau | ✅ |
| Scratch : 1 tour en arrière = 1,8 s en arrière (comme un vrai vinyle), retour haptique | ✅ |
| Interface classique : progression, lecture/pause, précédent/suivant, aléatoire, répétition, file d'attente | ✅ |
| Playlists : création, ajout (appui long sur un morceau), suppression | ✅ |
| Android/iOS : lecture en veille, notification, écran verrouillé, boutons du casque | ✅ via audio_service |
| Windows : lecture | ✅ via libmpv |
| Téléchargement depuis YouTube : recherche ou lien, audio m4a, titre/artiste/album/pochette | ✅ (yt-dlp sur PC, youtube_explode_dart sur mobile) |
| Mise à jour intégrée depuis la release GitHub `apk-latest` (Réglages) | ✅ |
| Thèmes : couleurs dans un JSON, remplaçable par `<dossier app>/themes/theme.json` | ✅ base |

Limite connue : pendant un scratch, le son est coupé et reprend à la nouvelle position
au relâchement. Entendre le vrai son « à l'envers » demande un moteur audio dédié (phase 2).

## Architecture

```
lib/
  main.dart                     démarrage, injection (provider)
  models/                       Track, Sleeve (album/playlist), Playlist
  services/
    audio_handler.dart          just_audio + audio_service (écran verrouillé, casque, veille)
    library_service.dart        import, tags, regroupement pochettes/cassettes, library.json
    youtube_service.dart        recherche + téléchargement YouTube (yt-dlp / youtube_explode_dart)
  theme/platine_theme.dart      palette chargée depuis JSON, polices
  ui/screens/                   étagères, pochette ouverte, platine, import YouTube
  ui/widgets/                   mur de briques, planche, vinyle, cassette, autocollants, mini-lecteur
assets/themes/default.json      thème par défaut (modèle pour les thèmes perso)
tool/setup_platforms.dart       patch AndroidManifest / MainActivity / Info.plist
```

Pourquoi Flutter : une seule base de code pour Android, iOS et Windows, rendu 60 i/s
dessiné à la main (platine, briques, bois) sans images lourdes, et des paquets mûrs pour
l'audio en arrière-plan et les widgets d'écran d'accueil.

## Feuille de route

**Phase 2 — Intégration système**
- Windows : contrôles média système (touches média, volet média Windows, et donc compatible
  FluentFlyout qui lit ces infos) via SMTC ; boutons lecture/pause/suivant dans l'aperçu de la
  barre des tâches.
- Widget de barre des tâches Windows : Windows n'a pas d'API officielle pour ça. Les applis
  comme FluentFlyout posent une petite fenêtre au-dessus de la barre. On fera pareil avec une
  position configurable (gauche/droite/décalage) pour ne pas se superposer à FluentFlyout.
- Widgets d'écran d'accueil Android (Glance) et iOS (WidgetKit) via `home_widget` :
  mini-platine avec pochette et boutons.
- Moteur de scratch audio (lecture PCM à vitesse variable, y compris négative).

**Phase 3 — Métadonnées**
- Remplissage auto via MusicBrainz + AcoustID (empreinte audio) + Cover Art Archive.
- Écran de conflits : si plusieurs sources ne sont pas d'accord, on propose les choix côte à côte.
- Édition manuelle et écriture des tags dans le fichier.

**Phase 4 — PC ↔ mobile**
- Découverte sur le réseau local (mDNS), appairage par QR code.
- Chaque appareil expose sa collection ; lecture en streaming avec cache temporaire, sans tout copier.
- Transfert des thèmes du PC vers le mobile par le même canal.

**Phase 5 — YouTube Music**
- Téléchargement : **fait** (menu ＋ › « Télécharger depuis YouTube »). Sur PC, yt-dlp est
  récupéré automatiquement au premier usage depuis ses publications GitHub officielles et
  se met à jour via le bouton en haut de l'écran ; sur mobile (ou si yt-dlp échoue),
  youtube_explode_dart prend le relais. On garde le flux audio d'origine (m4a), sans
  réencodage, donc pas besoin de ffmpeg. Les morceaux vont dans `Musique/Platine` sur PC.
  Un morceau sans album YouTube devient une cassette.
- Reste à faire : connexion au compte YouTube Music et lecture en streaming, import de
  playlists entières.
- Rappel : c'est contraire aux conditions de YouTube et peut casser quand YouTube change.

**Phase 6 — Personnalisation**
- Éditeur de thèmes et thèmes partagés (open source).
- Variante « lecteur de cassettes » de l'écran de lecture (les bobines tournent, on rembobine
  en tournant une bobine).

## Mise à jour intégrée

L'appli lit la release `apk-latest` du dépôt (Réglages › Rechercher une mise à jour, et
vérification discrète au démarrage). Le numéro de version est celui de la compilation GitHub.

- Dépôt **public** : rien à configurer.
- Dépôt **privé** : créer un jeton *fine-grained* sur GitHub (Settings › Developer settings ›
  Personal access tokens › Fine-grained), accès au seul dépôt, permission **Contents : Read-only**,
  puis le coller dans Réglages.
- Signature : le secret de dépôt `ANDROID_SIGNING_KEYSTORE` (keystore en base64) garantit que
  tous les APK ont la même signature, sinon Android refuse d'installer la mise à jour.
