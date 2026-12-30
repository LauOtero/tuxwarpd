---
name: mojo-metaprogramming
description: Metaprogramación en Mojo 1.3.0 con comptime, parameterización de structs y funciones, comptime for/if/match/guard, variadic packs, auto-parameterización, reflexión con @fieldwise_init y @implicit, type_of, tipos condicionales, where ... else, not Trait y enum/union. Cubre la sustitución de alias/@parameter por comptime y los patrones de generación de código en tiempo de compilación.
metadata:
  author: Tuxedo Team
---

<!-- PAUTAS EDITORIALES
Capa de corrección para el conocimiento preentrenado sobre metaprogramación en Mojo.
Cada línea cuesta contexto:
- Sé conciso. Tablas y código antes que prosa.
- No dupliques: lo que muestra un ejemplo no se explica además en un párrafo.
- Incluye solo lo que *difiera* de lo que generaría un modelo preentrenado.
- Compila cada ejemplo antes de añadirlo.
-->

# Metaprogramación en Mojo 1.3.0

Mojo distingue **parámetros** (valores de tiempo de compilación, entre `[]`) de **argumentos** (valores de runtime, entre `()`). `comptime` es la palabra clave para evaluación en tiempo de compilación y reemplaza a `alias` y `@parameter if`/`for` (eliminados en 1.1).

## Dónde puede ir `comptime`

| Construcción | Ámbito de módulo | Dentro de función |
|---|---|---|
| `comptime N = 1024` | sí | sí |
| `comptime MyType = Int` | sí | sí |
| `comptime if` / `comptime for` / `comptime assert` / `comptime guard` / `comptime match` | **no compila** | sí |

```mojo
comptime N = 1024
comptime MyType = Int

def main():
    comptime if N > 512:
        print("grande")

    comptime for i in range(3):
        print(i)  # se desenrolla en compilación

    comptime for i in reversed(range(3)):  # 1.3
        print(i)
```

`comptime for` requiere límites conocidos en compilación; el compilador desenrolla el bucle y especializa el código. **Excepción 1.3:** `external_call()` en comptime contra una shared library prebuilt cargada con `--interpreter-libs=<ruta>`.

```mojo
# 1.3: --interpreter-libs=path/to/libcompute.so
comptime result = external_call["compute", Int64](Int64(3), Int64(4))
```

## Parameterización de funciones

```mojo
def repeat[count: Int](msg: String):
    comptime for _ in range(count):
        print(msg)

def main():
    repeat[3]("Hola")  # Hola Hola Hola
```

El compilador crea una versión concreta de `repeat` por cada valor único de `count`; si no puede resolver el parámetro, la compilación falla.

`@inline(value)` (1.1) selecciona el nivel de inline desde un `InlineLevel` (`.always`, `.nodebug`, `.never`, `.automatic`). El valor puede depender de un parámetro:

```mojo
@inline(.always)
def doubled(x: Int) -> Int:
    return x * 2

@inline(policy)
def scaled[policy: InlineLevel](x: Int) -> Int:
    return x * 3

def main():
    print(doubled(1) + scaled[.never](2))
```

Dos `@inline` que discrepan son error (1.1); `@always_inline` + `@no_inline` ya no compila silenciosamente.

## Parameterización de structs

```mojo
struct FixedBuffer[size: Int]:
    var data: Array[UInt8, Self.size]  # `Self.size`, no `size`

    def __init__(out self):
        self.data = Array[UInt8, Self.size](fill=0)

@fieldwise_init
struct MyList[T: Copyable & Deinitable]:  # `T: AnyType` no sirve para List[T]
    var items: List[Self.T]
```

Los parámetros pueden ser tipos (`T: AnyType`) o valores (`size: Int`). **`InlineArray` se eliminó en 1.1**; usa `Array` (no requiere import).

Dentro del cuerpo de un struct, califica siempre los parámetros con `Self`: `Self.size`, `Self.T`, no `size`, `T`.

## Restricciones: `where ... else`, `not Trait`, `comptime assert`

`where` exige la condición en la firma y el llamador debe poder demostrarla. En 1.2/1.3, la forma preferida lleva `else "<msg>"`:

```mojo
# 1.2+: preferido
def doble[N: Int]() -> Int where N > 0 else "N debe ser positivo":
    return N * 2

def triple[N: Int]() -> Int:
    comptime assert N > 0, "N debe ser positivo"
    return doble[N]()  # el assert sirve como prueba para `where`

def main():
    print(doble[4](), triple[2]())  # 8 4
```

