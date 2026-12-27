/**
 * @file NetworkGlobe.tsx
 * @brief WebGL 3D globe built on `globe.gl` and Three.js rendering vector country polygons,
 *        exact-anchor tilted 3D arc bundles, city labels, ripple rings, click-to-inspect/focus
 *        handlers, frosted glass hover tooltips, and Display Mode camera sweep.
 */
import React, { useEffect, useRef, useState } from 'react';
import * as THREE from 'three';
import Globe from 'globe.gl';
import type { GlobeInstance } from 'globe.gl';
import type {
  AppMode,
  CameraFocusTarget,
  GlobeArc,
  GlobePoint,
  InspectionSelection,
} from '../types/telemetry';
import {
  classifyPort,
  escapeHtml,
  formatByteCount,
  formatByteRate,
} from '../utils/telemetryModel';

/** Props accepted by `NetworkGlobe`. */
interface NetworkGlobeProps {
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
  cameraFocusTarget?: CameraFocusTarget | null;
  onInspectTarget?: (selection: InspectionSelection) => void;
  onFocusHost?: () => void;
}

/** Internal datum passed to `globe.gl`'s `ringsData` layer. */
interface RingData {
  lat: number;
  lng: number;
  color: string;
}

/** Internal datum passed to `globe.gl`'s `labelsData` layer (Analyze Mode only). */
interface CityLabel {
  lat: number;
  lng: number;
  text: string;
  tooltip: string;
  color: string;
  coordKey: string;
  city: string;
  country: string;
  isHost?: boolean;
}

/** Camera oscillation bounds computed from the active host-to-destination geographic span. */
interface SweepEnvelope {
  centerLat: number;
  centerOffsetLng: number;
  halfSpanLng: number;
  altitude: number;
}

/** Metadata stored on each arc mesh's `userData` for Three.js raycast hover/click inspection. */
interface ArcMeshMeta {
  key: string;
  tooltip: string;
  selection: InspectionSelection;
}

/** Cursor-anchored floating tooltip state for custom Three.js arc meshes. */
interface HoverTooltip {
  html: string;
  x: number;
  y: number;
}

/** Parsed CSS RGB/RGBA color and normalized alpha (`0.0`–`1.0`). */
interface ParsedRgba {
  color: THREE.Color;
  alpha: number;
}

/** Minimum interval between in-place arc opacity/gradient refreshes during steady ticks. */
const DYNAMIC_UPDATE_INTERVAL_MS = 120;
/** Full sinusoidal left-right-left sweep period in Display Mode. */
const SWEEP_PERIOD_SECONDS = 26;
const SWEEP_OMEGA = (2 * Math.PI) / SWEEP_PERIOD_SECONDS;
/** Idle delay before Display Mode camera sweep resumes after user drag or wheel input. */
const SWEEP_RESUME_DELAY_MS = 4500;
/** Caps longitude offset so one distant outlier does not sweep the camera behind the globe. */
const MAX_CLAMPED_DELTA_LNG = 90;
/** Maximum pointer travel (px) treated as a click rather than an orbit drag. */
const CLICK_DRAG_THRESHOLD_PX = 5;
const TUBULAR_SEGMENTS = 44;
const RADIAL_SEGMENTS = 8;

/** Wraps signed longitude delta relative to `originLng` into `[-180, 180]` to avoid antimeridian jumps. */
function wrapDeltaLng(targetLng: number, originLng: number): number {
  return ((targetLng - originLng + 540) % 360) - 180;
}

/** Clamps `value` inclusively to `[min, max]`. */
function clamp(value: number, min: number, max: number): number {
  return Math.min(max, Math.max(min, value));
}

/** Parses `rgb(...)` / `rgba(...)` strings into a Three.js `Color` and scalar alpha; falls back to cyan on mismatch. */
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

/** Converts hook stroke weight (`0.8`–`6.0`) into Three.js tube radius on a `globeRadius ≈ 100` sphere. */
function computeTubeRadius(rawStroke: number, mode: AppMode): number {
  if (mode === 'display') {
    return clamp(rawStroke * 0.24, 0.34, 1.15);
  }
  return clamp(rawStroke * 0.11, 0.15, 0.62);
}

/** Maps thermal share to the tooltip indicator dot hex color. */
function getThermalDotHex(share: number): string {
  if (share < 0.05) return '#38bdf8';
  if (share < 0.20) return '#fbbf24';
  return '#f43f5e';
}

