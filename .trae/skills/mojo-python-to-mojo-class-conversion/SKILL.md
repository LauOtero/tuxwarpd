---
name: mojo-python-to-mojo-class-conversion
description: Convierte clases Python a structs, traits, enum y union de Mojo 1.3.0. Ejecuta un pipeline de 7 fases con análisis de herencia, mapeo a traits/enums/unions, conversión de métodos especiales, validación idiomática y corrección de la salida de py2mojo (que apunta a Mojo 1.0). Cubre los cambios de 1.3 (enum/union como keywords, EnumLike fuera del prelude, Optional.some/.none, find() → Optional[Int], ord()/String(from_utf8=) lanzan, FileHandle con ownership, IOError/IOErrorKind, interior origins, guard, ConvertibleToPython unificado). Úsalo al migrar clases Python a Mojo, al portar jerarquías de herencia, o al envolver objetos Python para consumo desde Mojo.
metadata:
  author: Tuxedo Team
---

# Conversión de clases Python a Mojo 1.3.0

> **⚠️ ADVERTENCIA SOBRE `py2mojo`**
>
> `py2mojo` es una herramienta **de terceros, no oficial**, cuya última actualización data de 2024 y apunta a **Mojo 1.0**. Su salida contiene sintaxis que Mojo 1.3.0 **rechaza** (`fn`, `alias`, `@value`, `Stringable`, `let`, `inout`, `owned`, `__copyinit__`, `__moveinit__`, `@register_passable`, `DynamicVector`, `InlinedFixedVector`, `Tensor`, `UnsafePointer`) y **no conoce** las novedades de 1.1-1.3 (`enum`, `union`, `guard`, `match`, `.some`/`.none`, `StringSpan`, `Optional[Int]` de `find()`, `IOError`/`IOErrorKind`, `FileHandle` ownership, interior origins).
>
> Úsalo **solo como borrador inicial** y trata su salida como código no válido hasta que pase el pipeline de corrección de esta skill y la revisión de `mojo-syntax`. No lo ejecutes sobre código de producción sin revisar el diff.

## Cuándo usar esta skill

- Al migrar una clase Python a un `struct` (o `enum`/`union`) de Mojo 1.3.
- Al portar una jerarquía de herencia Python a traits, composición, `enum` o `union`.
- Al envolver un objeto Python opaco en un `struct` de Mojo que lo expone de forma tipada.
- Al convertir una dataclass, un `NamedTuple`, un `Enum` o una clase con `__slots__` a Mojo.
- Al migrar código que usa `Optional[T]`, `Union[A, B]` o `find()` en Python a su equivalente Mojo 1.3.

**No la uses** para convertir funciones sueltas (usa `mojo-python-interop`), ni para migrar módulos completos (divide el trabajo por clase).

## Pipeline de 7 fases

### Fase 0 — Preprocesamiento con `py2mojo` (solo borrador)

Ejecuta `py2mojo` para obtener un borrador, pero **no confíes en su salida**:

```bash
pip install py2mojo
py2mojo mi_clase.py --convert-class-to-struct --extension mojo
```

Abre el `.mojo` generado y aplícale inmediatamente la tabla de correcciones de abajo. Si `py2mojo` falla o produce código irreconocible, salta directamente a la Fase 1 y escribe el struct a mano; el tiempo perdido depurando la salida de `py2mojo` suele ser mayor que escribirlo desde cero.

#### Correcciones obligatorias sobre la salida de `py2mojo` (Mojo 1.0 → 1.3.0)

**Sintaxis base (1.0 → 1.1):**

| Si `py2mojo` genera… | Cámbialo por… |
|----------------------|---------------|
| `fn nombre(...)` | `def nombre(...)` |
| `alias X = ...` | `comptime X = ...` |
| `@value` | `@fieldwise_init` + conformidad explícita de traits |
| `Stringable` / `__str__` | `Writable` / `write_to` |
| `let x = ...` | `var x = ...` |
| `borrowed` | `imm` (implícito; rara vez se escribe) |
| `inout` | `mut` |
| `owned` | `var` (como convención de argumento) |
| `inout self` en `__init__` | `out self` |
| `__copyinit__(inout self, existing: Self)` | `__init__(out self, *, copy: Self)` |
| `__moveinit__(inout self, owned existing: Self)` | `__init__(out self, *, deinit move: Self)` |
| `@register_passable("trivial")` | trait `TrivialRegisterPassable` |
| `@register_passable` | trait `RegisterPassable` |
| `DynamicVector[T]` | `List[T]` |
| `InlinedFixedVector[T, N]` | `Array[T, N]` |
| `Tensor[T]` | `List`, `SIMD` o `Pointer` (según el uso) |
| `UnsafePointer[T]` | `Pointer[T]` (1.3) |
| `from collections import ...` | `from std.collections import ...` |
| `from memory import ...` | `from std.memory import ...` |
| `from os import ...` | `from std.os import ...` |
| `from sys import ...` | `from std.sys import ...` |
| `from python import ...` | `from std.python import ...` |
| `StringSlice` | `StringSpan` (1.1/1.3) |
| `MutStringSpan` / `MutStringSlice` | `StringSpan` (eliminados en 1.2) |

**Sintaxis 1.2:**

| Si `py2mojo` genera… | Cámbialo por… |
|----------------------|---------------|
| `has_nvidia_gpu_accelerator()` / `has_amd_gpu_accelerator()` / `has_apple_gpu_accelerator()` | `default_accelerator().is_*_gpu()` (1.3, `max.gpu.host`) o `CompilationTarget.is_*_gpu()` (1.2) |
| `std.gpu` | `max.gpu` (privado desde 1.1) |
| `std.hashlib` | `std.hash` |
| `std.builtin.simd` | `std.simd` |
| `hash(ptr, len)` | `hash_bytes(ImmSpan[Byte])` |
| `is_big_endian()` / `is_little_endian()` | `Endian.native()` comparado con `.big`/`.little` |
| `SIMD.from_bytes(big_endian=True)` | `SIMD.from_bytes[endian=.big]` |
| `String.isspace()` | `is_ascii_whitespace()` |
| `UnsafeMaybeUninit` | `MaybeUninit` |
| `()` como tipo de tuple vacío | `Tuple[]` |
| `if var x := ...` | Declarar `var x` antes, luego `if x := ...` |
| `where (cond, "msg")` | `where cond else "msg"` |
| `Trait where False` | `not Trait` |
| `async` / `await` | `__async` / `__await` (inestables; no los uses para interop) |
| `FileDescriptor` (crudo) | `RawFileDescriptor` |
| `Layout(count=)` / `Layout.count()` | `Layout(length=)` / `len(layout)` |
| `Atomic[DType.int64]` | `Atomic[Int64]` (1.1) |

**Sintaxis 1.3:**

