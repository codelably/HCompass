// 按接口索引维护发现服务，每个局域网只公告自己的可达地址。
#include "network_link.h"
#include <arpa/inet.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <hilog/log.h>
#include <algorithm>
#include <array>
#include <chrono>
#include <condition_variable>
#include <cstring>
#include <map>
#include <mutex>
#include <string>
#include <thread>

struct Address {
    uint32_t v4 = 0;
    std::array<unsigned char, 16> v6{};
    bool operator==(const Address &other) const { return v4 == other.v4 && v6 == other.v6; }
};

struct Link {
    Address address;
    mdns_link_t *socket;
};

struct mdnsd_s {
    std::string host;
    mdnsd_service_t airplay{}, raop{};
    std::mutex mutex;
    std::condition_variable wake;
    std::thread watcher;
    bool running = false;
    std::map<unsigned, Link> links;
};

static bool ReadInterfaces(std::map<unsigned, Address> &result) {
    ifaddrs *list = nullptr;
    if (getifaddrs(&list) != 0)
        return false;
    for (auto *it = list; it; it = it->ifa_next) {
        constexpr unsigned required = IFF_UP | IFF_RUNNING | IFF_MULTICAST;
        if (!it->ifa_addr || (it->ifa_flags & required) != required ||
            (it->ifa_flags & (IFF_LOOPBACK | IFF_POINTOPOINT)))
            continue;
        unsigned index = if_nametoindex(it->ifa_name);
        if (!index)
            continue;
        if (it->ifa_addr->sa_family == AF_INET) {
            uint32_t ip = reinterpret_cast<sockaddr_in *>(it->ifa_addr)->sin_addr.s_addr;
            if (!ip || IN_MULTICAST(ntohl(ip)) || (ntohl(ip) >> 24) == 127)
                continue;
            auto &v4 = result[index].v4;
            if (!v4 || ntohl(ip) < ntohl(v4))
                v4 = ip;
        } else if (it->ifa_addr->sa_family == AF_INET6) {
            auto &ip = reinterpret_cast<sockaddr_in6 *>(it->ifa_addr)->sin6_addr;
            if (!IN6_IS_ADDR_LINKLOCAL(&ip))
                continue;
            auto &v6 = result[index].v6;
            if (v6[0] == 0 || std::memcmp(&ip, v6.data(), 16) < 0)
                std::memcpy(v6.data(), &ip, 16);
        }
    }
    freeifaddrs(list);
    return true;
}

void OnNetworksChanged(bool available);

static bool Refresh(mdnsd_t *m) {
    std::map<unsigned, Address> addresses;
    if (!ReadInterfaces(addresses))
        return false;
    const bool hadLinks = !m->links.empty();
    for (auto it = m->links.begin(); it != m->links.end();) {
        auto found = addresses.find(it->first);
        if (found != addresses.end() && found->second == it->second.address) {
            addresses.erase(found);
            ++it;
        } else {
            link_announce(it->second.socket, 0);
            link_destroy(it->second.socket);
            it = m->links.erase(it);
        }
    }
    for (const auto &[index, addr] : addresses) {
        auto *link = link_init(m->host.c_str(), addr.v4, addr.v6.data(), index);
        if (!link)
            continue;
        link_set_services(link, &m->airplay, &m->raop);
        if (link_start(link) != 0) {
            link_destroy(link);
            continue;
        }
        m->links.emplace(index, Link{addr, link});
        link_announce(link, MDNSD_TTL_SERVICE);
        OH_LOG_Print(LOG_APP, LOG_INFO, 0, "HCastHubLAN", "Published on interface %{public}u", index);
    }
    if (hadLinks != !m->links.empty())
        OnNetworksChanged(!m->links.empty());
    return true;
}

extern "C" mdnsd_t *mdnsd_init(const char *host) {
    auto *m = new (std::nothrow) mdnsd_t;
    if (m)
        m->host = host;
    return m;
}

extern "C" int mdnsd_start(mdnsd_t *m) {
    std::lock_guard guard(m->mutex);
    if (m->running)
        return 0;
    if (!Refresh(m))
        return -1;
    m->running = true;
    m->watcher = std::thread([m] {
        std::unique_lock lock(m->mutex);
        while (!m->wake.wait_for(lock, std::chrono::seconds(2), [m] { return !m->running; }))
            Refresh(m);
    });
    return 0;
}

extern "C" void mdnsd_stop(mdnsd_t *m) {
    {
        std::lock_guard guard(m->mutex);
        m->running = false;
    }
    m->wake.notify_one();
    if (m->watcher.joinable())
        m->watcher.join();
    for (auto &[index, link] : m->links)
        link_destroy(link.socket);
    m->links.clear();
}

extern "C" void mdnsd_destroy(mdnsd_t *m) {
    if (m) {
        mdnsd_stop(m);
        delete m;
    }
}

extern "C" void mdnsd_set_services(mdnsd_t *m, const mdnsd_service_t *airplay, const mdnsd_service_t *raop) {
    std::lock_guard guard(m->mutex);
    m->airplay = airplay ? *airplay : mdnsd_service_t{};
    m->raop = raop ? *raop : mdnsd_service_t{};
    for (auto &[index, link] : m->links)
        link_set_services(link.socket, &m->airplay, &m->raop);
}

extern "C" void mdnsd_announce(mdnsd_t *m, uint32_t ttl) {
    std::lock_guard guard(m->mutex);
    for (auto &[index, link] : m->links)
        link_announce(link.socket, ttl);
}

extern "C" void mdnsd_goodbye(mdnsd_t *m, const mdnsd_service_t *service) {
    std::lock_guard guard(m->mutex);
    for (auto &[index, link] : m->links)
        link_goodbye(link.socket, service);
}
