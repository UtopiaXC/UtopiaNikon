import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import '../core/camera_driver.dart';
import '../core/camera_models.dart';
import '../ptp/ptp_codec.dart';
import '../ptp/ptp_constants.dart';
import '../ptp/ptpip_transport.dart';
import 'nikon_liveview_parser.dart';
import 'nikon_property_mapper.dart';

/// Protocol driver for Nikon DSLRs over WiFi PTP/IP (D7200, D750, D5300, D5500, etc.).
class NikonDslrPtpIpDriver implements CameraProtocolDriver {
  static const String key = 'nikon_dslr_ptpip';

  @override
  String get driverKey => key;

  @override
  String get displayName => 'Nikon DSLR PTP/IP';

  @override
  CameraVendor get vendor => CameraVendor.nikon;

  @override
  Future<CameraProbeResult?> probe(
    CameraEndpoint endpoint, {
    Duration timeout = const Duration(milliseconds: 1200),
  }) async {
    final probeGuid = _generateGuid();
    final name = await PtpIpTransport.probeEndpoint(
      endpoint,
      probeGuid: probeGuid,
      timeout: timeout,
    );
    if (name == null) return null;
    return CameraProbeResult(
      endpoint: endpoint,
      driverKey: driverKey,
      cameraName: name,
      vendor: CameraVendor.nikon,
    );
  }

  @override
  Future<CameraSession> connect(
    CameraEndpoint endpoint, {
    String clientName = 'UtopiaNikon',
    Uint8List? clientGuid,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final transport = PtpIpTransport(
      endpoint: endpoint,
      clientName: clientName,
      clientGuid: clientGuid ?? _generateGuid(),
    );
    await transport.connect(timeout: timeout);

    try {
      // Open PTP Session 1 (retry once on transient DeviceBusy / startup delay)
      PtpOperationResult openRes;
      try {
        openRes = await transport.executeOperation(
          PtpOperationCode.openSession,
          params: [1],
          timeout: const Duration(seconds: 4),
        );
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 400));
        openRes = await transport.executeOperation(
          PtpOperationCode.openSession,
          params: [1],
          timeout: const Duration(seconds: 4),
        );
      }
      if (openRes.responseCode == PtpResponseCode.deviceBusy) {
        await Future<void>.delayed(const Duration(milliseconds: 400));
        openRes = await transport.executeOperation(
          PtpOperationCode.openSession,
          params: [1],
          timeout: const Duration(seconds: 4),
        );
      }
      if (openRes.responseCode != PtpResponseCode.ok &&
          openRes.responseCode != PtpResponseCode.sessionAlreadyOpen) {
        throw CameraProtocolException(
          'OpenSession failed: ${PtpResponseCode.describe(openRes.responseCode)}',
          code: openRes.responseCode,
        );
      }

      // Query DeviceInfo
      final infoRes = await transport.executeOperation(
        PtpOperationCode.getDeviceInfo,
        timeout: const Duration(seconds: 5),
      );
      if (!infoRes.isOk || infoRes.data.isEmpty) {
        throw CameraProtocolException(
          'GetDeviceInfo failed: ${PtpResponseCode.describe(infoRes.responseCode)}',
          code: infoRes.responseCode,
        );
      }
      final deviceInfo = PtpDeviceInfo.parse(infoRes.data);

      final identity = CameraIdentity(
        vendor: CameraVendor.nikon,
        manufacturer: deviceInfo.manufacturer.isEmpty ? 'Nikon Corporation' : deviceInfo.manufacturer,
        model: deviceInfo.model.isEmpty ? transport.responderName : deviceInfo.model,
        serialNumber: deviceInfo.serialNumber,
        firmwareVersion: deviceInfo.deviceVersion,
        supportedOperations: deviceInfo.operationsSupported,
        supportedProperties: deviceInfo.devicePropertiesSupported,
      );

      final ops = deviceInfo.operationsSupported;
      final capabilities = CameraCapabilities(
        supportsLiveView: ops.contains(NikonOperationCode.startLiveView) &&
            ops.contains(NikonOperationCode.getLiveViewImage),
        supportsRemoteCapture: ops.contains(NikonOperationCode.initiateCaptureRecInMedia) ||
            ops.contains(PtpOperationCode.initiateCapture),
        supportsTouchAf: ops.contains(NikonOperationCode.changeAfArea),
        supportsPartialTransfer: ops.contains(PtpOperationCode.getPartialObject),
        supportsPropertyControl: ops.contains(PtpOperationCode.setDevicePropValue),
        supportsIntervalControl: true,
        supportsMovieRecording: ops.contains(NikonOperationCode.startMovieRecInCard) &&
            ops.contains(NikonOperationCode.endMovieRec),
        supportsObjectDelete: ops.contains(PtpOperationCode.deleteObject),
      );

      return NikonDslrSession._(
        transport: transport,
        endpoint: endpoint,
        identity: identity,
        capabilities: capabilities,
      );
    } catch (e) {
      await transport.dispose();
      rethrow;
    }
  }

  static Uint8List _generateGuid() {
    final rng = Random.secure();
    return Uint8List.fromList(List.generate(16, (_) => rng.nextInt(256)));
  }
}

