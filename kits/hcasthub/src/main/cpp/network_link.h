#pragma once
#ifdef __cplusplus
extern "C" {
#endif
#include "upstream/mdnsd/mdnsd.h"
typedef struct mdns_link_s mdns_link_t;
mdns_link_t *link_init(const char *host, uint32_t ipv4, const unsigned char ipv6[16], unsigned index);
int link_start(mdns_link_t *);
void link_stop(mdns_link_t *);
void link_destroy(mdns_link_t *);
void link_set_services(mdns_link_t *, const mdnsd_service_t *, const mdnsd_service_t *);
void link_announce(mdns_link_t *, uint32_t ttl);
void link_goodbye(mdns_link_t *, const mdnsd_service_t *);
#ifdef __cplusplus
}
#endif
