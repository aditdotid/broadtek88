/* SPDX-License-Identifier: MIT */
/* See bt_page.h. */
#include "bt_page.h"

/* Compare the window against one template. Wildcard positions are skipped, so
 * the same mask works for both directions. */
static int window_matches(const uint8_t *p, const struct bt_page_patch *patch, const uint8_t *tmpl)
{
    if (patch->mask == NULL) {
        for (size_t i = 0; i < patch->length; i++)
            if (p[i] != tmpl[i])
                return 0;
        return 1;
    }
    for (size_t i = 0; i < patch->length; i++)
        if (patch->mask[i] == 0x00 && p[i] != tmpl[i])
            return 0;
    return 1;
}

/* Write one template over the window. Wildcard positions keep what the page
 * holds, which is how the call displacement survives a round trip. */
static void window_stamp(uint8_t *p, const struct bt_page_patch *patch, const uint8_t *tmpl)
{
    if (patch->mask == NULL) {
        for (size_t i = 0; i < patch->length; i++)
            p[i] = tmpl[i];
        return;
    }
    for (size_t i = 0; i < patch->length; i++)
        if (patch->mask[i] == 0x00)
            p[i] = tmpl[i];
}

static int sweep(uint8_t *page, size_t page_size, const struct bt_page_patch *patch,
                 const uint8_t *from, const uint8_t *to, int write)
{
    int sites = 0;

    for (size_t off = 0; off + patch->length <= page_size; off++) {
        uint8_t *here = page + off;
        if (!window_matches(here, patch, from))
            continue;
        if (write)
            window_stamp(here, patch, to);
        sites++;
        off += patch->length - 1;   /* do not re-match inside the site */
    }
    return sites;
}

int bt_page_apply(uint8_t *page, size_t page_size,
                  const struct bt_page_patch *patches, size_t count)
{
    int total = 0;

    if (page == NULL || patches == NULL)
        return 0;
    for (size_t p = 0; p < count; p++) {
        if (patches[p].length == 0 || patches[p].length > page_size)
            continue;
        total += sweep(page, page_size, &patches[p], patches[p].find, patches[p].repl, 1);
    }
    return total;
}

int bt_page_restore(uint8_t *page, size_t page_size,
                    const struct bt_page_patch *patches, size_t count)
{
    int total = 0;

    if (page == NULL || patches == NULL)
        return 0;
    for (size_t p = 0; p < count; p++) {
        if (patches[p].length == 0 || patches[p].length > page_size)
            continue;
        total += sweep(page, page_size, &patches[p], patches[p].repl, patches[p].find, 1);
    }
    return total;
}

int bt_page_count(const uint8_t *page, size_t page_size, const struct bt_page_patch *patch)
{
    if (page == NULL || patch == NULL || patch->length == 0 || patch->length > page_size)
        return 0;
    return sweep((uint8_t *)page, page_size, patch, patch->find, patch->repl, 0);
}