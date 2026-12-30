---
name: mojo-shelf-publish
description: Publica tins (bibliotecas Mojo) en mojo-shelf con shelf publish y shelf release. Úsala cuando haya que crear shelf.toml, publicar o versionar un tin, liberar tins que se fijan entre sí o graduar uno al canal modular-community.
metadata:
  author: Tuxedo Team
---

# Publicar un tin en mojo-shelf

mojo-shelf (https://mojoshelf.org) es un registro comunitario de bibliotecas Mojo reutilizables llamadas **tins**. Publicar registra `(name, version, commit, url, description, tags, dependencies)`; a partir de ahí los consumidores instalan el tin como dependencia de código fuente de pixi fijada por el registro o como submódulo de git. Para consumir tins existe la skill hermana `mojo-shelf-consume`.

## Requisitos previos

1. La CLI `shelf`:

   ```sh
   pixi global install --channel https://mojoshelf.org/channel mojoshelf
   # expone los binarios shelf y pixi-shelf (pixi shelf <cmd>)
   ```

   **Limitación importante:** el paquete conda está construido solo para **osx-arm64**. En Linux o macOS x86-64 usa:

   ```sh
   cargo install --locked --git https://github.com/mojoshelf/mojoshelf mojoshelf
   ```

2. Un token de publicación en `SHELF_TOKEN`. Se obtiene en https://mojoshelf.org/authors (inicio de sesión con GitHub → "Generate publish token"). Nunca lo imprimas ni lo registres en logs; si falta, pide al usuario que lo exporte — no lo adivines.

3. El repositorio del tin debe tener un remoto público `origin` (las URL ssh se convierten a https automáticamente).

## shelf.toml

El manifiesto vive en la raíz del repositorio del tin:

```toml
name = "lightbug_http"          # requerido; solo [a-z0-9_-]
version = "0.2.0"               # requerido; semver, se incrementa en cada publish
description = "HTTP framework for Mojo"   # opcional
tags = ["http", "networking"]             # opcional, en minúsculas
tins = ["small_time"]          # opcional: tins de mojo-shelf de los que depende
```

El registro toma una instantánea de `description`, `tags` y dependencias de `shelf.toml` en cada publicación. Las dependencias deben estar ya registradas: publica **de abajo hacia arriba** (primero las dependencias) y verifica con `shelf info <dep>`.

## Publicar

Desde la raíz del repositorio del tin:

```sh
shelf publish
```

La CLI toma el commit actual de `HEAD` y se niega a publicar si:

- el árbol de trabajo está sucio → haz commit o stash primero
- `HEAD` no está en ninguna rama remota → haz push primero
- la versión ya existe → incrementa `version` en `shelf.toml`, commit, push y reintenta
- una dependencia no es un tin registrado → publica primero la dependencia

La primera publicación de un nombre registra el tin y lo asigna al autor que publica; las siguientes deben venir del mismo autor (el registro responde 403 en caso contrario).

También rechaza una versión cuyo manifiesto declare una dependencia por una ruta fuera del repositorio (`{ path = "../sibling" }`), porque esa ruta solo resuelve en tu checkout.

También rechaza una versión que fije otro tin registrado a un commit que el registro nunca publicó para ese tin (`deflate-mojo = { git = "...", rev = ".." }`), porque la resolución del consumidor vería dos registros fuente para el mismo tin. Fija el commit que `shelf info <tin>` muestra para su última versión; un pin a una versión publicada anterior se acepta con una advertencia.

## Un repositorio, más de un tin

Un repositorio puede publicar varios tins — útil cuando una mitad opcional de una biblioteca arrastra dependencias pesadas y quieres que sean opcionales en el momento de *instalar*, no solo de compilar. Da al segundo tin su propio subdirectorio con un `pixi.toml`, un `shelf.toml` y sus fuentes:

```
parquet.mojo/
  pixi.toml  shelf.toml      parquet-mojo
  src/parquet/
  full/
    pixi.toml  shelf.toml    parquet-full-mojo
    src/parquet_full/        las fuentes viven dentro del subdirectorio
```

Dos detalles que hay que respetar:

- El contexto de build del manifiesto en subdirectorio es **el subdirectorio**, así que `[package.build.config.pkg] path` es relativo a él (`src/parquet_full` significa `full/src/parquet_full`).
- Depende del paquete raíz por ruta relativa — `parquet-mojo = { path = ".." }` en `[package.host-dependencies]`. Al estar dentro del repositorio está permitido, y siempre significa el commit que se está construyendo: los dos tins avanzan juntos y nunca hay que re-fijarlos entre sí.

Se publica ejecutando `shelf publish` **desde ese subdirectorio**. Dónde está el manifiesto es toda la declaración — nada en `shelf.toml` lo repite — y el registro entrega a los consumidores el `subdirectory` correcto automáticamente:

```sh
cd full && shelf publish        # "published parquet-full-mojo 0.1.0 (abc123…) from full/"
pixi shelf add parquet-full-mojo
# escribe { git = "…", rev = "…", subdirectory = "full" }
```

Publica de abajo hacia arriba aquí también: primero el tin raíz y después el del subdirectorio — **en la misma sesión, desde el mismo commit**.

Dos reglas; romper cualquiera produce un tin no instalable:

- **Todos los tins del repositorio se publican en el mismo commit.** `path = ".."` resuelve a `git+<repo>?rev=<commit al que se publicó el tin del subdirectorio>`. Si el registro fija la raíz en otro commit, los consumidores reciben dos registros fuente para un paquete y `pixi shelf add` falla con `encountered duplicate records for <root>-…_source.conda`.
- **No listes en `tins` una dependencia por ruta dentro del repositorio.** Ese campo es para tins que el registro resuelve. La raíz ya se alcanza por `path = ".."`; nombrarla ahí la fija una segunda vez y causa la misma colisión. El shim FFI propio de un tin tampoco se lista.

Asegúrate además de que la CLI `shelf` sea lo bastante reciente para conocer subdirectorios (0.5.0+). Una CLI antigua publica sin registrar el subdirectorio y la instalación falla con *"the package '<name>' is not provided by the project located at git+…"*, que parece un error de empaquetado del tin y en realidad es desfase de versión del publicador. Comprueba lo que el registro guardó de verdad:

```sh
curl -s https://mojoshelf.org/api/tins/<name> | grep -o '"subdirectory":[^,]*'
```

## Liberar tins que se fijan entre sí

Un tin contra el que se construye otro suele estar fijado por revisión en el manifiesto del consumidor:

```toml
[package.host-dependencies]
deflate-mojo = { git = "https://github.com/tuxedo-team/deflate.mojo", rev = "6639b18…" }
```

Ese `rev` debe ser **el commit que el registro publicó** para la versión de la dependencia. Cualquier otro commit, aunque tenga el mismo código, provoca que la resolución del consumidor vea dos registros fuente para un paquete y falle con `encountered duplicate records for …_source.conda`. Por eso publicar un tin implica publicar cada tin que lo fija, solo para mover el pin, y todo lo que fija a esos, en orden ascendente.

Con shelf 0.6 o posterior, dos comandos lo hacen desde un directorio que contiene los repositorios uno al lado del otro:

```sh
shelf release plan deflate-mojo        # la cascada, versiones y cada pin que se mueve
shelf release apply                    # ese plan: ramas, preflight, PRs (gh)
shelf release apply --resume --merge   # cuando todo está verde: merge y publish, padres primero
```

`plan` guarda lo que imprimió en `.shelf-plan.json`, y `apply` sin tins aplica ese plan (shelf 0.9+), negándose si la rama por defecto de algún repositorio se movió desde entonces; en ese caso vuelve a ejecutar `plan`. Antes de 0.9, repite los tins y cada `--bump`: `shelf release apply deflate-mojo`.

`apply` corta todas las ramas de release a la vez, cada una fijando los heads de release de sus padres, las compila juntas antes de abrir ningún PR, y guarda su progreso en `.shelf-release.json`. Un arreglo empujado a la rama de release de un padre lo recoge `apply --resume`, que re-fija solo lo que está debajo. Después de 0.6.0, los checkouts de CI de cualquier repositorio debajo de un tin en la cascada se mueven con sus pines. `plan` también informa de un hermano fuera de la cascada que un tin fija o saca por checkout en otro commit del que fijan sus padres, y `apply` se niega salvo `--allow-mismatch`. `shelf release --help` tiene el resto (`--changed`, `--bump`, `--without`, `--waves`, `--test`).

Las entradas de changelog pueden ser fragmentos en lugar de una sola sección `## Unreleased` (shelf 0.8+): cada PR añade `changes/<pr>-<slug>.md` (`shelf changes new 155-fills --bump minor` escribe `changes/155-fills.minor.md`), y `shelf release apply` las escribe bajo la nueva versión en CHANGELOG.md y las borra. El nivel es el del nombre del fichero, o una primera línea `bump: minor`; `### Breaking` lo hace breaking; el bump del tin es el mayor. Mantén un `changes/README.md` para que el directorio sobreviva a una release, y ejecuta `shelf changes check` en el CI de PR (checkout con `fetch-depth: 0`); un PR etiquetado `no-changelog` lo omite.

Con una CLI antigua, o para hacerlo a mano:

1. **Localiza la cascada.** `shelf info <tin>` lista sus dependientes (`curl -s https://mojoshelf.org/api/tins/<tin>` los da como `dependents`). En cada uno, busca en su manifiesto un pin `rev` a ese tin en toda tabla que pueda contenerlo: `[dependencies]`, `[package.host-dependencies]`, `[package.run-dependencies]`, `[package.build-dependencies]`, y las específicas de features o targets. Los flujos de CI que hacen checkout de hermanos por commit también los fijan. Un dependiente sin pin `rev` no necesita release. Repite para cada dependiente que sí lo tenga.
2. **Publica desde el fondo.** Para el tin más bajo: incrementa `version`, commit, push, `shelf publish`. Después lee el commit al que se publicó:

   ```sh
   curl -s https://mojoshelf.org/api/tins/<tin> | grep -o '"commit_sha":"[0-9a-f]*"' | head -1
   ```

3. **Mueve los pines un nivel hacia arriba** a exactamente ese commit, en cada lugar donde el consumidor lo fija, luego `pixi lock`, incrementa su versión, commit, push, publish, y lee su commit. Repite nivel a nivel.
4. **Comprueba cada publish** con `shelf info <tin>` (y, si el MCP de mojo-shelf está configurado, con `tin_info <name>` de la skill hermana: versión, commit y estado del smoke build), y termina con `pixi shelf update` en las apps que usan los tins.

Errores que hay que evitar:

- Fijar el head de rama o el merge commit de una dependencia en vez del commit que el registro grabó. Léelo siempre de vuelta del registro.
- Dejar un pin sin actualizar en alguna tabla, o en el CI. La compilación puede seguir pasando porque el código fuente del hermano en la ruta de include oculta el paquete obsoleto, y luego la resolución del consumidor falla.
- Publicar un nivel antes que el de abajo, o dos tins de un mismo repositorio en commits distintos (ver "Un repositorio, más de un tin").

El diseño detrás de `shelf release` está en `specs/03_release.md` del repositorio https://github.com/mojoshelf/mojoshelf.

## Flujo típico

```sh
# 1. edita shelf.toml (incrementa version, ajusta description/tags/tins)
# 2. commit y push de todo
git add -A && git commit -m "Release 0.2.0" && git push
# 3. publica
shelf publish
# 4. verifica
shelf info <name>
```

## Graduar al canal modular-community

Cuando un tin es estable, `shelf graduate` (desde la raíz del repositorio del tin) genera un `recipe.yaml` de rattler-build listo para el canal — con preflight, fuente fijada al commit empujado, licencia y mantenedor detectados (`--maintainer` / `--license` para sobrescribir) — e imprime los pasos de fork y PR para github.com/modular/modular-community. Las dependencias de otros tins deben existir ya en el canal; los shims FFI requieren portarlos a mano en la receta (el comando avisa).

## Solución de problemas

| Síntoma | Causa probable | Solución |
|---|---|---|
| `pixi global install` falla en Linux/x86-64 | Paquete conda solo para osx-arm64 | Usa `cargo install --locked --git https://github.com/mojoshelf/mojoshelf mojoshelf` |
| `shelf publish` rechaza el árbol de trabajo | Hay cambios sin commitear | Haz commit o stash antes de publicar |
| `shelf publish` rechaza `HEAD` | El commit no está en ninguna rama remota | Haz push primero |
| `shelf publish` rechaza la versión | Esa versión ya está publicada | Incrementa `version` en `shelf.toml`, commit, push y reintenta |
| `shelf publish` rechaza una dependencia | El tin no está registrado o no se publicó a tiempo | Publica la dependencia primero y verifica con `shelf info <dep>` |
| El registro responde 403 | El nombre pertenece a otro autor | Publica desde la cuenta que lo registró o elige otro nombre |
| `encountered duplicate records for <root>-…_source.conda` | Dos tins del mismo repo en commits distintos, o un path dep en `tins` | Publica todos en el mismo commit, raíz primero, y quita el path dep de `tins` |
| `the package '<name>' is not provided by the project located at git+…` | La CLI (<0.5) publicó sin registrar el `subdirectory` | Actualiza `shelf`, y vuelve a publicar desde el subdirectorio |
| Un pin a commit no publicado rompe al consumidor | El `rev` no es el commit que publicó el registro | Fija el commit que `shelf info <tin>` muestra para la versión, o publica esa versión |
| `shelf release apply` sin tins se niega | La rama por defecto se movió desde el `plan` | Vuelve a ejecutar `shelf release plan` y aplica de nuevo |

## Recursos adicionales

- Registro y autores: https://mojoshelf.org/authors
- Repositorio y especificaciones: https://github.com/mojoshelf/mojoshelf
- Skill hermana para consumir tins: `mojo-shelf-consume`
- Índice para agentes del registro: https://mojoshelf.org/llms.txt
