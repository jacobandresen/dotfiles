"""Install the local pi-agent configuration for this host's coding model."""

import json
import os
from pathlib import Path
import shutil
import tempfile

from host_tools import ROOT, coding_model, ollama_api, ollama_context_length, ram_profile

# Left in the pi config directory by earlier versions of this setup.
LEGACY = ("npm", "pi-subagents", "settings.json.template", "settings.json.bak", "auth.json.bak", "crashes.json")


def write_json(path, value):
    data = json.dumps(value, indent=2) + "\n"
    if path.is_file() and not path.is_symlink() and path.read_text() == data:
        return
    fd, name = tempfile.mkstemp(dir=path.parent, prefix=f".{path.name}.")
    try:
        with os.fdopen(fd, "w") as stream:
            stream.write(data)
        os.replace(name, path)
    finally:
        if os.path.exists(name):
            os.unlink(name)


def link(path, target):
    """Point path at target atomically, so overlapping installs cannot collide."""
    if path.is_symlink() and path.readlink() == target:
        return
    with tempfile.TemporaryDirectory(dir=path.parent) as work:
        staged = Path(work) / path.name
        staged.symlink_to(target)
        os.replace(staged, path)


def install(agent_dir):
    if agent_dir.resolve().is_relative_to(ROOT) or agent_dir.is_symlink() or agent_dir.parent.is_symlink():
        raise ValueError("pi config directory must be a real directory outside this repository")
    source = ROOT / "pi/agent"
    profile = ram_profile()
    active_model = coding_model(profile)
    context = ollama_context_length(profile)
    settings = json.loads((source / "settings.json.template").read_text())
    if settings.get("defaultModel") == "auto":
        settings["defaultModel"] = active_model
    models = json.loads((source / "models.json").read_text())
    ollama = models["providers"]["ollama"]
    ollama["baseUrl"] = ollama_api().rstrip("/") + "/v1"
    for entry in ollama["models"]:
        window = context if entry["id"] == active_model else min(entry["contextWindow"], context)
        entry["contextWindow"] = window
        entry["maxTokens"] = min(entry["maxTokens"], window // 4)
        if entry["id"] == settings["defaultModel"]:
            # Reserve 25% for generation and keep 25% recent verbatim, leaving 50%
            # of the window for system/tool context and working turns between compactions.
            settings["compaction"] = {"enabled": True, "reserveTokens": window // 4, "keepRecentTokens": window // 4}
    agent_dir.mkdir(parents=True, exist_ok=True)
    instructions = agent_dir / "AGENTS.md"
    if instructions.is_symlink() or not instructions.exists():
        link(instructions, source / "AGENTS.md")
    skills = agent_dir / "skills"
    if (source / "skills").is_dir():
        if skills.is_symlink() or not skills.exists():
            link(skills, source / "skills")
    elif skills.is_symlink() and skills.resolve() == source / "skills":
        skills.unlink()
    for name in LEGACY:
        stale = agent_dir / name
        if stale.is_dir() and not stale.is_symlink():
            shutil.rmtree(stale)
        else:
            stale.unlink(missing_ok=True)
    write_json(agent_dir / "settings.json", settings)
    write_json(agent_dir / "models.json", models)
    print(f"pi-agent: {settings['defaultModel']}")


def main(_=None):
    install(Path(os.environ.get("PI_CODING_AGENT_DIR", Path.home() / ".pi/agent")).expanduser().absolute())
