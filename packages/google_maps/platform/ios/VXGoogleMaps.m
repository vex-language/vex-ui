// The google_maps.map platform view on iOS: a GMSMapView driven by the
// properties and items of a GoogleMap, reporting its camera and taps.
#import <GoogleMaps/GoogleMaps.h>

#import "VXUIPlatformView.h"

void vxgm_keep_settings(NSDictionary<NSString *, NSString *> *settings);

// The Maps SDK key the app gave, or nil.
static NSString *api_key;

static double number(id v) {
    return [v isKindOfClass:[NSNumber class]] ? [v doubleValue] : 0;
}

static BOOL flag(id v) {
    return [v isKindOfClass:[NSNumber class]] && [v boolValue];
}

static NSString *text(id v) {
    return [v isKindOfClass:[NSString class]] ? v : nil;
}

static CLLocationCoordinate2D coordinate(id v) {
    NSArray *a = [v isKindOfClass:[NSArray class]] ? v : nil;
    return a.count == 2 ? CLLocationCoordinate2DMake(number(a[0]), number(a[1])) : kCLLocationCoordinate2DInvalid;
}

static NSArray *pair(CLLocationCoordinate2D c) {
    return @[ @(c.latitude), @(c.longitude) ];
}

static CGPoint point(id v) {
    NSArray *a = [v isKindOfClass:[NSArray class]] ? v : nil;
    return a.count == 2 ? CGPointMake(number(a[0]), number(a[1])) : CGPointZero;
}

static GMSMutablePath *path(id v) {
    GMSMutablePath *p = [GMSMutablePath path];
    for (id c in [v isKindOfClass:[NSArray class]] ? v : @[]) [p addCoordinate:coordinate(c)];
    return p;
}

static UIColor *color(id v) {
    return [v isKindOfClass:[UIColor class]] ? v : UIColor.blackColor;
}

// The view a GoogleMap shows: the map, and in debug builds a banner when
// the key is missing.
@interface VXGMView : UIView <GMSMapViewDelegate>
@property(nonatomic, strong) GMSMapView *map;
@property(nonatomic, strong) VXUIPlatformHost *host;
@property(nonatomic, strong) UILabel *banner;
@property(nonatomic, strong) NSMutableDictionary<NSString *, GMSMarker *> *markers;
@property(nonatomic, strong) NSMutableDictionary<NSString *, NSMutableDictionary<NSString *, GMSOverlay *> *> *shapes;
@property(nonatomic, strong) NSCache<NSString *, UIImage *> *icons;
@property(nonatomic, copy) NSString *styleError;
@property(nonatomic) UIEdgeInsets leadingPadding;
@end

@implementation VXGMView

- (instancetype)initWithHost:(VXUIPlatformHost *)host creation:(NSDictionary *)creation {
    self = [super initWithFrame:CGRectZero];
    self.host = host;
    GMSMapViewOptions *options = [GMSMapViewOptions new];
    NSString *mapId = text(creation[@"mapId"]);
    if (mapId.length > 0) options.mapID = [GMSMapID mapIDWithIdentifier:mapId];
    self.map = [[GMSMapView alloc] initWithOptions:options];
    self.map.delegate = self;
    self.map.accessibilityIdentifier = @"google-map";
    [self addSubview:self.map];
    self.markers = [NSMutableDictionary dictionary];
    self.shapes = [NSMutableDictionary dictionary];
    self.icons = [NSCache new];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.map.frame = self.bounds;
    self.banner.frame = CGRectMake(8, 8, self.bounds.size.width - 16, 44);
}

- (void)showBanner:(BOOL)debug {
    if (!debug || api_key.length > 0) {
        [self.banner removeFromSuperview];
        self.banner = nil;
        return;
    }
    if (self.banner != nil) return;
    UILabel *l = [UILabel new];
    l.text = @"Google Maps: no iOS key. Set [google_maps] ios-key or VEX_GOOGLE_MAPS_IOS_KEY.";
    l.numberOfLines = 2;
    l.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
    l.textColor = UIColor.whiteColor;
    l.backgroundColor = [UIColor colorWithRed:0.75 green:0.1 blue:0.1 alpha:0.9];
    l.textAlignment = NSTextAlignmentCenter;
    l.accessibilityIdentifier = @"google-maps-missing-key";
    l.accessibilityLabel = @"google-maps-missing-key";
    self.banner = l;
    [self addSubview:l];
    [self setNeedsLayout];
}

