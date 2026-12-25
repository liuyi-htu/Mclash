package main

import (
	"regexp"
	"strings"
)

var (
	redactAuthHeader   = regexp.MustCompile(`(?i)(authorization\s*[:=]\s*(?:bearer|basic)\s+)[^\s"',;]+`)
	redactURLCreds     = regexp.MustCompile(`(https?://|socks5h?://)([^/\s:@]+):([^/\s@]+)@`)
	redactQuerySecrets = regexp.MustCompile(`(?i)([?&](?:token|password|passwd|pwd|secret|key|auth|access_token|api_key)=)[^&\s"'#]+`)
	redactYamlSecrets  = regexp.MustCompile(`(?im)^(\s*(?:secret|password|passwd|uuid|token|private-key)\s*:\s*)(.+?)\s*$`)
	redactJSONSecrets  = regexp.MustCompile(`(?i)("(?:secret|password|passwd|uuid|token|authorization)"\s*:\s*")([^"]*)(")`)
)

func redactSensitiveLog(text string) string {
	if text == "" {
		return text
	}
	redacted := redactAuthHeader.ReplaceAllString(text, "${1}<redacted>")
	redacted = redactURLCreds.ReplaceAllString(redacted, "${1}${2}:<redacted>@")
	redacted = redactQuerySecrets.ReplaceAllString(redacted, "${1}<redacted>")
	redacted = redactJSONSecrets.ReplaceAllString(redacted, "${1}<redacted>${3}")
	redacted = redactYamlSecrets.ReplaceAllStringFunc(redacted, func(match string) string {
		parts := redactYamlSecrets.FindStringSubmatch(match)
		if len(parts) < 3 {
			return match
		}
		val := strings.TrimSpace(strings.Trim(parts[2], `"'`))
		if val == "" {
			return match
		}
		return parts[1] + "<redacted>"
	})
	return redacted
}
