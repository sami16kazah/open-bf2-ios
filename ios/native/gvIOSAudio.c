/* [CHOSEN, not recovered] iOS GameSpy Voice2 playback driver built on AudioToolbox AudioQueue.
 * Listen-only by design (capture devices are not exposed so launching a match never prompts
 * for microphone permission). The game thread pumps decoded PCM through GameSpy's existing
 * custom-device codec/mixer pipeline into a ring buffer drained by the AudioQueue callback.
 */

#include "gvOSXAudio.h"
#include "gvCustomDevice.h"
#include "gvCodec.h"

#include <AudioToolbox/AudioToolbox.h>
#include <pthread.h>
#include <stdio.h>
#include <string.h>

enum {
    GVI_IOS_DEFAULT_PLAYBACK = -1,
    GVI_IOS_QUEUE_BUFFERS    = 4,
    GVI_IOS_RING_FRAMES      = 16
};

typedef struct GVIIOSData
{
    GVIDevice *device;
    GVIDevice *codec;
    struct GVIIOSData *next;
    AudioQueueRef queue;
    AudioQueueBufferRef buffers[GVI_IOS_QUEUE_BUFFERS];
    GVSample *scratch;
    GVSample *ring;
    int ringCapacitySamples;
    int ringRead;
    int ringWrite;
    int ringCount;
    int sampleRate;
    int samplesPerFrame;
    int frameBytes;
    pthread_mutex_t lock;
    GVBool started;
    GVBool failed;
} GVIIOSData;

static GVIIOSData *g_iosDevices = NULL;
static GVBool g_iosInitialized = GVFalse;

static void gviIOSAudioCallback(void *userData, AudioQueueRef queue, AudioQueueBufferRef buffer)
{
    GVIIOSData *data = (GVIIOSData *)userData;
    const int samplesNeeded = data->samplesPerFrame;
    GVSample *out = (GVSample *)buffer->mAudioData;

    pthread_mutex_lock(&data->lock);
    if (data->ringCount >= samplesNeeded) {
        int remaining = samplesNeeded;
        int dst = 0;
        while (remaining > 0) {
            int chunk = data->ringCapacitySamples - data->ringRead;
            if (chunk > remaining) chunk = remaining;
            memcpy(out + dst, data->ring + data->ringRead, (size_t)chunk * sizeof(GVSample));
            data->ringRead = (data->ringRead + chunk) % data->ringCapacitySamples;
            data->ringCount -= chunk;
            dst += chunk;
            remaining -= chunk;
        }
    } else {
        memset(out, 0, (size_t)data->frameBytes);
    }
    pthread_mutex_unlock(&data->lock);

    buffer->mAudioDataByteSize = (UInt32)data->frameBytes;
    if (data->started && !data->failed) {
        AudioQueueEnqueueBuffer(queue, buffer, 0, NULL);
    }
}

static void gviIOSPlaybackFilter(GVDevice codec, GVSample *samples, GVFrameStamp stamp)
{
    GVIIOSData *data;
    for (data = g_iosDevices; data; data = data->next) {
        if (data->codec == codec) {
            if (data->device->m_playbackFilterCallback)
                data->device->m_playbackFilterCallback(data->device, samples, stamp);
            return;
        }
    }
}

static void gviIOSFree(GVDevice device)
{
    GVIIOSData *data = (GVIIOSData *)device->m_data;
    GVIIOSData **link = &g_iosDevices;
    while (*link && *link != data)
        link = &(*link)->next;
    if (*link)
        *link = data->next;

    data->started = GVFalse;
    if (data->queue) {
        AudioQueueStop(data->queue, true);
        AudioQueueDispose(data->queue, true);
        data->queue = NULL;
    }
    if (data->codec)
        gvFreeDevice(data->codec);
    gsifree(data->scratch);
    gsifree(data->ring);
    pthread_mutex_destroy(&data->lock);
    gviFreeDevice(device);
}

static GVBool gviIOSStart(GVDevice device, GVDeviceType type)
{
    GVIIOSData *data = (GVIIOSData *)device->m_data;
    if (!type || (type & ~device->m_types) || data->failed)
        return GVFalse;
    if (data->started)
        return GVTrue;

    pthread_mutex_lock(&data->lock);
    data->ringRead = 0;
    data->ringWrite = 0;
    data->ringCount = 0;
    pthread_mutex_unlock(&data->lock);

    data->started = GVTrue;
    for (int i = 0; i < GVI_IOS_QUEUE_BUFFERS; ++i) {
        memset(data->buffers[i]->mAudioData, 0, (size_t)data->frameBytes);
        data->buffers[i]->mAudioDataByteSize = (UInt32)data->frameBytes;
        AudioQueueEnqueueBuffer(data->queue, data->buffers[i], 0, NULL);
    }
    if (AudioQueueStart(data->queue, NULL) != noErr) {
        data->started = GVFalse;
        data->failed = GVTrue;
        return GVFalse;
    }
    return gvStartDevice(data->codec, type);
}

