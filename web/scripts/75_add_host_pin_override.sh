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

# 1. Add host popover styles to netmon.css
CSS_PATH="$WEB_DIR/src/styles/netmon.css"
if ! grep -q "/* === HOST PIN OVERRIDE ===" "$CSS_PATH"; then
cat <<'EOF' >> "$CSS_PATH"

/* === HOST PIN OVERRIDE === */
.nm-host-anchor {
  position: relative;
  min-width: 0;
}

.nm-host-btn {
  appearance: none;
  border: 1px solid transparent;
  background: transparent;
  border-radius: var(--nm-r-sm);
  padding: 2px 6px;
  display: inline-flex;
  align-items: center;
  gap: var(--nm-xs);
  min-width: 0;
  max-width: 100%;
  cursor: pointer;
  transition: background-color var(--nm-ease-state), border-color var(--nm-ease-state);
}

.nm-host-btn:hover {
  background-color: var(--nm-surface-high);
  border-color: var(--nm-border-primary);
}

.nm-host-btn--pinned {
  border-color: rgba(56, 189, 248, 0.32);
  background-color: rgba(0, 53, 74, 0.35);
}

.nm-host-pin-tag {
  padding: 0 4px;
  border-radius: var(--nm-r-xs);
  background-color: var(--nm-primary-container);
  color: var(--nm-on-primary-container);
  font-family: var(--nm-font-mono);
  font-size: 10px;
  font-weight: 600;
  flex-shrink: 0;
}

.nm-host-popover {
  position: absolute;
  top: calc(100% + 6px);
  left: 0;
  z-index: 40;
  width: 340px;
  max-width: calc(100vw - 32px);
  padding: var(--nm-md);
  border-radius: var(--nm-r-md);
  background-color: var(--nm-surface-container);
  border: 1px solid var(--nm-border-strong);
  box-shadow: 0 12px 32px rgba(0, 0, 0, 0.65);
  display: flex;
  flex-direction: column;
  gap: var(--nm-sm);
}

.nm-host-presets {
  display: flex;
  align-items: center;
  gap: 5px;
  flex-wrap: wrap;
}

.nm-host-form-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: var(--nm-xs);
}

.nm-host-field {
  display: flex;
  flex-direction: column;
  gap: 2px;
}

.nm-host-input {
  width: 100%;
  padding: 4px 7px;
  border-radius: var(--nm-r-xs);
  background-color: var(--nm-surface-low);
  border: 1px solid var(--nm-border-primary);
  color: var(--nm-on-surface);
  font-family: var(--nm-font-mono);
  font-size: 11px;
}

.nm-host-input:focus {
  outline: none;
  border-color: var(--nm-primary);
}
EOF
  echo "Updated $CSS_PATH"
else
  echo "Host pin styles already present in $CSS_PATH; skipped."
fi

# 2. Patch useNetworkTelemetry.ts, TelemetryOverlay.tsx, and App.tsx
python3 - \
  "$WEB_DIR/src/hooks/useNetworkTelemetry.ts" \
  "$WEB_DIR/src/components/TelemetryOverlay.tsx" \
  "$WEB_DIR/src/App.tsx" <<'PY'
import sys

def replace_exact(text: str, old: str, new: str, label: str) -> str:
    if new in text:
        return text
    count = text.count(old)
    if count != 1:
        raise RuntimeError(f"Expected 1 match for {label}, found {count}")
    return text.replace(old, new, 1)

hook_path, ov_path, app_path = sys.argv[1], sys.argv[2], sys.argv[3]

# --- 1. Patch useNetworkTelemetry.ts ---
with open(hook_path, "r", encoding="utf-8") as f:
    hook = f.read()