/// Active PTP/IP session for Nikon DSLR bodies such as the Nikon D7200.
class NikonDslrSession implements CameraSession {
  NikonDslrSession._({
    required PtpIpTransport transport,
    required this.endpoint,
    required this.identity,
    required this.capabilities,
  }) : _transport = transport {
    _stateController.add(CameraConnectionState.connected);
    _initSubscriptions();
  }

  final PtpIpTransport _transport;

  @override
  final CameraEndpoint endpoint;

  @override
  final CameraIdentity identity;

  @override
  final CameraCapabilities capabilities;

  final StreamController<CameraConnectionState> _stateController =
      StreamController.broadcast();
  final StreamController<CameraEvent> _eventController =
      StreamController.broadcast();
  final Map<int, PtpDevicePropDesc> _propCache = {};

  StreamSubscription<PtpIpPacket>? _asyncEvtSub;
  StreamSubscription<String>? _disconnectSub;
  Timer? _eventPollTimer;
  bool _disposed = false;
  int _lastLiveViewWidth = 640;
  int _lastLiveViewHeight = 426;

  @override
  Stream<CameraConnectionState> get connectionState => _stateController.stream;

  @override
  Stream<CameraEvent> get events => _eventController.stream;

  void _initSubscriptions() {
    _disconnectSub = _transport.onDisconnected.listen((reason) {
      if (_disposed) return;
      _stateController.add(CameraConnectionState.disconnected);
      _eventController.add(DisconnectedEvent(reason));
    });

    _asyncEvtSub = _transport.asyncEventPackets.listen(_handleAsyncPtpIpEvent);

    // Periodic CheckEvents (0x90C7) polling when camera supports Nikon event queue
    if (identity.supportedOperations.contains(NikonOperationCode.checkEvents)) {
      _eventPollTimer = Timer.periodic(
        const Duration(seconds: 2),
        (_) => _pollNikonEvents(),
      );
    }
  }

  void _handleAsyncPtpIpEvent(PtpIpPacket packet) {
    if (packet.type != PtpPacketType.event || packet.payload.length < 6) return;
    final r = PtpByteReader(packet.payload);
    final eventCode = r.readUint16();
    r.readUint32(); // txId
    final param1 = r.remaining >= 4 ? r.readUint32() : 0;
    _dispatchPtpEvent(eventCode, param1);
  }

  Future<void> _pollNikonEvents() async {
    if (!_transport.isConnected || _disposed) return;
    try {
      final res = await _transport.executeOperation(
        NikonOperationCode.checkEvents,
        timeout: const Duration(seconds: 3),
      );
      if (!res.isOk || res.data.length < 2) return;
      final r = PtpByteReader(res.data);
      final count = r.readUint16();
      for (var i = 0; i < count && r.remaining >= 6; i++) {
        final code = r.readUint16();
        final param = r.readUint32();
        _dispatchPtpEvent(code, param);
      }
    } catch (_) {
      // Ignore transient poll errors while busy
    }
  }

