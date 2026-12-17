import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/models.dart';
import 'city_providers.dart';
import 'journey_providers.dart';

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
