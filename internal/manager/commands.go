package manager

import (
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"slices"
	"strings"
)

var Version = "dev"

type commandSpec struct {
	name       string
	events     bool
	eventsFn   func(args []string) bool
	jsonAfter  bool
	dirAfter   bool
	yes        bool
	versionArg bool
	options    []string
}

var commandSpecs = []commandSpec{
	{name: "list", jsonAfter: true},
	{name: "list-remote", jsonAfter: true, options: []string{"stable", "dev", "latest"}},
	{name: "install", events: true, yes: true, options: []string{"--mono", "--debugsymbols", "--templates", "--platforms=", "--no-verify", "--yes"}},
	{name: "symbols", events: true, yes: true, versionArg: true},
	{name: "templates", events: true, yes: true, options: []string{"--mono", "--platforms=", "--debugsymbols", "--debugsymbolsonly", "--remove=", "--yes"}},
	{name: "add", options: []string{"--symlink", "--force"}},
	{name: "remove", yes: true, versionArg: true, options: []string{"--yes", "--templates"}},
	{name: "set", versionArg: true},
	{name: "set-local", dirAfter: true, versionArg: true, options: []string{"--unset"}},
	{name: "which", jsonAfter: true, dirAfter: true},
	{name: "run", options: []string{"--detach"}},
	{name: "launch", versionArg: true, options: []string{"--detach"}},
	{
		name: "plugins", jsonAfter: true, dirAfter: true, yes: true,
		// update --dry-run no cambia nada: contesta un solo JSON, como prune --dry-run.
		eventsFn: func(args []string) bool {
			return len(args) > 0 && slices.Contains(kitSubcommands, args[0]) && !slices.Contains(args, "--dry-run")
		},
		options: []string{"list", "enable", "disable", "remove", "search", "add", "install", "outdated", "update", "rollback", "clean", "check", "pin", "unpin", "apply", "--yes", "--force", "--dry-run", "--pin", "--godot", "--name", "--prerelease", "--no-enable", "--page"},
	},
	{name: "outdated", jsonAfter: true},
	{name: "upgrade", events: true, yes: true, versionArg: true},
	{name: "prune", jsonAfter: true, yes: true, options: []string{"--dry-run", "--yes"}},
	{name: "path", jsonAfter: true, options: []string{"add", "remove"}},
	{name: "dirs", jsonAfter: true},
	{name: "presets", jsonAfter: true, dirAfter: true, options: []string{"list", "show", "save", "add", "drop", "remove", "--pin", "--force", "--prerelease"}},
	{name: "new", events: true, options: []string{"--name", "--version", "--renderer", "--preset", "--no-enable"}},
	{
		name: "self-update", jsonAfter: true, yes: true,
		eventsFn: func(args []string) bool { return !slices.Contains(args, "--check") },
		options:  []string{"--check", "--yes"},
	},
	{name: "completion", options: []string{"bash", "zsh", "fish", "powershell"}},
	{name: "version"},
	{name: "help"},
}

func findCommand(name string) (commandSpec, bool) {
	for _, s := range commandSpecs {
		if s.name == name {
			return s, true
		}
	}
	return commandSpec{}, false
}

func Main(args []string) int {
	out.mode = modeText
	assumeYes = false
	// opciones globales, antes del comando
	asJSON, dir := false, ""
	var flagErr error
	for len(args) > 0 && flagErr == nil {
		if args[0] == "--json" {
			asJSON, args = true, args[1:]
			continue
		}
		rest, d, ok, err := takeDirFlag(args)
		if err != nil {
			flagErr = err
			break
		}
		if !ok {
			break
		}
		args, dir = rest, d
	}
	cmd := ""
	if len(args) > 0 {
		cmd, args = args[0], args[1:]
	}
	spec, _ := findCommand(cmd)
	if spec.jsonAfter {
		args, asJSON = jsonFlag(args, asJSON)
	}
	if asJSON {
		out.mode = modeJSON
		if spec.events || (spec.eventsFn != nil && spec.eventsFn(args)) {
			out.mode = modeEvents
		}
	}
	if flagErr != nil {
		out.fail(errf(codeInvalidArgs, "%v", flagErr))
		return 1
	}

	if runtime.GOOS == "windows" {
		cleanOldSelf()
	}
	res, err := dispatch(cmd, args, dir)
	if err != nil {
		out.fail(err)
		return 1
	}
	if res != nil {
		out.result(res)
	}
	return 0
}

