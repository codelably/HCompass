#include <multimedia/player_framework/native_avcodec_videodecoder.h>
#include <multimedia/player_framework/native_avcodec_audiocodec.h>
#include <multimedia/player_framework/native_avbuffer.h>
#include <multimedia/player_framework/native_avformat.h>
#include <native_window/external_window.h>
#include <ohaudio/native_audiostreambuilder.h>
#include <ohaudio/native_audiorenderer.h>
#include <mutex>
#include <condition_variable>
#include <deque>
#include <atomic>
#include <chrono>
#include <cstring>
#include <string>
#include <algorithm>
#include <cmath>
#include <hilog/log.h>

struct Decoder {
    bool video = false;
    OH_AVCodec *codec = nullptr;
    std::mutex lock;
    std::condition_variable ready;
    std::deque<std::pair<uint32_t, OH_AVBuffer *>> inputs;
    std::deque<uint8_t> pcm;
    std::atomic<int> packets{0}, outputs{0}, error{0};
};
static Decoder video, audio;
void OnFirstOutput();
void OnSize(int width, int height);
void OnCodecError(bool video, int code);
static OHNativeWindow *window = nullptr;
static OH_AudioRenderer *renderer = nullptr;
static std::mutex videoLock, audioLock;
static int width, height, audioType;

static float volumeDb = -12.0f;

