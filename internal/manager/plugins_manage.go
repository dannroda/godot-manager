package manager

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"sort"
	"strconv"
	"strings"
)

// Plugins del Asset Store y de GitHub, con plugins.json (lo que se pide) y plugins.lock (lo que
// quedó instalado) en la raíz del proyecto. Lo hace la librería de pluginkit/ (ver pluginkit.go);
// acá se leen las opciones, se activan los plugins en project.godot y se muestra el resultado.

// Subcomandos de plugins que usan la librería y, con --json, emiten eventos de progreso.
var kitSubcommands = []string{"add", "install", "update", "rollback", "pin", "apply"}

// Opciones de los subcomandos que usan la librería. Devuelve los argumentos que quedan.
type kitFlags struct {
	godot, name                       string
	force, pin, pre, noEnable, dryRun bool
	page                              int
}

func parseKitFlags(args []string, allowed ...string) ([]string, kitFlags, error) {
	var bools, values []string
	for _, k := range allowed {
		switch k {
		case "--godot", "--name", "--page":
			values = append(values, k)
		default:
			bools = append(bools, k)
		}
	}
	rest, set, err := parseFlags(args, bools, values, nil)
	if err != nil {
		return nil, kitFlags{}, err
	}
	var f kitFlags
	f.godot = set["--godot"]
	f.name = set["--name"]
	_, f.force = set["--force"]
	_, f.pin = set["--pin"]
	_, f.pre = set["--prerelease"]
	_, f.noEnable = set["--no-enable"]
	_, f.dryRun = set["--dry-run"]
	if p, ok := set["--page"]; ok {
		n, err := strconv.Atoi(p)
		if err != nil || n < 1 {
			return nil, f, errf(codeInvalidArgs, "--page tiene que ser un número desde 1")
		}
		f.page = n
	}
	return rest, f, nil
}

func newKitRun(proj string, f kitFlags) kitRun {
	k := kitRun{proj: proj, godot: f.godot, force: f.force, dryRun: f.dryRun}
	if k.godot == "" {
		k.godot = projectGodot(proj)
	}
	return k
}

func warnUnknownGodot(k kitRun) {
	if k.godot == "" {
		out.warn("no se sabe qué Godot usa el proyecto (no tiene .godot-version ni config/features): no se filtran versiones de plugins (usá set-local o --godot)")
	}
}

func cmdPluginsSearch(proj string, args []string) (map[string]any, error) {
	rest, f, err := parseKitFlags(args, "--godot", "--page")
	if err != nil {
		return nil, err
	}
	// Sin texto: los mejor puntuados del Store (lo más parecido a "los más populares").
	query := strings.TrimSpace(strings.Join(rest, " "))
	k := newKitRun(proj, f)
	page := max(f.page, 1)
	res, err := k.call("search", query, strconv.Itoa(page))
	if err != nil {
		return nil, err
	}
	if out.isJSON() {
		return res, nil
	}
	assets := anySlice(res["assets"])
	if len(assets) == 0 {
		fmt.Println("No hay resultados en el Asset Store.")
		return nil, nil
	}
	for _, it := range assets {
		a := anyMap(it)
		kind := ""
		switch str(a["kind"]) {
		case "plugin":
			kind = " [plugin]"
		case "content":
			kind = " [recursos]"
		}
		if a["unverified"] == true {
			kind += fmt.Sprintf(" [sin verificar para Godot %s]", k.godot)
		}
		fmt.Printf("%s  %s (%s)%s\n", str(a["source"]), str(a["name"]), str(a["publisher"]), kind)
		if d := str(a["description"]); d != "" {
			fmt.Println("    " + d)
		}
	}
	if pages := int(num(res["pages"])); pages > page {
		fmt.Printf("(página %d de %d: --page %d para la siguiente)\n", page, pages, page+1)
	}
	return nil, nil
}

// Un .zip del disco va a la librería como file:<ruta absoluta> (la librería corre en otra carpeta).
func localZipSource(src string) string {
	path := strings.TrimPrefix(src, "file:")
	if !strings.HasSuffix(strings.ToLower(path), ".zip") || strings.Contains(path, "://") {
		return src
	}
	if abs, err := filepath.Abs(path); err == nil {
		path = abs
	}
	return "file:" + filepath.ToSlash(path)
}

