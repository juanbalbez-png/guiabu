import '../../core/errors/result.dart';
import '../../routing/journey_search_service.dart';
import '../models/lat_lng_point.dart';
import '../models/nearby_route.dart';
import '../repositories/bus_line_repository.dart';

class GetNearbyRoutes {
  final BusLineRepository _busLineRepo;

  GetNearbyRoutes(this._busLineRepo);

  Future<Result<List<NearbyRoute>>> call({
    required LatLngPoint point,
    required int cityId,
    required JourneySearchService service,
  }) async {
    try {
      if (!service.isWarm(cityId)) {
        final payload = await _busLineRepo.getRouteDrawingPayload(cityId);
        await service.ensureCity(payload, cityId);
      }
      final routes = await service.findNearbyRoutes(point);
      return Success(routes);
    } catch (e) {
      return Failure('Nearby routes search failed', error: e);
    }
  }
}
