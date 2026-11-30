# The Dark Knight Rises for iOS

A native iPhone port of **The Dark Knight Rises** (Gameloft, 2012), built on top of
[The Dark Knight Rises Revived](https://github.com/RedMemories/TheDarkKnightRisesRevived) by **RedMemories**,
the Android revival that recompiled the original 32-bit game engine to native 64-bit code.

The game was pulled from the stores years ago, and its original 32-bit iOS version no longer runs on any
iPhone (iOS dropped 32-bit apps in iOS 11). This project takes the Android revival and runs it on iOS,
**natively and without a JIT**: no emulator, no debugger tricks, just a normal signed app, at up to 120 fps.

It is the second port of this kind, after
[Spider-Man: Total Mayhem for iOS](https://github.com/Thijs2004/SpiderMan-TotalMayhem-iOS), and shares its
runtime layer.

> This repository contains only the port's own code. It contains **no game files**: no APK, no libraries, no
> game data, no Gameloft, DC or Warner Bros. artwork. You need your own copy of the revival's APK; the setup
> script unpacks it next to this folder. Batman and all related characters are trademarks of DC Comics; the
> game is by Gameloft; the revival is by RedMemories. This is a non-commercial personal project, not affiliated
> with any of them.

## Who made what

| | |
|---|---|
| **Gameloft** | The original game (2012): engine, Gotham, missions, story |
| **DC Comics / Warner Bros.** | Batman and The Dark Knight Rises |
| **RedMemories** | The Android revival: the ahead-of-time recompiler (39,153 of the engine's 39,158 functions to 64-bit), the arm64 runtime that runs the 32-bit engine, and a from-scratch rewrite of the game's Android/Java side (the only surviving copy had been damaged by a third-party store) |
| **Thijs2004** | This iOS port: running the revival's arm64 libraries on iOS without a JIT, Android libc and Java replaced underneath them, OpenGL ES through Metal, sound, controllers, 120 Hz |

## Status

Played on an iPhone 16 Pro Max: title screen, menus, New Game, gameplay in Gotham, all rendering correctly, at
a stable **120 fps**.

| | |
|---|---|
| Boot, title screen, main menu, New Game, gameplay | ✅ |
| Rendering (ETC1 textures, scene depth, post effects) | ✅ |
| 120 fps on ProMotion iPhones (60 / 30 selectable) | ✅ |
| Touch controls | ✅ the game's own |
| Sound and music | ✅ |
| Saves | ✅ in the app's Documents folder |
| Game controllers (Xbox, PlayStation, MFi) | implemented with the revival's mapping; to be confirmed on device |
| Pause when the app goes to the background | ✅ |

## Using the app

### First launch
The app opens straight into the game. The first launch takes a moment longer while the game data (about
1.8 GB, bundled in the app) is prepared; it is cloned into the app's Documents folder without using extra
space. The game always runs in landscape, full screen.

### Settings
**Long-press the app icon on the home screen → *Settings*.** If the game isn't running, the settings screen
opens first and *Play* starts the game with them; if it is running, the game pauses and *Done* takes you back.

| Setting | Options | Notes |
|---|---|---|
| **Frame rate** | 30 · 60 · 120 | 120 (the default) uses ProMotion on iPhone Pro models. Low Power Mode limits every app to 60. |
| **Resolution** | 100 % · 75 % · 50 % | Rendering resolution; lower is faster and slightly softer. |
| **FPS counter** | on / off | A small green counter in the top-left corner. |
| **Controller** | on / off | |

Frame rate and resolution apply when the game starts; changing them while playing offers to close the game.
Your progress is kept. Sound volume is in the game's own Options menu.

### Game controller
Any Xbox, PlayStation or MFi controller (Bluetooth or USB-C). The mapping follows the revival's `Gamepad`
class: the buttons send the Android key codes the game knows (A, B, X, Y, L1/R1, L2/R2, sticks, Menu,
Options), the left stick and d-pad move, the right stick turns the camera. The game switches to its controller
layout on the first controller input and back to touch controls when you touch the screen.

### Saves and files
Game data and saves live in the app's **Documents** folder, visible in the Files app: `GameData/` (the game)
and `saves/` (progress: `b.dat`, `c.dat`, `d.dat`, ...). Deleting the app deletes your saves; copy `saves/`
to keep them.

### Troubleshooting
- **Stuck at 60 fps with 120 selected:** turn off Low Power Mode; check the FPS counter.
- **No sound:** raise the media volume (the game plays even with the silent switch on); check the in-game
  Options.
- **Something wrong:** the log is `Documents/tdkr.log` (also in the Files app).

## How it works

The revival consists of three native libraries:

| Library | What it is |
|---|---|
| `libKRASarm32.so` | The original 2012 Gameloft engine (32-bit ARM, Gameloft's glf / glitch engine, OpenGL ES 2) |
| `libKRASaot.so` | That engine recompiled ahead of time to arm64 |
| `libKRAS.so` | RedMemories' arm64 runtime: loads the 32-bit engine into a 4 GB guest space, provides its libc / OpenGL ES / JNI imports, decodes textures the GPU lacks, and has dynarmic for anything not recompiled |

On Android these are loaded by the system linker and driven by Java code. On iOS none of that exists, and iOS
forbids generating code at run time (no JIT). The port runs the two arm64 libraries as they are and replaces
Android and Java underneath them.

```
 iOS app (app/)                   UIKit, Metal, AVAudio, GameController
   │  calls the engine's JNI natives (GL2JNILib.init, initGL, resize, step, touchEvent, OnKeyDown, ...)
   ▼
 libKRAS.so (arm64, baked into the app)    ◄── bionic layer (runtime/bionic.c), fake JVM (runtime/jni.c)
   │
   └──► libKRASaot.so (arm64, baked in)       the recompiled engine: 100 % of the calls at run time
```

### Android libraries as signed iOS code
`tools/elf2macho.py` turns each ELF library into a Mach-O dylib with the same memory layout at build time
(iOS only runs signed code from the app bundle); `runtime/elfload.c` applies the relocations, resolves imports,
sets up thread-local storage and runs the initialisers. Thread-pointer reads (`mrs tpidr_el0`) are patched to
Darwin's per-thread base, and a few runtime functions are hooked (see below).

### Android libc and Java on Darwin
`runtime/bionic.c` provides the ~450 libc imports, converting where the Android and Darwin ABIs differ
(pthread objects, semaphores, `stat`/`dirent`, flags, variadic calls, `struct timeval`, stdio streams, paths).
`runtime/jni.c` is a JavaVM / JNIEnv; `app/java.m` implements the Java side the engine calls back into
(`GL2JNILib`, `GL2JNIActivity`, `SUtils`, `Device`, `InAppBilling`), following the revival's rewritten Java
code. `app/audio.m` is `android.media.AudioTrack` (the engine mixes its own sound and streams PCM into it),
`app/input.m` the controller, `app/signature.m` the main-menu signature.

### Graphics
The engine renders with OpenGL ES 2 in an ES 3 context. Frames go through Metal (`app/present.m`): the engine's
framebuffer 0 is an FBO whose colour image rotates over three IOSurface buffers shared between OpenGL and
Metal, pipelined so the CPU never waits for the GPU. `runtime/gl.m` makes the GL driver look like the Android
phones the revival targets: the same extension set (ETC1 textures uploaded as ETC2, BGRA, NPOT, depth
textures), sized depth formats for the scene's depth texture, framebuffer 0 mapped to the presenter.

### Problems solved along the way
The engine ran into problems on iOS that never show up on Android:

- **Texture set.** Without ETC1 in the extension list the engine picks its DXT textures, whose loader reads a
  texture's whole mip chain into a buffer sized for the top level (2,744 bytes into 2,048), corrupting the
  heap; screen effects then failed to load. Advertising ETC1 (decoded by iOS as ETC2) gives the same texture
  set as on Android. As a safety net, guest heap blocks get some slack (`runtime/guestheap.c` hooks the
  runtime's `mspace_malloc` / `mspace_realloc`).
- **Depth.** iOS wants sized depth formats; with Android's unsized ones the scene's depth texture was never
  created and Gotham rendered without its buildings.
- **Thread identity.** The runtime keeps each guest thread's id in thread-local storage; attaching a thread to
  the JVM re-initialised that storage, a thread "forgot" who it was and the engine's thread manager locked
  itself out (New Game froze).
- **Clock.** `gettimeofday` has a different `struct timeval` on Darwin; passed straight through, the engine's
  clock went wrong and its threads spun.
- **Generated code.** dynarmic's spin lock runs code it generates at start-up, which iOS can't execute;
  `runtime/spinlock.c` replaces it with a native lock.
- **Frame rate.** The engine sleeps whole milliseconds towards a 60 fps target (about 54 fps in practice).
  Before each frame the port sets the engine's own target to the chosen rate with a shorter frame time, and
  lets the display (Metal's drawable queue at 120 Hz) set the exact pace.

## Building

Requirements: macOS with Xcode (iOS 17+ SDK), Python 3 with Pillow, and the revival's APK (v1.2).

```sh
./setup.sh /path/to/DarkKnightRises.apk   # once: unpacks the libraries and the game data next to this folder
./build.sh sim                            # iOS Simulator build, installed into the "iPhone 18 Pro" simulator
INSTALL=1 ./build.sh ios                  # device build: ../dist/TDKR.ipa, installed on the iPhone
```

For device builds, put your signing setup in `local.env` next to `build.sh` (not committed): `SIGN_ID`,
`PROFILE`, `TEAM_ID`, `BUNDLE_ID`, and `DEVICE` for `INSTALL=1` (see the top of `build.sh`). No special
entitlements are needed.

Simulator, with the game data read straight from the Mac:

```sh
SIMCTL_CHILD_TDKR_DATA=$PWD/../data/TDKR xcrun simctl launch --console "iPhone 18 Pro" <your bundle ID>
```

Test switches (environment variables): `TDKR_TAPS="frame:x,y;..."` scripted taps, `TDKR_SHOW_SETTINGS=1`,
`TDKR_PROPS` for the runtime's `debug.tdkr.*` properties (`jnitrace`, `gltrace`, ...), `TDKR_WATCH=<address>`
logs file reads that land on a guest address.

## Layout

```
tools/elf2macho.py   ELF -> Mach-O baking, instruction patches, symbol export, hooks
runtime/elfload.c    ELF loader: relocations, imports, TLS, initialisers
runtime/bionic.c     Android libc on Darwin
runtime/asm.S        TLSDESC resolver, variadic trampolines, allocator trampolines
runtime/jni.c        JavaVM / JNIEnv
runtime/gl.m         GLES / EGL imports, Android-like driver profile
runtime/guestheap.c  slack after guest heap blocks
runtime/spinlock.c   dynarmic's spin lock without generated code
runtime/arm32.c      ARM interpreter in place of the JIT (not reached by this game)
app/host.m           app, game thread, boot sequence, frame rate, touch
app/present.m        OpenGL ES -> Metal presentation
app/java.m           the Java side the engine calls
app/audio.m          android.media.AudioTrack
app/input.m          game controllers
app/signature.m      main-menu signature
app/settings.m       settings screen
setup.sh, build.sh   preparation and build
```

## Known limitations

- Online features of the 2012 game (Gameloft LIVE, in-app purchases, news) talk to services that no longer
  exist; they are switched off, as in the revival.
- The Simulator uses a software OpenGL renderer: fine for testing, slow in 3D scenes.

## Credits

- **Gameloft**: the original game. **DC Comics / Warner Bros.**: Batman, The Dark Knight Rises.
- **RedMemories**: the Android revival, the ahead-of-time recompiler and the runtime this port runs on.
- **dynarmic** (in the revival's runtime).
- iOS port by **Thijs2004**.
