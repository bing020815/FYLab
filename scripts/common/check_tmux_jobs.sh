#!/usr/bin/env bash
set -euo pipefail
MODE="${MODE:-summary}"
JOB_TYPE="${JOB_TYPE:-}"
SESSION_NAME="${SESSION_NAME:-}"
SHOW_CMD="${SHOW_CMD:-false}"
TAIL_STDOUT_LINES="${TAIL_STDOUT_LINES:-5}"
TAIL_STDERR_LINES="${TAIL_STDERR_LINES:-5}"
SEARCH_ROOT="${SEARCH_ROOT:-.}"
read_status_value() { grep "^$2=" "$1" 2>/dev/null | head -n 1 | cut -d= -f2- || true; }
tmux_alive() { if [[ -n "$1" ]] && tmux has-session -t "=$1" 2>/dev/null; then echo yes; else echo no; fi; }
format_elapsed() { if [[ "$1" =~ ^[0-9]+$ ]]; then printf '%02d:%02d:%02d' "$(($1/3600))" "$((($1%3600)/60))" "$(($1%60))"; else echo NA; fi; }
get_cpu_used_and_total() {
    local a b c d n
    read -r a b < <(awk '/^cpu /{print $5+$6,$2+$3+$4+$5+$6+$7+$8+$9;exit}' /proc/stat)
    sleep .2
    read -r c d < <(awk '/^cpu /{print $5+$6,$2+$3+$4+$5+$6+$7+$8+$9;exit}' /proc/stat)
    n=$(nproc); if ((d>b)); then echo "$(((n*(d-b-c+a)+(d-b)/2)/(d-b)))/$n"; else echo "NA/$n"; fi
}

# Read-only diagnosis. Historical status files remain unchanged.
get_system_memory() {
    awk '/^MemTotal:/ {t=$2} /^MemAvailable:/ {a=$2} /^SwapTotal:/ {s=$2} /^SwapFree:/ {f=$2}
        END {printf "[INFO] SYSTEM_RAM    : %.1f/%.1f GiB (total - available)\n[INFO] AVAILABLE_RAM : %.1f GiB\n[INFO] SYSTEM_SWAP   : %.1f/%.1f GiB\n", (t-a)/1048576,t/1048576,a/1048576,(s-f)/1048576,s/1048576}' /proc/meminfo
}

inspect_job() {
    local file="$1" side="${1}.resources.tsv" boot pid ticks current start end log matches
    effective_status="$(read_status_value "$file" status)"
    failure_reason=NA
    process_alive=unknown
    oom_time=NA
    oom_pid=NA
    oom_check=NA
    peak_rss=NA
    job_rss=NA
    local alive
    alive="$(tmux_alive "$(read_status_value "$file" session_name)")"
    if [[ -s "$side" ]]; then
        IFS=$'\t' read -r _ boot pid ticks < "$side" || true
        current="$(cat /proc/sys/kernel/random/boot_id)"
        process_alive=no
        if [[ "$boot" == "$current" && "$pid" =~ ^[0-9]+$ && -n "$ticks" ]]; then
            if [[ "$(awk '{print $22}' "/proc/$pid/stat" 2>/dev/null || true)" == "$ticks" ]]; then
                process_alive=yes
            fi
        fi
        peak_rss="$(awk -F '\t' '$1=="rss" {if($3>m)m=$3;n++} END {if(n)printf "%.2f GiB",m/1048576;else print "NA"}' "$side")"
        if [[ "$process_alive" == yes ]]; then
            job_rss="$(awk -F '\t' '$1=="rss" {v=$3;t=$2} END {if(t && systime()-t<=5)printf "%.2f GiB",v/1048576;else print "NA"}' "$side")"
        fi
    fi
    case "$effective_status" in
        completed) return 0 ;;
        failed) failure_reason=NON_ZERO_EXIT ;;
        running)
            if [[ "$process_alive" == yes ]]; then
                if [[ "$alive" == no && "$(read_status_value "$file" run_in_tmux)" == true ]]; then effective_status=detached; fi
                return 0
            fi
            if [[ "$alive" == yes ]]; then return 0; fi
            effective_status=aborted
            failure_reason=UNVERIFIED
            ;;
        *) return 0 ;;
    esac
    start="$(read_status_value "$file" start_epoch)"
    end="$(read_status_value "$file" end_epoch)"
    [[ "$start" =~ ^[0-9]+$ ]] || return 0
    [[ "$end" =~ ^[0-9]+$ ]] || end="$(date +%s)"
    if ! log="$(journalctl -k --since "@$start" --until "@$end" -o short-unix --no-pager 2>&1)"; then
        if ! log="$(sudo -n journalctl -k --since "@$start" --until "@$end" -o short-unix --no-pager 2>&1)"; then
            oom_check=UNAVAILABLE
            return 0
        fi
    fi
    if [[ "$log" == *'No entries'* || "$log" == *'No journal files'* || "$log" == *'not seeing messages'* || "$log" == *'Permission denied'* ]]; then
        oom_check=UNAVAILABLE
        return 0
    fi
    matches="$(printf '%s\n' "$log" | grep -E 'Out of memory: Killed process|Memory cgroup out of memory: Killed process' || true)"
    oom_check=NO_MATCH
    if [[ -z "$matches" ]]; then
        if [[ "$effective_status" == aborted ]]; then failure_reason=UNKNOWN; fi
        return 0
    fi
    oom_check=UNATTRIBUTED_OOM
    # Only attribute an OOM when a recorded job PID was observed shortly before the kill.
    # PID reuse is mitigated by the short time window, not eliminated.
    if [[ -s "$side" && "$boot" == "$current" ]]; then
        local hit
        hit="$(printf '%s\n' "$matches" | awk -v side="$side" '
            BEGIN {while ((getline l < side)>0) {split(l,a,"\t"); if(a[1]=="pid") seen[a[3],a[2]]=1} close(side)}
            {for(i=1;i<NF;i++) if($i=="process" && $(i+1)~/^[0-9]+$/) {p=$(i+1);t=int($1);for(d=0;d<=5;d++) if(seen[p,t-d]) {print t,p;exit}}}')"
        if [[ -n "$hit" ]]; then
            read -r oom_time oom_pid <<< "$hit"
            oom_time="$(TZ="$(read_status_value "$file" timezone)" date -d "@$oom_time" '+%F %T')"
            effective_status=failed
            failure_reason=OOM_KILLED
            oom_check=MATCHED_PID
        fi
    fi
}

