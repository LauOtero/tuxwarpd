---
name: mojo-c-ffi
description: Llama a bibliotecas C desde Mojo 1.3.0 con std.ffi. Cubre external_call, CStringSpan, OwnedDLHandle, tipos C (c_int, c_char, c_pid_t, c_size_t), funciones variádicas, carga dinámica de bibliotecas, abi(.c)/abi("C"), C ABI fixes de 1.3, y external_call en comptime con --interpreter-libs. Usa esta skill cuando necesites BLAS, CUDA, libc o cualquier API C nativa.
metadata:
  author: Tuxedo Team
---

# C FFI en Mojo 1.3.0

`std.ffi` proporciona la interfaz para llamar a código C y cargar bibliotecas dinámicas. Mojo emite una llamada nativa directa, sin capa de traducción ni overhead de runtime: una llamada C desde Mojo corre tan rápido como C escrito a mano.

## Llamar a funciones de libc con `external_call`

```mojo
from std.ffi import c_int, external_call

def main():
    var n = external_call["abs", c_int](c_int(-42))
    print(t"valor absoluto: {n == 42}")  # True
```

`external_call[callee, return_type, *types](*args)` resuelve el símbolo en tiempo de compilación e infiere los tipos de los argumentos.

**1.3:** `abi(.c)` es la forma preferida sobre `abi("C")`. Ambos siguen funcionando (`CallingConvention` convierte implícitamente desde los literales `"C"`, `"c"`, `"Mojo"`, `"mojo"`). El operando de `abi()` puede ser cualquier expresión comptime que pliegue a un valor concreto (p. ej. un alias `comptime`); no puede depender de un parámetro porque la convención de llamada es parte del tipo de función.

```mojo
# 1.3: preferido
@export("my_func")
def my_function(x: c_int) abi(.c) -> c_int:
    return x + 1

# Sigue funcionando
@export("my_func2")
def my_function2(x: c_int) abi("C") -> c_int:
    return x + 1
```

Para una función exportada que use la stdlib (p. ej. `List`, `String`), llama a `initialize_runtime()` al inicio (`from std.runtime import initialize_runtime`; en 1.1+ `std.runtime.asyncrt` es privado). En una `@export` función con `abi(.c)` los punteros usan orígenes untracked: `Pointer[T, MutUntrackedOrigin]` para salidas, `Pointer[T, ImmUntrackedOrigin]` para entradas (no `_`, que `enqueue_function` rechaza en kernels GPU).

## Tipos C portables

| Alias | Tipo Mojo | Notas |
|-------|-----------|-------|
| `c_int` | `Int32` | 32 bits en todos los targets de Mojo |
| `c_char` | `Scalar[_c_char_dtype()]` | Signedness depende del target: **unsigned en Linux/ARM (AAPCS64), signed en x86-64 Linux y macOS Apple silicon** (1.2) |
| `c_uchar` | `UInt8` | `unsigned char` |
| `c_long` | `Scalar[_c_long_dtype()]` | 64 bits en Linux/macOS, 32 en Windows |
| `c_size_t` | `UInt` | Tamaño de `size_t` |
| `c_pid_t` | `c_int` | **1.3:** antes `Int` (64 bits); ahora `c_int` (32 bits), coincidiendo con `pid_t` de 32 bits en Linux/macOS |
| `c_float` / `c_double` | `Float32` / `Float64` | — |

Usa siempre los alias de `std.ffi`; no asumas que `Int` es `c_int`.

**1.2 (`c_char`):** antes `c_char` era siempre signed, lo que podía enlazar una declaración FFI al tipo C incorrecto en Linux/ARM. Si comparas valores `c_char` numéricamente (no como texto ASCII), ten en cuenta la signitud del target.

**1.3 (`c_pid_t`):** si usas `waitpid`, `fork`, `getpid`, etc., `c_pid_t` es ahora `c_int`. Un `-1` devuelto por `waitpid()` antes se leía como un número positivo grande (al ser `Int` de 64 bits); ahora se lee como `-1`. Código que comprobaba `== -1` o `< 0` ahora funciona.

## Strings C: `CStringSpan`

`CStringSpan` representa una cadena terminada en `\0`. Convierte desde `String` con `as_c_string_span()`:

```mojo
from std.ffi import CStringSpan, c_char, external_call

def getenv_wrapper(name: CStringSpan) -> CStringSpan:
    return external_call["getenv", CStringSpan](name)
```

**1.1+:** `CStringSpan.unsafe_ptr()` → `CStringSpan.ptr()`. Igual para `StringLiteral.unsafe_ptr()` → `StringLiteral.ptr()`, `ArcPointer.unsafe_ptr()` → `ArcPointer.ptr()`, `OwnedPointer.unsafe_ptr()` → `OwnedPointer.ptr()`.

**1.3 (interior origins):** `String.as_c_string_span()`, `String.unsafe_ptr()`, `String.unsafe_ptr_mut()`, `StringSpan(string)` y `StringSpan` devuelven referencias con **origen interior** del `String`. Si mutas el `String` (reasignación, `+=`, `mut self`) mientras retienes el `CStringSpan`, el compilador rechaza el uso posterior. Para FFI el uso es inmediato (la llamada C ocurre antes de cualquier mutación), así que no es un problema en el patrón normal; solo evita retener el span a través de una mutación.

```mojo
# INCORRECTO — span retenido tras mutación del String
var s = String("hello")
var cs = s.as_c_string_span()
s += " world"
external_call["puts", c_int](cs)  # error: use of invalidated interior reference

# CORRECTO — usar antes de mutar
var s = String("hello")
external_call["puts", c_int](s.as_c_string_span())
s += " world"
```

Para convertir `CStringSpan` → `String`: `String(cs)` lee los bytes hasta `\0` (no valida UTF-8). Si necesitas validación UTF-8, usa `String(from_utf8=bytes)` que **lanza `UTF8Error`** (1.3); `UTF8Error.valid_up_to()` devuelve el índice del byte inválido.

## Funciones variádicas

Para `printf`/`snprintf`, pasa `num_fixed_args` con el número de argumentos fijos antes de `...`:

```mojo
from std.ffi import c_char, c_int, c_size_t, external_call

var buf = Array[c_char, 64](uninitialized=True)
var written = external_call["snprintf", c_int, num_fixed_args=3](
    buf.unsafe_ptr(),
    c_size_t(64),
    "score: %d/%d".as_c_string_span(),
    c_int(7),
    c_int(10),
)
```

Sin `num_fixed_args`, Mojo trata todos los argumentos como fijos.

**1.3 (C ABI fixes):** los argumentos variádicos ahora reciben las promociones por defecto de C: un `Float32` se pasa como `double`; los enteros más estrechos que `int` se sign- o zero-extienden. Antes podían pasarse sin promover (valor incorrecto en C). Código que antes parecía funcionar por accidente ahora es correcto; si tenías un workaround manual (`Float64(x)` en lugar de `Float32(x)` para un variádico), puedes quitarlo.

## Cargar bibliotecas dinámicas: `OwnedDLHandle`

```mojo
from std.ffi import OwnedDLHandle

def main() raises:
    var lib = OwnedDLHandle("libm.so")
    var sqrt = lib.get_function[Float64]("sqrt")
    print(sqrt(4.0))  # 2.0
```

`OwnedDLHandle` carga una `.so`/`.dylib`/`.dll` en runtime y permite obtener funciones por nombre. `get_function[T]` devuelve un callable del tipo `T`; si la forma abreviada `get_function[Float64]` no compila en tu caso, usa el tipo de función completo: `get_function[def(Float64) -> Float64]("sqrt")`.

**1.1+:** `OwnedDLHandle` conforma a `Boolable`. **1.3:** `OwnedDLHandle` que contiene un handle nulo ya no crashea al destruirse (fix 1.1). No hay cambios de API en 1.2-1.3.

## `external_call` en comptime con `--interpreter-libs` (1.3)

Código comptime puede llamar funciones de una shared library prebuilt a través de `external_call()`, ejecutando computación comptime cara como código compilado en lugar de en el intérprete comptime.

```bash
mojo run --interpreter-libs=path/to/libcompute.so main.mojo
```

```mojo
comptime result = external_call["compute", Int64](Int64(3), Int64(4))
```

Reglas:

