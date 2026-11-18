#ifndef AGP_CAPTURE_TRAY_H_
#define AGP_CAPTURE_TRAY_H_

#include <flutter_linux/flutter_linux.h>

struct CaptureTray;

CaptureTray* capture_tray_new(GtkWindow* notebook, FlBinaryMessenger* messenger);
void capture_tray_free(CaptureTray* tray);

#endif  // AGP_CAPTURE_TRAY_H_
