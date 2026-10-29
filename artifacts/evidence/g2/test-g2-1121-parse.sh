#!/bin/bash
# Build and run test-g2-1121-parse.c in the Ubuntu 24.04 build container. Offline only: no hardware,
# no usbfs, no sudo. Usage: test-g2-1121-parse.sh [container]   (default fwupd-p40w-s5-ubuntu2404-20261005)
#
# Prerequisite: the container already has a configured and built tree at /tmp/fwupd-s5-build
# (source copy /tmp/fwupd-source). The script copies the CURRENT plugins/genesys directory of this
# worktree to /tmp/g2parse/genesys and compiles against it, so a stale /tmp/fwupd-source copy of the
# plugin cannot hide a difference. libfwupd, libfwupdplugin, the generated struct header and
# libfu_plugin_genesys.a still come from the container build; the script prints whether the
# container's copy of plugins/genesys matches the worktree.
set -eu
C="${1:-fwupd-p40w-s5-ubuntu2404-20261005}"
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"

docker exec "$C" sh -c 'rm -rf /tmp/g2parse && mkdir -p /tmp/g2parse/genesys /tmp/g2parse/cmp'
tar -C "$ROOT/plugins/genesys" -cf - . | docker exec -i "$C" tar -C /tmp/g2parse/genesys -xf -
docker cp "$HERE/test-g2-1121-parse.c" "$C:/tmp/g2parse/test-g2-1121-parse.c"

docker exec "$C" sh -c '
set -eu
if diff -rq /tmp/g2parse/genesys /tmp/fwupd-source/plugins/genesys >/dev/null; then
	echo "container source copy of plugins/genesys: IDENTICAL to the worktree"
else
	echo "container source copy of plugins/genesys: DIFFERS from the worktree (archive objects may be stale)"
	diff -rq /tmp/g2parse/genesys /tmp/fwupd-source/plugins/genesys || true
fi
cd /tmp/fwupd-s5-build
ninja plugins/genesys/libfu_plugin_genesys.a >/dev/null
CMD=$(ninja -t commands plugins/genesys/libfu_plugin_genesys.a.p/fu-genesys-usbhub-device.c.o | tail -1)
FLAGS=$(printf "%s" "$CMD" | sed -e "s# -MD -MQ [^ ]* -MF [^ ]*##" -e "s# -o [^ ]* -c [^ ]*##" -e "s#^cc ##")
# the flags contain quoted words (-DG_LOG_DOMAIN=...), so they are expanded with eval; -w hides
# warnings of the production source that is included verbatim
eval cc -I/tmp/g2parse/genesys $FLAGS -w \
	-o /tmp/g2parse/test-g2-1121-parse.o -c /tmp/g2parse/test-g2-1121-parse.c
LINK=$(ninja -t commands plugins/genesys/genesys-self-test | tail -1)
LIBS=$(printf "%s" "$LINK" | sed -e "s#^.*genesys-self-test.p/fu-self-test.c.o##")
eval cc -o /tmp/g2parse/test-g2-1121-parse /tmp/g2parse/test-g2-1121-parse.o $LIBS
LD_LIBRARY_PATH=/tmp/fwupd-s5-build/libfwupd:/tmp/fwupd-s5-build/libfwupdplugin:/tmp/fwupd-s5-build/subprojects/libxmlb/src \
	/tmp/g2parse/test-g2-1121-parse --tap
'