func cmdPluginsAdd(proj string, args []string) (map[string]any, error) {
	rest, f, err := parseKitFlags(args, "--godot", "--name", "--pin", "--prerelease", "--force", "--no-enable")
	if err != nil {
		return nil, err
	}
	if len(rest) != 1 {
		return nil, errf(codeInvalidArgs, "uso: godot-manager plugins add <fuente>[@versión] [--pin] [--name n] [--prerelease] [--no-enable] [--force]")
	}
	k := newKitRun(proj, f)
	warnUnknownGodot(k)
	call := []string{"add", localZipSource(rest[0])}
	if f.name != "" {
		call = append(call, "--name", f.name)
	}
	if f.pin {
		call = append(call, "--pin")
	}
	if f.pre {
		call = append(call, "--prerelease")
	}
	res, err := k.call(call...)
	if err != nil {
		return nil, err
	}
	reportInstalled(res)
	if !f.noEnable {
		enabled, err := enableInstalled(proj, res)
		if err != nil {
			return nil, err
		}
		res["enabled"] = enabled
	}
	return res, nil
}

func cmdPluginsInstall(proj string, args []string) (map[string]any, error) {
	rest, f, err := parseKitFlags(args, "--godot", "--force")
	if err != nil {
		return nil, err
	}
	if len(rest) > 0 {
		return nil, errf(codeInvalidArgs, "sobra '%s' (install instala lo que dice plugins.json)", rest[0])
	}
	if !exists(filepath.Join(proj, "plugins.json")) {
		return nil, errf(codeNoPlugin, "%s no tiene plugins.json (se crea con 'godot-manager plugins add')", proj)
	}
	k := newKitRun(proj, f)
	warnUnknownGodot(k)
	res, err := k.call("install")
	if err != nil {
		return nil, err
	}
	for _, it := range anySlice(res["installed"]) {
		reportInstalled(anyMap(it))
	}
	if ok := anySlice(res["ok"]); len(ok) > 0 {
		out.step("Ya estaban instalados: %s", joinAny(ok))
	}
	if extra := anySlice(res["extra"]); len(extra) > 0 {
		out.warn("plugins.lock tiene plugins que ya no están en plugins.json: %s (godot-manager plugins remove <nombre> los borra)", joinAny(extra))
	}
	return res, nil
}

func cmdPluginsOutdated(proj string, args []string) (map[string]any, error) {
	rest, f, err := parseKitFlags(args, "--godot")
	if err != nil {
		return nil, err
	}
	if len(rest) > 0 {
		return nil, errf(codeInvalidArgs, "sobra '%s'", rest[0])
	}
	k := newKitRun(proj, f)
	warnUnknownGodot(k)
	res, err := k.call("outdated")
	if err != nil {
		return nil, err
	}
	if out.isJSON() {
		return res, nil
	}
	plugins := anySlice(res["plugins"])
	if len(plugins) == 0 {
		fmt.Println("No hay plugins instalados con plugins.json. Uno instalado a mano se vincula a su fuente con: godot-manager plugins add <fuente> --force --no-enable")
		return nil, nil
	}
	for _, it := range plugins {
		p := anyMap(it)
		line := fmt.Sprintf("%s %s", str(p["name"]), str(p["version"]))
		var notes []string
		if p["newer"] == true {
			line += " -> " + str(p["latest"])
		}
		if p["pinned"] == true {
			notes = append(notes, "fijado")
		}
		if b := anyMap(p["blocked"]); str(b["version"]) != "" {
			notes = append(notes, fmt.Sprintf("%s pide %s", str(b["version"]), godotRange(str(b["godot_min"]), str(b["godot_max"]))))
		}
		if p["incompatible"] == true {
			notes = append(notes, fmt.Sprintf("la instalada no está verificada para Godot %s", k.godot))
		}
		if u := anyMap(p["upstream"]); str(u["version"]) != "" {
			hint := " y pide " + godotRange(str(u["godot_min"]), str(u["godot_max"]))
			if u["compatible"] == true {
				hint = fmt.Sprintf(": godot-manager plugins add %s --name %s", str(u["source"]), str(p["name"]))
			}
			notes = append(notes, fmt.Sprintf("%s tiene %s%s", str(u["source"]), str(u["version"]), hint))
		}
		if len(notes) > 0 {
			line += " (" + strings.Join(notes, "; ") + ")"
		}
		fmt.Println(line)
	}
	return nil, nil
}