hook = replace_exact(
    hook,
    "export interface HostLocationInfo {\n"
    "  lat: number;\n"
    "  lng: number;\n"
    "  city?: string;\n"
    "  country?: string;\n"
    "  publicIp?: string;\n"
    "  isValid: boolean;\n"
    "}",
    "export interface HostPinOverride {\n"
    "  lat: number;\n"
    "  lng: number;\n"
    "  city?: string;\n"
    "  country?: string;\n"
    "}\n\n"
    "export interface HostLocationInfo {\n"
    "  lat: number;\n"
    "  lng: number;\n"
    "  city?: string;\n"
    "  country?: string;\n"
    "  publicIp?: string;\n"
    "  isValid: boolean;\n"
    "  isPinned?: boolean;\n"
    "  exitCity?: string;\n"
    "  exitCountry?: string;\n"
    "}\n\n"
    "const HOST_OVERRIDE_STORAGE_KEY = 'netmon.hostOverride';\n\n"
    "function readInitialHostOverride(): HostPinOverride | null {\n"
    "  const params = new URLSearchParams(window.location.search);\n"
    "  const qLat = Number(params.get('hostLat'));\n"
    "  const qLng = Number(params.get('hostLng'));\n"
    "  if (\n"
    "    params.has('hostLat') &&\n"
    "    params.has('hostLng') &&\n"
    "    Number.isFinite(qLat) &&\n"
    "    Number.isFinite(qLng) &&\n"
    "    qLat >= -90 && qLat <= 90 &&\n"
    "    qLng >= -180 && qLng <= 180 &&\n"
    "    (qLat !== 0 || qLng !== 0)\n"
    "  ) {\n"
    "    return {\n"
    "      lat: qLat,\n"
    "      lng: qLng,\n"
    "      city: params.get('hostCity') || undefined,\n"
    "      country: params.get('hostCountry') || undefined,\n"
    "    };\n"
    "  }\n"
    "  try {\n"
    "    const raw = window.localStorage.getItem(HOST_OVERRIDE_STORAGE_KEY);\n"
    "    if (!raw) return null;\n"
    "    const parsed = JSON.parse(raw) as Partial<HostPinOverride>;\n"
    "    if (\n"
    "      typeof parsed.lat === 'number' && Number.isFinite(parsed.lat) &&\n"
    "      typeof parsed.lng === 'number' && Number.isFinite(parsed.lng) &&\n"
    "      parsed.lat >= -90 && parsed.lat <= 90 &&\n"
    "      parsed.lng >= -180 && parsed.lng <= 180 &&\n"
    "      (parsed.lat !== 0 || parsed.lng !== 0)\n"
    "    ) {\n"
    "      return {\n"
    "        lat: parsed.lat,\n"
    "        lng: parsed.lng,\n"
    "        city: typeof parsed.city === 'string' ? parsed.city : undefined,\n"
    "        country: typeof parsed.country === 'string' ? parsed.country : undefined,\n"
    "      };\n"
    "    }\n"
    "  } catch {\n"
    "    // Ignore malformed storage\n"
    "  }\n"
    "  return null;\n"
    "}",
    "HostPinOverride types and initializer",
)

hook = replace_exact(
    hook,
    "  const [hostLocation, setHostLocation] = useState<HostLocationInfo>({",
    "  const [hostOverride, setHostOverrideState] = useState<HostPinOverride | null>(readInitialHostOverride);\n"
    "  const [daemonHostLocation, setDaemonHostLocation] = useState<HostLocationInfo>({",
    "split daemonHostLocation and hostOverride",
)

hook = replace_exact(
    hook,
    "            setHostLocation({",
    "            setDaemonHostLocation({",
    "update setDaemonHostLocation on host_info",
)

hook = replace_exact(
    hook,
    "  // 4. Trunking & Arc Calculation driven by real Netlink throughput and cumulative bytes\n"
    "  const { arcs, points, liveSocketCount, totalBytesPerSec } = useMemo(\n"
    "    () =>\n"
    "      deriveGlobeTelemetry({\n"
    "        connections,\n"
    "        selectedProcess,\n"
    "        mutedProcesses,\n"
    "        isTrunked,\n"
    "        hostLat: hostLocation.lat,\n"
    "        hostLng: hostLocation.lng,\n"
    "      }),\n"
    "    [connections, selectedProcess, mutedProcesses, isTrunked, hostLocation.lat, hostLocation.lng]\n"
    "  );",
    "  const setHostOverride = useCallback((next: HostPinOverride | null) => {\n"
    "    setHostOverrideState(next);\n"
    "    try {\n"
    "      if (next) {\n"
    "        window.localStorage.setItem(HOST_OVERRIDE_STORAGE_KEY, JSON.stringify(next));\n"
    "      } else {\n"
    "        window.localStorage.removeItem(HOST_OVERRIDE_STORAGE_KEY);\n"
    "      }\n"
    "    } catch {\n"
    "      // Ignore storage errors\n"
    "    }\n"
    "  }, []);\n\n"
    "  const hostLocation = useMemo<HostLocationInfo>(() => {\n"
    "    if (!hostOverride) return daemonHostLocation;\n"
    "    return {\n"
    "      lat: hostOverride.lat,\n"
    "      lng: hostOverride.lng,\n"
    "      city: hostOverride.city,\n"
    "      country: hostOverride.country,\n"
    "      publicIp: daemonHostLocation.publicIp,\n"
    "      isValid: true,\n"
    "      isPinned: true,\n"
    "      exitCity: daemonHostLocation.city,\n"
    "      exitCountry: daemonHostLocation.country,\n"
    "    };\n"
    "  }, [daemonHostLocation, hostOverride]);\n\n"
    "  // 4. Trunking & Arc Calculation driven by real Netlink throughput and cumulative bytes\n"
    "  const { arcs, points, liveSocketCount, totalBytesPerSec } = useMemo(\n"
    "    () =>\n"
    "      deriveGlobeTelemetry({\n"
    "        connections,\n"
    "        selectedProcess,\n"
    "        mutedProcesses,\n"
    "        isTrunked,\n"
    "        hostLat: hostLocation.lat,\n"
    "        hostLng: hostLocation.lng,\n"
    "      }),\n"
    "    [connections, selectedProcess, mutedProcesses, isTrunked, hostLocation.lat, hostLocation.lng]\n"
    "  );",
    "derive merged hostLocation + setHostOverride",
)

