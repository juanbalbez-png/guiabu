import 'dart:convert';
import 'dart:developer' as dev;

import '../../core/network/ws_client.dart';
import '../../domain/models/vehicle_position.dart';

/// Turns gateway frames into [VehiclePosition] updates.
///
/// A route is the pair `idCliente` + `numeroRuta` (see [WsRoute]). The gateway
/// forwards each Redis payload unchanged. Supported shapes (`R` stands for
/// `"idCliente":5, "numeroRuta":"9"`):
/// 1. `{R, "imei":..., "latitud":...}`             one position
/// 2. `{R, "data":[{...}, {...}]}`                 several positions
/// 3. `{R, "data":"<json-string>"}`                legacy wrapper
/// 4. `{R, "snapshot":true, "data":[{...}]}`       last position of each
///    vehicle, sent by the gateway when a route is added (shape 2)
/// Objects without their own route inherit the one of the enclosing message.
class TrackingWsDatasource {
  TrackingWsDatasource({required this.client});

  final WsClient client;

  /// Valid-fix positions for the routes the [client] is following.
  Stream<VehiclePosition> watchPositions() => client.messages
      .expand(decodeFrame)
      .where((p) => p.gpsValid && p.id.isNotEmpty);

  static List<VehiclePosition> decodeFrame(String text) {
    try {
      final parsed = jsonDecode(text);
      String? route;
      dynamic payload = parsed;
      if (parsed is Map<String, dynamic>) {
        route = WsRoute.keyOf(parsed['idCliente'], parsed['numeroRuta']);
        if (parsed.containsKey('data')) {
          final inner = parsed['data'];
          payload = inner is String ? jsonDecode(inner) : inner;
        }
      }

      if (payload is List) {
        return payload
            .whereType<Map<String, dynamic>>()
            .map((json) => VehiclePosition.fromJson(json, route: route))
            .toList();
      }
      if (payload is Map<String, dynamic>) {
        return [VehiclePosition.fromJson(payload, route: route)];
      }
    } catch (e) {
      dev.log('decode error: $e', name: 'TrackingWS');
    }
    return const [];
  }
}
