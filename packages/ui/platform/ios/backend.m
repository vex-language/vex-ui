// The UIKit backend: the id table, and patch records applied to UIKit views.
#import "vxui_ios.h"

#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

// Whether a record of an op, kind or property this backend doesn't know
// stops the program, as in debug builds; release builds skip it.
#ifdef VEX_DEBUG
#define STOP_ON_UNKNOWN 1
#else
#define STOP_ON_UNKNOWN 0
#endif

@implementation VXUIScrollView
@end

@implementation VXUIContainerView
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) self.autoresizesSubviews = NO;
    return self;
}

- (void)layoutSubviews {
}
@end

// The ribbon reading DEBUG across the top trailing corner of its bounds,
// clipped to them; it takes no touches, so they reach the views below.
@interface VXUIDebugBadge : UIView
@end

@implementation VXUIDebugBadge {
    UILabel *_ribbon;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
        self.clipsToBounds = YES;
        _ribbon = [UILabel new];
        _ribbon.attributedText = [[NSAttributedString alloc] initWithString:@"DEBUG" attributes:@{
            NSFontAttributeName : [UIFont systemFontOfSize:9 weight:UIFontWeightBold],
            NSForegroundColorAttributeName : [UIColor whiteColor],
            NSKernAttributeName : @0.9,
        }];
        _ribbon.textAlignment = NSTextAlignmentCenter;
        _ribbon.backgroundColor = [UIColor colorWithRed:0xEF / 255.0 green:0x44 / 255.0 blue:0x44 / 255.0 alpha:0.85];
        [self addSubview:_ribbon];
    }
    return self;
}

// Lays the band at 45 degrees, its centre 25 points in from the top and
// trailing edges.
- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize s = self.bounds.size;
    bool rtl = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    _ribbon.transform = CGAffineTransformIdentity;
    _ribbon.bounds = CGRectMake(0, 0, (s.width + s.height) * 1.5, 18);
    _ribbon.center = CGPointMake(rtl ? 25 : s.width - 25, 25);
    _ribbon.transform = CGAffineTransformMakeRotation(rtl ? -M_PI_4 : M_PI_4);
}
@end

static void clip(UIView *v);

static UIButtonConfiguration *button_configuration(UIButtonConfiguration *c, UIFont *font);

@implementation VXUIButton
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _fontSize = 16;
        _title = @"";
        _icon = @"";
        _titleFont = [UIFont systemFontOfSize:16];
        _radius = NAN;
        [self restyle];
    }
    return self;
}

- (void)restyle {
    UIColor *accent = self.actionRole == VXUI_CASE_role_destructive ? [UIColor systemRedColor] : nil;
    UIButtonConfiguration *c;
    switch (self.look) {
    case VXUI_CASE_buttonStyle_tinted:
        c = [UIButtonConfiguration tintedButtonConfiguration];
        c.baseForegroundColor = self.titleColor ?: accent;
        c.baseBackgroundColor = accent;
        break;
    case VXUI_CASE_buttonStyle_filled:
        c = [UIButtonConfiguration filledButtonConfiguration];
        c.baseForegroundColor = self.titleColor;
        c.baseBackgroundColor = accent;
        break;
    case VXUI_CASE_buttonStyle_outlined: {
        c = [UIButtonConfiguration plainButtonConfiguration];
        c.baseForegroundColor = self.titleColor ?: accent;
        c.cornerStyle = UIButtonConfigurationCornerStyleMedium;
        UIBackgroundConfiguration *bg = c.background;
        bg.strokeColor = accent ?: self.tintColor;
        bg.strokeWidth = 1;
        c.background = bg;
        break;
    }
    case VXUI_CASE_buttonStyle_plain:
        c = [UIButtonConfiguration plainButtonConfiguration];
        c.baseForegroundColor = self.titleColor ?: [UIColor labelColor];
        break;
    default:
        c = [UIButtonConfiguration plainButtonConfiguration];
        c.baseForegroundColor = self.titleColor ?: accent;
        break;
    }
    // A clip outline on the button is its shape; else the radius set, if
    // any, rounds the shape of the looks that draw one.
    bool shaped = self.look == VXUI_CASE_buttonStyle_tinted || self.look == VXUI_CASE_buttonStyle_filled ||
                  self.look == VXUI_CASE_buttonStyle_outlined;
    bool clipped = vxui_ios_paint(self).clipOutline != VXUI_CASE_clipOutline_none;
    if (shaped && (clipped || !isnan(self.radius))) {
        c.cornerStyle = UIButtonConfigurationCornerStyleFixed;
        UIBackgroundConfiguration *bg = c.background;
        bg.cornerRadius = clipped ? 0 : self.radius;
        c.background = bg;
    }
    self.role = self.actionRole == VXUI_CASE_role_destructive ? UIButtonRoleDestructive
                : self.actionRole == VXUI_CASE_role_cancel    ? UIButtonRoleCancel
                                                              : UIButtonRoleNormal;
    if (self.flush && !shaped) {
        NSDirectionalEdgeInsets in = c.contentInsets;
        c.contentInsets = NSDirectionalEdgeInsetsMake(in.top, 0, in.bottom, 0);
    }
    c.title = self.iconOnly ? nil : self.title;
    if (self.icon.length > 0) {
        c.image = [UIImage systemImageNamed:self.icon];
        c.imagePadding = 6;
        c.preferredSymbolConfigurationForImage = [UIImageSymbolConfiguration configurationWithFont:self.titleFont];
    }
    self.configuration = button_configuration(c, self.titleFont);
}

- (void)tintColorDidChange {
    [super tintColorDidChange];
    if (self.look == VXUI_CASE_buttonStyle_outlined) [self restyle];
}

// Set here, not left to the system, which fills them in only while
// assistive technologies run.
- (BOOL)isAccessibilityElement {
    return YES;
}

- (UIAccessibilityTraits)accessibilityTraits {
    UIAccessibilityTraits t = self.actionRole == VXUI_CASE_role_link ? UIAccessibilityTraitLink : UIAccessibilityTraitButton;
    return self.enabled ? t : t | UIAccessibilityTraitNotEnabled;
}

- (NSString *)accessibilityLabel {
    return [super accessibilityLabel] ?: (self.iconOnly ? self.title : nil);
}

// Takes the touches of the views it holds, and those within the smallest
// touch area around a smaller frame.
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)event {
    if (self.hidden || !self.userInteractionEnabled || self.alpha < 0.01) return nil;
    return vxui_ios_in_target(self, p) ? self : nil;
}

- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)event {
    return vxui_ios_in_target(self, p);
}

- (CGSize)sizeThatFits:(CGSize)size {
    CGSize s = [super sizeThatFits:size];
    // A button showing only its icon keeps the platform's smallest tap
    // target.
    if (self.iconOnly) s = CGSizeMake(MAX(s.width, 44), MAX(s.height, 44));
    return s;
}

// The button's configuration sets the layer's corners when it lays out, so
// the clip set on it is applied again after.
- (void)layoutSubviews {
    [super layoutSubviews];
    if (vxui_ios_paint(self).clipOutline != VXUI_CASE_clipOutline_none) clip(self);
}
@end

@implementation VXUIPaint
- (instancetype)init {
    self = [super init];
    if (self) {
        _scaleX = 1;
        _scaleY = 1;
        _perspective = 1000;
        _anchor = CGPointMake(0.5, 0.5);
    }
    return self;
}
@end

@implementation VXUIShapeView {
    // The gradient fill, masked to the outline, and the stroke drawn over
    // it; made for the first gradient fill.
    CAGradientLayer *_gradientLayer;
    CAShapeLayer *_strokeLayer;
}

+ (Class)layerClass {
    return [CAShapeLayer class];
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
        _fill = [UIColor labelColor];
        [self registerForTraitChanges:@[ UITraitUserInterfaceStyle.class, UITraitAccessibilityContrast.class ]
                           withAction:@selector(redraw)];
        [self redraw];
    }
    return self;
}

- (void)setBounds:(CGRect)bounds {
    [super setBounds:bounds];
    [self redraw];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self redraw];
}

- (void)redraw {
    CAShapeLayer *layer = (CAShapeLayer *)self.layer;
    CGFloat w = self.strokeWidth;
    CGRect r = CGRectInset(self.bounds, w / 2, w / 2);
    if (r.size.width < 0 || r.size.height < 0) r = CGRectZero;
    CGFloat half = MIN(r.size.width, r.size.height) / 2;
    UIBezierPath *path;
    switch (self.outline) {
    case VXUI_CASE_outline_roundedRectangle:
        path = [UIBezierPath bezierPathWithRoundedRect:r cornerRadius:MIN(self.outlineRadius, half)];
        break;
    case VXUI_CASE_outline_circle:
        path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(CGRectGetMidX(r) - half, CGRectGetMidY(r) - half,
                                                                  2 * half, 2 * half)];
        break;
    case VXUI_CASE_outline_capsule:
        path = [UIBezierPath bezierPathWithRoundedRect:r cornerRadius:half];
        break;
    default:
        path = [UIBezierPath bezierPathWithRect:r];
        break;
    }
    UITraitCollection *t = self.traitCollection;
    layer.path = path.CGPath;
    CGColorRef stroke = [self.strokeColor resolvedColorWithTraitCollection:t].CGColor;
    if (self.fillGradient == nil) {
        [_gradientLayer removeFromSuperlayer];
        [_strokeLayer removeFromSuperlayer];
        _gradientLayer = nil;
        _strokeLayer = nil;
        layer.fillColor = [self.fill resolvedColorWithTraitCollection:t].CGColor;
        layer.strokeColor = stroke;
        layer.lineWidth = w;
        return;
    }
    if (_gradientLayer == nil) {
        _gradientLayer = [CAGradientLayer layer];
        _gradientLayer.mask = [CAShapeLayer layer];
        _strokeLayer = [CAShapeLayer layer];
        _strokeLayer.fillColor = nil;
        [layer addSublayer:_gradientLayer];
        [layer addSublayer:_strokeLayer];
    }
    layer.fillColor = nil;
    layer.strokeColor = nil;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _gradientLayer.frame = self.bounds;
    ((CAShapeLayer *)_gradientLayer.mask).path = path.CGPath;
    _strokeLayer.frame = self.bounds;
    _strokeLayer.path = path.CGPath;
    _strokeLayer.strokeColor = stroke;
    _strokeLayer.lineWidth = w;
    [CATransaction commit];
    bool rtl = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    [self.fillGradient applyTo:_gradientLayer size:self.bounds.size traits:t rtl:rtl];
}
@end

// Returns the symbol weight nearest the font weight [w], 100 to 900.
static UIImageSymbolWeight symbol_weight(int64_t w) {
    int64_t n = (w + 50) / 100;
    return (UIImageSymbolWeight)(n < 1 ? 1 : n > 9 ? 9 : n);
}

// The most bytes an animation's decoded frames may hold before frames are
// decoded one ahead as they play instead of all kept.
static const size_t vxui_frames_cap = 16u << 20;

// Returns the drawn rect of an image of [natural] points in [bounds] by the
// contentMode case [mode] and the imageAlignment case [align], [rtl] putting
// leading on the right.
static CGRect vxui_drawn_rect(CGSize bounds, CGSize natural, uint32_t mode, uint32_t align, bool rtl) {
    if (natural.width <= 0 || natural.height <= 0) return CGRectMake(0, 0, bounds.width, bounds.height);
    CGFloat sx = bounds.width / natural.width, sy = bounds.height / natural.height;
    switch (mode) {
    case VXUI_CASE_contentMode_fill: sx = sy = MAX(sx, sy); break;
    case VXUI_CASE_contentMode_stretch: break;
    case VXUI_CASE_contentMode_fitWidth: sy = sx; break;
    case VXUI_CASE_contentMode_fitHeight: sx = sy; break;
    case VXUI_CASE_contentMode_original: sx = sy = 1; break;
    case VXUI_CASE_contentMode_scaleDown: sx = sy = MIN(1, MIN(sx, sy)); break;
    default: sx = sy = MIN(sx, sy); break;
    }
    CGFloat w = natural.width * sx, h = natural.height * sy;
    int col = (int)(align % 3), row = (int)(align / 3);
    if (rtl) col = 2 - col;
    return CGRectMake((bounds.width - w) * col / 2, (bounds.height - h) * row / 2, w, h);
}

// Returns the blend mode for the blendMode case [m].
static CGBlendMode vxui_blend_mode(uint32_t m) {
    switch (m) {
    case VXUI_CASE_blendMode_screen: return kCGBlendModeScreen;
    case VXUI_CASE_blendMode_overlay: return kCGBlendModeOverlay;
    case VXUI_CASE_blendMode_darken: return kCGBlendModeDarken;
    case VXUI_CASE_blendMode_lighten: return kCGBlendModeLighten;
    case VXUI_CASE_blendMode_sourceAtop: return kCGBlendModeSourceAtop;
    default: return kCGBlendModeMultiply;
    }
}

