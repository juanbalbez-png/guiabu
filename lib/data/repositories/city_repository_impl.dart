import '../../domain/models/city.dart';
import '../../domain/repositories/city_repository.dart';
import '../datasources/sqlite_datasource.dart';

class CityRepositoryImpl implements CityRepository {
  final SqliteDatasource _ds;

  CityRepositoryImpl(this._ds);

  @override
  Future<List<City>> getCities() => _ds.getCities();
}