func dispatch(cmd string, args []string, dir string) (map[string]any, error) {
	spec, _ := findCommand(cmd)
	if spec.dirAfter {
		var err error
		if args, dir, err = stripDirFlag(args, dir); err != nil {
			return nil, errf(codeInvalidArgs, "%v", err)
		}
	}
	if dir != "" {
		// la carpeta desde donde se resuelve .godot-version (y donde corre
		// Godot con run/launch): un proceso de Godot no puede elegir el
		// directorio de trabajo de sus hijos
		if fi, err := os.Stat(dir); err != nil || !fi.IsDir() {
			return nil, errf(codeInvalidArgs, "'%s' no es una carpeta", dir)
		}
		if err := os.Chdir(dir); err != nil {
			return nil, err
		}
	}
	if spec.yes {
		args = yesFlag(args)
	}
	if err := initPaths(); err != nil {
		return nil, err
	}
	arg := func(i int) string {
		if i < len(args) {
			return args[i]
		}
		return ""
	}

	switch cmd {
	case "list":
		return nil, cmdList()
	case "list-remote":
		return nil, cmdListRemote(arg(0))
	case "install":
		return cmdInstall(args)
	case "symbols":
		return cmdSymbols(arg(0))
	case "templates":
		return cmdTemplates(args)
	case "add":
		return cmdAdd(args)
	case "remove":
		return cmdRemove(args)
	case "set":
		return cmdSet(arg(0))
	case "set-local":
		if arg(0) == "--unset" {
			return cmdUnsetLocal()
		}
		return cmdSetLocal(arg(0))
	case "which":
		return nil, cmdWhich()
	case "run":
		return cmdRun(args)
	case "launch":
		return cmdLaunch(args)
	case "plugins":
		return cmdPlugins(args)
	case "presets":
		return cmdPresets(args)
	case "new":
		return cmdNew(args)
	case "self-update":
		return cmdSelfUpdate(args)
	case "outdated":
		return nil, cmdOutdated()
	case "upgrade":
		return cmdUpgrade(args)
	case "prune":
		return cmdPrune(args)
	case "path":
		return cmdPath(args)
	case "dirs":
		return cmdDirs(args)
	case "completion":
		return nil, cmdCompletion(arg(0))
	case "__versions":
		cmdVersionsForCompletion()
		return nil, nil
	case "version", "--version":
		fmt.Println(Version)
		return nil, nil
	case "-h", "--help", "help", "":
		usage(os.Stdout)
		return nil, nil
	}
	if out.isJSON() {
		return nil, errf(codeUnknownCommand, "comando desconocido '%s' (ver 'godot-manager help')", cmd)
	}
	usage(os.Stderr)
	return nil, errf(codeUnknownCommand, "comando desconocido '%s'", cmd)
}

type installedVersion struct {
	Name              string   `json:"name"`
	Path              string   `json:"path"`
	Default           bool     `json:"default"`
	Mono              bool     `json:"mono"`
	DebugSymbols      bool     `json:"debug_symbols"`
	Tag               string   `json:"tag"` // de la release, sin -mono; vacio si es custom
	Custom            bool     `json:"custom"`
	TemplatesDir      string   `json:"templates_dir"`
	TemplatePlatforms []string `json:"template_platforms"`
	TemplateKinds     []string `json:"template_kinds"`
}

func cmdList() error {
	def := defaultVersion()
	list := []installedVersion{}
	for _, name := range installedVersions() {
		bin, ok := versionBinary(name)
		if !ok {
			continue
		}
		dir := filepath.Join(versionsDir, name)
		syms, _ := filepath.Glob(filepath.Join(dir, "*.debugsymbols"))
		dsyms, _ := filepath.Glob(filepath.Join(dir, "*.dSYM"))
		tdir := officialTemplatesDir(name)
		platforms, kinds := []string{}, []string{}
		if tdir != "" {
			platforms, kinds = installedPlatforms(tdir), installedTemplateKinds(tdir)
		}
		tag := versionTag(name)
		list = append(list, installedVersion{
			Name:              name,
			Path:              bin,
			Default:           name == def,
			Mono:              isMonoBuild(bin),
			DebugSymbols:      len(syms)+len(dsyms) > 0,
			Tag:               tag,
			Custom:            tag == "",
			TemplatesDir:      tdir,
			TemplatePlatforms: platforms,
			TemplateKinds:     kinds,
		})
	}
	if out.isJSON() {
		return printJSON(map[string]any{"default": def, "versions": list})
	}
	fmt.Println("Versiones instaladas:")
	for _, v := range list {
		mark, extra := "   ", ""
		if v.DebugSymbols {
			extra = " [+simbolos]"
		}
		if v.Default {
			mark, extra = "  *", extra+" (default)"
		}
		fmt.Printf("%s %s%s\n", mark, v.Name, extra)
	}
	return nil
}

