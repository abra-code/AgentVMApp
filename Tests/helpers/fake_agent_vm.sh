#!/bin/sh
# Tests/helpers/fake_agent_vm.sh - agent-vm, answered from files.
#
# Copied from Cadabra's Tests/helpers/fake_agent_vm.sh (AIChatApp, 2026-09-29) and cut down to
# the commands AgentVM.app runs so far; the long commands and their progress events come back
# with the jobs. The same state-directory conventions, so a test written against one reads
# naturally against the other.
#
# lib.agentvm.sh runs agent-vm through agentvm_bin, and AGENTVM_APP_AGENT_VM points that here.
# The real agent-vm needs macOS 27, a store of multi-GB images and virtual machines, and answers
# differently on every Mac; this answers the same way every time, from JSON captured from a real
# agent-vm (Tests/fixtures/agentvm/, see the README there), and it can fail on request.
#
# -- The state directory ($FAKE_AGENTVM_DIR) ----------------------------------------------------
#   log        APPENDED to, one line per invocation: the arguments, space-joined.
#   home       REWRITTEN each invocation: AGENT_VM_HOME as the fake saw it, or "(unset)".
#   exit       when present, every invocation prints the file "stderr" (if any) to stderr and
#              exits with this status, before looking at its arguments.
#   fail-<a>   when present, the command "<a>" (fail-status, fail-doctor) prints "Error: " and
#              the file's text to stderr and exits 1, or with the status in fail-<a>-status
#              when that is present. fail-<a>-<b> does the same for a two-word command only
#              (fail-image-delete), and is looked at first.
#   version    what --version prints (default: AGENTVM_MIN_VERSION from the library, the oldest
#              version the app accepts, so raising it needs no change here).
#   <key>.json the answer to one query, overriding the fixture of that name: version, doctor,
#              status, ipsw-list, ipsw-check, connect-agents, image-info-<name>, box-info-<name>. The fixtures image-info.json and
#              box-info.json answer `image info` and `box info` for the one image or box each
#              describes; any other name is not found, as agent-vm says it.
#   jobs.json  the jobs: what `job list` answers and what `status` carries as its `jobs`. `job start`
#              appends a running job (queued with --after a job that has not ended), with ids
#              20260930-120001-000001, -120002-000002 and so on; `job cancel` and `job forget`
#              change it as agent-vm would. A job never ends by itself: the test edits jobs.json
#              (and status.json, for what the job did) to move it on.
#   job-log-<id>.json  a job's log: {"events": [...], "lines": [...]}, what `job log <id>` answers
#              with the job's record; a job without one has no events. The job's `progress` and
#              `notice`, in `status`, `job list` and `job log`, are then the log's last ones.
#   box-status-<name>.json  what `box status <name>` answers; without it, the box's entry in what
#              `status` answers (no `memory`), and a box it does not list is not found.
#   status.json  also what `box create` adds the new box to, as agent-vm's store would hold it.
#   kept-logs  when present, the folder `box delete` says it moved the box's logs to (`keptLogs`
#              in its answer); without it the box is taken to have logged nothing.
#   kept-logs-problem  when present, why `box delete` says some or all of the logs were not kept
#              (`logsProblem`).
#   kept-logs-count  how many deleted boxes' logs `store logs --remove-older-than 0` says it
#              removed (default none).
#   hold-days  WRITTEN by `store logs --hold-days <n>`: the number it was given.
#   session-list.json, session-usage.json  what `session list` and `session usage` answer (else the
#              fixtures); session-usage-count WRITTEN: how many times `session usage` measured.
#   discarded  WRITTEN by `session discard <id>...`: the ids, one per line (an id the session list
#              does not have, or has as discarded, is refused and nothing is written).
#   discard-older  WRITTEN by `session discard --older-than <days>`: the days; discard-older-count
#              says how many of the ended and undone sessions it answers as discarded (default 0).
#   discard-after  WRITTEN by `store sessions --discard-after <days>`: the days.
#   session-scan.json, session-exclusions.json  what `session scan` and `session exclusions`
#              answer (else the fixtures); scan-project WRITTEN by `session scan --project=<path>`:
#              the path. `session exclusions --project=<path> --set=<p>... | --clear` writes the
#              project to exclusions-project and the paths, one per line, to exclusions-set
#              (empty for --clear), and the new list into session-exclusions.json, as agent-vm
#              keeps it (sorted, without repeats); a path with a "." or ".." component is refused
#              and nothing is written.
#   session-report.json, session-report-<id>.json  what `session report <id>` answers: the session's
#              own when present, else session-report.json, else the fixture; report-ids APPENDED
#              to: the id. `session undo <id> --path=<p>...` refuses a path that report does not
#              list, as agent-vm does, and otherwise writes the id to undo-id and the paths, one per
#              line, to undo-paths, and answers session-undo-<id>.json, else session-undo.json, else
#              the fixture; it changes no report (the test does, to match).
#   removed-ipsw  WRITTEN by `image fetch-ipsw --remove <name>`: the name (one --list does not
#              have is refused).
#   job-start-state  when present, the state a job is in as `job start` returns ("failed"), with
#              the text of job-start-error as its error: a job that fails within the moment.
#
# -- What it implements -------------------------------------------------------------------------
#   --version, version --json, doctor --json, status --json, image fetch-ipsw --list --json,
#   image fetch-ipsw --check --json,
#   connect agents --json (a key stored in the fake reads as set), secret set <name> (stdin
#   becomes the file secret-value-<name>), secret delete <name>,
#   image info <name> --json,
#   image delete <name> --json, box delete <name> --json and box recreate <name> --json (which
#   change nothing: the test changes status.json to match; box delete answers as agent-vm does,
#   see kept-logs above), box recreate <name> --image <image> --json (the box names that image in
#   what `status` answers, nothing else changes), box rename <name> <new-name> --json and image rename <name> <new-name>
#   --json (the name is changed in what `status` answers, with the boxes of a renamed image and
#   the images built from it following; a name that is not listed or is taken, and a box that is
#   not stopped, are refused; a renamed box's record gets `formerNames`), box info <name> --json,
#   box status <name> --json (see box-status-<name>.json above), and
#   box view <name> [--interactive] --json (which shows nothing, and is refused for a Linux box,
#   which has no screen), box packs --json,
#   box sudo <name> on [--keep] --json and box sudo <name> off --json (the box's `sudo` and its
#   record's `sudo` and `hadRoot` change in what `status` answers, as agent-vm 0.10.0 writes them;
#   a macOS box, a box that is not listed, and on for a box that does not run are refused),
#   box create <name> --image <image> [--cpus <n>] [--memory-gb <n>] [--net <mode>] [--allow <rule> ...]
#   --json (the box is added, stopped, to what `status` answers; a name that is taken, an image
#   that is not listed or not ready, and an option it does not know are refused),
#   box network <name> [--net <mode>] [--allow <rule> ...] [--disallow <rule> ...] --json (the
#   rules from box-network-<name>.json in the state directory, else the fixture box-network.json;
#   a change is applied to them and written to box-network-<name>.json, as agent-vm would keep
#   it), box netlog <name> --last <n> --json (box-netlog-<name>.json in the state directory,
#   else the fixture box-netlog.json), and box execlog <name> --last <n> --json
#   (box-execlog-<name>.json in the state directory, else the fixture box-execlog.json), and
#   job start [--after <id>] --json -- <command...>, job list --json, job cancel <id> --json and
#   job forget <id> --json (see jobs.json above), and job log <id> --json.
#   store logs --remove-older-than 0 --json and store logs --hold-days <n> --json (which change
#   nothing in what status answers: the test changes status.json to match), session list --json,
#   session usage --json, session discard <id>... --json, session discard --older-than <days>
#   --json, store sessions --discard-after <days> --json, session scan --project=<path> --json,
#   session exclusions [--project=<path> --set=<p>... | --clear] --json, session report <id> --json, session undo <id>
#   --path=<p>... --json and image fetch-ipsw --remove <name>
#   --json (see their state files above; none changes what status answers),
#   recipe check <path>... --json (see recipe_check below; recipe-check.json and
#   recipe-check-status in the state directory replace its answer and status).
# Anything else fails with status 64, so a test that reaches an unimplemented command finds out.

