#!/bin/sh
# lib.agentvm.sh
#
# The only file in AgentVM.app that runs agent-vm. Every window reads images, boxes and their
# state through the functions here, so there is one place that knows which agent-vm is in use,
# how to read its answers, and how its failures reach the user.
#
# WHICH agent-vm. Three candidates, the first one set wins:
#   - AGENTVM_APP_AGENT_VM in the environment: the test seam, pointed at
#     Tests/helpers/fake_agent_vm.sh;
#   - "developerAgentVM" in the app's settings.json: a developer override, typically
#     ~/Development/agent-vm/.build/signed/release/agent-vm, so the app can follow an agent-vm
#     working tree while the two change together;
#   - the installed ~/.local/bin/agent-vm. The app carries no agent-vm of its own. agent-vm's
#     installer puts each version in a folder of its own (~/.local/share/agent-vm/versions/<v>/,
#     with agent-vm-guest, the network packs and the image recipes beside it) and points the
#     link in ~/.local/bin at the newest. Terminal (agent-vm, avm), Cadabra and this app all run
#     that one.
# Nothing else: not $PATH, which a Finder-launched app does not share with Terminal.
# "agentVMHome" in settings.json, when set, becomes AGENT_VM_HOME for every run: agent-vm's
# store root. It applies to whichever binary runs, so switching binaries never switches stores.
#
# READING ITS ANSWERS. Only --json output is read, with /usr/bin/jq, into tab-separated rows in
# which no field is empty (an absent value is "-"), because `read` with a tab IFS collapses
# empty fields and shifts every column after them. agent-vm's human text changes freely; its
# JSON is a contract with this library. A failed call leaves agent-vm's own message (written for
# people, naming the fix) for agentvm_last_error.
#
# THE VERSION RULE. AGENTVM_MIN_VERSION is the agent-vm version the app is built and tested
# against, always the newest: there is one development stream, so an older agent-vm is refused
# rather than guessed at. update-agentvmapp.sh rewrites the line from the agent-vm working tree
# at every build, and the tests compare it with the fixtures' version.
#
# POSIX sh (bash 3.2 in POSIX mode) only. Validate with "sh -n".
[ -n "${__AGENTVM_APP_LIB:-}" ] && return 0
__AGENTVM_APP_LIB=1

AGENTVM_MIN_VERSION="0.10.0"

# The app's own state, and where agent-vm's installer puts the link to the newest agent-vm.
agentvm_support_dir="$HOME/Library/Application Support/AgentVM"
agentvm_settings="$agentvm_support_dir/settings.json"
agentvm_installed="$HOME/.local/bin/agent-vm"

# Where agentvm_json leaves agent-vm's stderr for agentvm_last_error. Named after the handler's
# pid: $$ is the handler's own pid inside every subshell of it too, so a call made in $( ) - the
# usual way to call it - still leaves the message where the caller can find it afterwards.
agentvm_err_file="${TMPDIR:-/tmp}/AgentVM.agentvm.$$.stderr"

# The codes agentvm_available returns when agent-vm cannot be used, besides 1 (installing would
# not help: a broken developer override or test seam).
agentvm_not_installed=2
agentvm_too_old=3

# The jq definitions every row filter uses. cell: null becomes "-", tabs and line breaks inside
# a value become spaces, and an empty string becomes "-", so every row has all its fields.
# false stays "false": `// "-"` would replace it too.
agentvm_jq_defs='def cell: if . == null then "-" else tostring | gsub("[\t\n\r]"; " ") | if . == "" then "-" else . end end;
def row: map(cell) | join("\t");'

