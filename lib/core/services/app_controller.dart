import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:camera_protocol/camera_protocol.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:raw_processor/raw_processor.dart';

import '../../domain/models/app_models.dart';
import '../../domain/repositories/camera_repositories.dart';
import '../network/wifi_discovery_service.dart';
import 'export_storage_service.dart';
import 'shutter_controller.dart';
import 'transfer_manager.dart';

enum MediaFilterType {
  all,
  jpegOnly,
  rawOnly,
}

/// Top-level application state coordinator bridging protocol, 3NF storage,
/// multi-NIC WiFi polling, LiveView, Gallery, Transfer queue, and Shutter control.
class AppController extends ChangeNotifier {
  AppController({
    required this.registry,
    required this.wifiDiscovery,
    required this.catalogRepo,
    required this.presetRepo,
    required this.prefsRepo,
    required this.transferManager,
    required this.shutterController,
    required this.exportStorage,
  });

  final CameraDriverRegistry registry;
  final WifiDiscoveryService wifiDiscovery;
  final CameraCatalogRepository catalogRepo;
  final ShutterPresetRepository presetRepo;
  final PreferencesRepository prefsRepo;
  final TransferManager transferManager;
  final ShutterController shutterController;
  final ExportStorageService exportStorage;

  // Connection & Network state
  CameraConnectionState _connectionState = CameraConnectionState.disconnected;
  List<NetworkInterfaceSummary> _interfaces = const [];
  CameraProbeResult? _lastProbe;
  CameraSession? _session;
  String _customHost = '192.168.1.1';
  int _customPort = 15740;
  Uint8List? _clientGuid;
  String? _connectionError;
  DateTime? _connectCooldownUntil;
  Timer? _pollTimer;
  Timer? _heartbeatTimer;
  bool _pollingInFlight = false;
  bool _disposed = false;

  // Gallery state
  List<CameraStorage> _storages = const [];
  int? _selectedStorageId;
  List<CameraMediaObject> _mediaObjects = const [];
  bool _loadingGallery = false;
  bool _deletingMedia = false;
  MediaFilterType _mediaFilter = MediaFilterType.all;
  final Set<int> _selectedHandles = {};
  final Map<int, Uint8List> _thumbMemoryCache = {};
  final Set<int> _loadingThumbs = {};

  // LiveView state
  bool _liveViewActive = false;
  LiveViewFrame? _latestFrame;
  bool _liveViewBusy = false;
  int _liveViewFps = 0;
  int _fpsCounter = 0;
  DateTime _fpsWindowStart = DateTime.now();
  bool _showGridOverlay = true;
  bool _liveViewMovieMode = false;
  bool _isRecordingVideo = false;
  int _videoElapsedSeconds = 0;
  Timer? _videoRecTimer;
  bool _hasBatteryGrip = false;
  String? _liveViewError;
  (double, double)? _targetAfPoint;
  bool _afFocusing = false;
  bool _afFailed = false;
  String? _afStatusMessage;

  // Camera properties & presets
  Map<CameraPropertyId, CameraPropertyValue> _properties = {};
  List<ShutterPresetConfig> _shutterPresets = [];

  // Default export settings
  ExportDestinationType _exportDestination = ExportDestinationType.systemGallery;
  String _customExportDir = '';
  bool _renderRawOnExport = true;
  DemosaicAlgorithm _demosaicAlgorithm = DemosaicAlgorithm.malvarHeCutler;
  RawOutputFormat _rawOutputFormat = RawOutputFormat.jpeg;
  WhiteBalancePreset _rawWhiteBalance = WhiteBalancePreset.asShot;

  StreamSubscription<CameraEvent>? _sessionEvtSub;
  StreamSubscription<CameraConnectionState>? _sessionStateSub;

  // Getters
  CameraConnectionState get connectionState => _connectionState;
  bool get isConnected =>
      _connectionState == CameraConnectionState.connected && _session != null;
  List<NetworkInterfaceSummary> get interfaces => _interfaces;
  CameraProbeResult? get lastProbe => _lastProbe;
  CameraSession? get session => _session;
  String get customHost => _customHost;
  int get customPort => _customPort;
  String? get connectionError => _connectionError;

