# Auditoría de godot-manager (2026-12-01)

Documento para que un agente (o una persona) corrija todo lo que se encontró. Cada hallazgo
trae dónde está, qué pasa, cómo arreglarlo con el cambio más chico, y cómo comprobar que quedó
bien. Las reglas para que no vuelva a pasar están en [`CONSTRAINTS.md`](../CONSTRAINTS.md).

## Qué hace este repo

`godot-manager` instala versiones oficiales de Godot (editor, .NET, export templates, símbolos de
debug) y elige cuál usar en cada proyecto con un archivo `.godot-version`. Tiene tres partes: el
CLI en Go (`cmd/`, `internal/manager/`), una GUI hecha en Godot (`ui/`) que solo habla con el CLI
por `--json`, y `pluginkit/`, una librería en GDScript que instala plugins y que el CLI corre con
un Godot sin ventana.

**Carga que se asumió:** una persona en su computadora. Un proceso a la vez, salvo la GUI, que
lanza varios procesos del CLI en paralelo. Una lista de proyectos de hasta unos cientos (ahora
que la carpeta de proyectos se escanea sola, una lista de 100+ es esperable).

## Estado de salud

| | |
|---|---|
| Tamaño | ~8.200 líneas de Go, ~85 scripts de GDScript en `ui/`, ~1.400 en `pluginkit/` |
| `go vet ./...` | limpio |
| `go test ./...` | pasa; cobertura 41,7 % |
| Tests de la GUI | 229 pasan, 1 salteado (necesita `GM_TEST_SELFCHECK=1`) |
| Tests de pluginkit | 105 checks, 0 fallas |
| CI | Linux, Windows y macOS para el CLI; GUI y pluginkit en Linux; install real en macOS |

**Lo que funciona en Go, con 0 % de cobertura:** `Main`, `dispatch`, `cmdInstall`,
`installEditor`, `setupBinary`, `downloadVerified`, `cmdRemove`, `cmdSymbols`,
`removeManaged`, `applyPreset` y todos los `cmdPlugins*`. Una parte se prueba de punta a punta
desde los tests de la GUI (`GM_BIN`) y en el job de macOS. Pero `setupBinary` en Linux y Windows,
y el chequeo de un checksum que no coincide, no los prueba nada.

**Veredicto:** el código está ordenado y comentado, y los tests pasan. No hay agujeros graves.
Lo que más importa: cancelar una operación de plugins no la corta (1), un error de orden de
versiones elige el plugin equivocado (2), y cada cambio dispara un `which` por proyecto (3).
Después viene la deuda que hace caro agregar cosas: la lista de comandos copiada en 8 lugares (5),
un parser de opciones distinto en cada comando (6) y una compatibilidad con CLIs viejos que no
funciona (7).

## Cómo usar este documento

