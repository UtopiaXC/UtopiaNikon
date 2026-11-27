import 'dart:io';

import 'package:camera_protocol/camera_protocol.dart';
import 'package:flutter/material.dart';

import 'core/database/app_database.dart';
import 'core/network/wifi_discovery_service.dart';
import 'core/services/app_controller.dart';
import 'core/services/export_storage_service.dart';
import 'core/services/shutter_controller.dart';
import 'core/services/transfer_manager.dart';
import 'data/repositories/sqlite_repositories.dart';
import 'presentation/desktop/desktop_shell.dart';
import 'presentation/mobile/mobile_shell.dart';
import 'presentation/shared/connection_gate_screen.dart';
import 'presentation/theme/studio_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final db = await AppDatabase.open();
  final catalogRepo = SqliteCameraCatalogRepository(db);
  final queueRepo = SqliteTransferQueueRepository(db);
  final presetRepo = SqliteShutterPresetRepository(db);
  final prefsRepo = SqlitePreferencesRepository(db);

  final registry = CameraDriverRegistry(
    drivers: [NikonDslrPtpIpDriver()],
  );
  final wifiDiscovery = WifiDiscoveryService(registry: registry);
  final exportStorage = ExportStorageService();
  final transferManager = TransferManager(
    queueRepo: queueRepo,
    exportStorage: exportStorage,
  );
  final shutterController = ShutterController();

  final appController = AppController(
    registry: registry,
    wifiDiscovery: wifiDiscovery,
    catalogRepo: catalogRepo,
    presetRepo: presetRepo,
    prefsRepo: prefsRepo,
    transferManager: transferManager,
    shutterController: shutterController,
    exportStorage: exportStorage,
  );

  await appController.initialize();
  runApp(UtopiaNikonApp(controller: appController));
}

class UtopiaNikonApp extends StatelessWidget {
  const UtopiaNikonApp({
    super.key,
    required this.controller,
  });

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Utopia Nikon',
      debugShowCheckedModeBanner: false,
      theme: StudioTheme.dark(),
      home: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          if (!controller.isConnected) {
            return ConnectionGateScreen(controller: controller);
          }

          return LayoutBuilder(
            builder: (context, constraints) {
              final isDesktopPlatform =
                  Platform.isWindows || Platform.isMacOS || Platform.isLinux;
              final useDesktopLayout =
                  isDesktopPlatform && constraints.maxWidth >= 780 ||
                      constraints.maxWidth >= 960;
              return useDesktopLayout
                  ? DesktopShell(controller: controller)
                  : MobileShell(controller: controller);
            },
          );
        },
      ),
    );
  }
}
