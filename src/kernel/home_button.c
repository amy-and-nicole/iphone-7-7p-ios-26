// button.c: iPhone 7 home button driver (class AppleSPUButtonDriver) for the iOS 26 kernel. The Apple TV kernel's AppleSPU has the matching entry but
// not the class. Rewritten from the iOS 18 driver (kc_run9c_intel 0xfffffff005d14260-5d153a4, 5d2754c-5d27ddc); each function names its original.
// patch_button.py compiles it, links it to the 26 kernel and puts it into the unused class AppleSPUALSSealionAccessoryDriver.
typedef unsigned char u8; typedef unsigned int u32; typedef unsigned long long u64; typedef void *id;
#pragma GCC visibility push(hidden)
#define VT(o, off, R, ...) ((R (*)(id, ##__VA_ARGS__))(*(u64 **)(o))[(off) / 8])
#define SUPER(off, R, ...) ((R (*)(id, ##__VA_ARGS__))parent_vtable[(off) / 8])
#define BADARG 0xe00002c2u
// kernel and kext functions / data; the addresses are in patch_button.py
extern u64 parent_vtable[];                                                  // AppleSPUHIDDriver
extern u8 mIOHIDInterface[], mIOHIDElement[], mSPUHIDInterface[]; extern id mOSData[], mOSDictionary[], mOSNumber[], mOSArray[], mOSBoolean[];
extern id gIOFirstPublishNotification, sCallFunction;
id safeMetaCast(id, const void *); id IOMallocZero_(u64); void IOFree_(id, u64); id OSArray_withCapacity(u32); void IOLog(const char *, ...);
u64 mach_absolute_time(void); void absolutetime_to_nanoseconds(u64, u64 *);
id serviceMatching(const char *, id); id addMatchingNotification(id, id, id, id, id, int);
u32 registerFunctionParent(id, id); u32 spuSet(id, u32, const void *, u64, u32); u32 spuSetAsync(id, u32, const void *, u64, id, id, u32);
u32 driver_handleInterruptReport(id, u64, id, u32, u32);                     // IOHIDEventDriver's own, as the original calls it
id biometricEvent(u64, u32, u32, u32); id keyboardEvent(u64, u32, u32, u32, u32); id keyboardEventPress(u64, u32, u32, u32, u8, u32, u32, u32);
id eventWithType(u32, u32);

typedef struct __attribute__((packed)) { u8 enable; u32 gain; u64 minTime, maxTime; u32 slot, pad; } Conf;            // 0x1d bytes
typedef struct __attribute__((packed)) { u32 state, speed; Conf c; } StateMsg;                                       // 0x25 bytes
_Static_assert(sizeof(Conf) == 0x1d && sizeof(StateMsg) == 0x25, "sizes");
enum { E494, PROX, PRESS, LONGP, SPEEDC, CLICK, F1, F2, NEL };             // usage page 0x20: 0x494, 0x4b4, 0x544 .. 0x549
typedef struct { id spu, iface, notifier, el[NEL], all, buttons; u64 ts; u8 configured; Conf conf[17][3]; } State;
#define ST(t) (*(State **)((u8 *)(t) + 0x218))                               // first byte after the parent's fields

static u32 value(id e) { return e ? VT(e, 0x160, u32)(e) : 0; }              // getValue
static u32 old(id e) { return e ? VT(e, 0x1a0, u32, u32)(e, 2) : 0; }        // previous value
static void rel(id o) { if (o) VT(o, 0x28, void)(o); }
static void stamp(id t, u64 *p, const char *n) { absolutetime_to_nanoseconds(mach_absolute_time(), p); VT(t, 0xe0, u32, const char *, u64, u32)(t, n, *p, 64); }
static u32 page(id e) { return VT(e, 0xf8, u32)(e); }
static u32 usage(id e) { return VT(e, 0x100, u32)(e); }

