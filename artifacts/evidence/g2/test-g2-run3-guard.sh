#!/bin/bash
# Offline test of the one-run guard in g2-run3-1123.sh. No hub, no real fwupdtool, no real sudo, no
# modprobe, no real usbmon. A sed-transformed COPY of the script runs in a temp tree against stubs; the
# real marker/lock/state paths are never written (checked at the end with a before/after snapshot).
#   bash test-g2-run3-guard.sh        exit 0 = all PASS
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
SRC="${G2_SRC:-$HERE/g2-run3-1123.sh}"
REAL_STATE=/home/gene/p34run
snap() { find "$REAL_STATE" -printf '%p %s %T@\n' 2>/dev/null | LC_ALL=C sort | sha256sum | cut -c1-64; }
SNAP0=$(snap)
T=$(mktemp -d /tmp/g2-guard-test.XXXXXX)
P=0
F=0
t() { local d="$1"; shift; if "$@"; then echo "PASS  $d"; P=$((P + 1)); else echo "FAIL  $d"; F=$((F + 1)); fi; }
has() { grep -q -- "$1" "$2"; }
hasnt() { ! grep -q -- "$1" "$2"; }

echo "script under test: $SRC sha256=$(sha256sum "$SRC" | cut -c1-64)"

mkenv() { # name -> sets E
	E="$T/$1"
	mkdir -p "$E/bin" "$E/p34run/bundle/lib" "$E/p34run/bundle/quirks-g2run3" "$E/p34run/run1123-20261022-101239" \
		"$E/sys/bus/usb/devices/1-4.1.2" "$E/sys/bus/usb/devices/1-4.1.2.4" "$E/usbmon"
	mkfifo "$E/usbmon/1u"
	local d
	d="$E/sys/bus/usb/devices/1-4.1.2"
	echo 17ef >"$d/idVendor"; echo 1123 >"$d/idProduct"; echo 8817 >"$d/bcdDevice"; echo 4 >"$d/devnum"; echo 1 >"$d/busnum"
	d="$E/sys/bus/usb/devices/1-4.1.2.4"
	echo 046d >"$d/idVendor"; echo c52b >"$d/idProduct"; echo 1200 >"$d/bcdDevice"; echo 5 >"$d/devnum"; echo 1 >"$d/busnum"
	printf '1-4.1.2 17ef:1123 bcdDevice=8817 devnum=4\n1-4.1.2.4 046d:c52b bcdDevice=1200 devnum=5\n' \
		>"$E/p34run/run1123-20261022-101239/before.txt"
	local q="$E/p34run/bundle/quirks-g2run3"
	echo "# cfi" >"$q/cfi.quirk"; echo "# bank" >"$q/genesys-usbhub-fwbank.quirk"
	echo "GenesysParentHubPid = 0x1122" >"$q/genesys.quirk"
	( cd "$q" && sha256sum cfi.quirk genesys-usbhub-fwbank.quirk genesys.quirk >SHA256SUMS )
	cat >"$E/p34run/bundle/fwupdtool" <<'EOF'
#!/bin/bash
# fake fwupdtool: counts invocations; never touches hardware
echo x >>"$FAKE_E/tool-calls"
G='ffff0001 100 S Co:1:004:0 s 40 81 0001 0000 0000 0
ffff0002 101 S Ci:1:004:0 s c0 82 9f02 0000 0004 4 <
ffff0003 102 S Ii:1:006:1 -115:8 8 <'
case "${FAKE_MODE:-ok}" in
ok) printf '%s\n' "$G" >"$FAKE_E/usbmon/1u"; exit 0 ;;
fail) printf '%s\n' "$G" >"$FAKE_E/usbmon/1u"; exit 2 ;;
exit124) exit 124 ;;
selfkill) kill -9 $$ ;;
hang) echo $$ >"$FAKE_E/tool.pid"; exec sleep 30 ;;
slow) echo $$ >"$FAKE_E/tool.pid"; sleep 5; exit 0 ;;
esac
EOF
	chmod +x "$E/p34run/bundle/fwupdtool"
	( cd "$E/p34run/bundle" && sha256sum fwupdtool >../SHA256SUMS )
	cat >"$E/bin/sudo" <<'EOF'
