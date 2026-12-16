import 'package:flutter/material.dart';

class AppColors {
  AppColors._();

  static const primary = Color(0xFF00E5A0);
  static const primaryDark = Color(0xFF00B87D);
  static const accent = Color(0xFFFF6B6B);
  static const background = Color(0xFF0A0A0A);
  static const surface = Color(0xFF1A1A2E);
  static const surfaceLight = Color(0xFF16213E);
  static const cardDark = Color(0xFF0F3460);
  static const textPrimary = Color(0xFFFFFFFF);
  static const textSecondary = Color(0xFFB0B0B0);
  static const textMuted = Color(0xFF666666);
  static const walking = Color(0xFFFFAA00);
  static const bus = Color(0xFF00E5A0);
  static const transfer = Color(0xFFFF6B6B);
  static const divider = Color(0xFF2A2A2A);

  // Bus type badge colors
  static const microbus = Color(0xFF4CAF50);
  static const trufi = Color(0xFF2196F3);
  static const taxiTrufi = Color(0xFFFF9800);
  static const micro = Color(0xFF9C27B0);
  static const mixto = Color(0xFFE91E63);
  static const pumakatari = Color(0xFF00BCD4);
  static const teleferico = Color(0xFFFF5722);

  static Color typeColor(String type) {
    switch (type.toLowerCase()) {
      case 'microbus':
        return microbus;
      case 'trufi':
        return trufi;
      case 'taxi-trufi':
        return taxiTrufi;
      case 'micro':
        return micro;
      case 'mixto':
        return mixto;
      case 'pumakatari':
        return pumakatari;
      case 'teleferico':
        return teleferico;
      default:
        return primary;
    }
  }

  static IconData typeIcon(String type) {
    switch (type.toLowerCase()) {
      case 'teleferico':
        return Icons.airline_stops_rounded;
      case 'pumakatari':
        return Icons.airport_shuttle_rounded;
      default:
        return Icons.directions_bus_rounded;
    }
  }

  // Route polyline colors (Ida vs Vuelta)
  static const routeIda = Color(0xFF2979FF);
  static const routeVuelta = Color(0xFFD50000);
}