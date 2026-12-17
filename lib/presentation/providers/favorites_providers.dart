import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/datasources/favorites_datasource.dart';
import 'city_providers.dart';
import 'core_providers.dart';

// ─── Favorites ──────────────────────────────────────────────

final favoritesProvider = FutureProvider<List<FavoriteRoute>>((ref) async {
  final city = ref.watch(selectedCityProvider);
  final repo = ref.read(favoritesDatasourceProvider);
  return repo.getFavorites(city.id.toString());
});
