use crate::types::LatLng;
use std::f64::consts::PI;

pub const EARTH_RADIUS_METERS: f64 = 6_371_000.0;

#[inline]
fn to_radians(deg: f64) -> f64 {
    (deg * PI) / 180.0
}

pub fn is_valid_lat_lng_value(v: &serde_json::Value) -> Option<LatLng> {
    let obj = v.as_object()?;
    let lat = obj.get("lat")?.as_f64()?;
    let lng = obj.get("lng")?.as_f64()?;
    if lat.is_finite()
        && lng.is_finite()
        && (-90.0..=90.0).contains(&lat)
        && (-180.0..=180.0).contains(&lng)
    {
        Some(LatLng { lat, lng })
    } else {
        None
    }
}

pub fn is_valid_lat_lng(p: LatLng) -> bool {
    p.lat.is_finite()
        && p.lng.is_finite()
        && (-90.0..=90.0).contains(&p.lat)
        && (-180.0..=180.0).contains(&p.lng)
}

/// Great-circle distance in meters between two GPS coordinates.
pub fn haversine_distance_meters(a: LatLng, b: LatLng) -> f64 {
    let d_lat = to_radians(b.lat - a.lat);
    let d_lng = to_radians(b.lng - a.lng);
    let lat1 = to_radians(a.lat);
    let lat2 = to_radians(b.lat);

    let sin_lat = (d_lat / 2.0).sin();
    let sin_lng = (d_lng / 2.0).sin();
    let h = (sin_lat * sin_lat + lat1.cos() * lat2.cos() * sin_lng * sin_lng).clamp(0.0, 1.0);
    2.0 * EARTH_RADIUS_METERS * h.sqrt().asin()
}

fn unwrap_lng(lng: f64, ref_lng: f64) -> f64 {
    let mut delta = lng - ref_lng;
    while delta > 180.0 {
        delta -= 360.0;
    }
    while delta < -180.0 {
        delta += 360.0;
    }
    ref_lng + delta
}

pub fn normalize_lng(mut lng: f64) -> f64 {
    while lng > 180.0 {
        lng -= 360.0;
    }
    while lng < -180.0 {
        lng += 360.0;
    }
    lng
}

/// Ray-casting check with antimeridian unwrapping.
pub fn is_point_in_polygon(point: LatLng, polygon: &[LatLng]) -> bool {
    if polygon.len() < 3 {
        return false;
    }
    let ref_lng = polygon[0].lng;
    let p_lng = unwrap_lng(point.lng, ref_lng);
    let mut inside = false;
    let mut j = polygon.len() - 1;
    for i in 0..polygon.len() {
        let yi = polygon[i].lat;
        let xi = unwrap_lng(polygon[i].lng, ref_lng);
        let yj = polygon[j].lat;
        let xj = unwrap_lng(polygon[j].lng, ref_lng);

        let denom = yj - yi;
        let safe_denom = if denom == 0.0 { 1e-12 } else { denom };
        let intersect = (yi > point.lat) != (yj > point.lat)
            && p_lng < ((xj - xi) * (point.lat - yi)) / safe_denom + xi;
        if intersect {
            inside = !inside;
        }
        j = i;
    }
    inside
}

/// Scales a polygon around its centroid by `factor` (clamped safely to 0.05..=1.0).
pub fn scale_polygon(polygon: &[LatLng], factor: f64) -> Vec<LatLng> {
    if polygon.len() < 3 {
        return polygon.to_vec();
    }
    let safe_factor = if factor.is_finite() {
        factor.clamp(0.05, 1.0)
    } else {
        1.0
    };
    let ref_lng = polygon[0].lng;
    let mut sum_lat = 0.0;
    let mut sum_lng = 0.0;
    for p in polygon {
        sum_lat += p.lat;
        sum_lng += unwrap_lng(p.lng, ref_lng);
    }
    let n = polygon.len() as f64;
    let c_lat = sum_lat / n;
    let c_lng = sum_lng / n;
    polygon
        .iter()
        .map(|p| {
            let u_lng = unwrap_lng(p.lng, ref_lng);
            let out_lng = normalize_lng(c_lng + (u_lng - c_lng) * safe_factor);
            LatLng {
                lat: (c_lat + (p.lat - c_lat) * safe_factor).clamp(-90.0, 90.0),
                lng: out_lng,
            }
        })
        .collect()
}

pub fn polygon_centroid(polygon: &[LatLng]) -> LatLng {
    let ref_lng = polygon[0].lng;
    let mut sum_lat = 0.0;
    let mut sum_lng = 0.0;
    for p in polygon {
        sum_lat += p.lat;
        sum_lng += unwrap_lng(p.lng, ref_lng);
    }
    let n = polygon.len() as f64;
    LatLng {
        lat: (sum_lat / n).clamp(-90.0, 90.0),
        lng: normalize_lng(sum_lng / n),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn polygon_shrink_moves_vertices_toward_centroid() {
        let poly = vec![
            LatLng { lat: 0.0, lng: 0.0 },
            LatLng { lat: 0.0, lng: 10.0 },
            LatLng { lat: 10.0, lng: 10.0 },
            LatLng { lat: 10.0, lng: 0.0 },
        ];
        let shrunk = scale_polygon(&poly, 0.5);
        assert_eq!(shrunk.len(), 4);
        assert!((shrunk[0].lat - 2.5).abs() < 1e-6);
        assert!((shrunk[0].lng - 2.5).abs() < 1e-6);
        assert!((shrunk[2].lat - 7.5).abs() < 1e-6);
        assert!((shrunk[2].lng - 7.5).abs() < 1e-6);
        assert!(is_point_in_polygon(LatLng { lat: 5.0, lng: 5.0 }, &shrunk));
        assert!(!is_point_in_polygon(LatLng { lat: 1.0, lng: 1.0 }, &shrunk));
    }
}
