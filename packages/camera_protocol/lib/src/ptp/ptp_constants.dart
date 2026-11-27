/// Standard PTP (ISO 15740) and Nikon DSLR vendor extension constants.
library;

abstract final class PtpPacketType {
  static const int initCommandRequest = 0x0001;
  static const int initCommandAck = 0x0002;
  static const int initEventRequest = 0x0003;
  static const int initEventAck = 0x0004;
  static const int initFail = 0x0005;
  static const int cmdRequest = 0x0006;
  static const int cmdResponse = 0x0007;
  static const int event = 0x0008;
  static const int startDataPacket = 0x0009;
  static const int dataPacket = 0x000A;
  static const int cancelPacket = 0x000B;
  static const int endDataPacket = 0x000C;
  static const int probeRequest = 0x000D;
  static const int probeResponse = 0x000E;
}

abstract final class PtpDataPhase {
  static const int unknown = 0x00000000;
  static const int noDataOrDataIn = 0x00000001;
  static const int dataOut = 0x00000002;
}

abstract final class PtpOperationCode {
  static const int getDeviceInfo = 0x1001;
  static const int openSession = 0x1002;
  static const int closeSession = 0x1003;
  static const int getStorageIDs = 0x1004;
  static const int getStorageInfo = 0x1005;
  static const int getNumObjects = 0x1006;
  static const int getObjectHandles = 0x1007;
  static const int getObjectInfo = 0x1008;
  static const int getObject = 0x1009;
  static const int getThumb = 0x100A;
  static const int deleteObject = 0x100B;
  static const int initiateCapture = 0x100E;
  static const int getDevicePropDesc = 0x1014;
  static const int getDevicePropValue = 0x1015;
  static const int setDevicePropValue = 0x1016;
  static const int getPartialObject = 0x101B;
}

abstract final class NikonOperationCode {
  static const int getProfileAllData = 0x9006;
  static const int afDrive = 0x90C1;
  static const int capture = 0x90C2;
  static const int afAndCaptureInSdram = 0x90CB;
  static const int checkEvents = 0x90C7;
  static const int deviceReady = 0x90C8;
  static const int getPreviewImg = 0x9200;
  static const int startLiveView = 0x9201;
  static const int endLiveView = 0x9202;
  static const int getLiveViewImage = 0x9203;
  static const int deleteImagesInSdram = 0x9204;
  static const int changeAfArea = 0x9205;
  static const int afDriveCancel = 0x9206;
  static const int initiateCaptureRecInMedia = 0x9207;
  static const int startMovieRecInCard = 0x920A;
  static const int endMovieRec = 0x920B;
  static const int getVendorPropCodes = 0x90CA;
}

abstract final class PtpResponseCode {
  static const int ok = 0x2001;
  static const int generalError = 0x2002;
  static const int sessionNotOpen = 0x2003;
  static const int invalidTransactionId = 0x2004;
  static const int operationNotSupported = 0x2005;
  static const int parameterNotSupported = 0x2006;
  static const int incompleteTransfer = 0x2007;
  static const int invalidStorageId = 0x2008;
  static const int invalidObjectHandle = 0x2009;
  static const int devicePropNotSupported = 0x200A;
  static const int storeFull = 0x200C;
  static const int objectWriteProtected = 0x200D;
  static const int accessDenied = 0x200F;
  static const int deviceBusy = 0x2019;
  static const int sessionAlreadyOpen = 0x201E;

  // Nikon vendor response codes
  static const int nikonHardwareError = 0xA001;
  static const int nikonOutOfFocus = 0xA002;
  static const int nikonChangeCameraModeFailed = 0xA003;
  static const int nikonInvalidStatus = 0xA004;
  static const int nikonSetPropertyNotSupport = 0xA005;
  static const int nikonBulbReleaseBusy = 0xA007;
  static const int nikonMirrorUpSequence = 0xA008;
  static const int nikonLiveViewDisabled = 0xA00B;

  static String describe(int code) {
    return switch (code) {
      ok => 'OK',
      generalError => 'General error',
      sessionNotOpen => 'Session not open',
      operationNotSupported => 'Operation not supported',
      parameterNotSupported => 'Parameter not supported',
      invalidObjectHandle => 'Invalid object handle',
      devicePropNotSupported => 'Property not supported',
      storeFull => 'Storage full',
      objectWriteProtected => 'Object is write protected',
      accessDenied => 'Access denied',
      deviceBusy => 'Device busy',
      sessionAlreadyOpen => 'Session already open',
      nikonHardwareError => 'Camera hardware error',
      nikonOutOfFocus => 'Autofocus failed',
      nikonInvalidStatus => 'Invalid camera status',
      nikonLiveViewDisabled => 'Live view unavailable',
      _ => 'PTP 0x${code.toRadixString(16).padLeft(4, '0').toUpperCase()}',
    };
  }
}

abstract final class PtpEventCode {
  static const int cancelTransaction = 0x4001;
  static const int objectAdded = 0x4002;
  static const int objectRemoved = 0x4003;
  static const int storeAdded = 0x4004;
  static const int storeRemoved = 0x4005;
  static const int devicePropChanged = 0x4006;
  static const int deviceInfoChanged = 0x4008;
  static const int requestObjectTransfer = 0x4009;
  static const int storageInfoChanged = 0x400C;
  static const int captureComplete = 0x400D;
}

abstract final class PtpObjectFormatCode {
  static const int undefined = 0x3000;
  static const int association = 0x3001;
  static const int script = 0x3002;
  static const int exifJpeg = 0x3801;
  static const int tiffEp = 0x3802;
  static const int jfif = 0x3808;
  static const int tiff = 0x380D;
  static const int nef = 0x3000; // Nikon D7200 reports NEF as 0x3000 or 0xB101/0x3802
  static const int nikonRaw = 0xB101;
}

abstract final class PtpDevicePropCode {
  static const int batteryLevel = 0x5001;
  static const int imageSize = 0x5003;
  static const int compressionSetting = 0x5004;
  static const int whiteBalance = 0x5005;
  static const int fNumber = 0x5007;
  static const int focalLength = 0x5008;
  static const int focusMode = 0x500A;
  static const int exposureMeteringMode = 0x500B;
  static const int exposureTime = 0x500D;
  static const int exposureProgramMode = 0x500E;
  static const int exposureIndex = 0x500F;
  static const int exposureBiasCompensation = 0x5010;
  static const int stillCaptureMode = 0x5013;

  // Nikon vendor properties (D7200 / DSLR)
  static const int nikonShutterSpeed = 0xD100;
  static const int nikonFocusArea = 0xD108;
  static const int nikonDynamicAfArea = 0xD04A;
  static const int nikonLiveViewAfArea = 0xD05D;
  static const int nikonLiveViewAfFocus = 0xD061;
  static const int nikonWbAutoBias = 0xD017;
  static const int nikonRecordingMedia = 0xD10B;
  static const int nikonExposureIndicateStatus = 0xD1B1;
  static const int nikonLiveViewStatus = 0xD1A2;
  static const int nikonLiveViewImageZoomRatio = 0xD1A3;
  static const int nikonLiveViewSelector = 0xD1A6;
  static const int nikonApplicationMode = 0xD1F0;
  static const int nikonMovieProhibition = 0xD0A4;
  static const int nikonAutofocusMode = 0xD161;
  static const int nikonIsoAutocontrol = 0xD054;
}