**`comptime assert` debe estar dentro del cuerpo de una función o método**; no en el ámbito de módulo/struct.

Exclusión de traits (1.2): `not Trait` sustituye a `Trait where False`; `not Trait else "<msg>"` añade motivo. Conformidad condicional con mensaje (1.3):

```mojo
# 1.2+: exclusión
struct Handle(not Movable else "a Handle is pinned to the port it opened"):
    ...

# 1.3: mensaje en conformidad condicional (sustituye a @explicit_destroy)
struct Box[T: Movable](
    Deinitable where conforms_to(T, Deinitable) else "use `deinit_with()` for non-Deinitable elements",
):
    ...
```

`where` en tipos de función (1.1): un tipo `def(...)` fino puede llevar `where` al final, lo que permite que un algoritmo genérico declare lo que promete de la función que recibe:

```mojo
comptime Kernel = def[w: Int](Int) thin -> None where (
    w > 0, "width must be positive"
)

def apply[F: Kernel](x: Int):
    F[4](x)     # ok
    F[0](x)     # error: violated constraint
```

El `where` se liga al tipo de función más interno; si el resultado es un tipo de función y hay `where` a nivel de declaración, parentiza el resultado:

```mojo
def make[n: Int]() -> (def() thin -> None) where n > 0: ...
```

## `comptime match` (1.2), `comptime guard` (1.3), `enum`/`union` (1.3)

`comptime match` despacha en compilación y vincula nombres como parámetros (no `var`/`ref`). El sujeto y los guards deben ser comptime:

```mojo
def clasifica[T: AnyType]() -> String:
    comptime match T:
        case == Int:
            return "entero"
        case == String:
            return "cadena"
        case _:
            return "otro"

def matmul_tile[m: Int, n: Int, k: Int]():
    comptime match (m, n, k):
        case (16, 16, 16):
            ...  # ruta optimizada
        case (mt, nt, kt) if mt * nt <= 256:
            ...  # tamaños limitados usables como parámetros
        case _:
            ...
```

`comptime match` sobre `DType` o tag de enum: brazos `.NAME` para `DType`, brazos `== value` para tag `Int`. Un `case _:` con `comptime assert` falla en build time si aparece un valor nuevo:

```mojo
comptime match dtype:
    case .float32 | .float64:
        ...
    case .float16 | .bfloat16:
        ...
    case _:
        comptime assert False, t"unsupported dtype {dtype}"
```

`comptime guard` (1.3): salida temprana en comptime con refinamiento de tipos y conformidades:

```mojo
def f[T: AnyType]():
    comptime guard conforms_to(T, Deinitable) else:
        return
    # T es Deinitable aquí; se deinit tras su último uso
```

`enum` y `union` (1.3) son **palabras clave** y tipos de primera clase para pattern matching. En `comptime match`, compara con `== Type` (identidad de tipo en Mojo, no `is`):

```mojo
enum Level(Writable):
    case low
    case high

union Shape(Copyable):
    case empty()
    case rect(Int, Int)

comptime match T:
    case == Level: ...
    case == Shape: ...
    case _: ...
```

Un `match` sin `case _` sobre literales o un `EnumLike` abierto emite warning (1.3). `EnumLike` salió del prelude en 1.3: `from std.builtin._enum import EnumLike`.

## `type_of` y despacho por tipo

`type_of(x)` devuelve el tipo de un valor en tiempo de compilación:

```mojo
comptime if type_of(x) == Float32:
    ...
```

`conforms_to()` (1.3): devuelve el resultado correcto para tipos de closure. Un lookup de witness guardado por `conforms_to()` ya no falla para tipos que no conforman. `comptime guard conforms_to(T, Deinitable) else: return` refina `T`.

## Tipos condicionales (1.2/1.3)

Un tipo condicional `A if c else B` se refina al brazo seleccionado dentro de un `comptime if c:` y su `else`, y tras un `comptime assert c`. En 1.3, también tras un `comptime guard` booleano:

```mojo
def describe[present: Bool](value: Int if present else NoneType):
    comptime if present:
        print("value:", value + 1)  # value es Int aquí
    else:
        print("empty")               # value es NoneType aquí

def make[present: Bool]() -> Int if present else NoneType:
    comptime if present:
        return 42      # Int convierte al tipo condicional
    else:
        return None

def refined[present: Bool](value: Int if present else NoneType):
    comptime guard present else:
        return
    # present es True aquí; value es Int
```

