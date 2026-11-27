import 'dart:convert';
import 'dart:typed_data';

import 'ptp_constants.dart';

/// Little-endian PTP binary writer.
class PtpByteWriter {
  final BytesBuilder _builder = BytesBuilder(copy: false);

  void writeUint8(int value) {
    _builder.addByte(value & 0xFF);
  }

  void writeUint16(int value) {
    final bd = ByteData(2)..setUint16(0, value & 0xFFFF, Endian.little);
    _builder.add(bd.buffer.asUint8List());
  }

  void writeInt16(int value) {
    final bd = ByteData(2)..setInt16(0, value, Endian.little);
    _builder.add(bd.buffer.asUint8List());
  }

  void writeUint32(int value) {
    final bd = ByteData(4)..setUint32(0, value & 0xFFFFFFFF, Endian.little);
    _builder.add(bd.buffer.asUint8List());
  }

  void writeUint64(int value) {
    final bd = ByteData(8)..setUint64(0, value, Endian.little);
    _builder.add(bd.buffer.asUint8List());
  }

  void writeBytes(Uint8List bytes) {
    _builder.add(bytes);
  }

  /// Null-terminated UTF-16LE string (used in PTP/IP Init packets).
  void writeNullTerminatedUtf16Le(String value) {
    for (final unit in value.codeUnits) {
      writeUint16(unit);
    }
    writeUint16(0);
  }

  /// PTP dataset string: 1-byte char count (including null) + UTF-16LE chars + null.
  void writePtpString(String value) {
    if (value.isEmpty) {
      writeUint8(0);
      return;
    }
    final units = value.codeUnits;
    writeUint8(units.length + 1);
    for (final unit in units) {
      writeUint16(unit);
    }
    writeUint16(0);
  }

  Uint8List toBytes() => _builder.toBytes();
}

/// Little-endian PTP binary reader.
class PtpByteReader {
  PtpByteReader(Uint8List bytes)
      : _bytes = bytes,
        _data = ByteData.sublistView(bytes);

  final Uint8List _bytes;
  final ByteData _data;
  int offset = 0;

  int get remaining => _bytes.length - offset;
  bool get hasMore => offset < _bytes.length;

  int readUint8() {
    final v = _data.getUint8(offset);
    offset += 1;
    return v;
  }

  int readInt8() {
    final v = _data.getInt8(offset);
    offset += 1;
    return v;
  }

  int readUint16() {
    final v = _data.getUint16(offset, Endian.little);
    offset += 2;
    return v;
  }

  int readInt16() {
    final v = _data.getInt16(offset, Endian.little);
    offset += 2;
    return v;
  }

  int readUint32() {
    final v = _data.getUint32(offset, Endian.little);
    offset += 4;
    return v;
  }

  int readInt32() {
    final v = _data.getInt32(offset, Endian.little);
    offset += 4;
    return v;
  }

  int readUint64() {
    final v = _data.getUint64(offset, Endian.little);
    offset += 8;
    return v;
  }

  Uint8List readBytes(int length) {
    final slice = Uint8List.sublistView(_bytes, offset, offset + length);
    offset += length;
    return slice;
  }

  List<int> readUint16Array() {
    if (remaining < 4) return const [];
    final count = readUint32();
    final result = <int>[];
    for (var i = 0; i < count && remaining >= 2; i++) {
      result.add(readUint16());
    }
    return result;
  }

  List<int> readUint32Array() {
    if (remaining < 4) return const [];
    final count = readUint32();
    final result = <int>[];
    for (var i = 0; i < count && remaining >= 4; i++) {
      result.add(readUint32());
    }
    return result;
  }

  /// Reads a PTP dataset string: 1-byte length (in UTF-16 code units, including null).
  String readPtpString() {
    if (!hasMore) return '';
    final count = readUint8();
    if (count == 0) return '';
    final units = <int>[];
    for (var i = 0; i < count && remaining >= 2; i++) {
      final unit = readUint16();
      if (unit != 0) {
        units.add(unit);
      }
    }
    return String.fromCharCodes(units);
  }

  /// Reads a null-terminated UTF-16LE string until 0x0000 or EOF.
  String readNullTerminatedUtf16Le() {
    final units = <int>[];
    while (remaining >= 2) {
      final unit = readUint16();
      if (unit == 0) break;
      units.add(unit);
    }
    return String.fromCharCodes(units);
  }

  static String decodeAscii(Uint8List bytes) =>
      ascii.decode(bytes, allowInvalid: true).replaceAll('\x00', '').trim();
}

/// Parsed PTP DeviceInfo dataset (0x1001).
class PtpDeviceInfo {
  const PtpDeviceInfo({
    required this.standardVersion,
    required this.vendorExtensionId,
    required this.vendorExtensionVersion,
    required this.vendorExtensionDesc,
    required this.functionalMode,
    required this.operationsSupported,
    required this.eventsSupported,
    required this.devicePropertiesSupported,
    required this.captureFormats,
    required this.imageFormats,
    required this.manufacturer,
    required this.model,
    required this.deviceVersion,
    required this.serialNumber,
  });

