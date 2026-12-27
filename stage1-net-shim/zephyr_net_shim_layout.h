// The struct layouts that zephyr_net_shim.h promises, in one place.
//
// Qt is compiled in Stage 1 against zephyr_net_shim.h, then linked in Stage 2
// against Zephyr's real socket code.  The two must agree on every struct that
// crosses the boundary, so the same lists are checked on both sides:
//   - Stage 1: zephyr_net_shim.h checks its own structs (every Qt compile that
//     includes a socket header);
//   - Stage 2: src/qzephyr_network_abi_check.cpp checks
//     Zephyr's structs, with the application's Kconfig (CONFIG_QT_NETWORK).
// The values are Zephyr v4.5.0's, with CONFIG_NET_IPV4=y and
// CONFIG_NET_IPV6=y, for the two ABIs the build scripts use the shim on:
// aarch64 (LP64: 8-byte pointers, long and size_t) and 32-bit ARM (AAPCS,
// ILP32).  ZNS_ABI(lp64, ilp32) picks one; only the structs with pointers
// or size_t in them differ.  The 32-bit values were printed by a Zephyr
// application with these lists on mps2/an385 (Cortex-M3) and on the
// Cortex-M7 of tools/qemu-m7 (2026-12-27).
//
// Each entry is X(expression, value).

#ifndef ZEPHYR_NET_SHIM_LAYOUT_H
#define ZEPHYR_NET_SHIM_LAYOUT_H

#if defined(__aarch64__) && defined(__LP64__)
#define ZNS_ABI(lp64, ilp32) (lp64)
#elif defined(__arm__) && defined(__ARM_EABI__) && __SIZEOF_POINTER__ == 4
#define ZNS_ABI(lp64, ilp32) (ilp32)
#else
#error "zephyr_net_shim_layout.h has layouts for aarch64 and 32-bit ARM (AAPCS) only"
#endif

// Must be equal on both sides.
#define ZNS_LAYOUT_EXACT(X) \
    X(sizeof(struct in_addr), 4) \
    X(sizeof(struct in6_addr), 16) \
    X(sizeof(struct sockaddr_in), 8) \
    X(sizeof(struct sockaddr_in6), 24) \
    X(sizeof(struct iovec), ZNS_ABI(16, 8)) \
    X(sizeof(struct msghdr), ZNS_ABI(56, 28)) \
    X(sizeof(struct cmsghdr), 16) \
    X(sizeof(struct linger), 8) \
    X(sizeof(struct ip_mreq), 8) \
    X(sizeof(struct ip_mreqn), 12) \
    X(sizeof(struct ipv6_mreq), 20) \
    X(sizeof(struct in_pktinfo), 12) \
    X(offsetof(struct sockaddr_in, sin_port), 2) \
    X(offsetof(struct sockaddr_in, sin_addr), 4) \
    X(offsetof(struct sockaddr_in6, sin6_port), 2) \
    X(offsetof(struct sockaddr_in6, sin6_addr), 4) \
    X(offsetof(struct sockaddr_in6, sin6_scope_id), 20) \
    X(offsetof(struct msghdr, msg_name), 0) \
    X(offsetof(struct msghdr, msg_namelen), ZNS_ABI(8, 4)) \
    X(offsetof(struct msghdr, msg_iov), ZNS_ABI(16, 8)) \
    X(offsetof(struct msghdr, msg_iovlen), ZNS_ABI(24, 12)) \
    X(offsetof(struct msghdr, msg_control), ZNS_ABI(32, 16)) \
    X(offsetof(struct msghdr, msg_controllen), ZNS_ABI(40, 20)) \
    X(offsetof(struct msghdr, msg_flags), ZNS_ABI(48, 24)) \
    X(offsetof(struct cmsghdr, cmsg_level), 4) \
    X(offsetof(struct cmsghdr, cmsg_type), 8) \
    X(offsetof(struct addrinfo, ai_next), 0) \
    X(offsetof(struct addrinfo, ai_flags), ZNS_ABI(8, 4)) \
    X(offsetof(struct addrinfo, ai_family), ZNS_ABI(12, 8)) \
    X(offsetof(struct addrinfo, ai_socktype), ZNS_ABI(16, 12)) \
    X(offsetof(struct addrinfo, ai_protocol), ZNS_ABI(20, 16)) \
    X(offsetof(struct addrinfo, ai_addrlen), ZNS_ABI(28, 24)) \
    X(offsetof(struct addrinfo, ai_addr), ZNS_ABI(32, 28)) \
    X(offsetof(struct addrinfo, ai_canonname), ZNS_ABI(40, 32)) \
    X(offsetof(struct ip_mreqn, imr_ifindex), 8) \
    X(offsetof(struct in_pktinfo, ipi_addr), 8) \
    X(__alignof__(struct cmsghdr), ZNS_ABI(16, 8)) \
    X(__alignof__(struct in6_addr), 4) \
    X(__alignof__(struct msghdr), ZNS_ABI(8, 4))

// Qt's generic socket addresses are buffers that Zephyr writes into.  In
// Zephyr their size follows the configuration (8 bytes with IPv4 only, 24
// with IPv6, more with CONFIG_NET_NATIVE_OFFLOADED_SOCKETS), so Stage 2 only
// requires that Zephyr's fit in Qt's: value is the shim's, and Stage 2 checks
// expression <= value.  Stage 1 checks expression == value.
#define ZNS_LAYOUT_AT_MOST(X) \
    X(sizeof(struct sockaddr), 24) \
    X(sizeof(struct sockaddr_storage), 24) \
    X(sizeof(struct sockaddr_un), 24) \
    X(__alignof__(struct sockaddr), 4) \
    X(__alignof__(struct sockaddr_storage), 4)

#endif