// The image reads and decodes started and not yet landed on the main
// thread.
static int images_pending;

int vxui_ios_images_pending(void) {
    return images_pending;
}

// Runs [block] on the main thread in the run loop's common modes, so the
// result of an image read or decode lands during scrolling, and in a run
// loop a test host spins while it waits.
static void vxui_ios_land(dispatch_block_t block) {
    CFRunLoopRef main = CFRunLoopGetMain();
    CFRunLoopPerformBlock(main, kCFRunLoopCommonModes, block);
    CFRunLoopWakeUp(main);
}

// The frames of an image decoded from bytes: one for a still image, all of
// an animation's when they fit in [vxui_frames_cap], else the source to
// decode each from as it plays.
@interface VXUIImageFrames : NSObject
@property(nonatomic) NSArray<UIImage *> *frames;
@property(nonatomic) NSArray<NSNumber *> *delays;
@property(nonatomic) CGImageSourceRef source;
@property(nonatomic) size_t count;
@property(nonatomic) CGFloat maxPixel;
@property(nonatomic) CGFloat scale;
// The image's own size in points.
@property(nonatomic) CGSize natural;
@end

@implementation VXUIImageFrames
- (void)dealloc {
    if (_source != NULL) CFRelease(_source);
}

// Returns frame [i] decoded at the drawn pixel size, turned upright.
- (UIImage *)decode:(size_t)i {
    NSDictionary *options = @{
        (id)kCGImageSourceCreateThumbnailFromImageAlways : @YES,
        (id)kCGImageSourceCreateThumbnailWithTransform : @YES,
        (id)kCGImageSourceShouldCacheImmediately : @YES,
        (id)kCGImageSourceThumbnailMaxPixelSize : @(MAX(self.maxPixel, 1)),
    };
    CGImageRef cg = CGImageSourceCreateThumbnailAtIndex(self.source, i, (__bridge CFDictionaryRef)options);
    if (cg == NULL) return nil;
    UIImage *image = [UIImage imageWithCGImage:cg scale:self.scale orientation:UIImageOrientationUp];
    CGImageRelease(cg);
    return image;
}

- (UIImage *)frame:(size_t)i {
    return self.frames != nil ? self.frames[i] : [self decode:i];
}
@end

// Returns the seconds frame [i] of [src] shows for, as browsers read them.
static double vxui_frame_delay(CGImageSourceRef src, size_t i) {
    CFDictionaryRef props = CGImageSourceCopyPropertiesAtIndex(src, i, NULL);
    double delay = 0;
    if (props != NULL) {
        NSDictionary *p = (__bridge NSDictionary *)props;
        NSDictionary *d = p[(id)kCGImagePropertyGIFDictionary] ?: p[(id)kCGImagePropertyWebPDictionary];
        delay = [d[(id)kCGImagePropertyGIFUnclampedDelayTime] doubleValue];
        if (delay <= 0) delay = [d[(id)kCGImagePropertyGIFDelayTime] doubleValue];
        CFRelease(props);
    }
    return delay < 0.011 ? 0.1 : delay;
}

// Returns the frames [data] encodes, decoded at the pixel size they are
// drawn at in [bounds] points on a screen of [scale] by the contentMode case
// [mode], or at their own size for [full]; nil when it can't be decoded.
static VXUIImageFrames *vxui_ios_decode(NSData *data, CGSize bounds, CGFloat scale, CGFloat dataScale, uint32_t mode,
                                        bool full) {
    CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (src == NULL) return nil;
    size_t count = CGImageSourceGetCount(src);
    if (count == 0) {
        CFRelease(src);
        return nil;
    }
    CGFloat w = 0, h = 0;
    CFDictionaryRef props = CGImageSourceCopyPropertiesAtIndex(src, 0, NULL);
    if (props != NULL) {
        NSDictionary *p = (__bridge NSDictionary *)props;
        w = [p[(id)kCGImagePropertyPixelWidth] doubleValue];
        h = [p[(id)kCGImagePropertyPixelHeight] doubleValue];
        int orientation = [p[(id)kCGImagePropertyOrientation] intValue];
        if (orientation >= 5 && orientation <= 8) {
            CGFloat t = w;
            w = h;
            h = t;
        }
        CFRelease(props);
    }
    VXUIImageFrames *f = [VXUIImageFrames new];
    f.source = src;
    f.count = count;
    f.maxPixel = MAX(w, h);
    f.scale = dataScale;
    f.natural = CGSizeMake(w / dataScale, h / dataScale);
    if (!full && w > 0 && h > 0) {
        CGRect r = vxui_drawn_rect(bounds, CGSizeMake(w / dataScale, h / dataScale), mode, 0, false);
        CGFloat s = MAX(r.size.width / (w / dataScale), r.size.height / (h / dataScale)) * scale / dataScale;
        if (s < 1) {
            f.maxPixel = ceil(f.maxPixel * s);
            f.scale = dataScale * s;
        }
    }
    UIImage *first = [f decode:0];
    if (first == nil) return nil;
    if (count == 1) {
        f.frames = @[ first ];
        return f;
    }
    NSMutableArray<NSNumber *> *delays = [NSMutableArray arrayWithCapacity:count];
    for (size_t i = 0; i < count; i++) [delays addObject:@(vxui_frame_delay(src, i))];
    f.delays = delays;
    size_t bytes = (size_t)(first.size.width * first.scale) * (size_t)(first.size.height * first.scale) * 4 * count;
    if (bytes <= vxui_frames_cap) {
        NSMutableArray<UIImage *> *frames = [NSMutableArray arrayWithObject:first];
        for (size_t i = 1; i < count; i++) [frames addObject:[f decode:i] ?: first];
        f.frames = frames;
    } else {
        f.frames = nil;
    }
    return f;
}

// Returns [source] with [color] blended over it by the blendMode case
// [mode], drawn at its own size.
static UIImage *vxui_blended(UIImage *source, UIColor *color, uint32_t mode) {
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = source.scale;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:source.size format:format];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
      CGRect all = CGRectMake(0, 0, source.size.width, source.size.height);
      [source drawInRect:all];
      CGContextSetBlendMode(ctx.CGContext, vxui_blend_mode(mode));
      [color setFill];
      CGContextFillRect(ctx.CGContext, all);
    }];
}

@implementation VXUIImageView {
    // The asset or decoded first frame, before any blend.
    UIImage *_source;
    // What is drawn: _source, a frame of an animation, or a blended copy.
    UIImage *_shown;
    // The image's own size in points, whatever size it was decoded at.
    CGSize _natural;
    CALayer *_content;
    CALayer *_mask;
    VXUIImageFrames *_frames;
    CADisplayLink *_link;
    size_t _frameIndex;
    CFTimeInterval _frameStart;
    UIImage *_nextFrame;
    bool _decodingNext;
    NSUInteger _generation;
    NSUInteger _blendGeneration;
    CGFloat _decodedSide;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _imageScale = 1;
        _alignment = VXUI_CASE_imageAlignment_center;
        _interpolation = VXUI_CASE_interpolation_low;
        [self registerForTraitChanges:@[ UITraitUserInterfaceStyle.class, UITraitLayoutDirection.class ]
                           withAction:@selector(traitsChanged)];
    }
    return self;
}

- (CGSize)naturalSize {
    return _natural;
}

- (void)refreshSymbol {
    if (self.symbol.length == 0) return;
    double size;
    int64_t weight, design;
    vxui_ios_text_style(self, &size, &weight, &design);
    UIImageSymbolConfiguration *c = [UIImageSymbolConfiguration configurationWithPointSize:size
                                                                                     weight:symbol_weight(weight)];
    self.image = [UIImage systemImageNamed:self.symbol withConfiguration:c];
    self.tintColor = self.symbolColor ?: [UIColor labelColor];
}

- (void)traitsChanged {
    [self reblend];
    [self setNeedsLayout];
}

- (void)showAsset:(NSString *)name {
    UIImage *image = name.length > 0 ? [UIImage imageNamed:name] : nil;
    _natural = image != nil ? image.size : CGSizeZero;
    [self showSource:image];
}

- (void)showSource:(UIImage *)source {
    _source = source;
    [self reblend];
}

// Draws the blended copy of the source off the main thread when a blend
// colour is set, keeping what is shown until it lands, or shows the source.
- (void)reblend {
    NSUInteger generation = ++_blendGeneration;
    UIImage *source = _source;
    if (source == nil || self.blendColor == nil) {
        _shown = source;
        [self setNeedsLayout];
        return;
    }
    UIColor *color = [self.blendColor resolvedColorWithTraitCollection:self.traitCollection];
    uint32_t mode = self.blendMode;
    __weak VXUIImageView *weak = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      UIImage *blended = vxui_blended(source, color, mode);
      vxui_ios_land(^{
        VXUIImageView *v = weak;
        if (v == nil || v->_blendGeneration != generation) return;
        v->_shown = blended;
        [v setNeedsLayout];
      });
    });
}

- (void)takeFile:(NSString *)path {
    self.file = path;
    [self takeData:nil];
    if (path.length == 0) return;
    NSUInteger generation = _generation;
    __weak VXUIImageView *weak = self;
    images_pending++;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      NSData *data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:NULL];
      vxui_ios_land(^{
        images_pending--;
        VXUIImageView *v = weak;
        if (v == nil || v->_generation != generation) return;
        if (data == nil) {
            vxui_ios_send_image_load(v, false, 0, 0, 3);
            return;
        }
        v.data = data;
        [v setNeedsLayout];
      });
    });
}

- (void)takeData:(NSData *)data {
    self.data = data.length > 0 ? data : nil;
    _generation++;
    _decodedSide = 0;
    [self stopFrames];
    _frames = nil;
    _natural = CGSizeZero;
    if (self.data == nil) [self showSource:nil];
    [self setNeedsLayout];
}

// Decodes the bytes again at the next layout, for options that change the
// size they are drawn at.
- (void)redecode {
    _decodedSide = 0;
    [self setNeedsLayout];
}

- (void)restartAnimation {
    [self stopFrames];
    [self playFrames];
}

// Plays an animation's frames from the current one, unless its animation
// case or the setting for reduced motion says not to.
- (void)playFrames {
    if (_link != nil || _frames == nil || _frames.count < 2 || self.window == nil) return;
    if (self.animation == VXUI_CASE_animation_off) return;
    if (self.animation == VXUI_CASE_animation_automatic && UIAccessibilityIsReduceMotionEnabled()) return;
    _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(step:)];
    [_link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    _frameStart = CACurrentMediaTime();
    if (_frames.frames == nil && _nextFrame == nil) [self decodeFrame:(_frameIndex + 1) % _frames.count];
}

- (void)stopFrames {
    [_link invalidate];
    _link = nil;
    _nextFrame = nil;
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window == nil) {
        [self stopFrames];
    } else {
        [self playFrames];
    }
}

// Moves to the next frame once the current one has shown for its delay;
// frames over the cap decode one ahead off the main thread.
- (void)step:(CADisplayLink *)link {
    VXUIImageFrames *f = _frames;
    if (link.targetTimestamp - _frameStart < [f.delays[_frameIndex] doubleValue]) return;
    size_t next = (_frameIndex + 1) % f.count;
    UIImage *image = f.frames != nil ? f.frames[next] : _nextFrame;
    if (image == nil) {
        if (!_decodingNext) [self decodeFrame:next];
        return;
    }
    _frameIndex = next;
    _frameStart = link.targetTimestamp;
    _nextFrame = nil;
    [self showSource:image];
    if (f.frames == nil) [self decodeFrame:(next + 1) % f.count];
}

- (void)decodeFrame:(size_t)i {
    VXUIImageFrames *f = _frames;
    NSUInteger generation = _generation;
    _decodingNext = true;
    __weak VXUIImageView *weak = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      UIImage *image = [f decode:i];
      vxui_ios_land(^{
        VXUIImageView *v = weak;
        if (v == nil || v->_generation != generation) return;
        v->_decodingNext = false;
        v->_nextFrame = image;
      });
    });
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (self.data != nil) [self decode];
    [self relayout];
}

