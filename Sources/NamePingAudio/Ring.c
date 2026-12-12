#include "NamePingAudio.h"
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

_Static_assert(ATOMIC_LLONG_LOCK_FREE == 2 && ATOMIC_BOOL_LOCK_FREE == 2, "IO requires lock-free atomics");

enum { slots = 128, maxFrames = 8192 };

typedef struct {
    double position;
    UInt32 bytes;
    float samples[maxFrames];
} Packet;

struct NPRing {
    atomic_ullong written, read, overruns;
    atomic_bool invalid;
    double nextPosition;
    Packet packets[slots];
};

NPRing *NPRingCreate(void) {
    NPRing *ring = calloc(1, sizeof(NPRing));
    if (!ring) return NULL;
    // Fault in storage now, before starting IO.
    for (size_t i = 0; i < sizeof(NPRing); i += 4096) ((volatile char *)ring)[i] = 0;
    atomic_init(&ring->written, 0);
    atomic_init(&ring->read, 0);
    atomic_init(&ring->overruns, 0);
    atomic_init(&ring->invalid, false);
    return ring;
}

void NPRingDestroy(NPRing *ring) { free(ring); }

OSStatus NPCapture(AudioObjectID device, const AudioTimeStamp *now, const AudioBufferList *input,
                   const AudioTimeStamp *time, AudioBufferList *output, const AudioTimeStamp *outputTime,
                   void *context) NP_REALTIME {
    NPRing *ring = context;
    if (input->mNumberBuffers != 1 || input->mBuffers[0].mNumberChannels != 1) {
        atomic_store_explicit(&ring->invalid, true, memory_order_relaxed);
        return noErr;
    }
    const AudioBuffer *buffer = &input->mBuffers[0];
    UInt32 bytes = buffer->mDataByteSize;
    if (!bytes) return noErr;
    if (!buffer->mData || bytes % sizeof(float) || bytes > maxFrames * sizeof(float)) {
        atomic_store_explicit(&ring->invalid, true, memory_order_relaxed);
        return noErr;
    }
    double position = (time->mFlags & kAudioTimeStampSampleTimeValid) ? time->mSampleTime : ring->nextPosition;
    ring->nextPosition = position + bytes / sizeof(float);
    uint64_t write = atomic_load_explicit(&ring->written, memory_order_relaxed);
    if (write - atomic_load_explicit(&ring->read, memory_order_acquire) >= slots) {
        atomic_fetch_add_explicit(&ring->overruns, 1, memory_order_relaxed);
        return noErr;
    }
    Packet *packet = &ring->packets[write % slots];
    packet->position = position;
    packet->bytes = bytes;
    memcpy(packet->samples, buffer->mData, bytes);
    atomic_store_explicit(&ring->written, write + 1, memory_order_release);
    return noErr;
}

bool NPRingPeek(NPRing *ring, AudioBufferList *list, double *position) {
    uint64_t read = atomic_load_explicit(&ring->read, memory_order_relaxed);
    if (read == atomic_load_explicit(&ring->written, memory_order_acquire)) return false;
    Packet *packet = &ring->packets[read % slots];
    *position = packet->position;
    list->mNumberBuffers = 1;
    list->mBuffers[0] = (AudioBuffer){1, packet->bytes, packet->samples};
    return true;
}

void NPRingRelease(NPRing *ring) {
    uint64_t read = atomic_load_explicit(&ring->read, memory_order_relaxed);
    atomic_store_explicit(&ring->read, read + 1, memory_order_release);
}

uint64_t NPRingWritten(const NPRing *ring) { return atomic_load_explicit(&ring->written, memory_order_relaxed); }
uint64_t NPRingOverruns(const NPRing *ring) { return atomic_load_explicit(&ring->overruns, memory_order_relaxed); }
bool NPRingInvalid(const NPRing *ring) { return atomic_load_explicit(&ring->invalid, memory_order_relaxed); }

OSStatus NPRingRegister(AudioObjectID device, NPRing *ring, AudioDeviceIOProcID *proc) {
    return AudioDeviceCreateIOProcID(device, NPCapture, ring, proc);
}
