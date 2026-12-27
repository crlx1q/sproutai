#!/usr/bin/env python3
"""Verify the supplied QA APK, not an app pulled from an emulator or device."""
import hashlib
import re
from pathlib import Path
import subprocess
import sys
import tempfile
import zipfile

def report(*args):
    return subprocess.check_output(args, text=True)

def require(condition, context):
    if not condition:
        raise SystemExit("FAIL: " + context)

def code_sections(path):
    # NDK stripping changes symbol/section headers, not executable code or read-only data.
    elf = path.read_bytes()
    sections = {}
    for line in report("readelf", "-SW", path).splitlines():
        m = re.search(r"\[\s*\d+\]\s+(\.text|\.rodata|\.data\.rel\.ro)\s+PROGBITS\s+[0-9a-fA-F]+\s+([0-9a-fA-F]+)\s+([0-9a-fA-F]+)", line)
        if m:
            key, offset, size = m.groups()
            start, length = int(offset, 16), int(size, 16)
            sections[key] = hashlib.sha256(elf[start:start+length]).hexdigest()
    require({".text", ".rodata"} <= set(sections), "missing ELF sections")
    return sections

if len(sys.argv) != 2:
    raise SystemExit("Usage: tools/verify-android.py FILE.apk")
apk = Path(sys.argv[1]).resolve(strict=True)
with apk.open("rb") as source:
    print("SHA-256", hashlib.sha256(source.read()).hexdigest())
sign = report("apksigner", "verify", "--verbose", apk)
require("Verified using v2 scheme (APK Signature Scheme v2): true" in sign,
        "APK Signature Scheme v2 is absent")
print("APK Signature Scheme v2 OK")
# Validate local entry offsets directly (also works with older Android SDK tools).
import struct
with zipfile.ZipFile(apk) as archive, apk.open('rb') as raw:
    for entry in archive.infolist():
        if entry.compress_type != zipfile.ZIP_STORED: continue
        raw.seek(entry.header_offset + 26)
        namesz, extrasz = struct.unpack('<HH', raw.read(4))
        pos = entry.header_offset + 30 + namesz + extrasz
        require(pos % (16384 if entry.filename.endswith('.so') else 4) == 0, entry.filename + ' unaligned')
print("ZIP alignment 16KiB OK")
info = report("aapt", "dump", "badging", apk)
for line in info.splitlines():
    if line.startswith(("package:", "sdkVersion:", "targetSdkVersion:", "launchable-activity:", "native-code:", "application-label:")):
        print(line)
require("package: name='com.crlx1q.sproutai.online'" in info and "versionName='2.1.3'" in info,
        "wrong package or version")
require("com.crlx1q.sproutai.MainActivity" in info and "application-label:'Sprout AI Go'" in info,
        "launcher activity or label")
require("application-debuggable" not in info, "unexpected debuggable manifest")
with zipfile.ZipFile(apk) as z, tempfile.TemporaryDirectory() as td:
    require(z.testzip() is None, "bad ZIP CRC")
    libs = {path for path in z.namelist() if path.startswith("lib/") and path.endswith(".so")}
    base = "lib/arm64-v8a/"
    expected = {base + name for name in ("libapp.so", "libflutter.so", "libsprout_core.so")}
    require(expected <= libs and all(path.startswith(base) for path in libs), "native libraries")
    symbols = ["sprout_abi", "sprout_alloc", "sprout_run", "sprout_free"]
    for name in sorted(libs):
        contents = z.read(name)
        file = Path(td) / Path(name).name
        file.write_bytes(contents)
        require("AArch64" in report("readelf", "-h", file), name + ": architecture")
        loads = [int(line.split()[-1], 16) for line in report("readelf", "-lW", file).splitlines()
                 if line.lstrip().startswith("LOAD ")]
        require(loads and all(a >= 16384 for a in loads), name + ": ELF alignment")
        if file.name == "libsprout_core.so":
            source = Path(__file__).resolve().parents[1] / "app/android/app/src/main/jniLibs/arm64-v8a/libsprout_core.so"
            require(code_sections(file) == code_sections(source), "Rust contents differ from the supplied source bundle")
            print("Rust .text, .rodata, .data.rel.ro match the bundled library")
            dyn = report("readelf", "--dyn-syms", "-W", file)
            for symbol in symbols:
                require(re.search(r"\bGLOBAL\s+DEFAULT\s+\d+\s+" + symbol + r"\b", dyn),
                        "missing Rust symbol: " + symbol)
        if file.name == "libapp.so":
            for symbol in symbols + ["libsprout_core.so"]:
                require(symbol.encode() in contents, "Dart AOT not linked to " + symbol)
            aot = Path(__file__).resolve().parents[1] / "app/build/app/intermediates/flutter/release/arm64-v8a/app.so"
            if aot.is_file():
                require(code_sections(file) == code_sections(aot), "Dart contents differ from the AOT build")
                print("Dart .text and .rodata match the local Flutter AOT build")
            print("Default API in AOT:", "https://sproutai.crlx1q.com" if b'https://sproutai.crlx1q.com' in contents else "override")
        print(file.name, "AArch64, ELF 16KiB OK")
        file.unlink()
print("PASS: package structure, native ABI and signing only. No physical-device assertion.")
