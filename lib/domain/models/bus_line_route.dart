class BusLineRoute {
  final int id;
  final int busLineId;
  final String name; // e.g. "RUTA 3 IDA O-N"
  final String typeRoute; // "Ida" or "Vuelta"
  final List<RoutePoint> points;

  const BusLineRoute({
    required this.id,
    required this.busLineId,
    this.name = '',
    required this.typeRoute,
    this.points = const [],
  });

  /// Extracts the direction part from the route name (e.g. "O-N" from "RUTA 3 IDA O-N").
  String get direction {
    if (name.isEmpty) return '';
    final parts = name.split(' ');
    return parts.length >= 4 ? parts.sublist(3).join(' ') : '';
  }

  bool get hasDrawing => points.isNotEmpty;
}

class RoutePoint {
  final double latitude;
  final double longitude;
  final int order;

  const RoutePoint({
    required this.latitude,
    required this.longitude,
    required this.order,
  });
}
