import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/models.dart';
import 'core_providers.dart';
import 'journey_providers.dart';

// ─── Cities ─────────────────────────────────────────────────

final citiesProvider = FutureProvider<List<City>>((ref) async {
  ref.keepAlive();
  final repo = ref.read(cityRepositoryProvider);
  return repo.getCities();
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