- (void)moveCamera:(GMSCameraUpdate *)update animation:(double)ms {
    if (ms == 0) {
        [self.map moveCamera:update];
        return;
    }
    if (ms > 0) {
        [CATransaction begin];
        [CATransaction setAnimationDuration:ms / 1000.0];
    }
    [self.map animateWithCameraUpdate:update];
    if (ms > 0) [CATransaction commit];
}

- (void)setCamera:(NSDictionary *)c {
    CLLocationCoordinate2D target = coordinate(c[@"target"]);
    if (!CLLocationCoordinate2DIsValid(target)) return;
    GMSCameraPosition *now = self.map.camera;
    double zoom = number(c[@"zoom"]), tilt = number(c[@"tilt"]), bearing = number(c[@"bearing"]);
    // A value the map already shows, such as the one its own idle wrote,
    // moves nothing.
    if (fabs(now.target.latitude - target.latitude) < 1e-7 && fabs(now.target.longitude - target.longitude) < 1e-7 &&
        fabs(now.zoom - zoom) < 1e-4 && fabs(now.viewingAngle - tilt) < 1e-4 && fabs(now.bearing - bearing) < 1e-4) {
        return;
    }
    GMSCameraPosition *p = [GMSCameraPosition cameraWithTarget:target zoom:zoom bearing:bearing viewingAngle:tilt];
    [self moveCamera:[GMSCameraUpdate setCamera:p] animation:number(c[@"animation"])];
}

- (void)setPadding:(NSArray *)p {
    if (p.count != 4) return;
    BOOL rtl = self.host.rightToLeft;
    double leading = number(p[1]), trailing = number(p[3]);
    self.map.padding = UIEdgeInsetsMake(number(p[0]), rtl ? trailing : leading, number(p[2]), rtl ? leading : trailing);
}

- (void)setProperty:(NSString *)name value:(id)v {
    GMSUISettings *s = self.map.settings;
    if ([name isEqualToString:@"camera"]) {
        [self setCamera:v];
    } else if ([name isEqualToString:@"mapType"]) {
        NSDictionary *types = @{@"satellite" : @(kGMSTypeSatellite), @"hybrid" : @(kGMSTypeHybrid), @"terrain" : @(kGMSTypeTerrain), @"none" : @(kGMSTypeNone)};
        self.map.mapType = (GMSMapViewType)([types[text(v) ?: @""] integerValue] ?: kGMSTypeNormal);
    } else if ([name isEqualToString:@"style"]) {
        NSError *error = nil;
        self.map.mapStyle = text(v) != nil ? [GMSMapStyle styleWithJSONString:v error:&error] : nil;
        self.styleError = error.localizedDescription;
    } else if ([name isEqualToString:@"colorScheme"]) {
        NSString *c = text(v);
        self.map.overrideUserInterfaceStyle = [c isEqualToString:@"light"]  ? UIUserInterfaceStyleLight
                                              : [c isEqualToString:@"dark"] ? UIUserInterfaceStyleDark
                                                                            : UIUserInterfaceStyleUnspecified;
    } else if ([name isEqualToString:@"gestures"]) {
        s.scrollGestures = flag(v[@"scroll"]);
        s.zoomGestures = flag(v[@"zoom"]);
        s.rotateGestures = flag(v[@"rotate"]);
        s.tiltGestures = flag(v[@"tilt"]);
    } else if ([name isEqualToString:@"controls"]) {
        s.compassButton = flag(v[@"compass"]);
        s.myLocationButton = flag(v[@"myLocationButton"]);
        s.indoorPicker = flag(v[@"indoorPicker"]);
    } else if ([name isEqualToString:@"layers"]) {
        self.map.trafficEnabled = flag(v[@"traffic"]);
        self.map.buildingsEnabled = flag(v[@"buildings"]);
        self.map.indoorEnabled = flag(v[@"indoor"]);
    } else if ([name isEqualToString:@"myLocation"]) {
        self.map.myLocationEnabled = flag(v);
    } else if ([name isEqualToString:@"padding"]) {
        [self setPadding:v];
    } else if ([name isEqualToString:@"zoomRange"]) {
        NSArray *r = [v isKindOfClass:[NSArray class]] ? v : nil;
        [self.map setMinZoom:r.count == 2 ? number(r[0]) : kGMSMinZoomLevel maxZoom:r.count == 2 ? number(r[1]) : kGMSMaxZoomLevel];
    } else if ([name isEqualToString:@"bounds"]) {
        NSArray *b = [v isKindOfClass:[NSArray class]] ? v : nil;
        self.map.cameraTargetBounds = b.count == 2 ? [[GMSCoordinateBounds alloc] initWithCoordinate:coordinate(b[0]) coordinate:coordinate(b[1])] : nil;
    } else if ([name isEqualToString:@"debug"]) {
        [self showBanner:flag(v)];
    }
}

