# Mapa de conversión Python → Mojo 1.3.0

> `fn` eliminado → usa `def`. `alias` eliminado → usa `comptime`.
> `borrowed`/`inout`/`owned` eliminados → usa `imm`/`mut`/`var`/`deinit`.
> `__copyinit__`/`__moveinit__` fusionados en `__init__`.
> `Optional.Some`/`.None` → `.some`/`.none` (breaking 1.3, sin alias).
> `find()`/`rfind()` devuelven `Optional[Int]` (breaking 1.3); `-1` ya no es "no encontrado".
> `ord()`/`String(from_utf8=)` lanzan (breaking 1.3).
> `ptr[i]`, `p + i`, `p.load()`/`store()`, `p.free()`, `memmove()`, `UnsafePointer`, `alloc[T](n)`, `Layout.count` eliminados (1.3).
> `Int.MAX` → `Int.max`, `TypeList.of` → `TypeList.Of`, `reflect[T].field` → `reflect[T].Field` (1.3).

## Funciones

| Python | Mojo 1.3.0 |
|---|---|
| `def foo(x, y): return x + y` | `def foo(x: Int, y: Int) -> Int: return x + y` |
| `def foo(x): raise ValueError(...)` | `def foo(x: Int) raises: raise Error("...")` |
| `def foo(x) raises ValueError` | `def foo(x: Int) raises ValueError:` |
| `lambda x: x + 1` | `lambda (x: Int) -> Int: x + 1` |
| `lambda x, y: x + y` (con contexto) | `lambda x, y: x + y` (inferencia 1.3) |
| `lambda (x, y): a > b` en `sort` | `lambda (a, b): a > b` |
| `*args` | `def f[*Ts: AnyType](*args: *Ts): ...` |
| `**kwargs` | `def f[**Kw: AnyType](**kwargs: **Kw): ...` |

**`def` es no-raising por defecto.** Añade `raises` solo si lanza errores. En 1.3, una función `raises` sin tipo lanza `Error`; `raises T` lanza `T`.

**1.3:** `def` puede llevar `where cond else "<msg>"` para restricciones del llamador; `comptime assert` dentro del cuerpo para invariantes internas (no en ámbito de módulo/struct).

```mojo
def doble[N: Int]() -> Int where N > 0 else "N debe ser positivo":
    return N * 2

def checked[N: Int]() -> Int:
    comptime assert N > 0, "N debe ser positivo"
    return N
```

## Convenciones de argumentos

| Python | Mojo 1.3.0 | Significado |
|--------|-----------|-------------|
| `def f(x)` (solo lectura) | `def f(x: T)` | `imm` implícito: referencia inmutable |
| `def f(self)` (mutación) | `def f(mut self)` | referencia mutable |
| `def f(x)` (toma propiedad) | `def f(var x: T)` | copia propia (mutable) |
| `def f(x)` (consume) | `def f(deinit x: T)` | consume el valor |
| `def f(self)` (constructor) | `def __init__(out self, ...)` | salida no inicializada |
| `def f(self)` (referencia) | `def f(ref self) -> ref[self] T` | referencia con origen |
| `def f(x)` (referencia con origen) | `def f(ref x: T)` | `ref` con origen |

**1.3:** un `ref` con origen paramétricamente mutable promete **acceso de solo lectura**. Los orígenes mutables embebidos en el valor siguen siendo mutables.

**1.3 (interior origins):** no retengas `Span`/puntero/referencia a un `List` o `String` a través de una mutación (`append`, reasignación, `mut self`); usarlos después es error de compilación.

## Structs y constructores

| Python | Mojo 1.3.0 |
|---|---|
| `class Foo: def __init__(self, x): self.x = x` | `struct Foo: var x: Int; def __init__(out self, x: Int): self.x = x` |
| `__copy__` | `def __init__(out self, *, copy: Self): ...` |
| `__deepcopy__` | Implementar manualmente |
| `__del__` | `def __deinit__(deinit self): ...` |
| `__del__` con mensaje personalizado | `not Deinitable else "msg"` o `Deinitable where cond else "msg"` (1.3; sustituye a `@explicit_destroy`) |
| Constructor campo a campo | `@fieldwise_init` sobre el struct |
| `__eq__` | `def __eq__(self, other: Self) -> Bool` + trait `Equatable` |
| `__hash__` | `def __hash__(self) -> UInt` + trait `Hashable` |
| `__len__` | `def __len__(self) -> Int` + trait `Sized` |
| `__str__` | `def write_to(self, mut writer: Some[Writer])` |
| `__repr__` | `def write_repr_to(self, mut writer: Some[Writer])` |
| `__bool__` | `def __bool__(self) -> Bool` + trait `Boolable` |
| `__contains__` | `def __contains__(self, item: T) -> Bool` |
| `__add__`, `__mul__`, etc. | `def __add__(self, other: Self) -> Self`, etc. |
| `__lt__`, `__le__`, `__gt__`, `__ge__` | `def __lt__(self, other: Self) -> Bool` + trait `Comparable` |
| `__enter__` | `def __enter__(self) -> Self` (context manager) |
| `__exit__` | `def __exit__(self, ...)`, `__exit__(self, error: E)` (1.3: acepta `var self`/`deinit self`) |
| `__iter__` | `def __iter__(ref self) -> Iterator` + trait `Iterable` |
| `__getitem__` | `def __getitem__(self, i: Int) -> T` (índice por `Int`; slices como métodos explícitos) |
| `__call__` | `def __call__(self, ...) -> ...` |
| `__post_init__` | Lógica en `__init__` tras asignar campos |
| `__slots__` | Todos los campos van declarados con `var`; no hay dict dinámico |

**`__copyinit__` y `__moveinit__` ya NO existen.**

