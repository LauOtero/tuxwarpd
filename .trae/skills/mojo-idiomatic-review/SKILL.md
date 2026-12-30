---
name: mojo-idiomatic-review
description: Revisa código Mojo 1.3.0 puro contra las prácticas documentadas en mojolang.org antes de dar un cambio por finalizado. Cubre match/comptime match, guard, enum/union, comptime if/for, closures con lista de captura (legacy closures eliminadas), StringSpan inmutable, interior origins, Array y SIMD.length, punteros unsafe_* (eliminaciones 1.3), Optional.some/.none, find() → Optional[Int], IOError/IOErrorKind, FileHandle con ownership, ceildiv/clamp, naming 1.3 y eliminación de @parameter. Úsalo al revisar diffs, refactorizar o terminar cualquier cambio en archivos .mojo.
metadata:
  author: Tuxedo Team
---

<!--
Capa de corrección para el conocimiento preentrenado sobre revisión idiomática en Mojo 1.3.0.
Fuentes verificadas:
- https://mojolang.org/docs/manual/metaprogramming/comptime-evaluation.md
- https://mojolang.org/docs/manual/control-flow.md
- https://mojolang.org/docs/std/math/math/ceildiv.md y clamp.md
- https://mojolang.org/docs/std/utils/index_/IndexList.md
- Changelog de Mojo v1.0.0, v1.1.0, v1.2.0 y v1.3.0
- idiomatic-mojo.md y mojo-syntax (skill principal)
Las reglas sin fuente oficial se marcan como "guía del proyecto".
Mantener conciso. Compilar cada ejemplo antes de añadirlo.
-->

# Revisión idiomática de Mojo 1.3.0

Un diff que compila puede seguir usando formas que Mojo 1.x ha deprecado, renombrado o eliminado. Esta skill convierte la revisión en un flujo repetible: escanear el diff, localizar los patrones de la tabla, corregirlos y reportar qué cambió y qué se dejó con justificación.

## Cuándo usar esta skill

- Al terminar cualquier cambio en archivos `.mojo`.
- Al revisar un diff de Mojo, propio o ajeno.
- Al refactorizar código existente.
- Al migrar código de Mojo 1.0, 1.1 o 1.2 a 1.3.0.
- Antes de dar por buena una salida de agente sobre Mojo: los modelos preentrenados generan sintaxis obsoleta (especialmente `.Some`/`.None`, `find() == -1`, `ptr[i]`, `alloc[T](n)`, `String.capacity()`).

## Flujo de revisión

1. **Escanea el diff de arriba abajo** buscando los patrones de la tabla.
2. **Corrige antes de reportar.** Si un patrón es ambiguo, consulta la documentación enlazada o la skill `mojo-syntax`.
3. **Compila** (`mojo build` o `mojo run`) para verificar que el resultado compila.
4. **Reporta**: qué corregiste, qué dejaste con justificación y qué no pudiste verificar.

Un cambio Mojo no está terminado hasta que el diff se ha escaneado, el resultado compila y se ha reportado.

## Tabla de patrones

