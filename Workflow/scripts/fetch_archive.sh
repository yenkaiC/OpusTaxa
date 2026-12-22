#!/usr/bin/env bash
# fetch_archive.sh URL OUT MD5 [CONNECTIONS] [RETRIES] [DELAY]
#
# Download URL to OUT until OUT's md5 equals MD5, resuming whatever is already
# on disk, optionally over several connections at once.
#
#   exit 0  OUT is complete and its checksum matches
#   exit 1  not finished; every byte downloaded so far is kept, so running the
#           same command again carries on from where this one stopped
#
# With CONNECTIONS > 1 and a server that honours byte ranges, the bytes still
# missing from OUT are split into CONNECTIONS chunks, fetched side by side into
# OUT.part.<k>, then appended to OUT in order. The split is written to OUT.plan
# so an interrupted run resumes the same chunks. A partial OUT left by an
# earlier single-connection download is kept as the starting point.
#
# Otherwise it falls back to one resumable connection (curl -C -).

set -uo pipefail

url=$1 out=$2 md5=$3
conns=${4:-4} retries=${5:-20} delay=${6:-120}
plan="$out.plan"

log()  { echo "[fetch $(date '+%F %T')] $*"; }
size() { stat -c %s "$1" 2>/dev/null || echo 0; }
checksum_ok() { [ "$(md5sum "$out" | cut -d' ' -f1)" = "$md5" ]; }
curl_opts=(-fsSL --connect-timeout 60 --speed-limit 1024 --speed-time 600)

# Ask for byte 0 only, to learn the total size and whether ranges work.
# Prints "<status> <total>"; total is empty unless the server answered 206.
probe_once() {
    curl -sSL -r 0-0 -D - -o /dev/null --connect-timeout 60 --max-time 120 "$url" 2>/dev/null \
        | tr -d '\r' \
        | awk '/^HTTP\//              { s = $2; t = "" }
               tolower($1) == "content-range:" { split($3, a, "/"); t = a[2] }
               END { printf "%s %s\n", (s == "" ? "000" : s), (t ~ /^[0-9]+$/ ? t : "") }'
}

# Sets $total (empty = server ignores ranges). Returns 1 only if the server
# could not be reached properly after every retry - in which case nothing on
# disk is touched.
probe_total() {
    local attempt status t
    for attempt in $(seq 1 "$retries"); do
        read -r status t < <(probe_once)
        if [ "$status" = "206" ] && [ -n "$t" ]; then total=$t; return 0; fi
        if [ "$status" = "200" ]; then total=""; return 0; fi
        log "Size probe got HTTP $status; retrying in ${delay}s"
        sleep "$delay"
    done
    return 1
}

# ---------------------------------------------------------------- one stream
single_stream() {
    local attempt rc code
    for attempt in $(seq 1 "$retries"); do
        log "Single connection, attempt $attempt of $retries, resuming at $(size "$out") bytes"
        code=$(curl "${curl_opts[@]}" -C - -w '%{http_code}' -o "$out" "$url") && rc=0 || rc=$?
        # 416: nothing left to fetch, so the file is already full length
        if [ "$rc" -eq 0 ] || [ "$code" = "416" ]; then return 0; fi
        log "Interrupted (curl exit $rc, HTTP $code) at $(size "$out") bytes; retrying in ${delay}s"
        sleep "$delay"
    done
    return 1
}

# ---------------------------------------------------------- several streams
# Chunk k covers bytes [start_k, end_k] of the remote file.
chunk_start() { echo $(( base + $1 * chunk )); }
chunk_end()   { local e=$(( base + ($1 + 1) * chunk - 1 )); [ "$e" -gt $(( total - 1 )) ] && e=$(( total - 1 )); echo "$e"; }

fetch_chunk() {
    local k=$1 part="$out.part.$1" s e want have attempt rc
    s=$(chunk_start "$k"); e=$(chunk_end "$k"); want=$(( e - s + 1 ))
    for attempt in $(seq 1 "$retries"); do
        have=$(size "$part")
        if [ "$have" -eq "$want" ]; then return 0; fi
        if [ "$have" -gt "$want" ]; then
            log "Chunk $k is longer than expected; restarting it"; : > "$part"; have=0
        fi
        curl "${curl_opts[@]}" -r "$(( s + have ))-$e" "$url" >> "$part" && rc=0 || rc=$?
        [ "$(size "$part")" -eq "$want" ] && return 0
        log "Chunk $k interrupted (curl exit $rc) at $(size "$part") of $want bytes; retrying in ${delay}s"
        sleep "$delay"
    done
    return 1
}

