import '../../data/datasources/favorites_datasource.dart';

abstract class FavoritesRepository {
  Future<List<FavoriteRoute>> getFavorites(String cityId);
  Future<void> addFavorite(String cityId, FavoriteRoute fav);
  Future<void> removeFavorite(String cityId, String fromStopId, String toStopId);
  Future<bool> isFavorite(String cityId, String fromStopId, String toStopId);
}
