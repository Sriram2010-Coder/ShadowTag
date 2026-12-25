import 'dart:math' as math;

const double _earthRadiusMeters = 6371000.0;

double _toRad(double deg) => deg * math.pi / 180.0;

double _unwrapLng(double lng, double refLng) {
  var delta = lng - refLng;
  while (delta > 180.0) {
    delta -= 360.0;
  }
  while (delta < -180.0) {
    delta += 360.0;
  }
  return refLng + delta;
}

double haversineMeters(double lat1, double lng1, double lat2, double lng2) {
  final dLat = _toRad(lat2 - lat1);
  final dLng = _toRad(lng2 - lng1);
  final a = (math.sin(dLat / 2) * math.sin(dLat / 2) +
          math.cos(_toRad(lat1)) *
              math.cos(_toRad(lat2)) *
              math.sin(dLng / 2) *
              math.sin(dLng / 2))
      .clamp(0.0, 1.0);
  return 2 * _earthRadiusMeters * math.asin(math.sqrt(a));
}

/// Moves a coordinate by (northMeters, eastMeters) with pole and wrap guards.
(double lat, double lng) offsetLatLng(
  double lat,
  double lng,
  double northMeters,
  double eastMeters,
) {
  final dLat = northMeters / _earthRadiusMeters;
  final cosLat = math.cos(_toRad(lat)).abs().clamp(1e-6, 1.0);
  final dLng = eastMeters / (_earthRadiusMeters * cosLat);
  final nextLat = (lat + dLat * 180.0 / math.pi).clamp(-90.0, 90.0);
  var nextLng = lng + dLng * 180.0 / math.pi;
  while (nextLng > 180.0) {
    nextLng -= 360.0;
  }
  while (nextLng < -180.0) {
    nextLng += 360.0;
  }
  return (nextLat, nextLng);
}

/// Standard ray-casting check with antimeridian unwrapping.
/// Returns `false` if [polygon] has fewer than 3 vertices.
bool isPointInPolygon(
  double lat,
  double lng,
  List<(double lat, double lng)> polygon,
) {
  if (polygon.length < 3) return false;
  final refLng = polygon[0].$2;
  final pLng = _unwrapLng(lng, refLng);
  var inside = false;
  for (var i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
    final yi = polygon[i].$1;
    final xi = _unwrapLng(polygon[i].$2, refLng);
    final yj = polygon[j].$1;
    final xj = _unwrapLng(polygon[j].$2, refLng);

    final denom = yj - yi;
    final intersect = ((yi > lat) != (yj > lat)) &&
        (pLng < (xj - xi) * (lat - yi) / (denom == 0 ? 1e-12 : denom) + xi);
    if (intersect) inside = !inside;
  }
  return inside;
}

/// Scales a polygon around its centroid by [factor] (clamped to 0.05..1.0).
List<(double lat, double lng)> scalePolygon(
  List<(double lat, double lng)> polygon,
  double factor,
) {
  if (polygon.length < 3) return polygon;
  final clamped = factor.isFinite ? factor.clamp(0.05, 1.0) : 1.0;
  final refLng = polygon[0].$2;
  var sumLat = 0.0;
  var sumLng = 0.0;
  for (final p in polygon) {
    sumLat += p.$1;
    sumLng += _unwrapLng(p.$2, refLng);
  }
  final cLat = sumLat / polygon.length;
  final cLng = sumLng / polygon.length;
  return [
    for (final p in polygon)
      () {
        var outLng = cLng + (_unwrapLng(p.$2, refLng) - cLng) * clamped;
        while (outLng > 180.0) {
          outLng -= 360.0;
        }
        while (outLng < -180.0) {
          outLng += 360.0;
        }
        return (
          (cLat + (p.$1 - cLat) * clamped).clamp(-90.0, 90.0),
          outLng,
        );
      }(),
  ];
}

/// Computes the centroid of a polygon with antimeridian unwrapping.
(double lat, double lng) polygonCentroid(
  List<(double lat, double lng)> polygon,
) {
  final refLng = polygon[0].$2;
  var sumLat = 0.0;
  var sumLng = 0.0;
  for (final p in polygon) {
    sumLat += p.$1;
    sumLng += _unwrapLng(p.$2, refLng);
  }
  var outLng = sumLng / polygon.length;
  while (outLng > 180.0) {
    outLng -= 360.0;
  }
  while (outLng < -180.0) {
    outLng += 360.0;
  }
  return ((sumLat / polygon.length).clamp(-90.0, 90.0), outLng);
}