func cmdPluginsUpdate(proj string, args []string) (map[string]any, error) {
	rest, f, err := parseKitFlags(args, "--godot", "--force", "--dry-run")
	if err != nil {
		return nil, err
	}
	k := newKitRun(proj, f)
	warnUnknownGodot(k)
	before := findPluginDirs(filepath.Join(proj, "addons"))
	res, err := k.call(append([]string{"update"}, rest...)...)
	if err != nil {
		return nil, err
	}
	updated := anySlice(res["updated"])
	for _, it := range updated {
		if f.dryRun {
			reportChanges(anyMap(it))
		} else {
			reportInstalled(anyMap(it))
		}
	}
	if !f.dryRun {
		if err := syncUpdatedPlugins(proj, before, updated, res); err != nil {
			return nil, err
		}
	}
	for _, it := range anySlice(res["skipped"]) {
		s := anyMap(it)
		switch s["reason"] {
		case "shared":
			out.step("%s no se actualiza: comparte archivos con %s, que no puede ir a la misma versión", str(s["name"]), str(s["with"]))
		case "pinned":
			out.step("%s está fijado en %s (godot-manager plugins unpin %s para seguir la más nueva)", str(s["name"]), str(s["version"]), str(s["name"]))
		case "not_installed":
			out.step("%s no está instalado (godot-manager plugins install)", str(s["name"]))
		}
	}
	if len(updated) == 0 {
		out.step("No hay versiones nuevas que anden con Godot %s.", k.godot)
	}
	return res, nil
}

func cmdPluginsPin(proj string, args []string, pin bool) (map[string]any, error) {
	rest, f, err := parseKitFlags(args, "--godot", "--force")
	if err != nil {
		return nil, err
	}
	if !pin {
		if len(rest) != 1 {
			return nil, errf(codeInvalidArgs, "uso: godot-manager plugins unpin <nombre>")
		}
		res, err := newKitRun(proj, f).call("unpin", rest[0])
		if err != nil {
			return nil, err
		}
		out.step("%s ya no está fijado: 'godot-manager plugins update' lo lleva a la versión más nueva", rest[0])
		return res, nil
	}
	if len(rest) < 1 || len(rest) > 2 {
		return nil, errf(codeInvalidArgs, "uso: godot-manager plugins pin <nombre> [versión]")
	}
	res, err := newKitRun(proj, f).call(append([]string{"pin"}, rest...)...)
	if err != nil {
		return nil, err
	}
	if inst := anyMap(res["installed"]); len(inst) > 0 {
		reportInstalled(inst)
	}
	out.step("%s queda fijado en %s", rest[0], str(res["version"]))
	return res, nil
}

// Una línea por plugin instalado o actualizado.
func reportInstalled(r map[string]any) {
	name, version, from := str(r["name"]), str(r["version"]), str(r["from"])
	where := joinAny(anySlice(r["folders"]))
	if where == "" {
		where = "la raíz del proyecto"
	}
	switch {
	case from == "":
		out.step("Instalado %s %s en %s", name, version, where)
	case from == version:
		out.step("Reinstalado %s %s", name, version)
	default:
		out.step("Actualizado %s: %s -> %s", name, from, version)
	}
	if n := len(anySlice(r["overwritten"])); n > 0 {
		out.warn("se pisaron %d archivos que no eran de %s o se habían cambiado a mano", n, name)
	}
	if r["unverified"] == true {
		out.warn("%s %s no está verificado para el Godot del proyecto: puede no andar", name, version)
	}
	if r["pinned"] == true {
		out.step("Queda fijado en %s (plugins.json)", version)
	}
}

// Después de update o rollback: activa los plugins que trajo la otra versión (`changed`, con sus
// plugin.cfg en "plugins") y desactiva los que ya no están (godot-agent 0.4 -> 0.5 cambia
// addons/godot_agent por addons/forge_agent). Los que ya estaban quedan como el usuario los dejó.
// Agrega `enabled` y `disabled` a res.
func syncUpdatedPlugins(proj string, before []string, changed []any, res map[string]any) error {
	var fresh []any
	for _, it := range changed {
		for _, p := range anySlice(anyMap(it)["plugins"]) {
			if !slices.Contains(before, strings.TrimSuffix(strings.TrimPrefix(str(p), "addons/"), "/plugin.cfg")) {
				fresh = append(fresh, p)
			}
		}
	}
	enabled, err := enableInstalled(proj, map[string]any{"plugins": fresh})
	if err != nil {
		return err
	}
	ps, err := projectPlugins(proj)
	if err != nil {
		return err
	}
	disabled := []string{}
	for _, p := range ps {
		if p.Missing && slices.Contains(before, p.ID) {
			if err := setPluginEnabled(proj, p.ID, false); err != nil {
				return err
			}
			disabled = append(disabled, p.ID)
		}
	}
	if len(disabled) > 0 {
		out.step("Desactivado en project.godot (ya no está): %s", strings.Join(disabled, ", "))
	}
	res["enabled"], res["disabled"] = enabled, disabled
	return nil
}

