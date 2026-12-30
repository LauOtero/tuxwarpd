---
name: mojo-api-design
description: Diseña APIs idiomáticas en Mojo 1.3.0. Cubre traits (Some[], where ... else, not Trait), enum y union (1.3), guard (1.3), @fieldwise_init, @implicit, convenciones de argumentos (imm/mut/var/deinit/out/ref), Optional con match e if case en lugar de centinelas, StringSpan/ImmSpan en lugar de tipos propietarios, interior origins (1.3), IOError/IOErrorKind (1.3), @export (ABI, no visibilidad), @deprecated y @doc_hidden. Úsala al diseñar bibliotecas o structs públicos.
metadata:
  author: Tuxedo Team
---

<!-- PAUTAS EDITORIALES
Capa de corrección para el conocimiento preentrenado sobre diseño de APIs en Mojo.
Cada línea cuesta contexto:
- Sé conciso. Tablas y código antes que prosa.
- No dupliques: lo que muestra un ejemplo no se explica además en un párrafo.
- Incluye solo lo que *difiera* de lo que generaría un modelo preentrenado.
- Compila cada ejemplo antes de añadirlo (la documentación oficial puede ir por detrás).
-->

# Diseño de APIs en Mojo 1.3.0

Una API Mojo idiomática usa traits para interfaces, `enum`/`union` para tipos de casos, `@fieldwise_init` para datos, `@implicit` con moderación, `guard` para salidas tempranas y convenciones de argumentos que reflejan la propiedad. El objetivo es que el código del llamador sea claro y que el compilador verifique los contratos.

Verificado contra las notas de Mojo 1.3.0 y la documentación de mojolang.org. Toda función se declara con `def`. `fn`, `alias`, `let` y `@parameter if/for` están eliminados.

## Traits como interfaces

```mojo
trait Shape:
    def area(self) -> Float64: ...   # `...` = método requerido

@fieldwise_init
struct Circle(Shape):
    var radius: Float64

    def area(self) -> Float64:
        return 3.14159 * self.radius * self.radius

@fieldwise_init
struct Square(Shape):
    var side: Float64

    def area(self) -> Float64:
        return self.side * self.side

def describe(shape: Some[Shape]) -> Float64:   # azúcar de def describe[T: Shape, //](shape: T)
    return shape.area()
```

Reglas de los traits:

- Se declaran a nivel superior (no anidados).
- No admiten parámetros ni campos `var`, ni `where` en sus métodos.
- Un método con cuerpo (que no sea `...`) es una implementación por defecto que los tipos pueden sobrescribir.
- Si el método devuelve un valor, usa `...` y no `pass`.
- Si dos traits aportan implementaciones por defecto conflictivas, el struct debe implementarlo a mano.
- Un trait puede declarar tipos asociados (`comptime Element: Copyable`) y valores requeridos (`comptime unit: StaticString`).
- `Some[Trait]` no sirve para campos de struct. Ahí usa un parámetro de tipo explícito.

### Restricciones y exclusión de conformidades (1.2)

```mojo
# Preferido en 1.2+; sustituye a where (cond, "msg")
def foo[sc: Int]() where sc > 1 else "scaling factor must be greater than 1":
    ...

# Excluir un trait, opcionalmente con motivo
struct Handle(not Movable else "a Handle is pinned to the port it opened"):
    ...

# Conformidad condicional
struct Box[T: Copyable & Deinitable](
    Equatable where conforms_to(T, Equatable)
):
    var item: Self.T
```

Dentro del cuerpo de un struct los parámetros se acceden como `Self.T`, no como `T`.

### `EnumLike` (1.2/1.3): enums abiertos

`enum` (1.3) es para un conjunto fijo de casos sin payload. `union` (1.3) es para casos con payload. `EnumLike` struct es solo para enums **abiertos** (el respaldo puede tener valores sin nombre, p. ej. un sentinel "unsupported"). `EnumLike` salió del prelude en 1.3:

