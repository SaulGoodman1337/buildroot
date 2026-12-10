# aaw1-cs317-mainline: AAWireless 1 (CS317) mit Linux 7.3.8

Testvariante des Dongle-Images mit dem Mainline-Kernel 7.3.8 statt des
Rockchip-BSP-Kernels 4.19 (cpebit/kernel). Nur Dev-Kanal, nur zum Testen.
Produktion bleibt `aaw1-cs317` (4.19).

Bau: `./docker-dev.sh aaw1-cs317-mainline` (bzw. in GitHub Actions über
`build-dongle-mainline.yml` im Repo DelphiMIB2_AppConnectPlus).

## Was gleich bleibt

`external/scripts/defconfig_merger.sh` legt bei `<board>-mainline` die
komplette `aaw1-cs317_defconfig` vor `aaw1-cs317-mainline_defconfig`. Damit
sind Pakete, Overlays, U-Boot (cpebit c87f1c8, unverändert), Partitionierung,
`sw-description` (hardware `aaw1-cs317 1.0`) und der A/B-Rückfall
(`/usr/sbin/ab-boot`) identisch. Eine `.swu` der einen Variante lässt sich
über die andere installieren, in beide Richtungen. swupdate schreibt immer
nur den inaktiven Root-Slot, U-Boot und seine Umgebung werden nie berührt.

## Was anders ist

| Teil | BSP 4.19 | Mainline 7.3.8 |
|---|---|---|
| Kernel | cpebit/kernel f7f6605, XZ | kernel.org 7.3.8 Tarball (sha256 in `patches/linux/linux.hash`), LZ4 |
| DTB | `rv1109-cs317.dts` aus dem BSP | eigenes `rockchip/rv1109-cs317.dts` (Patch 0016), gleicher Dateiname in `/boot` |
| WLAN | bcmdhd fest eingebaut, `/system/etc/firmware/fw_bcm43455c0_ag*.bin` | brcmfmac als Modul, Cypress `cyfmac43455-sdio.bin` + `.clm_blob` (linux-firmware), NVRAM `nvram_ap6255.txt` wie bisher |
| BT | `brcm_patchram_plus` lädt `ap6255.hcd` über `/dev/ttyS0` | `hci_uart`/`hci_bcm` (serdev) lädt `brcm/BCM4345C0.hcd` (Link auf `ap6255.hcd`) |
| Ländercode | `config.txt` ccode=US regrev=0 (bcmdhd) | DTS `brcm,ccode-map` US/DE/00 -> US rev 0 |
| SDIO-Idle | `bcmdhd.dhd_idletime=0` (boot.cmd) | `brcmfmac idletime=0` (Patch 0014, S10brcm_patchram) |
| BD-Adresse | `--bd_addr` aus `ethaddr` | `hci_uart bcm_bdaddr=` aus `ethaddr` (Patch 0015), gleiche Adresse -> Kopplungen bleiben |
| Root-Warten | `rootwait` | `rootwait=15` (danach Panic -> Reset nach 5 s) |

## Patches (`patches/linux/`)

| Nr. | Herkunft | Inhalt |
|---|---|---|
| 0001-0007 | OpenWrt `target/linux/rockchip/patches-6.18` 170-01..07 (openwrt a16b5d8) | USB: inno-usb2-PHY für RV1126, DWC3-Binding, USB-Knoten und PD_USB im rv1126.dtsi. In 0003 fehlt der yaml-Hunk zu clock-names (7.3 erlaubt phyclk+pclk schon) |
| 0008-0011 | OpenWrt 171-01..04 | TSADC/Thermal für RV1126 (Temperatur, Notabschaltung, CPU-Drosselung) |
| 0012 | OpenWrt 174-01 | cpufreq-dt-platdev: RV1126 in die Allowlist |
| 0013 | eigen | clk-rv1126: `CLK_32K_IOE` (32-kHz-Ausgangsmux in PMUGRF_SOC_CON0 Bit 0). Liefert den LPO-Takt an das AP6255 (WLAN und BT laufen ohne LPO nicht) |
| 0014 | eigen | brcmfmac: Modulparameter `idletime` (Wert 0 = SDIO-Bus nie schlafen legen, wie `dhd_idletime=0`) |
| 0015 | eigen | hci_bcm: Modulparameter `bcm_bdaddr` (öffentliche BD-Adresse setzen, das AP6255 hat keine eigene) |
| 0016 | eigen | Board-DTS `rv1109-cs317.dts`, GPIOs aus dem BSP-DTB übernommen |

Bewusst nicht enthalten: OpenWrt-RNG (179-08/09, braucht Krypto-PD/Clock-Patches),
OTP (188), NPU, ISP, Kamera, Display, Audio.

### DTS-Eckpunkte (0016)