#!/bin/bash
while [ $# -gt 0 ]; do
	case "$1" in
	-v) [ -n "${FAKE_SUDO_FAIL:-}" ] && exit 1; exit 0 ;;
	-n) shift ;;
	*) break ;;
	esac
done
echo "sudo $*" >>"$FAKE_E/sudo.log"
exec "$@"
EOF
	cat >"$E/bin/systemctl" <<'EOF'
#!/bin/bash
# default = isolated daemon (inactive, masked-runtime); FAKE_* env changes that
[ -n "${FAKE_SYSTEMCTL_BROKEN:-}" ] && exit 1
case "$1" in
is-active)
	n=$(cat "$FAKE_E/active-calls" 2>/dev/null || echo 0); n=$((n + 1)); echo "$n" >"$FAKE_E/active-calls"
	# the 3rd call is the last daemon look before the re-read of bus/devnum and topology
	if [ "$n" = 3 ] && [ -n "${FAKE_BUMP_DEVNUM:-}" ]; then echo 9 >"$FAKE_E/sys/bus/usb/devices/1-4.1.2/devnum"; fi
	if [ "$n" = 3 ] && [ -n "${FAKE_ADD_DEV:-}" ]; then
		mkdir -p "$FAKE_E/sys/bus/usb/devices/$FAKE_ADD_DEV"; echo aaaa >"$FAKE_E/sys/bus/usb/devices/$FAKE_ADD_DEV/idVendor"
		echo bbbb >"$FAKE_E/sys/bus/usb/devices/$FAKE_ADD_DEV/idProduct"
	fi
	if [ -n "${FAKE_FLIP_AFTER:-}" ] && [ "$n" -gt "$FAKE_FLIP_AFTER" ]; then echo active; exit 0; fi
	echo "${FAKE_ACTIVE:-inactive}" ;;
is-enabled) echo "${FAKE_ENABLED:-masked-runtime}" ;;
*) echo "unexpected systemctl $*" >>"$FAKE_E/systemctl-unexpected"; exit 1 ;;
esac
EOF
	cat >"$E/bin/pgrep" <<'EOF'
#!/bin/bash
# only `pgrep -x fwupd` / `-ax fwupd` is faked; everything else is the real pgrep
case "$*" in
"-x fwupd" | "-ax fwupd") [ -n "${FAKE_FWUPD_PROC:-}" ] && { echo "4242 fwupd"; exit 0; }; exit 1 ;;
esac
exec /usr/bin/pgrep "$@"
EOF
	printf '#!/bin/bash\necho "-- no entries --"\n' >"$E/bin/journalctl"
	chmod +x "$E/bin/sudo" "$E/bin/systemctl" "$E/bin/journalctl" "$E/bin/pgrep"
	sed -e "s#/home/gene/p34run#$E/p34run#g" -e "s#/sys/bus/usb/devices#$E/sys/bus/usb/devices#g" \
		-e "s#/sys/kernel/debug/usb/usbmon#$E/usbmon#g" "$SRC" >"$E/run.sh"
}

# the transformed copy must hold no real path; the tool it calls is the counting fake
assert_copy() {
	t "$1: test copy has no real state/sysfs/debugfs path (except the modprobe hint text)" realpaths_absent
	t "$1: test copy calls the fake tool path only" has "$E/p34run/bundle" "$E/run.sh"
}
realpaths_absent() {
	local n
	n=$(grep -E '/home/gene/p34run|/sys/kernel/debug|/sys/bus/usb' "$E/run.sh" | grep -vF "$E" | grep -vcF 'sudo modprobe usbmon')
	[ "$n" = 0 ]
}

