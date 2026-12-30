// bbspoof for the Intel iPhone 7 / 7 Plus (D101 / D111, ICE16 modem) on iOS 26.7.5. From the iPad port's bbspoof2.c (same load slot, same
// all-or-nothing table, off file and restart-loop safety, see there), plus what the 18 port's bbspoof.c does inside CommCenter itself:
//  - carrier PRI: the ICE16 modem gives LTE only with the iPhone 7's own carrier file; when the bundle names none, use /usr/share/bbspoof/pri/<bundle>/
//  - GRI: the same for the global radio settings file (/usr/share/bbspoof/gri)
//  - bundle links: when CarrierDefault.bundle does not exist, the system Default.bundle
//  - never send the LTE band list (iOS 15 does not send one to this modem either)
// The Qualcomm iPhone 7 / 7 Plus (D10 / D11, built with -DQC) need none of these four: there it is only the table and the board check, as on 18.
// Addresses are for this port's CommCenter 26.7.5; the first words of every place are checked before anything is changed.
#include <stdint.h>
#include <stddef.h>
extern int strcmp(const char *, const char *);
extern void *memcpy(void *, const void *, size_t);
extern int memcmp(const void *, const void *, size_t);
extern int open(const char *, int, ...);
extern long read(int, void *, size_t);
extern long write(int, const void *, size_t);
extern int close(int);
extern int fsync(int);
extern int mkdir(const char *, unsigned short);
extern int sysctlbyname(const char *, void *, size_t *, void *, size_t);
extern void syslog(int, const char *, ...);
extern int snprintf(char *, size_t, const char *, ...);
extern int mach_vm_protect(unsigned, uint64_t, uint64_t, int, int);
extern unsigned mach_task_self_;
extern void sys_icache_invalidate(void *, size_t);
extern const char *getprogname(void);
extern const void *_dyld_get_shared_cache_range(size_t *);
extern void *dlsym(void *, const char *);
extern int access(const char *, int);
extern char *realpath(const char *, char *);
extern unsigned _dyld_image_count(void);
extern const char *_dyld_get_image_name(unsigned);
extern const void *_dyld_get_image_header(unsigned);
#include "table.h"                                  // static const uint32_t table[] = patch.bin

#ifdef TEST
extern uint8_t *test_cc; extern const char *test_share;
extern char *test_dir; extern uint64_t test_base; extern size_t test_len; extern int test_fail_at; extern long test_boottime;
static int protects;
static int vmprot(uint64_t a, uint64_t n, int p) { if ((p & 2) && test_fail_at && ++protects == test_fail_at) return 5; return mach_vm_protect(mach_task_self_, a, n, 0, p); }
static long boottime(void) { return test_boottime; }
#define WDIR test_dir
#else
static int vmprot(uint64_t a, uint64_t n, int p) { return mach_vm_protect(mach_task_self_, a, n, 0, p); }
static long boottime(void) { struct { long s; long us; } bt = {0, 0}; size_t n = sizeof bt; return sysctlbyname("kern.boottime", &bt, &n, 0, 0) ? 0 : bt.s; }
#define WDIR "/private/var/logs/WirelessLibraryLogs/bbspoof/"   // a folder CommCenter's sandbox lets it read, write and delete in
#endif
#define CACHE_BASE 0x180000000ull
#define PG 0x4000ull

static int dirok;
static void path(char *p, const char *n) { snprintf(p, 160, "%s%s", WDIR, n); }
static void note(const char *m, long v) {          // syslog, plus a status file
    char b[200], p[160]; int n = snprintf(b, sizeof b, "bbspoof: %s (%ld)\n", m, v);
    syslog(3, "%s", b);
    if (!dirok) return;
    path(p, "status"); int fd = open(p, 0x1 | 0x8 | 0x200, 0644);   // O_WRONLY|O_APPEND|O_CREAT
    if (fd >= 0) { write(fd, b, (size_t)n); close(fd); }
}
static int exists(const char *n) { char p[160]; path(p, n); int fd = open(p, 0); if (fd < 0) return 0; close(fd); return 1; }