/** Builds an `InspectionSelection` descriptor from a `GlobeArc`. */
function buildArcSelection(arc: GlobeArc): InspectionSelection {
  return {
    coordKey: `${arc.endLat.toFixed(3)},${arc.endLng.toFixed(3)}`,
    socketKey: arc.connectionCount === 1 && !arc.key.startsWith('trunk-') ? arc.key : undefined,
    lat: arc.endLat,
    lng: arc.endLng,
    city: arc.city,
    country: arc.country,
  };
}

/** Builds escaped frosted-glass tooltip HTML matching the NETMON Cyber-NOC design system. */
function formatArcTooltip(arc: GlobeArc): string {
  const city = escapeHtml(arc.city || 'Unknown');
  const country = escapeHtml(arc.country || '??');
  const orgSummary =
    arc.orgs.length > 0
      ? arc.orgs.slice(0, 2).join(', ') + (arc.orgs.length > 2 ? ` +${arc.orgs.length - 2}` : '')
      : 'Unknown ASN';
  const dotColor = getThermalDotHex(arc.trafficShare);
  const portBadge = arc.connectionCount === 1 ? classifyPort(arc.destPort) : null;
  const badgeHtml = portBadge
    ? `<span class="nm-port-badge nm-port-badge--${portBadge.severity}">${escapeHtml(portBadge.label)}</span>`
    : '';
  const procLine =
    arc.connectionCount > 1
      ? `[TRUNK ×${arc.connectionCount}] ${escapeHtml(arc.process)}`
      : `[${escapeHtml(arc.process)}] ${escapeHtml(arc.destIp)}:${arc.destPort}`;
  const status = arc.isDecaying ? ' <i>(Terminating...)</i>' : '';
  const metrics = `${formatByteCount(arc.totalBytes)} · ${formatByteRate(arc.bytesPerSec)} (${(arc.trafficShare * 100).toFixed(1)}%)${status}`;

  return [
    `<div class="nm-tooltip-head">`,
    `<span class="nm-tooltip-title">${city}, ${country}</span>`,
    `<span class="nm-tooltip-dot-wrap">${badgeHtml}<span class="nm-tooltip-dot${portBadge ? ' nm-tooltip-dot--risk' : ''}" style="background:${dotColor}"></span></span>`,
    `</div>`,
    `<div class="nm-tooltip-proc">${procLine}</div>`,
    `<div class="nm-tooltip-asn">${escapeHtml(orgSummary)}</div>`,
    `<div class="nm-tooltip-metrics">${metrics}</div>`,
  ].join('');
}

/** Computes the Display Mode camera center, horizontal sway amplitude, and zoom altitude from active arcs. */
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

/** Writes a linear start-to-end RGB vertex color gradient along the rings of a `TubeGeometry`. */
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

/** Removes all child meshes from `group` and disposes their GPU geometries and materials. */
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

/**
 * Builds a tilted 3D `CubicBezierCurve3` pinned to the exact start/end surface coordinates.
 * Built-in `globe.gl` `arcsData` cannot roll out of the vertical Great-Circle plane, so custom
 * Three.js curves are used to separate parallel exploded arcs without shifting endpoints.
 */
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
  // On a sphere, the chord midpoint vector is already orthogonal to the chord axis.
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

  // Cubic Bezier midpoint only reaches 0.75 * controlHeight above the chord midpoint,
  // and very long arcs need control points closer to the endpoints to avoid dipping underground.
  const midRatio = clamp(mid.length() / R, 0, 1);
  const endLerp = clamp(0.06 + 0.22 * midRatio, 0.06, 0.28);

  const minClearance = Math.max(0.12 * R, apexAltitudeFraction * R);
  const neededRadialLift = Math.max(0, R - mid.length()) + minClearance;
  let controlHeight = clamp(
    (neededRadialLift * (4 / 3)) / Math.max(0.45, Math.cos(tiltRad)),
    0.14 * R,
    2.80 * R
  );

  const pA = startV.clone().lerp(endV, endLerp);
  const pB = startV.clone().lerp(endV, 1 - endLerp);

  const makeCurve = (h: number) =>
    new THREE.CubicBezierCurve3(
      startV,
      pA.clone().addScaledVector(archDir, h),
      pB.clone().addScaledVector(archDir, h),
      endV
    );

  // Guarantee clearance along the entire span even on near-antipodal routes.
  let curve = makeCurve(controlHeight);
  const minAllowedRadius = R * 1.035;
  for (let pass = 0; pass < 3; pass += 1) {
    let minSampleR = Infinity;
    for (const t of [0.1, 0.2, 0.35, 0.5, 0.65, 0.8, 0.9]) {
      const r = curve.getPoint(t).length();
      if (r < minSampleR) minSampleR = r;
    }
    if (minSampleR >= minAllowedRadius) break;
    controlHeight = Math.min(3.2 * R, controlHeight + (minAllowedRadius - minSampleR) * 1.5);
    curve = makeCurve(controlHeight);
  }

  return curve;
}

