# F11 step 1: what changed in the 1123 flash above 0x10000 at C05 (offline analysis)

Scope: offline comparison of recorded 1123 flash dumps and recorded USB (usbmon) command streams. Nothing here touched hardware.
Result in one line: the change is real, confined to the region above bank2 (0x10000-0x3ffff), done by the hub and not by any host
command, and its cause is NOT proven. A dangerous change cannot be fully excluded, so F11a is a conditional GO only (see the end).

## 1. Dumps and regions

Flash is 262144 bytes (GL3523, Flash ID c8 40 12). Regions used below:

| Region | Range | Size |
| --- | --- | --- |
| bank1 | 0x0000-0x7bff | 31744 (image size) |
| gap | 0x7c00-0x7fff | 1024 |
| bank2 | 0x8000-0xffff | 32768 (image 31744 at 0x8000) |
| upper | 0x10000-0x3ffff | 196608 |

Dumps (all read-only fwupdtool firmware-dump runs; sha256 prefix in brackets):

- Dump #1 `flash-1123-full-262144.bin` [e2e48fc7] and Dump #2: before any write.
- postC05 (after the first fwupdtool write of the 88.10 image): bank1 = 88.10.
- postC05b (after restoring 88.17): [8c44d6b1]; postF04 and postF10 have the identical sha256.

## 2. Measured differences (bytes that differ, `cmp -l`)

| Compared | bank1 | gap | bank2 | upper |
| --- | --- | --- | --- | --- |
| Dump #1 vs Dump #2 | 0 | 0 | 0 | 0 |
| Dump #1 / #2 vs postC05 | 23338 | 0 | 0 | 57230 |
| Dump #1 / #2 vs postC05b, postF04, postF10 | 0 | 0 | 0 | 57230 |
| postC05 vs postC05b / postF04 / postF10 | 23338 | 0 | 0 | 0 |
| postC05b vs postF04 vs postF10 | 0 | 0 | 0 | 0 |

Reading: the upper region changed once, between Dump #2 and postC05, and never again. The bank1 difference of 23338 bytes is the
88.10 image against 88.17 and was reverted by C05b. Bank2 and the gap never changed.

## 3. What the original upper region held, and what it holds now

- Original (Dump #1/#2): the 0x10000 slot is an exact copy of bank1 (88.17) and the 0x18000 slot is an exact copy of bank2
  (bank1 and bank2 differ by 34 bytes). The generic USB serial string `BCDEFGHI` sits at 0x30000.
- After C05 (and unchanged since): everything in 0x10000-0x3ffff is 0xFF except the string `BCDEFGHI`, now at 0x20000
  (content that was above 0x10000 appears moved down by 0x10000).
- Re-measured on the dump files: non-FF bytes in 0x10000-0x3ffff: 57222 in Dump #1 (28607 in the 0x10000-0x17fff slot, 28607 in the
  0x18000-0x1ffff slot, 8 in the string), 8 after C05 (the string only). 57230 differing bytes = 57222 erased + 8 at 0x20000 now
  set where Dump #1 had FF.

Affected addresses: the two image-copy slots at 0x10000 and 0x18000 (erased, content = bank1 / bank2 copies) and the 8-byte string,
which moved from 0x30000 to 0x20000 (relocated, not lost).

## 4. Did the host command anything at or above 0x10000?

No. The HID command streams (usbmon, SET_REPORT heads) of W1, C05, C05b, F04 and F10 are byte-identical in structure:

- 8 erase commands `4083 0120 s0 01 0000`, s = 0..7 (bank1 sectors, 0x0-0x7fff),
- 1 write command `4083 0000 0000 007c` (31744 bytes),
- 3 ISP_ENTER (5 in F10, which also enumerated through the daemon), 1 reset, no ISP_EXIT, no other 4083 command.

The same stream produced the upper-region change at C05 and no change at C05b, F04 or F10. So the change is not caused by the bytes the
host sent. It follows the first write that changes the image version.

## 5. Same pattern on the other hubs

- 1122: at C06 (first image-changing write) 57358 non-FF bytes of the upper region were erased; none afterwards.
- 1121: at W3 the non-FF counts of the recorded dumps went 64604 -> 24329 and 24337 -> 8 (numbers as recorded in the W3 evidence;
  not re-derived here).

In all three cases: only at the first image-changing write, never on same-version writes, never again afterwards.

## 6. Hypotheses and status

| Hypothesis | Status |
| --- | --- |
| H1: a host read or write command is mapped by the hub onto the upper region | Refuted by section 4 (no such command exists in the stream). |
| H2: the hub firmware invalidates or erases its own mirror/recovery copy (and moves the serial string) when bank1 changes version | Consistent with sections 2 to 5; NOT proven. |
| H3: a plain flash-controller side effect of bank erase | Not excluded; no evidence either way. |

Unknown: what the mirror is for (possibly a recovery copy used by the boot code), and which bank the hub actually boots. C05 showed bcdDevice 8810
after the bank1 write, which suggests bank1.

## 7. Functional evidence since the change

After C05 the hub enumerated normally across cold power cycles, identified correctly (17ef:1123, HID 4c42), accepted the C05b
restore, and accepted the later same-version write through the daemon (F10); the dumps after C05b are identical. No functional loss
was observed. This does not show that the erased mirror was unneeded.

## 8. Consequence for F11a

- The upper region is already blank in the F11a start state, so F11a cannot erase it again; the F11a script treats ANY change
  outside bank1 (gap, bank2, upper) as FAIL.
- A first-cross-version-write side effect can not be ruled out on hub-side logic that was not seen. Remaining unexplained risk: the
  mirror may have been a recovery copy; its loss is already accepted history, but no recovery path from a non-enumerating hub is verified.
- Conclusion for the GO/NO-GO: the difference is analysed as far as the evidence allows; the dangerous-change question is
  open, not answered. F11a is therefore only a conditional GO that needs the owner to accept this risk in writing.

## 9. Note on the F11a script

`g2-f11a-daemon-downgrade-1123.sh` checks the daemon's view after the write (plan step R3) inside the same private daemon run, before the cold
cycle, not with a fresh daemon. Its real mode has only been checked by syntax, `--preflight-only`, preflight mutations and the offline fake-device
analogue `g2-f11-offline.sh` (runs/f11-offline-20261030-113116, PASS); it has never run against the dock.
