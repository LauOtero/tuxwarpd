---
name: mojo-python-interop
description: Interoperabilidad Mojo↔Python en Mojo 1.3.0. Cubre PythonObject, PythonModuleBuilder (sin límite de argumentos posicionales desde 1.1), ConvertibleToPython unificado y ConversionToPythonErrorType (1.3), std.python.numpy multidimensional (1.1), llamadas a funciones y conversión de tipos. Úsala al necesitar llamar a Python desde Mojo o envolver structs Mojo para consumo desde Python. No existe std.json; usa EmberJSON o interop Python.
metadata:
  author: Tuxedo Team
---

# Interoperabilidad Mojo↔Python en Mojo 1.3.0

**⚠️ LIMITACIÓN Mojo 1.3.0**: La interoperabilidad con Python está disponible a través de `PythonObject`, `PythonModuleBuilder` y llamadas a funciones específicas. No existe un binding integral ni soporte para todos los tipos y funcionalidades de Python. **`std.json` NO existe** — usa EmberJSON (terceros) o interop Python para JSON/YAML.

**1.3 (breaking):** `Bool`, `Scalar` (incluido `Int`), `String`, `StringSpan` y `StringLiteral` conforman a `ConvertibleToPython`. Los constructores dedicados de `PythonObject` para estos tipos se **eliminaron**; la conversión implícita sigue funcionando a través del constructor único de `ConvertibleToPython`. `ConvertibleToPython` gana `ConversionToPythonErrorType` (default `Never`): `Bool` y `Scalar` no lanzan; `String` sigue lanzando `Error`. Si escribes código genérico acotado por `ConvertibleToPython`, asigna `ConversionToPythonErrorType` si la conversión lanza.

## Módulo `std.python`

```mojo
from std.python import Python, PythonObject
```

### `PythonObject`

Representa un objeto Python opaco en Mojo. Útil cuando necesitas llamar a métodos dinámicos o acceder a atributos que no tienen equivalente nativo en Mojo.

```mojo
def main() raises:
    var py_obj = Python.import_module("json")
    var data = py_obj.dumps({"key": "value"})   # llamada a función/método del módulo
    var s = String(py=data)                      # Python str → Mojo String
    print(s)
```

**1.3:** `PythonObject` ya no filtra una referencia de CPython por cada argumento posicional al llamar a un objeto Python, ni al asignar un ítem, atributo o elemento de set literal. Si tenías un bucle que llamaba a Python muchas veces con argumentos posicionales, la memoria ya no crece.

### `Python.import_module`

```mojo
def main() raises -> String:
    var json = Python.import_module("json")
    var s = String(py=json.dumps({"key": "value"}))
    return s
```

### Llamada a funciones y métodos

Los métodos y atributos de un `PythonObject` se invocan directamente (`obj.metodo(args)`), no con `.call(...)`.

```mojo
def main() raises -> String:
    var os = Python.import_module("os")
    var cwd = os.getcwd()                    # llamada directa
    return String(py=cwd)                    # Python str → Mojo String
```

```mojo
def main() raises -> Float64:
    var math = Python.import_module("math")
    var pi = math.pi                         # atributo del módulo
    return Float64(py=pi)                    # Python float → Mojo Float64
```

## Flujo de trabajo típico

### Llamar a una función Python

```mojo
def fetch_data(url: String) raises -> String:
    var requests = Python.import_module("requests")
    var resp = requests.get(url)
    return String(py=resp.text)
```

### Convertir tipos Python ↔ Mojo

| Tipo Python | Tipo Mojo | Conversión Python → Mojo | Conversión Mojo → Python |
|-------------|-----------|--------------------------|--------------------------|
| `int` | `Int` / `Int64` | `Int(py=py_obj)` | `PythonObject(mojo_int)` o `ConvertibleToPython` |
| `float` | `Float64` | `Float64(py=py_obj)` | `PythonObject(mojo_float)` |
| `str` | `String` | `String(py=py_obj)` | `PythonObject(mojo_string)` (1.3: vía `ConvertibleToPython`) |
| `bytes` | `List[UInt8]` | `List[UInt8](py=py_obj)` o método explícito | `PythonObject(mojo_bytes)` |
| `bool` | `Bool` | `Bool(py=py_obj)` | `PythonObject(mojo_bool)` |
| `list[T]` | `List[T]` | Conversión explícita elemento a elemento | Conversión explícita |
| `dict[K, V]` | `Dict[K, V]` | Conversión explícita | Conversión explícita |
| `None` | `None` | `PythonObject.none()` | `PythonObject.none()` |