| Patrón a buscar | Forma correcta en 1.3.0 | Fuente |
|---|---|---|
| Declaración implícita (`x = 0` sin `var`) | `var x = 0` | Changelog 1.0 |
| `fn` | `def` | Changelog 1.1 |
| `alias` | `comptime` | Changelog 1.1 |
| `let x = ...` | `var x = ...` | Changelog 1.1 |
| `__comptime_assert` | `comptime assert` | Changelog 1.1 |
| `@parameter if` / `@parameter for` / closures con `@parameter` | `comptime if` / `comptime for`, y closures con lista de captura `{...}` | Changelog 1.1 y 1.3 |
| `@__parameter`, `@__copy_capture`, `@__move_capture`, efecto `capturing` | Lista de captura `{imm}` / `{var x}` / `{mut x}`; closure como valor | Changelog 1.3 |
| Cadena de `elif x == ...` sobre el mismo sujeto | `match` / `case` | Changelog 1.2 |
| `match` sobre un parámetro o valor `comptime` | `comptime match` | Changelog 1.2 |
| `match` sin `case _` sobre literales o `EnumLike` abierto | Añadir `case _` (warning en 1.3) | Changelog 1.3 |
| `comptime for` con cuerpo grande o muchas iteraciones | `for` de runtime; el desenrollado aumenta el código y el tiempo de compilación | Guía de comptime |
| `comptime if`/`comptime for` a nivel de módulo | Dentro de una función | Guía de comptime |
| `InlineArray[ElementType=..., size=N]` | `Array[T=..., length=N]` | Changelog 1.0 |
| `SIMD[dtype, size=N]` | `SIMD[dtype, length=N]` | Changelog 1.0 |
| `StringSlice`, `MutStringSpan`, `MutStringSlice` | `StringSpan` (inmutable). Las versiones mutables se eliminaron en 1.2; los alias se deprecaron en 1.3 | Changelog 1.2 y 1.3 |
| Mutar datos a través de un `StringSpan` | Reescribir con una `String` o un `List` | Changelog 1.2 |
| `ptr[i]` sobre un puntero crudo | `ptr.unsafe_offset(i)[]` o `ptr[unsafe_offset=i]` (eliminado en 1.3) | Changelog 1.3 |
| `p + i` / `p += i` | `p.unsafe_offset(i)` / `p = p.unsafe_offset(i)` (eliminados en 1.3) | Changelog 1.3 |
| `p.load()` / `p.store(v)` | `p.unsafe_load()` / `p.unsafe_store(v)` (eliminados en 1.3) | Changelog 1.3 |
| `p.init_pointee_move(v)` / `p.init_pointee_copy(v)` | `p.unsafe_write(v)` / `p.unsafe_write(copy=v)` (eliminados en 1.3) | Changelog 1.3 |
| `p.free()` | `dealloc(allocation^)` (eliminado en 1.3) | Changelog 1.3 |
| `memmove()` | `unsafe_memmove()` (eliminado en 1.3) | Changelog 1.3 |
| `UnsafePointer` (y alias legacy `MutUnsafePointer`/`ImmUnsafePointer`) | `Pointer`, `MutPointer`, `ImmPointer` (eliminados en 1.3 / 1.1) | Changelog 1.3 |
| `alloc[T](n)` | `alloc(Layout[T](length=n))` o `unsafe_alloc[T](n)` (eliminado en 1.3) | Changelog 1.3 |
| `Layout(count=)` / `Layout.count()` | `Layout[T](length=n)` / `len(layout)` (eliminado en 1.3) | Changelog 1.3 |
| `UnsafeAnyOrigin` o `MutAnyOrigin` implícito en parámetros | Origen concreto; si es imprescindible, `as_unsafe_any_origin()` explícito | Changelog 1.0 |
| `Span[Byte, origin_of(list)]` | `Span[Byte, _]` o `type_of(Span(list))` (interior origins, 1.3) | Changelog 1.3 |
| Retener `Span`/puntero/referencia a un `List` a través de `append` | No retener; usar `Span[_, _]` sin ligar o tomar `Span` como argumento (interior origins) | Changelog 1.3 |
| `ref i = opt.value(); opt = None; use(i)` | `guard case .some(x) = opt` | Changelog 1.3 |
| `s = "0" + s` | `var padded = "0" + s; s = padded^` (aliasing, 1.3) | Changelog 1.3 |
| `MaybeUninit` como `ImplicitlyCopyable` | `Copyable`; copiar con `.copy()` (1.3) | Changelog 1.3 |
| `Pointer(unsafe_from_address=0)` | `Optional[Pointer]` (aborta en 1.3) | Changelog 1.3 |
| `min(max(x, lo), hi)` | `clamp(x, lo, hi)` | Documentación de `std.math` |
| `(n + d - 1) // d` para dividir redondeando hacia arriba | `ceildiv(n, d)` | Documentación de `std.math` |
| `pow(base, exp)` para modular | `pow(base, exp, mod)` (1.3) | Changelog 1.3 |
| `SIMD.cast()` cuando el rango importa | `SIMD.try_cast()` (lanza `TryCastSIMDError`, 1.3) | Changelog 1.3 |
| `Int.MAX`, `UInt8.MIN`, `Float32.MAX_FINITE` | `Int.max`, `UInt8.min`, `Float32.max_finite` (1.3) | Changelog 1.3 |
| `TypeList.of` / `reflect[T].field["x"]` | `TypeList.Of` / `reflect[T].Field["x"]` (1.3) | Changelog 1.3 |
| `AddressSpace.SHARED` / `Ordering.SEQUENTIAL` | `.shared` / `.sequential` (1.3) | Changelog 1.3 |
| `ParameterList.size` | `ParameterList.length` (1.3) | Changelog 1.3 |
| `IsTriviallyCopyable[T]` / `IsTriviallyMovable[T]` / `IsTriviallyDeinitable[T]` | `is_trivially_copyable[T]` / `is_trivially_movable[T]` / `is_trivially_deinitable[T]` (1.3) | Changelog 1.3 |
| `__del__is_trivial` / `__move_ctor_is_trivial` / `__copy_ctor_is_trivial` | `__unsafe_is_trivially_deinitable` / `__unsafe_is_trivially_movable` / `__unsafe_is_trivially_copyable` (1.3) | Changelog 1.3 |
| `@explicit_destroy("msg")` | `not Deinitable else "msg"` o `Deinitable where cond else "msg"` (1.3) | Changelog 1.3 |
| `EnumLike` en el prelude | `from std.builtin._enum import EnumLike` (1.3) | Changelog 1.3 |
| `alloc`, `Layout`, `dealloc`, `OpaquePointer` sin import | `from std.memory import ...` (1.3) | Changelog 1.3 |
| `ImmutAnyOrigin` | `ImmAnyOrigin` (1.3) | Changelog 1.3 |
| `UntrackedOrigin` / `ImmUntrackedOrigin` / `MutUntrackedOrigin` | `UnsafeUntrackedOrigin` / `ImmUnsafeUntrackedOrigin` / `MutUnsafeUntrackedOrigin` (1.3; los antiguos siguen) | Changelog 1.3 |
| `OptionalPointer` / `OptionalMutPointer` / `OptionalImmPointer` | `Optional[Pointer[T, origin]]` (1.3) | Changelog 1.3 |
| `Tuple.element_types` / `VariadicPack.element_types` | `Ts` (1.1) | Changelog 1.1 |
| `Pointer.type` | `Pointer.T` (1.1) | Changelog 1.1 |
| `List.steal_data()` / `OwnedPointer.steal_data()` | `unsafe_take_allocation()` (1.3) | Changelog 1.3 |
| `OwnedPointer.take()` | `into_inner()` (1.3) | Changelog 1.3 |
| `Variant.take()` / `Variant.unsafe_take()` | `unwrap()` / `unsafe_unwrap()` (1.3) | Changelog 1.3 |
| `Atomic[DType.int64]` (o cualquier `Atomic[DType.*]`) | `Atomic[Int64]` / `Atomic[Float32]` (1.1) | Changelog 1.1 |
| `String.capacity()` / `String.reserve()` | `capacity_bytes()` / `reserve_bytes()` (1.3) | Changelog 1.3 |
| `String.isspace()` / `StringSpan.isspace()` | `is_ascii_whitespace()` (deprecado en 1.2) | Changelog 1.2 |
| `hash(ptr, len)` | `hash_bytes(ImmSpan[Byte])` (1.3) | Changelog 1.3 |
| `std.hashlib` | `std.hash` (1.2) | Changelog 1.2 |
| `std.builtin.simd` | `std.simd` (1.2) | Changelog 1.2 |
| `std.gpu` | `max.gpu` (privado desde 1.1) | Changelog 1.1 |
| `has_*_gpu_accelerator()` | `default_accelerator().is_*_gpu()` (1.3, `max.gpu.host`) o `CompilationTarget.is_*_gpu()` (1.2) | Changelog 1.2 y 1.3 |
| `std.sys.default_accelerator()` | `from max.gpu.host import default_accelerator` (1.3) | Changelog 1.3 |
| `std.sys.intrinsics.ballot()` | `max.gpu.primitives.warp.vote()` (1.3) | Changelog 1.3 |
| `readfirstlane()`/`sendmsg()`/`implicitarg_ptr()` en `std.sys.intrinsics` | `max.gpu.intrinsics` (1.3) | Changelog 1.3 |
| `as_immutable()` / `get_immutable()` | `as_imm()` (1.1) | Changelog 1.1 |
| `unsafe_ptr()` en `StringLiteral`/`CStringSpan`/`ArcPointer`/`OwnedPointer` | `ptr()` (1.1) | Changelog 1.1 |
| `CStringSlice` / `as_c_string_slice()` | `CStringSpan` / `as_c_string_span()` (1.1) | Changelog 1.1 |
| `Pointer.mut_cast()` | `unsafe_mut_cast()` o `MutPointer`/`ImmPointer` (1.1) | Changelog 1.1 |
| `Optional.Some` / `Optional.None` | `.some` / `.none` (sin alias; breaking 1.3) | Changelog 1.3 |
| `s.find(x) == -1` / `!= -1` / `>= 0` / `if s.find(x):` | `x in s` / `x not in s` / `if case .some(i) = s.find(x)` (semántica rota silenciosa en 1.3) | Changelog 1.3 |
| `ord(text)` sin `raises` | `ord` lanza si no es exactamente un codepoint (1.3) | Changelog 1.3 |
| `Codepoint.ord()` | `Codepoint(text)` (1.3) | Changelog 1.3 |
| `String(from_utf8=...)` sin `raises` | Lanza `UTF8Error`; `valid_up_to()` (1.3) | Changelog 1.3 |
| `FileHandle` como `Defaultable` | `Optional[FileHandle]` (1.3) | Changelog 1.3 |
| `f.close()` (no consume) | `f^.close()` (consume) (1.3) | Changelog 1.3 |
| `stdin` / `stdout` / `stderr` como `RawFileDescriptor` | `BorrowedFileDescriptor` (1.3) | Changelog 1.3 |
| `IOError` como `Error` genérico | `IOError` con `kind()` (enum abierto; `match` necesita `case _`) (1.3) | Changelog 1.3 |
| `except` único para varios errores | Múltiples `except T as e` + `except as e` final (1.3) | Changelog 1.3 |
| `Hasher` en `Dict`/`Set` | `HasherBuilder` (default `DefaultHashBuilder[DefaultHasher]`) (1.3) | Changelog 1.3 |
| `c_pid_t` como `Int` | `c_int` (32 bits; `waitpid` con `-1` ahora se compara bien) (1.3) | Changelog 1.3 |
| `c_char` siempre signed | Unsigned en Linux/ARM (AAPCS64), signed en x86-64/macOS (1.2) | Changelog 1.2 |
| `ConvertibleToPython` con constructores dedicados | Constructor único + `ConversionToPythonErrorType` (1.3) | Changelog 1.3 |
| `assert_raises` solo con tipo | `[T]`, `error=...`, `check=...` (1.3) | Changelog 1.3 |
| `bench_function[fn]()` (forma comptime) | `bench_function(fn)` (1.2) | Changelog 1.2 |
| `take_while[pred](items)` / `drop_while[pred](items)` / `map[func](items)` | `take_while(items, pred)` / `drop_while(items, pred)` / `map(items, func)` (1.3) | Changelog 1.3 |
| `span.binary_search_by[comp]()` | `span.binary_search_by(comp)` (1.3) | Changelog 1.3 |
| `PropTest().test[properties](strategy)` | `PropTest().test(strategy, properties)` (1.3) | Changelog 1.3 |
| `QuickBench.run(x, y, z)` (overloads 0-10 args) | `QuickBench.run(lambda () {x, y, z} -> T: ...)` (1.3) | Changelog 1.3 |
| `parallelize_over_rows` con `Index(4, 2)` | Tupla `(4, 2)` (1.3) | Changelog 1.3 |
| `partition` / `shuffle` con `IndexList` | Lanes como parámetros o `Array[SIMDLength, N]` (1.3) | Changelog 1.3 |
| `async` / `await` sin prefijo | `__async` / `__await` (warning; inestables) (1.2) | Changelog 1.2 |
| `if var x := ...` | Declarar `var x` antes, luego `if x := ...` (1.2) | Changelog 1.2 |
| `where (cond, "msg")` | `where cond else "msg"` (1.2) | Changelog 1.2 |
| `Trait where False` | `not Trait` (con motivo: `not Trait else "msg"`) (1.2) | Changelog 1.2 |
| `()` como tipo de tuple vacío | `Tuple[]` (1.2) | Changelog 1.2 |
| `enum` / `union` como identificadores | Keywords en 1.3; método sí puede llamarse `enum`/`union` | Changelog 1.3 |
| `__del__()` | `__deinit__()` | Changelog 1.0 |
| `Variant.take[T]()` | `Variant.unwrap[T]()` (1.3) | Changelog 1.3 |
| `IndexList` o `Index(...)` creados solo para pasar argumentos | Tupla `(m, n)` o `coord[1, 5]` (idiomatic-mojo §5) | `idiomatic-mojo.md` |
| `Int(block_idx.x)`, `Int(thread_idx.x)` | Los campos ya son `Int` (idiomatic-mojo §3) | `idiomatic-mojo.md` |
| `rebind` sin explicación | Eliminar si el tipo ya unifica; si no, justificar en un comentario | Guía del proyecto |
| Centinelas como `-1` para "sin valor" | `Optional[T]` | Guía del proyecto |
| Puertas de fabricante (`nvidia_gpu`) en un kernel genérico | `gpu_constraints = ["//:has_gpu"]`; gatea solo la parte vendor-specific con `comptime if is_nvidia_gpu()` | `idiomatic-mojo.md §14` |
| `List[Int](1, 2, 3)` | Literal `[1, 2, 3]` | `idiomatic-mojo.md §10` |
| `not Deinitable` sin motivo cuando el error importa | `not Deinitable else "msg"` | Changelog 1.2 |
| Notas de agente o comentarios que repiten el código en el fuente | Eliminarlos; los hacks llevan `TODO(<ticket>)` | Guía del proyecto |

