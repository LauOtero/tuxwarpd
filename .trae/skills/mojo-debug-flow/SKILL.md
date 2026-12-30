---
name: mojo-debug-flow
description: Flujo de diagnóstico y depuración para errores de compilación, tests o ejecución en Mojo 1.3.0 puro. Úsalo cuando mojo build, mojo run (tests con TestSuite) o el binario fallen, al interpretar símbolos mangleados con mojo demangle, al preparar una sesión con mojo debug (LLDB o VS Code), o al diagnosticar crashes, señales y errores de compilación (incluidos --max-expr-nesting-depth, --elaboration-stats, --parser-stats, --timing-json).
metadata:
  author: Tuxedo Team
---

<!--
Capa de corrección para el conocimiento preentrenado sobre depuración en Mojo 1.3.0.
Fuentes verificadas:
- https://mojolang.org/docs/cli/debug.md
- https://mojolang.org/docs/cli/demangle.md
- https://mojolang.org/docs/cli/precompile.md
- https://mojolang.org/docs/tools/debugging.md
- https://mojolang.org/docs/tools/testing.md
- Changelog de Mojo v1.0.0, v1.1.0, v1.2.0 y v1.3.0
Mantener conciso. Compilar cada ejemplo antes de añadirlo.
-->

# Flujo de depuración en Mojo 1.3.0

## Cuándo usar este skill

- `mojo build` falla con errores de compilación.
- `mojo run` falla: un test muestra `FAIL`, o el programa hace crash o lanza un error no capturado.
- Hay un stack trace con símbolos mangleados.
- Hay que preparar una sesión de depuración interactiva.
- El programa **crashea con una señal** (SIGSEGV, SIGABRT, SIGBUS) o el fallo aparece bajo un sanitizer.
- La **compilación** es anormalmente lenta o el compilador crashea / cuelga.

## Secuencia de diagnóstico

1. **Obtener el error completo.** Ejecuta el comando y lee toda la salida, sin truncar. Para una salida parseable:

   ```bash
   mojo build --diagnostic-format json src/main.mojo
   ```

   (`--diagnostic-format json` está documentado en `mojo precompile`; verifica que también lo acepte `mojo build` con `mojo build --help`.)

2. **Clasificar el error.**

   | Síntoma | Causa probable | Acción |
   |---|---|---|
   | Sintaxis rechazada tras actualizar a 1.x | Cambio de lenguaje documentado (ver tabla siguiente) | Aplicar la sustitución indicada |
   | Import no encontrado | Ruta o paquete incorrecto | Revisar `-I <ruta>` y la estructura con `__init__.mojo` |
   | Fallo en un test | Aserción fallida | Aislar con `--only` y corregir el test o el código |
   | Error al cargar un `.mojoc` | Compilador distinto del que lo generó | Recompilar con `mojo precompile` |
   | Error de enlazado | Librería o linker mal configurado | Revisar `-Xlinker` y `--lld-path` en la documentación de `mojo build` |
   | Crash con señal (SIGSEGV, SIGABRT, SIGBUS) | Bug de código, UB, corrupción de memoria | Compilar con `-O0 -g`, ejecutar bajo LLDB o sanitizer (ver "Crashes y señales") |
   | Compilador crashea o cuelga | Bug del compilador o código patológico | Reducir a un ejemplo mínimo; `--max-expr-nesting-depth`, `--elaboration-stats`, `--parser-stats` (ver "Diagnóstico de compilación") |
   | Compilación lenta | Cuello en comptime, parser o passes | `--elaboration-stats`, `--parser-stats`, `--mlir-timing`, `--llvm-timing` |
   | Error tras actualizar a 1.3 | `.Some`/`.None`, `find()` → `Optional[Int]`, `ord()` lanza, `FileHandle` ownership, interior origins | Ver "Cambios 1.3 que suelen provocar errores" |

3. **Si el error persiste, depurar.** Ver la sección "Depuración interactiva".

4. **Si hay símbolos mangleados**, desmangularlos con `mojo demangle`.

5. **Si el fallo está en un test**, corrígelo antes de volver a ejecutar el resto de la suite.

6. **Si el fallo es un crash con señal**, ver "Crashes y señales" (1.3): `mojo run` termina con la señal del programa, no con exit 1.

## Cambios de lenguaje que suelen provocar errores tras actualizar (1.0 → 1.3)

Verificados en el changelog de Mojo 1.0, 1.1, 1.2 y 1.3.

### Eliminados / renombrados en 1.0

| Error habitual | Sustitución |
|---|---|
| Variable sin `var` (aviso de declaración implícita) | Escribe `var x = 0` |
| `__del__()` | `__deinit__()` |
| `InlineArray[ElementType=..., size=N]` | `Array[T=..., length=N]` |
| `StringSlice` | `StringSpan` |
| `SIMD[dtype, size=N]` | `SIMD[dtype, length=N]` |
| `Variant.take[T]()` | `Variant.unwrap[T]()` |
| `import .foo` | `from . import foo` |
| `lst[0:100]` o `lst[:-1]` (ya no recortan ni admiten negativos) | Índices explícitos dentro del rango |
| `List.capacity` como campo | `List.capacity()` |
| Función llamada igual que una palabra reservada (`match`, `class`, ...) | Renombrar la función |
| `read` (convención) | `imm` |
| `borrowed` | `imm` |
| `inout` | `mut` |
| `owned` | `var` |
| `inout self` en `__init__` | `out self` |
| `__copyinit__(inout self, existing: Self)` | `__init__(out self, *, copy: Self)` |
| `__moveinit__(inout self, owned existing: Self)` | `__init__(out self, *, deinit move: Self)` |
| `@value` | `@fieldwise_init` + conformidad explícita |
| `Stringable` / `__str__` | `Writable` / `write_to` |
| `from collections import ...` | `from std.collections import ...` |
| `from memory import ...` | `from std.memory import ...` |
| `from sys import ...` | `from std.sys import ...` |
| `from os import ...` | `from std.os import ...` |
| `from pathlib import ...` | `from std.pathlib import ...` |
| `constrained(cond, msg)` | `comptime assert cond, msg` |
| `DynamicVector[T]` | `List[T]` |
| `InlinedFixedVector[T, N]` | `Array[T, N]` |
| `UnsafePointer[T, O]` | `Pointer[T, O]` |
| `MutUnsafePointer` / `ImmUnsafePointer` | `MutPointer` / `ImmPointer` |
| `OptionalUnsafePointer`, `OptionalPointer` | `Optional[Pointer[T, origin]]` |
| `@register_passable("trivial")` | Trait `TrivialRegisterPassable` |
| `@register_passable` | Trait `RegisterPassable` |

