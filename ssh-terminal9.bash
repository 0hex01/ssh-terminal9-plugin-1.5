# terminal9-SSH: PuTTY-style SSH terminal plugin for Terminal9.
[[ ${BASH_VERSION-} ]] || return 0

_terminal9_ssh_plugin_source=${BASH_SOURCE[0]}
_terminal9_ssh_plugin_dir=${_terminal9_ssh_plugin_source%/*}
[[ $_terminal9_ssh_plugin_dir == "$_terminal9_ssh_plugin_source" ]] &&
    _terminal9_ssh_plugin_dir=.
_terminal9_ssh_plugin_dir=$(
    cd -- "$_terminal9_ssh_plugin_dir" 2>/dev/null && pwd -P
)
[[ -n $_terminal9_ssh_plugin_dir ]] ||
    _terminal9_ssh_plugin_dir=$HOME/CascadeProjects/ssh-terminal9-plugin
unset _terminal9_ssh_plugin_source

_terminal9_ssh_resolve_root() {
    local candidate
    for candidate in \
        "${SSH_TERMINAL_PLUGIN_ROOT:-}" \
        "$_terminal9_ssh_plugin_dir" \
        $(ls -d "$HOME"/CascadeProjects/ssh-terminal9-plugin* \
              2>/dev/null | sort -rV); do
        [[ -n $candidate ]] || continue
        if [[ -f $candidate/ssh-terminal-plugin.cpp &&
              -f $candidate/Makefile ]]; then
            (cd -- "$candidate" 2>/dev/null && pwd -P)
            return
        fi
    done
}

_terminal9_ssh_resolve_terminal9() {
    if [[ ${TERMINAL9_NATIVE_PLUGIN_SUPPORTED:-} == 1 &&
            -n ${TERMINAL9_BIN:-} && -x $TERMINAL9_BIN ]]; then
        printf '%s\n' "$TERMINAL9_BIN"
    elif [[ -x $HOME/CascadeProjects/terminal9-2.8.17/terminal9 ]]; then
        printf '%s\n' "$HOME/CascadeProjects/terminal9-2.8.17/terminal9"
    elif [[ -x $HOME/CascadeProjects/terminal9-2.8.10/terminal9 ]]; then
        printf '%s\n' "$HOME/CascadeProjects/terminal9-2.8.10/terminal9"
    elif [[ -n ${TERMINAL9_BINARY:-} && -x $TERMINAL9_BINARY ]]; then
        printf '%s\n' "$TERMINAL9_BINARY"
    elif [[ -n ${TERMINAL9_PANE_SOCKET:-} ]]; then
        return 0
    fi
}

_terminal9_ssh_write_cleanup_manifest() {
    local plugin_dir=${XDG_CONFIG_HOME:-$HOME/.config}/terminal9/plugins
    local manifest=$plugin_dir/ssh-terminal9.bash.manifest temporary
    [[ -d $plugin_dir && ! -L $plugin_dir ]] || return 0
    if [[ -e $manifest && ( ! -f $manifest || ! -w $manifest ||
          -L $manifest || -d $manifest ) ]]; then
        printf 'SSH Terminal: unsafe plugin cleanup manifest path: %s\n' \
            "$manifest" >&2
        return 1
    fi
    temporary=$(mktemp "$plugin_dir/.ssh-terminal-cleanup.XXXXXX") || return 1
    {
        printf 'terminal9-plugin-cleanup-v1\n'
        printf '# version 1.5\n'
        printf 'file ssh-terminal.so\n'
        printf 'file ssh-terminal-app\n'
        printf 'file test-server.py\n'
        printf 'file telnet\n'
        printf 'data ssh-terminal\n'
    } > "$temporary" &&
        mv -f -- "$temporary" "$manifest" || {
            rm -f -- "$temporary"
            printf 'SSH Terminal: could not register the plugin cleanup manifest.\n' >&2
            return 1
        }
}

_terminal9_ssh_prepare_module() {
    local root module plugin_dir installed_module
    plugin_dir=${XDG_CONFIG_HOME:-$HOME/.config}/terminal9/plugins
    installed_module=$plugin_dir/ssh-terminal.so
    root=$(_terminal9_ssh_resolve_root)
    if [[ -z $root ]]; then
        # no source checkout reachable — run the installed module as-is
        if [[ -f $installed_module ]]; then
            _terminal9_ssh_write_cleanup_manifest
            return 0
        fi
        printf 'SSH Terminal: plugin source not found; set SSH_TERMINAL_PLUGIN_ROOT.\n' >&2
        return 127
    fi
    module=$root/ssh-terminal.so
    if [[ ! -f $module ||
          $root/ssh-terminal-plugin.cpp -nt $module ||
          $root/terminal9-native-plugin.h -nt $module ||
          $root/Makefile -nt $module ]]; then
        if ! make -C "$root"; then
            printf 'SSH Terminal: could not build the native plugin.\n' >&2
            return 1
        fi
    fi
    [[ -f $module ]] || {
        printf 'SSH Terminal: plugin build did not produce %s.\n' \
            "$module" >&2
        return 1
    }
    if [[ ! -f $installed_module ]] || ! cmp -s "$module" "$installed_module"; then
        printf 'SSH Terminal: installing plugin files requires authentication.\n'
        if ! sudo -v; then
            printf 'SSH Terminal: plugin installation cancelled.\n' >&2
            return 1
        fi
        if ! install -Dm755 "$module" "$installed_module"; then
            printf 'SSH Terminal: could not install the native plugin to %s.\n' \
                "$plugin_dir" >&2
            return 1
        fi
    fi
    # standalone binary alongside the module (like clientweb's helper)
    local app=$root/ssh-terminal-app installed_app=$plugin_dir/ssh-terminal-app
    if [[ -f $app ]] && ! cmp -s "$app" "$installed_app" 2>/dev/null; then
        printf 'SSH Terminal: installing plugin files requires authentication.\n'
        if ! sudo -v; then
            printf 'SSH Terminal: plugin installation cancelled.\n' >&2
            return 1
        fi
        install -Dm755 "$app" "$installed_app" ||
            printf 'SSH Terminal: could not update %s.\n' \
                "$installed_app" >&2
    fi
    # keep the pane-side command file (9help/sshterm) current too
    local installed_bash=$plugin_dir/ssh-terminal9.bash
    if [[ -f $root/ssh-terminal9.bash ]] && ! cmp -s -- \
            "$root/ssh-terminal9.bash" "$installed_bash" 2>/dev/null; then
        printf 'SSH Terminal: installing plugin files requires authentication.\n'
        if ! sudo -v; then
            printf 'SSH Terminal: plugin installation cancelled.\n' >&2
            return 1
        fi
        install -Dm600 "$root/ssh-terminal9.bash" "$installed_bash" ||
            printf 'SSH Terminal: could not update %s.\n' \
                "$installed_bash" >&2
    fi
    # demo server + bundled saved sessions (each seeded once, never
    # overwriting the user's own sessions)
    if [[ -f $root/test-server.py ]] && ! cmp -s -- \
            "$root/test-server.py" "$plugin_dir/test-server.py" \
            2>/dev/null; then
        printf 'SSH Terminal: installing plugin files requires authentication.\n'
        if ! sudo -v; then
            printf 'SSH Terminal: plugin installation cancelled.\n' >&2
            return 1
        fi
        install -Dm755 "$root/test-server.py" \
            "$plugin_dir/test-server.py" ||
            printf 'SSH Terminal: could not update %s/test-server.py.\n' \
                "$plugin_dir" >&2
    fi
    # vendored telnet client for hosts without one (e.g. Kodachi)
    if [[ -f $root/telnet ]] && ! cmp -s -- \
            "$root/telnet" "$plugin_dir/telnet" 2>/dev/null; then
        printf 'SSH Terminal: installing plugin files requires authentication.\n'
        if ! sudo -v; then
            printf 'SSH Terminal: plugin installation cancelled.\n' >&2
            return 1
        fi
        install -Dm755 "$root/telnet" "$plugin_dir/telnet" ||
            printf 'SSH Terminal: could not update %s/telnet.\n' \
                "$plugin_dir" >&2
    fi
    local sess_dir=${XDG_CONFIG_HOME:-$HOME/.config}/terminal9/plugin-data/ssh-terminal/sessions
    mkdir -p "$sess_dir" || return
    if [[ ! -f $sess_dir/localdemo ]]; then
        if [[ -f $root/sessions/localdemo ]]; then
            cp "$root/sessions/localdemo" "$sess_dir/localdemo"
        else
            printf '[session]\nhost=localhost\nport=2323\nproto=3\n' \
                > "$sess_dir/localdemo"
        fi
    fi
    [[ -f $sess_dir/localhost ]] ||
        printf '[session]\nhost=localhost\nport=22\nproto=0\n' \
            > "$sess_dir/localhost"
    [[ -f $sess_dir/telehack ]] ||
        printf '[session]\nhost=telehack.com\nport=23\nproto=1\n' \
            > "$sess_dir/telehack"
    _terminal9_ssh_write_cleanup_manifest
}

sshterm() {
    local target="" private_mode=0 terminal9_bin native_plugin_dir
    while (($#)); do
        case $1 in
            private|--private) private_mode=1 ;;
            -*) printf 'Usage: sshterm [private] [[user@]host[:port]]\n' >&2
                return 2 ;;
            *) target=$1 ;;
        esac
        shift
    done
    _terminal9_ssh_prepare_module || return
    terminal9_bin=$(_terminal9_ssh_resolve_terminal9)
    if [[ -z $terminal9_bin ]]; then
        printf 'SSH Terminal: native plugins require Terminal9 2.8.5 or newer. Set TERMINAL9_BINARY to its executable.\n' >&2
        return 127
    fi
    native_plugin_dir=${XDG_CONFIG_HOME:-$HOME/.config}/terminal9/plugins
    # Inherit the spawning pane's privacy: env marks a private plugin pane;
    # 9private status covers a regular pane toggled private after spawn.
    if [[ $TERMINAL9_PANE_PRIVATE != 1 &&
          $(9private status 2>/dev/null) == *": on" ]]; then
        TERMINAL9_PANE_PRIVATE=1
    fi
    # Self-owned window: drop the inherited TERM9_OWNER so an ancestor
    # window's close-child-windows cannot reach the plugin window. The
    # plugin window's own pane stamps TERM9_OWNER=<this pid> instead.
    env -u TERM9_OWNER \
        TERMINAL9_WINDOW_PLUGIN=ssh-terminal \
        TERMINAL9_PANE_PRIVATE="${TERMINAL9_PANE_PRIVATE:-}" \
        TERMINAL9_NATIVE_PLUGIN_DIR="$native_plugin_dir" \
        TERMINAL9_WINDOW_TARGET="$target" \
        TERMINAL9_WINDOW_PRIVATE="$private_mode" \
        CLIENTWEB_INITIAL_URL="$target" \
        CLIENTWEB_INITIAL_PRIVATE="$private_mode" \
        "$terminal9_bin" 2>/dev/null
}

# Extend 9help while this plugin is loaded: register a help section and
# install the shared dispatcher — it prints the stock 9help output followed
# by every registered plugin section. Registering and redefining are
# idempotent, so plugin load/reload order can never drop or duplicate a
# section. Inside the plugin's own pane (where SSH_TERMINAL_SOCKET exists)
# the full `sshterm` command set is listed.
_terminal9_ssh_help_section() {
    printf '\n'
    printf '%s\n' "SSH Terminal (ssh)"
    if [[ -n ${SSH_TERMINAL_SOCKET:-} ]]; then
        # full command reference, straight from the running window
        sshterm help
    else
        cat <<'HELP'
  sshterm [private] [[user@]host[:port]]
      Open the PuTTY+Terminal9 window: a Terminal9 pane on top (all 9*
      commands work) and PuTTY sessions in the split below. Inside that
      pane, `ssh help` / `9help` lists every command and option.
HELP
    fi
}
# Regular Terminal9 panes get plain 9help; only the plugin's own pane
# (identified by its control socket) registers the extra section.
if [[ -n ${SSH_TERMINAL_SOCKET:-} ]]; then
    case " ${TERMINAL9_9HELP_SECTIONS[*]-} " in
        *" _terminal9_ssh_help_section "*) ;;
        *) TERMINAL9_9HELP_SECTIONS+=(_terminal9_ssh_help_section) ;;
    esac
fi
9help() {
    command 9help "$@"
    local fn
    for fn in ${TERMINAL9_9HELP_SECTIONS[@]-}; do
        declare -F "$fn" >/dev/null 2>&1 && "$fn"
    done
}

