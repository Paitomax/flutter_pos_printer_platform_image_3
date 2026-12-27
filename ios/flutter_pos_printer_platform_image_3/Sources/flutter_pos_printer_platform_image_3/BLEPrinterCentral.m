#import "BLEPrinterCentral.h"

NSErrorDomain const BLEPrinterErrorDomain = @"BLEPrinterErrorDomain";

static const NSTimeInterval kConnectTimeout = 8.0;
static const NSTimeInterval kDisconnectTimeout = 2.0;
static const NSTimeInterval kWriteStallTimeout = 10.0;
static const NSTimeInterval kWriteReadyPollInterval = 0.05;

// Without a negotiated MTU, 20 bytes is the payload every BLE device accepts.
static const NSUInteger kFallbackChunkSize = 20;
// iPhones negotiate an MTU of 185 with most printers (182 bytes of payload).
// Some modules announce a much larger MTU than their buffer can take.
static const NSUInteger kMaxChunkSize = 182;

// Print data characteristics of the BLE modules found in thermal printers, by
// priority. Printers usually expose several of these and route all of them to
// the same print buffer.
static NSArray<CBUUID *> *PreferredWriteCharacteristicUUIDs(void) {
    static NSArray<CBUUID *> *uuids;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        uuids = @[
            [CBUUID UUIDWithString:@"49535343-8841-43F4-A8D4-ECBE34729BB3"],
            [CBUUID UUIDWithString:@"BEF8D6C9-9C21-4C9E-B632-BD58C1009F9F"],
            [CBUUID UUIDWithString:@"2AF1"],
            [CBUUID UUIDWithString:@"FF02"],
            [CBUUID UUIDWithString:@"FFE1"],
            [CBUUID UUIDWithString:@"6E400002-B5A3-F393-E0A9-E50E24DCCA9E"],
        ];
    });
    return uuids;
}

// Generic Access, Generic Attribute, Device Information and Battery.
static NSArray<CBUUID *> *NonPrintServiceUUIDs(void) {
    static NSArray<CBUUID *> *uuids;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        uuids = @[
            [CBUUID UUIDWithString:@"1800"],
            [CBUUID UUIDWithString:@"1801"],
            [CBUUID UUIDWithString:@"180A"],
            [CBUUID UUIDWithString:@"180F"],
        ];
    });
    return uuids;
}

@interface BLEPrinterWriteJob : NSObject
@property(nonatomic, strong) NSData *data;
@property(nonatomic, assign) NSUInteger offset;
@property(nonatomic, copy) void (^completion)(NSError *_Nullable error);
@end

@implementation BLEPrinterWriteJob
@end

@interface BLEPrinterCentral () <CBCentralManagerDelegate, CBPeripheralDelegate>
@end

@implementation BLEPrinterCentral {
    CBCentralManager *_central;
    NSMutableDictionary<NSString *, CBPeripheral *> *_discovered;
    BOOL _userScanning;
    void (^_scanStartCompletion)(NSError *_Nullable);
    NSString *_scanTargetIdentifier;

    BLEPrinterConnectionState _state;
    CBPeripheral *_peripheral;
    CBCharacteristic *_writeCharacteristic;
    CBCharacteristicWriteType _writeType;
    NSUInteger _pendingCharacteristicDiscoveries;

    NSString *_connectIdentifier;
    NSMutableArray<void (^)(NSError *_Nullable)> *_connectCompletions;
    NSUInteger _connectAttempt;

    NSMutableArray<BLEPrinterWriteJob *> *_writeQueue;
    BOOL _awaitingWriteResponse;
    BOOL _writeReadyPollScheduled;
    NSTimeInterval _lastWriteProgress;
    NSTimer *_writeWatchdog;

    NSMutableArray<void (^)(void)> *_disconnectCompletions;
    NSUInteger _disconnectAttempt;

    __weak CBPeripheral *_cancelledPeripheral;
    NSTimeInterval _cancelledAt;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _discovered = [NSMutableDictionary dictionary];
        _connectCompletions = [NSMutableArray array];
        _writeQueue = [NSMutableArray array];
        _disconnectCompletions = [NSMutableArray array];
    }
    return self;
}