  void _dispatchPtpEvent(int eventCode, int param1) {
    if (_disposed) return;
    switch (eventCode) {
      case PtpEventCode.objectAdded:
        _eventController.add(ObjectAddedEvent(param1));
      case PtpEventCode.captureComplete:
        _eventController.add(CaptureCompletedEvent(objectHandle: param1 == 0 ? null : param1));
      case PtpEventCode.devicePropChanged:
        final id = NikonPropertyMapper.fromPtpCode(param1);
        if (id != null) {
          unawaited(getProperty(id).then((val) {
            if (val != null && !_disposed) {
              _eventController.add(PropertyChangedEvent(id, val));
            }
          }));
        }
    }
  }

  @override
  Future<List<CameraStorage>> listStorages() async {
    final idsRes = await _transport.executeOperation(PtpOperationCode.getStorageIDs);
    if (!idsRes.isOk) {
      throw CameraProtocolException(
        'GetStorageIDs failed: ${PtpResponseCode.describe(idsRes.responseCode)}',
        code: idsRes.responseCode,
      );
    }
    final ids = PtpByteReader(idsRes.data).readUint32Array();
    final storages = <CameraStorage>[];

    for (var i = 0; i < ids.length; i++) {
      final storageId = ids[i];
      // Skip non-removable / unavailable empty slots (lower 16 bits == 0)
      if ((storageId & 0xFFFF) == 0) continue;
      final infoRes = await _transport.executeOperation(
        PtpOperationCode.getStorageInfo,
        params: [storageId],
      );
      if (!infoRes.isOk || infoRes.data.isEmpty) continue;
      final info = PtpStorageInfo.parse(infoRes.data);
      final label = info.volumeLabel.isNotEmpty
          ? info.volumeLabel
          : (info.storageDescription.isNotEmpty
              ? info.storageDescription
              : 'Slot ${i + 1}');
      storages.add(
        CameraStorage(
          storageId: storageId,
          label: label,
          description: info.storageDescription,
          totalBytes: info.maxCapacity,
          freeBytes: info.freeSpaceInBytes,
        ),
      );
    }
    return storages;
  }

  @override
  Future<List<CameraMediaObject>> listMediaObjects(
    int storageId, {
    int formatCode = 0,
  }) async {
    final handlesRes = await _transport.executeOperation(
      PtpOperationCode.getObjectHandles,
      params: [storageId, formatCode, 0x00000000],
      timeout: const Duration(seconds: 25),
    );
    if (!handlesRes.isOk) {
      throw CameraProtocolException(
        'GetObjectHandles failed: ${PtpResponseCode.describe(handlesRes.responseCode)}',
        code: handlesRes.responseCode,
      );
    }
    final handles = PtpByteReader(handlesRes.data).readUint32Array();
    final media = <CameraMediaObject>[];

    for (final handle in handles) {
      final infoRes = await _transport.executeOperation(
        PtpOperationCode.getObjectInfo,
        params: [handle],
      );
      if (!infoRes.isOk || infoRes.data.isEmpty) continue;
      final info = PtpObjectInfo.parse(infoRes.data);
      if (info.isFolder) continue;

      final filename = info.filename;
      final dotIdx = filename.lastIndexOf('.');
      final ext = dotIdx >= 0 && dotIdx < filename.length - 1
          ? filename.substring(dotIdx + 1).toUpperCase()
          : '';
      final isRaw = ext == 'NEF' ||
          ext == 'NRW' ||
          info.objectFormat == PtpObjectFormatCode.nikonRaw ||
          (info.objectFormat == PtpObjectFormatCode.undefined && ext != 'MOV' && ext != 'MP4');
      final formatName = isRaw
          ? 'NEF'
          : (ext.isEmpty ? 'FILE' : ext);

      media.add(
        CameraMediaObject(
          handle: handle,
          storageId: info.storageId,
          formatCode: info.objectFormat,
          formatName: formatName,
          extension: ext,
          isRaw: isRaw,
          filename: filename,
          fileSize: info.objectCompressedSize,
          width: info.imagePixWidth,
          height: info.imagePixHeight,
          capturedAt: PtpObjectInfo.parsePtpDate(info.captureDate),
          thumbSize: info.thumbCompressedSize,
        ),
      );
    }

    media.sort((a, b) {
      final ta = a.capturedAt;
      final tb = b.capturedAt;
      if (ta != null && tb != null) {
        return tb.compareTo(ta);
      }
      return b.handle.compareTo(a.handle);
    });

    return media;
  }

