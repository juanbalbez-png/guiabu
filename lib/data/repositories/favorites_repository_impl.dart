import '../../domain/repositories/favorites_repository.dart';
import '../datasources/favorites_datasource.dart';

class FavoritesRepositoryImpl implements FavoritesRepository {
  final FavoritesDatasource _ds;

  FavoritesRepositoryImpl(this._ds);

  @override
  Future<List<FavoriteRoute>> getFavorites(String cityId) =>
      _ds.getFavorites(cityId);

  @override
  Future<void> addFavorite(String cityId, FavoriteRoute fav) =>
      _ds.addFavorite(cityId, fav);

  @override
  Future<void> removeFavorite(
          String cityId, String fromStopId, String toStopId) =>
      _ds.removeFavorite(cityId, fromStopId, toStopId);

  @override
  Future<bool> isFavorite(String cityId, String fromStopId, String toStopId) =>
      _ds.isFavorite(cityId, fromStopId, toStopId);
}