  final int standardVersion;
  final int vendorExtensionId;
  final int vendorExtensionVersion;
  final String vendorExtensionDesc;
  final int functionalMode;
  final Set<int> operationsSupported;
  final Set<int> eventsSupported;
  final Set<int> devicePropertiesSupported;
  final Set<int> captureFormats;
  final Set<int> imageFormats;
  final String manufacturer;
  final String model;
  final String deviceVersion;
  final String serialNumber;

  factory PtpDeviceInfo.parse(Uint8List data) {
    final r = PtpByteReader(data);
    final standardVersion = r.readUint16();
    final vendorExtensionId = r.readUint32();
    final vendorExtensionVersion = r.readUint16();
    final vendorExtensionDesc = r.readPtpString();
    final functionalMode = r.readUint16();
    final operations = r.readUint16Array().toSet();
    final events = r.readUint16Array().toSet();
    final props = r.readUint16Array().toSet();
    final captureFormats = r.readUint16Array().toSet();
    final imageFormats = r.readUint16Array().toSet();
    final manufacturer = r.readPtpString();
    final model = r.readPtpString();
    final deviceVersion = r.readPtpString();
    final serialNumber = r.readPtpString();

    return PtpDeviceInfo(
      standardVersion: standardVersion,
      vendorExtensionId: vendorExtensionId,
      vendorExtensionVersion: vendorExtensionVersion,
      vendorExtensionDesc: vendorExtensionDesc,
      functionalMode: functionalMode,
      operationsSupported: operations,
      eventsSupported: events,
      devicePropertiesSupported: props,
      captureFormats: captureFormats,
      imageFormats: imageFormats,
      manufacturer: manufacturer,
      model: model,
      deviceVersion: deviceVersion,
      serialNumber: serialNumber,
    );
  }
}

/// Parsed PTP StorageInfo dataset (0x1005).
class PtpStorageInfo {
  const PtpStorageInfo({
    required this.storageType,
    required this.filesystemType,
    required this.accessCapability,
    required this.maxCapacity,
    required this.freeSpaceInBytes,
    required this.freeSpaceInImages,
    required this.storageDescription,
    required this.volumeLabel,
  });

  final int storageType;
  final int filesystemType;
  final int accessCapability;
  final int maxCapacity;
  final int freeSpaceInBytes;
  final int freeSpaceInImages;
  final String storageDescription;
  final String volumeLabel;

  factory PtpStorageInfo.parse(Uint8List data) {
    final r = PtpByteReader(data);
    return PtpStorageInfo(
      storageType: r.readUint16(),
      filesystemType: r.readUint16(),
      accessCapability: r.readUint16(),
      maxCapacity: r.readUint64(),
      freeSpaceInBytes: r.readUint64(),
      freeSpaceInImages: r.readUint32(),
      storageDescription: r.readPtpString(),
      volumeLabel: r.readPtpString(),
    );
  }
}

/// Parsed PTP ObjectInfo dataset (0x1008).
class PtpObjectInfo {
  const PtpObjectInfo({
    required this.storageId,
    required this.objectFormat,
    required this.protectionStatus,
    required this.objectCompressedSize,
    required this.thumbFormat,
    required this.thumbCompressedSize,
    required this.thumbPixWidth,
    required this.thumbPixHeight,
    required this.imagePixWidth,
    required this.imagePixHeight,
    required this.imageBitDepth,
    required this.parentObject,
    required this.associationType,
    required this.sequenceNumber,
    required this.filename,
    required this.captureDate,
    required this.modificationDate,
    required this.keywords,
  });

  final int storageId;
  final int objectFormat;
  final int protectionStatus;
  final int objectCompressedSize;
  final int thumbFormat;
  final int thumbCompressedSize;
  final int thumbPixWidth;
  final int thumbPixHeight;
  final int imagePixWidth;
  final int imagePixHeight;
  final int imageBitDepth;
  final int parentObject;
  final int associationType;
  final int sequenceNumber;
  final String filename;
  final String captureDate;
  final String modificationDate;
  final String keywords;

  bool get isFolder => objectFormat == PtpObjectFormatCode.association;