## Reglas de uso

### `match` y `comptime match`

`match` compara un valor en tiempo de ejecución con patrones y ejecuta el primer caso que coincide. Si el sujeto es un parámetro o un valor `comptime`, usa `comptime match`, que se evalúa en compilación:

```mojo
def matmul_tile[m: Int, n: Int, k: Int]():
    comptime match (m, n, k):
        case (16, 16, 16):
            ...  # ruta optimizada
        case _:
            ...  # ruta genérica
```

Nunca uses `match` de runtime sobre parámetros.

En 1.3, un `match` sin `case _` sobre literales o sobre un `EnumLike` abierto emite **warning**. Añade `case _` o cubre el espacio de forma exhaustiva:

```mojo
# 1.3: warning si falta el catch-all
match dtype:
    case .float32:
        ...
    case _:
        ...
```

### `guard` (1.3)

`guard` sale temprano si una condición booleana o un patrón de caso no se cumple. El `else` **debe salir** (`return`/`raise`/`break`/`continue`). Los bindings del patrón exitoso permanecen en scope en el camino normal. Prefiérelo sobre `match` cuyo brazo `.none` solo sale, sobre `if case ... else: <exit>`, y sobre `if not opt: <exit>` seguido de `.value()`.

```mojo
def process(x: Optional[Int]) -> Int:
    guard case .some(v) = x else:
        return 0
    return v + 1                # v en scope, camino normal sin anidar
```

