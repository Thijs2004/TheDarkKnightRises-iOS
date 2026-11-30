// The Dark Knight Rises on iOS: boots the Android runtime (libKRAS.so + the recompiled engine) and plays the
// part of the Android activity and GL view (see the decompiled GL2JNIActivity, GL2JNIView and GameActivity).
// Like GL2JNIView's render thread, the engine runs on a thread of its own, paced by a display link there.
#import <UIKit/UIKit.h>
#import <OpenGLES/EAGL.h>
#import <OpenGLES/ES2/gl.h>
#import <QuartzCore/QuartzCore.h>
#import <AVFoundation/AVFoundation.h>
#include <pthread.h>
#include "elfload.h"
#include "bionic.h"
#include "java.h"
#import "settings.h"
#include "host_syms.h"

extern char elf_host_base[], elf_aot_base[];   // the baked ELF images (gen/host.s, gen/aot.s)
extern int game_surface_width, game_surface_height;
void input_touched(void);
int present_init(CAMetalLayer *layer, EAGLContext *ctx, int w, int h);
void present_configure_layer(CAMetalLayer *layer, int w, int h);
void present_begin(void);
void present_end(void);

static char g_dataDir[1024], g_files[1024], g_cache[1024], g_lib[1024], g_libdir[1024];

// ---------------------------------------------------------------- paths and properties
const char *bionic_path(const char *p) {
    static __thread char buf[1024];
    if (!p) return p;
    static const struct { const char *from; int which; } maps[] = {
        {"/sdcard/Android/data/com.gameloft.android.AMAZ.GloftKRAS/files", 0},
        {"/sdcard/Android/data/com.redmemories.darkknightrises/files", 0},
        {"/sdcard/gameloft/games/GloftKRAS", 0},
        {"/data/data/com.redmemories.darkknightrises/files", 3},
        {"/data/user/0/com.redmemories.darkknightrises/files", 3},
        {"/storage/emulated/0/Android/data/com.redmemories.darkknightrises/files", 0},
        {"/data/data/com.redmemories.darkknightrises", 1},
        {"/data/data/com.gameloft.android.AMAZ.GloftKRAS", 1},
        {"/data/user/0/com.gameloft.android.AMAZ.GloftKRAS", 1},
        {"/data/app/tdkr/lib/arm64", 2},
    };
    for (size_t i = 0; i < sizeof maps / sizeof maps[0]; i++) {
        size_t n = strlen(maps[i].from);
        if (!strncmp(p, maps[i].from, n) && (p[n] == 0 || p[n] == '/')) {
            const char *base = maps[i].which == 0 ? g_dataDir : maps[i].which == 1 ? g_lib : maps[i].which == 2 ? g_libdir : g_files;
            snprintf(buf, sizeof buf, "%s%s", base, p + n);
            return buf;
        }
    }
    return p;
}
const char *bionic_property(const char *name) {
    const char *env = getenv("TDKR_PROPS");   // e.g. "debug.tdkr.gamepad=1;..."
    if (env) {
        const char *p = strstr(env, name);
        if (p && p[strlen(name)] == '=') {
            static char v[92];
            const char *s = p + strlen(name) + 1, *e = strchr(s, ';');
            size_t n = e ? (size_t)(e - s) : strlen(s);
            if (n > 91) n = 91;
            memcpy(v, s, n);
            v[n] = 0;
            return v;
        }
    }
    return NULL;
}

// ---------------------------------------------------------------- natives (Java_com_gameloft_glf_GL2JNILib_*)
typedef void (*V0)(void *, void *);
typedef void (*VI)(void *, void *, int);
typedef void (*VZ)(void *, void *, uint8_t);
typedef void (*VII)(void *, void *, int, int);
typedef void (*VIIII)(void *, void *, int, int, int, int);
typedef void (*VL)(void *, void *, void *);
typedef int (*I0)(void *, void *);
#define LIB(m) java_native("Java_com_gameloft_glf_GL2JNILib_" m)
static void *lib_cls(void) { return jni_class("com/gameloft/glf/GL2JNILib"); }
static void call0(const char *m) { ((V0)java_native(m))(jni_env(), lib_cls()); }

