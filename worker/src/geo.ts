import type { LatLng } from './types.js';

const EARTH_RADIUS_METERS = 6_371_000;

function toRadians(deg: number): number {
  return (deg * Math.PI) / 180;
}

export function isValidLatLng(p: unknown): p is LatLng {
  if (!p || typeof p !== 'object') return false;
  const candidate = p as Record<string, unknown>;
  return (
    typeof candidate.lat === 'number' &&
    typeof candidate.lng === 'number' &&
    Number.isFinite(candidate.lat) &&
    Number.isFinite(candidate.lng) &&
    candidate.lat >= -90 &&
    candidate.lat <= 90 &&
    candidate.lng >= -180 &&
    candidate.lng <= 180
  );
}

/**
 * Computes the great-circle distance in meters between two GPS coordinates.
 */
export function haversineDistanceMeters(a: LatLng, b: LatLng): number {
  const dLat = toRadians(b.lat - a.lat);
  const dLng = toRadians(b.lng - a.lng);
  const lat1 = toRadians(a.lat);
  const lat2 = toRadians(b.lat);

  const sinLat = Math.sin(dLat / 2);
  const sinLng = Math.sin(dLng / 2);

  const h = Math.max(
    0,
    Math.min(
      1,
      sinLat * sinLat + Math.cos(lat1) * Math.cos(lat2) * sinLng * sinLng,
    ),
  );
  return 2 * EARTH_RADIUS_METERS * Math.asin(Math.sqrt(h));
}

function unwrapLng(lng: number, refLng: number): number {
  let delta = lng - refLng;
  while (delta > 180) delta -= 360;
  while (delta < -180) delta += 360;
  return refLng + delta;
}

/**
 * Ray-casting check with antimeridian unwrapping.
 */
export function isPointInPolygon(point: LatLng, polygon: LatLng[]): boolean {
  if (polygon.length < 3) return false;
  const refLng = polygon[0].lng;
  const pLng = unwrapLng(point.lng, refLng);
  let inside = false;
  for (let i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
    const yi = polygon[i].lat;
    const xi = unwrapLng(polygon[i].lng, refLng);
    const yj = polygon[j].lat;
    const xj = unwrapLng(polygon[j].lng, refLng);

    const denom = yj - yi;
    const intersect =
      yi > point.lat !== yj > point.lat &&
      pLng < ((xj - xi) * (point.lat - yi)) / (denom === 0 ? 1e-12 : denom) + xi;
    if (intersect) inside = !inside;
  }
  return inside;
}

/**
 * Scales a polygon around its centroid by `factor` (clamped safely to 0.05..1.0).
 */
export function scalePolygon(polygon: LatLng[], factor: number): LatLng[] {
  if (polygon.length < 3) return polygon;
  const safeFactor = Number.isFinite(factor)
    ? Math.max(0.05, Math.min(1, factor))
    : 1;
  const refLng = polygon[0].lng;
  let sumLat = 0;
  let sumLng = 0;
  for (const p of polygon) {
    sumLat += p.lat;
    sumLng += unwrapLng(p.lng, refLng);
  }
  const cLat = sumLat / polygon.length;
  const cLng = sumLng / polygon.length;
  return polygon.map((p) => {
    const uLng = unwrapLng(p.lng, refLng);
    let outLng = cLng + (uLng - cLng) * safeFactor;
    while (outLng > 180) outLng -= 360;
    while (outLng < -180) outLng += 360;
    return {
      lat: Math.max(-90, Math.min(90, cLat + (p.lat - cLat) * safeFactor)),
      lng: outLng,
    };
  });
}

export function polygonCentroid(polygon: LatLng[]): LatLng {
  const refLng = polygon[0].lng;
  let sumLat = 0;
  let sumLng = 0;
  for (const p of polygon) {
    sumLat += p.lat;
    sumLng += unwrapLng(p.lng, refLng);
  }
  let outLng = sumLng / polygon.length;
  while (outLng > 180) outLng -= 360;
  while (outLng < -180) outLng += 360;
  return {
    lat: Math.max(-90, Math.min(90, sumLat / polygon.length)),
    lng: outLng,
  };
}