// boots file: up to 3 lines "<boot time, seconds> <CommCenter starts in that boot>", oldest first
#define LOOPSECS 900
#define MAXSTARTS 5
static int allowed(void) {
    long bt = boottime(); if (!bt) { note("no boot time, safety check skipped", 0); return 1; }
    long t[4] = {0}, s[4] = {0}; int n = 0; char b[200], p[160]; path(p, "boots");
    int fd = open(p, 0);
    if (fd >= 0) {
        long r = read(fd, b, sizeof b - 1); close(fd); if (r < 0) r = 0; b[r] = 0;
        for (char *q = b; *q && n < 3; ) {
            long x = 0, y = 0; int dx = 0, dy = 0;
            while (*q >= '0' && *q <= '9') { x = x * 10 + (*q++ - '0'); dx++; }
            if (*q == ' ') q++;
            while (*q >= '0' && *q <= '9') { y = y * 10 + (*q++ - '0'); dy++; }
            while (*q && *q != '\n') q++;
            if (*q) q++;
            if (dx && dy) { t[n] = x; s[n] = y; n++; } else break;
        }
    }
    int ok = 1;
    if (n && bt - t[n - 1] <= 5 && t[n - 1] - bt <= 5) {      // same boot: CommCenter started again
        if (++s[n - 1] > MAXSTARTS) ok = 0;
    } else {                                              // new boot
        if (n == 3) { t[0] = t[1]; s[0] = s[1]; t[1] = t[2]; s[1] = s[2]; n = 2; }
        t[n] = bt; s[n] = 1; n++;
        if (n == 3 && bt - t[0] < LOOPSECS) ok = 0;
    }
    if (!ok && n && bt - t[n - 1] <= 5 && s[n - 1] == 1) s[n - 1] = MAXSTARTS + 1;   // a loop-stopped boot stays off on CommCenter restarts
    int k = 0; for (int i = 0; i < n; i++) k += snprintf(b + k, sizeof b - (size_t)k, "%ld %ld\n", t[i], s[i]);
    fd = open(p, 0x1 | 0x200 | 0x400, 0644);              // O_WRONLY|O_CREAT|O_TRUNC
    if (fd < 0) { note("cannot write the safety file, staying off", 0); return 0; }
    write(fd, b, (size_t)k); fsync(fd); close(fd);
    if (!ok) note(s[n - 1] > MAXSTARTS && n < 3 ? "off: CommCenter restarted too often in this boot" : "off: CommCenter restarted too often in this boot, or 3rd boot within 15 minutes", s[n - 1]);
    return ok;
}