static void parse(State *s, id els) {                                        // 5d144d0
	s->all = OSArray_withCapacity(0); s->buttons = OSArray_withCapacity(0); if (!s->all || !s->buttons) return;
	u32 n = VT(els, 0x90, u32)(els);
	for (u32 i = 0; i < n; i++) {
		id e = safeMetaCast(VT(els, 0x118, id, u32)(els, i), mIOHIDElement); if (!e || VT(e, 0xf0, u32)(e)) continue;
		u32 p = page(e), u = usage(e); int k = -1;
		if (p == 0xc && u == 0x40) VT(s->buttons, 0xe8, u32, id)(s->buttons, e);
		else if (p == 0x20) k = u == 0x494 ? E494 : u == 0x4b4 ? PROX : u >= 0x544 && u <= 0x549 ? (int)(PRESS + u - 0x544) : -1;
		if (k >= 0) { VT(e, 0x20, void)(e); rel(s->el[k]); s->el[k] = e; if (u == 0x546) VT(e, 0x170, void, u32)(e, 1); }
		VT(s->all, 0xe8, u32, id)(s->all, e);
	}
}

u32 maggie_ready(id t, id ref, id service, id notifier) {                    // 5d147f0: the haptics driver is up; tell the sensor processor
	State *s = ST(t); u8 one = 1; (void)ref; (void)service;
	if (s) { stamp(t, &s->ts, "maggie_ready_ts"); u32 r = spuSetAsync(s->spu, 0x26, &one, 1, 0, 0, 0); if (r) IOLog("home button: ready message failed %x\n", r); }
	VT(notifier, 0x80, void)(notifier); return 1;                            // disable, once is enough
}

u32 b_start(id t, id provider) {                                             // 5d27664
	if (!(SUPER(0x540, u32, id)(t, provider) & 1)) return 0;
	State *s = IOMallocZero_(sizeof *s); if (!s) return 0;
	s->iface = safeMetaCast(provider, mIOHIDInterface); u32 ok = 0; id els = 0;
	if (s->iface) {
		id p = VT(provider, 0x370, id)(provider); if (p) p = VT(p, 0x370, id)(p);
		if ((s->spu = safeMetaCast(p, mSPUHIDInterface))) els = VT(s->iface, 0x5a0, id, id, u32)(s->iface, 0, 0);
	}
	if (els) {
		parse(s, els); ok = s->all && s->buttons && registerFunctionParent(s->spu, t) == 0; rel(els);
	}
	if (!ok) {
		for (int i = 0; i < NEL; i++) rel(s->el[i]);
		rel(s->all); rel(s->buttons); IOFree_(s, sizeof *s); IOLog("home button: start failed\n"); return 0;
	}
	__atomic_store_n(&ST(t), s, __ATOMIC_RELEASE);                           // reports and settings are used from here on
	id d = safeMetaCast(VT(s->spu, 0x118, id, const char *)(s->spu, "dependency-name"), mOSData[0]); const char *n = d ? VT(d, 0xd8, const char *)(d) : 0;
	if (n) s->notifier = addMatchingNotification(gIOFirstPublishNotification, serviceMatching(n, 0), (id)maggie_ready, t, 0, 0);
	return 1;
}

void b_stop(id t, id provider) {                                             // 5d14880
	State *s = ST(t); if (s && s->notifier) { VT(s->notifier, 0x78, void)(s->notifier); s->notifier = 0; }
	SUPER(0x548, void, id)(t, provider);
}

void b_free(id t) {                                                          // 5d143e4
	State *s = ST(t);
	if (s) { ST(t) = 0; for (int i = 0; i < NEL; i++) rel(s->el[i]); rel(s->all); rel(s->buttons); IOFree_(s, sizeof *s); }
	SUPER(0x70, void)(t);
}

u32 b_callFunction(id t, id name, u32 wait, id a, id b, id c, id d) {        // 5d2754c
	if (name == sCallFunction) return BADARG;
	return SUPER(0x3a8, u32, id, u32, id, id, id, id)(t, name, wait, a, b, c, d);
}

