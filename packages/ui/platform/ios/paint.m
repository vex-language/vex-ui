// Gradients and transforms: what the paint properties draw beyond a layer's
// own colours.
#import "vxui_ios.h"

#import <QuartzCore/QuartzCore.h>

#include <math.h>
#include <string.h>

@implementation VXUIGradient {
    float _geometry[4];
    NSData *_stops;
}

- (instancetype)initWithRecord:(const vxui_gradient *)g {
    self = [super init];
    if (self) {
        _kind = g->kind;
        _count = g->count;
        memcpy(_geometry, g->geometry, sizeof _geometry);
        _stops = [NSData dataWithBytes:g->stops length:48 * (size_t)g->count];
    }
    return self;
}

- (float)geometry:(int)i {
    return _geometry[i];
}

- (void)stop:(uint32_t)i location:(float *)at light:(vxui_color *)light dark:(vxui_color *)dark {
    vxui_gradient g = {_kind, _count, {0}, _stops.bytes};
    vxui_gradient_stop_at(&g, i, at, light, dark);
}

- (UIColor *)colorAt:(uint32_t)i {
    float at;
    vxui_color light, dark;
    [self stop:i location:&at light:&light dark:&dark];
    if (memcmp(&light, &dark, sizeof light) == 0) return vxui_ios_color(light);
    return vxui_ios_dynamic_color(light, dark);
}

- (UIColor *)firstColor {
    return [self colorAt:0];
}

- (void)applyTo:(CAGradientLayer *)layer size:(CGSize)size traits:(UITraitCollection *)traits rtl:(bool)rtl {
    uint32_t n = _count;
    float g[4];
    memcpy(g, _geometry, sizeof g);
    // Stops in drawing order, each a location and the stop it takes.
    double at[n];
    uint32_t from[n];
    for (uint32_t i = 0; i < n; i++) {
        float l;
        vxui_color light, dark;
        [self stop:i location:&l light:&light dark:&dark];
        at[i] = l;
        from[i] = i;
    }
    if (rtl) g[0] = 1 - g[0];
    if (_kind == 0 && rtl) g[2] = 1 - g[2];
    bool reversed = false;
    if (_kind == 2) {
        // A mirrored sweep runs the other way from the mirrored angles; a
        // sweep that goes back is drawn forward with its stops reversed.
        if (rtl) {
            float s = g[2];
            g[2] = 180 - g[3];
            g[3] = 180 - s;
            reversed = !reversed;
        }
        if (g[3] < g[2]) {
            float s = g[2];
            g[2] = g[3];
            g[3] = s;
            reversed = !reversed;
        }
    }
    if (reversed) {
        for (uint32_t i = 0; i < n; i++) {
            from[i] = n - 1 - i;
            float l;
            vxui_color light, dark;
            [self stop:from[i] location:&l light:&light dark:&dark];
            at[i] = 1 - l;
        }
    }
    NSMutableArray *colors = [NSMutableArray arrayWithCapacity:n];
    NSMutableArray<NSNumber *> *locations = [NSMutableArray arrayWithCapacity:n];
    double w = MAX(size.width, 1), h = MAX(size.height, 1);
    // A negative end radius reaches half the shorter side.
    if (_kind == 1 && g[3] < 0) g[3] = MIN(size.width, size.height) / 2;
    for (uint32_t i = 0; i < n; i++) {
        double l = at[i];
        if (_kind == 1) {
            double end = MAX(g[3], 0.0001);
            l = (g[2] + l * (g[3] - g[2])) / end;
        } else if (_kind == 2) {
            l = MIN(1.0, l * (g[3] - g[2]) / 360.0);
        }
        [colors addObject:(id)[[self colorAt:from[i]] resolvedColorWithTraitCollection:traits].CGColor];
        [locations addObject:@(l)];
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    switch (_kind) {
    case 1:
        layer.type = kCAGradientLayerRadial;
        layer.startPoint = CGPointMake(g[0], g[1]);
        layer.endPoint = CGPointMake(g[0] + g[3] / w, g[1] + g[3] / h);
        break;
    case 2: {
        double a = g[2] * M_PI / 180;
        layer.type = kCAGradientLayerConic;
        layer.startPoint = CGPointMake(g[0], g[1]);
        layer.endPoint = CGPointMake(g[0] + cos(a) * MAX(w, h) / w, g[1] + sin(a) * MAX(w, h) / h);
        break;
    }
    default:
        layer.type = kCAGradientLayerAxial;
        layer.startPoint = CGPointMake(g[0], g[1]);
        layer.endPoint = CGPointMake(g[2], g[3]);
        break;
    }
    layer.colors = colors;
    layer.locations = locations;
    [CATransaction commit];
}

- (UIImage *)imageOfSize:(CGSize)size traits:(UITraitCollection *)traits rtl:(bool)rtl {
    static CAGradientLayer *drawn;
    if (drawn == nil) drawn = [CAGradientLayer layer];
    drawn.frame = (CGRect){CGPointZero, size};
    [self applyTo:drawn size:size traits:traits rtl:rtl];
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat formatForTraitCollection:traits];
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:size format:f];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *c) {
        [drawn renderInContext:c.CGContext];
    }];
}
@end

// Returns whether [v] lays out right to left.
static bool rtl_of(UIView *v) {
    return v.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
}

void vxui_ios_set_background_gradient(UIView *v, VXUIPaint *p, VXUIGradient *g) {
    p.background = g;
    if (g == nil) {
        [p.backgroundLayer removeFromSuperlayer];
        p.backgroundLayer = nil;
        return;
    }
    v.backgroundColor = nil;
    if (p.backgroundLayer == nil) {
        p.backgroundLayer = [CAGradientLayer layer];
        [v.layer insertSublayer:p.backgroundLayer atIndex:0];
    }
    vxui_ios_layout_paint(v);
}

void vxui_ios_layout_paint(UIView *v) {
    VXUIPaint *p = vxui_ios_paint(v);
    if (p.background == nil) return;
    CGSize s = v.bounds.size;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    p.backgroundLayer.frame = (CGRect){CGPointZero, s};
    [CATransaction commit];
    [p.background applyTo:p.backgroundLayer size:s traits:v.traitCollection rtl:rtl_of(v)];
}

void vxui_ios_apply_transform(UIView *v) {
    VXUIPaint *p = vxui_ios_paint(v);
    if (p == nil) return;
    CGSize s = v.bounds.size;
    CGPoint was = v.layer.anchorPoint;
    CGPoint origin = CGPointMake(v.center.x - s.width * was.x, v.center.y - s.height * was.y);
    CGPoint a = CGPointMake(rtl_of(v) ? 1 - p.anchor.x : p.anchor.x, p.anchor.y);
    v.layer.anchorPoint = a;
    v.center = CGPointMake(origin.x + s.width * a.x, origin.y + s.height * a.y);
    CATransform3D t = CATransform3DMakeScale(p.scaleX, p.scaleY, 1);
    if (p.rotation != 0) t = CATransform3DConcat(t, CATransform3DMakeRotation(p.rotation * M_PI / 180, 0, 0, 1));
    if (p.rotationX != 0 || p.rotationY != 0) {
        t = CATransform3DConcat(t, CATransform3DMakeRotation(p.rotationY * M_PI / 180, 0, 1, 0));
        t = CATransform3DConcat(t, CATransform3DMakeRotation(p.rotationX * M_PI / 180, 1, 0, 0));
        CATransform3D eye = CATransform3DIdentity;
        eye.m34 = -1 / MAX(p.perspective, 1);
        t = CATransform3DConcat(t, eye);
    }
    v.layer.transform = t;
}
