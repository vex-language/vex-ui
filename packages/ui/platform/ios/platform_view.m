// Platform views: the factories packages register, the container each view
// lives in, platform values as Foundation objects, and the host object
// through which factories send events.
#import "VXUIPlatformView.h"
#import "vxui_ios.h"

#include <math.h>

#ifdef VEX_DEBUG
#define STOP_ON_MISSING 1
#else
#define STOP_ON_MISSING 0
#endif

static NSMutableDictionary<NSString *, id<VXUIPlatformViewFactory>> *factories;

void VXUIRegisterPlatformView(NSString *kind, id<VXUIPlatformViewFactory> factory) {
    if (factories == nil) factories = [NSMutableDictionary dictionary];
    factories[kind] = factory;
}

@interface VXUIPlatformContainer : VXUIContainerView
@property(nonatomic, copy) NSString *kind;
@property(nonatomic, strong, nullable) id<VXUIPlatformViewFactory> factory;
@property(nonatomic, strong) VXUIPlatformHost *host;
@property(nonatomic, strong, nullable) UIView *content;
@property(nonatomic, strong) NSMutableDictionary<NSString *, id> *creation;
@property(nonatomic, strong) NSMutableDictionary<NSString *, id> *props;
@property(nonatomic, strong) NSMutableDictionary<NSString *, NSMutableDictionary<NSString *, id> *> *items;
@property(nonatomic, strong) NSMutableSet<NSString *> *listening;
@end

@interface VXUIPlatformHost ()
@property(nonatomic, weak) VXUIPlatformContainer *container;
@end

// Appends [value] in the tagged platform value encoding to [out].
static void encode(NSMutableData *out, id value);

@implementation VXUIPlatformHost

- (void)emit:(NSString *)name value:(id)value {
    VXUIPlatformContainer *c = self.container;
    if (c == nil || ![c.listening containsObject:name]) return;
    // Events never arrive while a buffer is applied.
    if (vxui_ios_applying()) {
        dispatch_async(dispatch_get_main_queue(), ^{
          [self emit:name value:value];
        });
        return;
    }
    uint32_t number = vxui_ios_intern_number(name);
    if (number == 0) return;
    NSMutableData *payload = [NSMutableData data];
    encode(payload, value);
    vxui_event e;
    memset(&e, 0, sizeof e);
    e.id = (uint32_t)c.tag;
    e.kind = VXUI_EVENT_platform;
    e.serial = number;
    e.time = CACurrentMediaTime();
    vxui_ios_core()->send_event(&e, payload.bytes, payload.length);
}

- (BOOL)isListening:(NSString *)name {
    return [self.container.listening containsObject:name];
}

- (BOOL)dark {
    UIView *v = self.container ?: vxui_ios_view(0);
    return v.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
}

- (BOOL)rightToLeft {
    UIView *v = self.container ?: vxui_ios_view(0);
    return v.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
}

- (double)textScale {
    UIView *v = self.container ?: vxui_ios_view(0);
    return [[UIFontMetrics defaultMetrics] scaledValueForValue:1 compatibleWithTraitCollection:v.traitCollection];
}

@end

@implementation VXUIPlatformContainer

- (void)layoutSubviews {
    [super layoutSubviews];
    self.content.frame = self.bounds;
}

@end

// The platform views created in the buffer being applied whose factories
// haven't made their views yet, waiting for their creation properties.
static NSMutableArray<VXUIPlatformContainer *> *pending;

UIView *vxui_ios_platform_create(NSString *kind) {
    VXUIPlatformContainer *c = [VXUIPlatformContainer new];
    c.kind = kind;
    c.factory = factories[kind];
    c.host = [VXUIPlatformHost new];
    c.host.container = c;
    c.creation = [NSMutableDictionary dictionary];
    c.props = [NSMutableDictionary dictionary];
    c.items = [NSMutableDictionary dictionary];
    c.listening = [NSMutableSet set];
    if (c.factory == nil && STOP_ON_MISSING) {
        fprintf(stderr, "vxui ios: no platform view factory is registered for \"%s\"\n", kind.UTF8String);
        abort();
    }
    if (pending == nil) pending = [NSMutableArray array];
    [pending addObject:c];
    return c;
}

bool vxui_ios_is_platform(UIView *v) {
    return [v isKindOfClass:[VXUIPlatformContainer class]];
}

void vxui_ios_platform_flush(void) {
    if (pending.count == 0) return;
    NSArray<VXUIPlatformContainer *> *made = pending;
    pending = nil;
    for (VXUIPlatformContainer *c in made) {
        if (c.factory == nil) continue;
        UIView *content = [c.factory createWithHost:c.host creation:[c.creation copy]];
        content.frame = c.bounds;
        [c addSubview:content];
        c.content = content;
    }
}

