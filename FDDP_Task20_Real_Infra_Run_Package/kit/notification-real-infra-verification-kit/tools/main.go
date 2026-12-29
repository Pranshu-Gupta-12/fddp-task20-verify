// nskit — helper for verify-notification-real-infra.sh, the Task 20
// real-infrastructure kit (NS-81 to NS-85, supplementary S-1 to S-6).
//
// It is NOT part of the repository and never runs inside a service under
// test. It provides the kit's test-side tools:
//
//	gen-pki <priv-dir> <mailpit-tls-dir>
//	    Ephemeral kit CA (its private key never leaves memory), a receiver
//	    certificate (SAN 127.0.0.1, localhost), a Mailpit certificate (SAN
//	    mailpit), an UNTRUSTED CA + receiver certificate (S-2) and the
//	    notification keyring key. Private material goes to <priv-dir> (the
//	    runner's tmpfs); only the Mailpit key pair and the CA certificate go
//	    to <mailpit-tls-dir>, followed by a "ready" marker.
//	oidc <addr> <issuer> <client-id> <token-dir> <name:tenant:role>...
//	    Local test-only OIDC issuer (discovery + JWKS, RS256); writes one
//	    token file per <name> (0600). Mirrors the Task 19 audit kit issuer.
//	https-receiver <addr> <cert> <key> <requests.jsonl> <control.json> <marker-file>
//	    Standalone TLS (>= 1.2) webhook receiver (net/http
//	    Server.ListenAndServeTLS, not httptest). Each request is appended to
//	    requests.jsonl ON RECEIPT (before any scripted delay). control.json
//	    is re-read per request: {"delay_ms": N, "plans": {"/path": [503, 200]}}
//	    (plans apply to non-test deliveries only, in order; then 200).
//	    The response body is a random marker (written to <marker-file>) so
//	    the log scan (S-6) can prove response bodies are never logged.
//	webhook-report <requests.jsonl> <path|*> <secret-file|-> <tolerance-s>
//	    One line per request: headers, TLS version, the 16 body keys, and
//	    the signature checked with the SHIPPED delivery.VerifySignature over
//	    the raw body at the time of receipt.
//	mailpit-probe <smtp-host:port> <tls-server-name> <ca-file> <api-base>
//	    Runtime capability probe of the real Mailpit: STARTTLS advertised,
//	    MAIL before STARTTLS refused (530), STARTTLS verified against the
//	    kit CA, REST API answering.
//	starttls-refusal-check
//	    The SHIPPED delivery.Mailer with RequireSTARTTLS=true against a
//	    loopback SMTP listener that does not offer STARTTLS: must refuse
//	    (smtp_starttls_unavailable) without sending MAIL FROM.
//	mailpit-export <api-base> <out.jsonl>
//	    Every message held by Mailpit (REST API: /api/v1/messages and
//	    /api/v1/message/{ID}/raw), parsed, one JSON object per line.
//	mailpit-count <api-base>
//	mail-report <export.jsonl>
//	    Redacted per-message lines (recipient and sender as SHA-256 only; a
//	    verification code is reported as present, never printed).
//	extract-code <export.jsonl> <recipient> <out-file>
//	    Writes the newest verification code sent to <recipient> to
//	    <out-file> (0600, tmpfs); prints only the number found.
//	consume-dispatch <brokers> <timeout-s>
//	    Reads notifications.dispatch from the start up to the end offsets
//	    observed at start; per record: key check (delivery.DispatchRecordKey),
//	    event-id check (delivery.DispatchEventID) and the ids-only check.
//	topic-describe <brokers> <topic>        exists=true partitions=N rf=M | exists=false
//	group-lag <brokers> <group> <topic>     lag=N
//	json-get <file> <dotted.key>            value of one JSON field
//	json-keys <file> <dotted.key|.>         sorted keys of one JSON object
//	kfake <host:port>                       in-memory broker: KIT SELF-TEST ONLY
//	provider-receiver, provider-report, conn-watch: r13, Task 21 Tier R (see provider.go)
//
// Nothing here prints a secret, a token, a code, a recipient or a key.
package main

import (
	"bufio"
	"bytes"
	"context"
	"crypto"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"math/big"
	"mime/quotedprintable"
	"net"
	"net/http"
	"net/mail"
	"net/smtp"
	"net/textproto"
	"os"
	"os/signal"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"

	delivery "github.com/feature-drift-platform/packages/notification-delivery"
	ev "github.com/feature-drift-platform/workers/notification-dispatch-worker/gen/eventsv1"
	"github.com/twmb/franz-go/pkg/kadm"
	"github.com/twmb/franz-go/pkg/kfake"
	"github.com/twmb/franz-go/pkg/kgo"
	"google.golang.org/protobuf/proto"
)

// DispatchTopic is fixed by the approved scope (§7.3).
const DispatchTopic = "notifications.dispatch"

func die(format string, args ...any) {
	fmt.Fprintf(os.Stderr, "nskit: "+format+"\n", args...)
	os.Exit(1)
}

func need(a []string, n int, usage string) {
	if len(a) < n {
		die("usage: nskit %s", usage)
	}
}

