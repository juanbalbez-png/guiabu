import 'bus_line_route.dart';

class BusLine {
  final int id;
  final String name;
  final String type; // Microbus, Trufi, Taxi-trufi, Micro, Mixto
  final int cityId;
  final List<BusLineRoute> routes;

  /// Owner of the line in the tracking system (`BUS_LINE.IDCLIENTE`).
  /// `null` when the database has no value: the line cannot be tracked live.
  final String? clientId;

  const BusLine({
    required this.id,
    required this.name,
    required this.type,
    required this.cityId,
    this.routes = const [],
    this.clientId,
  });

  bool get hasDrawing => routes.any((r) => r.hasDrawing);

  String get displayName {
    final trimmed = name.trim();
    if (trimmed.toLowerCase().startsWith('ruta') ||
        trimmed.toLowerCase().startsWith('linea') ||
        trimmed.toLowerCase().startsWith('pumakatari') ||
        trimmed.toLowerCase().startsWith('teleferico')) return trimmed;
    final t = type.toLowerCase();
    if (t == 'pumakatari') return 'Pumakatari $trimmed';
    if (t == 'teleferico') return trimmed;
    final prefix = t == 'microbus' ? 'Linea' : 'Ruta';
    return '$prefix $trimmed';
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is BusLine && id == other.id;

  @override
  int get hashCode => id.hashCode;
}
