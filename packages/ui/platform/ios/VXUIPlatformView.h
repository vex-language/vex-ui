// The extension point through which packages show native views: a factory
// registered under a name, which a PlatformView in Vex names as its kind.
// Packages include only this header.
#ifndef VXUI_PLATFORM_VIEW_H
#define VXUI_PLATFORM_VIEW_H

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// What a platform view's factory is given with each view it makes: the way
// to send events, and the window's settings. Used on the main thread only.
@interface VXUIPlatformHost : NSObject
// Sends the event [name] carrying [value], one of the objects a property
// takes, to the view's handler in Vex; dropped when no handler listens.
- (void)emit:(NSString *)name value:(nullable id)value;
// Returns whether a handler in Vex listens for the event [name].
- (BOOL)isListening:(NSString *)name;
// Whether the window shows dark mode.
@property(nonatomic, readonly) BOOL dark;
// Whether the window lays out right to left.
@property(nonatomic, readonly) BOOL rightToLeft;
// The user's text size, 1 for the platform's default.
@property(nonatomic, readonly) double textScale;
@end

// Makes and updates the native views of one kind of platform view. Values
// arrive as NSNull for none, NSNumber (a boolean, a long long or a double),
// NSString, UIColor, NSData, NSArray and NSDictionary.
@protocol VXUIPlatformViewFactory <NSObject>
// Returns a new view for [host], made with the creation properties
// [creation].
- (UIView *)createWithHost:(VXUIPlatformHost *)host creation:(NSDictionary<NSString *, id> *)creation;
// Sets the property [name] of [view]; NSNull removes it.
- (void)view:(UIView *)view setProperty:(NSString *)name value:(id)value;
@optional
// Adds or replaces the item [key] of the collection [collection].
- (void)view:(UIView *)view setItem:(NSString *)key value:(id)value inCollection:(NSString *)collection;
// Removes the item [key] of the collection [collection].
- (void)view:(UIView *)view removeItem:(NSString *)key fromCollection:(NSString *)collection;
// Releases what [view] holds, as it leaves the window for good.
- (void)destroyView:(UIView *)view;
@end

#ifdef __cplusplus
extern "C" {
#endif

// Registers [factory] as the maker of the platform views of [kind],
// `<package>.<view>`, replacing any before; called before the app attaches.
void VXUIRegisterPlatformView(NSString *kind, id<VXUIPlatformViewFactory> factory);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END

#endif
