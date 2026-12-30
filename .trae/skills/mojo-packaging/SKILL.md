---
name: mojo-packaging
description: "Empaqueta y distribuye proyectos Mojo 1.3.0 puro como paquetes conda con rattler-build y mojo precompile (.mojoc). Cubre conda.recipe/recipe.yaml con requirements del compilador, tests, build number, construcción con canales conda, publicación en modular-community, y las novedades de 1.3: mojo precompile --namespace, mojo doc --namespace, paquetes precompilados que no filtran nombres, y la eliminación de la búsqueda en subdirectorios planos. No existe mojo package ni mojo test en la CLI de Mojo 1.3."
metadata:
  author: Tuxedo Team
---

<!--
Capa de corrección para el conocimiento preentrenado sobre packaging en Mojo 1.3.0.
Fuentes verificadas:
- https://mojolang.org/docs/tools/packaging.md
- https://mojolang.org/docs/cli/precompile.md
- https://mojolang.org/docs/manual/packages.md
- Changelog de Mojo v1.0.0, v1.1.0, v1.2.0 y v1.3.0
Mantener conciso. Compilar cada ejemplo antes de añadirlo.
-->

# Packaging de proyectos Mojo 1.3.0

Un proyecto Mojo se distribuye como **paquete conda** construido con `rattler-build`. El paquete contiene un módulo precompilado (`.mojoc`) que se instala en `$PREFIX/lib/mojo/`, donde el compilador lo encuentra automáticamente.

## Qué es `mojo precompile`

- Genera un paquete binario de código no elaborado (`.mojoc`). Es portable entre sistemas, pero **solo carga con el mismo compilador que lo produjo**.
- Por eso el recipe debe fijar la versión de `mojo-compiler`. Un `.mojoc` cargado con otra versión provoca un error de compilación.
- El código se convierte en ejecutable solo cuando un programa que lo importa se compila con `mojo build` o se ejecuta con `mojo run`.
- **1.1+ (breaking):** `.mojopkg` se **eliminó**; la salida de `mojo precompile` es `.mojoc`. Un recipe con `.mojopkg` no publica un paquete cargable por Mojo 1.3.0.
- **1.3:** `mojo precompile --namespace <ns>` embebe un namespace en el paquete. Un paquete `pkg` construido con `--namespace foo.bar` debe colocarse en `foo/bar/pkg.mojoc` e importarse como `foo.bar.pkg`. Mientras precompila, el paquete puede referirse a sí mismo como `pkg` y como `foo.bar.pkg`; ambos resuelven al source.
- **1.3:** `mojo precompile` honra `--warn-on-unstable-apis` (antes se ignoraba).
- **1.3:** `mojo precompile` de stdlib y kernel packages ~1.21x más rápido con output idéntico.
- **1.3 (comportamiento de superficie):** los paquetes precompilados **no filtran nombres** y ofrecen la misma superficie que los mismos paquetes compilados desde source. Esto **puede romper código** que dependía de nombres transitivos (especialmente de `std`): `from std.os import rmdir` vincula `rmdir`, pero `std.os.rmdir(...)` sin importar `std.os` ya **no funciona**. `import std.os` o `from std.os import ...` explícito.
- **1.3 (búsqueda de módulos):** Mojo ya **no busca** módulos en subdirectorios planos (directorios que no son paquetes) bajo un import search path. Un módulo en un directorio plano ya no se puede importar por su nombre bare; impórtalo a través de un paquete (`__init__.mojo`).

## Estructura del proyecto

```text
my-mojo-lib/
├── src/
│   └── my_mojo_lib/
│       ├── __init__.mojo      # obligatorio: sin él no es un paquete
│       └── utils.mojo
├── test.mojo
├── conda.recipe/
│   └── recipe.yaml
├── LICENSE
└── README.md
```

`conda.recipe/recipe.yaml` es la ubicación por defecto de `rattler-build`.

## `recipe.yaml`