- Carga la library con `--interpreter-libs=<ruta>` (repite la opción para cargar varias).
- Las funciones de la library pueden tomar **como máximo 6 argumentos** de tipo puntero o entero de 64 bits, y devolver un entero de 64 bits o nada.
- Los resultados de compilación se cachean por nombre y contenido de cada library; pon una versión en el nombre de la library y súbela cuando cambien sus dependencias.
- Experimental; el flag está oculto (`--help-hidden`).

## C ABI fixes en 1.3 (importante para FFI)

`external_call()` y las funciones `abi("C")`/`abi(.c)` recibieron correcciones de ABI C que hacen que el código C lea los valores correctos. Si antes tenías workarounds para ABI, revisa si siguen siendo necesarios:

| Fix 1.3 | Efecto |
|---------|--------|
| Variádicos: `Float32` → `double` | `printf("%f", Float32(1.5))` ahora pasa un double correcto |
| Enteros más estrechos que `int` se sign-/zero-extienden | `printf("%d", UInt8(5))` ahora pasa un int correcto |
| Structs vacíos no ocupan slot de argumento | ABI correcta para structs vacíos |
| Structs que no caben en registros restantes, unions y structs con padding final | Se pasan como C en x86-64 y arm64 (incluyendo aggregates float variádicos en macOS) |
| macOS arm64: struct C de 1-4 bytes en stack | No desplaza los argumentos siguientes |
| x86-64: struct C de hasta 16 bytes | Usa los mismos registros que C para miembros como arrays float, structs vacíos y campos SIMD enteros |
| Struct pasado por memoria a través de C ABI | No se libera la copia del argumento antes de que el callee la lea |

Si exportas desde una shared-lib (callee side) y consumes desde C, los mismos fixes aplican a la firma de tu función `abi(.c)`. Verifica que los tipos de argumento coincidan con C, especialmente structs de 1-4 bytes en macOS arm64 y `float` en variádicos.

## Cambios de punteros que afectan a FFI (1.3)

Los buffers de FFI usan `Pointer`, `Span`, `List`, `Array`, `Allocation`. En 1.3 cambiaron las APIs de puntero; actualiza el código:

| Antes (≤1.2) | Ahora (1.3) |
|--------------|-------------|
| `UnsafePointer` | `Pointer` |
| `MutUnsafePointer` / `ImmUnsafePointer` | `MutPointer` / `ImmPointer` |
| `OptionalUnsafePointer`, `OptionalPointer` | `Optional[Pointer[T, origin]]` (o `Optional[MutPointer[...]]` / `Optional[ImmPointer[...]]`) |
| `p[i]` | `p.unsafe_offset(i)[]` |
| `p + i` | `p.unsafe_offset(i)` |
| `p += i` | `p = p.unsafe_offset(i)` |
| `p.load()` / `p.store(v)` | `p.unsafe_load()` / `p.unsafe_store(v)` |
| `p.init_pointee_move(v)` / `p.init_pointee_copy(v)` | `p.unsafe_write(v)` / `p.unsafe_write(copy=v)` |
| `p.free()` | `dealloc(allocation^)` |
| `alloc[T](n)` | `alloc(Layout[T](length=n))` o `unsafe_alloc[T](n)` |
| `Layout(count=)` / `Layout.count()` | `Layout(length=)` / `len(layout)` |
| `memmove()` | `unsafe_memmove()` |
| `memcpy()`, `memset()`, `memset_zero()`, `uninit_move_n()`, `uninit_copy_n()`, `destroy_n()` | `unsafe_memcpy()`, `unsafe_memset()`, `unsafe_memset_zero()`, `unsafe_uninit_move_n()`, `unsafe_uninit_copy_n()`, `unsafe_destroy_n()` |
| `MaybeUninit` como `ImplicitlyCopyable` | `Copyable` (copiar con `.copy()`) |
| `Pointer(unsafe_from_address=0)` | aborta en CPU en todos los modos de build; usa `Optional[Pointer]` |
| `String.capacity()` / `reserve()` | `capacity_bytes()` / `reserve_bytes()` |

`alloc`, `Layout`, `dealloc`, `OpaquePointer` están **fuera del prelude** (1.3): `from std.memory import Layout, alloc, dealloc`. `MaybeUninit` se renombró desde `UnsafeMaybeUninit` (1.2).

