# 🎬 If My Life Was a Movie

**Latest Version: `v1.1.5`** · [Download APK](https://github.com/zakialmahdi/ifmylifewasamovie-app/releases) · [Changelog](CHANGELOG.md)

*If My Life Was a Movie* is a song-based mood journal designed with an intimate, hand-drawn sketch aesthetic. Turn your days into scenes, your memories into cinema, and score every moment with the soundtrack of your life.

---

## 📸 App Preview

| Home Timeline | Song Search | Calendar View | The Cast (Friends) |
| :---: | :---: | :---: | :---: |
| <img width="220" alt="Screenshot_20261111-035355" src="https://github.com/user-attachments/assets/edbf669d-2be1-48f9-9af1-239e64f6ba28" /> | <img width="220" alt="Screenshot_20261111-035454 (1)" src="https://github.com/user-attachments/assets/c04fb3e2-34ed-43e2-8271-3e45d4821df3" /> | <img width="220" alt="Screenshot_20261111-035410" src="https://github.com/user-attachments/assets/7f92ea2f-5d9b-4b03-8826-db645846943a" /> | <img width="220" alt="Screenshot_20261111-035402" src="https://github.com/user-attachments/assets/2530abd0-853c-48e0-aea1-476f3901a98f" /> |

---

## 🆕 What's New in v1.1.5

* 🔔 **Closed-App Android Notifications (100% Supabase + WorkManager)**: Added periodic background sync on Android alongside ProGuard/R8 release keep rules and monochrome notification icons so Scene Cheers, Friend Requests, Co-Star Accepted alerts, and Daily Song Reminders arrive even when the app isn't open.
* 🍎 **iOS Safari Music Search & Previews (Web)**: Routed iTunes and Deezer searches through Vercel serverless proxies (`/api/itunes-search`, `/api/deezer-search`) with web-safe audio headers so album artwork and 30-second song previews work smoothly on iOS Safari.
* 👥 **Reliable Friend Journal Scenes & Latest Scene Fallback**: Resolved `privacy_lock` RLS filtering and `sharing_audience` desync that hid connected friends' scenes, added real-time `public.scenes` sync, and automatically displays each friend's most recent filmed scene when they are `"quiet today"`.
* 📲 **Add to Home Screen & Aligned PWA Icons (Web)**: Smartphone visitors opening the latest web update are prompted once to install **If My Life A Movie** to their home screen, PWA icons now match the Android adaptive launcher icon, and Demo Mode includes a **Developer** section to preview popups and notifications.
* 🎨 **7 New Swatch Patterns & Synchronized Feeling Edits**: Added 7 new hand-drawn `Hatch` patterns; renaming or changing a feeling's swatch now updates all matching scenes in Supabase; mood prompts are now off by default.
* 📅 **Marked Today's Date on Calendar**: Highlighted today's date directly on the calendar grid with a solid outer ink ring and inverted day-number badge clearly visible across album covers, feeling patterns, and unfilmed days.
* 🎞️ **Demo Reel Walkthrough**: Plays the 4-slide "How this app works" storyboard carousel every time a user enters the Demo Reel.

---

## ✨ Features

* 🎬 **Scene-Based Journaling (Home)**: Frame daily reflections, feelings, and captured photos as scenes in your personal movie timeline.
* 🎵 **Soundtrack Search & In-App Playback**: Search tracks via YouTube Music integration, pair a soundtrack with every scene, preview clips, and stream playback right inside the app.
* 📅 **Calendar History**: Scrub chronologically through past scenes and switch between **feeling** swatches and **song** album covers.
* 👥 **The Cast (Friends)**: Add co-stars via invite ticket codes, browse shared daily scenes, and discover the songs scoring your friends' lives.
* ✏️ **Hand-Drawn Sketch Aesthetic**: Custom paper-and-ink UI featuring switchable sketch paper styles (`plain`, `lined`, `grid`), tactile borders, and expressive typography.
* 🔒 **Privacy Lock**: Protect personal journal entries behind a 4-digit PIN passcode gate.
* ⏰ **Daily Prompts & Reminders**: Customizable daily local notifications and optional mood prompts before saving today's scene.
* ☁️ **Supabase Cloud Sync & Demo Reel Mode**: Sign in with email or Google OAuth for cloud persistence, or jump straight into an offline Demo Reel from the sign-in screen.

---

## 🚧 Coming Soon

* 🎨 **Colour Labels for Calendar**: Personalize moods and calendar days with subtle colour labels alongside hand-drawn sketch swatch patterns.
* 🎧 **Background Music Playback**: Keep your daily soundtrack playing smoothly when switching apps or locking your screen, with lock-screen media controls.
* 💬 **Journal Scene Replies**: Leave short notes and reactions directly under a co-star's filmed scene.
* ✉️ **Personal Chat (Co-Star DMs)**: Private 1-on-1 chat with connected friends to talk about today's scene and swap songs.
* 📆 **Calendar Widget**: Home screen widget to keep your monthly scene feelings and song album covers visible at a glance.
* 📖 **Zine Export**: Printable, fold-out movie booklet generator compiling your monthly or seasonal scenes.

---

## 📥 Download & Install

### Android (`.apk`)
1. Download **`ifmylifewasamovie-v1.1.5.apk`** from the **Assets** section on the [Releases Page](https://github.com/zakialmahdi/ifmylifewasamovie-app/releases).
2. Open the `.apk` file on your Android device.
3. If prompted, allow installation from unknown sources for your browser or file manager.

*(iOS and Web builds are planned for future testing phases.)*

---

## 🛠️ Built With

* **Framework**: Flutter & Dart (`sdk: ^3.13.7`)
* **Backend & Updates**: Supabase (`supabase_flutter`) for Auth, database sync, storage, and `public.app_releases` version checks
* **Navigation & Audio**: `go_router`, `just_audio`, `youtube_explode_dart`, and `flutter_inappwebview` (YouTube session bridge)
* **Utilities**: `flutter_local_notifications`, `workmanager`, `package_info_plus`, `image_picker`, `google_fonts`

---

## 🧪 Beta Notes & Feedback

* YouTube playback, metadata lookups, and launch update checks require an active internet connection.
* Connecting your YouTube session during onboarding (or later under **Settings → Connect YouTube session**) improves full-track streaming reliability.
* Found a bug or want to suggest a scene idea? Open an issue on [GitHub Issues](https://github.com/zakialmahdi/ifmylifewasamovie-app/issues) or use the in-app **Suggest a feature / feedback** option in Settings.

For the full version history across `v1.0.0-beta`, `v1.1.0`, and `v1.1.3`, see [CHANGELOG.md](CHANGELOG.md).

Thank you for being part of the first audience — built by lone developer `zakialmahdi` 🍿
