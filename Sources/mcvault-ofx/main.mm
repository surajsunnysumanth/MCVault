// Runs one OpenFX plug-in for MCVault, in a process of its own: a plug-in that crashes or hangs takes this down and not
// the app. It speaks lines on stdin and stdout (see `serve`), and pictures travel in shared memory, which the GPU reads
// and writes in place on both sides: float RGBA, bottom row first, as OpenFX has it.
//
//   mcvault-ofx BUNDLE
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <pthread.h>
#include <sys/mman.h>
#include <unistd.h>
#include <algorithm>
#include <cmath>
#include <cstdarg>
#include <map>
#include <set>
#include <string>
#include <variant>
#include <vector>
#include "openfx/ofxCore.h"
#include "openfx/ofxProperty.h"
#include "openfx/ofxImageEffect.h"
#include "openfx/ofxParam.h"
#include "openfx/ofxMemory.h"
#include "openfx/ofxMessage.h"
#include "openfx/ofxMultiThread.h"
#include "openfx/ofxProgress.h"
#include "openfx/ofxTimeLine.h"
#include "openfx/ofxGPURender.h"

using Value = std::variant<int, double, std::string, void *>;
static std::set<std::string> missing;   // what a plug-in asked for and this host does not have

struct Props {
    std::map<std::string, std::vector<Value>> v;
    template <class T> Props &set(const char *k, std::initializer_list<T> xs) {
        auto &d = v[k]; d.clear(); for (auto &x : xs) d.push_back(Value(x)); return *this;
    }
    Props &s(const char *k, std::initializer_list<const char *> xs) {
        auto &d = v[k]; d.clear(); for (auto x : xs) d.push_back(std::string(x)); return *this;
    }
    Props &i(const char *k, std::initializer_list<int> xs) { return set<int>(k, xs); }
    Props &d(const char *k, std::initializer_list<double> xs) { return set<double>(k, xs); }
    Props &p(const char *k, void *x) { v[k] = {Value(x)}; return *this; }
    std::string str(const char *k, int n = 0) const {
        auto it = v.find(k);
        if (it == v.end() || (int)it->second.size() <= n) return "";
        if (auto s = std::get_if<std::string>(&it->second[n])) return *s;
        if (auto a = std::get_if<int>(&it->second[n])) return std::to_string(*a);
        if (auto a = std::get_if<double>(&it->second[n])) { char b[40]; snprintf(b, 40, "%g", *a); return b; }
        return "";
    }
    double num(const char *k, int n = 0) const {
        auto it = v.find(k);
        if (it == v.end() || (int)it->second.size() <= n) return 0;
        if (auto a = std::get_if<int>(&it->second[n])) return *a;
        if (auto a = std::get_if<double>(&it->second[n])) return *a;
        return 0;
    }
};
static Props *P(OfxPropertySetHandle h) { return (Props *)h; }
static OfxPropertySetHandle H(Props &p) { return (OfxPropertySetHandle)&p; }

struct Param { std::string name, type; Props props; std::vector<Value> value; };
struct Clip { std::string name; Props props; Props image; id<MTLBuffer> buffer = nil; };
struct Effect {
    Props props, paramProps;
    std::vector<Param *> params;
    std::vector<Clip *> clips;
    Param *param(const std::string &n) { for (auto p : params) if (p->name == n) return p; return nullptr; }
    Clip *clip(const std::string &n) { for (auto c : clips) if (c->name == n) return c; return nullptr; }
};

// MARK: properties

