"""Build the standalone phone benchmark with the checkout's classifier and UI.

Run python3 tool/song_benchmark/build.py from any directory with Flutter on PATH.
The default Android APK uses the local debug key. Pass --ios on a Mac with
development signing configured to build a release-mode iPhone app.
"""
from pathlib import Path
from tempfile import TemporaryDirectory
import argparse
import hashlib
import io
import tarfile
import json
import plistlib
import shutil
import subprocess

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]


def bundle_android_gpu(android):
    # The upstream Dart build hook rejects the entire APK when one ABI lacks a
    # GPU plugin. Bundle the same verified release only for its two 64-bit ABIs.
    release = "https://github.com/dariyooo/onnxruntime-dart/releases/download/ep-webgpu-v0.3.0"
    library = "libonnxruntime_providers_webgpu.so"
    for abi, digest in {
        "arm64-v8a": "bdb42cc108dde7f395cc7a0a2127872cd5d38cb6ad60ee6765e260cd43e9cc3d",
        "x86_64": "9d27ea12fa31c3908931540c97ab2b74f8e44515a5db854b6ee8521134c36e44",
    }.items():
        data = subprocess.check_output([
            "curl", "--fail", "--silent", "--show-error", "--location", "--max-time", "90",
            f"{release}/webgpu-android-{abi}.tar.gz",
        ])
        if hashlib.sha256(data).hexdigest() != digest:
            raise ValueError(f"Unexpected WebGPU archive checksum for {abi}")
        target = android / "jniLibs" / abi / library
        target.parent.mkdir(parents=True, exist_ok=True)
        with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as archive:
            target.write_bytes(archive.extractfile(library).read())


def prepare(project):
    """Populate a disposable Flutter project with only benchmark inputs."""
    (project / "pubspec.yaml").write_text(
        """name: strnadi
publish_to: none
version: 1.1.0+2
environment:
  sdk: '>=3.12.0 <4.0.0'
dependencies:
  flutter:
    sdk: flutter
  fftea: 1.5.0+1
  onnxruntime_core: 0.1.0+onnxruntime-1.29.0
  onnxruntime_binaries: 1.29.0+1
flutter:
  uses-material-design: true
  assets:
    - assets/models/
    - assets/lang/
"""
    )
    for name in ["main.dart", "benchmark_audio.dart", "benchmark_backend.dart"]:
        shutil.copyfile(HERE / name, project / "lib" / name)
    for relative in [
        "song_analysis/song_analyzer.dart",
        "song_analysis/song_decoder.dart",
        "song_analysis/song_audio.dart",
        "song_analysis/song_browser.dart",
        "recording/audio/wav/segment_file_operations.dart",
        "recording/audio/wav/wav_reader.dart",
    ]:
        target = project / "lib" / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(ROOT / "lib" / relative, target)
    shutil.copytree(ROOT / "assets/models", project / "assets/models", dirs_exist_ok=True)
    lang = project / "assets/lang"
    lang.mkdir(parents=True, exist_ok=True)
    for path in (ROOT / "assets/lang").glob("*.json"):
        data = json.loads(path.read_text())
        strings = {key: data[key] for key in ("songAnalysis", "songBenchmark")}
        (lang / path.name).write_text(json.dumps(strings, ensure_ascii=False))
    ios = project / "ios/Runner"
    if ios.is_dir():
        shutil.copyfile(HERE / "AppDelegate.swift", ios / "AppDelegate.swift")
        plist = ios / "Info.plist"
        settings = plistlib.loads(plist.read_bytes())
        settings["CFBundleDisplayName"] = "Strnadi Benchmark"
        plist.write_bytes(plistlib.dumps(settings, sort_keys=False))
    android = project / "android/app/src/main"
    if android.is_dir():
        bundle_android_gpu(android)
        shutil.copyfile(HERE / "MainActivity.kt", next(android.rglob("MainActivity.kt")))
        manifest = android / "AndroidManifest.xml"
        manifest.write_text(manifest.read_text().replace('android:label="song_benchmark"', 'android:label="Strnadi Benchmark"'))


def build(ios=False):
    platform = "ios" if ios else "android"
    with TemporaryDirectory(prefix="strnadi-song-bench-") as tmp:
        project = Path(tmp) / "song_benchmark"
        subprocess.run(["flutter", "create", "--no-pub", f"--platforms={platform}",
                        "--org", "cz.strnadi.tools", str(project)], check=True)
        prepare(project)
        if ios:
            subprocess.run(["flutter", "build", "ios", "--release"], cwd=project, check=True)
            output = ROOT / "build/song-benchmark-ios/Runner.app"
            output.parent.mkdir(parents=True, exist_ok=True)
            subprocess.run(["ditto", project / "build/ios/iphoneos/Runner.app", output], check=True)
            print(output)
            return
        subprocess.run(["flutter", "build", "apk", "--release"], cwd=project, check=True)
        output = ROOT / "build/strnadi-song-benchmark.apk"
        output.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(project / "build/app/outputs/flutter-apk/app-release.apk", output)
        print(output)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ios", action="store_true")
    build(ios=parser.parse_args().ios)
