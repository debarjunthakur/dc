#!/usr/bin/env bash
# End-to-end timings of the real dc-helper CLI on a ~1M-folder tree (takes a few minutes).
set -eu
N=${1:-1000000}
go build -o /tmp/dc-helper ./cmd/dc-helper
go build -o /tmp/bench ./test/bench
mkdir -p /tmp/perf && cd /tmp/perf
/tmp/bench -n "$N" -keep -dir /tmp/perf | tee /tmp/bench.out
ROOT=$(sed -n 's/^created .* (\(.*\))$/\1/p' /tmp/bench.out)
export DC_ROOTS=$ROOT DC_DATA_DIR=/tmp/perf-data
t() { local s=$(date +%s%N); "$@" >/dev/null 2>&1 || true; echo "$(( ($(date +%s%N) - s) / 1000000 )) ms"; }
echo "--- CLI, no watcher (reads the cache file each time)"
/tmp/dc-helper scan
echo "query exact:    $(t /tmp/dc-helper query src1)"
echo "query prefix:   $(t /tmp/dc-helper query pro)"
echo "complete pre:   $(t /tmp/dc-helper complete pro)"
echo "--- CLI, watcher running (answers from memory over the socket)"
/tmp/dc-helper watch &
for i in $(seq 100); do /tmp/dc-helper service status | grep -q 'answering: true' && break; sleep 0.2; done
echo "query exact:    $(t /tmp/dc-helper query src1)"
echo "query prefix:   $(t /tmp/dc-helper query pro)"
echo "complete pre:   $(t /tmp/dc-helper complete pro)"
echo "query fuzzy:    $(t /tmp/dc-helper query zqx)"
mkdir -p "$ROOT/brand-new-folder"
s=$(date +%s%N); until /tmp/dc-helper query brand-new-folder >/dev/null 2>&1; do sleep 0.02; done
echo "new folder visible after: $(( ($(date +%s%N) - s) / 1000000 )) ms (1M-folder index)"
/tmp/dc-helper status | tail -3; echo "--- watcher.log"; cat /tmp/perf-data/watcher.log
kill %1 2>/dev/null || true