state="${FAKE_AGENTVM_DIR:?fake_agent_vm: FAKE_AGENTVM_DIR is not set}"
fixtures="${FAKE_AGENTVM_FIXTURES:-$(/usr/bin/dirname "$0")/../fixtures/agentvm}"
agentvm_library="${OMC_APP_BUNDLE_PATH:-$(/usr/bin/dirname "$0")/../../AgentVM.app}/Contents/Resources/Scripts/lib.agentvm.sh"
[ -d "$state" ] || /bin/mkdir -p "$state"

printf '%s\n' "$*" >> "$state/log"
# The names of the window values this call inherited (never their text): a key typed into a
# window must not be among them.
/usr/bin/env | /usr/bin/sed -n 's/^\(OMC_ACTIONUI_VIEW_[0-9]*_VALUE\)=.*/\1/p' >> "$state/inherited"
if [ -n "${AGENT_VM_HOME+set}" ]; then
    printf '%s\n' "$AGENT_VM_HOME" > "$state/home"
else
    printf '(unset)\n' > "$state/home"
fi

if [ -f "$state/exit" ]; then
    [ -f "$state/stderr" ] && /bin/cat "$state/stderr" >&2
    exit "$(/bin/cat "$state/exit")"
fi
if [ -n "$1" ] && [ -n "$2" ] && [ -f "$state/fail-$1-$2" ]; then
    printf 'Error: %s\n' "$(/bin/cat "$state/fail-$1-$2")" >&2
    if [ -f "$state/fail-$1-$2-status" ]; then
        exit "$(/bin/cat "$state/fail-$1-$2-status")"
    fi
    exit 1
fi
if [ -n "$1" ] && [ -f "$state/fail-$1" ]; then
    printf 'Error: %s\n' "$(/bin/cat "$state/fail-$1")" >&2
    if [ -f "$state/fail-$1-status" ]; then
        exit "$(/bin/cat "$state/fail-$1-status")"
    fi
    exit 1
fi

# answer <key> - the state directory's <key>.json, else the fixture of that name.
answer() {
    if [ -f "$state/$1.json" ]; then
        /bin/cat "$state/$1.json"
    else
        /bin/cat "$fixtures/$1.json"
    fi
}

# jobs  ->  the fake's jobs: jobs.json in the state directory, else none. A job with a log
# (job-log-<id>.json) gets its last progress event and its last notice from it, as agent-vm's do.
jobs() {
    if [ ! -f "$state/jobs.json" ]; then
        printf '[]\n'
        return 0
    fi
    logs="$(/bin/ls "$state" | /usr/bin/grep -c '^job-log-.*\.json$')"
    if [ "$logs" -eq 0 ]; then
        /bin/cat "$state/jobs.json"
        return 0
    fi
    /usr/bin/jq -n '[inputs | {key: (input_filename | sub("^.*/job-log-"; "") | sub("\\.json$"; "")), value: (.events // [])}] | from_entries' \
        "$state"/job-log-*.json > "$state/job-logs.json"
    /usr/bin/jq --slurpfile logs "$state/job-logs.json" 'map(. as $job | ($logs[0][$job.id] // null) as $events
        | if $events == null then . else
            ([$events[] | select(.event == "progress")] | last) as $progress
            | ([$events[] | select(.event == "notice")] | last) as $notice
            | (if $progress != null then .progress = $progress else . end)
            | (if $notice != null then .notice = $notice.message else . end)
          end)' "$state/jobs.json"
    /bin/rm -f "$state/job-logs.json"
}