**1.3 (`Writable` por defecto):** formatea `EnumLike`/`enum`/`union` por su **caso activo** (`Shape.circle(3)`, `Level.low`, `Shape.empty()`); los campos no se listan. Los tipos con `write_to`/`write_repr_to` propios (como `Optional`, `Bool`) no se ven afectados.

**1.3 (`Equatable.__eq__`/`Hashable.__hash__` en `EnumLike`):** la implementación por defecto funciona comparando y hasheando el caso activo y su payload (si todos los conforman). Un `enum` abierto cuyo discriminante no coincide con ningún caso usa el discriminante (antes abortaba).

**1.3 (`__del__is_trivial` etc.):** renombrados a `__unsafe_is_trivially_deinitable`/`__unsafe_is_trivially_movable`/`__unsafe_is_trivially_copyable`. Para **leer** el flag: `is_trivially_deinitable[T]`, `is_trivially_movable[T]`, `is_trivially_copyable[T]` (predicados comptime, sin paréntesis; sustituyen a `IsTriviallyCopyable[T]`).

**1.3 (interior origins):** un struct campo con tipo que nombra un origen interior que el propio struct no nombra es error de compilación.

## Constantes

| Python | Mojo 1.3.0 |
|---|---|
| `X = 5` | `comptime X = 5` |
| `alias X = 5` (obsoleto) | `comptime X = 5` |
| `MY_TYPE = int` | `comptime MY_TYPE = Int` |
| `MAX = 2**31` | `comptime MAX = 1 << 31` |
| `Int.MAX` | `Int.max` (1.3) |
| `UInt8.MIN` | `UInt8.min` (1.3) |
| `Float32.MAX_FINITE` | `Float32.max_finite` (1.3) |
| `AddressSpace.SHARED` | `AddressSpace.shared` (1.3) |
| `Ordering.SEQUENTIAL` | `Ordering.sequential` (1.3) |
| `TypeList.of[...]` | `TypeList.Of[...]` (1.3) |
| `reflect[T].field["x"]` | `reflect[T].Field["x"]` (1.3) |
| `ParameterList.size` | `ParameterList.length` (1.3) |
| `IsTriviallyCopyable[T]` | `is_trivially_copyable[T]` (1.3) |
| `IsTriviallyMovable[T]` | `is_trivially_movable[T]` (1.3) |
| `IsTriviallyDeinitable[T]` | `is_trivially_deinitable[T]` (1.3) |

## Enums y Unions

| Python | Mojo 1.3.0 |
|---|---|
| `class E(Enum): A = 1; B = 2` (sin payload) | `enum E(Writable): case a; case b` (1.3) |
| `class E(Enum): A = (1,); B = (2,)` (con payload) | `union E(Copyable): case a(Int); case b(Int)` (1.3) |
| `class E(Enum)` abierto | `struct E(EnumLike, ...)` con `from std.builtin._enum import EnumLike` (1.3) |
| `Union[A, B]` | `union U(Copyable): case a(A); case b(B)` (1.3) |
| `Optional[T]` / `T \| None` | `Optional[T]` con `.some`/`.none` (1.3) |
| `isinstance(x, E.A)` | `if case .a = x:` |
| `match x: case E.A:` (Python 3.10+) | `match x:` / `case .a:` |
| `match x: case E.A:` (Python 3.10+) con payload | `match x:` / `case .a(v):` |
| `E.A.value` | `x` (discriminante en `_get_enum_discriminant`) |
| `list(E)` | Iterar casos con `comptime for` o `EnumLike._enum_case_names` |

**1.3 (keywords):** `enum` y `union` son **palabras clave**; no pueden usarse como identificadores (variable, parámetro, campo, caso, keyword arg, función libre, módulo); un **método** sí puede llamarse `enum` o `union` (`Set.union()`).

**1.3 (inestabilidad):** lo que `enum`/`union` desugariza es **inestable** (`__Enum`, `__Union`, `EnumLike`, miembros generados, layout). Para estabilidad, usa un struct con constantes `comptime` y conformidad explícita.

**1.3 (`EnumLike` abierto):** solo para enums con valores de respaldo sin nombre (p. ej. un sentinel `-1` "unsupported"). `_enum_is_exhaustive = False` requiere `case _` en cualquier `match`.

**1.3 (`match` sin `case _`):** sobre literales o sobre `EnumLike` abierto emite **warning**. Un `enum` cerrado exhaustivo no lo necesita.

## Excepciones

| Python | Mojo 1.3.0 |
|---|---|
| `try/except` | `try: ... except e: ...` |
| `try/except ValueError as e` | `try: ... except ValueError as e: ...` |
| `try/except (A, B) as e` | `try: ... except A as e: ... except B as e: ...` |
| `try/except Exception as e` | `try: ... except as e: ...` (handler sin tipo) |
| `raise ValueError("msg")` | `raise Error("msg")` |
| `raise CustomError(...)` | `def f() raises CustomError: raise CustomError(...)` |
| `raise` (re-raise) | `raise e` |
| `finally` | `try: ... finally: ...` |
| `with open(...) as f` | `with open(...) as f:` (1.3: `close()` consume; `with foo: pass` no copia si `foo` es referencia) |

**1.3 (except múltiple):** un `try` puede tener varios `except T as e` + un `except as e` final. Mojo elige el **primer** handler cuyo tipo acepta el error; tipos heterogéneos se unifican a un tipo común o `Error`; **error de compilación** para tipos no manejados; **warning** para `except` inalcanzables. Un error que no coincide con el `except` se propaga.

**1.3 (`IOError`/`IOErrorKind`):** para errores de E/S, `IOError` con `kind()` (enum abierto; `match` necesita `case _`). `IOErrorKind` incluye `not_found`, `permission_denied`, `invalid_data`, `would_block`, `interrupted`, `broken_pipe`, `address_in_use`, `uncategorized`, etc.

