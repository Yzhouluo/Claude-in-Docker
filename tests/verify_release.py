"""Compare both release ZIPs to the current Git commit. Does not run the launcher."""
import argparse
import hashlib
from pathlib import Path
import re
import subprocess
import sys
import zipfile

ROOT = Path(__file__).resolve().parents[1]


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT)


def check(ok, reason):
    if not ok:
        raise ValueError(reason)


def sha256(path):
    with path.open("rb") as src:
        h = hashlib.sha256()
        for block in iter(lambda: src.read(1024 * 1024), b""):
            h.update(block)
        return h.hexdigest()


def inventory(commit):
    files = {}
    for entry in git("ls-tree", "-rz", commit).split(b"\0"):
        if not entry:
            continue
        head, raw = entry.split(b"\t", 1)
        mode, kind, oid = head.decode("ascii").split()
        name = raw.decode("utf-8")
        check(mode in ("100644", "100755") and kind == "blob", "Non-file entry")
        check("\\" not in name and ":" not in name and not set(name.split("/")) & {"", ".", ".."},
              "Unsafe Git path")
        files[name] = oid
    check(len(files) == len({n.casefold() for n in files}), "Case collision")
    check("CID-Setup.exe" not in files and "LICENSE" in files, "Invalid source inventory")
    return files


def verify(out, version, commit, files):
    check((out / "COMMIT.txt").read_text(encoding="ascii").strip() == commit, "Wrong commit")
    manifest = (out / "SHA256SUMS").read_text(encoding="ascii").splitlines()
    check(len(manifest) == 2, "Expected two checksums")
    for kind in ("source", "Windows-x64"):
        filename = f"Claude-in-Docker-v{version}-{kind}.zip"
        path = out / filename
        check(f"{sha256(path)}  {filename}" in manifest, f"SHA-256 mismatch for {filename}")
        expected = set(files)
        if kind == "Windows-x64":
            expected.add("CID-Setup.exe")
        with zipfile.ZipFile(path) as archive:
            check(len(archive.namelist()) == len(expected) and set(archive.namelist()) == expected,
                  f"Missing, duplicate or unexpected entry in {filename}")
            for entry in archive.infolist():
                name = entry.filename
                check(entry.file_size <= 24 * 1024 * 1024 and not entry.flag_bits & 1 and
                      (entry.external_attr >> 16) & 0o170000 in (0, 0o100000), "Unsafe ZIP member")
                data = archive.read(entry)  # includes CRC validation
                if name == "CID-Setup.exe":
                    check(data.startswith(b"MZ") and len(data) > 4096, "Invalid Windows launcher")
                    continue
                if name.endswith((".cmd", ".bat")):
                    data = data.replace(b"\r\n", b"\n")
                obj = b"blob %d\0" % len(data) + data
                algorithm = "sha256" if len(files[name]) == 64 else "sha1"
                check(hashlib.new(algorithm, obj).hexdigest() == files[name],
                      f"File differs from the Git tree: {name}")
        print(f"PASS {filename}: SHA-256, CRC, {len(expected)} entries, source matches {commit[:12]}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--directory", type=Path, help="Directory containing the two ZIPs, SHA256SUMS and COMMIT.txt")
    args = parser.parse_args()
    commit = git("rev-parse", "--verify", "HEAD").decode("ascii").strip()
    version = re.search(rb'io\.cid\.release="([0-9]+\.[0-9]+\.[0-9]+)"',
                        git("show", commit + ":desktop/Dockerfile")).group(1).decode("ascii")
    out = args.directory or ROOT / "dist" / "release" / ("v" + version)
    verify(out, version, commit, inventory(commit))


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, zipfile.BadZipFile) as exc:
        sys.exit(f"Release verification failed: {exc}")
