// Windows of many widths at many x: each row must reach the screen as sent.
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <xcb/xcb.h>
int main(void)
{
    xcb_connection_t *c = xcb_connect(NULL, NULL);
    if (xcb_connection_has_error(c)) { puts("rows: no display"); return 1; }
    xcb_screen_t *s = xcb_setup_roots_iterator(xcb_get_setup(c)).data;
    int bad = 0, n = 0;
    enum { H = 3 };
    for (int x = 0; x < 20; x++) for (int w = 250; w < 330; w += 3) {
        xcb_window_t win = xcb_generate_id(c);
        xcb_create_window(c, s->root_depth, win, s->root, x, 40, w, H, 0,
                          XCB_WINDOW_CLASS_INPUT_OUTPUT, s->root_visual, 0, NULL);
        xcb_map_window(c, win);
        xcb_gcontext_t gc = xcb_generate_id(c);
        xcb_create_gc(c, gc, win, 0, NULL);
        uint32_t *px = malloc(w * H * 4);
        for (int i = 0; i < w * H; i++) px[i] = (0x010203u * (i + 7 * x + w)) & 0xffffff;
        xcb_put_image(c, XCB_IMAGE_FORMAT_Z_PIXMAP, win, gc, w, H, 0, 0, 0, s->root_depth, w * H * 4, (uint8_t *)px);
        free(xcb_get_input_focus_reply(c, xcb_get_input_focus(c), NULL));
        usleep(40000);
        xcb_get_image_reply_t *r = xcb_get_image_reply(c,
            xcb_get_image(c, XCB_IMAGE_FORMAT_Z_PIXMAP, s->root, x, 40, w, H, ~0u), NULL);
        uint32_t *got = r ? (uint32_t *)xcb_get_image_data(r) : NULL;
        int ok = got != NULL;
        for (int i = 0; ok && i < w * H; i++) ok = (got[i] & 0xffffff) == px[i];
        bad += !ok; n++;
        free(r); free(px);
        xcb_destroy_window(c, win);
        xcb_free_gc(c, gc);
    }
    printf("rows: %d cases, %d wrong\n", n, bad);
    return 0;
}
