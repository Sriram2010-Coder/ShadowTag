import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../models/game_models.dart';
import '../services/geo_math.dart';
import '../services/stats_service.dart';
import '../theme/shadow_theme.dart';

class ZoneEditResult {
  final GeoPoint center;
  final double radiusMeters;
  final List<GeoPoint> customPolygon;

  const ZoneEditResult({
    required this.center,
    required this.radiusMeters,
    required this.customPolygon,
  });
}

enum _EditorTool { circle, draw, move }

/// Full-screen zone editor for Circle placement/sizing, freehand Custom shapes, and pan/zoom.
class CustomZoneEditorScreen extends StatefulWidget {
  final GeoPoint initialCenter;
  final double initialRadiusMeters;
  final List<GeoPoint> initialPolygon;
  final bool readOnly;

  const CustomZoneEditorScreen({
    super.key,
    required this.initialCenter,
    this.initialRadiusMeters = 500,
    this.initialPolygon = const [],
    this.readOnly = false,
  });

  @override
  State<CustomZoneEditorScreen> createState() => _CustomZoneEditorScreenState();
}

class _CustomZoneEditorScreenState extends State<CustomZoneEditorScreen> {
  final MapController _mapController = MapController();

  bool _mapReady = false;
  late _EditorTool _tool;
  bool _satellite = false;
  bool _locating = false;
  LatLng? _myLocation;
  late LatLng _circleCenter;
  late double _radiusMeters;
  int? _drawingPointer;
  late List<LatLng> _points;
  List<LatLng> _backupPoints = [];
  bool _clearedOnDrag = false;
  Offset? _drawStartPt;
  Offset? _lastScreenPt;

  @override
  void initState() {
    super.initState();
    _circleCenter = LatLng(widget.initialCenter.lat, widget.initialCenter.lng);
    _radiusMeters = widget.initialRadiusMeters.clamp(100, 2000).toDouble();
    _points =
        widget.initialPolygon.map((p) => LatLng(p.lat, p.lng)).toList();
    _tool = widget.readOnly
        ? _EditorTool.move
        : (_points.length >= 3 ? _EditorTool.draw : _EditorTool.circle);
    _loadSatellitePref();
    _fetchCurrentLocation(moveCamera: false);
  }

  Future<void> _loadSatellitePref() async {
    final sat = await StatsService.isSatelliteMap();
    if (mounted) setState(() => _satellite = sat);
  }

  Future<void> _toggleSatellite() async {
    final next = !_satellite;
    setState(() => _satellite = next);
    await StatsService.setSatelliteMap(next);
  }

