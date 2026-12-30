# iOS 26.7.5 on iPhone 7 and 7 Plus

A port of iOS 26 to the iPhone 7 and iPhone 7 Plus (A10). Apple never shipped iOS 26 for this hardware; this brings it up from the iPadOS 26 firmware of the iPad Pro A12X, converted for the A10, with a tvOS 26 kernel from the Apple TV 4K (closest chip family), the iPhone-only files of the iPhone SE 2's iOS 26, and this iPhone's own drivers and hardware files from iOS 15.

![iPhone 7 and 7 Plus with iOS 26 home screen](.photos/IMG_5283.jpg) ![iPhone 7 and 7 Plus with iOS 26 "about" page](.photos/IMG_5284.jpg)

## Supported devices

| Model     | Board | Name                                | Status |
|-----------|-------|-------------------------------------|--------|
| iPhone9,3 | D101  | iPhone 7 (GSM, Intel modem)         | tested |
| iPhone9,2 | D11   | iPhone 7 Plus (CDMA, Qualcomm modem) | tested |
| iPhone9,1 | D10   | iPhone 7 (CDMA, Qualcomm modem)     | untested |
| iPhone9,4 | D111  | iPhone 7 Plus (GSM, Intel modem)    | tested |

## What you need

- The iPhone on **iOS 15.8.8** (build `19H422`), set up and **activated**, with **no passcode and no Touch ID** while installing. An iPhone that already runs iOS 18 or 26 from these scripts works too: that system is replaced.
- About 20 GB free on the iPhone. With 13 GB it still works if you let it remove iOS 15 first.
- A Mac with **macOS 12 or newer** (Intel, or Apple Silicon with Rosetta), a Lightning cable.
- About 30 GB free on the Mac for the first install (Apple's firmware is downloaded once; about 15 GB is kept in `deps/`).
- **A backup.** iOS 26 upgrades your data on its first boot, and going back to iOS 15 means a restore.

## Usage

Double-click `run.tool`¹ and follow the prompts. The first run downloads what it needs from Apple and from the jailbreak tools' release pages (iPadOS 26.7.5 for the iPad Pro A12X: about 9.5 GB; the iPhone SE 2's system image: 7.3 GB; this iPhone's iOS 15.8.8 system image: about 5 GB; small parts of iPadOS 17.7 and 18.7.13; SSHRD_Script, palera1n), boots an SSH ramdisk, builds iOS 26 for your iPhone on the Mac and installs it next to iOS 15. iOS 15 is turned off only when everything has been copied and read back correctly, and the script then asks whether to remove it completely (frees about 7 GB).

If the iPhone comes straight from iOS 15, one extra boot follows: Apple's own update tool splits the data volume in two, as iOS 17 and later need it.

The port is tethered: to start iOS 26, put the iPhone in DFU mode and run `run.tool` again (answer yes to "boot an already installed iPhone"). Keep the folder: it holds your iPhone's boot files (`boot_<ECID>/`).

If you also have the iPad Pro 2 port, `DEPS_FROM="<its deps folder>" ./run.tool` copies its iPadOS 26.7.5 images instead of downloading them again. `VERBOSE=1 ./run.tool` shows text instead of the Apple logo while starting.

¹ If Gatekeeper blocks it, `cd` to the folder and type `./run.tool`, or run `xattr -cr <the folder>` first.

## What works

Display, touch, home button, haptics, sound, Wi‑Fi, Bluetooth, cameras, compass, calls, text messages and mobile data (4G), App Store, wallpapers, Wallet and the other iPhone apps.

Known limits:

- The boot is tethered (a Mac is needed at every start).
- iOS 26 is heavy for this iPhone: it is slower than iOS 15 and gets warm, most of all in the first hours.
- No calls over 4G (VoLTE): calls need a 3G or 2G network.
- GPS: does not work on the Intel modem models; not confirmed yet on the Qualcomm ones.
- No Apple Watch pairing and no CarPlay.
- Once after each start, the lock screen wallpaper can take a while to appear.

## How it is built

None of Apple's system files are shipped whole. `artifacts/patchset/` holds the differences between Apple's files and this port's, plus the port's own small files. `manifest.tsv` lists the changes to Apple's iPadOS 26.7.5 images (the conversion for the older chip and the shared library patches); `files.tsv` lists every file laid over them for each model, with where it comes from. Both hold the SHA‑256 of every result. The script applies them to what it downloads, with macOS's own `bspatch`, and checks every file on the Mac and again on the iPhone.

```
run/
  run.tool                      the whole install/boot script
  artifacts/
    kernelcache_intel.im4p      tvOS 26.6.1 Apple TV 4K kernel + the iPhone 7's drivers (pre-built), for Intel modems
    kernelcache_qualcomm.bsdiff the same for Qualcomm modems, as a patch on the Intel one
    AVE.im4p                    tvOS 26.6.1 video encoder firmware
    devicetree/                 this iPhone's hardware description with what iOS 26 adds, one per model
    palera1n/                   palera1n's ramdisk, binpack and KPF with this port's fixes
    patchset/                   manifest.tsv, files.tsv, payload/ (patches): the system changes
    split/                      what the data split boots: the iOS 18 port's device trees and KPF, and its kernels as patches on Apple's iPadOS 18.7.13 kernel for the iPad 7
    tools/                      iBootpatch2 (with the SSV-check patch), openra1n, pongoterm, aeadec, gaster, lzvn, hfsplus
    SHA256SUMS                  checked at every start
  src/                          sources: aeadec, the data split tool, the patch set tools, the port's own libraries and home button driver
  deps/                         downloads (created on first run)
  boot_<ECID>/                  your iPhone's boot files (created on install)
```

## Credits

- [asdfugil (Nick Chan)](https://github.com/asdfugil): original iPad 6 iPadOS 18 install guide and tooling (`openra1n`, `iBootpatch2`, etc.)
- [verygenericname (Nathan)](https://github.com/verygenericname): [`SSHRD_Script`](https://github.com/verygenericname/SSHRD_Script)
- [palera1n Team](https://palera.in), [checkra1n Team](https://checkra.in): palera1n, pongoOS, pongoterm, KPF, etc.
- [turdus merula Team](https://sep.lol): `sep_racer`
- [crystall1nedev (Aeva Isabella Luna)](https://github.com/crystall1nedev): [SSV fork of iBootpatch2](https://github.com/crystall1nedev/ipad6-ipados18/tree/ssv-patch)
- [blacktop](https://github.com/blacktop): [ipsw](https://github.com/blacktop/ipsw), for Apple Encrypted Archives
- **Colin Percival**: the bsdiff format