// Created on first use: instantiating it is what shows the Bluetooth
// permission prompt.
- (CBCentralManager *)central {
    if (_central == nil) {
        _central = [[CBCentralManager alloc] initWithDelegate:self queue:nil];
    }
    return _central;
}

- (BOOL)isConnected {
    return _connectIdentifier == nil && _writeCharacteristic != nil &&
           _peripheral.state == CBPeripheralStateConnected;
}

- (BOOL)confirmsWrites {
    return self.isConnected && _writeType == CBCharacteristicWriteWithResponse;
}

#pragma mark - Scan

- (void)startScanWithCompletion:(void (^)(NSError *_Nullable))completion {
    [self finishScanStartWithError:nil];
    _userScanning = YES;
    _scanStartCompletion = [completion copy];

    CBCentralManager *central = [self central];
    // A running scan does not report again the printers it already found.
    if (central.state == CBManagerStatePoweredOn && central.isScanning) {
        [central stopScan];
    }
    [self continueScanStart];
}

- (void)continueScanStart {
    if (_scanStartCompletion == nil) {
        return;
    }
    switch (_central.state) {
        case CBManagerStatePoweredOn:
            [self updateScanning];
            [self finishScanStartWithError:nil];
            break;
        case CBManagerStateUnknown:
        case CBManagerStateResetting:
            // Continues in centralManagerDidUpdateState:.
            break;
        default:
            _userScanning = NO;
            [self finishScanStartWithError:[self bluetoothUnavailableError]];
            break;
    }
}

- (void)finishScanStartWithError:(nullable NSError *)error {
    void (^completion)(NSError *_Nullable) = _scanStartCompletion;
    _scanStartCompletion = nil;
    if (completion != nil) {
        completion(error);
    }
}

- (void)stopScan {
    _userScanning = NO;
    [self updateScanning];
    [self finishScanStartWithError:nil];
}

- (void)updateScanning {
    if (_central == nil || _central.state != CBManagerStatePoweredOn) {
        return;
    }
    BOOL shouldScan = _userScanning || _scanTargetIdentifier != nil;
    if (shouldScan && !_central.isScanning) {
        [_central scanForPeripheralsWithServices:nil options:nil];
    } else if (!shouldScan && _central.isScanning) {
        [_central stopScan];
    }
}

#pragma mark - Connect

- (void)connectToIdentifier:(NSString *)identifier completion:(void (^)(NSError *_Nullable))completion {
    NSUUID *uuid = [[NSUUID alloc] initWithUUIDString:identifier];
    if (uuid == nil) {
        NSLog(@"[BLEPrinterCentral] Invalid printer identifier: %@", identifier);
        completion([self errorWithCode:BLEPrinterErrorConnectFailed description:@"Invalid printer identifier"]);
        return;
    }

    if (self.isConnected && [_peripheral.identifier isEqual:uuid]) {
        completion(nil);
        return;
    }

    if (_connectIdentifier != nil) {
        if ([_connectIdentifier isEqualToString:identifier]) {
            [_connectCompletions addObject:[completion copy]];
            return;
        }
        [self finishConnectWithError:[self disconnectedError]];
    }
    [self closeLink];
    [self finishDisconnect];

    _connectIdentifier = identifier;
    [_connectCompletions addObject:[completion copy]];
    [self notifyState:BLEPrinterConnectionStateConnecting];

    NSUInteger attempt = ++_connectAttempt;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kConnectTimeout * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (strongSelf == nil || strongSelf->_connectAttempt != attempt) {
            return;
        }
        NSLog(@"[BLEPrinterCentral] Connection timed out: %@", identifier);
        [strongSelf finishConnectWithError:[strongSelf connectTimeoutError]];
    });

    switch ([self central].state) {
        case CBManagerStatePoweredOn:
            [self beginConnect];
            break;
        case CBManagerStateUnknown:
        case CBManagerStateResetting:
            // Continues in centralManagerDidUpdateState:.
            break;
        default:
            NSLog(@"[BLEPrinterCentral] Bluetooth unavailable (state %ld)", (long)_central.state);
            [self finishConnectWithError:[self bluetoothUnavailableError]];
            break;
    }
}

