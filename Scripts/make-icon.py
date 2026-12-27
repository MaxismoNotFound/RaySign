#!/usr/bin/env python3
"""Compiles "RaySign Icon.icon" into the files the xtool build ships. Run it after changing the icon:

    wsl -d RaySign -u root -- python3 Scripts/make-icon.py

It uses accord (https://github.com/MiloLug/dine-accord), a replacement for Apple's actool, and works
around three faults of accord 2.4.0, described where each is handled. See docs/BUILDING.md.
"""
import json, os, pathlib, shutil, struct, subprocess, sys, tempfile

project = pathlib.Path(__file__).resolve().parent.parent
source = project / "RaySign Icon.icon"
output = project / "App/Resources/Icon"
flat = project / "App/Resources/Assets.xcassets/AppIcon.appiconset"
accord = sys.argv[1] if len(sys.argv) > 1 else shutil.which("accord") or "/opt/accord-build/inst/bin/accord"

# Fault 1: accord drops a layer colour given by name, such as "system-light", so colours are written out.
# Fault 2: it finds a colour again by its value rounded to three decimals, so the orange must differ
# from the background's.
white = {"linear-gradient": ["gray:1.00000,1.00000", "gray:0.92500,1.00000"]}
orange = {"linear-gradient": ["srgb:0.95000,0.50000,0.28000,1.00000", "srgb:0.81000,0.36500,0.23000,1.00000"]}
night = {"linear-gradient": ["gray:0.19200,1.00000", "gray:0.07800,1.00000"]}

work = pathlib.Path(tempfile.mkdtemp())
# AppIcon follows the system's appearance. AppIconDark is the "Dark" choice in the app.
for name, light in [("AppIcon", white), ("AppIconDark", orange)]:
    shutil.copytree(source, work / f"{name}.icon")
    path = work / f"{name}.icon/icon.json"
    icon = json.loads(path.read_text())
    [group] = icon["groups"]
    values = {None: light, "dark": orange, "tinted": white}
    specializations = group["layers"][0]["fill-specializations"]
    assert {s.get("appearance") for s in specializations} == set(values), "the layer's colours changed"
    for specialization in specializations:
        specialization["value"] = values[specialization.get("appearance")]
    if name == "AppIconDark":
        icon["fill"] = night
    # Fault 3: with translucency on, accord's flat images (iOS 17 and 18, and signers) lose the glyph.
    # It is compiled off and switched back on in the layers below.
    translucency, shadow = group["translucency"]["value"], group["shadow"]["opacity"]
    assert group["translucency"]["enabled"] and group["shadow"]["kind"] == "neutral"
    group["translucency"]["enabled"] = False
    path.write_text(json.dumps(icon))

shutil.copy(accord, work / "accord")
for item in [work, *work.rglob("*")]:
    os.chmod(item, 0o755)
    shutil.chown(item, "nobody", "nogroup")


def run(*arguments):
    """accord is third-party code: it runs as nobody, with no network and no Windows drives."""
    isolate = ('for drive in /mnt/?; do mount -t tmpfs none "$drive"; done; cd "$0" && exec setpriv --reuid=nobody '
               '--regid=nogroup --clear-groups env -i HOME=/tmp PATH=/usr/bin:/bin ./accord "$@"')
    subprocess.run(["unshare", "--mount", "--net", "sh", "-c", isolate, str(work), *arguments], check=True,
                   stdout=subprocess.DEVNULL)


def build(out, primary, *more):
    run("--compile", out, "--platform", "iphoneos", "--minimum-deployment-target", "17.0",
        "--target-device", "iphone", "--target-device", "ipad", "--output-partial-info-plist", f"{out}/partial.plist",
        "--app-icon", primary, *more, "AppIcon.icon", "AppIconDark.icon")


for out in ["out", "dark", "renders"]:
    (work / out).mkdir()
    shutil.chown(work / out, "nobody", "nogroup")
build("out", "AppIcon", "--alternate-app-icon", "AppIconDark")
build("dark", "AppIconDark", "--alternate-app-icon", "AppIcon")  # only for the alternate's loose PNG
run("extract", "out/Assets.car", "renders")

# A layer's effects: specular, translucency, shadow kind (3 is neutral), shadow opacity.
catalog = (work / "out/Assets.car").read_bytes()
off, on = (struct.pack("<IfIf", 1, value, 3, shadow) for value in (0.0, translucency))
assert catalog.count(off) == 6, "expected two icons in three appearances"
catalog = catalog.replace(off, on)

output.mkdir(exist_ok=True)
(output / "Assets.car").write_bytes(catalog)
for image in ["out/AppIcon60x60@2x.png", "out/AppIcon76x76@2x~ipad.png", "dark/AppIconDark60x60@2x.png"]:
    shutil.copyfile(work / image, output / pathlib.Path(image).name)
for name, pattern in [("icon-light", "AppIcon1024x1024_UIAppearanceAny"), ("icon-dark", "AppIconDark1024x1024_UIAppearanceAny"),
                      ("icon-tinted", "AppIcon1024x1024_ISAppearanceTintable")]:
    [render] = (work / "renders").glob(f"{pattern}*Idiom1*.png")
    shutil.copyfile(render, flat / f"{name}.png")
shutil.rmtree(work)
print("Wrote", output, "and", flat)
