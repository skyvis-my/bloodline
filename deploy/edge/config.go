// Optional process boundary for private, stateless Bloodline workers.
package main

import (
	"context"
	"crypto/sha256"
	"crypto/subtle"
	"errors"
	"fmt"
	"net/http"
	"net/url"
	"os"
	"regexp"
	"strconv"
	"strings"
	"time"

	"github.com/coreos/go-oidc/v3/oidc"
)

type config struct {
	limits                        *isolation
	listen                        string
	workers                       []*url.URL
	timeout                       time.Duration
	capacity, quota               int
	tenant, issuer, audience, key string
}

var identifier = regexp.MustCompile(`^[A-Za-z0-9._:@-]{1,128}$`)

func positive(raw string, fallback, maximum int) (int, error) {
	if raw == "" {
		return fallback, nil
	}
	n, err := strconv.Atoi(raw)
	if err != nil || n < 1 || n > maximum {
		return 0, errors.New("out of range")
	}
	return n, nil
}

func settings(get func(string) string) (config, error) {
	var c config
	number := func(name string, fallback, maximum int) (int, error) {
		raw := get("BLOODLINE_" + name)
		n, err := positive(raw, fallback, maximum)
		if err != nil {
			return 0, fmt.Errorf("invalid BLOODLINE_%s", name)
		}
		return n, nil
	}
	port, err := number("PORT", 18669, 65535)
	if err != nil {
		return c, err
	}
	c.listen = fmt.Sprintf("127.0.0.1:%d", port)
	if c.capacity, err = number("INFLIGHT", 256, 65536); err != nil {
		return c, err
	}
	if c.quota, err = number("PER_SECOND", 1000, 1000000); err != nil {
		return c, err
	}
	ms, err := number("TIMEOUT_MS", 3000, 60000)
	if err != nil {
		return c, err
	}
	c.timeout = time.Duration(ms) * time.Millisecond
	if spec := get("BLOODLINE_ROUTE_LIMITS"); spec != "" {
		c.limits, err = newIsolation(spec)
		if err != nil {
			return c, fmt.Errorf("invalid BLOODLINE_ROUTE_LIMITS: %w", err)
		}
	}
	ports := get("BLOODLINE_WORKERS")
	if ports == "" {
		ports = "18670"
	}
	seen := map[int]bool{port: true}
	for _, p := range strings.Split(ports, ",") {
		n, e := strconv.Atoi(p)
		if e != nil || n < 1 || n > 65535 || seen[n] || len(c.workers) >= 64 {
			return c, errors.New("invalid or duplicate worker port")
		}
		seen[n] = true
		c.workers = append(c.workers, &url.URL{Scheme: "http", Host: fmt.Sprintf("127.0.0.1:%d", n)})
	}
	c.tenant = get("BLOODLINE_TENANT")
	if !identifier.MatchString(c.tenant) {
		return c, errors.New("set BLOODLINE_TENANT")
	}
	c.issuer = get("BLOODLINE_ISSUER")
	c.audience = get("BLOODLINE_AUDIENCE")
	if file := get("BLOODLINE_KEY_FILE"); file != "" {
		data, e := os.ReadFile(file)
		if e != nil {
			return c, errors.New("cannot read key file")
		}
		c.key = strings.TrimSuffix(string(data), "\n")
		if len(c.key) < 32 || len(c.key) > 256 || strings.ContainsAny(c.key, " \t\r\n,") {
			return c, errors.New("invalid API key file")
		}
	}
	if c.issuer != "" || c.audience != "" {
		u, e := url.Parse(c.issuer)
		if e != nil || u.Scheme != "https" || u.Host == "" || u.User != nil || u.RawQuery != "" || u.Fragment != "" || c.audience == "" {
			return c, errors.New("expected HTTPS issuer and audience")
		}
	} else if c.key == "" {
		return c, errors.New("configure an API key file or OIDC issuer and audience")
	}
	return c, nil
}

type verifyToken func(context.Context, string) (string, bool)

func verifier(c config) (verifyToken, error) {
	if c.issuer == "" {
		return nil, nil
	}
	client := &http.Client{Timeout: 5 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	return discover(c, client)
}

func discover(c config, client *http.Client) (verifyToken, error) {
	ctx := oidc.ClientContext(context.Background(), client)
	provider, err := oidc.NewProvider(ctx, c.issuer)
	if err != nil {
		return nil, err
	}
	var meta struct {
		Keys string `json:"jwks_uri"`
	}
	if provider.Claims(&meta) != nil || !strings.HasPrefix(meta.Keys, "https://") {
		return nil, errors.New("expected HTTPS signing keys")
	}
	v := provider.VerifierContext(ctx, &oidc.Config{ClientID: c.audience, SupportedSigningAlgs: []string{oidc.RS256, oidc.ES256}})
	return func(ctx context.Context, raw string) (string, bool) {
		token, err := v.Verify(ctx, raw)
		if err != nil || !identifier.MatchString(token.Subject) {
			return "", false
		}
		var claims struct {
			Tenant string `json:"tenant"`
			Use    string `json:"token_use"`
			Scope  string `json:"scope"`
		}
		if token.Claims(&claims) != nil || claims.Use != "access" || claims.Tenant != c.tenant {
			return "", false
		}
		for _, s := range strings.Fields(claims.Scope) {
			if s == "catalog:access" {
				return token.Subject, true
			}
		}
		return "", false
	}, nil
}

func (c config) authenticate(r *http.Request, verify verifyToken) (string, bool) {
	keys, auth := r.Header.Values("X-Api-Key"), r.Header.Values("Authorization")
	if len(keys) == 1 && len(auth) == 0 && c.key != "" {
		have, want := sha256.Sum256([]byte(keys[0])), sha256.Sum256([]byte(c.key))
		return "service", subtle.ConstantTimeCompare(have[:], want[:]) == 1
	}
	if len(keys) == 0 && len(auth) == 1 && verify != nil {
		scheme, raw, ok := strings.Cut(auth[0], " ")
		if ok && strings.EqualFold(scheme, "Bearer") && raw != "" {
			return verify(r.Context(), raw)
		}
	}
	return "", false
}
