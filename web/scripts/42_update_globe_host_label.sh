#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
TARGET_FILE="${SCRIPT_DIR}/../src/components/NetworkGlobe.tsx"

echo "Patching ${TARGET_FILE} for dynamic host_info without WebGL teardown..."

TARGET_PATH="${TARGET_FILE}" python3 - << 'PYEOF'
import os
import sys
from pathlib import Path

path = Path(os.environ["TARGET_PATH"])
text = path.read_text(encoding="utf-8")

replacements = [
    (
        """interface NetworkGlobeProps {
  mode: AppMode;
  arcs: GlobeArc[];
  points: GlobePoint[];
  hostLocation: { lat: number; lng: number };
}""",
        """interface NetworkGlobeProps {
  mode: AppMode;
  arcs: GlobeArc[];
  points: GlobePoint[];
  hostLocation: {
    lat: number;
    lng: number;
    city?: string;
    country?: string;
    publicIp?: string;
    isValid?: boolean;
  };
}""",
    ),
    (
        """  const modeRef = useRef<AppMode>(mode);
  const lastLabelsKeyRef = useRef<string>('');
  const lastRingsKeyRef = useRef<string>('');
  const lastArcsStructKeyRef = useRef<string>('');
  const lastDynamicUpdateRef = useRef<number>(0);""",
        """  const modeRef = useRef<AppMode>(mode);
  const hostLocationRef = useRef(hostLocation);
  const lastHostKeyRef = useRef<string>(`${hostLocation.lat.toFixed(2)},${hostLocation.lng.toFixed(2)}`);
  const lastLabelsKeyRef = useRef<string>('');
  const lastRingsKeyRef = useRef<string>('');
  const lastArcsStructKeyRef = useRef<string>('');
  const lastDynamicUpdateRef = useRef<number>(0);""",
    ),
    (
        """  modeRef.current = mode;""",
        """  modeRef.current = mode;
  hostLocationRef.current = hostLocation;""",
    ),
    (
        """    const initialView = { lat: hostLocation.lat, lng: hostLocation.lng, altitude: 2.1 };
    currentCamRef.current = initialView;
    globe.pointOfView(initialView, 1200);""",
        """    const initHost = hostLocationRef.current;
    const initialView = { lat: initHost.lat, lng: initHost.lng, altitude: 2.1 };
    currentCamRef.current = initialView;
    globe.pointOfView(initialView, 1200);""",
    ),
    (
        """      container.innerHTML = '';
      globeInstanceRef.current = null;
    };
  }, [hostLocation.lat, hostLocation.lng]);""",
        """      container.innerHTML = '';
      globeInstanceRef.current = null;
    };
    // Intentionally run once on mount; dynamic host_info updates move markers/camera without WebGL teardown.
  }, []);""",
    ),
    (
        """      globe.pointOfView({ lat: hostLocation.lat, lng: hostLocation.lng, altitude: 2.0 }, 900);
      return;
    }

    const pose = globe.pointOfView();
    currentCamRef.current = {
      lat: Number.isFinite(pose.lat) ? pose.lat : hostLocation.lat,
      lng: Number.isFinite(pose.lng) ? pose.lng : hostLocation.lng,
      altitude: Number.isFinite(pose.altitude) ? pose.altitude : 2.35,
    };""",
        """      const hostNow = hostLocationRef.current;
      globe.pointOfView({ lat: hostNow.lat, lng: hostNow.lng, altitude: 2.0 }, 900);
      return;
    }

    const hostNow = hostLocationRef.current;
    const pose = globe.pointOfView();
    currentCamRef.current = {
      lat: Number.isFinite(pose.lat) ? pose.lat : hostNow.lat,
      lng: Number.isFinite(pose.lng) ? pose.lng : hostNow.lng,
      altitude: Number.isFinite(pose.altitude) ? pose.altitude : 2.35,
    };""",
    ),
    (
        """        const targetLng =
          hostLocation.lng +
          env.centerOffsetLng +
          Math.sin(sweepPhaseRef.current) * env.halfSpanLng;""",
        """        const targetLng =
          hostLocationRef.current.lng +
          env.centerOffsetLng +
          Math.sin(sweepPhaseRef.current) * env.halfSpanLng;""",
    ),
    (
        """      container.removeEventListener('wheel', onWheel);
    };
  }, [mode, hostLocation.lat, hostLocation.lng]);""",
        """      container.removeEventListener('wheel', onWheel);
    };
  }, [mode]);""",
    ),
    (
        """    const now = Date.now();
    const hostTooltip = `<b>[HOST STATION]</b><br/>Lat: ${hostLocation.lat}, Lng: ${hostLocation.lng}`;

    const arcsStructKey = `${mode}|${arcs.map((a) => `${a.key}:${a.connectionCount}:${a.isDecaying ? 1 : 0}:${Math.round(a.stroke * 2)}`).sort().join('|')}`;""",
        """    const hostKey = `${hostLocation.lat.toFixed(2)},${hostLocation.lng.toFixed(2)}`;
    if (hostKey !== lastHostKeyRef.current) {
      lastHostKeyRef.current = hostKey;
      if (mode === 'analyze' && !isUserInteractingRef.current) {
        globe.pointOfView({ lat: hostLocation.lat, lng: hostLocation.lng, altitude: 2.0 }, 1100);
      }
    }

    const now = Date.now();
    const hostPlace = [hostLocation.city, hostLocation.country].filter(Boolean).join(', ');
    const hostLines = ['<b>[HOST STATION]</b>'];
    if (hostPlace) {
      hostLines.push(escapeHtml(hostPlace));
    }
    if (hostLocation.publicIp) {
      hostLines.push(escapeHtml(hostLocation.publicIp));
    }
    hostLines.push(`Lat: ${hostLocation.lat.toFixed(4)}, Lng: ${hostLocation.lng.toFixed(4)}`);
    const hostTooltip = hostLines.join('<br/>');
    const hostLabelText = hostLocation.city ? `HOST · ${hostLocation.city}` : 'HOST';

    const arcsStructKey = `${mode}|${hostKey}|${arcs.map((a) => `${a.key}:${a.connectionCount}:${a.isDecaying ? 1 : 0}:${Math.round(a.stroke * 2)}`).sort().join('|')}`;""",
    ),
    (
        """      const cityLabels: CityLabel[] = [
        {
          lat: hostLocation.lat,
          lng: hostLocation.lng,
          text: 'HOST',
          tooltip: hostTooltip,
          color: 'rgba(56, 189, 248, 0.98)',
        },
      ];
      const labelKeyParts: string[] = [mode];""",
        """      const cityLabels: CityLabel[] = [
        {
          lat: hostLocation.lat,
          lng: hostLocation.lng,
          text: hostLabelText,
          tooltip: hostTooltip,
          color: 'rgba(56, 189, 248, 0.98)',
        },
      ];
      const labelKeyParts: string[] = [mode, hostKey, hostLabelText];""",
    ),
    (
        """    const ringsKey = `${mode}|${Array.from(ringCoordSet).sort().join('|')}`;""",
        """    const ringsKey = `${mode}|${hostKey}|${Array.from(ringCoordSet).sort().join('|')}`;""",
    ),
]

for old, new in replacements:
    if old not in text:
        print(f"Error: expected block not found:\n{old}", file=sys.stderr)
        sys.exit(1)
    text = text.replace(old, new, 1)

path.write_text(text, encoding="utf-8")
print("Patched NetworkGlobe.tsx successfully.")
PYEOF

echo "Done. ${TARGET_FILE} updated successfully."