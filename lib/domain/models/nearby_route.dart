import 'lat_lng_point.dart';

class NearbyRoute {
  final int routeId;
  final int busLineId;
  final String busLineName;
  final String busLineType;
  final String routeType; // Ida / Vuelta
  final double distanceM; // distance from search point to closest point on route
  final LatLngPoint closestPoint; // nearest point on the polyline
  final List<LatLngPoint> polyline; // full route polyline

  const NearbyRoute({
    required this.routeId,
    required this.busLineId,
    required this.busLineName,
    required this.busLineType,
    required this.routeType,
    required this.distanceM,
    required this.closestPoint,
    required this.polyline,
  });
}
