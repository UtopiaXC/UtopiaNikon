import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 3NF SQLite database manager across Mobile (sqflite) and Desktop (sqflite_common_ffi).
class AppDatabase {
  AppDatabase._();

  static Database? _instance;
  static bool _ffiInitialized = false;

  static Future<Database> open({String? overridePath}) async {
    if (_instance != null && overridePath == null) {
      return _instance!;
    }

    if (Platform.isWindows || Platform.isLinux) {
      if (!_ffiInitialized) {
        sqfliteFfiInit();
        databaseFactory = databaseFactoryFfi;
        _ffiInitialized = true;
      }
    }

    final dbPath = overridePath ?? await _defaultDbPath();
    final db = await openDatabase(
      dbPath,
      version: 1,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (db, version) async {
        await _createSchema3Nf(db);
        await _seedReferenceData(db);
      },
    );

    if (overridePath == null) {
      _instance = db;
    }
    return db;
  }

  static Future<String> _defaultDbPath() async {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    return p.join(dir.path, 'utopia_nikon.db');
  }

  /// Strict Third Normal Form (3NF) schema:
  /// - Atomic columns (1NF)
  /// - No partial key dependencies (2NF)
  /// - All lookup/entity attributes isolated to avoid transitive dependencies (3NF)
  static Future<void> _createSchema3Nf(Database db) async {
    await db.execute('''
      CREATE TABLE camera_vendors (
        vendor_id INTEGER PRIMARY KEY AUTOINCREMENT,
        vendor_name TEXT NOT NULL UNIQUE,
        driver_key TEXT NOT NULL UNIQUE
      )
    ''');

    await db.execute('''
      CREATE TABLE camera_models (
        model_id INTEGER PRIMARY KEY AUTOINCREMENT,
        vendor_id INTEGER NOT NULL,
        model_name TEXT NOT NULL,
        default_host TEXT NOT NULL DEFAULT '192.168.1.1',
        default_port INTEGER NOT NULL DEFAULT 15740,
        live_view_header_bytes INTEGER NOT NULL DEFAULT 384,
        UNIQUE (vendor_id, model_name),
        FOREIGN KEY (vendor_id) REFERENCES camera_vendors(vendor_id) ON DELETE RESTRICT
      )
    ''');

    await db.execute('''
      CREATE TABLE cameras (
        camera_uid TEXT PRIMARY KEY,
        model_id INTEGER NOT NULL,
        serial_number TEXT NOT NULL DEFAULT '',
        nickname TEXT NOT NULL DEFAULT '',
        last_host TEXT NOT NULL,
        last_port INTEGER NOT NULL,
        last_interface_name TEXT NOT NULL DEFAULT '',
        last_connected_at INTEGER NOT NULL,
        FOREIGN KEY (model_id) REFERENCES camera_models(model_id) ON DELETE RESTRICT
      )
    ''');

    await db.execute('''
      CREATE TABLE storage_units (
        storage_pk INTEGER PRIMARY KEY AUTOINCREMENT,
        camera_uid TEXT NOT NULL,
        storage_id INTEGER NOT NULL,
        label TEXT NOT NULL,
        total_bytes INTEGER NOT NULL DEFAULT 0,
        free_bytes INTEGER NOT NULL DEFAULT 0,
        UNIQUE (camera_uid, storage_id),
        FOREIGN KEY (camera_uid) REFERENCES cameras(camera_uid) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE media_formats (
        format_code INTEGER PRIMARY KEY,
        format_name TEXT NOT NULL,
        extension TEXT NOT NULL,
        is_raw INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE media_objects (
        object_pk INTEGER PRIMARY KEY AUTOINCREMENT,
        storage_pk INTEGER NOT NULL,
        object_handle INTEGER NOT NULL,
        format_code INTEGER NOT NULL,
        filename TEXT NOT NULL,
        file_size INTEGER NOT NULL,
        width INTEGER NOT NULL DEFAULT 0,
        height INTEGER NOT NULL DEFAULT 0,
        captured_at INTEGER,
        thumb_path TEXT,
        UNIQUE (storage_pk, object_handle),
        FOREIGN KEY (storage_pk) REFERENCES storage_units(storage_pk) ON DELETE CASCADE,
        FOREIGN KEY (format_code) REFERENCES media_formats(format_code) ON DELETE RESTRICT
      )
    ''');

    await db.execute('''
      CREATE TABLE export_targets (
        target_id INTEGER PRIMARY KEY AUTOINCREMENT,
        target_type TEXT NOT NULL,
        directory_path TEXT NOT NULL DEFAULT '',
        render_raw INTEGER NOT NULL DEFAULT 0,
        demosaic_mode TEXT NOT NULL DEFAULT 'malvarHeCutler',
        output_format TEXT NOT NULL DEFAULT 'jpeg',
        UNIQUE (target_type, directory_path, render_raw, demosaic_mode, output_format)
      )
    ''');

    await db.execute('''
      CREATE TABLE transfer_jobs (
        job_id TEXT PRIMARY KEY,
        object_pk INTEGER NOT NULL,
        target_id INTEGER NOT NULL,
        status TEXT NOT NULL,
        bytes_transferred INTEGER NOT NULL DEFAULT 0,
        total_bytes INTEGER NOT NULL,
        temp_file_path TEXT NOT NULL,
        final_file_path TEXT,
        error_message TEXT,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        FOREIGN KEY (object_pk) REFERENCES media_objects(object_pk) ON DELETE CASCADE,
        FOREIGN KEY (target_id) REFERENCES export_targets(target_id) ON DELETE RESTRICT
      )
    ''');

    await db.execute('''
      CREATE TABLE shutter_presets (
        preset_id INTEGER PRIMARY KEY AUTOINCREMENT,
        preset_name TEXT NOT NULL UNIQUE,
        mode TEXT NOT NULL,
        delay_seconds INTEGER NOT NULL DEFAULT 0,
        interval_seconds INTEGER NOT NULL DEFAULT 5,
        shot_count INTEGER NOT NULL DEFAULT 1,
        updated_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE app_preferences (
        pref_key TEXT PRIMARY KEY,
        pref_value TEXT NOT NULL
      )
    ''');

    await db.execute(
      'CREATE INDEX idx_transfer_jobs_status ON transfer_jobs(status, updated_at)',
    );
    await db.execute(
      'CREATE INDEX idx_media_objects_storage ON media_objects(storage_pk, captured_at DESC)',
    );
  }

