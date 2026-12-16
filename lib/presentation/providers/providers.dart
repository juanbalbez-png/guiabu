import 'dart:async';

import 'package:flutter_map_tile_caching/flutter_map_tile_caching.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import '../../data/datasources/app_preferences.dart';
import '../../data/datasources/sqlite_datasource.dart';
import '../../data/datasources/favorites_datasource.dart';
import '../../domain/models/models.dart';
import '../../routing/journey_search_service.dart';
import '../../routing/route_finder.dart';

enum MapMode { browse, settingOrigin, settingDestination, viewingResults, settingNearby }

// ─── SQLite Datasource ──────────────────────────────────────

final sqliteDatasourceProvider = Provider<SqliteDatasource>(
  (_) => SqliteDatasource(),
);

// ─── Cities ─────────────────────────────────────────────────

final citiesProvider = FutureProvider<List<City>>((ref) async {
  ref.keepAlive();
  final ds = ref.read(sqliteDatasourceProvider);
  return ds.getCities();
});

final selectedCityProvider = StateProvider<City>(
  // Default to Cochabamba (id=2), replaced by [restoreLastCityProvider] once the
  // city list is available if another city was used last session.
  (_) => const City(
    id: 2,
    name: 'Cochabamba',
    centerLat: -17.3934,
    centerLng: -66.1568,
  ),
);

final appPreferencesProvider =
    Provider<AppPreferences>((_) => AppPreferences());

final citySelectionProvider = Provider<CitySelection>((ref) => CitySelection(ref));

/// Changes the selected city and remembers it for the next session.
class CitySelection {
  final Ref _ref;

  CitySelection(this._ref);

  Future<void> select(City city) async {
    if (_ref.read(selectedCityProvider).id == city.id) return;
    _ref.read(selectedCityProvider.notifier).state = city;
    await _ref.read(appPreferencesProvider).setLastCityId(city.id);

    // Start loading the city's routes now rather than when the user first
    // searches, so the wait overlaps with reading the form.
    unawaited(_warmCity(city.id));
  }

  /// Loads a city's routes in the background.
  ///
  /// Deliberately not awaited by [select]: the sheet must stay responsive, and
  /// a failure here only means the search will load the city itself.
  Future<void> _warmCity(int cityId) async {
    try {
      await readySearchService(_ref, cityId);
    } catch (_) {
      // Nothing to do: warming is an optimisation, never a requirement.
    }
  }
}

/// Reopens the app on the city used in the previous session.
///
/// A no-op when nothing was saved, when the saved city is already selected, or
/// when that city no longer exists in the database.
final restoreLastCityProvider = FutureProvider<void>((ref) async {
  final savedId = await ref.read(appPreferencesProvider).lastCityId();
  if (savedId == null) return;
  if (savedId == ref.read(selectedCityProvider).id) return;

  final cities = await ref.watch(citiesProvider.future);
  final match = cities.where((c) => c.id == savedId).firstOrNull;
  if (match == null) return;

  ref.read(selectedCityProvider.notifier).state = match;
});

// ─── Location Provider ──────────────────────────────────────

final userLocationProvider = StreamProvider<Position?>((ref) async* {
  bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
  if (!serviceEnabled) {
    yield null;
    return;
  }

  LocationPermission permission = await Geolocator.checkPermission();
  if (permission == LocationPermission.denied) {
    permission = await Geolocator.requestPermission();
    if (permission == LocationPermission.denied) {
      yield null;
      return;
    }
  }
  if (permission == LocationPermission.deniedForever) {
    yield null;
    return;
  }

  yield* Geolocator.getPositionStream(
    locationSettings: const LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 10, // update every 10 meters moved
    ),
  );
});

// ─── Bus Lines ──────────────────────────────────────────────

final busLinesProvider = FutureProvider<List<BusLine>>((ref) async {
  ref.keepAlive();
  final city = ref.watch(selectedCityProvider);
  final ds = ref.read(sqliteDatasourceProvider);
  return ds.getBusLines(city.id);
});

// ─── Search ─────────────────────────────────────────────────

final searchQueryProvider = StateProvider<String>((_) => '');

final filteredBusLinesProvider = FutureProvider<List<BusLine>>((ref) async {
  final query = ref.watch(searchQueryProvider).trim();
  final allLines = await ref.watch(busLinesProvider.future);

  if (query.isEmpty) return allLines;

  final lower = query.toLowerCase();
  return allLines.where((line) {
    return line.name.toLowerCase().contains(lower) ||
        line.type.toLowerCase().contains(lower) ||
        line.displayName.toLowerCase().contains(lower);
  }).toList();
});

// ─── Selected Route ─────────────────────────────────────────