**1.3 (`FileHandle` con ownership):** `FileHandle` no es `Defaultable`; `close()` **consume** (`f^.close()`). Usa `Optional[FileHandle]` (mismo tamaño) para un fichero que puede no estar abierto. `stdin`/`stdout`/`stderr` son `BorrowedFileDescriptor`; `print(file=...)` acepta `FileHandle`/`FileDescriptor`.

## Pattern matching (1.2; ampliado en 1.3)

| Python | Mojo 1.3.0 |
|---|---|
| `if x == 1: ... elif x == 2: ...` | `match x: case 1: ... case 2: ...` |
| `if isinstance(x, Some): ...` | `if case .some(v) = opt: ...` |
| `while opt is not None: ...` | `while case .some(v) = opt: ...` |
| `a, *rest, b = values` | `var [a, *rest, b] = values` |
| `if opt: use(opt.value())` | `if case .some(v) = opt: use(v)` |
| `if not opt: return; use(opt.value())` | `guard case .some(v) = opt else: return; use(v)` |
| `opt.value() if opt else default` | `opt.or_else(default)` |
| `match x: case int(): ...` (Python 3.10+) | `match x:` / `case .int(...):` (con `union`) |
| `match x: case {"a": 1}: ...` | `match x:` / `case {a=1}:` (struct field por nombre) |
| `match x: case [1, *rest]: ...` | `match x:` / `case [1, *rest]:` |
| `match x: case 1 \| 2:` | `match x:` / `case 1 \| 2:` |
| `match x: case y if y > 0:` | `match x:` / `case y if y > 0:` |
| `match x: case _:` | `match x:` / `case _:` |
| `match x: case 0 as n:` | `match x:` / `case 0 as n:` |
| `match x: case .some(0):` | `match x:` / `case .some(0):` |
| `match x: case .some(ref v):` | `match x:` / `case .some(ref v):` |
| `match x: case .some(var v):` | `match x:` / `case .some(var v):` (1.3: sin copia de payload no-Movable) |
| `switch`/`match` sobre parámetro | `comptime match` |
| `case W:` (binding) | `case == W:` para comparar con un nombre desnudo |

**1.3 (`guard`):** salida temprana si una condición o un patrón no se cumple. El `else` **debe salir** (`return`/`raise`/`break`/`continue`). Los bindings del patrón exitoso permanecen en scope en el camino normal.

```mojo
def process(x: Optional[Int]) -> Int:
    guard case .some(v) = x else:
        return 0
    return v + 1                # v en scope, camino normal sin anidar
```

**1.3 (`comptime guard`):** refinamiento de tipos y conformidades en comptime:

```mojo
def f[T: AnyType]():
    comptime guard conforms_to(T, Deinitable) else:
        return
    # T es Deinitable aquí
```

**1.3 (`match` con `Optional` y `.some`/`.none`):** `.Some`/`.None` → `.some`/`.none` (breaking sin alias). Construir un `Optional` no cambia (`Optional(5)`).

**1.3 (`if case`/`while case` con `Optional`):**

```mojo
if case .some(item) = value:
    use(item)

while case .some(item) = get_next():
    process(item)
```

## Closures

| Python | Mojo 1.3.0 |
|---|---|
| `lambda x: x + 1` | `lambda (x: Int) -> Int: x + 1` |
| `lambda x: x + 1` (contexto) | `lambda x: x + 1` (inferencia 1.3) |
| `def outer(): x = 1; def inner(): return x` | `def inner() {imm x} -> Int: return x` |
| `def inner(): nonlocal x; x += 1` | `def inner() {mut x}: x += 1` |
| `def inner(): return y` (copia propia) | `def inner() {var y}: ...` |
| `functools.partial(f, x)` | `def g(y) {imm x}: f(x, y)` o closure con captura |
| `functools.reduce(fn, xs, init)` | `iter(xs).fold(init, fn)` (1.3) |
| `functools.reduce(fn, xs)` | `iter(xs).reduce(fn)` (1.3: `None` para vacío) |
| `sum(xs)` | `iter(xs).fold(0, Int.__add__)` o `sum` de `std.math` |
| `max(xs)` | `iter(xs).fold(xs[0], max)` (con `max` de `std.math`) |
| `len(list(iter))` | `iter(list).count()` (1.3) |

**1.3 (legacy closures eliminadas):** `@parameter`, `@__parameter`, `@__copy_capture`, `@__move_capture` y el efecto `capturing` están **eliminados**. Los closures se pasan como valor runtime con lista de captura `{imm}`/`{var x}`/`{mut x}`.

**1.3 (`{var^}` Copyable):** un closure con captura por valor `{var^}` es `Copyable` si todas sus capturas lo son (p. ej. captura un `List`).

**1.3 (función como parámetro comptime):** debe ser `thin` (`[f: def(Int) thin -> Int]`). Un `lambda` pasado como parámetro comptime también debe ser `thin`.

**1.3 (`__call__()` de un closure):** ya no se marca `capturing`, así que `type_of(closure).__call__` puede pasarse donde se espera un tipo de función `thin`.

## Strings

