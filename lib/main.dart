import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map_tile_caching/flutter_map_tile_caching.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/app_colors.dart';
import 'presentation/screens/map_home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialise the FMTC tile-cache backend and create the browse-cache store.
  await FMTCObjectBoxBackend().initialise();
  final store = FMTCStore('guiabuTiles');
  await store.manage.create();
  await store.manage.setMaxLength(20000);

  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: AppColors.surface,
    systemNavigationBarIconBrightness: Brightness.light,
  ));
  runApp(const ProviderScope(child: GuiaBuApp()));
}

class GuiaBuApp extends StatelessWidget {
  const GuiaBuApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'GuiaBu',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: AppColors.background,
        colorScheme: const ColorScheme.dark(
          primary: AppColors.primary,
          secondary: AppColors.accent,
          surface: AppColors.surface,
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: AppColors.surface,
          elevation: 0,
          centerTitle: true,
        ),
      ),
      home: const MapHomeScreen(),
    );
  }
}
