/*
 * physmem - tiny static aarch64 helper to read/write physical addresses via
 * /dev/mem for the osborn mainline first-light initramfs.
 *
 * Only non-System-RAM windows are touched (IMEM 0x146bf000, TCSR 0x1fd3000,
 * PS_HOLD 0x10ac000); CONFIG_DEVMEM=y + CONFIG_STRICT_DEVMEM=y allow those
 * (devmem_is_allowed() only rejects System RAM pages).
 *
 * Build: aarch64-linux-gnu-gcc -static -O2 -s -o physmem physmem.c
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

struct reg { const char *name; uint64_t addr; };

static const struct reg imem_regs[] = {
	{ "SHARED_IMEM_MAGIC",        0x146bf000 },
	{ "SHARED_IMEM_VERSION",      0x146bf004 },
	{ "UEFI_RAM_DUMP_MAGIC",      0x146bf01c },
	{ "DDR_TRAINING_COOKIE",      0x146bf020 },
	{ "ABNORMAL_RESET_OCCURRED",  0x146bf024 },
	{ "RESET_STATUS_REGISTER",    0x146bf028 },
	{ "RPM_SYNC_COOKIE",          0x146bf02c },
	{ "DEBUG_CONFIG",             0x146bf030 },
	{ "DDR_DLOAD_COOKIE",         0x146bf650 },
	{ "RESTART_REASON",           0x146bf65c },
	{ "TCSR_BOOT_MISC_DETECT",    0x01fd3000 },
	{ "PS_HOLD",                  0x010ac000 },
};

static int devmem_fd = -1;

static int read32(uint64_t addr, uint32_t *out)
{
	uint32_t v = 0;
	ssize_t n = pread(devmem_fd, &v, sizeof(v), (off_t)addr);
	if (n != (ssize_t)sizeof(v)) {
		fprintf(stderr, "physmem: read 0x%llx failed: %s\n",
			(unsigned long long)addr, n < 0 ? strerror(errno) : "short read");
		return -1;
	}
	*out = v;
	return 0;
}

static int write32(uint64_t addr, uint32_t v)
{
	ssize_t n = pwrite(devmem_fd, &v, sizeof(v), (off_t)addr);
	if (n != (ssize_t)sizeof(v)) {
		fprintf(stderr, "physmem: write 0x%llx failed: %s\n",
			(unsigned long long)addr, n < 0 ? strerror(errno) : "short write");
		return -1;
	}
	return 0;
}

static int cmd_imem(void)
{
	size_t i;
	for (i = 0; i < sizeof(imem_regs) / sizeof(imem_regs[0]); i++) {
		uint32_t v;
		if (read32(imem_regs[i].addr, &v) == 0)
			printf("%-26s 0x%08llx = 0x%08x\n", imem_regs[i].name,
			       (unsigned long long)imem_regs[i].addr, v);
	}
	return 0;
}

static int parse_u64(const char *s, uint64_t *out)
{
	char *end = NULL;
	unsigned long long v = strtoull(s, &end, 0);
	if (!s[0] || !end || *end)
		return -1;
	*out = v;
	return 0;
}

int main(int argc, char **argv)
{
	uint64_t addr, val = 0;
	uint32_t v32;
	int rc = 1;

	if (argc < 2) {
		fprintf(stderr,
			"usage: physmem imem\n"
			"       physmem r <hexaddr>\n"
			"       physmem w <hexaddr> <value32>\n");
		return 2;
	}
	devmem_fd = open("/dev/mem", O_RDWR | O_SYNC);
	if (devmem_fd < 0) {
		fprintf(stderr, "physmem: open /dev/mem: %s\n", strerror(errno));
		return 1;
	}
	if (!strcmp(argv[1], "imem")) {
		rc = cmd_imem();
	} else if (!strcmp(argv[1], "r") && argc == 3 && parse_u64(argv[2], &addr) == 0) {
		if (read32(addr, &v32) == 0) {
			printf("0x%08llx = 0x%08x\n", (unsigned long long)addr, v32);
			rc = 0;
		}
	} else if (!strcmp(argv[1], "w") && argc == 4 &&
		   parse_u64(argv[2], &addr) == 0 && parse_u64(argv[3], &val) == 0) {
		if (write32(addr, (uint32_t)val) == 0) {
			printf("wrote 0x%08x -> 0x%08llx\n", (uint32_t)val,
			       (unsigned long long)addr);
			rc = 0;
		}
	} else {
		fprintf(stderr, "physmem: bad arguments\n");
		rc = 2;
	}
	close(devmem_fd);
	return rc;
}