// table: "BBS1", u32 records, then per record u64 address, u32 words, u32 0, old words, new words (addresses without slide, ascending)
struct rec { uint64_t a; uint32_t n, z; uint32_t w[]; };
static const struct rec *next(const struct rec *r) { return (const struct rec *)(r->w + 2 * r->n); }
static int put(const struct rec *r, uint64_t slide, int new) {
    uint64_t a = r->a + slide, p = a & ~(PG - 1), l = ((a + 4ull * r->n + PG - 1) & ~(PG - 1)) - p;
    int k = vmprot(p, l, 1 | 2 | 0x10); if (k) return k;
    memcpy((void *)a, r->w + (new ? r->n : 0), 4ull * r->n);
    k = vmprot(p, l, 1 | 4); sys_icache_invalidate((void *)a, 4ull * r->n);
    return k;
}
static int apply_table(const uint32_t *tab, long n) {
    uint32_t c = n >= 8 ? tab[1] : 0;
    if (n < 16 || tab[0] != 0x31534242 || !c || c > 1000) { note("off: bad table", n); return -1; }
    size_t len = 0; uint64_t base = (uint64_t)_dyld_get_shared_cache_range(&len);
#ifdef TEST
    base = test_base; len = test_len;
#endif
    if (!base) { note("off: no shared cache", 0); return -1; }
    uint64_t slide = base - CACHE_BASE, end = (uint64_t)tab + (uint64_t)n;
    const struct rec *r = (const struct rec *)(tab + 2);
    for (uint32_t i = 0; i < c; i++, r = next(r)) {
        if ((uint64_t)r + 16 > end || !r->n || r->n > 1000 || (uint64_t)next(r) > end || (r->a & 3) || r->a < CACHE_BASE || r->a + 4ull * r->n > CACHE_BASE + len) { note("off: bad record", i); return -1; }
        if (memcmp((void *)(r->a + slide), r->w, 4ull * r->n)) { note("off: this system file is not the expected one, record", i); return -1; }
    }
    if ((uint64_t)r != end) { note("off: table length", n); return -1; }
    r = (const struct rec *)(tab + 2);
    for (uint32_t i = 0; i < c; i++, r = next(r)) {
        int k = put(r, slide, 1);
        if (k) {
            note("change refused, undoing; error", k);
            const struct rec *q = (const struct rec *)(tab + 2); for (uint32_t j = 0; j <= i; j++, q = next(q)) put(q, slide, 0);
            return -1;
        }
    }
    note("modem switched on, changes", c); return 0;
}
#ifndef QC
// ---- CommCenter itself (static address 0x100000000)
#ifdef TEST
#define SHARE test_share
static uint8_t *cc_base(void) { return test_cc; }
#else
#define SHARE "/usr/share/bbspoof"
static uint8_t *cc_base(void) {
    for (unsigned i = 0, n = _dyld_image_count(); i < n; i++) {
        const char *nm = _dyld_get_image_name(i); int l = 0; while (nm && nm[l]) l++;
        if (l > 11 && !strcmp(nm + l - 11, "/CommCenter")) return (uint8_t *)_dyld_get_image_header(i);
    }
    return 0;
}
#endif
#define ANY ((void *)-2)      // RTLD_DEFAULT
#define UTF8 0x08000100
typedef void *(*mkstr_t)(void *, const char *, unsigned);
typedef void (*rel_t)(const void *);
typedef void *(*assign_t)(void *, const char *);
#define ASSIGN "_ZNSt3__112basic_stringIcNS_11char_traitsIcEENS_9allocatorIcEEE6assignEPKc"

// The first four instructions of each hooked function, then on to its fifth; the slots hold that address.
uint64_t slot_pri, slot_gri, slot_link1, slot_link2;
#define TRAMP(n, a, b, c, d) __asm__(".text\n.p2align 2\n_tramp_" #n ":\n.long " #a "," #b "," #c "," #d "\nadrp x16,_slot_" #n "@PAGE\nldr x16,[x16,_slot_" #n "@PAGEOFF]\nbr x16\n");
TRAMP(pri, 0xd503237f, 0xd10143ff, 0xa9015ff8, 0xa90257f6)
TRAMP(gri, 0xd503237f, 0xd10283ff, 0xa9046ffc, 0xa90567fa)
TRAMP(link1, 0xd503237f, 0xd10183ff, 0xa9044ff4, 0xa9057bfd)
TRAMP(link2, 0xd503237f, 0xd10203ff, 0xa9064ff4, 0xa9077bfd)

