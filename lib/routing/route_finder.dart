import 'dart:math';
import 'dart:typed_data';

import '../domain/models/journey_result.dart';
import '../domain/models/lat_lng_point.dart';
import '../domain/models/nearby_route.dart';
import 'route_index.dart';

/// Tunables for journey search.
class JourneySearchOptions {
  /// Maximum walking distance for a route to count as serving a point.
  final double walkingThresholdM;

  /// Maximum walking distance allowed between two routes at a transfer.
  final double transferThresholdM;

  final double walkingSpeedKmH;
  final double busSpeedKmH;

  /// Hard cap on materialised results. A downtown search can otherwise yield
  /// thousands of combinations, which is neither useful to a rider nor cheap
  /// to hold in memory or draw.
  final int maxResults;

  /// Vertices skipped between transfer probes on the first pass. Neighbouring
  /// probes are re-examined exactly afterwards, so this trades speed for a
  /// wider first sweep rather than changing the outcome.
  final int transferSampleStep;

  /// How many of the nearest routes at the origin are explored as the first
  /// leg. Bounds the worst case in dense city centres, where a 500 m walking
  /// radius can cover most of the network.
  final int maxTransferBoardings;

  const JourneySearchOptions({
    this.walkingThresholdM = 500.0,
    this.transferThresholdM = 400.0,
    this.walkingSpeedKmH = 4.5,
    this.busSpeedKmH = 15.0,
    this.maxResults = 25,
    this.transferSampleStep = 5,
    this.maxTransferBoardings = 60,
  });
}

/// Result of a journey search, including how many combinations existed in total.
class JourneySearchResult {
  /// Best journeys, ranked, at most `JourneySearchOptions.maxResults` long.
  final List<JourneyResult> journeys;

  /// Distinct journeys found before [JourneySearchOptions.maxResults] applied.
  final int totalFound;

  final Duration elapsed;

  const JourneySearchResult({
    required this.journeys,
    required this.totalFound,
    required this.elapsed,
  });

  bool get truncated => totalFound > journeys.length;

  static const empty = JourneySearchResult(
    journeys: [],
    totalFound: 0,
    elapsed: Duration.zero,
  );
}

/// Where a query point connects to a route.
class _Anchor {
  _Anchor(this.route, this.seg, this.dist, this.x, this.y);

  final int route;
  final int seg;
  final double dist;
  final double x;
  final double y;
}

/// A journey kept as plain numbers until ranking, so only the results that are
/// actually shown pay for polyline extraction and object construction.
class _Candidate {
  const _Candidate({
    required this.isTransfer,
    required this.score,
    required this.timeMin,
    required this.walkM,
    required this.busM,
    required this.aRoute,
    required this.aBoardSeg,
    required this.aAlightSeg,
    required this.aWalk,
    required this.aBus,
    required this.aBoardX,
    required this.aBoardY,
    required this.aAlightX,
    required this.aAlightY,
    required this.bRoute,
    required this.bBoardSeg,
    required this.bAlightSeg,
    required this.bWalk,
    required this.bBus,
    required this.bBoardX,
    required this.bBoardY,
    required this.bAlightX,
    required this.bAlightY,
    required this.destWalk,
  });

  final bool isTransfer;

  /// Ranking key: estimated minutes plus any transfer penalty.
  final double score;

  /// Honest estimate in minutes, excluding the ranking penalty.
  final int timeMin;

  final double walkM;
  final double busM;

  final int aRoute;
  final int aBoardSeg;
  final int aAlightSeg;
  final double aWalk;
  final double aBus;
  final double aBoardX;
  final double aBoardY;
  final double aAlightX;
  final double aAlightY;

  /// -1 when the journey is direct.
  final int bRoute;
  final int bBoardSeg;
  final int bAlightSeg;
  final double bWalk;
  final double bBus;
  final double bBoardX;
  final double bBoardY;
  final double bAlightX;
  final double bAlightY;

