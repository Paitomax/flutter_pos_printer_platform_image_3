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
}
