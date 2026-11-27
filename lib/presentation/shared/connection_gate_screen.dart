import 'package:camera_protocol/camera_protocol.dart';
import 'package:flutter/material.dart';

import '../../core/services/app_controller.dart';
import '../../domain/models/app_models.dart';
import '../theme/studio_theme.dart';

/// Full-screen connection gate shown before entering the camera workspace
/// until a PTP/IP camera handshake succeeds.
class ConnectionGateScreen extends StatefulWidget {
  const ConnectionGateScreen({
    super.key,
    required this.controller,
  });

  final AppController controller;

  @override
  State<ConnectionGateScreen> createState() => _ConnectionGateScreenState();
}

class _ConnectionGateScreenState extends State<ConnectionGateScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat();
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([widget.controller, widget.controller.transferManager]),
      builder: (context, _) {
        final c = widget.controller;
        final isReconnecting =
            c.connectionState == CameraConnectionState.reconnecting;
        final pausedJobs = c.transferManager.pausedCount;

        return Scaffold(
          backgroundColor: StudioColors.canvas,
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _RadarIndicator(
                        animation: _pulseController,
                        isConnecting: c.connectionState ==
                            CameraConnectionState.connecting,
                      ),
                      const SizedBox(height: 28),
                      Text(
                        isReconnecting ? '等待恢复连接' : '连接相机无线网络',
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          color: StudioColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            _statusSubtitle(c.connectionState),
                            style: const TextStyle(
                              fontSize: 14,
                              color: StudioColors.textSecondary,
                            ),
                          ),
                          const SizedBox(width: 6),
                          const Tooltip(
                            message:
                                '请在相机机身开启内置 Wi-Fi 后，将本机无线网卡连接到相机热点。软件会自动优先从无线网卡探测 15740 端口。',
                            child: Icon(
                              Icons.help_outline_rounded,
                              size: 16,
                              color: StudioColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                      if (c.connectionError != null) ...[
                        const SizedBox(height: 14),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0x1FEF4444),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: const Color(0x55EF4444),
                            ),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.error_outline_rounded,
                                size: 17,
                                color: StudioColors.danger,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _friendlyConnectionError(c.connectionError!),
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    color: StudioColors.danger,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Tooltip(
                                message:
                                    '${c.connectionError!}\n若相机刚开机或曾异常断开，请稍等片刻或在机身重开 Wi-Fi',
                                child: const Icon(
                                  Icons.help_outline_rounded,
                                  size: 15,
                                  color: StudioColors.danger,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (pausedJobs > 0) ...[
                        const SizedBox(height: 16),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0x1FF59E0B),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: const Color(0x55F59E0B),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.pause_circle_outline_rounded,
                                size: 18,
                                color: StudioColors.warning,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '有 $pausedJobs 项传输任务已挂起',
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: StudioColors.warning,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const SizedBox(width: 6),
                              const Tooltip(
                                message: '相机重新连接后将自动从断点继续传输。',
                                child: Icon(
                                  Icons.info_outline_rounded,
                                  size: 15,
                                  color: StudioColors.warning,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 24),
                      _NetworkInterfacesCard(
                        interfaces: c.interfaces,
                        targetHost: '${c.customHost}:${c.customPort}',
                      ),
                      const SizedBox(height: 18),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          FilledButton.icon(
                            onPressed: c.startConnectionPolling,
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: const Text('立即检测'),
                          ),
                          const SizedBox(width: 12),
                          Tooltip(
                            message: '相机热点 IP 不是默认 192.168.1.1 时可手动指定',
                            child: OutlinedButton.icon(
                              onPressed: () => _showHostDialog(context, c),
                              icon: const Icon(Icons.tune_rounded, size: 18),
                              label: const Text('地址设置'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  String _friendlyConnectionError(String raw) {
    if (raw.contains('timeout') || raw.contains('超时')) {
      return '相机响应超时，正在重试';
    }
    if (raw.contains('InitFail')) {
      return '相机拒绝会话，请检查无线连接';
    }
    if (raw.contains('Event channel')) {
      return '事件通道建立失败，正在重试';
    }
    return '连接未完成，正在重试';
  }

  String _statusSubtitle(CameraConnectionState state) {
    return switch (state) {
      CameraConnectionState.disconnected => '请先将无线网络切换至相机热点',
      CameraConnectionState.probing => '正在扫描无线网卡下的相机服务',
      CameraConnectionState.connecting => '已发现相机，正在建立会话',
      CameraConnectionState.reconnecting => '连接已断开，正在等待相机重新上线',
      CameraConnectionState.connected => '已连接',
    };
  }

  Future<void> _showHostDialog(BuildContext context, AppController c) async {
    final hostCtrl = TextEditingController(text: c.customHost);
    final portCtrl = TextEditingController(text: c.customPort.toString());

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('相机地址'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: hostCtrl,
              decoration: const InputDecoration(
                labelText: '主机地址',
                hintText: '192.168.1.1',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: portCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: '端口',
                hintText: '15740',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final port = int.tryParse(portCtrl.text.trim()) ?? 15740;
              c.updateManualHost(hostCtrl.text, port);
              Navigator.of(ctx).pop();
            },
            child: const Text('应用'),
          ),
        ],
      ),
    );
  }
}

class _RadarIndicator extends StatelessWidget {
  const _RadarIndicator({
    required this.animation,
    required this.isConnecting,
  });

  final Animation<double> animation;
  final bool isConnecting;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 128,
      height: 128,
      child: AnimatedBuilder(
        animation: animation,
        builder: (context, child) {
          final v = animation.value;
          return Stack(
            alignment: Alignment.center,
            children: [
              Container(
                width: 68 + 56 * v,
                height: 68 + 56 * v,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: (isConnecting
                            ? StudioColors.success
                            : StudioColors.accent)
                        .withValues(alpha: (1 - v) * 0.45),
                    width: 2,
                  ),
                ),
              ),
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: StudioColors.card,
                  border: Border.all(
                    color: isConnecting
                        ? StudioColors.success
                        : StudioColors.accent,
                    width: 1.5,
                  ),
                ),
                child: Icon(
                  isConnecting
                      ? Icons.camera_alt_rounded
                      : Icons.wifi_find_rounded,
                  size: 32,
                  color: isConnecting
                      ? StudioColors.success
                      : StudioColors.accent,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _NetworkInterfacesCard extends StatelessWidget {
  const _NetworkInterfacesCard({
    required this.interfaces,
    required this.targetHost,
  });

  final List<NetworkInterfaceSummary> interfaces;
  final String targetHost;

  @override
  Widget build(BuildContext context) {
    final visible = interfaces.where((i) => i.kind != InterfaceKind.virtual).toList();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.router_rounded,
                  size: 16,
                  color: StudioColors.telemetry,
                ),
                const SizedBox(width: 8),
                const Text(
                  '本机网络状态',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: StudioColors.textPrimary,
                  ),
                ),
                const Spacer(),
                Text(
                  targetHost,
                  style: const TextStyle(
                    fontSize: 12,
                    color: StudioColors.textMuted,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (visible.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  '未检测到可用网络接口',
                  style: TextStyle(fontSize: 12, color: StudioColors.textMuted),
                ),
              )
            else
              ...visible.take(4).map((iface) {
                final isWifi = iface.kind == InterfaceKind.wireless;
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Icon(
                        isWifi ? Icons.wifi_rounded : Icons.settings_ethernet_rounded,
                        size: 16,
                        color: isWifi
                            ? StudioColors.telemetry
                            : StudioColors.textMuted,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          iface.name,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: isWifi
                                ? StudioColors.textPrimary
                                : StudioColors.textSecondary,
                          ),
                        ),
                      ),
                      Text(
                        iface.localAddress.address,
                        style: const TextStyle(
                          fontSize: 12,
                          color: StudioColors.textSecondary,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Tooltip(
                        message: isWifi
                            ? '优先通过此无线接口探测相机'
                            : '非无线接口，仅在手动指定地址时使用',
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: isWifi
                                ? const Color(0x2238BDF8)
                                : StudioColors.cardElevated,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            isWifi ? '无线' : '有线',
                            style: TextStyle(
                              fontSize: 11,
                              color: isWifi
                                  ? StudioColors.telemetry
                                  : StudioColors.textMuted,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }
}