run_script() { # E MODE STDIN [env...]; stdout/stderr/rc kept in $E
	local mode="$1" in="$2"
	shift 2
	(
		cd "$E" || exit 99
		[ -p "$E/usbmon/1u" ] && exec 8<>"$E/usbmon/1u"
		env FAKE_E="$E" PATH="$E/bin:$PATH" FAKE_MODE="$mode" "$@" timeout 60 bash "$E/run.sh" <<<"$in" \
			>"$E/stdout.txt" 2>"$E/stderr.txt"
		echo $? >"$E/rc"
	)
}
OKIN=$'POWERCYCLED\nRUN-G2-3'
calls() { [ -f "$E/tool-calls" ] && wc -l <"$E/tool-calls" || echo 0; }
M() { echo "$E/p34run/G2-RUN3.consumed"; }
nomarker() { [ ! -e "$(M)" ] && [ ! -L "$(M)" ]; }
zerocalls() { [ "$(calls)" = 0 ]; }
onecall() { [ "$(calls)" = 1 ]; }
rcnz() { [ "$(cat "$E/rc")" != 0 ]; }
nocapture() { ! pgrep -f "cat $E/usbmon/1u" >/dev/null; }

echo "== pre-flight failures: no marker, no fwupdtool =="
mkenv pf-confirm; assert_copy pf-confirm
run_script ok "nope"
t "pf-confirm: wrong confirmation aborts (rc!=0)" rcnz
t "pf-confirm: no marker" nomarker
t "pf-confirm: zero tool calls" zerocalls

mkenv pf-bundle
echo tamper >>"$E/p34run/bundle/fwupdtool"
run_script ok "$OKIN"
t "pf-bundle: checksum failure aborts" rcnz
t "pf-bundle: message" has "bundle checksum failed" "$E/stderr.txt"
t "pf-bundle: no marker" nomarker
t "pf-bundle: zero tool calls" zerocalls

mkenv pf-topo
echo "1-9 aaaa:bbbb bcdDevice=0001" >>"$E/p34run/run1123-20261022-101239/before.txt"
run_script ok "$OKIN"
t "pf-topo: topology mismatch aborts" rcnz
t "pf-topo: message" has "topology differs" "$E/stderr.txt"
t "pf-topo: no marker" nomarker
t "pf-topo: zero tool calls" zerocalls

mkenv pf-sudo
run_script ok "$OKIN" FAKE_SUDO_FAIL=1
t "pf-sudo: sudo failure aborts" rcnz
t "pf-sudo: no marker" nomarker
t "pf-sudo: zero tool calls" zerocalls

mkenv pf-usbmon
rm "$E/usbmon/1u"
run_script ok "$OKIN"
t "pf-usbmon: unreadable usbmon aborts" rcnz
t "pf-usbmon: message" has "usbmon not readable" "$E/stderr.txt"
t "pf-usbmon: no marker" nomarker
t "pf-usbmon: zero tool calls" zerocalls

echo "== capture does not start: abort, authorisation not consumed =="
mkenv capfail
rm "$E/usbmon/1u"; mkdir "$E/usbmon/1u"
run_script ok "$OKIN"
t "capfail: aborts (rc!=0)" rcnz
t "capfail: message" has "usbmon capture is not running" "$E/stderr.txt"
t "capfail: no marker" nomarker
t "capfail: zero tool calls" zerocalls