hook = replace_exact(
    hook,
    "    points,\n    hostLocation,\n",
    "    points,\n    hostLocation,\n    hostOverride,\n    setHostOverride,\n",
    "return hostOverride and setHostOverride",
)

with open(hook_path, "w", encoding="utf-8") as f:
    f.write(hook)
print(f"Updated {hook_path}")

# --- 2. Patch TelemetryOverlay.tsx ---
with open(ov_path, "r", encoding="utf-8") as f:
    ov = f.read()

ov = replace_exact(
    ov,
    "export interface HostDisplayLocation {\n"
    "  lat: number;\n"
    "  lng: number;\n"
    "  city?: string;\n"
    "  country?: string;\n"
    "  publicIp?: string;\n"
    "  isValid?: boolean;\n"
    "}",
    "export interface HostPinInput {\n"
    "  lat: number;\n"
    "  lng: number;\n"
    "  city?: string;\n"
    "  country?: string;\n"
    "}\n\n"
    "export interface HostDisplayLocation {\n"
    "  lat: number;\n"
    "  lng: number;\n"
    "  city?: string;\n"
    "  country?: string;\n"
    "  publicIp?: string;\n"
    "  isValid?: boolean;\n"
    "  isPinned?: boolean;\n"
    "  exitCity?: string;\n"
    "  exitCountry?: string;\n"
    "}\n\n"
    "const HOST_PRESETS: Array<{ label: string; value: HostPinInput }> = [\n"
    "  { label: 'Sault Ste. Marie', value: { city: 'Sault Ste. Marie', country: 'CA', lat: 46.5136, lng: -84.3358 } },\n"
    "  { label: 'Toronto', value: { city: 'Toronto', country: 'CA', lat: 43.6532, lng: -79.3832 } },\n"
    "  { label: 'Ottawa', value: { city: 'Ottawa', country: 'CA', lat: 45.4215, lng: -75.6972 } },\n"
    "];",
    "HostDisplayLocation + presets",
)

ov = replace_exact(
    ov,
    "  isSummaryOpen?: boolean;\n"
    "  onToggleSummary?: () => void;\n"
    "  hostLocation: HostDisplayLocation;\n"
    "}",
    "  isSummaryOpen?: boolean;\n"
    "  onToggleSummary?: () => void;\n"
    "  hostLocation: HostDisplayLocation;\n"
    "  onSetHostOverride?: (override: HostPinInput | null) => void;\n"
    "}",
    "add onSetHostOverride to TelemetryHeaderProps",
)