  @override
  Future<Uint8List> getThumbnail(int objectHandle) async {
    final res = await _transport.executeOperation(
      PtpOperationCode.getThumb,
      params: [objectHandle],
      timeout: const Duration(seconds: 15),
    );
    if (!res.isOk) {
      throw CameraProtocolException(
        'GetThumb failed: ${PtpResponseCode.describe(res.responseCode)}',
        code: res.responseCode,
      );
    }
    return res.data;
  }

  @override
  Future<void> downloadObject({
    required int objectHandle,
    required int totalBytes,
    int offset = 0,
    int chunkSize = 262144,
    required Future<void> Function(Uint8List chunk, int newOffset) onChunk,
    bool Function()? isCancelled,
  }) async {
    var currentOffset = offset;

    if (capabilities.supportsPartialTransfer && totalBytes > 0) {
      while (currentOffset < totalBytes) {
        if (isCancelled?.call() == true) {
          throw TransferInterruptedException(
            bytesTransferred: currentOffset,
            message: 'Transfer paused by user',
          );
        }
        final remaining = totalBytes - currentOffset;
        final toRead = min(chunkSize, remaining);
        try {
          final res = await _transport.executeOperation(
            PtpOperationCode.getPartialObject,
            params: [objectHandle, currentOffset, toRead],
            timeout: const Duration(seconds: 25),
          );
          if (!res.isOk) {
            throw CameraProtocolException(
              'GetPartialObject failed: ${PtpResponseCode.describe(res.responseCode)}',
              code: res.responseCode,
            );
          }
          if (res.data.isEmpty) {
            break;
          }
          currentOffset += res.data.length;
          await onChunk(res.data, currentOffset);
        } catch (e) {
          if (e is TransferInterruptedException) rethrow;
          throw TransferInterruptedException(
            bytesTransferred: currentOffset,
            message: e.toString(),
          );
        }
      }
      return;
    }

    // Fallback when GetPartialObject is unavailable: stream full GetObject.
    var streamOffset = 0;
    try {
      final res = await _transport.executeOperation(
        PtpOperationCode.getObject,
        params: [objectHandle],
        timeout: const Duration(minutes: 2),
        onDataChunk: (chunk, _, _) async {
          final nextOffset = streamOffset + chunk.length;
          if (nextOffset > currentOffset) {
            final skip = (currentOffset - streamOffset).clamp(0, chunk.length);
            final useful = skip > 0 ? Uint8List.sublistView(chunk, skip) : chunk;
            currentOffset += useful.length;
            await onChunk(useful, currentOffset);
          }
          streamOffset = nextOffset;
        },
      );
      if (!res.isOk) {
        throw CameraProtocolException(
          'GetObject failed: ${PtpResponseCode.describe(res.responseCode)}',
          code: res.responseCode,
        );
      }
    } catch (e) {
      if (e is TransferInterruptedException) rethrow;
      throw TransferInterruptedException(
        bytesTransferred: currentOffset,
        message: e.toString(),
      );
    }
  }

