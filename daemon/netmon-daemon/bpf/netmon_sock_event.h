/**
 * @file netmon_sock_event.h
 * @brief Shared POD event ABI emitted by netmon_sock.bpf.c over the BPF ring buffer
 *        and consumed by EbpfMonitor in user space.
 */
#ifndef NETMON_SOCK_EVENT_H
#define NETMON_SOCK_EVENT_H

#ifdef __VMLINUX_H__
typedef __u8  nm_u8;
typedef __u16 nm_u16;
typedef __u32 nm_u32;
typedef __s32 nm_s32;
typedef __u64 nm_u64;
#else
#include <stdint.h>
typedef uint8_t  nm_u8;
typedef uint16_t nm_u16;
typedef uint32_t nm_u32;
typedef int32_t  nm_s32;
typedef uint64_t nm_u64;
#endif

#define NETMON_TASK_COMM_LEN 16

/** Event kinds emitted by the BPF ring buffer. */
enum netmon_sock_event_type {
    NETMON_EVT_SYN_SENT    = 1,
    NETMON_EVT_ESTABLISHED = 2,
    NETMON_EVT_CLOSE       = 3,
};

/** Fixed-size event payload pushed through events_ring (64 bytes, naturally aligned). */
struct netmon_sock_event {
    nm_u64 timestamp_ns;               /* bpf_ktime_get_ns() monotonic timestamp */
    nm_u32 pid;                        /* Originating TGID (0 if unknown / pre-existing socket) */
    nm_u16 family;                     /* 2 = AF_INET, 10 = AF_INET6 */
    nm_u8  event_type;                 /* enum netmon_sock_event_type */
    nm_u8  reserved;                   /* Zero padding */
    nm_u16 sport;                      /* Local TCP port (host byte order) */
    nm_u16 dport;                      /* Remote TCP port (host byte order) */
    nm_u8  saddr[16];                  /* IPv4 in bytes [0..3], or full IPv6 (network byte order) */
    nm_u8  daddr[16];                  /* IPv4 in bytes [0..3], or full IPv6 (network byte order) */
    char   comm[NETMON_TASK_COMM_LEN]; /* Originating task comm (NUL-terminated) */
};

#endif /* NETMON_SOCK_EVENT_H */
