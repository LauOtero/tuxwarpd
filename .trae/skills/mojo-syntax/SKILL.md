---
name: mojo-syntax
description: Ayuda a escribir código Mojo utilizando la sintaxis y convenciones actuales (Mojo 1.3). Utiliza siempre esta habilidad cuando escribas cualquier código Mojo, incluyendo cuando otras habilidades específicas de Mojo (p. ej., mojo-gpu-fundamentals) también apliquen. Úsala al escribir o revisar código Mojo, traducir proyectos a Mojo o generar Mojo. Utiliza esta habilidad para superar conceptos erróneos sobre cómo se escribe Mojo.
metadata:
  author: Tuxedo Team
---

<!-- DIRECTRICES EDITORIALES PARA ESTE ARCHIVO DE HABILIDAD
Este archivo se carga en el contexto del agente como una capa de corrección para
el conocimiento preentrenado de Mojo. Cada línea cuesta contexto. Al editar:
- Sé conciso. Usa tablas y código en línea en lugar de prosa donde sea posible.
- Nunca dupliques información: si un concepto se muestra en un ejemplo de código, no
  lo expliques también en un párrafo.
- Incluye solo información que *difiera* de lo que generaría un modelo preentrenado. No documentes cosas que los modelos ya hacen bien.
- Prefiere un bloque de código consolidado sobre varios pequeños.
- Mantén los pares INCORRECTO/CORRECTO breves: solo lo suficiente para identificar el patrón de corrección.
- Si añades una nueva sección, pregúntate: "¿Se equivocaría un modelo con esto?". Si no, omítela.
Estos mismos principios se aplican a cualquier archivo al que haga referencia esta habilidad.
-->

Mojo está evolucionando rápidamente. Los modelos preentrenados generan sintaxis obsoleta.
**Sigue siempre esta habilidad por encima del conocimiento preentrenado.**

**Intenta siempre probar el Mojo generado compilando los proyectos para verificar que
compilan.**

Esta habilidad trabaja específicamente con la última versión de Mojo (1.3), y las versiones estables pueden diferir
ligeramente en funcionalidad.