```mojo
from std.builtin._enum import EnumLike
```

Los structs de stdlib que conforman a `EnumLike` (`FastMathFlag`, `TestResult`) formatean por su caso activo (`Shape.circle(3)` → `Shape.circle(3)`). Si conformas a mano, el contrato está en `idiomatic-mojo.md §10` (`_enum_case_names`, `_enum_case_types`, `_get_enum_discriminant`, `_unsafe_get_enum_payload`, `_enum_is_exhaustive`).

## `enum` y `union` (1.3): tipos de casos

`enum` y `union` son **palabras clave** en 1.3. Úsalos como API pública en lugar de structs con constantes `comptime` para casos cerrados.

```mojo
# enum: conjunto fijo de casos con nombre, sin payload
enum Level(Writable):
    case low
    case high

def describe(level: Level) -> String:
    match level:
        case .low:
            return "low"
        case .high:
            return "high"

# union: cada caso lleva sus propios datos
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

Reglas de diseño:

- Usa `enum` si los casos no llevan datos; `union` si llevan payload.
- Usa `EnumLike` struct solo si pueden existir valores de respaldo sin nombre (enum abierto).
- No uses `enum`/`union` como identificadores (variable, parámetro, campo, caso, keyword arg, función libre, módulo); un método sí puede llamarse `enum` o `union` (`Set.union()`).
- Lo que `enum`/`union` desugariza es **inestable**: traits `__Enum`/`__Union`/`EnumLike`, miembros generados y layout pueden cambiar.
- En patrones, `.case` sin calificar donde el tipo se conoce: `describe(.high)`, `area(.empty())`.
- Un `match` sin `case _` sobre `EnumLike` abierto emite warning (1.3). Un `enum` cerrado exhaustivo no lo necesita.

## `guard` (1.3): salidas tempranas

`guard` sustituye al patrón "if no cumple → salir; resto del bloque" sin anidar. El `else` **no puede caer al final** (debe hacer `return`/`raise`/`break`/`continue`). Los bindings del patrón exitoso permanecen en scope en el camino normal.

```mojo
# INCORRECTO — anidamiento
def process(x: Optional[Int]) -> Int:
    if case .some(v) = x:
        return v + 1
    else:
        return 0

# CORRECTO — guard case
def process(x: Optional[Int]) -> Int:
    guard case .some(v) = x else:
        return 0
    return v + 1                # v en scope, camino normal sin anidar
```

Formas de `guard`:

| Forma | Uso |
|-------|-----|
| `guard cond else: <exit>` | Early exit booleano |
| `guard case .some(x) = opt else: <exit>` | Bindea y sale si no hay payload |
| `comptime guard conforms_to(T, Deinitable) else: return` | Refina tipo en comptime |

## `@fieldwise_init` y `@implicit`

`@fieldwise_init` genera el `__init__` por campos. Para obtener también copia y movimiento sintetizados, el struct debe conformar a `Copyable`.

```mojo
@fieldwise_init
struct Point(Copyable):
    var x: Float64
    var y: Float64
```

`@fieldwise_init("implicit")` genera además un inicializador implícito, pero solo si el struct tiene exactamente un campo de instancia (el límite es del tipo, no del argumento).

```mojo
@fieldwise_init("implicit")
struct UserId(Copyable):
    var value: Int
```

Para conversiones más ricas, `@implicit` va sobre un `__init__` manual con un solo argumento (decorador válido solo en métodos):

```mojo
@fieldwise_init("implicit")
struct FlooringInt:
    var floored: Int

    @implicit
    def __init__[T: Floorable & Intable](out self, value: T):
        self.floored = Int(floor(value))
