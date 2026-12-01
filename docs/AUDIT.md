# Auditoría completa de salud de `godot-manager` (2026-12-01)

Documento operativo diseñado para que un agente (o una persona) corrija sistemáticamente todos los
problemas de salud del repositorio: seguridad, pérdida de datos, máquinas de estado implícitas,
carreras asíncronas, bugs de ciclo de vida/i18n/rendimiento, código duplicado, código muerto,
sobre-ingeniería, complejidad innecesaria, deuda de tests e higiene de CI/empaquetado.

Las reglas mecánicas y de diseño para que estos problemas no vuelvan a entrar viven en
[`CONSTRAINTS.md`](../CONSTRAINTS.md) y se verifican con [`tools/constraints.go`](../tools/constraints.go).

> **Numeración:** los hallazgos **1–20** conservan la numeración de la primera pasada de auditoría
> (para mantener compatibilidad con `CONSTRAINTS.md` y `tools/constraints.json`) e incorporan las
> ampliaciones descubiertas al revisar el repositorio completo. Los hallazgos **21–55** son nuevos,
> detectados en la auditoría línea por línea de Go, la GUI de Godot, `pluginkit/`, CI/CD y la suite
> de tests.

---

## 1. Mapa del proyecto y estado de salud

`godot-manager` instala versiones oficiales de Godot (editor, .NET, export templates, símbolos de
debug), resuelve la versión por proyecto con `.godot-version` y gestiona plugins vía `pluginkit/`.
Tiene tres módulos:

- **CLI en Go** (`cmd/`, `internal/manager/`): ~8.200 líneas, cero dependencias externas.
- **GUI en Godot 4** (`ui/`): 52 scripts de aplicación + 26 archivos de tests; habla con el CLI
  por `--json`.
- **`pluginkit/`**: ~1.400 líneas de GDScript embebidas en el binario Go (`pluginkit/embed.go`) y
  ejecutadas mediante un Godot headless.

**Carga asumida:** una persona en escritorio; un proceso CLI por vez desde terminal, pero la GUI
lanza múltiples procesos CLI en paralelo (lecturas + cola de escrituras + escaneo de proyectos en
hilo) sobre listas de hasta cientos de proyectos.

### Fotografía actual

| Dimensión | Estado medido |
|---|---|
| Tamaño total de código fuente | ~21.300 líneas (Go + GDScript + tools, sin `ui/addons/`) |
| Archivos más grandes (god files) | `commands.go` (979 L), `plugins.go` (681 L), `projects_screen.gd` (637 L), `gm_parse.gd` (600 L), `selfupdate.go` (477 L), `project_plugins.gd` (468 L), `kit.gd` (461 L), `plugins_manage.go` (455 L) |
| `go vet ./...` | limpio |
| `go test -cover ./...` | pasa; cobertura de `internal/manager`: **41,7 %** |
| Módulos Go con **0 %** cobertura | `zip.go`, `download.go`, `pathenv.go`, `pathenv_unix.go`, `dirs.go`, `templates.go` (casi todo), `versions.go` (`resolve`/`default`), `upgrade.go` (`cmd*`), `pluginkit.go` (`kitRun`), `commands.go` (`Main`/`dispatch`/`cmdInstall`/`cmdRemove`/`cmdSymbols`/`setupBinary`) |
| Tests GUI (`ui/tests/run_tests.gd`) | 230 tests (`test_i18n.gd` solo valida 3 de 438 cadenas de `en.po`) |
| Tests pluginkit (`pluginkit/tests/run_tests.gd`) | 108 aserciones (84 `eq` + 24 `check`), 0 tests para `cli.gd` y `http.gd`, sin captura de `SCRIPT ERROR` |
| Hallazgos totales | **55** (2 Críticos, 15 Altos, 24 Medios, 14 Bajos) |

### Veredicto

La base está bien estructurada y sin dependencias innecesarias, pero tiene **dos brechas críticas**
(borrado arbitrario de directorios por path traversal en `removePlugin` y corrupción de estado entre
proyectos en `ProjectPlugins`), **múltiples vulnerabilidades de integridad/seguridad** (symlink zip
slip, path traversal en `cmdTemplates`, borrado de temporales propios en `cleanStaleTemps`,
escrituras no atómicas y borrado silencioso de `plugins.json` corruptos en `pluginkit`), y una
**proliferación de máquinas de estado implícitas** en pantallas/diálogos de la GUI y globales
mutables en Go que hacen frágil cualquier cambio asíncrono o concurrente.

---

## 2. Protocolo obligatorio para el agente que ejecute las correcciones

1. **Un hallazgo (o grupo cohesivo del plan) por commit.** Mensajes en castellano, como el historial
   del repo.
2. **Antes de tocar un símbolo**, buscá todos sus usos (`grep -rn nombre cmd internal ui pluginkit tools`)
   y arreglá la causa raíz en un solo lugar.
3. **TDD por hallazgo:** todo bug o regla de seguridad lleva primero un test que falla antes del
   arreglo y pasa después.
4. **Después de cada commit**, corré `make check-task`. Si un arreglo mejora una métrica de
   `tools/constraints.json`, ejecutá `go run tools/constraints.go -ratchet` en el mismo commit.
   Si eliminás código listado en `allow_unused_gd`, sacalo también de `tools/constraints.json` y de
   la tabla **Excepciones** de `CONSTRAINTS.md`.
5. **i18n y changelog:** todo texto visible nuevo en `ui/` va con `tr()` (o `TranslationServer.translate()`
   en `static func`) + entrada en `ui/i18n/en.po`. Todo cambio visible al usuario va en
   **Unreleased** de `CHANGELOG.md` (en inglés).
6. **Cero sobre-ingeniería:** no agregues dependencias a `go.mod`, frameworks, jerarquías de herencia
   de pantallas ni abstracciones de un solo uso. Preferí borrar código y unificar helpers existentes.
7. **Nunca bajes la vara** de `CONSTRAINTS.md` ni `tools/constraints.json` para pasar un chequeo.

---

## 3. Índice maestro de hallazgos

