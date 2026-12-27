<div align="center">
  <img src="assets/svg/leviathan_logo.svg" alt="Logo Leviathan" width="60" />
  <h1>Leviathan</h1>
  <p>
    Klien Android berbasis Flutter untuk menonton anime, donghua, dan film melalui API Leviathan Anime dengan autentikasi Google Firebase.
  </p>
  <p>
    <img src="https://img.shields.io/badge/Flutter-%3E%3D3.12-02569B?style=flat-square&logo=flutter&logoColor=white" alt="Flutter 3.12+" />
    <img src="https://img.shields.io/badge/Android-minSdk%2024%20%7C%20Java%2017-3DDC84?style=flat-square&logo=android&logoColor=black" alt="Android minSdk 24" />
    <img src="https://img.shields.io/badge/License-MIT-blue?style=flat-square" alt="Lisensi MIT" />
  </p>
  <p>
    <a href="#tampilan">Tampilan</a> ·
    <a href="#fitur">Fitur</a> ·
    <a href="#cara-kerja">Cara kerja</a> ·
    <a href="#instalasi-dan-setup">Setup lengkap</a> ·
    <a href="#prompt-untuk-ai-agent">AI Agent Prompt</a> ·
    <a href="#faq">FAQ</a> ·
    <a href="SECURITY.md">Keamanan</a>
  </p>
</div>

---

Leviathan adalah sisi klien (tampilan Android) yang mengambil katalog, pencarian, jadwal tayang, dan tautan stream langsung dari backend Leviathan Anime API. Repository ini hanya berisi kode Flutter, shader GLSL, kode native Android (Kotlin), serta aturan keamanan Firestore (`firestore.rules`), dan tidak menyimpan maupun mendistribusikan berkas video apa pun.

## Tampilan

<div align="center">

| Masuk | Beranda | Katalog Movie | Detail Anime |
| :---: | :---: | :---: | :---: |
| <img src="docs/screenshots/00-login.png" alt="Halaman masuk Google Leviathan" width="165" /> | <img src="docs/screenshots/01-home.png" alt="Beranda Leviathan" width="165" /> | <img src="docs/screenshots/02-movies.png" alt="Katalog Movie Leviathan" width="165" /> | <img src="docs/screenshots/03-detail.png" alt="Detail Anime Leviathan" width="165" /> |

| Pemutar Video | Jadwal Tayang | Profil Pengguna |
| :---: | :---: | :---: |
| <img src="docs/screenshots/04-player.png" alt="Pemutar Video Leviathan" width="180" /> | <img src="docs/screenshots/05-jadwal.png" alt="Jadwal Tayang Leviathan" width="180" /> | <img src="docs/screenshots/06-profile.png" alt="Profil Pengguna Leviathan" width="180" /> |

</div>

## Fitur

| Bagian | Kemampuan Utama |
| :--- | :--- |
| Beranda & Katalog | Sorotan hero, daftar lanjut tonton, katalog Anime, Donghua, Movie (filter kategori `Semua`, `Anime`, `Film` plus genre), serta jadwal tayang 7 hari dalam zona waktu `WIB`, `WITA`, `WIT`, atau `JST`. |
| Pencarian & Filter | Saran judul instan saat mengetik, filter status (`Ongoing`, `Completed`, `Donghua`, `Movie`), filter genre, dan pengurutan katalog dengan skeleton loading plus pull-to-refresh. |
| Pemutar Video | Pilihan resolusi streaming, pergantian mirror server otomatis saat gagal/buffer macet, fallback WebView embed yang dibatasi ke host tepercaya, skip OP/ED dari API, auto-next episode, gestur kecerahan/volume, ketuk 2x seek, serta Mode Popup / Android PiP. |
| Unduhan & Notifikasi | Notifikasi push realtime episode baru via Firebase Cloud Messaging (topic `leviathan_releases`), pengingat jadwal tayang lokal (`AlarmManager`), inbox notifikasi dalam aplikasi, serta antrean unduhan offline dengan notifikasi progres Android Live Update. |
| Akun & Sinkronisasi | Masuk dengan akun Google melalui Firebase Auth, lalu menyimpan daftar bookmark, progres tonton, dan riwayat per akun (`users/{uid}`) di Cloud Firestore dengan dukungan cache lokal. |
| Keamanan Jaringan | Memaksa koneksi soket langsung (`DIRECT`), memblokir trafik saat VPN atau proxy aktif di perangkat, dan menolak URL stream cleartext/alamat internal. |

