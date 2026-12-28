#include <launch.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <netinet/in.h>
#include <stdbool.h>

static inline const unsigned char * _Nonnull host_bytes(const struct sockaddr * _Nonnull addr) {
    if (addr->sa_family == AF_INET)
        return (const unsigned char *)&((const struct sockaddr_in *)addr)->sin_addr;
    return (const unsigned char *)&((const struct sockaddr_in6 *)addr)->sin6_addr;
}

// Accept addresses on an attached broadcast subnet, plus loopback for the local check.
static inline bool same_network(struct sockaddr_storage peer) {
    struct ifaddrs *list = NULL;
    if ((peer.ss_family != AF_INET && peer.ss_family != AF_INET6) ||
        getifaddrs(&list) != 0) return false;
    const unsigned char *remote = host_bytes((struct sockaddr *)&peer);
    bool ok = false;
    const int bytes = peer.ss_family == AF_INET ? 4 : 16;
    for (struct ifaddrs *i = list; i && !ok; i = i->ifa_next) {
        if (!i->ifa_addr || !i->ifa_netmask || i->ifa_addr->sa_family != peer.ss_family ||
            !(i->ifa_flags & IFF_UP) || !(i->ifa_flags & (IFF_BROADCAST | IFF_LOOPBACK))) continue;
        const unsigned char *ip = host_bytes(i->ifa_addr);
        const unsigned char *mask = host_bytes(i->ifa_netmask);
        unsigned char different = 0, any = 0;
        for (int j = 0; j < bytes; j++) {
            different |= (ip[j] ^ remote[j]) & mask[j];
            any |= mask[j];
        }
        ok = any && !different;
    }
    freeifaddrs(list);
    return ok;
}

static inline int * _Nullable take_sockets(const char * _Nonnull name, size_t * _Nonnull count) {
    int *sockets = NULL;
    return launch_activate_socket(name, &sockets, count) == 0 ? sockets : NULL;
}

bool start_tls(void);
int handshake_status(void);
int handshake_phase(void);
void * _Nullable open_tls(int fd);
void close_tls(void * _Nonnull s);
int read_tls(void * _Nonnull s, void * _Nonnull data, int length);
bool write_tls(void * _Nonnull s, const void * _Nonnull data, int length);