**1.3:** `ConvertibleToPython` unifica la conversión Mojo → Python para `Bool`, `Scalar`, `String`, `StringSpan`, `StringLiteral` a través de un único constructor. Si escribes código genérico:

```mojo
def to_python_generic[T: ConvertibleToPython](value: T) -> PythonObject:
    return PythonObject(value)               # 1.3: constructor único
```

`ConversionToPythonErrorType` (default `Never`): si tu conversión lanza, asigna el tipo de error. `Bool` y `Scalar` no lanzan; `String` sigue lanzando `Error`.

### Conversión manual

```mojo
def py_to_int(py_val: PythonObject) -> Int:
    return Int(py=py_val)                    # Python int → Mojo Int

def mojo_to_py(int_val: Int) -> PythonObject:
    return PythonObject(int_val)             # Mojo Int → Python int (1.3: vía ConvertibleToPython)
```

**1.3 (breaking):** si tenías código que llamaba a constructores dedicados como `PythonObject.from_int(x)` o `PythonObject.from_string(s)`, esos constructores se eliminaron; usa `PythonObject(x)` (la conversión implícita sigue funcionando).

## NumPy multidimensional (1.1)

`std.python.numpy` maneja arrays NumPy multidimensionales, no solo 1-D:

```mojo
from std.python.numpy import copy_to_numpy_tensor, from_numpy_tensor
from std.utils.coord import Coord, Idx

var values: List[Float64] = [0, 1, 2, 3, 4, 5]
var arr = copy_to_numpy_tensor(values, Coord(Idx[2], Idx[3]))   # 2x3

var view = from_numpy_tensor[DType.float64, 2](arr)
var value = view[1, 2]
```

- `copy_to_numpy_tensor(span, shape)` copia un `Span` a un array NumPy nuevo con la forma dada (`Coord` con extensiones comptime `Idx[N]` o runtime `Int`).
- `from_numpy_tensor(dtype, rank)(arr)` toma prestado un array N-D C-contiguous como `NumPyView`, que guarda el buffer y su forma y se indexa como `view[i, j]`.
- Los `copy_to_numpy_array()` y `from_numpy_array()` 1-D existentes siguen sin cambios.

## Exponer Mojo a Python

### `PythonModuleBuilder` (1.1)

`PythonModuleBuilder.def_function()`, `PythonTypeBuilder.def_method()` y `PythonTypeBuilder.def_staticmethod()` ya **no tienen límite** de argumentos posicionales impuesto por la librería. Antes de 1.1 había un límite; ahora puedes exponer funciones con cualquier número de parámetros posicionales.

### Struct Mojo consumible desde Python

```mojo
@fieldwise_init
struct Punto(Copyable, Movable, Writable):
    var x: Float64
    var y: Float64

    def write_to(self, mut writer: Some[Writer]):
        writer.write("(", self.x, ", ", self.y, ")")

def main() raises:
    var p = Punto(3.0, 4.0)
    # Exportar para Python requiere PythonModuleBuilder + configuración de build
```

Para exponer un struct a Python, usa `PythonTypeBuilder` (dentro de `PythonModuleBuilder`) y declara los métodos que quieres exponer. No hay binding automático de structs Mojo a clases Python.

### `@export` no es interop con Python

`@export("name")` expone un símbolo en el artefacto compilado para código C/C++ con `abi(.c)`/`abi("C")` (1.3: `abi(.c)` preferido). **No** es un control de visibilidad entre módulos de Mojo ni un binding a Python. Para llamar Mojo desde Python usa el `PythonModuleBuilder`, no `@export`. En bibliotecas compartidas invocadas desde C/C++ hay que llamar a `initialize_runtime()` antes de usar la stdlib (`from std.runtime import initialize_runtime`; en 1.1+ `std.runtime.asyncrt` es privado).

## Manejo de errores

Mojo no tiene `Exception`; usa `try`/`except` con tipos de error de Mojo:

```mojo
def safe_python_call() raises -> String:
    try:
        var os = Python.import_module("os")
        var result = os.getcwd()
        return String(py=result)
    except e:
        return t"Error en llamada Python: {e}"
```

**1.3:** un `try` puede tener múltiples `except` tipados + un `except as e` final; los tipos heterogéneos se unifican a un tipo común o `Error`; **error de compilación** para tipos no manejados. Un error que no coincide con el `except` se propaga.

**1.3 (IOError):** si la interop Python toca ficheros (por ejemplo, `open(...)` en Mojo o funciones de `Path`), las operaciones lanzan `IOError` con `kind()` (`IOErrorKind` es un enum abierto: `match` necesita `case _`). `FileHandle` no es `Defaultable` y `close()` consume (`f^.close()`); `stdin`/`stdout`/`stderr` son `BorrowedFileDescriptor`.

**1.3 (`String(from_utf8=)` lanza):** si construyes un `String` desde bytes (por ejemplo, de `bytes` de Python), `String(from_utf8=bytes)` lanza `UTF8Error`; `UTF8Error.valid_up_to()` da el índice del byte inválido. Antes abortaba o devolvía un valor truncado.

**1.3 (`ord()` lanza):** `ord(text)` y `Codepoint(text)` lanzan si `text` no es exactamente un codepoint. `Codepoint.ord()` deprecado → `Codepoint(text)`.

**1.3 (`find()`/`rfind()` → `Optional[Int]`):** `s.find(x) == -1` es **siempre False**; `!= -1` **siempre True**; `if s.find(x):` es True **solo si se encuentra**. Usa `in`, `not in`, o `if case .some(i) = s.find(x)`.

## Limitaciones conocidas (Mojo 1.3.0)

| Limitación | Trabajo alternativo |
|------------|---------------------|
| `std.json` NO existe | Usar `EmberJSON` (terceros) o `Python.import_module("json")` |
| No hay binding para todos los tipos Python | Usar `PythonObject` como capa opaca |
| No hay soporte nativo para pandas | Usar interop Python o implementar equivalentes Mojo |
| No hay soporte para objetos Python con estado complejo | Evitar; usar `PythonObject` solo para operaciones simples |
| Las excepciones Python no se propagan automáticamente como tipos Mojo | Capturar errores dentro de la llamada Python; revisar el valor de retorno |
| `@export` no es binding a Python | Usar `PythonModuleBuilder` |
| Los structs Mojo no se exponen automáticamente a Python | Usar `PythonTypeBuilder` |

## Anti-patrones

