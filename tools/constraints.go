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
			out = append(out, filepath.ToSlash(p))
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

// Máxima cantidad de líneas entre los archivos dados.
func maxLines(paths []string) float64 {
	maxN := 0
	for _, p := range paths {
		s := read(p)
		if s == "" {
			continue
		}
		n := strings.Count(s, "\n")
		if !strings.HasSuffix(s, "\n") {
			n++
		}
		if n > maxN {
			maxN = n
		}
	}
	return float64(maxN)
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

// Funciones de GDScript de ui/ y pluginkit/ que nadie usa fuera de los tests.
func unusedGD() []string {
	uiScripts := files("ui", ".gd", "ui/addons", "ui/tests")
	pkScripts := files("pluginkit", ".gd", "pluginkit/tests")
	scenes := files("ui", ".tscn", "ui/addons", "ui/tests")

	allScripts := append(append([]string{}, uiScripts...), pkScripts...)
	var text strings.Builder
	for _, p := range append(append([]string{}, allScripts...), scenes...) {
		text.WriteString(read(p) + "\n")
	}
	src := text.String()

	builtin := regexp.MustCompile(`^_(ready|process|physics_process|init|initialize|input|unhandled_input|exit_tree|enter_tree|notification|draw|gui_input|to_string|make_custom_tooltip)$`)
	def := regexp.MustCompile(`(?m)^(?:static )?func ([A-Za-z0-9_]+)`)
	var out []string
	for _, p := range allScripts {
		for _, m := range def.FindAllStringSubmatch(read(p), -1) {
			name := m[1]
			if builtin.MatchString(name) {
				continue
			}
			q := regexp.QuoteMeta(name)
			uses := len(regexp.MustCompile(`\b`+q+`\b`).FindAllString(src, -1))
			defs := len(regexp.MustCompile(`func `+q+`\b`).FindAllString(src, -1))
			if uses-defs <= 0 {
				out = append(out, p+":"+name)
			}
		}
	}
	slices.Sort(out)
	return slices.Compact(out)
}

func goCoverage() float64 {
	tmp, err := os.CreateTemp("", "gm-constraints-cover-*.out")
	if err != nil {
		fmt.Fprintln(os.Stderr, "no se pudo crear archivo temporal de cobertura:", err)
		os.Exit(1)
	}
	prof := tmp.Name()
	tmp.Close()
	defer os.Remove(prof)

	if err := exec.Command("go", "test", "-coverprofile="+prof, "./internal/...").Run(); err != nil {
		fmt.Fprintln(os.Stderr, "go test falló:", err)
		os.Exit(1)
	}
	b, err := exec.Command("go", "tool", "cover", "-func="+prof).Output()
	if err != nil {
		fmt.Fprintln(os.Stderr, "go tool cover falló:", err)
		os.Exit(1)
	}
	lines := strings.Split(strings.TrimSpace(string(b)), "\n")
	if len(lines) == 0 {
		fmt.Fprintln(os.Stderr, "go tool cover devolvió salida vacía")
		os.Exit(1)
	}
	f := strings.Fields(lines[len(lines)-1])
	if len(f) == 0 {
		fmt.Fprintln(os.Stderr, "no se pudo leer el total de cobertura")
		os.Exit(1)
	}
	v, err := strconv.ParseFloat(strings.TrimSuffix(f[len(f)-1], "%"), 64)
	if err != nil {
		fmt.Fprintln(os.Stderr, "porcentaje de cobertura inválido:", err)
		os.Exit(1)
	}
	return v
}

func measure() map[string]float64 {
	goProd := goFiles(false)
	goTests := goFiles(true)
	uiCode := files("ui", ".gd", "ui/addons", "ui/tests")
	uiNoTheme := files("ui", ".gd", "ui/addons", "ui/tests", "ui/theme")
	pkCode := files("pluginkit", ".gd", "pluginkit/tests")
	allGDProd := append(append([]string{}, uiCode...), pkCode...)
	screensAndDialogs := append(files("ui/screens", ".gd"), files("ui/dialogs", ".gd")...)
	internalProd := func() []string {
		var out []string
		for _, p := range files("internal", ".go") {
			if !strings.HasSuffix(p, "_test.go") {
				out = append(out, p)
			}
		}
		return out
	}()

	return map[string]float64{
		// Hallazgo 5: la lista de comandos va en una tabla, no en `cmd == "x" || ...`.
		"go_cmd_name_comparisons": count(`cmd == "`, goProd),
		// Hallazgo 6: un solo parser de opciones.
		"go_handrolled_flag_loops": count(`for (?:_|i), (?:a|opt) := range args|for i := 0; i < len\(args\)`, goProd),
		// Hallazgo 9: una sola búsqueda subiendo carpetas.
		"go_walkup_loops": count(`parent := filepath\.Dir\(dir\)`, goProd),
		// Hallazgo 7: sin compatibilidad con CLIs viejos.
		"gd_old_cli_compat_markers": count(`\((?:CLI )?2\.[0-9]+(?:\.[0-9]+)?\+\)|# 2\.[0-9]+\+|CLI (?:anterior|viejo|más viejo)|\(C\.[0-9]+\)|anterior a C\.`, uiCode),
		// Hallazgo 3: versions_changed sale de un solo lugar.
		"gd_versions_changed_emits": count(`versions_changed\.emit\(`, uiCode),
		// Hallazgo 46: evitar que los god files sigan creciendo.
		"go_max_file_lines": maxLines(goProd),
		"gd_max_file_lines": maxLines(allGDProd),
		// Hallazgos 8, 22, 34, 38: banderas booleanas de estado sueltas en pantallas y diálogos.
		"gd_screen_bool_flags": count(`(?m)^var (?:_[A-Za-z0-9_]+|busy)(?:\s*:\s*bool|\s*:=\s*(?:true|false))\b`, screensAndDialogs),
		// Hallazgo 29: variables globales de paquete en internal/manager.
		"go_pkg_mutable_vars": count(`(?m)^var [A-Za-z_][A-Za-z0-9_]*\b`, internalProd),
		// Hallazgo 16: compilación de RegEx dentro de funciones/bucles (hot paths).
		"hot_regex_compiles": count(`(?m)^\t+.*regexp\.MustCompile\(`, goProd) + count(`(?m)^\t+.*RegEx\.create_from_string\(`, allGDProd),
		// Hallazgo 49: colores hardcodeados fuera de ui/theme/.
		"gd_hardcoded_colors": count(`\bColor\(|"#[0-9a-fA-F]{6}(?:[0-9a-fA-F]{2})?"`, uiNoTheme),
		// Tests que se saltean: no pueden crecer sin una excepción.
		"skipped_tests": count(`t\.Skip\(`, goTests) + count(`\bskip\(`, guiTestFiles()),
		"go_tests":      count(`(?m)^func Test`, goTests),
		"gui_tests":     count(`(?m)^func test_`, guiTestFiles()),
		// Hallazgo 37: contar tanto eq( como check( en pluginkit/tests/.
		"pluginkit_checks_calls": count(`\b(?:eq|check)\(`, files("pluginkit/tests", ".gd")),
		"go_coverage_percent":    goCoverage(),
	}
}

func main() {
	ratchet := flag.Bool("ratchet", false, "guardar los valores de hoy si mejoraron")
	printOnly := flag.Bool("print", false, "imprimir las métricas actuales en JSON y salir")
	flag.Parse()

	now := measure()
	if *printOnly {
		data, _ := json.MarshalIndent(now, "", "  ")
		fmt.Println(string(data))
		return
	}

	raw, err := os.ReadFile(baselineFile)
	if err != nil {
		fmt.Fprintln(os.Stderr, "no se pudo leer", baselineFile, err)
		os.Exit(1)
	}
	var b baseline
	if err := json.Unmarshal(raw, &b); err != nil {
		fmt.Fprintln(os.Stderr, "JSON inválido en", baselineFile, err)
		os.Exit(1)
	}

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
		data, err := json.MarshalIndent(b, "", "  ")
		if err != nil {
			fmt.Fprintln(os.Stderr, "no se pudo serializar", baselineFile, err)
			os.Exit(1)
		}
		if err := os.WriteFile(baselineFile, append(data, '\n'), 0o644); err != nil {
			fmt.Fprintln(os.Stderr, "no se pudo guardar", baselineFile, err)
			os.Exit(1)
		}
		fmt.Println("constraints.json actualizado con los valores de hoy")
	}
	fmt.Println("constraints OK")
}
