# P34 hubs 17EF:1122 and 17EF:1121: expected USB traffic of `get-devices`, code reading only (rev 2)

Status: offline analysis, 2026-10-27, revision 2 (rev 1 is in commit `4ce36b463`). Nothing here was measured on 1122 or 1121. It authorises nothing: no run, no write, no hardware access. Basis: `plugins/genesys/fu-genesys-usbhub-device.c` (3794 lines), `fu-genesys-hubhid-device.c`, `genesys.quirk` and `fu-self-test.c` of this worktree, the Run #3 capture and log (`/home/gene/p34run/run1123-g2run3-20261022-181304/`, host only), `PLAN.md`, checker `g2-usbmon-check-v3.sh`.

## 0. Corrections to rev 1

1. Order of the codesign chain was wrong in rev 1. In the code the authenticate step (`c0 71`, two reads) comes BEFORE the switch-to-ISP request (`40 a1 0001`), and if authenticate fails no ISP_ENTER is sent at all. Rev 1 said the hub "would already have been sent `ISP_ENTER`" before the STOP; that is not what the code does on an authenticate failure.
2. Rev 1 said v2.1 matches hub requests "by name only". More exactly: v2.1 matched `bmRequestType_bRequest_wValue` in a stateless allow-list and did not check wIndex, wLength, order, counts of the status reads or completions. v3 checks all of these.
3. The Run #3 capture matches the plain chain exactly (see section 2); this was already true in rev 1 but is now checked with the real wLength values (`0502` len 1; `1d02`, `4b01`, `9001`, `ab01` len 2; `9f02` len 3).
4. The ab01 treatment changed (section 3): conditional, not "list it".

## 1. What is known per hub

