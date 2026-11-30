// The Java side of the Android app, natively: the static methods the engine calls through JNI (see the
// decompiled GL2JNILib, GL2JNIActivity, SUtils, Device and InAppBilling classes). Anything not defined here
// is logged by jni.c when called ("java: ... not implemented").
#import <UIKit/UIKit.h>
#import <OpenGLES/EAGL.h>
#include <sys/mount.h>
#include "jni.h"
#include "elfload.h"
#include "java.h"

#define GLF "com/gameloft/glf/"
#define PKG "com/gameloft/android/AMAZ/GloftKRAS/"

static char g_data[1024], g_files[1024], g_cache[1024];
static int g_winW = 1, g_winH = 1;
static volatile int g_viewRequested;
int java_view_settings[5] = {24, 24, 0, 0, 0};   // colour, depth, stencil, samples, coverage

// GL contexts: 0 is the screen's (made by the host), 1.. are the engine's loader contexts, all sharing objects.
static EAGLContext *g_ctx[8];
static int g_nctx;

void java_set_window(int w, int h) { g_winW = w; g_winH = h; }
int java_view_requested(void) { return g_viewRequested; }
void java_set_contexts(EAGLContext *main, int extra) {
    g_ctx[0] = main;
    g_nctx = 1;
    for (int i = 0; i < extra && g_nctx < 8; i++) g_ctx[g_nctx++] = [[EAGLContext alloc] initWithAPI:main.API sharegroup:main.sharegroup];
}
int java_context_count(void) { return g_nctx; }

static JValue ret_i(int v) { JValue r = {0}; r.i = v; return r; }
static JValue ret_j(int64_t v) { JValue r = {0}; r.j = v; return r; }
static JValue ret_f(float v) { JValue r = {0}; r.f = v; return r; }
static JValue ret_l(void *v) { JValue r = {0}; r.l = v; return r; }
static JValue ret_s(const char *s) { return ret_l(jni_string(s)); }
#define J(name) static JValue name(JObject *self, const JValue *a)
#define UNUSED (void)self; (void)a

// A native of the host runtime (libKRAS.so exports Java_<class>_<method>).
void *java_native(const char *sym) {
    void *p = elf_sym(java_host(), sym);
    if (!p) elf_log("native %s missing", sym);
    return p;
}

