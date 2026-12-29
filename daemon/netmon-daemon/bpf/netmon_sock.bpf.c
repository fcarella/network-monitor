/**
 * @file netmon_sock.bpf.c
 * @brief CO-RE eBPF tracepoint program capturing outbound IPv4/IPv6 TCP lifecycle
 *        transitions (SYN_SENT, ESTABLISHED, CLOSE) with process attribution saved
 *        at connect() time to avoid softirq PID misattribution.
 */
#include "vmlinux.h"
#include <bpf/bpf_helpers.h>
#include <bpf/bpf_tracing.h>

#include "netmon_sock_event.h"

/* Local constants avoiding userspace socket header conflicts with vmlinux.h. */
#define NM_AF_INET          2
#define NM_AF_INET6         10
#define NM_IPPROTO_TCP      6

#define NM_TCP_ESTABLISHED  1
#define NM_TCP_SYN_SENT     2
#define NM_TCP_SYN_RECV     3
#define NM_TCP_FIN_WAIT1    4
#define NM_TCP_FIN_WAIT2    5
#define NM_TCP_CLOSE        7
#define NM_TCP_CLOSE_WAIT   8
#define NM_TCP_LAST_ACK     9
#define NM_TCP_LISTEN       10
#define NM_TCP_CLOSING      11

struct sock_owner {
    __u32 pid;
    char  comm[NETMON_TASK_COMM_LEN];
};

struct {
    __uint(type, BPF_MAP_TYPE_HASH);
    __uint(max_entries, 16384);
    __type(key, __u64);
    __type(value, struct sock_owner);
} inflight_socks SEC(".maps");

struct {
    __uint(type, BPF_MAP_TYPE_RINGBUF);
    __uint(max_entries, 256 * 1024);
} events_ring SEC(".maps");

static __always_inline int is_tracked_close_oldstate(int oldstate)
{
    return oldstate == NM_TCP_ESTABLISHED ||
           oldstate == NM_TCP_SYN_SENT    ||
           oldstate == NM_TCP_FIN_WAIT1   ||
           oldstate == NM_TCP_FIN_WAIT2   ||
           oldstate == NM_TCP_CLOSE_WAIT  ||
           oldstate == NM_TCP_LAST_ACK    ||
           oldstate == NM_TCP_CLOSING;
}

SEC("tracepoint/sock/inet_sock_set_state")
int handle_inet_sock_set_state(struct trace_event_raw_inet_sock_set_state *ctx)
{
    if (ctx->protocol != NM_IPPROTO_TCP) {
        return 0;
    }

    if (ctx->family != NM_AF_INET && ctx->family != NM_AF_INET6) {
        return 0;
    }

    const int oldstate = ctx->oldstate;
    const int newstate = ctx->newstate;
    const __u64 sk_key = (__u64)(unsigned long)ctx->skaddr;

    __u8 evt_type = 0;
    __u32 pid = 0;
    char comm[NETMON_TASK_COMM_LEN] = {};

    if (newstate == NM_TCP_SYN_SENT) {
        /* Process context during connect(): capture exact originating TGID and comm. */
        struct sock_owner owner = {};
        owner.pid = (__u32)(bpf_get_current_pid_tgid() >> 32);
        bpf_get_current_comm(&owner.comm, sizeof(owner.comm));
        bpf_map_update_elem(&inflight_socks, &sk_key, &owner, BPF_ANY);

        /* Ephemeral source port can still be 0 at SYN_SENT; wait for ESTABLISHED to emit a valid key. */
        if (ctx->sport == 0) {
            return 0;
        }

        pid = owner.pid;
        __builtin_memcpy(comm, owner.comm, sizeof(comm));
        evt_type = NETMON_EVT_SYN_SENT;
    } else if (newstate == NM_TCP_ESTABLISHED) {
        /* Skip server-side passive accepts (SYN_RECV -> ESTABLISHED). */
        if (oldstate == NM_TCP_SYN_RECV) {
            return 0;
        }
        struct sock_owner *owner = bpf_map_lookup_elem(&inflight_socks, &sk_key);
        if (owner) {
            pid = owner->pid;
            __builtin_memcpy(comm, owner->comm, sizeof(comm));
        }
        evt_type = NETMON_EVT_ESTABLISHED;
    } else if (newstate == NM_TCP_CLOSE) {
        struct sock_owner *owner = bpf_map_lookup_elem(&inflight_socks, &sk_key);
        if (owner) {
            pid = owner->pid;
            __builtin_memcpy(comm, owner->comm, sizeof(comm));
            bpf_map_delete_elem(&inflight_socks, &sk_key);
        }
        if (!is_tracked_close_oldstate(oldstate)) {
            return 0;
        }
        evt_type = NETMON_EVT_CLOSE;
    } else {
        return 0;
    }

    struct netmon_sock_event *evt = bpf_ringbuf_reserve(&events_ring, sizeof(*evt), 0);
    if (!evt) {
        return 0;
    }

    evt->timestamp_ns = bpf_ktime_get_ns();
    evt->pid = pid;
    evt->family = ctx->family;
    evt->event_type = evt_type;
    evt->reserved = 0;
    evt->sport = ctx->sport;
    evt->dport = ctx->dport;
    __builtin_memset(evt->saddr, 0, sizeof(evt->saddr));
    __builtin_memset(evt->daddr, 0, sizeof(evt->daddr));

    if (ctx->family == NM_AF_INET) {
        __builtin_memcpy(evt->saddr, ctx->saddr, 4);
        __builtin_memcpy(evt->daddr, ctx->daddr, 4);
    } else {
        __builtin_memcpy(evt->saddr, ctx->saddr_v6, 16);
        __builtin_memcpy(evt->daddr, ctx->daddr_v6, 16);
    }

    __builtin_memcpy(evt->comm, comm, sizeof(evt->comm));
    bpf_ringbuf_submit(evt, 0);
    return 0;
}

char LICENSE[] SEC("license") = "GPL";