// Decodes the bytes on a background queue at the pixel size they are drawn
// at, once per data unless the frame grows past that size; tiles and cap
// insets draw at the image's own size.
- (void)decode {
    CGSize bounds = self.bounds.size;
    CGFloat scale = self.traitCollection.displayScale > 0 ? self.traitCollection.displayScale : 1;
    bool full = self.tile != VXUI_CASE_tile_none || !UIEdgeInsetsEqualToEdgeInsets(self.capInsets, UIEdgeInsetsZero);
    CGFloat side = full ? CGFLOAT_MAX : MAX(bounds.width, bounds.height) * scale;
    // A view with no size decodes one pixel's worth, once, so its image
    // still reports its size or its failure.
    if (side <= 0 && _decodedSide == 0) {
        bounds = CGSizeMake(1 / scale, 1 / scale);
        side = 0.5;
    }
    if (side <= 0 || side <= _decodedSide) return;
    _decodedSide = side;
    NSData *data = self.data;
    NSUInteger generation = _generation;
    uint32_t mode = self.resizable ? self.mode : VXUI_CASE_contentMode_stretch;
    CGFloat dataScale = self.imageScale > 0 ? self.imageScale : 1;
    __weak VXUIImageView *weak = self;
    images_pending++;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      VXUIImageFrames *frames = vxui_ios_decode(data, bounds, scale, dataScale, mode, full);
      vxui_ios_land(^{
        images_pending--;
        VXUIImageView *v = weak;
        if (v == nil || v->_generation != generation) return;
        [v stopFrames];
        v->_frames = frames;
        v->_frameIndex = 0;
        bool first = v->_natural.width == 0;
        v->_natural = frames != nil ? frames.natural : CGSizeZero;
        if (first && frames != nil && v.loadTransition == VXUI_CASE_loadTransition_fade &&
            !UIAccessibilityIsReduceMotionEnabled()) {
            CATransition *fade = [CATransition animation];
            fade.type = kCATransitionFade;
            fade.duration = 0.25;
            [v.layer addAnimation:fade forKey:@"vxuiLoad"];
        }
        [v showSource:[frames frame:0]];
        [v playFrames];
        if (first) {
            vxui_ios_send_image_load(v, frames != nil, frames.natural.width * dataScale, frames.natural.height * dataScale, 2);
        }
      });
    });
}

// Lays the shown image out in a sublayer by the mode, alignment, tiles and
// cap insets, coloured as a template when it is one.
- (void)relayout {
    if (self.symbol.length > 0) {
        _content.hidden = YES;
        return;
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (_content == nil) {
        _content = [CALayer layer];
        [self.layer addSublayer:_content];
    }
    _content.hidden = NO;
    UIImage *image = _shown;
    CALayer *carrier = _content;
    if (self.templated) {
        if (_mask == nil) _mask = [CALayer layer];
        _content.mask = _mask;
        _content.backgroundColor = [(self.symbolColor ?: [UIColor labelColor])
                                       resolvedColorWithTraitCollection:self.traitCollection]
                                       .CGColor;
        carrier = _mask;
    } else {
        _content.mask = nil;
        _content.backgroundColor = nil;
    }
    CGRect b = self.bounds;
    bool rtl = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    CGSize natural = _natural.width > 0 ? _natural : (image != nil ? image.size : CGSizeZero);
    CGRect r = b;
    carrier.contents = nil;
    carrier.backgroundColor = nil;
    carrier.contentsCenter = CGRectMake(0, 0, 1, 1);
    if (image == nil) {
        if (self.templated) _content.backgroundColor = nil;
    } else if (self.tile != VXUI_CASE_tile_none) {
        if (self.tile == VXUI_CASE_tile_horizontal) r.size.height = MIN(b.size.height, natural.height);
        if (self.tile == VXUI_CASE_tile_vertical) r.size.width = MIN(b.size.width, natural.width);
        UIImage *tile = [UIImage imageWithCGImage:image.CGImage
                                            scale:image.scale * image.size.width / MAX(natural.width, 1)
                                      orientation:UIImageOrientationUp];
        carrier.backgroundColor = [UIColor colorWithPatternImage:tile].CGColor;
    } else {
        carrier.contents = (__bridge id)image.CGImage;
        carrier.contentsScale = image.scale;
        UIEdgeInsets c = self.capInsets;
        if (!UIEdgeInsetsEqualToEdgeInsets(c, UIEdgeInsetsZero) && natural.width > 0 && natural.height > 0) {
            carrier.contentsCenter =
                CGRectMake(c.left / natural.width, c.top / natural.height, MAX(0, natural.width - c.left - c.right) / natural.width,
                           MAX(0, natural.height - c.top - c.bottom) / natural.height);
        } else if (self.resizable) {
            r = vxui_drawn_rect(b.size, natural, self.mode, self.alignment, rtl);
        }
    }
    carrier.contentsGravity = kCAGravityResize;
    NSString *filter = self.interpolation == VXUI_CASE_interpolation_none ? kCAFilterNearest : kCAFilterLinear;
    carrier.magnificationFilter = filter;
    carrier.minificationFilter = self.interpolation == VXUI_CASE_interpolation_high ? kCAFilterTrilinear : filter;
    _content.bounds = CGRectMake(0, 0, r.size.width, r.size.height);
    _content.position = CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r));
    _content.transform = self.flipsForRightToLeft && rtl ? CATransform3DMakeScale(-1, 1, 1) : CATransform3DIdentity;
    if (carrier == _mask) _mask.frame = _content.bounds;
    [CATransaction commit];
}
@end

static char errorKey;

// The layer drawing the error border of a text input, or nil.
static CALayer *error_layer(UIView *v) {
    for (CALayer *l in v.layer.sublayers) {
        if ([l.name isEqualToString:@"vxui.error"]) return l;
    }
    return nil;
}

NSString *vxui_ios_error_of(UIView *v) {
    return objc_getAssociatedObject(v, &errorKey) ?: @"";
}

// Fits the error border of [v] to its visible bounds.
void vxui_ios_layout_error(UIView *v) {
    CALayer *l = error_layer(v);
    if (l == nil) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    l.frame = v.bounds;
    l.borderColor = [[UIColor systemRedColor] resolvedColorWithTraitCollection:v.traitCollection].CGColor;
    [CATransaction commit];
}

void vxui_ios_show_error(UIView *v, NSString *error) {
    if ([vxui_ios_error_of(v) isEqualToString:error]) return;
    objc_setAssociatedObject(v, &errorKey, error, OBJC_ASSOCIATION_COPY_NONATOMIC);
    CALayer *l = error_layer(v);
    if (error.length == 0) {
        [l removeFromSuperlayer];
        v.accessibilityHint = nil;
        return;
    }
    if (l == nil) {
        l = [CALayer layer];
        l.name = @"vxui.error";
        l.borderWidth = 1;
        l.cornerRadius = 5;
        [v.layer addSublayer:l];
    }
    vxui_ios_layout_error(v);
    v.accessibilityHint = error;
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, error);
}

@implementation VXUITextField
- (void)layoutSubviews {
    [super layoutSubviews];
    vxui_ios_layout_error(self);
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _askedCorrection = UITextAutocorrectionTypeDefault;
        _askedCapitalization = UITextAutocapitalizationTypeSentences;
    }
    return self;
}

- (void)setSecure:(BOOL)secure {
    bool changed = self.secureTextEntry != secure;
    UITextRange *caret = self.selectedTextRange;
    NSInteger start = caret ? [self offsetFromPosition:self.beginningOfDocument toPosition:caret.start] : 0;
    NSInteger end = caret ? [self offsetFromPosition:self.beginningOfDocument toPosition:caret.end] : 0;
    self.secureTextEntry = secure;
    bool off = secure || self.askedCorrection == UITextAutocorrectionTypeNo;
    self.autocorrectionType = secure ? UITextAutocorrectionTypeNo : self.askedCorrection;
    self.spellCheckingType = off ? UITextSpellCheckingTypeNo : UITextSpellCheckingTypeDefault;
    self.autocapitalizationType = secure ? UITextAutocapitalizationTypeNone : self.askedCapitalization;
    if (changed && self.isFirstResponder) {
        // A field turned secure while edited would clear its text on the
        // next key; inserting the text again keeps it, and the caret.
        NSString *t = self.text ?: @"";
        self.text = @"";
        [self insertText:t];
        UITextPosition *a = [self positionFromPosition:self.beginningOfDocument offset:start];
        UITextPosition *b = [self positionFromPosition:self.beginningOfDocument offset:end];
        if (a != nil && b != nil) self.selectedTextRange = [self textRangeFromPosition:a toPosition:b];
    }
    if (_revealer != nil) [self showRevealer];
}

// Shows on the reveal button the eye that says what a tap does.
- (void)showRevealer {
    NSString *name = self.secureTextEntry ? @"eye" : @"eye.slash";
    UIImageSymbolConfiguration *c = [UIImageSymbolConfiguration configurationWithFont:self.font];
    [_revealer setImage:[UIImage systemImageNamed:name withConfiguration:c] forState:UIControlStateNormal];
    _revealer.accessibilityLabel = self.secureTextEntry ? @"Show password" : @"Hide password";
}

- (void)revealTapped {
    vxui_ios_send_reveal(self);
}

// Returns a row of [icon], [text] and [button] in that order, the ones
// present, sized to fit, with [lead] points before them and [trail] after;
// nil when none is.
- (UIView *)accessoryWithIcon:(NSString *)icon
                         text:(NSString *)text
                         iconFirst:(BOOL)iconFirst
                       button:(UIButton *)button
                         lead:(CGFloat)lead
                        trail:(CGFloat)trail {
    NSMutableArray<UIView *> *items = [NSMutableArray array];
    UIColor *ink = [UIColor secondaryLabelColor];
    UIImageView *image = nil;
    if (icon.length > 0) {
        UIImageSymbolConfiguration *c = [UIImageSymbolConfiguration configurationWithFont:self.font];
        image = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:icon withConfiguration:c]];
        image.tintColor = ink;
        image.contentMode = UIViewContentModeCenter;
    }
    UILabel *label = nil;
    if (text.length > 0) {
        label = [UILabel new];
        label.text = text;
        label.font = self.font;
        label.textColor = ink;
    }
    if (iconFirst) {
        if (image) [items addObject:image];
        if (label) [items addObject:label];
    } else {
        if (label) [items addObject:label];
        if (image) [items addObject:image];
    }
    if (button) [items addObject:button];
    if (items.count == 0) return nil;
    UIView *row = [UIView new];
    row.isAccessibilityElement = NO;
    CGFloat x = lead, height = 0;
    for (UIView *item in items) {
        CGSize size = [item sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)];
        item.frame = CGRectMake(x, 0, ceil(size.width), ceil(size.height));
        x += ceil(size.width) + 6;
        height = fmax(height, ceil(size.height));
        [row addSubview:item];
    }
    for (UIView *item in items) item.center = CGPointMake(item.center.x, height / 2);
    row.frame = CGRectMake(0, 0, x - 6 + trail, height);
    // Decorations other than the button let touches through to the field.
    image.userInteractionEnabled = NO;
    label.userInteractionEnabled = NO;
    return row;
}

- (void)decorate {
    CGFloat pad = self.borderStyle == UITextBorderStyleNone ? 0 : 8;
    UIView *left = [self accessoryWithIcon:self.leadingIcon text:self.leadingText iconFirst:YES button:nil lead:pad trail:6];
    if (self.revealButton && _revealer == nil) {
        _revealer = [UIButton buttonWithType:UIButtonTypeSystem];
        _revealer.tintColor = [UIColor secondaryLabelColor];
        [_revealer addTarget:self action:@selector(revealTapped) forControlEvents:UIControlEventPrimaryActionTriggered];
        [self showRevealer];
    } else if (!self.revealButton) {
        _revealer = nil;
    }
    UIView *right = [self accessoryWithIcon:self.trailingIcon
                                       text:self.trailingText
                                  iconFirst:NO
                                     button:_revealer
                                       lead:6
                                      trail:pad];
    self.leftView = left;
    self.leftViewMode = left ? UITextFieldViewModeAlways : UITextFieldViewModeNever;
    self.rightView = right;
    self.rightViewMode = right ? UITextFieldViewModeAlways : UITextFieldViewModeNever;
}

- (BOOL)hasDecorations {
    return self.leadingIcon.length > 0 || self.leadingText.length > 0 || self.trailingText.length > 0 ||
           self.trailingIcon.length > 0 || self.revealButton;
}

- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)event {
    (void)event;
    return vxui_ios_in_target(self, p);
}
@end