- (void)beginConnect {
    NSString *identifier = _connectIdentifier;
    CBPeripheral *peripheral = _discovered[identifier];
    if (peripheral == nil) {
        NSUUID *uuid = [[NSUUID alloc] initWithUUIDString:identifier];
        peripheral = [_central retrievePeripheralsWithIdentifiers:@[uuid]].firstObject;
    }
    if (peripheral != nil) {
        [self connectPeripheral:peripheral];
        return;
    }
    // iOS no longer remembers this printer: it has to be seen in a scan.
    _scanTargetIdentifier = identifier;
    [self updateScanning];
}

- (void)connectPeripheral:(CBPeripheral *)peripheral {
    _peripheral = peripheral;
    peripheral.delegate = self;
    [_central connectPeripheral:peripheral options:nil];
}

- (void)finishConnectWithError:(nullable NSError *)error {
    NSArray<void (^)(NSError *_Nullable)> *completions = [_connectCompletions copy];
    [_connectCompletions removeAllObjects];
    _connectIdentifier = nil;
    _connectAttempt++;
    _scanTargetIdentifier = nil;
    [self updateScanning];

    if (error != nil) {
        [self closeLink];
    }
    [self notifyState:error == nil ? BLEPrinterConnectionStateConnected : BLEPrinterConnectionStateNone];

    for (void (^completion)(NSError *_Nullable) in completions) {
        completion(error);
    }
}

- (NSError *)bluetoothUnavailableError {
    switch (_central.state) {
        case CBManagerStatePoweredOff:
            return [self errorWithCode:BLEPrinterErrorBluetoothOff description:@"Bluetooth is off"];
        case CBManagerStateUnauthorized:
            return [self errorWithCode:BLEPrinterErrorPermissionDenied description:@"Bluetooth permission denied"];
        default:
            return [self errorWithCode:BLEPrinterErrorConnectFailed description:@"Bluetooth is unavailable"];
    }
}

// iOS never gives up on a connection by itself, so a printer that is off, out
// of range or connected to another device only shows up as a timeout.
- (NSError *)connectTimeoutError {
    if (_central.state != CBManagerStatePoweredOn) {
        return [self bluetoothUnavailableError];
    }
    if (_peripheral.state == CBPeripheralStateConnected) {
        return [self errorWithCode:BLEPrinterErrorConnectFailed description:@"Printer did not finish connecting"];
    }
    return [self errorWithCode:BLEPrinterErrorNotFound description:@"Printer not found"];
}

- (nullable CBCharacteristic *)findWriteCharacteristic:(CBPeripheral *)peripheral {
    const CBCharacteristicProperties writable =
        CBCharacteristicPropertyWrite | CBCharacteristicPropertyWriteWithoutResponse;

    NSMutableArray<CBCharacteristic *> *candidates = [NSMutableArray array];
    for (CBService *service in peripheral.services) {
        for (CBCharacteristic *characteristic in service.characteristics) {
            if (characteristic.properties & writable) {
                [candidates addObject:characteristic];
            }
        }
    }

    for (CBUUID *uuid in PreferredWriteCharacteristicUUIDs()) {
        for (CBCharacteristic *characteristic in candidates) {
            if ([characteristic.UUID isEqual:uuid]) {
                return characteristic;
            }
        }
    }
    for (CBCharacteristic *characteristic in candidates) {
        if (![NonPrintServiceUUIDs() containsObject:characteristic.service.UUID]) {
            return characteristic;
        }
    }
    return nil;
}

#pragma mark - Write

- (void)writeData:(NSData *)data completion:(void (^)(NSError *_Nullable))completion {
    if (!self.isConnected) {
        completion([self errorWithCode:BLEPrinterErrorNotConnected description:@"Printer is not connected"]);
        return;
    }

    BLEPrinterWriteJob *job = [BLEPrinterWriteJob new];
    job.data = [data copy];
    job.completion = completion;
    [_writeQueue addObject:job];

    [self startWriteWatchdog];
    [self pumpWrites];
}

