---
name: mojo-testing
description: "Escribe y ejecuta tests unitarios en Mojo 1.3.0 puro con std.testing: TestSuite, assert_equal (ahora también con Optional), assert_true, assert_false, assert_not_equal, assert_almost_equal y assert_raises ampliado (tipo, valor y predicado). Cubre descubrimiento automático, filtrado de tests (--skip, --only, --skip-all, skip[f]()), ejecución con mojo run, y los cambios de 1.3 que afectan a tests (Optional.some/.none, find() → Optional[Int], ord()/String(from_utf8=) lanzan, Int.max, señal del programa al crashear)."
metadata:
  author: Tuxedo Team
---

<!--
Capa de corrección para el conocimiento preentrenado sobre testing en Mojo 1.3.0.
Fuentes verificadas:
- https://mojolang.org/docs/tools/testing.md
- https://mojolang.org/docs/std/testing/suite/TestSuite.md
- Changelog de Mojo v1.0.0, v1.1.0, v1.2.0 y v1.3.0
Mantener conciso. Compilar cada ejemplo antes de añadirlo.
-->

# Testing en Mojo 1.3.0

Mojo incluye su framework de tests en `std.testing`: un conjunto de aserciones y el struct `TestSuite`, que descubre y ejecuta los tests automáticamente. Los tests se ejecutan con `mojo run` (el subcomando `mojo test` **no existe**).

**1.3 (breaking):** `assert_raises` se amplió: `assert_raises[T]()` comprueba el tipo; `assert_raises(error=...)` comprueba tipo y valor (`Equatable`); `assert_raises(check=...)` comprueba tipo y predicado. Un error que no coincide **se propaga** fuera del `with`. `assert_equal` puede comparar un `Optional` con un valor plano y falla si el `Optional` está vacío. `__functions_in_module()` (usado por `discover_tests`) tiene un fix de crash intermitente.

## Estructura mínima

```mojo
from std.testing import assert_equal, TestSuite

def inc(n: Int) -> Int:
    return n + 1

def test_inc_zero() raises:
    assert_equal(inc(0), 1)

def test_inc_one() raises:
    assert_equal(inc(1), 2)

def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
```

```bash
mojo run test_quickstart.mojo
```

Salida: una línea `PASS` o `FAIL` por test con su tiempo, y un resumen final (`N tests run: X passed, Y failed, Z skipped`). Un test falla si lanza un error; si no, pasa.

**1.3 (fix):** `__functions_in_module()` podía causar un crash intermitente de `TestSuite.discover_tests()` que aparecía o desaparecía tras editar el fichero de test. Si en 1.2 el descubrimiento crasheaba de forma errática, desaparece en 1.3.

## Requisitos de un test

- Nombre que empieza por `test_`.
- Sin argumentos y sin valor de retorno (`-> None`).
- Declarado `raises`.
- A nivel de módulo, no como método de un struct.

## Aserciones

Cada aserción devuelve `None` si se cumple y lanza un error si no. Todas aceptan `msg=` para un mensaje personalizado.

| Función | Uso |
|---------|-----|
| `assert_equal(lhs, rhs)` | Igualdad exacta. **1.3:** acepta `Optional` contra valor plano (`assert_equal(opt, 5)`); falla si el `Optional` está vacío |
| `assert_not_equal(lhs, rhs)` | Desigualdad |
| `assert_true(cond)` | `cond` debe ser `True` |
| `assert_false(cond)` | `cond` debe ser `False` |
| `assert_almost_equal(lhs, rhs, atol=..., rtol=...)` | Igualdad con tolerancia, para `Float` |
| `assert_raises()` | Gestor de contexto: el bloque debe lanzar cualquier error |
| `assert_raises[T]()` | **1.3:** el bloque debe lanzar un error de tipo `T` |
| `assert_raises(error=expected)` | **1.3:** tipo y valor (`Equatable`) |
| `assert_raises(check=predicate)` | **1.3:** tipo y predicado (no necesita `Equatable`) |
| `assert_raises(contains=...)` | El mensaje del error debe contener la subcadena |

### `assert_raises` ampliado (1.3)

