// Native id allocation: a dense table of generations, free indexes kept in a
// min-heap so the lowest is reused first, and indexes freed in a frame held
// back until it is committed.
#include "vxui.h"

#include <stdio.h>
#include <stdlib.h>

struct vxui_ids {
    uint8_t *generation; // per index
    uint8_t *live;       // per index
    uint32_t size;       // indexes handed out so far, index 0 included
    uint32_t cap;
    uint32_t *heap;      // free indexes, lowest first
    uint32_t heap_len;
    uint32_t heap_cap;
    uint32_t *pending;   // indexes freed since the last commit
    uint32_t pending_len;
    uint32_t pending_cap;
    int64_t live_count;
};

static void fail(const char *message) {
    fprintf(stderr, "vxui: %s\n", message);
    abort();
}

static void *grow(void *p, uint32_t *cap, size_t item) {
    uint32_t n = *cap == 0 ? 64 : *cap * 2;
    void *q = realloc(p, (size_t)n * item);
    if (q == NULL) fail("out of memory for native ids");
    *cap = n;
    return q;
}

vxui_ids *vxui_ids_new(void) {
    vxui_ids *t = calloc(1, sizeof *t);
    if (t == NULL) fail("out of memory for native ids");
    t->size = 1; // index 0 is the root view and never handed out
    return t;
}

void vxui_ids_delete(vxui_ids *t) {
    if (t == NULL) return;
    free(t->generation);
    free(t->live);
    free(t->heap);
    free(t->pending);
    free(t);
}

static void heap_push(vxui_ids *t, uint32_t index) {
    if (t->heap_len == t->heap_cap) t->heap = grow(t->heap, &t->heap_cap, sizeof *t->heap);
    uint32_t i = t->heap_len++;
    while (i > 0) {
        uint32_t parent = (i - 1) / 2;
        if (t->heap[parent] <= index) break;
        t->heap[i] = t->heap[parent];
        i = parent;
    }
    t->heap[i] = index;
}

static uint32_t heap_pop(vxui_ids *t) {
    uint32_t top = t->heap[0];
    uint32_t last = t->heap[--t->heap_len];
    uint32_t i = 0;
    for (;;) {
        uint32_t child = 2 * i + 1;
        if (child >= t->heap_len) break;
        if (child + 1 < t->heap_len && t->heap[child + 1] < t->heap[child]) child++;
        if (last <= t->heap[child]) break;
        t->heap[i] = t->heap[child];
        i = child;
    }
    if (t->heap_len > 0) t->heap[i] = last;
    return top;
}

uint32_t vxui_id_alloc(vxui_ids *t) {
    uint32_t index;
    if (t->heap_len > 0) {
        index = heap_pop(t);
        t->generation[index]++;
    } else {
        if (t->size > VXUI_ID_INDEX) fail("every native id index is live");
        index = t->size++;
        if (index >= t->cap) {
            uint32_t cap = t->cap;
            t->generation = grow(t->generation, &cap, 1);
            cap = t->cap;
            t->live = grow(t->live, &cap, 1);
            for (uint32_t i = t->cap; i < cap; i++) {
                t->generation[i] = 0;
                t->live[i] = 0;
            }
            t->cap = cap;
        }
    }
    t->live[index] = 1;
    t->live_count++;
    return (uint32_t)t->generation[index] << 24 | index;
}

bool vxui_id_live(const vxui_ids *t, uint32_t id) {
    uint32_t index = id & VXUI_ID_INDEX;
    return index != 0 && index < t->size && t->live[index] && t->generation[index] == id >> 24;
}

bool vxui_id_free(vxui_ids *t, uint32_t id) {
    if (!vxui_id_live(t, id)) return false;
    uint32_t index = id & VXUI_ID_INDEX;
    t->live[index] = 0;
    t->live_count--;
    if (t->pending_len == t->pending_cap) t->pending = grow(t->pending, &t->pending_cap, sizeof *t->pending);
    t->pending[t->pending_len++] = index;
    return true;
}

void vxui_ids_commit(vxui_ids *t) {
    for (uint32_t i = 0; i < t->pending_len; i++) heap_push(t, t->pending[i]);
    t->pending_len = 0;
}

int64_t vxui_ids_live_count(const vxui_ids *t) {
    return t->live_count;
}