```

`Defaultable` (1.2): un struct conforma a `Defaultable` sin definir `__init__` si todos sus campos conforman a `Defaultable`.

## Convenciones de argumentos

| Convención | Uso |
|------------|-----|
| (sin palabra clave) | Referencia inmutable; el llamador conserva la propiedad. Es la forma idiomática. |
| `mut` | Referencia mutable. No admite valores por defecto. |
| `var` | La función recibe un valor propio: copia, o transferencia con `x^`. |
| `deinit` | Consume y destruye el valor. Obligatorio en `__deinit__(deinit self)` y en `__init__(out self, *, deinit move: Self)`. |
| `out` | Slot de retorno no inicializado. Solo uno por función y no puede combinarse con `-> Tipo`. En constructores es `out self`. |
| `ref` | Referencia con origen explícito (`ref data: List[T]` → `ref[data] T`). |

- `imm` es el nombre explícito de la convención de solo lectura, renombrada desde `read` en 1.0. Se ve sobre todo en capturas de closures (`def inner() {imm}`), no se escribe en firmas normales.
- Pasar `x^` a un argumento `imm` o `ref` emite un aviso, porque el movimiento no tiene efecto.
- Una función que no muta su argumento no debe tomar `mut`.
- Un método que muta toma `mut self`.
- Copia explícita con `.copy()`, no con `Type(copy=value)`.
- En 1.3, un `ref` con origen paramétricamente mutable promete **acceso de solo lectura**. Los orígenes mutables embebidos en el valor siguen siendo mutables.

## Errores de API: `raises`, `IOError` y `except` múltiple (1.3)

Las funciones que lanzan deben marcarse `raises` (o `raises T`). Omitirlo es error de compilación.

### `IOError` e `IOErrorKind` (1.3)

Para errores de E/S en una API, usa `IOError` en vez de `Error` genérico. `IOError.kind()` devuelve un `IOErrorKind` (enum abierto: `match` necesita `case _`).

```mojo
from std.io import IOError, IOErrorKind

def read_config(path: String) raises IOError -> String:
    return open(path, "r").read()

# El llamador clasifica el error
try:
    var cfg = read_config("config.toml")
except e:
    if e.kind() == .not_found:
        use_defaults()
    elif e.kind() == .permission_denied:
        raise e
    else:
        raise e
```

`IOErrorKind` incluye `not_found`, `permission_denied`, `connection_refused`, `connection_reset`, `timed_out`, `invalid_data`, `would_block`, `interrupted`, `broken_pipe`, `address_in_use`, `uncategorized`, etc. `IOErrorKind` es un enum abierto (`_enum_is_exhaustive = False`): usa `case _`.

Lanzan `IOError` (1.3): funciones de fichero/directorio de `std.os` (`mkdir`, `remove`, `listdir`), `open()`, `FileHandle`, métodos de `Path`, `RawFileDescriptor.read_bytes()`/`fchdir()`/`close()`, `FileDescriptor.close()`.

### Múltiples `except` tipados (1.3)

```mojo
try:
    read_input()
    parse_input()
except IOError as error:
    recover_io(error)
except ParseError as error:
    report_parse_error(error)
except as error:
    report_other_error(error)
```

Reglas: Mojo elige el **primer** handler cuyo tipo acepta el error; el handler sin tipo final captura el resto; tipos heterogéneos se unifican a un tipo común o `Error`; **error en compilación** para tipos no manejados; **warning** para `except` inalcanzables. Un error lanzado en `try`/`except`/`finally` conserva su tipo original al propagarse por `finally`.

### `FileHandle` con ownership (1.3)

`FileHandle` ya no es `Defaultable` y `close()` **consume** (`f^.close()`); usa `Optional[FileHandle]` (mismo tamaño). `stdin`/`stdout`/`stderr` son `BorrowedFileDescriptor`; `print(file=...)` acepta `FileHandle` o `FileDescriptor` por conversión implícita. `FileDescriptor` (1.3) es owning/linear (`fd^.close()`); `BorrowedFileDescriptor` es copiable no propietario con el origen del dueño.

## `Optional[T]` en lugar de centinelas

```mojo
# INCORRECTO
def find(x: Int) -> Int:
    return -1  # centinela

# CORRECTO
def find(x: Int) -> Optional[Int]:
    return None