| # | Sev. | Categoría | Resumen | Archivos principales |
|---|---|---|---|---|
| **21** | **Crítico** | Seguridad / Pérdida de datos | Path traversal permite borrar carpetas fuera del proyecto en `removePlugin` | `internal/manager/plugins.go` |
| **22** | **Crítico** | Máquina de estado implícita | `ProjectPlugins`: carreras asíncronas entre proyectos y `busy` compartido | `ui/dialogs/project_plugins.gd` |
| **1** | Alto | Bug / Integridad | Cancelar una operación de plugins no mata al Godot hijo | `internal/manager/pluginkit.go`, `pluginkit/installer.gd`, `pluginkit/cli.gd` |
| **2** | Alto | Bug | `pluginkit/versions.gd`: `1.0.0-beta.10 < 1.0.0-beta.9` | `pluginkit/versions.gd` |
| **3** | Alto | Rendimiento / Estado | Cada escritura lanza `which` para todos los proyectos | `ui/cli/gm_cli.gd`, `ui/screens/projects_screen.gd` |
| **4** | Alto | i18n | Textos del CLI en castellano mostrados en la GUI en inglés | `internal/manager/selfupdate.go`, `pathenv.go`, `ui/` |
| **11** | Alto | Seguridad | Se instala Godot sin verificar si falta el checksum | `internal/manager/download.go` |
| **23** | Alto | Seguridad | Symlink Zip Slip en `extractZip` | `internal/manager/zip.go` |
| **24** | Alto | Seguridad | Path traversal por `<version>` sin validar en `cmdTemplates` | `internal/manager/templates.go` |
| **25** | Alto | Bug / Pérdida de datos | `cleanStaleTemps` borra los directorios temporales de su propio proceso | `internal/manager/tempdir.go` |
| **26** | Alto | Bug / Pérdida de datos | `pluginkit/kit.gd`: 5 comandos omiten `manifest_error`; `remove()` borra `plugins.json` corrupto | `pluginkit/kit.gd` |
| **27** | Alto | Integridad | `pluginkit/lockfile.gd`: escrituras no atómicas e ignora `plugins.lock` corrupto | `pluginkit/lockfile.gd` |
| **28** | Alto | Bug | `sources.gd:store_releases` no ordena por versión (rompe `pick`/`outdated`/`update`) | `pluginkit/sources.gd` |
| **29** | Alto | Máquina de estado implícita | Globales mutables de paquete en Go nunca se resetean + `assumeYes` sobrecargado | `internal/manager/commands.go`, `output.go`, `util.go`, `paths.go` |
| **30** | Alto | Máquina de estado implícita | `cmdAdd --force` borra la versión previa antes de validar/copiar | `internal/manager/commands.go` |
| **31** | Alto | Máquina de estado implícita | Extracción parcial de símbolos envenena para siempre el chequeo de instalado | `internal/manager/commands.go`, `templates.go` |
| **32** | Alto | Máquina de estado implícita | `removeManaged` desactiva en `project.godot` antes de borrar y sin rollback | `internal/manager/plugins_manage.go` |
| **33** | Alto | Máquina de estado implícita | `ProjectsScreen`: doble `wait_to_finish()` / crash de hilo al salir | `ui/screens/projects_screen.gd` |
| **34** | Alto | Máquina de estado implícita | `RemoteScreen`: 5 campos de estado causan doble `_rebuild()` y error pegado | `ui/screens/remote_screen.gd` |
| **35** | Alto | i18n | 3 textos en español sin `tr()` y ausentes en `ui/i18n/en.po` | `ui/panels/job_panel.gd`, `installed_screen.gd`, `remote_screen.gd` |
| **36** | Alto | Ciclo de vida | `main.gd` filtra lambda en `SceneTree.node_added` y `GmCli` deja hijos huérfanos | `ui/main.gd`, `ui/cli/gm_cli.gd` |
| **37** | Alto | Constraints / Tests | `tools/constraints.go` falla al contar `check(` en pluginkit y omite `pluginkit/` en deadcode | `tools/constraints.go` |
| **5** | Medio | Duplicación | Lista de comandos copiada en 8+ lugares (y despareja) | `internal/manager/commands.go`, `completion.go`, `plugins_manage.go` |
| **6** | Medio | Duplicación | 14 parsers de flags a mano con reglas incompatibles | `internal/manager/*.go` |
| **7** | Medio | Código muerto / Compat | Compatibilidad rota con CLIs viejos dispersa en toda la GUI | `ui/cli/gm_parse.gd`, `gm_commands.gd`, `settings_screen.gd`, `project_plugins.gd`, `job_panel.gd` |
| **8** | Medio | Máquina de estado implícita | Flujo "versión no instalada" repartido en 5 campos + `args[2]` + `then_open` mágico | `ui/screens/projects_screen.gd` |
| **9** | Medio | Duplicación | Tres bucles idénticos "subiendo carpetas" (`findUp`) | `versions.go`, `upgrade.go`, `plugins.go` |
| **10** | Medio | Duplicación | Dos funciones de descarga con checksum casi idénticas | `download.go`, `selfupdate.go` |
| **12** | Medio | Duplicación | Pantallas repiten carga de listas, `_write_and_refresh`, foco y placeholders | `installed_screen.gd`, `remote_screen.gd`, `projects_screen.gd`, `project_plugins.gd` |
| **13** | Medio | Bug / Estado | Barra lateral queda desactualizada al instalar desde Descargar | `ui/screens/installed_screen.gd` |
| **14** | Medio | Bug | Plugins en proyectos fijados a un build propio (`projectGodot` y `cmdNew`) | `internal/manager/pluginkit.go`, `newproject.go` |
| **15** | Medio | Empaquetado | Segundo `PKGBUILD` en la raíz clavado en `2.3.1` | `PKGBUILD` |
| **16** | Medio | Código muerto | Código muerto y funciones/campos solo de tests (Go, GUI, pluginkit) | Múltiples archivos |
| **17** | Medio | Duplicación | Orden de versiones de Godot escrito 3 veces (`tags.go`, `gm_parse.gd`, `dir_naming.gd`) | `tags.go`, `gm_parse.gd`, `dir_naming.gd` |
| **19** | Medio | Integridad / Duplicación | `writeFileAtomic` hardcodea `.project.godot.*` y falta en `presets`, `default`, `.godot-version` | `plugins.go`, `presets.go`, `versions.go`, `commands.go` |
| **20** | Medio | Error swallowing | Errores de `plugins.json`, `plugins.lock` y presets rotos se tragan; 4× lecturas en `listPlugins` | `plugins_manage.go`, `plugins.go`, `presets.go` |
| **38** | Medio | Máquina de estado implícita | Carreras asíncronas en `InstalledScreen`, `AddPluginDialog`, `NewProjectDialog`, `SettingsScreen`, `ProjectsScreen`, `GmCli`, `UpdateBanner` | Varias pantallas y diálogos |
| **39** | Medio | Ciclo de vida | Falta `is_instance_valid(self)` tras `await` en 10 scripts de UI | `ui/screens/`, `ui/dialogs/`, `ui/app/`, `ui/main.gd` |
| **40** | Medio | Bug / Seguridad | `pluginkit/installer.gd`: backslashes de Windows, carpetas huérfanas al renombrar, `safe_path(".")`, sobreescritura de archivos raíz | `pluginkit/installer.gd` |
| **41** | Medio | Bug | `pluginkit/http.gd`: archivos parciales en disco, crash `host=null`, 403 como `rate_limited`, errores colapsados | `pluginkit/http.gd` |
| **42** | Medio | Bug | `pluginkit/sources.gd` (`assets: null`, `compatibility=` vacío) y `kit.gd` (`locked.version`, `apply` sin rollback) | `pluginkit/sources.gd`, `kit.gd` |
| **43** | Medio | Bug / Seguridad | `pathenv_unix.go` con `$HOME` vacío apunta al CWD; doble `selfExecutable()` | `internal/manager/pathenv_unix.go`, `pathenv.go` |
| **44** | Medio | Bug / Integridad | `installEditor`, `kitRun.call` y `selfupdate.go`: errores ignorados, `gz.Close()` faltante, `stderr` sin tope | `commands.go`, `pluginkit.go`, `selfupdate.go` |
| **45** | Medio | Rendimiento | `SelectableRow` emite `selected` 2× por clic; `OutputPanel` reconstruye 800 KB colapsado; `CliJob` concatena `O(N²)` | `selectable_row.gd`, `output_panel.gd`, `cli_job.gd` |
| **46** | Medio | Complejidad / Sobre-ingeniería | God file `commands.go` (979 L) + `map[string]any` sin tipos; UI imperativa en `ProjectPlugins` y `AddPluginDialog` | `commands.go`, `project_plugins.gd`, `add_plugin_dialog.gd` |
| **47** | Medio | Tests / Higiene | `test_i18n.gd` solo prueba 3/438 claves; `pluginkit/tests` sin logger de errores; PNG de playtest en git; `release.yml` taguea antes de crear release | `ui/tests/test_i18n.gd`, `pluginkit/tests/`, `.gitignore`, `release.yml` |
| **18** | Bajo | Rendimiento | `ProjectsScreen._rebuild()` recrea todas las filas en cada tecla y en `_select_path` | `ui/screens/projects_screen.gd` |
| **48** | Bajo | Máquina de estado implícita | `JobPanel`: un solo slot `_confirm_args` sobreescrito por jobs en cola | `ui/panels/job_panel.gd` |
| **49** | Bajo | Duplicación | Helpers duplicados menores en Go y GUI (`_add_tag`, colores hardcodeados, `GmParse` boilerplate, `godotDataDir`, `quoteCfg`, `appBinary`) | Varios archivos |
| **50** | Bajo | Sobre-ingeniería | `output.mu` incompleto, `newerInSeries` hack `"X"`, `InstallDialog.title_for` pass-through, campos DTO solo-escritura | `output.go`, `upgrade.go`, `install_dialog.gd`, `ui/cli/*.gd` |
| **51** | Bajo | Bug | `pluginkit/cli.gd` (flags sin valor, `version` exige `--project`, fallo silencioso en `--out`) y `zip.go` (doble `w.Close()`, `ContentLength <= 0`) | `pluginkit/cli.gd`, `internal/manager/zip.go` |
| **52** | Bajo | Rendimiento / Seguridad | `ThumbnailLoader` cachea `null` para siempre y cachés sin cota; accesos sin chequeo en diccionarios/arrays | `thumbnail_loader.gd`, `project_row.gd`, `settings_screen.gd`, `row_menu.gd` |
| **53** | Bajo | Bug / Plataforma | Edge cases en `commands.go`, `templates.go`, `pathenv_windows.go`, `exec_windows.go`, `tools/winres.go`, `tools/packaging.go` | Varios archivos Go |
| **54** | Bajo | CI / Scripts | Duplicación de versiones fijadas en `Makefile`/`ci.yml`, `tools/winres.go` fuera de `gofmt`, edge cases en `changelog.py` y `next-version.sh` | `Makefile`, `.github/` |
| **55** | Bajo | Tests | `test_case.gd` `assert_ne(3, 3.0)`, `print` de debug en `test_cli_contract.gd`, tests Go con fugas de `stdout`/CWD/globales | `ui/tests/`, `internal/manager/*_test.go` |

---

## 4. Hallazgos detallados por categoría

### Categoría A: Seguridad y pérdida de datos

#### 21. [Crítico] Path traversal permite borrar carpetas fuera del proyecto en `removePlugin`
- **Dónde:** `internal/manager/plugins.go:275-285`, `internal/manager/plugins.go:392-405`
- **Problema:** `projectPlugins` construye entradas para plugins ausentes directamente desde `enabled` de `project.godot` sin validar `filepath.IsLocal`. Si `project.godot` contiene `"res://addons/../../important/plugin.cfg"`, `pluginID` devuelve `"../../important"` y la línea 277 asigna `Path: filepath.Join(proj, "addons", filepath.FromSlash(id))` (`<proj>/../important`). Al llamar a `removePlugin(proj, "../../important")`, la rama `if` de la línea 398 encuentra el ID y **saltea** la guarda `filepath.IsLocal(rel)` de la línea 400 (que solo está en el `else if`), ejecutando `os.Rename(p.Path, trash)` + `os.RemoveAll(trash)` fuera del proyecto.
- **Arreglo:** Validar `rel := filepath.FromSlash(id); filepath.IsLocal(rel) && filepath.Clean(rel) != "."` antes de tocar disco en `removePlugin` (para ambas ramas), y en `projectPlugins` dejar `Path: ""` para cualquier ID no local.
- **Cómo verificar:** Test en `internal/manager/plugins_test.go` con `enabled=PackedStringArray("res://addons/../../outside/plugin.cfg")` y una carpeta hermana `outside/`: `removePlugin` no toca `outside/`.

