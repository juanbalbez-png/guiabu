// End-to-end check against a running route-ws-gateway + Redis.
// Skipped unless GUIABU_E2E_WS is set. Publish the positions FIRST (the test
// must get them from the gateway's last-position snapshot, not live):
//   redis-cli PUBLISH rutas.posiciones '{"idCliente":5,"numeroRuta":"12","imei":"E2E-12","latitud":-17.39,"longitud":-66.15,"estadoGps":"A"}'
//   redis-cli PUBLISH rutas.posiciones '{"idCliente":5,"numeroRuta":"45","imei":"E2E-45","latitud":-17.40,"longitud":-66.16,"estadoGps":"A"}'
//   $env:GUIABU_E2E_WS="ws://localhost:9018/websocket"; flutter test test/tracking/gateway_e2e_test.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:guiabu/core/network/ws_client.dart';
import 'package:guiabu/data/datasources/tracking_ws_datasource.dart';
import 'package:guiabu/domain/models/vehicle_position.dart';

void main() {
  final url = Platform.environment['GUIABU_E2E_WS'];

  test(
    'switching routes on one connection shows each route\'s last position',
    () async {
      final client = WsClient(url: url!);
      addTearDown(client.dispose);
      var connections = 0;
      client.connectionChanges.where((open) => open).listen((_) => connections++);
      final positions = TrackingWsDatasource(client: client).watchPositions().asBroadcastStream();

      Future<VehiclePosition> next(String imei) =>
          positions.firstWhere((p) => p.id == imei).timeout(const Duration(seconds: 10));

      final on12 = next('E2E-12');
      client.setRoutes({const WsRoute(idCliente: '5', numeroRuta: '12')});
      final p12 = await on12;
      expect(p12.route, '5:12');
      expect(p12.latitude, closeTo(-17.39, 1e-9));

      final on45 = next('E2E-45');
      client.setRoutes({const WsRoute(idCliente: '5', numeroRuta: '45')});
      final p45 = await on45;
      expect(p45.route, '5:45');

      expect(connections, 1, reason: 'route switch must not reconnect');
    },
    skip: url == null ? 'Set GUIABU_E2E_WS to run against a live gateway' : false,
  );
}
