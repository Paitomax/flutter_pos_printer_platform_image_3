## 1.2.15

* Android and iOS: added `PrinterDevice.kind`, which tells what each device found
  by the Bluetooth `discovery` is: `printer`, `other` or `unknown`. Use it to
  sort the devices, not to hide them: some printers do not identify themselves.
  * Android: from the class each paired device declares.
  * iOS: `printer` when the device announces a service known from thermal
    printers, `unknown` otherwise. A device is reported again when it only
    announces the service after being found.
* iOS: canceling `discovery` stops the scan right away. Before, it went on until
  the next device or the timeout, and a search started in the meantime ended with
  no devices.

## 1.2.14

* Android and iOS: added `BluetoothPrinterConnector.lastConnectError`, which
  tells why `connect` returned `false`: Bluetooth off, permission denied or
  printer not found.
* Android and iOS: added `BluetoothPrinterConnector.lastDiscoveryError`, which
  tells why `discovery` could not run: Bluetooth off or permission denied.
* Android and iOS: `discovery` waits for the user to answer the permission
  prompt (and, on Android, the prompt to turn on Bluetooth) and only then counts
  the timeout. Before, the first search could end while the prompt was still
  open.
* Android: `discovery` ends as soon as the paired devices are listed, instead of
  waiting for the timeout.
* Android: only the BLE scan requires the location permission now. Listing the
  paired devices, connecting and printing do not.
* Android: removed the "Bluetooth connection lost" toast. It also appeared after
  every successful print, when the app itself disconnects.
* Android: fixed a crash (`StackOverflowError`) when connecting again while the
  permission prompt was still open.

## 1.2.13

* iOS: `PrinterManager.disconnect` now passes `delayMs` to the Bluetooth
  connector. It was ignored, so every disconnect waited 1 second.
* iOS: added `BluetoothPrinterConnector.confirmsWrites`, which tells whether the
  connected printer confirms each chunk. When it does, the app does not need
  pauses between sends.

## 1.2.12

* iOS: Swift Package Manager support. The sources moved from `ios/Classes` to
  `ios/flutter_pos_printer_platform_image_3/Sources`; CocoaPods still works.
* iOS: added a privacy manifest declaring the use of `systemUptime` (reason
  `35F9.1`, elapsed time for the connection and write timeouts).
* iOS: removed the unused `SwiftFlutterPosPrinterPlatformPlugin` class.

## 1.2.11

* iOS: Bluetooth printing no longer goes through the GSDK binary. The plugin
  now talks to CoreBluetooth directly (`BLEPrinterCentral`).
  * `send` completes only after every byte was sent, and returns `false` when
    the transfer fails (disconnection, write error, or a printer that stops
    accepting data for 10 seconds). Before, it returned `true` as soon as the
    data was queued, so a disconnect right after printing cut the receipt
    (more often with a logo) and the failure was never reported.
    `BluetoothPrinterConnector.lastSendError` has the reason.
  * Data is sent in chunks that fit the negotiated MTU, one at a time, waiting
    for the printer's confirmation (or, on printers that only accept writes
    without response, for room in the system's send buffer).
  * The write characteristic is found by its properties, with the known
    printer services first, instead of a fixed list of two services.
  * Connecting no longer needs a scan when iOS already knows the printer.
* iOS: removed `GSDK.xcframework`, `libGSDK.a` and the `CBCentralManager`
  method swizzling. Minimum iOS version is now 13.0.

## 1.2.10

* iOS: ship GSDK as an XCFramework (`ios/GSDK.xcframework`) with a proper
  simulator slice. The vendored `libGSDK.a` arm64 slice is device-only, which
  broke linking on Apple Silicon simulators once apps stopped excluding arm64
  (and iOS 27 simulator runtimes no longer run x86_64 apps at all). The device
  slice is byte-identical to the original arm64 slice; the simulator slice is
  the same code re-stamped with `ld -r -platform_version ios-simulator`.
  Linking now resolves each platform to its slice through
  `LIBRARY_SEARCH_PATHS` instead of `vendored_libraries`.
* Bump image to ^4.13.1.

## 1.2.8

* Update network_info_plus to ^8.2.1 (unblocks win32 6 / AGP 9 apps)
* Migrate Android build to built-in Kotlin: no longer applies kotlin-android
  (Kotlin compilation provided by AGP 9 built-in Kotlin or by the Flutter
  Gradle plugin when android.builtInKotlin=false)
* Requires Flutter 3.44+

## 1.2.4

* Relax rxdart version to allow library usage in FlutterFlow app builder

## 1.2.3

* Add namespace in build.gradle to be compatible with Gradle 8 (credit: https://github.com/tgarm)
* Fix some errors in Android library (credit: https://github.com/tgarm)
* Update rxdart minor version (credit: https://github.com/ivankasalo)
* Fix windows build (credit: https://github.com/sedess)

## 1.2.2

* Fix incorrect ActivityAware lifecycle hooks
* Fix issue in PendingIntent for Android 14+

## 1.2.1

* Attempt to fix initialized error

## 1.1.0

* Toast msgs english locale default

## 1.0.12

* Resolve minor bug [Android] 12

## 1.0.11

* Resolve minor bug dependecies

## 1.0.10

* Now android supports targetSdkVersion 31

## 1.0.9

* Resolve minor bug [Android] connection

## 1.0.8

* Resolve minor bug [Android] connection

## 1.0.6

* Resolve minor bug [Android] connection

## 1.0.6

* Resolve minor bug windows printer

## 1.0.5

* Get current status bt

## 1.0.4

* Solved Bug windows: USB

## 1.0.3

* Bug android notify events: Bluetooth 

## 1.0.2

* Bug android connection interface: USB 

## 1.0.1

* How to use it.

## 1.0.0

* Initial release.