func main() {
	if len(os.Args) < 2 {
		die("usage: nskit <command> ... (see the source header)")
	}
	a := os.Args[2:]
	switch os.Args[1] {
	case "gen-pki":
		need(a, 2, "gen-pki <priv-dir> <mailpit-tls-dir>")
		genPKI(a[0], a[1])
	case "oidc":
		need(a, 5, "oidc <addr> <issuer> <client-id> <token-dir> <name:tenant:role>...")
		oidc(a[0], a[1], a[2], a[3], a[4:])
	case "https-receiver":
		need(a, 6, "https-receiver <addr> <cert> <key> <requests.jsonl> <control.json> <marker-file>")
		receiver(a[0], a[1], a[2], a[3], a[4], a[5])
	case "webhook-report":
		need(a, 4, "webhook-report <requests.jsonl> <path|*> <secret-file|-> <tolerance-s>")
		webhookReport(a[0], a[1], a[2], atoi(a[3]))
	case "mailpit-probe":
		need(a, 4, "mailpit-probe <smtp-host:port> <tls-server-name> <ca-file> <api-base>")
		mailpitProbe(a[0], a[1], a[2], a[3])
	case "starttls-refusal-check":
		starttlsRefusal()
	case "mailpit-export":
		need(a, 2, "mailpit-export <api-base> <out.jsonl>")
		mailpitExport(a[0], a[1])
	case "mailpit-count":
		need(a, 1, "mailpit-count <api-base>")
		var l msgList
		getJSON(strings.TrimRight(a[0], "/")+"/api/v1/messages?limit=1", &l)
		fmt.Printf("total=%d\n", l.Total)
	case "mail-report":
		need(a, 1, "mail-report <export.jsonl>")
		mailReport(a[0])
	case "extract-code":
		need(a, 3, "extract-code <export.jsonl> <recipient> <out-file>")
		extractCode(a[0], a[1], a[2])
	case "consume-dispatch":
		need(a, 2, "consume-dispatch <brokers> <timeout-s>")
		consumeDispatch(a[0], atoi(a[1]))
	case "topic-describe":
		need(a, 2, "topic-describe <brokers> <topic>")
		topicDescribe(a[0], a[1])
	case "group-lag":
		need(a, 3, "group-lag <brokers> <group> <topic>")
		groupLag(a[0], a[1], a[2])
	case "json-get":
		need(a, 2, "json-get <file> <dotted.key>")
		v, ok := jsonPath(a[0], a[1])
		if !ok {
			os.Exit(1)
		}
		switch t := v.(type) {
		case string:
			fmt.Println(t)
		default:
			b, _ := json.Marshal(t)
			fmt.Println(string(b))
		}
	case "json-keys":
		need(a, 2, "json-keys <file> <dotted.key|.>")
		v, ok := jsonPath(a[0], a[1])
		m, isObj := v.(map[string]any)
		if !ok || !isObj {
			os.Exit(1)
		}
		keys := make([]string, 0, len(m))
		for k := range m {
			keys = append(keys, k)
		}
		sort.Strings(keys)
		fmt.Println(strings.Join(keys, ","))
	case "kfake":
		need(a, 1, "kfake <host:port>")
		runKfake(a[0])
	case "provider-receiver": // r13, Task 21 Tier R (provider.go)
		need(a, 5, "provider-receiver <addr> <cert> <key> <requests.jsonl> <control.json>")
		providerReceiver(a[0], a[1], a[2], a[3], a[4])
	case "provider-report":
		need(a, 5, "provider-report <requests.jsonl> <slack|pagerduty> <expect-file> <sentinels-file> <routing-key-file|->")
		providerReport(a[0], a[1], a[2], a[3], a[4])
	case "conn-watch":
		need(a, 1, "conn-watch <out-file> <allowed-host>...")
		connWatch(a[0], a[1:])
	default:
		die("unknown command %q", os.Args[1])
	}
}

func atoi(s string) int {
	n, err := strconv.Atoi(s)
	if err != nil {
		die("not a number: %q", s)
	}
	return n
}

func waitSignal() {
	ch := make(chan os.Signal, 1)
	signal.Notify(ch, syscall.SIGINT, syscall.SIGTERM)
	<-ch
}

func b64(b []byte) string { return base64.RawURLEncoding.EncodeToString(b) }

func writeFile(path string, data []byte, mode os.FileMode) {
	if err := os.WriteFile(path, data, mode); err != nil {
		die("write %s: %v", filepath.Base(path), err)
	}
	if err := os.Chmod(path, mode); err != nil {
		die("chmod %s: %v", filepath.Base(path), err)
	}
}

// ---------------------------------------------------------------- PKI ---

type issued struct {
	cert *x509.Certificate
	der  []byte
	key  *ecdsa.PrivateKey
}

func serial() *big.Int {
	n, err := rand.Int(rand.Reader, new(big.Int).Lsh(big.NewInt(1), 120))
	if err != nil {
		die("serial: %v", err)
	}
	return n
}

func newKey() *ecdsa.PrivateKey {
	k, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		die("key: %v", err)
	}
	return k
}

