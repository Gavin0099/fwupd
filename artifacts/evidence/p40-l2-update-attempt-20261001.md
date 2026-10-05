# P40 L2 update-attempt evidence - 2026-10-01

Status: **FAILED / PARTIAL; update success not established.** This report was assembled after the run from retained host-side files. It is a provenance summary, not a contemporaneous signed receipt and not proof that every logged operation changed flash contents.

## Transaction

- Target: Lenovo P40WD-40 L2 Genesys Hub, USB `17ef:1153`, component GUID `caa831a7-b1d4-5980-857b-b5cb11eeb4c9`, reported firmware version `81.6`.
- Guarded wrapper: `/home/gene/fwupd-s3-ubuntu2404-20260929/l2-delay40/run_write_L2.sh`, SHA-256 `fee2ab28f242542c3a77cb850dbe1104115248f90cd1ff10983c484e28e3dc26`.
- Wrapper invocation recorded in the session: owner-confirmed power cycle; `POWER_CYCLE_CONFIRMED=YES CONFIRM_WRITE_L2=YES_WRITE_L2`; previous/current hub devnums `112 113 3`.
- CAB input: `/home/gene/fwupd-s3-ubuntu2404-20260929/l2-delay40/payload/p40-L2-same-81.06.cab`, SHA-256 `3532b069ee610b1838edc207acbbd188eca8ab27649aa1861b6cff3e1e4cdb74`.
- Payload input: `/home/gene/fwupd-s3-ubuntu2404-20260929/l2-delay40/payload/P40_L2_1153_81.06_from_dump.bin`, 31,744 bytes, SHA-256 `490cd5faa5df192226dd17106b7bdd096c8376eca6222ecf376ff5ef02331e5f`.
- fwupd transaction log: `/home/gene/fwupd-s3-ubuntu2404-20260929/l2-delay40/write_L2_20261001_103549.log`, 721,013 bytes, SHA-256 `a3212c6c6b9dba7dd2be0495741d828b1bbce650e8474af1914c3069980d2014`.
- fwupdtool command in the wrapper: `fwupdtool -vv --plugins genesys --no-reboot-check install <CAB> caa831a7-b1d4-5980-857b-b5cb11eeb4c9 --allow-reinstall`, with isolated cache/state and the bundle's library path.

## Observed Result

The retained log shows detach at line 6231, install at 6485, write progress to 35.1% at 9173, verify progress to 41.2% at 12657, then attach at 12668. At line 12901 fwupd waited **5000 ms** for replug; line 12930 reports `failed to attach: failed to wait for attach replug`. The guarded wrapper records `install rc=3`.

The log also contains cabinet validation warnings before the install phases: missing `FwupdJcatItem` for metainfo and failure to find the payload checksum entry (lines 5980 and 5983). These warnings are preserved as package-validation limitations; this report does not establish that they caused the later attach failure.

## Readback And Recovery Evidence

- Pre-attempt full L2 dump: `/home/gene/fwupd-s3-ubuntu2404-20260929/p40fw36/dump_L2_exitisp.bin`, 262,144 bytes, SHA-256 `8453049755421618096f7aefef32caf2a0cf75e63598f7df9d5fc27cab08a2ad`.
- Post-attempt full L2 dump: `/home/gene/fwupd-s3-ubuntu2404-20260929/p40fw36/dump_L2_after_attempt_exitisp.bin`, 262,144 bytes, the same SHA-256. A full byte comparison returned identical.
- The post-attempt bank-1 bytes matched the payload SHA-256 above. The identical full dumps do **not** prove whether an effective rewrite occurred and do not convert the failed install result into success.
- Before/after USB inventory snapshots, `l2-delay40/usb_before_write.txt` and `usb_after_write.txt`, are both 209 bytes, SHA-256 `86c18731bfddfa162ab09105c340c7f678c3755a5bf2bbc77330751201b8e4a7`; byte comparison was identical.
- Both retained pre/post baseline text files report `BASELINE_OK descriptors_checked=True`.
- Later descriptor check record `/home/gene/fwupd-s3-ubuntu2404-20260929/baseline_ok.json`: time `2026-10-01T10:58:47+0800`, `ok=true`, `descriptors_checked=true`, `problems=[]`.

## Claim Boundary

Established: the guarded transaction returned `rc=3` at attach after a 5-second replug wait; the recorded transaction reached write and verify progress; retained pre/post full dumps and USB snapshots are byte-identical; a later descriptor baseline passed.

Not established: successful firmware installation, whether flash was effectively rewritten, that the JCat warnings caused the attach failure, or live use of the intended 40-second `RemoveDelay` by the device object.

The write authorization was consumed by this attempt. No further firmware write is authorized by this evidence report. The report does not authorize a replacement active-task candidate, memory writer, or commit.
