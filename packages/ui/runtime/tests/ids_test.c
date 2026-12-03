// Tests of native id allocation, generations and reuse.
#include "../vxui.h"
#include "check.h"

// Checks that fresh ids count up from index 1 with generation 0.
static void test_fresh_ids(void) {
    vxui_ids *t = vxui_ids_new();
    for (uint32_t i = 1; i <= 100; i++) CHECK(vxui_id_alloc(t) == i);
    CHECK(vxui_ids_live_count(t) == 100);
    CHECK(vxui_id_live(t, 1) && vxui_id_live(t, 100));
    CHECK(!vxui_id_live(t, 0) && !vxui_id_live(t, 101));
    CHECK(!vxui_id_live(t, 1u << 24 | 1));
    vxui_ids_delete(t);
}

// Checks that a freed index is reused only after a commit, with its generation bumped.
static void test_reuse_after_commit(void) {
    vxui_ids *t = vxui_ids_new();
    uint32_t a = vxui_id_alloc(t);
    uint32_t b = vxui_id_alloc(t);
    CHECK(vxui_id_free(t, a));
    CHECK(!vxui_id_live(t, a) && vxui_id_live(t, b));
    CHECK(vxui_ids_live_count(t) == 1);
    uint32_t c = vxui_id_alloc(t);
    CHECK(c == 3); // a's index is held back until the frame is committed
    vxui_ids_commit(t);
    uint32_t d = vxui_id_alloc(t);
    CHECK((d & VXUI_ID_INDEX) == (a & VXUI_ID_INDEX));
    CHECK(d >> 24 == 1 && d != a);
    CHECK(vxui_id_live(t, d) && !vxui_id_live(t, a));
    vxui_ids_delete(t);
}

// Checks that freeing a stale or unknown id fails and changes nothing.
static void test_stale_free(void) {
    vxui_ids *t = vxui_ids_new();
    uint32_t a = vxui_id_alloc(t);
    CHECK(vxui_id_free(t, a));
    CHECK(!vxui_id_free(t, a));
    vxui_ids_commit(t);
    uint32_t b = vxui_id_alloc(t);
    CHECK(!vxui_id_free(t, a));
    CHECK(vxui_id_live(t, b));
    CHECK(!vxui_id_free(t, 0) && !vxui_id_free(t, 999));
    CHECK(vxui_ids_live_count(t) == 1);
    vxui_ids_delete(t);
}

// Checks that the lowest free index is reused first.
static void test_lowest_first(void) {
    vxui_ids *t = vxui_ids_new();
    uint32_t ids[10];
    for (int i = 0; i < 10; i++) ids[i] = vxui_id_alloc(t);
    vxui_id_free(t, ids[7]);
    vxui_id_free(t, ids[2]);
    vxui_id_free(t, ids[9]);
    vxui_id_free(t, ids[4]);
    vxui_ids_commit(t);
    CHECK((vxui_id_alloc(t) & VXUI_ID_INDEX) == 3);
    CHECK((vxui_id_alloc(t) & VXUI_ID_INDEX) == 5);
    CHECK((vxui_id_alloc(t) & VXUI_ID_INDEX) == 8);
    CHECK((vxui_id_alloc(t) & VXUI_ID_INDEX) == 10);
    CHECK(vxui_id_alloc(t) == 11);
    vxui_ids_delete(t);
}

// Checks that the generation wraps after 256 reuses and an id is never 0.
static void test_generation_wraps(void) {
    vxui_ids *t = vxui_ids_new();
    uint32_t first = vxui_id_alloc(t);
    uint32_t id = first;
    for (int i = 1; i <= 256; i++) {
        CHECK(vxui_id_free(t, id));
        vxui_ids_commit(t);
        id = vxui_id_alloc(t);
        CHECK(id != 0 && (id & VXUI_ID_INDEX) == 1);
        CHECK(id >> 24 == (uint32_t)(i & 0xff));
    }
    CHECK(id == first);
    vxui_ids_delete(t);
}

// Checks many allocations and frees against a plain model.
static void test_against_model(void) {
    vxui_ids *t = vxui_ids_new();
    static uint32_t live[5000];
    int n = 0;
    uint64_t seed = 12345;
    for (int step = 0; step < 50000; step++) {
        seed = seed * 6364136223846793005u + 1442695040888963407u;
        uint32_t r = (uint32_t)(seed >> 33);
        if (n < 5000 && (n == 0 || r % 3 != 0)) {
            uint32_t id = vxui_id_alloc(t);
            bool fresh = true;
            for (int i = 0; i < n; i++) fresh = fresh && (live[i] & VXUI_ID_INDEX) != (id & VXUI_ID_INDEX);
            CHECK(fresh);
            live[n++] = id;
        } else {
            int k = (int)(r % (uint32_t)n);
            CHECK(vxui_id_free(t, live[k]));
            live[k] = live[--n];
        }
        if (r % 7 == 0) vxui_ids_commit(t);
        if (step % 5000 == 0) {
            for (int i = 0; i < n; i++) CHECK(vxui_id_live(t, live[i]));
        }
    }
    CHECK(vxui_ids_live_count(t) == n);
    vxui_ids_delete(t);
}

int main(void) {
    RUN(test_fresh_ids);
    RUN(test_reuse_after_commit);
    RUN(test_stale_free);
    RUN(test_lowest_first);
    RUN(test_generation_wraps);
    RUN(test_against_model);
    return finish();
}
