# Keep the value on fd 3. The pipe carries only the reader PID and completion.
nvram_get() {
    {
        nvram get "$1" >&3 3>&- &
        reader=$!
        # Background jobs ignore terminal interrupts. Stop the reader too.
        trap 'kill -KILL "$reader" 2>/dev/null || :' INT QUIT
        echo "$reader"
        if wait "$reader" 2>/dev/null; then echo ok; else echo failed; fi
    } | {
        IFS= read -r reader || return 1
        if ! IFS= read -r -t 10 result; then
            kill -KILL "$reader" 2>/dev/null || :
            result='timed out'
        fi
        if [ "$result" != ok ]; then
            echo "NVRAM read $result: $1" >&2
            logger -t tailscale-merlin "NVRAM read $result: $1"
            return 1
        fi
    }
} 3>&1

read_mode() {
    sw_mode=$(nvram_get sw_mode) || return 1
    wlc_psta=
    if [ "$sw_mode" = 3 ]; then wlc_psta=$(nvram_get wlc_psta) || return 1; fi
}
