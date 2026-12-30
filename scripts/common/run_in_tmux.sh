#!/usr/bin/env bash
set -euo pipefail
JOB_TYPE="${JOB_TYPE:-job}"
PROJECT_DIR="$(cd "${PROJECT_DIR:-.}" && pwd)"
JOB_NAME="${JOB_NAME:-$JOB_TYPE}"
PRE_CMD="${PRE_CMD:-}"
CMD="${CMD:-}"
CMD_FILE="${CMD_FILE:-}"
RUN_IN_TMUX="${RUN_IN_TMUX:-true}"
TIMEZONE="${TIMEZONE:-Asia/Taipei}"
SHOW_INFO="${SHOW_INFO:-true}"
TMUX_TERM="${TMUX_TERM:-xterm-256color}"
STAGE_FILE="${STAGE_FILE:-}"
export TZ="$TIMEZONE"
for value in "$RUN_IN_TMUX" "$SHOW_INFO"; do [[ "$value" == true || "$value" == false ]] || exit 1; done
if [[ -n "$CMD_FILE" ]]; then
    [[ -z "$CMD" && -f "$CMD_FILE" ]] || exit 1
    CMD_FILE="$(realpath "$CMD_FILE")"
    CMD_SOURCE=cmd_file
    printf -v CMD_FULL 'bash %q' "$CMD_FILE"
    CMD_PREVIEW="$CMD_FILE"
else
    [[ -n "$CMD" ]] || { echo '[ERROR] CMD or CMD_FILE required'; exit 1; }
    CMD_SOURCE=inline_cmd
    CMD_FULL="$CMD"
    CMD_PREVIEW="$(printf '%s' "$CMD" | tr '\n' ' ' | cut -c1-300)"
