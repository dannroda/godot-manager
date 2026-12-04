package manager

import (
	"context"
	"os"
	"os/exec"
	"path"
	"path/filepath"
	"slices"
	"strings"
	"time"
)

// Carpeta de templates que espera el editor para un tag oficial:
// "4.8-beta1" -> "4.8.beta1", "4.3-stable" -> "4.3.stable", + ".mono".
func templatesName(ver string, mono bool) string {
	name := strings.Replace(ver, "-", ".", 1)
	if mono {
		name += ".mono"
	}
	return name
}

// Tipos de export template que acepta --platforms: una plataforma entera o una
// variante (arquitectura, build web), como en el gestor de plantillas del
// editor. Cada uno junta los archivos del tpz que encajan con sus patrones; los
// de plataforma entera cubren tambien los nombres de 3.x (iphone, osx,
// webassembly, linux_x11_64...).
type templateKind struct {
	id    string
	globs []string
}

var templateKinds = []templateKind{
	{"android", []string{"android*"}},
	{"ios", []string{"ios*", "iphone*"}},
	{"linux", []string{"linux*"}},
	{"linux.x86_64", []string{"linux_*.x86_64"}},
	{"linux.x86_32", []string{"linux_*.x86_32"}},
	{"linux.arm64", []string{"linux_*.arm64"}},
	{"linux.arm32", []string{"linux_*.arm32"}},
	{"macos", []string{"macos*", "osx*"}},
	{"visionos", []string{"visionos*"}},
	{"web", []string{"web*"}},
	{"web.threads", []string{"web_debug.zip", "web_release.zip"}},
	{"web.nothreads", []string{"web_nothreads_*"}},
	{"web.dlink", []string{"web_dlink_debug.zip", "web_dlink_release.zip"}},
	{"web.dlink_nothreads", []string{"web_dlink_nothreads_*"}},
	{"windows", []string{"windows*"}},
	{"windows.x86_64", []string{"windows_*_x86_64.exe", "windows_*_x86_64_console.exe"}},
	{"windows.x86_32", []string{"windows_*_x86_32.exe", "windows_*_x86_32_console.exe"}},
	{"windows.arm64", []string{"windows_*_arm64.exe", "windows_*_arm64_console.exe"}},
}

// Las plataformas enteras (los tipos sin variante).
func templatePlatforms() []string {
	var out []string
	for _, k := range templateKinds {
		if !strings.Contains(k.id, ".") {
			out = append(out, k.id)
		}
	}
	return out
}

func isTemplateKind(id string) bool {
	return slices.ContainsFunc(templateKinds, func(k templateKind) bool { return k.id == id })
}

// Si el archivo name (sin carpeta) es de alguno de los tipos ids.
func kindMatches(name string, ids []string) bool {
	for _, k := range templateKinds {
		if !slices.Contains(ids, k.id) {
			continue
		}
		for _, g := range k.globs {
			if ok, _ := path.Match(g, name); ok {
				return true
			}
		}
	}
	return false
}

// Valida una lista "linux,web.dlink" de tipos de template.
func parsePlatforms(list string) ([]string, error) {
	var out []string
	for _, p := range splitList(list) {
		if !isTemplateKind(p) {
			ids := make([]string, len(templateKinds))
			for i, k := range templateKinds {
				ids[i] = k.id
			}
			return nil, errf(codeInvalidArgs, "plataforma desconocida '%s' (validas: %s)", p, strings.Join(ids, " "))
		}
		out = append(out, p)
	}
	if len(out) == 0 {
		return nil, errf(codeInvalidArgs, "--platforms necesita al menos una plataforma")
	}
	return out, nil
}

func splitList(s string) []string {
	var out []string
	for _, p := range strings.Split(s, ",") {
		if p = strings.TrimSpace(p); p != "" {
			out = append(out, p)
		}
	}
	return out
}

func kindInstalled(dest, id string) bool {
	ents, _ := os.ReadDir(dest)
	for _, e := range ents {
		if kindMatches(e.Name(), []string{id}) && !strings.HasSuffix(e.Name(), ".debugsymbols") {
			return true
		}
	}
	return false
}

// Plataformas con templates en dest (nunca nil, para el JSON).
func installedPlatforms(dest string) []string {
	out := []string{}
	for _, p := range templatePlatforms() {
		if kindInstalled(dest, p) {
			out = append(out, p)
		}
	}
	return out
}

