#include <libraw/libraw.h>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

static bool writePPM(const char* path, const ushort* rgb, int w, int h) {
    FILE* f = fopen(path, "wb");
    if (!f) return false;
    fprintf(f, "P6\n%d %d\n255\n", w, h);
    for (int i = 0; i < w * h; ++i) {
        unsigned char p[3] = {(unsigned char)(rgb[i*3]/257), (unsigned char)(rgb[i*3+1]/257), (unsigned char)(rgb[i*3+2]/257)};
        fwrite(p, 1, 3, f);
    }
    fclose(f);
    return true;
}

int main(int argc, char** argv) {
    if (argc < 3) { fprintf(stderr, "usage: raw_tool <raw> <outdir> [denoised_bayer.bin]\n"); return 2; }
    const char* path = argv[1];
    const char* outdir = argv[2];
    LibRaw raw;
    int rc = raw.open_file(path);
    if (rc != LIBRAW_SUCCESS) { fprintf(stderr, "open %d %s\n", rc, libraw_strerror(rc)); return 1; }
    rc = raw.unpack();
    if (rc != LIBRAW_SUCCESS) { fprintf(stderr, "unpack %d %s\n", rc, libraw_strerror(rc)); return 1; }
    auto& S = raw.imgdata.sizes;
    auto& C = raw.imgdata.color;
    auto& I = raw.imgdata.idata;
    int w = S.raw_width, h = S.raw_height;
    printf("width %d height %d colors %d black %d maximum %d\n", w, h, I.colors, C.black, C.maximum);
    printf("cam_mul %.4f %.4f %.4f %.4f\n", C.cam_mul[0], C.cam_mul[1], C.cam_mul[2], C.cam_mul[3]);
    printf("cfa %d %d %d %d\n", I.cdesc[0], I.cdesc[1], I.cdesc[2], I.cdesc[3]);
    printf("rgb_cam");
    for (int r = 0; r < 3; ++r) for (int c = 0; c < 3; ++c) printf(" %.4f", C.rgb_cam[r][c]);
    printf("\n");
    ushort* img = raw.imgdata.rawdata.raw_image;
    if (!img) { fprintf(stderr, "no raw image\n"); return 1; }
    char bayerPath[2048];
    snprintf(bayerPath, sizeof(bayerPath), "%s/bayer.raw", outdir);
    FILE* bf = fopen(bayerPath, "wb");
    if (!bf) { fprintf(stderr, "cannot write bayer\n"); return 1; }
    fwrite(img, sizeof(ushort), (size_t)w * h, bf);
    fclose(bf);
    if (argc >= 4) {
        FILE* df = fopen(argv[3], "rb");
        if (df) {
            std::vector<ushort> buf((size_t)w * h);
            fread(buf.data(), sizeof(ushort), buf.size(), df);
            fclose(df);
            memcpy(img, buf.data(), buf.size() * sizeof(ushort));
            printf("applied denoised bayer\n");
        }
    }
    rc = raw.dcraw_process();
    if (rc != LIBRAW_SUCCESS) { fprintf(stderr, "process %d %s\n", rc, libraw_strerror(rc)); return 1; }
    int err = 0;
    libraw_processed_image_t* out = raw.dcraw_make_mem_image(&err);
    if (!out) { fprintf(stderr, "make image %d\n", err); return 1; }
    char ppmPath[2048];
    snprintf(ppmPath, sizeof(ppmPath), "%s/out.ppm", outdir);
    bool ok = false;
    if (out->type == LIBRAW_IMAGE_BITMAP && out->colors == 3 && out->bits == 8) {
        FILE* pf = fopen(ppmPath, "wb");
        if (pf) {
            fprintf(pf, "P6\n%d %d\n255\n", out->width, out->height);
            fwrite(out->data, 1, (size_t)out->width * out->height * 3, pf);
            fclose(pf);
            ok = true;
        }
    }
    raw.dcraw_clear_mem(out);
    if (!ok) { fprintf(stderr, "write ppm failed\n"); return 1; }
    printf("wrote %s\n", ppmPath);
    return 0;
}
