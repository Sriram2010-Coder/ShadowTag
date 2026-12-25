import 'dart:math' as math;

const double _earthRadiusMeters = 6371000.0;

double _toRad(double deg) => deg * math.pi / 180.0;

double haversineMeters(double lat1, double lng1, double lat2, double lng2) {
  final dLat = _toRad(lat2 - lat1);
  final dLng = _toRad(lng2 - lng1);
  final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(_toRad(lat1)) *
          math.cos(_toRad(lat2)) *
          math.sin(dLng / 2) *
          math.sin(dLng / 2);
  return 2 * _earthRadiusMeters * math.asin(math.min(1.0, math.sqrt(a)));
}

/// Moves a coordinate by (northMeters, eastMeters).
(double lat, double lng) offsetLatLng(
  double lat,
  double lng,
  double northMeters,
  double eastMeters,
) {
  final dLat = northMeters / _earthRadiusMeters;
  final dLng = eastMeters / (_earthRadiusMeters * math.cos(_toRad(lat)));
  return (lat + dLat * 180.0 / math.pi, lng + dLng * 180.0 / math.pi);
}

/// Standard ray-casting check: returns true if (lat, lng) lies inside [polygon].
bool isPointInPolygon(
  double lat,
  double lng,
  List<(double lat, double lng)> polygon,
) {
  if (polygon.length < 3) return true;
  var inside = false;
  for (var i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
    final yi = polygon[i].$1;
    final xi = polygon[i].$2;
    final yj = polygon[j].$1;
    final xj = polygon[j].$2;

    final intersect = ((yi > lat) != (yj > lat)) &&
        (lng < (xj - xi) * (lat - yi) / ((yj - yi) == 0 ? 1e-12 : (yj - yi)) + xi);
    if (intersect) inside = !inside;
  }
  return inside;
}

/// Scales a polygon around its centroid by [factor] (0.0..1.0) so custom zones shrink cleanly.
List<(double lat, double lng)> scalePolygon(
  List<(double lat, double lng)> polygon,
  double factor,
) {
  if (polygon.length < 3) return polygon;
  final clamped = factor.clamp(0.1, 1.0);
  var sumLat = 0.0;
  var sumLng = 0.0;
  for (final p in polygon) {
    sumLat += p.$1;
    sumLng += p.$2;
  }
  final cLat = sumLat / polygon.length;
  final cLng = sumLng / polygon.length;
  return [
    for (final p in polygon)
      (cLat + (p.$1 - cLat) * clamped, cLng + (p.$2 - cLng) * clamped),
  ];
}