multi_stream() {
    local k pids=() failed=0 mon have first

    if [ -f "$plan" ]; then
        read -r ptotal base n < "$plan"
        have=$(size "$out")
        if [ "$ptotal" != "$total" ] || [ "$have" -lt "$base" ]; then
            log "Stale download plan (remote size or local file changed); discarding its chunks"
            rm -f "$plan" "$out".part.*
        fi
    fi

    if [ ! -f "$plan" ]; then
        base=$(size "$out"); n=$conns
        [ "$base" -ge "$total" ] && return 0
        echo "$total $base $n" > "$plan"
        for k in $(seq 0 $(( n - 1 ))); do : > "$out.part.$k"; done
        log "Fetching bytes $base-$(( total - 1 )) of $total over $n connections"
    else
        read -r total base n < "$plan"
        log "Resuming previous plan: bytes $base-$(( total - 1 )) over $n connections"
    fi
    chunk=$(( (total - base + n - 1) / n ))

    # Chunks are deleted only after they have been appended, so the lowest
    # chunk still on disk is where appending stopped. Trim any half-appended
    # tail of OUT back to that chunk's start.
    first=""
    for k in $(seq 0 $(( n - 1 ))); do
        if [ -f "$out.part.$k" ]; then first=$k; break; fi
    done
    if [ -z "$first" ]; then rm -f "$plan"; return 0; fi
    if [ "$(size "$out")" -gt "$(chunk_start "$first")" ]; then
        truncate -s "$(chunk_start "$first")" "$out"
    fi

    # Progress line every 10 minutes
    ( while sleep "${FETCH_PROGRESS_EVERY:-600}"; do
        got=$(size "$out")
        for p in "$out".part.*; do [ -f "$p" ] && got=$(( got + $(size "$p") )); done
        log "Progress: $got of $total bytes"
      done ) &
    mon=$!

    for k in $(seq "$first" $(( n - 1 ))); do
        fetch_chunk "$k" &
        pids+=($!)
    done
    for k in "${pids[@]}"; do wait "$k" || failed=1; done
    kill "$mon" 2>/dev/null; wait "$mon" 2>/dev/null

    if [ "$failed" -ne 0 ]; then
        log "Not every chunk finished; keeping them all for the next run"
        return 1
    fi

    for k in $(seq "$first" $(( n - 1 ))); do
        if ! cat "$out.part.$k" >> "$out" || [ "$(size "$out")" -ne $(( $(chunk_end "$k") + 1 )) ]; then
            log "ERROR: appending chunk $k failed (disk full?); trimming back so the next run can redo it"
            truncate -s "$(chunk_start "$k")" "$out"
            return 1
        fi
        rm -f "$out.part.$k"
    done
    rm -f "$plan"
    log "All chunks assembled"
    return 0
}

# --------------------------------------------------------------------- main
total=""
if ! probe_total; then
    log "ERROR: could not reach the server after $retries attempts; everything on disk is kept"
    exit 1
fi
if [ -n "$total" ]; then
    log "Remote size: $total bytes; on disk: $(size "$out") bytes"
    if [ ! -f "$plan" ] && [ "$(size "$out")" -gt "$total" ]; then
        log "Local file is larger than the remote one; discarding it"
        rm -f "$out"
    fi
else
    log "Server did not report a size for ranged requests; using one connection"
    rm -f "$plan" "$out".part.*
fi

for pass in 1 2; do
    if [ -n "$total" ] && [ "$conns" -gt 1 ]; then
        multi_stream || exit 1
    else
        single_stream || exit 1
    fi

    if checksum_ok; then
        log "Archive complete, checksum verified"
        exit 0
    fi
    log "Archive is full length but its checksum is wrong (expected $md5); discarding it"
    rm -f "$out" "$plan" "$out".part.*
done

log "ERROR: checksum still wrong after a fresh download. Check singlem_archive_md5 against the Zenodo record."
exit 1