| Si `py2mojo` genera… | Cámbialo por… |
|----------------------|---------------|
| `Optional.Some` / `Optional.None` | `.some` / `.none` (sin alias; breaking) |
| `s.find(x) == -1` / `!= -1` / `>= 0` | `x not in s` / `x in s` / `if case .some(i) = s.find(x)` (semántica rota silenciosa) |
| `if s.find(x):` | `if x in s:` o `if case .some(i) = s.find(x):` |
| `ord(s)` sin `raises` | `ord` lanza si `s` no es exactamente un codepoint |
| `Codepoint.ord()` | `Codepoint(s)` |
| `String(from_utf8=...)` sin `raises` | Lanza `UTF8Error`; `valid_up_to()` |
| `String.capacity()` / `String.reserve()` | `capacity_bytes()` / `reserve_bytes()` |
| `Int.MAX` / `UInt8.MIN` / `Float32.MAX_FINITE` | `Int.max` / `UInt8.min` / `Float32.max_finite` |
| `AddressSpace.SHARED` / `Ordering.SEQUENTIAL` | `.shared` / `.sequential` |
| `TypeList.of` / `reflect[T].field` | `TypeList.Of` / `reflect[T].Field` |
| `ParameterList.size` | `ParameterList.length` |
| `IsTriviallyCopyable[T]` / `IsTriviallyMovable[T]` / `IsTriviallyDeinitable[T]` | `is_trivially_copyable[T]` / `is_trivially_movable[T]` / `is_trivially_deinitable[T]` |
| `__del__is_trivial` / `__move_ctor_is_trivial` / `__copy_ctor_is_trivial` | `__unsafe_is_trivially_deinitable` / `__unsafe_is_trivially_movable` / `__unsafe_is_trivially_copyable` |
| `@explicit_destroy("msg")` | `not Deinitable else "msg"` o `Deinitable where cond else "msg"` |
| `EnumLike` en el prelude | `from std.builtin._enum import EnumLike` |
| `alloc[T](n)` | `alloc(Layout[T](length=n))` o `unsafe_alloc[T](n)` |
| `p[i]` / `p + i` / `p += i` | `p.unsafe_offset(i)[]` / `p.unsafe_offset(i)` / `p = p.unsafe_offset(i)` |
| `p.load()` / `p.store(v)` | `p.unsafe_load()` / `p.unsafe_store(v)` |
| `p.init_pointee_move(v)` / `p.init_pointee_copy(v)` | `p.unsafe_write(v)` / `p.unsafe_write(copy=v)` |
| `p.free()` | `dealloc(allocation^)` |
| `memmove()` | `unsafe_memmove()` |
| `MaybeUninit` como `ImplicitlyCopyable` | `Copyable`, `.copy()` |
| `Pointer(unsafe_from_address=0)` | Aborta; `Optional[Pointer]` |
| `OptionalPointer` / `OptionalMutPointer` / `OptionalImmPointer` | `Optional[Pointer[T, origin]]` |
| `ImmutAnyOrigin` | `ImmAnyOrigin` |
| `UntrackedOrigin` / `ImmUntrackedOrigin` / `MutUntrackedOrigin` | `UnsafeUntrackedOrigin` / `ImmUnsafeUntrackedOrigin` / `MutUnsafeUntrackedOrigin` |
| `FileHandle` como `Defaultable` | `Optional[FileHandle]` |
| `f.close()` (no consume) | `f^.close()` (consume) |
| `stdin` / `stdout` / `stderr` como `RawFileDescriptor` | `BorrowedFileDescriptor` |
| `IOError` como `Error` genérico | `IOError` con `kind()` (`IOErrorKind` es enum abierto; `match` necesita `case _`) |
| `Hasher` en `Dict`/`Set` | `HasherBuilder` |
| `c_pid_t` como `Int` | `c_int` |
| `c_char` siempre signed | Unsigned en Linux/ARM (AAPCS64), signed en x86-64/macOS |
| `ConvertibleToPython` con constructores dedicados | Constructor único + `ConversionToPythonErrorType` |
| `s = "0" + s` | Error de aliasing; `var padded = "0" + s; s = padded^` |
| `ref i = opt.value(); opt = None; use(i)` | Error; `guard case .some(x) = opt` |
| `Span[Byte, origin_of(list)]` | `Span[Byte, _]` o `type_of(Span(list))` |
| `SIMD.cast()` cuando el rango importa | `try_cast()` lanza `TryCastSIMDError` |
| `pow(base, exp)` para modular | `pow(base, exp, mod)` |
| `**` con exponente entero | No trunca; `Int ** -1` aborta; `IntLiteral ** -IntLiteral` da float literal |
| `divmod(x, 0.0)` esperando `(0.0, 0.0)` | `(inf, nan)` / `(-inf, nan)` / `(nan, nan)` |
| `!=` con NaN esperando False | Devuelve True; `Bool(NaN)` es True |
| `hash(-0.0)` ≠ `hash(0.0)` | Ahora son iguales |
| `@export("name")` con `abi("C")` | `abi(.c)` preferido |
| `std.sys.default_accelerator()` | `from max.gpu.host import default_accelerator` |
| `std.sys.intrinsics.ballot()` | `max.gpu.primitives.warp.vote()` |
| `readfirstlane()` / `sendmsg()` / `implicitarg_ptr()` en `std.sys.intrinsics` | `max.gpu.intrinsics` |
| `CompilationTarget.default_accelerator()` / `.from()` / `.from_gpu_arch()` | Eliminados |
| `enum` / `union` como identificadores | Keywords en 1.3; método sí puede llamarse `enum`/`union` |
| `guard` con `else` que cae | Debe salir (`return`/`raise`/`break`/`continue`) |
| `match` sin `case _` sobre `EnumLike` abierto o literales | Añadir `case _` (warning en 1.3) |
| `legacy closures` (`@__parameter`, `@__copy_capture`, `@__move_capture`, efecto `capturing`) | Lista de captura `{imm}`/`{var x}`/`{mut x}` y closure como valor |
| `parallelize_over_rows` con `Index(4, 2)` | Tupla `(4, 2)` |
| `Index(m, n)` / `IndexList` donde una tupla basta | `(m, n)` (idiomatic-mojo §5) |
| `Int(block_idx.x)` | Ya es `Int` (idiomatic-mojo §3) |
| `List[Int](1, 2, 3)` | Literal `[1, 2, 3]` (idiomatic-mojo §10) |

### Fase 1 — Análisis de la clase Python

Antes de escribir Mojo, responde por escrito:

1. **¿Es una dataclass o un contenedor de datos?** → `@fieldwise_init` + traits `Copyable, Movable, Writable, Equatable`.
2. **¿Es un `Enum` de Python?** → `enum` de Mojo 1.3 si los casos no llevan payload; `EnumLike` struct si el respaldo puede tener valores sin nombre (enum abierto); `union` si los casos llevan datos.
3. **¿Es una `Union[A, B]` o `Optional[A]` con casos con payload?** → `Optional[T]` si es solo presencia/ausencia; `union` (1.3) si es una unión etiquetada con payload en cada brazo.
4. **¿Tiene herencia?** → Cada clase base se mapea a un trait (`trait Base(...)`) o a composición (un campo `var base: BaseStruct`). La herencia múltiple se mapea a múltiples traits, no a múltiples structs base.
5. **¿Usa `__slots__`?** → Todos los campos van declarados con `var` en el struct; no hay diccionario dinámico.
6. **¿Tiene métodos que mutan el estado?** → Esos métodos toman `mut self`; los que no mutan toman `self` (implícito `imm`).
7. **¿Usa `isinstance` o duck typing?** → En Mojo 1.3 se reemplaza por traits y `match`/`case` sobre variantes/`enum`/`union`, o por `PythonObject` si el tipo es realmente dinámico.
8. **¿Es un objeto Python opaco que no se puede reimplementar?** → Envuélvelo en un `struct` con un campo `var obj: PythonObject` y expón métodos tipados que deleguen en `obj`. En 1.3, `PythonObject` ya no filtra referencias por argumento posicional; los bucles que llaman a Python ya no crecen en memoria.
9. **¿La clase hace I/O de ficheros?** → En Mojo 1.3, `FileHandle` no es `Defaultable` y `close()` **consume** (`f^.close()`); las operaciones lanzan `IOError` (con `kind()` y `IOErrorKind` enum abierto). Usa `Optional[FileHandle]` si el fichero puede no estar abierto.
10. **¿La clase procesa bytes UTF-8?** → En Mojo 1.3, `String(from_utf8=bytes)` **lanza `UTF8Error`** (con `valid_up_to()`); `ord(text)` y `Codepoint(text)` lanzan si `text` no es exactamente un codepoint. Marca las funciones con `raises`.
11. **¿La clase usa `str.find()` con `-1`?** → En Mojo 1.3, `find()`/`rfind()` devuelven `Optional[Int]`. `s.find(x) == -1` es **siempre False**; `!= -1` **siempre True**; `if s.find(x):` es True **solo si se encuentra**. Usa `x in s`, `x not in s`, o `if case .some(i) = s.find(x)`.
12. **¿La clase mantiene referencias a elementos de contenedores mientras los muta?** → En Mojo 1.3, interior origins: `Span`/puntero/referencia a un `List`/`String` queda invalidado por `append`, reasignación o método `mut self`; usarlo después es error de compilación. No retengas referencias a través de mutaciones; usa `Span[_, _]` sin ligar o toma `Span` como argumento.
13. **¿La clase construye strings concatenando con `s = "0" + s`?** → En Mojo 1.3 es error de aliasing (span del mismo string leído y resultado construido en la misma expresión). Usa variable temporal: `var padded = "0" + s; s = padded^`.
14. **¿La clase construye `String` desde bytes de Python con `String(from_utf8=)`?** → En Mojo 1.3 lanza `UTF8Error`; maneja `raises` y usa `e.valid_up_to()` para localizar el byte inválido.
15. **¿La clase hace `divmod` con floats?** → En Mojo 1.3, `divmod(x, 0.0)` devuelve `(inf, nan)`/`(-inf, nan)`/`(nan, nan)` (antes `(0.0, 0.0)`). Revisa la lógica.
16. **¿La clase usa `**` con exponente entero grande o negativo?** → En Mojo 1.3, `**` no trunca el exponente a 32 bits; `Int ** -1` aborta en runtime; `IntLiteral ** -IntLiteral` da float literal exacto (`2**-1 == 0.5`, `(-1)**-3 == Float64(-1.0)`, `0**-1 == nan`). Usa base flotante si el exponente puede ser negativo.
17. **¿La clase compara con `!=` valores que pueden ser NaN?** → En Mojo 1.3, `!=` con NaN devuelve **True** (antes False); `Bool(NaN)` es **True**. Revisa la lógica de comparaciones.
18. **¿La clase hashea `-0.0` y espera que sea distinto de `0.0`?** → En Mojo 1.3, `hash(-0.0) == hash(0.0)` (antes distintos). Cambia el comportamiento de `Dict`/`Set`.

### Fase 2 — Mapeo de herencia a traits, `enum`, `union` y composición

| Patrón Python | Patrón Mojo 1.3.0 |
|---------------|-------------------|
| `class A: ...` sin herencia | `struct A(...): ...` |
| `class B(A): ...` (herencia simple) | `trait A: ...` y `struct B(A): ...` si `A` es una interfaz; o `struct B: var a: A` si `A` tiene estado |
| `class C(A, B): ...` (herencia múltiple) | `struct C(A, B): ...` solo si `A` y `B` son traits; si tienen estado, usa composición (`var a: A`, `var b: B`) |
| `class D(ABC): @abstractmethod def f(self): ...` | `trait D: def f(self) -> ...` y `struct DImpl(D): def f(self) -> ...` |
| Mixin con estado | Composición: un campo del struct mixin, no herencia |
| `class E(Enum): A = 1; B = 2` (sin payload) | `enum E(Writable): case A; case B` (1.3) |
| `class E(Enum): A = (1,); B = (2,)` (con payload) | `union E(Copyable): case A(Int); case B(Int)` (1.3) |
| `class E(Enum)` abierto (valores sin nombre) | `struct E(EnumLike, ...)` con `_enum_is_exhaustive = False`; `from std.builtin._enum import EnumLike` (1.3) |
| `Union[A, B]` (etiquetada con payload) | `union U(Copyable): case a(A); case b(B)` (1.3) |
| `Optional[T]` / `T \| None` | `Optional[T]` con `.some`/`.none` (1.3) |

**Reglas:**

- La herencia de implementación se convierte en composición; la herencia de interfaz se convierte en traits. No intentes replicar la herencia múltiple de Python con herencia múltiple de structs; Mojo no la soporta.
- **1.3:** `enum` y `union` son palabras clave; no los uses como identificadores (variable, parámetro, campo, caso, keyword arg, función libre, módulo); un método sí puede llamarse `enum` o `union` (`Set.union()`).
- **1.3:** lo que `enum`/`union` desugariza es **inestable** (`__Enum`, `__Union`, `EnumLike`, miembros generados, layout). Si necesitas estabilidad, usa un struct con constantes `comptime` y conformidad explícita.
- **1.3:** `EnumLike` salió del prelude: `from std.builtin._enum import EnumLike`. Solo para enums abiertos (respaldo con valores sin nombre).
- **1.3:** un `match` sin `case _` sobre un `EnumLike` abierto emite **warning**. Un `enum` cerrado exhaustivo no lo necesita.
- **1.3:** `Writable` por defecto formatea `EnumLike`/`enum`/`union` por su **caso activo** (`Shape.circle(3)`, `Level.low`, `Shape.empty()`); los campos no se listan. Si necesitas otro formato, implementa `write_to`/`write_repr_to`.

