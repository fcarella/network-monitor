#!/usr/bin/env bash
set -euo pipefail

# Run from repo root or web/
if [[ -d "web/src" ]]; then
  WEB_DIR="web"
elif [[ -d "src" ]]; then
  WEB_DIR="."
else
  echo "Error: Could not find web/src. Run from repo root or web/." >&2
  exit 1
fi

# 1. Add auto-fade transition styles to netmon.css
CSS_PATH="$WEB_DIR/src/styles/netmon.css"
if ! grep -q "/* === DISPLAY AUTO-FADE ===" "$CSS_PATH"; then
cat <<'EOF' >> "$CSS_PATH"

/* === DISPLAY AUTO-FADE === */
.nm-display-chrome {
  opacity: 1;
  transition: opacity 450ms ease, transform 450ms ease;
}

.nm-display-pill-anchor.nm-display-chrome--idle {
  opacity: 0;
  transform: translateY(6px);
  pointer-events: none;
}

.nm-display-pill-anchor.nm-display-chrome--idle .nm-display-pill {
  pointer-events: none;
}

.nm-display-top-right.nm-display-chrome--idle {
  opacity: 0;
  transform: translateY(-4px);
  pointer-events: none;
}
EOF
  echo "Updated $CSS_PATH"
else
  echo "Display auto-fade styles already present in $CSS_PATH; skipped."
fi

# 2. Wire 4s inactivity fade + hover protection into DisplayPill
python3 - "$WEB_DIR/src/components/TelemetryOverlay.tsx" <<'PY'
import sys

def replace_exact(text: str, old: str, new: str, label: str) -> str:
    if new in text:
        return text
    count = text.count(old)
    if count != 1:
        raise RuntimeError(f"Expected 1 match for {label}, found {count}")
    return text.replace(old, new, 1)

path = sys.argv[1]
with open(path, "r", encoding="utf-8") as f:
    src = f.read()

old_display = """export const DisplayPill: React.FC<DisplayPillProps> = ({
  onToggleMode,
  status,
  activeCount,
  conduitCount,
  totalBytesPerSec,
}) => {
  const [clockText, setClockText] = useState<string>(() => formatAmbientClock(new Date()));
  const [isFullscreen, setIsFullscreen] = useState<boolean>(() => Boolean(document.fullscreenElement));

  const toggleFullscreen = () => {
    if (!document.fullscreenElement && document.documentElement.requestFullscreen) {
      document.documentElement.requestFullscreen().catch(() => {});
    } else if (document.fullscreenElement && document.exitFullscreen) {
      document.exitFullscreen().catch(() => {});
    }
  };

  useEffect(() => {
    const timer = window.setInterval(() => {
      setClockText(formatAmbientClock(new Date()));
    }, 15000);

    const onFsChange = () => setIsFullscreen(Boolean(document.fullscreenElement));
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.target instanceof HTMLInputElement || e.target instanceof HTMLTextAreaElement) return;
      if (e.key === 'f' || e.key === 'F') {
        toggleFullscreen();
      }
    };

    document.addEventListener('fullscreenchange', onFsChange);
    window.addEventListener('keydown', onKeyDown);
    return () => {
      window.clearInterval(timer);
      document.removeEventListener('fullscreenchange', onFsChange);
      window.removeEventListener('keydown', onKeyDown);
    };
  }, []);

  return (
    <>
      <div className="nm-display-top-right">
        <span className="nm-display-clock">{clockText}</span>
        <button
          type="button"
          onClick={toggleFullscreen}
          className="nm-display-fs-btn nm-focus"
          aria-label="Toggle fullscreen (F)"
          title="Toggle fullscreen (F)"
        >
          <FullscreenIcon active={isFullscreen} />
          <span>[F]</span>
        </button>
      </div>

      <div className="nm-display-pill-anchor">
        <aside aria-label="Ambient Telemetry Summary" className="nm-display-pill">"""

