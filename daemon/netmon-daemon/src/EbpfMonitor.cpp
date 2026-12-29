/**
 * @file EbpfMonitor.cpp
 * @brief Implementation of EbpfMonitor using libbpf CO-RE skeleton and QSocketNotifier.
 */
#include "EbpfMonitor.h"

#include <QDebug>
#include <QHostAddress>
#include <QtEndian>

#include <bpf/libbpf.h>
#include <cerrno>
#include <cstring>
#include <sys/socket.h>

#include "ConnectionMonitor.h"
#include "netmon_sock.skel.h"
#include "netmon_sock_event.h"

QString EbpfSocketEvent::key() const
{
    const QString fmtLocal = localIp.contains(QLatin1Char(':'))
        ? QStringLiteral("[%1]").arg(localIp)
        : localIp;
    const QString fmtRemote = remoteIp.contains(QLatin1Char(':'))
        ? QStringLiteral("[%1]").arg(remoteIp)
        : remoteIp;

    return QStringLiteral("%1:%2->%3:%4")
        .arg(fmtLocal)
        .arg(localPort)
        .arg(fmtRemote)
        .arg(remotePort);
}

void EbpfMonitor::SkelDeleter::operator()(netmon_sock_bpf *skel) const noexcept
{
    if (skel) {
        netmon_sock_bpf__destroy(skel);
    }
}

void EbpfMonitor::RingBufDeleter::operator()(ring_buffer *rb) const noexcept
{
    if (rb) {
        ring_buffer__free(rb);
    }
}

EbpfMonitor::EbpfMonitor(QObject *parent)
    : QObject(parent)
{
}

EbpfMonitor::~EbpfMonitor()
{
    stop();
}

std::optional<EbpfSocketEvent> EbpfMonitor::parseRawEvent(const netmon_sock_event &raw)
{
    if (raw.family != AF_INET && raw.family != AF_INET6) {
        return std::nullopt;
    }

    EbpfEventType evtType;
    QString stateLabel;
    switch (raw.event_type) {
    case NETMON_EVT_SYN_SENT:
        evtType = EbpfEventType::SynSent;
        stateLabel = QStringLiteral("SYN_SENT");
        break;
    case NETMON_EVT_ESTABLISHED:
        evtType = EbpfEventType::Established;
        stateLabel = QStringLiteral("ESTABLISHED");
        break;
    case NETMON_EVT_CLOSE:
        evtType = EbpfEventType::Close;
        stateLabel = QStringLiteral("CLOSE");
        break;
    default:
        return std::nullopt;
    }

    QHostAddress localAddr;
    QHostAddress remoteAddr;
    if (raw.family == AF_INET) {
        quint32 saddrNet = 0;
        quint32 daddrNet = 0;
        std::memcpy(&saddrNet, raw.saddr, sizeof(saddrNet));
        std::memcpy(&daddrNet, raw.daddr, sizeof(daddrNet));
        localAddr = QHostAddress(qFromBigEndian(saddrNet));
        remoteAddr = QHostAddress(qFromBigEndian(daddrNet));
    } else {
        Q_IPV6ADDR s6{};
        Q_IPV6ADDR d6{};
        std::memcpy(s6.c, raw.saddr, sizeof(s6.c));
        std::memcpy(d6.c, raw.daddr, sizeof(d6.c));
        localAddr = QHostAddress(s6);
        remoteAddr = QHostAddress(d6);
    }

    localAddr = ConnectionMonitor::normalizeAddress(localAddr);
    remoteAddr = ConnectionMonitor::normalizeAddress(remoteAddr);

    if (!ConnectionMonitor::isPublicRoutable(remoteAddr)) {
        return std::nullopt;
    }

    EbpfSocketEvent out;
    out.timestampNs = raw.timestamp_ns;
    out.pid = (raw.pid > 0) ? static_cast<qint64>(raw.pid) : -1;
    out.type = evtType;
    out.localIp = localAddr.toString();
    out.localPort = raw.sport;
    out.remoteIp = remoteAddr.toString();
    out.remotePort = raw.dport;
    out.state = stateLabel;

    const size_t commLen = ::strnlen(raw.comm, NETMON_TASK_COMM_LEN);
    if (commLen > 0) {
        out.comm = QString::fromUtf8(raw.comm, static_cast<qsizetype>(commLen)).trimmed();
    }

    return out;
}

