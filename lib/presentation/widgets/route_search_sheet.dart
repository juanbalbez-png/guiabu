import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/app_colors.dart';
import '../../domain/models/models.dart';
import '../providers/providers.dart';

class RouteSearchSheet extends ConsumerStatefulWidget {
  final VoidCallback onLineSelected;
  final VoidCallback? onClose;
  final void Function(City city)? onCityChanged;

  const RouteSearchSheet({
    super.key,
    required this.onLineSelected,
    this.onClose,
    this.onCityChanged,
  });

  @override
  ConsumerState<RouteSearchSheet> createState() => _RouteSearchSheetState();
}

class _RouteSearchSheetState extends ConsumerState<RouteSearchSheet> {
  final _searchController = TextEditingController();
  final _sheetController = DraggableScrollableController();

  @override
  void initState() {
    super.initState();
    _sheetController.addListener(_onSheetChanged);
  }

  @override
  void dispose() {
    _sheetController.removeListener(_onSheetChanged);
    _searchController.dispose();
    _sheetController.dispose();
    super.dispose();
  }

  void _onSheetChanged() {
    if (_sheetController.size <= 0.01) {
      widget.onClose?.call();
    }
  }

  void _collapse() {
    _sheetController.animateTo(
      0.0,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    print("---------------------------before---------------------------");
    final citiesAsync = ref.watch(citiesProvider);
    final selectedCity = ref.watch(selectedCityProvider);
    final linesAsync = ref.watch(filteredBusLinesProvider);
    print("---------------------------end---------------------------");

    return DraggableScrollableSheet(
      controller: _sheetController,
      initialChildSize: 0.55,
      minChildSize: 0.0,
      maxChildSize: 0.85,
      snap: true,
      snapSizes: const [0.0, 0.55, 0.85],
      builder: (context, scrollController) {
        return ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          child: Container(
            decoration: const BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: Column(
              children: [
              // ─── Drag handle + close button ───────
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
                            onTap: () {
                              _collapse();
                              widget.onClose?.call();
                            },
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

              // ─── City selector ────────────────────
              citiesAsync.when(
                data: (cities) => SizedBox(
                  height: 40,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: cities.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (context, index) {
                      final city = cities[index];
                      final isSelected = city.id == selectedCity.id;
                      return ChoiceChip(
                        label: Text(city.name),
                        selected: isSelected,
                        onSelected: (_) {
                          unawaited(ref.read(citySelectionProvider).select(city));
                          widget.onCityChanged?.call(city);
                        },
                        selectedColor: AppColors.primary.withValues(alpha: 0.2),
                        backgroundColor: AppColors.background,
                        labelStyle: TextStyle(
                          color: isSelected
                              ? AppColors.primary
                              : AppColors.textSecondary,
                          fontWeight: isSelected
                              ? FontWeight.w600
                              : FontWeight.normal,
                          fontSize: 13,
                        ),
                        side: BorderSide(
                          color: isSelected
                              ? AppColors.primary
                              : AppColors.divider,
                        ),
                        showCheckmark: false,
                        visualDensity: VisualDensity.compact,
                      );
                    },
                  ),
                ),
                loading: () => const SizedBox(height: 40),
                error: (_, __) => const SizedBox(height: 40),
              ),

              const SizedBox(height: 4),

              // ─── Search field ─────────────────────
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: TextField(
                  controller: _searchController,
                  style: const TextStyle(color: AppColors.textPrimary),
                  decoration: InputDecoration(
                    hintText: 'Buscar ruta en ${selectedCity.name}...',
                    hintStyle:
                        const TextStyle(color: AppColors.textMuted),
                    prefixIcon: const Icon(Icons.directions_bus_rounded,
                        color: AppColors.primary),
                    suffixIcon: _searchController.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear,
                                color: AppColors.textMuted),
                            onPressed: () {
                              _searchController.clear();
                              ref.read(searchQueryProvider.notifier).state =
                                  '';
                            },
                          )
                        : null,
                    filled: true,
                    fillColor: AppColors.background,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                  ),
                  onChanged: (value) {
                    ref.read(searchQueryProvider.notifier).state = value;
                    setState(() {});
                  },
                ),
              ),

              // ─── Bus line list ────────────────────
              Expanded(
                child: linesAsync.when(
                  data: (lines) => lines.isEmpty
                      ? const Center(
                          child: Text(
                            'No se encontraron rutas',
                            style: TextStyle(color: AppColors.textMuted),
                          ),
                        )
                      : ListView.builder(
                          controller: scrollController,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          itemCount: lines.length,
                          itemBuilder: (context, index) =>
                              _BusLineTile(
                                line: lines[index],
                                onTap: () => _selectLine(lines[index]),
                              ),
                        ),
                  loading: () => const Center(
                    child: CircularProgressIndicator(
                        color: AppColors.primary),
                  ),
                  error: (e, _) => Center(
                    child: Text(
                      'Error: $e',
                      style: const TextStyle(color: AppColors.accent),
                    ),
                  ),
                ),
              ),
            ],
          ),
          ),
        );
      },
    );
  }

  void _selectLine(BusLine line) {
    ref.read(selectedBusLineProvider.notifier).state = line;
    ref.read(selectedRouteTypeProvider.notifier).state = 'Ida';
    _collapse();
    widget.onLineSelected();
  }
}

class _BusLineTile extends StatelessWidget {
  final BusLine line;
  final VoidCallback onTap;

  const _BusLineTile({required this.line, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final directions = line.routes
        .map((r) => r.direction)
        .where((d) => d.isNotEmpty)
        .join(' / ');
    final routeCount = line.routes.length;

    return Card(
      color: AppColors.surfaceLight,
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: AppColors.typeColor(line.type).withValues(alpha: 0.2),
          child: Icon(
            AppColors.typeIcon(line.type),
            color: AppColors.typeColor(line.type),
            size: 22,
          ),
        ),
        title: Text(
          line.displayName,
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontWeight: FontWeight.w600,
          ),
        ),
        subtitle: Row(
          children: [
            _TypeBadge(type: line.type),
            const SizedBox(width: 8),
            if (directions.isNotEmpty) ...[
              const Icon(Icons.swap_horiz_rounded,
                  color: AppColors.textSecondary, size: 14),
              const SizedBox(width: 2),
              Flexible(
                child: Text(
                  directions,
                  style: const TextStyle(color: AppColors.textSecondary, fontSize: 11),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ] else ...[
              const Icon(Icons.route_rounded,
                  color: AppColors.textSecondary, size: 14),
              const SizedBox(width: 2),
              Text(
                routeCount > 1 ? 'Ida y Vuelta' : 'Ida',
                style: const TextStyle(color: AppColors.textSecondary, fontSize: 11),
              ),
            ],
          ],
        ),
        trailing: const Icon(Icons.chevron_right_rounded,
            color: AppColors.textMuted),
        onTap: onTap,
      ),
    );
  }
}

class _TypeBadge extends StatelessWidget {
  final String type;

  const _TypeBadge({required this.type});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: AppColors.typeColor(type).withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        type,
        style: TextStyle(
          color: AppColors.typeColor(type),
          fontSize: 11,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}
