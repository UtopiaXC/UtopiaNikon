import 'dart:io';
import 'dart:typed_data';

/// Supported camera manufacturers for driver routing.
enum CameraVendor {
  nikon,
  canon,
  sony,
  fujifilm,
  generic,
}

/// Network endpoint and local interface binding used to reach a camera.
class CameraEndpoint {
  const CameraEndpoint({
    required this.host,
    this.port = 15740,
    this.sourceAddress,
    this.interfaceName,
    this.driverKey = 'nikon_dslr_ptpip',
  });

  final String host;
  final int port;

  /// Local interface address used to force routing over a specific NIC (e.g. WiFi vs Ethernet).
  final InternetAddress? sourceAddress;
  final String? interfaceName;
  final String driverKey;

  String get displayAddress => '$host:$port';

  @override
  String toString() =>
      'CameraEndpoint($host:$port via ${interfaceName ?? 'default'} [${sourceAddress?.address ?? 'any'}])';
}

/// Result returned when probing an endpoint for PTP/IP camera availability.
class CameraProbeResult {
  const CameraProbeResult({
    required this.endpoint,
    required this.driverKey,
    required this.cameraName,
    required this.vendor,
    this.protocolVersion,
  });

  final CameraEndpoint endpoint;
  final String driverKey;
  final String cameraName;
  final CameraVendor vendor;
  final int? protocolVersion;
}

/// Hardware identity and supported PTP capability matrix of a connected camera.
class CameraIdentity {
  const CameraIdentity({
    required this.vendor,
    required this.manufacturer,
    required this.model,
    required this.serialNumber,
    required this.firmwareVersion,
    this.supportedOperations = const {},
    this.supportedProperties = const {},
  });

  final CameraVendor vendor;
  final String manufacturer;
  final String model;
  final String serialNumber;
  final String firmwareVersion;
  final Set<int> supportedOperations;
  final Set<int> supportedProperties;

  String get uid =>
      '${manufacturer.trim()}_${model.trim()}_${serialNumber.trim().isEmpty ? 'unknown' : serialNumber.trim()}';
}

/// Camera storage slot (e.g. SD Slot 1 / Slot 2 on D7200).
class CameraStorage {
  const CameraStorage({
    required this.storageId,
    required this.label,
    required this.description,
    required this.totalBytes,
    required this.freeBytes,
  });

  final int storageId;
  final String label;
  final String description;
  final int totalBytes;
  final int freeBytes;

  int get usedBytes => (totalBytes - freeBytes).clamp(0, totalBytes);
}

/// Media object stored on camera storage.
class CameraMediaObject {
  const CameraMediaObject({
    required this.handle,
    required this.storageId,
    required this.formatCode,
    required this.formatName,
    required this.extension,
    required this.isRaw,
    required this.filename,
    required this.fileSize,
    required this.width,
    required this.height,
    required this.capturedAt,
    this.thumbSize = 0,
  });

  final int handle;
  final int storageId;
  final int formatCode;
  final String formatName;
  final String extension;
  final bool isRaw;
  final String filename;
  final int fileSize;
  final int width;
  final int height;
  final DateTime? capturedAt;
  final int thumbSize;

  bool get isImage =>
      extension.toLowerCase() == 'jpg' ||
      extension.toLowerCase() == 'jpeg' ||
      extension.toLowerCase() == 'nef' ||
      extension.toLowerCase() == 'nrw' ||
      extension.toLowerCase() == 'tif' ||
      extension.toLowerCase() == 'tiff' ||
      isRaw;
}

/// Standardized camera property identifiers across camera vendors.
enum CameraPropertyId {
  batteryLevel,
  iso,
  aperture,
  shutterSpeed,
  exposureBias,
  whiteBalance,
  focusMode,
  afAreaMode,
  liveViewAfMode,
  liveViewAfArea,
  exposureProgram,
  stillCaptureMode,
  compressionSetting,
}

/// Option for a writable camera property.
class CameraPropertyOption {
  const CameraPropertyOption({
    required this.rawCode,
    required this.label,
  });

  final Object rawCode;
  final String label;
}

/// Current property state and allowed options on the camera.
class CameraPropertyValue {
  const CameraPropertyValue({
    required this.id,
    required this.rawCode,
    required this.displayValue,
    this.options = const [],
    this.isReadOnly = false,
  });

  final CameraPropertyId id;
  final Object rawCode;
  final String displayValue;
  final List<CameraPropertyOption> options;
  final bool isReadOnly;
}

/// Normalized rectangle (0.0 - 1.0) in the live view frame.
class NormalizedRect {
  const NormalizedRect({
    required this.left,
    required this.top,
    required this.width,
    required this.height,
  });

  final double left;
  final double top;
  final double width;
  final double height;
}

/// Live view frame decoded from camera telemetry + JPEG payload.
class LiveViewFrame {
  const LiveViewFrame({
    required this.jpegBytes,
    this.afRect,
    this.liveViewWidth = 640,
    this.liveViewHeight = 426,
    this.isFocused = false,
    this.isAfActive = false,
    this.rotationDegrees = 0,
    this.zoomRatio = 1,
    this.capturedAt,
  });

  final Uint8List jpegBytes;
  final NormalizedRect? afRect;
  final int liveViewWidth;
  final int liveViewHeight;
  final bool isFocused;
  final bool isAfActive;
  final int rotationDegrees;
  final int zoomRatio;
  final DateTime? capturedAt;
}

/// Connection lifecycle states.
enum CameraConnectionState {
  disconnected,
  probing,
  connecting,
  connected,
  reconnecting,
}

/// Asynchronous camera event emitted by the active session.
sealed class CameraEvent {
  const CameraEvent();
}

class PropertyChangedEvent extends CameraEvent {
  const PropertyChangedEvent(this.propertyId, this.value);
  final CameraPropertyId propertyId;
  final CameraPropertyValue value;
}

class ObjectAddedEvent extends CameraEvent {
  const ObjectAddedEvent(this.objectHandle);
  final int objectHandle;
}

class CaptureCompletedEvent extends CameraEvent {
  const CaptureCompletedEvent({this.objectHandle});
  final int? objectHandle;
}

class DisconnectedEvent extends CameraEvent {
  const DisconnectedEvent(this.reason);
  final String reason;
}

class WarningEvent extends CameraEvent {
  const WarningEvent(this.message);
  final String message;
}

/// Base exception for camera protocol failures.
class CameraProtocolException implements Exception {
  const CameraProtocolException(this.message, {this.code});
  final String message;
  final int? code;

  @override
  String toString() =>
      code != null ? 'CameraProtocolException(0x${code!.toRadixString(16)}: $message)' : 'CameraProtocolException($message)';
}

/// Thrown when an active file transfer drops mid-stream so callers can persist offset and resume.
class TransferInterruptedException extends CameraProtocolException {
  const TransferInterruptedException({
    required this.bytesTransferred,
    required String message,
  }) : super(message);

  final int bytesTransferred;
}

/// Thrown when the camera cannot achieve autofocus lock.
class AutofocusFailedException extends CameraProtocolException {
  const AutofocusFailedException([
    super.message = '无法合焦',
  ]) : super(code: 0xA002);
}