static id get(id dict, const char *k, id m) { return safeMetaCast(VT(dict, 0x138, id, const char *)(dict, k), m); }
static u32 n32(id n) { return VT(n, 0xa8, u32)(n); }
static u64 n64(id n) { return VT(n, 0xb0, u64)(n); }
u32 b_config(id t, id props) {                                               // 5d277c0: click strength from the system, on the driver's work loop
	State *s = ST(t); u32 r = BADARG; id d = safeMetaCast(props, mOSDictionary[0]), g, a, n; if (!s || !d) return r;
	if ((g = get(d, "GlobalConfig", mOSDictionary[0]))) {
		u32 m[2] = {0, 0}; if (!(n = get(g, "GlobalForceFeel", mOSNumber[0]))) return BADARG;
		m[1] = n32(n); if ((n = get(g, "GlobalNumStages", mOSNumber[0]))) m[0] = n32(n);
		if ((r = spuSet(s->spu, 0xda, m, 8, 0))) IOLog("home button: global settings failed %x\n", r);
	}
	if (!(a = VT(d, 0x138, id, const char *)(d, "StateConfig"))) return r;
	a = safeMetaCast(a, mOSArray[0]); u32 cnt = a ? VT(a, 0x90, u32)(a) : 0; if (!cnt) return BADARG;
	if (!s->configured) stamp(t, &s->ts, "first_bhfassets_ts");
	s->configured = 1;
	for (u32 i = 0; i < cnt; i++) {
		StateMsg m; __builtin_memset(&m, 0, sizeof m); u32 changed = 0;
		id e = safeMetaCast(VT(a, 0x118, id, u32)(a, i), mOSDictionary[0]); if (!e) continue;
		if ((n = get(e, "StateButtonState", mOSNumber[0])) && (m.state = n32(n)) > 16) return BADARG;
		if ((n = get(e, "StateSlot", mOSNumber[0]))) m.c.slot = n32(n);
		if ((n = get(e, "StateGain", mOSNumber[0]))) m.c.gain = n32(n);
		if ((n = get(e, "StateSpeed", mOSNumber[0])) && (m.speed = n32(n)) > 2) return BADARG;
		if ((n = get(e, "StateMinTime", mOSNumber[0]))) m.c.minTime = n64(n);
		if ((n = get(e, "StateMaxTime", mOSNumber[0]))) m.c.maxTime = n64(n);
		if ((n = get(e, "StateEnable", mOSBoolean[0]))) { m.c.enable = VT(n, 0x88, u32)(n) & 1; changed = s->conf[m.state][m.speed].enable != m.c.enable; }
		if ((r = spuSet(s->spu, 0xd8, &m, sizeof m, 0))) IOLog("home button: settings for state %u speed %u failed %x\n", m.state, m.speed, r);
		s->conf[m.state][m.speed] = m.c;
		if (changed) for (u32 v = 0; v < 3; v++) {                           // enable is one switch for all three speeds
			StateMsg o; o.state = m.state; o.speed = v; o.c = s->conf[m.state][v]; o.c.enable = m.c.enable;
			if ((r = spuSet(s->spu, 0xd8, &o, sizeof o, 0))) IOLog("home button: switch for state %u speed %u failed %x\n", m.state, v, r);
		}
	}
	return r;
}
u32 b_setProperties(id t, id props) {                                        // 5d148cc
	id gate = *(id *)((u8 *)t + 0xe0);
	if (gate) VT(gate, 0xe8, u32, id, id, id, id, id)(gate, (id)b_config, props, 0, 0, 0);
	return SUPER(0x160, u32, id)(t, props);
}

static void finger(id t, State *s, u64 ts, u32 before) {                     // 5d149d4: finger on / off the button
	id e = s->el[PROX]; if (!e || value(e) == old(e)) return;
	u32 v = VT(e, 0x198, u32, u32)(e, 1);
	if ((before != 0) == (v != 0)) VT(t, 0x660, void, u64, u32, u32, u32)(t, ts, v, 1, 0);
}

