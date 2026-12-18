# `how size disk` -> proposes the df/du command.
#
# A function in functions/ rather than a line in the atuin block of
# keybinds.fish: fish autoloads this file on first use, so it costs nothing at
# shell start, and it stays defined whether or not that block ran.
#
# `atuin-ai inline`, not `atuin ai inline`: atuin 18.27 removed the assistant
# from the core binary, and it lives on as the standalone atuin-ai client.
#
# It runs the same endpoint gate as the `?` binding (__atuin_ai_endpoint_allowed)
# at CALL time rather than trusting that keybinds.fish already unset a refused
# endpoint: this function exists even when that block did not run, and a work
# shell must not reach a remote server through the side door.
#
# "$argv" is quoted deliberately. `atuin-ai inline` takes the query as ONE
# positional argument; unquoted, fish would expand the list and send only the
# first word, dropping the rest silently.
#
# `inline` proposes onto the prompt and does not execute — the same posture as
# enter_accept = false in the atuin config.
function how --description "Ask the atuin AI agent for a command (atuin-ai inline)"
    if not command -q atuin-ai
        echo "how: atuin-ai is not installed (metapac cargo backend; see core.toml)" >&2
        return 127
    end

    if test (count $argv) -eq 0
        echo "usage: how <what you want to do>   e.g. how size disk" >&2
        return 2
    end

    if not __atuin_ai_endpoint_allowed
        echo "how: no usable ATUIN_AI__ENDPOINT (unset, or remote on a non-personal profile)" >&2
        return 1
    end

    atuin-ai inline -- "$argv"
end