  @override
  Future<void> deleteObject(int objectHandle) async {
    var res = await _transport.executeOperation(
      PtpOperationCode.deleteObject,
      params: [objectHandle],
      timeout: const Duration(seconds: 10),
    );
    if (res.responseCode == PtpResponseCode.deviceBusy) {
      await _waitUntilReady();
      res = await _transport.executeOperation(
        PtpOperationCode.deleteObject,
        params: [objectHandle],
        timeout: const Duration(seconds: 10),
      );
    }
    if (!res.isOk) {
      throw CameraProtocolException(
        'DeleteObject failed: ${PtpResponseCode.describe(res.responseCode)}',
        code: res.responseCode,
      );
    }
  }

  @override
  Future<CameraPropertyValue?> getProperty(CameraPropertyId id) async {
    final code = _resolvePropertyCode(id);
    if (code == null) return null;
    final res = await _transport.executeOperation(
      PtpOperationCode.getDevicePropDesc,
      params: [code],
    );
    if (!res.isOk || res.data.isEmpty) return null;
    final desc = PtpDevicePropDesc.parse(res.data);
    _propCache[code] = desc;
    return NikonPropertyMapper.toPropertyValue(id, desc);
  }

  int? _resolvePropertyCode(CameraPropertyId id) {
    final primary = NikonPropertyMapper.toPtpCode(id);
    if (primary != null && identity.supportedProperties.contains(primary)) {
      return primary;
    }
    if (id == CameraPropertyId.shutterSpeed &&
        identity.supportedProperties.contains(PtpDevicePropCode.exposureTime)) {
      return PtpDevicePropCode.exposureTime;
    }
    if (id == CameraPropertyId.focusMode &&
        identity.supportedProperties.contains(PtpDevicePropCode.focusMode)) {
      return PtpDevicePropCode.focusMode;
    }
    if (id == CameraPropertyId.afAreaMode &&
        identity.supportedProperties.contains(PtpDevicePropCode.nikonFocusArea)) {
      return PtpDevicePropCode.nikonFocusArea;
    }
    return primary;
  }

  @override
  Future<Map<CameraPropertyId, CameraPropertyValue>> getAllProperties() async {
    final result = <CameraPropertyId, CameraPropertyValue>{};
    for (final id in CameraPropertyId.values) {
      final code = _resolvePropertyCode(id);
      if (code == null || !identity.supportedProperties.contains(code)) continue;
      try {
        final val = await getProperty(id);
        if (val != null) {
          result[id] = val;
        }
      } catch (_) {
        // Skip individual properties that fail on current camera mode
      }
    }
    return result;
  }

  @override
  Future<void> setProperty(CameraPropertyId id, Object rawCode) async {
    final code = _resolvePropertyCode(id);
    if (code == null) {
      throw const CameraProtocolException('Unsupported camera property');
    }
    var desc = _propCache[code];
    if (desc == null) {
      await getProperty(id);
      desc = _propCache[code];
    }
    final dataType = desc?.dataType ?? 0x0004;
    final encoded = PtpDevicePropDesc.encodeValue(dataType, rawCode);

    final res = await _transport.executeOperation(
      PtpOperationCode.setDevicePropValue,
      params: [code],
      dataOut: encoded,
    );
    if (!res.isOk) {
      throw CameraProtocolException(
        'SetProperty failed: ${PtpResponseCode.describe(res.responseCode)}',
        code: res.responseCode,
      );
    }
  }

  @override
  Future<void> startLiveView() async {
    final res = await _transport.executeOperation(
      NikonOperationCode.startLiveView,
      timeout: const Duration(seconds: 8),
    );
    if (!res.isOk) {
      throw CameraProtocolException(
        'StartLiveView failed: ${PtpResponseCode.describe(res.responseCode)}',
        code: res.responseCode,
      );
    }
  }

  @override
  Future<LiveViewFrame?> getLiveViewFrame() async {
    final res = await _transport.executeOperation(
      NikonOperationCode.getLiveViewImage,
      timeout: const Duration(seconds: 5),
    );
    if (res.responseCode == PtpResponseCode.deviceBusy) {
      return null;
    }
    if (!res.isOk) {
      throw CameraProtocolException(
        'GetLiveViewImage failed: ${PtpResponseCode.describe(res.responseCode)}',
        code: res.responseCode,
      );
    }
    final frame = NikonLiveViewParser.parse(res.data);
    if (frame != null) {
      _lastLiveViewWidth = frame.liveViewWidth;
      _lastLiveViewHeight = frame.liveViewHeight;
    }
    return frame;
  }

