---
name: "mojo-serialization"
description: Serialización y deserialización en Mojo 1.3.0. Cubre la ausencia de std.json, el uso de EmberJSON (terceros) para JSON, la interop con Python para JSON/YAML (ConvertibleToPython unificado), la salida de texto con Writable/Writer (std.format), la serialización binaria con SIMD.as_bytes/from_bytes, Endian y FileHandle (con ownership en 1.3), el nuevo IOError/IOErrorKind, String(from_utf8=) que lanza UTF8Error, y las trampas silenciosas de 1.3 (find() → Optional[Int], ord() lanza, s = "0" + s). Úsala siempre que el usuario pida guardar, leer, parsear o convertir structs a JSON, YAML, texto o bytes en Mojo, aunque no diga "serializar".
metadata:
  author: Tuxedo Team
---

<!-- PAUTAS EDITORIALES
Capa de corrección para el conocimiento preentrenado sobre serialización en Mojo.
Cada línea cuesta contexto:
- Sé conciso. Tablas y código antes que prosa.
- No dupliques: lo que muestra un ejemplo se explica además en un párrafo.
- Incluye solo información que *difiera* de lo que generaría un modelo preentrenado.
- Compila cada ejemplo antes de añadirlo.
-->

# Serialización en Mojo 1.3.0

**No existe `std.json` en la stdlib de Mojo 1.3.0** (ni ningún módulo JSON/YAML en la documentación estable). Opciones: biblioteca de terceros o interop con Python.

**1.3 (breaking):** `String(from_utf8=...)` y `StringSpan(from_utf8=...)` **lanzan `UTF8Error`** (antes abortaban o devolvían). `UTF8Error.valid_up_to()` da el índice del byte inválido. Cualquier parser que construya `String` desde bytes debe manejar `raises`.

**1.3 (breaking):** `find()`/`rfind()` devuelven `Optional[Int]`. `s.find(x) == -1` es **siempre False**; `!= -1` **siempre True**; `if s.find(x):` es True **solo si se encuentra**. Busca estos patrones en cualquier parser/tokenizador.

## Qué usar

| Necesidad | Enfoque |
|-----------|---------|
| JSON en Mojo puro | **EmberJSON** (terceros) |
| JSON/YAML en prototipos o scripts | Interop con Python (`json`, `yaml`) |
| Texto legible / depuración | `Writable` + `Writer` (`std.format`) |
| Binario con orden de bytes | `SIMD.as_bytes` / `from_bytes` con `endian=` |
| Bytes a/desde fichero | `FileHandle.write_all` / `read_bytes` (lanzan `IOError` en 1.3) |
| Errores de E/S clasificados | `IOError` + `IOErrorKind` (1.3) |

## JSON

### EmberJSON (terceros; no verificado contra la documentación oficial)

```bash
pixi add emberjson
```

```mojo
from emberjson import parse, stringify

@fieldwise_init
struct Config(Copyable, Movable):
    var name: String
    var count: Int

def main() raises:
    var cfg = Config("demo", 3)
    var s = stringify(cfg)
    var back = parse[Config](s)
```

Comprueba la API y la versión en el repositorio de EmberJSON antes de depender de ella. Si EmberJSON construye `String` desde bytes UTF-8 en 1.3, necesita `raises` (por `String(from_utf8=)`).

### Parsear JSON desde bytes (1.3)

```mojo
def parse_json_bytes(bytes: List[UInt8]) raises -> String:
    try:
        var text = String(from_utf8=bytes)
        return text
    except e:
        print("UTF-8 inválido en el byte:", e.valid_up_to())
        raise e
```

`String(from_utf8=)` lanza `UTF8Error`; `valid_up_to()` indica dónde empieza el byte inválido. En 1.2 esto abortaba o devolvía un valor truncado; en 1.3 es un error manejable.

## YAML

No hay módulo YAML en la stdlib. Usa interop con Python (`yaml`) o una biblioteca de terceros.

### Interop con Python (1.3)

`Bool`, `Scalar` (incluido `Int`), `String`, `StringSpan` y `StringLiteral` conforman a `ConvertibleToPython`. Los constructores dedicados de `PythonObject` para estos tipos se eliminaron; la conversión implícita sigue funcionando a través del constructor único. `ConvertibleToPython` gana `ConversionToPythonErrorType` (default `Never`): `Bool` y `Scalar` no lanzan; `String` sigue lanzando `Error`.

