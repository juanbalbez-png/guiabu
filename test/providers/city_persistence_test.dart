import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guiabu/data/datasources/sqlite_datasource.dart';
import 'package:guiabu/domain/models/city.dart';
import 'package:guiabu/presentation/providers/providers.dart';
import 'package:guiabu/routing/route_index.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _cities = [
  City(id: 2, name: 'Cochabamba', centerLat: -17.3934, centerLng: -66.1568),
  City(id: 5, name: 'Santa Cruz', centerLat: -17.7833, centerLng: -63.1825),
  City(id: 9, name: 'La Paz', centerLat: -16.4897, centerLng: -68.1193),
];

/// Serves the city list without touching the bundled database.
class _StubDatasource extends SqliteDatasource {
  @override
  Future<List<City>> getCities() async => _cities;

  @override
  Future<RouteDrawingPayload> getRouteDrawingPayload(int cityId) async {
    return RouteDrawingPayload(
      routeIds: Int32List(0),
      busLineIds: Int32List(0),
      busLineNames: const [],
      busLineTypes: const [],
      routeTypes: const [],
      offsets: Int32List.fromList(const [0]),
      lats: Float64List(0),
      lngs: Float64List(0),
    );
  }
}

ProviderContainer _container() {
  return ProviderContainer(
    overrides: [sqliteDatasourceProvider.overrideWithValue(_StubDatasource())],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('defaults to Cochabamba when nothing was chosen before', () async {
    final container = _container();
    addTearDown(container.dispose);

    await container.read(restoreLastCityProvider.future);
    expect(container.read(selectedCityProvider).id, 2);
  });

  test('remembers a chosen city and restores it on the next session', () async {
    final first = _container();
    await first.read(citySelectionProvider).select(_cities[1]);
    expect(first.read(selectedCityProvider).id, 5);
    first.dispose();

    // A fresh container stands in for the next app launch.
    final second = _container();
    addTearDown(second.dispose);
    await second.read(restoreLastCityProvider.future);
    expect(second.read(selectedCityProvider).id, 5);
    expect(second.read(selectedCityProvider).name, 'Santa Cruz');
  });

  test('re-selecting the current city does not rewrite the preference', () async {
    final container = _container();
    addTearDown(container.dispose);

    await container.read(citySelectionProvider).select(_cities[1]);
    final prefs = await SharedPreferences.getInstance();
    prefs.clear();
    await prefs.reload();

    await container.read(citySelectionProvider).select(_cities[1]);

    expect(prefs.getInt('last_selected_city_id'), isNull);
    expect(container.read(selectedCityProvider).id, 5);
  });

  test('ignores a saved city that is no longer in the database', () async {
    SharedPreferences.setMockInitialValues({'last_selected_city_id': 999});
    final container = _container();
    addTearDown(container.dispose);

    await container.read(restoreLastCityProvider.future);
    expect(container.read(selectedCityProvider).id, 2);
  });

  test('keeps a city chosen during this session', () async {
    SharedPreferences.setMockInitialValues({'last_selected_city_id': 9});
    final container = _container();
    addTearDown(container.dispose);

    // The user picks a different city before the restore settles. Choosing
    // writes the new id straight away, so the restore sees it and stands down
    // rather than yanking the map back to the previous session's city.
    await container.read(citySelectionProvider).select(_cities[1]);
    await container.read(restoreLastCityProvider.future);

    expect(container.read(selectedCityProvider).id, 5);
  });

  test('tracks whether a search has ever been run', () async {
    final container = _container();
    addTearDown(container.dispose);

    final prefs = container.read(appPreferencesProvider);
    expect(await prefs.hasSearchedBefore(), isFalse);

    await prefs.markSearched();
    expect(await prefs.hasSearchedBefore(), isTrue);

    // Survives a restart.
    expect(await container.read(appPreferencesProvider).hasSearchedBefore(),
        isTrue);
  });
}
