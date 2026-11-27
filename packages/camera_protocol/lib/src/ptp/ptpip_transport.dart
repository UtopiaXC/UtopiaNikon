import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import '../core/camera_models.dart';
import 'ptp_codec.dart';
import 'ptp_constants.dart';

/// Raw PTP/IP packet container.
class PtpIpPacket {
  const PtpIpPacket({
    required this.type,
    required this.payload,
  });

  final int type;
  final Uint8List payload;
}

/// Result of a PTP/IP operation transaction.
class PtpOperationResult {
  const PtpOperationResult({
    required this.responseCode,
    required this.transactionId,
    required this.params,
    required this.data,
  });

  final int responseCode;
  final int transactionId;
  final List<int> params;
  final Uint8List data;

  bool get isOk => responseCode == PtpResponseCode.ok;
}

/// Incremental TCP stream framer for length-prefixed PTP/IP packets.
class PtpIpStreamReader {
  PtpIpStreamReader(Stream<Uint8List> stream, {void Function(Object)? onError, void Function()? onDone}) {
    _sub = stream.listen(
      _onData,
      onError: (Object err) {
        _failWaiters(err);
        onError?.call(err);
      },
      onDone: () {
        _closed = true;
        _failWaiters(const CameraProtocolException('TCP stream closed'));
        onDone?.call();
      },
      cancelOnError: false,
    );
  }

  late final StreamSubscription<Uint8List> _sub;
  final List<int> _buffer = [];
  final Queue<PtpIpPacket> _readyPackets = Queue();
  final Queue<Completer<PtpIpPacket>> _waiters = Queue();
  bool _closed = false;

  void _onData(Uint8List chunk) {
    _buffer.addAll(chunk);
    while (_buffer.length >= 8) {
      final headerBytes = Uint8List.fromList(_buffer.sublist(0, 8));
      final bd = ByteData.sublistView(headerBytes);
      final totalLen = bd.getUint32(0, Endian.little);
      final packetType = bd.getUint32(4, Endian.little);
      if (totalLen < 8 || totalLen > 64 * 1024 * 1024) {
        _failWaiters(CameraProtocolException('Invalid PTP/IP packet length: $totalLen'));
        _buffer.clear();
        return;
      }
      if (_buffer.length < totalLen) {
        break;
      }
      final payload = Uint8List.fromList(_buffer.sublist(8, totalLen));
      _buffer.removeRange(0, totalLen);
      final packet = PtpIpPacket(type: packetType, payload: payload);
      if (_waiters.isNotEmpty) {
        _waiters.removeFirst().complete(packet);
      } else {
        _readyPackets.add(packet);
      }
    }
  }

  void _failWaiters(Object err) {
    while (_waiters.isNotEmpty) {
      final w = _waiters.removeFirst();
      if (!w.isCompleted) {
        w.completeError(err);
      }
    }
  }

  Future<PtpIpPacket> nextPacket({Duration? timeout = const Duration(seconds: 10)}) {
    if (_readyPackets.isNotEmpty) {
      return Future.value(_readyPackets.removeFirst());
    }
    if (_closed) {
      return Future.error(const CameraProtocolException('Connection closed'));
    }
    final completer = Completer<PtpIpPacket>();
    _waiters.add(completer);
    if (timeout == null) {
      return completer.future;
    }
    return completer.future.timeout(
      timeout,
      onTimeout: () {
        _waiters.remove(completer);
        throw const CameraProtocolException('PTP/IP response timeout');
      },
    );
  }

  Future<void> dispose() async {
    await _sub.cancel();
    _failWaiters(const CameraProtocolException('Reader disposed'));
  }
}

/// Manages dual-socket PTP/IP Command + Event transport with source interface binding.
class PtpIpTransport {
  PtpIpTransport({
    required this.endpoint,
    required this.clientName,
    required this.clientGuid,
  });

  final CameraEndpoint endpoint;
  final String clientName;
  final Uint8List clientGuid;

  Socket? _cmdSocket;
  Socket? _eventSocket;
  PtpIpStreamReader? _cmdReader;
  PtpIpStreamReader? _eventReader;

  int _transactionId = 0;
  int _connectionNumber = 0;
  String _responderName = '';
  int _responderProtocolVersion = 0;
  bool _connected = false;
  Future<void> _opQueue = Future.value();

  final StreamController<PtpIpPacket> _asyncEvents = StreamController.broadcast();
  final StreamController<String> _disconnectController = StreamController.broadcast();

  Stream<PtpIpPacket> get asyncEventPackets => _asyncEvents.stream;
  Stream<String> get onDisconnected => _disconnectController.stream;
  bool get isConnected => _connected;
  String get responderName => _responderName;
  int get responderProtocolVersion => _responderProtocolVersion;

  static Uint8List buildPacket(int packetType, Uint8List payload) {
    final totalLen = 8 + payload.length;
    final w = PtpByteWriter()
      ..writeUint32(totalLen)
      ..writeUint32(packetType)
      ..writeBytes(payload);
    return w.toBytes();
  }

