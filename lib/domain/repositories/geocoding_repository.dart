import '../../data/datasources/nominatim_service.dart';

abstract class GeocodingRepository {
  Future<List<NominatimPlace>> search(String query,
      {double? centerLat, double? centerLng});
}