  @override
  Future<void> stopLiveView() async {
    await _transport.executeOperation(
      NikonOperationCode.endLiveView,
      timeout: const Duration(seconds: 5),
    );
  }

  @override
  Future<void> triggerAutofocus({double? normalizedX, double? normalizedY}) async {
    if (normalizedX != null &&
        normalizedY != null &&
        capabilities.supportsTouchAf) {
      final x = (normalizedX.clamp(0.05, 0.95) * _lastLiveViewWidth).round();
      final y = (normalizedY.clamp(0.05, 0.95) * _lastLiveViewHeight).round();
      await _transport.executeOperation(
        NikonOperationCode.changeAfArea,
        params: [x, y],
      );
    }

    final res = await _transport.executeOperation(
      NikonOperationCode.afDrive,
      timeout: const Duration(seconds: 8),
    );
    if (res.responseCode == PtpResponseCode.nikonOutOfFocus) {
      throw const AutofocusFailedException();
    }
    if (!res.isOk && res.responseCode != PtpResponseCode.deviceBusy) {
      throw CameraProtocolException(
        'Autofocus failed: ${PtpResponseCode.describe(res.responseCode)}',
        code: res.responseCode,
      );
    }
    final readyCode = await _waitUntilReady(maxWait: const Duration(seconds: 4));
    if (readyCode == PtpResponseCode.nikonOutOfFocus) {
      throw const AutofocusFailedException();
    }
  }

  @override
  Future<void> cancelAutofocus() async {
    if (identity.supportedOperations.contains(NikonOperationCode.afDriveCancel)) {
      await _transport.executeOperation(NikonOperationCode.afDriveCancel);
    }
  }

  @override
  Future<int?> captureStill({bool saveToCard = true}) async {
    if (saveToCard &&
        identity.supportedProperties
            .contains(PtpDevicePropCode.nikonRecordingMedia)) {
      // Ensure RecordingMedia (0xD10B) targets Card (0), not SDRAM (1/2).
      try {
        final mediaDesc = await _getPropDesc(PtpDevicePropCode.nikonRecordingMedia);
        if (mediaDesc != null && !mediaDesc.isReadOnly && mediaDesc.currentValue != 0) {
          await _transport.executeOperation(
            PtpOperationCode.setDevicePropValue,
            params: [PtpDevicePropCode.nikonRecordingMedia],
            dataOut: PtpDevicePropDesc.encodeValue(mediaDesc.dataType, 0),
          );
        }
      } catch (_) {}
    }

    PtpOperationResult? res;
    if (saveToCard &&
        identity.supportedOperations
            .contains(NikonOperationCode.initiateCaptureRecInMedia)) {
      // param1 = 0xFFFFFFFF (no AF), param2 = 0x00000000 (save to Card, NOT 1=SDRAM!)
      for (final candidateParams in const <List<int>>[
        [0xFFFFFFFF, 0x00000000],
        [],
      ]) {
        final attempt = await _transport.executeOperation(
          NikonOperationCode.initiateCaptureRecInMedia,
          params: candidateParams,
          timeout: const Duration(seconds: 15),
        );
        res = attempt;
        if (attempt.responseCode != PtpResponseCode.parameterNotSupported) {
          break;
        }
      }
    }

    if (res == null ||
        res.responseCode == PtpResponseCode.parameterNotSupported ||
        res.responseCode == PtpResponseCode.operationNotSupported) {
      res = await _transport.executeOperation(
        PtpOperationCode.initiateCapture,
        params: [0, 0],
        timeout: const Duration(seconds: 15),
      );
    }

    if (res.responseCode == PtpResponseCode.nikonOutOfFocus) {
      throw const AutofocusFailedException();
    }
    if (!res.isOk && res.responseCode != PtpResponseCode.deviceBusy) {
      throw CameraProtocolException(
        'Capture failed: ${PtpResponseCode.describe(res.responseCode)}',
        code: res.responseCode,
      );
    }

    final readyCode = await _waitUntilReady(maxWait: const Duration(seconds: 10));
    if (readyCode == PtpResponseCode.nikonOutOfFocus) {
      throw const AutofocusFailedException();
    }
    await _pollNikonEvents();
    return null;
  }

