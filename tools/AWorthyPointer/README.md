# A-Worthy Pointer

This optional macOS helper runs separately from A-Worthy Desktop. The Education Logo uses a soft peach fill (`#FEE3D4` in sRGB), navy ink and a light rim. Click with the upper-left curve. The Gold Nib uses its tip.

The helper uses undocumented macOS cursor services. It was tested on macOS 27.2.1. Future macOS versions may change those services. Only the two plain arrow variants are replaced. Text, resizing and custom app cursors keep their usual appearance.

## Build and check

Run this command from the repository root with the private theme prepared.

```sh
./tools/AWorthyPointer/build.sh private-assets/theme "dist/A-Worthy Pointer.app"
```

The first argument supplies `assets/logo-mark.png` (the 96 × 232 mark), `gold-nib-cursor.png` and optionally `GoldNib.icns`. The second argument must be an unused path. The script checks the click point, fill and transparency at all three resolutions before signing. It uses the local A-Worthy signing identity by default. Set `AWORTHY_SIGN_IDENTITY` to select another identity. Building leaves the current cursor unchanged.

## Apply or undo

Move the app to a stable location such as `~/Applications` before choosing a style. A-Worthy Pointer saves the original arrow in `~/Library/Application Support/A-Worthy Pointer/Original.plist` and registers a per-user login job to reapply the selection. Keep this backup private and leave it in place.

To revert, open the helper and select **Restore Original Arrow** before removing or moving the app. This also removes its login item. To inspect the current state without making changes, run the helper executable with `--status`.
