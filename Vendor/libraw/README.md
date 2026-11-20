# LibRaw (vendored)

This directory vendors LibRaw master for the experimental RAW/Bayer path.

- `include/libraw` — public headers.
- `lib/libraw.a` — static arm64 build used by the `LibRawBridge` SwiftPM target.
- `source/` — complete LibRaw source tree corresponding to the shipped library, so the
  LGPL/CDDL relinking/source-availability requirements can be met by users who redistribute
  the app.
- `LICENSE.LGPL`, `LICENSE.CDDL`, `COPYRIGHT` — upstream licence notices.

Build the static library (macOS arm64) from `source/`:

```bash
cd Vendor/libraw/source
make -f Makefile.dist lib/libraw.a -j8 \
  CXX=clang++ CC=clang CFLAGS="-O3 -I. -DUSE_ZLIB"
cp lib/libraw.a ../lib/libraw.a
```