### Eliminados / renombrados en 1.1

| Error habitual | Sustitución |
|---|---|
| `fn` | `def` (eliminada en 1.1; error de parseo duro) |
| `alias X = ...` | `comptime X = ...` |
| `__comptime_assert` | `comptime assert` |
| `@parameter if` / `@parameter for` | `comptime if` / `comptime for` |
| `let x = ...` | `var x = ...` |
| `InlineArray` (re-export) | `Array` |
| `ImmutSpan` | `ImmSpan` |
| `String.as_string_slice()` | `StringSpan(s)` |
| `String.set_byte_length()` | eliminado |
| `ConditionalType` / `std.utils.type_functions` | `T if cond else U` |
| `trait_downcast()` | `conforms_to` + `where`/`comptime assert` |
| `Atomic[DType.float32]` | `Atomic[Float32]` |
| `benchmark.run[func]()` | `run(f)` |
| `.mojopkg` | `.mojoc` |
| `b64decode[validate=False]` | siempre valida |
| `std.gpu` (privado) | `max.gpu` |
| `std.runtime.asyncrt` (privado) | `std.runtime` para `initialize_runtime` / `parallelism_level` |
| `AnyCoroutine`, `Coroutine`, `RaisingCoroutine` (prelude) | privados |
| `Pointer.mut_cast()` | `unsafe_mut_cast()` o `MutPointer`/`ImmPointer` |
| `CStringSlice` / `as_c_string_slice()` | `CStringSpan` / `as_c_string_span()` |
| `unsafe_ptr()` en `StringLiteral`/`CStringSpan`/`ArcPointer`/`OwnedPointer` | `ptr()` |
| `as_immutable()` / `get_immutable()` | `as_imm()` |
| `Tuple.element_types` / `VariadicPack.element_types` | `Ts` |
| `TypeList.any_satisfies()` / `all_satisfies()` | `any()` / `all()` |
| `Pointer.type` | `Pointer.T` |
| `List.steal_data()` / `OwnedPointer.steal_data()` | `unsafe_take_allocation()` |
| `OwnedPointer.take()` | `into_inner()` |
| `Variant.take()` / `unsafe_take()` | `unwrap()` / `unsafe_unwrap()` |

### Eliminados / renombrados en 1.2

| Error habitual | Sustitución |
|---|---|
| `async` / `await` sin prefijo | `__async` / `__await` (siguen funcionando con aviso) |
| `if var id := map.get(...)` | Declarar antes: `var id: Optional[Int]` y luego `if id := map.get(...)` |
| `where (cond, "msg")` | `where cond else "msg"` |
| `Trait where False` | `not Trait` (con motivo: `not Trait else "msg"`) |
| `isspace()` | `is_ascii_whitespace()` |
| `std.hashlib` | `std.hash` |
| `std.builtin.simd` | `std.simd` |
| `()` como tipo de tuple vacío | `Tuple[]` |
| `has_nvidia_gpu_accelerator()` / `has_amd_gpu_accelerator()` / `has_apple_gpu_accelerator()` | `default_accelerator().is_*_gpu()` o `CompilationTarget.is_*_gpu()` |
| `Coord.inner_product()` / `CoordLike.sum()` | eliminados |
| `MutStringSpan` / `StringSpan(mut=...)` | `StringSpan` inmutable |
| `hash(ptr, len)` | `hash_bytes(ImmSpan[Byte])` |
| `big_endian=True` | `endian=.big` |
| `is_big_endian()` / `is_little_endian()` | `Endian.native()` |
| `UnsafeMaybeUninit` | `MaybeUninit` |
| `FileDescriptor` (crudo) | `RawFileDescriptor` |
| `Layout(count=)` / `Layout.count()` | `length` |
| `String.isspace()` (deprecado) | `is_ascii_whitespace()` |
| `bench_function[fn]()` (forma comptime) | `bench_function(fn)` |
| `take_while[pred](items)` / `drop_while[pred](items)` / `map[func](items)` | `take_while(items, pred)` / `drop_while(items, pred)` / `map(items, func)` |
| `span.binary_search_by[comp]()` | `span.binary_search_by(comp)` |
| `PropTest().test[properties](strategy)` | `PropTest().test(strategy, properties)` |

### Eliminados / renombrados en 1.3