# The three cells that say what an image or a box runs, from its guest, agent-vm's words for its
# system, its macOS version and its Linux system:
#   guest         macos or linux. An entry that does not say is macOS, as agent-vm reads a record
#                 from before it knew Linux.
#   system        agent-vm's words: "macOS 27.0.1 (26A434)", "Debian GNU/Linux 13 (trixie)".
#   systemShort   for a card or a table: "macOS 27.0.1"; for Linux the distribution with its
#                 first letter in upper case and its version ("Debian 13"), which is how agent-vm's
#                 own lists write it; agent-vm's words when the entry has neither.
agentvm_jq_guest_defs='
def guest_cells($guest; $system; $macos; $linux):
    ($guest // "macos") as $kind
    | (($linux.distribution // "") | if . == "" then null else (.[0:1] | ascii_upcase) + .[1:] end) as $name
    | [$kind, $system,
       (if $kind == "linux" and $name != null then
            (if ($linux.version // "") == "" then $name else "\($name) \($linux.version)" end)
        elif $kind != "linux" and ($macos // "") != "" then "macOS \($macos)"
        else $system end)];'

# agentvm_setting <key>  ->  that string from settings.json, or nothing.
# Reads only: a missing or malformed file, or a value that is not a string, is nothing.
agentvm_setting() {
    [ -f "$agentvm_settings" ] || return 0
    /usr/bin/jq -r --arg key "$1" '.[$key] | strings' "$agentvm_settings" 2>/dev/null
}

# agentvm_display_path <path>  ->  the path with the home folder written as "~", for the window.
agentvm_display_path() {
    case "$1" in
        "$HOME"/*) printf '~/%s\n' "${1#"$HOME"/}" ;;
        *)         printf '%s\n' "$1" ;;
    esac
}

# agentvm_origin  ->  test, developer or installed: where agentvm_bin's answer comes from.
# The window names it next to the version, so a forgotten override is visible.
agentvm_origin() {
    if [ -n "${AGENTVM_APP_AGENT_VM:-}" ]; then
        echo "test"
        return 0
    fi
    local _override="$(agentvm_setting developerAgentVM)"
    if [ -n "$_override" ]; then
        echo "developer"
        return 0
    fi
    echo "installed"
}

# agentvm_bin  ->  the agent-vm this library runs (see the header for the order).
agentvm_bin() {
    if [ -n "${AGENTVM_APP_AGENT_VM:-}" ]; then
        printf '%s\n' "$AGENTVM_APP_AGENT_VM"
        return 0
    fi
    local _override="$(agentvm_setting developerAgentVM)"
    if [ -n "$_override" ]; then
        printf '%s\n' "$_override"
        return 0
    fi
    printf '%s\n' "$agentvm_installed"
}

# agentvm_run <args...>  ->  agent-vm's output and status, run with the app's store setting.
# agent-vm reads this function's stdin.
agentvm_run() {
    # Neither lookup reads stdin: what is piped to this function reaches agent-vm whole.
    local _bin="$(agentvm_bin </dev/null)"
    local _home="$(agentvm_setting agentVMHome </dev/null)"
    if [ -n "$_home" ]; then
        AGENT_VM_HOME="$_home" "$_bin" "$@"
        return $?
    fi
    "$_bin" "$@"
}

# agentvm_json <args...>  ->  agent-vm's JSON on stdout, and agent-vm's status.
# --json goes last, after the caller's arguments; callers pass names that agentvm_valid_name
# accepted, so nothing after them can be read as an option or a program's argv.
# stderr is kept apart for agentvm_last_error and removed when the call succeeds.
agentvm_json() {
    /bin/rm -f "$agentvm_err_file"
    agentvm_run "$@" --json 2>"$agentvm_err_file"
    local _status=$?
    if [ "$_status" -eq 0 ]; then
        /bin/rm -f "$agentvm_err_file"
    fi
    return "$_status"
}

# agentvm_last_error [status]  ->  the message of the last failed call, for an alert.
# agent-vm writes "Error: <what failed and the fix>" to stderr, sometimes followed by more lines
# (a guest program's output, say). The message is everything from that line on, less the
# "Error: " prefix. Without such a line - a crash, say - it is every line that is not a progress
# event (a JSON line, from long commands). The message is forgotten once read.
agentvm_last_error() {
    local _message
    _message="$(/usr/bin/awk '
        found           { print; next }
        /^Error: /      { found = 1; sub(/^Error: /, ""); print; next }
        !/^\{/          { other = other $0 "\n" }
        END             { if (!found) printf "%s", other }' "$agentvm_err_file" 2>/dev/null)"
    /bin/rm -f "$agentvm_err_file"
    if [ -z "$_message" ]; then
        _message="agent-vm failed (status ${1:-unknown}) and gave no reason."
    fi
    printf '%s\n' "$_message"
}

# _agentvm_refuse <status> <message>  ->  leaves the message for agentvm_last_error, returns status.
# For arguments refused before agent-vm runs, so every failure is read the same way.
_agentvm_refuse() {
    printf 'Error: %s\n' "$2" > "$agentvm_err_file"
    return "$1"
}

# agentvm_valid_name <name>  ->  0 when agent-vm accepts it as an image or box name.
# agent-vm's own rule (ImageStore.isValidName): letters of either case, digits, ".", "_" and "-",
# starting with a letter or digit, at most 63 characters (a box's name has to be shorter still
# in most stores: agentvm_max_box_name_length). Checked here as well because a name is an argv
# element: one that starts with "-" would be read as an option. Case is kept as given, and
# agent-vm matches names with their case, but refuses a new name that another one has in other
# case: the Mac's disk would keep both in one folder.
# The letters are spelled out because a bracket RANGE follows the locale's collation order: in
# en_US.UTF-8, [a-z] also matches "B" through "Z".
agentvm_valid_name() {
    case "$1" in
        [ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789]*) ;;
        *) return 1 ;;
    esac
    case "$1" in
        *[!ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-]*) return 1 ;;
    esac
    [ "${#1}" -le 63 ]
}

# _agentvm_need_name <image|box> <name>  ->  0, or 2 with the reason left for agentvm_last_error.
_agentvm_need_name() {
    agentvm_valid_name "$2" && return 0
    _agentvm_refuse 2 "\"$2\" is not a valid $1 name: agent-vm accepts letters, digits, \".\", \"_\" and \"-\", starting with a letter or digit, at most 63 characters."
}

# agentvm_version_at_least <have> <want>  ->  0 when have >= want, compared as dotted numbers.
# Anything that is not digits and dots is not at least anything.
agentvm_version_at_least() {
    case "$1" in ''|*[!0123456789.]*|.*|*.|*..*) return 1 ;; esac
    case "$2" in ''|*[!0123456789.]*|.*|*.|*..*) return 1 ;; esac
    local _have="$1." _want="$2."
    local _h _w
    while [ -n "$_have" ] || [ -n "$_want" ]; do
        _h="${_have%%.*}"
        _w="${_want%%.*}"
        _have="${_have#*.}"
        _want="${_want#*.}"
        [ -n "$_h" ] || _h=0
        [ -n "$_w" ] || _w=0
        if [ "$_h" -gt "$_w" ]; then
            return 0
        fi
        if [ "$_h" -lt "$_w" ]; then
            return 1
        fi
    done
    return 0
}

# agentvm_bin_reason <path> <origin>  ->  why that agent-vm cannot be run, or nothing.
# -f as well as -x, because -x is also true of a directory.
agentvm_bin_reason() {
    local _shown="$(agentvm_display_path "$1")"
    case "$2" in
        developer)
            case "$1" in
                /*) ;;
                *)  printf 'The developer agent-vm in Settings is "%s", which is not an absolute path. Fix it, or clear it to use the installed agent-vm.\n' "$1"
                    return 0 ;;
            esac
            if [ ! -f "$1" ] || [ ! -x "$1" ]; then
                printf 'The developer agent-vm in Settings is %s, which is not an executable file. Build agent-vm there, or clear the setting to use the installed agent-vm.\n' "$_shown"
            fi ;;
        test)
            if [ ! -f "$1" ] || [ ! -x "$1" ]; then
                printf 'AGENTVM_APP_AGENT_VM is %s, which is not an executable file.\n' "$1"
            fi ;;
        *)
            if [ ! -f "$1" ] || [ ! -x "$1" ]; then
                printf 'agent-vm is not installed: there is nothing at %s.\n' "$_shown"
            fi ;;
    esac
}

# agentvm_version_reason <path> <origin> <output of --version> <its status>
#   ->  why that agent-vm is unusable, or nothing.
agentvm_version_reason() {
    local _shown="$(agentvm_display_path "$1")"
    # One line: the reason goes into a row of the window, and a crashing binary can print several.
    local _output="$(printf '%s' "$3" | /usr/bin/tr '\n' ' ')"
    local _fix=""
    if [ "$2" = "developer" ]; then
        _fix=" Rebuild it, or clear the developer agent-vm in Settings to use the installed one."
    fi
    if [ "$4" != "0" ]; then
        printf '%s did not report its version (status %s: %s).%s\n' "$_shown" "$4" "${_output:-no output}" "$_fix"
        return 0
    fi
    case "$3" in
        ''|*[!0123456789.]*)
            printf '%s did not report a version: "%s".%s\n' "$_shown" "$_output" "$_fix"
            return 0 ;;
    esac
    agentvm_version_at_least "$3" "$AGENTVM_MIN_VERSION"
    local _new_enough=$?
    if [ "$_new_enough" -ne 0 ]; then
        printf 'AgentVM needs agent-vm %s or newer; the one at %s is %s.%s\n' "$AGENTVM_MIN_VERSION" "$_shown" "$3" "$_fix"
    fi
}

# agentvm_available  ->  0 with agent-vm's version on stdout when it can be used; otherwise one
# line saying why, meant for the window, and a status saying what would fix it:
#   agentvm_not_installed (2)  nothing at ~/.local/bin/agent-vm: the install flow fixes it;
#   agentvm_too_old (3)        the installed one is older than AGENTVM_MIN_VERSION, or does not
#                              run: installing the newest fixes it;
#   1                          a developer override or the test seam is broken: installing
#                              would not help, the setting has to change.
# Called before anything else runs agent-vm.
agentvm_available() {
    local _bin="$(agentvm_bin)"
    local _origin="$(agentvm_origin)"
    local _reason="$(agentvm_bin_reason "$_bin" "$_origin")"
    if [ -n "$_reason" ]; then
        printf '%s\n' "$_reason"
        [ "$_origin" = "installed" ] && return "$agentvm_not_installed"
        return 1
    fi
    local _version
    _version="$(agentvm_run --version 2>&1)"
    local _status=$?
    _reason="$(agentvm_version_reason "$_bin" "$_origin" "$_version" "$_status")"
    if [ -n "$_reason" ]; then
        printf '%s\n' "$_reason"
        [ "$_origin" = "installed" ] && return "$agentvm_too_old"
        return 1
    fi
    printf '%s\n' "$_version"
    return 0
}

# -- Reads ---------------------------------------------------------------------------------------
# Each runs agent-vm once and fails like agentvm_json: agent-vm's status, and its message waiting
# for agentvm_last_error. The *_rows filters read JSON on stdin, so a handler that needs several
# views of one answer (the boxes and the images of one `status`) runs agent-vm once, and the
# tests run the filters on the fixtures directly.

# agentvm_doctor  ->  one row per check: name, status (ok, info, warning, failure), detail.
agentvm_doctor() {
    local _json
    _json="$(agentvm_json doctor)"
    local _status=$?
    if [ "$_status" -ne 0 ]; then
        return "$_status"
    fi
    printf '%s\n' "$_json" | agentvm_doctor_rows
}

# agentvm_doctor_rows  <  doctor JSON  ->  the rows agentvm_doctor documents.
agentvm_doctor_rows() {
    /usr/bin/jq -r "$agentvm_jq_defs"' .checks[] | [.name, .status, .detail] | row'
}

# agentvm_status  ->  `agent-vm status --json` as it is, for the *_rows filters below.
# It measures no disk and changes nothing (unlike `box list`, it deletes no stopped disposable
# box), so it is safe to poll; a box whose supervisor does not answer holds it up for about 7
# seconds (2 s for the socket, 5 s for the answer), so a button's handler never waits on it.
agentvm_status() {
    agentvm_json status
}

# agentvm_status_checked  ->  `agent-vm status --check-updates --json`: the same answer, after
# agent-vm asked Apple for the newest macOS (it needs the internet, and takes a few seconds) and
# kept what it learned in the store, so that this and every later `status` names the images that
# are behind. Nothing is installed. A lookup that failed is `newestMacOSError` in the answer, not
# a failure of the call.
agentvm_status_checked() {
    agentvm_json status --check-updates
}

# agentvm_status_box_rows  <  status JSON  ->  one row per box:
#    1 name        2 state (stopped, starting, running, stopping, unresponsive)   3 image
#    4 netMode (allowlist, off, open; a box made before network rules is open)
#    5 ruleCount   6 pid (the supervisor's)   7 ownerPid   8 project   9 projectReadOnly
#   10 activeExecs (programs running in it now)   11 startedAt   12 supervisorVersion
#   13 disposable (true or false)   14 statusError   15 cpus   16 memoryGB   17 path
#   18 needs (kinds, comma-joined: recreate, when its image is no longer what the box was made
#      from; agent-vm says nothing for a box made before it recorded what it compares)
#   19 macOSVersion   20 macOSBuild (what the box was made with; "-" for a Linux box)
#   21 createdAt
#   22 why it needs recreating: guest-update (the image's guest daemon was replaced),
#      image-updated (the system or the tools in it were updated) or image-rebuilt (another image
#      was built under the name)
#   23 guest (macos or linux)   24 system (agent-vm's words for what the box runs)
#   25 the system in short ("macOS 27.0.1", "Debian 13"), as agentvm_jq_guest_defs forms it
#   26 screen: true for a Linux box that has one (its image's recipes gave it a desktop), "-"
#      for any other. A macOS box has none recorded, and always has a screen. The box's own,
#      copied from its image when it was made or recreated: a box made before its image got a
#      desktop has none until it is recreated.
#   27 sudo, a Linux box's (`box sudo`, since agent-vm 0.10.0): on (its own rule, until the box
#      stops), kept (its own rule, across restarts), image (no rule of its own, and its image was
#      built with Recipes/linux-sudo), off; "-" for a macOS box. A stopped box's rule for one run
#      reads off: its next start takes it away.
#   28 hadRoot: true once `box sudo on` was used on the box, until it is recreated; "-" otherwise.
# The running fields (6-12) are "-" for a stopped box.
agentvm_status_box_rows() {
    /usr/bin/jq -r "$agentvm_jq_defs$agentvm_jq_guest_defs$agentvm_jq_box_defs"' .boxes[] | box_cells | row'
}

# The 28 cells of a box, as agentvm_status_box_rows documents them: `status` gives each box's
# entry, and `box info` the same entry with its sizes. The guest is said beside the box's record
# for every box, and inside it for a Linux box only. agent-vm writes screen as true or not at all.
agentvm_jq_box_defs='
def box_cells: [
    .box.name, .state, .box.image,
    (.box.network.mode // "open"), (.box.network.allow // [] | length),
    .pid, .ownerPid, .project, .projectReadOnly, .activeExecs, .startedAt, .supervisorVersion,
    (.box.disposable // false), .statusError,
    .box.cpuCount, (if .box.memoryBytes == null then null else .box.memoryBytes / 1073741824 | floor end),
    .path,
    (.needs // [] | map(.kind) | if length == 0 then null else join(",") end),
    .box.macOSVersion, .box.macOSBuild, .box.createdAt,
    ([.needs // [] | .[] | select(.kind == "recreate") | .reason][0]) ]
    + guest_cells(.guest // .box.guest; .system; .box.macOSVersion; .box.linux)
    + [if .box.screen == true then true else null end]
    + [(if .sudo == null then null
        elif .sudo.on == true then (if .sudo.keep == true then "kept" else "on" end)
        elif .sudo.image == true then "image"
        else "off" end),
       (if .sudo.hadRoot == true then true else null end)];'

# agentvm_box_info <name>  ->  `agent-vm box info <name> --json`: the box's status entry and what
# its disk takes, which agent-vm measures (about 0.1 s), so it is read for the selected box only
# and never in the poll loop. A running box's entry comes from its supervisor, so a box that does
# not answer holds this up for as long as it holds up `status`.
agentvm_box_info() {
    _agentvm_need_name box "$1" || return $?
    agentvm_json box info "$1"
}

# agentvm_box_info_row  <  box info JSON  ->  one row: fields 1-28 as agentvm_status_box_rows,
# then 29 bytes (the space the box takes)   30 unsharedBytes (what deleting it frees).
agentvm_box_info_row() {
    /usr/bin/jq -r "$agentvm_jq_defs$agentvm_jq_guest_defs$agentvm_jq_box_defs"' box_cells + [.diskUsage.bytes, .diskUsage.unsharedBytes] | row'
}

# agentvm_box_status <name>  ->  `agent-vm box status <name> --json`: the box's status entry, as
# `box info` has it without the sizes, so no disk is measured. For a running box it is asked of
# its supervisor, which (since agent-vm 0.8.12) adds the box's memory (agentvm_box_memory_row):
# the guest's own figures, read with a short command in the guest at most every 3 seconds however
# often it is asked, and what this Mac holds for the box. It changes nothing, so it can be polled
# for one box; a guest that does not answer holds it up for about 5 seconds (the figures then come
# without the guest's), and a supervisor that does not answer as long as it holds up `status`.
agentvm_box_status() {
    _agentvm_need_name box "$1" || return $?
    agentvm_json box status "$1"
}

# agentvm_box_memory_row  <  box status or box info JSON  ->  one row with the box's memory, in
# bytes, or nothing when the entry has none (a stopped box, or an agent-vm before 0.8.12):
#    1 configuredBytes (the box's size)   2 guestTotalBytes   3 guestAvailableBytes (what the
#      guest could still give programs)   4 guestCacheBytes (its file cache)
#    5 hostFootprintBytes (what this Mac holds for the box: the physical footprint of its
#      Virtualization process, compressed memory included)   6 sampledAt
#    7 notes: why a figure is missing, agent-vm's lines joined with "; " (a box whose supervisor
#      is older than 0.8.12 has only its size and a note until it restarts).
# A figure agent-vm could not have is "-".
agentvm_box_memory_row() {
    /usr/bin/jq -r "$agentvm_jq_defs"' select(.memory != null) | .memory
        | [.configuredBytes, .guestTotalBytes, .guestAvailableBytes, .guestCacheBytes, .hostFootprintBytes, .sampledAt,
           (.notes // [] | if length == 0 then null else join("; ") end)] | row'
}

# agentvm_box_view <name> [interactive]  ->  0 once the box's supervisor shows its screen in a
# window, or brought that window to the front. The supervisor owns the window, so the command
# returns at once and closing the window leaves the box running. "interactive" lets keys and
# clicks reach the box. agent-vm refuses a box that does not run, and a Linux box that has no
# screen (column 26 of agentvm_status_box_rows).
agentvm_box_view() {
    _agentvm_need_name box "$1" || return $?
    if [ "${2:-}" = "interactive" ]; then
        agentvm_json box view "$1" --interactive >/dev/null
        return $?
    fi
    agentvm_json box view "$1" >/dev/null
}

# agentvm_box_recreate <name> [image]  ->  0 once the stopped box is made again as a fresh clone of
# the image given (`--image`), or of its own image, as the image is now, with the same name,
# processors, memory, network rules and disposable flag. Everything written in the old box goes;
# its logs so far are kept as a deleted box's are. agent-vm refuses a box that runs, and an image
# that is gone or not ready. A clone, so it takes a moment, not a job.
agentvm_box_recreate() {
    _agentvm_need_name box "$1" || return $?
    if [ -z "${2:-}" ]; then
        agentvm_json box recreate "$1" >/dev/null
        return $?
    fi
    _agentvm_need_name image "$2" || return $?
    agentvm_json box recreate "$1" --image "$2" >/dev/null
}

# agentvm_box_rename <name> <new name>  ->  0 once the stopped box has the new name. What it holds,
# its network rules and its logs stay; the name inside the box (its host name) does not change.
# agent-vm refuses a box that runs, a temporary one, one an unfinished job was started for, and a
# name that is taken. It returns at once, so it is not a job.
agentvm_box_rename() {
    _agentvm_need_name box "$1" || return $?
    _agentvm_need_name box "$2" || return $?
    agentvm_json box rename "$1" "$2" >/dev/null
}

# agentvm_image_rename <name> <new name>  ->  0 once the image has the new name. The boxes made
# from it, running ones too, and the images built from it name it by the new name at once.
# agent-vm refuses while the image or one built from it is being built, updated or copied, while
# an unfinished job names it, and a name that is taken. Not a job either.
agentvm_image_rename() {
    _agentvm_need_name image "$1" || return $?
    _agentvm_need_name image "$2" || return $?
    agentvm_json image rename "$1" "$2" >/dev/null
}

# agentvm_box_delete <name>  ->  0 once the box and its disk are gone, with one row on stdout that
# says what became of its logs: the folder agent-vm moved them to, and why some or all of them
# could not be kept ("-" for each that does not apply). agent-vm holds the logs of a deleted box
# in the store for some days (agentvm_status_kept_logs_row); a box that logged nothing leaves
# none, and one whose logs cannot be moved is deleted all the same. agent-vm refuses a box that
# runs. The image it was made from is not touched.
agentvm_box_delete() {
    _agentvm_need_name box "$1" || return $?
    local _json
    _json="$(agentvm_json box delete "$1")"
    local _status=$?
    [ "$_status" -eq 0 ] || return "$_status"
    printf '%s\n' "$_json" | /usr/bin/jq -r "$agentvm_jq_defs"' [.keptLogs, .logsProblem] | map(if type == "string" then . else null end) | row' 2>/dev/null
    return 0
}

# agentvm_box_sudo <name> <on|keep|off>  ->  0 once the Linux box's user has sudo without a
# password (on: until the box stops; keep: across restarts too) or no longer has it (off).
# agent-vm writes the rule into a running box only, so it refuses `on` for a box that does not
# run, and any of them for a macOS box. Off takes the rule away at once from a running box; a
# stopped box's goes at its next start. The box's record keeps that it had root until it is
# recreated. About a second, unless the box stops answering, so not a job.
agentvm_box_sudo() {
    _agentvm_need_name box "$1" || return $?
    case "$2" in
        on)   agentvm_json box sudo "$1" on >/dev/null ;;
        keep) agentvm_json box sudo "$1" on --keep >/dev/null ;;
        off)  agentvm_json box sudo "$1" off >/dev/null ;;
        *)    _agentvm_refuse 2 "\"$2\" is not a way to turn sudo: on, keep or off." ;;
    esac
}

# -- A box's network -----------------------------------------------------------------------------

# agentvm_box_packs  ->  `agent-vm box packs --json`: the host packs this agent-vm knows (its own,
# and any in the store's Packs/), for agentvm_packs_rows.
agentvm_box_packs() {
    agentvm_json box packs
}

# agentvm_packs_rows  <  box packs JSON  ->  one row per pack: name, description.
agentvm_packs_rows() {
    /usr/bin/jq -r "$agentvm_jq_defs"' .[] | [.name, .description] | row'
}

# agentvm_box_rules <name>  ->  `agent-vm box network <name> --json` with no change asked for:
# the box's mode and rules as they are now, for agentvm_rules_lines.
agentvm_box_rules() {
    _agentvm_need_name box "$1" || return $?
    agentvm_json box network "$1"
}

# agentvm_rules_lines  <  box network JSON  ->  the mode (allowlist, off or open; a box made before
# network rules is open) on the first line, then one rule per line, as agent-vm lists them.
agentvm_rules_lines() {
    /usr/bin/jq -r "$agentvm_jq_defs"' (.mode // "open"), (.allow // [] | .[] | cell)'
}

# _agentvm_need_rule <rule>  ->  0, or 2 with the reason left for agentvm_last_error. A rule is an
# argv element after --allow or --disallow, so one that is empty, starts with "-" or holds
# whitespace is refused here; agent-vm checks the rest.
_agentvm_need_rule() {
    case "$1" in
        ''|-*|*' '*|*"$(printf '\t')"*|*'
'*)
            _agentvm_refuse 2 "\"$1\" is not a network rule: a host, \"*.domain\", \"host:port\", \"pack:<name>\" or \"public\"."
            return 2 ;;
    esac
    return 0
}

# agentvm_box_network_change <name> <mode, or - to keep it> [+rule|-rule ...]  ->  0 once agent-vm
# changed the box's network in one call: --net for a new mode (agent-vm refuses it while the box
# runs: the mode decides the box's network card), --allow for each +rule, --disallow for each
# -rule. Rules apply at once, even while the box runs: its proxy rereads them.
agentvm_box_network_change() {
    _agentvm_need_name box "$1" || return $?
    local _box="$1"
    local _mode="$2"
    shift 2
    local _change
    case "$_mode" in
        -|allowlist|off|open) ;;
        *)  _agentvm_refuse 2 "\"$_mode\" is not a network mode: allowlist, off or open."
            return 2 ;;
    esac
    # Checked first, so nothing is changed when one of them is refused.
    for _change; do
        _agentvm_need_rule "${_change#?}" || return $?
        case "$_change" in
            +*|-*) ;;
            *) _agentvm_refuse 2 "\"$_change\" is not a change: +rule or -rule."
               return 2 ;;
        esac
    done
    # Each change is taken off the front and its options put on the back, once round.
    local _left=$#
    while [ "$_left" -gt 0 ]; do
        _change="$1"
        shift
        case "$_change" in
            +*) set -- "$@" --allow "${_change#+}" ;;
            -*) set -- "$@" --disallow "${_change#-}" ;;
        esac
        _left=$((_left - 1))
    done
    if [ "$_mode" != "-" ]; then
        set -- --net "$_mode" "$@"
    fi
    agentvm_json box network "$_box" "$@" >/dev/null
}

# agentvm_box_netlog <name> <last>  ->  `agent-vm box netlog <name> --last <last> --json`: the
# box's last connections, oldest first, for agentvm_netlog_rows. The whole log can hold a hundred
# thousand connections, so the window always asks for the last few hundred.
agentvm_box_netlog() {
    _agentvm_need_name box "$1" || return $?
    case "$2" in
        ''|*[!0123456789]*) _agentvm_refuse 2 "\"$2\" is not a count."
                            return 2 ;;
    esac
    agentvm_json box netlog "$1" --last "$2"
}

# agentvm_box_execlog <name> <last>  ->  `agent-vm box execlog <name> --last <last> --json`: the last
# programs `agent-vm exec` and `box shell` ran in the box, oldest first, for agentvm_execlog_rows.
agentvm_box_execlog() {
    _agentvm_need_name box "$1" || return $?
    case "$2" in
        ''|*[!0123456789]*) _agentvm_refuse 2 "\"$2\" is not a count."
                            return 2 ;;
    esac
    agentvm_json box execlog "$1" --last "$2"
}

# agentvm_execlog_rows  <  box execlog JSON  ->  one row per program, newest first:
#   1 started (this Mac's time zone: "Sep 26 11:04:39")   2 seconds it ran (whole; "-" while it runs
#   or when no end was recorded)   3 exit status ("-" likewise; 125-127 are exec's own failures)
#   4 user   5 the command, each argument quoted only when it needs it   6 hostPid (the client
#   on this Mac)   7 the permission prompts it waited on, "; "-joined   8 stoppedOnPrompt (true when
#   agent-vm stopped it at one)
# agent-vm leaves the status empty both while a program runs and when its client died without
# writing an end; the window tells them apart.
agentvm_execlog_rows() {
    /usr/bin/jq -r "$agentvm_jq_defs"' reverse | .[] | [
        (.started | fromdateiso8601? // null | if . == null then null else strflocaltime("%b %e %H:%M:%S") end),
        (if .seconds == null then null else .seconds | floor end), .status, .user,
        (.argv // [] | map(if test("^[A-Za-z0-9_@%+=:,./-]+$") then . else @sh end) | join(" ")),
        .hostPid, (.prompts // [] | if length == 0 then null else join("; ") end),
        (.stoppedOnPrompt // false) ] | row'
}

# agentvm_netlog_rows  <  box netlog JSON  ->  one row per connection: time, decision (allowed,
# denied or failed), host, port, method, why (the rule that allowed it, else agent-vm's reason).
agentvm_netlog_rows() {
    /usr/bin/jq -r "$agentvm_jq_defs"' .[] | [.time, .decision, .host, .port, .method, (.rule // .reason)] | row'
}

# -- Terminal ------------------------------------------------------------------------------------
# A handler has no terminal to hand the user, so what runs in Terminal is written to a .command
# file, which Terminal runs when it opens one. Each file has a name of its own (the handler's
# pid) and deletes itself as it starts: the shell reading it keeps it open, and two quick clicks
# never rewrite a file Terminal has not read yet. The file names the agent-vm and the store in use
# now, so a changed setting applies to the next one.
agentvm_terminal_dir="$agentvm_support_dir/Terminal"

# _agentvm_quote <text>  ->  the text as one single-quoted shell word.
_agentvm_quote() {
    printf "'%s'\n" "$(printf '%s' "$1" | /usr/bin/sed "s/'/'\\\\''/g")"
}

# _agentvm_command_file <box> <what> <command line>  ->  the path of a new .command file that
# runs the command line (already quoted) against the store agentvm_run uses: the app's setting,
# else the app's own AGENT_VM_HOME, else none. "None" is written out as an unset, because Terminal
# runs the file from the user's login shell, whose profile may export an AGENT_VM_HOME the app
# never saw: the box would then be looked for in another store.
_agentvm_command_file() {
    /bin/mkdir -p "$agentvm_terminal_dir"
    local _status=$?
    if [ "$_status" -ne 0 ]; then
        _agentvm_refuse 1 "Could not make the folder $agentvm_terminal_dir."
        return 1
    fi
    local _file="$agentvm_terminal_dir/$1-$2-$$.command"
    local _home="$(agentvm_setting agentVMHome)"
    [ -n "$_home" ] || _home="${AGENT_VM_HOME:-}"
    {
        printf '#!/bin/sh\n'
        printf '# Written by AgentVM for box %s. It deletes itself as it starts.\n' "$1"
        printf '/bin/rm -f "$0"\n'
        if [ -n "$_home" ]; then
            printf 'AGENT_VM_HOME=%s\nexport AGENT_VM_HOME\n' "$(_agentvm_quote "$_home")"
        else
            printf 'unset AGENT_VM_HOME\n'
        fi
        printf '%s\n' "$3"
    } > "$_file"
    _status=$?
    if [ "$_status" -eq 0 ]; then
        /bin/chmod 700 "$_file"
        _status=$?
    fi
    if [ "$_status" -ne 0 ]; then
        /bin/rm -f "$_file"
        _agentvm_refuse 1 "Could not write $_file."
        return 1
    fi
    printf '%s\n' "$_file"
}

# agentvm_shell_file <box>  ->  a .command file that opens a login shell in the running box.
agentvm_shell_file() {
    _agentvm_need_name box "$1" || return $?
    _agentvm_command_file "$1" shell "exec $(_agentvm_quote "$(agentvm_bin)") box shell $1"
}

# agentvm_avm  ->  the path to run avm as: agent-vm knows it is avm by the name it was started
# under. The installed one has its link beside it (~/.local/bin/avm); for a developer override or
# the test seam, the app keeps a link named avm to it in its own folder.
agentvm_avm() {
    local _bin="$(agentvm_bin)"
    local _installed_avm="${agentvm_installed%/*}/avm"
    if [ "$_bin" = "$agentvm_installed" ] && [ -f "$_installed_avm" ] && [ -x "$_installed_avm" ]; then
        printf '%s\n' "$_installed_avm"
        return 0
    fi
    local _link="$agentvm_support_dir/bin/avm"
    /bin/mkdir -p "$agentvm_support_dir/bin"
    local _status=$?
    if [ "$_status" -eq 0 ]; then
        /bin/ln -sfn "$_bin" "$_link"
        _status=$?
    fi
    if [ "$_status" -ne 0 ]; then
        _agentvm_refuse 1 "Could not make the link $_link to $_bin."
        return 1
    fi
    printf '%s\n' "$_link"
}

# agentvm_avm_file <box> <folder>  ->  a .command file that runs avm on the box from the folder:
# avm starts the box when it is stopped, shares the folder into it at the same path, snapshots
# it, asks what to run (an agent, or a shell), and afterwards lists what changed and asks whether to stop the box. The box goes
# in with --box: as a bare word, a box named like one of avm's subcommands (new, list, agents, to,
# help) would run that subcommand instead.
agentvm_avm_file() {
    _agentvm_need_name box "$1" || return $?
    case "$2" in
        /*) ;;
        *)  _agentvm_refuse 2 "\"$2\" is not a folder's full path."
            return 2 ;;
    esac
    if [ ! -d "$2" ]; then
        _agentvm_refuse 2 "There is no folder at $2."
        return 2
    fi
    local _avm
    _avm="$(agentvm_avm)"
    local _status=$?
    if [ "$_status" -ne 0 ]; then
        return "$_status"
    fi
    _agentvm_command_file "$1" agent "cd $(_agentvm_quote "$2") && exec $(_agentvm_quote "$_avm") --box $1"
}

# agentvm_status_image_rows  <  status JSON  ->  one row per image:
#    1 name   2 state (installing, installed, provisioning, ready, failed)   3 failure
#    4 macOS (its version)   5 macOSBuild (both "-" for a Linux image)   6 basedOn (the image it
#    was built from; "-" for one built from a restore file or a Linux cloud image)
#    7 recipe (the recipe's description)   8 needs (kinds, comma-joined: guest-update,
#    full-disk-access, rebuild)   9 guestVersion   10 createdAt   11 path
#   12 guest (macos or linux)   13 system (agent-vm's words for what the image runs)
#   14 the system in short ("macOS 27.0.1", "Debian 13"), as agentvm_jq_guest_defs forms it
#   15 screen: true for a Linux image that has one (a recipe gave it a desktop, and the images
#      made from it have it too), "-" for any other. A macOS image has none recorded, and always
#      has a screen.
agentvm_status_image_rows() {
    /usr/bin/jq -r "$agentvm_jq_defs$agentvm_jq_guest_defs$agentvm_jq_image_defs"' .images[] | image_cells | row'
}

# The first fifteen cells of an image, as agentvm_status_image_rows documents them: `status`
# gives each image's record, and `image info` the same record with its sizes. agent-vm writes
# screen as true or not at all.
agentvm_jq_image_defs='
def image_cells: [
    .name, .state, .failure, .macOSVersion, .macOSBuild, .derivedFrom.image,
    .recipe.description,
    (.needs // [] | map(.kind) | if length == 0 then null else join(",") end),
    .guestVersion, .createdAt, .path ]
    + guest_cells(.guest; .system; .macOSVersion; .linux)
    + [if .screen == true then true else null end];'

# agentvm_status_update_rows  <  status JSON  ->  one row per image, with what an update of it
# would find and what the last one did:
#    1 name   2 revision (how often an update changed its disk; "-" for never)   3 updatedAt
#    4 when an update of the image last looked for a newer system (macOSCheckedAt: it asked
#      Apple; for a Linux image systemCheckedAt: it asked the distribution's package servers)
#    5 toolsCheckedAt (when one last ran its recipes' update steps)
#    6 the newer macOS it can take, by what `status --check-updates` last learned ("-" when it
#      is not behind, or nothing was learned)   7 that macOS's build   8 when that was learned
#    9 the recipes it keeps (names, comma-joined, in the order they ran; "-" for an image built
#      before agent-vm listed them, whose tools an update cannot refresh)
#   10 updating (true while an agent-vm command changes the image: an update or a setup, started
#      as a job or not)
#   11 what its guest daemon lacks (features, comma-joined; "-" when nothing)
#   12 guest (macos or linux)
agentvm_status_update_rows() {
    /usr/bin/jq -r "$agentvm_jq_defs"' .images[] | [
        .name, .revision, .updatedAt, (.macOSCheckedAt // .systemCheckedAt), .toolsCheckedAt,
        .macOSUpdate.version, .macOSUpdate.build, .macOSUpdate.checkedAt,
        ([.recipes // [] | .[] | select(.folder != null) | .name // .folder] | if length == 0 then null else join(",") end),
        (.updating // false),
        ([.needs // [] | .[] | select(.kind == "guest-update") | .missing // [] | .[]]
            | if length == 0 then null else join(",") end),
        (.guest // "macos") ] | row'
}

# agentvm_status_input_rows  <  status JSON  ->  one row per input file of the recipes an image
# keeps, each input name once, in the order the recipes ran:
#    1 image   2 the input's name (what `image update --input <name>=<path>` names)
#    3 the recipe that takes a new file for it: the last kept one whose record has the input (an
#      image made before agent-vm 0.7.56 may keep a recipe twice, and agent-vm gives the file to
#      the last)   4 the file it was built with ("Xcode_27.xip")   5 where that file was ("-" when
#      the record does not say)   6 that recipe's place in the image's list (column 2 of
#      agentvm_status_recipe_rows)
# A name that is not letters, digits and "_" is left out: it becomes part of an argument.
agentvm_status_input_rows() {
    /usr/bin/jq -r "$agentvm_jq_defs"' .images[] | .name as $image
        | [(.recipes // []) | map(select(.folder != null)) | to_entries[] | (.key + 1) as $at
            | .value | (.name // .folder) as $recipe
            | (.inputs // [])[] | select((.name | type) == "string" and (.name | test("^[A-Za-z_][A-Za-z0-9_]*$")))
            | {input: .name, recipe: $recipe, file, path, at: $at}]
        | reduce .[] as $e ({order: [], last: {}};
            (if .last[$e.input] == null then .order += [$e.input] else . end) | .last[$e.input] = $e)
        | .last as $last | .order[] | $last[.] | [$image, .input, .recipe, .file, .path, .at] | row'
}

# agentvm_status_recipe_rows  <  status JSON  ->  one row per recipe an image keeps, in the order
# they ran (the recipes of column 9 of agentvm_status_update_rows):
#    1 image   2 its place in that list, from 1   3 its name (its folder's when the record has
#    none)   4 its description   5 the inputs it was built with (names, comma-joined, as
#    agentvm_status_input_rows takes them; "-" for none)
# A recipe kept twice has a row each time.
agentvm_status_recipe_rows() {
    /usr/bin/jq -r "$agentvm_jq_defs"' .images[] | .name as $image
        | (.recipes // []) | map(select(.folder != null)) | to_entries[]
        | [$image, .key + 1, (.value.name // .value.folder), .value.description,
            ([(.value.inputs // [])[] | .name | strings | select(test("^[A-Za-z_][A-Za-z0-9_]*$"))]
                | if length == 0 then null else join(",") end)] | row'
}

# agentvm_status_rebuild_rows  <  status JSON  ->  one row per image whose base changed since it
# was made from it (agent-vm 0.7.59, a `rebuild` need):
#    1 image   2 reason: base-rebuilt (the base was built again, or made again under its name) or
#      base-recipes-changed (other recipes, another input file or other parameter values than
#      when the image was made from it); "-" when agent-vm gives none   3 the base image
# `image rebuild <image>` makes the image again from that base. An image made before 0.7.59 has
# nothing recorded to compare, and no row.
agentvm_status_rebuild_rows() {
    /usr/bin/jq -r "$agentvm_jq_defs"' .images[] | .name as $image
        | [(.needs // [])[] | select(.kind == "rebuild")] | first // empty
        | [$image, .reason, .base] | row'
}

# agentvm_status_kernel_rows  <  status JSON  ->  one row per Linux image and Linux box whose
# record says what it runs, none for macOS ones:
#    1 image or box   2 name   3 its kernel ("6.12.111+deb13-arm64-16k"; "-" when its record
#    names none)   4 the size of the kernel's memory pages, in bytes (4096, 16384)
# A record without a page size was written before agent-vm kept one (0.7.30), when every image
# ran its cloud image's kernel: 4096, as agent-vm itself reads it.
# One whose record has no Linux system at all (an image whose build has not read it yet, or
# failed before it did) has no row: nothing is known of its kernel, and agent-vm does not call
# its pages small either.
agentvm_status_kernel_rows() {
    /usr/bin/jq -r "$agentvm_jq_defs"'
        ((.images // [])[] | select((.guest // "macos") == "linux" and (.linux | type) == "object")
            | ["image", .name, .linux.kernel, (.linux.pageSize // 4096)]),
        ((.boxes // [])[] | select((.guest // .box.guest // "macos") == "linux" and (.box.linux | type) == "object")
            | ["box", .box.name, .box.linux.kernel, (.box.linux.pageSize // 4096)])
        | row'
}

# agentvm_status_newest_row  <  status JSON  ->  version, build, checkedAt, error: the newest macOS
# this Mac's virtual machines can run, as `status --check-updates` last learned it and agent-vm
# kept it; all "-" when it was never asked. The error is why the lookup of this very call failed.
agentvm_status_newest_row() {
    /usr/bin/jq -r "$agentvm_jq_defs"' [.newestMacOS.version, .newestMacOS.build, .newestMacOS.checkedAt, .newestMacOSError] | row'
}

# agentvm_image_info <name>  ->  `agent-vm image info <name> --json`: the image's record and
# what its disk takes, which agent-vm measures (0.1-0.3 s), so it is read for the selected image
# only and never in the poll loop.
agentvm_image_info() {
    _agentvm_need_name image "$1" || return $?
    agentvm_json image info "$1"
}

# agentvm_image_info_row  <  image info JSON  ->  one row: fields 1-15 as agentvm_status_image_rows,
# then
#   16 guestFeatures (comma-joined)   17 missing (the features a guest update would add,
#      comma-joined)   18 provisionSeconds (how long the build took, whole seconds)
#   19 fullDiskAccess (granted, not-granted, or "-" when it was never checked, and for a Linux
#      image, which has none to grant)   20 its checkedAt
#   21 commandLineTools   22 cpus   23 memoryGB   24 bytes (the space the image takes)
#   25 unsharedBytes (what deleting it frees)   26 addedBytes (what it added over the image it
#      was built from)
#   27 the Linux release it was first built from ("debian-13"; "-" for a macOS image, and for a
#      cloud image file of the user's own)   28 that cloud image's build, when the distribution
#      names one   29 its file's name
agentvm_image_info_row() {
    /usr/bin/jq -r "$agentvm_jq_defs$agentvm_jq_guest_defs$agentvm_jq_image_defs"' image_cells + [
        (.guestFeatures // [] | if length == 0 then null else join(",") end),
        ([.needs // [] | .[] | select(.kind == "guest-update") | .missing // [] | .[]]
            | if length == 0 then null else join(",") end),
        (if .provisionSeconds == null then null else .provisionSeconds | floor end),
        (if .fullDiskAccess == null then null elif .fullDiskAccess.granted then "granted" else "not-granted" end),
        .fullDiskAccess.checkedAt, .commandLineTools,
        .cpuCount, (if .memoryBytes == null then null else .memoryBytes / 1073741824 | floor end),
        .diskUsage.bytes, .diskUsage.unsharedBytes, .addedOverBase.bytes,
        .base.release, .base.build, .base.file ] | row'
}

# agentvm_image_delete <name>  ->  0 when agent-vm deleted the image and its disk. agent-vm
# refuses while another agent-vm process uses it (a build, an update, a box being made from it).
# Boxes and images made from it keep working: they are clones.
agentvm_image_delete() {
    _agentvm_need_name image "$1" || return $?
    agentvm_json image delete "$1" >/dev/null
}

# agentvm_status_vm_row  <  status JSON  ->  count, limit, linuxBoxes, linuxImages: the virtual
# machines running on this Mac (any application's, image builds included), how many macOS guests
# can run at once, and how many of the count are this store's running Linux boxes and its Linux
# images being built or updated: the limit concerns neither, so the macOS guests are the count
# less both. Each is 0 when agent-vm does not say. count is "-" when agent-vm could not list
# processes.
agentvm_status_vm_row() {
    /usr/bin/jq -r "$agentvm_jq_defs"' [.runningVMs.count, .runningVMs.limit,
        (.runningVMs.linuxBoxes // 0), (.runningVMs.linuxImages // 0)] | row'
}

# agentvm_status_kept_logs_row  <  status JSON  ->  count, bytes, holdDays, directory: the logs of
# deleted boxes that agent-vm keeps in the store (how many boxes' logs, and what they take), for
# how many days it keeps a box's logs once the box is deleted or recreated (0: it keeps none),
# and the folder they are in, one folder per box under it. count and bytes are 0, and the other
# two "-", when agent-vm does not say.
agentvm_status_kept_logs_row() {
    /usr/bin/jq -r "$agentvm_jq_defs"' [(.keptLogs.count // 0), (.keptLogs.bytes // 0), .keptLogs.holdDays, .keptLogs.directory] | row'
}

# agentvm_store_logs_remove_all  ->  0 once agent-vm removed the logs of every deleted box it
# kept, with how many boxes' logs that was on stdout. What those boxes ran and contacted is then
# gone from this Mac. The logs of boxes that exist are not touched.
agentvm_store_logs_remove_all() {
    local _json
    _json="$(agentvm_json store logs --remove-older-than 0)"
    local _status=$?
    [ "$_status" -eq 0 ] || return "$_status"
    printf '%s\n' "$_json" | /usr/bin/jq -r '(.removed // []) | length' 2>/dev/null
    return 0
}

# agentvm_store_hold_days <days>  ->  0 once the store keeps the logs of a deleted box for that
# many days from now on; 0 days: it keeps none, and a deleted box leaves no logs. A shorter time
# is not harmless: agent-vm removes the logs older than it the next time it tidies the store
# (`box gc`, which `box list`, `box start` and `doctor` run). The number is an argument: digits
# only, four at most.
agentvm_store_hold_days() {
    case "$1" in
        ''|*[!0123456789]*|?????*)
            _agentvm_refuse 2 "\"$1\" is not a number of days."
            return 2 ;;
    esac
    agentvm_json store logs --hold-days "$1" >/dev/null
}

# -- Sessions ------------------------------------------------------------------------------------
# A session is a snapshot of a project taken before an agent works on it, kept for undo until it
# is discarded. Its snapshot is a copy-on-write clone: it costs nothing until the project's copy
# changes or goes, and then the old data stays with the snapshot, often with several snapshots at
# once. agent-vm measures that as a holder table (`session usage`): for each set of sessions, the
# bytes held by exactly those sessions and not by the project. What discarding a selection frees
# is the sum of the entries whose sessions are all selected (agentvm_held_freed), so a selection
# needs no agent-vm call. The figures count what is freed once macOS has removed its local Time
# Machine snapshots. `status` reads the last measurement and measures nothing.

# agentvm_status_sessions_row  <  status JSON  ->  active, ended, undone, discarded, unmeasured,
# measuredAt, bytes, freedIfAllDiscardedBytes, discardAfterDays: how many sessions are in each
# state, how many the last measurement does not have (started since), and from it when it was
# taken, the sessions' size on disk as du counts it and what discarding every ended and undone
# one frees; and after how many days the store discards ended sessions on their own (0: never).
# The counts are 0, and the measurement's three cells "-", when agent-vm does not say (never
# measured, or no `sessions` at all).
agentvm_status_sessions_row() {
    /usr/bin/jq -r "$agentvm_jq_defs"' [(.sessions.active // 0), (.sessions.ended // 0), (.sessions.undone // 0),
        (.sessions.discarded // 0), (.sessions.unmeasured // 0), .sessions.measuredAt, .sessions.bytes,
        .sessions.freedIfAllDiscardedBytes, (.sessions.discardAfterDays // 0)] | row'
}

# agentvm_status_restore_row  <  status JSON  ->  count, bytes, partialBytes, directory: the macOS
# restore images kept for new images (what removing them frees), the space of an interrupted
# download, and their folder. 0, 0, 0 and "-" when agent-vm does not say.
agentvm_status_restore_row() {
    /usr/bin/jq -r "$agentvm_jq_defs"' [(.restoreImages.count // 0), (.restoreImages.bytes // 0),
        (.restoreImages.partialBytes // 0), .restoreImages.directory] | row'
}

# agentvm_session_list  ->  `session list --json`: every session, discarded ones too, with the
# figures of the last measurement (`usage`). Reads the records only.
agentvm_session_list() {
    agentvm_json session list
}

# agentvm_session_rows  <  session list JSON  ->  one row per session that is not discarded, oldest
# first: id, project, state, startedAt (epoch seconds), endedAt, undoneAt (ISO 8601 or "-"),
# scope ("git" for a snapshot of the git folders only, else "-"), bytes, ownBytes (from the last
# measurement, "-" when it does not have the session), measuredAt.
agentvm_session_rows() {
    /usr/bin/jq -r "$agentvm_jq_defs"' .[] | select(.state != "discarded")
        | [.id, .project, .state, .startSeconds, .endedAt, .undoneAt,
           (if .scope == "gitFolders" then "git" else null end),
           .usage.bytes, .usage.ownBytes, .usage.measuredAt] | row'
}

# agentvm_session_discarded_rows  <  session list JSON  ->  one row per discarded session (whose
# record stays): project, startSeconds, endedAt, undoneAt.
agentvm_session_discarded_rows() {
    /usr/bin/jq -r "$agentvm_jq_defs"' .[] | select(.state == "discarded") | [.project, .startSeconds, .endedAt, .undoneAt] | row'
}

# agentvm_session_usage  ->  `session usage --json`: measures every session that is not discarded
# (about a second per 100,000 files in the snapshots, longer on a Mac with local Time Machine
# snapshots), keeps the result in the store, and prints it.
agentvm_session_usage() {
    agentvm_json session usage
}

# agentvm_usage_held_rows  <  session usage JSON  ->  the holder table, one row per entry: bytes,
# then the ids of the sessions that hold them, separated by spaces.
agentvm_usage_held_rows() {
    /usr/bin/jq -r "$agentvm_jq_defs"' .held[]? | [.bytes, (.sessions | join(" "))] | row'
}

# agentvm_usage_project_rows  <  session usage JSON  ->  one row per project, what can be freed
# first: project, how many ended and undone sessions it has, how many active ones, and what
# discarding all the ended and undone ones frees.
agentvm_usage_project_rows() {
    /usr/bin/jq -r "$agentvm_jq_defs"' .projects[]? | [.project, (.sessions | length), .active, .freedBytes] | row'
}

# agentvm_held_freed <ids>  <  held rows  ->  the bytes discarding the sessions named (separated
# by spaces) frees: the sum of the entries whose sessions are all named. No agent-vm runs.
agentvm_held_freed() {
    /usr/bin/awk -F'\t' -v chosen="$1" '
        BEGIN { count = split(chosen, ids, " "); for (i = 1; i <= count; i++) picked[ids[i]] = 1 }
        {
            holders = split($2, held, " ")
            all = holders > 0
            for (i = 1; i <= holders; i++) if (!(held[i] in picked)) { all = 0; break }
            if (all) total += $1
        }
        END { printf "%.0f\n", total }'
}

# agentvm_held_shared <id>  <  held rows  ->  bytes, others: what the session holds together with
# other sessions (the entries with it and at least one more), and how many other sessions those
# are. "0 0" when it holds nothing with another.
agentvm_held_shared() {
    /usr/bin/awk -F'\t' -v id="$1" '
        {
            holders = split($2, held, " ")
            if (holders < 2) next
            mine = 0
            for (i = 1; i <= holders; i++) if (held[i] == id) mine = 1
            if (!mine) next
            total += $1
            for (i = 1; i <= holders; i++) if (held[i] != id && !(held[i] in seen)) { seen[held[i]] = 1; others++ }
        }
        END { printf "%.0f %d\n", total, others }'
}

# agentvm_valid_session_id <id>  ->  0 when it has the form of a session id: the start time
# (yyyyMMdd-HHmmss) and four hexadecimal digits, as agent-vm makes them.
agentvm_valid_session_id() {
    case "$1" in
        [0123456789][0123456789][0123456789][0123456789][0123456789][0123456789][0123456789][0123456789]-[0123456789][0123456789][0123456789][0123456789][0123456789][0123456789]-[0123456789abcdef][0123456789abcdef][0123456789abcdef][0123456789abcdef]) return 0 ;;
    esac
    return 1
}

# agentvm_session_discard <id>...  ->  0 once agent-vm discarded those sessions: their snapshots
# and what an undo kept are deleted, undo is no longer possible, and their records and reports
# stay. agent-vm checks every id before it deletes anything, so one it refuses leaves all of them
# as they were; a failure partway (a disk error, or another agent-vm discarding one of them
# meanwhile) leaves the ones before it discarded, and the status is not 0: the caller says why and
# reads the sessions again. Prints how many were discarded. Ids are arguments: each is checked
# to be one.
agentvm_session_discard() {
    [ "$#" -gt 0 ] || { _agentvm_refuse 2 "No session to discard."; return 2; }
    local _id
    for _id in "$@"; do
        agentvm_valid_session_id "$_id" || { _agentvm_refuse 2 "\"$_id\" is not a session id."; return 2; }
    done
    local _json
    _json="$(agentvm_json session discard "$@")"
    local _status=$?
    [ "$_status" -eq 0 ] || return "$_status"
    printf '%s\n' "$_json" | /usr/bin/jq -r 'if type == "array" then length else 1 end' 2>/dev/null
    return 0
}

# agentvm_session_discard_older <days>  ->  0 once agent-vm discarded every ended and undone
# session that ended that many days ago or earlier (never an active one). Prints how many.
agentvm_session_discard_older() {
    case "$1" in
        ''|*[!0123456789]*|?????*)
            _agentvm_refuse 2 "\"$1\" is not a number of days."
            return 2 ;;
    esac
    local _json
    _json="$(agentvm_json session discard --older-than "$1")"
    local _status=$?
    [ "$_status" -eq 0 ] || return "$_status"
    printf '%s\n' "$_json" | /usr/bin/jq -r 'length' 2>/dev/null
    return 0
}

# agentvm_store_discard_after <days>  ->  0 once the store discards ended and undone sessions that
# many days after they end, at the end of every session from now on (an undone one counting from
# its undo); 0: never. Nothing is discarded at this moment.
agentvm_store_discard_after() {
    case "$1" in
        ''|*[!0123456789]*|?????*)
            _agentvm_refuse 2 "\"$1\" is not a number of days."
            return 2 ;;
    esac
    # agent-vm takes at most 3650 days (SessionStore.maximumDiscardAfterDays).
    if [ "$1" -gt 3650 ]; then
        _agentvm_refuse 2 "$1 days is more than agent-vm keeps sessions for: at most 3650."
        return 2
    fi
    agentvm_json store sessions --discard-after "$1" >/dev/null
}

# agentvm_restore_remove <name>  ->  0 once agent-vm deleted that restore image from its cache,
# with any partial download of it; prints the bytes freed. agent-vm refuses while a download runs
# or a job that downloads or installs a restore image runs or waits. The name is an argument: a
# plain file name ending in .ipsw, not starting with "." or "-".
agentvm_restore_remove() {
    case "$1" in
        *.ipsw) ;;
        *) _agentvm_refuse 2 "\"$1\" is not a restore image name."; return 2 ;;
    esac
    case "$1" in
        */*|.*|-*) _agentvm_refuse 2 "\"$1\" is not a restore image name."; return 2 ;;
    esac
    local _json
    _json="$(agentvm_json image fetch-ipsw --remove "$1")"
    local _status=$?
    [ "$_status" -eq 0 ] || return "$_status"
    printf '%s\n' "$_json" | /usr/bin/jq -r '.bytes // 0' 2>/dev/null
    return 0
}

# -- Snapshot exclusions -------------------------------------------------------------------------
# A project's saved exclusions are paths, relative to the project, that its sessions leave out of
# their snapshots: build output, which is most of what old snapshots hold. What is left out is not
# protected: undo cannot restore it. `session scan` lists what could be left out, and `session
# exclusions` keeps the list in agent-vm's store, not in the project.

# agentvm_valid_project <path>  ->  0 when it can be given to agent-vm as a project folder: a full
# path, with no tab, line break or carriage return (rows are tab-separated, one per line, and
# agentvm_jq_defs turns all three into spaces). agent-vm checks that the folder exists. The path
# is passed as --project=<path>, so it is never read as an option.
agentvm_valid_project() {
    case "$1" in
        /*) ;;
        *) return 1 ;;
    esac
    local _tab="$(printf '\t')"
    local _return="$(printf '\r')"
    case "$1" in
        *"$_tab"*|*"$_return"*|*"
"*) return 1 ;;
    esac
    return 0
}

# agentvm_session_scan <project>  ->  `session scan --json` of that project folder: the folders a
# session's snapshot could leave out (build output, folders git ignores, large folders), with
# their sizes, and the project's saved exclusions. It walks the whole project, which can take
# seconds for a large one; it changes nothing.
agentvm_session_scan() {
    agentvm_valid_project "$1" || { _agentvm_refuse 2 "\"$1\" is not a project folder: give its full path."; return 2; }
    agentvm_json session scan "--project=$1"
}

# agentvm_scan_rows  <  scan JSON  ->  one row per candidate, in agent-vm's order: path, bytes,
# files, kind (build, ignored or large), suggested (true when agent-vm finds it plainly
# rebuildable), excluded (true when it is on the saved list), inside (the candidate it is in, or
# "-"), and the reasons, joined with "; ". A candidate whose path holds a control character is
# left out: agent-vm refuses to save such a path, and its row could not be read back.
agentvm_scan_rows() {
    /usr/bin/jq -r "$agentvm_jq_defs"' .candidates[]? | select((.path | type) == "string" and (.path | test("[[:cntrl:]]") | not))
        | [.path, .bytes, .files, .kind, (.suggested == true), (.excluded == true), .inside, ((.reasons // []) | join("; "))] | row'
}

# agentvm_scan_excluded  <  scan JSON  ->  the project's saved exclusions, one per line. A saved
# path need not exist, so some may be missing from the candidates.
agentvm_scan_excluded() {
    /usr/bin/jq -r '.excluded[]? | select(type == "string" and (test("[[:cntrl:]]") | not))'
}

# agentvm_scan_notes  <  scan JSON  ->  agent-vm's notes on the scan (a folder it could not read,
# say), one per line.
agentvm_scan_notes() {
    /usr/bin/jq -r '.notes[]? | tostring | gsub("[\t\n\r]"; " ")'
}

# agentvm_session_exclusions  ->  `session exclusions --json`: every project's saved list.
# Reads agent-vm's store only.
agentvm_session_exclusions() {
    agentvm_json session exclusions
}

# agentvm_exclusions_rows  <  session exclusions JSON  ->  one row per project with a saved list:
# project, how many paths, the paths joined with ", ", and when the list was changed (ISO 8601).
agentvm_exclusions_rows() {
    /usr/bin/jq -r "$agentvm_jq_defs"' .projects[]? | select((.paths // []) | length > 0)
        | [.project, (.paths | length), (.paths | join(", ")), .changedAt] | row'
}

# agentvm_session_exclusions_set <project> [<path>...]  ->  0 once agent-vm saved these paths as
# the project's list, replacing it (with none, the list is emptied); prints the list it saved,
# one per line. agent-vm saves them as it keeps them: sorted, "./" and trailing slashes dropped,
# without repeats or a path inside another listed one, so the list printed can be shorter than
# the paths given. agent-vm checks every path before it writes anything (no absolute path, no
# "." or "..", nothing in a git folder), so one it refuses leaves the list as it was; an empty
# path is refused here. The next session of the project leaves them out; sessions already taken
# are not changed. Each path is passed as --set=<path>, so one that starts with "-" is never
# read as an option.
agentvm_session_exclusions_set() {
    agentvm_valid_project "$1" || { _agentvm_refuse 2 "\"$1\" is not a project folder: give its full path."; return 2; }
    local _project="$1"
    shift
    local _json _status
    if [ "$#" -eq 0 ]; then
        _json="$(agentvm_json session exclusions "--project=$_project" --clear)"
        _status=$?
    else
        local _count=$#
        local _path
        for _path in "$@"; do
            # agent-vm's option parser reads "--set=" as a --set with no value: a usage error.
            [ -n "$_path" ] || { _agentvm_refuse 2 "An empty path cannot be left out of snapshots: give one relative to the project."; return 2; }
            set -- "$@" "--set=$_path"
        done
        shift "$_count"
        _json="$(agentvm_json session exclusions "--project=$_project" "$@")"
        _status=$?
    fi
    [ "$_status" -eq 0 ] || return "$_status"
    printf '%s\n' "$_json" | /usr/bin/jq -r '.paths[]?' 2>/dev/null
    return 0
}

# -- A session's changes -------------------------------------------------------------------------
# `session report` lists what changed in the project since the session started, each entry by its
# path relative to the project, with the flags of what runs code later on this Mac; `session undo
# --path` puts back the entries given. The Session Changes window (lib.agentvm.changes.sh) shows
# one and calls the other.
#
# A PATH WITH A CONTROL CHARACTER (a tab, a newline) cannot travel in a row, and an agent could
# name a file so to hide it from a list. Such an entry is kept, with the characters shown as "?"
# and marked not plain (the last column of its row), so that it is seen; it is never diffed or
# undone from the app, which would have to pass a path it cannot read back. So is a path with a
# character that can make it read as another: a line or paragraph separator, or a mark that turns
# the direction of the text. The flags' reasons and a symlink's target, which the agent chose,
# are shown the same way.

# jq: what a path or a text of the report shows with "?" in place of those characters (shown), and
# whether a path has none (plain).
agentvm_jq_report_defs='def unsafe: "[[:cntrl:]\u2028\u2029\u200e\u200f\u202a-\u202e\u2066-\u2069]";
def shown: if type == "string" then gsub(unsafe; "?") else . end;
def plain: type == "string" and (test(unsafe) | not);'

# agentvm_session_report <id>  ->  `session report <id> --json`: what changed in the project since
# the session started, compared with its snapshot (seconds for a large project), or, for a
# discarded session, the report saved when it ended (`saved` true). Changes nothing.
agentvm_session_report() {
    agentvm_valid_session_id "$1" || { _agentvm_refuse 2 "\"$1\" is not a session id."; return 2; }
    agentvm_json session report "$1"
}

# agentvm_report_head  <  report JSON  ->  one row: project, snapshot folder ("-" when the report
# names none), saved (true for a report read back from the session's folder), scope ("git" for a
# snapshot of the git folders only, else "-"), the counts of added, deleted, modified, type
# changed and permission changed entries, of those flagged high and medium, then of the changes in
# what the snapshot left out and of those flagged high and medium ("-" when nothing was left out),
# and what was left out, joined with ", ".
agentvm_report_head() {
    /usr/bin/jq -r "$agentvm_jq_defs$agentvm_jq_report_defs"' [.project, .snapshotPath, (.saved == true),
        (if .scope == "gitFolders" then "git" else null end),
        (.summary.added // 0), (.summary.deleted // 0), (.summary.modified // 0), (.summary.typeChanged // 0),
        (.summary.metadata // 0), (.summary.flaggedHigh // 0), (.summary.flaggedMedium // 0),
        .summary.leftOutChanged, .summary.leftOutFlaggedHigh, .summary.leftOutFlaggedMedium,
        ((.excluded // []) | map(strings | shown) | join(", "))] | row'
}

# agentvm_report_change_rows  <  report JSON  ->  one row per change, in agent-vm's order (by path):
# path, kind (added, deleted, modified, typeChanged, metadata), type (file, directory, symlink, ...),
# size, size before ("-" when there was none), the highest flag (high, medium, info, or "-"), the
# flags' reasons, highest first, joined with "; ", whether an ancestor's change covers it (true or
# false), the symlink's target now ("-" for none), how many entries a deleted folder held ("-"),
# and whether the path is plain (false when it holds a control character, or a separator or
# direction mark, shown as "?").
agentvm_report_change_rows() {
    /usr/bin/jq -r "$agentvm_jq_defs$agentvm_jq_report_defs"'
        def rank: if . == "high" then 3 elif . == "medium" then 2 elif . == "info" then 1 else 0 end;
        .changes[]? | select((.path | type) == "string")
        | ((.flags // []) | sort_by(-(.severity | rank))) as $flags
        | [(.path | shown), .kind, .type, .size, .previousSize,
           ($flags[0].severity // null), ($flags | map(.reason | shown) | join("; ")),
           (.coveredByAncestor == true), (.symlinkTarget | shown),
           .entriesInside, (.path | plain)] | row'
}

# agentvm_report_left_out_rows  <  report JSON  ->  one row per flagged change in what the snapshot
# left out (agent-vm lists only those, high first, at most 200): path, the highest flag, the
# reasons joined with "; ". None of them can be undone.
agentvm_report_left_out_rows() {
    /usr/bin/jq -r "$agentvm_jq_defs$agentvm_jq_report_defs"'
        def rank: if . == "high" then 3 elif . == "medium" then 2 elif . == "info" then 1 else 0 end;
        .leftOutChanges[]? | select((.path | type) == "string")
        | ((.flags // []) | sort_by(-(.severity | rank))) as $flags
        | [(.path | shown), ($flags[0].severity // null), ($flags | map(.reason | shown) | join("; "))] | row'
}

# agentvm_report_open_programs  <  report JSON  ->  one row per program agent-vm started for the
# project while the session was active and that has no exit status: still running, or ended
# without writing one (its client died). The box, the client's pid on this Mac ("-"), the command
# line (its arguments joined with spaces), and when it started.
agentvm_report_open_programs() {
    /usr/bin/jq -r "$agentvm_jq_defs$agentvm_jq_report_defs"' .programs[]? | select(.program.status == null)
        | [(.box | shown), .program.hostPid, ((.program.argv // []) | map(tostring) | join(" ") | shown), .program.started] | row'
}

# agentvm_session_undo <id> <path>...  ->  agent-vm's answer (JSON) once it put back those entries
# of the session's report and what is under them, as they were when the session started; the rest
# of the session stays undoable, and the session becomes undone only once nothing changed is left.
# What the agent left there is moved into the session's folder, never deleted. Every path is one
# as the report lists it, passed as --path=<path> so that one starting with "-" is never read as
# an option; an empty one, or one with a control character, is refused here, and agent-vm refuses
# a path that did not change or that the snapshot left out, before anything moves. A failure to put
# back one entry does not stop the others: the answer lists it (agentvm_undo_failed_rows) and the
# status is still 0.
agentvm_session_undo() {
    agentvm_valid_session_id "$1" || { _agentvm_refuse 2 "\"$1\" is not a session id."; return 2; }
    local _id="$1"
    shift
    [ "$#" -gt 0 ] || { _agentvm_refuse 2 "No change to undo: name the entries to put back."; return 2; }
    local _count=$#
    local _path
    for _path in "$@"; do
        [ -n "$_path" ] || { _agentvm_refuse 2 "An empty path cannot be undone: give one as the report lists it."; return 2; }
        case "$_path" in
            *[[:cntrl:]]*) _agentvm_refuse 2 "A path with a control character cannot be undone from here: use agent-vm session undo in Terminal."; return 2 ;;
        esac
        set -- "$@" "--path=$_path"
    done
    shift "$_count"
    agentvm_json session undo "$_id" "$@"
}

# agentvm_undo_head  <  undo JSON  ->  one row: the session's state after the undo (active, ended,
# or undone once nothing changed is left), how many entries were put back, how many could not be,
# how many changes remain among those named, and the folder of the session that now holds what the
# agent left in them ("-" when the answer names none).
agentvm_undo_head() {
    /usr/bin/jq -r "$agentvm_jq_defs"' [.session.state, ((.restore.restored // []) | length),
        ((.restore.failed // {}) | length), (.restore.remaining // 0),
        (if .session.replacedTree and .session.snapshotPath
         then (.session.snapshotPath | sub("/[^/]*$"; "")) + "/" + .session.replacedTree else null end)] | row'
}

# agentvm_undo_failed_rows  <  undo JSON  ->  one row per entry that could not be put back: its
# path and agent-vm's reason.
agentvm_undo_failed_rows() {
    /usr/bin/jq -r "$agentvm_jq_defs$agentvm_jq_report_defs"' (.restore.failed // {}) | to_entries[] | [(.key | shown), (.value | shown)] | row'
}


# -- Jobs ----------------------------------------------------------------------------------------
# What takes longer than a handler may wait (starting or stopping a box, building or updating an
# image, a download) runs as an agent-vm job: a detached process that outlives the handler, the
# window and the app, with its record in the store, where `status` and `job list` show it to this
# app, to Cadabra and to Terminal alike. These functions are the only place that knows how jobs
# are started and read; handlers and tests see nothing of `agent-vm job` itself.

# agentvm_valid_job_id <id>  ->  0 when it has the form of a job id (digits, the hex digits a to f
# and "-", starting with a digit, as in 20261001-094934-a1b2c3: the time and six random hex
# digits). Checked because an id is an argv element and comes back from a pasteboard or a table row.
agentvm_valid_job_id() {
    case "$1" in
        [0123456789]*) ;;
        *) return 1 ;;
    esac
    case "$1" in
        *[!0123456789abcdef-]*) return 1 ;;
    esac
    [ "${#1}" -le 40 ]
}

# _agentvm_need_job <id>  ->  0, or refuses an id agent-vm would not have given.
_agentvm_need_job() {
    agentvm_valid_job_id "$1" && return 0
    _agentvm_refuse 2 "\"$1\" is not a job id."
}

# _agentvm_job_start <after: a job id, or -> <agent-vm args...>  ->  the new job's id on stdout, and
# agent-vm's status. `job start` checks the command before the job starts, so a refusal (a
# command no job runs, a job to wait for that already failed) comes back here; what the command
# itself finds (an unknown box, no free slot) fails the job in the background.
# --json belongs before the "--": after it, everything is the job's command.
_agentvm_job_start() {
    local _after="$1"
    shift
    /bin/rm -f "$agentvm_err_file"
    local _json _status
    if [ "$_after" = "-" ]; then
        _json="$(agentvm_run job start --json -- "$@" 2>"$agentvm_err_file")"
        _status=$?
    else
        _agentvm_need_job "$_after" || return $?
        _json="$(agentvm_run job start --after "$_after" --json -- "$@" 2>"$agentvm_err_file")"
        _status=$?
    fi
    [ "$_status" -eq 0 ] || return "$_status"
    /bin/rm -f "$agentvm_err_file"
    local _id="$(printf '%s\n' "$_json" | /usr/bin/jq -r '.id // empty' 2>/dev/null)"
    if ! agentvm_valid_job_id "$_id"; then
        _agentvm_refuse 1 "agent-vm started a job and did not say which."
        return $?
    fi
    printf '%s\n' "$_id"
}

# agentvm_job_box_start <name>  ->  the id of a job that starts the box, with no owner: it runs
# until it is stopped, whether or not the app is running, as a box started in Terminal does.
# agentvm_job_box_stop <name>   ->  the id of a job that stops it.
agentvm_job_box_start() {
    _agentvm_need_name box "$1" || return $?
    _agentvm_job_start - box start "$1"
}
agentvm_job_box_stop() {
    _agentvm_need_name box "$1" || return $?
    _agentvm_job_start - box stop "$1"
}

# agentvm_image_update_flags <system: 1 or 0> <tools> <guest>  ->  the options of `image update` for
# those parts ("--system --guest"), or nothing when none is asked for. One function for the job and
# for the command line a window shows, so the two cannot differ. --system is the system's part for
# either guest: macOS for a macOS image, the distribution's packages for a Linux one (agent-vm
# refuses --macos, which means the same for a macOS image, for a Linux one).
agentvm_image_update_flags() {
    local _flags=""
    [ "${1:-}" = "1" ] && _flags="--system"
    [ "${2:-}" = "1" ] && _flags="${_flags:+$_flags }--tools"
    [ "${3:-}" = "1" ] && _flags="${_flags:+$_flags }--guest"
    printf '%s\n' "$_flags"
}

# agentvm_image_update_args <name> <system: 1 or 0> <tools> <guest> [<input>=<path> ...]
#   ->  the arguments of `image update`, one per line: the name, the options of the parts asked
# for, and `--input <input>=<path>` for each new input file. One list for the job and for the
# command line a window shows (agentvm_args_text), so the two cannot differ. 2, with the reason
# left for agentvm_last_error, when no part is asked for (agent-vm would take that for all three),
# or an input file is given without the tools update (agent-vm refuses that) or is not a name
# agent-vm takes followed by an absolute path.
agentvm_image_update_args() {
    _agentvm_need_name image "$1" || return $?
    local _flags="$(agentvm_image_update_flags "${2:-}" "${3:-}" "${4:-}")"
    if [ -z "$_flags" ]; then
        _agentvm_refuse 2 "Nothing was chosen to update in image $1."
        return 2
    fi
    local _name="$1" _tools="${3:-}"
    if [ "$#" -gt 4 ]; then
        shift 4
    else
        set --
    fi
    local _input _ok
    for _input; do
        _ok=1
        case "$_input" in
            [ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_]*=*) ;;
            *) _ok=0 ;;
        esac
        # agent-vm splits at the first "=": the path is what follows it.
        case "${_input#*=}" in
            /*) ;;
            *) _ok=0 ;;
        esac
        case "${_input%%=*}" in
            *[!ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_]*) _ok=0 ;;
        esac
        # Each argument is one line of the list.
        case "$_input" in
            *'
'*) _ok=0 ;;
        esac
        if [ "$_ok" -ne 1 ]; then
            _agentvm_refuse 2 "\"$_input\" is not an input file this app passes to image update."
            return 2
        fi
        if [ "$_tools" != "1" ]; then
            _agentvm_refuse 2 "A new file for the input ${_input%%=*} is used by the tools update, which is not chosen."
            return 2
        fi
    done
    printf '%s\n' "$_name"
    # Unquoted on purpose: the flags are this library's own words, one option each.
    printf '%s\n' $_flags
    for _input; do
        printf -- '--input\n%s\n' "$_input"
    done
}

# agentvm_job_image_update <name> <system: 1 or 0> <tools> <guest> [<input>=<path> ...]  ->  the id
# of a job that updates the ready image in place: its system (the macOS update Apple offers within
# its major version, or the package updates of a Linux image's distribution), the update steps of
# the recipes it keeps, and this agent-vm's guest daemon, each when asked for; with an input file,
# the recipe that has that input runs its steps and checks again with the new file instead (Xcode
# from a newer .xip), within the tools update. The update works on a copy and takes the image's
# place only when everything succeeded. Nothing is started when agentvm_image_update_args refuses.
agentvm_job_image_update() {
    local _args _status
    _args="$(agentvm_image_update_args "$@")"
    _status=$?
    [ "$_status" -eq 0 ] || return "$_status"
    local _line
    set --
    while IFS= read -r _line; do
        set -- "$@" "$_line"
    done <<EOF
$_args
EOF
    _agentvm_job_start - image update "$@"
}

# agentvm_job_image_rebuild <name>  ->  the id of a job that builds the image again from the image it
# was built from, under the same name: a fresh copy of that base, and the image's own recipes run
# on it again, with the parameters and input files it recorded. The new image is built beside the
# old one and takes its place only when it is ready; until then the old one stays ready, and a
# failure or a stop leaves it as it was. Boxes made from it before keep what they have.
agentvm_job_image_rebuild() {
    _agentvm_need_name image "$1" || return $?
    _agentvm_job_start - image rebuild "$1"
}

# agentvm_job_image_setup <name>  ->  the id of a job that boots the ready image and shows its screen
# in a window of agent-vm's, with System Settings on Full Disk Access, for the one-time steps only
# a person can do there. Closing that window shuts the image down and ends the job; whether the
# guest daemon has Full Disk Access is then in the image's record (its `needs` in `status`). The
# job needs a login session on this Mac and one virtual machine slot.
agentvm_job_image_setup() {
    _agentvm_need_name image "$1" || return $?
    _agentvm_job_start - image setup "$1"
}

# agentvm_job_image_view <name>  ->  the id of a job that boots the ready image and shows its screen
# in a window of agent-vm's, with nothing opened in it, for whatever a person wants to set up there
# by hand. Closing that window shuts the image down, keeps what was done, and ends the job. The
# job needs a login session on this Mac. For a macOS image, it takes one virtual machine slot,
# and agent-vm then records whether the guest daemon has Full Disk Access, as after a setup. A
# Linux image is shown only when it has a screen (column 15 of agentvm_status_image_rows); before
# it shuts down, agent-vm checks it again as its build sealed it, and marks an image that no
# longer passes failed, with a notice, and the job fails then.
agentvm_job_image_view() {
    _agentvm_need_name image "$1" || return $?
    _agentvm_job_start - image view "$1"
}

# agentvm_job_list  ->  the jobs as JSON: those that run, and those that ended in the last week.
# `status` carries those that run or wait and those that ended in the last hour, which is all a
# window that follows its jobs needs; the week is for a report of what ended while the app was
# closed.
agentvm_job_list() {
    agentvm_json job list
}

# agentvm_job_rows  <  status JSON, `job list` JSON or `job log` JSON  ->  one row per job, oldest
# first (the one job, for `job log`):
#    1 id   2 state (queued, running, done, failed, canceled, lost)
#    3 target, the first one ("box:<name>", "image:<name>" or "ipsw")
#    4 what it does, the command's first two words ("box start", "image create")
#    5 status (the exit status, once it ended)   6 createdAt   7 startedAt   8 endedAt
#    9 the last progress event's step   10 its fraction (0-1)   11 its index   12 its count
#   13 its message   14 the last notice   15 error (after it failed or was canceled)
#   16 after (the job it waits for)
#   17 linux when it builds a Linux image from nothing (`image create` with --linux), "-" for
#      any other job. The job's own command says so from the start: agent-vm lists the image,
#      with its guest, only once its cloud image is downloaded.
#   18 the job's folder in the store, where agent-vm keeps the file "log" (every event the job's
#      command wrote, a JSON object per line) beside the job's record
agentvm_job_rows() {
    /usr/bin/jq -r "$agentvm_jq_defs"' (if type == "array" then . elif has("job") then [.job] else (.jobs // []) end)[]
        | (.command // []) as $command
        | [.id, .state, (.targets // [])[0], ($command[0:2] | join(" ")), .status, .createdAt, .startedAt, .endedAt,
           .progress.step, .progress.fraction, .progress.index, .progress.count, .progress.message, .notice, .error, .after,
           (if $command[0:2] == ["image", "create"] and any($command[]; type == "string" and test("^--linux(=|$)")) then "linux" else null end),
           .path]
        | row'
}

# agentvm_job_log <id>  ->  everything agent-vm keeps of one job, as JSON: `job` (its record, as
# `job list` gives it), `events` (every progress event its command wrote, oldest first) and
# `lines` (what the command wrote that is neither an event nor its error). agent-vm fails for a
# job it no longer keeps.
agentvm_job_log() {
    _agentvm_need_job "$1" || return $?
    agentvm_json job log "$1"
}

# agentvm_job_event_rows  <  `job log` JSON  ->  one row per event, oldest first:
#   1 event (progress: a step began or moved on; log: a line of the log; notice: something the
#     user may need to act on)
#   2 step (a progress event's; names are stable, messages are not)   3 fraction (0-1)
#   4 index   5 count   6 message   7 output ("true" for a line a program in the guest printed)
#   8 expectedSeconds (how long the step took last time, when agent-vm knows)
agentvm_job_event_rows() {
    /usr/bin/jq -r "$agentvm_jq_defs"' (.events // [])[]
        | [.event, .step, .fraction, .index, .count, .message, .output, .expectedSeconds] | row'
}

# agentvm_job_lines  <  `job log` JSON  ->  the other lines the command wrote, one per line.
agentvm_job_lines() {
    /usr/bin/jq -r '(.lines // [])[] | strings | gsub("[\t\n\r]"; " ")'
}

# agentvm_job_cancel <id>  ->  0 once the job was asked to stop; it stops at its next safe point and
# ends canceled. agent-vm refuses a job that is not running or queued.
# agentvm_job_forget <id>  ->  0 once a finished job's record is gone. agent-vm refuses a running one.
agentvm_job_cancel() {
    _agentvm_need_job "$1" || return $?
    agentvm_json job cancel "$1" >/dev/null
}
agentvm_job_forget() {
    _agentvm_need_job "$1" || return $?
    agentvm_json job forget "$1" >/dev/null
}

# -- Building an image ---------------------------------------------------------------------------
# A new image starts from a ready image, from a Linux system agent-vm builds out of the
# distribution's cloud image, or from a macOS restore file agent-vm downloaded, and gets the tools
# of the recipes named, in the order given. The recipes offered are the ones that come with the
# agent-vm in use, and the Linux systems and a new image's sizes are the ones it reports.

# agentvm_version_info  ->  `agent-vm version --json`: what this agent-vm is, the Linux systems
# it builds an image of, and the sizes it gives a new image. It reads no store and asks nothing
# of the network.
agentvm_version_info() {
    agentvm_json version
}

# agentvm_max_box_name_length  <  version JSON  ->  the longest box name the store in use allows
# (`maxBoxNameLength`), 0 to 63. A box's control socket is <store>/Boxes/<name>/control.sock, and
# macOS allows a socket's path 103 bytes, so the deeper the store's folder, the shorter a box's
# name; 0 when the folder leaves no room for any. agent-vm counts the app's AGENT_VM_HOME, as
# agentvm_version_info runs with it. 63, the limit of every name, when agent-vm does not say.
# Image names have no such limit: an image has no socket.
agentvm_max_box_name_length() {
    /usr/bin/jq -r '.maxBoxNameLength
        | if type == "number" and . >= 0 then ([floor, 63] | min) else 63 end' 2>/dev/null
}

# agentvm_valid_linux_release <id>  ->  0 when it has the form of a Linux system's id, the word
# `image create --linux` takes ("debian-13"): lower-case letters, digits, "." and "-", not
# starting with "-", at most 63 characters. Checked because an id is an argv element, and comes
# back from a pasteboard or a table row.
agentvm_valid_linux_release() {
    case "$1" in
        ''|-*|*[!abcdefghijklmnopqrstuvwxyz0123456789.-]*) return 1 ;;
    esac
    [ "${#1}" -le 63 ]
}

# agentvm_linux_release_rows  <  version JSON  ->  one row per Linux system this agent-vm builds
# an image of from nothing, in agent-vm's order (the newest of a distribution first):
#    1 id (what `image create --linux` takes: "debian-13")   2 name ("Debian 13"; the id when
#    agent-vm gives none)   3 distribution ("debian")   4 version ("13")
# An entry whose id has not the form of one (agentvm_valid_linux_release) is left out.
agentvm_linux_release_rows() {
    /usr/bin/jq -r "$agentvm_jq_defs"' (.linuxReleases // [])[]
        | select(.id | strings | (test("^[a-z0-9.][a-z0-9.-]*$") and length <= 63))
        | [.id, (.name // .id), .distribution, .version] | row'
}

# agentvm_image_size_rows  <  version JSON  ->  one row per system an image can run, with the
# sizes `image create` gives a new image of it when none is given, and the rules it holds a disk
# to:
#    1 guest (macos or linux)   2 CPUs   3 memory, in GB   4 disk, in GB
#    5 the smallest disk it builds, in GB
#    6 the least the disk of a copy may be larger than its image's by, in GB (a copy's disk may
#      also stay as it is)
# agent-vm gives every byte count as a whole number of GB.
agentvm_image_size_rows() {
    /usr/bin/jq -r "$agentvm_jq_defs"' def gb: if type == "number" then . / 1073741824 | floor else null end;
        (.imageSizes // {}) | to_entries[] | select(.value | type == "object")
        | [.key, .value.cpuCount, (.value.memoryBytes | gb), (.value.diskBytes | gb),
           (.value.minimumDiskBytes | gb), (.value.minimumDiskGrowthBytes | gb)] | row'
}

# agentvm_status_build_rows  <  status JSON  ->  one row per image, with what a build that starts
# from it needs to know:
#    1 name   2 state   3 updating (true while an agent-vm command changes it)   4 macOS
#    5 CPUs   6 memory, in GB   7 disk, in GB
#    8 the recipes it keeps (names, comma-joined, in the order they ran; "-" for none, and for an
#      image built before agent-vm listed them)
#    9 its recipe's description   10 its Command Line Tools   11 needs (kinds, comma-joined)
#   12 the descriptions of the recipes it keeps, joined with "; " ("-" for none)
#   13 guest (macos or linux)   14 the system in short ("macOS 27.0.1", "Debian 13"), as
#      agentvm_jq_guest_defs forms it
#   15 screen: true for a Linux image that has one, which the boxes made from it get, "-" for
#      any other (column 15 of agentvm_status_image_rows)
# Field 4 is "-" for a Linux image.
agentvm_status_build_rows() {
    /usr/bin/jq -r "$agentvm_jq_defs$agentvm_jq_guest_defs"' .images[] | [
        .name, .state, (.updating // false), .macOSVersion, .cpuCount,
        (if .memoryBytes == null then null else .memoryBytes / 1073741824 | floor end),
        (if .diskBytes == null then null else .diskBytes / 1073741824 | floor end),
        ([.recipes // [] | .[] | select(.folder != null) | .name // empty] | if length == 0 then null else join(",") end),
        .recipe.description, .commandLineTools,
        (.needs // [] | map(.kind) | if length == 0 then null else join(",") end),
        ([.recipes // [] | .[] | .description // empty] | if length == 0 then null else join("; ") end) ]
        + (guest_cells(.guest; .system; .macOSVersion; .linux) | [.[0], .[2]])
        + [if .screen == true then true else null end] | row'
}

# agentvm_ipsw_list  ->  `agent-vm image fetch-ipsw --list --json`: the macOS restore files
# agent-vm downloaded, which only reads its cache folder.
agentvm_ipsw_list() {
    agentvm_json image fetch-ipsw --list
}

# agentvm_ipsw_rows  <  that JSON  ->  one row per restore file: name, macOS, build, bytes, latest
# (true for the newest), path.
agentvm_ipsw_rows() {
    /usr/bin/jq -r "$agentvm_jq_defs"' .[] | [.name, .macOSVersion, .macOSBuild, .bytes, (.latest // false), .path] | row'
}

# agentvm_ipsw_check  ->  `agent-vm image fetch-ipsw --check --json`: the newest macOS restore file
# Apple offers for this Mac, whether it is downloaded, and whether the rest fits. It asks Apple
# (a few seconds, and the network) and downloads nothing.
agentvm_ipsw_check() {
    agentvm_json image fetch-ipsw --check
}

# agentvm_ipsw_check_row  <  that JSON  ->  one row: state (ready: downloaded and checked;
# partial: begun, and resumable; missing), macOS, build, bytes of the whole file, bytes got so
# far, bytes free on the store's volume, fits (true or false), path.
agentvm_ipsw_check_row() {
    /usr/bin/jq -r "$agentvm_jq_defs"' [.state, .macOSVersion, .macOSBuild, .totalBytes, .partialBytes, .freeBytes, .fits, .path] | row'
}

# agentvm_job_fetch_ipsw  ->  the id of a job that downloads that restore file. A download that
# was stopped keeps what it got, and this one goes on from there.
agentvm_job_fetch_ipsw() {
    _agentvm_job_start - image fetch-ipsw
}

# agentvm_recipes_dir  ->  the folder of the recipes that come with the agent-vm in use, or
# nothing: AGENTVM_APP_RECIPES (the tests' seam); else Recipes beside the real executable, where
# agent-vm's installer puts it (the link in ~/.local/bin resolved); else, for a developer's build
# inside an agent-vm working tree, the Recipes of the nearest folder above the executable that
# also holds Package.swift.
agentvm_recipes_dir() {
    if [ -n "${AGENTVM_APP_RECIPES:-}" ]; then
        printf '%s\n' "$AGENTVM_APP_RECIPES"
        return 0
    fi
    local _real
    _real="$(/bin/realpath "$(agentvm_bin)" 2>/dev/null)"
    local _status=$?
    if [ "$_status" -ne 0 ] || [ -z "$_real" ]; then
        return 0
    fi
    local _dir="${_real%/*}"
    if [ -d "$_dir/Recipes" ]; then
        printf '%s\n' "$_dir/Recipes"
        return 0
    fi
    local _up=0
    while [ "$_up" -lt 6 ] && [ -n "$_dir" ]; do
        _dir="${_dir%/*}"
        if [ -d "$_dir/Recipes" ] && [ -f "$_dir/Package.swift" ]; then
            printf '%s\n' "$_dir/Recipes"
            return 0
        fi
        _up=$((_up + 1))
    done
    return 0
}

# agentvm_recipe_rows  ->  one row per recipe in agentvm_recipes_dir, in the folder's order:
#    1 name (its folder's, as agent-vm names a kept recipe)   2 description   3 how many input
#    files it asks for   4 how many parameters it has   5 the path of its recipe.json
# A folder whose name agent-vm would not accept as a name, or whose recipe.json is not JSON, is
# left out: agent-vm reads the recipe itself, and refuses a broken one before anything is built.
agentvm_recipe_rows() {
    local _dir="$(agentvm_recipes_dir)"
    [ -n "$_dir" ] && [ -d "$_dir" ] || return 0
    local _file _name
    for _file in "$_dir"/*/recipe.json; do
        [ -f "$_file" ] || continue
        _name="${_file%/recipe.json}"
        _name="${_name##*/}"
        agentvm_valid_name "$_name" || continue
        /usr/bin/jq -r --arg name "$_name" --arg path "$_file" "$agentvm_jq_defs"'
            [$name, .description, (.inputs // {} | length), (.parameters // {} | length), $path] | row' "$_file" 2>/dev/null
    done
    return 0
}

# agentvm_recipe_check <full path of a recipe file>...  ->  `agent-vm recipe check --json` of
# those files, in the order a build would run them: agent-vm reads each as `image create` does,
# so what it accepts here a build accepts, and nothing is built. Its status is 1 when it refuses
# one, with the answer still on stdout; with any other status but 0 there is no answer, and
# agentvm_last_error has why. Status 1 is also how agent-vm ends on an error of its own, with no
# answer: what it wrote to stderr is kept then, and a caller that finds no rows reads it.
# The paths are full ones, so none can be read as an option.
agentvm_recipe_check() {
    /bin/rm -f "$agentvm_err_file"
    agentvm_run recipe check "$@" --json 2>"$agentvm_err_file"
    local _status=$?
    if [ "$_status" -eq 0 ] || { [ "$_status" -eq 1 ] && [ ! -s "$agentvm_err_file" ]; }; then
        /bin/rm -f "$agentvm_err_file"
    fi
    return "$_status"
}

# agentvm_recipe_check_rows  <  recipe check JSON  ->  one row per recipe, in the order given:
#    1 name (agent-vm's name for it; "-" for one it refuses)   2 description   3 how many input
#    files it asks for   4 how many parameters it has   5 the path, as it was given
#    6 why a build would refuse it ("-" when it would not)   7 how many warnings
#    8 the first warning, as "place: message"
#    9 the guest it is for: macos, linux, or any for both ("-" for one agent-vm refuses)
# The first five are a row as agentvm_recipe_rows gives one.
agentvm_recipe_check_rows() {
    /usr/bin/jq -r "$agentvm_jq_defs"'
        .recipes[] | (.warnings // []) as $warnings
        | [.name, .description, (.inputs // [] | length), (.parameters // [] | length), .path, .error,
           ($warnings | length), ($warnings[0] | if . == null then null else "\(.place): \(.message)" end),
           .guest]
        | row' 2>/dev/null
}

# agentvm_recipe_check_error  <  recipe check JSON  ->  why a build would refuse these recipes
# together, though it accepts each, or nothing.
agentvm_recipe_check_error() {
    /usr/bin/jq -r '.error | strings | gsub("[\t\n\r]"; " ")' 2>/dev/null
}

# agentvm_recipe_option_rows <path of a recipe.json>  ->  one row per thing the recipe asks for,
# its input files first:
#    1 kind (input: a file, given with --input; set: a parameter, given with --set)   2 name
#    3 default ("-" for an input, and for a parameter whose default is empty)   4 description
# A name that is not letters, digits and "_" is left out: it becomes part of an argument.
agentvm_recipe_option_rows() {
    [ -f "$1" ] || return 0
    /usr/bin/jq -r "$agentvm_jq_defs"'
        ((.inputs // {} | to_entries[] | ["input", .key, null, .value.description]),
         (.parameters // {} | to_entries[] | ["set", .key, .value.default, .value.description]))
        | select(.[1] | test("^[A-Za-z_][A-Za-z0-9_]*$")) | row' "$1" 2>/dev/null
}

# agentvm_args_text  <  arguments, one per line  ->  them on one line as they would be typed in
# Terminal: an argument with anything but plain characters in it is quoted.
agentvm_args_text() {
    local _text="" _line
    while IFS= read -r _line; do
        case "$_line" in
            ''|*[!ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_@%+=:,./-]*)
                _line="$(_agentvm_quote "$_line")" ;;
        esac
        _text="${_text:+$_text }$_line"
    done
    printf '%s\n' "$_text"
}

# agentvm_job_image_create  <  the arguments of `image create`, one per line: the new image's
# name, then options and their values (the start first, and only there: --from <image>, --linux
# <a Linux system's id> or --ipsw <path>; then any of --recipe <path>, --input <name=path>, --set
# <name=value>, --cpus, --memory-gb, --disk-gb <n>)
#   ->  the id of a job that builds the image. One list for the job and for the command line a
# window shows (agentvm_args_text), so the two cannot differ. Everything is checked again here,
# since each line becomes an argument: an option is one of those above, a name is one agent-vm
# accepts, a Linux system's id has the form of one, a path is absolute, a number is digits, and no
# value begins with "-".
agentvm_job_image_create() {
    set --
    local _line
    while IFS= read -r _line; do
        set -- "$@" "$_line"
    done
    if [ "$#" -lt 3 ] || [ $(( $# % 2 )) -ne 1 ]; then
        _agentvm_refuse 2 "The build's arguments are not a name and options with their values."
        return 2
    fi
    _agentvm_need_name image "$1" || return $?
    case "$2" in
        --from|--linux|--ipsw) ;;
        *)  _agentvm_refuse 2 "A build starts from an image, from a Linux system or from a restore file."
            return 2 ;;
    esac
    local _option="" _word _ok _count=0
    for _word; do
        _count=$((_count + 1))
        [ "$_count" -eq 1 ] && continue
        if [ -z "$_option" ]; then
            _option="$_word"
            continue
        fi
        _ok=1
        # The third argument is the value of the first option, which is the start.
        case "$_option" in
            --from|--linux|--ipsw)
                [ "$_count" -eq 3 ] || _ok=0 ;;
        esac
        case "$_option" in
            --from)
                agentvm_valid_name "$_word" || _ok=0 ;;
            --linux)
                agentvm_valid_linux_release "$_word" || _ok=0 ;;
            --ipsw|--recipe)
                case "$_word" in
                    /*) ;;
                    *) _ok=0 ;;
                esac ;;
            --input)
                case "$_word" in
                    [ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_]*=/*) ;;
                    *) _ok=0 ;;
                esac ;;
            --set)
                case "$_word" in
                    [ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_]*=*) ;;
                    *) _ok=0 ;;
                esac ;;
            --cpus|--memory-gb|--disk-gb)
                case "$_word" in
                    ''|*[!0123456789]*) _ok=0 ;;
                esac ;;
            *)  _ok=0 ;;
        esac
        if [ "$_ok" -ne 1 ]; then
            _agentvm_refuse 2 "\"$_option $_word\" is not something this app passes to image create."
            return 2
        fi
        _option=""
    done
    _agentvm_job_start - image create "$@"
}

# -- Making a box ----------------------------------------------------------------------------------
# A box is a copy of a ready image, made at once (the disk is cloned, not copied), with its own
# processors, memory and network rules.

# agentvm_agents_file  ->  the file of the agents that come with the agent-vm in use (what avm
# offers to run, and the hosts each needs), or nothing: AGENTVM_APP_AGENTS (the tests' seam); else
# agents.json beside the real executable, where agent-vm's installer puts it; else, for a
# developer's build inside an agent-vm working tree, Resources/agents.json of the nearest folder
# above the executable that also holds Package.swift.
agentvm_agents_file() {
    if [ -n "${AGENTVM_APP_AGENTS:-}" ]; then
        printf '%s\n' "$AGENTVM_APP_AGENTS"
        return 0
    fi
    local _real
    _real="$(/bin/realpath "$(agentvm_bin)" 2>/dev/null)"
    local _status=$?
    if [ "$_status" -ne 0 ] || [ -z "$_real" ]; then
        return 0
    fi
    local _dir="${_real%/*}"
    if [ -f "$_dir/agents.json" ]; then
        printf '%s\n' "$_dir/agents.json"
        return 0
    fi
    local _up=0
    while [ "$_up" -lt 6 ] && [ -n "$_dir" ]; do
        _dir="${_dir%/*}"
        if [ -f "$_dir/Resources/agents.json" ] && [ -f "$_dir/Package.swift" ]; then
            printf '%s\n' "$_dir/Resources/agents.json"
            return 0
        fi
        _up=$((_up + 1))
    done
    return 0
}

# agentvm_agent_rows  ->  one row per agent in agentvm_agents_file: its id, its name, and the
# network rules it needs, comma-joined ("-" for none). An id that is not lower-case letters,
# digits and "-" is left out. Nothing when there is no such file, or it is not JSON.
agentvm_agent_rows() {
    local _file="$(agentvm_agents_file)"
    [ -n "$_file" ] && [ -f "$_file" ] || return 0
    /usr/bin/jq -r "$agentvm_jq_defs"' .agents // [] | .[]
        | select((.id // "") | test("^[a-z0-9][a-z0-9-]*$"))
        | [.id, (.name // .id), (.allow // [] | if length == 0 then null else join(",") end)] | row' "$_file" 2>/dev/null
}

# agentvm_box_create  <  the arguments of `box create`, one per line: the new box's name, then
# options and their values (--image <image> first, then any of --cpus <n>, --memory-gb <n>,
# --net <mode>, --allow <rule>)
#   ->  0 once agent-vm made the box. One list for the call and for the command line a window
# shows (agentvm_args_text), so the two cannot differ. Everything is checked again here, since
# each line becomes an argument: an option is one of those above, a name is one agent-vm
# accepts, a number is digits, a mode is one of the three, and a rule is one word that does not
# begin with "-". A kept box only: --disposable is not passed.
agentvm_box_create() {
    set --
    local _line
    while IFS= read -r _line; do
        set -- "$@" "$_line"
    done
    if [ "$#" -lt 3 ] || [ $(( $# % 2 )) -ne 1 ]; then
        _agentvm_refuse 2 "The box's arguments are not a name and options with their values."
        return 2
    fi
    _agentvm_need_name box "$1" || return $?
    if [ "$2" != "--image" ]; then
        _agentvm_refuse 2 "A box is made from an image."
        return 2
    fi
    local _option="" _word _ok _count=0
    for _word; do
        _count=$((_count + 1))
        [ "$_count" -eq 1 ] && continue
        if [ -z "$_option" ]; then
            _option="$_word"
            continue
        fi
        _ok=1
        case "$_option" in
            --image)
                agentvm_valid_name "$_word" || _ok=0 ;;
            --cpus|--memory-gb)
                case "$_word" in
                    ''|*[!0123456789]*) _ok=0 ;;
                esac ;;
            --net)
                case "$_word" in
                    allowlist|off|open) ;;
                    *) _ok=0 ;;
                esac ;;
            --allow)
                _agentvm_need_rule "$_word" || return $? ;;
            *)  _ok=0 ;;
        esac
        if [ "$_ok" -ne 1 ]; then
            _agentvm_refuse 2 "\"$_option $_word\" is not something this app passes to box create."
            return 2
        fi
        _option=""
    done
    agentvm_json box create "$@" >/dev/null
}

# -- Agents' keys ----------------------------------------------------------------------------------
# agent-vm keeps API keys and tokens ("secrets") in the login Keychain, and gives one to a
# program in a box only when it is run with it. This library never reads a value: it lists the
# names, stores a value that comes on stdin, and deletes by name.

# agentvm_agents_list  ->  `agent-vm connect agents --json`: the agents avm can run, and for each
# of their secrets whether it is stored. It reads the Keychain's item names, never a value, and
# macOS does not ask.
agentvm_agents_list() {
    agentvm_json connect agents
}

# agentvm_agent_secret_rows  <  that JSON  ->  one row per secret of each agent: the secret's name
# (also the environment variable), state (set; asks: stored by a differently signed agent-vm, so
# macOS asks before this one reads it; missing), label, the agent's id, its name, how many of its
# secrets it needs (one, optional), how to log in without a key, a note. An agent with no secret
# gets one row with "-" for the name and "none" for the state.
agentvm_agent_secret_rows() {
    /usr/bin/jq -r "$agentvm_jq_defs"' .[] | . as $a
        | if (.secrets // [] | length) == 0 then [null, "none", null, .id, .name, .secretsNeeded, .login, .note]
          else (.secrets[] | [.env, .state, .label, $a.id, $a.name, $a.secretsNeeded, $a.login, $a.note]) end | row'
}

# agentvm_valid_secret_name <name>  ->  0 when it has the form of a secret's name: letters,
# digits and "_", at most 100 characters here. Checked because the name is an argv element;
# agent-vm has the last word (it also refuses a name that starts with a digit).
agentvm_valid_secret_name() {
    case "$1" in
        ''|*[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_]*) return 1 ;;
    esac
    [ "${#1}" -le 100 ]
}

# _agentvm_need_secret_name <name>  ->  0, or 2 with the reason left for agentvm_last_error.
_agentvm_need_secret_name() {
    agentvm_valid_secret_name "$1" && return 0
    _agentvm_refuse 2 "\"$1\" is not a valid key name: agent-vm accepts letters, digits and \"_\"."
}

# agentvm_secret_set <name>  <  the value  ->  0 once the value is in the login Keychain under
# that name, replacing an older one. The value comes on stdin and goes to agent-vm's stdin: it is
# never an argument, which every program on this Mac could read. Callers write it with the
# shell's own printf.
agentvm_secret_set() {
    _agentvm_need_secret_name "$1" </dev/null || return $?
    /bin/rm -f "$agentvm_err_file" </dev/null
    agentvm_run secret set "$1" >/dev/null 2>"$agentvm_err_file"
    local _status=$?
    if [ "$_status" -eq 0 ]; then
        /bin/rm -f "$agentvm_err_file"
    fi
    return "$_status"
}

# agentvm_secret_delete <name>  ->  0 once the Keychain has no secret of that name.
agentvm_secret_delete() {
    _agentvm_need_secret_name "$1" || return $?
    /bin/rm -f "$agentvm_err_file"
    agentvm_run secret delete "$1" >/dev/null 2>"$agentvm_err_file" </dev/null
    local _status=$?
    if [ "$_status" -eq 0 ]; then
        /bin/rm -f "$agentvm_err_file"
    fi
    return "$_status"
}