// Sends the queue one chunk at a time, never faster than the printer accepts:
// with response, the next chunk waits for the printer's confirmation; without
// response, it waits for room in the system's send buffer. Writing in a tight
// loop makes iOS drop whatever does not fit.
- (void)pumpWrites {
    while (_writeQueue.count > 0 && !_awaitingWriteResponse) {
        if (_writeType == CBCharacteristicWriteWithoutResponse && !_peripheral.canSendWriteWithoutResponse) {
            [self scheduleWriteReadyPoll];
            return;
        }

        BLEPrinterWriteJob *job = _writeQueue.firstObject;
        if (job.offset >= job.data.length) {
            [_writeQueue removeObjectAtIndex:0];
            job.completion(nil);
            continue;
        }

        NSUInteger length = MIN([self chunkSize], job.data.length - job.offset);
        NSData *chunk = [job.data subdataWithRange:NSMakeRange(job.offset, length)];
        job.offset += length;
        _lastWriteProgress = NSProcessInfo.processInfo.systemUptime;
        _awaitingWriteResponse = _writeType == CBCharacteristicWriteWithResponse;
        [_peripheral writeValue:chunk forCharacteristic:_writeCharacteristic type:_writeType];
    }

    if (_writeQueue.count == 0) {
        [self stopWriteWatchdog];
    }
}

// A chunk larger than the negotiated MTU makes iOS split it into a long write,
// which many printer modules do not support.
- (NSUInteger)chunkSize {
    NSUInteger maximum = [_peripheral maximumWriteValueLengthForType:CBCharacteristicWriteWithoutResponse];
    if (maximum == 0) {
        return kFallbackChunkSize;
    }
    return MIN(maximum, kMaxChunkSize);
}

// peripheralIsReadyToSendWriteWithoutResponse: is not always delivered.
- (void)scheduleWriteReadyPoll {
    if (_writeReadyPollScheduled) {
        return;
    }
    _writeReadyPollScheduled = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kWriteReadyPollInterval * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (strongSelf == nil) {
            return;
        }
        strongSelf->_writeReadyPollScheduled = NO;
        [strongSelf pumpWrites];
    });
}

- (void)failPendingWritesWithError:(NSError *)error {
    NSArray<BLEPrinterWriteJob *> *jobs = [_writeQueue copy];
    [_writeQueue removeAllObjects];
    _awaitingWriteResponse = NO;
    [self stopWriteWatchdog];

    for (BLEPrinterWriteJob *job in jobs) {
        job.completion(error);
    }
}

- (void)startWriteWatchdog {
    if (_writeWatchdog != nil) {
        return;
    }
    _lastWriteProgress = NSProcessInfo.processInfo.systemUptime;
    __weak typeof(self) weakSelf = self;
    _writeWatchdog = [NSTimer timerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *timer) {
        [weakSelf checkWriteStall];
    }];
    [[NSRunLoop mainRunLoop] addTimer:_writeWatchdog forMode:NSRunLoopCommonModes];
}

- (void)stopWriteWatchdog {
    [_writeWatchdog invalidate];
    _writeWatchdog = nil;
}

// A printer that stops confirming (out of paper, out of range, turned off)
// would otherwise leave the print waiting forever.
- (void)checkWriteStall {
    if (_writeQueue.count == 0) {
        [self stopWriteWatchdog];
        return;
    }
    if (NSProcessInfo.processInfo.systemUptime - _lastWriteProgress < kWriteStallTimeout) {
        return;
    }

    NSLog(@"[BLEPrinterCentral] Printer stopped accepting data");
    [self failPendingWritesWithError:[self errorWithCode:BLEPrinterErrorWriteTimeout
                                             description:@"Printer stopped accepting data"]];
    [self closeLink];
    [self notifyState:BLEPrinterConnectionStateNone];
}

#pragma mark - Disconnect

- (void)disconnectWithCompletion:(void (^)(void))completion {
    if (_connectIdentifier != nil) {
        [self finishConnectWithError:[self disconnectedError]];
    }

    CBPeripheral *peripheral = _peripheral;
    if (peripheral == nil || _central.state != CBManagerStatePoweredOn ||
        peripheral.state == CBPeripheralStateDisconnected) {
        [self clearLink];
        [self notifyState:BLEPrinterConnectionStateNone];
        completion();
        return;
    }

    [self failPendingWritesWithError:[self disconnectedError]];
    [_disconnectCompletions addObject:[completion copy]];
    if (_disconnectCompletions.count > 1) {
        return;
    }

    [_central cancelPeripheralConnection:peripheral];

    NSUInteger attempt = ++_disconnectAttempt;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kDisconnectTimeout * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (strongSelf == nil || strongSelf->_disconnectAttempt != attempt) {
            return;
        }
        [strongSelf handleLinkLostWithError:[strongSelf disconnectedError]];
    });
}

