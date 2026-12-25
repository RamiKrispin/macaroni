"""Disposable integration tests. No test runs against a real home."""
import os
import hashlib
import subprocess as sp
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BIN = Path(os.environ["TEST_RUNNER"])
CHEZ = os.environ.get("TEST_CHEZMOI")
PROFILE = (ROOT/"profiles/default.yaml").read_text()


def snapshot(root):
    return {str(p.relative_to(root)): (p.lstat().st_mode,
            os.readlink(p) if p.is_symlink() else hashlib.sha256(p.read_bytes()).digest() if p.is_file() else None)
            for p in root.rglob("*")}


class Integration(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(dir="/private/tmp")
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.env = dict(HOME=tmp.name, PATH="/usr/bin:/bin:/usr/sbin:/sbin", LANG="en_US.UTF-8")
        self.fixture = self.home/"fixture"
        self.bin = self.fixture/"bin"
        self.bin.mkdir(parents=True)
        (self.fixture/"isolated").touch()
        self.yaml = self.home/".config/macaroni/setup.yaml"
        self.launcher = self.home/".local/share/macaroni/bootstrap.sh"
        self.stub("xcode-select")
        self.stub("git", "exit 1")
        if CHEZ:
            (self.bin/"chezmoi").symlink_to(Path(CHEZ).resolve())

    def stub(self, name, script="exit 0"):
        p = self.fixture/"brew/bin/brew" if name == "brew" else self.bin/name
        p.parent.mkdir(exist_ok=True, parents=True)
        p.write_text("#!/bin/bash\nset -eu\n"+script+"\n")
        p.chmod(0o700)

    def call(self,*args,inputs="",fail=False,saved=False):
        cmd = ["/bin/bash", self.launcher] if saved else [BIN]
        r = sp.run(cmd+list(args), input=inputs, text=True, capture_output=True,
                   env=self.env, cwd=self.home, timeout=30)
        self.assertEqual(r.returncode, 1 if fail else 0, r.stdout+r.stderr)
        return r.stdout+r.stderr

    def test_default_and_rerun(self):
        self.call("init")
        self.assertEqual(self.yaml.read_text(), PROFILE)
        self.assertEqual(self.yaml.stat().st_mode & 0o777, 0o600)
        self.yaml.write_text("# edits\nschema_version: 1\napps: {}\n")
        before = snapshot(self.home)
        self.call("init")
        self.call("init","--profile","default",fail=True)
        self.assertIn("No managed changes",self.call("sync",saved=True))
        self.assertEqual(before,snapshot(self.home))

    def test_disabled_and_absent_docker(self):
        self.call("init","--exclude","apps.docker-desktop","--exclude","apps.rectangle",
                  "--set","apps.ghostty.font_size=18")
        self.assertIn("font_size: 18", self.yaml.read_text())
        self.stub("docker","exit 42")
        for mode in ["disabled","absent"]:
            if mode=="absent":
                self.yaml.write_text(PROFILE[:PROFILE.index("  docker-desktop:")]+PROFILE[PROFILE.index("  rectangle:"):])
            output = self.call("plan")
            self.assertNotIn('cask "docker-desktop"',output)
            self.assertNotIn("Docker client",output)
            self.assertNotIn("Docker Desktop:",output)
            self.assertIn('brew "uv"',output)

    def test_local_starter(self):
        starter = self.home/"other workflow.yaml"
        starter.write_text("schema_version: 1\npackages:\n  uv: {enabled: true}\n")
        self.call("init","--profile-file",starter)
        starter.unlink()
        self.assertIn("prerequisite disabled or omitted",self.call("plan",saved=True,fail=True))
        self.stub("brew")
        output = self.call("plan",saved=True)
        self.assertIn('brew "uv"',output)
        self.assertNotIn("docker",output)
        self.assertNotIn("SSH",output)

    def test_invalid_flags_no_writes(self):
        for args in [["--profile","../default"],["--profile","absent"],["--profile","default","--profile-file","missing"],
                     ["--only","apps.rectangle","--exclude","packages.uv"],["--set","apps.rectangle.enabled=false"],
                     ["--exclude","apps.ghostty","--set","apps.ghostty.font_size=22"],["--only","packages.colorls"],
                     ["--set","apps.ghostty.font_size=91"],["--set","bad=123"],["--set","shell.zsh=yes"],
                     ["--set","shell.zsh=true","--set","shell.zsh=false"],["--only","foo"],["--set"]]:
            self.call("init",*args,fail=True)
            self.assertFalse((self.home/".config").exists())
            self.assertFalse((self.home/".local").exists())

    def test_malformed_yaml(self):
        bad = self.home/"bad.yaml"
        for content in ["schema_version: 2","schema_version: 1\nschema_version: 1",
                        "shell:\n  tab_completion: !!bool true","packages: &alias {}",
                        "shell:\n  zsh: $(touch PWNED)","apps:\n  rectangle: {enabled: true, enabled: false}",
                        "github_ssh:\n  private_key: nope","---\n{}","shell:\n   zsh: true",
                        "shell:\n  zsh: \"true\"","apps:\n  ghostty: {enabled: true, manage_config: true}",
                        "a"*66000]:
            bad.write_text("schema_version: 1\n"+content+"\n")
            self.call("init","--profile-file",bad,fail=True)
            self.assertFalse(self.yaml.exists())
        self.assertFalse((self.home/"PWNED").exists())

    def test_noop_previews_and_cancellation(self):
        self.call("init","--profile","default")
        before = snapshot(self.home)
        for action in [("plan",),("run","--dry-run"),("sync","--dry-run"),("run",)]:
            self.call(*action,inputs="n\n")
            self.assertEqual(before,snapshot(self.home))
        self.call("doctor",fail=True)
        self.assertEqual(before,snapshot(self.home))

    def test_only_bundle_install_and_repeat(self):
        self.stub("brew",'''[[ "$1 $2 $3" = "bundle install --no-upgrade" ]]
/bin/cp "$(echo "$4" | /usr/bin/cut -c8-)" "$HOME/bundle"
/usr/bin/touch "$HOME/fixture/bin/uv"
/bin/chmod 700 "$HOME/fixture/bin/uv"
/bin/mkdir -p "$HOME/fixture/apps/Rectangle.app"''')
        self.call("init","--only","packages.uv","--only","apps.rectangle")
        self.call("run",inputs="y\n")
        bundle = (self.home/"bundle").read_text()
        self.assertEqual(bundle,'brew "uv"\ncask "rectangle"\n')
        sp.run(["/usr/bin/ruby","--disable-gems","-c"],input=bundle,text=True,check=True,env=self.env)
        self.assertIn("No managed changes",self.call("sync"))
        self.call("doctor")

    def test_existing_uv_and_cli_conflict(self):
        self.stub("uv")
        self.stub("docker")
        self.call("init","--only","packages.uv","--only","apps.docker-desktop")
        output=self.call("run",inputs="y\n",fail=True)
        self.assertIn("Existing Docker client", output)
        self.assertNotIn('brew "uv"',output)

    def test_existing_apps_and_desktop_client(self):
        self.call("init","--only","apps.docker-desktop","--only","apps.rectangle",
                  "--only","apps.codex-desktop","--only","packages.claude-code")
        client = self.home/"Applications/Docker.app/Contents/Resources/bin/docker"
        client.parent.mkdir(parents=True)
        client.write_text('#!/bin/bash\n[[ "$1 $2" == "compose version" ]]\n')
        client.chmod(0o700)
        (self.home/"Applications/Rectangle.app").mkdir()
        (self.fixture/"apps/Codex.app").mkdir(parents=True)
        self.stub("claude")
        before=snapshot(self.home)
        self.assertNotIn('+ cask',self.call("plan"))
        self.assertIn("No managed changes",self.call("doctor",inputs="n\n"))
        self.assertEqual(before,snapshot(self.home))

    def test_stale_receipt(self):
        self.call("init","--only","apps.rectangle")
        (self.fixture/"brew/Caskroom/rectangle").mkdir(parents=True)
        plan=self.call("plan",fail=True)
        self.assertIn("Homebrew records rectangle",plan)
        self.assertNotIn('+ cask',plan)

    def test_editor_recovery_and_privacy(self):
        self.stub("git",'exec /usr/bin/git "$@"')
        self.stub("vim")
        self.call("init")
        self.yaml.write_text("""schema_version: 1
packages:
  git: {enabled: true}
  vim: {enabled: true}
git:
  editor: vim
""")
        config = self.home/".gitconfig"
        config.write_text("[core]\n  editor = /custom/local/editor --wait\n")
        before=snapshot(self.home)
        result=self.call("run",inputs="y\ny\n")
        self.assertNotIn("/custom/local",result)
        self.assertEqual(before,snapshot(self.home))
        config.write_text("[core]\n  editor = code --wait\n")
        self.call("run",inputs="y\ny\n")
        old=next(self.launcher.parent.glob("backups/*/git-editor"))
        self.assertEqual(old.read_text(),"code --wait")
        self.assertIn("vim",config.read_text())
        self.assertIn("No managed changes",self.call("sync"))

    @unittest.skipUnless(CHEZ,"Set TEST_CHEZMOI for real chezmoi integration")
    def test_skip_unmanaged_fragment_and_preserve_later_edits(self):
        self.call("init")
        self.yaml.write_text("schema_version: 1\nshell:\n  zsh: true\n  tab_completion: true\n")
        fragment=self.yaml.parent/"shell.zsh"
        fragment.write_text("# prior local settings\n")
        result=self.call("run",inputs="y\ny\nn\n")
        self.assertNotIn("prior local settings", result)
        self.assertFalse((self.home/".zshrc").exists())
        self.call("run",inputs="y\ny\ny\n")
        self.assertTrue((self.home/".zshrc").is_file())
        fragment.write_text(fragment.read_text()+"# keep my changes\n")
        self.yaml.write_text(self.yaml.read_text()+"# retain local choices\n")
        before=snapshot(self.home)
        self.call("init")
        self.call("plan")
        self.call("sync",inputs="y\ny\nn\n")
        self.assertEqual(before,snapshot(self.home))

    def test_failed_package_and_prerequisite(self):
        self.call("init","--only","packages.uv")
        self.stub("brew","exit 17")
        self.assertIn("brew failed", self.call("run",inputs="y\n",fail=True))
        self.stub("xcode-select","exit 1")
        self.assertIn("Command Line Tools", self.call("run",inputs="y\nn\n",fail=True))

    def test_installer_checksum(self):
        self.stub("curl",'echo broken > "$7"')
        self.stub("bash",'/usr/bin/touch "$HOME/unsafe"')
        self.call("init","--only","packages.uv")
        out=self.call("run",inputs="y\ny\n",fail=True)
        self.assertIn("checksum mismatch",out)
        self.assertFalse((self.home/"unsafe").exists())

    def test_git_identity_in_disposable_home(self):
        self.stub("git",'exec /usr/bin/git "$@"')
        self.call("init","--only","packages.git")
        self.yaml.write_text(self.yaml.read_text()+"git:\n  author: prompt-missing\n")
        config = self.home/".gitconfig"
        config.write_text("[user]\n  name = SampleFixture\n")
        result = self.call("run",inputs="y\nfixture@invalid.test\ny\n")
        self.assertNotIn("SampleFixture",result)
        self.assertNotIn("fixture@invalid.test",result)
        self.assertIn("fixture@invalid.test",config.read_text())
        self.assertIn("SampleFixture",config.read_text())
        self.assertIn("No managed changes", self.call("run"))

    def test_no_overwrite_ssh(self):
        self.call("init")
        self.yaml.write_text("schema_version: 1\ngithub_ssh:\n  enabled: true\n  enrollment: guided\n")
        ssh = self.home/".ssh"
        ssh.mkdir(mode=0o700)
        (ssh/"id_ed25519_github").touch()
        (ssh/"config").write_text("# preserve\n")
        before=snapshot(ssh)
        self.assertIn("occupied",self.call("run",inputs="y\nn\n",fail=True))
        self.assertEqual(before,snapshot(ssh))
        self.call("run",inputs="y\nr\n")
        self.assertIn("No managed changes",self.call("run"))

    def test_preferences(self):
        self.call("init")
        self.yaml.write_text("schema_version: 1\nmacos_preferences:\n  dock_autohide: true\n")
        self.stub("defaults",'''case "$1" in
        read) if [[ -f "$HOME/result" ]]; then echo 1; else echo 0; fi ;;
        read-type) echo 'Type is boolean' ;;
        write) echo "$@" > "$HOME/result" ;;
        esac''')
        self.call("run",inputs="y\ny\n")
        self.assertIn("autohide -bool 1",(self.home/"result").read_text())
        self.assertIn("bool 0", next(self.launcher.parent.glob("backups/*/preferences/autohide")).read_text())
        self.assertIn("No managed changes",self.call("run"))

    def test_reject_worktree_and_symlink(self):
        (self.home/".git").mkdir()
        self.call("init",fail=True)
        (self.home/".git").rmdir()
        (self.home/".config").symlink_to(self.fixture)
        self.call("init",fail=True)
        self.assertFalse((self.fixture/"macaroni").exists())

    def test_corrupt_saved_launcher(self):
        self.call("init")
        (self.launcher.parent/"macaroni").write_bytes(b"broken")
        self.assertIn("verification failed",self.call("run",saved=True,fail=True))

    def test_ssh_guidance_and_check_with_stubs(self):
        self.call("init")
        self.yaml.write_text("schema_version: 1\ngithub_ssh:\n  enabled: true\n  enrollment: guided\n  offer_connection_check: true\n")
        self.stub("ssh-keygen",'''if [[ "$1" == -q ]]; then
          /usr/bin/touch "$7" "$7.pub"
          /bin/chmod 600 "$7"
        fi''')
        self.stub("ssh",'echo "successfully authenticated" >&2; exit 1')
        result = self.call("run",inputs="y\nn\ny\ny\ny\ny\ny\n")
        self.assertIn("Authentication verified",result)
        self.assertIn("IdentitiesOnly yes",(self.home/".ssh/config").read_text())
        self.assertIn("No managed changes",self.call("run"))

    def test_conflicting_ghostty(self):
        self.call("init","--only","apps.ghostty")
        conflict=self.home/"Library/Application Support/com.mitchellh.ghostty/config"
        conflict.parent.mkdir(parents=True)
        conflict.write_text("theme = Other")
        self.assertIn("Competing Ghostty",self.call("run",fail=True))

    def test_safe_shell_adoption(self):
        self.call("init")
        rc=self.home/".zshrc"
        rc.write_text("# custom\n")
        self.assertIn("Existing .zshrc", self.call("plan"))
        self.assertEqual(rc.read_text(),"# custom\n")

    @unittest.skipUnless(CHEZ,"Set TEST_CHEZMOI for real chezmoi integration")
    def test_append_and_load_in_clean_zsh(self):
        self.call("init")
        self.yaml.write_text("""schema_version: 1
shell:
  zsh: true
  history_navigation: true
  tab_completion: true
  aliases: {c: clear}
""")
        rc=self.home/".zshrc"
        rc.write_text("# retained\n")
        self.call("run",inputs="y\ny\ny\n")
        self.assertEqual(rc.read_text(), '# retained\nsource "$HOME/.config/macaroni/shell.zsh"\n')
        self.assertIn("No managed changes",self.call("run"))
        result=sp.run(["/bin/zsh","-dfi","-c",
                       'source "$HOME/.zshrc"; alias c; bindkey "^[[A"; bindkey "^I"; whence -w compdef'],
                      env=dict(self.env,ZDOTDIR=str(self.home)),cwd=self.home,
                      text=True,capture_output=True,check=True)
        for check in ["c=clear","up-line-or-history","expand-or-complete","compdef: function"]:
            self.assertIn(check,result.stdout)
        rc.write_text("autoload -Uz compinit\ncompinit\n")
        before=snapshot(self.home)
        self.assertIn("competing",self.call("doctor",fail=True))
        self.assertEqual(before,snapshot(self.home))

    def test_changed_manifest_and_unsafe_destination(self):
        self.call("init","--only","apps.ghostty")
        self.yaml.write_text("schema_version: 1\nunknown: true\n")
        self.call("run",inputs="y\n",fail=True)
        self.yaml.write_text(PROFILE)
        (self.home/".config/ghostty").symlink_to(self.fixture)
        self.call("run",inputs="y\n",fail=True)
        self.assertFalse((self.fixture/"config").exists())

    @unittest.skipUnless(CHEZ,"Set TEST_CHEZMOI for real chezmoi integration")
    def test_chezmoi_and_shell(self):
        self.call("init")
        for binary in ["docker","uv","starship","claude","vim","ruby","gem","colorls"]:
            self.stub(binary)
        for app in ["Ghostty","Rectangle","Docker","Codex"]:
            (self.fixture/"apps"/(app+".app")).mkdir(parents=True)
        (self.fixture/"brew/Caskroom/font-jetbrains-mono").mkdir(parents=True)
        plugin = self.home/".zsh-syntax-highlighting/zsh-syntax-highlighting.zsh"
        plugin.parent.mkdir()
        plugin.touch()
        self.stub("git",'echo vim')
        self.call("run", inputs="y\ny\nr\n")
        shell = self.yaml.parent/"shell.zsh"
        self.assertIn("alias lc='colorls -lA --sd'",shell.read_text())
        self.assertIn("alias c=clear",shell.read_text())
        sp.run(["/bin/zsh","-dfn",shell],env=self.env,check=True)
        self.assertIn("No managed changes",self.call("sync"))
        ghostty = self.home/".config/ghostty/config"
        ghostty.write_text("theme = Mine\n")
        self.call("run",inputs="y\ny\nn\n")
        self.assertIn("Mine",ghostty.read_text())
        output=self.call("run",inputs="y\ny\ny\n")
        self.assertNotIn("Mine",output)
        self.assertIn("Mine",next(self.launcher.parent.glob("backups/*/.config/ghostty/config")).read_text())
        self.assertIn("Catppuccin",ghostty.read_text())

if __name__ == "__main__":
    unittest.main(verbosity=2)