void vxui_ios_platform_set(UIView *v, NSString *name, id value, bool creation) {
    VXUIPlatformContainer *c = (VXUIPlatformContainer *)v;
    if (creation) {
        c.creation[name] = value;
        return;
    }
    if (value == [NSNull null]) {
        [c.props removeObjectForKey:name];
    } else {
        c.props[name] = value;
    }
    if (c.content != nil) [c.factory view:c.content setProperty:name value:value];
}

void vxui_ios_platform_set_item(UIView *v, NSString *collection, NSString *key, id value) {
    VXUIPlatformContainer *c = (VXUIPlatformContainer *)v;
    NSMutableDictionary<NSString *, id> *items = c.items[collection];
    if (items == nil) {
        items = [NSMutableDictionary dictionary];
        c.items[collection] = items;
    }
    items[key] = value;
    if (c.content != nil && [c.factory respondsToSelector:@selector(view:setItem:value:inCollection:)]) {
        [c.factory view:c.content setItem:key value:value inCollection:collection];
    }
}

void vxui_ios_platform_remove_item(UIView *v, NSString *collection, NSString *key) {
    VXUIPlatformContainer *c = (VXUIPlatformContainer *)v;
    [c.items[collection] removeObjectForKey:key];
    if (c.items[collection].count == 0) [c.items removeObjectForKey:collection];
    if (c.content != nil && [c.factory respondsToSelector:@selector(view:removeItem:fromCollection:)]) {
        [c.factory view:c.content removeItem:key fromCollection:collection];
    }
}

void vxui_ios_platform_listen(UIView *v, NSString *name, bool on) {
    VXUIPlatformContainer *c = (VXUIPlatformContainer *)v;
    if (on) {
        [c.listening addObject:name];
    } else {
        [c.listening removeObject:name];
    }
}

void vxui_ios_platform_destroy(UIView *v) {
    VXUIPlatformContainer *c = (VXUIPlatformContainer *)v;
    [pending removeObject:c];
    if (c.content != nil && [c.factory respondsToSelector:@selector(destroyView:)]) [c.factory destroyView:c.content];
    [c.content removeFromSuperview];
    c.content = nil;
    c.host.container = nil;
}

// Reads platform values from the tagged encoding.
typedef struct {
    const uint8_t *p;
    size_t len;
    size_t pos;
    bool failed;
} reader;

static bool take(reader *r, void *out, size_t n) {
    if (r->failed || r->len - r->pos < n) {
        r->failed = true;
        return false;
    }
    memcpy(out, r->p + r->pos, n);
    r->pos += n;
    return true;
}

static NSString *take_string(reader *r) {
    uint32_t n = 0;
    if (!take(r, &n, 4) || r->len - r->pos < n) {
        r->failed = true;
        return nil;
    }
    NSString *s = [[NSString alloc] initWithBytes:r->p + r->pos length:n encoding:NSUTF8StringEncoding];
    r->pos += n;
    if (s == nil) r->failed = true;
    return s;
}

static id decode(reader *r, int depth) {
    uint8_t tag = 0;
    if (depth > 64 || !take(r, &tag, 1)) return nil;
    switch (tag) {
    case VXUI_VALUE_none:
        return [NSNull null];
    case VXUI_VALUE_int: {
        int64_t v = 0;
        return take(r, &v, 8) ? @(v) : nil;
    }
    case VXUI_VALUE_float: {
        double v = 0;
        return take(r, &v, 8) ? @(v) : nil;
    }
    case VXUI_VALUE_bool: {
        uint8_t v = 0;
        return take(r, &v, 1) && v <= 1 ? [NSNumber numberWithBool:v == 1] : nil;
    }
    case VXUI_VALUE_string:
        return take_string(r);
    case VXUI_VALUE_color: {
        vxui_color c;
        if (!take(r, &c.r, 4) || !take(r, &c.g, 4) || !take(r, &c.b, 4) || !take(r, &c.a, 4) || !take(r, &c.semantic, 4)) {
            return nil;
        }
        return vxui_ios_color(c);
    }
    case VXUI_VALUE_bytes: {
        uint32_t n = 0;
        if (!take(r, &n, 4) || r->len - r->pos < n) return nil;
        NSData *d = [NSData dataWithBytes:r->p + r->pos length:n];
        r->pos += n;
        return d;
    }
    case VXUI_VALUE_list: {
        uint32_t n = 0;
        if (!take(r, &n, 4)) return nil;
        NSMutableArray *a = [NSMutableArray arrayWithCapacity:MIN(n, 1024u)];
        for (uint32_t i = 0; i < n; i++) {
            id x = decode(r, depth + 1);
            if (x == nil) return nil;
            [a addObject:x];
        }
        return a;
    }
    case VXUI_VALUE_record: {
        uint32_t n = 0;
        if (!take(r, &n, 4)) return nil;
        NSMutableDictionary *m = [NSMutableDictionary dictionaryWithCapacity:MIN(n, 1024u)];
        for (uint32_t i = 0; i < n; i++) {
            NSString *k = take_string(r);
            id x = k != nil ? decode(r, depth + 1) : nil;
            if (x == nil) return nil;
            m[k] = x;
        }
        return m;
    }
    default:
        r->failed = true;
        return nil;
    }
}

