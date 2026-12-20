/* How many physical devices does XIQueryDevice list under the two main
 * ones? GTK counts a seat's pointing devices from these. */
#include <stdio.h>
#include <X11/Xlib.h>
#include <X11/extensions/XInput2.h>

int main(void) {
    Display *d = XOpenDisplay(NULL);
    if (!d) return 1;
    int n = 0, mice = 0, keys = 0;
    XIDeviceInfo *v = XIQueryDevice(d, XIAllDevices, &n);
    for (int i = 0; v && i < n; i++) {
        if (v[i].use == XISlavePointer && v[i].attachment == 2) mice++;
        if (v[i].use == XISlaveKeyboard && v[i].attachment == 3) keys++;
    }
    printf("devices %d, mice %d, keyboards %d\n", n, mice, keys);
    return 0;
}