  Future<PtpDevicePropDesc?> _getPropDesc(int propCode) async {
    final res = await _transport.executeOperation(
      PtpOperationCode.getDevicePropDesc,
      params: [propCode],
    );
    if (!res.isOk || res.data.isEmpty) return null;
    final desc = PtpDevicePropDesc.parse(res.data);
    _propCache[propCode] = desc;
    return desc;
  }

  @override
  Future<void> setLiveViewMode({required bool movieMode}) async {
    if (!identity.supportedProperties
        .contains(PtpDevicePropCode.nikonLiveViewSelector)) {
      return;
    }
    final desc = await _getPropDesc(PtpDevicePropCode.nikonLiveViewSelector);
    if (desc != null && desc.isReadOnly) {
      if (movieMode && desc.currentValue != 1) {
        throw const CameraProtocolException(
          '请先将相机背面 Lv 拨杆拨至视频档位',
          code: PtpResponseCode.nikonInvalidStatus,
        );
      }
      return;
    }
    final encoded = PtpDevicePropDesc.encodeValue(
      desc?.dataType ?? 0x0002,
      movieMode ? 1 : 0,
    );
    final res = await _transport.executeOperation(
      PtpOperationCode.setDevicePropValue,
      params: [PtpDevicePropCode.nikonLiveViewSelector],
      dataOut: encoded,
    );
    if (!res.isOk && res.responseCode != PtpResponseCode.deviceBusy) {
      throw CameraProtocolException(
        'LiveViewSelector failed: ${PtpResponseCode.describe(res.responseCode)}',
        code: res.responseCode,
      );
    }
  }

