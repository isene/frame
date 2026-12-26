// borrow = 1: frame shows a GL window from the program's own buffer, with no
// copy, and gives that buffer back (IdleNotify) only when the next one has
// come. A resize, a plain copy, a freed buffer and a closed window must each
// leave the right picture and hand the buffer back. Prints what it saw.
#define _GNU_SOURCE
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <unistd.h>
#include <xcb/xcb.h>

xcb_void_cookie_t xcb_dri3_pixmap_from_buffer_checked(
    xcb_connection_t *c, xcb_pixmap_t pixmap, xcb_drawable_t drawable,
    uint32_t size, uint16_t width, uint16_t height, uint16_t stride,
    uint8_t depth, uint8_t bpp, int32_t fd);
xcb_void_cookie_t xcb_present_pixmap(
    xcb_connection_t *c, uint32_t window, uint32_t pixmap, uint32_t serial,
    uint32_t valid, uint32_t update, int16_t x_off, int16_t y_off,
    uint32_t target_crtc, uint32_t wait_fence, uint32_t idle_fence,
    uint32_t options, uint64_t target_msc, uint64_t divisor,
    uint64_t remainder, uint32_t notifies_len, const void *notifies);
xcb_void_cookie_t xcb_present_select_input(
    xcb_connection_t *c, uint32_t eid, uint32_t window, uint32_t event_mask);

typedef struct { unsigned int sequence; } xcb_dri3_query_version_cookie_t;
xcb_dri3_query_version_cookie_t xcb_dri3_query_version(
    xcb_connection_t *c, uint32_t major, uint32_t minor);
void *xcb_dri3_query_version_reply(
    xcb_connection_t *c, xcb_dri3_query_version_cookie_t cookie,
    xcb_generic_error_t **e);

enum { X = 100, Y = 80, W = 64, H = 32 };

static xcb_connection_t *c;
static xcb_window_t win, root;
static xcb_pixmap_t idle_of[16];            // pixmaps handed back, in order
static int idles;

static xcb_pixmap_t buffer(int w, int h, uint32_t colour)
{
    int size = w * h * 4;
    int fd = memfd_create("borrow", MFD_CLOEXEC);
    if (fd < 0 || ftruncate(fd, size) < 0) { puts("borrow: no memfd"); exit(1); }
    uint32_t *px = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    for (int i = 0; i < w * h; i++) px[i] = colour;
    munmap(px, size);
    xcb_pixmap_t pix = xcb_generate_id(c);
    xcb_generic_error_t *e = xcb_request_check(c,        // xcb closes fd
        xcb_dri3_pixmap_from_buffer_checked(c, pix, win, size, w, h, w * 4,
                                            24, 32, fd));
    if (e) { puts("borrow: no dri3 pixmap"); exit(1); }
    return pix;
}

static void settle(void)                    // frame has drawn what it got
{
    free(xcb_get_input_focus_reply(c, xcb_get_input_focus(c), NULL));
    usleep(200000);
    xcb_generic_event_t *ev;
    while ((ev = xcb_poll_for_event(c))) {
        uint8_t *b = (uint8_t *)ev;
        if ((b[0] & 0x7f) == 35 && *(uint16_t *)(b + 8) == 2 && idles < 16)
            idle_of[idles++] = *(uint32_t *)(b + 24);    // IdleNotify
        free(ev);
    }
}

static int back(xcb_pixmap_t p)             // times this buffer came back
{
    int n = 0;
    for (int i = 0; i < idles; i++) n += idle_of[i] == p;
    return n;
}

static void present(xcb_pixmap_t p, uint32_t serial)
{
    xcb_present_pixmap(c, win, p, serial, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, NULL);
    settle();
}

static uint32_t pixel(void)
{
    xcb_get_image_reply_t *r = xcb_get_image_reply(c,
        xcb_get_image(c, XCB_IMAGE_FORMAT_Z_PIXMAP, root, X + 10, Y + 10, 1, 1, ~0u), NULL);
    if (!r) return 0xdead;
    uint32_t v = *(uint32_t *)xcb_get_image_data(r) & 0xffffff;
    free(r);
    return v;
}

static void size(int w, int h)
{
    uint32_t wh[2] = { w, h };
    xcb_configure_window(c, win, XCB_CONFIG_WINDOW_WIDTH | XCB_CONFIG_WINDOW_HEIGHT, wh);
    settle();
}

int main(void)
{
    c = xcb_connect(NULL, NULL);
    if (xcb_connection_has_error(c)) { puts("borrow: no display"); return 1; }
    xcb_screen_t *s = xcb_setup_roots_iterator(xcb_get_setup(c)).data;
    root = s->root;
    void *v = xcb_dri3_query_version_reply(c, xcb_dri3_query_version(c, 1, 2), NULL);
    if (!v) { puts("borrow: no dri3"); return 1; }
    free(v);

    win = xcb_generate_id(c);
    xcb_create_window(c, s->root_depth, win, root, X, Y, W, H, 0,
                      XCB_WINDOW_CLASS_INPUT_OUTPUT, s->root_visual, 0, NULL);
    xcb_present_select_input(c, xcb_generate_id(c), win, 4);   // IdleNotify
    xcb_map_window(c, win);
    settle();

    xcb_pixmap_t a = buffer(W, H, 0x00ff00), b = buffer(W, H, 0xffff00);
    present(a, 1);                          // frame keeps a
    printf("first %06x back %d, ", pixel(), back(a));
    present(b, 2);                          // a comes back, frame keeps b
    printf("next %06x back %d %d, ", pixel(), back(a), back(b));

    size(W + 8, H);                         // the window takes its own memory
    printf("resized %06x back %d, ", pixel(), back(b));

    xcb_pixmap_t p = buffer(W, H, 0x0000ff);   // smaller than the window:
    present(p, 3);                             // a plain copy, back at once
    printf("plain %06x back %d, ", pixel(), back(p));

    size(W, H);
    xcb_pixmap_t d = buffer(W, H, 0xff0000);
    present(d, 4);
    xcb_free_pixmap(c, d);                  // freed while frame shows it
    settle();
    printf("freed %06x back %d, ", pixel(), back(d));

    xcb_pixmap_t e = buffer(W, H, 0xffffff);
    present(e, 5);
    xcb_destroy_window(c, win);             // closed while frame shows e
    settle();
    win = xcb_generate_id(c);
    xcb_create_window(c, s->root_depth, win, root, X, Y, W, H, 0,
                      XCB_WINDOW_CLASS_INPUT_OUTPUT, s->root_visual, 0, NULL);
    xcb_present_select_input(c, xcb_generate_id(c), win, 4);
    xcb_map_window(c, win);
    present(a, 6);                          // a plain window, a again
    present(b, 7);
    printf("new window %06x back %d\n", pixel(), back(a));
    return 0;
}
