#!/bin/bash
set -euo pipefail
app=build/Payload/Edocrates.app
mkdir -p "$app"
export DEVELOPER_DIR="$(python3 - <<'PY'
import glob,re
from pathlib import Path
paths=[p for p in glob.glob('/Applications/Xcode_*.app') if re.search(r'Xcode_(26|27)[.0-9]*\.app --sdk iphoneos --show-sdk-path)
xcrun --sdk iphoneos swiftc -swift-version 5 -parse-as-library -O -target arm64-apple-ios16.0 -sdk "$sdk" -Xlinker -rpath -Xlinker /usr/lib/swift -Xlinker -rpath -Xlinker @executable_path/Frameworks Sources/Campus.swift -o "$app/Edocrates"
python3 - <<'PY'
import plistlib
from pathlib import Path
from subprocess import check_output
target=Path('build/Payload/Edocrates.app')
info=dict(CFBundleIdentifier='jp.xelaods.edocrates', CFBundleName='Edocrates', CFBundleDisplayName='エドクラテス', CFBundleExecutable='Edocrates',CFBundleInfoDictionaryVersion='6.0',CFBundlePackageType='APPL',CFBundleShortVersionString='3.0.0',CFBundleVersion='4',MinimumOSVersion='16.0',LSRequiresIPhoneOS=True,UIDeviceFamily=[1],CFBundleSupportedPlatforms=['iPhoneOS'],UILaunchScreen={},UIApplicationSceneManifest={'UIApplicationSupportsMultipleScenes':False},UIRequiredDeviceCapabilities=['arm64'],UISupportedInterfaceOrientations=['UIInterfaceOrientationPortrait','UIInterfaceOrientationLandscapeLeft','UIInterfaceOrientationLandscapeRight'])
# Use the university's published compact logo. Resolve its current revision first.
import re, urllib.request, urllib.parse, html
from subprocess import run
root='https://edocrates.edogawa-u.ac.jp/'
page=urllib.request.urlopen(root,timeout=30).read().decode('utf-8','replace')
sources=[html.unescape(s) for s in re.findall(r'<img[^>]+src=["\']([^"\']+)',page,re.I)]
logo=next((s for s in sources if 'logocompact' in s or 'edocla_logo' in s),root+'pluginfile.php/1/core_admin/logocompact/0x35/1709167034/edocla_logo03.png')
url=urllib.parse.urljoin(root,logo)
assert urllib.parse.urlparse(url).hostname=='edocrates.edogawa-u.ac.jp'
Path('build/logo').write_bytes(urllib.request.urlopen(url,timeout=30).read())
for n,suffix in [(120,'@2x'),(180,'@3x')]:
    out=str(target/('AppIcon60'+suffix+'.png'))
    run(['sips','-s','format','png','-Z',str(n),'build/logo','--out',out],check=True)
    run(['sips','--padToHeightWidth',str(n),str(n),'--padColor','FFFFFF',out],check=True)
info['CFBundleIcons']={'CFBundlePrimaryIcon':{'CFBundleIconFiles':['AppIcon60']}}
(target/'Info.plist').write_bytes(plistlib.dumps(info))
PY
if codesign -dv "$app/Edocrates" 2>/dev/null; then codesign --remove-signature "$app/Edocrates"; fi
plutil -lint "$app/Info.plist"
file "$app/Edocrates" | grep arm64
(cd build && zip -qr Edocrates.ipa Payload && unzip -tq Edocrates.ipa)

# Exercise a cold launch using the same sources, app metadata and resources.
if [[ "${CI:-}" == "true" ]]; then
    udid=$(xcrun simctl list devices available -j | python3 -c 'import json,sys; devices=json.load(sys.stdin)["devices"]; print(next(d["udid"] for runtime,items in reversed(list(devices.items())) if ".iOS-" in runtime for d in items if d["name"].startswith("iPhone")))')
    xcrun simctl boot "$udid" || xcrun simctl list devices booted | grep -F "$udid"
    xcrun simctl bootstatus "$udid" -b
    sim=build/simulator/Edocrates.app
    mkdir -p build/simulator
    ditto "$app" "$sim"
    xcrun --sdk iphonesimulator swiftc -swift-version 5 -parse-as-library -O -target "$(uname -m)-apple-ios16.0-simulator" -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" -Xlinker -rpath -Xlinker /usr/lib/swift Sources/Campus.swift -o "$sim/Edocrates"
    /usr/libexec/PlistBuddy -c 'Set :CFBundleSupportedPlatforms:0 iPhoneSimulator' "$sim/Info.plist"
    codesign -fs - "$sim"
    xcrun simctl install "$udid" "$sim"
    for attempt in 1 2; do
        launch=$(xcrun simctl launch "$udid" jp.xelaods.edocrates)
        pid=${launch##*: }
        [[ "$pid" =~ ^[0-9]+$ ]]
        sleep 8
        ps -p "$pid" -o command= | grep -F '/Edocrates.app/Edocrates'
        xcrun simctl terminate "$udid" jp.xelaods.edocrates
    done
fi
,p)]
if not paths: raise SystemExit('An Xcode 26 or newer stable SDK is required')
print(str(Path(max(paths,key=lambda p:tuple(map(int,re.findall(r'\d+',p))))) / 'Contents/Developer'))
PY
)"
sdk=$(xcrun --sdk iphoneos --show-sdk-path)
xcrun --sdk iphoneos swiftc -swift-version 5 -parse-as-library -O -target arm64-apple-ios16.0 -sdk "$sdk" -Xlinker -rpath -Xlinker /usr/lib/swift -Xlinker -rpath -Xlinker @executable_path/Frameworks Sources/Campus.swift -o "$app/Edocrates"
python3 - <<'PY'
import plistlib
from pathlib import Path
from subprocess import check_output
target=Path('build/Payload/Edocrates.app')
info=dict(CFBundleIdentifier='jp.xelaods.edocrates', CFBundleName='Edocrates', CFBundleDisplayName='エドクラテス', CFBundleExecutable='Edocrates',CFBundleInfoDictionaryVersion='6.0',CFBundlePackageType='APPL',CFBundleShortVersionString='2.0.1',CFBundleVersion='3',MinimumOSVersion='16.0',LSRequiresIPhoneOS=True,UIDeviceFamily=[1],CFBundleSupportedPlatforms=['iPhoneOS'],UILaunchScreen={},UIApplicationSceneManifest={'UIApplicationSupportsMultipleScenes':False},UIRequiredDeviceCapabilities=['arm64'],UISupportedInterfaceOrientations=['UIInterfaceOrientationPortrait','UIInterfaceOrientationLandscapeLeft','UIInterfaceOrientationLandscapeRight'])
# Use the university's published compact logo. Resolve its current revision first.
import re, urllib.request, urllib.parse, html
from subprocess import run
root='https://edocrates.edogawa-u.ac.jp/'
page=urllib.request.urlopen(root,timeout=30).read().decode('utf-8','replace')
sources=[html.unescape(s) for s in re.findall(r'<img[^>]+src=["\']([^"\']+)',page,re.I)]
logo=next((s for s in sources if 'logocompact' in s or 'edocla_logo' in s),root+'pluginfile.php/1/core_admin/logocompact/0x35/1709167034/edocla_logo03.png')
url=urllib.parse.urljoin(root,logo)
assert urllib.parse.urlparse(url).hostname=='edocrates.edogawa-u.ac.jp'
Path('build/logo').write_bytes(urllib.request.urlopen(url,timeout=30).read())
for n,suffix in [(120,'@2x'),(180,'@3x')]:
    out=str(target/('AppIcon60'+suffix+'.png'))
    run(['sips','-s','format','png','-Z',str(n),'build/logo','--out',out],check=True)
    run(['sips','--padToHeightWidth',str(n),str(n),'--padColor','FFFFFF',out],check=True)