ov = replace_exact(
    ov,
    "  isSummaryOpen,\n"
    "  onToggleSummary,\n"
    "  hostLocation,\n"
    "}) => {\n"
    "  const isOffline = status === 'disconnected';\n"
    "  const hostPlace =\n"
    "    [hostLocation.city, hostLocation.country].filter(Boolean).join(', ') || 'Resolving...';\n"
    "  const mutedCount = mutedProcesses?.size ?? 0;",
    "  isSummaryOpen,\n"
    "  onToggleSummary,\n"
    "  hostLocation,\n"
    "  onSetHostOverride,\n"
    "}) => {\n"
    "  const [isHostOpen, setIsHostOpen] = useState<boolean>(false);\n"
    "  const [pinCity, setPinCity] = useState<string>(hostLocation.city ?? '');\n"
    "  const [pinCountry, setPinCountry] = useState<string>(hostLocation.country ?? '');\n"
    "  const [pinLat, setPinLat] = useState<string>(hostLocation.lat.toFixed(4));\n"
    "  const [pinLng, setPinLng] = useState<string>(hostLocation.lng.toFixed(4));\n"
    "  const [pinError, setPinError] = useState<string | null>(null);\n\n"
    "  const isOffline = status === 'disconnected';\n"
    "  const hostPlace =\n"
    "    [hostLocation.city, hostLocation.country].filter(Boolean).join(', ') || 'Resolving...';\n"
    "  const exitPlace = [hostLocation.exitCity, hostLocation.exitCountry].filter(Boolean).join(', ');\n"
    "  const mutedCount = mutedProcesses?.size ?? 0;\n\n"
    "  const openHostEditor = () => {\n"
    "    setPinCity(hostLocation.city ?? '');\n"
    "    setPinCountry(hostLocation.country ?? '');\n"
    "    setPinLat(hostLocation.lat.toFixed(4));\n"
    "    setPinLng(hostLocation.lng.toFixed(4));\n"
    "    setPinError(null);\n"
    "    setIsHostOpen((prev) => !prev);\n"
    "  };\n\n"
    "  const applyHostPin = () => {\n"
    "    const lat = Number(pinLat);\n"
    "    const lng = Number(pinLng);\n"
    "    if (\n"
    "      !Number.isFinite(lat) ||\n"
    "      !Number.isFinite(lng) ||\n"
    "      lat < -90 || lat > 90 ||\n"
    "      lng < -180 || lng > 180 ||\n"
    "      (lat === 0 && lng === 0)\n"
    "    ) {\n"
    "      setPinError('Enter valid lat (-90..90) and lng (-180..180), not (0, 0).');\n"
    "      return;\n"
    "    }\n"
    "    onSetHostOverride?.({\n"
    "      lat,\n"
    "      lng,\n"
    "      city: pinCity.trim() || undefined,\n"
    "      country: pinCountry.trim() || undefined,\n"
    "    });\n"
    "    setPinError(null);\n"
    "    setIsHostOpen(false);\n"
    "  };",
    "host pin editor state & handlers",
)

