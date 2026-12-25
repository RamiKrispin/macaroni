"""Offline packaged init + plan smoke checks. Never invoke a live apply."""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess as sp
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
release = Path(sys.argv[1]).resolve()
digest = hashlib.sha256((release/"bootstrap.sh").read_bytes()).hexdigest()
assert (release/"SHA256SUMS").read_text() == digest+"  bootstrap.sh\n"


def snapshot(base):
    return {str(p.relative_to(base)): (p.stat().st_mode,
            hashlib.sha256(p.read_bytes()).digest() if p.is_file() else None)
            for p in base.rglob("*")}


with tempfile.TemporaryDirectory(dir="/private/tmp") as tmp:
    base = Path(tmp)
    checkout = base/"read only checkout"
    (checkout/".git").mkdir(parents=True)
    shutil.copytree(release, checkout/"dist")
    (checkout/"README.md").write_text("Read-only fixture\n")
    for path in list(checkout.rglob("*"))+[checkout]:
        path.chmod(0o500 if path.is_dir() else 0o400)
    before = snapshot(checkout)
    try:
        for label, flags in [("default",[]),("without-docker",["--exclude","apps.docker-desktop"])]:
            home = base/label
            home.mkdir(mode=0o700)
            env = dict(HOME=str(home),PATH="/usr/bin:/bin:/usr/sbin:/sbin",LANG="en_US.UTF-8")
            def run(path,*args):
                return sp.run(["/bin/bash",path,*args],capture_output=True,check=True,
                              text=True,env=env,cwd=checkout,timeout=60).stdout
            entry = checkout/"dist/bootstrap.sh"
            run(entry,"init",*flags)
            manifest = home/".config/macaroni/setup.yaml"
            launcher = home/".local/share/macaroni/bootstrap.sh"
            if not flags:
                assert manifest.read_bytes() == (root/"profiles/default.yaml").read_bytes()
            manifest.write_text(manifest.read_text()+"# my local edit\n")
            saved=snapshot(home)
            run(entry,"init")
            output=run(launcher,"plan")
            assert "Preview only" in output
            if flags:
                assert "skip apps.docker-desktop" in output
                assert 'cask "docker-desktop"' not in output and "Docker client" not in output
            else:
                assert "selected apps.docker-desktop" in output
            assert "selected apps.rectangle" in output and "selected packages.uv" in output
            assert snapshot(home)==saved and snapshot(checkout)==before
            print(label+": verified packaged init, repeat init and plan from a read-only checkout")
    finally:
        for path in [checkout]+list(checkout.rglob("*")):
            if path.is_dir():
                path.chmod(0o700)
