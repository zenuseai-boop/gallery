# Mochi Gallery — Production Git-Ready Release

Personal **Soft Fluid Glass** Gallery App for Android & iOS with real native Android MediaStore integration, 120fps optimized glass physics, AI Cleanup, 3D Stacked Album Deck, Secret Swipe-Hold Hidden Vault & Trash, and Built-in Pro Photo Studio.

## Key Features
* **120fps Optimized Soft Fluid Glass** — Preserves the exact Soft Fluid optical glass design (crisp top/bottom light rim, tight soft side rim, full-panel optical light response & reactive pointer rim) with zero-rebuild `ValueNotifier` rim painting, `RepaintBoundary` isolation, and a fast 5-tap Impeller GLSL shader (`shaders/liquid_glass.frag`).
* **Real Device Photos & Videos (`MainActivity.kt`)** — Native Android `MediaStore` scanner with LRU hardware thumbnail caching, real `WallpaperManager` wallpaper apply, native Android `FileProvider` Share Sheet, real `PdfDocument` export (`Documents/MochiGallery/`), real `Pictures/MochiGallery/` Photo Editor export, private internal `hidden_vault` storage, and Android 11+ safe `MediaStore.createDeleteRequest`.
* **Dynamic Album Thumbnails** — Every album displays its actual topmost/newest photo (empty albums show a clean frosted placeholder); Hidden Vault always displays a dedicated frosted Lock Thumbnail.
* **Secret Gestures** — Pull down & hold at the top to unlock **Hidden Album** (4-digit PIN, default `1234`); pull up & hold at the bottom to open **Trash Bin** (30-day safe recovery + permanent delete confirmation).
* **Full Gallery Suite** — Collections (`Memories`, `Pinned`, `Albums`, `Featured Photos`), Smart AI Analysis (`Duplicates`, `Suggested Clean`, `Work Files`, `Videos`), 120Hz 3D Vertical Stacked Album Deck, `Sort by / View / Filter / Appearance / Vault PIN` 3-dot glass popover, Multi-Select Icon Bar (`Share | Cancel | Add to album | Delete`) + `Select All`, Minimalist Video Player Bar, and Compact Pro Photo Editor.

## Build & GitHub Release
```bash
unzip mochi_gallery_git_release.zip
cd mochi_gallery

# Local build / run on Android phone:
chmod +x tool/bootstrap.sh
./tool/bootstrap.sh
flutter run
# Or build Release APK:
flutter build apk --release

# Push to GitHub & publish Release APK automatically:
git init -b main
git add .
git commit -m "Release Mochi Gallery v1.0.0"
git remote add origin https://github.com/zenuseai-boop/<your-repo-name>.git
git push -u origin main
git tag v1.0.0 && git push origin v1.0.0
```
