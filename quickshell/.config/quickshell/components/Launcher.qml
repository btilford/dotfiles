import QtQuick
import QtQuick.Controls
import Qt.labs.folderlistmodel
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import "../config"

// Multi-mode launcher (rofi parity): combi (open windows + apps + threads + clips + run fallback + ask), drun, windows, clipboard, threads, ask, run, files, emoji, glyphs, icons, wallpaper.
PanelWindow {
    id: root
    visible: false
    color: "transparent"

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    WlrLayershell.namespace: "quickshell-launcher"
    // true fullscreen (don't shrink below the bar's exclusive zone) — the connector fan
    // assumes window coords == screen coords
    exclusionMode: ExclusionMode.Ignore

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    property string mode: "combi" // combi | drun | windows | clipboard | threads | ask | run | files | emoji | glyphs | icons | wallpaper
    property string query: ""
    property string folder: Quickshell.env("HOME")
    property var results: []
    // reactive effective mode (for the tab row/placeholder); mirrors effectiveMode()
    readonly property string activeMode: query.startsWith(">") ? "run" : (query.startsWith("/") || query.startsWith("~")) ? "files" : query.startsWith(":") ? "emoji" : query.startsWith(";") ? "glyphs" : query.startsWith("#") ? "icons" : query.startsWith("!") ? "wallpaper" : query.startsWith("@") ? "windows" : query.startsWith("%") ? "clipboard" : query.startsWith("&") ? "threads" : query.startsWith("?") ? "ask" : mode

    // The modes, in tab order, each with the query prefix that also selects it. One list drives
    // the tab row, Tab cycling, and the prefix stripping in selectMode() — they cannot drift.
    readonly property var modes: [
        {
            name: "combi",
            chord: ""
        },
        // drun has no prefix and the old cycle order skipped it, but `launcher show drun` is a
        // live IPC entry point (Launcher.sh passes it), so it needs a tab or it lights nothing
        {
            name: "drun",
            chord: ""
        },
        // open windows, Raycast's "Switch Windows": Enter focuses, on any workspace
        {
            name: "windows",
            chord: "@"
        },
        // clipborg history: Enter copies the entry back to the clipboard
        {
            name: "clipboard",
            chord: "%"
        },
        // coding-agent threads atuin captured: Enter resumes, Shift+Enter forks
        {
            name: "threads",
            chord: "&"
        },
        // a quick question to this host's AI gateway: Enter sends, the answer streams in
        {
            name: "ask",
            chord: "?"
        },
        {
            name: "run",
            chord: ">"
        },
        {
            name: "files",
            chord: "/"
        },
        {
            name: "emoji",
            chord: ":"
        },
        {
            name: "glyphs",
            chord: ";"
        },
        {
            name: "icons",
            chord: "#"
        },
        {
            name: "wallpaper",
            chord: "!"
        }
    ]
    // every character that steers activeMode from the front of the query ("~" is files, as above)
    readonly property string modePrefixes: ">/~:;#!@%&?"

    // ---- lifecycle ----
    function open(m) {
        mode = (m && m.length) ? m : "combi";
        query = "";
        folder = Quickshell.env("HOME");
        if (Hyprland.focusedMonitor && Hyprland.focusedMonitor.screen)
            root.screen = Hyprland.focusedMonitor.screen;
        input.text = "";
        visible = true;
        windowProc.running = true; // async; refreshes again when the list lands
        // history moves on between opens: never reuse the last answer. Both keys, or a reopen
        // with the same query would read as "already pending" and never fetch.
        root.clipFor = "\u0000";
        root.clipPending = "\u0000";
        root.threadFor = "\u0000";
        root.threadPending = "\u0000";
        root.agentsFresh = false;
        root.shellFor = "\u0000";
        root.shellPending = "\u0000";
        lastDirProc.running = true; // the folder scope follows where you last ran something
        askCheckProc.running = true; // local files only, no network: is Ask allowed here
        refresh();
        input.forceActiveFocus();
    }
    function close() {
        visible = false;
    }
    function toggle(m) {
        if (visible)
            close();
        else
            open(m);
    }
    // Select a mode by name. A typed prefix outranks `mode` in activeMode, so a tab click has to
    // drop the prefix as well — otherwise clicking "files" while the query reads ":smile" would
    // leave the launcher in emoji mode with the files tab lit.
    function selectMode(m) {
        const t = input.text;
        if (t.length && modePrefixes.indexOf(t.charAt(0)) >= 0)
            input.text = t.slice(1);   // onTextChanged re-syncs query and refreshes
        mode = m;
        refresh();
    }
    function cycleMode(dir) {
        const step = dir || 1;
        const names = modes.map(m => m.name);
        // cycle from what's actually showing, so Tab continues from a prefix-selected mode
        const at = names.indexOf(activeMode);
        selectMode(names[((at < 0 ? 0 : at) + step + names.length) % names.length]);
    }

    // ---- $PATH binaries (for run mode), collected once ----
    property var pathBins: []
    Process {
        id: pathProc
        command: ["bash", "-lc", "compgen -c | sort -u"]
        stdout: StdioCollector {
            onStreamFinished: root.pathBins = this.text.split("\n").filter(s => s.length)
        }
    }
    Component.onCompleted: {
        pathProc.running = true;
        atuinInfoProc.running = true;
        hostProc.running = true;
        root.writeFdIgnore();
    }

    // ---- open windows (windows mode + the combi window group), read fresh on every open ----
    // hyprctl JSON rather than Hyprland.toplevels: one read carries title, class, workspace
    // name and focus history, and the list should reflect the moment the launcher opened.
    property var windowData: []
    Process {
        id: windowProc
        command: ["hyprctl", "clients", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                let all = [];
                try {
                    all = JSON.parse(this.text);
                } catch (e) {
                    all = [];
                }
                // most recently used first: Hyprland's own focus order is the ranking
                all.sort((a, b) => (a.focusHistoryID ?? 1e9) - (b.focusHistoryID ?? 1e9));
                root.windowData = all;
                if (root.visible)
                    root.refresh();
            }
        }
    }
    // ---- clipboard history (clipborg), through its CLI ----
    // The CLI rather than clipborg's QML module: `list --json -q` is a full-text search that
    // answers in ~15ms and `copy <id>` is the whole action, so the launcher needs nothing the
    // module adds, and a machine without clipborg just gets an empty tab instead of a failed
    // import. Same async shape as the fd search: debounced, keyed by query, a superseded run
    // cannot overwrite a newer answer. Rows record no launcher history — clipborg keeps its own
    // use count, and an entry id is no stable identity across prunes.
    readonly property int clipLimit: 50
    // combi's share of the threads and clipboard groups, and the query length each waits for
    readonly property int combiThreadLimit: 3
    readonly property int combiThreadMinChars: 3
    readonly property int combiClipLimit: 3
    readonly property int combiClipMinChars: 2
    // clipborg is not on the daemon's PATH here: it is a cargo install plus a mise shim, and the
    // session environment carries neither directory, so a bare "clipborg" silently found
    // nothing and the tab stayed empty. Resolve it at run time: PATH first (which is also how
    // the test rig's stub wins), then ~/.cargo/bin — the binary clipborg.service itself runs —
    // then the mise shim. No absolute path is baked in.
    //
    // It also loads the same two env files clipborg.service does (EnvironmentFile= in the unit):
    // clipborg expands ${VAR} in its config and refuses to load on an unset one, and this
    // daemon's environment has neither local.env's values nor the session secrets cache. They
    // are read the way systemd reads them — KEY=VALUE, the value LITERAL — never `.`-sourced:
    // local.env legitimately holds values such as a regex with "(" that sh cannot parse.
    // Comments, blank lines and invalid names are skipped; a missing file is skipped.
    readonly property string clipborgWrapper: 'for e in "$XDG_RUNTIME_DIR/dotfiles/secrets.env" "$HOME/.config/dotfiles/local.env"; do ' +
        '[ -r "$e" ] || continue; while IFS= read -r l || [ -n "$l" ]; do k=${l%%=*}; ' +
        'case "$l" in ""|"#"*) continue ;; *=*) ;; *) continue ;; esac; ' +
        'case "$k" in ""|[0-9]*|*[!A-Za-z0-9_]*) continue ;; esac; export "$k=${l#*=}"; done < "$e"; done; ' +
        'c=$(command -v clipborg) || c="$HOME/.cargo/bin/clipborg"; [ -x "$c" ] || c="$HOME/.local/share/mise/shims/clipborg"; exec "$c" "$@"'
    readonly property var clipborgCmd: ["sh", "-c", root.clipborgWrapper, "clipborg"]
    property string clipPending: ""
    property string clipFor: "\u0000"   // never equal to a real query, so the first open fetches
    property var clipRows: []
    Timer {
        id: clipDebounce
        interval: 120
        onTriggered: {
            const q = root.clipPending;
            clipProc.running = false;
            clipProc.forQuery = q;
            const cmd = root.clipborgCmd.concat(["list", "--json", "--limit", String(root.clipLimit)]);
            clipProc.command = q.length ? cmd.concat(["-q", q]) : cmd;
            clipProc.running = true;
        }
    }
    Process {
        id: clipProc
        property string forQuery: ""
        stdout: StdioCollector {
            onStreamFinished: {
                if (clipProc.forQuery !== root.clipPending)
                    return;
                let all = [];
                try {
                    all = JSON.parse(this.text);
                } catch (e) {
                    all = [];
                }
                const rows = [];
                for (const c of all) {
                    const isImage = c.kind === "image" && c.image_path;
                    const one = (c.preview || "").replace(/\s+/g, " ").trim();
                    const first = (c.preview || "").split("\n").map(x => x.trim()).find(x => x.length) || "";
                    const de = c.app_class ? DesktopEntries.heuristicLookup(c.app_class) : null;
                    rows.push({
                        kind: "clip",
                        label: isImage ? "image" + (c.image_mime ? "  ·  " + c.image_mime : "") : (one.length > 200 ? one.slice(0, 200) + "…" : one || "(empty)"),
                        sub: (c.pin_mode && c.pin_mode !== "none" ? "\uf08d " : "") + (c.app_class || c.source || "") + "  ·  " + root.ago(c.last_used_at || c.created_at),
                        icon: de && de.icon ? de.icon : "",
                        preview: isImage ? c.image_path : "",
                        clipId: c.id,
                        isImage: !!isImage,
                        firstLine: first
                    });
                }
                root.clipRows = rows;
                root.clipFor = clipProc.forQuery;
                if (root.visible)
                    root.refresh();
            }
        }
    }
    // clipborg stamps are Unix seconds
    function ago(sec) {
        if (!sec)
            return "";
        const d = Math.max(0, Date.now() / 1000 - sec);
        if (d < 60)
            return "just now";
        if (d < 3600)
            return Math.floor(d / 60) + "m ago";
        if (d < 86400)
            return Math.floor(d / 3600) + "h ago";
        return Math.floor(d / 86400) + "d ago";
    }

    // ---- Ask: one question to this host's AI gateway, answered in a pane ----
    // scripts/launcher-ask.sh applies the AI gates (DOTFILES_AI, AI_GATEWAY, DOTFILES_PROFILE)
    // and streams JSON lines. Nothing is sent until Enter: typing only edits the question, and
    // combi's "Ask:" row only switches here. The answer stays until the next question, across
    // opens, so a closed launcher does not lose it.
    readonly property string askScript: Quickshell.env("HOME") + "/.config/quickshell/scripts/launcher-ask.sh"
    property bool askOk: false
    property string askModel: ""
    property string askBlocked: ""   // why Ask is off here, from --check
    property string askQuestion: ""
    property string askAnswer: ""
    property string askError: ""
    property bool askBusy: false
    Process {
        id: askCheckProc
        command: [root.askScript, "--check"]
        stdout: StdioCollector {
            onStreamFinished: {
                let o = {};
                try {
                    o = JSON.parse(this.text);
                } catch (e) {
                    o = {
                        ok: false,
                        error: "launcher-ask.sh gave no answer."
                    };
                }
                root.askOk = o.ok === true;
                root.askModel = o.model || "";
                root.askBlocked = o.ok ? "" : (o.error || "Ask is off on this machine.");
                if (root.visible)
                    root.refresh();
            }
        }
    }
    Process {
        id: askProc
        stdout: SplitParser {
            onRead: data => {
                let o;
                try {
                    o = JSON.parse(data);
                } catch (e) {
                    return;
                }
                if (o.t !== undefined)
                    root.askAnswer += o.t;
                else if (o.error && !root.askError.length)
                    root.askError = o.error;
            }
        }
        onExited: root.askBusy = false
    }
    function askSend(q) {
        if (!q.length || !root.askOk)
            return;
        askProc.running = false;
        root.askQuestion = q;
        root.askAnswer = "";
        root.askError = "";
        root.askBusy = true;
        askProc.command = [root.askScript, q];
        askProc.running = true;
    }
    // what the pane shows: the answer, or why there is none
    function askText() {
        if (!root.askOk)
            return root.askBlocked.length ? "**Ask is off here.** " + root.askBlocked : "";
        let t = "";
        if (root.askQuestion.length)
            t = "> " + root.askQuestion.replace(/\n/g, " ") + "\n\n";
        if (root.askAnswer.length)
            t += root.askAnswer;
        else if (root.askBusy)
            t += "*Asking " + root.askModel + "\u2026*";
        else if (!root.askQuestion.length)
            t += "*Type a question and press Enter. Model: " + root.askModel + ".*";
        if (root.askError.length)
            t += "\n\n**Error:** " + root.askError;
        return t;
    }

    // ---- shell history (atuin), for the run tab and combi's run group ----
    // Commands YOU typed, in any shell on any synced machine: `--author $all-user` leaves out
    // the Bash calls the atuin agent hooks record for coding agents, which would otherwise
    // flood the list with one-off agent one-liners. atuin dedupes, and prints the newest N
    // oldest-first, so the rows are reversed. Records are NUL-separated (--print0): a command
    // can span lines.
    //
    // History scope, Ctrl+H: every host -> this host -> this folder. "This folder" is the
    // directory of the last command run on this host, which is where you were working.
    readonly property var historyScopes: ["global", "host", "folder"]
    readonly property var historyScopeLabels: ({
            global: "all hosts",
            host: "this host",
            folder: "this folder"
        })
    property string historyScope: "global"
    property string lastDir: Quickshell.env("HOME")
    property string thisHost: ""
    property string shellPending: ""
    property string shellFor: "\u0000"
    property var shellRows: []
    readonly property int shellLimit: 60
    // `atuin search` refuses to run without $ATUIN_SESSION, which only a shell with atuin's init
    // has; the qs daemon is no such shell. Any id works: no scope used here filters by session.
    readonly property var atuinEnv: ({
            ATUIN_SESSION: "01a2257b0c0f7a3e9d6b4c2a1f0e9d8c"
        })
    function shellKey(q) {
        return root.historyScope + "\u0001" + q;
    }
    function cycleHistoryScope() {
        const i = root.historyScopes.indexOf(root.historyScope);
        root.historyScope = root.historyScopes[(i + 1) % root.historyScopes.length];
        refresh();
    }
    Process {
        id: hostProc
        command: ["uname", "-n"]
        stdout: StdioCollector {
            onStreamFinished: root.thisHost = this.text.trim()
        }
    }
    Process {
        id: lastDirProc
        environment: root.atuinEnv
        command: ["atuin", "search", "--author", "$all-user", "--filter-mode", "host", "--limit", "1", "--format", "{directory}", "--", ""]
        stdout: StdioCollector {
            onStreamFinished: {
                const d = this.text.trim();
                if (d.length)
                    root.lastDir = d;
            }
        }
    }
    Timer {
        id: shellDebounce
        interval: 80
        onTriggered: {
            const key = root.shellPending;
            const sep = key.indexOf("\u0001");
            const scope = key.slice(0, sep);
            const q = key.slice(sep + 1);
            shellProc.running = false;
            shellProc.forKey = key;
            // fulltext, not the config's fuzzy: a fuzzy "git" matches "tde keys export tmux"
            const cmd = ["atuin", "search", "--author", "$all-user", "--search-mode", "fulltext", "--limit", String(root.shellLimit), "--print0", "--format", "{command}\t{directory}\t{host}"];
            shellProc.command = cmd.concat(scope === "folder" ? ["--filter-mode", "global", "--cwd", root.lastDir] : ["--filter-mode", scope]).concat(["--", q]);
            shellProc.running = true;
        }
    }
    Process {
        id: shellProc
        environment: root.atuinEnv
        property string forKey: ""
        stdout: StdioCollector {
            onStreamFinished: {
                if (shellProc.forKey !== root.shellPending)
                    return;
                const rows = [];
                const recs = this.text.split("\u0000").filter(r => r.trim().length).reverse();
                for (const rec of recs) {
                    // the command may itself hold tabs: the last two fields are fixed
                    const f = rec.split("\t");
                    if (f.length < 3)
                        continue;
                    const host = f.pop();
                    const dir = f.pop();
                    const cmd = f.join("\t").replace(/^\n+/, "");
                    const lines = cmd.split("\n");
                    const first = lines[0].trim();
                    if (!first.length)
                        continue;
                    const where = (dir.split("/").filter(x => x.length).pop()) || "~";
                    const other = root.thisHost.length && host.length && host !== root.thisHost;
                    rows.push({
                        kind: "run",
                        label: first.length > 200 ? first.slice(0, 200) + "\u2026" : (lines.length > 1 ? first + "  \u2026" : first),
                        sub: "shell history  \u00b7  " + where + (other ? "  \u00b7  @" + host : ""),
                        icon: "",
                        cmd: cmd,
                        cwd: dir
                    });
                }
                root.shellRows = rows;
                root.shellFor = shellProc.forKey;
                if (root.visible)
                    root.refresh();
            }
        }
    }
    // A command counts as a GUI program when its program has a desktop entry that does not
    // run in a terminal. Read fresh at Enter: cheap, and always the current app list.
    function programOf(cmd) {
        const words = cmd.trim().split(/\s+/).filter(w => w.indexOf("=") < 0 || w.startsWith("-"));
        let prog = words.length ? words[0] : "";
        if (prog === "env" || prog === "exec" || prog === "nohup" || prog === "setsid")
            prog = words.length > 1 ? words[1] : "";
        return prog.split("/").pop();
    }
    function isGuiCommand(cmd) {
        const prog = root.programOf(cmd);
        if (!prog.length)
            return false;
        for (const d of DesktopEntries.applications.values) {
            if (d.runInTerminal || !d.command || !d.command.length)
                continue;
            if (String(d.command[0]).split("/").pop() === prog)
                return true;
        }
        return false;
    }

    // ---- one-shot detection for non-GUI commands ----
    // A CLI command with no desktop entry used to go to the terminal every time, so a one-shot
    // like `mullvad connect` opened a window for 27ms of work. atuin knows better: it records
    // how long each run took. A command whose recent runs all finished in under a second is a
    // one-shot and runs detached; anything slower (nvim, ssh, a pager, a build) or with no
    // usable history goes to the terminal as before. The exact command line decides when it
    // has history, else any command line of the same program does.
    readonly property int quickRunMs: 1000
    readonly property int quickRunSamples: 5
    property var runPending: null
    // atuin's {duration} is human-readable: "27ms", "1m", "1m 3s". -1 when it cannot be read.
    function durationMs(s) {
        const units = {
            ns: 1e-6,
            us: 1e-3,
            "µs": 1e-3,
            ms: 1,
            s: 1000,
            m: 60000,
            h: 3600000,
            d: 86400000
        };
        let total = 0;
        const parts = String(s).trim().split(/\s+/).filter(t => t.length);
        for (const t of parts) {
            const m = t.match(/^(\d+(?:\.\d+)?)(ns|us|µs|ms|s|m|h|d)$/);
            if (!m)
                return -1;
            total += parseFloat(m[1]) * units[m[2]];
        }
        return parts.length ? total : -1;
    }
    function isQuickRun(cmd, text) {
        const want = cmd.trim();
        const prog = root.programOf(want);
        const exact = [];
        const same = [];
        // atuin prints oldest first; newest first here
        for (const rec of text.split("\u0000").reverse()) {
            const f = rec.split("\t");
            if (f.length < 3)
                continue;
            const ms = root.durationMs(f[0]);
            // exit -1: atuin never saw the command end (killed shell, imported history)
            if (ms < 0 || f[1].trim() === "-1")
                continue;
            const c = f.slice(2).join("\t").trim();
            if (c === want)
                exact.push(ms);
            else if (root.programOf(c) === prog)
                same.push(ms);
        }
        const pool = (exact.length ? exact : same).slice(0, root.quickRunSamples);
        return pool.length > 0 && pool.every(ms => ms < root.quickRunMs);
    }
    function startRun(item, alt) {
        root.runPending = {
            cmd: item.cmd,
            cwd: item.cwd || Quickshell.env("HOME"),
            alt: alt
        };
        runProbe.running = false;
        runProbe.command = ["atuin", "search", "--author", "$all-user", "--filter-mode", "global", "--search-mode", "prefix", "--limit", "200", "--print0", "--format", "{duration}\t{exit}\t{command}", "--", root.programOf(item.cmd)];
        runProbe.running = true;
        runProbeTimeout.restart();
    }
    function finishRun(quick) {
        const p = root.runPending;
        if (!p)
            return;
        root.runPending = null;
        runProbeTimeout.stop();
        runProbe.running = false;
        if (quick !== p.alt)
            root.runDetached(p.cmd, p.cwd, true);
        else
            root.runInTerminal(p.cmd, p.cwd);
    }
    // The command runs in $SHELL, the shell it was typed in: its syntax, and its PATH. The
    // daemon's own PATH has no ~/.cargo/bin or mise shims, and `sh -lc` adds neither, so
    // `tde dash` from history failed with "command not found".
    // `report`: a CLI one-shot has no window, so its output goes to a notification. Fast is
    // not the same as silent: `git status` and `mullvad status` are 14ms commands whose output
    // IS the point. Output on success = a normal notification with the tail; no output = none;
    // a non-zero exit = critical. Not for GUI programs: capturing their output would buffer an
    // app's whole log until it quits.
    function runDetached(cmd, cwd, report) {
        const shell = Quickshell.env("SHELL") || "/bin/sh";
        const label = root.programOf(cmd) || "command";
        if (report)
            Quickshell.execDetached(["sh", "-c", 'cd -- "$1" 2>/dev/null || cd; out=$("$3" -c "$2" </dev/null 2>&1); rc=$?; ' + 'tail=$(printf %s "$out" | tail -n 12); ' + 'if [ "$rc" -ne 0 ]; then notify-send -a launcher -u critical "$4 failed (exit $rc)" "$tail"; ' + 'elif [ -n "$tail" ]; then notify-send -a launcher "$5" "$tail"; fi', "launcher-run", cwd, cmd, shell, label, cmd.trim().split("\n")[0]]);
        else
            Quickshell.execDetached(["sh", "-c", 'cd -- "$1" 2>/dev/null || cd; exec "$3" -c "$2"', "launcher-run", cwd, cmd, shell]);
    }
    function runInTerminal(cmd, cwd) {
        const shell = Quickshell.env("SHELL") || "/bin/sh";
        Quickshell.execDetached([root.termScript, "--cwd", cwd, "--label", cmd.trim().split(/\s+/)[0].split("/").pop(), "--hold", "shell", "--", shell, "-c", cmd]);
    }
    Process {
        id: runProbe
        environment: root.atuinEnv
        stdout: StdioCollector {
            onStreamFinished: {
                if (root.runPending)
                    root.finishRun(root.isQuickRun(root.runPending.cmd, this.text));
            }
        }
    }
    // atuin stuck or missing: the terminal, as before this existed
    Timer {
        id: runProbeTimeout
        interval: 1500
        onTriggered: root.finishRun(false)
    }

    // ---- threads (coding-agent conversations atuin captured), through its CLI ----
    // Same shape as the clipboard tab: debounced, one process in flight, an answer for an old
    // query is dropped. An empty query lists newest first; text goes to atuin's full-text search,
    // which returns one hit per matching MESSAGE, so hits are folded to one row per thread.
    // Subagent threads are left out: they belong to a parent thread and resuming one alone
    // makes no sense. Rows record no launcher history: recency is the order.
    readonly property int threadLimit: 100
    property string threadPending: ""
    property string threadFor: "\u0000"
    property var threadRows: []
    // This machine's atuin host id, so rows from another host can say so. Threads carry the
    // id only, never a hostname.
    property string atuinHostId: ""
    Process {
        id: atuinInfoProc
        command: ["atuin", "info"]
        stdout: StdioCollector {
            onStreamFinished: {
                const m = this.text.match(/host id:\s*(\S+)/);
                root.atuinHostId = m ? m[1] : "";
            }
        }
    }
    Timer {
        id: threadDebounce
        interval: 150
        onTriggered: {
            const q = root.threadPending;
            threadProc.running = false;
            threadProc.forQuery = q;
            // `head` bounds the list output: atuin has no --limit on `list`, and the history
            // holds thousands of threads, most of them subagents dropped below.
            threadProc.command = q.length
                ? ["atuin", "threads", "search", "--style", "ndjson", "--limit", String(root.threadLimit * 4), "--", q]
                : ["sh", "-c", 'atuin threads list --style ndjson | head -n "$1"', "threads", String(root.threadLimit * 6)];
            threadProc.running = true;
        }
    }
    Process {
        id: threadProc
        property string forQuery: ""
        stdout: StdioCollector {
            onStreamFinished: {
                if (threadProc.forQuery !== root.threadPending)
                    return;
                const rows = [];
                const seen = {};
                for (const line of this.text.split("\n")) {
                    if (!line.length || rows.length >= root.threadLimit)
                        continue;
                    let o;
                    try {
                        o = JSON.parse(line);
                    } catch (e) {
                        continue;
                    }
                    // a search hit wraps the thread in `session`; a list line is the thread
                    const t = o.session || o;
                    if (!t.atuin_id || seen[t.atuin_id] || t.parent_kind === "subagent")
                        continue;
                    seen[t.atuin_id] = true;
                    rows.push(root.threadRow(t, o.session ? (o.preview || "") : ""));
                }
                root.threadRows = rows;
                root.threadFor = threadProc.forQuery;
                if (root.visible)
                    root.refresh();
            }
        }
    }
    // Threads that are OPEN right now, keyed by harness session id (atuin's `session_id`), from
    // scripts/launcher-agents.sh: tde's snapshot for tmux panes, Rex resume records for Rex
    // blocks. Read once per launcher open, in the background; until it lands every thread
    // reads as closed, which only costs the marker, never a wrong action.
    property var openAgents: ({})
    property bool agentsFresh: false
    readonly property string agentsScript: Quickshell.env("HOME") + "/.config/quickshell/scripts/launcher-agents.sh"
    Process {
        id: agentsProc
        command: [root.agentsScript]
        stdout: StdioCollector {
            onStreamFinished: {
                const map = {};
                for (const line of this.text.split("\n")) {
                    if (!line.length)
                        continue;
                    try {
                        const a = JSON.parse(line);
                        if (a.session && !map[a.session])
                            map[a.session] = a;
                    } catch (e) {}
                }
                root.openAgents = map;
                if (root.visible)
                    root.refresh();
            }
        }
    }
    function withOpenState(r) {
        const a = root.openAgents[r.sessionId];
        if (!a)
            return r;
        return Object.assign({}, r, {
            sub: "\u25cf open in " + (a.where === "rex" ? "Rex" : "tmux") + "  \u00b7  " + r.sub,
            open: a
        });
    }
    function threadRow(t, hit) {
        const title = (t.title || t.preview || "").replace(/\s+/g, " ").trim();
        const dir = (t.cwd || "").split("/").filter(x => x.length).pop() || "~";
        const parts = [t.harness || "agent", dir];
        if (t.git_branch)
            parts.push(t.git_branch);
        parts.push(root.ago(Date.parse(t.updated_at || t.started_at) / 1000));
        if (t.host && root.atuinHostId.length && t.host !== root.atuinHostId)
            parts.push("other host " + t.host.slice(-6));
        const snip = hit.replace(/\s+/g, " ").trim();
        if (snip.length)
            parts.push("\u201c" + (snip.length > 80 ? snip.slice(0, 80) + "\u2026" : snip) + "\u201d");
        return {
            kind: "thread",
            label: title.length ? (title.length > 160 ? title.slice(0, 160) + "\u2026" : title) : "(untitled thread)",
            sub: parts.join("  \u00b7  "),
            icon: "",
            threadId: t.atuin_id,
            sessionId: t.session_id || "",
            cwd: t.cwd || ""
        };
    }

    function windowRows(q) {
        const rows = [];
        for (const c of root.windowData) {
            const ws = WorkspaceIcons.label(c.workspace ? c.workspace.name : "");
            const hay = ((c.title || "") + " " + (c.class || "") + " " + ws).toLowerCase();
            if (q.length && !hay.includes(q))
                continue;
            const de = c.class ? DesktopEntries.heuristicLookup(c.class) : null;
            rows.push({
                kind: "window",
                label: c.title || c.class || "(untitled)",
                sub: ws + "  ·  " + (c.class || ""),
                icon: de && de.icon ? de.icon : "",
                address: c.address
            });
        }
        return rows;
    }

    // The store answers asynchronously. A launcher opened in the first moments of a session
    // would otherwise show the pre-history order until the next keystroke moved it.
    Connections {
        target: LauncherStore
        function onChanged() {
            if (root.visible)
                root.refresh();
        }
    }

    // ---- effective query (strip mode prefix) ----
    function effectiveQuery() {
        let q = query;
        if (q.startsWith(">") || q.startsWith("/") || q.startsWith("~") || q.startsWith(":") || q.startsWith(";") || q.startsWith("#") || q.startsWith("!") || q.startsWith("@") || q.startsWith("%") || q.startsWith("&") || q.startsWith("?"))
            return q.slice(1).trim();
        return q.trim();
    }
    function effectiveMode() {
        if (query.startsWith(">"))
            return "run";
        if (query.startsWith("/") || query.startsWith("~"))
            return "files";
        if (query.startsWith(":"))
            return "emoji";
        if (query.startsWith(";"))
            return "glyphs";
        if (query.startsWith("#"))
            return "icons";
        if (query.startsWith("!"))
            return "wallpaper";
        if (query.startsWith("@"))
            return "windows";
        if (query.startsWith("%"))
            return "clipboard";
        if (query.startsWith("&"))
            return "threads";
        if (query.startsWith("?"))
            return "ask";
        return mode;
    }

    // ---- emoji data (config/emoji.json, generated from rofimoji's character data) ----
    // loaded lazily on first emoji refresh (Qt blocks XMLHttpRequest file reads, so FileView);
    // entries: { e: char, n: name, k: keywords, g: group }
    property var emojiData: []
    FileView {
        id: emojiFile
        onLoaded: {
            try {
                root.emojiData = JSON.parse(text());
            } catch (e) {
                root.emojiData = [];
            }
            root.refresh();
        }
    }
    function loadEmoji() {
        if (!emojiFile.path || !emojiFile.path.toString().length)
            emojiFile.path = Quickshell.env("HOME") + "/.config/quickshell/config/emoji.json";
    }

    // ---- glyph data (config/glyphs.json: curated unicode blocks + nerd-font PUA) ----
    // same shape and lazy-load pattern as emoji.json (see scripts/gen-glyph-data.py)
    property var glyphData: []
    FileView {
        id: glyphFile
        onLoaded: {
            try {
                root.glyphData = JSON.parse(text());
            } catch (e) {
                root.glyphData = [];
            }
            root.refresh();
        }
    }
    function loadGlyphs() {
        if (!glyphFile.path || !glyphFile.path.toString().length)
            glyphFile.path = Quickshell.env("HOME") + "/.config/quickshell/config/glyphs.json";
    }

    // ---- icon data (theme icons, scanned by scripts/list-icons.sh) ----
    // entries: { n: icon name, p: file path }; lazy like the JSON pickers
    property var iconData: []
    Process {
        id: iconProc
        command: [Quickshell.env("HOME") + "/.config/quickshell/scripts/list-icons.sh"]
        stdout: StdioCollector {
            onStreamFinished: {
                let out = [];
                for (const line of this.text.split("\n")) {
                    const tab = line.indexOf("\t");
                    if (tab < 1)
                        continue;
                    out.push({
                        n: line.slice(0, tab),
                        p: line.slice(tab + 1)
                    });
                }
                root.iconData = out;
                root.refresh();
            }
        }
    }
    function loadIcons() {
        if (!root.iconData.length && !iconProc.running)
            iconProc.running = true;
    }

    // ---- wallpaper data (scripts/list-wallpapers.sh: name\tpath\tpreview) ----
    // previews are static images (gif/video first frames come from the same caches the
    // rofi menu uses; the script generates missing ones, so the first scan can be slow)
    property var wallpaperData: []
    Process {
        id: wallpaperProc
        command: [Quickshell.env("HOME") + "/.config/quickshell/scripts/list-wallpapers.sh"]
        stdout: StdioCollector {
            onStreamFinished: {
                let out = [];
                for (const line of this.text.split("\n")) {
                    const parts = line.split("\t");
                    if (parts.length < 3 || !parts[0].length)
                        continue;
                    out.push({
                        n: parts[0],
                        p: parts[1],
                        v: parts[2]
                    });
                }
                root.wallpaperData = out;
                root.refresh();
            }
        }
    }
    function loadWallpapers() {
        if (!root.wallpaperData.length && !wallpaperProc.running)
            wallpaperProc.running = true;
    }

    // ---- ranking ----
    //
    // The rule differs by whether a query is typed, and that split IS the design. With nothing
    // typed there is nothing to match on, so history is the whole signal; the first keystroke
    // hands control straight back to the matcher, so one stray launch can never sit above what
    // the user actually typed for. The two comparators are kept apart on purpose — collapsing
    // them into one is how the recency pin leaks into a query.
    //
    // SORTED PER GROUP, NEVER ACROSS THE RESULT SET. refresh() pushes each kind's rows in turn
    // and combi pushes apps and then `run:` fallback rows. A single global sort would let a hot
    // run entry displace the app list, which is not what combi is.

    // Match quality of a label against the typed query: 0 exact, 1 prefix, 2 word boundary,
    // 3 substring, 4 subsequence, 5 no match on the label at all. 5 is not "not a result" — the
    // row is here because something else about it matched (an app's keywords, a file's path), so
    // it sorts last rather than being dropped.
    function matchTier(label, q) {
        const s = String(label || "").toLowerCase();
        if (s === q)
            return 0;
        if (s.indexOf(q) === 0)
            return 1;
        // Every occurrence, not just the first: `lock` in "Unlock the lock screen" first lands
        // inside "Unlock", and stopping there scored a real word-boundary match as substring.
        const at = s.indexOf(q);
        for (var b = at; b > 0; b = s.indexOf(q, b + 1))
            if (" -_./:()[]".indexOf(s.charAt(b - 1)) >= 0)
                return 2;
        if (at > 0)
            return 3;
        // subsequence, the same shape NotifyDrawer.matches() uses: "bldfl" finds "Build failed"
        var i = 0;
        for (var c = 0; c < s.length && i < q.length; c++)
            if (s.charAt(c) === q.charAt(i))
                i++;
        return i === q.length ? 4 : 5;
    }

    // Order one group in place. Reads LauncherStore's in-memory map and nothing else — no query,
    // no subprocess, nothing that can block. This runs on every keystroke.
    //
    // The last tiebreak is the row's INCOMING position, not a fresh localeCompare. Incoming
    // order is already the order this group has today — alphabetical for apps, source order for
    // emoji/glyphs/icons, FolderListModel's for files — so never-used rows keep exactly the
    // order they have now, and a group of several thousand icons costs no string collation at
    // all on a path that runs per keystroke.
    function rankGroup(rows, kind, q) {
        if (!rows.length)
            return rows;
        // The pin is the last pick FOR THE ACTIVE TAB, so it comes from activeKind() rather than
        // from this group's own kind, and it applies to one group only. Those two are the same
        // thing today — every mode maps 1:1 onto a kind, and combi's run group is only ever
        // built with a query typed, which switches the pin off anyway — but a future mode
        // emitting two kinds would silently move the pin off the tab it belongs to. Asking
        // activeKind() keeps it where the rule says. The run tab's empty-query population (its
        // history rows) is exactly that case done right: activeKind() is "run" there.
        //
        // And it does not exist at all while a query is typed.
        const pinKind = root.activeKind();
        const pin = (q.length || kind !== pinKind) ? "" : LauncherStore.pinFor(pinKind);
        const keyed = [];
        var reorder = false;
        for (var i = 0; i < rows.length; i++) {
            const key = root.selectionKey(rows[i]);
            const score = key ? LauncherStore.scoreOf(kind, key) : 0;
            const tier = q.length ? root.matchTier(rows[i].label, q) : 0;
            const pinned = (pin.length && key === pin) ? 1 : 0;
            if (score > 0 || pinned || tier !== 0)
                reorder = true;
            keyed.push({
                row: rows[i],
                at: i,
                tier: tier,
                score: score,
                pin: pinned
            });
        }
        // Nothing in this group has history and nothing separates it by match quality: leave the
        // array alone rather than paying for a sort that cannot change anything.
        if (!reorder)
            return rows;

        if (q.length)
            // matchTier first, and score only breaks ties WITHIN a tier
            keyed.sort(function (a, b) {
                if (a.tier !== b.tier)
                    return a.tier - b.tier;
                if (a.score !== b.score)
                    return b.score - a.score;
                return a.at - b.at;
            });
        else
            // the last pick for this tab, then decayed usage for the entire rest of the list
            keyed.sort(function (a, b) {
                if (a.pin !== b.pin)
                    return b.pin - a.pin;
                if (a.score !== b.score)
                    return b.score - a.score;
                return a.at - b.at;
            });

        const out = [];
        for (var j = 0; j < keyed.length; j++)
            out.push(keyed[j].row);
        return out;
    }

    // ---- build results ----
    function refresh() {
        const m = effectiveMode();
        const q = effectiveQuery().toLowerCase();
        let out = [];

        if (m === "combi" || m === "drun") {
            const apps = [...DesktopEntries.applications.values].filter(function (d) {
                if (!d.name)
                    return false;
                if (!q.length)
                    return true;
                // The program name too, so typing a binary (`clipborg-gui`) finds its entry and
                // icon instead of only the run-command fallback; and Keywords=, which every
                // entry declares for exactly this and nothing here read.
                const prog = d.command && d.command.length ? String(d.command[0]).split("/").pop() : "";
                const hay = (d.name + " " + (d.genericName || "") + " " + (d.comment || "") + " "
                             + (d.keywords || []).join(" ") + " " + prog).toLowerCase();
                return hay.includes(q);
            }).sort((a, b) => a.name.localeCompare(b.name));
            // Alphabetical FIRST, then ranked: the alphabetical order is what rankGroup falls
            // back to for every app with no history, so it is still what an untouched list reads.
            const appRows = [];
            for (const d of apps)
                appRows.push({
                    kind: "app",
                    label: d.name,
                    sub: d.genericName || d.comment || "",
                    icon: d.icon || "",
                    // The id is COPIED as a plain string, not read back off `entry` later.
                    // DesktopEntries hands out a fresh DesktopEntry wrapper on every read of
                    // `.values` — the pointer differs between two refreshes of the same app —
                    // and the one captured here reads back as null a moment afterwards. So
                    // `entry.id` worked inside refresh() and was EMPTY by the time Ctrl+Del or
                    // the results IPC asked for it, which made the forget key silently do
                    // nothing on roughly half of the runs. An identity may not be a reference
                    // to something with its own lifetime.
                    id: d.id || "",
                    entry: d
                });
            out = out.concat(root.rankGroup(appRows, "app", q));
        }

        // Windows: the whole tab, or in combi a group ABOVE the apps, Raycast-style: typing an
        // app's name with one already open switches to it, and the launch row is one Down
        // away. No rankGroup: a window has no stable identity to record history against, and
        // focus order already ranks it.
        if (m === "windows")
            out = out.concat(root.windowRows(q));
        else if (m === "combi" && q.length)
            out = root.windowRows(q).concat(out);

        // combi: a few threads, then a few text clips, after the apps and above run. Both
        // wait for some typed text (a short query matches nearly everything) and share the
        // fetch, debounce and stale-answer guard of their own tab.
        if (m === "combi" && q.length >= root.combiThreadMinChars) {
            const tq = root.effectiveQuery();
            if (tq !== root.threadFor && tq !== root.threadPending) {
                root.threadPending = tq;
                threadDebounce.restart();
            }
            if (!root.agentsFresh) {
                root.agentsFresh = true;
                agentsProc.running = true;
            }
            if (tq === root.threadFor)
                out = out.concat(root.threadRows.slice(0, root.combiThreadLimit).map(r => root.withOpenState(Object.assign({}, r, {
                    sub: "thread  \u00b7  " + r.sub
                }))));
        }
        if (m === "combi" && q.length >= root.combiClipMinChars) {
            const cq = root.effectiveQuery();
            if (cq !== root.clipFor && cq !== root.clipPending) {
                root.clipPending = cq;
                clipDebounce.restart();
            }
            // Text only, and only the first line, cut short: combi shows whatever matches the
            // typed text, so a clip appears without being asked for. clipborg has no
            // sensitive flag to filter on yet; its own capture filters still apply.
            if (cq === root.clipFor)
                out = out.concat(root.clipRows.filter(r => !r.isImage).slice(0, root.combiClipLimit).map(r => Object.assign({}, r, {
                    label: r.firstLine.length > 60 ? r.firstLine.slice(0, 60) + "\u2026" : (r.firstLine || "(empty)"),
                    sub: "clipboard  \u00b7  " + r.sub
                })));
        }

        if (m === "clipboard") {
            // the raw query, not the lowered one: clipborg's FTS does its own case folding
            const cq = root.effectiveQuery();
            if (cq !== root.clipFor && cq !== root.clipPending) {
                root.clipPending = cq;
                clipDebounce.restart();
            }
            if (cq === root.clipFor)
                out = out.concat(root.clipRows);
        }

        if (m === "threads") {
            // the raw query: atuin's search does its own case folding
            const tq = root.effectiveQuery();
            if (tq !== root.threadFor && tq !== root.threadPending) {
                root.threadPending = tq;
                threadDebounce.restart();
            }
            if (!root.agentsFresh) {
                root.agentsFresh = true;
                agentsProc.running = true;
            }
            if (tq === root.threadFor)
                out = out.concat(root.threadRows.map(r => root.withOpenState(r)));
        }

        if (m === "run" || (m === "combi" && q.length)) {
            const runRows = [];
            // Commands run before, exactly as they were run — arguments and flags included. The
            // store has always recorded the full command line, but only $PATH entries and the
            // typed text ever became rows, so `mullvad disconnect` was written down 18 times and
            // never offered back: typing `mull` showed the bare `mullvad`. These come first so
            // a bin of the same name is deduplicated against them, and rankGroup puts the
            // used one above the bare binary within the same match tier.
            //
            // With nothing typed this is the run tab's whole list, ordered by the per-kind pin
            // and then usage. combi never gets here without a query.
            const seen = {};
            const history = LauncherStore.keysFor("run").filter(h => q.length ? h.key.toLowerCase().includes(q) : true).slice(0, 50);
            for (const h of history) {
                seen[h.key] = true;
                runRows.push({
                    kind: "run",
                    label: h.key,
                    sub: "history",
                    icon: "",
                    cmd: h.key
                });
            }
            // Shell history after the launcher's own picks, newest first. The raw query: atuin
            // folds case itself. combi gets the top few only: it is one group among several.
            const sk = root.shellKey(root.effectiveQuery());
            if (sk !== root.shellFor && sk !== root.shellPending) {
                root.shellPending = sk;
                shellDebounce.restart();
            }
            if (sk === root.shellFor) {
                let n = 0;
                for (const r of root.shellRows) {
                    if (seen[r.cmd])
                        continue;
                    if (m === "combi" && n >= 5)
                        break;
                    seen[r.cmd] = true;
                    runRows.push(r);
                    n++;
                }
            }
            const bins = root.pathBins.filter(b => q.length ? b.toLowerCase().includes(q) && !seen[b] : false).slice(0, 50);
            for (const b of bins)
                runRows.push({
                    kind: "run",
                    label: b,
                    sub: "run",
                    icon: "",
                    cmd: b
                });
            // freeform: always allow running exactly what was typed
            if (q.length && !bins.includes(effectiveQuery()) && !seen[effectiveQuery()])
                runRows.push({
                    kind: "run",
                    label: effectiveQuery(),
                    sub: "run command",
                    icon: "",
                    cmd: effectiveQuery()
                });
            // its own group, appended AFTER the apps — in combi the app list keeps the top
            out = out.concat(root.rankGroup(runRows, "run", q));
        }

        // combi's last row: take the typed text to the Ask tab. It does not send.
        if (m === "combi" && q.length && root.askOk)
            out.push({
                kind: "ask",
                label: "Ask: " + root.effectiveQuery(),
                sub: "ask " + root.askModel + "  \u00b7  Enter opens the Ask tab, Enter there sends",
                icon: "",
                question: root.effectiveQuery()
            });

        if (m === "files") {
            // Handled by FolderListModel below; mirrored into results for uniform nav.
            //
            // TWO SUB-GROUPS, directories first. FolderListModel already sorts that way
            // (sortField: Type), and ranking the mixed list as one group would undo it: a
            // directory can never carry a score, since navigation is not a selection, so any
            // file with history would be hoisted above every folder in the directory. Opening
            // `files` in ~ would put a once-opened notes.md above Documents/ and Downloads/,
            // which is a navigation regression dressed as a ranking feature.
            const fileRows = fileResults();
            const dirRows = [];
            const plainRows = [];
            for (var fi = 0; fi < fileRows.length; fi++)
                (fileRows[fi].isDir ? dirRows : plainRows).push(fileRows[fi]);
            // Directories still go through rankGroup so a typed query orders them by match
            // quality; with no query they have no score and no pin and come back untouched.
            out = root.rankGroup(dirRows, "file", q).concat(root.rankGroup(plainRows, "file", q));

            // Recursive matches below the current folder, from fd, AFTER the folder's own
            // entries and with the same directories-first split. Asynchronous: the first
            // refresh for a query shows only the folder listing, and the fd answer re-runs
            // refresh when it lands. Deduplicated against the listing by path.
            const fdKey = root.folder + "\n" + q;
            if (q.length >= root.fdMinChars) {
                if (fdKey !== root.fdFor && fdKey !== root.fdPending) {
                    root.fdPending = fdKey;
                    fdDebounce.restart();
                }
                if (fdKey === root.fdFor) {
                    const listed = {};
                    for (const r of fileRows)
                        listed[r.path] = true;
                    const deepDirs = [];
                    const deepFiles = [];
                    for (const r of root.fdRows)
                        if (!listed[r.path])
                            (r.isDir ? deepDirs : deepFiles).push(r);
                    out = out.concat(root.rankGroup(deepDirs, "file", q)).concat(root.rankGroup(deepFiles, "file", q));
                }
            }
        }

        if (m === "emoji") {
            if (!root.emojiData.length) {
                loadEmoji(); // async; re-runs refresh when loaded
            } else {
                const emojiRows = [];
                for (const em of root.emojiData) {
                    if (q.length && (em.n + " " + em.k).toLowerCase().indexOf(q) < 0)
                        continue;
                    emojiRows.push({
                        kind: "emoji",
                        label: em.n,
                        sub: em.g + (em.k.length ? " · " + em.k : ""),
                        icon: "",
                        char: em.e
                    });
                }
                out = out.concat(root.rankGroup(emojiRows, "emoji", q));
            }
        }

        if (m === "glyphs") {
            if (!root.glyphData.length) {
                loadGlyphs(); // async; re-runs refresh when loaded
            } else {
                const glyphRows = [];
                for (const gl of root.glyphData) {
                    // group is searchable too ("nerd md", "math", ...)
                    if (q.length && (gl.n + " " + gl.k + " " + gl.g).toLowerCase().indexOf(q) < 0)
                        continue;
                    glyphRows.push({
                        kind: "glyph",
                        label: gl.n,
                        sub: gl.g + (gl.k.length ? " · " + gl.k : ""),
                        icon: "",
                        char: gl.e
                    });
                }
                out = out.concat(root.rankGroup(glyphRows, "glyph", q));
            }
        }

        if (m === "icons") {
            if (!root.iconData.length) {
                loadIcons(); // async; re-runs refresh when loaded
            } else {
                const iconRows = [];
                for (const ic of root.iconData) {
                    if (q.length && ic.n.toLowerCase().indexOf(q) < 0)
                        continue;
                    iconRows.push({
                        kind: "icon",
                        label: ic.n,
                        sub: ic.p,
                        icon: "",
                        path: ic.p
                    });
                }
                out = out.concat(root.rankGroup(iconRows, "icon", q));
            }
        }

        if (m === "wallpaper") {
            if (!root.wallpaperData.length) {
                loadWallpapers(); // async; re-runs refresh when loaded
            } else {
                // ". random" first row (rofi parity) — resolved to a concrete file on activate
                if (!q.length)
                    out.push({
                        kind: "wallpaper",
                        label: ". random",
                        sub: "pick one at random",
                        icon: "",
                        path: "",
                        preview: "",
                        random: true
                    });
                // The `. random` row above is pushed OUTSIDE the ranked group on purpose: it
                // has no history of its own (what it records is whatever file it lands on), and
                // rofi parity puts it first.
                const wallRows = [];
                for (const wp of root.wallpaperData) {
                    if (q.length && wp.n.toLowerCase().indexOf(q) < 0)
                        continue;
                    wallRows.push({
                        kind: "wallpaper",
                        label: wp.n,
                        sub: wp.p,
                        icon: "",
                        path: wp.p,
                        preview: wp.v,
                        random: false
                    });
                }
                out = out.concat(root.rankGroup(wallRows, "wallpaper", q));
            }
        }

        root.results = out;
        list.currentIndex = out.length ? root.nextSelectable(-1, 1) : -1;
    }

    // Flat list: navigation is a plain clamp, no skipping.
    function nextSelectable(idx, dir) {
        if (!root.results.length)
            return idx;
        return Math.min(Math.max(idx + dir, 0), root.results.length - 1);
    }

    // ---- files mode ----
    // Recursive search (fd) behind the files tab, for 2+ typed characters. fd rather than
    // plocate: plocate is instant but reads an index only as fresh as the last updatedb and
    // ignores .gitignore; fd walks live and skips gitignored paths. --one-file-system keeps it
    // off network mounts (~/nas), where one slow share would stall the search.
    //
    // Hidden paths by ALLOWLIST, because the files this is most often for are config files and
    // nearly all of them live under a dot-directory. fd has no allowlist flag, so it runs with
    // --hidden plus a generated ignore file in gitignore syntax: ".*" drops every hidden name,
    // then "!<name>" lets the allowed ones back in at any depth. Allowed names come from
    // Shell.launcherFilesHidden (QS_LAUNCHER_FILES_HIDDEN, default .config). Non-hidden bulk
    // that .gitignore does not always cover is excluded by name.
    readonly property int fdMinChars: 2
    readonly property int fdMaxResults: 150
    readonly property var fdExcludes: ["node_modules", "__pycache__", "target"]
    readonly property string fdIgnorePath: Quickshell.env("XDG_RUNTIME_DIR") + "/quickshell-launcher-fd.ignore"
    // rewritten whenever the allowlist changes (the settings file is watched)
    readonly property string fdIgnoreText: [".*"].concat(Shell.launcherFilesHidden.map(n => "!" + n)).join("\n")
    onFdIgnoreTextChanged: root.writeFdIgnore()
    function writeFdIgnore() {
        fdIgnoreWriter.running = false;
        fdIgnoreWriter.command = ["sh", "-c", 'printf "%s\\n" "$@" > "$0"', root.fdIgnorePath].concat(root.fdIgnoreText.split("\n"));
        fdIgnoreWriter.running = true;
        root.fdFor = ""; // the allowlist changed, so a cached answer is stale
    }
    Process {
        id: fdIgnoreWriter
    }
    property string fdPending: ""   // folder + "\n" + query queued behind the debounce
    property string fdFor: ""       // folder + "\n" + query that fdRows answers
    property var fdRows: []
    Timer {
        id: fdDebounce
        interval: 150
        onTriggered: {
            const key = root.fdPending;
            const cut = key.indexOf("\n");
            const dir = key.substring(0, cut);
            const q = key.substring(cut + 1);
            fdProc.running = false;
            fdProc.forKey = key;
            const cmd = ["fd", "--ignore-case", "--fixed-strings", "--hidden", "--ignore-file", root.fdIgnorePath, "--one-file-system", "--color", "never", "--max-results", String(root.fdMaxResults)];
            for (const x of root.fdExcludes)
                cmd.push("--exclude", x);
            fdProc.command = cmd.concat(["--", q, dir]);
            fdProc.running = true;
        }
    }
    Process {
        id: fdProc
        property string forKey: ""
        stdout: StdioCollector {
            onStreamFinished: {
                // a slower, superseded run must not overwrite a newer answer
                if (fdProc.forKey !== root.fdPending)
                    return;
                const base = root.folder.endsWith("/") ? root.folder : root.folder + "/";
                const rows = [];
                for (const line of this.text.split("\n")) {
                    if (!line.length)
                        continue;
                    // fd 10 marks directories with a trailing "/"
                    const isDir = line.endsWith("/");
                    const path = isDir ? line.slice(0, -1) : line;
                    const name = path.split("/").pop();
                    const rel = path.startsWith(base) ? path.substring(base.length) : path;
                    const parent = rel.includes("/") ? rel.substring(0, rel.lastIndexOf("/")) : ".";
                    rows.push({
                        kind: "file",
                        label: name,
                        sub: parent,
                        icon: "",
                        path: path,
                        isDir: isDir
                    });
                }
                // Shallowest first. fd's own order is its parallel walk's, i.e. arbitrary, and
                // rankGroup keeps the incoming order between rows of the same match tier — so
                // this is what puts ~/.config/hypr/lua/keybindings.lua above the copies in
                // every ~/worktrees/* checkout.
                rows.sort((a, b) => a.path.split("/").length - b.path.split("/").length);
                root.fdRows = rows;
                root.fdFor = fdProc.forKey;
                if (root.visible)
                    root.refresh();
            }
        }
    }

    FolderListModel {
        id: folderModel
        folder: "file://" + root.folder
        showDotAndDotDot: true
        showHidden: false
        sortField: FolderListModel.Type
    }
    function fileResults() {
        let out = [];
        const q = effectiveQuery().toLowerCase();
        for (let i = 0; i < folderModel.count; i++) {
            const name = folderModel.get(i, "fileName");
            const isDir = folderModel.get(i, "fileIsDir");
            const path = folderModel.get(i, "filePath");
            if (q.length && !name.toLowerCase().includes(q))
                continue;
            out.push({
                kind: "file",
                label: name,
                sub: path,
                icon: "",
                path: path,
                isDir: isDir
            });
        }
        return out;
    }

    // ---- selection history ----
    // The stable identity of a row, which is what LauncherStore keys on — NEVER the display
    // label, which is user-visible, localised, and changes under us. Empty means "this row has
    // no history": a directory (navigation is not a selection) and the `. random` wallpaper row,
    // which has nothing to record until it has picked a file.
    function selectionKey(item) {
        if (!item)
            return "";
        // `item.id` first, and `entry.id` only as a fallback: see the note where app rows are
        // built. The reference can be dead by the time this is called; the string cannot.
        if (item.kind === "app")
            return item.id || ((item.entry && item.entry.id) ? item.entry.id : "");
        if (item.kind === "run")
            return item.cmd || "";
        if (item.kind === "file")
            return item.isDir ? "" : (item.path || "");
        if (item.kind === "emoji" || item.kind === "glyph")
            return item.char || "";
        if (item.kind === "icon")
            return item.label || "";
        if (item.kind === "wallpaper")
            return item.random ? "" : (item.path || "");
        return "";
    }

    // Which kind of selection the active tab is about. The empty-query pin is per KIND, so this
    // is what decides that opening emoji pins the last emoji rather than the last app. Every tab
    // maps onto exactly one kind, which is why the store needs no `mode` column.
    function activeKind() {
        const m = effectiveMode();
        if (m === "combi" || m === "drun")
            return "app";
        if (m === "glyphs")
            return "glyph";
        if (m === "icons")
            return "icon";
        if (m === "files")
            return "file";
        if (m === "windows")
            return "window";
        if (m === "clipboard")
            return "clip";
        if (m === "threads")
            return "thread";
        return m; // run | emoji | wallpaper
    }

    // Enter on a file: text opens in $EDITOR (nvim) in a Ghostty window started in the file's
    // directory; anything else goes to xdg-open as before. Decided by `file --mime-type` rather
    // than by extension, so dotfiles with no extension (.zshrc, hypridle.conf's siblings, an
    // extensionless script) still count as text, and -L follows stow symlinks, which `file`
    // otherwise reports as inode/symlink. The path arrives as "$1" — never spliced into
    // the script text — so no file name can inject shell.
    readonly property string fileOpenScript: 'f="$1"; case "$(file -L -b --mime-type -- "$f")" in ' +
        'text/*|inode/x-empty|application/json|application/xml|application/javascript|application/x-ndjson) ' +
        'exec "$2" --class app.editor --cwd "$(dirname -- "$f")" --label "$(basename -- "$f")" -- "${EDITOR:-nvim}" -- "$f";; ' +
        '*) exec xdg-open "$f";; esac'

    // Opens a launcher action that needs a terminal in the terminal target
    // ($QS_LAUNCHER_TERMINAL: ghostty | tmux | rex, falling back to ghostty).
    readonly property string termScript: Quickshell.env("HOME") + "/.config/quickshell/scripts/launcher-term.sh"

    // ---- activation ----
    // `alt` is Shift+Enter: the row's second action, where it has one (a thread forks).
    function activate(item, alt) {
        if (!item)
            return;
        if (item.kind === "app") {
            // The desktop-entry id, not the name: the name is localised and user-visible.
            LauncherStore.record("app", root.selectionKey(item), item.label);
            item.entry.execute();
            close();
        } else if (item.kind === "thread") {
            // `--project` puts a tmux target in the session named for the thread's repo. atuin
            // finds the thread's own folder itself (or the same place in a repo of that name);
            // --cwd only decides where the terminal starts. Never `resume --print`: it is not
            // read-only, it catches the thread up and writes transcripts.
            const cmd = ["atuin", "threads", "resume"].concat(alt ? ["--fork"] : []).concat([item.threadId]);
            const run = ["--project", "--cwd", item.cwd || Quickshell.env("HOME"), "--label", alt ? "fork" : "resume", "--hint", alt ? "" : "Shift+Enter in the launcher forks it instead.", "--"].concat(cmd);
            // Already open somewhere: show that one rather than resume a second copy, which
            // would leave two harnesses writing the same thread. A tmux jump carries the resume
            // as its fallback, for a pane that closed since the scan; a Rex jump does not.
            let jump = [];
            if (item.open && !alt)
                jump = item.open.where === "rex" ? ["--jump-rex", item.open.rex_session, item.open.block] : ["--jump-tmux", item.open.pane];
            Quickshell.execDetached([root.termScript].concat(jump).concat(jump.length && item.open.where === "rex" ? [] : run));
            close();
        } else if (item.kind === "ask") {
            input.text = "?" + item.question;   // the prefix selects the tab; onTextChanged refreshes
            input.cursorPosition = input.text.length;
        } else if (item.kind === "clip") {
            Quickshell.execDetached(root.clipborgCmd.concat(["copy", String(item.clipId)]));
            close();
        } else if (item.kind === "window") {
            // not recorded: an address dies with the window, so it is no identity to rank by
            Quickshell.execDetached(["hyprctl", "dispatch", 'hl.dsp.focus({ window = "address:' + item.address + '" })']);
            close();
        } else if (item.kind === "run") {
            LauncherStore.record("run", item.cmd, item.label);
            // Enter: a GUI program, or a one-shot CLI command (see isQuickRun), runs detached;
            // anything else in the terminal target, where the window stays on a shell once the
            // command ends (as if you had typed it there). Shift+Enter does the other one. Both
            // start in the folder the command last ran in.
            if (root.isGuiCommand(item.cmd)) {
                if (alt)
                    root.runInTerminal(item.cmd, item.cwd || Quickshell.env("HOME"));
                else
                    root.runDetached(item.cmd, item.cwd || Quickshell.env("HOME"), false);
            } else {
                root.startRun(item, alt);
            }
            close();
        } else if (item.kind === "file") {
            if (item.isDir) {
                // Directory navigation is deliberately NOT a selection, and a file does not
                // boost its parent directory either — this stays as unrecorded as it is today.
                root.folder = item.path;
                query = "";
                input.text = "";
                Qt.callLater(refresh);
            } else {
                LauncherStore.record("file", item.path, item.label);
                Quickshell.execDetached(["sh", "-c", root.fileOpenScript, "launcher-open", item.path, root.termScript]);
                close();
            }
        } else if (item.kind === "emoji" || item.kind === "glyph") {
            LauncherStore.record(item.kind, item.char, item.label);
            Quickshell.execDetached(["wl-copy", item.char]);
            close();
        } else if (item.kind === "icon") {
            // the icon NAME is the identity — it is also what gets copied
            LauncherStore.record("icon", item.label, item.label);
            Quickshell.execDetached(["wl-copy", item.label]);
            close();
        } else if (item.kind === "wallpaper") {
            // full path straight to the apply seam — no basename re-find (lossy)
            let target = item.path;
            if (item.random && root.wallpaperData.length)
                target = root.wallpaperData[Math.floor(Math.random() * root.wallpaperData.length)].p;
            if (target.length) {
                // the RESOLVED target, so `. random` records the wallpaper it actually picked
                // rather than the string "random"
                LauncherStore.record("wallpaper", target, item.random ? target.split("/").pop() : item.label);
                Quickshell.execDetached([Quickshell.env("HOME") + "/.config/hypr/scripts/WallpaperApply.sh", target]);
            }
            close();
        }
    }

    // Ctrl+Del drops the highlighted row's HISTORY, not the row: the app, file or emoji stays in
    // the results and falls back to its alphabetical position. A history the user cannot correct
    // is one they will resent.
    //
    // The chord is free — the input binds Ctrl+N / Ctrl+P for navigation and nothing else — and
    // accepting the event also stops TextField's built-in delete-word-forward from firing, since
    // Keys.priority is BeforeItem by default.
    function forgetSelected() {
        const item = root.results[list.currentIndex];
        if (!item)
            return;
        const key = root.selectionKey(item);
        if (!key.length)
            return;
        LauncherStore.forget(item.kind, key);
        root.refresh();
        // Keep the highlight on the same row rather than on whatever landed at the top: it has
        // just moved down the list, and that movement IS the feedback that it worked.
        for (var i = 0; i < root.results.length; i++) {
            if (root.results[i].kind === item.kind && root.selectionKey(root.results[i]) === key) {
                list.currentIndex = i;
                break;
            }
        }
    }

    // The current result list as JSON — kind, label, the history key and the decayed score.
    // A pure in-memory read, so an IpcHandler can return it immediately, and the same kind of
    // surface `qs ipc call notifications history` already is: a way to see what the shell
    // decided without taking a screenshot of it. It is also what the ranking test asserts on.
    function resultsJson(limit) {
        const n = (limit && limit > 0) ? Math.min(limit, 500) : 50;
        const out = [];
        for (var i = 0; i < root.results.length && i < n; i++) {
            const it = root.results[i];
            const key = root.selectionKey(it);
            out.push({
                kind: it.kind,
                label: it.label,
                sub: it.sub || "",
                key: key,
                score: key ? LauncherStore.scoreOf(it.kind, key) : 0
            });
        }
        return JSON.stringify(out);
    }

    // The Ask tab's state, for the IPC and the rig: the pane is not a result row.
    function askJson() {
        return JSON.stringify({
            ok: root.askOk,
            model: root.askModel,
            blocked: root.askBlocked,
            busy: root.askBusy,
            question: root.askQuestion,
            answer: root.askAnswer,
            error: root.askError
        });
    }

    // ---- click-away to close ----
    MouseArea {
        anchors.fill: parent
        onClicked: root.close()
    }

    // three energy lines fanning from the bar sections into the box;
    // the box materializes only once the fan has landed
    ConnectorFan {
        id: fan
        box: box
        active: root.visible
    }

    // water-mirror reflection under the box
    Reflection {
        sourceItem: box
        anchors.top: box.bottom
        anchors.topMargin: 2
        anchors.horizontalCenter: box.horizontalCenter
        opacity: box.opacity
        z: 1
    }

    // ---- the launcher box ----
    Rectangle {
        id: box
        // Scales with the monitor, within bounds: a portrait 1440 still fits, and a 4K panel
        // gets room for long commands and thread titles.
        width: Math.round(Math.max(780, Math.min(1180, root.width * 0.58)))
        height: Math.round(Math.max(560, Math.min(820, root.height * 0.68)))
        anchors.centerIn: parent
        radius: Theme.radius
        color: Qt.rgba(Theme.bg.r, Theme.bg.g, Theme.bg.b, Theme.surfaceOpacity)
        // materialize only once the connector fan has landed
        opacity: fan.landed ? 1 : 0
        Behavior on opacity {
            NumberAnimation {
                duration: Theme.animFast
            }
        }

        // animated energy border tracing the box (replaces the static stroke)
        EnergyBorder {
            anchors.fill: parent
            radius: parent.radius
            thickness: Theme.borderThickness
            energy: 0.7
        }

        // cursor-lit glimmer over the box
        Shimmer {
            anchors.fill: parent
            radius: parent.radius
        }

        // swallow clicks so click-away doesn't fire inside the box
        MouseArea {
            anchors.fill: parent
        }

        Column {
            anchors.fill: parent
            anchors.margins: Theme.pad
            spacing: Theme.pad

            // mode tabs — rofi's mode-switcher row, which the quickshell launcher never carried
            // over. Click or Tab; the lit tab is activeMode, so a typed prefix moves it too.
            Row {
                id: tabRow
                width: parent.width
                height: 26
                spacing: 4

                Repeater {
                    model: root.modes

                    Rectangle {
                        readonly property bool current: modelData.name === root.activeMode
                        width: tabText.implicitWidth + 18
                        height: parent.height
                        radius: 4
                        color: current ? "transparent" : (tabMa.containsMouse ? Qt.rgba(Theme.fg.r, Theme.fg.g, Theme.fg.b, 0.08) : "transparent")

                        // the current tab wears the plasma fill the mode chip used to
                        EnergyFill {
                            anchors.fill: parent
                            radius: parent.radius
                            visible: parent.current
                        }

                        Text {
                            id: tabText
                            anchors.centerIn: parent
                            text: modelData.chord.length ? modelData.name + "  " + modelData.chord : modelData.name
                            color: parent.current ? Theme.fg : Theme.subtext
                            font.family: Theme.fontMono
                            font.pixelSize: Theme.fontSize - 2
                            font.bold: parent.current
                        }

                        MouseArea {
                            id: tabMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.selectMode(modelData.name);
                                input.forceActiveFocus();
                            }
                        }
                    }
                }
            }

            Rectangle {
                id: header
                width: parent.width
                height: 46
                color: Qt.rgba(Theme.surface.r, Theme.surface.g, Theme.surface.b, 0.5)
                radius: Theme.radius

                // accent underline
                Rectangle {
                    anchors.bottom: parent.bottom
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: 6
                    anchors.rightMargin: 6
                    height: 2
                    radius: 1
                    color: Theme.accent
                }

                // (the mode chip lived here; the tab row above states the mode now)

                // result count
                Text {
                    id: countText
                    anchors.right: parent.right
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.results.length + (root.results.length === 1 ? " result" : " results")
                    color: Theme.subtext
                    font.family: Theme.fontMono
                    font.pixelSize: Theme.fontSize - 2
                }

                TextField {
                    id: input
                    anchors.left: parent.left
                    anchors.right: countText.left
                    anchors.leftMargin: 12
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    placeholderText: root.activeMode === "files"
                        ? root.folder
                        : root.activeMode === "emoji"
                            ? "Search emoji  ·  Enter copies to clipboard"
                            : root.activeMode === "glyphs"
                                ? "Search glyphs  ·  Enter copies to clipboard"
                                : root.activeMode === "icons"
                                    ? "Search icons  ·  Enter copies icon name"
                                    : root.activeMode === "windows"
                                        ? "Search open windows  ·  Enter focuses"
                                    : root.activeMode === "clipboard"
                                        ? "Search clipboard history  ·  Enter copies"
                                    : root.activeMode === "run"
                                        ? "Run a command  ·  history: " + root.historyScopeLabels[root.historyScope] + " (Ctrl+H)  ·  Shift+Enter runs it the other way"
                                    : root.activeMode === "ask"
                                        ? "Ask a question  ·  Enter sends  ·  Ctrl+Y copies the answer"
                                    : root.activeMode === "threads"
                                        ? "Search agent threads  ·  Enter resumes or jumps to an open one  ·  Shift+Enter forks"
                                    : root.activeMode === "wallpaper"
                                        ? "Search wallpapers  ·  Enter applies"
                                        : "Search apps  ·  Tab switches mode"   // the prefixes are on the tabs now
                    color: Theme.fg
                    font.family: Theme.fontMono
                    font.pixelSize: Theme.fontSize
                    background: Rectangle {
                        color: "transparent"
                    }
                    onTextChanged: {
                        root.query = text;
                        root.refresh();
                    }
                    Keys.onPressed: function (e) {
                        if (e.key === Qt.Key_Escape) {
                            root.close();
                            e.accepted = true;
                        } else if (e.key === Qt.Key_Down || (e.key === Qt.Key_N && (e.modifiers & Qt.ControlModifier))) {
                            list.currentIndex = root.nextSelectable(list.currentIndex, 1);
                            e.accepted = true;
                        } else if (e.key === Qt.Key_Up || (e.key === Qt.Key_P && (e.modifiers & Qt.ControlModifier) && !(e.modifiers & Qt.AltModifier))) {
                            list.currentIndex = root.nextSelectable(list.currentIndex, -1);
                            e.accepted = true;
                        } else if ((e.key === Qt.Key_Return || e.key === Qt.Key_Enter) && root.activeMode === "ask") {
                            root.askSend(root.effectiveQuery());
                            e.accepted = true;
                        } else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                            root.activate(root.results[list.currentIndex], (e.modifiers & Qt.ShiftModifier) !== 0);
                            e.accepted = true;
                        } else if (e.key === Qt.Key_H && (e.modifiers & Qt.ControlModifier) && (root.activeMode === "run" || root.activeMode === "combi")) {
                            root.cycleHistoryScope();
                            e.accepted = true;
                        } else if (e.key === Qt.Key_Y && (e.modifiers & Qt.ControlModifier)) {
                            const it = root.results[list.currentIndex];
                            if (root.activeMode === "ask") {
                                if (root.askAnswer.length) {
                                    Quickshell.execDetached(["wl-copy", "--", root.askAnswer]);
                                    root.close();
                                }
                            } else if (it && it.kind === "run") {
                                Quickshell.execDetached(["wl-copy", "--", it.cmd]);
                                root.close();
                            }
                            e.accepted = true;
                        } else if (e.key === Qt.Key_Delete && (e.modifiers & Qt.ControlModifier)) {
                            root.forgetSelected();
                            e.accepted = true;
                        } else if (e.key === Qt.Key_Tab) {
                            root.cycleMode(1);
                            e.accepted = true;
                        } else if (e.key === Qt.Key_Backtab) {
                            root.cycleMode(-1);
                            e.accepted = true;
                        }
                    }
                }
            }

            // the Ask tab's answer, in place of the result list
            Flickable {
                id: askPane
                visible: root.activeMode === "ask"
                width: parent.width
                height: parent.height - tabRow.height - header.height - parent.spacing * 2
                clip: true
                contentHeight: askBody.implicitHeight + 24
                // follow the stream while it is coming in
                onContentHeightChanged: if (root.askBusy)
                    contentY = Math.max(0, contentHeight - height)
                TextEdit {
                    id: askBody
                    x: 14
                    y: 12
                    width: askPane.width - 28
                    readOnly: true
                    selectByMouse: true
                    wrapMode: TextEdit.Wrap
                    textFormat: TextEdit.MarkdownText
                    text: root.askText()
                    color: Theme.fg
                    selectionColor: Theme.accent
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fontSize
                }
            }

            ListView {
                id: list
                visible: root.activeMode !== "ask"
                width: parent.width
                // derived from the siblings, so adding/resizing a header row can't strand the list
                height: parent.height - tabRow.height - header.height - parent.spacing * 2
                clip: true
                model: root.results
                currentIndex: 0
                // Up/Down set `currentIndex` directly, and a ListView only auto-scrolls for keys
                // it handles itself — without this the selection walks off the viewport and the
                // visible window never catches up (same fix as KeymapOverlay and ClipboardDialog).
                onCurrentIndexChanged: if (currentIndex >= 0)
                    positionViewAtIndex(currentIndex, ListView.Contain)
                delegate: Rectangle {
                    id: del
                    readonly property bool current: ListView.isCurrentItem
                    readonly property bool isWallpaper: modelData.kind === "wallpaper"
                    width: list.width
                    // wallpaper rows are tall enough for a readable thumbnail
                    height: isWallpaper ? 90 : 44
                    color: "transparent"
                    radius: 4

                    // animated lava fill on the selected row — subtle: it's a selector,
                    // not a status indicator, so keep it translucent under the row content
                    EnergyFill {
                        visible: del.current
                        anchors.fill: parent
                        radius: parent.radius
                        alpha: 0.3
                    }

                    // left accent bar on the selected row
                    Rectangle {
                        visible: del.current
                        anchors.left: parent.left
                        anchors.leftMargin: 3
                        anchors.verticalCenter: parent.verticalCenter
                        width: 3
                        height: parent.height - 12
                        radius: 2
                        color: Theme.accent
                    }

                    Row {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.leftMargin: 14
                        anchors.rightMargin: 8
                        spacing: 10

                        // icon: themed app icon, wallpaper thumbnail, else a mono glyph per kind
                        Item {
                            id: iconBox
                            width: del.isWallpaper ? 140 : 28
                            height: del.isWallpaper ? 78 : 28
                            anchors.verticalCenter: parent.verticalCenter
                            Image {
                                id: appIcon
                                anchors.fill: parent
                                visible: source != ""
                                source: (modelData.kind === "clip" && modelData.preview)
                                    ? "file://" + modelData.preview
                                    : ((modelData.kind === "app" || modelData.kind === "window" || modelData.kind === "clip") && modelData.icon)
                                    ? Quickshell.iconPath(modelData.icon, true)
                                    : modelData.kind === "icon"
                                        ? "file://" + modelData.path
                                        : (del.isWallpaper && modelData.preview.length)
                                            ? "file://" + modelData.preview
                                            : ""
                                sourceSize.width: del.isWallpaper ? 280 : 28
                                sourceSize.height: del.isWallpaper ? 156 : 28
                                fillMode: del.isWallpaper ? Image.PreserveAspectCrop : Image.PreserveAspectFit
                                asynchronous: true
                                smooth: true
                            }
                            Text {
                                anchors.centerIn: parent
                                visible: !appIcon.visible
                                text: (modelData.kind === "emoji" || modelData.kind === "glyph")
                                    ? modelData.char
                                    : modelData.kind === "clip"
                                    ? "\uf0ea" // clipboard
                                    : modelData.kind === "window"
                                    ? "" // window
                                    : modelData.kind === "run"
                                    ? "" // terminal
                                    : modelData.kind === "file"
                                        ? (modelData.isDir ? "" : "") // folder / file
                                        : del.isWallpaper
                                            ? "󰒿" // shuffle — the random row has no preview
                                            : "" // app fallback
                                color: Theme.accent
                                font.family: Theme.fontUi
                                font.pixelSize: (modelData.kind === "emoji" || modelData.kind === "glyph") ? 22 : del.isWallpaper ? 30 : 18
                            }
                        }

                        Column {
                            width: parent.width - iconBox.width - 10
                            anchors.verticalCenter: parent.verticalCenter
                            Text {
                                text: modelData.label
                                color: Theme.fg
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fontSize
                                elide: Text.ElideRight
                                width: parent.width
                            }
                            Text {
                                text: modelData.sub
                                visible: modelData.sub.length > 0
                                color: Theme.subtext
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fontSize - 2
                                elide: Text.ElideRight
                                width: parent.width
                            }
                        }
                    }
                    MouseArea {
                        anchors.fill: parent
                        // headers are clickable too now: activate() toggles their fold
                        onClicked: {
                            list.currentIndex = index;
                            root.activate(modelData);
                        }
                    }
                }
            }
        }
    }

}
