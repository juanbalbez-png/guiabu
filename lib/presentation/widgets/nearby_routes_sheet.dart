import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/app_colors.dart';
import '../../domain/models/nearby_route.dart';
import '../providers/providers.dart';

class NearbyRoutesSheet extends ConsumerWidget {
  final VoidCallback onResultSelected;
  final VoidCallback onClear;

  const NearbyRoutesSheet({
    super.key,
    required this.onResultSelected,
    required this.onClear,
  });

  static const _radiusValues = [500.0, 1000.0, 2000.0, 5000.0];
  static const _radiusLabels = ['500m', '1km', '2km', '5km'];

  List<Widget> _buildRadiusChips(WidgetRef ref) {
    final selected = ref.watch(nearbyRadiusProvider);
    return [
      for (int i = 0; i < _radiusValues.length; i++) ...[
        if (i > 0) const SizedBox(width: 6),
        ChoiceChip(
          label: Text(_radiusLabels[i]),
          selected: selected == _radiusValues[i],
          onSelected: (_) =>
              ref.read(nearbyRadiusProvider.notifier).state = _radiusValues[i],
          selectedColor: Colors.purpleAccent,
          backgroundColor: AppColors.surfaceLight,
          labelStyle: TextStyle(
            color: selected == _radiusValues[i]
                ? Colors.white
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
    ];
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final resultsAsync = ref.watch(nearbyResultsProvider);

    return NotificationListener<DraggableScrollableNotification>(
      onNotification: (notification) {
        if (notification.extent <= 0.01) {
          onClear();
        }
        return false;
      },
      child: DraggableScrollableSheet(
        initialChildSize: 0.45,
        minChildSize: 0.0,
        maxChildSize: 0.75,
        snap: true,
        snapSizes: const [0.0, 0.45, 0.75],
        builder: (context, scrollController) {
        return Container(
          clipBehavior: Clip.hardEdge,
          decoration: const BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: Column(
            children: [
              // Drag handle + close button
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
                            onTap: onClear,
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

              // Header
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Row(
                  children: [
                    const Icon(Icons.near_me_rounded,
                        color: AppColors.primary, size: 22),
                    const SizedBox(width: 8),
                    Expanded(
                      child: resultsAsync.when(
                        data: (results) => Text(
                          results.isEmpty
                              ? 'No se encontraron rutas cercanas'
                              : '${results.length} ruta${results.length == 1 ? '' : 's'} cercana${results.length == 1 ? '' : 's'}',
                          style: const TextStyle(
                            color: AppColors.textPrimary,
                            fontWeight: FontWeight.w600,
                            fontSize: 15,
                          ),
                        ),
                        loading: () => const Text(
                          'Buscando rutas cercanas...',
                          style: TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 15,
                          ),
                        ),
                        error: (_, __) => const Text(
                          'Error al buscar rutas',
                          style: TextStyle(
                            color: AppColors.accent,
                            fontSize: 15,
                          ),
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: onClear,
                      icon: const Icon(Icons.clear_rounded, size: 18),
                      label: const Text('Limpiar'),
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.accent,
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                  ],
                ),
              ),

              // Radius chips
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                child: Row(
                  children: [
                    const Text(
                      'Radio:',
                      style: TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(width: 8),
                    ..._buildRadiusChips(ref),
                  ],
                ),
              ),

              const Divider(color: AppColors.divider, height: 1),

              // Results list
              Expanded(
                child: resultsAsync.when(
                  data: (results) => results.isEmpty
                      ? ListView(
                          controller: scrollController,
                          children: const [
                            SizedBox(height: 48),
                            Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.info_outline_rounded,
                                      color: AppColors.textMuted, size: 48),
                                  SizedBox(height: 12),
                                  Text(
                                    'No hay rutas con datos GPS\ncerca de este punto',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: AppColors.textMuted,
                                      fontSize: 14,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        )
                      : ListView.builder(
                          controller: scrollController,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 4),
                          itemCount: results.length,
                          itemBuilder: (context, index) => _NearbyTile(
                            result: results[index],
                            onTap: () {
                              ref
                                  .read(selectedNearbyRouteProvider.notifier)
                                  .state = results[index];
                              onResultSelected();
                            },
                          ),
                        ),
                  loading: () => ListView(
                    controller: scrollController,
                    children: const [
                      SizedBox(height: 48),
                      Center(
                        child:
                            CircularProgressIndicator(color: AppColors.primary),
                      ),
                    ],
                  ),
                  error: (e, _) => ListView(
                    controller: scrollController,
                    children: [
                      const SizedBox(height: 48),
                      Center(
                        child: Text('Error: $e',
                            style: const TextStyle(color: AppColors.accent)),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
      ),
    );
  }
}

class _NearbyTile extends StatelessWidget {
  final NearbyRoute result;
  final VoidCallback onTap;

  const _NearbyTile({required this.result, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final distText = result.distanceM < 1000
        ? 'a ${result.distanceM.round()}m'
        : 'a ${(result.distanceM / 1000).toStringAsFixed(1)}km';

    final lineName = _displayName(result.busLineName);

    return Card(
      color: AppColors.surfaceLight,
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Icon(AppColors.typeIcon(result.busLineType),
                  color: AppColors.typeColor(result.busLineType), size: 24),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            lineName,
                            style: const TextStyle(
                              color: AppColors.textPrimary,
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 6),
                        _Badge(
                          label: result.busLineType,
                          color: AppColors.typeColor(result.busLineType),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Text(
                          distText,
                          style: const TextStyle(
                            color: AppColors.primary,
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          result.routeType,
                          style: const TextStyle(
                            color: AppColors.textMuted,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded,
                  color: AppColors.textMuted, size: 22),
            ],
          ),
        ),
      ),
    );
  }

  String _displayName(String name) {
    final trimmed = name.trim();
    final lower = trimmed.toLowerCase();
    if (lower.startsWith('ruta') ||
        lower.startsWith('linea') ||
        lower.startsWith('pumakatari') ||
        lower.startsWith('teleferico')) return trimmed;
    return 'Ruta $trimmed';
  }
}

class _Badge extends StatelessWidget {
  final String label;
  final Color color;

  const _Badge({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 10,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
