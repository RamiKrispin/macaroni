"""Disposable integration tests. No test runs against a real home."""
import os
import hashlib
import sys
import shutil
import subprocess as sp
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT/"tests"))
from terminal import terminal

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
        self.clt = self.fixture/"CommandLineTools"
        for path in ("usr/bin/clang", "usr/bin/git", "SDKs/MacOSX.sdk/usr/include/stdio.h"):
            f = self.clt/path
            f.parent.mkdir(parents=True, exist_ok=True)
            f.touch(mode=0o700)
        self.stub("xcode-select", '[[ "$1" == -p ]]\necho "$HOME/fixture/CommandLineTools"')
        self.stub("pkgutil", '[[ "$1" == --pkg-info=com.apple.pkg.CLTools_Executables ]]')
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
        if args in [("run",), ("sync",)]:
            code, output = terminal(cmd+list(args), self.home, self.env, inputs)
            self.assertEqual(code, 1 if fail else 0, output)
            return output
        r = sp.run(cmd+list(args), input=inputs, text=True, capture_output=True,
                   env=self.env, cwd=self.home, timeout=30)
        self.assertEqual(r.returncode, 1 if fail else 0, r.stdout+r.stderr)
        return r.stdout+r.stderr

    def test_uninstall(self):
        self.call("init")
        self.yaml.write_text("# private fixture edit\n"+PROFILE)
        before = snapshot(self.home)
        out = self.call("uninstall", saved=True)
        self.assertIn("Dry run", out)
        self.assertNotIn("private fixture edit", out)
        self.call("uninstall", "--apply", inputs="UNINSTALL\n", fail=True, saved=True)
        cmd = ["/bin/bash", self.launcher, "uninstall", "--apply"]
        code, out = terminal(cmd, self.home, self.env, "no\n")
        self.assertNotEqual(code, 0, out)
        self.assertEqual(snapshot(self.home), before)
        code, out = terminal(cmd, self.home, self.env, "UNINSTALL\n")
        self.assertEqual(code, 0, out)
        self.assertFalse(self.yaml.parent.exists())
        self.assertFalse(self.launcher.parent.exists())
        backup, = self.home.glob("macaroni-backup.*")
        self.assertEqual(backup.stat().st_mode & 0o777, 0o700)
        self.assertEqual((backup/"config/setup.yaml").read_text(), "# private fixture edit\n"+PROFILE)
        self.assertIn("Nothing to move", self.call("uninstall"))

    def test_uninstall_guardrails(self):
        self.call("init")
        self.call("uninstall", "--force", fail=True)
        for extra in [self.yaml.parent/".hidden", self.launcher.parent/"ssh-reviewed",
                      self.launcher.parent/"backups"]:
            extra.touch()
            self.call("uninstall", fail=True)
            extra.unlink()
        self.yaml.chmod(0o644)
        self.call("uninstall", fail=True)
        self.yaml.chmod(0o600)
        os.link(self.yaml, self.home/"copy")
        self.call("uninstall", fail=True)
        self.yaml.unlink()
        self.yaml.symlink_to(self.home/"copy")
        self.call("uninstall", fail=True)
        self.assertTrue(self.launcher.exists())

    def test_partial_reset_existing_clt_no_homebrew(self):
        for d in [self.yaml.parent, self.launcher.parent]:
            d.mkdir(parents=True, mode=0o700)
        self.call("init")
        before = snapshot(self.home)
        out = self.call("plan", saved=True)
        self.assertIn("+ Homebrew from the verified official installer", out)
        self.assertNotIn("+ Command Line Tools", out)
        self.assertNotIn(str(self.home), out)
        self.assertEqual(before, snapshot(self.home))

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

    def test_zoxide_selection(self):
        self.call("init")
        self.assertIn("  zoxide: {enabled: true}", self.yaml.read_text())
        for action in ["plan", "doctor"]:
            output = self.call(action, fail=action == "doctor")
            self.assertIn("selected packages.zoxide", output)
            self.assertEqual(output.count('brew "zoxide"'), 1)
        self.stub("zoxide")
        self.assertNotIn('brew "zoxide"', self.call("plan"))
        old = PROFILE.replace("  zoxide: {enabled: true}\n", "")
        self.yaml.write_text(old)
        self.call("init")
        self.assertEqual(old, self.yaml.read_text())
        self.assertNotIn("zoxide", self.call("plan").lower())

    def test_zoxide_excluded(self):
        self.call("init", "--exclude", "packages.zoxide")
        out = self.call("plan")
        self.assertIn("skip packages.zoxide", out)
        self.assertNotIn('brew "zoxide"', out)
        self.assertIn('brew "uv"', out)

    def test_zoxide_package_only(self):
        self.call("init", "--only", "packages.zoxide", "--set", "shell.zsh=false")
        self.stub("brew", '''/bin/cp "${4#--file=}" "$HOME/bundle"
/usr/bin/touch "$HOME/fixture/bin/zoxide"
/bin/chmod 700 "$HOME/fixture/bin/zoxide"''')
        self.assertNotIn("shell.zsh", self.call("plan"))
        self.call("sync", inputs="y\n")
        self.assertEqual((self.home/"bundle").read_text(), 'brew "zoxide"\n')
        self.assertFalse((self.home/".zshrc").exists())
        self.assertIn("No managed changes", self.call("doctor"))
        self.assertIn("No managed changes", self.call("sync"))

    def isolated_zsh(self, script):
        env = dict(self.env, ZDOTDIR=str(self.home), _ZO_DATA_DIR=str(self.home/"zo-data"),
                   XDG_DATA_HOME=str(self.home/"data"), HISTFILE="/dev/null")
        result = sp.run(["/bin/zsh","-dfi","-c",script], env=env, cwd=self.home,
                        text=True, capture_output=True, timeout=10)
        self.assertEqual(result.returncode, 0, result.stderr + result.stdout)
        return result.stdout

    @unittest.skipUnless(CHEZ, "Set TEST_CHEZMOI for shell integration")
    def test_zoxide_shell_sync(self):
        self.call("init", "--only", "packages.zoxide")
        self.assertIn("tab_completion: true", self.yaml.read_text())
        self.stub("zoxide", '''[[ "$*" == "init zsh" ]]
echo called >> "$HOME/calls"
echo '(( $+functions[compdef] )) || exit 12'
echo 'function z() { builtin cd -- "$1" }' ''')
        (self.home/".local/bin").mkdir(parents=True)
        (self.home/".local/bin/zoxide").symlink_to(self.bin/"zoxide")
        self.call("sync", inputs="y\ny\n")
        fragment = self.yaml.parent/"shell.zsh"
        shell = fragment.read_text()
        self.assertEqual(shell.count('eval "$(zoxide init zsh)"'), 1)
        self.assertLess(shell.index("then compinit"), shell.index("zoxide init zsh"))
        self.assertNotIn("starship init", shell)
        self.assertIn("No managed changes", self.call("sync"))
        self.assertIn("type z", self.call("doctor"))
        self.isolated_zsh('source ~/.zshrc; source ~/.zshrc; z fixture && [[ $PWD == "$HOME/fixture" ]]')
        for pre in ["alias z=custom", "function zi() { :; }", "function __zoxide_z() { :; }"]:
            self.isolated_zsh(pre+'; source ~/.zshrc')
        self.assertEqual((self.home/"calls").read_text(), "called\n")
        self.yaml.write_text(self.yaml.read_text().replace("zoxide:\n    enabled: true", "zoxide:\n    enabled: false"))
        self.call("sync", inputs="y\ny\ny\n")
        self.assertNotIn("zoxide", fragment.read_text())
        self.assertTrue((self.bin/"zoxide").exists())
        self.assertIn("No managed changes", self.call("sync"))

    @unittest.skipUnless(CHEZ, "Set TEST_CHEZMOI for shell integration")
    def test_zoxide_existing_init(self):
        self.call("init", "--only", "packages.zoxide", "--set", "shell.tab_completion=false")
        self.stub("zoxide")
        rc = self.home/".zshrc"
        custom = 'source "$HOME/.config/macaroni/shell.zsh"\neval "$(zoxide init zsh --cmd j)"\n'
        rc.write_text(custom)
        self.assertIn("preserved", self.call("sync", inputs="y\ny\n"))
        shell = (self.yaml.parent/"shell.zsh").read_text()
        self.assertNotIn("zoxide init", shell)
        self.assertNotIn("compinit", shell)
        self.assertEqual(rc.read_text(), custom)
        self.assertIn("No managed changes", self.call("sync"))

    @unittest.skipUnless(CHEZ and os.environ.get("TEST_ZOXIDE"), "Set TEST_ZOXIDE and TEST_CHEZMOI")
    def test_zoxide_real_directory_jump(self):
        self.call("init", "--only", "packages.zoxide")
        local = self.home/".local/bin"
        local.mkdir(parents=True)
        (local/"zoxide").symlink_to(Path(os.environ["TEST_ZOXIDE"]).resolve())
        self.call("sync", inputs="y\ny\n")
        (self.home/"macaroni-jump-target").mkdir()
        self.isolated_zsh('''
source ~/.zshrc
source ~/.zshrc
(( $+functions[z] && $+functions[compdef] )) || exit 2
[[ ${_comps[z]} == __zoxide_z_complete ]] || exit 3
cd macaroni-jump-target && cd .. && z jump-target && [[ $PWD == "$HOME/macaroni-jump-target" ]]
''')
        self.assertTrue((self.home/"zo-data").is_dir())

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

    def missing_clt(self, request="exit 0", probe=""):
        self.stub("xcode-select", '''
if [[ "$1" == --install ]]; then
    echo requested >> "$HOME/requests"
    ''' + request + '''
fi
[[ "$1" == -p && -f "$HOME/requests" ]] || exit 1
''' + probe + '\necho "$HOME/fixture/CommandLineTools"')
        self.stub("brew", 'echo installed >> "$HOME/installed"')

    def test_clt_delayed_ask_and_continue(self):
        self.call("init","--only","packages.uv")
        self.missing_clt()
        self.stub("pkgutil", '''
echo checking >> "$HOME/receipts"
[[ $(/usr/bin/wc -l < "$HOME/receipts") -ge 3 ]]
''')
        out=self.call("run",inputs="y\ny\n")
        self.assertEqual(out.count("Open Apple's Command Line Tools installer?"),1)
        self.assertIn("Continuing setup",out)
        self.assertEqual((self.home/"requests").read_text(),"requested\n")
        self.assertGreaterEqual(len((self.home/"receipts").read_text().splitlines()),4)
        self.assertEqual((self.home/"installed").read_text(),"installed\n")

    def test_clt_automatic_sync_uses_initial_consent(self):
        self.call("init","--only","packages.uv","--set","provisioning.command_line_tools=automatic")
        self.missing_clt()
        for args in [("plan",),("run","--dry-run"),("sync","--dry-run"),("doctor",),("sync",)]:
            out=self.call(*args,inputs="n\n",fail=args[0]=="doctor")
            self.assertIn("approving this plan opens",out)
            self.assertFalse((self.home/"requests").exists())
        out=self.call("sync",inputs="y\n")
        self.assertNotIn("Open Apple's Command Line Tools installer?",out)
        self.assertIn("Agree",out)
        self.assertEqual((self.home/"requests").read_text(),"requested\n")
        self.assertTrue((self.home/"installed").exists())

    def test_clt_never_omitted_or_declined(self):
        self.call("init","--only","packages.uv")
        self.missing_clt()
        self.assertIn("declined",self.call("run",inputs="y\nn\n",fail=True))
        for policy in ["never",None]:
            self.yaml.write_text("schema_version: 1\npackages:\n  uv: {enabled: true}\n"+
                                 ("provisioning:\n  command_line_tools: never\n" if policy else ""))
            self.assertIn("disabled or omitted",self.call("run",inputs="y\ny\n",fail=True))
        self.assertFalse((self.home/"requests").exists())
        self.assertFalse((self.home/"installed").exists())

    def test_clt_existing_xcode(self):
        self.call("init","--only","packages.uv","--set","provisioning.command_line_tools=never")
        developer=self.fixture/"Xcode.app/Contents/Developer"
        for path in ["usr/bin/git","Toolchains/XcodeDefault.xctoolchain/usr/bin/clang",
                     "Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk/usr/include/stdio.h"]:
            (developer/path).parent.mkdir(parents=True,exist_ok=True)
            (developer/path).touch(mode=0o700)
        self.stub("xcode-select",'[[ "$1" == -p ]]\necho "$HOME/fixture/Xcode.app/Contents/Developer"')
        self.stub("pkgutil","exit 1")
        self.stub("brew",'echo installed > "$HOME/installed"')
        self.assertNotIn("Command Line Tools",self.call("run",inputs="y\n"))
        self.assertTrue((self.home/"installed").exists())

    def test_clt_request_failure_and_timeout(self):
        self.call("init","--only","packages.uv")
        self.missing_clt(request="exit 19")
        out=self.call("run",inputs="y\ny\n",fail=True)
        self.assertIn("Could not request",out)
        self.assertIn("bootstrap.sh",out)
        (self.home/"requests").unlink()
        (self.clt/"usr/bin/clang").unlink()
        self.missing_clt()
        out=self.call("sync",inputs="y\ny\n",fail=True)
        self.assertIn("Timed out",out)
        self.assertIn("bootstrap.sh",out)
        self.assertFalse((self.home/"installed").exists())

    def test_clt_yaml_changed_while_waiting(self):
        self.call("init","--only","packages.uv")
        self.missing_clt(probe='echo "# edited" >> "$HOME/.config/macaroni/setup.yaml"')
        self.assertIn("Selections changed",self.call("run",inputs="y\ny\n",fail=True))
        self.assertFalse((self.home/"installed").exists())

    def test_clt_interrupt(self):
        self.call("init","--only","packages.uv")
        self.missing_clt(probe='echo polling > "$HOME/polling"\nexit 1')
        code, output = terminal([BIN,"run"], self.home, self.env, "y\ny\n", interrupt_wait=True)
        self.assertEqual(code, 130, output)
        self.assertIn("bootstrap.sh", output)
        self.assertFalse((self.home/"installed").exists())

    def installer(self, mode):
        self.call("init","--only","packages.uv")
        for name in ["installer.sh", "tty_child.py"]:
            shutil.copyfile(ROOT/"tests"/name, self.fixture/name)
        (self.fixture/"mode").write_text(mode)
        self.stub("curl", '/bin/cp "$HOME/fixture/installer.sh" "$7"')
        self.stub("bundle", '[[ "$1" == bundle ]]\necho "Bundle resumed"')

    def test_foreground_installer(self):
        self.installer("success")
        # Require a further Macaroni prompt after the nested child returns.
        self.yaml.write_text("schema_version: 1\nprovisioning:\n  homebrew: ask-if-needed\n"
                             "packages:\n  uv: {enabled: true}\n"
                             "github_ssh:\n  enabled: true\n  enrollment: guided\n")
        output = self.call("run", inputs="y\ny\nr\n", saved=True)
        self.assertIn("Nested installer finished", output)
        self.assertIn("Bundle resumed", output)
        self.assertNotIn("synthetic-marker", output)
        self.assertIn("Return to defer: r\n", output)
        self.assertTrue((self.launcher.parent/"ssh-reviewed").exists())

    def test_terminal_cancel_and_failure(self):
        self.installer("failure")
        for cancel in [False, True]:
            with self.subTest(cancel=cancel):
                if cancel:
                    (self.fixture/"mode").write_text("interrupt")
                code, output = terminal([BIN,"sync"], self.home, self.env, "y\ny\n", cancel=cancel)
                self.assertEqual(code, 130 if cancel else 1, output)
                self.assertIn("interrupted" if cancel else "bash failed", output)
                self.assertNotIn("Bundle resumed", output)
                self.assertNotIn("Run doctor", output)

    def test_unsafe_terminal(self):
        self.installer("success")
        before = snapshot(self.home)
        for options in [{"redirect": fd} for fd in range(3)] + [{"background": True}, {"detached": True}]:
            with self.subTest(options=options):
                code, output = terminal([BIN,"run"], self.home, self.env, **options)
                self.assertNotEqual(code, 0, output)
                if options.get("redirect") != 2:
                    self.assertIn("foreground Terminal", output)
                self.assertNotIn("[y/N]", output)
        for action in ["run", "sync"]:
            r = sp.run([BIN,action],input="y\ny\n",capture_output=True,text=True,
                       env=self.env,cwd=self.home,timeout=5)
            self.assertNotEqual(r.returncode, 0)
            self.assertIn("foreground Terminal", r.stderr)
            self.assertNotIn("[y/N]", r.stdout)
        self.assertEqual(before, snapshot(self.home))

    def test_installer_checksum(self):
        self.stub("curl", """echo '/usr/bin/touch "$HOME/unsafe"' > "$7" """)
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
        for binary in ["docker","uv","zoxide","starship","claude","vim","ruby","gem","colorls"]:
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
        self.assertEqual(shell.read_text().count('eval "$(zoxide init zsh)"'), 1)
        self.assertLess(shell.read_text().index("then compinit"), shell.read_text().index("zoxide init zsh"))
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
