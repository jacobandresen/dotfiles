import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import pi_config as config


class PiConfigTests(unittest.TestCase):
    def setUp(self):
        self.work = tempfile.TemporaryDirectory()
        self.addCleanup(self.work.cleanup)
        self.agent = Path(self.work.name) / ".pi/agent"

    def test_install_keeps_auth_and_sessions_prunes_legacy_and_is_idempotent(self):
        self.agent.mkdir(parents=True)
        (self.agent / "auth.json").write_text('{"private": true}')
        (self.agent / "sessions").mkdir()
        (self.agent / "sessions/history.jsonl").write_text("history")
        (self.agent / "settings.json").write_text('{"defaultModel":"old","packages":["old"]}')
        # Legacy clutter and broken symlinks must be cleaned up automatically.
        (self.agent / "AGENTS.md").symlink_to(Path(self.work.name) / "missing/AGENTS.md")
        (self.agent / "npm").mkdir()
        (self.agent / "pi-subagents").mkdir()
        (self.agent / "crashes.json").write_text("[]")
        (self.agent / "settings.json.bak").write_text("{}")
        with patch.object(config, "ram_profile", return_value="32gb"), \
             patch.object(config, "coding_model", return_value="mellum"):
            config.install(self.agent)
            before = (self.agent / "models.json").stat().st_mtime_ns
            config.install(self.agent)
        self.assertEqual(before, (self.agent / "models.json").stat().st_mtime_ns)
        self.assertEqual((self.agent / "auth.json").read_text(), '{"private": true}')
        self.assertEqual((self.agent / "sessions/history.jsonl").read_text(), "history")
        for removed in ("npm", "pi-subagents", "crashes.json", "settings.json.bak"):
            self.assertFalse((self.agent / removed).exists(), f"{removed} should be pruned")
        settings = json.loads((self.agent / "settings.json").read_text())
        self.assertEqual(settings["defaultModel"], "mellum")
        self.assertEqual(settings["modelThinkingLevels"], {"ollama/mellum": "off"})
        compat = json.loads((self.agent / "models.json").read_text())["providers"]["ollama"]["compat"]
        self.assertEqual((compat["thinkingFormat"], compat["supportsReasoningEffort"]), ("openai", True))
        models = json.loads((self.agent / "models.json").read_text())["providers"]["ollama"]["models"]
        self.assertEqual([model["id"] for model in models], ["mellum", "ministral"])
        self.assertEqual(models[0]["contextWindow"], 32768)
        self.assertEqual(models[0]["thinkingLevelMap"], {"off": "none"})
        self.assertEqual(models[0]["samplingParams"]["temperature"], 0.2)
        self.assertEqual(settings["compaction"], {
            "enabled": True,
            "reserveTokens": 8192,
            "keepRecentTokens": 8192,
        })
        self.assertEqual(settings["enabledModels"], ["ollama/mellum", "ollama/ministral"])
        self.assertTrue(settings["quietStartup"])
        self.assertEqual((self.agent / "AGENTS.md").resolve(), (config.ROOT / "pi/agent/AGENTS.md").resolve())

    def test_link_survives_a_concurrent_install(self):
        self.agent.mkdir(parents=True)
        link, target = self.agent / "AGENTS.md", config.ROOT / "pi/agent/AGENTS.md"
        link.symlink_to("missing")
        replace = config.os.replace

        def race(staged, path):
            # Another install creates the link just before this one does.
            path.unlink()
            path.symlink_to(target)
            replace(staged, path)

        with patch.object(config.os, "replace", side_effect=race):
            config.link(link, target)
        self.assertEqual(link.readlink(), target)
        inode = link.lstat().st_ino
        config.link(link, target)
        self.assertEqual(link.lstat().st_ino, inode, "A correct link is left alone")
        self.assertEqual([entry.name for entry in self.agent.iterdir()], ["AGENTS.md"])

    def test_16gb_small_vram_selects_ministral_with_16k_context(self):
        with patch.object(config, "ram_profile", return_value="16gb"), \
             patch.object(config, "coding_model", return_value="ministral"):
            config.install(self.agent)
        settings = json.loads((self.agent / "settings.json").read_text())
        models = {m["id"]: m for m in json.loads((self.agent / "models.json").read_text())["providers"]["ollama"]["models"]}
        self.assertEqual(settings["defaultModel"], "ministral")
        self.assertEqual(models["ministral"]["contextWindow"], 16384)
        self.assertEqual(models["mellum"]["contextWindow"], 16384)
        self.assertEqual(settings["compaction"], {
            "enabled": True,
            "reserveTokens": 4096,
            "keepRecentTokens": 4096,
        })

    def test_16gb_large_vram_scales_mellum_to_16k_context(self):
        with patch.object(config, "ram_profile", return_value="16gb"), \
             patch.object(config, "coding_model", return_value="mellum"):
            config.install(self.agent)
        settings = json.loads((self.agent / "settings.json").read_text())
        models = json.loads((self.agent / "models.json").read_text())["providers"]["ollama"]["models"]
        self.assertEqual(settings["defaultModel"], "mellum")
        self.assertEqual(models[0]["contextWindow"], 16384)
        self.assertEqual(models[0]["maxTokens"], 4096)
        self.assertEqual(settings["compaction"], {
            "enabled": True,
            "reserveTokens": 4096,
            "keepRecentTokens": 4096,
        })

    def test_8gb_profile_selects_ministral_and_8k_compaction(self):
        with patch.object(config, "ram_profile", return_value="8gb"), \
             patch.object(config, "coding_model", return_value="ministral"):
            config.install(self.agent)
        settings = json.loads((self.agent / "settings.json").read_text())
        self.assertEqual(settings["defaultModel"], "ministral")
        self.assertEqual(settings["compaction"], {
            "enabled": True,
            "reserveTokens": 2048,
            "keepRecentTokens": 2048,
        })

    def test_repo_or_legacy_symlink_is_rejected(self):
        with self.assertRaises(ValueError):
            config.install(config.ROOT / "pi/agent")
        self.agent.parent.mkdir()
        self.agent.symlink_to(config.ROOT / "pi/agent")
        with self.assertRaises(ValueError):
            config.install(self.agent)

    def test_custom_ollama_host(self):
        with patch.dict("os.environ", {"OLLAMA_HOST": "http://localhost:1234"}):
            config.install(self.agent)
        provider = json.loads((self.agent / "models.json").read_text())["providers"]["ollama"]
        self.assertEqual(provider["baseUrl"], "http://localhost:1234/v1")

    def test_template_is_authoritative_for_model_settings(self):
        source = Path(self.work.name) / "repo/pi/agent"
        source.mkdir(parents=True)
        settings = {
            "defaultProvider": "github-copilot",
            "defaultModel": "gpt-6.1-sol",
            "enabledModels": ["github-copilot/gpt-6.1-sol"],
            "quietStartup": True,
        }
        (source / "settings.json.template").write_text(json.dumps(settings))
        (source / "models.json").write_text((config.ROOT / "pi/agent/models.json").read_text())
        (source / "AGENTS.md").write_text("rules\n")
        with patch.object(config, "ROOT", source.parents[1]):
            config.install(self.agent)
        base = json.loads((self.agent / "settings.json").read_text())
        base.pop("compaction", None)
        self.assertEqual(base, settings)

    def test_git_pi_shares_taskbay_tasks_and_worktrees(self):
        root = Path(self.work.name)
        repo = root / "demo"
        bin_dir = root / "bin"
        repo.mkdir()
        bin_dir.mkdir()
        stub_pi = bin_dir / "pi"
        stub_pi.write_text('#!/usr/bin/env bash\nprintf "%s\\n%s\\n" "$PWD" "$*" > "$PI_CAPTURE"\n')
        stub_pi.chmod(0o755)
        subprocess.run(["git", "-C", str(repo), "init", "-q", "-b", "main"], check=True)
        subprocess.run(["git", "-C", str(repo), "config", "user.email", "t@example.com"], check=True)
        subprocess.run(["git", "-C", str(repo), "config", "user.name", "Tester"], check=True)
        (repo / "README.md").write_text("hello\n")
        subprocess.run(["git", "-C", str(repo), "add", "README.md"], check=True)
        subprocess.run(["git", "-C", str(repo), "commit", "-q", "-m", "init"], check=True)

        capture = root / "capture.txt"
        env = dict(PATH=f"{bin_dir}:/usr/bin:/bin", PI_CAPTURE=str(capture), HOME=str(root))
        git_pi = str(config.ROOT / "scripts/git-pi")
        subprocess.run([git_pi, "start", "Fix login timeout", "Check retry backoff."], cwd=repo, env=env, check=True)

        task_file = repo / ".tasks/001-fix-login-timeout.md"
        worktree = root / "demo-worktrees/1-fix-login-timeout"
        self.assertTrue(task_file.is_file())
        self.assertEqual(task_file.read_text(), "# Fix login timeout\n\nCheck retry backoff.\n")
        self.assertTrue(worktree.is_dir())
        captured = capture.read_text()
        self.assertEqual(Path(captured.splitlines()[0]).resolve(), worktree.resolve())
        self.assertIn("--no-mcp Task #1: Fix login timeout", captured)

        # Re-opening task #1 by ID reuses the same task file and worktree.
        subprocess.run([git_pi, "start", "1"], cwd=repo, env=env, check=True)
        self.assertEqual(len(list((repo / ".tasks").glob("*.md"))), 1)


if __name__ == "__main__":
    unittest.main()