  factory PtpObjectInfo.parse(Uint8List data) {
    final r = PtpByteReader(data);
    final storageId = r.readUint32();
    final objectFormat = r.readUint16();
    final protectionStatus = r.readUint16();
    final objectCompressedSize = r.readUint32();
    final thumbFormat = r.readUint16();
    final thumbCompressedSize = r.readUint32();
    final thumbPixWidth = r.readUint32();
    final thumbPixHeight = r.readUint32();
    final imagePixWidth = r.readUint32();
    final imagePixHeight = r.readUint32();
    final imageBitDepth = r.readUint32();
    final parentObject = r.readUint32();
    final associationType = r.readUint16();
    r.readUint32(); // associationDesc
    final sequenceNumber = r.readUint32();
    final filename = r.readPtpString();
    final captureDate = r.readPtpString();
    final modificationDate = r.readPtpString();
    final keywords = r.readPtpString();

    return PtpObjectInfo(
      storageId: storageId,
      objectFormat: objectFormat,
      protectionStatus: protectionStatus,
      objectCompressedSize: objectCompressedSize,
      thumbFormat: thumbFormat,
      thumbCompressedSize: thumbCompressedSize,
      thumbPixWidth: thumbPixWidth,
      thumbPixHeight: thumbPixHeight,
      imagePixWidth: imagePixWidth,
      imagePixHeight: imagePixHeight,
      imageBitDepth: imageBitDepth,
      parentObject: parentObject,
      associationType: associationType,
      sequenceNumber: sequenceNumber,
      filename: filename,
      captureDate: captureDate,
      modificationDate: modificationDate,
      keywords: keywords,
    );
  }

  /// Parses PTP ISO-8601 compact date string like `20261127T153012` or `20261127T153012.0`.
  static DateTime? parsePtpDate(String raw) {
    final clean = raw.trim();
    if (clean.length < 15 || !clean.contains('T')) return null;
    try {
      final year = int.parse(clean.substring(0, 4));
      final month = int.parse(clean.substring(4, 6));
      final day = int.parse(clean.substring(6, 8));
      final hour = int.parse(clean.substring(9, 11));
      final minute = int.parse(clean.substring(11, 13));
      final second = int.parse(clean.substring(13, 15));
      return DateTime(year, month, day, hour, minute, second);
    } catch (_) {
      return null;
    }
  }
}

/// Parsed PTP DevicePropDesc dataset (0x1014).
class PtpDevicePropDesc {
  const PtpDevicePropDesc({
    required this.propertyCode,
    required this.dataType,
    required this.isReadOnly,
    required this.factoryDefaultValue,
    required this.currentValue,
    required this.formFlag,
    required this.enumValues,
  });

  final int propertyCode;
  final int dataType;
  final bool isReadOnly;
  final Object factoryDefaultValue;
  final Object currentValue;
  final int formFlag;
  final List<Object> enumValues;

  static Uint8List encodeValue(int dataType, Object value) {
    final w = PtpByteWriter();
    switch (dataType) {
      case 0x0001: // INT8
      case 0x0002: // UINT8
        w.writeUint8((value as num).toInt());
      case 0x0003: // INT16
        w.writeInt16((value as num).toInt());
      case 0x0004: // UINT16
        w.writeUint16((value as num).toInt());
      case 0x0005: // INT32
      case 0x0006: // UINT32
        w.writeUint32((value as num).toInt());
      case 0x0007: // INT64
      case 0x0008: // UINT64
        w.writeUint64((value as num).toInt());
      case 0xFFFF: // STR
        w.writePtpString(value.toString());
      default:
        w.writeUint16((value as num).toInt());
    }
    return w.toBytes();
  }

  static Object _readTypedValue(PtpByteReader r, int dataType) {
    switch (dataType) {
      case 0x0001:
        return r.readInt8();
      case 0x0002:
        return r.readUint8();
      case 0x0003:
        return r.readInt16();
      case 0x0004:
        return r.readUint16();
      case 0x0005:
        return r.readInt32();
      case 0x0006:
        return r.readUint32();
      case 0x0007:
      case 0x0008:
        return r.readUint64();
      case 0xFFFF:
        return r.readPtpString();
      default:
        if (r.remaining >= 2) return r.readUint16();
        if (r.remaining >= 1) return r.readUint8();
        return 0;
    }
  }

  factory PtpDevicePropDesc.parse(Uint8List data) {
    final r = PtpByteReader(data);
    final propCode = r.readUint16();
    final dataType = r.readUint16();
    final getSet = r.readUint8();
    final factoryDefault = _readTypedValue(r, dataType);
    final current = _readTypedValue(r, dataType);
    final formFlag = r.hasMore ? r.readUint8() : 0;
    final enumValues = <Object>[];

    if (formFlag == 1 && r.remaining >= 6) {
      // Range form: min, max, step
      final minVal = _readTypedValue(r, dataType);
      final maxVal = _readTypedValue(r, dataType);
      final stepVal = _readTypedValue(r, dataType);
      if (minVal is int && maxVal is int && stepVal is int && stepVal > 0) {
        for (var v = minVal; v <= maxVal && enumValues.length < 128; v += stepVal) {
          enumValues.add(v);
        }
      }
    } else if (formFlag == 2 && r.remaining >= 2) {
      // Enum form: uint16 count + N values
      final count = r.readUint16();
      for (var i = 0; i < count && r.hasMore; i++) {
        enumValues.add(_readTypedValue(r, dataType));
      }
    }

    return PtpDevicePropDesc(
      propertyCode: propCode,
      dataType: dataType,
      isReadOnly: getSet == 0,
      factoryDefaultValue: factoryDefault,
      currentValue: current,
      formFlag: formFlag,
      enumValues: enumValues,
    );
  }
}
