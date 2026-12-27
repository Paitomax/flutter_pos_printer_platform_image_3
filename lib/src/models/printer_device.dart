import 'dart:io';

/// What a device says it is.
enum PrinterDeviceKind {
  printer,

  /// Headphones, a watch, a keyboard...
  other,

  /// It does not say, so it can still be a printer.
  unknown;

  /// Services announced by the BLE modules found in thermal printers. `FF00` and
  /// `FFE0` are left out because all kinds of devices announce them.
  static const _printerServices = {
    '18F0',
    'E7810A71-73AE-499D-8C15-FAA9AEF0C3F2',
    '49535343-FE7D-4AE5-8FA9-9FAFD205E455',
  };

  /// From the class a device declares, as in Android's
  /// `BluetoothClass.getDeviceClass`.
  static PrinterDeviceKind fromDeviceClass(int? deviceClass) {
    if (deviceClass == null) return unknown;

    final functions = deviceClass & 0xFC;
    return switch (deviceClass & 0x1F00) {
      // Imaging has one bit per function. A device that sets none is taken for a
      // printer, as in ESCPOS-ThermalPrinter-Android.
      0x0600 => functions == 0 || functions & 0x80 != 0 ? printer : other,
      // Miscellaneous and uncategorized
      0x0000 || 0x1F00 => unknown,
      _ => other,
    };
  }

  /// From the services a device announces. They can tell that it is a printer,
  /// never that it is not.
  static PrinterDeviceKind fromServices(Iterable<String> services) =>
      services.any(_printerServices.contains) ? printer : unknown;
}

class PrinterDevice {
  String name;
  String operatingSystem = Platform.operatingSystem;
  String? vendorId;
  String? productId;
  String? address;

  /// Only the Bluetooth search fills it.
  PrinterDeviceKind kind;

  PrinterDevice({
    required this.name,
    this.address,
    this.vendorId,
    this.productId,
    this.kind = PrinterDeviceKind.unknown,
  });
}
