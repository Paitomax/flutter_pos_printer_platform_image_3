import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_pos_printer_platform_image_3/discovery.dart';
import 'package:flutter_pos_printer_platform_image_3/flutter_pos_printer_platform_image_3.dart';
import 'package:rxdart/rxdart.dart';

class BluetoothPrinterInput extends BasePrinterInput {
  final String address;
  final String? name;
  final bool isBle;
  final bool autoConnect;
  BluetoothPrinterInput({
    required this.address,
    this.name,
    this.isBle = false,
    this.autoConnect = false,
  });
}

/// Why a Bluetooth connection or search failed.
enum BluetoothPrinterError {
  /// Bluetooth is turned off.
  bluetoothOff('BLUETOOTH_OFF'),

  /// The app is not allowed to use Bluetooth.
  permissionDenied('PERMISSION_DENIED'),

  /// The printer did not answer the connection: it is off, out of range or
  /// connected to another device.
  notFound('NOT_FOUND'),

  /// Any other reason.
  unknown();

  const BluetoothPrinterError([this._code]);

  /// Error code the platform reports for this reason.
  final String? _code;

  static BluetoothPrinterError from(Object error) => values.firstWhere(
        (value) => error is PlatformException && value._code == error.code,
        orElse: () => unknown,
      );
}

class BluetoothPrinterDevice {
  final String? address;

  BluetoothPrinterDevice({required this.address});
}

class BluetoothPrinterConnector implements PrinterConnector<BluetoothPrinterInput> {
  // ignore: unused_element
  BluetoothPrinterConnector._() : isBle = false, address = "" {
    if (Platform.isAndroid)
      flutterPrinterChannel.setMethodCallHandler((MethodCall call) {
        _methodStreamController.add(call);
        return Future(() => null);
      });

    if (Platform.isIOS)
      iosChannel.setMethodCallHandler((MethodCall call) {
        _methodStreamController.add(call);
        return Future(() => null);
      });

    if (Platform.isAndroid)
      flutterPrinterEventChannelBT.receiveBroadcastStream().listen((data) {
        if (data is int) {
          // log('Received event status: $data');
          _status = BTStatus.values[data];
          _statusStreamController.add(_status);
        }
      });

    if (Platform.isIOS) {
      //  iosChannel.invokeMethod('state').then((s) => s);
      iosStateChannel.receiveBroadcastStream().listen((data) {
        if (data is int) {
          // log('Received event status: $data');
          _status = BTStatus.values[data];
          _statusStreamController.add(_status);
        }
      });
    }
  }
  static BluetoothPrinterConnector _instance = BluetoothPrinterConnector._();

  static BluetoothPrinterConnector get instance => _instance;

  Stream<MethodCall> get _methodStream => _methodStreamController.stream;
  final StreamController<MethodCall> _methodStreamController = StreamController.broadcast();
  PublishSubject _stopScanPill = new PublishSubject();

  BehaviorSubject<bool> _isScanning = BehaviorSubject.seeded(false);
  Stream<bool> get isScanning => _isScanning.stream;

  BehaviorSubject<List<PrinterDevice>> _scanResults = BehaviorSubject.seeded([]);
  Stream<List<PrinterDevice>> get scanResults => _scanResults.stream;

  Stream<BTStatus> get _statusStream => _statusStreamController.stream;
  final StreamController<BTStatus> _statusStreamController = StreamController.broadcast();

  BluetoothPrinterConnector({required this.address, required this.isBle, this.name}) {
    flutterPrinterChannel.setMethodCallHandler((MethodCall call) {
      _methodStreamController.add(call);
      return Future(() => null);
    });
  }

  String address;
  String? name;
  bool isBle;
  BTStatus _status = BTStatus.none;
  BTStatus get status => _status;

  StreamController<String> devices = new StreamController.broadcast();

  setAddress(String address) => this.address = address;
  setName(String name) => this.name = name;
  setIsBle(bool isBle) => this.isBle = isBle;

