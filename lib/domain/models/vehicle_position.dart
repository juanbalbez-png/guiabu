import '../../core/network/ws_route.dart';

/// Real-time vehicle position received from the tracking WebSocket.
class VehiclePosition {
  const VehiclePosition({
    required this.id,
    required this.route,
    required this.latitude,
    required this.longitude,
    required this.speed,
    required this.heading,
    required this.connected,
    required this.timestamp,
    required this.gpsValid,
  });

  /// IMEI identifier of the GPS device.
  final String id;

  /// Gateway route key `"<idCliente>:<numeroRuta>"` (see [WsRoute.key]) this
  /// position was published for; empty when the payload does not say.
  final String route;

  final double latitude;
  final double longitude;

  /// Speed in km/h.
  final double speed;

  /// Bearing / direction in degrees.
  final double heading;

  /// Whether the device is currently reporting.
  final bool connected;

  /// Server-side timestamp string.
  final String timestamp;

  /// `true` when `estadoGps == "A"` (active / valid fix).
  final bool gpsValid;

  /// Parse from the `UbicacionActualesBean` JSON format used by the backend.
  /// The route comes from the object's own `idCliente` + `numeroRuta`, or
  /// else from [route], the key of the enclosing gateway message.
  factory VehiclePosition.fromJson(Map<String, dynamic> json, {String? route}) {
    return VehiclePosition(
      id: json['imei']?.toString() ?? '',
      route: WsRoute.keyOf(json['idCliente'], json['numeroRuta']) ?? route ?? '',
      latitude: (json['latitud'] as num?)?.toDouble() ?? 0,
      longitude: (json['longitud'] as num?)?.toDouble() ?? 0,
      speed: (json['velocidad'] as num?)?.toDouble() ?? 0,
      heading: (json['direccion'] as num?)?.toDouble() ?? 0,
      connected: json['conectado'] == true || json['conectado'] == 1,
      timestamp: json['fechaHora']?.toString() ?? '',
      gpsValid: json['estadoGps'] == 'A',
    );
  }

  /// Whether this report is older than [other], comparing the server
  /// timestamps (`yyyy-MM-dd HH:mm:ss`, which sorts as text). Unknown or
  /// differently formatted timestamps never count as older.
  bool isOlderThan(VehiclePosition other) =>
      timestamp.isNotEmpty &&
      timestamp.length == other.timestamp.length &&
      timestamp.compareTo(other.timestamp) < 0;

  @override
  String toString() =>
      'VehiclePosition($id, route=$route, $latitude, $longitude, spd=$speed, hdg=$heading, gps=$gpsValid)';
}
