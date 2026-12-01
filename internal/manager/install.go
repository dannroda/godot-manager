package manager

import (
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"strings"
)

func cmdAdd(args []string) (map[string]any, error) {
	var symlink, force bool
	var pos []string
	for _, a := range args {
		switch a {
		case "--symlink":
			symlink = true
		case "--force":
			force = true
		default:
			if strings.HasPrefix(a, "-") {
				return nil, errf(codeInvalidArgs, "opcion desconocida '%s'", a)
			}
			pos = append(pos, a)
		}
	}
	if len(pos) != 2 {
		return nil, errf(codeInvalidArgs, "uso: godot-manager add <nombre> <ruta-al-binario> [--symlink] [--force]")
	}
	name, src := pos[0], pos[1]
	if !validName(name) {
		return nil, errf(codeInvalidArgs, "nombre invalido '%s'", name)
	}
	// un .app de macOS no se copia: se usa donde esta, con su binario adentro
	if runtime.GOOS == "darwin" && strings.HasSuffix(strings.TrimRight(src, "/"), ".app") {
		if b, ok := appBinary(src); ok {
			src, symlink = b, true
		}
	}
	if !isExecutable(src) {
		return nil, errf(codeInvalidArgs, "%s no existe o no es ejecutable", src)
	}
	dir := filepath.Join(versionsDir, name)
	replacing := exists(dir)
	if replacing && !force {
		return nil, &cliError{
			Code:    codeAlreadyInstalled,
			Msg:     fmt.Sprintf("ya hay una version '%s' (usa --force para reemplazarla)", name),
			Details: map[string]any{"version": name},
		}
	}
	wasDefault := replacing && defaultVersion() == name

	// Preparar en un temporal antes de tocar la instalacion previa (si existe).
	tmp, err := makeTemp(versionsDir)
	if err != nil {
		return nil, err
	}
	defer os.RemoveAll(tmp)
	staged := filepath.Join(tmp, "staged")
	if err := os.MkdirAll(staged, 0o755); err != nil {
		return nil, err
	}
	if err := os.WriteFile(filepath.Join(staged, customMarker), []byte("add\n"), 0o644); err != nil {
		return nil, err
	}
	if symlink {
		abs, err := filepath.Abs(src)
		if err != nil {
			return nil, err
		}
		if abs, err = filepath.EvalSymlinks(abs); err != nil {
			return nil, err
		}
		if runtime.GOOS == "windows" || runtime.GOOS == "darwin" {
			err = os.WriteFile(filepath.Join(staged, binMarker), []byte(abs+"\n"), 0o644)
		} else {
			err = os.Symlink(abs, filepath.Join(staged, "godot"))
		}
		if err != nil {
			return nil, err
		}
	} else {
		dst := filepath.Join(staged, "godot")
		if runtime.GOOS == "windows" {
			dst += ".exe"
		}
		if err := copyFile(src, dst, 0o755); err != nil {
			return nil, err
		}
	}

	backup := filepath.Join(tmp, "backup")
	if replacing {
		if err := os.Rename(dir, backup); err != nil {
			return nil, err
		}
	}
	if err := os.Rename(staged, dir); err != nil {
		if replacing {
			_ = os.Rename(backup, dir)
		}
		return nil, err
	}
	if symlink {
		out.step("Agregado '%s' como symlink a %s", name, src)
	} else {
		out.step("Agregado '%s' (copiado desde %s)", name, src)
	}
	bin, _ := versionBinary(name)
	if wasDefault && bin != "" {
		if err := setDefault(name, bin); err != nil {
			return nil, err
		}
	}
	return map[string]any{"version": name, "path": bin}, nil
}

func appBinary(app string) (string, bool) {
	bins, _ := filepath.Glob(filepath.Join(app, "Contents", "MacOS", "*"))
	for _, b := range bins {
		if isExecutable(b) {
			return b, true
		}
	}
	return "", false
}

