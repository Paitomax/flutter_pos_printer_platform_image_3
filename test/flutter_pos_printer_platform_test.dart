import 'package:flutter/services.dart';
import 'package:flutter_pos_printer_platform_image_3/flutter_pos_printer_platform_image_3.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BluetoothPrinterError.from', () {
    BluetoothPrinterError from(String code) => BluetoothPrinterError.from(PlatformException(code: code));

    test('maps the codes reported by Android and iOS', () {
      expect(from('BLUETOOTH_OFF'), BluetoothPrinterError.bluetoothOff);
      expect(from('PERMISSION_DENIED'), BluetoothPrinterError.permissionDenied);
      expect(from('NOT_FOUND'), BluetoothPrinterError.notFound);
    });

    test('treats any other error as unknown', () {
      expect(from('CONNECT_ERROR'), BluetoothPrinterError.unknown);
      expect(BluetoothPrinterError.from(StateError('')), BluetoothPrinterError.unknown);
    });
  });

  group('PrinterDeviceKind.fromDeviceClass', () {
    test('recognizes printers, even when they do more than print', () {
      expect(PrinterDeviceKind.fromDeviceClass(0x0680), PrinterDeviceKind.printer);
      expect(PrinterDeviceKind.fromDeviceClass(0x06C0), PrinterDeviceKind.printer);
    });

    test('takes an imaging device with no function set for a printer', () {
      expect(PrinterDeviceKind.fromDeviceClass(0x0600), PrinterDeviceKind.printer);
    });

    test('recognizes what is not a printer', () {
      const classes = {
        'scanner': 0x0640,
        'headphones': 0x0418,
        'watch': 0x0704,
        'keyboard': 0x0540,
        'phone': 0x020C,
      };
      for (final MapEntry(key: name, value: deviceClass) in classes.entries) {
        expect(PrinterDeviceKind.fromDeviceClass(deviceClass), PrinterDeviceKind.other, reason: name);
      }
    });

    test('does not guess when the device declares nothing', () {
      expect(PrinterDeviceKind.fromDeviceClass(null), PrinterDeviceKind.unknown);
      expect(PrinterDeviceKind.fromDeviceClass(0x0000), PrinterDeviceKind.unknown);
      expect(PrinterDeviceKind.fromDeviceClass(0x1F00), PrinterDeviceKind.unknown);
    });
  });

  group('PrinterDeviceKind.fromServices', () {
    test('recognizes the services of thermal printers', () {
      for (final service in [
        '18F0',
        'E7810A71-73AE-499D-8C15-FAA9AEF0C3F2',
        '49535343-FE7D-4AE5-8FA9-9FAFD205E455',
      ]) {
        expect(PrinterDeviceKind.fromServices(['180A', service]), PrinterDeviceKind.printer, reason: service);
      }
    });

    test('never rules a device out', () {
      expect(PrinterDeviceKind.fromServices([]), PrinterDeviceKind.unknown);
      expect(PrinterDeviceKind.fromServices(['FE03', 'FFE0']), PrinterDeviceKind.unknown);
    });
  });
}
