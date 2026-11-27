import 'dart:async';
import 'dart:io';

import 'package:camera_protocol/camera_protocol.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../domain/models/app_models.dart';
import '../../domain/repositories/camera_repositories.dart';
import 'export_storage_service.dart';

/// Sequential resumable transfer queue persisted in 3NF SQLite.
class TransferManager extends ChangeNotifier {
  TransferManager({
    required this.queueRepo,
    required this.exportStorage,
  });

  final TransferQueueRepository queueRepo;
  final ExportStorageService exportStorage;

  CameraSession? _session;
  List<TransferJobRecord> _jobs = const [];
  bool _isProcessing = false;
  final Set<String> _cancelledIds = {};

  List<TransferJobRecord> get jobs => _jobs;
  bool get isProcessing => _isProcessing;

  int get activeCount => _jobs
      .where((j) =>
          j.status == TransferJobStatus.pending ||
          j.status == TransferJobStatus.downloading ||
          j.status == TransferJobStatus.processing)
      .length;

  int get pausedCount =>
      _jobs.where((j) => j.status == TransferJobStatus.paused).length;

  Future<void> loadJobs() async {
    _jobs = await queueRepo.listAllJobs();
    notifyListeners();
  }

  Future<void> attachSession(CameraSession session) async {
    _session = session;
    await loadJobs();
    await resumePausedJobs();
  }

  Future<void> onSessionDisconnected() async {
    _session = null;
    await queueRepo.pauseActiveJobsOnDisconnect();
    await loadJobs();
  }

  Future<void> enqueueObjects({
    required String cameraUid,
    required List<CameraMediaObject> objects,
    required ExportTargetConfig target,
  }) async {
    final tempRoot = await _transfersTempDir();
    final now = DateTime.now().microsecondsSinceEpoch;

    for (var i = 0; i < objects.length; i++) {
      final obj = objects[i];
      final jobId = 'job_${now}_${obj.handle}_$i';
      final partPath = p.join(tempRoot.path, '$jobId.part');
      await queueRepo.createJob(
        jobId: jobId,
        cameraUid: cameraUid,
        storageId: obj.storageId,
        objectHandle: obj.handle,
        target: target,
        totalBytes: obj.fileSize,
        tempFilePath: partPath,
      );
    }

    await loadJobs();
    unawaited(_processQueue());
  }

  Future<void> resumePausedJobs() async {
    final session = _session;
    if (session == null) return;
    final resumable =
        await queueRepo.listResumableJobsForCamera(session.identity.uid);
    if (resumable.isNotEmpty) {
      unawaited(_processQueue());
    }
  }

  Future<void> pauseJob(String jobId) async {
    _cancelledIds.add(jobId);
    final idx = _jobs.indexWhere((j) => j.jobId == jobId);
    if (idx >= 0) {
      await queueRepo.updateJobProgress(
        jobId: jobId,
        status: TransferJobStatus.paused,
        bytesTransferred: _jobs[idx].bytesTransferred,
      );
      await loadJobs();
    }
  }

  Future<void> resumeJob(String jobId) async {
    _cancelledIds.remove(jobId);
    final idx = _jobs.indexWhere((j) => j.jobId == jobId);
    if (idx >= 0) {
      await queueRepo.updateJobProgress(
        jobId: jobId,
        status: TransferJobStatus.pending,
        bytesTransferred: _jobs[idx].bytesTransferred,
      );
      await loadJobs();
      unawaited(_processQueue());
    }
  }

  Future<void> removeJob(String jobId) async {
    _cancelledIds.add(jobId);
    final idx = _jobs.indexWhere((j) => j.jobId == jobId);
    if (idx >= 0) {
      final partFile = File(_jobs[idx].tempFilePath);
      if (await partFile.exists()) {
        try {
          await partFile.delete();
        } catch (_) {}
      }
    }
    await queueRepo.deleteJob(jobId);
    await loadJobs();
  }

  Future<void> clearCompleted() async {
    await queueRepo.deleteCompletedJobs();
    await loadJobs();
  }

  Future<void> _processQueue() async {
    if (_isProcessing) return;
    final session = _session;
    if (session == null) return;

    _isProcessing = true;
    notifyListeners();

    try {
      while (_session != null) {
        final pending = await queueRepo.listResumableJobsForCamera(
          _session!.identity.uid,
        );
        // Only run jobs marked pending (paused jobs wait for explicit resume or reconnect)
        final nextList = pending
            .where((j) => j.status == TransferJobStatus.pending)
            .toList();
        if (nextList.isEmpty) {
          // On fresh attach, resume paused jobs automatically as well
          final pausedAuto = pending
              .where((j) =>
                  j.status == TransferJobStatus.paused &&
                  !_cancelledIds.contains(j.jobId))
              .toList();
          if (pausedAuto.isEmpty) break;
          await _executeSingleJob(_session!, pausedAuto.first);
        } else {
          await _executeSingleJob(_session!, nextList.first);
        }
      }
    } finally {
      _isProcessing = false;
      notifyListeners();
    }
  }

