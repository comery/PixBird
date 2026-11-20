#include "LibRawBridge.h"
#include <libraw/libraw.h>
#include <cstdlib>
#include <cstring>
#include <string>

struct PbRaw {
    LibRaw raw;
    std::string lastError;
    int width = 0;
    int height = 0;
    bool unpacked = false;
};

extern "C" PbRaw *pb_raw_open(const char *path) {
    auto *handle = new PbRaw();
    int rc = handle->raw.open_file(path);
    if (rc != LIBRAW_SUCCESS) {
        handle->lastError = libraw_strerror(rc);
        return handle;
    }
    rc = handle->raw.unpack();
    if (rc != LIBRAW_SUCCESS) {
        handle->lastError = libraw_strerror(rc);
        return handle;
    }
    handle->unpacked = true;
    handle->width = handle->raw.imgdata.sizes.raw_width;
    handle->height = handle->raw.imgdata.sizes.raw_height;
    return handle;
}

extern "C" void pb_raw_close(PbRaw *handle) {
    if (!handle) return;
    handle->raw.recycle();
    delete handle;
}

extern "C" int pb_raw_info(PbRaw *handle, PbRawInfo *out) {
    if (!handle || !out || !handle->unpacked) return 0;
    auto &S = handle->raw.imgdata.sizes;
    auto &C = handle->raw.imgdata.color;
    auto &I = handle->raw.imgdata.idata;
    out->width = S.raw_width;
    out->height = S.raw_height;
    out->colors = I.colors;
    out->black = C.black;
    out->maximum = C.maximum;
    out->filters = I.filters;
    out->cdesc[0] = I.cdesc[0]; out->cdesc[1] = I.cdesc[1]; out->cdesc[2] = I.cdesc[2]; out->cdesc[3] = I.cdesc[3]; out->cdesc[4] = 0;
    for (int i = 0; i < 4; ++i) { out->cam_mul[i] = C.cam_mul[i]; out->pre_mul[i] = C.pre_mul[i]; }
    for (int r = 0; r < 3; ++r) for (int c = 0; c < 4; ++c) out->rgb_cam[r][c] = C.rgb_cam[r][c];
    for (int r = 0; r < 4; ++r) for (int c = 0; c < 3; ++c) out->cam_xyz[r][c] = C.cam_xyz[r][c];
    return 1;
}

extern "C" const uint16_t *pb_raw_bayer(PbRaw *handle) {
    if (!handle || !handle->unpacked) return nullptr;
    return handle->raw.imgdata.rawdata.raw_image;
}

extern "C" int pb_raw_apply_bayer(PbRaw *handle, const uint16_t *bayer, int width, int height) {
    if (!handle || !handle->unpacked || !bayer) return 0;
    if (width != handle->width || height != handle->height) return 0;
    uint16_t *target = handle->raw.imgdata.rawdata.raw_image;
    if (!target) return 0;
    std::memcpy(target, bayer, (size_t)width * height * sizeof(uint16_t));
    return 1;
}

extern "C" unsigned char *pb_raw_process(PbRaw *handle, int half_size, int *out_width, int *out_height) {
    if (!handle || !handle->unpacked) return nullptr;
    auto &params = handle->raw.imgdata.params;
    params.half_size = half_size;
    params.output_bps = 8;
    params.output_color = 1;      // sRGB
    params.use_camera_wb = 1;
    params.no_auto_bright = 0;
    params.user_qual = 3;         // AHD
    int rc = handle->raw.dcraw_process();
    if (rc != LIBRAW_SUCCESS) { handle->lastError = libraw_strerror(rc); return nullptr; }
    int err = 0;
    libraw_processed_image_t *image = handle->raw.dcraw_make_mem_image(&err);
    if (!image || err != 0) return nullptr;
    if (image->type != LIBRAW_IMAGE_BITMAP || image->colors != 3 || image->bits != 8) {
        handle->raw.dcraw_clear_mem(image);
        return nullptr;
    }
    size_t bytes = (size_t)image->width * image->height * 3;
    unsigned char *buffer = static_cast<unsigned char *>(std::malloc(bytes));
    if (buffer) {
        std::memcpy(buffer, image->data, bytes);
        *out_width = image->width;
        *out_height = image->height;
    }
    handle->raw.dcraw_clear_mem(image);
    return buffer;
}

extern "C" void pb_raw_free(unsigned char *buffer) { std::free(buffer); }

extern "C" const char *pb_raw_last_error(PbRaw *handle) {
    if (!handle) return "nil handle";
    return handle->lastError.c_str();
}