#### 23. [Alto] Symlink Zip Slip en `extractZip`
- **Dónde:** `internal/manager/zip.go:67-74`
- **Problema:** `zipEntryPath` valida `f.Name`, pero `extractEntry` nunca valida el destino (`target`) de un symlink antes de llamar a `os.Symlink(string(target), out)`. Un zip malicioso con symlink `sub -> /tmp/outside` seguido del archivo regular `sub/pwn` escribe fuera de `dest` al atravesar `sub` con `os.MkdirAll`/`os.OpenFile`.
- **Arreglo:** Para entradas symlink, rechazar targets absolutos (`filepath.IsAbs(t)`) y exigir que `filepath.Rel(dest, filepath.Join(filepath.Dir(out), t))` cumpla `filepath.IsLocal`. Antes de crear archivos regulares, verificar que el directorio padre resuelto (`filepath.EvalSymlinks`) siga dentro de `dest`.
- **Cómo verificar:** Crear `internal/manager/zip_test.go` con un zip en memoria que incluya un symlink a `../outside` y un archivo dentro: `extractZip` debe devolver error y no escribir nada fuera de `dest`.

#### 24. [Alto] Path traversal por `<version>` sin validar en `cmdTemplates`
- **Dónde:** `internal/manager/templates.go:86-88, 168-169, 271-327`
- **Problema:** A diferencia de `cmdInstall` (`commands.go:644`, que valida `validName(destName)`), `cmdTemplates` nunca valida `ver`. `templatesName("../../evil", false)` devuelve `"../../evil"`, permitiendo que `filepath.Join(templatesBase, name)` escape de `templatesBase` tanto en `installTemplates` como en `installTemplateSymbols`.
- **Arreglo:** Validar `if !validName(ver) { return nil, errf(codeInvalidArgs, "version invalida '%s'", ver) }` al comienzo de `cmdTemplates`.
- **Cómo verificar:** Test unitario `cmdTemplates([]string{"../../evil"})` -> error `codeInvalidArgs` sin tráfico de red ni escritura en disco.

#### 25. [Alto] `cleanStaleTemps` borra directorios temporales activos de su propio proceso
- **Dónde:** `internal/manager/tempdir.go:53-57`
- **Problema:** La condición `if err == nil && pid > 0 && pid != os.Getpid() && processAlive(pid)` da `false` cuando `pid == os.Getpid()`, por lo que cae en `os.RemoveAll(dir)` y borra cualquier otro directorio temporal creado por el mismo proceso en el mismo `parent`.
- **Arreglo:** Eliminar `pid != os.Getpid() &&` (si el PID es el propio, el proceso está vivo).
- **Cómo verificar:** Agregar caso en `TestCleanStaleTemps` (`manager_test.go`) llamando a `makeTemp(dir)` dos veces consecutivas y verificando que ambos directorios siguen existiendo.

#### 26. [Alto] `pluginkit/kit.gd`: 5 comandos omiten `manifest_error` y `remove()` borra `plugins.json` corrupto
- **Dónde:** `pluginkit/kit.gd:147-149` (`outdated`), `183-184` (`update`), `219-220` (`pin`), `253-254` (`unpin`), `266-281` (`remove`)
- **Problema:** Solo `add`, `install` y `apply` llaman a `Lockfile.manifest_error(project)`. Si `plugins.json` tiene un error de sintaxis JSON:
  - `remove()` lee `manifest = {}`, borra el plugin del lock y ejecuta `Lockfile.write_manifest(project, manifest)` en `:281` (además ignorando el valor de retorno), **sobreescribiendo el `plugins.json` del usuario con `{"plugins": {}}`**.
  - `outdated`, `update`, `pin` y `unpin` tratan el manifest roto como vacío sin avisar.
