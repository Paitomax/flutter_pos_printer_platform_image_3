#import "./include/flutter_pos_printer_platform_image_3/FlutterPosPrinterPlatformPlugin.h"
#import "BLEPrinterCentral.h"

@interface FlutterPosPrinterPlatformPlugin ()
@property(nonatomic, strong) FlutterMethodChannel *channel;
@property(nonatomic, strong) BluetoothPrintStreamHandler *stateStreamHandler;
@property(nonatomic, strong) BLEPrinterCentral *central;
@end

@implementation FlutterPosPrinterPlatformPlugin
+ (void)registerWithRegistrar:(NSObject<FlutterPluginRegistrar>*)registrar {
  FlutterMethodChannel* channel = [FlutterMethodChannel
      methodChannelWithName:NAMESPACE @"/methods"
            binaryMessenger:[registrar messenger]];
  FlutterEventChannel* stateChannel = [FlutterEventChannel eventChannelWithName:NAMESPACE @"/state" binaryMessenger:[registrar messenger]];
  FlutterPosPrinterPlatformPlugin* instance = [[FlutterPosPrinterPlatformPlugin alloc] init];

  instance.channel = channel;

  // STATE
  BluetoothPrintStreamHandler* stateStreamHandler = [[BluetoothPrintStreamHandler alloc] init];
  [stateChannel setStreamHandler:stateStreamHandler];
  instance.stateStreamHandler = stateStreamHandler;

  BLEPrinterCentral *central = [[BLEPrinterCentral alloc] init];
  central.onDiscover = ^(CBPeripheral *peripheral, NSArray<CBUUID *> *services) {
    NSDictionary *device = @{
      @"address": peripheral.identifier.UUIDString,
      @"name": peripheral.name,
      @"services": [services valueForKey:@"UUIDString"],
    };
    [channel invokeMethod:@"ScanResult" arguments:device];
  };
  central.onStateChange = ^(BLEPrinterConnectionState state) {
    if (stateStreamHandler.sink != nil) {
      stateStreamHandler.sink(@(state));
    }
  };
  instance.central = central;

  [registrar addMethodCallDelegate:instance channel:channel];
}

- (void)handleMethodCall:(FlutterMethodCall*)call result:(FlutterResult)result {
  if ([@"state" isEqualToString:call.method]) {
    result(nil);
  } else if ([@"isAvailable" isEqualToString:call.method]) {
    result(@(YES));
  } else if ([@"isConnected" isEqualToString:call.method]) {
    result(@(self.central.isConnected));
  } else if ([@"confirmsWrites" isEqualToString:call.method]) {
    result(@(self.central.confirmsWrites));
  } else if ([@"isOn" isEqualToString:call.method]) {
    result(@(YES));
  } else if ([@"startScan" isEqualToString:call.method]) {
    [self.central startScanWithCompletion:^(NSError *error) {
      result(error == nil ? nil : [FlutterPosPrinterPlatformPlugin flutterErrorFrom:error fallbackCode:@"SCAN_ERROR"]);
    }];
  } else if ([@"stopScan" isEqualToString:call.method]) {
    [self.central stopScan];
    result(nil);
  } else if ([@"connect" isEqualToString:call.method]) {
    NSString *address = [call.arguments objectForKey:@"address"];
    if (![address isKindOfClass:[NSString class]] || address.length == 0) {
      result([FlutterError errorWithCode:@"INVALID_ADDRESS"
                                 message:@"No device address provided"
                                 details:nil]);
      return;
    }
    [self.central connectToIdentifier:address completion:^(NSError *error) {
      result(error == nil ? @(YES) : [FlutterPosPrinterPlatformPlugin flutterErrorFrom:error fallbackCode:@"CONNECT_ERROR"]);
    }];
  } else if ([@"disconnect" isEqualToString:call.method]) {
    [self.central disconnectWithCompletion:^{
      result(nil);
    }];
  } else if ([@"writeData" isEqualToString:call.method]) {
    FlutterStandardTypedData *bytes = [call.arguments objectForKey:@"bytes"];
    if (![bytes isKindOfClass:[FlutterStandardTypedData class]]) {
      result([FlutterError errorWithCode:@"INVALID_DATA"
                                 message:@"Invalid data to write"
                                 details:nil]);
      return;
    }
    [self.central writeData:bytes.data completion:^(NSError *error) {
      result(error == nil ? nil : [FlutterPosPrinterPlatformPlugin flutterErrorFrom:error fallbackCode:@"WRITE_ERROR"]);
    }];
  } else {
    result(FlutterMethodNotImplemented);
  }
}

+ (FlutterError *)flutterErrorFrom:(NSError *)error fallbackCode:(NSString *)fallbackCode {
  NSString *code = [FlutterPosPrinterPlatformPlugin codeForError:error] ?: fallbackCode;
  return [FlutterError errorWithCode:code message:error.localizedDescription details:nil];
}

+ (NSString *)codeForError:(NSError *)error {
  if ([error.domain isEqualToString:BLEPrinterErrorDomain]) {
    switch ((BLEPrinterError)error.code) {
      case BLEPrinterErrorNotConnected:
        return @"NOT_CONNECTED";
      case BLEPrinterErrorDisconnected:
        return @"DISCONNECTED";
      case BLEPrinterErrorWriteTimeout:
        return @"WRITE_TIMEOUT";
      case BLEPrinterErrorBluetoothOff:
        return @"BLUETOOTH_OFF";
      case BLEPrinterErrorPermissionDenied:
        return @"PERMISSION_DENIED";
      case BLEPrinterErrorNotFound:
        return @"NOT_FOUND";
      case BLEPrinterErrorConnectFailed:
        break;
    }
  }
  return nil;
}

@end

@implementation BluetoothPrintStreamHandler

- (FlutterError*)onListenWithArguments:(id)arguments eventSink:(FlutterEventSink)eventSink {
  self.sink = eventSink;
  return nil;
}

- (FlutterError*)onCancelWithArguments:(id)arguments {
  self.sink = nil;
  return nil;
}

@end