func newCA(cn string) issued {
	k := newKey()
	now := time.Now()
	t := &x509.Certificate{SerialNumber: serial(), Subject: pkix.Name{CommonName: cn, Organization: []string{"FDDP Task 20 kit (ephemeral, test only)"}},
		NotBefore: now.Add(-time.Hour), NotAfter: now.Add(48 * time.Hour), IsCA: true, BasicConstraintsValid: true, MaxPathLenZero: true,
		KeyUsage: x509.KeyUsageCertSign | x509.KeyUsageCRLSign}
	der, err := x509.CreateCertificate(rand.Reader, t, t, &k.PublicKey, k)
	if err != nil {
		die("ca: %v", err)
	}
	c, _ := x509.ParseCertificate(der)
	return issued{cert: c, der: der, key: k}
}

func newLeaf(ca issued, cn string, dns []string, ips []net.IP) issued {
	k := newKey()
	now := time.Now()
	t := &x509.Certificate{SerialNumber: serial(), Subject: pkix.Name{CommonName: cn}, NotBefore: now.Add(-time.Hour), NotAfter: now.Add(48 * time.Hour),
		KeyUsage: x509.KeyUsageDigitalSignature, ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth}, DNSNames: dns, IPAddresses: ips}
	der, err := x509.CreateCertificate(rand.Reader, t, ca.cert, &k.PublicKey, ca.key)
	if err != nil {
		die("leaf %s: %v", cn, err)
	}
	c, _ := x509.ParseCertificate(der)
	return issued{cert: c, der: der, key: k}
}

func certPEM(ders ...[]byte) []byte {
	var b bytes.Buffer
	for _, d := range ders {
		_ = pem.Encode(&b, &pem.Block{Type: "CERTIFICATE", Bytes: d})
	}
	return b.Bytes()
}

func keyPEM(k *ecdsa.PrivateKey) []byte {
	der, err := x509.MarshalPKCS8PrivateKey(k)
	if err != nil {
		die("key: %v", err)
	}
	return pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der})
}

func fingerprint(der []byte) string {
	s := sha256.Sum256(der)
	return hex.EncodeToString(s[:])
}

func genPKI(priv, mp string) {
	for _, d := range []string{priv, filepath.Join(priv, "trust"), mp} {
		if err := os.MkdirAll(d, 0o700); err != nil {
			die("mkdir: %v", err)
		}
	}
	ca := newCA("FDDP Task 20 kit CA")
	loop := []net.IP{net.ParseIP("127.0.0.1")}
	rcv := newLeaf(ca, "kit-receiver", []string{"localhost"}, loop)
	mpc := newLeaf(ca, "mailpit", []string{"mailpit"}, nil)
	bad := newCA("FDDP Task 20 kit UNTRUSTED CA (S-2)")
	badLeaf := newLeaf(bad, "kit-untrusted-receiver", []string{"localhost"}, loop)

	writeFile(filepath.Join(priv, "trust", "ca.crt"), certPEM(ca.der), 0o644)
	writeFile(filepath.Join(priv, "receiver.crt"), certPEM(rcv.der, ca.der), 0o644)
	writeFile(filepath.Join(priv, "receiver.key"), keyPEM(rcv.key), 0o600)
	writeFile(filepath.Join(priv, "untrusted.crt"), certPEM(badLeaf.der, bad.der), 0o644)
	writeFile(filepath.Join(priv, "untrusted.key"), keyPEM(badLeaf.key), 0o600)

	var k [32]byte
	if _, err := rand.Read(k[:]); err != nil {
		die("keyring: %v", err)
	}
	writeFile(filepath.Join(priv, "keyring"), []byte("kit1:"+base64.StdEncoding.EncodeToString(k[:])), 0o600)

	// Mailpit reads its key pair from the shared volume; it never sees the
	// CA key (the CA keys exist only in this process and are discarded).
	writeFile(filepath.Join(mp, "mailpit.crt"), certPEM(mpc.der, ca.der), 0o644)
	writeFile(filepath.Join(mp, "mailpit.key"), keyPEM(mpc.key), 0o644)
	writeFile(filepath.Join(mp, "ca.crt"), certPEM(ca.der), 0o644)
	writeFile(filepath.Join(mp, "ready"), []byte("ready\n"), 0o644)

	fmt.Printf("ca_sha256=%s\n", fingerprint(ca.der))
	fmt.Printf("receiver_sha256=%s san=127.0.0.1,localhost\n", fingerprint(rcv.der))
	fmt.Printf("mailpit_sha256=%s san=mailpit\n", fingerprint(mpc.der))
	fmt.Printf("untrusted_ca_sha256=%s (not trusted by any FDDP process)\n", fingerprint(bad.der))
	fmt.Println("keyring: 1 AES-256 key generated (id kit1; value not shown)")
}

// --------------------------------------------------------------- OIDC ---