// Activa en project.godot los plugins que se acaban de instalar. Devuelve los ids activados.
func enableInstalled(proj string, res map[string]any) ([]string, error) {
	var ids []string
	for _, p := range anySlice(res["plugins"]) {
		rel := strings.TrimSuffix(strings.TrimPrefix(str(p), "addons/"), "/plugin.cfg")
		if rel == str(p) {
			continue
		}
		if err := setPluginEnabled(proj, rel, true); err != nil {
			return ids, err
		}
		ids = append(ids, rel)
	}
	if len(ids) > 0 {
		out.step("Activado en project.godot: %s", strings.Join(ids, ", "))
	}
	return ids, nil
}

func joinAny(items []any) string {
	s := make([]string, len(items))
	for i, it := range items {
		s[i] = str(it)
	}
	return strings.Join(s, ", ")
}

// Lo que plugins.lock dice de cada plugin (solo lectura; lo escribe la librería).
type lockEntry struct {
	Source  string            `json:"source"`
	Version string            `json:"version"`
	Folders []string          `json:"folders"`
	Files   map[string]string `json:"files"` // ruta relativa al proyecto -> sha256
}

type managedPlugin struct {
	Name    string `json:"name"`
	Source  string `json:"source"`
	Version string `json:"version"`
	Pinned  bool   `json:"pinned"`
	// la versión a la que vuelve plugins rollback ("" si no hay una actualización para deshacer)
	Rollback string `json:"rollback"`
}

// La versión de antes de la última actualización de `name`, de la copia que guarda pluginkit
// (lockfile.gd, BACKUP); "" si no hay.
func rollbackVersion(proj, name string) string {
	if filepath.Base(name) != name {
		return ""
	}
	var doc struct {
		Entry lockEntry `json:"entry"`
	}
	data, err := os.ReadFile(filepath.Join(proj, ".godot", "pluginkit", "backup", name, "backup.json"))
	if err != nil || json.Unmarshal(data, &doc) != nil {
		return ""
	}
	return doc.Entry.Version
}

func readLock(proj string) map[string]lockEntry {
	var doc struct {
		Plugins map[string]lockEntry `json:"plugins"`
	}
	p := filepath.Join(proj, "plugins.lock")
	data, err := os.ReadFile(p)
	if err == nil {
		if uerr := json.Unmarshal(data, &doc); uerr != nil {
			out.warn("no se pudo leer %s: %v", p, uerr)
		}
	}
	return doc.Plugins
}

func readManifest(proj string) map[string]map[string]any {
	p := filepath.Join(proj, "plugins.json")
	_, plugins, err := readPluginsFile(p)
	if err != nil {
		if !errors.Is(err, os.ErrNotExist) {
			out.warn("no se pudo leer %s: %v", p, err)
		}
		return nil
	}
	return plugins
}

// Los de plugins.lock que estan instalados (tienen alguna de sus carpetas) pero no trajeron
// ningun plugin de editor: no aparecen en ps porque no tienen plugin.cfg.
func installedAssets(proj string, ps []plugin) []managedAsset {
	withPlugin := map[string]bool{}
	for _, p := range ps {
		if p.Managed != nil {
			withPlugin[p.Managed.Name] = true
		}
	}
	manifest := readManifest(proj)
	assets := []managedAsset{}
	for name, e := range readLock(proj) {
		if withPlugin[name] {
			continue
		}
		if !assetPresent(proj, e) {
			continue
		}
		_, pinned := manifest[name]["version"]
		assets = append(assets, managedAsset{
			managedPlugin: managedPlugin{Name: name, Source: e.Source, Version: e.Version, Pinned: pinned, Rollback: rollbackVersion(proj, name)},
			Folders:       assetFolders(e),
		})
	}
	sort.Slice(assets, func(i, j int) bool { return assets[i].Name < assets[j].Name })
	return assets
}

// Instalado: queda alguna de sus carpetas o de sus archivos (los de antes de 2.4.5 que no traían
// addons/ se anotaban sin carpetas).
func assetPresent(proj string, e lockEntry) bool {
	for _, f := range e.Folders {
		if isDir(filepath.Join(proj, filepath.FromSlash(f))) {
			return true
		}
	}
	for f := range e.Files {
		if exists(filepath.Join(proj, filepath.FromSlash(f))) {
			return true
		}
	}
	return false
}

// Dónde está, para mostrarlo: sus carpetas, o el primer nivel de sus archivos si el lock no
// las tiene (un archivo suelto en la raíz se muestra como está).
func assetFolders(e lockEntry) []string {
	if len(e.Folders) > 0 {
		return append([]string{}, e.Folders...)
	}
	seen := map[string]bool{}
	out := []string{}
	for f := range e.Files {
		top, _, _ := strings.Cut(f, "/")
		if !seen[top] {
			seen[top] = true
			out = append(out, top)
		}
	}
	sort.Strings(out)
	return out
}

