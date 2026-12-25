package main

import (
	"fmt"
	"net/http"
	"time"

	"golang.org/x/sys/windows/svc"
)

const (
	pbtAPMResumeSuspend   = 7
	pbtAPMResumeAutomatic = 18
)

type serviceHandler struct{ paths appPaths }

type persistedState struct {
	MihomoPID int    `json:"mihomoPid"`
	Message   string `json:"message,omitempty"`
}

func (h *serviceHandler) Execute(_ []string, requests <-chan svc.ChangeRequest, changes chan<- svc.Status) (bool, uint32) {
	const accepts = svc.AcceptStop | svc.AcceptShutdown | svc.AcceptPowerEvent
	var checkPoint uint32 = 1
	changes <- svc.Status{State: svc.StartPending, CheckPoint: checkPoint, WaitHint: 15000}
	if err := h.paths.ensureDataDirs(); err != nil {
		h.logf("startup failed: %v", err)
		h.writeState(0, redactSensitiveLog(err.Error()))
		return false, 1
	}

	// Keep SCM informed during config validation (up to 60s).
	validateDone := make(chan error, 1)
	go func() {
		validateDone <- validateMihomoConfig(h.paths)
	}()
	heartbeat := time.NewTicker(5 * time.Second)
	var validateErr error
	for waiting := true; waiting; {
		select {
		case validateErr = <-validateDone:
			waiting = false
		case <-heartbeat.C:
			checkPoint++
			changes <- svc.Status{State: svc.StartPending, CheckPoint: checkPoint, WaitHint: 15000}
		}
	}
	heartbeat.Stop()
	if validateErr != nil {
		h.logf("startup failed: %v", validateErr)
		h.writeState(0, redactSensitiveLog(validateErr.Error()))
		return false, 2
	}

	process, err := startMihomo(h.paths)
	if err != nil {
		h.logf("startup failed: %v", err)
		h.writeState(0, redactSensitiveLog(err.Error()))
		return false, 3
	}
	h.logf(
		"mihomo started with PID %d: %q -d %q -f %q",
		process.pid(),
		h.paths.MihomoExe,
		h.paths.DataDir,
		h.paths.Config,
	)
	h.writeState(process.pid(), "")
	changes <- svc.Status{State: svc.Running, Accepts: accepts}

	stopping := false
	backoff := &restartBackoff{}
	var resumeCheck <-chan time.Time
	for {
		select {
		case request := <-requests:
			switch request.Cmd {
			case svc.Interrogate:
				changes <- request.CurrentStatus
			case svc.PowerEvent:
				if request.EventType == pbtAPMResumeAutomatic || request.EventType == pbtAPMResumeSuspend {
					h.logf("system resumed from sleep (event=%d); scheduling core health check", request.EventType)
					resumeCheck = time.After(3 * time.Second)
				}
			case svc.Stop, svc.Shutdown:
				stopping = true
				changes <- svc.Status{State: svc.StopPending}
				if err := process.stop(); err != nil {
					h.logf("stop warning: %v", err)
				}
				h.writeState(0, "")
				h.logf("service stopped")
				changes <- svc.Status{State: svc.Stopped}
				return false, 0
			}
		case <-resumeCheck:
			resumeCheck = nil
			if stopping {
				continue
			}
			settings := runtimeNetworkSettings(readSettings(h.paths))
			isTun := settings["networkMode"] == "tun"
			if isTun || !h.probeControllerHealthy() {
				h.logf("restarting mihomo after sleep/resume to recover network stack (tun=%t)", isTun)
				if err := process.stop(); err != nil {
					h.logf("resume stop warning: %v", err)
				}
				// Drain the exit notification from the intentional restart.
				select {
				case <-process.exit:
				case <-time.After(2 * time.Second):
				}
				if err := validateMihomoConfig(h.paths); err != nil {
					h.logf("resume restart cancelled: %v", err)
					h.writeState(0, redactSensitiveLog(err.Error()))
					return false, 4
				}
				restarted, startErr := startMihomo(h.paths)
				if startErr != nil {
					h.logf("resume restart failed: %v", startErr)
					h.writeState(0, redactSensitiveLog(startErr.Error()))
					return false, 5
				}
				process = restarted
				h.logf("mihomo restarted after resume with PID %d", process.pid())
				h.writeState(process.pid(), "")
			}
		case exitErr := <-process.exit:
			if stopping {
				continue
			}
			delay, allowed := backoff.nextDelay(process.uptime())
			if !allowed {
				msg := fmt.Sprintf("mihomo crashed repeatedly and reached restart limit: %v", exitErr)
				h.logf("%s", msg)
				h.writeState(0, redactSensitiveLog(msg))
				changes <- svc.Status{State: svc.Stopped}
				return false, 6
			}
			h.logf("mihomo exited unexpectedly: %v; restarting in %s", exitErr, delay)
			h.writeState(0, redactSensitiveLog(fmt.Sprintf("mihomo exited: %v", exitErr)))
			timer := time.NewTimer(delay)
			for waiting := true; waiting; {
				select {
				case request := <-requests:
					switch request.Cmd {
					case svc.Interrogate:
						changes <- request.CurrentStatus
					case svc.Stop, svc.Shutdown:
						timer.Stop()
						changes <- svc.Status{State: svc.StopPending}
						h.writeState(0, "")
						changes <- svc.Status{State: svc.Stopped}
						return false, 0
					}
				case <-timer.C:
					waiting = false
				}
			}
			if err := validateMihomoConfig(h.paths); err != nil {
				h.logf("restart cancelled: %v", err)
				h.writeState(0, redactSensitiveLog(err.Error()))
				return false, 4
			}
			process, err = startMihomo(h.paths)
			if err != nil {
				h.logf("restart failed: %v", err)
				h.writeState(0, redactSensitiveLog(err.Error()))
				return false, 5
			}
			h.logf(
				"mihomo restarted with PID %d: %q -d %q -f %q",
				process.pid(),
				h.paths.MihomoExe,
				h.paths.DataDir,
				h.paths.Config,
			)
			h.writeState(process.pid(), "")
		}
	}
}

func (h *serviceHandler) probeControllerHealthy() bool {
	endpoint, secret, err := controllerRequestFromSettings(readSettings(h.paths), coreControllerURL)
	if err != nil {
		return false
	}
	client := &http.Client{Timeout: 3 * time.Second, Transport: &http.Transport{Proxy: nil}}
	defer client.CloseIdleConnections()
	req, err := http.NewRequest(http.MethodGet, endpoint, nil)
	if err != nil {
		return false
	}
	if secret != "" {
		req.Header.Set("Authorization", "Bearer "+secret)
	}
	resp, err := client.Do(req)
	if err != nil {
		return false
	}
	_ = resp.Body.Close()
	return resp.StatusCode == http.StatusOK
}

func (h *serviceHandler) logf(format string, args ...any) {
	if !debugLoggingEnabled(h.paths) {
		return
	}
	_ = h.paths.ensureDataDirs()
	_ = appendBoundedLog(h.paths.ServiceLog, []byte(fmt.Sprintf("%s %s\n", time.Now().Format("2006-01-02 15:04:05"), fmt.Sprintf(format, args...))))
}

func (h *serviceHandler) writeState(pid int, message string) {
	_ = h.paths.ensureDataDirs()
	_ = writeRuntimeState(h.paths, pid, message)
}
