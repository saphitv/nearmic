// One fixed-format HAL device. Only the property writer takes a lock.
// The HAL's ReadInput operation is the sole consumer of the PCM queue.
#include <CoreAudio/AudioServerPlugIn.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <stdatomic.h>
#include <math.h>
#include <string.h>

enum { plugin = kAudioObjectPlugInObject, device = 2, stream = 3,
       pcm = 'nm16', rate = 48000, period = 512, packet = 480, capacity = packet * 12 };
#define UID CFSTR("app.nearmic.input")
typedef AudioServerPlugInDriverRef Driver;
typedef AudioObjectID ID;
typedef AudioObjectPropertyAddress Address;
typedef const AudioServerPlugInIOCycleInfo *Cycle;
typedef const AudioServerPlugInClientInfo *Client;

static AudioServerPlugInDriverInterface interface;
static AudioServerPlugInDriverInterface *table = &interface;
static _Atomic UInt32 refs = 1, clients, active = 1;
static _Atomic UInt64 anchor, generation;
static double ticksPerFrame;
static pthread_mutex_t writer = PTHREAD_MUTEX_INITIALIZER;
static int16_t samples[capacity];
static _Atomic UInt64 head, tail, discardBefore;
static bool primed;

static void push(CFDataRef data) {
    pthread_mutex_lock(&writer);
    UInt64 end = atomic_load(&head);
    if (!CFDataGetLength(data)) {
        atomic_store(&discardBefore, end);
    } else if (clients && active && end - atomic_load(&tail) <= capacity - packet) {
        // Every write is exactly one packet and capacity is a multiple of packet.
        memcpy(&samples[end % capacity], CFDataGetBytePtr(data), packet * sizeof(int16_t));
        atomic_store(&head, end + packet);
    }
    pthread_mutex_unlock(&writer);
}

static void pull(float *out, UInt32 frames) {
    UInt64 start = atomic_load(&tail);
    UInt64 flush = atomic_load(&discardBefore);
    UInt64 end = atomic_load(&head);
    if (start < flush) { start = flush; primed = false; }
    // Drop accumulated delay after network stalls or clock drift.
    if (end - start > frames + packet * 5) start = end - frames - packet * 2;
    if (!active) { start = end; primed = false; }
    if (end - start >= frames + packet) primed = true;
    UInt32 count = primed ? (UInt32)fmin(frames, end - start) : 0;
    for (UInt32 i = 0; i < count; i++)
        out[i] = samples[(start + i) % capacity] * (1.f / 32768.f);
    if (count < frames) {
        memset(out + count, 0, (frames - count) * sizeof(float));
        primed = false;
    }
    atomic_store(&tail, start + count);
}

void *NearMicFactory(CFAllocatorRef allocator, CFUUIDRef type) {
    return CFEqual(type, kAudioServerPlugInTypeUUID) ? &table : NULL;
}
static ULONG retain(void *d) { return ++refs; }
static ULONG release(void *d) { return --refs; }
static HRESULT query(void *d, REFIID id, LPVOID *out) {
    if (!out) return E_POINTER;
    CFUUIDRef uuid = CFUUIDCreateFromUUIDBytes(NULL, id);
    bool match = CFEqual(uuid, IUnknownUUID) || CFEqual(uuid, kAudioServerPlugInDriverInterfaceUUID);
    CFRelease(uuid);
    *out = match ? &table : NULL;
    if (match) retain(d);
    return match ? S_OK : E_NOINTERFACE;
}
static OSStatus initialize(Driver d, AudioServerPlugInHostRef host) {
    mach_timebase_info_data_t info;
    mach_timebase_info(&info);
    ticksPerFrame = 1e9 * info.denom / info.numer / rate;
    anchor = mach_absolute_time();
    return 0;
}
static OSStatus create(Driver d, CFDictionaryRef dict, Client client, ID *out) {
    return kAudioHardwareUnsupportedOperationError;
}
static OSStatus destroy(Driver d, ID id) { return kAudioHardwareUnsupportedOperationError; }
static OSStatus clientChanged(Driver d, ID id, Client client) { return 0; }
static OSStatus config(Driver d, ID id, UInt64 action, void *info) { return 0; }

static const AudioStreamBasicDescription format = {
    rate, kAudioFormatLinearPCM, kAudioFormatFlagsNativeFloatPacked, 4, 1, 4, 1, 32, 0
};

