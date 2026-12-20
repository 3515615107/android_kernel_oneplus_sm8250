/* SPDX-License-Identifier: GPL-2.0 */
/*
 * Scrub LineageOS identifiers out of path strings that procfs shows to
 * application processes, following SUSFS visibility rules.  Only the display
 * string is rewritten in place; file access is not affected.
 */
#ifndef _LINUX_LINEAGE_HIDE_H
#define _LINUX_LINEAGE_HIDE_H

#include <linux/types.h>

#ifdef CONFIG_KSU_SUSFS_LINEAGE_HIDE
#include <linux/cred.h>
#include <linux/kernel.h>
#include <linux/sched.h>
#include <linux/string.h>
#ifdef CONFIG_KSU_SUSFS
#include <linux/susfs_def.h>
#endif
#if defined(CONFIG_KSU_SUSFS) && defined(CONFIG_KSU_SUSFS_SUS_PATH)
extern bool susfs_is_uid_allowed_for_sus_path(uid_t uid);
#endif

#define LINEAGE_HIDE_APP_UID_MIN 10000
#endif /* CONFIG_KSU_SUSFS_LINEAGE_HIDE */

static inline bool lineage_hide_active(void)
{
#ifdef CONFIG_KSU_SUSFS_LINEAGE_HIDE
#ifdef CONFIG_KSU_SUSFS
	if (!susfs_is_current_proc_umounted_app())
		return false;
#ifdef CONFIG_KSU_SUSFS_SUS_PATH
	if (susfs_is_uid_allowed_for_sus_path(current_uid().val % 100000))
		return false;
#endif
	return true;
#else
	return current_uid().val >= LINEAGE_HIDE_APP_UID_MIN;
#endif
#else
	return false;
#endif
}

static inline void lineage_hide_scrub_rom_names(char *path)
{
#ifdef CONFIG_KSU_SUSFS_LINEAGE_HIDE
	char *p;

	if (!path || !lineage_hide_active())
		return;

	for (p = path; *p; p++) {
		if (!strncmp(p, "lineage", 7)) {
			memcpy(p, "unknown", 7);
			p += 6;
		} else if (!strncmp(p, "Lineage", 7)) {
			memcpy(p, "Unknown", 7);
			p += 6;
		}
	}
#else
	(void)path;
#endif
}

#endif /* _LINUX_LINEAGE_HIDE_H */
