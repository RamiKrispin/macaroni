"""Optional offline reset check using the pinned original release in a disposable home."""
import hashlib
import subprocess as sp
import sys
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root/"tests"))
from terminal import terminal

old = Path(sys.argv[1]).resolve()
assert hashlib.sha256(old.read_bytes()).hexdigest() == "11725c25a97e2948ca84f9cb67d43ec4c92e0eea014b6a5d4d6cca8a30e04233"
cmd = ["/bin/bash", root/"scripts/reset.sh"]
with tempfile.TemporaryDirectory(dir="/private/tmp") as tmp:
    home = Path(tmp)
    env = dict(HOME=tmp, PATH="/usr/bin:/bin:/usr/sbin:/sbin")
    def preview(*args):
        return sp.run(cmd+list(args), env=env, cwd=home, capture_output=True, text=True, timeout=10)
    assert "Nothing to move" in preview().stdout
    sp.run(["/bin/bash", old, "init", "--exclude", "apps.docker-desktop"], cwd=home, env=env, check=True)
    cfg = home/".config/macaroni"
    saved = home/".local/share/macaroni"
    yaml = cfg/"setup.yaml"
    yaml.write_text("# private fixture note\n"+yaml.read_text())
    unrelated = home/".config/other"
    unrelated.write_text("untouched")
    original = [p.read_bytes() for p in (yaml, saved/"bootstrap.sh", saved/"macaroni")]
    assert "Dry run" in preview().stdout and "private fixture" not in preview().stdout
    assert preview("--apply").returncode != 0
    for p in (cfg/".unexpected", saved/"extra"):
        p.touch()
        assert preview().returncode != 0
        p.unlink()
    (saved/"bootstrap.sh").write_text("unexpected")
    assert preview().returncode != 0
    (saved/"bootstrap.sh").write_bytes(original[1])
    for answer, expected in [("no", 1), ("UNINSTALL", 0)]:
        code, output = terminal(cmd+["--apply"], home, env, answer+"\n")
        assert code == expected and "private fixture" not in output, output
        if expected:
            assert cfg.is_dir() and saved.is_dir()
    backup, = home.glob("macaroni-backup.*")
    assert backup.stat().st_mode & 0o777 == 0o700
    assert not cfg.exists() and not saved.exists() and unrelated.read_text() == "untouched"
    assert "Nothing to move" in preview().stdout
    (backup/"config").rename(cfg)
    (backup/"launcher").rename(saved)
    assert [p.read_bytes() for p in (yaml, saved/"bootstrap.sh", saved/"macaroni")] == original
    assert "Dry run" in preview().stdout
    print("v0.0.1 reset passed: preview, refusal, cancellation, private backup, repeat, byte-for-byte restore.")