```yaml
context:
  version: "0.1.0"

package:
  name: my-mojo-lib
  version: ${{ version }}

source:
  - git: https://github.com/yourname/my-mojo-lib.git
    rev: a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4e5f6a1b2   # SHA completo de 40 caracteres

build:
  number: 0
  script:
    - mojo precompile src/my_mojo_lib -o ${{ PREFIX }}/lib/mojo/my_mojo_lib.mojoc

requirements:
  build:
    - mojo-compiler =25.5.0    # ajusta a la versión del compilador que uses
  host:
    - mojo-compiler =25.5.0
  run:
    - ${{ pin_compatible('mojo-compiler') }}

tests:
  - script:
      - if: unix
        then:
          - mojo run test.mojo
    files:
      recipe:
        - test.mojo

about:
  homepage: https://github.com/yourname/my-mojo-lib
  repository: https://github.com/yourname/my-mojo-lib
  license: MIT
  license_file: LICENSE
  summary: Descripción breve de la librería.

extra:
  maintainers:
    - yourname
```

> El ejemplo de la guía oficial fija `mojo-compiler =25.5.0`. Antes de usarlo, confirma la versión de compilador que corresponde a Mojo 1.3.0 en tu entorno: el número debe coincidir con el compilador que uses para construir.

Puntos clave del recipe:

- **`source.rev`**: usa siempre un commit SHA completo, no una rama ni una etiqueta. Así el build es reproducible.
- **`build.number`**: empieza en `0`. Para recompilar la misma versión (por ejemplo, tras una nueva versión del compilador), incrementa `build.number`. Al subir de versión, vuelve a `0`.
- **`$PREFIX/lib/mojo/`**: el `.mojoc` debe escribirse ahí para que sea descubrible. Lo que se escribe bajo `$PREFIX` pasa a formar parte del paquete.

### Variante con `--namespace` (1.3)

Si el paquete se importa con un namespace (p. ej. `foo.bar.my_mojo_lib`), pasa `--namespace` a `mojo precompile` y coloca el `.mojoc` en la ruta correspondiente:

```yaml
build:
  number: 0
  script:
    - mkdir -p ${{ PREFIX }}/lib/mojo/foo/bar
    - mojo precompile --namespace foo.bar src/my_mojo_lib -o ${{ PREFIX }}/lib/mojo/foo/bar/my_mojo_lib.mojoc
```

Un paquete `pkg` construido con `--namespace foo.bar` debe colocarse en `foo/bar/pkg.mojoc` e importarse como `foo.bar.pkg`. Mientras precompila, el paquete puede referirse a sí mismo tanto por `pkg` como por `foo.bar.pkg`; ambos resuelven al source.

**1.3 (`--warn-on-unstable-apis`):** añádelo si quieres detectar uso de APIs inestables durante la precompilación:

```yaml
build:
  script:
    - mojo precompile --warn-on-unstable-apis src/my_mojo_lib -o ${{ PREFIX }}/lib/mojo/my_mojo_lib.mojoc
```

### Dependencias de MAX (si el paquete los usa)

Si el paquete usa `max.gpu`, `parallelize` (en `max.algorithm`), `profiling_range`, `max.profiler.cpu`, `DeviceContext` o `TileTensor`, añade `max` (o `max-core`) a `requirements`:

```yaml
requirements:
  build:
    - mojo-compiler =25.5.0
    - max >=26.7.0
  host:
    - mojo-compiler =25.5.0
    - max >=26.7.0
  run:
    - ${{ pin_compatible('mojo-compiler') }}
    - ${{ pin_compatible('max') }}
```

`mojo` (stdlib + compilador) y `max`/`max-core` son paquetes separados. Fija la versión mínima de `max` que corresponda a las APIs usadas (p. ej. `max >=26.7.0` para `max.gpu` con `default_accelerator()` en `max.gpu.host`).

## Instalar `rattler-build`

```bash
curl -fsSL https://pixi.sh/install.sh | sh
pixi global install rattler-build
rattler-build --version
```

## Construir el paquete

```bash
rattler-build build \
  --recipe conda.recipe/recipe.yaml \
  -c conda-forge \
  -c https://conda.modular.com/max \
  -c https://repo.prefix.dev/modular-community
```

