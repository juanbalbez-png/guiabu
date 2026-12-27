import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import '../../core/app_colors.dart';
import '../../data/datasources/nominatim_service.dart';
import '../../domain/models/models.dart';
import '../providers/providers.dart';

enum _SheetView { fields, searchingOrigin, searchingDestination }

class JourneyPlanningSheet extends ConsumerStatefulWidget {
  final VoidCallback onSearchJourneys;
  final void Function({required bool isOrigin}) onPickOnMap;
  final VoidCallback onClose;
  final void Function(LatLngPoint point) onPlaceSelected;

  const JourneyPlanningSheet({
    super.key,
    required this.onSearchJourneys,
    required this.onPickOnMap,
    required this.onClose,
    required this.onPlaceSelected,
  });

  @override
  ConsumerState<JourneyPlanningSheet> createState() =>
      _JourneyPlanningSheetState();
}

class _JourneyPlanningSheetState extends ConsumerState<JourneyPlanningSheet> {
  _SheetView _view = _SheetView.fields;
  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();
  Timer? _debounce;
  List<NominatimPlace> _results = [];
  bool _searching = false;
  bool _hasSearched = false;
  bool _gpsAvailable = false;

  final _sheetController = DraggableScrollableController();

  @override
  void initState() {
    super.initState();
    _initGpsAndOrigin();
    _searchController.addListener(_onSearchTextChanged);
  }

  Future<void> _initGpsAndOrigin() async {
    await _checkGps();
    _tryAutoFillOrigin();
  }

