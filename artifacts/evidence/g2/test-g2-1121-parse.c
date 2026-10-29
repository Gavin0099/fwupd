/*
 * Offline parse test for the P34WD-40 hub 1121 (17ef:1121) tool strings.
 *
 * Inputs: the raw string descriptors 0x81, 0x86 and 0x8A measured on 1121 in G2 run D
 * (artifacts/evidence/test-results/g2desc1121d/runD-result.txt, sha256 85361f03...bcafcc).
 * Expected PROJECT / IC values come from the L1 payload review
 * (artifacts/evidence/test-results/tpv03b/p34-payload-and-gate-review-20261021.txt, row L1:
 * IC 352510, PROJECT LNV_P34WD40_L10), not from the production code.
 *
 * The test includes plugins/genesys/fu-genesys-usbhub-device.c so it can call the real static
 * helpers fu_genesys_usbhub_device_get_descriptor_data(), ..._get_info_from_static_ts(),
 * ..._get_info_from_vendor_ts() and ..._get_info_from_project_ts() on a device object without USB
 * access. It does not call setup(): the 0x80 token, the dynamic (0x82) and the firmware info
 * (0x83) strings of 1121 were never measured, so a full setup replay is NOT claimed.
 *
 * Build and run: see test-g2-1121-parse.sh. No hardware, no usbfs, no sudo.
 */

#include "config.h"

#ifndef SRCDIR
#define SRCDIR "/tmp/g2parse/genesys" /* quirk directory: the copy made by test-g2-1121-parse.sh   \
				       */
#endif

#include "fu-context-private.h"
#include "fu-genesys-usbhub-device.c"

/* measured on 1121, run D; 64 bytes each (0x8A: 32 bytes) */
#define RAW_1121_STATIC_0X81                                                                       \
	"40033800370034003500350031003000330033003500320035003100300037003400350035003100"         \
	"300033003300350032003500310030003800360032003400"
#define RAW_1121_VENDOR_0X86                                                                       \
	"40033000310030003000310030003000300030003000300030003000300030003100300030000000"         \
	"000000000000000000000000000000000000000000000000"
#define RAW_1121_PROJECT_0X8A "20034c004e0056005f0050003300340057004400340030005f004c0031003000"

/* payload review row L1 */
#define EXPECT_IC	   "352510"
#define EXPECT_PROJECT	   "LNV_P34WD40_L10"
#define EXPECT_STATIC_TEXT "8745510335251074551033525108624"
#define EXPECT_FW_VERSION  "8624"

static GBytes *
test_bytes_from_hex(const gchar *hex)
{
	gsize len = strlen(hex);
	g_autofree guint8 *buf = g_malloc0(len / 2);
	g_assert_cmpuint(len % 2, ==, 0);
	for (gsize i = 0; i < len / 2; i++) {
		gint hi = g_ascii_xdigit_value(hex[2 * i]);
		gint lo = g_ascii_xdigit_value(hex[2 * i + 1]);
		g_assert_cmpint(hi, >=, 0);
		g_assert_cmpint(lo, >=, 0);
		buf[i] = (guint8)((hi << 4) | lo);
	}
	return g_bytes_new(buf, len / 2);
}

/* real genesys.quirk of the source tree (SRCDIR), loaded the way fu-self-test.c does it */
static FuContext *
test_context_new(void)
{
	g_autofree gchar *quirks_dir = g_strdup(SRCDIR);
	g_autoptr(FuContext) ctx = g_object_new(FU_TYPE_CONTEXT, NULL);
	g_autoptr(FuProgress) progress = fu_progress_new(G_STRLOC);
	g_autoptr(GError) error = NULL;

	g_type_ensure(FU_TYPE_GENESYS_HUBHID_DEVICE);
	fu_context_add_quirk_key(ctx, "GenesysHidProxyPid");
	fu_context_add_quirk_key(ctx, "GenesysParentHubPid");
	fu_context_set_path(ctx, FU_PATH_KIND_DATADIR_QUIRKS, quirks_dir);
	fu_context_add_flag(ctx, FU_CONTEXT_FLAG_NO_CACHE);
	g_assert_true(fu_context_load(ctx, progress, FU_CONTEXT_LOAD_FLAG_NONE, &error));
	g_assert_no_error(error);
	return g_steal_pointer(&ctx);
}