```mojo
from std.python import Python, PythonObject

def load_yaml(path: String) raises -> PythonObject:
    var yaml = Python.import_module("yaml")
    var f = open(path, "r")
    var text = f.read()
    f^.close()                           # 1.3: close() consume
    return yaml.safe_load(text)
```

**1.3 (breaking):** si escribes código genérico acotado por `ConvertibleToPython`, asigna `ConversionToPythonErrorType` si la conversión lanza. Las conversiones no-raising pueden quitar `raises` del constructor.

## Texto: `Writable` y `Writer`

**Son para texto UTF-8, no para binario.** Viven en `std.format`; `Writable` y `Writer` también están en el prelude.

```mojo
from std.format import Writable, Writer

@fieldwise_init
struct Point(Writable):
    var x: Float64
    var y: Float64

    def write_to(self, mut writer: Some[Writer]):
        writer.write("(", self.x, ", ", self.y, ")")
```

- Sin `write_to`, la implementación por defecto usa reflexión y produce `Point(x=1.0, y=3.0)` (todos los campos deben ser `Writable`).
- **1.3:** la implementación por defecto de `Writable` formatea tipos `EnumLike` por su **caso activo** (`Shape.circle(3)` → `Shape.circle(3)`, `Shape.empty()` → `Shape.empty`), no por sus campos. Los tipos con `write_to`/`write_repr_to` propios (como `Optional` y `Bool`) no se ven afectados.
- `enum` y `union` (1.3) formatean por caso activo por defecto: `Level.low` → `Level.low`, `Shape.rect(2, 3)` → `Shape.rect(2, 3)`.
- En tipos mutuamente recursivos la reflexión por defecto cuelga el compilador: implementa `write_to`/`write_repr_to` a mano en al menos un tipo del ciclo.
- Es un formato de depuración, no un formato de intercambio estable.

**1.3 (reflexión interna):** la implementación por defecto de `Writable` usa `reflect[T].Field["x"]` (antes `reflect[T].field["x"]`); si tu código de serialización accede a la reflexión, usa `Field` en 1.3. `TypeList.of` → `TypeList.Of`, `ParameterList.size` → `ParameterList.length`, `IsTriviallyCopyable[T]` → `is_trivially_copyable[T]`.

## Binario

No existe `Reader`. Para bytes, usa `SIMD` con el parámetro `endian` (1.2; sustituye a `big_endian: Bool`).

```mojo
var wire = UInt16(8080).as_bytes[endian=.big]()   # [0x1F, 0x90]
var port = UInt16.from_bytes[endian=.big]([0x1F, 0x90])  # 8080
```

| Operación | API |
|-----------|-----|
| Entero → bytes | `x.as_bytes[endian=.big]()` |
| Bytes → entero | `UInt16.from_bytes[endian=.big](bytes)` |
| Convertir valor a orden de red | `x.to_endian[.big]()` / `UInt16.from_endian[.big](v)` |
| Orden nativo | `Endian.native()` |
| Escribir a fichero | `f.write_all(bytes: Span[UInt8])` (propaga `IOError` en 1.3) |
| Leer de fichero | `f.read_bytes() -> List[UInt8]` (propaga `IOError` en 1.3) |
| Carga cruda | `Pointer[Scalar[dtype]].unsafe_load[width=N]()` (1.3) |

Notas:

- Sin `endian`, el valor por defecto es el orden nativo del destino: fíjalo siempre en formatos de intercambio.
- **1.3:** `FileHandle.write_all` y `read_bytes` lanzan `IOError` (antes `Error` genérico). Si necesitas clasificar el fallo, usa `e.kind()` (`IOErrorKind` es un enum abierto: `match` necesita `case _`).
- **1.3:** `FileHandle` ya no es `Defaultable` y `close()` **consume** (`f^.close()`). Usa `Optional[FileHandle]` (mismo tamaño) para un fichero que puede no estar abierto.
- `is_big_endian()` / `is_little_endian()` están deprecadas (1.2): compara `Endian.native()` con `.big` o `.little`.
- **1.3:** `hash(ptr, len)` está eliminado; para bytes, `hash_bytes(ImmSpan[Byte])`. `std.hashlib` → `std.hash` (1.2).
- **1.3:** `ptr[i]`, `p + i`, `p += i`, `p.load()`/`p.store()`, `p.init_pointee_move`/`copy` están **eliminados**. Para leer/escribir buffers crudos: `ptr.unsafe_offset(i)[]`, `ptr.unsafe_load()`, `ptr.unsafe_store(v)`, `ptr.unsafe_write(v)` / `ptr.unsafe_write(copy=v)`.
- **1.3:** `UnsafePointer` está eliminado; usa `Pointer` (con `unsafe_*` para operaciones sin comprobación). `alloc[T](n)` está eliminado; usa `alloc(Layout[T](length=n))` o `List`. `Layout.count` → `length`. `p.free()` → `dealloc(allocation^)`. `memmove()` → `unsafe_memmove()`.
- **1.3:** `MaybeUninit` es `Copyable` (no `ImplicitlyCopyable`); copia con `.copy()`. `Pointer(unsafe_from_address=0)` **aborta** en CPU; usa `Optional[Pointer]` para representar null.
- **1.3:** `SIMD.cast()` envuelve (wrap); `SIMD.try_cast()` lanza `TryCastSIMDError` si algún lane está fuera de rango. Úsalos al convertir bytes a tipos más estrechos.
- **1.3:** `**` con exponente entero no trunca a 32 bits; `Int ** -1` aborta en runtime. `divmod(x, 0.0)` devuelve `(inf, nan)`/`(-inf, nan)`/`(nan, nan)`. `!=` con NaN devuelve True; `Bool(NaN)` es True. `hash(-0.0) == hash(0.0)`.

## Ficheros: `FileHandle`, `IOError` y `BorrowedFileDescriptor` (1.3)

### `FileHandle` con ownership

```mojo
from std.io import FileHandle

def read_all(path: String) raises -> List[UInt8]:
    var f = open(path, "r")          # FileHandle
    try:
        return f.read_bytes()
    finally:
        f^.close()                   # close() consume; lanza si falla
```

- `FileHandle` **ya no es `Defaultable`**; usa `Optional[FileHandle]` si el fichero puede no estar abierto (mismo tamaño).
- `close()` **consume** (`f^.close()`); antes se llamaba `f.close()` sin `^` y dejaba el handle en estado inválido.
- `read_bytes()` >2 GiB funciona en macOS (fix 1.3; antes abortaba).
- `Path.read_bytes()` (1.3): los errores incluyen la ruta del fichero.
- `TemporaryDirectory` (1.3): borra symlinks internos al limpiar (antes fallaba).

### `IOError` / `IOErrorKind` (1.3)

```mojo
from std.io import IOError, IOErrorKind

def load(path: String) raises -> List[UInt8]:
    try:
        var f = open(path, "r")
        var bytes = f.read_bytes()
        f^.close()
        return bytes
    except e:
        if e.kind() == .not_found:
            print("no existe:", path)
            return List[UInt8]()
        elif e.kind() == .permission_denied:
            raise e
        else:
            raise e
```

`IOErrorKind` incluye `not_found`, `permission_denied`, `invalid_data`, `would_block`, `interrupted`, `broken_pipe`, `address_in_use`, `uncategorized`, etc. Es un **enum abierto** (`_enum_is_exhaustive = False`): `match` necesita `case _`.

Lanzan `IOError`: `open()`, `FileHandle`, métodos de `Path` que leen/escriben/listan, `RawFileDescriptor.read_bytes()`/`fchdir()`/`close()`, `FileDescriptor.close()`, funciones de `std.os` (`mkdir`, `remove`, `listdir`).

### `stdin` / `stdout` / `stderr` (1.3)

Son `BorrowedFileDescriptor` (no `RawFileDescriptor`). `print(file=...)` acepta `FileHandle` o `FileDescriptor` por conversión implícita:

```mojo
with open("log.txt", "w") as f:
    print("hello", file=f)
```

### `FileDescriptor` linear (1.3)

`FileDescriptor` es owning/linear: `fd^.close()` explícito, movable no copyable. `BorrowedFileDescriptor` es copiable no propietario con el origen del dueño.

## Parseo de texto: `guard`, `find()` y `ord()` (1.3)

### `guard case` para desempaquetar `Optional` (1.3)

`guard` sale temprano si un patrón no coincide; los bindings del patrón exitoso permanecen en scope. El `else` **debe salir** (`return`/`raise`/`break`/`continue`).

