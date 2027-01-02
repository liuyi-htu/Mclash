package com.liuyihtu.mclash

import java.io.File

/** Small shell owner: blocks in wait; only explicit controls interrupt the wait. */
internal object RootSupervisor {
    const val PROTOCOL = "2"

    fun script(
        directory: File,
        core: File,
        appUid: Int,
        tun: Boolean,
        ipv6: Boolean,
        connection: CoreConnectionSettings = CoreConnectionSettings(),
        supportsControlApi: Boolean = true,
    ): String {
        val home = RootShell.quote(directory.absolutePath)
        val controllerCheck = if (supportsControlApi) {
            " && awk '\$2 ~ /:${connection.port.toString(16).uppercase().padStart(4, '0')}\$/ && \$4 == \"0A\" {found=1} END {exit !found}' /proc/net/tcp /proc/net/tcp6"
        } else {
            ""
        }
        return """
            #!/system/bin/sh
            set -eu
            umask 077
            cd $home
            [ "${'$'}(id -u)" = 0 ] || exit 1
            daemon_log() {
                printf '%s %-5s %s\n' "${'$'}(date '+%Y-%m-%d %H:%M:%S')" "${'$'}1" "${'$'}2" || true
                return 0
            }
            ${RootProcessIdentity.functions()}
            # Break the Android UID process-group/freezer dependency before any fork.
            # Root managers differ in cgroup version and mount point. Fail closed if
            # still in the app's group; setsid alone is not sufficient.
            if grep -qE '/uid_$appUid(/|${'$'})' /proc/self/cgroup; then
                for tasks in /sys/fs/cgroup/cgroup.procs /dev/freezer/cgroup.procs /dev/freezer/tasks /sys/fs/cgroup/freezer/tasks /acct/cgroup.procs; do
                    [ ! -w "${'$'}tasks" ] || { echo ${'$'}${'$'} > "${'$'}tasks"; } 2>/dev/null || true
                done
                ! grep -qE '/uid_$appUid(/|${'$'})' /proc/self/cgroup || { daemon_log error 'failed to detach from app cgroup'; exit 1; }
            fi
            cleanup_rules=${'$'}(cat ./cleanup.sh)
            mkdir ./daemon.lock || { daemon_log error 'daemon lock already held'; exit 1; }
            core_pid=''; core_stamp=''; sharing_pid=''; logger_pid=''
            control_pending=0; stop_requested=0; phase_ready=0; control_busy=1; cleaned=0
            publish() {
                printf '%s\n' "${'$'}1" > ./ready.tmp
                chown $appUid:$appUid ./ready.tmp
                mv -f ./ready.tmp ./ready
            }
            stop_child() {
                child=${'$'}1; stamp=${'$'}2; expected=${'$'}3; group=${'$'}{4:-0}
                [ -n "${'$'}child" ] || return 0
                matches_child() {
                    same_process "${'$'}child" "${'$'}stamp" || return 1
                    # Direct-child identity also covers the brief fork-before-exec
                    # window (including a logger waiting to open its FIFO).
                    IFS= read -r child_stat < /proc/"${'$'}child"/stat || return 1
                    child_tail=${'$'}{child_stat##*) }; set -- ${'$'}child_tail
                    [ "${'$'}2" = "${'$'}${'$'}" ] || return 1
                    child_args=${'$'}(timeout -s KILL 1 tr '\000' '\n' < /proc/"${'$'}child"/cmdline) || return 1
                    printf '%s\n' "${'$'}child_args" | grep -F -x -e "${'$'}expected" -e ${RootShell.quote(File(directory, "supervisor.sh").absolutePath)} >/dev/null
                }
                if matches_child; then
                    target=${'$'}child
                    [ "${'$'}group" = 0 ] || target=-${'$'}child
                    kill -TERM "${'$'}target" 2>/dev/null || true
                    # After signalling, only compare the captured UID/start tick.
                    # Reading a dying Android process's cmdline can stall in tr.
                    n=0
                    while same_process "${'$'}child" "${'$'}stamp" && [ "${'$'}n" -lt 30 ]; do
                        sleep 0.1; n=${'$'}((n + 1))
                    done
                    ! same_process "${'$'}child" "${'$'}stamp" || kill -KILL "${'$'}target" 2>/dev/null || true
                    wait "${'$'}child" 2>/dev/null || true
                fi
            }
            stop_sharing() {
                if [ -n "${'$'}sharing_pid" ]; then
                    stop_child "${'$'}sharing_pid" "${'$'}sharing_stamp" ./sharing-watch.sh 1
                    sharing_pid=''
                fi
                return 0
            }
            apply_sharing() {
                stop_sharing
                timeout -s KILL 20 /system/bin/sh ./hotspot-monitor.sh || return 1
                IFS= read -r enabled < ./sharing.policy || enabled=0
                selected=${'$'}(sed '1d' ./sharing.policy)
                if [ "${'$'}enabled" = 1 ] && [ -n "${'$'}selected" ]; then
                    setsid /system/bin/sh ./sharing-watch.sh >> ./supervisor.log 2>&1 &
                    sharing_pid=${'$'}!; sharing_stamp=${'$'}(proc_stamp "${'$'}sharing_pid")
                    printf '%s %s\n' "${'$'}sharing_pid" "${'$'}sharing_stamp" > ./sharing.identity.tmp
                    mv ./sharing.identity.tmp ./sharing.identity
                    daemon_log info 'hotspot sharing enabled'
                fi
                # A queued USR1 can interrupt the final log command while the
                # first control is still busy. Only the actual policy command
                # above is allowed to report failure, not the trap/wait status.
                return 0
            }
            cleanup_routes() {
                cleaned=0
                for backoff in 0 1 2 4; do
                    [ "${'$'}backoff" = 0 ] || sleep "${'$'}backoff"
                    if timeout -s KILL 10 /system/bin/sh -c "${'$'}cleanup_rules"; then cleaned=1; return 0; fi
                done
                return 1
            }
            cleanup() {
                trap - EXIT
                trap '' HUP INT TERM USR1
                publish stopping || true
                stop_sharing
                if [ "${'$'}cleaned" != 1 ]; then cleanup_routes || true; fi
                stop_child "${'$'}core_pid" "${'$'}core_stamp" ${RootShell.quote(core.absolutePath)}
                ${if (tun) "ip link del dev mclash0 2>/dev/null || true" else ""}
                if [ -n "${'$'}logger_pid" ]; then stop_child "${'$'}logger_pid" "${'$'}logger_stamp" ./log-writer.sh; fi
                rm -f ./log.pipe
                rmdir ./daemon.lock || true
                if [ -d ./ruleset ] && [ ! -L ./ruleset ]; then
                    find ./ruleset -type l -delete 2>/dev/null || true
                    chown -R $appUid:$appUid ./ruleset 2>/dev/null || true
                    chmod 0755 ./ruleset 2>/dev/null || true
                    find ./ruleset -type f ! -type l -exec chmod 0644 {} + 2>/dev/null || true
                    ctx=${'$'}(ls -Zd . 2>/dev/null | awk '{print ${'$'}1}')
                    case "${'$'}ctx" in *:*:*) chcon -R "${'$'}ctx" ./ruleset 2>/dev/null || true ;; esac
                fi
                if [ "${'$'}cleaned" = 1 ]; then publish stopped; else publish cleanup_failed; fi
            }
            dispatch_controls() {
                [ "${'$'}phase_ready" = 1 ] && [ "${'$'}control_busy" = 0 ] || return 0
                control_busy=1
                while [ "${'$'}control_pending" = 1 ] || [ "${'$'}stop_requested" = 1 ]; do
                    control_pending=0
                    if [ "${'$'}stop_requested" = 1 ]; then
                        stop_requested=0
                        stop_sharing
                        publish stopping
                        daemon_log info 'stop requested, cleaning up rules'
                        if cleanup_routes; then
                            daemon_log info 'rules cleaned, daemon exiting'
                            exit 0
                        fi
                        daemon_log error 'failed to clean up routing rules'
                        publish cleanup_failed
                        core_alive || exit 1
                    else
                        apply_sharing || { daemon_log error 'failed to apply hotspot sharing policy'; exit 1; }
                        daemon_log info 'hotspot sharing updated'
                    fi
                done
                control_busy=0
                # A signal during the last loop test may have queued work while
                # busy. Drain it before returning; idle signals dispatch directly.
                if [ "${'$'}control_pending" = 1 ] || [ "${'$'}stop_requested" = 1 ]; then dispatch_controls; fi
                return 0
            }
            request_stop() {
                [ "${'$'}phase_ready" = 1 ] || exit 0
                stop_requested=1; control_pending=1
                dispatch_controls
            }
            request_sharing() { control_pending=1; dispatch_controls; }
            trap cleanup EXIT
            trap request_stop HUP INT TERM
            trap request_sharing USR1
            echo ${'$'}${'$'} > ./supervisor.pid.tmp
            proc_stamp ${'$'}${'$'} > ./supervisor.stamp.tmp
            chown $appUid:$appUid ./supervisor.pid.tmp ./supervisor.stamp.tmp
            mv ./supervisor.pid.tmp ./supervisor.pid
            mv ./supervisor.stamp.tmp ./supervisor.stamp
            publish starting
            daemon_log info 'daemon started (mode=${if (tun) "tun" else "tproxy"}, ipv6=$ipv6)'
            ${if (tun) "! ip link show dev mclash0 >/dev/null 2>&1 || { daemon_log error 'tun interface mclash0 is already in use'; exit 1; }" else ""}
            rm -f ./log.pipe
            mkfifo ./log.pipe
            /system/bin/sh ./log-writer.sh < ./log.pipe &
            logger_pid=${'$'}!; logger_stamp=${'$'}(proc_stamp "${'$'}logger_pid")
            printf '%s %s\n' "${'$'}logger_pid" "${'$'}logger_stamp" > ./logger.identity.tmp
            mv ./logger.identity.tmp ./logger.identity
            umask 022
            ${RootShell.quote(core.absolutePath)} -d $home -f ${RootShell.quote(File(directory, "runtime.yaml").absolutePath)} > ./log.pipe 2>&1 &
            core_pid=${'$'}!; core_stamp=${'$'}(proc_stamp "${'$'}core_pid")
            umask 077
            daemon_log info "core process launched (pid=${'$'}core_pid)"
            echo "${'$'}core_pid" > ./core.pid
            echo "${'$'}core_stamp" > ./core.stamp
            chown $appUid:$appUid ./core.pid ./core.stamp
            owner_alive() { return 0; }
            core_alive() { same_process "${'$'}core_pid" "${'$'}core_stamp"; }
            listener_ready() {
                ${if (tun) "ip link show dev mclash0 >/dev/null 2>&1" else "awk '${'$'}2 ~ /:${connection.mixedPort.toString(16).uppercase().padStart(4, '0')}${'$'}/ && ${'$'}4 == \"0A\" {found=1} END {exit !found}' /proc/net/tcp /proc/net/tcp6"}$controllerCheck
            }
            n=0
            while ! listener_ready; do
                core_alive || { daemon_log error 'core exited during startup'; exit 1; }
                [ "${'$'}n" -lt 900 ] || { daemon_log error 'timed out waiting for core listener'; exit 1; }
                sleep 0.1; n=${'$'}((n + 1))
            done
            daemon_log info 'core listener ready (${if (tun) "dev=mclash0" else "port=${connection.mixedPort}"})'
            echo ready > ./ports-ready
            ${if (ipv6) RootCoreProcess.ipv6ListenerCheck(tun) else ""}
            ${if (tun) "echo 0 > /proc/sys/net/ipv4/conf/mclash0/rp_filter" else ""}
            timeout 30 /system/bin/sh ./install.sh
            daemon_log info 'routing rules applied'
            apply_sharing
            phase_ready=1
            publish ready
            daemon_log info 'daemon ready'
            control_busy=0
            dispatch_controls
            while :; do
                # No sleep or process probes in standby. Controls are dispatched
                # by traps, even if they arrive immediately before entering wait.
                if wait "${'$'}core_pid"; then core_exit=0; else core_exit=${'$'}?; fi
                if ! core_alive; then
                    daemon_log error "core exited (code=${'$'}core_exit)"
                    exit "${'$'}core_exit"
                fi
                dispatch_controls
            done
        """.trimIndent() + "\n"
    }