static void press(id t, State *s, u64 ts, u32 before) {                      // 5d14a8c
	u32 n = VT(s->buttons, 0x90, u32)(s->buttons);
	for (u32 i = 0; i < n; i++) {
		id e = safeMetaCast(VT(s->buttons, 0x118, id, u32)(s->buttons, i), mIOHIDElement); if (!e) continue;
		u32 v = value(e), v0 = old(e), pc = value(s->el[PRESS]), pc0 = old(s->el[PRESS]), lp = value(s->el[LONGP]), lp0 = old(s->el[LONGP]);
		u32 cs = value(s->el[CLICK]), cs0 = old(s->el[CLICK]), sc = value(s->el[SPEEDC]), sc0 = old(s->el[SPEEDC]);
		u32 dlp = lp0 != (lp & 0xff), dsc = sc != sc0, phase = dsc ? (sc ? 4 : 1) : 0;
		if (!s->configured) lp = dlp = phase = dsc = 0;
		u32 mine = (before != 0) != (v == 0);                                // key down goes out first, key up last
		u32 moved = v != v0 || (pc & 0xff) != pc0 || dlp || (cs & 0xff) != cs0;
#define SEND(f) VT(t, 0x6a8, void, u64, u32, u32, u32, u32, u32, u32, u32)(t, ts, page(e), usage(e), v, pc & 0xff, lp & 0xff, (cs + 1) & 0xff, f)
		if (moved && mine) SEND(phase == 1 ? 1u << 24 : 0);
		if (s->configured && mine && dsc && phase == 4) SEND(4u << 24);
	}
}

void b_report(id t, u64 ts, id report, u32 type, u32 rid) {                  // 5d14928
	u32 ok = driver_handleInterruptReport(t, ts, report, type, rid); State *s = __atomic_load_n(&ST(t), __ATOMIC_ACQUIRE);
	if (type || !ok || !s || VT(report, 0xc0, u32)(report) == 1) return;
	finger(t, s, ts, 1); press(t, s, ts, 1);
	id a = s->el[F1], b = s->el[F2];
	if (a && b && (value(a) != old(a) || value(b) != old(b))) VT(t, 0x768, void, u64, u32, u32, u32)(t, ts, value(a), value(b), 0);   // 5d14e10
	press(t, s, ts, 0); finger(t, s, ts, 0);
}

static void send(id t, id ev) { if (ev) { VT(t, 0x630, void, id, u32)(t, ev, 0); rel(ev); } }
void b_biometric(id t, u64 ts, u32 v, u32 type, u32 o) { (void)o; send(t, biometricEvent(ts, v, type, 0)); }                          // 5d151cc
void b_key(id t, u64 ts, u32 p, u32 u, u32 v, u32 pc, u32 lp, u32 cs, u32 o) { send(t, keyboardEventPress(ts, p, u, v != 0, pc, lp != 0, cs, o | 0x1000)); }   // 5d15234
void b_force(id t, u64 ts, u32 a, u32 b, u32 o) {                            // 5d152c4
	id ev = eventWithType(0x20, o); if (!ev) return;
	VT(ev, 0x88, void, u64)(ev, ts); VT(ev, 0xc0, void, u32, u32, u32)(ev, 0x200002, a, 0); VT(ev, 0xd0, void, u32, u32, u32)(ev, 0x200001, b, 0); send(t, ev);
}

id b_copyEvent(id t, u32 type, id match, u32 o) {                            // 5d27c94
	State *s = ST(t); (void)o; if (type != 3 || !match || !s) return 0;
	u32 p = VT(match, 0xb8, u32, u32, u32)(match, 0x30000, 0), u = VT(match, 0xb8, u32, u32, u32)(match, 0x30001, 0), n = VT(s->buttons, 0x90, u32)(s->buttons);
	for (u32 i = 0; i < n; i++) {
		id e = safeMetaCast(VT(s->buttons, 0x118, id, u32)(s->buttons, i), mIOHIDElement); if (!e) return 0;
		if (page(e) == p && usage(e) == u) return keyboardEvent(VT(e, 0x158, u64)(e), p, u, value(e) != 0, 0);
	}
	return 0;
}
u32 b_zero(id t) { (void)t; return 0; }                                      // 5d153a0
#pragma GCC visibility pop