```mojo
from std.testing import assert_raises

@fieldwise_init
struct ParseError(Copyable, Equatable, Writable):
    var position: Int

def test_any_error() raises:
    with assert_raises():
        raise Error("algo salió mal")

def test_error_type() raises:
    # Pasa: el error es de tipo ParseError
    with assert_raises[ParseError]():
        raise ParseError(position=2)

def test_error_value() raises:
    # Pasa: tipo y valor coinciden (ParseError es Equatable)
    with assert_raises(error=ParseError(position=2)):
        raise ParseError(position=2)

def test_error_check() raises:
    # Pasa: tipo correcto y `check` devuelve True
    with assert_raises(check=lambda (e: ParseError) -> Bool: e.position == 2):
        raise ParseError(position=2)

def test_error_message() raises:
    # Pasa: el mensaje contiene "required"
    with assert_raises(contains="required"):
        raise Error("missing required argument")
```

**Un error que no coincide se propaga fuera del `with`**, no se traga:

```mojo
def test_error_value_mismatch() raises:
    # Falla: el valor del error difiere, así que el ParseError se propaga
    with assert_raises(error=ParseError(position=2)):
        raise ParseError(position=5)
```

### `assert_equal` con `Optional` (1.3)

```mojo
def find_positive(xs: List[Int], target: Int) -> Optional[Int]:
    for i in range(len(xs)):
        if xs[i] == target:
            return i
    return None

def test_find_positive() raises:
    var xs: List[Int] = [10, 20, 30]
    assert_equal(find_positive(xs, 20), 2)   # pasa: .some(2) == 2
    assert_equal(find_positive(xs, 99), None) # pasa: .none == None
```

**1.3 (breaking):** `Optional.Some`/`.None` se eliminaron sin alias; usa `.some`/`.none`. Construir un `Optional` no cambia (`Optional(5)`).

```mojo
# INCORRECTO en 1.3
match opt:
    case .Some(v): ...
    case .None: ...

# CORRECTO
match opt:
    case .some(v): ...
    case .none: ...
```

### Aserciones con mensaje personalizado

```mojo
from std.testing import assert_almost_equal, assert_equal, assert_raises, assert_true, TestSuite

def test_float() raises:
    assert_almost_equal(0.1 + 0.2, 0.3, atol=1e-9)

def test_message() raises:
    assert_true(2 > 1, msg="la desigualdad aritmética falló")

def test_raises_msg() raises:
    with assert_raises(contains="required"):
        raise Error("missing required argument")

def test_inc_overflow() raises:
    with assert_raises():
        _ = inc_checked(Int.max)  # 1.3: Int.max, no Int.MAX; el `_ =` evita el aviso de valor no usado

def inc_checked(n: Int) raises -> Int:
    if n == Int.max:
        raise Error("inc overflow")
    return n + 1

def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
```

Si una aserción falla, el test termina en ese punto y las siguientes no se ejecutan.

## Varios casos en un mismo test

Sin `comptime for`: se usa un bucle normal sobre listas de entradas y resultados esperados.

```mojo
from std.testing import assert_equal, TestSuite

def square(n: Int) -> Int:
    return n * n

def test_square_table() raises:
    var inputs: List[Int] = [0, 1, 2, 3]
    var expected: List[Int] = [0, 1, 4, 9]
    for i in range(len(inputs)):
        assert_equal(square(inputs[i]), expected[i], msg=String("entrada: ", inputs[i]))

def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
```

`comptime for` con muchas iteraciones infla el código generado y el tiempo de compilación; para tablas de casos, usa un bucle runtime.

## Organización de un módulo

```mojo
# File: test_my_target_module.mojo
from my_target_module import convert_input, validate_input
from std.testing import assert_equal, assert_false, assert_raises, assert_true, TestSuite

def test_validate_input() raises:
    assert_true(validate_input("good"), msg="'good' debe ser válido")
    assert_false(validate_input("bad"), msg="'bad' debe ser inválido")

def test_convert_input() raises:
    assert_equal(convert_input("input1"), "output1")

def test_convert_input_error() raises:
    with assert_raises():
        _ = convert_input("garbage")

def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
```

