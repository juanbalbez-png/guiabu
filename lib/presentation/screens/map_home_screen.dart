import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_map_tile_caching/flutter_map_tile_caching.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';
import 'dart:math' as math;
import '../../core/app_colors.dart';
import '../../domain/models/models.dart';
import '../providers/providers.dart';
import '../widgets/route_search_sheet.dart';
import '../widgets/route_info_bar.dart';
import '../widgets/journey_planning_sheet.dart';
import '../widgets/journey_results_sheet.dart';
import '../widgets/nearby_routes_sheet.dart';

class MapHomeScreen extends ConsumerStatefulWidget {
  const MapHomeScreen({super.key});

  @override
  ConsumerState<MapHomeScreen> createState() => _MapHomeScreenState();
}

class _MapHomeScreenState extends ConsumerState<MapHomeScreen>
    with TickerProviderStateMixin {
  final MapController _mapController = MapController();
  bool _showSearchSheet = false;
  bool _showJourneyResults = false;
  bool _showNearbyResults = false;
  bool _showPlanningSheet = false;

  @override
  void initState() {
    super.initState();
  }

  @override
  void dispose() {
    super.dispose();
  }

  /// Reopens the app on the city used in the previous session and, for a
  /// returning user, builds the route index in the background so that the
  /// first search has nothing left to wait for.
  Future<void> _restoreCityAndWarmIndex() async {
    // The restore must run first: warming builds the index for whichever city
    // is selected at that moment, so warming earlier would build the default
    // city's index and throw the work away.
    try {
      await ref.read(restoreLastCityProvider.future);
    } catch (_) {
      // Keep the default city; nothing here is worth surfacing to the user.
    }
    if (!mounted) return;

    // The map's initialCenter only applies on first build. If the restored city
    // differs from the default, move the camera to match.
    final city = ref.read(selectedCityProvider);
    _animatedMove(LatLng(city.centerLat, city.centerLng), city.defaultZoom);

    final prefs = ref.read(appPreferencesProvider);
    if (!await prefs.hasSearchedBefore()) return;
    if (!mounted) return;

    try {
      final service = await ref.read(journeySearchServiceProvider.future);
      if (kDebugMode) {
        debugPrint(
          '[routes] startup index build '
          '${service.lastIndexBuildTime.inMilliseconds} ms',
        );
      }
    } catch (_) {
      // A failed warm-up only means the next search pays the cost again.
    }
  }

  void _animatedMove(LatLng dest, double zoom) {
    final camera = _mapController.camera;
    final latTween =
        Tween<double>(begin: camera.center.latitude, end: dest.latitude);
    final lngTween =
        Tween<double>(begin: camera.center.longitude, end: dest.longitude);
    final zoomTween = Tween<double>(begin: camera.zoom, end: zoom);

    final controller = AnimationController(
      duration: const Duration(milliseconds: 500),
      vsync: this,
    );
    final animation =
        CurvedAnimation(parent: controller, curve: Curves.easeInOut);

    controller.addListener(() {
      _mapController.move(
        LatLng(latTween.evaluate(animation), lngTween.evaluate(animation)),
        zoomTween.evaluate(animation),
      );
    });

    controller.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        controller.dispose();
      }
    });

    controller.forward();
  }

  void _fitBounds(List<RoutePoint> points) {
    if (points.isEmpty) return;

    double minLat = points.first.latitude;
    double maxLat = points.first.latitude;
    double minLng = points.first.longitude;
    double maxLng = points.first.longitude;

    for (final p in points) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLng) minLng = p.longitude;
      if (p.longitude > maxLng) maxLng = p.longitude;
    }

    final bounds = LatLngBounds(
      LatLng(minLat, minLng),
      LatLng(maxLat, maxLng),
    );

    _mapController.fitCamera(
      CameraFit.bounds(
        bounds: bounds,
        padding: const EdgeInsets.all(60),
      ),
    );
  }

  void _fitLatLngBounds(List<LatLng> points) {
    if (points.isEmpty) return;

    double minLat = points.first.latitude;
    double maxLat = points.first.latitude;
    double minLng = points.first.longitude;
    double maxLng = points.first.longitude;

    for (final p in points) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLng) minLng = p.longitude;
      if (p.longitude > maxLng) maxLng = p.longitude;
    }

    _mapController.fitCamera(
      CameraFit.bounds(
        bounds: LatLngBounds(LatLng(minLat, minLng), LatLng(maxLat, maxLng)),
        padding: const EdgeInsets.all(60),
      ),
    );
  }

  void _enterPlanningMode() {
    // Clear everything first
    ref.read(selectedBusLineProvider.notifier).state = null;
    ref.read(journeyOriginProvider.notifier).state = null;
    ref.read(journeyDestinationProvider.notifier).state = null;
    ref.read(selectedJourneyProvider.notifier).state = null;
    ref.read(nearbyPointProvider.notifier).state = null;
    ref.read(selectedNearbyRouteProvider.notifier).state = null;
    ref.read(originLabelProvider.notifier).state = null;
    ref.read(destinationLabelProvider.notifier).state = null;
    ref.read(walkingRadiusProvider.notifier).state = 500.0;
    setState(() {
      _showSearchSheet = false;
      _showJourneyResults = false;
      _showNearbyResults = false;
      _showPlanningSheet = true;
    });
  }

  void _clearPlanning() {
    ref.read(mapModeProvider.notifier).state = MapMode.browse;
    ref.read(journeyOriginProvider.notifier).state = null;
    ref.read(journeyDestinationProvider.notifier).state = null;
    ref.read(selectedJourneyProvider.notifier).state = null;
    ref.read(originLabelProvider.notifier).state = null;
    ref.read(destinationLabelProvider.notifier).state = null;
    ref.read(walkingRadiusProvider.notifier).state = 500.0;
    setState(() {
      _showJourneyResults = false;
      _showPlanningSheet = false;
    });
  }

  void _clearNearby() {
    ref.read(mapModeProvider.notifier).state = MapMode.browse;
    ref.read(nearbyPointProvider.notifier).state = null;
    ref.read(selectedNearbyRouteProvider.notifier).state = null;
    ref.read(nearbyRadiusProvider.notifier).state = 2000.0;
    setState(() => _showNearbyResults = false);
  }

  Future<void> _startNearbySearch() async {
    // Clear other modes
    ref.read(selectedBusLineProvider.notifier).state = null;
    ref.read(journeyOriginProvider.notifier).state = null;
    ref.read(journeyDestinationProvider.notifier).state = null;
    ref.read(selectedJourneyProvider.notifier).state = null;
    ref.read(selectedNearbyRouteProvider.notifier).state = null;
    ref.read(nearbyPointProvider.notifier).state = null;
    ref.read(nearbyRadiusProvider.notifier).state = 2000.0;
    setState(() {
      _showSearchSheet = false;
      _showJourneyResults = false;
      _showNearbyResults = false;
    });

    // Try GPS first
    bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      if (!mounted) return;
      final shouldOpen = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.surface,
          title: const Text('GPS desactivado',
              style: TextStyle(color: AppColors.textPrimary)),
          content: const Text(
            'Activa el GPS para buscar rutas cercanas, o elige una ubicacion en el mapa.',
            style: TextStyle(color: AppColors.textSecondary),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Elegir en mapa'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Abrir ajustes'),
            ),
          ],
        ),
      );
      if (shouldOpen == true) {
        await Geolocator.openLocationSettings();
      }
      // Enter map-picking mode
      if (!mounted) return;
      ref.read(mapModeProvider.notifier).state = MapMode.settingNearby;
      return;
    }

    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied) {
        if (!mounted) return;
        ref.read(mapModeProvider.notifier).state = MapMode.settingNearby;
        return;
      }
    }

    if (permission == LocationPermission.deniedForever) {
      if (!mounted) return;
      ref.read(mapModeProvider.notifier).state = MapMode.settingNearby;
      return;
    }

    // GPS available — get position and search
    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 10),
        ),
      );
      if (!mounted) return;
      final point = LatLngPoint(position.latitude, position.longitude);
      ref.read(nearbyPointProvider.notifier).state = point;
      ref.read(mapModeProvider.notifier).state = MapMode.browse;
      _animatedMove(LatLng(position.latitude, position.longitude), 14);
      setState(() => _showNearbyResults = true);
    } catch (_) {
      if (!mounted) return;
      // Fallback to map-picking mode
      ref.read(mapModeProvider.notifier).state = MapMode.settingNearby;
    }
  }

  static const double _minPlanningDistanceMeters = 30;

  void _confirmMapCenter() {
    final mode = ref.read(mapModeProvider);
    final center = _mapController.camera.center;
    final picked = LatLngPoint(center.latitude, center.longitude);

    if (mode == MapMode.settingOrigin) {
      final dest = ref.read(journeyDestinationProvider);
      if (dest != null && picked.distanceTo(dest) < _minPlanningDistanceMeters) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Origen y destino no pueden ser el mismo punto'),
            backgroundColor: AppColors.surfaceLight,
            duration: Duration(seconds: 2),
          ),
        );
        return;
      }
      ref.read(journeyOriginProvider.notifier).state = picked;
      ref.read(originLabelProvider.notifier).state = 'Punto en mapa';
      ref.read(mapModeProvider.notifier).state = MapMode.browse;
      setState(() => _showPlanningSheet = true);
    } else if (mode == MapMode.settingDestination) {
      final origin = ref.read(journeyOriginProvider);
      if (origin != null && picked.distanceTo(origin) < _minPlanningDistanceMeters) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Origen y destino no pueden ser el mismo punto'),
            backgroundColor: AppColors.surfaceLight,
            duration: Duration(seconds: 2),
          ),
        );
        return;
      }
      ref.read(journeyDestinationProvider.notifier).state = picked;
      ref.read(destinationLabelProvider.notifier).state = 'Punto en mapa';
      ref.read(mapModeProvider.notifier).state = MapMode.browse;
      setState(() => _showPlanningSheet = true);
    } else if (mode == MapMode.settingNearby) {
      ref.read(nearbyPointProvider.notifier).state = picked;
      ref.read(mapModeProvider.notifier).state = MapMode.browse;
      setState(() => _showNearbyResults = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final city = ref.watch(selectedCityProvider);
    final locationAsync = ref.watch(userLocationProvider);
    final selectedLine = ref.watch(selectedBusLineProvider);
    final drawingAsync = ref.watch(selectedRouteDrawingProvider);
    final routeType = ref.watch(selectedRouteTypeProvider);
    final mapMode = ref.watch(mapModeProvider);
    final origin = ref.watch(journeyOriginProvider);
    final destination = ref.watch(journeyDestinationProvider);
    final selectedJourney = ref.watch(selectedJourneyProvider);
    final nearbyPoint = ref.watch(nearbyPointProvider);
    final selectedNearby = ref.watch(selectedNearbyRouteProvider);
    final vehiclePositions = ref.watch(vehiclePositionsProvider);

    final isPlanning = mapMode != MapMode.browse;

    // When drawing changes, fit map to polyline bounds
    ref.listen(selectedRouteDrawingProvider, (prev, next) {
      next.whenData((points) {
        if (points.isNotEmpty) {
          Future.delayed(const Duration(milliseconds: 100), () {
            if (mounted) _fitBounds(points);
          });
        }
      });
    });

    return Scaffold(
      body: Stack(
        children: [
          // ─── Full-screen map ─────────────────────────
          _buildMap(
            city,
            locationAsync,
            drawingAsync,
            routeType,
            mapMode,
            origin,
            destination,
            selectedJourney,
            nearbyPoint,
            selectedNearby,
            vehiclePositions,
          ),

          // ─── Route info bar (top, browse mode) ────────
          if (selectedLine != null && !isPlanning)
            const Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: RouteInfoBar(),
            ),

          // ─── Planning mode banner (top) ────────────────
          if (isPlanning && mapMode != MapMode.viewingResults && !_showPlanningSheet)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: _PlanningBanner(
                mode: mapMode,
                onClear: mapMode == MapMode.settingNearby
                    ? _clearNearby
                    : _clearPlanning,
              ),
            ),

          // ─── Crosshair + confirm for origin/destination/nearby ──
          if (mapMode == MapMode.settingOrigin || mapMode == MapMode.settingDestination || mapMode == MapMode.settingNearby) ...[
            // Center crosshair pin
            Center(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 36),
                child: Icon(
                  switch (mapMode) {
                    MapMode.settingOrigin => Icons.trip_origin_rounded,
                    MapMode.settingNearby => Icons.near_me_rounded,
                    _ => Icons.location_on_rounded,
                  },
                  color: switch (mapMode) {
                    MapMode.settingOrigin => Colors.green,
                    MapMode.settingNearby => Colors.purpleAccent,
                    _ => Colors.red,
                  },
                  size: 40,
                ),
              ),
            ),
            // Confirm button
            Positioned(
              bottom: MediaQuery.of(context).padding.bottom + 24,
              left: 0,
              right: 0,
              child: Center(
                child: FloatingActionButton.extended(
                  heroTag: 'confirmMapCenter',
                  onPressed: _confirmMapCenter,
                  backgroundColor: mapMode == MapMode.settingNearby
                      ? Colors.purpleAccent
                      : AppColors.primary,
                  foregroundColor: Colors.white,
                  icon: const Icon(Icons.check_rounded, size: 20),
                  label: Text(
                    switch (mapMode) {
                      MapMode.settingOrigin => 'Confirmar origen',
                      MapMode.settingNearby => 'Confirmar ubicación',
                      _ => 'Confirmar destino',
                    },
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ),
          ],

          if (mapMode == MapMode.viewingResults &&
              selectedJourney != null &&
              !_showJourneyResults)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: _JourneyInfoBanner(
                journey: selectedJourney,
                onClear: _clearPlanning,
                onShowResults: () =>
                    setState(() => _showJourneyResults = true),
              ),
            ),

          // ─── Nearby info banner (when a nearby route is selected) ──
          if (selectedNearby != null && !_showNearbyResults && !isPlanning)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: _NearbyInfoBanner(
                route: selectedNearby,
                onClear: _clearNearby,
                onShowResults: () =>
                    setState(() => _showNearbyResults = true),
              ),
            ),

          // ─── Right-side buttons (above all content) ───
          Positioned(
            top: MediaQuery.of(context).size.height / 2 - 23,
            right: 12,
            child: Column(
              children: [
                _MapButton(
                  icon: Icons.info_outline_rounded,
                  color: Colors.white,
                  backgroundColor: Colors.purpleAccent,
                  onTap: () => _showAboutSheet(context),
                ),
                const SizedBox(height: 10),
                _MapButton(
                  icon: Icons.my_location_rounded,
                  onTap: _goToUserLocation,
                ),
              ],
            ),
          ),

          // ─── FABs (bottom center) ─────────────────────
          if (!_showSearchSheet && !_showJourneyResults && !_showNearbyResults && !_showPlanningSheet)
            Positioned(
              bottom: MediaQuery.of(context).padding.bottom + 24,
              left: 0,
              right: 0,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (!isPlanning && selectedLine == null && selectedNearby == null) ...[
                    FloatingActionButton.extended(
                      heroTag: 'search',
                      onPressed: () {
                        setState(() => _showSearchSheet = true);
                        ref.read(searchQueryProvider.notifier).state = '';
                      },
                      backgroundColor: AppColors.primary,
                      foregroundColor: AppColors.background,
                      icon: const Icon(Icons.search_rounded, size: 20),
                      label: const Text(
                        'Buscar',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FloatingActionButton.extended(
                      heroTag: 'plan',
                      onPressed: _enterPlanningMode,
                      backgroundColor: AppColors.surfaceLight,
                      foregroundColor: AppColors.textPrimary,
                      icon: const Icon(Icons.alt_route_rounded, size: 20),
                      label: const Text(
                        'Planificar',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FloatingActionButton.extended(
                      heroTag: 'nearby',
                      onPressed: _startNearbySearch,
                      backgroundColor: Colors.purpleAccent,
                      foregroundColor: Colors.white,
                      icon: const Icon(Icons.near_me_rounded, size: 20),
                      label: const Text(
                        'Cerca',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                  if (!isPlanning && selectedLine != null)
                    FloatingActionButton.extended(
                      heroTag: 'backToSearch',
                      onPressed: _backToSearch,
                      backgroundColor: AppColors.surfaceLight,
                      foregroundColor: AppColors.textPrimary,
                      icon: const Icon(Icons.arrow_back_rounded, size: 20),
                      label: const Text(
                        'Volver a la Búsqueda',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  if (mapMode == MapMode.viewingResults && selectedJourney != null)
                    FloatingActionButton.extended(
                      heroTag: 'backToPlan',
                      onPressed: _backToPlanificar,
                      backgroundColor: AppColors.surfaceLight,
                      foregroundColor: AppColors.textPrimary,
                      icon: const Icon(Icons.arrow_back_rounded, size: 20),
                      label: const Text(
                        'Volver a Planificar',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  if (!isPlanning && selectedNearby != null && selectedLine == null)
                    FloatingActionButton.extended(
                      heroTag: 'backToNearby',
                      onPressed: _backToNearby,
                      backgroundColor: AppColors.surfaceLight,
                      foregroundColor: AppColors.textPrimary,
                      icon: const Icon(Icons.arrow_back_rounded, size: 20),
                      label: const Text(
                        'Volver a Cerca',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                ],
              ),
            ),

          // ─── Search bottom sheet ─────────────────────
          if (_showSearchSheet)
            Positioned.fill(
              child: GestureDetector(
                onTap: () => setState(() => _showSearchSheet = false),
                behavior: HitTestBehavior.translucent,
                child: RouteSearchSheet(
                  onLineSelected: _onLineSelected,
                  onClose: () => setState(() => _showSearchSheet = false),
                  onCityChanged: (city) {
                    _animatedMove(
                      LatLng(city.centerLat, city.centerLng),
                      city.defaultZoom,
                    );
                  },
                ),
              ),
            ),

          // ─── Journey planning sheet ───────────────────
          if (_showPlanningSheet)
            Positioned.fill(
              child: JourneyPlanningSheet(
                onSearchJourneys: _onPlanningSearch,
                onPickOnMap: _onPickOnMap,
                onClose: _clearPlanning,
                onPlaceSelected: (point) {
                  _animatedMove(LatLng(point.lat, point.lng), 16);
                },
              ),
            ),

          // ─── Journey results bottom sheet ─────────────
          if (_showJourneyResults)
            Positioned.fill(
              child: JourneyResultsSheet(
                onResultSelected: _onJourneySelected,
                onClear: _clearPlanning,
              ),
            ),

          // ─── Nearby results bottom sheet ───────────────
          if (_showNearbyResults)
            Positioned.fill(
              child: NearbyRoutesSheet(
                onResultSelected: _onNearbySelected,
                onClear: _clearNearby,
              ),
            ),
        ],
      ),
    );
  }

  void _onPlanningSearch() {
    final origin = ref.read(journeyOriginProvider);
    final destination = ref.read(journeyDestinationProvider);
    if (origin != null && destination != null) {
      if (origin.distanceTo(destination) < _minPlanningDistanceMeters) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Origen y destino no pueden ser el mismo punto'),
            backgroundColor: AppColors.surfaceLight,
            duration: Duration(seconds: 2),
          ),
        );
        return;
      }
    }
    ref.read(mapModeProvider.notifier).state = MapMode.viewingResults;
    setState(() {
      _showPlanningSheet = false;
      _showJourneyResults = true;
    });
  }

  void _onPickOnMap({required bool isOrigin}) {
    ref.read(mapModeProvider.notifier).state =
        isOrigin ? MapMode.settingOrigin : MapMode.settingDestination;
    setState(() => _showPlanningSheet = false);
  }

  void _onNearbySelected() {
    setState(() => _showNearbyResults = false);
    final nearby = ref.read(selectedNearbyRouteProvider);
    if (nearby == null) return;

    // Fit map to show the nearby route polyline
    final allPoints =
        nearby.polyline.map((p) => LatLng(p.lat, p.lng)).toList();
    Future.delayed(const Duration(milliseconds: 100), () {
      if (mounted) _fitLatLngBounds(allPoints);
    });
  }

  Widget _buildMap(
    City city,
    AsyncValue<dynamic> locationAsync,
    AsyncValue<List<RoutePoint>> drawingAsync,
    String routeType,
    MapMode mapMode,
    LatLngPoint? origin,
    LatLngPoint? destination,
    JourneyResult? selectedJourney,
    LatLngPoint? nearbyPoint,
    NearbyRoute? selectedNearby,
    Map<String, VehiclePosition> vehiclePositions,
  ) {
    final polylines = <Polyline>[];
    final markers = <Marker>[];
    final isPlanning = mapMode != MapMode.browse;

    // Route polyline (browse mode only)
    if (!isPlanning) {
      drawingAsync.whenData((points) {
        if (points.isNotEmpty) {
          polylines.add(Polyline(
            points: points
                .map((p) => LatLng(p.latitude, p.longitude))
                .toList(),
            color: routeType == 'Ida'
                ? AppColors.routeIda
                : AppColors.routeVuelta,
            strokeWidth: 4.5,
          ));
        }
      });
    }

    // Journey polyline (selected result only)
    if (selectedJourney != null) {
      const legColors = [
        Color(0xFF00E5FF), // cyan for first leg
        Color(0xFFFF4081), // pink for second leg
      ];

      for (int i = 0; i < selectedJourney.legs.length; i++) {
        final leg = selectedJourney.legs[i];
        final legColor = legColors[i % legColors.length];

        // Walking to boarding (dotted)
        polylines.add(Polyline(
          points: [
            LatLng(leg.walkStartPoint.lat, leg.walkStartPoint.lng),
            LatLng(leg.boardingPoint.lat, leg.boardingPoint.lng),
          ],
          color: AppColors.walking,
          strokeWidth: 3.5,
          pattern: const StrokePattern.dotted(),
        ));

        // Bus segment (solid)
        if (leg.busPolyline.isNotEmpty) {
          polylines.add(Polyline(
            points: leg.busPolyline
                .map((p) => LatLng(p.lat, p.lng))
                .toList(),
            color: legColor,
            strokeWidth: 5,
          ));
        }
      }

      // Walking from last alighting to destination
      final lastLeg = selectedJourney.legs.last;
      if (lastLeg.walkFromAlightingM > 10) {
        polylines.add(Polyline(
          points: [
            LatLng(lastLeg.alightingPoint.lat, lastLeg.alightingPoint.lng),
            LatLng(selectedJourney.destination.lat,
                selectedJourney.destination.lng),
          ],
          color: AppColors.walking,
          strokeWidth: 3.5,
          pattern: const StrokePattern.dotted(),
        ));
      }
    }

    // Origin marker (green)
    if (origin != null) {
      markers.add(Marker(
        point: LatLng(origin.lat, origin.lng),
        width: 36,
        height: 36,
        child: const Icon(Icons.trip_origin_rounded,
            color: Colors.green, size: 34),
      ));
    }

    // Destination marker (red)
    if (destination != null) {
      markers.add(Marker(
        point: LatLng(destination.lat, destination.lng),
        width: 36,
        height: 36,
        child: const Icon(Icons.location_on_rounded,
            color: Colors.red, size: 34),
      ));
    }

    // User location marker (real-time)
    locationAsync.whenData((pos) {
      if (pos != null) {
        // Accuracy circle
        markers.add(Marker(
          point: LatLng(pos.latitude, pos.longitude),
          width: 60,
          height: 60,
          child: Container(
            decoration: BoxDecoration(
              color: Colors.blue.withValues(alpha: 0.12),
              shape: BoxShape.circle,
              border: Border.all(
                color: Colors.blue.withValues(alpha: 0.3),
                width: 1,
              ),
            ),
          ),
        ));
        // Center dot
        markers.add(Marker(
          point: LatLng(pos.latitude, pos.longitude),
          width: 22,
          height: 22,
          child: Container(
            decoration: BoxDecoration(
              color: Colors.blue,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 3),
              boxShadow: [
                BoxShadow(
                  color: Colors.blue.withValues(alpha: 0.4),
                  blurRadius: 6,
                  spreadRadius: 2,
                ),
              ],
            ),
          ),
        ));
      }
    });

    // Vehicle position markers (real-time tracking)
    for (final pos in vehiclePositions.values) {
      final color = pos.connected ? Colors.green : Colors.grey;
      markers.add(Marker(
        point: LatLng(pos.latitude, pos.longitude),
        width: 32,
        height: 32,
        child: Transform.rotate(
          angle: pos.heading * math.pi / 180,
          child: Icon(
            Icons.navigation_rounded,
            color: color,
            size: 28,
          ),
        ),
      ));
    }

    // Nearby search point marker (purple)
    if (nearbyPoint != null) {
      markers.add(Marker(
        point: LatLng(nearbyPoint.lat, nearbyPoint.lng),
        width: 36,
        height: 36,
        child: const Icon(Icons.near_me_rounded,
            color: Colors.purpleAccent, size: 34),
      ));
    }

    // Selected nearby route polyline + closest point marker
    if (selectedNearby != null) {
      polylines.add(Polyline(
        points: selectedNearby.polyline
            .map((p) => LatLng(p.lat, p.lng))
            .toList(),
        color: AppColors.typeColor(selectedNearby.busLineType),
        strokeWidth: 4.5,
      ));

      markers.add(Marker(
        point: LatLng(
            selectedNearby.closestPoint.lat, selectedNearby.closestPoint.lng),
        width: 28,
        height: 28,
        child: Container(
          decoration: BoxDecoration(
            color: Colors.purpleAccent.withValues(alpha: 0.3),
            shape: BoxShape.circle,
            border: Border.all(color: Colors.purpleAccent, width: 2),
          ),
          width: 28,
          height: 28,
          child: const Icon(Icons.circle, color: Colors.purpleAccent, size: 12),
        ),
      ));
    }

    return FlutterMap(
      mapController: _mapController,
      options: MapOptions(
        initialCenter: LatLng(city.centerLat, city.centerLng),
        initialZoom: city.defaultZoom,
        onLongPress: null,
      ),
      children: [
        TileLayer(
          urlTemplate:
              'https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png',
          subdomains: const ['a', 'b', 'c'],
          userAgentPackageName: 'com.guiabu.app',
          maxZoom: 19,
          tileProvider: const FMTCStore('guiabuTiles').getTileProvider(),
        ),
        if (polylines.isNotEmpty) PolylineLayer(polylines: polylines),
        if (markers.isNotEmpty) MarkerLayer(markers: markers),
      ],
    );
  }

  void _onLineSelected() {
    setState(() => _showSearchSheet = false);
    final line = ref.read(selectedBusLineProvider);
    if (line == null) return;

    if (!line.hasDrawing) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Sin recorrido disponible para esta linea'),
          backgroundColor: AppColors.surfaceLight,
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  void _backToSearch() {
    ref.read(selectedBusLineProvider.notifier).state = null;
    ref.read(searchQueryProvider.notifier).state = '';
    setState(() => _showSearchSheet = true);
  }

  void _backToPlanificar() {
    setState(() => _showJourneyResults = true);
  }

  void _backToNearby() {
    setState(() => _showNearbyResults = true);
  }

  void _onJourneySelected() {
    setState(() => _showJourneyResults = false);
    final journey = ref.read(selectedJourneyProvider);
    if (journey == null) return;

    // Fit map to show the entire journey
    final allPoints = <LatLng>[
      LatLng(journey.origin.lat, journey.origin.lng),
      LatLng(journey.destination.lat, journey.destination.lng),
    ];
    for (final leg in journey.legs) {
      for (final p in leg.busPolyline) {
        allPoints.add(LatLng(p.lat, p.lng));
      }
    }

    Future.delayed(const Duration(milliseconds: 100), () {
      if (mounted) _fitLatLngBounds(allPoints);
    });
  }

  void _showAboutSheet(BuildContext context) {
    const contactEmail = 'juanbalbez@gmai.com';

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Drag handle + close button
            Row(
              children: [
                const Spacer(),
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.textMuted,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: SizedBox(
                      width: 32,
                      height: 32,
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        icon: const Icon(Icons.close_rounded,
                            color: AppColors.textSecondary, size: 20),
                        onPressed: () => Navigator.of(ctx).pop(),
                        tooltip: 'Cerrar',
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // App name & description
            const Icon(Icons.pin_drop_rounded,
                color: AppColors.primary, size: 32),
            const SizedBox(height: 8),
            const Text(
              'GuiaBu',
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: 22,
                fontWeight: FontWeight.bold,
              ),
            ),
            const Text(
              'Transporte publico Bolivia',
              style: TextStyle(
                color: AppColors.textSecondary,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              'Encuentra rutas de micros, trufis y mas.\n'
              'Planifica viajes y descubre lineas cercanas.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppColors.textSecondary,
                fontSize: 13,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 16),

            const Divider(color: AppColors.divider),
            const SizedBox(height: 12),

            // Donation QR placeholder
            const Text(
              'Apoya el proyecto',
              style: TextStyle(
                color: AppColors.textPrimary,
                fontWeight: FontWeight.w600,
                fontSize: 15,
              ),
            ),
            const SizedBox(height: 12),
            Container(
              width: 180,
              height: 180,
              decoration: BoxDecoration(
                color: AppColors.surfaceLight,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.divider),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.asset(
                  'assets/qr/qry.png',
                  width: 180,
                  height: 180,
                  fit: BoxFit.cover,
                ),
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Escanea para donar',
              style: TextStyle(
                color: AppColors.textSecondary,
                fontSize: 12,
              ),
            ),

            const SizedBox(height: 12),
            const Divider(color: AppColors.divider),
            const SizedBox(height: 12),

            // Email
            InkWell(
              onTap: () => launchUrl(Uri.parse('mailto:$contactEmail')),
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding:
                const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                child: Row(
                  children: [
                    const Icon(Icons.mail_outline_rounded,
                        color: AppColors.primary, size: 22),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: const [
                          Text('Email',
                              style: TextStyle(
                                  color: AppColors.textPrimary,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 14)),
                          Text(contactEmail,
                              style: TextStyle(
                                  color: AppColors.textSecondary,
                                  fontSize: 13)),
                        ],
                      ),
                    ),
                    const Icon(Icons.open_in_new_rounded,
                        color: AppColors.textMuted, size: 18),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),

            const SizedBox(height: 16),
            Text(
              'v1.0.0 · Hecho en Bolivia',
              style: TextStyle(
                color: AppColors.textMuted.withValues(alpha: 0.7),
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _goToUserLocation() async {
    // Check if GPS service is enabled
    bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      if (!mounted) return;
      final shouldOpen = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.surface,
          title: const Text('GPS desactivado',
              style: TextStyle(color: AppColors.textPrimary)),
          content: const Text(
            'Activa el GPS para ver tu ubicacion en el mapa.',
            style: TextStyle(color: AppColors.textSecondary),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Abrir ajustes'),
            ),
          ],
        ),
      );
      if (shouldOpen == true) {
        await Geolocator.openLocationSettings();
      }
      return;
    }

    // Check permissions
    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Permiso de ubicacion denegado'),
            backgroundColor: AppColors.surfaceLight,
          ),
        );
        return;
      }
    }

    if (permission == LocationPermission.deniedForever) {
      if (!mounted) return;
      final shouldOpen = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.surface,
          title: const Text('Permiso denegado',
              style: TextStyle(color: AppColors.textPrimary)),
          content: const Text(
            'El permiso de ubicacion fue denegado permanentemente. '
            'Habilitalo desde los ajustes de la aplicacion.',
            style: TextStyle(color: AppColors.textSecondary),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Abrir ajustes'),
            ),
          ],
        ),
      );
      if (shouldOpen == true) {
        await Geolocator.openAppSettings();
      }
      return;
    }

    // Get current position and start real-time tracking
    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 10),
        ),
      );
      if (!mounted) return;
      _animatedMove(LatLng(position.latitude, position.longitude), 15);
      // Restart the stream so the blue dot starts tracking
      ref.invalidate(userLocationProvider);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No se pudo obtener la ubicacion'),
          backgroundColor: AppColors.surfaceLight,
        ),
      );
    }
  }
}

