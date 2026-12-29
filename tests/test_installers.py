import contextlib
import io
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

REPO = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(REPO / "scripts"))
import dotfiles
import hashes
import host_tools


class InstallerTests(unittest.TestCase):
    def setUp(self):
        self.work = tempfile.TemporaryDirectory()
        self.addCleanup(self.work.cleanup)
        self.root = Path(self.work.name)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.env = dict(os.environ, PATH=str(self.bin) + os.pathsep + os.environ["PATH"],
                        PI_CODING_AGENT_DIR=str(self.root / "agent"))

    def executable(self, name, script):
        path = self.bin / name
        path.write_text("#!/usr/bin/env bash\nset -eu\n" + script)
        path.chmod(0o755)

    def test_compatible_neovim_skips_network_and_installation(self):
        self.executable("nvim", 'echo "NVIM v0.12.5"\n')
        result = subprocess.run([sys.executable, str(REPO / "scripts/dotfiles.py"), "install-neovim"],
                                env=self.env, capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("already installed", result.stdout)

    def test_neovim_download_failure_is_reported(self):
        with patch.object(dotfiles.shutil, "which", return_value=None), \
             patch.object(dotfiles.platform, "machine", return_value="x86_64"), \
             patch.object(dotfiles.urllib.request, "urlretrieve", side_effect=OSError("download failed")):
            with self.assertRaisesRegex(RuntimeError, "download failed"):
                dotfiles.install_neovim(None)

    def test_bad_download_is_removed_before_installation(self):
        path = self.root / "asset"
        def download(_url, target):
            target.write_bytes(b"wrong")
        with patch.object(dotfiles.urllib.request, "urlretrieve", side_effect=download):
            with self.assertRaisesRegex(RuntimeError, "SHA-256 mismatch"):
                dotfiles.download_verified("https://example.test/asset", path, "0" * 64)
        self.assertFalse(path.exists())

    def test_matching_docker_desktop_profile_does_not_stop_app(self):
        home = self.root / "home"
        settings = home / "Library/Group Containers/group.com.docker/settings-store.json"
        settings.parent.mkdir(parents=True)
        base = dict(dotfiles.docker_desktop_settings("8gb"), other=True)
        settings.write_text(json.dumps(base) + "\n")
        app = self.root / "Docker.app"
        app.mkdir()
        with patch.object(dotfiles, "HOME", home), patch.object(dotfiles, "DOCKER_APP", app), \
             patch.object(dotfiles, "ram_profile", return_value="8gb"), \
             patch.object(dotfiles, "run") as command, contextlib.redirect_stdout(io.StringIO()):
            dotfiles.docker_macos(None)
            command.assert_not_called()
            self.assertFalse((settings.parent / "settings-store.json.bak").exists())
        with patch.object(dotfiles, "HOME", home), patch.object(dotfiles, "DOCKER_APP", app), \
             patch.object(dotfiles, "ram_profile", return_value="32gb"), \
             patch.object(dotfiles, "run", return_value=subprocess.CompletedProcess([], 1)), \
             contextlib.redirect_stdout(io.StringIO()):
            dotfiles.docker_macos(None)
        self.assertEqual(json.loads(settings.read_text())["memoryMiB"], 8192)
        self.assertEqual(json.loads((settings.parent / "settings-store.json.bak").read_text())["memoryMiB"], 2048)

    def test_linux_docker_override_uses_ram_profile(self):
        with patch.object(dotfiles.platform, "system", return_value="Linux"), \
             patch.object(dotfiles.shutil, "which", return_value="/usr/bin/docker"), \
             patch.object(dotfiles, "ram_profile", return_value="16gb"), \
             patch.object(dotfiles, "run") as command, contextlib.redirect_stdout(io.StringIO()):
            dotfiles.install_docker(None)
        override = next(call.kwargs["input"] for call in command.call_args_list
                        if call.args == ("sudo", "tee", "/etc/systemd/system/docker.service.d/override.conf"))
        self.assertEqual(override, b"[Service]\nMemoryHigh=6G\nMemoryMax=7G\n")
        install = next(call.args for call in command.call_args_list if call.args[:2] == ("sudo", "install"))
        self.assertIn("-D", install, "A fresh Docker install has no /etc/docker directory")

    def test_linux_docker_preserves_daemon_settings_and_defers_restart_with_containers(self):
        config = self.root / "daemon.json"
        config.write_text('{"log-driver": "local"}\n')
        saved = {}

        def command(*args, **kwargs):
            if args[:2] == ("dockerd", "--validate"):
                saved["settings"] = json.loads(Path(args[-1]).read_text())
            if args[:3] == ("docker", "ps", "-q"):
                return subprocess.CompletedProcess(args, 0, "running-container\n")
            return subprocess.CompletedProcess(args, 0)

        with patch.object(dotfiles, "DOCKER_DAEMON_CONFIG", config), \
             patch.object(dotfiles.platform, "system", return_value="Linux"), \
             patch.object(dotfiles, "ram_profile", return_value="32gb"), \
             patch.object(dotfiles.shutil, "which", return_value="/usr/bin/docker"), \
             patch.object(dotfiles, "run", side_effect=command) as run, \
             contextlib.redirect_stdout(io.StringIO()):
            dotfiles.install_docker(None)
        self.assertEqual(saved["settings"], {"log-driver": "local", "cgroup-parent": "docker-workloads.slice"})
        self.assertFalse(any(call.args[:3] == ("sudo", "systemctl", "restart") for call in run.call_args_list))
        self.assertTrue(any(call.args[-1] == "/etc/systemd/system/docker-workloads.slice"
                            for call in run.call_args_list))

    def test_linux_docker_refuses_conflicting_cgroup_parent(self):
        config = self.root / "daemon.json"
        config.write_text('{"cgroup-parent": "existing.slice"}\n')
        with patch.object(dotfiles, "DOCKER_DAEMON_CONFIG", config), \
             patch.object(dotfiles.platform, "system", return_value="Linux"), \
             patch.object(dotfiles, "ram_profile", return_value="32gb"), \
             patch.object(dotfiles.shutil, "which", return_value="/usr/bin/docker"), \
             patch.object(dotfiles, "run") as run:
            with self.assertRaisesRegex(RuntimeError, "existing Docker cgroup-parent"):
                dotfiles.install_docker(None)
        run.assert_not_called()

    def test_use_model_preloads_without_generation_and_configures_pi(self):
        with patch.object(dotfiles.shutil, "which", return_value="/usr/bin/ollama"), \
             patch.object(dotfiles, "ram_profile", return_value="16gb"), \
             patch.object(host_tools, "gpu_vram_mib", return_value=None), \
             patch.object(dotfiles, "api_ready", return_value=True), \
             patch.object(dotfiles, "has_model", return_value=True), \
             patch.object(dotfiles, "api_json", side_effect=lambda path, *_args, **_kw:
                          {"template": dotfiles.MODELS["mellum"]["modelfile"].read_text().split('"""')[1]} if path == "/api/show"
                          else {"done": True, "done_reason": "load"}) as api, \
             patch.object(dotfiles, "run") as command, \
             patch.object(dotfiles.pi_config, "main") as install, contextlib.redirect_stdout(io.StringIO()):
            dotfiles.use_model(None)
        command.assert_not_called()
        chat = [call for call in api.call_args_list if call.args[0] == "/api/chat"]
        self.assertEqual(chat[0].args[1]["messages"], [],
                         "Warmup must load the model without consuming an inference slot")
        self.assertFalse([call for call in api.call_args_list if call.args[0] == "/api/generate"],
                         "Warmup must not generate")
        install.assert_called_once_with()

    def test_use_model_pulls_missing_base_before_building_mellum(self):
        with patch.object(dotfiles.shutil, "which", return_value="/usr/bin/ollama"), \
             patch.object(dotfiles, "ram_profile", return_value="16gb"), \
             patch.object(host_tools, "gpu_vram_mib", return_value=12288), \
             patch.object(dotfiles, "api_ready", return_value=True), \
             patch.object(dotfiles, "has_model", return_value=False), \
             patch.object(dotfiles, "api_json", return_value={}), \
             patch.object(dotfiles, "run") as command, \
             patch.object(dotfiles.pi_config, "main"), contextlib.redirect_stdout(io.StringIO()):
            dotfiles.use_model(None)
        self.assertEqual([call.args for call in command.call_args_list], [
            ("ollama", "pull", dotfiles.MODELS["mellum"]["base"]),
            ("ollama", "create", "mellum", "-f", str(dotfiles.MODELS["mellum"]["modelfile"])),
        ])

    def test_model_choice_follows_ram_and_vram(self):
        for profile, vram, model in (("8gb", 12288, "ministral"), ("16gb", 6144, "ministral"),
                                     ("16gb", 12288, "mellum"), ("16gb", None, "mellum")):
            with self.subTest(profile=profile, vram=vram), patch.object(host_tools, "gpu_vram_mib", return_value=vram):
                self.assertEqual(dotfiles.coding_model(profile), model)

    def test_use_model_builds_ministral_on_8gb_hosts(self):
        with patch.object(dotfiles.shutil, "which", return_value="/usr/bin/ollama"), \
             patch.object(dotfiles, "ram_profile", return_value="8gb"), \
             patch.object(dotfiles, "api_ready", return_value=True), \
             patch.object(dotfiles, "has_model", return_value=False), \
             patch.object(dotfiles, "api_json", return_value={}), \
             patch.object(dotfiles, "run") as command, \
             patch.object(dotfiles.pi_config, "main"), contextlib.redirect_stdout(io.StringIO()):
            dotfiles.use_model(None)
        self.assertEqual([call.args for call in command.call_args_list], [
            ("ollama", "pull", dotfiles.MODELS["ministral"]["base"]),
            ("ollama", "create", "ministral", "-f", str(dotfiles.MODELS["ministral"]["modelfile"])),
        ])

    def test_use_model_rebuilds_mellum_with_an_outdated_template(self):
        with patch.object(dotfiles.shutil, "which", return_value="/usr/bin/ollama"), \
             patch.object(dotfiles, "ram_profile", return_value="16gb"), \
             patch.object(host_tools, "gpu_vram_mib", return_value=12288), \
             patch.object(dotfiles, "api_ready", return_value=True), \
             patch.object(dotfiles, "has_model", return_value=True), \
             patch.object(dotfiles, "api_json", side_effect=lambda path, *_args, **_kw:
                          {"template": "<think>\n"} if path == "/api/show" else {"done": True}), \
             patch.object(dotfiles, "run") as command, \
             patch.object(dotfiles.pi_config, "main"), contextlib.redirect_stdout(io.StringIO()):
            dotfiles.use_model(None)
        self.assertEqual([call.args for call in command.call_args_list],
                         [("ollama", "create", "mellum", "-f", str(dotfiles.MODELS["mellum"]["modelfile"]))],
                         "An old template that ignores think: false must be replaced")

    def test_modelfiles_match_their_definitions(self):
        for name, parameter in (("mellum", "PARAMETER use_mmap false"), ("ministral", "PARSER ministral")):
            model = dotfiles.MODELS[name]
            text = model["modelfile"].read_text()
            for expected in ("FROM " + model["base"], parameter):
                self.assertIn(expected, text)

    def test_release_assets_match_the_architecture(self):
        with patch.object(dotfiles, "download_verified") as download:
            for machine, asset in (("x86_64", "docker-compose-linux-x86_64"), ("aarch64", "docker-compose-linux-aarch64"),
                                   ("arm64", "docker-compose-linux-aarch64")):
                with patch.object(dotfiles.platform, "machine", return_value=machine):
                    self.assertEqual(dotfiles.release_asset("compose", self.root), self.root / asset)
                self.assertTrue(download.call_args.args[0].endswith("/v5.6.0/" + asset))
            with patch.object(dotfiles.platform, "machine", return_value="riscv64"), \
                 self.assertRaisesRegex(RuntimeError, "Unsupported architecture: riscv64"):
                dotfiles.release_asset("compose", self.root)

    def pi_install(self, node="v26.14.0", writable=True):
        """Runs install_pi with stub node and npm; returns the home folder."""
        home, prefix = self.root / "home", self.root / "npm"
        (prefix / "lib/node_modules").mkdir(parents=True)
        (prefix / "lib/node_modules").chmod(0o755 if writable else 0o555)
        self.executable("node", f"echo {node}\n")
        self.executable("npm", f'''if [ "$1" = prefix ]; then echo "{prefix}"; exit; fi
while [ "$1" != --prefix ]; do shift; done
package="$2/lib/node_modules/@earendil-works/pi-coding-agent"
mkdir -p "$package" "$2/bin"
printf '#!/bin/sh\\necho 1.10.0\\n' > "$package/cli.js"
chmod +x "$package/cli.js"
ln -s "$package/cli.js" "$2/bin/pi"
''')
        path = os.pathsep.join([str(home / ".local/bin"), str(self.bin), "/usr/bin", "/bin"])
        with patch.object(dotfiles, "HOME", home), patch.dict(os.environ, PATH=path):
            dotfiles.install_pi()
            self.assertTrue(dotfiles.pi_updatable())
        return home

    def test_pi_installs_into_the_npm_folder_the_user_owns(self):
        home = self.pi_install()
        self.assertEqual((home / ".local/bin/pi").readlink(), self.root / "npm/bin/pi")

    @unittest.skipIf(os.geteuid() == 0, "root can write everywhere")
    def test_pi_avoids_a_system_npm_folder(self):
        old = self.root / "home/.local/share/pi/1.0.4/pi"  # the standalone release installed before
        old.parent.mkdir(parents=True)
        old.write_text("")
        link = self.root / "home/.local/bin/pi"
        link.parent.mkdir(parents=True)
        link.symlink_to(old)
        home = self.pi_install(writable=False)
        self.assertIn(home / ".local/lib/node_modules", link.resolve().parents)

    def test_pi_needs_a_recent_node(self):
        with self.assertRaisesRegex(RuntimeError, "needs Node 22.19 or newer .found: v18.19.0"):
            self.pi_install(node="v18.19.0")

    def test_dependency_updater_moves_pins_to_the_latest_release(self):
        pins = self.root / "hashes.json"
        pins.write_text((REPO / "scripts/hashes.json").read_text())
        before = json.loads(pins.read_text())

        def release(repo):
            name = "ollama" if repo == "ollama/ollama" else "compose"
            return {"tag_name": "v99.0.0", "assets": [
                {"name": asset["name"], "digest": "sha256:" + "a" * 64} for asset in before[name]["assets"].values()]}

        with patch.object(hashes, "HASHES_FILE", pins), patch.object(hashes, "latest_release", side_effect=release), \
             contextlib.redirect_stdout(io.StringIO()):
            hashes.main()
        after = json.loads(pins.read_text())
        for name in ("ollama", "compose"):
            self.assertEqual(after[name]["version"], "v99.0.0")
            self.assertEqual({asset["sha256"] for asset in after[name]["assets"].values()}, {"a" * 64})
        self.assertEqual(after["neovim"], before["neovim"])

        with patch.object(hashes, "HASHES_FILE", pins), \
             patch.object(hashes, "latest_release", return_value={"tag_name": "v100.0.0", "assets": []}), \
             self.assertRaisesRegex(RuntimeError, "no SHA-256 digest"):
            hashes.main()
        self.assertEqual(json.loads(pins.read_text()), after, "A failed update must leave the pins alone")

    def test_matching_ollama_profile_keeps_app_running(self):
        home = self.root / "home"
        database = home / "Library/Application Support/Ollama/db.sqlite"
        database.parent.mkdir(parents=True)
        with contextlib.closing(sqlite3.connect(database)) as db, db:
            db.execute("create table settings (context_length integer)")
            db.execute("insert into settings values (8192)")
        source = self.root / "ollama/ollama.env"
        source.parent.mkdir(parents=True)
        source.write_text("OLLAMA_CONTEXT_LENGTH=8192\n")
        app = self.root / "Ollama.app"
        app.mkdir()
        with patch.object(host_tools, "ROOT", self.root), patch.object(dotfiles, "HOME", home), \
             patch.object(dotfiles, "OLLAMA_APP", app), \
             patch.object(dotfiles.shutil, "which", return_value="/usr/bin/ollama"), \
             patch.object(dotfiles, "run", return_value=subprocess.CompletedProcess([], 0)) as command, \
             patch.object(dotfiles.time, "sleep"), contextlib.redirect_stdout(io.StringIO()):
            dotfiles.ollama_macos(None)
            self.assertFalse(any(call.args[0] in ("osascript", "open") for call in command.call_args_list))
            self.assertFalse(database.with_name("db.sqlite.bak").exists())
            command.reset_mock()
            source.write_text("OLLAMA_CONTEXT_LENGTH=16384\n")
            dotfiles.ollama_macos(None)
            self.assertTrue(any(call.args[0] == "osascript" for call in command.call_args_list))
            self.assertTrue(any(call.args[0] == "open" for call in command.call_args_list))
        with contextlib.closing(sqlite3.connect(database)) as db:
            self.assertEqual(db.execute("select context_length from settings").fetchone()[0], 16384)

    def test_linux_ollama_service_uses_current_user_and_repo(self):
        with patch.object(dotfiles.platform, "system", return_value="Linux"), \
             patch.object(dotfiles, "ram_profile", return_value="16gb"), \
             patch.object(dotfiles.getpass, "getuser", return_value="tester"), \
             patch.object(dotfiles, "run") as command, contextlib.redirect_stdout(io.StringIO()):
            dotfiles.install_ollama(None)
        env_call = next(call for call in command.call_args_list
                        if call.args == ("sudo", "tee", "/etc/ollama/dotfiles.env"))
        self.assertIn(b"OLLAMA_CONTEXT_LENGTH=16384\n", env_call.kwargs["input"])
        override_call = next(call for call in command.call_args_list
                             if call.args == ("sudo", "tee", "/etc/systemd/system/ollama.service.d/override.conf"))
        self.assertIn(b"MemoryHigh=9G\nMemorySwapMax=1G\n", override_call.kwargs["input"])
        service = next(call.kwargs["input"] for call in command.call_args_list
                       if call.args == ("sudo", "tee", "/etc/systemd/system/ollama-warm-model.service"))
        self.assertIn(b"User=tester", service)
        self.assertIn(str(REPO).encode() + b"/scripts/dotfiles.py", service)
        self.assertTrue(any(call.args == ("sudo", "systemctl", "restart", "ollama")
                            for call in command.call_args_list))

    def test_existing_font_skips_installation(self):
        with patch.object(dotfiles.shutil, "which", return_value="/usr/bin/fc-list"), \
             patch.object(dotfiles, "run", return_value=subprocess.CompletedProcess([], 0, "JetBrainsMono Nerd Font Mono", "")) as command, \
             contextlib.redirect_stdout(io.StringIO()):
            dotfiles.install_fonts(None)
        command.assert_called_once()

    def test_macos_font_install_works_without_fc_list(self):
        with patch.object(dotfiles.platform, "system", return_value="Darwin"), \
             patch.object(dotfiles.shutil, "which", return_value=None), \
             patch.object(dotfiles, "run") as command:
            dotfiles.install_fonts(None)
        command.assert_called_once_with("brew", "install", "--cask", "font-jetbrains-mono-nerd-font")


if __name__ == "__main__":
    unittest.main()
