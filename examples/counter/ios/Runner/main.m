// Starts the app: the host in package:ui runs the Vex program's main and
// the UIKit application around it.
int vxui_ios_main(int argc, char *argv[]);

int main(int argc, char *argv[]) {
    return vxui_ios_main(argc, argv);
}