id vxui_ios_platform_decode(const uint8_t *p, size_t len) {
    reader r = {p, len, 0, false};
    id v = decode(&r, 0);
    return v != nil && r.pos == len ? v : [NSNull null];
}

id vxui_ios_platform_object(const vxui_decoded *r) {
    switch (r->value) {
    case VXUI_VALUE_none:
        return [NSNull null];
    case VXUI_VALUE_int:
        return @(r->as.i);
    case VXUI_VALUE_float:
        return @(r->as.f);
    case VXUI_VALUE_bool:
        return [NSNumber numberWithBool:r->as.b];
    case VXUI_VALUE_string:
        return [[NSString alloc] initWithBytes:r->as.str.data length:r->as.str.len encoding:NSUTF8StringEncoding] ?: @"";
    case VXUI_VALUE_color:
        return vxui_ios_color(r->as.color);
    case VXUI_VALUE_bytes:
        return [NSData dataWithBytes:r->as.bytes.data length:r->as.bytes.len];
    case VXUI_VALUE_list:
    case VXUI_VALUE_record:
        return vxui_ios_platform_decode(r->as.bytes.data, r->as.bytes.len);
    default:
        return [NSNull null];
    }
}

static bool is_bool(NSNumber *n) {
    return CFGetTypeID((__bridge CFTypeRef)n) == CFBooleanGetTypeID();
}

static bool is_float(NSNumber *n) {
    const char *t = n.objCType;
    return strcmp(t, @encode(double)) == 0 || strcmp(t, @encode(float)) == 0;
}

static void put_counted(NSMutableData *out, NSData *d) {
    uint32_t n = (uint32_t)d.length;
    [out appendBytes:&n length:4];
    [out appendData:d];
}

static void put_tag(NSMutableData *out, uint8_t tag) {
    [out appendBytes:&tag length:1];
}

static void encode(NSMutableData *out, id value) {
    if (value == nil || value == [NSNull null]) {
        put_tag(out, VXUI_VALUE_none);
    } else if ([value isKindOfClass:[NSNumber class]]) {
        NSNumber *n = value;
        if (is_bool(n)) {
            put_tag(out, VXUI_VALUE_bool);
            uint8_t b = n.boolValue ? 1 : 0;
            [out appendBytes:&b length:1];
        } else if (is_float(n)) {
            put_tag(out, VXUI_VALUE_float);
            double d = n.doubleValue;
            [out appendBytes:&d length:8];
        } else {
            put_tag(out, VXUI_VALUE_int);
            int64_t i = n.longLongValue;
            [out appendBytes:&i length:8];
        }
    } else if ([value isKindOfClass:[NSString class]]) {
        put_tag(out, VXUI_VALUE_string);
        put_counted(out, [value dataUsingEncoding:NSUTF8StringEncoding]);
    } else if ([value isKindOfClass:[UIColor class]]) {
        CGFloat r = 0, g = 0, b = 0, a = 0;
        [(UIColor *)value getRed:&r green:&g blue:&b alpha:&a];
        float c[4] = {(float)r, (float)g, (float)b, (float)a};
        uint32_t semantic = 0;
        put_tag(out, VXUI_VALUE_color);
        [out appendBytes:c length:16];
        [out appendBytes:&semantic length:4];
    } else if ([value isKindOfClass:[NSData class]]) {
        put_tag(out, VXUI_VALUE_bytes);
        put_counted(out, value);
    } else if ([value isKindOfClass:[NSArray class]]) {
        NSArray *a = value;
        uint32_t n = (uint32_t)a.count;
        put_tag(out, VXUI_VALUE_list);
        [out appendBytes:&n length:4];
        for (id x in a) encode(out, x);
    } else if ([value isKindOfClass:[NSDictionary class]]) {
        NSDictionary *m = value;
        NSArray *keys = [m.allKeys sortedArrayUsingSelector:@selector(compare:)];
        uint32_t n = (uint32_t)keys.count;
        put_tag(out, VXUI_VALUE_record);
        [out appendBytes:&n length:4];
        for (NSString *k in keys) {
            put_counted(out, [k dataUsingEncoding:NSUTF8StringEncoding]);
            encode(out, m[k]);
        }
    } else {
        put_tag(out, VXUI_VALUE_none);
    }
}

