import '../core/camera_models.dart';
import '../ptp/ptp_codec.dart';
import '../ptp/ptp_constants.dart';

/// Maps between standardized [CameraPropertyId] and Nikon/PTP device property codes + labels.
abstract final class NikonPropertyMapper {
  static int? toPtpCode(CameraPropertyId id) {
    return switch (id) {
      CameraPropertyId.batteryLevel => PtpDevicePropCode.batteryLevel,
      CameraPropertyId.iso => PtpDevicePropCode.exposureIndex,
      CameraPropertyId.aperture => PtpDevicePropCode.fNumber,
      CameraPropertyId.shutterSpeed => PtpDevicePropCode.nikonShutterSpeed,
      CameraPropertyId.exposureBias => PtpDevicePropCode.exposureBiasCompensation,
      CameraPropertyId.whiteBalance => PtpDevicePropCode.whiteBalance,
      CameraPropertyId.focusMode => PtpDevicePropCode.nikonAutofocusMode,
      CameraPropertyId.afAreaMode => PtpDevicePropCode.nikonDynamicAfArea,
      CameraPropertyId.liveViewAfMode => PtpDevicePropCode.nikonLiveViewAfFocus,
      CameraPropertyId.liveViewAfArea => PtpDevicePropCode.nikonLiveViewAfArea,
      CameraPropertyId.exposureProgram => PtpDevicePropCode.exposureProgramMode,
      CameraPropertyId.stillCaptureMode => PtpDevicePropCode.stillCaptureMode,
      CameraPropertyId.compressionSetting => PtpDevicePropCode.compressionSetting,
    };
  }

  static CameraPropertyId? fromPtpCode(int code) {
    return switch (code) {
      PtpDevicePropCode.batteryLevel => CameraPropertyId.batteryLevel,
      PtpDevicePropCode.exposureIndex => CameraPropertyId.iso,
      PtpDevicePropCode.fNumber => CameraPropertyId.aperture,
      PtpDevicePropCode.nikonShutterSpeed ||
      PtpDevicePropCode.exposureTime =>
        CameraPropertyId.shutterSpeed,
      PtpDevicePropCode.exposureBiasCompensation => CameraPropertyId.exposureBias,
      PtpDevicePropCode.whiteBalance => CameraPropertyId.whiteBalance,
      PtpDevicePropCode.nikonAutofocusMode ||
      PtpDevicePropCode.focusMode =>
        CameraPropertyId.focusMode,
      PtpDevicePropCode.nikonDynamicAfArea ||
      PtpDevicePropCode.nikonFocusArea =>
        CameraPropertyId.afAreaMode,
      PtpDevicePropCode.nikonLiveViewAfFocus => CameraPropertyId.liveViewAfMode,
      PtpDevicePropCode.nikonLiveViewAfArea => CameraPropertyId.liveViewAfArea,
      PtpDevicePropCode.exposureProgramMode => CameraPropertyId.exposureProgram,
      PtpDevicePropCode.stillCaptureMode => CameraPropertyId.stillCaptureMode,
      PtpDevicePropCode.compressionSetting => CameraPropertyId.compressionSetting,
      _ => null,
    };
  }

  static CameraPropertyValue toPropertyValue(
    CameraPropertyId id,
    PtpDevicePropDesc desc,
  ) {
    final options = desc.enumValues
        .map(
          (val) => CameraPropertyOption(
            rawCode: val,
            label: formatValue(id, val, propertyCode: desc.propertyCode),
          ),
        )
        .toList();

    return CameraPropertyValue(
      id: id,
      rawCode: desc.currentValue,
      displayValue: formatValue(
        id,
        desc.currentValue,
        propertyCode: desc.propertyCode,
      ),
      options: options,
      isReadOnly: desc.isReadOnly,
    );
  }

  static String formatValue(
    CameraPropertyId id,
    Object raw, {
    int? propertyCode,
  }) {
    if (raw is! int) return raw.toString();

    return switch (id) {
      CameraPropertyId.batteryLevel => '$raw%',
      CameraPropertyId.iso => raw == 0xFFFF ? 'Auto' : 'ISO $raw',
      CameraPropertyId.aperture => 'f/${(raw / 100.0).toStringAsFixed(raw % 100 == 0 ? 0 : 1)}',
      CameraPropertyId.shutterSpeed => _formatShutter(raw),
      CameraPropertyId.exposureBias => _formatBias(raw),
      CameraPropertyId.whiteBalance => _formatWb(raw),
      CameraPropertyId.focusMode => _formatFocusMode(raw, propertyCode: propertyCode),
      CameraPropertyId.afAreaMode => _formatAfAreaMode(raw),
      CameraPropertyId.liveViewAfMode => _formatLiveViewAfMode(raw),
      CameraPropertyId.liveViewAfArea => _formatLiveViewAfArea(raw),
      CameraPropertyId.exposureProgram => _formatExposureProgram(raw),
      CameraPropertyId.stillCaptureMode => _formatCaptureMode(raw),
      CameraPropertyId.compressionSetting => _formatCompression(raw),
    };
  }