| Item | 1123 (L3) | 1122 (L2) | 1121 (L1, anchor) |
| --- | --- | --- | --- |
| Quirk entry | flags `strict-project-check,require-hid-proxy,single-hid-proxy`, HID `4C42`, parent `0x1122` | same flags, HID `4C41`, parent `0x1121` | same flags, HID `F00F`, no parent check |
| sysfs / bus path (G1, Run #3 log) | `1-4.1.2` | `1-4.1` | `1-4` |
| bcdDevice | 88.17 | 87.16 | 86.24 |
| Setup traffic measured | yes, Run #3 | no | no |
| Tool strings (IC, bonding, tool-string version, vendor-support / codesign flag), flash chip | RDID replies `ffff`, `ff34`, `c811`, `c84012` (4th read named the chip); other items not recorded | string `0x86` measured twice on 87.16 (`codesign_check=0` unsupported, `hid_isp=1`); everything else unknown | unknown |
| HID model | `4c42` confirmed on the wire (validate_token pair) | `4c41` seen at OS level only | `f00f` is the P40 mapping, seen under L1 at OS level only |

## 2. Setup traffic the code produces

Neither P34 quirk entry sets `hid-transport`, so the hub is talked to on its own control pipe, as in Run #3. `hid-transport` together with codesign is unsupported in the code.

Request codes: VERIFY `0x71`, SWITCH `0x81`, READ `0x82`, WRITE `0x83`. When codesign applies (vendor-support string `0x86`, `codesign_check > UNSUPPORTED`, or the `has-public-key` flag) `req_switch / read / write` become `0xA1 / 0xA2 / 0xA3`. `authenticate()` fails with "not supported" if `req_switch` is still `0x81`.

Plain chain (what Run #3 showed):

| Step | Wire | v3 rule |
| --- | --- | --- |
| standard descriptor reads (validate_token string `0x80`, tool strings `0x81`..`0x83`, `0x86` / `0x8A`) | IN, standard | not judged |
| ISP_ENTER | `40 81 0001 0000 0000` once | exactly once, completion status 0 |
| flash status | `c0 82 0502 0000 0001` 1 to 5 times, until the reply is `00` | completion data `00` required before the first RDID read |
| flash ID | `c0 82 {1d02, 4b01, 9001, 9f02, ab01}` wIndex `0000`, wLength 2, 2, 2, 3, 2, in this order as a prefix, stopping at the first value the CFI table names | order, no repeat, no skip; a failed read aborts setup |
| HID | one validate_token SET_REPORT / GET_REPORT pair per claimed HID | as in v2.1 |

Codesign chain (from the code; NOT observed on any P34 hub):

| Step | Wire | v3 rule (`--profile codesign --max-key-reads N`) |
| --- | --- | --- |
| authenticate | `c0 71` pair BEFORE ISP_ENTER, wLength 1 each; wValue = (end << 8) or start, start 1..0x13, end start+1..0x14; first wIndex `0000`, second wIndex low byte `01`, same wValue; reply of the second must be `01`, else AUTH_FAILED and no ISP_ENTER | order, offsets, same wValue, reply `01` |
| ISP_ENTER | `40 a1 0001 0000 0000` | only after the completed pair |
| status / flash ID | `c0 a2 0502 ...`, then `c0 a2` RDID prefix as above | as the plain chain with `a2` |
| public-key reads | `c0 a2`, wValue = (page and 0xf) << 12, wIndex = address and 0xffff, chunked; count, address and length depend on the chip specification | NOT derived offline; only wValue low 12 bits 0, only after RDID, at most `--max-key-reads` (the Owner supplies N) |

`ISP_EXIT` exists in the plugin but is not part of the `get-devices` flow. After the call the hub is left in ISP mode, as after Run #3; that state was never measured.

## 3. The ab01 read (conditional)

`c0 82 ab01 0000 0002` is the fifth flash-ID candidate. In v3 it is STOP by default and is accepted only with `--allow-ab01`, only as the fifth read in order (after `1d02`, `4b01`, `9001`, `9f02`), only with exactly `bmRequestType c0`, `bRequest 82` (`a2` in the codesign profile), wValue `ab01`, wIndex `0000`, wLength 2, completion status 0 and 2 bytes; never as a blanket `0x82` allowance. It is not "side-effect free": SPI opcode 0xAB is also Release from Deep Power-Down, so a flash state side effect is not excluded; v3 prints a NOTE whenever it accepts it. The reference the Owner cited for this (GD25Q20C datasheet) was not verified by this analysis.

## 4. Where 1122 and 1121 can differ from 1123

1. Flash chip. Run #3 needed four RDID reads. A hub whose chip is only named at the fifth candidate sends `ab01` (section 3). A different chip may stop earlier. If no read names a chip, setup fails with "no CFI device found".
2. Codesign. 1122 measured on 2026-10-27 (receipt `g2-1122-desc-read-receipt-20261027.md`): `codesign_check=0` (unsupported) and `hid_isp=1` on 87.16, so the plain profile applies to 1122. Still unknown for 1121. If the vendor-support string reports codesign, the chain in section 2 applies, including the public-key flash reads whose parameters cannot be derived offline. With the plain profile v3 gives STOP on `c0 71` / `40 a1` / `c0 a2` / `40 a3`; with the codesign profile it needs the Owner-supplied N. If neither tool strings nor chip are confirmed before the run, Run #4 stays No-Go.
3. Order of devices. If a HID proxy were bound before the hub's setup, hub requests would travel as HID SET_REPORTs. v3 (like v2.1) STOPs on them. Run #3 showed the direct path for 1123.
4. Position in the chain. 1121 is the upstream hub of 1122, 1123 and (per G1) the HID `f00f` and other devices. The effect of ISP_ENTER on the root hub on everything below it is not measured; hence 1121 is last and still needs its own authorisation.
5. Parent check. 1122 requires parent 1121, 1123 requires 1122; 1121 has none. Whether resolving the parent sends traffic to the parent hub is unknown (the Run #3 capture was filtered to two devnums). Whole-bus capture (section 5) is what will show it.
6. HID identity. `4c41` and `f00f` have not been exercised by `fwupdtool`; the pair is identical in code for every HID, but length and model have only been seen for `4c42`.

## 5. Whole-bus classification (v3 `--whole-bus --known N,...`)

The Run #3 capture was filtered to the hub and HID devnums, so foreign traffic was not judged. For a future capture of the whole bus v3 classifies every other devnum on the watched bus: `--known` devnums (expected other devices), devnum 0 (enumeration), and unmapped devnums. A vendor request to any of them is STOP; unmapped devnums or devnum 0 traffic make the result INCONCLUSIVE (mapping incomplete, or a device was re-enumerated). INFO counts are printed. The Hub / HID / Parent / devnum mapping must come from sysfs at run time and be stored with the capture. Without `--whole-bus` other devnums are ignored as in v2.1. Against the real Run #3 capture the flag reports 0 foreign URBs because that capture contains none; the flag is therefore tested on synthetic captures only.

## 6. Limits that remain

- usbmon text shows at most 32 data bytes per URB, so only 32 of the 64 HID report bytes are seen; no claim of 64 verified bytes.
- The capture has no VID/PID; devnum to hub mapping comes from sysfs.
- The v2.1 and v3 replays are post-hoc rules chosen after seeing Run #3; the original Run #3 verdict stays STOP (HID validate_token SET_REPORT, `verdict.txt` sha256 `ba950d91...169ba`). The checker cannot block a command while the tool runs.
- ISP state after the call and the effect of a power cycle on it are unmeasured on every hub.
- No firmware update has been verified on any hub; nothing here claims one.

## 7. Inputs the Owner or customer can supply without hardware access

- Tool-string versions, IC types and codesign flags of 1122 and 1121 (they decide section 4, items 1 and 2), and N for `--max-key-reads` if codesign applies.
- The flash chip fitted to each hub.
- Whether the dock tolerates ISP_ENTER on the root hub while the other hubs stay powered.

Cannot claim: that any 1122 or 1121 setup succeeds, that the expected set is complete for them, or that a power cycle restores the ISP state on those hubs.