func oidc(addr, issuer, clientID, dir string, specs []string) {
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		die("key: %v", err)
	}
	mux := http.NewServeMux()
	mux.HandleFunc("/.well-known/openid-configuration", func(w http.ResponseWriter, _ *http.Request) {
		_ = json.NewEncoder(w).Encode(map[string]any{"issuer": issuer, "authorization_endpoint": issuer + "/auth", "token_endpoint": issuer + "/token",
			"jwks_uri": issuer + "/jwks", "response_types_supported": []string{"id_token"}, "subject_types_supported": []string{"public"},
			"id_token_signing_alg_values_supported": []string{"RS256"}})
	})
	mux.HandleFunc("/jwks", func(w http.ResponseWriter, _ *http.Request) {
		_ = json.NewEncoder(w).Encode(map[string]any{"keys": []map[string]any{{"kty": "RSA", "kid": "nskit1", "use": "sig", "alg": "RS256",
			"n": b64(key.PublicKey.N.Bytes()), "e": b64(big.NewInt(int64(key.PublicKey.E)).Bytes())}}})
	})
	ln, err := net.Listen("tcp", addr)
	if err != nil {
		die("oidc listen: %v", err)
	}
	srv := &http.Server{Handler: mux, ReadHeaderTimeout: 5 * time.Second}
	go func() { _ = srv.Serve(ln) }()
	h, _ := json.Marshal(map[string]any{"alg": "RS256", "typ": "JWT", "kid": "nskit1"})
	now := time.Now()
	for _, s := range specs {
		p := strings.Split(s, ":")
		if len(p) != 3 {
			die("token spec %q is not name:tenant:role", s)
		}
		c, _ := json.Marshal(map[string]any{"iss": issuer, "sub": "nskit-" + p[0], "aud": clientID, "exp": now.Add(4 * time.Hour).Unix(),
			"iat": now.Unix(), "tenant_id": p[1], "role": p[2]})
		in := b64(h) + "." + b64(c)
		sum := sha256.Sum256([]byte(in))
		sig, err := rsa.SignPKCS1v15(rand.Reader, key, crypto.SHA256, sum[:])
		if err != nil {
			die("sign: %v", err)
		}
		writeFile(filepath.Join(dir, p[0]), []byte(in+"."+b64(sig)), 0o600)
	}
	fmt.Printf("oidc issuer ready: %d token(s) written\n", len(specs))
	waitSignal()
	_ = srv.Close()
}

// ------------------------------------------------------- HTTPS receiver ---

type control struct {
	DelayMS int              `json:"delay_ms"`
	Plans   map[string][]int `json:"plans"`
}

type reqEntry struct {
	Seq      int               `json:"seq"`
	Received string            `json:"received"`
	Method   string            `json:"method"`
	Path     string            `json:"path"`
	TLS      string            `json:"tls"`
	Proto    string            `json:"proto"`
	Headers  map[string]string `json:"headers"`
	NHeaders int               `json:"n_headers"`
	BodyB64  string            `json:"body_b64"`
	BodySHA  string            `json:"body_sha256"`
	Test     *bool             `json:"test"`
	Status   int               `json:"status"`
	DelayMS  int               `json:"delay_ms"`
}

var capturedHeaders = []string{"Content-Type", "User-Agent", delivery.HeaderNotificationID, delivery.HeaderEventID,
	delivery.HeaderAttempt, delivery.HeaderTraceID, delivery.HeaderSignature}

func readControl(path string) control {
	var c control
	b, err := os.ReadFile(path)
	if err == nil {
		_ = json.Unmarshal(b, &c)
	}
	return c
}

func receiver(addr, certFile, keyFile, logPath, ctlPath, markerPath string) {
	var mb [16]byte
	if _, err := rand.Read(mb[:]); err != nil {
		die("marker: %v", err)
	}
	marker := "nskit-receiver-ack-" + hex.EncodeToString(mb[:])
	writeFile(markerPath, []byte(marker), 0o600)
	lf, err := os.OpenFile(logPath, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o600)
	if err != nil {
		die("log: %v", err)
	}
	var mu sync.Mutex
	seq := 0
	used := map[string]int{}
	h := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(io.LimitReader(r.Body, 1<<20))
		ctl := readControl(ctlPath)
		e := reqEntry{Received: time.Now().UTC().Format(time.RFC3339Nano), Method: r.Method, Path: r.URL.Path, Proto: r.Proto,
			Headers: map[string]string{}, NHeaders: len(r.Header), BodyB64: base64.StdEncoding.EncodeToString(body), DelayMS: ctl.DelayMS, Status: 200}
		if r.TLS != nil {
			e.TLS = tls.VersionName(r.TLS.Version)
		}
		for _, k := range capturedHeaders {
			if v := r.Header.Get(k); v != "" {
				e.Headers[k] = v
			}
		}
		s := sha256.Sum256(body)
		e.BodySHA = hex.EncodeToString(s[:])
		var parsed map[string]any
		if json.Unmarshal(body, &parsed) == nil {
			if t, ok := parsed["test"].(bool); ok {
				e.Test = &t
			}
		}
		mu.Lock()
		seq++
		e.Seq = seq
		if e.Test != nil && !*e.Test {
			if plan := ctl.Plans[e.Path]; used[e.Path] < len(plan) {
				e.Status = plan[used[e.Path]]
			}
			used[e.Path]++
		}
		line, _ := json.Marshal(e)
		_, _ = lf.Write(append(line, '\n'))
		_ = lf.Sync()
		mu.Unlock()
		if e.DelayMS > 0 {
			select {
			case <-time.After(time.Duration(e.DelayMS) * time.Millisecond):
			case <-r.Context().Done():
				return
			}
		}
		w.Header().Set("Content-Type", "text/plain")
		w.WriteHeader(e.Status)
		_, _ = io.WriteString(w, marker)
	})
	srv := &http.Server{Addr: addr, Handler: h, ReadHeaderTimeout: 10 * time.Second,
		TLSConfig: &tls.Config{MinVersion: tls.VersionTLS12}}
	go func() {
		if err := srv.ListenAndServeTLS(certFile, keyFile); err != nil && !errors.Is(err, http.ErrServerClosed) {
			die("receiver: %v", err)
		}
	}()
	fmt.Printf("https receiver listening on %s (TLS >= 1.2)\n", addr)
	waitSignal()
	_ = srv.Close()
}

