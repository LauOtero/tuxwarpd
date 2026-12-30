---
name: mojo-concurrency-patterns
description: "Metaprogramación en Mojo 1.3.0 con comptime, parámetros, where ... else, not Trait, comptime match, comptime guard, reflect, tipos condicionales, variadic packs, auto-parameterización y conversiones implícitas. Úsala al escribir, revisar o migrar código Mojo genérico o de tiempo de compilación."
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

Parámetros (`[]`) son de compilación; argumentos (`()`), de ejecución. `alias`, `fn`, `let` y `@parameter if/for` están **eliminados** (1.1): usa `comptime`, `def`, `var`, `comptime if/for`.

## Dónde puede ir `comptime`

| Construcción | Ámbito de módulo | Dentro de función |
|---|---|---|
| `comptime N = 1024` | sí | sí |
| `comptime MyType = Int` | sí | sí |
| `comptime if` / `comptime for` / `comptime assert` / `comptime guard` / `comptime match` | **no compila** | sí |

```mojo
comptime N = 1024
comptime MyType = Int  # alias de tipo

def main():
    comptime if N > 512:
        print("grande")

    comptime for i in range(3):  # desenrolla; el límite debe ser de compilación
        print(i)

    comptime for i in reversed(range(3)):  # 1.3
        print(i)
```

Lo que puede lanzar errores (`raises`), la E/S y las llamadas FFI no se ejecutan en compilación. **Excepción 1.3**: `external_call()` en comptime contra una shared library prebuilt cargada con `--interpreter-libs=<ruta>` (hasta 6 args puntero/64-bit, retorno 64-bit o nada; cache por nombre+contenido).

```mojo
# 1.3: --interpreter-libs=path/to/libcompute.so
comptime result = external_call["compute", Int64](Int64(3), Int64(4))
```

## Funciones y structs parametrizados

```mojo
def repeat[count: Int](msg: String):
    comptime for _ in range(count):
        print(msg)

struct FixedBuffer[size: Int]:
    var data: Array[UInt8, Self.size]  # `Self.size`, no `size`

    def __init__(out self):
        self.data = Array[UInt8, Self.size](fill=0)

@fieldwise_init
struct MyList[T: Copyable & Deinitable]:  # `T: AnyType` no sirve para List[T]
    var items: List[Self.T]

def main():
    repeat[3]("Hola")
    var buf = FixedBuffer[4]()
    var list = MyList[Int]([1, 2])
    print(len(buf.data), len(list.items))  # 4 2
```

`InlineArray` se eliminó en 1.1: usa `Array` (no requiere import). `fn` → `def`, `alias` → `comptime`, `@parameter if/for` → `comptime if/for`.

`@inline(value)` (1.1) selecciona el nivel de inline desde un `InlineLevel`: `.always`, `.nodebug`, `.never`, `.automatic`. El valor puede depender de un parámetro:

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

## Restricciones: `where ... else`, `not Trait`, `comptime assert`

`where` exige la condición en la firma y el llamador debe poder demostrarla. `comptime assert` la comprueba al instanciar. En 1.2/1.3 la forma preferida de `where` lleva `else "<msg>"`:

```mojo
# 1.2+: preferido
def doble[N: Int]() -> Int where N > 0 else "N debe ser positivo":
    return N * 2

# Forma antigua (deprecada)
def doble_old[N: Int]() -> Int where (N > 0, "N debe ser positivo"):
    return N * 2

def triple[N: Int]() -> Int:
    comptime assert N > 0, "N debe ser positivo"
    return doble[N]()  # el assert sirve como prueba para `where`

def main():
    print(doble[4](), triple[2]())  # 8 4
```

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

`@deprecated(use=...)` (1.3): un miembro `comptime` de un struct/trait/extension puede nombrar un miembro hermano; usos del deprecado reciben fix-it que lo renombra. Un `@deprecated` que satisface un requisito de trait no emite warning en la lista de conformidad; solo al llamar directamente (1.3).

## Despacho por tipo: `comptime match`, `comptime if`, `comptime guard`

`comptime match` es nuevo en 1.2. `comptime if` no cambia el tipo estático de `x`; `comptime match` sobre un parámetro despacha en tiempo de compilación y vincula nombres como parámetros (no `var`/`ref`). El sujeto y los guards deben ser evaluables en comptime (`comptime match` sobre un argumento runtime es error: usa `match` runtime).

