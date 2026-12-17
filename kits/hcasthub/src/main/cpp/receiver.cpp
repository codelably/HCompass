#include <algorithm>
#include <napi/native_api.h>
#include <hilog/log.h>
#include <string>
#include <fstream>
#include <array>
#include <cerrno>
#include <mutex>
#include <cstdio>
#include <cstdlib>
#include <memory>
#include "events.h"
extern "C" {
#include "raop.h"
}
bool SetSurface(uint64_t);
void ReleaseSurface();
void ResetMedia();
int ConfigureVideo(int, int);
void FeedVideo(const uint8_t *, int, uint64_t);
void FeedAudio(int, const uint8_t *, int, uint64_t);
double GetVolumeDb();
void SetVolumeDb(float);
static raop_t *server = nullptr;
static dnssd_t *discovery = nullptr;
static bool publishedAudio = false, publishedVideo = false;

static void Stop() {
    if (publishedAudio)
        dnssd_unregister_raop(discovery);
    if (publishedVideo)
        dnssd_unregister_airplay(discovery);
    publishedVideo = publishedAudio = false;
    if (server) {
        raop_destroy(server);
        server = nullptr;
    }
    if (discovery) {
        dnssd_destroy(discovery);
        discovery = nullptr;
    }
    ReleaseSurface();
}
static std::string Start(uint64_t surface, const std::string &dir, const std::string &name) {

    if (!SetSurface(surface))
        return "无法绑定显示窗口";
    std::array<unsigned char, 6> mac{};
    std::string idFile = dir + "/hcasthub-receiver.id";
    if (!std::ifstream(idFile, std::ios::binary).read((char *)mac.data(), mac.size())) {
        if (!std::ifstream("/dev/urandom", std::ios::binary).read((char *)mac.data(), mac.size()))
            return "生成设备标识失败";
        mac[0] = (mac[0] & 0xfc) | 2;
        if (!std::ofstream(idFile, std::ios::binary).write((char *)mac.data(), mac.size()))
            return "保存设备标识失败";
    }
    char id[18];
    snprintf(id, sizeof(id), "%02X:%02X:%02X:%02X:%02X:%02X", mac[0], mac[1], mac[2], mac[3], mac[4], mac[5]);

    int err = 0;
    discovery = dnssd_init(name.c_str(), name.size(), (const char *)mac.data(), 6, 0, &err);
    if (!discovery || err)
        return "发现服务初始化失败 " + std::to_string(err);
    for (int bit : {0, 4, 27, 42})
        dnssd_set_airplay_features(discovery, bit, 0);
    raop_callbacks_t cb{};
    cb.video_set_codec_and_size = [](void *, video_codec_t c, unsigned short w, unsigned short h,
                                     unsigned short, unsigned short, unsigned short, unsigned short) {
        return c == VIDEO_CODEC_H264 ? ConfigureVideo(w, h) : -1;
    };
    cb.video_process = [](void *, raop_ntp_t *, video_decode_struct *p) {
        FeedVideo(p->data, p->data_len, p->ntp_time_local);
    };
    cb.audio_process = [](void *, raop_ntp_t *, audio_decode_struct *p) {
        FeedAudio(p->ct, p->data, p->data_len, p->ntp_time_local);
    };
    cb.mirror_video_running = [](void *, bool running) {
        if (!running)
            ResetMedia();
        MirrorRunning(running);
    };
    cb.should_disconnect = [](void *) { return ConsumeDisconnect(); };
    cb.conn_reset = [](void *, int) { ResetMedia(); };
    cb.video_reset = [](void *, reset_type_t) { ResetMedia(); };
    cb.video_flush = cb.audio_flush = cb.video_pause = cb.video_resume = cb.conn_feedback = cb.conn_init =
        cb.conn_destroy = [](void *) {};
    cb.audio_set_client_volume = [](void *) { return GetVolumeDb(); };
    cb.audio_set_volume = [](void *, float value) {
        SetVolumeDb(value);
        NotifyVolume(GetVolumeDb());
    };
    cb.on_video_play = [](void *, const char *, float) {};
    cb.on_video_stop = [](void *) {};
    cb.on_video_rate = cb.on_video_scrub = [](void *, float) {};
    cb.on_video_acquire_playback_info = [](void *, playback_info_t *p) { *p = {}; };
    cb.on_video_playlist_remove = [](void *) { return 0.f; };
    cb.get_custom_profile = [](void *, const char **p) { *p = nullptr; };
    ntp_global_init();
    server = raop_init(&cb);
    if (!server)
        return "配对初始化失败";
    raop_set_log_callback(server, [](void *, int, const char *message) {
        OH_LOG_Print(LOG_APP, LOG_WARN, 0xFF00, "HCastHub", "%{private}s", message);
    }, nullptr);
    raop_set_log_level(server, 3);
    if (raop_init2(server, 0, id, (dir + "/hcasthub-receiver.pem").c_str()))
        return "配对初始化失败";
    raop_set_dnssd(server, discovery);
    raop_set_plist(server, "width", 1280);
    raop_set_plist(server, "height", 720);
    raop_set_plist(server, "maxFPS", 30);
    unsigned short port = 0;
    const int started = raop_start_httpd(server, &port);
    if (started < 0 || !port) {
        if (started == -2 && (errno == EACCES || errno == EPERM))
            return "系统拒绝 TCP 监听，请检查固件对应用的网络服务授权";
        return "接收端无法监听 TCP 端口";
    }
    raop_set_port(server, port);
    publishedAudio = dnssd_register_raop(discovery, port) == 0;
    publishedVideo = dnssd_register_airplay(discovery, port) == 0;
    if (!publishedAudio || !publishedVideo)
        return "发现服务发布失败，请检查组播端口与网络权限";
    return {};
}
// 生命周期命令在工作线程执行，媒体数据始终停留在 native 层。
static std::mutex lifecycleMutex;
struct Command {
    napi_async_work work{};
    napi_deferred result{};
    napi_threadsafe_function callback{};
    bool start = false;
    uint64_t surface = 0;
    std::string dir, name, error;
};