    /** No worker at all when disabled; netlink plus a sharing-only 60s fallback. */
    fun sharingWatcher(): String = RootProcessIdentity.functions() + """
        set -eu
        umask 077
        ip_pid=''; fallback_pid=''
        cleanup_watch() {
            trap - EXIT HUP INT TERM
            [ -z "${'$'}ip_pid" ] || kill "${'$'}ip_pid" 2>/dev/null || true
            [ -z "${'$'}fallback_pid" ] || kill "${'$'}fallback_pid" 2>/dev/null || true
            [ -z "${'$'}ip_pid" ] || wait "${'$'}ip_pid" 2>/dev/null || true
            [ -z "${'$'}fallback_pid" ] || wait "${'$'}fallback_pid" 2>/dev/null || true
            rm -f ./sharing.events
        }
        trap cleanup_watch EXIT
        trap 'exit 0' HUP INT TERM
        rm -f ./sharing.events
        mkfifo ./sharing.events
        exec 3<> ./sharing.events
        ip monitor link address route >&3 2>/dev/null &
        ip_pid=${'$'}!
        (
            sleeper=''
            trap '[ -z "${'$'}sleeper" ] || kill "${'$'}sleeper" 2>/dev/null || true; exit 0' HUP INT TERM
            while :; do
                sleep 60 & sleeper=${'$'}!
                wait "${'$'}sleeper" || exit 0
                printf 'fallback\n' >&3
            done
        ) &
        fallback_pid=${'$'}!
        IFS= read -r owner_pid < ./supervisor.pid
        IFS= read -r owner_stamp < ./supervisor.stamp
        while IFS= read -r event <&3; do
            same_process "${'$'}owner_pid" "${'$'}owner_stamp" || exit 0
            timeout -s KILL 20 /system/bin/sh ./hotspot-monitor.sh || printf '%s %-5s %s\n' "${'$'}(date '+%Y-%m-%d %H:%M:%S')" warn 'hotspot sharing update failed, will retry'
            case "${'$'}event" in
                fallback|*mclash0*) ;;
                *default*|*Deleted*|*REPLACE*|*link*)
                    [ ! -f ./network-recover.sh ] || timeout -s KILL 10 /system/bin/sh ./network-recover.sh || true
                    ;;
            esac
        done
    """.trimIndent() + "\n"