// One table supplies HasProperty, size and value so they cannot diverge.
static OSStatus property(ID id, const Address *a, UInt32 qsize, const void *q,
                         UInt32 limit, UInt32 *size, void *out) {
    if (id < plugin || id > stream) return kAudioHardwareBadObjectError;
    bool input = a->mScope != kAudioObjectPropertyScopeOutput;
    #define VALUE(T, expr) do { *size = sizeof(T); if (out) { \
        if (limit < *size) return kAudioHardwareBadPropertySizeError; \
        T value = (expr); memcpy(out, &value, *size); } return 0; } while (0)
    #define NUMBER(n) VALUE(UInt32, n)
    #define STRING(s) VALUE(CFStringRef, (CFStringRef)CFRetain(s))
    #define EMPTY() do { *size = 0; return 0; } while (0)
    switch (a->mSelector) {
        case kAudioObjectPropertyBaseClass: NUMBER(kAudioObjectClassID);
        case kAudioObjectPropertyClass: NUMBER(id == plugin ? kAudioPlugInClassID :
            id == device ? kAudioDeviceClassID : kAudioStreamClassID);
        case kAudioObjectPropertyOwner: NUMBER(id == plugin ? kAudioObjectUnknown : id - 1);
        case kAudioObjectPropertyManufacturer: STRING(CFSTR("NearMic"));
        case kAudioObjectPropertyName: STRING(CFSTR("NearMic"));
        case kAudioObjectPropertyOwnedObjects:
            if (id == stream || (id == device && !input) || (out && limit < sizeof(ID))) EMPTY();
            NUMBER(id + 1);
    }
    if (id == plugin) switch (a->mSelector) {
        case kAudioPlugInPropertyBundleID: STRING(CFSTR("app.nearmic.driver"));
        case kAudioPlugInPropertyResourceBundle: STRING(CFSTR(""));
        case kAudioPlugInPropertyDeviceList:
            if (out && limit < sizeof(ID)) EMPTY();
            NUMBER(device);
        case kAudioPlugInPropertyTranslateUIDToDevice:
            NUMBER(q && qsize == sizeof(CFStringRef) && *(CFStringRef *)q &&
                CFEqual(*(CFStringRef *)q, UID) ? device : kAudioObjectUnknown);
        case kAudioPlugInPropertyBoxList:
        case kAudioPlugInPropertyClockDeviceList: EMPTY();
        case kAudioPlugInPropertyTranslateUIDToBox:
        case kAudioPlugInPropertyTranslateUIDToClockDevice: NUMBER(kAudioObjectUnknown);
    }
    if (id == device) switch (a->mSelector) {
        case kAudioDevicePropertyDeviceUID: STRING(UID);
        case kAudioDevicePropertyModelUID: STRING(CFSTR("app.nearmic.mono"));
        case kAudioDevicePropertyTransportType: NUMBER(kAudioDeviceTransportTypeVirtual);
        case kAudioDevicePropertyRelatedDevices: NUMBER(device);
        case kAudioDevicePropertyDeviceIsAlive:
        case kAudioDevicePropertyClockIsStable: NUMBER(1);
        case kAudioDevicePropertyDeviceIsRunning: NUMBER(clients != 0);
        case kAudioDevicePropertyDeviceCanBeDefaultDevice: NUMBER(input);
        case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice:
        case kAudioDevicePropertyIsHidden:
        case kAudioDevicePropertyClockDomain:
        case kAudioDevicePropertyLatency:
        case kAudioDevicePropertySafetyOffset: NUMBER(0);
        case kAudioDevicePropertyStreams:
            if (!input || (out && limit < sizeof(ID))) EMPTY();
            NUMBER(stream);
        case kAudioObjectPropertyControlList: EMPTY();
        case kAudioDevicePropertyNominalSampleRate: VALUE(Float64, rate);
        case kAudioDevicePropertyAvailableNominalSampleRates:
            VALUE(AudioValueRange, ((AudioValueRange){rate, rate}));
        case kAudioDevicePropertyZeroTimeStampPeriod: NUMBER(period);
        case kAudioObjectPropertyCustomPropertyInfoList:
            VALUE(AudioServerPlugInCustomPropertyInfo, ((AudioServerPlugInCustomPropertyInfo){
                pcm, kAudioServerPlugInCustomPropertyDataTypeCFPropertyList,
                kAudioServerPlugInCustomPropertyDataTypeNone}));
        case pcm: VALUE(CFDataRef, CFDataCreate(NULL, NULL, 0));
    }
    if (id == stream) switch (a->mSelector) {
        case kAudioStreamPropertyIsActive: NUMBER(active);
        case kAudioStreamPropertyDirection:
        case kAudioStreamPropertyStartingChannel: NUMBER(1);
        case kAudioStreamPropertyTerminalType: NUMBER(kAudioStreamTerminalTypeMicrophone);
        case kAudioStreamPropertyLatency: NUMBER(0);
        case kAudioStreamPropertyVirtualFormat:
        case kAudioStreamPropertyPhysicalFormat: VALUE(AudioStreamBasicDescription, format);
        case kAudioStreamPropertyAvailableVirtualFormats:
        case kAudioStreamPropertyAvailablePhysicalFormats:
            VALUE(AudioStreamRangedDescription, ((AudioStreamRangedDescription){format, {rate, rate}}));
    }
    return kAudioHardwareUnknownPropertyError;
}
static Boolean has(Driver d, ID id, pid_t pid, const Address *a) {
    UInt32 size;
    return property(id, a, 0, NULL, 0, &size, NULL) == 0;
}
static OSStatus writable(Driver d, ID id, pid_t pid, const Address *a, Boolean *out) {
    if (!has(d, id, pid, a)) return kAudioHardwareUnknownPropertyError;
    *out = (id == device && a->mSelector == pcm) ||
           (id == stream && a->mSelector == kAudioStreamPropertyIsActive);
    return 0;
}
static OSStatus sizeOf(Driver d, ID id, pid_t pid, const Address *a, UInt32 n, const void *q, UInt32 *size) {
    return property(id, a, n, q, 0, size, NULL);
}
static OSStatus get(Driver d, ID id, pid_t pid, const Address *a, UInt32 n, const void *q,
                    UInt32 limit, UInt32 *size, void *out) {
    return property(id, a, n, q, limit, size, out);
}
static OSStatus set(Driver d, ID id, pid_t pid, const Address *a, UInt32 n, const void *q,
                    UInt32 size, const void *data) {
    if (id == device && a->mSelector == pcm) {
        if (size != sizeof(CFDataRef)) return kAudioHardwareBadPropertySizeError;
        CFDataRef block = *(CFDataRef *)data;
        if (!block || CFGetTypeID(block) != CFDataGetTypeID() ||
            (CFDataGetLength(block) != 0 && CFDataGetLength(block) != packet * 2))
            return kAudioHardwareIllegalOperationError;
        push(block);
        return 0;
    }
    if (id == stream && a->mSelector == kAudioStreamPropertyIsActive) {
        if (size != sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
        active = *(UInt32 *)data != 0;
        return 0;
    }
    return kAudioHardwareUnsupportedOperationError;
}

static OSStatus start(Driver d, ID id, UInt32 client) {
    pthread_mutex_lock(&writer);
    if (!clients) {
        tail = atomic_load(&head);
        primed = false;
        anchor = mach_absolute_time();
        generation++;
    }
    clients++;
    pthread_mutex_unlock(&writer);
    return 0;
}
static OSStatus stop(Driver d, ID id, UInt32 client) {
    pthread_mutex_lock(&writer);
    if (clients) clients--;
    pthread_mutex_unlock(&writer);
    return 0;
}
static OSStatus timestamp(Driver d, ID id, UInt32 client, Float64 *sample, UInt64 *host, UInt64 *seed) {
    UInt64 origin = anchor;
    *sample = floor((mach_absolute_time() - origin) / (ticksPerFrame * period)) * period;
    *host = origin + (UInt64)(*sample * ticksPerFrame);
    *seed = generation;
    return 0;
}
static OSStatus will(Driver d, ID id, UInt32 client, UInt32 op, Boolean *yes, Boolean *inPlace) {
    *yes = op == kAudioServerPlugInIOOperationReadInput;
    *inPlace = true;
    return 0;
}
static OSStatus boundary(Driver d, ID id, UInt32 client, UInt32 op, UInt32 frames, Cycle cycle) { return 0; }
static OSStatus perform(Driver d, ID id, ID sid, UInt32 client, UInt32 op, UInt32 frames,
                        Cycle cycle, void *main, void *secondary) {
    if (op != kAudioServerPlugInIOOperationReadInput || !main || sid != stream)
        return kAudioHardwareIllegalOperationError;
    pull(main, frames);
    return 0;
}
static AudioServerPlugInDriverInterface interface = {
    NULL, query, retain, release, initialize, create, destroy, clientChanged, clientChanged,
    config, config, has, writable, sizeOf, get, set, start, stop, timestamp, will, boundary, perform, boundary
};
