#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="${SCRIPT_DIR}/../src/components"
TARGET_FILE="${TARGET_DIR}/NetworkGlobe.tsx"

mkdir -p "${TARGET_DIR}"

echo "Updating ${TARGET_FILE} with exact-anchor tilted 3D Three.js arcs..."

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

interface ArcMeshMeta {
  key: string;
  tooltip: string;
}

interface HoverTooltip {
  html: string;
  x: number;
  y: number;
}

interface ParsedRgba {
  color: THREE.Color;
  alpha: number;
}

const DYNAMIC_UPDATE_INTERVAL_MS = 120;
const SWEEP_PERIOD_SECONDS = 26;
const SWEEP_OMEGA = (2 * Math.PI) / SWEEP_PERIOD_SECONDS;
const SWEEP_RESUME_DELAY_MS = 4500;
const MAX_CLAMPED_DELTA_LNG = 90;
const TUBULAR_SEGMENTS = 44;
const RADIAL_SEGMENTS = 8;

function escapeHtml(value: string): string {
  return value
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

function wrapDeltaLng(targetLng: number, originLng: number): number {
  return ((targetLng - originLng + 540) % 360) - 180;
}

function clamp(value: number, min: number, max: number): number {
  return Math.min(max, Math.max(min, value));
}

function parseRgba(css: string): ParsedRgba {
  const match = css.match(/rgba?\(\s*([\d.]+)\s*,\s*([\d.]+)\s*,\s*([\d.]+)(?:\s*,\s*([\d.]+))?\s*\)/i);
  if (!match) {
    return { color: new THREE.Color('#38bdf8'), alpha: 0.9 };
  }
  const r = clamp(Number(match[1]), 0, 255) / 255;
  const g = clamp(Number(match[2]), 0, 255) / 255;
  const b = clamp(Number(match[3]), 0, 255) / 255;
  const a = match[4] !== undefined ? clamp(Number(match[4]), 0, 1) : 1;
  return { color: new THREE.Color(r, g, b), alpha: a };
}

// Convert hook stroke weight (0.8–6.0) into Three.js tube radius (globe radius ≈ 100)
function computeTubeRadius(rawStroke: number, mode: AppMode): number {
  if (mode === 'display') {
    return clamp(rawStroke * 0.24, 0.34, 1.15);
  }
  return clamp(rawStroke * 0.11, 0.15, 0.62);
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

function applyTubeGradient(
  geometry: THREE.TubeGeometry,
  startColor: THREE.Color,
  endColor: THREE.Color
): void {
  const posAttr = geometry.attributes.position;
  const colors = new Float32Array(posAttr.count * 3);
  const vertsPerRing = RADIAL_SEGMENTS + 1;
  const tmpColor = new THREE.Color();

  for (let i = 0; i < posAttr.count; i += 1) {
    const ringIndex = Math.floor(i / vertsPerRing);
    const t = clamp(ringIndex / TUBULAR_SEGMENTS, 0, 1);
    tmpColor.copy(startColor).lerp(endColor, t);
    colors[i * 3] = tmpColor.r;
    colors[i * 3 + 1] = tmpColor.g;
    colors[i * 3 + 2] = tmpColor.b;
  }

  geometry.setAttribute('color', new THREE.BufferAttribute(colors, 3));
}

function disposeGroup(group: THREE.Group): void {
  while (group.children.length > 0) {
    const child = group.children[0];
    group.remove(child);
    if (child instanceof THREE.Mesh) {
      child.geometry.dispose();
      if (Array.isArray(child.material)) {
        child.material.forEach((m) => m.dispose());
      } else {
        child.material.dispose();
      }
    }
  }
}

// Build a tilted 3D CubicBezierCurve3 anchored at the EXACT start/end coordinates on the globe
function buildTiltedCurve(
  globe: GlobeInstance,
  arc: GlobeArc,
  tiltRad: number,
  apexAltitudeFraction: number
): THREE.CubicBezierCurve3 | null {
  const R = globe.getGlobeRadius();
  const p0 = globe.getCoords(arc.startLat, arc.startLng, 0.009);
  const p1 = globe.getCoords(arc.endLat, arc.endLng, 0.009);

  const startV = new THREE.Vector3(p0.x, p0.y, p0.z);
  const endV = new THREE.Vector3(p1.x, p1.y, p1.z);
  const chord = new THREE.Vector3().subVectors(endV, startV);
  const chordLen = chord.length();

  if (chordLen < 0.05) {
    return null;
  }

  const mid = new THREE.Vector3().addVectors(startV, endV).multiplyScalar(0.5);
  const radialUp = mid.lengthSq() > 0.001 ? mid.clone().normalize() : startV.clone().normalize();
  const tangentDir = chord.clone().normalize();
  const sideRight = new THREE.Vector3().crossVectors(tangentDir, radialUp);

  if (sideRight.lengthSq() < 0.0001) {
    sideRight.set(0, 1, 0);
  } else {
    sideRight.normalize();
  }

  // Rotate vertical arch plane sideways by tiltRad around the chord axis
  const archDir = radialUp
    .clone()
    .multiplyScalar(Math.cos(tiltRad))
    .addScaledVector(sideRight, Math.sin(tiltRad))
    .normalize();

  // Keep radial clearance above the sphere surface even when tilted outward
  const minClearance = Math.max(0.11 * R, apexAltitudeFraction * R);
  const neededRadialLift = Math.max(0, R - mid.length()) + minClearance;
  const controlHeight = clamp(neededRadialLift / Math.max(0.54, Math.cos(tiltRad)), 0.14 * R, 0.92 * R);

  const c1 = startV.clone().lerp(endV, 0.28).addScaledVector(archDir, controlHeight);
  const c2 = startV.clone().lerp(endV, 0.72).addScaledVector(archDir, controlHeight);

  return new THREE.CubicBezierCurve3(startV, c1, c2, endV);
}

function populateArcGroup(
  globe: GlobeInstance,
  group: THREE.Group,
  meshMap: Map<string, THREE.Mesh>,
  arcs: GlobeArc[],
  mode: AppMode
): void {
  disposeGroup(group);
  meshMap.clear();

  const baseAlt = mode === 'display' ? 0.30 : 0.22;
  const byDest = new Map<string, GlobeArc[]>();

  arcs.forEach((arc) => {
    const coordKey = `${arc.endLat.toFixed(2)},${arc.endLng.toFixed(2)}`;
    const list = byDest.get(coordKey);
    if (list) {
      list.push(arc);
    } else {
      byDest.set(coordKey, [arc]);
    }
  });

  byDest.forEach((destArcs) => {
    const count = destArcs.length;

    // Symmetrical fan angle from vertical (degrees -> radians)
    let maxTiltDeg = 0;
    if (count === 2) {
      maxTiltDeg = 24;
    } else if (count === 3) {
      maxTiltDeg = 34;
    } else if (count > 3) {
      maxTiltDeg = 54;
    }

    destArcs.forEach((arc, idx) => {
      const normalized = count > 1 ? (idx / (count - 1)) * 2 - 1 : 0; // [-1, 1]
      const tiltRad = (normalized * maxTiltDeg * Math.PI) / 180;

      // Center arches rise slightly higher while outer arches fan outward at lower angles
      const heightJitter = count > 1 ? (1 - Math.abs(normalized)) * 0.08 + idx * 0.012 : 0;
      const apexAlt = clamp(baseAlt + heightJitter, 0.14, 0.48);

      const curve = buildTiltedCurve(globe, arc, tiltRad, apexAlt);
      if (!curve) return;

      const radius = computeTubeRadius(arc.stroke, mode);
      const geometry = new THREE.TubeGeometry(curve, TUBULAR_SEGMENTS, radius, RADIAL_SEGMENTS, false);

      const startRgba = parseRgba(arc.color[0]);
      const endRgba = parseRgba(arc.color[1]);
      applyTubeGradient(geometry, startRgba.color, endRgba.color);

      const material = new THREE.MeshBasicMaterial({
        vertexColors: true,
        transparent: true,
        opacity: Math.max(startRgba.alpha, endRgba.alpha),
        depthWrite: false,
      });

      const mesh = new THREE.Mesh(geometry, material);
      mesh.userData = {
        key: arc.key,
        tooltip: formatArcTooltip(arc),
      } satisfies ArcMeshMeta;

      group.add(mesh);
      meshMap.set(arc.key, mesh);
    });
  });
}

export const NetworkGlobe: React.FC<NetworkGlobeProps> = ({
  mode,
  arcs,
  points,
  hostLocation,
}) => {
  const containerRef = useRef<HTMLDivElement | null>(null);
  const globeInstanceRef = useRef<GlobeInstance | null>(null);
  const arcGroupRef = useRef<THREE.Group | null>(null);
  const arcMeshMapRef = useRef<Map<string, THREE.Mesh>>(new Map());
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
  const [hoverTooltip, setHoverTooltip] = useState<HoverTooltip | null>(null);

  modeRef.current = mode;

  // Load vector country boundaries (GeoJSON)
  useEffect(() => {
    fetch('https://cdn.jsdelivr.net/gh/vasturiano/globe.gl/example/datasets/ne_110m_admin_0_countries.geojson')
      .then((res) => res.json())
      .then((data) => setCountries(data))
      .catch((err) => console.warn('Could not load country polygons, using fallback', err));
  }, []);

  // Initialize WebGL Scene, custom tilted-arc group, and raycast hover listener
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

      // Disable built-in planar arcs (rendered via tilted Three.js TubeGeometry group instead)
      .arcsData([])

      // Points config (exact host + city coordinates)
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

    // Dedicated Three.js group for tilted exact-anchor arcs
    const arcGroup = new THREE.Group();
    arcGroup.name = 'netmon-tilted-arcs';
    scene.add(arcGroup);
    arcGroupRef.current = arcGroup;

    const initialView = { lat: hostLocation.lat, lng: hostLocation.lng, altitude: 2.1 };
    currentCamRef.current = initialView;
    globe.pointOfView(initialView, 1200);

    const controls = globe.controls();
    if (controls) {
      controls.enableDamping = true;
      controls.dampingFactor = 0.05;
      controls.autoRotate = false;
    }

    // Raycaster hover tooltips for tilted arcs
    const raycaster = new THREE.Raycaster();
    const pointerNdc = new THREE.Vector2();

    const onPointerMove = (e: PointerEvent) => {
      if (isUserInteractingRef.current || arcGroup.children.length === 0) {
        setHoverTooltip((prev) => (prev ? null : prev));
        return;
      }

      const rect = container.getBoundingClientRect();
      pointerNdc.x = ((e.clientX - rect.left) / rect.width) * 2 - 1;
      pointerNdc.y = -((e.clientY - rect.top) / rect.height) * 2 + 1;

      raycaster.setFromCamera(pointerNdc, globe.camera());
      const hits = raycaster.intersectObjects(arcGroup.children, false);

      if (hits.length > 0) {
        const meta = hits[0].object.userData as ArcMeshMeta | undefined;
        if (meta?.tooltip) {
          setHoverTooltip({ html: meta.tooltip, x: e.clientX, y: e.clientY });
          return;
        }
      }

      setHoverTooltip((prev) => (prev ? null : prev));
    };

    const onPointerLeave = () => {
      setHoverTooltip(null);
    };

    const handleResize = () => {
      if (globeInstanceRef.current) {
        globeInstanceRef.current
          .width(window.innerWidth)
          .height(window.innerHeight);
      }
    };

    container.addEventListener('pointermove', onPointerMove);
    container.addEventListener('pointerleave', onPointerLeave);
    window.addEventListener('resize', handleResize);

    return () => {
      window.removeEventListener('resize', handleResize);
      container.removeEventListener('pointermove', onPointerMove);
      container.removeEventListener('pointerleave', onPointerLeave);
      disposeGroup(arcGroup);
      scene.remove(arcGroup);
      arcGroupRef.current = null;
      arcMeshMapRef.current.clear();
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
      setHoverTooltip(null);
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

  // Update tilted arcs (rebuild on structural change, update opacity/tooltip in-place on ticks)
  useEffect(() => {
    const globe = globeInstanceRef.current;
    const arcGroup = arcGroupRef.current;
    if (!globe || !arcGroup) return;

    sweepEnvelopeRef.current = computeSweepEnvelope(hostLocation, arcs);

    const now = Date.now();
    const hostTooltip = `<b>[HOST STATION]</b><br/>Lat: ${hostLocation.lat}, Lng: ${hostLocation.lng}`;

    const arcsStructKey = `${mode}|${arcs.map((a) => `${a.key}:${a.connectionCount}:${a.isDecaying ? 1 : 0}`).sort().join('|')}`;
    const structChanged = arcsStructKey !== lastArcsStructKeyRef.current;

    if (structChanged) {
      lastArcsStructKeyRef.current = arcsStructKey;
      lastDynamicUpdateRef.current = now;
      populateArcGroup(globe, arcGroup, arcMeshMapRef.current, arcs, mode);
    } else if (now - lastDynamicUpdateRef.current >= DYNAMIC_UPDATE_INTERVAL_MS) {
      lastDynamicUpdateRef.current = now;
      arcs.forEach((arc) => {
        const mesh = arcMeshMapRef.current.get(arc.key);
        if (!mesh) return;
        const startRgba = parseRgba(arc.color[0]);
        const endRgba = parseRgba(arc.color[1]);
        applyTubeGradient(mesh.geometry as THREE.TubeGeometry, startRgba.color, endRgba.color);
        const mat = mesh.material as THREE.MeshBasicMaterial;
        mat.opacity = Math.max(startRgba.alpha, endRgba.alpha);
        (mesh.userData as ArcMeshMeta).tooltip = formatArcTooltip(arc);
      });
    }

    if (structChanged || now - lastDynamicUpdateRef.current === 0) {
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

      globe.pointsData(scaledPoints);
    }

    // City Labels: hidden in Display Mode; persistent and deduplicated in Analyze Mode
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

    // Radar Ripple Rings: rebuild only when active coordinates or mode change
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
    <>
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
      {hoverTooltip && (
        <div
          style={{
            position: 'fixed',
            left: hoverTooltip.x + 14,
            top: hoverTooltip.y + 14,
            pointerEvents: 'none',
            backgroundColor: 'rgba(15, 23, 42, 0.92)',
            border: '1px solid rgba(56, 189, 248, 0.35)',
            borderRadius: '6px',
            padding: '8px 10px',
            color: '#f8fafc',
            fontFamily: 'monospace',
            fontSize: '11px',
            lineHeight: 1.45,
            zIndex: 50,
            maxWidth: '280px',
            boxShadow: '0 8px 24px rgba(0, 0, 0, 0.45)',
          }}
          dangerouslySetInnerHTML={{ __html: hoverTooltip.html }}
        />
      )}
    </>
  );
};
INNER_EOF

echo "Done. ${TARGET_FILE} updated successfully."
