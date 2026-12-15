#!/usr/bin/env bash

set -Eeuo pipefail
export LC_ALL=C

die() {
    printf 'generate_system_info.sh: %s\n' "$*" >&2
    exit 1
}

for command_name in awk chmod date df hostname last lastlog mktemp mv sleep; do
    command -v "$command_name" >/dev/null 2>&1 || die "required command not found: $command_name"
done

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P) || die "cannot locate script directory"
output_file="${script_dir}/system_info.html"

read_cpu_counters() {
    local label user nice system idle iowait irq softirq steal guest guest_nice total idle_total value

    read -r label user nice system idle iowait irq softirq steal guest guest_nice < /proc/stat ||
        die "cannot read CPU counters from /proc/stat"
    [[ "$label" == cpu ]] || die "invalid CPU counters in /proc/stat"

    for value in "$user" "$nice" "$system" "$idle" "$iowait" "$irq" "$softirq" "$steal" "$guest" "$guest_nice"; do
        [[ "$value" =~ ^[0-9]+$ ]] || die "invalid CPU counters in /proc/stat"
    done

    total=$((user + nice + system + idle + iowait + irq + softirq + steal))
    idle_total=$((idle + iowait))
    printf '%s %s\n' "$total" "$idle_total"
}

cpu_before=$(read_cpu_counters)
read -r total_before idle_before <<< "$cpu_before"
sleep 1
cpu_after=$(read_cpu_counters)
read -r total_after idle_after <<< "$cpu_after"
total_delta=$((total_after - total_before))
idle_delta=$((idle_after - idle_before))
if (( total_delta <= 0 || idle_delta < 0 || idle_delta > total_delta )); then
    die "could not calculate CPU usage from /proc/stat"
fi
cpu_usage=$(awk -v total="$total_delta" -v idle="$idle_delta" 'BEGIN { printf "%.1f", 100 * (total - idle) / total }')

mem_total_kb=$(awk '$1 == "MemTotal:" { print $2; found = 1; exit } END { if (!found) exit 1 }' /proc/meminfo) ||
    die "cannot read MemTotal from /proc/meminfo"
mem_available_kb=$(awk '$1 == "MemAvailable:" { print $2; found = 1; exit } END { if (!found) exit 1 }' /proc/meminfo) ||
    die "cannot read MemAvailable from /proc/meminfo"
[[ "$mem_total_kb" =~ ^[0-9]+$ && "$mem_available_kb" =~ ^[0-9]+$ ]] ||
    die "invalid memory counters in /proc/meminfo"
(( mem_total_kb > 0 && mem_available_kb <= mem_total_kb )) || die "invalid memory totals in /proc/meminfo"
mem_used_kb=$((mem_total_kb - mem_available_kb))
mem_usage=$(awk -v used="$mem_used_kb" -v total="$mem_total_kb" 'BEGIN { printf "%.1f", 100 * used / total }')
mem_total_gib=$(awk -v kb="$mem_total_kb" 'BEGIN { printf "%.2f", kb / 1048576 }')
mem_used_gib=$(awk -v kb="$mem_used_kb" 'BEGIN { printf "%.2f", kb / 1048576 }')

read -r uptime_seconds _ < /proc/uptime || die "cannot read uptime from /proc/uptime"
[[ "$uptime_seconds" =~ ^[0-9]+([.][0-9]+)?$ ]] || die "invalid uptime in /proc/uptime"
uptime_seconds=${uptime_seconds%%.*}
uptime_days=$((uptime_seconds / 86400))
uptime_hours=$(((uptime_seconds % 86400) / 3600))
uptime_minutes=$(((uptime_seconds % 3600) / 60))
if (( uptime_days > 0 )); then
    uptime_text="${uptime_days}d ${uptime_hours}h ${uptime_minutes}m"
else
    uptime_text="${uptime_hours}h ${uptime_minutes}m"
fi

