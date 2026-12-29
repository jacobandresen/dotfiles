.NOTPARALLEL:
.PHONY: install deps deps-macos deps-arch deps-debian deps-docker-macos
.PHONY: install-nvim install-zsh install-mc install-kitty install-vscode install-skills install-workflow
.PHONY: install-ollama install-docker install-fonts install-pi update-pi use-model verify-model ram-profile doctor

OS := $(shell uname -s)
PYTHON ?= python3
CLI := $(PYTHON) "$(CURDIR)/scripts/dotfiles.py"
LINK := $(CLI) install-link backup
VSCODE := $(HOME)/$(if $(filter Darwin,$(OS)),Library/Application Support,.config)/Code/User

install: deps install-nvim install-zsh install-mc install-kitty install-vscode install-skills install-workflow \
	install-ollama install-docker use-model

ifeq ($(OS),Darwin)
deps: deps-macos
else ifneq ($(wildcard /etc/arch-release),)
deps: deps-arch
else ifneq ($(wildcard /etc/debian_version),)
deps: deps-debian
else
deps:
	$(error Unsupported OS: $(OS))
endif

deps-macos:
	@$(CLI) install-homebrew
	brew install git neovim lazydocker lazygit luarocks fennel ripgrep fd jq make pkgconf node python zsh midnight-commander coreutils
	brew install --cask ollama kitty
	npm install --global --allow-scripts=tree-sitter-cli tree-sitter-cli
	@$(CLI) install-cli-tools
	@$(CLI) install-fonts
	@echo "Docker Desktop is optional: make deps-docker-macos"

deps-docker-macos:
	@[ -d /Applications/Docker.app ] || brew install --cask docker
	@$(CLI) install-docker

deps-arch:
	sudo pacman -Syu --needed git neovim curl python zsh ripgrep fd jq base-devel pkgconf nodejs npm unzip fontconfig kitty mc lazydocker lazygit luarocks fennel docker docker-compose zstd wl-clipboard xclip
	sudo npm install --global --allow-scripts=tree-sitter-cli tree-sitter-cli
	@$(CLI) install-cli-tools
	@$(CLI) install-fonts

deps-debian:
	sudo apt-get update
	sudo apt-get install -y git curl python3 zsh ripgrep fd-find jq build-essential pkg-config nodejs npm unzip fontconfig kitty mc docker.io zstd lazygit luarocks fennel wl-clipboard xclip
	sudo npm install --global --allow-scripts=tree-sitter-cli tree-sitter-cli
	@$(CLI) install-neovim
	@$(CLI) install-compose
	@$(CLI) install-cli-tools
	@$(CLI) install-fonts

install-nvim:
	@$(CLI) install-link skip "$(CURDIR)/nvim" "$(HOME)/.config/nvim"

install-zsh:
	@$(LINK) "$(CURDIR)/.zshrc" "$(HOME)/.zshrc"

install-mc:
	@$(LINK) "$(CURDIR)/mc/ini" "$(HOME)/.config/mc/ini"
	@$(LINK) "$(CURDIR)/mc/skins/tokyo-night-storm.ini" "$(HOME)/.local/share/mc/skins/tokyo-night-storm.ini"

install-kitty:
	@$(LINK) "$(CURDIR)/kitty" "$(HOME)/.config/kitty"
ifeq ($(OS),Linux)
	@$(LINK) "$(CURDIR)/kitty/dos-kitty.svg" "$(HOME)/.local/share/icons/hicolor/scalable/apps/kitty.svg"
endif

install-vscode:
	@$(LINK) "$(CURDIR)/vscode/User/settings.json" "$(VSCODE)/settings.json"

install-skills:
	@for skill in "$(CURDIR)"/skills/*; do \
		$(LINK) "$$skill" "$(HOME)/.agents/skills/$$(basename "$$skill")" || exit 1; \
	done

install-workflow:
	@$(LINK) "$(CURDIR)/scripts/git-pi" "$(HOME)/.local/bin/git-pi"

update-pi:
	@pi update --all

install-ollama install-docker install-fonts install-pi use-model verify-model ram-profile doctor:
	@$(CLI) $@