// ---------------------------------------------------------------- GL2JNILib
J(createView) { UNUSED; elf_log("java: createView"); g_viewRequested = 1; return ret_i(0); }
J(setupPaths) {
    UNUSED;
    elf_log("java: setupPaths %s %s %s", g_data, g_files, g_cache);
    void (*f)(void *, void *, void *, void *, void *) = java_native("Java_com_gameloft_glf_GL2JNILib_setPaths");
    f(jni_env(), jni_class(GLF "GL2JNILib"), jni_string(g_data), jni_string(g_files), jni_string(g_cache));
    return ret_i(0);
}
J(setViewSettings) {
    (void)self;
    for (int i = 0; i < 5; i++) java_view_settings[i] = a[i].i;
    elf_log("java: setViewSettings %d %d %d %d %d", a[0].i, a[1].i, a[2].i, a[3].i, a[4].i);
    return ret_i(0);
}
J(setCurrentContext) {
    (void)self;
    int i = a[0].i;
    if (i < 0) { [EAGLContext setCurrentContext:nil]; return ret_i(1); }
    if (i >= g_nctx) return ret_i(0);
    BOOL ok = [EAGLContext setCurrentContext:g_ctx[i]];
    if (!ok) elf_log("java: setCurrentContext(%d) failed", i);
    return ret_i(ok);
}
J(nop) { UNUSED; return ret_i(0); }
J(empty) { UNUSED; return ret_s(""); }
J(getResource) {
    (void)self;
    const char *n = jni_cstr(a[0].l) ?: "";
    while (*n == '.' || *n == '/') n++;
    char path[1200];
    snprintf(path, sizeof path, "%s/%s", g_data, n);
    NSData *d = [NSData dataWithContentsOfFile:@(path)];
    if (!d) { elf_log("java: getResource %s: not found", n); return ret_l(NULL); }
    JObject *arr = jni_array(1, (int)d.length);
    memcpy(arr->data, d.bytes, d.length);
    return ret_l(arr);
}
J(windowWidth) { UNUSED; return ret_i(g_winW); }
J(windowHeight) { UNUSED; return ret_i(g_winH); }
// The device the revival was made on; the engine picks its quality settings from these.
J(manufacturer) { UNUSED; return ret_s("samsung"); }
J(deviceName) { UNUSED; return ret_s("SM-S948B"); }
J(firmware) { UNUSED; return ret_s("17"); }
J(cores) { UNUSED; return ret_i((int)NSProcessInfo.processInfo.activeProcessorCount); }
J(cpuMhz) { UNUSED; return ret_f(4000); }
J(totalRam) { UNUSED; return ret_f(NSProcessInfo.processInfo.physicalMemory / 1048576.0f); }
J(freeRam) { UNUSED; return ret_f(2048); }
J(freeDisk) {
    UNUSED;
    struct statfs s;
    if (statfs(g_data, &s)) return ret_i(4 << 20);
    uint64_t kb = (uint64_t)s.f_bavail * s.f_bsize / 1024;
    return ret_i(kb > 0x7fffffff ? 0x7fffffff : (int)kb);
}
J(mac) { (void)self; return ret_s(a[0].z ? "" : "02:00:00:00:00:00"); }
static NSString *install_id(void) {
    NSUserDefaults *u = NSUserDefaults.standardUserDefaults;
    NSString *s = [u stringForKey:@"install_id"];
    if (!s) {
        s = [[NSUUID.UUID.UUIDString stringByReplacingOccurrencesOfString:@"-" withString:@""] lowercaseString];
        [u setObject:s forKey:@"install_id"];
    }
    return s;
}
J(udid) {
    (void)self;
    NSString *s = install_id();
    if (a[0].z) s = [[s dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0];
    return ret_s(s.UTF8String);
}
J(installId) { UNUSED; return ret_s(install_id().UTF8String); }
J(phoneLanguage) {
    UNUSED;
    NSString *lang = NSLocale.preferredLanguages.firstObject ?: @"en";
    return ret_s([lang substringToIndex:MIN((NSUInteger)2, lang.length)].UTF8String);
}

// ---------------------------------------------------------------- GL2JNIActivity
J(exitGame) { UNUSED; elf_log("java: sExitGame"); exit(0); }
J(keepScreenOn) {
    (void)self;
    BOOL on = a[0].z;
    dispatch_async(dispatch_get_main_queue(), ^{ UIApplication.sharedApplication.idleTimerDisabled = on; });
    return ret_i(0);
}
J(millis) { UNUSED; return ret_j((int64_t)(NSDate.date.timeIntervalSince1970 * 1000)); }
static NSString *stored_key(JObject *k) { return [@"MySavedData." stringByAppendingString:@(jni_cstr(k) ?: "")]; }
J(getStoredInt) {
    (void)self;
    id v = [NSUserDefaults.standardUserDefaults objectForKey:stored_key(a[0].l)];
    return ret_i(v ? [v intValue] : a[1].i);
}
J(putStoredInt) { (void)self; [NSUserDefaults.standardUserDefaults setInteger:a[1].i forKey:stored_key(a[0].l)]; return ret_i(0); }
J(logArgs) {
    (void)self;
    elf_log("java: alert/toast %s / %s", jni_cstr(a[0].l) ?: "", jni_cstr(a[1].l) ?: "");
    return ret_i(0);
}

// ---------------------------------------------------------------- SUtils / Device / InAppBilling
static JObject *g_context;
J(getContext) { UNUSED; return ret_l(g_context); }
J(package) { UNUSED; return ret_s("com.gameloft.android.AMAZ.GloftKRAS"); }
J(saveFolder) { UNUSED; return ret_s(g_files); }
static NSString *pref_key(JObject *file, JObject *k) {
    return [NSString stringWithFormat:@"%s.%s", jni_cstr(file) ?: "", jni_cstr(k) ?: ""];
}
J(prefString2) { (void)self; return ret_s([NSUserDefaults.standardUserDefaults stringForKey:pref_key(a[1].l, a[0].l)].UTF8String ?: ""); }
J(prefString3) {
    (void)self;
    NSString *v = [NSUserDefaults.standardUserDefaults stringForKey:pref_key(a[2].l, a[0].l)];
    return v ? ret_s(v.UTF8String) : ret_l(a[1].l);
}
J(newBundle) { UNUSED; return ret_l(jni_object(jni_class("android/os/Bundle"))); }
J(myPid) { UNUSED; return ret_i(getpid()); }

void java_setup(const char *dataDir, const char *filesDir, const char *cacheDir) {
    strlcpy(g_data, dataDir, sizeof g_data);
    strlcpy(g_files, filesDir, sizeof g_files);
    strlcpy(g_cache, cacheDir, sizeof g_cache);
    g_context = jni_object(jni_class("android/content/Context"));
    const char *L = GLF "GL2JNILib", *A = GLF "GL2JNIActivity";
    jni_define(L, "createView", "()V", true, createView);
    jni_define(L, "setupPaths", "()V", true, setupPaths);
    jni_define(L, "setViewSettings", "(IIIII)V", true, setViewSettings);
    jni_define(L, "setCurrentContext", "(I)Z", true, setCurrentContext);
    jni_define(L, "enableAccelerometer", "(ZF)V", true, nop);
    jni_define(L, "setResourcePath", "(Ljava/lang/String;)V", true, nop);
    jni_define(L, "getResource", "(Ljava/lang/String;)[B", true, getResource);
    jni_define(L, "GetWindowWidth", "()I", true, windowWidth);
    jni_define(L, "GetWindowHeight", "()I", true, windowHeight);
    jni_define(L, "GetManufacturer", "()Ljava/lang/String;", true, manufacturer);
    jni_define(L, "GetDeviceName", "()Ljava/lang/String;", true, deviceName);
    jni_define(L, "GetDeviceFirmware", "()Ljava/lang/String;", true, firmware);
    jni_define(L, "JGetNumberOfCores", "()I", true, cores);
    jni_define(L, "JGetMaxCPUSpeed", "()F", true, cpuMhz);
    jni_define(L, "JGetCurrentCPUSpeed", "()F", true, cpuMhz);
    jni_define(L, "JGetMaxAvailableRam", "()F", true, totalRam);
    jni_define(L, "JGetFreeRam", "()F", true, freeRam);
    jni_define(L, "JGetFreeDiskSpace", "()I", true, freeDisk);
    jni_define(L, "sGetMAC", "(Z)Ljava/lang/String;", true, mac);
    jni_define(L, "sGetUDID", "(Z)Ljava/lang/String;", true, udid);
    jni_define(L, "sGetPhoneLanguage", "()Ljava/lang/String;", true, phoneLanguage);

    jni_define(A, "FullScreenToggleShowBar", "()V", true, nop);
    jni_define(A, "FullScreenToggleHideBar", "()V", true, nop);
    jni_define(A, "isWifiOn", "()Z", true, nop);
    jni_define(A, "sGLLiveLaunch", "(ILjava/lang/String;Ljava/lang/String;)V", true, nop);
    jni_define(A, "sGLLiveNotifyTrophy", "(I)V", true, nop);
    jni_define(A, "sGLLiveWelcome", "()V", true, nop);
    jni_define(A, "sGLLiveGetUsername", "()Ljava/lang/String;", true, empty);
    jni_define(A, "sGLLiveGetPassword", "()Ljava/lang/String;", true, empty);
    jni_define(A, "sIGPLaunch", "(ILjava/lang/String;)V", true, nop);
    jni_define(A, "sLaunchWelcomeScreen", "(I)V", true, nop);
    jni_define(A, "sBrowserLaunch", "(Ljava/lang/String;)V", true, nop);
    jni_define(A, "sShowKeyboard", "(ILjava/lang/String;I)V", true, nop);
    jni_define(A, "sIsKeyboardVisible", "()I", true, nop);
    jni_define(A, "sGetKeyboardText", "()[B", true, nop);
    jni_define(A, "sExitGame", "()V", true, exitGame);
    jni_define(A, "sSendToBackground", "()V", true, nop);
    jni_define(A, "sKeepScreenOn", "(Z)V", true, keepScreenOn);
    jni_define(A, "sGetMilliseconds", "()J", true, millis);
    jni_define(A, "sGetOBBFilename", "()Ljava/lang/String;", true, empty);
    jni_define(A, "sGetStoredInt", "(Ljava/lang/String;I)I", true, getStoredInt);
    jni_define(A, "sPutStoredInt", "(Ljava/lang/String;I)V", true, putStoredInt);
    jni_define(A, "sShowAlert", "(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;)V", true, logArgs);
    jni_define(A, "sShowToast", NULL, true, logArgs);

    jni_define(PKG "GLUtils/SUtils", "getContext", "()Landroid/content/Context;", true, getContext);
    jni_define(PKG "GLUtils/SUtils", "getPackage", "()Ljava/lang/String;", true, package);
    jni_define(PKG "GLUtils/SUtils", "getSaveFolder", "()Ljava/lang/String;", true, saveFolder);
    jni_define(PKG "GLUtils/SUtils", "getPreferenceString", "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;", true, prefString2);
    jni_define(PKG "GLUtils/SUtils", "getPreferenceString", "(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;", true, prefString3);
    jni_define(PKG "GLUtils/SUtils", "shareInfo", "(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;)V", true, nop);
    jni_define(PKG "GLUtils/Device", "d1", "()Ljava/lang/String;", true, installId);
    jni_define(PKG "GLUtils/Device", "getAndroidId", "()Ljava/lang/String;", true, installId);
    jni_define(PKG "GLUtils/Device", "getUserAgent", "()Ljava/lang/String;", true, empty);
    jni_define(PKG "iab/InAppBilling", "getTotalItems", "()I", true, nop);
    jni_define(PKG "iab/InAppBilling", "getData", "(Landroid/os/Bundle;)Landroid/os/Bundle;", true, newBundle);
    jni_define(PKG "iab/InAppBilling", "GetState", "()I", true, nop);
    jni_define("android/os/Process", "myPid", "()I", true, myPid);
}

JObject *java_context(void) { return g_context; }
