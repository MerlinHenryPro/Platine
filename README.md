# Platine

**Platine est un projet étudiant** : un lecteur de musique pour Android et Windows (iOS prévu)
dont l'écran de lecture est une vraie platine vinyle, avec un lecteur classique juste à côté.
On range sa musique dans une boutique de disques (mur de briques, étagères en bois, pochettes,
cassettes) et on l'écoute comme sur un tourne-disque.

L'objectif est d'avoir, **à titre personnel**, une alternative gratuite à YouTube Music, Spotify,
Deezer et aux autres applis de musique payantes : on récupère ses morceaux et ses playlists,
on les garde sur ses appareils, et on les écoute sans abonnement ni publicité.

## Fonctionnalités

**Lecture**
- Platine vinyle animée (33 ⅓ tours/min, bras qui avance avec le morceau) qu'on peut scratcher :
  tourner le disque à l'envers recule dans le morceau, avec retour haptique.
- Lecteur de cassettes : les bobines tournent, on rembobine en faisant glisser la bande.
- Lecteur classique : progression, lecture/pause, précédent/suivant, aléatoire, répétition,
  file d'attente et « à suivre ».
- Diffusion vers les enceintes et téléviseurs du Wi-Fi (Google Home, Nest, Chromecast, Sonos et
  autres appareils DLNA) : la musique continue au même endroit, la platine et les boutons pilotent
  l'enceinte. Un format qu'elle ne lit pas est converti en MP3 à la volée.
- Paroles des morceaux (tags du fichier, sinon LRCLIB).
- Lecture en veille, notification, écran verrouillé et boutons du casque sur Android ;
  touches média et volet média Windows sur PC.

**Bibliothèque**
- Import de fichiers ou de dossiers (mp3, flac, m4a, ogg, opus, wav), avec tags et pochettes.
- Dossiers suivis : rescan à la demande, dossiers ignorés, et ouverture d'un morceau dans
  l'explorateur de fichiers.
- Étagères de pochettes pour les albums et playlists, cassettes pour les titres.
- Onglets Titres, Albums, Artistes, Playlists, Dossiers et Genres, avec tris et index A-Z.
- Playlists avec emoji : création, ajout de titres, suppression.
- Recherche dans la bibliothèque.
- Complétion des infos manquantes (titre, artiste, album, genre, pochette) via MusicBrainz et
  iTunes, puis écriture dans le fichier.

**Récupérer sa musique**
- Infos trouvées en ligne : choix champ par champ (ou toutes) avant l'écriture dans le fichier ;
  pochettes trop lourdes allégées pour mobile sur demande, une par une ou toute la collection.
- Téléchargement depuis YouTube par recherche ou lien (audio d'origine, avec titre, artiste,
  album et pochette), avec connexion à son compte YouTube.
- Conversion de fichiers ou de dossiers entiers (menu ＋ › « Convertir des fichiers audio ») vers
  MP3, M4A, FLAC ou WAV, plus OGG et Opus sur PC, avec tags et pochettes. ffmpeg sur PC ;
  encodeurs du téléphone et LAME sur Android (son 16 bits, pas de M4A au-delà de 48 kHz).
- Import de playlists entières depuis YouTube, Spotify et Deezer : chaque morceau est retrouvé
  puis téléchargé.

**Entre PC et téléphone**
- Synchro sur le réseau local : appairage par code à 6 chiffres, lecture en streaming de la
  collection de l'autre appareil, envoi de morceaux et de playlists.

**Widgets et personnalisation**
- Widget d'écran d'accueil Android (pochette, titre, boutons de lecture).
- Platine Barre : un petit lecteur posé dans la barre des tâches Windows, avec visualiseur.
- Thèmes de couleurs en JSON, remplaçables par `<dossier app>/themes/theme.json`.
- Mise à jour intégrée depuis les publications GitHub, sur Android comme sur Windows.

Limite connue : pendant un scratch, le son est coupé et reprend à la nouvelle position au
relâchement.

> **Usage personnel uniquement.** Le téléchargement depuis YouTube est contraire aux conditions
> d'utilisation de YouTube et peut cesser de marcher quand YouTube change. Platine n'est pas
> affilié à YouTube, Spotify ou Deezer, et ne sert pas à redistribuer de la musique.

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

## Architecture

```
lib/
  main.dart                     démarrage, injection (provider)
  models/                       Track, Sleeve (album/playlist), Playlist
  services/
    audio_handler.dart          just_audio + audio_service (écran verrouillé, casque, veille)
    cast/                       enceintes du réseau : recherche, Google Cast, DLNA, serveur de fichiers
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
  youtube_explode_dart prend le relais. YouTube ne fournit pas de MP3 : le flux
  d'origine (m4a) est converti après le téléchargement, au format et au débit demandés
  (MP3 par défaut, en automatique : 192 kbps, 320 si la source dépasse 170 kbps ; M4A = fichier
  d'origine ; Opus, FLAC et WAV sur PC). Sur PC, ffmpeg est récupéré au premier usage (~30 Mo) ; sur Android, le décodeur
  du téléphone et LAME s'en chargent. Si la conversion échoue, le m4a est gardé. Les morceaux vont dans `Musique/Platine` sur PC.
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

- Le dépôt est public : aucune clé ni jeton. L'appli lit `version.json`, `platine.apk` et
  `platine-windows.zip` par leurs liens publics de release, vérifie au démarrage, au retour
  dans l'appli (après 30 min) et toutes les 3 h, puis propose la mise à jour par un bandeau.
- Signature : le secret de dépôt `ANDROID_SIGNING_KEYSTORE` (keystore en base64) garantit que
  tous les APK ont la même signature, sinon Android refuse d'installer la mise à jour.
