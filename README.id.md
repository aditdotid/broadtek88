![BroadTek: perilaku Broadcom pada controller Bluetooth Realtek](docs/upstream/banner.png)

[English](README.md) | **Bahasa Indonesia**

<p align="center">
  <img alt="macOS Sequoia 15" src="https://img.shields.io/badge/macOS-Sequoia%2015.8-0B0D12?logo=apple&logoColor=white">
  <img alt="Bluetooth LE" src="https://img.shields.io/badge/Bluetooth-LE%20HCI-1F6FEB?logo=bluetooth&logoColor=white">
  <img alt="Lilu plugin" src="https://img.shields.io/badge/Lilu-plugin-7C5CFF">
  <img alt="License MIT" src="https://img.shields.io/badge/license-MIT-blue">
</p>

# BroadTek — backport Sequoia untuk kartu combo Realtek

**Perilaku Broadcom pada controller Bluetooth Realtek.** Sebuah plugin Lilu
yang membuat macOS mau menyalakan Bluetooth LE advertising — dasar semua fitur
Continuity — pada controller yang oleh macOS dianggap "dongle pihak ketiga",
sehingga iPhone bisa menampilkan Mac di **AirDrop** dan **Handoff**.

Ini fork dari [FranciumOS-org/BroadTek](https://github.com/FranciumOS-org/BroadTek)
0.3.0 (MIT), di-backport dari macOS Tahoe 26 ke **macOS Sequoia 15.8.3** dan
diperluas untuk kartu combo **RTL8821CE** (`10EC:C821` Wi-Fi, `0BDA:C829`
Bluetooth) di mesin uji proyek ini, Dell Inspiron 15 3511 hackintosh.

*Baca dulu sebelum memasang: bagian Bluetooth ini syarat perlu untuk AirDrop,
tapi belum cukup. AirDrop juga butuh AWDL dari driver Wi-Fi — lihat
[Apa yang tidak dikerjakan](#apa-yang-tidak-dikerjakan).*

## Apa yang dikerjakan

`bluetoothd` macOS memutuskan kemampuan controller Bluetooth dari klasifikasi
chipset-nya sendiri, bukan dari yang dilaporkan controller. Controller USB yang
bukan milik Apple diklasifikasikan `THIRD_PARTY_DONGLE` (chipset 0), dan untuk
chipset itu:

1. `bluetoothd` menolak setiap iklan Continuity dengan *"Stack is not ready"*,
   karena stack LE advertising tidak pernah menyala
   (`LE_InitMultipleAdvertising` gagal dengan `0x98`). Gerbangnya berupa dua
   query kemampuan yang dijawab dari nomor chipset: extended advertising dan
   extended scanning.
2. Setiap advertising set dibuat dengan alamat sendiri acak, tapi `bluetoothd`
   hanya mengirim *LE Set Random Address* lama (`0x2005`), tidak pernah *LE Set
   Advertising Set Random Address* (`0x2035`), jadi set-nya keluar tanpa alamat
   yang bisa dikenali iPhone.

BroadTek memperbaiki keduanya:

- **Gerbangnya:** ia menambal `bluetoothd` di memori saat tiap page kode
  divalidasi, sehingga kedua query kemampuan menjawab "didukung" dan stack
  menyala. Byte tambalan dipotong per build `bluetoothd`; build yang tidak punya
  set dibiarkan apa adanya, dan melaporkan itu.
- **Alamatnya:** ia duduk di aliran HCI antara `bluetoothd` dan controller
  (hook `IOUSBHostPipe` lewat Lilu) dan mengirim `0x2035` dengan alamat yang
  sedang dipakai sebelum tiap advertising set dinyalakan. Ini satu-satunya
  perintah yang dikirim BroadTek sendiri, dan yang membuat banner Handoff
  muncul di iPhone pada pengujian upstream.

Pekerjaan upstream lainnya — emulasi LL Privacy untuk identity-resolving key,
terjemahan accept-list dan connection, serta perbaikan HCI khusus Intel —
dibawa apa adanya. Semuanya mati secara default (dinyalakan `-broadtekrw`) dan
tidak dibutuhkan untuk AirDrop.

## Yang bekerja

| | Sequoia 15.8.3, combo RTL8821CE |
|---|---|
| Bluetooth HCI (`0BDA:C829`) | Jalan dengan `RealtekBluetoothFirmware` + `BlueToolFixup`, seperti sebelumnya |
| Gerbang LE advertising | Ditambal begitu set pola untuk build `bluetoothd` Anda ikut dikompilasi |
| Alamat advertising set (`0x2035`) | Disuntik kext, tidak tergantung build |
| AirDrop, Handoff (sisi BT) | Advertising menyala dan membawa alamat |
| AirDrop end-to-end | **Butuh AWDL dari driver Wi-Fi** — lihat di bawah |
| Aksesori LE lama (AirPods, keyboard) | Tidak berubah |

Upstream mengukur AirDrop dua arah dan Handoff bekerja di Tahoe dengan cara ini
(lihat [docs/upstream/STATE.md](docs/upstream/STATE.md)). Di Sequoia site yang
sama tetap ada. Set yang dikirim di repo ini dipotong oleh `tools/btd_sites.py`
dari `bluetoothd` **mesin ini sendiri**, macOS 15.8.3 (24H241)
(SHA-256 `e87fe254…`): kedua site ketemu masing-masing sekali, hanya 4 byte
displacement call yang di-wildcard, jadi ia juga berlaku untuk sisa keluarga
15.8.x. Bukti dan perintah reproduksinya ada di
[docs/SEQUOIA.md](docs/SEQUOIA.md).

## Apa yang tidak dikerjakan

**AirDrop juga butuh AWDL dari driver Wi-Fi.** AirDrop menemukan dan
mentransfer lewat Apple Wireless Direct Link; Bluetooth hanya membawa iklan yang
membuat Mac muncul. Di mesin ini Wi-Fi adalah RTL8821CE yang dijalankan
[AirPort_RTW88](https://github.com/xnoah222/Airport_RTW88) 2.0.1, yang kode
AWDL/P2P-nya ada tetapi eksperimental dan bukan fitur yang didukung rilis itu.
Di mesin ini `awdl0` memang muncul (`IO80211VirtualInterfaceRole = AirLink`),
jadi interfacenya bukan lagi penghalang — apakah ia benar-benar bisa sync dan
mengangkut transfer, itu yang akan terlihat saat dicoba. Pantau saat mencoba:

```sh
ifconfig awdl0            # di mesin ini: UP, RUNNING, role AirLink
```

Kext ini tidak menambal, menjalankan, atau memalsukan AWDL. Kalau `awdl0` tidak
ada atau diam saat percobaan, yang menghalangi adalah sisi Wi-Fi, bukan kext
ini.

Juga tidak:

- membuat controller jadi milik Apple (chipset tetap 0, jadi vendor command dan
  update firmware Apple tetap tidak dipakai);
- membuka Mac dengan Apple Watch di Realtek (upstream: link Watch macet);
- bekerja di build macOS yang tidak punya set pola — dibiarkan apa adanya,
  tidak ditebak.

## Kebutuhan

- macOS Sequoia 15.8.x (dibangun terhadap 15.8.3 / 24H241), x86_64.
- [Lilu](https://github.com/acidanthera/Lilu) ≥ 1.6.0, dimuat **sebelum**
  BroadTek.
- Controller Bluetooth yang oleh macOS dianggap dongle USB (combo Realtek,
  Intel, atau controller HCI USB apa pun) yang firmware dan BlueToolFixup-nya
  sudah jalan.
- AMFI dilonggarkan seperti yang dibutuhkan penambal `bluetoothd` mana pun
  (`amfi_get_out_of_my_way=0x1`, atau AMFIPass). Tanpa itu bagian HCI tetap
  jalan; tambalan gerbangnya tidak.

## Pemasangan

1. Taruh `BroadTek.kext` di `EFI/OC/Kexts/` dan tambahkan ke `Kernel → Add`
   **setelah** Lilu. `efi/install.sh` melakukan ini sekaligus mengatur
   boot-args.
2. Boot, lalu pastikan termuat:

   ```sh
   ioreg -l | grep -E 'broadtek-(started|build|btd-sets|btd-set|adv-addr)'
   ```

   `broadtek-btd-sets` mendaftar build yang bisa ditambal biner ini. Kalau build
   macOS Anda tidak ada di situ, tidak ada yang ditambal — memang begitu
   disengaja.
3. Restart `bluetoothd` dan baca gerbangnya:

   ```sh
   sudo pkill bluetoothd
   log show --last 2m --info --predicate 'process == "bluetoothd"' | \
       grep -E 'LeBroadcaster|Stack is not ready|Started advertising'
   ```

   `stackDidStart` harus melaporkan `OI_OK`, dan baris "Stack is not ready"
   berhenti. `broadtek-adv-injected` di `ioreg` menghitung perintah `0x2035`
   yang dikirim.

Panduan lengkap, termasuk detail OpenCore untuk laptop ini dan jalur rollback:
[docs/INSTALL.md](docs/INSTALL.md).

## Build

Kext butuh macOS SDK, jadi build dijalankan di macOS; CI memakai runner
`macos-15` GitHub, yaitu Sequoia:

```sh
make test     # core userspace (ASan), editor config, pemotong pola
make kext     # build/out/BroadTek.kext
make release  # build/out/BroadTek-1.0.0.zip
```

### Memotong set pola `bluetoothd` untuk sebuah build

Pola adalah fakta tentang satu biner tertentu, jadi diturunkan dari binernya,
bukan ditebak. Di Mac target:

```sh
sh tools/dump-macos-bluetoothd.sh        # menulis /Volumes/shared/broadtek-dump/
make patterns BTD=/path/bluetoothd.x86_64 BTDOS="Sequoia 15.8.3" BTDBUILD=24H241
make kext
```

`tools/btd_sites.py` mencari dua call site kemampuan di `__TEXT,__text` x86_64,
membuktikan tiap jendela muncul tepat sekali, mempertahankan semua byte yang
tidak diedit (termasuk displacement call), lalu menulis
`src/plugin/btd_patterns_sequoia.hpp` beserta SHA-256 binernya. Set yang tidak
cocok tepat sekali ditolak, bukan ditulis. Test suite menguji alat ini terhadap
Mach-O sintetis, termasuk kasus yang harus ditolak (site dobel, site hilang,
kemiripan palsu).

## Struktur repo

| | |
|---|---|
| `src/core/` | kode HCI dan resolving-list tanpa dependensi kernel |
| `src/plugin/` | plugin Lilu: hook USB, penulisan ulang HCI, hook page `bluetoothd` |
| `src/plugin/kern_btdpatches.hpp` | set tambalan `bluetoothd` per build |
| `tools/btd_sites.py` | memotong dan membuktikan pola |
| `tools/dump-macos-bluetoothd.sh` | mengumpulkan bahan pemotongan pola, di Mac |
| `efi/` | install/uninstall OpenCore untuk kext dan boot-args |
| `dist/` | installer helper Apple Watch (fitur upstream, tidak perlu untuk AirDrop) |
| `docs/SEQUOIA.md` | apa yang diubah backport, dan apa yang harus diverifikasi |
| `docs/INSTALL.md` | pemasangan dan rollback di laptop ini |
| `docs/upstream/` | catatan desain dan reverse engineering upstream, apa adanya |

## Kredit dan lisensi

MIT (lihat [LICENSE](LICENSE)). Diturunkan dari
[FranciumOS-org/BroadTek](https://github.com/FranciumOS-org/BroadTek) oleh
FranciumOS (MIT). Teknik validasi page mengikuti pendekatan `BlueToolFixup`
(acidanthera/BrcmPatchRAM, GPL-3.0) dan hook HCI mengikuti `IntelBTPatcher`
(OpenIntelWireless/IntelBluetoothFirmware, GPL-3.0); tidak ada kode dari proyek
itu yang disalin ke sini. Sisi Bluetooth `bluetoothd` ditelusuri sendiri;
`BTLEAdvFixup` dari [retropineaple/ForbiddenItlwm](https://github.com/retropineaple/ForbiddenItlwm)
disebut di dokumen sebagai prior art untuk lima site yang sama, dan temuan
Sequoia-nya dipakai untuk memastikan site itu memang ada — byte di repo ini
diturunkan dari biner target oleh `tools/btd_sites.py`.