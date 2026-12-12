package manager

import (
	"slices"
	"testing"
)

// La salida de godot --import de Godot 4.8 con un plugin que no parsea.
const importOutput = `[  66% ] first_scan_filesystem | Inicializando plugins...
SCRIPT ERROR: Parse Error: Could not preload resource script "res://addons/bad/helper.gd".
          at: GDScript::reload (res://addons/bad/plugin.gd:3)
SCRIPT ERROR: Parse Error: Cannot assign a value of type "String" as "int".
          at: GDScript::reload (res://addons/bad/plugin.gd:5)
SCRIPT ERROR: Parse Error: Cannot assign a value of type "String" as "int".
          at: GDScript::reload (res://addons/bad/plugin.gd:5)
ERROR: Failed to load script "res://addons/bad/plugin.gd" with error "Parse error".
   at: load (modules/gdscript/gdscript_resource_format.cpp:50)
ERROR: something unrelated
   at: foo (core/x.cpp:1)
`

func TestParseImportErrors(t *testing.T) {
	got := parseImportErrors(importOutput)
	want := []importError{
		{Path: "addons/bad/plugin.gd", Line: 3, Message: `Parse Error: Could not preload resource script "res://addons/bad/helper.gd".`},
		{Path: "addons/bad/plugin.gd", Line: 5, Message: `Parse Error: Cannot assign a value of type "String" as "int".`},
		{Path: "addons/bad/plugin.gd", Message: `ERROR: Failed to load script "res://addons/bad/plugin.gd" with error "Parse error".`},
	}
	if !slices.Equal(got, want) {
		t.Errorf("errores de scripts, sin repetir y sin los del motor:\n got %+v\nwant %+v", got, want)
	}
	if len(parseImportErrors("[ DONE ] first_scan_filesystem\n")) != 0 {
		t.Error("sin errores no hay nada")
	}
}

func TestRollbackCleanCheckArgs(t *testing.T) {
	proj := t.TempDir()
	for _, c := range []struct {
		fn   func(string, []string) (map[string]any, error)
		args []string
	}{
		{cmdPluginsRollback, nil}, {cmdPluginsRollback, []string{"a", "b"}},
		{cmdPluginsClean, nil}, {cmdPluginsClean, []string{"--nope", "a"}},
	} {
		if _, err := c.fn(proj, c.args); err == nil {
			t.Errorf("%v tendría que fallar", c.args)
		}
	}
	if _, err := cmdPluginsCheck(proj, []string{"no-esta"}); err == nil {
		t.Error("check de uno que no está en plugins.lock tiene que fallar")
	}
}
