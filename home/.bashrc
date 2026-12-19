#
# ~/.bashrc
#

# If not running interactively, don't do anything
[[ $- != *i* ]] && return

alias ls='ls --color=auto'
alias grep='grep --color=auto'
alias steam='steam -forcedesktopscaling 1.5'

# PS1='[\[\e[1;92m\]\u\[\e[1;97m\]@\[\e[1;96m\]\h\[\e[0m\] \[\e[1;94m\]\w\[\e[0m\]]\$ ' -> CachyOS color scheme
PS1='(\[\e[1;97m\]\u@\[\e[1;34m\]\h\[\e[0m\] \W)\$ ' # SteamOS color scheme

export NVM_DIR="$HOME/.nvm"
[ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"  # This loads nvm
[ -s "$NVM_DIR/bash_completion" ] && \. "$NVM_DIR/bash_completion"  # This loads nvm bash_completion

. "$HOME/.local/bin/env"


# Load Angular CLI autocompletion.
source <(ng completion script)

# Load pyenv automatically by appending
# the following to
# ~/.bash_profile if it exists, otherwise ~/.profile (for login shells)
# and ~/.bashrc (for interactive shells) :

export PYENV_ROOT="$HOME/.pyenv"
[[ -d $PYENV_ROOT/bin ]] && export PATH="$PYENV_ROOT/bin:$PATH"
eval "$(pyenv init - bash)"

# Added by LM Studio CLI tool (lms)
export PATH="$PATH:/home/angelo/.lmstudio/bin"

eval "$(/home/linuxbrew/.linuxbrew/bin/brew shellenv bash)"

switch-model() { lms unload --all; lms load "$1" -y; }
# e.g. switch-model google/gemma-4-12b-qat