### Fase 3 — Conversión del constructor y los campos

```python
# Python
class Point:
    def __init__(self, x: float, y: float = 0.0):
        self.x = x
        self.y = y
```

```mojo
# Mojo 1.3.0
@fieldwise_init
struct Point(Copyable, Movable, Writable):
    var x: Float64
    var y: Float64

    def __init__(out self, x: Float64, y: Float64 = 0.0):
        self.x = x
        self.y = y
```

- `@fieldwise_init` genera el constructor por campos; solo escribe `__init__` manual si necesitas validación, valores por defecto no triviales o lógica adicional.
- Los campos se declaran con `var`; no hay `self.x = x` fuera de `__init__` para crear campos nuevos.
- Los argumentos por defecto son válidos en Mojo (`y: Float64 = 0.0`).
- Si la clase Python usa `__post_init__`, su lógica va en `__init__` después de asignar los campos.
- **1.3:** si la clase Python tiene un `__del__` con un mensaje personalizado (p. ej. "call `close()` instead"), no uses `@explicit_destroy` (deprecado); usa la conformidad condicional `Deinitable where cond else "msg"` o `not Deinitable else "msg"`:

```mojo
# Antes (obsoleto en 1.3)
@explicit_destroy("call `close()` instead")
struct File(not Deinitable): ...

# Ahora (1.3)
struct File(not Deinitable else "call `close()` instead"): ...

# Con conformidad condicional
struct Box[T: Movable](
    Deinitable where conforms_to(T, Deinitable) else "use `deinit_with()` for non-Deinitable elements",
): ...
```

- **1.3:** `__del__is_trivial`/`__move_ctor_is_trivial`/`__copy_ctor_is_trivial` se renombraron a `__unsafe_is_trivially_deinitable`/`__unsafe_is_trivially_movable`/`__unsafe_is_trivially_copyable`. Para **leer** el flag: `is_trivially_deinitable[T]`, `is_trivially_movable[T]`, `is_trivially_copyable[T]` (predicados comptime, sin paréntesis; sustituyen a `IsTriviallyCopyable[T]`).

### Fase 4 — Conversión de tipos y colecciones

| Python | Mojo 1.3.0 |
|--------|-----------|
| `list[T]` | `List[T]` |
| `tuple[T, ...]` (homogéneo) | `List[T]` o `Span[T]` |
| `tuple[A, B]` (heterogéneo) | `Tuple[A, B]` |
| `dict[K, V]` | `Dict[K, V]` (1.3: `HasherBuilder`, default `DefaultHashBuilder[DefaultHasher]`) |
| `set[T]` | `Set[T]` (1.3: `HasherBuilder`) |
| `frozenset[T]` | `Set[T]` (no hay frozenset; usa `Set` con disciplina) |
| `Optional[T]` / `T \| None` | `Optional[T]` con `.some`/`.none` (1.3, breaking) |
| `Union[A, B]` (etiquetada) | `union U(Copyable): case a(A); case b(B)` (1.3) |
| `int` | `Int` (o `Int64`/`Int32` si necesitas ancho fijo) |
| `float` | `Float64` |
| `str` | `String`; `StringSpan` para vistas de solo lectura |
| `bytes` | `List[UInt8]` o `Span[UInt8]` |
| `bool` | `Bool` |
| `Any` | `PythonObject` si es realmente dinámico; si no, un trait |
| `Callable[[A], B]` | `def(A) -> B` (closure trait) |
| `Enum` (sin payload) | `enum` (1.3) |
| `Enum` con payload | `union` (1.3) |
| `Enum` abierto | `struct ... (EnumLike)` con `from std.builtin._enum import EnumLike` |
| `bytes` UTF-8 | `String(from_utf8=bytes)` lanza `UTF8Error` (1.3); maneja `raises` |
| `str.find(...)` → `int` | `find()` devuelve `Optional[Int]` (1.3); usa `in`, `not in`, `if case .some(i) = s.find(x)` |
| `ord(s)` (str de 1 char) | `ord(s)` lanza si no es exactamente un codepoint (1.3); `Codepoint(s)` |
| `file` (`open(...)`) | `FileHandle` (1.3: no `Defaultable`, `close()` consume) o `Optional[FileHandle]`; `BorrowedFileDescriptor` para `stdin`/`stdout`/`stderr` |

**1.3 (interior origins):** si la clase Python mantiene una vista/iterador de un `List`/`String` mientras lo muta, el port a Mojo 1.3 debe reescribirse: `Span`, `StringSpan`, `unsafe_ptr()`, `codepoints()`, `bytes()` devuelven origen interior y su uso tras `append`/reasignación/`mut self` es error de compilación. Opciones: no retener la vista; usar `Span[_, _]` sin ligar; tomar `Span` como argumento; construir en variable temporal (`var result = String(""); for c in s.codepoints(): result += String(c)`).

**1.3 (Optional.some/.none):** `Optional.Some`/`Optional.None` se **eliminaron** sin alias; usa `.some`/`.none`. Construir un `Optional` no cambia (`Optional(5)`).

**1.3 (`String.from_utf8`):** `String(from_utf8=bytes)` y `StringSpan(from_utf8=bytes)` **lanzan `UTF8Error`**. `UTF8Error.valid_up_to()` da el índice del byte inválido. En 1.2 abortaban o devolvían un valor truncado.

**1.3 (`ord`/`Codepoint`):** `ord(text)` y `Codepoint(text)` **lanzan** en runtime si `text` no es exactamente un codepoint. `Codepoint.ord()` está deprecado → `Codepoint(text)`. En un string literal `ord("a")` nunca lanza; un literal que no es exactamente un codepoint es error de compilación.

**1.3 (`find`/`rfind`):** devuelven `Optional[Int]`. `s.find(x) == -1` es **siempre False**; `s.find(x) != -1` es **siempre True**; `if s.find(x):` es True **solo si se encuentra**. Busca estos patrones en cualquier parser/tokenizador. Para membresía usa `x in s`; para posición, `if case .some(i) = s.find(x)`.

**1.3 (`String.capacity`/`reserve`):** `String.capacity()` → `capacity_bytes()`, `String.reserve()` → `reserve_bytes()`. `String.isspace()` → `is_ascii_whitespace()` (1.2). `String.upper()`/`lower()` aplican todos los mapeos Unicode especiales (1.3); `splitlines()` no trata tab como salto (1.3).

### Fase 5 — Métodos especiales (`__str__`, `__eq__`, `__len__`, …)

