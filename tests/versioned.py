"""Exercise an exact highsd dependency without a tag or registry access."""

import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile


def check(compiler, version):
    repo = Path(__file__).resolve().parents[1]
    with tempfile.TemporaryDirectory(prefix="highsd-") as directory:
        root = Path(directory)
        app = root / "app"
        (app / "source").mkdir(parents=True)
        shutil.copyfile(repo / "tests/consumer/source/app.d", app / "source/app.d")
        manifest = {"name": "versioned-consumer", "dependencies": {"highsd": version}}
        (app / "dub.json").write_text(json.dumps(manifest), encoding="utf-8")

        # DUB_HOME isolates registration. --temp-build keeps the library out
        # of the checkout and uses the OS temp directory for its build cache.
        env = dict(os.environ, DUB_HOME=str(root / "dub"),
                   TMPDIR=directory, TMP=directory, TEMP=directory)

        def dub(*args, capture=False):
            return subprocess.run(
                ["dub", *args, "--skip-registry=all"], cwd=app, env=env,
                stdout=subprocess.PIPE if capture else None, check=True,
            ).stdout

        dub("add-local", str(repo), version)
        dc = f"--compiler={compiler}"
        packages = json.loads(dub("describe", dc, capture=True))["packages"]
        package, = (p for p in packages if p["name"] == "highsd")
        if package["version"] != version or not repo.samefile(package["path"]):
            raise RuntimeError(f"Unexpected highsd {package['version']} at {package['path']}")
        print(f"Resolved highsd {version} at {repo} with {compiler}", flush=True)
        dub("run", dc, "--build=release", "--temp-build")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("compiler", help="D compiler executable, e.g. dmd or ldc2")
    parser.add_argument("version", help="Exact candidate version without the leading v")
    args = parser.parse_args()
    check(args.compiler, args.version)
