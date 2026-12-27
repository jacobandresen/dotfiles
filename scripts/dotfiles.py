#!/usr/bin/env python3
"""Host setup and model commands for this repository."""

import argparse
from contextlib import closing
import getpass
import json
import os
from pathlib import Path
import platform
import re
import shutil
import sqlite3
import subprocess
import sys
import tarfile
import tempfile
import time
import urllib.request

import pi_config
import hashes
from host_tools import (
    HOME,
    ROOT,
    api_json,
    api_ready,
    coding_base_model,
    coding_model,
    coding_modelfile,
    coding_template_markers,
    docker_desktop_settings,
    docker_slice,
    docker_systemd_override,
    gpu_vram_mib,
    has_model,
    ollama_api,
    ollama_context_length,
    ollama_env_values,
    ollama_systemd_override,
    ram_profile,
    render_ollama_env,
    run,
)

DOCKER_APP = Path("/Applications/Docker.app")
DOCKER_DAEMON_CONFIG = Path("/etc/docker/daemon.json")
OLLAMA_APP = Path("/Applications/Ollama.app")
NEOVIM_VERSION = "v0.12.7"
NEOVIM_SHA256 = hashes.DEPENDENCY_HASHES["neovim"]
PI_NODE = (22, 19)  # oldest Node that pi supports
OLLAMA_VERSION = "v0.40.17"
OLLAMA_SHA256 = hashes.DEPENDENCY_HASHES["ollama"]
LAZYDOCKER_VERSION = "0.24.4"
LAZYDOCKER_SHA256 = hashes.DEPENDENCY_HASHES["lazydocker"]
COMPOSE_VERSION = "v5.6.0"
COMPOSE_SHA256 = hashes.DEPENDENCY_HASHES["compose"]
FONT_VERSION = "v3.5.1"
FONT_SHA256 = hashes.DEPENDENCY_HASHES["font"]
BREW_COMMIT = "35da6871c4be7d7fdab2fd505fb7fa667926a2a5"
BREW_SHA256 = hashes.DEPENDENCY_HASHES["homebrew"]
ZSH_COMMIT = "60c9a7a839b790cd905d0fd4419435124fd1bdc0"


def fail(message):
    raise RuntimeError(message)


def download_verified(url, path, sha256):
    try:
        urllib.request.urlretrieve(url, path)
    except OSError as exc:
        fail(f"Download failed: {exc}")
    if hashes.sha256(path) != sha256:
        path.unlink()
        fail(f"SHA-256 mismatch for {url}")


def release_asset(repo, version, filename, path, sha256):
    download_verified(f"https://github.com/{repo}/releases/download/{version}/{filename}", path, sha256)


def architecture(mapping):
    arch = "arm64" if platform.machine() in ("aarch64", "arm64") else platform.machine()
    if arch not in mapping:
        fail(f"Unsupported architecture: {platform.machine()}")
    return arch


def extract_verified_tar(archive, destination):
    with tarfile.open(archive) as tar:
        if hasattr(tarfile, "data_filter"):
            tar.extractall(destination, filter="data")
        else:
            for member in tar.getmembers():
                if member.name.startswith("/") or ".." in Path(member.name).parts or member.issym() or member.islnk():
                    fail(f"Unsafe archive member: {member.name}")
            tar.extractall(destination)


def link(args):
    source, target = Path(args.source).resolve(), Path(args.target)
    if not source.exists():
        fail(f"Missing source: {source}")
    if target.is_symlink():
        if target.resolve() != source:
            fail(f"{target} points elsewhere")
        print(f"  ✓ {target} already symlinked")
        return
    if target.exists():
        if args.policy == "skip":
            print(f"  ⚠ {target} exists and is not a symlink — skipping")
            return
        backup = target.with_name(target.name + ".bak")
        if backup.exists() or backup.is_symlink():
            fail(f"Backup already exists: {backup}")
        target.rename(backup)
        print(f"  ✓ backed up {target} -> {backup}")
    target.parent.mkdir(parents=True, exist_ok=True)
    target.symlink_to(source)
    print(f"  ✓ {target} -> {source}")