Si el módulo a probar está en otro directorio, ejecuta con `-I`:

```bash
mojo run -I src test/test_my_target_module.mojo
```

## Filtrado de tests

Flags de línea de comandos (solo una por ejecución; cada nombre va como argumento separado):

```bash
mojo run test_inc.mojo --skip test_inc_max               # ejecutar todos excepto estos
mojo run test_inc.mojo --only test_inc_valid             # ejecutar solo estos
mojo run test_inc.mojo --skip-all                        # listar sin ejecutar
```

Los nombres deben coincidir exactamente. Un nombre que no existe provoca un error y código de salida distinto de cero.

Desde el código, con `skip[f]()`. Un skip programático prevalece sobre `--only`, por lo que sirve para tests rotos o inestables:

```mojo
def main() raises:
    var suite = TestSuite.discover_tests[__functions_in_module()]()
    suite.skip[test_broken]()
    suite^.run()   # run() consume la suite: usa ^
```

## CI

- Ejecuta cada archivo con `mojo run test_*.mojo`.
- `mojo run` termina con código distinto de cero si algún test falla, así que el job de CI falla solo.
- **1.3:** si un programa ejecutado con `mojo run` crashea (por ejemplo, un test que provoca un `SIGSEGV`), `mojo` termina con **la señal del programa** (SIGSEGV, SIGABRT, SIGBUS) en lugar de exit 1. El CI distingue un fallo de test de un crash. En macOS, el crash report se suprime por defecto; actívalo con `MODULAR_DEBUG=macos-crash-report`.
- **1.3:** un programa que crashea bajo `mojo run` ya no hace que `mojo` envíe un crash report de sí mismo a Modular.
- **1.3:** `mojo run --sanitize thread` no aborta antes de `main()` y ThreadSanitizer no reporta falsas carreras en el runtime de Mojo. Útil en CI para tests que usan `parallelize`.
- **1.3:** `mojo run` maneja `--print-effective-target`, `--print-supported-targets`, `--print-supported-cpus`, `--print-supported-accelerators`. Útil para diagnosticar el target en CI.

## Anti-patrones