  /// Lightweight probe to verify whether [endpoint] listens on PTP/IP port 15740.
  ///
  /// Avoids sending a throwaway InitCommandRequest without an Event channel,
  /// because Nikon DSLR firmware (such as D7200) holds half-open PTP/IP state.
  static Future<String?> probeEndpoint(
    CameraEndpoint endpoint, {
    required Uint8List probeGuid,
    Duration timeout = const Duration(milliseconds: 1200),
  }) async {
    Socket? socket;
    PtpIpStreamReader? reader;
    try {
      socket = await Socket.connect(
        endpoint.host,
        endpoint.port,
        sourceAddress: endpoint.sourceAddress,
        timeout: timeout,
      );
      socket.setOption(SocketOption.tcpNoDelay, true);
      reader = PtpIpStreamReader(socket);

      // Send ProbeRequest (0x000D); if camera answers ProbeResponse, confirm immediately.
      // Many Nikon DSLRs accept TCP 15740 but ignore ProbeRequest silently.
      socket.add(buildPacket(PtpPacketType.probeRequest, Uint8List(0)));
      await socket.flush();

      try {
        final packet = await reader.nextPacket(timeout: const Duration(milliseconds: 300));
        if (packet.type == PtpPacketType.probeResponse) {
          return 'PTP/IP Camera';
        }
      } catch (_) {
        // TCP 15740 accepted connection cleanly; let connect() perform the full handshake.
      }
      return 'Nikon Camera';
    } catch (_) {
      return null;
    } finally {
      await reader?.dispose();
      try {
        await socket?.close();
      } catch (_) {}
    }
  }

  Future<void> connect({Duration timeout = const Duration(seconds: 5)}) async {
    if (_connected) return;

    final cmdSocket = await Socket.connect(
      endpoint.host,
      endpoint.port,
      sourceAddress: endpoint.sourceAddress,
      timeout: timeout,
    );
    cmdSocket.setOption(SocketOption.tcpNoDelay, true);
    _cmdSocket = cmdSocket;
    _cmdReader = PtpIpStreamReader(
      cmdSocket,
      onError: (err) => _handleDisconnect('Command socket error: $err'),
      onDone: () => _handleDisconnect('Command socket closed'),
    );

    // 1. InitCommandRequest
    final initCmd = PtpByteWriter()
      ..writeBytes(clientGuid)
      ..writeNullTerminatedUtf16Le(clientName)
      ..writeUint32(0x00010000);
    cmdSocket.add(buildPacket(PtpPacketType.initCommandRequest, initCmd.toBytes()));
    await cmdSocket.flush();

    final PtpIpPacket ack;
    try {
      ack = await _cmdReader!.nextPacket(timeout: timeout);
    } catch (e) {
      await disconnect();
      throw CameraProtocolException('InitCommandAck failed: $e');
    }
    if (ack.type == PtpPacketType.initFail) {
      final reason = ack.payload.length >= 4
          ? PtpByteReader(ack.payload).readUint32()
          : 0;
      await disconnect();
      throw CameraProtocolException('InitFail (reason 0x${reason.toRadixString(16)})');
    }
    if (ack.type != PtpPacketType.initCommandAck || ack.payload.length < 20) {
      await disconnect();
      throw CameraProtocolException('Unexpected packet 0x${ack.type.toRadixString(16)} during InitCommand');
    }

    final r = PtpByteReader(ack.payload);
    _connectionNumber = r.readUint32();
    r.readBytes(16); // responder GUID
    _responderName = r.readNullTerminatedUtf16Le();
    _responderProtocolVersion = r.remaining >= 4 ? r.readUint32() : 0x00010000;

    // 2. Open Event channel on same port
    final Socket evtSocket;
    try {
      evtSocket = await Socket.connect(
        endpoint.host,
        endpoint.port,
        sourceAddress: endpoint.sourceAddress,
        timeout: timeout,
      );
      evtSocket.setOption(SocketOption.tcpNoDelay, true);
    } catch (e) {
      await disconnect();
      throw CameraProtocolException('Event channel TCP connect failed: $e');
    }
    _eventSocket = evtSocket;
    _eventReader = PtpIpStreamReader(
      evtSocket,
      onError: (_) {},
      onDone: () {},
    );

    final initEvt = PtpByteWriter()..writeUint32(_connectionNumber);
    evtSocket.add(buildPacket(PtpPacketType.initEventRequest, initEvt.toBytes()));
    await evtSocket.flush();

    final PtpIpPacket evtAck;
    try {
      evtAck = await _eventReader!.nextPacket(timeout: timeout);
    } catch (e) {
      await disconnect();
      throw CameraProtocolException('InitEventAck failed: $e');
    }
    if (evtAck.type != PtpPacketType.initEventAck) {
      await disconnect();
      throw CameraProtocolException('InitEvent rejected (packet 0x${evtAck.type.toRadixString(16)})');
    }

    _connected = true;
    _pumpEventChannel();
  }

