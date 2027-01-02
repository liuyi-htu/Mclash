package main

import (
	"context"
	"fmt"
	"net"
	"net/http"
	"net/url"
	"strconv"
	"time"

	"go.yaml.in/yaml/v3"
)

func configProxyPort(content string, names ...string) int {
	var config struct {
		Mixed any `yaml:"mixed-port"`
		SOCKS any `yaml:"socks-port"`
		HTTP  any `yaml:"port"`
	}
	if err := yaml.Unmarshal([]byte(content), &config); err != nil {
		return 0
	}
	ports := map[string]any{"mixed-port": config.Mixed, "socks-port": config.SOCKS, "port": config.HTTP}
	for _, name := range names {
		port, err := strconv.Atoi(fmt.Sprint(ports[name]))
		if err == nil && port > 0 && port <= 65535 {
			return port
		}
	}
	return 0
}

func newCoreUpdateHTTPClient(state, config string) (*http.Client, error) {
	return newCoreUpdateHTTPClientWithMode(state, config, false)
}

func newCoreUpdateHTTPClientWithMode(state, config string, useDirect bool) (*http.Client, error) {
	transport := http.DefaultTransport.(*http.Transport).Clone()
	dialer := &net.Dialer{Timeout: 30 * time.Second, KeepAlive: 30 * time.Second}
	transport.DialContext = func(ctx context.Context, _, address string) (net.Conn, error) {
		return dialer.DialContext(ctx, "tcp4", address)
	}
	transport.TLSHandshakeTimeout = 60 * time.Second
	transport.ResponseHeaderTimeout = 60 * time.Second
	switch state {
	case "running":
		if useDirect {
			transport.Proxy = nil
			return &http.Client{Transport: transport}, nil
		}
		scheme := "socks5"
		port := configProxyPort(config, "mixed-port", "socks-port")
		if port == 0 {
			scheme = "http"
			port = configProxyPort(config, "port")
		}
		if port == 0 {
			return nil, fmt.Errorf("运行配置缺少有效的本机代理端口")
		}
		transport.Proxy = http.ProxyURL(&url.URL{
			Scheme: scheme,
			Host:   net.JoinHostPort("127.0.0.1", strconv.Itoa(port)),
		})
	case "stopped", "not_installed":
		transport.Proxy = nil
	default:
		return nil, fmt.Errorf("代理状态不可用，请稍后重试")
	}
	return &http.Client{Transport: transport}, nil
}
