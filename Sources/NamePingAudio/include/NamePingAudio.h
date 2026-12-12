#pragma once
#include <CoreAudio/CoreAudio.h>
#include <stdbool.h>

#if __has_attribute(nonblocking)
#define NP_REALTIME __attribute__((nonblocking))
#else
#define NP_REALTIME
#endif

typedef struct NPRing NPRing;

NPRing *NPRingCreate(void);
void NPRingDestroy(NPRing *ring);

// The device is the sole producer. No Swift runtime or dispatch queue on the IO path.
OSStatus NPCapture(AudioObjectID device, const AudioTimeStamp *now, const AudioBufferList *input,
                   const AudioTimeStamp *time, AudioBufferList *output, const AudioTimeStamp *outputTime,
                   void *context) NP_REALTIME;

// Single consumer. The returned buffer remains valid until NPRingRelease.
bool NPRingPeek(NPRing *ring, AudioBufferList *list, double *position);
void NPRingRelease(NPRing *ring);
uint64_t NPRingWritten(const NPRing *ring);
uint64_t NPRingOverruns(const NPRing *ring);
bool NPRingInvalid(const NPRing *ring);
OSStatus NPRingRegister(AudioObjectID device, NPRing *ring, AudioDeviceIOProcID *proc);
