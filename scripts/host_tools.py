"""Shared host, process, and Ollama helpers for the dotfiles CLI."""

import json
import os
from pathlib import Path
import platform
import subprocess
import urllib.request


ROOT = Path(__file__).resolve().parents[1]
HOME = Path.home()


def run(*args, check=True, **kwargs):
    return subprocess.run(args, check=check, **kwargs)


def ram_profile():
    if platform.system() == "Darwin":
        total = int(run("sysctl", "-n", "hw.memsize", capture_output=True, text=True).stdout)
    else:
        line = next(line for line in Path("/proc/meminfo").read_text().splitlines() if line.startswith("MemTotal:"))
        total = int(line.split()[1]) * 1024
    gib = total // (1024 ** 3)
    return "32gb" if gib >= 24 else "16gb" if gib >= 12 else "8gb"


MODELS = {
    "8gb": {
        "model": "ministral",
        "base": "ministral-3:3b",
        "modelfile": "ollama/Ministral.Modelfile",
        "markers": ("<CURSOR>",),
        "context_length": 8192,
    },
    "large": {
        "model": "mellum",
        "base": "hf.co/JetBrains/Mellum2.1-12B-A2.5B-Thinking-GGUF:Mellum2.1-12B-A2.5B-Thinking-Q4_K_M.gguf",
        "modelfile": "ollama/Mellum.Modelfile",
        "markers": ("(not $.Think)", "<fim_middle>"),
        "context_length": 32768,
    },
}


def model_spec(profile=None):
    return MODELS["8gb"] if (profile or ram_profile()) == "8gb" else MODELS["large"]


def coding_model(profile=None):
    return model_spec(profile)["model"]


def coding_base_model(profile=None):
    return model_spec(profile)["base"]


def coding_modelfile(profile=None, root=None):
    return (root or ROOT) / model_spec(profile)["modelfile"]


def coding_template_markers(profile=None):
    return model_spec(profile)["markers"]


def ollama_context_length(profile=None):
    return model_spec(profile)["context_length"]


def ollama_env_values(root=None, profile=None):
    source = (root or ROOT) / "ollama/ollama.env"
    values = dict(line.split("=", 1) for line in source.read_text().splitlines() if line and not line.startswith("#"))
    values.setdefault("OLLAMA_CONTEXT_LENGTH", str(ollama_context_length(profile)))
    return values


DOCKER_DESKTOP_BASE = {
    "autoStart": False,
    "openUIOnStartupDisabled": True,
    "useVirtualizationFrameworkVirtioFS": True,
    "useResourceSaver": True,
}

DOCKER_PROFILES = {
    "8gb": {
        "desktop": {"memoryMiB": 2048, "swapMiB": 1024, "cpus": 4, "diskSizeMiB": 32768},
        "systemd": ("2G", "3G"),
        "slice": ("2G", "3G", "512M"),
    },
    "16gb": {
        "desktop": {"memoryMiB": 4096, "swapMiB": 1024, "cpus": 4, "diskSizeMiB": 65536},
        "systemd": ("6G", "7G"),
        "slice": ("5G", "7G", "1G"),
    },
    "32gb": {
        "desktop": {"memoryMiB": 8192, "swapMiB": 2048, "cpus": 6, "diskSizeMiB": 131072},
        "systemd": ("12G", "13G"),
        "slice": ("10G", "12G", "1G"),
    },
}


def docker_desktop_settings(profile=None):
    return {**DOCKER_PROFILES[profile or ram_profile()]["desktop"], **DOCKER_DESKTOP_BASE}


def docker_systemd_override(profile=None):
    high, limit = DOCKER_PROFILES[profile or ram_profile()]["systemd"]
    return f"[Service]\nMemoryHigh={high}\nMemoryMax={limit}\n"


def docker_slice(profile=None):
    high, limit, swap = DOCKER_PROFILES[profile or ram_profile()]["slice"]
    return ("[Unit]\nDescription=Docker container memory budget\n\n"
            f"[Slice]\nMemoryHigh={high}\nMemoryMax={limit}\nMemorySwapMax={swap}\n")


def render_ollama_env(values):
    return "".join(f"{key}={value}\n" for key, value in values.items())


def ollama_api():
    host = os.environ.get("OLLAMA_HOST", "http://127.0.0.1:11434")
    return host if host.startswith(("http://", "https://")) else f"http://{host}"


def api_json(path, data=None, timeout=3):
    body = json.dumps(data).encode() if data is not None else None
    req = urllib.request.Request(ollama_api() + path, data=body)
    if body is not None:
        req.add_header("Content-Type", "application/json")
    with urllib.request.urlopen(req, timeout=timeout) as response:
        return json.load(response)


def api_ready(path="/api/version"):
    try:
        api_json(path)
        return True
    except (OSError, ValueError):
        return False


def has_model(model):
    wanted = model if ":" in model else f"{model}:latest"
    result = run("ollama", "list", check=False, capture_output=True, text=True)
    return result.returncode == 0 and any(line.split()[0] == wanted for line in result.stdout.splitlines()[1:] if line.split())
