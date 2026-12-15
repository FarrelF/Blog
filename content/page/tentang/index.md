---
title: Tentang
description: Halaman ini berisikan informasi tentang saya dan juga blog ini, bagi yang ingin kenalan bisa kunjungi halaman ini
license: Halaman ini telah saya buat di bawah lisensi <a class="link" href="https://creativecommons.org/licenses/by-nd/4.0/" target="_blank" rel="noopener">CC BY-ND 4.0</a>
slug: tentang
comments: false
aliases: 
  - tentang-saya
  - tentang-blog
  - hubungi-saya
author: Farrel Franqois
menu:
  main:
    identifier: about
    name: Tentang
    weight: -90
    params:
      icon: user
---

## Tentang Saya

Saya adalah makhluk hidup yang biasa-biasa saja, penuh dengan salah dan yah biasa-biasa aja, gak ada istimewanya. Jika adanya kesalahan teknis pada blog ini, tolong dikoreksi yah, saya juga sedang belajar menggunakan *Static-site Generator*.

## Tentang Blog ini

### Ikhtisar

Blog ini merupakan blog pribadi milik saya, tetapi yang saya bahas ini bukan sekadar tentang pribadi saya saja. Di blog ini, saya membahas apa yang ingin saya bahas.

Bukan apa-apa, namun mungkin blog ini agak *nge-random* pembahasannya, entah itu bikin tutorial, beropini, bikin catatan biar gak lupa atau sekadar bikin diari kalo niat.

### Penggunaan Blog

Agar blog ini 'hidup' (bukan dalam artian *makhluk hidup* yah), maka saya perlu beberapa komponen yang membantunya.

Berikut ini adalah apa yang saya pakai untuk blog ini:

