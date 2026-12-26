#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="${SCRIPT_DIR}/../src/components"
TARGET_FILE="${TARGET_DIR}/NetworkGlobe.tsx"

mkdir -p "${TARGET_DIR}"

echo "Updating ${TARGET_FILE} with lateral + altitude separation for parallel arcs..."

cat << 'INNER_EOF' > "${TARGET_FILE}"
import React, { useEffect, useRef, useState } from 'react';
import * as THREE from 'three';
import Globe from 'globe.gl';
import type { GlobeInstance } from 'globe.gl';
import type { AppMode, GlobeArc, GlobePoint } from '../types/telemetry';

interface NetworkGlobeProps {
  mode: AppMode;
  arcs: GlobeArc[];
  points: GlobePoint[];
  hostLocation: { lat: number; lng: number };
}

interface RenderArc extends GlobeArc {
  renderStartLat: number;
  renderStartLng: number;
  renderEndLat: number;
  renderEndLng: number;
  altitude: number;
}

interface RingData {
  lat: number;
  lng: number;
  color: string;
}

interface CityLabel {
  lat: number;
  lng: number;
  text: string;
  tooltip: string;
  color: string;
}

interface SweepEnvelope {
  centerLat: number;
  centerOffsetLng: number;
  halfSpanLng: number;
  altitude: number;
}

const DYNAMIC_UPDATE_INTERVAL_MS = 150;
const SWEEP_PERIOD_SECONDS = 26;
const SWEEP_OMEGA = (2 * Math.PI) / SWEEP_PERIOD_SECONDS;
const SWEEP_RESUME_DELAY_MS = 4500;
const MAX_CLAMPED_DELTA_LNG = 90;

