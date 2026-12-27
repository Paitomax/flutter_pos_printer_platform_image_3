#import <CoreBluetooth/CoreBluetooth.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, BLEPrinterConnectionState) {
    BLEPrinterConnectionStateNone = 0,
    BLEPrinterConnectionStateConnecting = 1,
    BLEPrinterConnectionStateConnected = 2,
};

extern NSErrorDomain const BLEPrinterErrorDomain;

typedef NS_ERROR_ENUM(BLEPrinterErrorDomain, BLEPrinterError) {
    BLEPrinterErrorNotConnected = 1,
    BLEPrinterErrorDisconnected = 2,
    BLEPrinterErrorWriteTimeout = 3,
    BLEPrinterErrorBluetoothOff = 4,
    BLEPrinterErrorPermissionDenied = 5,
    BLEPrinterErrorNotFound = 6,
    BLEPrinterErrorConnectFailed = 7,
};

/// BLE link to a thermal printer. Every method must be called on the main
/// thread; every block is called on the main thread.
@interface BLEPrinterCentral : NSObject

/// Can be called more than once for the same peripheral: [services] are the ones
/// it announced so far.
@property(nonatomic, copy, nullable) void (^onDiscover)(CBPeripheral *peripheral, NSArray<CBUUID *> *services);
@property(nonatomic, copy, nullable) void (^onStateChange)(BLEPrinterConnectionState state);
@property(nonatomic, readonly) BOOL isConnected;

/// YES when the connected printer confirms each chunk it receives. When NO, a
/// finished write only means the data was handed to the system: closing the
/// link right away can drop the last chunks.
@property(nonatomic, readonly) BOOL confirmsWrites;

/// Completes with nil when the search is running. Otherwise the error tells why
/// it cannot run. On first use, waits for the user to answer the Bluetooth
/// permission prompt.
- (void)startScanWithCompletion:(void (^)(NSError *_Nullable error))completion;
- (void)stopScan;

/// Completes with nil only when the printer is connected and its write
/// characteristic was found, so data can be sent right away. Otherwise the
/// error tells why it did not connect.
- (void)connectToIdentifier:(NSString *)identifier completion:(void (^)(NSError *_Nullable error))completion;

/// Completes with nil only after every byte was sent, each chunk confirmed by
/// the printer when its characteristic supports write with response.
- (void)writeData:(NSData *)data completion:(void (^)(NSError *_Nullable error))completion;

- (void)disconnectWithCompletion:(void (^)(void))completion;

@end

NS_ASSUME_NONNULL_END
