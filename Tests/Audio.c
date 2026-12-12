#include "../Phone/Capture.h"
#include <CoreAudio/AudioServerPlugIn.h>
#include <assert.h>
#include <dlfcn.h>
#include <stdio.h>
#include <math.h>
#include <string.h>

static void testCapture(double rate) {
    Capture *c = CaptureCreate(rate);
    int16_t packet[480];
    float samples[256];
    AudioBufferList list = {1, {{1, sizeof(samples), samples}}};
    int produced = 0;
    for (int i = 0; i < rate * 3; i += 256) {
        for (int j = 0; j < 256; j++) samples[j] = 0.5 * sin(2*M_PI*440*(i+j)/rate);
        CaptureWrite(c, &list, 256);
        while (CaptureRead(c, packet)) {
            for (int j = 0; j < 480; j++, produced++) {
                double expected = 0.5 * sin(2*M_PI*440*produced/48000.);
                assert(fabs(expected - packet[j]/32768.) < .001);
            }
        }
    }
    assert(produced >= 299*480 && produced <= 301*480);
    CaptureDiscard(c);
    assert(!CaptureRead(c, packet));
    CaptureDestroy(c);
}

int main(int argc, char **argv) {
    testCapture(48000);
    testCapture(44100);
    puts("PASS  440 Hz capture, packetization, resampling and discard");
    assert(argc == 2);
    void *lib = dlopen(argv[1], RTLD_NOW);
    if (!lib) { puts(dlerror()); return 1; }
    void *(*factory)(CFAllocatorRef, CFUUIDRef) = dlsym(lib, "NearMicFactory");
    assert(factory);
    AudioServerPlugInDriverRef d = factory(NULL, kAudioServerPlugInTypeUUID);
    assert(d);
    AudioServerPlugInHostInterface host = {0};
    assert(!(*d)->Initialize(d, &host));
    AudioObjectPropertyAddress address = {kAudioPlugInPropertyDeviceList, kAudioObjectPropertyScopeGlobal, 0};
    UInt32 size, device, stream;
    assert(!(*d)->GetPropertyData(d, kAudioObjectPlugInObject, 0, &address, 0, NULL, 4, &size, &device));
    address.mSelector = kAudioDevicePropertyStreams;
    address.mScope = kAudioObjectPropertyScopeInput;
    assert(!(*d)->GetPropertyData(d, device, 0, &address, 0, NULL, 4, &size, &stream));
    address.mScope = kAudioObjectPropertyScopeOutput;
    assert(!(*d)->GetPropertyDataSize(d, device, 0, &address, 0, NULL, &size));
    assert(size == 0);
    address.mScope = kAudioObjectPropertyScopeGlobal;
    address.mSelector = kAudioStreamPropertyPhysicalFormat;
    AudioStreamBasicDescription f;
    assert(!(*d)->GetPropertyData(d, stream, 0, &address, 0, NULL, sizeof(f), &size, &f));
    assert(f.mSampleRate == 48000 && f.mChannelsPerFrame == 1 && f.mBitsPerChannel == 32);
    address.mSelector = 'nm16';
    assert((*d)->HasProperty(d, device, 0, &address));
    assert(!(*d)->StartIO(d, device, 1));
    double time;
    UInt64 ticks, seed;
    assert(!(*d)->GetZeroTimeStamp(d, device, 1, &time, &ticks, &seed));
    assert(ticks && seed && time >= 0);
    float out[480];
    int16_t samples[480];
    for (int i = 0; i < 480; i++) samples[i] = (int16_t)(i*111);
    CFDataRef data = CFDataCreate(NULL, (UInt8 *)samples, sizeof(samples));
    CFDataRef empty = CFDataCreate(NULL, NULL, 0);
    CFDataRef malformed = CFDataCreate(NULL, (UInt8 *)samples, 4);
    AudioServerPlugInIOCycleInfo cycle = {0};
    #define PUSH(block) (*d)->SetPropertyData(d, device, 0, &address, 0, NULL, sizeof(block), &block)
    #define READ() assert(!(*d)->DoIOOperation(d, device, stream, 1, kAudioServerPlugInIOOperationReadInput, 480, &cycle, out, NULL))
    assert(PUSH(malformed));
    assert(!PUSH(data));
    READ();
    for (int i = 0; i < 480; i++) assert(!out[i]);
    for (int n = 0; n < 1000; n++) {
        assert(!PUSH(data));
        READ();
        for (int i = 0; i < 480; i++) assert(out[i] == samples[i]/32768.f);
    }
    assert(!PUSH(empty));
    READ();
    for (int i = 0; i < 480; i++) assert(!out[i]);
    assert(!(*d)->StopIO(d, device, 1));
    CFRelease(data); CFRelease(empty); CFRelease(malformed);
    puts("PASS  packaged driver, clock, format, 1,000 reads, mute and invalid input");
}