// Returns the image the marker icon record [icon] names, nil for the
// standard pin.
- (UIImage *)icon:(NSDictionary *)icon {
    NSString *kind = text(icon[@"kind"]);
    if ([kind isEqualToString:@"hue"]) {
        NSString *key = [NSString stringWithFormat:@"hue:%g", number(icon[@"hue"])];
        UIImage *i = [self.icons objectForKey:key];
        if (i == nil) {
            i = [GMSMarker markerImageWithColor:[UIColor colorWithHue:number(icon[@"hue"]) / 360.0 saturation:1 brightness:1 alpha:1]];
            [self.icons setObject:i forKey:key];
        }
        return i;
    }
    if ([kind isEqualToString:@"asset"]) {
        NSString *key = [NSString stringWithFormat:@"asset:%@:%g:%g", icon[@"name"], number(icon[@"width"]), number(icon[@"height"])];
        UIImage *i = [self.icons objectForKey:key];
        if (i == nil) {
            i = [UIImage imageNamed:text(icon[@"name"]) ?: @""];
            CGSize size = CGSizeMake(number(icon[@"width"]), number(icon[@"height"]));
            if (i != nil && size.width > 0 && size.height > 0) {
                i = [[[UIGraphicsImageRenderer alloc] initWithSize:size] imageWithActions:^(UIGraphicsImageRendererContext *c) {
                  (void)c;
                  [i drawInRect:CGRectMake(0, 0, size.width, size.height)];
                }];
            }
            if (i != nil) [self.icons setObject:i forKey:key];
        }
        return i;
    }
    if ([kind isEqualToString:@"bytes"]) {
        NSData *d = icon[@"data"];
        NSString *key = [NSString stringWithFormat:@"bytes:%lu:%lu:%g", (unsigned long)d.length, (unsigned long)d.hash, number(icon[@"scale"])];
        UIImage *i = [self.icons objectForKey:key];
        if (i == nil && [d isKindOfClass:[NSData class]]) {
            i = [UIImage imageWithData:d scale:MAX(number(icon[@"scale"]), 1)];
            if (i != nil) [self.icons setObject:i forKey:key];
        }
        return i;
    }
    return nil;
}

- (void)setMarker:(NSString *)key value:(NSDictionary *)m {
    GMSMarker *marker = self.markers[key];
    if (marker == nil) {
        marker = [GMSMarker new];
        marker.userData = key;
        self.markers[key] = marker;
    }
    marker.position = coordinate(m[@"position"]);
    marker.icon = [self icon:m[@"icon"]];
    marker.groundAnchor = point(m[@"anchor"]);
    marker.infoWindowAnchor = point(m[@"infoWindowAnchor"]);
    marker.title = text(m[@"title"]);
    marker.snippet = text(m[@"snippet"]);
    marker.opacity = (float)number(m[@"alpha"]);
    marker.rotation = number(m[@"rotation"]);
    marker.flat = flag(m[@"flat"]);
    marker.draggable = flag(m[@"draggable"]);
    marker.zIndex = (int)number(m[@"zIndex"]);
    marker.accessibilityLabel = [@"marker-" stringByAppendingString:key];
    marker.map = flag(m[@"visible"]) ? self.map : nil;
}

