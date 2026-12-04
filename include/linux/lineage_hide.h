/* SPDX-License-Identifier: GPL-2.0 */
/*
 * Scrub custom ROM identifiers out of path strings that procfs shows to
 * application processes.  Only the display string is rewritten in place;
 * file access is not affected.
 */
#ifndef _LINUX_LINEAGE_HIDE_H
#define _LINUX_LINEAGE_HIDE_H

#include <linux/cred.h>
#include <linux/kernel.h>
#include <linux/sched.h>
#include <linux/string.h>
#include <linux/types.h>

#define LINEAGE_HIDE_APP_UID_MIN 10000

static inline bool lineage_hide_active(void)
{
	return current_uid().val >= LINEAGE_HIDE_APP_UID_MIN;
}

static inline void lineage_hide_scrub_rom_names(char *path)
{
	static const char *const rom_names[] = {
		"lineage", "crdroid", "aospa", "pixelexperience",
		"omnirom", "protonaosp",
	};
	size_t i, len;
	char *p;

	if (!path || !lineage_hide_active())
		return;

	for (i = 0; i < ARRAY_SIZE(rom_names); i++) {
		len = strlen(rom_names[i]);
		for (p = path; *p; p++) {
			if (!strncasecmp(p, rom_names[i], len))
				p[len - 1] = 'x';
		}
	}
}

#endif /* _LINUX_LINEAGE_HIDE_H */
