---
name: mojo-python-to-mojo-migration
description: Convierte archivos Python a código Mojo 1.3.0 recreando TODAS las funcionalidades del origen. Revisa los archivos Mojo existentes para detectar stubs, funciones vacías o funcionalidades faltantes e implementa todo lo que falte. Cubre las novedades de 1.3 (enum/union, guard, Optional.some/.none, find() → Optional[Int], ord()/String(from_utf8=) lanzan, FileHandle con ownership, IOError/IOErrorKind, interior origins, ConvertibleToPython unificado, Int.max, String.capacity_bytes, legacy closures eliminadas). Se activa con frases como "convierte todo de origen a destino", "migra Python a Mojo", "port this folder to Mojo", "convierte la carpeta a Mojo".
license: MIT
metadata:
  author: Tuxedo Team
---

# Migración Python → Mojo 1.3.0

Reescribe el 100% de las funcionalidades de los archivos `.py` de la carpeta origen a código Mojo 1.3.0 en la carpeta destino.

**Las rutas de origen y destino las proporciona el usuario al invocar la skill.** Si no las da, pídelas antes de empezar.

## ⛔ PROHIBICIONES ABSOLUTAS

Estas reglas son innegociables. Si las violas, la conversión está mal hecha.

1. **NO generes un script Python que haga la conversión.**
   Debes convertir los archivos TÚ MISMO, uno por uno, usando tus herramientas de escritura (`write`, `edit`, etc.). Un script de Python que emite texto no es una conversión: es un stub que no recrea ninguna funcionalidad.
2. **NO dejes stubs vacíos ni funciones con `pass` / `TODO`.**
   Cada función, método, clase y rama condicional del origen debe tener su implementación Mojo completa con la lógica real traducida.
3. **NO crees archivos con solo comentarios de referencia.**
   Un archivo que dice `# TODO: implementar` no es una migración. Es un marcador de posición. Si el origen tiene código, el destino debe tener código equivalente.