type remoteVersion struct {
	Tag         string `json:"tag"`
	Prerelease  bool   `json:"prerelease"`
	PublishedAt string `json:"published_at"`
	URL         string `json:"url"` // pagina de la release en GitHub
	// que trae para esta plataforma
	Editor        bool  `json:"editor"`
	Mono          bool  `json:"mono"`
	DebugSymbols  bool  `json:"debug_symbols"`
	Templates     bool  `json:"templates"`
	MonoTemplates bool  `json:"mono_templates"`
	EditorSize    int64 `json:"editor_size"`
	MonoSize      int64 `json:"mono_size"`
	TemplatesSize int64 `json:"templates_size"`
}

// Primer asset de names que tenga la release.
func firstAsset(r *release, names []string) *asset {
	for _, n := range names {
		if a := r.asset(n); a != nil {
			return a
		}
	}
	return nil
}

func describeRelease(r *release) remoteVersion {
	v := remoteVersion{Tag: r.TagName, Prerelease: r.Prerelease, PublishedAt: r.PublishedAt, URL: r.HTMLURL}
	if names, err := editorAssets(r.TagName, false); err == nil {
		if a := firstAsset(r, names); a != nil {
			v.Editor, v.EditorSize = true, a.Size
		}
	}
	if names, err := editorAssets(r.TagName, true); err == nil {
		if a := firstAsset(r, names); a != nil {
			v.Mono, v.MonoSize = true, a.Size
		}
	}
	if s, err := editorSymbolsFor(r.TagName, false); err == nil {
		v.DebugSymbols = r.asset(s.Asset) != nil
	}
	if a := r.asset(assetPrefix(r.TagName, false) + "export_templates.tpz"); a != nil {
		v.Templates, v.TemplatesSize = true, a.Size
	}
	v.MonoTemplates = r.asset(assetPrefix(r.TagName, true)+"export_templates.tpz") != nil
	return v
}

// Release de mayor version entre las que cumplen keep.
func newest(rs []release, keep func(*release) bool) string {
	best := ""
	for i := range rs {
		if keep(&rs[i]) && (best == "" || compareTags(rs[i].TagName, best) > 0) {
			best = rs[i].TagName
		}
	}
	return best
}

func cmdListRemote(filter string) error {
	rs, err := listReleases()
	if err != nil {
		return err
	}
	if filter == "latest" {
		stable := newest(rs, func(r *release) bool { return !r.Prerelease })
		dev := newest(rs, func(r *release) bool { return r.Prerelease })
		if out.isJSON() {
			return printJSON(map[string]string{"stable": stable, "dev": dev})
		}
		fmt.Println("Ultima estable: ", stable)
		fmt.Println("Ultima dev/pre-release:", dev)
		return nil
	}

	var title string
	keep := func(*release) bool { return true }
	switch filter {
	case "dev":
		title = "Dev snapshots / pre-releases (beta, rc, dev):"
		keep = func(r *release) bool { return r.Prerelease }
	case "stable":
		title = "Versiones estables:"
		keep = func(r *release) bool { return !r.Prerelease }
	default:
		title = "Todas las versiones (usa 'stable', 'dev' o 'latest' para filtrar):"
	}
	vs := []remoteVersion{}
	for i := range rs {
		if keep(&rs[i]) {
			vs = append(vs, describeRelease(&rs[i]))
		}
	}
	if out.isJSON() {
		return printJSON(vs)
	}
	fmt.Println(title)
	for _, v := range vs {
		fmt.Println(v.Tag)
	}
	return nil
}

