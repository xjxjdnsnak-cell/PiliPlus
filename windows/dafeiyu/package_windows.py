"""Package our release AOT and worker with the matching PiliPlus Windows native host.

First build against the Flutter SDK and material_ui patches from tag 2.2.1:
flutter assemble --output=build/dafeiyu-aot -dTargetPlatform=windows-x64 -dBuildMode=release release_bundle_windows-x64_assets
Run this script with x64 CPython 3.12 on Windows. Pass the original 2.2.1+5655
portable zip, build/dafeiyu-aot, and a fresh output directory. To exercise the
widget and inference tests, point DAFEIYU_RUNTIME at the packaged dafeiyu
directory, then run flutter test test/dafeiyu_windows_test.dart.
"""

import argparse
import hashlib
import shutil
import subprocess
import sys
import tempfile
import urllib.request
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
BASE_DIGEST = "691913799339c6935ecb86910843feb417cda213d5be23ad0e9841eb2e67de06"
PYTHON_DIGEST = "0d57bb6cb078b74d23dbfe91f77d6780d45bed328911609f1f7ee2ba1606bf44"
PYTHON_URL = "https://www.python.org/ftp/python/3.12.7/python-3.12.7-embed-amd64.zip"
WHEELS = ["numpy==2.4.4", "onnxruntime==1.24.3", "tokenizers==0.22.2",
          "flatbuffers==25.12.19", "packaging==26.4"]


def extract(archive, digest, destination):
    with archive.open("rb") as stream:
        if hashlib.file_digest(stream, "sha256").hexdigest() != digest:
            raise ValueError(f"Unexpected SHA-256 for {archive}")
    with zipfile.ZipFile(archive) as source:
        source.extractall(destination)


def package(base, bundle, output, embed):
    aot = bundle / "windows/app.so"
    if not aot.is_file() or aot.stat().st_size < 1024:
        raise ValueError(f"Missing AOT application: {aot}")
    output.mkdir(parents=True, exist_ok=False)
    with tempfile.TemporaryDirectory(dir=output) as tmp:
        stage = Path(tmp)
        extract(base, BASE_DIGEST, stage)
        app = stage / "PiliPlus-Win"
        shutil.copyfile(aot, app / "data/app.so")
        shutil.copytree(bundle / "flutter_assets", app / "data/flutter_assets", dirs_exist_ok=True)
        shutil.copyfile(HERE.parents[1] / "LICENSE", app / "LICENSE")
        worker = app / "dafeiyu"
        shutil.copytree(HERE / "model", worker / "model", ignore=shutil.ignore_patterns(".gitattributes"))
        shutil.copyfile(HERE / "worker.py", worker / "worker.py")
        if embed is None:
            embed = stage / "embed.zip"
            urllib.request.urlretrieve(PYTHON_URL, embed)
        python = worker / "python"
        extract(embed, PYTHON_DIGEST, python)
        (python / "python312._pth").write_text(
            "python312.zip\n.\nsite-packages\nimport site\n", encoding="ascii"
        )
        subprocess.run([
            sys.executable, "-m", "pip", "--isolated", "install",
            "--index-url", "https://pypi.org/simple", "--no-deps", "--no-compile",
            "--only-binary=:all:", "--target", str(python / "site-packages"), *WHEELS
        ], check=True)
        subprocess.run([python / "python.exe", "-I", "-B", worker / "worker.py"],
                       input=b'[""]\n', check=True, stdout=subprocess.PIPE)
        archive = shutil.make_archive(str(output / "PiliPlus-Dafeiyu-2.2.1-Windows-x64"),
                                      "zip", stage, app.name)
        app.rename(output / app.name)
        print(archive)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("base", type=Path)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--embed", type=Path)
    args = parser.parse_args()
    package(args.base, args.bundle, args.output, args.embed)