@implementation VXUITextView
- (instancetype)initWithFrame:(CGRect)frame textContainer:(NSTextContainer *)container {
    self = [super initWithFrame:frame textContainer:container];
    if (self) {
        self.textContainerInset = UIEdgeInsetsZero;
        self.textContainer.lineFragmentPadding = 0;
        self.backgroundColor = nil;
        self.alwaysBounceVertical = NO;
        _enabled = YES;
        _placeholder = @"";
        _placeholderLabel = [UILabel new];
        _placeholderLabel.textColor = [UIColor placeholderTextColor];
        _placeholderLabel.numberOfLines = 0;
        _placeholderLabel.isAccessibilityElement = NO;
        [self addSubview:_placeholderLabel];
        self.font = [UIFont systemFontOfSize:16];
        self.textColor = [UIColor labelColor];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    UIEdgeInsets inset = self.textContainerInset;
    CGFloat w = self.bounds.size.width - inset.left - inset.right;
    _placeholderLabel.frame =
        CGRectMake(inset.left, 0, w, [_placeholderLabel sizeThatFits:CGSizeMake(w, CGFLOAT_MAX)].height);
    CGFloat side = ceil(self.font.lineHeight);
    for (UIView *icon in self.subviews) {
        if (icon.tag == 1) icon.frame = CGRectMake(0, 0, side, side);
        if (icon.tag == 2) icon.frame = CGRectMake(self.bounds.size.width - side, 0, side, side);
    }
    vxui_ios_layout_error(self);
}

- (void)decorate {
    for (UIView *icon in [self.subviews copy]) {
        if (icon.tag == 1 || icon.tag == 2) [icon removeFromSuperview];
    }
    CGFloat side = ceil(self.font.lineHeight), gap = 6;
    UIImageSymbolConfiguration *c = [UIImageSymbolConfiguration configurationWithFont:self.font];
    NSArray<NSString *> *names = @[ self.leadingIcon ?: @"", self.trailingIcon ?: @"" ];
    for (NSInteger i = 0; i < 2; i++) {
        if (names[i].length == 0) continue;
        UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:names[i] withConfiguration:c]];
        icon.tintColor = [UIColor secondaryLabelColor];
        icon.contentMode = UIViewContentModeCenter;
        icon.userInteractionEnabled = NO;
        icon.tag = i + 1;
        [self addSubview:icon];
    }
    bool rtl = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    CGFloat lead = self.leadingIcon.length > 0 ? side + gap : 0, trail = self.trailingIcon.length > 0 ? side + gap : 0;
    self.textContainerInset = UIEdgeInsetsMake(0, rtl ? trail : lead, 0, rtl ? lead : trail);
    [self setNeedsLayout];
}

- (void)setFont:(UIFont *)font {
    [super setFont:font];
    _placeholderLabel.font = font;
    if (self.leadingIcon.length > 0 || self.trailingIcon.length > 0) [self decorate];
    [self setNeedsLayout];
}

- (void)setText:(NSString *)text {
    [super setText:text];
    [self refreshPlaceholder];
}

- (void)setPlaceholder:(NSString *)placeholder {
    _placeholder = [placeholder copy];
    _placeholderLabel.text = placeholder;
    [self refreshPlaceholder];
    [self setNeedsLayout];
}

- (void)refreshPlaceholder {
    _placeholderLabel.hidden = self.text.length > 0;
}

- (void)setEnabled:(BOOL)enabled {
    _enabled = enabled;
    self.editable = enabled;
}

// Labelled by its placeholder unless a label is set, as a field is.
- (NSString *)accessibilityLabel {
    return [super accessibilityLabel] ?: (self.placeholder.length > 0 ? self.placeholder : nil);
}

- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)event {
    (void)event;
    return vxui_ios_in_target(self, p);
}
@end

NSString *vxui_ios_input_text(UIView *v) {
    if ([v isKindOfClass:[UITextView class]]) return ((UITextView *)v).text ?: @"";
    return ((UITextField *)v).text ?: @"";
}

bool vxui_ios_is_input(UIView *v) {
    return [v isKindOfClass:[VXUITextField class]] || [v isKindOfClass:[VXUITextView class]];
}

// What the table knows about a live view besides the view itself.
typedef struct {
    uint32_t id; // the full id, 0 when the slot is free
    uint16_t kind;
    uint32_t events;
    // Bit (p % 64) of word (p / 64) for each property p set.
    uint64_t props[2];
} slot;

static UIView *root;
static NSMutableArray *views;
static slot *slots;
static size_t capacity;
static NSMutableDictionary<NSNumber *, NSString *> *interned;
static bool applying;
// Whether buffers animate along with the animation block around them.
static bool animated_apply;
// The views a buffer applied in an animation block created, whose first
// frames are set at once.
static NSHashTable<UIView *> *created;

static void fail(const vxui_decoded *r, const char *message) {
    const char *op = vxui_op_name(r->op);
    fprintf(stderr, "vxui ios: %s %u %u: %s\n", op != NULL ? op : "?", r->id, r->arg, message);
    abort();
}

static void unknown(const vxui_decoded *r, const char *what) {
    if (STOP_ON_UNKNOWN) fail(r, what);
}

static void grow(size_t index) {
    if (index < capacity) return;
    size_t n = capacity == 0 ? 64 : capacity;
    while (n <= index) n *= 2;
    slot *s = realloc(slots, n * sizeof *s);
    if (s == NULL) {
        fprintf(stderr, "vxui ios: out of memory\n");
        abort();
    }
    memset(s + capacity, 0, (n - capacity) * sizeof *s);
    slots = s;
    while (views.count < n) [views addObject:[NSNull null]];
    capacity = n;
}

static slot *slot_of(uint32_t id) {
    uint32_t i = id & VXUI_ID_INDEX;
    if (id == 0 || i >= capacity || slots[i].id != id) return NULL;
    return &slots[i];
}

UIView *vxui_ios_view(uint32_t id) {
    if (id == 0) return root;
    return slot_of(id) != NULL ? views[id & VXUI_ID_INDEX] : nil;
}

uint16_t vxui_ios_kind(uint32_t id) {
    if (id == 0) return root != nil ? VXUI_KIND_container : 0;
    slot *s = slot_of(id);
    return s != NULL ? s->kind : 0;
}

bool vxui_ios_prop_set(uint32_t id, uint16_t prop) {
    slot *s = slot_of(id);
    return s != NULL && prop < 128 && (s->props[prop / 64] & (1ull << (prop % 64)));
}

void vxui_ios_mark_set(uint32_t id, uint16_t prop) {
    slot *s = slot_of(id);
    if (s != NULL && prop < 128) s->props[prop / 64] |= 1ull << (prop % 64);
}

uint32_t vxui_ios_events_on(uint32_t id) {
    slot *s = slot_of(id);
    return s != NULL ? s->events : 0;
}

NSString *vxui_ios_interned(uint32_t number) {
    return interned[@(number)];
}

bool vxui_ios_applying(void) {
    return applying;
}

// Returns the live view the record [r] names in [id], stopping the program
// when there is none.
static UIView *live(const vxui_decoded *r, uint32_t id) {
    UIView *v = vxui_ios_view(id);
    if (v == nil) fail(r, "the view isn't live");
    return v;
}

static bool takes_children(uint32_t id) {
    uint16_t kind = vxui_ios_kind(id);
    if (kind == VXUI_KIND_button) return ((VXUIButton *)vxui_ios_view(id)).content;
    return kind == VXUI_KIND_container || kind == VXUI_KIND_scroll || kind == VXUI_KIND_listCell ||
           kind == VXUI_KIND_navStack || kind == VXUI_KIND_screen;
}

bool vxui_ios_in_target(UIView *v, CGPoint p) {
    CGRect b = v.bounds;
    CGFloat dx = MAX(0, (VXUI_IOS_MIN_TARGET - b.size.width) / 2);
    CGFloat dy = MAX(0, (VXUI_IOS_MIN_TARGET - b.size.height) / 2);
    return CGRectContainsPoint(CGRectInset(b, -dx, -dy), p);
}

UIView *vxui_ios_hit_control(UIView *v, UIView *control, CGPoint p) {
    if (v.hidden || !v.userInteractionEnabled || v.alpha < 0.01 || control.hidden) return nil;
    return vxui_ios_in_target(control, [v convertPoint:p toView:control]) ? control : nil;
}

// The font a label, button or text field shows, as its properties set it.
@interface VXUITextStyle : NSObject
@property(nonatomic) double size;
@property(nonatomic) int64_t weight;
@property(nonatomic) int64_t design;
@property(nonatomic) BOOL italic;
@property(nonatomic, copy) NSString *family;
@end

@implementation VXUITextStyle
@end

static char textStyleKey, cornerRadiusKey, paintKey;