// Tipos de template (plataformas y variantes) con archivos en dest.
func installedTemplateKinds(dest string) []string {
	out := []string{}
	for _, k := range templateKinds {
		if kindInstalled(dest, k.id) {
			out = append(out, k.id)
		}
	}
	return out
}

// Export templates oficiales. Se instalan donde los busca el editor,
// templatesBase/<version.txt del tpz>. El tpz es un solo zip con todas las
// plataformas; se bajan solo los archivos de las pedidas que falten.
func installTemplates(ver string, mono bool, platforms []string) error {
	name := templatesName(ver, mono)
	dest := filepath.Join(templatesBase, name)
	var missing []string
	for _, p := range platforms {
		if !kindInstalled(dest, p) {
			missing = append(missing, p)
		}
	}
	if len(missing) == 0 {
		out.step("Los export templates de '%s' (%s) ya estan instalados en %s", ver, strings.Join(platforms, " "), dest)
		return nil
	}
	url := githubDL + "/" + ver + "/" + assetPrefix(ver, mono) + "export_templates.tpz"

	// al lado del destino, para que el rename final no copie entre filesystems
	tmp, err := makeTemp(templatesBase)
	if err != nil {
		return err
	}
	defer os.RemoveAll(tmp)

	out.step("Export templates (%s) desde %s", strings.Join(missing, " "), url)
	keep := func(name string) bool {
		dir, base := path.Split(name)
		return dir == "templates/" && (base == "version.txt" || base == "icudt_godot.dat" || kindMatches(base, missing))
	}
	if err := remoteUnzip(url, tmp, keep); err != nil {
		return err
	}

	data, err := os.ReadFile(filepath.Join(tmp, "templates", "version.txt"))
	if err != nil {
		return errf(codeNotAvailable, "el tpz no tiene version.txt")
	}
	if got := strings.TrimSpace(string(data)); got != name {
		return errf(codeNotAvailable, "el tpz es de la version '%s', se esperaba '%s'", got, name)
	}
	if err := moveContents(filepath.Join(tmp, "templates"), dest); err != nil {
		return err
	}
	for _, p := range missing {
		if !kindInstalled(dest, p) {
			out.warn("'%s' no trae templates de %s", ver, p)
		}
	}
	out.step("Export templates instalados en %s (%s)", dest, humanSize(dirSize(dest)))
	return nil
}

// Si esta instalado el template al que corresponden unos simbolos.
func symbolsTemplateInstalled(dest, id string) bool {
	var f string
	switch {
	case strings.HasPrefix(id, "macos_"):
		f = "macos.zip"
	case strings.HasPrefix(id, "android_"):
		f = id + ".apk"
	default:
		f = id
	}
	_, err := os.Stat(filepath.Join(dest, f))
	return err == nil
}

func exists(p string) bool {
	_, err := os.Lstat(p)
	return err == nil
}

