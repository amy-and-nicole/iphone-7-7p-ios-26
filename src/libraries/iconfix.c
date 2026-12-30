// iconfix.dylib: Calendar and Clock on the home screen keep their picture in memory (NOTES.md one folder up). Weak-loaded into SpringBoard, iOS 26.7.5.
// iOS draws these two again at every page swipe, because it makes a new icon object each time and the picture dies with it; meanwhile a plain grey icon shows.
// Here a small "kept icon" stands in for the new object: it hands out the picture it already has, and lets Apple's own object draw when it has none.
//   Calendar: -[SBCalendarIconImageProvider preparedISIcon] returns the kept icon. New day, calendar, region, time zone or language -> a new, empty one.
//             -[SBHCalendarApplicationIcon reloadIconImage] (day, region, bold text changed) throws it away.
//   Clock:    its data source answers iconServicesIconForImageForIcon: (Apple's optional method for a ready icon) with the kept clock face.
//   Stand-in: -[SBLeafIcon iconServicesIconForLoadingIconImage...] gives the kept picture instead of nothing, except with glass, where iOS wants its own.
// Not kept: Apple's Calendar object (CUIKIcon) itself. It empties its list before each drawing and has no lock, so sharing it between threads could crash.
// Limit: MAXP pictures per icon, the oldest goes first. If any class or method is missing at start, nothing is changed.
#include <objc/runtime.h>
#include <objc/message.h>
#include <os/lock.h>
#define MAXP 4
#define S(x) sel_registerName(x)
#define C(x) ((id)objc_getClass(x))
#define M(r, ...) ((r (*)(id, SEL, ##__VA_ARGS__))objc_msgSend)
#define SEND(o, s) M(id)(o, S(s))
typedef struct { double w, h; } Size; typedef struct { double w, h, scale, radius; } Info;
extern id objc_retain(id); extern void objc_release(id); extern id objc_autorelease(id); extern void *objc_autoreleasePoolPush(void); extern void objc_autoreleasePoolPop(void *);

// --- the kept icon -------------------------------------------------------------------------------------------------------------------------------
typedef struct { id look, picture; Size size; double scale; unsigned long used; } Pic;
typedef struct { os_unfair_lock lock; id arg1, arg2; unsigned long clock; Pic p[MAXP]; } Kept;     // arg1/arg2: date + calendar, or type identifier + nil
static Class keptClass; static ptrdiff_t off;
static Kept *K(id o) { return (Kept *)((char *)o + off); }
static id fresh(Kept *k) {      // Apple's own new object, as the original code makes it; +1
	id a = SEND(C("ISIcon"), "alloc");
	return k->arg2 ? M(id, id, id, long)(a, S("initWithDate:calendar:format:"), k->arg1, k->arg2, 0) : M(id, id, id)(a, S("initWithTypeIdentifier:layerGroups:"), k->arg1, SEND(C("NSArray"), "array"));
}
static id find(Kept *k, id look, Size z, double s) {      // +1 or nil
	id r = 0; os_unfair_lock_lock(&k->lock);
	for (int i = 0; i < MAXP; i++) { Pic *p = &k->p[i]; if (p->picture && p->size.w == z.w && p->size.h == z.h && p->scale == s && M(BOOL, id)(p->look, S("isEqual:"), look)) { p->used = ++k->clock; r = objc_retain(p->picture); break; } }
	os_unfair_lock_unlock(&k->lock); return r;
}
static void store(Kept *k, id look, Size z, double s, id pic) {
	Pic old; objc_retain(look); objc_retain(pic); os_unfair_lock_lock(&k->lock); Pic *t = 0;
	for (int i = 0; i < MAXP; i++) { Pic *p = &k->p[i]; if (p->picture && p->size.w == z.w && p->size.h == z.h && p->scale == s && M(BOOL, id)(p->look, S("isEqual:"), look)) { t = p; break; } }
	for (int i = 0; !t && i < MAXP; i++) if (!k->p[i].picture) t = &k->p[i];
	if (!t) { t = &k->p[0]; for (int i = 1; i < MAXP; i++) if (k->p[i].used < t->used) t = &k->p[i]; }
	old = *t; *t = (Pic){ look, pic, z, s, ++k->clock }; os_unfair_lock_unlock(&k->lock);
	objc_release(old.look); objc_release(old.picture);
}
static id lookup(id self, SEL _, id d) { return objc_autorelease(find(K(self), SEND(d, "digest"), M(Size)(d, S("size")), M(double)(d, S("scale")))); }
static id prepare(id self, SEL _, id d) {
	Kept *k = K(self); id look = SEND(d, "digest"); Size z = M(Size)(d, S("size")); double s = M(double)(d, S("scale")); id r = find(k, look, z, s);
	if (r) return objc_autorelease(r);
	id a = fresh(k); r = objc_retain(M(id, id)(a, S("prepareImageForDescriptor:"), d)); objc_release(a);
	if (r && look && !M(BOOL)(r, S("placeholder"))) store(k, look, z, s, r);
	return objc_autorelease(r);
}
static id other(id self, SEL _, SEL s) { return objc_autorelease(fresh(K(self))); }      // anything else: Apple's object answers
static BOOL responds(id self, SEL _, SEL s) { return class_respondsToSelector(object_getClass(self), s) || class_respondsToSelector(objc_getClass("ISIcon"), s); }
static void gone(id self, SEL c) {
	Kept *k = K(self); Kept old; os_unfair_lock_lock(&k->lock); old = *k; os_unfair_lock_unlock(&k->lock);
	objc_release(old.arg1); objc_release(old.arg2); for (int i = 0; i < MAXP; i++) { objc_release(old.p[i].look); objc_release(old.p[i].picture); }
	struct objc_super u = { self, class_getSuperclass(keptClass) }; ((void (*)(struct objc_super *, SEL))objc_msgSendSuper)(&u, c);
}
static id make(id a, id b) { id o = SEND((id)keptClass, "new"); Kept *k = K(o); k->arg1 = objc_retain(a); k->arg2 = objc_retain(b); return o; }
static BOOL any(id o) { Kept *k = K(o); BOOL r = 0; os_unfair_lock_lock(&k->lock); for (int i = 0; i < MAXP; i++) r |= k->p[i].picture != 0; os_unfair_lock_unlock(&k->lock); return r; }

