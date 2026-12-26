#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="${SCRIPT_DIR}/../src/components"
TARGET_FILE="${TARGET_DIR}/NetworkGlobe.tsx"

echo "Patching ${TARGET_FILE} for robust WebGL rendering..."

cat << 'EOF' > "${TARGET_FILE}"
import React, { useEffect, useRef } from 'react';
import * as THREE from 'three';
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

  useEffect(() => {
    if (!containerRef.current) return;

    // Vite / ESM Interop safe instantiation
    const GlobeConstructor = (Globe as unknown as { default?: unknown }).default || Globe;
    let globe: GlobeInstance;

    try {
      if (typeof GlobeConstructor === 'function') {
        // Try factory pattern first, then constructor
        try {
          globe = (GlobeConstructor as () => { (el: HTMLElement): GlobeInstance })()(containerRef.current);
        } catch {
          globe = new (GlobeConstructor as { new(el: HTMLElement): GlobeInstance })(containerRef.current);
        }
      } else {
        console.error('Globe.gl failed to load as a valid constructor or factory');
        return;
      }
    } catch (err) {
      console.error('Error instantiating Globe:', err);
      return;
    }

    globeInstanceRef.current = globe;

    // Configure visual appearance
    globe
      .backgroundColor('#050811')
      .showAtmosphere(true)
      .atmosphereColor('#38bdf8')
      .atmosphereAltitude(0.25)
      .width(window.innerWidth)
      .height(window.innerHeight)
      // Reliable HTTPS CDN URLs
      .globeImageUrl('https://cdn.jsdelivr.net/npm/three-globe/example/img/earth-night.jpg')
      .bumpImageUrl('https://cdn.jsdelivr.net/npm/three-globe/example/img/earth-topology.png')
      .backgroundImageUrl('https://cdn.jsdelivr.net/npm/three-globe/example/img/night-sky.png');

    // Add visible base material so globe is NEVER an invisible black sphere
    const material = globe.globeMaterial() as THREE.MeshStandardMaterial;
    if (material) {
      material.color = new THREE.Color('#0f172a'); // Slate 900 base
      material.roughness = 0.8;
      material.metalness = 0.1;
    }

    // Set camera angle centered on host location
    globe.pointOfView(
      { lat: hostLocation.lat, lng: hostLocation.lng, altitude: 2.2 },
      1000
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

  // Synchronize dynamic Arcs & Points with active telemetry
  useEffect(() => {
    if (!globeInstanceRef.current) return;

    const globe = globeInstanceRef.current;

    const allPoints: GlobePoint[] = [
      {
        lat: hostLocation.lat,
        lng: hostLocation.lng,
        size: 0.5,
        color: '#ffffff',
        label: `Host Station (Local)<br/>Lat: ${hostLocation.lat}, Lng: ${hostLocation.lng}`,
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
      .arcAltitude(0.28)
      .arcStroke(1.4)
      .arcDashLength(0.4)
      .arcDashGap(2.0)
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
        position: 'absolute',
        top: 0,
        left: 0,
        width: '100vw',
        height: '100vh',
        overflow: 'hidden',
        zIndex: 0,
      }}
    />
  );
};
EOF

echo "Done. ${TARGET_FILE} patched successfully."