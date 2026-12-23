# Kobo Sage port (Koboweread-Sage)

**English** | [简体中文](Sage移植.md)

This branch takes the Android 7 runtime for WeRead 1.9.7 from [lyoe/Koboweread-Colour](https://github.com/lyoe/Koboweread-Colour) (itself based on [scokyfei/Koboweread](https://github.com/scokyfei/Koboweread)) to the **Kobo Sage (N778)**. Sage port: Ckone-two.

This is an unofficial project, not affiliated with Tencent, Rakuten Kobo, Google or KOReader. It is shared once: issues with feedback are welcome, but replies and fixes are not promised.

## Scope

| | Kobo Sage |
|---|---|
| Model | N778 |
| SoC | Allwinner B300 (sun8iw15p1), 4 × Cortex-A7, 32-bit |
| Memory | The kernel uses 506 MB (`mem=506M`); after the e-ink reserve Android has about 340 MB |
| Kernel | 4.9.56 |
| Firmware verified | **4.38.23852** (other firmware has no matching kernel modules; the installer refuses it) |
| WeRead | e-ink edition 1.9.7 |
| Screen | 1440×1920, 300 DPI |

Used daily on one Sage for about three weeks: installation, login, reading, bookshelf sync, frontlight, sleep and wake, and the automatic Wi-Fi switching are verified.

## Differences from the Libra and how they are handled

| Part | On the Sage | Handling |
|---|---|---|
| binder | `CONFIG_ANDROID_BINDER_IPC` is off | The Colour fork's protocol-7 `binder32` source, built for 4.9.56 as `binder_linux.ko` |
| ashmem, zram | Built into the kernel | Used as they are; zram 96 MB by default |
| Module versions | `CONFIG_MODVERSIONS=y`, no module signing | Kobo's published Sage source ([kobolabs/b300-sage](https://github.com/kobolabs/b300-sage)) with the device's `/proc/config.gz`; the CRCs come from the compiled kernel objects, and `module_layout` must equal `0xa085e153` from Kobo's own `8821cs.ko`. See `src/kmod-sage/build.sh` |
| Display | Allwinner sunxi driver; the framebuffer itself is landscape 1920×1440, 8-bit grey; each process has a private buffer and cannot read what another drew | The bridge locks FBInk's rotation and uses REAGL; on exit it does not restore the screen, KOReader repaints all of it |
| Resolution | Native 1440×1920 | Native by default (`fast-v197/sage-native-enabled`), density 448 (`lcd-density` 224 × 2): text sizes close to a Kindle Oasis 3. Without the switch: 720×960 scaled ×2 |
| Touch | Elan, landscape coordinates, with a pen tool (BTN_TOOL_PEN) | X/Y swapped and mirrored; pen events with pressure are forwarded as a finger (fingers are sometimes reported as a pen) |
| Keys | Power 116, sleep cover 35 (KEY_H), page keys 193/194, all on `gpio-keys` | touch-forward finds devices by name, grabs gpio-keys and handles power and cover itself |
| Memory | Tight | Android's system processes and the helpers are kept away from lowmemorykiller (-800); the launcher gets a smaller ART heap; memory is released on return to KOReader |

## Added on the Sage

- **Sleep and wake**: a short power press or closing the cover sleeps at once; on battery, 3 minutes idle sleeps; waking returns to the page. A 1-second power press returns to KOReader.
- **Android closed after deep sleep**: after 8 minutes asleep (`fast-v197/sleep-close-minutes`) Android is closed in the background; on the next wake KOReader offers to reopen it.
- **Standby between page turns**: with the Wi-Fi off, the CPU goes to standby once a page is drawn; a key or touch wakes it in about 25 ms.
- **Wi-Fi by screen**: on a reading page, 60 s without network activity switches the Wi-Fi off (so standby can work); the bookshelf and the store switch it back on. A chapter that is not downloaded brings a prompt to turn the Wi-Fi on.
- **Real network state**: Android gets proper connectivity changes when the Wi-Fi goes and comes back, so WeRead resumes downloading by itself without a restart.
- **Control panel**: swipe down from the top: brightness, warmth, Wi-Fi, back to the bookshelf, back to KOReader, close Android.
- **Frontlight**: swipe along the right edge for brightness, the left edge for warmth; synced back to KOReader.
- **Low battery**: below 10 % it asks; at 3 % Android is closed so an empty battery cannot damage the image.
- **Eco mode**: full speed only while starting and opening books.
- **Offline start**: WeRead opens without Wi-Fi and reads downloaded books.
- **Time zone**: Android uses the Kobo's time zone.
- **Self-update blocked**: WeRead's update state is cleared before each start and its update check is rewritten in the process, so no "update now" prompt (versions after 1.9.7 are not ported).

## Default switches

The Sage package switches these on (all under `/mnt/onboard/.adds/kobo-weread-home/`; delete a file to switch it off, change a number to adjust it; it applies the next time WeRead opens, and upgrades keep what you changed):

| File | Default | What it does |
|---|---|---|
| `fast-v197/sage-native-enabled` | present | Native 1440×1920; without it, 720×960 scaled ×2 (less memory, softer text) |
| `fast-v197/zram-builtin-mb` | 128 | Compressed memory size (MB), needed in native mode |
| `fast-v197/eco-enabled`, `eco-cpus` | present, 4 | Eco mode: lower clock while reading, all four cores kept online |
| `fast-v197/idle-suspend-seconds` | 180 | Idle time on battery before sleep (60, 180, 300, 600, 900, 1800) |
| `fast-v197/standby-seconds` | 6 | Quiet seconds between page turns before standby (only with the Wi-Fi off); delete for no standby |
| `fast-v197/wifi-auto-off` | 60 | Seconds without network traffic on a reading page before the Wi-Fi goes off; delete to keep it on |
| `fast-v197/wifi-by-screen` | present | Switch the Wi-Fi off only on reading pages, back on at the bookshelf and in the store |
| `resident-v197/standby-reopen-disabled` | present | Do not reopen the display device after standby (reopening caused error 118 in testing) |
| `resident-v197/page-keys-swapped` | absent | Create it to swap the two page keys |
| `fast-v197/sleep-close-minutes` | absent (8) | Minutes of deep sleep before Android is closed (1–120, 0 = never) |

## Battery (for reference)

Measured on one Sage: reading with the Wi-Fi on all the time, about 20 % per hour; with page-turn standby and the automatic Wi-Fi off, about 7–8 % per hour. A night asleep with Android closed, about 2 %. All far above Kobo's own reader (1–2 % per hour).

## Building

```sh
KOBO_ACCEPT_ANDROID_SDK_LICENSE=1 sh bootstrap.sh
sh src/kmod-sage/build.sh                       # optional: rebuilds kernels/4.9.56/ (Linux hosts only, about 5 GB of work space)
KOBO_PROFILE=sage sh src/package/build-package.sh 1.9.7
```

The result is `releases/wereadkobo-1.9.7-DATE-local.zip`. Installation is as on the Libra, see [build-and-install.md](build-and-install.md): put `wereadkobo.koplugin` into KOReader's `plugins/`, put the official 1.9.7 APK into the same folder as `weread-1.9.7.apk`, and install from the KOReader menu. A Sage package installs only on a Sage, and a Libra package does not install on a Sage.

## Tips

- Connect the Wi-Fi in KOReader before the first start; after the first login let the bookshelf sync and the books download.
- To open from the Kobo home screen, install NickelMenu (see the README).
- **Do not update the Kobo firmware**: a new kernel needs new modules, and the installer then refuses to start.
- If WeRead shows "update now", do not tap it.
- Black screen or no response: first press the power key once; otherwise hold it to return to KOReader, choose "close Android" in the menu and open again.

## Known issues

- The store's Top200 page sometimes crashes (when memory runs short).
- The first pages after opening a book are sometimes slow, 0.4–5 s.
- The first connectivity broadcast after boot fails (the system has not finished booting); every Wi-Fi change after that is announced.
- Waking by opening the cover after an idle sleep (cover closed while already asleep) is not tested yet; closing the cover to sleep and opening it to wake works.
- Battery use is much higher than Kobo's own reader (see above).

## Test tools

- `src/sage-tools/sage-fbtest.c`: draws grey levels, thin lines and text to check the display orientation and the time each refresh mode takes.
- `src/sage-tools/sage-inputprobe.c`: lists the input devices, their ranges and keys.
