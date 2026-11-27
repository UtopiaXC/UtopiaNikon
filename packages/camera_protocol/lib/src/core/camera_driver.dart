import 'dart:typed_data';

import 'camera_models.dart';

/// Feature flags exposed by an active camera driver/session.
class CameraCapabilities {
  const CameraCapabilities({
    this.supportsLiveView = false,
    this.supportsRemoteCapture = false,
    this.supportsTouchAf = false,
    this.supportsPartialTransfer = false,
    this.supportsPropertyControl = false,
    this.supportsIntervalControl = true,
    this.supportsMovieRecording = false,
    this.supportsObjectDelete = false,
  });

  final bool supportsLiveView;
  final bool supportsRemoteCapture;
  final bool supportsTouchAf;
  final bool supportsPartialTransfer;
  final bool supportsPropertyControl;
  final bool supportsIntervalControl;
  final bool supportsMovieRecording;
  final bool supportsObjectDelete;
}

/// Active session contract implemented by every camera vendor driver.
abstract interface class CameraSession {
  Stream<CameraConnectionState> get connectionState;
  Stream<CameraEvent> get events;
  CameraIdentity get identity;
  CameraCapabilities get capabilities;
  CameraEndpoint get endpoint;

  Future<List<CameraStorage>> listStorages();
  Future<List<CameraMediaObject>> listMediaObjects(
    int storageId, {
    int formatCode = 0,
  });
  Future<Uint8List> getThumbnail(int objectHandle);

  /// Streams file bytes starting at [offset]. Throws [TransferInterruptedException]
  /// if connection drops after partial progress so the caller can resume later.
  Future<void> downloadObject({
    required int objectHandle,
    required int totalBytes,
    int offset = 0,
    int chunkSize = 262144,
    required Future<void> Function(Uint8List chunk, int newOffset) onChunk,
    bool Function()? isCancelled,
  });

  /// Deletes an object stored on camera media (e.g. PTP DeleteObject 0x100B).
  Future<void> deleteObject(int objectHandle);

  Future<CameraPropertyValue?> getProperty(CameraPropertyId id);
  Future<Map<CameraPropertyId, CameraPropertyValue>> getAllProperties();
  Future<void> setProperty(CameraPropertyId id, Object rawCode);

  Future<void> startLiveView();
  Future<LiveViewFrame?> getLiveViewFrame();
  Future<void> stopLiveView();

  Future<void> triggerAutofocus({double? normalizedX, double? normalizedY});
  Future<void> cancelAutofocus();

  /// Captures a still frame. Returns newly created object handle if reported by camera.
  Future<int?> captureStill({bool saveToCard = true});

  Future<void> setLiveViewMode({required bool movieMode});
  Future<void> startVideoRecording();
  Future<void> stopVideoRecording();

  Future<bool> ping();
  Future<void> disconnect();
}

/// Strategy interface for vendor-specific camera protocol drivers.
abstract interface class CameraProtocolDriver {
  String get driverKey;
  String get displayName;
  CameraVendor get vendor;

  Future<CameraProbeResult?> probe(
    CameraEndpoint endpoint, {
    Duration timeout = const Duration(milliseconds: 1200),
  });

  Future<CameraSession> connect(
    CameraEndpoint endpoint, {
    String clientName = 'UtopiaNikon',
    Uint8List? clientGuid,
    Duration timeout = const Duration(seconds: 5),
  });
}

/// Registry & Factory for discovering and instantiating camera protocol drivers.
class CameraDriverRegistry {
  CameraDriverRegistry({List<CameraProtocolDriver>? drivers}) {
    if (drivers != null) {
      for (final driver in drivers) {
        register(driver);
      }
    }
  }

  final Map<String, CameraProtocolDriver> _drivers = {};

  void register(CameraProtocolDriver driver) {
    _drivers[driver.driverKey] = driver;
  }

  CameraProtocolDriver? driverFor(String driverKey) => _drivers[driverKey];

  List<CameraProtocolDriver> get registeredDrivers =>
      List.unmodifiable(_drivers.values);

  /// Probes all candidate endpoints across registered drivers and returns the first match.
  Future<CameraProbeResult?> probeFirstMatch(
    List<CameraEndpoint> endpoints, {
    Duration timeout = const Duration(milliseconds: 1200),
  }) async {
    for (final endpoint in endpoints) {
      final explicitDriver = _drivers[endpoint.driverKey];
      final candidates = explicitDriver != null
          ? <CameraProtocolDriver>[
              explicitDriver,
              ..._drivers.values.where((d) => d.driverKey != explicitDriver.driverKey),
            ]
          : _drivers.values.toList();

      for (final driver in candidates) {
        final result = await driver.probe(endpoint, timeout: timeout);
        if (result != null) {
          return result;
        }
      }
    }
    return null;
  }
}
