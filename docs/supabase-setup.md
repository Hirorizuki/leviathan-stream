# Setup Supabase Postgres untuk Data Tontonan Leviathan

Leviathan mendukung mode hybrid **Firebase Auth + Firebase FCM + Supabase Postgres** agar koleksi yang paling sering dibaca/ditulis (`saved_anime`, `watch_progress`, `watch_history`) tidak memakan kuota harian Cloud Firestore Spark.

> **Catatan**: Tidak ada file gambar, base64, atau Supabase Storage yang dipakai. Kolom `poster_url` & `banner_url` hanya menyimpan teks URL HTTPS pendek (maks 512 karakter) dan dilindungi `CHECK` constraint di Postgres.

## Langkah Setup (1x saja)

1. **Aktifkan Firebase Third-Party Auth di Supabase Dashboard**
   - Buka **Authentication → Sign In / Providers → Third-Party Auth**.
   - Klik **Add Provider → Firebase**, lalu masukkan **Firebase Project ID** kamu (contoh: `Leviathan-7a477`).
   - Pastikan **Supabase Auth** bawaan tidak perlu dipakai; aplikasi tetap login via Firebase Auth (Google Sign-In) dan mengirim Firebase ID Token ke Supabase.

2. **Jalankan Skema SQL**
   - Buka **SQL Editor** di Supabase Dashboard.
   - Copy-paste seluruh isi [`supabase/schema.sql`](../supabase/schema.sql) lalu klik **Run**.
   - Script ini idempoten dan otomatis mengaktifkan **Row Level Security (RLS)** ketat per user (`(auth.jwt() ->> 'sub') = user_id`).

3. **Build Aplikasi dengan `--dart-define`**
   ```bash
   flutter build apk --release \
     --dart-define=SUPABASE_URL=https://<project-ref>.supabase.co \
     --dart-define=SUPABASE_ANON_KEY=<publishable_or_anon_key>
   ```
   - Jika `SUPABASE_URL` atau `SUPABASE_ANON_KEY` **tidak diisi**, aplikasi otomatis fallback ke Cloud Firestore seperti biasa.
