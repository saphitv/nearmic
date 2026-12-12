#ifndef NEARMIC_CAPTURE_H
#define NEARMIC_CAPTURE_H
#include <AudioToolbox/AudioToolbox.h>

typedef struct Capture Capture;
Capture * _Nonnull CaptureCreate(double rate);
void CaptureDestroy(Capture * _Nonnull capture);
void CaptureWrite(Capture * _Nonnull capture, const AudioBufferList * _Nonnull input, UInt32 frames);
bool CaptureRead(Capture * _Nonnull capture, int16_t * _Nonnull packet);
void CaptureDiscard(Capture * _Nonnull capture);
#endif
