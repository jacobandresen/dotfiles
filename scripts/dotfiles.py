#!/usr/bin/env python3
"""Host setup and model commands for this repository."""

import argparse
from contextlib import closing
import getpass
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import time
import urllib.request

import pi_config
from hashes import PINS
from host_tools import (
    HOME,
    MODELS,
    ROOT,
    api_json,
    api_ready,
    coding_model,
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
OH_MY_ZSH = Path(os.environ.get("ZSH", HOME / ".oh-my-zsh"))
PI_NODE = (22, 19)  # oldest Node that pi supports


def fail(message):
    raise RuntimeError(message)


def succeeds(*args):
    return run(*args, check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0


def download_verified(url, path, sha256):
    try:
        urllib.request.urlretrieve(url, path)
    except OSError as exc:
        fail(f"Download failed: {exc}")
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        while chunk := stream.read(1024 * 1024):
            digest.update(chunk)
    if digest.hexdigest() != sha256:
        path.unlink()
        fail(f"SHA-256 mismatch for {url}")


def release_asset(name, directory):
    """Download this host's pinned release asset, verify it, and return its path."""
    pin = PINS[name]
    arch = "arm64" if platform.machine() == "aarch64" else platform.machine()
    asset = pin["assets"].get("any") or pin["assets"].get(arch)
    if not asset:
        fail(f"Unsupported architecture: {arch}")
    path = Path(directory) / asset["name"]
    download_verified(f"https://github.com/{pin['repo']}/releases/download/{pin['version']}/{asset['name']}", path, asset["sha256"])
    return path


def sudo_write(path, text):
    run("sudo", "mkdir", "-p", str(Path(path).parent))
    run("sudo", "tee", path, input=text.encode(), stdout=subprocess.DEVNULL)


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
    target = HOME / ".local/bin/nvim"
    if target.exists() and not target.is_symlink():
        fail("Refusing to overwrite an existing ~/.local/bin/nvim executable")
    destination = HOME / ".local/share/neovim" / PINS["neovim"]["version"]
    with tempfile.TemporaryDirectory() as work:
        archive = release_asset("neovim", work)
        destination.mkdir(parents=True, exist_ok=True)
        run("tar", "-xzf", str(archive), "-C", str(destination), "--strip-components=1")
    if not compatible_nvim(str(destination / "bin/nvim")):
        fail("The pinned Neovim release is older than 0.12 or does not run on this host")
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
    running = succeeds("pgrep", "-x", "Docker") or succeeds("pgrep", "-f", "Docker Desktop")
    if running:
        print("  quitting Docker Desktop before rewriting its settings...")
        succeeds("osascript", "-e", 'quit app "Docker"')
        for _ in range(30):
            if not succeeds("pgrep", "-f", "Docker Desktop"):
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
    app = OLLAMA_APP
    if not shutil.which("ollama") and not app.is_dir():
        print("  Ollama not found — skipping (brew install --cask ollama)")
        return
    values = ollama_env_values(ram_profile())
    database = HOME / "Library/Application Support/Ollama/db.sqlite"
    context = values["OLLAMA_CONTEXT_LENGTH"]
    current_context = None
    if database.is_file():
        with closing(sqlite3.connect(database)) as db:
            row = db.execute("select context_length from settings limit 1").fetchone()
            current_context = str(row[0]) if row else None
    needs_update = current_context is not None and current_context != context
    running = succeeds("pgrep", "-x", "Ollama")
    if running and needs_update:
        print("  quitting Ollama.app before reconfiguring...")
        if not succeeds("osascript", "-e", 'quit app "Ollama"'):
            succeeds("pkill", "-x", "Ollama")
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
    if database.is_file():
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
    else:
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
        pin = PINS["homebrew"]
        download_verified(f"https://raw.githubusercontent.com/Homebrew/install/{pin['commit']}/install.sh", script, pin["sha256"])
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
    with tempfile.TemporaryDirectory() as work:
        run("sudo", "tar", "--zstd", "-xf", str(release_asset("ollama", work)), "-C", "/usr/local")
    if not succeeds("id", "ollama"):
        run("sudo", "useradd", "--system", "--user-group", "--create-home", "--home-dir", "/usr/share/ollama", "--shell", "/usr/sbin/nologin", "ollama")
    for group in ("render", "video"):
        if succeeds("getent", "group", group):
            run("sudo", "usermod", "-aG", group, "ollama")
    service = "[Unit]\nDescription=Ollama Service\nAfter=network-online.target\n\n[Service]\nExecStart=/usr/local/bin/ollama serve\nUser=ollama\nGroup=ollama\nRestart=always\nRestartSec=3\n\n[Install]\nWantedBy=multi-user.target\n"
    sudo_write("/etc/systemd/system/ollama.service", service)
    run("sudo", "systemctl", "daemon-reload")
    run("sudo", "systemctl", "enable", "--now", "ollama")


def install_lazydocker_binary():
    with tempfile.TemporaryDirectory() as work:
        run("tar", "-xzf", str(release_asset("lazydocker", work)), "-C", work, "lazydocker")
        run("install", "-D", "-m", "755", f"{work}/lazydocker", str(HOME / ".local/bin/lazydocker"))


def cli_tools(_):
    if not (OH_MY_ZSH / "oh-my-zsh.sh").is_file():
        OH_MY_ZSH.parent.mkdir(parents=True, exist_ok=True)
        run("git", "clone", "--no-checkout", "https://github.com/ohmyzsh/ohmyzsh.git", str(OH_MY_ZSH))
        run("git", "-C", str(OH_MY_ZSH), "checkout", "--detach", PINS["oh-my-zsh"]["commit"])
    if not shutil.which("fd") and shutil.which("fdfind"):
        target = HOME / ".local/bin/fd"
        target.parent.mkdir(parents=True, exist_ok=True)
        if not target.exists() and not target.is_symlink():
            target.symlink_to(shutil.which("fdfind"))
    if not pi_updatable():
        install_pi()
    if platform.system() == "Linux":  # Homebrew installs these on macOS
        if not shutil.which("ollama"):
            install_ollama_binary()
        if not shutil.which("lazydocker"):
            install_lazydocker_binary()


def install_compose(_):
    if succeeds("docker", "compose", "version"):
        print("  ✓ docker compose already installed")
        return
    with tempfile.TemporaryDirectory() as work:
        run("install", "-D", "-m", "755", str(release_asset("compose", work)), str(HOME / ".docker/cli-plugins/docker-compose"))
    run("docker", "compose", "version")


def install_fonts(_):
    installed = run("fc-list", check=False, capture_output=True, text=True).stdout.casefold() if shutil.which("fc-list") else ""
    if "jetbrainsmono nerd font mono" in installed:
        print("  ✓ JetBrainsMono Nerd Font Mono already installed")
    elif platform.system() == "Darwin":
        run("brew", "install", "--cask", "font-jetbrains-mono-nerd-font")
    else:
        destination = HOME / ".local/share/fonts/JetBrainsMonoNerdFont"
        with tempfile.TemporaryDirectory() as work:
            archive = release_asset("font", work)
            destination.mkdir(parents=True, exist_ok=True)
            run("tar", "-xJf", str(archive), "-C", str(destination))
        succeeds("fc-cache", "-f", str(destination.parent))
        print(f"  ✓ JetBrainsMono Nerd Font -> {destination}")


def install_ollama(_):
    if platform.system() == "Darwin":
        ollama_macos(None)
        return
    profile = ram_profile()
    service = (ROOT / "ollama/ollama-warm-model.service").read_text()
    service = service.replace("__USER__", getpass.getuser()).replace("__REPO_DIR__", str(ROOT))
    run("sudo", "cp", str(ROOT / "ollama/ollama.sysctl"), "/etc/sysctl.d/60-ollama.conf")
    run("sudo", "sysctl", "-p", "/etc/sysctl.d/60-ollama.conf")
    sudo_write("/etc/ollama/dotfiles.env", render_ollama_env(ollama_env_values(profile)))
    sudo_write("/etc/systemd/system/ollama.service.d/override.conf", ollama_systemd_override(profile))
    sudo_write("/etc/systemd/system/ollama-warm-model.service", service)
    run("sudo", "systemctl", "daemon-reload")
    run("sudo", "systemctl", "restart", "ollama")
    print("  ✓ Ollama and warm-model service installed")


def install_docker(_):
    if platform.system() == "Darwin":
        docker_macos(None)
        return
    if not shutil.which("docker") and not succeeds("systemctl", "list-unit-files", "docker.service"):
        print("  ⚠ Docker not found — skipping (install it first)")
        return
    profile = ram_profile()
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
        run("sudo", "install", "-D", "-m", "644", str(staged), str(daemon_config))
    sudo_write("/etc/systemd/system/docker.service.d/override.conf", docker_systemd_override(profile))
    sudo_write("/etc/systemd/system/docker-workloads.slice", docker_slice(profile))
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
    print(f"RAM profile:    {profile}")
    if vram is not None:
        print(f"GPU VRAM:       {vram} MiB")
    print(f"Coding model:   {coding_model(profile)}\nContext length: {ollama_context_length(profile)}")
    if platform.system() == "Darwin":
        vm = docker_desktop_settings(profile)
        print(f"Docker config:  {vm['memoryMiB']} MiB VM / {vm['cpus']} CPUs")


def doctor(_):
    checks = {command: shutil.which(command) for command in (
        "git", "curl", "python3", "zsh", "rg", "fd", "jq", "make", "cc", "pkg-config",
        "node", "npm", "unzip", "tar", "kitty", "mc", "pi", "ollama", "lazydocker", "fennel")}
    nvim = shutil.which("nvim")
    checks["Neovim >= 0.12"] = nvim and compatible_nvim(nvim)
    checks["Oh My Zsh"] = (OH_MY_ZSH / "oh-my-zsh.sh").is_file()
    compose = shutil.which("docker") and succeeds("docker", "compose", "version")
    if compose or platform.system() != "Darwin":  # Docker Desktop is optional on macOS
        checks["Docker + Compose"] = compose
    for name, found in checks.items():
        print(f"{'OK' if found else 'MISSING'} {name}")
    if not all(checks.values()):
        fail("Missing tools; run make deps")


def start_ollama():
    if platform.system() == "Darwin" and succeeds("open", "-a", "Ollama"):
        return
    subprocess.Popen(["ollama", "serve"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)


def model_current(model):
    try:
        template = api_json("/api/show", {"model": model}).get("template", "")
    except OSError:  # also what a missing model answers
        return False
    return f'TEMPLATE """{template}"""' in MODELS[model]["modelfile"].read_text()


def ensure_model(model):
    """Build the model from its Modelfile when it is missing or its template is outdated."""
    if model_current(model):
        return
    base, modelfile = MODELS[model]["base"], MODELS[model]["modelfile"]
    if not has_model(base):
        print(f"  pulling {base}...")
        run("ollama", "pull", base)
    print(f"  building {model} from {modelfile.name}...")
    run("ollama", "create", model, "-f", str(modelfile))


def use_model(_):
    profile = ram_profile()
    model = coding_model(profile)
    print(f"Setting up Ollama and pi-agent: {model} ({profile} profile)")
    if not shutil.which("ollama"):
        fail("Ollama not found — install it first.")
    if not api_ready():
        print(f"  Ollama not responding at {ollama_api()} — starting it...")
        start_ollama()
        for _attempt in range(10):
            time.sleep(1)
            if api_ready():
                break
        else:
            fail(f"Ollama unreachable at {ollama_api()}")
    ensure_model(model)
    print(f"  loading {model}...")
    response = api_json("/api/chat", {
        "model": model,
        "messages": [],
        "stream": False,
        "think": False,
        "keep_alive": -1,
    }, timeout=900)
    if response.get("error"):
        fail(response["error"])
    pi_config.main()


def verify_model(_):
    model = coding_model(ram_profile())
    ensure_model(model)
    prompt = "Create hello.c in the current directory: a C program that prints Hello, World! Then compile it with `cc hello.c -o hello` and run ./hello. Use your tools to do this; do not just show me the code."
    work = Path(tempfile.mkdtemp())
    with (work / "pi.log").open("w") as log:
        run("pi", "-p", "--no-mcp", "--provider", "ollama", "--model", model, "--no-session", "-nc", prompt,
            cwd=work, stdout=log, stderr=subprocess.STDOUT, check=False)
    source = next((path for path in sorted(work.glob("*.c")) if path.stat().st_size), None)
    if not source:
        fail(f"{model} wrote no C program; see {work}")
    binary = work / "verify.bin"
    if run(os.environ.get("CC", "cc"), "-std=c11", "-Wall", str(source), "-o", str(binary), check=False).returncode:
        fail(f"{model} wrote a program that does not compile; see {work}")
    result = run(str(binary), check=False, capture_output=True, text=True)
    if result.returncode or "hello" not in result.stdout.lower():
        fail(f"{model} wrote a program that does not print Hello; see {work}")
    shutil.rmtree(work)
    print(f"  ✓ {model} wrote a C program that compiles and runs")


COMMANDS = {
    "install-homebrew": install_homebrew,
    "install-neovim": install_neovim,
    "install-cli-tools": cli_tools,
    "install-compose": install_compose,
    "install-fonts": install_fonts,
    "install-ollama": install_ollama,
    "install-docker": install_docker,
    "install-pi": pi_config.main,
    "use-model": use_model,
    "verify-model": verify_model,
    "ram-profile": show_profile,
    "doctor": doctor,
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    for name, func in COMMANDS.items():
        commands.add_parser(name).set_defaults(func=func)
    p = commands.add_parser("install-link")
    p.add_argument("policy", choices=("skip", "backup"))
    p.add_argument("source")
    p.add_argument("target")
    p.set_defaults(func=link)
    args = parser.parse_args()
    args.func(args)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, RuntimeError, sqlite3.Error, subprocess.CalledProcessError) as exc:
        print(f"Error: {exc}", file=sys.stderr)
        sys.exit(1)