## Variadic packs (1.3)

Un pack variádico (`*args: *Ts`) puede mezclar argumentos y packs desempaquetados; el callee recibe un solo pack con todos los elementos en orden. Desempacar el mismo pack dos veces en un argumento `mut pack` es error de aliasing.

```mojo
def show[*Ts: Writable](*args: *Ts): ...

def wrap[*Ts: Writable](*args: *Ts):
    show("[", *args, "]")
    show(*args, *args)   # error de aliasing
```

`VariadicPack` conforma a `Writable` si todos sus elementos lo hacen (1.3). `VariadicPack.consume_elements()` toma el handler como closure runtime (1.2), igual que `Tuple.consume_elements()` y `Tuple.deinit_with()`.

`Tuple` (1.3): los elementos ya no necesitan `Movable`; un `Tuple` es `Movable` solo si todos sus elementos lo son. `Tuple(init_with=)` construye cada elemento in place desde un closure parametrizado en el índice:

```mojo
comptime T = Tuple[Pinned, Pinned]  # Pinned no es Movable
var t = T(init_with=lambda [i: Int]() -> T.Ts[i]: Pinned(i * 10))
```

Un `Tuple` cuyos elementos son trivialmente copiables/movibles/destructibles es trivial también (1.3). `Tuple.first_of[T]()` (1.2) devuelve referencia al primer elemento de tipo `T`.

## Auto-parameterización (1.3)

Un `_` anidado a cualquier profundidad del tipo de un argumento se convierte en parámetro implícito de la función:

```mojo
def process(p: Optional[Pointer[Int, _]]): ...
```

Los parámetros creados por auto-parameterización de un struct paramétrico heredan las restricciones que el struct define sobre esos parámetros.

Un parámetro con default que depende de otros parámetros puede quedarse sin ligar; el compilador refina el default cuando se dan los parámetros de los que depende:

```mojo
def depends_on_a[a: Int]() -> Int:
    return a

struct NestedDeps[a: Int, b: Int = depends_on_a[a]()]:
    ...

comptime Partial = NestedDeps[_]   # ya no es error
comptime Bound = Partial[3]        # NestedDeps[3, depends_on_a[3]()]
```

## Reflexión con `@fieldwise_init` y `@implicit`

`@fieldwise_init` genera un `__init__` que acepta todos los campos como argumentos. `@fieldwise_init("implicit")` genera además un inicializador implícito, siempre que el struct tenga **exactamente un campo de instancia**.

```mojo
@fieldwise_init("implicit")
struct UserId:
    var value: Int

def greet(id: UserId):
    print("Hola", id.value)

def main():
    greet(42)          # conversión implícita
    greet(UserId(42))  # explícita
```

Para conversiones más complejas, escribe un `@implicit` manual (decorador válido solo en métodos, un solo argumento):

```mojo
@fieldwise_init
struct Meters:
    var value: Float64

    @implicit
    def __init__(out self, cm: Int):
        self.value = Float64(cm) / 100.0
```

`Defaultable` (1.2): un struct conforma a `Defaultable` sin definir `__init__` si todos sus campos conforman a `Defaultable`; el inicializador por defecto se sintetiza por reflexión.

## Reflexión: `reflect[T]` (API inestable)

Sin import. **1.3:** `reflect[T].field["x"]` → `reflect[T].Field["x"]`; `TypeList.of` → `TypeList.Of`, `Tabulate`, `Splat`; `ParameterList.size` → `ParameterList.length`; `IsTriviallyCopyable[T]` → `is_trivially_copyable[T]` (y `is_trivially_movable`, `is_trivially_deinitable`).

```mojo
@fieldwise_init
struct Config:
    var host: String
    var port: Int

def campos[T: AnyType]():
    comptime names = reflect[T].field_names()
    comptime for i in range(reflect[T].field_count()):
        print(String(comptime (names[i])))

def main():
    campos[Config]()  # host, port
```

También: `field_types()`, `field_ref[i](valor)`, `field_offset[index=i]()`, `name()`. `TypeList.any()`/`all()` (antes `any_satisfies`/`all_satisfies`, 1.1).