/* a 17ef:1121 device with the quirk entry [USB\VID_17EF&PID_1121] applied */
static FuGenesysUsbhubDevice *
test_device_new(FuContext *ctx)
{
	g_autoptr(GError) error = NULL;
	FuGenesysUsbhubDevice *self = g_object_new(FU_TYPE_GENESYS_USBHUB_DEVICE, NULL);
	fu_device_set_context(FU_DEVICE(self), ctx);
	fu_device_set_vid(FU_DEVICE(self), 0x17EF);
	fu_device_set_pid(FU_DEVICE(self), 0x1121);
	fu_device_add_instance_u16(FU_DEVICE(self), "VID", 0x17EF);
	fu_device_add_instance_u16(FU_DEVICE(self), "PID", 0x1121);
	g_assert_true(fu_device_build_instance_id_full(FU_DEVICE(self),
						       FU_DEVICE_INSTANCE_FLAG_QUIRKS,
						       &error,
						       "USB",
						       "VID",
						       "PID",
						       NULL));
	g_assert_no_error(error);
	return self;
}

/* same buffer handling as setup(): 0x20 bytes, zero filled */
#define TEST_BUFSZ 0x20

static void
test_decode(const gchar *hex, guint8 *buf, GError **error)
{
	g_autoptr(GBytes) desc = test_bytes_from_hex(hex);
	g_assert_true(fu_genesys_usbhub_device_get_descriptor_data(desc, buf, TEST_BUFSZ, error));
}

static void
test_1121_static_string(void)
{
	g_autoptr(FuContext) ctx = test_context_new();
	g_autoptr(FuGenesysUsbhubDevice) self = test_device_new(ctx);
	g_autoptr(GError) error = NULL;
	g_autofree gchar *ic = NULL;
	g_autofree gchar *fw = NULL;
	guint8 buf[TEST_BUFSZ] = {0};

	test_decode(RAW_1121_STATIC_0X81, buf, &error);
	g_assert_no_error(error);
	/* UTF-16LE descriptor decoded to the 31-character ASCII static tool string */
	g_assert_cmpmem(buf, 31, EXPECT_STATIC_TEXT, 31);

	g_assert_true(
	    fu_genesys_usbhub_device_get_info_from_static_ts(self, buf, TEST_BUFSZ, &error));
	g_assert_no_error(error);
	ic = fu_struct_genesys_ts_static_get_mask_project_ic_type(self->st_static_ts);
	fw = fu_struct_genesys_ts_static_get_firmware_version(self->st_static_ts);
	g_assert_cmpstr(ic, ==, EXPECT_IC);
	g_assert_cmpstr(fw, ==, EXPECT_FW_VERSION);
	/* IC 3525 / revision 10 */
	g_assert_cmpint(self->spec.chip.model, ==, ISP_MODEL_HUB_GL3525);
	g_assert_cmpint(self->spec.chip.revision, ==, 10);
	/* '8' = brand project tool string, so the 0x86 and 0x8A reads are both attempted */
	g_assert_cmpint(self->tool_string_version, ==, FU_GENESYS_TS_VERSION_BRAND_PROJECT);
	g_assert_cmpint(self->tool_string_version, >=, FU_GENESYS_TS_VERSION_VENDOR_SUPPORT);
}