ov = replace_exact(
    ov,
    "          <div className=\"nm-host-meta\">\n"
    "            <span className=\"nm-host-kicker\">HOST:</span>\n"
    "            <span className={`nm-host-value${isOffline ? ' nm-host-value--dim' : ''}`}>\n"
    "              {hostPlace}\n"
    "              {hostLocation.publicIp ? ` · ${hostLocation.publicIp}` : ''}\n"
    "              {` (${hostLocation.lat.toFixed(2)}°, ${hostLocation.lng.toFixed(2)}°)`}\n"
    "            </span>\n"
    "          </div>",
    "          <div className=\"nm-host-anchor\">\n"
    "            <button\n"
    "              type=\"button\"\n"
    "              onClick={openHostEditor}\n"
    "              aria-expanded={isHostOpen}\n"
    "              className={`nm-host-btn nm-focus${hostLocation.isPinned ? ' nm-host-btn--pinned' : ''}`}\n"
    "              title=\"Click to pin physical host coordinates (useful when on a VPN)\"\n"
    "            >\n"
    "              <span className=\"nm-host-kicker\">HOST:</span>\n"
    "              {hostLocation.isPinned && <span className=\"nm-host-pin-tag\">PIN</span>}\n"
    "              <span className={`nm-host-value${isOffline ? ' nm-host-value--dim' : ''}`}>\n"
    "                {hostPlace}\n"
    "                {` (${hostLocation.lat.toFixed(2)}°, ${hostLocation.lng.toFixed(2)}°)`}\n"
    "                {hostLocation.isPinned && exitPlace ? ` · EXIT: ${exitPlace}` : ''}\n"
    "                {hostLocation.publicIp ? ` · ${hostLocation.publicIp}` : ''}\n"
    "              </span>\n"
    "            </button>\n\n"
    "            {isHostOpen && (\n"
    "              <div className=\"nm-host-popover\" role=\"dialog\" aria-label=\"Host location override\">\n"
    "                <div className=\"nm-socket-card-top\">\n"
    "                  <span className=\"nm-kicker\">HOST ORIGIN OVERRIDE</span>\n"
    "                  <button\n"
    "                    type=\"button\"\n"
    "                    onClick={() => setIsHostOpen(false)}\n"
    "                    className=\"nm-btn nm-btn--icon nm-focus\"\n"
    "                    style={{ width: '22px', height: '22px' }}\n"
    "                    aria-label=\"Close host editor\"\n"
    "                  >\n"
    "                    <CloseIcon size={12} />\n"
    "                  </button>\n"
    "                </div>\n\n"
    "                <div className=\"nm-host-presets\">\n"
    "                  {HOST_PRESETS.map((preset) => (\n"
    "                    <button\n"
    "                      key={preset.label}\n"
    "                      type=\"button\"\n"
    "                      onClick={() => {\n"
    "                        onSetHostOverride?.(preset.value);\n"
    "                        setIsHostOpen(false);\n"
    "                      }}\n"
    "                      className=\"nm-btn nm-btn--xs nm-focus\"\n"
    "                    >\n"
    "                      {preset.label}\n"
    "                    </button>\n"
    "                  ))}\n"
    "                </div>\n\n"
    "                <div className=\"nm-host-form-grid\">\n"
    "                  <label className=\"nm-host-field\">\n"
    "                    <span className=\"nm-meta-key\">CITY</span>\n"
    "                    <input\n"
    "                      type=\"text\"\n"
    "                      value={pinCity}\n"
    "                      onChange={(e) => setPinCity(e.target.value)}\n"
    "                      className=\"nm-host-input\"\n"
    "                    />\n"
    "                  </label>\n"
    "                  <label className=\"nm-host-field\">\n"
    "                    <span className=\"nm-meta-key\">COUNTRY</span>\n"
    "                    <input\n"
    "                      type=\"text\"\n"
    "                      value={pinCountry}\n"
    "                      onChange={(e) => setPinCountry(e.target.value)}\n"
    "                      className=\"nm-host-input\"\n"
    "                    />\n"
    "                  </label>\n"
    "                  <label className=\"nm-host-field\">\n"
    "                    <span className=\"nm-meta-key\">LAT</span>\n"
    "                    <input\n"
    "                      type=\"text\"\n"
    "                      value={pinLat}\n"
    "                      onChange={(e) => setPinLat(e.target.value)}\n"
    "                      className=\"nm-host-input\"\n"
    "                    />\n"
    "                  </label>\n"
    "                  <label className=\"nm-host-field\">\n"
    "                    <span className=\"nm-meta-key\">LNG</span>\n"
    "                    <input\n"
    "                      type=\"text\"\n"
    "                      value={pinLng}\n"
    "                      onChange={(e) => setPinLng(e.target.value)}\n"
    "                      className=\"nm-host-input\"\n"
    "                    />\n"
    "                  </label>\n"
    "                </div>\n\n"
    "                {pinError && <div className=\"nm-ai-error\">{pinError}</div>}\n\n"
    "                <div className=\"nm-ai-actions\">\n"
    "                  <button\n"
    "                    type=\"button\"\n"
    "                    onClick={applyHostPin}\n"
    "                    className=\"nm-btn nm-btn--xs nm-btn--primary-solid nm-focus\"\n"
    "                  >\n"
    "                    PIN LOCATION\n"
    "                  </button>\n"
    "                  <button\n"
    "                    type=\"button\"\n"
    "                    onClick={() => {\n"
    "                      onSetHostOverride?.(null);\n"
    "                      setIsHostOpen(false);\n"
    "                    }}\n"
    "                    className=\"nm-btn nm-btn--xs nm-focus\"\n"
    "                  >\n"
    "                    USE AUTO (IPINFO)\n"
    "                  </button>\n"
    "                </div>\n"
    "              </div>\n"
    "            )}\n"
    "          </div>",
    "render host pin button and popover",
)

with open(ov_path, "w", encoding="utf-8") as f:
    f.write(ov)
print(f"Updated {ov_path}")

# --- 3. Patch App.tsx ---
with open(app_path, "r", encoding="utf-8") as f:
    app = f.read()

app = replace_exact(
    app,
    "    points,\n    hostLocation,\n",
    "    points,\n    hostLocation,\n    setHostOverride,\n",
    "destructure setHostOverride in App.tsx",
)

app = replace_exact(
    app,
    "          hostLocation={hostLocation}\n        />",
    "          hostLocation={hostLocation}\n          onSetHostOverride={setHostOverride}\n        />",
    "pass onSetHostOverride to TelemetryHeader",
)

with open(app_path, "w", encoding="utf-8") as f:
    f.write(app)
print(f"Updated {app_path}")
PY

(
  cd "$WEB_DIR"
  npm test -- --run
  npm run lint
  npm run build
)