`comptime guard` refina tipos y conformidades en compilación:

```mojo
def f[T: AnyType]():
    comptime guard conforms_to(T, Deinitable) else:
        return
    # T es Deinitable aquí
```

### `enum` y `union` (1.3)

`enum` y `union` son **palabras clave** en 1.3. No los uses como identificadores (variable, parámetro, campo, caso, keyword arg, función libre, módulo); un método sí puede llamarse `enum` o `union` (`Set.union()`). Para un conjunto cerrado de casos sin payload, usa `enum`; para casos con datos, `union`. `EnumLike` struct es solo para enums abiertos (el respaldo puede tener valores sin nombre); en 1.3 sale del prelude:

```mojo
from std.builtin._enum import EnumLike
```

### `comptime for` y `comptime if`

- `comptime if` elimina la rama no activa de la compilación, lo que reduce el tamaño del binario.
- `comptime for` desenrolla el bucle en compilación. Úsalo solo con cuerpos pequeños y pocas iteraciones, porque aumenta el código generado.
- `comptime assert` y `comptime guard` van **dentro de una función**; a nivel de módulo no compilan.

### Closures

Los closures con lista de captura sustituyen a los closures con `@parameter`, que están **eliminados en 1.3** (junto con `@__parameter`, `@__copy_capture`, `@__move_capture` y el efecto `capturing`):