Para `Array[c_char, 64](uninitialized=True)` como buffer de salida de C: sigue funcionando; `Array[T, N](fill_with=fn)` (1.1) es la alternativa si quieres inicializar. `buf.unsafe_ptr()` devuelve un `Pointer` con origen interior (1.3): si mutas `buf` (reasignación) mientras retienes el puntero, es error; para FFI el uso es inmediato.

## Anti-patrones

- **No uses `Int` donde la API C espera `c_int`**: usa los alias de `std.ffi`.
- **No pases `String` directamente a `external_call`**: convierte con `as_c_string_span()`.
- **No olvides `num_fixed_args` en variádicas**: el comportamiento es indefinido si lo omites.
- **No cargues la misma biblioteca repetidamente**: reutiliza el `OwnedDLHandle`.
- **No asumas que `c_long` es 64 bits**: en Windows es 32 bits.
- **No asumas que `c_char` es signed**: en Linux/ARM (AAPCS64) es unsigned (1.2).
- **No uses `c_pid_t` como `Int`**: es `c_int` (32 bits) desde 1.3; un `-1` de `waitpid` antes se leía como positivo grande.
- **No uses `CStringSpan.unsafe_ptr()`**: usa `.ptr()` (1.1).
- **No uses `String.from_utf8=` sin `raises`**: lanza `UTF8Error` (1.3).
- **No retengas `CStringSpan`/`Span`/puntero a través de una mutación del dueño**: interior origins (1.3).
- **No uses `s = "0" + s`**: error de aliasing (1.3); variable temporal.
- **No uses `ptr[i]`, `p + i`, `p.load()`/`store()`**: eliminados en 1.3; `unsafe_offset`, `unsafe_load`/`unsafe_store`.
- **No uses `p.free()`, `memmove()`, `UnsafePointer`**: eliminados en 1.3; `dealloc(allocation^)`, `unsafe_memmove()`, `Pointer`.
- **No uses `alloc[T](n)`**: eliminado en 1.3; `alloc(Layout[T](length=n))` o `List`.
- **No uses `Layout(count=)` / `Layout.count()`**: eliminado en 1.3; `length`.
- **No uses `MaybeUninit` como `ImplicitlyCopyable`**: `Copyable`, `.copy()` (1.3).
- **No uses `Pointer(unsafe_from_address=0)`**: aborta en 1.3; `Optional[Pointer]`.
- **No uses `Atomic[DType.int64]`**: `Atomic[Int64]` (1.1).
- **No uses `String.capacity()` / `reserve()`**: `capacity_bytes()` / `reserve_bytes()` (1.3).
- **No uses `s.find(x) == -1`, `!= -1`, `>= 0`, `if s.find(x):`**: semántica rota en 1.3; `in`, `not in`, o `if case .some(i) = s.find(x)`.
- **No uses `Optional.Some`/`.None`**: `.some`/`.none` (1.3, sin alias).
- **No uses `Int.MAX`/`UInt8.MIN`/`Float32.MAX_FINITE`**: `Int.max`/`UInt8.min`/`Float32.max_finite` (1.3).
- **No uses `AddressSpace.SHARED`/`Ordering.SEQUENTIAL`**: `.shared`/`.sequential` (1.3).
- **No uses `TypeList.of`/`reflect[T].field`**: `TypeList.Of`/`reflect[T].Field` (1.3).
- **No uses `ParameterList.size`**: `ParameterList.length` (1.3).
- **No uses `IsTriviallyCopyable[T]`**: `is_trivially_copyable[T]` (1.3).
- **No uses `String.isspace()`**: `is_ascii_whitespace()` (1.2).
- **No uses `std.hashlib`**: `std.hash` (1.2).
- **No uses `std.builtin.simd`**: `std.simd` (1.2).
- **No uses `std.gpu`**: `max.gpu` (1.1; `std.gpu` es privado).
- **No uses `has_*_gpu_accelerator()`**: `default_accelerator().is_*_gpu()` o `CompilationTarget.is_*_gpu()` (1.2).
- **No uses `__del__is_trivial` etc.**: `__unsafe_is_trivially_*` (1.3).
- **No uses `@explicit_destroy("msg")`**: `not Deinitable else "msg"` o `Deinitable where cond else "msg"` (1.3).
- **No uses `EnumLike` desde el prelude**: `from std.builtin._enum import EnumLike` (1.3).
- **No uses `alloc`, `Layout`, `dealloc`, `OpaquePointer` sin import**: `from std.memory import ...` (1.3).
- **No uses `StringSlice`/`ImmStringSpan`/`ImmStringSlice`**: `StringSpan` (1.3).
- **No uses `ImmutAnyOrigin`**: `ImmAnyOrigin` (1.3).
- **No uses `UntrackedOrigin`/`ImmUntrackedOrigin`/`MutUntrackedOrigin`**: `UnsafeUntrackedOrigin`/`ImmUnsafeUntrackedOrigin`/`MutUnsafeUntrackedOrigin` (1.3; los antiguos siguen).
- **No uses `enum`/`union` como identificadores**: keywords en 1.3.
- **No uses `()` como tipo de tuple vacío**: `Tuple[]` (1.2).
- **No uses `if var x := ...`**: declara `var` antes (1.2).
- **No uses `FileHandle` como `Defaultable` ni `close()` sin `^`**: `Optional[FileHandle]`, `f^.close()` (1.3).
- **No uses `stdin`/`stdout`/`stderr` como `RawFileDescriptor`**: `BorrowedFileDescriptor` (1.3).
- **No uses `IOError` sin `kind()`** si necesitas clasificar: `e.kind()` con `match` y `case _` (enum abierto, 1.3).
- **No uses `ConvertibleToPython` con constructores dedicados**: constructor único + `ConversionToPythonErrorType` (1.3).
- **No uses `SIMD.cast()` cuando el rango importa**: `try_cast()` lanza `TryCastSIMDError` (1.3).
- **No uses `pow(base, exp)` para modular**: `pow(base, exp, mod)` (1.3).
- **No uses `**` con exponente entero asumiendo truncado a 32 bits**: no trunca; `Int ** -1` aborta en runtime (1.3).
- **No uses `divmod(x, 0.0)` esperando `(0.0, 0.0)`**: `(inf, nan)`/`(-inf, nan)`/`(nan, nan)` (1.3).
- **No uses `!=` con NaN esperando False**: devuelve True; `Bool(NaN)` es True (1.3).
- **No uses `ref i = opt.value(); opt = None; use(i)`**: error; `guard case .some(x) = opt` (1.3).
- **No uses `guard` con `else` que cae**: debe salir (1.3).
- **No uses `match` sin `case _` sobre `EnumLike` abierto o literales**: warning (1.3).
- **No uses `async`/`await` en producción**: inestables; `__async`/`__await` también (1.2).
- **No uses `Index(m, n)` / `IndexList` donde una tupla basta**: `(m, n)` (idiomatic-mojo §5).
- **No uses `Int(block_idx.x)`**: ya es `Int` (idiomatic-mojo §3).
- **No uses `List[Int](1, 2, 3)`**: literal `[1, 2, 3]` (idiomatic-mojo §10).
- **No uses `rebind` sin justificar**: elimina cada `rebind` que añadas (idiomatic-mojo §7).
- **No uses `Span[Byte, origin_of(list)]`**: `Span[Byte, _]` o `type_of(Span(list))` (1.3).
- **No uses `Parallelize` con closures `raises`**: captura dentro del closure (1.2).
- **No uses `parallelize_over_rows` con `Index(4, 2)`**: tupla `(4, 2)` (1.3).

