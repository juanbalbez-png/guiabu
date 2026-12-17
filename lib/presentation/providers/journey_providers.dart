import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/models.dart';
import '../../routing/journey_search_service.dart';
import '../../routing/route_finder.dart';
import 'city_providers.dart';
import 'core_providers.dart';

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