def compatible_nvim(path):
    result = run(path, "--version", check=False, capture_output=True, text=True)
    match = re.search(r"NVIM v(\d+)\.(\d+)", result.stdout)
    return result.returncode == 0 and match is not None and tuple(map(int, match.groups())) >= (0, 12)


def install_neovim(_):
    current = shutil.which("nvim")
    if current and compatible_nvim(current):
        print("Neovim >= 0.12 is already installed")
        return
    arch = architecture(NEOVIM_SHA256)
    archive = f"nvim-linux-{arch}"
    with tempfile.TemporaryDirectory() as work:
        tar_path = Path(work) / "nvim.tar.gz"
        release_asset("neovim/neovim", NEOVIM_VERSION, archive + ".tar.gz", tar_path, NEOVIM_SHA256[arch])
        extract_verified_tar(tar_path, work)
        binary = Path(work) / archive / "bin/nvim"
        if not compatible_nvim(str(binary)):
            fail("Pinned Neovim release is older than 0.12")
        first = run(str(binary), "--version", capture_output=True, text=True).stdout.splitlines()[0]
        destination = HOME / ".local/share/neovim" / (first.replace(" ", "_").replace("/", "_") + f"-{arch}")
        target = HOME / ".local/bin/nvim"
        if target.exists() and not target.is_symlink():
            fail("Refusing to overwrite an existing ~/.local/bin/nvim executable")
        destination.parent.mkdir(parents=True, exist_ok=True)
        if not destination.exists():
            shutil.copytree(Path(work) / archive, destination)
        target.parent.mkdir(parents=True, exist_ok=True)
        target.unlink(missing_ok=True)
        target.symlink_to(destination / "bin/nvim")
        print(f"Installed Neovim in {destination}")