  static DiscoverResult<BluetoothPrinterDevice> discoverPrinters({bool isBle = false}) async {
    if (Platform.isAndroid) {
      final List<dynamic> results =
          isBle ? await flutterPrinterChannel.invokeMethod('getBluetoothLeList') : await flutterPrinterChannel.invokeMethod('getBluetoothList');
      return results
          .map((dynamic r) => PrinterDiscovered<BluetoothPrinterDevice>(
                name: r['name'],
                detail: BluetoothPrinterDevice(
                  address: r['address'],
                ),
              ))
          .toList();
    }
    return [];
  }

  /// Searches for Bluetooth printers: devices paired in the system settings on
  /// Android, or nearby devices when [isBle] and on iOS.
  ///
  /// Waits for the user to answer the permission prompt (and, on Android, the
  /// prompt to turn on Bluetooth) and only then counts [timeout]. The paired
  /// devices come all at once, so that search ends right away. When the search
  /// cannot run, the stream just ends and [lastDiscoveryError] tells why.
  ///
  /// On iOS, a device is reported again when it only says that it is a printer
  /// after being found.
  Stream<PrinterDevice> discovery({
    bool isBle = false,
    Duration? timeout = const Duration(seconds: 7),
  }) async* {
    if (!Platform.isAndroid && !Platform.isIOS) return;

    _lastDiscoveryError = null;
    // Clear scan results list
    _scanResults.add(<PrinterDevice>[]);

    final List<dynamic>? pairedDevices;
    try {
      pairedDevices = await _startSearch(isBle: isBle);
    } catch (e) {
      _lastDiscoveryError = BluetoothPrinterError.from(e);
      print('[BluetoothPrinterConnector] discovery error: $e');
      return;
    }

    if (pairedDevices != null) {
      for (dynamic data in pairedDevices) {
        final device = _deviceFrom(data);
        if (_addDevice(device)) yield device;
      }
      return;
    }

    try {
      // With await for, a canceled search would only end at the next device or at
      // the timeout, and would stop the search started in the meantime.
      yield* _methodStream
          .where((m) => m.method == "ScanResult")
          .map((m) => _deviceFrom(m.arguments))
          .takeUntil(Rx.merge(<Stream>[_stopScanPill, Rx.timer(null, timeout!)]))
          .where(_addDevice);
    } finally {
      await stopScan();
    }
  }

  PrinterDevice _deviceFrom(dynamic data) {
    final services = data['services'] as List?;
    return PrinterDevice(
      name: data['name'] as String,
      address: data['address'] as String?,
      kind: services == null
          ? PrinterDeviceKind.fromDeviceClass(data['deviceClass'] as int?)
          : PrinterDeviceKind.fromServices(services.cast<String>()),
    );
  }

  /// Completes when the search is running, with the devices when they are
  /// already known. Fails when it cannot run.
  Future<List<dynamic>?> _startSearch({required bool isBle}) {
    if (Platform.isIOS) return iosChannel.invokeMethod('startScan');
    return flutterPrinterChannel.invokeMethod(isBle ? 'getBluetoothLeList' : 'getBluetoothList');
  }

  /// Why the last [discovery] could not run. Null when it ran, even if it found
  /// no device.
  BluetoothPrinterError? get lastDiscoveryError => _lastDiscoveryError;
  BluetoothPrinterError? _lastDiscoveryError;

  /// Whether [device] is news: found now, or already found and only now saying
  /// what it is.
  bool _addDevice(PrinterDevice device) {
    final list = _scanResults.value;
    final index = list.indexWhere((e) => e.address == device.address);
    if (index == -1) {
      list.add(device);
    } else if (list[index].kind == PrinterDeviceKind.unknown && device.kind != PrinterDeviceKind.unknown) {
      list[index] = device;
    } else {
      return false;
    }
    _scanResults.add(list);
    return true;
  }

  /// Start a scan for Bluetooth Low Energy devices
  Future startScan({
    Duration? timeout,
  }) async {
    await discovery(timeout: timeout).drain();
    return _scanResults.value;
  }

