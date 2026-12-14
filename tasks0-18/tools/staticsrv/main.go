// staticsrv: a harness-only static file server for the dashboard's built
// files (Task 24, browser login; the "web-dashboard" Envoy cluster).
// Deployments use any static file server. Standard library only.
//
//	staticsrv 127.0.0.1:<port> <dir>
//
// Loopback only. GET and HEAD only (other methods 405). "/" serves
// index.html; any other path is a file under <dir> or 404 (no directory
// listings, no fallback). It logs nothing per request.
package main

import (
	"log"
	"net"
	"net/http"
	"os"
	"path"
	"path/filepath"
	"strings"
)

func main() {
	if len(os.Args) != 3 {
		log.Fatal("usage: staticsrv 127.0.0.1:<port> <dir>")
	}
	addr, dir := os.Args[1], os.Args[2]
	if host, _, err := net.SplitHostPort(addr); err != nil || host != "127.0.0.1" {
		log.Fatal("staticsrv: loopback only (127.0.0.1:<port>)")
	}
	root, err := filepath.Abs(dir)
	if err != nil {
		log.Fatal(err)
	}
	h := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodGet && r.Method != http.MethodHead {
			http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
			return
		}
		p := path.Clean("/" + r.URL.Path)
		if p == "/" {
			p = "/index.html"
		}
		f := filepath.Join(root, filepath.FromSlash(strings.TrimPrefix(p, "/")))
		if !strings.HasPrefix(f, root+string(filepath.Separator)) {
			http.NotFound(w, r)
			return
		}
		st, err := os.Stat(f)
		if err != nil || st.IsDir() {
			http.NotFound(w, r)
			return
		}
		http.ServeFile(w, r, f)
	})
	log.Printf("staticsrv: serving %s on %s", root, addr)
	log.Fatal(http.ListenAndServe(addr, h))
}
