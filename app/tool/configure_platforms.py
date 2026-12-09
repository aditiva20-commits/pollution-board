#!/usr/bin/env python3
"""
Adds permissions, names and minimum OS versions to the native projects that
`flutter create --platforms=android,ios,windows .` generates.  Safe to run more than once.

    cd app
    flutter create --platforms=android,ios,windows --org com.pollutionboard --project-name pollution_board .
    python tool/configure_platforms.py
"""
import os
import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parent.parent
# EDITION=photo → the photo-evidence app: own name and own app id, so both apps can be installed side by side.
PHOTO = os.environ.get("EDITION", "video") == "photo"
APP_NAME = "Pollution Board Photo" if PHOTO else "Pollution Board"
IOS_MIN = "15.5"


def edit(path, fn):
    p = ROOT / path
    if not p.exists():
        print(f"skip  {path} (not found)")
        return
    old = p.read_text(encoding="utf-8")
    new = fn(old)
    if new != old:
        p.write_text(new, encoding="utf-8")
        print(f"patch {path}")
    else:
        print(f"ok    {path}")


# ---------------- Android ----------------
ANDROID_PERMS = [
    '<uses-permission android:name="android.permission.INTERNET"/>',
    '<uses-permission android:name="android.permission.CAMERA"/>',
    '<uses-permission android:name="android.permission.RECORD_AUDIO"/>',
    '<uses-permission android:name="android.permission.ACCESS_FINE_LOCATION"/>',
    '<uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION"/>',
    '<uses-permission android:name="android.permission.WAKE_LOCK"/>',
    '<uses-permission android:name="android.permission.BLUETOOTH_SCAN" android:usesPermissionFlags="neverForLocation" xmlns:tools="http://schemas.android.com/tools" tools:targetApi="s"/>',
    '<uses-permission android:name="android.permission.BLUETOOTH_CONNECT"/>',
    '<uses-permission android:name="android.permission.BLUETOOTH" android:maxSdkVersion="30"/>',
    '<uses-permission android:name="android.permission.BLUETOOTH_ADMIN" android:maxSdkVersion="30"/>',
    '<uses-feature android:name="android.hardware.camera" android:required="true"/>',
    '<uses-feature android:name="android.hardware.bluetooth_le" android:required="false"/>',
]


def android_manifest(s):
    missing = [p for p in ANDROID_PERMS if re.search(r'android:name="([^"]+)"', p).group(1) not in s]
    if missing:
        s = re.sub(r"(<manifest[^>]*>)", lambda m: m.group(1) + "\n    " + "\n    ".join(missing), s, count=1)
    s = re.sub(r'android:label="[^"]*"', f'android:label="{APP_NAME}"', s, count=1)
    # Allows http:// servers for testing. Remove for production (use https).
    if "usesCleartextTraffic" not in s:
        s = s.replace("<application", '<application\n        android:usesCleartextTraffic="true"', 1)
    return s


def android_settings(s):
    # Recent plugins need Kotlin 2.x
    return re.sub(r'(id\(?"org\.jetbrains\.kotlin\.android"\)?\s+version\s+")(1\.[0-9.]+)(")', r"\g<1>2.1.20\g<3>", s)


def android_app_gradle(s):
    s = re.sub(r'(applicationId\s*=?\s*")([^"]+?)(?:\.photo)?(")', lambda m: m.group(1) + m.group(2) + (".photo" if PHOTO else "") + m.group(3), s)
    s = s.replace("ndkVersion = flutter.ndkVersion", 'ndkVersion = "27.0.12077973"')
    s = s.replace("ndkVersion flutter.ndkVersion", 'ndkVersion "27.0.12077973"')
    s = re.sub(r"minSdk\s*=\s*flutter\.minSdkVersion", "minSdk = 24", s)
    s = re.sub(r"minSdkVersion\s+flutter\.minSdkVersion", "minSdkVersion 24", s)
    return s


edit("android/app/src/main/AndroidManifest.xml", android_manifest)
for f in ("android/settings.gradle.kts", "android/settings.gradle"):
    edit(f, android_settings)
for f in ("android/app/build.gradle.kts", "android/app/build.gradle"):
    edit(f, android_app_gradle)