- ❌ **No uses `//` para comentarios**: en Mojo es `#`.
- ❌ **No uses `let`**: eliminado en 1.0; `var`.
- ❌ **No uses `fn`**: eliminado en 1.1; `def`.
- ❌ **No uses `alias`**: eliminado en 1.1; `comptime`.
- ❌ **No uses `@parameter if`/`@parameter for`**: eliminados en 1.1; `comptime if`/`comptime for`.
- ❌ **No intentes `import std.json`**: no existe en Mojo 1.3.0; genera error de compilación.
- ❌ **No uses `PythonObject.call("metodo", args)`**: los métodos y atributos se invocan directamente (`obj.metodo(args)`).
- ❌ **No llames a `Python.call("pi", [])`**: `pi` no es callable; es un atributo (`math.pi`).
- ❌ **No uses `String(pi="Valor de π: {pi}")`**: no es sintaxis Mojo; usa `t"Valor de π: {pi}"` o `String(pi)`.
- ❌ **No uses `String(py=resp.text)` con un atributo que no es `str`**: verifica el tipo; si `text` es un `PythonObject` que envuelve un str, `String(py=resp.text)` funciona; si no, convierte primero.
- ❌ **No uses `Python.call("requests.get", ["https://example.com"])`**: `requests.get` no es un identificador de Mojo; importa el módulo y llama `requests.get(url)`.
- ❌ **No uses `except Exception as e:`**: Mojo no tiene `Exception`; usa `except e:` (error genérico `Error`) o `except T as e:` con un tipo de error Mojo.
- ❌ **No uses `PythonObject` para toda la lógica Python**: solo para operaciones específicas y simples.
- ❌ **No intentes convertir tipos complejos (listas anidadas, dicts con valores complejos) directamente**: usa `PythonObject` y métodos explícitos.
- ❌ **No ignores errores de conversión**: las conversiones entre Python y Mojo pueden fallar en tiempo de ejecución.
- ❌ **No asumas que las excepciones Python se propagan como tipos Mojo**: captura con `try`/`except` en el lado Mojo y verifica el retorno.
- ❌ **No uses constructores dedicados de `PythonObject` para `Bool`/`Int`/`String`** (eliminados en 1.3): usa `PythonObject(valor)` (vía `ConvertibleToPython`).
- ❌ **No uses `ConvertibleToPython` en código genérico sin `ConversionToPythonErrorType`** si la conversión lanza (1.3).
- ❌ **No uses `std.python.numpy.copy_to_numpy_array` para arrays N-D** (1.1): usa `copy_to_numpy_tensor(span, shape)`.
- ❌ **No uses `from_numpy_array` para arrays N-D** (1.1): usa `from_numpy_tensor(dtype, rank)(arr)`.
- ❌ **No uses `@export` para llamar Mojo desde Python**: usa `PythonModuleBuilder`; `@export` es ABI C (`abi(.c)`/`abi("C")`).
- ❌ **No uses `abi("C")` si puedes usar `abi(.c)`** (1.3): `abi(.c)` es la forma preferida.
- ❌ **No uses `String(from_utf8=)` sin `raises`** (1.3): lanza `UTF8Error`; `valid_up_to()`.
- ❌ **No uses `ord(text)` sin `raises`** si `text` es de runtime (1.3): lanza si no es exactamente un codepoint.
- ❌ **No uses `s.find(x) == -1`, `!= -1`, `>= 0`, `if s.find(x):`** (semántica rota en 1.3): `in`, `not in`, o `if case .some(i) = s.find(x)`.
- ❌ **No uses `Optional.Some`/`.None`** (eliminados en 1.3, sin alias): `.some`/`.none`.
- ❌ **No uses `String.capacity()`/`reserve()`** (1.3): `capacity_bytes()`/`reserve_bytes()`.
- ❌ **No uses `String.isspace()`** (1.2): `is_ascii_whitespace()`.
- ❌ **No uses `Int.MAX`/`UInt8.MIN`/`Float32.MAX_FINITE`** (1.3): `Int.max`/`UInt8.min`/`Float32.max_finite`.
- ❌ **No uses `TypeList.of`/`reflect[T].field`** (1.3): `TypeList.Of`/`reflect[T].Field`.
- ❌ **No uses `ParameterList.size`** (1.3): `ParameterList.length`.
- ❌ **No uses `IsTriviallyCopyable[T]`** (1.3): `is_trivially_copyable[T]`.
- ❌ **No uses `__del__is_trivial` etc.** (1.3): `__unsafe_is_trivially_*`.
- ❌ **No uses `@explicit_destroy("msg")`** (deprecado en 1.3): `not Deinitable else "msg"` o `Deinitable where cond else "msg"`.
- ❌ **No uses `EnumLike` desde el prelude** (1.3): `from std.builtin._enum import EnumLike`.
- ❌ **No uses `alloc`, `Layout`, `dealloc`, `OpaquePointer` sin import** (1.3): `from std.memory import ...`.
- ❌ **No uses `ptr[i]`, `p + i`, `p.load()`/`store()`, `p.free()`, `memmove()`, `UnsafePointer`, `alloc[T](n)`, `Layout.count`** (eliminados en 1.3): `unsafe_offset`, `unsafe_load`/`unsafe_store`, `dealloc(allocation^)`, `unsafe_memmove()`, `Pointer`, `alloc(Layout[T](length=n))`, `Layout[T](length=n)`.
- ❌ **No uses `MaybeUninit` como `ImplicitlyCopyable`** (1.3: `Copyable`, `.copy()`).
- ❌ **No uses `Pointer(unsafe_from_address=0)`** (aborta en 1.3): `Optional[Pointer]`.
- ❌ **No uses `Atomic[DType.int64]`** (1.1): `Atomic[Int64]`.
- ❌ **No uses `std.hashlib`** (1.2): `std.hash`.
- ❌ **No uses `std.builtin.simd`** (1.2): `std.simd`.
- ❌ **No uses `std.gpu`** (privado desde 1.1): `max.gpu`.
- ❌ **No uses `has_*_gpu_accelerator()`** (eliminado en 1.2): `default_accelerator().is_*_gpu()` (1.3, `max.gpu.host`) o `CompilationTarget.is_*_gpu()` (1.2).
- ❌ **No uses `std.sys.default_accelerator()`** (eliminado en 1.3): `from max.gpu.host import default_accelerator`.
- ❌ **No uses `std.sys.intrinsics.ballot()`** (eliminado en 1.3): `max.gpu.primitives.warp.vote()`.
- ❌ **No uses `readfirstlane()`/`sendmsg()`/`implicitarg_ptr()` desde `std.sys.intrinsics`** (movidos a `max.gpu.intrinsics`, 1.3).
- ❌ **No uses `CompilationTarget.default_accelerator()`, `.from()`, `.from_gpu_arch()`** (eliminados en 1.3).
- ❌ **No uses `std.runtime.asyncrt`** (privado desde 1.1): `initialize_runtime()` y `parallelism_level()` están en `std.runtime`.
- ❌ **No uses `StringSlice`/`ImmStringSpan`/`ImmStringSlice`** (1.3): `StringSpan`.
- ❌ **No uses `ImmutAnyOrigin`** (1.3): `ImmAnyOrigin`.
- ❌ **No uses `UntrackedOrigin`/`ImmUntrackedOrigin`/`MutUntrackedOrigin`** (1.3): `UnsafeUntrackedOrigin`/`ImmUnsafeUntrackedOrigin`/`MutUnsafeUntrackedOrigin`.
- ❌ **No uses `OptionalPointer`/`OptionalMutPointer`/`OptionalImmPointer`** (1.3): `Optional[Pointer[T, origin]]`.
- ❌ **No uses `enum`/`union` como identificadores** (keywords en 1.3; método sí puede llamarse `enum`/`union`).
- ❌ **No uses `()` como tipo de tuple vacío** (1.2): `Tuple[]`.
- ❌ **No uses `if var x := ...`** (roto en 1.2): declara `var` antes.
- ❌ **No uses `guard` con `else` que cae** (1.3): debe salir.
- ❌ **No uses `match` sin `case _` sobre `EnumLike` abierto o literales** (1.3: warning).
- ❌ **No uses `SIMD.cast()` cuando el rango importa** (1.3): `try_cast()` lanza `TryCastSIMDError`.
- ❌ **No uses `pow(base, exp)` para modular** (1.3): `pow(base, exp, mod)`.
- ❌ **No uses `**` con exponente entero asumiendo truncado a 32 bits** (1.3): no trunca; `Int ** -1` aborta en runtime.
- ❌ **No uses `divmod(x, 0.0)` esperando `(0.0, 0.0)`** (1.3): `(inf, nan)`/`(-inf, nan)`/`(nan, nan)`.
- ❌ **No uses `!=` con NaN esperando False** (1.3): devuelve True; `Bool(NaN)` es True.
- ❌ **No uses `s = "0" + s`** (error de aliasing en 1.3): variable temporal.
- ❌ **No retengas `Span`/puntero/referencia a un `String`/`List` a través de mutación** (interior origins, 1.3): error de compilación.
- ❌ **No uses `ref i = opt.value(); opt = None; use(i)`** (error en 1.3): `guard case .some(x) = opt`.
- ❌ **No uses `or_else` con default costoso o que lanza** (evalúa eager): usa branch.
- ❌ **No uses `async`/`await` sin prefijo** (warning en 1.2+): `__async`/`__await` (inestables); no los uses en APIs de interop.
- ❌ **No uses legacy closures** (`@__parameter`, `@__copy_capture`, `@__move_capture`, efecto `capturing`; eliminadas en 1.3): lista de captura `{imm}`/`{var x}`/`{mut x}` y closure como valor.
- ❌ **No uses `Index(m, n)`/`IndexList` donde una tupla basta** (idiomatic-mojo §5): `(m, n)`.
- ❌ **No uses `Int(block_idx.x)`** (idiomatic-mojo §3): ya es `Int`.
- ❌ **No uses `List[Int](1, 2, 3)`** (idiomatic-mojo §10): literal `[1, 2, 3]`.
- ❌ **No uses `rebind` sin justificar** (idiomatic-mojo §7): elimina cada `rebind` que añadas.
- ❌ **No uses `Span[Byte, origin_of(list)]`** (1.3): `Span[Byte, _]` o `type_of(Span(list))`.
- ❌ **No uses `c_pid_t` como `Int`** (1.3): `c_int`; `c_char` unsigned en Linux/ARM (1.2).
- ❌ **No uses `assert_raises` sin `[T]`/`error=`/`check=`** si necesitas comprobar tipo/valor/predicado (1.3: ampliado).
- ❌ **No uses `mojo test`** (no existe); usa `mojo run` + `TestSuite.discover_tests`.
- ❌ **No uses `mojo package`** (no existe); usa `mojo precompile` (salida `.mojoc`; `.mojopkg` eliminado en 1.1).
- ❌ **No uses `--namespace` en `mojo build`/`mojo run`**: es opción de `mojo precompile` y `mojo doc` (1.3).
- ❌ **No uses `-target mojoX.Y`** (no es flag de Mojo): fija la versión con `pixi add mojo=X.Y` / `pip install mojo==X.Y.Z`.
- ❌ **No uses `-Werror` ni `--release`** (no son flags de Mojo): usa `-O3` y `--warn-on-unstable-apis`.
- ❌ **No uses `--interpreter-libs` en `mojo build` para runtime** (1.3, oculto): es para `external_call` en comptime.
- ❌ **No uses `enum`/`union` como identificadores** (keywords en 1.3).
- ❌ **No uses `()` como tipo de tuple vacío** (1.2): `Tuple[]`.