```mojo
def parse_kv(line: String) -> Tuple[String, Int]:
    guard case .some(eq) = line.find("=") else:
        return ("", -1)
    var key = String(line[byte=:eq])
    var val_str = String(line[byte=eq + 1:])
    return (key, Int(val_str))
```

### `Optional.some` / `.none` (1.3, breaking sin alias)

`.Some`/`.None` **eliminados**; `.some`/`.none` sin alias. Construir un `Optional` no cambia (`Optional(5)`).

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

### `ord(text)` y `Codepoint(text)` lanzan (1.3)

```mojo
var text = String("🔥")
var codepoint = ord(text)          # raises si no es exactamente un codepoint
comptime letter = ord("a")         # 97; en literal nunca lanza
```

`Codepoint.ord()` → `Codepoint(text)` (1.3). En un parser que recorre codepoints de una `String` de runtime, maneja `raises`.

### `String.capacity()` / `reserve()` → `capacity_bytes()` / `reserve_bytes()` (1.3)

`String.isspace()` → `is_ascii_whitespace()` (1.2). `String.upper()`/`lower()` (1.3) aplican todos los mapeos Unicode especiales (`"ᾳ".upper() == "ΑΙ"`, `"İ".lower()` conserva el punto). `splitlines()` (1.3) ya no trata tab como salto.

### Trampa silenciosa: `find()`/`rfind()` y `-1` (1.3)

`s.find(x)` devuelve `Optional[Int]`. Esto compila pero da respuesta incorrecta:

```mojo
# INCORRECTO — semántica rota silenciosa
if line.find("=") == -1: ...       # siempre False
if line.find("=") != -1: ...       # siempre True
if line.find("="): ...             # True solo si se encuentra (antes: True si faltaba)
var eq = line.find("=")
if eq >= 0: ...                    # ya no compila

# CORRECTO
if "=" not in line: ...
if "=" in line: ...
if case .some(eq) = line.find("="): ...
guard case .some(eq) = line.find("=") else: return ...
```

### Aliasing al construir strings (1.3)

`s = "0" + s` produce error de aliasing (un span del mismo string leído y el resultado construido en la misma expresión). Usa variable temporal:

```mojo
# INCORRECTO
s = "0" + s

# CORRECTO
var padded = "0" + s
s = padded^
```

### Interior origins (1.3)

`String.unsafe_ptr()`, `String.unsafe_ptr_mut()`, `as_c_string_span()`, `split_at_grapheme()`, `codepoints()`, `bytes()`, `StringSpan(string)`, `Optional.value()`/`unsafe_value()`/`__getitem__()` devuelven referencias con **origen interior**. Mutar el `String` (reasignación, `+=`, `mut self`) invalida esas referencias; usarlas después es error de compilación.

```mojo
# INCORRECTO — span retenido tras mutación
for c in s.codepoints():
    s += String(c)  # error: use of invalidated interior reference

# CORRECTO — construir en variable temporal
var result = String("")
for c in s.codepoints():
    result += String(c)
```

## Anti-patrones

