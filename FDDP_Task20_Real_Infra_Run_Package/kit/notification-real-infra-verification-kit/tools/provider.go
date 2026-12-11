// provider.go — r13: Task 21 Tier R helpers (SP-35 to SP-38) for nskit.
//
//	provider-receiver <addr> <cert> <key> <requests.jsonl> <control.json>
//	    Standalone TLS (>= 1.2) CONTRACT receiver for the Slack and PagerDuty
//	    clients: it emulates FDDP's reading of the provider documentation
//	    (ADR-0011) and is never treated as the provider. Every request is
//	    appended to requests.jsonl ON RECEIPT (before any scripted delay),
//	    with every header and the raw body (tmpfs only). control.json is
//	    re-read per request:
//	      {"delay_ms": N, "plan_id": "p1", "plans": {"slack": [{"status": 429, "retry_after": "3"}], "pagerduty": [...]}}
//	    A plan applies to the delivery requests of that kind, in order, counted
//	    from the first request after plan_id last changed, then
//	    2xx (Slack: 200 "ok"; PagerDuty: 202 {"status":"success",...}). Slack's
//	    verification message never consumes a plan entry.
//	provider-report <requests.jsonl> <slack|pagerduty> <expect-file> <sentinels-file> <routing-key-file|->
//	    One line per request of that kind. <expect-file>: "<notification_id>
//	    <alert_id> <severity>" per dispatch (from the database). The §8.2
//	    texts are re-implemented here from the approved proposal, not taken
//	    from the shipped code. Nothing secret is printed: the routing key is
//	    compared, never shown; the Slack URL path is never shown.
//	conn-watch <out-file> <allowed-host>...
//	    Samples /proc/net/tcp and /proc/net/tcp6 of the runner's network
//	    namespace every 100 ms until SIGTERM and records every connection
//	    (SYN_SENT or ESTABLISHED) whose remote address is neither loopback
//	    nor one of the allowed hosts (the disposable stack's containers).
package main

import (
	"bufio"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"crypto/sha256"
	"crypto/tls"
	"errors"
)

// The §8.2 templates (approved proposal revision 3), re-implemented.
const (
	slackVerifyText = "FDDP test message. This Slack channel was connected to FDDP alert notifications by a tenant administrator."
	provUUID        = `[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}`
)

var slackNID = regexp.MustCompile(`Notification ID: (` + provUUID + `)\.$`)

func safeSev(s string) string {
	if s == "warning" || s == "critical" {
		return s
	}
	return "unspecified"
}

func pdSev(s string) string {
	if s == "critical" {
		return "critical"
	}
	return "warning"
}

type planStep struct {
	Status     int    `json:"status"`
	RetryAfter string `json:"retry_after"`
}

type provControl struct {
	DelayMS int                   `json:"delay_ms"`
	PlanID  string                `json:"plan_id"`
	Plans   map[string][]planStep `json:"plans"`
}

type provEntry struct {
	Seq        int               `json:"seq"`
	Received   string            `json:"received"`
	Kind       string            `json:"kind"`
	Method     string            `json:"method"`
	Path       string            `json:"path"`
	TLS        string            `json:"tls"`
	Headers    map[string]string `json:"headers"`
	BodyB64    string            `json:"body_b64"`
	BodySHA    string            `json:"body_sha256"`
	Status     int               `json:"status"`
	RetryAfter string            `json:"retry_after"`
	DelayMS    int               `json:"delay_ms"`
}

func kindOf(path string) string {
	switch {
	case strings.HasPrefix(path, "/services/"):
		return "slack"
	case path == "/v2/enqueue":
		return "pagerduty"
	}
	return "other"
}