- (void)setShape:(NSString *)key value:(NSDictionary *)v in:(NSString *)collection {
    NSMutableDictionary<NSString *, GMSOverlay *> *shapes = self.shapes[collection];
    if (shapes == nil) {
        shapes = [NSMutableDictionary dictionary];
        self.shapes[collection] = shapes;
    }
    GMSOverlay *o = shapes[key];
    if ([collection isEqualToString:@"polylines"]) {
        GMSPolyline *l = (GMSPolyline *)o ?: [GMSPolyline new];
        l.path = path(v[@"points"]);
        l.strokeColor = color(v[@"color"]);
        l.strokeWidth = number(v[@"width"]);
        l.geodesic = flag(v[@"geodesic"]);
        o = l;
    } else if ([collection isEqualToString:@"polygons"]) {
        GMSPolygon *p = (GMSPolygon *)o ?: [GMSPolygon new];
        p.path = path(v[@"points"]);
        NSMutableArray *holes = [NSMutableArray array];
        for (id h in v[@"holes"]) [holes addObject:path(h)];
        p.holes = holes;
        p.fillColor = color(v[@"fillColor"]);
        p.strokeColor = color(v[@"strokeColor"]);
        p.strokeWidth = number(v[@"strokeWidth"]);
        p.geodesic = flag(v[@"geodesic"]);
        o = p;
    } else {
        GMSCircle *c = (GMSCircle *)o ?: [GMSCircle new];
        c.position = coordinate(v[@"center"]);
        c.radius = number(v[@"radius"]);
        c.fillColor = color(v[@"fillColor"]);
        c.strokeColor = color(v[@"strokeColor"]);
        c.strokeWidth = number(v[@"strokeWidth"]);
        o = c;
    }
    o.userData = @[ collection, key ];
    o.tappable = flag(v[@"tappable"]);
    o.zIndex = (int)number(v[@"zIndex"]);
    o.map = flag(v[@"visible"]) ? self.map : nil;
    shapes[key] = o;
}

- (void)reply:(NSString *)key value:(id)value {
    [self.host emit:@"reply" value:@{@"id" : key, @"value" : value ?: [NSNull null]}];
}

- (void)run:(NSString *)key command:(NSDictionary *)c {
    NSString *op = text(c[@"op"]);
    double ms = number(c[@"animation"]);
    GMSProjection *projection = self.map.projection;
    id answer = nil;
    if ([op isEqualToString:@"fit"]) {
        NSArray *b = c[@"bounds"];
        GMSCoordinateBounds *bounds = [[GMSCoordinateBounds alloc] initWithCoordinate:coordinate(b[0]) coordinate:coordinate(b[1])];
        [self moveCamera:[GMSCameraUpdate fitBounds:bounds withPadding:number(c[@"padding"])] animation:ms];
    } else if ([op isEqualToString:@"zoomBy"]) {
        GMSCameraUpdate *u = c[@"focus"] != nil ? [GMSCameraUpdate zoomBy:(float)number(c[@"amount"]) atPoint:point(c[@"focus"])]
                                                : [GMSCameraUpdate zoomBy:(float)number(c[@"amount"])];
        [self moveCamera:u animation:ms];
    } else if ([op isEqualToString:@"scrollBy"]) {
        CGPoint p = point(c[@"offset"]);
        [self moveCamera:[GMSCameraUpdate scrollByX:p.x Y:p.y] animation:ms];
    } else if ([op isEqualToString:@"visibleRegion"]) {
        GMSCoordinateBounds *b = [[GMSCoordinateBounds alloc] initWithRegion:projection.visibleRegion];
        answer = @[ pair(b.southWest), pair(b.northEast) ];
    } else if ([op isEqualToString:@"screenPoint"]) {
        CGPoint p = [projection pointForCoordinate:coordinate(c[@"position"])];
        answer = @[ @(p.x), @(p.y) ];
    } else if ([op isEqualToString:@"position"]) {
        answer = pair([projection coordinateForPoint:point(c[@"point"])]);
    } else if ([op isEqualToString:@"showInfoWindow"]) {
        self.map.selectedMarker = self.markers[text(c[@"id"]) ?: @""];
    } else if ([op isEqualToString:@"hideInfoWindow"]) {
        if (self.map.selectedMarker == self.markers[text(c[@"id"]) ?: @""]) self.map.selectedMarker = nil;
    } else if ([op isEqualToString:@"isInfoWindowShown"]) {
        answer = @(self.map.selectedMarker != nil && self.map.selectedMarker == self.markers[text(c[@"id"]) ?: @""]);
    } else if ([op isEqualToString:@"snapshot"]) {
        UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithBounds:self.map.bounds];
        UIImage *image = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
          (void)ctx;
          [self.map drawViewHierarchyInRect:self.map.bounds afterScreenUpdates:YES];
        }];
        answer = UIImagePNGRepresentation(image);
    } else if ([op isEqualToString:@"styleError"]) {
        answer = self.styleError;
    }
    [self reply:key value:answer];
}

- (NSDictionary *)cameraValue:(GMSCameraPosition *)p {
    return @{@"target" : pair(p.target), @"zoom" : @(p.zoom), @"tilt" : @(p.viewingAngle), @"bearing" : @(p.bearing)};
}

