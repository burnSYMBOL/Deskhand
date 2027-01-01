// Makes one app quieter than the rest (macOS 14.2 and later). macOS hands over what the app plays and keeps it off the speakers; it is played again here, at the volume the user chose.
// It only runs while that app makes sound.
#import <CoreAudio/CoreAudio.h>
#import <CoreAudio/AudioHardwareTapping.h>
#import <CoreAudio/CATapDescription.h>
#import <Foundation/Foundation.h>
#include <stdatomic.h>
#include "CPriv.h"

typedef struct { AudioObjectID tap, device; AudioDeviceIOProcID proc; _Atomic float gain; float now; } Tap;

static OSStatus play(AudioObjectID d, const AudioTimeStamp *t, const AudioBufferList *in, const AudioTimeStamp *ti, AudioBufferList *out, const AudioTimeStamp *to, void *x) {
    Tap *v = x; if (!out) return 0;
    for (UInt32 i = 0; i < out->mNumberBuffers; i++) if (out->mBuffers[i].mData) memset(out->mBuffers[i].mData, 0, out->mBuffers[i].mDataByteSize);
    if (!in || !in->mNumberBuffers) return 0;
    const AudioBuffer *a = &in->mBuffers[in->mNumberBuffers - 1]; // after any microphone the device has of its own
    if (!a->mData || !a->mNumberChannels) return 0;
    const float *from = a->mData, want = atomic_load_explicit(&v->gain, memory_order_relaxed), was = v->now; const UInt32 ch = a->mNumberChannels, n = a->mDataByteSize / sizeof(float) / ch; UInt32 c = 0;
    for (UInt32 i = 0; i < out->mNumberBuffers && c < 2; i++) { // the first two channels, wherever they are
        AudioBuffer *b = &out->mBuffers[i]; if (!b->mData || !b->mNumberChannels) continue; float *o = b->mData; const UInt32 k = b->mNumberChannels, m = MIN(n, b->mDataByteSize / (UInt32)sizeof(float) / k);
        for (UInt32 j = 0; j < k && c < 2; j++, c++) for (UInt32 f = 0; f < m; f++) o[f * k + j] = from[f * ch + MIN(c, ch - 1)] * (was + (want - was) * f / m); // a change glides, or it would click
    }
    v->now = want; return 0;
}

void *dh_tap_start(const uint32_t *processes, int count, const char *output, float gain) {
    if (@available(macOS 14.2, *)) {} else return NULL;
    @autoreleasepool {
        NSMutableArray *l = [NSMutableArray array]; for (int i = 0; i < count; i++) [l addObject:@(processes[i])];
        CATapDescription *d = [[CATapDescription alloc] initStereoMixdownOfProcesses:l]; d.name = @"Deskhand volume"; d.privateTap = YES; d.muteBehavior = CATapMuted;
        Tap *v = calloc(1, sizeof *v); atomic_store(&v->gain, gain); v->now = gain;
        if (AudioHardwareCreateProcessTap(d, &v->tap) != noErr || !v->tap) { free(v); return NULL; }
        NSString *to = @(output); NSDictionary *a = @{
            @kAudioAggregateDeviceNameKey: @"Deskhand volume", @kAudioAggregateDeviceUIDKey: NSUUID.UUID.UUIDString, @kAudioAggregateDeviceMainSubDeviceKey: to, @kAudioAggregateDeviceIsPrivateKey: @YES, @kAudioAggregateDeviceIsStackedKey: @NO,
            @kAudioAggregateDeviceTapAutoStartKey: @YES, @kAudioAggregateDeviceSubDeviceListKey: @[@{@kAudioSubDeviceUIDKey: to}],
            @kAudioAggregateDeviceTapListKey: @[@{@kAudioSubTapUIDKey: d.UUID.UUIDString, @kAudioSubTapDriftCompensationKey: @YES}]};
        if (AudioHardwareCreateAggregateDevice((__bridge CFDictionaryRef)a, &v->device) != noErr || AudioDeviceCreateIOProcID(v->device, play, v, &v->proc) != noErr) { dh_tap_stop(v); return NULL; }
        // A headset's own microphone stays off: only the tap is read.
        AudioObjectPropertyAddress s = {kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput, kAudioObjectPropertyElementMain}, u = {kAudioDevicePropertyIOProcStreamUsage, kAudioObjectPropertyScopeInput, kAudioObjectPropertyElementMain}; UInt32 z = 0;
        if (AudioObjectGetPropertyDataSize(v->device, &s, 0, NULL, &z) == noErr && z / sizeof(AudioObjectID) > 1) {
            UInt32 n = z / sizeof(AudioObjectID), size = offsetof(AudioHardwareIOProcStreamUsage, mStreamIsOn) + n * sizeof(UInt32); AudioHardwareIOProcStreamUsage *use = calloc(1, size);
            use->mIOProc = (void *)v->proc; use->mNumberStreams = n; use->mStreamIsOn[n - 1] = 1; AudioObjectSetPropertyData(v->device, &u, 0, NULL, size, use); free(use);
        }
        if (AudioDeviceStart(v->device, v->proc) != noErr) { dh_tap_stop(v); return NULL; }
        return v;
    }
}
void dh_tap_gain(void *x, float gain) { if (x) atomic_store(&((Tap *)x)->gain, gain); }
void dh_tap_stop(void *x) {
    Tap *v = x; if (!v) return;
    if (v->proc) { AudioDeviceStop(v->device, v->proc); AudioDeviceDestroyIOProcID(v->device, v->proc); }
    if (v->device) AudioHardwareDestroyAggregateDevice(v->device);
    if (@available(macOS 14.2, *)) if (v->tap) AudioHardwareDestroyProcessTap(v->tap);
    free(v);
}