4. **NO uses `fn`.** Usa `def` siempre. `fn` está eliminado en Mojo 1.1+.
5. **NO uses `alias`.** Usa `comptime`.
6. **NO uses `borrowed`, `inout` ni `owned`.** Las convenciones actuales son `imm` (implícito), `mut`, `out`, `deinit` y `var`. `borrowed`, `inout` y `owned` fueron eliminados.
7. **NO uses `__copyinit__` ni `__moveinit__`.** Usa `__init__(out self, *, copy: Self)` y `__init__(out self, *, deinit move: Self)`.
8. **NO copies archivos `.py` como `.mojo`.** Los `.py` se reescriben en Mojo. Solo los recursos no-código (`.cfg`, `.json`, `.yaml`, imágenes, etc.) se copian tal cual.
9. **NO escribas código async en producción.** `__async` y `__await` existen pero el soporte de async está inestable; el código de migración no debe usarlos. Para paralelismo de CPU, usa `parallelize` (ver `mojo-parallelize`).
10. **NO uses `MutStringSpan` ni `MutStringSlice`.** Fueron eliminados en Mojo 1.2.0. `StringSpan` es siempre inmutable; para mutar, usa `String` o un `Span[Byte]` mutable.
11. **NO uses `hash(ptr, len)`.** Usa `hash_bytes()` (eliminado en 1.3).
12. **NO uses `ptr[i]`, `p + i`, `p += i`, `p.load()`, `p.store()`, `p.init_pointee_move`, `p.init_pointee_copy`, `p.free()`, `memmove()`, `UnsafePointer`, `alloc[T](n)`, `Layout.count`.** Todos eliminados en Mojo 1.3. Usa `unsafe_offset`, `unsafe_load`/`unsafe_store`, `unsafe_write`, `dealloc(allocation^)`, `unsafe_memmove()`, `Pointer`, `alloc(Layout[T](length=n))` o `List`, `Layout[T](length=n)`.
13. **NO uses `Optional.Some`/`Optional.None`.** Eliminados en Mojo 1.3 sin alias; usa `.some`/`.none`.
14. **NO compares `find()`/`rfind()` con `-1` ni uses `if s.find(x):`.** Semántica rota silenciosa en Mojo 1.3: `find()`/`rfind()` devuelven `Optional[Int]`. Usa `in`, `not in`, `if case .some(i) = s.find(x)`, o `guard case .some(i) = s.find(x) else: ...`.
15. **NO uses `ord(text)` ni `String(from_utf8=)` sin `raises`.** Ambos lanzan en Mojo 1.3 (`ord` si no es exactamente un codepoint; `from_utf8` con `UTF8Error`).
16. **NO uses `Int.MAX`, `UInt8.MIN`, `Float32.MAX_FINITE`.** Renombrados en 1.3 a `Int.max`, `UInt8.min`, `Float32.max_finite`.
17. **NO uses `TypeList.of`, `reflect[T].field`, `ParameterList.size`, `IsTriviallyCopyable[T]`, `__del__is_trivial`.** Renombrados en 1.3 a `TypeList.Of`, `reflect[T].Field`, `ParameterList.length`, `is_trivially_copyable[T]`, `__unsafe_is_trivially_deinitable`.
18. **NO uses `@explicit_destroy("msg")`.** Deprecado en 1.3; usa `not Deinitable else "msg"` o `Deinitable where cond else "msg"`.
19. **NO uses `EnumLike` desde el prelude.** Movido a `std.builtin._enum` en 1.3: `from std.builtin._enum import EnumLike`.
20. **NO uses `alloc`, `Layout`, `dealloc`, `OpaquePointer` sin import.** Fuera del prelude en 1.3: `from std.memory import Layout, alloc, dealloc`.
21. **NO uses `enum` ni `union` como identificadores.** Son keywords en 1.3; un método sí puede llamarse `enum`/`union` (`Set.union()`).
22. **NO uses `FileHandle` como `Defaultable` ni `f.close()` sin `^`.** En 1.3 `FileHandle` no es `Defaultable` y `close()` consume (`f^.close()`); usa `Optional[FileHandle]` si el fichero puede no estar abierto.
23. **NO uses `stdin`/`stdout`/`stderr` como `RawFileDescriptor`.** En 1.3 son `BorrowedFileDescriptor`.
24. **NO uses `MaybeUninit` como `ImplicitlyCopyable`.** En 1.3 es `Copyable`; copia con `.copy()`.
25. **NO uses `Pointer(unsafe_from_address=0)`.** Aborta en CPU en 1.3; usa `Optional[Pointer]` para representar null.
26. **NO uses `OptionalPointer`/`OptionalMutPointer`/`OptionalImmPointer`.** En 1.3 usa `Optional[Pointer[T, origin]]` (o `MutPointer`/`ImmPointer`).
27. **NO retengas `Span`/puntero/referencia a un `List` o `String` a través de una mutación.** Interior origins en 1.3: `append`, reasignación o método `mut self` los invalida; usarlos después es error de compilación.
28. **NO uses `s = "0" + s`.** Error de aliasing en 1.3; usa variable temporal: `var padded = "0" + s; s = padded^`.
29. **NO uses `ref i = opt.value(); opt = None; use(i)`.** Error en 1.3; usa `guard case .some(x) = opt`.
30. **NO uses `guard` con `else` que cae.** En 1.3 debe salir (`return`/`raise`/`break`/`continue`).
31. **NO uses `match` sin `case _` sobre `EnumLike` abierto o literales.** Emite warning en 1.3.
32. **NO uses legacy closures** (`@__parameter`, `@__copy_capture`, `@__move_capture`, efecto `capturing`). Eliminadas en 1.3; usa lista de captura `{imm}`/`{var x}`/`{mut x}` y closure como valor.
33. **NO uses `String.capacity()`/`reserve()`.** Renombrados en 1.3 a `capacity_bytes()`/`reserve_bytes()`.
34. **NO uses `String.isspace()`.** Renombrado en 1.2 a `is_ascii_whitespace()`.
35. **NO uses `std.hashlib`.** Renombrado en 1.2 a `std.hash`.
36. **NO uses `std.builtin.simd`.** Renombrado en 1.2 a `std.simd`.
37. **NO uses `std.gpu`.** Privado desde 1.1; usa `max.gpu`.
38. **NO uses `has_*_gpu_accelerator()`.** Eliminado en 1.2; usa `default_accelerator().is_*_gpu()` (1.3, `max.gpu.host`) o `CompilationTarget.is_*_gpu()` (1.2).
39. **NO uses `std.sys.default_accelerator()`.** Eliminado en 1.3; `from max.gpu.host import default_accelerator`.
40. **NO uses `std.sys.intrinsics.ballot()`.** Eliminado en 1.3; `max.gpu.primitives.warp.vote()`.
41. **NO uses `readfirstlane()`/`sendmsg()`/`implicitarg_ptr()` desde `std.sys.intrinsics`.** Movidos a `max.gpu.intrinsics` en 1.3.
42. **NO uses `CompilationTarget.default_accelerator()`, `.from()`, `.from_gpu_arch()`.** Eliminados en 1.3.
43. **NO uses `SIMD.cast()` cuando el rango importa.** En 1.3 `try_cast()` lanza `TryCastSIMDError`.
44. **NO uses `pow(base, exp)` para modular.** En 1.3 `pow(base, exp, mod)`.
45. **NO uses `**` con exponente entero asumiendo truncado a 32 bits.** En 1.3 no trunca; `Int ** -1` aborta en runtime.
46. **NO uses `divmod(x, 0.0)` esperando `(0.0, 0.0)`.** En 1.3 devuelve `(inf, nan)`/`(-inf, nan)`/`(nan, nan)`.
47. **NO uses `!=` con NaN esperando False.** En 1.3 devuelve True; `Bool(NaN)` es True.
48. **NO uses `hash(-0.0) != hash(0.0)`.** En 1.3 son iguales.
49. **NO uses `if var x := ...`.** Roto en 1.2; declara `var` antes.
50. **NO uses `where (cond, "msg")`.** Preferido en 1.2+ `where cond else "msg"`.
51. **NO uses `Trait where False`.** Preferido en 1.2+ `not Trait` (con motivo: `not Trait else "msg"`).
52. **NO uses `()` como tipo de tuple vacío.** En 1.2+ se escribe `Tuple[]`.
53. **NO uses `Hasher` en `Dict`/`Set`.** En 1.3 usan `HasherBuilder` (default `DefaultHashBuilder[DefaultHasher]`).
54. **NO uses `c_pid_t` como `Int`.** En 1.3 es `c_int` (32 bits; `waitpid` con `-1` se compara bien).
55. **NO uses `c_char` como signed.** En 1.2+ es unsigned en Linux/ARM (AAPCS64), signed en x86-64/macOS.
56. **NO uses `ConvertibleToPython` con constructores dedicados.** En 1.3 constructor único + `ConversionToPythonErrorType`.
57. **NO uses `mojo test` ni `mojo package`.** No existen; usa `mojo run` + `TestSuite.discover_tests` y `mojo precompile` (salida `.mojoc`; `.mojopkg` eliminado en 1.1).
58. **NO uses `-Werror` ni `--release` ni `-target mojoX.Y`.** No son flags de Mojo; usa `-O3`, `--warn-on-unstable-apis`, y fija la versión con `pixi add mojo=X.Y` / `pip install mojo==X.Y.Z`.

