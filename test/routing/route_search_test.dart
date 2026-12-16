import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:guiabu/domain/models/journey_result.dart';
import 'package:guiabu/domain/models/lat_lng_point.dart';
import 'package:guiabu/routing/route_finder.dart';
import 'package:guiabu/routing/route_index.dart';

/// Builds a payload from named polylines, so tests describe a network instead
/// of hand-maintaining flat typed lists.
RouteDrawingPayload payloadOf(List<(int, String, String, List<LatLngPoint>)> routes,
    {String routeType = 'Ida'}) {
  final ids = <int>[];
  final lineIds = <int>[];
  final names = <String>[];
  final types = <String>[];
  final routeTypes = <String>[];
  final offsets = <int>[0];
  final lats = <double>[];
  final lngs = <double>[];

  for (int i = 0; i < routes.length; i++) {
    final (id, name, busType, poly) = routes[i];
    ids.add(id);
    lineIds.add(100 + id);
    names.add(name);
    types.add(busType);
    routeTypes.add(routeType);
    for (final p in poly) {
      lats.add(p.lat);
      lngs.add(p.lng);
    }
    offsets.add(lats.length);
  }

  return RouteDrawingPayload(
    routeIds: Int32List.fromList(ids),
    busLineIds: Int32List.fromList(lineIds),
    busLineNames: names,
    busLineTypes: types,
    routeTypes: routeTypes,
    offsets: Int32List.fromList(offsets),
    lats: Float64List.fromList(lats),
    lngs: Float64List.fromList(lngs),
  );
}

List<LatLngPoint> line(LatLngPoint from, LatLngPoint to, {int steps = 1}) {
  return [
    for (int i = 0; i <= steps; i++)
      LatLngPoint(
        from.lat + (to.lat - from.lat) * i / steps,
        from.lng + (to.lng - from.lng) * i / steps,
      ),
  ];
}