template <class T> static OfxStatus put(OfxPropertySetHandle h, const char *k, int i, T x) {
    if (!h) return kOfxStatErrBadHandle;
    auto &d = P(h)->v[k];
    if (i < 0) return kOfxStatErrBadIndex;
    if ((int)d.size() <= i) d.resize(i + 1, Value(x));
    d[i] = Value(x); return kOfxStatOK;
}
static const Value *find(OfxPropertySetHandle h, const char *k, int i, OfxStatus &st) {
    if (!h || !k) { st = kOfxStatErrBadHandle; return nullptr; }
    auto it = P(h)->v.find(k);
    if (it == P(h)->v.end()) { missing.insert(k); st = kOfxStatErrUnknown; return nullptr; }
    if (i < 0 || i >= (int)it->second.size()) { st = kOfxStatErrBadIndex; return nullptr; }
    st = kOfxStatOK; return &it->second[i];
}
static OfxStatus setPtr(OfxPropertySetHandle h, const char *k, int i, void *x) { return put(h, k, i, x); }
static OfxStatus setStr(OfxPropertySetHandle h, const char *k, int i, const char *x) { return put(h, k, i, std::string(x ? x : "")); }
static OfxStatus setDbl(OfxPropertySetHandle h, const char *k, int i, double x) { return put(h, k, i, x); }
static OfxStatus setInt(OfxPropertySetHandle h, const char *k, int i, int x) { return put(h, k, i, x); }
static OfxStatus getPtr(OfxPropertySetHandle h, const char *k, int i, void **x) {
    OfxStatus st; auto v = find(h, k, i, st); if (!v) return st;
    if (auto p = std::get_if<void *>(v)) { *x = *p; return kOfxStatOK; } return kOfxStatErrValue;
}
static OfxStatus getStr(OfxPropertySetHandle h, const char *k, int i, char **x) {
    OfxStatus st; auto v = find(h, k, i, st); if (!v) return st;
    if (auto p = std::get_if<std::string>(v)) { *x = (char *)p->c_str(); return kOfxStatOK; } return kOfxStatErrValue;
}
static OfxStatus getDbl(OfxPropertySetHandle h, const char *k, int i, double *x) {
    OfxStatus st; auto v = find(h, k, i, st); if (!v) return st;
    if (auto p = std::get_if<double>(v)) *x = *p; else if (auto q = std::get_if<int>(v)) *x = *q; else return kOfxStatErrValue;
    return kOfxStatOK;
}
static OfxStatus getInt(OfxPropertySetHandle h, const char *k, int i, int *x) {
    OfxStatus st; auto v = find(h, k, i, st); if (!v) return st;
    if (auto p = std::get_if<int>(v)) *x = *p; else if (auto q = std::get_if<double>(v)) *x = (int)*q; else return kOfxStatErrValue;
    return kOfxStatOK;
}
template <class F, class T> static OfxStatus each(F f, OfxPropertySetHandle h, const char *k, int n, T x) {
    for (int i = 0; i < n; i++) if (auto st = f(h, k, i, x[i])) return st; return kOfxStatOK;
}
template <class F, class T> static OfxStatus eachOut(F f, OfxPropertySetHandle h, const char *k, int n, T *x) {
    for (int i = 0; i < n; i++) if (auto st = f(h, k, i, x + i)) return st; return kOfxStatOK;
}
static OfxPropertySuiteV1 propSuite = {
    setPtr, setStr, setDbl, setInt,
    [](OfxPropertySetHandle h, const char *k, int n, void *const *x) -> OfxStatus { return each(setPtr, h, k, n, x); },
    [](OfxPropertySetHandle h, const char *k, int n, const char *const *x) -> OfxStatus { return each(setStr, h, k, n, x); },
    [](OfxPropertySetHandle h, const char *k, int n, const double *x) -> OfxStatus { return each(setDbl, h, k, n, x); },
    [](OfxPropertySetHandle h, const char *k, int n, const int *x) -> OfxStatus { return each(setInt, h, k, n, x); },
    getPtr, getStr, getDbl, getInt,
    [](OfxPropertySetHandle h, const char *k, int n, void **x) -> OfxStatus { return eachOut(getPtr, h, k, n, x); },
    [](OfxPropertySetHandle h, const char *k, int n, char **x) -> OfxStatus { return eachOut(getStr, h, k, n, x); },
    [](OfxPropertySetHandle h, const char *k, int n, double *x) -> OfxStatus { return eachOut(getDbl, h, k, n, x); },
    [](OfxPropertySetHandle h, const char *k, int n, int *x) -> OfxStatus { return eachOut(getInt, h, k, n, x); },
    [](OfxPropertySetHandle h, const char *k) -> OfxStatus { if (!h) return kOfxStatErrBadHandle; P(h)->v.erase(k); return kOfxStatOK; },
    [](OfxPropertySetHandle h, const char *k, int *n) -> OfxStatus {
        if (!h || !n) return kOfxStatErrBadHandle;
        auto it = P(h)->v.find(k); if (it == P(h)->v.end()) { *n = 0; missing.insert(k); return kOfxStatErrUnknown; }
        *n = (int)it->second.size(); return kOfxStatOK;
    },
};

// MARK: parameters

enum Kind { ints, doubles, string, none };
static std::pair<Kind, int> shape(const std::string &t) {
    if (t == kOfxParamTypeInteger || t == kOfxParamTypeBoolean || t == kOfxParamTypeChoice) return {ints, 1};
    if (t == kOfxParamTypeInteger2D) return {ints, 2};
    if (t == kOfxParamTypeInteger3D) return {ints, 3};
    if (t == kOfxParamTypeDouble) return {doubles, 1};
    if (t == kOfxParamTypeDouble2D) return {doubles, 2};
    if (t == kOfxParamTypeDouble3D || t == kOfxParamTypeRGB) return {doubles, 3};
    if (t == kOfxParamTypeRGBA) return {doubles, 4};
    if (t == kOfxParamTypeString || t == kOfxParamTypeCustom || t == "OfxParamTypeStrChoice") return {string, 1};
    return {none, 0};
}
static void reset(Param *p) {
    auto [kind, n] = shape(p->type); p->value.clear();
    for (int i = 0; i < n; i++) {
        if (kind == ints) p->value.push_back((int)p->props.num(kOfxParamPropDefault, i));
        else if (kind == doubles) p->value.push_back(p->props.num(kOfxParamPropDefault, i));
        else p->value.push_back(p->props.str(kOfxParamPropDefault, i));
    }
}
static OfxStatus readParam(Param *p, va_list a) {
    if (!p) return kOfxStatErrBadHandle;
    for (auto &x : p->value) {
        if (auto i = std::get_if<int>(&x)) { if (auto to = va_arg(a, int *)) *to = *i; }
        else if (auto d = std::get_if<double>(&x)) { if (auto to = va_arg(a, double *)) *to = *d; }
        else if (auto s = std::get_if<std::string>(&x)) { if (auto to = va_arg(a, char **)) *to = (char *)s->c_str(); }
    }
    return kOfxStatOK;
}
static OfxStatus writeParam(Param *p, va_list a) {
    if (!p) return kOfxStatErrBadHandle;
    for (auto &x : p->value) {
        if (std::get_if<int>(&x)) x = va_arg(a, int);
        else if (std::get_if<double>(&x)) x = va_arg(a, double);
        else if (std::get_if<std::string>(&x)) { auto from = va_arg(a, char *); x = std::string(from ? from : ""); }
    }
    return kOfxStatOK;
}
static OfxStatus getValue(OfxParamHandle h, ...) { va_list a; va_start(a, h); auto s = readParam((Param *)h, a); va_end(a); return s; }
static OfxStatus getValueAt(OfxParamHandle h, OfxTime t, ...) { va_list a; va_start(a, t); auto s = readParam((Param *)h, a); va_end(a); return s; }
static OfxStatus setValue(OfxParamHandle h, ...) { va_list a; va_start(a, h); auto s = writeParam((Param *)h, a); va_end(a); return s; }
static OfxStatus setValueAt(OfxParamHandle h, OfxTime t, ...) { va_list a; va_start(a, t); auto s = writeParam((Param *)h, a); va_end(a); return s; }
static OfxStatus noCalculus(OfxParamHandle, OfxTime, ...) { return kOfxStatErrUnsupported; }
static OfxStatus noIntegral(OfxParamHandle, OfxTime, OfxTime, ...) { return kOfxStatErrUnsupported; }