new_display = """const DISPLAY_IDLE_FADE_MS = 4000;

export const DisplayPill: React.FC<DisplayPillProps> = ({
  onToggleMode,
  status,
  activeCount,
  conduitCount,
  totalBytesPerSec,
}) => {
  const [clockText, setClockText] = useState<string>(() => formatAmbientClock(new Date()));
  const [isFullscreen, setIsFullscreen] = useState<boolean>(() => Boolean(document.fullscreenElement));
  const [isIdle, setIsIdle] = useState<boolean>(false);
  const isHoveringChromeRef = useRef<boolean>(false);

  const toggleFullscreen = () => {
    if (!document.fullscreenElement && document.documentElement.requestFullscreen) {
      document.documentElement.requestFullscreen().catch(() => {});
    } else if (document.fullscreenElement && document.exitFullscreen) {
      document.exitFullscreen().catch(() => {});
    }
  };

  useEffect(() => {
    const clockTimer = window.setInterval(() => {
      setClockText(formatAmbientClock(new Date()));
    }, 15000);

    let idleTimer = window.setTimeout(() => {
      if (!isHoveringChromeRef.current) setIsIdle(true);
    }, DISPLAY_IDLE_FADE_MS);

    const wakeChrome = () => {
      setIsIdle(false);
      window.clearTimeout(idleTimer);
      idleTimer = window.setTimeout(() => {
        if (!isHoveringChromeRef.current) setIsIdle(true);
      }, DISPLAY_IDLE_FADE_MS);
    };

    const onFsChange = () => setIsFullscreen(Boolean(document.fullscreenElement));
    const onKeyDown = (e: KeyboardEvent) => {
      wakeChrome();
      if (e.target instanceof HTMLInputElement || e.target instanceof HTMLTextAreaElement) return;
      if (e.key === 'f' || e.key === 'F') {
        toggleFullscreen();
      }
    };

    document.addEventListener('fullscreenchange', onFsChange);
    window.addEventListener('pointermove', wakeChrome, { passive: true });
    window.addEventListener('pointerdown', wakeChrome, { passive: true });
    window.addEventListener('wheel', wakeChrome, { passive: true });
    window.addEventListener('touchstart', wakeChrome, { passive: true });
    window.addEventListener('keydown', onKeyDown);

    return () => {
      window.clearInterval(clockTimer);
      window.clearTimeout(idleTimer);
      document.removeEventListener('fullscreenchange', onFsChange);
      window.removeEventListener('pointermove', wakeChrome);
      window.removeEventListener('pointerdown', wakeChrome);
      window.removeEventListener('wheel', wakeChrome);
      window.removeEventListener('touchstart', wakeChrome);
      window.removeEventListener('keydown', onKeyDown);
    };
  }, []);

  const idleClass = isIdle ? ' nm-display-chrome--idle' : '';

  return (
    <>
      <div
        className={`nm-display-top-right nm-display-chrome${idleClass}`}
        onMouseEnter={() => {
          isHoveringChromeRef.current = true;
          setIsIdle(false);
        }}
        onMouseLeave={() => {
          isHoveringChromeRef.current = false;
        }}
      >
        <span className="nm-display-clock">{clockText}</span>
        <button
          type="button"
          onClick={toggleFullscreen}
          className="nm-display-fs-btn nm-focus"
          aria-label="Toggle fullscreen (F)"
          title="Toggle fullscreen (F)"
        >
          <FullscreenIcon active={isFullscreen} />
          <span>[F]</span>
        </button>
      </div>

      <div className={`nm-display-pill-anchor nm-display-chrome${idleClass}`}>
        <aside
          aria-label="Ambient Telemetry Summary"
          className="nm-display-pill"
          onMouseEnter={() => {
            isHoveringChromeRef.current = true;
            setIsIdle(false);
          }}
          onMouseLeave={() => {
            isHoveringChromeRef.current = false;
          }}
        >"""

src = replace_exact(src, old_display, new_display, "DisplayPill auto-fade")
with open(path, "w", encoding="utf-8") as f:
    f.write(src)
print(f"Updated {path}")
PY

(
  cd "$WEB_DIR"
  npm test -- --run
  npm run lint
  npm run build
)