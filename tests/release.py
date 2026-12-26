"""Run only the verified init path against a local, fake transport."""
import os
from pathlib import Path
import subprocess as sp
import sys

release = Path(sys.argv[1])
work = release.parent
root = Path(__file__).resolve().parents[1]
asset = release/"bootstrap.sh"
env = dict(HOME=str(work/"home"),PATH="/usr/bin:/bin:/usr/sbin:/sbin")
Path(env["HOME"]).mkdir()
sp.run(["/usr/bin/shasum","-a","256","-c","SHA256SUMS"],cwd=release,env=env,check=True)
command = sp.check_output([root/"scripts/command.sh","fixture/fixture","v0.0.0",asset],
                          text=True,env=env).strip()
assert command.count("/usr/bin/curl") == 1
fake = work/"curl"
command = command.replace("/usr/bin/curl",str(fake))
env["ASSET"] = str(asset)
target = Path(env["HOME"])/".config/macaroni/setup.yaml"


def simulate(code, inspect=False, flags=" --only packages.uv"):
    fake.write_text("#!/bin/bash\nset -eu\n"+code+"\n")
    fake.chmod(0o700)
    return sp.run(["/bin/bash","-c",command+flags],text=True,
                  cwd=work,env=dict(env,MACARONI_INSPECT=str(int(inspect))),capture_output=True)


for bad in ["exit 22",': > "$7"','echo tampered > "$7"','/bin/cp "$ASSET" "$7"; exit 1']:
    assert simulate(bad).returncode != 0
    assert not target.exists()
copy = '/bin/cp "$ASSET" "$7"'
inspection = simulate(copy,True)
assert inspection.returncode == 0 and "# PAYLOAD" in inspection.stdout
assert not target.exists()
r = simulate(copy)
assert r.returncode == 0,r.stderr
assert "uv:\n    enabled: true" in target.read_text()
assert "docker-desktop:\n    cli: true\n    completions: true\n    compose: true\n    enabled: false" in target.read_text()
assert simulate(copy).returncode != 0
broken = work/"tampered.sh"
header, payload = asset.read_bytes().split(b"# PAYLOAD\n",1)
broken.write_bytes(header+b"# PAYLOAD\n"+payload[:-150])
assert sp.run(["/bin/bash",broken,"profiles"],cwd=work,env=env,capture_output=True).returncode != 0
print("Release checks passed: transfer failures, digest mismatch, inspection, subset init, re-init, payload corruption.")

# A mutable branch requires a new command when the local digest changes.
import hashlib
dev = work/"dev-package"
dev.mkdir()
(dev/"bootstrap.sh").write_bytes(asset.read_bytes())
(dev/"SHA256SUMS").write_bytes((release/"SHA256SUMS").read_bytes())
env.update(HOME=str(work/"dev-home"), ASSET=str(dev/"bootstrap.sh"))
Path(env["HOME"]).mkdir()
target = Path(env["HOME"])/".config/macaroni/setup.yaml"


def generate(mode="dev", path=dev/"bootstrap.sh", success=True):
    r = sp.run([root/"scripts/command.sh","fixture/fixture",mode,path],text=True,
               capture_output=True,env=env)
    assert (r.returncode == 0) == success, r.stderr
    if success:
        assert "https://raw.githubusercontent.com/fixture/fixture/refs/heads/dev/dev-package/bootstrap.sh" in r.stdout
        return r.stdout.strip().replace("/usr/bin/curl",str(fake))


generate(path=root/"bootstrap.sh",success=False)
command = generate()
for bad in ["exit 22",': > "$7"','echo tampered > "$7"',copy+"; exit 1"]:
    assert simulate(bad).returncode != 0 and not target.exists()
assert "# PAYLOAD" in simulate(copy,True).stdout and not target.exists()
updated = dev/"bootstrap.sh"
updated.write_bytes(updated.read_bytes()+b"\n")
generate(success=False)
(dev/"SHA256SUMS").write_text(hashlib.sha256(updated.read_bytes()).hexdigest()+"  bootstrap.sh\n")
assert "Checksum mismatch" in simulate(copy).stderr and not target.exists()
command = generate()
result = simulate(copy, flags=" --only packages.uv --set provisioning.command_line_tools=automatic")
assert result.returncode == 0, result.stderr
before = target.read_bytes()
assert b"command_line_tools: automatic" in before
launcher = Path(env["HOME"])/".local/share/macaroni/bootstrap.sh"
assert "Preview only" in sp.check_output(["/bin/bash",launcher,"plan"],env=env,text=True)
command = generate("dev-uninstall")
assert "Dry run" in simulate(copy,flags="").stdout
assert simulate(copy,flags=" --apply").returncode != 0 and target.read_bytes() == before
print("Dev tests passed: verified package only, failed transfers, changed pin, refresh, init, plan and uninstall preview.")