## Reglas prácticas

1. **Usa `std.ffi` para todo C**: `external_call`, `CStringSpan`, `OwnedDLHandle`.
2. **Convierte tipos explícitamente**: `c_int(-42)`, `c_size_t(64)`.
3. **Para BLAS/LAPACK**, declara los símbolos con `external_call` y pasa `Pointer[Float64]` a los buffers. Usa `ImmPointer[Float64, _]` para entradas y `MutPointer[Float64, _]` para salidas en firmas helper; `external_call` infiere el tipo del argumento.
4. **Para CUDA**, carga `libcudart.so` con `OwnedDLHandle` y obtén las funciones con `get_function`.
5. **Verifica el ABI**: los tipos C varían entre plataformas; usa los alias, no tipos fijos. `c_char` es unsigned en Linux/ARM, signed en x86-64/macOS; `c_long` es 32 bits en Windows; `c_pid_t` es `c_int` (1.3).
6. **Usa `abi(.c)` (1.3)** en funciones `@export` con ABI C; `abi("C")` sigue funcionando.
7. **Llama a `initialize_runtime()`** al inicio de una función `@export` que use la stdlib (`from std.runtime import initialize_runtime`; en 1.1+ `std.runtime.asyncrt` es privado).
8. **Para variádicas, pasa `num_fixed_args`**: sin él, Mojo trata todos los argumentos como fijos. Los variádicos ahora reciben promociones C correctas (1.3): `Float32` → `double`, enteros estrechos extendidos.
9. **Para `printf`/`snprintf` con `Float32`, confía en la promoción** (1.3); no envuelvas en `Float64(...)` salvo que quieras el tipo explícito.
10. **Usa `CStringSpan.ptr()`** (1.1+), no `unsafe_ptr()`.
11. **No retengas `CStringSpan` a través de una mutación del `String` dueño** (interior origins, 1.3); usa el span antes de mutar.
12. **Valida UTF-8 con `String(from_utf8=...)`** que lanza `UTF8Error` (1.3); `String(CStringSpan)` no valida.
13. **`String` → `CStringSpan`** con `as_c_string_span()`; `StringLiteral` → `CStringSpan` con `as_c_string_span()`.
14. **Punteros**: `UnsafePointer` eliminado; `Pointer` con `unsafe_load`/`unsafe_store`/`unsafe_offset` (1.3). `Optional[Pointer]` para nullable; `Pointer(unsafe_from_address=0)` aborta.
15. **Buffers**: `List` o `Array` en el lado Mojo; `alloc(Layout[T](length=n))` si necesitas `Allocation`; `dealloc(allocation^)` para liberar (1.3).
16. **`MaybeUninit`** es `Copyable` (no `ImplicitlyCopyable`) en 1.3; `.copy()` explícito.
17. **`Layout`** usa `length` (no `count`) y `Alignment` (1.2/1.3): `Layout[T, alignment=.of_bytes[64]()](length=n)`.
18. **`external_call` en comptime** con `--interpreter-libs` (1.3): hasta 6 args puntero/64-bit, retorno 64-bit o nada; cache por nombre+contenido de la library.
19. **`@export` con `abi(...)`**: `@export("name")` + `abi(.c)` (1.3) o `abi("C")`. En `@export` funciones con punteros, usa `MutUntrackedOrigin`/`ImmUntrackedOrigin` (no `_`, que `enqueue_function` rechaza en kernels GPU).
20. **Para BLAS con `Float32`**: no asumas que `c_float` es `Float32` en variádicos; en 1.3 se promociona a `double` automáticamente. Para pasar un `float` real (no variádico), usa `c_float` en la firma y `Float32(x)` como argumento.
21. **`c_char` para texto ASCII**: la signitud no importa para bytes ASCII; para datos numéricos, usa `c_uchar`/`UInt8` o `c_int`.
22. **`c_pid_t` (1.3)** es `c_int`; si comparas con `-1` o `< 0` ahora funciona correctamente.

