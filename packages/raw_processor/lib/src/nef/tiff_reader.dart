import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import '../models/raw_models.dart';

/// Endian-aware TIFF/EXIF/MakerNote reader tailored for Nikon NEF files.
class NefTiffReader {
  NefTiffReader(this.bytes) : _data = ByteData.sublistView(bytes);

  final Uint8List bytes;
  final ByteData _data;

  NefMetadata parse() {
    if (bytes.length < 16) {
      throw const FormatException('NEF buffer too small');
    }

    final endian = _readEndian(0);
    final magic = _getUint16(2, endian);
    if (magic != 42) {
      throw FormatException('Invalid TIFF magic: $magic');
    }

    final ifd0Offset = _getUint32(4, endian);
    final ifd0 = _readIfd(ifd0Offset, endian, baseOffset: 0);

    var make = _readAscii(ifd0[0x010F], endian, baseOffset: 0) ?? 'Nikon';
    var model = _readAscii(ifd0[0x0110], endian, baseOffset: 0) ?? 'DSLR';

    // Collect candidate SubIFDs
    final candidateIfds = <Map<int, _IfdEntry>>[ifd0];
    final subIfdEntry = ifd0[0x014A];
    if (subIfdEntry != null) {
      final offsets = _readUint32List(subIfdEntry, endian, baseOffset: 0);
      for (final off in offsets) {
        if (off > 0 && off < bytes.length - 8) {
          candidateIfds.add(_readIfd(off, endian, baseOffset: 0));
        }
      }
    }

    // Also follow next IFD1 chain (often holds preview JPEG)
    final ifd1Offset = _readNextIfdOffset(ifd0Offset, endian, baseOffset: 0);
    if (ifd1Offset > 0 && ifd1Offset < bytes.length - 8) {
      final ifd1 = _readIfd(ifd1Offset, endian, baseOffset: 0);
      candidateIfds.add(ifd1);
      final sub1 = ifd1[0x014A];
      if (sub1 != null) {
        for (final off in _readUint32List(sub1, endian, baseOffset: 0)) {
          if (off > 0 && off < bytes.length - 8) {
            candidateIfds.add(_readIfd(off, endian, baseOffset: 0));
          }
        }
      }
    }

    // Locate largest embedded preview JPEG and primary CFA RAW IFD
    int? previewOffset;
    int? previewLength;
    Map<int, _IfdEntry>? rawIfd;
    var bestRawPixels = 0;

    for (final ifd in candidateIfds) {
      final jpgStart = _readFirstInt(ifd[0x0201], endian, baseOffset: 0);
      final jpgLen = _readFirstInt(ifd[0x0202], endian, baseOffset: 0);
      if (jpgStart != null &&
          jpgLen != null &&
          jpgStart > 0 &&
          jpgStart + jpgLen <= bytes.length &&
          jpgLen > (previewLength ?? 0)) {
        previewOffset = jpgStart;
        previewLength = jpgLen;
      }

      final photo = _readFirstInt(ifd[0x0106], endian, baseOffset: 0);
      final compression = _readFirstInt(ifd[0x0103], endian, baseOffset: 0);
      final w = _readFirstInt(ifd[0x0100], endian, baseOffset: 0) ?? 0;
      final h = _readFirstInt(ifd[0x0101], endian, baseOffset: 0) ?? 0;
      final isCfa = photo == 32803 || compression == 34713;
      if (isCfa && w * h > bestRawPixels) {
        bestRawPixels = w * h;
        rawIfd = ifd;
      }
    }

    // Parse EXIF & Nikon MakerNote
    List<double> wbMultipliers = const [1.95, 1.0, 1.0, 1.35];
    var blackLevel = 0;
    int? nefCompressionCode;
    Uint8List? linearizationBytes;

    final exifOffset = _readFirstInt(ifd0[0x8769], endian, baseOffset: 0);
    if (exifOffset != null && exifOffset > 0 && exifOffset < bytes.length - 8) {
      final exifIfd = _readIfd(exifOffset, endian, baseOffset: 0);
      final makerEntry = exifIfd[0x927C];
      if (makerEntry != null) {
        final mn = _parseNikonMakerNote(makerEntry);
        if (mn != null) {
          wbMultipliers = mn.wbMultipliers ?? wbMultipliers;
          blackLevel = mn.blackLevel ?? blackLevel;
          nefCompressionCode = mn.nefCompressionCode;
          linearizationBytes = mn.linearizationBytes;
        }
      }
    }

    if (rawIfd == null) {
      return NefMetadata(
        width: 0,
        height: 0,
        bitsPerSample: 14,
        compression: 0,
        cfaPattern: BayerPattern.rggb,
        stripOffsets: const [],
        stripByteCounts: const [],
        make: make,
        model: model,
        wbMultipliers: wbMultipliers,
        blackLevel: blackLevel,
        nefCompressionCode: nefCompressionCode,
        linearizationCurveBytes: linearizationBytes,
        embeddedPreviewOffset: previewOffset,
        embeddedPreviewLength: previewLength,
      );
    }

    final width = _readFirstInt(rawIfd[0x0100], endian, baseOffset: 0) ?? 0;
    final height = _readFirstInt(rawIfd[0x0101], endian, baseOffset: 0) ?? 0;
    final bps = _readFirstInt(rawIfd[0x0102], endian, baseOffset: 0) ?? 14;
    final compression = _readFirstInt(rawIfd[0x0103], endian, baseOffset: 0) ?? 1;
    final stripOffsets = _readUint32List(rawIfd[0x0111], endian, baseOffset: 0);
    final stripCounts = _readUint32List(rawIfd[0x0117], endian, baseOffset: 0);
    final cfaPattern = _parseCfaPattern(rawIfd[0x828E] ?? rawIfd[0x9217]);

    final whiteLevel = (1 << bps.clamp(8, 16)) - 1;

    return NefMetadata(
      width: width,
      height: height,
      bitsPerSample: bps,
      compression: compression,
      cfaPattern: cfaPattern,
      stripOffsets: stripOffsets,
      stripByteCounts: stripCounts,
      make: make,
      model: model,
      isLittleEndian: endian == Endian.little,
      wbMultipliers: wbMultipliers,
      blackLevel: blackLevel,
      whiteLevel: whiteLevel,
      nefCompressionCode: nefCompressionCode,
      linearizationCurveBytes: linearizationBytes,
      embeddedPreviewOffset: previewOffset,
      embeddedPreviewLength: previewLength,
    );
  }