// Carrier PRI lookup (out, name key, version key, type, bundle folder, lookup) -> found
struct priout { void **ver; void **name; void *dir; uint8_t *type; };
extern int tramp_pri(struct priout *, void *, void *, uint64_t, void *, void *);
static int cf_is(void *cf, const char *want) {
    int (*gs)(const void *, char *, long, unsigned) = dlsym(ANY, "CFStringGetCString"); char b[64];
    return cf && gs && gs(cf, b, sizeof b, UTF8) && !strcmp(b, want);
}
// "<name>\n<version>\n" -> two strings inside b
static int two(const char *path, char *b, long n, char **nm, char **ver) {
    int fd = open(path, 0); if (fd < 0) return 0;
    long r = read(fd, b, (size_t)n - 1); close(fd); if (r <= 0) return 0; b[r] = 0;
    char *q = b; *nm = b; while (*q && *q != '\n') q++; if (!*q) return 0; *q++ = 0;
    *ver = q; while (*q && *q != '\n') q++; *q = 0;
    return **nm && **ver;
}
static int h_pri(struct priout *o, void *nk, void *vk, uint64_t type, void *dir, void *fn) {
    int r = tramp_pri(o, nk, vk, type, dir, fn) & 1;
    if (r || !cf_is(nk, "DerPriFileName")) return r;
    const uint8_t *sb = dir; const char *path = (sb[23] & 0x80) ? *(const char **)dir : (const char *)dir;   // std::string
    if (!path || !path[0]) return r;
    char lk[1024]; const char *real = realpath(path, lk) ? lk : path, *base = real;    // through the links to the bundle's own folder
    for (const char *q = real; *q; q++) if (*q == '/' && q[1]) base = q + 1;
    int bl = 0; while (base[bl] && base[bl] != '/') bl++;
    char ours[256], pf[300], buf[160], *nm, *ver; snprintf(ours, sizeof ours, "%s/pri/%.*s", SHARE, bl, base); snprintf(pf, sizeof pf, "%s/pri", ours);
    if (!two(pf, buf, sizeof buf, &nm, &ver)) { syslog(5, "bbspoof: PRI: none for %.*s", bl, base); return r; }
    mkstr_t mk = dlsym(ANY, "CFStringCreateWithCString"); rel_t rel = dlsym(ANY, "CFRelease"); assign_t as = dlsym(ANY, ASSIGN);
    if (!mk || !rel || !as) return r;
    if (*o->name) rel(*o->name);
    if (*o->ver) rel(*o->ver);
    *o->name = mk(0, nm, UTF8); *o->ver = mk(0, ver, UTF8); as(o->dir, ours); *o->type = (uint8_t)type;
    syslog(5, "bbspoof: PRI: %s %s from %s", nm, ver, ours);
    return 1;
}

// GRI lookup (ctx, name key, version key, bundle: 1 carrier 4 default, format: 2 DerGriFileName 1 GRIFileName, out) -> found
extern int tramp_gri(void *, void *, void *, int, int, void *);
#define CC_GRISET 0x1006e9accull                // moves {name, version, format} into out
static int h_gri(void *ctx, void *k1, void *k2, int type, int fmt, void *out) {
    int r = tramp_gri(ctx, k1, k2, type, fmt, out) & 1;
    if (r || type != 4 || fmt != 1) return r;
    char pf[200], buf[200], *nm, *ver; snprintf(pf, sizeof pf, "%s/gri", SHARE);
    if (!two(pf, buf, sizeof buf, &nm, &ver)) return r;
    mkstr_t mk = dlsym(ANY, "CFStringCreateWithCString"); rel_t rel = dlsym(ANY, "CFRelease"); if (!mk || !rel) return r;
    struct { void *name, *ver; uint8_t fmt; } t = { mk(0, nm, UTF8), mk(0, ver, UTF8), (uint8_t)fmt };
    ((void (*)(void *, void *))(cc_base() + (CC_GRISET - 0x100000000ull)))(out, &t);
    if (t.name) rel(t.name);
    if (t.ver) rel(t.ver);
    syslog(5, "bbspoof: GRI: %s %s", nm, ver);
    return 1;
}

// Bundle link path (type, slot) -> std::string; two copies of the same function. Type 4 = CarrierDefault.bundle.
typedef struct { uint64_t a, b, c; } str24;
extern str24 tramp_link1(int, int), tramp_link2(int, int);
static str24 fixlink(str24 r, int type) {
    if (type != 4) return r;
    const char *p = (int64_t)r.c < 0 ? (const char *)r.a : (const char *)&r;
    assign_t as = dlsym(ANY, ASSIGN);
    if (access(p, 0) && as) as(&r, "/System/Library/Carrier Bundles/iPhone/Default.bundle");
    return r;
}
static str24 h_link1(int t, int s) { return fixlink(tramp_link1(t, s), t); }
static str24 h_link2(int t, int s) { return fixlink(tramp_link2(t, s), t); }

