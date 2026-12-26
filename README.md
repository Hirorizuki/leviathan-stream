<div align="center">
  <img src="assets/svg/leviathan_logo.svg" alt="Logo Leviathan" width="60" />
  <h1>Leviathan</h1>
  <p>
    Klien Android berbasis Flutter untuk menonton anime, donghua, dan film melalui API ANIMEIN dengan autentikasi Google Firebase.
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

Leviathan adalah sisi klien (tampilan Android) yang mengambil katalog, pencarian, jadwal tayang, dan tautan stream langsung dari API ANIMEIN. Repository ini hanya berisi kode Flutter, shader GLSL, kode native Android (Kotlin), serta aturan keamanan Firestore (`firestore.rules`), dan tidak menyimpan maupun mendistribusikan berkas video apa pun.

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
| Unduhan & Notifikasi | Penerima push Firebase Cloud Messaging (topic `leviathan_releases`, pengirim tidak disertakan), pengingat jadwal tayang lokal (`AlarmManager`), inbox notifikasi dalam aplikasi, serta antrean unduhan offline dengan notifikasi progres Android Live Update. |
| Akun & Sinkronisasi | Masuk dengan akun Google melalui Firebase Auth, lalu menyimpan daftar bookmark, progres tonton, dan riwayat per akun (`users/{uid}`) di Cloud Firestore dengan dukungan cache lokal. |
| Keamanan Jaringan | Memaksa koneksi soket langsung (`DIRECT`), memblokir trafik saat VPN atau proxy aktif di perangkat, dan menolak URL stream cleartext/alamat internal. |

## Cara kerja

```mermaid
flowchart LR
    A["Aplikasi Android (Flutter)"] -->|"Google Sign-In"| B["Firebase Auth"]
    A -->|"X-Guest-Token, Bearer untuk stream"| C["API ANIMEIN"]
    A <-->|"Bookmark & riwayat (users/uid)"| D["Cloud Firestore"]
```

Google Sign-In dipakai untuk akun aplikasi dan sinkronisasi Firestore. Koneksi ke ANIMEIN terpisah:

| Lapisan | Berkas | Tugas |
| :--- | :--- | :--- |
| Klien HTTP | `lib/core/network/animein_api.dart` | Token tamu, login, refresh, dan endpoint ANIMEIN |
| Adapter | `lib/core/network/animein_adapter.dart` | Menerjemahkan respons ANIMEIN ke kontrak internal `/anime/*` |
| Provider | `lib/core/network/leviathan_api_client.dart` | Dio internal yang dipakai repository |

