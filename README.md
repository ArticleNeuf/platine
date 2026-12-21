<h1 align="center">
  <img src="https://raw.githubusercontent.com/Isoloir/.github/main/profile/banners/platine.png" width="100%" alt="Platine">
</h1>

<p align="center">
  <strong>Platine</strong> <samp>/pla.tin/</samp> · French for <em>turntable</em>
</p>

Play music from your [DroppedNeedle](https://github.com/DroppedNeedle/DroppedNeedle) v3 server on iPhone, iPad, Mac or Apple TV.
Pick an album to see its cover spin on the turntable. Tap a line of synced lyrics to hear it again.

On Apple TV, choose who’s listening so each person keeps their own history.
Play a mix, browse recommendations or search the catalog. If an album is missing, request it and follow its progress in **Demandes** and **Wanted**.

[Try the demo](#try-the-demo) · [Privacy](#where-your-data-goes) · [Build from source](#build-from-source)

## Try the demo

On the sign-in screen, choose **Essayer la démo** to explore three albums and a playlist without a server.
The bundled tracks and artwork work offline. Platine fetches missing files from GitHub.

The first profile is `demo`. To try listening together, add another account with `demo` as the server,
`demo2` as the username and any demo password.

## Listen together

In **Réglages**, turn on **Écouter ensemble** and select other accounts on the same server.
On Apple TV, choose **Ensemble** under **Qui écoute ?** and confirm the profiles.

Each profile gets its own now-playing status and sends plays to its connected services according to its settings. Listeners join on the next track and leave as soon as you deselect them. Switching the main profile or closing the app ends the group session.

## Profiles and parental controls

- A single account opens automatically. With several accounts, select one and enable **Profil par défaut** in its settings. Turn it off to choose a profile at launch.
- Choose **Créer un code PIN** to require four digits at launch and when switching profiles. **Verrouiller maintenant** ends playback and keeps the account on the device.
- Set the child’s permissions in DroppedNeedle first, then sign in with that account. The child can see every album and track the server allows. Choosing **Activer le mode enfant** leaves server permissions unchanged and disables catalog suggestions, requests and group listening.
- Set a parental PIN when creating the first child profile. It protects adult profiles without a personal PIN and opens **Espace parents** from the child’s library, where you can turn off kids mode. These settings are local to each app and device.

## Where your data goes

Your DroppedNeedle server streams the music. Platine keeps your session token in the Apple Keychain.
When you listen together, each profile uses its own settings for connected services.
The demo uses bundled tracks and can fetch missing media from GitHub.

Read the [privacy policy](AppStore/privacy.md#platine--privacy-policy).

## Build from source

Use Xcode 26 or later with Swift 6. Clone [Coulisse](https://github.com/Isoloir/coulisse) alongside `platine` so Xcode can resolve the local SwiftUI package at `../coulisse`. Open `Platine.xcodeproj` or run the following from the Platine directory to build for the iOS simulator.

```sh
git lfs pull
xcodebuild -project Platine.xcodeproj -scheme Platine \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

Git LFS fetches the tracks and artwork in [Demo/media](Demo/media) for offline playback in both targets. If the bundle contains only LFS pointers, Platine tries to fetch the demo media online.

| Platform | Scheme | Build destination |
| --- | --- | --- |
| iOS and iPadOS 26+ | `Platine` | `generic/platform=iOS Simulator` |
| Mac Catalyst 26+ | `Platine` | `platform=macOS,variant=Mac Catalyst` |
| tvOS 26+ | `PlatineTV` | `generic/platform=tvOS Simulator` |

### Project layout

Xcode tracks the source folders automatically. [Shared](Shared) contains the API client, player, theme and assets for every platform. [iOS](iOS) adapts to iPhone and iPad, [Mac](Mac) adds the Catalyst interface and [TV](TV) contains the Apple TV app.

[LibraryPath.swift](Shared/API/LibraryPath.swift) defines the `/api/v3` prefix. [DroppedNeedle.swift](Shared/API/DroppedNeedle.swift) streams tracks from the server’s library through `/api/v3/stream/local/{id}`. The [player](Shared/Player) includes the animated [turntable](Shared/Player/Turntable.swift).

### Shared development

Use a Coulisse revision that includes `rootPageHeader`, `NavigationAvatar.menu`, `ServerUnavailable`, `SavedProfileButton`, `CollectionPage` and `ProfilePage`. To work on both apps, clone [Projecteur](https://github.com/Isoloir/projecteur) alongside Platine and Coulisse. Open `projecteur/Coulisse.xcworkspace` and rebuild to pick up changes to the shared package. From `projecteur`, run `python3 outils/verifier_coulisse.py --build` to check shared UI usage, run Coulisse tests on Mac Catalyst and build all six app variants.

## License and credits

Platine is licensed under the [GNU Affero General Public License, version 3 only](LICENSE) (`AGPL-3.0-only`).

The demo tracks and artwork retain their original licenses. Both targets include the
[artist credits and license terms](Demo/CREDITS.md). Service logos in Settings come from [dashboard-icons](https://github.com/homarr-labs/dashboard-icons) for the color versions and [Simple Icons](https://simpleicons.org) (CC0) for Last.fm and MusicBrainz. All trademarks belong to their respective owners.

---

<p align="center">
  <a href="https://github.com/Isoloir">Isoloir</a> &nbsp;·&nbsp; Music &nbsp;·&nbsp;
  <a href="https://github.com/Isoloir/.github#readme">Manifeste</a>
</p>