- CPU-OPPs 408-1008 MHz @ 725 mV, 1200-1512 MHz @ 800 mV (entspricht dem
  bewährten uv800-Stand), **alle mit Maximum 950000 µV**. `vdd_arm` ist ein
  pwm-regulator (pwm0, invertiert, 650-950 mV, Dauermodus). min/max des
  Reglers nie ändern, das verschiebt die PWM-Spannungsabbildung.
- SDIO 4 Bit, `max-frequency = 200000000`, `sd-uhs-sdr104`. Ob 200 MHz
  wirklich laufen, zeigt erst das Gerät (`/sys/kernel/debug/mmc1/ios`, bootdiag).
- eMMC HS200 8 Bit, wie im BSP ohne vqmmc/vmmc.
- `ramoops` bei 0x8000000 (1 MiB) mit identischem Layout wie im BSP: die
  Logs eines fehlgeschlagenen Starts sind nach dem Rückfall auch unter 4.19 lesbar.
- LEDs: grün an + blau als Heartbeat = Mainline-Kernel läuft (Kernel-Vorgabe); rot = ab-boot-Fehler.
  Ab ML-2 zeigt `S00ml-diag` im Userspace Blinkcodes auf Blau, solange etwas fehlt: langsam 1 s =
  WLAN (wlan0 oder Hotspot), schnell 5/s = USB-Gadget, kurzer Blitz alle 2 s = Bluetooth, aus (nur
  grün) = aa-proxy-rs läuft nicht. Ist alles da, übernimmt aa-proxy-rs (grün blinkend = wartet aufs
  Handy, blau an = verbunden). Jeder Stufenwechsel steht als `cs317-ml:` im Kernel-Log.

## Kernel-Konfiguration

`kernel.config` ist kein Hand-Edit, sondern erzeugt:

```
make ARCH=arm allnoconfig
scripts/kconfig/merge_config.sh -m .config board/aaw1-cs317-mainline/kernel.fragment.src
make ARCH=arm olddefconfig
make ARCH=arm savedefconfig   # -> defconfig = kernel.config
```

Änderungen immer in `kernel.fragment.src` machen und `kernel.config` neu
erzeugen. Buildroot legt zusätzlich `board/aaw-common/kernel.config.part`
darüber (`CONFIG_CMDLINE` mit `init=/etc/overlay_init`, `CMDLINE_EXTEND` ist
in kernel.config gesetzt; die Android-Symbole `USB_CONFIGFS_F_ACC` und
`USB_CONFIGFS_UEVENT` gibt es in Mainline nicht und werden ignoriert, aa-proxy-rs
braucht sie nicht mehr, es nutzt FunctionFS).

Grundsätze: PREEMPT (voll präemptiv), HZ 1000, NO_HZ_IDLE, cpuidle aus,
cpufreq Governor performance, MAC80211 aus (brcmfmac ist FullMAC), USB-Host
aus, nur DWC3-Gadget, keine Debug-Infos, kein Thumb-2-Kernel.

**PREEMPT_RT**: `kernel-rt.fragment` (`CONFIG_PREEMPT_RT=y`) ist für ARM32 in
7.3 verfügbar und baut. Der Workflow hängt es mit `rt=ja` an. Erwarteter
Nutzen gering (Latenz entsteht auf Luftstrecke und im Telefon), daher als A/B-Test.

## Rückfall und Diagnose ohne UART

1. Kernel-Panic oder Oops -> `panic=5` -> Reset. Kein Root-Gerät -> `rootwait=15` -> Panic -> Reset.
2. U-Boot zählt Resets nur bei `upgrade_available=1` (nach swupdate gesetzt),
   nach `bootlimit` (3) Fehlstarts bootet `altbootcmd` den alten Slot.
3. Kommt Userspace hoch, entscheidet `/usr/sbin/ab-boot` (S01): bestätigt nur,
   wenn aa-proxy-rs stabil läuft, `/version` antwortet **und** die
   Zusatzprüfung `/usr/libexec/ab-boot-check` grün ist (AP oben laut
   `/run/ap-ready`, UDC vorhanden, `hci0` vorhanden **und** aa-proxy-rs hat den Bluetooth-Adapter
   geöffnet, Logzeile „Opened bluetooth adapter“). Letzteres seit ML-2: ML-1 blieb mit der
   Kernel-LED-Vorgabe stehen, aa-proxy-rs beantwortet `/version` schon vor dem BT-Setup. Sonst nach 90 s
   `reboot -f`. Ohne diese Prüfung würde ein Slot mit totem WLAN bestätigt
   und der Dongle wäre ohne Kabel nicht mehr per WLAN flashbar.
4. Vor dem Neustart schreibt `/usr/libexec/ab-boot-fail` den Grund, cmdline,
   Module, cpufreq, `mmc1/ios`, `regulator_summary`, logread- und dmesg-Auszug
   nach `/dev/pmsg0` (pstore im RAM, übersteht den Warmstart).