Katalog memakai token tamu otomatis. Pemutaran stream butuh akun ANIMEIN (lihat [Jalankan di perangkat](#3-jalankan-di-perangkat)).

## Struktur proyek

```text
.
├── android/                   # Konfigurasi Gradle Kotlin (.kts), AndroidManifest, MainActivity.kt, google-services.json
├── assets/                    # Ikon SVG logogram & aset gambar lokal fallback
├── docs/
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
- Akun ANIMEIN (hanya untuk pemutaran stream)
- Opsional untuk deploy rules dan generate opsi Firebase: Node.js + Firebase CLI (`firebase`) serta `flutterfire_cli`

## Instalasi dan setup

### 1. Clone repository dan periksa environment

```bash
git clone <url-repo-kamu> leviathan
cd leviathan
flutter doctor -v
flutter pub get
```

Pastikan bagian **Flutter**, **Android toolchain**, dan **Android Studio** di `flutter doctor -v` tidak memiliki error sebelum lanjut.

### 2. Setup Firebase project sendiri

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

### 3. Jalankan di perangkat

Aktifkan **USB Debugging** di HP Android, sambungkan via kabel USB, lalu jalankan:

```bash
flutter devices
flutter run \
  --dart-define=ANIMEIN_USERNAME=username_kamu \
  --dart-define=ANIMEIN_PASSWORD=password_kamu \
  --dart-define=GOOGLE_SERVER_CLIENT_ID=xxxx.apps.googleusercontent.com
```

`ANIMEIN_EMAIL` bisa dipakai sebagai pengganti username. Tanpa kredensial, `flutter run` tetap jalan untuk katalog, tetapi stream tidak bisa diputar. Di GitHub Actions, isi secret dengan nama yang sama.

> [!WARNING]
> Nilai `--dart-define` tertanam di APK dan bisa diekstrak. Pakai akun khusus yang boleh dikorbankan, dan jangan bagikan APK berisi akun pribadimu.

### 4. Signing keystore dan build APK / AAB rilis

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

---

## Prompt untuk AI agent

Jika kamu memakai AI coding agent (Claude Code, Cursor, Antigravity, Codex, Gemini CLI, atau sejenisnya), tempel prompt di bawah ini untuk memandu agent dari setup awal sampai APK siap install atau deploy:

```text
Tolong bantu saya menyiapkan, membangun, hingga men-deploy aplikasi Flutter Android dari repo Leviathan di komputer ini. Kerjakan langkah demi langkah, jelaskan perintah yang dijalankan, dan berhenti untuk bertanya ke saya hanya pada langkah yang memerlukan akun pribadi atau dashboard Console.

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

3. Konfigurasi API:
   - Minta saya menyiapkan akun ANIMEIN sendiri, lalu pakai `--dart-define=ANIMEIN_USERNAME` (atau `ANIMEIN_EMAIL`) dan `ANIMEIN_PASSWORD`. Jangan tulis kredensial ke source code.

4. Signing release, SHA-1/SHA-256, dan verifikasi kode:
   - Jika `android/gradlew` belum ada karena ter-ignore Git, jalankan build debug sekali untuk menghasilkan wrapper Gradle, lalu jalankan `./gradlew signingReport` untuk mengambil SHA-1 debug.
   - Cek apakah `android/key.properties` dan keystore `.jks` sudah ada. Jika belum, bantu saya membuat keystore rilis dengan `keytool`, membuat `android/key.properties`, mengecek SHA-1 dan SHA-256 rilis, lalu memandu saya mendaftarkan fingerprint rilis ke Firebase Console dan mengunduh ulang `google-services.json`.
   - Pastikan `key.properties`, `*.jks`, dan `*.keystore` tidak masuk status Git yang akan ter-commit.
   - Jalankan `flutter pub get`, `flutter analyze`, dan `flutter test`, lalu periksa apakah ada error.

5. Jalankan, build rilis, dan deploy:
   - Deteksi HP via `adb devices` dan jalankan tes dengan `flutter run` memakai `--dart-define` sesuai `ANIMEIN_USERNAME`, `ANIMEIN_PASSWORD`, dan `GOOGLE_SERVER_CLIENT_ID` milik saya.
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

Akun Google dipakai untuk sinkronisasi bookmark dan riwayat lewat Firebase. Ini terpisah dari akun ANIMEIN yang dipakai untuk stream.

</details>

<details>
<summary><strong>Kenapa koneksi diblokir saat VPN atau proxy aktif?</strong></summary>

Guard jaringan juga memeriksa antarmuka terowongan dan setelan proxy OS sebelum mengirim request ke API. Matikan VPN atau proxy perangkat lalu coba muat ulang.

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
<summary><strong>Apakah aman memakai API key dan Firebase config saya sendiri jika saya fork repo ini?</strong></summary>

Ya, dan itu sangat disarankan. Jalankan `flutterfire configure` untuk menimpa `lib/firebase_options.dart` dengan project milikmu, pakai `google-services.json` sendiri, isi `--dart-define` akun ANIMEIN milikmu, lalu batasi Android API key di Google Cloud Console ke package name dan SHA-1 milikmu.

</details>

## Keamanan

Semua kunci yang tampak di source code (`firebase_options.dart`, `google-services.json`) adalah pengenal publik klien Android, bukan kunci admin atau secret server. Kunci privat seperti service account JSON, secret backend, keystore `.jks`, dan `android/key.properties` tidak pernah disimpan di repository.

Rincian lengkap dan tata cara pelaporan kerentanan ada di [SECURITY.md](SECURITY.md).

## Lisensi dan penyangkalan

Proyek ini dirilis di bawah [MIT License](LICENSE). Leviathan tidak berafiliasi dengan penyedia konten mana pun dan tidak menyimpan, menghosting, maupun mendistribusikan file media video apa pun; seluruh hak atas konten tetap menjadi milik pemegangnya masing-masing.