  /// Walking distance from the final alighting point to the destination.
  final double destWalk;
}

/// A proposed transfer, before exact refinement.
class _TransferHit {
  const _TransferHit(this.aIdx, this.bIdx, this.d2);

  final int aIdx;
  final int bIdx;
  final double d2;
}

/// Sparse per-search grid over the routes that can reach the destination.
///
/// Holds one representative vertex per (cell, route) rather than every vertex,
/// which keeps the transfer sweep cheap in dense areas. Exact positions are
/// recovered later by projection.
class _TransferGrid {
  final Map<int, Int32List> _cells;
  final double _minX;
  final int _cols;
  final double _cell;

  _TransferGrid(this._cells, this._minX, this._cols, this._cell);

  factory _TransferGrid.build(
    RouteIndex index,
    Int32List destSeg,
    double cell,
  ) {
    var lo = double.infinity, hi = double.negativeInfinity;
    for (int r = 0; r < index.routeCount; r++) {
      if (destSeg[r] < 0) continue;
      if (index.minX[r] < lo) lo = index.minX[r];
      if (index.maxX[r] > hi) hi = index.maxX[r];
    }
    if (lo == double.infinity) {
      return _TransferGrid(const {}, 0, 1, cell);
    }

    final cols = ((hi - lo) / cell).floor() + 1;
    final buckets = <int, List<int>>{};

    int keyOf(double x, double y) =>
        ((y / cell).floor()) * cols + ((x - lo) / cell).floor();

    for (int r = 0; r < index.routeCount; r++) {
      final endB = destSeg[r];
      if (endB < 0) continue;
      final packed = r << 16;
      for (int j = 0; j <= endB && j < index.pointCount(r); j++) {
        final key = keyOf(index.xAt(r, j), index.yAt(r, j));
        final b = buckets[key];
        if (b == null) {
          buckets[key] = <int>[packed | j];
        } else if (!b.any((v) => (v >> 16) == r)) {
          b.add(packed | j);
        }
      }
    }

    return _TransferGrid(
      buckets.map((k, v) => MapEntry(k, Int32List.fromList(v))),
      lo,
      cols,
      cell,
    );
  }

  void forEachNear(double x, double y, double radius, void Function(int) visit) {
    if (_cells.isEmpty) return;
    final minCx = ((x - radius - _minX) / _cell).floor();
    final maxCx = ((x + radius - _minX) / _cell).floor();
    final minCy = ((y - radius) / _cell).floor();
    final maxCy = ((y + radius) / _cell).floor();

    for (int cy = minCy; cy <= maxCy; cy++) {
      if (cy < 0) continue;
      final rowBase = cy * _cols;
      final cxLo = minCx < 0 ? 0 : minCx;
      for (int cx = cxLo; cx <= maxCx; cx++) {
        final b = _cells[rowBase + cx];
        if (b == null) continue;
        for (int i = 0, n = b.length; i < n; i++) {
          visit(b[i]);
        }
      }
    }
  }
}

/// Pure journey search over a prebuilt [RouteIndex].
///
/// Free of I/O and Flutter imports so it can run directly on a background
/// isolate.
class JourneySearch {
  final RouteIndex index;
  final JourneySearchOptions options;

  /// Route-id pairs discovered by the most recent transfer sweep, as
  /// `(firstLegRouteId, secondLegRouteId)`. Exposed for tests and diagnostics.
  List<(int, int)> lastTransferPairs = const [];

  JourneySearch(this.index, [this.options = const JourneySearchOptions()]);

  /// Routes whose polyline passes within [maxDist] of a planar point, each with
  /// its closest point.
  ///
  /// The bounding-box test is a complete prefilter: a route passing within
  /// [maxDist] of the point must have a box that does too, so nothing is
  /// skipped while the common case stays a cheap rejection.
  List<_Anchor> _anchors(double x, double y, double maxDist) {
    final out = <_Anchor>[];
    for (int r = 0; r < index.routeCount; r++) {
      if (!index.bboxContains(r, x, y, maxDist)) continue;
      final p = index.projectPlanar(r, x, y);
      if (p.distanceM > maxDist) continue;
      out.add(_Anchor(r, p.segmentIndex, p.distanceM, p.x, p.y));
    }
    return out;
  }

