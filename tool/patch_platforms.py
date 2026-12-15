#!/usr/bin/env python3
"""Idempotent platform patcher for Mochi Gallery (Android Gradle + iOS Info.plist & AppIcon)."""
import os
import plistlib
import re
import shutil

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
A = os.path.join(ROOT, "android")


def first(*paths):
    for p in paths:
        if os.path.exists(p):
            return p
    return None


def patch_android_gradle():
    p = first(os.path.join(A, "app", "build.gradle.kts"), os.path.join(A, "app", "build.gradle"))
    if not p:
        print("!! android/app/build.gradle(.kts) not found")
        return
    with open(p, encoding="utf-8") as f:
        s = f.read()
    kts = p.endswith(".kts")
    s = re.sub(r'minSdk(Version)?\s*=?\s*flutter\.minSdkVersion', 'minSdk = 23' if kts else 'minSdkVersion 23', s)
    if "core-ktx" not in s:
        s += (
            '\ndependencies {\n    implementation("androidx.core:core-ktx:1.13.1")\n}\n'
            if kts
            else "\ndependencies {\n    implementation 'androidx.core:core-ktx:1.13.1'\n}\n"
        )
    with open(p, "w", encoding="utf-8") as f:
        f.write(s)
    print("patched", os.path.relpath(p, ROOT))


def patch_ios():
    p = os.path.join(ROOT, "ios", "Runner", "Info.plist")
    if os.path.exists(p):
        with open(p, "rb") as f:
            d = plistlib.load(f)
        d["CFBundleDisplayName"] = "Mochi Gallery"
        d.setdefault("NSPhotoLibraryUsageDescription", "Mochi Gallery needs access to display, organize, and analyze your photos and videos.")
        d.setdefault("NSPhotoLibraryAddUsageDescription", "Mochi Gallery needs permission to save edited photos.")
        d.setdefault("NSCameraUsageDescription", "Capture photos directly into Mochi Gallery.")
        d.setdefault("NSFaceIDUsageDescription", "Unlock your Hidden Vault in Mochi Gallery.")
        with open(p, "wb") as f:
            plistlib.dump(d, f)
        print("patched ios/Runner/Info.plist")

    master_icon = os.path.join(ROOT, "assets", "icon", "app_icon.png")
    iconset = os.path.join(ROOT, "ios", "Runner", "Assets.xcassets", "AppIcon.appiconset")
    if os.path.exists(master_icon) and os.path.isdir(iconset):
        try:
            from PIL import Image
            base = Image.open(master_icon).convert("RGB")
            for fn in os.listdir(iconset):
                if fn.endswith(".png"):
                    fp = os.path.join(iconset, fn)
                    cur = Image.open(fp)
                    sz = cur.size
                    cur.close()
                    base.resize(sz, Image.Resampling.LANCZOS).save(fp, format="PNG", optimize=True)
            print("updated iOS AppIcon.appiconset from assets/icon/app_icon.png")
        except Exception:
            dst_1024 = os.path.join(iconset, "Icon-App-1024x1024@1x.png")
            if os.path.exists(dst_1024):
                shutil.copy(master_icon, dst_1024)
                print("copied 1024x1024 iOS AppIcon")


if __name__ == "__main__":
    patch_android_gradle()
    patch_ios()
