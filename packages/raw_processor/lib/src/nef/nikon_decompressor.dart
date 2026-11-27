import 'dart:math';
import 'dart:typed_data';

import '../models/raw_models.dart';

/// Decompresses Nikon NEF RAW pixel streams (uncompressed 12/14/16-bit and
/// Nikon Huffman lossless/lossy compressed Compression=34713).
abstract final class NikonNefDecompressor {
  static const List<List<int>> _nikonTrees = [
    // 0: 12-bit lossy
    [0, 1, 5, 1, 1, 1, 1, 1, 1, 2, 0, 0, 0, 0, 0, 0, 5, 4, 3, 6, 2, 7, 1, 0, 8, 9, 11, 10, 12],
    // 1: 12-bit lossy after split
    [0, 1, 5, 1, 1, 1, 1, 1, 1, 2, 0, 0, 0, 0, 0, 0, 0, 5, 6, 4, 7, 8, 3, 9, 2, 1, 10, 11, 12, 13, 14],
    // 2: 12-bit lossless (identical prefix distribution to 12-bit standard)
    [0, 1, 5, 1, 1, 1, 1, 1, 1, 2, 0, 0, 0, 0, 0, 0, 5, 4, 3, 6, 2, 7, 1, 0, 8, 9, 11, 10, 12],
    // 3: 14-bit lossy
    [0, 1, 4, 3, 1, 1, 1, 1, 1, 2, 0, 0, 0, 0, 0, 0, 5, 6, 4, 7, 8, 3, 9, 2, 1, 0, 10, 11, 12, 13, 14],
    // 4: 14-bit lossy after split
    [0, 1, 5, 1, 1, 1, 1, 1, 1, 1, 2, 0, 0, 0, 0, 0, 8, 0x5c, 0x4b, 0x3a, 0x29, 7, 6, 5, 4, 3, 2, 1, 0, 13, 14],
    // 5: 14-bit lossless
    [0, 1, 4, 2, 2, 3, 1, 2, 0, 0, 0, 0, 0, 0, 0, 0, 7, 6, 8, 5, 9, 4, 10, 3, 11, 12, 2, 0, 1, 13, 14],
  ];

  static DecodedBayerFrame decompress(Uint8List nefBytes, NefMetadata meta) {
    if (!meta.hasRawStream) {
      throw const FormatException('NEF has no valid CFA raw stream');
    }

    final rawStream = _assembleStrips(nefBytes, meta.stripOffsets, meta.stripByteCounts);

    if (meta.compression == 1) {
      return _decodeUncompressed(rawStream, meta);
    }
    if (meta.compression == 34713) {
      return _decodeNikonHuffman(rawStream, meta);
    }

    throw FormatException('Unsupported NEF compression mode: ${meta.compression}');
  }

  static Uint8List _assembleStrips(
    Uint8List fileBytes,
    List<int> offsets,
    List<int> counts,
  ) {
    if (offsets.length == 1 && counts.length == 1) {
      final start = offsets.first;
      final end = min(start + counts.first, fileBytes.length);
      return Uint8List.sublistView(fileBytes, start, end);
    }
    final builder = BytesBuilder(copy: false);
    final n = min(offsets.length, counts.length);
    for (var i = 0; i < n; i++) {
      final start = offsets[i];
      final end = min(start + counts[i], fileBytes.length);
      if (start >= 0 && end > start) {
        builder.add(Uint8List.sublistView(fileBytes, start, end));
      }
    }
    return builder.toBytes();
  }

