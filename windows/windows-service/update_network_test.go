package main

import (
	"context"
	"fmt"
	"io"
	"net"
	"net/http"
	"testing"
	"time"
)

func TestRunningCoreUpdateSendsOriginalHostThroughSOCKS(t *testing.T) {
	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	targets := make(chan string, 1)
	go func() {
		conn, err := listener.Accept()
		if err != nil {
			return
		}
		defer conn.Close()
		_ = conn.SetDeadline(time.Now().Add(3 * time.Second))
		greeting := make([]byte, 3)
		if _, err := io.ReadFull(conn, greeting); err != nil || string(greeting) != "\x05\x01\x00" {
			return
		}
		if _, err := conn.Write([]byte{5, 0}); err != nil {
			return
		}
		header := make([]byte, 5)
		if _, err := io.ReadFull(conn, header); err != nil || string(header[:4]) != "\x05\x01\x00\x03" {
			return
		}
		destination := make([]byte, int(header[4])+2)
		if _, err := io.ReadFull(conn, destination); err != nil {
			return
		}
		targets <- fmt.Sprintf("%s:%d", destination[:len(destination)-2], int(destination[len(destination)-2])*256+int(destination[len(destination)-1]))
		// Reject the connection to check the updater reports proxy failure.
		_, _ = conn.Write([]byte{5, 4, 0, 1, 0, 0, 0, 0, 0, 0})
	}()
	client, err := newCoreUpdateHTTPClient("running", fmt.Sprintf("mixed-port: %d\r\nport: 8080\r\n", listener.Addr().(*net.TCPAddr).Port))
	if err != nil {
		t.Fatal(err)
	}
	defer client.CloseIdleConnections()
	ctx, cancel := context.WithTimeout(context.Background(), 4*time.Second)
	defer cancel()
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, mihomoTestReleaseURL, nil)
	if err != nil {
		t.Fatal(err)
	}
	if response, err := client.Do(request); err == nil {
		response.Body.Close()
		t.Fatal("expected a proxy error")
	}
	select {
	case target := <-targets:
		if target != "api.github.com:443" {
			t.Fatalf("unexpected SOCKS5 target: %s", target)
		}
	default:
		t.Fatal("did not connect to the active SOCKS5 port")
	}
}

const mihomoTestReleaseURL = "https://api.github.com/repos/MetaCubeX/mihomo/releases/latest"

func TestCoreUpdateRouteRequiresKnownStateAndUsablePort(t *testing.T) {
	for _, test := range []struct{ state, config, proxy string }{
		{"running", "socks-port: 17900", "socks5://127.0.0.1:17900"},
		{"running", "{'mixed-port': 17901, port: 8080}", "socks5://127.0.0.1:17901"},
		{"running", "mixed-port: 0\nport: '8080' # HTTP only", "http://127.0.0.1:8080"},
		{"running", "mixed-port: 0", ""},
		{"stopped", "mixed-port: 7890", ""},
		{"not_installed", "mixed-port: 7890", ""},
		{"unknown", "mixed-port: 7890", ""},
	} {
		client, err := newCoreUpdateHTTPClient(test.state, test.config)
		if test.proxy == "" {
			if err == nil {
				t.Errorf("expected an error for %q with %q", test.state, test.config)
			}
			continue
		}
		if err != nil {
			t.Fatal(err)
		}
		request, err := http.NewRequest(http.MethodGet, mihomoTestReleaseURL, nil)
		if err != nil {
			t.Fatal(err)
		}
		proxy, err := client.Transport.(*http.Transport).Proxy(request)
		if err != nil || proxy == nil || proxy.String() != test.proxy {
			t.Errorf("proxy=%v, err=%v, want %s", proxy, err, test.proxy)
		}
	}
}