static void gviIOSStop(GVDevice device, GVDeviceType type)
{
    GVIIOSData *data = (GVIIOSData *)device->m_data;
    if (!(type & device->m_types))
        return;
    data->started = GVFalse;
    if (data->queue) {
        AudioQueuePause(data->queue);
        AudioQueueReset(data->queue);
    }
    gvStopDevice(data->codec, type & device->m_types);
}

static GVBool gviIOSStarted(GVDevice device, GVDeviceType type)
{
    GVIIOSData *data = (GVIIOSData *)device->m_data;
    return !data->failed && data->started && type && !(type & ~device->m_types)
           && gvIsDeviceStarted(data->codec, type);
}

static void gviIOSSetVolume(GVDevice device, GVDeviceType type, GVScalar volume)
{ gvSetDeviceVolume(((GVIIOSData *)device->m_data)->codec, type, volume); }

static GVScalar gviIOSGetVolume(GVDevice device, GVDeviceType type)
{ return gvGetDeviceVolume(((GVIIOSData *)device->m_data)->codec, type); }

static void gviIOSSetThreshold(GVDevice device, GVScalar threshold)
{ (void)device; (void)threshold; }

static GVScalar gviIOSGetThreshold(GVDevice device)
{ (void)device; return 0; }

static int gviIOSAvailable(GVDevice device)
{ (void)device; return 0; }

static GVBool gviIOSCapture(GVDevice device, GVByte *packet, int *length, GVFrameStamp *stamp, GVScalar *volume)
{
    (void)device; (void)packet; (void)stamp;
    if (length) *length = 0;
    if (volume) *volume = 0;
    return GVFalse;
}

static void gviIOSPlay(GVDevice device, const GVByte *packet, int length, GVSource source, GVFrameStamp stamp, GVBool mute)
{
    GVIIOSData *data = (GVIIOSData *)device->m_data;
    if (gviIOSStarted(device, GV_PLAYBACK))
        gvPlayPacket(data->codec, packet, length, source, stamp, mute);
}

static GVBool gviIOSTalking(GVDevice device, GVSource source)
{ return gvIsSourceTalking(((GVIIOSData *)device->m_data)->codec, source); }

static int gviIOSListTalking(GVDevice device, GVSource sources[], int maximum)
{ return gvListTalkingSources(((GVIIOSData *)device->m_data)->codec, sources, maximum); }

GVBool gviHardwareStartup(void)
{
    g_iosInitialized = GVTrue;
    return GVTrue;
}

void gviHardwareCleanup(void)
{
    while (g_iosDevices)
        gviIOSFree(g_iosDevices->device);
    g_iosInitialized = GVFalse;
}

void gviHardwareThink(void)
{
    GVIIOSData *data = g_iosDevices;
    while (data) {
        GVIIOSData *next = data->next;
        if (data->started && !data->failed && data->sampleRate == GVISampleRate
            && data->samplesPerFrame == GVISamplesPerFrame)
        {
            /* Keep ~100 ms buffered ahead of the AudioQueue callback. */
            const int targetSamples = data->sampleRate / 10;
            for (;;) {
                int queued;
                pthread_mutex_lock(&data->lock);
                queued = data->ringCount;
                pthread_mutex_unlock(&data->lock);
                if (queued >= targetSamples || queued + data->samplesPerFrame > data->ringCapacitySamples)
                    break;

                gviGetCustomPlaybackAudio(data->codec, data->scratch, data->samplesPerFrame);

                pthread_mutex_lock(&data->lock);
                int remaining = data->samplesPerFrame;
                int src = 0;
                while (remaining > 0) {
                    int chunk = data->ringCapacitySamples - data->ringWrite;
                    if (chunk > remaining) chunk = remaining;
                    memcpy(data->ring + data->ringWrite, data->scratch + src, (size_t)chunk * sizeof(GVSample));
                    data->ringWrite = (data->ringWrite + chunk) % data->ringCapacitySamples;
                    data->ringCount += chunk;
                    src += chunk;
                    remaining -= chunk;
                }
                pthread_mutex_unlock(&data->lock);
            }
        }
        data = next;
    }
}

