#include <stdint.h>
#include <stdarg.h>
#include <zephyr/kernel.h>
#include <zephyr/sys/byteorder.h>
#include <zephyr/sys/fdtable.h>

extern int zvfs_ioctl(int fd, unsigned long request, va_list args);

uint32_t htonl(uint32_t hostlong)
{
    return sys_cpu_to_be32(hostlong);
}

uint16_t htons(uint16_t hostshort)
{
    return sys_cpu_to_be16(hostshort);
}

uint32_t ntohl(uint32_t netlong)
{
    return sys_be32_to_cpu(netlong);
}

uint16_t ntohs(uint16_t netshort)
{
    return sys_be16_to_cpu(netshort);
}

// The ioctl() QtNetwork calls, mostly FIONREAD for bytesAvailable().
//
// It holds the descriptor's lock, which zvfs_ioctl() does not take (Zephyr
// v4.5.0, lib/os/zvfs/zvfs_fdtable.c). For a socket, FIONREAD counts the
// bytes by moving each packet of the receive queue from its head to its tail
// and back (zsock_recv_stream_immediate() in sockets_inet.c). The network
// RX thread appends packets to the same queue in zsock_received_cb(), with
// this lock held. Without the lock, a packet that arrives during the count
// ends up between packets that were already queued: the stream is
// reordered. On two CPUs, a TCP echo of 256 KiB over loopback came back with
// one segment out of place in most runs (tools/check-qemu-network.sh).
// Zephyr's own zsock_ioctl() takes the lock; its POSIX ioctl() does not.
// Zephyr v4.5.0, v4.5.1 and its main of 2026-12-27 need this lock (older
// releases were not checked). Once zvfs_ioctl() takes the lock itself, it is
// taken twice here, which k_mutex allows.
int ioctl(int fd, unsigned long request, ...)
{
    const struct fd_op_vtable *vtable;
    struct k_mutex *lock = NULL;
    // Sets lock only for a valid descriptor; zvfs_ioctl() reports a bad one.
    (void)zvfs_get_fd_obj_and_vtable(fd, &vtable, &lock);
    va_list ap;
    va_start(ap, request);
    // k_mutex is recursive, so a backend that takes the lock itself still works.
    if (lock)
        (void)k_mutex_lock(lock, K_FOREVER);
    const int ret = zvfs_ioctl(fd, request, ap);
    if (lock)
        (void)k_mutex_unlock(lock);
    va_end(ap);
    return ret;
}