// Desde 4.8-beta1 cada release trae simbolos de debug aparte para el editor.
func cmdSymbols(name string) (map[string]any, error) {
	if name == "" {
		return nil, errf(codeInvalidArgs, "uso: godot-manager symbols <version>[-mono]")
	}
	bin, err := requireInstalled(name)
	if err != nil {
		return nil, err
	}
	ver, mono := strings.CutSuffix(name, "-mono")
	syms, err := editorSymbolsFor(ver, mono)
	if err != nil {
		return nil, errf(codeNotAvailable, "%v", err)
	}
	dir := filepath.Dir(bin)
	if !pathWithinDir(versionsDir, dir) || runtime.GOOS == "darwin" {
		dir = filepath.Join(versionsDir, name)
	}
	file := filepath.Join(dir, syms.File)
	res := map[string]any{"version": name, "symbols": file}
	if exists(file) {
		out.step("'%s' ya tiene los simbolos de debug.", name)
		return res, nil
	}

	missing := errf(codeNotAvailable, "la release '%s' no tiene %s (existen desde 4.8-beta1, y solo para builds oficiales)", ver, syms.Asset)
	rel, err := getRelease(ver)
	if err != nil {
		if code, _ := errorInfo(err); code == codeNoRelease {
			return nil, missing
		}
		return nil, err
	}
	a := rel.asset(syms.Asset)
	if a == nil {
		return nil, missing
	}

	tmp, err := makeTemp(versionsDir)
	if err != nil {
		return nil, err
	}
	defer os.RemoveAll(tmp)
	out.step("Simbolos de debug: %s de descarga, ~3x en disco", humanSize(a.Size))
	zipPath := filepath.Join(tmp, "symbols.zip")
	if err := downloadVerified(githubDL+"/"+ver+"/"+a.Name, zipPath, "sha256", a.sha256(), false); err != nil {
		return nil, err
	}
	extracted := filepath.Join(tmp, "extracted")
	if err := extractZip(zipPath, extracted, syms.contains); err != nil {
		return nil, err
	}
	if !exists(filepath.Join(extracted, syms.File)) {
		return nil, errf(codeNotAvailable, "el zip no trae %s", syms.File)
	}
	if err := moveContents(extracted, dir); err != nil {
		return nil, err
	}
	out.step("Simbolos de debug instalados en %s", file)
	return res, nil
}

func cmdInstall(args []string) (map[string]any, error) {
	if len(args) == 0 {
		return nil, errf(codeInvalidArgs, "uso: godot-manager install <version> [--mono] [--debugsymbols] [--templates] [--platforms=<p>,...] [--yes]")
	}
	ver := args[0]
	var mono, symbols, templates, noVerify bool
	platforms := ""
	for _, opt := range args[1:] {
		switch {
		case opt == "--mono":
			mono = true
		case opt == "--debugsymbols":
			symbols = true
		case opt == "--templates":
			templates = true
		case opt == "--no-verify":
			noVerify = true
		case strings.HasPrefix(opt, "--platforms="):
			templates, platforms = true, opt
		default:
			return nil, errf(codeInvalidArgs, "opcion desconocida '%s'", opt)
		}
	}

	destName := ver
	if mono {
		destName += "-mono"
	}
	if !validName(destName) {
		return nil, errf(codeInvalidArgs, "version invalida '%s'", ver)
	}
	if _, ok := versionBinary(destName); ok {
		out.step("'%s' ya esta instalada.", destName)
	} else if err := installEditor(ver, mono, filepath.Join(versionsDir, destName), noVerify); err != nil {
		return nil, err
	}
	bin, _ := versionBinary(destName)
	res := map[string]any{"version": destName, "path": bin}

	if symbols {
		if _, err := cmdSymbols(destName); err != nil {
			return nil, err
		}
	}
	if templates {
		targs := []string{ver}
		if mono {
			targs = append(targs, "--mono")
		}
		if platforms != "" {
			targs = append(targs, platforms)
		}
		if symbols {
			targs = append(targs, "--debugsymbols")
		}
		t, err := cmdTemplates(targs)
		if err != nil {
			return nil, err
		}
		res["templates_dir"] = t["templates_dir"]
	}
	return res, nil
}

func installEditor(ver string, mono bool, dest string, noVerify bool) error {
	rel, err := getRelease(ver)
	if err != nil {
		return err
	}
	candidates, err := editorAssets(ver, mono)
	if err != nil {
		return errf(codeNoBuild, "%v", err)
	}
	a := firstAsset(rel, candidates)
	if a == nil {
		return errf(codeNoBuild, "la release '%s' no tiene build para esta plataforma (%s)", ver, strings.Join(candidates, ", "))
	}
	algo, sum := "sha512", manifestChecksum(ver, a.Name)
	if sum == "" {
		algo, sum = "sha256", a.sha256()
	}

	tmp, err := makeTemp(versionsDir)
	if err != nil {
		return err
	}
	defer os.RemoveAll(tmp)
	zipPath := filepath.Join(tmp, "godot.zip")
	if err := downloadVerified(githubDL+"/"+ver+"/"+a.Name, zipPath, algo, sum, noVerify); err != nil {
		return err
	}
	out.step("Extrayendo...")
	root := filepath.Join(tmp, "extracted")
	if err := extractZip(zipPath, root, nil); err != nil {
		return err
	}
	// los zip mono traen todo dentro de una carpeta (binario + GodotSharp/);
	// los de macOS, el .app, que queda tal cual
	if ents, _ := os.ReadDir(root); len(ents) == 1 && ents[0].IsDir() && !strings.HasSuffix(ents[0].Name(), ".app") {
		root = filepath.Join(root, ents[0].Name())
	}
	if err := moveContents(root, dest); err != nil {
		os.RemoveAll(dest)
		return err
	}
	os.Remove(filepath.Join(dest, customMarker))
	if err := setupBinary(dest, mono); err != nil {
		os.RemoveAll(dest)
		return err
	}
	out.step("Instalado en %s", dest)
	return nil
}

