/* K800 first-stage DSU selector. The child only opens framebuffer and input devices. */
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/fb.h>
#include <linux/input.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/statfs.h>
#include <linux/magic.h>
#include <sys/sysmacros.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

enum choice { TIMEOUT, UBUNTU, ANDROID, UNAVAILABLE };

static int64_t milliseconds(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (int64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

/* /dev is carried across first-stage switch_root. Keep this boot's trace in RAM. */
void k800_trace(const char *stage, int detail) {
    int saved = errno;
    int dev = open("/dev", O_RDONLY | O_CLOEXEC | O_DIRECTORY);
    struct statfs fs;
    if (dev >= 0 && !fstatfs(dev, &fs) && fs.f_type == TMPFS_MAGIC) {
        int fd = openat(dev, ".k800-menu-trace", O_WRONLY | O_CLOEXEC | O_NONBLOCK |
                        O_NOFOLLOW | O_CREAT | O_APPEND, 0600);
        struct stat st;
        if (fd >= 0 && !fstat(fd, &st) && S_ISREG(st.st_mode) && !st.st_uid &&
            st.st_nlink == 1 && st.st_size < 4096)
            dprintf(fd, "%lld pid=%ld %s %d\n", (long long)milliseconds(), (long)getpid(), stage, detail);
        if (fd >= 0) close(fd);
    }
    if (dev >= 0) close(dev);
    errno = saved;
}

static bool read_line(const char *path, char *out, size_t cap) {
    FILE *f = fopen(path, "re");
    if (!f) return false;
    bool ok = fgets(out, cap, f) != NULL && strlen(out) < cap - 1;
    fclose(f);
    if (ok) out[strcspn(out, "\r\n")] = 0;
    return ok;
}

/* ueventd need not have populated /dev yet. Resolve the dev_t from sysfs. */
static int open_device(const char *sys, int flags) {
    char numbers[64], dir[] = "/dev/.k800-choice-XXXXXX", path[96];
    unsigned maj, min;
    if (!read_line(sys, numbers, sizeof numbers) || sscanf(numbers, "%u:%u", &maj, &min) != 2)
        return -1;
    if (!mkdtemp(dir)) return -1;
    snprintf(path, sizeof path, "%s/device", dir);
    int fd = -1;
    if (mknod(path, S_IFCHR | 0600, makedev(maj, min)) == 0) {
        fd = open(path, flags | O_CLOEXEC | O_NOFOLLOW);
        unlink(path);
    }
    rmdir(dir);
    return fd;
}

static int open_keys(void) {
    DIR *dir = opendir("/sys/class/input");
    if (!dir) return -1;
    int fd = -1;
    struct dirent *entry;
    while ((entry = readdir(dir))) {
        const char *name = entry->d_name;
        if (strncmp(name, "event", 5) || !name[5] || name[5 + strspn(name + 5, "0123456789")]) continue;
        char path[320], devname[80];
        snprintf(path, sizeof path, "/sys/class/input/%s/device/name", name);
        if (!read_line(path, devname, sizeof devname) || strcmp(devname, "sunxi-keyboard")) continue;
        snprintf(path, sizeof path, "/sys/class/input/%s/dev", name);
        fd = open_device(path, O_RDONLY | O_NONBLOCK);
        if (fd >= 0) break;
    }
    closedir(dir);
    return fd;
}

/* Five-by-seven glyphs for the four fixed labels. */
static const char alphabet[] = " +-/8ABDIKNORSTU0";
static const uint8_t glyph[][7] = {
    {0}, {0,4,4,31,4,4,0}, {0,0,0,31,0,0,0}, {1,2,2,4,8,8,16},
    {14,17,17,14,17,17,14}, {14,17,17,31,17,17,17}, {30,17,17,30,17,17,30},
    {30,17,17,17,17,17,30}, {14,4,4,4,4,4,14}, {17,18,20,24,20,18,17},
    {17,25,25,21,19,19,17}, {14,17,17,17,17,17,14}, {30,17,17,30,20,18,17},
    {15,16,16,14,1,1,30}, {31,4,4,4,4,4,4}, {17,17,17,17,17,17,14},
    {14,17,19,21,25,17,14}
};

static bool draw_menu(int fd) {
    struct fb_var_screeninfo v;
    struct fb_fix_screeninfo f;
    if (ioctl(fd, FBIOGET_VSCREENINFO, &v) || ioctl(fd, FBIOGET_FSCREENINFO, &f) ||
        f.type != FB_TYPE_PACKED_PIXELS || f.visual != FB_VISUAL_TRUECOLOR ||
        (v.bits_per_pixel != 16 && v.bits_per_pixel != 24 && v.bits_per_pixel != 32)) return false;
    unsigned bytes = v.bits_per_pixel / 8;
    uint64_t length = ((uint64_t)v.yoffset + v.yres) * f.line_length;
    if (v.xres < 200 || v.yres < 160 || v.xres > 4096 || v.yres > 4096 ||
        ((uint64_t)v.xoffset + v.xres) * bytes > f.line_length ||
        length > f.smem_len || length > (64U << 20)) return false;
    uint8_t *map = mmap(NULL, length, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (map == MAP_FAILED) return false;
    unsigned scale = v.xres >= 600 && v.yres >= 480 ? 4 : 2;
    const char *lines[] = {"K800", "+  UBUNTU", "-  ANDROID", "8S  UBUNTU"};
    uint32_t bg = 0;
    if (v.transp.length && v.transp.length <= 8 && v.transp.offset <= 32 - v.transp.length)
        bg = ((1U << v.transp.length) - 1) << v.transp.offset;
    for (unsigned y = 0; y < v.yres; y++) {
        uint8_t *row = map + ((size_t)y + v.yoffset) * f.line_length + (size_t)v.xoffset * bytes;
        for (unsigned x = 0; x < v.xres; x++) memcpy(row + x * bytes, &bg, bytes);
    }
    for (unsigned l = 0; l < 4; l++) {
        unsigned left = (v.xres - strlen(lines[l]) * 6 * scale) / 2;
        unsigned top = v.yres / 2 - 22 * scale + l * 12 * scale;
        for (unsigned c = 0; lines[l][c]; c++) {
            const char *g = strchr(alphabet, lines[l][c]);
            if (!g) continue;
            for (unsigned y = 0; y < 7 * scale; y++) {
                uint8_t *row = map + (size_t)(v.yoffset + top + y) * f.line_length;
                for (unsigned x = 0; x < 5 * scale; x++)
                    if (glyph[g - alphabet][y / scale] & (16U >> (x / scale)))
                        memset(row + (v.xoffset + left + c * 6 * scale + x) * bytes, 255, bytes);
            }
        }
    }
    ioctl(fd, FBIOBLANK, FB_BLANK_UNBLANK);
    munmap(map, length);
    return true;
}

static enum choice select_key(int fd) {
    unsigned long held[KEY_MAX / (8 * sizeof(unsigned long)) + 1] = {0};
    if (ioctl(fd, EVIOCGKEY(sizeof held), held) < 0) return UNAVAILABLE;
    const int64_t end = milliseconds() + 8000;
    while (true) {
        int left = (int)(end - milliseconds());
        if (left <= 0) return TIMEOUT;
        struct pollfd p = {fd, POLLIN, 0};
        int rc = poll(&p, 1, left);
        if (rc < 0 && errno == EINTR) continue;
        if (rc == 0) return TIMEOUT;
        if (rc < 0 || !(p.revents & POLLIN)) return UNAVAILABLE;
        struct input_event ev;
        if (read(fd, &ev, sizeof ev) != sizeof ev) return UNAVAILABLE;
        if (ev.type != EV_KEY || (ev.code != KEY_VOLUMEUP && ev.code != KEY_VOLUMEDOWN)) continue;
        unsigned word = ev.code / (8 * sizeof(unsigned long));
        unsigned long bit = 1UL << (ev.code % (8 * sizeof(unsigned long)));
        if (ev.value == 0) held[word] &= ~bit;
        if (ev.value == 1 && !(held[word] & bit))
            return ev.code == KEY_VOLUMEUP ? ANDROID : UBUNTU;
    }
}

static enum choice show(void) {
    int keys = open_keys();
    k800_trace("volume-input", keys < 0 ? -errno : keys);
    if (keys < 0) return UNAVAILABLE;
    int fb = open_device("/sys/class/graphics/fb0/dev", O_RDWR);
    k800_trace("framebuffer", fb < 0 ? -errno : fb);
    enum choice choice = UNAVAILABLE;
    if (fb >= 0 && draw_menu(fb)) {
        k800_trace("drawn", 1);
        choice = select_key(keys);
    }
    k800_trace("input-result", choice);
    if (fb >= 0) close(fb);
    close(keys);
    return choice;
}

bool k800_choose_android(void) {
    char cmd[4096], slot[32];
    k800_trace("selector", 0);
    if (getpid() != 1) return false;
    if (!read_line("/proc/cmdline", cmd, sizeof cmd)) {
        k800_trace("no-cmdline", errno);
        return false;
    }
    if (!read_line("/metadata/gsi/dsu/active", slot, sizeof slot) || strcmp(slot, "dsu")) {
        k800_trace("inactive-slot", errno);
        return false;
    }
    bool normal = false, force = false, k800 = false;
    char *state;
    for (char *option = strtok_r(cmd, " ", &state); option; option = strtok_r(NULL, " ", &state)) {
        normal |= !strcmp(option, "androidboot.mode=normal");
        force |= !strcmp(option, "androidboot.force_normal_boot=1");
        k800 |= !strcmp(option, "androidboot.serialno=" K800_TARGET_SERIAL);
    }
    k800_trace("normal-force-k800", normal + 2 * force + 4 * k800);
    if (!normal || !force || !k800) return false;
    pid_t child = fork();
    if (child < 0) {
        k800_trace("fork-error", errno);
        return false;
    }
    if (!child) _exit(show());
    int status;
    enum choice result = UNAVAILABLE;
    int64_t end = milliseconds() + 10000;
    for (;;) {
        pid_t rc = waitpid(child, &status, WNOHANG);
        if (rc == child) {
            if (WIFEXITED(status)) result = WEXITSTATUS(status);
            break;
        }
        if (rc < 0 && errno != EINTR) {
            k800_trace("wait-error", errno);
            break;
        }
        if (milliseconds() >= end) {
            kill(child, SIGKILL);
            waitpid(child, &status, WNOHANG);
            break;
        }
        usleep(20000);
    }
    const char *labels[] = {"timeout", "ubuntu", "android", "unavailable"};
    k800_trace("decision", result);
    int log = open("/dev/kmsg", O_WRONLY | O_NONBLOCK | O_CLOEXEC);
    if (log >= 0) {
        dprintf(log, "<6>k800-menu: %s\n", (unsigned)result < 4 ? labels[result] : "failed");
        close(log);
    }
    return result == ANDROID;
}

#ifdef K800_PREVIEW
int main(void) { return show(); }
#endif