| Python | Mojo 1.3.0 |
|---|---|
| `s[0]` | `s[byte=0]` (devuelve `StringSpan`) |
| `s[0:10]` | Sin slice en `String`; usa `s.codepoint_slices()` o `s[byte=0:10]` |
| `len(s)` | `s.byte_length()` o `s.count_codepoints()` |
| `s.split(",")` | Devuelve `List[StringSpan]`; envuelve con `String(...)` si necesitas `String` |
| `s += "x"` | `s += "x"` (String es mutable) |
| `s.find(x)` | `Optional[Int]` (1.3); `== -1`/`!= -1`/`>= 0`/`if s.find(x):` rotos silenciosamente |
| `s.find(x) == -1` | `x not in s` |
| `s.find(x) != -1` | `x in s` |
| `if s.find(x):` | `if x in s:` o `if case .some(i) = s.find(x):` |
| `s.find(x) >= 0` | `if case .some(i) = s.find(x):` (ya no compila) |
| `s.rfind(x)` | `Optional[Int]` (1.3) |
| `s.startswith(p)` / `s.endswith(p)` | `s.startswith(p)` / `s.endswith(p)` (1.2: semántica Python) |
| `s.upper()` / `s.lower()` | `s.upper()` / `s.lower()` (1.3: Unicode especial completo) |
| `s.isspace()` | `s.is_ascii_whitespace()` (1.2) |
| `s.strip(chars)` | `s.strip(chars)` (1.1: `chars: ImmStringSpan`) |
| `s.splitlines()` | `s.splitlines()` (1.3: no trata tab como salto) |
| `s.split("")` | 1.2: sin slice vacío final fuera de rango |
| `len(s)` (bytes) | `s.byte_length()` |
| `len(s)` (codepoints) | `s.count_codepoints()` |
| `ord(s)` (str de 1 char) | `ord(s)` lanza si no es exactamente un codepoint (1.3); `Codepoint(s)` |
| `chr(i)` | `String(Codepoint(i))` |
| `s.encode("utf-8")` | `s.as_bytes()` |
| `bytes.decode("utf-8")` | `String(from_utf8=bytes)` lanza `UTF8Error` (1.3); `e.valid_up_to()` |
| `s.format(*args)` | `s.format(*args)` (1.3: `String.format()` más rápido) |
| `f"{x}"` | `t"{x}"` (t-strings 1.1/1.3) |
| `s.capacity()` | `s.capacity_bytes()` (1.3) |
| `s.reserve(n)` | `s.reserve_bytes(n)` (1.3) |
| `StringSpan` mutable | **No existe.** `StringSpan` es inmutable; `MutStringSpan` y `MutStringSlice` fueron eliminados en 1.2. Para mutar, usa `String` o un `Span[Byte]` mutable. |
| `StringSlice` | `StringSpan` (1.1/1.3) |
| `ImmStringSpan`/`ImmStringSlice` | `StringSpan` (1.3) |
| `s = "0" + s` | Error de aliasing en 1.3; variable temporal: `var padded = "0" + s; s = padded^` |

**1.3 (interior origins):** `String.unsafe_ptr()`, `String.unsafe_ptr_mut()`, `as_c_string_span()`, `split_at_grapheme()`, `codepoints()`, `bytes()`, `StringSpan(string)` devuelven referencias con origen interior. Mutar el `String` (reasignación, `+=`, `mut self`) las invalida; usarlas después es error de compilación.

**1.3 (`hash_bytes`):** `hash_bytes(ImmSpan[Byte])` (1.2/1.3); `hash(ptr, len)` deprecado/eliminado. `std.hashlib` → `std.hash` (1.2).

## Listas, tuplas, diccionarios, sets

| Python | Mojo 1.3.0 |
|---|---|
| `[1, 2, 3]` | `[1, 2, 3]` (literal `Array[Int, 3]`) o `var x: List[Int] = [1, 2, 3]` |
| `list(range(10))` | `List(range(10))` o `[i for i in range(10)]` |
| `[]` | `List[Int]()` (vacío con tipo) o `[]` como literal vacío |
| `[x*2 for x in xs]` | `[x*2 for x in xs]` |
| `(x for x in xs)` | `(x for x in xs)` o `iter(xs)` |
| `xs.append(x)` | `xs.append(x)` |
| `xs.pop()` | `xs.pop()` |
| `xs.pop(i)` | `xs.pop(i)` |
| `xs.insert(i, x)` | `xs.insert(i, x)` |
| `xs.extend(ys)` | `xs.extend(ys)` (1.1: crecimiento geométrico) |
| `xs.clear()` | `xs.clear()` (1.3: estabilizado) |
| `xs.index(x)` | `xs.index(x)` o bucle |
| `xs.reverse()` | `xs.reverse()` (Span) |
| `xs[0:10]` | `xs[0:10]` (devuelve `Span`, 1.2) |
| `xs[-1]` | `xs[len(xs) - 1]` (List rechaza negativos en compilación) |
| `len(xs)` | `len(xs)` |
| `tuple()` | `Tuple[]` (1.2: `()` es valor, no tipo) |
| `(1, 2)` | `(1, 2)` (Tuple) |
| `(1,)` | `(1,)` |
| `{}` (dict) | `Dict[K, V]()` o `{}` con tipos inferidos |
| `{"a": 1}` | `{"a": 1}` (Dict con `HasherBuilder`, 1.3) |
| `d.get(k)` | `d.get(k)` (`Optional`) |
| `d[k] = v` | `d[k] = v` |
| `del d[k]` | `d.pop(k)` o `d.pop(k, default)` |
| `d.keys()` | `d.keys()` |
| `d.items()` | `d.items()` (iterar directamente: `entry.key`, `entry.value`; sin `[]`) |
| `d.keep_if` (no existe en Python) | `d.keep_if(pred)` (1.3: elimina in place donde `pred(k, v) == False`) |
| `set()` | `Set[T]()` (1.3: `HasherBuilder`) |
| `{1, 2, 3}` | `{1, 2, 3}` (Set) |
| `frozenset` | `Set[T]` (no hay frozenset; usa `Set` con disciplina) |
| `Counter(xs)` | `Counter(xs)` (1.1: cualquier iterable) |
| `c.most_common(n)` | `c.most_common(n)` (1.1: `n` grande devuelve todos) |
| `deque` | `Deque` (1.3: arreglos para 64+ elementos desde literal, `List` vacío) |
| `xs.count(x)` | `xs.count(x)` o `iter(xs).count()` (1.3) |
| `sum(xs)` | `iter(xs).fold(0, Int.__add__)` o `std.math` |
| `max(xs)` / `min(xs)` | `from std.math import max, min` (funciones libres) |
| `xs.sort(key=fn)` | `xs.sort(fn)` (1.1: unified closure) |
| `xs.sort(key=lambda x: ...)` | `xs.sort(lambda (a, b): ...)` (1.2/1.3: inferencia) |
| `all(xs)` | `xs.all()` o bucle |
| `any(xs)` | `xs.any()` o bucle |
| `xs.copy()` | `xs.copy()` (explícito para no-`ImplicitlyCopyable`) |
| `copy.copy(x)` | `x.copy()` |
| `copy.deepcopy(x)` | Método explícito o bucle recursivo |
| `hash(x)` | `hash(x)` (1.3: `hash(-0.0) == hash(0.0)`) |
| `sorted(xs)` | `var ys = xs.copy(); ys.sort(...)` |
| `zip(a, b)` | `zip(a, b)` |
| `enumerate(xs)` | `enumerate(xs)` |
| `reversed(xs)` | `reversed(xs)` |
| `map(fn, xs)` | `map(xs, fn)` (1.3: closure runtime) |
| `filter(pred, xs)` | `filter(xs, pred)` (1.3: builtin) |
| `itertools.takewhile` | `take_while(xs, pred)` (1.3: closure runtime) |
| `itertools.dropwhile` | `drop_while(xs, pred)` (1.3: closure runtime) |
| `bisect` | `span.binary_search_by(cmp)` (1.3: closure runtime) |
| `xs.shrink()` | `xs.shrink()` (1.3: aborta con longitud negativa) |

