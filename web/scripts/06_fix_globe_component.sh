#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="${SCRIPT_DIR}/../src/components"
TARGET_FILE="${TARGET_DIR}/NetworkGlobe.tsx"

echo "Patching ${TARGET_FILE}..."

cat << 'EOF' > "${TARGET_FILE}"
import React, { useEffect, useRef } from 'react';
import Globe from 'globe.gl';
import type { GlobeInstance } from 'globe.gl';
import type { GlobeArc, GlobePoint } from '../types/telemetry';

interface NetworkGlobeProps {
  arcs: GlobeArc[];
  points: GlobePoint[];
  hostLocation: { lat: number; lng: number };
}

export const NetworkGlobe: React.FC<NetworkGlobeProps> = ({
  arcs,
  points,
  hostLocation,
}) => {
  const containerRef = useRef<HTMLDivElement | null>(null);
  const globeInstanceRef = useRef<GlobeInstance | null>(null);

  // Initialize WebGL Scene
  useEffect(() => {
    if (!containerRef.current) return;

    // Use constructor matching Globe.GL specification
    const globe = new (Globe as unknown as { new(el: HTMLElement): GlobeInstance })(containerRef.current)
      .globeImageUrl('//unpkg.com/three-globe/example/img/earth-night.jpg')
      .bumpImageUrl('//unpkg.com/three-globe/example/img/earth-topology.png')
      .backgroundImageUrl('//unpkg.com/three-globe/example/img/night-sky.png')
      .showAtmosphere(true)
      .atmosphereColor('#2a4365')
      .atmosphereAltitude(0.22)
      .width(window.innerWidth)
      .height(window.innerHeight);

    // Initial camera focus on local station
    globe.pointOfView(
      { lat: hostLocation.lat, lng: hostLocation.lng, altitude: 2.2 },
      1200
    );

    // Dynamic resize handler
    const handleResize = () => {
      if (globeInstanceRef.current) {
        globeInstanceRef.current
          .width(window.innerWidth)
          .height(window.innerHeight);
      }
    };

    window.addEventListener('resize', handleResize);
    globeInstanceRef.current = globe;

    return () => {
      window.removeEventListener('resize', handleResize);
      if (containerRef.current) {
        containerRef.current.innerHTML = '';
      }
      globeInstanceRef.current = null;
    };
  }, [hostLocation.lat, hostLocation.lng]);

  // Update Arcs and Points when telemetry feeds change
  useEffect(() => {
    if (!globeInstanceRef.current) return;

    const globe = globeInstanceRef.current;

    // Local host pin + destination points
    const allPoints: GlobePoint[] = [
      {
        lat: hostLocation.lat,
        lng: hostLocation.lng,
        size: 0.4,
        color: '#ffffff',
        label: `Host Station (Local Machine)<br/>Lat: ${hostLocation.lat}, Lng: ${hostLocation.lng}`,
      },
      ...points,
    ];

    globe
      .arcsData(arcs)
      .arcStartLat((d: object) => (d as GlobeArc).startLat)
      .arcStartLng((d: object) => (d as GlobeArc).startLng)
      .arcEndLat((d: object) => (d as GlobeArc).endLat)
      .arcEndLng((d: object) => (d as GlobeArc).endLng)
      .arcColor((d: object) => (d as GlobeArc).color)
      .arcAltitude(0.25)
      .arcStroke(1.2)
      .arcDashLength(0.4)
      .arcDashGap(2.5)
      .arcDashAnimateTime(1800)
      .pointsData(allPoints)
      .pointLat((d: object) => (d as GlobePoint).lat)
      .pointLng((d: object) => (d as GlobePoint).lng)
      .pointColor((d: object) => (d as GlobePoint).color)
      .pointRadius((d: object) => (d as GlobePoint).size)
      .pointAltitude(0.01)
      .pointLabel((d: object) => (d as GlobePoint).label);
  }, [arcs, points, hostLocation]);

  return (
    <div
      ref={containerRef}
      style={{
        width: '100vw',
        height: '100vh',
        overflow: 'hidden',
        backgroundColor: '#000',
      }}
    />
  );
};
EOF

echo "Done. ${TARGET_FILE} patched successfully."