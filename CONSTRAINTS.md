# Constraints

La vara de calidad de godot-manager. Salen de la auditoría de [`docs/AUDIT.md`](docs/AUDIT.md):
cada regla nombra el hallazgo que evita. Valen para personas y para agentes.

**Nunca se baja la vara para que un cambio pase.** Si una regla está mal, se cambia en un commit
aparte que diga por qué, y no en el mismo commit que la necesitaba.

## Cómo se corre

| Cuándo | Comando | Cuánto tarda | Qué corre |
|---|---|---|---|
| Mientras se edita | `make check-fast` | ~2 s (con caché) | `gofmt`, `go vet`, staticcheck |
| Al terminar una tarea, antes de commitear | `make check-task` | ~20 s | lo anterior + `go run tools/constraints.go` (incluye `go test` con cobertura) + deadcode + tests de la GUI y de pluginkit + gitleaks de los commits sin pushear |
| En la revisión y en CI | `make check-full` | ~45 s | lo anterior + gitleaks de toda la historia |

CI (`.github/workflows/ci.yml`, job **Constraints**) corre lo mismo que `check-full`, menos los
tests de la GUI, que ya corren en el job **GUI**. Si un chequeo falla, el cambio no entra.

Las herramientas tienen la versión fijada y se bajan con `go run`, sin tocar `go.mod` (el repo
sigue sin dependencias): staticcheck `v0.8.2`, deadcode `v0.53.0`, gitleaks `v8.28.0`.

## Piso: siempre

| Regla | Por qué | Cómo se chequea |
|---|---|---|
| `go vet ./...` y staticcheck sin avisos | staticcheck encontró `warn()` sin uso, que nadie había visto | `make check-fast` |
| `gofmt -l cmd internal pluginkit/*.go` vacío | diffs limpios | `make check-fast` |
| Los tres runners de tests pasan: `go test ./...`, `ui/tests/run_tests.gd`, `pluginkit/tests/run_tests.gd` | es lo único que dice que algo anda | `make check-task` |
| Ningún secreto en los commits (gitleaks siempre con `--redact`) | el CLI maneja `GITHUB_TOKEN` y Ajustes lo guarda | `make check-task` (lo nuevo), `make check-full` (todo) |
| Ninguna función de Go sin uso (deadcode, sin contar los tests) | hallazgo 16 | `make check-task` |
| Ninguna función de GDScript de `ui/` sin uso fuera de los tests, salvo las de Excepciones | hallazgo 16 | `go run tools/constraints.go` |
| Todo cambio visible tiene su línea en **Unreleased** de `CHANGELOG.md`, en inglés | el workflow de release publica esa sección como notas | revisión |
| Todo texto nuevo de la GUI va con `tr()` y con su entrada en `ui/i18n/en.po` (ver `ui/CLAUDE.md`) | la GUI es bilingüe | `test_i18n.gd` + revisión |

## Números que no pueden empeorar

Están en [`tools/constraints.json`](tools/constraints.json) y los chequea
`go run tools/constraints.go`. **max** no puede subir; **min** no puede bajar. Cuando un arreglo
los mejora, `go run tools/constraints.go -ratchet` guarda el valor nuevo: el número solo se
mueve hacia mejor.

| Número | Hoy | Meta | Por qué |
|---|---|---|---|
| `go_cmd_name_comparisons`: `cmd == "…"` en el código de Go | 21 (máx.) | 0 | La lista de comandos está copiada en 8 lugares y ya está despareja (hallazgo 5). Va en una tabla. |
| `go_handrolled_flag_loops`: bucles sobre `args` que parsean opciones a mano | 11 (máx.) | 2 (el parser común y `Main`) | Nueve parsers con reglas distintas (hallazgo 6). |
| `go_walkup_loops`: bucles "subir a la carpeta de arriba" | 3 (máx.) | 1 | Tres copias de lo mismo (hallazgo 9). |
| `gd_old_cli_compat_markers`: "(2.x+)", "CLI anterior", "C.7" en la GUI | 23 (máx.) | 0 | La compatibilidad con CLIs viejos no funciona (hallazgo 7). |
| `gd_versions_changed_emits`: lugares que emiten `versions_changed` | 1 (máx.) | 1 | Un solo lugar decide cuándo cambiaron las versiones (hallazgo 3). |
| `skipped_tests`: `t.Skip(` en Go + `skip(` en los tests de la GUI | 20 (máx.) | 20 | Un test salteado no prueba nada. Los de hoy se saltean solo sin `GM_BIN` o sin `sh`. |
| `go_tests`: funciones `Test…` | 40 (mín.) | sube | Borrar un test exige otro que cubra lo mismo. |
| `gui_tests`: funciones `test_…` | 230 (mín.) | sube | Igual. |
| `pluginkit_checks_calls`: llamadas `eq(`/`ok(` en los tests de pluginkit | 84 (mín.) | sube | Igual. |
| `go_coverage_percent`: cobertura de `internal/` | 41,7 % (mín.) | sube | Medido hoy y fijado como piso. Se sube con los tests de los hallazgos 1, 5, 6, 10 y 11. |