// Desde 4.8-beta1 hay simbolos de debug por template:
// Godot_v<ver>_[mono_]debugsymbols_<id>.zip, con <id> = linux_debug.x86_64,
// windows_release_x86_64.exe, macos_debug.arm64, android_release, etc.
// Los de linux/windows son un <id>.debugsymbols que el template referencia por
// nombre (.gnu_debuglink): sirven dejandolos al lado del template, y tambien
// copiandolos al lado de un juego exportado con el. Verificados contra el
// digest sha256 de la API de GitHub.
//
// spec: ids, plataformas (todos los ids de esa plataforma) o "all". Solo se
// bajan los de templates instalados.
func installTemplateSymbols(ver string, mono bool, spec []string) error {
	dest := filepath.Join(templatesBase, templatesName(ver, mono))
	// el editor no escribe version.txt al instalar por plataforma: alcanza con
	// que haya algun template
	if len(installedPlatforms(dest)) == 0 {
		return errf(codeNotInstalled, "los export templates de '%s' no estan instalados en %s", ver, dest)
	}

	rel, err := getRelease(ver)
	if err != nil {
		return err
	}
	prefix := assetPrefix(ver, mono) + "debugsymbols_"
	var available []string
	for _, a := range rel.Assets {
		if strings.HasPrefix(a.Name, prefix) && strings.HasSuffix(a.Name, ".zip") {
			available = append(available, strings.TrimSuffix(strings.TrimPrefix(a.Name, prefix), ".zip"))
		}
	}
	if len(available) == 0 {
		return errf(codeNotAvailable, "la release '%s' no tiene simbolos de debug para los templates (existen desde 4.8-beta1)", ver)
	}

	var ids []string
	for _, item := range spec {
		switch {
		case item == "all":
			ids = append(ids, available...)
		case isTemplateKind(item):
			for _, id := range available {
				if kindMatches(id, []string{item}) {
					ids = append(ids, id)
				}
			}
		case slices.Contains(available, item):
			if symbolsTemplateInstalled(dest, item) {
				ids = append(ids, item)
			} else {
				out.warn("el template de '%s' no esta instalado, se omiten sus simbolos", item)
			}
		default:
			return errf(codeNotAvailable, "no hay simbolos '%s'. Disponibles: %s", item, strings.Join(available, " "))
		}
	}
	slices.Sort(ids)
	ids = slices.Compact(ids)

	var todo []string
	var total int64
	for _, id := range ids {
		if !symbolsTemplateInstalled(dest, id) {
			continue
		}
		if exists(filepath.Join(dest, id+".debugsymbols")) || exists(filepath.Join(dest, "godot_"+id+".dSYM")) {
			out.step("'%s' ya tiene los simbolos de debug.", id)
			continue
		}
		todo = append(todo, id)
		total += rel.asset(prefix + id + ".zip").Size
	}
	if len(todo) == 0 {
		out.step("No hay simbolos de templates para descargar.")
		return nil
	}

	out.step("Simbolos de debug a descargar: %s", strings.Join(todo, " "))
	out.step("Total: %s de descarga, ~3x en disco", humanSize(total))
	if total > 1<<30 {
		ok, err := confirm("¿Continuar?")
		if err != nil {
			return err
		}
		if !ok {
			out.step("Cancelado.")
			return nil
		}
	}

	tmp, err := makeTemp(templatesBase)
	if err != nil {
		return err
	}
	defer os.RemoveAll(tmp)
	for _, id := range todo {
		a := rel.asset(prefix + id + ".zip")
		zipPath := filepath.Join(tmp, id+".zip")
		if err := downloadVerified(githubDL+"/"+ver+"/"+a.Name, zipPath, "sha256", a.sha256(), false); err != nil {
			return err
		}
		// el de android trae una carpeta por ABI; va aparte para no mezclarla
		into := dest
		if strings.HasPrefix(id, "android") {
			into = filepath.Join(dest, id+".debugsymbols")
		}
		extracted := filepath.Join(tmp, "extracted-"+id)
		if err := extractZip(zipPath, extracted, nil); err != nil {
			return err
		}
		if err := moveContents(extracted, into); err != nil {
			return err
		}
		os.Remove(zipPath)
		out.step("Simbolos de %s instalados en %s", id, into)
	}
	return nil
}

// Borra de los templates instalados los archivos de esos tipos, con sus
// simbolos de debug. Si no queda ningun template, borra la carpeta entera.
func removeTemplates(ver string, mono bool, kinds []string) (map[string]any, error) {
	dest := filepath.Join(templatesBase, templatesName(ver, mono))
	ents, err := os.ReadDir(dest)
	if err != nil {
		return nil, errf(codeNotInstalled, "los export templates de '%s' no estan instalados en %s", ver, dest)
	}
	var names []string
	var size int64
	for _, e := range ents {
		// los simbolos: <id>.debugsymbols (archivo, o carpeta en android) y godot_<id>.dSYM
		id := strings.TrimSuffix(strings.TrimSuffix(strings.TrimPrefix(e.Name(), "godot_"), ".dSYM"), ".debugsymbols")
		if kindMatches(id, kinds) {
			names = append(names, e.Name())
			size += dirSize(filepath.Join(dest, e.Name()))
		}
	}
	if len(names) == 0 {
		out.step("No hay templates de %s instalados en %s", strings.Join(kinds, " "), dest)
	} else {
		out.step("Se borran de %s: %s (%s)", dest, strings.Join(names, " "), humanSize(size))
		ok, err := confirm("¿Borrar?")
		if err != nil {
			return nil, err
		}
		if !ok {
			out.step("Cancelado.")
			return nil, nil
		}
		for _, n := range names {
			if err := os.RemoveAll(filepath.Join(dest, n)); err != nil {
				return nil, err
			}
		}
	}
	if len(installedPlatforms(dest)) == 0 {
		if err := os.RemoveAll(dest); err != nil {
			return nil, err
		}
		out.step("No quedan templates: se borro %s", dest)
	}
	removed := names
	if removed == nil {
		removed = []string{}
	}
	return map[string]any{"version": ver, "templates_dir": dest, "removed": removed,
		"platforms": installedPlatforms(dest), "kinds": installedTemplateKinds(dest)}, nil
}