static ElfImage *g_host;
ElfImage *java_host(void) { return g_host; }

static void prepare_data(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0];
    NSString *lib = NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES)[0];
    NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES)[0];
    NSString *files = [docs stringByAppendingPathComponent:@"saves"];   // getFilesDir: the save games
    [fm createDirectoryAtPath:files withIntermediateDirectories:YES attributes:nil error:nil];
    [fm createDirectoryAtPath:caches withIntermediateDirectories:YES attributes:nil error:nil];
    strlcpy(g_files, files.fileSystemRepresentation, sizeof g_files);
    strlcpy(g_cache, caches.fileSystemRepresentation, sizeof g_cache);
    strlcpy(g_lib, lib.fileSystemRepresentation, sizeof g_lib);
    NSString *data = [docs stringByAppendingPathComponent:@"GameData"];   // getExternalFilesDir: the game data
    const char *dev = getenv("TDKR_DATA");   // simulator: use the extracted data on the Mac directly
    if (dev) data = @(dev);
    else if (![fm fileExistsAtPath:[data stringByAppendingPathComponent:@".revived_data_v1"]]) {
        // First launch (SetupActivity): clone the bundled data (APFS clone, no extra space).
        NSString *bundled = [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"GameData"];
        [fm createDirectoryAtPath:data withIntermediateDirectories:YES attributes:nil error:nil];
        for (NSString *f in [fm contentsOfDirectoryAtPath:bundled error:nil]) {
            NSError *err;
            NSString *to = [data stringByAppendingPathComponent:f];
            [fm removeItemAtPath:to error:nil];
            if (![fm copyItemAtPath:[bundled stringByAppendingPathComponent:f] toPath:to error:&err])
                elf_log("copy %s failed: %s", f.UTF8String, err.localizedDescription.UTF8String);
        }
    }
    strlcpy(g_dataDir, data.fileSystemRepresentation, sizeof g_dataDir);
    strlcpy(g_libdir, [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"lib"].fileSystemRepresentation, sizeof g_libdir);
    elf_log("data %s, saves %s", g_dataDir, g_files);
}

static void boot_runtime(void) {
    prepare_data();
    ElfImage *aot = elf_register("libKRASaot.so", elf_aot_base);
    g_host = elf_register("libKRAS.so", elf_host_base);
    elf_link(aot, bionic_resolve);
    elf_link(g_host, bionic_resolve);
    void arm32_install(uintptr_t hostBase);
    arm32_install(elf_base(g_host));   // dynarmic's JIT entry -> our ARM interpreter
    void guestheap_install(uintptr_t hostBase);
    guestheap_install(elf_base(g_host));   // slack after guest heap blocks (see guestheap.c)
    void spinlock_install(uintptr_t hostBase);
    spinlock_install(elf_base(g_host));    // dynarmic's spin lock without generated code
    elf_run_init(aot);
    elf_run_init(g_host);
    java_setup(g_dataDir, g_files, g_cache);
    audio_setup();
    signature_setup(g_dataDir);
    int (*onload)(void *, void *) = elf_sym(g_host, "JNI_OnLoad");
    elf_log("JNI_OnLoad -> %#x", onload(jni_vm(), NULL));
}

// ---------------------------------------------------------------- frame rate
// The engine paces itself: glf App+0x11f0c holds its fps (setFPS(60) in game, 1000 while loading) and
// App+0x11f10 the frame time in ms; each frame it sleeps whole milliseconds until that time is up (~54 fps
// for 60). Where it asks for 60 we put the chosen rate, with a frame time a bit under the display interval,
// so presenting (Metal's drawable queue at the display rate) sets the exact pace.
#define GUEST_APP_GOT 0x01bc62e4u   // GOT slot of glf::App's instance pointer (glf::App::GetInstance)
static void engine_frame_rate(int fps) {
    uint8_t *mem = *(uint8_t **)(elf_base(g_host) + ELF_host__ZN3mem6g_baseE);
    if (!mem) return;
    uint32_t var = *(uint32_t *)(mem + GUEST_APP_GOT);
    uint32_t app = var ? *(uint32_t *)(mem + var) : 0;
    if (!app) return;
    int32_t *rate = (int32_t *)(mem + app + 0x11f0c);
    float *ms = (float *)(mem + app + 0x11f10);
    static int seen = -1;
    if (*rate != seen) { elf_log("engine frame rate %d (%.2f ms), app %#x", *rate, *ms, app); seen = *rate; }
    if (*rate != 60 && *rate != fps) return;   // loading (1000) and anything else stays as the engine set it
    *rate = fps;
    *ms = 1000.0f / fps * 0.7f;   // the engine oversleeps (whole ms + a 1 ms yield); the display paces
}

