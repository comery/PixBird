# Test assets

PixBird's automated tests generate their own JPEG/PNG test photos into `test-assets/generated/`
(git-ignored; run `./scripts/make_test_assets.sh`). The generated files are not committed.

Personal camera files (RAW, DxO/exported comparison JPEGs, sidecars) are deliberately **not**
part of this public repository. To exercise the experimental LibRaw/Bayer CLI, put your own
RAW file here and run:

```bash
PixBird your-photo.ARW --export out.jpg --raw-bayer --preset clean
```