- `conda-forge`: herramientas generales.
- `https://conda.modular.com/max`: `mojo-compiler` y `max`.
- `https://repo.prefix.dev/modular-community`: otras librerías Mojo de la comunidad, si tu paquete depende de ellas.

El resultado aparece en `output/<plataforma>/`, por ejemplo `output/linux-64/my-mojo-lib-0.1.0-<hash>.conda`. El hash lo gestiona `rattler-build`.

Si el build falla, abre una shell de depuración con las variables (`$PREFIX`, `$SRC_DIR`) y el entorno de build activados:

```bash
rattler-build debug shell
```

## Usar el paquete en otro proyecto

Añade los canales en `pixi.toml` y declara la dependencia según la documentación de pixi:

```toml
[workspace]
channels = [
  "https://conda.modular.com/max",
  "https://repo.prefix.dev/modular-community",
  "conda-forge",
]
```

### Importar el paquete

```mojo
# Sin namespace
import my_mojo_lib

# Con namespace (1.3): el paquete se precompiló con --namespace foo.bar
import foo.bar.my_mojo_lib
```

Un `.mojoc` precompilado sin namespace **no** se puede importar con namespace y viceversa; el import path debe coincidir con el `--namespace` usado al precompilar.

**1.3 (superficie):** los paquetes precompilados **no filtran nombres**; la superficie es la misma que compilando desde source. Si tu paquete re-exportaba símbolos de un módulo privado que antes aparecían transitivamente por accidente, los consumidores deben importarlos explícitamente (`from std.os import rmdir`, no `std.os.rmdir` sin importar `std.os`). Verifica que tu API pública siga siendo válida cuando los consumidores solo hagan `import my_mojo_lib`.

**1.3 (búsqueda de módulos):** un módulo en un subdirectorio plano (sin `__init__.mojo`) **ya no** se puede importar por su nombre bare bajo un import search path. Si tu paquete incluye subdirectorios con módulos, asegúrate de que cada uno es un paquete con `__init__.mojo` y de que los imports usan el nombre calificado.

## Publicar en `modular-community`