static void DetachListener() {
    std::lock_guard guard(sessionMutex);
    if (listener)
        napi_release_threadsafe_function(listener, napi_tsfn_release);
    listener = nullptr;
}

static void Execute(napi_env, void *data) {
    auto &cmd = *static_cast<Command *>(data);
    std::lock_guard guard(lifecycleMutex);
    if (cmd.start) {
        if (server) {
            cmd.error = "接收服务已被占用";
            return;
        }
        {
            std::lock_guard lock(sessionMutex);
            listener = cmd.callback;
            cmd.callback = nullptr;
        }
        cmd.error = Start(cmd.surface, cmd.dir, cmd.name);
        if (cmd.error.empty())
            return;
    }
    Stop();
    MirrorRunning(false);
    DetachListener();
}

static void Complete(napi_env env, napi_status status, void *data) {
    std::unique_ptr<Command> cmd(static_cast<Command *>(data));
    if (cmd->callback)
        napi_release_threadsafe_function(cmd->callback, napi_tsfn_release);
    napi_value value;
    if (status == napi_ok && cmd->error.empty()) {
        napi_get_undefined(env, &value);
        napi_resolve_deferred(env, cmd->result, value);
    } else {
        napi_create_error(env, nullptr, String(env, cmd->error.empty() ? "操作已取消" : cmd->error), &value);
        napi_reject_deferred(env, cmd->result, value);
    }
    napi_delete_async_work(env, cmd->work);
}

static std::string Argument(napi_env env, napi_value value) {
    size_t length = 0;
    if (napi_get_value_string_utf8(env, value, nullptr, 0, &length) != napi_ok)
        return {};
    std::string result(length + 1, 0);
    napi_get_value_string_utf8(env, value, result.data(), result.size(), &length);
    result.resize(length);
    return result;
}

static napi_value Queue(napi_env env, napi_callback_info info, bool start) {
    auto cmd = std::make_unique<Command>();
    cmd->start = start;
    auto label = String(env, "HCastHubSink");
    if (start) {
        size_t count = 4;
        napi_value args[4];
        napi_get_cb_info(env, info, &count, args, nullptr, nullptr);
        if (count != 4) {
            napi_throw_type_error(env, nullptr, "接收参数无效");
            return nullptr;
        }
        cmd->surface = strtoull(Argument(env, args[0]).c_str(), nullptr, 10);
        cmd->dir = Argument(env, args[1]);
        cmd->name = Argument(env, args[2]);
        // RAOP 的 DNS 标签还包含 12 位设备 ID 和一个分隔符。
        if (!cmd->surface || cmd->dir.empty() || cmd->name.empty() || cmd->name.size() > 50 ||
            cmd->name.find('.') != std::string::npos ||
            std::any_of(cmd->name.begin(), cmd->name.end(), [](unsigned char c) { return c < 32 || c == 127; })) {
            napi_throw_range_error(env, nullptr, "Surface 或接收端名称无效");
            return nullptr;
        }
        if (napi_create_threadsafe_function(env, args[3], nullptr, label, 0, 1, nullptr, nullptr, nullptr,
                                            Deliver, &cmd->callback) != napi_ok) {
            napi_throw_error(env, nullptr, "无法创建接收回调");
            return nullptr;
        }
    }
    napi_value promise;
    if (napi_create_promise(env, &cmd->result, &promise) != napi_ok ||
        napi_create_async_work(env, nullptr, label, Execute, Complete, cmd.get(), &cmd->work) != napi_ok ||
        napi_queue_async_work(env, cmd->work) != napi_ok) {
        if (cmd->callback)
            napi_release_threadsafe_function(cmd->callback, napi_tsfn_abort);
        if (cmd->work)
            napi_delete_async_work(env, cmd->work);
        napi_throw_error(env, nullptr, "无法提交接收任务");
        return nullptr;
    }
    cmd.release();
    return promise;
}

static napi_value Disconnect(napi_env env, napi_callback_info info) {
    size_t count = 1;
    napi_value arg, result;
    napi_get_cb_info(env, info, &count, &arg, nullptr, nullptr);
    std::lock_guard guard(sessionMutex);
    bool accepted = count == 1 && !session.empty() && Argument(env, arg) == session;
    if (accepted) {
        pendingDisconnect = true;
        ending = true;
    }
    napi_get_boolean(env, accepted, &result);
    return result;
}

static napi_value Init(napi_env env, napi_value exports) {
    napi_property_descriptor descriptors[] = {
        {"start", nullptr, [](napi_env e, napi_callback_info i) { return Queue(e, i, true); }, nullptr,
         nullptr, nullptr, napi_default, nullptr},
        {"stop", nullptr, [](napi_env e, napi_callback_info i) { return Queue(e, i, false); }, nullptr,
         nullptr, nullptr, napi_default, nullptr},
        {"disconnect", nullptr, Disconnect, nullptr, nullptr, nullptr, napi_default, nullptr}};
    napi_define_properties(env, exports, 3, descriptors);
    return exports;
}
static napi_module module = {1, 0, nullptr, Init, "codelably_hcasthub", nullptr, {0}};
extern "C" __attribute__((constructor)) void Register() { napi_module_register(&module); }