## Cara kerja

```mermaid
flowchart LR
    A["Aplikasi Android (Flutter)"] -->|"1. Google Sign-In"| B["Firebase Auth"]
    B -->|"ID Token (JWT)"| A
    A -->|"2. X-App-Id + Bearer JWT"| C["Leviathan Anime API"]
    C -->|"Metadata & token stream sementara"| A
    A <-->|"3. Bookmark & riwayat (users/uid)"| D["Cloud Firestore + firestore.rules"]
```

Setiap permintaan dari aplikasi ke backend mengirim dua header: `X-App-Id` sebagai pengenal klien aplikasi dan `Authorization: Bearer <Firebase ID token>` sebagai identitas akun pengguna. Tautan video dari server memakai token bertanda tangan dengan masa berlaku singkat agar URL sumber asli tidak terekspos secara permanen.

## Struktur proyek

```text
.
├── android/                   # Konfigurasi Gradle Kotlin (.kts), AndroidManifest, MainActivity.kt, google-services.json
├── assets/                    # Ikon SVG logogram & aset gambar lokal fallback
├── docs/
│   ├── fcm-notifier/          # Template skrip & GitHub Actions cron untuk push FCM realtime (untuk fork)
│   └── screenshots/           # Tangkapan layar UI untuk dokumentasi
├── lib/
│   ├── core/                  # Auth, app_config.dart, repository API/Firestore, network guard, theme, widget bersama
│   └── features/              # Layar & provider per modul (home, detail, player, movies, donghua, schedule, search, downloads, profile, settings)
├── shaders/                   # Shader GLSL Liquid Glass
├── test/                      # Widget & unit test
├── firestore.rules            # Aturan keamanan Firestore (isolasi per uid)
└── pubspec.yaml               # Dependensi Flutter & versi rilis
```

## Prasyarat

