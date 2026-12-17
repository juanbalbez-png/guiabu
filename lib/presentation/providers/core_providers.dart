import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/datasources/app_preferences.dart';
import '../../data/datasources/favorites_datasource.dart';
import '../../data/datasources/sqlite_datasource.dart';
import '../../data/repositories/bus_line_repository_impl.dart';
import '../../data/repositories/city_repository_impl.dart';
import '../../data/repositories/favorites_repository_impl.dart';
import '../../data/repositories/geocoding_repository_impl.dart';
import '../../data/repositories/preferences_repository_impl.dart';
import '../../domain/repositories/bus_line_repository.dart';
import '../../domain/repositories/city_repository.dart';
import '../../domain/repositories/favorites_repository.dart';
import '../../domain/repositories/geocoding_repository.dart';
import '../../domain/repositories/preferences_repository.dart';

enum MapMode { browse, settingOrigin, settingDestination, viewingResults, settingNearby }

// ─── Datasource Providers ──────────────────────────────────

final sqliteDatasourceProvider = Provider<SqliteDatasource>(
  (_) => SqliteDatasource(),
);

final appPreferencesProvider = Provider<PreferencesRepository>(
  (_) => PreferencesRepositoryImpl(AppPreferences()),
);

final favoritesDatasourceProvider = Provider<FavoritesRepository>(
  (_) => FavoritesRepositoryImpl(FavoritesDatasource()),
);

// ─── Repository Providers ──────────────────────────────────

final cityRepositoryProvider = Provider<CityRepository>(
  (ref) => CityRepositoryImpl(ref.read(sqliteDatasourceProvider)),
);

final busLineRepositoryProvider = Provider<BusLineRepository>(
  (ref) => BusLineRepositoryImpl(ref.read(sqliteDatasourceProvider)),
);

final geocodingRepositoryProvider = Provider<GeocodingRepository>(
  (_) => GeocodingRepositoryImpl(),
);