- (void)finishDisconnect {
    NSArray<void (^)(void)> *completions = [_disconnectCompletions copy];
    [_disconnectCompletions removeAllObjects];
    _disconnectAttempt++;

    for (void (^completion)(void) in completions) {
        completion();
    }
}

#pragma mark - Link

- (void)clearLink {
    _peripheral.delegate = nil;
    _peripheral = nil;
    _writeCharacteristic = nil;
    _pendingCharacteristicDiscoveries = 0;
    [self failPendingWritesWithError:[self disconnectedError]];
}

- (void)closeLink {
    CBPeripheral *peripheral = _peripheral;
    if (peripheral == nil) {
        return;
    }
    [self clearLink];
    if (_central.state == CBManagerStatePoweredOn && peripheral.state != CBPeripheralStateDisconnected) {
        _cancelledPeripheral = peripheral;
        _cancelledAt = NSProcessInfo.processInfo.systemUptime;
        [_central cancelPeripheralConnection:peripheral];
    }
}

/// [error] is reported only when the link was still being established.
- (void)handleLinkLostWithError:(NSError *)error {
    [self clearLink];
    if (_connectIdentifier != nil) {
        [self finishConnectWithError:error];
    } else {
        [self notifyState:BLEPrinterConnectionStateNone];
    }
    [self finishDisconnect];
}

- (void)notifyState:(BLEPrinterConnectionState)state {
    if (_state == state) {
        return;
    }
    _state = state;
    if (self.onStateChange != nil) {
        self.onStateChange(state);
    }
}

- (NSError *)errorWithCode:(BLEPrinterError)code description:(NSString *)description {
    return [NSError errorWithDomain:BLEPrinterErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: description}];
}

- (NSError *)disconnectedError {
    return [self errorWithCode:BLEPrinterErrorDisconnected description:@"Printer disconnected"];
}

- (NSError *)connectFailedError:(nullable NSError *)cause {
    return [self errorWithCode:BLEPrinterErrorConnectFailed
                   description:cause.localizedDescription ?: @"Printer connection failed"];
}

#pragma mark - CBCentralManagerDelegate

- (void)centralManagerDidUpdateState:(CBCentralManager *)central {
    [self continueScanStart];

    if (central.state == CBManagerStatePoweredOn) {
        [self updateScanning];
        if (_connectIdentifier != nil && _peripheral == nil && _scanTargetIdentifier == nil) {
            [self beginConnect];
        }
        return;
    }

    // Outside powered on, every peripheral object is invalid and iOS does not
    // report the disconnection.
    [_discovered removeAllObjects];
    if (_peripheral != nil || _connectIdentifier != nil) {
        [self handleLinkLostWithError:[self bluetoothUnavailableError]];
    }
}

- (void)centralManager:(CBCentralManager *)central
 didDiscoverPeripheral:(CBPeripheral *)peripheral
     advertisementData:(NSDictionary<NSString *, id> *)advertisementData
                  RSSI:(NSNumber *)RSSI {
    NSString *identifier = peripheral.identifier.UUIDString;
    _discovered[identifier] = peripheral;

    if (_userScanning && peripheral.name.length > 0 && self.onDiscover != nil) {
        self.onDiscover(peripheral, advertisementData[CBAdvertisementDataServiceUUIDsKey] ?: @[]);
    }

    if ([identifier isEqualToString:_scanTargetIdentifier]) {
        _scanTargetIdentifier = nil;
        [self updateScanning];
        [self connectPeripheral:peripheral];
    }
}

- (void)centralManager:(CBCentralManager *)central didConnectPeripheral:(CBPeripheral *)peripheral {
    if (peripheral != _peripheral) {
        [central cancelPeripheralConnection:peripheral];
        return;
    }
    [peripheral discoverServices:nil];
}