static OfxParameterSuiteV1 paramSuite = {
    [](OfxParamSetHandle s, const char *type, const char *name, OfxPropertySetHandle *out) -> OfxStatus {
        auto e = (Effect *)s; if (e->param(name)) return kOfxStatErrExists;
        auto p = new Param{name, type}; p->props.s(kOfxPropType, {kOfxTypeParameter}).s(kOfxPropName, {name}).s(kOfxPropLabel, {name})
            .s(kOfxParamPropType, {type}).s(kOfxParamPropParent, {""}).s(kOfxParamPropHint, {""}).s(kOfxParamPropScriptName, {name})
            .i(kOfxParamPropSecret, {0}).i(kOfxParamPropEnabled, {1}).i(kOfxParamPropAnimates, {0}).i(kOfxParamPropPersistant, {1})
            .i(kOfxParamPropEvaluateOnChange, {1}).i(kOfxParamPropCanUndo, {1}).p(kOfxParamPropDataPtr, nullptr);
        if (std::string(type) == kOfxParamTypeChoice) p->props.v[kOfxParamPropChoiceOption] = {};
        e->params.push_back(p); if (out) *out = H(p->props); return kOfxStatOK;
    },
    [](OfxParamSetHandle s, const char *name, OfxParamHandle *h, OfxPropertySetHandle *out) -> OfxStatus {
        auto p = ((Effect *)s)->param(name); if (!p) { missing.insert(std::string("param ") + name); return kOfxStatErrUnknown; }
        if (h) *h = (OfxParamHandle)p; if (out) *out = H(p->props); return kOfxStatOK;
    },
    [](OfxParamSetHandle s, OfxPropertySetHandle *out) -> OfxStatus { if (!s || !out) return kOfxStatErrBadHandle; *out = H(((Effect *)s)->paramProps); return kOfxStatOK; },
    [](OfxParamHandle h, OfxPropertySetHandle *out) -> OfxStatus { if (!h || !out) return kOfxStatErrBadHandle; *out = H(((Param *)h)->props); return kOfxStatOK; },
    getValue, getValueAt, noCalculus, noIntegral, setValue, setValueAt,
    [](OfxParamHandle, unsigned int *n) -> OfxStatus { *n = 0; return kOfxStatOK; },
    [](OfxParamHandle, unsigned int, OfxTime *) -> OfxStatus { return kOfxStatErrBadIndex; },
    [](OfxParamHandle, OfxTime, int, int *) -> OfxStatus { return kOfxStatFailed; },
    [](OfxParamHandle, OfxTime) -> OfxStatus { return kOfxStatOK; },
    [](OfxParamHandle) -> OfxStatus { return kOfxStatOK; },
    [](OfxParamHandle to, OfxParamHandle from, OfxTime, const OfxRangeD *) -> OfxStatus { ((Param *)to)->value = ((Param *)from)->value; return kOfxStatOK; },
    [](OfxParamSetHandle, const char *) -> OfxStatus { return kOfxStatOK; },
    [](OfxParamSetHandle) -> OfxStatus { return kOfxStatOK; },
};

// MARK: clips and images

// A plug-in may leave out an answer it does not need: Spektrafilm 0.6.0 asks for a setting's properties without its handle.