  JourneySearchResult findJourneys(
    LatLngPoint origin,
    LatLngPoint destination,
  ) {
    final sw = Stopwatch()..start();
    final opt = options;

    final ox = index.lngToX(origin.lng);
    final oy = index.latToY(origin.lat);
    final dxp = index.lngToX(destination.lng);
    final dyp = index.latToY(destination.lat);

    print('[routes] findJourneys: index has ${index.routeCount} routes, '
        '${index.totalPoints} total points');
    print('[routes] findJourneys: origin planar=(${ox.toStringAsFixed(1)}, '
        '${oy.toStringAsFixed(1)}), dest planar=(${dxp.toStringAsFixed(1)}, '
        '${dyp.toStringAsFixed(1)})');
    print('[routes] findJourneys: walkingThreshold=${opt.walkingThresholdM}m');

    final nearOrigin = _anchors(ox, oy, opt.walkingThresholdM);
    final nearDest = _anchors(dxp, dyp, opt.walkingThresholdM);

    print('[routes] findJourneys: anchors near origin=${nearOrigin.length}, '
        'near dest=${nearDest.length}');
    if (nearOrigin.isNotEmpty) {
      final closest = nearOrigin.reduce((a, b) => a.dist < b.dist ? a : b);
      print('[routes]   closest origin anchor: route=${index.busLineNames[closest.route]} '
          '(${index.routeTypes[closest.route]}) dist=${closest.dist.round()}m');
    }
    if (nearDest.isNotEmpty) {
      final closest = nearDest.reduce((a, b) => a.dist < b.dist ? a : b);
      print('[routes]   closest dest anchor: route=${index.busLineNames[closest.route]} '
          '(${index.routeTypes[closest.route]}) dist=${closest.dist.round()}m');
    }

    if (nearOrigin.isEmpty || nearDest.isEmpty) {
      print('[routes] findJourneys: NO RESULTS — '
          '${nearOrigin.isEmpty ? "no routes near origin" : "no routes near destination"} '
          'within ${opt.walkingThresholdM}m');
      return JourneySearchResult(
        journeys: const [],
        totalFound: 0,
        elapsed: sw.elapsed,
      );
    }

    // Destination attachment per route, or destSeg == -1 when unreachable.
    final n = index.routeCount;
    final destSeg = Int32List(n)..fillRange(0, n, -1);
    final destX = Float64List(n);
    final destY = Float64List(n);
    final destDist = Float64List(n);
    for (final a in nearDest) {
      destSeg[a.route] = a.seg;
      destX[a.route] = a.x;
      destY[a.route] = a.y;
      destDist[a.route] = a.dist;
    }

    final candidates = <_Candidate>[];

    // ─── Direct routes ───────────────────────────────────────────────────
    var directSkippedWrongDir = 0;
    var directSkippedNotAtDest = 0;
    for (final oa in nearOrigin) {
      final endSeg = destSeg[oa.route];
      if (endSeg < 0) {
        directSkippedNotAtDest++;
        continue;
      }
      if (oa.seg >= endSeg) {
        directSkippedWrongDir++;
        continue;
      }

      final busM = index.distanceBetween(oa.route, oa.seg, endSeg);
      final walkM = oa.dist + destDist[oa.route];
      final timeMin = _estimateTimeMin(walkM, busM, opt);
      candidates.add(_Candidate(
        isTransfer: false,
        score: _estimateTime(walkM, busM, opt),
        timeMin: timeMin,
        walkM: walkM,
        busM: busM,
        aRoute: oa.route,
        aBoardSeg: oa.seg,
        aAlightSeg: endSeg,
        aWalk: oa.dist,
        aBus: busM,
        aBoardX: oa.x,
        aBoardY: oa.y,
        aAlightX: destX[oa.route],
        aAlightY: destY[oa.route],
        bRoute: -1,
        bBoardSeg: 0,
        bAlightSeg: 0,
        bWalk: 0,
        bBus: 0,
        bBoardX: 0,
        bBoardY: 0,
        bAlightX: 0,
        bAlightY: 0,
        destWalk: destDist[oa.route],
      ));
    }

    final directCount = candidates.length;
    print('[routes] findJourneys: direct candidates=$directCount '
        '(skipped: wrongDirection=$directSkippedWrongDir, '
        'notAtDest=$directSkippedNotAtDest)');

    // ─── Transfers ───────────────────────────────────────────────────────
    final transfers = _findTransfers(nearOrigin, destSeg, destX, destY, destDist, opt);
    candidates.addAll(transfers);
    print('[routes] findJourneys: transfer candidates=${transfers.length}');

    // ─── Rank, then materialise only what will be shown ───────────────────
    // Ordered strictly by travel time, so the list never shows a slower
    // journey above a faster one. At equal time a direct ride wins over a
    // transfer, and less walking breaks any remaining tie.
    candidates.sort((a, b) {
      final c = a.score.compareTo(b.score);
      if (c != 0) return c;
      if (a.isTransfer != b.isTransfer) return a.isTransfer ? 1 : -1;
      final w = a.walkM.compareTo(b.walkM);
      if (w != 0) return w;
      return b.busM.compareTo(a.busM);
    });

    final totalFound = candidates.length;
    final limit = min(totalFound, opt.maxResults);
    final journeys = <JourneyResult>[
      for (int i = 0; i < limit; i++)
        _materialise(candidates[i], origin, destination),
    ];

    print('[routes] findJourneys: total=${candidates.length}, '
        'showing=$limit, elapsed=${sw.elapsedMilliseconds}ms');
    for (int i = 0; i < min(3, journeys.length); i++) {
      final j = journeys[i];
      final names = j.legs.map((l) => '${l.busLineName}(${l.routeType})').join(' → ');
      print('[routes]   #${i + 1}: $names ~${j.estimatedTotalTimeMin}min '
          'walk=${j.totalWalkingDistanceM.round()}m');
    }

    return JourneySearchResult(
      journeys: journeys,
      totalFound: totalFound,
      elapsed: sw.elapsed,
    );
  }