| Error habitual | Sustitución |
|---|---|
| `Optional.Some` / `Optional.None` | `.some` / `.none` (sin alias; breaking) |
| `Int.MAX` / `UInt8.MIN` / `Float32.MAX_FINITE` | `Int.max` / `UInt8.min` / `Float32.max_finite` |
| `TypeList.of` / `reflect[T].field["x"]` | `TypeList.Of` / `reflect[T].Field["x"]` |
| `AddressSpace.SHARED` / `Ordering.SEQUENTIAL` | `.shared` / `.sequential` |
| `ParameterList.size` | `ParameterList.length` |
| `IsTriviallyCopyable[T]` / `IsTriviallyMovable[T]` / `IsTriviallyDeinitable[T]` | `is_trivially_copyable[T]` / `is_trivially_movable[T]` / `is_trivially_deinitable[T]` |
| `String.find()` / `rfind()` comparados con `-1` o `>= 0` | `x in s` / `x not in s` / `if case .some(i) = s.find(x)` (ver aviso abajo) |
| `if s.find(x):` (semántica antigua) | `if x in s:` o `if case .some(i) = s.find(x):` |
| `ord(text)` sin `raises` | `ord` lanza si no es exactamente un codepoint |
| `Codepoint.ord()` | `Codepoint(text)` |
| `String(from_utf8=...)` sin `raises` | lanza `UTF8Error`; `valid_up_to()` |
| `String.capacity()` / `String.reserve()` | `capacity_bytes()` / `reserve_bytes()` |
| `FileHandle` como `Defaultable` | `Optional[FileHandle]` |
| `f.close()` (no consume) | `f^.close()` (consume) |
| `stdin` / `stdout` / `stderr` como `RawFileDescriptor` | `BorrowedFileDescriptor` |
| `IOError` como `Error` genérico | `IOError` con `kind()` (enum abierto; `match` necesita `case _`) |
| `Hasher` en `Dict`/`Set` | `HasherBuilder` (default `DefaultHashBuilder[DefaultHasher]`) |
| `Ptr[i]`, `p + i`, `p += i` | `p.unsafe_offset(i)[]` / `p.unsafe_offset(i)` |
| `p.load()` / `p.store(v)` | `p.unsafe_load()` / `p.unsafe_store(v)` |
| `p.init_pointee_move(v)` / `p.init_pointee_copy(v)` | `p.unsafe_write(v)` / `p.unsafe_write(copy=v)` |
| `p.free()` | `dealloc(allocation^)` |
| `memmove()` | `unsafe_memmove()` |
| `alloc[T](n)` | `alloc(Layout[T](length=n))` o `unsafe_alloc[T](n)` |
| `UnsafePointer` (alias eliminado) | `Pointer` |
| `OpaquePointer`, `alloc`, `Layout`, `dealloc` sin import | `from std.memory import ...` |
| `EnumLike` en el prelude | `from std.builtin._enum import EnumLike` |
| `MaybeUninit` como `ImplicitlyCopyable` | `Copyable`; `.copy()` explícito |
| `Pointer(unsafe_from_address=0)` | aborta en CPU; `Optional[Pointer]` |
| `@explicit_destroy("msg")` | `not Deinitable else "msg"` o `Deinitable where cond else "msg"` |
| `__del__is_trivial` / `__move_ctor_is_trivial` / `__copy_ctor_is_trivial` | `__unsafe_is_trivially_deinitable` / `__unsafe_is_trivially_movable` / `__unsafe_is_trivially_copyable` |
| `StringSlice` / `ImmStringSpan` / `ImmStringSlice` | `StringSpan` |
| `ImmutAnyOrigin` | `ImmAnyOrigin` |
| `UntrackedOrigin` / `ImmUntrackedOrigin` / `MutUntrackedOrigin` | `UnsafeUntrackedOrigin` / `ImmUnsafeUntrackedOrigin` / `MutUnsafeUntrackedOrigin` (antiguos siguen) |
| `OptionalPointer` / `OptionalMutPointer` / `OptionalImmPointer` | `Optional[Pointer[T, origin]]` |
| `Span[Byte, origin_of(list)]` | `Span[Byte, _]` o `type_of(Span(list))` |
| `s = "0" + s` | error de aliasing; `var padded = "0" + s; s = padded^` |
| `ref i = opt.value(); opt = None; use(i)` | error; `guard case .some(x) = opt` |
| `@parameter`, `@__parameter`, `@__copy_capture`, `@__move_capture`, efecto `capturing` | lista de captura `{imm}`/`{var x}`/`{mut x}` y closure como valor |
| `Tuple.element_types` / `VariadicPack.element_types` | `Ts` |
| `Pointer.type` | `Pointer.T` |
| `Sized` en `Layout`/`ManagedAllocation` | ahora conforman (no rompe) |
| `c_pid_t` como `Int` | `c_int` (32 bits; `waitpid` con `-1` ahora se compara bien) |
| `c_char` siempre signed | unsigned en Linux/ARM (1.2) |
| `SIMD.cast()` cuando el rango importa | `try_cast()` lanza `TryCastSIMDError` |
| `pow(base, exp)` para modular | `pow(base, exp, mod)` |
| `**` con exponente entero | no trunca; `Int ** -1` aborta en runtime; `IntLiteral ** -IntLiteral` da float literal |
| `divmod(x, 0.0)` esperando `(0.0, 0.0)` | `(inf, nan)` / `(-inf, nan)` / `(nan, nan)` |
| `!=` con NaN esperando False | devuelve True; `Bool(NaN)` es True |
| `enum` / `union` como identificadores | keywords en 1.3; método sí puede llamarse `enum`/`union` |
| `@export` con `abi("C")` | `abi(.c)` preferido (sigue funcionando) |
| `external_call` sin `num_fixed_args` en variádicas | comportamiento indefinido |

### Trampas silenciosas en 1.3 (compilan pero dan resultado incorrecto)

Si tras actualizar el programa no crashea pero **da resultados incorrectos sin error de compilación**, busca en el código:

| Patrón | Por qué falla en 1.3 |
|---|---|
| `s.find(x) == -1` | Siempre False: `-1` convierte implícitamente a `Optional[Int]` |
| `s.find(x) != -1` | Siempre True |
| `var eq = s.find(x); if eq >= 0:` (guardado antes) | Ya no compila; si se guardó y se compara después, puede compilar con semántica distinta |
| `if s.find(x):` | Antes True cuando faltaba; ahora True solo si se encuentra |
| `divmod(x, 0.0)` | Antes `(0.0, 0.0)`, ahora `(inf, nan)`/`(nan, nan)` |
| `Float64(2.0) ** Int64(4294967296)` | Antes 1.0 (truncado), ahora `inf` |
| `n ** -1` con `n: Int` | Antes 0 silencioso, ahora aborta en runtime |
| `(-1)**-3` | Antes 0 o error, ahora `Float64(-1.0)` |
| `0 ** -1` | Antes 0, ahora `nan` |
| `hash(-0.0)` vs `hash(0.0)` | Antes distintos, ahora iguales (cambia `Dict`/`Set`) |
| `!=` con NaN | Antes False, ahora True |
| `Bool()` de NaN | Antes False, ahora True |
| `atanh`/`log`/`log1p`/`exp`/`sinh`/`cosh` f64 en rangos límite | Antes hasta 1e9 ulp de error, ahora correcto |
| `tanh` bfloat16/float16 | Antes hasta 70% mal, ahora correcto |
| `Float32`/`Float64` printing | Antes ~1/200 mal, ahora correcto |
| `cbrt(inf)` | Antes `Float32.MAX`, ahora `inf` |
| `log(inf)` | Antes `nan`, ahora `inf` |
| `Float32(1e-45)` | Antes 0, ahora subnormal mínimo |
| `Int(UInt32.MAX)` | Antes -1 por colisión de constantes, ahora 4294967295 |
| `atof("123456789012345678")` | Antes redondeo incorrecto, ahora correcto |
| `atol("9_ ")` | Antes 90, ahora lanza |
| `List.shrink()` con longitud negativa | Antes no abortaba, ahora aborta |
| `Deque` con 64+ elementos desde literal | Antes `len()` 0 y elementos perdidos, ahora correcto |
| `Span.reverse()` en longitudes 2, 5, 6 | Antes incorrecto, ahora correcto |
| `os.path.join("/", "a", "b")` | Antes `/ab`, ahora `/a/b` (1.1) |
| `os.stat()` en macOS `st_mode`/nanosegundos | Antes valores incorrectos, ahora correctos (1.1) |
| `Counter.most_common(n)` con `n` grande | Antes abortaba, ahora devuelve todos |
| `input()` sin newline final / en pipe | Antes perdía último char / EOF, ahora correcto |
| `Process.run()` con args en runtime | Antes copias o memoria liberada, ahora correcto |
| `String.split("")` con separador vacío | Antes slice fuera de rango, ahora correcto |
| `String.upper()`/`lower()` con Unicode especial | Antes no aplicaba todos los mapeos, ahora sí |
| `String.splitlines()` con tab | Antes rompía línea, ahora no |
| `base64.b64decode()` longitud no divisible por 4 | Antes leía fuera del input, ahora lanza |
| `b64decode()` con whitespace ASCII | Antes no ignoraba, ahora sí |
| `String.find("", start=2)` | Antes 0, ahora 2 (1.3) |
| `FileHandle.read_bytes()` > 2 GiB en macOS | Antes abortaba, ahora funciona |
| `Path.read_bytes()` errores | Ahora incluyen la ruta del fichero |
| `TemporaryDirectory` con symlinks | Antes fallaba al borrar, ahora los borra |
| `BitSet[0]` con `set_all()` | Antes len 64, ahora 0 |
| `BitSet.set()` con índice negativo | Antes accedía fuera del set, ahora aborta |
| `IntervalTree.search()` | Antes perdía intervalos solapados, ahora correcto |
| `String.isspace()` | Deprecado; `is_ascii_whitespace()` |
| `span.binary_search_by[comp]()` | Forma comptime; usar `span.binary_search_by(comp)` |

Si el error no aparece en las tablas, consulta la referencia del lenguaje en `https://mojolang.org/docs/reference.md` o el changelog completo de la versión.

## Interpretar símbolos mangleados

```bash
mojo demangle _mojo_mangled_symbol_name
# o desde la entrada estándar:
cat stack.txt | mojo demangle
```

Desmangular todos los símbolos del stack trace antes de interpretarlo. No hacerlo a mano.

## Depuración interactiva

`mojo debug` compila el archivo con `-O0` y `--debug-level=full` por defecto, y abre LLDB:

```bash
mojo debug main.mojo                  # compila y depura en LLDB
mojo debug --vscode main.mojo         # lo mismo, en VS Code (con la extensión Mojo activa)
mojo debug -D DEBUG_ME main.mojo      # define DEBUG_ME para el código condicional
mojo debug --pid <PID>                # adjunta a un proceso en ejecución
```

**1.3:** `mojo debug` ahora reenvía `--target-cpu` y `--target-accelerator` al programa que ejecuta (antes se aceptaban y se ignoraban). Útil para depurar en una CPU/GPU distinta a la del host.

Para depurar un binario ya compilado, compílalo con `mojo build -O0 -g` y luego ejecuta `mojo debug <binario>`.

Puntos de parada desde el código:

```mojo
from std.sys import is_defined

def check(value: Int):
    if value < 0:
        breakpoint()  # detiene la depuración aquí

    comptime if is_defined["DEBUG_ME"]():
        breakpoint()  # solo presente si se define DEBUG_ME con -D
```

Las aserciones de `std.testing` también disparan el depurador, igual que `breakpoint()`.

En VS Code, el breakpoint "Mojo Raise" (desde la vista Run and Debug) detiene la ejecución en cada `raise`.

Limitaciones:

- LLDB no soporta código GPU. Para GPU en NVIDIA, usa `--cuda-gdb`.
- Los breakpoints condicionales por expresión no están soportados; sí los de conteo de aciertos y los logpoints.
- **1.3:** el crash report de macOS se suprime por defecto bajo `mojo run` (ver "Crashes y señales"); si depuras en macOS con `mojo run` y necesitas el report, activa `MODULAR_DEBUG=macos-crash-report`.

## Tests

Los tests se ejecutan con `mojo run`, no con un subcomando `mojo test`:

```bash
mojo run test_my_module.mojo                       # todos los tests
mojo run test_my_module.mojo --only test_inc_one   # aislar un test
mojo run test_my_module.mojo --skip-all            # solo listar
```

Un test fallido aparece como `FAIL` con el mensaje de la aserción, y el resumen final indica cuántos han fallado. Para depurar un test concreto, usa `mojo debug test_my_module.mojo` y detén la ejecución con `breakpoint()` dentro del test.

**1.3: `assert_raises` ampliado** (útil para tests que lanzan):

```mojo
from std.testing import assert_raises

# Solo tipo
with assert_raises[ParseError]():
    raise ParseError(position=2)

# Tipo y valor (Equatable)
with assert_raises(error=ParseError(position=2)):
    raise ParseError(position=2)

# Tipo y predicado (no necesita Equatable)
with assert_raises(check=lambda (e: ParseError) -> Bool: e.position == 2):
    raise ParseError(position=2)
```

Un error que no coincide se propaga fuera del `with`. `assert_equal()` (1.3) compara un `Optional` con un valor plano y falla si el `Optional` está vacío.

**1.3: `__functions_in_module()`** (usado por `TestSuite.discover_tests()`) tiene un fix de crash que podía aparecer o desaparecer tras editar un fichero de test. Si `discover_tests` crasheaba de forma intermitente en 1.2, prueba en 1.3.

## Crashes y señales (1.3)

**Señal del programa:** cuando un programa ejecutado con `mojo run` crashea, `mojo` ahora termina con **la señal del programa** (SIGSEGV, SIGABRT, SIGBUS) en lugar de exit 1. El caller ve qué señal terminó el programa; útil para `perf`, sanitizers y scripts de CI que distinguen crash de error de ejecución.

