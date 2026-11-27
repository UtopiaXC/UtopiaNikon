import 'dart:math';
import 'dart:typed_data';

import '../core/camera_models.dart';

/// Parses Nikon DSLR LiveView payload returned by `0x9203` (GetLiveViewImage).
///
/// Nikon EXPEED 3/4 DSLRs (including D7200) prepend a metadata header (typically 384
/// or 512 bytes) before the JPEG stream (`0xFF 0xD8`).
abstract final class NikonLiveViewParser {
  static LiveViewFrame? parse(Uint8List payload) {
    if (payload.length < 128) return null;

    // Locate JPEG Start-Of-Image (FF D8 FF).
    var jpegOffset = -1;
    final scanEnd = min(payload.length - 3, 1024);
    for (var i = 64; i < scanEnd; i++) {
      if (payload[i] == 0xFF && payload[i + 1] == 0xD8 && payload[i + 2] == 0xFF) {
        jpegOffset = i;
        break;
      }
    }
    if (jpegOffset < 0) return null;

    final jpegBytes = Uint8List.sublistView(payload, jpegOffset);

    NormalizedRect? afRect;
    var lvWidth = 640;
    var lvHeight = 426;
    var isFocused = false;
    var isAfActive = false;
    var rotationDegrees = 0;

    if (jpegOffset >= 64) {
      final header = ByteData.sublistView(payload, 0, jpegOffset);
      // Nikon EXPEED3/4 LiveView header uses big-endian dimensions & AF frame coordinates.
      final parsedW = header.getUint16(0, Endian.big);
      final parsedH = header.getUint16(2, Endian.big);
      if (parsedW >= 160 && parsedW <= 4096 && parsedH >= 120 && parsedH <= 4096) {
        lvWidth = parsedW;
        lvHeight = parsedH;
      }
      final afWidth = header.getUint16(16, Endian.big);
      final afHeight = header.getUint16(18, Endian.big);
      final afCenterX = header.getUint16(20, Endian.big);
      final afCenterY = header.getUint16(22, Endian.big);
      final focusStateByte = header.getUint8(28);
      final rotationByte = header.getUint8(31);

      if (lvWidth > 0 && lvHeight > 0 && afWidth > 0 && afHeight > 0 && afCenterX <= lvWidth && afCenterY <= lvHeight) {
        final left = ((afCenterX - afWidth / 2) / lvWidth).clamp(0.0, 1.0);
        final top = ((afCenterY - afHeight / 2) / lvHeight).clamp(0.0, 1.0);
        final width = (afWidth / lvWidth).clamp(0.02, 1.0 - left);
        final height = (afHeight / lvHeight).clamp(0.02, 1.0 - top);
        afRect = NormalizedRect(left: left, top: top, width: width, height: height);
      }

      isAfActive = focusStateByte != 0;
      isFocused = focusStateByte == 2 || focusStateByte == 1;
      rotationDegrees = switch (rotationByte) {
        1 => 90,
        2 => 270,
        3 => 180,
        _ => 0,
      };
    }

    return LiveViewFrame(
      jpegBytes: jpegBytes,
      afRect: afRect,
      liveViewWidth: lvWidth,
      liveViewHeight: lvHeight,
      isFocused: isFocused,
      isAfActive: isAfActive,
      rotationDegrees: rotationDegrees,
      capturedAt: DateTime.now(),
    );
  }
}
