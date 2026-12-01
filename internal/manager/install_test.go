package manager

import (
	"bytes"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

func TestMainResetsGlobals(t *testing.T) {
	pv, pg, pt := versionsDir, godotDir, templatesBase
	t.Cleanup(func() { versionsDir, godotDir, templatesBase = pv, pg, pt })
	t.Setenv("GODOT_DIR", t.TempDir())

	var buf bytes.Buffer
	prevOut := out
	t.Cleanup(func() { out = prevOut })
	out = &output{stdout: &buf, stderr: &buf}

	if code := Main([]string{"--json", "version"}); code != 0 {
		t.Fatalf("Main(--json version) devolvió %d", code)
	}
	if !out.isJSON() {
		t.Fatal("esperaba modo JSON tras --json")
	}

	buf.Reset()
	if code := Main([]string{"version"}); code != 0 {
		t.Fatalf("Main(version) devolvió %d", code)
	}
	if out.isJSON() {
		t.Fatal("Main no reseteó out.mode a texto")
	}
}

func TestCmdAddRejectsDashAndForceStages(t *testing.T) {
	if runtime.GOOS == "windows" {
		return
	}
	pv, pg := versionsDir, godotDir
	t.Cleanup(func() { versionsDir, godotDir = pv, pg })
	godotDir = t.TempDir()
	versionsDir = filepath.Join(godotDir, "versions")
	capture(t, modeJSON)

	bin := filepath.Join(t.TempDir(), "fake-godot")
	os.WriteFile(bin, []byte("#!/bin/sh\necho v1\n"), 0o755)

	if _, err := cmdAdd([]string{"-x", bin}); err == nil {
		t.Fatal("cmdAdd aceptó '-x' como nombre")
	}

	if _, err := cmdAdd([]string{"mio", bin}); err != nil {
		t.Fatalf("cmdAdd inicial falló: %v", err)
	}
	if _, err := cmdAdd([]string{"mio", bin}); err == nil {
		t.Fatal("cmdAdd sin --force debería fallar si ya existe")
	}
	// Reemplazo con --force mantiene la versión funcional
	bin2 := filepath.Join(t.TempDir(), "fake-godot-2")
	os.WriteFile(bin2, []byte("#!/bin/sh\necho v2\n"), 0o755)
	if _, err := cmdAdd([]string{"mio", bin2, "--force"}); err != nil {
		t.Fatalf("cmdAdd --force falló: %v", err)
	}
	got, ok := versionBinary("mio")
	if !ok {
		t.Fatal("no se encontró el binario tras --force")
	}
	b, _ := os.ReadFile(got)
	if !strings.Contains(string(b), "v2") {
		t.Fatalf("esperaba binario v2, obtuve: %q", string(b))
	}
}

func TestRemoveManagedRollbackOnKitFailure(t *testing.T) {
	pv, pg := versionsDir, godotDir
	t.Cleanup(func() { versionsDir, godotDir = pv, pg })
	godotDir = t.TempDir()
	versionsDir = filepath.Join(godotDir, "versions") // vacío -> kitGodot falla
	prevYes := assumeYes
	assumeYes = true
	t.Cleanup(func() { assumeYes = prevYes })
	capture(t, modeJSON)

	proj := t.TempDir()
	writeFiles(t, proj, map[string]string{
		"project.godot":         "config_version=5\n\n[editor_plugins]\n\nenabled=PackedStringArray(\"res://addons/foo/plugin.cfg\")\n",
		"addons/foo/plugin.cfg": "[plugin]\nname=\"Foo\"\n",
		"plugins.json":          `{"plugins":{"foo":{"source":"github:me/foo"}}}`,
		"plugins.lock":          `{"schema":1,"plugins":{"foo":{"source":"github:me/foo","version":"1.0.0","folders":["addons/foo"]}}}`,
	})

	_, handled, err := removeManaged(proj, "foo")
	if !handled || err == nil {
		t.Fatalf("esperaba error de kitGodot con handled=true, obtuve handled=%v err=%v", handled, err)
	}
	if !strings.Contains(readFile(t, filepath.Join(proj, "project.godot")), "res://addons/foo/plugin.cfg") {
		t.Fatal("removeManaged no hizo rollback del plugin en project.godot al fallar kitRun")
	}
}

func TestLocalBinEmptyHomeErrors(t *testing.T) {
	if runtime.GOOS == "windows" {
		return
	}
	t.Setenv("HOME", "")
	if err := addToPath("/tmp/fake-gm"); err == nil {
		t.Fatal("addToPath con HOME vacío debería fallar")
	}
	if err := removeFromPath("/tmp/fake-gm"); err == nil {
		t.Fatal("removeFromPath con HOME vacío debería fallar")
	}
}
