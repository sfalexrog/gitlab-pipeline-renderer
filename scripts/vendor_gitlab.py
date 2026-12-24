"""Fetch a pinned GitLab pipeline snapshot or verify its files offline."""
import argparse
import hashlib
import io
from pathlib import Path, PurePosixPath
import re
import subprocess
import tarfile
import tempfile

REVISION = "d0187d3a45791e1e0f85670a375b1ef54250ad9e"
SOURCE = "https://gitlab.com/gitlab-org/gitlab"
DEST = Path(__file__).resolve().parents[1] / "vendor" / "gitlab"
MANIFEST = "SHA256SUMS"
SERVICES = ("ci/create_pipeline_service", "merge_requests/create_pipeline_service")
# Match both the named Ruby file and its descendants, with parallel spec paths.
CI = (
    "pipeline/chain", "pipeline/seed", "pipeline/expression", "pipeline/create",
    "pipeline/quota", "pipeline/command_logger", "pipeline/logger", "pipeline/metrics",
    "build/context", "build/policy", "build/rules", "variables", "yaml_processor",
    "config/normalizer", "config/interpolation/matrix_interpolator",
    "config/entry/rules", "lint",
)
GEM = "gems/gitlab-ci-config"


def download(url):
    print("Fetching", url, flush=True)
    return subprocess.check_output([
        "curl", "--fail", "--silent", "--show-error", "--location",
        "--retry", "3", "--max-time", "120", url,
    ])


def selected(root, relative):
    if root == GEM:
        return relative.startswith(("lib/", "spec/")) or relative in {
            "README.md", "gitlab-ci-config.gemspec", "Gemfile", "Gemfile.lock",
            "Rakefile", ".rspec", "LICENSE",
        }
    suffix = "_spec.rb" if root.startswith("spec/") else ".rb"
    return relative.endswith(".rb") and any(
        relative == name + suffix or relative.startswith(name + "/") for name in CI
    )


def fetch(stage):
    for root in ("lib/gitlab/ci", "spec/lib/gitlab/ci", GEM):
        url = f"{SOURCE}/-/archive/{REVISION}/gitlab-{REVISION}.tar.gz?path={root}"
        with tarfile.open(fileobj=io.BytesIO(download(url)), mode="r:gz") as archive:
            for item in archive:
                if not item.isfile():
                    continue
                path = PurePosixPath(item.name)
                if path.is_absolute() or ".." in path.parts:
                    raise ValueError(item.name)
                upstream = PurePosixPath(*path.parts[1:])
                relative = upstream.relative_to(root).as_posix()
                if selected(root, relative):
                    target = stage / upstream
                    target.parent.mkdir(parents=True, exist_ok=True)
                    target.write_bytes(archive.extractfile(item).read())

    files = ["LICENSE"]
    for service in SERVICES:
        files.extend([f"app/services/{service}.rb", f"spec/services/{service}_spec.rb"])
    for name in files:
        target = stage / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(download(f"{SOURCE}/-/raw/{REVISION}/{name}"))

    for name in ("pipeline/chain/seed", "pipeline/seed/build", "build/rules",
                 "yaml_processor/result", "config/normalizer"):
        for path in (f"lib/gitlab/ci/{name}.rb", f"spec/lib/gitlab/ci/{name}_spec.rb"):
            if not (stage / path).is_file():
                raise ValueError(f"Missing upstream file: {path}")
    if not (stage / GEM / "lib/gitlab/ci/pipeline/expression/lexer.rb").is_file():
        raise ValueError("Missing lexer")


def manifest(root):
    lines = []
    for path in sorted(root.rglob("*")):
        if path.is_symlink():
            raise ValueError(f"Unexpected symlink: {path}")
        if path.is_file() and path != root / MANIFEST:
            digest = hashlib.sha256(path.read_bytes()).hexdigest()
            lines.append(f"{digest}  {path.relative_to(root).as_posix()}\n")
    return "".join(lines)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="verify local snapshot only")
    args = parser.parse_args()
    if not re.fullmatch("[a-f0-9]{40}", REVISION):
        raise SystemExit("Pin a full commit SHA")
    if DEST.exists() or args.check:
        if DEST.is_symlink() or not (DEST / MANIFEST).is_file():
            raise SystemExit("Expected a managed vendor/gitlab snapshot")
        if manifest(DEST) != (DEST / MANIFEST).read_text():
            raise SystemExit("Snapshot differs from SHA256SUMS. Preserve local edits before refreshing.")
    if args.check:
        if (DEST / "REVISION").read_text().strip() != REVISION:
            raise SystemExit("Snapshot revision differs from script")
        print("Verified", REVISION)
        return

    DEST.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=DEST.parent) as temp:
        stage = Path(temp) / "snapshot"
        stage.mkdir()
        fetch(stage)
        (stage / "REVISION").write_text(REVISION + "\n")
        sums = manifest(stage)
        (stage / MANIFEST).write_text(sums)
        if DEST.exists() and (DEST / "REVISION").read_text().strip() == REVISION:
            if sums != (DEST / MANIFEST).read_text():
                raise SystemExit("Downloaded files differ at the same revision. Review the selection and sources.")
            print("Snapshot matches upstream")
            return
        previous = Path(temp) / "previous"
        if DEST.exists():
            DEST.rename(previous)
        try:
            stage.rename(DEST)
        except OSError:
            if previous.exists():
                previous.rename(DEST)
            raise
        print(f"Installed {len(sums.splitlines())} files in {DEST}")


if __name__ == "__main__":
    main()