## Reglas de diseño

Lo que la auditoría encontró y no se puede chequear con un número. Se revisan en cada cambio
(persona o agente) y, donde dice, con un test.

1. **Un comando del CLI se declara en un solo lugar** (hallazgo 5). Nombre, función, si emite
   eventos, si acepta `--json`/`--dir`/`--yes` después del nombre, sus opciones para completion y
   su línea de `help` van en la tabla de comandos. No se agregan listas nuevas de nombres de
   comandos. *Chequeo:* `go_cmd_name_comparisons`, y un test que recorre la tabla contra `usage` y
   completion.
2. **Un solo parser de opciones** (hallazgo 6). Ningún `cmd*` recorre `args` a mano. Toda opción
   con valor acepta `--k v` y `--k=v`. *Chequeo:* `go_handrolled_flag_loops`.
3. **No se duplica un helper** (hallazgos 9, 10, 17). Antes de escribir una función, buscá si ya
   existe (`grep -rn`) en Go, en `ui/` y en `pluginkit/`. Hoy hay una de cada: subir carpetas
   (`findUp`), bajar con checksum (`downloadVerified`), escribir sin dejar archivos a medias
   (`writeFileAtomic`). El orden de versiones de Godot está en Go (`compareTags`) y en la GUI
   (`GmParse.is_newer`); los dos se prueban contra la misma tabla de casos. *Chequeo:*
   `go_walkup_loops` y revisión.
4. **El estado de un flujo viaja con el flujo, no en campos de la pantalla** (hallazgo 8). Si una
   acción espera una respuesta y después hace otra cosa (preguntar → cambiar → abrir), el
   contexto va en variables locales o en un `bind`, no en `_campos` de la pantalla que otra
   llamada puede pisar. Si un flujo tiene más de dos estados, se escriben como `enum`, no como
   `int` con valores mágicos ni como varias banderas `bool`. No se saca información de un comando
   por la posición de sus argumentos (`args[2]`). *Chequeo:* revisión, y un test con dos flujos
   seguidos.
5. **La GUI exige su misma versión del CLI y no tiene caminos para CLIs viejos** (hallazgo 7).
   Un campo nuevo del CLI se usa directo, sin valor por defecto "por si es un CLI anterior".
   *Chequeo:* `gd_old_cli_compat_markers`.
6. **`versions_changed` se emite solo cuando cambian las versiones instaladas o la default**
   (`install`, `remove`, `add`, `set`, `upgrade`, `prune`, `templates`, `symbols`), y la pantalla
   que la escucha refresca solo lo que cambió. Nada lanza un proceso por proyecto en respuesta a
   un clic (hallazgo 3). *Chequeo:* `gd_versions_changed_emits` y el test de `test_gm_cli.gd`.
7. **Un proceso hijo muere con su padre** (hallazgo 1). Todo `exec.Command` que hace trabajo (no
   `run --detach`, que se lanza aparte a propósito) tiene que terminar si se cancela el CLI.
   Cancelar en la GUI corta el trabajo de verdad. *Chequeo:* test con un hijo falso.
8. **Nada queda a medio escribir en un archivo del usuario** (hallazgos 1 y 19). `project.godot`,
   `plugins.json`, `plugins.lock`, los presets y los archivos de un plugin se escriben en un
   temporal y se renombran. *Chequeo:* revisión; `writeFileAtomic` es el camino en Go.