# recipe_name <path>  ->  agent-vm's name for a recipe file: its folder's name when the file is
# recipe.json, else the file's name without its extension; anything but letters, digits, ".",
# "_" and "-" becomes "-", at most 40 characters, and "recipe" when only dots and dashes are left
# (ImageRecipe.name(for:) in agent-vm).
recipe_name() {
    raw="${1##*/}"
    if [ "$raw" = "recipe.json" ]; then
        raw="${1%/*}"
        raw="${raw##*/}"
    else
        case "$raw" in
            ?*.*) raw="${raw%.*}" ;;
        esac
    fi
    raw="$(printf '%s' "$raw" | LC_ALL=C /usr/bin/tr -c 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-' '-' | /usr/bin/cut -c1-40)"
    case "$raw" in
        *[!.-]*) printf '%s\n' "$raw" ;;
        *)       printf 'recipe\n' ;;
    esac
}

# recipe_check recipe check <path>... --json  ->  what `agent-vm recipe check` answers, and its
# status: 1 when a recipe is refused. recipe-check.json in the state directory is the whole
# answer when present (its status is then recipe-check-status, else 0). Otherwise every file is
# read: one that is not there, is not JSON, is not an object, has no "version": 1 or names a
# guest that is none of agent-vm's three is refused in agent-vm's words, and any other loads, with
# no warnings and no notes, for the guest it names (macos when it names none).
recipe_check() {
    if [ -f "$state/recipe-check.json" ]; then
        /bin/cat "$state/recipe-check.json"
        if [ -f "$state/recipe-check-status" ]; then
            exit "$(/bin/cat "$state/recipe-check-status")"
        fi
        exit 0
    fi
    shift 2
    refused=0
    : > "$state/recipe-check.parts"
    while [ "$#" -gt 1 ]; do
        if [ ! -f "$1" ]; then
            /usr/bin/jq -n -c --arg path "$1" '{path: $path, error: "cannot read it: there is no such file", notes: [], warnings: []}' >> "$state/recipe-check.parts"
            refused=1
            shift
            continue
        fi
        /usr/bin/jq -c --arg path "$1" --arg name "$(recipe_name "$1")" '
            if type != "object" then {path: $path, error: "the top level must be a JSON object", notes: [], warnings: []}
            elif .version != 1 then {path: $path, error: "version must be 1", notes: [], warnings: []}
            elif has("guest") and (.guest == "macos" or .guest == "linux" or .guest == "any" | not)
                then {path: $path, error: "\"guest\" must be one of \"macos\", \"linux\", \"any\"; leave it out for a macOS recipe", notes: [], warnings: []}
            else {path: $path, name: $name, description: .description, guest: (.guest // "macos"),
                  inputs: [(.inputs // {}) | to_entries[] | {name: .key, description: .value.description} | with_entries(select(.value != null))],
                  parameters: [(.parameters // {}) | to_entries[] | {name: .key, description: .value.description, default: .value.default} | with_entries(select(.value != null))],
                  steps: (.steps // [] | length), updateSteps: (.update // [] | length), checks: (.checks // [] | length),
                  notes: [], warnings: []} | with_entries(select(.value != null))
            end' "$1" > "$state/recipe-check.part" 2>/dev/null
        parsed=$?
        if [ "$parsed" -ne 0 ]; then
            /usr/bin/jq -n -c --arg path "$1" '{path: $path, error: "it is not valid JSON: the data is not in the correct format", notes: [], warnings: []}' > "$state/recipe-check.part"
        fi
        refused_here="$(/usr/bin/jq -r 'has("error")' "$state/recipe-check.part")"
        [ "$refused_here" = "true" ] && refused=1
        /bin/cat "$state/recipe-check.part" >> "$state/recipe-check.parts"
        shift
    done
    /usr/bin/jq -s '{recipes: .}' "$state/recipe-check.parts"
    /bin/rm -f "$state/recipe-check.part" "$state/recipe-check.parts"
    exit "$refused"
}

case "$*" in
    "--version")
        if [ -f "$state/version" ]; then
            /bin/cat "$state/version"
        else
            /usr/bin/sed -n 's/^AGENTVM_MIN_VERSION="\(.*\)"$/\1/p' "$agentvm_library"
        fi ;;
    "version --json")
        answer version ;;
    "doctor --json")
        answer doctor ;;
    "status --json"|"status --check-updates --json")
        # The jobs the fake holds, when it holds any, are the store's jobs.
        if [ -f "$state/jobs.json" ]; then
            jobs > "$state/jobs-now.json"
            answer status | /usr/bin/jq --slurpfile jobs "$state/jobs-now.json" '.jobs = $jobs[0]'
            /bin/rm -f "$state/jobs-now.json"
        else
            answer status
        fi ;;
    "image info "*" --json")
        if [ -f "$state/image-info-$3.json" ]; then
            /bin/cat "$state/image-info-$3.json"
        else
            described="$(/usr/bin/jq -r .name "$fixtures/image-info.json")"
            if [ "$described" != "$3" ]; then
                printf 'Error: no image %s; `agent-vm image list` shows the existing ones\n' "$3" >&2
                exit 1
            fi
            /bin/cat "$fixtures/image-info.json"
        fi ;;
    "image delete "*" --json")
        ;;
    "connect agents --json")
        # A key stored in the fake (secret set) reads as set.
        stored="$(/bin/ls "$state" | /usr/bin/sed -n 's/^secret-value-//p' | /usr/bin/paste -sd ' ' -)"
        answer connect-agents | /usr/bin/jq --arg stored "$stored" '($stored | split(" ")) as $names
            | map(.secrets |= map(.env as $env | if ($names | index($env)) != null then .state = "set" else . end))' ;;
    "secret set "*)
        # The value is what comes on stdin, as agent-vm reads it; never an argument.
        /bin/cat > "$state/secret-value-$3" ;;
    "secret delete "*)
        if [ ! -f "$state/secret-value-$3" ]; then
            printf 'Error: no secret %s in the Keychain\n' "$3" >&2
            exit 1
        fi
        /bin/rm -f "$state/secret-value-$3" ;;
    "image fetch-ipsw --list --json")
        answer ipsw-list ;;
    "image fetch-ipsw --check --json")
        # As agent-vm does, a progress event on stderr first.
        printf '{"event":"progress","message":"Asking Apple for the latest restore image this Mac supports","step":"resolve"}\n' >&2
        answer ipsw-check ;;
    "box info "*" --json")
        if [ -f "$state/box-info-$3.json" ]; then
            /bin/cat "$state/box-info-$3.json"
        else
            described="$(/usr/bin/jq -r .box.name "$fixtures/box-info.json")"
            if [ "$described" != "$3" ]; then
                printf 'Error: no box %s; `agent-vm box list` shows the existing ones\n' "$3" >&2
                exit 1
            fi
            /bin/cat "$fixtures/box-info.json"
        fi ;;
    "box status "*" --json")
        # box-status-<name>.json in the state directory, else the box's entry in what `status`
        # answers, which has no memory (as a stopped box's, or one an older agent-vm reads).
        if [ -f "$state/box-status-$3.json" ]; then
            /bin/cat "$state/box-status-$3.json"
        else
            entry="$(answer status | /usr/bin/jq --arg name "$3" '[.boxes[] | select(.box.name == $name)][0] // empty')"
            if [ -z "$entry" ]; then
                printf 'Error: no box %s; `agent-vm box list` shows the existing ones\n' "$3" >&2
                exit 1
            fi
            printf '%s\n' "$entry"
        fi ;;
    "box packs --json")
        answer packs ;;
    "recipe check "*" --json")
        recipe_check "$@" ;;
    "box create "*)
        box="$3"
        shift 3
        image=""
        cpus=""
        memory=""
        mode="allowlist"
        : > "$state/box-allow.tmp"
        while [ "$#" -gt 1 ]; do
            case "$1" in
                --image)     image="$2" ;;
                --cpus)      cpus="$2" ;;
                --memory-gb) memory="$2" ;;
                --net)       mode="$2" ;;
                --allow)     printf '%s\n' "$2" >> "$state/box-allow.tmp" ;;
                *)           printf 'Error: fake_agent_vm does not implement box create %s\n' "$1" >&2
                             exit 64 ;;
            esac
            shift 2
        done
        [ "$1" = "--json" ] || exit 64
        answer status > "$state/status-was.json"
        if [ -n "$(/usr/bin/jq -r --arg name "$box" '.boxes[] | select(.box.name == $name) | .box.name' "$state/status-was.json")" ]; then
            printf 'Error: a box named %s already exists\n' "$box" >&2
            exit 1
        fi
        if [ "$(/usr/bin/jq -r --arg name "$image" '.images[] | select(.name == $name) | .state' "$state/status-was.json")" != "ready" ]; then
            printf 'Error: no ready image %s; `agent-vm image list` shows the existing ones\n' "$image" >&2
            exit 1
        fi
        /usr/bin/jq -R . "$state/box-allow.tmp" | /usr/bin/jq -s . > "$state/box-allow.json"
        # A box runs what its image runs: agent-vm says the guest and the system beside the record
        # of every box, and puts the guest and the Linux system inside the record of a Linux box
        # only, which in turn has no macOS version or build. It copies the image's screen (a
        # Linux image with a desktop), which a macOS image never records.
        /usr/bin/jq --arg name "$box" --arg image "$image" --arg cpus "$cpus" --arg memory "$memory" --arg mode "$mode" \
            --slurpfile allow "$state/box-allow.json" '
            (.images[] | select(.name == $image)) as $from
            | ($from.guest // "macos") as $guest
            | .boxes += [{ box: ({ cpuCount: (if $cpus == "" then $from.cpuCount else ($cpus | tonumber) end),
                                   createdAt: "2026-09-30T12:00:00Z", disposable: false, image: $image,
                                   macOSBuild: $from.macOSBuild, macOSVersion: $from.macOSVersion,
                                   guest: (if $guest == "linux" then $guest else null end), linux: $from.linux,
                                   screen: $from.screen,
                                   memoryBytes: (if $memory == "" then $from.memoryBytes else ($memory | tonumber) * 1073741824 end),
                                   name: $name, network: { allow: $allow[0], mode: $mode } }
                                 | with_entries(select(.value != null))),
                           guest: $guest, needs: [], path: ("/Users/you/Library/Application Support/agent-vm/Boxes/" + $name),
                           running: false, state: "stopped", system: $from.system }
                         | with_entries(select(.value != null))]' "$state/status-was.json" > "$state/status.json.new" \
            && /bin/mv "$state/status.json.new" "$state/status.json"
        /usr/bin/jq --arg name "$box" '.boxes[] | select(.box.name == $name) | .box' "$state/status.json"
        /bin/rm -f "$state/status-was.json" "$state/box-allow.tmp" "$state/box-allow.json" ;;
    "box network "*)
        box="$3"
        shift 3
        rules="$state/box-network-$box.json"
        [ -f "$rules" ] || /bin/cat "$fixtures/box-network.json" > "$rules"
        while [ "$#" -gt 1 ]; do
            case "$1" in
                --net)      edit='.mode = $v' ;;
                --allow)    edit='(.allow // []) as $a | .allow = (if ($a | any(. == $v)) then $a else $a + [$v] end)' ;;
                --disallow) edit='.allow = ((.allow // []) - [$v])' ;;
                *)          printf 'Error: fake_agent_vm does not implement box network %s\n' "$1" >&2
                            exit 64 ;;
            esac
            /usr/bin/jq --arg v "$2" "$edit" "$rules" > "$rules.new" && /bin/mv "$rules.new" "$rules"
            shift 2
        done
        [ "$1" = "--json" ] || exit 64
        /bin/cat "$rules" ;;
    "box netlog "*" --last "*" --json")
        if [ -f "$state/box-netlog-$3.json" ]; then
            /bin/cat "$state/box-netlog-$3.json"
        else
            /bin/cat "$fixtures/box-netlog.json"
        fi ;;
    "box execlog "*" --last "*" --json")
        if [ -f "$state/box-execlog-$3.json" ]; then
            /bin/cat "$state/box-execlog-$3.json"
        else
            /bin/cat "$fixtures/box-execlog.json"
        fi ;;
    "box delete "*" --json")
        # agent-vm says where it moved the box's logs, when it kept any.
        kept=""
        problem=""
        [ -f "$state/kept-logs" ] && kept="$(/bin/cat "$state/kept-logs")"
        [ -f "$state/kept-logs-problem" ] && problem="$(/bin/cat "$state/kept-logs-problem")"
        /usr/bin/jq -n --arg name "$3" --arg kept "$kept" --arg problem "$problem" '{deleted: $name}
            + (if $kept == "" then {} else {keptLogs: $kept} end) + (if $problem == "" then {} else {logsProblem: $problem} end)' ;;
    "box recreate "*" --image "*" --json")
        [ "$#" -eq 6 ] || exit 64
        answer status > "$state/status-was.json"
        /usr/bin/jq --arg name "$3" --arg image "$5" '(.boxes[] | select(.box.name == $name)).box.image = $image' \
            "$state/status-was.json" > "$state/status.json.new" && /bin/mv "$state/status.json.new" "$state/status.json"
        /bin/rm -f "$state/status-was.json" ;;
    "box recreate "*" --json")
        ;;
    "box rename "*" "*" --json")
        [ "$#" -eq 5 ] || exit 64
        answer status > "$state/status-was.json"
        box_state="$(/usr/bin/jq -r --arg name "$3" '.boxes[] | select(.box.name == $name) | .state' "$state/status-was.json")"
        if [ -z "$box_state" ]; then
            printf 'Error: no box %s; `agent-vm box list` shows the existing ones\n' "$3" >&2
            exit 1
        fi
        if [ -n "$(/usr/bin/jq -r --arg name "$4" '.boxes[] | select(.box.name == $name) | .box.name' "$state/status-was.json")" ]; then
            printf 'Error: box %s already exists\n' "$4" >&2
            exit 1
        fi
        if [ "$box_state" != "stopped" ]; then
            printf 'Error: box %s is running; stop it first (`agent-vm box stop %s`)\n' "$3" "$3" >&2
            exit 1
        fi
        /usr/bin/jq --arg name "$3" --arg new "$4" '
            (.boxes[] | select(.box.name == $name)) |= (.box.formerNames = ((.box.formerNames // []) + [$name])
                | .box.name = $new | .path = ("/Users/you/Library/Application Support/agent-vm/Boxes/" + $new))' \
            "$state/status-was.json" > "$state/status.json.new" && /bin/mv "$state/status.json.new" "$state/status.json"
        /usr/bin/jq --arg name "$4" '.boxes[] | select(.box.name == $name) | .box' "$state/status.json"
        /bin/rm -f "$state/status-was.json" ;;
    "box sudo "*" on --json"|"box sudo "*" on --keep --json"|"box sudo "*" off --json")
        answer status > "$state/status-was.json"
        entry="$(/usr/bin/jq -c --arg name "$3" '[.boxes[] | select(.box.name == $name)][0] // empty' "$state/status-was.json")"
        if [ -z "$entry" ]; then
            printf 'Error: no box %s; `agent-vm box list` shows the existing ones\n' "$3" >&2
            exit 1
        fi
        guest="$(printf '%s\n' "$entry" | /usr/bin/jq -r '.guest // .box.guest // "macos"')"
        if [ "$guest" != "linux" ]; then
            printf 'Error: box %s is a macOS box: its user is an administrator whose password never enters the box, and box sudo is for Linux boxes\n' "$3" >&2
            exit 64
        fi
        box_state="$(printf '%s\n' "$entry" | /usr/bin/jq -r .state)"
        keep=false
        [ "$5" = "--keep" ] && keep=true
        if [ "$4" = "on" ]; then
            if [ "$box_state" != "running" ]; then
                printf 'Error: box %s is not running; start it with `agent-vm box start %s`\n' "$3" "$3" >&2
                exit 1
            fi
            /usr/bin/jq --arg name "$3" --argjson keep "$keep" '
                (.boxes[] | select(.box.name == $name)) |= (
                    .box.sudo = ({since: "2026-12-18T12:00:00Z"} + (if $keep then {keep: true} else {} end))
                    | .box.hadRoot = true | .box.formatVersion = 4
                    | .sudo = {on: true, since: "2026-12-18T12:00:00Z", keep: $keep, hadRoot: true, image: (.sudo.image // false)})' \
                "$state/status-was.json" > "$state/status.json.new" && /bin/mv "$state/status.json.new" "$state/status.json"
        else
            /usr/bin/jq --arg name "$3" '
                (.boxes[] | select(.box.name == $name)) |= (
                    del(.box.sudo) | .sudo = {on: false, keep: false, hadRoot: (.box.hadRoot == true), image: (.sudo.image // false)})' \
                "$state/status-was.json" > "$state/status.json.new" && /bin/mv "$state/status.json.new" "$state/status.json"
        fi
        /usr/bin/jq --arg name "$3" '.boxes[] | select(.box.name == $name) | {box: .box.name, sudo: .sudo}' "$state/status.json"
        /bin/rm -f "$state/status-was.json" ;;
    "image rename "*" "*" --json")
        [ "$#" -eq 5 ] || exit 64
        answer status > "$state/status-was.json"
        if [ -z "$(/usr/bin/jq -r --arg name "$3" '.images[] | select(.name == $name) | .name' "$state/status-was.json")" ]; then
            printf 'Error: no image %s; `agent-vm image list` shows the existing ones\n' "$3" >&2
            exit 1
        fi
        if [ -n "$(/usr/bin/jq -r --arg name "$4" '.images[] | select(.name == $name) | .name' "$state/status-was.json")" ]; then
            printf 'Error: image %s already exists\n' "$4" >&2
            exit 1
        fi
        # Everything that names the image follows: the boxes made from it and the images built
        # from it.
        /usr/bin/jq --arg name "$3" --arg new "$4" '
            (.images[] | select(.name == $name)).name = $new
            | (.images[] | select(.derivedFrom.image? == $name)).derivedFrom.image = $new
            | (.boxes[] | select(.box.image == $name)).box.image = $new' \
            "$state/status-was.json" > "$state/status.json.new" && /bin/mv "$state/status.json.new" "$state/status.json"
        /usr/bin/jq --arg name "$4" '.images[] | select(.name == $name)' "$state/status.json"
        /bin/rm -f "$state/status-was.json" ;;
    "session list --json")
        answer session-list ;;
    "session usage --json")
        # A measurement: what the test asked for is counted in session-usage-count.
        count=0
        [ -f "$state/session-usage-count" ] && count="$(/bin/cat "$state/session-usage-count")"
        printf '%s\n' "$((count + 1))" > "$state/session-usage-count"
        answer session-usage ;;
    "session discard --older-than "*" --json")
        # The days are kept for the test to read; nothing is discarded unless the test says how
        # many (discard-older-count).
        printf '%s\n' "$4" > "$state/discard-older"
        count=0
        [ -f "$state/discard-older-count" ] && count="$(/bin/cat "$state/discard-older-count")"
        answer session-list | /usr/bin/jq --argjson count "$count" '[.[] | select(.state != "active" and .state != "discarded")][0:$count] | map(.state = "discarded")' ;;
    "session discard "*" --json")
        # The ids are kept, one per line, for the test to read; an id the session list does not
        # have, or has as discarded, is refused before anything is written, as agent-vm does.
        shift 2
        ids=""
        while [ "$#" -gt 1 ]; do
            known="$(answer session-list | /usr/bin/jq -r --arg id "$1" '.[] | select(.id == $id and .state != "discarded") | .id')"
            if [ -z "$known" ]; then
                printf 'Error: no session %s\n' "$1" >&2
                exit 1
            fi
            ids="$ids $1"
            shift
        done
        printf '%s\n' $ids >> "$state/discarded"
        answer session-list | /usr/bin/jq --arg ids "$ids" '($ids | split(" ") | map(select(. != ""))) as $chosen
            | [.[] | select(.id as $id | $chosen | index($id)) | .state = "discarded" | del(.snapshotPath, .usage)]
            | if length == 1 then .[0] else . end' ;;
    "store sessions --discard-after "*" --json")
        printf '%s\n' "$4" > "$state/discard-after"
        /usr/bin/jq -n --arg days "$4" '{discardAfterDays: ($days | tonumber), directory: "/Users/you/Library/Application Support/agent-vm/Sessions"}' ;;
    "session scan --project="*" --json")
        printf '%s\n' "${3#--project=}" > "$state/scan-project"
        answer session-scan ;;
    "session report "*" --json")
        # The id is kept for the test to read; the answer is the session's own when the test left
        # one (session-report-<id>.json), else session-report.json.
        printf '%s\n' "$3" >> "$state/report-ids"
        if [ -f "$state/session-report-$3.json" ]; then
            /bin/cat "$state/session-report-$3.json"
        else
            answer session-report
        fi ;;
    "session undo "*" --json")
        # The paths are kept, one per line, for the test to read. A path the report does not list
        # is refused before anything moves, as agent-vm refuses it.
        id="$3"
        shift 3
        paths=""
        while [ "$#" -gt 1 ]; do
            case "$1" in
                --path=*) paths="$paths${1#--path=}