## Flujo obligatorio

### Paso 0 — Lee las habilidades oficiales de Mojo

Antes de escribir una sola línea de Mojo, invoca:
- `mojo-syntax` para sintaxis actual (incluye pattern matching, list destructuring, `__async`/`__await`, `where cond else "message"`, opt-out de traits `not`, `enum`/`union`, `guard`, `.some`/`.none`).
- `mojo-python-interop` si necesitas llamar a Python desde Mojo (incluye `ConvertibleToPython` unificado de 1.3).
- `mojo-concurrency-patterns` si el código Python usa hilos, locks o colas.
- `mojo-parallelize` si el código Python usa `multiprocessing` o `concurrent.futures` (CPU-bound).
- `mojo-gpu-fundamentals` si el código Python usa `numpy`/`cupy` con operaciones que se benefician de GPU.
- `mojo-serialization` si el código Python usa `json`/`yaml`/`pickle`/`struct`/`bytes`.
- `mojo-testing` si el código Python tiene tests (incluye `assert_raises` ampliado de 1.3).
- `net.mojoworking` si el código Python usa `requests`/`socket`/`http`.
- `mojo-debug-flow` si vas a depurar la migración.

Sin esto, generarás código con sintaxis obsoleta (`fn`, `alias`, `borrowed`, `inout`, `owned`, `.Some`/`.None`, `find() == -1`, `ptr[i]`, `Int.MAX`, etc.).

### Paso 1 — Inventario completo del origen

Lista TODOS los archivos `.py` de la carpeta origen. Por cada archivo:
- Lee el contenido completo.
- Extrae: clases, funciones, métodos, decoradores, imports, constantes, variables globales, CLI, tests, efectos secundarios (I/O, red, BD).
- Documenta dependencias externas y librerías usadas.
- **Marca los patrones que cambian de comportamiento en 1.3** (ver Paso 1b).

### Paso 1b — Detección de trampas silenciosas de 1.3

Antes de escribir Mojo, busca en el código Python los patrones que compilan pero dan **resultado incorrecto** en 1.3:

| Patrón Python | Por qué es trampa en 1.3 |
|---|---|
| `s.find(x) == -1` / `s.find(x) != -1` / `s.find(x) >= 0` | `find()` devuelve `Optional[Int]`; `-1` convierte implícitamente a `Optional[Int]`. `== -1` es **siempre False**, `!= -1` **siempre True**. En Python original era la forma de comprobar "no encontrado"; en Mojo 1.3 rompe silenciosamente. |
| `if s.find(x):` | Antes True cuando faltaba; ahora True solo si se encuentra. |
| `divmod(x, 0.0)` | Antes `(0.0, 0.0)`, ahora `(inf, nan)`/`(-inf, nan)`/`(nan, nan)`. |
| `2.0 ** 4294967296` | Antes 1.0 (truncado a 32 bits), ahora `inf`. |
| `n ** -1` con `n` entero | Antes 0 silencioso, ahora aborta en runtime. |
| `(-1) ** -3` | Antes 0 o error, ahora `Float64(-1.0)`. |
| `0 ** -1` | Antes 0, ahora `nan`. |
| `hash(-0.0) != hash(0.0)` | Antes distintos, ahora iguales. |
| `x != y` con `NaN` | Antes False, ahora True; `Bool(NaN)` es True. |
| `math.tanh(x)` en bfloat16/float16 | Antes hasta 70% mal, ahora correcto. |
| `math.log(x)` float64 | Antes hasta 2e7 ulp, ahora ≤1 ulp. |
| `math.log1p(x)` float64 | Antes hasta 7e9 ulp, ahora ≤1 ulp. |
| `math.exp(x)` float64 grande | Antes ~10 dígitos, ahora correcto. |
| `math.sinh(x)`/`math.cosh(x)` grandes | Antes NaN/inf, ahora correcto. |
| `math.cbrt(inf)` | Antes `Float32.MAX`, ahora `inf`. |
| `math.log(inf)` | Antes `nan`, ahora `inf`. |
| `atof("123456789012345678")` | Antes redondeo incorrecto, ahora correcto. |
| `Int(UInt32.MAX)` | Antes -1 por colisión de constantes, ahora 4294967295. |
| `List.shrink()` con longitud negativa | Antes no abortaba, ahora aborta. |
| `Deque` con 64+ elementos desde literal | Antes `len()` 0 y elementos perdidos, ahora correcto. |
| `Span.reverse()` en longitudes 2, 5, 6 | Antes incorrecto, ahora correcto. |
| `os.path.join("/", "a", "b")` | Antes `/ab`, ahora `/a/b`. |
| `os.stat()` en macOS `st_mode`/nanosegundos | Antes valores incorrectos, ahora correctos. |
| `Counter.most_common(n)` con `n` grande | Antes abortaba, ahora devuelve todos. |
| `input()` sin newline final / en pipe | Antes perdía último char / EOF, ahora correcto. |
| `Process.run()` con args en runtime | Antes copias o memoria liberada, ahora correcto. |
| `String.split("")` con separador vacío | Antes slice fuera de rango, ahora correcto. |
| `String.upper()`/`lower()` con Unicode especial | Antes no aplicaba todos los mapeos, ahora sí. |
| `String.splitlines()` con tab | Antes rompía línea, ahora no. |
| `base64.b64decode()` longitud no divisible por 4 | Antes leía fuera del input, ahora lanza. |
| `base64.b64decode()` con whitespace ASCII | Antes no ignoraba, ahora sí. |
| `String.find("", start=2)` | Antes 0, ahora 2. |
| `FileHandle.read_bytes()` > 2 GiB en macOS | Antes abortaba, ahora funciona. |
| `Path.read_bytes()` errores | Ahora incluyen la ruta del fichero. |
| `TemporaryDirectory` con symlinks | Antes fallaba al borrar, ahora los borra. |
| `BitSet[0]` con `set_all()` | Antes len 64, ahora 0. |
| `BitSet.set()` con índice negativo | Antes accedía fuera del set, ahora aborta. |
| `IntervalTree.search()` | Antes perdía intervalos solapados, ahora correcto. |
| `s = "0" + s` en Python (string inmutable) | En Mojo 1.3 es error de aliasing; usa variable temporal. |
| Retener vista de lista/string a través de mutación | En Python el contenedor crece; en Mojo 1.3 interior origins invalida la vista. |

**Regla**: para cada patrón encontrado, decide si el comportamiento de Python original se preserva o si es un bug del original que la versión Mojo corrige. Documenta la decisión en un comentario.

### Paso 2 — Auditoría del destino

Lista TODOS los archivos existentes en la carpeta destino. Clasifica cada uno:
- **Completo**: implementación que cubre el origen funcionalmente.
- **Parcial**: existe pero le faltan funciones, ramas, validaciones o imports.
- **Vacío / Stub**: solo `pass`, `TODO`, firma sin cuerpo, o comentarios.
- **Ausente**: no existe archivo Mojo para un módulo del origen.
- **Obsoleto (1.0/1.1/1.2)**: existe pero usa sintaxis que 1.3 rechaza (por ejemplo `.Some`/`.None`, `find() == -1`, `ptr[i]`, `Int.MAX`); hay que actualizarlo aunque el código compile.

### Paso 3 — Matriz de cobertura

Genera una tabla con este formato:

| Python origen | Elemento (fn/clase/método) | Mojo destino | Estado | Funcionalidad faltante | Acción | Prioridad |
|---|---|---|---|---|---|---|

Añade una columna **"Cambio 1.3"** para los elementos que usan patrones de la tabla del Paso 1b:

| Python origen | Elemento | Mojo destino | Estado | Cambio 1.3 | Acción |
|---|---|---|---|---|---|
| `utils.py` | `find_token(s, x)` | `src/utils.mojo` | Parcial | `find() == -1` roto en 1.3 | Reescribir con `in`/`not in`/`if case .some(i) = s.find(x)` |
| `model.py` | `class User` | `src/model.mojo` | Completo | `Optional.Some`/`.None` | Cambiar a `.some`/`.none` |
| `io.py` | `save(path)` | `src/io.mojo` | Ausente | `FileHandle` ownership + `IOError` | Implementar con `Optional[FileHandle]` y `f^.close()` |