  /// Stops a scan for Bluetooth Low Energy devices
  Future stopScan() async {
    if (Platform.isIOS) await iosChannel.invokeMethod('stopScan');
    _stopScanPill.add(null);
    _isScanning.add(false);
  }

  Future<bool> _connect({BluetoothPrinterInput? model}) async {
    _confirmsWrites = false;
    if (Platform.isAndroid) {
      Map<String, dynamic> params = {
        "address": model?.address ?? address,
        "isBle": model?.isBle ?? isBle,
        "autoConnect": model?.autoConnect ?? false
      };
      return await flutterPrinterChannel.invokeMethod('onStartConnection', params);
    } else if (Platform.isIOS) {
      Map<String, dynamic> params = {"name": model?.name ?? name, "address": model?.address ?? address};
      final connected = await iosChannel.invokeMethod<bool>('connect', params) ?? false;
      _confirmsWrites = connected && (await iosChannel.invokeMethod<bool>('confirmsWrites') ?? false);
      return connected;
    }
    return false;
  }

  /// Whether the printer confirms each chunk it receives, known after
  /// [connect]. When false, a finished [send] only means the data was handed to
  /// the system: pause between sends and before [disconnect], or the printer can
  /// miss part of it. Always false on Android, where writes are not confirmed.
  bool get confirmsWrites => _confirmsWrites;
  bool _confirmsWrites = false;

  /// Gets the current state of the Bluetooth module
  Stream<BTStatus> get currentStatus async* {
    // if (Platform.isAndroid) {
    yield* _statusStream.cast<BTStatus>();

    /*} else if (Platform.isIOS) {
      await iosChannel.invokeMethod('state').then((s) => s);
      await for (dynamic data in iosStateChannel.receiveBroadcastStream().map((s) => s)) {
        if (data is int) {
          yield BTStatus.values[data];
        }
      }
      // yield* iosStateChannel.receiveBroadcastStream().map((s) => s);
    }*/
  }

  /// [delayMs]: milliseconds to wait after the link is closed, iOS only
  @override
  Future<bool> disconnect({int? delayMs}) async {
    if (Platform.isAndroid) {
      await flutterPrinterChannel.invokeMethod('disconnect');
    } else if (Platform.isIOS) {
      await iosChannel.invokeMethod('disconnect');
      // The link is already closed here. The pause gives the printer time to
      // start advertising again before the next connection.
      await Future.delayed(Duration(milliseconds: delayMs ?? 1000));
    }
    return false;
  }

  Future<dynamic> destroy() => iosChannel.invokeMethod('destroy');

  /// Why the last [send] returned false, when the platform reported a reason.
  Object? get lastSendError => _lastSendError;
  Object? _lastSendError;

  /// On iOS, completes only after every byte left the phone, each chunk
  /// confirmed by the printer when it supports confirmation: true means the
  /// data was sent, not just queued.
  @override
  Future<bool> send(List<int> bytes) async {
    _lastSendError = null;
    try {
      if (Platform.isAndroid) {
        // final connected = await _connect();
        // if (!connected) return false;
        Map<String, dynamic> params = {"bytes": bytes};
        return await flutterPrinterChannel.invokeMethod('sendDataByte', params);
      } else if (Platform.isIOS) {
        await iosChannel.invokeMethod('writeData', {'bytes': Uint8List.fromList(bytes)});
        return true;
      } else {
        return false;
      }
    } catch (e) {
      _lastSendError = e;
      print('[BluetoothPrinterConnector] send error: $e');
      return false;
    }
  }

  /// Why the last [connect] returned false. Null when it connected.
  BluetoothPrinterError? get lastConnectError => _lastConnectError;
  BluetoothPrinterError? _lastConnectError;

  @override
  Future<bool> connect(BluetoothPrinterInput model) async {
    _lastConnectError = null;
    try {
      final connected = await _connect(model: model);
      if (!connected) _lastConnectError = BluetoothPrinterError.unknown;
      return connected;
    } catch (e) {
      _lastConnectError = BluetoothPrinterError.from(e);
      print('[BluetoothPrinterConnector] connect error: $e');
      return false;
    }
  }
}
