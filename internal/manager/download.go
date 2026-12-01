package manager

import (
	"crypto/sha256"
	"crypto/sha512"
	"encoding/hex"
	"errors"
	"hash"
	"io"
	"net/http"
	"os"
	"path"
	"strings"
)

func newHash(algo string) hash.Hash {
	if algo == "sha512" {
		return sha512.New()
	}
	return sha256.New()
}

// Descarga url a dest y compara su hash contra expected.
// algo: sha256 | sha512. Si expected esta vacio, falla con codeChecksum salvo
// que noVerify sea true.
func downloadVerified(url, dest, algo, expected string, noVerify bool) error {
	out.step("Descargando %s...", url)
	resp, err := httpGet(url)
	if errors.Is(err, errNotFound) {
		return errf(codeNoRelease, "no se pudo descargar %s (no existe). Revisa el tag exacto con 'godot-manager list-remote'", path.Base(url))
	}
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	return downloadFromResponse(resp, path.Base(url), 0, dest, algo, expected, noVerify)
}

func downloadFromResponse(resp *http.Response, label string, fallbackSize int64, dest, algo, expected string, noVerify bool) error {
	if expected == "" && !noVerify {
		return errf(codeChecksum, "no hay checksum publicado para %s (usa --no-verify para omitir la verificacion)", label)
	}
	f, err := os.Create(dest)
	if err != nil {
		return err
	}
	h := newHash(algo)
	total := resp.ContentLength
	if total <= 0 {
		total = fallbackSize
	}
	p := newProgress(total)
	p.label = label
	_, err = io.Copy(io.MultiWriter(f, h, p), resp.Body)
	p.finish()
	if cerr := f.Close(); err == nil {
		err = cerr
	}
	if err != nil {
		os.Remove(dest)
		return errf(codeNetwork, "descarga interrumpida: %v", err)
	}
	if expected == "" {
		out.warn("no hay checksum publicado para %s, se omite verificacion", label)
		return nil
	}
	actual := hex.EncodeToString(h.Sum(nil))
	if !strings.EqualFold(actual, expected) {
		os.Remove(dest)
		return errf(codeChecksum, "el checksum de %s no coincide\n  esperado: %s\n  obtenido: %s",
			label, expected, actual)
	}
	out.step("Checksum verificado OK")
	return nil
}