/**
 * Rebuilds the `netmon-tilted-arcs` mesh group whenever arc topology, counts, decay flags, or mode change.
 * Parallel arcs sharing a destination are sorted deterministically, stepped in height, and leaned
 * outward proportionally less as height rises (tallest arc is always strictly vertical at 0°).
 */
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

    // Deterministic ordering so sockets keep stable lanes as peers open/close
    destArcs.sort((a, b) => a.key.localeCompare(b.key));

    // Max outward tilt from vertical (applied to lowest arcs; tallest arc is always 0°)
    let maxTiltDeg = 0;
    if (count === 2) {
      maxTiltDeg = 28;
    } else if (count === 3) {
      maxTiltDeg = 38;
    } else if (count > 3) {
      maxTiltDeg = 52;
    }

    // Distinct stepped heights across the bundle (always visible even for 2 arcs)
    const minAlt = mode === 'display' ? 0.16 : 0.12;
    const maxAlt = mode === 'display' ? 0.56 : 0.48;
    const maxStep = mode === 'display' ? 0.18 : 0.16;
    const centerAlt = mode === 'display' ? 0.34 : 0.25;
    const totalSpan = count > 1 ? Math.min(maxAlt - minAlt, (count - 1) * maxStep) : 0;
    const stepAlt = count > 1 ? totalSpan / (count - 1) : 0;
    const startAlt = clamp(centerAlt - totalSpan / 2, minAlt, maxAlt - totalSpan);

    destArcs.forEach((arc, idx) => {
      // Higher arcs lean less; the tallest arc rises strictly vertically (0°)
      const heightProgress = count > 1 ? idx / (count - 1) : 1;
      const side = idx % 2 === 0 ? -1 : 1;
      const tiltDeg = side * (1 - heightProgress) * maxTiltDeg;
      const tiltRad = (tiltDeg * Math.PI) / 180;
      const apexAlt = count === 1 ? baseAlt : clamp(startAlt + idx * stepAlt, minAlt, maxAlt);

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
        selection: buildArcSelection(arc),
      } satisfies ArcMeshMeta;

      group.add(mesh);
      meshMap.set(arc.key, mesh);
    });
  });
}

/**
 * Full-viewport 3D network topology globe.
 * Keeps `labelsData` and `ringsData` decoupled from steady ticks to prevent mesh teardown flicker,
 * and drives the Display Mode camera sweep via `requestAnimationFrame` outside React state.
 */
