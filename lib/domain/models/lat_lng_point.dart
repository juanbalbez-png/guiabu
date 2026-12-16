import 'dart:math';

class LatLngPoint {
  final double lat;
  final double lng;

  const LatLngPoint(this.lat, this.lng);

  /// Haversine distance in meters to another point.
  double distanceTo(LatLngPoint other) {
    const earthRadius = 6371000.0; // meters
    final dLat = _toRad(other.lat - lat);
    final dLng = _toRad(other.lng - lng);
    final a = sin(dLat / 2) * sin(dLat / 2) +
        cos(_toRad(lat)) * cos(_toRad(other.lat)) *
        sin(dLng / 2) * sin(dLng / 2);
    final c = 2 * atan2(sqrt(a), sqrt(1 - a));
    return earthRadius * c;
  }

  static double _toRad(double deg) => deg * pi / 180;

  @override
  String toString() => 'LatLngPoint($lat, $lng)';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LatLngPoint && lat == other.lat && lng == other.lng;

  @override
  int get hashCode => Object.hash(lat, lng);
}