`is_trivially_copyable[T]`, `is_trivially_movable[T]`, `is_trivially_deinitable[T]` son predicados comptime (sin paréntesis); sustituyen a `IsTriviallyCopyable[T]` y a las funciones `is_trivially_copyable[T]()` de 1.1.

`__functions_in_module()` (1.3): fix del crash que podía aparecer o desaparecer tras editar un fichero de test; usado por `TestSuite.discover_tests()`. `get_function_name()` (1.3): devuelve el nombre original cuando la función se pasa a través de un parámetro de tipo de función variádica `def(*args: *Ts) thin`.

`abi()` (1.3): toma un `CallingConvention`; `abi(.c)` y `abi("C")` funcionan. El operando debe plegar a un valor concreto; no puede depender de un parámetro.

## `comptime assert`

```mojo
def checked[N: Int]():
    comptime assert N > 0, "N debe ser positivo"
```

`comptime assert` debe estar dentro del cuerpo de una función o método; no en el ámbito de módulo.

## Anti-patrones

| No | Sí |
|----|----|
| `alias` | `comptime` (1.1) |
| `fn` | `def` (1.1) |
| `let` | `var` (1.0) |
| `@parameter if` / `@parameter for` | `comptime if` / `comptime for` (1.1) |
| `@parameter`, `@__parameter`, `@__copy_capture`, `@__move_capture`, efecto `capturing` | lista de captura `{imm}`/`{var x}`/`{mut x}` y closure como valor (1.3) |
| `InlineArray[UInt8, size]` | `Array[UInt8, Self.size]` (1.1) |
| `struct FixedBuffer[size: Int]: var data: Array[UInt8, size]` (sin `Self.`) | `Self.size` (dentro del struct, siempre `Self.`) |
| `T: AnyType` para `List[T]` | `T: Copyable & Deinitable` |
| `comptime if`/`comptime for` a nivel de módulo | Dentro de una función |
| `comptime for` con límite de runtime | `for` normal |
| `comptime for` con muchas iteraciones | `for` normal (el desenrollado infla binario y compilación) |
| `where (cond, "msg")` | `where cond else "msg"` (1.2) |
| `Trait where False` | `not Trait` (1.2) |
| `@explicit_destroy("msg")` | `not Deinitable else "msg"` o `Deinitable where cond else "msg"` (1.3) |
| `match` sobre parámetro | `comptime match` (1.2) |
| `comptime match` con `var`/`ref` en bindings | nombres desnudos (no permitidos en comptime) |
| `comptime match` con guards no comptime | error: guards deben ser comptime |
| `comptime match` sobre argumento runtime | `match` runtime (1.2) |
| `case W:` (nombre desnudo) cuando se quería comparar | `case == W:` (1.2/1.3) |
| `match` sin `case _` sobre `EnumLike` abierto o literales | `case _` (1.3: warning) |
| `guard` con `else` que cae | debe salir (1.3) |
| `conforms_to()` sin `comptime guard` para refinar | `comptime guard conforms_to(T, Trait) else: return` (1.3) |
| `TypeList.of` / `Tabulate` / `Splat` | `TypeList.Of` / `Tabulate` / `Splat` (1.3) |
| `reflect[T].field["x"]` | `reflect[T].Field["x"]` (1.3) |
| `ParameterList.size` | `ParameterList.length` (1.3) |
| `IsTriviallyCopyable[T]` / `IsTriviallyMovable[T]` / `IsTriviallyDeinitable[T]` | `is_trivially_copyable[T]` / `is_trivially_movable[T]` / `is_trivially_deinitable[T]` (1.3) |
| `__del__is_trivial` / `__move_ctor_is_trivial` / `__copy_ctor_is_trivial` | `__unsafe_is_trivially_deinitable` / `__unsafe_is_trivially_movable` / `__unsafe_is_trivially_copyable` (1.3) |
| `TypeList.any_satisfies()` / `all_satisfies()` | `any()` / `all()` (1.1) |
| `Optional.Some` / `.None` | `.some` / `.none` (1.3, sin alias) |
| `Int.MAX` / `UInt8.MIN` / `Float32.MAX_FINITE` | `Int.max` / `UInt8.min` / `Float32.max_finite` (1.3) |
| `AddressSpace.SHARED` / `Ordering.SEQUENTIAL` | `.shared` / `.sequential` (1.3) |
| `EnumLike` desde el prelude | `from std.builtin._enum import EnumLike` (1.3) |
| `enum` / `union` como identificadores | keywords en 1.3; método sí puede llamarse `enum`/`union` |
| `()` como tipo de tuple vacío | `Tuple[]` (1.2) |
| `if var x := ...` | declarar `var` antes (1.2) |
| `comptime` con `if` no comptime | `comptime if` (el `if` normal con condición comptime no especializa) |
| `comptime` `assert` en ámbito de módulo/struct | dentro de una función |
| `alloc[T](n)` | `alloc(Layout[T](length=n))` o `unsafe_alloc[T](n)` (1.3) |
| `Layout(count=)` / `Layout.count()` | `Layout(length=)` / `len(layout)` (1.2/1.3) |
| `ptr[i]` / `p + i` / `p.load()` / `p.store()` | `unsafe_offset(i)[]` / `unsafe_offset(i)` / `unsafe_load()` / `unsafe_store()` (1.3) |
| `p.free()` / `memmove()` / `UnsafePointer` | `dealloc(allocation^)` / `unsafe_memmove()` / `Pointer` (1.3) |
| `alloc`, `Layout`, `dealloc`, `OpaquePointer` sin import | `from std.memory import ...` (1.3) |
| `StringSlice` / `ImmStringSpan` / `ImmStringSlice` | `StringSpan` (1.3) |
| `ImmutAnyOrigin` | `ImmAnyOrigin` (1.3) |
| `UntrackedOrigin` / `ImmUntrackedOrigin` / `MutUntrackedOrigin` | `UnsafeUntrackedOrigin` / `ImmUnsafeUntrackedOrigin` / `MutUnsafeUntrackedOrigin` (1.3) |
| `OptionalPointer` / `OptionalMutPointer` / `OptionalImmPointer` | `Optional[Pointer[T, origin]]` (1.3) |
| `String.capacity()` / `reserve()` | `capacity_bytes()` / `reserve_bytes()` (1.3) |
| `String.isspace()` | `is_ascii_whitespace()` (1.2) |
| `std.hashlib` | `std.hash` (1.2) |
| `std.builtin.simd` | `std.simd` (1.2) |
| `std.gpu` | `max.gpu` (1.1; `std.gpu` es privado) |
| `has_*_gpu_accelerator()` | `default_accelerator().is_*_gpu()` o `CompilationTarget.is_*_gpu()` (1.2) |
| `Atomic[DType.int64]` | `Atomic[Int64]` (1.1) |
| `SIMD.cast()` cuando el rango importa | `try_cast()` lanza `TryCastSIMDError` (1.3) |
| `pow(base, exp)` para modular | `pow(base, exp, mod)` (1.3) |
| `**` con exponente entero asumiendo truncado a 32 bits | no trunca; `Int ** -1` aborta en runtime (1.3) |
| `divmod(x, 0.0)` esperando `(0.0, 0.0)` | `(inf, nan)`/`(-inf, nan)`/`(nan, nan)` (1.3) |
| `!=` con NaN esperando False | devuelve True; `Bool(NaN)` es True (1.3) |
| `s.find(x) == -1` / `!= -1` / `>= 0` / `if s.find(x):` | `in`, `not in`, o `if case .some(i) = s.find(x)` (1.3) |
| `s = "0" + s` | error de aliasing (1.3); variable temporal |
| `ref i = opt.value(); opt = None` | `guard case .some(x) = opt` (1.3) |
| `Span[Byte, origin_of(list)]` | `Span[Byte, _]` o `type_of(Span(list))` (1.3) |
| `String(from_utf8=)` sin `raises` | lanza `UTF8Error` (1.3) |
| `ord(text)` sin `raises` | lanza si no es un codepoint (1.3) |
| `FileHandle` como `Defaultable` ni `f.close()` sin `^` | `Optional[FileHandle]`, `f^.close()` (1.3) |
| `stdin`/`stdout`/`stderr` como `RawFileDescriptor` | `BorrowedFileDescriptor` (1.3) |
| `IOError` sin `kind()` | `e.kind()` con `match` y `case _` (enum abierto, 1.3) |
| `MaybeUninit` como `ImplicitlyCopyable` | `Copyable`, `.copy()` (1.3) |
| `Pointer(unsafe_from_address=0)` | aborta en 1.3; `Optional[Pointer]` |
| `rebind` sin justificar | elimina cada `rebind` que añadas (idiomatic-mojo §7) |
| `Index(m, n)` / `IndexList` donde una tupla basta | `(m, n)` (idiomatic-mojo §5) |
| `Int(block_idx.x)` | ya es `Int` (idiomatic-mojo §3) |
| `List[Int](1, 2, 3)` | literal `[1, 2, 3]` (idiomatic-mojo §10) |