  static String _formatShutter(int raw) {
    // Nikon 0xD100 encodes numerator (upper 16 bits) / denominator (lower 16 bits)
    if (raw == 0xFFFFFFFF) return 'Bulb';
    if (raw == 0xFFFFFFFE) return 'Time';
    final num = (raw >> 16) & 0xFFFF;
    final den = raw & 0xFFFF;
    if (den > 0 && num > 0) {
      if (num >= den) {
        final sec = num / den;
        return '${sec == sec.roundToDouble() ? sec.toInt() : sec.toStringAsFixed(1)}s';
      }
      return '$num/${den}s';
    }
    // Fallback for standard PTP ExposureTime (0.0001s units)
    if (raw >= 10000) {
      final sec = raw / 10000.0;
      return '${sec == sec.roundToDouble() ? sec.toInt() : sec.toStringAsFixed(1)}s';
    }
    if (raw > 0) {
      final denom = (10000 / raw).round();
      return '1/${denom}s';
    }
    return 'Auto';
  }

  static String _formatBias(int raw) {
    // PTP ExposureBiasCompensation is in 0.001 EV units (e.g. -1000 = -1.0 EV)
    if (raw == 0) return '0.0 EV';
    final ev = raw / 1000.0;
    final sign = ev > 0 ? '+' : '';
    return '$sign${ev.toStringAsFixed(1)} EV';
  }

  static String _formatWb(int raw) {
    return switch (raw) {
      0x0002 => 'Auto',
      0x0004 => 'Daylight',
      0x0005 => 'Fluorescent',
      0x0006 => 'Incandescent',
      0x0007 => 'Flash',
      0x8010 => 'Cloudy',
      0x8011 => 'Shade',
      0x8012 => 'Preset',
      0x8013 => 'Kelvin',
      _ => 'WB $raw',
    };
  }

  static String _formatFocusMode(int raw, {int? propertyCode}) {
    if (propertyCode == PtpDevicePropCode.focusMode) {
      return switch (raw) {
        0x0001 => 'MF',
        0x8010 => 'AF-S',
        0x8011 => 'AF-C',
        0x8012 => 'AF-A',
        0x8013 => 'AF-F',
        _ => 'AF $raw',
      };
    }
    return switch (raw) {
      0 => 'AF-S',
      1 => 'AF-C',
      2 => 'AF-A',
      3 => 'MF (固定)',
      4 => 'MF',
      0x8010 => 'AF-S',
      0x8011 => 'AF-C',
      0x8012 => 'AF-A',
      0x8013 => 'AF-F',
      _ => 'AF $raw',
    };
  }

  static String _formatAfAreaMode(int raw) {
    return switch (raw) {
      0 => 'd9',
      1 => 'd21',
      2 => 'd51',
      3 => 'd51 3D',
      4 => 'Auto',
      _ => '区域 $raw',
    };
  }

  static String _formatLiveViewAfMode(int raw) {
    return switch (raw) {
      0 => 'AF-S',
      1 => 'AF-F',
      2 => 'MF',
      3 => 'MF',
      _ => 'LV-AF $raw',
    };
  }

  static String _formatLiveViewAfArea(int raw) {
    return switch (raw) {
      0 => '人脸优先',
      1 => '宽区域',
      2 => '标准区域',
      3 => '主体跟踪',
      _ => 'LV区域 $raw',
    };
  }

  static String _formatExposureProgram(int raw) {
    return switch (raw) {
      0x0001 => 'M',
      0x0002 => 'P',
      0x0003 => 'A',
      0x0004 => 'S',
      0x8010 => 'Auto',
      0x8011 => 'Portrait',
      0x8012 => 'Landscape',
      0x8016 => 'Scene',
      0x8050 => 'U1',
      0x8051 => 'U2',
      _ => 'Mode $raw',
    };
  }

  static String _formatCaptureMode(int raw) {
    return switch (raw) {
      0x0001 => 'Single',
      0x0002 => 'Continuous',
      0x8010 => 'Continuous Low',
      0x8011 => 'Continuous High',
      0x8012 => 'Self Timer',
      0x8013 => 'Mirror Up',
      0x8014 => 'Quiet',
      _ => 'Drive $raw',
    };
  }

  static String _formatCompression(int raw) {
    return switch (raw) {
      0 => 'JPEG Basic',
      1 => 'JPEG Normal',
      2 => 'JPEG Fine',
      4 => 'NEF RAW',
      5 => 'NEF + Basic',
      6 => 'NEF + Normal',
      7 => 'NEF + Fine',
      _ => 'Quality $raw',
    };
  }
}
