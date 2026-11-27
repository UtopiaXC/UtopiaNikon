import 'package:camera_protocol/camera_protocol.dart';
import 'package:flutter/material.dart';

import '../../core/services/app_controller.dart';
import '../../domain/models/app_models.dart';
import '../theme/studio_theme.dart';

/// Lazy-loading thumbnail card with selection overlay and RAW/JPEG badge.
class MediaThumbTile extends StatefulWidget {
  const MediaThumbTile({
    super.key,
    required this.controller,
    required this.item,
    required this.selected,
    required this.active,
    required this.onTap,
    this.onLongPress,
  });

  final AppController controller;
  final CameraMediaObject item;
  final bool selected;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  State<MediaThumbTile> createState() => _MediaThumbTileState();
}

class _MediaThumbTileState extends State<MediaThumbTile> {
  @override
  void initState() {
    super.initState();
    widget.controller.ensureThumbnailLoaded(widget.item);
  }

  @override
  void didUpdateWidget(covariant MediaThumbTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.handle != widget.item.handle) {
      widget.controller.ensureThumbnailLoaded(widget.item);
    }
  }

  @override
  Widget build(BuildContext context) {
    final thumbBytes = widget.controller.cachedThumbnail(widget.item.handle);

    return GestureDetector(
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        decoration: BoxDecoration(
          color: StudioColors.card,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: widget.selected
                ? StudioColors.accent
                : (widget.active ? StudioColors.telemetry : StudioColors.border),
            width: widget.selected || widget.active ? 2 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (thumbBytes != null)
              Image.memory(
                thumbBytes,
                fit: BoxFit.cover,
                gaplessPlayback: true,
              )
            else
              const Center(
                child: Icon(
                  Icons.image_outlined,
                  size: 28,
                  color: StudioColors.textMuted,
                ),
              ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.fromLTRB(8, 18, 8, 6),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Color(0xCC0B0E14)],
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.item.filename,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: StudioColors.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: widget.item.isRaw
                            ? const Color(0xCCF5B700)
                            : const Color(0xCC38BDF8),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        widget.item.formatName,
                        style: const TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF0D1016),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (widget.selected)
              Positioned(
                top: 6,
                right: 6,
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: StudioColors.accent,
                  ),
                  child: const Icon(
                    Icons.check_rounded,
                    size: 15,
                    color: Color(0xFF111318),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Interactive LiveView viewport supporting tap-to-focus, AF reticle, and rule-of-thirds grid.
class LiveViewViewport extends StatelessWidget {
  const LiveViewViewport({
    super.key,
    required this.controller,
  });

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final frame = controller.latestFrame;
    final active = controller.liveViewActive;

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF07090D),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: StudioColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (frame != null)
            LayoutBuilder(
              builder: (context, constraints) {
                final fitted = _fittedImageRect(
                  containerSize: constraints.biggest,
                  imageWidth: frame.liveViewWidth.toDouble(),
                  imageHeight: frame.liveViewHeight.toDouble(),
                );
                return GestureDetector(
                  onTapDown: (details) {
                    if (!active) return;
                    final pos = details.localPosition;
                    if (!fitted.contains(pos)) return;
                    final nx = ((pos.dx - fitted.left) / fitted.width)
                        .clamp(0.05, 0.95);
                    final ny = ((pos.dy - fitted.top) / fitted.height)
                        .clamp(0.05, 0.95);
                    controller.focusAt(nx, ny);
                  },
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.memory(
                        frame.jpegBytes,
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                      ),
                      if (controller.showGridOverlay)
                        Positioned.fromRect(
                          rect: fitted,
                          child: IgnorePointer(
                            child: CustomPaint(painter: _ThirdsGridPainter()),
                          ),
                        ),
                      if (frame.afRect != null)
                        Positioned.fromRect(
                          rect: fitted,
                          child: IgnorePointer(
                            child: CustomPaint(
                              painter: _AfReticlePainter(
                                rect: frame.afRect!,
                                focused: frame.isFocused && !controller.afFailed,
                                failed: controller.afFailed,
                              ),
                            ),
                          ),
                        ),
                      if (controller.targetAfPoint != null)
                        Positioned.fromRect(
                          rect: fitted,
                          child: IgnorePointer(
                            child: CustomPaint(
                              painter: _TapTargetPainter(
                                point: controller.targetAfPoint!,
                                focusing: controller.afFocusing,
                                failed: controller.afFailed,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            )
          else
            Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    active
                        ? Icons.videocam_outlined
                        : Icons.photo_camera_outlined,
                    size: 46,
                    color: StudioColors.textMuted,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    active ? '正在接收取景画面' : '点击开启实时取景',
                    style: const TextStyle(
                      fontSize: 14,
                      color: StudioColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (!active)
                    FilledButton.icon(
                      onPressed: controller.startLiveView,
                      icon: const Icon(Icons.play_arrow_rounded, size: 18),
                      label: const Text('开启取景'),
                    ),
                ],
              ),
            ),
          Positioned(
            top: 10,
            left: 10,
            child: Row(
              children: [
                if (active)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xAA0D1016),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: StudioColors.border),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            color: StudioColors.success,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '${controller.liveViewFps} FPS',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          Positioned(
            top: 10,
            right: 10,
            child: Row(
              children: [
                Tooltip(
                  message: '九宫格参考线',
                  child: IconButton.filledTonal(
                    onPressed: controller.toggleGridOverlay,
                    icon: Icon(
                      controller.showGridOverlay
                          ? Icons.grid_on_rounded
                          : Icons.grid_off_rounded,
                      size: 18,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Tooltip(
                  message: active ? '停止实时取景' : '开启实时取景',
                  child: IconButton.filledTonal(
                    onPressed: controller.toggleLiveView,
                    icon: Icon(
                      active ? Icons.stop_rounded : Icons.play_arrow_rounded,
                      size: 18,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (controller.afStatusMessage != null)
            Positioned(
              left: 12,
              bottom: 10,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: controller.afFailed
                      ? const Color(0xCC991B1B)
                      : (controller.afFocusing
                          ? const Color(0xCC92400E)
                          : const Color(0xAA0D1016)),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: controller.afFailed
                        ? StudioColors.danger
                        : (controller.afFocusing
                            ? StudioColors.accent
                            : StudioColors.success),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      controller.afFailed
                          ? Icons.warning_amber_rounded
                          : Icons.center_focus_strong_rounded,
                      size: 14,
                      color: Colors.white,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      controller.afStatusMessage!,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (controller.liveViewError != null)
            Positioned(
              left: 12,
              right: 12,
              bottom: controller.afStatusMessage != null ? 44 : 10,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xCC7F1D1D),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  controller.liveViewError!,
                  style: const TextStyle(fontSize: 12, color: Colors.white),
                ),
              ),
            ),
        ],
      ),
    );
  }

  static Rect _fittedImageRect({
    required Size containerSize,
    required double imageWidth,
    required double imageHeight,
  }) {
    if (containerSize.isEmpty || imageWidth <= 0 || imageHeight <= 0) {
      return Offset.zero & containerSize;
    }
    final fitted = applyBoxFit(
      BoxFit.contain,
      Size(imageWidth, imageHeight),
      containerSize,
    );
    final dx = (containerSize.width - fitted.destination.width) / 2;
    final dy = (containerSize.height - fitted.destination.height) / 2;
    return Offset(dx, dy) & fitted.destination;
  }
}

class _ThirdsGridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.18)
      ..strokeWidth = 1;
    final w3 = size.width / 3;
    final h3 = size.height / 3;
    canvas.drawLine(Offset(w3, 0), Offset(w3, size.height), paint);
    canvas.drawLine(Offset(w3 * 2, 0), Offset(w3 * 2, size.height), paint);
    canvas.drawLine(Offset(0, h3), Offset(size.width, h3), paint);
    canvas.drawLine(Offset(0, h3 * 2), Offset(size.width, h3 * 2), paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _AfReticlePainter extends CustomPainter {
  const _AfReticlePainter({
    required this.rect,
    required this.focused,
    required this.failed,
  });

  final NormalizedRect rect;
  final bool focused;
  final bool failed;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = failed
          ? StudioColors.danger
          : (focused ? StudioColors.success : StudioColors.accent)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final box = Rect.fromLTWH(
      rect.left * size.width,
      rect.top * size.height,
      rect.width * size.width,
      rect.height * size.height,
    );
    canvas.drawRect(box, paint);
  }

  @override
  bool shouldRepaint(covariant _AfReticlePainter oldDelegate) =>
      oldDelegate.rect != rect ||
      oldDelegate.focused != focused ||
      oldDelegate.failed != failed;
}

class _TapTargetPainter extends CustomPainter {
  const _TapTargetPainter({
    required this.point,
    required this.focusing,
    required this.failed,
  });

  final (double, double) point;
  final bool focusing;
  final bool failed;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = point.$1 * size.width;
    final cy = point.$2 * size.height;
    const half = 22.0;
    final color = failed
        ? StudioColors.danger
        : (focusing ? StudioColors.accent : StudioColors.success);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8;

    final rect = Rect.fromCenter(
      center: Offset(cx, cy),
      width: half * 2,
      height: half * 2,
    );
    canvas.drawRect(rect, paint);
    canvas.drawCircle(Offset(cx, cy), 2.5, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _TapTargetPainter oldDelegate) =>
      oldDelegate.point != point ||
      oldDelegate.focusing != focusing ||
      oldDelegate.failed != failed;
}

/// Displays and adjusts a single camera exposure property.
class PropertyControlTile extends StatelessWidget {
  const PropertyControlTile({
    super.key,
    required this.label,
    required this.propertyId,
    required this.value,
    required this.onSelect,
  });

  final String label;
  final CameraPropertyId propertyId;
  final CameraPropertyValue? value;
  final ValueChanged<Object> onSelect;

  @override
  Widget build(BuildContext context) {
    final canEdit = value != null && !value!.isReadOnly && value!.options.isNotEmpty;

    return InkWell(
      onTap: canEdit ? () => _pickOption(context) : null,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: StudioColors.card,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: StudioColors.border),
        ),
        child: Row(
          children: [
            Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                color: StudioColors.textSecondary,
              ),
            ),
            const Spacer(),
            Text(
              value?.displayValue ?? '--',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: canEdit
                    ? StudioColors.accent
                    : StudioColors.textPrimary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            if (canEdit) ...[
              const SizedBox(width: 4),
              const Icon(
                Icons.unfold_more_rounded,
                size: 16,
                color: StudioColors.textMuted,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _pickOption(BuildContext context) async {
    final v = value;
    if (v == null) return;
    final picked = await showModalBottomSheet<Object>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                label,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
            ),
            const Divider(),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: v.options.length,
                itemBuilder: (ctx, idx) {
                  final opt = v.options[idx];
                  final isCurrent = opt.rawCode == v.rawCode;
                  return ListTile(
                    title: Text(opt.label),
                    trailing: isCurrent
                        ? const Icon(Icons.check_rounded, color: StudioColors.accent)
                        : null,
                    onTap: () => Navigator.of(ctx).pop(opt.rawCode),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
    if (picked != null) {
      onSelect(picked);
    }
  }
}

/// Shared status color & label helper for transfer jobs.
(Color, String) transferStatusBadge(TransferJobStatus status) {
  return switch (status) {
    TransferJobStatus.pending => (StudioColors.textSecondary, '等待中'),
    TransferJobStatus.downloading => (StudioColors.telemetry, '传输中'),
    TransferJobStatus.processing => (StudioColors.accent, '处理中'),
    TransferJobStatus.paused => (StudioColors.warning, '已暂停'),
    TransferJobStatus.completed => (StudioColors.success, '已完成'),
    TransferJobStatus.failed => (StudioColors.danger, '失败'),
    TransferJobStatus.cancelled => (StudioColors.textMuted, '已取消'),
  };
}

/// Battery telemetry pill supporting single body battery or MB-D15 dual-cell grip mode.
class BatteryStatusBadge extends StatelessWidget {
  const BatteryStatusBadge({
    super.key,
    required this.rawLevel,
    required this.hasGrip,
    required this.onToggleGrip,
  });

  final int? rawLevel;
  final bool hasGrip;
  final VoidCallback onToggleGrip;

  @override
  Widget build(BuildContext context) {
    final pct = (rawLevel ?? 100).clamp(0, 100);
    final Color color = pct >= 50
        ? StudioColors.success
        : (pct >= 20 ? StudioColors.warning : StudioColors.danger);
    final IconData icon = pct >= 85
        ? Icons.battery_full_rounded
        : (pct >= 60
            ? Icons.battery_5_bar_rounded
            : (pct >= 35
                ? Icons.battery_3_bar_rounded
                : (pct >= 15
                    ? Icons.battery_1_bar_rounded
                    : Icons.battery_alert_rounded)));

    return Tooltip(
      message: hasGrip
          ? 'WiFi 协议传输电量不会精准到个位，仅供参考。安装手柄时仅按阶梯上报当前供电电池余量，耗尽后自动切换下一块。点击可切换手柄标识。'
          : 'WiFi 协议传输电量不会精准到个位，仅供参考。若已安装竖拍手柄可点击切换手柄标识。',
      child: InkWell(
        onTap: onToggleGrip,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: StudioColors.card,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: StudioColors.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 4),
              Text(
                rawLevel == null ? '--' : '$pct%',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: color,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              if (hasGrip) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: const Color(0x2638BDF8),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: const Text(
                    '手柄',
                    style: TextStyle(
                      fontSize: 10,
                      color: StudioColors.telemetry,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

String formatDurationClock(int totalSeconds) {
  final mins = (totalSeconds ~/ 60).toString().padLeft(2, '0');
  final secs = (totalSeconds % 60).toString().padLeft(2, '0');
  return '$mins:$secs';
}

/// Prompts the user to confirm deleting camera media files and executes deletion.
Future<bool> confirmAndDeleteMedia(
  BuildContext context, {
  required AppController controller,
  required List<CameraMediaObject> items,
}) async {
  if (items.isEmpty) return false;
  final label = items.length == 1
      ? '确定删除相机存储中的 ${items.first.filename}？此操作不可撤销。'
      : '确定删除相机存储中的 ${items.length} 张图片？此操作不可撤销。';

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.delete_outline_rounded, color: StudioColors.danger, size: 22),
          SizedBox(width: 8),
          Text('确认删除'),
        ],
      ),
      content: Text(label),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: StudioColors.danger,
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('删除'),
        ),
      ],
    ),
  );
  if (confirmed != true) return false;

  final result = await controller.deleteMediaObjects(items);
  if (!context.mounted) return result.deletedCount > 0;

  final String message;
  if (result.errors.isEmpty) {
    message = '已从相机删除 ${result.deletedCount} 张图片';
  } else if (result.deletedCount > 0) {
    message = '已删除 ${result.deletedCount} 张，${result.errors.length} 张失败';
  } else {
    message = '删除失败：${result.errors.first}';
  }
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message)),
  );
  return result.deletedCount > 0;
}
