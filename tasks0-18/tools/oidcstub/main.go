// oidcstub: a throw-away OIDC issuer for the Task 23 gateway checks (harness
// only; never part of the product). Standard library only, so it runs with
// `go run main.go` outside any module.
//
//	go run main.go <listen-addr>      e.g. 127.0.0.1:18900
//
// Serves the discovery document and the JWKS of a fresh RSA key, and
// POST /mint, which signs the JSON claims it is given (iss, iat and exp are
// added; "aud" may be a string or a list). It listens on loopback only.
package main

import (
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"log"
	"math/big"
	"net"
	"net/http"
	"os"
	"time"
)

const kid = "harness-1"

func b64(b []byte) string { return base64.RawURLEncoding.EncodeToString(b) }

func main() {
	if len(os.Args) != 2 {
		log.Fatal("usage: oidcstub <listen-addr>")
	}
	host, _, err := net.SplitHostPort(os.Args[1])
	if err != nil || (host != "127.0.0.1" && host != "localhost") {
		log.Fatal("oidcstub listens on loopback only")
	}
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		log.Fatal(err)
	}
	issuer := "http://" + os.Args[1]
	mux := http.NewServeMux()
	mux.HandleFunc("GET /.well-known/openid-configuration", func(w http.ResponseWriter, _ *http.Request) {
		_ = json.NewEncoder(w).Encode(map[string]interface{}{
			"issuer": issuer, "authorization_endpoint": issuer + "/auth", "token_endpoint": issuer + "/token",
			"jwks_uri": issuer + "/jwks", "response_types_supported": []string{"id_token"},
			"subject_types_supported": []string{"public"}, "id_token_signing_alg_values_supported": []string{"RS256"},
		})
	})
	mux.HandleFunc("GET /jwks", func(w http.ResponseWriter, _ *http.Request) {
		_ = json.NewEncoder(w).Encode(map[string]interface{}{"keys": []map[string]interface{}{{
			"kty": "RSA", "kid": kid, "use": "sig", "alg": "RS256",
			"n": b64(key.PublicKey.N.Bytes()), "e": b64(big.NewInt(int64(key.PublicKey.E)).Bytes()),
		}}})
	})
	mux.HandleFunc("POST /mint", func(w http.ResponseWriter, r *http.Request) {
		claims := map[string]interface{}{}
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<16)).Decode(&claims); err != nil {
			http.Error(w, "bad claims", http.StatusBadRequest)
			return
		}
		now := time.Now()
		claims["iss"] = issuer
		claims["iat"] = now.Unix()
		if _, ok := claims["exp"]; !ok {
			claims["exp"] = now.Add(time.Hour).Unix()
		}
		h, _ := json.Marshal(map[string]interface{}{"alg": "RS256", "typ": "JWT", "kid": kid})
		c, _ := json.Marshal(claims)
		in := b64(h) + "." + b64(c)
		sum := sha256.Sum256([]byte(in))
		sig, err := rsa.SignPKCS1v15(rand.Reader, key, crypto.SHA256, sum[:])
		if err != nil {
			http.Error(w, "sign", http.StatusInternalServerError)
			return
		}
		_, _ = w.Write([]byte(in + "." + b64(sig)))
	})
	log.Printf("oidcstub: issuer %s", issuer)
	log.Fatal(http.ListenAndServe(os.Args[1], mux))
}
