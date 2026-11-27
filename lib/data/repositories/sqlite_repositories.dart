import 'package:camera_protocol/camera_protocol.dart';
import 'package:raw_processor/raw_processor.dart';
import 'package:sqflite/sqflite.dart';

import '../../domain/models/app_models.dart';
import '../../domain/repositories/camera_repositories.dart';

class SqliteCameraCatalogRepository implements CameraCatalogRepository {
  SqliteCameraCatalogRepository(this._db);

  final Database _db;

  @override
  Future<void> upsertConnectedCamera(
    CameraIdentity identity,
    CameraEndpoint endpoint,
  ) async {
    final vendorName = switch (identity.vendor) {
      CameraVendor.nikon => 'Nikon',
      CameraVendor.canon => 'Canon',
      CameraVendor.sony => 'Sony',
      CameraVendor.fujifilm => 'Fujifilm',
      CameraVendor.generic => 'Generic',
    };

    var vendorRows = await _db.query(
      'camera_vendors',
      where: 'vendor_name = ?',
      whereArgs: [vendorName],
      limit: 1,
    );
    final int vendorId;
    if (vendorRows.isEmpty) {
      vendorId = await _db.insert('camera_vendors', {
        'vendor_name': vendorName,
        'driver_key': endpoint.driverKey,
      });
    } else {
      vendorId = vendorRows.first['vendor_id'] as int;
    }

    final modelName = identity.model.trim().isEmpty ? 'Unknown' : identity.model.trim();
    final modelRows = await _db.query(
      'camera_models',
      where: 'vendor_id = ? AND model_name = ?',
      whereArgs: [vendorId, modelName],
      limit: 1,
    );
    final int modelId;
    if (modelRows.isEmpty) {
      modelId = await _db.insert('camera_models', {
        'vendor_id': vendorId,
        'model_name': modelName,
        'default_host': endpoint.host,
        'default_port': endpoint.port,
      });
    } else {
      modelId = modelRows.first['model_id'] as int;
    }

    await _db.insert(
      'cameras',
      {
        'camera_uid': identity.uid,
        'model_id': modelId,
        'serial_number': identity.serialNumber,
        'nickname': modelName,
        'last_host': endpoint.host,
        'last_port': endpoint.port,
        'last_interface_name': endpoint.interfaceName ?? '',
        'last_connected_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<int> upsertStorageUnit(String cameraUid, CameraStorage storage) async {
    final existing = await _db.query(
      'storage_units',
      where: 'camera_uid = ? AND storage_id = ?',
      whereArgs: [cameraUid, storage.storageId],
      limit: 1,
    );
    if (existing.isEmpty) {
      return _db.insert('storage_units', {
        'camera_uid': cameraUid,
        'storage_id': storage.storageId,
        'label': storage.label,
        'total_bytes': storage.totalBytes,
        'free_bytes': storage.freeBytes,
      });
    }
    final pk = existing.first['storage_pk'] as int;
    await _db.update(
      'storage_units',
      {
        'label': storage.label,
        'total_bytes': storage.totalBytes,
        'free_bytes': storage.freeBytes,
      },
      where: 'storage_pk = ?',
      whereArgs: [pk],
    );
    return pk;
  }

  @override
  Future<void> upsertMediaObjects(
    String cameraUid,
    int storageId,
    List<CameraMediaObject> objects,
  ) async {
    final storageRows = await _db.query(
      'storage_units',
      where: 'camera_uid = ? AND storage_id = ?',
      whereArgs: [cameraUid, storageId],
      limit: 1,
    );
    if (storageRows.isEmpty) return;
    final storagePk = storageRows.first['storage_pk'] as int;

    await _db.transaction((txn) async {
      for (final obj in objects) {
        await txn.insert(
          'media_formats',
          {
            'format_code': obj.formatCode,
            'format_name': obj.formatName,
            'extension': obj.extension,
            'is_raw': obj.isRaw ? 1 : 0,
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );

        final existing = await txn.query(
          'media_objects',
          columns: ['object_pk', 'thumb_path'],
          where: 'storage_pk = ? AND object_handle = ?',
          whereArgs: [storagePk, obj.handle],
          limit: 1,
        );
        if (existing.isEmpty) {
          await txn.insert('media_objects', {
            'storage_pk': storagePk,
            'object_handle': obj.handle,
            'format_code': obj.formatCode,
            'filename': obj.filename,
            'file_size': obj.fileSize,
            'width': obj.width,
            'height': obj.height,
            'captured_at': obj.capturedAt?.millisecondsSinceEpoch,
          });
        } else {
          await txn.update(
            'media_objects',
            {
              'format_code': obj.formatCode,
              'filename': obj.filename,
              'file_size': obj.fileSize,
              'width': obj.width,
              'height': obj.height,
              'captured_at': obj.capturedAt?.millisecondsSinceEpoch,
            },
            where: 'object_pk = ?',
            whereArgs: [existing.first['object_pk']],
          );
        }
      }
    });
  }

  @override
  Future<String?> getCachedThumbPath(
    String cameraUid,
    int storageId,
    int handle,
  ) async {
    final rows = await _db.rawQuery('''
      SELECT m.thumb_path
      FROM media_objects m
      INNER JOIN storage_units s ON s.storage_pk = m.storage_pk
      WHERE s.camera_uid = ? AND s.storage_id = ? AND m.object_handle = ?
      LIMIT 1
    ''', [cameraUid, storageId, handle]);
    if (rows.isEmpty) return null;
    return rows.first['thumb_path'] as String?;
  }

  @override
  Future<void> saveCachedThumbPath(
    String cameraUid,
    int storageId,
    int handle,
    String path,
  ) async {
    await _db.rawUpdate('''
      UPDATE media_objects
      SET thumb_path = ?
      WHERE object_handle = ?
        AND storage_pk IN (
          SELECT storage_pk FROM storage_units WHERE camera_uid = ? AND storage_id = ?
        )
    ''', [path, handle, cameraUid, storageId]);
  }

  @override
  Future<void> deleteMediaObjects(
    String cameraUid,
    int storageId,
    List<int> handles,
  ) async {
    if (handles.isEmpty) return;
    final storageRows = await _db.query(
      'storage_units',
      columns: ['storage_pk'],
      where: 'camera_uid = ? AND storage_id = ?',
      whereArgs: [cameraUid, storageId],
      limit: 1,
    );
    if (storageRows.isEmpty) return;
    final storagePk = storageRows.first['storage_pk'] as int;

    await _db.transaction((txn) async {
      for (final handle in handles) {
        await txn.delete(
          'media_objects',
          where: 'storage_pk = ? AND object_handle = ?',
          whereArgs: [storagePk, handle],
        );
      }
    });
  }
}

class SqliteTransferQueueRepository implements TransferQueueRepository {
  SqliteTransferQueueRepository(this._db);

  final Database _db;

  @override
  Future<int> ensureExportTarget(ExportTargetConfig config) async {
    final typeStr = config.destinationType.name;
    final demosaicStr = config.demosaicAlgorithm.name;
    final formatStr = config.outputFormat.name;
    final renderRawInt = config.renderRaw ? 1 : 0;

    final existing = await _db.query(
      'export_targets',
      where:
          'target_type = ? AND directory_path = ? AND render_raw = ? AND demosaic_mode = ? AND output_format = ?',
      whereArgs: [typeStr, config.directoryPath, renderRawInt, demosaicStr, formatStr],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      return existing.first['target_id'] as int;
    }
    return _db.insert('export_targets', {
      'target_type': typeStr,
      'directory_path': config.directoryPath,
      'render_raw': renderRawInt,
      'demosaic_mode': demosaicStr,
      'output_format': formatStr,
    });
  }

  @override
  Future<TransferJobRecord> createJob({
    required String jobId,
    required String cameraUid,
    required int storageId,
    required int objectHandle,
    required ExportTargetConfig target,
    required int totalBytes,
    required String tempFilePath,
  }) async {
    final targetId = await ensureExportTarget(target);
    final objRows = await _db.rawQuery('''
      SELECT m.object_pk, m.filename, f.is_raw
      FROM media_objects m
      INNER JOIN storage_units s ON s.storage_pk = m.storage_pk
      INNER JOIN media_formats f ON f.format_code = m.format_code
      WHERE s.camera_uid = ? AND s.storage_id = ? AND m.object_handle = ?
      LIMIT 1
    ''', [cameraUid, storageId, objectHandle]);

    if (objRows.isEmpty) {
      throw StateError('Media object not indexed in database: $objectHandle');
    }

    final objectPk = objRows.first['object_pk'] as int;
    final filename = objRows.first['filename'] as String;
    final isRaw = (objRows.first['is_raw'] as int) == 1;
    final now = DateTime.now();
    final nowMs = now.millisecondsSinceEpoch;

    await _db.insert('transfer_jobs', {
      'job_id': jobId,
      'object_pk': objectPk,
      'target_id': targetId,
      'status': TransferJobStatus.pending.name,
      'bytes_transferred': 0,
      'total_bytes': totalBytes,
      'temp_file_path': tempFilePath,
      'created_at': nowMs,
      'updated_at': nowMs,
    });

    return TransferJobRecord(
      jobId: jobId,
      cameraUid: cameraUid,
      storageId: storageId,
      objectHandle: objectHandle,
      filename: filename,
      isRaw: isRaw,
      target: target,
      status: TransferJobStatus.pending,
      bytesTransferred: 0,
      totalBytes: totalBytes,
      tempFilePath: tempFilePath,
      createdAt: now,
      updatedAt: now,
    );
  }

  @override
  Future<void> updateJobProgress({
    required String jobId,
    required TransferJobStatus status,
    required int bytesTransferred,
    String? finalFilePath,
    String? errorMessage,
  }) async {
    await _db.update(
      'transfer_jobs',
      {
        'status': status.name,
        'bytes_transferred': bytesTransferred,
        'final_file_path': finalFilePath,
        'error_message': errorMessage,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'job_id = ?',
      whereArgs: [jobId],
    );
  }

  @override
  Future<void> pauseActiveJobsOnDisconnect() async {
    await _db.update(
      'transfer_jobs',
      {
        'status': TransferJobStatus.paused.name,
        'error_message': '连接中断，等待恢复',
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'status IN (?, ?)',
      whereArgs: [
        TransferJobStatus.downloading.name,
        TransferJobStatus.pending.name,
      ],
    );
  }

  static const _selectJobsSql = '''
    SELECT
      j.job_id,
      j.status,
      j.bytes_transferred,
      j.total_bytes,
      j.temp_file_path,
      j.final_file_path,
      j.error_message,
      j.created_at,
      j.updated_at,
      m.object_handle,
      m.filename,
      f.is_raw,
      s.storage_id,
      s.camera_uid,
      t.target_id,
      t.target_type,
      t.directory_path,
      t.render_raw,
      t.demosaic_mode,
      t.output_format
    FROM transfer_jobs j
    INNER JOIN media_objects m ON m.object_pk = j.object_pk
    INNER JOIN storage_units s ON s.storage_pk = m.storage_pk
    INNER JOIN media_formats f ON f.format_code = m.format_code
    INNER JOIN export_targets t ON t.target_id = j.target_id
  ''';

  @override
  Future<List<TransferJobRecord>> listAllJobs() async {
    final rows = await _db.rawQuery('$_selectJobsSql ORDER BY j.created_at DESC');
    return rows.map(_rowToJob).toList();
  }

  @override
  Future<List<TransferJobRecord>> listResumableJobsForCamera(String cameraUid) async {
    final rows = await _db.rawQuery('''
      $_selectJobsSql
      WHERE s.camera_uid = ? AND j.status IN (?, ?, ?)
      ORDER BY j.created_at ASC
    ''', [
      cameraUid,
      TransferJobStatus.paused.name,
      TransferJobStatus.pending.name,
      TransferJobStatus.downloading.name,
    ]);
    return rows.map(_rowToJob).toList();
  }

  TransferJobRecord _rowToJob(Map<String, Object?> row) {
    final targetType = ExportDestinationType.values.firstWhere(
      (e) => e.name == row['target_type'],
      orElse: () => ExportDestinationType.systemGallery,
    );
    final demosaic = DemosaicAlgorithm.values.firstWhere(
      (e) => e.name == row['demosaic_mode'],
      orElse: () => DemosaicAlgorithm.malvarHeCutler,
    );
    final outFmt = RawOutputFormat.values.firstWhere(
      (e) => e.name == row['output_format'],
      orElse: () => RawOutputFormat.jpeg,
    );
    final status = TransferJobStatus.values.firstWhere(
      (e) => e.name == row['status'],
      orElse: () => TransferJobStatus.pending,
    );

    return TransferJobRecord(
      jobId: row['job_id'] as String,
      cameraUid: row['camera_uid'] as String,
      storageId: row['storage_id'] as int,
      objectHandle: row['object_handle'] as int,
      filename: row['filename'] as String,
      isRaw: (row['is_raw'] as int) == 1,
      target: ExportTargetConfig(
        targetId: row['target_id'] as int,
        destinationType: targetType,
        directoryPath: (row['directory_path'] as String?) ?? '',
        renderRaw: (row['render_raw'] as int) == 1,
        demosaicAlgorithm: demosaic,
        outputFormat: outFmt,
      ),
      status: status,
      bytesTransferred: row['bytes_transferred'] as int,
      totalBytes: row['total_bytes'] as int,
      tempFilePath: row['temp_file_path'] as String,
      finalFilePath: row['final_file_path'] as String?,
      errorMessage: row['error_message'] as String?,
      createdAt: DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(row['updated_at'] as int),
    );
  }

  @override
  Future<void> deleteCompletedJobs() async {
    await _db.delete(
      'transfer_jobs',
      where: 'status IN (?, ?)',
      whereArgs: [TransferJobStatus.completed.name, TransferJobStatus.cancelled.name],
    );
  }

  @override
  Future<void> deleteJob(String jobId) async {
    await _db.delete('transfer_jobs', where: 'job_id = ?', whereArgs: [jobId]);
  }
}

class SqliteShutterPresetRepository implements ShutterPresetRepository {
  SqliteShutterPresetRepository(this._db);

  final Database _db;

  @override
  Future<List<ShutterPresetConfig>> listPresets() async {
    final rows = await _db.query('shutter_presets', orderBy: 'preset_id ASC');
    return rows.map((row) {
      final mode = ShutterTriggerMode.values.firstWhere(
        (m) => m.name == row['mode'],
        orElse: () => ShutterTriggerMode.single,
      );
      return ShutterPresetConfig(
        presetId: row['preset_id'] as int,
        name: row['preset_name'] as String,
        mode: mode,
        delaySeconds: row['delay_seconds'] as int,
        intervalSeconds: row['interval_seconds'] as int,
        shotCount: row['shot_count'] as int,
      );
    }).toList();
  }

  @override
  Future<ShutterPresetConfig> savePreset(ShutterPresetConfig preset) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final data = {
      'preset_name': preset.name,
      'mode': preset.mode.name,
      'delay_seconds': preset.delaySeconds,
      'interval_seconds': preset.intervalSeconds,
      'shot_count': preset.shotCount,
      'updated_at': now,
    };
    if (preset.presetId != null) {
      await _db.update(
        'shutter_presets',
        data,
        where: 'preset_id = ?',
        whereArgs: [preset.presetId],
      );
      return preset;
    }
    final id = await _db.insert(
      'shutter_presets',
      data,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return ShutterPresetConfig(
      presetId: id,
      name: preset.name,
      mode: preset.mode,
      delaySeconds: preset.delaySeconds,
      intervalSeconds: preset.intervalSeconds,
      shotCount: preset.shotCount,
    );
  }

  @override
  Future<void> deletePreset(int presetId) async {
    await _db.delete(
      'shutter_presets',
      where: 'preset_id = ?',
      whereArgs: [presetId],
    );
  }
}

class SqlitePreferencesRepository implements PreferencesRepository {
  SqlitePreferencesRepository(this._db);

  final Database _db;

  @override
  Future<String?> getString(String key) async {
    final rows = await _db.query(
      'app_preferences',
      where: 'pref_key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['pref_value'] as String?;
  }

  @override
  Future<void> setString(String key, String value) async {
    await _db.insert(
      'app_preferences',
      {'pref_key': key, 'pref_value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }
}