" ;;
                *)
                    printf 'Error: fake_agent_vm: session undo does not take %s here\n' "$1" >&2
                    exit 64 ;;
            esac
            shift
        done
        if [ -f "$state/session-report-$id.json" ]; then
            report="$state/session-report-$id.json"
        elif [ -f "$state/session-report.json" ]; then
            report="$state/session-report.json"
        else
            report="$fixtures/session-report.json"
        fi
        unknown="$(printf '%s' "$paths" | /usr/bin/jq -R -r --slurpfile report "$report" 'select(. != "") as $p | select([$report[0].changes[]?.path] | index($p) | not) | $p' | /usr/bin/head -n 1)"
        if [ -n "$unknown" ]; then
            printf 'Error: cannot undo %s on its own: it did not change in this session (`agent-vm session report` lists what did)\n' "$unknown" >&2
            exit 1
        fi
        printf '%s\n' "$id" > "$state/undo-id"
        printf '%s' "$paths" > "$state/undo-paths"
        if [ -f "$state/session-undo-$id.json" ]; then
            /bin/cat "$state/session-undo-$id.json"
        else
            answer session-undo
        fi ;;
    "session exclusions --json")
        answer session-exclusions ;;
    "session exclusions --project="*" --json")
        project="${3#--project=}"
        if [ "$#" -eq 4 ]; then
            # No change: the project's list, as agent-vm shows it.
            answer session-exclusions | /usr/bin/jq --arg project "$project" \
                '([.projects[]? | select(.project == $project)][0] // {project: $project, paths: []})'
            exit 0
        fi
        shift 3
        paths=""
        while [ "$#" -gt 1 ]; do
            case "$1" in
                --clear) ;;
                --set=*)
                    path="${1#--set=}"
                    case "/$path/" in
                        */./*|*/../*)
                            printf 'Error: cannot leave %s out of snapshots: use a path without . or .. components\n' "$path" >&2
                            exit 1 ;;
                    esac
                    paths="$paths$path
" ;;
                *)
                    printf 'Error: fake_agent_vm: session exclusions does not take %s here\n' "$1" >&2
                    exit 64 ;;
            esac
            shift
        done
        printf '%s\n' "$project" > "$state/exclusions-project"
        printf '%s' "$paths" > "$state/exclusions-set"
        answer session-exclusions | /usr/bin/jq --arg project "$project" --arg paths "$paths" '
            ($paths | split("\n") | map(select(. != "")) | unique) as $list
            | .projects = ([.projects[]? | select(.project != $project)]
                + (if ($list | length) > 0 then [{project: $project, paths: $list, changedAt: "2026-11-25T12:00:00Z"}] else [] end))' \
            > "$state/session-exclusions.json.new" && /bin/mv "$state/session-exclusions.json.new" "$state/session-exclusions.json"
        /usr/bin/jq -n --arg project "$project" --arg paths "$paths" '($paths | split("\n") | map(select(. != "")) | unique) as $list
            | {project: $project, paths: $list} + (if ($list | length) > 0 then {changedAt: "2026-11-25T12:00:00Z"} else {} end)' ;;
    "image fetch-ipsw --remove "*" --json")
        # The name is kept for the test to read, once it is known; the bytes are those --list
        # gives the file.
        bytes="$(answer ipsw-list | /usr/bin/jq -r --arg name "$4" '[.[] | select(.name == $name) | .bytes][0] // empty')"
        if [ -z "$bytes" ]; then
            printf 'Error: no restore image %s in the store; `agent-vm image fetch-ipsw --list` lists them\n' "$4" >&2
            exit 1
        fi
        printf '%s\n' "$4" > "$state/removed-ipsw"
        /usr/bin/jq -n --arg name "$4" --argjson bytes "$bytes" '{name: $name, bytes: $bytes, removed: ["/Users/you/Library/Application Support/agent-vm/Cache/ipsw/\($name)"]}' ;;
    "store logs --remove-older-than 0 --json")
        # Every kept log goes: as many deleted boxes' as the state file kept-logs-count says.
        count=0
        [ -f "$state/kept-logs-count" ] && count="$(/bin/cat "$state/kept-logs-count")"
        /usr/bin/jq -n --argjson count "$count" '{bytes: 0, directory: "/Users/you/Library/Application Support/agent-vm/Logs", holdDays: 30, logs: [],
            removed: [range($count) | "box\(. + 1)-20261008T120000Z"]}' ;;
    "store logs --hold-days "*" --json")
        # The new time is kept for the test to read; status is the test's to change.
        printf '%s\n' "$4" > "$state/hold-days"
        /usr/bin/jq -n --arg days "$4" '{bytes: 0, directory: "/Users/you/Library/Application Support/agent-vm/Logs", holdDays: ($days | tonumber), logs: []}' ;;
    "box view "*" --json"|"box view "*" --interactive --json")
        # A Linux box without a desktop has no screen, and agent-vm says so, in 0.8.2's words.
        screen="$(answer status | /usr/bin/jq -r --arg name "$3" '.boxes[] | select(.box.name == $name)
            | if (.guest // "macos") == "linux" and .box.screen != true then "none" else "yes" end')"
        if [ "$screen" = "none" ]; then
            printf 'Error: box %s runs Linux without a desktop, so it has no screen to show (an image built with a desktop recipe, such as linux-xfce, has one); open a shell with `agent-vm box shell <box>`\n' "$3" >&2
            exit 1
        fi ;;
    "job start "*)
        shift 2
        after=""
        [ "$1" = "--json" ] && shift
        if [ "$1" = "--after" ]; then
            after="$2"
            shift 2
        fi
        [ "$1" = "--json" ] && shift
        [ "$1" = "--" ] || exit 64
        shift
        case "$1 $2" in
            "image create"|"image update"|"image update-guest"|"image rebuild"|"image setup"|"image view"|"image fetch-ipsw"|"box start"|"box stop") ;;
            *)  printf 'Error: a job runs image create, image update, image update-guest, image rebuild, image setup, image view, image fetch-ipsw, box start and box stop; not `%s`\n' "$*" >&2
                exit 64 ;;
        esac
        job_state="running"
        # job-start-state, when present: the state the new job is already in when `job start`
        # returns, with job-start-error as its error (a job that fails within the moment).
        [ -f "$state/job-start-state" ] && job_state="$(/bin/cat "$state/job-start-state")"
        if [ -n "$after" ]; then
            after_state="$(jobs | /usr/bin/jq -r --arg id "$after" '.[] | select(.id == $id) | .state')"
            case "$after_state" in
                "")     printf 'Error: %s is not a job id (`agent-vm job list` shows them)\n' "$after" >&2
                        exit 1 ;;
                failed|canceled|lost)
                        printf 'Error: job %s %s, so a job after it would never run\n' "$after" "$after_state" >&2
                        exit 1 ;;
                done)   ;;
                *)      job_state="queued" ;;
            esac
        fi
        count="$(/bin/cat "$state/job-count" 2>/dev/null)"
        count=$(( ${count:-0} + 1 ))
        printf '%s\n' "$count" > "$state/job-count"
        id="$(printf '20260930-1200%02d-%06d' "$count" "$count")"
        case "$1" in
            box)   target="box:$3" ;;
            image) target="image:$3"
                   [ "$2" = "fetch-ipsw" ] && target="ipsw" ;;
        esac
        printf '%s\n' "$@" | /usr/bin/jq -R . | /usr/bin/jq -s --arg id "$id" --arg state "$job_state" --arg target "$target" --arg after "$after" \
            --arg error "$(/bin/cat "$state/job-start-error" 2>/dev/null)" '
            { command: (if any(. == "--json") then . else . + ["--json"] end), createdAt: "2026-09-30T12:00:00Z", id: $id,
              path: ("/Users/you/Library/Application Support/agent-vm/Jobs/" + $id), state: $state, targets: [$target] }
            | if $state != "queued" then .startedAt = "2026-09-30T12:00:00Z" else . end
            | if $state == "failed" then . + {endedAt: "2026-09-30T12:00:01Z", status: 1, error: $error} else . end
            | if $after != "" then .after = $after else . end' > "$state/job-new.json"
        jobs | /usr/bin/jq --slurpfile new "$state/job-new.json" '. + $new' > "$state/jobs.json.new" \
            && /bin/mv "$state/jobs.json.new" "$state/jobs.json"
        /bin/cat "$state/job-new.json"
        /bin/rm -f "$state/job-new.json" ;;
    "job list --json")
        jobs ;;
    "job log "*" --json")
        jobs | /usr/bin/jq --arg id "$3" '.[] | select(.id == $id)' > "$state/job-was.json"
        if [ ! -s "$state/job-was.json" ]; then
            /bin/rm -f "$state/job-was.json"
            printf 'Error: no job %s; `agent-vm job list` shows the jobs kept (finished ones for a week)\n' "$3" >&2
            exit 1
        fi
        log="$state/job-log-$3.json"
        [ -f "$log" ] || log="$state/job-log-none.tmp"
        [ -f "$log" ] || printf '{}\n' > "$log"
        /usr/bin/jq -n --slurpfile job "$state/job-was.json" --slurpfile log "$log" \
            '{events: ($log[0].events // []), job: $job[0], lines: ($log[0].lines // [])}'
        /bin/rm -f "$state/job-was.json" "$state/job-log-none.tmp" ;;
    "job cancel "*" --json"|"job forget "*" --json")
        job_state="$(jobs | /usr/bin/jq -r --arg id "$3" '.[] | select(.id == $id) | .state')"
        if [ -z "$job_state" ]; then
            printf 'Error: %s is not a job id (`agent-vm job list` shows them)\n' "$3" >&2
            exit 1
        fi
        jobs | /usr/bin/jq --arg id "$3" '.[] | select(.id == $id)' > "$state/job-was.json"
        case "$2 $job_state" in
            "cancel running"|"cancel queued")
                # The job ends canceled, and so does every job queued after it.
                jobs | /usr/bin/jq --arg id "$3" '
                    def ended: . + {state: "canceled", endedAt: "2026-09-30T12:00:30Z", error: "canceled"};
                    map(if .id == $id then ended elif .after == $id and .state == "queued"
                        then ended + {error: ("job " + $id + " was canceled")} else . end)' > "$state/jobs.json.new" \
                    && /bin/mv "$state/jobs.json.new" "$state/jobs.json"
                jobs | /usr/bin/jq --arg id "$3" '.[] | select(.id == $id)' ;;
            "cancel "*)
                printf 'Error: job %s is not running\n' "$3" >&2
                exit 1 ;;
            "forget running"|"forget queued")
                printf 'Error: job %s still runs; cancel it first\n' "$3" >&2
                exit 1 ;;
            *)
                jobs | /usr/bin/jq --arg id "$3" 'map(select(.id != $id))' > "$state/jobs.json.new" \
                    && /bin/mv "$state/jobs.json.new" "$state/jobs.json"
                /bin/cat "$state/job-was.json" ;;
        esac
        /bin/rm -f "$state/job-was.json" ;;
    *)
        printf 'Error: fake_agent_vm does not implement: %s\n' "$*" >&2
        exit 64 ;;
esac