var bodyKeys = []string{"schema_version", "notification_id", "event_id", "alert_id", "alert_rule_id", "model_id", "model_version_id",
	"feature_name", "metric_type", "threshold", "observed_value", "consecutive_breach_count", "severity", "status", "occurred_at", "test"}

func str(v any) string {
	switch t := v.(type) {
	case nil:
		return "null"
	case string:
		return t
	default:
		b, _ := json.Marshal(t)
		return string(b)
	}
}

func dash(s string) string {
	if s == "" {
		return "-"
	}
	return s
}

func webhookReport(logPath, path, secretFile string, tol int) {
	var secret []byte
	if secretFile != "-" {
		b, err := os.ReadFile(secretFile)
		if err != nil {
			die("secret file: %v", err)
		}
		secret = bytes.TrimSpace(b)
	}
	f, err := os.Open(logPath)
	if err != nil {
		die("requests: %v", err)
	}
	defer f.Close()
	sc := bufio.NewScanner(f)
	sc.Buffer(make([]byte, 0, 1<<20), 4<<20)
	n := 0
	for sc.Scan() {
		var e reqEntry
		if json.Unmarshal(sc.Bytes(), &e) != nil || (path != "*" && e.Path != path) {
			continue
		}
		n++
		body, _ := base64.StdEncoding.DecodeString(e.BodyB64)
		var m map[string]any
		jsonOK := json.Unmarshal(body, &m) == nil
		keysOK := jsonOK && len(m) == len(bodyKeys)
		for _, k := range bodyKeys {
			if _, ok := m[k]; !ok {
				keysOK = false
			}
		}
		sig := "skipped"
		if secret != nil {
			at, err := time.Parse(time.RFC3339Nano, e.Received)
			sig = strconv.FormatBool(err == nil && delivery.VerifySignature(e.Headers[delivery.HeaderSignature], secret, body, at, time.Duration(tol)*time.Second))
		}
		test := "absent"
		if e.Test != nil {
			test = strconv.FormatBool(*e.Test)
		}
		fmt.Printf("req seq=%d path=%s method=%s tls=%s test=%s status=%d ua_ok=%t ctype=%s hdr_nid=%s hdr_eid=%s attempt=%s body_nid=%s body_eid=%s body_alert=%s keys=%d keys_ok=%t sig_ok=%s body_sha256=%s\n",
			e.Seq, e.Path, e.Method, strings.ReplaceAll(dash(e.TLS), " ", ""), test, e.Status, e.Headers["User-Agent"] == delivery.UserAgent,
			strings.ReplaceAll(dash(e.Headers["Content-Type"]), " ", ""), dash(e.Headers[delivery.HeaderNotificationID]), dash(e.Headers[delivery.HeaderEventID]),
			dash(e.Headers[delivery.HeaderAttempt]), str(m["notification_id"]), str(m["event_id"]), str(m["alert_id"]), len(m), keysOK, sig, e.BodySHA)
	}
	fmt.Printf("#requests %d\n", n)
}

// ------------------------------------------------------------- Mailpit ---

func httpClient() *http.Client {
	// No environment proxy: the API is on the disposable stack only.
	return &http.Client{Timeout: 15 * time.Second, Transport: &http.Transport{Proxy: nil}}
}

func getJSON(url string, v any) int {
	resp, err := httpClient().Get(url)
	if err != nil {
		die("GET %s: %v", url, err)
	}
	defer resp.Body.Close()
	b, _ := io.ReadAll(io.LimitReader(resp.Body, 64<<20))
	if v != nil && resp.StatusCode == 200 {
		if err := json.Unmarshal(b, v); err != nil {
			die("GET %s: not JSON", url)
		}
	}
	return resp.StatusCode
}

