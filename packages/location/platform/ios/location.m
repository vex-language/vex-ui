// The location functions on iOS, through Core Location. Every call and
// callback is on the main thread.
#import <CoreLocation/CoreLocation.h>
#import <UIKit/UIKit.h>

void vex_release(void *ctx);

typedef void (*status_fn)(void *ctx, int64_t status);
typedef void (*location_fn)(void *ctx, int64_t status, double latitude, double longitude, double radius,
                            double altitude, double speed, double heading, double seconds, const char *message);

// Returns [s] as the module numbers it: 0 not determined, 1 denied, 2
// restricted, 3 while in use, 4 always.
static int64_t number_of(CLAuthorizationStatus s) {
    switch (s) {
    case kCLAuthorizationStatusDenied:
        return 1;
    case kCLAuthorizationStatusRestricted:
        return 2;
    case kCLAuthorizationStatusAuthorizedWhenInUse:
        return 3;
    case kCLAuthorizationStatusAuthorizedAlways:
        return 4;
    default:
        return 0;
    }
}

// A request for one position, answered once.
@interface VXLocationRequest : NSObject
@property(nonatomic) location_fn done;
@property(nonatomic) void *ctx;
@property(nonatomic) bool answered;
@end

@implementation VXLocationRequest
@end

// The manager and the requests waiting on it.
@interface VXLocation : NSObject <CLLocationManagerDelegate>
@property(nonatomic, strong) CLLocationManager *manager;
@property(nonatomic, strong) NSMutableArray<NSValue *> *permissionWaiters;
@property(nonatomic, strong) NSMutableArray<VXLocationRequest *> *requests;
@end

@implementation VXLocation

+ (instancetype)shared {
    static VXLocation *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
      shared = [VXLocation new];
      shared.manager = [CLLocationManager new];
      shared.manager.delegate = shared;
      shared.permissionWaiters = [NSMutableArray array];
      shared.requests = [NSMutableArray array];
    });
    return shared;
}

- (void)locationManagerDidChangeAuthorization:(CLLocationManager *)manager {
    CLAuthorizationStatus s = manager.authorizationStatus;
    if (s == kCLAuthorizationStatusNotDetermined) return;
    NSArray<NSValue *> *waiters = self.permissionWaiters;
    self.permissionWaiters = [NSMutableArray array];
    for (NSValue *w in waiters) {
        void **pair = w.pointerValue;
        ((status_fn)pair[0])(pair[1], number_of(s));
        vex_release(pair[1]);
        free(pair);
    }
    if (self.requests.count > 0) {
        if (s == kCLAuthorizationStatusAuthorizedWhenInUse || s == kCLAuthorizationStatusAuthorizedAlways) {
            [manager requestLocation];
        } else {
            [self finish:1 location:nil message:@""];
        }
    }
}

- (void)locationManager:(CLLocationManager *)manager didUpdateLocations:(NSArray<CLLocation *> *)locations {
    [self finish:0 location:locations.lastObject message:@""];
}

- (void)locationManager:(CLLocationManager *)manager didFailWithError:(NSError *)error {
    int64_t status = error.code == kCLErrorDenied ? 1 : 4;
    // Core Location reports an unknown position while it keeps trying.
    if (error.code == kCLErrorLocationUnknown) return;
    [self finish:status location:nil message:error.localizedDescription];
}

// Answers every request waiting with [status] and [l].
- (void)finish:(int64_t)status location:(CLLocation *)l message:(NSString *)message {
    NSArray<VXLocationRequest *> *requests = self.requests;
    self.requests = [NSMutableArray array];
    for (VXLocationRequest *r in requests) [self answer:r status:status location:l message:message];
}

- (void)answer:(VXLocationRequest *)r status:(int64_t)status location:(CLLocation *)l message:(NSString *)message {
    if (r.answered) return;
    r.answered = true;
    [self.requests removeObject:r];
    if (l != nil) {
        r.done(r.ctx, status, l.coordinate.latitude, l.coordinate.longitude, l.horizontalAccuracy,
               l.verticalAccuracy >= 0 ? l.altitude : NAN, l.speed, l.course, l.timestamp.timeIntervalSince1970, "");
    } else {
        r.done(r.ctx, status, 0, 0, 0, NAN, NAN, NAN, 0, message.UTF8String);
    }
    vex_release(r.ctx);
}

@end

int64_t vxloc_permission(void) {
    return number_of([VXLocation shared].manager.authorizationStatus);
}

void vxloc_request_permission(bool always, status_fn done, void *ctx) {
    VXLocation *l = [VXLocation shared];
    CLAuthorizationStatus s = l.manager.authorizationStatus;
    bool ask = s == kCLAuthorizationStatusNotDetermined || (always && s == kCLAuthorizationStatusAuthorizedWhenInUse);
    if (!ask) {
        done(ctx, number_of(s));
        vex_release(ctx);
        return;
    }
    void **pair = malloc(2 * sizeof(void *));
    pair[0] = (void *)done;
    pair[1] = ctx;
    [l.permissionWaiters addObject:[NSValue valueWithPointer:pair]];
    if (always) {
        [l.manager requestAlwaysAuthorization];
    } else {
        [l.manager requestWhenInUseAuthorization];
    }
}

int64_t vxloc_accuracy(void) {
    return [VXLocation shared].manager.accuracyAuthorization == CLAccuracyAuthorizationFullAccuracy ? 1 : 0;
}

void vxloc_request_precise(const char *purpose, status_fn done, void *ctx) {
    CLLocationManager *m = [VXLocation shared].manager;
    if (m.accuracyAuthorization == CLAccuracyAuthorizationFullAccuracy) {
        done(ctx, 1);
        vex_release(ctx);
        return;
    }
    [m requestTemporaryFullAccuracyAuthorizationWithPurposeKey:@(purpose)
                                                   completion:^(NSError *error) {
                                                     (void)error;
                                                     done(ctx, m.accuracyAuthorization == CLAccuracyAuthorizationFullAccuracy ? 1 : 0);
                                                     vex_release(ctx);
                                                   }];
}

void vxloc_current(bool precise, double timeout, location_fn done, void *ctx) {
    VXLocation *l = [VXLocation shared];
    VXLocationRequest *r = [VXLocationRequest new];
    r.done = done;
    r.ctx = ctx;
    if (![CLLocationManager locationServicesEnabled]) {
        [l answer:r status:2 location:nil message:@""];
        return;
    }
    [l.requests addObject:r];
    l.manager.desiredAccuracy = precise ? kCLLocationAccuracyBest : kCLLocationAccuracyReduced;
    CLAuthorizationStatus s = l.manager.authorizationStatus;
    if (s == kCLAuthorizationStatusAuthorizedWhenInUse || s == kCLAuthorizationStatusAuthorizedAlways) {
        [l.manager requestLocation];
    } else if (s != kCLAuthorizationStatusNotDetermined) {
        [l answer:r status:1 location:nil message:@""];
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(timeout * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
      [l answer:r status:3 location:nil message:@""];
    });
}

void vxloc_open_settings(void) {
    NSURL *url = [NSURL URLWithString:UIApplicationOpenSettingsURLString];
    [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
}
