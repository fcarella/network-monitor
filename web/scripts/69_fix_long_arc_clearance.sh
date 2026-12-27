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

python3 - "$WEB_DIR/src/components/NetworkGlobe.tsx" <<'PY'
import sys

path = sys.argv[1]
with open(path, "r", encoding="utf-8") as f:
    src = f.read()

old_block = """  // Scale lift by 1 / cos(tiltRad) so tilted arches maintain clearance above the globe surface.
  const minClearance = Math.max(0.11 * R, apexAltitudeFraction * R);
  const neededRadialLift = Math.max(0, R - mid.length()) + minClearance;
  const controlHeight = clamp(neededRadialLift / Math.max(0.54, Math.cos(tiltRad)), 0.10 * R, 1.20 * R);

  const c1 = startV.clone().lerp(endV, 0.28).addScaledVector(archDir, controlHeight);
  const c2 = startV.clone().lerp(endV, 0.72).addScaledVector(archDir, controlHeight);

  return new THREE.CubicBezierCurve3(startV, c1, c2, endV);"""

new_block = """  // Cubic Bezier midpoint only reaches 0.75 * controlHeight above the chord midpoint,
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

  return curve;"""

count = src.count(old_block)
if count != 1:
    raise RuntimeError(f"Expected 1 match for buildTiltedCurve block, found {count}")

src = src.replace(old_block, new_block, 1)
with open(path, "w", encoding="utf-8") as f:
    f.write(src)

print(f"Updated {path}")
PY

(
  cd "$WEB_DIR"
  npm run build
  npm run lint
  npm test -- --run
)