#pragma once
#include <napi/native_api.h>
#include <memory>
#include <mutex>
#include <string>

// 锁内排队，保证来自网络、视频和音频线程的会话事件顺序一致。
struct SinkEvent {
    std::string type, session;
    double first, second;
};
static std::mutex sessionMutex;
static napi_threadsafe_function listener = nullptr;
static uint64_t serial = 0;
static std::string session;
static bool playing = false, ending = false, pendingDisconnect = false;

static napi_value String(napi_env env, const std::string &s) {
    napi_value value;
    napi_create_string_utf8(env, s.data(), s.size(), &value);
    return value;
}

static void Deliver(napi_env env, napi_value callback, void *, void *data) {
    std::unique_ptr<SinkEvent> event(static_cast<SinkEvent *>(data));
    if (!env || !callback)
        return;
    napi_value receiver, args[4] = {String(env, event->type), String(env, event->session)};
    napi_get_undefined(env, &receiver);
    napi_create_double(env, event->first, &args[2]);
    napi_create_double(env, event->second, &args[3]);
    napi_call_function(env, receiver, callback, 4, args, nullptr);
}

static void SendLocked(const char *type, double first = 0, double second = 0) {
    if (!listener)
        return;
    auto event = std::make_unique<SinkEvent>(SinkEvent{type, session, first, second});
    if (napi_call_threadsafe_function(listener, event.get(), napi_tsfn_nonblocking) == napi_ok)
        event.release();
}

void OnNetworksChanged(bool available) {
    std::lock_guard guard(sessionMutex);
    SendLocked("network", available ? 1 : 0);
}

static void MirrorRunning(bool running) {
    std::lock_guard guard(sessionMutex);
    if (running && session.empty()) {
        session = std::to_string(++serial);
        playing = ending = pendingDisconnect = false;
        SendLocked("connecting");
    } else if (!running && !session.empty()) {
        SendLocked("disconnected", ending ? 1 : 0);
        session.clear();
        pendingDisconnect = false;
    }
}

void OnFirstOutput() {
    std::lock_guard guard(sessionMutex);
    if (!session.empty() && !playing) {
        playing = true;
        SendLocked("playing");
    }
}
void OnSize(int w, int h) {
    std::lock_guard guard(sessionMutex);
    if (!session.empty())
        SendLocked("size", w, h);
}
void OnCodecError(bool video, int error) {
    std::lock_guard guard(sessionMutex);
    if (!session.empty())
        SendLocked(video ? "videoError" : "audioError", error);
}
static void NotifyVolume(double db) {
    std::lock_guard guard(sessionMutex);
    if (!session.empty())
        SendLocked("volume", db);
}
static bool ConsumeDisconnect() {
    std::lock_guard guard(sessionMutex);
    bool requested = pendingDisconnect;
    pendingDisconnect = false;
    return requested && !session.empty();
}