- **Arreglo:** Verificar `Lockfile.manifest_error(project)` (y `lock_error`, ver #27) al inicio de los 5 métodos, devolviendo `_fail(bad)` si no está vacío. Chequear el retorno de `Lockfile.write_manifest` en `:281`.
- **Cómo verificar:** Test en `pluginkit/tests/run_tests.gd` con `"{invalid"` en `plugins.json`: los 5 métodos devuelven `error == "bad_manifest"` y el archivo en disco queda intacto.

#### 27. [Alto] `pluginkit/lockfile.gd`: escrituras no atómicas e ignora `plugins.lock` corrupto y `"plugins"` no-Dictionary
- **Dónde:** `pluginkit/lockfile.gd:29-30, 38-41, 84-91, 94-100, 103-109`
- **Problema:**
  1. `_write()` abre el destino directo con `FileAccess.WRITE` (trunca in-place), violando la regla de escritura atómica de `CONSTRAINTS.md`. Un corte deja `plugins.json` o `plugins.lock` truncado.
  2. No existe `lock_error(project)`: un `plugins.lock` corrupto se lee silenciosamente como `{}` y el siguiente comando lo sobreescribe perdiendo el tracking de todos los demás plugins.
  3. `file_error(path)` no valida que `data["plugins"]` sea `Dictionary`: `{"plugins": []}` pasa como válido, se lee como `{}` y se sobreescribe.
- **Arreglo:** En `_write()`, escribir a `path + ".tmp"`, comprobar `file.get_error()`, cerrar y renombrar con `DirAccess.rename_absolute(tmp, path)` (borrando `tmp` si falla). Agregar `lock_error(project)` y validar en `file_error` que, si existe `"plugins"`, sea `Dictionary`.
- **Cómo verificar:** Tests en `pluginkit/tests/run_tests.gd` para escritura atómica (sin `.tmp` sobrante), `{"plugins": []}` en `plugins.json`, y JSON roto en `plugins.lock`.

#### 11. [Alto] Se instala Godot sin verificar si falta el checksum
- **Dónde:** `internal/manager/download.go:51`
- **Problema:** Si falla la lectura del manifest oficial (incluso por un corte de red) y el asset no tiene `digest`, `manifestChecksum` devuelve `""`, se imprime un aviso y se instala/ejecuta un binario sin verificar.
- **Arreglo:** Fallar con `codeChecksum` indicando por qué no hubo checksum, salvo que se pase `--no-verify` explícitamente (la GUI nunca la pasa).
- **Cómo verificar:** Test con servidor `httptest` sin manifest ni `digest` -> error `codeChecksum`.

#### 40. [Medio] `pluginkit/installer.gd`: backslashes de Windows, carpetas huérfanas al renombrar, `safe_path(".")` y archivos raíz
- **Dónde:** `pluginkit/installer.gd:25-38, 47-49, 68-73, 104-105, 177-179, 191-201`
- **Problema:**
  1. `_toplevel(names)` busca `"/"` antes de normalizar `"\\"` a `"/"` en `:33` -> en zips empaquetados en Windows (`x\addons\x\plugin.cfg`), no se quita el prefijo raíz y el plugin se instala en `res://x/addons/...`.
  2. `prune_dirs(project, the_plan.folders)` solo revisa carpetas del zip *nuevo*: si un plugin se renombra de `addons/viejo` a `addons/nuevo`, `addons/viejo/` queda vacía para siempre.
  3. `safe_path(".")` devuelve `true`.
  4. Zips sin `addons/` pueden incluir archivos raíz (`project.godot`, `plugins.json`, `plugins.lock`, `.godot-version`) y sobreescribirlos con `--force`.
- **Arreglo:** Normalizar `\` a `/` antes de `_toplevel`; incluir `entry.get("folders", [])` en `prune_dirs`; rechazar `"." in relative.split("/")` en `safe_path`; prohibir sobreescribir los 4 archivos protegidos de la raíz del proyecto.
- **Cómo verificar:** Tests en `pluginkit/tests/run_tests.gd` para cada uno de los 4 casos.

#### 43. [Medio] `pathenv_unix.go`: `$HOME` vacío apunta al CWD en `removeFromPath` + doble `selfExecutable()`
- **Dónde:** `internal/manager/pathenv_unix.go:14-20, 42-76`, `internal/manager/pathenv.go:43, 62, 71-76`
- **Problema:** Si `os.UserHomeDir()` falla, `localBin()` devuelve `""`, y `filepath.Join("", "godot-manager")` apunta a `./godot-manager` en el CWD. Además `pathenv.go:62` vuelve a llamar a `selfExecutable()` ignorando su error, y `:73-76` imprime `"Listo: una terminal nueva..."` incluso cuando `!st.OnPath`.
- **Arreglo:** Cambiar firma a `localBin() (string, error)` y propagar el error; reutilizar `exe` desde `pathStatus`; condicionar el mensaje de éxito a `st.OnPath`.
- **Cómo verificar:** Nuevo `internal/manager/pathenv_unix_test.go` con `t.Setenv("HOME", "")` verificando error sin tocar CWD.

---

### Categoría B: Máquinas de estado implícitas y carreras asíncronas

#### 22. [Crítico] `ProjectPlugins`: carreras asíncronas entre proyectos y `busy` compartido
- **Dónde:** `ui/dialogs/project_plugins.gd:18, 64, 90-112, 235-249, 298-323`
- **Problema:** Un único `busy: bool` coordina `load_plugins()`, `check_updates()` y `_write()`. Mientras `load_plugins()` valida `project.path != path` después de `await job.finished`, **`_write()` y `check_updates()` no capturan `path` ni validan si el usuario cambió de proyecto**:
  - Si el usuario ejecuta `add_plugin`/`update_plugins` en Proyecto A y selecciona Proyecto B antes de que termine: `line_received` sobreescribe el `_status` de B, al terminar `_set_busy(false)` desbloquea B, recarga B y pisa su estado con el `done_text` de A.
  - Si `check_updates()` de A termina con B seleccionado, escribe el diccionario `updates` de A sobre B (`:248`).
  - Los métodos de mutación (`set_enabled`, `remove_plugin`, `add_plugin`, `update_plugins`, `set_pinned`, `apply_preset`, `save_preset` y `_install.pressed`) no chequean `if project == null or busy: return`.
- **Arreglo:** Capturar `var path := project.path` al inicio de `_write()` y `check_updates()`; chequear `if not is_instance_valid(self) or project == null or project.path != path: return` tanto en `line_received` como tras `await job.finished`. Reemplazar `busy: bool` por un contador `_busy_count: int` (o estado explícito por operación) y proteger la entrada de todos los métodos de mutación.
- **Cómo verificar:** Test en `ui/tests/test_project_plugins.gd`: lanzar `check_updates()` y `_write()` sobre proyecto A, llamar `open_for(B)` antes de terminar -> `updates` y `_status` de B no se alteran.

#### 29. [Alto] Globales mutables de paquete en Go nunca se resetean + `assumeYes` sobrecargado
- **Dónde:** `internal/manager/output.go:37`, `util.go:15-19, 40-50`, `paths.go:18-22`, `commands.go:48-54, 90, 94-99, 840`
- **Problema:** `Main()` muta `out.mode`, `assumeYes`, `godotDir`/`versionsDir`/`templatesBase` y `os.Chdir(dir)` sin resetear `out.mode = modeText` ni `assumeYes = false` al inicio. Dos llamadas a `Main()` en el mismo proceso filtran modo JSON y `--yes`. Además `assumeYes` significa "sí a todo" en todos los comandos excepto en `cmdRemove` (`:840`), donde significa "no borrar templates salvo que se pase `--templates`". Cada test debe parchear/restaurar 3–5 globales impidiendo `t.Parallel()`.
- **Arreglo:** Resetear `out.mode = modeText` y `assumeYes = false` al inicio de `Main()` (idealmente encapsular en un struct de contexto `runCtx` pasado por `dispatch`). Hacer explícita la semántica de borrado de templates en `cmdRemove` sin depender del significado invertido de `assumeYes`.
- **Cómo verificar:** Test que invoque `Main([]string{"--json", "version"})` seguido de `Main([]string{"version"})` verificando que la segunda devuelve texto plano.

#### 30. [Alto] `cmdAdd --force` borra la versión existente antes de validar/copiar el binario nuevo
- **Dónde:** `internal/manager/commands.go:492-550`
- **Problema:** `:509` ejecuta `os.RemoveAll(dir)` *antes* de resolver `filepath.EvalSymlinks(abs)` (`:526`) y antes de `copyFile` (`:546`). Si el binario origen está dentro de `dir` o falla la copia/symlink, la versión anterior se destruye y `default` queda roto. Además `:505` descarta el error de `setDefault` dentro de un `defer`.
- **Arreglo:** Preparar la versión nueva en `makeTemp(versionsDir)`, luego intercambiar atómicamente (`dir` -> `dir.old`, `staged` -> `dir`, borrar `dir.old`, con rollback si falla). Llamar `setDefault` tras el intercambio propagando su error.
- **Cómo verificar:** Test de `cmdAdd --force` con origen ilegible: la versión anterior sigue intacta.

#### 31. [Alto] Extracción parcial de símbolos envenena para siempre el chequeo "ya instalado"
- **Dónde:** `internal/manager/commands.go:580, 608-613`, `internal/manager/templates.go:221-224, 262-265`
- **Problema:** Tanto `cmdSymbols` como `installTemplateSymbols` extraen zips directamente en el destino final. Si falla a mitad de camino (ej. `.dSYM` en macOS o ABIs de Android), el archivo/directorio parcial hace que `exists(file)` devuelva `true` en la siguiente ejecución y salte la instalación para siempre.
- **Arreglo:** Extraer en `filepath.Join(tmp, "extracted")`, verificar el resultado esperado y recién entonces mover al destino.
- **Cómo verificar:** Test con zip truncado en `cmdSymbols`: no queda ningún `.debugsymbols`/`.dSYM` parcial en `dir`.

#### 32. [Alto] `removeManaged` muta `project.godot` antes de `kitRun.call("remove")` sin rollback
- **Dónde:** `internal/manager/plugins_manage.go:430-446`
- **Problema:** Desactiva el plugin en `project.godot` (`:434-442`) *antes* de llamar a `kitRun.call("remove", name)`. Si pluginkit falla (sin Godot 4.2+, archivo bloqueado o cancelado), el plugin sigue instalado pero quedó desactivado en `project.godot`. (`removePlugin` en `plugins.go:429-436` sí hace rollback.)
- **Arreglo:** Guardar los IDs desactivados y reactivarlos con `setPluginEnabled(proj, id, true)` si `kitRun.call` devuelve error (o ejecutar `kitRun.call` primero y desactivar solo si tuvo éxito).
- **Cómo verificar:** Test de `removeManaged` cuando `kitGodot()` falla: `project.godot` mantiene el plugin activado.

#### 33. [Alto] `ProjectsScreen`: doble `wait_to_finish()` / crash sobre nodo liberado en `scan_folder()` + `_exit_tree()`
- **Dónde:** `ui/screens/projects_screen.gd:112-114, 410-425`
- **Problema:** `scan_folder()` espera con `while _scan_thread.is_alive(): await get_tree().process_frame` y luego llama `_scan_thread.wait_to_finish()`. `_exit_tree()` también llama `_scan_thread.wait_to_finish()` sin poner `_scan_thread = null`. Si la pantalla sale del árbol o se libera mientras escanea, se intenta volver a unir el hilo o mutar UI ya liberada.
- **Arreglo:** Asignar `_scan_thread = null` tras `wait_to_finish()` en `_exit_tree()`, y comprobar `if not is_instance_valid(self) or _scan_thread == null: return -1` inmediatamente después de `await get_tree().process_frame`.
- **Cómo verificar:** Test en `ui/tests/test_projects_screen.gd`: iniciar `scan_folder()` y llamar `queue_free()` antes de que termine -> 0 errores.

#### 34. [Alto] `RemoteScreen`: máquina de estados implícita de 5 variables causa doble `_rebuild()` y error pegado
- **Dónde:** `ui/screens/remote_screen.gd:19-27, 57-64, 88-126`
- **Problema:** El estado vive repartido entre `_loaded`, `_loading_remote`, `_loading_installed`, `_load_error`, `_busy`, `_form_key`:
  1. Si `_loading_remote` termina antes que `_loading_installed`, `refresh()` hace `await _loading_installed.finished` (`:107`), provocando que **tanto `refresh_installed()` (`:124`) como `refresh()` (`:108`) ejecuten `_rebuild()`**, destruyendo y recreando ~150 filas dos veces seguidas.
  2. `_loaded = true` se asigna en `:91` *antes* de que `list-remote` tenga éxito. Si falla (offline), al cambiar de pestaña y volver, `_on_shown()` ve `_loaded == true` y nunca reintenta cargar.
- **Arreglo:** Reemplazar `_loaded`/`_load_error` por `enum LoadState { IDLE, LOADING, READY, ERROR }`, marcar `READY` solo al tener éxito y evitar que ambos callers disparen `_rebuild()`.
- **Cómo verificar:** Tests en `ui/tests/test_remote_screen.gd`: (a) fallo inicial + ocultar/mostrar -> reintenta; (b) `_loading_remote` termina antes que `_loading_installed` -> `_rebuild` corre 1 sola vez.

#### 8. [Medio] El flujo de "versión no instalada" guarda su estado en cinco campos sueltos
- **Dónde:** `ui/screens/projects_screen.gd:40-46, 270-335`
- **Problema:** Máquina de estados implícita (preguntando → cambiando versión → abriendo) escondida en `_open_after`, `_missing_for`, `_missing_installed`, `_missing_default`, `_missing_suggested` y `then_open` con valores mágicos `-1/0/1`. `change_version` extrae la carpeta de `args[2]`; otro error de escritura pisa `_open_after`; dos `ask_missing` seguidos pisan `_missing_for` y aplican la elección al proyecto equivocado.
- **Arreglo:** Pasar el contexto en un `Dictionary` local por `bind` (`choice.connect(_on_missing_choice.bind(ctx), CONNECT_ONE_SHOT)`). `change_version(path, args, then_open)` recibe la carpeta explícita (sin leer `args[2]`). Convertir `then_open` en `enum OpenAfter { NONE, EDIT, RUN }`. Borrar los 5 campos.
- **Cómo verificar:** Test en `ui/tests/test_missing_version.gd`: abrir para A y luego B, elegir en A -> cambia A.

#### 38. [Medio] Carreras asíncronas por falta de serialización en 6 pantallas/componentes de la GUI
- **Dónde:**
  1. `ui/screens/installed_screen.gd:23-27, 128-146` (`check_updates`): si las versiones instaladas cambian mientras `outdated` está en vuelo, el nuevo chequeo se descarta y nunca vuelve a dispararse.
  2. `ui/dialogs/add_plugin_dialog.gd:33, 101-131` (`search`): un retorno temprano en `:112` tras cancelar un job previo deja `_search.disabled = true` para siempre; cerrar el diálogo no cancela `_search_job`.
  3. `ui/dialogs/new_project_dialog.gd:50-72` (`open_with`): `list` y `presets` no tienen token de serie ni chequeo de `visible`; reabrir rápido pisa la selección del usuario.
  4. `ui/screens/settings_screen.gd:132-141, 181-188, 214-226, 230-245, 264-270`: `_run_test`, `refresh_path`, `refresh_dirs` y `_toggle_path` carecen de serialización; editar `_binary_path` durante un probe deja pintado el resultado viejo; `show_path_status(null)` re-habilita `_path_button` durante una escritura activa.
  5. `ui/screens/projects_screen.gd:220-266`: `open_change_version()` no verifica `selected == e` tras `await`; `open_selected()` no bloquea doble clic (lanza dos editores).
  6. `ui/cli/gm_cli.gd:98-104` y `ui/panels/update_banner.gd:29, 40-68, 97`: `GmCli.check()` y `UpdateBanner.check_if_due()` no serializan llamadas concurrentes; `UpdateBanner` desreferencia `info.latest` sin chequear `info != null` en `:29` y `:97`.
- **Arreglo:** Usar un patrón uniforme de contador serial (`_serial += 1; var s := _serial; ...; if s != _serial: return`) o cancelación del job anterior en cada uno de los 6 puntos, más guardas `info != null` en `UpdateBanner`.
- **Cómo verificar:** Un test de solapamiento por componente en `test_version_updates.gd`, `test_add_plugin_dialog.gd`, `test_new_project.gd`, `test_app_settings.gd`, `test_projects_screen.gd`, `test_gm_cli.gd` y `test_update_banner.gd`.

#### 48. [Bajo] `JobPanel`: un solo slot `_confirm_args` sobreescrito por jobs en cola
- **Dónde:** `ui/panels/job_panel.gd:15-16, 47-50, 116-120`
- **Problema:** Si dos jobs en cola fallan con `needs_confirmation`, el segundo pisa `_confirm_args`/`_confirm_title` del primero, y confirmar no limpia los campos.
- **Arreglo:** Guardar confirmaciones pendientes en un `Array[Dictionary]` FIFO y limpiar al confirmar/cancelar.
- **Cómo verificar:** Test en `ui/tests/test_job_panel.gd` con dos jobs `needs_confirmation` seguidos.

---

### Categoría C: Bugs funcionales, ciclo de vida, i18n y rendimiento

#### 1. [Alto] Cancelar una operación de plugins no la corta
- **Dónde:** `internal/manager/pluginkit.go:123`, `ui/cli/cli_job.gd`, `ui/screens/projects_screen.gd:350`, `pluginkit/installer.gd:86`
- **Problema:** Cancelar en la GUI mata a `godot-manager`, pero el Godot headless hijo queda huérfano y termina escribiendo `addons/`, `plugins.json` y `plugins.lock`. Si el hijo muere a mitad de `installer.apply`, quedan archivos sin lock y el siguiente `plugins update` falla hasta pasar `--force`.
- **Arreglo:**
  1. Linux: `Pdeathsig: syscall.SIGKILL` en `SysProcAttr` (archivo con build tag `linux`).
  2. Multiplataforma (macOS/Windows/Linux): pasar `--parent-pid <pid>` a `pluginkit/cli.gd` y chequear `OS.is_process_running(parent)` entre pasos, saliendo sin escribir lock si el padre murió. (En Windows, opcionalmente Job Object con `JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE`.)
  3. `installer.apply`: escribir cada archivo a `target + ".tmp"` y renombrar todos al final; limpiar `.tmp` en error.
- **Cómo verificar:** Test Go con `kitGodot` falso que duerme y escribe un archivo -> matar al CLI verifica que el archivo no se crea; test en `pluginkit` de `apply` con destino no escribible a mitad de camino.

#### 2. [Alto] `pluginkit/versions.gd`: `1.0.0-beta.10` se ordena antes que `1.0.0-beta.9`
- **Dónde:** `pluginkit/versions.gd:7` (`compare`)
- **Problema:** El sufijo pre-release se compara lexicográficamente (`"beta.10" < "beta.9"`), instalando versiones viejas con `--prerelease` o en fallback.
- **Arreglo:** Comparar el sufijo por partes separadas por `.` según SemVer (números como enteros, textos lexicográficamente, número < texto, menos partes < más partes).
- **Cómo verificar:** Casos en `pluginkit/tests/run_tests.gd`: `beta.10 > beta.9`, `rc.1 > beta.10`, `1.0.0-alpha < 1.0.0-alpha.1`.

#### 3. [Alto] Cada escritura lanza un `which` por proyecto
- **Dónde:** `ui/cli/gm_cli.gd:198`, `ui/screens/projects_screen.gd:105`, `installed_screen.gd:79`, `remote_screen.gd:50`
- **Problema:** `versions_changed` se emite para todo job `WRITE` (activar plugin, `pin`, `path add`, `set-local`), disparando N procesos `godot-manager --dir <p> which` en paralelo.
- **Arreglo:** Emitir `versions_changed` solo si el subcomando está en `["install", "remove", "add", "set", "upgrade", "prune", "templates", "symbols"]`. Para `set-local`, resolver solo ese proyecto (`resolve_versions([path])`).
- **Cómo verificar:** Test en `ui/tests/test_gm_cli.gd`: `write` de `plugins enable` no emite `versions_changed`; `install`, sí.

#### 4. [Alto] Textos del CLI en castellano dentro de la GUI en inglés
- **Dónde:** `internal/manager/selfupdate.go:162`, `pathenv.go`, y mensajes `err.Error()` mostrados crudos en la GUI
- **Problema:** Campos como `managed` (`"el gestor de paquetes"`) y `reason` llegan en castellano y se interpolan en frases inglesas de la GUI.
- **Arreglo:** Enviar códigos fijos en JSON (`"package_manager" | "scoop" | "homebrew" | ""`) y traducir en la GUI con `tr()`. Para errores, priorizar traducción por `err.code` en la GUI.
- **Cómo verificar:** Test de `parse_path` con `managed: "package_manager"` en locale `en` sin `"gestor"`.

#### 28. [Alto] `sources.gd:store_releases` no ordena las releases por versión
- **Dónde:** `pluginkit/sources.gd:76-92, 131-143`
- **Problema:** `pick()` asume que las releases vienen ordenadas de más nueva a más vieja (`github_releases()` ordena en `:120`, pero `store_releases()` **no ordena**). Si el Asset Store devuelve una release de mantenimiento o en orden inverso, `pick()` instala una versión vieja y `outdated`/`update` mienten.
- **Arreglo:** Ordenar `result` en `store_releases()` (o en `releases()`) con `Versions.compare(a.version, b.version) > 0`.
- **Cómo verificar:** Test en `pluginkit/tests/run_tests.gd` pasando `[v1.0.0, v2.0.0]` a `Sources.store_releases()` y verificando `Sources.pick(list, "4.6").version == "v2.0.0"`.

#### 35. [Alto] 3 textos visibles en español sin `tr()` y ausentes en `ui/i18n/en.po`
- **Dónde:**
  - `ui/panels/job_panel.gd:178`: `"%s — %s de %s (%d%%)"` (en inglés muestra `" de "`!)
  - `ui/screens/installed_screen.gd:206`: `"Ir a Descargar"`
  - `ui/screens/remote_screen.gd:151`: `"GitHub no devolvió ninguna versión."`
  - (Además `remote_screen.gd:144, 152, 182, 183` e `install_form.gd:13, 150` omiten `tr()` explícito.)
- **Arreglo:** Envolver `job_panel.gd:178` con `TranslationServer.translate(...)` y los demás con `tr(...)`, y agregar las 3 entradas faltantes a `ui/i18n/en.po`.
- **Cómo verificar:** Aserciones en `ui/tests/test_i18n.gd` con locale `"en"` + chequeo automatizado de todas las claves (ver #47).

#### 36. [Alto] Fuga de conexión global en `main.gd` y procesos huérfanos en `GmCli`
- **Dónde:** `ui/main.gd:216-218`, `ui/cli/gm_cli.gd:34-43`
- **Problema:**
  1. `main.gd:216` conecta una lambda anónima a `get_tree().node_added` y nunca la desconecta en `_exit_tree()`, acumulando callbacks permanentes cada vez que se instancia/libera `main.tscn`.
  2. `GmCli` (autoload) no implementa `_exit_tree()`, dejando procesos CLI en vuelo huérfanos al cerrar la aplicación.
- **Arreglo:** Usar un método con nombre `_on_node_added` en `main.gd` y desconectarlo en `_exit_tree()`. Implementar `_exit_tree()` en `gm_cli.gd` cancelando `_running.duplicate()` y vaciando `_write_queue`.
- **Cómo verificar:** Test instanciando/liberando `main.tscn` dos veces sin crecimiento en `node_added.get_connections()`; test de `GmCli._exit_tree()` matando un job activo.

#### 13. [Medio] La barra lateral queda vieja después de instalar desde Descargar
- **Dónde:** `ui/screens/installed_screen.gd:79`
- **Problema:** `InstalledScreen` solo refresca con `versions_changed` si está visible; el contador de actualizaciones en la barra lateral queda desactualizado.
- **Arreglo:** Refrescar siempre (`list` es local y rápido).
- **Cómo verificar:** Test en `test_version_updates.gd` con Versiones oculta verificando `summary_changed`.

#### 14. [Medio] Plugins de un proyecto fijado a un build propio (`projectGodot` y `cmdNew`)
- **Dónde:** `internal/manager/pluginkit.go:100`, `internal/manager/newproject.go:61-68, 102-127`
- **Problema:** Un `.godot-version` o `--version` con nombre custom (`mi-build`) se pasa tal cual como `--godot mi-build` a pluginkit, haciendo fallar la resolución de versiones. Además `cmdNew` ignora el error de `os.ReadDir` (`:65`) y deja una carpeta a medio crear si falla escribir uno de los archivos (`:115-119`).
- **Arreglo:** Si `versionTag(v) == ""` y sin `\d+\.\d+`, usar `config/features` de `project.godot` (o `feature` en `cmdNew`). Comprobar error de `os.ReadDir` y borrar `dir` si se creó en `cmdNew` y falla la escritura.
- **Cómo verificar:** Casos nuevos en `TestProjectGodot` y `presets_test.go`.

#### 39. [Medio] Falta `is_instance_valid(self)` tras `await` en 10 scripts de la GUI
- **Dónde:** `projects_screen.gd`, `installed_screen.gd`, `remote_screen.gd`, `settings_screen.gd`, `project_plugins.gd`, `add_plugin_dialog.gd`, `new_project_dialog.gd`, `prune_dialog.gd`, `thumbnail_loader.gd:104`, `main.gd:150, 201`
- **Problema:** Si un nodo se libera (`queue_free()`) mientras está suspendido en `await job.finished` (de `GmCli`) o `await http.request_completed`, al reanudarse intenta acceder a nodos/campos liberados.
- **Arreglo:** Agregar `if not is_instance_valid(self) or is_queued_for_deletion(): return` inmediatamente después de `await` sobre señales externas/autoload (y centralizarlo en el helper compartido de #12).
- **Cómo verificar:** Test liberando una pantalla/diálogo con un `CliJob` pendiente y finalizando el job -> 0 errores de script.

#### 41. [Medio] `pluginkit/http.gd`: archivos parciales en disco, crash `host=null`, 403 como `rate_limited`
- **Dónde:** `pluginkit/http.gd:11-12, 27-29, 35-37, 52-59`
- **Problema:** `download()` deja el cuerpo de error HTTP escrito en `path` al fallar; `_init(host_node: Node = null)` crashea en `:37` si se omite; HTTP `403` siempre se clasifica como `rate_limited` (incluso por token inválido o repo privado); todos los `HTTPRequest.Result` (incluso disco lleno / TLS) se colapsan en `"no_connection"`.
- **Arreglo:** Hacer `host_node` obligatorio; borrar `path` ante error en `download`; mapear `403` a `rate_limited` solo si `X-RateLimit-Remaining: 0` (o `429`); mapear errores de escritura de archivo a `write_failed`; extraer `_classify_response` puro y testearlo.
- **Cómo verificar:** Tests unitarios nuevos en `pluginkit/tests/run_tests.gd` para `_classify_response`.

#### 42. [Medio] `pluginkit/sources.gd` (`assets: null`, `compatibility=` vacío) y `kit.gd` (`locked.version`, `apply` sin rollback)
- **Dónde:** `pluginkit/sources.gd:52-53, 103`, `pluginkit/kit.gd:74-84, 111, 121, 165, 208-209, 225, 228, 240-247, 340-344`
- **Problema:**
  1. `sources.gd:103` falla en tiempo de ejecución si GitHub devuelve `"assets": null`; `:52-53` emite `&compatibility=` vacío para builds sin número.
  2. `kit.gd` accede a `locked.version` sin `.get("version", "")` (error fatal si falta la clave).
  3. `kit.apply()` escribe `plugins.json` *antes* de ejecutar `await install()`; si `install()` falla por red o conflictos, `plugins.json` queda mutado con entradas sin instalar.
- **Arreglo:** Validar `if assets is Array:` y `if not num.is_empty():` en `sources.gd`; usar `str(locked.get("version", ""))` en `kit.gd`; restaurar el manifest previo si `apply()` falla sin haber instalado nada.
- **Cómo verificar:** Tests en `pluginkit/tests/run_tests.gd` con `"assets": null`, `"mi-build"` y entrada de lock sin `"version"`.

#### 44. [Medio] `installEditor`, `kitRun.call` y `selfupdate.go`: errores ignorados, `gz.Close()` faltante y `stderr` sin límite
- **Dónde:** `internal/manager/commands.go:717-724`, `pluginkit.go:38-64, 144-171`, `selfupdate.go:140-141, 280-287, 401-442`
- **Problema:**
  1. `installEditor` no borra `dest` si `moveContents` falla a mitad de camino (mejor: correr `setupBinary` dentro de `tmp` y luego `os.Rename(root, dest)`).
  2. `kitRun.call` ignora `cmd.Wait()` y `sc.Err()`, acumula `stderr` en un `bytes.Buffer` sin límite, y `kitDir()` lee cada archivo embebido dos veces.
  3. `selfupdate.go:401` nunca cierra `gz` (`defer gz.Close()` faltante); `sumFromRelease` ignora `sc.Err()`; `packageManager` se calcula dos veces; `replaceFiles` ignora errores de `os.Remove(old)`.
- **Arreglo:** Aplicar cada corrección puntual (con tope de 64 KiB para `stderr` en `kitRun.call`).
- **Cómo verificar:** Tests unitarios de `installEditor` con zip incompleto, `kitRun.call` con exit non-zero sin `result.json`, y `sumFromRelease` con stream cortado.

#### 45. [Medio] Rendimiento en UI: doble `selected` por clic, `OutputPanel` reconstruyendo 800 KB colapsado y `CliJob` `O(N²)`
- **Dónde:** `ui/rows/selectable_row.gd:28, 34-41`, `ui/panels/output_panel.gd:76-93`, `ui/cli/cli_job.gd:171-177`
- **Problema:**
  1. `SelectableRow._gui_input()` llama `grab_focus()` (emite `selected` vía `focus_entered`) y acto seguido vuelve a emitir `selected.emit(self)` — cada clic dispara toda la cascada de selección dos veces.
  2. `OutputPanel._update_title()` re-parsea JSON para los 200 jobs del historial en cada evento, y `_render()` reconstruye hasta 800 KB de BBCode aunque el panel esté colapsado (`_body.visible == false`).
  3. `CliJob._emit_line()` hace `stdout += text + "\n"` en cada línea (`O(N²)` para `list-remote`).
- **Arreglo:** Emitir `selected` en `_gui_input` solo si ya tenía foco; cachear el error parseado por job y renderizar `_log.text` solo cuando `_body.visible` es `true` (y al expandir); acumular líneas en `PackedStringArray` y unirlas con `"\n".join(...)`.
- **Cómo verificar:** Test de clic en `SelectableRow` (1 sola emisión); tests existentes de `OutputPanel` y `GmCli`.

#### 18. [Bajo] `ProjectsScreen._rebuild()` recrea todas las filas en cada tecla y en `_select_path`
- **Dónde:** `ui/screens/projects_screen.gd:475-540`
- **Problema:** Cada letra del filtro y cada `_select_path()` destruyen y reinstancian todas las filas.
- **Arreglo:** Para el filtro, alternar `row.visible` y reordenar con `move_child`; recrear filas solo cuando cambia `entries`; en `_select_path()`, seleccionar la fila existente sin reconstruir.

#### 51. [Bajo] `pluginkit/cli.gd` y `internal/manager/zip.go` edge cases
- **Dónde:** `pluginkit/cli.gd:24-33, 50-54, 91-92`, `internal/manager/zip.go:147-149, 209-241`
- **Problema:** En `cli.gd`, flags desconocidos o sin valor caen silenciosamente en `rest`, `version` exige `--project`, y si `--out` falla al abrir, sale con código `0`. En `zip.go`, `remoteEntry` tiene `defer w.Close()` + `return w.Close()`, y `ContentLength <= 0` con HTTP 200 muestra un confuso `(HTTP 200)`.
- **Arreglo:** Rechazar `--*` desconocidos/sin valor, permitir `version` sin `--project`, salir con `quit(1)` si `--out` no abre; cerrar `w` solo en error en `remoteEntry` y dar mensaje claro si falta `Content-Length`.

#### 52. [Bajo] `ThumbnailLoader` cachea `null` para siempre, cachés sin cota y accesos sin chequeo
- **Dónde:** `ui/app/thumbnail_loader.gd:19-22, 97-121`, `ui/rows/project_row.gd:107`, `ui/screens/settings_screen.gd:141`, `ui/dialogs/add_plugin_dialog.gd:129-130`, `ui/rows/row_menu.gd:20`, `delete_version_dialog.gd:39-40`, `change_version_dialog.gd:85-88`
- **Problema:** Una descarga fallida de miniatura queda cacheada como `null` toda la sesión; `_textures` y `ProjectRow._icon_cache` crecen sin cota; accesos por punto/índice sin `.get()` ni chequeo de límites/nulos.
- **Arreglo:** No cachear `null` en `_textures`, limpiar colas en `_exit_tree()`, y usar `.get()` / chequeos de rango y nulos.

#### 53. [Bajo] Edge cases menores de plataforma y herramientas Go
- **Dónde:** `commands.go:575` (`HasPrefix` en rutas -> usar `filepath.Rel` + `IsLocal`), `commands.go:866` (`usage` omite macOS en `symbols`), `templates.go:333` (`exec.Command` sin timeout -> `CommandContext` 10s), `pathenv_windows.go:144-147` (reescribe registro con `;;` aunque no borró nada), `exec_windows.go:20-21` (falta `defer signal.Stop(sig)`), `tools/winres.go:48-56` (slice sin bounds check en `.ico`), `tools/packaging.go:37` (`http.Get` sin timeout) y `packaging/arch/PKGBUILD:39-44` (ejecuta binario target en cross-build).

---

### Categoría D: Código duplicado

#### 5. [Medio] Lista de comandos copiada en 8+ lugares (y despareja)
- **Dónde:** `internal/manager/commands.go:19, 45, 77, 94, dispatch, usage (incl. 22 códigos de error de errors.go)`, `completion.go:12-35`, `plugins_manage.go:18`
- **Problema:** `self-update --check --json` falla; `symbols` no acepta `--yes`; `presets save --dir` falla; `completionOptions["plugins"]` omite `--name`, `--prerelease`, `--no-enable`, `--page`; `completionOptions["presets"]` omite `--prerelease`.
- **Arreglo:** Una única tabla `var commands = map[string]command{...}` de la que leen `Main`, `dispatch`, `usage` y `completion`. Derivar también la lista de códigos de error desde `errors.go`.
- **Cómo verificar:** Test que recorre `commands` contra `usage` y completion; test de `self-update --check --json` y `presets save --dir`.

#### 6. [Medio] 14 parsers de flags a mano con reglas incompatibles
- **Dónde:** `cmdAdd`, `cmdInstall`, `cmdRemove`, `cmdTemplates`, `cmdPrune`, `cmdNew`, `cmdPresetSave`, `cmdSelfUpdate`, `parseKitFlags`, más `takeDirFlag`, `stripDirFlag`, `jsonFlag`, `yesFlag` (`util.go:138-187`) y `detachFlag` (`commands.go:393-398`)
- **Problema:** `install --platforms linux` falla mientras `new --version 4.5` funciona; `cmdAdd` acepta `-x` como nombre de versión válido (`validName("-x") == true`).
- **Arreglo:** Generalizar `parseKitFlags` a `parseFlags(args, bools, values)` aceptando `--k v` y `--k=v` y rechazando cualquier `-*` desconocido; migrar los 9 comandos y unificar el pre-parseo en `Main`.
- **Cómo verificar:** `TestParseFlags` cubriendo todas las formas + `cmdAdd([]string{"-x", bin})` -> `codeInvalidArgs`.

#### 9. [Medio] Tres búsquedas "subiendo carpetas" iguales
- **Dónde:** `internal/manager/versions.go:139`, `upgrade.go:172`, `plugins.go:103`
- **Arreglo:** Extraer `findUp(dir, name string) (string, bool)` en `util.go` y usarlo en los tres.

#### 10. [Medio] Dos funciones de descarga con checksum casi idénticas
- **Dónde:** `internal/manager/download.go:24` (`downloadVerified`) y `selfupdate.go:313` (`downloadAsset`)
- **Arreglo:** Unificar en `downloadVerified` aceptando la respuesta/getter y el algoritmo; eliminar `downloadAsset`. Agregar test con `httptest` para checksum erróneo.

#### 12. [Medio] Pantallas repiten carga de listas, `_write_and_refresh`, foco y placeholders
- **Dónde:** `ui/screens/installed_screen.gd`, `remote_screen.gd`, `projects_screen.gd`, `ui/dialogs/project_plugins.gd`
- **Problema:** Se repite (a) el patrón cargar/placeholder/error, (b) el bloque exacto de 8 líneas `_write_and_refresh()` + `_busy` en `InstalledScreen` y `RemoteScreen`, y (c) guardado/restaurado de foco + limpieza de hijos + `_show_placeholder` + selección/atajos en las 3 pantallas (y por copiarlo a mano, `RemoteScreen` olvidó preservar foco).
- **Arreglo:** Helper estático compartido de carga asíncrona (con guardia `is_instance_valid`) + `ListFocus.clear_children()` y `ListFocus.preserve_focus()`. Sin herencia de pantallas.

#### 17. [Medio] Orden de versiones de Godot escrito 3 veces
- **Dónde:** `internal/manager/tags.go` (4 números), `ui/cli/gm_parse.gd:472-505` (3 números), `ui/app/dir_naming.gd:86-99` (`_numbers`/`_newer`)
- **Arreglo:** Que el CLI devuelva `list-remote` ya ordenado con `compareTags`, que `GmParse.version_sort_key` soporte 4 números, que `DirNaming` reutilice `GmParse.version_numbers()`, y agregar `testdata/tags.txt` probado por Go y por la GUI.

#### 19. [Medio] `writeFileAtomic` hardcodea `.project.godot.*` y falta en 3 escrituras
- **Dónde:** `internal/manager/plugins.go:657-681`, `presets.go`, `versions.go:114` (`default`), `commands.go:354` (`.godot-version`)
- **Arreglo:** Mover `writeFileAtomic` a `util.go`, usar patrón `"." + filepath.Base(path) + ".*"` y aplicarlo a `presets.go`, `default` y `.godot-version`.

#### 20. [Medio] `listPlugins` lee y parsea `plugins.json`/`plugins.lock` 4 veces + traga errores + duplica `readPluginsFile`
- **Dónde:** `internal/manager/plugins.go:120-218, 255-288`, `plugins_manage.go:364-398`, `presets.go:55-71, 103-115`
- **Arreglo:** Hacer que `readManifest` delegue en `readPluginsFile` propagando el error; cargar `manifest` y `lock` una sola vez en `listPlugins` pasándolos a `managedFolders`/`installedAssets`/`pendingPlugins`; emitir `out.warn` en `listPlugins` y `listPresets` ante archivos rotos.

#### 49. [Bajo] Helpers duplicados menores en Go y GUI
- **Go:** `paths.go:89-105` vs `upgrade.go:186-200` (`godotDataDir()`); `newproject.go:172-174` vs `plugins.go:537` (`quoteCfg`); `commands.go:479-487` vs `733-742` (`appBinary`); 3 copias de setup de `GODOT_DIR` en `*_test.go`.
- **GUI:** `_add_tag()` duplicado en `project_row.gd`, `remote_row.gd`, `version_row.gd` (mover a `SelectableRow`); `SettingsScreen._clean_dir()` vs `ProjectEntry.normalize()`; colores de estado hardcodeados en 6 archivos (mover a `ui/theme/build_theme.gd`); envelope JSON repetido 12 veces en `ui/cli/gm_parse.gd`.

---

### Categoría E: Código muerto y compatibilidad obsoleta

#### 7. [Medio] Compatibilidad rota con CLIs viejos dispersa en la GUI
- **Dónde:** `ui/cli/gm_parse.gd:9, 68-78, 133, 143, 216-217`, `app/remote_filter.gd:80`, `app/install_options.gd:35`, `cli/gm_commands.gd` (comentarios `2.x+`), `screens/settings_screen.gd:244`, `dialogs/project_plugins.gd:466-467` (string-match frágil de `"subcomando desconocido"`), `panels/job_panel.gd:86`, `tests/test_add_build_dialog.gd:145-150`
- **Arreglo:** Exigir misma versión `mayor.menor` entre GUI y CLI en `parse_cli_version`, y borrar todas las ramas de compatibilidad y sus tests obsoletos.

#### 15. [Medio] Segundo `PKGBUILD` en la raíz clavado en `2.3.1`
- **Dónde:** `PKGBUILD` (raíz) vs `packaging/arch/PKGBUILD`
- **Arreglo:** Agregar `pkgver()` dinámico con `git describe --tags` o eliminar el `PKGBUILD` de la raíz y su sección del README.

#### 16. [Medio] Código muerto, solo-tests y compilación de regex en hot paths
| Símbolo / Ítem | Ubicación | Acción |
|---|---|---|
| `firstNonEmpty` | `internal/manager/newproject.go:145` | Reemplazar por `cmp.Or` y borrar |
| `os.Remove` muertos en dir recién creado | `internal/manager/commands.go:516, 534` | Borrar |
| `regexp.MustCompile` dentro de `isNewerVersion` | `internal/manager/selfupdate.go:195` | Subir a `var` de paquete |
| `CliJob.queued_msec` (0 lecturas) | `ui/cli/cli_job.gd:38, 51` | Borrar |
| `ProjectPlugin.script_path` (0 lecturas) | `ui/cli/project_plugin.gd:12`, `gm_parse.gd:124` | Borrar |
| `StoreAsset.store_url` (copiado a `page_url`, 0 lecturas en prod) | `ui/cli/store_asset.gd:13`, `gm_parse.gd:214-215` | Parsear directo a `page_url` y borrar |
| `GmCli.is_busy()` (0 usos) | `ui/cli/gm_cli.gd:107` | Borrar |
| `AppSettings.duplicate_settings()` (solo tests) | `ui/app/app_settings.gd:77` | Borrar con su test |
| `GmCommands.preset_remove()` (sin botón en GUI) | `ui/cli/gm_commands.gd:199` | Borrar o cablear UI |
| `InstalledVersion.has_templates()` (solo tests; evadió regex) | `ui/cli/installed_version.gd:18-19` | Borrar (actualizar test) |
| `RemoteVersion.version_numbers()` (solo tests; evadió regex) | `ui/cli/remote_version.gd:35-36` | Borrar (actualizar test) |
| Comentario de `add_project` arriba de `create_project` | `ui/screens/projects_screen.gd:346` | Mover a `add_project` |
| `Sources.details_url` (0 usos en todo el repo) | `pluginkit/sources.gd:65-68` | Borrar |
| `Lockfile.owner_of_folder` (0 usos en todo el repo) | `pluginkit/lockfile.gd:76-81` | Borrar |
| `RegEx.create_from_string` en bucles/hot paths | `pluginkit/sources.gd:188-190`, `versions.gd:29-31` | Cachear en `static var` |

---

### Categoría F: Sobre-ingeniería y complejidad innecesaria

#### 46. [Medio] God file `commands.go` (979 L) + `map[string]any` sin tipos + UI imperativa en diálogos de plugins
- **Dónde:** `internal/manager/commands.go`, `upgrade.go:156-159`, `ui/dialogs/project_plugins.gd:326-455`, `ui/dialogs/add_plugin_dialog.gd:156-306`
- **Problema:**
  1. `commands.go` concentra 979 líneas de responsabilidades distintas y devuelve `map[string]any` que `cmdUpgrade` castea sin chequeo (`res["version"].(string)`).
  2. `ProjectPlugins` (468 L) y `AddPluginDialog` (310 L) construyen árboles de nodos complejos por código y luego usan `find_child("Enabled", true, false)` y `get_meta(&"locked")` en vez de escenas `.tscn` tipadas como `rows/*.tscn`.
- **Arreglo:** Dividir `commands.go` en `commands.go` (dispatch/tabla/list/set/which), `install.go` (`cmdInstall`/`installEditor`/`setupBinary`/`cmdSymbols`/`cmdAdd`/`cmdRemove`) y `run.go` (`cmdRun`/`cmdLaunch`); devolver un struct tipado desde `installVersion()`. Extraer `plugin_row.tscn/.gd` y `store_asset_card.tscn/.gd` en `ui/rows/`.

#### 50. [Bajo] Abstracciones innecesarias y ceremonial
- **Dónde:** `internal/manager/output.go:34` (`output.mu` solo bloqueado en `line()`, CLI mono-goroutine); `upgrade.go:32, 49-52` (hack `"X"` + `strings.Replace` en `newerInSeries` -> llamar `editorAssets(r.TagName, mono)` directo); `ui/dialogs/install_dialog.gd:54-55` (`title_for` pass-through a `InstallForm.title_for`); campos DTO solo-escritura en `ui/cli/*.gd` (`PathStatus.dir`, `UpdateInfo.dir`, `PruneReport.removed`, `VersionUpdate.url`, `PluginPreset.path`, `PluginUpdate.{source,version,pinned}`, `GmCli.availability_message`).

---

### Categoría G: Cobertura de tests, constraints y CI/CD

#### 37. [Alto] `tools/constraints.go`: regex errónea en pluginkit, `pluginkit/` excluido de deadcode y pánico potencial en `goCoverage`
- **Dónde:** `tools/constraints.go:88-127, 147, 189-190`
- **Problema:**
  1. `:147` busca `\b(?:eq|ok)\(` pero `pluginkit/tests/run_tests.gd` usa `check(`, no `ok(` — las 24 aserciones `check(...)` quedan sin proteger.
  2. `unusedGD()` no escanea `pluginkit/*.gd`.
  3. `goCoverage()` ignora errores y puede hacer panic `index out of range` si `go tool cover` devuelve vacío; usa un archivo temporal fijo en `/tmp`; `-ratchet` ignora errores de `os.WriteFile`.
- **Arreglo:** Corregido y endurecido en la actualización de `tools/constraints.go` y `tools/constraints.json` junto con esta auditoría.

#### 47. [Medio] Brechas críticas de tests, higiene del repo y `release.yml`
- **Dónde:**
  1. **Go 0 % de cobertura:** crear `zip_test.go`, `download_test.go`, `versions_test.go`, `pathenv_unix_test.go` y ampliar `templates_test.go`.
  2. **`ui/tests/test_i18n.gd`:** solo comprueba 3 de 438 cadenas de `en.po`. Agregar un test que parsee `en.po` verificando `msgstr` no vacíos, placeholders (`%s`/`%d`) iguales a `msgid` y cobertura de literales `tr("...")` en `ui/`.
  3. **`pluginkit/tests/run_tests.gd`:** copiar el `Logger` de `SCRIPT ERROR` desde `ui/tests/run_tests.gd` y agregar tests de `cli.gd` y `http.gd`.
  4. **Higiene git:** eliminar el artefacto `ui/.godot_agent/playtests/finding_000038943714_90099eff.png` de git, agregar `.godot_agent/` a `ui/.gitignore`, y desanclar `/src/`, `/pkg/` + agregar `/packaging/arch/*.tar.gz` en `.gitignore`.
  5. **`.github/workflows/release.yml:114-133`:** hace commit, tag y push a `main` antes de `gh release create`; si falla el release, re-ejecutar choca con el tag existente.

#### 54. [Bajo] `Makefile`, `ci.yml` y scripts de release
- **Dónde:** `Makefile:22-23, 28, 39`, `.github/workflows/ci.yml:45, 48`, `.github/scripts/changelog.py:26-36`, `.github/scripts/next-version.sh:14, 19`
- **Arreglo:** Evitar duplicar versiones fijadas de `deadcode`/`gitleaks` entre `Makefile` y `ci.yml`; incluir `tools/winres.go` en `gofmt -l`; usar `with open(...)`, UTC y validación de `sys.argv` en `changelog.py`; aceptar guiones en prereleases en `next-version.sh`.

#### 55. [Bajo] Higiene de tests existentes
- **Dónde:** `ui/tests/test_case.gd:39-43` (`assert_ne(3, 3.0)` devuelve `true` aunque `assert_eq(3, 3.0)` también es `true`); `ui/tests/test_cli_contract.gd:94` (`print` de debug olvidado); `internal/manager/plugins_test.go:212-213, 274-276`, `presets_test.go:93-95`, `upgrade_test.go:116-117`, `pathenv_windows_test.go:14` (usar `capture()`, `t.Chdir`, restaurar `assumeYes`, sufijar clave de registro con `os.Getpid()`).

---

## 5. Plan de ejecución ordenado para el agente

Un commit por paso. Correr `make check-task` y `go run tools/constraints.go -ratchet` al final de cada paso.

### Fase 1 — Seguridad e integridad de datos (prioridad máxima)
1. **#21 + #23 + #24** (seguridad Go): path traversal en `removePlugin`, symlink zip slip en `zip.go` (+ `zip_test.go`), validación `validName` en `cmdTemplates`.
2. **#25 + #19** (temporales y escritura atómica Go): arreglar `cleanStaleTemps`, mover `writeFileAtomic` a `util.go` con patrón dinámico y aplicarlo a `presets.go`, `default`, `.godot-version`.
3. **#10 + #11** (descargas y checksums Go): unificar `downloadVerified`/`downloadAsset`, fallar sin checksum salvo `--no-verify` (+ `download_test.go`).
4. **#26 + #27 + #28 + #40** (integridad de `pluginkit/`): `manifest_error`/`lock_error` en `kit.gd`, `_write` atómico en `lockfile.gd`, ordenar `store_releases()`, arreglar `installer.gd` (Windows `\`, `safe_path(".")`, archivos raíz, `prune_dirs`).
5. **#1 + #2 + #41 + #42** (cancelación y robustez de `pluginkit/`): `--parent-pid` + `Pdeathsig` + escritura `.tmp` en `installer.apply`, SemVer en `versions.gd`, arreglos de `http.gd`/`sources.gd`/`kit.gd`.

### Fase 2 — Máquinas de estado implícitas y carreras asíncronas
6. **#22** (`ProjectPlugins`): capturar `path`, contador `_busy_count`, guardas de entrada + tests de cambio de proyecto en vuelo.
7. **#33 + #34 + #8** (`ProjectsScreen` y `RemoteScreen`): arreglar doble `wait_to_finish()`, `enum LoadState` en `RemoteScreen`, pasar contexto por `bind` + `enum OpenAfter` en `ask_missing`.
8. **#38 + #39 + #48** (carreras y ciclo de vida GUI): serialización en los 6 componentes, `is_instance_valid(self)` tras `await`, cola de confirmaciones en `JobPanel`.
9. **#29 + #30 + #31 + #32 + #43 + #44** (estado y rollback Go): resetear globales en `Main()`, staging+swap en `cmdAdd --force`, extracción a `tmp` en `cmdSymbols`/`installTemplateSymbols`/`installEditor`, rollback en `removeManaged`, `localBin()` con error, `kitRun.call`/`selfupdate.go`.

### Fase 3 — Rendimiento, ciclo de vida e i18n
10. **#3 + #13 + #36**: filtrar `versions_changed`, refrescar `InstalledScreen` oculto, `_exit_tree()` en `main.gd` y `gm_cli.gd`.
11. **#4 + #35 + #47 (i18n)**: códigos en vez de castellano en JSON del CLI, traducir las 3 cadenas faltantes y automatizar validación completa de `en.po` en `test_i18n.gd`.
12. **#45 + #18 + #52**: evitar doble `selected` en `SelectableRow`, lazy render en `OutputPanel`, `PackedStringArray` en `CliJob`, no recrear filas en filtro de `ProjectsScreen`, no cachear `null` en `ThumbnailLoader`.

### Fase 4 — Eliminación de duplicación, código muerto y god files
13. **#16 + #47 (git)**: borrar todo el código muerto en Go, GUI y `pluginkit/`, limpiar PNG de playtest y `.gitignore`.
14. **#9 + #20 + #14**: `findUp`, cargar `manifest`/`lock` una vez en `listPlugins` avisando si están rotos, arreglar `projectGodot`/`cmdNew` con builds custom.
15. **#5 + #6 + #46 (Go)**: tabla única de comandos, `parseFlags` único, dividir `commands.go` en `commands.go`/`install.go`/`run.go` y tipar `installVersion()`.
16. **#7 + #12 + #17 + #46 (GUI)**: exigir misma versión menor del CLI y borrar compatibilidad vieja, helper compartido de carga de listas, tabla compartida `testdata/tags.txt`, extraer `plugin_row.tscn` y `store_asset_card.tscn`.

### Fase 5 — Pulido, CI y cobertura
17. **#15 + #49 + #50 + #51 + #53 + #54 + #55**: `PKGBUILD`, helpers menores, sobre-ingeniería menor, edge cases de `cli.gd`/`zip.go`/plataforma, `Makefile`/`ci.yml`/`release.yml`, higiene de tests y subida de cobertura Go.

---

## 6. Reducción estimada de código

- **Código borrado / consolidado:** ~**650–800 líneas netas** menos (~180 en parsers/listas de comandos Go, ~80 en descargas/búsquedas/helpers Go, ~180 en compatibilidad con CLIs viejos y tests obsoletos, ~140 en carga de listas/foco/tags/parseo repetido en GUI, ~70 en código muerto y campos DTO sin uso).
- **Dependencias:** 0 dependencias externas (se mantiene `go.mod` limpio).