# ---------------- iOS ----------------
IOS_KEYS = {
    "NSCameraUsageDescription": "The camera records photos and the sealing video of each sample.",
    "NSMicrophoneUsageDescription": "Audio is recorded with the sealing video as part of the evidence.",
    "NSLocationWhenInUseUsageDescription": "GPS records exactly where each sample was collected.",
    "NSBluetoothAlwaysUsageDescription": "Bluetooth connects to the portable label printer.",
    "NSBluetoothPeripheralUsageDescription": "Bluetooth connects to the portable label printer.",
}


def ios_plist(s):
    add = "".join(f"\t<key>{k}</key>\n\t<string>{v}</string>\n" for k, v in IOS_KEYS.items() if f"<key>{k}</key>" not in s)
    if add:
        i = s.rfind("</dict>")
        s = s[:i] + add + s[i:]
    s = re.sub(r"(<key>CFBundleDisplayName</key>\s*<string>)[^<]*(</string>)", rf"\g<1>{APP_NAME}\g<2>", s)
    return s


def ios_pbx(s):
    s = re.sub(r"IPHONEOS_DEPLOYMENT_TARGET = [0-9.]+;", f"IPHONEOS_DEPLOYMENT_TARGET = {IOS_MIN};", s)
    return re.sub(r"(PRODUCT_BUNDLE_IDENTIFIER = com\.pollutionboard\.pollutionBoard)(?:\.photo)?;", lambda m: m.group(1) + (".photo" if PHOTO else "") + ";", s)


PODFILE = f"""platform :ios, '{IOS_MIN}'
ENV['COCOAPODS_DISABLE_STATS'] = 'true'

project 'Runner', {{
  'Debug' => :debug,
  'Profile' => :release,
  'Release' => :release,
}}

def flutter_root
  generated_xcode_build_settings_path = File.expand_path(File.join('..', 'Flutter', 'Generated.xcconfig'), __FILE__)
  unless File.exist?(generated_xcode_build_settings_path)
    raise "#{{generated_xcode_build_settings_path}} must exist. Run flutter pub get first"
  end
  File.foreach(generated_xcode_build_settings_path) do |line|
    matches = line.match(/FLUTTER_ROOT\\=(.*)/)
    return matches[1].strip if matches
  end
  raise "FLUTTER_ROOT not found in #{{generated_xcode_build_settings_path}}"
end

require File.expand_path(File.join('packages', 'flutter_tools', 'bin', 'podhelper'), flutter_root)

flutter_ios_podfile_setup

target 'Runner' do
  use_frameworks!
  use_modular_headers!
  flutter_install_all_ios_pods File.dirname(File.realpath(__FILE__))
end

post_install do |installer|
  installer.pods_project.targets.each do |target|
    flutter_additional_ios_build_settings(target)
    target.build_configurations.each do |config|
      config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '{IOS_MIN}'
      # permission_handler: compile in only the permissions this app uses
      config.build_settings['GCC_PREPROCESSOR_DEFINITIONS'] ||= ['$(inherited)',
        'PERMISSION_CAMERA=1', 'PERMISSION_MICROPHONE=1', 'PERMISSION_LOCATION=1', 'PERMISSION_BLUETOOTH=1']
    end
  end
end
"""

edit("ios/Runner/Info.plist", ios_plist)
edit("ios/Runner.xcodeproj/project.pbxproj", ios_pbx)
if (ROOT / "ios").exists():
    pod = ROOT / "ios/Podfile"
    if not pod.exists() or "flutter_install_all_ios_pods" not in pod.read_text():
        pod.write_text(PODFILE)
        print("write ios/Podfile")
    else:
        edit("ios/Podfile", lambda s: re.sub(r"^#?\s*platform :ios, '[0-9.]+'", f"platform :ios, '{IOS_MIN}'", s, flags=re.M))

# ---------------- Windows ----------------
edit("windows/runner/main.cpp", lambda s: re.sub(r'L"(pollution_board|Pollution Board(?: Photo)?)"', f'L"{APP_NAME}"', s))
edit("windows/runner/Runner.rc", lambda s: re.sub(r'(VALUE "(?:FileDescription|ProductName)", )"(?:pollution_board|Pollution Board(?: Photo)?)"', rf'\1"{APP_NAME}"', s))

print("done")
