// Game controllers, as the revival's Gamepad.java feeds them to the engine: buttons become Android key codes
// (OnKeyDown/OnKeyUp), the left stick and d-pad the arrow keys, the right stick the camera
// (nativeSetPowerARightJoystick). The engine switches to its controller layout on the first controller
// input and back to touch controls on a touch (nativeSetPowerAConnected).
#import <GameController/GameController.h>
#include "java.h"
#import "settings.h"

typedef void (*KeyFn)(void *, void *, int);
typedef void (*BoolFn)(void *, void *, uint8_t);
typedef void (*StickFn)(void *, void *, float, float);

static KeyFn g_down, g_up;
static BoolFn g_connected;
static StickFn g_stick;
static bool g_held[128];
static int g_active;           // engine in controller mode
static volatile int g_touched; // a touch since the last frame (main thread -> game thread)

void input_touched(void) { g_touched = 1; }

void input_setup(void) {
    g_down = java_native("Java_com_gameloft_glf_GL2JNILib_OnKeyDown");
    g_up = java_native("Java_com_gameloft_glf_GL2JNILib_OnKeyUp");
    g_connected = java_native("Java_com_gameloft_glf_GL2JNILib_nativeSetPowerAConnected");
    g_stick = java_native("Java_com_gameloft_glf_GL2JNILib_nativeSetPowerARightJoystick");
    [GCController startWirelessControllerDiscoveryWithCompletionHandler:nil];
}

static void *cls(void) { return jni_class("com/gameloft/glf/GL2JNILib"); }

static void set_active(int on) {
    if (on == g_active) return;
    g_active = on;
    g_connected(jni_env(), cls(), (uint8_t)on);
    if (!on) {
        g_stick(jni_env(), cls(), 0, 0);
        for (int k = 0; k < 128; k++) if (g_held[k]) { g_held[k] = false; g_up(jni_env(), cls(), k); }
    }
    elf_log("input: %s controls", on ? "controller" : "touch");
}

static void key(int code, bool down) {
    if (g_held[code] == down) return;
    g_held[code] = down;
    (down ? g_down : g_up)(jni_env(), cls(), code);
}

// Stick to arrow keys with Gamepad.java's hysteresis (press past 0.5, release under 0.35).
static bool axis(int code, float v, bool dpad) {
    bool now = g_held[code] ? v > 0.35f : v > 0.5f;
    return now || dpad;
}

void input_frame(void) {
    if (g_touched) { g_touched = 0; set_active(0); }
    if (!setting_controller()) return;
    GCExtendedGamepad *p = GCController.current.extendedGamepad;
    if (!p) { if (g_active) set_active(0); return; }
    struct { int code; bool down; } b[] = {
        {96, p.buttonA.pressed}, {97, p.buttonB.pressed}, {98, p.buttonX.pressed}, {99, p.buttonY.pressed},
        {102, p.leftShoulder.pressed || p.leftTrigger.value > 0.5f}, {103, p.rightShoulder.pressed || p.rightTrigger.value > 0.5f},
        {106, p.leftThumbstickButton.pressed}, {107, p.rightThumbstickButton.pressed},
        {108, p.buttonMenu.pressed}, {109, p.buttonOptions.pressed},
        {19, axis(19, p.leftThumbstick.yAxis.value, p.dpad.up.pressed)},
        {20, axis(20, -p.leftThumbstick.yAxis.value, p.dpad.down.pressed)},
        {21, axis(21, -p.leftThumbstick.xAxis.value, p.dpad.left.pressed)},
        {22, axis(22, p.leftThumbstick.xAxis.value, p.dpad.right.pressed)},
    };
    float rx = p.rightThumbstick.xAxis.value, ry = -p.rightThumbstick.yAxis.value;
    if (fabsf(rx) <= 0.15f) rx = 0;
    if (fabsf(ry) <= 0.15f) ry = 0;
    bool any = rx || ry;
    for (size_t i = 0; i < sizeof b / sizeof b[0]; i++) any |= b[i].down;
    if (any) set_active(1);
    if (!g_active) return;
    for (size_t i = 0; i < sizeof b / sizeof b[0]; i++) key(b[i].code, b[i].down);
    g_stick(jni_env(), cls(), rx, ry);
}