  _NikonMakerNote? _parseNikonMakerNote(_IfdEntry makerEntry) {
    final start = makerEntry.valueOffset;
    if (start <= 0 || start + 18 >= bytes.length) return null;

    // Nikon MakerNote v3 begins with "Nikon\0\x02\x00\x00\x00" (10 bytes) followed by embedded TIFF header.
    final sig = ascii.decode(bytes.sublist(start, start + 5), allowInvalid: true);
    if (sig != 'Nikon') return null;

    final tiffBase = start + 10;
    if (tiffBase + 8 >= bytes.length) return null;

    final mnEndian = _readEndian(tiffBase);
    final magic = _getUint16(tiffBase + 2, mnEndian);
    if (magic != 42) return null;

    final ifdOffset = _getUint32(tiffBase + 4, mnEndian);
    final mnIfd = _readIfd(tiffBase + ifdOffset, mnEndian, baseOffset: tiffBase);

    List<double>? wb;
    final wbEntry = mnIfd[0x000C];
    if (wbEntry != null && wbEntry.count >= 4 && wbEntry.type == 5) {
      final off = tiffBase + wbEntry.valueOffset;
      if (off + 32 <= bytes.length) {
        final r = _readRational(off, mnEndian);
        final b = _readRational(off + 8, mnEndian);
        final g1 = _readRational(off + 16, mnEndian);
        final g2 = _readRational(off + 24, mnEndian);
        if (r > 0 && b > 0 && g1 > 0) {
          final g = (g1 + (g2 > 0 ? g2 : g1)) / 2.0;
          wb = [r / g, 1.0, 1.0, b / g];
        }
      }
    }

    int? blackLevel;
    final blEntry = mnIfd[0x003D];
    if (blEntry != null) {
      final vals = _readUint16List(blEntry, mnEndian, baseOffset: tiffBase);
      if (vals.isNotEmpty) {
        blackLevel = vals.reduce((a, b) => a + b) ~/ vals.length;
      }
    }

    final compCode = _readFirstInt(mnIfd[0x0093], mnEndian, baseOffset: tiffBase);
    Uint8List? linBytes;
    final linEntry = mnIfd[0x0096];
    if (linEntry != null && linEntry.count > 4) {
      final off = linEntry.byteSize <= 4
          ? linEntry.inlineOffset
          : tiffBase + linEntry.valueOffset;
      final end = min(off + linEntry.count, bytes.length);
      if (off >= 0 && end > off) {
        linBytes = Uint8List.sublistView(bytes, off, end);
      }
    }

    return _NikonMakerNote(
      wbMultipliers: wb,
      blackLevel: blackLevel,
      nefCompressionCode: compCode,
      linearizationBytes: linBytes,
    );
  }

