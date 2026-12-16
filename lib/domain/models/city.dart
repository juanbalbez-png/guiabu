class City {
  final int id;
  final String name;
  final double centerLat;
  final double centerLng;
  final double defaultZoom;

  const City({
    required this.id,
    required this.name,
    required this.centerLat,
    required this.centerLng,
    this.defaultZoom = 13.5,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is City && id == other.id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => 'City($id: $name)';
}
