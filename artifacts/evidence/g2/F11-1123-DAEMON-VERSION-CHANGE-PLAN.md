# F11 (proposal): one real version change of hub 1123 through the daemon and the test remote

Status: PLAN ONLY. Not run. Not authorised. Nothing here lets the agent touch hardware; each run below needs the owner's
written one-run authorisation in the session and the typed token of its script.

## 1. What it adds

F04/F05/F06/F10 were same-version daemon installs. C05/C05b (1123), C06/C06b (1122) did change versions, but with
`fwupdtool local-install`, not through the daemon and not from a remote. F09 mapped the right releases to the right hubs
and showed on a fake device that the daemon downloads, verifies and installs from the signed test remote (C5). This run
joins the two on a real hub: `signed remote -> download -> daemon install -> real version change -> restart -> new
version`, in both directions.

## 2. Why 1123, why this shape (lowest risk first)

- 1123 is the leaf (reset footprint 3 nodes; 1122 = 6, 1121 = 11).
- Both banks hold 88.17 (equal banks). The equal-bank dual-image flow writes bank 1 only (8 sector erases 0x0-0x7fff,
  blank check, write, read-back, one reset), as in C05. Bank 2 stays 88.17 in both steps.
- The hub is at the newest version, so the first real change is a downgrade to 88.10, the second is the upgrade back to
  88.17 (the original version). The restore step is the same engine path as C05b, which passed.
- Two separate runs, F11a (downgrade) and F11b (restore), each with its own authorisation. F11b does not start unless
  F11a reached its gates and the owner says go.
- No new image, no new key: the signed 88.10 and 88.17 test CABs from `bundle-f10-20261029/cabs/`
  (`p34-L3-1123-88.10.cab` sha256 `2a34eb23...`, `p34-L3-1123-88.17.cab` sha256 `f20785c7...`), already checked
  against the F09 metadata (D4).
- The private daemon uses the 1123-only quirk dir `quirks-f10-1123`. 1121 and 1122 are not claimed by the plugin and
  cannot be written in these runs.

## 3. Start state (from the recorded evidence; re-read before the run)

- 1123 `1-4.1.2` `bcdDevice` 8817; HID `1-4.1.2.4` (4C42).
- Flash start state `/home/gene/p34-payloads/dump1123/flash-1123-postC05b-full-262144.bin`, sha256 `8c44d6b1...afe2`
  (the F10 start state; F10 left the flash unchanged). Bank 1 = bank 2 = 88.17.
- 88.10 vendor image `/home/gene/p34-payloads/Hub/HubFW/GL3523-OTY50__LNV_P34WD-40_L3_FW8810.bin` (31744 bytes).
  88.17 image `/home/gene/p34-payloads/dump1123/L3_dev1123_bank1_FW8817.bin`.
- Remote `p34-test` with the signed metadata of run `f09-20261030-093432` (`hw-metadata`), CABs served from
  `http://127.0.0.1:18091/`.

## 4. Prerequisites (offline, before any authorisation)

1. P1 offline fake-device run: from 1.2.3 downgrade to 1.2.1 through the remote (`fwupdmgr downgrade` or the exact
   command chosen), then update back to 1.2.3. Confirms the command, the flags it sets (ALLOW_OLDER), and that the
   metadata rollback protection does not block a downgrade of the device. Extends F09 C5; container, no USB.
2. P2 one new owner-run script derived from `g2-f10-daemon-install-1123.sh` by the recipe in the skill
   (`.github/skills/p34-hub-verification/SKILL.md`, "Deriving a new run"). Changes beyond the sed list:
   - start the local HTTP server (bind 127.0.0.1:18091, serve only the 1123 CABs) and stop it at the end;
   - add the remote (`refresh --force` of the exact F09 files) and the device-id lookup before the write;
   - exactly one write command per script; F11a: downgrade to 88.10, F11b: update to 88.17;
   - expected post state: F11a bank 1 head = 88.10 image, F11b bank 1 head = 88.17 image, bank 2 (0x8000-0xffff) equal
     to the start dump in both; the whole-flash comparison is information only (C05 showed upper-page differences);
   - one-run marker, lock and POST-must-not-exist for each of F11a and F11b.
   `bash -n`, a diff against the parent script, a leftover-token grep and `--preflight-only` (reads only) before handing
   over. The agent does not start the real mode.
