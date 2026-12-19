export ZSH="$HOME/.oh-my-zsh"
ZSH_THEME="awesomepanda"
zstyle ':omz:update' mode disabled # disable automatic updates
plugins=()
if [ -r "$ZSH/oh-my-zsh.sh" ]; then
  source "$ZSH/oh-my-zsh.sh"
else
  print -u2 "Oh My Zsh is missing; run make deps in your dotfiles directory."
fi

# PATH (most-specific user bins first)
export PATH="$HOME/.local/bin:$PATH"

export NVM_DIR="$HOME/.nvm"
[ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"
[ -s "$NVM_DIR/bash_completion" ] && \. "$NVM_DIR/bash_completion"

# Issue worktrees + pi. Use `git-pi start <issue>` in one terminal tab per issue.
alias gdiff='git-pi diff'
alias gwt='git-pi list'
alias docker-compose='docker compose'

# Per-host development settings
[ -r "$HOME/.zshrc.dev" ] && source "$HOME/.zshrc.dev"

# `make install-ollama` writes the resolved Ollama env (including the host's
# RAM-profile OLLAMA_CONTEXT_LENGTH) to ~/.ollama/dotfiles.env (macOS) or
# /etc/ollama/dotfiles.env (Linux) so Ollama clients size prompts to the server.
for _ollama_env in "$HOME/.ollama/dotfiles.env" /etc/ollama/dotfiles.env; do
  if [ -r "$_ollama_env" ]; then
    set -a
    source "$_ollama_env"
    set +a
    break
  fi
done
unset _ollama_env

# Aliases
alias vim="nvim"

# Default editor (also what Midnight Commander's F4 uses, since its internal
# editor is disabled in ~/.config/mc/ini).
export EDITOR=nvim
export VISUAL=nvim

# No "Update Available" box when pi starts; `pi update` still checks.
export PI_SKIP_VERSION_CHECK=1

# Midnight Commander's F3 (View) uses $VIEWER when its internal viewer is off.
export VIEWER='nvim -R'
# Kept separate from $PAGER (less) so man/git paging is unaffected.
