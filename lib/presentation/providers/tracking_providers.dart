import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/ws_config.dart';
import '../../core/network/ws_client.dart';
import '../../data/datasources/tracking_ws_datasource.dart';
import '../../domain/models/models.dart';
import 'bus_line_providers.dart';
import 'journey_providers.dart';
import 'nearby_providers.dart';

/// Gateway routes for everything currently drawn on the map: the selected
/// line, the selected nearby route and the legs of the selected journey.
///
/// A gateway route is the pair (idCliente, numeroRuta) = (`BUS_LINE.IDCLIENTE`,
/// `BUS_LINE.NAME`). The same bus serves both directions (Ida/Vuelta), so the
/// route is the line, not the direction. Lines without an IDCLIENTE cannot be
/// tracked and are left out.
// TODO: tracking disabled — return empty set to prevent WebSocket connections.
final trackedRoutesProvider = Provider<Set<WsRoute>>((ref) {
  /*final lineIds = <int>{};

  final line = ref.watch(selectedBusLineProvider);
  if (line != null) lineIds.add(line.id);

  final nearby = ref.watch(selectedNearbyRouteProvider);
  if (nearby != null) lineIds.add(nearby.busLineId);

  final journey = ref.watch(selectedJourneyProvider);
  if (journey != null) {
    for (final leg in journey.legs) {
      lineIds.add(leg.busLineId);
    }
  }
  if (lineIds.isEmpty) return const {};

  // Nearby routes and journey legs only carry the line id: the client id and
  // the line name come from the city's lines.
  final byId = {
    for (final l in ref.watch(busLinesProvider).valueOrNull ?? const <BusLine>[]) l.id: l,
  };
  if (line != null) byId[line.id] = line;

  return {
    for (final id in lineIds)
      if (wsRouteOf(byId[id]) case final route?) route,
  };*/

  return const {};
});

/// The gateway route of [line], or `null` when it has no client id or name.
WsRoute? wsRouteOf(BusLine? line) {
  final client = line?.clientId?.trim() ?? '';
  final name = line?.name.trim() ?? '';
  if (client.isEmpty || name.isEmpty) return null;
  return WsRoute(idCliente: client, numeroRuta: name);
}

/// Single WebSocket client for the app. It connects only while
/// [trackedRoutesProvider] is non-empty, so an idle app holds no connection.
/// No login: the gateway runs without auth for now. When anonymous tokens
/// exist, pass a `tokenProvider` here.
final wsClientProvider = Provider<WsClient>((ref) {
  final client = WsClient(url: WsConfig.wsUrl);
  ref.onDispose(client.dispose);

  client.setRoutes(ref.read(trackedRoutesProvider));
  ref.listen<Set<WsRoute>>(trackedRoutesProvider, (_, next) => client.setRoutes(next));
  return client;
});

/// Latest position per vehicle (keyed by IMEI), only for the tracked routes.
final vehiclePositionsProvider =
    StateNotifierProvider<VehiclesNotifier, Map<String, VehiclePosition>>((ref) {
  final notifier = VehiclesNotifier()..retainRoutes(ref.read(trackedRoutesProvider));
  ref.listen<Set<WsRoute>>(trackedRoutesProvider, (_, next) => notifier.retainRoutes(next));

  final client = ref.watch(wsClientProvider);
  final subscription =
      TrackingWsDatasource(client: client).watchPositions().listen(notifier.update);
  ref.onDispose(subscription.cancel);

  return notifier;
});

/// Keeps the latest [VehiclePosition] per IMEI for the tracked routes.
class VehiclesNotifier extends StateNotifier<Map<String, VehiclePosition>> {
  VehiclesNotifier() : super(const {});

  /// Keys ([WsRoute.key]) of the tracked routes.
  Set<String> _routes = const {};

  void update(VehiclePosition pos) {
    // Frames can still arrive for a route the user just left.
    if (pos.route.isNotEmpty && !_routes.contains(pos.route)) return;
    // A route's snapshot and a live frame can cross: never go back in time.
    final current = state[pos.id];
    if (current != null && pos.isOlderThan(current)) return;
    state = {...state, pos.id: pos};
  }

  /// Drops vehicles of routes no longer shown.
  void retainRoutes(Set<WsRoute> routes) {
    _routes = {for (final r in routes) r.key};
    final kept = {
      for (final e in state.entries)
        if (e.value.route.isEmpty || _routes.contains(e.value.route)) e.key: e.value,
    };
    if (kept.length != state.length) state = kept;
  }

  void clear() => state = const {};
}