static OfxImageEffectSuiteV1 effectSuite = {
    [](OfxImageEffectHandle e, OfxPropertySetHandle *out) -> OfxStatus { if (!e || !out) return kOfxStatErrBadHandle; *out = H(((Effect *)e)->props); return kOfxStatOK; },
    [](OfxImageEffectHandle e, OfxParamSetHandle *out) -> OfxStatus { if (!e || !out) return kOfxStatErrBadHandle; *out = (OfxParamSetHandle)e; return kOfxStatOK; },
    [](OfxImageEffectHandle e, const char *name, OfxPropertySetHandle *out) -> OfxStatus {
        auto c = new Clip{name}; c->props.s(kOfxPropType, {kOfxTypeClip}).s(kOfxPropName, {name}).s(kOfxPropLabel, {name})
            .i(kOfxImageClipPropOptional, {0}).i(kOfxImageClipPropIsMask, {0}).i(kOfxImageEffectPropTemporalClipAccess, {0}).i(kOfxImageEffectPropSupportsTiles, {1});
        c->props.v[kOfxImageEffectPropSupportedComponents] = {};
        ((Effect *)e)->clips.push_back(c); if (out) *out = H(c->props); return kOfxStatOK;
    },
    [](OfxImageEffectHandle e, const char *name, OfxImageClipHandle *h, OfxPropertySetHandle *out) -> OfxStatus {
        auto c = ((Effect *)e)->clip(name); if (!c) return kOfxStatErrUnknown;
        if (h) *h = (OfxImageClipHandle)c; if (out) *out = H(c->props); return kOfxStatOK;
    },
    [](OfxImageClipHandle c, OfxPropertySetHandle *out) -> OfxStatus { if (!c || !out) return kOfxStatErrBadHandle; *out = H(((Clip *)c)->props); return kOfxStatOK; },
    [](OfxImageClipHandle h, OfxTime, const OfxRectD *, OfxPropertySetHandle *out) -> OfxStatus {
        auto c = (Clip *)h; if (!c || !out) return kOfxStatErrBadHandle; if (!c->buffer) return kOfxStatFailed; *out = H(c->image); return kOfxStatOK;
    },
    [](OfxPropertySetHandle) -> OfxStatus { return kOfxStatOK; },
    [](OfxImageClipHandle h, OfxTime, OfxRectD *r) -> OfxStatus {
        auto &p = ((Clip *)h)->image; double *o = &r->x1; for (int i = 0; i < 4; i++) o[i] = p.num(kOfxImagePropBounds, i); return kOfxStatOK;
    },
    [](OfxImageEffectHandle) -> int { return 0; },
    [](OfxImageEffectHandle, size_t n, OfxImageMemoryHandle *h) -> OfxStatus { *h = (OfxImageMemoryHandle)malloc(n); return *h ? kOfxStatOK : kOfxStatErrMemory; },
    [](OfxImageMemoryHandle h) -> OfxStatus { free(h); return kOfxStatOK; },
    [](OfxImageMemoryHandle h, void **p) -> OfxStatus { *p = h; return kOfxStatOK; },
    [](OfxImageMemoryHandle) -> OfxStatus { return kOfxStatOK; },
};

// MARK: the small suites

static OfxMemorySuiteV1 memorySuite = {
    [](void *, size_t n, void **p) -> OfxStatus { *p = malloc(n); return *p ? kOfxStatOK : kOfxStatErrMemory; },
    [](void *p) -> OfxStatus { free(p); return kOfxStatOK; },
};
static OfxStatus message(void *, const char *type, const char *, const char *format, ...) {
    va_list a; va_start(a, format); fprintf(stderr, "  plug-in says (%s): ", type); vfprintf(stderr, format ? format : "", a); fputc('\n', stderr); va_end(a);
    return !strcmp(type, kOfxMessageQuestion) ? kOfxStatReplyNo : kOfxStatOK;
}
static OfxStatus clearMessage(void *) { return kOfxStatOK; }
static OfxMessageSuiteV1 message1 = {message};
static OfxMessageSuiteV2 message2 = {message, message, clearMessage};
static thread_local unsigned threadIndex = 0;
static thread_local bool spawned = false;
static OfxMultiThreadSuiteV1 threadSuite = {
    [](OfxThreadFunctionV1 f, unsigned n, void *arg) -> OfxStatus {
        if (!n) n = (unsigned)NSProcessInfo.processInfo.activeProcessorCount;
        dispatch_apply(n, DISPATCH_APPLY_AUTO, ^(size_t i) { threadIndex = (unsigned)i; spawned = true; f((unsigned)i, n, arg); spawned = false; threadIndex = 0; });
        return kOfxStatOK;
    },
    [](unsigned *n) -> OfxStatus { *n = (unsigned)NSProcessInfo.processInfo.activeProcessorCount; return kOfxStatOK; },
    [](unsigned *i) -> OfxStatus { *i = threadIndex; return kOfxStatOK; },
    []() -> int { return spawned; },
    [](OfxMutexHandle *m, int locked) -> OfxStatus {
        auto x = new pthread_mutex_t; pthread_mutexattr_t a; pthread_mutexattr_init(&a); pthread_mutexattr_settype(&a, PTHREAD_MUTEX_RECURSIVE);
        pthread_mutex_init(x, &a); for (int i = 0; i < locked; i++) pthread_mutex_lock(x); *m = (OfxMutexHandle)x; return kOfxStatOK;
    },
    [](const OfxMutexHandle m) -> OfxStatus { pthread_mutex_destroy((pthread_mutex_t *)m); delete (pthread_mutex_t *)m; return kOfxStatOK; },
    [](const OfxMutexHandle m) -> OfxStatus { pthread_mutex_lock((pthread_mutex_t *)m); return kOfxStatOK; },
    [](const OfxMutexHandle m) -> OfxStatus { pthread_mutex_unlock((pthread_mutex_t *)m); return kOfxStatOK; },
    [](const OfxMutexHandle m) -> OfxStatus { return pthread_mutex_trylock((pthread_mutex_t *)m) ? kOfxStatFailed : kOfxStatOK; },
};
static OfxProgressSuiteV1 progress1 = {
    [](void *, const char *) -> OfxStatus { return kOfxStatOK; }, [](void *, double) -> OfxStatus { return kOfxStatOK; }, [](void *) -> OfxStatus { return kOfxStatOK; }};
