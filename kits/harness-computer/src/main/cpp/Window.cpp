#include <napi/native_api.h>
#include <multimedia/player_framework/native_avscreen_capture.h>
#include <native_image/native_image.h>
#include <native_window/external_window.h>
#include <native_buffer/native_buffer.h>
#include <stdint.h>
#include <stdio.h>
#include <pthread.h>

void RegisterDocument(napi_env env, napi_value exports);
void RegisterInput(napi_env env, napi_value exports);

namespace {
// One system prompt at a time. Callback cookies are generation numbers, never addresses of freed objects.
struct Capture {
    OH_AVScreenCapture *handle = nullptr;
    uint32_t id = 0;
    bool started = false;
    bool selected = false;
    bool display = false;
    OH_NativeImage *consumer = nullptr;
    OHNativeWindow *surface = nullptr;
    uint64_t surfaceId = 0;
    int32_t error = 0;
};
// Keep the bridge independent of an application-wide C++ runtime.
pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
struct Guard {
    Guard() { pthread_mutex_lock(&lock); }
    ~Guard() { pthread_mutex_unlock(&lock); }
    Guard(const Guard &) = delete;
    Guard &operator=(const Guard &) = delete;
};
Capture active;
uint32_t serial = 0;

bool Current(OH_AVScreenCapture *handle, void *cookie)
{
    return active.handle == handle && active.id == reinterpret_cast<uintptr_t>(cookie) && !active.error;
}

void Abort(int32_t code)
{
    active.error = code;
}

void State(OH_AVScreenCapture *handle, OH_AVScreenCaptureStateCode code, void *cookie)
{
    Guard guard;
    if (!Current(handle, cookie)) return;
    if (code == OH_SCREEN_CAPTURE_STATE_STARTED) active.started = true;
    else if (code != OH_SCREEN_CAPTURE_STATE_MIC_UNAVAILABLE && code != OH_SCREEN_CAPTURE_STATE_MIC_MUTED_BY_USER &&
             code != OH_SCREEN_CAPTURE_STATE_MIC_UNMUTED_BY_USER) Abort(100 + code);
}

void Error(OH_AVScreenCapture *handle, int32_t, void *cookie)
{
    Guard guard;
    if (Current(handle, cookie)) Abort(201);
}

void Selected(OH_AVScreenCapture *handle, OH_AVScreenCapture_UserSelectionInfo *selection, void *cookie)
{
    int32_t type = -1;
    const auto result = OH_AVScreenCapture_GetCaptureTypeSelected(selection, &type);
    Guard guard;
    if (!Current(handle, cookie)) return;
    // GetCaptureTypeSelected uses 1 for a window, unlike the OH_CaptureMode enum.
    if (result != AV_SCREEN_CAPTURE_ERR_OK || type != (active.display ? 0 : 1) || active.selected) Abort(202);
    else active.selected = true;
}

void Changed(OH_AVScreenCapture *handle, OH_AVScreenCaptureContentChangedEvent event, OH_Rect *, void *cookie)
{
    Guard guard;
    if (Current(handle, cookie) && event != OH_SCREEN_CAPTURE_CONTENT_VISIBLE) Abort(203);
}

bool Configure(OH_AVScreenCapture *handle, void *cookie, bool display)
{
    OH_AVScreenCaptureConfig config{};
    config.captureMode = display ? OH_CAPTURE_HOME_SCREEN : OH_CAPTURE_SPECIFIED_SCREEN;
    config.dataType = OH_ORIGINAL_STREAM;
    auto &video = config.videoInfo.videoCapInfo;
    video.videoSource = OH_VIDEO_SOURCE_SURFACE_RGBA;
    video.videoFrameWidth = 1560;
    video.videoFrameHeight = 1040;
    // No audio tracks. Only consume buffers after the OS confirms the exact requested scope.
    if (OH_AVScreenCapture_SetStateCallback(handle, State, cookie) ||
        OH_AVScreenCapture_SetErrorCallback(handle, Error, cookie) ||
        OH_AVScreenCapture_SetSelectionCallback(handle, Selected, cookie) ||
        OH_AVScreenCapture_SetCaptureContentChangedCallback(handle, Changed, cookie) ||
        OH_AVScreenCapture_Init(handle, config)) return false;
    if (!display && OH_AVScreenCapture_SetPickerMode(handle, OH_CAPTURE_PICKER_MODE_WINDOW_ONLY)) return false;
    auto *strategy = OH_AVScreenCapture_CreateCaptureStrategy();
    if (!strategy) return false;
    const bool ok = !OH_AVScreenCapture_StrategyForPickerPopUp(strategy, true) &&
        !OH_AVScreenCapture_SetCaptureStrategy(handle, strategy);
    OH_AVScreenCapture_ReleaseCaptureStrategy(strategy);
    if (!ok) return false;
    // Only expose an ID created here. Never accept a surface identifier from the caller.
    active.consumer = OH_ConsumerSurface_Create();
    if (!active.consumer) return false;
    active.surface = OH_NativeImage_AcquireNativeWindow(active.consumer);
    if (!active.surface || OH_NativeImage_GetSurfaceId(active.consumer, &active.surfaceId)) return false;
    OH_NativeWindow_NativeWindowHandleOpt(active.surface, SET_USAGE,
        static_cast<uint64_t>(NATIVEBUFFER_USAGE_CPU_READ | NATIVEBUFFER_USAGE_HW_RENDER));
    return !OH_AVScreenCapture_StartScreenCaptureWithSurface(handle, active.surface);
}

napi_value Number(napi_env env, int32_t n)
{
    napi_value value;
    napi_create_int32(env, n, &value);
    return value;
}

uint32_t Token(napi_env env, napi_callback_info info)
{
    size_t argc = 1;
    napi_value arg;
    uint32_t id = 0;
    napi_get_cb_info(env, info, &argc, &arg, nullptr, nullptr);
    if (argc) napi_get_value_uint32(env, arg, &id);
    return id;
}

void Release(uint32_t id)
{
    OH_AVScreenCapture *handle;
    OH_NativeImage *consumer;
    OHNativeWindow *surface;
    {
        Guard guard;
        if (!id || active.id != id) return;
        handle = active.handle;
        consumer = active.consumer;
        surface = active.surface;
        active = Capture{};
    }
    // Never wait for a platform callback while holding lock.
    OH_AVScreenCapture_StopScreenCapture(handle);
    OH_AVScreenCapture_Release(handle);
    if (surface) OH_NativeWindow_DestroyNativeWindow(surface);
    if (consumer) OH_NativeImage_Destroy(&consumer);
}

napi_value Start(napi_env env, napi_callback_info info)
{
    size_t argc = 1;
    napi_value arg;
    bool display = false;
    if (napi_get_cb_info(env, info, &argc, &arg, nullptr, nullptr) != napi_ok || !argc ||
        napi_get_value_bool(env, arg, &display) != napi_ok) return Number(env, -1);
    uint32_t id;
    OH_AVScreenCapture *handle;
    {
        Guard guard;
        if (active.handle) return Number(env, -1);
        handle = OH_AVScreenCapture_Create();
        if (!handle) return Number(env, -2);
        if (++serial > INT32_MAX) serial = 1;
        active.handle = handle;
        active.display = display;
        active.id = id = serial;
    }
    if (Configure(handle, reinterpret_cast<void *>(static_cast<uintptr_t>(id)), display)) return Number(env, id);
    Release(id);
    return Number(env, -3);
}

napi_value Read(napi_env env, napi_callback_info info)
{
    const auto id = Token(env, info);
    Guard guard;
    napi_value result;
    napi_create_object(env, &result);
    int code = id && active.id == id ? active.error : 207;
    if (!code && active.started && active.selected) {
        napi_value surface;
        char text[24];
        snprintf(text, sizeof(text), "%llu", static_cast<unsigned long long>(active.surfaceId));
        napi_create_string_utf8(env, text, NAPI_AUTO_LENGTH, &surface);
        napi_set_named_property(env, result, "surface", surface);
    }
    napi_set_named_property(env, result, "code", Number(env, code));
    return result;
}

napi_value Stop(napi_env env, napi_callback_info info)
{
    Release(Token(env, info));
    napi_value result;
    napi_get_undefined(env, &result);
    return result;
}

napi_value Init(napi_env env, napi_value exports)
{
    napi_property_descriptor methods[] = {
        {"start", nullptr, Start, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"read", nullptr, Read, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"stop", nullptr, Stop, nullptr, nullptr, nullptr, napi_default, nullptr}
    };
    napi_define_properties(env, exports, 3, methods);
    RegisterInput(env, exports);
    RegisterDocument(env, exports);
    return exports;
}
napi_module module = {1, 0, nullptr, Init, "hcwindow", nullptr, {0}};
}
extern "C" __attribute__((constructor)) void RegisterWindowModule() { napi_module_register(&module); }