- **No uses `assert_equal` con floats**: usa `assert_almost_equal` con `atol` o `rtol`.
- **No declares tests sin `raises`**: una aserción que lanza error no podría propagarse.
- **No dependas del orden de ejecución**: cada test debe ser independiente.
- **No pongas tests dentro de structs**: deben ser funciones de módulo.
- **No uses `skip_list` ni `allow_list` directamente**: son campos internos; usa `--skip`, `--only` o `skip[f]()`.
- **No uses `assert_raises(error=...)` con un tipo no `Equatable`**: el error debe conformar a `Equatable`; si no, usa `assert_raises(check=...)`.
- **No asumas que `assert_raises` traga cualquier error**: si el error no coincide con el tipo/valor/predicado esperado, **se propaga** fuera del `with` y falla el test (1.3).
- **No uses `Optional.Some`/`.None`** en tests que inspeccionan `Optional` (eliminados en 1.3, sin alias): `.some`/`.none`.
- **No uses `s.find(x) == -1`, `!= -1`, `>= 0`, `if s.find(x):`** en tests que buscan subcadenas (semántica rota en 1.3): `in`, `not in`, o `if case .some(i) = s.find(x)`.
- **No uses `ord(text)` ni `String(from_utf8=)` sin `raises`** en tests que los llaman (lanzan en 1.3).
- **No uses `Int.MAX`/`UInt8.MIN`/`Float32.MAX_FINITE`** (1.3): `Int.max`/`UInt8.min`/`Float32.max_finite`.
- **No uses `String.capacity()`/`reserve()`** (1.3: `capacity_bytes()`/`reserve_bytes()`); `String.isspace()` → `is_ascii_whitespace()` (1.2).
- **No uses `FileHandle` como `Defaultable` ni `f.close()` sin `^`** (1.3): `Optional[FileHandle]`, `f^.close()`.
- **No uses `stdin`/`stdout`/`stderr` como `RawFileDescriptor`** (1.3): `BorrowedFileDescriptor`.
- **No uses `IOError` sin `kind()`** si necesitas clasificar (1.3): `e.kind()` con `match` y `case _` (enum abierto).
- **No uses `ptr[i]`, `p + i`, `p.load()`/`store()`, `p.free()`, `memmove()`, `UnsafePointer`, `alloc[T](n)`, `Layout.count`** (eliminados en 1.3).
- **No uses `MaybeUninit` como `ImplicitlyCopyable`** (1.3: `Copyable`, `.copy()`).
- **No uses `Pointer(unsafe_from_address=0)`** (aborta en 1.3: `Optional[Pointer]`).
- **No uses `Atomic[DType.int64]`** (1.1: `Atomic[Int64]`).
- **No uses `std.gpu`** (privado desde 1.1: `max.gpu`); **no uses `has_*_gpu_accelerator()`** (eliminado en 1.2): `default_accelerator().is_*_gpu()` o `CompilationTarget.is_*_gpu()`.
- **No uses `std.sys.default_accelerator()`** (eliminado en 1.3): `from max.gpu.host import default_accelerator`.
- **No uses `std.sys.intrinsics.ballot()`** (eliminado en 1.3): `max.gpu.primitives.warp.vote()`.
- **No uses `readfirstlane()`/`sendmsg()`/`implicitarg_ptr()` desde `std.sys.intrinsics`** (movidos a `max.gpu.intrinsics`, 1.3).
- **No uses `std.builtin.simd`** (1.2: `std.simd`); **no uses `std.hashlib`** (1.2: `std.hash`).
- **No uses `StringSlice`/`ImmStringSpan`/`ImmStringSlice`** (1.3: `StringSpan`); **no uses `MutStringSpan`/`MutStringSlice`** (eliminados en 1.2).
- **No uses `ImmutAnyOrigin`** (1.3: `ImmAnyOrigin`); **no uses `UntrackedOrigin`/`ImmUntrackedOrigin`/`MutUntrackedOrigin`** (1.3: `UnsafeUntrackedOrigin`/`ImmUnsafeUntrackedOrigin`/`MutUnsafeUntrackedOrigin`).
- **No uses `OptionalPointer`/`OptionalMutPointer`/`OptionalImmPointer`** (1.3: `Optional[Pointer[T, origin]]`).
- **No uses `enum`/`union` como identificadores** (keywords en 1.3; método sí puede llamarse `enum`/`union`).
- **No uses `()` como tipo de tuple vacío** (1.2: `Tuple[]`).
- **No uses `if var x := ...`** (roto en 1.2: declara `var` antes).
- **No uses `SIMD.cast()` cuando el rango importa** (1.3: `try_cast()` lanza `TryCastSIMDError`).
- **No uses `pow(base, exp)` para modular** (1.3: `pow(base, exp, mod)`).
- **No uses `**` con exponente entero asumiendo truncado a 32 bits** (1.3: no trunca; `Int ** -1` aborta en runtime).
- **No uses `divmod(x, 0.0)` esperando `(0.0, 0.0)`** (1.3: `(inf, nan)`/`(nan, nan)`).
- **No uses `!=` con NaN esperando False** (1.3: devuelve True; `Bool(NaN)` es True).
- **No uses `s = "0" + s`** (error de aliasing en 1.3): variable temporal.
- **No retengas `Span`/puntero/referencia a un `List` o `String` a través de una mutación** (interior origins, 1.3): error de compilación.
- **No uses `ref i = opt.value(); opt = None; use(i)`** (error en 1.3): `guard case .some(x) = opt`.
- **No uses `guard` con `else` que cae** (1.3: debe salir); **no uses `match` sin `case _` sobre `EnumLike` abierto o literales** (warning 1.3).
- **No uses `async`/`await` sin prefijo** (warning en 1.2+: `__async`/`__await`, inestables).
- **No uses legacy closures** (`@__parameter`, `@__copy_capture`, `@__move_capture`, efecto `capturing`; eliminadas en 1.3): lista de captura `{imm}`/`{var x}`/`{mut x}` y closure como valor.
- **No uses `fn`, `alias`, `let`, `@parameter if/for`** (eliminados en 1.1): `def`, `comptime`, `var`, `comptime if/for`.
- **No uses `ConvertibleToPython` con constructores dedicados** (1.3): constructor único + `ConversionToPythonErrorType`.
- **No uses `Index(m, n)`/`IndexList` donde una tupla basta** (idiomatic-mojo §5: `(m, n)`).
- **No uses `Int(block_idx.x)`** (idiomatic-mojo §3: ya es `Int`); **no uses `List[Int](1, 2, 3)`** (idiomatic-mojo §10: `[1, 2, 3]`); **no uses `rebind` sin justificar** (idiomatic-mojo §7).
- **No uses `Span[Byte, origin_of(list)]`** (1.3: `Span[Byte, _]` o `type_of(Span(list))`).
- **No uses `c_pid_t` como `Int`** (1.3: `c_int`); **no uses `c_char` como signed** (1.2: unsigned en Linux/ARM).
- **No uses `@explicit_destroy("msg")`** (deprecado en 1.3): `not Deinitable else "msg"` o `Deinitable where cond else "msg"`.
- **No uses `__del__is_trivial` etc.** (1.3: `__unsafe_is_trivially_*`); **no uses `IsTriviallyCopyable[T]`** (1.3: `is_trivially_copyable[T]`).
- **No uses `EnumLike` desde el prelude** (1.3: `from std.builtin._enum import EnumLike`).
- **No uses `alloc`, `Layout`, `dealloc`, `OpaquePointer` sin import** (1.3: `from std.memory import ...`).
- **No uses `String.capacity()`/`reserve()`** (1.3: `capacity_bytes()`/`reserve_bytes()`).
- **No uses `hash(ptr, len)`** (1.3: `hash_bytes(ImmSpan[Byte])`).
- **No esperes `mojo test`** (no existe en 1.3); usa `mojo run` + `TestSuite.discover_tests`.
- **No uses `--release` ni `-Werror`** (no son flags de Mojo); usa `-O3` y `--warn-on-unstable-apis`.
- **No uses `--sanitize thread` esperando el crash antiguo antes de `main()`** (1.3: no aborta antes de `main()`; TSan sin falsas carreras del runtime).
- **No dependas del exit 1 en crashes de `mojo run`** (1.3: termina con la señal del programa). En CI, distingue fallo de test de crash.
- **No uses `--interpreter-libs` en `mojo build` para runtime** (1.3, oculto): es para `external_call` en comptime.