    /** Event-driven recovery after upstream route/link changes (flushes DNS + closes stale conns). */
    fun networkRecoverScript(
        tun: Boolean,
        connection: CoreConnectionSettings = CoreConnectionSettings(),
        supportsControlApi: Boolean = true,
    ): String {
        val host = connection.host
        val port = connection.port
        val escapedSecret = RootShell.quote(connection.secret)
        val escapedHost = RootShell.quote(if (host.contains(':')) "[$host]" else host)
        val apiFlushBlock = if (!supportsControlApi) "" else """
            if command -v toybox >/dev/null 2>&1; then
                secret=${escapedSecret}
                host=${escapedHost}
                send_req() {
                    method=${'$'}1; path=${'$'}2
                    if [ -n "${'$'}secret" ]; then
                        printf '%s %s HTTP/1.0\r\nHost: %s\r\nAuthorization: Bearer %s\r\n\r\n' "${'$'}method" "${'$'}path" "${'$'}host" "${'$'}secret"
                    else
                        printf '%s %s HTTP/1.0\r\nHost: %s\r\n\r\n' "${'$'}method" "${'$'}path" "${'$'}host"
                    fi | timeout -s KILL 3 toybox nc -w 2 ${RootShell.quote(host)} $port >/dev/null 2>&1 || true
                }
                send_req POST /cache/dns/flush
                send_req DELETE /connections
            fi"""
        return """
            #!/system/bin/sh
            set -u
            umask 077
            sig=${'$'}(
                { ip -4 route show table all 2>/dev/null; ip -6 route show table all 2>/dev/null; } |
                    grep '^default ' | grep -v 'mclash0' | sort -u
            )
            if [ -f ./upstream.sig ] && [ "${'$'}(cat ./upstream.sig 2>/dev/null)" = "${'$'}sig" ]; then
                exit 0
            fi
            printf '%s\n' "${'$'}sig" > ./upstream.sig.tmp && mv -f ./upstream.sig.tmp ./upstream.sig
            ${if (tun) "[ ! -w /proc/sys/net/ipv4/conf/mclash0/rp_filter ] || echo 0 > /proc/sys/net/ipv4/conf/mclash0/rp_filter 2>/dev/null || true" else ""}
$apiFlushBlock
            exit 0
        """.trimIndent() + "\n"
    }