func cmdSet(name string) (map[string]any, error) {
	bin, err := requireInstalled(name)
	if err != nil {
		return nil, err
	}
	if err := setDefault(name, bin); err != nil {
		return nil, err
	}
	out.step("Default seteado a %s", name)
	return map[string]any{"version": name, "path": bin}, nil
}

func cmdSetLocal(name string) (map[string]any, error) {
	if _, err := requireInstalled(name); err != nil {
		return nil, err
	}
	wd, err := os.Getwd()
	if err != nil {
		return nil, err
	}
	f := filepath.Join(wd, ".godot-version")
	if err := writeFileAtomic(f, []byte(name+"\n")); err != nil {
		return nil, err
	}
	out.step("Version local seteada a %s en %s", name, f)
	return map[string]any{"version": name, "file": f}, nil
}

// Borra el .godot-version de la carpeta actual: vuelve a usar la default (o
// el de una carpeta de mas arriba).
func cmdUnsetLocal() (map[string]any, error) {
	wd, err := os.Getwd()
	if err != nil {
		return nil, err
	}
	f := filepath.Join(wd, ".godot-version")
	if err := os.Remove(f); errors.Is(err, os.ErrNotExist) {
		out.step("No hay version local en %s", wd)
		return map[string]any{"file": f, "removed": false}, nil
	} else if err != nil {
		return nil, err
	}
	out.step("Version local quitada de %s", wd)
	return map[string]any{"file": f, "removed": true}, nil
}

func cmdWhich() error {
	r, err := resolve()
	if err != nil {
		return err
	}
	if out.isJSON() {
		return printJSON(r)
	}
	fmt.Println(r.Path)
	return nil
}

// --detach justo despues de run/launch: lanza Godot aparte y vuelve enseguida
// (para la UI). Sin --detach se reemplaza el proceso (en Windows, se espera).
func detachFlag(args []string) ([]string, bool) {
	if len(args) > 0 && args[0] == "--detach" {
		return args[1:], true
	}
	return args, false
}

func runBinary(version, bin string, args []string, detach bool) (map[string]any, error) {
	if !detach {
		return nil, launchError(bin, execBinary(bin, args))
	}
	pid, err := startDetached(bin, args)
	if err != nil {
		return nil, launchError(bin, err)
	}
	out.step("Lanzado %s (pid %d)", version, pid)
	return map[string]any{"version": version, "path": bin, "pid": pid}, nil
}

// Error de arranque con la causa sola ("no such file or directory"), sin el
// "fork/exec <path>:" que agrega Go.
func launchError(bin string, err error) error {
	if err == nil {
		return nil
	}
	cause := err
	var pe *os.PathError
	var ee *exec.Error
	switch {
	case errors.As(err, &pe):
		cause = pe.Err
	case errors.As(err, &ee):
		cause = ee.Err
	}
	return &cliError{
		Code:    codeLaunchFailed,
		Msg:     fmt.Sprintf("no se pudo ejecutar %s: %v", bin, cause),
		Details: map[string]any{"path": bin},
	}
}

func cmdRun(args []string) (map[string]any, error) {
	args, detach := detachFlag(args)
	r, err := resolve()
	if err != nil {
		return nil, err
	}
	return runBinary(r.Version, r.Path, args, detach)
}

func cmdLaunch(args []string) (map[string]any, error) {
	args, detach := detachFlag(args)
	if len(args) == 0 {
		return nil, errf(codeInvalidArgs, "uso: godot-manager launch [--detach] <version> [args...]")
	}
	bin, err := requireInstalled(args[0])
	if err != nil {
		return nil, err
	}
	return runBinary(args[0], bin, args[1:], detach)
}