// Carpeta de addons/ ("x", como los ids de plugin) -> el plugin de plugins.lock que la instaló.
func managedFolders(proj string) map[string]managedPlugin {
	manifest := readManifest(proj)
	result := map[string]managedPlugin{}
	for name, e := range readLock(proj) {
		_, pinned := manifest[name]["version"]
		m := managedPlugin{Name: name, Source: e.Source, Version: e.Version, Pinned: pinned, Rollback: rollbackVersion(proj, name)}
		for _, f := range e.Folders {
			result[strings.TrimPrefix(f, "addons/")] = m
		}
	}
	return result
}

// remove de un plugin que está en plugins.lock (por su nombre o por su carpeta): lo borra la
// librería, después de desactivar en project.godot los plugins que trae.
func removeManaged(proj, arg string) (map[string]any, bool, error) {
	lock := readLock(proj)
	name := ""
	if _, ok := lock[arg]; ok {
		name = arg
	} else if m, ok := managedFolders(proj)[arg]; ok {
		name = m.Name
	} else if _, ok := readManifest(proj)[arg]; ok {
		name = arg
	}
	if name == "" {
		return nil, false, nil
	}
	e := lock[name]
	for _, f := range e.Folders {
		p := filepath.Join(proj, filepath.FromSlash(f))
		if isDir(p) {
			out.step("Se va a borrar %s (%s)", p, humanSize(dirSize(p)))
		}
	}
	ok, err := confirm(fmt.Sprintf("¿Desinstalar el plugin '%s' (%s %s)?", name, e.Source, e.Version))
	if err != nil {
		return nil, true, err
	}
	if !ok {
		out.step("Cancelado.")
		return nil, true, nil
	}
	ps, err := projectPlugins(proj)
	if err != nil {
		return nil, true, err
	}
	var disabled []string
	for _, p := range ps {
		for _, f := range e.Folders {
			if p.Enabled && (p.ID == strings.TrimPrefix(f, "addons/") || strings.HasPrefix(p.ID, strings.TrimPrefix(f, "addons/")+"/")) {
				if err := setPluginEnabled(proj, p.ID, false); err != nil {
					for _, id := range disabled {
						_ = setPluginEnabled(proj, id, true)
					}
					return nil, true, err
				}
				disabled = append(disabled, p.ID)
			}
		}
	}
	res, err := kitRun{proj: proj}.call("remove", name)
	if err != nil {
		for _, id := range disabled {
			_ = setPluginEnabled(proj, id, true)
		}
		return nil, true, err
	}
	if mod := anySlice(res["modified"]); len(mod) > 0 {
		out.warn("se borraron %d archivos que se habían cambiado a mano", len(mod))
	}
	if left := anySlice(res["left"]); len(left) > 0 {
		out.warn("quedaron archivos que no instaló el plugin en %s", joinAny(left))
	}
	out.step("Plugin '%s' desinstalado (y fuera de plugins.json)", name)
	return res, true, nil
}

// Plugin -> la carpeta sin plugin.cfg que comparte y que tiene que estar en su misma versión.
// godot-agent 0.5-0.6: ForgeAgent y AnvilMcp comparten addons/forge_anvil_common. Desde la 0.7.0
// la librería va en addons/anvil_mcp/common y ForgeAgent controla él mismo el rango de AnvilMcp.
// shortcut: solo ForgeAgent y AnvilMcp; si otro plugin hace lo mismo, que lo
// diga en su plugin.cfg en vez de sumarlo acá.
func checkSharedVersion(proj string, ps []plugin) {
	for i := range ps {
		if (ps[i].ID != "forge_agent" && ps[i].ID != "anvil_mcp") || ps[i].Version == "" {
			continue
		}
		split := compareTags(ps[i].Version+"-stable", "0.7.0-stable") >= 0
		if split && ps[i].ID == "forge_agent" {
			continue
		}
		lib := "forge_anvil_common"
		if split {
			lib = "anvil_mcp/common"
		}
		data, err := os.ReadFile(filepath.Join(proj, "addons", lib, "version.cfg"))
		if err != nil {
			ps[i].Problems = append(ps[i].Problems, fmt.Sprintf("falta addons/%s/version.cfg, que necesita", lib))
			continue
		}
		if v := parseCfg(string(data))["plugin"]["version"]; v != ps[i].Version {
			ps[i].Problems = append(ps[i].Problems, fmt.Sprintf("es la versión %s pero addons/%s es la %s", ps[i].Version, lib, v))
		}
	}
}