  List<CameraStorage> get storages => _storages;
  int? get selectedStorageId => _selectedStorageId;
  List<CameraMediaObject> get mediaObjects {
    return switch (_mediaFilter) {
      MediaFilterType.all => _mediaObjects,
      MediaFilterType.jpegOnly =>
        _mediaObjects.where((m) => !m.isRaw).toList(),
      MediaFilterType.rawOnly => _mediaObjects.where((m) => m.isRaw).toList(),
    };
  }

  List<CameraMediaObject> get allMediaObjects => _mediaObjects;
  bool get loadingGallery => _loadingGallery;
  bool get deletingMedia => _deletingMedia;
  bool get canDeleteFromCamera =>
      _session?.capabilities.supportsObjectDelete ?? false;
  MediaFilterType get mediaFilter => _mediaFilter;
  Set<int> get selectedHandles => _selectedHandles;

  bool get liveViewActive => _liveViewActive;
  LiveViewFrame? get latestFrame => _latestFrame;
  int get liveViewFps => _liveViewFps;
  bool get showGridOverlay => _showGridOverlay;
  bool get liveViewMovieMode => _liveViewMovieMode;
  bool get isRecordingVideo => _isRecordingVideo;
  int get videoElapsedSeconds => _videoElapsedSeconds;
  bool get hasBatteryGrip => _hasBatteryGrip;
  String? get liveViewError => _liveViewError;
  (double, double)? get targetAfPoint => _targetAfPoint;
  bool get afFocusing => _afFocusing;
  bool get afFailed => _afFailed;
  String? get afStatusMessage => _afStatusMessage;

  Map<CameraPropertyId, CameraPropertyValue> get properties => _properties;
  List<ShutterPresetConfig> get shutterPresets => _shutterPresets;

  ExportDestinationType get exportDestination => _exportDestination;
  String get customExportDir => _customExportDir;
  bool get renderRawOnExport => _renderRawOnExport;
  DemosaicAlgorithm get demosaicAlgorithm => _demosaicAlgorithm;
  RawOutputFormat get rawOutputFormat => _rawOutputFormat;
  WhiteBalancePreset get rawWhiteBalance => _rawWhiteBalance;

  ExportTargetConfig get currentExportTarget => ExportTargetConfig(
        destinationType: _exportDestination,
        directoryPath: _customExportDir,
        renderRaw: _renderRawOnExport,
        demosaicAlgorithm: _demosaicAlgorithm,
        outputFormat: _rawOutputFormat,
        whiteBalance: _rawWhiteBalance,
      );

  Future<void> initialize() async {
    _customHost = (await prefsRepo.getString('custom_host')) ?? '192.168.1.1';
    final portStr = await prefsRepo.getString('custom_port');
    _customPort = int.tryParse(portStr ?? '') ?? 15740;
    _hasBatteryGrip = (await prefsRepo.getString('has_battery_grip')) == '1';
    _clientGuid = await _loadOrCreateClientGuid();
    _customExportDir = (await prefsRepo.getString('custom_export_dir')) ?? '';
    final destStr = await prefsRepo.getString('export_destination');
    if (destStr == ExportDestinationType.customFolder.name &&
        _customExportDir.isNotEmpty) {
      _exportDestination = ExportDestinationType.customFolder;
    }

    _shutterPresets = await presetRepo.listPresets();
    await transferManager.loadJobs();
    startConnectionPolling();
  }