func usage(w io.Writer) {
	fmt.Fprintf(w, `Uso: godot-manager [--json] [--dir <carpeta>] <comando> [args]

Comandos:
  list                              Lista versiones instaladas
  list-remote [stable|dev|latest]   Lista versiones disponibles en GitHub (todas, filtradas, o la ultima de cada una)
  install <ver> [--mono] [--debugsymbols] [--templates] [--platforms=<p>,...] [--yes]
                                    Descarga, verifica checksum e instala una version oficial
                                    (--templates/--platforms agregan los export templates, como
                                    'templates'; --debugsymbols aplica al editor y a los templates)
  symbols <ver>                     Agrega los simbolos de debug a una version oficial instalada
                                    (>= 4.8-beta1, linux y windows)
  templates <ver> [--mono] [--platforms=<p>,...] [--debugsymbols[=<id|plataforma>,...|all]]
            [--debugsymbolsonly] [--remove=<p>,...] [--yes]
                                    Instala los export templates oficiales de una version y,
                                    opcionalmente, sus simbolos de debug (>= 4.8-beta1).
                                    --platforms: %s
                                      o una variante: linux.x86_64|x86_32|arm64|arm32,
                                      windows.x86_64|x86_32|arm64, web.threads|nothreads|
                                      dlink|dlink_nothreads
                                      (default: todas; baja solo los archivos de las elegidas)
                                    --debugsymbols sin lista: los de --platforms, o
                                      %s
                                      Ids: linux_debug.arm64, windows_release_x86_64.exe,
                                      macos_debug.arm64, android_release...
                                    --debugsymbolsonly: no toca los templates, solo baja los
                                      simbolos de los ya instalados (todos, o los filtrados)
                                    --remove=<p>,...: borra esos templates (plataformas o
                                      variantes) y sus simbolos; sin ninguno, la carpeta
  add <nombre> <path> [--symlink] [--force]
                                    Agrega un binario custom (build propio). Si el nombre
                                    ya existe falla, salvo con --force (lo reemplaza)
  remove <ver> [--yes] [--templates]
                                    Borra una version. Pregunta si borrar sus export templates;
                                    con --yes no pregunta y los borra solo con --templates
  set <ver>                         Setea la version default global
  set-local <ver>                   Setea la version para el proyecto actual (.godot-version)
  set-local --unset                 Quita la version del proyecto actual (vuelve a la default)
  which                             Muestra que binario usaria 'godot' en el directorio actual
  run [--detach] [args...]          Corre la version que corresponde al directorio actual (lo que hace 'godot')
  launch [--detach] <ver> [args...] Corre una version puntual sin cambiar la default
                                    (--detach: la lanza aparte, sin consola, y vuelve enseguida)
  plugins [list]                    Lista los plugins del proyecto actual (addons/*/plugin.cfg),
                                    cuales estan activos y si les falta algo
  plugins enable|disable <plugin>   Activa o desactiva un plugin en project.godot, sin abrir el
                                    editor (sirve si un plugin roto no lo deja abrir)
  plugins remove <plugin> [--yes]   Lo desactiva y borra su carpeta de addons/ (si lo instalo
                                    plugins add, tambien lo saca de plugins.json y plugins.lock)
  plugins search [texto] [--page n] Busca plugins en el Asset Store de Godot (sin texto, los mejor
                                    puntuados) y marca los no verificados para el Godot del proyecto
  plugins add <fuente>[@version] [--pin] [--name n] [--prerelease] [--no-enable] [--force]
                                    Instala un plugin y lo anota en plugins.json y plugins.lock.
                                    Fuente: store:publisher/slug (o publisher/slug), github:owner/repo,
                                    la URL de una de esas paginas o un .zip del disco. Elige la mas nueva que anda con el
                                    Godot del proyecto, o la mas cercana; con @version o --pin queda fijada
  plugins install [--force]         Instala lo que dice plugins.json, en las versiones de
                                    plugins.lock (verifica el sha256 de cada zip)
  plugins outdated                  Lista versiones nuevas de los plugins que andan con el Godot del
                                    proyecto, y las que no andan (y si el GitHub de uno del Store tiene una mas nueva)
  plugins update [<nombre>...] [--force] [--dry-run]
                                    Actualiza a la mas nueva que anda con el Godot del proyecto
                                    (no los fijados). No pisa archivos cambiados a mano sin --force.
                                    --dry-run: lista los archivos que agrega, cambia y borra
  plugins rollback <nombre> [--dry-run]
                                    Deshace su ultima actualizacion: vuelve a la version de antes
                                    (--dry-run: avisa los archivos cambiados a mano que se pierden)
  plugins clean <nombre> [--dry-run]
                                    Borra de sus carpetas de addons/ los archivos que no son suyos
  plugins check [<nombre>...]       Abre el proyecto sin ventana (godot --import) y muestra los
                                    errores de scripts de cada plugin
  plugins pin <nombre> [version]    Fija un plugin en la version instalada (o en otra, que instala)
  plugins unpin <nombre>            Lo suelta: update lo lleva a la mas nueva
  plugins apply <preset> [--no-enable] [--force]
                                    Suma al proyecto los plugins de un preset y los instala
                                    (search, add, install, outdated, update y pin usan un Godot
                                    4.2+ instalado para correr; --godot <ver> cambia la version
                                    del proyecto con la que se eligen plugins)
  presets [list]                    Lista los presets de plugins (en $GODOT_DIR/presets)
  presets show <nombre>             Muestra los plugins de un preset
  presets save <nombre> [--pin] [--force]
                                    Guarda los plugins.json del proyecto actual como preset (--pin:
                                    cada plugin fijado en la version que tiene instalada)
  presets add <nombre> <fuente>[@version]... [--prerelease]
                                    Agrega plugins a un preset (lo crea si no existe)
  presets drop <nombre> <plugin>... Saca plugins de un preset
  presets remove <nombre>           Borra un preset
  new <carpeta> [--name n] [--version v] [--renderer forward_plus|mobile|gl_compatibility]
      [--preset p] [--no-enable]    Crea un proyecto de Godot 4 vacio (con .godot-version si se
                                    pasa --version) y le instala los plugins del preset
  outdated                          Lista las versiones instaladas que tienen una mas nueva de la
                                    misma serie (4.7.1-stable -> 4.7.2-stable, 4.8-beta3 -> 4.8-rc1)
  upgrade <ver>                     Instala la mas nueva de su serie con lo mismo que tenia (mono,
                                    export templates, simbolos); si era la default, la nueva pasa
                                    a serlo. La vieja queda instalada
  prune [--dry-run] [--yes] [<proyecto>...]
                                    Borra las versiones oficiales (y sus export templates) que no
                                    usa la default ni ningun proyecto: los que se pasan, los del
                                    Project Manager de Godot y la carpeta actual
  path [add|remove]                 Dice si godot-manager esta en el PATH; add lo agrega (Windows:
                                    PATH del usuario; Linux y macOS: symlinks en ~/.local/bin)
  dirs                              Carpetas que usa: GODOT_DIR, la que usaria sin GODOT_DIR,
                                    versiones y export templates
  completion bash|zsh|fish|powershell
                                    Script de autocompletado para esa shell
  self-update [--check] [--yes]     Actualiza godot-manager (y la interfaz, si esta en la misma
                                    carpeta) a la ultima release; --check solo dice si hay una
                                    nueva (con --json, un objeto)
  version                           Muestra la version de godot-manager

Opciones:
  --json                            Salida en JSON en stdout (ver abajo)
  --dir <carpeta>, -C <carpeta>     Usa esa carpeta como directorio actual (which, set-local,
                                    run, launch, plugins); en which, set-local y plugins va despues
                                    del comando
  --yes, -y                         Confirma sin preguntar (remove, install, templates,
                                    plugins remove, prune, self-update). Sin terminal y sin --yes, lo
                                    que pide confirmacion falla

Salida con --json:
  list, list-remote, which,         El JSON del listado o de la version que corresponde
  plugins, outdated, path,
  self-update --check
  install, templates, symbols,      Un objeto por linea: {"event":"step","message"},
  upgrade, self-update, new,        {"event":"download","file","done","total"},
  plugins add|install|update|pin|apply
                                    {"event":"warn","message"}; la ultima linea es
                                    {"event":"done",...} o {"event":"error","code","message"}
  los demas                         {"ok":true,...} o {"error":{"code","message"}}
  Codigos de error: not_installed, no_default, no_release, no_build_for_platform,
  not_available, rate_limited, network, checksum, invalid_args, unknown_command,
  needs_confirmation, bad_token, already_installed, launch_failed, not_a_project,
  no_plugin, cannot_self_update, package_managed, plugin_conflicts, incompatible, no_preset, internal

Variables:
  GODOT_DIR                         Raiz de las versiones (ahora: %s)
  GITHUB_TOKEN                      Token opcional para la API de GitHub (sube el limite de pedidos)
`, strings.Join(templatePlatforms(), " "), strings.Join(defaultTemplateSymbols(), ","), godotDir)
}