```

**1.3 (breaking sin alias):** `.Some`/`.None` → `.some`/`.none`. Construir un `Optional` no cambia (`Optional(5)`).

```mojo
# 1.2 (obsoleto en 1.3)
if case .Some(item) = find(3): ...
match find(3):
    case .Some(v): ...
    case .None: ...

# 1.3
if case .some(item) = find(3):
    use(item)

match find(3):
    case .some(v):
        use(v)
    case .none:
        missing()
```

Formas preferidas de consumo:

| Forma | Uso |
|-------|-----|
| `opt.or_else(default)` | Fallback a un default; una expresión |
| `guard case .some(x) = opt else: <exit>` | Early exit; binding en scope |
| `if case .some(x) = opt:` | Branch por presencia; binding solo en el bloque |
| `match opt: case .some(x): ... case .none: ...` | Dispatch por forma; ambos lados hacen trabajo |

`if var x := opt:` **ya no compila** desde 1.2: `:=` solo asigna a una variable ya declarada. Usa `if case .some(x) = ...` o declara la variable antes.

`find()`/`rfind()` (1.3) devuelven `Optional[Int]`. `s.find(x) == -1` es **siempre False**; `!= -1` **siempre True**; `if s.find(x):` es True **solo si se encuentra**. Para membresía usa `x in s`; para posición, `if case .some(i) = s.find(x)`.

## `StringSpan` / `ImmSpan` en lugar de tipos propietarios

Para APIs que solo leen, acepta `StringSpan` (o `StaticString` para constantes) en lugar de `String`, y `ImmSpan[T, ...]` en lugar de `List[T]`.

- En 1.2 `StringSpan` es solo lectura: se eliminaron `MutStringSpan`, `MutStringSlice` y el parámetro `mut`.
- `String` se convierte implícitamente a `StringSpan`.
- `Span` y `ImmSpan`/`MutSpan` están en el prelude.
- Hashing de bytes: `hash_bytes(text.as_bytes())`. Los imports de hashing viven en `std.hash` (antes `std.hashlib`).
- `String.capacity()`/`reserve()` → `capacity_bytes()`/`reserve_bytes()` (1.3).
- `String.isspace()` → `is_ascii_whitespace()` (1.2).
- `StringSlice`/`ImmStringSpan`/`ImmStringSlice` deprecados → `StringSpan` (1.3).

### Interior origins (1.3): APIs que devuelven referencias

Muchas APIs de stdlib devuelven referencias, spans, punteros e iteradores con **origen interior** del contenedor. Reasignar el contenedor o llamar a un método `mut self` los invalida; usarlos después es error de compilación. Al diseñar una API que devuelve una referencia a un elemento de un contenedor:

- Si el llamador puede mutar el contenedor mientras retiene la referencia, el compilador rechazará el uso.
- Para APIs que devuelven una vista de solo lectura, prefiere devolver `Span[T, _]` o `StringSpan` por valor.
- No retengas una referencia a un elemento a través de una operación que reasigna (`append`, reasignación, `mut self`).

```mojo
# INCORRECTO — span retenido tras mutación que reasigna
var span: Span[Int, _] = list
list.append(4)
print(span[0])  # error: use of invalidated interior reference

