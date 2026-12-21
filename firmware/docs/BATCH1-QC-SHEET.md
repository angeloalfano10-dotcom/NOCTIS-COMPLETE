# NOCTIS Batch 1 — Per-Unit QC Checklist (Printable)

**Unit ID / MAC:** `________________` &nbsp;&nbsp; **Firmware VERSION:** `________` &nbsp;&nbsp; **Date:** `____-__-__` &nbsp;&nbsp; **Checked by:** `________`

> **Product promise:** *Never listening until you touch it* — Wake word is **OFF** (`CONFIG_WAKE_WORD_DISABLED=y`). Hold-to-ask / double-tap only. Sound + vibration wake (no sunrise light).

| # | Check | How to Test | Pass | Notes |
| --- | --- | --- | :---: | --- |
| **1** | **Case & Finish** | Inspect white marble-effect 3D-printed shell, bezel seam, USB-C port alignment, no sharp edges or wobble. | [ ] | |
| **2** | **Display & Sync** | Power on. Confirm 480×480 IPS panel has zero flicker, tearing, shift, or dead pixels (`DISPLAY_PCLK_HZ 12000000`, `pclk_active_neg=true`). Swipe pages smoothly. | [ ] | |
| **3** | **Speaker Output** | Trigger a chime / preview sound. Audio is clean, no clipping or rattle from the 2-pin speaker plug (H4). | [ ] | |
| **4** | **Vibration Motor** | Run motor test (PCA9536 `0x41` on v10 / GPIO19 on v9). Gentle, audible-free buzz on a flat table. | [ ] | |
| **5** | **Hold-to-Ask Voice** | Confirm **no wake word** triggers hands-free. Hold/double-tap face, ask a short question, verify reply plays cleanly and stops on release. | [ ] | |
| **6** | **Offline Alarm + RTC** | Set an alarm 2 min ahead, disconnect Wi-Fi (or reboot). Confirm PCF85063 RTC keeps time and alarm rings offline with volume floor + restore afterward. | [ ] | |
| **7** | **Snooze & Stop** | Tap **Snooze** → stops and waits 9 min. Hold/tap **Stop** → ends cleanly and restores previous volume. One-off alarm clears itself. | [ ] | |
| **8** | **Night Meter (Start/Stop)** | Start sleep tracking → verify only numeric room-sound slices are recorded (zero raw audio). Stop → verify clean state return. | [ ] | |
| **9** | **Wi-Fi Picker UX** | Open Wi-Fi menu. Confirm connected/saved badges display properly and a saved network reconnects without re-typing password. | [ ] | |
| **10** | **Clean Buyer Reset & Pairing QR** | Erase test Wi-Fi/test alarms/test calendar link from NVS. Reboot to clean welcome screen with fresh 6-digit pairing code. Box with quick-start card (no cable unless €5 add-on ordered). | [ ] | |

**Overall Verdict:** &nbsp; [ ] **PASS — Ready to box** &nbsp;&nbsp;&nbsp; [ ] **HOLD — Rework needed**