static double now = 0, lastFrame = 1e6;
static OfxTimeLineSuiteV1 timeline1 = {
    [](void *, double *t) -> OfxStatus { *t = now; return kOfxStatOK; }, [](void *, double) -> OfxStatus { return kOfxStatOK; },
    [](void *, double *a, double *b) -> OfxStatus { *a = 0; *b = lastFrame; return kOfxStatOK; }};

static const void *fetchSuite(OfxPropertySetHandle, const char *name, int version) {
    std::string n = name;
    if (n == kOfxPropertySuite && version == 1) return &propSuite;
    if (n == kOfxImageEffectSuite && version == 1) return &effectSuite;
    if (n == kOfxParameterSuite && version == 1) return &paramSuite;
    if (n == kOfxMemorySuite && version == 1) return &memorySuite;
    if (n == kOfxMultiThreadSuite && version == 1) return &threadSuite;
    if (n == kOfxMessageSuite) return version == 1 ? (void *)&message1 : version == 2 ? (void *)&message2 : nullptr;
    if (n == kOfxProgressSuite && version == 1) return &progress1;
    if (n == kOfxTimeLineSuite && version == 1) return &timeline1;
    missing.insert("suite " + n + " v" + std::to_string(version)); return nullptr;
}

// MARK: running a plug-in

static const char *named(OfxStatus s) {
    switch (s) { case kOfxStatOK: return "ok"; case kOfxStatReplyDefault: return "default"; case kOfxStatFailed: return "FAILED";
        case kOfxStatErrMissingHostFeature: return "MISSING HOST FEATURE"; case kOfxStatErrFatal: return "FATAL"; case kOfxStatErrUnsupported: return "UNSUPPORTED";
        case kOfxStatErrMemory: return "MEMORY"; default: return "error"; }
}
static OfxStatus call(OfxPlugin *p, const char *action, void *e, Props *in = nullptr, Props *out = nullptr) {
    auto s = p->mainEntry(action, e, in ? H(*in) : nullptr, out ? H(*out) : nullptr);
    if ((s != kOfxStatOK && s != kOfxStatReplyDefault)) fprintf(stderr, "  %s: %s (%d)\n", action, named(s), s);
    return s;
}
static bool good(OfxStatus s) { return s == kOfxStatOK || s == kOfxStatReplyDefault; }

// MARK: serving

static FILE *replies;
static void reply(const std::string &line) { fputs(line.c_str(), replies); fputc('\n', replies); fflush(replies); }
static const double endless = 1e6;

struct Shared { id<MTLBuffer> buffer = nil; void *at = nullptr; size_t size = 0; };

class Plugin {
    OfxHost host_{}; OfxPlugin *plugin = nullptr; Effect fx; std::vector<Props> pristine;
    id<MTLDevice> gpu = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> queue = [gpu newCommandQueue];
    Shared memory[2]; bool live = false, begun = false; int W = 0, Hh = 0;
    using Settings = std::vector<std::pair<std::string, std::string>>;
    Settings applied;

  public:
    std::string version;