**1.3 (`Dict`/`Set` con `HasherBuilder`):** `Dict` y `Set` toman `HasherBuilder` en vez de `Hasher`. Default: `DefaultHashBuilder[DefaultHasher]`. Cambio de API; el uso normal no cambia.

**1.3 (`Tuple` sin `Movable`):** los elementos ya no necesitan `Movable`; un `Tuple` es `Movable` solo si todos sus elementos lo son. `Tuple(init_with=)` construye cada elemento in place desde un closure parametrizado en el índice:

```mojo
comptime T = Tuple[Pinned, Pinned]  # Pinned no es Movable
var t = T(init_with=lambda [i: Int]() -> T.Ts[i]: Pinned(i * 10))
```

**1.3 (`Tuple.first_of[T]()`):** devuelve referencia al primer elemento de tipo `T` (1.2). `Tuple` trivial si los elementos lo son (1.3).

**1.3 (`VariadicPack`):** `Writable` si los elementos (1.3); `consume_elements()` con handler runtime (1.2); no desempaquetar dos veces en `mut pack` (error de aliasing).

**1.3 (`Iterator`):** `count()`, `fold()`, `reduce()` (1.3). `reduce()` devuelve `None` para vacío y propaga errores con su tipo original.

**1.3 (`Span`):** `Span(list)`, `Span(array)` con interior origins; `Span.__getitem__(slice: ContiguousSlice) -> Self`; `Span.map_reduce()`; `Span` `Equatable` si el elemento; `Span.reverse()` arreglado para todas las longitudes.

**1.3 (`List`):** `List.insert()`/`clear()` estabilizados; `List.shrink()` aborta con longitud negativa; `List` acepta elementos con origen mutable en `Dict`/`StringDict`/`Deque`/`LinkedList`/`List.insert()`; `List.extend()`/`resize()` crecen geométricamente (1.1).

## Punteros y memoria

| Python | Mojo 1.3.0 |
|---|---|
| `ctypes` / `cffi` | `Pointer[T]` (principal); `UnsafePointer[T]` **eliminado** en 1.3 |
| `malloc` / `free` | `alloc(Layout[T](length=n))` → `Allocation[T]`; `dealloc(allocation^)` |
| `alloc[T](n)` | `alloc(Layout[T](length=n))` o `unsafe_alloc[T](n)` (1.3) |
| `None` como puntero nulo | `Optional[Pointer[T, origin]]` (1.3); `OptionalPointer` deprecado |
| `id(obj)` | `Int(unsafe_ptr)` (solo si necesitas la dirección) |
| `hash(ptr, len)` | `hash_bytes(ImmSpan[Byte])` (1.3) |
| `p[i]` | `p.unsafe_offset(i)[]` (1.3) |
| `p + i` / `p += i` | `p.unsafe_offset(i)` / `p = p.unsafe_offset(i)` (1.3) |
| `p.load()` / `p.store(v)` | `p.unsafe_load()` / `p.unsafe_store(v)` (1.3) |
| `p.init_pointee_move(v)` | `p.unsafe_write(v)` (1.3) |
| `p.init_pointee_copy(v)` | `p.unsafe_write(copy=v)` (1.3) |
| `p.free()` | `dealloc(allocation^)` (1.3) |
| `memmove()` | `unsafe_memmove()` (1.3) |
| `memcpy()` / `memset()` / `memset_zero()` / `uninit_move_n()` / `uninit_copy_n()` / `destroy_n()` | `unsafe_*` (1.1) |
| `malloc` + `memset(0)` | `List(length=n, fill=0)` (idiomatic-mojo §16) |
| `malloc` + `memset(0)` (fijo pequeño) | `Array[T, N](fill=0)` |
| `Layout(count=n)` / `Layout.count()` | `Layout(length=n)` / `len(layout)` (1.2/1.3) |
| `Layout[T, alignment=...]` | `Layout[T, alignment=.of_bytes[64]()](length=n)` (1.2/1.3) |
| `UnsafeMaybeUninit` | `MaybeUninit` (1.2); en 1.3 `Copyable` (no `ImplicitlyCopyable`), copia con `.copy()` |
| `Pointer(unsafe_from_address=0)` | Aborta en CPU en 1.3; `Optional[Pointer]` para null |
| `MaybeUninit` como `ImplicitlyCopyable` | `Copyable`, `.copy()` (1.3) |
| `ArcPointer` elemento no `Deinitable`/`Movable` | `ArcPointer.deinit_with()`, `ArcPointer(init_with=)` (1.3) |
| `OwnedPointer` elemento no `Movable`/`Deinitable` | `OwnedPointer(init_with=)`, `OwnedPointer.deinit_with()` (1.3) |
| `WeakPointer` | `WeakPointer` con elemento no `Movable` (1.3) |
| `OwnedDLHandle` | `OwnedDLHandle` (1.1: `Boolable`; handle nulo no crashea) |
| `OwnedDLHandle` `unsafe_ptr()` | `ptr()` (1.1) |
| `List.steal_data()` / `OwnedPointer.steal_data()` | `unsafe_take_allocation()` (1.3) |
| `OwnedPointer.take()` | `into_inner()` (1.3) |
| `Variant.take()` / `Variant.unsafe_take()` | `unwrap()` / `unsafe_unwrap()` (1.3) |
| `CStringSlice` / `as_c_string_slice()` | `CStringSpan` / `as_c_string_span()` (1.1) |
| `StringLiteral.unsafe_ptr()` / `CStringSpan.unsafe_ptr()` / `ArcPointer.unsafe_ptr()` / `OwnedPointer.unsafe_ptr()` | `ptr()` (1.1) |
| `Pointer.mut_cast()` | `unsafe_mut_cast()` o `MutPointer`/`ImmPointer` (1.1) |
| `as_immutable()` / `get_immutable()` | `as_imm()` (1.1) |
| `Tuple.element_types` / `VariadicPack.element_types` | `Ts` (1.1) |
| `Pointer.type` | `Pointer.T` (1.1) |
| `ImmutSpan` | `ImmSpan` (1.1) |
| `ImmutAnyOrigin` | `ImmAnyOrigin` (1.3) |
| `UntrackedOrigin` / `ImmUntrackedOrigin` / `MutUntrackedOrigin` | `UnsafeUntrackedOrigin` / `ImmUnsafeUntrackedOrigin` / `MutUnsafeUntrackedOrigin` (1.3; los antiguos siguen) |
| `ImmutOrigin` / `ImmutUnsafeAnyOrigin` / `StaticConstantOrigin` / `ExternalOrigin` | `ImmOrigin` / `ImmUnsafeAnyOrigin` / `ImmStaticOrigin` / `UntrackedOrigin` (1.1) |
| `Span[Byte, origin_of(list)]` | `Span[Byte, _]` o `type_of(Span(list))` (1.3: interior origins) |
| `ref i = opt.value(); opt = None; use(i)` | `guard case .some(x) = opt` (1.3) |

