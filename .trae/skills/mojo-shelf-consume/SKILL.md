---
name: mojo-shelf-consume
description: Descubre, instala y usa tins (bibliotecas Mojo) de mojo-shelf como dependencias pixi o submódulos git. Úsala cuando pregunten qué bibliotecas Mojo existen, el proyecto necesite una, o se mencione shelf add, mojo-shelf o imports de un tin.
metadata:
  author: Tuxedo Team
---

# Consumir un tin de mojo-shelf

mojo-shelf (https://mojo-shelf.org) es un registro comunitario de bibliotecas Mojo reutilizables llamadas **tins**. Se instalan como dependencias de código fuente de git fijadas por el registro (modo Pixi) o como submódulos de git bajo `shelf/<name>` (modo submódulo). El registro también refleja el canal `modular-community`: los paquetes binarios de ese canal aparecen marcados como "channel binary" y se instalan igual.

## Ubicación de esta skill en TRAE IDE

Para conectar el servidor MCP de mojo-shelf, crea o edita `.trae/mcp.json` en la raíz del proyecto:

```json
{
  "mcpServers": {
    "mojo-shelf": {
      "url": "https://mojoshelf.org/mcp"
    }
  }
}
```

El servidor MCP es anónimo, de solo lectura y no requiere API key. TRAE IDE lo carga automáticamente cuando el agente necesita sus herramientas.

## Instalar la CLI (una vez)

```sh
pixi global install --channel https://mojoshelf.org/channel mojoshelf
```

Esto instala los binarios `shelf` y `pixi-shelf`. pixi descubre el segundo automáticamente, así que `pixi shelf <comando>` funciona sin configuración adicional.

**Alternativa sin pixi:**

```sh
cargo install --locked --git https://github.com/mojoshelf/mojoshelf mojoshelf
```

**Limitación importante:** el paquete conda de `mojoshelf` actualmente está construido **solo para osx-arm64**. En Linux o macOS x86-64 debes usar `cargo install`.

## Dos modos de instalación

### Modo Pixi (recomendado si el tin lo soporta)

Los tins se convierten en dependencias de código fuente de git fijadas por el registro en `pixi.toml`, construidas por el backend `pixi-build-mojo` — sin submódulos y sin flags `-I`.

Requisitos en la sección `[workspace]` de `pixi.toml`:

```toml
[workspace]
preview = ["pixi-build"]
channels = [
    "conda-forge",
    "https://conda.modular.com/max-nightly",
    "https://repo.prefix.dev/modular-community",
]
```

Luego, desde cualquier punto del workspace:

```sh
pixi shelf add <name>
# o: shelf add --pixi <name>
```

El tin y sus dependencias se añaden de forma plana, cada uno fijado a su commit publicado mediante `pixi add --git … --rev …`.

**Advertencia:** `pixi-build` es una característica **preview** de pixi, y el tin debe ser un paquete pixi (una sección `[package]` con el backend `pixi-build-mojo`) — casi todos los tins del shelf lo soportan. Si un tin no lo soporta, recurre al modo submódulo.

**Subdirectorios:** algunos tins viven en un subdirectorio de un repositorio más grande (por ejemplo, `mojo-struct` dentro de `mojo-libs` con `subdirectory = "libs/struct"`). `pixi shelf add` pasa `--subdirectory` automáticamente; las líneas de instalación con `pixi add` plano que aparecen en la página del tin y en la tarjeta del agente también lo incluyen. Si copias y pegas una línea de instalación sin ese flag, resolverás el paquete incorrecto.

**Channel binaries:** un tin marcado como `channel binary` procede del canal `modular-community`. Su tarjeta da la instalación plana (`pixi add <package>`): el solver elige la versión, no hay fijado por registro y el modo submódulo no aplica. Requiere `https://repo.prefix.dev/modular-community` en `[workspace] channels`.

### Modo submódulo

Funciona para todos los tins de código fuente; los `channel binary` no tienen modo submódulo. Desde la raíz del repositorio del proyecto consumidor (debe ser un repositorio git):

```sh
shelf add <name>
```

El tin y sus dependencias aterrizan como submódulos planos bajo `shelf/`, fijados a sus commits publicados. Luego apunta el compilador Mojo a cada `src` con `-I`, envuelto como tarea de pixi:

```toml
[tasks]
run = "mojo run -I shelf/csv/src src/main.mojo"
```

**Nota:** con `mojo run`, los flags `-I` deben ir **antes** del archivo fuente; los argumentos después del archivo se pasan al programa.

## Descubrir tins sin la CLI

Para responder "¿qué bibliotecas Mojo existen para X?", la API HTTP del registro no necesita instalación:

```sh
curl -s "https://mojo-shelf.org/api/tins?q=<term>"          # búsqueda (JSON)
curl -s "https://mojo-shelf.org/api/tins/<name>"            # detalle: versiones, deps, salud
curl -s "https://mojo-shelf.org/api/tins/<name>/resolve"    # conjunto de instalación fijado
curl -s "https://mojo-shelf.org/api/tins/<name>/card"       # tarjeta markdown: import name, API, uso
curl -s "https://mojo-shelf.org/llms.txt"                   # índice de todos los tins
curl -s "https://mojo-shelf.org/llms-full.txt"              # tarjetas completas de todos los tins
```

La tarjeta indica el **nombre de importación de Mojo**, que a menudo difiere del nombre del tin (tin `zlib-mojo` → `from zlib import …`). **No adivines los imports**.

Ejemplo con `jq` para filtrar nombres y descripciones:

```sh
curl -s "https://mojo-shelf.org/api/tins?q=http" | jq '.[] | {name, description}'
```

Si no coincide nada, dilo en lugar de forzar un encaje; el registro es pequeño y experimental.

## Servidor MCP de mojo-shelf

El registro ejecuta un servidor MCP en `https://mojo-shelf.org/mcp` (anónimo, de solo lectura). Ofrece tres herramientas:

| Herramienta | Qué hace |
|---|---|
| `search_tins` | Busca por nombre, descripción, etiqueta, org de GitHub o autor; con `query` vacío lista todos los tins. Devuelve tipo (`source tin` / `channel binary`), última versión, etiquetas y estado del smoke build. Si no hay coincidencias, nada en el shelf cubre el tema |
| `tin_info` | Tarjeta completa: nombre de paquete conda vs nombre de importación de Mojo, comandos de instalación para ambos modos (incluida la línea `pixi add --git … --rev … [--subdirectory …]` sin la CLI), superficie de API, dependencias, actividad y smoke build |
| `usage_example` | Comandos de instalación más un fragmento copiable con el import correcto |

El MCP es de solo lectura: sirve para descubrir y decidir, no para instalar. Si está configurado en TRAE IDE, prefiérelo sobre `curl`; si no, usa `curl` contra `/llms.txt` o la API JSON.

Flujo recomendado con el MCP:

1. `search_tins` con el tema (vacío para ver todo el shelf).
2. `tin_info` sobre el candidato: comprueba el estado del smoke build y el nombre de importación. Su línea de instalación plana ya trae `--rev` y `--subdirectory` exactos, así que puedes instalarla sin la CLI.
3. `usage_example` para la superficie de uso y el import correcto.
4. Instala con el comando de la tarjeta y compila tu consumidor para verificarlo.

Dos cautelas de las tarjetas:

- Si el nombre de importación aparece marcado como *guessed from the tin name, verify in the repo*, confírmalo en el código del tin antes de escribir el `import`.
- Un `smoke build FAILING` es un aviso, no un veredicto: la verificación se hizo con un compilador concreto (la tarjeta indica la versión) y puede no coincidir con el del proyecto. Compila un consumidor mínimo antes de adoptar el tin.

## Encontrar e instalar un tin

Ejecuta desde la raíz del repositorio del proyecto consumidor:

```sh
shelf search <term>          # busca en nombres, descripciones y etiquetas
shelf info <name>            # versiones, dependencias, dependientes
shelf add <name>             # última versión; o shelf add <name>@<version>
shelf add <a> <b> <c>        # varios a la vez; mezcla fijados y no fijados
shelf add <name> --dry-run   # previsualiza sin tocar git
```

`shelf add` resuelve el conjunto completo de dependencias transitivas en una llamada y añade cada tin —directo y transitivo— como submódulo o dependencia pixi, fijado a su commit publicado. Los submódulos nunca se anidan.

**Buena práctica:** prefiere un solo `shelf add` con todos los tins que el proyecto necesite sobre una serie de llamadas individuales. Todas las especificaciones se resuelven antes de escribir nada, así que un error tipográfico en el tercer nombre falla el comando en lugar de dejar los dos primeros a medio aplicar; una dependencia compartida se instala una vez; y dos especificaciones que fijan el mismo tin a commits diferentes se reportan como conflicto.

## Mantenimiento

```sh
shelf list                   # tins instalados con versiones fijadas
shelf update [<name>]        # re-fija a la última versión publicada
shelf remove <name>          # elimina un tin
```

**Limitación conocida en modo Pixi:** `pixi shelf update` **sin nombre es rechazado** ("pixi mode updates one tin at a time"). Actualiza un tin a la vez. Existe un issue abierto sobre fallos a mitad de actualización con registros de shim duplicados y `pixi.toml` parcialmente actualizado. Como workaround, actualiza cada tin individualmente y verifica el resultado.

Al clonar un repositorio que consume tins en modo submódulo, usa:

```sh
git clone --recurse-submodules
# o: git submodule update --init
```

## Build contra tins instalados

**Modo Pixi:** no necesitas flags `-I`; los paquetes ya están en la ruta de importación. Solo importa en Mojo:

```mojo
from csv import parse, read
```

**Modo submódulo:** pasa `-I` apuntando a cada `src` del tin, como se mostró arriba.

## Lint

```sh
pixi shelf add lint-mojo          # una vez: el linter es un tin
pixi shelf lint                   # src/ y tests/, reglas de texto, exit 1 si hay hallazgos
pixi shelf lint --lsp [PATH...]   # con tipos y referencias de mojo-lsp-server
```

`lint-mojo` instala el ejecutable `mojolint` junto al `mojo-lsp-server` del entorno, así que el linter siempre coincide con el compilador del proyecto. Reporta errores de origen y threading que el compilador acepta (una dirección borrada a un puntero no rastreado cuando su dueño muere; una desreferencia a través de un campo copiado no rastreado; un almacenamiento simple desde una tarea paralela).

`shelf lint` pasa automáticamente el `src/` del workspace y cada `shelf/<tin>/src` como `-I`; los tins en modo Pixi no necesitan nada. Silencia una línea con `# lint: allow(L001)`. `-e ENV` elige el entorno de pixi.

## Publicar tus propios tins

Para publicar tins existe una skill hermana, `mojo-shelf-publish`. Se instala con:

```sh
npx skills add mojoshelf/mojoshelf --skill mojoshelf-publish --yes
```

Alternativa manual:

```sh
# 1. Genera un token en https://mojo-shelf.org/authors
#    (inicia sesión con GitHub y haz clic en "Generate publish token")
export SHELF_TOKEN=<tu-token>

# 2. Desde la raíz del repositorio del tin
shelf publish
```

`shelf publish` lee `shelf.toml`, registra el commit al que apunta `HEAD` y publica la versión. Para publicar una nueva versión: incrementa `version` en `shelf.toml`, haz commit y push, y vuelve a ejecutar `shelf publish`. El comando se niega a publicar si el árbol de trabajo está sucio, si `HEAD` no está en ninguna rama remota, si no hay un remoto `origin` o si la versión no es semver válida.

**Convención de nombres:** el nombre del tin también se usa como nombre de paquete conda en modo Pixi, así que elige uno que ningún paquete conda existente use (`pixi search <name>`). Los bindings convencionalmente llevan el sufijo `-mojo`, mientras que el nombre de importación de Mojo permanece natural.

## Solución de problemas

| Síntoma | Causa probable | Solución |
|---|---|---|
| `pixi global install` falla en Linux/x86-64 | Paquete conda solo para osx-arm64 | Usa `cargo install --locked --git https://github.com/mojoshelf/mojoshelf mojoshelf` |
| `pixi shelf add` no encuentra el paquete | Tin en subdirectorio sin `--subdirectory` | Usa la línea exacta de la tarjeta del tin (incluye `--subdirectory`) |
| `pixi shelf update` sin nombre rechazado | Limitación del modo Pixi | Actualiza un tin a la vez: `pixi shelf update <name>` |
| `pixi shelf update <name>` falla a mitad | Issue conocido (#22) | Verifica `pixi.toml` y `pixi.lock`; restaura si es necesario |
| `import` falla aunque el tin esté instalado | Nombre de importación distinto al nombre del tin | Consulta la tarjeta (`/api/tins/<name>/card`) para el import name correcto |
| `mojo run` no encuentra los módulos | Flags `-I` después del archivo | Coloca `-I` antes del archivo fuente |
| Modo Pixi no funciona con un tin | Tin no es paquete pixi o falta `preview = ["pixi-build"]` | Usa modo submódulo: `shelf add <name>` sin `--pixi` |
| El nombre de importación no está en la tarjeta | El registro lo marca como conjeturado desde el nombre del tin | Verifícalo en el repositorio del tin antes de escribir el import |
| `smoke build FAILING` en la tarjeta | El smoke build del consumidor falló con el compilador probado | Compila un consumidor mínimo en tu proyecto; si falla, busca alternativa o fija otra versión |
| Un `channel binary` no instala en modo submódulo | Los binarios de `modular-community` no tienen submódulo | Instálalo en modo Pixi: `pixi shelf add <package>` o `pixi add <package>` |

## Recursos adicionales

- Ejemplo completo en modo Pixi: https://github.com/mojoshelf/example (proyecto que consume el tin `csv`; clónalo y ejecuta `pixi run run`)
- Índice para agentes: https://mojoshelf.org/llms.txt
- Tarjetas completas: https://mojoshelf.org/llms-full.txt
- Servidor MCP: https://mojoshelf.org/mcp
- Página de autores: https://mojoshelf.org/authors