```mojo
def clasifica[T: AnyType]() -> String:
    comptime match T:
        case == Int:
            return "entero"
        case == String:
            return "cadena"
        case _:
            return "otro"

def es_f32[T: AnyType](x: T) -> Bool:
    comptime if type_of(x) == Float32:
        return True
    else:
        return False

def main():
    print(clasifica[Int](), clasifica[String](), es_f32(Float32(1)))  # entero cadena True
```

`comptime match` sobre `DType` o tag de enum (1.2/1.3): brazos `.NAME` para `DType`, brazos `== value` para tag `Int`; un `case _:` con `comptime assert` falla en build time si aparece un valor nuevo:

```mojo
comptime match dtype:
    case .float32 | .float64:
        ...
    case .float16 | .bfloat16:
        ...
    case _:
        comptime assert False, t"unsupported dtype {dtype}"
```

`enum` y `union` (1.3) son palabras clave y tipos de primera clase para pattern matching. En `comptime match`, compara con `== Type` (identidad de tipo en Mojo, no `is`):

```mojo
enum Level(Writable):
    case low
    case high

union Shape(Copyable):
    case empty()
    case rect(Int, Int)

comptime match Shape:          # union como sujeto comptime
    case == Shape: ...
    case _: ...

comptime match T:
    case == Level: ...
    case == Shape: ...
    case _: ...
```

Un `match` sin `case _` sobre literales o un `EnumLike` abierto emite warning (1.3). Un `enum` cerrado exhaustivo no lo necesita.

`comptime guard` (1.3): salida temprana en comptime, con refinamiento de tipos y conformidades:

```mojo
def f[T: AnyType]():
    comptime guard conforms_to(T, Deinitable) else:
        return
    # T es Deinitable aquí; se deinit tras su último uso
```