  void _pumpEventChannel() {
    unawaited(() async {
      final reader = _eventReader;
      if (reader == null) return;
      while (_connected) {
        try {
          final pkt = await reader.nextPacket(timeout: null);
          if (!_asyncEvents.isClosed) {
            _asyncEvents.add(pkt);
          }
        } catch (_) {
          break;
        }
      }
    }());
  }

  void _handleDisconnect(String reason) {
    if (!_connected) return;
    _connected = false;
    if (!_disconnectController.isClosed) {
      _disconnectController.add(reason);
    }
  }

  /// Executes a serialized PTP operation on the command channel.
  Future<PtpOperationResult> executeOperation(
    int opCode, {
    List<int> params = const [],
    Uint8List? dataOut,
    Future<void> Function(Uint8List chunk, int receivedSoFar, int totalExpected)? onDataChunk,
    Duration timeout = const Duration(seconds: 15),
  }) {
    final next = _opQueue.then(
      (_) => _executeInternal(
        opCode,
        params: params,
        dataOut: dataOut,
        onDataChunk: onDataChunk,
        timeout: timeout,
      ),
    );
    _opQueue = next.then((_) {}, onError: (_) {});
    return next;
  }

  Future<PtpOperationResult> _executeInternal(
    int opCode, {
    required List<int> params,
    Uint8List? dataOut,
    Future<void> Function(Uint8List chunk, int receivedSoFar, int totalExpected)? onDataChunk,
    required Duration timeout,
  }) async {
    final socket = _cmdSocket;
    final reader = _cmdReader;
    if (!_connected || socket == null || reader == null) {
      throw const CameraProtocolException('Not connected to camera');
    }

    _transactionId += 1;
    final txId = _transactionId;

    final cmdWriter = PtpByteWriter()
      ..writeUint32(dataOut != null ? PtpDataPhase.dataOut : PtpDataPhase.noDataOrDataIn)
      ..writeUint16(opCode)
      ..writeUint32(txId);
    for (final p in params) {
      cmdWriter.writeUint32(p);
    }

    socket.add(buildPacket(PtpPacketType.cmdRequest, cmdWriter.toBytes()));

    if (dataOut != null) {
      final startPayload = PtpByteWriter()
        ..writeUint32(txId)
        ..writeUint64(dataOut.length);
      socket.add(buildPacket(PtpPacketType.startDataPacket, startPayload.toBytes()));

      final endPayload = PtpByteWriter()
        ..writeUint32(txId)
        ..writeBytes(dataOut);
      socket.add(buildPacket(PtpPacketType.endDataPacket, endPayload.toBytes()));
    }

    await socket.flush();

    final dataBuilder = onDataChunk == null ? BytesBuilder(copy: false) : null;
    var expectedTotal = 0;
    var receivedSoFar = 0;

    while (true) {
      final pkt = await reader.nextPacket(timeout: timeout);
      switch (pkt.type) {
        case PtpPacketType.startDataPacket:
          if (pkt.payload.length >= 12) {
            final r = PtpByteReader(pkt.payload);
            r.readUint32(); // txId
            expectedTotal = r.readUint64();
          }
        case PtpPacketType.dataPacket:
        case PtpPacketType.endDataPacket:
          if (pkt.payload.length > 4) {
            final chunk = Uint8List.sublistView(pkt.payload, 4);
            receivedSoFar += chunk.length;
            if (onDataChunk != null) {
              await onDataChunk(chunk, receivedSoFar, expectedTotal);
            } else {
              dataBuilder!.add(chunk);
            }
          }
        case PtpPacketType.cmdResponse:
          final r = PtpByteReader(pkt.payload);
          final responseCode = r.readUint16();
          final respTxId = r.readUint32();
          final respParams = <int>[];
          while (r.remaining >= 4) {
            respParams.add(r.readUint32());
          }
          return PtpOperationResult(
            responseCode: responseCode,
            transactionId: respTxId,
            params: respParams,
            data: dataBuilder?.toBytes() ?? Uint8List(0),
          );
        case PtpPacketType.cancelPacket:
          throw const CameraProtocolException('PTP transaction cancelled by camera');
        default:
          // Ignore unexpected out-of-band packet types on command stream
          break;
      }
    }
  }

  Future<void> disconnect() async {
    _connected = false;
    await _cmdReader?.dispose();
    await _eventReader?.dispose();
    try {
      await _cmdSocket?.close();
      _cmdSocket?.destroy();
    } catch (_) {}
    try {
      await _eventSocket?.close();
      _eventSocket?.destroy();
    } catch (_) {}
    _cmdSocket = null;
    _eventSocket = null;
    _cmdReader = null;
    _eventReader = null;
  }

  Future<void> dispose() async {
    await disconnect();
    await _asyncEvents.close();
    await _disconnectController.close();
  }
}