  /// Discovers viable (first leg, second leg) pairs and scores each one.
  List<_Candidate> _findTransfers(
    List<_Anchor> nearOrigin,
    Int32List destSeg,
    Float64List destX,
    Float64List destY,
    Float64List destDist,
    JourneySearchOptions opt,
  ) {
    final radius = opt.transferThresholdM;
    final radiusSq = radius * radius;
    final step = max(1, opt.transferSampleStep);
    final n = index.routeCount;

    // Explore the nearest boardings first; in a dense centre the 500 m walking
    // radius otherwise reaches most of the network.
    final boards = List<_Anchor>.of(nearOrigin)
      ..sort((a, b) => a.dist.compareTo(b.dist));
    final boardLimit = min(boards.length, opt.maxTransferBoardings);

    if (boardLimit == 0) return const [];

    final grid = _TransferGrid.build(index, destSeg, index.cellSize);

    // Wide enough that a crossing is never missed given the sampling stride:
    // the probe can be up to `step` segments from the true crossing, and any
    // segment is at most `maxSegmentLength` long.
    final probe = radius + index.maxSegmentLength * (step + 1.5);

    // pairKey -> tightest hit seen so far
    final hits = <int, _TransferHit>{};

    for (int bi = 0; bi < boardLimit; bi++) {
      final oa = boards[bi];
      final aRoute = oa.route;
      final aCount = index.pointCount(aRoute);
      final startA = oa.seg + 1;
      if (startA >= aCount) continue;

      for (int i = startA; i < aCount; i += step) {
        final ax = index.xAt(aRoute, i);
        final ay = index.yAt(aRoute, i);

        grid.forEachNear(ax, ay, probe, (int slot) {
          final b = slot >> 16;
          if (b == aRoute) return;

          final j = slot & 0xFFFF;
          final endB = destSeg[b];
          if (j >= endB) return;

          // Every candidate vertex is measured: a route usually appears in
          // several cells of the probe area, and short-circuiting on the first
          // one seen would discard the vertex that is actually closest.
          final d2 = index.vertexDist2(b, j, ax, ay);
          if (d2 > radiusSq) return;

          final key = aRoute * n + b;
          final cur = hits[key];
          if (cur == null || d2 < cur.d2) {
            hits[key] = _TransferHit(i, j, d2);
          }
        });
      }
    }

    if (hits.isEmpty) {
      lastTransferPairs = const [];
      return const [];
    }

    lastTransferPairs = [
      for (final key in hits.keys) (index.routeIds[key ~/ n], index.routeIds[key % n]),
    ];

    final originByRoute = <int, _Anchor>{};
    for (final a in nearOrigin) {
      originByRoute[a.route] = a;
    }

    final out = <_Candidate>[];
    for (final entry in hits.entries) {
      final aRoute = entry.key ~/ n;
      final bRoute = entry.key % n;
      final oa = originByRoute[aRoute];
      if (oa == null) continue;

      final c = _refineAndScore(
        oa: oa,
        aRoute: aRoute,
        bRoute: bRoute,
        hit: entry.value,
        destSeg: destSeg,
        destX: destX,
        destY: destY,
        destDist: destDist,
        step: step,
        radiusSq: radiusSq,
        opt: opt,
      );
      if (c != null) out.add(c);
    }
    return out;
  }