    /// Empty when the plug-in loaded and describes itself; else what went wrong.
    std::string load(const std::string &bundle) {
        if (!gpu) return "this Mac has no Metal device";
        NSBundle *b = [NSBundle bundleWithPath:@(bundle.c_str())]; if (!b.executablePath) return "the plug-in is not at " + bundle;
        void *lib = dlopen(b.executablePath.UTF8String, RTLD_NOW | RTLD_LOCAL);
        if (!lib) return std::string("macOS would not load the plug-in: ") + dlerror();
        version = ((NSString *)b.infoDictionary[@"CFBundleShortVersionString"] ?: @"").UTF8String;
        static Props host;
        host.s(kOfxPropType, {kOfxTypeImageEffectHost}).s(kOfxPropName, {"co.nocturnalsun.mcvault"}).s(kOfxPropLabel, {"MCVault"}).i(kOfxPropVersion, {1, 0, 0}).s(kOfxPropVersionLabel, {"1.0"})
            .i(kOfxPropAPIVersion, {1, 4}).i(kOfxImageEffectHostPropIsBackground, {0}).i(kOfxImageEffectPropSupportsOverlays, {0}).i(kOfxImageEffectPropSupportsMultiResolution, {1})
            .i(kOfxImageEffectPropSupportsTiles, {0}).i(kOfxImageEffectPropTemporalClipAccess, {0}).s(kOfxImageEffectPropSupportedComponents, {kOfxImageComponentRGBA})
            .s(kOfxImageEffectPropSupportedPixelDepths, {kOfxBitDepthFloat}).s(kOfxImageEffectPropSupportedContexts, {kOfxImageEffectContextFilter}).i(kOfxImageEffectPropSupportsMultipleClipDepths, {0})
            .i(kOfxImageEffectPropSupportsMultipleClipPARs, {0}).i(kOfxImageEffectPropSetableFrameRate, {0}).i(kOfxImageEffectPropSetableFielding, {0}).i(kOfxImageEffectInstancePropSequentialRender, {0})
            .i(kOfxParamHostPropSupportsCustomInteract, {0}).i(kOfxParamHostPropSupportsStringAnimation, {0}).i(kOfxParamHostPropSupportsChoiceAnimation, {0}).i(kOfxParamHostPropSupportsBooleanAnimation, {0})
            .i(kOfxParamHostPropSupportsCustomAnimation, {0}).i(kOfxParamHostPropMaxParameters, {-1}).i(kOfxParamHostPropMaxPages, {0}).i(kOfxParamHostPropPageRowColumnCount, {0, 0})
            .s(kOfxImageEffectPropRenderQualityDraft, {"0"}).s(kOfxImageEffectHostPropNativeOrigin, {kOfxHostNativeOriginBottomLeft}).s(kOfxImageEffectPropOpenGLRenderSupported, {"false"})
            .s(kOfxImageEffectPropMetalRenderSupported, {"true"}).s(kOfxImageEffectPropCudaRenderSupported, {"false"}).s(kOfxImageEffectPropOpenCLRenderSupported, {"false"})
            .s("OfxImageEffectPropOpenCLSupported", {"false"}).s(kOfxImageEffectPropCudaStreamSupported, {"false"}).p(kOfxPropHostOSHandle, nullptr);
        host_ = {H(host), fetchSuite};
        if (auto f = (OfxStatus (*)(const OfxHost *))dlsym(lib, "OfxSetHost")) f(&host_);
        auto count = (int (*)())dlsym(lib, "OfxGetNumberOfPlugins"); auto get = (OfxPlugin * (*)(int)) dlsym(lib, "OfxGetPlugin");
        if (!count || !get || count() < 1) return "this is not an OpenFX plug-in";
        plugin = get(0); plugin->setHost(&host_);
        if (version.empty()) version = std::to_string(plugin->pluginVersionMajor) + "." + std::to_string(plugin->pluginVersionMinor);
        if (!good(call(plugin, kOfxActionLoad, nullptr))) return "the plug-in would not start";
        Effect base; base.props.s(kOfxPropType, {kOfxTypeImageEffect}).s(kOfxPropLabel, {""}).s(kOfxPluginPropFilePath, {bundle.c_str()});
        if (!good(call(plugin, kOfxActionDescribe, &base))) return "the plug-in would not describe itself";
        fx.props = base.props; Props ctx; ctx.s(kOfxImageEffectPropContext, {kOfxImageEffectContextFilter});
        if (!good(call(plugin, kOfxImageEffectActionDescribeInContext, &fx, &ctx))) return "the plug-in cannot be used on one picture";
        if (!fx.clip(kOfxImageEffectSimpleSourceClipName) || !fx.clip(kOfxImageEffectOutputClipName)) return "the plug-in takes no picture";
        for (auto p : fx.params) pristine.push_back(p->props);
        return "";
    }

    std::string map(int slot, const std::string &name, size_t size) {
        if (slot < 0 || slot > 1) return "no such slot";
        int fd = shm_open(name.c_str(), O_RDWR, 0); if (fd < 0) return "shared memory is gone";
        void *at = mmap(nullptr, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0); close(fd);
        if (at == MAP_FAILED) return "shared memory would not map";
        id<MTLBuffer> b = [gpu newBufferWithBytesNoCopy:at length:size options:MTLResourceStorageModeShared deallocator:nil];
        if (!b) { munmap(at, size); return "the GPU would not take the shared memory"; }
        if (memory[slot].at) { memory[slot].buffer = nil; munmap(memory[slot].at, memory[slot].size); }
        memory[slot] = {b, at, size}; W = Hh = 0; return "";
    }

    /// The choices of `list` for each setting of `by`, by name.
    NSDictionary *choices(const char *by, const char *list) {
        start({}); auto out = [NSMutableDictionary new]; auto p = fx.param(by), q = fx.param(list); if (!p || !q) return out;
        for (size_t i = 0; i < p->props.v[kOfxParamPropChoiceOption].size(); i++) {
            put(by, std::to_string(i)); out[@(p->props.str(kOfxParamPropChoiceOption, (int)i).c_str())] = options(q);
        }
        return out;
    }
    NSArray *options(const char *name) { auto p = fx.param(name); return p ? options(p) : @[]; }