func mailpitProbe(addr, serverName, caFile, api string) {
	api = strings.TrimRight(api, "/")
	conn, err := net.DialTimeout("tcp", addr, 10*time.Second)
	if err != nil {
		die("smtp dial: %v", err)
	}
	_ = conn.SetDeadline(time.Now().Add(30 * time.Second))
	c, err := smtp.NewClient(conn, serverName)
	if err != nil {
		die("smtp greeting: %v", err)
	}
	if err := c.Hello("probe.kit.test"); err != nil {
		die("smtp ehlo: %v", err)
	}
	adv, _ := c.Extension("STARTTLS")
	fmt.Printf("smtp_starttls_advertised=%t\n", adv)
	code := 0
	if err := c.Mail("probe@kit.test"); err != nil {
		var te *textproto.Error
		if errors.As(err, &te) {
			code = te.Code
		}
	} else {
		code = 250
	}
	fmt.Printf("smtp_mail_before_starttls=%d\n", code)
	pem, err := os.ReadFile(caFile)
	if err != nil {
		die("ca: %v", err)
	}
	pool := x509.NewCertPool()
	pool.AppendCertsFromPEM(pem)
	if err := c.StartTLS(&tls.Config{RootCAs: pool, ServerName: serverName, MinVersion: tls.VersionTLS12}); err != nil {
		fmt.Printf("smtp_starttls_verified=false error=%s\n", strings.ReplaceAll(err.Error(), " ", "_"))
	} else {
		st, _ := c.TLSConnectionState()
		fmt.Printf("smtp_starttls_verified=true tls=%s\n", strings.ReplaceAll(tls.VersionName(st.Version), " ", ""))
	}
	_ = c.Quit()
	var info map[string]any
	st := getJSON(api+"/api/v1/info", &info)
	fmt.Printf("api_info=%d version=%s\n", st, dash(str(info["Version"])))
	var l msgList
	st = getJSON(api+"/api/v1/messages?limit=1", &l)
	fmt.Printf("api_messages=%d total=%d\n", st, l.Total)
}

func starttlsRefusal() {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		die("listen: %v", err)
	}
	defer ln.Close()
	var mu sync.Mutex
	mails := 0
	go func() {
		conn, err := ln.Accept()
		if err != nil {
			return
		}
		defer conn.Close()
		tp := textproto.NewConn(conn)
		_ = tp.PrintfLine("220 kit-plaintext ESMTP (no STARTTLS)")
		for {
			l, err := tp.ReadLine()
			if err != nil {
				return
			}
			u := strings.ToUpper(l)
			switch {
			case strings.HasPrefix(u, "EHLO"):
				_ = tp.PrintfLine("250-kit-plaintext")
				_ = tp.PrintfLine("250 8BITMIME")
			case strings.HasPrefix(u, "MAIL"):
				mu.Lock()
				mails++
				mu.Unlock()
				_ = tp.PrintfLine("250 ok")
			case strings.HasPrefix(u, "QUIT"):
				_ = tp.PrintfLine("221 bye")
				return
			default:
				_ = tp.PrintfLine("250 ok")
			}
		}
	}()
	port := ln.Addr().(*net.TCPAddr).Port
	cfg := delivery.SMTPConfig{Host: "127.0.0.1", Port: port, From: "fddp-notifications@kit.test", MessageIDDomain: "notify.kit.test", RequireSTARTTLS: true}
	res := delivery.NewMailer(cfg).Send(context.Background(), delivery.EmailMessage{To: "probe@kit.test", Subject: "probe", Body: "probe",
		MessageIDLocal: "starttls-refusal-probe", Date: time.Now()})
	time.Sleep(200 * time.Millisecond)
	mu.Lock()
	defer mu.Unlock()
	fmt.Printf("client_outcome=%s code=%s mail_commands_received=%d\n", res.Outcome, res.Code, mails)
}

type msgList struct {
	Total    int `json:"total"`
	Messages []struct {
		ID string `json:"ID"`
	} `json:"messages"`
}

type mailOut struct {
	MailpitID     string   `json:"mailpit_id"`
	MessageID     string   `json:"message_id"`
	From          string   `json:"from"`
	To            []string `json:"to"`
	CcCount       int      `json:"cc_count"`
	Subject       string   `json:"subject"`
	ContentType   string   `json:"content_type"`
	CTE           string   `json:"content_transfer_encoding"`
	AutoSubmitted string   `json:"auto_submitted"`
	Body          string   `json:"body"`
	RawSHA256     string   `json:"raw_sha256"`
}

func mailpitExport(api, out string) {
	api = strings.TrimRight(api, "/")
	var l msgList
	if st := getJSON(api+"/api/v1/messages?start=0&limit=5000", &l); st != 200 {
		die("messages: HTTP %d", st)
	}
	var buf bytes.Buffer
	for _, m := range l.Messages {
		resp, err := httpClient().Get(api + "/api/v1/message/" + m.ID + "/raw")
		if err != nil {
			die("raw: %v", err)
		}
		raw, _ := io.ReadAll(io.LimitReader(resp.Body, 8<<20))
		resp.Body.Close()
		if resp.StatusCode != 200 {
			die("raw: HTTP %d", resp.StatusCode)
		}
		msg, err := mail.ReadMessage(bytes.NewReader(raw))
		if err != nil {
			die("parse: %v", err)
		}
		o := mailOut{MailpitID: m.ID, MessageID: msg.Header.Get("Message-ID"), From: msg.Header.Get("From"), Subject: msg.Header.Get("Subject"),
			ContentType: msg.Header.Get("Content-Type"), CTE: msg.Header.Get("Content-Transfer-Encoding"), AutoSubmitted: msg.Header.Get("Auto-Submitted")}
		if to, err := msg.Header.AddressList("To"); err == nil {
			for _, a := range to {
				o.To = append(o.To, a.Address)
			}
		}
		if cc, err := msg.Header.AddressList("Cc"); err == nil {
			o.CcCount = len(cc)
		}
		var body []byte
		if strings.EqualFold(o.CTE, "quoted-printable") {
			body, _ = io.ReadAll(quotedprintable.NewReader(msg.Body))
		} else {
			body, _ = io.ReadAll(msg.Body)
		}
		o.Body = string(body)
		s := sha256.Sum256(raw)
		o.RawSHA256 = hex.EncodeToString(s[:])
		line, _ := json.Marshal(o)
		buf.Write(append(line, '\n'))
	}
	writeFile(out, buf.Bytes(), 0o600)
	fmt.Printf("exported=%d total=%d\n", len(l.Messages), l.Total)
}