### Paso 4 — Conversión directa (archivo por archivo)

Para CADA archivo Python:

1. **Abre y lee** el archivo `.py` completo.
2. **Determina** el archivo `.mojo` de destino según el mapeo.
3. Si el archivo Mojo **no existe**: créalo con `write`.
4. Si el archivo Mojo **existe pero está vacío/parcial/obsoleto**:
   - Léelo, identifica qué falta o qué está obsoleto.
   - Complétalo con `edit` o reescríbelo con `write`.
5. **Implementa TODAS las funciones, clases y métodos** con su lógica real traducida a Mojo. No dejes nada como `pass` o `TODO`.
6. Si una librería Python no existe en Mojo, usa interop con `from std.python import Python` o implementa una alternativa nativa. Documenta la decisión en un comentario.
7. **Aplica las correcciones de 1.3** (ver "Reglas de sintaxis actual" abajo).

**Mapeo de rutas:**
- `paquete/modulo.py` → `src/paquete/modulo.mojo`
- `paquete/__init__.py` → `src/paquete/__init__.mojo`
- `tests/test_x.py` → `test/test_x.mojo`
- Recursos (`.cfg`, `.json`, etc.) → misma ruta relativa

**Reglas de sintaxis actual (obligatorias):**

**Sintaxis base (1.0 → 1.1):**
- `def` es el ÚNICO keyword de función. `fn` no existe.
- `def` es no-raising por defecto. Añade `raises` solo si lanza errores.
- `comptime` en lugar de `alias`.
- Constructores: `def __init__(out self, ...)`.
- Copy: `def __init__(out self, *, copy: Self)`.
- Move: `def __init__(out self, *, deinit move: Self)`.
- Destructor: `def __deinit__(deinit self)`.
- `@fieldwise_init` para constructor campo a campo.
- Tipos explícitos siempre que sea posible.
- **Convenciones de argumentos:** `imm` (implícito, solo lectura), `mut` (referencia mutable), `var` (copia propia), `deinit` (consume), `out` (salida no inicializada), `ref` (referencia con origen).
- **Closures:** `def nombre(args) {capturas} -> T`, con capturas `{imm x}`, `{mut y}`, `{var z}`. Las lambdas de una línea usan `lambda (x: Int) -> Int: ...`.
- **Pattern matching:** `match` para discriminaciones claras; `if case` y `while case` para iteraciones.
- **Destructuración de listas:** `var [first, *middle, last] = values`.
- **Opt-out de traits:** `struct Handle(not Movable, Writable):`.
- **Cláusulas where:** `def foo[sc: Int]() where sc > 1 else "scaling factor must be greater than 1":`.
- **StringSpan:** inmutable; para mutación, usa `String` o `Span[Byte]`.
- **Hashes:** `hash_bytes(ImmSpan[Byte])` en lugar de `hash(ptr, len)`.
- **Punteros:** `Pointer` es el tipo principal; `UnsafePointer` está eliminado en 1.3.
- **Asincronía:** `__async def` y `__await expr` existen, pero el soporte es inestable; no los uses en código de producción.

**Sintaxis 1.2:**
- `Optional.Some`/`.None` → `.some`/`.none` (breaking sin alias en 1.3).
- `()` como tipo de tuple vacío → `Tuple[]`.
- `if var x := ...` → declara `var x` antes, luego `if x := ...`.
- `where (cond, "msg")` → `where cond else "msg"`.
- `Trait where False` → `not Trait` (con motivo: `not Trait else "msg"`).
- `async`/`await` → `__async`/`__await` (warning).
- `std.hashlib` → `std.hash`.
- `std.builtin.simd` → `std.simd`.
- `has_*_gpu_accelerator()` → `CompilationTarget.is_*_gpu()` (1.2) o `default_accelerator().is_*_gpu()` (1.3).
- `String.isspace()` → `is_ascii_whitespace()`.
- `MutStringSpan`/`MutStringSlice` eliminados.
- `SIMD.from_bytes(big_endian=True)` → `SIMD.from_bytes[endian=.big]`.
- `is_big_endian()`/`is_little_endian()` → `Endian.native()` comparado con `.big`/`.little`.
- `UnsafeMaybeUninit` → `MaybeUninit`.
- `FileDescriptor` (crudo) → `RawFileDescriptor`.
- `Layout(count=)`/`Layout.count()` → `Layout(length=)`/`len(layout)`.
- `Atomic[DType.int64]` → `Atomic[Int64]`.
- `bench_function[fn]()` → `bench_function(fn)`.
- `take_while[pred](items)`/`drop_while[pred](items)`/`map[func](items)` → `take_while(items, pred)`/`drop_while(items, pred)`/`map(items, func)`.
- `span.binary_search_by[comp]()` → `span.binary_search_by(comp)`.
- `PropTest().test[properties](strategy)` → `PropTest().test(strategy, properties)`.