final selectedBusLineProvider = StateProvider<BusLine?>((_) => null);
final selectedRouteTypeProvider = StateProvider<String>((_) => 'Ida');

final selectedRouteDrawingProvider =
    FutureProvider<List<RoutePoint>>((ref) async {
  final busLine = ref.watch(selectedBusLineProvider);
  final routeType = ref.watch(selectedRouteTypeProvider);
  if (busLine == null) return [];

  final route = busLine.routes.where((r) => r.typeRoute == routeType).firstOrNull;
  if (route == null || !route.hasDrawing) return [];

  final ds = ref.read(sqliteDatasourceProvider);
  return ds.getRouteDrawing(route.id);
});

// ─── Favorites ──────────────────────────────────────────────

final favoritesDatasourceProvider = Provider<FavoritesDatasource>(
  (_) => FavoritesDatasource(),
);

final favoritesProvider = FutureProvider<List<FavoriteRoute>>((ref) async {
  final city = ref.watch(selectedCityProvider);
  final ds = ref.read(favoritesDatasourceProvider);
  return ds.getFavorites(city.id.toString());
});

// ─── Journey Planning ──────────────────────────────────────

final mapModeProvider = StateProvider<MapMode>((_) => MapMode.browse);

final journeyOriginProvider = StateProvider<LatLngPoint?>((_) => null);

final journeyDestinationProvider = StateProvider<LatLngPoint?>((_) => null);

final originLabelProvider = StateProvider<String?>((_) => null);

final destinationLabelProvider = StateProvider<String?>((_) => null);

/// Background search service, held for the lifetime of the app.
///
/// Deliberately does not watch the selected city: the isolate caches an index
/// per city, so reloading on every city change would throw the warm index away
/// and spawn a new isolate for each switch. Callers go through
/// [readySearchService], which loads a city only when it is not already warm.
final journeySearchServiceProvider = FutureProvider<JourneySearchService>((
  ref,
) async {
  ref.keepAlive();

  // The selected city only defaults to Cochabamba until the saved one is
  // restored. Building the service first would index that default and then
  // index the real city, so every launch would pay to load two cities.
  await ref.watch(restoreLastCityProvider.future);

  final ds = ref.read(sqliteDatasourceProvider);
  final city = ref.read(selectedCityProvider);

  final service = JourneySearchService();
  ref.onDispose(service.dispose);
  try {
    await service.ensureCity(await ds.getRouteDrawingPayload(city.id), city.id);
  } catch (_) {
    await service.dispose();
    rethrow;
  }
  return service;
});

/// Returns a service that already has [cityId] indexed, loading it if needed.
///
/// Switching back to a city the isolate still holds costs nothing: neither the
/// database read nor the index build is repeated.
///
/// Overlapping calls for the same city share one load. Selecting a city warms it
/// while the user is still filling in the form, so a search can easily arrive
/// before the warm-up finishes; without this, both would load and index the
/// city and the user would wait for it twice.
Future<JourneySearchService> readySearchService(Ref ref, int cityId) {
  return _loadingCities.putIfAbsent(cityId, () async {
    final service = await ref.watch(journeySearchServiceProvider.future);
    if (!service.isWarm(cityId)) {
      final ds = ref.read(sqliteDatasourceProvider);
      await service.ensureCity(await ds.getRouteDrawingPayload(cityId), cityId);
    }
    return service;
  }).whenComplete(() => _loadingCities.remove(cityId));
}

/// City id → warm-up currently running, so callers can share it.
final Map<int, Future<JourneySearchService>> _loadingCities = {};

final journeyResultsProvider =
    FutureProvider<JourneySearchResult>((ref) async {
      final origin = ref.watch(journeyOriginProvider);
      final destination = ref.watch(journeyDestinationProvider);
      if (origin == null || destination == null) {
        return JourneySearchResult.empty;
      }

      final city = ref.watch(selectedCityProvider);
      final service = await readySearchService(ref, city.id);
      final result = await service.findJourneys(origin, destination);

      // The index is built now, so it is worth warming it at next startup.
      unawaited(ref.read(appPreferencesProvider).markSearched());

      return result;
    });

final selectedJourneyProvider = StateProvider<JourneyResult?>((_) => null);

// ─── Nearby Routes ────────────────────────────────────────

final nearbyPointProvider = StateProvider<LatLngPoint?>((_) => null);

final nearbyResultsProvider =
    FutureProvider<List<NearbyRoute>>((ref) async {
      final point = ref.watch(nearbyPointProvider);
      if (point == null) return [];

      final city = ref.watch(selectedCityProvider);
      final service = await readySearchService(ref, city.id);
      return service.findNearbyRoutes(point);
    });

final selectedNearbyRouteProvider = StateProvider<NearbyRoute?>((_) => null);