echo "== full stub run, then a second start =="
mkenv full; assert_copy full
run_script ok "$OKIN"
t "full: rc 0" bash -c "[ \"\$(cat '$E/rc')\" = 0 ]"
t "full: exactly one tool call" onecall
t "full: marker exists" bash -c "[ -f '$(M)' ]"
t "full: marker records consumed + script hash" has "^consumed " "$(M)"
t "full: marker records tool exit 0" has "^tool-exited exit=0 " "$(M)"
t "full: marker records verdict-written" has "^verdict-written " "$(M)"
t "full: verdict has usbmon-check rc=0" has "usbmon-check rc=0" "$E/stdout.txt"
t "full: capture process gone" nocapture
before=$(sha256sum "$(M)" | cut -c1-64)
run_script ok "$OKIN"
t "rerun: refused (rc!=0)" rcnz
t "rerun: message" has "already consumed" "$E/stderr.txt"
t "rerun: still exactly one tool call" onecall
t "rerun: aborted before the authorisation text and prompts" hasnt "Authorisation:" "$E/stdout.txt"
t "rerun: marker unchanged" bash -c "[ \"\$(sha256sum '$(M)' | cut -c1-64)\" = '$before' ]"
t "rerun: no second output dir" bash -c "[ \"\$(ls -d '$E'/p34run/run1123-g2run3-* | wc -l)\" = 1 ]"

