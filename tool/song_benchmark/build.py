"""Build the standalone Android benchmark with the checkout's classifier and UI.

Run python3 tool/song_benchmark/build.py from any directory with Flutter on PATH.
The resulting release-mode APK is signed with the local Android debug key.
"""
from pathlib import Path
from tempfile import TemporaryDirectory
import json
import shutil
import subprocess

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]


def prepare(project):
    """Populate a disposable Flutter Android project with only benchmark inputs."""
    (project / "pubspec.yaml").write_text(
        """name: strnadi
publish_to: none
version: 1.0.0+1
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
    for name in ["main.dart", "benchmark_audio.dart"]:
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
    android = project / "android/app/src/main"
    shutil.copyfile(HERE / "MainActivity.kt", next(android.rglob("MainActivity.kt")))
    manifest = android / "AndroidManifest.xml"
    manifest.write_text(manifest.read_text().replace('android:label="song_benchmark"', 'android:label="Strnadi Benchmark"'))


def build():
    with TemporaryDirectory(prefix="strnadi-song-bench-") as tmp:
        project = Path(tmp) / "song_benchmark"
        subprocess.run(["flutter", "create", "--no-pub", "--platforms=android",
                        "--org", "cz.strnadi.tools", str(project)], check=True)
        prepare(project)
        subprocess.run(["flutter", "build", "apk", "--release"], cwd=project, check=True)
        output = ROOT / "build/strnadi-song-benchmark.apk"
        output.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(project / "build/app/outputs/flutter-apk/app-release.apk", output)
        print(output)


if __name__ == "__main__":
    build()