**Sintaxis 1.3:**
- `enum` y `union` son **keywords**; no los uses como identificadores (variable, parámetro, campo, caso, keyword arg, función libre, módulo); un método sí puede llamarse `enum`/`union`.
- `guard cond else: <exit>` para salidas tempranas; `else` **debe salir** (`return`/`raise`/`break`/`continue`).
- `guard case .some(x) = opt else: <exit>` para desempaquetar `Optional` con early exit.
- `comptime guard` para refinamiento en comptime.
- `Optional.Some`/`.None` → `.some`/`.none` (breaking sin alias).
- `find()`/`rfind()` → `Optional[Int]`; `== -1`/`!= -1`/`>= 0`/`if s.find(x):` rotos silenciosamente.
- `ord(text)` y `Codepoint(text)` lanzan si `text` no es exactamente un codepoint; `Codepoint.ord()` deprecado.
- `String(from_utf8=bytes)` y `StringSpan(from_utf8=bytes)` lanzan `UTF8Error`; `e.valid_up_to()`.
- `String.capacity()`/`reserve()` → `capacity_bytes()`/`reserve_bytes()`.
- `Int.MAX`/`UInt8.MIN`/`Float32.MAX_FINITE` → `Int.max`/`UInt8.min`/`Float32.max_finite`.
- `AddressSpace.SHARED`/`Ordering.SEQUENTIAL` → `.shared`/`.sequential`.
- `TypeList.of`/`reflect[T].field` → `TypeList.Of`/`reflect[T].Field`.
- `ParameterList.size` → `ParameterList.length`.
- `IsTriviallyCopyable[T]`/`IsTriviallyMovable[T]`/`IsTriviallyDeinitable[T]` → `is_trivially_copyable[T]`/`is_trivially_movable[T]`/`is_trivially_deinitable[T]`.
- `__del__is_trivial`/`__move_ctor_is_trivial`/`__copy_ctor_is_trivial` → `__unsafe_is_trivially_deinitable`/`__unsafe_is_trivially_movable`/`__unsafe_is_trivially_copyable`.
- `@explicit_destroy("msg")` → `not Deinitable else "msg"` o `Deinitable where cond else "msg"`.
- `EnumLike` fuera del prelude: `from std.builtin._enum import EnumLike`.
- `alloc`, `Layout`, `dealloc`, `OpaquePointer` fuera del prelude: `from std.memory import ...`.
- `alloc[T](n)` → `alloc(Layout[T](length=n))` o `unsafe_alloc[T](n)`; `List` si es un buffer.
- `p[i]`/`p + i`/`p += i` → `p.unsafe_offset(i)[]`/`p.unsafe_offset(i)`/`p = p.unsafe_offset(i)`.
- `p.load()`/`p.store(v)` → `p.unsafe_load()`/`p.unsafe_store(v)`.
- `p.init_pointee_move(v)`/`p.init_pointee_copy(v)` → `p.unsafe_write(v)`/`p.unsafe_write(copy=v)`.
- `p.free()` → `dealloc(allocation^)`.
- `memmove()` → `unsafe_memmove()`.
- `UnsafePointer` eliminado → `Pointer` (con `unsafe_*`).
- `MaybeUninit` `Copyable` (no `ImplicitlyCopyable`); `.copy()` explícito.
- `Pointer(unsafe_from_address=0)` aborta → `Optional[Pointer]`.
- `OptionalPointer`/`OptionalMutPointer`/`OptionalImmPointer` → `Optional[Pointer[T, origin]]`.
- `ImmutAnyOrigin` → `ImmAnyOrigin`.
- `UntrackedOrigin`/`ImmUntrackedOrigin`/`MutUntrackedOrigin` → `UnsafeUntrackedOrigin`/`ImmUnsafeUntrackedOrigin`/`MutUnsafeUntrackedOrigin` (los antiguos siguen).
- `StringSlice`/`ImmStringSpan`/`ImmStringSlice` → `StringSpan`.
- `FileHandle` no `Defaultable`; `f.close()` → `f^.close()` (consume); `Optional[FileHandle]`.
- `stdin`/`stdout`/`stderr` → `BorrowedFileDescriptor`.
- `IOError`/`IOErrorKind` para errores de E/S; `e.kind()`; `IOErrorKind` es enum abierto (`match` necesita `case _`).
- Múltiples `except T as e` + un `except as e` final; tipos heterogéneos se unifican a un tipo común o `Error`.
- `Hasher` en `Dict`/`Set` → `HasherBuilder` (default `DefaultHashBuilder[DefaultHasher]`).
- `c_pid_t` es `c_int` (32 bits).
- `c_char` unsigned en Linux/ARM (AAPCS64), signed en x86-64/macOS (1.2).
- `ConvertibleToPython` constructor único + `ConversionToPythonErrorType` (default `Never`).
- `PythonObject` no filtra referencias por argumento posicional (1.3).
- `PythonModuleBuilder.def_function`/`def_method`/`def_staticmethod` sin límite de argumentos posicionales (1.1).
- `@export("name")` + `abi(.c)` (preferido sobre `abi("C")`); para Python usa `PythonModuleBuilder`.
- `initialize_runtime()` desde `std.runtime` (no `std.runtime.asyncrt`, privado desde 1.1).
- `assert_raises` ampliado: `[T]`, `error=...`, `check=...`; `assert_equal` con `Optional`; `__functions_in_module()` fix.
- `s = "0" + s` error de aliasing; variable temporal.
- `ref i = opt.value(); opt = None; use(i)` error → `guard case .some(x) = opt`.
- `Span[Byte, origin_of(list)]` → `Span[Byte, _]` o `type_of(Span(list))`.
- Interior origins: `Span`/puntero/referencia a `List`/`String` invalidado por `append`/reasignación/`mut self`.
- `SIMD.cast()` wrap; `SIMD.try_cast()` lanza `TryCastSIMDError`.
- `pow(base, exp, mod)`.
- `**` con exponente entero no trunca; `Int ** -1` aborta; `IntLiteral ** -IntLiteral` da float literal exacto.
- `divmod(x, 0.0)` → `(inf, nan)`/`(-inf, nan)`/`(nan, nan)`.
- `!=` con NaN → True; `Bool(NaN)` es True.
- `hash(-0.0) == hash(0.0)`.
- `match` sin `case _` sobre `EnumLike` abierto o literales → warning.
- Legacy closures (`@__parameter`, `@__copy_capture`, `@__move_capture`, efecto `capturing`) eliminadas.
- `parallelize_over_rows` con tupla `(4, 2)`; `Index(m, n)`/`IndexList` donde una tupla basta → `(m, n)`.
- `Int(block_idx.x)` redundante (idiomatic-mojo §3).
- `List[Int](1, 2, 3)` → literal `[1, 2, 3]` (idiomatic-mojo §10).
- `rebind` sin justificar → eliminar (idiomatic-mojo §7).
- `mojo test` no existe → `mojo run` + `TestSuite.discover_tests`.
- `mojo package` no existe → `mojo precompile` (salida `.mojoc`, no `.mojopkg`).
- `mojo run` termina con la señal del programa al crashear; en macOS crash report suprimido (`MODULAR_DEBUG=macos-crash-report` para recuperarlo).
- `mojo precompile --namespace` (1.3), `--warn-on-unstable-apis` (1.3); `mojo doc --namespace` (1.3).
- `--march`/`--mcpu` (1.3: ahora sí fijan codegen); `--sanitize thread` (1.3: no aborta antes de `main()`); `--max-expr-nesting-depth` (1.3).
- Diagnóstico de compilación (1.1/1.3, oculto): `--mlir-timing`, `--llvm-timing`, `--elaboration-stats`, `--parser-stats`, `--timing-json`, `--timing-file`; `--help-hidden`.
- `--interpreter-libs=<ruta>` (1.3, oculto): `external_call` en comptime (hasta 6 args puntero/64-bit, retorno 64-bit o nada).