- **No intentes `import std.json`**: no existe.
- **No uses `Writer`/`Writable` para escribir binario**: `writer.write(UInt32(...))` escribe el número en decimal, no 4 bytes.
- **No inventes un trait `Reader`**: no existe en la stdlib.
- **No importes `Writer` desde `std.io`**: está documentado en `std.format` (también en el prelude).
- **No uses `json` de Python si el rendimiento importa**: usa EmberJSON.
- **No concatenes con `+=` en bucle para construir salida**: escribe a un `Writer` (un `String` lo es).
- **No asumas que un struct es serializable por defecto**: necesita `Writable` (solo texto) o una biblioteca con reflexión.
- **No uses `s.find(x) == -1`, `!= -1`, `>= 0`, `if s.find(x):`** (semántica rota silenciosa en 1.3): `in`, `not in`, o `if case .some(i) = s.find(x)`.
- **No construyas `String` desde bytes con `from_utf8=` sin `raises`** (lanza `UTF8Error` en 1.3); usa `e.valid_up_to()` para localizar el byte inválido.
- **No uses `ord(text)` sin `raises`** si `text` es de runtime (lanza si no es exactamente un codepoint, 1.3).
- **No uses `Codepoint.ord()`**: deprecado; `Codepoint(text)` (1.3).
- **No uses `String.capacity()`/`reserve()`** (eliminados en 1.3): `capacity_bytes()`/`reserve_bytes()`.
- **No uses `String.isspace()`** (deprecado en 1.2): `is_ascii_whitespace()`.
- **No uses `big_endian=True`/`False`** (deprecado en 1.2): `endian=.big`/`.little`.
- **No uses `is_big_endian()`/`is_little_endian()`** (deprecados en 1.2): `Endian.native()` comparado con `.big`/`.little`.
- **No uses `hash(ptr, len)`** (eliminado en 1.3): `hash_bytes(ImmSpan[Byte])`.
- **No uses `std.hashlib`** (renombrado en 1.2): `std.hash`.
- **No uses `std.builtin.simd`** (renombrado en 1.2): `std.simd`.
- **No uses `std.gpu`** (privado desde 1.1): `max.gpu`.
- **No uses `has_*_gpu_accelerator()`** (eliminado en 1.2): `default_accelerator().is_*_gpu()` (1.3, `max.gpu.host`) o `CompilationTarget.is_*_gpu()` (1.2).
- **No uses `std.sys.default_accelerator()`** (eliminado en 1.3): `from max.gpu.host import default_accelerator`.
- **No uses `FileHandle` como `Defaultable`** (1.3): `Optional[FileHandle]`.
- **No uses `f.close()` sin `^`** (1.3): `close()` consume; `f^.close()`.
- **No uses `stdin`/`stdout`/`stderr` como `RawFileDescriptor`** (1.3): `BorrowedFileDescriptor`; `print(file=...)` acepta `FileHandle`/`FileDescriptor`.
- **No uses `IOError` sin `kind()`** si necesitas clasificar (1.3): `e.kind()` con `match` y `case _` (enum abierto).
- **No uses `except` único para varios errores**: 1.3 admite múltiples `except T as e` + `except as e` final; tipos heterogéneos se unifican a un tipo común o `Error`.
- **No uses `try` que lance tipos no manejados**: 1.3 reporta error de compilación para tipos no manejados.
- **No uses `Optional.Some`/`.None`** (eliminados en 1.3, sin alias): `.some`/`.none`.
- **No uses `ptr[i]`, `p + i`, `p += i`** (eliminados en 1.3): `unsafe_offset(i)[]`, `unsafe_offset(i)`.
- **No uses `p.load()`/`p.store(v)`** (eliminados en 1.3): `unsafe_load()`/`unsafe_store(v)`.
- **No uses `p.init_pointee_move(v)`/`init_pointee_copy(v)`** (eliminados en 1.3): `unsafe_write(v)`/`unsafe_write(copy=v)`.
- **No uses `p.free()`, `memmove()`, `UnsafePointer`** (eliminados en 1.3): `dealloc(allocation^)`, `unsafe_memmove()`, `Pointer`.
- **No uses `alloc[T](n)`** (eliminado en 1.3): `alloc(Layout[T](length=n))` o `List`.
- **No uses `Layout(count=)` / `Layout.count()`** (eliminado en 1.3): `length`.
- **No uses `MaybeUninit` como `ImplicitlyCopyable`** (1.3: `Copyable`, `.copy()`).
- **No uses `Pointer(unsafe_from_address=0)`** (aborta en 1.3): `Optional[Pointer]`.
- **No uses `Atomic[DType.int64]`** (eliminado en 1.1): `Atomic[Int64]`.
- **No uses `Int.MAX`/`UInt8.MIN`/`Float32.MAX_FINITE`** (1.3): `Int.max`/`UInt8.min`/`Float32.max_finite`.
- **No uses `TypeList.of`/`reflect[T].field`** (1.3): `TypeList.Of`/`reflect[T].Field`.
- **No uses `ParameterList.size`** (1.3): `ParameterList.length`.
- **No uses `IsTriviallyCopyable[T]`** (1.3): `is_trivially_copyable[T]`.
- **No uses `__del__is_trivial` etc.** (eliminado en 1.3): `__unsafe_is_trivially_*`.
- **No uses `@explicit_destroy("msg")`** (deprecado en 1.3): `not Deinitable else "msg"` o `Deinitable where cond else "msg"`.
- **No uses `EnumLike` desde el prelude** (1.3): `from std.builtin._enum import EnumLike`.
- **No uses `alloc`, `Layout`, `dealloc`, `OpaquePointer` sin import** (1.3): `from std.memory import ...`.
- **No uses `StringSlice`/`ImmStringSpan`/`ImmStringSlice`** (1.3): `StringSpan`.
- **No uses `ImmutAnyOrigin`** (1.3): `ImmAnyOrigin`.
- **No uses `UntrackedOrigin`/`ImmUntrackedOrigin`/`MutUntrackedOrigin`** (1.3): `UnsafeUntrackedOrigin`/`ImmUnsafeUntrackedOrigin`/`MutUnsafeUntrackedOrigin` (los antiguos siguen).
- **No uses `OptionalPointer`/`OptionalMutPointer`/`OptionalImmPointer`** (1.3): `Optional[Pointer[T, origin]]`.
- **No uses `enum`/`union` como identificadores** (keywords en 1.3; método sí puede llamarse `enum`/`union`).
- **No uses `()` como tipo de tuple vacío** (1.2): `Tuple[]`.
- **No uses `if var x := ...`** (roto en 1.2): declara `var` antes.
- **No uses `guard` con `else` que cae** (1.3): debe salir.
- **No uses `match` sin `case _` sobre `EnumLike` abierto o literales** (1.3: warning).
- **No uses `SIMD.cast()` cuando el rango importa** (1.3): `try_cast()` lanza `TryCastSIMDError`.
- **No uses `pow(base, exp)` para modular** (1.3): `pow(base, exp, mod)`.
- **No uses `**` con exponente entero asumiendo truncado a 32 bits** (1.3): no trunca; `Int ** -1` aborta en runtime.
- **No uses `divmod(x, 0.0)` esperando `(0.0, 0.0)`** (1.3): `(inf, nan)`/`(-inf, nan)`/`(nan, nan)`.
- **No uses `!=` con NaN esperando False** (1.3): devuelve True; `Bool(NaN)` es True.
- **No uses `s = "0" + s`** (error de aliasing en 1.3): variable temporal.
- **No retengas `Span`/puntero/referencia a un `String` o `List` a través de una mutación** (interior origins, 1.3): error de compilación.
- **No uses `ref i = opt.value(); opt = None; use(i)`** (error en 1.3): `guard case .some(x) = opt`.
- **No uses `or_else` con default costoso o que lanza** (evalúa eager): usa branch.
- **No uses `async`/`await` sin prefijo** (warning en 1.2+): `__async`/`__await` (inestables); no los uses en APIs de serialización.
- **No uses legacy closures** (`@__parameter`, `@__copy_capture`, `@__move_capture`, efecto `capturing`; eliminadas en 1.3): lista de captura `{imm}`/`{var x}`/`{mut x}` y closure como valor.
- **No uses `fn`, `alias`, `let`, `@parameter if/for`** (eliminados en 1.1): `def`, `comptime`, `var`, `comptime if/for`.
- **No uses `ConvertibleToPython` con constructores dedicados** (1.3): constructor único + `ConversionToPythonErrorType`.
- **No uses `Index(m, n)`/`IndexList` donde una tupla basta** (idiomatic-mojo §5): `(m, n)`.
- **No uses `Int(block_idx.x)`** (idiomatic-mojo §3): ya es `Int`.
- **No uses `List[Int](1, 2, 3)`** (idiomatic-mojo §10): literal `[1, 2, 3]`.
- **No uses `rebind` sin justificar** (idiomatic-mojo §7): elimina cada `rebind` que añadas.
- **No uses `Span[Byte, origin_of(list)]`** (1.3): `Span[Byte, _]` o `type_of(Span(list))`.
- **No uses `c_pid_t` como `Int`** (1.3): `c_int` (32 bits; `waitpid` con `-1` se compara bien).
- **No uses `c_char` como signed** (1.2): unsigned en Linux/ARM (AAPCS64), signed en x86-64/macOS.
- **No uses `write_bytes` si el error importa**: aborta; `write_all` propaga `IOError` (1.3).
- **No uses `std.runtime.asyncrt`** (privado desde 1.1): `initialize_runtime()` y `parallelism_level()` están en `std.runtime`.
- **No uses `--interpreter-libs` en `mojo build` para runtime**: es para `external_call` en comptime (1.3, oculto).