func cmdTemplates(args []string) (map[string]any, error) {
	if len(args) == 0 {
		return nil, errf(codeInvalidArgs, "uso: godot-manager templates <version> [--mono] [--platforms=<p>,...] [--debugsymbols[=<id|plataforma>,...|all]] [--debugsymbolsonly] [--remove=<p>,...] [--yes]")
	}
	pos, set, err := parseFlags(args, []string{"--mono", "--debugsymbolsonly"}, []string{"--platforms", "--remove"}, []string{"--debugsymbols"})
	if err != nil {
		return nil, err
	}
	if len(pos) != 1 {
		return nil, errf(codeInvalidArgs, "uso: godot-manager templates <version> [--mono] [--platforms=<p>,...] [--debugsymbols[=<id|plataforma>,...|all]] [--debugsymbolsonly] [--remove=<p>,...] [--yes]")
	}
	ver := pos[0]
	if !validName(ver) {
		return nil, errf(codeInvalidArgs, "version invalida '%s'", ver)
	}
	_, mono := set["--mono"]
	_, only := set["--debugsymbolsonly"]
	if rStr, ok := set["--remove"]; ok {
		for k := range set {
			if k != "--remove" && k != "--mono" {
				return nil, errf(codeInvalidArgs, "--remove no se combina con %s", k)
			}
		}
		kinds, err := parsePlatforms(rStr)
		if err != nil {
			return nil, err
		}
		return removeTemplates(ver, mono, kinds)
	}
	var platforms, symbols []string
	if pStr, ok := set["--platforms"]; ok {
		p, err := parsePlatforms(pStr)
		if err != nil {
			return nil, err
		}
		platforms = p
	}
	symbolsDefault := false
	if sVal, ok := set["--debugsymbols"]; ok {
		if sVal == "" {
			symbolsDefault = true
		} else {
			symbols = splitList(sVal)
		}
	}
	// sin lista explicita, los simbolos siguen a --platforms; si no se eligieron:
	// los de la plataforma actual, o con --debugsymbolsonly todo lo instalado
	if symbolsDefault || (only && len(symbols) == 0) {
		switch {
		case len(platforms) > 0:
			symbols = platforms
		case only:
			symbols = []string{"all"}
		default:
			symbols = defaultTemplateSymbols()
		}
	}

	if !only {
		p := platforms
		if len(p) == 0 {
			p = templatePlatforms()
		}
		if err := installTemplates(ver, mono, p); err != nil {
			return nil, err
		}
	}
	if len(symbols) > 0 {
		if err := installTemplateSymbols(ver, mono, symbols); err != nil {
			return nil, err
		}
	}
	dest := filepath.Join(templatesBase, templatesName(ver, mono))
	return map[string]any{"version": ver, "templates_dir": dest, "platforms": installedPlatforms(dest), "kinds": installedTemplateKinds(dest)}, nil
}

// Carpeta de export templates que usa un binario. Godot la nombra con
// "<version>.<status>[.mono]", que es su --version sin ".<build>.<hash>"
// (o sin ".<build>" si se compilo fuera de git). Devuelve la que exista.
func templatesDirFor(bin string) string {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	b, err := exec.CommandContext(ctx, consoleBinary(bin), "--headless", "--version").Output()
	if err != nil {
		return ""
	}
	lines := strings.Split(strings.TrimSpace(string(b)), "\n")
	full := strings.TrimSpace(lines[len(lines)-1])
	if full == "" {
		return ""
	}
	for _, n := range []int{2, 1} {
		if c := trimDotSuffixes(full, n); c != "" {
			if d := filepath.Join(templatesBase, c); exists(d) {
				return d
			}
		}
	}
	return ""
}

// Saca los ultimos n segmentos ".algo" de s.
func trimDotSuffixes(s string, n int) string {
	for range n {
		i := strings.LastIndex(s, ".")
		if i < 0 {
			return ""
		}
		s = s[:i]
	}
	return s
}

// Directorio de templates de una version instalada oficial (sin correr el
// binario), o "" si no hay.
func officialTemplatesDir(name string) string {
	tag := versionTag(name)
	if tag == "" {
		return ""
	}
	d := filepath.Join(templatesBase, templatesName(tag, strings.HasSuffix(name, "-mono")))
	if !exists(d) {
		return ""
	}
	return d
}
