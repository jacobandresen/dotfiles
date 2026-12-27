#!/usr/bin/env python3
"""Install the local pi-agent configuration for this host's coding model."""

import argparse
import json
import os
from pathlib import Path
import sys
import tempfile

SCRIPTS = Path(__file__).resolve().parent
if str(SCRIPTS) not in sys.path:
    sys.path.insert(0, str(SCRIPTS))
from host_tools import coding_model, ollama_api, ollama_context_length, ram_profile

ROOT = SCRIPTS.parent


def write_json(path, value):
    data = json.dumps(value, indent=2) + "\n"
    if path.is_file() and not path.is_symlink() and path.read_text() == data:
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, name = tempfile.mkstemp(dir=path.parent, prefix=f".{path.name}.")
    try:
        with os.fdopen(fd, "w") as stream:
            stream.write(data)
        os.replace(name, path)
    finally:
        if os.path.exists(name):
            os.unlink(name)


def install(agent_dir, dry_run=False):
    if agent_dir.resolve().is_relative_to(ROOT) or agent_dir.is_symlink() or agent_dir.parent.is_symlink():
        raise ValueError("pi config directory must be a real directory outside this repository")
    profile = ram_profile()
    active_model = coding_model(profile)
    settings = json.loads((ROOT / "pi/agent/settings.json.template").read_text())
    if settings.get("defaultModel") == "auto":
        settings["defaultModel"] = active_model
    models = json.loads((ROOT / "pi/agent/models.json").read_text())
    for entry in models["providers"]["ollama"]["models"]:
        window = ollama_context_length(profile) if entry["id"] == active_model else min(entry["contextWindow"], ollama_context_length(profile))
        entry["contextWindow"] = window
        entry["maxTokens"] = min(entry["maxTokens"], window // 4)
    model = next((m for m in models["providers"]["ollama"]["models"]
                  if m["id"] == settings["defaultModel"]), None)
    if model:
        # Reserve 25% for generation and keep 25% recent verbatim, leaving 50%
        # of the window for system/tool context and working turns between compactions.
        window = model["contextWindow"]
        settings["compaction"] = {
            "enabled": True,
            "reserveTokens": max(model.get("maxTokens", 0), window // 4),
            "keepRecentTokens": window // 4,
        }
    if dry_run:
        print(f"Would configure {agent_dir} for {settings['defaultModel']}")
        return
    agent_dir.mkdir(parents=True, exist_ok=True)
    instructions = agent_dir / "AGENTS.md"
    target_instructions = ROOT / "pi/agent/AGENTS.md"
    if instructions.is_symlink() and instructions.resolve() != target_instructions.resolve():
        instructions.unlink()
    if not instructions.exists() and not instructions.is_symlink():
        instructions.symlink_to(target_instructions)
    skills = agent_dir / "skills"
    if skills.is_symlink() and skills.resolve() == ROOT / "pi/agent/skills":
        skills.unlink()
    for legacy in ("npm", "pi-subagents", "settings.json.template", "settings.json.bak", "auth.json.bak", "crashes.json"):
        stale = agent_dir / legacy
        if stale.is_symlink() or stale.is_file():
            stale.unlink()
        elif stale.is_dir():
            import shutil as _shutil
            _shutil.rmtree(stale)
    models["providers"]["ollama"]["baseUrl"] = ollama_api().rstrip("/") + "/v1"
    write_json(agent_dir / "settings.json", settings)
    write_json(agent_dir / "models.json", models)
    print(f"pi-agent: {settings['defaultModel']}")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--agent-dir", type=Path, default=Path(os.environ.get("PI_CODING_AGENT_DIR", Path.home() / ".pi/agent")))
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args(argv)
    try:
        install(args.agent_dir.expanduser().absolute(), args.dry_run)
    except (OSError, ValueError) as error:
        parser.exit(1, f"pi config failed: {error}\n")


if __name__ == "__main__":
    main()
