#import <UIKit/UIKit.h>
#include <stdio.h>

void vex_start(void);

// Starts the Vex program, then prints a line every second while running.
@interface FixtureDelegate : UIResponder <UIApplicationDelegate>
@end

@implementation FixtureDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    __block int n = 0;
    [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *timer) {
        printf("tick %d\n", ++n);
        fflush(stdout);
    }];
    return YES;
}
@end

int main(int argc, char *argv[]) {
    vex_start();
    fflush(stdout);
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, @"FixtureDelegate");
    }
}