  BayerPattern _parseCfaPattern(_IfdEntry? entry) {
    if (entry == null || entry.count < 4) return BayerPattern.rggb;
    final off = entry.byteSize <= 4 ? entry.inlineOffset : entry.valueOffset;
    if (off < 0 || off + 4 > bytes.length) return BayerPattern.rggb;
    final p0 = bytes[off];
    final p1 = bytes[off + 1];
    final p2 = bytes[off + 2];
    final p3 = bytes[off + 3];
    // 0 = R, 1 = G, 2 = B
    if (p0 == 0 && p1 == 1 && p2 == 1 && p3 == 2) return BayerPattern.rggb;
    if (p0 == 2 && p1 == 1 && p2 == 1 && p3 == 0) return BayerPattern.bggr;
    if (p0 == 1 && p1 == 0 && p2 == 2 && p3 == 1) return BayerPattern.grbg;
    if (p0 == 1 && p1 == 2 && p2 == 0 && p3 == 1) return BayerPattern.gbrg;
    return BayerPattern.rggb;
  }

  Endian _readEndian(int offset) {
    final b0 = bytes[offset];
    final b1 = bytes[offset + 1];
    if (b0 == 0x49 && b1 == 0x49) return Endian.little;
    if (b0 == 0x4D && b1 == 0x4D) return Endian.big;
    throw FormatException('Invalid TIFF byte order at $offset');
  }

  Map<int, _IfdEntry> _readIfd(
    int absOffset,
    Endian endian, {
    required int baseOffset,
  }) {
    final map = <int, _IfdEntry>{};
    if (absOffset < 0 || absOffset + 2 > bytes.length) return map;
    final count = _getUint16(absOffset, endian);
    var pos = absOffset + 2;
    for (var i = 0; i < count && pos + 12 <= bytes.length; i++) {
      final tag = _getUint16(pos, endian);
      final type = _getUint16(pos + 2, endian);
      final valCount = _getUint32(pos + 4, endian);
      final valOffset = _getUint32(pos + 8, endian);
      map[tag] = _IfdEntry(
        tag: tag,
        type: type,
        count: valCount,
        valueOffset: valOffset,
        inlineOffset: pos + 8,
        endian: endian,
        baseOffset: baseOffset,
      );
      pos += 12;
    }
    return map;
  }