int EbpfMonitor::handleRingEvent(void *ctx, void *data, size_t size)
{
    if (!ctx || !data || size < sizeof(netmon_sock_event)) {
        return 0;
    }

    auto *self = static_cast<EbpfMonitor *>(ctx);
    netmon_sock_event raw{};
    std::memcpy(&raw, data, sizeof(raw));

    if (auto parsed = parseRawEvent(raw)) {
        emit self->socketEventDetected(*parsed);
    }
    return 0;
}

bool EbpfMonitor::start()
{
    if (m_running) {
        return true;
    }
    m_lastError.clear();

    m_skel.reset(netmon_sock_bpf__open_and_load());
    if (!m_skel) {
        const int err = errno;
        m_lastError = QStringLiteral("netmon_sock_bpf__open_and_load failed: %1")
                          .arg(QString::fromLocal8Bit(std::strerror(err)));
        qWarning() << "EbpfMonitor disabled:" << m_lastError;
        return false;
    }

    const int attachErr = netmon_sock_bpf__attach(m_skel.get());
    if (attachErr != 0) {
        m_lastError = QStringLiteral("netmon_sock_bpf__attach failed: %1")
                          .arg(QString::fromLocal8Bit(std::strerror(-attachErr)));
        qWarning() << "EbpfMonitor disabled:" << m_lastError;
        m_skel.reset();
        return false;
    }

    const int ringFd = bpf_map__fd(m_skel->maps.events_ring);
    if (ringFd < 0) {
        m_lastError = QStringLiteral("Invalid events_ring BPF map descriptor");
        qWarning() << "EbpfMonitor disabled:" << m_lastError;
        m_skel.reset();
        return false;
    }

    m_ringBuf.reset(ring_buffer__new(ringFd, &EbpfMonitor::handleRingEvent, this, nullptr));
    if (!m_ringBuf) {
        const int err = errno;
        m_lastError = QStringLiteral("ring_buffer__new failed: %1")
                          .arg(QString::fromLocal8Bit(std::strerror(err)));
        qWarning() << "EbpfMonitor disabled:" << m_lastError;
        m_skel.reset();
        return false;
    }

    const int epollFd = ring_buffer__epoll_fd(m_ringBuf.get());
    if (epollFd < 0) {
        m_lastError = QStringLiteral("ring_buffer__epoll_fd failed");
        qWarning() << "EbpfMonitor disabled:" << m_lastError;
        m_ringBuf.reset();
        m_skel.reset();
        return false;
    }

    m_notifier = std::make_unique<QSocketNotifier>(epollFd, QSocketNotifier::Read, this);
    connect(m_notifier.get(), &QSocketNotifier::activated,
            this, &EbpfMonitor::onRingBufferReadable);

    m_running = true;
    qInfo() << "EbpfMonitor attached to tracepoint/sock/inet_sock_set_state (ringbuf active)";
    return true;
}

void EbpfMonitor::stop()
{
    m_running = false;
    if (m_notifier) {
        m_notifier->setEnabled(false);
        m_notifier.reset();
    }
    m_ringBuf.reset();
    m_skel.reset();
}

void EbpfMonitor::onRingBufferReadable()
{
    if (!m_ringBuf || !m_running) {
        return;
    }

    const int err = ring_buffer__consume(m_ringBuf.get());
    if (err < 0 && err != -EINTR) {
        qWarning() << "EbpfMonitor ring_buffer__consume error:" << err;
    }
}
