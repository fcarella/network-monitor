#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="${SCRIPT_DIR}/../src/components"
TARGET_FILE="${TARGET_DIR}/NetworkGlobe.tsx"

mkdir -p "${TARGET_DIR}"

echo "Updating ${TARGET_FILE} with arc tooltips, persistent city labels, and zero-jitter transitions..."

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

function escapeHtml(value: string): string {
  return value
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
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
  const [countries, setCountries] = useState<{ features: object[] }>({ features: [] });

  // Load vector country boundaries (GeoJSON)
  useEffect(() => {
    fetch('https://cdn.jsdelivr.net/gh/vasturiano/globe.gl/example/datasets/ne_110m_admin_0_countries.geojson')
      .then((res) => res.json())
      .then((data) => setCountries(data))
      .catch((err) => console.warn('Could not load country polygons, using fallback', err));
  }, []);

  // Initialize WebGL Scene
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

    globe
      .backgroundColor('#030712')
      .showAtmosphere(true)
      .atmosphereColor('#0ea5e9')
      .atmosphereAltitude(0.24)
      .width(window.innerWidth)
      .height(window.innerHeight);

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

  // Update Arcs, Destination Markers, City Labels, and Radar Ripple Rings
  useEffect(() => {
    if (!globeInstanceRef.current) return;

    const globe = globeInstanceRef.current;
    const hostTooltip = `<b>[HOST STATION]</b><br/>Lat: ${hostLocation.lat}, Lng: ${hostLocation.lng}`;

    const allPoints: GlobePoint[] = [
      {
        lat: hostLocation.lat,
        lng: hostLocation.lng,
        size: 0.6,
        color: 'rgba(56, 189, 248, 1.0)',
        connectionCount: 1,
        label: hostTooltip,
      },
      ...points,
    ];

    const rings: RingData[] = [
      { lat: hostLocation.lat, lng: hostLocation.lng, color: 'rgba(56, 189, 248, 0.9)' },
      ...points.map((p) => ({ lat: p.lat, lng: p.lng, color: p.color })),
    ];

    // Deduplicated floating city labels (prevents stacking in Exploded Mode)
    const labelColor = mode === 'display' ? 'rgba(226, 232, 240, 0.72)' : 'rgba(248, 250, 252, 0.92)';
    const seenCoords = new Set<string>();
    const cityLabels: CityLabel[] = [
      {
        lat: hostLocation.lat,
        lng: hostLocation.lng,
        text: 'HOST',
        tooltip: hostTooltip,
        color: 'rgba(56, 189, 248, 0.95)',
      },
    ];

    arcs.forEach((arc) => {
      const coordKey = `${arc.endLat.toFixed(2)},${arc.endLng.toFixed(2)}`;
      if (seenCoords.has(coordKey)) return;
      seenCoords.add(coordKey);

      const cityName = arc.city || arc.country || arc.destIp;
      const suffix = arc.connectionCount > 1 ? ` (×${arc.connectionCount})` : '';

      cityLabels.push({
        lat: arc.endLat,
        lng: arc.endLng,
        text: `${cityName}${suffix}`,
        tooltip: formatArcTooltip(arc),
        color: labelColor,
      });
    });

    globe
      // 1. Arcs: Solid conduits with hover tooltips and zero transition restart jitter
      .arcsData(arcs)
      .arcsTransitionDuration(0)
      .arcStartLat((d: object) => (d as GlobeArc).startLat)
      .arcStartLng((d: object) => (d as GlobeArc).startLng)
      .arcEndLat((d: object) => (d as GlobeArc).endLat)
      .arcEndLng((d: object) => (d as GlobeArc).endLng)
      .arcColor((d: object) => (d as GlobeArc).color)
      .arcAltitude(0.28)
      .arcStroke((d: object) => (d as GlobeArc).stroke)
      .arcLabel((d: object) => formatArcTooltip(d as GlobeArc))

      // 2. Point Markers: Slightly elevated above polygon cap
      .pointsData(allPoints)
      .pointsTransitionDuration(0)
      .pointLat((d: object) => (d as GlobePoint).lat)
      .pointLng((d: object) => (d as GlobePoint).lng)
      .pointColor((d: object) => (d as GlobePoint).color)
      .pointRadius((d: object) => (d as GlobePoint).size)
      .pointAltitude(0.02)
      .pointLabel((d: object) => (d as GlobePoint).label)

      // 3. Persistent Floating City Labels above endpoints
      .labelsData(cityLabels)
      .labelsTransitionDuration(0)
      .labelLat((d: object) => (d as CityLabel).lat)
      .labelLng((d: object) => (d as CityLabel).lng)
      .labelText((d: object) => (d as CityLabel).text)
      .labelColor((d: object) => (d as CityLabel).color)
      .labelAltitude(0.03)
      .labelSize(mode === 'display' ? 0.48 : 0.58)
      .labelIncludeDot(false)
      .labelResolution(2)
      .labelLabel((d: object) => (d as CityLabel).tooltip)

      // 4. Radar Ripple Rings
      .ringsData(rings)
      .ringLat((d: object) => (d as RingData).lat)
      .ringLng((d: object) => (d as RingData).lng)
      .ringColor((d: object) => {
        const ring = d as RingData;
        return (t: number) => {
          const alpha = Math.max(0, 1 - t).toFixed(3);
          return ring.color.replace(/[\d.]+\)$/g, `${alpha})`);
        };
      })
      .ringMaxRadius(4.5)
      .ringPropagationSpeed(2.2)
      .ringRepeatPeriod(900);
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
