// The parts of the maps package the Vex program calls on iOS: the settings
// the registrant was given, and HTTPS requests for the geocoder.
#import <Foundation/Foundation.h>

void vex_release(void *ctx);

static NSDictionary<NSString *, NSString *> *settings;

// Keeps the settings the app's registrant passed the package.
void vxgm_keep_settings(NSDictionary<NSString *, NSString *> *s) {
    settings = [s copy];
}

bool vxgm_available(void) {
    return true;
}

const char *vxgm_setting(const char *name) {
    NSString *v = settings[@(name)];
    return v != nil ? v.UTF8String : "";
}

void vxgm_fetch(const char *url, void (*done)(void *ctx, int64_t status, const char *body), void *ctx) {
    NSURL *u = [NSURL URLWithString:@(url)];
    if (u == nil) {
        done(ctx, 0, "bad URL");
        vex_release(ctx);
        return;
    }
    [[NSURLSession.sharedSession dataTaskWithURL:u
                               completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
                                 if (error != nil) {
                                     done(ctx, 0, error.localizedDescription.UTF8String);
                                 } else {
                                     NSString *body = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
                                     done(ctx, ((NSHTTPURLResponse *)response).statusCode, body.UTF8String);
                                 }
                                 vex_release(ctx);
                               }] resume];
}