- SSG: [Hugo](https://gohugo.io/) (versi {{< hugo-version-link >}}), saya gak pake CMS/*Platform* kayak WordPress
- Tema: [Hugo Theme Stack](https://github.com/CaiJimmy/hugo-theme-stack)
- Fon: Keluarga [Lato](https://www.latofonts.com/) (varian: Lato Latin)
- Favicon: Ikon [Papan Klip](https://pixabay.com/images/id-1294565/) oleh [OpenClipart-Vectors](https://pixabay.com/users/openclipart-vectors-30363/) dari Pixabay, dilisensikan di bawah [Lisensi Pixabay](https://pixabay.com/service/license/)
- VCS:
  - [GitHub](https://github.com) (Utama)
  - [GitLab](https://gitlab.com) dan [Codeberg](https://codeberg.org) (Cadangan)
- CI/CD:
  - [GitHub Actions](https://github.com/features/actions) (Utama)
  - Netlify dan Cloudflare Pages (Cadangan dan untuk pratinjau)
- Domain: [Spaceship](https://www.spaceship.com) sebagai Registrar dan Pengelola Domain
- DNS Otoritatif: [Bunny DNS](https://afiliasi.farrelf.blog/bunny/dns/)
- Hosting/Tempat Penyimpanan:
  - [Bunny Storage](https://afiliasi.farrelf.blog/bunny/storage/) (Penyimpanan Utama)
  - Bunny S3 Storage, [Cloudflare R2](https://www.cloudflare.com/products/r2/) dan [Backblaze B2](https://www.backblaze.com/cloud-storage) (Penyimpanan Cadangan)
  - [Cloudflare Pages](https://pages.cloudflare.com/) dan [Netlify](https://www.netlify.com) (Hosting Cadangan)
- Pewali terbalik (*Reverse Proxy*): [Bunny CDN](https://afiliasi.farrelf.blog/bunny/cdn/)
- Sertifikat TLS/SSL:
  - Otoritas Sertifikat (CA atau *Certificate Authority*):
    - [Google Trust Services (GTS)](https://pki.goog) (Utama)
    - [ZeroSSL](https://zerossl.com) dan [Amazon Trust Services](https://www.amazontrust.com/) (Cadangan)
  - Pengelola Sertifikat:
    - [Certimate](https://docs.certimate.me/) (Utama)
    - [AWS Certificate Manager (ACM)](https://aws.amazon.com/certificate-manager/) (Khusus mengelola *endpoint* ACME untuk menerbitkan sertifikat TLS dari Amazon. Penerbitan, pengelolaan, penyebaran dan pencabutan sertifikat sepenuhnya tetap menggunakan Certimate)
- CDN: Bunny CDN (Untuk berkas CSS, Fon dan Gambar)
- Sistem Komentar: [giscus](https://giscus.app)

### Kode Sumber Blog

Jika Anda menginginkan kode sumber untuk blog ini, entah untuk tujuan kontribusi, mempelajari blog ini atau lainnya, silakan kunjungi alamat URL berikut:

```plain
https://github.com/FarrelF/Blog
```

Atau, alamat URL berikut untuk kode sumber cerminnya:

```plain
https://gitlab.com/FarrelF/Blog
```

Atau, berikut adalah alamat URL kode sumber cermin dari Codeberg:

```plain
https://codeberg.org/FarrelF/Blog
```

Kode Sumber tersebut saya lisensikan di bawah [GNU AGPLv3](https://github.com/FarrelF/Blog/blob/main/LICENSE), tetapi artikel di blog ini secara baku saya lisensikan di bawah [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/), kecuali jika ada yang [dinyatakan sebaliknya](/ketentuan-dan-kebijakan-blog/).

Jadi, mungkin ada beberapa materi tertentu yang bisa saja diterbitkan di bawah lisensi yang berbeda (Contoh: Gambar/Media yang bersumber dari luar, dll) dan lisensi untuk materi-materi tersebut akan saya sebutkan di masing-masing Artikel dan Halaman sebagai atribusi jika saya diizinkan untuk menggunakannya.

## Hubungi saya

Anda dapat menghubungi saya secara pribadi melalui informasi kontak di bawah ini:

### Surel

- farrel(at)franqois(dot)id (Utama)
- farrelf(at)pm(dot)me atau farrelf(at)protonmail(dot)com (Menggunakan Proton Mail, yang "katanya" lebih aman dan lebih ramah privasi)

### Media sosial/Perpesanan {#medsos}

- Telegram: [@FarrelF](https://t.me/FarrelF)
- X (sebelumnya Twitter): [@FarrelFranqois](https://x.com/FarrelFranqois)
- Facebook: [Farrel Franqois](https://www.facebook.com/FarrelFranqois)
- Keybase: [FarrelF](https://keybase.io/farrelf) (~~Jarang Aktif~~ Mungkin gak akan aktif)

{{< info title="**Catatan:**" >}}
Semua informasi kontak saya urutkan berdasarkan yang paling aktif di setiap kategori. Jadi jika Anda ingin menghubungi saya, saran saya hubungi melalui kirim pesan surel atau melalui Telegram.

Tidak disarankan untuk berkirim pesan melalui Facebook, karena pesan yang Anda kirimkan tidak akan masuk ke dalam pesan utama, melainkan ke dalam "Permintaan Pesan" (terutama jika dari profil/orang yang tidak saya kenal), sehingga pesan dari Anda tidak ternotifikasi oleh saya dan tidak bisa langsung saya baca sampai saya mengklik "Permintaan Pesan" secara manual, ditambah saya tidak terlalu sering aktif di Facebook.
{{< / info >}}

## Kunci Publik

### Kunci PGP/GPG {#kunci-gpg}

Kunci PGP/GPG nantinya akan berguna buat Anda yang ingin mengirimkan pesan ke saya dengan lebih aman, serta dapat mengurangi kemungkinan untuk terbaca oleh orang lain karena memerlukan kunci pribadi saya untuk membukanya.

Berikut adalah informasi mengenai kunci GPG saya:

|Informasi                                 |Isi Data                                              |
|:----------------------------------------:|:----------------------------------------------------:|
| Atas Nama                                | Farrel Franqois                                      |
| Alamat Surel                             | farrel(at)franqois(dot)id                            |
| Jenis Kunci                              | ECC (Ed25519 dan Curve25519)                         |
| Masa Berlaku                             | Tidak ada                                            |
| ID Kunci (Pendek)                        | `0xA47AE59DC94ABF69` atau `A47AE59DC94ABF69`         |
| ID Kunci (Panjang)                       | `A148 2DE3 7280 1F1A E00F 92E0 A47A E59D C94A BF69`  |

Unduh kunci:

- [Mailvelope](https://keys.mailvelope.com/pks/lookup?op=get&search=0xA47AE59DC94ABF69)
- [OpenPGP\.org](https://keys.openpgp.org/search?q=A1482DE372801F1AE00F92E0A47AE59DC94ABF69)
- [Langsung (melalui CDN)](/0xA47AE59DC94ABF69.asc)

### Kunci Publik SSH

Kunci ini akan berguna buat Anda yang ingin perangkatnya (seperti Komputer PC/Laptop, Server, Ponsel/Tablet, dll) dapat diakses oleh saya melalui SSH atas izin dari Anda untuk keperluan apa pun, seperti menggunakan jasa/layanan dari saya yang memerlukan akses perangkat Anda, dll.

Anda dapat mengunduh ataupun melihat kunci-kunci publik tersebut melalui [Akun GitHub saya](https://github.com/FarrelF.keys).

Atau, selain melalui GitHub, Anda juga dapat mengunduhnya secara manual melalui tautan di bawah ini dengan jenis kunci yang berbeda-beda:

- [Ed25519](/ssh/id_ed25519.pub) (disarankan)
- [ECDSA P-256](/ssh/id_ecdsa.pub)
- [RSA 4096-bit](/ssh/id_rsa.pub)

Kalau bisa, saya sarankan agar Anda menggunakan Ed25519 sebagai jenis kunci publiknya, selain karena paling kecil ukurannya ketimbang jenis kunci lainnya, kunci tersebut lebih cepat dalam memproses autentikasi SSH dan diklaim lebih aman juga.

Lalu, masukkan isi kunci-kunci tersebut ke dalam berkas `.ssh/authorized_keys` di perangkat Anda.

## Memberi Dukungan/Menyawer {#memberi-dukungan}

Karena bagian ini kepanjangan, maka saya buat saja halaman terpisah untuk bagian ini.

Halamannya dapat Anda baca [di sini](/dukung/).

## Akhir Kata

Ya sudah, itu saja untuk halaman ini. Maaf kalau terlalu singkat, saya sendiri juga tidak terlalu niat-niat amat dalam mengurusi halaman ini sampai-sampai membuat kisah hidup saya di sini.

Halaman ini adalah tentang blog ini dan ringkasan mengenai saya, jadi saya buat secukupnya saja.

Semoga blog ini bermanfaat bagi Anda yang telah membaca artikelnya ^_^