  int _readNextIfdOffset(int absOffset, Endian endian, {required int baseOffset}) {
    if (absOffset < 0 || absOffset + 2 > bytes.length) return 0;
    final count = _getUint16(absOffset, endian);
    final nextPos = absOffset + 2 + count * 12;
    if (nextPos + 4 > bytes.length) return 0;
    final rel = _getUint32(nextPos, endian);
    return rel == 0 ? 0 : baseOffset + rel;
  }

  int? _readFirstInt(_IfdEntry? e, Endian endian, {required int baseOffset}) {
    if (e == null || e.count == 0) return null;
    if (e.byteSize <= 4) {
      if (e.type == 3) return _getUint16(e.inlineOffset, endian);
      if (e.type == 1) return bytes[e.inlineOffset];
      return _getUint32(e.inlineOffset, endian);
    }
    final off = baseOffset + e.valueOffset;
    if (off < 0 || off + 4 > bytes.length) return null;
    return e.type == 3 ? _getUint16(off, endian) : _getUint32(off, endian);
  }

  List<int> _readUint32List(_IfdEntry? e, Endian endian, {required int baseOffset}) {
    if (e == null || e.count == 0) return const [];
    if (e.count == 1) {
      final single = _readFirstInt(e, endian, baseOffset: baseOffset);
      return single != null ? [single] : const [];
    }
    final off = baseOffset + e.valueOffset;
    final out = <int>[];
    final step = e.type == 3 ? 2 : 4;
    for (var i = 0; i < e.count; i++) {
      final p = off + i * step;
      if (p + step > bytes.length) break;
      out.add(step == 2 ? _getUint16(p, endian) : _getUint32(p, endian));
    }
    return out;
  }

  List<int> _readUint16List(_IfdEntry e, Endian endian, {required int baseOffset}) {
    final off = e.byteSize <= 4 ? e.inlineOffset : baseOffset + e.valueOffset;
    final out = <int>[];
    for (var i = 0; i < e.count; i++) {
      final p = off + i * 2;
      if (p + 2 > bytes.length) break;
      out.add(_getUint16(p, endian));
    }
    return out;
  }

  String? _readAscii(_IfdEntry? e, Endian endian, {required int baseOffset}) {
    if (e == null || e.count == 0) return null;
    final off = e.byteSize <= 4 ? e.inlineOffset : baseOffset + e.valueOffset;
    final end = min(off + e.count, bytes.length);
    if (off < 0 || end <= off) return null;
    return ascii.decode(bytes.sublist(off, end), allowInvalid: true).replaceAll('\x00', '').trim();
  }

  double _readRational(int offset, Endian endian) {
    final num = _getUint32(offset, endian);
    final den = _getUint32(offset + 4, endian);
    if (den == 0) return 0.0;
    return num / den;
  }

  int _getUint16(int offset, Endian endian) => _data.getUint16(offset, endian);
  int _getUint32(int offset, Endian endian) => _data.getUint32(offset, endian);
}

class _IfdEntry {
  const _IfdEntry({
    required this.tag,
    required this.type,
    required this.count,
    required this.valueOffset,
    required this.inlineOffset,
    required this.endian,
    required this.baseOffset,
  });

  final int tag;
  final int type;
  final int count;
  final int valueOffset;
  final int inlineOffset;
  final Endian endian;
  final int baseOffset;

  int get byteSize {
    final unit = switch (type) {
      1 || 2 || 6 || 7 => 1,
      3 || 8 => 2,
      4 || 9 || 11 => 4,
      5 || 10 || 12 => 8,
      _ => 1,
    };
    return unit * count;
  }
}

class _NikonMakerNote {
  const _NikonMakerNote({
    this.wbMultipliers,
    this.blackLevel,
    this.nefCompressionCode,
    this.linearizationBytes,
  });

  final List<double>? wbMultipliers;
  final int? blackLevel;
  final int? nefCompressionCode;
  final Uint8List? linearizationBytes;
}
