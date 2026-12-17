import '../models/bus_line_route.dart';
import '../models/bus_line.dart';
import '../../routing/route_index.dart';

abstract class BusLineRepository {
  Future<List<BusLine>> getBusLines(int cityId);
  Future<List<RoutePoint>> getRouteDrawing(int routeId);
  Future<RouteDrawingPayload> getRouteDrawingPayload(int cityId);
}