  /// Re-examines the neighbourhood of a proposed transfer to get an exact
  /// boarding/alighting pair, then scores the journey.
  _Candidate? _refineAndScore({
    required _Anchor oa,
    required int aRoute,
    required int bRoute,
    required _TransferHit hit,
    required Int32List destSeg,
    required Float64List destX,
    required Float64List destY,
    required Float64List destDist,
    required int step,
    required double radiusSq,
    required JourneySearchOptions opt,
  }) {
    final endB = destSeg[bRoute];
    if (endB < 0) return null;
    final bCount = index.pointCount(bRoute);

    var bestA = hit.aIdx;
    var bestB = hit.bIdx;
    var bestD2 = double.infinity;
    var bestX = 0.0, bestY = 0.0;

    // Project points of A onto a window of B, so a coarse first sweep cannot
    // hide a tighter crossing.
    final window = step + 2;
    final bFrom = max(0, hit.bIdx - window);
    final bTo = min(bCount, hit.bIdx + window + 2);

    void considerA(int ai) {
      final p = index.projectPlanar(
        bRoute,
        index.xAt(aRoute, ai),
        index.yAt(aRoute, ai),
        fromLocal: bFrom,
        toLocal: bTo,
      );
      if (p.segmentIndex >= endB) return;
      final d2 = p.distanceM * p.distanceM;
      if (d2 < bestD2) {
        bestD2 = d2;
        bestA = ai;
        bestB = p.segmentIndex;
        bestX = p.x;
        bestY = p.y;
      }
    }

    for (int d = -step; d <= step; d++) {
      final ai = hit.aIdx + d;
      if (ai < 0 || ai >= index.pointCount(aRoute)) continue;
      considerA(ai);
    }

    // Project the reverse direction too, which catches crossings where B's
    // vertices are sparser than A's.
    for (int d = -2; d <= 2; d++) {
      final bj = hit.bIdx + d;
      if (bj < 0 || bj >= endB) continue;
      final p = index.projectPlanar(
        aRoute,
        index.xAt(bRoute, bj),
        index.yAt(bRoute, bj),
        fromLocal: max(0, hit.aIdx - step - 2),
        toLocal: min(index.pointCount(aRoute), hit.aIdx + step + 3),
      );
      // The alighting point has to be after where we boarded.
      if (p.segmentIndex <= oa.seg) continue;
      final d2 = p.distanceM * p.distanceM;
      if (d2 < bestD2) {
        bestD2 = d2;
        bestA = p.segmentIndex;
        bestB = bj;
        bestX = p.x;
        bestY = p.y;
      }
    }

    if (bestD2 == double.infinity) return null;
    if (bestD2 > radiusSq) return null;

    final transferM = sqrt(bestD2);
    final busA = index.distanceBetween(aRoute, oa.seg, bestA);
    final busB = index.distanceBetween(bRoute, bestB, endB);
    final walkM = oa.dist + transferM + destDist[bRoute];
    final busM = busA + busB;
    final timeMin = _estimateTimeMin(walkM, busM, opt);

    return _Candidate(
      isTransfer: true,
      score: _estimateTime(walkM, busM, opt),
      timeMin: timeMin,
      walkM: walkM,
      busM: busM,
      aRoute: aRoute,
      aBoardSeg: oa.seg,
      aAlightSeg: bestA,
      aWalk: oa.dist,
      aBus: busA,
      aBoardX: oa.x,
      aBoardY: oa.y,
      aAlightX: bestX,
      aAlightY: bestY,
      bRoute: bRoute,
      bBoardSeg: bestB,
      bAlightSeg: endB,
      bWalk: transferM,
      bBus: busB,
      bBoardX: bestX,
      bBoardY: bestY,
      bAlightX: destX[bRoute],
      bAlightY: destY[bRoute],
      destWalk: destDist[bRoute],
    );
  }