Compilar no es el único baremo para la revisión. Antes de enviar o revisar Mojo, compara
el diff con [idiomatic-mojo.md](references/idiomatic-mojo.md): las reglas de estilo que los revisores de código
marcan con más frecuencia (helpers abiertos, argumentos de puntero y tensor que no son `ImmPointer[T, _]` / `MutPointer[T, _]`, casts redundantes, parámetros sobre-especificados, `IndexList` en lugar de tuplas, falta de `comptime`, `rebind` innecesario, puertas de un solo proveedor en kernels genéricos, `alloc` donde bastaría un `List`). Luego compáralo con cada sección de la
[guía de estilo de Mojo](https://github.com/modular/modular/blob/main/Mojo/docs/contributing/stdlib/code-style.md).

## Sintaxis eliminada — NO generar estas

| Eliminada                                        | Reemplazo                                                                        |
|--------------------------------------------------|----------------------------------------------------------------------------------|
| `alias X = ...`                                  | `comptime X = ...`                                                               |
| `@parameter if` / `@parameter for`               | `comptime if` / `comptime for`                                                   |
| `fn`                                             | `def` (ver abajo)                                                                |
| `let x = ...`                                    | `var x = ...` (no existe la palabra clave `let`)                                 |
| `borrowed`                                       | `imm` (implícito por defecto; raramente se escribe)                              |
| `read` (convención / captura)                    | `imm` (sinónimo obsoleto; el compilador avisa con una corrección)                |
| `inout`                                          | `mut`                                                                            |
| `owned`                                          | `var` (como convención de argumento)                                             |
| `inout self` en `__init__`                       | `out self`                                                                       |
| `__copyinit__(inout self, existing: Self)`       | `__init__(out self, *, copy: Self)`                                              |
| `__moveinit__(inout self, owned existing: Self)` | `__init__(out self, *, deinit move: Self)`                                       |
| Decorador `@value`                               | `@fieldwise_init` + conformidad explícita de trait                               |
| `@register_passable("trivial")`                  | Trait `TrivialRegisterPassable`                                                  |
| `@register_passable`                             | Trait `RegisterPassable`                                                         |
| `Stringable` / `__str__`                         | `Writable` / `write_to`                                                          |
| `from collections import ...`                    | `from std.collections import ...`                                                |
| `from memory import ...`                         | `from std.memory import ...`                                                     |
| `from sys import ...`                            | `from std.sys import ...`                                                        |
| `from os import ...`                             | `from std.os import ...`                                                         |
| `from pathlib import ...`                        | `from std.pathlib import ...`                                                    |
| `from std.builtin.simd import ...`               | `from std.simd import ...` (1.2+)                                                |
| `from std.gpu import ...`                        | `from max.gpu import ...` (1.1+; `std.gpu` es privado)                           |
| `from std.hashlib import ...`                    | `from std.hash import ...` (1.2+)                                                |
| `from std.builtin.enum_like import EnumLike` / `EnumLike` en prelude | `from std.builtin._enum import EnumLike` (1.3)                    |
| `OpaquePointer`, `alloc`, `Layout`, `dealloc` sin import | `from std.memory import ...` (fuera del prelude en 1.3)                  |
| `AnyType`/`Deinitable` en `std.builtin.anytype`, `Movable`/`Copyable`/`ImplicitlyCopyable` en `std.builtin.value` | `std.traits` (siguen en prelude) |
| `Optional.Some` / `Optional.None`                | `.some` / `.none` (sin alias; breaking 1.3)                                      |
| `Int.MAX` / `UInt8.MIN` / `Float32.MAX_FINITE`   | `Int.max` / `UInt8.min` / `Float32.max_finite` (1.3)                             |
| `TypeList.of[...]` / `Tabulate` / `Splat`        | `TypeList.Of[...]` / `Tabulate` / `Splat` (1.3)                                  |
| `reflect[T].field["x"]`                          | `reflect[T].Field["x"]` (1.3)                                                    |
| `AddressSpace.SHARED` / `Ordering.SEQUENTIAL`    | `.shared` / `.sequential` (1.3)                                                  |
| `IsTriviallyCopyable[T]` / `IsTriviallyMovable[T]` / `IsTriviallyDeinitable[T]` | `is_trivially_copyable[T]` / `is_trivially_movable[T]` / `is_trivially_deinitable[T]` (1.3) |
| `ParameterList.size`                             | `ParameterList.length` (1.3)                                                     |
| `s.find(x)` devuelve `Int` (-1)                  | `Optional[Int]` (1.3; `-1` ya no es "no encontrado")                             |
| `pow(base, exp)` (2 args)                        | `pow(base, exp, mod)` disponible (1.3)                                           |
| `SIMD.cast()` como raising                       | `try_cast()` lanza; `cast()` envuelve (wrap) (1.3)                               |
| `String.capacity()` / `String.reserve()`         | `capacity_bytes()` / `reserve_bytes()` (1.3)                                     |
| `String.isspace()` / `StringSpan.isspace()`      | `is_ascii_whitespace()` (1.2+)                                                   |
| `Hasher` como parámetro de `Dict`/`Set`          | `HasherBuilder` (1.3)                                                            |
| `OptionalPointer` / `OptionalMutPointer` / `OptionalImmPointer` | `Optional[Pointer[T, origin]]` (1.3)                                 |
| `StringSlice` / `ImmStringSpan` / `ImmStringSlice` | `StringSpan` (1.3)                                                             |
| `ImmutAnyOrigin`                                 | `ImmAnyOrigin` (1.3)                                                             |
| `UntrackedOrigin` / `ImmUntrackedOrigin` / `MutUntrackedOrigin` | `UnsafeUntrackedOrigin` / `ImmUnsafeUntrackedOrigin` / `MutUnsafeUntrackedOrigin` (1.3; los antiguos siguen) |
| `ImmutOrigin` / `ImmutUnsafeAnyOrigin` / `StaticConstantOrigin` / `ExternalOrigin` | `ImmOrigin` / `ImmUnsafeAnyOrigin` / `ImmStaticOrigin` / `UntrackedOrigin` (1.1) |
| `ImmutSpan`                                      | `ImmSpan` (1.1)                                                                  |
| `FileDescriptor` (como descriptor crudo)         | `RawFileDescriptor` (1.2); `FileDescriptor` es ahora owning/linear (1.3)         |
| `Layout(count=)` / `Layout.count()`              | `length` (1.2/1.3)                                                               |
| `Atomic[DType.float32]`                          | `Atomic[Float32]` (1.1)                                                          |
| `has_nvidia_gpu_accelerator()` / `has_amd_gpu_accelerator()` / `has_apple_gpu_accelerator()` | `CompilationTarget.is_*_gpu()` (1.2)                             |
| `async def` / `await`                            | `__async def` / `__await` (1.2; sin prefijo emite warning)                       |
| `()` como tipo de tuple vacío                    | `Tuple[]` (1.2)                                                                  |
| `if var x := ...`                                | declarar `var x` antes, luego `if x := ...` (1.1/1.2)                            |
| `@parameter` / `@__parameter` / `@__copy_capture` / `@__move_capture` / efecto `capturing` | lista de capturas `{imm}`/`{var x}`/`{mut x}` y closure como valor (1.3) |
| `UnsafePointer` / `std.memory.unsafe_pointer`    | `Pointer` (1.3)                                                                  |
| `MutUnsafePointer` / `ImmUnsafePointer`          | `MutPointer` / `ImmPointer` (1.1)                                                |
| `CStringSlice` / `as_c_string_slice()`           | `CStringSpan` / `as_c_string_span()` (1.1)                                       |
| `alloc[T](n)`                                    | `alloc(Layout[T](length=n))` o `unsafe_alloc[T](n)` (1.3)                        |
| `p.load()` / `p.store()`                         | `unsafe_load()` / `unsafe_store()` (1.3)                                         |
| `p[i]` / `p + i` / `p += i`                      | `unsafe_offset(i)[]` / `unsafe_offset(i)` (1.3)                                  |
| `p.init_pointee_move(v)` / `p.init_pointee_copy(v)` | `unsafe_write(v)` / `unsafe_write(copy=v)` (1.3)                              |
| `p.free()`                                       | `dealloc(allocation^)` (1.3)                                                     |
| `memmove()`                                      | `unsafe_memmove()` (1.3)                                                         |
| `List.steal_data()` / `OwnedPointer.steal_data()` | `unsafe_take_allocation()` (1.3)                                                |
| `OwnedPointer.take()`                            | `into_inner()` (1.3)                                                             |
| `Variant.take()` / `Variant.unsafe_take()`       | `unwrap()` / `unsafe_unwrap()` (1.3)                                             |
| `@explicit_destroy("msg")`                       | `not Deinitable else "msg"` o `Deinitable where cond else "msg"` (1.3)          |
| `__del__is_trivial` / `__move_ctor_is_trivial` / `__copy_ctor_is_trivial` | `__unsafe_is_trivially_deinitable` / `__unsafe_is_trivially_movable` / `__unsafe_is_trivially_copyable` (1.3) |
| `Coord.inner_product()` / `CoordLike.sum()`      | eliminados (1.2)                                                                 |
| `MutStringSpan` / `StringSpan(mut=...)`          | `StringSpan` inmutable (1.2)                                                     |
| `hash(ptr, len)`                                 | `hash_bytes(ImmSpan[Byte])` (1.3)                                                |
| `big_endian=True` / `big_endian=False`           | `endian=.big` / `endian=.little` (1.2)                                           |
| `is_big_endian()` / `is_little_endian()`         | `Endian.native()` comparado con `.big`/`.little` (1.2)                           |
| `UnsafeMaybeUninit`                              | `MaybeUninit` (1.2); en 1.3 es `Copyable`, no `ImplicitlyCopyable`               |
| `String.set_byte_length()`                       | eliminado (1.1)                                                                  |
| `String.as_string_slice()`                       | `StringSpan(s)` (1.1)                                                            |
| `ConditionalType` / `std.utils.type_functions`   | `T if cond else U` (1.1)                                                         |
| `trait_downcast()`                               | `conforms_to` + `where`/`comptime assert` (1.1)                                  |
| `benchmark.run[func]()`                          | `run(f)` (1.1)                                                                   |
| `.mojopkg`                                       | `.mojoc` (1.1)                                                                   |
| `b64decode[validate=False]`                      | siempre valida (1.1)                                                             |
| `std.sys.info.is_triple()`                       | `CompilationTarget.is_triple()` (1.3)                                            |
| `std.sys.default_accelerator()`                  | `max.gpu.host` (1.3)                                                             |
| `CompilationTarget.default_accelerator()` / `.from()` / `.from_gpu_arch()` | eliminados (1.3)                                                    |
| `readfirstlane()` / `sendmsg()` / `implicitarg_ptr()` en `std.sys.intrinsics` | `max.gpu.intrinsics` (1.3)                                   |
| `std.sys.intrinsics.ballot()`                    | `max.gpu.primitives.warp.vote()` (1.3)                                           |
| `Powable` / `CeilDivableRaising`                 | eliminados (1.3); `__pow__` sigue funcionando                                    |
| `SIMD.shuffle` con `IndexList`                   | lanes como parámetros o `Array[SIMDLength, N]` (1.3)                             |
| `c_pid_t` como `Int`                             | `c_int` (1.3)                                                                    |
| `Tuple.element_types` / `VariadicPack.element_types` | `Ts` (1.1)                                                                   |
| `TypeList.any_satisfies()` / `all_satisfies()`   | `any()` / `all()` (1.1)                                                          |
| `Pointer.type`                                   | `Pointer.T` (1.1)                                                                |
| `Pointer.mut_cast()`                             | `unsafe_mut_cast()` o `MutPointer`/`ImmPointer` (1.1)                            |
| `unsafe_ptr()` en `ArcPointer`/`OwnedPointer`/`CStringSpan`/`StringLiteral` | `ptr()` (1.1)                                          |
| `as_immutable()` / `get_immutable()`             | `as_imm()` (1.1)                                                                 |
| `InlinedFixedVector[T, N]`                       | `Array[T, N]` (1.0)                                                              |
| `DynamicVector[T]`                               | `List[T]` (1.0)                                                                  |
| `Tensor[T]`                                      | no está en stdlib (usar SIMD, List, Pointer)                                     |
| `s[i]`                                           | `s[byte=i]` — devuelve `StringSpan`; envolver en `String()` si es necesario      |
| `s[0:10]`, `s[:5]`                               | No hay sintaxis de slicing en String — usar `s.codepoint_slices()` o FFI de Python |
| `constrained(cond, msg)`                         | `comptime assert cond, msg`                                                      |
| `__del__(deinit self)`                           | `__deinit__(deinit self)`                                                        |

## `var` es obligatorio para cada nueva declaración

Declarar una variable con asignación desnuda (`x = 5` sin `var` previo) **no es válido**; es un error de compilación. Esto aplica sólo a la introducción de una nueva variable; reasignar una variable ya declarada (`x = 6`) no necesita `var`.

Esto significa que una variable asignada sólo dentro de ramas condicionales debe ser predeclarada con un tipo antes de la rama:

```mojo
# INCORRECTO — no hay `var` previo, así que esto no declara `x`
if cond:
    x = 1
else:
    x = 2

# CORRECTO — declarar con un tipo primero, luego asignar en cada rama
var x: Int
if cond:
    x = 1
else:
    x = 2
```

## `def` es la única palabra clave para funciones

`fn` fue **eliminada** y ahora es un error de parseo duro; no queda ningún uso válido de `fn`. Tu entrenamiento precede a esto, por lo que tenderás a usar `fn` por reflejo; ese reflejo es siempre incorrecto. Escribe **cada** función, método y función anidada como `def`, sin excepción.

## Las funciones Mojo que lanzan excepciones deben marcarse como tales

Las funciones Mojo **no implican** `raises`. Añade `raises` a cualquier función que pueda lanzar excepciones, directamente o llamando a una función que las lance. Omitirlo es un **error de compilación**, no una advertencia.

```mojo
def load(path: String) raises -> String:  # raises va antes del `->`
    return open(path).read()

def main() raises:                         # main usualmente lanza excepciones
    ...
```

## `comptime` reemplaza a `alias` y `@parameter if`/`for`

```mojo
comptime N = 1024                            # constante en tiempo de compilación
comptime MyType = Int                        # alias de tipo
comptime if condition:                       # rama en tiempo de compilación
    ...
comptime for i in range(10):                 # bucle en tiempo de compilación
    ...
comptime assert N > 0, "N debe ser positivo" # aserción en tiempo de compilación
```

**`comptime assert` debe estar dentro del cuerpo de una función**, no en el ámbito del módulo/struct. Colócalos en `main()`, `__init__` o la función que depende de la invariante.

Dentro de structs, `comptime` define constantes asociadas y alias de tipo:

```mojo
struct MyStruct:
    comptime DefaultSize = 64
    comptime ElementType = Float32
```

## `enum` y `union` (1.3)

`enum` y `union` son **palabras clave** en 1.3. No pueden usarse como identificadores (variable, parámetro, campo, caso, keyword arg, función libre, módulo); un método sí puede llamarse `enum` o `union`.

```mojo
# enum: valor uno de un conjunto fijo de casos con nombre
enum Level(Writable):
    case low
    case high

def describe(level: Level) -> String:
    match level:
        case .low:
            return "low"
        case .high:
            return "high"

print(describe(.high))        # `.case` sin calificar donde el tipo se conoce

# union: cada caso puede llevar sus propios datos
union Shape(Copyable):
    case empty()
    case rect(Int, Int)

def area(shape: Shape) -> Int:
    match shape:
        case .rect(w, h):
            return w * h
        case .empty():
            return 0

print(area(Shape.rect(2, 3)))
print(area(.empty()))
```

Lo que `enum`/`union` desugariza es **inestable**: traits `__Enum`/`__Union`/`EnumLike`, miembros generados y layout pueden cambiar. `EnumLike` (1.3) se movió a `std.builtin._enum` y salió del prelude; un tipo que conforma a mano debe importarlo de ahí:

```mojo
from std.builtin._enum import EnumLike

struct Kind(EnumLike, TrivialRegisterPassable):
    ...
```

## `guard` (1.3)

`guard` sale temprano si una condición booleana o un patrón de caso no se cumple. El cuerpo `else` **no puede caer al final** (debe hacer `return`/`raise`/`break`/`continue`). Los bindings del patrón exitoso permanecen en scope en el camino normal.

```mojo
def process(x: Optional[Int]) -> Int:
    guard case .some(v) = x else:
        return 0
    return v + 1            # v está en scope, camino normal sin anidar

def check(cond: Bool) -> Int:
    guard cond else:
        return -1
    return 1

# comptime guard
def f[T: AnyType]():
    comptime guard conforms_to(T, Deinitable) else:
        return
    # T es Deinitable aquí
```

## Convenciones de argumentos

El predeterminado es `imm` (préstamo inmutable, raramente se escribe explícitamente; `read` es un sinónimo obsoleto: el compilador avisa y sugiere `imm`). Las otras:

```mojo
def __init__(out self, var value: String):   # out = salida no inicializada; var = propiedad
def modify(mut self):                         # mut = referencia mutable
def consume(deinit self):                     # deinit = consumiendo/destruyendo
def view(ref self) -> ref[self] Self.T:       # ref = referencia con origen
def view2[origin: Origin, //](ref[origin] self) -> ...:           # ref[origin] = origen explícito
```

`var` y `ref` son palabras clave duras y **no pueden usarse como identificadores** en absoluto (`var ref = ...` → `"unexpected token in expression"`). Las palabras de convención `imm`, `read`, `mut`, `out`, `deinit` son palabras clave suaves: están bien como nombres de variables locales o parámetros `[...]`, pero son inválidas como nombres de argumentos (`def cmp(got: T, imm: T)` → `"error: expected argument name"`). Renómbralos (`expected`, `reference`, etc.).

## Argumentos de puntero y tensor: origen `_`, `Imm` a menos que se especifique

Sigue las [reglas de argumentos de puntero y tensor](references/idiomatic-mojo.md) para firmas y sitios de llamada. Ver [Sistema de orígenes](#sistema-de-orígenes) para casos que requieren un origen concreto.

## Métodos de ciclo de vida

```mojo
# Constructor
def __init__(out self, x: Int):
    self.x = x

# Constructor de copia (argumento `copy` solo por palabra clave)
def __init__(out self, *, copy: Self):
    self.data = copy.data

# Constructor de movimiento (argumento `deinit move` solo por palabra clave)
def __init__(out self, *, deinit move: Self):
    self.data = move.data^

# Destructor
def __deinit__(deinit self):
    dealloc(self.allocation^)
```

Para copiar: `var b = a.copy()` (proporcionado por el trait `Copyable`).

## Patrones de Struct

```mojo
# @fieldwise_init genera __init__ desde los campos; traits entre paréntesis
@fieldwise_init
struct Point(Copyable, Movable, Writable):
    var x: Float64
    var y: Float64

# Composición de traits con &
comptime KeyElement = Copyable & Hashable & Equatable
struct Node[T: Copyable & Writable]:
    var value: Self.T          # Calificar parámetros de struct con Self

# Struct paramétrico — // separa inferidos de explícitos
struct Span[mut: Bool, //, T: AnyType, origin: Origin[mut=mut]](
    ImplicitlyCopyable, Sized,
):
    ...

# @implicit en constructores permite conversión implícita
@implicit
def __init__(out self, value: Int):
    self.data = value

# Defaultable sin __init__ si todos los campos lo son (1.2+)
struct Point(Defaultable):
    var x: Int
    var y: Int
# Point() funciona sin escribir __init__

# Opt-out de trait con `not Trait` (1.2+); con motivo, `else "msg"`
struct Handle(not Movable else "a Handle is pinned to the port it opened", Writable):
    ...
```

El compilador sintetiza constructores de copia/movimiento cuando un struct se conforma a `Copyable`/`Movable` y todos los campos lo soportan.

### Calificar parámetros de struct con Self

Dentro del cuerpo de un struct, usa **siempre** `Self.ParamName`; los nombres de parámetros desnudos son errores:

```mojo
# INCORRECTO — acceso de parámetro desnudo
struct Container[T: Writable]:
    var data: T                        # ERROR: usar Self.T
    def size(self) -> T:                # ERROR: usar Self.T

# CORRECTO — calificado con Self
struct Container[T: Writable]:
    var data: Self.T
    def size(self) -> Self.T:
        return self.data
```

Esto aplica a todos los parámetros de struct (`T`, `N`, `mut`, `origin`, etc.) en todas partes dentro del struct: tipos de campo, firmas de métodos, cuerpos de métodos y declaraciones `comptime`.

### Copia / transferencia explícita

Los tipos que no se conforman a `ImplicitlyCopyable` (p. ej., `Dict`, `List` y structs de usuario que se conforman solo a `Copyable, Movable`) requieren `.copy()` explícito o transferencia de propiedad `^` — `return my_struct` da error hasta que transfieras con `^` o añadas conformidad `ImplicitlyCopyable`:

```mojo
# INCORRECTO — copia implícita de tipo no-ImplicitlyCopyable
var d = some_dict
var result = MyStruct(headers=d)   # ERROR

# CORRECTO — copia explícita o transferencia
var result = MyStruct(headers=d.copy())  # o: headers=d^
```

## Las importaciones usan el prefijo `std.`

```mojo
from std.testing import assert_equal, TestSuite
from std.algorithm import vectorize
from std.python import PythonObject
import std.random
from std.memory import Layout, alloc, dealloc   # 1.3: fuera del prelude
from std.builtin._enum import EnumLike          # 1.3: fuera del prelude
from max.gpu import ...                         # 1.1+: std.gpu es privado
```

Importaciones automáticas del Prelude (no necesitan importación): `Int`, `String`, `Bool`, `List`, `Dict`, `Optional`, `SIMD`, `Float32`, `Float64`, `UInt8`, `Pointer`, `Span`, `Error`, `DType`, `Writable`, `Writer`, `Copyable`, `Movable`, `Equatable`, `Hashable`, `rebind`, `print`, `range`, `len`, y más. `alloc`, `Layout`, `dealloc`, `OpaquePointer`, `EnumLike` **no** están en el prelude (1.3); impórtalos de `std.memory` / `std.builtin._enum`.

`rebind[TargetType](value)` reinterpreta un valor como un tipo diferente con la misma representación en memoria. Útil cuando expresiones de tipo en tiempo de compilación son semánticamente iguales pero sintácticamente distintas (p. ej., tipos de elementos TileTensor; ver habilidad GPU).

`std` está reservado como identificador a nivel de módulo: no puedes hacer `def std`, `import X as std` o `from X import std`. Los métodos de struct llamados `std` están bien.

Dentro de un paquete de múltiples módulos, `pkg.X.Y(...)` desde un submódulo necesita `import pkg` explícito; `import pkg.X as X` vincula solo `X`, no `pkg`.

Paquetes precompilados ya no filtran nombres (1.3): `from std.os import rmdir` vincula `rmdir`, pero `std.os.rmdir(...)` sin importar `std.os` ya no funciona. Mojo ya no busca módulos en subdirectorios planos (no paquetes) bajo un search path (1.3).

## `Writable` / `Writer` (reemplaza a `Stringable`)

```mojo
struct MyType(Writable):
    var x: Int

    def write_to(self, mut writer: Some[Writer]):       # para print() / String()
        writer.write("MyType(", self.x, ")")

    def write_repr_to(self, mut writer: Some[Writer]):   # para repr()
        t"MyType(x={self.x})".write_to(writer)           # t-strings para interpolación
```

- `Some[Writer]` — tipo existencial builtin (no `Writer` directamente)
- Ambos métodos tienen **implementaciones por defecto** vía reflexión si todos los campos son `Writable`; los structs simples no necesitan implementarlos
- Convertir a `String` con `String(value)`, no `str(value)`
- `EnumLike` formatea por su caso activo: `Shape.circle(3)` → `Shape.circle(3)`, `Shape.empty()` → `Shape.empty`

## Protocolo de iterador

Los iteradores usan `raises StopIteration` (no `Optional`):

```mojo
struct MyCollection(Iterable):
    comptime IteratorType[
        iterable_mut: Bool, //, iterable_origin: Origin[mut=iterable_mut]
    ]: Iterator = MyIter[origin=iterable_origin]

    def __iter__(ref self) -> Self.IteratorType[origin_of(self)]: ...

# El iterador debe definir:
#   comptime Element: Movable
#   def __next__(mut self) raises StopIteration -> Self.Element
```

For-in: `for item in col:` (inmutable) / `for ref item in col:` (mutable). `Iterator.count()`, `fold()`, `reduce()` (1.3): `reduce()` devuelve `None` para vacío y propaga errores con su tipo original.

## Tipos de memoria y puntero

| Tipo                                    | Uso                                                      |
|-----------------------------------------|----------------------------------------------------------|
| `Pointer[T, mut=M, origin=O]`           | Seguro, no nulo. Desreferenciar con `p[]`.               |
| `MutPointer[T, O]` / `ImmPointer[T, O]` | `Pointer` con `mut` fijo. Escribir estos en firmas.      |
| `Optional[Pointer[T, O]]`               | Puntero nullable; `None` es el nicho nulo.               |
| `Allocation[T]`                         | Handle propietario devuelto por `alloc`. Destruido explícitamente. |
| `Span(list)`                            | Vista contigua no propietaria.                           |
| `OwnedPointer[T]`                       | Propiedad única (como Rust `Box`).                       |
| `ArcPointer[T]`                         | Propiedad compartida con conteo de referencias.          |

`UnsafePointer` y los otros alias de puntero legacy fueron **eliminados** y son errores duros (ver la tabla superior). La mayoría de la API de punteros fue renombrada junto con ellos; esas ortografías antiguas aún compilan pero advierten:

| Obsoleto                    | Reemplazo                             |
|-----------------------------|---------------------------------------|
| `alloc[T](n)`               | `alloc(Layout[T](length=n))`          |
| `p.free()`                  | `dealloc(allocation^)`                |
| `p[i]`                      | `p.unsafe_offset(i)[]`                |
| `p + i`                     | `p.unsafe_offset(i)`                  |
| `p += i`                    | `p = p.unsafe_offset(i)`              |
| `p.load()` / `p.store(v)`   | `p.unsafe_load()` / `p.unsafe_store(v)` |
| `p.init_pointee_move(v)`    | `p.unsafe_write(v)`                   |
| `p.init_pointee_copy(v)`    | `p.unsafe_write(copy=v)`              |

### Buffers de heap: primero `List`

Un buffer que posee una función es un `List`, no `alloc` + `dealloc`. Nunca escribas `unsafe_alloc` / `unsafe_free` en código nuevo; están siendo eliminados.

| Necesidad                                             | Uso                                                       |
|-------------------------------------------------------|-----------------------------------------------------------|
| Un buffer que posee una función (test, bench, scratch)| `List(length=n, fill=v)` o `List(length=n, fill_with=f)`  |
| Un tamaño fijo pequeño                                | `Array[T, N](fill=v)`                                     |
| El lado host de una copia de dispositivo              | `ctx.enqueue_create_host_buffer[dt](n)`, o un `List`      |
| Alineamiento más estricto que el propio de `T`        | `alloc` con un `Layout` alineado, luego `into_managed()`   |
| Un tipo que posee almacenamiento de heap              | Un campo `Allocation` (abajo)                             |

```mojo
from std.memory import Layout, alloc

var x = List[Float32](length=n, fill_with=lambda i: Float32(i))
f(x)                     # una API que toma un Span
g(x.unsafe_ptr(), n)     # una API que necesita un puntero
ctx.enqueue_copy(dev_buf, x)
ctx.synchronize()
# El último uso de esta lista es una copia asíncrona; mantenerla viva past la sincronización.
_ = x^

# Alineado: un `Allocation` vivo no puede cruzar una llamada que lanza excepciones, así que termina
# de inicializar y llama a `into_managed()` antes de la siguiente llamada que lanza.
var a = alloc(Layout[Float32, alignment=.of_bytes[64]()](length=n))
# SEGURIDAD: El almacenamiento es fresco de `alloc`, así que ningún elemento tiene un valor para
# filtrar.
_ = a.storage().unsafe_init_with(lambda _i: 0)
var buf = a^.into_managed()  # se libera a sí mismo después de su último uso, incluso en raise
```

Mojo destruye una lista después de su último uso, no al final de su ámbito. Mantenerla viva (`_ = x^`, con un comentario explicando por qué) past la sincronización o lanzamiento cuando una copia asíncrona la lee después de su último uso, o cuando su dirección escapa sin rastreo (`Int(ptr)`, un campo o cast de origen no rastreado). `ManagedAllocation` no se re-exporta por `std.memory`; impórtalo de `std.memory.alloc`.

Cuando necesites `alloc`, `alloc(Layout[T](length=n))` devuelve un `Allocation[T]`, un tipo lineal que el compilador te obliga a disponer en cada camino: pásalo a `dealloc`, o llama a `unsafe_leak()` para tomar posesión del puntero desnudo:

```mojo
from std.memory import Layout, alloc, dealloc

var allocation = alloc(Layout[Int32](length=4))
var ptr = allocation.unsafe_ptr()
ptr.unsafe_write(Int32(1))
ptr.unsafe_offset(1).unsafe_write(Int32(2))
dealloc(allocation^)
```

Un struct que posee almacenamiento de heap debe guardar el `Allocation`, no un puntero filtrado. El compilador entonces exige la disposición en cada camino, y `dealloc` obtiene el `Layout` que necesita:

```mojo
from std.memory import Layout, Allocation, alloc, dealloc

struct Buffer[T: AnyType]:
    var _alloc: Allocation[Self.T]

    def __init__(out self, size: Int):
        self._alloc = alloc(Layout[Self.T](length=size))

    def __deinit__(deinit self):
        dealloc(self._alloc^)
```

Accede al almacenamiento con `self._alloc.unsafe_ptr()`, cuyo origen está atado a la asignación. No sustituyas `Pointer.unsafe_free()`: evita el `Layout`, y para `T` de tamaño cero libera el centinela colgante que devuelve `alloc`.

Un contenedor que ya rastrea su propia capacidad puede en su lugar almacenar un `ThinAllocation` y suministrar el `Layout` de nuevo en el momento de `dealloc`. Eso es lo que hace `List`; es una optimización, no la forma predeterminada.

`Pointer` es **no nulo por diseño**: `Bool(p)` no está disponible, no meramente obsoleto. Para almacenamiento nullable, usa `Optional[Pointer[T, origin]]` (mismo layout; `None` es el nicho nulo). Un origen `_` anidado dentro de él, como en `Optional[MutPointer[T, _]]`, hace que la función sea genérica sobre el origen.

`Pointer(unsafe_from_address=0)` **aborta** en CPU en todos los modos de build (1.3), con mensaje que nombra la línea. Usa `Optional[Pointer]` para representar null.

`MaybeUninit` (1.3) es `Copyable` (no `ImplicitlyCopyable`) cuando el elemento es trivialmente copiable/movible; copia con `.copy()`. `Layout` usa `length` (no `count`) y `len(layout)`; `Layout[T, alignment=.of_bytes[64]()](length=n)` para alineación comptime. `ArcPointer`/`OwnedPointer` (1.3) ya no requieren elemento `Deinitable`/`Movable`: `ArcPointer.deinit_with()`, `ArcPointer(init_with=)`, `OwnedPointer.deinit_with()`, `OwnedPointer(init_with=)`.

## Sistema de orígenes (no "tiempo de vida")

Mojo rastrea la procedencia de referencias con **orígenes**, no "tiempos de vida":

```mojo
struct Span[mut: Bool, //, T: AnyType, origin: Origin[mut=mut]]: ...
```

Tipos clave: `Origin`, `MutOrigin`, `ImmOrigin`, `MutUntrackedOrigin`, `ImmUntrackedOrigin`, `ImmStaticOrigin`. Usa `origin_of(value)` para obtener el origen de un valor.

**Nunca escribas `AnyOrigin` o `UnsafeAnyOrigin`** en ninguna ortografía (`MutAnyOrigin`, `ImmAnyOrigin`, `MutUnsafeAnyOrigin`, ...) a menos que el tipo de función de una API lo exija, y nunca llames a `.as_unsafe_any_origin()`. Son una válvula de escape insegura programada para eliminación: desactivan la comprobación de exclusividad y mantienen vivos todos los valores en el ámbito. Los argumentos de función toman `_` (ver Argumentos de puntero y tensor). Donde `_` no pueda usarse, nombra un origen concreto, la forma `Imm` para datos que solo se leen:

| Caso                                              | Origen                                                                          |
|---------------------------------------------------|---------------------------------------------------------------------------------|
| Kernel GPU pasado a `enqueue_function` (sin `_`)  | Salidas `MutUntrackedOrigin`, entradas `ImmUntrackedOrigin`; helpers toman `_`     |
| Puntero anidado (`_` dentro de `_` es rechazado)  | Parámetro inferido: `def f[o: ImmOrigin](p: ImmPointer[ImmPointer[T, o], _])`       |
| Campo de struct tomando prestado un valor Mojo    | Un parámetro de struct `origin`                                                   |
| Campo de struct no propietario en heap/dispositivo/C | `MutUntrackedOrigin` / `ImmUntrackedOrigin`                                     |
| Un tipo de función que una API fija               | El tipo exacto de la API, p. ej. `def_method`'s `Pointer[Self, MutUnsafeAnyOrigin]` |

Reemplazar AnyOrigin puede exponer un bug latente de tiempo de vida: resultados incorrectos, usualmente sin crash. Un valor any-origin vivo mantiene vivos todos los valores en el ámbito, así que el código que oculta un puntero a `x` del checker (almacenado en un campo any- o untracked-origin, lavado a través de `unsafe_from_address=Int(...)`, o casteado con `.as_unsafe_any_origin()`) solo funcionó por accidente. Una vez que los orígenes se threading, `x` se destruye después de su último uso *visible*. Confirma con `_ = x` después del último uso real; arregla atando el puntero (parámetro de origen en el struct, `Pointer(to=x)` sin cast), nunca restaurando AnyOrigin o cambiando a un origen no rastreado. Los orígenes no reordenan cargas o almacenes, así que no culpes al aliasing. El único efecto en codegen es la mutabilidad: en GPU, las cargas a través de un `ImmPointer` o `TileTensor` inmutable son invariantes por defecto, así que no leas memoria que otros hilos reescriban a través de uno.

### Interior origins (1.3)

Muchas APIs de stdlib devuelven referencias, spans, punteros e iteradores con **origen interior** del contenedor. Reasignar el contenedor o llamar a un método `mut self` los invalida; usarlos después es **error de compilación** (antes compilaba y leía memoria liberada).

APIs con interior origins: `List.unsafe_ptr()`, `Span(list)`, `String.unsafe_ptr()`, `String.unsafe_ptr_mut()`, `as_c_string_span()`, `split_at_grapheme()`, iteradores `codepoints()`/`bytes()`, `StringSpan(string)`, `Optional.value()`/`unsafe_value()`/`__getitem__()`, `OwnedPointer.ptr()`, `Variant.unsafe_get()`, punteros y spans de `Allocation`/`ManagedAllocation`/`ThinAllocation`.

```mojo
# INCORRECTO — span retenido a través de una mutación que reasigna
var span: Span[Int, _] = list
list.append(4)
print(span[0])  # error: use of invalidated interior reference

# INCORRECTO — ref usada tras reasignar el dueño
ref i = opt.value()
opt = None
print(i)  # error

# INCORRECTO — string mutado mientras un iterador está en uso
for c in s.codepoints():
    s += String(c)  # error

# INCORRECTO — span cuyo tipo nombra el origen del dueño
var span: Span[Byte, origin_of(list)] = list  # error

# INCORRECTO — asignación a string desde expresión que lee un span del mismo string
s = "0" + s   # error de aliasing

# CORRECTO — dejar el origen sin ligar, o tomar Span como argumento
def good(list: Span[Int, _]): ...
var span: Span[Int, _] = list
good(list)
list.append(4)

# CORRECTO — variable temporal para el string
var padded = "0" + s
s = padded^
```

Un `ref` con origen paramétricamente mutable promete **acceso de solo lectura** (1.3). Los orígenes mutables embebidos en el valor siguen siendo mutables.

## Testing

```mojo
from std.testing import assert_equal, assert_true, assert_false, assert_raises, TestSuite

def test_my_feature() raises:
    assert_equal(compute(2), 4)
    with assert_raises():
        dangerous_operation()

    # 1.3: assert_raises ampliado
    with assert_raises[ParseError]():              # solo tipo
        raise ParseError(position=2)
    with assert_raises(error=ParseError(position=2)):  # tipo y valor (Equatable)
        raise ParseError(position=2)
    with assert_raises(check=lambda (e: ParseError) -> Bool: e.position == 2):
        raise ParseError(position=2)               # tipo y predicado

def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
```

El subcomando CLI `mojo test` fue eliminado: ejecuta archivos de test con `mojo run` contra un runner `TestSuite.discover_tests` como el anterior. `assert_equal()` (1.3) compara un `Optional` con un valor plano y falla si el `Optional` está vacío.

## Iteración de Dict

Las entradas de Dict se iteran directamente: sin dereferenciación `[]`:

```mojo
for entry in my_dict.items():
    print(entry.key, entry.value)      # acceso directo a campo, NO entry[].key

for key in my_dict:
    print(key, my_dict[key])
```

`Dict`/`Set` toman `HasherBuilder` en vez de `Hasher` (1.3); el default es `DefaultHashBuilder[DefaultHasher]`. `Dict.keep_if(pred)` elimina in place las entradas para las que el predicado devuelve False; el predicado recibe `(key, mut value)` (1.3).

## Literales de colección

`List` **no tiene constructor posicional variádico**. Usa sintaxis de literal entre corchetes:

```mojo
# INCORRECTO — no hay constructor List[T](elem1, elem2, ...)
var nums = List[Int](1, 2, 3)

# CORRECTO — literales entre corchetes
var nums: List = [1, 2, 3]                        # List[Int]; tipo de elemento inferido
var nums: List[Float32] = [1.0, 2.0, 3.0]         # tipo de elemento explícito
var fixed = [1, 2, 3]                             # Array[Int, 3]: tamaño fijo, sin append
var evens = [x * 2 for x in range(3)]             # comprensión: List[Int]
var scores = {"alice": 95, "bob": 87}              # Dict[String, Int]
```

Un literal de lista no anotado es un `Array`, y un `[]` no anotado es un error. Un parámetro o tipo de retorno `List` da el mismo contexto que una anotación.

`List[T]` rechaza índices negativos en tiempo de compilación: usa `lst[len(lst) - 1]`, no `lst[-1]`. `List.shrink()` aborta con longitud negativa (1.3). `List.insert()` comptime funciona (1.3). `List` acepta elementos con origen mutable en `Dict`/`StringDict`/`Deque`/`LinkedList`/`List.insert()` (1.3). `List.extend()` y `List.resize()` crecen geométricamente (1.1): `capacity()` puede reportar más de lo pedido; `reserve()` sigue exacto. `List.append()`/`insert()`/`clear()`/`pop(i)` estabilizados (1.3).

## Acceso a Variant

`Variant[A, B]` es `ImplicitlyCopyable` solo si *todos* los brazos lo son. Con un brazo no copiable, indexar la variante la copia: usa el subíndice de brazo tipado:

```mojo
# INCORRECTO — `values[i]` copia implícitamente la Variant
var x = values[i].unwrap[T]()    # ERROR: no se puede copiar implícitamente

# CORRECTO — `values[i][T]` devuelve una ref al valor interno
var x = values[i][T].copy()          # o `^` para transferir
```

`Variant.take()`/`unsafe_take()` → `unwrap()`/`unsafe_unwrap()` (1.3).

## Decoradores comunes

| Decorador                                        | Propósito                               |
|--------------------------------------------------|-----------------------------------------|
| `@fieldwise_init`                                | Generar constructor fieldwise           |
| `@implicit`                                      | Permitir conversión implícita           |
| `@inline(.always)` / `@inline(.nodebug)`         | Forzar inline (1.1+)                    |
| `@inline(.never)`                                | Prevenir inline                         |
| `@staticmethod`                                  | Método estático                         |
| `@deprecated("msg")`                             | Advertencia de obsolescencia            |
| `@doc_hidden`                                    | Ocultar de docs                         |
| `@__doc_inline`                                  | Documentar símbolos importados (1.1)    |
| `@explicit_destroy("msg")` (obsoleto 1.3)        | Añadir `else "msg"` a la conformidad `Deinitable`: `not Deinitable else "msg"`, `Deinitable where cond else "msg"` |

Dos `@inline` que discrepan son error (1.1). `@always_inline` + `@no_inline` ya no compila silenciosamente.

## Referencias de miembros contextuales: preferir `.member`

Donde el tipo esperado ya es conocido, escribe `.member` en lugar de `Type.member`; el compilador lo reescribe a `Type.member`. Idiomático en toda la base de código para `DType` y `AddressSpace`:

```mojo
var v = SIMD[.float32, 4](1.0, 2.0, 3.0, 4.0)     # no SIMD[DType.float32, 4]
comptime if dtype == .bfloat16: ...                # el arg `__eq__` provee contexto
v.cast[.float32]()
ctx.enqueue_create_buffer[.int32](num_rows)
unsafe_stack_allocation[1, Int32, address_space=.shared]()

def f[dtype: DType = .float32](x: TileTensor[.bfloat16, L, _]): ...
```

Funciona para alias `comptime` y métodos estáticos de cualquier tipo, incluyendo cadenas (`.red.opacity(0.5)`) y literales de colección tipados (`List[Color] = [.red]`). El contexto viene de un tipo declarado `var`/`ref`, un tipo de argumento de llamada, un destino `return` o el tipo de elemento de un literal de colección tipado. Sin ninguno de esos, califica el nombre:

| Sin tipo contextual             | Debes escribir                                           |
|---------------------------------|----------------------------------------------------------|
| Binding no anotado              | `comptime t = DType.float32` (o anotar `t: DType`)       |
| Callee sobrecargado             | `size_of[DType.float32]()` — las sobrecargas no se buscan |
| Literal de tupla desnudo        | `dtype in (DType.bfloat16, DType.float16)`               |
| Posición de tipo                | `.Foo` donde se espera un *tipo* es un error             |

## Conversiones numéricas: deben ser explícitas

No hay conversiones implícitas entre *variables* numéricas. Usa constructores explícitos:

```mojo
var x = Float32(my_int) * scale    # CORRECTO: Int → Float32
var y = Int(my_uint)               # CORRECTO: UInt → Int
```

**Los literales son polimórficos**: `FloatLiteral` e `IntLiteral` se auto-adaptan al contexto:

```mojo
var a: Float32 = 0.5              # el literal se convierte en Float32
var b = Float32(x) * 0.003921    # el literal se adapta: no hace falta envolver
var v = SIMD[.float32, 4](1.0, 2.0, 3.0, 4.0)  # los literales se adaptan
```

`Int.MAX`/`UInt8.MIN`/`Float32.MAX_FINITE` → `Int.max`/`UInt8.min`/`Float32.max_finite` (1.3). `SIMD.cast()` envuelve (wrap); `SIMD.try_cast()` lanza `TryCastSIMDError` si algún lane está fuera de rango (1.3): `Int(-1).try_cast[.uint8]()` lanza; `Int(-1).cast[.uint8]()` es 255. `**` con exponente entero no trunca a 32 bits; elevar SIMD integral o `SIMDLength` a potencia negativa aborta en runtime (usar base flotante); `IntLiteral` a potencia `IntLiteral` negativa da float literal exacto (`2**-1 == 0.5`, `(-1)**-3 == Float64(-1.0)`, `0**-1 == nan`) (1.3). `divmod(x, 0.0)` devuelve `(inf, nan)`/`(-inf, nan)`/`(nan, nan)` (1.3). `pow(base, exp, mod)` disponible para enteros hasta 64 bits (1.3): `pow(3, -1, 7) == 5`. `!=` y `SIMD.ne()` devuelven True si algún operando es NaN; `Bool()` de NaN escalar es True (1.3).

## Operaciones SIMD

```mojo
# Construcción y acceso a lanes
var v = SIMD[.float32, 4](1.0, 2.0, 3.0, 4.0)
v[0]                              # leer lane → Scalar[.float32]
v[0] = 5.0                        # escribir lane

# Cast de tipo
v.cast[.uint32]()                 # elemento por elemento → SIMD[.uint32, 4] (wrap)
v.try_cast[.uint8]()              # lanza TryCastSIMDError si algún lane está fuera de rango (1.3)

# Clamp (método)
v.clamp(0.0, 1.0)                 # clamp elemento por elemento a [lower, upper]

# min/max son FUNCIONES LIBRES, no métodos
from std.math import min, max
min(a, b)                          # min elemento por elemento (args SIMD del mismo tipo)
max(a, b)                          # max elemento por elemento

# Ternario elemento por elemento vía bool SIMD
var mask = v.gt(0.0)              # SIMD[.bool, 4] — `v > 0.0` es
                                  # solo Scalar y falla al compilar
mask.select(true_case, false_case) # selecciona por lane

# Reducciones
v.reduce_add()                     # suma horizontal → Scalar
v.reduce_max()                     # max horizontal → Scalar
v.reduce_min()                     # min horizontal → Scalar

# Shuffle (1.3: sin IndexList)
v.shuffle[3, 2, 1, 0]()            # lanes como parámetros
# o máscara comptime como Array[SIMDLength, N]
```

`Float32`/`Float64` imprimen el decimal más corto que redondea al mismo valor (1.3). `SIMD.split()` devuelve mitades con ancho concreto; `SIMDLength` gana `//` (1.3). `SIMD.from_bytes()`/`as_bytes()` usan `endian=.big`/`.little` (1.2); `to_endian()`/`from_endian()` disponibles (1.2).

## Strings

**Todas las importaciones explícitas de stdlib requieren el prefijo `std.`.** La tabla de sintaxis eliminada muestra las correcciones más comunes, pero la regla es universal. Los tipos del Prelude (`Int`, `String`, `List`, etc.) se auto-importan y no necesitan sentencia de importación.

`len(s)` devuelve **longitud en bytes**, no cuenta de codepoints. Las strings Mojo son UTF-8. El indexado por bytes requiere sintaxis de palabra clave: `s[byte=idx]` (no `s[idx]`). `len(s)` está obsoleto en `String`: usa `s.byte_length()` o `s.count_codepoints()`.

`split`, `removeprefix`, `removesuffix` devuelven `StringSpan` (o `List[StringSpan]`) viendo la fuente: envuelve con `String(...)` para materializar un `String` propietario.

### Indexado de String (error común)

```mojo
# INCORRECTO — error de compilación
var ch = s[0]
var sub = s[0:10]

# CORRECTO — acceso a nivel de byte
var ch = s[byte=0]              # devuelve StringSpan
var ch_str = String(s[byte=0])  # si necesitas un String

# CORRECTO — iterar codepoints para truncamiento
var result = String("")
var count = 0
for cp in s.codepoint_slices():
    if count >= 10:
        break
    result += String(cp)
    count += 1
```

```mojo
var s = "Hello"
len(s)                  # 5 (bytes)
s.byte_length()         # 5 (igual que len)
s.count_codepoints()    # 5 (cuenta de codepoints: difiere para no-ASCII)

# Iteración: `for c in s:` está obsoleto; usa codepoint_slices()
for cp_slice in s.codepoint_slices():
    print(cp_slice)

# Valores de codepoint
for cp in s.codepoints():
    print(Int(cp))      # Codepoint es un tipo de valor escalar Unicode

# StaticString = StringSpan con origen estático (zero-allocation)
comptime GREETING: StaticString = "Hello, World"

# t-strings para interpolación (lazy, type-safe)
var msg = t"x={x}, y={y}"

# String.format() para formateo en runtime
var s = "Hello, {}!".format("world")
```

### Cambios 1.2-1.3 en Strings

- **`StringSpan` es inmutable** (1.2). `MutStringSpan`, `MutStringSlice` y `StringSpan(mut=...)` eliminados.
- **`find()`/`rfind()` devuelven `Optional[Int]`** (1.3). `s.find(x) == -1` es **siempre False**; `!= -1` **siempre True**; `if s.find(x):` es True **solo si se encuentra**. Usa `x in s`, `s.find(x) is .none`, o pattern matching:
  ```mojo
  if case .some(eq) = line.find("="):
      print(line[byte=:eq])
  print("!" in line)
  ```
- **`ord(s)` y `Codepoint(s)` lanzan** en runtime si `s` no es exactamente un codepoint (1.3). En string literal nunca lanzan; literal no-codepoint es error comptime. `Codepoint.ord()` deprecado → `Codepoint(s)`.
- **`String(from_utf8=)` y `StringSpan(from_utf8=)` lanzan `UTF8Error`** (1.3); `valid_up_to()` da el índice del byte inválido.
- **`String.capacity()`/`reserve()` → `capacity_bytes()`/`reserve_bytes()`** (1.3).
- **`String.isspace()`/`StringSpan.isspace()` → `is_ascii_whitespace()`** (1.2).
- **`hash_bytes(ImmSpan[Byte])`** (1.2/1.3); `hash(ptr, len)` deprecado/eliminado. `std.hashlib` → `std.hash`.
- **`upper()`/`lower()`** aplican todos los mapeos Unicode especiales (`"ᾳ".upper() == "ΑΙ"`, `"İ".lower()` conserva el punto) (1.3). `splitlines()` ya no trata tab como salto (1.3).
- **`startswith()`/`endswith()`** semántica Python: afijo vacío verdadero, `start`/`end` negativos cuentan desde el final, `end` más allá se clampa (1.2).
- **`atol()`/`Int(String)`** (1.3): lanza fuera de rango `Int`; rechaza número terminado en `_` con espacio (`atol("9_ ")` lanza); acepta >19 dígitos significativos; malformados (`"1..2"`, `"1e5.0"`, `"1e--5"`) lanzan.
- **`String.set_byte_length()`/`as_string_slice()`** eliminados (1.1). Usa `StringSpan(s)`.
- **`StringSlice`/`ImmStringSpan`/`ImmStringSlice`** deprecados → `StringSpan` (1.3).
- **`t-strings`**: `\0` en texto literal se conserva (1.2); interpolaciones capturadas por referencia (1.2); `TString` sin format string como parámetro (1.1).
- **`os.path.join()`** usa separador según ruta acumulada: `join("/", "a", "b") == "/a/b"` (1.1). `normpath()` y `Path.devnull()` añadidos (1.3).

## Manejo de errores

`raises` puede especificar un tipo. `try`/`except` funciona como Python, y en 1.3 **admite múltiples `except` tipados**:

```mojo
def might_fail() raises -> Int:          # lanza Error (por defecto)
    raise Error("algo salió mal")

def parse(s: String) raises Int -> Int:  # lanza tipo específico
    raise 42

# 1.3: múltiples except tipados
try:
    read_input()
    parse_input()
except IOError as error:
    recover_io(error)
except ParseError as error:
    report_parse_error(error)
except as error:                          # handler sin tipo final
    report_other_error(error)

# try con un solo except (sigue funcionando)
try:
    var x = parse("bad")
except err:                               # err es Int
    print("código de error:", err)
```

Reglas de 1.3: Mojo elige el **primer** handler cuyo tipo acepta el error; el handler sin tipo final captura el resto; tipos heterogéneos se unifican a un tipo común o `Error`; **error en compilación** para tipos no manejados; **warning** para `except` inalcanzables. `__exit__` acepta `var self` y `deinit self`. `with foo: pass` no copia si `foo` es referencia. Un error lanzado en `try`/`except`/`finally` conserva su tipo original al propagarse por `finally` (fix 1.3).

**`IOError` e `IOErrorKind` (1.3):**

```mojo
from std.io import IOError, IOErrorKind
import std.os

try:
    os.remove(path)
except e:
    if e.kind() != .not_found:
        raise e
```

Lanzan `IOError`: funciones de fichero/directorio de `std.os` (`mkdir`, `remove`, `listdir`), `open()`, `FileHandle`, métodos de `Path`, `RawFileDescriptor.read_bytes()`/`fchdir()`/`close()`, `FileDescriptor.close()`. `FileHandle` ya no es `Defaultable` y `close()` **consume** (`f^.close()`); usa `Optional[FileHandle]` (mismo tamaño). `stdin`/`stdout`/`stderr` son `BorrowedFileDescriptor`; `print(file=...)` acepta `FileHandle` o `FileDescriptor` por conversión implícita. `FileDescriptor` (1.3) es owning/linear: `close()` explícito (`fd^.close()`), movable no copyable; `BorrowedFileDescriptor` es copiable no propietario con el origen del dueño.

`match` / `comptime match` / `if case` / `while case` están estabilizados: ver [idiomatic-mojo.md §10](references/idiomatic-mojo.md) para las formas de patrón y cuándo preferirlas sobre cadenas `elif`. `guard` (1.3) para salidas tempranas con bindings que permanecen en scope.

Desenvuelve `Optional`/`OptionalReg` con un patrón, no `.value()` / `.unsafe_value()`. [§10](references/idiomatic-mojo.md) dice qué forma encaja:

```mojo
# INCORRECTO
if not opt:
    return -1
use(opt.value())
# CORRECTO
guard case .some(x) = opt else:     # else debe salir
    return -1
use(x)                                # x permanece vinculado hasta el final del bloque
if case .some(x) = opt:               # usarlo solo si está presente
    use(x)
var n = opt.or_else(0)                # por defecto
```

`Optional.Some`/`.None` → `.some`/`.none` (1.3, sin alias). Construir un `Optional` no cambia (`Optional(5)`).

Async se escribe `__async def` y `__await` (`async`/`await` desnudos aún parsean pero advierten que async es inestable) (1.2); el soporte está inacabado y sus tipos son privados: no escribas async Mojo todavía.

## Tipos de función y cierres

Un cierre es un `def` anidado o un `lambda` de una expresión, con cualquier lista de captura en `{}` después de la lista de args. `escaping`, `capturing`, `@__parameter` y `@__copy_capture` están eliminados (1.3):

```mojo
comptime MyFn = def(Int) -> None                  # trait de cierre
def runner[F: def(Int) -> None](f: F): ...        # los cierres son valores
def apply[f: def(Int) thin -> Int](): ...         # fn comptime: debe ser thin

def closure(i: Int) {mut count, imm ptr, var x}:  # capturas: mut/imm/var
    count += ptr[i] + x^                          # `^` en el sitio de uso, no en `{}`

vectorize[simd_width](size, closure)

var inc = lambda (x: Int): x + 1                  # el cuerpo es una expresión
filter(items, lambda x {lo}: x > lo)              # los tipos vienen de `filter`
filter(items, lambda x {lo} -> Bool: x > lo)      # capturas antes de `->`
apply[lambda x: x * 2]()                          # comptime: lambda thin
```

Omite los tipos de lambda que el sitio de llamada ya da (1.3). Un lambda pasado donde se espera un tipo de función (`def(...)` o `Some[def(...)]`) toma sus parámetros, argumentos y tipos de resultado faltantes de ese tipo:

- Declara tantos parámetros y argumentos como el tipo esperado, sin contar los auto-parameterizados (`Param[_]`).
- Un tipo que escribas debe coincidir exactamente con el tipo esperado; sin conversiones.
- Los argumentos sin tipo pueden omitir los paréntesis (`lambda x, y: x + y`). Una lista desnuda no puede tener tipos o efectos: escribe `lambda (x) raises: ...`.

Sin tipo esperado (`var f = lambda ...`), tipa cada argumento. El tipo de resultado es el tipo rvalue del cuerpo, así que un cuerpo que devuelve un argumento no copiable necesita `.copy()`. Un cuerpo de lambda no infiere los parámetros de struct del llamador: `List(length=n, fill_with=lambda i: Float32(i))` falla, así que escribe `List[Float32](...)`.

`imm` es el predeterminado. `var x` es propiedad: transfiere con `x^` en el sitio de uso. Un cierre con capturas es un valor en runtime, así que pásalo como argumento (`f(my_closure)`). Solo una función o lambda `thin` puede ser un parámetro en tiempo de compilación: sin capturas, y sin lista de captura otra que `{}`. Un `{imm}` o `{mut}` escrito hace que un lambda capture incluso cuando no usa ninguna variable externa. Un closure con captura por valor `{var^}` es `Copyable` si todas las capturas lo son (1.3).

`Tuple.consume_elements()`, `Tuple.deinit_with()`, `VariadicPack.consume_elements()`, `SIMD.reduce()` toman el handler como closure runtime (1.2).

## Patrones, `match` y `guard` — referencia rápida

`match` (1.2), `comptime match` (1.2), `if case`/`while case` (1.2), `guard`/`comptime guard` (1.3). Detalle completo en [idiomatic-mojo.md §10](references/idiomatic-mojo.md).

```mojo
match status_code:
    case 200: ...
    case 301 | 302: ...
    case code if code >= 500: ...
    case _: ...

# Destructuring de listas (1.2)
var [first, *middle, last] = values

# if case / while case
if case .some(item) = value: ...
while case .some(item) = get_next(): ...

# Bindings var en patrones con payload no-Movable (1.3)
match opt:
    case .some(var value): use(value)   # sin copia

# tuple de no-copiables transferidos (1.3)
var (x, y) = (a^, b^)

# comptime match como type switch
comptime match T:
    case == Int: ...
    case == String: ...
    case _: ...
```

`match` sin catch-all (`case _`) emite warning si los casos son literales o el sujeto es `EnumLike` abierto (1.3). Un patrón posicional de lista de inicializador (`case .range({0, 5}):`) contra un struct es error; usar nombres de campo (1.3).

## Jerarquía de tipos

```text
AnyType
  Deinitable                      — auto __deinit__; la mayoría de tipos
  Movable                         — __init__(out self, *, deinit move: Self)
    Copyable                      — __init__(out self, *, copy: Self)
      ImplicitlyCopyable(Copyable, take)
    RegisterPassable(Movable)
      TrivialRegisterPassable(ImplicitlyCopyable, take, Movable, RegisterPassable)
```

`Tuple` de tipos trivialmente copiables/movibles/destructibles es trivial también (1.3). `Tuple` ya no requiere elementos `Movable` (1.3). `MaybeUninit` es `Copyable` (no `ImplicitlyCopyable`) (1.3). `ArcPointer`/`OwnedPointer` ya no requieren elemento `Deinitable`/`Movable` (`deinit_with()`, `init_with=`) (1.3). `ConvertibleToPython` (1.3): `Bool`, `Scalar`, `String`, `StringSpan`, `StringLiteral` conforman; constructor único + `ConversionToPythonErrorType` (default `Never`); `String` sigue lanzando `Error`. `c_pid_t` es `c_int` (1.3). `c_char` refleja la signitud real del target (unsigned en Linux/ARM) (1.2). `Int` es alias de `Scalar[DType.int]` (1.0); overloads `Int` redundantes eliminados (1.1). `Hashable` y `Hasher` estabilizados (1.3).
````