## Reglas prácticas

1. **Usa `comptime` para constantes y alias de tipo**; reemplaza `alias` (1.1).
2. **Usa `comptime for` para desenrollar bucles pequeños** con límites estáticos; `comptime if` elimina la rama no activa.
3. **Parameteriza structs para buffers de tamaño fijo** (`Array[T, N]`, no `InlineArray`); califica con `Self.` dentro del struct.
4. **`comptime match` (1.2)** sobre parámetros para dispatch de tipo y `DType`/tags; `case _` con `comptime assert` para fallar en build time si aparece un valor nuevo.
5. **`comptime guard` (1.3)** para early exit en comptime con refinamiento de conformidades: `comptime guard conforms_to(T, Deinitable) else: return`.
6. **`where <cond> else "<msg>"`** (1.2) para requisitos del llamador; **`comptime assert`** dentro de la función para invariantes internas (no en ámbito de módulo/struct).
7. **`not Trait else "<msg>"`** (1.2) para exclusiones con motivo; **`Deinitable where cond else "<msg>"`** (1.3) para mensajes de tipos lineales (sustituye a `@explicit_destroy`).
8. **`enum`/`union` (1.3)** como tipos de primera clase; keywords; `case .NAME` / `case == Type` en `comptime match`.
9. **`EnumLike` (1.3)** fuera del prelude: `from std.builtin._enum import EnumLike`; solo para enums abiertos (respaldo con valores sin nombre).
10. **`Tuple` (1.3)**: sin `Movable` requerido; `Tuple(init_with=)` para construir in place; trivial si los elementos lo son; `Tuple.first_of[T]()` (1.2).
11. **`VariadicPack` (1.3)**: `Writable` si los elementos; `consume_elements()` con handler runtime; no desempaquetar dos veces en `mut pack`.
12. **Auto-parameterización (1.3)**: `_` anidado en tipos; defaults dependientes de parámetros (`NestedDeps[_]`); herencia de restricciones de struct.
13. **Tipos condicionales `A if c else B`** (1.2) refinados por `comptime if`/`comptime assert`/`comptime guard` (1.3).
14. **`@fieldwise_init`** para datos; **`@fieldwise_init("implicit")`** solo con un campo; **`@implicit`** manual con un solo argumento; **`Defaultable`** (1.2) sintetiza `__init__` si todos los campos lo son.
15. **`@inline(value)` (1.1)** con `InlineLevel`; dos `@inline` que discrepan son error.
16. **`reflect[T]` (1.3)**: `Field["x"]` (no `.field`); `TypeList.Of` (no `.of`); `ParameterList.length` (no `.size`); `is_trivially_copyable[T]` (no `IsTriviallyCopyable[T]`); `TypeList.any()`/`all()` (1.1).
17. **`conforms_to()` (1.3)** correcto para closures; guarda con `comptime guard conforms_to(T, Trait) else: ...` para refinar.
18. **`abi(.c)` / `abi("C")`** (1.3) y `external_call()` en comptime con `--interpreter-libs` (hasta 6 args puntero/64-bit, retorno 64-bit o nada).
19. **`get_function_name()` (1.3)** devuelve el nombre original a través de tipos de función variádica `thin`; `__functions_in_module()` fix (1.3).
20. **`@deprecated(use=...)` (1.3)** para miembros `comptime` que nombran un miembro hermano; usos reciben fix-it.
21. **Legacy closures eliminadas (1.3)**: lista de captura `{imm}`/`{var x}`/`{mut x}` y closure como valor; función pasada como parámetro comptime debe ser `thin`.
22. **`enum`/`union` no son identificadores** (1.3); método sí puede llamarse `enum`/`union`.
23. **No uses `Optional.Some`/`.None`** (1.3, sin alias): `.some`/`.none`.
24. **`s.find(x)` → `Optional[Int]`** (1.3): `== -1`, `!= -1`, `>= 0`, `if s.find(x):` son errores idiomáticos; `in`, `not in`, `if case .some(i) = ...`.
25. **`ord(text)` y `String(from_utf8=)` lanzan** (1.3): `raises` obligatorio.
26. **`FileHandle`** (1.3): no `Defaultable`; `close()` consume (`f^.close()`); `Optional[FileHandle]` mismo tamaño.
27. **`IOError`/`IOErrorKind`** (1.3): `e.kind()`; `IOErrorKind` es enum abierto (`case _`); múltiples `except` tipados + `except as e`.
28. **`ConvertibleToPython`** (1.3): constructor único; `ConversionToPythonErrorType` si la conversión lanza.
29. **`guard`** (1.3) con `else` que no cae; `guard case .some(x) = opt` para bindear y salir; `comptime guard` para comptime.
30. **`match` sin `case _`** sobre `EnumLike` abierto o literales emite warning (1.3); un `case _` trailing sobre match cubierto avisa inalcanzable.
31. **`or_else` evalúa eager**: si el default es costoso o lanza, usa branch.
32. **`parallelize` (ver `mojo-parallelize`)**: closures con captura `{...}`; sin `raises`; `parallelize_over_rows` con tupla `(4, 2)`.
33. **`@explicit_destroy`** (deprecado 1.3): `not Deinitable else "msg"` o `Deinitable where cond else "msg"`.
34. **`__del__is_trivial` etc.** → `__unsafe_is_trivially_*` (1.3); para leer, `is_trivially_*[T]`.
35. **`is_trivially_copyable[T]`** (1.3) en vez de `IsTriviallyCopyable[T]`; `is_trivially_movable[T]`, `is_trivially_deinitable[T]`.
36. **`Atomic[Int64]`** (no `Atomic[DType.int64]`) (1.1).
37. **`SIMD.cast()` wrap; `try_cast()` lanza** (1.3); `pow(base, exp, mod)` disponible; `**` con exponente entero no trunca; `Int ** -1` aborta; `divmod(x, 0.0)` → `(inf, nan)`; `!=` con NaN → True.
38. **`String.capacity()`/`reserve()` → `capacity_bytes()`/`reserve_bytes()`** (1.3); `String.isspace()` → `is_ascii_whitespace()` (1.2); `std.hashlib` → `std.hash` (1.2); `std.builtin.simd` → `std.simd` (1.2); `std.gpu` → `max.gpu` (1.1).
39. **`has_*_gpu_accelerator()` → `default_accelerator().is_*_gpu()`** (1.3, `max.gpu.host`) o `CompilationTarget.is_*_gpu()` (1.2).
40. **`Int.MAX`/`UInt8.MIN`/`Float32.MAX_FINITE` → `.max`/`.min`/`.max_finite`** (1.3); `AddressSpace.SHARED` → `.shared`; `Ordering.SEQUENTIAL` → `.sequential`.
41. **`ptr[i]`/`p + i`/`p.load()`/`p.store()`/`p.free()`/`memmove()`/`UnsafePointer`/`alloc[T](n)`** eliminados en 1.3: `unsafe_offset`, `unsafe_load`/`unsafe_store`, `dealloc(allocation^)`, `unsafe_memmove()`, `Pointer`, `alloc(Layout[T](length=n))` o `List`.
42. **`Layout.count` → `length`** (1.3); `alloc`, `Layout`, `dealloc`, `OpaquePointer` fuera del prelude: `from std.memory import ...`.
43. **`MaybeUninit` es `Copyable` (no `ImplicitlyCopyable`)** (1.3): `.copy()` explícito; `Pointer(unsafe_from_address=0)` aborta → `Optional[Pointer]`.
44. **`Span[Byte, origin_of(list)]`** → `Span[Byte, _]` o `type_of(Span(list))` (interior origins, 1.3); no retengas referencias a elementos tras mutación.
45. **`s = "0" + s`** error de aliasing (1.3); `ref i = opt.value(); opt = None; use(i)` error → `guard case .some(x) = opt`.
46. **`Tuple.element_types` / `VariadicPack.element_types` → `Ts`** (1.1); `Pointer.type` → `Pointer.T` (1.1).
47. **`List.steal_data()` / `OwnedPointer.steal_data()` → `unsafe_take_allocation()`** (1.3); `OwnedPointer.take()` → `into_inner()`; `Variant.take()` → `unwrap()`.
48. **`async`/`await` warning** (1.2): `__async`/`__await` (inestables); no los uses en APIs públicas.
```