  int _estimateTimeMin(double walkingM, double busM, JourneySearchOptions opt) {
    return _estimateTime(walkingM, busM, opt).ceil();
  }

  /// Unrounded travel time in minutes. Ranking uses this so that journeys are
  /// ordered by real duration, while the estimate shown to the user stays a
  /// whole number of minutes.
  double _estimateTime(double walkingM, double busM, JourneySearchOptions opt) {
    final walkMin = (walkingM / 1000) / opt.walkingSpeedKmH * 60;
    final busMin = (busM / 1000) / opt.busSpeedKmH * 60;
    return walkMin + busMin;
  }

  // ─── Materialisation ────────────────────────────────────────────────────

  LatLngPoint _pt(double x, double y) =>
      LatLngPoint(index.yToLat(y), index.xToLng(x));

  JourneyResult _materialise(
    _Candidate c,
    LatLngPoint origin,
    LatLngPoint destination,
  ) {
    final first = JourneyLeg(
      busLineId: index.busLineIds[c.aRoute],
      busLineName: index.busLineNames[c.aRoute],
      busLineType: index.busLineTypes[c.aRoute],
      routeType: index.routeTypes[c.aRoute],
      walkStartPoint: origin,
      boardingPoint: _pt(c.aBoardX, c.aBoardY),
      walkToBoardingM: c.aWalk,
      boardingIndex: c.aBoardSeg,
      alightingIndex: c.aAlightSeg,
      alightingPoint: _pt(c.aAlightX, c.aAlightY),
      onBusDistanceM: c.aBus,
      busPolyline: _busPath(
        c.aRoute,
        c.aBoardSeg,
        c.aAlightSeg,
        _pt(c.aBoardX, c.aBoardY),
        _pt(c.aAlightX, c.aAlightY),
      ),
      walkFromAlightingM: c.isTransfer ? 0 : c.destWalk,
    );

    if (!c.isTransfer) {
      return JourneyResult(
        origin: origin,
        destination: destination,
        type: JourneyType.direct,
        totalWalkingDistanceM: c.walkM,
        totalOnBusDistanceM: c.busM,
        estimatedTotalTimeMin: c.timeMin,
        legs: [first],
      );
    }

    final second = JourneyLeg(
      busLineId: index.busLineIds[c.bRoute],
      busLineName: index.busLineNames[c.bRoute],
      busLineType: index.busLineTypes[c.bRoute],
      routeType: index.routeTypes[c.bRoute],
      walkStartPoint: _pt(c.aAlightX, c.aAlightY),
      boardingPoint: _pt(c.bBoardX, c.bBoardY),
      walkToBoardingM: c.bWalk,
      boardingIndex: c.bBoardSeg,
      alightingIndex: c.bAlightSeg,
      alightingPoint: _pt(c.bAlightX, c.bAlightY),
      onBusDistanceM: c.bBus,
      busPolyline: _busPath(
        c.bRoute,
        c.bBoardSeg,
        c.bAlightSeg,
        _pt(c.bBoardX, c.bBoardY),
        _pt(c.bAlightX, c.bAlightY),
      ),
      walkFromAlightingM: c.destWalk,
    );

    return JourneyResult(
      origin: origin,
      destination: destination,
      type: JourneyType.transfer,
      totalWalkingDistanceM: c.walkM,
      totalOnBusDistanceM: c.busM,
      estimatedTotalTimeMin: c.timeMin,
      legs: [first, second],
    );
  }

