//go:build ignore

// Chequea los números de CONSTRAINTS.md contra tools/constraints.json:
//
//	go run tools/constraints.go           falla si algo empeoró
//	go run tools/constraints.go -ratchet  guarda los valores de hoy si mejoraron (nunca los afloja)
//
// "max": no puede subir (deuda que se va pagando). "min": no puede bajar (tests, cobertura).
// "allow_unused_gd": funciones de GDScript sin uso permitidas por ahora (ver Excepciones).
package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"slices"
	"strconv"
	"strings"
)

const baselineFile = "tools/constraints.json"

type baseline struct {
	Max           map[string]float64 `json:"max"`
	Min           map[string]float64 `json:"min"`
	AllowUnusedGD []string           `json:"allow_unused_gd"`
}

// Archivos de un glob recursivo simple: dir y extensión, sin las carpetas que se saltean.
func files(dir, ext string, skip ...string) []string {
	var out []string
	filepath.WalkDir(dir, func(p string, d os.DirEntry, err error) error {
		if err != nil {
			return nil
		}
		if d.IsDir() && (slices.Contains(skip, filepath.ToSlash(p)) || strings.HasPrefix(d.Name(), ".")) && p != dir {
			return filepath.SkipDir
		}
		if !d.IsDir() && strings.HasSuffix(p, ext) {
			out = append(out, p)
		}
		return nil
	})
	return out
}

func read(p string) string {
	b, _ := os.ReadFile(p)
	return string(b)
}

// Cuántas veces aparece re en los archivos.
func count(re string, paths []string) float64 {
	r := regexp.MustCompile(re)
	n := 0
	for _, p := range paths {
		n += len(r.FindAllStringIndex(read(p), -1))
	}
	return float64(n)
}

// Los test_*.gd de la GUI (sin test_case.gd ni run_tests.gd, que definen skip()).
func guiTestFiles() []string {
	var out []string
	for _, p := range files("ui/tests", ".gd") {
		if strings.HasPrefix(filepath.Base(p), "test_") {
			out = append(out, p)
		}
	}
	return out
}

func goFiles(tests bool) []string {
	var out []string
	for _, p := range append(files("internal", ".go"), files("cmd", ".go")...) {
		if strings.HasSuffix(p, "_test.go") == tests {
			out = append(out, p)
		}
	}
	return out
}

// Funciones de GDScript de ui/ que nadie usa fuera de los tests.
func unusedGD() []string {
	all := files("ui", ".gd", "ui/addons", "ui/tests")
	scenes := files("ui", ".tscn", "ui/addons", "ui/tests")
	var text strings.Builder
	for _, p := range append(all, scenes...) {
		text.WriteString(read(p) + "\n")
	}
	src := text.String()
	builtin := regexp.MustCompile(`^_(ready|process|physics_process|init|input|unhandled_input|exit_tree|enter_tree|notification|draw|gui_input|to_string|make_custom_tooltip)$`)
	def := regexp.MustCompile(`(?m)^(?:static )?func ([A-Za-z0-9_]+)`)
	var out []string
	for _, p := range all {
		for _, m := range def.FindAllStringSubmatch(read(p), -1) {
			name := m[1]
			if builtin.MatchString(name) {
				continue
			}
			uses := len(regexp.MustCompile(`\b`+name+`\b`).FindAllString(src, -1))
			defs := len(regexp.MustCompile(`func `+name+`\b`).FindAllString(src, -1))
			if uses-defs <= 0 {
				out = append(out, p+":"+name)
			}
		}
	}
	slices.Sort(out)
	return slices.Compact(out)
}

func goCoverage() float64 {
	prof := filepath.Join(os.TempDir(), "gm-constraints-cover.out")
	defer os.Remove(prof)
	if err := exec.Command("go", "test", "-coverprofile="+prof, "./internal/...").Run(); err != nil {
		fmt.Fprintln(os.Stderr, "go test falló:", err)
		os.Exit(1)
	}
	b, _ := exec.Command("go", "tool", "cover", "-func="+prof).Output()
	lines := strings.Split(strings.TrimSpace(string(b)), "\n")
	f := strings.Fields(lines[len(lines)-1])
	v, _ := strconv.ParseFloat(strings.TrimSuffix(f[len(f)-1], "%"), 64)
	return v
}

func measure() map[string]float64 {
	uiCode := files("ui", ".gd", "ui/addons", "ui/tests")
	return map[string]float64{
		// Hallazgo 5: la lista de comandos va en una tabla, no en `cmd == "x" || ...`.
		"go_cmd_name_comparisons": count(`cmd == "`, goFiles(false)),
		// Hallazgo 6: un solo parser de opciones.
		"go_handrolled_flag_loops": count(`for (?:_|i), (?:a|opt) := range args|for i := 0; i < len\(args\)`, goFiles(false)),
		// Hallazgo 9: una sola búsqueda subiendo carpetas.
		"go_walkup_loops": count(`parent := filepath\.Dir\(dir\)`, goFiles(false)),
		// Hallazgo 7: sin compatibilidad con CLIs viejos.
		"gd_old_cli_compat_markers": count(`\((?:CLI )?2\.[0-9]+(?:\.[0-9]+)?\+\)|# 2\.[0-9]+\+|CLI (?:anterior|viejo|más viejo)|\(C\.[0-9]+\)|anterior a C\.`, uiCode),
		// Hallazgo 3: versions_changed sale de un solo lugar.
		"gd_versions_changed_emits": count(`versions_changed\.emit\(`, uiCode),
		// Tests que se saltean: no pueden crecer sin una excepción.
		"skipped_tests":          count(`t\.Skip\(`, goFiles(true)) + count(`\bskip\(`, guiTestFiles()),
		"go_tests":               count(`(?m)^func Test`, goFiles(true)),
		"gui_tests":              count(`(?m)^func test_`, guiTestFiles()),
		"pluginkit_checks_calls": count(`\b(?:eq|ok)\(`, files("pluginkit/tests", ".gd")),
		"go_coverage_percent":    goCoverage(),
	}
}

func main() {
	ratchet := flag.Bool("ratchet", false, "guardar los valores de hoy si mejoraron")
	flag.Parse()
	var b baseline
	if err := json.Unmarshal([]byte(read(baselineFile)), &b); err != nil {
		fmt.Fprintln(os.Stderr, "no se pudo leer", baselineFile, err)
		os.Exit(1)
	}
	now := measure()
	bad := 0
	for k, limit := range b.Max {
		if now[k] > limit {
			fmt.Printf("EMPEORÓ  %s: %g (máximo %g)\n", k, now[k], limit)
			bad++
		} else if *ratchet {
			b.Max[k] = now[k]
		}
	}
	for k, limit := range b.Min {
		if now[k] < limit {
			fmt.Printf("BAJÓ     %s: %g (mínimo %g)\n", k, now[k], limit)
			bad++
		} else if *ratchet {
			b.Min[k] = now[k]
		}
	}
	for _, f := range unusedGD() {
		if !slices.Contains(b.AllowUnusedGD, f) {
			fmt.Printf("SIN USO  %s (borrala, o usala fuera de los tests)\n", f)
			bad++
		}
	}
	if bad > 0 {
		fmt.Printf("%d constraints sin cumplir (ver CONSTRAINTS.md)\n", bad)
		os.Exit(1)
	}
	if *ratchet {
		data, _ := json.MarshalIndent(b, "", "  ")
		os.WriteFile(baselineFile, append(data, '\n'), 0o644)
		fmt.Println("constraints.json actualizado con los valores de hoy")
	}
	fmt.Println("constraints OK")
}
