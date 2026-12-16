import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:guiabu/data/datasources/route_payload_cache.dart';
import 'package:guiabu/domain/models/lat_lng_point.dart';
import 'package:guiabu/routing/route_index.dart';

RouteDrawingPayload _payload({
  required List<String> names,
  required List<String> types,
  required List<String> routeTypes,
  required List<List<LatLngPoint>> polylines,
}) {
  final ids = <int>[];
  final lineIds = <int>[];
  final offsets = <int>[0];
  final lats = <double>[];
  final lngs = <double>[];
  for (var i = 0; i < polylines.length; i++) {
    ids.add(1000 + i);
    lineIds.add(50 + i);
    for (final p in polylines[i]) {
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

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('gb_cache_test');
  });

  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  RoutePayloadCache cache([int dbVersion = 6]) =>
      RoutePayloadCache(dir, dbVersion);

  void expectSamePayload(RouteDrawingPayload a, RouteDrawingPayload b) {
    expect(b.routeIds, a.routeIds);
    expect(b.busLineIds, a.busLineIds);
    expect(b.busLineNames, a.busLineNames);
    expect(b.busLineTypes, a.busLineTypes);
    expect(b.routeTypes, a.routeTypes);
    expect(b.offsets, a.offsets);
    expect(b.lats, a.lats);
    expect(b.lngs, a.lngs);
  }

  test('round trips a payload unchanged', () async {
    final payload = _payload(
      names: ['Línea 1', 'Línea 2', 'Línea 3'],
      types: ['T', 'M', ''],
      routeTypes: ['Ida', 'Vuelta', 'Ida'],
      polylines: [
        [const LatLngPoint(-17.39, -66.16), const LatLngPoint(-17.4, -66.15)],
        [const LatLngPoint(-17.41, -66.17), const LatLngPoint(-17.42, -66.18)],
        [const LatLngPoint(-17.43, -66.19), const LatLngPoint(-17.44, -66.2)],
      ],
    );

    await cache().write(2, payload);
    final read = await cache().read(2);

    expect(read, isNotNull);
    expectSamePayload(payload, read!);
  });

  test('round trips unicode and empty names', () async {
    final payload = _payload(
      names: ['Ñandutí - Centro', '', 'Ñ'],
      types: ['', 'x', 'T'],
      routeTypes: ['Ida', 'Vuelta', 'Ida'],
      polylines: [
        [const LatLngPoint(0, 0), const LatLngPoint(1, 1)],
        [const LatLngPoint(2, 2), const LatLngPoint(3, 3)],
        [const LatLngPoint(4, 4), const LatLngPoint(5, 5)],
      ],
    );

    await cache().write(7, payload);
    final read = await cache().read(7);

    expect(read, isNotNull);
    expect(read!.busLineNames, ['Ñandutí - Centro', '', 'Ñ']);
    expectSamePayload(payload, read);
  });

  test('returns null for a city with no cache file', () async {
    expect(await cache().read(99), isNull);
  });

  test('keeps cities separate', () async {
    final a = _payload(
      names: ['A'],
      types: ['T'],
      routeTypes: ['Ida'],
      polylines: [
        [const LatLngPoint(1, 1), const LatLngPoint(2, 2)],
      ],
    );
    final b = _payload(
      names: ['B'],
      types: ['M'],
      routeTypes: ['Vuelta'],
      polylines: [
        [const LatLngPoint(3, 3), const LatLngPoint(4, 4)],
      ],
    );

    final c = cache();
    await c.write(2, a);
    await c.write(3, b);

    expect((await c.read(2))!.busLineNames, ['A']);
    expect((await c.read(3))!.busLineNames, ['B']);
  });

  test('ignores a cache written by a different database version', () async {
    final payload = _payload(
      names: ['A'],
      types: ['T'],
      routeTypes: ['Ida'],
      polylines: [
        [const LatLngPoint(1, 1), const LatLngPoint(2, 2)],
      ],
    );

    await cache(6).write(2, payload);

    // A data update bumps the version, which changes the file name.
    expect(await cache(7).read(2), isNull);
    expect(await cache(6).read(2), isNotNull);
  });

  test('ignores a truncated file instead of failing', () async {
    final payload = _payload(
      names: ['A', 'B'],
      types: ['T', 'T'],
      routeTypes: ['Ida', 'Ida'],
      polylines: [
        [const LatLngPoint(1, 1), const LatLngPoint(2, 2)],
        [const LatLngPoint(3, 3), const LatLngPoint(4, 4)],
      ],
    );

    final c = cache();
    await c.write(2, payload);

    final file = File(
      '${dir.path}/routes_v${RoutePayloadCache.formatVersion}_db6_city2.bin',
    );
    final full = file.readAsBytesSync();
    file.writeAsBytesSync(full.sublist(0, full.length ~/ 2), flush: true);

    expect(await c.read(2), isNull);
  });

  test('ignores a file belonging to another city', () async {
    final payload = _payload(
      names: ['A'],
      types: ['T'],
      routeTypes: ['Ida'],
      polylines: [
        [const LatLngPoint(1, 1), const LatLngPoint(2, 2)],
      ],
    );

    final c = cache();
    await c.write(2, payload);
    // Renaming the file must not make it readable as a different city.
    File('${dir.path}/routes_v${RoutePayloadCache.formatVersion}'
            '_db6_city3.bin')
        .writeAsBytesSync(
      File('${dir.path}/routes_v${RoutePayloadCache.formatVersion}'
              '_db6_city2.bin')
          .readAsBytesSync(),
      flush: true,
    );

    expect(await c.read(3), isNull);
    expect(await c.read(2), isNotNull);
  });

  test('round trips an empty city', () async {
    final payload = _payload(
      names: [],
      types: [],
      routeTypes: [],
      polylines: const [],
    );

    await cache().write(4, payload);
    final read = await cache().read(4);

    expect(read, isNotNull);
    expect(read!.routeCount, 0);
    expect(read.lats, isEmpty);
    expectSamePayload(payload, read);
  });

  test('a cached payload still builds a usable index', () async {
    final payload = _payload(
      names: ['L1'],
      types: ['T'],
      routeTypes: ['Ida'],
      polylines: [
        [const LatLngPoint(-17.39, -66.16), const LatLngPoint(-17.39, -66.15)],
      ],
    );

    await cache().write(2, payload);
    final read = (await cache().read(2))!;

    final index = RouteIndex(read);
    expect(index.routeCount, 1);
    expect(index.routeIds[0], 1000);
    expect(index.busLineNames[0], 'L1');
    expect(index.maxSegmentLength, lessThanOrEqualTo(kDensifyMaxSegmentM));
  });

  test('writing twice replaces the previous file', () async {
    final first = _payload(
      names: ['first'],
      types: ['T'],
      routeTypes: ['Ida'],
      polylines: [
        [const LatLngPoint(1, 1), const LatLngPoint(2, 2)],
      ],
    );
    final second = _payload(
      names: ['second', 'extra'],
      types: ['T', 'M'],
      routeTypes: ['Vuelta', 'Ida'],
      polylines: [
        [const LatLngPoint(3, 3), const LatLngPoint(4, 4)],
        [const LatLngPoint(5, 5), const LatLngPoint(6, 6)],
      ],
    );

    final c = cache();
    await c.write(2, first);
    await c.write(2, second);

    final read = (await c.read(2))!;
    expect(read.busLineNames, ['second', 'extra']);
    expect(read.routeCount, 2);
  });

  test('skips caching a payload whose offsets do not line up', () async {
    // The format is positional, so this cannot be encoded. It must be skipped
    // rather than throw while a city is loading.
    final bad = _payload(
      names: ['A'],
      types: ['T'],
      routeTypes: ['Ida'],
      polylines: [
        [const LatLngPoint(1, 1), const LatLngPoint(2, 2)],
      ],
    );
    final broken = RouteDrawingPayload(
      routeIds: bad.routeIds,
      busLineIds: bad.busLineIds,
      busLineNames: bad.busLineNames,
      busLineTypes: bad.busLineTypes,
      routeTypes: bad.routeTypes,
      offsets: Int32List.fromList([0, 0, 0]),
      lats: bad.lats,
      lngs: bad.lngs,
    );

    final c = cache();
    await c.write(2, broken);
    expect(await c.read(2), isNull);
  });

  test('large payload round trips without corruption', () async {
    final polylines = <List<LatLngPoint>>[];
    final names = <String>[];
    final types = <String>[];
    final routeTypes = <String>[];
    for (var r = 0; r < 240; r++) {
      names.add('Línea $r');
      types.add('T');
      routeTypes.add(r.isEven ? 'Ida' : 'Vuelta');
      polylines.add([
        for (var i = 0; i < 170; i++)
          LatLngPoint(-17.39 + i * 0.0001, -66.16 + r * 0.0001),
      ]);
    }
    final payload = _payload(
      names: names,
      types: types,
      routeTypes: routeTypes,
      polylines: polylines,
    );
    expect(payload.lats.length, 240 * 170);

    final c = cache();
    await c.write(2, payload);
    final read = (await c.read(2))!;

    expectSamePayload(payload, read);
  });
}
