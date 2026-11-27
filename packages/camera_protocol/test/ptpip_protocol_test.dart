import 'dart:io';
import 'dart:typed_data';

import 'package:camera_protocol/camera_protocol.dart';
import 'package:test/test.dart';

void main() {
  group('PTP Codec & Nikon LiveView Parser', () {
    test('parses Nikon LiveView 384-byte header and locates JPEG stream', () {
      final buf = Uint8List(512);
      final bd = ByteData.sublistView(buf);
      bd.setUint16(0, 640, Endian.big);
      bd.setUint16(2, 426, Endian.big);
      bd.setUint16(16, 64, Endian.big);
      bd.setUint16(18, 48, Endian.big);
      bd.setUint16(20, 320, Endian.big);
      bd.setUint16(22, 213, Endian.big);
      bd.setUint8(28, 2); // focused

      // JPEG SOI at offset 384
      buf[384] = 0xFF;
      buf[385] = 0xD8;
      buf[386] = 0xFF;
      buf[387] = 0xE0;

      final frame = NikonLiveViewParser.parse(buf);
      expect(frame, isNotNull);
      expect(frame!.jpegBytes[0], 0xFF);
      expect(frame.jpegBytes[1], 0xD8);
      expect(frame.jpegBytes.length, 512 - 384);
      expect(frame.isFocused, isTrue);
      expect(frame.afRect, isNotNull);
      expect(frame.afRect!.left, closeTo((320 - 32) / 640, 0.001));
    });

    test('formats Nikon property values cleanly', () {
      expect(
        NikonPropertyMapper.formatValue(CameraPropertyId.aperture, 280),
        'f/2.8',
      );
      expect(
        NikonPropertyMapper.formatValue(
          CameraPropertyId.shutterSpeed,
          (1 << 16) | 250,
        ),
        '1/250s',
      );
      expect(
        NikonPropertyMapper.formatValue(CameraPropertyId.iso, 400),
        'ISO 400',
      );
    });
  });

  group('PTP/IP Loopback Nikon D7200 Integration', () {
    late ServerSocket server;
    late List<Socket> acceptedSockets;
    final samplePayload = Uint8List.fromList(
      List<int>.generate(1024, (i) => i & 0xFF),
    );

    setUp(() async {
      acceptedSockets = [];
      server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((socket) {
        acceptedSockets.add(socket);
        _serveMockNikonPtpIp(socket, samplePayload);
      });
    });

    tearDown(() async {
      for (final s in acceptedSockets) {
        await s.close();
        s.destroy();
      }
      await server.close();
    });

    test('probes, connects, lists storages/media, and supports offset partial download', () async {
      final registry = CameraDriverRegistry(drivers: [NikonDslrPtpIpDriver()]);
      final endpoint = CameraEndpoint(
        host: InternetAddress.loopbackIPv4.address,
        port: server.port,
      );

      final probe = await registry.probeFirstMatch([endpoint]);
      expect(probe, isNotNull);
      expect(probe!.cameraName, 'PTP/IP Camera');

      final driver = registry.driverFor(probe.driverKey)!;
      final session = await driver.connect(endpoint);
      expect(session.identity.model, 'D7200');
      expect(session.capabilities.supportsPartialTransfer, isTrue);
      expect(session.capabilities.supportsLiveView, isTrue);

      final storages = await session.listStorages();
      expect(storages.length, 1);
      expect(storages.first.label, 'SD Slot 1');

      final objects = await session.listMediaObjects(storages.first.storageId);
      expect(objects.length, 1);
      expect(objects.first.filename, 'DSC_0001.NEF');
      expect(objects.first.isRaw, isTrue);

      // Resumable partial download starting at offset 512
      final collected = BytesBuilder();
      await session.downloadObject(
        objectHandle: objects.first.handle,
        totalBytes: samplePayload.length,
        offset: 512,
        chunkSize: 256,
        onChunk: (chunk, newOffset) async {
          collected.add(chunk);
        },
      );
      expect(collected.toBytes(), samplePayload.sublist(512));

      // Verify capture fallback succeeds even if 0x9207 rejects first param variant with 0x2006
      await session.captureStill(saveToCard: true);

      // Verify deleteObject succeeds cleanly over PTP/IP
      expect(session.capabilities.supportsObjectDelete, isTrue);
      await session.deleteObject(objects.first.handle);

      // Verify autofocus throws AutofocusFailedException when camera returns 0xA002
      await expectLater(
        () => session.triggerAutofocus(),
        throwsA(isA<AutofocusFailedException>()),
      );

      await session.disconnect();
    });
  });
}