`conforms_to()` (1.3): devuelve el resultado correcto para tipos de closure (fix #7473). Un lookup de witness guardado por `conforms_to()` ya no falla para tipos que no conforman.

## Tipos condicionales (1.2/1.3)

Un tipo condicional `A if c else B` (1.2) se refina al brazo seleccionado dentro de un `comptime if c:` y su `else`, y tras un `comptime assert c`. En 1.3, también tras un `comptime guard` booleano:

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

Un valor del brazo seleccionado convierte al tipo condicional, así que puedes devolverlo o pasarlo sin rebind.

## Variadic packs (1.3)

Un pack variádico (`*args: *Ts`) puede mezclar argumentos y packs desempaquetados; el callee recibe un solo pack con todos los elementos en orden. Desempacar el mismo pack dos veces en un argumento `mut pack` (`update(*args, *args)`) es error de aliasing.

```mojo
def show[*Ts: Writable](*args: *Ts): ...

def wrap[*Ts: Writable](*args: *Ts):
    show("[", *args, "]")
    show(*args, *args)   # error de aliasing
```

`VariadicPack` conforma a `Writable` si todos sus elementos lo hacen (1.3), así que `print(pack)`, `String(pack)`, `repr(pack)` funcionan. `VariadicPack.consume_elements()` toma el handler como closure runtime (1.2), igual que `Tuple.consume_elements()` y `Tuple.deinit_with()`.

`Tuple` (1.3): los elementos ya no necesitan `Movable`; un `Tuple` es `Movable` solo si todos sus elementos lo son. `Tuple(init_with=)` construye cada elemento in place desde un closure parametrizado en el índice:

```mojo
comptime T = Tuple[Pinned, Pinned]  # Pinned no es Movable
var t = T(init_with=lambda [i: Int]() -> T.Ts[i]: Pinned(i * 10))
```

Un `Tuple` cuyos elementos son trivialmente copiables/movibles/destructibles es trivial también (1.3). `Tuple.first_of[T]()` (1.2) devuelve referencia al primer elemento de tipo `T`; el lookup se resuelve en compilación.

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

`Param[_]` (nested): en un tipo de función o struct, los parámetros auto-parameterizados se escriben `Param[_]`; al declarar un tipo que escribas debe coincidir exactamente con el esperado (sin conversiones).

## Reflexión: `reflect[T]`

Sin import. La API está incompleta y puede cambiar. **1.3: `reflect[T].field["x"]` → `reflect[T].Field["x"]`**; `TypeList.of` → `TypeList.Of`, `Tabulate`, `Splat`; `ParameterList.size` → `ParameterList.length`; `IsTriviallyCopyable[T]` → `is_trivially_copyable[T]` (y `is_trivially_movable`, `is_trivially_deinitable`).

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

También: `field_types()`, `field_ref[i](valor)`, `field_offset[index=i]()`, `name()`. En 1.3 el acceso por nombre es `reflect[T].Field["host"]` (antes `.field`). `TypeList.Of[...]` y `ParameterList.Of[...]` construyen listas de tipos/valores (antes `.of`). `ParameterList.length` (antes `.size`).

`is_trivially_copyable[T]`, `is_trivially_movable[T]`, `is_trivially_deinitable[T]` son predicados comptime (sin paréntesis); sustituyen a `IsTriviallyCopyable[T]` y a las funciones `is_trivially_copyable[T]()` de 1.1.

`__functions_in_module()` (1.3): fix del crash que podía aparecer o desaparecer tras editar un fichero de test; usado por `TestSuite.discover_tests()`.

`get_function_name()` (1.3): devuelve el nombre original de la función cuando se pasa a través de un parámetro de tipo de función variádica `def(*args: *Ts) thin` (antes devolvía un nombre de thunk generado).

`abi()` (1.3): el efecto `abi()` toma un `CallingConvention`; `abi(.c)` y `abi("C")` funcionan (conversión implícita desde `"C"`, `"c"`, `"Mojo"`, `"mojo"`). El operando debe plegar a un valor concreto; no puede depender de un parámetro.

`external_call()` en comptime (1.3): ver arriba `--interpreter-libs`.

## Inicializadores e implícitos

`@fieldwise_init` genera un inicializador; **no es reflexión**. `@fieldwise_init("implicit")` genera además un inicializador implícito, pero solo si el struct tiene exactamente un campo de instancia.

```mojo
@fieldwise_init("implicit")  # exactamente un campo
struct UserId:
    var value: Int

@fieldwise_init
struct Meters:
    var value: Float64

    @implicit  # un solo argumento
    def __init__(out self, cm: Int):
        self.value = Float64(cm) / 100.0

def greet(id: UserId):
    print("Hola", id.value)

def show(m: Meters):
    print(m.value)

def main():
    greet(42)          # Hola 42
    show(250)          # 2.5
    show(Meters(1.5))  # 1.5
```

`Defaultable` (1.2): un struct conforma a `Defaultable` sin definir `__init__` si todos sus campos conforman a `Defaultable`; el inicializador por defecto se sintetiza por reflexión.

## Anti-patrones

| No | Sí |
|----|----|
| `alias` | `comptime` (1.1) |
| `fn` | `def` (1.1) |
| `let` | `var` (1.0) |
| `read` (convención) | `imm` (1.0) |
| `@parameter if` / `@parameter for` | `comptime if` / `comptime for` (1.1) |
| `InlineArray` | `Array` (1.1) |
| `comptime if` a nivel de módulo | Dentro de una función |
| `comptime for` con límite de ejecución | `for` normal |
| `comptime for` con muchas iteraciones | `for` normal (el desenrollado infla binario y compilación) |
| `@parameter`, `@__parameter`, `@__copy_capture`, `@__move_capture`, efecto `capturing` | lista de captura `{imm}`/`{var x}`/`{mut x}` y closure como valor (1.3) |
| `where (cond, "msg")` | `where cond else "msg"` (1.2) |
| `Trait where False` | `not Trait` (1.2) |
| `not Trait` sin motivo cuando el error importa | `not Trait else "msg"` (1.2) |
| `@explicit_destroy("msg")` | `not Deinitable else "msg"` o `Deinitable where cond else "msg"` (1.3) |
| `__del__is_trivial` / `__move_ctor_is_trivial` / `__copy_ctor_is_trivial` | `__unsafe_is_trivially_deinitable` / `__unsafe_is_trivially_movable` / `__unsafe_is_trivially_copyable` (1.3) |
| `IsTriviallyCopyable[T]` / `IsTriviallyMovable[T]` / `IsTriviallyDeinitable[T]` | `is_trivially_copyable[T]` / `is_trivially_movable[T]` / `is_trivially_deinitable[T]` (1.3) |
| `TypeList.of` / `Tabulate` / `Splat` | `TypeList.Of` / `Tabulate` / `Splat` (1.3) |
| `reflect[T].field["x"]` | `reflect[T].Field["x"]` (1.3) |
| `ParameterList.size` | `ParameterList.length` (1.3) |
| `TypeList.any_satisfies()` / `all_satisfies()` | `any()` / `all()` (1.1) |
| `Optional.Some` / `.None` | `.some` / `.none` (1.3, sin alias) |
| `Int.MAX` / `UInt8.MIN` / `Float32.MAX_FINITE` | `Int.max` / `UInt8.min` / `Float32.max_finite` (1.3) |
| `AddressSpace.SHARED` / `Ordering.SEQUENTIAL` | `.shared` / `.sequential` (1.3) |
| `EnumLike` desde el prelude | `from std.builtin._enum import EnumLike` (1.3) |
| `enum` / `union` como identificadores | keywords en 1.3; método sí puede llamarse `enum`/`union` |
| `()` como tipo de tuple vacío | `Tuple[]` (1.2) |
| `if var x := ...` | declarar `var` antes (1.2) |
| `comptime match` sobre argumento runtime | `match` runtime (1.2) |
| `case W:` (nombre desnudo) cuando se quería comparar | `case == W:` (1.2/1.3) |
| `match` sin `case _` sobre `EnumLike` abierto o literales | `case _` (1.3: warning) |
| `guard` con `else` que cae | debe salir: `return`/`raise`/`break`/`continue` (1.3) |
| `StringSlice` / `ImmStringSpan` / `ImmStringSlice` | `StringSpan` (1.3) |
| `String.isspace()` | `is_ascii_whitespace()` (1.2) |
| `String.capacity()` / `reserve()` | `capacity_bytes()` / `reserve_bytes()` (1.3) |
| `s.find(x) == -1`, `!= -1`, `>= 0`, `if s.find(x):` | `in`, `not in`, o `if case .some(i) = s.find(x)` (1.3) |
| `ord(text)` sin `raises` | `ord` lanza si no es un codepoint (1.3) |
| `String(from_utf8=)` sin `raises` | lanza `UTF8Error` (1.3) |
| `hash(ptr, len)` | `hash_bytes(ImmSpan[Byte])` (1.2/1.3) |
| `std.hashlib` | `std.hash` (1.2) |
| `std.builtin.simd` | `std.simd` (1.2) |
| `std.gpu` | `max.gpu` (1.1; `std.gpu` privado) |
| `has_*_gpu_accelerator()` | `default_accelerator().is_*_gpu()` o `CompilationTarget.is_*_gpu()` (1.2) |
| `UnsafePointer` | `Pointer` (1.3) |
| `MutUnsafePointer` / `ImmUnsafePointer` | `MutPointer` / `ImmPointer` (1.1) |
| `OptionalPointer` / `OptionalMutPointer` / `OptionalImmPointer` | `Optional[Pointer[T, origin]]` (1.3) |
| `CStringSlice` / `as_c_string_slice()` | `CStringSpan` / `as_c_string_span()` (1.1) |
| `alloc[T](n)` | `alloc(Layout[T](length=n))` o `unsafe_alloc[T](n)` (1.3) |
| `Layout(count=)` / `Layout.count()` | `Layout(length=)` / `len(layout)` (1.2/1.3) |
| `p[i]` / `p + i` / `p += i` | `p.unsafe_offset(i)[]` / `p.unsafe_offset(i)` (1.3) |
| `p.load()` / `p.store(v)` | `p.unsafe_load()` / `p.unsafe_store(v)` (1.3) |
| `p.init_pointee_move(v)` / `p.init_pointee_copy(v)` | `p.unsafe_write(v)` / `p.unsafe_write(copy=v)` (1.3) |
| `p.free()` | `dealloc(allocation^)` (1.3) |
| `memmove()` | `unsafe_memmove()` (1.3) |
| `memcpy()` / `memset()` / `memset_zero()` / `uninit_move_n()` / `uninit_copy_n()` / `destroy_n()` | `unsafe_*` (1.1) |
| `UnsafeMaybeUninit` | `MaybeUninit` (1.2); en 1.3 es `Copyable`, no `ImplicitlyCopyable` |
| `Pointer(unsafe_from_address=0)` | aborta en CPU en 1.3; `Optional[Pointer]` para nullable |
| `Layout`, `alloc`, `dealloc`, `OpaquePointer` sin import | `from std.memory import ...` (1.3) |
| `String.capacity()` / `reserve()` | `capacity_bytes()` / `reserve_bytes()` (1.3) |
| `ImmutAnyOrigin` | `ImmAnyOrigin` (1.3) |
| `UntrackedOrigin` / `ImmUntrackedOrigin` / `MutUntrackedOrigin` | `UnsafeUntrackedOrigin` / `ImmUnsafeUntrackedOrigin` / `MutUnsafeUntrackedOrigin` (1.3; los antiguos siguen) |
| `String.set_byte_length()` / `as_string_slice()` | eliminados (1.1) |
| `ConditionalType` | `T if cond else U` (1.1) |
| `trait_downcast()` | `conforms_to` + `where`/`comptime assert` (1.1) |
| `async` / `await` | `__async` / `__await` (1.2; inestables) |
| `Atomic[DType.int64]` | `Atomic[Int64]` (1.1) |
| `s = "0" + s` | error de aliasing en 1.3; variable temporal |
| `ref i = opt.value(); opt = None` | `guard case .some(x) = opt` (1.3) |
| `Span[Byte, origin_of(list)]` | `Span[Byte, _]` o `type_of(Span(list))` (1.3) |
| `rebind` sin justificar | elimina cada `rebind` que añadas (idiomatic-mojo §7) |
| `Index(m, n)` / `IndexList` donde una tupla basta | `(m, n)` (idiomatic-mojo §5) |
| `Int(block_idx.x)` | ya es `Int` (idiomatic-mojo §3) |
| `List[Int](1, 2, 3)` | literal `[1, 2, 3]` (idiomatic-mojo §10) |
| `ComptimeInt` como `Scalar` runtime | mantener dimensión comptime estática (idiomatic-mojo §6) |
| `param[_]` con `[]` vacío para bindear defaults | `Param[_]` y dejar que el compilador refine |
| `get_function_name()` sobre función no variádica | funciona igual; solo variádica requiere thin (1.3) |
| `TypeList.of` en `comptime` | `TypeList.Of` (1.3) |
| `ParameterList.size` | `ParameterList.length` (1.3) |
| `IsTriviallyCopyable` / `IsTriviallyMovable` / `IsTriviallyDeinitable` | `is_trivially_copyable[T]` / `is_trivially_movable[T]` / `is_trivially_deinitable[T]` (1.3) |
| `EnumLike` en el prelude | `from std.builtin._enum import EnumLike` (1.3) |
| `@explicit_destroy("msg")` | `not Deinitable else "msg"` o `Deinitable where cond else "msg"` (1.3) |
| `where (cond, "msg")` | `where cond else "msg"` (1.2) |
| `Trait where False` | `not Trait` (1.2) |
| `match` sobre parámetro | `comptime match` (1.2) |
| `if x == ...` en cadena sobre un tipo/parámetro | `comptime match` (1.2) |
| `guard` con `else` que cae | debe salir (1.3) |
| `comptime match` sin `case _` sobre `EnumLike` abierto | warning (1.3) |
| `comptime` con `if` no comptime | `comptime if` (el `if` normal con condición comptime no especializa) |
| `comptime` `match` con guards no comptime | error: guards deben ser comptime |
| `comptime match` bindea con `var`/`ref` | no permitido; usa nombre desnudo |
| `comptime` `for` con rango runtime | error: límite debe ser comptime |
| `comptime` `assert` en ámbito de módulo/struct | dentro de una función |

## Reglas prácticas

1. **`comptime` para todo lo que se conoce en compilación**: constantes, alias de tipo, `comptime if/for/assert/guard/match`.
2. **`comptime match` sobre parámetros**: dispatch de tipo y de `DType`/tag de enum en compilación; `match` runtime sobre argumentos runtime.
3. **`where <cond> else "<msg>"`** (1.2+) para requisitos del llamador; **`comptime assert`** dentro de la función para invariantes internas.
4. **`not Trait else "<msg>"`** (1.2) para exclusiones con motivo; **`Deinitable where cond else "<msg>"`** (1.3) para mensajes de tipos lineales.
5. **Refina tipos condicionales** (`A if c else B`) con `comptime if`, `comptime assert` y `comptime guard` (1.3).
6. **`comptime guard`** para early exit en comptime con refinamiento de conformidades (1.3): `comptime guard conforms_to(T, Deinitable) else: return`.
7. **`Tuple`** (1.3): sin `Movable` requerido; `Tuple(init_with=)` para construir in place; trivial si los elementos lo son; `Tuple.first_of[T]()` (1.2).
8. **`VariadicPack`** (1.3): `Writable` si los elementos; `consume_elements()` con handler runtime; no desempaquetar dos veces en `mut pack`.
9. **Auto-parameterización** (1.3): `_` anidado en tipos; defaults dependientes de parámetros (`NestedDeps[_]`).
10. **`reflect[T]`** (1.3): `reflect[T].Field["x"]` (no `.field`); `TypeList.Of` (no `.of`); `ParameterList.length` (no `.size`).
11. **`is_trivially_copyable[T]`** (1.3) en vez de `IsTriviallyCopyable[T]`; `is_trivially_movable[T]`, `is_trivially_deinitable[T]`.
12. **`@inline(value)`** (1.1) con `InlineLevel`; dos `@inline` que discrepan son error.
13. **`@fieldwise_init`** para datos; **`@fieldwise_init("implicit")`** solo con un campo; **`Defaultable`** (1.2) sintetiza `__init__` si todos los campos lo son.
14. **`conforms_to()`** (1.3) correcto para closures; guarda con `comptime guard conforms_to(T, Trait) else: ...` para refinar.
15. **`abi(.c)` / `abi("C")`** (1.3) y `external_call()` en comptime con `--interpreter-libs` (hasta 6 args puntero/64-bit, retorno 64-bit o nada).
16. **`get_function_name()`** (1.3) devuelve el nombre original a través de tipos de función variádica `thin`.
17. **`enum`/`union`** (1.3): keywords; `comptime match` con `== Type` para type switch; `case .NAME` para `DType`/tags.
18. **`Optional.some`/`.none`** (1.3): sin alias; `if case .some(x) = opt` en vez de `.value()`.
19. **No uses `String`, `List[T]` en APIs de solo lectura**: `StringSpan`, `ImmSpan`; interior origins (1.3) invalidan referencias tras mutación.
20. **`s.find(x)` → `Optional[Int]`** (1.3): `== -1`, `!= -1`, `>= 0`, `if s.find(x):` son errores idiomáticos; `in`, `not in`, `if case .some(i) = ...`.
21. **`ord(text)` y `String(from_utf8=)` lanzan** (1.3): `raises` obligatorio.
22. **`FileHandle`** (1.3): no `Defaultable`; `close()` consume (`f^.close()`); `Optional[FileHandle]` mismo tamaño.
23. **`IOError`/`IOErrorKind`** (1.3): `e.kind()`; `IOErrorKind` es enum abierto (`case _`); múltiples `except` tipados + `except as e`.
24. **`ConvertibleToPython`** (1.3): constructor único; `ConversionToPythonErrorType` si la conversión lanza.
25. **`SIMD.cast()` wrap; `try_cast()` lanza** (1.3); `pow(base, exp, mod)` disponible; `**` con exponente entero no trunca; `Int ** -1` aborta; `divmod(x, 0.0)` → `(inf, nan)`; `!=` con NaN → True.
26. **`guard`** (1.3) con `else` que no cae; `guard case .some(x) = opt` para bindear y salir; `comptime guard` para comptime.
27. **`match` sin `case _`** sobre `EnumLike` abierto o literales emite warning (1.3); un `case _` trailing sobre match cubierto avisa inalcanzable.
28. **`or_else` evalúa eager**: si el default es costoso o lanza, usa branch.
29. **`parallelize`** (ver `mojo-parallelize`): closures con captura `{...}`; sin `raises`; `parallelize_over_rows` con tupla `(4, 2)`.
30. **`@explicit_destroy`** (deprecado 1.3): `not Deinitable else "msg"` o `Deinitable where cond else "msg"`.
```
