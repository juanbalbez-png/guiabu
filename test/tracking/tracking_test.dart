import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guiabu/core/network/ws_route.dart';
import 'package:guiabu/data/datasources/tracking_ws_datasource.dart';
import 'package:guiabu/domain/models/models.dart';
import 'package:guiabu/presentation/providers/providers.dart';

Map<String, dynamic> _bean(String imei, {String gps = 'A'}) => {
      'imei': imei,
      'latitud': -17.39,
      'longitud': -66.15,
      'velocidad': 20,
      'direccion': 90,
      'conectado': true,
      'fechaHora': '2026-12-18 10:00:00',
      'estadoGps': gps,
    };

/// Route [n] of client 5.
WsRoute _r(String n) => WsRoute(idCliente: '5', numeroRuta: n);

/// Position of [imei] on route key [key] (`idCliente:numeroRuta`).
VehiclePosition _pos(String imei, String key) =>
    VehiclePosition.fromJson(_bean(imei), route: key);

const _origin = LatLngPoint(0, 0);

JourneyLeg _leg(int lineId) => JourneyLeg(
      busLineId: lineId,
      busLineName: 'L$lineId',
      busLineType: 'Micro',
      routeType: 'Ida',
      walkStartPoint: _origin,
      boardingPoint: _origin,
      walkToBoardingM: 0,
      boardingIndex: 0,
      alightingIndex: 1,
      alightingPoint: _origin,
      onBusDistanceM: 0,
      busPolyline: const [],
    );