5. Ohne `quiet` (ab ML-2) landet das ganze Kernel-Log im ramoops-Konsolenpuffer.
   Der nächste Start (egal welcher Kernel) holt pstore per `S02pstore` nach
   `/var/log/aa-proxy-pstore.log` (RAM). Das landet im Log-Download der App
   (`/download`). Dafür wird nichts auf die eMMC geschrieben (das eMMC-Log
   kommt zusätzlich hinzu, siehe unten).

### Debug-Log auf der eMMC (ab ML-2, Daniel 10.12.2026)

Daniel: „Bau ein Kernel 7er Image was sein Log mit allen drum und dran im emmc
schreibt. Das holen wir uns nach dem a/b Switch und debuggen." Nur dieses
Testkernel-Image schreibt auf die eMMC, die 4.19-Images bleiben RAM-only.

- `S00ml-debuglog` (erstes Init-Skript) legt pro Start `/data/ml-debug/boot-<n>/`
  an (userdata-Partition, beide Slots sehen sie; die letzten 6 Starts bleiben):
  `info.txt` (cmdline, Image, U-Boot-Env Slot/Probestart/Zähler), `kmsg.log`
  (Kernel-Log ab der ersten Zeile, `/dev/kmsg` live mitgelesen, `log_buf_len=1M`),
  Kopien von `messages`, `aa-proxy-rs.log`, `bootdiag.init` (bei Änderung),
  `snap-<s>.txt` (Systemzustand nach 10/20/30/45/60/90/120/180/300/600 s:
  ab.json, Env, ps, Module, Netz, UDC, hci0/hciconfig/btmgmt, serdev und
  UART-Zähler, Interrupts, mmc ios, SDIO-Funktionen, Takte, Regler, GPIO,
  devices_deferred, Ende des Proxy-Logs) und `snap-last.txt`.
  `sync` nach jedem Durchlauf (1 s in den ersten 3 min, dann 5 s), Ende nach
  900 s. `ab-boot-fail` schreibt vor dem Neustart `snap-fail.txt` und synct.
- Mehr Kernel-Ausgaben: `loglevel=8 initcall_debug log_buf_len=1M` (boot.cmd),
  `CONFIG_DYNAMIC_DEBUG=y` + `CONFIG_BRCMDBG=y`; S10 lädt brcmfmac mit
  `debug=0x4` (INFO) und dyndbg für `__brcmf_dbg`, btbcm und `hci_bcm.c` mit dyndbg
  (Chip-ID, Firmware-Download, Baudratenwechsel, BD-Adresse).
  Einstellungen in `/etc/default/ml-debug` (`ML_LOG=0` schaltet das eMMC-Log ab).
- Auslesen unter 4.19: `S00ml-debuglog` kopiert `/usr/share/ml-debug/S03ml-import`
  nach `/etc/init.d/`. `/etc` ist ein Overlay mit Upper-Dir `/data/etc`, also
  läuft das Skript nach dem A/B-Rückfall auch im 4.19-Image. Es kopiert die
  letzten 4 ML-Starts nach `/var/log/aa-proxy-ml-boot<n>.log` und
  `/data/ab-history.log` nach `/var/log/aa-proxy-ab-history.log` (RAM). Der
  Log-Download von aa-proxy-rs (`/download`, Glob `/var/log/aa-proxy-*log`)
  enthält sie: App „Logs herunterladen“ oder Browser `http://10.0.0.1/download`.
  Löscht man `/data/ml-debug`, entfernt sich `S03ml-import` beim nächsten Start selbst.
- Host-Test: `sh tests/ml-debuglog-test.sh` (busybox sh und dash).

Ein Hänger ohne Panic vor dem Userspace (z. B. falsche Spannung) wird nicht
automatisch erkannt: dann Dongle ab- und anstecken, nach 4 Starts greift der
Rückfall. Notfalls Maskrom über USB (rkdeveloptool) mit dem Factory-Image.

## Test auf dem Gerät

1. `.swu` über die Upload-Seite (`http://10.0.0.1:8080`) oder die App flashen.
2. LEDs: grün + blau blinkend = Mainline läuft. Rot = ab-boot hat abgebrochen.
3. Wenn AA verbindet: in der App bootdiag/sysinfo lesen; `/etc/cs317-kernel`
   sagt `mainline 7.3.8`. Prüfen: `iw dev wlan0 info` (Kanal, 80 MHz?),
   `/sys/kernel/debug/mmc1/ios` (Takt), cpufreq 1512 MHz,
   `/sys/class/thermal/thermal_zone0/temp`.
4. Zurück zu 4.19: normale Dongle-Release-`.swu` flashen.