  /// Vertices from [fromSeg] to [toSeg], capped with the exact projected
  /// endpoints so the drawn line meets the walking legs precisely.
  List<LatLngPoint> _busPath(
    int r,
    int fromSeg,
    int toSeg,
    LatLngPoint fromPt,
    LatLngPoint toPt,
  ) {
    final count = index.pointCount(r);
    final last = min(toSeg, count - 1);
    final out = <LatLngPoint>[];

    if (fromSeg < last) {
      out.add(fromPt);
      for (int i = fromSeg; i <= last; i++) {
        final p = index.pointAt(r, i);
        final tail = out.last;
        if (p.lat == tail.lat && p.lng == tail.lng) continue;
        out.add(p);
      }
    }
    if (out.isEmpty || out.last.lat != toPt.lat || out.last.lng != toPt.lng) {
      out.add(toPt);
    }
    return out;
  }

  // ─── Nearby routes ──────────────────────────────────────────────────────

  List<NearbyRoute> findNearbyRoutes(
    LatLngPoint point, {
    int limit = 5,
    double radiusM = 2000,
  }) {
    final x = index.lngToX(point.lng);
    final y = index.latToY(point.lat);

    print('[routes] findNearbyRoutes: index has ${index.routeCount} routes, '
        'point planar=(${x.toStringAsFixed(1)}, ${y.toStringAsFixed(1)}), '
        'radius=${radiusM}m');

    var bboxPassed = 0;
    final scored = <NearbyRoute>[];
    for (int r = 0; r < index.routeCount; r++) {
      if (!index.bboxContains(r, x, y, radiusM)) continue;
      bboxPassed++;
      final p = index.projectPlanar(r, x, y);
      scored.add(NearbyRoute(
        routeId: index.routeIds[r],
        busLineId: index.busLineIds[r],
        busLineName: index.busLineNames[r],
        busLineType: index.busLineTypes[r],
        routeType: index.routeTypes[r],
        distanceM: p.distanceM,
        closestPoint: LatLngPoint(index.yToLat(p.y), index.xToLng(p.x)),
        polyline: _fullPolyline(r),
      ));
    }

    print('[routes] findNearbyRoutes: bbox passed=$bboxPassed, '
        'within radius=${scored.length}');

    if (scored.length > limit) {
      scored.sort((a, b) => a.distanceM.compareTo(b.distanceM));
      return scored.sublist(0, limit);
    }
    return scored;
  }

  List<LatLngPoint> _fullPolyline(int r) {
    final n = index.pointCount(r);
    return List<LatLngPoint>.generate(
      n,
      (i) => index.pointAt(r, i),
      growable: false,
    );
  }
}
