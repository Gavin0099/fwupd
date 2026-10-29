#!/bin/sh
# Build one cabinet per P34 hub from the vendor images and re-parse each with get-details.
# Offline only: no device is opened. Usage: build-p34-cabs.sh PAYLOAD_DIR OUT_DIR [FWUPDTOOL] [vendor|restore]
# restore: cabinets from the bank1 images cut from the pre-write dumps (not vendor images), the way back after a downgrade run:
# 1123 88.17 (PAYLOAD_DIR holds the Dump #1 cut) and 1122 87.16 (absolute path, Dump #3 cut)
# restore1121: only the 1121 86.24 cabinet (bank2 image of the 1121, which equals the bank1 written by W3)
set -eu

PAYLOAD_DIR=${1:?payload dir (vendor HubFW images)}
OUT_DIR=${2:?output dir}
FWUPDTOOL=${3:-fwupdtool}
MODE=${4:-vendor}
DATE=2026-10-28

mkdir -p "$OUT_DIR"

# hub | component | image | version | live PROJECT GUID (from the 2026-10-28 write logs)
build_one() {
	hub=$1 comp=$2 image=$3 version=$4 guid=$5
	work="$OUT_DIR/$hub"
	mkdir -p "$work"
	case "$image" in
	/*) cp "$image" "$work/firmware.bin" ;;
	*) cp "$PAYLOAD_DIR/$image" "$work/firmware.bin" ;;
	esac
	cat > "$work/firmware.metainfo.xml" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<component type="firmware">
  <id>com.lenovo.P34WD40.$comp.firmware</id>
  <name>P34WD-40 $comp USB hub $hub</name>
  <summary>Hub firmware for the Lenovo P34WD-40 ($comp, 17EF:$hub)</summary>
  <description>
    <p>Updates the Genesys Logic hub 17EF:$hub of the Lenovo P34WD-40 dock.</p>
  </description>
  <provides>
    <firmware type="flashed">$guid</firmware>
  </provides>
  <url type="homepage">https://www.lenovo.com/</url>
  <metadata_license>CC0-1.0</metadata_license>
  <project_license>LicenseRef-proprietary</project_license>
  <developer_name>Lenovo</developer_name>
  <categories>
    <category>X-Device</category>
  </categories>
  <releases>
    <release urgency="medium" version="$version" date="$DATE">
      <checksum filename="firmware.bin" target="content"/>
      <description>
        <p>Hub firmware $version.</p>
      </description>
    </release>
  </releases>
  <requires>
    <id compare="ge" version="2.0.0">org.freedesktop.fwupd</id>
  </requires>
  <custom>
    <value key="LVFS::VersionFormat">pair</value>
    <value key="LVFS::UpdateProtocol">com.genesys.usbhub</value>
  </custom>
</component>
EOF
	"$FWUPDTOOL" build-cabinet "$OUT_DIR/p34-$comp-$hub-$version.cab" \
		"$work/firmware.bin" "$work/firmware.metainfo.xml" > "$work/build.log" 2>&1
	"$FWUPDTOOL" get-details "$OUT_DIR/p34-$comp-$hub-$version.cab" \
		> "$work/get-details.txt" 2>/dev/null
}

case "$MODE" in
vendor)
	build_one 1121 L1 GL3525-OVY1L_LNV_P34WD_L1_FW8617.bin 86.17 008d820f-ffc9-502d-8f25-f9313d04e8de
	build_one 1122 L2 GL3523-OTY50__LNV_P34WD-40_L2_FW8710.bin 87.10 7ea0761a-9e0c-5879-b808-e8d9b8beafae
	build_one 1123 L3 GL3523-OTY50__LNV_P34WD-40_L3_FW8810.bin 88.10 9a0bece0-69e7-5489-a218-6645fb94f72d
	;;
restore)
	build_one 1123 L3 L3_dev1123_bank1_FW8817.bin 88.17 9a0bece0-69e7-5489-a218-6645fb94f72d
	build_one 1122 L2 /home/gene/p34-payloads/dump1122-1121/L2_dev1122_bank1_FW8716.bin 87.16 7ea0761a-9e0c-5879-b808-e8d9b8beafae
	;;
restore1121)
	build_one 1121 L1 /home/gene/p34-payloads/dump1122-1121/L1_dev1121_bank2_FW8624_reconstructed.bin 86.24 008d820f-ffc9-502d-8f25-f9313d04e8de
	;;
*)
	echo "unknown mode $MODE" >&2
	exit 1
	;;
esac

(cd "$OUT_DIR" && sha256sum p34-*.cab > SHA256SUMS)
