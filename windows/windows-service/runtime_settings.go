package main

import (
	"os"

	"go.yaml.in/yaml/v3"
)

func readRuntimeNetworkSettings(paths appPaths) map[string]any {
	settings := runtimeNetworkSettings(readSettings(paths))
	content, err := os.ReadFile(paths.Config)
	if err != nil {
		return settings
	}
	var config struct {
		Tun struct {
			Enable *bool `yaml:"enable"`
		} `yaml:"tun"`
	}
	if yaml.Unmarshal(content, &config) == nil && config.Tun.Enable != nil {
		settings["networkMode"] = "proxy"
		if *config.Tun.Enable {
			settings["networkMode"] = "tun"
		}
	}
	return settings
}

// runtimeNetworkSettings keeps logon sync from applying preferences saved for
// the next service start to the currently running core.
func runtimeNetworkSettings(settings map[string]any) map[string]any {
	current := make(map[string]any, len(settings))
	for key, value := range settings {
		current[key] = value
	}
	if mode, ok := settings["runningNetworkMode"].(string); ok && (mode == "tun" || mode == "proxy") {
		current["networkMode"] = mode
	}
	if bypass, ok := settings["runningBypassLanEnabled"].(bool); ok {
		current["bypassLanEnabled"] = bypass
	}
	return current
}