Consulta `references/conversion-map.md` para patrones concretos.

**Ejemplo de lo que NO debes hacer:**
```mojo
struct Heater:
    def __init__(out self, config: Config):
        pass  # TODO: implementar
```

**Ejemplo de lo que DEBES hacer:**
```mojo
@fieldwise_init
struct Heater:
    var setting: Int

    def __init__(out self, config: Config):
        self.setting = config.value
```

Si necesitas que `Heater` sea convertible implícitamente desde `Config`, usa `@implicit` en un constructor adicional, no un tipo puntero inventado.

**Ejemplo de migración de un `Enum` Python a `enum` Mojo 1.3:**

```python
# Python
class Level(Enum):
    LOW = 1
    HIGH = 2
```

```mojo
# Mojo 1.3
enum Level(Writable):
    case low
    case high

def describe(level: Level) -> String:
    match level:
        case .low:
            return "low"
        case .high:
            return "high"
```

Si los casos llevan payload:

```python
# Python
class Shape:
    def __init__(self, kind, *args):
        self.kind = kind
        self.args = args
```

```mojo
# Mojo 1.3: union
union Shape(Copyable):
    case empty()
    case rect(Int, Int)
    case circle(Int)

def area(shape: Shape) -> Int:
    match shape:
        case .rect(w, h):
            return w * h
        case .circle(r):
            return 3 * r * r
        case .empty():
            return 0
```

**Ejemplo de migración de `Optional` y `find()`:**

```python
# Python
def parse_kv(line: str) -> tuple[str, int] | None:
    eq = line.find("=")
    if eq == -1:
        return None
    return line[:eq], int(line[eq + 1:])
```