int gviHardwareListDevices(GVDeviceInfo devices[], int maxDevices, GVDeviceType types)
{
    if (!g_iosInitialized || !devices || maxDevices <= 0)
        return 0;
    if (!(types & GV_PLAYBACK))
        return 0;
    memset(&devices[0], 0, sizeof(devices[0]));
    devices[0].m_id = GVI_IOS_DEFAULT_PLAYBACK;
    _tcsncpy(devices[0].m_name, _T("iOS AudioQueue Output"), GV_DEVICE_NAME_LEN - 1);
    devices[0].m_deviceType = GV_PLAYBACK;
    devices[0].m_defaultDevice = GV_PLAYBACK;
    devices[0].m_hardwareType = GVHardwareMacOSX;
    return 1;
}

GVDevice gviHardwareNewDevice(GVDeviceID deviceID, GVDeviceType type)
{
    GVIDevice *device;
    GVIIOSData *data;
    AudioStreamBasicDescription fmt;
    if (!g_iosInitialized || GVISamplesPerFrame <= 0 || GVISampleRate <= 0)
        return NULL;
    if (deviceID != GVI_IOS_DEFAULT_PLAYBACK || type != GV_PLAYBACK)
        return NULL;

    device = gviNewDevice(deviceID, GVHardwareMacOSX, type, sizeof(GVIIOSData));
    if (!device)
        return NULL;

    data = (GVIIOSData *)device->m_data;
    memset(data, 0, sizeof(*data));
    pthread_mutex_init(&data->lock, NULL);
    data->device = device;
    data->sampleRate = GVISampleRate;
    data->samplesPerFrame = GVISamplesPerFrame;
    data->frameBytes = GVIBytesPerFrame;
    data->ringCapacitySamples = data->samplesPerFrame * GVI_IOS_RING_FRAMES;
    data->codec = gviCustomNewDevice(GV_PLAYBACK);
    data->scratch = (GVSample *)gsimalloc((unsigned int)data->frameBytes);
    data->ring = (GVSample *)gsimalloc((unsigned int)(data->ringCapacitySamples * (int)sizeof(GVSample)));

    memset(&fmt, 0, sizeof(fmt));
    fmt.mSampleRate       = (Float64)data->sampleRate;
    fmt.mFormatID         = kAudioFormatLinearPCM;
    fmt.mFormatFlags      = kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked;
    fmt.mBitsPerChannel   = 16;
    fmt.mChannelsPerFrame = 1;
    fmt.mFramesPerPacket  = 1;
    fmt.mBytesPerFrame    = 2;
    fmt.mBytesPerPacket   = 2;

    if (!data->codec || !data->scratch || !data->ring
        || AudioQueueNewOutput(&fmt, gviIOSAudioCallback, data, NULL, NULL, 0, &data->queue) != noErr)
    {
        gviIOSFree(device);
        return NULL;
    }

    for (int i = 0; i < GVI_IOS_QUEUE_BUFFERS; ++i) {
        if (AudioQueueAllocateBuffer(data->queue, (UInt32)data->frameBytes, &data->buffers[i]) != noErr) {
            gviIOSFree(device);
            return NULL;
        }
    }

    data->codec->m_playbackFilterCallback = gviIOSPlaybackFilter;
    device->m_methods.m_freeDevice = gviIOSFree;
    device->m_methods.m_startDevice = gviIOSStart;
    device->m_methods.m_stopDevice = gviIOSStop;
    device->m_methods.m_isDeviceStarted = gviIOSStarted;
    device->m_methods.m_setDeviceVolume = gviIOSSetVolume;
    device->m_methods.m_getDeviceVolume = gviIOSGetVolume;
    device->m_methods.m_setCaptureThreshold = gviIOSSetThreshold;
    device->m_methods.m_getCaptureThreshold = gviIOSGetThreshold;
    device->m_methods.m_capturePacket = gviIOSCapture;
    device->m_methods.m_getAvailableCaptureBytes = gviIOSAvailable;
    device->m_methods.m_playPacket = gviIOSPlay;
    device->m_methods.m_isSourceTalking = gviIOSTalking;
    device->m_methods.m_listTalkingSources = gviIOSListTalking;

    data->next = g_iosDevices;
    g_iosDevices = data;
    return device;
}