// Returns the text style kept on [v], made at the defaults on first use.
static VXUITextStyle *text_style(UIView *v) {
    VXUITextStyle *t = objc_getAssociatedObject(v, &textStyleKey);
    if (t == nil) {
        t = [VXUITextStyle new];
        t.size = 16;
        t.weight = 400;
        objc_setAssociatedObject(v, &textStyleKey, t, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return t;
}

void vxui_ios_text_style(UIView *v, double *size, int64_t *weight, int64_t *design) {
    VXUITextStyle *t = text_style(v);
    *size = t.size;
    *weight = t.weight;
    *design = t.design;
}

bool vxui_ios_text_italic(UIView *v, NSString **family) {
    VXUITextStyle *t = text_style(v);
    *family = t.family;
    return t.italic;
}

double vxui_ios_corner_radius(UIView *v) {
    return [objc_getAssociatedObject(v, &cornerRadiusKey) doubleValue];
}

VXUIPaint *vxui_ios_paint(UIView *v) {
    return objc_getAssociatedObject(v, &paintKey);
}

// Resolves the border, shadow and gradient colours of [v] for its
// appearance, and mirrors its gradient and anchor for its direction; a
// layer's colours don't follow it.
static void resolve_layer_colors(UIView *v) {
    VXUIPaint *p = vxui_ios_paint(v);
    UITraitCollection *t = v.traitCollection;
    v.layer.borderColor = [p.borderColor resolvedColorWithTraitCollection:t].CGColor;
    v.layer.shadowColor = [p.shadowColor resolvedColorWithTraitCollection:t].CGColor;
    vxui_ios_layout_paint(v);
    if (p.anchor.x != 0.5) vxui_ios_apply_transform(v);
}

// Returns the paint state of [v], made on first use, which also resolves
// the layer's colours again on each change of appearance.
static VXUIPaint *paint_of(UIView *v) {
    VXUIPaint *p = vxui_ios_paint(v);
    if (p == nil) {
        p = [VXUIPaint new];
        objc_setAssociatedObject(v, &paintKey, p, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [v registerForTraitChanges:@[
            UITraitUserInterfaceStyle.class, UITraitAccessibilityContrast.class, UITraitLayoutDirection.class
        ]
                       withHandler:^(UIView *view, UITraitCollection *previous) {
                           (void)previous;
                           resolve_layer_colors(view);
                       }];
    }
    return p;
}

// Returns the outline [v] is clipped to, for its bounds, or nil when it isn't
// clipped.
static UIBezierPath *clip_path(UIView *v) {
    CGRect b = {CGPointZero, v.bounds.size};
    CGFloat half = MIN(b.size.width, b.size.height) / 2;
    switch (vxui_ios_paint(v).clipOutline) {
    case VXUI_CASE_clipOutline_rectangle:
        return [UIBezierPath bezierPathWithRect:b];
    case VXUI_CASE_clipOutline_roundedRectangle:
        return [UIBezierPath bezierPathWithRoundedRect:b cornerRadius:MIN(vxui_ios_corner_radius(v), half)];
    case VXUI_CASE_clipOutline_capsule:
        return [UIBezierPath bezierPathWithRoundedRect:b cornerRadius:half];
    case VXUI_CASE_clipOutline_circle:
        return [UIBezierPath bezierPathWithOvalInRect:CGRectMake(CGRectGetMidX(b) - half, CGRectGetMidY(b) - half,
                                                                  2 * half, 2 * half)];
    default:
        return nil;
    }
}

// Gives the shadow of [v] a path when its outline is known: its own clip, or
// that of its one child filling it, as around a clipped view whose shadow has
// a container of its own. A shadow without a path follows the content and
// is rendered offscreen on every frame.
static void update_shadow_path(UIView *v) {
    VXUIPaint *p = vxui_ios_paint(v);
    if (p.shadowColor == nil) return;
    UIBezierPath *path = clip_path(v);
    if (path == nil && v.subviews.count == 1) {
        UIView *only = v.subviews[0];
        if (CGRectEqualToRect(only.frame, (CGRect){CGPointZero, v.bounds.size})) path = clip_path(only);
    }
    v.layer.shadowPath = path.CGPath;
}

// Clips [v] to its outline for its bounds: radii are limited to half the
// shorter side, and a circle in a frame that isn't square takes a mask.
static void clip(UIView *v) {
    uint32_t outline = vxui_ios_paint(v).clipOutline;
    CGSize s = v.bounds.size;
    double half = MIN(s.width, s.height) / 2;
    double r = 0;
    bool circle = outline == VXUI_CASE_clipOutline_circle;
    if (outline == VXUI_CASE_clipOutline_roundedRectangle) r = MIN(vxui_ios_corner_radius(v), half);
    if (outline == VXUI_CASE_clipOutline_capsule || (circle && s.width == s.height)) r = half;
    v.layer.cornerRadius = r;
    v.layer.cornerCurve = outline == VXUI_CASE_clipOutline_roundedRectangle ? kCACornerCurveContinuous : kCACornerCurveCircular;
    v.clipsToBounds = outline != VXUI_CASE_clipOutline_none;
    if (circle && s.width != s.height) {
        CAShapeLayer *mask = [CAShapeLayer layer];
        mask.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(s.width / 2 - half, s.height / 2 - half,
                                                                       2 * half, 2 * half)].CGPath;
        v.layer.mask = mask;
    } else {
        v.layer.mask = nil;
    }
    update_shadow_path(v);
    if (v.superview != nil) update_shadow_path(v.superview);
}

// Returns [c] with its title in [font].
static UIButtonConfiguration *button_configuration(UIButtonConfiguration *c, UIFont *font) {
    c.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *a) {
        NSMutableDictionary *m = [a mutableCopy];
        m[NSFontAttributeName] = font;
        return m;
    };
    return c;
}

UIView *vxui_ios_make(uint16_t kind) {
    switch (kind) {
    case VXUI_KIND_container:
        return [VXUIContainerView new];
    case VXUI_KIND_label: {
        VXUILabel *l = [VXUILabel new];
        l.plainFont = [UIFont systemFontOfSize:16];
        l.plain = @"";
        l.plainColor = [UIColor labelColor];
        l.numberOfLines = 0;
        l.lineBreakMode = NSLineBreakByTruncatingTail;
        [l refresh];
        return l;
    }
    case VXUI_KIND_button:
        return [VXUIButton buttonWithConfiguration:[UIButtonConfiguration plainButtonConfiguration] primaryAction:nil];
    case VXUI_KIND_image: {
        VXUIImageView *v = [VXUIImageView new];
        v.contentMode = UIViewContentModeScaleAspectFit;
        v.asset = @"";
        v.url = @"";
        return v;
    }
    case VXUI_KIND_textField: {
        VXUITextField *f = [VXUITextField new];
        f.borderStyle = UITextBorderStyleRoundedRect;
        f.font = [UIFont systemFontOfSize:16];
        f.textColor = [UIColor labelColor];
        return f;
    }
    case VXUI_KIND_scroll: {
        UIScrollView *s = [VXUIScrollView new];
        s.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
        s.alwaysBounceVertical = YES;
        vxui_ios_watch_scroll(s);
        return s;
    }
    case VXUI_KIND_list:
        return [VXUIListView new];
    case VXUI_KIND_listCell:
        return [VXUIListCell new];
    case VXUI_KIND_navStack:
        return vxui_ios_make_stack();
    case VXUI_KIND_screen:
        return vxui_ios_make_screen();
    case VXUI_KIND_debugBadge:
        return [VXUIDebugBadge new];
    case VXUI_KIND_shape:
        return [VXUIShapeView new];
    case VXUI_KIND_toggle:
        return [VXUIToggle new];
    case VXUI_KIND_slider:
        // Made with no frame, since a slider made with init takes a size of
        // its own; its frames come from the core.
        return [[VXUISlider alloc] initWithFrame:CGRectZero];
    case VXUI_KIND_stepper:
        return [VXUIStepper new];
    case VXUI_KIND_progress:
        return [VXUIProgress new];
    case VXUI_KIND_textEditor:
        return [[VXUITextView alloc] initWithFrame:CGRectZero textContainer:nil];
    case VXUI_KIND_picker:
        return [VXUIPicker new];
    case VXUI_KIND_datePicker:
        return [VXUIDatePicker new];
    case VXUI_KIND_menuButton: {
        VXUIButton *b = [VXUIButton buttonWithConfiguration:[UIButtonConfiguration plainButtonConfiguration]
                                              primaryAction:nil];
        b.showsMenuAsPrimaryAction = YES;
        b.menu = [UIMenu menuWithChildren:@[]];
        return b;
    }
    default:
        return nil;
    }
}

// Returns the colour the platform resolves for the semantic colour [s], or
// nil when [s] is 0 or unknown.
static UIColor *semantic(uint32_t s) {
    static UIColor *on_accent;
    switch (s) {
    case VXUI_COLOR_label: return [UIColor labelColor];
    case VXUI_COLOR_secondaryLabel: return [UIColor secondaryLabelColor];
    case VXUI_COLOR_tertiaryLabel: return [UIColor tertiaryLabelColor];
    case VXUI_COLOR_background: return [UIColor systemBackgroundColor];
    case VXUI_COLOR_surface: return [UIColor secondarySystemBackgroundColor];
    case VXUI_COLOR_separator: return [UIColor separatorColor];
    case VXUI_COLOR_accent: return [UIColor tintColor];
    case VXUI_COLOR_error: return [UIColor systemRedColor];
    case VXUI_COLOR_success: return [UIColor systemGreenColor];
    case VXUI_COLOR_warning: return [UIColor systemOrangeColor];
    case VXUI_COLOR_fill: return [UIColor systemFillColor];
    case VXUI_COLOR_groupedBackground: return [UIColor systemGroupedBackgroundColor];
    case VXUI_COLOR_groupedSurface: return [UIColor secondarySystemGroupedBackgroundColor];
    case VXUI_COLOR_onAccent:
        // White in every mode, as an object of its own so it isn't taken for
        // a fixed white.
        if (on_accent == nil) {
            on_accent = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
                (void)t;
                return [UIColor whiteColor];
            }];
        }
        return on_accent;
    default: return nil;
    }
}

static char colorSourceKey;

// Returns [c] holding the patch colours it was made from.
static UIColor *with_source(UIColor *c, vxui_color light, vxui_color dark) {
    vxui_color both[2] = {light, dark};
    objc_setAssociatedObject(c, &colorSourceKey, [NSData dataWithBytes:both length:sizeof both],
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return c;
}

bool vxui_ios_color_source(UIColor *c, vxui_color *light, vxui_color *dark) {
    NSData *d = objc_getAssociatedObject(c, &colorSourceKey);
    if (d.length != 2 * sizeof(vxui_color)) return false;
    const vxui_color *both = d.bytes;
    *light = both[0];
    *dark = both[1];
    return true;
}

// Returns the colour [c] stands for, without its source.
static UIColor *plain_color(vxui_color c) {
    UIColor *base = semantic(c.semantic);
    if (base == nil) return [UIColor colorWithRed:c.r green:c.g blue:c.b alpha:c.a];
    if (c.a == 1) return base;
    CGFloat a = c.a;
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
        UIColor *r = [base resolvedColorWithTraitCollection:t];
        return [r colorWithAlphaComponent:CGColorGetAlpha(r.CGColor) * a];
    }];
}

UIColor *vxui_ios_color(vxui_color c) {
    UIColor *u = plain_color(c);
    if (c.semantic == 0 || c.a == 1) return u;
    return with_source(u, c, c);
}

UIColor *vxui_ios_dynamic_color(vxui_color light, vxui_color dark) {
    UIColor *l = plain_color(light), *d = plain_color(dark);
    UIColor *u = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
        return [(t.userInterfaceStyle == UIUserInterfaceStyleDark ? d : l) resolvedColorWithTraitCollection:t];
    }];
    return with_source(u, light, dark);
}

// Returns the gradient of the gradient record [r], or nil for a colour.
static VXUIGradient *gradient_of(const vxui_decoded *r) {
    return r->value == VXUI_VALUE_gradient ? [[VXUIGradient alloc] initWithRecord:&r->as.gradient] : nil;
}

// Returns the colour of the colour or dynamic colour record [r]; a
// gradient's first colour.
static UIColor *color_of(const vxui_decoded *r) {
    if (r->value == VXUI_VALUE_dynamicColor) return vxui_ios_dynamic_color(r->as.dynamic.light, r->as.dynamic.dark);
    if (r->value == VXUI_VALUE_gradient) return [gradient_of(r) firstColor];
    return vxui_ios_color(r->as.color);
}

NSUInteger vxui_ios_utf16_index(NSString *s, int64_t offset) {
    NSUInteger n = s.length, i = 0;
    int64_t bytes = 0;
    while (i < n) {
        unichar c = [s characterAtIndex:i];
        bool pair = CFStringIsSurrogateHighCharacter(c) && i + 1 < n;
        int64_t size = c < 0x80 ? 1 : c < 0x800 ? 2 : pair ? 4 : 3;
        if (bytes + size > offset) break;
        bytes += size;
        i += pair ? 2 : 1;
    }
    return i < n ? [s rangeOfComposedCharacterSequenceAtIndex:i].location : n;
}

