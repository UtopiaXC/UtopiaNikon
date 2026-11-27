import 'package:camera_protocol/camera_protocol.dart';
import 'package:flutter/material.dart';

import '../../core/services/app_controller.dart';
import '../../domain/models/app_models.dart';
import '../shared/camera_widgets.dart';
import '../shared/export_dialog.dart';
import '../shared/raw_preview_dialog.dart';
import '../theme/studio_theme.dart';

/// Dedicated Mobile ergonomic layout (Android, iOS):
/// Bottom NavigationBar + Thumb-Zone Camera Controls + Sheet Modals.
class MobileShell extends StatefulWidget {
  const MobileShell({
    super.key,
    required this.controller,
  });

  final AppController controller;

  @override
  State<MobileShell> createState() => _MobileShellState();
}

class _MobileShellState extends State<MobileShell> {
  int _tabIndex = 0;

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
          appBar: AppBar(
            backgroundColor: StudioColors.surface,
            titleSpacing: 14,
            title: Row(
              children: [
                ClipOval(
                  child: Image.asset(
                    'assets/images/ic_windows.png',
                    width: 22,
                    height: 22,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  identity?.model ?? 'Nikon',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                const SizedBox(width: 10),
                BatteryStatusBadge(
                  rawLevel: batteryInt,
                  hasGrip: c.hasBatteryGrip,
                  onToggleGrip: c.toggleBatteryGrip,
                ),
              ],
            ),
            actions: [
              IconButton(
                onPressed: () {
                  c.refreshProperties();
                  c.refreshStoragesAndGallery();
                },
                icon: const Icon(Icons.refresh_rounded, size: 20),
              ),
              IconButton(
                onPressed: c.disconnectManually,
                icon: const Icon(Icons.link_off_rounded, size: 20),
              ),
            ],
          ),
          body: IndexedStack(
            index: _tabIndex,
            children: [
              _MobileGalleryTab(controller: c),
              _MobileLiveViewTab(controller: c),
              _MobileShutterTab(controller: c),
              _MobileTransfersTab(controller: c),
            ],
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: _tabIndex,
            onDestinationSelected: (idx) {
              setState(() => _tabIndex = idx);
              c.setWorkspaceTab(idx);
            },
            destinations: [
              const NavigationDestination(
                icon: Icon(Icons.photo_library_outlined),
                selectedIcon: Icon(Icons.photo_library_rounded),
                label: '相册',
              ),
              const NavigationDestination(
                icon: Icon(Icons.center_focus_strong_outlined),
                selectedIcon: Icon(Icons.center_focus_strong_rounded),
                label: '预览',
              ),
              const NavigationDestination(
                icon: Icon(Icons.shutter_speed_outlined),
                selectedIcon: Icon(Icons.shutter_speed_rounded),
                label: '快门线',
              ),
              NavigationDestination(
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
                label: '传输',
              ),
            ],
          ),
        );
      },
    );
  }
}