  static DecodedBayerFrame _decodeUncompressed(Uint8List raw, NefMetadata meta) {
    final totalPixels = meta.width * meta.height;
    final pixels = Uint16List(totalPixels);
    final bps = meta.bitsPerSample;

    if (bps == 16) {
      final bd = ByteData.sublistView(raw);
      for (var i = 0; i < totalPixels && (i * 2 + 1) < raw.length; i++) {
        pixels[i] = bd.getUint16(i * 2, Endian.big);
      }
    } else if (bps == 14) {
      // Packed 14-bit big-endian (4 pixels = 7 bytes)
      var byteIdx = 0;
      var pixIdx = 0;
      while (pixIdx + 3 < totalPixels && byteIdx + 6 < raw.length) {
        final b0 = raw[byteIdx];
        final b1 = raw[byteIdx + 1];
        final b2 = raw[byteIdx + 2];
        final b3 = raw[byteIdx + 3];
        final b4 = raw[byteIdx + 4];
        final b5 = raw[byteIdx + 5];
        final b6 = raw[byteIdx + 6];
        pixels[pixIdx] = (b0 << 6) | (b1 >> 2);
        pixels[pixIdx + 1] = ((b1 & 0x03) << 12) | (b2 << 4) | (b3 >> 4);
        pixels[pixIdx + 2] = ((b3 & 0x0F) << 10) | (b4 << 2) | (b5 >> 6);
        pixels[pixIdx + 3] = ((b5 & 0x3F) << 8) | b6;
        byteIdx += 7;
        pixIdx += 4;
      }
    } else {
      // Packed 12-bit big-endian (2 pixels = 3 bytes)
      var byteIdx = 0;
      var pixIdx = 0;
      while (pixIdx + 1 < totalPixels && byteIdx + 2 < raw.length) {
        final b0 = raw[byteIdx];
        final b1 = raw[byteIdx + 1];
        final b2 = raw[byteIdx + 2];
        pixels[pixIdx] = (b0 << 4) | (b1 >> 4);
        pixels[pixIdx + 1] = ((b1 & 0x0F) << 8) | b2;
        byteIdx += 3;
        pixIdx += 2;
      }
    }

    return DecodedBayerFrame(
      width: meta.width,
      height: meta.height,
      bitsPerSample: bps,
      cfaPattern: meta.cfaPattern,
      pixels: pixels,
      blackLevel: meta.blackLevel,
      whiteLevel: meta.whiteLevel,
      wbMultipliers: meta.wbMultipliers,
    );
  }

  static DecodedBayerFrame _decodeNikonHuffman(Uint8List raw, NefMetadata meta) {
    final width = meta.width;
    final height = meta.height;
    final bps = meta.bitsPerSample;
    final maxVal = 1 << bps;
    final linBytes = meta.linearizationCurveBytes;

    var ver0 = 0x46;
    var ver1 = 0x46;
    final vpred = [
      [0, 0],
      [0, 0],
    ];
    final curve = Uint16List(maxVal);
    for (var i = 0; i < maxVal; i++) {
      curve[i] = i;
    }

    var split = 0;
    var treeIdx = bps == 14 ? 5 : 2;
    final headerEndian = meta.isLittleEndian ? Endian.little : Endian.big;

    if (linBytes != null && linBytes.length >= 12) {
      ver0 = linBytes[0];
      ver1 = linBytes[1];

      // Determine tree index from MakerNote version/compression flags:
      // ver0 == 0x46 ('F') or nefCompressionCode == 3 denotes lossless Nikon NEF.
      final isLossless =
          ver0 == 0x46 || ver0 == 0x49 || ver0 == 0x4A || meta.nefCompressionCode == 3;
      if (bps == 14) {
        treeIdx = isLossless ? 5 : 3;
      } else {
        treeIdx = isLossless ? 2 : 0;
      }

      // Extract initial 2x2 vertical predictors using the container TIFF endianness.
      final linData = ByteData.sublistView(linBytes);
      vpred[0][0] = linData.getUint16(2, headerEndian);
      vpred[0][1] = linData.getUint16(4, headerEndian);
      vpred[1][0] = linData.getUint16(6, headerEndian);
      vpred[1][1] = linData.getUint16(8, headerEndian);

      // Lossy Nikon NEFs store an unencrypted linearization curve when ver0 != 0x46 ('F').
      // Nikon 'F0' lossless MakerNotes store an encrypted tag block after byte 10, so keep identity LUT.
      if (!isLossless && linBytes.length >= 14) {
        final csize = linData.getUint16(10, headerEndian);
        if (csize > 1 && linBytes.length >= 12 + csize * 2) {
          if (ver0 == 0x44 && ver1 == 0x20) {
            split = linData.getUint16(12, headerEndian);
          }
          final step = max(1, maxVal ~/ max(1, csize - 1));
          for (var i = 0; i < csize; i++) {
            final idx = min(i * step, maxVal - 1);
            curve[idx] = linData.getUint16(12 + i * 2, headerEndian);
          }
          if (step > 1) {
            for (var i = 0; i < maxVal; i++) {
              final base = (i ~/ step) * step;
              final next = min(base + step, maxVal - 1);
              final rem = i - base;
              curve[i] = ((curve[base] * (step - rem) + curve[next] * rem) ~/ step);
            }
          }
        }
      }
    }

    var huff = _buildHuffmanLut(_nikonTrees[treeIdx]);
    final bitReader = _MsbBitReader(raw);
    final pixels = Uint16List(width * height);
    final hpred = [0, 0];

    for (var row = 0; row < height; row++) {
      if (split > 0 && row == split) {
        huff = _buildHuffmanLut(_nikonTrees[bps == 14 ? 4 : 1]);
      }

      for (var col = 0; col < width; col++) {
        final sym = huff.decode(bitReader);
        final len = sym & 0x0F;
        final shl = sym >> 4;
        var diff = 0;
        if (len > 0) {
          final bits = bitReader.readBits(len - shl);
          diff = ((bits << 1) | 1) << shl >> 1;
          if ((diff & (1 << (len - 1))) == 0) {
            diff -= (1 << len) - (shl == 0 ? 1 : 0);
          }
        }

        if (col < 2) {
          vpred[row & 1][col] += diff;
          hpred[col] = vpred[row & 1][col];
        } else {
          hpred[col & 1] += diff;
        }

        final predVal = hpred[col & 1].clamp(0, maxVal - 1);
        pixels[row * width + col] = curve[predVal];
      }
    }

    return DecodedBayerFrame(
      width: width,
      height: height,
      bitsPerSample: bps,
      cfaPattern: meta.cfaPattern,
      pixels: pixels,
      blackLevel: meta.blackLevel,
      whiteLevel: meta.whiteLevel,
      wbMultipliers: meta.wbMultipliers,
    );
  }