  Future<void> _fetchCurrentLocation({bool moveCamera = true}) async {
    if (_locating) return;
    if (moveCamera && mounted) setState(() => _locating = true);
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) {
        if (moveCamera && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Turn on GPS location first')),
          );
        }
        return;
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied && moveCamera) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        if (moveCamera && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Location permission needed')),
          );
        }
        return;
      }

      Position? pos;
      try {
        pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 8),
          ),
        );
      } catch (_) {
        pos = await Geolocator.getLastKnownPosition();
      }
      if (pos == null || !mounted) return;

      final target = LatLng(pos.latitude, pos.longitude);
      setState(() {
        _myLocation = target;
        if (moveCamera && !widget.readOnly && _tool == _EditorTool.circle) {
          _circleCenter = target;
        }
      });
      if (moveCamera && _mapReady) {
        final zoom = math.max(_mapController.camera.zoom, 16.0);
        _mapController.move(target, zoom);
      }
    } catch (_) {
      if (moveCamera && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not get current location')),
        );
      }
    } finally {
      if (moveCamera && mounted) setState(() => _locating = false);
    }
  }

  static const int _maxPolygonPoints = 200;

  void _addPointFromScreen(Offset localPos, {bool force = false}) {
    if (!_mapReady || !mounted) return;
    if (_points.length >= _maxPolygonPoints) return;
    if (!force && _lastScreenPt != null) {
      final dx = localPos.dx - _lastScreenPt!.dx;
      final dy = localPos.dy - _lastScreenPt!.dy;
      if (dx * dx + dy * dy < 100) return; // ~10px minimum spacing
    }
    try {
      final latLng = _mapController.camera
          .pointToLatLng(math.Point(localPos.dx, localPos.dy));
      _lastScreenPt = localPos;
      setState(() => _points.add(latLng));
    } catch (_) {
      // Ignore pointer events fired before map camera finishes layout.
    }
  }

  @override
  void dispose() {
    _mapController.dispose();
    super.dispose();
  }

  void _onPointerDown(PointerDownEvent e) {
    if (widget.readOnly || _tool != _EditorTool.draw || _drawingPointer != null) {
      return;
    }
    _drawingPointer = e.pointer;
    _drawStartPt = e.localPosition;
    _backupPoints = List<LatLng>.from(_points);
    _clearedOnDrag = false;
    _lastScreenPt = e.localPosition;
  }

  void _onPointerMove(PointerMoveEvent e) {
    if (widget.readOnly ||
        _tool != _EditorTool.draw ||
        e.pointer != _drawingPointer) {
      return;
    }
    if (!_clearedOnDrag) {
      if (_drawStartPt != null &&
          (e.localPosition - _drawStartPt!).distance < 6.0) {
        return;
      }
      if (!_mapReady) return;
      LatLng? startLatLng;
      if (_drawStartPt != null) {
        try {
          startLatLng = _mapController.camera
              .pointToLatLng(math.Point(_drawStartPt!.dx, _drawStartPt!.dy));
        } catch (_) {
          return;
        }
      }
      _clearedOnDrag = true;
      _points = startLatLng != null ? [startLatLng] : [];
      _lastScreenPt = _drawStartPt;
    }
    _addPointFromScreen(e.localPosition);
  }

  void _onPointerUpOrCancel(PointerEvent e) {
    if (e.pointer == _drawingPointer) {
      if (!_clearedOnDrag && _backupPoints.isNotEmpty) {
        _points = _backupPoints;
      }
      _drawingPointer = null;
      _drawStartPt = null;
      _lastScreenPt = null;
    }
  }

  void _zoomBy(double delta) {
    if (!_mapReady) return;
    try {
      final cam = _mapController.camera;
      _mapController.move(
        cam.center,
        (cam.zoom + delta).clamp(3.0, 19.0),
      );
    } catch (_) {
      // Ignore if camera isn't ready yet.
    }
  }

  String _formatAcross(double radiusMeters) {
    final diam = radiusMeters * 2;
    if (diam >= 1000) return '${(diam / 1000).toStringAsFixed(1)} km across';
    return '${diam.round()}m across';
  }

  LatLng _initialMapCenter() {
    if (_points.length >= 3) {
      final (cLat, cLng) = polygonCentroid(
        _points.map((p) => (p.latitude, p.longitude)).toList(),
      );
      return LatLng(cLat, cLng);
    }
    return _circleCenter;
  }

  void _save() {
    final useCustom = _points.length >= 3 && _tool != _EditorTool.circle;
    final GeoPoint center;
    if (useCustom) {
      final (cLat, cLng) = polygonCentroid(
        _points.map((p) => (p.latitude, p.longitude)).toList(),
      );
      center = GeoPoint(lat: cLat, lng: cLng);
    } else {
      center = GeoPoint(
        lat: _circleCenter.latitude,
        lng: _circleCenter.longitude,
      );
    }
    Navigator.of(context).pop(
      ZoneEditResult(
        center: center,
        radiusMeters: _radiusMeters.clamp(100, 2000),
        customPolygon: useCustom
            ? _points
                .map((p) => GeoPoint(lat: p.latitude, lng: p.longitude))
                .toList()
            : const [],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDraw = _tool == _EditorTool.draw && !widget.readOnly;
    final showPolygon = _tool != _EditorTool.circle && _points.isNotEmpty;

    return Scaffold(
      backgroundColor: ShadowTheme.bg,
      body: Stack(
        fit: StackFit.expand,
        children: [
          const Positioned.fill(child: OfflineMapBackdrop()),
          Positioned.fill(
            child: Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: _onPointerDown,
              onPointerMove: _onPointerMove,
              onPointerUp: _onPointerUpOrCancel,
              onPointerCancel: _onPointerUpOrCancel,
              child: FlutterMap(
                mapController: _mapController,
                options: MapOptions(
                  backgroundColor: Colors.transparent,
                  initialCenter: _initialMapCenter(),
                  initialZoom: 15.0,
                  minZoom: 3,
                  maxZoom: 19,
                  onMapReady: () {
                    if (mounted) setState(() => _mapReady = true);
                  },
                  onTap: (!widget.readOnly && _tool == _EditorTool.circle)
                      ? (_, latLng) => setState(() => _circleCenter = latLng)
                      : null,
                  interactionOptions: InteractionOptions(
                    flags: isDraw ? InteractiveFlag.none : InteractiveFlag.all,
                  ),
                ),
                children: [
                  buildDarkOsmTileLayer(satellite: _satellite),
                  if (!showPolygon)
                    CircleLayer(
                      circles: [
                        CircleMarker(
                          point: _circleCenter,
                          radius: _radiusMeters,
                          useRadiusInMeter: true,
                          color: ShadowTheme.signalRed.withValues(alpha: 0.16),
                          borderColor: ShadowTheme.signalRed,
                          borderStrokeWidth: 2.5,
                        ),
                      ],
                    )
                  else if (_points.length >= 3)
                    PolygonLayer(
                      polygons: [
                        Polygon(
                          points: _points,
                          color: ShadowTheme.signalRed.withValues(alpha: 0.2),
                          borderColor: ShadowTheme.signalRed,
                          borderStrokeWidth: 3.0,
                        ),
                      ],
                    )
                  else if (_points.length == 2)
                    PolylineLayer(
                      polylines: [
                        Polyline(
                          points: _points,
                          color: ShadowTheme.signalRed,
                          strokeWidth: 3.0,
                        ),
                      ],
                    )
                  else if (_points.length == 1)
                    MarkerLayer(
                      markers: [
                        Marker(
                          point: _points.first,
                          width: 12,
                          height: 12,
                          child: Container(
                            decoration: BoxDecoration(
                              color: ShadowTheme.signalRed,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      ],
                    ),
                  if (_myLocation != null)
                    MarkerLayer(
                      markers: [
                        Marker(
                          point: _myLocation!,
                          width: 34,
                          height: 34,
                          child: Container(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: const Color(0xFF4285F4)
                                  .withValues(alpha: 0.22),
                            ),
                            alignment: Alignment.center,
                            child: Container(
                              width: 14,
                              height: 14,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: const Color(0xFF4285F4),
                                border: Border.all(
                                  color: Colors.white,
                                  width: 2.5,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),

          // Top floating bar
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Material(
                          color: ShadowTheme.glass,
                          shape: const CircleBorder(),
                          child: IconButton(
                            icon: const Icon(
                              Icons.arrow_back_rounded,
                              color: Colors.white,
                            ),
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: widget.readOnly
                              ? Container(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 11,
                                  ),
                                  decoration: BoxDecoration(
                                    color: ShadowTheme.glass,
                                    borderRadius: BorderRadius.circular(30),
                                    border: Border.all(
                                      color:
                                          Colors.white.withValues(alpha: 0.12),
                                    ),
                                  ),
                                  alignment: Alignment.center,
                                  child: Text(
                                    'Play zone preview',
                                    style: ShadowTheme.buttonFont(size: 13.5),
                                  ),
                                )
                              : Container(
                                  padding: const EdgeInsets.all(4),
                                  decoration: BoxDecoration(
                                    color: ShadowTheme.glass,
                                    borderRadius: BorderRadius.circular(30),
                                    border: Border.all(
                                      color:
                                          Colors.white.withValues(alpha: 0.12),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: _EditorModePill(
                                          icon: Icons.circle_outlined,
                                          label: 'Circle',
                                          selected:
                                              _tool == _EditorTool.circle,
                                          onTap: () => setState(
                                              () => _tool = _EditorTool.circle),
                                        ),
                                      ),
                                      Expanded(
                                        child: _EditorModePill(
                                          icon: Icons.draw_rounded,
                                          label: 'Draw',
                                          selected: _tool == _EditorTool.draw,
                                          onTap: () => setState(
                                              () => _tool = _EditorTool.draw),
                                        ),
                                      ),
                                      Expanded(
                                        child: _EditorModePill(
                                          icon: Icons.pan_tool_alt_rounded,
                                          label: 'Move',
                                          selected: _tool == _EditorTool.move,
                                          onTap: () => setState(
                                              () => _tool = _EditorTool.move),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                        ),
                        const SizedBox(width: 8),
                        Material(
                          color: _satellite
                              ? ShadowTheme.signalRed
                              : ShadowTheme.glass,
                          shape: const CircleBorder(),
                          child: IconButton(
                            tooltip: _satellite ? 'Dark map' : 'Satellite map',
                            icon: Icon(
                              _satellite
                                  ? Icons.dark_mode_rounded
                                  : Icons.satellite_alt_rounded,
                              color: Colors.white,
                              size: 20,
                            ),
                            onPressed: _toggleSatellite,
                          ),
                        ),
                      ],
                    ),
                    if (!widget.readOnly) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: ShadowTheme.glass,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          _tool == _EditorTool.circle
                              ? 'Tap anywhere to center · Drag slider to resize'
                              : (_tool == _EditorTool.draw
                                  ? 'Draw freely with 1 finger · Use Move to pan & zoom'
                                  : 'Drag to move · Pinch with 2 fingers to zoom'),
                          style: ShadowTheme.bodyFont(
                            size: 11.5,
                            color: Colors.white70,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),

          // Bottom controls + Save bar
          Positioned(
            left: 14,
            right: 14,
            bottom: 16,
            child: SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: ShadowTheme.glass,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.12),
                      ),
                    ),
                    child: IconButton(
                      tooltip: 'My location',
                      onPressed: _locating
                          ? null
                          : () => _fetchCurrentLocation(moveCamera: true),
                      icon: _locating
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Color(0xFF4285F4),
                              ),
                            )
                          : const Icon(
                              Icons.my_location_rounded,
                              color: Color(0xFF4285F4),
                            ),
                    ),
                  ),
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: ShadowTheme.glass,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.1),
                      ),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.add_rounded),
                          onPressed: () => _zoomBy(1.0),
                        ),
                        Container(
                          width: 24,
                          height: 1,
                          color: ShadowTheme.border,
                        ),
                        IconButton(
                          icon: const Icon(Icons.remove_rounded),
                          onPressed: () => _zoomBy(-1.0),
                        ),
                      ],
                    ),
                  ),
                  if (!widget.readOnly)
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: ShadowTheme.glass,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.12),
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_tool == _EditorTool.circle) ...[
                            Row(
                              children: [
                                Text(
                                  _formatAcross(_radiusMeters),
                                  style: ShadowTheme.monoFont(
                                    size: 13,
                                    color: ShadowTheme.signalRed,
                                  ),
                                ),
                                Expanded(
                                  child: Slider(
                                    value: _radiusMeters.clamp(100, 2000),
                                    min: 100,
                                    max: 2000,
                                    divisions: 19,
                                    activeColor: ShadowTheme.signalRed,
                                    onChanged: (v) =>
                                        setState(() => _radiusMeters = v),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            SizedBox(
                              width: double.infinity,
                              child: ElevatedButton.icon(
                                onPressed: _save,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: ShadowTheme.signalRed,
                                  foregroundColor: Colors.white,
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 14),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                                icon: const Icon(Icons.check_rounded, size: 20),
                                label: const Text('Save zone'),
                              ),
                            ),
                          ] else
                            Row(
                              children: [
                                OutlinedButton.icon(
                                  onPressed: _points.isNotEmpty
                                      ? () => setState(() => _points.clear())
                                      : null,
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: Colors.white,
                                    side: BorderSide(
                                      color: ShadowTheme.borderBright,
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 14,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                  ),
                                  icon: const Icon(
                                    Icons.refresh_rounded,
                                    size: 18,
                                  ),
                                  label: const Text('Clear'),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: ElevatedButton.icon(
                                    onPressed:
                                        _points.length >= 3 ? _save : null,
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: ShadowTheme.signalRed,
                                      foregroundColor: Colors.white,
                                      disabledBackgroundColor:
                                          ShadowTheme.surfaceElevated,
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 14,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(14),
                                      ),
                                    ),
                                    icon: const Icon(
                                      Icons.check_rounded,
                                      size: 20,
                                    ),
                                    label: Text(
                                      _points.length >= 3
                                          ? 'Save zone (${_points.length} pts)'
                                          : 'Draw closed shape',
                                    ),
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EditorModePill extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _EditorModePill({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
          color: selected ? ShadowTheme.signalRed : Colors.transparent,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 15,
              color: selected ? ShadowTheme.onAccent : ShadowTheme.textSecondary,
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: ShadowTheme.buttonFont(
                size: 12.5,
                color: selected ? ShadowTheme.onAccent : ShadowTheme.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