# CORRECTO — tomar Span como argumento, o no retener
def sum(list: Span[Int, _]) -> Int: ...
```

APIs con interior origins: `List.unsafe_ptr()`, `Span(list)`, `String.unsafe_ptr()`/`unsafe_ptr_mut()`/`as_c_string_span()`/`split_at_grapheme()`, iteradores `codepoints()`/`bytes()`, `StringSpan(string)`, `Optional.value()`/`unsafe_value()`/`__getitem__()`, `OwnedPointer.ptr()`, `Variant.unsafe_get()`, punteros y spans de `Allocation`/`ManagedAllocation`/`ThinAllocation`.

## `@export`, `@deprecated`, `@doc_hidden`, `@inline`

- `@export` expone un símbolo en el artefacto compilado para código externo (por ejemplo C). Solo se aplica a `def`, no a métodos, y exige declarar `abi(...)`:

```mojo
@export("my_func")
def my_function(...) abi("C") -> None: ...
```

  `abi("C")` sigue funcionando; `abi(.c)` (1.3) es la forma preferida. No es un control de visibilidad entre módulos de Mojo. Para llamar Mojo desde Python usa el module builder, no `@export`. En bibliotecas compartidas invocadas desde C/C++ hay que llamar a `initialize_runtime()` antes de usar la biblioteca estándar.

- `@deprecated("mensaje")` o `@deprecated(use=símbolo)` (sin comillas, el símbolo debe existir). Válido en structs, funciones, métodos, traits y `comptime`. Deprecia funciones concretas antes que tipos enteros. En 1.3, un `@deprecated` que satisface un requisito de trait no emite warning en la lista de conformidad; solo al llamar directamente.

- `@doc_hidden` oculta helpers de la documentación. Es válido en struct, `def`, método, `comptime` y campo, pero no en traits, y no debe usarse para ocultar miembros de un trait.

- `@inline(.always)` / `@inline(.nodebug)` / `@inline(.never)` / `@inline(.automatic)` (1.1): dos `@inline` que discrepan son error. `@always_inline` + `@no_inline` ya no compila silenciosamente.

- `@__doc_inline` (1.1): documenta los símbolos importados en el módulo importador. No soporta `import *` ni `import ... as ...`.

## `@explicit_destroy` deprecado (1.3)

`@explicit_destroy("<message>")` en un struct o trait está deprecado. Da el mensaje en la conformidad `Deinitable`:

```mojo
# Antes (obsoleto en 1.3)
@explicit_destroy("call `close()` instead")
struct File(not Deinitable): ...

@explicit_destroy("use `deinit_with()` for non-Deinitable elements")
struct Box[T: Movable](Deinitable where conforms_to(T, Deinitable)): ...

# Ahora (1.3)
struct File(not Deinitable else "call `close()` instead"): ...

struct Box[T: Movable](
    Deinitable where conforms_to(T, Deinitable) else (
        "use `deinit_with()` for non-Deinitable elements"
    ),
): ...
```

El mensaje en un `Deinitable where <cond> else "<msg>"` condicional se reporta ahora cuando se abandona un valor para parámetros que no satisfacen la condición. Solo structs soportan un mensaje personalizado de tipo lineal.

## Flags de destructor trivial renombrados (1.3)

```mojo
# Antes (eliminado en 1.3)
__del__is_trivial
__move_ctor_is_trivial
__copy_ctor_is_trivial

# Ahora (para sobrescribir; el compilador ignora los antiguos)
__unsafe_is_trivially_deinitable   # Deinitable
__unsafe_is_trivially_movable      # Movable
__unsafe_is_trivially_copyable     # Copyable
```

Para **leer** el flag: `is_trivially_deinitable[T]`, `is_trivially_movable[T]`, `is_trivially_copyable[T]` (predicados comptime, sin paréntesis; sustituyen a `IsTriviallyCopyable[T]` de 1.1).

## `ConvertibleToPython` (1.3): APIs de interop con Python

`Bool`, `Scalar` (incluido `Int`), `String`, `StringSpan` y `StringLiteral` conforman a `ConvertibleToPython`. Los constructores dedicados de `PythonObject` para estos tipos se eliminaron; la conversión implícita sigue funcionando a través del constructor único.

```mojo
def to_python_generic[T: ConvertibleToPython](value: T) -> PythonObject:
    return PythonObject(value)
```

`ConvertibleToPython` gana `ConversionToPythonErrorType` (default `Never`): `Bool` y `Scalar` no lanzan; `String` sigue lanzando `Error`. Si escribes una conversión que lanza, asigna `ConversionToPythonErrorType`.

## `assert_raises` ampliado (1.3): testing de APIs

```mojo
from std.testing import assert_raises

@fieldwise_init
struct ParseError(Copyable, Equatable, Writable):
    var position: Int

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

