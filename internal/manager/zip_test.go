package manager

import (
	"archive/zip"
	"errors"
	"os"
	"path/filepath"
	"runtime"
	"testing"
)

type zipEntrySpec struct {
	name string
	body string
	mode os.FileMode
}

func makeZipFile(t *testing.T, entries []zipEntrySpec) string {
	t.Helper()
	p := filepath.Join(t.TempDir(), "test.zip")
	f, err := os.Create(p)
	if err != nil {
		t.Fatal(err)
	}
	zw := zip.NewWriter(f)
	for _, e := range entries {
		h := &zip.FileHeader{Name: e.name, Method: zip.Deflate}
		if e.mode != 0 {
			h.SetMode(e.mode)
		}
		w, err := zw.CreateHeader(h)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := w.Write([]byte(e.body)); err != nil {
			t.Fatal(err)
		}
	}
	if err := zw.Close(); err != nil {
		t.Fatal(err)
	}
	if err := f.Close(); err != nil {
		t.Fatal(err)
	}
	return p
}

func TestExtractZipRejectsTraversal(t *testing.T) {
	z := makeZipFile(t, []zipEntrySpec{
		{name: "../evil.txt", body: "nope", mode: 0o644},
	})
	dest := filepath.Join(t.TempDir(), "dest")
	if err := extractZip(z, dest, nil); err == nil {
		t.Fatal("esperaba error por ruta con ..")
	}
}

func TestExtractZipRejectsSymlinkEscape(t *testing.T) {
	if runtime.GOOS == "windows" {
		return
	}
	outside := t.TempDir()
	dest := filepath.Join(t.TempDir(), "dest")

	// Symlink absoluto apuntando afuera
	zAbs := makeZipFile(t, []zipEntrySpec{
		{name: "link", body: outside, mode: os.ModeSymlink | 0o777},
		{name: "link/pwn.txt", body: "pwned", mode: 0o644},
	})
	if err := extractZip(zAbs, dest, nil); err == nil {
		t.Fatal("esperaba error por symlink absoluto")
	}
	if exists(filepath.Join(outside, "pwn.txt")) {
		t.Fatal("escribió fuera de dest mediante symlink absoluto")
	}

	// Symlink relativo escapando de dest
	zRel := makeZipFile(t, []zipEntrySpec{
		{name: "sub/link", body: "../../outside", mode: os.ModeSymlink | 0o777},
	})
	if err := extractZip(zRel, filepath.Join(t.TempDir(), "dest2"), nil); err == nil {
		t.Fatal("esperaba error por symlink relativo fuera de dest")
	}

	// Symlink relativo válido dentro de dest
	zOk := makeZipFile(t, []zipEntrySpec{
		{name: "a/file.txt", body: "ok", mode: 0o644},
		{name: "a/link.txt", body: "file.txt", mode: os.ModeSymlink | 0o777},
	})
	destOk := filepath.Join(t.TempDir(), "dest3")
	if err := extractZip(zOk, destOk, nil); err != nil {
		t.Fatalf("symlink válido dentro de dest falló: %v", err)
	}
	if !exists(filepath.Join(destOk, "a", "link.txt")) {
		t.Fatal("no se creó el symlink válido")
	}
}

func TestCmdTemplatesRejectsInvalidVersion(t *testing.T) {
	_, err := cmdTemplates([]string{"../../evil"})
	if err == nil {
		t.Fatal("esperaba error para versión con ..")
	}
	var ce *cliError
	if !errors.As(err, &ce) || ce.Code != codeInvalidArgs {
		t.Fatalf("esperaba codeInvalidArgs, obtuve %v", err)
	}
}