```mojo
def bench_add(mut b: Bencher) raises:
    @always_inline
    def call_fn() raises {var a, var c}:
        keep(a + c)
    b.iter(call_fn)
```

Un `{var x^}` transfiere propiedad al closure. Un closure con captura por valor `{var^}` es `Copyable` si todas sus capturas lo son (1.3). Solo una función o lambda `thin` puede ser un parámetro en tiempo de compilación. Los lambdas infieren tipos del contexto (1.3): `sort(list, lambda (a, b): a > b)`.

### Punteros y origen (eliminaciones 1.3)

Las operaciones que no comprueban límites o que alias-an memoria llevan el prefijo `unsafe_`. En 1.3, **`ptr[i]`, `p + i`, `p += i`, `p.load()`, `p.store(v)`, `p.init_pointee_move`, `p.init_pointee_copy`, `p.free()`, `memmove()`, `UnsafePointer` y `alloc[T](n)` están eliminados** (no solo deprecados):

```mojo
var value = ptr.unsafe_load()        # antes: ptr.load()
ptr.unsafe_store(value)              # antes: ptr.store(value)
var x = ptr[unsafe_offset=i]         # antes: ptr[i]
var p2 = ptr.unsafe_offset(i)        # antes: ptr + i
dealloc(allocation^)                  # antes: p.free()
unsafe_memmove(...)                   # antes: memmove()
```