static void
test_1121_vendor_support_short_string(void)
{
	g_autoptr(FuContext) ctx = test_context_new();
	g_autoptr(FuGenesysUsbhubDevice) self = test_device_new(ctx);
	g_autoptr(GError) error = NULL;
	g_autofree gchar *version = NULL;
	guint8 buf[TEST_BUFSZ] = {0};

	/* 18 significant characters, then NULs: the short form seen on 1121 */
	test_decode(RAW_1121_VENDOR_0X86, buf, &error);
	g_assert_no_error(error);
	g_assert_cmpmem(buf, 18, "010010000000000100", 18);
	for (guint i = 18; i < TEST_BUFSZ; i++)
		g_assert_cmpuint(buf[i], ==, 0);

	/* the real vendor parse used by setup() must accept it */
	g_assert_true(
	    fu_genesys_usbhub_device_get_info_from_vendor_ts(self, buf, TEST_BUFSZ, &error));
	g_assert_no_error(error);
	g_assert_nonnull(self->st_vendor_ts);
	g_assert_cmpuint(self->st_vendor_ts->buf->len, ==, 31);
	version = fu_struct_genesys_ts_vendor_support_get_version(self->st_vendor_ts);
	g_assert_cmpstr(version, ==, "01");
	/* byte 10 = '0': no codesign. byte 15 = '1': the hub declares HID ISP support */
	g_assert_cmpint(fu_struct_genesys_ts_vendor_support_get_codesign_check(self->st_vendor_ts),
			==,
			FU_GENESYS_VS_CODESIGN_CHECK_UNSUPPORTED);
	g_assert_cmpint(fu_struct_genesys_ts_vendor_support_get_hid_isp(self->st_vendor_ts),
			==,
			FU_GENESYS_VS_HID_ISP_SUPPORT);
	g_assert_false(self->has_codesign);
	g_assert_false(self->has_hw_codesign);
	/*
	 * hid_isp is only declared support. Nothing in the parser turns on hid-transport; that
	 * private flag comes from the quirk entry only, and the P34 entry for 1121 does not set it.
	 * The same entry does set strict-project-check and require-hid-proxy.
	 */
	g_assert_false(
	    fu_device_has_private_flag(FU_DEVICE(self), FU_GENESYS_USBHUB_FLAG_HID_TRANSPORT));
	g_assert_true(fu_device_has_private_flag(FU_DEVICE(self),
						 FU_GENESYS_USBHUB_FLAG_STRICT_PROJECT_CHECK));
	g_assert_true(
	    fu_device_has_private_flag(FU_DEVICE(self), FU_GENESYS_USBHUB_FLAG_REQUIRE_HID_PROXY));
}

static void
test_vendor_support_edge_cases(void)
{
	g_autoptr(FuContext) ctx = test_context_new();
	g_autoptr(GError) error = NULL;
	guint8 buf[TEST_BUFSZ] = {0};

	/* a descriptor with no payload is rejected by the helper; setup() ignores that error */
	{
		g_autoptr(GBytes) tiny = test_bytes_from_hex("0203");
		g_assert_false(
		    fu_genesys_usbhub_device_get_descriptor_data(tiny, buf, TEST_BUFSZ, &error));
		g_assert_error(error, FWUPD_ERROR, FWUPD_ERROR_INTERNAL);
		g_clear_error(&error);
	}

	/* a very short string is zero padded to 0x20: the parse succeeds and enables nothing */
	{
		g_autoptr(FuGenesysUsbhubDevice) self = test_device_new(ctx);
		g_autoptr(GBytes) short_desc = test_bytes_from_hex("0a0330003100300030003100");
		g_assert_true(fu_genesys_usbhub_device_get_descriptor_data(short_desc,
									   buf,
									   TEST_BUFSZ,
									   &error));
		g_assert_no_error(error);
		g_assert_true(fu_genesys_usbhub_device_get_info_from_vendor_ts(self,
									       buf,
									       TEST_BUFSZ,
									       &error));
		g_assert_no_error(error);
		g_assert_false(self->has_codesign);
	}

	/* sensitivity control: the same string with byte 10 = '1' must switch codesign on */
	{
		g_autoptr(FuGenesysUsbhubDevice) self = test_device_new(ctx);
		test_decode(RAW_1121_VENDOR_0X86, buf, &error);
		g_assert_no_error(error);
		buf[10] = '1';
		g_assert_true(fu_genesys_usbhub_device_get_info_from_vendor_ts(self,
									       buf,
									       TEST_BUFSZ,
									       &error));
		g_assert_no_error(error);
		g_assert_true(self->has_codesign);
	}

	/* a string starting with "USB" is a legacy reply; the helper reports NOT_SUPPORTED */
	{
		g_autoptr(GBytes) legacy = test_bytes_from_hex("0a035500530042003200"); /* "USB2" */
		g_assert_false(
		    fu_genesys_usbhub_device_get_descriptor_data(legacy, buf, TEST_BUFSZ, &error));
		g_assert_error(error, FWUPD_ERROR, FWUPD_ERROR_NOT_SUPPORTED);
		g_clear_error(&error);
	}
}

