<div align="center">
  <img src="assets/svg/leviathan_logo.svg" alt="Logo Leviathan" width="60" />
  <h1>Leviathan</h1>
  <p>Klien Android berbasis Flutter untuk menonton anime dari Mirainime, dengan akun Google Firebase.</p>
</div>

---

## Fitur

- Beranda, episode terbaru, Trending / Top Airing / Top Anime, jadwal 7 hari, pencarian, dan genre.
- Pemutar dengan pilihan resolusi 360p–1080p (mengikuti yang tersedia per episode), HLS, dan embed.
- Unduhan offline, bookmark dan riwayat (Firestore), komunitas, dan nobar.

## Sumber data

Aplikasi membaca halaman dan endpoint `mirainime.com`. Logikanya diport dari `mirainime.js` by **JH a.k.a Dhika** (FIONY BOT) dan dipakai dengan izin.

| File | Isi |
| :--- | :--- |
| `lib/core/network/mirainime_api.dart` | HTTP, cookie sesi, jeda request, retry |
| `lib/core/network/mirainime_parser.dart` | Parsing HTML / JSON-LD |
| `lib/core/network/mirainime_adapter.dart` | Kontrak `/anime/*` untuk repository |

Karena berbasis parsing HTML, perubahan markup di situs bisa membuat data kosong. Perbaikannya ada di parser.

## Setup

Butuh Flutter `^3.12.0`, Android SDK 36, dan JDK 17.

1. Buat project Firebase sendiri, aktifkan Google Sign-In dan Cloud Firestore.
2. Taruh `android/app/google-services.json`, jalankan `flutterfire configure`, lalu `firebase deploy --only firestore:rules`.
3. Daftarkan SHA-1 keystore di Firebase Console.
4. Jalankan:

```bash
flutter pub get
flutter analyze
flutter run --dart-define=GOOGLE_SERVER_CLIENT_ID=xxxx.apps.googleusercontent.com
```

Ganti domain/mirror dengan `--dart-define=MIRAINIME_BASE_URL=https://...`.

Build rilis:

```bash
flutter build apk --release --obfuscate --split-debug-info=build/app/outputs/symbols
```

## Lisensi

[MIT License](LICENSE). Aplikasi tidak menyimpan atau menghosting file video; hak atas konten milik pemegangnya.