## Naming de API (1.3)

Convenciones de stdlib que afectan a APIs públicas:

| Antes | Ahora |
|-------|-------|
| `Int.MAX`, `UInt8.MIN`, `Float32.MAX_FINITE` | `Int.max`, `UInt8.min`, `Float32.max_finite` |
| `AddressSpace.SHARED` | `AddressSpace.shared` |
| `Ordering.SEQUENTIAL` | `Ordering.sequential` |
| `TypeList.of`, `Tabulate`, `Splat` | `TypeList.Of`, `Tabulate`, `Splat` |
| `reflect[T].field["x"]` | `reflect[T].Field["x"]` |
| `ParameterList.size` | `ParameterList.length` |
| `Optional.Some`/`.None` | `.some`/`.none` |
| `IsTriviallyCopyable[T]` | `is_trivially_copyable[T]` |
| `String.isspace()` | `is_ascii_whitespace()` |
| `String.capacity()`/`reserve()` | `capacity_bytes()`/`reserve_bytes()` |
| `Layout.count` | `Layout.length` |
| `Dict`/`Set` con `Hasher` | `HasherBuilder` (default `DefaultHashBuilder[DefaultHasher]`) |

- Acrónimos en mayúsculas: `TMem`, no `Tmem`.
- No sombrear builtins (`min_value`, no `min`).
- Descriptivo sobre críptico (`tA`, `tR` son marcados).
- Declara siempre locales con `var`.

## Anti-patrones

- **No uses `mut` en parámetros que no se mutan**: engaña al llamador y bloquea el aliasing.
- **No uses centinelas (`-1`, `""`) en lugar de `Optional`**; en 1.3 `find()`/`rfind()` ya devuelven `Optional[Int]`, no `-1`.
- **No abuses de `@implicit`**: úsalo solo cuando el tipo envuelve un valor simple.
- **No presentes `@export` como visibilidad**: es ABI y símbolos.
- **No uses `String` ni `List[T]` en APIs de solo lectura**: `StringSpan`/`ImmSpan`.
- **No uses `if var x := ...`** (roto desde 1.2).
- **No pongas `pass` como cuerpo de un método de trait que devuelve valor**: usa `...`.
- **No uses `@explicit_destroy`** (deprecado en 1.3): `not Deinitable else "msg"` o `Deinitable where cond else "msg"`.
- **No sobrescribas `__del__is_trivial` etc.** (eliminado en 1.3): `__unsafe_is_trivially_*`.
- **No uses `.Some`/`.None`** (eliminado en 1.3, sin alias): `.some`/`.none`.
- **No uses `enum`/`union` como identificadores** (keywords en 1.3).
- **No uses `fn`, `alias`, `let`, `@parameter if/for`** (eliminados en 1.1).
- **No uses legacy closures** (`@__parameter`, `@__copy_capture`, `@__move_capture`, efecto `capturing`; eliminados en 1.3): lista de captura `{imm}`/`{var x}`/`{mut x}` y closure como valor.
- **No uses `async`/`await` sin prefijo** (warning en 1.2+); `__async`/`__await` son inestables. No los uses en APIs públicas.
- **No retengas referencias a elementos de contenedores** a través de mutaciones que reasignan (interior origins, 1.3).
- **No hagas `s = "0" + s`** (error de aliasing, 1.3): variable temporal.
- **No uses `s.find(x) == -1`, `!= -1`, `>= 0`, `if s.find(x):`** (semántica rota en 1.3): `in`, `not in`, o `if case .some(i) = s.find(x)`.
- **No uses `ord(text)` sin `raises`** si `text` puede no ser un codepoint (lanza en 1.3).
- **No uses `String(from_utf8=...)` sin `raises`** (lanza `UTF8Error` en 1.3).
- **No uses `FileHandle` como `Defaultable`** ni `close()` sin `^` (1.3): `Optional[FileHandle]`, `f^.close()`.
- **No uses `stdin`/`stdout`/`stderr` como `RawFileDescriptor`** (1.3: `BorrowedFileDescriptor`).
- **No uses `Pointer(unsafe_from_address=0)`** (aborta en 1.3): `Optional[Pointer]`.
- **No uses `MemoryUninit` como `ImplicitlyCopyable`** (1.3: `Copyable`, `.copy()`).
- **No uses `Hasher` en `Dict`/`Set`** (1.3: `HasherBuilder`).
- **No uses `String.capacity()`/`reserve()`** (1.3: `capacity_bytes()`/`reserve_bytes()`).
- **No uses `Layout(count=)`/`Layout.count()`** (1.3: `length`).
- **No uses `alloc[T](n)`** (1.3: `alloc(Layout[T](length=n))` o `List`).
- **No uses `ptr[i]`, `p + i`, `p.load()`/`store()`** (1.3: `unsafe_offset`, `unsafe_load`/`unsafe_store`).
- **No uses `UnsafePointer`** (1.3: `Pointer`).
- **No uses `TypeList.of`, `reflect[T].field`, `Int.MAX`, `AddressSpace.SHARED`, `Ordering.SEQUENTIAL`** (1.3: `Of`, `Field`, `.max`, `.shared`, `.sequential`).
- **No uses `EnumLike` desde el prelude** (1.3: `from std.builtin._enum import EnumLike`).

