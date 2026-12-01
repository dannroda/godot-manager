package manager

import (
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"testing"
)

func TestDownloadVerified(t *testing.T) {
	payload := []byte("contenido-de-prueba-godot")
	sumBytes := sha256.Sum256(payload)
	goodSum := hex.EncodeToString(sumBytes[:])

	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Write(payload)
	}))
	defer srv.Close()

	capture(t, modeJSON)

	// 1. Checksum válido
	destOK := filepath.Join(t.TempDir(), "ok.zip")
	if err := downloadVerified(srv.URL+"/ok.zip", destOK, "sha256", goodSum, false); err != nil {
		t.Fatalf("descarga válida falló: %v", err)
	}
	if !exists(destOK) {
		t.Fatal("el archivo descargado no existe")
	}

	// 2. Checksum distinto -> codeChecksum y borra el archivo
	destBad := filepath.Join(t.TempDir(), "bad.zip")
	err := downloadVerified(srv.URL+"/bad.zip", destBad, "sha256", "0000000000000000000000000000000000000000000000000000000000000000", false)
	var ce *cliError
	if !errors.As(err, &ce) || ce.Code != codeChecksum {
		t.Fatalf("esperaba codeChecksum, obtuve: %v", err)
	}
	if exists(destBad) {
		t.Fatal("el archivo con checksum inválido debería haberse borrado")
	}

	// 3. Sin checksum y noVerify=false -> codeChecksum
	destNoSum := filepath.Join(t.TempDir(), "nosum.zip")
	err = downloadVerified(srv.URL+"/nosum.zip", destNoSum, "sha256", "", false)
	if !errors.As(err, &ce) || ce.Code != codeChecksum {
		t.Fatalf("sin checksum esperaba codeChecksum, obtuve: %v", err)
	}
	if exists(destNoSum) {
		t.Fatal("no debería escribir archivo cuando falta checksum")
	}

	// 4. Sin checksum y noVerify=true -> permitido con aviso
	if err := downloadVerified(srv.URL+"/nosum.zip", destNoSum, "sha256", "", true); err != nil {
		t.Fatalf("con noVerify=true esperaba éxito, obtuve: %v", err)
	}
	if !exists(destNoSum) {
		t.Fatal("con noVerify=true el archivo debería existir")
	}
}
