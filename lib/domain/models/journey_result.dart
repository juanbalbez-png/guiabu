import 'lat_lng_point.dart';

enum JourneyType { direct, transfer }

class JourneyLeg {
  final int busLineId;
  final String busLineName;
  final String busLineType;
  final String routeType; // Ida / Vuelta
  final LatLngPoint walkStartPoint;
  final LatLngPoint boardingPoint;
  final double walkToBoardingM;
  final int boardingIndex;
  final int alightingIndex;
  final LatLngPoint alightingPoint;
  final double onBusDistanceM;
  final List<LatLngPoint> busPolyline;
  final double walkFromAlightingM;

  const JourneyLeg({
    required this.busLineId,
    required this.busLineName,
    required this.busLineType,
    required this.routeType,
    required this.walkStartPoint,
    required this.boardingPoint,
    required this.walkToBoardingM,
    required this.boardingIndex,
    required this.alightingIndex,
    required this.alightingPoint,
    required this.onBusDistanceM,
    required this.busPolyline,
    this.walkFromAlightingM = 0,
  });
}

class JourneyResult {
  final LatLngPoint origin;
  final LatLngPoint destination;
  final List<JourneyLeg> legs;
  final JourneyType type;
  final double totalWalkingDistanceM;
  final double totalOnBusDistanceM;
  final int estimatedTotalTimeMin;

  const JourneyResult({
    required this.origin,
    required this.destination,
    required this.legs,
    required this.type,
    required this.totalWalkingDistanceM,
    required this.totalOnBusDistanceM,
    required this.estimatedTotalTimeMin,
  });
}