// Deja el binario de una version recien extraida donde versionBinary lo busca.
func setupBinary(dest string, mono bool) error {
	if runtime.GOOS == "darwin" {
		apps, _ := filepath.Glob(filepath.Join(dest, "*.app"))
		for _, app := range apps {
			if b, ok := appBinary(app); ok {
				rel, _ := filepath.Rel(dest, b)
				return os.WriteFile(filepath.Join(dest, binMarker), []byte(rel+"\n"), 0o644)
			}
		}
		return errf(codeNoBuild, "el zip no trae Godot.app")
	}
	if runtime.GOOS == "windows" {
		exes, _ := filepath.Glob(filepath.Join(dest, "Godot_v*.exe"))
		for _, e := range exes {
			if !strings.HasSuffix(e, "_console.exe") {
				return os.WriteFile(filepath.Join(dest, binMarker), []byte(filepath.Base(e)+"\n"), 0o644)
			}
		}
		return errf(codeNoBuild, "el zip no trae el ejecutable de Godot")
	}
	bins, _ := filepath.Glob(filepath.Join(dest, "Godot_v*"))
	var bin string
	for _, b := range bins {
		if fi, err := os.Stat(b); err == nil && fi.Mode().IsRegular() && !strings.HasSuffix(b, ".debugsymbols") {
			bin = b
			break
		}
	}
	if bin == "" {
		return errf(codeNoBuild, "el zip no trae el binario de Godot")
	}
	if err := os.Chmod(bin, 0o755); err != nil {
		return err
	}
	os.Remove(filepath.Join(dest, "godot"))
	if mono {
		// el mono busca GodotSharp/ al lado de su nombre original
		return os.Symlink(filepath.Base(bin), filepath.Join(dest, "godot"))
	}
	return os.Rename(bin, filepath.Join(dest, "godot"))
}

// remove <ver> [--yes] [--templates]: sin --yes pregunta por la terminal (y
// sin terminal falla); con --yes los templates solo se borran con --templates.
func cmdRemove(args []string) (map[string]any, error) {
	name, withTemplates := "", false
	for _, a := range args {
		switch {
		case a == "--templates":
			withTemplates = true
		case strings.HasPrefix(a, "-"):
			return nil, errf(codeInvalidArgs, "opcion desconocida '%s'", a)
		case name == "":
			name = a
		default:
			return nil, errf(codeInvalidArgs, "sobra '%s'", a)
		}
	}
	if name == "" {
		return nil, errf(codeInvalidArgs, "uso: godot-manager remove <version> [--yes] [--templates]")
	}
	bin, err := requireInstalled(name)
	if err != nil {
		return nil, err
	}
	dir := filepath.Join(versionsDir, name)

	// hay que resolverlo antes de borrar el binario
	templates := officialTemplatesDir(name)
	if templates == "" {
		templates = templatesDirFor(bin)
	}
	isDefault := defaultVersion() == name

	out.step("Se va a borrar %s (%s)", dir, humanSize(dirSize(dir)))
	if isDefault {
		out.warn("'%s' es la version default; va a quedar sin default.", name)
	}
	ok, err := confirm(fmt.Sprintf("¿Borrar '%s'?", name))
	if err != nil {
		return nil, err
	}
	if !ok {
		out.step("Cancelado.")
		return nil, nil
	}
	if err := os.RemoveAll(dir); err != nil {
		return nil, err
	}
	if isDefault {
		clearDefault()
	}
	out.step("Borrada '%s'", name)
	res := map[string]any{"version": name, "removed_templates": ""}

	if templates == "" {
		return res, nil
	}
	// otra version instalada puede usar la misma carpeta de templates
	for _, v := range installedVersions() {
		if officialTemplatesDir(v) == templates {
			out.warn("%s tambien usa %s", v, templates)
			break
		}
	}
	del := withTemplates
	if !del && !assumeYes {
		if del, err = confirm(fmt.Sprintf("¿Borrar tambien los export templates en %s (%s)?", templates, humanSize(dirSize(templates)))); err != nil {
			return nil, err
		}
	}
	if del {
		if err := os.RemoveAll(templates); err != nil {
			return nil, err
		}
		out.step("Templates borrados")
		res["removed_templates"] = templates
	}
	return res, nil
}