static const struct { uint32_t a, n, w[4]; void *f; uint64_t *slot; } ccp[] = {
    { 0x6e2644, 4, { 0xd503237f, 0xd10143ff, 0xa9015ff8, 0xa90257f6 }, (void *)h_pri, &slot_pri },
    { 0x6e7c48, 4, { 0xd503237f, 0xd10283ff, 0xa9046ffc, 0xa90567fa }, (void *)h_gri, &slot_gri },
    { 0x7da5c0, 4, { 0xd503237f, 0xd10183ff, 0xa9044ff4, 0xa9057bfd }, (void *)h_link1, &slot_link1 },
    { 0x06255c, 4, { 0xd503237f, 0xd10203ff, 0xa9064ff4, 0xa9077bfd }, (void *)h_link2, &slot_link2 },
    { 0x279be8, 1, { 0xd63f0100 }, 0, 0 },      // the band list call to the driver -> nothing
};
#define NCC (int)(sizeof ccp / sizeof *ccp)
static int ccput(int i, uint8_t *b, int new) {
    uint32_t *t = (uint32_t *)(b + ccp[i].a), w[4] = { 0xd503201f }; uint64_t p = (uint64_t)t & ~(PG - 1), l = (((uint64_t)t + 16 + PG - 1) & ~(PG - 1)) - p;
    if (ccp[i].f) { w[0] = 0x58000050; w[1] = 0xd61f0200; uint64_t f = (uint64_t)ccp[i].f; memcpy(w + 2, &f, 8); *ccp[i].slot = (uint64_t)(t + 4); }
    int k = vmprot(p, l, 1 | 2 | 0x10); if (k) return k;
    memcpy(t, new ? w : ccp[i].w, 4 * ccp[i].n);
    k = vmprot(p, l, 1 | 4); sys_icache_invalidate(t, 16); return k;
}
static int cc_check(void) {
    uint8_t *b = cc_base(); if (!b) { note("off: CommCenter not found", 0); return -1; }
    for (int i = 0; i < NCC; i++) if (memcmp(b + ccp[i].a, ccp[i].w, 4 * ccp[i].n)) { note("off: this CommCenter is not the expected one, place", i); return -1; }
    static const uint32_t gs[2] = { 0xd503237f, 0xd100c3ff };
    if (memcmp(b + (CC_GRISET - 0x100000000ull), gs, 8)) { note("off: this CommCenter is not the expected one, place", NCC); return -1; }
    return 0;
}
static int cc_apply(void) {
    uint8_t *b = cc_base();
    for (int i = 0; i < NCC; i++) { int k = ccput(i, b, 1); if (k) { note("CommCenter change refused, undoing; error", k); for (int j = 0; j <= i; j++) ccput(j, b, 0); return -1; } }
    return 0;
}
#endif      // QC
static int board_ok(void) {
    char hw[32] = {0}; size_t n = sizeof hw - 1;
#ifdef TEST
    extern const char *test_hw; memcpy(hw, test_hw, 7); (void)n;
#else
    if (sysctlbyname("hw.model", hw, &n, 0, 0)) return 0;
#endif
    return !strcmp(hw, BOARD "AP");
}
static int run(void) {
#ifndef TEST
    mkdir("/private/var/logs/WirelessLibraryLogs", 0755); mkdir(WDIR, 0755);
#endif
    char p[160]; path(p, "status"); int fd = open(p, 0x1 | 0x8 | 0x200, 0644); dirok = fd >= 0; if (fd >= 0) close(fd);
    if (!board_ok()) { note("off: made for another board, not this one", 0); return 1; }
    if (exists("off")) { note("off: switched off (off file)", 0); return 1; }
    if (!dirok) note("no status folder, safety check skipped", 0);
    else if (!allowed()) return 2;
#ifdef QC
    return apply_table(table, (long)sizeof table) ? 3 : 0;
#else
    if (cc_check() || cc_apply()) return 3;
    if (apply_table(table, (long)sizeof table)) { uint8_t *b = cc_base(); for (int i = 0; i < NCC; i++) ccput(i, b, 0); return 3; }
    return 0;
#endif
}
#ifndef TEST
__attribute__((constructor)) static void start(void) { if (!strcmp(getprogname(), "CommCenter")) run(); }
#endif
