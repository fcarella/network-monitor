/**
 * @file EbpfMonitor.h
 * @brief RAII libbpf CO-RE monitor consuming TCP lifecycle transitions from
 *        @c tracepoint/sock/inet_sock_set_state via @c bpf_ring_buffer and @c QSocketNotifier.
 */
#pragma once

#include <QObject>
#include <QSocketNotifier>
#include <QString>
#include <memory>
#include <optional>

struct netmon_sock_bpf;
struct netmon_sock_event;
struct ring_buffer;

/** @brief Lifecycle event kind emitted by the kernel BPF tracepoint. */
enum class EbpfEventType {
    SynSent,
    Established,
    Close,
};

/**
 * @brief Normalized outbound public TCP lifecycle event produced by @c EbpfMonitor.
 */
struct EbpfSocketEvent {
    quint64 timestampNs{0};
    qint64 pid{-1};
    EbpfEventType type{EbpfEventType::SynSent};
    QString localIp;
    quint16 localPort{0};
    QString remoteIp;
    quint16 remotePort{0};
    QString comm;
    QString state;

    /**
     * @brief Canonical connection identifier matching @c HostConnection::key().
     *        IPv6 literals are bracketed (@c [ip]:port).
     */
    [[nodiscard]] QString key() const;
};

/**
 * @brief Loads and attaches the @c netmon_sock CO-RE BPF skeleton and emits
 *        public outbound TCP lifecycle events onto the owning Qt event-loop thread.
 */
class EbpfMonitor : public QObject
{
    Q_OBJECT

public:
    explicit EbpfMonitor(QObject *parent = nullptr);
    ~EbpfMonitor() override;

    EbpfMonitor(const EbpfMonitor &) = delete;
    EbpfMonitor &operator=(const EbpfMonitor &) = delete;
    EbpfMonitor(EbpfMonitor &&) = delete;
    EbpfMonitor &operator=(EbpfMonitor &&) = delete;

    /**
     * @brief Opens, loads, and attaches the BPF program and ring-buffer notifier.
     * @return True if eBPF monitoring is active; false on missing privileges/kernel support.
     */
    bool start();

    /** @brief Disables the notifier and releases the ring buffer and BPF skeleton. */
    void stop();

    /** @brief Returns true when the BPF program and ring buffer are attached and running. */
    [[nodiscard]] bool isRunning() const { return m_running; }

    /** @brief Returns a human-readable reason if the most recent @c start() failed. */
    [[nodiscard]] QString lastError() const { return m_lastError; }

    /**
     * @brief Validates and converts a raw ring-buffer event into an @c EbpfSocketEvent.
     * @return Populated event for publicly routable TCP endpoints, or @c std::nullopt if filtered/invalid.
     */
    [[nodiscard]] static std::optional<EbpfSocketEvent> parseRawEvent(const netmon_sock_event &raw);

signals:
    void socketEventDetected(const EbpfSocketEvent &event);

private slots:
    void onRingBufferReadable();

private:
    struct SkelDeleter {
        void operator()(netmon_sock_bpf *skel) const noexcept;
    };
    struct RingBufDeleter {
        void operator()(ring_buffer *rb) const noexcept;
    };

    static int handleRingEvent(void *ctx, void *data, size_t size);

    // Declared in destruction-safe order: m_notifier -> m_ringBuf -> m_skel.
    std::unique_ptr<netmon_sock_bpf, SkelDeleter> m_skel;
    std::unique_ptr<ring_buffer, RingBufDeleter> m_ringBuf;
    std::unique_ptr<QSocketNotifier> m_notifier;
    bool m_running{false};
    QString m_lastError;
};