  void startConnectionPolling() {
    _pollTimer?.cancel();
    unawaited(_probeAndConnectCycle());
    _pollTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _probeAndConnectCycle(),
    );
  }

  Future<void> _probeAndConnectCycle() async {
    if (_disposed || _pollingInFlight || isConnected) return;
    if (_connectCooldownUntil != null &&
        DateTime.now().isBefore(_connectCooldownUntil!)) {
      return;
    }
    _pollingInFlight = true;
    if (_connectionState == CameraConnectionState.disconnected) {
      _connectionState = CameraConnectionState.probing;
      notifyListeners();
    }

    try {
      final snapshot = await wifiDiscovery.probeForCamera(
        customHost: _customHost,
        customPort: _customPort,
      );
      _interfaces = snapshot.interfaces;
      _lastProbe = snapshot.match;

      if (snapshot.match != null) {
        // Give embedded Wi-Fi modules (e.g. Nikon WU2) a brief moment to clean up
        // the probe socket before opening the Command + Event channels.
        await Future<void>.delayed(const Duration(milliseconds: 220));
        await _connectToProbe(snapshot.match!);
      } else {
        _connectionState = CameraConnectionState.disconnected;
        notifyListeners();
      }
    } catch (e) {
      _connectionError = e.toString();
      _connectionState = CameraConnectionState.disconnected;
      notifyListeners();
    } finally {
      _pollingInFlight = false;
    }
  }

  Future<void> _connectToProbe(CameraProbeResult probe) async {
    final driver = registry.driverFor(probe.driverKey);
    if (driver == null) return;

    _connectionState = CameraConnectionState.connecting;
    _connectionError = null;
    notifyListeners();

    try {
      final session = await driver.connect(
        probe.endpoint,
        clientGuid: _clientGuid,
      );
      _session = session;
      _connectionState = CameraConnectionState.connected;
      _connectCooldownUntil = null;
      _pollTimer?.cancel();

      await catalogRepo.upsertConnectedCamera(session.identity, probe.endpoint);
      shutterController.attachSession(session);
      await transferManager.attachSession(session);

      _listenSession(session);
      _startHeartbeat();
      notifyListeners();

      await Future.wait([
        refreshStoragesAndGallery(),
        refreshProperties(),
      ]);
    } catch (e) {
      _connectionError = e.toString();
      _connectionState = CameraConnectionState.disconnected;
      _connectCooldownUntil = DateTime.now().add(const Duration(seconds: 1));
      notifyListeners();
    }
  }

  Future<Uint8List> _loadOrCreateClientGuid() async {
    final existing = await prefsRepo.getString('client_guid_hex');
    if (existing != null && existing.length == 32) {
      final bytes = Uint8List(16);
      var valid = true;
      for (var i = 0; i < 16; i++) {
        final v = int.tryParse(existing.substring(i * 2, i * 2 + 2), radix: 16);
        if (v == null) {
          valid = false;
          break;
        }
        bytes[i] = v;
      }
      if (valid) return bytes;
    }
    final rng = Random.secure();
    final created = Uint8List.fromList(List.generate(16, (_) => rng.nextInt(256)));
    final hex = created.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    await prefsRepo.setString('client_guid_hex', hex);
    return created;
  }

  void _listenSession(CameraSession session) {
    _sessionEvtSub?.cancel();
    _sessionStateSub?.cancel();

    _sessionStateSub = session.connectionState.listen((state) {
      if (state == CameraConnectionState.disconnected) {
        unawaited(_handleConnectionLost('与相机断开连接'));
      }
    });

    _sessionEvtSub = session.events.listen((event) {
      switch (event) {
        case PropertyChangedEvent():
          _properties[event.propertyId] = event.value;
          notifyListeners();
        case ObjectAddedEvent():
          unawaited(refreshMediaObjects());
        case CaptureCompletedEvent():
          unawaited(refreshMediaObjects());
        case DisconnectedEvent():
          unawaited(_handleConnectionLost(event.reason));
        case WarningEvent():
          break;
      }
    });
  }

  void _startHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 6), (_) async {
      final s = _session;
      if (s == null || _liveViewActive) return;
      final ok = await s.ping();
      if (!ok) {
        await _handleConnectionLost('相机响应超时');
      }
    });
  }

  Future<void> _handleConnectionLost(String reason) async {
    if (_session == null &&
        _connectionState == CameraConnectionState.reconnecting) {
      return;
    }
    _heartbeatTimer?.cancel();
    await _sessionEvtSub?.cancel();
    await _sessionStateSub?.cancel();

    final old = _session;
    _session = null;
    _liveViewActive = false;
    _connectionState = CameraConnectionState.reconnecting;
    _connectionError = reason;

    shutterController.attachSession(null);
    await transferManager.onSessionDisconnected();
    notifyListeners();

    try {
      await old?.disconnect();
    } catch (_) {}

    startConnectionPolling();
  }

  Future<void> updateManualHost(String host, int port) async {
    _customHost = host.trim().isEmpty ? '192.168.1.1' : host.trim();
    _customPort = port;
    await prefsRepo.setString('custom_host', _customHost);
    await prefsRepo.setString('custom_port', _customPort.toString());
    notifyListeners();
    unawaited(_probeAndConnectCycle());
  }

  Future<void> disconnectManually() async {
    _heartbeatTimer?.cancel();
    _pollTimer?.cancel();
    await _sessionEvtSub?.cancel();
    await _sessionStateSub?.cancel();
    final old = _session;
    _session = null;
    _liveViewActive = false;
    _connectionState = CameraConnectionState.disconnected;
    shutterController.attachSession(null);
    await transferManager.onSessionDisconnected();
    notifyListeners();
    await old?.disconnect();
    startConnectionPolling();
  }

  // Gallery & Thumbnails
  Future<void> refreshStoragesAndGallery() async {
    final s = _session;
    if (s == null) return;
    _loadingGallery = true;
    notifyListeners();

    try {
      final list = await s.listStorages();
      _storages = list;
      for (final st in list) {
        await catalogRepo.upsertStorageUnit(s.identity.uid, st);
      }
      if (list.isNotEmpty) {
        _selectedStorageId = list.first.storageId;
        await refreshMediaObjects();
      } else {
        _mediaObjects = const [];
      }
    } catch (_) {
      // Keep UI responsive
    } finally {
      _loadingGallery = false;
      notifyListeners();
    }
  }

  Future<void> selectStorage(int storageId) async {
    _selectedStorageId = storageId;
    _selectedHandles.clear();
    notifyListeners();
    await refreshMediaObjects();
  }

  Future<void> refreshMediaObjects() async {
    final s = _session;
    final storageId = _selectedStorageId;
    if (s == null || storageId == null) return;

    _loadingGallery = true;
    notifyListeners();

    try {
      final items = await s.listMediaObjects(storageId);
      _mediaObjects = items;
      await catalogRepo.upsertMediaObjects(s.identity.uid, storageId, items);
    } catch (_) {
      // Ignore transient refresh failure
    } finally {
      _loadingGallery = false;
      notifyListeners();
    }
  }

  void setMediaFilter(MediaFilterType filter) {
    _mediaFilter = filter;
    notifyListeners();
  }

  void toggleSelection(int handle) {
    if (_selectedHandles.contains(handle)) {
      _selectedHandles.remove(handle);
    } else {
      _selectedHandles.add(handle);
    }
    notifyListeners();
  }

  void selectAllVisible() {
    for (final obj in mediaObjects) {
      _selectedHandles.add(obj.handle);
    }
    notifyListeners();
  }

  void clearSelection() {
    _selectedHandles.clear();
    notifyListeners();
  }

  /// Deletes selected or individual media objects from the camera storage card
  /// and synchronizes the local 3NF catalog and thumbnail cache.
  Future<({int deletedCount, List<String> errors})> deleteMediaObjects(
    List<CameraMediaObject> items,
  ) async {
    final s = _session;
    if (s == null || items.isEmpty || _deletingMedia) {
      return (deletedCount: 0, errors: const <String>[]);
    }
    if (!s.capabilities.supportsObjectDelete) {
      return (
        deletedCount: 0,
        errors: const <String>['当前相机协议不支持远程删除照片'],
      );
    }

    _deletingMedia = true;
    notifyListeners();

    final deletedByStorage = <int, List<int>>{};
    final errors = <String>[];

    try {
      if (_liveViewActive) {
        await stopLiveView();
      }
      final cacheDir = await _thumbCacheDir();

      for (final item in items) {
        try {
          await s.deleteObject(item.handle);
          deletedByStorage
              .putIfAbsent(item.storageId, () => <int>[])
              .add(item.handle);
          _selectedHandles.remove(item.handle);
          _thumbMemoryCache.remove(item.handle);
          final cachedThumb = File(
            p.join(cacheDir.path, '${s.identity.uid}_${item.handle}.jpg'),
          );
          if (await cachedThumb.exists()) {
            await cachedThumb.delete();
          }
        } catch (e) {
          errors.add('${item.filename}: $e');
        }
      }

      final allDeleted = deletedByStorage.values.expand((e) => e).toSet();
      if (allDeleted.isNotEmpty) {
        _mediaObjects = _mediaObjects
            .where((m) => !allDeleted.contains(m.handle))
            .toList();
        for (final entry in deletedByStorage.entries) {
          await catalogRepo.deleteMediaObjects(
            s.identity.uid,
            entry.key,
            entry.value,
          );
        }
        try {
          _storages = await s.listStorages();
        } catch (_) {}
      }

      return (deletedCount: allDeleted.length, errors: errors);
    } finally {
      _deletingMedia = false;
      notifyListeners();
    }
  }

  Uint8List? cachedThumbnail(int handle) => _thumbMemoryCache[handle];

  Future<void> ensureThumbnailLoaded(CameraMediaObject obj) async {
    if (_thumbMemoryCache.containsKey(obj.handle) ||
        _loadingThumbs.contains(obj.handle)) {
      return;
    }
    final s = _session;
    if (s == null) return;

    _loadingThumbs.add(obj.handle);
    try {
      final cachedPath = await catalogRepo.getCachedThumbPath(
        s.identity.uid,
        obj.storageId,
        obj.handle,
      );
      if (cachedPath != null) {
        final f = File(cachedPath);
        if (await f.exists()) {
          _thumbMemoryCache[obj.handle] = await f.readAsBytes();
          notifyListeners();
          return;
        }
      }

      final bytes = await s.getThumbnail(obj.handle);
      if (bytes.isNotEmpty) {
        _thumbMemoryCache[obj.handle] = bytes;
        final cacheDir = await _thumbCacheDir();
        final thumbFile = File(p.join(cacheDir.path, '${s.identity.uid}_${obj.handle}.jpg'));
        await thumbFile.writeAsBytes(bytes, flush: true);
        await catalogRepo.saveCachedThumbPath(
          s.identity.uid,
          obj.storageId,
          obj.handle,
          thumbFile.path,
        );
        notifyListeners();
      }
    } catch (_) {
      // Skip thumbnail if unsupported for an object
    } finally {
      _loadingThumbs.remove(obj.handle);
    }
  }

  // Export & RAW rendering settings
  Future<void> setExportConfig({
    ExportDestinationType? destination,
    String? customDir,
    bool? renderRaw,
    DemosaicAlgorithm? demosaicAlgorithm,
    RawOutputFormat? rawOutputFormat,
    WhiteBalancePreset? rawWhiteBalance,
  }) async {
    if (destination != null) {
      _exportDestination = destination;
      await prefsRepo.setString('export_destination', destination.name);
    }
    if (customDir != null) {
      _customExportDir = customDir;
      await prefsRepo.setString('custom_export_dir', customDir);
    }
    if (renderRaw != null) _renderRawOnExport = renderRaw;
    if (demosaicAlgorithm != null) _demosaicAlgorithm = demosaicAlgorithm;
    if (rawOutputFormat != null) _rawOutputFormat = rawOutputFormat;
    if (rawWhiteBalance != null) _rawWhiteBalance = rawWhiteBalance;
    notifyListeners();
  }

  Future<void> exportSingle(
    CameraMediaObject obj, {
    ExportTargetConfig? overrideTarget,
  }) async {
    final s = _session;
    if (s == null) return;
    await transferManager.enqueueObjects(
      cameraUid: s.identity.uid,
      objects: [obj],
      target: overrideTarget ?? currentExportTarget,
    );
  }

  Future<void> exportSelected({ExportTargetConfig? overrideTarget}) async {
    final s = _session;
    if (s == null || _selectedHandles.isEmpty) return;
    final items = _mediaObjects
        .where((m) => _selectedHandles.contains(m.handle))
        .toList();
    if (items.isEmpty) return;
    await transferManager.enqueueObjects(
      cameraUid: s.identity.uid,
      objects: items,
      target: overrideTarget ?? currentExportTarget,
    );
    _selectedHandles.clear();
    notifyListeners();
  }

  /// Downloads a NEF file into temporary memory/cache and runs demosaicing in Isolate for preview.
  Future<RawRenderResult?> previewDemosaicedRaw(
    CameraMediaObject obj, {
    RawRenderOptions? options,
  }) async {
    final s = _session;
    if (s == null) return null;
    final buf = BytesBuilder(copy: false);
    await s.downloadObject(
      objectHandle: obj.handle,
      totalBytes: obj.fileSize,
      onChunk: (chunk, _) async {
        buf.add(chunk);
      },
    );
    return exportStorage.renderPreviewInIsolate(
      buf.toBytes(),
      options: options ??
          RawRenderOptions(
            demosaicAlgorithm: _demosaicAlgorithm,
            whiteBalance: _rawWhiteBalance,
            outputFormat: RawOutputFormat.jpeg,
          ),
    );
  }

  // LiveView & Camera properties
  Future<void> setWorkspaceTab(int index) async {
    if (index == 1) {
      await startLiveView();
      await refreshProperties();
    } else if (_liveViewActive) {
      await stopLiveView();
    }
  }

  Future<void> refreshProperties() async {
    final s = _session;
    if (s == null) return;
    try {
      _properties = await s.getAllProperties();
      notifyListeners();
    } catch (_) {}
  }

  Future<void> setCameraProperty(CameraPropertyId id, Object rawCode) async {
    final s = _session;
    if (s == null) return;
    try {
      await s.setProperty(id, rawCode);
      final updated = await s.getProperty(id);
      if (updated != null) {
        _properties[id] = updated;
        notifyListeners();
      }
    } catch (e) {
      _liveViewError = e.toString();
      notifyListeners();
    }
  }

  /// Sets single-servo + single/normal AF area mode when supported.
  Future<void> setSinglePointAfPreset() async {
    final s = _session;
    if (s == null) return;
    _liveViewError = null;
    try {
      final focusProp = _properties[CameraPropertyId.focusMode];
      if (focusProp != null && !focusProp.isReadOnly) {
        final afSOpt = focusProp.options.where((o) => o.label == 'AF-S').firstOrNull;
        if (afSOpt != null) {
          await setCameraProperty(CameraPropertyId.focusMode, afSOpt.rawCode);
        }
      }
      final lvMode = _properties[CameraPropertyId.liveViewAfMode];
      if (lvMode != null && !lvMode.isReadOnly) {
        final opt = lvMode.options.where((o) => o.label == 'AF-S').firstOrNull;
        if (opt != null) {
          await setCameraProperty(CameraPropertyId.liveViewAfMode, opt.rawCode);
        }
      }
      final lvArea = _properties[CameraPropertyId.liveViewAfArea];
      if (lvArea != null && !lvArea.isReadOnly) {
        final opt = lvArea.options.where((o) => o.label == '标准区域').firstOrNull;
        if (opt != null) {
          await setCameraProperty(CameraPropertyId.liveViewAfArea, opt.rawCode);
        }
      }
      await refreshProperties();
      _afFailed = false;
      _afStatusMessage = '单次单点';
      notifyListeners();
    } catch (e) {
      _liveViewError = e.toString();
      notifyListeners();
    }
  }

  Future<void> toggleLiveView() async {
    if (_liveViewActive) {
      await stopLiveView();
    } else {
      await startLiveView();
    }
  }

  Future<void> startLiveView() async {
    final s = _session;
    if (s == null || _liveViewActive) return;
    _liveViewError = null;
    try {
      await s.startLiveView();
      _liveViewActive = true;
      _fpsCounter = 0;
      _fpsWindowStart = DateTime.now();
      notifyListeners();
      unawaited(_liveViewLoop());
    } catch (e) {
      _liveViewError = e.toString();
      _liveViewActive = false;
      notifyListeners();
    }
  }

  Future<void> stopLiveView() async {
    _liveViewActive = false;
    notifyListeners();
    try {
      await _session?.stopLiveView();
    } catch (_) {}
  }

  Future<void> _liveViewLoop() async {
    while (_liveViewActive && _session != null && !_disposed) {
      if (_liveViewBusy) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        continue;
      }
      _liveViewBusy = true;
      try {
        final frame = await _session!.getLiveViewFrame();
        if (frame != null && _liveViewActive) {
          _latestFrame = frame;
          _fpsCounter++;
          final elapsed = DateTime.now().difference(_fpsWindowStart);
          if (elapsed.inMilliseconds >= 1000) {
            _liveViewFps = (_fpsCounter * 1000 / elapsed.inMilliseconds).round();
            _fpsCounter = 0;
            _fpsWindowStart = DateTime.now();
          }
          notifyListeners();
        }
      } catch (e) {
        _liveViewError = e.toString();
      } finally {
        _liveViewBusy = false;
      }
      await Future<void>.delayed(const Duration(milliseconds: 45));
    }
  }

  Future<void> focusAt(double normalizedX, double normalizedY) async {
    final s = _session;
    if (s == null) return;
    _targetAfPoint = (normalizedX, normalizedY);
    _afFocusing = true;
    _afFailed = false;
    _afStatusMessage = '对焦中';
    _liveViewError = null;
    notifyListeners();

    try {
      await s.triggerAutofocus(
        normalizedX: normalizedX,
        normalizedY: normalizedY,
      );
      _afFocusing = false;
      _afFailed = false;
      _afStatusMessage = '已合焦';
    } on AutofocusFailedException {
      _afFocusing = false;
      _afFailed = true;
      _afStatusMessage = '无法合焦';
    } catch (e) {
      _afFocusing = false;
      _afFailed = true;
      _afStatusMessage = '无法合焦';
      _liveViewError = e.toString();
    }
    notifyListeners();
  }

  Future<void> captureFromLiveView() async {
    final s = _session;
    if (s == null) return;
    _liveViewError = null;
    try {
      await s.captureStill(saveToCard: true);
      unawaited(refreshMediaObjects());
    } on AutofocusFailedException {
      _afFailed = true;
      _afStatusMessage = '无法合焦';
      notifyListeners();
      return;
    } catch (e) {
      _liveViewError = e.toString();
      notifyListeners();
    }
    if (_liveViewActive) {
      // On Nikon DSLRs, shutter release temporarily pauses LiveView; re-engage smoothly.
      await Future<void>.delayed(const Duration(milliseconds: 450));
      try {
        await s.startLiveView();
      } catch (_) {}
    }
  }

  Future<void> toggleBatteryGrip() async {
    _hasBatteryGrip = !_hasBatteryGrip;
    await prefsRepo.setString('has_battery_grip', _hasBatteryGrip ? '1' : '0');
    notifyListeners();
  }

  Future<void> setLiveViewMovieMode(bool movieMode) async {
    final s = _session;
    if (s == null || _isRecordingVideo) return;
    _liveViewError = null;
    _liveViewMovieMode = movieMode;
    notifyListeners();

    final wasActive = _liveViewActive;
    try {
      if (wasActive) {
        await stopLiveView();
      }
      await s.setLiveViewMode(movieMode: movieMode);
      if (wasActive) {
        await startLiveView();
      }
      await refreshProperties();
    } catch (e) {
      _liveViewError = e.toString();
      notifyListeners();
    }
  }

  Future<void> toggleVideoRecording() async {
    final s = _session;
    if (s == null) return;
    _liveViewError = null;
    try {
      if (_isRecordingVideo) {
        _videoRecTimer?.cancel();
        await s.stopVideoRecording();
        _isRecordingVideo = false;
        notifyListeners();
      } else {
        await s.startVideoRecording();
        _liveViewMovieMode = true;
        _isRecordingVideo = true;
        _videoElapsedSeconds = 0;
        _videoRecTimer?.cancel();
        _videoRecTimer = Timer.periodic(const Duration(seconds: 1), (_) {
          _videoElapsedSeconds++;
          notifyListeners();
        });
        notifyListeners();
      }
    } catch (e) {
      _videoRecTimer?.cancel();
      _isRecordingVideo = false;
      _liveViewError = e.toString();
      notifyListeners();
    }
  }

  void toggleGridOverlay() {
    _showGridOverlay = !_showGridOverlay;
    notifyListeners();
  }

  Future<void> saveShutterPreset(ShutterPresetConfig preset) async {
    await presetRepo.savePreset(preset);
    _shutterPresets = await presetRepo.listPresets();
    notifyListeners();
  }

  Future<Directory> _thumbCacheDir() async {
    final dir = await getTemporaryDirectory();
    final sub = Directory(p.join(dir.path, 'utopia_nikon_thumbs'));
    await sub.create(recursive: true);
    return sub;
  }

  @override
  void dispose() {
    _disposed = true;
    _pollTimer?.cancel();
    _heartbeatTimer?.cancel();
    _videoRecTimer?.cancel();
    _sessionEvtSub?.cancel();
    _sessionStateSub?.cancel();
    super.dispose();
  }
}