func readMails(path string) []mailOut {
	b, err := os.ReadFile(path)
	if err != nil {
		die("export: %v", err)
	}
	var out []mailOut
	for _, l := range bytes.Split(b, []byte("\n")) {
		var m mailOut
		if len(bytes.TrimSpace(l)) > 0 && json.Unmarshal(l, &m) == nil {
			out = append(out, m)
		}
	}
	return out
}

func shaLower(s string) string {
	h := sha256.Sum256([]byte(strings.ToLower(strings.TrimSpace(s))))
	return hex.EncodeToString(h[:])
}

var (
	codeRE = regexp.MustCompile(`confirmation code is: ([A-Z2-7]{8})\b`)
	// Task 47 (ADR-0041, O11): an alert's first line names the model, the
	// version and the input, and the text holds no internal number.
	namesRE  = regexp.MustCompile(`^[^\r\n]+, version [^\r\n]+: the input "[^"\r\n]+" has changed\.\r?\n`)
	numberRE = regexp.MustCompile(`(?i)[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}`)
)

func mailReport(path string) {
	ms := readMails(path)
	for _, m := range ms {
		var to []string
		for _, a := range m.To {
			to = append(to, shaLower(a))
		}
		from := m.From
		if a, err := mail.ParseAddress(m.From); err == nil {
			from = a.Address
		}
		fmt.Printf("msg message_id=%s to_count=%d cc_count=%d to_sha256=%s from_sha256=%s ctype=%s auto=%s names_model=%t internal_numbers=%d code_present=%t subject=%s\n",
			dash(m.MessageID), len(m.To), m.CcCount, dash(strings.Join(to, ",")), shaLower(from), strings.ReplaceAll(dash(m.ContentType), " ", ""),
			dash(m.AutoSubmitted), namesRE.MatchString(m.Body), len(numberRE.FindAllString(m.Body, -1)), codeRE.MatchString(m.Body), strings.ReplaceAll(m.Subject, " ", "_"))
	}
	fmt.Printf("#messages %d\n", len(ms))
}

func extractCode(path, recipient, out string) {
	found := 0
	code := ""
	for _, m := range readMails(path) {
		if len(m.To) != 1 || !strings.EqualFold(m.To[0], recipient) {
			continue
		}
		if x := codeRE.FindStringSubmatch(m.Body); x != nil {
			found++
			code = x[1]
		}
	}
	if code != "" {
		writeFile(out, []byte(code), 0o600)
	}
	fmt.Printf("verification_messages=%d\n", found)
}

// --------------------------------------------------------------- Kafka ---

func client(bs string, opts ...kgo.Opt) *kgo.Client {
	cl, err := kgo.NewClient(append([]kgo.Opt{kgo.SeedBrokers(strings.Split(bs, ",")...)}, opts...)...)
	if err != nil {
		die("client: %v", err)
	}
	return cl
}

func topicDescribe(bs, topic string) {
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()
	cl := client(bs)
	defer cl.Close()
	td, err := kadm.NewClient(cl).ListTopics(ctx, topic)
	if err != nil {
		die("list topics: %v", err)
	}
	t, ok := td[topic]
	if !ok || t.Err != nil {
		fmt.Println("exists=false")
		return
	}
	rf := 0
	for _, p := range t.Partitions {
		rf = len(p.Replicas)
	}
	fmt.Printf("exists=true partitions=%d rf=%d\n", len(t.Partitions), rf)
}

func groupLag(bs, group, topic string) {
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()
	cl := client(bs)
	defer cl.Close()
	adm := kadm.NewClient(cl)
	ends, err := adm.ListEndOffsets(ctx, topic)
	if err != nil {
		die("end offsets: %v", err)
	}
	committed, err := adm.FetchOffsetsForTopics(ctx, group, topic)
	if err != nil {
		die("committed offsets: %v", err)
	}
	lag := int64(0)
	ends.Each(func(o kadm.ListedOffset) {
		c, ok := committed.Lookup(topic, o.Partition)
		at := int64(0)
		if ok && c.Err == nil && c.At >= 0 {
			at = c.At
		}
		lag += o.Offset - at
	})
	fmt.Printf("lag=%d\n", lag)
}

var (
	uuidRE  = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)
	traceRE = regexp.MustCompile(`^[A-Za-z0-9._-]{0,64}$`)
)