// ─── Planning mode banner ─────────────────────────────────

class _PlanningBanner extends StatelessWidget {
  final MapMode mode;
  final VoidCallback onClear;

  const _PlanningBanner({required this.mode, required this.onClear});

  @override
  Widget build(BuildContext context) {
    final text = switch (mode) {
      MapMode.settingOrigin => 'Mueve el mapa para elegir origen',
      MapMode.settingDestination =>
        'Mueve el mapa para elegir destino',
      MapMode.settingNearby =>
        'Mueve el mapa para elegir ubicacion',
      _ => '',
    };

    final icon = switch (mode) {
      MapMode.settingOrigin => Icons.trip_origin_rounded,
      MapMode.settingNearby => Icons.near_me_rounded,
      _ => Icons.location_on_rounded,
    };
    final iconColor = switch (mode) {
      MapMode.settingOrigin => Colors.green,
      MapMode.settingNearby => Colors.purpleAccent,
      _ => Colors.red,
    };

    return SafeArea(
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: AppColors.surface.withValues(alpha: 0.95),
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.3),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          children: [
            Icon(icon, color: iconColor, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                text,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontWeight: FontWeight.w500,
                  fontSize: 14,
                ),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.close_rounded,
                  color: AppColors.textMuted, size: 22),
              onPressed: onClear,
              padding: EdgeInsets.zero,
              constraints:
                  const BoxConstraints(minWidth: 32, minHeight: 32),
            ),
          ],
        ),
      ),
    );
  }
}