  static Future<void> _seedReferenceData(Database db) async {
    final vendorId = await db.insert('camera_vendors', {
      'vendor_name': 'Nikon',
      'driver_key': 'nikon_dslr_ptpip',
    });

    for (final model in ['D7200', 'D7100', 'D750', 'D5500', 'D5300', 'D3300']) {
      await db.insert('camera_models', {
        'vendor_id': vendorId,
        'model_name': model,
        'default_host': '192.168.1.1',
        'default_port': 15740,
        'live_view_header_bytes': 384,
      });
    }

    await db.insert('media_formats', {
      'format_code': 0x3801,
      'format_name': 'JPEG',
      'extension': 'JPG',
      'is_raw': 0,
    });
    await db.insert('media_formats', {
      'format_code': 0x3000,
      'format_name': 'NEF',
      'extension': 'NEF',
      'is_raw': 1,
    });
    await db.insert('media_formats', {
      'format_code': 0xB101,
      'format_name': 'NEF',
      'extension': 'NEF',
      'is_raw': 1,
    });
    await db.insert('media_formats', {
      'format_code': 0x380D,
      'format_name': 'TIFF',
      'extension': 'TIF',
      'is_raw': 0,
    });

    final now = DateTime.now().millisecondsSinceEpoch;
    await db.insert('shutter_presets', {
      'preset_name': '单张快门',
      'mode': 'single',
      'delay_seconds': 0,
      'interval_seconds': 0,
      'shot_count': 1,
      'updated_at': now,
    });
    await db.insert('shutter_presets', {
      'preset_name': '两秒延时',
      'mode': 'delayed',
      'delay_seconds': 2,
      'interval_seconds': 0,
      'shot_count': 1,
      'updated_at': now,
    });
    await db.insert('shutter_presets', {
      'preset_name': '星空延时',
      'mode': 'interval',
      'delay_seconds': 3,
      'interval_seconds': 15,
      'shot_count': 60,
      'updated_at': now,
    });
  }

  static Future<void> close() async {
    await _instance?.close();
    _instance = null;
  }
}