// --- one slot each for Calendar and Clock ----------------------------------------------------------------------------------------------------------
typedef struct { os_unfair_lock lock; id key, icon; } Slot; static Slot cal, clk;
static id slot(Slot *t, id key, id a, id b) {      // the kept icon for this key; another key replaces it. +1
	id ok = 0, oi = 0, r; os_unfair_lock_lock(&t->lock);
	if (!t->icon || !M(BOOL, id)(t->key, S("isEqual:"), key)) { ok = t->key; oi = t->icon; t->key = objc_retain(key); t->icon = make(a, b); }
	r = objc_retain(t->icon); os_unfair_lock_unlock(&t->lock); objc_release(ok); objc_release(oi); return r;
}
static void drop(Slot *t) { os_unfair_lock_lock(&t->lock); id k = t->key, i = t->icon; t->key = t->icon = 0; os_unfair_lock_unlock(&t->lock); objc_release(k); objc_release(i); }

// --- hooks -----------------------------------------------------------------------------------------------------------------------------------------
static id (*oPrepared)(id, SEL); static id (*oLoading)(id, SEL, Info, id, unsigned long); static void (*oReload)(id, SEL);
static BOOL has(const char *k, const char *s) { Class c = objc_getClass(k); return c && class_getInstanceMethod(c, S(s)); }
static id nPrepared(id self, SEL c) {
	if (!has("ISIcon", "initWithDate:calendar:format:")) return oPrepared(self, c);      // comes with CalendarUIKit, which may load later than this library
	id date = SEND(SEND(self, "dateTimeController"), "currentDate"), k = SEND(C("NSCalendar"), "currentCalendar"); if (!date || !k) return oPrepared(self, c);
	id part[3] = { M(id, unsigned long, id)(k, S("components:fromDate:"), 2 | 4 | 8 | 16, date), k, SEND(C("NSLocale"), "preferredLanguages") };
	if (!part[0] || !part[2]) return oPrepared(self, c);
	return objc_autorelease(slot(&cal, M(id, const id *, unsigned long)(C("NSArray"), S("arrayWithObjects:count:"), part, 3), date, k));
}
static void nReload(id self, SEL c) { drop(&cal); oReload(self, c); }
static id nClock(id self, SEL c, id icon) { id t = M(id, id)(self, S("iconTypeIdentifierForImageForIcon:"), icon); return t ? objc_autorelease(slot(&clk, t, t, 0)) : 0; }
static id nLoading(id self, SEL c, Info i, id traits, unsigned long opt) {
	id kept = 0, src;
	if (M(BOOL, Class)(self, S("isKindOfClass:"), objc_getClass("SBHCalendarApplicationIcon"))) kept = SEND(SEND(self, "imageProvider"), "preparedISIcon");
	else if ((src = SEND(self, "activeDataSource")) && object_getClass(src) == objc_getClass("SBHClockBackgroundIconDataSource")) kept = nClock(src, c, self);
	if (kept && object_getClass(kept) == keptClass && any(kept) && !M(BOOL)(M(id, id)(C("UITraitCollection"), S("sbh_iconImageAppearanceFromTraitCollection:"), traits), S("hasGlass"))) return kept;
	return oLoading(self, c, i, traits, opt);
}
#define LOADING "iconServicesIconForLoadingIconImageWithInfo:traitCollection:options:"
__attribute__((constructor)) static void iconfix(void) {
	void *pool = objc_autoreleasePoolPush(); Class ap = objc_getClass("SBHCalendarApplicationIcon"), ds = objc_getClass("SBHClockBackgroundIconDataSource"), tc = objc_getClass("UITraitCollection");
	if (has("SBCalendarIconImageProvider", "preparedISIcon") && has("SBCalendarIconImageProvider", "dateTimeController") && has("SBHCalendarApplicationIcon", "imageProvider") && has("SBHCalendarApplicationIcon", "reloadIconImage")
	    && has("SBLeafIcon", LOADING) && has("SBLeafIcon", "activeDataSource") && has("SBHIconImageAppearance", "hasGlass") && has("SBHClockBackgroundIconDataSource", "iconTypeIdentifierForImageForIcon:")
	    && !has("SBHClockBackgroundIconDataSource", "iconServicesIconForImageForIcon:") && has("ISIcon", "prepareImageForDescriptor:") && has("ISImageDescriptor", "digest")
	    && has("ISImageDescriptor", "size") && has("ISImageDescriptor", "scale") && tc && class_getClassMethod(tc, S("sbh_iconImageAppearanceFromTraitCollection:")) && (keptClass = objc_allocateClassPair(objc_getClass("NSObject"), "PortKeptIcon", 0))) {
		class_addIvar(keptClass, "kept", sizeof(Kept), 3, "^v"); class_addMethod(keptClass, S("prepareImageForDescriptor:"), (IMP)prepare, "@@:@"); class_addMethod(keptClass, S("imageForDescriptor:"), (IMP)lookup, "@@:@");
		class_addMethod(keptClass, S("forwardingTargetForSelector:"), (IMP)other, "@@::"); class_addMethod(keptClass, S("respondsToSelector:"), (IMP)responds, "B@::"); class_addMethod(keptClass, S("dealloc"), (IMP)gone, "v@:");
		objc_registerClassPair(keptClass); off = ivar_getOffset(class_getInstanceVariable(keptClass, "kept"));
		Method m = class_getInstanceMethod(objc_getClass("SBLeafIcon"), S(LOADING)); oLoading = (void *)method_setImplementation(m, (IMP)nLoading);
		m = class_getInstanceMethod(objc_getClass("SBCalendarIconImageProvider"), S("preparedISIcon")); oPrepared = (void *)method_setImplementation(m, (IMP)nPrepared);
		m = class_getInstanceMethod(ap, S("reloadIconImage")); oReload = (void *)method_getImplementation(m);      // inherited: added to Calendar only
		if (!class_addMethod(ap, S("reloadIconImage"), (IMP)nReload, "v@:")) method_setImplementation(m, (IMP)nReload);
		class_addMethod(ds, S("iconServicesIconForImageForIcon:"), (IMP)nClock, "@@:@");
	}
	objc_autoreleasePoolPop(pool);
}