- (void)mapView:(GMSMapView *)mapView willMove:(BOOL)gesture {
    [self.host emit:@"cameraMoveStart" value:@{@"reason" : gesture ? @"gesture" : @"code"}];
}

- (void)mapView:(GMSMapView *)mapView didChangeCameraPosition:(GMSCameraPosition *)position {
    if ([self.host isListening:@"cameraMove"]) [self.host emit:@"cameraMove" value:[self cameraValue:position]];
}

- (void)mapView:(GMSMapView *)mapView idleAtCameraPosition:(GMSCameraPosition *)position {
    [self.host emit:@"camera" value:[self cameraValue:position]];
}

- (void)mapView:(GMSMapView *)mapView didTapAtCoordinate:(CLLocationCoordinate2D)c {
    [self.host emit:@"tap" value:pair(c)];
}

- (void)mapView:(GMSMapView *)mapView didLongPressAtCoordinate:(CLLocationCoordinate2D)c {
    [self.host emit:@"longPress" value:pair(c)];
}

- (BOOL)mapView:(GMSMapView *)mapView didTapMarker:(GMSMarker *)marker {
    [self.host emit:@"markerTap" value:@{@"id" : marker.userData ?: @""}];
    return NO;
}

- (void)mapView:(GMSMapView *)mapView didTapInfoWindowOfMarker:(GMSMarker *)marker {
    [self.host emit:@"infoWindowTap" value:@{@"id" : marker.userData ?: @""}];
}

- (void)drag:(GMSMarker *)marker phase:(NSString *)phase {
    [self.host emit:@"markerDrag" value:@{@"id" : marker.userData ?: @"", @"phase" : phase, @"target" : pair(marker.position)}];
}

- (void)mapView:(GMSMapView *)mapView didBeginDraggingMarker:(GMSMarker *)marker {
    [self drag:marker phase:@"start"];
}

- (void)mapView:(GMSMapView *)mapView didDragMarker:(GMSMarker *)marker {
    [self drag:marker phase:@"drag"];
}

- (void)mapView:(GMSMapView *)mapView didEndDraggingMarker:(GMSMarker *)marker {
    [self drag:marker phase:@"end"];
}

- (void)mapView:(GMSMapView *)mapView didTapOverlay:(GMSOverlay *)overlay {
    NSArray *d = overlay.userData;
    if (d.count == 2) [self.host emit:@"shapeTap" value:@{@"collection" : d[0], @"id" : d[1]}];
}

@end

@interface VXGMFactory : NSObject <VXUIPlatformViewFactory>
@end

@implementation VXGMFactory

- (UIView *)createWithHost:(VXUIPlatformHost *)host creation:(NSDictionary<NSString *, id> *)creation {
    return [[VXGMView alloc] initWithHost:host creation:creation];
}

- (void)view:(UIView *)view setProperty:(NSString *)name value:(id)value {
    [(VXGMView *)view setProperty:name value:value];
}

- (void)view:(UIView *)view setItem:(NSString *)key value:(id)value inCollection:(NSString *)collection {
    VXGMView *v = (VXGMView *)view;
    if (![value isKindOfClass:[NSDictionary class]]) return;
    if ([collection isEqualToString:@"markers"]) {
        [v setMarker:key value:value];
    } else if ([collection isEqualToString:@"commands"]) {
        [v run:key command:value];
    } else {
        [v setShape:key value:value in:collection];
    }
}

- (void)view:(UIView *)view removeItem:(NSString *)key fromCollection:(NSString *)collection {
    VXGMView *v = (VXGMView *)view;
    if ([collection isEqualToString:@"markers"]) {
        v.markers[key].map = nil;
        [v.markers removeObjectForKey:key];
    } else if (![collection isEqualToString:@"commands"]) {
        v.shapes[collection][key].map = nil;
        [v.shapes[collection] removeObjectForKey:key];
    }
}

- (void)destroyView:(UIView *)view {
    VXGMView *v = (VXGMView *)view;
    [v.map clear];
    v.map.delegate = nil;
}

@end

void VXGoogleMapsRegister(NSDictionary<NSString *, NSString *> *settings) {
    vxgm_keep_settings(settings);
    api_key = settings[@"google_maps.ios-key"];
    if (api_key.length > 0) {
        [GMSServices provideAPIKey:api_key];
    } else {
        NSLog(@"google_maps: no iOS key; set [google_maps] ios-key in package.toml or VEX_GOOGLE_MAPS_IOS_KEY");
    }
    VXUIRegisterPlatformView(@"google_maps.map", [VXGMFactory new]);
}
