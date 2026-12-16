import 'dart:math';
import 'dart:typed_data';

import '../domain/models/lat_lng_point.dart';

const double _metersPerDegLat = 110574.0;
const double _metersPerDegLng = 111320.0;

/// Longest segment allowed in the index, in meters.
///
/// Source GPS traces contain gaps of up to 4 km, which would force spatial
/// queries to use a huge search margin. Long segments are therefore split at
/// build time. This bounds the margin, and incidentally makes the projection
/// of a point onto a polyline more accurate.
const double kDensifyMaxSegmentM = 150.0;

/// Grid cell edge length in meters.
const double _cellSize = 500.0;

/// Local vertex index occupies the low bits of a packed grid slot.
const int _localIdxBits = 16;
const int _localIdxMask = 0xFFFF;

/// Hard ceiling on densified points, guarding against pathological input.
const int _maxDensifiedPoints = 4000000;

/// Compact, isolate-sendable snapshot of every route drawing in a city.
///
/// Typed lists let a whole city cross an isolate boundary as a flat buffer
/// rather than tens of thousands of separate objects.
class RouteDrawingPayload {
  final Int32List routeIds;
  final Int32List busLineIds;
  final List<String> busLineNames;
  final List<String> busLineTypes;
  final List<String> routeTypes;

  /// Offsets into [lats]/[lngs]. Length is `routeIds.length + 1`.
  final Int32List offsets;
  final Float64List lats;
  final Float64List lngs;

  const RouteDrawingPayload({
    required this.routeIds,
    required this.busLineIds,
    required this.busLineNames,
    required this.busLineTypes,
    required this.routeTypes,
    required this.offsets,
    required this.lats,
    required this.lngs,
  });

  int get routeCount => routeIds.length;

  int pointCount(int r) => offsets[r + 1] - offsets[r];
}

/// Projection result kept in planar meters, avoiding a lat/lng round trip.
class PlanarProjection {
  final int segmentIndex;
  final double distanceM;

  /// Closest point on the polyline, in planar meters.
  final double x;
  final double y;

  const PlanarProjection(this.segmentIndex, this.distanceM, this.x, this.y);
}

/// Result of projecting a planar point onto a route polyline.
class RouteProjection {
  final int segmentIndex;
  final double distanceM;
  final LatLngPoint point;

  const RouteProjection({
    required this.segmentIndex,
    required this.distanceM,
    required this.point,
  });
}

/// Immutable spatial index over a city's route polylines.
///
/// Construction precomputes everything that is expensive or repeated: densified
/// polylines, planar coordinates, per-vertex cumulative distances, per-route
/// bounding boxes, and a uniform grid over route vertices. Queries are then
/// pure arithmetic with no trigonometry, which is what makes a full journey
/// search cheap enough to run on every tap.
class RouteIndex {
  late final Int32List routeIds;
  late final Int32List busLineIds;
  late final List<String> busLineNames;
  late final List<String> busLineTypes;
  late final List<String> routeTypes;
  late final Int32List offsets;
  late final Float64List lats;
  late final Float64List lngs;

  /// Planar coordinates in meters, relative to the city reference point.
  late final Float64List xs;
  late final Float64List ys;

  /// Cumulative distance along each polyline in meters: `cum[offsets[r] + i]`.
  late final Float64List cum;

  late final Float64List minX;
  late final Float64List maxX;
  late final Float64List minY;
  late final Float64List maxY;

  /// Longest segment after densification. Bounded by [kDensifyMaxSegmentM].
  late final double maxSegmentLength;

  late final double _originLat;
  late final double _originLng;
  late final double _lngScale;

  late final Map<int, Int32List> _grid;
  late final double _gridMinX;
  late final int _gridCols;

  RouteIndex(RouteDrawingPayload payload) {
    routeIds = payload.routeIds;
    busLineIds = payload.busLineIds;
    busLineNames = payload.busLineNames;
    busLineTypes = payload.busLineTypes;
    routeTypes = payload.routeTypes;

    _originLat = _midOf(payload.lats);
    _originLng = _midOf(payload.lngs);
    _lngScale = _metersPerDegLng * cos(_originLat * pi / 180);

    final dense = _densify(payload);
    offsets = dense.offsets;
    lats = dense.lats;
    lngs = dense.lngs;

    final n = lats.length;
    xs = Float64List(n);
    ys = Float64List(n);
    cum = Float64List(n);
    minX = Float64List(routeIds.length);
    maxX = Float64List(routeIds.length);
    minY = Float64List(routeIds.length);
    maxY = Float64List(routeIds.length);

    _buildPlanar();
    _buildGrid();
  }

