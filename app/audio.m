// android.media.AudioTrack for the engine's Vox sound system: it mixes everything itself and streams PCM
// into a track with write(), from its own thread. Each track is a ring buffer played by an
// AVAudioSourceNode; write() blocks while the ring is full, like a streaming AudioTrack does.
#import <AVFoundation/AVFoundation.h>
#include <pthread.h>
#include "java.h"

#define AT "android/media/AudioTrack"
enum { STOPPED = 1, PAUSED = 2, PLAYING = 3 };

typedef struct {
    int rate, channels, bits;
    int16_t *ring;          // interleaved samples
    size_t cap, rd, wr;     // in samples; rd/wr grow forever, index with % cap
    int state;
    int released;
    pthread_mutex_t lock;
    pthread_cond_t space;
    void *node;             // AVAudioSourceNode (retained)
} Track;

static AVAudioEngine *g_engine;
static int g_paused;

static void engine_start(void) {
    if (g_paused || g_engine.running) return;
    NSError *err;
    if (![g_engine startAndReturnError:&err]) elf_log("audio: engine start failed: %s", err.localizedDescription.UTF8String);
}

static JValue ret_i(int v) { JValue r = {0}; r.i = v; return r; }
static Track *track(JObject *self) { return self ? self->native : NULL; }

// AudioTrack(int streamType, int sampleRate, int channelConfig, int audioFormat, int bufferSizeInBytes, int mode)
static JValue at_init(JObject *self, const JValue *a) {
    Track *t = calloc(1, sizeof *t);
    t->rate = a[1].i;
    t->channels = (a[2].i == 12 || a[2].i == 3) ? 2 : 1;
    t->bits = a[3].i == 3 ? 8 : 16;
    t->cap = (size_t)t->rate * t->channels / 4;   // 250 ms
    t->ring = calloc(t->cap, sizeof(int16_t));
    t->state = STOPPED;
    pthread_mutex_init(&t->lock, NULL);
    pthread_cond_init(&t->space, NULL);
    self->native = t;
    elf_log("audio: track %d Hz, %d ch, %d bit, buffer %d bytes (ring %zu samples)", t->rate, t->channels, t->bits, a[4].i, t->cap);

    AVAudioFormat *fmt = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:t->rate channels:t->channels];
    AVAudioSourceNode *node = [[AVAudioSourceNode alloc] initWithFormat:fmt renderBlock:^OSStatus(BOOL *silence, const AudioTimeStamp *ts, AVAudioFrameCount frames, AudioBufferList *out) {
        (void)ts;
        int ch = t->channels;
        float *dst[2] = {out->mBuffers[0].mData, out->mNumberBuffers > 1 ? out->mBuffers[1].mData : NULL};
        pthread_mutex_lock(&t->lock);
        size_t avail = t->state == PLAYING ? (t->wr - t->rd) / ch : 0;
        size_t n = avail < frames ? avail : frames;
        for (size_t i = 0; i < n; i++)
            for (int c = 0; c < ch; c++) dst[c][i] = t->ring[(t->rd + i * ch + c) % t->cap] / 32768.0f;
        t->rd += n * ch;
        pthread_mutex_unlock(&t->lock);
        for (size_t i = n; i < frames; i++)
            for (int c = 0; c < ch; c++) dst[c][i] = 0;
        if (!n) *silence = YES;
        return noErr;
    }];
    t->node = (__bridge_retained void *)node;
    [g_engine attachNode:node];
    [g_engine connect:node to:g_engine.mainMixerNode format:fmt];
    engine_start();
    return ret_i(0);
}

// Never blocks: the engine's mixer thread runs a fixed-timestep loop and holds its sound lock while it
// writes. A blocking write keeps it exactly at real-time speed, so after any hiccup it never gets ahead
// again to sleep, holds the lock almost all the time and starves the other threads (New Game hung on it).
// What doesn't fit is dropped; the ring holds 250 ms, plenty for the mixer's 32 ms ticks.
static JValue at_write(JObject *self, const JValue *a) {
    Track *t = track(self);
    JObject *arr = a[0].l;
    if (!t || !arr || a[1].i < 0 || a[2].i < 0 || (int64_t)a[1].i + a[2].i > (int64_t)arr->length * arr->elemSize) return ret_i(-2);
    const uint8_t *src = (const uint8_t *)arr->data + a[1].i;
    size_t bps = t->bits / 8, total = (size_t)a[2].i / bps;
    pthread_mutex_lock(&t->lock);
    size_t space = t->cap - (t->wr - t->rd), n = total < space ? total : space;
    for (size_t i = 0; i < n; i++) {
        int16_t s = bps == 2 ? ((const int16_t *)src)[i] : (int16_t)((src[i] - 128) << 8);
        t->ring[(t->wr + i) % t->cap] = s;
    }
    t->wr += n;
    pthread_mutex_unlock(&t->lock);
    return ret_i(a[2].i);
}

static JValue at_state(JObject *self, int st) {
    Track *t = track(self);
    if (!t) return ret_i(0);
    pthread_mutex_lock(&t->lock);
    t->state = st;
    if (st == STOPPED) t->rd = t->wr;   // stop drops what is queued
    pthread_cond_broadcast(&t->space);
    pthread_mutex_unlock(&t->lock);
    if (st == PLAYING) engine_start();
    return ret_i(0);
}
static JValue at_play(JObject *self, const JValue *a) { (void)a; return at_state(self, PLAYING); }
static JValue at_pause(JObject *self, const JValue *a) { (void)a; return at_state(self, PAUSED); }
static JValue at_stop(JObject *self, const JValue *a) { (void)a; return at_state(self, STOPPED); }
static JValue at_release(JObject *self, const JValue *a) {
    (void)a;
    Track *t = track(self);
    if (!t) return ret_i(0);
    pthread_mutex_lock(&t->lock);
    t->released = 1;
    t->state = STOPPED;
    pthread_cond_broadcast(&t->space);
    pthread_mutex_unlock(&t->lock);
    // The node (and the track it reads) stays alive: detaching from the render thread's feet is not worth it.
    return ret_i(0);
}
static JValue at_playState(JObject *self, const JValue *a) { (void)a; Track *t = track(self); return ret_i(t ? t->state : STOPPED); }
static JValue at_minBuffer(JObject *self, const JValue *a) {
    (void)self;
    int ch = (a[1].i == 12 || a[1].i == 3) ? 2 : 1, bps = a[2].i == 3 ? 1 : 2;
    return ret_i(a[0].i / 50 * ch * bps);   // 20 ms
}
static JValue at_nativeRate(JObject *self, const JValue *a) {
    (void)self; (void)a;
    return ret_i((int)(AVAudioSession.sharedInstance.sampleRate ?: 48000));
}

void audio_setup(void) {
    g_engine = [AVAudioEngine new];
    [g_engine mainMixerNode];
    jni_define(AT, "<init>", "(IIIIII)V", false, at_init);
    jni_define(AT, "write", "([BII)I", false, at_write);
    jni_define(AT, "play", "()V", false, at_play);
    jni_define(AT, "pause", "()V", false, at_pause);
    jni_define(AT, "stop", "()V", false, at_stop);
    jni_define(AT, "release", "()V", false, at_release);
    jni_define(AT, "getPlayState", "()I", false, at_playState);
    jni_define(AT, "getMinBufferSize", "(III)I", true, at_minBuffer);
    jni_define(AT, "getNativeOutputSampleRate", "(I)I", true, at_nativeRate);
}

void audio_pause(int paused) {
    g_paused = paused;
    if (paused) [g_engine pause];
    else engine_start();
}