void main() {
  // Roughly 1,063 m per 0.01 degrees of longitude at this latitude.
  const west = LatLngPoint(-17.39, -66.16);
  const east = LatLngPoint(-17.39, -66.15);
  const crossLat = -17.39;
  const crossLng = -66.155;

  group('RouteIndex', () {
    test('splits long segments so no segment exceeds the densify limit', () {
      final payload = payloadOf([(1, 'L1', 'T', line(west, east))]);
      final index = RouteIndex(payload);

      expect(index.totalPoints, greaterThan(2));
      expect(index.maxSegmentLength, lessThanOrEqualTo(kDensifyMaxSegmentM));

      for (int r = 0; r < index.routeCount; r++) {
        for (int i = 0; i + 1 < index.pointCount(r); i++) {
          final a = index.projectPlanar(r, index.xAt(r, i), index.yAt(r, i));
          expect(a.distanceM, lessThanOrEqualTo(kDensifyMaxSegmentM + 1e-6));
        }
      }
    });

    test('projects a point onto the nearest position of a polyline', () {
      final index = RouteIndex(payloadOf([(1, 'L1', 'T', line(west, east))]));
      final r = 0;

      // Slightly north of the line, so the projection must snap back onto it.
      final query = const LatLngPoint(crossLat + 0.0001, -66.155);
      final proj = index.project(r, index.lngToX(query.lng), index.latToY(query.lat));

      expect(proj.segmentIndex, greaterThanOrEqualTo(0));
      expect(proj.distanceM, lessThan(20));
      expect(proj.point.lng, closeTo(-66.155, 1e-6));
    });

    test('reports the routes whose vertices fall inside a radius', () {
      final index = RouteIndex(payloadOf([(1, 'L1', 'T', line(west, east))]));

      // candidateRoutes answers in local route indices, not database ids.
      final near = index.candidateRoutes(
        index.lngToX(crossLng),
        index.latToY(crossLat),
        100,
      );
      final far = index.candidateRoutes(
        index.lngToX(-66.20),
        index.latToY(-17.45),
        100,
      );

      expect(near, contains(0));
      expect(far, isEmpty);
    });
  });

  group('JourneySearch direct', () {
    test('returns a single-leg journey between two points on one route', () {
      final index = RouteIndex(payloadOf([
        (1, 'L1', 'T', line(west, east, steps: 8)),
      ]));
      final result = JourneySearch(index).findJourneys(
        LatLngPoint(crossLat, -66.158),
        LatLngPoint(crossLat, -66.152),
      );

      expect(result.journeys, isNotEmpty);
      final best = result.journeys.first;
      expect(best.type, JourneyType.direct);
      expect(best.legs, hasLength(1));
      expect(best.legs.single.busLineName, 'L1');
      expect(best.totalWalkingDistanceM, closeTo(0, 1));
      expect(best.totalOnBusDistanceM, greaterThan(500));
      expect(result.truncated, isFalse);
      expect(result.totalFound, result.journeys.length);
    });

    test('returns nothing when the origin is beyond the walking threshold', () {
      final index = RouteIndex(payloadOf([(1, 'L1', 'T', line(west, east))]));
      final result = JourneySearch(index).findJourneys(
        const LatLngPoint(-17.395, -66.158), // ~550 m off the line
        LatLngPoint(crossLat, -66.152),
      );

      expect(result.journeys, isEmpty);
      expect(result.totalFound, 0);
    });

    test('honours the walking threshold given in options', () {
      final index = RouteIndex(payloadOf([(1, 'L1', 'T', line(west, east))]));
      final origin = const LatLngPoint(-17.395, -66.158);

      expect(
        JourneySearch(index, const JourneySearchOptions(walkingThresholdM: 500))
            .findJourneys(origin, LatLngPoint(crossLat, -66.152))
            .journeys,
        isEmpty,
      );
      expect(
        JourneySearch(index, const JourneySearchOptions(walkingThresholdM: 800))
            .findJourneys(origin, LatLngPoint(crossLat, -66.152))
            .journeys,
        isNotEmpty,
      );
    });

    test('will not ride a route backwards', () {
      final index = RouteIndex(payloadOf([
        (1, 'L1', 'T', line(west, east, steps: 8)),
      ]));
      // Same segment, but the destination sits upstream of the origin.
      final result = JourneySearch(index).findJourneys(
        LatLngPoint(crossLat, -66.152),
        LatLngPoint(crossLat, -66.158),
      );

      expect(result.journeys, isEmpty);
    });
  });

  group('JourneySearch transfers', () {
    // Two routes crossing at (crossLat, crossLng).
    RouteIndex crossingNetwork() => RouteIndex(payloadOf([
          (1, 'L1', 'T', line(west, east, steps: 8)),
          (2, 'L2', 'T', [
            const LatLngPoint(-17.40, crossLng),
            LatLngPoint(crossLat, crossLng),
            const LatLngPoint(-17.38, crossLng),
          ]),
        ]));

    test('connects two routes that cross within the transfer threshold', () {
      final result = JourneySearch(crossingNetwork()).findJourneys(
        LatLngPoint(crossLat, -66.157),
        LatLngPoint(-17.385, crossLng),
      );

      expect(result.journeys, isNotEmpty);
      final transfer = result.journeys.firstWhere(
        (j) => j.type == JourneyType.transfer,
      );
      expect(transfer.legs, hasLength(2));
      expect(
        transfer.legs.map((l) => l.busLineName).toSet(),
        {'L1', 'L2'},
      );
      expect(transfer.totalWalkingDistanceM, closeTo(0, 25));
      expect(transfer.estimatedTotalTimeMin, lessThan(15));
    });

    test('rides each leg forwards and alights before the destination', () {
      final result = JourneySearch(crossingNetwork()).findJourneys(
        LatLngPoint(crossLat, -66.157),
        LatLngPoint(-17.385, crossLng),
      );
      final transfer = result.journeys.firstWhere(
        (j) => j.type == JourneyType.transfer,
      );

      for (final leg in transfer.legs) {
        expect(leg.alightingIndex, greaterThan(leg.boardingIndex));
        expect(leg.onBusDistanceM, greaterThan(0));
      }
    });

    test('will not transfer when the routes are too far apart', () {
      final index = RouteIndex(payloadOf([
        (1, 'L1', 'T', line(west, east, steps: 8)),
        (2, 'L2', 'T', [
          const LatLngPoint(-17.40, -66.14),
          LatLngPoint(crossLat, -66.14),
          const LatLngPoint(-17.38, -66.14),
        ]),
      ]));

      final result = JourneySearch(index).findJourneys(
        LatLngPoint(crossLat, -66.157),
        const LatLngPoint(-17.385, -66.14),
      );

      expect(
        result.journeys.where((j) => j.type == JourneyType.transfer),
        isEmpty,
      );
    });
  });

  group('JourneySearch ranking', () {
    test('caps results and reports the full count', () {
      // Fan of parallel routes between the same two points.
      final routes = <(int, String, String, List<LatLngPoint>)>[];
      for (int i = 0; i < 12; i++) {
        final offset = (i - 6) * 0.0004;
        routes.add((
          i + 1,
          'L${i + 1}',
          'T',
          [
            LatLngPoint(west.lat + offset, west.lng),
            LatLngPoint(east.lat + offset, east.lng),
          ],
        ));
      }
      final index = RouteIndex(payloadOf(routes));

      final all = JourneySearch(
        index,
        const JourneySearchOptions(maxResults: 1000),
      ).findJourneys(
        const LatLngPoint(-17.39, -66.158),
        const LatLngPoint(-17.39, -66.152),
      );
      final capped = JourneySearch(
        index,
        const JourneySearchOptions(maxResults: 3),
      ).findJourneys(
        const LatLngPoint(-17.39, -66.158),
        const LatLngPoint(-17.39, -66.152),
      );

      expect(all.journeys.length, greaterThan(3));
      expect(all.truncated, isFalse);
      expect(capped.journeys, hasLength(3));
      expect(capped.truncated, isTrue);
      expect(capped.totalFound, all.totalFound);
      // The cap keeps the head of the ranking, so the best journey survives.
      expect(
        capped.journeys.first.estimatedTotalTimeMin,
        all.journeys.first.estimatedTotalTimeMin,
      );
    });

    test('orders results by non-decreasing estimated time', () {
      final routes = <(int, String, String, List<LatLngPoint>)>[];
      for (int i = 0; i < 8; i++) {
        final offset = (i - 4) * 0.0005;
        routes.add((
          i + 1,
          'L${i + 1}',
          'T',
          [
            LatLngPoint(west.lat + offset, west.lng),
            LatLngPoint(east.lat + offset, east.lng),
          ],
        ));
      }
      final result = JourneySearch(RouteIndex(payloadOf(routes))).findJourneys(
        const LatLngPoint(-17.39, -66.158),
        const LatLngPoint(-17.39, -66.152),
      );

      final times = result.journeys.map((j) => j.estimatedTotalTimeMin).toList();
      expect(result.journeys, isNotEmpty);
      expect(times, orderedEquals(List.of(times)..sort()));
    });

    test('ranks by travel time, not by number of legs', () {
      // The direct route is a long detour; the two-leg route is much faster.
      final index = RouteIndex(payloadOf([
        (1, 'Detour', 'T', [
          const LatLngPoint(-17.40, -66.158),
          const LatLngPoint(-17.40, -66.152),
          const LatLngPoint(-17.39, -66.152),
          const LatLngPoint(-17.39, -66.158),
        ]),
        (2, 'A', 'T', [
          const LatLngPoint(-17.39, -66.158),
          const LatLngPoint(-17.3895, -66.155),
        ]),
        (3, 'B', 'T', [
          const LatLngPoint(-17.3895, -66.155),
          const LatLngPoint(-17.39, -66.152),
        ]),
      ]));

      final result = JourneySearch(index).findJourneys(
        const LatLngPoint(-17.39, -66.158),
        const LatLngPoint(-17.39, -66.152),
      );

      expect(result.journeys, isNotEmpty);
      // A transfer beats a slower direct ride.
      expect(result.journeys.first.type, JourneyType.transfer);
      expect(result.journeys.map((j) => j.type), contains(JourneyType.direct));
    });

    test('never lists a slower journey above a faster one', () {
      final index = RouteIndex(payloadOf([
        (1, 'Detour', 'T', [
          const LatLngPoint(-17.40, -66.158),
          const LatLngPoint(-17.40, -66.152),
          const LatLngPoint(-17.39, -66.152),
          const LatLngPoint(-17.39, -66.158),
        ]),
        (2, 'A', 'T', [
          const LatLngPoint(-17.39, -66.158),
          const LatLngPoint(-17.3895, -66.155),
        ]),
        (3, 'B', 'T', [
          const LatLngPoint(-17.3895, -66.155),
          const LatLngPoint(-17.39, -66.152),
        ]),
      ]));

      final result = JourneySearch(index).findJourneys(
        const LatLngPoint(-17.39, -66.158),
        const LatLngPoint(-17.39, -66.152),
      );

      final times = result.journeys.map((j) => j.estimatedTotalTimeMin).toList();
      for (var i = 1; i < times.length; i++) {
        expect(times[i], greaterThanOrEqualTo(times[i - 1]));
      }
    });
  });

  group('findNearbyRoutes', () {
    test('returns nearby routes sorted by distance', () {
      final index = RouteIndex(payloadOf([
        (1, 'Far', 'T', line(const LatLngPoint(-17.42, -66.18), const LatLngPoint(-17.42, -66.17))),
        (2, 'Near', 'T', line(west, east)),
      ]));

      final nearby = JourneySearch(index).findNearbyRoutes(crossLat == -17.39
          ? const LatLngPoint(-17.39, -66.155)
          : west);

      expect(nearby, isNotEmpty);
      expect(nearby.first.busLineName, 'Near');
      expect(nearby.first.routeId, 2);
      expect(nearby.first.distanceM, closeTo(0, 25));
      for (var i = 1; i < nearby.length; i++) {
        expect(nearby[i].distanceM, greaterThanOrEqualTo(nearby[i - 1].distanceM));
      }
    });

    test('respects the radius', () {
      final index = RouteIndex(payloadOf([(1, 'L1', 'T', line(west, east))]));

      expect(
        JourneySearch(index).findNearbyRoutes(const LatLngPoint(-17.45, -66.20)),
        isEmpty,
      );
    });
  });

}