// ---------------------------------------------------------------- the game thread
typedef struct { int action, x, y, id; } Touch;
static Touch g_touchq[256];
static int g_ntouch;
static pthread_mutex_t g_touchLock = PTHREAD_MUTEX_INITIALIZER;
static void queue_touch(int action, int x, int y, int id) {
    pthread_mutex_lock(&g_touchLock);
    if (g_ntouch < 256) g_touchq[g_ntouch++] = (Touch){action, x, y, id};
    pthread_mutex_unlock(&g_touchLock);
}

@interface Game : NSObject
- (instancetype)initWithLayer:(CAMetalLayer *)layer width:(int)w height:(int)h;
- (void)setActive:(BOOL)active;
@property(nonatomic, copy) void (^onFps)(double fps);
@end

@implementation Game {
    CAMetalLayer *_layer;
    EAGLContext *_ctx;
    int _w, _h;
    NSThread *_thread;
    BOOL _viewUp, _paused;
    volatile int _wantPause;     // main thread -> game thread
    dispatch_semaphore_t _ack;
    long _frame;
    int _frames;
    CFTimeInterval _fpsSince;
}

- (instancetype)initWithLayer:(CAMetalLayer *)layer width:(int)w height:(int)h {
    self = [super init];
    _layer = layer;
    _w = w;
    _h = h;
    _ack = dispatch_semaphore_create(0);
    _thread = [[NSThread alloc] initWithTarget:self selector:@selector(run) object:nil];
    _thread.name = @"GLThread";
    _thread.stackSize = 8 << 20;
    _thread.qualityOfService = NSQualityOfServiceUserInteractive;
    [_thread start];
    return self;
}

- (void)run {
    @autoreleasepool { [self setUp]; }
    [self loop];
}

