#!/bin/bash
set -euo pipefail
app=build/Payload/Edocrates.app
mkdir -p "$app"
sdk=$(xcrun --sdk iphoneos --show-sdk-path)
xcrun --sdk iphoneos swiftc -swift-version 5 -parse-as-library -O -target arm64-apple-ios16.0 -sdk "$sdk" Sources/Campus.swift -o "$app/Edocrates"
python3 - <<'PY'
import plistlib
from pathlib import Path
from subprocess import check_output
target=Path('build/Payload/Edocrates.app')
info=dict(CFBundleIdentifier='jp.xelaods.edocrates', CFBundleName='Edocrates', CFBundleDisplayName='エドクラテス', CFBundleExecutable='Edocrates',CFBundleInfoDictionaryVersion='6.0',CFBundlePackageType='APPL',CFBundleShortVersionString='1.0.0',CFBundleVersion='1',MinimumOSVersion='16.0',LSRequiresIPhoneOS=True,UIDeviceFamily=[1],CFBundleSupportedPlatforms=['iPhoneOS'],UILaunchScreen={},UIRequiredDeviceCapabilities=['arm64'],UISupportedInterfaceOrientations=['UIInterfaceOrientationPortrait','UIInterfaceOrientationLandscapeLeft','UIInterfaceOrientationLandscapeRight'])
# Render the open-book icon at both iPhone scales.
import zlib, struct, math
def distance(x,y,a,b):
    dx,dy=b[0]-a[0],b[1]-a[1]
    t=max(0,min(1,((x-a[0])*dx+(y-a[1])*dy)/(dx*dx+dy*dy)))
    return math.hypot(x-a[0]-t*dx,y-a[1]-t*dy)
lines=[((.19,.29),(.5,.39)),((.5,.39),(.81,.29)),((.19,.29),(.19,.65)),((.19,.65),(.5,.75)),((.5,.75),(.81,.65)),((.81,.65),(.81,.29)),((.5,.39),(.5,.75))]
for n,suffix in [(120,'@2x'),(180,'@3x')]:
    data=bytearray()
    for j in range(n):
        data.append(0)
        for i in range(n):
            d=min(distance((i+.5)/n,(j+.5)/n,a,b) for a,b in lines)
            alpha=max(0,min(1,(.019-d)*n+.5))
            data.extend(round(v+(248-v)*alpha) for v in (23,38+int(17*j/n),62+int(18*j/n)))
    def chunk(k,d): return struct.pack('>I',len(d))+k+d+struct.pack('>I',zlib.crc32(k+d))
    (target/('AppIcon60'+suffix+'.png')).write_bytes(b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',struct.pack('>IIBBBBB',n,n,8,2,0,0,0))+chunk(b'IDAT',zlib.compress(data))+chunk(b'IEND',b''))
info['CFBundleIcons']={'CFBundlePrimaryIcon':{'CFBundleIconFiles':['AppIcon60']}}
(target/'Info.plist').write_bytes(plistlib.dumps(info))
PY
if codesign -dv "$app/Edocrates" 2>/dev/null; then codesign --remove-signature "$app/Edocrates"; fi
plutil -lint "$app/Info.plist"
file "$app/Edocrates" | grep arm64
(cd build && zip -qr Edocrates.ipa Payload && unzip -tq Edocrates.ipa)