static void FormatChanged(OH_AVCodec *, OH_AVFormat *format, void *ptr) {
    int32_t w = 0, h = 0;
    if (ptr == &video && OH_AVFormat_GetIntValue(format, OH_MD_KEY_VIDEO_PIC_WIDTH, &w) &&
        OH_AVFormat_GetIntValue(format, OH_MD_KEY_VIDEO_PIC_HEIGHT, &h) && w > 0 && h > 0) {
        OnSize(w, h);
    }
}
double GetVolumeDb() {
    std::lock_guard<std::mutex> guard(audioLock);
    return volumeDb;
}
static void ApplyVolumeLocked() {
    if (!renderer)
        return;
    float gain = volumeDb <= -30.0f ? 0.0f : std::pow(10.0f, volumeDb / 20.0f);
    auto result = OH_AudioRenderer_SetVolume(renderer, gain);
    float actual = -1;
    OH_AudioRenderer_GetVolume(renderer, &actual);
    OH_LOG_Print(LOG_APP, LOG_INFO, 0, "HCastHubVolume",
                 "dB=%{public}.2f gain=%{public}.3f actual=%{public}.3f result=%{public}d", volumeDb, gain,
                 actual, static_cast<int>(result));
}
void SetVolumeDb(float value) {
    if (!std::isfinite(value))
        return;
    std::lock_guard<std::mutex> guard(audioLock);
    volumeDb = value <= -144.0f ? -144.0f : std::clamp(value, -30.0f, 0.0f);
    ApplyVolumeLocked();
}
static void CodecError(OH_AVCodec *, int32_t err, void *ptr) {
    auto *decoder = static_cast<Decoder *>(ptr);
    decoder->error = err;
    OnCodecError(decoder->video, err);
}
static void Input(OH_AVCodec *, uint32_t idx, OH_AVBuffer *buf, void *ptr) {
    auto &d = *static_cast<Decoder *>(ptr);
    std::lock_guard<std::mutex> guard(d.lock);
    d.inputs.emplace_back(idx, buf);
    d.ready.notify_one();
}
static void Output(OH_AVCodec *codec, uint32_t idx, OH_AVBuffer *buf, void *ptr) {
    auto &d = *static_cast<Decoder *>(ptr);
    if (d.video) {
        if (OH_VideoDecoder_RenderOutputBuffer(codec, idx) == AV_ERR_OK) {
            ++d.outputs;
            OnFirstOutput();
        }
        return;
    }
    OH_AVCodecBufferAttr attr{};
    auto addr = OH_AVBuffer_GetAddr(buf);
    if (addr && OH_AVBuffer_GetBufferAttr(buf, &attr) == AV_ERR_OK && attr.size > 0 && attr.offset >= 0 &&
        attr.size <= OH_AVBuffer_GetCapacity(buf) - attr.offset) {
        std::lock_guard<std::mutex> guard(d.lock);
        if (d.pcm.size() + attr.size > 44100 * 4 / 3)
            d.pcm.clear();
        d.pcm.insert(d.pcm.end(), addr + attr.offset, addr + attr.offset + attr.size);
        ++d.outputs;
    }
    OH_AudioCodec_FreeOutputBuffer(codec, idx);
}
static OH_AudioData_Callback_Result Sound(OH_AudioRenderer *, void *, void *data, int32_t size) {
    std::lock_guard<std::mutex> guard(audio.lock);
    auto n = std::min<size_t>(size, audio.pcm.size());
    auto out = static_cast<uint8_t *>(data);
    std::copy_n(audio.pcm.begin(), n, out);
    audio.pcm.erase(audio.pcm.begin(), audio.pcm.begin() + n);
    memset(out + n, 0, size - n);
    return AUDIO_DATA_CALLBACK_RESULT_VALID;
}
static void Close(Decoder &d) {
    if (d.codec) {
        if (d.video) {
            OH_VideoDecoder_Stop(d.codec);
            OH_VideoDecoder_Destroy(d.codec);
        } else {
            OH_AudioCodec_Stop(d.codec);
            OH_AudioCodec_Destroy(d.codec);
        }
        d.codec = nullptr;
    }
    std::lock_guard<std::mutex> guard(d.lock);
    d.inputs.clear();
    d.pcm.clear();
}
bool SetSurface(uint64_t id) {
    video.video = true;
    if (OH_NativeWindow_CreateNativeWindowFromSurfaceId(id, &window) != 0)
        return false;
    OH_NativeWindow_NativeWindowSetScalingModeV2(window, OH_SCALING_MODE_SCALE_FIT_V2);
    return true;
}
void ResetMedia() {
    {
        std::lock_guard<std::mutex> g(videoLock);
        Close(video);
    }
    {
        std::lock_guard<std::mutex> g(audioLock);
        if (renderer) {
            OH_AudioRenderer_Stop(renderer);
            OH_AudioRenderer_Release(renderer);
            renderer = nullptr;
        }
        Close(audio);
        audio.error = 0;
        audioType = 0;
    }
}
void ReleaseSurface() {
    ResetMedia();
    if (window) {
        OH_NativeWindow_DestroyNativeWindow(window);
        window = nullptr;
    }
}
static const OH_AVCodecCallback callbacks = {CodecError, FormatChanged, Input, Output};
int ConfigureVideo(int w, int h) {
    std::lock_guard<std::mutex> g(videoLock);
    if (video.codec && width == w && height == h && !video.error)
        return 0;
    if (w <= 0 || h <= 0)
        return -1;
    OnSize(w, h);
    Close(video);
    width = w;
    height = h;
    video.error = 0;
    auto c = video.codec = OH_VideoDecoder_CreateByMime("video/avc");
    if (!c) {
        video.error = -10;
        return -1;
    }
    auto fmt = OH_AVFormat_CreateVideoFormat("video/avc", w, h);
    int e = OH_VideoDecoder_RegisterCallback(c, callbacks, &video);
    if (!e)
        e = OH_VideoDecoder_Configure(c, fmt);
    OH_AVFormat_Destroy(fmt);
    if (!e)
        e = OH_VideoDecoder_SetSurface(c, window);
    if (!e)
        e = OH_VideoDecoder_Prepare(c);
    if (!e)
        e = OH_VideoDecoder_Start(c);
    if (e) {
        video.error = e;
        OnCodecError(true, e);
        Close(video);
        return -1;
    }
    return 0;
}
static bool ConfigureAudio(int ct) {
    audioType = ct;
    audio.error = 0;
    if (ct != 8 && ct != 4) {
        audio.error = -ct - 100;
        return false;
    }
    auto c = audio.codec = OH_AudioCodec_CreateByMime("audio/mp4a-latm", false);
    if (!c) {
        audio.error = -10;
        return false;
    }
    auto fmt = OH_AVFormat_CreateAudioFormat("audio/mp4a-latm", 44100, 2);
    const uint8_t eld[] = {0xf8, 0xe8, 0x50, 0x00}, lc[] = {0x12, 0x10};
    OH_AVFormat_SetBuffer(fmt, OH_MD_KEY_CODEC_CONFIG, ct == 8 ? eld : lc, ct == 8 ? 4 : 2);
    OH_AVFormat_SetIntValue(fmt, OH_MD_KEY_AUDIO_SAMPLE_FORMAT, SAMPLE_S16LE);
    int e = OH_AudioCodec_RegisterCallback(c, callbacks, &audio);
    if (!e)
        e = OH_AudioCodec_Configure(c, fmt);
    OH_AVFormat_Destroy(fmt);
    if (!e)
        e = OH_AudioCodec_Prepare(c);
    if (!e)
        e = OH_AudioCodec_Start(c);
    OH_AudioStreamBuilder *b = nullptr;
    if (!e)
        e = OH_AudioStreamBuilder_Create(&b, AUDIOSTREAM_TYPE_RENDERER);
    if (!e) {
        OH_AudioStreamBuilder_SetSamplingRate(b, 44100);
        OH_AudioStreamBuilder_SetChannelCount(b, 2);
        OH_AudioStreamBuilder_SetSampleFormat(b, AUDIOSTREAM_SAMPLE_S16LE);
        OH_AudioStreamBuilder_SetRendererWriteDataCallback(b, Sound, nullptr);
        e = OH_AudioStreamBuilder_GenerateRenderer(b, &renderer);
        OH_AudioStreamBuilder_Destroy(b);
    }
    if (!e) {
        ApplyVolumeLocked();
        e = OH_AudioRenderer_Start(renderer);
    }
    if (e) {
        audio.error = e;
        if (renderer) {
            OH_AudioRenderer_Release(renderer);
            renderer = nullptr;
        }
        Close(audio);
        return false;
    }
    return true;
}
static void Push(Decoder &d, const uint8_t *data, int size, uint64_t ns) {
    if (!d.codec || size <= 0)
        return;
    std::unique_lock<std::mutex> guard(d.lock);
    if (!d.ready.wait_for(guard, std::chrono::milliseconds(15), [&] { return !d.inputs.empty(); }))
        return;
    auto slot = d.inputs.front();
    d.inputs.pop_front();
    guard.unlock();
    auto b = slot.second;
    if (size > OH_AVBuffer_GetCapacity(b))
        size = 0;
    OH_AVCodecBufferAttr a{};
    a.pts = ns / 1000;
    a.size = size;
    if (size)
        memcpy(OH_AVBuffer_GetAddr(b), data, size);
    OH_AVBuffer_SetBufferAttr(b, &a);
    int e = d.video ? OH_VideoDecoder_PushInputBuffer(d.codec, slot.first)
                    : OH_AudioCodec_PushInputBuffer(d.codec, slot.first);
    if (e)
        d.error = e;
}
void FeedVideo(const uint8_t *p, int n, uint64_t ts) {
    std::lock_guard<std::mutex> g(videoLock);
    ++video.packets;
    Push(video, p, n, ts);
}
void FeedAudio(int ct, const uint8_t *p, int n, uint64_t ts) {
    std::lock_guard<std::mutex> g(audioLock);
    ++audio.packets;
    if (audioType != ct && audio.codec)
        Close(audio);
    if (!audio.codec && (!audio.error || audioType != ct) && !ConfigureAudio(ct))
        OnCodecError(false, audio.error);
    Push(audio, p, n, ts);
}
