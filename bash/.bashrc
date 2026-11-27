#    _               _              
#   | |__   __ _ ___| |__  _ __ ___ 
#   | '_ \ / _` / __| '_ \| '__/ __|
#  _| |_) | (_| \__ \ | | | | | (__ 
# (_)_.__/ \__,_|___/_| |_|_|  \___|
# 
# -----------------------------------------------------
# ML4W bashrc loader
# -----------------------------------------------------

# DON'T CHANGE THIS FILE

# You can define your custom configuration by adding
# files in ~/.config/bashrc 
# or by creating a folder ~/.config/bashrc/custom
# with copies of files from ~/.config/bashrc 
# You can also create a .bashrc_custom file in your home directory
# -----------------------------------------------------

# >>> lig pre >>>
# lig (terminal autocomplete) re-runs this shell inside its PTY, so this block
# must stay ABOVE the drop-in loader — everything before it runs twice. It stays
# in this file, not a ~/.config/bashrc drop-in, because `lig doctor` and
# `lig uninstall` look for these markers here. Never run `lig install`: it
# appends through this stow symlink. lig needs bash >= 4.4, and macOS's
# /bin/bash is 3.2, so that bash gets no hooks at all. The brew fallback is for
# a shell that has not set its PATH yet at this point.
__lig_bin=
if ((BASH_VERSINFO[0] > 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] >= 4))); then
    __lig_bin=$(command -v lig 2>/dev/null || { [[ -x /opt/homebrew/bin/lig ]] && echo /opt/homebrew/bin/lig; })
fi
[[ -n "$__lig_bin" ]] && eval "$("$__lig_bin" init bash pre)"
# <<< lig pre <<<

# -----------------------------------------------------
# Load modular configarion
# -----------------------------------------------------

for f in ~/.config/bashrc/*; do 
    if [ ! -d $f ] ;then
        c=`echo $f | sed -e "s=.config/bashrc=.config/bashrc/custom="`
        [[ -f $c ]] && source $c || source $f
    fi
done

# -----------------------------------------------------
# Load local-only overrides (if exists)
# -----------------------------------------------------

if [ -f ~/.bashrc_local ] ;then
    source ~/.bashrc_local
fi


# $VOL_SCREENSHOT_ARCHIVE / $DOTFILES_SCREENSHOT_ARCHIVE are machine-local (they
# point into a notes vault that only exists on some hosts) — set them in
# ~/.bashrc_local, sourced above. See scripts/visuals/README.md.

# Generated for envman. Do not edit.
[ -s "$HOME/.config/envman/load.sh" ] && source "$HOME/.config/envman/load.sh"

[[ -f "$HOME/.cargo/env" ]] && . "$HOME/.cargo/env"

[[ -f "${HOME}/.bash_completions/hf.sh" ]] && source "${HOME}/.bash_completions/hf.sh"

# worktrunk must stay in this file, not a ~/.config/bashrc drop-in: `wt config shell
# install` reads only ~/.bashrc, so it appends this line again whenever it is absent.
if command -v wt >/dev/null 2>&1; then eval "$(command wt config shell init bash)"; fi

# >>> lig post >>>
# Last, after every plugin, prompt and key binding (see the pre block above).
[[ -n "$__lig_bin" ]] && eval "$("$__lig_bin" init bash post)"
unset __lig_bin
# <<< lig post <<<
