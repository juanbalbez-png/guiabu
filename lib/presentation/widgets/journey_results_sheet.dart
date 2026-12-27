import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/app_colors.dart';
import '../../domain/models/models.dart';
import '../../routing/route_finder.dart';
import '../providers/providers.dart';

class JourneyResultsSheet extends ConsumerWidget {
  final VoidCallback onResultSelected;
  final VoidCallback onClear;

  const JourneyResultsSheet({
    super.key,
    required this.onResultSelected,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final resultsAsync = ref.watch(journeyResultsProvider);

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

              // Header with clear button
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Row(
                  children: [
                    const Icon(Icons.alt_route_rounded,
                        color: AppColors.primary, size: 22),
                    const SizedBox(width: 8),
                    Expanded(
                      child: resultsAsync.when(
                        data: (result) => Text(
                          result.journeys.isEmpty
                              ? 'No se encontraron rutas cercanas'
                              : _summary(result),
                          style: const TextStyle(
                            color: AppColors.textPrimary,
                            fontWeight: FontWeight.w600,
                            fontSize: 15,
                          ),
                        ),
                        loading: () => const Text(
                          'Buscando rutas...',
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

              const Divider(color: AppColors.divider, height: 1),

              // Results list
              Expanded(
                child: resultsAsync.when(
                  data: (result) {
                    final results = result.journeys;
                    if (results.isEmpty) {
                      return ListView(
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
                                  'No hay rutas con datos GPS\ncerca de los puntos elegidos',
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
                      );
                    }
                    return ListView.builder(
                      controller: scrollController,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      itemCount: results.length,
                      itemBuilder: (context, index) => _JourneyTile(
                        result: results[index],
                        onTap: () {
                          ref
                              .read(selectedJourneyProvider.notifier)
                              .state = results[index];
                          onResultSelected();
                        },
                      ),
                    );
                  },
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
  /// "N rutas encontradas" plus a hint when the list is only the best slice.
  static String _summary(JourneySearchResult result) {
    final shown = result.journeys.length;
    final total = result.totalFound;
    final found = '$total ruta${total == 1 ? '' : 's'} encontrada'
        '${total == 1 ? '' : 's'}';
    if (!result.truncated) return found;
    return '$found · mostrando las $shown mejores';
  }
}

const _legColors = [
  Color(0xFF00E5FF), // cyan — matches map first leg
  Color(0xFFFF4081), // pink — matches map second leg
];

class _JourneyTile extends StatelessWidget {
  final JourneyResult result;
  final VoidCallback onTap;

  const _JourneyTile({required this.result, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final isDirect = result.type == JourneyType.direct;
    final walkText = result.totalWalkingDistanceM < 1000
        ? '${result.totalWalkingDistanceM.round()}m'
        : '${(result.totalWalkingDistanceM / 1000).toStringAsFixed(1)}km';

    return Card(
      color: AppColors.surfaceLight,
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Top row: badge + time
              Row(
                children: [
                  _Badge(
                    label: isDirect ? 'Directo' : 'Trasbordo',
                    color: isDirect ? AppColors.primary : AppColors.transfer,
                  ),
                  const Spacer(),
                  Icon(Icons.schedule_rounded,
                      color: AppColors.textSecondary, size: 16),
                  const SizedBox(width: 4),
                  Text(
                    '~${result.estimatedTotalTimeMin} min',
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),

              // Bus line names with type badges
              ...result.legs.asMap().entries.map((entry) {
                final leg = entry.value;
                final legColor = _legColors[entry.key % _legColors.length];
                return Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Row(
                      children: [
                        Icon(Icons.directions_bus_rounded,
                            color: legColor,
                            size: 18),
                        const SizedBox(width: 6),
                        Text(
                          _displayName(leg.busLineName),
                          style: const TextStyle(
                            color: AppColors.textPrimary,
                            fontWeight: FontWeight.w500,
                            fontSize: 14,
                          ),
                        ),
                        const SizedBox(width: 6),
                        _Badge(
                          label: leg.busLineType,
                          color: legColor,
                          small: true,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          leg.routeType,
                          style: const TextStyle(
                            color: AppColors.textMuted,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  );
              }),

              const SizedBox(height: 4),

              // Walking summary
              Row(
                children: [
                  const Icon(Icons.directions_walk_rounded,
                      color: AppColors.walking, size: 16),
                  const SizedBox(width: 4),
                  Text(
                    '$walkText caminando',
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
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
  final bool small;

  const _Badge({
    required this.label,
    required this.color,
    this.small = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: small ? 6 : 8,
        vertical: small ? 1 : 3,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(small ? 6 : 8),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: small ? 10 : 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
