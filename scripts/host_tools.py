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
    vram_files = sorted(Path("/sys/class/drm").glob("card*/device/mem_info_vram_total"))
    sizes = []
    for path in vram_files:
        try:
            sizes.append(int(path.read_text().strip()) // (1024 ** 2))
        except (OSError, ValueError):
            pass
    if sizes:
        return max(sizes)
    if shutil.which("nvidia-smi"):
        res = run("nvidia-smi", "--query-gpu=memory.total", "--format=csv,noheader,nounits",
                  check=False, capture_output=True, text=True)
        if res.returncode == 0:
            parsed = [int(line.strip()) for line in res.stdout.splitlines() if line.strip().isdigit()]
            if parsed:
                return max(parsed)
    return None


MODEL_DEFS = {
    "ministral": {
        "model": "ministral",
        "base": "ministral-3:3b",
        "modelfile": "ollama/Ministral.Modelfile",
        "markers": ("<CURSOR>",),
    },
    "mellum": {
        "model": "mellum",
        "base": "hf.co/JetBrains/Mellum2.1-12B-A2.5B-Thinking-GGUF:Mellum2.1-12B-A2.5B-Thinking-Q4_K_M.gguf",
        "modelfile": "ollama/Mellum.Modelfile",
        "markers": ("(not $.Think)", "(or .Prompt .Suffix)", "<fim_pad>"),
    },
}

PROFILE_BUDGETS = {
    "8gb": {"context_length": 8192, "systemd": ("5G", "1G")},
    "16gb": {"context_length": 16384, "systemd": ("9G", "1G")},
    "32gb": {"context_length": 32768, "systemd": ("13G", "3G")},
}

# Mellum Q4_K_M + KV cache needs >=10 GiB VRAM to avoid heavy PCIe CPU offload splits.
MELLUM_MIN_VRAM_MIB = 10240
_DETECT = object()


def coding_model(profile=None, vram_mib=_DETECT):
    resolved_profile = profile or ram_profile()
    if resolved_profile == "8gb":
        return "ministral"
    vram = gpu_vram_mib() if vram_mib is _DETECT else vram_mib
    if vram is not None and vram < MELLUM_MIN_VRAM_MIB:
        return "ministral"
    return "mellum"


def model_spec(profile=None, vram_mib=_DETECT):
    resolved_profile = profile or ram_profile()
    name = coding_model(resolved_profile, vram_mib=vram_mib)
    return {**MODEL_DEFS[name], **PROFILE_BUDGETS[resolved_profile]}


def coding_base_model(profile=None, vram_mib=_DETECT):
    return MODEL_DEFS[coding_model(profile, vram_mib=vram_mib)]["base"]


def coding_modelfile(profile=None, root=None, vram_mib=_DETECT):
    return (root or ROOT) / MODEL_DEFS[coding_model(profile, vram_mib=vram_mib)]["modelfile"]


def coding_template_markers(profile=None, vram_mib=_DETECT):
    return MODEL_DEFS[coding_model(profile, vram_mib=vram_mib)]["markers"]


def ollama_context_length(profile=None):
    return PROFILE_BUDGETS[profile or ram_profile()]["context_length"]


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


def ollama_systemd_override(profile=None):
    high, swap = PROFILE_BUDGETS[profile or ram_profile()]["systemd"]
    return ("[Unit]\nWants=ollama-warm-model.service\n\n"
            "[Service]\nEnvironmentFile=/etc/ollama/dotfiles.env\n"
            f"MemoryHigh={high}\nMemorySwapMax={swap}\n")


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