  static _HuffmanLut _buildHuffmanLut(List<int> spec) {
    final counts = spec.sublist(0, 16);
    final symbols = spec.sublist(16);
    final codes = <int, List<int>>{}; // bitLen -> [code -> symbol]
    var code = 0;
    var symIdx = 0;

    final entries = <_HuffEntry>[];
    for (var len = 1; len <= 16; len++) {
      final count = counts[len - 1];
      for (var i = 0; i < count && symIdx < symbols.length; i++) {
        entries.add(_HuffEntry(len: len, code: code, symbol: symbols[symIdx]));
        code++;
        symIdx++;
      }
      code <<= 1;
    }
    return _HuffmanLut(entries, codes);
  }
}

class _HuffEntry {
  const _HuffEntry({required this.len, required this.code, required this.symbol});
  final int len;
  final int code;
  final int symbol;
}

class _HuffmanLut {
  _HuffmanLut(List<_HuffEntry> entries, Map<int, List<int>> _) {
    // Build 16-bit prefix lookup table (size 65536) for O(1) decoding!
    _symbols = Uint8List(65536);
    _lengths = Uint8List(65536);
    for (final e in entries) {
      final shift = 16 - e.len;
      final start = e.code << shift;
      final span = 1 << shift;
      for (var i = 0; i < span; i++) {
        _symbols[start + i] = e.symbol;
        _lengths[start + i] = e.len;
      }
    }
  }

  late final Uint8List _symbols;
  late final Uint8List _lengths;

  int decode(_MsbBitReader reader) {
    final peek = reader.peek16();
    final len = _lengths[peek];
    if (len == 0) {
      reader.consume(1);
      return 0;
    }
    reader.consume(len);
    return _symbols[peek];
  }
}

class _MsbBitReader {
  _MsbBitReader(this.bytes);
  final Uint8List bytes;
  int _bytePos = 0;
  int _bitBuf = 0;
  int _bitCount = 0;

  void _fill() {
    while (_bitCount <= 24 && _bytePos < bytes.length) {
      _bitBuf = (_bitBuf << 8) | bytes[_bytePos++];
      _bitCount += 8;
    }
    while (_bitCount <= 24) {
      _bitBuf <<= 8;
      _bitCount += 8;
    }
  }

  int peek16() {
    if (_bitCount < 16) _fill();
    return (_bitBuf >> (_bitCount - 16)) & 0xFFFF;
  }

  void consume(int n) {
    _bitCount -= n;
  }

  int readBits(int n) {
    if (n == 0) return 0;
    if (_bitCount < n) _fill();
    final shift = _bitCount - n;
    final val = (_bitBuf >> shift) & ((1 << n) - 1);
    _bitCount -= n;
    return val;
  }
}