function escapeHtml(value: string): string {
  return value
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

// Wrap longitude delta relative to origin into [-180, 180] to avoid antimeridian jumps
function wrapDeltaLng(targetLng: number, originLng: number): number {
  return ((targetLng - originLng + 540) % 360) - 180;
}

function clamp(value: number, min: number, max: number): number {
  return Math.min(max, Math.max(min, value));
}

// Convert hook stroke weight (0.8–6.0) into mode-appropriate angular degrees
function scaleArcStroke(rawStroke: number, mode: AppMode): number {
  if (mode === 'display') {
    return Number(clamp(rawStroke * 0.3, 0.45, 1.85).toFixed(2));
  }
  return Number(clamp(rawStroke * 0.18, 0.2, 1.1).toFixed(2));
}

// Separate parallel arcs sharing the same destination both LATERALLY (visible top-down)
// and in ALTITUDE (visible when tilted) while keeping fades, gradients, and tooltips intact.
function buildRenderArcs(arcs: GlobeArc[], mode: AppMode): RenderArc[] {
  const baseAlt = mode === 'display' ? 0.34 : 0.26;
  const baseAltStep = mode === 'display' ? 0.065 : 0.05;
  const maxAltSpread = 0.36;
  const maxLateralSpreadDeg = 8.0;

  const groups = new Map<string, GlobeArc[]>();
  arcs.forEach((arc) => {
    const coordKey = `${arc.endLat.toFixed(2)},${arc.endLng.toFixed(2)}`;
    const list = groups.get(coordKey);
    if (list) {
      list.push(arc);
    } else {
      groups.set(coordKey, [arc]);
    }
  });

  const result: RenderArc[] = [];
  groups.forEach((group) => {
    const count = group.length;
    if (count === 1) {
      const arc = group[0];
      result.push({
        ...arc,
        renderStartLat: arc.startLat,
        renderStartLng: arc.startLng,
        renderEndLat: arc.endLat,
        renderEndLng: arc.endLng,
        altitude: baseAlt,
      });
      return;
    }

    const first = group[0];
    const dLat = first.endLat - first.startLat;
    const dLng = wrapDeltaLng(first.endLng, first.startLng);
    const midLatRad = (((first.startLat + first.endLat) / 2) * Math.PI) / 180;
    const cosLat = Math.max(0.25, Math.cos(midLatRad));

    // Tangent-plane direction & unit perpendicular vector
    const vx = dLng * cosLat;
    const vy = dLat;
    const dist = Math.hypot(vx, vy);
    const px = dist > 0.001 ? -vy / dist : 0;
    const py = dist > 0.001 ? vx / dist : 1;

    // Guarantee tube separation wider than the thickest tube in this group
    const maxTubeDeg = Math.max(...group.map((a) => scaleArcStroke(a.stroke, mode)));
    const minLateralStep = Math.max(mode === 'display' ? 1.8 : 1.15, maxTubeDeg * 2.4);
    const lateralStep = Math.min(minLateralStep, maxLateralSpreadDeg / (count - 1));
    const altStep = Math.min(baseAltStep, maxAltSpread / (count - 1));

    group.forEach((arc, idx) => {
      const centered = idx - (count - 1) / 2;
      const lateralDeg = centered * lateralStep;
      const dLatOff = py * lateralDeg;
      const dLngOff = (px * lateralDeg) / cosLat;

      result.push({
        ...arc,
        // Small parallel offset at start + larger at end so tubes stay separated along their full length
        renderStartLat: arc.startLat + dLatOff * 0.25,
        renderStartLng: arc.startLng + dLngOff * 0.25,
        renderEndLat: arc.endLat + dLatOff,
        renderEndLng: arc.endLng + dLngOff,
        altitude: Number(clamp(baseAlt + centered * altStep, 0.1, 0.56).toFixed(3)),
      });
    });
  });

  return result;
}

function formatArcTooltip(arc: GlobeArc): string {
  const city = escapeHtml(arc.city || 'Unknown');
  const country = escapeHtml(arc.country || '??');
  const orgSummary =
    arc.orgs.length > 0
      ? arc.orgs.slice(0, 2).join(', ') + (arc.orgs.length > 2 ? ` +${arc.orgs.length - 2}` : '')
      : 'Unknown ASN';
  const header =
    arc.connectionCount > 1
      ? `<b>${city}, ${country}</b><br/><b>[TRUNK ×${arc.connectionCount}]</b> ${escapeHtml(arc.process)}`
      : `<b>[${escapeHtml(arc.process)}]</b> ${city}, ${country}<br/>${escapeHtml(arc.destIp)}:${arc.destPort}`;
  const status = arc.isDecaying ? ' <i>(Terminating...)</i>' : '';

  return `${header}<br/>${escapeHtml(orgSummary)}<br/>Share: ${(arc.trafficShare * 100).toFixed(1)}%${status}`;
}

function computeSweepEnvelope(
  host: { lat: number; lng: number },
  arcs: GlobeArc[]
): SweepEnvelope {
  let minDelta = 0;
  let maxDelta = 0;
  let minLat = host.lat;
  let maxLat = host.lat;

  arcs.forEach((arc) => {
    const rawDelta = wrapDeltaLng(arc.endLng, host.lng);
    const delta = clamp(rawDelta, -MAX_CLAMPED_DELTA_LNG, MAX_CLAMPED_DELTA_LNG);
    if (delta < minDelta) minDelta = delta;
    if (delta > maxDelta) maxDelta = delta;
    if (arc.endLat < minLat) minLat = arc.endLat;
    if (arc.endLat > maxLat) maxLat = arc.endLat;
  });

  const lngSpan = maxDelta - minDelta;
  const latSpan = maxLat - minLat;
  const midLat = (minLat + maxLat) / 2;

  return {
    centerLat: clamp(host.lat * 0.65 + midLat * 0.35, -45, 55),
    centerOffsetLng: (minDelta + maxDelta) / 2,
    halfSpanLng: clamp(lngSpan / 2 + 12, 22, 68),
    altitude: clamp(1.92 + Math.max(lngSpan, latSpan) * 0.0085, 2.05, 2.85),
  };
}

export const NetworkGlobe: React.FC<NetworkGlobeProps> = ({
  mode,
  arcs,
  points,
  hostLocation,
}) => {
  const containerRef = useRef<HTMLDivElement | null>(null);
  const globeInstanceRef = useRef<GlobeInstance | null>(null);
  const modeRef = useRef<AppMode>(mode);
  const lastLabelsKeyRef = useRef<string>('');
  const lastRingsKeyRef = useRef<string>('');
  const lastArcsStructKeyRef = useRef<string>('');
  const lastDynamicUpdateRef = useRef<number>(0);

  // Refs for decoupled Display Mode pendulum camera sweep
  const sweepEnvelopeRef = useRef<SweepEnvelope>(computeSweepEnvelope(hostLocation, []));
  const sweepPhaseRef = useRef<number>(0);
  const isUserInteractingRef = useRef<boolean>(false);
  const resumeAtRef = useRef<number>(0);
  const currentCamRef = useRef<{ lat: number; lng: number; altitude: number }>({
    lat: hostLocation.lat,
    lng: hostLocation.lng,
    altitude: 2.2,
  });

  const [countries, setCountries] = useState<{ features: object[] }>({ features: [] });

  modeRef.current = mode;

  // Load vector country boundaries (GeoJSON)
  useEffect(() => {
    fetch('https://cdn.jsdelivr.net/gh/vasturiano/globe.gl/example/datasets/ne_110m_admin_0_countries.geojson')
      .then((res) => res.json())
      .then((data) => setCountries(data))
      .catch((err) => console.warn('Could not load country polygons, using fallback', err));
  }, []);

  // Initialize WebGL Scene and layer accessors once
  useEffect(() => {
    const container = containerRef.current;
    if (!container) return;

    const GlobeConstructor = (Globe as unknown as { default?: unknown }).default || Globe;
    let globe: GlobeInstance;

    try {
      if (typeof GlobeConstructor === 'function') {
        try {
          globe = (GlobeConstructor as () => { (el: HTMLElement): GlobeInstance })()(container);
        } catch {
          globe = new (GlobeConstructor as { new(el: HTMLElement): GlobeInstance })(container);
        }
      } else {
        return;
      }
    } catch (err) {
      console.error('Error instantiating Globe:', err);
      return;
    }

    globeInstanceRef.current = globe;
    lastLabelsKeyRef.current = '';
    lastRingsKeyRef.current = '';
    lastArcsStructKeyRef.current = '';
    lastDynamicUpdateRef.current = 0;

    globe
      .backgroundColor('#030712')
      .showAtmosphere(true)
      .atmosphereColor('#0ea5e9')
      .atmosphereAltitude(0.22)
      .width(window.innerWidth)
      .height(window.innerHeight)

      // Arcs config: laterally + vertically separated for parallel sockets
      .arcsTransitionDuration(0)
      .arcStartLat((d: object) => (d as RenderArc).renderStartLat)
      .arcStartLng((d: object) => (d as RenderArc).renderStartLng)
      .arcEndLat((d: object) => (d as RenderArc).renderEndLat)
      .arcEndLng((d: object) => (d as RenderArc).renderEndLng)
      .arcColor((d: object) => (d as RenderArc).color)
      .arcAltitude((d: object) => (d as RenderArc).altitude)
      .arcStroke((d: object) => scaleArcStroke((d as RenderArc).stroke, modeRef.current))
      .arcLabel((d: object) => formatArcTooltip(d as RenderArc))

      // Points config (always pinned at exact city coords)
      .pointsTransitionDuration(0)
      .pointLat((d: object) => (d as GlobePoint).lat)
      .pointLng((d: object) => (d as GlobePoint).lng)
      .pointColor((d: object) => (d as GlobePoint).color)
      .pointRadius((d: object) => (d as GlobePoint).size)
      .pointAltitude(0.025)
      .pointLabel((d: object) => (d as GlobePoint).label)

      // Labels config
      .labelsTransitionDuration(0)
      .labelLat((d: object) => (d as CityLabel).lat)
      .labelLng((d: object) => (d as CityLabel).lng)
      .labelText((d: object) => (d as CityLabel).text)
      .labelColor((d: object) => (d as CityLabel).color)
      .labelAltitude(0.045)
      .labelIncludeDot(true)
      .labelDotRadius(0.28)
      .labelResolution(2)
      .labelLabel((d: object) => (d as CityLabel).tooltip)

      // Rings config
      .ringLat((d: object) => (d as RingData).lat)
      .ringLng((d: object) => (d as RingData).lng)
      .ringColor((d: object) => {
        const ring = d as RingData;
        return (t: number) => {
          const alpha = Math.max(0, 1 - t).toFixed(3);
          return ring.color.replace(/[\d.]+\)$/g, `${alpha})`);
        };
      })
      .ringMaxRadius(4.2)
      .ringPropagationSpeed(2.0)
      .ringRepeatPeriod(950);

    // Deep obsidian ocean sphere
    const globeMat = globe.globeMaterial() as THREE.MeshStandardMaterial;
    if (globeMat) {
      globeMat.color = new THREE.Color('#050b18');
      globeMat.roughness = 0.9;
      globeMat.metalness = 0.1;
    }

    const scene = globe.scene();
    const directionalLight = new THREE.DirectionalLight(0xffffff, 1.2);
    directionalLight.position.set(100, 100, 80);
    scene.add(directionalLight);

    const initialView = { lat: hostLocation.lat, lng: hostLocation.lng, altitude: 2.1 };
    currentCamRef.current = initialView;
    globe.pointOfView(initialView, 1200);

    const controls = globe.controls();
    if (controls) {
      controls.enableDamping = true;
      controls.dampingFactor = 0.05;
      controls.autoRotate = false;
    }

    const handleResize = () => {
      if (globeInstanceRef.current) {
        globeInstanceRef.current
          .width(window.innerWidth)
          .height(window.innerHeight);
      }
    };

    window.addEventListener('resize', handleResize);

    return () => {
      window.removeEventListener('resize', handleResize);
      container.innerHTML = '';
      globeInstanceRef.current = null;
    };
  }, [hostLocation.lat, hostLocation.lng]);

  // Mode-specific visual profile + decoupled pendulum camera sweep in Display Mode
  useEffect(() => {
    const globe = globeInstanceRef.current;
    const container = containerRef.current;
    if (!globe || !container) return;

    const controls = globe.controls();
    if (controls) {
      controls.autoRotate = false;
    }

    if (mode === 'display') {
      globe
        .atmosphereColor('#38bdf8')
        .atmosphereAltitude(0.32)
        .ringMaxRadius(5.5)
        .ringPropagationSpeed(2.6)
        .ringRepeatPeriod(750);
    } else {
      globe
        .atmosphereColor('#0ea5e9')
        .atmosphereAltitude(0.22)
        .ringMaxRadius(4.2)
        .ringPropagationSpeed(2.0)
        .ringRepeatPeriod(950);

      globe.pointOfView({ lat: hostLocation.lat, lng: hostLocation.lng, altitude: 2.0 }, 900);
      return;
    }

    // Initialize sweep smoothly from current camera pose
    const pose = globe.pointOfView();
    currentCamRef.current = {
      lat: Number.isFinite(pose.lat) ? pose.lat : hostLocation.lat,
      lng: Number.isFinite(pose.lng) ? pose.lng : hostLocation.lng,
      altitude: Number.isFinite(pose.altitude) ? pose.altitude : 2.35,
    };
    isUserInteractingRef.current = false;
    resumeAtRef.current = 0;

    let rafId = 0;
    let lastTs = performance.now();

    const onControlStart = () => {
      isUserInteractingRef.current = true;
    };

    const onControlEnd = () => {
      isUserInteractingRef.current = false;
      resumeAtRef.current = performance.now() + SWEEP_RESUME_DELAY_MS;
      const latest = globe.pointOfView();
      if (Number.isFinite(latest.lat) && Number.isFinite(latest.lng) && Number.isFinite(latest.altitude)) {
        currentCamRef.current = {
          lat: latest.lat,
          lng: latest.lng,
          altitude: latest.altitude,
        };
      }
    };

    const onWheel = () => {
      resumeAtRef.current = performance.now() + SWEEP_RESUME_DELAY_MS;
      const latest = globe.pointOfView();
      if (Number.isFinite(latest.lat) && Number.isFinite(latest.lng) && Number.isFinite(latest.altitude)) {
        currentCamRef.current = {
          lat: latest.lat,
          lng: latest.lng,
          altitude: latest.altitude,
        };
      }
    };

    if (controls) {
      controls.addEventListener('start', onControlStart);
      controls.addEventListener('end', onControlEnd);
    }
    container.addEventListener('wheel', onWheel, { passive: true });

    const tick = (ts: number) => {
      const dt = Math.min(0.1, Math.max(0, (ts - lastTs) / 1000));
      lastTs = ts;

      if (!isUserInteractingRef.current && ts >= resumeAtRef.current) {
        const env = sweepEnvelopeRef.current;
        sweepPhaseRef.current += dt * SWEEP_OMEGA;

        const targetLng =
          hostLocation.lng +
          env.centerOffsetLng +
          Math.sin(sweepPhaseRef.current) * env.halfSpanLng;
        const targetLat = env.centerLat + Math.cos(sweepPhaseRef.current * 0.5) * 4;
        const targetAlt = env.altitude;

        const blend = 1 - Math.exp(-dt * 1.4);
        const cur = currentCamRef.current;
        const nextLng = cur.lng + wrapDeltaLng(targetLng, cur.lng) * blend;
        const nextLat = cur.lat + (targetLat - cur.lat) * blend;
        const nextAlt = cur.altitude + (targetAlt - cur.altitude) * blend;

        currentCamRef.current = { lat: nextLat, lng: nextLng, altitude: nextAlt };
        globe.pointOfView(currentCamRef.current, 0);
      }

      rafId = window.requestAnimationFrame(tick);
    };

    rafId = window.requestAnimationFrame(tick);

    return () => {
      window.cancelAnimationFrame(rafId);
      if (controls) {
        controls.removeEventListener('start', onControlStart);
        controls.removeEventListener('end', onControlEnd);
      }
      container.removeEventListener('wheel', onWheel);
    };
  }, [mode, hostLocation.lat, hostLocation.lng]);

  // Apply Vector Polygons
  useEffect(() => {
    if (!globeInstanceRef.current || countries.features.length === 0) return;

    globeInstanceRef.current
      .polygonsData(countries.features)
      .polygonCapColor(() => 'rgba(15, 23, 42, 0.78)')
      .polygonSideColor(() => 'rgba(2, 6, 23, 0.6)')
      .polygonStrokeColor(() => 'rgba(56, 189, 248, 0.25)')
      .polygonAltitude(0.008);
  }, [countries]);

  // Update sweep envelope, arcs/points (throttled), labels & rings (structural changes only)
  useEffect(() => {
    const globe = globeInstanceRef.current;
    if (!globe) return;

    sweepEnvelopeRef.current = computeSweepEnvelope(hostLocation, arcs);

    const now = Date.now();
    const hostTooltip = `<b>[HOST STATION]</b><br/>Lat: ${hostLocation.lat}, Lng: ${hostLocation.lng}`;

    // 1. Arcs & Points: immediate on open/close/mode/trunk toggle, throttled to 150ms during ticks
    const arcsStructKey = `${mode}|${arcs.map((a) => `${a.key}:${a.connectionCount}:${a.isDecaying ? 1 : 0}`).sort().join('|')}`;
    const structChanged = arcsStructKey !== lastArcsStructKeyRef.current;

    if (structChanged || now - lastDynamicUpdateRef.current >= DYNAMIC_UPDATE_INTERVAL_MS) {
      lastArcsStructKeyRef.current = arcsStructKey;
      lastDynamicUpdateRef.current = now;

      const hostPointSize = mode === 'display' ? 0.65 : 0.45;
      const pointScale = mode === 'display' ? 0.85 : 0.6;
      const pointMin = mode === 'display' ? 0.35 : 0.22;
      const pointMax = mode === 'display' ? 0.85 : 0.6;

      const scaledPoints: GlobePoint[] = [
        {
          lat: hostLocation.lat,
          lng: hostLocation.lng,
          size: hostPointSize,
          color: 'rgba(56, 189, 248, 1.0)',
          connectionCount: 1,
          label: hostTooltip,
        },
        ...points.map((p) => ({
          ...p,
          size: clamp(p.size * pointScale, pointMin, pointMax),
        })),
      ];

      globe.arcsData(buildRenderArcs(arcs, mode));
      globe.pointsData(scaledPoints);
    }

    // 2. City Labels: hidden in Display Mode; persistent and deduplicated in Analyze Mode
    if (mode === 'display') {
      if (lastLabelsKeyRef.current !== 'display:hidden') {
        lastLabelsKeyRef.current = 'display:hidden';
        globe.labelsData([]);
      }
    } else {
      const seenCoords = new Set<string>();
      const cityLabels: CityLabel[] = [
        {
          lat: hostLocation.lat,
          lng: hostLocation.lng,
          text: 'HOST',
          tooltip: hostTooltip,
          color: 'rgba(56, 189, 248, 0.98)',
        },
      ];
      const labelKeyParts: string[] = [mode];

      arcs.forEach((arc) => {
        const coordKey = `${arc.endLat.toFixed(2)},${arc.endLng.toFixed(2)}`;
        if (seenCoords.has(coordKey)) return;
        seenCoords.add(coordKey);

        const cityName = arc.city || arc.country || arc.destIp;
        const suffix = arc.connectionCount > 1 ? ` (×${arc.connectionCount})` : '';
        const text = `${cityName}${suffix}`;

        labelKeyParts.push(`${coordKey}:${text}`);
        cityLabels.push({
          lat: arc.endLat,
          lng: arc.endLng,
          text,
          tooltip: formatArcTooltip(arc),
          color: 'rgba(248, 250, 252, 0.95)',
        });
      });

      const labelsKey = labelKeyParts.sort().join('|');
      if (labelsKey !== lastLabelsKeyRef.current) {
        lastLabelsKeyRef.current = labelsKey;
        globe.labelSize(1.05).labelsData(cityLabels);
      }
    }

    // 3. Radar Ripple Rings: rebuild only when active coordinates or mode change
    const ringCoordSet = new Set<string>();
    const rings: RingData[] = [
      { lat: hostLocation.lat, lng: hostLocation.lng, color: 'rgba(56, 189, 248, 0.95)' },
    ];

    points.forEach((p) => {
      const coordKey = `${p.lat.toFixed(2)},${p.lng.toFixed(2)}`;
      if (ringCoordSet.has(coordKey)) return;
      ringCoordSet.add(coordKey);
      rings.push({ lat: p.lat, lng: p.lng, color: p.color });
    });

    const ringsKey = `${mode}|${Array.from(ringCoordSet).sort().join('|')}`;
    if (ringsKey !== lastRingsKeyRef.current) {
      lastRingsKeyRef.current = ringsKey;
      globe.ringsData(rings);
    }
  }, [arcs, points, hostLocation, mode]);

  return (
    <div
      ref={containerRef}
      style={{
        position: 'absolute',
        top: 0,
        left: 0,
        width: '100vw',
        height: '100vh',
        overflow: 'hidden',
        backgroundColor: '#030712',
      }}
    />
  );
};
INNER_EOF

echo "Done. ${TARGET_FILE} updated successfully."
