import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/models.dart';
import 'city_providers.dart';
import 'journey_providers.dart';

// ─── Nearby Routes ────────────────────────────────────────

final nearbyPointProvider = StateProvider<LatLngPoint?>((_) => null);

final nearbyRadiusProvider = StateProvider<double>((_) => 2000.0);

final nearbyResultsProvider =
    FutureProvider<List<NearbyRoute>>((ref) async {
      final point = ref.watch(nearbyPointProvider);
      if (point == null) return [];

      final city = ref.watch(selectedCityProvider);
      if (kDebugMode) {
        debugPrint('[routes] nearbyResultsProvider: searching '
            'point=(${point.lat.toStringAsFixed(5)}, ${point.lng.toStringAsFixed(5)}) '
            'city=${city.name}(id=${city.id})');
      }

      final radius = ref.watch(nearbyRadiusProvider);

      final service = await readySearchService(ref, city.id);
      final results = await service.findNearbyRoutes(point, radiusM: radius);

      if (kDebugMode) {
        debugPrint('[routes] nearbyResultsProvider: found '
            '${results.length} nearby routes');
        for (final r in results) {
          debugPrint('[routes]   ${r.busLineName} (${r.routeType}) '
              '${r.distanceM.round()}m away');
        }
      }

      return results;
    });

final selectedNearbyRouteProvider = StateProvider<NearbyRoute?>((_) => null);
