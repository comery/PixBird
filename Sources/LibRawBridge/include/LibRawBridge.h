#ifndef PIXBIRD_LIBRAW_BRIDGE_H
#define PIXBIRD_LIBRAW_BRIDGE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct PbRaw PbRaw;

typedef struct {
    int width;
    int height;
    int colors;
    int black;
    int maximum;
    int filters;
    char cdesc[5];
    float cam_mul[4];
    float pre_mul[4];
    float rgb_cam[3][4];
    float cam_xyz[4][3];
} PbRawInfo;

PbRaw *pb_raw_open(const char *path);
void pb_raw_close(PbRaw *handle);
int pb_raw_info(PbRaw *handle, PbRawInfo *out);
const uint16_t *pb_raw_bayer(PbRaw *handle);
int pb_raw_apply_bayer(PbRaw *handle, const uint16_t *bayer, int width, int height);
/* Returns a malloc'd RGB8 buffer (w*h*3). Caller frees with pb_raw_free. */
unsigned char *pb_raw_process(PbRaw *handle, int half_size, int *out_width, int *out_height);
void pb_raw_free(unsigned char *buffer);
const char *pb_raw_last_error(PbRaw *handle);

#ifdef __cplusplus
}
#endif
#endif