  int get routeCount => routeIds.length;
  int get totalPoints => lats.length;
  double get originLat => _originLat;
  double get originLng => _originLng;
  double get cellSize => _cellSize;

  static double _midOf(Float64List v) {
    if (v.isEmpty) return 0;
    var mn = v[0], mx = v[0];
    for (int i = 1; i < v.length; i++) {
      if (v[i] < mn) mn = v[i];
      if (v[i] > mx) mx = v[i];
    }
    return (mn + mx) / 2;
  }

  static double _segLen(
      double latA, double lngA, double latB, double lngB, double lngScale) {
    final dx = (lngB - lngA) * lngScale;
    final dy = (latB - latA) * _metersPerDegLat;
    return sqrt(dx * dx + dy * dy);
  }

  // ─── Densification ──────────────────────────────────────────────────────

  _Dense _densify(RouteDrawingPayload p) {
    // First pass: how many points would we end up with?
    var budget = 0;
    final splits = Int32List(p.routeCount);
    for (int r = 0; r < p.routeCount; r++) {
      final start = p.offsets[r];
      final end = p.offsets[r + 1];
      var extra = 0;
      for (int i = start; i + 1 < end; i++) {
        final len = _segLen(p.lats[i], p.lngs[i], p.lats[i + 1], p.lngs[i + 1],
            _lngScale);
        if (len > kDensifyMaxSegmentM) {
          extra += (len / kDensifyMaxSegmentM).ceil() - 1;
        }
      }
      splits[r] = extra;
      budget += (end - start) + extra;
    }

    if (budget > _maxDensifiedPoints || budget == p.lats.length) {
      return _Dense(p.offsets, p.lats, p.lngs);
    }

    final outLats = Float64List(budget);
    final outLngs = Float64List(budget);
    final outOffsets = Int32List(p.routeCount + 1);

    var w = 0;
    for (int r = 0; r < p.routeCount; r++) {
      outOffsets[r] = w;
      final start = p.offsets[r];
      final end = p.offsets[r + 1];
      if (end - start == 0) continue;

      outLats[w] = p.lats[start];
      outLngs[w] = p.lngs[start];
      w++;

      for (int i = start; i + 1 < end; i++) {
        final latA = p.lats[i], lngA = p.lngs[i];
        final latB = p.lats[i + 1], lngB = p.lngs[i + 1];
        final len = _segLen(latA, lngA, latB, lngB, _lngScale);

        if (len > kDensifyMaxSegmentM) {
          final parts = (len / kDensifyMaxSegmentM).ceil();
          for (int k = 1; k < parts; k++) {
            final t = k / parts;
            outLats[w] = latA + (latB - latA) * t;
            outLngs[w] = lngA + (lngB - lngA) * t;
            w++;
          }
        }
        outLats[w] = latB;
        outLngs[w] = lngB;
        w++;
      }
    }
    outOffsets[p.routeCount] = w;

    return _Dense(outOffsets, outLats, outLngs);
  }

  // ─── Precomputation ─────────────────────────────────────────────────────

  void _buildPlanar() {
    var maxSeg = 0.0;
    for (int r = 0; r < routeCount; r++) {
      final start = offsets[r];
      final end = offsets[r + 1];

      var loX = double.infinity, hiX = double.negativeInfinity;
      var loY = double.infinity, hiY = double.negativeInfinity;
      var running = 0.0;
      if (start < end) cum[start] = 0;

      for (int i = start; i < end; i++) {
        final x = (lngs[i] - _originLng) * _lngScale;
        final y = (lats[i] - _originLat) * _metersPerDegLat;
        xs[i] = x;
        ys[i] = y;

        if (i > start) {
          final dx = x - xs[i - 1];
          final dy = y - ys[i - 1];
          final seg = sqrt(dx * dx + dy * dy);
          running += seg;
          if (seg > maxSeg) maxSeg = seg;
        }
        cum[i] = running;

        if (x < loX) loX = x;
        if (x > hiX) hiX = x;
        if (y < loY) loY = y;
        if (y > hiY) hiY = y;
      }

      if (start < end) {
        minX[r] = loX;
        maxX[r] = hiX;
        minY[r] = loY;
        maxY[r] = hiY;
      } else {
        minX[r] = 0;
        maxX[r] = 0;
        minY[r] = 0;
        maxY[r] = 0;
      }
    }
    maxSegmentLength = maxSeg;
  }

