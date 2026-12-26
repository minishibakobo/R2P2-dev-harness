#!/bin/sh
# 長い command (build、合成、検査) を走らせ、出力の全部を tmp/work/runs/ の log に残し、終わりに要点だけを印字する。
#   tools/common/run_log.sh <名前> <command> [引数...]
# 印字: 終わりの番号 (rc)、秒、log の path、目印の行 (無ければ終わりの 3 行)。command の番号で終わる
# 目印を選ぶ所は決まった regex だけ。良し悪しの判断は、読む側 (main の Claude) がする
set -u
export LANG=C.UTF-8 # 無いと Ruby が日本語の file を US-ASCII で読んで落ちる
[ $# -ge 2 ] || { echo "usage: $0 <name> <command...>" >&2; exit 2; }
name=$1; shift
root=$(cd "$(dirname "$0")/../.." && pwd); dir=$root/tmp/work/runs; mkdir -p "$dir"
log=$dir/$(date -u +%Y%m%d-%H%M%S)-$name.log
{ echo "# $(date -u +%FT%TZ) $(git rev-parse --short HEAD 2>/dev/null)$(git diff --quiet HEAD 2>/dev/null || echo ' (変更あり)') $(pwd)"; echo "# $*"; } > "$log"
t=$(date +%s)
"$@" >> "$log" 2>&1
rc=$?
echo "# rc $rc $(($(date +%s) - t))s" >> "$log"
echo "rc $rc  $(($(date +%s) - t))s  $log"
marks=$(grep -aE '^(ok|DIFF|BAD|NG|FAIL|same)\b|same as|runs, .* assertions|gw5a LUT|cycleiv|over budget|within budget|rake aborted|Error[: ]|^differ|^[a-z_]+ +(ok|NG) ' "$log" | tail -40)
if [ -n "$marks" ]; then echo "$marks"; else tail -n 4 "$log"; fi
exit $rc