`Pointer(unsafe_from_address=0)` **aborta** en CPU en todos los modos de build (1.3); usa `Optional[Pointer]` para representar null. `MaybeUninit` es `Copyable` (no `ImplicitlyCopyable`) en 1.3; copia con `.copy()`. `Layout` usa `length` (no `count`) y `len(layout)`.

### Interior origins (1.3)

Muchas APIs de stdlib devuelven referencias, spans, punteros e iteradores con **origen interior** del contenedor. Reasignar el contenedor o llamar a un método `mut self` los invalida; usarlos después es error de compilación. No retengas `Span`/puntero/referencia a un `List` a través de `append`; usa `Span[_, _]` sin ligar o toma `Span` como argumento. No hagas `s = "0" + s` (error de aliasing); usa variable temporal. No uses `ref i = opt.value(); opt = None; use(i)`; usa `guard case .some(x) = opt`.

### `StringSpan`

Desde 1.2 `StringSpan` es inmutable, y `MutStringSpan`, `MutStringSlice` y el parámetro `mut` de `StringSpan` no existen. Cualquier código que escribía a través de un span debe migrarse. En 1.3, `StringSlice`, `ImmStringSpan` e `ImmStringSlice` se deprecaron → `StringSpan`.

### `Optional`, `find`/`rfind` y trampas silenciosas (1.3)

`.Some`/`.None` → `.some`/`.none` (breaking sin alias). `find()`/`rfind()` devuelven `Optional[Int]`. `s.find(x) == -1` es **siempre False**, `!= -1` **siempre True**, `if s.find(x):` es True **solo si se encuentra**. Busca en el diff:

```mojo
# INCORRECTO en 1.3 (compila, semántica rota)
if line.find("=") == -1: ...
if line.find("=") != -1: ...
if line.find("="): ...
var eq = line.find("=")
if eq >= 0: ...

# CORRECTO
if "=" not in line: ...
if "=" in line: ...
if case .some(eq) = line.find("="):
    print(line[byte=:eq])
```

`ord(text)` y `Codepoint(text)` lanzan en runtime si `text` no es exactamente un codepoint; `String(from_utf8=...)` lanza `UTF8Error`. Marca las funciones con `raises`. `String.capacity()`/`reserve()` → `capacity_bytes()`/`reserve_bytes()`.

### `IOError`, `except` múltiple y `FileHandle` (1.3)

Para errores de E/S, `IOError` con `kind()`; `IOErrorKind` es un enum abierto (`match` necesita `case _`). Un `try` puede tener varios `except T as e` + un `except as e` final. `FileHandle` ya no es `Defaultable` y `close()` **consume** (`f^.close()`); usa `Optional[FileHandle]`. `stdin`/`stdout`/`stderr` son `BorrowedFileDescriptor`.

### Matemáticas

- `ceildiv(n, d)` sustituye a las fórmulas manuales de redondeo hacia arriba.
- `clamp(x, lo, hi)` sustituye a `min(max(...))`.
- Desde 1.2, muchas funciones de `std.math` (`atan`, `tan`, `cbrt`, `erfc`, `lgamma`, `log10`, `hypot`, funciones de Bessel) se implementan en Mojo para CPU y GPU. No conserves workarounds para esas funciones.
- 1.3: `pow(base, exp, mod)` está disponible para enteros hasta 64 bits. `SIMD.cast()` envuelve (wrap); `try_cast()` lanza `TryCastSIMDError` si algún lane está fuera de rango. `**` con exponente entero no trunca a 32 bits; `Int ** -1` aborta en runtime; `IntLiteral ** -IntLiteral` da float literal exacto. `divmod(x, 0.0)` devuelve `(inf, nan)`/`(-inf, nan)`/`(nan, nan)`. `!=` con NaN devuelve True; `Bool(NaN)` es True.

### Naming 1.3

Renombres de stdlib que aparecen en diffs:

| Antes | Ahora |
|---|---|
| `Int.MAX`, `UInt8.MIN`, `Float32.MAX_FINITE` | `Int.max`, `UInt8.min`, `Float32.max_finite` |
| `AddressSpace.SHARED`, `Ordering.SEQUENTIAL` | `AddressSpace.shared`, `Ordering.sequential` |
| `TypeList.of`, `reflect[T].field["x"]` | `TypeList.Of`, `reflect[T].Field["x"]` |
| `ParameterList.size` | `ParameterList.length` |
| `IsTriviallyCopyable[T]`, `IsTriviallyMovable[T]`, `IsTriviallyDeinitable[T]` | `is_trivially_copyable[T]`, `is_trivially_movable[T]`, `is_trivially_deinitable[T]` |
| `String.isspace()` | `is_ascii_whitespace()` |
| `String.capacity()`, `String.reserve()` | `String.capacity_bytes()`, `String.reserve_bytes()` |
| `Layout.count` | `Layout.length` |
| `Optional.Some`, `Optional.None` | `.some`, `.none` |
| `Hasher` en `Dict`/`Set` | `HasherBuilder` (default `DefaultHashBuilder[DefaultHasher]`) |

### Migración de tests

`mojo test` no existe; los tests se ejecutan con `mojo run`. En 1.3, `assert_raises` admite `[T]`, `error=...` y `check=...`; `assert_equal` compara un `Optional` con un valor plano y falla si está vacío.

```mojo
from std.testing import assert_raises

with assert_raises[ParseError]():
    raise ParseError(position=2)
with assert_raises(error=ParseError(position=2)):
    raise ParseError(position=2)
with assert_raises(check=lambda (e: ParseError) -> Bool: e.position == 2):
    raise ParseError(position=2)
```

## Prohibiciones