## Reglas prácticas

1. **Para JSON**: usa `EmberJSON` (terceros) para JSON puro en Mojo, o `Python.import_module("json")` para prototipado.
2. **Para acceder a librerías Python**: `Python.import_module("nombre")` y llamadas directas `modulo.funcion(args)` / `obj.metodo(args)`. No uses `.call(...)`.
3. **Para conversión de tipos simples Python → Mojo**: constructores con `py=`: `Int(py=...)`, `Float64(py=...)`, `String(py=...)`, `Bool(py=...)`.
4. **Para conversión Mojo → Python (1.3)**: `PythonObject(valor)` funciona por `ConvertibleToPython` para `Bool`, `Scalar`, `String`, `StringSpan`, `StringLiteral`. En código genérico acotado por `ConvertibleToPython`, asigna `ConversionToPythonErrorType` si la conversión lanza.
5. **Para tipos complejos**: evalúa si necesitas realmente interop Python; si es esporádico, considera reimplementar en Mojo. Para listas/dicts, convierte explícitamente elemento a elemento.
6. **Siempre valida la entrada** antes de pasar a Python; los tipos deben ser compatibles.
7. **Documenta qué funciones Python** se están llamando y por qué no tienen equivalente nativo.
8. **Usa `PythonObject` como último recurso**; structs Mojo nativos son más rápidos, tipados y testeables.
9. **Para NumPy N-D (1.1)**: `copy_to_numpy_tensor(span, shape)` y `from_numpy_tensor(dtype, rank)(arr)`; `NumPyView` se indexa como `view[i, j]`. Los 1-D existentes (`copy_to_numpy_array`/`from_numpy_array`) siguen.
10. **Exponer Mojo a Python**: `PythonModuleBuilder.def_function()` / `PythonTypeBuilder.def_method()` / `def_staticmethod()` (1.1: sin límite de argumentos posicionales). `@export` no es binding a Python.
11. **`@export("name")` + `abi(.c)`** (1.3: preferido sobre `abi("C")`) para ABI C. Si usas `List`/`String` en la función exportada, llama a `initialize_runtime()` al inicio (`from std.runtime import initialize_runtime`; `std.runtime.asyncrt` privado desde 1.1).
12. **Errores en interop**: `try`/`except` con tipos Mojo (`except e:`, `except T as e:`); múltiples `except` tipados + `except as e` final (1.3). No hay `Exception`.
13. **`IOError`/`IOErrorKind` (1.3)**: si la interop toca ficheros, `e.kind()` clasifica (`.not_found`, `.permission_denied`, `invalid_data`, etc.). `IOErrorKind` es enum abierto (`match` necesita `case _`).
14. **`FileHandle` (1.3)**: no `Defaultable`; `close()` consume (`f^.close()`); `Optional[FileHandle]` mismo tamaño. `stdin`/`stdout`/`stderr` son `BorrowedFileDescriptor`; `print(file=...)` acepta `FileHandle`/`FileDescriptor`.
15. **`String(from_utf8=)` lanza `UTF8Error` (1.3)**: los parsers que construyen `String` desde bytes de Python deben `raises` y usar `e.valid_up_to()` para localizar el byte inválido.
16. **`ord(text)` y `Codepoint(text)` lanzan (1.3)** si `text` no es exactamente un codepoint; `Codepoint.ord()` deprecado → `Codepoint(text)`. En literales `ord("a")` nunca lanza.
17. **`find()`/`rfind()` → `Optional[Int]` (1.3)**: `s.find(x) == -1` es siempre False; `if s.find(x):` es True solo si se encuentra. Usa `in`, `not in`, o `if case .some(i) = s.find(x)`.
18. **`Optional.some`/`.none` (1.3, sin alias)**: `match`/`if case` usan `.some`/`.none`; `Optional(5)` sigue funcionando.
19. **`guard` (1.3)**: `guard case .some(x) = opt else: return` para salir temprano; `else` debe salir (`return`/`raise`/`break`/`continue`).
20. **`Int.max`/`UInt8.min`/`Float32.max_finite`** (1.3) en vez de `Int.MAX` etc.; `AddressSpace.shared`/`Ordering.sequential`; `TypeList.Of`/`reflect[T].Field`; `ParameterList.length`; `is_trivially_copyable[T]`/`is_trivially_movable[T]`/`is_trivially_deinitable[T]`; `__unsafe_is_trivially_*`.
21. **`@explicit_destroy("msg")`** (deprecado en 1.3) → `not Deinitable else "msg"` o `Deinitable where cond else "msg"`.
22. **`EnumLike` fuera del prelude (1.3)**: `from std.builtin._enum import EnumLike`; `enum`/`union` son keywords; `Writable` por defecto formatea por caso activo.
23. **`alloc`, `Layout`, `dealloc`, `OpaquePointer` fuera del prelude (1.3)**: `from std.memory import ...`.
24. **`Layout.length`** (1.3) en vez de `Layout.count`; `alloc[T](n)` → `alloc(Layout[T](length=n))` o `List`; `MaybeUninit` es `Copyable` (no `ImplicitlyCopyable`); `Pointer(unsafe_from_address=0)` aborta → `Optional[Pointer]`.
25. **Punteros (1.3)**: `ptr[i]`, `p + i`, `p.load()`/`store()`, `p.free()`, `memmove()`, `UnsafePointer` eliminados; `unsafe_offset(i)[]`, `unsafe_offset(i)`, `unsafe_load()`, `unsafe_store(v)`, `dealloc(allocation^)`, `unsafe_memmove()`, `Pointer`.
26. **`Atomic[Int64]`** (no `Atomic[DType.int64]`) (1.1).
27. **`SIMD.cast()` wrap; `try_cast()` lanza** (1.3); `pow(base, exp, mod)`; `**` con exponente entero no trunca; `Int ** -1` aborta; `divmod(x, 0.0)` → `(inf, nan)`; `!=` con NaN → True.
28. **`s = "0" + s`** error de aliasing (1.3); `ref i = opt.value(); opt = None` error → `guard case .some(x) = opt`; no retengas `Span`/puntero/referencia a un `String`/`List` a través de mutación (interior origins).
29. **`match` sin `case _`** sobre `EnumLike` abierto o literales emite warning (1.3); un `case _` trailing sobre match cubierto avisa inalcanzable.
30. **`or_else` evalúa eager**: si el default es costoso o lanza, usa branch.
31. **`parallelize_over_rows` con tupla `(4, 2)`** (1.3); `Index(m, n)` donde una tupla basta → `(m, n)` (idiomatic-mojo §5).
32. **Legacy closures eliminadas** (1.3): lista de captura `{imm}`/`{var x}`/`{mut x}` y closure como valor; función pasada como parámetro comptime debe ser `thin`.
33. **`String.capacity()`/`reserve()` → `capacity_bytes()`/`reserve_bytes()`** (1.3); `String.isspace()` → `is_ascii_whitespace()` (1.2); `std.hashlib` → `std.hash` (1.2); `std.builtin.simd` → `std.simd` (1.2); `std.gpu` → `max.gpu` (1.1).
34. **`has_*_gpu_accelerator()` → `default_accelerator().is_*_gpu()`** (1.3, `max.gpu.host`) o `CompilationTarget.is_*_gpu()` (1.2).
35. **`std.sys.default_accelerator()`** eliminado en 1.3 → `from max.gpu.host import default_accelerator`; `CompilationTarget.default_accelerator()`/`.from()`/`.from_gpu_arch()` eliminados.
36. **`std.sys.intrinsics.ballot()`** eliminado en 1.3 → `max.gpu.primitives.warp.vote()`; `readfirstlane()`/`sendmsg()`/`implicitarg_ptr()` movidos a `max.gpu.intrinsics`.
37. **`StringSlice`/`ImmStringSpan`/`ImmStringSlice` → `StringSpan`** (1.3); `MutStringSpan`/`MutStringSlice` eliminados (1.2); `ImmutAnyOrigin` → `ImmAnyOrigin` (1.3); `UntrackedOrigin` etc. → `UnsafeUntrackedOrigin` etc. (1.3); `OptionalPointer` etc. → `Optional[Pointer[T, origin]]` (1.3).
38. **`c_pid_t` es `c_int`** (1.3); `c_char` unsigned en Linux/ARM (1.2).
39. **`assert_raises` ampliado** (1.3): `[T]`, `error=...`, `check=...`; `assert_equal` con `Optional`; `__functions_in_module()` fix.
40. **`mojo run` termina con la señal del programa al crashear** (1.3): útil para `perf`/sanitizers y CI; en macOS crash report suprimido (`MODULAR_DEBUG=macos-crash-report` para recuperarlo).
41. **`mojo precompile --namespace`** (1.3): embebe namespace; `.mojoc` en `foo/bar/pkg.mojoc`; `mojo precompile --warn-on-unstable-apis` (1.3); `mojo doc --namespace` (1.3).
42. **`--march`/`--mcpu`** (1.3): ahora sí fijan codegen; `--sanitize thread` (1.3) no aborta antes de `main()`; `--max-expr-nesting-depth` (1.3).
43. **Diagnóstico de compilación** (1.1/1.3, oculto): `--mlir-timing`, `--llvm-timing`, `--elaboration-stats`, `--parser-stats`, `--timing-json`, `--timing-file`; `--help-hidden`.
44. **`--interpreter-libs=<ruta>`** (1.3, oculto): `external_call` en comptime (hasta 6 args puntero/64-bit, retorno 64-bit o nada; cache por nombre+contenido).
45. **`abi(.c)` preferido sobre `abi("C")`** (1.3); `external_call` en comptime con `--interpreter-libs`.
46. **`get_function_name()`** (1.3): nombre original a través de tipos de función variádica `thin`.
47. **`ConvertibleToPython` no traga errores**: si la conversión lanza, `raises` en el constructor; `String` lanza `Error`; `Bool`/`Scalar` no.
48. **`PythonObject` no filtra referencias** (1.3): bucles que llaman a Python con argumentos posicionales ya no crecen en memoria.
49. **`PythonModuleBuilder`** (1.1): sin límite de argumentos posicionales en `def_function`/`def_method`/`def_staticmethod`.
50. **`@export` no es interop con Python**: es ABI C (`abi(.c)`/`abi("C")`); para Python usa `PythonModuleBuilder`; para C/C++ llama a `initialize_runtime()` antes.

## Referencias

- [Mojo 1.3.0 release notes](https://mojolang.org/releases/v1.3.0/)
- [Mojo 1.2.0 release notes](https://mojolang.org/releases/v1.2.0/)
- [Mojo 1.1.0 release notes](https://mojolang.org/releases/v1.1.0/)
- [Mojo 1.0.0 release notes](https://mojolang.org/releases/v1.0.0/)
- [EmberJSON](https://github.com/modular/EmberJSON) — para JSON en Mojo puro
- `mojo-syntax` skill — sintaxis actual y elementos eliminados
- `mojo-c-ffi` skill — FFI C cuando el interop Python no basta
- `mojo-serialization` skill — serialización alternatives cuando `std.json` no está disponible
- `mojo-testing` skill — tests con `assert_raises` ampliado
- `mojo-api-design` skill — diseño de APIs con traits y `ConvertibleToPython`
```