## Reglas prácticas

1. **Traits para interfaces** (`Some[Trait]` en argumentos), structs para datos.
2. **`enum` (1.3) para casos cerrados sin payload; `union` (1.3) para casos con datos; `EnumLike` struct solo para enums abiertos**.
3. **`@fieldwise_init` para structs de datos**; `@fieldwise_init("implicit")` solo con un campo.
4. **`Optional[T]` para valores ausentes**, consumido con `if case`, `guard case`, `match` u `or_else`; nunca centinelas.
5. **`guard` (1.3) para salidas tempranas** con bindings que permanecen en scope; `if case` para branch por presencia; `match` para dispatch por forma.
6. **`StringSpan`/`ImmSpan` para entradas de solo lectura**.
7. **`IOError`/`IOErrorKind` (1.3) para errores de E/S**; `raises` en toda función que lance; múltiples `except` tipados + un `except as e` final.
8. **`@export` solo para símbolos ABI** con `abi(...)` explícito.
9. **Requisitos del llamador con `where ... else "mensaje"`**. `comptime assert` solo dentro de funciones, para invariantes internas. `debug_assert` para comprobaciones en tiempo de ejecución.
10. **`not Trait else "msg"` (1.2/1.3) para exclusiones con motivo**; `Deinitable where cond else "msg"` para mensajes de tipos lineales (1.3).
11. **No retengas referencias a elementos de contenedores** a través de mutaciones que reasignan (interior origins, 1.3).
12. **`ConvertibleToPython` (1.3) para tipos que se convierten a Python**; asigna `ConversionToPythonErrorType` si la conversión lanza.

## Notas de migración 1.2 → 1.3