| Python | Mojo 1.3.0 |
|--------|-----------|
| `__str__` | `write_to(self, mut writer: Some[Writer])` |
| `__repr__` | `write_repr_to(self, mut writer: Some[Writer])` |
| `__eq__` | `def __eq__(self, other: Self) -> Bool` + trait `Equatable` |
| `__hash__` | `def __hash__(self) -> UInt` + trait `Hashable` |
| `__len__` | `def __len__(self) -> Int` + trait `Sized` |
| `__iter__` | `def __iter__(ref self) -> Iterator` + trait `Iterable` |
| `__getitem__` | `def __getitem__(self, i: Int) -> T` (índice por `Int`; para slices, métodos explícitos) |
| `__call__` | `def __call__(self, ...) -> ...` |
| `__enter__` / `__exit__` | `def __enter__(self) -> Self` / `def __exit__(self, ...)` (context manager; 1.3: `__exit__(self, error: E)` acepta `var self` y `deinit self`) |
| `__copy__` / `__deepcopy__` | `def __init__(out self, *, copy: Self)` (copia superficial); copia profunda como método explícito |
| `__del__` | `def __deinit__(deinit self)` (si hay mensaje de error personalizado: `Deinitable where cond else "msg"` en la conformidad, ver Fase 3) |
| `__bool__` | `def __bool__(self) -> Bool` + trait `Boolable` |
| `__contains__` | `def __contains__(self, item: T) -> Bool` |
| `__add__`, `__mul__`, etc. | `def __add__(self, other: Self) -> Self`, etc. (operadores) |
| `__lt__`, `__le__`, `__gt__`, `__ge__` | `def __lt__(self, other: Self) -> Bool` + trait `Comparable` |
| `__int__` / `__float__` | `def __int__(self) -> Int` / `def __float__(self) -> Float64` (o traits `Intable`/`Floatable` cuando existan) |

**1.3 (`__exit__`):** `__exit__(self, error: E)` acepta `var self` y `deinit self`, igual que el `__exit__()` sin error. `with foo: pass` no copia si `foo` es una referencia a un context manager.

**1.3 (`__iter__`/`Iterator`):** `Iterator.count()`, `fold()`, `reduce()` están disponibles (1.3). `reduce()` devuelve `None` para vacío y propaga errores con su tipo original.

**1.3 (`__eq__`/`__hash__` en `EnumLike`):** la implementación por defecto de `Equatable.__eq__()` y `Hashable.__hash__()` funciona para `EnumLike` comparando y hasheando el caso activo y su payload (si todos los payloads conforman). La derivada para `enum`/`union` genera menos código (compilación más rápida). Un `enum` abierto cuyo discriminante no coincide con ningún caso usa el discriminante (antes abortaba).

**1.3 (`__str__`/`Writable`):** `Writable` por defecto formatea `EnumLike`/`enum`/`union` por caso activo; los tipos con `write_to`/`write_repr_to` propios no se ven afectados. `Writable` por defecto usa `reflect[T].Field["x"]` (antes `.field`); si el código de serialización accede a reflexión, usa `Field`.

### Fase 6 — Validación y revisión idiomática

1. **Compila**: `mojo build mi_clase.mojo`. Corrige todos los errores de sintaxis antes de continuar.
2. **Prueba**: escribe un test mínimo con `TestSuite` que instancie el struct, llame a cada método y compare con la salida de la clase Python original. `mojo test` **no existe**; usa `mojo run`:
   ```bash
   mojo run test_mi_clase.mojo
   ```
3. **Revisa contra `mojo-syntax` y `idiomatic-mojo.md`**: busca `fn`, `alias`, `let`, `@value`, `Stringable`, `inout`, `owned`, `UnsafePointer`, `rebind` innecesario, `MutAnyOrigin` en entradas, `IndexList` en lugar de tuplas, parámetros sobrespecificados.
4. **Revisa los cambios de 1.3** que afectan a la clase migrada:
   - `Optional.Some`/`.None` → `.some`/`.none` (breaking sin alias)
   - `s.find(x) == -1`/`!= -1`/`>= 0`/`if s.find(x):` → `in`, `not in`, `if case .some(i) = s.find(x)`
   - `ord(text)`/`String(from_utf8=)` con `raises`
   - `FileHandle` no `Defaultable`, `close()` consume (`f^.close()`); `Optional[FileHandle]`
   - `IOError`/`IOErrorKind` con `kind()` (enum abierto: `case _`)
   - `FileHandle`/`IOError` en lugar de `Error` genérico
   - `ptr[i]`/`p + i`/`p.load()`/`p.store()`/`p.free()`/`memmove()`/`UnsafePointer`/`alloc[T](n)`/`Layout.count` eliminados
   - `MaybeUninit` `Copyable` (no `ImplicitlyCopyable`); `.copy()` explícito
   - `Pointer(unsafe_from_address=0)` aborta → `Optional[Pointer]`
   - `OptionalPointer`/`OptionalMutPointer`/`OptionalImmPointer` → `Optional[Pointer[T, origin]]`
   - `Int.MAX`/`UInt8.MIN`/`Float32.MAX_FINITE` → `.max`/`.min`/`.max_finite`
   - `TypeList.of`/`reflect[T].field` → `Of`/`Field`; `ParameterList.size` → `length`
   - `IsTriviallyCopyable[T]` → `is_trivially_copyable[T]`; `__del__is_trivial` etc. → `__unsafe_is_trivially_*`
   - `@explicit_destroy("msg")` → `not Deinitable else "msg"` o `Deinitable where cond else "msg"`
   - `EnumLike` fuera del prelude; `enum`/`union` keywords
   - `@explicit_destroy` deprecado; `String(from_utf8=)` lanza `UTF8Error`; `ord()` lanza
   - `@export` con `abi(.c)` preferido; `initialize_runtime()` desde `std.runtime` (no `std.runtime.asyncrt`, privado desde 1.1)
   - `ConvertibleToPython` constructor único + `ConversionToPythonErrorType` (1.3); `PythonObject` no filtra referencias (1.3); `PythonModuleBuilder` sin límite de argumentos posicionales (1.1)
   - `s = "0" + s` error de aliasing; `ref i = opt.value(); opt = None` error → `guard case .some(x) = opt`
   - Interior origins: no retengas `Span`/puntero/referencia a un `List`/`String` a través de mutación
   - `guard` con `else` que no cae; `match` sin `case _` sobre `EnumLike` abierto o literales emite warning
   - `**` con exponente entero no trunca; `Int ** -1` aborta; `divmod(x, 0.0)` → `(inf, nan)`/`(nan, nan)`; `!=` con NaN → True; `hash(-0.0) == hash(0.0)`
   - `StringSlice`/`ImmStringSpan`/`ImmStringSlice` → `StringSpan` (1.3); `MutStringSpan`/`MutStringSlice` eliminados (1.2)
   - `ImmutAnyOrigin` → `ImmAnyOrigin` (1.3); `UntrackedOrigin`/`ImmUntrackedOrigin`/`MutUntrackedOrigin` → `Unsafe*` (1.3; los antiguos siguen)
   - `enum`/`union` no son identificadores (1.3); `()` como tipo de tuple vacío → `Tuple[]` (1.2)
   - `if var x := ...` roto (1.2): declara `var` antes
   - `async`/`await` warning (1.2): `__async`/`__await` (inestables)
   - `where (cond, "msg")` → `where cond else "msg"` (1.2); `Trait where False` → `not Trait` (1.2)
   - `String.capacity()`/`reserve()` → `capacity_bytes()`/`reserve_bytes()` (1.3); `String.isspace()` → `is_ascii_whitespace()` (1.2)
   - `Atomic[DType.int64]` → `Atomic[Int64]` (1.1)
   - `SIMD.cast()` wrap; `try_cast()` lanza (1.3)
   - `pow(base, exp, mod)` (1.3)
   - `ConvertibleToPython` constructor único; `ConversionToPythonErrorType` (1.3)