static void
test_1121_project_identity(void)
{
	g_autoptr(FuContext) ctx = test_context_new();
	g_autoptr(FuGenesysUsbhubDevice) self = test_device_new(ctx);
	g_autoptr(GError) error = NULL;
	g_autofree gchar *project = NULL;
	g_autofree gchar *ic = NULL;
	g_autofree gchar *project_guid = NULL;
	g_autofree gchar *project_guid_up = NULL;
	g_autofree gchar *instance = NULL;
	g_autofree gchar *expected_guid = NULL;
	g_autoptr(GBytes) device_project = NULL;
	guint8 buf[TEST_BUFSZ] = {0};

	/* static string first: the IC comes from it, as in setup() */
	test_decode(RAW_1121_STATIC_0X81, buf, &error);
	g_assert_no_error(error);
	g_assert_true(
	    fu_genesys_usbhub_device_get_info_from_static_ts(self, buf, TEST_BUFSZ, &error));
	g_assert_no_error(error);

	/* 0x8A: 15 character PROJECT */
	test_decode(RAW_1121_PROJECT_0X8A, buf, &error);
	g_assert_no_error(error);
	g_assert_true(
	    fu_genesys_usbhub_device_get_info_from_project_ts(self, buf, TEST_BUFSZ, &error));
	g_assert_no_error(error);
	project = fu_struct_genesys_ts_brand_project_get_project(self->st_project_ts);
	g_assert_cmpstr(project, ==, EXPECT_PROJECT);
	g_assert_cmpuint(self->st_project_ts->buf->len, ==, strlen(EXPECT_PROJECT));

	/*
	 * Independent expectation of the PROJECT instance ID: GUID of the 15 PROJECT bytes, then
	 * USB\VID_17EF&PID_1121&PROJECT_<GUID> hashed again.
	 */
	project_guid = fwupd_guid_hash_data((const guint8 *)EXPECT_PROJECT,
					    strlen(EXPECT_PROJECT),
					    FWUPD_GUID_FLAG_NONE);
	project_guid_up = g_ascii_strup(project_guid, -1);
	instance = g_strdup_printf("USB\\VID_17EF&PID_1121&PROJECT_%s", project_guid_up);
	expected_guid = fwupd_guid_hash_string(instance);
	g_assert_true(fu_device_build_instance_id(FU_DEVICE(self),
						  &error,
						  "USB",
						  "VID",
						  "PID",
						  "PROJECT",
						  NULL));
	g_assert_no_error(error);
	/* the instance ID is stored as the GUID of its string until the device is converted */
	g_assert_true(fu_device_has_instance_id(FU_DEVICE(self),
						expected_guid,
						FU_DEVICE_INSTANCE_FLAG_QUIRKS));

	/* strict check: device values taken exactly as write_firmware() takes them */
	ic = fu_struct_genesys_ts_static_get_mask_project_ic_type(self->st_static_ts);
	device_project = g_bytes_new(self->st_project_ts->buf->data, self->st_project_ts->buf->len);
	{
		/* payload L1: PROJECT LNV_P34WD40_L10, IC 352510 */
		g_autoptr(GBytes) fw_project =
		    g_bytes_new_static(EXPECT_PROJECT, strlen(EXPECT_PROJECT));
		g_assert_true(fu_genesys_usbhub_device_check_project_compatibility(TRUE,
										   device_project,
										   ic,
										   fw_project,
										   EXPECT_IC,
										   &error));
		g_assert_no_error(error);
	}
	/* other PROJECT (L20, L30), same IC: refused */
	{
		const gchar *others[] = {"LNV_P34WD40_L20", "LNV_P34WD40_L30", "LNV_P40WD40_L10"};
		for (guint i = 0; i < G_N_ELEMENTS(others); i++) {
			g_autoptr(GError) error_local = NULL;
			g_autoptr(GBytes) fw_project =
			    g_bytes_new_static(others[i], strlen(others[i]));
			g_assert_false(
			    fu_genesys_usbhub_device_check_project_compatibility(TRUE,
										 device_project,
										 ic,
										 fw_project,
										 EXPECT_IC,
										 &error_local));
			g_assert_error(error_local, FWUPD_ERROR, FWUPD_ERROR_INVALID_FILE);
		}
	}
	/* same PROJECT, other IC (GL3523-50 payload): refused */
	{
		g_autoptr(GError) error_local = NULL;
		g_autoptr(GBytes) fw_project =
		    g_bytes_new_static(EXPECT_PROJECT, strlen(EXPECT_PROJECT));
		g_assert_false(fu_genesys_usbhub_device_check_project_compatibility(TRUE,
										    device_project,
										    ic,
										    fw_project,
										    "352350",
										    &error_local));
		g_assert_error(error_local, FWUPD_ERROR, FWUPD_ERROR_INVALID_FILE);
	}
	/* blank device identity (never read) is refused, not treated as a match */
	{
		g_autoptr(GError) error_local = NULL;
		g_autoptr(GBytes) fw_project =
		    g_bytes_new_static(EXPECT_PROJECT, strlen(EXPECT_PROJECT));
		const guint8 zeros[15] = {0};
		g_autoptr(GBytes) blank = g_bytes_new_static(zeros, sizeof(zeros));
		g_assert_false(fu_genesys_usbhub_device_check_project_compatibility(TRUE,
										    blank,
										    ic,
										    fw_project,
										    EXPECT_IC,
										    &error_local));
		g_assert_error(error_local, FWUPD_ERROR, FWUPD_ERROR_NOT_SUPPORTED);
	}
	/* a truncated device PROJECT (14 bytes) is refused */
	{
		g_autoptr(GError) error_local = NULL;
		g_autoptr(GBytes) fw_project =
		    g_bytes_new_static(EXPECT_PROJECT, strlen(EXPECT_PROJECT));
		g_autoptr(GBytes) truncated = g_bytes_new_static(EXPECT_PROJECT, 14);
		g_assert_false(fu_genesys_usbhub_device_check_project_compatibility(TRUE,
										    truncated,
										    ic,
										    fw_project,
										    EXPECT_IC,
										    &error_local));
		g_assert_error(error_local, FWUPD_ERROR, FWUPD_ERROR_NOT_SUPPORTED);
	}
}

int
main(int argc, char **argv)
{
	g_test_init(&argc, &argv, NULL);
	g_test_add_func("/g2/1121/static-0x81", test_1121_static_string);
	g_test_add_func("/g2/1121/vendor-support-0x86-short",
			test_1121_vendor_support_short_string);
	g_test_add_func("/g2/1121/vendor-support-edge-cases", test_vendor_support_edge_cases);
	g_test_add_func("/g2/1121/project-0x8A-identity", test_1121_project_identity);
	return g_test_run();
}
