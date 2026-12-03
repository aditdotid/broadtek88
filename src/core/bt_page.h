/* SPDX-License-Identifier: MIT */
/* Byte patches for code pages, with optional wildcards.
 *
 * Why wildcards: the two bluetoothd capability call sites are build-stable
 * except for the 4-byte displacement of the call between them, so one masked
 * window covers a whole macOS point release family instead of one build. A
 * wildcard byte is never written back, so a pattern cannot change a byte it
 * did not intend to (the call keeps pointing where its build pointed it).
 *
 * Freestanding C: no libc, no kernel headers, so the same code runs in the kext
 * and in the userspace test.
 */
#ifndef BT_PAGE_H
#define BT_PAGE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
/* The engine is C and lives in its own object; without this the C++ callers
 * ask for mangled names and the kext links with them undefined. */
extern "C" {
#endif

/* mask[i] == 0x00: page[i] must equal find[i].
 * mask[i] == 0xff: page[i] is not compared, and the write keeps the page's
 *                  byte instead of repl[i]. */
struct bt_page_patch {
    const uint8_t *find;
    const uint8_t *mask;   /* NULL means every byte must match */
    const uint8_t *repl;
    size_t length;
    const char *what;      /* for logging; may be NULL */
};

/* Replace every `find` in page with `repl`, keeping wildcard bytes. Returns the
 * number of sites written. */
int bt_page_apply(uint8_t *page, size_t page_size,
                  const struct bt_page_patch *patches, size_t count);

/* Undo the same patches: find `repl`, write `find` back. Wildcard bytes are
 * kept in both directions, so a page survives apply/restore/apply. */
int bt_page_restore(uint8_t *page, size_t page_size,
                    const struct bt_page_patch *patches, size_t count);

/* How many sites of one patch the page holds, without writing anything. */
int bt_page_count(const uint8_t *page, size_t page_size, const struct bt_page_patch *patch);

#ifdef __cplusplus
}
#endif

#endif /* BT_PAGE_H */