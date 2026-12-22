HISTFILE="$HOME/.zsh_history"
HISTSIZE=10000
SAVEHIST=10000

setopt autocd
setopt hist_ignore_all_dups
setopt hist_ignore_space
setopt hist_reduce_blanks
setopt share_history

autoload -Uz compinit
compinit
bindkey -e

zstyle ':completion:*' menu select
PROMPT='%F{cyan}%n%f@%F{blue}%m%f %F{magenta}%~%f %# '

typeset -g ARCH_DOTS_ROOT="${${(%):-%x}:A:h}/../../.."

alias ll='eza -lah --group-directories-first'
alias la='eza -a --group-directories-first'
alias update='bash "$ARCH_DOTS_ROOT/update.sh"'
alias check-updates='bash "$ARCH_DOTS_ROOT/scripts/check-updates.sh"'
alias doctor='bash "$ARCH_DOTS_ROOT/scripts/doctor.sh"'
alias wallpaper='bash "$ARCH_DOTS_ROOT/scripts/set-wallpaper.sh"'
