"""Shared host, process, and Ollama helpers for the dotfiles CLI."""

import json
import os
from pathlib import Path
import platform
import shutil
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


def gpu_vram_mib():
    """Detected discrete GPU VRAM in MiB on Linux, or None (e.g. macOS unified memory)."""
    if platform.system() == "Darwin":
        return None
    sizes = []
    for path in Path("/sys/class/drm").glob("card*/device/mem_info_vram_total"):
        try:
            sizes.append(int(path.read_text().strip()) // (1024 ** 2))
        except (OSError, ValueError):
            pass
    if not sizes and shutil.which("nvidia-smi"):
        result = run("nvidia-smi", "--query-gpu=memory.total", "--format=csv,noheader,nounits",
                     check=False, capture_output=True, text=True)
        if result.returncode == 0:
            sizes = [int(line) for line in result.stdout.splitlines() if line.strip().isdigit()]
    return max(sizes, default=None)


MODELS = {
    "ministral": {
        "base": "ministral-3:3b",
        "modelfile": ROOT / "ollama/Ministral.Modelfile",
    },
    "mellum": {
        "base": "hf.co/JetBrains/Mellum2.1-12B-A2.5B-Thinking-GGUF:Mellum2.1-12B-A2.5B-Thinking-Q4_K_M.gguf",
        "modelfile": ROOT / "ollama/Mellum.Modelfile",
    },
}

OLLAMA_PROFILES = {
    "8gb": {"context_length": 8192, "systemd": ("5G", "1G")},
    "16gb": {"context_length": 16384, "systemd": ("9G", "1G")},
    "32gb": {"context_length": 32768, "systemd": ("13G", "3G")},
}

# Mellum Q4_K_M + KV cache needs >=10 GiB VRAM to avoid heavy PCIe CPU offload splits.
MELLUM_MIN_VRAM_MIB = 10240


def coding_model(profile):
    if profile == "8gb":
        return "ministral"
    vram = gpu_vram_mib()
    return "ministral" if vram is not None and vram < MELLUM_MIN_VRAM_MIB else "mellum"


def ollama_context_length(profile):
    return OLLAMA_PROFILES[profile]["context_length"]


def ollama_env_values(profile):
    lines = (ROOT / "ollama/ollama.env").read_text().splitlines()
    values = dict(line.split("=", 1) for line in lines if line and not line.startswith("#"))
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


def docker_desktop_settings(profile):
    return {**DOCKER_PROFILES[profile]["desktop"], **DOCKER_DESKTOP_BASE}


def ollama_systemd_override(profile):
    high, swap = OLLAMA_PROFILES[profile]["systemd"]
    return ("[Unit]\nWants=ollama-warm-model.service\n\n"
            "[Service]\nEnvironmentFile=/etc/ollama/dotfiles.env\n"
            f"MemoryHigh={high}\nMemorySwapMax={swap}\n")


def docker_systemd_override(profile):
    high, limit = DOCKER_PROFILES[profile]["systemd"]
    return f"[Service]\nMemoryHigh={high}\nMemoryMax={limit}\n"


def docker_slice(profile):
    high, limit, swap = DOCKER_PROFILES[profile]["slice"]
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


def api_ready():
    try:
        api_json("/api/version")
        return True
    except (OSError, ValueError):
        return False


def has_model(model):
    wanted = model if ":" in model else f"{model}:latest"
    result = run("ollama", "list", check=False, capture_output=True, text=True)
    return result.returncode == 0 and any(line.split()[0] == wanted for line in result.stdout.splitlines()[1:] if line.split())