    fun orphanHelper(directory: File, role: String): String {
        require(role in setOf("sharing", "logger"))
        return RootProcessIdentity.functions() + """
        set -eu
        cd ${RootShell.quote(directory.absolutePath)}
        for role in ${RootShell.quote(role)}; do
            [ -r "./${'$'}role.identity" ] || continue
            IFS=' ' read -r pid stamp < "./${'$'}role.identity" || continue
            case "${'$'}role" in sharing) expected=./sharing-watch.sh;; logger) expected=./log-writer.sh;; esac
            owned_helper() {
                same_process "${'$'}pid" "${'$'}stamp" &&
                [ "${'$'}(readlink /proc/"${'$'}pid"/cwd)" = "${'$'}(readlink -f ${RootShell.quote(directory.absolutePath)})" ] &&
                timeout -s KILL 1 tr '\000' '\n' < /proc/"${'$'}pid"/cmdline | grep -F -x "${'$'}expected" >/dev/null
            }
            owned_helper || continue
            target=${'$'}pid
            if [ "${'$'}role" = sharing ]; then
                IFS= read -r stat_line < /proc/"${'$'}pid"/stat
                stat_tail=${'$'}{stat_line##*) }; set -- ${'$'}stat_tail
                [ "${'$'}4" = "${'$'}pid" ] || { printf '%s %-5s %s\n' "${'$'}(date '+%Y-%m-%d %H:%M:%S')" error 'sharing monitor session identity mismatch'; exit 1; }
                target=-${'$'}pid
            fi
            kill -TERM "${'$'}target" 2>/dev/null || true
            n=0
            while same_process "${'$'}pid" "${'$'}stamp" && [ "${'$'}n" -lt 30 ]; do sleep .1; n=${'$'}((n + 1)); done
            ! same_process "${'$'}pid" "${'$'}stamp" || kill -KILL "${'$'}target" 2>/dev/null || true
            n=0
            while same_process "${'$'}pid" "${'$'}stamp" && [ "${'$'}n" -lt 20 ]; do sleep .1; n=${'$'}((n + 1)); done
            ! same_process "${'$'}pid" "${'$'}stamp" || { printf '%s %-5s %s\n' "${'$'}(date '+%Y-%m-%d %H:%M:%S')" error 'failed to stop stale monitor process'; exit 1; }
        done
    """.trimIndent() + "\n"

    }

    /** Blocks on the core's pipe; rotation is triggered by bytes written, not time. */
    fun logWriter(): String = """
        set -eu
        LC_ALL=C; export LC_ALL
        bytes=0
        while IFS= read -r line || [ -n "${'$'}line" ]; do
            printf '%s\n' "${'$'}line" >> ./core.log
            bytes=${'$'}((bytes + ${'$'}{#line} + 1))
            if [ "${'$'}bytes" -gt ${DebugLogLimits.MAX_BYTES} ]; then
                /system/bin/sh ./log-maintenance.sh
                bytes=${DebugLogLimits.KEEP_BYTES}
            fi
        done
    """.trimIndent() + "\n"
}