void _serveMockNikonPtpIp(Socket socket, Uint8List samplePayload) {
  final buffer = <int>[];
  socket.listen((chunk) {
    buffer.addAll(chunk);
    while (buffer.length >= 8) {
      final hdr = ByteData.sublistView(Uint8List.fromList(buffer.sublist(0, 8)));
      final len = hdr.getUint32(0, Endian.little);
      final type = hdr.getUint32(4, Endian.little);
      if (buffer.length < len) break;
      final payload = Uint8List.fromList(buffer.sublist(8, len));
      buffer.removeRange(0, len);

      if (type == PtpPacketType.probeRequest) {
        socket.add(PtpIpTransport.buildPacket(PtpPacketType.probeResponse, Uint8List(0)));
      } else if (type == PtpPacketType.initCommandRequest) {
        final w = PtpByteWriter()
          ..writeUint32(42)
          ..writeBytes(Uint8List(16))
          ..writeNullTerminatedUtf16Le('Nikon D7200')
          ..writeUint32(0x00010000);
        socket.add(PtpIpTransport.buildPacket(PtpPacketType.initCommandAck, w.toBytes()));
      } else if (type == PtpPacketType.initEventRequest) {
        socket.add(PtpIpTransport.buildPacket(PtpPacketType.initEventAck, Uint8List(0)));
      } else if (type == PtpPacketType.cmdRequest) {
        final r = PtpByteReader(payload);
        r.readUint32(); // dataPhase
        final opCode = r.readUint16();
        final txId = r.readUint32();
        final params = <int>[];
        while (r.remaining >= 4) {
          params.add(r.readUint32());
        }
        _handleMockOperation(socket, opCode, txId, params, samplePayload);
      }
    }
  });
}