host_name=$(hostname) || die "cannot determine hostname"
generated_at=$(date '+%Y-%m-%d %H:%M:%S %Z') || die "cannot determine current time"
login_history=$(last -w -F) || die "cannot read login history with last"
login_entries=()
while IFS= read -r login_line; do
    [[ -n "$login_line" ]] || continue
    login_user=${login_line%%[[:space:]]*}
    case "$login_user" in
        reboot|shutdown|runlevel|wtmp) continue ;;
    esac
    login_entries+=("$login_line")
    ((${#login_entries[@]} < 4)) || break
done <<< "$login_history"

lastlog_output=$(lastlog) || die "cannot read account login history with lastlog"
lastlog_times=()
lastlog_entries=()
while IFS= read -r lastlog_line; do
    [[ "$lastlog_line" == Username* ]] && continue
    lastlog_user=${lastlog_line:0:16}
    lastlog_user=${lastlog_user%%[[:space:]]*}
    [[ -n "$lastlog_user" ]] || continue
    lastlog_date=${lastlog_line:67}
    lastlog_date=${lastlog_date#"${lastlog_date%%[![:space:]]*}"}
    [[ -n "$lastlog_date" && "$lastlog_date" != "**Never logged in**" ]] || continue
    lastlog_timestamp=$(date -d "$lastlog_date" +%s 2>/dev/null) ||
        die "cannot parse lastlog date for ${lastlog_user}: ${lastlog_date}"
    [[ "$lastlog_timestamp" =~ ^[0-9]+$ ]] || die "invalid lastlog timestamp for ${lastlog_user}"

    lastlog_port=${lastlog_line:17:8}
    lastlog_port=${lastlog_port%%[[:space:]]*}
    lastlog_from=${lastlog_line:26:40}
    lastlog_from=${lastlog_from%%[[:space:]]*}
    lastlog_entry="${lastlog_user} | ${lastlog_port:-not recorded} | ${lastlog_from:-not recorded} | ${lastlog_date}"

    insert_at=${#lastlog_times[@]}
    for ((index = 0; index < ${#lastlog_times[@]}; index++)); do
        if (( lastlog_timestamp > lastlog_times[index] )); then
            insert_at=$index
            break
        fi
    done
    lastlog_times=("${lastlog_times[@]:0:insert_at}" "$lastlog_timestamp" "${lastlog_times[@]:insert_at}")
    lastlog_entries=("${lastlog_entries[@]:0:insert_at}" "$lastlog_entry" "${lastlog_entries[@]:insert_at}")
    if ((${#lastlog_times[@]} > 4)); then
        lastlog_times=("${lastlog_times[@]:0:4}")
        lastlog_entries=("${lastlog_entries[@]:0:4}")
    fi
done <<< "$lastlog_output"

filesystem_output=$(df -hP -T) || die "cannot collect filesystem usage with df"
root_filesystem_output=$(df -hP /) || die "cannot collect root filesystem usage with df"
root_filesystem_line=${root_filesystem_output#*$'\n'}
[[ "$root_filesystem_line" != "$root_filesystem_output" ]] || die "could not parse root filesystem usage"
read -r _ root_disk_size root_disk_used_value root_disk_available_value root_disk_capacity _ <<< "$root_filesystem_line"
[[ "$root_disk_capacity" =~ ^[0-9]+%$ ]] || die "could not parse root filesystem usage"
filesystem_mounts=()
filesystem_types=()
filesystem_capacities=()
filesystem_sizes=()
filesystem_used=()
filesystem_available=()
while IFS= read -r filesystem_line; do
    [[ "$filesystem_line" == Filesystem* ]] && continue
    [[ -n "$filesystem_line" ]] || continue
    read -r _ filesystem_type filesystem_size filesystem_used_value filesystem_available_value filesystem_capacity filesystem_mount \
        <<< "$filesystem_line"
    [[ "$filesystem_capacity" =~ ^([0-9]+)%$ ]] || die "could not parse df output: $filesystem_line"
    filesystem_usage=${BASH_REMATCH[1]}
    if (( 10#$filesystem_usage > 30 )); then
        filesystem_mounts+=("$filesystem_mount")
        filesystem_types+=("$filesystem_type")
        filesystem_capacities+=("${filesystem_usage}%")
        filesystem_sizes+=("$filesystem_size")
        filesystem_used+=("$filesystem_used_value")
        filesystem_available+=("$filesystem_available_value")
    fi
done <<< "$filesystem_output"

html_escape() {
    local value=$1
    value=${value//&/\&amp;}
    value=${value//</\&lt;}
    value=${value//>/\&gt;}
    value=${value//\"/\&quot;}
    value=${value//\'/\&#39;}
    printf '%s' "$value"
}

temporary_file=$(mktemp "${output_file}.tmp.XXXXXX") || die "cannot create temporary HTML file"
trap 'rm -f -- "$temporary_file"' EXIT

{
    cat <<'HTML_HEAD'
<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <meta name="color-scheme" content="light dark">
  <title>System Information</title>
  <style>
    :root {
      color-scheme: light dark;
      font-family: system-ui, -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif;
      background: #f3f6fb;
      color: #172033;
      font-synthesis: none;
    }
    * { box-sizing: border-box; }
    body { margin: 0; min-width: 320px; }
    main { width: min(1100px, calc(100% - 32px)); margin: 40px auto; }
    header { margin-bottom: 28px; }
    h1 { margin: 0 0 6px; font-size: clamp(1.7rem, 4vw, 2.4rem); }
    h2 { margin: 0 0 18px; font-size: 1.15rem; }
    p { margin: 0; }
    .subtle { color: #657189; }
    .grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(210px, 1fr)); gap: 16px; }
    .card, section { background: #fff; border: 1px solid #e1e7f0; border-radius: 14px; box-shadow: 0 5px 18px #1720330b; }
    .card { padding: 20px; }
    .label { color: #657189; font-size: .9rem; font-weight: 600; }
    .value { display: block; margin: 12px 0 5px; font-size: 2rem; font-weight: 750; letter-spacing: -.04em; }
    section { margin-top: 20px; padding: 22px; overflow: hidden; }
    .table-wrap { overflow-x: auto; }
    table { width: 100%; border-collapse: collapse; text-align: left; }
    th, td { padding: 12px 10px; border-bottom: 1px solid #e8edf4; white-space: nowrap; }
    th { color: #657189; font-size: .82rem; text-transform: uppercase; letter-spacing: .04em; }
    tbody tr:last-child td { border-bottom: 0; }
    .login-list { display: grid; gap: 10px; margin: 0; padding: 0; list-style: none; }
    .login-list li { padding: 12px 14px; border-radius: 8px; background: #f3f6fb; overflow-wrap: anywhere; }
    code { font-family: ui-monospace, SFMono-Regular, Consolas, monospace; font-size: .88rem; }
    footer { margin-top: 20px; text-align: right; font-size: .85rem; }
    @media (prefers-color-scheme: dark) {
      :root { background: #101725; color: #e8edf7; }
      .subtle, .label, th { color: #aab6cb; }
      .card, section { background: #192437; border-color: #2b3a52; box-shadow: none; }
      th, td { border-color: #2b3a52; }
      .login-list li { background: #101725; }
    }
  </style>
</head>
<body>
  <main>
HTML_HEAD

    printf '    <header><h1>System Information</h1><p class="subtle">Host: %s</p></header>\n' "$(html_escape "$host_name")"
    cat <<'HTML_CARDS'
    <div class="grid" aria-label="System metrics">
HTML_CARDS
    printf '      <article class="card"><span class="label">CPU usage</span><strong class="value">%s%%</strong><p class="subtle">Measured over a 1-second sample</p></article>\n' \
        "$(html_escape "$cpu_usage")"
    printf '      <article class="card"><span class="label">Memory usage</span><strong class="value">%s%%</strong><p class="subtle">%s GiB of %s GiB used</p></article>\n' \
        "$(html_escape "$mem_usage")" "$(html_escape "$mem_used_gib")" "$(html_escape "$mem_total_gib")"
    printf '      <article class="card"><span class="label">Disk space (/)</span><strong class="value">%s</strong><p class="subtle">%s of %s used; %s available</p></article>\n' \
        "$(html_escape "$root_disk_capacity")" \
        "$(html_escape "$root_disk_used_value")" \
        "$(html_escape "$root_disk_size")" \
        "$(html_escape "$root_disk_available_value")"
    printf '      <article class="card"><span class="label">Uptime</span><strong class="value">%s</strong><p class="subtle">Since the last boot</p></article>\n' \
        "$(html_escape "$uptime_text")"
    cat <<'HTML_SECTIONS'
    </div>
    <section aria-labelledby="filesystems-heading">
      <h2 id="filesystems-heading">Filesystems above 30% usage</h2>
HTML_SECTIONS
    if ((${#filesystem_mounts[@]} == 0)); then
        printf '      <p class="subtle">No mounted filesystems exceed 30%% usage.</p>\n'
    else
        cat <<'HTML_TABLE'
      <div class="table-wrap">
        <table>
          <thead><tr><th>Mount point</th><th>Type</th><th>Usage</th><th>Used</th><th>Available</th><th>Total</th></tr></thead>
          <tbody>
HTML_TABLE
        for index in "${!filesystem_mounts[@]}"; do
            printf '            <tr><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td></tr>\n' \
                "$(html_escape "${filesystem_mounts[index]}")" \
                "$(html_escape "${filesystem_types[index]}")" \
                "$(html_escape "${filesystem_capacities[index]}")" \
                "$(html_escape "${filesystem_used[index]}")" \
                "$(html_escape "${filesystem_available[index]}")" \
                "$(html_escape "${filesystem_sizes[index]}")"
        done
        cat <<'HTML_TABLE_END'
          </tbody>
        </table>
      </div>
HTML_TABLE_END
    fi
    cat <<'HTML_LOGINS'
    </section>
    <section aria-labelledby="logins-heading">
      <h2 id="logins-heading">Four most recent login sessions</h2>
HTML_LOGINS
    if ((${#login_entries[@]} == 0)); then
        printf '      <p class="subtle">No login records are available.</p>\n'
    else
        printf '      <ol class="login-list">\n'
        for login_entry in "${login_entries[@]}"; do
            printf '        <li><code>%s</code></li>\n' "$(html_escape "$login_entry")"
        done
        printf '      </ol>\n'
    fi
    cat <<'HTML_LASTLOG'
    </section>
    <section aria-labelledby="accounts-heading">
      <h2 id="accounts-heading">Recent account logins</h2>
      <p class="subtle">Latest login per account, from lastlog; repeated sessions for the same account are not listed.</p>
HTML_LASTLOG
    if ((${#lastlog_entries[@]} == 0)); then
        printf '      <p class="subtle">No account login records are available.</p>\n'
    else
        printf '      <ol class="login-list">\n'
        for lastlog_entry in "${lastlog_entries[@]}"; do
            printf '        <li><code>%s</code></li>\n' "$(html_escape "$lastlog_entry")"
        done
        printf '      </ol>\n'
    fi
    printf '    </section><footer class="subtle">Generated %s</footer>\n' "$(html_escape "$generated_at")"
    cat <<'HTML_END'
  </main>
</body>
</html>
HTML_END
} > "$temporary_file" || die "failed to generate HTML"

chmod 0644 "$temporary_file" || die "cannot set HTML file permissions"
mv -f -- "$temporary_file" "$output_file" || die "cannot write ${output_file}"
trap - EXIT
printf 'Generated %s\n' "$output_file"