9. **Nada que se baja se ejecuta sin verificar su checksum** (hallazgo 11). Si no hay checksum,
   el comando falla; seguir sin verificar exige una opción explícita que la GUI no pasa.
   *Chequeo:* test con un servidor falso sin checksum.
10. **Lo que el CLI le pasa a la GUI para armar una frase es un código, no un texto en
    castellano** (hallazgo 4). Campos como `managed` o `reason` llevan un valor fijo
    (`"package_manager"`) que la GUI traduce con `tr()`. El texto en castellano queda para la
    salida de texto del CLI. *Chequeo:* revisión y test del parser con locale `en`.
11. **Un error no se traga** (hallazgo 20). Si leer `plugins.json`, `plugins.lock` o un `.cfg`
    falla, se avisa (`out.warn`, o el error a la GUI); no se sigue como si estuviera vacío.
12. **Lógica nueva con riesgo trae un test que falla si se rompe:** parsers, comparaciones de
    versiones, todo lo que borra o escribe archivos del usuario, checksums y descargas, y cada
    flujo con más de un paso en la GUI. Un arreglo de un bug trae el test que lo reproduce.
13. **No se agregan dependencias a `go.mod`**, ni librerías a `ui/` o `pluginkit/`, para lo que
    la librería estándar o el motor ya hacen. Las herramientas de chequeo van por `go run` con
    versión fija.

## Solo se mide (no bloquea)

| Qué | Hoy | Para qué |
|---|---|---|
| Funciones de Go con 0 % de cobertura en caminos con riesgo: `Main`, `dispatch`, `installEditor`, `setupBinary`, `downloadVerified`, `cmdRemove`, `removeManaged`, `applyPreset` | 0 % | Se cubren con los tests de los hallazgos 1, 5, 10 y 11; después pasan a la tabla de números. Ver con `go test -coverprofile=c.out ./internal/... && go tool cover -func=c.out`. |
| Tiempo de los tests de la GUI | 5,7 s | Si pasa de 30 s, `check-task` deja de ser rápido. |
| Tiempo de `make check-task` | ~16 s | Tiene que quedar por debajo de 90 s. |

## Excepciones

Cada excepción tiene dueño y vence. Al vencer, se arregla o se renueva con un motivo nuevo en el
mismo commit.

| Qué | Regla | Motivo | Dueño | Vence |
|---|---|---|---|---|
| `GmCli.is_busy`, `AppSettings.duplicate_settings`, `GmCommands.preset_remove` sin uso (en `allow_unused_gd`) | Piso: sin código muerto | Hallazgo 16, pendiente de borrar | mantenedor (dannroda) | 2027-01-31 |
| `CliEvent.is_final`, `ListState.action_labels`, `ListState.first_action`, `ProjectsScreen.is_resolving`, usadas solo por tests (en `allow_unused_gd`) | Piso: sin código muerto | Los tests las usan para leer el estado sin tocar nodos internos | mantenedor (dannroda) | 2027-06-01 (revisar si siguen haciendo falta) |
| `tools/packaging.go` fuera de `gofmt` | Piso: gofmt | `gofmt` reescribe mal la lista de su comentario de uso | mantenedor (dannroda) | 2027-01-31 (rehacer el comentario) |
| `ui/addons/` fuera de gitleaks (`.gitleaks.toml`) | Piso: secretos | Addons de terceros; sus constantes `KEY_*` son falsos positivos | mantenedor (dannroda) | 2027-06-01 |
| Los números de `max` por encima de su meta | Números | Son la deuda de `docs/AUDIT.md`; bajan con cada arreglo y `-ratchet` | mantenedor (dannroda) | 2027-03-31 |

## Para quien cambia el código (y para agentes)

Esto cuenta como bajar la vara, y no se hace sin una excepción en la tabla de arriba:

- subir un `max` o bajar un `min` de `tools/constraints.json` a mano;
- agregar `t.Skip`, `skip(`, `//lint:ignore`, `//nolint` o una entrada a `allow_unused_gd`;
- borrar un test o un `assert` sin otro que cubra lo mismo;
- sacar un chequeo de `Makefile` o de `ci.yml`, o agregar `continue-on-error`;
- dejar un `TODO`, una función vacía o un `pass` en lugar de terminar el trabajo;
- agregar una ruta a la allowlist de `.gitleaks.toml`.