## Reglas prácticas

1. Un `main()` por archivo de tests que llame a `TestSuite.discover_tests[__functions_in_module()]().run()`.
2. Nombra los tests `test_<comportamiento>`.
3. Usa `assert_raises()` para errores esperados, con `contains=` si importa el mensaje.
4. **Usa `assert_raises[T]()` (1.3)** para errores esperados de tipo `T`; `assert_raises(error=...)` si el error es `Equatable` y quieres comprobar tipo y valor; `assert_raises(check=...)` si necesitas un predicado (el error no necesita `Equatable`). Un error que no coincide **se propaga** fuera del `with` y falla el test.
5. **`assert_equal` con `Optional` (1.3)**: `assert_equal(opt, 5)` pasa si `opt` es `.some(5)`; falla si `.none` o `.some(6)`. `assert_equal(opt, None)` pasa si `opt` es `.none`.
6. **`Optional.Some`/`.None` → `.some`/`.none` (1.3, sin alias)**: actualiza `match`/`if case` en tests. `Optional(5)` sigue funcionando.
7. **`find()`/`rfind()` → `Optional[Int]` (1.3)**: en tests que buscan subcadenas, `s.find(x) == -1` es **siempre False**; `if s.find(x):` es True solo si se encuentra. Usa `in`, `not in`, o `if case .some(i) = s.find(x)`.
8. **`ord(text)` y `String(from_utf8=)` lanzan (1.3)**: los tests que los llaman deben ser `raises` (ya lo son) y, si capturan el error, usar `assert_raises[UTF8Error]()` o `assert_raises(error=...)` con `valid_up_to()`.
9. **`assert_almost_equal`** para floats con `atol` o `rtol`; nunca `assert_equal` con floats.
10. **Usa `msg=`** para que el fallo indique qué se esperaba. `String("entrada: ", inputs[i])` construye el mensaje en runtime.
11. **Tablas de casos**: bucle runtime sobre listas de entradas/esperados, no `comptime for` (el desenrollado infla el binario y la compilación).
12. **Filtrado**: `--skip <nombre>`, `--only <nombre>`, `--skip-all`; nombres exactos. Un nombre inexistente da error y exit code distinto de cero.
13. **`skip[f]()` programático** prevalece sobre `--only`: útil para tests rotos o inestables. `suite^.run()` consume la suite; usa `^`.
14. **CI**: `mojo run test_*.mojo`; falla el job si algún test falla. En 1.3, un crash termina con la señal del programa (SIGSEGV/SIGABRT/SIGBUS); en CI, distingue fallo de test de crash.
15. **`--sanitize thread`** (1.3): no aborta antes de `main()`; TSan sin falsas carreras del runtime. Úsalo en CI para tests que usan `parallelize`.
16. **`--print-effective-target`, `--print-supported-targets`, `--print-supported-cpus`, `--print-supported-accelerators`** (1.3): `mojo run` los maneja; útiles para diagnosticar el target en CI.
17. **`__functions_in_module()` fix (1.3)**: si `discover_tests` crasheaba de forma intermitente en 1.2, desaparece en 1.3.
18. **`Int.max`/`UInt8.min`/`Float32.max_finite`** (1.3) en vez de `Int.MAX`/`UInt8.MIN`/`Float32.MAX_FINITE`; `AddressSpace.shared`/`Ordering.sequential` en vez de `.SHARED`/`.SEQUENTIAL`.
19. **`TypeList.Of`/`reflect[T].Field`** (1.3); `ParameterList.length` (1.3); `is_trivially_copyable[T]`/`is_trivially_movable[T]`/`is_trivially_deinitable[T]` (1.3) en vez de `IsTriviallyCopyable[T]` etc.
20. **`__unsafe_is_trivially_*`** (1.3) en vez de `__del__is_trivial` etc.; **`@explicit_destroy("msg")`** deprecado → `not Deinitable else "msg"` o `Deinitable where cond else "msg"`.
21. **`Layout.length`** (1.3) en vez de `Layout.count`; `alloc[T](n)` → `alloc(Layout[T](length=n))` o `List`; `MaybeUninit` es `Copyable` (no `ImplicitlyCopyable`); `Pointer(unsafe_from_address=0)` aborta → `Optional[Pointer]`.
22. **`ptr[i]`, `p + i`, `p.load()`/`store()`, `p.free()`, `memmove()`, `UnsafePointer`** (1.3): eliminados; `unsafe_offset`, `unsafe_load`/`unsafe_store`, `dealloc(allocation^)`, `unsafe_memmove()`, `Pointer`.
23. **`String.capacity()`/`reserve()` → `capacity_bytes()`/`reserve_bytes()`** (1.3); `String.isspace()` → `is_ascii_whitespace()` (1.2); `std.hashlib` → `std.hash` (1.2); `std.builtin.simd` → `std.simd` (1.2); `std.gpu` → `max.gpu` (1.1); `has_*_gpu_accelerator()` → `default_accelerator().is_*_gpu()` (1.3, `max.gpu.host`) o `CompilationTarget.is_*_gpu()` (1.2).
24. **`FileHandle`** (1.3): no `Defaultable`; `close()` consume (`f^.close()`); `Optional[FileHandle]` mismo tamaño; `stdin`/`stdout`/`stderr` → `BorrowedFileDescriptor`.
25. **`IOError`/`IOErrorKind`** (1.3): `e.kind()`; `IOErrorKind` es enum abierto (`case _`); múltiples `except` tipados + `except as e`.
26. **`Atomic[Int64]`** (no `Atomic[DType.int64]`) (1.1).
27. **`SIMD.cast()` wrap; `try_cast()` lanza** (1.3); `pow(base, exp, mod)` disponible; `**` con exponente entero no trunca; `Int ** -1` aborta; `divmod(x, 0.0)` → `(inf, nan)`; `!=` con NaN → True.
28. **`s = "0" + s`** error de aliasing (1.3); `ref i = opt.value(); opt = None` error → `guard case .some(x) = opt`; no retengas `Span`/puntero/referencia a un `List` o `String` a través de mutación (interior origins).
29. **`guard`** (1.3) con `else` que no cae; `guard case .some(x) = opt` para bindear y salir; `comptime guard` para comptime.
30. **`match` sin `case _`** sobre `EnumLike` abierto o literales emite warning (1.3); un `case _` trailing sobre match cubierto avisa inalcanzable.
31. **`or_else` evalúa eager**: si el default es costoso o lanza, usa branch.
32. **`parallelize_over_rows` con tupla `(4, 2)`** (1.3); `Index(m, n)` donde una tupla basta → `(m, n)` (idiomatic-mojo §5).
33. **Legacy closures eliminadas** (1.3): lista de captura `{imm}`/`{var x}`/`{mut x}` y closure como valor; función pasada como parámetro comptime debe ser `thin`.
34. **`EnumLike` fuera del prelude** (1.3): `from std.builtin._enum import EnumLike`; solo para enums abiertos.
35. **`alloc`, `Layout`, `dealloc`, `OpaquePointer` fuera del prelude** (1.3): `from std.memory import ...`.
36. **`StringSlice`/`ImmStringSpan`/`ImmStringSlice` → `StringSpan`** (1.3); `MutStringSpan`/`MutStringSlice` eliminados (1.2); `ImmutAnyOrigin` → `ImmAnyOrigin` (1.3); `UntrackedOrigin` etc. → `UnsafeUntrackedOrigin` etc. (1.3); `OptionalPointer` etc. → `Optional[Pointer[T, origin]]` (1.3).
37. **`enum`/`union` son keywords** (1.3); un método sí puede llamarse `enum`/`union` (`Set.union()`).
38. **`()` como tipo de tuple vacío → `Tuple[]`** (1.2); `if var x := ...` roto (1.2: declara `var` antes).
39. **`async`/`await` warning** (1.2): `__async`/`__await` (inestables); no los uses en tests.
40. **`ConvertibleToPython`** (1.3): constructor único; `ConversionToPythonErrorType` si la conversión lanza; `Bool`/`Scalar` no lanzan, `String` sí.
41. **`c_pid_t` es `c_int`** (1.3); `c_char` unsigned en Linux/ARM (1.2).
42. **`--march`/`--mcpu`** (1.3): ahora sí fijan codegen; si el test mide rendimiento, revisa que el binario refleje la CPU real.
43. **`mojo debug` reenvía `--target-cpu`/`--target-accelerator`** (1.3); `mojo run` maneja `--print-*`; `mojo precompile` honra `--warn-on-unstable-apis`.
44. **`--max-expr-nesting-depth=<N>`** (1.3): sube el límite de 1000 niveles de anidamiento de expresiones si un script de generación produce expresiones más profundas.
45. **Diagnóstico de compilación lenta** (1.1/1.3, oculto): `--mlir-timing`, `--llvm-timing`, `--elaboration-stats`, `--parser-stats`, `--timing-json`, `--timing-file`; `--help-hidden` para verlos. Apunta `MODULAR_CACHE_DIR` a un directorio vacío para perfiles de pipeline completo.
46. **`--interpreter-libs=<ruta>`** (1.3, oculto): `external_call` en comptime (hasta 6 args puntero/64-bit, retorno 64-bit o nada; cache por nombre+contenido).
47. **`abi(.c)` / `abi("C")`** (1.3) y `external_call` para FFI C en tests que llaman a C.
48. **`assert_raises` no traga errores no coincidentes** (1.3): si el error no coincide, se propaga fuera del `with` y falla el test. No asumas que `assert_raises[T]()` captura cualquier error.
49. **`assert_equal` con `Optional`** (1.3): `assert_equal(opt, 5)` falla si `opt` es `.none`; para comprobar presencia, `assert_true(opt)` o `if case .some(_) = opt`.
50. **Crash de `mojo run`** (1.3): termina con la señal del programa; en macOS crash report suprimido (`MODULAR_DEBUG=macos-crash-report` para recuperarlo).
```