1. Arreglá de a un hallazgo por commit, en el orden de la sección [Plan](#plan-de-trabajo).
   Mensaje de commit en castellano, como los del repo.
2. Antes de tocar una función, buscá todos sus usos (`grep -rn nombre internal ui pluginkit`)
   y arreglá la causa una sola vez, en el código compartido.
3. Cada hallazgo de código trae **Cómo verificar**. Si dice "test", el test tiene que fallar
   antes del arreglo y pasar después.
4. Después de cada commit, corré `make check-task` (vet, staticcheck, todos los tests, código
   muerto y los números de `tools/constraints.json`). Si un arreglo mejora un número, guardalo
   con `go run tools/constraints.go -ratchet` en el mismo commit, y si borra algo de
   `allow_unused_gd`, sacalo de ahí y de la tabla de Excepciones de `CONSTRAINTS.md`.
5. Todo cambio visible va en **Unreleased** de `CHANGELOG.md`, en inglés. Los textos nuevos de la
   GUI van con `tr()` y con su entrada en `ui/i18n/en.po` (ver `ui/CLAUDE.md`).
6. No agregues capas, frameworks ni dependencias para arreglar esto. Ningún arreglo de esta
   lista los necesita.

---

## Hay que arreglar

### 1. Cancelar una operación de plugins no la corta

**Dónde:** `internal/manager/pluginkit.go:123` (`kitRun.call`), `ui/cli/cli_job.gd` (`_cancel`),
`ui/screens/projects_screen.gd:350` (`create_project`), `pluginkit/installer.gd:86` (`apply`).

- **Qué es:** las operaciones de plugins (`plugins add/install/update/pin/apply`, `new --preset`)
  las hace un Godot sin ventana que el CLI lanza como proceso hijo.
- **Problema:** **Cancelar** en la GUI mata solo a `godot-manager` (`OS.kill(pid)`). El Godot hijo
  sigue vivo, sin padre, y termina de escribir `addons/`, `plugins.json` y `plugins.lock` aunque la
  GUI diga "cancelado". Caso: Nuevo proyecto con un preset → Cancelar mientras dice "Bajando
  …" → al rato el plugin aparece instalado. Si en cambio el hijo muere a mitad de `apply`
  (los archivos se escriben de a uno, el lock al final), quedan archivos que el lock no conoce, y
  el próximo `plugins update` falla con "pisaría archivos (exists)" hasta que pasás `--force`.
- **Arreglo:**
  1. En Unix, que el hijo muera con el padre: en `kitRun.call`, poné
     `cmd.SysProcAttr = &syscall.SysProcAttr{Pdeathsig: syscall.SIGKILL}` en Linux (archivo con
     build tag `linux`, como `exec_unix.go`). En macOS no existe `Pdeathsig`: ahí, y como red de
     seguridad en todos lados, que `cli.gd` de pluginkit termine solo si su stdin se cierra
     (el CLI le pasa un pipe con `cmd.StdinPipe()` y nunca escribe; el Godot hijo hace polling de
     `OS.get_stdin_type()`/lectura no bloqueante entre pasos y sale si se cerró). Si eso es caro,
     alcanza con: el CLI le pasa `--parent-pid <pid>` y `cli.gd` revisa entre pasos
     `OS.is_process_running(parent)` y sale sin escribir el lock.
  2. En Windows, `exec_windows.go`: meté el hijo en un Job Object con
     `JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE` (así muere cuando muere el CLI). Si no querés tocar la
     API de Windows ahora, el chequeo de `--parent-pid` del paso 1 cubre los dos sistemas.
  3. En `installer.apply`, escribí cada archivo a `target + ".tmp"` y después renombrá todos;
     si algo falla, borrá los `.tmp`. Así un corte no deja la mitad de los archivos nuevos.
- **Si no se hace:** la GUI miente sobre lo que hizo, y un corte deja el proyecto en un estado que
  solo se arregla con `--force`.
- **Cómo verificar:** test de Go con un `kitGodot` falso (un script que duerme y escribe un
  archivo): matar al CLI y comprobar que el archivo no aparece. En pluginkit, un test de `apply`
  con un destino que no se puede escribir a mitad de camino: no queda ningún archivo nuevo.

### 2. Plugins: `1.0.0-beta.10` se ordena antes que `1.0.0-beta.9`

**Dónde:** `pluginkit/versions.gd:7` (`compare`), usado por `sources.gd` para ordenar releases y
por `pick`.

- **Qué es:** `compare` ordena las versiones de los plugins para elegir la más nueva que anda con
  el Godot del proyecto.
- **Problema:** el sufijo de pre-release se compara como texto: `"beta.10" < "beta.9"`.
  Comprobado: `compare("1.0.0-beta.10", "1.0.0-beta.9")` da `-1`. Con `--prerelease`, o cuando
  ninguna estable anda con el Godot del proyecto (`pick` cae a `usable[0]`), se instala una
  versión vieja creyendo que es la última, y `plugins outdated` ofrece "bajar" de versión.
- **Arreglo:** compará el sufijo por partes separadas por `.`, como SemVer: las partes que son
  números, como números; las de texto, como texto; un número va antes que un texto; con menos
  partes va antes. Son ~12 líneas en `_parts`/`compare`. No agregues una librería.
- **Si no se hace:** usuarios de plugins en beta reciben versiones viejas sin saberlo.
- **Cómo verificar:** en `pluginkit/tests/run_tests.gd`, junto a los de `Versions.compare`:
  `beta.10 > beta.9`, `rc.1 > beta.10`, `1.0.0-alpha < 1.0.0-alpha.1`.

### 3. Cada escritura lanza un `which` por proyecto

**Dónde:** `ui/cli/gm_cli.gd:198` (`_on_done` emite `versions_changed` para todo job `WRITE`),
`ui/screens/projects_screen.gd:105`, `ui/screens/installed_screen.gd:79`,
`ui/screens/remote_screen.gd:50`.

- **Qué es:** `versions_changed` avisa que lo instalado pudo cambiar. Proyectos responde pidiendo
  `godot-manager --dir <p> which` para **todos** los proyectos (4 a la vez).
- **Problema:** se emite después de **cualquier** escritura: activar o desactivar un plugin,
  `pin`, `path add`, `set-local` de un solo proyecto. Caso: con la carpeta de proyectos escaneando
  100 proyectos, cada interruptor de plugin lanza 100 procesos y la lista parpadea a "buscando…".
- **Arreglo:** que el job diga qué cambió, sin adivinar: en `GmCli.write`, emití
  `versions_changed` solo si el primer comando (después de `--json`/`--dir`) está en
  `["install", "remove", "add", "set", "upgrade", "prune", "templates", "symbols"]`. Para
  `set-local`, `change_version` ya sabe el proyecto: que pida `resolve_versions([path])` solo para
  ese. Los plugins no cambian versiones: no emiten nada.
- **Si no se hace:** con muchos proyectos la GUI se pone lenta y carga la máquina por un clic.
- **Cómo verificar:** test en `ui/tests/test_gm_cli.gd`: un `write` de `plugins enable` no emite
  `versions_changed`; uno de `install`, sí.

### 4. Textos del CLI en castellano dentro de la GUI en inglés

**Dónde:** `internal/manager/selfupdate.go:162` (`packageManager` devuelve
`"el gestor de paquetes"`), `pathenv.go` (campo `managed`), y en general todo `err.Error()` que la
GUI muestra tal cual.

- **Problema:** la GUI en inglés muestra en Ajustes → Terminal "Installed by el gestor de
  paquetes, which manages the PATH." (visto en una captura). Lo mismo pasa con `reason` de
  `self-update --check` y con cada mensaje de error del CLI.
- **Arreglo:** para los campos que la GUI arma en una frase, mandá un código y no un texto:
  `managed: "package_manager" | "scoop" | "homebrew" | ""`, y que la GUI lo traduzca con `tr()`.
  Mantené el texto en castellano solo en la salida de texto del CLI. Para los mensajes de error,
  la regla nueva es que la GUI elige el texto por `code` cuando lo conoce
  (`CliError.error_hint` ya hace algo parecido) y muestra el del CLI solo para códigos que no
  conoce.
- **Si no se hace:** un usuario en inglés ve frases mezcladas.
- **Cómo verificar:** test de `parse_path` con `managed: "package_manager"` y locale `en`: el texto
  final no tiene "gestor".

---

## Conviene arreglar

### 5. La lista de comandos está copiada en 8 lugares

**Dónde:** `internal/manager/commands.go:19` (`eventCommands`), `:45` (los que aceptan `--json`
después), `:77` (los que aceptan `--dir` después), `:94` (los que aceptan `--yes`), el `switch`
de `dispatch`, `usage()`; `completion.go:12` (`completionCommands`, `versionArgCommands`,
`completionOptions`); `plugins_manage.go:18` (`kitSubcommands`).

- **Problema:** agregar o cambiar un comando obliga a tocar todas estas listas, y ya están
  desparejas. Casos comprobados:
  - `godot-manager self-update --check --json` falla con "opcion desconocida '--json'", aunque
    es una lectura y las demás lecturas aceptan `--json` al final.
  - `symbols` emite eventos pero no acepta `--yes` (no está en la lista de `yesFlag`).
- **Arreglo:** una tabla, un solo lugar:
  ```go
  type command struct {
      run        func(args []string) (map[string]any, error)
      events     bool     // con --json, eventos por línea
      jsonAfter  bool     // acepta --json después del nombre
      dirAfter   bool
      yes        bool
      versionArg bool     // completa versiones instaladas
      options    []string // para completion
      usage      string   // su línea en `help`
  }
  var commands = map[string]command{ "install": {...}, ... }
  ```
  `Main`, `dispatch`, `usage` y `completion` leen de ahí. Borrá las 8 listas. Los comandos que hoy
  devuelven `error` solo (`list`, `which`…) se envuelven en una línea.
- **Cómo verificar:** un test recorre `commands` y comprueba que cada uno aparece en `usage` y en
  el script de bash; otro corre `self-update --check --json` contra un servidor falso.

### 6. Cada comando parsea sus opciones a su manera

**Dónde:** `cmdAdd` (`commands.go:455`), `cmdInstall` (`:618`), `cmdRemove` (`:778`),
`cmdTemplates` (`templates.go:271`), `cmdPrune` (`upgrade.go:231`), `cmdNew`
(`newproject.go:27`), `cmdPresetSave` (`presets.go:240`), `cmdSelfUpdate` (`selfupdate.go:59`) y
`parseKitFlags` (`plugins_manage.go:27`).

- **Problema:** nueve parsers a mano, con reglas distintas. `install --platforms linux` falla
  ("opcion desconocida '--platforms'") pero `new --version 4.5` y `plugins add --name x` aceptan
  el valor separado. Unos rechazan cualquier `-x` desconocido, otros solo `--x`. Cada uno es
  código para mantener y probar.
- **Arreglo:** generalizá `parseKitFlags` (ya acepta `--k v` y `--k=v`, booleanos y lista de
  permitidas) a `parseFlags(args, bools []string, values []string) (rest []string, set
  map[string]string, err error)` y usalo en los nueve. `--platforms` y `--debugsymbols=` pasan a
  ser opciones con valor. Mantené los mensajes de error actuales.
- **Cómo verificar:** `TestParseKitFlags` pasa a ser `TestParseFlags`, con un caso por forma
  (`--k v`, `--k=v`, falta el valor, desconocida). Probá `install 4.5 --platforms linux` y
  `--platforms=linux` con el mismo resultado.

### 7. La compatibilidad con CLIs viejos no funciona y cuesta código

**Dónde:** `ui/cli/gm_parse.gd:9` (`MIN_CLI_MAJOR := 2`) y los valores por defecto para "CLI
anterior" en `gm_parse.gd:68-78, 133, 143`, `app/remote_filter.gd:80`
(URL armada a mano), `app/install_options.gd:35` (tag adivinado), y los comentarios "(2.2+)",
"(2.4+)", "(2.5+)" de `cli/gm_commands.gd`.

- **Problema:** la GUI dice que anda con cualquier CLI 2.x y tiene caminos para campos que faltan.
  Pero llama a comandos que un 2.3 no tiene (`dirs` es 2.5, `presets` y `outdated` son 2.4): con
  un 2.3 en "Ruta fija", Ajustes y Versiones muestran errores de "comando desconocido" en vez de
  "actualizá godot-manager". Los dos se publican juntos en el mismo archivo y `self-update`
  reemplaza los dos, así que el caso solo existe si alguien elige a mano otro binario.
- **Arreglo:** pedí la misma versión menor que la GUI: guardá la versión de la GUI (la del CLI con
  el que se publicó, por ejemplo con un `const GUI_VERSION` que escribe el workflow de release, o
  `application/config/version` en `project.godot`) y en `parse_cli_version` exigí
  `mayor.menor` igual o mayor. El mensaje ya existe ("la UI necesita…"). Después borrá los
  valores por defecto de compatibilidad, la URL armada en `remote_filter.gd`, el tag adivinado en
  `install_options.gd`, los "(2.x+)" de los comentarios, y los tests que los fijan
  (`test_parse_list_old_cli_missing_fields`, `test_parse_remote_old_cli`,
  `test_unknown_fields_leave_everything_enabled`, `test_tag_without_c6_comes_from_name`).
- **Cómo verificar:** test de `parse_cli_version` con `2.3.0` → error `old_cli` con el mensaje
  de actualizar.

### 8. El flujo de "versión no instalada" guarda su estado en cinco campos sueltos

**Dónde:** `ui/screens/projects_screen.gd:40-46` (`_open_after`, `_missing_for`,
`_missing_installed`, `_missing_default`, `_missing_suggested`), `ask_missing` (`:292`),
`_on_missing_choice` (`:314`), `change_version` (`:270`).

- **Qué es:** cuando un proyecto pide una versión que no está, se pregunta qué hacer y, si se
  eligió otra, se abre el proyecto después. Es una máquina de estados (preguntando → cambiando
  versión → abriendo), pero escondida en campos de la pantalla y en un `then_open` que vale
  `-1/0/1`.
- **Problema:**
  - `change_version` saca la carpeta del proyecto con `args[2]`, o sea de la posición de un
    argumento dentro del comando (`:273`). Si cambia el orden en `GmCommands.set_local`, se rompe
    sin aviso.
  - Si una escritura de otro proyecto falla mientras tanto, el `else` borra `_open_after` y el
    proyecto que esperaba abrirse no se abre.
  - Dos `ask_missing` seguidos (doble clic en "Instalar…" de dos filas) pisan `_missing_for`, y la
    elección se aplica al proyecto equivocado.
- **Arreglo:** que el estado viaje con la llamada y no en la pantalla: `ask_missing` arma un
  `Dictionary` local `{entry, installed, default, suggested, then_open}` y lo pasa con `bind` a la
  señal del diálogo (`choice.connect(_on_missing_choice.bind(ctx), CONNECT_ONE_SHOT)`).
  `change_version(path, args, then_open)` recibe la carpeta y qué hacer después; no lee `args[2]`.
  `then_open` pasa a ser un enum (`NOTHING`, `EDIT`, `RUN`). Borrá los cinco campos.
- **Cómo verificar:** `test_missing_version.gd`: abrir el diálogo para A y después para B,
  elegir en el de A → se cambia A, no B.

### 9. Tres búsquedas "subiendo carpetas" iguales

**Dónde:** `internal/manager/versions.go:139` (`resolve`, busca `.godot-version`),
`upgrade.go:172` (`projectVersion`, busca `.godot-version`), `plugins.go:103` (`findProject`,
busca `project.godot`).

- **Problema:** el mismo bucle tres veces. `resolve` y `projectVersion` buscan el mismo archivo y
  pueden quedar distintos (uno ya lee el contenido con `TrimSpace`, el otro decide qué hacer).
- **Arreglo:** una función `findUp(dir, name string) (path string, ok bool)` en `util.go`, y las
  tres la usan. `projectVersion` queda en dos líneas.
- **Cómo verificar:** los tests existentes (`TestFindProject`, `TestPrune`, `TestProjectGodot`)
  siguen pasando.

### 10. Dos funciones de descarga con checksum casi iguales

**Dónde:** `internal/manager/download.go:24` (`downloadVerified`) y `selfupdate.go:313`
(`downloadAsset`).

- **Problema:** las dos abren el archivo, copian con hash y barra de progreso, cierran y comparan.
  Solo cambia de dónde sale la respuesta HTTP y el algoritmo. Un arreglo en una (por ejemplo,
  borrar el archivo si el checksum no coincide) no llega a la otra.
- **Arreglo:** `downloadVerified` recibe la respuesta ya pedida (o una función que la pide) y el
  algoritmo; `downloadAsset` pasa a ser `assetGet` + `downloadVerified`. Borrá el duplicado.
- **Cómo verificar:** un test nuevo con `httptest` que sirve un zip con un sha256 distinto al
  esperado → error `checksum`. Hoy ese camino de `downloadVerified` no lo prueba nada.

### 11. Se instala un Godot sin verificar si falta el checksum

**Dónde:** `internal/manager/download.go:51`.

- **Problema:** si el manifest oficial no se pudo leer y el asset no trae `digest`, la descarga
  sigue con un aviso y el binario se instala y se ejecuta sin verificar. `manifestChecksum`
  devuelve `""` ante cualquier error (también de red), así que un corte en ese pedido alcanza.
- **Arreglo:** que falle con `checksum` salvo que se pase una opción explícita
  (`--no-verify`), y que el mensaje diga por qué no hubo checksum. La GUI no pasa esa opción.
- **Cómo verificar:** test con un servidor falso sin manifest y sin digest → error `checksum`.

### 12. Las pantallas repiten cómo cargar una lista

**Dónde:** `ui/screens/installed_screen.gd:106` (`refresh`), `ui/screens/remote_screen.gd`
(`refresh`, `refresh_installed`, `_loaded`, `_loading_remote`, `_loading_installed`,
`_load_error`, `_busy`), `ui/dialogs/project_plugins.gd:90` (`load_plugins`, `busy`).

- **Problema:** cada una hace a mano lo mismo: no lanzar si ya hay un job, mostrar "Cargando…",
  esperar, parsear, guardar el error, mostrar el placeholder. Cada una lo hace con nombres y
  banderas distintas (`_loading` y `_load_error` en una, `_loaded` + dos jobs + un contador
  `_busy` en otra, un `busy` booleano en la tercera). Un arreglo (por ejemplo, el de
  [13](#13-la-barra-lateral-queda-vieja-después-de-instalar-desde-descargar)) hay que hacerlo
  tres veces.
- **Arreglo:** una función estática en `ui/cli/gm_cli.gd` (o un archivo `app/load_list.gd`):
  `static func load(args, parse: Callable, placeholder: ListState) -> GmResult` que hace los pasos
  comunes y devuelve el resultado. Las tres pantallas la llaman. No hagas una clase base de
  pantallas.
- **Cómo verificar:** los tests de las tres pantallas siguen pasando sin cambios.

### 13. La barra lateral queda vieja después de instalar desde Descargar

**Dónde:** `ui/screens/installed_screen.gd:79`.

- **Problema:** Versiones solo se refresca con `versions_changed` si está visible. La barra
  lateral (default y cantidad de actualizaciones) sale de esa pantalla. Caso: con 4.5.1
  instalada y un "1" de actualizaciones, instalar 4.5.2 desde Descargar → el "1" sigue hasta
  entrar a Versiones.
- **Arreglo:** refrescar siempre (`list` es local y rápido) y dejar `check_updates` como está, que
  ya no repite si no cambió lo instalado.
- **Cómo verificar:** test en `test_version_updates.gd`: con Versiones oculta, un
  `versions_changed` actualiza `summary_changed`.

### 14. Plugins de un proyecto fijado a un build propio

**Dónde:** `internal/manager/pluginkit.go:100` (`projectGodot`).

- **Problema:** si `.godot-version` dice `mi-build` (un build agregado con `add`), se le pasa
  `--godot mi-build` a pluginkit. `godot_number("mi-build")` es `""`, ninguna release entra en el
  rango y `plugins add` falla siempre con "no tiene una versión que ande con Godot mi-build".
- **Arreglo:** si la versión fijada no tiene número (`versionTag` vacío y sin `\d+\.\d+`), usar
  `config/features` de `project.godot`, que es lo que ya hace cuando no hay `.godot-version`.
- **Cómo verificar:** caso nuevo en `TestProjectGodot`: `.godot-version` = `mi-build` y
  features `4.5` → `"4.5"`.

### 15. Hay un segundo PKGBUILD con la versión vieja

**Dónde:** `PKGBUILD` en la raíz (`pkgver=2.3.1`), además de `packaging/arch/PKGBUILD` (que
genera `tools/packaging.go`).

- **Problema:** el de la raíz compila desde el checkout con `-X main.version=$pkgver`, así que un
  CLI 2.5.2 armado con él dice que es `2.3.1`. La GUI lo muestra así (en la barra lateral, ahora
  que muestra la versión), y [7](#7-la-compatibilidad-con-clis-viejos-no-funciona-y-cuesta-código)
  lo trataría como viejo.
- **Arreglo:** agregale `pkgver() { cd "$startdir"; git describe --tags | sed 's/^v//;s/-/./g'; }`
  y usá esa versión en el `-ldflags`. O borralo junto con su sección del README, si nadie lo usa.
- **Cómo verificar:** `makepkg -o && makepkg -e` en la raíz → `godot-manager version` dice la del
  último tag.

### 16. Código muerto y código que solo usan los tests

| Qué | Dónde | Qué hacer |
|---|---|---|
| ~~`warn()` (nadie la llama; todos usan `out.warn`)~~ | `internal/manager/util.go:15` | **hecho** (se borró al instalar staticcheck) |
| `firstNonEmpty` | `internal/manager/newproject.go:145` | reemplazar por `cmp.Or` (Go 1.22+) y borrar |
| `GmCli.is_busy()` (nadie la llama) | `ui/cli/gm_cli.gd:107` | borrar |
| `AppSettings.duplicate_settings()` (solo tests) | `ui/app/app_settings.gd:77` | borrar con su test |
| `GmCommands.preset_remove()` (la GUI no tiene botón para borrar presets) | `ui/cli/gm_commands.gd:199` | borrar con su caso en `test_commands`, o agregar el botón |
| `regexp.MustCompile` dentro de `isNewerVersion` (compila en cada llamada) | `internal/manager/selfupdate.go:195` | sacarlo a una `var` de paquete |
| Comentario de `add_project` arriba de `create_project` | `ui/screens/projects_screen.gd:346` | mover a `add_project` |

**Cómo verificar:** `grep -rn` del nombre en todo el repo da 0 usos después de borrar; los tests
pasan.

### 17. El orden de versiones de Godot está escrito dos veces

**Dónde:** `internal/manager/tags.go` (`parseTag`, `compareTags`, 4 números) y
`ui/cli/gm_parse.gd:472-505` (`version_numbers`, `version_sort_key`, `is_newer`, 3 números).

- **Problema:** las dos reglas tienen que dar lo mismo y no lo garantizan: la de Go entiende
  `3.2.3.1-rc2`, la de la GUI ignora el cuarto número. La GUI también reimplementa "la más nueva
  de la misma serie" (`missing_version_dialog.gd:77`) que el CLI ya calcula en `outdated`.
- **Arreglo chico:** que la GUI no ordene por su cuenta lo que el CLI ya devuelve ordenado
  (`list-remote` sale en orden de versión si el CLI lo ordena con `compareTags`), y que
  `version_sort_key` acepte 4 números como Go. Agregá una tabla de casos compartida:
  `testdata/tags.txt` con pares `a b resultado`, leída por un test de Go y por uno de la GUI.
- **Cómo verificar:** los dos tests leen el mismo archivo y pasan.

---

## Estaría bien

### 18. Proyectos rehace todas las filas en cada tecla

**Dónde:** `ui/screens/projects_screen.gd` (`_rebuild`).

- **Problema:** cada letra del filtro, cada `_select_path` y cada fin de escaneo borra y vuelve a
  crear todas las filas (escena, ícono, señales). Con 300 proyectos se nota al escribir.
- **Arreglo:** para el filtro, mostrar u ocultar las filas que ya existen (`row.visible =
  e in shown`) y reordenarlas con `move_child`; recrear solo cuando cambia `entries`.

### 19. `presets` se escriben sin la escritura atómica que ya existe

**Dónde:** `internal/manager/presets.go` (`writePluginsFile` usa `os.WriteFile`).

- **Arreglo:** usar `writeFileAtomic` (`plugins.go`), que ya existe para `project.godot`. Una
  línea.

### 20. Los errores de `plugins.json`/`plugins.lock` rotos se tragan

**Dónde:** `internal/manager/plugins_manage.go` (`readLock`, `readManifest` ignoran el error de
`json.Unmarshal`).

- **Problema:** con un `plugins.json` roto, `plugins` lista todo como "no instalado por
  plugins add" sin decir por qué. pluginkit sí avisa (`bad_manifest`), pero solo en las
  operaciones que pasan por él.
- **Arreglo:** que `listPlugins` agregue un aviso (`out.warn`) si alguno de los dos no se pudo
  leer.

---

## Plan de trabajo

Un commit por paso. Cada paso deja todo verde.

1. **16** (código muerto): calienta, achica, no cambia comportamiento.
2. **9** (`findUp`) y **10** (una sola descarga), con el test de checksum de **10**.
3. **11** (fallar sin checksum), sobre la descarga ya unificada.
4. **2** (orden de pre-releases en pluginkit) con sus tests.
5. **1** (cancelar plugins): primero `--parent-pid` en `cli.gd`, después la escritura en dos
   pasos de `installer.apply`.
6. **3** (`versions_changed` solo cuando cambian versiones) y **13** (barra lateral).
7. **5** (tabla de comandos) y después **6** (un parser de opciones), que se apoya en la tabla.
8. **4** (códigos en vez de textos para la GUI).
9. **7** (exigir la misma versión del CLI y borrar la compatibilidad).
10. **8** (flujo de versión no instalada sin campos sueltos) y **12** (cargar listas).
11. **14**, **15**, **17**, y los "Estaría bien" que sobren.

## Lo que se ahorra

Borrando lo de **5**, **6**, **7**, **9**, **10**, **12** y **16**: unas **-450 líneas**
(aproximado: ~150 de parsers y listas de comandos en Go, ~60 de descarga y búsquedas
duplicadas, ~150 de compatibilidad con CLIs viejos y sus tests, ~80 de carga repetida en la GUI,
~20 de código muerto). Dependencias: ninguna para sacar; el repo no tiene dependencias de Go
fuera de la librería estándar.

## Lo que no se revisó

- `.github/scripts/changelog.py`, `next-version.sh` y `tools/winres.go`: leídos por encima.
- `pluginkit/kit.gd`, `sources.gd` y `http.gd`: solo lo que toca a versiones e instalación; no se
  revisó el manejo de la API del Asset Store ni de GitHub línea por línea.
- Las escenas `.tscn` y el tema (`ui/theme/`): no se revisaron, salvo lo que tocan los scripts.
- Windows y macOS: no se corrieron. Lo de **1** en Windows y `pathenv_windows.go` se revisó
  solo leyendo.
- `ui/addons/` (godot_agent, scope_compass) y `compass/`: son herramientas del editor, fuera del
  alcance.