func consumeDispatch(bs string, timeout int) {
	ctx, cancel := context.WithTimeout(context.Background(), time.Duration(timeout+30)*time.Second)
	defer cancel()
	cl := client(bs, kgo.ConsumeTopics(DispatchTopic), kgo.ConsumeResetOffset(kgo.NewOffset().AtStart()), kgo.FetchMaxWait(500*time.Millisecond))
	defer cl.Close()
	ends, err := kadm.NewClient(cl).ListEndOffsets(ctx, DispatchTopic)
	if err != nil {
		die("end offsets: %v", err)
	}
	want := map[int32]int64{}
	ends.Each(func(o kadm.ListedOffset) {
		if o.Offset > 0 {
			want[o.Partition] = o.Offset
		}
	})
	var lines []string
	n := 0
	deadline := time.Now().Add(time.Duration(timeout) * time.Second)
	for len(want) > 0 && time.Now().Before(deadline) {
		pctx, pcancel := context.WithTimeout(ctx, 2*time.Second)
		cl.PollFetches(pctx).EachRecord(func(r *kgo.Record) {
			if end, ok := want[r.Partition]; ok && r.Offset+1 >= end {
				delete(want, r.Partition)
			}
			n++
			var e ev.NotificationDispatchEvent
			if err := proto.Unmarshal(r.Value, &e); err != nil {
				lines = append(lines, fmt.Sprintf("rec p=%d o=%d decode_ok=false", r.Partition, r.Offset))
				return
			}
			md := e.GetMetadata()
			unknown := len(e.ProtoReflect().GetUnknown()) + len(md.ProtoReflect().GetUnknown())
			idsOnly := unknown == 0 && uuidRE.MatchString(e.GetNotificationId()) && uuidRE.MatchString(e.GetAlertId()) &&
				uuidRE.MatchString(e.GetNotificationChannelId()) && uuidRE.MatchString(md.GetEventId()) && uuidRE.MatchString(md.GetTenantId()) &&
				traceRE.MatchString(md.GetTraceId()) && e.GetAttemptNumber() >= 1 && e.GetAttemptNumber() <= 8 &&
				(e.GetChannelType() == ev.NotificationChannelType_NOTIFICATION_CHANNEL_TYPE_EMAIL || e.GetChannelType() == ev.NotificationChannelType_NOTIFICATION_CHANNEL_TYPE_WEBHOOK ||
					// r14: Task 21's two channel types (SP-13); the kit checks each record's type against its dispatch.
					e.GetChannelType() == ev.NotificationChannelType_NOTIFICATION_CHANNEL_TYPE_SLACK || e.GetChannelType() == ev.NotificationChannelType_NOTIFICATION_CHANNEL_TYPE_PAGERDUTY)
			keyOK := string(r.Key) == string(delivery.DispatchRecordKey(md.GetTenantId(), e.GetNotificationChannelId()))
			eidOK := strings.EqualFold(md.GetEventId(), delivery.DispatchEventID(e.GetNotificationId(), int(e.GetAttemptNumber())))
			typ := "other"
			switch e.GetChannelType() {
			case ev.NotificationChannelType_NOTIFICATION_CHANNEL_TYPE_EMAIL:
				typ = "email"
			case ev.NotificationChannelType_NOTIFICATION_CHANNEL_TYPE_WEBHOOK:
				typ = "webhook"
			case ev.NotificationChannelType_NOTIFICATION_CHANNEL_TYPE_SLACK:
				typ = "slack"
			case ev.NotificationChannelType_NOTIFICATION_CHANNEL_TYPE_PAGERDUTY:
				typ = "pagerduty"
			}
			lines = append(lines, fmt.Sprintf("rec p=%d o=%d decode_ok=true key_ok=%t eid_ok=%t ids_only=%t unknown_fields=%d bytes=%d event_id=%s nid=%s alert=%s channel=%s tenant=%s type=%s attempt=%d",
				r.Partition, r.Offset, keyOK, eidOK, idsOnly, unknown, len(r.Value), md.GetEventId(), e.GetNotificationId(), e.GetAlertId(),
				e.GetNotificationChannelId(), md.GetTenantId(), typ, e.GetAttemptNumber()))
		})
		pcancel()
	}
	sort.Strings(lines)
	for _, l := range lines {
		fmt.Println(l)
	}
	fmt.Printf("#records %d complete=%t\n", n, len(want) == 0)
}

func runKfake(addr string) {
	_, ps, err := net.SplitHostPort(addr)
	if err != nil {
		die("addr: %v", err)
	}
	c, err := kfake.NewCluster(kfake.NumBrokers(1), kfake.Ports(atoi(ps)))
	if err != nil {
		die("kfake: %v", err)
	}
	defer c.Close()
	fmt.Println("kfake listening on", c.ListenAddrs(), "(KIT SELF-TEST ONLY — NOT EVIDENCE)")
	waitSignal()
}

// ---------------------------------------------------------------- JSON ---

func jsonPath(file, path string) (any, bool) {
	b, err := os.ReadFile(file)
	if err != nil {
		return nil, false
	}
	var v any
	if json.Unmarshal(b, &v) != nil {
		return nil, false
	}
	if path == "." {
		return v, true
	}
	for _, p := range strings.Split(path, ".") {
		m, ok := v.(map[string]any)
		if !ok {
			return nil, false
		}
		if v, ok = m[p]; !ok {
			return nil, false
		}
	}
	return v, true
}
