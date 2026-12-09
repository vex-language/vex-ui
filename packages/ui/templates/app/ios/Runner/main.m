// Starts the app: the host in package:ui runs the Vex program's main and
// the UIKit application around it, once the app's packages registered
// their native code.
#import "VexPackages.h"

int vxui_ios_main(int argc, char *argv[]);

int main(int argc, char *argv[]) {
    VXRegisterPackages();
    return vxui_ios_main(argc, argv);
}