**1.3 (interior origins):** `List.unsafe_ptr()`, `Span(list)`, `String.unsafe_ptr()`, `as_c_string_span()`, `codepoints()`, `bytes()`, `Optional.value()`/`unsafe_value()`/`__getitem__()`, `OwnedPointer.ptr()`, `Variant.unsafe_get()`, punteros/spans de `Allocation`/`ManagedAllocation`/`ThinAllocation` devuelven referencias con **origen interior**. Reasignar el contenedor o llamar a un método `mut self` los invalida; usarlos después es error de compilación.

**1.3 (`ref` con origen paramétricamente mutable):** promete **acceso de solo lectura**. Los orígenes mutables embebidos en el valor siguen siendo mutables.

**1.3 (`alloc`, `Layout`, `dealloc`, `OpaquePointer` fuera del prelude):** `from std.memory import Layout, alloc, dealloc, OpaquePointer` (o `MutOpaquePointer`/`ImmOpaquePointer`).

**1.3 (`MaybeUninit` Copyable):** `MaybeUninit` conforma a `Copyable` (no `ImplicitlyCopyable`) cuando el elemento es trivialmente copiable/movible; copia con `.copy()`.

## Librerías

| Python | Estrategia |
|---|---|
| `numpy` | Interop con `std.python.numpy` (1.1: `copy_to_numpy_tensor`, `from_numpy_tensor` multidim; los 1-D siguen) o reescritura nativa con `SIMD` y `TileTensor` |
| `pandas` | Interop (no hay equivalente nativo) |
| `requests` | Interop, o `flare` (ver `net.mojoworking`), o `std.net` (1.3: TCP crudo) |
| `json` | **No existe `std.json`** (ni en 1.2 ni en 1.3); usa EmberJSON (terceros) o `Python.import_module("json")` |
| `yaml` | Interop con Python (`yaml`); no hay módulo YAML en stdlib |
| `re` | Interop; no hay regex nativo en stdlib |
| `flask`/`django` | Interop o rediseño (usa `flare` para servidores HTTP en Mojo) |
| `threading`/`multiprocessing` | `parallelize` (CPU-bound; `from max.algorithm import parallelize`), `parallelize_over_rows` con tupla `(4, 2)` (1.3) |
| `concurrent.futures` | `parallelize` o `sync_parallelize` (1.2/1.3) |
| `asyncio` | No migrar a `__async`/`__await` (inestable); usa interop o `parallelize` |
| `hashlib` | `std.hash` (1.2; `hashlib` renombrado) |
| `math` | `std.math` (1.2: >20 funciones en GPU; 1.3: `pow(base, exp, mod)`, comptime math en GPU) |
| `struct` | `SIMD.as_bytes[endian=.big]()` / `from_bytes`, `to_endian`/`from_endian` (1.2) |
| `pickle` | No hay equivalente; usa interop o un formato binario propio |
| `socket` | `std.net` (1.3: `TCPSocket`, `TCPListener`, `TCPStream`, `SocketAddr`) o `flare` |
| `urllib` | `flare` (`HttpClient`) o interop |
| `http.server` | `flare` (`HttpServer`) |
| `subprocess` | `Process.run()` (1.3: pasa argumentos reales) o interop |
| `os` / `os.path` | `std.os` / `std.os.path` (1.3: `normpath()`, `Path.devnull()`, errores con ruta) |
| `pathlib` | `Path` de `std.os.path` |
| `time` | `std.time` (`time_function`) |
| `random` | `std.random` |
| `base64` | `std.base64` (1.1: `b64decode()` ignora whitespace ASCII; longitud no divisible por 4 lanza) |
| `collections` | `Counter`, `Deque`, `LinkedList`, `Dict`, `Set`, `List` |
| `itertools` | `std.itertools` (`take_while(xs, pred)`, `drop_while(xs, pred)` 1.3: closure runtime) |
| `functools` | Closures con lista de captura; `iter(xs).fold`/`reduce` (1.3) |
| `typing` | Traits (`Copyable`, `Movable`, `Deinitable`, `Equatable`, `Hashable`, `Sized`, `Iterable`, `Boolable`, `Comparable`, `Intable`) |
| `enum` | `enum`/`union` (1.3) o `EnumLike` struct (enums abiertos) |
| `dataclasses` | `@fieldwise_init` + traits |
| `abc` | `trait` con métodos `...` (requeridos) |
| `ctypes` | `std.ffi` (`external_call`, `c_int`, `CStringSpan`) |
| `logging` | No hay equivalente; usa `print` o interop |
| `argparse` | `sys.argv` + parsing manual o interop |
| `unittest` / `pytest` | `std.testing` (`TestSuite`, `assert_equal`, `assert_raises` ampliado 1.3) |
| `tempfile` | `TemporaryDirectory` (1.3: borra symlinks internos al limpiar) |