NSData *vxui_ios_platform_encode(id value) {
    NSMutableData *out = [NSMutableData data];
    encode(out, value);
    return out;
}

// Returns [v] with no decimal point when it is whole, else in the fewest
// digits that read back as [v].
static NSString *number(double v) {
    if (v == floor(v) && fabs(v) < 1e15) return [NSString stringWithFormat:@"%lld", (long long)v];
    char buf[32];
    for (int digits = 1; digits <= 17; digits++) {
        snprintf(buf, sizeof buf, "%.*g", digits, v);
        if (strtod(buf, NULL) == v) break;
    }
    return @(buf);
}

NSString *vxui_ios_platform_printed(id value) {
    if (value == nil || value == [NSNull null]) return @"none";
    if ([value isKindOfClass:[NSNumber class]]) {
        NSNumber *n = value;
        if (is_bool(n)) return n.boolValue ? @"true" : @"false";
        if (is_float(n)) return number(n.doubleValue);
        return [NSString stringWithFormat:@"%lld", n.longLongValue];
    }
    if ([value isKindOfClass:[NSString class]]) {
        NSString *s = [value stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
        s = [s stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""];
        s = [s stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"];
        return [NSString stringWithFormat:@"\"%@\"", s];
    }
    if ([value isKindOfClass:[UIColor class]]) {
        CGFloat r = 0, g = 0, b = 0, a = 0;
        [(UIColor *)value getRed:&r green:&g blue:&b alpha:&a];
        return [NSString stringWithFormat:@"rgba(%@,%@,%@,%@)", number((float)r), number((float)g), number((float)b),
                                          number((float)a)];
    }
    if ([value isKindOfClass:[NSData class]]) return [NSString stringWithFormat:@"bytes(%lu)", (unsigned long)[value length]];
    if ([value isKindOfClass:[NSArray class]]) {
        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        for (id x in value) [parts addObject:vxui_ios_platform_printed(x)];
        return [NSString stringWithFormat:@"[%@]", [parts componentsJoinedByString:@","]];
    }
    if ([value isKindOfClass:[NSDictionary class]]) {
        NSDictionary *m = value;
        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        for (NSString *k in [m.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
            [parts addObject:[NSString stringWithFormat:@"%@:%@", k, vxui_ios_platform_printed(m[k])]];
        }
        return [NSString stringWithFormat:@"{%@}", [parts componentsJoinedByString:@","]];
    }
    return @"?";
}

NSArray<NSString *> *vxui_ios_platform_dump_props(UIView *v) {
    VXUIPlatformContainer *c = (VXUIPlatformContainer *)v;
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    [out addObject:[NSString stringWithFormat:@"factory=%@", vxui_ios_platform_printed(c.kind)]];
    for (NSString *k in c.creation) {
        [out addObject:[NSString stringWithFormat:@"create.%@=%@", k, vxui_ios_platform_printed(c.creation[k])]];
    }
    for (NSString *k in c.props) [out addObject:[NSString stringWithFormat:@"%@=%@", k, vxui_ios_platform_printed(c.props[k])]];
    return out;
}

NSArray<NSString *> *vxui_ios_platform_dump_events(UIView *v) {
    return ((VXUIPlatformContainer *)v).listening.allObjects;
}

NSArray<NSString *> *vxui_ios_platform_dump_items(UIView *v) {
    VXUIPlatformContainer *c = (VXUIPlatformContainer *)v;
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSString *collection in c.items) {
        NSDictionary<NSString *, id> *items = c.items[collection];
        for (NSString *key in items) {
            [out addObject:[NSString stringWithFormat:@"item %@/%@ %@", collection, key, vxui_ios_platform_printed(items[key])]];
        }
    }
    [out sortUsingSelector:@selector(compare:)];
    return out;
}

bool vxui_ios_platform_test_emit(UIView *v, NSString *name, const uint8_t *p, size_t len) {
    if (![v isKindOfClass:[VXUIPlatformContainer class]]) return false;
    VXUIPlatformContainer *c = (VXUIPlatformContainer *)v;
    if (![c.listening containsObject:name]) return false;
    [c.host emit:name value:vxui_ios_platform_decode(p, len)];
    return true;
}

// The factory of `test.echo`, the platform view the view tests use: a plain
// view, whose properties and items the container keeps for the read-back.
@interface VXUIEchoFactory : NSObject <VXUIPlatformViewFactory>
@end

@implementation VXUIEchoFactory

- (UIView *)createWithHost:(VXUIPlatformHost *)host creation:(NSDictionary<NSString *, id> *)creation {
    return [UIView new];
}

- (void)view:(UIView *)view setProperty:(NSString *)name value:(id)value {
}

@end

void vxui_ios_register_test_factories(void) {
    VXUIRegisterPlatformView(@"test.echo", [VXUIEchoFactory new]);
}