  void _onSearchTextChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.removeListener(_onSearchTextChanged);
    _searchController.dispose();
    _searchFocusNode.dispose();
    _sheetController.dispose();
    super.dispose();
  }

  Future<void> _checkGps() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return;
      final permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.whileInUse ||
          permission == LocationPermission.always) {
        if (mounted) setState(() => _gpsAvailable = true);
      }
    } catch (_) {}
  }

  Future<void> _tryAutoFillOrigin() async {
    // Auto-fill origin with "Mi ubicacion" if GPS available and origin not set
    final origin = ref.read(journeyOriginProvider);
    if (origin != null) return; // already set (e.g. from map pick)

    try {
      if (!await Geolocator.isLocationServiceEnabled()) return;
      final permission = await Geolocator.checkPermission();
      if (permission != LocationPermission.whileInUse &&
          permission != LocationPermission.always) {
        return;
      }

      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 10),
        ),
      );
      if (!mounted) return;

      // Re-check: the user may have set an origin manually while GPS was loading
      if (ref.read(journeyOriginProvider) != null) return;

      ref.read(journeyOriginProvider.notifier).state =
          LatLngPoint(position.latitude, position.longitude);
      ref.read(originLabelProvider.notifier).state = 'Mi ubicacion';
    } catch (_) {
      // GPS failed — user will have to search or pick on map
    }
  }

  void _onSearchChanged(String query) {
    _debounce?.cancel();
    if (query.trim().isEmpty) {
      setState(() {
        _results = [];
        _hasSearched = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 500), () {
      _performSearch(query);
    });
  }

  Future<void> _performSearch(String query) async {
    if (!mounted) return;
    setState(() => _searching = true);

    final city = ref.read(selectedCityProvider);
    final results = await NominatimService.search(
      query,
      centerLat: city.centerLat,
      centerLng: city.centerLng,
    );

    if (!mounted) return;
    setState(() {
      _results = results;
      _searching = false;
      _hasSearched = true;
    });
  }

  static const double _minDistanceMeters = 30;

  void _selectPlace(NominatimPlace place) {
    final point = LatLngPoint(place.lat, place.lng);
    final isOrigin = _view == _SheetView.searchingOrigin;

    final other = isOrigin
        ? ref.read(journeyDestinationProvider)
        : ref.read(journeyOriginProvider);
    if (other != null && point.distanceTo(other) < _minDistanceMeters) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Origen y destino no pueden ser el mismo punto'),
          backgroundColor: AppColors.surfaceLight,
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }

    if (isOrigin) {
      ref.read(journeyOriginProvider.notifier).state = point;
      ref.read(originLabelProvider.notifier).state = place.shortName;
    } else {
      ref.read(journeyDestinationProvider.notifier).state = point;
      ref.read(destinationLabelProvider.notifier).state = place.shortName;
    }

    widget.onPlaceSelected(point);
    _exitSearch();
  }

  void _useMyLocation() async {
    final isOrigin = _view == _SheetView.searchingOrigin;

    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 10),
        ),
      );
      if (!mounted) return;
      final point = LatLngPoint(position.latitude, position.longitude);

      final other = isOrigin
          ? ref.read(journeyDestinationProvider)
          : ref.read(journeyOriginProvider);
      if (other != null && point.distanceTo(other) < _minDistanceMeters) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Origen y destino no pueden ser el mismo punto'),
            backgroundColor: AppColors.surfaceLight,
            duration: Duration(seconds: 2),
          ),
        );
        return;
      }

      if (isOrigin) {
        ref.read(journeyOriginProvider.notifier).state = point;
        ref.read(originLabelProvider.notifier).state = 'Mi ubicacion';
      } else {
        ref.read(journeyDestinationProvider.notifier).state = point;
        ref.read(destinationLabelProvider.notifier).state = 'Mi ubicacion';
      }

      widget.onPlaceSelected(point);
      _exitSearch();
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

  void _pickOnMap() {
    final bool isOrigin;
    if (_view == _SheetView.searchingOrigin) {
      isOrigin = true;
    } else if (_view == _SheetView.searchingDestination) {
      isOrigin = false;
    } else {
      // fields view: pick whichever is missing, origin first
      isOrigin = ref.read(journeyOriginProvider) == null;
    }
    widget.onPickOnMap(isOrigin: isOrigin);
  }

  void _enterSearch(bool isOrigin) {
    setState(() {
      _view = isOrigin ? _SheetView.searchingOrigin : _SheetView.searchingDestination;
      _searchController.clear();
      _results = [];
      _hasSearched = false;
    });
    // Expand sheet for search results
    _sheetController.animateTo(
      0.85,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
    // Focus after the frame renders
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _searchFocusNode.requestFocus();
    });
  }

  void _exitSearch() {
    setState(() {
      _view = _SheetView.fields;
      _searchController.clear();
      _results = [];
      _hasSearched = false;
    });
    _searchFocusNode.unfocus();
    _sheetController.animateTo(
      0.45,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
  }

  void _clearField(bool isOrigin) {
    if (isOrigin) {
      ref.read(journeyOriginProvider.notifier).state = null;
      ref.read(originLabelProvider.notifier).state = null;
    } else {
      ref.read(journeyDestinationProvider.notifier).state = null;
      ref.read(destinationLabelProvider.notifier).state = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final origin = ref.watch(journeyOriginProvider);
    final destination = ref.watch(journeyDestinationProvider);
    final originLabel = ref.watch(originLabelProvider);
    final destinationLabel = ref.watch(destinationLabelProvider);

    return NotificationListener<DraggableScrollableNotification>(
      onNotification: (notification) {
        if (notification.extent <= 0.01) {
          widget.onClose();
        }
        return false;
      },
      child: DraggableScrollableSheet(
        controller: _sheetController,
        initialChildSize: 0.45,
        minChildSize: 0.0,
        maxChildSize: 0.85,
        snap: true,
        snapSizes: const [0.0, 0.45, 0.85],
        builder: (context, scrollController) {
          return Container(
            clipBehavior: Clip.hardEdge,
            decoration: const BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: _view == _SheetView.fields
                ? _buildFieldsView(
                    scrollController, origin, destination, originLabel, destinationLabel)
                : _buildSearchView(scrollController),
          );
        },
      ),
    );
  }

  Widget _buildFieldsView(
    ScrollController scrollController,
    LatLngPoint? origin,
    LatLngPoint? destination,
    String? originLabel,
    String? destinationLabel,
  ) {
    final bothSet = origin != null && destination != null;

    return ListView(
      controller: scrollController,
      padding: EdgeInsets.zero,
      children: [
        // Drag handle + close
        Padding(
          padding: const EdgeInsets.only(top: 4, right: 4),
          child: Row(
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
                  child: Material(
                    color: AppColors.surfaceLight,
                    borderRadius: BorderRadius.circular(20),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: widget.onClose,
                      child: const Padding(
                        padding: EdgeInsets.all(6),
                        child: Icon(Icons.close_rounded,
                            color: AppColors.textPrimary, size: 22),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),

        // Title
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Text(
            'Planificar viaje',
            style: TextStyle(
              color: AppColors.textPrimary,
              fontWeight: FontWeight.w600,
              fontSize: 17,
            ),
          ),
        ),

        const SizedBox(height: 8),

        // Origin field
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(left: 4, bottom: 4),
                child: Text(
                  'Origen',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              _FieldTile(
                icon: Icons.trip_origin_rounded,
                iconColor: Colors.green,
                label: originLabel ?? 'Buscar origen...',
                filled: origin != null,
                onTap: () => _enterSearch(true),
                onClear: origin != null ? () => _clearField(true) : null,
                onMapPick: () => widget.onPickOnMap(isOrigin: true),
              ),
            ],
          ),
        ),

        const SizedBox(height: 8),

        // Destination field
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(left: 4, bottom: 4),
                child: Text(
                  'Destino',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              _FieldTile(
                icon: Icons.location_on_rounded,
                iconColor: Colors.red,
                label: destinationLabel ?? 'Buscar destino...',
                filled: destination != null,
                onTap: () => _enterSearch(false),
                onClear: destination != null ? () => _clearField(false) : null,
                onMapPick: () => widget.onPickOnMap(isOrigin: false),
              ),
            ],
          ),
        ),

        const SizedBox(height: 12),

        // Walking radius chips
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(left: 4, bottom: 6),
                child: Text(
                  'Radio de búsqueda',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              _RadiusChips(
                values: const [500, 1000, 2000, 5000],
                labels: const ['500m', '1km', '2km', '5km'],
                selected: ref.watch(walkingRadiusProvider),
                onSelected: (v) =>
                    ref.read(walkingRadiusProvider.notifier).state = v,
              ),
            ],
          ),
        ),

        const SizedBox(height: 16),

        // Search button
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton.icon(
              onPressed: bothSet ? widget.onSearchJourneys : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: AppColors.background,
                disabledBackgroundColor: AppColors.surfaceLight,
                disabledForegroundColor: AppColors.textMuted,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              icon: const Icon(Icons.search_rounded, size: 20),
              label: const Text(
                'Buscar rutas',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
              ),
            ),
          ),
        ),

        const SizedBox(height: 8),
      ],
    );
  }

  Widget _buildSearchView(ScrollController scrollController) {
    final isOrigin = _view == _SheetView.searchingOrigin;
    final title = isOrigin ? 'Elegir origen' : 'Elegir destino';

    return Column(
      children: [
        // Header: back button + title
        Padding(
          padding: const EdgeInsets.only(top: 8, left: 4, right: 16),
          child: Row(
            children: [
              IconButton(
                icon: const Icon(Icons.arrow_back_rounded,
                    color: AppColors.textPrimary, size: 22),
                onPressed: _exitSearch,
                tooltip: 'Volver',
              ),
              const SizedBox(width: 4),
              Text(
                title,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontWeight: FontWeight.w600,
                  fontSize: 16,
                ),
              ),
            ],
          ),
        ),

        // Search field
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: TextField(
            controller: _searchController,
            focusNode: _searchFocusNode,
            onChanged: _onSearchChanged,
            style: const TextStyle(color: AppColors.textPrimary),
            decoration: InputDecoration(
              hintText: 'Plaza, avenida, calle...',
              hintStyle: const TextStyle(color: AppColors.textMuted),
              prefixIcon: const Icon(Icons.search_rounded,
                  color: AppColors.textMuted, size: 20),
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_gpsAvailable)
                    IconButton(
                      tooltip: 'Usar mi ubicacion',
                      icon: const Icon(Icons.my_location_rounded,
                          color: AppColors.textMuted, size: 20),
                      onPressed: _useMyLocation,
                    ),
                  if (_searchController.text.isNotEmpty)
                    IconButton(
                      icon: const Icon(Icons.clear_rounded,
                          color: AppColors.textMuted, size: 20),
                      onPressed: () {
                        _searchController.clear();
                        _onSearchChanged('');
                        setState(() {});
                      },
                    ),
                ],
              ),
              filled: true,
              fillColor: AppColors.surfaceLight,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide.none,
              ),
              contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16, vertical: 12),
            ),
          ),
        ),

        // Map pick button
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Align(
            alignment: Alignment.centerLeft,
            child: _MapPickButton(onTap: _pickOnMap),
          ),
        ),

        // Results
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(vertical: 4),
            children: [
              if (_searching)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(
                    child: SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(
                        color: AppColors.primary,
                        strokeWidth: 2.5,
                      ),
                    ),
                  ),
                ),
              if (!_searching)
                ..._results.map((place) => _PlaceTile(
                      place: place,
                      onTap: () => _selectPlace(place),
                    )),
              if (!_searching && _hasSearched && _results.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(
                    child: Text(
                      'No se encontraron lugares',
                      style: TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 14,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

// ─── Field tile (origin/destination) ──────────────────────

class _FieldTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String label;
  final bool filled;
  final VoidCallback onTap;
  final VoidCallback? onClear;
  final VoidCallback? onMapPick;

  const _FieldTile({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.filled,
    required this.onTap,
    this.onClear,
    this.onMapPick,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surfaceLight,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              Icon(icon, color: iconColor, size: 20),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    color: filled ? AppColors.textPrimary : AppColors.textMuted,
                    fontSize: 14,
                    fontWeight: filled ? FontWeight.w500 : FontWeight.normal,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (onMapPick != null && !filled)
                _MapPickButton(onTap: onMapPick!),
              if (onClear != null)
                Padding(
                  padding: EdgeInsets.only(left: onMapPick != null && !filled ? 6 : 0),
                  child: GestureDetector(
                    onTap: onClear,
                    child: const Icon(Icons.close_rounded,
                        color: AppColors.textMuted, size: 18),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MapPickButton extends StatelessWidget {
  final VoidCallback onTap;

  const _MapPickButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: AppColors.textMuted.withValues(alpha: 0.4),
          ),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.map_rounded, color: AppColors.textSecondary, size: 15),
            SizedBox(width: 5),
            Text(
              'Elegir en mapa',
              style: TextStyle(
                color: AppColors.textSecondary,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─── Place tile (Nominatim result) ────────────────────────

class _PlaceTile extends StatelessWidget {
  final NominatimPlace place;
  final VoidCallback onTap;

  const _PlaceTile({required this.place, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 2),
              child: Icon(Icons.place_rounded,
                  color: AppColors.textMuted, size: 20),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    place.shortName,
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontWeight: FontWeight.w500,
                      fontSize: 14,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (place.address.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      place.address,
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 12,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─── Radius chip selector ─────────────────────────────────

class _RadiusChips extends StatelessWidget {
  final List<double> values;
  final List<String> labels;
  final double selected;
  final ValueChanged<double> onSelected;

  const _RadiusChips({
    required this.values,
    required this.labels,
    required this.selected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      children: [
        for (int i = 0; i < values.length; i++)
          ChoiceChip(
            label: Text(labels[i]),
            selected: selected == values[i],
            onSelected: (_) => onSelected(values[i]),
            selectedColor: AppColors.primary,
            backgroundColor: AppColors.surfaceLight,
            labelStyle: TextStyle(
              color: selected == values[i]
                  ? AppColors.background
                  : AppColors.textSecondary,
              fontWeight: FontWeight.w500,
              fontSize: 13,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
            side: BorderSide.none,
            visualDensity: VisualDensity.compact,
          ),
      ],
    );
  }
}
