// The switch in the battery chip that stops charging while the Mac runs from the charger. Anybody may read it, only root may change it.
#pragma once
#include <IOKit/IOKitLib.h>
#include <stdbool.h>
#include <string.h>
typedef struct { uint32_t key; struct { uint8_t a, b, c, r; uint16_t rel; } v; struct { uint16_t v, l; uint32_t c, g, m; } p; struct { uint32_t size, type; uint8_t attr; } i; uint8_t result, status, data8; uint32_t data32; uint8_t bytes[32]; } DHSmc;
static inline io_connect_t dh_smc_open(void) {
    io_connect_t c = 0; io_service_t s = IOServiceGetMatchingService(0, IOServiceMatching("AppleSMC"));
    if (s) { IOServiceOpen(s, mach_task_self(), 0, &c); IOObjectRelease(s); }
    return c;
}
static inline bool dh_smc_call(io_connect_t c, DHSmc *in, DHSmc *out) { size_t z = sizeof *out; memset(out, 0, z); return IOConnectCallStructMethod(c, 2, in, sizeof *in, out, &z) == 0 && out->result == 0; }
static inline uint32_t dh_smc_key(const char *k) { return (uint32_t)k[0] << 24 | (uint32_t)k[1] << 16 | (uint32_t)k[2] << 8 | (uint32_t)k[3]; }
// The number of bytes, or 0 when this Mac doesn't have it.
static inline uint32_t dh_smc_read(io_connect_t c, const char *k, uint8_t *to) {
    DHSmc q = { .key = dh_smc_key(k), .data8 = 9 }, o; if (!dh_smc_call(c, &q, &o) || o.i.size == 0 || o.i.size > 32) return 0;
    uint32_t n = o.i.size; DHSmc r = { .key = q.key, .data8 = 5 }; r.i.size = n; if (!dh_smc_call(c, &r, &o)) return 0;
    memcpy(to, o.bytes, n); return n;
}
static inline bool dh_smc_write(io_connect_t c, const char *k, const uint8_t *b, uint32_t n) {
    uint8_t had[32]; if (dh_smc_read(c, k, had) != n) return false;
    if (!memcmp(had, b, n)) return true;
    DHSmc q = { .key = dh_smc_key(k), .data8 = 6 }, o; q.i.size = n; memcpy(q.bytes, b, n);
    return dh_smc_call(c, &q, &o) && dh_smc_read(c, k, had) == n && !memcmp(had, b, n); // read it back, so "done" means done
}
// 0: this Mac has no such switch. 1: newer Macs. 2: older ones.
static inline int dh_smc_kind(io_connect_t c) { uint8_t b[32]; return dh_smc_read(c, "CHTE", b) == 4 ? 1 : dh_smc_read(c, "CH0B", b) == 1 && dh_smc_read(c, "CH0C", b) == 1 ? 2 : 0; }
static inline bool dh_smc_hold(io_connect_t c, bool hold) {
    switch (dh_smc_kind(c)) {
        case 1: { uint8_t b[4] = { hold }; return dh_smc_write(c, "CHTE", b, 4); }
        case 2: { uint8_t b = hold ? 2 : 0; return dh_smc_write(c, "CH0B", &b, 1) & dh_smc_write(c, "CH0C", &b, 1); }
        default: return false;
    }
}
