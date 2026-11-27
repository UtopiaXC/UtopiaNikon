import 'package:camera_protocol/camera_protocol.dart';

import '../models/app_models.dart';

abstract interface class CameraCatalogRepository {
  Future<void> upsertConnectedCamera(CameraIdentity identity, CameraEndpoint endpoint);
  Future<int> upsertStorageUnit(String cameraUid, CameraStorage storage);
  Future<void> upsertMediaObjects(
    String cameraUid,
    int storageId,
    List<CameraMediaObject> objects,
  );
  Future<String?> getCachedThumbPath(String cameraUid, int storageId, int handle);
  Future<void> saveCachedThumbPath(
    String cameraUid,
    int storageId,
    int handle,
    String path,
  );
  Future<void> deleteMediaObjects(
    String cameraUid,
    int storageId,
    List<int> handles,
  );
}

abstract interface class TransferQueueRepository {
  Future<int> ensureExportTarget(ExportTargetConfig config);
  Future<TransferJobRecord> createJob({
    required String jobId,
    required String cameraUid,
    required int storageId,
    required int objectHandle,
    required ExportTargetConfig target,
    required int totalBytes,
    required String tempFilePath,
  });
  Future<void> updateJobProgress({
    required String jobId,
    required TransferJobStatus status,
    required int bytesTransferred,
    String? finalFilePath,
    String? errorMessage,
  });
  Future<void> pauseActiveJobsOnDisconnect();
  Future<List<TransferJobRecord>> listAllJobs();
  Future<List<TransferJobRecord>> listResumableJobsForCamera(String cameraUid);
  Future<void> deleteCompletedJobs();
  Future<void> deleteJob(String jobId);
}

abstract interface class ShutterPresetRepository {
  Future<List<ShutterPresetConfig>> listPresets();
  Future<ShutterPresetConfig> savePreset(ShutterPresetConfig preset);
  Future<void> deletePreset(int presetId);
}

abstract interface class PreferencesRepository {
  Future<String?> getString(String key);
  Future<void> setString(String key, String value);
}