5. **Comprueba la paridad**: si la clase Python original se puede ejecutar, compara la salida de ambos en los mismos casos de prueba.

### Fase 7 — Reporte

Reporta al usuario:

- Qué clases se convirtieron y a qué structs, `enum` o `union`.
- Qué herencia se mapeó a traits y qué herencia se mapeó a composición; qué `Enum` se mapeó a `enum`, `union` o `EnumLike` struct (y por qué).
- Qué métodos especiales se implementaron y cuáles se omitieron (con justificación).
- Qué partes de la salida de `py2mojo` se corrigieron manualmente (agrupa por 1.0/1.1/1.2/1.3).
- Qué tests se añadieron y si pasan.
- **Trampas silenciosas encontradas** (1.3): si el código de la clase Python usaba `find() == -1`, `divmod(x, 0.0)`, `**` con exponente entero grande, `hash(-0.0)`, `!=` con NaN, o retenía referencias a elementos de un contenedor tras mutación, indícalo explícitamente porque el resultado cambia en 1.3 aunque el código compile.
- **Cambios de comportamiento en la migración**: si la clase Python usaba `Optional.Some`/`.None`, `find()`, `ord()`, `String(from_utf8=)`, o `FileHandle` como `Defaultable`, indica que la versión Mojo 1.3 cambia el comportamiento y cómo se manejó.

## Matriz de decisión: struct nativo vs. `enum` vs. `union` vs. `EnumLike` vs. wrapper de `PythonObject`

| Situación | Enfoque |
|-----------|---------|
| La clase es pura lógica, sin dependencias de Python | **Struct nativo** con campos tipados y traits. |
| La clase usa bibliotecas de Python que no tienen equivalente en Mojo (p. ej. `requests`, `numpy` para operaciones complejas) | **Wrapper de `PythonObject`**: un struct con `var obj: PythonObject` y métodos que llaman a `obj.metodo(...)`. En 1.3, `PythonObject` no filtra referencias por argumento posicional. |
| La clase es una dataclass simple | **Struct nativo** con `@fieldwise_init` y traits `Copyable, Movable, Writable`. |
| La clase tiene herencia múltiple con estado | **Composición**: un struct con campos para cada base con estado, y traits para las interfaces. |
| La clase usa `__getattr__` o atributos dinámicos | **Wrapper de `PythonObject`** o un `Dict[String, PythonObject]` si el conjunto de claves es conocido. |
| La clase es un `Enum` con casos sin payload | **`enum` (1.3)**: `enum E(Writable): case A; case B`. Dispatch por `match` con `.A`/`.B`. |
| La clase es un `Enum` con casos que llevan payload | **`union` (1.3)**: `union E(Copyable): case a(Int); case b(String)`. Dispatch por `match` con destructuring. |
| La clase es un `Enum` abierto (valores sin nombre) | **`EnumLike` struct (1.3)**: `from std.builtin._enum import EnumLike`; `_enum_is_exhaustive = False`; `match` necesita `case _`. |
| La clase es una `Union[A, B]` con payload | **`union` (1.3)**: si los casos no llevan payload, `enum`. Si la unión es opcional, `Optional[T]`. |
| La clase es `Optional[T]` | **`Optional[T]`** con `.some`/`.none` (1.3, breaking sin alias). |
| La clase envuelve un recurso con `__enter__`/`__exit__` | **Context manager** con `__enter__(self) -> Self` / `__exit__(self, ...)` (1.3: `__exit__` acepta `var self`/`deinit self`). |
| La clase tiene un `__del__` con mensaje personalizado | **`Deinitable where cond else "msg"`** o **`not Deinitable else "msg"`** (1.3; sustituye a `@explicit_destroy`). |

## Anti-patrones

