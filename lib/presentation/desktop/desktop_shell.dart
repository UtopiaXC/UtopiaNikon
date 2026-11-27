import 'package:camera_protocol/camera_protocol.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/services/app_controller.dart';
import '../../domain/models/app_models.dart';
import '../shared/camera_widgets.dart';
import '../shared/export_dialog.dart';
import '../shared/raw_preview_dialog.dart';
import '../theme/studio_theme.dart';

/// Dedicated Desktop studio layout (Windows, macOS, Linux):
/// Left NavigationRail + Top Telemetry Bar + Multi-Pane Workspace + Inspector.
class DesktopShell extends StatefulWidget {
  const DesktopShell({
    super.key,
    required this.controller,
  });

  final AppController controller;

  @override
  State<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends State<DesktopShell> {
  int _tabIndex = 0;
  CameraMediaObject? _inspectedObject;

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;

    return ListenableBuilder(
      listenable: Listenable.merge([c, c.transferManager, c.shutterController]),
      builder: (context, _) {
        final activeTransfers = c.transferManager.activeCount;
        final identity = c.session?.identity;
        final batteryRaw = c.properties[CameraPropertyId.batteryLevel]?.rawCode;
        final batteryInt = batteryRaw is int ? batteryRaw : null;

        return Scaffold(
          backgroundColor: StudioColors.canvas,
          body: Column(
            children: [
              // Top Telemetry Bar
              Container(
                height: 52,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: const BoxDecoration(
                  color: StudioColors.surface,
                  border: Border(bottom: BorderSide(color: StudioColors.border)),
                ),
                child: Row(
                  children: [
                    ClipOval(
                      child: Image.asset(
                        'assets/images/ic_windows.png',
                        width: 24,
                        height: 24,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      identity?.model ?? 'Nikon DSLR',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0x2222C55E),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.wifi_rounded,
                            size: 14,
                            color: StudioColors.success,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            c.session?.endpoint.interfaceName ?? 'Wi-Fi',
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: StudioColors.success,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Spacer(),
                    Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: BatteryStatusBadge(
                        rawLevel: batteryInt,
                        hasGrip: c.hasBatteryGrip,
                        onToggleGrip: c.toggleBatteryGrip,
                      ),
                    ),
                    Tooltip(
                      message: '刷新相机参数与相册',
                      child: IconButton(
                        onPressed: () {
                          c.refreshProperties();
                          c.refreshStoragesAndGallery();
                        },
                        icon: const Icon(Icons.refresh_rounded, size: 19),
                      ),
                    ),
                    Tooltip(
                      message: '断开连接',
                      child: IconButton(
                        onPressed: c.disconnectManually,
                        icon: const Icon(
                          Icons.link_off_rounded,
                          size: 19,
                          color: StudioColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Row(
                  children: [
                    NavigationRail(
                      selectedIndex: _tabIndex,
                      onDestinationSelected: (idx) {
                        setState(() => _tabIndex = idx);
                        c.setWorkspaceTab(idx);
                      },
                      labelType: NavigationRailLabelType.all,
                      destinations: [
                        const NavigationRailDestination(
                          icon: Icon(Icons.photo_library_outlined),
                          selectedIcon: Icon(Icons.photo_library_rounded),
                          label: Text('相册'),
                        ),
                        const NavigationRailDestination(
                          icon: Icon(Icons.center_focus_strong_outlined),
                          selectedIcon: Icon(Icons.center_focus_strong_rounded),
                          label: Text('预览'),
                        ),
                        const NavigationRailDestination(
                          icon: Icon(Icons.shutter_speed_outlined),
                          selectedIcon: Icon(Icons.shutter_speed_rounded),
                          label: Text('快门线'),
                        ),
                        NavigationRailDestination(
                          icon: Badge(
                            isLabelVisible: activeTransfers > 0,
                            label: Text('$activeTransfers'),
                            child: const Icon(Icons.downloading_outlined),
                          ),
                          selectedIcon: Badge(
                            isLabelVisible: activeTransfers > 0,
                            label: Text('$activeTransfers'),
                            child: const Icon(Icons.downloading_rounded),
                          ),
                          label: const Text('传输'),
                        ),
                      ],
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(
                      child: IndexedStack(
                        index: _tabIndex,
                        children: [
                          _DesktopGalleryWorkspace(
                            controller: c,
                            inspected: _inspectedObject,
                            onInspect: (obj) => setState(() => _inspectedObject = obj),
                          ),
                          _DesktopLiveViewWorkspace(controller: c),
                          _DesktopShutterWorkspace(controller: c),
                          _DesktopTransfersWorkspace(controller: c),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _DesktopGalleryWorkspace extends StatelessWidget {
  const _DesktopGalleryWorkspace({
    required this.controller,
    required this.inspected,
    required this.onInspect,
  });

  final AppController controller;
  final CameraMediaObject? inspected;
  final ValueChanged<CameraMediaObject?> onInspect;

  @override
  Widget build(BuildContext context) {
    final items = controller.mediaObjects;
    final selectedCount = controller.selectedHandles.length;
    final activeInspected = inspected != null &&
            controller.allMediaObjects.any((m) => m.handle == inspected!.handle)
        ? inspected
        : null;

    return Row(
      children: [
        Expanded(
          child: Column(
            children: [
              // Toolbar
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: const BoxDecoration(
                  border: Border(bottom: BorderSide(color: StudioColors.border)),
                ),
                child: Row(
                  children: [
                    if (controller.storages.isNotEmpty)
                      DropdownButton<int>(
                        value: controller.selectedStorageId,
                        underline: const SizedBox.shrink(),
                        items: controller.storages
                            .map(
                              (s) => DropdownMenuItem(
                                value: s.storageId,
                                child: Text('${s.label} (${formatByteSize(s.freeBytes)})'),
                              ),
                            )
                            .toList(),
                        onChanged: (id) {
                          if (id != null) controller.selectStorage(id);
                        },
                      ),
                    const SizedBox(width: 14),
                    SegmentedButton<MediaFilterType>(
                      segments: const [
                        ButtonSegment(value: MediaFilterType.all, label: Text('全部')),
                        ButtonSegment(value: MediaFilterType.jpegOnly, label: Text('JPEG')),
                        ButtonSegment(value: MediaFilterType.rawOnly, label: Text('RAW')),
                      ],
                      selected: {controller.mediaFilter},
                      onSelectionChanged: (s) => controller.setMediaFilter(s.first),
                    ),
                    const Spacer(),
                    if (selectedCount > 0) ...[
                      Text(
                        '已选 $selectedCount 项',
                        style: const TextStyle(
                          fontSize: 13,
                          color: StudioColors.accent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(width: 10),
                      OutlinedButton(
                        onPressed: controller.clearSelection,
                        child: const Text('取消'),
                      ),
                      const SizedBox(width: 8),
                      Tooltip(
                        message: '同步删除相机存储卡中的选中图片',
                        child: OutlinedButton.icon(
                          onPressed: (!controller.canDeleteFromCamera || controller.deletingMedia)
                              ? null
                              : () async {
                                  final selectedItems = controller.allMediaObjects
                                      .where((m) => controller.selectedHandles.contains(m.handle))
                                      .toList();
                                  await confirmAndDeleteMedia(
                                    context,
                                    controller: controller,
                                    items: selectedItems,
                                  );
                                },
                          style: OutlinedButton.styleFrom(
                            foregroundColor: StudioColors.danger,
                          ),
                          icon: const Icon(Icons.delete_outline_rounded, size: 18),
                          label: const Text('删除'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.icon(
                        onPressed: () async {
                          final selectedItems = controller.allMediaObjects
                              .where((m) => controller.selectedHandles.contains(m.handle))
                              .toList();
                          final hasRaw = selectedItems.any((m) => m.isRaw);
                          final cfg = await showExportConfigDialog(
                            context,
                            controller: controller,
                            includesRaw: hasRaw,
                            itemCount: selectedItems.length,
                          );
                          if (cfg != null) {
                            await controller.exportSelected(overrideTarget: cfg);
                          }
                        },
                        icon: const Icon(Icons.download_rounded, size: 18),
                        label: const Text('批量导出'),
                      ),
                    ] else
                      OutlinedButton.icon(
                        onPressed: items.isEmpty ? null : controller.selectAllVisible,
                        icon: const Icon(Icons.select_all_rounded, size: 18),
                        label: const Text('全选'),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: controller.loadingGallery && items.isEmpty
                    ? const Center(child: CircularProgressIndicator())
                    : (items.isEmpty
                        ? const Center(
                            child: Text(
                              '存储卡暂无照片',
                              style: TextStyle(color: StudioColors.textSecondary),
                            ),
                          )
                        : GridView.builder(
                            padding: const EdgeInsets.all(16),
                            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                              maxCrossAxisExtent: 190,
                              mainAxisSpacing: 12,
                              crossAxisSpacing: 12,
                              childAspectRatio: 1.18,
                            ),
                            itemCount: items.length,
                            itemBuilder: (ctx, idx) {
                              final item = items[idx];
                              final isSelected =
                                  controller.selectedHandles.contains(item.handle);
                              final isInspected = activeInspected?.handle == item.handle;
                              return MediaThumbTile(
                                controller: controller,
                                item: item,
                                selected: isSelected,
                                active: isInspected,
                                onTap: () {
                                  if (selectedCount > 0) {
                                    controller.toggleSelection(item.handle);
                                  } else {
                                    onInspect(item);
                                  }
                                },
                                onLongPress: () => controller.toggleSelection(item.handle),
                              );
                            },
                          )),
              ),
            ],
          ),
        ),
        if (activeInspected != null) ...[
          const VerticalDivider(width: 1),
          SizedBox(
            width: 300,
            child: _DesktopPhotoInspector(
              controller: controller,
              item: activeInspected,
              onToggleSelect: () => controller.toggleSelection(activeInspected.handle),
              onDeleted: () => onInspect(null),
            ),
          ),
        ],
      ],
    );
  }
}

class _DesktopPhotoInspector extends StatelessWidget {
  const _DesktopPhotoInspector({
    required this.controller,
    required this.item,
    required this.onToggleSelect,
    required this.onDeleted,
  });

  final AppController controller;
  final CameraMediaObject item;
  final VoidCallback onToggleSelect;
  final VoidCallback onDeleted;

  @override
  Widget build(BuildContext context) {
    final thumb = controller.cachedThumbnail(item.handle);
    final isSelected = controller.selectedHandles.contains(item.handle);

    return Container(
      color: StudioColors.surface,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: AspectRatio(
              aspectRatio: 3 / 2,
              child: Container(
                color: StudioColors.canvas,
                child: thumb != null
                    ? Image.memory(thumb, fit: BoxFit.cover)
                    : const Icon(Icons.image_outlined, size: 36),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            item.filename,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          _MetaRow('格式', item.formatName),
          _MetaRow('体积', formatByteSize(item.fileSize)),
          _MetaRow(
            '尺寸',
            item.width > 0 ? '${item.width} x ${item.height}' : '--',
          ),
          _MetaRow(
            '时间',
            item.capturedAt != null
                ? DateFormat('yyyy-MM-dd HH:mm').format(item.capturedAt!)
                : '--',
          ),
          const Spacer(),
          if (item.isRaw) ...[
            Tooltip(
              message: '使用内置算法执行 RAW解算并实时调节白平衡与曝光',
              child: OutlinedButton.icon(
                onPressed: () => showRawDemosaicPreviewDialog(
                  context,
                  controller: controller,
                  mediaObject: item,
                ),
                icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
                label: const Text('RAW解算'),
              ),
            ),
            const SizedBox(height: 8),
          ],
          OutlinedButton.icon(
            onPressed: onToggleSelect,
            icon: Icon(
              isSelected ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
              size: 18,
            ),
            label: Text(isSelected ? '取消选中' : '加入批量'),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: () async {
              final cfg = await showExportConfigDialog(
                context,
                controller: controller,
                includesRaw: item.isRaw,
                itemCount: 1,
              );
              if (cfg != null) {
                await controller.exportSingle(item, overrideTarget: cfg);
              }
            },
            icon: const Icon(Icons.download_rounded, size: 18),
            label: const Text('导出'),
          ),
          const SizedBox(height: 8),
          Tooltip(
            message: '同步删除相机存储卡中的该图片',
            child: OutlinedButton.icon(
              onPressed: (!controller.canDeleteFromCamera || controller.deletingMedia)
                  ? null
                  : () async {
                      final ok = await confirmAndDeleteMedia(
                        context,
                        controller: controller,
                        items: [item],
                      );
                      if (ok) onDeleted();
                    },
              style: OutlinedButton.styleFrom(
                foregroundColor: StudioColors.danger,
              ),
              icon: const Icon(Icons.delete_outline_rounded, size: 18),
              label: const Text('删除'),
            ),
          ),
        ],
      ),
    );
  }
}

class _MetaRow extends StatelessWidget {
  const _MetaRow(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 12, color: StudioColors.textSecondary),
          ),
          const Spacer(),
          Text(
            value,
            style: const TextStyle(
              fontSize: 12.5,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _DesktopLiveViewWorkspace extends StatelessWidget {
  const _DesktopLiveViewWorkspace({required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final props = controller.properties;
    return Row(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: LiveViewViewport(controller: controller),
          ),
        ),
        const VerticalDivider(width: 1),
        Container(
          width: 300,
          color: StudioColors.surface,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                    value: false,
                    icon: Icon(Icons.photo_camera_outlined, size: 16),
                    label: Text('照片'),
                  ),
                  ButtonSegment(
                    value: true,
                    icon: Icon(Icons.videocam_outlined, size: 16),
                    label: Text('视频'),
                  ),
                ],
                selected: {controller.liveViewMovieMode},
                onSelectionChanged: (s) =>
                    controller.setLiveViewMovieMode(s.first),
              ),
              const SizedBox(height: 12),
              if (controller.isRecordingVideo) ...[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0x26EF4444),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: StudioColors.danger),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(
                        Icons.fiber_manual_record_rounded,
                        size: 14,
                        color: StudioColors.danger,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'REC ${formatDurationClock(controller.videoElapsedSeconds)}',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: StudioColors.danger,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],
              const Text(
                '曝光参数',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: ListView(
                  children: [
                    PropertyControlTile(
                      label: '模式',
                      propertyId: CameraPropertyId.exposureProgram,
                      value: props[CameraPropertyId.exposureProgram],
                      onSelect: (v) => controller.setCameraProperty(
                        CameraPropertyId.exposureProgram,
                        v,
                      ),
                    ),
                    const SizedBox(height: 8),
                    PropertyControlTile(
                      label: '快门',
                      propertyId: CameraPropertyId.shutterSpeed,
                      value: props[CameraPropertyId.shutterSpeed],
                      onSelect: (v) => controller.setCameraProperty(
                        CameraPropertyId.shutterSpeed,
                        v,
                      ),
                    ),
                    const SizedBox(height: 8),
                    PropertyControlTile(
                      label: '光圈',
                      propertyId: CameraPropertyId.aperture,
                      value: props[CameraPropertyId.aperture],
                      onSelect: (v) => controller.setCameraProperty(
                        CameraPropertyId.aperture,
                        v,
                      ),
                    ),
                    const SizedBox(height: 8),
                    PropertyControlTile(
                      label: '感光度',
                      propertyId: CameraPropertyId.iso,
                      value: props[CameraPropertyId.iso],
                      onSelect: (v) => controller.setCameraProperty(
                        CameraPropertyId.iso,
                        v,
                      ),
                    ),
                    const SizedBox(height: 8),
                    PropertyControlTile(
                      label: '曝光补偿',
                      propertyId: CameraPropertyId.exposureBias,
                      value: props[CameraPropertyId.exposureBias],
                      onSelect: (v) => controller.setCameraProperty(
                        CameraPropertyId.exposureBias,
                        v,
                      ),
                    ),
                    const SizedBox(height: 8),
                    PropertyControlTile(
                      label: '白平衡',
                      propertyId: CameraPropertyId.whiteBalance,
                      value: props[CameraPropertyId.whiteBalance],
                      onSelect: (v) => controller.setCameraProperty(
                        CameraPropertyId.whiteBalance,
                        v,
                      ),
                    ),
                    const SizedBox(height: 8),
                    PropertyControlTile(
                      label: '对焦模式',
                      propertyId: CameraPropertyId.focusMode,
                      value: props[CameraPropertyId.focusMode],
                      onSelect: (v) => controller.setCameraProperty(
                        CameraPropertyId.focusMode,
                        v,
                      ),
                    ),
                    const SizedBox(height: 8),
                    PropertyControlTile(
                      label: '动态区域',
                      propertyId: CameraPropertyId.afAreaMode,
                      value: props[CameraPropertyId.afAreaMode],
                      onSelect: (v) => controller.setCameraProperty(
                        CameraPropertyId.afAreaMode,
                        v,
                      ),
                    ),
                    const SizedBox(height: 8),
                    PropertyControlTile(
                      label: '取景对焦',
                      propertyId: CameraPropertyId.liveViewAfMode,
                      value: props[CameraPropertyId.liveViewAfMode],
                      onSelect: (v) => controller.setCameraProperty(
                        CameraPropertyId.liveViewAfMode,
                        v,
                      ),
                    ),
                    const SizedBox(height: 8),
                    PropertyControlTile(
                      label: '取景区域',
                      propertyId: CameraPropertyId.liveViewAfArea,
                      value: props[CameraPropertyId.liveViewAfArea],
                      onSelect: (v) => controller.setCameraProperty(
                        CameraPropertyId.liveViewAfArea,
                        v,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Tooltip(
                      message: '设为 AF-S 单次对焦与标准单点区域，点击左侧画面即可指定对焦点',
                      child: OutlinedButton.icon(
                        onPressed: controller.setSinglePointAfPreset,
                        icon: const Icon(Icons.my_location_rounded, size: 17),
                        label: const Text('单次单点'),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => controller.focusAt(0.5, 0.5),
                      icon: const Icon(Icons.center_focus_weak_rounded, size: 18),
                      label: const Text('对焦'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: controller.liveViewMovieMode
                        ? FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: controller.isRecordingVideo
                                  ? StudioColors.danger
                                  : StudioColors.accent,
                            ),
                            onPressed: controller.toggleVideoRecording,
                            icon: Icon(
                              controller.isRecordingVideo
                                  ? Icons.stop_rounded
                                  : Icons.fiber_manual_record_rounded,
                              size: 18,
                            ),
                            label: Text(
                              controller.isRecordingVideo ? '停止录像' : '开始录像',
                            ),
                          )
                        : FilledButton.icon(
                            onPressed: controller.captureFromLiveView,
                            icon: const Icon(Icons.camera_rounded, size: 18),
                            label: const Text('拍摄'),
                          ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DesktopShutterWorkspace extends StatelessWidget {
  const _DesktopShutterWorkspace({required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final s = controller.shutterController;

    return Row(
      children: [
        Expanded(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SegmentedButton<ShutterTriggerMode>(
                      segments: const [
                        ButtonSegment(value: ShutterTriggerMode.single, label: Text('单张')),
                        ButtonSegment(value: ShutterTriggerMode.delayed, label: Text('定时')),
                        ButtonSegment(value: ShutterTriggerMode.interval, label: Text('间隔')),
                        ButtonSegment(value: ShutterTriggerMode.burst, label: Text('连拍')),
                        ButtonSegment(value: ShutterTriggerMode.video, label: Text('视频')),
                      ],
                      selected: {s.mode},
                      onSelectionChanged: (set) => s.setMode(set.first),
                    ),
                    const SizedBox(height: 28),
                    GestureDetector(
                      onTap: s.isRunning ? s.stop : s.start,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        width: 168,
                        height: 168,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: s.isRunning
                              ? const Color(0x2AEF4444)
                              : (s.mode == ShutterTriggerMode.video
                                  ? const Color(0x1FEF4444)
                                  : const Color(0x1FF5B700)),
                          border: Border.all(
                            color: s.isRunning || s.mode == ShutterTriggerMode.video
                                ? StudioColors.danger
                                : StudioColors.accent,
                            width: 3,
                          ),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              s.isRunning
                                  ? Icons.stop_rounded
                                  : (s.mode == ShutterTriggerMode.video
                                      ? Icons.videocam_rounded
                                      : Icons.camera_rounded),
                              size: 46,
                              color: s.isRunning || s.mode == ShutterTriggerMode.video
                                  ? StudioColors.danger
                                  : StudioColors.accent,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              s.isRunning
                                  ? (s.isRecordingVideo
                                      ? formatDurationClock(s.videoElapsedSeconds)
                                      : (s.countdownSeconds > 0
                                          ? '${s.countdownSeconds}s'
                                          : '停止'))
                                  : (s.mode == ShutterTriggerMode.video
                                      ? '开始录像'
                                      : '按下快门'),
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      '${s.statusLabel}  ·  已拍 ${s.shotsCaptured} 张',
                      style: const TextStyle(
                        fontSize: 13.5,
                        color: StudioColors.textSecondary,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 14),
                    OutlinedButton.icon(
                      onPressed: s.isRunning ? null : s.triggerHalfPressAf,
                      icon: const Icon(Icons.adjust_rounded, size: 18),
                      label: const Text('半按对焦'),
                    ),
                    if (s.lastError != null) ...[
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0x1FEF4444),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0x55EF4444)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.warning_amber_rounded,
                              size: 17,
                              color: StudioColors.danger,
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                s.lastError!,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: StudioColors.danger,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
        const VerticalDivider(width: 1),
        Container(
          width: 320,
          color: StudioColors.surface,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '参数设置',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 12),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('拍前对焦', style: TextStyle(fontSize: 13)),
                value: s.afBeforeShot,
                onChanged: s.isRunning ? null : s.setAfBeforeShot,
              ),
              if (s.mode == ShutterTriggerMode.delayed ||
                  s.mode == ShutterTriggerMode.interval)
                _StepperRow(
                  label: '延迟秒数',
                  value: s.delaySeconds,
                  suffix: 's',
                  onMinus: s.isRunning
                      ? null
                      : () => s.setDelaySeconds(s.delaySeconds - 1),
                  onPlus: s.isRunning
                      ? null
                      : () => s.setDelaySeconds(s.delaySeconds + 1),
                ),
              if (s.mode == ShutterTriggerMode.interval)
                _StepperRow(
                  label: '间隔秒数',
                  value: s.intervalSeconds,
                  suffix: 's',
                  onMinus: s.isRunning
                      ? null
                      : () => s.setIntervalSeconds(s.intervalSeconds - 1),
                  onPlus: s.isRunning
                      ? null
                      : () => s.setIntervalSeconds(s.intervalSeconds + 1),
                ),
              if (s.mode == ShutterTriggerMode.video)
                _StepperRow(
                  label: '录像秒数',
                  value: s.videoDurationSeconds,
                  suffix: s.videoDurationSeconds == 0 ? '手动' : 's',
                  onMinus: s.isRunning
                      ? null
                      : () => s.setVideoDurationSeconds(
                            s.videoDurationSeconds - 5,
                          ),
                  onPlus: s.isRunning
                      ? null
                      : () => s.setVideoDurationSeconds(
                            s.videoDurationSeconds + 5,
                          ),
                ),
              if (s.mode == ShutterTriggerMode.interval ||
                  s.mode == ShutterTriggerMode.burst) ...[
                if (s.mode == ShutterTriggerMode.interval)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('连续无限', style: TextStyle(fontSize: 13)),
                    value: s.unlimitedShots,
                    onChanged: s.isRunning ? null : s.setUnlimitedShots,
                  ),
                if (!s.unlimitedShots)
                  _StepperRow(
                    label: '张数',
                    value: s.totalShots,
                    suffix: '张',
                    onMinus: s.isRunning
                        ? null
                        : () => s.setTotalShots(s.totalShots - 1),
                    onPlus: s.isRunning
                        ? null
                        : () => s.setTotalShots(s.totalShots + 1),
                  ),
              ],
              const SizedBox(height: 18),
              const Divider(),
              const SizedBox(height: 12),
              const Text(
                '预设方案',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: ListView.builder(
                  itemCount: controller.shutterPresets.length,
                  itemBuilder: (ctx, idx) {
                    final preset = controller.shutterPresets[idx];
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(preset.name),
                      trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                      onTap: () => s.applyPreset(preset),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StepperRow extends StatelessWidget {
  const _StepperRow({
    required this.label,
    required this.value,
    required this.suffix,
    required this.onMinus,
    required this.onPlus,
  });

  final String label;
  final int value;
  final String suffix;
  final VoidCallback? onMinus;
  final VoidCallback? onPlus;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Text(label, style: const TextStyle(fontSize: 13)),
          const Spacer(),
          IconButton(
            onPressed: onMinus,
            icon: const Icon(Icons.remove_circle_outline_rounded, size: 20),
          ),
          SizedBox(
            width: 48,
            child: Text(
              '$value$suffix',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
          IconButton(
            onPressed: onPlus,
            icon: const Icon(Icons.add_circle_outline_rounded, size: 20),
          ),
        ],
      ),
    );
  }
}

class _DesktopTransfersWorkspace extends StatelessWidget {
  const _DesktopTransfersWorkspace({required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final tm = controller.transferManager;
    final jobs = tm.jobs;

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: StudioColors.border)),
          ),
          child: Row(
            children: [
              Text(
                '共 ${jobs.length} 项',
                style: const TextStyle(
                  fontSize: 13,
                  color: StudioColors.textSecondary,
                ),
              ),
              const Spacer(),
              OutlinedButton.icon(
                onPressed: jobs.isEmpty ? null : tm.clearCompleted,
                icon: const Icon(Icons.cleaning_services_rounded, size: 17),
                label: const Text('清除已完成'),
              ),
            ],
          ),
        ),
        Expanded(
          child: jobs.isEmpty
              ? const Center(
                  child: Text(
                    '暂无传输任务',
                    style: TextStyle(color: StudioColors.textSecondary),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: jobs.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (ctx, idx) {
                    final job = jobs[idx];
                    final (color, label) = transferStatusBadge(job.status);
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Row(
                          children: [
                            Icon(
                              job.isRaw
                                  ? Icons.raw_on_rounded
                                  : Icons.photo_outlined,
                              color: StudioColors.accent,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Text(
                                        job.filename,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: color.withValues(alpha: 0.16),
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          label,
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: color,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                      if (job.target.renderRaw && job.isRaw) ...[
                                        const SizedBox(width: 6),
                                        const Tooltip(
                                          message: '将在下载完成后执行 RAW解算',
                                          child: Icon(
                                            Icons.auto_fix_high_rounded,
                                            size: 15,
                                            color: StudioColors.telemetry,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  LinearProgressIndicator(
                                    value: job.progress,
                                    minHeight: 5,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    '${formatByteSize(job.bytesTransferred)} / ${formatByteSize(job.totalBytes)}',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: StudioColors.textSecondary,
                                      fontFeatures: [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            if (job.status == TransferJobStatus.downloading)
                              IconButton(
                                onPressed: () => tm.pauseJob(job.jobId),
                                icon: const Icon(Icons.pause_rounded),
                              )
                            else if (job.isResumable)
                              IconButton(
                                onPressed: () => tm.resumeJob(job.jobId),
                                icon: const Icon(Icons.play_arrow_rounded),
                              ),
                            IconButton(
                              onPressed: () => tm.removeJob(job.jobId),
                              icon: const Icon(Icons.close_rounded, size: 18),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
