# Succeeds when atuin-ai may talk to $ATUIN_AI__ENDPOINT from this shell.
#
# The one test behind both entry points to the assistant: keybinds.fish, which
# decides whether `atuin-ai init` binds `?`, and how.fish, which runs
# `atuin-ai inline` directly. Two copies of the rule would drift, and the rule is
# what keeps work prompts on the machine.
#
#   unset or empty endpoint    refused on every profile. atuin-ai would fall back
#                              to the endpoint in ~/.atuin/ai.toml, an untracked
#                              file this gate cannot see, so "no variable" has to
#                              mean "no assistant", not "ask the file".
#   DOTFILES_PROFILE=personal  any endpoint.
#   anything else              loopback literals only, the same rule as nvim's
#                              ai.lua: a hostname that resolves to 127.0.0.1 today
#                              is not a guarantee. A port must be digits and no `@`
#                              may appear: a loopback literal written as userinfo,
#                              then `@` and a REMOTE host, must not pass for loopback.
function __atuin_ai_endpoint_allowed
    test -n "$ATUIN_AI__ENDPOINT"; or return 1
    test "$DOTFILES_PROFILE" = personal; and return 0
    string match -qr '^https?://(127\.0\.0\.1|localhost|\[::1\])(:[0-9]+)?(/[^@]*)?$' -- "$ATUIN_AI__ENDPOINT"
end