def docker_macos(_):
    profile = ram_profile()
    desired = docker_desktop_settings(profile)
    if not DOCKER_APP.is_dir():
        print("  Docker Desktop not found — skipping (make deps-docker-macos)")
        return
    group = HOME / "Library/Group Containers/group.com.docker"
    settings = next((path for path in (group / "settings-store.json", group / "settings.json") if path.is_file()), group / "settings-store.json")
    if not settings.exists():
        group.mkdir(parents=True, exist_ok=True)
        settings.write_text("{}\n")
        print(f"  created {settings} (first run)")
    current = json.loads(settings.read_text())
    changes = {key: value for key, value in desired.items() if current.get(key) != value}
    print(f"  RAM profile: {profile}")
    if not changes:
        print(f"  Docker Desktop settings already match the {profile} profile")
        return
    running = run("pgrep", "-x", "Docker", check=False, stdout=subprocess.DEVNULL).returncode == 0 or run("pgrep", "-f", "Docker Desktop", check=False, stdout=subprocess.DEVNULL).returncode == 0
    if running:
        print("  quitting Docker Desktop before rewriting its settings...")
        run("osascript", "-e", 'quit app "Docker"', check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        for _ in range(30):
            if run("pgrep", "-f", "Docker Desktop", check=False, stdout=subprocess.DEVNULL).returncode != 0:
                break
            time.sleep(1)
        else:
            fail("Docker Desktop did not quit; settings were not changed")
    shutil.copy2(settings, settings.with_name(settings.name + ".bak"))
    for key, value in changes.items():
        print(f"     {key}: {current.get(key)!r} -> {value!r}")
    current.update(changes)
    settings.write_text(json.dumps(current, indent=2) + "\n")
    print(f"  {settings} updated (backup at {settings}.bak)")
    if running:
        run("open", "-a", "Docker")
        print(f"  Docker Desktop restarted with the {profile} profile")
    else:
        print("  settings applied — they take effect next time Docker Desktop starts")


def ollama_macos(_):
    source = ROOT / "ollama/ollama.env"
    if not source.is_file():
        fail(f"No Ollama config at {source}")
    app = OLLAMA_APP
    if not shutil.which("ollama") and not app.is_dir():
        print("  Ollama not found — skipping (brew install --cask ollama)")
        return
    values = ollama_env_values(ROOT, ram_profile())
    database = HOME / "Library/Application Support/Ollama/db.sqlite"
    context = values.get("OLLAMA_CONTEXT_LENGTH")
    current_context = None
    if context and database.is_file():
        with closing(sqlite3.connect(database)) as db:
            row = db.execute("select context_length from settings limit 1").fetchone()
            current_context = str(row[0]) if row else None
    needs_update = current_context is not None and current_context != context
    running = run("pgrep", "-x", "Ollama", check=False, stdout=subprocess.DEVNULL).returncode == 0
    if running and needs_update:
        print("  quitting Ollama.app before reconfiguring...")
        if run("osascript", "-e", 'quit app "Ollama"', check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode:
            run("pkill", "-x", "Ollama", check=False)
        time.sleep(3)
    for key, value in values.items():
        run("launchctl", "setenv", key, value)
        print(f"     {key}={value}")
    env_path = HOME / ".ollama/dotfiles.env"
    env_path.parent.mkdir(parents=True, exist_ok=True)
    env_text = render_ollama_env(values)
    if not env_path.exists() or env_path.read_text() != env_text:
        env_path.write_text(env_text)
        print("  wrote ~/.ollama/dotfiles.env (sourced by ~/.zshrc)")
    if context and database.is_file():
        if current_context is None:
            print("  Ollama.app has no settings row yet (finish its first-run setup, then re-run)", file=sys.stderr)
        elif needs_update:
            with closing(sqlite3.connect(database)) as db, db:
                with closing(sqlite3.connect(str(database) + ".bak")) as backup:
                    db.backup(backup)
                db.execute("update settings set context_length=?", (int(context),))
            print(f"  Ollama.app context length {current_context} -> {context} (backup at db.sqlite.bak)")
        else:
            print(f"  Ollama.app context length already {context}")
    elif context:
        print("  Ollama.app settings store not found; context length applies only to a shell-started 'ollama serve'")
    if app.is_dir():
        if not running or needs_update:
            run("open", "-a", "Ollama")
            print("  Ollama.app running")
        else:
            print("  Ollama.app already running")
    elif running:
        print("  Ollama.app was running but is not installed at /Applications — not restarted", file=sys.stderr)
    else:
        print("  Ollama.app not installed — env applied for CLI 'ollama serve' only")


def install_homebrew(_):
    if shutil.which("brew"):
        return
    with tempfile.TemporaryDirectory() as work:
        script = Path(work) / "install.sh"
        download_verified(f"https://raw.githubusercontent.com/Homebrew/install/{BREW_COMMIT}/install.sh", script, BREW_SHA256)
        run("/bin/bash", str(script))


def pi_updatable():
    """pi comes from npm in a folder this user owns, so `pi update` works without sudo."""
    program = shutil.which("pi")
    modules = [path for path in Path(program).resolve().parents if path.name == "node_modules"] if program else []
    return bool(modules) and os.access(modules[-1], os.W_OK)


def install_pi():
    node = shutil.which("node")
    version = run(node, "--version", capture_output=True, text=True).stdout.strip() if node else "none"
    found = re.match(r"v(\d+)\.(\d+)", version)
    if not found or tuple(map(int, found.groups())) < PI_NODE:
        fail(f"pi needs Node {PI_NODE[0]}.{PI_NODE[1]} or newer (found: {version}). "
             "Install it from https://nodejs.org/en/download and run this again")
    link = HOME / ".local/bin/pi"  # on PATH for desktop applications too
    if link.exists() and not link.is_symlink():
        fail(f"Refusing to overwrite {link}")
    prefix = Path(run("npm", "prefix", "--global", capture_output=True, text=True).stdout.strip())
    modules = prefix / "lib/node_modules"
    if not os.access(modules if modules.exists() else prefix, os.W_OK):
        prefix = HOME / ".local"
    link.parent.mkdir(parents=True, exist_ok=True)
    link.unlink(missing_ok=True)
    run("npm", "install", "--global", "--prefix", str(prefix), "--ignore-scripts", "@earendil-works/pi-coding-agent")
    if prefix / "bin" != link.parent:
        link.symlink_to(prefix / "bin/pi")
    run(str(link), "--version")


def install_ollama_binary():
    arch = architecture(OLLAMA_SHA256)
    name = f"ollama-linux-{'amd64' if arch == 'x86_64' else 'arm64'}.tar.zst"
    with tempfile.TemporaryDirectory() as work:
        archive = Path(work) / name
        release_asset("ollama/ollama", OLLAMA_VERSION, name, archive, OLLAMA_SHA256[arch])
        run("sudo", "tar", "--zstd", "-xf", str(archive), "-C", "/usr/local")
    if run("id", "ollama", check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode:
        run("sudo", "useradd", "--system", "--user-group", "--create-home", "--home-dir", "/usr/share/ollama", "--shell", "/usr/sbin/nologin", "ollama")
    for group in ("render", "video"):
        if run("getent", "group", group, check=False, stdout=subprocess.DEVNULL).returncode == 0:
            run("sudo", "usermod", "-aG", group, "ollama")
    service = "[Unit]\nDescription=Ollama Service\nAfter=network-online.target\n\n[Service]\nExecStart=/usr/local/bin/ollama serve\nUser=ollama\nGroup=ollama\nRestart=always\nRestartSec=3\n\n[Install]\nWantedBy=multi-user.target\n"
    run("sudo", "tee", "/etc/systemd/system/ollama.service", input=service.encode(), stdout=subprocess.DEVNULL)
    run("sudo", "systemctl", "daemon-reload")
    run("sudo", "systemctl", "enable", "--now", "ollama")


def install_lazydocker_binary():
    arch = architecture(LAZYDOCKER_SHA256)
    name = f"lazydocker_{LAZYDOCKER_VERSION}_Linux_{arch}.tar.gz"
    target = HOME / ".local/bin/lazydocker"
    with tempfile.TemporaryDirectory() as work:
        archive = Path(work) / name
        release_asset("jesseduffield/lazydocker", f"v{LAZYDOCKER_VERSION}", name, archive, LAZYDOCKER_SHA256[arch])
        with tarfile.open(archive) as tar:
            binary = tar.extractfile("lazydocker")
            if binary is None:
                fail("Lazydocker archive has no binary")
            target.parent.mkdir(parents=True, exist_ok=True)
            with tempfile.NamedTemporaryFile(dir=target.parent, delete=False) as output:
                staged = Path(output.name)
                shutil.copyfileobj(binary, output)
            try:
                staged.chmod(0o755)
                staged.replace(target)
            finally:
                staged.unlink(missing_ok=True)


def cli_tools(_):
    zsh = Path(os.environ.get("ZSH", HOME / ".oh-my-zsh"))
    if not (zsh / "oh-my-zsh.sh").is_file():
        zsh.parent.mkdir(parents=True, exist_ok=True)
        run("git", "clone", "--no-checkout", "https://github.com/ohmyzsh/ohmyzsh.git", str(zsh))
        run("git", "-C", str(zsh), "checkout", "--detach", ZSH_COMMIT)
    if not shutil.which("fd") and shutil.which("fdfind"):
        target = HOME / ".local/bin/fd"
        target.parent.mkdir(parents=True, exist_ok=True)
        if not target.exists() and not target.is_symlink():
            target.symlink_to(shutil.which("fdfind"))
    if not pi_updatable():
        install_pi()
    if not shutil.which("ollama"):
        if platform.system() == "Darwin":
            fail("Install Ollama with: brew install --cask ollama")
        install_ollama_binary()
    if not shutil.which("lazydocker"):
        if platform.system() == "Darwin":
            run("brew", "install", "lazydocker")
        else:
            install_lazydocker_binary()


def install_compose(_):
    if run("docker", "compose", "version", check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0:
        print("  ✓ docker compose already installed")
        return
    target = HOME / ".docker/cli-plugins/docker-compose"
    target.parent.mkdir(parents=True, exist_ok=True)
    arch = architecture(COMPOSE_SHA256)
    with tempfile.NamedTemporaryFile(dir=target.parent, delete=False) as handle:
        temporary = Path(handle.name)
    try:
        release_asset("docker/compose", COMPOSE_VERSION, f"docker-compose-linux-{arch}", temporary, COMPOSE_SHA256[arch])
        temporary.chmod(0o755)
        temporary.replace(target)
    finally:
        temporary.unlink(missing_ok=True)
    run("docker", "compose", "version")


def install_fonts(_):
    installed = run("fc-list", check=False, capture_output=True, text=True).stdout.casefold() if shutil.which("fc-list") else ""
    if "jetbrainsmono nerd font mono" in installed:
        print("  ✓ JetBrainsMono Nerd Font Mono already installed")
    elif platform.system() == "Darwin":
        run("brew", "install", "--cask", "font-jetbrains-mono-nerd-font")
    else:
        fonts_root = HOME / ".local/share/fonts"
        destination = fonts_root / "JetBrainsMonoNerdFont"
        with tempfile.TemporaryDirectory() as work:
            archive = Path(work) / "JetBrainsMono.tar.xz"
            release_asset("ryanoasis/nerd-fonts", FONT_VERSION, "JetBrainsMono.tar.xz", archive, FONT_SHA256)
            destination.mkdir(parents=True, exist_ok=True)
            run("tar", "-xJf", str(archive), "-C", str(destination))
        run("fc-cache", "-f", str(fonts_root), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        print(f"  ✓ JetBrainsMono Nerd Font -> {destination}")


def install_ollama(_):
    if platform.system() == "Darwin":
        ollama_macos(None)
        return
    if platform.system() != "Linux":
        print(f"  ⚠ skipping Ollama tuning (unsupported OS: {platform.system()})")
        return
    profile = ram_profile()
    override = ollama_systemd_override(profile)
    service = (ROOT / "ollama/ollama-warm-model.service").read_text()
    service = service.replace("__USER__", getpass.getuser()).replace("__REPO_DIR__", str(ROOT))
    env_text = render_ollama_env(ollama_env_values(ROOT, profile))
    sysctl = ROOT / "ollama/ollama.sysctl"
    run("sudo", "cp", str(sysctl), "/etc/sysctl.d/60-ollama.conf")
    run("sudo", "sysctl", "-p", "/etc/sysctl.d/60-ollama.conf")
    run("sudo", "install", "-d", "-m", "755", "/etc/ollama")
    run("sudo", "tee", "/etc/ollama/dotfiles.env", input=env_text.encode(), stdout=subprocess.DEVNULL)
    run("sudo", "mkdir", "-p", "/etc/systemd/system/ollama.service.d")
    run("sudo", "tee", "/etc/systemd/system/ollama.service.d/override.conf", input=override.encode(), stdout=subprocess.DEVNULL)
    run("sudo", "tee", "/etc/systemd/system/ollama-warm-model.service", input=service.encode(), stdout=subprocess.DEVNULL)
    run("sudo", "systemctl", "daemon-reload")
    run("sudo", "systemctl", "restart", "ollama")
    print("  ✓ Ollama and warm-model service installed")


def install_docker(_):
    if platform.system() == "Darwin":
        docker_macos(None)
        return
    if platform.system() != "Linux":
        print(f"  ⚠ skipping Docker tuning (unsupported OS: {platform.system()})")
        return
    if not shutil.which("docker") and run("systemctl", "list-unit-files", "docker.service", check=False,
                                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode:
        print("  ⚠ Docker not found — skipping (install it first)")
        return
    profile = ram_profile()
    override = docker_systemd_override(profile)
    daemon_config = DOCKER_DAEMON_CONFIG
    settings = json.loads(daemon_config.read_text()) if daemon_config.exists() else {}
    if not isinstance(settings, dict):
        fail(f"{daemon_config} must contain a JSON object")
    parent = settings.get("cgroup-parent")
    if parent not in (None, "docker-workloads.slice"):
        fail(f"Refusing to replace existing Docker cgroup-parent: {parent}")
    settings["cgroup-parent"] = "docker-workloads.slice"
    with tempfile.TemporaryDirectory() as work:
        staged = Path(work) / "daemon.json"
        staged.write_text(json.dumps(settings, indent=2) + "\n")
        run("dockerd", "--validate", "--config-file", str(staged))
        run("sudo", "install", "-m", "644", str(staged), str(daemon_config))
    run("sudo", "mkdir", "-p", "/etc/systemd/system/docker.service.d")
    run("sudo", "tee", "/etc/systemd/system/docker.service.d/override.conf", input=override.encode(), stdout=subprocess.DEVNULL)
    run("sudo", "tee", "/etc/systemd/system/docker-workloads.slice", input=docker_slice(profile).encode(), stdout=subprocess.DEVNULL)
    run("sudo", "systemctl", "daemon-reload")
    containers = run("docker", "ps", "-q", capture_output=True, text=True)
    if containers.stdout.strip():
        print(f"  Docker {profile} profile installed; restart Docker and recreate containers when workloads are idle")
        return
    run("sudo", "systemctl", "restart", "docker")
    print(f"  ✓ Docker {profile} profile installed")


def show_profile(_):
    profile = ram_profile()
    vram = gpu_vram_mib()
    vram_line = f"\nGPU VRAM:       {vram} MiB" if vram is not None else ""
    print(f"RAM profile:    {profile}{vram_line}\nCoding model:   {coding_model(profile, vram_mib=vram)}\nContext length: {ollama_context_length(profile)}")
    if platform.system() == "Darwin":
        vm = docker_desktop_settings(profile)
        print(f"Ollama config:  ollama/ollama.env\nDocker config:  {vm['memoryMiB']} MiB VM / {vm['cpus']} CPUs")
    else:
        print(f"Ollama config:  ollama/ollama.env (+ ollama.service.d/override.conf)\nDocker config:  systemd {profile} override")


def doctor(_):
    commands = ("git", "curl", "python3", "zsh", "rg", "fd", "jq", "make", "cc", "pkg-config",
                "node", "npm", "unzip", "tar", "base64", "kitty", "mc", "pi", "ollama", "lazydocker", "fennel")
    missing = False
    for command in commands:
        found = shutil.which(command) is not None
        print(f"{'OK' if found else 'MISSING'} {command}")
        missing |= not found
    nvim = shutil.which("nvim")
    valid_nvim = bool(nvim and compatible_nvim(nvim))
    print(f"{'OK' if valid_nvim else 'MISSING/OLD'} Neovim >= 0.12")
    missing |= not valid_nvim
    zsh = Path(os.environ.get("ZSH", HOME / ".oh-my-zsh")) / "oh-my-zsh.sh"
    print(f"{'OK' if zsh.is_file() else 'MISSING'} Oh My Zsh")
    missing |= not zsh.is_file()
    docker = shutil.which("docker")
    compose = bool(docker and run(docker, "compose", "version", check=False, stdout=subprocess.DEVNULL,
                                   stderr=subprocess.DEVNULL).returncode == 0)
    optional = platform.system() == "Darwin"
    print(f"{'OK' if compose else 'OPTIONAL' if optional else 'MISSING'} Docker + Compose")
    if missing or (not optional and not compose):
        fail("Missing tools; run make deps")


def start_ollama():
    if platform.system() == "Darwin":
        try:
            if run("open", "-a", "Ollama", check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0:
                return
        except OSError:
            pass
    subprocess.Popen([shutil.which("ollama") or "ollama", "serve"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)


def model_current(model, profile=None):
    try:
        template = api_json("/api/show", {"model": model}).get("template", "")
        return all(marker in template for marker in coding_template_markers(profile))
    except OSError:
        return False


def create_model(model, profile=None, **kwargs):
    return run("ollama", "create", model, "-f", str(coding_modelfile(profile, ROOT)), **kwargs)


def use_model(args):
    profile = ram_profile()
    model = coding_model(profile)
    base_model = coding_base_model(profile)
    modelfile = coding_modelfile(profile, ROOT)
    keepalive = -1
    print(f"Setting up Ollama and pi-agent: {model} ({profile} profile)")
    if not shutil.which("ollama"):
        fail("Ollama not found — install it first.")
    if args.dry_run:
        if not api_ready():
            print(f"  [DRY-RUN] Would start Ollama at {ollama_api()}")
            print(f"  [DRY-RUN] Would ensure {model} is pulled and loaded (keep-alive {keepalive})")
        else:
            print(f"  {model} is present" if has_model(model)
                  else f"  [DRY-RUN] Would ensure {base_model} is pulled and build {model} from {modelfile.name}")
            print(f"  [DRY-RUN] Would load {model} (keep-alive {keepalive})")
        print(f"  [DRY-RUN] Would configure pi-agent for {model}")
        return
    if not api_ready():
        print(f"  Ollama not responding at {ollama_api()} — starting it...")
        start_ollama()
        for _ in range(10):
            if api_ready():
                break
            time.sleep(1)
    if not api_ready():
        fail(f"Ollama unreachable at {ollama_api()}")
    print(f"  Ollama responding at {ollama_api()}")
    if not has_model(model) or not model_current(model, profile):
        if not has_model(base_model):
            print(f"  pulling {base_model}...")
            run("ollama", "pull", base_model)
        print(f"  building {model} from {modelfile.name}...")
        create_model(model, profile)
    print(f"  loading {model} (keep-alive {keepalive})...")
    response = api_json("/api/chat", {
        "model": model,
        "messages": [],
        "stream": False,
        "think": False,
        "keep_alive": keepalive,
    }, timeout=900)
    if response.get("error"):
        fail(response["error"])
    print(f"  {model} loaded")
    pi_config.main([])


def verify_model(args):
    profile = ram_profile()
    models = [coding_model(profile)]
    base_model = coding_base_model(profile)
    prompt = "Create hello.c in the current directory: a C program that prints Hello, World! Then compile it with `cc hello.c -o hello` and run ./hello. Use your tools to do this; do not just show me the code."
    print(f"\n{'MODEL':22} {'WROTE':8} {'COMPILES':10} {'RUNS':9} VERDICT")
    print("-" * 70)
    failed = False
    for model in models:
        if not has_model(model):
            print(f"  creating {model}...", file=sys.stderr)
            if not has_model(base_model) and run("ollama", "pull", base_model, check=False,
                                                 stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode:
                print(f"{model:22} {'-':8} {'-':10} {'-':9} PULL FAILED")
                failed = True
                continue
            if create_model(model, profile, check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode:
                print(f"{model:22} {'-':8} {'-':10} {'-':9} CREATE FAILED")
                failed = True
                continue
        work = Path(tempfile.mkdtemp())
        with (work / "pi.log").open("w") as log:
            run("pi", "-p", "--no-mcp", "--provider", "ollama", "--model", model, "--no-session", "-nc", prompt,
                cwd=work, stdout=log, stderr=subprocess.STDOUT, check=False)
        source = next((p for p in sorted(work.glob("*.c")) if p.stat().st_size), None)
        wrote = source is not None
        compiles = runs = False
        if source:
            with (work / "cc.log").open("w") as log:
                compiles = run(os.environ.get("CC", "cc"), "-std=c11", "-Wall", str(source), "-o", str(work / "verify.bin"),
                               stdout=log, stderr=subprocess.STDOUT, check=False).returncode == 0
            if compiles:
                result = run(str(work / "verify.bin"), check=False, capture_output=True, text=True)
                runs = result.returncode == 0 and "hello" in result.stdout.lower()
        verdict = "PASS" if runs else "FAIL"
        print(f"{model:22} {('yes' if wrote else 'no'):8} {('yes' if compiles else 'no'):10} {('yes' if runs else 'no'):9} {verdict}")
        if runs:
            shutil.rmtree(work)
        else:
            failed = True
            print(f"    artifacts: {work}", file=sys.stderr)
    if failed:
        fail("Model verification failed")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    for name, func in (("install-homebrew", install_homebrew), ("install-neovim", install_neovim), ("install-cli-tools", cli_tools),
                       ("install-compose", install_compose),
                       ("install-fonts", install_fonts), ("install-ollama", install_ollama),
                       ("install-docker", install_docker), ("show-profile", show_profile),
                       ("doctor", doctor)):
        commands.add_parser(name).set_defaults(func=func)
    p = commands.add_parser("install-link")
    p.add_argument("policy", choices=("skip", "backup"))
    p.add_argument("source")
    p.add_argument("target")
    p.set_defaults(func=link)
    p = commands.add_parser("use-model")
    p.add_argument("-n", "--dry-run", action="store_true")
    p.set_defaults(func=use_model)
    p = commands.add_parser("verify-model")
    p.set_defaults(func=verify_model)
    args = parser.parse_args(argv)
    args.func(args)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, RuntimeError, sqlite3.Error, subprocess.CalledProcessError) as exc:
        print(f"Error: {exc}", file=sys.stderr)
        sys.exit(1)
