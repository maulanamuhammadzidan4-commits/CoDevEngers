# CoDevEngers — Supabase Storage

Dokumentasi konfigurasi dan hasil pengujian Supabase Storage untuk fitur riwayat tugas.

## 1. Tujuan

Supabase Storage digunakan untuk menyimpan foto instruksi atau soal tugas. Foto hasil pekerjaan siswa tidak termasuk cakupan MVP saat ini.

Metadata file akan disimpan di PostgreSQL melalui tabel terpisah (rencana implementasi: `assignment_files`). File disimpan di bucket privat.

## 2. Konfigurasi bucket

| Properti | Nilai |
|---|---|
| Bucket | `assignment-photos` |
| Akses publik | Nonaktif (private) |
| Batas ukuran file | 10 MB per file |
| MIME type yang diizinkan | `image/jpeg`, `image/png`, `image/webp` |

Karena bucket bersifat privat, aplikasi harus mengakses file melalui sesi pengguna yang terautentikasi dan kebijakan Storage RLS.

## 3. Struktur object path

Format path yang digunakan:

```text
{class_id}/{assignment_id}/{file_uuid}.{ext}
```

Contoh:

```text
<class-uuid>/<assignment-uuid>/<file-uuid>.jpg
```

Segmen pertama harus berisi UUID kelas. Kebijakan baca untuk siswa dan WalKel menggunakan segmen ini untuk membatasi akses ke file kelasnya.

## 4. Kebijakan akses Storage

Kebijakan berikut telah dibuat pada tabel `storage.objects`.

### 4.1 Admin — akses penuh

Admin dapat membaca, mengunggah, memperbarui, dan menghapus object dalam bucket `assignment-photos`.

```sql
CREATE POLICY "Admins manage assignment photos"
ON storage.objects
FOR ALL
TO authenticated
USING (
    bucket_id = 'assignment-photos'
    AND public.is_admin()
)
WITH CHECK (
    bucket_id = 'assignment-photos'
    AND public.is_admin()
);
```

### 4.2 Student dan WalKel — baca file kelas

Siswa dan WalKel hanya diberi akses baca untuk file yang path-nya diawali dengan `class_id` milik akun mereka.

```sql
CREATE POLICY "Class members read assignment photos"
ON storage.objects
FOR SELECT
TO authenticated
USING (
    bucket_id = 'assignment-photos'
    AND split_part(name, '/', 1) =
        public.current_user_class_id()::text
    AND public.current_app_role() IN (
        'student'::public.app_role,
        'walkel'::public.app_role
    )
);
```

Kedua kebijakan tersebut menggunakan fungsi otorisasi yang sudah tersedia pada backend:

- `public.is_admin()`
- `public.current_user_class_id()`
- `public.current_app_role()`

Kebijakan bersifat permissive secara default di PostgreSQL, sehingga akses yang diizinkan oleh salah satu kebijakan dapat berlaku. Kebijakan admin memberikan akses penuh kepada admin, sedangkan kebijakan kedua memberikan akses baca terbatas kepada siswa dan WalKel.

Tidak ada kebijakan yang memberikan akses kepada `anon` atau guest.

## 5. Hasil pengujian

Pengujian dilakukan menggunakan Supabase JS Client dengan `SUPABASE_ANON_KEY` dan sesi login masing-masing akun. Pengujian tidak menggunakan `service_role`, sehingga operasi pengguna tetap melewati RLS.

### 5.1 Login dan kelas

| Pengujian | Hasil |
|---|---|
| Login admin | Lulus |
| Login student | Lulus |
| Login WalKel | Lulus |
| Student berada di kelas yang sama dengan admin | Lulus |
| WalKel berada di kelas yang sama dengan admin | Lulus |

### 5.2 Akses file

| Pengujian | Hasil |
|---|---|
| Admin mengunggah foto | Lulus |
| Admin membaca foto | Lulus |
| Student membaca foto kelas | Lulus |
| Student mengunggah foto ditolak | Lulus |
| WalKel membaca foto kelas | Lulus |
| Admin membersihkan file pengujian | Lulus |

### 5.3 Verifikasi penghapusan oleh student

Pengujian dilakukan dengan urutan berikut:

1. Admin mengunggah sebuah file uji.
2. Student menjalankan operasi `remove()` terhadap path file tersebut.
3. Respons `remove()` tidak mengembalikan error.
4. Admin mencoba mengunduh file yang sama.
5. File masih dapat diunduh oleh admin.
6. Admin menghapus file uji.

**Kesimpulan:** pada pengujian ini, permintaan penghapusan oleh student tidak menghapus object. File tetap tersedia sampai admin menghapusnya. Karena respons `remove()` tidak menghasilkan error, aplikasi tidak boleh mengandalkan respons tersebut saja untuk menyimpulkan bahwa penghapusan berhasil. Jika aplikasi perlu menampilkan status penghapusan yang pasti, verifikasi hasil operasi perlu dilakukan secara terpisah.

## 6. Matriks akses yang diharapkan

| Role | Baca file kelas | Upload | Update | Delete |
|---|---:|---:|---:|---:|
| Admin | Ya | Ya | Ya | Ya |
| Student | Ya | Tidak | Tidak | Tidak |
| WalKel | Ya | Tidak | Tidak | Tidak |
| Guest / anon | Tidak | Tidak | Tidak | Tidak |

Matriks ini menjelaskan akses yang dimaksud oleh kebijakan saat ini. Pengujian aktual yang sudah dilakukan tercantum pada bagian 5.

## 7. Catatan implementasi

- Jangan menjadikan bucket publik untuk mempermudah penayangan foto.
- Jangan menaruh `service_role` key di frontend web, aplikasi Android, atau kode klien.
- Operasi pengguna harus menggunakan sesi autentikasi pengguna agar RLS tetap berlaku.
- Upload foto tugas hanya dilakukan oleh admin pada MVP.
- Siswa dan WalKel hanya membaca foto tugas milik kelasnya.
- Guest tidak memiliki akses ke Storage.
- Path upload wajib mengikuti format `{class_id}/{assignment_id}/{file_uuid}.{ext}`. Jika format path berubah, kebijakan baca harus ditinjau ulang.
- Proses penghapusan otomatis di masa mendatang harus dijalankan oleh proses backend tepercaya. Jangan memberikan izin delete kepada siswa untuk mendukung proses tersebut.
- Metadata file di PostgreSQL tetap dipertahankan ketika object Storage dihapus, sesuai rancangan retensi yang akan diimplementasikan.

## 8. Status pekerjaan

| Komponen | Status |
|---|---|
| Bucket privat `assignment-photos` | Selesai |
| Batas ukuran dan MIME type | Selesai |
| Kebijakan admin | Dibuat |
| Kebijakan baca student dan WalKel | Dibuat |
| Pengujian login tiga role | Lulus |
| Pengujian upload dan baca | Lulus |
| Pengujian penolakan upload student | Lulus |
| Verifikasi file tidak terhapus oleh student | Lulus |
| Tabel metadata `assignment_files` | Belum diimplementasikan |
| Integrasi Storage ke web dan Android | Belum diimplementasikan |
| Retensi dan penghapusan otomatis | Belum diimplementasikan |

---

**Dokumen ini mencatat konfigurasi dan hasil pengujian Storage yang telah dilakukan.** Pengujian ini belum mencakup seluruh kemungkinan akses, seluruh kelas, maupun seluruh skenario update dan delete. Pengujian ulang perlu dilakukan setelah perubahan kebijakan, struktur path, atau integrasi aplikasi.
