// Shared between the app files: the Java layer (java.m), audio (audio.m), input (input.m) and the host (host.m).
#pragma once
#include "jni.h"
#include "elfload.h"

#ifdef __OBJC__
@class EAGLContext;
void java_set_contexts(EAGLContext *main, int extra);
#endif
void java_setup(const char *dataDir, const char *filesDir, const char *cacheDir);
void java_set_window(int w, int h);
int java_view_requested(void);
int java_context_count(void);
JObject *java_context(void);
extern int java_view_settings[5];
void *java_native(const char *sym);      // Java_... export of libKRAS.so
ElfImage *java_host(void);               // host.m

void signature_setup(const char *dataDir);
void audio_setup(void);
void audio_pause(int paused);

void input_setup(void);
void input_frame(void);                  // on the game thread, before step()