    /// One picture from slot 0 to slot 1. Empty, or what went wrong.
    std::string render(int w, int h, double time, const Settings &wanted) {
        size_t row = (size_t)w * 16; if (w < 1 || h < 1 || memory[0].size < row * h || memory[1].size < row * h) return "the picture does not fit";
        // A choice can change other settings behind it (a stock its print, a category its stocks). Starting afresh
        // makes the picture depend on what was asked for and never on what was looked at before.
        bool afresh = !live || wanted.size() != applied.size();
        for (size_t i = 0; !afresh && i < wanted.size(); i++) {
            if (wanted[i] == applied[i]) continue;
            auto p = fx.param(wanted[i].first); afresh = wanted[i].first != applied[i].first || !p || p->type == kOfxParamTypeChoice;
        }
        if (w != W || h != Hh) { W = w; Hh = h; size(); }
        if (afresh) { if (auto e = start(wanted); !e.empty()) { stop(); return e; } }
        else for (size_t i = 0; i < wanted.size(); i++) if (wanted[i] != applied[i]) if (auto e = put(wanted[i].first, wanted[i].second); !e.empty()) return e;
        applied = wanted; now = time;
        fx.clip(kOfxImageEffectSimpleSourceClipName)->image.s(kOfxImagePropUniqueIdentifier, {("Source" + std::to_string(serial++)).c_str()});
        Props r;
        r.d(kOfxPropTime, {time}).s(kOfxImageEffectPropFieldToRender, {kOfxImageFieldNone}).i(kOfxImageEffectPropRenderWindow, {0, 0, W, Hh}).d(kOfxImageEffectPropRenderScale, {1, 1})
            .i(kOfxImageEffectPropSequentialRenderStatus, {0}).i(kOfxImageEffectPropInteractiveRenderStatus, {0}).i(kOfxImageEffectPropRenderQualityDraft, {0}).i(kOfxPropIsInteractive, {0})
            .d(kOfxImageEffectPropFrameRange, {0, endless}).d(kOfxImageEffectPropFrameStep, {1}).i(kOfxImageEffectPropMetalEnabled, {1}).i(kOfxImageEffectPropCudaEnabled, {0})
            .i(kOfxImageEffectPropOpenCLEnabled, {0}).i(kOfxImageEffectPropOpenGLEnabled, {0}).p(kOfxImageEffectPropMetalCommandQueue, (__bridge void *)queue);
        if (!begun) { call(plugin, kOfxImageEffectActionBeginSequenceRender, &fx, &r); begun = true; }
        auto s = call(plugin, kOfxImageEffectActionRender, &fx, &r);
        id<MTLCommandBuffer> c = [queue commandBuffer]; [c commit]; [c waitUntilCompleted];
        return good(s) ? "" : std::string("the plug-in could not draw the picture (") + named(s) + ")";
    }

  private:
    long serial = 0;

    static NSArray *options(Param *p) {
        auto a = [NSMutableArray new]; auto n = p->props.v[kOfxParamPropChoiceOption].size();
        for (size_t i = 0; i < n; i++) [a addObject:@(p->props.str(kOfxParamPropChoiceOption, (int)i).c_str())];
        return a;
    }

    void size() {
        double w = W, h = Hh;
        fx.props.d(kOfxImageEffectPropProjectSize, {w, h}).d(kOfxImageEffectPropProjectExtent, {w, h});
        for (auto c : fx.clips) {
            int slot = c->name == kOfxImageEffectSimpleSourceClipName ? 0 : c->name == kOfxImageEffectOutputClipName ? 1 : -1;
            if (slot >= 0) c->buffer = memory[slot].buffer;
            c->props.s(kOfxImageEffectPropPixelDepth, {kOfxBitDepthFloat}).s(kOfxImageEffectPropComponents, {kOfxImageComponentRGBA}).s(kOfxImageClipPropUnmappedPixelDepth, {kOfxBitDepthFloat})
                .s(kOfxImageClipPropUnmappedComponents, {kOfxImageComponentRGBA}).s(kOfxImageEffectPropPreMultiplication, {kOfxImageOpaque}).d(kOfxImagePropPixelAspectRatio, {1}).d(kOfxImageEffectPropFrameRate, {24})
                .d(kOfxImageEffectPropFrameRange, {0, endless}).d(kOfxImageEffectPropUnmappedFrameRange, {0, endless}).d(kOfxImageEffectPropUnmappedFrameRate, {24}).s(kOfxImageClipPropFieldOrder, {kOfxImageFieldNone})
                .i(kOfxImageClipPropConnected, {slot >= 0}).i(kOfxImageClipPropContinuousSamples, {0});
            c->image.s(kOfxPropType, {kOfxTypeImage}).s(kOfxImageEffectPropPixelDepth, {kOfxBitDepthFloat}).s(kOfxImageEffectPropComponents, {kOfxImageComponentRGBA}).s(kOfxImageEffectPropPreMultiplication, {kOfxImageOpaque})
                .d(kOfxImageEffectPropRenderScale, {1, 1}).d(kOfxImagePropPixelAspectRatio, {1}).i(kOfxImagePropBounds, {0, 0, W, Hh}).i(kOfxImagePropRegionOfDefinition, {0, 0, W, Hh}).i(kOfxImagePropRowBytes, {W * 16})
                .s(kOfxImagePropField, {kOfxImageFieldNone}).s(kOfxImagePropUniqueIdentifier, {c->name.c_str()}).p(kOfxImagePropData, slot < 0 ? nullptr : (__bridge void *)c->buffer);
        }
    }

    void stop() {
        if (!live) return;
        if (begun) { Props r; r.d(kOfxImageEffectPropFrameRange, {0, endless}).d(kOfxImageEffectPropFrameStep, {1}).d(kOfxImageEffectPropRenderScale, {1, 1}); call(plugin, kOfxImageEffectActionEndSequenceRender, &fx, &r); }
        call(plugin, kOfxActionDestroyInstance, &fx); live = begun = false; applied.clear();
    }