- (void)setUp {
    // OpenGL ES 3 like the Android phones the revival runs on (the engine itself draws with ES 2 calls).
    _ctx = getenv("TDKR_ES2") ? nil : [[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES3];
    if (!_ctx) _ctx = [[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES2];
    [EAGLContext setCurrentContext:_ctx];
    if (present_init(_layer, _ctx, _w, _h)) elf_log("FATAL: presenter setup failed");
    game_surface_width = _w;
    game_surface_height = _h;
    java_set_window(_w, _h);
    elf_log("GL ES%d surface %dx%d, screen up to %ld Hz", (int)_ctx.API, _w, _h, (long)UIScreen.mainScreen.maximumFramesPerSecond);
    boot_runtime();
    // GameActivity.onCreate: InAppBilling.init; onStart: GL2JNILib.init, nativeSetXperiaPlay(false)
    ((VL)java_native("Java_com_gameloft_android_AMAZ_GloftKRAS_iab_InAppBilling_nativeInit"))(
        jni_env(), jni_class("com/gameloft/android/AMAZ/GloftKRAS/iab/InAppBilling"), java_context());
    call0("Java_com_gameloft_glf_GL2JNILib_init");
    ((VZ)LIB("nativeSetXperiaPlay"))(jni_env(), lib_cls(), 0);
    input_setup();
    elf_log("engine started");
}

- (void)loop {
    // Like GL2JNIView's render loop: step() back to back. The engine paces itself (it sleeps until its frame
    // time is up) and presenting waits for a free drawable; a display link on top of that made a second
    // limiter, and frames that just missed a tick waited for the next one (~45 fps instead of 60).
    // The 30 fps setting is enforced here.
    double minFrame = setting_fps() == 30 ? 1.0 / 30 : 0;
    CFTimeInterval last = 0;
    for (;;) @autoreleasepool {
        if (![self frame]) { usleep(5000); continue; }
        if (minFrame) {
            CFTimeInterval now = CACurrentMediaTime(), wait = last + minFrame - now;
            if (wait > 0) usleep((useconds_t)(wait * 1e6));
            last = CACurrentMediaTime();
        }
    }
}

// GL2JNIView.createContexts + the first onSurfaceCreated/onSurfaceChanged
- (void)createView {
    call0("Java_com_gameloft_glf_GL2JNILib_initGL");
    call0("Java_com_gameloft_glf_GL2JNILib_InitViewSettings");
    int extra = ((I0)LIB("getNumExtraContext"))(jni_env(), lib_cls());
    java_set_contexts(_ctx, extra);
    if (java_context_count() - 1 != extra) ((VI)LIB("setNumExtraContext"))(jni_env(), lib_cls(), java_context_count() - 1);
    elf_log("GL contexts: main + %d extra", java_context_count() - 1);
    [EAGLContext setCurrentContext:_ctx];
    ((VZ)LIB("stateChanged"))(jni_env(), lib_cls(), 1);
    ((VII)LIB("resize"))(jni_env(), lib_cls(), _w, _h);
    _viewUp = YES;
}

- (BOOL)frame {
    if (_wantPause != _paused) {
        _paused = _wantPause;
        if (_paused) {
            if (_viewUp) call0("Java_com_gameloft_glf_GL2JNILib_onPause");
            glFinish();   // no GL work may run once the app is in the background
            audio_pause(1);
        } else {
            audio_pause(0);
            if (_viewUp) call0("Java_com_gameloft_glf_GL2JNILib_onResume");
        }
        dispatch_semaphore_signal(_ack);
    }
    if (_paused) return NO;
    [EAGLContext setCurrentContext:_ctx];
    if (!_viewUp) {
        if (!java_view_requested()) return NO;
        [self createView];
    }
    CFTimeInterval t0 = CACurrentMediaTime();
    present_begin();
    Touch q[256];
    pthread_mutex_lock(&g_touchLock);
    int n = g_ntouch;
    memcpy(q, g_touchq, sizeof(Touch) * n);
    g_ntouch = 0;
    pthread_mutex_unlock(&g_touchLock);
    VIIII touch = (VIIII)LIB("touchEvent");
    for (int i = 0; i < n; i++) touch(jni_env(), lib_cls(), q[i].action, q[i].x, q[i].y, q[i].id);
    [self scriptedTaps];
    input_frame();
    engine_frame_rate(setting_fps());
    call0("Java_com_gameloft_glf_GL2JNILib_step");
    [EAGLContext setCurrentContext:_ctx];
    CFTimeInterval t1 = CACurrentMediaTime();
    if (((I0)LIB("MyIsPause"))(jni_env(), lib_cls()) != 1) present_end();
    CFTimeInterval t2 = CACurrentMediaTime();
    [self timeGame:t1 - t0 present:t2 - t1];
    return YES;
}

// Called on the main thread; waits (briefly) until the game thread has paused, so no GL runs in the background.
- (void)setActive:(BOOL)active {
    if (_wantPause == !active) return;
    _wantPause = !active;
    dispatch_semaphore_wait(_ack, dispatch_time(DISPATCH_TIME_NOW, 1500 * NSEC_PER_MSEC));
}

// Every 5 s: real refresh rate, and how long the game and the presenting take per frame.
- (void)timeGame:(double)game present:(double)pres {
    static double sumG, sumP, maxG, since;
    static int n;
    sumG += game; sumP += pres; n++;
    if (game > maxG) maxG = game;
    double now = CACurrentMediaTime();
    if (!since) since = now;
    if (now - since >= 5) {
        elf_log("frames: %.1f/s, game %.2f ms avg (max %.1f), present %.2f ms avg", n / (now - since), sumG / n * 1000, maxG * 1000, sumP / n * 1000);
        sumG = sumP = maxG = 0; n = 0; since = now;
    }
    _frames++;
    if (now - _fpsSince >= 0.5) {
        double fps = _frames / (now - _fpsSince);
        _frames = 0;
        _fpsSince = now;
        void (^cb)(double) = self.onFps;
        if (cb) dispatch_async(dispatch_get_main_queue(), ^{ cb(fps); });
    }
}

// Testing in the simulator: TDKR_TAPS="frame:x,y;frame:x,y" taps at fractions of the screen (0..1) at the given
// frame numbers (counted from the first frame the engine draws).
- (void)scriptedTaps {
    static const char *taps;
    _frame++;
    if (!taps) taps = getenv("TDKR_TAPS") ?: "";
    for (const char *p = taps; *p;) {
        long f = strtol(p, (char **)&p, 10);
        if (*p != ':') break;
        double x = strtod(p + 1, (char **)&p);
        if (*p != ',') break;
        double y = strtod(p + 1, (char **)&p);
        if (f == _frame || f + 3 == _frame) {
            ((VIIII)LIB("touchEvent"))(jni_env(), lib_cls(), f == _frame ? 1 : 0, (int)(x * _w), (int)(y * _h), 0);
            elf_log("test tap %s at %.2f,%.2f (frame %ld)", f == _frame ? "down" : "up", x, y, _frame);
        }
        if (*p == ';') p++;
    }
}
@end

// ---------------------------------------------------------------- view controller
@interface GameView : UIView
@end
@implementation GameView
+ (Class)layerClass { return CAMetalLayer.class; }   // GL frames are shown through Metal (present.m)
@end

@interface GameVC : UIViewController
- (void)setActive:(BOOL)active;
@end
@implementation GameVC {
    Game *_game;
    CADisplayLink *_rateHint;
    UILabel *_fpsLabel;
    NSMutableArray *_touches;
}

- (void)loadView {
    GameView *v = [GameView new];
    v.multipleTouchEnabled = YES;
    v.contentScaleFactor = UIScreen.mainScreen.nativeScale * setting_resolution() / 100.0;   // Resolution setting
    v.layer.opaque = YES;
    v.backgroundColor = UIColor.blackColor;
    self.view = v;
    _touches = [NSMutableArray array];
}
- (BOOL)prefersStatusBarHidden { return YES; }
- (BOOL)prefersHomeIndicatorAutoHidden { return YES; }
- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures { return UIRectEdgeAll; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskLandscape; }

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGSize b = self.view.bounds.size;
    if (_game || b.width <= b.height) return;
    CGFloat sc = self.view.contentScaleFactor;
    int w = (int)lround(b.width * sc) & ~1, h = (int)lround(b.height * sc) & ~1;
    CAMetalLayer *layer = (CAMetalLayer *)self.view.layer;
    present_configure_layer(layer, w, h);
    _game = [[Game alloc] initWithLayer:layer width:w height:h];
    // Frames are paced by the game thread; this idle display link only tells iOS which refresh rate we want
    // (ProMotion stays at 60 Hz for apps that don't ask).
    int fps = setting_fps();
    _rateHint = [CADisplayLink displayLinkWithTarget:self selector:@selector(rateHint)];
    _rateHint.preferredFrameRateRange = fps == 120 ? CAFrameRateRangeMake(80, 120, 120) : CAFrameRateRangeMake(fps, fps, fps);
    [_rateHint addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    __weak GameVC *me = self;
    _game.onFps = ^(double fps) { [me showFps:fps]; };
}

- (void)rateHint {}
- (void)setActive:(BOOL)active { [_game setActive:active]; }

- (void)showFps:(double)fps {
    if (!setting_fps_counter()) { [_fpsLabel removeFromSuperview]; _fpsLabel = nil; return; }
    if (!_fpsLabel) {
        _fpsLabel = [UILabel new];
        _fpsLabel.font = [UIFont monospacedDigitSystemFontOfSize:14 weight:UIFontWeightBold];
        _fpsLabel.textColor = UIColor.greenColor;
        _fpsLabel.backgroundColor = [UIColor colorWithWhite:0 alpha:0.45];
        _fpsLabel.textAlignment = NSTextAlignmentCenter;
        _fpsLabel.layer.cornerRadius = 6;
        _fpsLabel.clipsToBounds = YES;
        UIEdgeInsets in = self.view.safeAreaInsets;
        _fpsLabel.frame = CGRectMake(MAX(in.left, 12) + 4, 8, 70, 24);
        [self.view addSubview:_fpsLabel];
    }
    _fpsLabel.text = [NSString stringWithFormat:@"%.0f fps", fps];
}

// GL2JNIView.onTouchEvent: action 1 = down, 0 = up, 2 = move; pointer ids stay stable per finger.
- (void)touch:(NSSet<UITouch *> *)touches action:(int)action {
    if (!_game) return;
    if (action == 1) input_touched();
    CGFloat s = self.view.contentScaleFactor;
    for (UITouch *t in touches) {
        NSUInteger idx = [_touches indexOfObject:t];
        if (idx == NSNotFound) {
            idx = [_touches indexOfObject:NSNull.null];
            if (idx == NSNotFound) { [_touches addObject:t]; idx = _touches.count - 1; }
            else _touches[idx] = t;
        }
        CGPoint p = [t locationInView:self.view];
        queue_touch(action, (int)(p.x * s), (int)(p.y * s), (int)idx);
        if (action == 0) _touches[idx] = NSNull.null;
    }
}
- (void)touchesBegan:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { [self touch:t action:1]; }
- (void)touchesMoved:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { [self touch:t action:2]; }
- (void)touchesEnded:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { [self touch:t action:0]; }
- (void)touchesCancelled:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { [self touch:t action:0]; }
@end

@interface SceneDelegate : UIResponder <UIWindowSceneDelegate>
@property(nonatomic) UIWindow *window;
@end
@implementation SceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)opts {
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    if ([opts.shortcutItem.type isEqual:@"settings"] || getenv("TDKR_SHOW_SETTINGS")) {
        // Long-press on the icon -> Settings: choose first, then the game starts with them.
        SettingsVC *s = [SettingsVC new];
        __weak SceneDelegate *me = self;
        s.onDone = ^{ me.window.rootViewController = [GameVC new]; };
        self.window.rootViewController = s;
    } else {
        self.window.rootViewController = [GameVC new];
    }
    [self.window makeKeyAndVisible];
}
- (void)windowScene:(UIWindowScene *)scene performActionForShortcutItem:(UIApplicationShortcutItem *)item completionHandler:(void (^)(BOOL))done {
    UIViewController *root = self.window.rootViewController;
    if ([item.type isEqual:@"settings"] && [root isKindOfClass:GameVC.class] && !root.presentedViewController) {
        SettingsVC *s = [SettingsVC new];
        s.gameRunning = YES;
        s.modalPresentationStyle = UIModalPresentationFullScreen;
        [(GameVC *)root setActive:NO];
        __weak UIViewController *r = root;
        s.onDone = ^{ [r dismissViewControllerAnimated:YES completion:^{ [(GameVC *)r setActive:YES]; }]; };
        [root presentViewController:s animated:YES completion:nil];
    }
    done(YES);
}
- (void)sceneWillResignActive:(UIScene *)scene {
    UIViewController *r = self.window.rootViewController;
    if ([r isKindOfClass:GameVC.class]) [(GameVC *)r setActive:NO];
}
- (void)sceneDidBecomeActive:(UIScene *)scene {
    UIViewController *r = self.window.rootViewController;
    if ([r isKindOfClass:GameVC.class] && !r.presentedViewController) [(GameVC *)r setActive:YES];
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)opts {
    [AVAudioSession.sharedInstance setCategory:AVAudioSessionCategoryPlayback error:nil];   // follow media volume, not the mute switch
    [AVAudioSession.sharedInstance setActive:YES error:nil];
    return YES;
}
- (UISceneConfiguration *)application:(UIApplication *)app configurationForConnectingSceneSession:(UISceneSession *)s options:(UISceneConnectionOptions *)o {
    UISceneConfiguration *c = [[UISceneConfiguration alloc] initWithName:@"Game" sessionRole:s.role];
    c.delegateClass = SceneDelegate.class;
    return c;
}
- (UIInterfaceOrientationMask)application:(UIApplication *)a supportedInterfaceOrientationsForWindow:(UIWindow *)w {
    return UIInterfaceOrientationMaskLandscape;
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class)); }
}
