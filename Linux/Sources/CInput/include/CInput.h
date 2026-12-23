// The parts of the kernel's input interface that Swift can't import, because they are macros.
#pragma once

#include <fcntl.h>
#include <linux/input.h>
#include <linux/uinput.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

typedef struct {
    uint16_t code;
    int32_t max;
    int32_t resolution;
} mf_axis;

static inline int mf_grab(int fd) { return ioctl(fd, EVIOCGRAB, 1); }

static inline int mf_name(int fd, char *name, int size) { return ioctl(fd, EVIOCGNAME(size), name); }

/// Whether the device can send this event.
static inline bool mf_has(int fd, int type, int code) {
    uint8_t bits[KEY_CNT / 8] = {0};
    if (ioctl(fd, EVIOCGBIT(type, sizeof(bits)), bits) < 0) return false;
    return bits[code / 8] >> (code % 8) & 1;
}

/// Which mouse buttons are down, one bit each. -1 when the device is gone.
static inline int mf_buttons(int fd) {
    uint8_t bits[KEY_CNT / 8] = {0};
    if (ioctl(fd, EVIOCGKEY(sizeof(bits)), bits) < 0) return -1;
    return bits[BTN_LEFT / 8];
}

/// Creates a device in software and returns its file, or -1.
static inline int mf_create(const char *name, uint16_t bus, uint16_t product, const uint16_t *keys, int key_count,
                            const uint16_t *relative, int relative_count, const mf_axis *axes, int axis_count) {
    int fd = open("/dev/uinput", O_WRONLY | O_CLOEXEC);
    if (fd < 0) return -1;
    struct uinput_setup setup = {.id = {.bustype = bus, .vendor = 0x4d46, .product = product}};
    strncpy(setup.name, name, sizeof(setup.name) - 1);
    bool ok = ioctl(fd, UI_SET_EVBIT, EV_KEY) >= 0;
    for (int i = 0; i < key_count; i++) ok = ok && ioctl(fd, UI_SET_KEYBIT, keys[i]) >= 0;
    if (relative_count > 0) ok = ok && ioctl(fd, UI_SET_EVBIT, EV_REL) >= 0;
    for (int i = 0; i < relative_count; i++) ok = ok && ioctl(fd, UI_SET_RELBIT, relative[i]) >= 0;
    if (axis_count > 0)
        ok = ok && ioctl(fd, UI_SET_EVBIT, EV_ABS) >= 0 && ioctl(fd, UI_SET_PROPBIT, INPUT_PROP_POINTER) >= 0 &&
             ioctl(fd, UI_SET_PROPBIT, INPUT_PROP_BUTTONPAD) >= 0;
    for (int i = 0; i < axis_count; i++) {
        struct uinput_abs_setup axis = {
            .code = axes[i].code, .absinfo = {.maximum = axes[i].max, .resolution = axes[i].resolution}};
        ok = ok && ioctl(fd, UI_ABS_SETUP, &axis) >= 0;
    }
    if (ok && ioctl(fd, UI_DEV_SETUP, &setup) >= 0 && ioctl(fd, UI_DEV_CREATE) >= 0) return fd;
    close(fd);
    return -1;
}