echo "== tool failure / timeout / kill: marker stays, no retry =="
for m in fail:2 exit124:124 selfkill:137; do
	mode=${m%%:*}; code=${m##*:}
	mkenv "tool-$mode"
	run_script "$mode" "$OKIN"
	t "$mode: exactly one tool call" onecall
	t "$mode: marker records tool exit $code" has "^tool-exited exit=$code " "$(M)"
	t "$mode: marker stays" bash -c "[ -f '$(M)' ]"
	run_script "$mode" "$OKIN"
	t "$mode: re-run refused" rcnz
	t "$mode: still exactly one tool call" onecall
	t "$mode: capture process gone" nocapture
done

echo "== interrupt (SIGTERM) while the tool runs =="
mkenv intr
(
	cd "$E" || exit 99
	exec 8<>"$E/usbmon/1u"
	env FAKE_E="$E" PATH="$E/bin:$PATH" FAKE_MODE=hang bash "$E/run.sh" <<<"$OKIN" >"$E/stdout.txt" 2>"$E/stderr.txt" &
	SP=$!
	for _ in $(seq 1 100); do [ -s "$E/tool.pid" ] && break; sleep 0.2; done
	kill -TERM "$SP"
	kill -TERM "$(cat "$E/tool.pid")"
	wait "$SP"
	echo $? >"$E/rc"
)
t "intr: exactly one tool call" onecall
t "intr: marker records ended-without-verdict" has "^ended-without-verdict " "$(M)"
t "intr: no verdict-written" hasnt "^verdict-written" "$(M)"
t "intr: capture process gone" nocapture
run_script ok "$OKIN"
t "intr: re-run refused" rcnz
t "intr: still exactly one tool call" onecall

echo "== lock held by another process =="
mkenv lock
flock "$E/p34run/.g2-run3.lock" sleep 20 &
HOLD=$!
sleep 1
run_script ok "$OKIN"
kill "$HOLD" 2>/dev/null
wait "$HOLD" 2>/dev/null
t "lock: refused (rc!=0)" rcnz
t "lock: message" has "holds the lock" "$E/stderr.txt"
t "lock: no marker" nomarker
t "lock: zero tool calls" zerocalls

echo "== second start while the first run is live (tool hanging) =="
mkenv conc
(
	cd "$E" || exit 99
	exec 8<>"$E/usbmon/1u"
	env FAKE_E="$E" PATH="$E/bin:$PATH" FAKE_MODE=hang bash "$E/run.sh" <<<"$OKIN" >"$E/stdout-a.txt" 2>"$E/stderr-a.txt" &
	SP=$!
	for _ in $(seq 1 100); do [ -s "$E/tool.pid" ] && break; sleep 0.2; done
	cp "$(M)" "$E/marker-live.txt" 2>/dev/null
	env FAKE_E="$E" PATH="$E/bin:$PATH" FAKE_MODE=ok timeout 30 bash "$E/run.sh" <<<"$OKIN" >"$E/stdout.txt" 2>"$E/stderr.txt"
	echo $? >"$E/rc"
	kill -TERM "$SP"
	kill -TERM "$(cat "$E/tool.pid")" 2>/dev/null
	wait "$SP"
)
t "conc: first run reached the tool and wrote the marker while live" has "^consumed " "$E/marker-live.txt"
t "conc: second start refused (rc!=0)" rcnz
t "conc: refusal message (marker or lock)" bash -c "grep -qE 'already consumed|holds the lock' '$E/stderr.txt'"
t "conc: second start never reached the authorisation text" hasnt "Authorisation:" "$E/stdout.txt"
t "conc: still exactly one tool call" onecall

echo "== pre-existing marker (file and dangling symlink) =="
mkenv pre
echo old >"$(M)"
run_script ok "$OKIN"
t "pre: refused (rc!=0)" rcnz
t "pre: zero tool calls" zerocalls
t "pre: aborted before the authorisation text" hasnt "Authorisation:" "$E/stdout.txt"
t "pre: no run directory created (guard precedes pre-flight)" bash -c "! ls -d '$E'/p34run/run1123-g2run3-* 2>/dev/null"
t "pre: marker content untouched" bash -c "[ \"\$(cat '$(M)')\" = old ]"
mkenv presym
ln -s /nonexistent/never "$(M)"
run_script ok "$OKIN"
t "presym: dangling symlink marker refused" rcnz
t "presym: zero tool calls" zerocalls

echo "== host fwupd daemon not isolated: refuse before any hardware step, authorisation not consumed =="
for c in "d-active:FAKE_ACTIVE=active" "d-activating:FAKE_ACTIVE=activating" "d-unmasked:FAKE_ENABLED=static" \
	"d-enabled:FAKE_ENABLED=enabled" "d-process:FAKE_FWUPD_PROC=1" "d-nosystemctl:FAKE_SYSTEMCTL_BROKEN=1"; do
	name=${c%%:*}; var=${c#*:}
	mkenv "$name"
	run_script ok "$OKIN" "$var"
	t "$name: refused (rc!=0)" rcnz
	t "$name: message names the daemon" has "host fwupd daemon is not isolated" "$E/stderr.txt"
	t "$name: aborted before the authorisation text and prompts" hasnt "Authorisation:" "$E/stdout.txt"
	t "$name: no marker" nomarker
	t "$name: zero tool calls" zerocalls
	t "$name: no sudo call at all" bash -c "[ ! -s '$E/sudo.log' ]"
done
mkenv d-flip
run_script ok "$OKIN" FAKE_FLIP_AFTER=2
t "d-flip: daemon appearing after pre-flight is caught before the marker (rc!=0)" rcnz
t "d-flip: message" has "host fwupd daemon is not isolated" "$E/stderr.txt"
t "d-flip: it reached the second check (prompts were answered)" has "Authorisation:" "$E/stdout.txt"
t "d-flip: no marker" nomarker
t "d-flip: zero tool calls" zerocalls
t "d-flip: capture process gone" nocapture
mkenv d-ok
run_script ok "$OKIN"
t "d-ok: isolated daemon state passes (rc 0)" bash -c "[ \"\$(cat '$E/rc')\" = 0 ]"
t "d-ok: daemon-state.txt recorded" bash -c "grep -q 'is-enabled: masked-runtime' '$E'/p34run/run1123-g2run3-*/daemon-state.txt"
t "d-ok: systemctl only asked is-active/is-enabled" bash -c "[ ! -e '$E/systemctl-unexpected' ]"
t "d-ok: devnum/busnum re-read happened and matched (run reached the tool)" onecall

echo "== bus/devnum or topology changes after pre-flight, before the marker =="
mkenv rd-devnum
run_script ok "$OKIN" FAKE_BUMP_DEVNUM=1
t "rd-devnum: refused (rc!=0)" rcnz
t "rd-devnum: message" has "bus/devnum of the hub or its HID changed" "$E/stderr.txt"
t "rd-devnum: it got past the prompts (re-read is after them)" has "Authorisation:" "$E/stdout.txt"
t "rd-devnum: no marker" nomarker
t "rd-devnum: zero tool calls" zerocalls
t "rd-devnum: capture process gone" nocapture
mkenv rd-topo
run_script ok "$OKIN" FAKE_ADD_DEV=1-9
t "rd-topo: refused (rc!=0)" rcnz
t "rd-topo: message" has "topology changed since pre-flight" "$E/stderr.txt"
t "rd-topo: no marker" nomarker
t "rd-topo: zero tool calls" zerocalls
t "rd-topo: capture process gone" nocapture

echo "== Ctrl-C (SIGINT, default disposition as from an interactive shell) =="
# A job started with & in a non-interactive shell ignores SIGINT, which a script cannot trap; the launcher resets it.
PYEXEC='import os,signal,sys; signal.signal(signal.SIGINT, signal.SIG_DFL); os.execvp("bash", ["bash", sys.argv[1]])'
mkenv cc-prompt
mkfifo "$E/stdin"
(
	cd "$E" || exit 99
	exec 8<>"$E/usbmon/1u"
	exec 7<>"$E/stdin"
	env FAKE_E="$E" PATH="$E/bin:$PATH" FAKE_MODE=ok python3 -c "$PYEXEC" "$E/run.sh" <&7 >"$E/stdout.txt" 2>"$E/stderr.txt" &
	SP=$!
	for _ in $(seq 1 100); do grep -q "Authorisation:" "$E/stdout.txt" && break; sleep 0.1; done
	sleep 0.3
	kill -INT "$SP"
	wait "$SP"
	echo $? >"$E/rc"
)
t "cc-prompt: Ctrl-C at the confirmation prompt ends with rc 130" bash -c "[ \"\$(cat '$E/rc')\" = 130 ]"
t "cc-prompt: no marker (authorisation kept)" nomarker
t "cc-prompt: zero tool calls" zerocalls
t "cc-prompt: no capture process" nocapture
run_script ok "$OKIN"
t "cc-prompt: the next start is not blocked by the lock or a marker (rc 0)" bash -c "[ \"\$(cat '$E/rc')\" = 0 ]"
t "cc-prompt: and it makes exactly one tool call" onecall

mkenv cc-capture
(
	cd "$E" || exit 99
	exec 8<>"$E/usbmon/1u"
	env FAKE_E="$E" PATH="$E/bin:$PATH" FAKE_MODE=ok python3 -c "$PYEXEC" "$E/run.sh" <<<"$OKIN" >"$E/stdout.txt" 2>"$E/stderr.txt" &
	SP=$!
	for _ in $(seq 1 100); do pgrep -f "cat $E/usbmon/1u" >/dev/null && break; sleep 0.05; done
	kill -INT "$SP"
	wait "$SP"
	echo $? >"$E/rc"
)
t "cc-capture: Ctrl-C after the capture started, before the marker: rc 130" bash -c "[ \"\$(cat '$E/rc')\" = 130 ]"
t "cc-capture: no marker (authorisation kept)" nomarker
t "cc-capture: zero tool calls" zerocalls
t "cc-capture: capture process gone" nocapture

mkenv cc-both
(
	cd "$E" || exit 99
	exec 8<>"$E/usbmon/1u"
	env FAKE_E="$E" PATH="$E/bin:$PATH" FAKE_MODE=hang python3 -c "$PYEXEC" "$E/run.sh" <<<"$OKIN" >"$E/stdout.txt" 2>"$E/stderr.txt" &
	SP=$!
	for _ in $(seq 1 100); do [ -s "$E/tool.pid" ] && break; sleep 0.2; done
	kill -INT "$SP"
	kill -INT "$(cat "$E/tool.pid")"
	wait "$SP"
	echo $? >"$E/rc"
)
t "cc-both: Ctrl-C reaching script and tool: rc 130" bash -c "[ \"\$(cat '$E/rc')\" = 130 ]"
t "cc-both: exactly one tool call" onecall
t "cc-both: marker records ended-without-verdict rc=130" has "^ended-without-verdict rc=130 " "$(M)"
t "cc-both: no verdict-written" hasnt "^verdict-written" "$(M)"
t "cc-both: capture process gone" nocapture
run_script ok "$OKIN"
t "cc-both: re-run refused" rcnz
t "cc-both: still exactly one tool call" onecall

mkenv cc-script-only
(
	cd "$E" || exit 99
	exec 8<>"$E/usbmon/1u"
	env FAKE_E="$E" PATH="$E/bin:$PATH" FAKE_MODE=slow python3 -c "$PYEXEC" "$E/run.sh" <<<"$OKIN" >"$E/stdout.txt" 2>"$E/stderr.txt" &
	SP=$!
	for _ in $(seq 1 100); do [ -s "$E/tool.pid" ] && break; sleep 0.2; done
	kill -INT "$SP"
	sleep 1
	kill -0 "$SP" 2>/dev/null && echo alive >"$E/alive-after-int"
	wait "$SP"
	echo $? >"$E/rc"
)
t "cc-script-only: the script waits for the running tool (trap is deferred, tool not interrupted)" bash -c "[ -f '$E/alive-after-int' ]"
t "cc-script-only: then ends with rc 130" bash -c "[ \"\$(cat '$E/rc')\" = 130 ]"
t "cc-script-only: marker records ended-without-verdict rc=130" has "^ended-without-verdict rc=130 " "$(M)"
t "cc-script-only: no verdict-written (no post-run evidence is produced)" hasnt "^verdict-written" "$(M)"
t "cc-script-only: capture process gone" nocapture
t "cc-script-only: exactly one tool call" onecall
run_script ok "$OKIN"
t "cc-script-only: re-run refused" rcnz

echo "== terminal hang-up (SIGHUP, what a dropped SSH session without tmux sends) =="
mkenv hup
(
	cd "$E" || exit 99
	exec 8<>"$E/usbmon/1u"
	env FAKE_E="$E" PATH="$E/bin:$PATH" FAKE_MODE=hang bash "$E/run.sh" <<<"$OKIN" >"$E/stdout.txt" 2>"$E/stderr.txt" &
	SP=$!
	for _ in $(seq 1 100); do [ -s "$E/tool.pid" ] && break; sleep 0.2; done
	kill -HUP "$SP"
	kill -HUP "$(cat "$E/tool.pid")"
	wait "$SP"
	echo $? >"$E/rc"
)
t "hup: script ends with rc 143" bash -c "[ \"\$(cat '$E/rc')\" = 143 ]"
t "hup: exactly one tool call" onecall
t "hup: marker records ended-without-verdict rc=143" has "^ended-without-verdict rc=143 " "$(M)"
t "hup: no verdict-written" hasnt "^verdict-written" "$(M)"
t "hup: capture process gone" nocapture
run_script ok "$OKIN"
t "hup: re-run refused" rcnz
t "hup: still exactly one tool call" onecall

echo "== real paths untouched =="
t "real marker absent" bash -c "[ ! -e $REAL_STATE/G2-RUN3.consumed ] && [ ! -L $REAL_STATE/G2-RUN3.consumed ]"
t "real lock absent" bash -c "[ ! -e $REAL_STATE/.g2-run3.lock ]"
t "real state dir snapshot unchanged" bash -c "[ '$(snap)' = '$SNAP0' ]"
t "no stray fake capture left" bash -c "! pgrep -f 'cat $T/.*/usbmon/[1]u' >/dev/null"
echo "RESULT: $P PASS, $F FAIL (temp tree $T removed)"
rm -rf "$T"
[ "$F" = 0 ]
