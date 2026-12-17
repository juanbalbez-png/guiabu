import '../../domain/repositories/geocoding_repository.dart';
import '../datasources/nominatim_service.dart';

class GeocodingRepositoryImpl implements GeocodingRepository {
  @override
  Future<List<NominatimPlace>> search(String query,
      {double? centerLat, double? centerLng}) {
    return NominatimService.search(query,
        centerLat: centerLat, centerLng: centerLng);
  }
}