  Future<void> _executeSingleJob(
    CameraSession session,
    TransferJobRecord job,
  ) async {
    final partFile = File(job.tempFilePath);
    await partFile.parent.create(recursive: true);

    var existingBytes = 0;
    if (await partFile.exists()) {
      existingBytes = await partFile.length();
    }
    if (existingBytes > job.totalBytes && job.totalBytes > 0) {
      await partFile.delete();
      existingBytes = 0;
    }

    await queueRepo.updateJobProgress(
      jobId: job.jobId,
      status: TransferJobStatus.downloading,
      bytesTransferred: existingBytes,
    );
    await loadJobs();

    RandomAccessFile? raf;
    var currentOffset = existingBytes;
    var lastDbPersistBytes = existingBytes;

    try {
      raf = await partFile.open(mode: FileMode.writeOnlyAppend);

      await session.downloadObject(
        objectHandle: job.objectHandle,
        totalBytes: job.totalBytes,
        offset: existingBytes,
        isCancelled: () => _cancelledIds.contains(job.jobId),
        onChunk: (chunk, newOffset) async {
          await raf!.writeFrom(chunk);
          currentOffset = newOffset;

          // Update in-memory list smoothly and persist checkpoint every 256 KB
          _updateInMemoryProgress(job.jobId, currentOffset);
          if (currentOffset - lastDbPersistBytes >= 262144 ||
              currentOffset >= job.totalBytes) {
            lastDbPersistBytes = currentOffset;
            await raf.flush();
            await queueRepo.updateJobProgress(
              jobId: job.jobId,
              status: TransferJobStatus.downloading,
              bytesTransferred: currentOffset,
            );
          }
        },
      );

      await raf.flush();
      await raf.close();
      raf = null;

      await queueRepo.updateJobProgress(
        jobId: job.jobId,
        status: TransferJobStatus.processing,
        bytesTransferred: currentOffset,
      );
      await loadJobs();

      final savedPath = await exportStorage.finalizeDownloadedFile(
        downloadedTempFile: partFile,
        originalFilename: job.filename,
        isRaw: job.isRaw,
        target: job.target,
      );

      if (await partFile.exists()) {
        try {
          await partFile.delete();
        } catch (_) {}
      }

      await queueRepo.updateJobProgress(
        jobId: job.jobId,
        status: TransferJobStatus.completed,
        bytesTransferred: job.totalBytes > 0 ? job.totalBytes : currentOffset,
        finalFilePath: savedPath,
      );
    } on TransferInterruptedException catch (e) {
      await raf?.flush();
      await raf?.close();
      await queueRepo.updateJobProgress(
        jobId: job.jobId,
        status: TransferJobStatus.paused,
        bytesTransferred: e.bytesTransferred,
        errorMessage: e.message,
      );
    } catch (e) {
      await raf?.flush();
      await raf?.close();
      await queueRepo.updateJobProgress(
        jobId: job.jobId,
        status: TransferJobStatus.failed,
        bytesTransferred: currentOffset,
        errorMessage: e.toString(),
      );
    } finally {
      await loadJobs();
    }
  }

  void _updateInMemoryProgress(String jobId, int bytes) {
    final idx = _jobs.indexWhere((j) => j.jobId == jobId);
    if (idx < 0) return;
    final old = _jobs[idx];
    final updated = List<TransferJobRecord>.from(_jobs);
    updated[idx] = TransferJobRecord(
      jobId: old.jobId,
      cameraUid: old.cameraUid,
      storageId: old.storageId,
      objectHandle: old.objectHandle,
      filename: old.filename,
      isRaw: old.isRaw,
      target: old.target,
      status: TransferJobStatus.downloading,
      bytesTransferred: bytes,
      totalBytes: old.totalBytes,
      tempFilePath: old.tempFilePath,
      finalFilePath: old.finalFilePath,
      errorMessage: null,
      createdAt: old.createdAt,
      updatedAt: DateTime.now(),
    );
    _jobs = updated;
    notifyListeners();
  }

  Future<Directory> _transfersTempDir() async {
    final dir = await getTemporaryDirectory();
    final sub = Directory(p.join(dir.path, 'utopia_nikon_transfers'));
    await sub.create(recursive: true);
    return sub;
  }
}
