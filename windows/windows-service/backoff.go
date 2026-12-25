package main

import "time"

var crashRestartDelays = []time.Duration{
	2 * time.Second,
	5 * time.Second,
	15 * time.Second,
}

const crashResetUptime = 2 * time.Minute

type restartBackoff struct {
	failures int
}

// nextDelay returns the wait duration before the next restart and whether
// restarting is still permitted. If the process ran for at least crashResetUptime,
// the failure counter resets first.
func (b *restartBackoff) nextDelay(uptime time.Duration) (time.Duration, bool) {
	if uptime >= crashResetUptime {
		b.failures = 0
	}
	if b.failures >= len(crashRestartDelays) {
		return 0, false
	}
	delay := crashRestartDelays[b.failures]
	b.failures++
	return delay, true
}