export const NetworkGlobe: React.FC<NetworkGlobeProps> = ({
  mode,
  arcs,
  points,
  hostLocation,
  cameraFocusTarget,
  onInspectTarget,
  onFocusHost,
}) => {
  const containerRef = useRef<HTMLDivElement | null>(null);
  const globeInstanceRef = useRef<GlobeInstance | null>(null);
  const arcGroupRef = useRef<THREE.Group | null>(null);
  const arcMeshMapRef = useRef<Map<string, THREE.Mesh>>(new Map());
  const modeRef = useRef<AppMode>(mode);
  const hostLocationRef = useRef(hostLocation);
  const onInspectTargetRef = useRef(onInspectTarget);
  const onFocusHostRef = useRef(onFocusHost);
  const lastHostKeyRef = useRef<string>(`${hostLocation.lat.toFixed(2)},${hostLocation.lng.toFixed(2)}`);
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

  useEffect(() => {
    modeRef.current = mode;
    hostLocationRef.current = hostLocation;
    onInspectTargetRef.current = onInspectTarget;
    onFocusHostRef.current = onFocusHost;
  }, [mode, hostLocation, onInspectTarget, onFocusHost]);

  // Load vector country boundaries (GeoJSON)
  useEffect(() => {
    fetch('https://cdn.jsdelivr.net/gh/vasturiano/globe.gl/example/datasets/ne_110m_admin_0_countries.geojson')
      .then((res) => res.json())
      .then((data) => setCountries(data))
      .catch((err) => console.warn('Could not load country polygons, using fallback', err));
  }, []);

  // Initialize WebGL Scene, custom tilted-arc group, and raycast hover/click listeners
  useEffect(() => {
    const container = containerRef.current;
    const arcMeshMap = arcMeshMapRef.current;
    if (!container) return;

    // Workaround: handle Vite ESM/CJS interop where `globe.gl` may wrap the constructor on `.default`.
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
      .width(Math.max(1, container.clientWidth || window.innerWidth))
      .height(Math.max(1, container.clientHeight || window.innerHeight))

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
      .onPointClick((d: object) => {
        if (modeRef.current !== 'analyze') return;
        const point = d as GlobePoint;
        if (point.isHost) {
          onFocusHostRef.current?.();
          return;
        }
        if (point.coordKey) {
          onInspectTargetRef.current?.({
            coordKey: point.coordKey,
            lat: point.lat,
            lng: point.lng,
            city: point.city || '',
            country: point.country || '',
          });
        }
      })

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
      .onLabelClick((d: object) => {
        if (modeRef.current !== 'analyze') return;
        const label = d as CityLabel;
        if (label.isHost) {
          onFocusHostRef.current?.();
          return;
        }
        onInspectTargetRef.current?.({
          coordKey: label.coordKey,
          lat: label.lat,
          lng: label.lng,
          city: label.city,
          country: label.country,
        });
      })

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

    const initHost = hostLocationRef.current;
    const initialView = { lat: initHost.lat, lng: initHost.lng, altitude: 2.1 };
    currentCamRef.current = initialView;
    globe.pointOfView(initialView, 1200);

    const controls = globe.controls();
    if (controls) {
      controls.enableDamping = true;
      controls.dampingFactor = 0.05;
      controls.autoRotate = false;
    }

    // Raycaster hover tooltips & click-to-inspect for tilted arcs
    const raycaster = new THREE.Raycaster();
    const pointerNdc = new THREE.Vector2();
    let pointerDownPos: { x: number; y: number } | null = null;

    const raycastArcs = (clientX: number, clientY: number) => {
      const rect = container.getBoundingClientRect();
      if (rect.width <= 0 || rect.height <= 0) return [];
      pointerNdc.x = ((clientX - rect.left) / rect.width) * 2 - 1;
      pointerNdc.y = -((clientY - rect.top) / rect.height) * 2 + 1;
      raycaster.setFromCamera(pointerNdc, globe.camera());
      return raycaster.intersectObjects(arcGroup.children, false);
    };

    const onPointerDown = (e: PointerEvent) => {
      if (e.button === 0) {
        pointerDownPos = { x: e.clientX, y: e.clientY };
      }
    };

    const onPointerUp = (e: PointerEvent) => {
      if (e.button !== 0 || !pointerDownPos) return;
      const dx = e.clientX - pointerDownPos.x;
      const dy = e.clientY - pointerDownPos.y;
      pointerDownPos = null;

      // Ignore drag-to-orbit gestures; only trigger inspection on deliberate clicks.
      if (Math.hypot(dx, dy) > CLICK_DRAG_THRESHOLD_PX) return;
      if (modeRef.current !== 'analyze' || arcGroup.children.length === 0) return;

      const hits = raycastArcs(e.clientX, e.clientY);
      if (hits.length > 0) {
        const meta = hits[0].object.userData as ArcMeshMeta | undefined;
        if (meta?.selection) {
          onInspectTargetRef.current?.(meta.selection);
        }
      }
    };

    const onPointerMove = (e: PointerEvent) => {
      if (isUserInteractingRef.current || arcGroup.children.length === 0) {
        container.style.cursor = '';
        setHoverTooltip((prev) => (prev ? null : prev));
        return;
      }

      const hits = raycastArcs(e.clientX, e.clientY);
      if (hits.length > 0) {
        const meta = hits[0].object.userData as ArcMeshMeta | undefined;
        if (meta?.tooltip) {
          container.style.cursor = modeRef.current === 'analyze' ? 'pointer' : '';
          setHoverTooltip({ html: meta.tooltip, x: e.clientX, y: e.clientY });
          return;
        }
      }

      container.style.cursor = '';
      setHoverTooltip((prev) => (prev ? null : prev));
    };

    const onPointerLeave = () => {
      pointerDownPos = null;
      container.style.cursor = '';
      setHoverTooltip(null);
    };

    const syncSize = () => {
      if (!globeInstanceRef.current) return;
      const rect = container.getBoundingClientRect();
      const width = Math.max(1, Math.floor(rect.width));
      const height = Math.max(1, Math.floor(rect.height));
      globeInstanceRef.current.width(width).height(height);
    };

    // Track the parent pane size so opening/closing drawers or docks keeps the globe centered.
    const resizeObserver = new ResizeObserver(() => {
      syncSize();
    });
    resizeObserver.observe(container);

    container.addEventListener('pointerdown', onPointerDown);
    container.addEventListener('pointerup', onPointerUp);
    container.addEventListener('pointermove', onPointerMove);
    container.addEventListener('pointerleave', onPointerLeave);
    window.addEventListener('resize', syncSize);
    syncSize();

    return () => {
      resizeObserver.disconnect();
      window.removeEventListener('resize', syncSize);
      container.removeEventListener('pointerdown', onPointerDown);
      container.removeEventListener('pointerup', onPointerUp);
      container.removeEventListener('pointermove', onPointerMove);
      container.removeEventListener('pointerleave', onPointerLeave);
      container.style.cursor = '';
      disposeGroup(arcGroup);
      scene.remove(arcGroup);
      arcGroupRef.current = null;
      arcMeshMap.clear();
      container.innerHTML = '';
      globeInstanceRef.current = null;
    };
    // Intentionally run once on mount; dynamic host_info updates move markers/camera without WebGL teardown.
  }, []);

  // Imperative click-to-focus camera zoom in Analyze Mode
  useEffect(() => {
    const globe = globeInstanceRef.current;
    if (!globe || !cameraFocusTarget || modeRef.current !== 'analyze') return;

    globe.pointOfView(
      {
        lat: cameraFocusTarget.lat,
        lng: cameraFocusTarget.lng,
        altitude: cameraFocusTarget.altitude ?? 1.25,
      },
      850
    );
  }, [cameraFocusTarget]);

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

      const hostNow = hostLocationRef.current;
      globe.pointOfView({ lat: hostNow.lat, lng: hostNow.lng, altitude: 2.0 }, 900);
      return;
    }

    const hostNow = hostLocationRef.current;
    const pose = globe.pointOfView();
    currentCamRef.current = {
      lat: Number.isFinite(pose.lat) ? pose.lat : hostNow.lat,
      lng: Number.isFinite(pose.lng) ? pose.lng : hostNow.lng,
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
      // Clamp dt so resuming from a backgrounded browser tab never snaps the camera.
      const dt = Math.min(0.1, Math.max(0, (ts - lastTs) / 1000));
      lastTs = ts;

      if (!isUserInteractingRef.current && ts >= resumeAtRef.current) {
        const env = sweepEnvelopeRef.current;
        sweepPhaseRef.current += dt * SWEEP_OMEGA;

        const targetLng =
          hostLocationRef.current.lng +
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
  }, [mode]);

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

    const hostKey = `${hostLocation.lat.toFixed(2)},${hostLocation.lng.toFixed(2)}`;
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

    const arcsStructKey = `${mode}|${hostKey}|${arcs.map((a) => `${a.key}:${a.connectionCount}:${a.isDecaying ? 1 : 0}:${Math.round(a.stroke * 2)}`).sort().join('|')}`;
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
        const meta = mesh.userData as ArcMeshMeta;
        meta.tooltip = formatArcTooltip(arc);
        meta.selection = buildArcSelection(arc);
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
          isHost: true,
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
          text: hostLabelText,
          tooltip: hostTooltip,
          color: 'rgba(56, 189, 248, 0.98)',
          coordKey: `${hostLocation.lat.toFixed(3)},${hostLocation.lng.toFixed(3)}`,
          city: hostLocation.city || 'Host',
          country: hostLocation.country || '',
          isHost: true,
        },
      ];
      const labelKeyParts: string[] = [mode, hostKey, hostLabelText];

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
          coordKey: `${arc.endLat.toFixed(3)},${arc.endLng.toFixed(3)}`,
          city: arc.city,
          country: arc.country,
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

    const ringsKey = `${mode}|${hostKey}|${Array.from(ringCoordSet).sort().join('|')}`;
    if (ringsKey !== lastRingsKeyRef.current) {
      lastRingsKeyRef.current = ringsKey;
      globe.ringsData(rings);
    }
  }, [arcs, points, hostLocation, mode]);

  const tooltipLeft = hoverTooltip ? Math.min(hoverTooltip.x + 14, window.innerWidth - 310) : 0;
  const tooltipTop = hoverTooltip ? Math.min(hoverTooltip.y + 14, window.innerHeight - 130) : 0;

  return (
    <>
      <div
        ref={containerRef}
        style={{
          position: 'relative',
          width: '100%',
          height: '100%',
          overflow: 'hidden',
          backgroundColor: '#030712',
        }}
      />
      {hoverTooltip && (
        <div
          className="nm-tooltip"
          style={{ left: tooltipLeft, top: tooltipTop }}
          dangerouslySetInnerHTML={{ __html: hoverTooltip.html }}
        />
      )}
    </>
  );
};
