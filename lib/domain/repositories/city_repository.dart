import '../models/city.dart';

abstract class CityRepository {
  Future<List<City>> getCities();
}
