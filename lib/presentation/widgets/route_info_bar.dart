import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/app_colors.dart';
import '../../domain/models/models.dart';
import '../providers/providers.dart';

String _routeLabel(BusLine busLine, String type) {
  final route = busLine.routes.where((r) => r.typeRoute == type).firstOrNull;
  final dir = route?.direction ?? '';
  if (dir.isNotEmpty) return dir;
  return type == 'Ida' ? 'Ida' : 'Vuelta';
}

class RouteInfoBar extends ConsumerWidget {
  const RouteInfoBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final busLine = ref.watch(selectedBusLineProvider);
    if (busLine == null) return const SizedBox.shrink();

    final routeType = ref.watch(selectedRouteTypeProvider);
    final hasIda = busLine.routes.any((r) => r.typeRoute == 'Ida');
    final hasVuelta = busLine.routes.any((r) => r.typeRoute == 'Vuelta');

    return SafeArea(
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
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
            // ─── Line info ──────────────────────────
            CircleAvatar(
              radius: 18,
              backgroundColor:
                  AppColors.typeColor(busLine.type).withValues(alpha: 0.2),
              child: Icon(
                AppColors.typeIcon(busLine.type),
                color: AppColors.typeColor(busLine.type),
                size: 20,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    busLine.displayName,
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontWeight: FontWeight.w600,
                      fontSize: 15,
                    ),
                  ),
                  Container(
                    margin: const EdgeInsets.only(top: 2),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(
                      color:
                          AppColors.typeColor(busLine.type).withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      busLine.type,
                      style: TextStyle(
                        color: AppColors.typeColor(busLine.type),
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // ─── Ida / Vuelta toggle ────────────────
            if (hasIda && hasVuelta)
              SegmentedButton<String>(
                segments: [
                  ButtonSegment(
                    value: 'Ida',
                    label: Text(_routeLabel(busLine, 'Ida')),
                  ),
                  ButtonSegment(
                    value: 'Vuelta',
                    label: Text(_routeLabel(busLine, 'Vuelta')),
                  ),
                ],
                selected: {routeType},
                onSelectionChanged: (selected) {
                  ref.read(selectedRouteTypeProvider.notifier).state =
                      selected.first;
                },
                style: ButtonStyle(
                  backgroundColor: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.selected)) {
                      return AppColors.primary.withValues(alpha: 0.2);
                    }
                    return Colors.transparent;
                  }),
                  foregroundColor: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.selected)) {
                      return AppColors.primary;
                    }
                    return AppColors.textMuted;
                  }),
                  side: WidgetStateProperty.all(
                    const BorderSide(color: AppColors.textMuted, width: 0.5),
                  ),
                  visualDensity: VisualDensity.compact,
                  textStyle: WidgetStateProperty.all(
                    const TextStyle(fontSize: 12),
                  ),
                ),
              ),

            const SizedBox(width: 8),

            // ─── Close button ───────────────────────
            IconButton(
              icon: const Icon(Icons.close_rounded,
                  color: AppColors.textMuted, size: 22),
              onPressed: () {
                ref.read(selectedBusLineProvider.notifier).state = null;
              },
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            ),
          ],
        ),
      ),
    );
  }
}
