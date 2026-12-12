package manager

import (
	"bufio"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"time"
)

// Lo que rodea a una actualización de plugins: ver qué cambia antes (update --dry-run), deshacerla
// (rollback), limpiar lo que no es del plugin (clean) y ver si el proyecto quedó roto (check).

// Zips que bajó un update --dry-run, para no volver a bajarlos al confirmar. Con punto: kitDir()
// borra las demás carpetas de pluginkit/.
func kitCacheDir() string { return filepath.Join(godotDir, "pluginkit", ".cache") }

// Borra los zips de la caché de más de un día: el que no se confirmó enseguida, no se confirma.
func pruneKitCache() {
	dir := kitCacheDir()
	ents, _ := os.ReadDir(dir)
	for _, e := range ents {
		if info, err := e.Info(); err == nil && time.Since(info.ModTime()) > tempMaxAge {
			os.Remove(filepath.Join(dir, e.Name()))
		}
	}
}

// plugins update --dry-run: qué archivos agregaría, cambiaría y borraría cada actualización.
func reportChanges(r map[string]any) {
	out.step("%s: %s -> %s", str(r["name"]), str(r["from"]), str(r["version"]))
	for _, g := range []struct{ key, mark, what string }{
		{"added", "+", "nuevos"}, {"changed", "~", "cambian"}, {"removed", "-", "se borran"}, {"kept", "=", "cambiados a mano, quedan"},
	} {
		files := anySlice(r[g.key])
		if len(files) == 0 || out.isJSON() {
			continue
		}
		fmt.Printf("  %s (%d):\n", g.what, len(files))
		for _, p := range files {
			fmt.Printf("    %s %s\n", g.mark, str(p))
		}
	}
	if n := len(anySlice(r["overwritten"])); n > 0 {
		out.warn("%d archivos de %s no son suyos o se cambiaron a mano: hace falta --force", n, str(r["name"]))
	}
}

// plugins rollback <nombre> [--dry-run]: vuelve a la versión de antes de la última actualización
// (con los que se actualizan junto con él) y activa o desactiva en project.godot lo que cambió de
// carpeta. Con --dry-run, dice qué archivos cambiados a mano se perderían.
func cmdPluginsRollback(proj string, args []string) (map[string]any, error) {
	rest, f, err := parseKitFlags(args, "--dry-run")
	if err != nil {
		return nil, err
	}
	if len(rest) != 1 {
		return nil, errf(codeInvalidArgs, "uso: godot-manager plugins rollback <nombre> [--dry-run]")
	}
	before := findPluginDirs(filepath.Join(proj, "addons"))
	res, err := newKitRun(proj, f).call("rollback", rest[0])
	if err != nil {
		return nil, err
	}
	back := anySlice(res["rolled_back"])
	for _, it := range back {
		r := anyMap(it)
		verb := "volvió"
		if f.dryRun {
			verb = "volvería"
		}
		out.step("%s %s a %s (está en %s)", str(r["name"]), verb, str(r["version"]), str(r["from"]))
		if mod := anySlice(r["modified"]); len(mod) > 0 {
			out.warn("se pierden cambios a mano en: %s", joinAny(mod))
		}
	}
	if f.dryRun {
		return res, nil
	}
	return res, syncUpdatedPlugins(proj, before, back, res)
}

// plugins clean <nombre> [--dry-run]: borra los archivos de sus carpetas de addons/ que no son
// suyos (restos de una instalación a mano o archivos que creó el plugin).
func cmdPluginsClean(proj string, args []string) (map[string]any, error) {
	rest, f, err := parseKitFlags(args, "--dry-run")
	if err != nil {
		return nil, err
	}
	if len(rest) != 1 {
		return nil, errf(codeInvalidArgs, "uso: godot-manager plugins clean <nombre> [--dry-run]")
	}
	res, err := newKitRun(proj, f).call("clean", rest[0])
	if err != nil {
		return nil, err
	}
	files := anySlice(res["files"])
	switch {
	case len(files) == 0:
		out.step("%s no tiene archivos de más", rest[0])
	case f.dryRun:
		out.step("Archivos de %s que no son de la versión instalada (se borran sin --dry-run):", rest[0])
		if !out.isJSON() {
			for _, p := range files {
				fmt.Println("  " + str(p))
			}
		}
	default:
		out.step("Se borraron %d archivos de %s que no eran de la versión instalada", len(files), rest[0])
	}
	return res, nil
}