fi
LOG_DIR="${LOG_DIR:-$PROJECT_DIR/logs}"
mkdir -p "$LOG_DIR"
LOG_DIR="$(cd "$LOG_DIR" && pwd)"
JOB_ID="${JOB_TYPE}_$(date +%Y%m%d_%H%M%S)"
SESSION_NAME="$JOB_ID"
STATUS_FILE="$LOG_DIR/$JOB_ID.status"
RUNNER_SCRIPT="$LOG_DIR/$JOB_ID.runner.sh"
STDOUT_LOG="$LOG_DIR/$JOB_ID.stdout.log"
STDERR_LOG="$LOG_DIR/$JOB_ID.stderr.log"
JOB_STAGE_FILE="$LOG_DIR/$JOB_ID.stage"
START_EPOCH="$(date +%s)"
START_TIME="$(date '+%F %T')"
PRE_CMD_PREVIEW="$(printf '%s' "$PRE_CMD" | tr '\n' ' ' | cut -c1-300)"
[[ ! -e "$STATUS_FILE" ]] || { echo '[ERROR] Job ID already exists'; exit 1; }
if [[ "$RUN_IN_TMUX" == true ]]; then command -v tmux >/dev/null || exit 1; fi
{
    echo status=running
    for key in start_time start_epoch session_name job_id job_type job_name project_dir stdout_log stderr_log stage_file stage_live_file runner_script cmd_source pre_cmd_preview cmd_preview timezone run_in_tmux show_info; do
        var="${key^^}"
        case "$key" in stage_file|stage_live_file) var=STAGE_FILE;; esac
        printf '%s=%s\n' "$key" "${!var}"
    done
    printf 'end_time=\nend_epoch=\nduration_seconds=\nexit_code=\n'
} > "$STATUS_FILE.tmp.$$"
mv "$STATUS_FILE.tmp.$$" "$STATUS_FILE"
: > "$STDOUT_LOG"; : > "$STDERR_LOG"
for suffix in stdout.log stderr.log status; do ln -sfn "$LOG_DIR/$JOB_ID.$suffix" "$LOG_DIR/latest_$JOB_TYPE.$suffix"; done
{
    echo '#!/usr/bin/env bash'
    echo 'set -euo pipefail'
    for var in TZ PROJECT_DIR STATUS_FILE STAGE_FILE JOB_STAGE_FILE START_EPOCH STDOUT_LOG STDERR_LOG; do printf '%s=%q\n' "$var" "${!var}"; done
    cat <<'RUNNER'
export TZ
cd "$PROJECT_DIR"
finish() {
    local rc="$1" end final stage tmp
    set +e +u
    if [[ -n "${MONITOR_PID:-}" ]]; then kill "$MONITOR_PID" 2>/dev/null; wait "$MONITOR_PID" 2>/dev/null; fi
    end=$(date +%s)
    final=failed; [[ "$rc" == 0 ]] && final=completed
    stage="$STAGE_FILE"
    if [[ -n "$stage" && -f "$stage" ]]; then cp -f "$stage" "$JOB_STAGE_FILE" && stage="$JOB_STAGE_FILE"; fi
    tmp="$STATUS_FILE.tmp.$$"
    if awk -v s="$final" -v e="$end" -v t="$(date '+%F %T')" -v d="$((end-START_EPOCH))" -v r="$rc" -v stage="$stage" 'BEGIN{FS=OFS="="} $1=="status"{$0="status="s} $1=="end_epoch"{$0="end_epoch="e} $1=="end_time"{$0="end_time="t} $1=="duration_seconds"{$0="duration_seconds="d} $1=="exit_code"{$0="exit_code="r} $1=="stage_file"{$0="stage_file="stage} {print}' "$STATUS_FILE" > "$tmp"; then mv -f "$tmp" "$STATUS_FILE"; fi
    return 0
}
trap 'finish $?' EXIT
RESOURCE_FILE="$STATUS_FILE.resources.tsv"
RUNNER_PID=$$
BOOT_ID=$(cat /proc/sys/kernel/random/boot_id)
RUNNER_START=$(awk '{print $22}' /proc/$RUNNER_PID/stat)
printf 'identity\t%s\t%s\t%s\n' "$BOOT_ID" "$RUNNER_PID" "$RUNNER_START" > "$RESOURCE_FILE"
(
    set +e
    while [[ "$(awk '{print $22}' /proc/$RUNNER_PID/stat 2>/dev/null)" == "$RUNNER_START" ]]; do
        ps -eo pid=,ppid=,rss= | awk -v root="$RUNNER_PID" -v monitor="$BASHPID" -v now="$(date +%s)" '
        {parent[$1]=$2; rss[$1]=$3} END {seen[root]=1; excluded[monitor]=1; for(i=0;i<length(parent);i++){changed=0;for(p in parent){if(excluded[parent[p]]&&!excluded[p]){excluded[p]=1;changed=1} if(seen[parent[p]]&&!seen[p]){seen[p]=1;changed=1}} if(!changed)break} for(p in seen)if(!excluded[p]){total+=rss[p];print "pid\t"now"\t"p} print "rss\t"now"\t"total}' >> "$RESOURCE_FILE"
        sleep 1
    done
) &
MONITOR_PID=$!
{
RUNNER
    printf '%s\n' "$PRE_CMD" "$CMD_FULL"
    echo '} > "$STDOUT_LOG" 2> "$STDERR_LOG"'
} > "$RUNNER_SCRIPT"
chmod +x "$RUNNER_SCRIPT"
if [[ "$SHOW_INFO" == true ]]; then printf '[INFO] SESSION_NAME = %s\n[INFO] STATUS_FILE = %s\n[INFO] CMD_PREVIEW = %s\n' "$SESSION_NAME" "$STATUS_FILE" "$CMD_PREVIEW"; fi
if [[ "$RUN_IN_TMUX" == true ]]; then
    printf -v launch 'bash %q' "$RUNNER_SCRIPT"
    env TERM="$TMUX_TERM" tmux new-session -d -s "$SESSION_NAME" "$launch"
    [[ "$SHOW_INFO" == true ]] || echo "$SESSION_NAME"
else
    bash "$RUNNER_SCRIPT"
fi