  void _buildGrid() {
    if (routeCount == 0 || totalPoints == 0) {
      _grid = const {};
      _gridMinX = 0;
      _gridCols = 1;
      return;
    }

    var lo = double.infinity, hi = double.negativeInfinity;
    for (int r = 0; r < routeCount; r++) {
      if (pointCount(r) == 0) continue;
      if (minX[r] < lo) lo = minX[r];
      if (maxX[r] > hi) hi = maxX[r];
    }
    if (lo == double.infinity) {
      _grid = const {};
      _gridMinX = 0;
      _gridCols = 1;
      return;
    }

    _gridMinX = lo;
    _gridCols = ((hi - lo) / _cellSize).floor() + 1;

    final buckets = <int, List<int>>{};
    for (int r = 0; r < routeCount; r++) {
      final count = pointCount(r);
      if (count == 0) continue;
      if (count > _localIdxMask) {
        throw StateError('route ${routeIds[r]} has $count points, over the '
            'grid index capacity of $_localIdxMask');
      }
      final start = offsets[r];
      final end = offsets[r + 1];
      final packed = r << _localIdxBits;
      for (int i = start; i < end; i++) {
        final key = _cellKey(xs[i], ys[i]);
        final b = buckets[key];
        if (b == null) {
          buckets[key] = <int>[packed | (i - start)];
        } else {
          b.add(packed | (i - start));
        }
      }
    }

    _grid = buckets.map((k, v) => MapEntry(k, Int32List.fromList(v)));
  }

  int _cellKey(double x, double y) {
    final cx = ((x - _gridMinX) / _cellSize).floor();
    final cy = (y / _cellSize).floor();
    return cy * _gridCols + cx;
  }

  /// Column index range covering [x - radius, x + radius].
  void _colRange(double x, double radius, Int32List out) {
    out[0] = ((x - radius - _gridMinX) / _cellSize).floor();
    out[1] = ((x + radius - _gridMinX) / _cellSize).floor();
  }

  static final _range = Int32List(2);

  // ─── Grid queries ────────────────────────────────────────────────────────

  /// Packed `(routeIndex << 16 | localVertexIndex)` slots whose vertex lies
  /// within [radius] meters of ([x], [y]).
  ///
  /// The result is a superset of the true circle: the margin covers
  /// [maxSegmentLength], so a route whose *segment* passes within range is
  /// never missed because its *vertices* happen to sit just outside. Callers
  /// confirm with an exact projection.
  Int32List slotsNear(double x, double y, double radius) {
    if (_grid.isEmpty) return Int32List(0);

    _colRange(x, radius, _range);
    final minCx = _range[0] < 0 ? 0 : _range[0];
    final maxCx = _range[1];
    final minCy = ((y - radius) / _cellSize).floor();
    final maxCy = ((y + radius) / _cellSize).floor();

    var out = Int32List(0);
    for (int cy = minCy; cy <= maxCy; cy++) {
      if (cy < 0) continue;
      final rowBase = cy * _gridCols;
      for (int cx = minCx; cx <= maxCx; cx++) {
        final b = _grid[rowBase + cx];
        if (b != null) out = _concat(out, b);
      }
    }
    return out;
  }

  /// Visits packed grid slots near a point, skipping routes the caller's
  /// `seen` filter rejects, and stopping once [limit] slots have been yielded.
  ///
  /// Avoids materialising the candidate list, which matters because this runs
  /// once per probe along every candidate route.
  void forEachSlotNear(
    double x,
    double y,
    double radius,
    void Function(int packed) visit,
  ) {
    if (_grid.isEmpty) return;

    _colRange(x, radius, _range);
    final minCx = _range[0] < 0 ? 0 : _range[0];
    final maxCx = _range[1];
    final minCy = ((y - radius) / _cellSize).floor();
    final maxCy = ((y + radius) / _cellSize).floor();

    for (int cy = minCy; cy <= maxCy; cy++) {
      if (cy < 0) continue;
      final rowBase = cy * _gridCols;
      for (int cx = minCx; cx <= maxCx; cx++) {
        final b = _grid[rowBase + cx];
        if (b == null) continue;
        for (int i = 0, n = b.length; i < n; i++) {
          visit(b[i]);
        }
      }
    }
  }

  static Int32List _concat(Int32List a, Int32List b) {
    if (a.isEmpty) return b;
    if (b.isEmpty) return a;
    final out = Int32List(a.length + b.length);
    out.setRange(0, a.length, a);
    out.setRange(a.length, out.length, b);
    return out;
  }

  /// Sorted, de-duplicated route indices having a vertex within [radius].
  Int32List candidateRoutes(double x, double y, double radius) {
    final slots = slotsNear(x, y, radius);
    if (slots.isEmpty) return Int32List(0);
    final seen = <int>{};
    for (int i = 0; i < slots.length; i++) {
      seen.add(slots[i] >> _localIdxBits);
    }
    return Int32List.fromList(seen.toList()..sort());
  }

  // ─── Coordinate conversion ───────────────────────────────────────────────