1. Haz fork de [`modular/modular-community`](https://github.com/modular/modular-community).
2. Añade tu `recipe.yaml` en `recipes/<nombre-del-paquete>/recipe.yaml`.
3. Abre un PR. El repositorio construye y aloja el paquete en el canal `modular-community` de prefix.dev.

Si tu paquete incluye Python u otro lenguaje distinto de Mojo, debes activar **CodeQL** en el repositorio de origen y añadir su insignia al README.

**Actualizar un paquete publicado**:

- Nueva versión: actualiza `context.version`, `source.rev` y reinicia `build.number` a `0`.
- Misma versión (por ejemplo, para un nuevo compilador): incrementa `build.number`.

## Documentación con `mojo doc` (1.3)

`mojo doc` acepta `--namespace`, para documentar un paquete que se importa a sí mismo con namespace (por ejemplo, `foo.bar.pkg`). Las rutas de doc generadas incluyen el namespace.

`mojo doc` en paquetes `.mojoc` se ha corregido (antes crasheaba con warnings en docstrings o reportaba un error de "invalid redefinition" espurio).

```bash
mojo doc --namespace foo.bar src/my_mojo_lib -o docs/
```

## Anti-patrones

- **No distribuyas un `.mojoc` sin fijar `mojo-compiler`** en `requirements`. Se rompe con otra versión del compilador.
- **No uses una rama o una etiqueta en `source.rev`**. Usa el SHA completo.
- **No escribas el `.mojoc` fuera de `$PREFIX/lib/mojo/`**: no se instalaría en el entorno del usuario.
- **No omitas `tests`**: `rattler-build` los ejecuta para validar el paquete.
- **No cambies `context.version` para recompilar** con un nuevo compilador: incrementa `build.number`.
- **No busques `mojo package`**: no existe en la CLI de Mojo 1.3. Para empaquetar, usa `mojo precompile`.
- **No busques `mojo test`**: no existe; los tests se ejecutan con `mojo run` + `TestSuite.discover_tests`.
- **No uses `.mojopkg`**: eliminado en 1.1; la salida es `.mojoc`.
- **No uses `--namespace` en `mojo build`/`mojo run`**: es una opción de `mojo precompile` y `mojo doc` (1.3).
- **No importes un `.mojoc` con namespace si no se precompiló con ese namespace**, ni viceversa: el import path debe coincidir.
- **No dependas de nombres transitivos de un paquete precompilado**: en 1.3 la superficie es la misma que compilando desde source; los nombres que "se filtraban" antes ya no aparecen.
- **No dejes módulos en subdirectorios planos** (sin `__init__.mojo`): en 1.3 no se importan por nombre bare bajo un import search path.
- **No uses `--warn-on-unstable-apis` solo en `mojo build`**: `mojo precompile` lo honra desde 1.3; úsalo también al precompilar para detectar APIs inestables antes de publicar.
- **No uses `fn`, `alias`, `let`, `@parameter if/for`** en el código del paquete: eliminados en 1.1; `def`, `comptime`, `var`, `comptime if/for`.
- **No uses `enum`/`union` como identificadores** (keywords en 1.3).
- **No uses `.Some`/`.None`** (1.3, sin alias): `.some`/`.none`.
- **No uses `s.find(x) == -1`, `!= -1`, `>= 0`, `if s.find(x):`** (semántica rota en 1.3): `in`, `not in`, o `if case .some(i) = s.find(x)`.
- **No uses `ord(text)` ni `String(from_utf8=)` sin `raises`** (lanzan en 1.3).
- **No uses `String.capacity()`/`reserve()`** (1.3: `capacity_bytes()`/`reserve_bytes()`).
- **No uses `String.isspace()`** (1.2: `is_ascii_whitespace()`).
- **No uses `Int.MAX`/`UInt8.MIN`/`Float32.MAX_FINITE`** (1.3: `.max`/`.min`/`.max_finite`).
- **No uses `TypeList.of`/`reflect[T].field`** (1.3: `Of`/`Field`).
- **No uses `ParameterList.size`** (1.3: `length`).
- **No uses `IsTriviallyCopyable[T]`** (1.3: `is_trivially_copyable[T]`).
- **No uses `__del__is_trivial` etc.** (1.3: `__unsafe_is_trivially_*`).
- **No uses `@explicit_destroy("msg")`** (1.3: `not Deinitable else "msg"` o `Deinitable where cond else "msg"`).
- **No uses `EnumLike` desde el prelude** (1.3: `from std.builtin._enum import EnumLike`).
- **No uses `alloc`, `Layout`, `dealloc`, `OpaquePointer` sin import** (1.3: `from std.memory import ...`).
- **No uses `ptr[i]`, `p + i`, `p.load()`/`store()`, `p.free()`, `memmove()`, `UnsafePointer`, `alloc[T](n)`, `Layout.count`** (eliminados en 1.3).
- **No uses `MaybeUninit` como `ImplicitlyCopyable`** (1.3: `Copyable`, `.copy()`).
- **No uses `Pointer(unsafe_from_address=0)`** (aborta en 1.3: `Optional[Pointer]`).
- **No uses `Atomic[DType.int64]`** (1.1: `Atomic[Int64]`).
- **No uses `std.gpu`** (privado desde 1.1: `max.gpu`).
- **No uses `has_*_gpu_accelerator()`** (eliminado en 1.2: `default_accelerator().is_*_gpu()` o `CompilationTarget.is_*_gpu()`).
- **No uses `std.sys.default_accelerator()`** (eliminado en 1.3: `from max.gpu.host import default_accelerator`).
- **No uses `std.sys.intrinsics.ballot()`** (eliminado en 1.3: `max.gpu.primitives.warp.vote()`).
- **No uses `readfirstlane()`/`sendmsg()`/`implicitarg_ptr()` desde `std.sys.intrinsics`** (movidos a `max.gpu.intrinsics`, 1.3).
- **No uses `std.builtin.simd`** (1.2: `std.simd`); **no uses `std.hashlib`** (1.2: `std.hash`).
- **No uses `StringSlice`/`ImmStringSpan`/`ImmStringSlice`** (1.3: `StringSpan`).
- **No uses `ImmutAnyOrigin`** (1.3: `ImmAnyOrigin`).
- **No uses `UntrackedOrigin`/`ImmUntrackedOrigin`/`MutUntrackedOrigin`** (1.3: `UnsafeUntrackedOrigin`/`ImmUnsafeUntrackedOrigin`/`MutUnsafeUntrackedOrigin`).
- **No uses `OptionalPointer`/`OptionalMutPointer`/`OptionalImmPointer`** (1.3: `Optional[Pointer[T, origin]]`).
- **No uses `()` como tipo de tuple vacío** (1.2: `Tuple[]`).
- **No uses `if var x := ...`** (roto en 1.2: declara `var` antes).
- **No uses `s = "0" + s`** (error de aliasing en 1.3); **no retengas `Span`/puntero a un `List` a través de `append`** (interior origins, 1.3).
- **No uses `ref i = opt.value(); opt = None; use(i)`** (error en 1.3: `guard case .some(x) = opt`).
- **No uses `guard` con `else` que cae** (1.3: debe salir); **no uses `match` sin `case _` sobre `EnumLike` abierto o literales** (warning 1.3).
- **No uses `async`/`await` sin prefijo** (warning 1.2+: `__async`/`__await`, inestables).
- **No uses legacy closures** (`@__parameter`, `@__copy_capture`, `@__move_capture`, efecto `capturing`; eliminadas en 1.3).
- **No uses `SIMD.cast()` cuando el rango importa** (1.3: `try_cast()`).
- **No uses `pow(base, exp)` para modular** (1.3: `pow(base, exp, mod)`); **no uses `**` con exponente entero asumiendo truncado a 32 bits** (no trunca; `Int ** -1` aborta); **no uses `divmod(x, 0.0)` esperando `(0.0, 0.0)`** (`(inf, nan)`/`(nan, nan)`); **no uses `!=` con NaN esperando False** (devuelve True).
- **No uses `FileHandle` como `Defaultable` ni `f.close()` sin `^`** (1.3: `Optional[FileHandle]`, `f^.close()`).
- **No uses `stdin`/`stdout`/`stderr` como `RawFileDescriptor`** (1.3: `BorrowedFileDescriptor`).
- **No uses `IOError` sin `kind()`** si necesitas clasificar (1.3: `e.kind()`; enum abierto, `case _`).
- **No uses `ConvertibleToPython` con constructores dedicados** (1.3: constructor único + `ConversionToPythonErrorType`).
- **No uses `Index(m, n)`/`IndexList` donde una tupla basta** (idiomatic-mojo §5: `(m, n)`).
- **No uses `Int(block_idx.x)`** (idiomatic-mojo §3: ya es `Int`); **no uses `List[Int](1, 2, 3)`** (idiomatic-mojo §10: `[1, 2, 3]`); **no uses `rebind` sin justificar** (idiomatic-mojo §7).
- **No uses `Span[Byte, origin_of(list)]`** (1.3: `Span[Byte, _]` o `type_of(Span(list))`).
- **No uses `--interpreter-libs` en `mojo build` para código runtime**: es para `external_call` en comptime (1.3, oculto).
- **No esperes `mojo precompile` con salida `.mojopkg`**: eliminado en 1.1; la salida es `.mojoc`.

## Reglas prácticas

1. Estructura `src/<paquete>/` con `__init__.mojo`, y `mojo precompile src/<paquete>` apuntando al directorio.
2. Fija `mojo-compiler` en `requirements` y usa `pin_compatible` en `run`.
3. Incluye `tests` en el recipe y ejecútalos en CI.
4. Usa un SHA completo en `source.rev` y gestiona recompilaciones con `build.number`.
5. Para publicar, abre un PR a `modular-community` con tu recipe en `recipes/<nombre>/`.
6. **`mojo precompile` genera `.mojoc`** (no `.mojopkg`, eliminado en 1.1). Si tu recipe o scripts usan `.mojopkg`, falla.
7. **`mojo precompile --namespace <ns>`** (1.3) si el paquete se importa con namespace; coloca el `.mojoc` en la ruta correspondiente (`$PREFIX/lib/mojo/foo/bar/pkg.mojoc` para `--namespace foo.bar`). Import path y `--namespace` deben coincidir.
8. **`mojo precompile --warn-on-unstable-apis`** (1.3): úsalo en el recipe para detectar uso de APIs inestables antes de publicar (antes se ignoraba).
9. **`mojo doc --namespace <ns>`** (1.3) para documentar paquetes con namespace; `mojo doc` en `.mojoc` se ha corregido (antes crasheaba con warnings en docstrings o reportaba "invalid redefinition").
10. **Paquetes precompilados no filtran nombres** (1.3): la superficie es la misma que compilando desde source. Verifica que tu API pública es explícita; los consumidores deben importar lo que usan (`from std.os import rmdir`, no `std.os.rmdir` sin importar `std.os`).
11. **Subdirectorios planos (sin `__init__.mojo`) no se importan por nombre bare** (1.3): cada subdirectorio de tu paquete debe ser un paquete con `__init__.mojo` si se importa.
12. **Fija la versión mínima de `max`/`max-core`** si el paquete usa `max.gpu`, `parallelize` (en `max.algorithm`), `profiling_range`, `max.profiler.cpu`, `DeviceContext` o `TileTensor` (`max >=26.7.0` para `max.gpu` con `default_accelerator()` en `max.gpu.host`).
13. **`mojo run` para tests** (no `mojo test`, que no existe); añade `mojo run test.mojo` en `tests` del recipe.
14. **`mojo-compiler` version debe coincidir con el compilador que construye**; `.mojoc` solo carga con el mismo compilador que lo produjo. Si subes la versión del compilador, incrementa `build.number` (no `context.version`).
15. **Cache preservada entre instalaciones** (1.3, #7339): Mojo conserva cachés que otra instalación de Mojo o MAX use. Si publicas paquetes precompilados y compartes directorio de caché con otra versión, la caché no se pierde por cambios de versión.
16. **Precompilación más rápida** (1.3): `mojo precompile` de stdlib y kernel packages ~1.21x con output idéntico. Si el build tarda, verifica la versión.
17. **`--interpreter-libs=<ruta>`** (1.3, oculto, experimental) para `external_call` en comptime: hasta 6 args puntero/64-bit, retorno 64-bit o nada; cache por nombre+contenido. Repetir para varias librerías. Útil si tu paquete hace computación comptime cara.
18. **`std.runtime` para `initialize_runtime()`/`parallelism_level()`** (1.1+): `std.runtime.asyncrt` es privado. Si tu paquete exporta funciones que usan el runtime, llama a `initialize_runtime()` al inicio en `@export` con `abi(.c)` (1.3: `abi(.c)` preferido).
19. **`max.algorithm.parallelize`** (no `std.algorithm.parallelize`): si tu paquete expone `parallelize`, declara la dependencia en `max`.
20. **`default_accelerator()` está en `max.gpu.host`** (1.3); `std.sys.default_accelerator()` eliminado. `has_*_gpu_accelerator()` eliminado en 1.2; `CompilationTarget.is_*_gpu()` (1.2) sigue funcionando.
21. **`enum`/`union` son keywords** (1.3); un método sí puede llamarse `enum`/`union` (`Set.union()`).
22. **`Optional.some`/`.none`** (1.3, sin alias): actualiza `match`/`if case` en el código del paquete.
23. **`find()`/`rfind()` → `Optional[Int]`** (1.3): `== -1`, `!= -1`, `>= 0`, `if s.find(x):` son errores idiomáticos; `in`, `not in`, o `if case .some(i) = s.find(x)`.
24. **`ord(text)` y `String(from_utf8=)` lanzan** (1.3): `raises` obligatorio en el código del paquete.
25. **`FileHandle`** (1.3): no `Defaultable`; `close()` consume (`f^.close()`); `Optional[FileHandle]` mismo tamaño.
26. **`IOError`/`IOErrorKind`** (1.3): `e.kind()`; `IOErrorKind` es enum abierto (`case _`); múltiples `except` tipados + `except as e`.
27. **`ConvertibleToPython`** (1.3): constructor único; `ConversionToPythonErrorType` si la conversión lanza.
28. **`assert_raises` ampliado** (1.3): `[T]`, `error=...`, `check=...`; `assert_equal` con `Optional`. Úsalos en `test.mojo`.
29. **`__functions_in_module()`** (1.3) fix de crash intermitente en `TestSuite.discover_tests()`.
30. **`get_function_name()`** (1.3): nombre original a través de tipos de función variádica `thin`.
31. **`abi(.c)` / `abi("C")`** (1.3) y `external_call()` en comptime con `--interpreter-libs` (hasta 6 args puntero/64-bit, retorno 64-bit o nada; cache por nombre+contenido).
32. **`--march` y `--mcpu`** (1.3) ahora sí fijan codegen; si tu paquete precompilado se construye para una CPU concreta, pásalos en `mojo precompile` (si lo soporta) o en `mojo build` de los consumidores.
33. **`mojo run` termina con la señal del programa al crashear** (1.3): útil para tests en CI que distinguen crash de fallo de test.
34. **`mojo debug` reenvía `--target-cpu`/`--target-accelerator`** (1.3); `mojo run` maneja `--print-*` (1.3); `mojo precompile` honra `--warn-on-unstable-apis` (1.3).
35. **`--sanitize thread`** (1.3): no aborta antes de `main()`; TSan sin falsas carreras del runtime. Útil en CI para tests que usan `parallelize`.
36. **`--max-expr-nesting-depth=<N>`** (1.3): sube el límite de 1000 niveles de anidamiento de expresiones si un script de generación produce expresiones más profundas.
37. **`--mlir-timing`, `--llvm-timing`, `--elaboration-stats`, `--parser-stats`, `--timing-json`, `--timing-file`** (1.1/1.3, ocultos): diagnóstico de compilación de tu paquete. `--help-hidden` para verlos. Apunta `MODULAR_CACHE_DIR` a un directorio vacío para perfiles de pipeline completo.
38. **`--emit` con targets GPU** (1.2): un fichero por kernel offload; Metal gana `air`. Si tu paquete incluye kernels GPU, los `.air`/`.cubin`/etc. se generan con `--emit`.
39. **`--print-effective-target`, `--print-supported-targets`, `--print-supported-cpus`, `--print-supported-accelerators`** (1.3): `mojo run` los maneja; úsalos para verificar el target de tu paquete.
40. **`--namespace` y `mojo doc --namespace`** deben coincidir con el `--namespace` de `mojo precompile`; un `.mojoc` precompilado sin namespace no se importa con namespace.
41. **`mojo precompile` de stdlib y kernel packages ~1.21x más rápido** (1.3); compilación de modelos MAX 1.75x-7.34x más rápida en 128 vCPU; Kimi K2.5 de 461.2 s a 62.8 s. `jemalloc` en el compilador (1.2, Linux).
42. **`@inline(.always)` con cadenas de alias comptime ya no es exponencial** (1.3); lowering de llamadas directas y list literals ya no es cuadrático; uniones grandes (Optional anidados) compilan mucho más rápido.
43. **`enum`/`union` son keywords** (1.3); no los uses como identificadores en el código del paquete.
44. **`alloc`, `Layout`, `dealloc`, `OpaquePointer`** fuera del prelude (1.3): `from std.memory import ...` en el código del paquete.
45. **`Layout.length`** (1.3) en vez de `Layout.count`; `alloc[T](n)` → `alloc(Layout[T](length=n))` o `List`; `MaybeUninit` es `Copyable` (no `ImplicitlyCopyable`).
46. **`ptr[i]`, `p + i`, `p.load()`/`store()`, `p.free()`, `memmove()`, `UnsafePointer`** (1.3): eliminados; `unsafe_offset`, `unsafe_load`/`unsafe_store`, `dealloc(allocation^)`, `unsafe_memmove()`, `Pointer`.
47. **`String.capacity()`/`reserve()` → `capacity_bytes()`/`reserve_bytes()`** (1.3); `String.isspace()` → `is_ascii_whitespace()` (1.2); `std.hashlib` → `std.hash` (1.2); `std.builtin.simd` → `std.simd` (1.2).
48. **`Atomic[Int64]`** (no `Atomic[DType.int64]`) (1.1).
49. **`SIMD.cast()` wrap; `try_cast()` lanza** (1.3); `pow(base, exp, mod)`; `**` con exponente entero no trunca; `Int ** -1` aborta; `divmod(x, 0.0)` → `(inf, nan)`; `!=` con NaN → True.
50. **`s = "0" + s`** error de aliasing (1.3); `ref i = opt.value(); opt = None` error → `guard case .some(x) = opt`; no retengas `Span`/puntero/referencia a un `List` a través de `append` (interior origins).
51. **`guard`** (1.3) con `else` que no cae; `guard case .some(x) = opt` para bindear y salir; `comptime guard` para comptime.
52. **`match` sin `case _`** sobre `EnumLike` abierto o literales emite warning (1.3); un `case _` trailing sobre match cubierto avisa inalcanzable.
53. **`or_else` evalúa eager**: si el default es costoso o lanza, usa branch.
54. **`parallelize_over_rows` con tupla `(4, 2)`** (1.3); `Index(m, n)` donde una tupla basta → `(m, n)` (idiomatic-mojo §5).
55. **Legacy closures eliminadas** (1.3): lista de captura `{imm}`/`{var x}`/`{mut x}` y closure como valor; función pasada como parámetro comptime debe ser `thin`.
56. **`EnumLike` fuera del prelude** (1.3): `from std.builtin._enum import EnumLike`; solo para enums abiertos.
57. **`alloc`, `Layout`, `dealloc`, `OpaquePointer`** fuera del prelude (1.3): `from std.memory import ...`.
58. **`Int.MAX`/`UInt8.MIN`/`Float32.MAX_FINITE` → `.max`/`.min`/`.max_finite`** (1.3); `AddressSpace.SHARED`/`Ordering.SEQUENTIAL` → `.shared`/`.sequential`; `TypeList.of`/`reflect[T].field` → `Of`/`Field`; `ParameterList.size` → `length`; `IsTriviallyCopyable[T]` → `is_trivially_copyable[T]`; `__del__is_trivial` etc. → `__unsafe_is_trivially_*`.
59. **`@explicit_destroy("msg")`** (deprecado en 1.3): `not Deinitable else "msg"` o `Deinitable where cond else "msg"`.
60. **`--interpreter-libs=<ruta>`** (1.3, oculto, experimental): para `external_call` en comptime; hasta 6 args puntero/64-bit, retorno 64-bit o nada; cache por nombre+contenido; repetir para varias librerías.
61. **`--warn-on-unstable-apis` en `mojo precompile`** (1.3): honrado; úsalo para detectar uso de APIs inestables antes de publicar.
62. **`mojo run` maneja `--print-*`** (1.3); `mojo debug` reenvía targets; `mojo precompile` honra `--warn-on-unstable-apis`. Las opciones CLI que antes se ignoraban ahora tienen efecto.

## Referencias

- [Mojo 1.3.0 release notes](https://mojolang.org/releases/v1.3.0/)
- [Mojo 1.2.0 release notes](https://mojolang.org/releases/v1.2.0/)
- [Mojo 1.1.0 release notes](https://mojolang.org/releases/v1.1.0/)
- [Mojo 1.0.0 release notes](https://mojolang.org/releases/v1.0.0/)
- [Mojo packaging guide](https://mojolang.org/docs/tools/packaging.md)
- [mojo precompile reference](https://mojolang.org/docs/cli/precompile.md)
- [Mojo packages manual](https://mojolang.org/docs/manual/packages.md)
- Skills de esta colección: `mojo-syntax`, `mojo-api-design`, `mojo-metaprogramming`, `mojo-parallelize`, `mojo-gpu-fundamentals`, `mojo-c-ffi`, `net.mojoworking`, `mojo-cpu-profiling`, `mojo-debug-flow`, `mojo-async-rt`, `mojo-max-runtime-tuning`, `mojo-idiomatic-review`, `mojo-mix-new-project`
```