## Reglas prácticas

1. **No hay `std.json` ni `std.yaml` en 1.3**: EmberJSON (terceros) o interop con Python.
2. **Para construir `String` desde bytes**: `String(from_utf8=bytes)` lanza `UTF8Error` (1.3); maneja `raises` y usa `e.valid_up_to()` para localizar el byte inválido.
3. **Para buscar subcadenas en un parser**: `x in s` / `x not in s` / `if case .some(i) = s.find(x)` / `guard case .some(i) = s.find(x) else: ...`. Nunca `find() == -1` (roto en 1.3).
4. **Para `Optional`**: `match` con `.some`/`.none` (1.3, sin `.Some`/`.None`); `guard case .some(x) = opt` para salir temprano; `or_else(default)` si el default es barato; `if case .some(x) = opt` para branch por presencia.
5. **`guard`** (1.3) para parsing con salida temprana; `else` debe salir (`return`/`raise`/`break`/`continue`).
6. **`Writable`/`Writer`** solo para texto UTF-8 (de `std.format` o prelude); no para binario. `writer.write(UInt32(...))` escribe el número en decimal.
7. **`Writable` por defecto** (1.3): formatea `EnumLike`/`enum`/`union` por caso activo (`Shape.circle(3)`, `Level.low`); los campos no se listan. Si necesitas otro formato, implementa `write_to`/`write_repr_to`.
8. **Binario**: `SIMD.as_bytes[endian=.big]()` / `UInt16.from_bytes[endian=.big](bytes)`; fija siempre `endian` en formatos de intercambio (el default es nativo).
9. **`Endian.native()`** (1.2+) en vez de `is_big_endian()`/`is_little_endian()` (deprecados).
10. **Bytes a/desde fichero**: `f.write_all(span)` / `f.read_bytes()`. En 1.3 lanzan `IOError`; clasifica con `e.kind()` (`IOErrorKind` es enum abierto: `case _`).
11. **`FileHandle` en 1.3**: no `Defaultable`; `close()` consume (`f^.close()`); `Optional[FileHandle]` mismo tamaño. `f.read_bytes()` >2 GiB funciona en macOS (fix 1.3).
12. **`stdin`/`stdout`/`stderr`** son `BorrowedFileDescriptor` (1.3); `print(file=...)` acepta `FileHandle`/`FileDescriptor`.
13. **`FileDescriptor`** es linear/owning: `fd^.close()`; `BorrowedFileDescriptor` es copiable no propietario.
14. **`hash_bytes(span)`** (1.3) para bytes; `hash()` sigue siendo `Hashable` (para listas elemento a elemento). `std.hashlib` → `std.hash` (1.2).
15. **Buffers crudos en 1.3**: `Pointer` (no `UnsafePointer`), `ptr.unsafe_offset(i)[]`, `ptr.unsafe_load()`, `ptr.unsafe_store(v)`, `ptr.unsafe_write(v)`/`ptr.unsafe_write(copy=v)`. `alloc(Layout[T](length=n))` o `List`; `dealloc(allocation^)`; `unsafe_memmove()`.
16. **`MaybeUninit`** es `Copyable` (no `ImplicitlyCopyable`) en 1.3: `.copy()` explícito. `Pointer(unsafe_from_address=0)` aborta; `Optional[Pointer]` para null.
17. **`Layout`** usa `length` (1.3); `alloc`/`Layout`/`dealloc`/`OpaquePointer` fuera del prelude: `from std.memory import ...`.
18. **`SIMD.cast()` wrap; `try_cast()` lanza** (1.3): usa `try_cast` al convertir bytes a tipos más estrechos cuando el rango importa.
19. **`**` con exponente entero no trunca** (1.3); `Int ** -1` aborta; `divmod(x, 0.0)` → `(inf, nan)`/`(nan, nan)`; `!=` con NaN → True; `hash(-0.0) == hash(0.0)`.
20. **`s = "0" + s`** error de aliasing (1.3); variable temporal.
21. **Interior origins** (1.3): no retengas `Span`/puntero/referencia a un `String`/`List` a través de mutación (`+=`, `append`, reasignación); `String.unsafe_ptr()`, `StringSpan(string)`, `as_c_string_span()`, `codepoints()`, `bytes()`, `split_at_grapheme()` devuelven origen interior.
22. **`String.capacity()`/`reserve()` → `capacity_bytes()`/`reserve_bytes()`** (1.3); `String.isspace()` → `is_ascii_whitespace()` (1.2); `String.upper()`/`lower()` aplican todos los mapeos Unicode (1.3); `splitlines()` no trata tab como salto (1.3).
23. **`ord(text)` y `Codepoint(text)` lanzan** (1.3) si no es exactamente un codepoint; `Codepoint.ord()` deprecado; `ord("a")` en literal nunca lanza.
24. **`PythonObject`** (1.3): constructor único + `ConvertibleToPython`; `ConversionToPythonErrorType` si la conversión lanza. `Bool`/`Scalar` no lanzan; `String` sí.
25. **`TemporaryDirectory`** (1.3): borra symlinks internos al limpiar (antes fallaba).
26. **`os.path.join`** (1.1): separador según ruta acumulada (`join("/", "a", "b") == "/a/b"`). `os.stat()` en macOS: `st_mode` y nanosegundos arreglados (1.1).
27. **`Counter.most_common(n)`** con `n` grande (1.1): devuelve todos (antes abortaba).
28. **`input()`** (1.3): no pierde último char sin newline, ni EOF tras primera línea en pipe.
29. **`String.split("")`** (1.2): no pone slice vacío final fuera de rango.
30. **`Process.run()`** (1.3): pasa los argumentos reales al hijo (antes copias o memoria liberada).
31. **`base64.b64decode()`** (1.1): lanza si longitud no divisible por 4; ignora whitespace ASCII; `validate` eliminado.
32. **`EnumLike` fuera del prelude** (1.3): `from std.builtin._enum import EnumLike`; `enum`/`union` son keywords (1.3); `Writable` por defecto formatea por caso activo.
33. **`enum`/`union` no son identificadores** (1.3); método sí puede llamarse `enum`/`union`.
34. **`@explicit_destroy("msg")`** (deprecado en 1.3): `not Deinitable else "msg"` o `Deinitable where cond else "msg"`.
35. **`__del__is_trivial` etc.** → `__unsafe_is_trivially_*` (1.3); para leer, `is_trivially_copyable[T]`, `is_trivially_movable[T]`, `is_trivially_deinitable[T]`.
36. **`Int.MAX`/`UInt8.MIN`/`Float32.MAX_FINITE` → `.max`/`.min`/`.max_finite`** (1.3); `AddressSpace.SHARED`/`Ordering.SEQUENTIAL` → `.shared`/`.sequential`; `TypeList.of`/`reflect[T].field` → `Of`/`Field`; `ParameterList.size` → `length`.
37. **`Tuple` no requiere `Movable`** (1.3); `Tuple(init_with=)` para construir in place; trivial si los elementos lo son; `Tuple.first_of[T]()` (1.2).
38. **`Atomic[Int64]`** (no `Atomic[DType.int64]`) (1.1).
39. **`pow(base, exp, mod)`** disponible (1.3).
40. **`assert_raises` ampliado** (1.3): `[T]`, `error=...`, `check=...`; `assert_equal` con `Optional`; `__functions_in_module()` fix.
41. **`StringSlice`/`ImmStringSpan`/`ImmStringSlice` → `StringSpan`** (1.3); `MutStringSpan`/`MutStringSlice` eliminados (1.2).
42. **`ImmutAnyOrigin` → `ImmAnyOrigin`** (1.3); `UntrackedOrigin` etc. → `UnsafeUntrackedOrigin` etc. (1.3).
43. **`OptionalPointer` etc. → `Optional[Pointer[T, origin]]`** (1.3).
44. **`c_pid_t` es `c_int`** (1.3); `c_char` unsigned en Linux/ARM (1.2).
45. **`--interpreter-libs=<ruta>`** (1.3, oculto): `external_call` en comptime (hasta 6 args puntero/64-bit, retorno 64-bit o nada).
46. **`abi(.c)` / `abi("C")`** (1.3) y `external_call` para FFI C.
47. **`mojo run` maneja `--print-*`** (1.3); `mojo debug` reenvía targets; `mojo precompile` honra `--warn-on-unstable-apis`.
48. **`--sanitize thread`** (1.3): no aborta antes de `main()`; TSan sin falsas carreras.
49. **Crash de `mojo run`** (1.3): termina con la señal del programa; en macOS crash report suprimido (`MODULAR_DEBUG=macos-crash-report`).
50. **`--march`/`--mcpu`** (1.3): ahora sí fijan codegen; útiles si serializas para una CPU concreta.
```
