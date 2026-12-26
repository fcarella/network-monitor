#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="${SCRIPT_DIR}/../src/components"
TARGET_FILE="${TARGET_DIR}/NetworkGlobe.tsx"

mkdir -p "${TARGET_DIR}"

echo "Updating ${TARGET_FILE} with scaled arcs, stable labels, and reliable hover tooltips..."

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

const DYNAMIC_UPDATE_INTERVAL_MS = 150;

function escapeHtml(value: string): string {
  return value
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

// Convert hook stroke weight (0.8–6.0) into sane globe.gl angular degrees (0.20°–1.10°)
function scaleArcStroke(rawStroke: number): number {
  return Number(Math.min(1.1, Math.max(0.2, rawStroke * 0.18)).toFixed(2));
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

export const NetworkGlobe: React.FC<NetworkGlobeProps> = ({
  mode,
  arcs,
  points,
  hostLocation,
}) => {
  const containerRef = useRef<HTMLDivElement | null>(null);
  const globeInstanceRef = useRef<GlobeInstance | null>(null);
  const lastLabelsKeyRef = useRef<string>('');
  const lastRingsKeyRef = useRef<string>('');
  const lastArcsStructKeyRef = useRef<string>('');
  const lastDynamicUpdateRef = useRef<number>(0);

  const [countries, setCountries] = useState<{ features: object[] }>({ features: [] });

  // Load vector country boundaries (GeoJSON)
  useEffect(() => {
    fetch('https://cdn.jsdelivr.net/gh/vasturiano/globe.gl/example/datasets/ne_110m_admin_0_countries.geojson')
      .then((res) => res.json())
      .then((data) => setCountries(data))
      .catch((err) => console.warn('Could not load country polygons, using fallback', err));
  }, []);

  // Initialize WebGL Scene and layer accessors once
  useEffect(() => {
    if (!containerRef.current) return;

    const GlobeConstructor = (Globe as unknown as { default?: unknown }).default || Globe;
    let globe: GlobeInstance;

    try {
      if (typeof GlobeConstructor === 'function') {
        try {
          globe = (GlobeConstructor as () => { (el: HTMLElement): GlobeInstance })()(containerRef.current);
        } catch {
          globe = new (GlobeConstructor as { new(el: HTMLElement): GlobeInstance })(containerRef.current);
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
      .atmosphereAltitude(0.24)
      .width(window.innerWidth)
      .height(window.innerHeight)

      // Arcs config
      .arcsTransitionDuration(0)
      .arcStartLat((d: object) => (d as GlobeArc).startLat)
      .arcStartLng((d: object) => (d as GlobeArc).startLng)
      .arcEndLat((d: object) => (d as GlobeArc).endLat)
      .arcEndLng((d: object) => (d as GlobeArc).endLng)
      .arcColor((d: object) => (d as GlobeArc).color)
      .arcAltitude(0.26)
      .arcStroke((d: object) => scaleArcStroke((d as GlobeArc).stroke))
      .arcLabel((d: object) => formatArcTooltip(d as GlobeArc))

      // Points config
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

    globe.pointOfView(
      { lat: hostLocation.lat, lng: hostLocation.lng, altitude: 2.1 },
      1200
    );

    const handleResize = () => {
      if (globeInstanceRef.current && containerRef.current) {
        globeInstanceRef.current
          .width(window.innerWidth)
          .height(window.innerHeight);
      }
    };

    window.addEventListener('resize', handleResize);

    return () => {
      window.removeEventListener('resize', handleResize);
      if (containerRef.current) {
        containerRef.current.innerHTML = '';
      }
      globeInstanceRef.current = null;
    };
  }, [hostLocation.lat, hostLocation.lng]);

  // Toggle cinematic auto-rotation based on AppMode
  useEffect(() => {
    const globe = globeInstanceRef.current;
    if (!globe) return;

    const controls = globe.controls();
    if (controls) {
      controls.enableDamping = true;
      controls.dampingFactor = 0.05;

      if (mode === 'display') {
        controls.autoRotate = true;
        controls.autoRotateSpeed = 0.5;
        globe.pointOfView({ lat: hostLocation.lat, lng: hostLocation.lng, altitude: 2.4 }, 1400);
      } else {
        controls.autoRotate = false;
        globe.pointOfView({ lat: hostLocation.lat, lng: hostLocation.lng, altitude: 2.0 }, 900);
      }
    }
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

  // Update Arcs/Points (throttled for ticks), Labels & Rings (only on structural change)
  useEffect(() => {
    const globe = globeInstanceRef.current;
    if (!globe) return;

    const now = Date.now();
    const hostTooltip = `<b>[HOST STATION]</b><br/>Lat: ${hostLocation.lat}, Lng: ${hostLocation.lng}`;

    // 1. Arcs & Points: immediate on open/close/mode change, throttled to 150ms during ticks
    const arcsStructKey = `${mode}|${arcs.map((a) => `${a.key}:${a.connectionCount}:${a.isDecaying ? 1 : 0}`).sort().join('|')}`;
    const structChanged = arcsStructKey !== lastArcsStructKeyRef.current;

    if (structChanged || now - lastDynamicUpdateRef.current >= DYNAMIC_UPDATE_INTERVAL_MS) {
      lastArcsStructKeyRef.current = arcsStructKey;
      lastDynamicUpdateRef.current = now;

      const scaledPoints: GlobePoint[] = [
        {
          lat: hostLocation.lat,
          lng: hostLocation.lng,
          size: 0.45,
          color: 'rgba(56, 189, 248, 1.0)',
          connectionCount: 1,
          label: hostTooltip,
        },
        ...points.map((p) => ({
          ...p,
          size: Math.min(0.6, Math.max(0.22, p.size * 0.6)),
        })),
      ];

      globe.arcsData(arcs);
      globe.pointsData(scaledPoints);
    }

    // 2. City Labels: rebuild ONLY when destinations, trunk counts, or mode change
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
    const labelColor = mode === 'display' ? 'rgba(226, 232, 240, 0.78)' : 'rgba(248, 250, 252, 0.95)';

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
        color: labelColor,
      });
    });

    const labelsKey = labelKeyParts.sort().join('|');
    if (labelsKey !== lastLabelsKeyRef.current) {
      lastLabelsKeyRef.current = labelsKey;
      globe
        .labelSize(mode === 'display' ? 0.8 : 1.05)
        .labelsData(cityLabels);
    }

    // 3. Radar Ripple Rings: rebuild ONLY when active coordinates change
    const ringCoordSet = new Set<string>();
    const rings: RingData[] = [
      { lat: hostLocation.lat, lng: hostLocation.lng, color: 'rgba(56, 189, 248, 0.9)' },
    ];

    points.forEach((p) => {
      const coordKey = `${p.lat.toFixed(2)},${p.lng.toFixed(2)}`;
      if (ringCoordSet.has(coordKey)) return;
      ringCoordSet.add(coordKey);
      rings.push({ lat: p.lat, lng: p.lng, color: p.color });
    });

    const ringsKey = Array.from(ringCoordSet).sort().join('|');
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