## Interop Python

```mojo
from std.python import Python, PythonObject

def main() raises:
    var np = Python.import_module("numpy")
    var arr = np.array([1, 2, 3])
    var i = Int(py=arr[0])   # conversión explícita con `py=`
```

**1.3 (breaking):** `Bool`, `Scalar` (incluido `Int`), `String`, `StringSpan`, `StringLiteral` conforman a `ConvertibleToPython`. Los constructores dedicados de `PythonObject` para estos tipos se **eliminaron**; la conversión implícita sigue funcionando a través del constructor único. `ConvertibleToPython` gana `ConversionToPythonErrorType` (default `Never`): `Bool`/`Scalar` no lanzan; `String` sigue lanzando `Error`.

```mojo
# 1.3: conversión genérica
def to_python_generic[T: ConvertibleToPython](value: T) -> PythonObject:
    return PythonObject(value)
```

**1.3 (`PythonObject` no filtra referencias):** ya no filtra una referencia de CPython por cada argumento posicional al llamar a un objeto Python, ni al asignar ítem, atributo o elemento de set literal.

**1.3 (`PythonObject` métodos):** los métodos y atributos se invocan directamente (`obj.metodo(args)`), no con `.call(...)`.

**1.1 (`PythonModuleBuilder`):** `def_function`/`def_method`/`def_staticmethod` sin límite de argumentos posicionales.

**1.3 (`@export`):** no es binding a Python; es ABI C (`abi(.c)`/`abi("C")`; `abi(.c)` preferido). Para Python usa `PythonModuleBuilder`. En bibliotecas compartidas invocadas desde C/C++ hay que llamar a `initialize_runtime()` antes (`from std.runtime import initialize_runtime`; `std.runtime.asyncrt` privado desde 1.1).

## NumPy (1.1)

```mojo
from std.python.numpy import copy_to_numpy_tensor, from_numpy_tensor
from std.utils.coord import Coord, Idx

var values: List[Float64] = [0, 1, 2, 3, 4, 5]
var arr = copy_to_numpy_tensor(values, Coord(Idx[2], Idx[3]))   # 2x3

var view = from_numpy_tensor[DType.float64, 2](arr)
var value = view[1, 2]
```

- `copy_to_numpy_tensor(span, shape)` copia un `Span` a un array NumPy N-D C-contiguous con la forma dada.
- `from_numpy_tensor(dtype, rank)(arr)` toma prestado un array N-D como `NumPyView`, que se indexa como `view[i, j]`.
- Los `copy_to_numpy_array()`/`from_numpy_array()` 1-D existentes siguen.

## Asincronía

`__async def` y `__await expr` existen en Mojo 1.2/1.3, pero el soporte async está **inestable** y no debe usarse en código de producción. Para paralelismo de CPU, usa `parallelize` (ver skill `mojo-parallelize`). Para I/O, usa interop con Python (`asyncio`) o un pool externo. `async`/`await` sin prefijo emiten warning (1.2); `__async`/`__await` no.

## Testing

| Python | Mojo 1.3.0 |
|---|---|
| `unittest.TestCase` | `TestSuite` + funciones `test_*` a nivel de módulo |
| `pytest` | `mojo run test_*.mojo` + `TestSuite.discover_tests` |
| `assert x == y` | `assert_equal(x, y)` |
| `assert x != y` | `assert_not_equal(x, y)` |
| `assert x` | `assert_true(x)` |
| `assert not x` | `assert_false(x)` |
| `assert abs(x - y) < tol` | `assert_almost_equal(x, y, atol=tol)` |
| `pytest.raises(ValueError)` | `with assert_raises[ValueError](): ...` (1.3: tipo) |
| `pytest.raises(ValueError, match="...")` | `with assert_raises(contains="..."): ...` |
| `pytest.raises(ValueError)` + check | `with assert_raises(error=ValueError(...)):` (1.3: `Equatable`) o `check=...` (1.3: predicado) |
| `assert opt == 5` | `assert_equal(opt, 5)` (1.3: acepta `Optional` contra valor plano) |
| `assert opt is None` | `assert_equal(opt, None)` (1.3) |
| `assert not opt` (vacío) | `assert_true(opt is .none)` o `assert_equal(opt, None)` |
| `@pytest.mark.skip` | `--skip <nombre>` o `suite.skip[test_foo]()` |
| `@pytest.mark.skipif` | `skip[f]()` programático prevalece sobre `--only` |
| `pytest -k pattern` | `--only <nombre>` o `--skip <nombre>` (nombre exacto) |
| `pytest --collect-only` | `--skip-all` |
| `pytest -x` | No hay flag; CI falla al primer test que falla por exit code |
| `unittest.mock` | No hay equivalente; usa interop Python |