**Crash reports de macOS:** un programa Mojo que crashea (con `mojo build` o `mojo run`) ya **no deja** un crash report en `~/Library/Logs/DiagnosticReports`. Bajo `mojo run`, el report se llamaba `mojo` y no contenía frames del programa. Para recuperarlo, activa `max-debug.macos-crash-report`, p. ej. con `MODULAR_DEBUG=macos-crash-report` o `MODULAR_MAX_DEBUG_MACOS_CRASH_REPORT=true`.

**Sanitizers (1.3):** `mojo build --sanitize thread` ya no aborta antes de `main()`, y ThreadSanitizer ya no reporta falsas carreras en el runtime de Mojo (#7252). Si tenías un `SIGABRT` antes de `main()` con `--sanitize thread` en 1.2, desaparece en 1.3.

**Fork bajo `mojo run` (1.3):** cuando un programa ejecutado con `mojo run` hace fork y el hijo retorna de `main()`, ya no hay crash (`SIGABRT` en macOS, #7545). El hijo sale con el resultado del programa sin ejecutar el teardown del compilador.

**Crash de `mojo run` que ya no reporta a Modular:** un programa que crashea bajo `mojo run` ya no hace que `mojo` envíe un crash report de sí mismo a Modular.

**Uninitialized-read check (1.2):** `MOJO_STDLIB_SIMD_UNINIT_CHECK=report` imprime el diagnóstico de lectura no inicializada pero sigue ejecutando, para enumerar todos los sitios infractores en una sola corrida en lugar de abortar en el primero. Apple GPUs (que no pueden imprimir el diagnóstico) siguen haciendo trap. El comportamiento por defecto (abortar) no cambia.

## Diagnóstico de compilación (1.1/1.3)

Opciones ocultas (`--help-hidden` para listarlas):

### Tiempos de MLIR y LLVM (1.1)

```bash
mojo build --mlir-timing app.mojo            # cada pass/análisis de MLIR (tree por defecto)
mojo build --mlir-timing --mlir-timing-display=list app.mojo  # agregado por pass
mojo build --llvm-timing app.mojo            # cada pass de LLVM; fija 1 thread
```

- `--mlir-timing-display=tree` (por defecto) anida por pipeline; `list` agrega por nombre de pass y ordena por tiempo total.
- `--llvm-timing` **fija el compile a un solo thread** (sobreescribe `--num-threads`) porque los timers de LLVM son globales y no thread-safe. Mide el trabajo de LLVM, no el coste real de un build paralelo.
- Passes servidos de la caché **no se ejecutan**: una caché caliente reporta poco y un object cache hit deja el report de LLVM vacío. Apunta `MODULAR_CACHE_DIR` a un directorio vacío para medir un pipeline completo.

### Elaboración comptime (1.3)

```bash
mojo build --elaboration-stats app.mojo      # oculto
```

Lista cada `comptime for` con su conteo de iteraciones y las operaciones que produjeron sus iteraciones desenrolladas. También lista las llamadas que la evaluación comptime hizo al intérprete, sumadas por función y por call site, con sus cache hits y el CPU gastado interpretando. El report tiene una parte por pipeline que elaboró: host y cada target acelerador.

### Parser (1.3)

```bash
mojo build --parser-stats app.mojo           # oculto
```

Reporta el tiempo que el parser gasta resolviendo cada declaración. El tiempo de cada declaración excluye las resoluciones que causó, así que los tiempos suman el tiempo total de parse.

### Salida JSON y a fichero (1.1/1.3)

```bash
mojo build --mlir-timing --timing-json app.mojo            # JSON a stderr
mojo build --mlir-timing --timing-file=timing.txt app.mojo # a fichero
```

- `--timing-json` y `--timing-file` son independientes: los reports de texto pueden ir a un fichero y el JSON a stderr.
- **1.3:** `--timing-json` también emite `--elaboration-stats` bajo una clave `elaboration`. `--timing-file` escribe la elaboración a fichero igual que los timings.
- El JSON es un objeto por comando: `{ "mlir": {...}, "llvm": {...}, "elaboration": {...} }` según lo que el comando pidió. Un comando que pide JSON sin timing escribe `{}`.

### Límite de anidamiento de expresiones (1.3)

Expresiones profundamente anidadas (miles de paréntesis o una suma generada con miles de términos) **ya no crashean** el compilador ni el language server con stack overflow. El compilador reporta un error a partir de **1000 niveles** de anidamiento; `--max-expr-nesting-depth` cambia el límite. Si tu código o un script de generación produce expresiones más profundas, ajusta el límite o reescribe.

### Opciones CLI que se ignoraban (1.3)

Corregido en 1.3 (#6919, #7511):

- `mojo debug` reenvía `--target-cpu` y `--target-accelerator`.
- `mojo run` maneja `--print-effective-target`, `--print-supported-targets`, `--print-supported-cpus`, `--print-supported-accelerators`.
- `mojo precompile` honra `--warn-on-unstable-apis`.
- `--march` y `--mcpu` ahora **sí** fijan la CPU y features para codegen (antes se ignoraban). Si un binario crashea o da resultados incorrectos solo bajo `--march=native` o un `--mcpu` específico, en 1.3 el código generado es para esa CPU; verifica.

### Otros fixes de compilación relevantes para depurar (1.3)

Si tenías un crash de compilador en 1.2 que desaparece en 1.3, o uno que solo aparece en 1.3, mira:

- Crash de compilador al compilar con `--debug-level full` de forma intermitente ("concretized parameter expression in attribute is null") — fix.
- Crash de compilador que ocultaba un `comptime assert` fallido — fix.
- Crash de compilador al pasar el mismo valor a más de un argumento de una llamada — fix.
- Crash de compilador con un ciclo de llamadas que no compila — fix.
- Crash de compilador en ramas `if`/`match` que ejecutan un loop y luego salen con `break`/`continue`/`return` — fix.
- Crash de compilador al hacer `await` de una corrutina que lanza — fix.
- Crash de compilador con `struct` que contiene campo de tipo parámetro de función — fix.
- Crash de compilador con método de trait que toma parámetro comptime cuyo tipo es struct con parámetros dependientes — fix.
- Crash de compilador con struct que se contiene por valor a través de wrapper genérico — fix; ahora reporta error y sugiere puntero.
- Crash de compilador en `match` sobre `EnumLike` cuyo `_enum_case_names` no se puede evaluar — fix.
- Crash de compilador al imprimir un origen que viene de un miembro comptime de trait — fix.
- Crash de compilador en rango de diagnóstico fuera del fichero — fix.
- Crash de compilador al aplicar lista vacía de parámetros a declaración comptime paramétrica — fix.
- Crash de compilador en patrones de tupla sobre `Tuple[*Ts]` genérico — fix.
- Crash de compilador al usar trait de usuario como tipo variádico — fix.
- Crash de compilador con `breakpoint()` en un `except` con debug info — fix.
- Crash de compilador al compilar un paquete precompilado con nombre de salida distinto o `--namespace` — fix.

Si el compilador **cuelga** (no crashea), en 1.3 hay fixes para: `for` loop anidado con asignación a variable declarada en el loop externo (lifetime checking); struct que se contiene por valor a través de wrapper genérico; `to_layout_tensor()` con layout anidado; paquete que se resuelve recursivamente.

## Precompilación y `.mojoc` (1.1/1.3)

```bash
mojo precompile my_pkg/            # genera my_pkg.mojoc
mojo precompile --namespace foo.bar pkg  # 1.3: namespace embebido
```

- **1.3:** `--namespace` embebe un namespace en el paquete. Un paquete `pkg` construido con `--namespace foo.bar` debe colocarse en `foo/bar/pkg.mojoc` e importarse como `foo.bar.pkg`. Mientras precompila, el paquete puede referirse a sí mismo como `pkg` y como `foo.bar.pkg`; ambos resuelven al source.
- **1.3:** `mojo precompile` honra `--warn-on-unstable-apis`.
- **1.3:** importar un paquete `.mojoc` desde un namespace si se precompiló con ese namespace.
- **1.3:** `mojo doc` acepta `--namespace`; `mojo doc` en paquetes `.mojoc` se ha corregido (antes crasheaba con warnings en docstrings o reportaba un "invalid redefinition" espurio).
- **1.3:** `mojo precompile` de stdlib y kernel packages ~1.21x más rápido con output idéntico.

Si un error de carga de `.mojoc` aparece tras actualizar, recompila el paquete con `mojo precompile` de la versión actual.

## Orden de herramientas por fase

| Fase | Comando | Propósito |
|---|---|---|
| Compilación | `mojo build` | Obtener el error exacto |
| Compilación (diagnóstico) | `mojo build --mlir-timing` / `--llvm-timing` / `--elaboration-stats` / `--parser-stats` (1.1/1.3) | Ver dónde se va el tiempo de compilación |
| Compilación (límites) | `--max-expr-nesting-depth=<N>` (1.3) | Subir el límite de 1000 niveles de anidamiento |
| Precompilación | `mojo precompile` / `mojo precompile --namespace ...` (1.3) | Generar un `.mojoc` de un paquete |
| Tests | `mojo run` + `TestSuite` | Ejecutar y aislar tests |
| Diagnóstico | `mojo demangle` | Leer símbolos mangleados |
| Depuración | `mojo debug` | Sesión interactiva en LLDB o VS Code |
| Depuración GPU | `--cuda-gdb` (NVIDIA) | Alternativa a LLDB en código GPU |
| Crashes | `mojo build -O0 -g` + LLDB / `--sanitize thread` (1.3) | Crash reports, señales, sanitizers |
| Compilación lenta | `--timing-json` / `--timing-file` (1.1/1.3) | Salida parseable o a fichero |
| Silenciar caché para medir | `MODULAR_CACHE_DIR=<vacío>` | Pipeline completo en perfiles de compilación |
| Crash report macOS | `MODULAR_DEBUG=macos-crash-report` (1.3) | Recuperar crash report de macOS |

## Prohibiciones

- No modifiques código sin leer el error completo de `mojo build`.
- No dependas de `mojo test`: ese subcomando no existe en Mojo 1.3.
- No asumas que `mojo debug` solo genera un script: abre una sesión interactiva.
- No desmangules símbolos a mano: usa `mojo demangle`.
- No intentes depurar código GPU con LLDB: usa `--cuda-gdb`.
- No uses `mojo build --debug`: no existe; usa `-g0`/`-g1`/`-g2` / `--debug-level`.
- No uses `--llvm-timing` esperando un timing paralelo: fija 1 thread.
- No esperes timings con la caché caliente: apunta `MODULAR_CACHE_DIR` a un directorio vacío.
- No uses `--elaboration-stats` o `--parser-stats` sin `--help-hidden`: están ocultos.
- No uses `Optional.Some` / `.None`: `.some` / `.none` (1.3, sin alias).
- No compares `String.find()` / `rfind()` con `-1` o `>= 0` (1.3): `in`, `not in`, o `if case .some(i) = s.find(x)`.
- No uses `if s.find(x):` con la semántica antigua (1.3): `if x in s:` o `if case .some(i) = s.find(x):`.
- No uses `ord(text)` sin `raises` (1.3): lanza si no es exactamente un codepoint.
- No uses `String(from_utf8=)` sin `raises` (1.3): lanza `UTF8Error`.
- No uses `FileHandle` como `Defaultable` ni `close()` sin `^` (1.3): `Optional[FileHandle]`, `f^.close()`.
- No uses `stdin`/`stdout`/`stderr` como `RawFileDescriptor` (1.3): `BorrowedFileDescriptor`.
- No uses `IOError` sin `kind()` si necesitas clasificar (1.3): `e.kind()` con `match` y `case _` (enum abierto).
- No uses `ptr[i]`, `p + i`, `p.load()`/`store()` (1.3): `unsafe_offset`, `unsafe_load`/`unsafe_store`.
- No uses `p.free()`, `memmove()`, `UnsafePointer` (1.3): `dealloc(allocation^)`, `unsafe_memmove()`, `Pointer`.
- No uses `alloc[T](n)` (1.3): `alloc(Layout[T](length=n))` o `List`.
- No uses `Layout(count=)` / `Layout.count()` (1.3): `length`.
- No uses `MaybeUninit` como `ImplicitlyCopyable` (1.3): `Copyable`, `.copy()`.
- No uses `Pointer(unsafe_from_address=0)` (aborta en 1.3): `Optional[Pointer]`.
- No uses `Atomic[DType.int64]` (1.1): `Atomic[Int64]`.
- No uses `String.capacity()`/`reserve()` (1.3): `capacity_bytes()`/`reserve_bytes()`.
- No uses `String.isspace()` (1.2): `is_ascii_whitespace()`.
- No uses `std.hashlib` (1.2): `std.hash`.
- No uses `std.builtin.simd` (1.2): `std.simd`.
- No uses `std.gpu` (1.1): `max.gpu`.
- No uses `has_*_gpu_accelerator()` (1.2): `default_accelerator().is_*_gpu()` o `CompilationTarget.is_*_gpu()`.
- No uses `__del__is_trivial` etc. (1.3): `__unsafe_is_trivially_*`.
- No uses `@explicit_destroy("msg")` (1.3): `not Deinitable else "msg"` o `Deinitable where cond else "msg"`.
- No uses `Int.MAX`/`UInt8.MIN`/`Float32.MAX_FINITE` (1.3): `Int.max`/`UInt8.min`/`Float32.max_finite`.
- No uses `TypeList.of`/`reflect[T].field` (1.3): `TypeList.Of`/`reflect[T].Field`.
- No uses `ParameterList.size` (1.3): `ParameterList.length`.
- No uses `IsTriviallyCopyable[T]` (1.3): `is_trivially_copyable[T]`.
- No uses `EnumLike` desde el prelude (1.3): `from std.builtin._enum import EnumLike`.
- No uses `alloc`, `Layout`, `dealloc`, `OpaquePointer` sin import (1.3): `from std.memory import ...`.
- No uses `StringSlice`/`ImmStringSpan`/`ImmStringSlice` (1.3): `StringSpan`.
- No uses `ImmutAnyOrigin` (1.3): `ImmAnyOrigin`.
- No uses `UntrackedOrigin`/`ImmUntrackedOrigin`/`MutUntrackedOrigin` (1.3): `UnsafeUntrackedOrigin`/`ImmUnsafeUntrackedOrigin`/`MutUnsafeUntrackedOrigin`.
- No uses `OptionalPointer`/`OptionalMutPointer`/`OptionalImmPointer` (1.3): `Optional[Pointer[T, origin]]`.
- No uses `enum`/`union` como identificadores (keywords en 1.3).
- No uses `()` como tipo de tuple vacío (1.2): `Tuple[]`.
- No uses `if var x := ...` (roto en 1.2): declara `var` antes.
- No uses `async`/`await` en producción (warning en 1.2+): `__async`/`__await` (también inestables).
- No uses legacy closures (`@__parameter`, `@__copy_capture`, `@__move_capture`, efecto `capturing`; eliminadas en 1.3): lista de captura `{imm}`/`{var x}`/`{mut x}` y closure como valor.
- No uses `fn`, `alias`, `let`, `@parameter if/for` (eliminados en 1.1): `def`, `comptime`, `var`, `comptime if/for`.
- No uses `s = "0" + s` (error de aliasing en 1.3): variable temporal.
- No retengas `Span`/puntero/referencia a un `List` a través de `append` (interior origins, 1.3): error de compilación.
- No uses `ref i = opt.value(); opt = None; use(i)` (error en 1.3): `guard case .some(x) = opt`.
- No uses `guard` con `else` que cae (1.3): debe salir.
- No uses `match` sin `case _` sobre `EnumLike` abierto o literales (1.3: warning).
- No uses `SIMD.cast()` cuando el rango importa (1.3): `try_cast()` lanza `TryCastSIMDError`.
- No uses `pow(base, exp)` para modular (1.3): `pow(base, exp, mod)`.
- No uses `**` con exponente entero asumiendo truncado a 32 bits (1.3): no trunca; `Int ** -1` aborta en runtime.
- No uses `divmod(x, 0.0)` esperando `(0.0, 0.0)` (1.3): `(inf, nan)`/`(-inf, nan)`/`(nan, nan)`.
- No uses `!=` con NaN esperando False (1.3): devuelve True; `Bool(NaN)` es True.
- No uses `Index(m, n)`/`IndexList` donde una tupla basta (idiomatic-mojo §5): `(m, n)`.
- No uses `Int(block_idx.x)` (idiomatic-mojo §3): ya es `Int`.
- No uses `List[Int](1, 2, 3)` (idiomatic-mojo §10): literal `[1, 2, 3]`.
- No uses `rebind` sin justificar (idiomatic-mojo §7): elimina cada `rebind` que añadas.

## Notas de migración 1.2 → 1.3

| Cambio 1.3 | Impacto en depuración |
|---|---|
| `mojo run` termina con la señal del programa al crashear | El caller ve SIGSEGV/SIGABRT/SIGBUS en vez de exit 1 |
| Crash reports de macOS suprimidos por defecto | `MODULAR_DEBUG=macos-crash-report` o `MODULAR_MAX_DEBUG_MACOS_CRASH_REPORT=true` para recuperarlos |
| `mojo debug` reenvía `--target-cpu` / `--target-accelerator` | Antes se ignoraban; ahora el programa se ejecuta con el target pedido |
| `mojo run` maneja `--print-effective-target`, `--print-supported-targets`, `--print-supported-cpus`, `--print-supported-accelerators` | Útiles para diagnosticar target |
| `mojo precompile` honra `--warn-on-unstable-apis` | Antes se ignoraba |
| `--march` y `--mcpu` ahora sí fijan codegen | Si un binario crashea solo bajo `--march=native`, en 1.3 el código es para esa CPU |
| `--sanitize thread` no aborta antes de `main()` | Fix #7252; TSan ya no reporta falsas carreras del runtime |
| Fork bajo `mojo run` no crashea el hijo | Fix #7545 (SIGABRT en macOS) |
| `mojo run` que crashea no reporta a Modular | Sin telemetría de crash del compilador |
| `--max-expr-nesting-depth` (oculto) | Límite de 1000 niveles de anidamiento; antes stack overflow |
| `--elaboration-stats` (oculto) | Perfila elaboración comptime (`comptime for`, llamadas al intérprete) |
| `--parser-stats` (oculto) | Perfila el parser por declaración |
| `--timing-json` incluye `elaboration` | El JSON puede tener `mlir`, `llvm`, `elaboration` |
| `mojo precompile --namespace` | Namespace embebido; afecta al import path del `.mojoc` |
| `mojo doc --namespace` | Documenta paquetes con namespace |
| `mojo doc` en `.mojoc` arreglado | Antes crasheaba o reportaba redefinición espuria |
| `assert_raises` ampliado | `[T]`, `error=...`, `check=...` |
| `assert_equal` con `Optional` | Compara `Optional` con valor plano; falla si vacío |
| `__functions_in_module()` fix | Crash intermitente de `discover_tests` arreglado |
| `Optional.Some`/`.None` → `.some`/`.none` | Breaking sin alias; actualiza `match`/`if case` |
| `find()`/`rfind()` → `Optional[Int]` | `== -1` silenciosamente roto; `if s.find(x):` cambia de significado |
| `ord()`/`Codepoint(s)` lanzan | `raises` obligatorio en runtime |
| `String(from_utf8=)` lanza `UTF8Error` | `raises` obligatorio; `valid_up_to()` |
| `FileHandle` no `Defaultable`, `close()` consume | `Optional[FileHandle]`, `f^.close()` |
| `stdin`/`stdout`/`stderr` → `BorrowedFileDescriptor` | `print(file=...)` acepta `FileHandle`/`FileDescriptor` |
| `IOError`/`IOErrorKind` | Errores de E/S con `kind()`; enum abierto (`case _`) |
| `ptr[i]`, `p + i`, `p.load()`/`store()` eliminados | `unsafe_offset`, `unsafe_load`/`unsafe_store` |
| `p.free()`, `memmove()`, `UnsafePointer` eliminados | `dealloc(allocation^)`, `unsafe_memmove()`, `Pointer` |
| `alloc[T](n)` eliminado | `alloc(Layout[T](length=n))` o `List` |
| `Layout.count` → `length` | `Layout[T](length=n)`, `len(layout)` |
| `MaybeUninit` Copyable (no `ImplicitlyCopyable`) | `.copy()` explícito |
| `Pointer(unsafe_from_address=0)` aborta | `Optional[Pointer]` |
| `String.capacity()`/`reserve()` → `capacity_bytes()`/`reserve_bytes()` | Renombres |
| `String.isspace()` → `is_ascii_whitespace()` (1.2) | Renombre |
| `std.hashlib` → `std.hash` (1.2) | Renombre |
| `std.builtin.simd` → `std.simd` (1.2) | Renombre |
| `std.gpu` privado (1.1) | `max.gpu` |
| `has_*_gpu_accelerator()` eliminado (1.2) | `default_accelerator().is_*_gpu()` o `CompilationTarget.is_*_gpu()` |
| `Atomic[DType.int64]` → `Atomic[Int64]` (1.1) | Renombre |
| `Int.MAX`/`UInt8.MIN`/`Float32.MAX_FINITE` → `.max`/`.min`/`.max_finite` | Renombres |
| `TypeList.of`/`reflect[T].field` → `Of`/`Field` | Renombres |
| `ParameterList.size` → `length` | Renombre |
| `IsTriviallyCopyable[T]` → `is_trivially_copyable[T]` | Renombre |
| `__del__is_trivial` etc. → `__unsafe_is_trivially_*` | Renombres |
| `@explicit_destroy("msg")` deprecado | `not Deinitable else "msg"` o `Deinitable where cond else "msg"` |
| `Hasher` en `Dict`/`Set` → `HasherBuilder` | Renombre |
| `EnumLike` fuera del prelude | `from std.builtin._enum import EnumLike` |
| `alloc`/`Layout`/`dealloc`/`OpaquePointer` fuera del prelude | `from std.memory import ...` |
| `StringSlice`/`ImmStringSpan`/`ImmStringSlice` → `StringSpan` | Renombres |
| `ImmutAnyOrigin` → `ImmAnyOrigin` | Renombre |
| `UntrackedOrigin` etc. → `UnsafeUntrackedOrigin` etc. | Renombres (antiguos siguen) |
| `OptionalPointer` etc. → `Optional[Pointer[...]]` | Renombres |
| `enum`/`union` keywords | No usar como identificadores |
| `()` como tipo → `Tuple[]` | Renombre |
| `if var x := ...` roto | Declarar `var` antes |
| `async`/`await` warning | `__async`/`__await` (inestables) |
| `SIMD.cast()` vs `try_cast()` | `try_cast()` lanza `TryCastSIMDError` |
| `pow(base, exp, mod)` | Disponible |
| `**` con exponente entero | No trunca; `Int ** -1` aborta |
| `divmod(x, 0.0)` | `(inf, nan)`/`(-inf, nan)`/`(nan, nan)` |
| `!=` con NaN | Devuelve True; `Bool(NaN)` es True |
| `s = "0" + s` | Error de aliasing; variable temporal |
| `ref i = opt.value(); opt = None` | Error; `guard case .some(x) = opt` |
| `guard` | Early exits con bindings en scope |
| `match` sin `case _` sobre `EnumLike` abierto | Warning |
| `Index(m, n)`/`IndexList` donde tupla basta | `(m, n)` |
| `Int(block_idx.x)` | Ya es `Int` |
| `List[Int](1, 2, 3)` | Literal `[1, 2, 3]` |
| `rebind` sin justificar | Eliminar |
| Legacy closures (`@__parameter`, etc.) | Lista de captura `{...}` y closure como valor |
| `@parameter if/for` eliminado | `comptime if/for` |
| `fn`/`alias`/`let` eliminados | `def`/`comptime`/`var` |
| `parallelize` con `raises` | Captura dentro del closure; `sync_parallelize` aborta |
| `parallelize_over_rows` con `Index` | Tupla `(4, 2)` |
| `Span[Byte, origin_of(list)]` | `Span[Byte, _]` o `type_of(Span(list))` |
| `ThreadSanitizer` abort antes de `main()` | Fix #7252 |
| Compilador crashea o cuelga con loops/recursión/traits | Múltiples fixes en 1.3 (ver "Diagnóstico de compilación") |
| Compilación más rápida (1.2/1.3) | Si perfiles compilación, verifica la versión; `jemalloc` en 1.2, 1.75x-7.34x en 1.3 |
```
