import 'dart:io';

import 'package:camera_protocol/camera_protocol.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:utopia_nikon/core/database/app_database.dart';
import 'package:utopia_nikon/core/network/wifi_discovery_service.dart';
import 'package:utopia_nikon/core/services/app_controller.dart';
import 'package:utopia_nikon/core/services/export_storage_service.dart';
import 'package:utopia_nikon/core/services/shutter_controller.dart';
import 'package:utopia_nikon/core/services/transfer_manager.dart';
import 'package:utopia_nikon/data/repositories/sqlite_repositories.dart';
import 'package:utopia_nikon/domain/models/app_models.dart';
import 'package:utopia_nikon/presentation/desktop/desktop_shell.dart';
import 'package:utopia_nikon/presentation/mobile/mobile_shell.dart';
import 'package:utopia_nikon/presentation/shared/connection_gate_screen.dart';
import 'package:utopia_nikon/presentation/theme/studio_theme.dart';

void main() {
  group('Multi-NIC WiFi Classification', () {
    test('distinguishes wireless, wired, and virtual Windows/Linux/macOS interfaces', () {
      expect(
        WifiDiscoveryService.classifyInterface('WLAN', '192.168.1.25'),
        InterfaceKind.wireless,
      );
      expect(
        WifiDiscoveryService.classifyInterface('Wi-Fi', '192.168.1.10'),
        InterfaceKind.wireless,
      );
      expect(
        WifiDiscoveryService.classifyInterface('以太网', '192.168.50.12'),
        InterfaceKind.wired,
      );
      expect(
        WifiDiscoveryService.classifyInterface('vEthernet (WSL)', '172.25.0.1'),
        InterfaceKind.virtual,
      );
      expect(
        WifiDiscoveryService.classifyInterface('CloudflareWARP', '100.96.0.3'),
        InterfaceKind.virtual,
      );
      expect(
        WifiDiscoveryService.classifyInterface('wlp3s0', '192.168.1.2'),
        InterfaceKind.wireless,
      );
    });
  });

  group('3NF SQLite Database & Resumable Transfers', () {
    late Directory tempDir;
    Database? db;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('utopia_nikon_db_test');
    });

    tearDown(() async {
      await db?.close();
      db = null;
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('creates 3NF schema, persists camera/media, and supports disconnect pause/resume', () async {
      db = await AppDatabase.open(
        overridePath: p.join(tempDir.path, 'test_3nf.db'),
      );

      final catalog = SqliteCameraCatalogRepository(db!);
      final queue = SqliteTransferQueueRepository(db!);
      final presets = SqliteShutterPresetRepository(db!);

      final presetList = await presets.listPresets();
      expect(presetList.length, greaterThanOrEqualTo(3));

      const identity = CameraIdentity(
        vendor: CameraVendor.nikon,
        manufacturer: 'Nikon Corporation',
        model: 'D7200',
        serialNumber: '6012345',
        firmwareVersion: '1.04',
      );
      const endpoint = CameraEndpoint(
        host: '192.168.1.1',
        port: 15740,
        interfaceName: 'WLAN',
      );

      await catalog.upsertConnectedCamera(identity, endpoint);
      await catalog.upsertStorageUnit(
        identity.uid,
        const CameraStorage(
          storageId: 0x00010001,
          label: 'SD Slot 1',
          description: 'SD',
          totalBytes: 64000,
          freeBytes: 32000,
        ),
      );
      await catalog.upsertMediaObjects(
        identity.uid,
        0x00010001,
        [
          const CameraMediaObject(
            handle: 0x1001,
            storageId: 0x00010001,
            formatCode: 0x3000,
            formatName: 'NEF',
            extension: 'NEF',
            isRaw: true,
            filename: 'DSC_0010.NEF',
            fileSize: 28000000,
            width: 6000,
            height: 4000,
            capturedAt: null,
          ),
        ],
      );

      final job = await queue.createJob(
        jobId: 'job_1',
        cameraUid: identity.uid,
        storageId: 0x00010001,
        objectHandle: 0x1001,
        target: const ExportTargetConfig(
          destinationType: ExportDestinationType.systemGallery,
          renderRaw: true,
        ),
        totalBytes: 28000000,
        tempFilePath: p.join(tempDir.path, 'job_1.part'),
      );

      await queue.updateJobProgress(
        jobId: job.jobId,
        status: TransferJobStatus.downloading,
        bytesTransferred: 10485760,
      );

      // Simulate sudden WiFi drop
      await queue.pauseActiveJobsOnDisconnect();

      final resumable = await queue.listResumableJobsForCamera(identity.uid);
      expect(resumable.length, 1);
      expect(resumable.first.status, TransferJobStatus.paused);
      expect(resumable.first.bytesTransferred, 10485760);
      expect(resumable.first.filename, 'DSC_0010.NEF');
      expect(resumable.first.target.renderRaw, isTrue);

      await catalog.deleteMediaObjects(identity.uid, 0x00010001, [0x1001]);
      final remaining = await queue.listAllJobs();
      expect(remaining, isEmpty);
    });
  });

  group('Desktop & Mobile UI Smoke Tests', () {
    testWidgets('ConnectionGateScreen, DesktopShell, and MobileShell render cleanly', (tester) async {
      late Database db;
      late Directory tempDir;
      await tester.runAsync(() async {
        tempDir = await Directory.systemTemp.createTemp('utopia_widget_test');
        db = await AppDatabase.open(
          overridePath: p.join(tempDir.path, 'widget.db'),
        );
      });

      final registry = CameraDriverRegistry(drivers: [NikonDslrPtpIpDriver()]);
      final controller = AppController(
        registry: registry,
        wifiDiscovery: WifiDiscoveryService(registry: registry),
        catalogRepo: SqliteCameraCatalogRepository(db),
        presetRepo: SqliteShutterPresetRepository(db),
        prefsRepo: SqlitePreferencesRepository(db),
        transferManager: TransferManager(
          queueRepo: SqliteTransferQueueRepository(db),
          exportStorage: ExportStorageService(),
        ),
        shutterController: ShutterController(),
        exportStorage: ExportStorageService(),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: StudioTheme.dark(),
          home: ConnectionGateScreen(controller: controller),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('连接相机无线网络'), findsOneWidget);
      expect(find.text('立即检测'), findsOneWidget);
      expect(find.text('地址设置'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          theme: StudioTheme.dark(),
          home: DesktopShell(controller: controller),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('相册'), findsOneWidget);
      expect(find.text('预览'), findsOneWidget);
      expect(find.text('快门线'), findsOneWidget);
      expect(find.text('传输'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          theme: StudioTheme.dark(),
          home: MobileShell(controller: controller),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('相册'), findsOneWidget);
      expect(find.text('快门线'), findsOneWidget);

      controller.dispose();
      await tester.runAsync(() async {
        await db.close();
        await tempDir.delete(recursive: true);
      });
    });
  });
}