**`mojo test` no existe** (ni en 1.2 ni en 1.3): usa `mojo run` + `TestSuite.discover_tests`.

**1.3 (`assert_raises` ampliado):** `[T]()` (tipo), `error=...` (tipo y valor, `Equatable`), `check=...` (tipo y predicado). Un error que no coincide **se propaga** fuera del `with`.

**1.3 (`assert_equal` con `Optional`):** `assert_equal(opt, 5)` pasa si `opt` es `.some(5)`, falla si `.none` o `.some(6)`; `assert_equal(opt, None)` pasa si `.none`.

**1.3 (`__functions_in_module()` fix):** el crash intermitente de `discover_tests()` desaparece.

**1.3 (señal del programa al crashear):** `mojo run` termina con la señal del programa (SIGSEGV/SIGABRT/SIGBUS) en lugar de exit 1; útil para distinguir fallo de test de crash en CI. En macOS, crash report suprimido (`MODULAR_DEBUG=macos-crash-report` para recuperarlo).

**1.3 (`--sanitize thread`):** no aborta antes de `main()`; TSan sin falsas carreras del runtime.

## Errores y diagnóstico de compilación

| Python | Mojo 1.3.0 |
|---|---|
| `print(exc)` | `print(e)` en `except` |
| `str(e)` | `String(e)` o `t"{e}"` |
| `traceback.format_exc()` | No hay equivalente; usa `mojo debug` |
| `pdb` | `mojo debug` (LLDB o VS Code) o `breakpoint()` en código |
| `python -m pdb script.py` | `mojo debug script.mojo` |
| `py-spy` / `cProfile` | `perf` / VTune sobre `mojo build -g1`; `std.benchmark` |
| `logging` | `print` o interop; `MOJO_STDLIB_SIMD_UNINIT_CHECK=report` para diagnóstico |
| `faulthandler` | `mojo run` termina con señal del programa (1.3) |

## Compatibilidad de la CLI

| Python | Mojo 1.3.0 |
|---|---|
| `python script.py` | `mojo run script.mojo` |
| `python -m pkg` | `mojo run src/pkg/__init__.mojo` (o `mojo run -m pkg` si aplica) |
| `pip install pkg` | `pixi add pkg` o `pip install mojo==1.3.0 max-core>=26.7.0` |
| `python -m pip` | `pixi add` / `uv add` |
| `python -c "..."` | `mojo run -c "..."` si soportado; si no, crear un archivo `.mojo` |
| `venv` | `pixi` / `uv` |
| `pyproject.toml` | `pixi.toml` + `conda.recipe/recipe.yaml` |
| `setup.py` | `conda.recipe/recipe.yaml` + `mojo precompile` (salida `.mojoc`) |
| `python -m build` | `mojo precompile` (salida `.mojoc`); no existe `mojo package` |
| `twine upload` | PR a `modular-community` (ver `mojo-packaging`) |

## Recursos adicionales

- [Mojo 1.3.0 release notes](https://mojolang.org/releases/v1.3.0/)
- [Mojo 1.2.0 release notes](https://mojolang.org/releases/v1.2.0/)
- [Mojo 1.1.0 release notes](https://mojolang.org/releases/v1.1.0/)
- [Mojo 1.0.0 release notes](https://mojolang.org/releases/v1.0.0/)
- [Mojo syntax skill](../../mojo-syntax/SKILL.md) — sintaxis actual (incluye `enum`/`union`, `guard`, `.some`/`.none`, interior origins)
- [Mojo Python interop skill](../../mojo-python-interop/SKILL.md) — `PythonObject`, `PythonModuleBuilder`, `ConvertibleToPython` unificado (1.3)
- [Mojo concurrency patterns skill](../../mojo-concurrency-patterns/SKILL.md) — hilos, locks, colas
- [Mojo parallelize skill](../../mojo-parallelize/SKILL.md) — `parallelize` en `max.algorithm`, `parallelize_over_rows` con tupla `(4, 2)`
- [Mojo GPU fundamentals skill](../../mojo-gpu-fundamentals/SKILL.md) — `max.gpu`, `TileTensor`, `CompilationTarget.is_*_gpu()`, `default_accelerator()` en `max.gpu.host`
- [Mojo serialization skill](../../mojo-serialization/SKILL.md) — JSON/YAML (EmberJSON o interop Python), binario con `SIMD.as_bytes`/`from_bytes` y `Endian`
- [Mojo testing skill](../../mojo-testing/SKILL.md) — `assert_raises` ampliado (1.3), `assert_equal` con `Optional`
- [Mojo networking skill](../../net.mojoworking/SKILL.md) — `std.net` (1.3), `IOError`/`IOErrorKind`, flare
- [Mojo debug flow skill](../../mojo-debug-flow/SKILL.md) — `mojo debug`, `mojo demangle`, crashes y señales (1.3)
- [Mojo C FFI skill](../../mojo-c-ffi/SKILL.md) — `external_call`, `abi(.c)`, `--interpreter-libs` (1.3)
- [Mojo metaprogramming skill](../../mojo-metaprogramming/SKILL.md) — `comptime match`/`guard`, auto-parameterización, tipos condicionales
- [Mojo API design skill](../../mojo-api-design/SKILL.md) — traits, `enum`/`union`, `not Trait`, `where ... else`
- [Mojo idiomatic review skill](../../mojo-idiomatic-review/SKILL.md) — checklist de revisión 1.3
- [Mojo packaging skill](../../mojo-packaging/SKILL.md) — `mojo precompile` (`.mojoc`), `--namespace` (1.3)
```