type importError struct {
	Path    string `json:"path"` // relativa al proyecto
	Line    int    `json:"line"`
	Message string `json:"message"`
}

// Los errores de scripts de la salida de godot --import, sin repetir: "SCRIPT ERROR: …" seguida
// de "at: … (res://a/b.gd:12)", o "ERROR: Failed to load script \"res://a/b.gd\" …".
func parseImportErrors(output string) []importError {
	var errs []importError
	pending := ""
	sc := bufio.NewScanner(strings.NewReader(output))
	sc.Buffer(make([]byte, 64*1024), 1<<20)
	for sc.Scan() {
		line := strings.TrimSpace(sc.Text())
		if msg, ok := strings.CutPrefix(line, "SCRIPT ERROR: "); ok {
			pending = msg
			continue
		}
		var e importError
		if _, rest, ok := strings.Cut(line, `Failed to load script "res://`); ok {
			path, _, _ := strings.Cut(rest, `"`)
			e = importError{Path: path, Message: line}
		} else if _, rest, ok := strings.Cut(line, "(res://"); ok && pending != "" && strings.HasPrefix(line, "at:") {
			where, _, _ := strings.Cut(rest, ")")
			path, num, _ := strings.Cut(where, ":")
			e.Line, _ = strconv.Atoi(num)
			e.Path, e.Message = path, pending
		} else {
			continue
		}
		pending = ""
		if !slices.Contains(errs, e) {
			errs = append(errs, e)
		}
	}
	return errs
}

// plugins check [<nombre>...]: abre el proyecto sin ventana con su Godot (godot --import) y junta
// los errores de scripts dentro de las carpetas de cada plugin de plugins.lock. Sirve para ver si
// una actualización rompió algo (y deshacerla con plugins rollback).
func cmdPluginsCheck(proj string, args []string) (map[string]any, error) {
	rest, _, err := parseKitFlags(args)
	if err != nil {
		return nil, err
	}
	lock := readLock(proj)
	for _, n := range rest {
		if _, ok := lock[n]; !ok {
			return nil, errf(codeNoPlugin, "'%s' no está en plugins.lock", n)
		}
	}
	r, err := resolve()
	if err != nil {
		return nil, err
	}
	out.step("Abriendo el proyecto con Godot %s para ver si cargan los plugins…", r.Version)
	cmd := exec.Command(consoleBinary(r.Path), "--headless", "--path", proj, "--import")
	setKillOnParentExit(cmd)
	var buf limitedBuffer
	buf.limit = 1 << 20
	cmd.Stdout, cmd.Stderr = &buf, &buf
	if err := cmd.Run(); err != nil {
		if _, exited := err.(*exec.ExitError); !exited {
			return nil, launchError(r.Path, err)
		}
	}
	errs := parseImportErrors(buf.String())
	plugins := []map[string]any{}
	broken := 0
	for name, e := range lock {
		if len(rest) > 0 && !slices.Contains(rest, name) {
			continue
		}
		mine := []importError{}
		for _, ie := range errs {
			if slices.ContainsFunc(e.Folders, func(f string) bool { return strings.HasPrefix(ie.Path, f+"/") }) {
				mine = append(mine, ie)
			}
		}
		if len(mine) > 0 {
			broken++
			out.warn("%s %s tiene errores:", name, e.Version)
			if !out.isJSON() {
				for _, ie := range mine {
					where := "res://" + ie.Path
					if ie.Line > 0 {
						where += fmt.Sprintf(":%d", ie.Line)
					}
					fmt.Printf("  %s: %s\n", where, ie.Message)
				}
			}
		}
		plugins = append(plugins, map[string]any{"name": name, "version": e.Version, "errors": mine, "rollback": rollbackVersion(proj, name)})
	}
	slices.SortFunc(plugins, func(a, b map[string]any) int { return strings.Compare(str(a["name"]), str(b["name"])) })
	if broken == 0 {
		out.step("Los plugins cargan sin errores de scripts.")
	}
	return map[string]any{"godot": r.Version, "plugins": plugins, "broken": broken}, nil
}