// ─── Journey info banner (when a result is selected) ──────

class _JourneyInfoBanner extends StatelessWidget {
  final JourneyResult journey;
  final VoidCallback onClear;
  final VoidCallback onShowResults;

  const _JourneyInfoBanner({
    required this.journey,
    required this.onClear,
    required this.onShowResults,
  });

  @override
  Widget build(BuildContext context) {
    final isDirect = journey.type == JourneyType.direct;
    const legColors = [
      Color(0xFF00E5FF), // cyan — first leg
      Color(0xFFFF4081), // pink — second leg
    ];

    return SafeArea(
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.surface.withValues(alpha: 0.95),
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.3),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          children: [
            Icon(
              isDirect ? Icons.alt_route_rounded : Icons.swap_horiz_rounded,
              color: isDirect
                  ? legColors[0]
                  : AppColors.transfer,
              size: 22,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  RichText(
                    text: TextSpan(
                      children: [
                        for (int i = 0; i < journey.legs.length; i++) ...[
                          if (i > 0)
                            const TextSpan(
                              text: ' → ',
                              style: TextStyle(
                                color: AppColors.textSecondary,
                                fontWeight: FontWeight.w600,
                                fontSize: 14,
                              ),
                            ),
                          TextSpan(
                            text: _displayName(journey.legs[i].busLineName),
                            style: TextStyle(
                              color: legColors[i % legColors.length],
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '~${journey.estimatedTotalTimeMin} min  •  ${isDirect ? "Directo" : "Trasbordo"}',
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(Icons.list_rounded,
                  color: AppColors.primary, size: 22),
              onPressed: onShowResults,
              padding: EdgeInsets.zero,
              constraints:
                  const BoxConstraints(minWidth: 32, minHeight: 32),
              tooltip: 'Ver rutas',
            ),
            IconButton(
              icon: const Icon(Icons.close_rounded,
                  color: AppColors.textMuted, size: 22),
              onPressed: onClear,
              padding: EdgeInsets.zero,
              constraints:
                  const BoxConstraints(minWidth: 32, minHeight: 32),
            ),
          ],
        ),
      ),
    );
  }

  String _displayName(String name) {
    final trimmed = name.trim();
    if (trimmed.toLowerCase().startsWith('ruta') ||
        trimmed.toLowerCase().startsWith('linea')) return trimmed;
    return 'Ruta $trimmed';
  }
}

// ─── Nearby info banner (when a nearby route is selected) ──

class _NearbyInfoBanner extends StatelessWidget {
  final NearbyRoute route;
  final VoidCallback onClear;
  final VoidCallback onShowResults;

  const _NearbyInfoBanner({
    required this.route,
    required this.onClear,
    required this.onShowResults,
  });

  @override
  Widget build(BuildContext context) {
    final lineName = route.busLineName.trim();
    final displayName =
        lineName.toLowerCase().startsWith('ruta') || lineName.toLowerCase().startsWith('linea')
            ? lineName
            : 'Ruta $lineName';
    final distText = route.distanceM < 1000
        ? 'a ${route.distanceM.round()}m'
        : 'a ${(route.distanceM / 1000).toStringAsFixed(1)}km';

    return SafeArea(
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.surface.withValues(alpha: 0.95),
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.3),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          children: [
            Icon(
              Icons.directions_bus_rounded,
              color: AppColors.typeColor(route.busLineType),
              size: 22,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    displayName,
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '$distText  •  ${route.routeType}  •  ${route.busLineType}',
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(Icons.list_rounded,
                  color: AppColors.primary, size: 22),
              onPressed: onShowResults,
              padding: EdgeInsets.zero,
              constraints:
                  const BoxConstraints(minWidth: 32, minHeight: 32),
              tooltip: 'Ver resultados',
            ),
            IconButton(
              icon: const Icon(Icons.close_rounded,
                  color: AppColors.textMuted, size: 22),
              onPressed: onClear,
              padding: EdgeInsets.zero,
              constraints:
                  const BoxConstraints(minWidth: 32, minHeight: 32),
            ),
          ],
        ),
      ),
    );
  }
}

// ─── Map button ──────────────────────────────────────────

class _MapButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final Color? color;
  final Color? backgroundColor;

  const _MapButton({required this.icon, required this.onTap, this.color, this.backgroundColor});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: backgroundColor ?? AppColors.surface.withValues(alpha: 0.9),
      borderRadius: BorderRadius.circular(12),
      elevation: 4,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Icon(icon, color: color ?? AppColors.textPrimary, size: 22),
        ),
      ),
    );
  }
}
