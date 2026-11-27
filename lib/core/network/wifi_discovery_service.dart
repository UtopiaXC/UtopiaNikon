import 'dart:io';

import 'package:camera_protocol/camera_protocol.dart';

import '../../domain/models/app_models.dart';

/// Discovers active OS network interfaces, isolates WiFi from wired/virtual NICs,
/// and probes candidate endpoints for PTP/IP camera support.
class WifiDiscoveryService {
  WifiDiscoveryService({
    required this.registry,
  });

  final CameraDriverRegistry registry;

  /// Enumerates active IPv4 interfaces sorted with wireless interfaces first.
  Future<List<NetworkInterfaceSummary>> listInterfaces({
    String? customHost,
  }) async {
    final interfaces = await NetworkInterface.list(
      includeLoopback: false,
      includeLinkLocal: false,
      type: InternetAddressType.IPv4,
    );

    final summaries = <NetworkInterfaceSummary>[];
    for (final iface in interfaces) {
      if (iface.addresses.isEmpty) continue;
      final addr = iface.addresses.first;
      final kind = classifyInterface(iface.name, addr.address);
      final hosts = _buildCandidateHosts(
        localIp: addr.address,
        customHost: customHost,
      );
      summaries.add(
        NetworkInterfaceSummary(
          name: iface.name,
          localAddress: addr,
          kind: kind,
          candidateHosts: hosts,
        ),
      );
    }

    summaries.sort((a, b) => _kindPriority(a.kind).compareTo(_kindPriority(b.kind)));
    return summaries;
  }

  /// Classifies an interface by OS naming conventions so WiFi takes priority over Ethernet/VPN.
  static InterfaceKind classifyInterface(String name, String ip) {
    final lower = name.toLowerCase();
    if (lower.contains('vethernet') ||
        lower.contains('wsl') ||
        lower.contains('docker') ||
        lower.contains('vmware') ||
        lower.contains('virtual') ||
        lower.contains('vbox') ||
        lower.contains('tailscale') ||
        lower.contains('cloudflare') ||
        lower.contains('warp') ||
        lower.contains('wireguard') ||
        lower.contains('zerotier') ||
        lower.contains('clash') ||
        lower.contains('openvpn') ||
        lower.contains('utun') ||
        lower.contains('tun') ||
        lower.contains('tap') ||
        lower.contains('pdp_ip') ||
        lower.contains('rmnet') ||
        lower.contains('ccmni') ||
        lower.contains('loopback') ||
        ip.startsWith('100.')) {
      return InterfaceKind.virtual;
    }

    if (lower.contains('wi-fi') ||
        lower.contains('wifi') ||
        lower.contains('wlan') ||
        lower.contains('wireless') ||
        lower.contains('无线') ||
        lower.startsWith('wl') ||
        ((Platform.isMacOS || Platform.isIOS) && lower == 'en0')) {
      return InterfaceKind.wireless;
    }

    if (lower.contains('ethernet') ||
        lower.contains('以太网') ||
        lower.startsWith('eth') ||
        lower.startsWith('enp') ||
        lower.startsWith('eno')) {
      return InterfaceKind.wired;
    }

    // Nikon camera WiFi DHCP commonly assigns 192.168.1.x to clients.
    if (ip.startsWith('192.168.1.')) {
      return InterfaceKind.wireless;
    }
    return InterfaceKind.other;
  }

  static int _kindPriority(InterfaceKind kind) {
    return switch (kind) {
      InterfaceKind.wireless => 0,
      InterfaceKind.other => 1,
      InterfaceKind.wired => 2,
      InterfaceKind.virtual => 3,
    };
  }

  static List<String> _buildCandidateHosts({
    required String localIp,
    String? customHost,
  }) {
    final hosts = <String>[];
    void addUnique(String h) {
      final clean = h.trim();
      if (clean.isNotEmpty && !hosts.contains(clean)) {
        hosts.add(clean);
      }
    }

    if (customHost != null && customHost.trim().isNotEmpty) {
      addUnique(customHost);
    }

    // Standard Nikon DSLR built-in WiFi & WU-1a/1b AP IP
    addUnique('192.168.1.1');

    // Subnet gateway guess (x.y.z.1)
    final parts = localIp.split('.');
    if (parts.length == 4) {
      addUnique('${parts[0]}.${parts[1]}.${parts[2]}.1');
    }
    return hosts;
  }

  /// Probes wireless interfaces first (explicitly binding [sourceAddress] per NIC),
  /// then non-virtual interfaces if needed, returning the first verified PTP/IP camera.
  Future<WifiProbeSnapshot> probeForCamera({
    String? customHost,
    int customPort = 15740,
    bool wirelessOnlyFirst = true,
  }) async {
    final interfaces = await listInterfaces(customHost: customHost);
    if (interfaces.isEmpty) {
      return const WifiProbeSnapshot(interfaces: [], match: null);
    }

    // Build endpoint list bound specifically to each local interface's IP.
    final endpoints = <CameraEndpoint>[];
    final nonVirtual = interfaces.where((i) => i.kind != InterfaceKind.virtual).toList();
    final primaryPool = nonVirtual.isNotEmpty ? nonVirtual : interfaces;

    for (final iface in primaryPool) {
      if (wirelessOnlyFirst &&
          iface.kind == InterfaceKind.wired &&
          primaryPool.any((i) => i.kind == InterfaceKind.wireless)) {
        // Still allow wired only if customHost explicitly targets an IP; otherwise skip wired when wireless exists.
        if (customHost == null || customHost.trim().isEmpty) {
          continue;
        }
      }
      for (final host in iface.candidateHosts) {
        endpoints.add(
          CameraEndpoint(
            host: host,
            port: customPort,
            sourceAddress: iface.localAddress,
            interfaceName: iface.name,
            driverKey: NikonDslrPtpIpDriver.key,
          ),
        );
      }
    }

    // Also include an unbound custom endpoint fallback if user specified an explicit IP.
    if (customHost != null && customHost.trim().isNotEmpty) {
      endpoints.add(
        CameraEndpoint(
          host: customHost.trim(),
          port: customPort,
          interfaceName: 'Manual',
          driverKey: NikonDslrPtpIpDriver.key,
        ),
      );
    }

    final match = await registry.probeFirstMatch(
      endpoints,
      timeout: const Duration(milliseconds: 950),
    );
    return WifiProbeSnapshot(interfaces: interfaces, match: match);
  }
}

class WifiProbeSnapshot {
  const WifiProbeSnapshot({
    required this.interfaces,
    required this.match,
  });

  final List<NetworkInterfaceSummary> interfaces;
  final CameraProbeResult? match;
}