void _handleMockOperation(
  Socket socket,
  int opCode,
  int txId,
  List<int> params,
  Uint8List samplePayload,
) {
  void sendDataAndOk(Uint8List data) {
    final start = PtpByteWriter()
      ..writeUint32(txId)
      ..writeUint64(data.length);
    socket.add(PtpIpTransport.buildPacket(PtpPacketType.startDataPacket, start.toBytes()));
    final end = PtpByteWriter()
      ..writeUint32(txId)
      ..writeBytes(data);
    socket.add(PtpIpTransport.buildPacket(PtpPacketType.endDataPacket, end.toBytes()));
    final ok = PtpByteWriter()
      ..writeUint16(PtpResponseCode.ok)
      ..writeUint32(txId);
    socket.add(PtpIpTransport.buildPacket(PtpPacketType.cmdResponse, ok.toBytes()));
  }

  void sendOkOnly() {
    final ok = PtpByteWriter()
      ..writeUint16(PtpResponseCode.ok)
      ..writeUint32(txId);
    socket.add(PtpIpTransport.buildPacket(PtpPacketType.cmdResponse, ok.toBytes()));
  }

  switch (opCode) {
    case PtpOperationCode.openSession:
    case PtpOperationCode.closeSession:
      sendOkOnly();
    case PtpOperationCode.getDeviceInfo:
      final w = PtpByteWriter()
        ..writeUint16(100)
        ..writeUint32(0x0000000A)
        ..writeUint16(100)
        ..writePtpString('Nikon')
        ..writeUint16(0)
        ..writeUint32(8)
        ..writeUint16(PtpOperationCode.getDeviceInfo)
        ..writeUint16(PtpOperationCode.getStorageIDs)
        ..writeUint16(PtpOperationCode.getPartialObject)
        ..writeUint16(PtpOperationCode.deleteObject)
        ..writeUint16(NikonOperationCode.startLiveView)
        ..writeUint16(NikonOperationCode.getLiveViewImage)
        ..writeUint16(NikonOperationCode.initiateCaptureRecInMedia)
        ..writeUint16(PtpOperationCode.initiateCapture)
        ..writeUint32(0) // events
        ..writeUint32(0) // props
        ..writeUint32(0) // capture formats
        ..writeUint32(0) // image formats
        ..writePtpString('Nikon Corporation')
        ..writePtpString('D7200')
        ..writePtpString('V1.04')
        ..writePtpString('6012345');
      sendDataAndOk(w.toBytes());
    case PtpOperationCode.getStorageIDs:
      final w = PtpByteWriter()
        ..writeUint32(1)
        ..writeUint32(0x00010001);
      sendDataAndOk(w.toBytes());
    case PtpOperationCode.getStorageInfo:
      final w = PtpByteWriter()
        ..writeUint16(4)
        ..writeUint16(3)
        ..writeUint16(0)
        ..writeUint64(64 * 1024 * 1024 * 1024)
        ..writeUint64(32 * 1024 * 1024 * 1024)
        ..writeUint32(1000)
        ..writePtpString('SD Card')
        ..writePtpString('SD Slot 1');
      sendDataAndOk(w.toBytes());
    case PtpOperationCode.getObjectHandles:
      final w = PtpByteWriter()
        ..writeUint32(1)
        ..writeUint32(0x10000001);
      sendDataAndOk(w.toBytes());
    case PtpOperationCode.getObjectInfo:
      final w = PtpByteWriter()
        ..writeUint32(0x00010001)
        ..writeUint16(PtpObjectFormatCode.undefined)
        ..writeUint16(0)
        ..writeUint32(samplePayload.length)
        ..writeUint16(PtpObjectFormatCode.exifJpeg)
        ..writeUint32(0)
        ..writeUint32(160)
        ..writeUint32(120)
        ..writeUint32(6000)
        ..writeUint32(4000)
        ..writeUint32(14)
        ..writeUint32(0)
        ..writeUint16(0)
        ..writeUint32(0)
        ..writeUint32(0)
        ..writePtpString('DSC_0001.NEF')
        ..writePtpString('20261127T150000')
        ..writePtpString('20261127T150000')
        ..writePtpString('');
      sendDataAndOk(w.toBytes());
    case PtpOperationCode.getPartialObject:
      final offset = params[1];
      final maxLen = params[2];
      final end = (offset + maxLen).clamp(0, samplePayload.length);
      sendDataAndOk(Uint8List.sublistView(samplePayload, offset, end));
    case NikonOperationCode.initiateCaptureRecInMedia:
      // Simulate D7200 returning 0x2006 on 2-param call and succeeding on fallback
      if (params.length == 2) {
        final err = PtpByteWriter()
          ..writeUint16(PtpResponseCode.parameterNotSupported)
          ..writeUint32(txId);
        socket.add(PtpIpTransport.buildPacket(PtpPacketType.cmdResponse, err.toBytes()));
      } else {
        sendOkOnly();
      }
    case NikonOperationCode.afDrive:
      final err = PtpByteWriter()
        ..writeUint16(PtpResponseCode.nikonOutOfFocus)
        ..writeUint32(txId);
      socket.add(PtpIpTransport.buildPacket(PtpPacketType.cmdResponse, err.toBytes()));
    default:
      sendOkOnly();
  }
}