    /// A new instance on the plug-in's own defaults, then these settings in this order.
    std::string start(const Settings &settings) {
        stop();
        for (size_t i = 0; i < fx.params.size(); i++) { fx.params[i]->props = pristine[i]; reset(fx.params[i]); }
        fx.props.s(kOfxPropType, {kOfxTypeImageEffectInstance}).s(kOfxImageEffectPropContext, {kOfxImageEffectContextFilter}).p(kOfxPropInstanceData, nullptr)
            .d(kOfxImageEffectPropProjectOffset, {0, 0}).d(kOfxImageEffectPropProjectPixelAspectRatio, {1}).d(kOfxImageEffectInstancePropEffectDuration, {endless})
            .i(kOfxImageEffectInstancePropSequentialRender, {0}).d(kOfxImageEffectPropFrameRate, {24}).i(kOfxPropIsInteractive, {0});
        if (!W) { W = 16; Hh = 16; size(); W = Hh = 0; }
        if (!good(call(plugin, kOfxActionCreateInstance, &fx))) return "the plug-in would not start";
        live = true;
        for (auto &[k, v] : settings) if (auto e = put(k, v); !e.empty()) return e;
        Props prefs; prefs.d(kOfxImageEffectPropFrameRate, {24}).s(kOfxImageClipPropFieldOrder, {kOfxImageFieldNone}).s(kOfxImageEffectPropPreMultiplication, {kOfxImageOpaque}).i(kOfxImageClipPropContinuousSamples, {0}).i(kOfxImageEffectFrameVarying, {0});
        for (auto c : fx.clips) prefs.s(("OfxImageClipPropComponents_" + c->name).c_str(), {kOfxImageComponentRGBA}).s(("OfxImageClipPropDepth_" + c->name).c_str(), {kOfxBitDepthFloat}).d(("OfxImageClipPropPAR_" + c->name).c_str(), {1});
        call(plugin, kOfxImageEffectActionGetClipPreferences, &fx, nullptr, &prefs);
        return "";
    }

    /// A setting as a person would change it. A value of "@Name" picks a choice by its name.
    std::string put(const std::string &k, const std::string &v) {
        auto p = fx.param(k); if (!p || p->value.empty()) return "this version has no setting “" + k + "”";
        if (v.size() > 1 && v[0] == '@') {
            int n = -1; auto &o = p->props.v[kOfxParamPropChoiceOption];
            for (size_t i = 0; i < o.size(); i++) if (p->props.str(kOfxParamPropChoiceOption, (int)i) == v.substr(1)) { n = (int)i; break; }
            if (n < 0) return "this version has no “" + v.substr(1) + "”";
            p->value[0] = n;
        } else if (std::get_if<int>(&p->value[0])) p->value[0] = atoi(v.c_str());
        else if (std::get_if<double>(&p->value[0])) p->value[0] = atof(v.c_str());
        else p->value[0] = v;
        Props c; c.s(kOfxPropType, {kOfxTypeParameter}).s(kOfxPropName, {k.c_str()}).s(kOfxPropChangeReason, {kOfxChangeUserEdited}).d(kOfxPropTime, {now}).d(kOfxImageEffectPropRenderScale, {1, 1});
        Props r; r.s(kOfxPropChangeReason, {kOfxChangeUserEdited});
        call(plugin, kOfxActionBeginInstanceChanged, &fx, &r); call(plugin, kOfxActionInstanceChanged, &fx, &c); call(plugin, kOfxActionEndInstanceChanged, &fx, &r);
        return "";
    }
};

/// One request a line, one reply a line:
///
///     map SLOT NAME BYTES                    shared memory for the picture in (0) or out (1)   → ok
///     list                                   what can be chosen, as JSON                        → {…}
///     frame WIDTH HEIGHT TIME COUNT          then COUNT lines "setting=value"                   → ok
///
/// or "error " and a sentence. The end of stdin is the end of the process, so none outlives the app.
int main(int argc, char **argv) {
    if (argc != 2) { fprintf(stderr, "mcvault-ofx BUNDLE\n"); return 2; }
    replies = fdopen(dup(STDOUT_FILENO), "w"); dup2(STDERR_FILENO, STDOUT_FILENO);   // a plug-in may print; replies stay clean
    signal(SIGPIPE, SIG_DFL);
    static Plugin plugin; std::string e;
    @autoreleasepool { e = plugin.load(argv[1]); }
    if (!e.empty()) { reply("error " + e); return 1; }
    reply("ready " + plugin.version);
    char *line = nullptr; size_t room = 0; ssize_t n;
    auto next = [&] { n = getline(&line, &room, stdin); if (n > 0 && line[n - 1] == '\n') line[n - 1] = 0; return n > 0; };
    while (next()) @autoreleasepool {
        char name[64]; int slot, w, h, count; size_t bytes; double time;
        if (sscanf(line, "map %d %63s %zu", &slot, name, &bytes) == 3) { e = plugin.map(slot, name, bytes); reply(e.empty() ? "ok" : "error " + e); }
        else if (!strcmp(line, "list")) {
            NSDictionary *d = @{@"stocks": plugin.choices("filmCategory", "film"), @"prints": plugin.choices("printCategory", "paper"), @"formats": plugin.options("filmFormat")};
            NSData *j = [NSJSONSerialization dataWithJSONObject:d options:0 error:nil]; reply(std::string((const char *)j.bytes, j.length));
        } else if (sscanf(line, "frame %d %d %lf %d", &w, &h, &time, &count) == 4) {
            std::vector<std::pair<std::string, std::string>> settings;
            while (count-- > 0 && next()) { std::string s = line; auto at = s.find('='); if (at != s.npos) settings.push_back({s.substr(0, at), s.substr(at + 1)}); }
            e = plugin.render(w, h, time, settings); reply(e.empty() ? "ok" : "error " + e);
        } else reply("error unknown request");
    }
    _exit(0);   // a plug-in's own clean-up at exit is not worth a crash report
}