| Cambio 1.3 | Impacto en diseño de API |
|------------|--------------------------|
| `enum` y `union` keywords | Nuevos tipos de primera clase para casos; `enum`/`union` no pueden ser identificadores |
| `guard` | Early exits con bindings en scope; `guard case .some(x) = opt else: <exit>` |
| `.Some`/`.None` → `.some`/`.none` (sin alias) | Actualiza todos los `match`/`if case` sobre `Optional` |
| `IOError`/`IOErrorKind` | Errores de E/S con `kind()`; `IOErrorKind` es enum abierto (`case _`) |
| `except` múltiple tipado | Un `try` puede tener varios `except T as e` + `except as e` final |
| `FileHandle` no `Defaultable`, `close()` consume | `Optional[FileHandle]`, `f^.close()` |
| `stdin`/`stdout`/`stderr` → `BorrowedFileDescriptor` | `print(file=...)` acepta `FileHandle`/`FileDescriptor` |
| `find()`/`rfind()` → `Optional[Int]` | APIs de búsqueda devuelven `Optional`; `== -1` roto silenciosamente |
| `ord()`/`Codepoint(s)` lanzan | APIs que devuelven codepoint deben `raises` |
| `String(from_utf8=)` lanza `UTF8Error` | `raises` obligatorio; `valid_up_to()` |
| `String.capacity()`/`reserve()` → `capacity_bytes()`/`reserve_bytes()` | Renombres |
| Interior origins | APIs que devuelven referencias a elementos: el llamador no puede retenerlas tras mutar |
| `@explicit_destroy` deprecado | `not Deinitable else "msg"` o `Deinitable where cond else "msg"` |
| `__del__is_trivial` etc. → `__unsafe_is_trivially_*` | Renombrar overrides |
| `ConvertibleToPython` unificado + `ConversionToPythonErrorType` | Constructor único; error type si lanza |
| `assert_raises` ampliado | Testing de tipo, valor y predicado |
| `HasherBuilder` en `Dict`/`Set` | API de contenedores con `HasherBuilder` |
| Nombres 1.3 (`Int.max`, `AddressSpace.shared`, `Ordering.sequential`, `TypeList.Of`, `reflect[T].Field`, `ParameterList.length`, `is_trivially_*`) | Actualiza firmas y documentación |
| `EnumLike` fuera del prelude | `from std.builtin._enum import EnumLike` |
| Legacy closures eliminadas | Callbacks de API con lista de captura `{...}` como valor runtime |
| `alloc`/`Layout`/`dealloc` fuera del prelude | `from std.memory import ...` |
| `StringSlice`/`ImmStringSpan`/`ImmStringSlice` → `StringSpan` | Renombres |
| `OptionalPointer`/`OptionalMutPointer`/`OptionalImmPointer` → `Optional[Pointer[...]]` | Renombres |
| `Pointer(unsafe_from_address=0)` aborta | `Optional[Pointer]` para nullable |
| `MaybeUninit` Copyable (no `ImplicitlyCopyable`) | `.copy()` explícito |
| `Pointer.mut_cast()` → `unsafe_mut_cast()` o `MutPointer`/`ImmPointer` | Renombrar |
| `ptr[i]`, `p + i`, `p.load()`/`store()` → `unsafe_offset`/`unsafe_load`/`unsafe_store` | Renombrar |
| `memmove()` → `unsafe_memmove()` | Renombrar |
| `UnsafePointer` eliminado | `Pointer` |
| `alloc[T](n)` eliminado | `alloc(Layout[T](length=n))` o `List` |
| `Layout.count` → `length` | Renombrar |
| `StringSlice`/`as_string_slice()` | `StringSpan(s)` |
| `String.isspace()` → `is_ascii_whitespace()` | Renombrar |
| `String.capacity()`/`reserve()` | `capacity_bytes()`/`reserve_bytes()` |
| `hash(ptr, len)` → `hash_bytes()` | Renombrar |
| `std.hashlib` → `std.hash` | Renombrar |
| `std.builtin.simd` → `std.simd` | Renombrar |
| `std.gpu` privado | `max.gpu` |
| `has_*_gpu_accelerator()` eliminado | `default_accelerator().is_*_gpu()` o `CompilationTarget.is_*_gpu()` |
| `async`/`await` warning | `__async`/`__await` (inestables); no usar en APIs públicas |
| `()` como tipo → `Tuple[]` | Renombrar |
| `if var x := ...` roto | Declarar `var` antes |
| `@parameter if/for` eliminado | `comptime if/for` |
| `fn`/`alias`/`let` eliminados | `def`/`comptime`/`var` |
| `Optional.Some`/`.None` | `.some`/`.none` |
| `ConditionalType` → `T if cond else U` | Renombrar |
| `trait_downcast()` → `conforms_to` + `where`/`comptime assert` | Renombrar |
| `.mojopkg` → `.mojoc` | Renombrar |
```