  @override
  Future<void> startVideoRecording() async {
    if (!capabilities.supportsMovieRecording) {
      throw const CameraProtocolException('当前相机不支持远程录像');
    }

    // 1. Enable ApplicationMode (0xD1F0) if writable
    if (identity.supportedProperties
        .contains(PtpDevicePropCode.nikonApplicationMode)) {
      try {
        final appDesc = await _getPropDesc(PtpDevicePropCode.nikonApplicationMode);
        if (appDesc != null && !appDesc.isReadOnly && appDesc.currentValue != 1) {
          await _transport.executeOperation(
            PtpOperationCode.setDevicePropValue,
            params: [PtpDevicePropCode.nikonApplicationMode],
            dataOut: PtpDevicePropDesc.encodeValue(appDesc.dataType, 1),
          );
        }
      } catch (_) {}
    }

    // 2. Ensure LiveViewSelector (0xD1A6) is Movie (1), restarting LiveView cleanly
    try {
      await stopLiveView();
    } catch (_) {}
    await setLiveViewMode(movieMode: true);
    await Future<void>.delayed(const Duration(milliseconds: 250));

    try {
      await startLiveView();
      await Future<void>.delayed(const Duration(milliseconds: 300));
    } catch (_) {}

    // 3. Check MovieRecProhibitionCondition (0xD0A4) if available
    if (identity.supportedProperties
        .contains(PtpDevicePropCode.nikonMovieProhibition)) {
      try {
        final prohib = await _getPropDesc(PtpDevicePropCode.nikonMovieProhibition);
        final val = prohib?.currentValue;
        if (val is int && val != 0) {
          throw CameraProtocolException(
            '当前相机条件禁止录像 (0x${val.toRadixString(16)})，请检查存储卡或拨盘模式',
            code: PtpResponseCode.nikonInvalidStatus,
          );
        }
      } catch (e) {
        if (e is CameraProtocolException) rethrow;
      }
    }

    var res = await _transport.executeOperation(
      NikonOperationCode.startMovieRecInCard,
      timeout: const Duration(seconds: 10),
    );

    // Some Nikon bodies need host control mode (0x90C2 = 1) before StartMovieRecInCard
    if (res.responseCode == PtpResponseCode.nikonInvalidStatus &&
        identity.supportedOperations.contains(NikonOperationCode.capture)) {
      await _transport.executeOperation(
        NikonOperationCode.capture,
        params: [1],
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
      res = await _transport.executeOperation(
        NikonOperationCode.startMovieRecInCard,
        timeout: const Duration(seconds: 10),
      );
    }

    if (!res.isOk) {
      if (res.responseCode == PtpResponseCode.accessDenied ||
          res.responseCode == PtpResponseCode.nikonInvalidStatus) {
        throw CameraProtocolException(
          '无法录像，请确认相机背面 Lv 拨杆已切换至视频并已插入存储卡',
          code: res.responseCode,
        );
      }
      throw CameraProtocolException(
        'StartMovie failed: ${PtpResponseCode.describe(res.responseCode)}',
        code: res.responseCode,
      );
    }
  }

  @override
  Future<void> stopVideoRecording() async {
    final res = await _transport.executeOperation(
      NikonOperationCode.endMovieRec,
      timeout: const Duration(seconds: 10),
    );
    if (!res.isOk && res.responseCode != PtpResponseCode.nikonInvalidStatus) {
      throw CameraProtocolException(
        'EndMovie failed: ${PtpResponseCode.describe(res.responseCode)}',
        code: res.responseCode,
      );
    }
    await _waitUntilReady(maxWait: const Duration(seconds: 6));
    if (identity.supportedProperties
        .contains(PtpDevicePropCode.nikonApplicationMode)) {
      try {
        final appDesc = await _getPropDesc(PtpDevicePropCode.nikonApplicationMode);
        if (appDesc != null && !appDesc.isReadOnly && appDesc.currentValue != 0) {
          await _transport.executeOperation(
            PtpOperationCode.setDevicePropValue,
            params: [PtpDevicePropCode.nikonApplicationMode],
            dataOut: PtpDevicePropDesc.encodeValue(appDesc.dataType, 0),
          );
        }
      } catch (_) {}
    }
    await _pollNikonEvents();
  }

  Future<int> _waitUntilReady({Duration maxWait = const Duration(seconds: 5)}) async {
    if (!identity.supportedOperations.contains(NikonOperationCode.deviceReady)) {
      return PtpResponseCode.ok;
    }
    final deadline = DateTime.now().add(maxWait);
    while (DateTime.now().isBefore(deadline)) {
      final res = await _transport.executeOperation(NikonOperationCode.deviceReady);
      if (res.isOk) return res.responseCode;
      if (res.responseCode != PtpResponseCode.deviceBusy) {
        return res.responseCode;
      }
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
    return PtpResponseCode.deviceBusy;
  }

  @override
  Future<bool> ping() async {
    if (!_transport.isConnected) return false;
    try {
      final res = await _transport.executeOperation(
        PtpOperationCode.getDeviceInfo,
        timeout: const Duration(seconds: 2),
      );
      return res.isOk;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> disconnect() async {
    _disposed = true;
    _eventPollTimer?.cancel();
    await _asyncEvtSub?.cancel();
    await _disconnectSub?.cancel();
    if (_transport.isConnected) {
      try {
        await _transport.executeOperation(
          PtpOperationCode.closeSession,
          timeout: const Duration(seconds: 1),
        );
      } catch (_) {}
    }
    await _transport.dispose();
    if (!_stateController.isClosed) {
      _stateController.add(CameraConnectionState.disconnected);
      await _stateController.close();
    }
    if (!_eventController.isClosed) {
      await _eventController.close();
    }
  }
}