show_job() {
    local f="$1" key stage stage_file elapsed start duration session
    inspect_job "$f"
    session=$(read_status_value "$f" session_name)
    stage_file=$(read_status_value "$f" stage_file)
    stage=-; if [[ -f "$stage_file" ]]; then stage=$(head -n1 "$stage_file"); fi
    start=$(read_status_value "$f" start_epoch)
    duration=$(read_status_value "$f" duration_seconds)
    if [[ "$effective_status" == running || "$effective_status" == detached ]] && [[ "$start" =~ ^[0-9]+$ ]]; then duration=$(($(date +%s)-start)); fi
    elapsed=$(format_elapsed "$duration")
    if [[ "$MODE" == summary ]]; then
        printf '%-28s | %-20s | %-26s | %-12s | %-20s | %-20s | %-19s | %s\n' "$session" "$(read_status_value "$f" job_type)" "$(read_status_value "$f" job_name)" "$effective_status" "$failure_reason" "$stage" "$(read_status_value "$f" start_time)" "$elapsed"
        return
    fi
    echo '=================================================='
    printf '[INFO] SESSION      : %s\n' "$session"
    for key in job_type job_name; do printf '[INFO] %-13s: %s\n' "${key^^}" "$(read_status_value "$f" "$key")"; done
    printf '[INFO] STATUS       : %s\n[INFO] TMUX_ALIVE   : %s\n[INFO] PROCESS_ALIVE: %s\n[INFO] FAILURE_REASON: %s\n[INFO] OOM_CHECK    : %s\n[INFO] OOM_TIME     : %s\n[INFO] OOM_PID      : %s\n[INFO] JOB_RSS      : %s\n[INFO] PEAK_RSS_SUM : %s\n[INFO] STAGE        : %s\n[INFO] ELAPSED      : %s\n' "$effective_status" "$(tmux_alive "$session")" "$process_alive" "$failure_reason" "$oom_check" "$oom_time" "$oom_pid" "$job_rss" "$peak_rss" "$stage" "$elapsed"
    for key in start_time end_time exit_code project_dir stage_file stdout_log stderr_log pre_cmd_preview cmd_preview; do
        local value; value=$(read_status_value "$f" "$key"); printf '[INFO] %-13s: %s\n' "${key^^}" "${value:-NA}"
    done
    printf '[INFO] STATUS_FILE  : %s\n' "$f"
    if [[ "$SHOW_CMD" == true ]]; then
        local runner; runner=$(read_status_value "$f" runner_script); if [[ -f "$runner" ]]; then cat "$runner"; fi
    fi
    for key in stdout stderr; do
        local log lines; log=$(read_status_value "$f" "${key}_log"); lines=$TAIL_STDOUT_LINES; [[ "$key" != stderr ]] || lines=$TAIL_STDERR_LINES
        if [[ -f "$log" ]]; then printf '\n[INFO] %s 最後 %s 行\n' "$key" "$lines"; tail -n "$lines" "$log"; fi
    done
}
case "$MODE" in summary|all|latest|session) ;; *) echo '[ERROR] Invalid MODE'; exit 1;; esac
if [[ "$MODE" == session && -z "$SESSION_NAME" ]]; then echo '[ERROR] SESSION_NAME required'; exit 1; fi
printf '[INFO] CPU_USAGE     : %s\n' "$(get_cpu_used_and_total)"
get_system_memory
files=(); latest=; epoch=0
while IFS= read -r -d '' f; do
    [[ -z "$JOB_TYPE" || "$(read_status_value "$f" job_type)" == "$JOB_TYPE" ]] || continue
    [[ -z "$SESSION_NAME" || "$(read_status_value "$f" session_name)" == "$SESSION_NAME" ]] || continue
    files+=("$f")
    t=$(read_status_value "$f" start_epoch)
    if [[ "$t" =~ ^[0-9]+$ ]] && ((t>=epoch)); then latest=$f; epoch=$t; fi
done < <(find "$SEARCH_ROOT" -type f -name '*.status' ! -name 'latest_*' -print0 | sort -z)
if ((${#files[@]}==0)); then echo '[INFO] 找不到符合條件的任務'; exit 0; fi
if [[ "$MODE" == latest ]]; then [[ -z "$latest" ]] || show_job "$latest"; else
    if [[ "$MODE" == summary ]]; then printf '%-28s | %-20s | %-26s | %-12s | %-20s | %-20s | %-19s | %s\n' SESSION JOB_TYPE JOB_NAME STATUS FAILURE_REASON STAGE START_TIME ELAPSED; fi
    for f in "${files[@]}"; do show_job "$f"; done
fi