3. P3 owner side: an off-host copy of the start-state dump (`BACKUPCOPIED`), the restore CAB and its sha256, a
   cold power cycle of the dock on hand, host fwupd masked, tmux.

## 5. F11a: downgrade 88.17 to 88.10

Sequence in the script: preflight (checksums, quirk dir exactly the 1123 and 4C42 entries, `OnlyTrusted`, test cert, start
dump holds 88.17 in both banks, topology equals baseline) -> prompts (BACKUPCOPIED, POWERCYCLED,
`WRITE-1123-F11A`) -> usbmon -> private daemon -> refresh the test remote -> ONE downgrade of the 1123 device id to
88.10 -> health gate -> COLDCYCLED -> baseline re-check -> ONE read-only flash dump -> verdict.

PASS requires all of:

- the command exits 0 and the daemon log names remote `p34-test` and the 88.10 release (not a local file install);
- download checksum and CAB trust checks passed (log), no `--force`, no `--disable-ssl-strict`;
- usbmon: 8 sector erases + 1 write HID head for the 1123 only, at least one reset, no ISP_EXIT, no HID erase/write for
  any other node;
- R1 reconnect (3 nodes, topology equals baseline in 3 reads), R2 `bcdDevice` = 8810, R3 a fresh daemon run
  reads 88.10 and offers 88.17 as the upgrade (this is the remote's upgrade offer on a real hub), R4 1122 and 1121
  `bcdDevice` unchanged, R5 post-dump: bank 1 head equals the 88.10 image, bank 2 equals the start dump.

## 6. F11b: restore 88.10 to 88.17

Same script shape, start state = the F11a post dump, one `fwupdmgr update` (or the command fixed in P1) of the 1123
device id to 88.17. PASS: the same checks mirrored; bank 1 head equals the 88.17 image, bank 2 equals the start dump,
`bcdDevice` = 8817, no further upgrade offered, flash equals the F10 start state in the written range.

## 7. Stop conditions and recovery

Stop at the first: a check above failed or cannot be evaluated; non-zero exit or timeout; any HID write to a node other
than 1123; a topology change after the footprint returned; the owner types anything but the token. No retry, no second
write, no automatic follow-up. Then:

| Situation | What it means | Action |
| --- | --- | --- |
| Refused or failed before any erase (download, trust, device not found) | hub unchanged | keep the output dir, analyse offline; no power cycle needed |
| Hub returns and reports 88.10 but the command or gates failed | state known: bank 1 = 88.10 | owner decides: run F11b, or the engine-level restore proven by C05b (`g2-c05b-restore-1123.sh`, adapted, with its own authorisation) |
| Hub returns and still reports 88.17 after the write | a write took place; bank 1 content unknown | do not retry; read-only dump, compare, analyse |
| Hub does not return after a cold power cycle | worst case | STOP. No recovery path is verified. The equal-bank flow does not touch bank 2, but whether the hub falls back to bank 2 is NOT verified. |

The owner accepts the last row before authorising F11a. Interrupted-write recovery stays unverified.

## 8. Not claimed after a PASS

Upgrade or downgrade of 1122 or 1121 through the daemon; the bank1-newer-than-bank2 branch; which bank 1123 boots;
real LVFS release signing; interrupted-write recovery; a whole-dock sequence; host ESRT isolation; behaviour with the
host fwupd running. A PASS shows one hub, one daemon and one test remote, at commit `82d1e2b1f` binaries.

## 9. Alternative with no new hardware risk

Accept the engine-level cross-version evidence (C05-C07b), the daemon same-version evidence (F04-F06, F10) and the
offline remote evidence (F09, including the fake-device update through the remote), and report the daemon-plus-remote
version change on hardware as an open item. P1 alone (offline) still closes the command/flag question.
