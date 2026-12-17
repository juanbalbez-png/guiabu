import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/models.dart';
import 'city_providers.dart';
import 'core_providers.dart';

// ─── Bus Lines ──────────────────────────────────────────────

final busLinesProvider = FutureProvider<List<BusLine>>((ref) async {
  ref.keepAlive();
  final city = ref.watch(selectedCityProvider);
  final repo = ref.read(busLineRepositoryProvider);
  return repo.getBusLines(city.id);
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

  final repo = ref.read(busLineRepositoryProvider);
  return repo.getRouteDrawing(route.id);
});
