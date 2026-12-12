#include "Capture.h"
#include <stdatomic.h>
#include <stdlib.h>
#include <math.h>

enum { framesPerPacket = 480, capacity = 8192 };
struct Capture {
    _Atomic uint64_t read, write;
    float ring[capacity];
    double step, phase;
};

Capture *CaptureCreate(double rate) {
    Capture *c = calloc(1, sizeof(Capture));
    if (!c) abort();
    c->step = rate / 48000.;
    return c;
}
void CaptureDestroy(Capture *c) { free(c); }

// Single producer on the audio render thread. No allocation or dispatch.
void CaptureWrite(Capture *c, const AudioBufferList *input, UInt32 frames) {
    const AudioBuffer *b = &input->mBuffers[0];
    if (!b->mData || !b->mNumberChannels || frames > b->mDataByteSize / sizeof(float) / b->mNumberChannels) return;
    uint64_t end = c->write;
    if (end - c->read + frames > capacity) return;
    const float *samples = b->mData;
    for (UInt32 i = 0; i < frames; i++) c->ring[(end+i) % capacity] = samples[i*b->mNumberChannels];
    c->write = end + frames;
}

void CaptureDiscard(Capture *c) {
    c->read = atomic_load(&c->write);
    c->phase = 0;
}

// At 48 kHz this is an exact copy. Carry fractional phase across packets
// when the audio route insists on a different hardware sample rate.
bool CaptureRead(Capture *c, int16_t *packet) {
    uint64_t start = c->read, end = c->write;
    double span = (double)framesPerPacket * c->step;
    if (end - start > 5 * span) { start = end - (uint64_t)(2 * span); c->phase = 0; }
    if (end - start < ceil(c->phase + span) + (c->step < 1)) return false;
    double pos = c->phase;
    for (int i = 0; i < framesPerPacket; i++, pos += c->step) {
        uint64_t index = start + (uint64_t)pos;
        float x = c->ring[index % capacity], f = pos - floor(pos);
        if (f) x += f * (c->ring[(index+1) % capacity] - x);
        packet[i] = (int16_t)lrintf(fminf(1, fmaxf(-1, x)) * 32767);
    }
    c->phase = pos - floor(pos);
    c->read = start + (uint64_t)pos;
    return true;
}