- Flutter SDK `^3.12.0` (sudah termasuk Dart SDK)
- Android Studio dan Android SDK (`compileSdk 36`, `minSdk 24`, Android SDK Command-line Tools, serta `adb` Platform Tools)
- Java Development Kit (JDK) versi 17
- Akun Google (untuk Firebase Console, Cloud Firestore, dan Google Sign-In)
- Telegram untuk mengambil API Key / `X-App-Id` di bot [@omnifylabs1_bot](https://t.me/omnifylabs1_bot)
- Opsional untuk deploy rules dan generate opsi Firebase: Node.js + Firebase CLI (`firebase`) serta `flutterfire_cli`

## Instalasi dan setup

### 1. Clone repository dan periksa environment

```bash
git clone https://github.com/omnifyproject/omnime-app.git
cd omnime-app
flutter doctor -v
flutter pub get
```

Pastikan bagian **Flutter**, **Android toolchain**, dan **Android Studio** di `flutter doctor -v` tidak memiliki error sebelum lanjut.

### 2. Ambil `OMNIFY_APP_ID` (`X-App-Id`) di Telegram

1. Buka Telegram dan kirim `/start` ke [@omnifylabs1_bot](https://t.me/omnifylabs1_bot).
2. Buat atau buka API Key kamu lewat menu bot.
3. Di menu **Mobile App Auth**, hubungkan key ke **Firebase Project ID** milikmu agar bot menerbitkan `app_xxxxxxxxxxxx` (`X-App-Id`) untuk aplikasi ini.

### 3. Setup Firebase project sendiri

> [!IMPORTANT]
> Repo ini menyertakan konfigurasi default `leviathan-stream` hanya sebagai referensi. Jika kamu melakukan fork atau ingin merilis build sendiri, wajib gunakan project Firebase milikmu sendiri.

1. Buka [Firebase Console](https://console.firebase.google.com) dan buat project baru.
2. Tambahkan app Android dengan package name `com.leviathan.app` (jika kamu mengubahnya, sesuaikan juga `namespace` dan `applicationId` di `android/app/build.gradle.kts`, serta struktur paket di `android/app/src/main/kotlin/`).
3. Unduh `google-services.json` lalu simpan ke `android/app/google-services.json`.
4. Buka **Authentication** -> **Sign-in method**, lalu aktifkan hanya provider **Google**. Salin **Web client ID** (akan dipakai sebagai `GOOGLE_SERVER_CLIENT_ID`).
5. Buka **Cloud Firestore** dan buat database dalam **Production mode**, lalu deploy aturan dari repo:

```bash
firebase login
firebase use --add
firebase deploy --only firestore:rules
```

6. Perbarui `lib/firebase_options.dart` agar cocok dengan project Firebase kamu menggunakan FlutterFire CLI:

```bash
dart pub global activate flutterfire_cli
flutterfire configure
```

7. Ambil fingerprint **SHA-1** debug agar Google Sign-In bisa berjalan saat testing di HP.

> [!NOTE]
> `android/.gitignore` mengikuti standar Flutter yang mengabaikan `android/gradlew`, `android/gradlew.bat`, dan `gradle-wrapper.jar` dari Git. Jika `./gradlew` belum ada setelah clone, jalankan `flutter build apk --debug` satu kali agar Flutter membuat wrapper Gradle terlebih dahulu.

```bash
cd android
./gradlew signingReport
cd ..
```

Tempel nilai SHA-1 (dan SHA-256) tersebut di **Firebase Console -> Project Settings -> Your apps (Android) -> Add fingerprint**, lalu unduh ulang `google-services.json`.

### 4. Jalankan di perangkat (dengan atau tanpa backend custom)

Aktifkan **USB Debugging** di HP Android, sambungkan via kabel USB, lalu jalankan:

```bash
flutter devices
flutter run \
  --dart-define=OMNIFY_BASE_URL=https://api-kamu.example.com \
  --dart-define=OMNIFY_APP_ID=app_xxxxxxxxxxxx \
  --dart-define=GOOGLE_SERVER_CLIENT_ID=xxxx.apps.googleusercontent.com
```

Jika hanya ingin memakai nilai default dari `lib/core/config/app_config.dart`, cukup jalankan `flutter run`.

### 5. Signing keystore dan build APK / AAB rilis

> [!WARNING]
> Jangan pernah mengunggah file `.jks`, `.keystore`, atau `android/key.properties` ke Git. Keduanya sudah tercantum di `.gitignore` dan `android/.gitignore`.

1. Buat keystore rilis (cukup sekali saja):

```bash
keytool -genkey -v -keystore android/app/leviathan-release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias leviathan
```

2. Ambil SHA-1 & SHA-256 keystore rilis lalu daftarkan ke **Firebase Console -> Project Settings -> Add fingerprint**, kemudian unduh ulang `android/app/google-services.json`:

```bash
keytool -list -v -keystore android/app/leviathan-release.jks -alias leviathan
```

3. Buat file `android/key.properties` (`android/app/build.gradle.kts` otomatis membacanya):

```properties
storePassword=PASSWORD_KEYSTORE_KAMU
keyPassword=PASSWORD_KEYSTORE_KAMU
keyAlias=leviathan
storeFile=leviathan-release.jks
```

4. Build **1 APK universal rilis** dengan obfuscation (atau AAB untuk Play Store):

```bash
# 1 APK universal (gabungan armv7 + arm64 + x86_64) dengan obfuscation
flutter build apk --release --obfuscate --split-debug-info=build/app/outputs/symbols

# Install langsung ke HP via USB
adb install -r build/app/outputs/flutter-apk/app-release.apk

# Atau build App Bundle (.aab) jika akan diunggah ke Google Play Console
flutter build appbundle --release --obfuscate --split-debug-info=build/app/outputs/symbols
```

5. **Pengamanan sebelum sebar ke publik**: di Google Cloud Console -> Credentials -> Android API Key, batasi key ke **Android apps** (`com.leviathan.app` + SHA-1 keystore rilis). Setelah fase development selesai, hapus SHA-1 debug dari Firebase/OAuth Client produksi.

### 6. Setup Notifikasi Push Realtime (FCM) — Opsional untuk Fork

Aplikasi ini sudah terintegrasi dengan `firebase_messaging` dan otomatis berlangganan (*subscribe*) ke topic **`leviathan_releases`** saat pengingat episode aktif.

> [!NOTE]
> Jika kamu tidak menjalankan pengirim FCM sendiri, aplikasi hasil fork tetap berjalan normal tanpa error (inbox notifikasi dalam aplikasi dan pengingat jadwal tayang lokal via `AlarmManager` tetap aktif). Namun push otomatis saat aplikasi tertutup hanya bisa dikirim oleh pemilik project Firebase-mu sendiri (Google FCM tidak mengizinkan lintas project).

Untuk mengaktifkan push realtime episode baru dari Leviathan Anime API ke project Firebase milikmu secara gratis:

1. Buka **Firebase Console -> Project Settings -> Service accounts -> Generate new private key** lalu unduh file `.json`. *(Jangan pernah commit file ini ke Git.)*
2. Salin template workflow [docs/fcm-notifier/fcm-notify.yml.example](docs/fcm-notifier/fcm-notify.yml.example) ke `.github/workflows/fcm-notify.yml` di repo fork milikmu.
3. Di **GitHub Repository -> Settings -> Secrets and variables -> Actions**, tambahkan 2 secret:
   - `OMNIFY_API_KEY`: API key kamu dari [@omnifylabs1_bot](https://t.me/omnifylabs1_bot)
   - `FIREBASE_SERVICE_ACCOUNT_JSON`: isi file Service Account `.json` dari langkah 1
4. Jalankan workflow sekali lewat **Actions -> FCM Episode Release Notifier -> Run workflow** untuk seeding awal. Setelah itu, skrip [docs/fcm-notifier/notify.mjs](docs/fcm-notifier/notify.mjs) akan mengecek `GET /anime/latest` tiap 15 menit dan mengirim push FCM HTTP v1 ke topic `leviathan_releases` (channel `leviathan_episode_releases`, deep-link `data.route = /anime/<id>`).

Jika kamu juga melakukan *self-host* backend `omnify-anime`, kamu cukup mengisi `FCM_SERVICE_ACCOUNT_PATH` (atau `FCM_SERVICE_ACCOUNT_JSON`) di `.env` backend dan tidak perlu workflow GitHub Actions di atas.

---

## Prompt untuk AI agent

Jika kamu memakai AI coding agent (Claude Code, Cursor, Antigravity, Codex, Gemini CLI, atau sejenisnya), tempel prompt di bawah ini untuk memandu agent dari setup awal sampai APK siap install atau deploy:

```text
Tolong bantu saya menyiapkan, membangun, hingga men-deploy aplikasi Flutter Android dari repo https://github.com/omnifyproject/omnime-app.git di komputer ini. Kerjakan langkah demi langkah, jelaskan perintah yang dijalankan, dan berhenti untuk bertanya ke saya hanya pada langkah yang memerlukan akun pribadi atau dashboard Console.

Ikuti urutan ini:

1. Cek repo dan environment lokal:
   - Jika folder proyek belum ada, clone repo dan masuk ke direktorinya; jika sudah di dalam folder proyek, periksa file `pubspec.yaml`, `android/app/build.gradle.kts`, `lib/core/config/app_config.dart`, dan `firestore.rules`.
   - Jalankan `flutter doctor -v`, cek `java -version`, `adb version`, dan ketersediaan `keytool` serta `firebase` CLI.
   - Jika ada komponen yang belum terpasang atau bermasalah (Flutter SDK >=3.12, Android Studio / Android SDK Platform 36 & Command-line Tools, JDK 17, atau USB debugging), berikan panduan instalasi dan perbaikan khusus OS saya sampai `flutter doctor` siap.

2. Konfigurasi Firebase & Google Sign-In (project saya sendiri):
   - Pandu saya membuat project Firebase baru, mengaktifkan Cloud Firestore (Production mode), dan mengaktifkan Authentication dengan hanya provider Google yang aktif.
   - Cek apakah saya sudah menaruh `android/app/google-services.json`. Jika belum, minta saya mengunduhnya untuk package `com.leviathan.app` (atau sesuaikan `android/app/build.gradle.kts` bila saya pakai package lain).
   - Jalankan `flutterfire configure` untuk memperbarui `lib/firebase_options.dart`, lalu bantu saya deploy `firestore.rules` dengan `firebase deploy --only firestore:rules`.
   - Minta saya menyalin Web client ID (`GOOGLE_SERVER_CLIENT_ID`) dari Firebase Authentication -> Google provider.

3. Konfigurasi API & Mobile App Auth:
   - Pandu saya mengambil `OMNIFY_APP_ID` (`X-App-Id`) lewat bot Telegram `@omnifylabs1_bot` dan menautkan Mobile App Auth ke Firebase Project ID saya (tanyakan apakah saya pakai `OMNIFY_BASE_URL` default atau server API sendiri).
   - Jika ada tombol App Check di bot, ingatkan saya untuk membiarkannya non-aktif / mode Monitor dulu sampai klien mendukung Firebase App Check.

4. Signing release, SHA-1/SHA-256, dan verifikasi kode:
   - Jika `android/gradlew` belum ada karena ter-ignore Git, jalankan build debug sekali untuk menghasilkan wrapper Gradle, lalu jalankan `./gradlew signingReport` untuk mengambil SHA-1 debug.
   - Cek apakah `android/key.properties` dan keystore `.jks` sudah ada. Jika belum, bantu saya membuat keystore rilis dengan `keytool`, membuat `android/key.properties`, mengecek SHA-1 dan SHA-256 rilis, lalu memandu saya mendaftarkan fingerprint rilis ke Firebase Console dan mengunduh ulang `google-services.json`.
   - Pastikan `key.properties`, `*.jks`, dan `*.keystore` tidak masuk status Git yang akan ter-commit.
   - Jalankan `flutter pub get`, `flutter analyze`, dan `flutter test`, lalu periksa apakah ada error.

5. Jalankan, build rilis, dan deploy:
   - Deteksi HP via `adb devices` dan jalankan tes dengan `flutter run` memakai `--dart-define` sesuai `OMNIFY_BASE_URL`, `OMNIFY_APP_ID`, dan `GOOGLE_SERVER_CLIENT_ID` milik saya.
   - Setelah berjalan lancar, build 1 APK universal rilis dengan obfuscation:
     `flutter build apk --release --obfuscate --split-debug-info=build/app/outputs/symbols`
   - Install APK tersebut ke HP yang terhubung lewat `adb install -r build/app/outputs/flutter-apk/app-release.apk` (atau jika saya memilih rilis Play Store, build `.aab` dengan `--obfuscate` dan `--split-debug-info`).
   - Terakhir, berikan checklist pengamanan di Google Cloud Console (membatasi Android API Key ke package + SHA-1 rilis, serta menghapus SHA-1 debug sebelum distribusi publik).

Aturan ketat: jangan ubah logika bisnis aplikasi atau melonggarkan `firestore.rules`, dan jangan pernah menaruh password keystore, service account JSON, atau secret apa pun ke dalam kode sumber maupun commit Git.
```

---

## FAQ

<details>
<summary><strong>Kenapa aplikasi wajib login akun Google?</strong></summary>

Backend Leviathan Anime memverifikasi Firebase ID Token di setiap permintaan API untuk membedakan akun aktif dan menerapkan batas pemakaian (rate limit) per UID. Tanpa login, server tidak dapat memvalidasi sesi sehingga permintaan ditolak.

</details>

<details>
<summary><strong>Kenapa koneksi diblokir saat VPN atau proxy aktif?</strong></summary>

Kebijakan sisi server menolak trafik melalui VPN atau proxy intersepsi HTTP (seperti tool debug trafik) dan mewajibkan koneksi langsung. Di aplikasi, guard jaringan juga memeriksa antarmuka terowongan dan setelan proxy OS sebelum mengirim request ke API. Matikan VPN atau proxy perangkat lalu coba muat ulang.

</details>

<details>
<summary><strong>Kenapa tombol Masuk dengan Google gagal setelah build APK rilis?</strong></summary>

Penyebab tersering adalah sertifikat SHA-1 (dan SHA-256) milik keystore rilis belum ditambahkan ke **Firebase Console -> Project Settings -> app Android**, atau file `android/app/google-services.json` lupa diunduh ulang setelah fingerprint ditambahkan. Untuk rilis Play Store, tambahkan juga SHA-1 dari Play App Signing.

</details>

<details>
<summary><strong>Kenapa perintah ./gradlew signingReport gagal dengan pesan file tidak ditemukan setelah baru clone repo?</strong></summary>

File `android/gradlew`, `android/gradlew.bat`, dan `android/gradle/wrapper/gradle-wrapper.jar` dikecualikan di `android/.gitignore` secara default oleh Flutter. Jalankan `flutter build apk --debug` sekali atau buka folder `android/` di Android Studio agar wrapper Gradle dibuat otomatis.

</details>

<details>
<summary><strong>Di mana daftar bookmark, riwayat tonton, dan file unduhan saya disimpan?</strong></summary>

Daftar simpanan, progres tonton per episode, dan riwayat tontonan disimpan di Cloud Firestore di bawah dokumen `users/{uid}` milik akunmu sendiri dan dijaga oleh `firestore.rules`. Berkas unduhan offline dan cache halaman disimpan secara lokal di direktori privat aplikasi pada perangkat.

</details>

<details>
<summary><strong>Apakah bisa dipakai menonton tanpa koneksi internet?</strong></summary>

Hanya episode yang sudah kamu unduh ke penyimpanan offline aplikasi. Penjelajahan katalog, pencarian, jadwal tayang, dan pemutaran stream membutuhkan koneksi internet aktif ke API.

</details>

<details>
<summary><strong>Kenapa notifikasi push saat aplikasi ditutup belum masuk di build fork saya?</strong></summary>

Aplikasi otomatis subscribe ke topic FCM `leviathan_releases` pada project Firebase yang kamu pasang di `google-services.json`. Karena Google FCM memblokir pengiriman lintas project, push dari server resmi Leviathan hanya masuk ke APK resmi. Untuk mengaktifkan push realtime di build fork milikmu, aktifkan workflow gratis di `docs/fcm-notifier/fcm-notify.yml.example` dengan API key dan Service Account Firebase milikmu sendiri (lihat bagian **Setup Notifikasi Push Realtime (FCM)** di atas).

</details>

<details>
<summary><strong>Apakah aman memakai API key dan Firebase config saya sendiri jika saya fork repo ini?</strong></summary>

Ya, dan itu sangat disarankan. Jalankan `flutterfire configure` untuk menimpa `lib/firebase_options.dart` dengan project milikmu, pakai `google-services.json` sendiri, isi `--dart-define=OMNIFY_APP_ID=...` dari bot Telegram, lalu batasi Android API key di Google Cloud Console ke package name dan SHA-1 milikmu.

</details>

## Keamanan

Semua kunci yang tampak di source code (`firebase_options.dart`, `google-services.json`, dan `OMNIFY_APP_ID` default) adalah pengenal publik klien Android, bukan kunci admin atau secret server. Kunci privat seperti service account JSON, secret backend, keystore `.jks`, dan `android/key.properties` tidak pernah disimpan di repository.

Rincian lengkap dan tata cara pelaporan kerentanan ada di [SECURITY.md](SECURITY.md).

## Lisensi dan penyangkalan

Proyek ini dirilis di bawah [MIT License](LICENSE). Leviathan tidak berafiliasi dengan penyedia konten mana pun dan tidak menyimpan, menghosting, maupun mendistribusikan file media video apa pun; seluruh hak atas konten tetap menjadi milik pemegangnya masing-masing.
