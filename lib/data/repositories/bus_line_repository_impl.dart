import '../../domain/models/bus_line.dart';
import '../../domain/models/bus_line_route.dart';
import '../../domain/repositories/bus_line_repository.dart';
import '../../routing/route_index.dart';
import '../datasources/sqlite_datasource.dart';

class BusLineRepositoryImpl implements BusLineRepository {
  final SqliteDatasource _ds;

  BusLineRepositoryImpl(this._ds);

  @override
  Future<List<BusLine>> getBusLines(int cityId) => _ds.getBusLines(cityId);

  @override
  Future<List<RoutePoint>> getRouteDrawing(int routeId) =>
      _ds.getRouteDrawing(routeId);

  @override
  Future<RouteDrawingPayload> getRouteDrawingPayload(int cityId) =>
      _ds.getRouteDrawingPayload(cityId);
}