info['CFBundleIcons']={'CFBundlePrimaryIcon':{'CFBundleIconFiles':['AppIcon60']}}
(target/'Info.plist').write_bytes(plistlib.dumps(info))
PY
if codesign -dv "$app/Edocrates" 2>/dev/null; then codesign --remove-signature "$app/Edocrates"; fi
plutil -lint "$app/Info.plist"
file "$app/Edocrates" | grep arm64
(cd build && zip -qr Edocrates.ipa Payload && unzip -tq Edocrates.ipa)

# Exercise a cold launch using the same sources, app metadata and resources.
if [[ "${CI:-}" == "true" ]]; then
    udid=$(xcrun simctl list devices available -j | python3 -c 'import json,sys; devices=json.load(sys.stdin)["devices"]; print(next(d["udid"] for runtime,items in reversed(list(devices.items())) if ".iOS-" in runtime for d in items if d["name"].startswith("iPhone")))')
    xcrun simctl boot "$udid" || xcrun simctl list devices booted | grep -F "$udid"
    xcrun simctl bootstatus "$udid" -b
    sim=build/simulator/Edocrates.app
    mkdir -p build/simulator
    ditto "$app" "$sim"
    xcrun --sdk iphonesimulator swiftc -swift-version 5 -parse-as-library -O -target "$(uname -m)-apple-ios16.0-simulator" -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" -Xlinker -rpath -Xlinker /usr/lib/swift Sources/Campus.swift -o "$sim/Edocrates"
    /usr/libexec/PlistBuddy -c 'Set :CFBundleSupportedPlatforms:0 iPhoneSimulator' "$sim/Info.plist"
    codesign -fs - "$sim"
    xcrun simctl install "$udid" "$sim"
    for attempt in 1 2; do
        launch=$(xcrun simctl launch "$udid" jp.xelaods.edocrates)
        pid=${launch##*: }
        [[ "$pid" =~ ^[0-9]+$ ]]
        sleep 8
        ps -p "$pid" -o command= | grep -F '/Edocrates.app/Edocrates'
        xcrun simctl terminate "$udid" jp.xelaods.edocrates
    done
fi
