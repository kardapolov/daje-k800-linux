/* SPDX-License-Identifier: GPL-2.0-or-later */
#include <fcntl.h>
#include <linux/fb.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <unistd.h>

#define __maybe_unused __attribute__((unused))
#include "video_font_data.h"

/* Read plain text from stdin. Keep it bounded to one visible framebuffer. */
int main(void) {
    int fd = open("/dev/graphics/fb0", O_RDWR);
    if (fd < 0) fd = open("/dev/fb0", O_RDWR);
    if (fd < 0) return 1;
    struct fb_var_screeninfo v;
    struct fb_fix_screeninfo f;
    if (ioctl(fd, FBIOGET_VSCREENINFO, &v) || ioctl(fd, FBIOGET_FSCREENINFO, &f))
        return 1;
    if (f.type != FB_TYPE_PACKED_PIXELS || f.visual != FB_VISUAL_TRUECOLOR ||
        (v.bits_per_pixel != 16 && v.bits_per_pixel != 24 && v.bits_per_pixel != 32))
        return 1;
    unsigned bytes = v.bits_per_pixel / 8;
    if (v.xres < 100 || v.yres < 100 || v.xres > 4096 || v.yres > 4096 ||
        ((uint64_t)v.xoffset + v.xres) * bytes > f.line_length ||
        ((uint64_t)v.yoffset + v.yres) * f.line_length > f.smem_len)
        return 1;
    unsigned scale = (v.xres >= 800 && v.yres >= 540) ? 2 : 1;
    unsigned cw = VIDEO_FONT_WIDTH * scale, ch = VIDEO_FONT_HEIGHT * scale;
    unsigned cols = (v.xres - 16) / cw, rows = (v.yres - 16) / ch;
    unsigned char page[256][512];
    memset(page, ' ', sizeof page);
    unsigned row = 0, col = 0;
    int c;
    while (row < rows && (c = getchar()) != EOF) {
        if (c == '\r') continue;
        if (c == '\n') { ++row; col = 0; continue; }
        if (col == cols) { ++row; col = 0; }
        if (row < rows) page[row][col++] = (c >= 32 && c < 127) ? c : ' ';
    }
    uint8_t *map = mmap(NULL, f.smem_len, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (map == MAP_FAILED) return 1;
    uint32_t bg = 0;
    if (v.transp.length && v.transp.length <= 8 && v.transp.offset + v.transp.length <= 32)
        bg = ((1U << v.transp.length) - 1) << v.transp.offset;
    for (unsigned y = 0; y < v.yres; ++y) {
        uint8_t *dst = map + ((size_t)y + v.yoffset) * f.line_length + (size_t)v.xoffset * bytes;
        for (unsigned x = 0; x < v.xres; ++x) {
            uint32_t pixel = bg;
            if (x >= 8 && y >= 8 && (x-8)/cw < cols && (y-8)/ch < rows) {
                unsigned glyph = page[(y-8)/ch][(x-8)/cw];
                unsigned bits = video_fontdata[glyph * VIDEO_FONT_HEIGHT + ((y-8)%ch)/scale];
                if (bits & (0x80U >> (((x-8)%cw)/scale))) pixel = UINT32_MAX;
            }
            memcpy(dst + (size_t)x * bytes, &pixel, bytes);
        }
    }
    ioctl(fd, FBIOBLANK, FB_BLANK_UNBLANK);
    munmap(map, f.smem_len);
    close(fd);
    return 0;
}
