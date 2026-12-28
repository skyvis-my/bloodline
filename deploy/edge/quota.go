package main

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"net"
	"net/http"
	"net/url"
	"os"
	"strings"
	"time"

	"golang.org/x/net/netutil"
)

// Optional single-authority, per-tenant fixed window. All gateways contact the
// same authority. Never retry an uncertain reservation or fall back to local.
type reservation func(context.Context) (int, error)

func quotaTLS() (*tls.Config, error) {
	ca, err := os.ReadFile(os.Getenv("BLOODLINE_QUOTA_CA"))
	if err != nil {
		return nil, err
	}
	roots := x509.NewCertPool()
	if !roots.AppendCertsFromPEM(ca) {
		return nil, errors.New("invalid quota CA")
	}
	cert, err := tls.LoadX509KeyPair(os.Getenv("BLOODLINE_QUOTA_CERT"), os.Getenv("BLOODLINE_QUOTA_KEY"))
	if err != nil {
		return nil, err
	}
	return &tls.Config{MinVersion: tls.VersionTLS13, Certificates: []tls.Certificate{cert}, ClientCAs: roots, RootCAs: roots}, nil
}

func remoteQuota(endpoint, tenant string, client *http.Client) (reservation, error) {
	u, err := url.Parse(endpoint)
	if err != nil || u.Scheme != "https" || u.Host == "" || u.User != nil || u.RawQuery != "" || u.Fragment != "" || u.Path != "" {
		return nil, errors.New("quota URL must be an HTTPS origin")
	}
	return func(ctx context.Context) (int, error) {
		req, err := http.NewRequestWithContext(ctx, "POST", endpoint+"/reserve", nil)
		if err != nil {
			return 0, err
		}
		req.Header.Set("X-Bloodline-Tenant", tenant)
		resp, err := client.Do(req)
		if err != nil {
			return 0, err
		}
		resp.Body.Close()
		if resp.StatusCode != 204 && resp.StatusCode != 429 {
			return 0, errors.New("unexpected quota decision")
		}
		return resp.StatusCode, nil
	}, nil
}

func authority(tenant string, limit int) http.Handler {
	counter := edge{config: config{quota: limit}}
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != "POST" || r.URL.Path != "/reserve" || r.Header.Get("X-Bloodline-Tenant") != tenant {
			w.WriteHeader(403)
			return
		}
		if !counter.allow(time.Now()) {
			w.WriteHeader(429)
			return
		}
		w.WriteHeader(204)
	})
}

func runAuthority(addr string) error {
	tenant := os.Getenv("BLOODLINE_TENANT")
	if !identifier.MatchString(tenant) || strings.TrimSpace(addr) == "" {
		return errors.New("expected quota address and tenant")
	}
	limit, err := positive(os.Getenv("BLOODLINE_PER_SECOND"), 1000, 1000000)
	if err != nil {
		return err
	}
	cfg, err := quotaTLS()
	if err != nil {
		return err
	}
	cfg.ClientAuth = tls.RequireAndVerifyClientCert
	server := &http.Server{Addr: addr, Handler: authority(tenant, limit), TLSConfig: cfg,
		ReadTimeout: 3 * time.Second, WriteTimeout: 3 * time.Second, IdleTimeout: 30 * time.Second, MaxHeaderBytes: 4096}
	listener, err := net.Listen("tcp", addr)
	if err != nil {
		return err
	}
	return server.ServeTLS(netutil.LimitListener(listener, 256), "", "")
}