int64_t vxui_ios_utf8_offset(NSString *s, NSUInteger index) {
    if (index > s.length) index = s.length;
    return (int64_t)[[s substringToIndex:index] lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
}

static void set_selection(UIView<UITextInput> *f, vxui_range r) {
    NSString *text = vxui_ios_input_text(f);
    NSUInteger start = vxui_ios_utf16_index(text, r.start);
    NSUInteger end = vxui_ios_utf16_index(text, r.end < r.start ? r.start : r.end);
    UITextPosition *from = [f positionFromPosition:f.beginningOfDocument offset:(NSInteger)start];
    UITextPosition *to = [f positionFromPosition:f.beginningOfDocument offset:(NSInteger)end];
    if (from != nil && to != nil) f.selectedTextRange = [f textRangeFromPosition:from toPosition:to];
}

static NSString *string_of(const vxui_decoded *r) {
    return [[NSString alloc] initWithBytes:r->as.str.data length:r->as.str.len encoding:NSUTF8StringEncoding] ?: @"";
}

static const UIKeyboardType keyboard_types[] = {UIKeyboardTypeDefault,   UIKeyboardTypeNumberPad,
                                                UIKeyboardTypeDecimalPad, UIKeyboardTypePhonePad,
                                                UIKeyboardTypeEmailAddress, UIKeyboardTypeURL};
static const UIReturnKeyType return_keys[] = {UIReturnKeyDefault, UIReturnKeyDone,   UIReturnKeyGo,
                                              UIReturnKeyNext,    UIReturnKeySearch, UIReturnKeySend};
static const UITextAutocapitalizationType capitalizations[] = {
    UITextAutocapitalizationTypeSentences, UITextAutocapitalizationTypeNone, UITextAutocapitalizationTypeWords,
    UITextAutocapitalizationTypeAllCharacters};

// Applies the keyboard or text entry setting of the record [r] to the text
// input [v] of [kind], showing it at once on a keyboard already up.
static void set_input_trait(UIView *v, uint16_t kind, const vxui_decoded *r) {
    UIView<UITextInputTraits> *t = (UIView<UITextInputTraits> *)v;
    VXUITextField *f = kind == VXUI_KIND_textField ? (VXUITextField *)v : nil;
    uint32_t c = r->as.e;
    switch (r->arg) {
    case VXUI_PROP_keyboardType:
        t.keyboardType = c < 6 ? keyboard_types[c] : UIKeyboardTypeDefault;
        break;
    case VXUI_PROP_submitLabel:
        t.returnKeyType = c < 6 ? return_keys[c] : UIReturnKeyDefault;
        break;
    case VXUI_PROP_contentType: {
        NSString *s = string_of(r);
        t.textContentType = s.length > 0 ? s : nil;
        break;
    }
    case VXUI_PROP_capitalization: {
        UITextAutocapitalizationType a = c < 4 ? capitalizations[c] : UITextAutocapitalizationTypeSentences;
        if (f != nil) {
            f.askedCapitalization = a;
            [f setSecure:f.secureTextEntry];
        } else {
            t.autocapitalizationType = a;
        }
        break;
    }
    case VXUI_PROP_autocorrection: {
        UITextAutocorrectionType a = r->as.b ? UITextAutocorrectionTypeDefault : UITextAutocorrectionTypeNo;
        if (f != nil) {
            f.askedCorrection = a;
            [f setSecure:f.secureTextEntry];
        } else {
            t.autocorrectionType = a;
            t.spellCheckingType = r->as.b ? UITextSpellCheckingTypeDefault : UITextSpellCheckingTypeNo;
        }
        break;
    }
    default:
        break;
    }
    if (v.isFirstResponder) [v reloadInputViews];
}

void vxui_ios_set(UIView *v, uint16_t kind, const vxui_decoded *r) {
    if (r->arg == VXUI_PROP_menu) {
        vxui_ios_set_menu(v, kind, r->as.bytes.data, (int64_t)r->as.bytes.len);
        return;
    }
    if (kind == VXUI_KIND_screen &&
        (r->arg == VXUI_PROP_title || r->arg == VXUI_PROP_titleDisplay || r->arg == VXUI_PROP_barHidden)) {
        vxui_ios_set_screen(v, r);
        return;
    }
    // A menu's button is a button in all else.
    if (kind == VXUI_KIND_menuButton) kind = VXUI_KIND_button;
    switch (r->arg) {
    case VXUI_PROP_text: {
        NSString *s = string_of(r);
        if (kind == VXUI_KIND_picker) {
            ((VXUIPicker *)v).title = s;
        } else if (kind == VXUI_KIND_datePicker) {
            ((VXUIDatePicker *)v).title = s;
        } else if (kind == VXUI_KIND_label) {
            VXUILabel *l = (VXUILabel *)v;
            l.plain = s;
            [l refresh];
        } else if (kind == VXUI_KIND_button) {
            VXUIButton *b = (VXUIButton *)v;
            b.title = s;
            [b restyle];
        } else if (kind == VXUI_KIND_toggle) {
            ((VXUIToggle *)v).title = s;
        } else if (kind == VXUI_KIND_stepper) {
            ((VXUIStepper *)v).title = s;
        } else if (kind == VXUI_KIND_progress) {
            ((VXUIProgress *)v).title = s;
        } else if (kind == VXUI_KIND_textEditor) {
            VXUITextView *t = (VXUITextView *)v;
            if (t.serial <= t.textSerial && t.markedTextRange == nil && ![t.text isEqualToString:s]) t.text = s;
        } else {
            VXUITextField *f = (VXUITextField *)v;
            // A field edited since the core's last look keeps the user's text.
            // Assigning text moves the cursor and cancels marked text, so the
            // same text, or any text during a composition, isn't assigned.
            if (f.serial <= f.textSerial && f.markedTextRange == nil && ![f.text isEqualToString:s]) f.text = s;
        }
        break;
    }
    case VXUI_PROP_listStyle:
        ((VXUIListView *)v).look = r->as.e;
        break;
    case VXUI_PROP_scrollSnap:
        ((UIScrollView *)v).pagingEnabled = r->as.e == VXUI_CASE_scrollSnap_paging;
        if (kind == VXUI_KIND_list) {
            ((VXUIListView *)v).snap = r->as.e;
        } else {
            ((VXUIScrollView *)v).snap = r->as.e;
        }
        break;
    case VXUI_PROP_snapOffsets: {
        NSMutableArray<NSNumber *> *offsets = [NSMutableArray arrayWithCapacity:r->as.bytes.len / 4];
        for (size_t k = 0; k + 4 <= r->as.bytes.len; k += 4) {
            int32_t o;
            memcpy(&o, r->as.bytes.data + k, 4);
            [offsets addObject:@(o / 256.0)];
        }
        ((VXUIScrollView *)v).snapOffsets = offsets;
        break;
    }
    case VXUI_PROP_columns:
        ((VXUIListView *)v).columns = r->as.i > 0 ? (NSInteger)r->as.i : 1;
        break;
    case VXUI_PROP_rowHeight:
        vxui_ios_resize_cell(v, r->as.f);
        break;
    case VXUI_PROP_background: {
        if (kind == VXUI_KIND_list) {
            ((VXUIListView *)v).background = color_of(r);
            break;
        }
        VXUIGradient *g = gradient_of(r);
        if (g != nil || vxui_ios_paint(v).background != nil) vxui_ios_set_background_gradient(v, paint_of(v), g);
        if (g == nil) v.backgroundColor = color_of(r);
        break;
    }
    case VXUI_PROP_blendColor: {
        VXUIImageView *i = (VXUIImageView *)v;
        bool clear = r->value == VXUI_VALUE_color && r->as.color.a == 0 && r->as.color.semantic == 0;
        i.blendColor = clear ? nil : color_of(r);
        [i reblend];
        break;
    }
    case VXUI_PROP_contentSize:
        ((UIScrollView *)v).contentSize = CGSizeMake(r->as.vector.x, r->as.vector.y);
        break;
    case VXUI_PROP_contentInset: {
        UIScrollView *s = (UIScrollView *)v;
        CGPoint at = vxui_ios_rest_offset(s);
        vxui_insets i = r->as.insets;
        bool rtl = s.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
        s.contentInset = UIEdgeInsetsMake(i.top, rtl ? i.trailing : i.leading, i.bottom, rtl ? i.leading : i.trailing);
        s.verticalScrollIndicatorInsets = s.contentInset;
        s.horizontalScrollIndicatorInsets = s.contentInset;
        // The content keeps its place, kept within the new insets' range.
        vxui_ios_scroll_to(s, at, false);
        break;
    }
    case VXUI_PROP_scrollAxes: {
        UIScrollView *s = (UIScrollView *)v;
        s.alwaysBounceVertical = r->as.e != VXUI_CASE_scrollAxes_horizontal;
        s.alwaysBounceHorizontal = r->as.e != VXUI_CASE_scrollAxes_vertical;
        s.directionalLockEnabled = r->as.e == VXUI_CASE_scrollAxes_both;
        break;
    }
    case VXUI_PROP_scrollEnabled:
        ((UIScrollView *)v).scrollEnabled = r->as.b;
        break;
    case VXUI_PROP_showsIndicators:
        ((UIScrollView *)v).showsVerticalScrollIndicator = r->as.b;
        ((UIScrollView *)v).showsHorizontalScrollIndicator = r->as.b;
        break;
    case VXUI_PROP_keyboardDismiss:
        ((UIScrollView *)v).keyboardDismissMode = r->as.e == VXUI_CASE_keyboardDismiss_onDrag ? UIScrollViewKeyboardDismissModeOnDrag
                                                  : r->as.e == VXUI_CASE_keyboardDismiss_interactive
                                                      ? UIScrollViewKeyboardDismissModeInteractive
                                                      : UIScrollViewKeyboardDismissModeNone;
        break;
    case VXUI_PROP_hidden:
        v.hidden = r->as.b;
        break;
    case VXUI_PROP_color: {
        UIColor *c = color_of(r);
        if (kind == VXUI_KIND_label) {
            VXUILabel *l = (VXUILabel *)v;
            l.plainColor = c;
            l.gradient = gradient_of(r);
            [l refresh];
        } else if (kind == VXUI_KIND_button) {
            VXUIButton *b = (VXUIButton *)v;
            b.titleColor = c;
            [b restyle];
        } else if (kind == VXUI_KIND_toggle) {
            ((VXUIToggle *)v).titleColor = c;
        } else if (kind == VXUI_KIND_stepper) {
            ((VXUIStepper *)v).titleColor = c;
        } else if (kind == VXUI_KIND_picker) {
            ((VXUIPicker *)v).titleColor = c;
        } else if (kind == VXUI_KIND_datePicker) {
            ((VXUIDatePicker *)v).titleColor = c;
        } else if (kind == VXUI_KIND_image) {
            VXUIImageView *i = (VXUIImageView *)v;
            i.symbolColor = c;
            if (i.symbol.length > 0) {
                [i refreshSymbol];
            } else {
                [i setNeedsLayout];
            }
        } else if (kind == VXUI_KIND_textEditor) {
            ((UITextView *)v).textColor = c;
        } else {
            ((UITextField *)v).textColor = c;
        }
        break;
    }
    case VXUI_PROP_enabled:
        if (kind == VXUI_KIND_textEditor) {
            ((VXUITextView *)v).enabled = r->as.b;
        } else {
            ((UIControl *)v).enabled = r->as.b;
        }
        break;
    case VXUI_PROP_accessibilityLabel: {
        NSString *s = string_of(r);
        v.accessibilityLabel = s.length > 0 ? s : nil;
        // An image with a label is an image element; one without is hidden.
        if (kind == VXUI_KIND_image) {
            v.isAccessibilityElement = s.length > 0;
            v.accessibilityTraits = UIAccessibilityTraitImage;
        }
        // A container with a label is read as one element, its label.
        if ([v isKindOfClass:[VXUIContainerView class]]) {
            v.isAccessibilityElement = s.length > 0;
            v.accessibilityTraits = s.length > 0 ? UIAccessibilityTraitStaticText : UIAccessibilityTraitNone;
        }
        break;
    }
    case VXUI_PROP_placeholder:
        if (kind == VXUI_KIND_textEditor) {
            ((VXUITextView *)v).placeholder = string_of(r);
        } else {
            ((UITextField *)v).placeholder = string_of(r);
        }
        break;
    case VXUI_PROP_asset: {
        VXUIImageView *i = (VXUIImageView *)v;
        i.asset = string_of(r);
        [i showAsset:i.asset];
        break;
    }
    case VXUI_PROP_url:
        ((VXUIImageView *)v).url = string_of(r);
        break;
    case VXUI_PROP_file:
        [(VXUIImageView *)v takeFile:string_of(r)];
        break;
    case VXUI_PROP_loadTransition:
        ((VXUIImageView *)v).loadTransition = r->as.e;
        break;
    case VXUI_PROP_imageData:
        [(VXUIImageView *)v takeData:[NSData dataWithBytes:r->as.bytes.data length:r->as.bytes.len]];
        break;
    case VXUI_PROP_contentMode:
        ((VXUIImageView *)v).mode = r->as.e;
        [(VXUIImageView *)v redecode];
        break;
    case VXUI_PROP_resizable:
        ((VXUIImageView *)v).resizable = r->as.b;
        [(VXUIImageView *)v redecode];
        break;
    case VXUI_PROP_imageAlignment:
        ((VXUIImageView *)v).alignment = r->as.e;
        [v setNeedsLayout];
        break;
    case VXUI_PROP_tile:
        ((VXUIImageView *)v).tile = r->as.e;
        [(VXUIImageView *)v redecode];
        break;
    case VXUI_PROP_capInsets:
        ((VXUIImageView *)v).capInsets = UIEdgeInsetsMake(r->as.insets.top, r->as.insets.leading, r->as.insets.bottom,
                                                          r->as.insets.trailing);
        [(VXUIImageView *)v redecode];
        break;
    case VXUI_PROP_blendMode:
        ((VXUIImageView *)v).blendMode = r->as.e;
        [(VXUIImageView *)v reblend];
        break;
    case VXUI_PROP_interpolation:
        ((VXUIImageView *)v).interpolation = r->as.e;
        [v setNeedsLayout];
        break;
    case VXUI_PROP_flipsForRightToLeft:
        ((VXUIImageView *)v).flipsForRightToLeft = r->as.b;
        [v setNeedsLayout];
        break;
    case VXUI_PROP_animation:
        ((VXUIImageView *)v).animation = r->as.e;
        [(VXUIImageView *)v restartAnimation];
        break;
    case VXUI_PROP_imageScale:
        ((VXUIImageView *)v).imageScale = r->as.f;
        [(VXUIImageView *)v redecode];
        break;
    case VXUI_PROP_template:
        ((VXUIImageView *)v).templated = r->as.b;
        [v setNeedsLayout];
        break;
    case VXUI_PROP_textSerial:
        ((UIView<VXUITextInput> *)v).textSerial = r->as.i;
        break;
    case VXUI_PROP_selection:
        set_selection((UIView<UITextInput> *)v, r->as.range);
        break;
    case VXUI_PROP_keyboardType:
    case VXUI_PROP_submitLabel:
    case VXUI_PROP_contentType:
    case VXUI_PROP_capitalization:
    case VXUI_PROP_autocorrection:
        set_input_trait(v, kind, r);
        break;
    case VXUI_PROP_fieldStyle: {
        VXUITextField *f = (VXUITextField *)v;
        f.look = r->as.e;
        f.borderStyle = r->as.e == VXUI_CASE_fieldStyle_borderless ? UITextBorderStyleNone : UITextBorderStyleRoundedRect;
        if ([f hasDecorations]) [f decorate];
        break;
    }
    case VXUI_PROP_secure:
        [(VXUITextField *)v setSecure:r->as.b];
        break;
    case VXUI_PROP_errorText:
        vxui_ios_show_error(v, string_of(r));
        break;
    case VXUI_PROP_leadingIcon:
    case VXUI_PROP_leadingText:
    case VXUI_PROP_trailingText:
    case VXUI_PROP_trailingIcon: {
        if (kind == VXUI_KIND_textEditor) {
            VXUITextView *e = (VXUITextView *)v;
            if (r->arg == VXUI_PROP_leadingIcon) e.leadingIcon = string_of(r);
            else e.trailingIcon = string_of(r);
            [e decorate];
            break;
        }
        VXUITextField *f = (VXUITextField *)v;
        NSString *value = string_of(r);
        if (r->arg == VXUI_PROP_leadingIcon) f.leadingIcon = value;
        else if (r->arg == VXUI_PROP_leadingText) f.leadingText = value;
        else if (r->arg == VXUI_PROP_trailingText) f.trailingText = value;
        else f.trailingIcon = value;
        [f decorate];
        break;
    }
    case VXUI_PROP_revealButton: {
        VXUITextField *f = (VXUITextField *)v;
        f.revealButton = r->as.b;
        [f decorate];
        break;
    }
    case VXUI_PROP_clearButton:
        ((UITextField *)v).clearButtonMode = r->as.b ? UITextFieldViewModeWhileEditing : UITextFieldViewModeNever;
        break;
    case VXUI_PROP_fontSize:
    case VXUI_PROP_fontWeight:
    case VXUI_PROP_fontDesign:
    case VXUI_PROP_italic:
    case VXUI_PROP_fontFamily: {
        VXUITextStyle *t = text_style(v);
        if (r->arg == VXUI_PROP_fontSize) t.size = r->as.f;
        else if (r->arg == VXUI_PROP_fontWeight) t.weight = r->as.i;
        else if (r->arg == VXUI_PROP_fontDesign) t.design = r->as.i;
        else if (r->arg == VXUI_PROP_italic) t.italic = r->as.b;
        else t.family = r->as.str.len > 0 ? string_of(r) : nil;
        UIFont *font = vxui_ios_font(t.size, t.family, (uint16_t)t.weight, t.italic, (uint8_t)t.design);
        if (kind == VXUI_KIND_label) {
            ((VXUILabel *)v).plainFont = font;
            [(VXUILabel *)v refresh];
        } else if (kind == VXUI_KIND_button) {
            VXUIButton *b = (VXUIButton *)v;
            b.fontSize = t.size;
            b.titleFont = font;
            [b restyle];
        } else if (kind == VXUI_KIND_toggle) {
            ((VXUIToggle *)v).label.font = font;
            [v setNeedsLayout];
        } else if (kind == VXUI_KIND_stepper) {
            ((VXUIStepper *)v).label.font = font;
            [v setNeedsLayout];
        } else if (kind == VXUI_KIND_picker) {
            ((VXUIPicker *)v).font = font;
        } else if (kind == VXUI_KIND_datePicker) {
            ((VXUIDatePicker *)v).font = font;
        } else if (kind == VXUI_KIND_image) {
            [(VXUIImageView *)v refreshSymbol];
        } else if (kind == VXUI_KIND_textEditor) {
            ((UITextView *)v).font = font;
        } else {
            ((UITextField *)v).font = font;
            if (kind == VXUI_KIND_textField && [(VXUITextField *)v hasDecorations]) [(VXUITextField *)v decorate];
        }
        break;
    }
    case VXUI_PROP_cornerRadius:
        objc_setAssociatedObject(v, &cornerRadiusKey, @(r->as.f), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (vxui_ios_paint(v).clipOutline != VXUI_CASE_clipOutline_none) clip(v);
        break;
    case VXUI_PROP_clipOutline:
        paint_of(v).clipOutline = r->as.e;
        clip(v);
        if ([v isKindOfClass:[VXUIButton class]]) [(VXUIButton *)v restyle];
        break;
    case VXUI_PROP_content:
        ((VXUIButton *)v).content = r->as.b;
        break;
    case VXUI_PROP_flush:
        ((VXUIButton *)v).flush = r->as.b;
        [(VXUIButton *)v restyle];
        break;
    case VXUI_PROP_buttonRadius:
        ((VXUIButton *)v).radius = r->as.f;
        [(VXUIButton *)v restyle];
        break;
    case VXUI_PROP_borderColor:
        paint_of(v).borderColor = color_of(r);
        resolve_layer_colors(v);
        break;
    case VXUI_PROP_borderWidth:
        v.layer.borderWidth = r->as.f;
        break;
    case VXUI_PROP_shadowColor:
        paint_of(v).shadowColor = color_of(r);
        v.layer.shadowOpacity = 1;
        resolve_layer_colors(v);
        update_shadow_path(v);
        break;
    case VXUI_PROP_shadowRadius:
        paint_of(v).shadowRadius = r->as.f;
        v.layer.shadowRadius = r->as.f / 2;
        break;
    case VXUI_PROP_shadowOffset:
        paint_of(v).shadowOffset = CGSizeMake(r->as.vector.x, r->as.vector.y);
        v.layer.shadowOffset = CGSizeMake(r->as.vector.x, r->as.vector.y);
        break;
    case VXUI_PROP_alpha:
        v.alpha = r->as.f;
        break;
    case VXUI_PROP_scale:
    case VXUI_PROP_rotation:
    case VXUI_PROP_tilt:
    case VXUI_PROP_perspective:
    case VXUI_PROP_anchor: {
        VXUIPaint *p = paint_of(v);
        if (r->arg == VXUI_PROP_scale) {
            p.scaleX = r->as.vector.x;
            p.scaleY = r->as.vector.y;
        } else if (r->arg == VXUI_PROP_rotation) {
            p.rotation = r->as.f;
        } else if (r->arg == VXUI_PROP_tilt) {
            p.rotationX = r->as.vector.x;
            p.rotationY = r->as.vector.y;
        } else if (r->arg == VXUI_PROP_perspective) {
            p.perspective = r->as.f;
        } else {
            p.anchor = CGPointMake(r->as.vector.x, r->as.vector.y);
        }
        vxui_ios_apply_transform(v);
        break;
    }
    case VXUI_PROP_tint:
        v.tintColor = color_of(r);
        break;
    case VXUI_PROP_outline:
    case VXUI_PROP_outlineRadius:
    case VXUI_PROP_fill:
    case VXUI_PROP_strokeColor:
    case VXUI_PROP_strokeWidth: {
        VXUIShapeView *shape = (VXUIShapeView *)v;
        if (r->arg == VXUI_PROP_outline) shape.outline = r->as.e;
        else if (r->arg == VXUI_PROP_outlineRadius) shape.outlineRadius = r->as.f;
        else if (r->arg == VXUI_PROP_fill) {
            shape.fill = color_of(r);
            shape.fillGradient = gradient_of(r);
        }
        else if (r->arg == VXUI_PROP_strokeColor) shape.strokeColor = color_of(r);
        else shape.strokeWidth = r->as.f;
        [shape redraw];
        break;
    }
    case VXUI_PROP_buttonStyle:
    case VXUI_PROP_role:
    case VXUI_PROP_icon:
    case VXUI_PROP_iconOnly: {
        VXUIButton *b = (VXUIButton *)v;
        if (r->arg == VXUI_PROP_buttonStyle) b.look = r->as.e;
        else if (r->arg == VXUI_PROP_role) b.actionRole = r->as.e;
        else if (r->arg == VXUI_PROP_icon) b.icon = string_of(r);
        else b.iconOnly = r->as.b;
        [b restyle];
        break;
    }
    case VXUI_PROP_symbol: {
        VXUIImageView *i = (VXUIImageView *)v;
        i.symbol = string_of(r);
        if (i.symbol.length > 0) {
            [i refreshSymbol];
        } else {
            i.image = nil;
        }
        break;
    }
    case VXUI_PROP_isOn:
        ((VXUIToggle *)v).on = r->as.b;
        break;
    case VXUI_PROP_toggleStyle:
        ((VXUIToggle *)v).look = r->as.e;
        break;
    case VXUI_PROP_value:
    case VXUI_PROP_minValue:
    case VXUI_PROP_maxValue:
    case VXUI_PROP_step:
        if (kind == VXUI_KIND_slider) {
            VXUISlider *sl = (VXUISlider *)v;
            if (r->arg == VXUI_PROP_value) [sl show:r->as.f];
            else if (r->arg == VXUI_PROP_minValue) sl.low = r->as.f;
            else if (r->arg == VXUI_PROP_maxValue) sl.high = r->as.f;
            else sl.stride = r->as.f;
        } else {
            VXUIStepper *st = (VXUIStepper *)v;
            if (r->arg == VXUI_PROP_value) st.value = r->as.f;
            else if (r->arg == VXUI_PROP_minValue) st.low = r->as.f;
            else if (r->arg == VXUI_PROP_maxValue) st.high = r->as.f;
            else st.stride = r->as.f;
        }
        break;
    case VXUI_PROP_progress:
        ((VXUIProgress *)v).progress = r->as.f;
        break;
    case VXUI_PROP_progressStyle:
        ((VXUIProgress *)v).look = r->as.e;
        break;
    case VXUI_PROP_lineLimit:
        ((UILabel *)v).numberOfLines = r->as.i > 0 ? (NSInteger)r->as.i : 0;
        break;
    case VXUI_PROP_textAlignment: {
        VXUILabel *l = (VXUILabel *)v;
        l.alignment = r->as.e;
        [l refresh];
        break;
    }
    case VXUI_PROP_truncation:
        ((UILabel *)v).lineBreakMode = r->as.e == VXUI_CASE_truncation_head     ? NSLineBreakByTruncatingHead
                                       : r->as.e == VXUI_CASE_truncation_middle ? NSLineBreakByTruncatingMiddle
                                                                                : NSLineBreakByTruncatingTail;
        break;
    case VXUI_PROP_selectable:
        ((VXUILabel *)v).selectable = r->as.b;
        break;
    case VXUI_PROP_options: {
        NSMutableArray<NSString *> *list = [NSMutableArray array];
        const char *p = r->as.strings.data;
        for (uint32_t i = 0; i < r->as.strings.count; i++) {
            NSString *o = @(p);
            [list addObject:o ?: @""];
            p += strlen(p) + 1;
        }
        ((VXUIPicker *)v).options = list;
        break;
    }
    case VXUI_PROP_selectedIndex:
        ((VXUIPicker *)v).chosen = (NSInteger)r->as.i;
        break;
    case VXUI_PROP_pickerStyle:
        ((VXUIPicker *)v).look = r->as.e;
        break;
    case VXUI_PROP_showsTitle:
        ((VXUIPicker *)v).showsTitle = r->as.b;
        break;
    case VXUI_PROP_date:
        ((VXUIDatePicker *)v).date = r->as.f;
        break;
    case VXUI_PROP_minDate:
        ((VXUIDatePicker *)v).minDate = r->as.f;
        break;
    case VXUI_PROP_maxDate:
        ((VXUIDatePicker *)v).maxDate = r->as.f;
        break;
    case VXUI_PROP_dateComponents:
        ((VXUIDatePicker *)v).components = r->as.e;
        break;
    case VXUI_PROP_datePickerStyle:
        ((VXUIDatePicker *)v).look = r->as.e;
        break;
    case VXUI_PROP_spans: {
        VXUILabel *l = (VXUILabel *)v;
        l.spans = r->as.bytes.len > 0 ? [NSData dataWithBytes:r->as.bytes.data length:r->as.bytes.len] : nil;
        [l refresh];
        break;
    }
    default:
        break;
    }
}

// Clears the table entries of [v] and of its descendants that are in it;
// a list's cells go with it, whether shown or in UIKit's pool.
static void forget(UIView *v) {
    NSArray<UIView *> *children =
        [v isKindOfClass:[VXUIListView class]] ? vxui_ios_drop_list(v) : vxui_ios_children(v);
    for (UIView *child in children) {
        uint32_t id = (uint32_t)child.tag;
        if (slot_of(id) != NULL && views[id & VXUI_ID_INDEX] == child) forget(child);
    }
    uint32_t i = (uint32_t)v.tag & VXUI_ID_INDEX;
    if (slots[i].kind == VXUI_KIND_navStack || slots[i].kind == VXUI_KIND_screen) vxui_ios_forget_navigation(v);
    slots[i] = (slot){0};
    views[i] = [NSNull null];
}

static void create(const vxui_decoded *r) {
    uint32_t i = r->id & VXUI_ID_INDEX;
    grow(i);
    if (slots[i].id != 0) fail(r, "the id is live");
    if (r->arg == VXUI_KIND_platform) fail(r, "platform views need a factory, and none is registered");
    UIView *v = r->arg == VXUI_KIND_listCell ? vxui_ios_claim_cell(r->id) : vxui_ios_make((uint16_t)r->arg);
    uint16_t kind = (uint16_t)r->arg;
    // A reused cell the core gave a new id leaves its old one.
    slot *old = slot_of((uint32_t)v.tag);
    if (old != NULL && views[v.tag & VXUI_ID_INDEX] == v) {
        views[v.tag & VXUI_ID_INDEX] = [NSNull null];
        *old = (slot){0};
    }
    if (v == nil) {
        unknown(r, "unknown native kind");
        v = [VXUIContainerView new];
        kind = VXUI_KIND_container;
    }
    v.tag = (NSInteger)r->id;
    views[i] = v;
    if (animated_apply) {
        if (created == nil) created = [NSHashTable weakObjectsHashTable];
        [created addObject:v];
    }
    slots[i] = (slot){r->id, kind, 0, {0, 0}};
    if (kind == VXUI_KIND_textField) vxui_ios_watch_field((UITextField *)v);
    if (kind == VXUI_KIND_textEditor) vxui_ios_watch_text_view((UITextView *)v);
}

static void place(const vxui_decoded *r) {
    UIView *child = live(r, r->id);
    UIView *parent = live(r, r->arg);
    if (!takes_children(r->arg)) fail(r, "the parent's kind takes no children");
    if ((vxui_ios_kind(r->arg) == VXUI_KIND_navStack) != (vxui_ios_kind(r->id) == VXUI_KIND_screen)) {
        fail(r, "a stack holds screens, and screens go only in a stack");
    }
    if (vxui_ios_kind(r->arg) == VXUI_KIND_navStack) {
        UIView *anchor = r->as.anchor != 0 ? live(r, r->as.anchor) : nil;
        if (!vxui_ios_place_screen(parent, child, anchor, r->op == VXUI_OP_move)) fail(r, "the screen can't go there");
        return;
    }
    parent = vxui_ios_content(parent);
    if (r->op == VXUI_OP_insert && child.superview != nil) fail(r, "the view already has a parent");
    if (r->op == VXUI_OP_move && child.superview != parent) fail(r, "the view isn't a child of the parent");
    if (r->as.anchor == 0) {
        [parent addSubview:child];
    } else {
        UIView *anchor = live(r, r->as.anchor);
        if (anchor.superview != parent) fail(r, "the anchor isn't a child of the parent");
        [parent insertSubview:child belowSubview:anchor];
    }
    update_shadow_path(parent);
    if (vxui_ios_kind(r->arg) == VXUI_KIND_screen) vxui_ios_screen_content_changed(parent);
}

static void set(const vxui_decoded *r) {
    UIView *v = live(r, r->id);
    uint16_t kind = vxui_ios_kind(r->id);
    const vxui_prop_info *info = vxui_prop_lookup((uint16_t)r->arg);
    if (info == NULL) {
        unknown(r, "unknown property");
        return;
    }
    if ((info->kinds & (1u << kind)) == 0) fail(r, "the view's kind doesn't take the property");
    if (!vxui_value_fits(info->value, r->value)) fail(r, "the value is of another kind than the property's");
    vxui_ios_set(v, kind, r);
    vxui_ios_mark_set(r->id, (uint16_t)r->arg);
}

static void frame_now(UIView *v, vxui_rect f);

// Sets the frame of [v] through its bounds and center, which a transform
// leaves alone, keeping the bounds' origin, a scroll view's offset.
static void frame(UIView *v, vxui_rect f) {
    if (animated_apply && [created containsObject:v]) {
        [UIView performWithoutAnimation:^{
            frame_now(v, f);
        }];
        return;
    }
    frame_now(v, f);
}

static void frame_now(UIView *v, vxui_rect f) {
    CGRect b = v.bounds;
    b.size = CGSizeMake(f.width, f.height);
    v.bounds = b;
    CGPoint a = v.layer.anchorPoint;
    v.center = CGPointMake(f.x + f.width * a.x, f.y + f.height * a.y);
    vxui_ios_layout_paint(v);
    if (vxui_ios_paint(v).clipOutline != VXUI_CASE_clipOutline_none) {
        clip(v);
    } else {
        update_shadow_path(v);
        if (v.superview != nil) update_shadow_path(v.superview);
    }
}

static void event(const vxui_decoded *r) {
    live(r, r->id);
    uint32_t kinds = vxui_event_kinds((uint16_t)r->arg);
    if (kinds == 0) {
        unknown(r, "unknown event kind");
        return;
    }
    slot *s = slot_of(r->id);
    if (s == NULL || (kinds & (1u << s->kind)) == 0) fail(r, "the view's kind doesn't send the event");
    bool on = (r->flags & VXUI_EVENT_ON) != 0;
    uint32_t bit = r->arg < 32 ? 1u << r->arg : 0;
    s->events = on ? (s->events | bit) : (s->events & ~bit);
    vxui_ios_switch_event(views[r->id & VXUI_ID_INDEX], s->kind, (uint16_t)r->arg, on);
}

static void (*url_handler)(NSString *url);

void vxui_ios_set_url_handler(void (*handler)(NSString *url)) {
    url_handler = handler;
}

// The focus changes of the buffer being applied, run once its views are
// in place and its transaction committed, so the keyboard moves as it does
// for a user's tap.
static NSMutableArray<void (^)(void)> *focus_changes;

static void command(const vxui_decoded *r) {
    if (r->arg == VXUI_COMMAND_listUpdate || r->arg == VXUI_COMMAND_scrollToItem) {
        UIView *v = live(r, r->id);
        if (vxui_ios_kind(r->id) != VXUI_KIND_list) fail(r, "the command needs a list");
        if (r->arg == VXUI_COMMAND_scrollToItem) {
            if (r->value != VXUI_VALUE_vector) fail(r, "scrollToItem needs a vector");
            vxui_ios_list_scroll(v, (NSInteger)r->as.vector.x, (NSInteger)r->as.vector.y, r->flags);
        } else if (r->value != VXUI_VALUE_bytes || !vxui_ios_list_update(v, r->as.bytes.data, r->as.bytes.len)) {
            fail(r, "listUpdate needs its changes as bytes");
        }
        return;
    }
    if (r->arg == VXUI_COMMAND_skipAnimation) {
        UIView *v = live(r, r->id);
        if (vxui_ios_kind(r->id) != VXUI_KIND_navStack) fail(r, "skipAnimation needs a stack");
        vxui_ios_skip_animation(v);
        return;
    }
    if (r->arg == VXUI_COMMAND_scrollTo) {
        UIView *v = live(r, r->id);
        if (vxui_ios_kind(r->id) != VXUI_KIND_scroll || r->value != VXUI_VALUE_vector) fail(r, "scrollTo needs a scroll view and a vector");
        CGPoint to = CGPointMake(r->as.vector.x, r->as.vector.y);
        bool animated = (r->flags & VXUI_SCROLL_ANIMATED) != 0;
        if (animated) {
            // An animated scroll runs once the buffer is applied, outside the
            // block that turns animations off.
            if (focus_changes == nil) focus_changes = [NSMutableArray array];
            [focus_changes addObject:^{
                vxui_ios_scroll_to((UIScrollView *)v, to, true);
            }];
        } else {
            vxui_ios_scroll_to((UIScrollView *)v, to, false);
        }
        return;
    }
    if (r->arg == VXUI_COMMAND_focus || r->arg == VXUI_COMMAND_blur) {
        UIView *v = r->id == 0 ? root : live(r, r->id);
        if (r->id != 0 && !vxui_ios_is_input(v)) return;
        bool focus = r->arg == VXUI_COMMAND_focus;
        if (focus && r->id == 0) fail(r, "focus needs a text input");
        if (focus_changes == nil) focus_changes = [NSMutableArray array];
        [focus_changes addObject:^{
            if (focus) {
                [v becomeFirstResponder];
            } else if (v == root) {
                [v endEditing:YES];
            } else {
                [v resignFirstResponder];
            }
        }];
        return;
    }
    if (r->arg != VXUI_COMMAND_openUrl) {
        unknown(r, "unknown command");
        return;
    }
    if (r->id != 0 || r->value != VXUI_VALUE_string) fail(r, "openUrl needs the window and a string");
    if (url_handler != NULL) {
        url_handler(string_of(r));
        return;
    }
    NSURL *url = [NSURL URLWithString:string_of(r)];
    if (url != nil) [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
}

static void apply_record(const vxui_decoded *r) {
    switch (r->op) {
    case VXUI_OP_create:
        create(r);
        break;
    case VXUI_OP_destroy: {
        UIView *v = live(r, r->id);
        UIView *parent = v.superview;
        // A cell belongs to its list's pool: only its row goes.
        if (vxui_ios_kind(r->id) == VXUI_KIND_listCell) {
            for (UIView *child in [vxui_ios_children(v) copy]) [child removeFromSuperview];
            parent = nil;
        } else if (vxui_ios_kind(r->id) == VXUI_KIND_screen) {
            // Its stack slides it out, or UIKit already popped it.
            vxui_ios_drop_screen(v);
            parent = nil;
        } else {
            [v removeFromSuperview];
        }
        forget(v);
        if (parent != nil) update_shadow_path(parent);
        break;
    }
    case VXUI_OP_insert:
    case VXUI_OP_move:
        place(r);
        break;
    case VXUI_OP_set:
        set(r);
        break;
    case VXUI_OP_frame:
        // A cell's frame comes from its list's layout.
        if (vxui_ios_kind(r->id) == VXUI_KIND_listCell) {
            live(r, r->id);
            break;
        }
        if (vxui_ios_kind(r->id) == VXUI_KIND_screen) fail(r, "a screen's frame comes from its stack");
        frame(live(r, r->id), r->as.rect);
        if (vxui_ios_kind(r->id) == VXUI_KIND_navStack) vxui_ios_stack_resized(vxui_ios_view(r->id));
        break;
    case VXUI_OP_event:
        event(r);
        break;
    case VXUI_OP_intern:
        interned[@(r->arg)] = string_of(r);
        break;
    case VXUI_OP_command:
        command(r);
        break;
    default:
        unknown(r, "unknown op");
        break;
    }
}

void vxui_ios_set_animated_apply(bool on) {
    animated_apply = on;
}

static bool scroll_animations = true;

void vxui_ios_set_scroll_animations(bool on) {
    scroll_animations = on;
}

bool vxui_ios_scroll_animations(void) {
    return scroll_animations;
}

CGPoint vxui_ios_rest_offset(UIScrollView *s) {
    UIEdgeInsets i = s.contentInset;
    return CGPointMake(s.contentOffset.x + i.left, s.contentOffset.y + i.top);
}

void vxui_ios_scroll_to(UIScrollView *s, CGPoint offset, bool animated) {
    UIEdgeInsets i = s.contentInset;
    CGSize size = s.bounds.size, content = s.contentSize;
    double maxX = fmax(0, content.width - (size.width - i.left - i.right));
    double maxY = fmax(0, content.height - (size.height - i.top - i.bottom));
    CGPoint to = CGPointMake(fmin(fmax(offset.x, 0), maxX) - i.left, fmin(fmax(offset.y, 0), maxY) - i.top);
    if (CGPointEqualToPoint(to, s.contentOffset)) return;
    [s setContentOffset:to animated:animated && scroll_animations];
}

static void apply(void *ctx, const uint8_t *buf, size_t len) {
    (void)ctx;
    vxui_decoder d;
    if (!vxui_decoder_init(&d, buf, len)) {
        fprintf(stderr, "vxui ios: malformed patch buffer: %s\n", d.error);
        abort();
    }
    vxui_decoder *dp = &d;
    // Nothing in the block throws: every failure aborts the program, and an
    // Objective-C exception ends it too, so applying is never left set.
    applying = true;
    [CATransaction begin];
    if (!animated_apply) [CATransaction setDisableActions:YES];
    void (^records)(void) = ^{
        vxui_decoded r;
        vxui_decode_status s;
        while ((s = vxui_decode_next(dp, &r)) != VXUI_DECODE_END) {
            if (s == VXUI_DECODE_ERROR) {
                fprintf(stderr, "vxui ios: malformed patch buffer: %s\n", dp->error);
                abort();
            }
            if (s == VXUI_DECODE_UNKNOWN) {
                unknown(&r, "unknown record");
                continue;
            }
            apply_record(&r);
        }
    };
    if (animated_apply) {
        records();
        [created removeAllObjects];
    } else {
        [UIView performWithoutAnimation:records];
    }
    [CATransaction commit];
    // Still applying, so the stacks' own changes and the focus moves report
    // no events of their own.
    vxui_ios_flush_stacks();
    if (focus_changes.count > 0) {
        NSArray<void (^)(void)> *changes = focus_changes;
        focus_changes = nil;
        for (void (^change)(void) in changes) change();
    }
    applying = false;
}

static void request_frame(void *ctx) {
    (void)ctx;
    CFRunLoopWakeUp(CFRunLoopGetMain());
}

static void release(void *ctx) {
    (void)ctx;
    vxui_ios_release_lists();
    for (size_t i = 0; i < capacity; i++) {
        if (slots[i].kind == VXUI_KIND_navStack || slots[i].kind == VXUI_KIND_screen) {
            vxui_ios_forget_navigation(views[i]);
        }
        if (slots[i].id != 0) [views[i] removeFromSuperview];
    }
    free(slots);
    slots = NULL;
    capacity = 0;
    views = nil;
    interned = nil;
    root = nil;
}

static const vxui_backend backend = {VXUI_ABI, "ios", NULL, apply, vxui_ios_measure_text, vxui_ios_measure_control,
                                     request_frame, release, vxui_ios_measure_screen};

const vxui_backend *vxui_ios_backend(UIView *view) {
    root = view;
    root.tag = 0;
    views = [NSMutableArray array];
    interned = [NSMutableDictionary dictionary];
    return &backend;
}