void main() {
  group('decodeFrame', () {
    test('single object with idCliente + numeroRuta', () {
      final out = TrackingWsDatasource.decodeFrame('{"idCliente":5,"numeroRuta":"12",'
          '"imei":"A","latitud":-17.4,"longitud":-66.1,"estadoGps":"A"}');
      expect(out.single.id, 'A');
      expect(out.single.route, '5:12');
      expect(out.single.latitude, -17.4);
      expect(out.single.gpsValid, isTrue);
    });

    test('data list inherits the outer route', () {
      final out = TrackingWsDatasource.decodeFrame('{"idCliente":"5","numeroRuta":45,'
          '"data":[{"imei":"A"},{"imei":"B","idCliente":7,"numeroRuta":"99"}]}');
      expect(out.map((p) => p.route), ['5:45', '7:99']);
    });

    test('legacy data string', () {
      final out = TrackingWsDatasource.decodeFrame('{"idCliente":5,"numeroRuta":"7",'
          '"data":"[{\\"imei\\":\\"Z\\",\\"estadoGps\\":\\"V\\"}]"}');
      expect(out.single.id, 'Z');
      expect(out.single.route, '5:7');
      expect(out.single.gpsValid, isFalse);
    });

    test('route needs both parts', () {
      final out = TrackingWsDatasource.decodeFrame('{"numeroRuta":"7","imei":"A"}');
      expect(out.single.route, isEmpty);
    });

    test('garbage yields nothing', () {
      expect(TrackingWsDatasource.decodeFrame('not json'), isEmpty);
      expect(TrackingWsDatasource.decodeFrame('42'), isEmpty);
    });

    test('gateway snapshot frame (last position per vehicle)', () {
      // Exactly what route-ws-gateway sends when a route is added.
      final out = TrackingWsDatasource.decodeFrame(
          '{"idCliente":"5","numeroRuta":"12","snapshot":true,"data":['
          '{"idCliente":5,"numeroRuta":"12","imei":"A","latitud":-17.1,"estadoGps":"A"},'
          '{"idCliente":5,"numeroRuta":"12","imei":"B","latitud":-17.2,"estadoGps":"A"}]}');
      expect(out.map((p) => '${p.route}/${p.id}'), ['5:12/A', '5:12/B']);
      expect(out.map((p) => p.latitude), [-17.1, -17.2]);
    });
  });

  group('VehiclesNotifier', () {
    test('keeps only tracked routes and the latest position per vehicle', () {
      final n = VehiclesNotifier()..retainRoutes({_r('1'), _r('2')});
      n.update(_pos('A', '5:1'));
      n.update(_pos('B', '5:2'));
      n.update(_pos('C', '5:3')); // not tracked
      n.update(_pos('D', '6:1')); // same number, another client: not tracked
      n.update(VehiclePosition.fromJson({..._bean('A'), 'velocidad': 50}, route: '5:1'));

      expect(n.state.keys, unorderedEquals(['A', 'B']));
      expect(n.state['A']!.speed, 50);

      n.retainRoutes({_r('2')});
      expect(n.state.keys, ['B']);
    });

    test('a snapshot older than the live position does not overwrite it', () {
      final n = VehiclesNotifier()..retainRoutes({_r('1')});
      VehiclePosition at(String time, double speed) => VehiclePosition.fromJson(
          {..._bean('A'), 'fechaHora': time, 'velocidad': speed}, route: '5:1');

      n.update(at('2026-12-18 10:00:05', 30)); // live
      n.update(at('2026-12-18 10:00:00', 10)); // snapshot that crossed it
      expect(n.state['A']!.speed, 30);

      n.update(at('2026-12-18 10:00:10', 40));
      expect(n.state['A']!.speed, 40);
    });

    test('switching routes shows the new route from its snapshot', () {
      final n = VehiclesNotifier()..retainRoutes({_r('1')});
      n.update(_pos('A', '5:1'));

      n.retainRoutes({_r('2')}); // user picks another route
      expect(n.state, isEmpty);
      for (final p in TrackingWsDatasource.decodeFrame('{"idCliente":"5","numeroRuta":"2",'
          '"snapshot":true,"data":[{"imei":"B","estadoGps":"A"}]}')) {
        n.update(p);
      }
      expect(n.state.keys, ['B']);
    });
  });

  group('trackedRoutesProvider', () {
    BusLine line(int id, String name, String? client) =>
        BusLine(id: id, name: name, type: 'Micro', cityId: 1, clientId: client);

    test('sends (IDCLIENTE, NAME) of the line, nearby route and journey legs', () async {
      final container = ProviderContainer(overrides: [
        busLinesProvider.overrideWith((ref) async => [
              line(10, '10', '5'),
              line(20, '9', '7'), // same name as another client's line is fine
              line(30, 'L30', '5'),
              line(40, '40', null), // no IDCLIENTE yet: not tracked
            ]),
      ]);
      addTearDown(container.dispose);
      await container.read(busLinesProvider.future);

      expect(container.read(trackedRoutesProvider), isEmpty);

      container.read(selectedBusLineProvider.notifier).state = line(10, '10', '5');
      container.read(selectedNearbyRouteProvider.notifier).state = const NearbyRoute(
        routeId: 500,
        busLineId: 20,
        busLineName: '9',
        busLineType: 'Micro',
        routeType: 'Vuelta',
        distanceM: 0,
        closestPoint: _origin,
        polyline: [],
      );
      container.read(selectedJourneyProvider.notifier).state = JourneyResult(
        origin: _origin,
        destination: _origin,
        legs: [_leg(30), _leg(10), _leg(40)],
        type: JourneyType.transfer,
        totalWalkingDistanceM: 0,
        totalOnBusDistanceM: 0,
        estimatedTotalTimeMin: 0,
      );

      expect(container.read(trackedRoutesProvider).map((r) => r.key),
          unorderedEquals(['5:10', '7:9', '5:L30']));

      container.read(selectedBusLineProvider.notifier).state = null;
      container.read(selectedNearbyRouteProvider.notifier).state = null;
      container.read(selectedJourneyProvider.notifier).state = null;
      expect(container.read(trackedRoutesProvider), isEmpty);
    });

    test('selected line is tracked even before the city lines load', () {
      final container = ProviderContainer(overrides: [
        busLinesProvider.overrideWith((ref) => Completer<List<BusLine>>().future),
      ]);
      addTearDown(container.dispose);

      container.read(selectedBusLineProvider.notifier).state = line(10, '10', '5');
      expect(container.read(trackedRoutesProvider), {_r('10')});
    });
  });
}
