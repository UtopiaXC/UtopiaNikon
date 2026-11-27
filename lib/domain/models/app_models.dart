import 'dart:io';

import 'package:raw_processor/raw_processor.dart';

/// Classification of local OS network interfaces for multi-NIC disambiguation.
enum InterfaceKind {
  wireless,
  wired,
  virtual,
  other,
}

/// Discovered local network interface with probe targets.
class NetworkInterfaceSummary {
  const NetworkInterfaceSummary({
    required this.name,
    required this.localAddress,
    required this.kind,
    required this.candidateHosts,
  });

  final String name;
  final InternetAddress localAddress;
  final InterfaceKind kind;
  final List<String> candidateHosts;

  String get displayLabel => '$name (${localAddress.address})';
}

/// Destination type for exported camera photos.
enum ExportDestinationType {
  systemGallery,
  customFolder,
}

/// Target configuration stored normalized in `export_targets`.
class ExportTargetConfig {
  const ExportTargetConfig({
    this.targetId,
    required this.destinationType,
    this.directoryPath = '',
    this.renderRaw = false,
    this.demosaicAlgorithm = DemosaicAlgorithm.malvarHeCutler,
    this.outputFormat = RawOutputFormat.jpeg,
    this.whiteBalance = WhiteBalancePreset.asShot,
    this.exposureEv = 0.0,
  });

  final int? targetId;
  final ExportDestinationType destinationType;
  final String directoryPath;
  final bool renderRaw;
  final DemosaicAlgorithm demosaicAlgorithm;
  final RawOutputFormat outputFormat;
  final WhiteBalancePreset whiteBalance;
  final double exposureEv;
}

/// Lifecycle state for resumable transfer jobs.
enum TransferJobStatus {
  pending,
  downloading,
  processing,
  paused,
  completed,
  failed,
  cancelled,
}

/// Persisted transfer job enriched via normalized joins.
class TransferJobRecord {
  const TransferJobRecord({
    required this.jobId,
    required this.cameraUid,
    required this.storageId,
    required this.objectHandle,
    required this.filename,
    required this.isRaw,
    required this.target,
    required this.status,
    required this.bytesTransferred,
    required this.totalBytes,
    required this.tempFilePath,
    this.finalFilePath,
    this.errorMessage,
    required this.createdAt,
    required this.updatedAt,
  });

  final String jobId;
  final String cameraUid;
  final int storageId;
  final int objectHandle;
  final String filename;
  final bool isRaw;
  final ExportTargetConfig target;
  final TransferJobStatus status;
  final int bytesTransferred;
  final int totalBytes;
  final String tempFilePath;
  final String? finalFilePath;
  final String? errorMessage;
  final DateTime createdAt;
  final DateTime updatedAt;

  double get progress =>
      totalBytes <= 0 ? 0.0 : (bytesTransferred / totalBytes).clamp(0.0, 1.0);

  bool get isResumable =>
      status == TransferJobStatus.paused ||
      status == TransferJobStatus.failed ||
      status == TransferJobStatus.pending;
}

/// Shutter release operation modes.
enum ShutterTriggerMode {
  single,
  delayed,
  interval,
  burst,
  video,
}

/// Saved or active shutter preset configuration.
class ShutterPresetConfig {
  const ShutterPresetConfig({
    this.presetId,
    required this.name,
    required this.mode,
    this.delaySeconds = 0,
    this.intervalSeconds = 5,
    this.shotCount = 1,
  });

  final int? presetId;
  final String name;
  final ShutterTriggerMode mode;
  final int delaySeconds;
  final int intervalSeconds;
  final int shotCount;
}