- (void)centralManager:(CBCentralManager *)central
didFailToConnectPeripheral:(CBPeripheral *)peripheral
                 error:(NSError *)error {
    if (peripheral != _peripheral) {
        return;
    }
    NSLog(@"[BLEPrinterCentral] Failed to connect: %@", error);
    [self handleLinkLostWithError:[self connectFailedError:error]];
}

- (void)centralManager:(CBCentralManager *)central
didDisconnectPeripheral:(CBPeripheral *)peripheral
                 error:(NSError *)error {
    // iOS reuses the peripheral object, so the answer to a link this class
    // closed can arrive after a new connection to the same printer started.
    if (peripheral == _cancelledPeripheral) {
        BOOL isAnswerToCancel = NSProcessInfo.processInfo.systemUptime - _cancelledAt < kDisconnectTimeout;
        _cancelledPeripheral = nil;
        if (isAnswerToCancel) {
            return;
        }
    }
    if (peripheral != _peripheral) {
        return;
    }
    if (error != nil) {
        NSLog(@"[BLEPrinterCentral] Printer disconnected: %@", error);
    }
    [self handleLinkLostWithError:[self connectFailedError:error]];
}

#pragma mark - CBPeripheralDelegate

- (void)peripheral:(CBPeripheral *)peripheral didDiscoverServices:(NSError *)error {
    if (peripheral != _peripheral || _connectIdentifier == nil) {
        return;
    }
    if (error != nil || peripheral.services.count == 0) {
        NSLog(@"[BLEPrinterCentral] Service discovery failed: %@", error);
        [self finishConnectWithError:[self connectFailedError:error]];
        return;
    }

    _pendingCharacteristicDiscoveries = peripheral.services.count;
    for (CBService *service in peripheral.services) {
        [peripheral discoverCharacteristics:nil forService:service];
    }
}

- (void)peripheral:(CBPeripheral *)peripheral
didDiscoverCharacteristicsForService:(CBService *)service
             error:(NSError *)error {
    if (peripheral != _peripheral || _connectIdentifier == nil || _pendingCharacteristicDiscoveries == 0) {
        return;
    }
    if (--_pendingCharacteristicDiscoveries > 0) {
        return;
    }

    CBCharacteristic *characteristic = [self findWriteCharacteristic:peripheral];
    if (characteristic == nil) {
        NSLog(@"[BLEPrinterCentral] No writable characteristic found on %@", peripheral.name);
        [self finishConnectWithError:[self errorWithCode:BLEPrinterErrorConnectFailed
                                             description:@"Device does not accept print data"]];
        return;
    }

    _writeCharacteristic = characteristic;
    _writeType = (characteristic.properties & CBCharacteristicPropertyWrite)
        ? CBCharacteristicWriteWithResponse
        : CBCharacteristicWriteWithoutResponse;
    NSLog(@"[BLEPrinterCentral] Connected to %@, writing to %@ (%@)", peripheral.name, characteristic.UUID,
          _writeType == CBCharacteristicWriteWithResponse ? @"with response" : @"without response");

    const CBCharacteristicProperties notifiable =
        CBCharacteristicPropertyNotify | CBCharacteristicPropertyIndicate;
    for (CBCharacteristic *sibling in characteristic.service.characteristics) {
        if (sibling.properties & notifiable) {
            [peripheral setNotifyValue:YES forCharacteristic:sibling];
            break;
        }
    }

    [self finishConnectWithError:nil];
}

- (void)peripheral:(CBPeripheral *)peripheral
didWriteValueForCharacteristic:(CBCharacteristic *)characteristic
             error:(NSError *)error {
    if (peripheral != _peripheral || !_awaitingWriteResponse) {
        return;
    }
    _awaitingWriteResponse = NO;

    if (error != nil) {
        NSLog(@"[BLEPrinterCentral] Write failed: %@", error);
        [self failPendingWritesWithError:error];
        return;
    }

    _lastWriteProgress = NSProcessInfo.processInfo.systemUptime;
    [self pumpWrites];
}

- (void)peripheralIsReadyToSendWriteWithoutResponse:(CBPeripheral *)peripheral {
    if (peripheral == _peripheral) {
        [self pumpWrites];
    }
}

@end