func providerReceiver(addr, certFile, keyFile, logPath, ctlPath string) {
	lf, err := os.OpenFile(logPath, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o600)
	if err != nil {
		die("log: %v", err)
	}
	var mu sync.Mutex
	seq := 0
	used := map[string]int{}
	planID := ""
	h := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(io.LimitReader(r.Body, 1<<20))
		var ctl provControl
		if b, err := os.ReadFile(ctlPath); err == nil {
			_ = json.Unmarshal(b, &ctl)
		}
		e := provEntry{Received: time.Now().UTC().Format(time.RFC3339Nano), Kind: kindOf(r.URL.Path), Method: r.Method, Path: r.URL.Path,
			Headers: map[string]string{}, BodyB64: base64.StdEncoding.EncodeToString(body), DelayMS: ctl.DelayMS}
		if r.TLS != nil {
			e.TLS = tls.VersionName(r.TLS.Version)
		}
		for k, v := range r.Header {
			e.Headers[k] = strings.Join(v, ",")
		}
		s := sha256.Sum256(body)
		e.BodySHA = hex.EncodeToString(s[:])
		e.Status = 200
		if e.Kind == "pagerduty" {
			e.Status = 202
		}
		verify := false
		if e.Kind == "slack" {
			var m map[string]any
			verify = json.Unmarshal(body, &m) == nil && m["text"] == slackVerifyText
		}
		mu.Lock()
		seq++
		e.Seq = seq
		if ctl.PlanID != planID {
			planID, used = ctl.PlanID, map[string]int{}
		}
		if !verify {
			if plan := ctl.Plans[e.Kind]; used[e.Kind] < len(plan) {
				e.Status, e.RetryAfter = plan[used[e.Kind]].Status, plan[used[e.Kind]].RetryAfter
			}
			used[e.Kind]++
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
		if e.RetryAfter != "" {
			w.Header().Set("Retry-After", e.RetryAfter)
		}
		if e.Kind == "pagerduty" {
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(e.Status)
			if e.Status/100 == 2 {
				var m map[string]any
				_ = json.Unmarshal(body, &m)
				dk, _ := m["dedup_key"].(string)
				_ = json.NewEncoder(w).Encode(map[string]string{"status": "success", "message": "Event processed", "dedup_key": dk})
			} else {
				_, _ = io.WriteString(w, `{"status":"throttled"}`)
			}
			return
		}
		w.Header().Set("Content-Type", "text/plain")
		w.WriteHeader(e.Status)
		if e.Status/100 == 2 {
			_, _ = io.WriteString(w, "ok")
		} else {
			_, _ = io.WriteString(w, "rate_limited")
		}
	})
	srv := &http.Server{Addr: addr, Handler: h, ReadHeaderTimeout: 10 * time.Second, TLSConfig: &tls.Config{MinVersion: tls.VersionTLS12}}
	go func() {
		if err := srv.ListenAndServeTLS(certFile, keyFile); err != nil && !errors.Is(err, http.ErrServerClosed) {
			die("provider receiver: %v", err)
		}
	}()
	fmt.Printf("provider contract receiver listening on %s (TLS >= 1.2)\n", addr)
	waitSignal()
	_ = srv.Close()
}

type expectRow struct{ alert, severity string }

func readLines(path string) []string {
	b, err := os.ReadFile(path)
	if err != nil {
		return nil
	}
	var out []string
	for _, l := range strings.Split(string(b), "\n") {
		if l = strings.TrimSpace(l); l != "" {
			out = append(out, l)
		}
	}
	return out
}

func sortedKeys(m map[string]any) string {
	k := make([]string, 0, len(m))
	for x := range m {
		k = append(k, x)
	}
	sort.Strings(k)
	return strings.Join(k, ",")
}

