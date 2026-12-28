package main

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"

	"github.com/go-jose/go-jose/v4"
	"github.com/go-jose/go-jose/v4/jwt"
)

func TestDiscovery(t *testing.T) {
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	var issuer string
	idp := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		switch r.URL.Path {
		case "/.well-known/openid-configuration":
			json.NewEncoder(w).Encode(map[string]string{"issuer": issuer, "jwks_uri": issuer + "/keys"})
		case "/keys":
			json.NewEncoder(w).Encode(jose.JSONWebKeySet{Keys: []jose.JSONWebKey{{Key: &key.PublicKey, KeyID: "demo", Use: "sig", Algorithm: "ES256"}}})
		default:
			http.NotFound(w, r)
		}
	}))
	defer idp.Close()
	issuer = idp.URL
	verify, err := discover(config{issuer: issuer, audience: "catalog", tenant: "north"}, idp.Client())
	if err != nil {
		t.Fatal(err)
	}
	signer, err := jose.NewSigner(jose.SigningKey{Algorithm: jose.ES256, Key: key}, (&jose.SignerOptions{}).WithHeader("kid", "demo"))
	if err != nil {
		t.Fatal(err)
	}
	for field, bad := range map[string]any{"": nil, "aud": "other", "tenant": "south", "scope": "read", "token_use": "id", "exp": 1, "iss": "elsewhere", "sub": ""} {
		claims := map[string]any{"iss": issuer, "sub": "member", "aud": "catalog", "tenant": "north", "scope": "catalog:access", "token_use": "access", "exp": time.Now().Add(time.Minute).Unix()}
		if field != "" {
			claims[field] = bad
		}
		raw, err := jwt.Signed(signer).Claims(claims).Serialize()
		if err != nil {
			t.Fatal(err)
		}
		who, ok := verify(context.Background(), raw)
		if ok != (field == "") || ok && who != "member" {
			t.Fatalf("field %q accepted %v", field, ok)
		}
	}
}

func TestAdmission(t *testing.T) {
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/health/ready" {
			return
		}
		if r.Header.Get("X-Bloodline-Subject") != "service" || r.Header.Get("X-Bloodline-Tenant") != "north" || r.Header.Get("X-Api-Key") != "" || r.Header.Get("Cookie") != "" {
			t.Error("unexpected upstream identity")
		}
		w.WriteHeader(201)
	}))
	defer upstream.Close()
	u, _ := url.Parse(upstream.URL)
	c := config{workers: []*url.URL{u, u}, tenant: "north", key: strings.Repeat("a", 32), capacity: 1, quota: 1, timeout: time.Second}
	e := newEdge(c, nil)
	request := func(path string, keys ...string) int {
		r := httptest.NewRequest("GET", path, nil)
		for _, key := range keys {
			r.Header.Add("X-Api-Key", key)
		}
		r.Header.Set("X-Bloodline-Subject", "fake")
		r.Header.Set("Cookie", "demo")
		w := httptest.NewRecorder()
		e.ServeHTTP(w, r)
		return w.Code
	}
	if request("/health/ready") != 503 || request("/health/live") != 200 {
		t.Fatal("health")
	}
	for _, worker := range e.workers {
		worker.probe(context.Background(), upstream.Client())
	}
	if e.pick(0) == e.pick(1) || request("/health/ready") != 200 {
		t.Fatal("balancing")
	}
	if request("/") != 401 || request("/", c.key, c.key) != 401 || request("/", "other") != 401 {
		t.Fatal("authorization")
	}
	large := httptest.NewRequest("POST", "/", nil)
	large.ContentLength = 65537
	large.Header.Set("X-Api-Key", c.key)
	refusal := httptest.NewRecorder()
	e.ServeHTTP(refusal, large)
	if refusal.Code != 413 {
		t.Fatal("body limit must precede quota reservation")
	}
	if request("/", c.key) != 201 || request("/", c.key) != 429 {
		t.Fatal("quota")
	}
	e.slots <- struct{}{}
	if request("/", c.key) != 503 {
		t.Fatal("capacity")
	}
	<-e.slots
	for range 3 {
		e.workers[0].result(false)
	}
	if e.pick(0) != e.workers[1] {
		t.Fatal("circuit")
	}
	e.workers[0].until.Store(1)
	e.workers[0].probe(context.Background(), upstream.Client())
	if e.pick(0) != e.workers[0] {
		t.Fatal("recovery")
	}
	e.draining.Store(true)
	if request("/health/ready") != 503 || request("/", c.key) != 503 {
		t.Fatal("drain")
	}
}

func TestSettings(t *testing.T) {
	for _, port := range []string{"1,1", "0", "18669", "1,65536", "-1", "xyz", "1,2"} {
		values := map[string]string{"BLOODLINE_TENANT": "north", "BLOODLINE_WORKERS": port, "BLOODLINE_ISSUER": "https://example.org", "BLOODLINE_AUDIENCE": "catalog"}
		_, err := settings(func(k string) string { return values[k] })
		if (err == nil) != (port == "1,2") {
			t.Fatal(port, err)
		}
	}
}

func TestSharedWindow(t *testing.T) {
	server := httptest.NewTLSServer(authority("north", 1))
	defer server.Close()
	for _, test := range []struct {
		tenant string
		status int
	}{{"south", 0}, {"north", 204}, {"north", 429}} {
		reserve, err := remoteQuota(server.URL, test.tenant, server.Client())
		if err != nil {
			t.Fatal(err)
		}
		got, err := reserve(context.Background())
		if got != test.status || (err != nil) != (got == 0) {
			t.Fatal(got, err)
		}
	}
	server.Close()
	reserve, _ := remoteQuota(server.URL, "north", server.Client())
	if _, err := reserve(context.Background()); err == nil {
		t.Fatal("unreachable quota service accepted")
	}
}