- **No ejecutes `py2mojo` y aceptes su salida sin revisarla**: genera sintaxis de Mojo 1.0 que Mojo 1.3.0 rechaza.
- **No uses `fn`, `alias`, `let`, `@value`, `Stringable`, `inout`, `owned`, `UnsafePointer`** en el código final.
- **No uses `Optional.Some`/`.None`** (eliminados en 1.3, sin alias): `.some`/`.none`.
- **No compares `find()`/`rfind()` con `-1` ni uses `if s.find(x):`** (semántica rota en 1.3): `in`, `not in`, o `if case .some(i) = s.find(x)`.
- **No uses `ord(text)` ni `String(from_utf8=)` sin `raises`** (lanzan en 1.3); usa `e.valid_up_to()`.
- **No uses `String.capacity()`/`reserve()`** (1.3: `capacity_bytes()`/`reserve_bytes()`); `String.isspace()` → `is_ascii_whitespace()` (1.2).
- **No uses `Int.MAX`/`UInt8.MIN`/`Float32.MAX_FINITE`** (1.3: `.max`/`.min`/`.max_finite`); `AddressSpace.SHARED`/`Ordering.SEQUENTIAL` → `.shared`/`.sequential`.
- **No uses `TypeList.of`/`reflect[T].field`** (1.3: `Of`/`Field`); `ParameterList.size` → `length`; `IsTriviallyCopyable[T]` → `is_trivially_copyable[T]`.
- **No uses `__del__is_trivial` etc.** (1.3: `__unsafe_is_trivially_*`); para leer, `is_trivially_deinitable[T]`, etc.
- **No uses `@explicit_destroy("msg")`** (deprecado en 1.3): `not Deinitable else "msg"` o `Deinitable where cond else "msg"`.
- **No uses `EnumLike` desde el prelude** (1.3: `from std.builtin._enum import EnumLike`); solo para enums abiertos.
- **No uses `enum`/`union` como identificadores** (keywords en 1.3); método sí puede llamarse `enum`/`union`.
- **No uses `()` como tipo de tuple vacío** (1.2: `Tuple[]`).
- **No uses `if var x := ...`** (roto en 1.2): declara `var` antes.
- **No uses `async`/`await` sin prefijo** (warning en 1.2+: `__async`/`__await`, inestables).
- **No uses `guard` con `else` que cae** (1.3: debe salir); **no uses `match` sin `case _` sobre `EnumLike` abierto o literales** (warning 1.3).
- **No uses `s = "0" + s`** (error de aliasing en 1.3): variable temporal.
- **No retengas `Span`/puntero/referencia a un `List` o `String` a través de una mutación** (interior origins, 1.3): error de compilación.
- **No uses `ref i = opt.value(); opt = None; use(i)`** (error en 1.3): `guard case .some(x) = opt`.
- **No uses `ptr[i]`, `p + i`, `p.load()`/`store()`, `p.free()`, `memmove()`, `UnsafePointer`, `alloc[T](n)`, `Layout.count`** (eliminados en 1.3): `unsafe_offset`, `unsafe_load`/`unsafe_store`, `dealloc(allocation^)`, `unsafe_memmove()`, `Pointer`, `alloc(Layout[T](length=n))` o `List`, `Layout[T](length=n)`.
- **No uses `MaybeUninit` como `ImplicitlyCopyable`** (1.3: `Copyable`, `.copy()`).
- **No uses `Pointer(unsafe_from_address=0)`** (aborta en 1.3): `Optional[Pointer]`.
- **No uses `OptionalPointer`/`OptionalMutPointer`/`OptionalImmPointer`** (1.3: `Optional[Pointer[T, origin]]`).
- **No uses `ImmutAnyOrigin`** (1.3: `ImmAnyOrigin`); **no uses `UntrackedOrigin`/`ImmUntrackedOrigin`/`MutUntrackedOrigin`** (1.3: `UnsafeUntrackedOrigin`/`ImmUnsafeUntrackedOrigin`/`MutUnsafeUntrackedOrigin`).
- **No uses `FileHandle` como `Defaultable` ni `f.close()` sin `^`** (1.3): `Optional[FileHandle]`, `f^.close()`.
- **No uses `stdin`/`stdout`/`stderr` como `RawFileDescriptor`** (1.3): `BorrowedFileDescriptor`.
- **No uses `IOError` sin `kind()`** si necesitas clasificar (1.3): `e.kind()` con `match` y `case _` (enum abierto).
- **No uses `Atomic[DType.int64]`** (1.1: `Atomic[Int64]`).
- **No uses `StringSlice`/`ImmStringSpan`/`ImmStringSlice`** (1.3: `StringSpan`); **no uses `MutStringSpan`/`MutStringSlice`** (eliminados en 1.2).
- **No uses `hash(ptr, len)`** (1.3: `hash_bytes()`); `std.hashlib` → `std.hash` (1.2); `std.builtin.simd` → `std.simd` (1.2).
- **No uses `std.gpu`** (privado desde 1.1: `max.gpu`); **no uses `has_*_gpu_accelerator()`** (eliminado en 1.2): `default_accelerator().is_*_gpu()` (1.3, `max.gpu.host`) o `CompilationTarget.is_*_gpu()` (1.2).
- **No uses `std.sys.default_accelerator()`** (eliminado en 1.3): `from max.gpu.host import default_accelerator`.
- **No uses `std.sys.intrinsics.ballot()`** (eliminado en 1.3): `max.gpu.primitives.warp.vote()`.
- **No uses `readfirstlane()`/`sendmsg()`/`implicitarg_ptr()` desde `std.sys.intrinsics`** (movidos a `max.gpu.intrinsics`, 1.3).
- **No uses `CompilationTarget.default_accelerator()`, `.from()`, `.from_gpu_arch()`** (eliminados en 1.3).
- **No uses `ConvertibleToPython` con constructores dedicados** (1.3): constructor único + `ConversionToPythonErrorType`.
- **No uses `PythonObject.call(...)`** (los métodos se invocan directamente); **no uses `PythonObject` para toda la lógica**.
- **No uses `@export` para llamar Mojo desde Python** (es ABI C con `abi(.c)`/`abi("C")`); para Python usa `PythonModuleBuilder` (1.1: sin límite de argumentos posicionales).
- **No uses `@export` con `abi("C")` si puedes usar `abi(.c)`** (1.3).
- **No uses `SIMD.cast()` cuando el rango importa** (1.3: `try_cast()`).
- **No uses `pow(base, exp)` para modular** (1.3: `pow(base, exp, mod)`).
- **No uses `**` con exponente entero asumiendo truncado a 32 bits** (1.3: no trunca; `Int ** -1` aborta en runtime).
- **No uses `divmod(x, 0.0)` esperando `(0.0, 0.0)`** (1.3: `(inf, nan)`/`(nan, nan)`).
- **No uses `!=` con NaN esperando False** (1.3: devuelve True; `Bool(NaN)` es True).
- **No uses `hash(-0.0) != hash(0.0)`** (1.3: son iguales).
- **No uses `c_pid_t` como `Int`** (1.3: `c_int`); `c_char` unsigned en Linux/ARM (1.2).
- **No uses `assert_raises` sin `[T]`/`error=`/`check=`** si necesitas comprobar tipo/valor/predicado (1.3: ampliado).
- **No uses `__functions_in_module()` sin el fix de 1.3** si `discover_tests` crasheaba de forma intermitente.
- **No uses `mojo test`** (no existe); usa `mojo run` + `TestSuite.discover_tests`.
- **No uses `mojo package`** (no existe); usa `mojo precompile` (salida `.mojoc`; `.mojopkg` eliminado en 1.1).
- **No uses `--namespace` en `mojo build`/`mojo run`**: es opción de `mojo precompile` y `mojo doc` (1.3).
- **No uses `-target mojoX.Y`** (no es flag de Mojo): fija la versión con `pixi add mojo=X.Y` / `pip install mojo==X.Y.Z`.
- **No uses `-Werror` ni `--release`** (no son flags de Mojo): usa `-O3` y `--warn-on-unstable-apis`.
- **No uses `--interpreter-libs` en `mojo build` para runtime** (1.3, oculto): es para `external_call` en comptime.
- **No uses `--mlir-timing` con `--num-threads > 1` esperando un timing paralelo**: `--llvm-timing` fija 1 thread.
- **No esperes timings con la caché caliente**: apunta `MODULAR_CACHE_DIR` a un directorio vacío.
- **No uses `--elaboration-stats` o `--parser-stats` sin `--help-hidden`**: están ocultos.
- **No uses `enum`/`union` como identificadores** (keywords en 1.3; método sí puede llamarse `enum`/`union`).
- **No uses `Index(m, n)`/`IndexList` donde una tupla basta** (idiomatic-mojo §5): `(m, n)`.
- **No uses `Int(block_idx.x)`** (idiomatic-mojo §3): ya es `Int`.
- **No uses `List[Int](1, 2, 3)`** (idiomatic-mojo §10): literal `[1, 2, 3]`.
- **No uses `rebind` sin justificar** (idiomatic-mojo §7): elimina cada `rebind` que añadas.
- **No uses `Span[Byte, origin_of(list)]`** (1.3): `Span[Byte, _]` o `type_of(Span(list))`.
- **No uses `parallelize_over_rows` con `Index(4, 2)`** (1.3): tupla `(4, 2)`.
- **No uses `Int.MAX`/`UInt8.MIN`/`Float32.MAX_FINITE`** (1.3): `.max`/`.min`/`.max_finite`.
- **No uses `enum`/`union` como identificadores** (keywords en 1.3).
- **No uses `()` como tipo de tuple vacío** (1.2): `Tuple[]`.
- **No uses `String.capacity()`/`reserve()`** (1.3): `capacity_bytes()`/`reserve_bytes()`.
- **No uses `String.isspace()`** (1.2): `is_ascii_whitespace()`.
- **No uses `std.hashlib`** (1.2): `std.hash`; **no uses `std.builtin.simd`** (1.2): `std.simd`; **no uses `std.gpu`** (1.1): `max.gpu`.
- **No uses `has_*_gpu_accelerator()`** (1.2): `default_accelerator().is_*_gpu()` (1.3) o `CompilationTarget.is_*_gpu()` (1.2).
- **No uses `default_accelerator()` desde `std.sys`** (eliminado en 1.3): `from max.gpu.host import default_accelerator`.
- **No uses `std.runtime.asyncrt`** (privado desde 1.1): `initialize_runtime()` y `parallelism_level()` están en `std.runtime`.
- **No uses `std.sys.intrinsics.ballot()`** (1.3): `max.gpu.primitives.warp.vote()`.
- **No uses `readfirstlane()`/`sendmsg()`/`implicitarg_ptr()` desde `std.sys.intrinsics`** (1.3): `max.gpu.intrinsics`.
- **No uses `StringSlice`/`ImmStringSpan`/`ImmStringSlice`** (1.3): `StringSpan`; **no uses `MutStringSpan`/`MutStringSlice`** (eliminados en 1.2).
- **No uses `ImmutAnyOrigin`** (1.3): `ImmAnyOrigin`; **no uses `UntrackedOrigin`/`ImmUntrackedOrigin`/`MutUntrackedOrigin`** (1.3): `UnsafeUntrackedOrigin`/`ImmUnsafeUntrackedOrigin`/`MutUnsafeUntrackedOrigin`.
- **No uses `OptionalPointer`/`OptionalMutPointer`/`OptionalImmPointer`** (1.3): `Optional[Pointer[T, origin]]`.
- **No uses `c_pid_t` como `Int`** (1.3): `c_int`; `c_char` unsigned en Linux/ARM (1.2).
- **No uses `assert_raises` sin `[T]`/`error=`/`check=`** si necesitas comprobar tipo/valor/predicado (1.3).
- **No uses `abi("C")` si puedes usar `abi(.c)`** (1.3).
- **No uses `--interpreter-libs` en `mojo build` para runtime** (1.3, oculto): es para `external_call` en comptime.
- **No uses `--march`/`--mcpu` esperando que se ignoren** (1.3: ahora sí fijan codegen); revisa que el binario mida la CPU real.
- **No uses `--sanitize thread` esperando el crash antiguo antes de `main()`** (1.3: no aborta antes de `main()`).
- **No dependas del exit 1 en crashes de `mojo run`** (1.3: termina con la señal del programa). En CI, distingue fallo de test de crash.
- **No uses `--print-*` sin `mojo run`** (1.3: `mojo run` los maneja; `mojo debug` reenvía targets).
- **No uses `mojo precompile --namespace` sin colocar el `.mojoc` en la ruta correspondiente** (1.3); `mojo precompile --warn-on-unstable-apis` (1.3) honrado.
- **No uses `mojo doc --namespace` sin namespace coincidente** (1.3); `mojo doc` en `.mojoc` corregido (1.3).
- **No uses `assert_raises` sin propagación de errores no coincidentes** (1.3: un error que no coincide se propaga fuera del `with`).
- **No uses `assert_equal` con `Optional` sin esperar el nuevo comportamiento** (1.3: compara `Optional` con valor plano; falla si el `Optional` está vacío).
- **No uses `ConvertibleToPython` sin `ConversionToPythonErrorType`** si la conversión lanza (1.3).
- **No uses `PythonObject` para toda la lógica Python**: si la lógica se puede reimplementar en Mojo, un struct nativo es más rápido, tipado y testeable.
- **No omitas los tests de paridad**: una clase Python que funciona no garantiza que su struct/enum/union Mojo equivalente se comporte igual en los bordes (valores por defecto, mutación, errores, `NaN`, `-0.0`, exponentes enteros grandes).
- **No conviertas una clase Python a un struct Mojo sin revisar `idiomatic-mojo.md`**: el código compila pero puede violar las convenciones de revisión.
- **No uses `assert_raises` sin `[T]`/`error=`/`check=`** si necesitas comprobar tipo/valor/predicado (1.3).
- **No uses `guard` con `else` que cae** (1.3: debe salir); **no uses `match` sin `case _` sobre `EnumLike` abierto o literales** (warning 1.3).

## Referencias

- [Mojo 1.3.0 release notes](https://mojolang.org/releases/v1.3.0/)
- [Mojo 1.2.0 release notes](https://mojolang.org/releases/v1.2.0/)
- [Mojo 1.1.0 release notes](https://mojolang.org/releases/v1.1.0/)
- [Mojo 1.0.0 release notes](https://mojolang.org/releases/v1.0.0/)
- [mojo-syntax](../mojo-syntax/SKILL.md) — sintaxis actual y tabla de elementos eliminados
- [mojo-python-interop](../mojo-python-interop/SKILL.md) — `PythonObject`, `PythonModuleBuilder`, `ConvertibleToPython` unificado (1.3), `ConversionToPythonErrorType` (1.3)
- [idiomatic-mojo.md](../mojo-syntax/references/idiomatic-mojo.md) — reglas de revisión idiomática
- [mojo-testing](../mojo-testing/SKILL.md) — `assert_raises` ampliado (1.3)
- [mojo-api-design](../mojo-api-design/SKILL.md) — diseño de APIs con traits, `enum`/`union`, `not Trait`
- [py2mojo (GitHub)](https://github.com/msaelices/py2mojo) — herramienta de terceros, desactualizada; úsala solo como borrador
```