func providerReport(logPath, kind, expectFile, sentinelFile, keyFile string) {
	exp := map[string]expectRow{}
	for _, l := range readLines(expectFile) {
		if f := strings.Fields(l); len(f) == 3 {
			exp[strings.ToLower(f[0])] = expectRow{strings.ToLower(f[1]), f[2]}
		}
	}
	sentinels := readLines(sentinelFile)
	var key string
	if keyFile != "-" {
		b, err := os.ReadFile(keyFile)
		if err != nil {
			die("routing key file: %v", err)
		}
		key = strings.TrimSpace(string(b))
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
		var e provEntry
		if json.Unmarshal(sc.Bytes(), &e) != nil || e.Kind != kind {
			continue
		}
		n++
		body, _ := base64.StdEncoding.DecodeString(e.BodyB64)
		hay := string(body)
		for k, v := range e.Headers {
			hay += "\n" + k + ": " + v
		}
		ns := 0
		for _, s := range sentinels {
			ns += strings.Count(hay, s)
		}
		noLink := !strings.Contains(string(body), "http://") && !strings.Contains(string(body), "https://")
		var m map[string]any
		jsonOK := json.Unmarshal(body, &m) == nil
		tms := int64(0)
		if t, err := time.Parse(time.RFC3339Nano, e.Received); err == nil {
			tms = t.UnixMilli()
		}
		common := fmt.Sprintf("seq=%d received=%s t_ms=%d tls=%s status=%d retry_after=%s ctype=%s ua=%s len=%d no_link=%t sentinels=%d",
			e.Seq, e.Received, tms, strings.ReplaceAll(dash(e.TLS), " ", ""), e.Status, dash(e.RetryAfter),
			strings.ReplaceAll(dash(e.Headers["Content-Type"]), " ", ""), strings.ReplaceAll(dash(e.Headers["User-Agent"]), " ", "_"), len(body), noLink, ns)
		if kind == "slack" {
			text, _ := m["text"].(string)
			shape := jsonOK && sortedKeys(m) == "text"
			if text == slackVerifyText {
				fmt.Printf("req kind=slack-verify %s shape_ok=%t text_ok=true\n", common, shape)
				continue
			}
			nid := "-"
			if mm := slackNID.FindStringSubmatch(text); mm != nil {
				nid = mm[1]
			}
			x, known := exp[nid]
			want := fmt.Sprintf("FDDP drift alert. Severity: %s. Alert ID: %s. Notification ID: %s.", safeSev(x.severity), x.alert, nid)
			fmt.Printf("req kind=slack %s nid=%s alert=%s known=%t shape_ok=%t text_ok=%t\n", common, nid, dash(x.alert), known, shape, known && text == want)
			continue
		}
		pl, _ := m["payload"].(map[string]any)
		cd, _ := pl["custom_details"].(map[string]any)
		nid, _ := cd["notification_id"].(string)
		aid, _ := cd["alert_id"].(string)
		dk, _ := m["dedup_key"].(string)
		x, known := exp[nid]
		shape := jsonOK && sortedKeys(m) == "dedup_key,event_action,payload,routing_key" && pl != nil &&
			sortedKeys(pl) == "custom_details,severity,source,summary" && cd != nil && sortedKeys(cd) == "alert_id,notification_id"
		fields := known && m["event_action"] == "trigger" && aid == x.alert && dk == "fddp-alert-"+x.alert &&
			pl["summary"] == fmt.Sprintf("FDDP drift alert. Severity: %s. Alert ID: %s.", safeSev(x.severity), x.alert) &&
			pl["source"] == "fddp" && pl["severity"] == pdSev(x.severity)
		rk := key != "" && m["routing_key"] == key
		fmt.Printf("req kind=pagerduty %s nid=%s alert=%s dedup_key=%s known=%t shape_ok=%t fields_ok=%t routing_key_ok=%t\n",
			common, dash(nid), dash(aid), dash(dk), known, shape, fields, rk)
	}
	fmt.Printf("#requests %d\n", n)
}

// conn-watch ---------------------------------------------------------------

func procAddr(s string) (net.IP, int) {
	p := strings.Split(s, ":")
	if len(p) != 2 {
		return nil, 0
	}
	port, _ := strconv.ParseInt(p[1], 16, 32)
	b, err := hex.DecodeString(p[0])
	if err != nil || (len(b) != 4 && len(b) != 16) {
		return nil, 0
	}
	// /proc/net/tcp stores each 32-bit word in host (little-endian) order.
	for i := 0; i+4 <= len(b); i += 4 {
		b[i], b[i+1], b[i+2], b[i+3] = b[i+3], b[i+2], b[i+1], b[i]
	}
	return net.IP(b), int(port)
}

func connWatch(out string, allowedHosts []string) {
	allowed := map[string]bool{}
	for _, h := range allowedHosts {
		ips, err := net.LookupHost(h)
		if err != nil {
			die("conn-watch: resolve %s: %v", h, err)
		}
		for _, ip := range ips {
			allowed[net.ParseIP(ip).String()] = true
		}
	}
	seen := map[string]bool{}
	samples, readable := 0, 0
	done := make(chan struct{})
	go func() { waitSignal(); close(done) }()
	t := time.NewTicker(100 * time.Millisecond)
	defer t.Stop()
	for {
		for _, file := range []string{"/proc/net/tcp", "/proc/net/tcp6"} {
			b, err := os.ReadFile(file)
			if err != nil {
				continue
			}
			readable++
			for i, l := range strings.Split(string(b), "\n") {
				f := strings.Fields(l)
				if i == 0 || len(f) < 4 || (f[3] != "01" && f[3] != "02") {
					continue
				}
				ip, port := procAddr(f[2])
				if ip == nil || ip.IsLoopback() || ip.IsUnspecified() || allowed[ip.String()] {
					continue
				}
				if v4 := ip.To4(); v4 != nil && allowed[v4.String()] {
					continue
				}
				state := map[string]string{"01": "ESTABLISHED", "02": "SYN_SENT"}[f[3]]
				seen[fmt.Sprintf("remote=%s port=%d state=%s", ip, port, state)] = true
			}
		}
		samples++
		select {
		case <-done:
			lines := make([]string, 0, len(seen))
			for s := range seen {
				lines = append(lines, s)
			}
			sort.Strings(lines)
			lines = append(lines, fmt.Sprintf("#samples %d", samples), fmt.Sprintf("#readable %d", readable), fmt.Sprintf("#unexpected %d", len(seen)))
			writeFile(out, []byte(strings.Join(lines, "\n")+"\n"), 0o644)
			return
		case <-t.C:
		}
	}
}