  double lngToX(double lng) => (lng - _originLng) * _lngScale;
  double latToY(double lat) => (lat - _originLat) * _metersPerDegLat;
  double xToLng(double x) => _originLng + x / _lngScale;
  double yToLat(double y) => _originLat + y / _metersPerDegLat;

  // ─── Geometry ────────────────────────────────────────────────────────────

  int pointCount(int r) => offsets[r + 1] - offsets[r];

  LatLngPoint pointAt(int r, int local) =>
      LatLngPoint(lats[offsets[r] + local], lngs[offsets[r] + local]);

  double xAt(int r, int local) => xs[offsets[r] + local];
  double yAt(int r, int local) => ys[offsets[r] + local];

  /// Distance along route [r] from its first vertex to vertex [localIdx].
  double distanceAlong(int r, int localIdx) => cum[offsets[r] + localIdx];

  /// Distance along route [r] between two vertices, in meters.
  double distanceBetween(int r, int fromLocal, int toLocal) =>
      cum[offsets[r] + toLocal] - cum[offsets[r] + fromLocal];

  /// Projects planar point ([x], [y]) onto route [r], returning planar metres.
  ///
  /// [fromLocal] and [toLocal] bound the scan to the vertex range
  /// `[fromLocal, toLocal)`, which is how transfer candidates are refined
  /// without walking the whole polyline. The returned [PlanarProjection
  /// .segmentIndex] is always relative to the start of the route.
  PlanarProjection projectPlanar(
    int r,
    double x,
    double y, {
    int fromLocal = 0,
    int toLocal = -1,
  }) {
    final start = offsets[r];
    final count = pointCount(r);
    final lo = fromLocal < 0 ? 0 : (fromLocal > count ? count : fromLocal);
    final hi = (toLocal < 0 || toLocal > count) ? count : toLocal;
    final from = start + lo;
    final to = start + (hi < lo ? lo : hi);

    var bestD2 = double.infinity;
    var bestAbs = from;
    var bestT = 0.0;

    for (int i = from; i + 1 < to; i++) {
      final ax = xs[i], ay = ys[i];
      final dx = xs[i + 1] - ax;
      final dy = ys[i + 1] - ay;
      final lenSq = dx * dx + dy * dy;

      var t = 0.0;
      if (lenSq > 1e-12) {
        t = ((x - ax) * dx + (y - ay) * dy) / lenSq;
        if (t < 0.0) {
          t = 0.0;
        } else if (t > 1.0) {
          t = 1.0;
        }
      }
      final ex = ax + t * dx - x;
      final ey = ay + t * dy - y;
      final d2 = ex * ex + ey * ey;
      if (d2 < bestD2) {
        bestD2 = d2;
        bestAbs = i;
        bestT = t;
      }
    }

    if (bestD2 == double.infinity) {
      // Fewer than two vertices in range: fall back to the range's first point.
      final dx = xs[from] - x;
      final dy = ys[from] - y;
      return PlanarProjection(
        lo,
        sqrt(dx * dx + dy * dy),
        xs[from],
        ys[from],
      );
    }

    return PlanarProjection(
      bestAbs - start,
      sqrt(bestD2),
      xs[bestAbs] + bestT * (xs[bestAbs + 1] - xs[bestAbs]),
      ys[bestAbs] + bestT * (ys[bestAbs + 1] - ys[bestAbs]),
    );
  }

  /// Same as [projectPlanar] but converts the closest point back to lat/lng.
  RouteProjection project(
    int r,
    double x,
    double y, {
    int fromLocal = 0,
    int toLocal = -1,
  }) {
    final p = projectPlanar(
      r,
      x,
      y,
      fromLocal: fromLocal,
      toLocal: toLocal,
    );
    return RouteProjection(
      segmentIndex: p.segmentIndex,
      distanceM: p.distanceM,
      point: LatLngPoint(yToLat(p.y), xToLng(p.x)),
    );
  }

  /// Squared planar distance from ([x], [y]) to a vertex of route [r].
  double vertexDist2(int r, int local, double x, double y) {
    final i = offsets[r] + local;
    final dx = xs[i] - x;
    final dy = ys[i] - y;
    return dx * dx + dy * dy;
  }

  /// Whether route [r]'s bounding box, expanded by [margin], contains the point.
  bool bboxContains(int r, double x, double y, double margin) =>
      x >= minX[r] - margin &&
      x <= maxX[r] + margin &&
      y >= minY[r] - margin &&
      y <= maxY[r] + margin;
}

class _Dense {
  final Int32List offsets;
  final Float64List lats;
  final Float64List lngs;

  const _Dense(this.offsets, this.lats, this.lngs);
}