class _MobileGalleryTab extends StatelessWidget {
  const _MobileGalleryTab({required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final items = controller.mediaObjects;
    final selectedCount = controller.selectedHandles.length;

    return Stack(
      children: [
        Column(
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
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
                              child: Text(s.label),
                            ),
                          )
                          .toList(),
                      onChanged: (id) {
                        if (id != null) controller.selectStorage(id);
                      },
                    ),
                  const SizedBox(width: 8),
                  FilterChip(
                    label: const Text('全部'),
                    selected: controller.mediaFilter == MediaFilterType.all,
                    onSelected: (_) => controller.setMediaFilter(MediaFilterType.all),
                  ),
                  const SizedBox(width: 6),
                  FilterChip(
                    label: const Text('JPEG'),
                    selected: controller.mediaFilter == MediaFilterType.jpegOnly,
                    onSelected: (_) =>
                        controller.setMediaFilter(MediaFilterType.jpegOnly),
                  ),
                  const SizedBox(width: 6),
                  FilterChip(
                    label: const Text('RAW'),
                    selected: controller.mediaFilter == MediaFilterType.rawOnly,
                    onSelected: (_) =>
                        controller.setMediaFilter(MediaFilterType.rawOnly),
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
                          padding: EdgeInsets.fromLTRB(
                            10,
                            4,
                            10,
                            selectedCount > 0 ? 78 : 12,
                          ),
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 3,
                            mainAxisSpacing: 8,
                            crossAxisSpacing: 8,
                            childAspectRatio: 1.0,
                          ),
                          itemCount: items.length,
                          itemBuilder: (ctx, idx) {
                            final item = items[idx];
                            final selected =
                                controller.selectedHandles.contains(item.handle);
                            return MediaThumbTile(
                              controller: controller,
                              item: item,
                              selected: selected,
                              active: false,
                              onTap: () {
                                if (selectedCount > 0) {
                                  controller.toggleSelection(item.handle);
                                } else {
                                  _showItemSheet(context, item);
                                }
                              },
                              onLongPress: () =>
                                  controller.toggleSelection(item.handle),
                            );
                          },
                        )),
            ),
          ],
        ),
        if (selectedCount > 0)
          Positioned(
            left: 14,
            right: 14,
            bottom: 12,
            child: Card(
              color: StudioColors.cardElevated,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(
                  children: [
                    Text(
                      '已选 $selectedCount 项',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: controller.clearSelection,
                      child: const Text('取消'),
                    ),
                    IconButton(
                      tooltip: '同步删除相机图片',
                      onPressed: (!controller.canDeleteFromCamera || controller.deletingMedia)
                          ? null
                          : () async {
                              final selected = controller.allMediaObjects
                                  .where((m) => controller.selectedHandles.contains(m.handle))
                                  .toList();
                              await confirmAndDeleteMedia(
                                context,
                                controller: controller,
                                items: selected,
                              );
                            },
                      icon: const Icon(
                        Icons.delete_outline_rounded,
                        color: StudioColors.danger,
                      ),
                    ),
                    FilledButton(
                      onPressed: () async {
                        final selected = controller.allMediaObjects
                            .where((m) => controller.selectedHandles.contains(m.handle))
                            .toList();
                        final cfg = await showExportConfigDialog(
                          context,
                          controller: controller,
                          includesRaw: selected.any((m) => m.isRaw),
                          itemCount: selected.length,
                        );
                        if (cfg != null) {
                          await controller.exportSelected(overrideTarget: cfg);
                        }
                      },
                      child: const Text('导出'),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _showItemSheet(BuildContext context, CameraMediaObject item) {
    final thumb = controller.cachedThumbnail(item.handle);
    return showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: SizedBox(
                      width: 84,
                      height: 62,
                      child: thumb != null
                          ? Image.memory(thumb, fit: BoxFit.cover)
                          : const Icon(Icons.image_outlined),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.filename,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${item.formatName}  ·  ${formatByteSize(item.fileSize)}',
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: StudioColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (item.isRaw) ...[
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    showRawDemosaicPreviewDialog(
                      context,
                      controller: controller,
                      mediaObject: item,
                    );
                  },
                  icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
                  label: const Text('RAW解算'),
                ),
                const SizedBox(height: 8),
              ],
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () {
                        controller.toggleSelection(item.handle);
                        Navigator.of(ctx).pop();
                      },
                      child: const Text('多选'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: (!controller.canDeleteFromCamera || controller.deletingMedia)
                          ? null
                          : () async {
                              Navigator.of(ctx).pop();
                              await confirmAndDeleteMedia(
                                context,
                                controller: controller,
                                items: [item],
                              );
                            },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: StudioColors.danger,
                      ),
                      icon: const Icon(Icons.delete_outline_rounded, size: 17),
                      label: const Text('删除'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton(
                      onPressed: () async {
                        Navigator.of(ctx).pop();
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
                      child: const Text('导出'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MobileLiveViewTab extends StatelessWidget {
  const _MobileLiveViewTab({required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final props = controller.properties;
    return Column(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
            child: LiveViewViewport(controller: controller),
          ),
        ),
        SizedBox(
          height: 54,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            children: [
              _MobilePropChip(
                label: '快门',
                value: props[CameraPropertyId.shutterSpeed],
                onSelect: (v) => controller.setCameraProperty(
                  CameraPropertyId.shutterSpeed,
                  v,
                ),
              ),
              _MobilePropChip(
                label: '光圈',
                value: props[CameraPropertyId.aperture],
                onSelect: (v) => controller.setCameraProperty(
                  CameraPropertyId.aperture,
                  v,
                ),
              ),
              _MobilePropChip(
                label: 'ISO',
                value: props[CameraPropertyId.iso],
                onSelect: (v) => controller.setCameraProperty(
                  CameraPropertyId.iso,
                  v,
                ),
              ),
              _MobilePropChip(
                label: '白平衡',
                value: props[CameraPropertyId.whiteBalance],
                onSelect: (v) => controller.setCameraProperty(
                  CameraPropertyId.whiteBalance,
                  v,
                ),
              ),
              _MobilePropChip(
                label: '对焦模式',
                value: props[CameraPropertyId.focusMode],
                onSelect: (v) => controller.setCameraProperty(
                  CameraPropertyId.focusMode,
                  v,
                ),
              ),
              _MobilePropChip(
                label: '动态区域',
                value: props[CameraPropertyId.afAreaMode],
                onSelect: (v) => controller.setCameraProperty(
                  CameraPropertyId.afAreaMode,
                  v,
                ),
              ),
              _MobilePropChip(
                label: '取景对焦',
                value: props[CameraPropertyId.liveViewAfMode],
                onSelect: (v) => controller.setCameraProperty(
                  CameraPropertyId.liveViewAfMode,
                  v,
                ),
              ),
              _MobilePropChip(
                label: '取景区域',
                value: props[CameraPropertyId.liveViewAfArea],
                onSelect: (v) => controller.setCameraProperty(
                  CameraPropertyId.liveViewAfArea,
                  v,
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              Tooltip(
                message: '单次单点对焦',
                child: IconButton.filledTonal(
                  onPressed: controller.setSinglePointAfPreset,
                  icon: const Icon(Icons.my_location_rounded),
                ),
              ),
              IconButton.filledTonal(
                onPressed: () => controller.focusAt(0.5, 0.5),
                icon: const Icon(Icons.center_focus_weak_rounded),
              ),
              GestureDetector(
                onTap: controller.liveViewMovieMode
                    ? controller.toggleVideoRecording
                    : controller.captureFromLiveView,
                child: Container(
                  width: 68,
                  height: 68,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 3),
                  ),
                  padding: const EdgeInsets.all(6),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(
                        controller.isRecordingVideo ? 8 : 30,
                      ),
                      color: controller.liveViewMovieMode
                          ? StudioColors.danger
                          : StudioColors.accent,
                    ),
                  ),
                ),
              ),
              Tooltip(
                message: controller.liveViewMovieMode ? '切换照片' : '切换视频',
                child: IconButton.filledTonal(
                  onPressed: () => controller.setLiveViewMovieMode(
                    !controller.liveViewMovieMode,
                  ),
                  icon: Icon(
                    controller.liveViewMovieMode
                        ? Icons.photo_camera_rounded
                        : Icons.videocam_rounded,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MobilePropChip extends StatelessWidget {
  const _MobilePropChip({
    required this.label,
    required this.value,
    required this.onSelect,
  });

  final String label;
  final CameraPropertyValue? value;
  final ValueChanged<Object> onSelect;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: SizedBox(
        width: 126,
        child: PropertyControlTile(
          label: label,
          propertyId: CameraPropertyId.iso,
          value: value,
          onSelect: onSelect,
        ),
      ),
    );
  }
}

class _MobileShutterTab extends StatelessWidget {
  const _MobileShutterTab({required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final s = controller.shutterController;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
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
          const SizedBox(height: 24),
          GestureDetector(
            onTap: s.isRunning ? s.stop : s.start,
            child: Container(
              width: 146,
              height: 146,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: s.isRunning || s.mode == ShutterTriggerMode.video
                    ? const Color(0x2AEF4444)
                    : const Color(0x1FF5B700),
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
                    size: 42,
                    color: s.isRunning || s.mode == ShutterTriggerMode.video
                        ? StudioColors.danger
                        : StudioColors.accent,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    s.isRunning
                        ? (s.isRecordingVideo
                            ? formatDurationClock(s.videoElapsedSeconds)
                            : (s.countdownSeconds > 0
                                ? '${s.countdownSeconds}s'
                                : '停止'))
                        : (s.mode == ShutterTriggerMode.video ? '录像' : '快门'),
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
          const SizedBox(height: 12),
          Text(
            '${s.statusLabel}  ·  ${s.shotsCaptured} 张',
            style: const TextStyle(
              fontSize: 13,
              color: StudioColors.textSecondary,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          if (s.lastError != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0x1FEF4444),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0x55EF4444)),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.warning_amber_rounded,
                    size: 16,
                    color: StudioColors.danger,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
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
          const SizedBox(height: 18),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('拍前对焦'),
                    value: s.afBeforeShot,
                    onChanged: s.isRunning ? null : s.setAfBeforeShot,
                  ),
                  if (s.mode == ShutterTriggerMode.delayed ||
                      s.mode == ShutterTriggerMode.interval)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('延迟秒数'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            onPressed: s.isRunning
                                ? null
                                : () => s.setDelaySeconds(s.delaySeconds - 1),
                            icon: const Icon(Icons.remove_rounded),
                          ),
                          Text('${s.delaySeconds}s'),
                          IconButton(
                            onPressed: s.isRunning
                                ? null
                                : () => s.setDelaySeconds(s.delaySeconds + 1),
                            icon: const Icon(Icons.add_rounded),
                          ),
                        ],
                      ),
                    ),
                  if (s.mode == ShutterTriggerMode.interval)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('间隔秒数'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            onPressed: s.isRunning
                                ? null
                                : () =>
                                    s.setIntervalSeconds(s.intervalSeconds - 1),
                            icon: const Icon(Icons.remove_rounded),
                          ),
                          Text('${s.intervalSeconds}s'),
                          IconButton(
                            onPressed: s.isRunning
                                ? null
                                : () =>
                                    s.setIntervalSeconds(s.intervalSeconds + 1),
                            icon: const Icon(Icons.add_rounded),
                          ),
                        ],
                      ),
                    ),
                  if (s.mode == ShutterTriggerMode.video)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('录像秒数'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            onPressed: s.isRunning
                                ? null
                                : () => s.setVideoDurationSeconds(
                                      s.videoDurationSeconds - 5,
                                    ),
                            icon: const Icon(Icons.remove_rounded),
                          ),
                          Text(
                            s.videoDurationSeconds == 0
                                ? '手动'
                                : '${s.videoDurationSeconds}s',
                          ),
                          IconButton(
                            onPressed: s.isRunning
                                ? null
                                : () => s.setVideoDurationSeconds(
                                      s.videoDurationSeconds + 5,
                                    ),
                            icon: const Icon(Icons.add_rounded),
                          ),
                        ],
                      ),
                    ),
                  if (s.mode == ShutterTriggerMode.interval ||
                      s.mode == ShutterTriggerMode.burst)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('拍摄张数'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            onPressed: s.isRunning
                                ? null
                                : () => s.setTotalShots(s.totalShots - 1),
                            icon: const Icon(Icons.remove_rounded),
                          ),
                          Text('${s.totalShots}'),
                          IconButton(
                            onPressed: s.isRunning
                                ? null
                                : () => s.setTotalShots(s.totalShots + 1),
                            icon: const Icon(Icons.add_rounded),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MobileTransfersTab extends StatelessWidget {
  const _MobileTransfersTab({required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final tm = controller.transferManager;
    final jobs = tm.jobs;

    if (jobs.isEmpty) {
      return const Center(
        child: Text(
          '暂无传输任务',
          style: TextStyle(color: StudioColors.textSecondary),
        ),
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            children: [
              Text('共 ${jobs.length} 项'),
              const Spacer(),
              TextButton(
                onPressed: tm.clearCompleted,
                child: const Text('清除已完成'),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
            itemCount: jobs.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (ctx, idx) {
              final job = jobs[idx];
              final (color, label) = transferStatusBadge(job.status);
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              job.filename,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                          Text(
                            label,
                            style: TextStyle(
                              fontSize: 12,
                              color: color,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      LinearProgressIndicator(
                        value: job.progress,
                        minHeight: 5,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Text(
                            '${formatByteSize(job.bytesTransferred)} / ${formatByteSize(job.totalBytes)}',
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: StudioColors.textSecondary,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                          const Spacer(),
                          if (job.status == TransferJobStatus.downloading)
                            IconButton(
                              onPressed: () => tm.pauseJob(job.jobId),
                              icon: const Icon(Icons.pause_rounded, size: 20),
                            )
                          else if (job.isResumable)
                            IconButton(
                              onPressed: () => tm.resumeJob(job.jobId),
                              icon: const Icon(Icons.play_arrow_rounded, size: 20),
                            ),
                          IconButton(
                            onPressed: () => tm.removeJob(job.jobId),
                            icon: const Icon(Icons.close_rounded, size: 18),
                          ),
                        ],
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