- No des un cambio por finalizado sin haber escaneado el diff contra la tabla.
- No uses `@parameter`, `@__parameter`, `@__copy_capture`, `@__move_capture` ni el efecto `capturing` (eliminados en 1.3); usa lista de captura `{imm}`/`{var x}`/`{mut x}` y closure como valor.
- No uses `match` de runtime sobre parámetros: usa `comptime match`.
- No mutes un `StringSpan`: no existe una forma mutable en 1.3.
- No indexes punteros crudos con `[i]`, ni uses `p + i`, `p.load()`, `p.store()`, `p.free()`, `memmove()`, `UnsafePointer`, `alloc[T](n)` (eliminados en 1.3).
- No uses `Layout(count=)` ni `Layout.count()` (eliminados en 1.3); `length`.
- No dejes `UnsafeAnyOrigin` ni `MutAnyOrigin` en parámetros de solo lectura sin justificación.
- No uses `Optional.Some`/`.None` (eliminados en 1.3, sin alias): `.some`/`.none`.
- No compares `String.find()`/`rfind()` con `-1` o `>= 0` ni uses `if s.find(x):` con la semántica antigua (roto silencioso en 1.3).
- No uses `ord(text)` ni `String(from_utf8=)` sin `raises` (lanzan en 1.3).
- No uses `FileHandle` como `Defaultable` ni `f.close()` sin `^` (1.3).
- No uses `stdin`/`stdout`/`stderr` como `RawFileDescriptor` (1.3: `BorrowedFileDescriptor`).
- No uses `IOError` sin `kind()` cuando necesites clasificar; `IOErrorKind` es enum abierto (`case _`).
- No uses `EnumLike` desde el prelude (1.3: `from std.builtin._enum import EnumLike`).
- No uses `alloc`, `Layout`, `dealloc`, `OpaquePointer` sin import (1.3: `from std.memory import ...`).
- No uses `enum`/`union` como identificadores (keywords en 1.3).
- No uses `int.types` ni `Int.MAX` etc. en lugar de `.max`/`.min`/`.max_finite` (1.3).
- No uses `String.capacity()`/`reserve()` ni `String.isspace()` (renombres 1.3/1.2).
- No uses `MaybeUninit` como `ImplicitlyCopyable` (1.3: `Copyable`, `.copy()`).
- No uses `Pointer(unsafe_from_address=0)` (aborta en 1.3); `Optional[Pointer]`.
- No retengas referencias a elementos de contenedores a través de mutaciones que reasignan (interior origins, 1.3).
- No uses `guard` con `else` que cae (1.3).
- No uses `match` sin `case _` sobre `EnumLike` abierto o literales (warning en 1.3).
- No uses `SIMD.cast()` cuando el rango importa (1.3: `try_cast()`).
- No uses `**` con exponente entero asumiendo truncado a 32 bits ni `divmod(x, 0.0)` esperando `(0.0, 0.0)` (1.3).
- No uses `!=` con NaN esperando False (1.3).
- No uses `Index(m, n)`/`IndexList` donde una tupla basta (idiomatic-mojo §5).
- No uses `Int(block_idx.x)` (idiomatic-mojo §3); el campo ya es `Int`.
- No uses `List[Int](1, 2, 3)` (idiomatic-mojo §10); literal `[1, 2, 3]`.
- No uses `rebind` sin justificar (idiomatic-mojo §7).
- No uses `async`/`await` sin prefijo (warning en 1.2+); `__async`/`__await` son inestables.

## Qué reportar

- **Patrones corregidos**, con su fuente.
- **Patrones dejados con justificación**, por ejemplo un `rebind` que sigue siendo necesario porque dos tipos no unifican, o un `comptime for` que se mantiene como bucle de runtime porque el desenrollado no compensa.
- **Partes no verificadas**: en especial las reglas de GPU (`thread_idx`, `block_idx`), que no he podido comprobar en la documentación.
- **Trampas silenciosas encontradas**: si el diff contenía `s.find(x) == -1`, `!= -1`, `if s.find(x):`, `divmod(x, 0.0)`, `**` con exponente entero grande, o `hash(-0.0)`, indícalo explícitamente aunque el código compile, porque el resultado cambia en 1.3.
```
