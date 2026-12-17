import '../../core/errors/result.dart';
import '../../routing/journey_search_service.dart';
import '../../routing/route_finder.dart';
import '../models/lat_lng_point.dart';
import '../repositories/bus_line_repository.dart';
import '../repositories/preferences_repository.dart';

class SearchJourney {
  final BusLineRepository _busLineRepo;
  final PreferencesRepository _preferencesRepo;

  SearchJourney(this._busLineRepo, this._preferencesRepo);

  Future<Result<JourneySearchResult>> call({
    required LatLngPoint origin,
    required LatLngPoint destination,
    required int cityId,
    required JourneySearchService service,
  }) async {
    try {
      if (!service.isWarm(cityId)) {
        final payload = await _busLineRepo.getRouteDrawingPayload(cityId);
        await service.ensureCity(payload, cityId);
      }
      final result = await service.findJourneys(origin, destination);
      await _preferencesRepo.markSearched();
      return Success(result);
    } catch (e) {
      return Failure('Journey search failed', error: e);
    }
  }
}