## Notas de migración 1.2 → 1.3

| Cambio 1.3 | Impacto en C FFI |
|------------|------------------|
| C ABI fixes en `external_call()` y `abi("C")` | Variádicos promocionan `Float32` → `double`; enteros estrechos extendidos; structs vacíos sin slot; structs en registros x86-64/arm64; macOS arm64 stack structs 1-4 bytes; struct por memoria no se libera antes de que el callee lea |
| `abi(.c)` preferido sobre `abi("C")` | Actualiza `@export` functions; `abi("C")` sigue funcionando |
| `abi()` operand debe plegar a valor concreto | No puede depender de parámetro; sí de alias comptime |
| `external_call()` en comptime con `--interpreter-libs` | Nueva capacidad; hasta 6 args puntero/64-bit, retorno 64-bit o nada; cache por nombre+contenido |
| `c_pid_t` → `c_int` (32 bits) | `waitpid()` con `-1` ahora se compara correctamente |
| `c_char` unsigned en Linux/ARM (1.2) | Comparaciones numéricas de `c_char` cambian de signo en ARM |
| `CStringSpan.ptr()` (1.1) | `unsafe_ptr()` → `ptr()` |
| `ptr[i]`, `p + i`, `p.load()`/`store()` eliminados | `unsafe_offset`, `unsafe_load`/`unsafe_store` |
| `p.free()`, `memmove()`, `UnsafePointer` eliminados | `dealloc(allocation^)`, `unsafe_memmove()`, `Pointer` |
| `alloc[T](n)` eliminado | `alloc(Layout[T](length=n))` o `List` |
| `Layout.count` → `length` | `Layout[T](length=n)`, `len(layout)` |
| Interior origins en `as_c_string_span()`, `unsafe_ptr()` | No retengas el span/puntero a través de mutación del dueño |
| `MaybeUninit` Copyable (no `ImplicitlyCopyable`) | `.copy()` explícito |
| `Pointer(unsafe_from_address=0)` aborta | `Optional[Pointer]` para nullable |
| `String(from_utf8=)` lanza `UTF8Error` | `raises` obligatorio; `valid_up_to()` |
| `ord(text)` lanza | Si conviertes C string a codepoint, `raises` |
| `String.capacity()`/`reserve()` → `capacity_bytes()`/`reserve_bytes()` | Renombres |
| `s.find(x) == -1` roto | `in`, `not in`, o `if case .some(i) = s.find(x)` |
| `Optional.Some`/`.None` → `.some`/`.none` | Actualiza patrones |
| `EnumLike` fuera del prelude | `from std.builtin._enum import EnumLike` |
| `alloc`/`Layout`/`dealloc`/`OpaquePointer` fuera del prelude | `from std.memory import ...` |
| `StringSlice`/`ImmStringSpan`/`ImmStringSlice` → `StringSpan` | Renombres |
| `UntrackedOrigin` etc. → `UnsafeUntrackedOrigin` etc. | Renombres (antiguos siguen) |
| `ImmutAnyOrigin` → `ImmAnyOrigin` | Renombre |
| `OptionalPointer` etc. → `Optional[Pointer[...]]` | Renombres |
| `enum`/`union` keywords | No usar como identificadores |
| `()` como tipo → `Tuple[]` | Renombre |
| `if var x := ...` roto | Declarar `var` antes |
| `FileHandle` no `Defaultable`, `close()` consume | `Optional[FileHandle]`, `f^.close()` |
| `stdin`/`stdout`/`stderr` → `BorrowedFileDescriptor` | `print(file=...)` acepta `FileHandle`/`FileDescriptor` |
| `IOError`/`IOErrorKind` | Errores de E/S con `kind()`; enum abierto (`case _`) |
| `ConvertibleToPython` unificado | Constructor único + `ConversionToPythonErrorType` |
| `SIMD.cast()` vs `try_cast()` | `try_cast()` lanza `TryCastSIMDError` |
| `pow(base, exp, mod)` | Disponible |
| `**` con exponente entero | No trunca; `Int ** -1` aborta |
| `divmod(x, 0.0)` | `(inf, nan)`/`(-inf, nan)`/`(nan, nan)` |
| `!=` con NaN | Devuelve True; `Bool(NaN)` es True |
| `s = "0" + s` | Error de aliasing; variable temporal |
| `ref i = opt.value(); opt = None` | Error; `guard case .some(x) = opt` |
| `guard` | Early exits con bindings en scope |
| `match` sin `case _` sobre `EnumLike` abierto | Warning |
| `or_else` eager | Default costoso o que lanza → branch |
| `parallelize` con `raises` | Captura dentro del closure; `sync_parallelize` aborta |
| `parallelize_over_rows` con `Index` | Tupla `(4, 2)` |
| `IndexList` donde tupla basta | `(m, n)` |
| `rebind` sin justificar | Eliminar |
| `Index(m, n)` | `(m, n)` |
| `Int(block_idx.x)` | Ya es `Int` |
| `List[Int](1, 2, 3)` | Literal `[1, 2, 3]` |
| `Span[Byte, origin_of(list)]` | `Span[Byte, _]` o `type_of(Span(list))` |
| `async`/`await` warning | `__async`/`__await` (inestables) |
```