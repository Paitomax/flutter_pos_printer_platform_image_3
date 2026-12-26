#import <Flutter/Flutter.h>

#define NAMESPACE @"flutter_pos_printer_platform"

@interface FlutterPosPrinterPlatformPlugin : NSObject<FlutterPlugin>
@end

@interface BluetoothPrintStreamHandler : NSObject<FlutterStreamHandler>
@property FlutterEventSink sink;
@end