```mojo
# Mojo 1.3
def parse_kv(line: String) raises -> Optional[Tuple[String, Int]]:
    guard case .some(eq) = line.find("=") else:
        return None
    var key = String(line[byte=:eq])
    var val_str = String(line[byte=eq + 1:])
    return (key, Int(val_str))
```

**Ejemplo de migración de `FileHandle` con ownership (1.3):**

```python
# Python
def read_all(path: str) -> bytes:
    with open(path, "rb") as f:
        return f.read()
```

```mojo
# Mojo 1.3
from std.io import FileHandle

def read_all(path: String) raises -> List[UInt8]:
    var f = open(path, "r")
    try:
        return f.read_bytes()
    finally:
        f^.close()   # close() consume el handle en 1.3
```

**Ejemplo de migración de `except` múltiple (1.3):**

```python
# Python
try:
    read_input()
    parse_input()
except IOError as e:
    recover_io(e)
except ParseError as e:
    report_parse_error(e)
except Exception as e:
    report_other_error(e)
```

```mojo
# Mojo 1.3
try:
    read_input()
    parse_input()
except IOError as e:
    recover_io(e)
except ParseError as e:
    report_parse_error(e)
except as e:
    report_other_error(e)
```

**Ejemplo de migración de `String(from_utf8=)` con `UTF8Error` (1.3):**

```python
# Python
def parse_json_bytes(data: bytes) -> str:
    return data.decode("utf-8")
```

```mojo
# Mojo 1.3
def parse_json_bytes(data: List[UInt8]) raises -> String:
    try:
        return String(from_utf8=data)
    except e:
        print("UTF-8 inválido en el byte:", e.valid_up_to())
        raise e
```

**Ejemplo de migración de `ord()` con `raises` (1.3):**

```python
# Python
def first_codepoint(s: str) -> int:
    return ord(s[0])
```

```mojo
# Mojo 1.3
def first_codepoint(s: String) raises -> Int:
    if s.byte_length() == 0:
        raise Error("empty string")
    var first_bytes = String(s[byte=:1])
    return ord(first_bytes)   # lanza si first_bytes no es exactamente un codepoint
```

## Referencias

- [Mojo 1.3.0 release notes](https://mojolang.org/releases/v1.3.0/)
- [Mojo 1.2.0 release notes](https://mojolang.org/releases/v1.2.0/)
- [Mojo 1.1.0 release notes](https://mojolang.org/releases/v1.1.0/)
- [Mojo 1.0.0 release notes](https://mojolang.org/releases/v1.0.0/)
- [Mojo syntax skill](../mojo-syntax/SKILL.md) — sintaxis actual (incluye `enum`/`union`, `guard`, `.some`/`.none`, interior origins)
- [Mojo Python interop skill](../mojo-python-interop/SKILL.md) — `PythonObject`, `PythonModuleBuilder`, `ConvertibleToPython` unificado (1.3)
- [Mojo concurrency patterns skill](../mojo-concurrency-patterns/SKILL.md) — hilos, locks, colas
- [Mojo parallelize skill](../mojo-parallelize/SKILL.md) — `parallelize` en `max.algorithm`, `parallelize_over_rows` con tupla `(4, 2)`
- [Mojo GPU fundamentals skill](../mojo-gpu-fundamentals/SKILL.md) — `max.gpu`, `TileTensor`, `CompilationTarget.is_*_gpu()`, `default_accelerator()` en `max.gpu.host`
- [Mojo serialization skill](../mojo-serialization/SKILL.md) — JSON/YAML (EmberJSON o interop Python), binario con `SIMD.as_bytes`/`from_bytes` y `Endian`
- [Mojo testing skill](../mojo-testing/SKILL.md) — `assert_raises` ampliado (1.3), `assert_equal` con `Optional`
- [Mojo networking skill](../net.mojoworking/SKILL.md) — `std.net` (1.3), `IOError`/`IOErrorKind`, flare
- [Mojo debug flow skill](../mojo-debug-flow/SKILL.md) — `mojo debug`, `mojo demangle`, crashes y señales (1.3)
- [Mojo C FFI skill](../mojo-c-ffi/SKILL.md) — `external_call`, `abi(.c)`, `--interpreter-libs` (1.3)
- [Mojo metaprogramming skill](../mojo-metaprogramming/SKILL.md) — `comptime match`/`guard`, auto-parameterización, tipos condicionales
- [Mojo API design skill](../mojo-api-design/SKILL.md) — traits, `enum`/`union`, `not Trait`, `where ... else`
- [Mojo idiomatic review skill](../mojo-idiomatic-review/SKILL.md) — checklist de revisión 1.3
- [Mojo packaging skill](../mojo-packaging/SKILL.md) — `mojo precompile` (`.mojoc`), `--namespace` (1.3)
- [conversion-map.md](references/conversion-map.md) — patrones concretos Python → Mojo
```
