# Mojo Idiomático

La habilidad principal `mojo-syntax` hace que el código compile; estas reglas hacen que pase la revisión. Antes de enviar o revisar Mojo, escanea el diff buscando cada patrón INCORRECTO a continuación. Las primeras seis secciones son las que los revisores marcan con más frecuencia en el código escrito por agentes. Estas reglas se suman a la
[guía de estilo de Mojo](https://github.com/modular/modular/blob/main/Mojo/docs/contributing/stdlib/code-style.md);
aplica ambas.

## 1. Usa helpers existentes; nunca los codifiques manualmente

Busca en `std.math`, `std.gpu`, `nn/`, `linalg/` y la API de TileTensor antes de escribir matemáticas de índices, reducciones, reshapes o activaciones. El código existente unas líneas más arriba usualmente ya usa el helper.

```mojo
# INCORRECTO                              # CORRECTO
(M + BM - 1) // BM                       ceildiv(M, BM)          # std.math
(x + a - 1) // a * a                     align_up(x, a)          # std.math
var s = b // H; var h = b % H            var s, h = divmod(b, H)
1 / (1 + exp(-x))                        sigmoid(x)              # nn.activations
bucle manual de shuffle-reduce           warp.sum(val)           # std.gpu warp
32 lanes hardcodeados                    WARP_SIZE
bucle escalar tap + cast por elemento    (v.load[w](i) * wts).reduce_add(), cast después de reduce
bucle manual de construcción de string   ", ".join(items)
bucle de exponenciación modular          pow(base, exp, mod)     # 1.3: 3-arg pow
s.find(x) >= 0                           x in s                  # 1.3: find devuelve Optional[Int]
s.find(x) == -1                          x not in s              # 1.3: -1 ya no es "no encontrado"
s.find(x) != -1                          x in s
```

`ceildiv` funciona con `Int` y con cualquier escalar `SIMD` (`UInt32`, ...). Prefiere `vectorize` sobre bucles escalares escritos a mano, y llama a intrínsecos LLVM/NVVM en lugar de ensamblador en línea.

Las cargas y almacenamientos de punteros vectorizados usan por defecto la alineación escalar, lo que puede dividirlos en accesos escalares. Pasa la alineación real; la dirección debe satisfacerla realmente, o el acceso fallará:

```mojo
# INCORRECTO
var v = ptr.unsafe_load[width=8](off)
# CORRECTO
comptime align = align_of[SIMD[dtype, 8]]()
var v = ptr.unsafe_load[width=8, alignment=align](off)
```

`s.find()` y `rfind()` (1.3) devuelven `Optional[Int]`. Para *encontrar* la posición usa pattern matching; para *comprobar* presencia usa `in`:

```mojo
# INCORRECTO — compilaba en 1.2, semántica rota silenciosa en 1.3
if line.find("=") == -1: ...
if line.find("=") != -1: ...
if line.find("="): ...
var eq = line.find("=")
if eq >= 0: ...

# CORRECTO
if "=" not in line: ...
if "=" in line: ...
if case .some(eq) = line.find("="):
    print(line[byte=:eq])
```

## 2. Argumentos de puntero y tensor: origen `_`, `Imm` a menos que se especifique

El origen de un argumento es `_` a menos que algo fuerce uno concreto. `_` infiere el origen del llamador, por lo que los tiempos de vida y la exclusividad permanecen verificados. Marca `MutUntrackedOrigin`, `ImmUntrackedOrigin`, `MutAnyOrigin`, `ImmAnyOrigin` y sus variantes `UnsafeAnyOrigin` en un argumento de función, y cualquier `.as_unsafe_any_origin()` añadido en un sitio de llamada para satisfacerlo; arregla la firma en su lugar. Las entradas que nunca se escriben son `Imm`, por lo que la firma muestra qué argumentos son salidas. Marca un argumento `MutPointer` o `MutTileTensor` que la función solo lee.

```mojo
# INCORRECTO                                     # CORRECTO
src: MutPointer[Float32, MutUntrackedOrigin]     src: ImmPointer[Float32, _]
dst: MutPointer[Float32, MutUntrackedOrigin]     dst: MutPointer[Float32, _]
src: Pointer[Float32, ImmAnyOrigin]              src: ImmPointer[Float32, _]
dst: Pointer[Float32, MutAnyOrigin]              dst: MutPointer[Float32, _]
x: TileTensor[dtype, L, ImmAnyOrigin]            x: ImmTileTensor[dtype, L, _]
f(p.as_unsafe_any_origin())                      f(p)
```

La excepción principal es un punto de entrada de kernel GPU: `enqueue_function` rechaza un kernel cuyos orígenes son `_`, por lo que un punto de entrada toma `MutUntrackedOrigin` para salidas e `ImmUntrackedOrigin` para entradas. Los helpers que llama el kernel aún toman `_`. La tabla del sistema de Orígenes en la habilidad `mojo-syntax` lista las otras excepciones.

Que un llamador tenga datos mutables no hace que el parámetro sea mutable. Un puntero o tensor mutable se convierte implícitamente en un parámetro inmutable con un origen genérico (`ImmPointer[T, _]`, `ImmTileTensor[dtype, L, _]`). Para un parámetro `TileTensor` con un origen concreto como `ImmUntrackedOrigin`, el llamador pasa `.as_imm()`. Nunca ensanches un parámetro de solo lectura a `Mut` para coincidir con un llamador.

Con orígenes rastreados, los accesos mutables superpuestos son rechazados. `_` preserva el origen de un llamador no rastreado; no añade comprobaciones de aliasing. Los helpers in-place ordinarios toman el buffer una vez, como un `MutPointer`, en lugar de borrar su origen para bypassar la comprobación. Las APIs inseguras cuyo contrato permite explícitamente el solapamiento, como `unsafe_memmove`, son una excepción; los llamadores deben cumplir sus requisitos de seguridad.

Las cargas desde datos inmutables son invariantes por defecto; no pases `invariant=True` u otros argumentos no operativos. Escribe `ImmPointer`, `MutPointer`, `ImmTileTensor` y `MutTileTensor` en lugar de deletrear `mut=True` o `mut=False`.

**Interior origins (1.3):** no retengas punteros/spans/referencias a través de mutaciones que reasignan (`append`, reasignación, `mut self`). `Span[Byte, origin_of(list)]` es error; usa `Span[Byte, _]`, toma `Span` como argumento, o `type_of(Span(list))`. No hagas `s = "0" + s`; usa variable temporal. No uses `ref i = opt.value(); opt = None` y luego `i`.

## 3. No castees valores que ya tienen el tipo correcto

Los campos `thread_idx`, `block_idx`, `block_dim`, `grid_dim` devuelven `Int`. No los envuelvas en `Int(...)`, y no copies ese patrón de código antiguo. Mantén un valor en su tipo natural; un downcast seguido de un upcast es una señal de alerta en revisión.

```mojo
# INCORRECTO                                        # CORRECTO
var token = Int(block_idx.x)                        var token = block_idx.x
var tile_m = UInt32(block_idx.y)  ...  Int(tile_m)  var tile_m = block_idx.y
```

Castea solo en el límite donde el otro tipo es realmente requerido (por ejemplo, comparando contra un offset `UInt32`).

`SIMD.cast()` envuelve (wrap) silenciosamente; `SIMD.try_cast()` lanza `TryCastSIMDError` si algún lane está fuera de rango (1.3). Usa `try_cast` cuando el rango importa, `cast` cuando se quiere wrap explícito:

```mojo
# INCORRECTO — cast silencioso cuando se quería comprobar rango
var byte = Int(x).cast[.uint8]()

# CORRECTO — try_cast lanza si x está fuera de [0, 255]
var byte = Int(x).try_cast[.uint8]()
```

## 4. Deja que los parámetros se infieran

Omite listas de parámetros que los argumentos ya determinan. No añadas un parámetro `rank`/`dtype`/`layout` que el tipo del argumento ya lleva.

```mojo
# INCORRECTO
Self.run_at_tile[c_layout, a_layout, b_layout, c_engine, a_engine, b_engine](c, a, b, m, n)
epilogue[dtype, width, alignment=alignment](idx, val)
def f[rank: Int, axis: Int](shape: IndexList[rank]): ...
x: TileTensor[DType.float32, layout, origin, Engine=engine]

# CORRECTO
Self.run_at_tile(c, a, b, m, n)
epilogue[alignment=alignment](idx, val)
def f[axis: Int](shape: IndexList): ...
x: TileTensor[DType.float32, ...]        # `...` siempre va al final
def g[dtype: DType, //, filter_len: Int](...)   # params solo-inferidos antes de `//`
```

Comprueba el valor por defecto del parámetro antes de eliminarlo: eliminar un `[2]` explícito donde el defecto es `1` cambia el comportamiento.

Un defecto no es una restricción: con `b_type: DType = a_type`, una comprobación que compara los dos nunca se dispara para llamadores que omiten `b_type`.

Auto-parameterización con `_` anidado (1.3): `def process(p: Optional[Pointer[Int, _]]): ...` hace que el parámetro no ligado a cualquier profundidad del tipo del argumento se convierta en parámetro implícito. Defaults dependientes de parámetros (1.3): `struct NestedDeps[a: Int, b: Int = depends_on_a[a]()]` permite `NestedDeps[_]` y luego `Partial[3]`.

Los lambdas también infieren sus tipos del contexto (1.3): si el sitio de llamada ya da el tipo de función (`def(...)`, `Some[def(...)]`), omite los tipos. Sin contexto, tipa cada argumento:

```mojo
# INCORRECTO — tipos redundantes cuando el contexto los da
sort(list, lambda (a: Int, b: Int) -> Bool: a > b)

# CORRECTO — tipos inferidos
sort(list, lambda (a, b): a > b)
sort(list, lambda a, b: a > b)          # argumentos sin tipo omiten paréntesis

# SIN contexto: tipar
var f = lambda (x: Int) -> Int: x * 2
```

## 5. Construye coordenadas desde tuplas, no `IndexList`/`Index`

Las tuplas se convierten implícitamente a tipos de coordenada. Una tupla de un solo elemento es `(x,)`. No crees un `IndexList` o `Index` solo para pasarlo.

```mojo
# INCORRECTO                          # CORRECTO
Index(m, n)                           (m, n)
f(Index(tokens))                      f((tokens,))
t.load[width=1](IndexList[2](i, k))   t.load((i, k))
Coord(IndexList[2](a, b))             Coord(a, b)
Coord(index_list[0], ..., index_list[N])  Coord(index_list)
Coord(Idx[1], Idx[5])                 coord[1, 5]
t.load((Idx[5], Idx[3]))              t.load(coord[5, 3])
```

Si una tupla de tipos mixtos falla al unificarse (p. ej. `Tuple[Int, UInt32]`), castea el elemento extraño; no recurras a `IndexList`. Para formas y tamaños totalmente estáticos, prefiere el helper comptime `coord`.

`Coord.replace[at](value)` (1.1) y `replace_dynamic[at](value)` (1.2) existen; `Coord.product[T: DType]()` (1.2). `Coord.inner_product()` y `CoordLike.sum()` eliminados (1.2).

## 6. `comptime` para trabajo conocido en tiempo de compilación

```mojo
# INCORRECTO                          # CORRECTO
for i in range(CHUNK):                comptime for i in range(CHUNK):
nested comptime for x3                comptime for a, b, c in product(range(X), range(Y), range(Z)):  # std.itertools
for i in range(rank - 1, -1, -1):     comptime for i in reversed(range(rank)):
var scale = 1.0 / sqrt(Float32(D))    comptime scale = Float32(1.0) / sqrt(Float32(D))
if ctx.api() == "metal":  (runtime)   comptime if ...:   # las comprobaciones de target/vendor son siempre comptime
```

No desenrolles un bucle que no se beneficia — los revisores preguntan "¿necesitas desenrollar aquí?". Si una llamada matemática `Float32` comptime falla al plegarse en GPU, reporta un issue en lugar de cambiar silenciosamente el dtype.

Mantén las dimensiones comptime estáticas hasta dentro de los layouts. Las heurísticas de dispatch leen `static_shape`; pasar un valor comptime como un `Int` runtime lo borra y enruta silenciosamente a una ruta más lenta.

```mojo
# INCORRECTO: N es comptime, pero c.static_shape[1] == -1
var c = TileTensor(ptr, row_major((M, N)))
# CORRECTO
var c = TileTensor(ptr, row_major((M, Idx[N])))
```

## 7. No uses `rebind` a menos que los tipos ya coincidan

`rebind` es una promesa en tiempo de compilación de que dos tipos son idénticos tras la elaboración, no un cast. Intenta eliminar cada `rebind` que añadas o toques; mantenlo solo si el código deja de compilar sin él. Para reinterpretar un puntero, usa `ptr.unsafe_bitcast[T]()`; para convertir un valor `SIMD`, usa `x.cast[DType]()`.

```mojo
# INCORRECTO: rebindea un tipo consigo mismo
p.init_pointee_copy(rebind[StrideType](StrideType()))
# CORRECTO
p.init_pointee_copy(StrideType())

# INCORRECTO: puentea diferentes layouts de TileTensor; la Coord almacenada da forma al
# ABI, así que row_major[4, 4]() y row_major((Idx[4], 4)) difieren en tamaño
rebind[TileTensor[dtype, LayoutB, origin]](tile_a)
# CORRECTO: construye el tile con el layout que espera el consumidor

# INCORRECTO: deletrea params, luego rebind para que la inferencia funcione
# CORRECTO: pasa tuplas/valores directamente y deja que los parámetros se infieran
```

- Tras una migración, comprueba si los rebinds antiguos siguen siendo necesarios.
- Legítimos: `rebind[IndexList[rank]](x.canonicalize())` (válido solo tras `canonicalize()`), reconciliación de ancho/dtype `SIMD` dentro de lambdas epílogo, y desajustes nominales en límites de retorno.
- Usa un helper de coerción existente (p. ej. `_coerce_dynamic[T]`) en lugar de repetir `rebind[T](Scalar[...](...))`.
- Para una restricción que el compilador no puede probar, usa una cláusula `where` o `comptime assert`, no un rebind que oculte el desajuste. Una cláusula `where` empuja la comprobación hacia el llamador (capturada por el LSP, pero los llamadores genéricos deben repetirla); un `comptime assert` la empuja hacia abajo en el cuerpo (aún capturada, solo en elaboración). Usa `where` para APIs llamadas mayormente con tipos concretos (`UInt8(1) in (1, 2, 3)` requiriendo `T in Self.Ts`), y `comptime assert` para APIs destinadas a contextos genéricos, donde una cláusula `where` forzaría a cada llamador a repetir la restricción.
- Más de un rebind por función, o uno que no puedas justificar en una frase, es una bandera roja.

Lo mismo aplica a los orígenes: nunca castees a un origen-any (`.as_unsafe_any_origin()`, `unsafe_origin_cast[MutAnyOrigin]`) para alinear tipos (ver §2), y usa `TileTensor.as_imm()` en lugar de sobrescribir `mut=False`.

## 8. TileTensor sobre punteros crudos

Los kernels usan TileTensor, indexado por coordenadas y sintaxis de slice en lugar de offsets de puntero planos. El acceso directo a punteros era un workaround para los precios de rendimiento de los tipos de tensor anteriores (llevaban bytes muertos); un TileTensor totalmente estático tiene el mismo ABI que un puntero, así que indexa el tensor directamente.

```mojo
# INCORRECTO                          # CORRECTO
out.ptr[row * N + col] = v            out[row, col] = v
src.slice(...)                        src[:h, :w]
```

No indexes punteros crudos ni calcules offsets desde strides en kernels. Algunos aceleradores no exponen punteros crudos (sus tensores están respaldados por un memref), por lo que `ptr[offset]` y la matemática escrita a mano `i * stride + j` no portan a ellos. Deja que TileTensor posea el layout: indéxalo por coordenada, y usa `tile`, `vectorize` y `distribute` para sub-vistas en lugar de aritmética de punteros.

```mojo
# INCORRECTO
var p = t.unsafe_ptr()
p[row * row_stride + col] = v
var tile_ptr = p + (tm * BM) * N + tn * BN
# CORRECTO
t[row, col] = v
var tile = t.tile[BM, BN](tm, tn)
```

No uses `TileTensor.ptr`. Cuando necesites el puntero, llama a `TileTensor.unsafe_ptr()`, y solo cuando sepas que el tensor está respaldado por un puntero (no, por ejemplo, un memref).

Los usos restantes de `raw_load`/`raw_store` necesitan un issue de seguimiento.

## 9. Simplifica el flujo de control; elimina duplicación

- Retorna temprano en lugar de anidar `if/else`; no `else` después de `return`.
- **Usa `guard` (1.3) para salidas tempranas con bindings**: si el caso vacío sale y el resto del bloque usa el payload, `guard case .some(x) = opt else: <exit>` mantiene el camino normal plano (indentación exterior). Prefiérelo sobre `match` cuyo brazo `.none` solo sale, sobre `if case ... else: <exit>`, y sobre `if not opt: <exit>` seguido de `.value()`. Prefiérelo también sobre `if cond: ... else: <exit>` para condiciones booleanas simples.
- Usa `clamp(x, lo, hi)` sobre llamadas min/max anidadas, en lugar de `min(max(x, lo), hi)` o `min(x, max(lo, hi))`.
- Itera colecciones directamente (`for d in dtypes:`), no por índice.
- Inicia acumuladores en su identidad (`accum = 0`) en lugar de pelar la primera iteración.
- Deriva listas de existentes (`float_dtypes.join(integer_dtypes)`).
- Eleva bloques repetidos a un helper o alias `comptime`.
- Retorna una `Tuple` de un helper en lugar de hacer que los llamadores hagan aritmética de offset `+1, +2`; empaqueta args de kernel escalar en un `Array` y buffer en lugar de varios buffers o `Pointer`s falsos.
- Prefiere t-strings sobre concatenación de strings:

  ```mojo
  # INCORRECTO
  "expected " + String(expected_dtype) + " but got " + String(actual_dtype)
  # CORRECTO
  t"expected {expected_dtype} but got {actual_dtype}"
  ```

- **`guard` vs `if case`**: `guard` cuando la ausencia es un early-exit; `if case` cuando el payload se usa solo si está presente y luego se continúa de cualquier manera.

```mojo
# INCORRECTO — else tras return / anidamiento
if not ready:
    return
process()

# CORRECTO — guard para early exit
guard ready else:
    return
process()

# INCORRECTO — guard-luego-unwrap con Optional
if not opt:
    return -1
use(opt.value())

# CORRECTO — guard case bindea y sale; el resto es el camino normal
guard case .some(x) = opt else:
    return -1
use(x)
```

## 10. Pattern matching: `match` sobre cadenas `elif`

`match` (1.2), `comptime match` (1.2), `if case`/`while case` (1.2), `guard`/`comptime guard` (1.3) están estabilizados. Cuando varios casos despachan sobre un sujeto, un `match` reemplaza la cadena `elif`. Cuando los brazos tocan expresiones no relacionadas, mantén `if`/`elif`. Dos condiciones de seguridad antes de reescribir: `match` evalúa su sujeto **una vez** y cada caso ve esa instantánea, por lo que una escalera cuyos brazos re-evalúan o mutan el sujeto entre tests no es equivalente; y un `comptime match` es la forma para especialización driven-by-parámetros — un `match` runtime sobre parámetros compila ambos lados de cada brazo.

```mojo
# INCORRECTO: escalera elif sobre un sujeto
if dtype == .float32:
    return 1
elif dtype == .float16 or dtype == .bfloat16:
    return 2
else:
    return 3

# CORRECTO
match dtype:
    case .float32:
        return 1
    case .float16 | .bfloat16:
        return 2
    case _:
        return 3
```

El sujeto se evalúa una vez; los casos se prueban en orden. Para un sujeto parámetro, `comptime match` garantiza dispatch en tiempo de compilación y vincula nombres como parámetros (no `var`/`ref` allí — son insignificantes y rechazados). Dos reglas duras para la forma comptime: el sujeto debe ser un valor en tiempo de compilación (un parámetro o expresión comptime — `comptime match` sobre un argumento runtime es "cannot use a dynamic value in 'match' subject"; usa un `match` runtime ahí), y los guards también deben ser evaluables en tiempo de compilación.

```mojo
comptime match (m, n, k):
    case (16, 16, 16):
        ...                      # path hand-tuned 16³
    case (mt, nt, kt) if mt * nt <= 256:
        ...                      # tamaños limitados usables como parámetros
    case _:
        ...
```

La forma de kernel más común es un dispatch `dtype` (parámetro) o valor-enum (`X.tag`). La reescritura mecánica — brazos `.NAME` para un parámetro `DType`, brazos `== value` para un tag `Int`:

```mojo
# INCORRECTO                                          # CORRECTO
comptime if dtype == .float32:                        comptime match dtype:
    path_f32()                                            case .float32:
elif dtype == .float16 or dtype == .bfloat16:                  path_f32()
    path_f16()                                    case .float16 | .bfloat16:
else:                                                  path_f16()
    comptime assert False, "unsupported"          case _:
                                                      comptime assert False, (
                                                          t"unsupported {dtype}"
                                                      )
```

### `enum` y `union` (1.3): tipos de primera clase para pattern matching

`enum` y `union` son **palabras clave** en 1.3. Usa `enum` para un conjunto fijo de casos con nombre sin payload; `union` cuando cada caso puede llevar datos:

```mojo
# enum cerrado: casos sin payload
enum Level(Writable):
    case low
    case high

def describe(level: Level) -> String:
    match level:
        case .low:
            return "low"
        case .high:
            return "high"

# union: casos con payload
union Shape(Copyable):
    case empty()
    case rect(Int, Int)

def area(shape: Shape) -> Int:
    match shape:
        case .rect(w, h):
            return w * h
        case .empty():
            return 0
```

No los uses como identificadores (variable, parámetro, campo, caso, keyword arg, función libre, módulo); un método sí puede llamarse `enum` o `union` (como `Set.union()`). Lo que desugariza es **inestable**: traits `__Enum`/`__Union`/`EnumLike`, miembros generados y layout pueden cambiar.

### Structs disfrazados de Enum: `EnumLike` para enums abiertos

Cuando un match despacha sobre un struct cuyos casos lógicos son constantes `comptime Self(...)` **y** pueden existir valores de respaldo sin nombre (p. ej. un sentinel `-1` "unsupported"), confórmalo a `EnumLike` y usa brazos `.CASE`: dispatch por discriminante en lugar de `__eq__` del struct, más diagnósticos de match exhaustivo. Para un enum cerrado simple, usa el keyword `enum` de 1.3.

`EnumLike` (1.3) se movió a `std.builtin._enum` y salió del prelude:

```mojo
from std.builtin._enum import EnumLike
```

Miembros del contrato:

|Miembro|Contrato|
|---|---|
|`_enum_case_names`|`ParameterList.Of[...].values`: nombres constantes en orden de índice de caso.|
|`_enum_case_types`|Valores `TypeList` en el mismo orden: una `Tuple` de los tipos de payload de cada caso, `Tuple[]` para casos sin payload.|
|`_get_enum_discriminant(self) -> Int`|Mapea el valor de respaldo a su índice de caso.|
|`_unsafe_get_enum_payload[id: Int](ref self)`|Devuelve `ref[self] TypeList[Trait=AnyType, Self._enum_case_types]()[id]`; enums sin payload `comptime assert False`.|

Si pueden existir valores de respaldo sin nombre, establece `comptime _enum_is_exhaustive = False` y mantén `case _`. Para structs respaldados por string, mapea strings a índices de caso en `_get_enum_discriminant` (un `match self.name:` runtime está bien); `_enum_case_names` lista los **nombres constantes**, no las strings de respaldo. Conformances in-tree: `TuningGroup`, `FlashAttentionAlgorithm`, `GEMMKind`, `UMMAKind`, `MaskName`. Los structs que conforman a `EnumLike` en stdlib (`FastMathFlag`, `TestResult`) lo hacen desde 1.2.

```mojo
from std.builtin._enum import EnumLike

# INCORRECTO — Kind es un struct con constantes FIRST/SECOND pero sin EnumLike
if kind == Kind.FIRST:
    return 10
elif kind == Kind.SECOND:
    return 20
else:
    return -1

# CORRECTO — valores de respaldo sin nombre permanecen posibles
@fieldwise_init
struct Kind(EnumLike, TrivialRegisterPassable):
    var value: Int32
    comptime FIRST = Self(0)
    comptime SECOND = Self(1)
    comptime _enum_is_exhaustive = False
    comptime _enum_case_names = ParameterList.Of[
        "FIRST".value, "SECOND".value
    ].values
    comptime _enum_case_types = TypeList.Splat[2, Tuple[]].values

    def _get_enum_discriminant(self) -> Int:
        return Int(self.value)

    def _unsafe_get_enum_payload[
        id: Int
    ](ref self) -> ref[self] TypeList[
        Trait=AnyType, Self._enum_case_types
    ]()[id]:
        comptime assert False, "Kind no tiene payload"

def classify(kind: Kind) -> Int:
    match kind:
        case .FIRST:
            return 10
        case .SECOND:
            return 20
        case _:
            return -1
```

### Formas de patrón

```mojo
match x:
    case 0 | 1 | 2:              # literales + patrones-or
    case == expected:            # compara contra un valor/expresión; ver abajo
    case == (expected + 1):
    case n if n < 0:             # guard; nunca cuenta hacia exhaustividad
    case (0, y):                 # tuplas, anidadas arbitrariamente
    case Point(x=x, y=0):        # campos de struct por nombre
    case {x=0, y=0}:             # campos tipados-sujeto por nombre
    case == {1, offset=2}:       # compara contra un valor de lista-inicializadora
    case (0, var x) | (var x, 1):# patrón-or: mismos nombres vinculados en cada
                                 #   alternativa (casos sin payload no vinculan nada)
    case .some(0):               # Optional con payload literal
    case .some(ref v):           # ref en un payload mutable escribe de vuelta
    case var y:                  # owned, mutable: un binding sin guard mueve
                                 #   un sujeto rvalue, sino copia; nombre desnudo
                                 #   es imm
    case 0 as n:                 # vincula todo el sujeto tras testearlo
    case _:                      # wildcard; irrefutable, cierra el match
```

**Bindings `var` en patrones (1.3):** un binding `var` en un patrón permite extraer un payload no-`Movable` de un enum/tuple rvalue sin copia:

```mojo
match opt:
    case .some(var value):
        use(value)   # sin copia, incluso si el payload no es Movable

if case (var x, var y) = pair:
    ...
```

También `var (x, y) = (a^, b^)` para desempaquetar tuplas de valores no copiables transferidos (1.3).

### `== expr` — cuando un brazo lo necesita

Usa la ortografía nativa del brazo cuando compara por sí solo; añade `==` solo donde la gramática lo requiere. Matriz verificada por el compilador:

| Brazo                                   | ¿Compara solo? | Notas |
|-----------------------------------------|----------------|-------|
| `case 1:` / `case "a":` / `case True:`  | sí             | `== 1:` **avisa "redundant"** |
| `case -1:` / `case -0.5:` (literal negativo) | sí         | `== -1:` **avisa "redundant"** |
| `case {1, 2}:` (lista inicializadora)   | no — error     | nombra los campos del sujeto, como `case {x=1, y=2}:` |
| `case .some(0):` / `case DType.int32:` / `case _Ops.BARRIER.value:` | sí | tags enum y cualquier ruta dotted comparan; no `==` |
| `case LOAD_DRAM:` (nombre desnudo)      | **vincula**    | incluso un alias comptime — sombrea silenciosamente, brazos posteriores avisan inalcanzable; escribe `case == LOAD_DRAM:` |
| `case e + 1:` / `case a[i]:` / llamadas | no — error     | escribe `case == (e + 1):` |
| `case == None:`                         | —              | `None` no es un literal plano; `==` requerido |

La regla: **una ruta dotted o caso enum compara; un nombre desnudo vincula; todo lo demás necesita `==`**. Recurre dentro de payloads (`.some(expected)` vincula; `.some(== expected)` compara).

```mojo
# INCORRECTO: vincula x a un nuevo nombre W; no compara
match x:
    case W:
    case _:

# CORRECTO — == solo donde se requiere
match x:
    case == W:                    # nombre desnudo: == requerido
    case _Ops.BARRIER.value:      # ruta dotted: no ==
    case == (expected + 1):       # expresión: == requerido
    case _:
```

Los tipos son valores comptime, así que `comptime match T` con brazos `== Type` es el "type switch". No `is` — `==` es identidad de tipo en Mojo:

```mojo
comptime match type_of(x):       # builtin es `type_of`; `typeof` no parsea
    case == Float32 | == Float64:
        ...
    case _:
        ...

# Para una única pregunta de tipo, comptime if lee mejor:
comptime if type_of(x) == Float32:
    ...
```

No puedes elevar alternativas `==` a un set compartido (`== FPTypes` compara contra el valor del set) ni poner predicados dentro de patrones — deletrea cada `== T`, y mueve preguntas de trait a un guard sobre el valor *dtype* (`case dt if dt.is_floating_point():` — un *tipo* vinculado no tiene tal método) o un `comptime if` plano.

### Exhaustividad y advertencias

El compilador avisa sobre sujetos `EnumLike` no exhaustivos (incl. `Bool` y tuplas de esos), sobre casos duplicados y sobre brazos inalcanzables. Los guards nunca contribuyen cobertura, así que un `case _ if cond:` **no** es un catch-all. En kernels, prefiere un match exhaustivo con un `case _:` que haga `comptime assert`, así un nuevo valor enum falla en build time, no en producción:

```mojo
comptime match dtype:
    case .float32 | .float64:
        ...
    case _:
        comptime assert False, t"unsupported dtype {dtype}"
```

Una vez que cada caso de un match runtime está cubierto, un `case _:` trailing avisa inalcanzable — elimínalo. Enums abiertos (`_enum_is_exhaustive = False`) aún necesitan `case _`; cubrir los casos conocidos no cierra un set abierto. Un `match` sin catch-all sobre literales o sobre un `EnumLike` abierto emite warning (1.3): sugiere un `case _`.

El modelo de cobertura (qué cuenta como "cubierto"):

| Sujeto / patrón                            | Comportamiento de cobertura |
|--------------------------------------------|-----------------------------|
| `case _` o binding desnudo                 | irrefutable — cierra todo el espacio |
| `case X if cond:` (cualquier guard)        | nunca cuenta hacia cobertura |
| `case .some(0):`                           | no cubre `some` (payload refinado) |
| `case .some(_):`                           | cubre `some` |
| `case (True, True):` en `Bool × Bool`      | cubre la combinación uno; `(False, False)` junto a él aún deja dos celdas abiertas — la cobertura es por-combinación, no por-campo |
| enum abierto (`_enum_is_exhaustive = False`) | casos conocidos nunca cierran el set; `case _` permanece alcanzable |
| Literales `Int`/`String`                   | duplicados avisan, pero no hay requisito de exhaustividad |

"No warning" no es prueba de dispatch exhaustivo o no redundante: duplicados de payload refinado y literales de tipo abierto anidado no son diagnosticados, y la identidad literal se basa en la ortografía (`4` vs `0x4` son claves diferentes).

### `if case` / `guard case` / `while case` / `or_else`

Desenvuelve un `Optional` o `OptionalReg` con pattern matching o `or_else`, no con `.value()` o `.unsafe_value()`, dondequiera que un patrón pueda expresar el código. Elige por forma, en orden:

- **Fallback a un default** → `opt.or_else(default)`. Una expresión, sin branch: `var global_rank = my_rank.or_else(Int(ctx.device().id))`. Funciona en Optionals runtime y comptime por igual. Esto reemplaza el ternario `opt.value() if opt else default` y la danza de dos líneas default-luego-sobrescribir. `or_else` evalúa `default` eagerly, así que mantén un branch cuando calcularlo sea costoso o lance excepciones.
- **El caso vacío deja el scope** (`return`, `raise`, `continue`, `break`, `abort()`) y el resto del bloque usa el payload → `guard case .some(x) = opt else: <exit>` (1.3). El binding permanece en scope después de la sentencia, así que el path normal permanece en la indentación exterior. Prefiérelo sobre un `match` cuyo brazo `.none` solo sale, sobre `if case ... else: <exit>`, y sobre `if not opt: <exit>` seguido de `.value()`.
- **Branch por presencia** (usa el payload solo cuando existe, luego continúa de cualquier manera) → `if case .some(x) = opt:`. El patrón es el guard y el binding.
- **Dispatch por la forma del payload** (múltiples casos, o ambos lados hacen trabajo y continúan) → `match opt: case .some(x): ... case .none: ...`.
- **Presencia garantizada por construcción** (ausencia es un bug del llamador) → `guard case .some(x) = opt else: abort("<por qué no puede estar vacío>")`, así la invariante se nombra donde se confía en ella.

```mojo
# INCORRECTO: guard-luego-unwrap
var global_rank = my_rank.value() if my_rank else Int(ctx.device().id)

# CORRECTO: fallback es una expresión
var global_rank = my_rank.or_else(Int(ctx.device().id))
```

Para la forma branch-on-presence, `if case pattern = value:` evalúa el valor una vez, testa un patrón y vincula nombres para ese bloque sólo; el fallo cae al siguiente `elif`/`else`. El patrón es tanto el guard como el binding, así que desenvuelve un `Optional` sin la danza guard `is not None` / `Bool(opt)` + `.value()`:

```mojo
# INCORRECTO: guard-luego-unwrap
if sink_weight is not None:
    sink_logit = sink_weight.value()

var stored = get_global_or_null(key)
if not stored or Int(stored.value()) != Int(record):
    raise Error("missing")

# CORRECTO: el patrón ES el guard; el payload vincula inline
if case .some(w) = sink_weight:
    sink_logit = w

match get_global_or_null(key):         # ausente O mismatched aún lanza
    case .some(s) if Int(s) == Int(record):
        use(s)
    case _:
        raise Error("missing")

while case .some(item) = get_next():   # consume mientras yield
    process(item)
```

Para la forma early-exit, `guard case` (1.3) mantiene el path normal plano:

```mojo
# INCORRECTO: el resto de la función anida bajo .some
match _memmem(haystack, needle):
    case .some(loc):
        return Int(loc) - Int(self.unsafe_ptr())
    case .none:
        return -1

# INCORRECTO: check, luego unwrap
var ptr = handle.get_symbol[NoneType](cstr_name=name)
if not ptr:
    raise Error(t"symbol not found: {name}")
return _DLCallable(ptr.unsafe_value())

# CORRECTO — guard case: binding en scope, camino normal sin anidar
guard case .some(loc) = _memmem(haystack, needle) else:
    return -1
return Int(loc) - Int(self.unsafe_ptr())

# CORRECTO — guard case con raise
guard case .some(ptr) = handle.get_symbol[NoneType](cstr_name=name) else:
    raise Error(t"symbol not found: {name}")
return _DLCallable(ptr)
```

Desestructura un payload de tupla en el patrón, no en el cuerpo:

```mojo
# INCORRECTO: vincula la tupla, luego desempaquetarla
var pair_opt = lookup(key) # Optional[Tuple[Int, List[Int]]]
if case .some(pair) = pair_opt:
    var index: Int
    index, ref nums = pair
    use(index, nums)

# CORRECTO
if case .some((index, nums)) = lookup(key):
    use(index, nums)
```

`if case` se compone con la disciplina del brazo else: un unwrap en una rama de una cadena condicional más grande permanece legible como `if case .some(x) = opt: ... elif <other cond>: ...`. Prefiérelo incluso cuando el guard es `comptime` (`comptime if case .some(fn) = wrapper:`).

Todos estos se componen con `comptime` — los parámetros se vinculan como parámetros, y `comptime guard case .some(v) = param else:` mantiene `v` vinculado para el resto del bloque:

```mojo
comptime if case == Int = T:
    ...
elif case == String = T:
    ...
else:
    ...
```

Un binding de patrón-or debe vincular el mismo nombre compatiblemente en cada alternativa; `ref` vincula una referencia a whichever element matched, y mantiene la mutabilidad del sujeto:

```mojo
match point:
    case (2, ref x) | (ref x, 3):
        use(x)                  # x referencia point[1] o point[0]
    case _:
        ...
```

### `find`/`rfind` con pattern matching (1.3)

`find()` y `rfind()` devuelven `Optional[Int]`. Usa `in` para membresía y `if case .some(...)` para extraer la posición:

```mojo
# INCORRECTO — semántica rota silenciosa en 1.3
if line.find("=") == -1: ...
if line.find("="): ...

# CORRECTO
if "=" not in line:
    return
if case .some(eq) = line.find("="):
    print(line[byte=:eq])

# CORRECTO — guard para early exit sobre ausencia
guard case .some(eq) = line.find("=") else:
    return -1
use(eq)
```

`find() >= 0` ya no compila (bien); pero si el resultado se guardó en variable y se compara después, puede compilar con semántica distinta. Busca `== -1`, `!= -1`, `>= 0` sobre resultados de `find`/`rfind` en todo el código.

### Checks de revisión

- Una cadena de 2+ brazos `elif x == ...` sobre un sujeto se convierte en un `match` — a menos que los brazos re-evalúen o muten el sujeto entre tests; `match` toma una instantánea del sujeto una vez.
- Cadenas `elif` sobre expresiones no relacionadas permanecen `if`/`elif`. Sujetos parámetro toman `comptime match`.
- Un `match` sobre un `Optional` cuyo brazo `.none` solo sale, `if case ... else: <exit>`, y `if not opt: <exit>` seguido de `.value()` todos se convierten en `guard case`.
- Un binding `.some(t)` cuya tupla se desempaqueta en el cuerpo se convierte en `.some((a, b))`.
- Un nombre desnudo en un patrón vincula; si se pretendía una comparación, usa `== name` (excepto casos enum: `case Color.red:` / `case .red:`).
- Casos guarded no cuentan hacia exhaustividad; falta de *cobertura* avisa (un match cubierto con `case _:` trailing avisa inalcanzable en su lugar).
- Bindings `ref` necesitan un origen de memoria — `case ref y:` sobre un sujeto register-passable es un error; úsalo dentro de tuplas o payloads enum mutables.
- Para un enum cerrado simple, usa el keyword `enum` (1.3); para un enum abierto con backings sin nombre, confórmalo a `EnumLike` (`std.builtin._enum`).
- Un `match` sin `case _` sobre literales o `EnumLike` abierto emite warning: añade `case _` o cubre el espacio.
- `s.find(x) == -1`, `!= -1`, `>= 0`, `if s.find(x):` son **errores idiomáticos** en 1.3: usa `in` o `if case .some(...) = s.find(x)`.

## 11. Naming

- Sin vendor o clase de dispositivo en APIs genéricas (`CompilationTarget(MI355X)`, no una variante prefijada `gpu_`).
- Acrónimos en mayúsculas: `TMem`, no `Tmem`.
- No sombrear builtins (`min_value`, no `min`).
- Descriptivo sobre críptico (`tA`, `tR` son marcados).
- Declara siempre locales con `var`.
- **Convenciones de nombres de stdlib (1.3):** minúsculas para miembros de tipo, no `MAX`/`MIN`:
  - `Int.max`, `UInt8.min`, `Float32.max_finite` (no `Int.MAX`, `UInt8.MIN`, `Float32.MAX_FINITE`)
  - `AddressSpace.shared` (no `AddressSpace.SHARED`)
  - `Ordering.sequential` (no `Ordering.SEQUENTIAL`)
  - `TypeList.Of`, `TypeList.Tabulate`, `TypeList.Splat` (no `of`, `Tabulate`, `Splat` en minúscula para `of`)
  - `reflect[T].Field["x"]` (no `reflect[T].field["x"]`)
  - `Optional.some`/`.none` (no `.Some`/`.None`)
  - `ParameterList.length` (no `ParameterList.size`)
  - `is_trivially_copyable[T]`/`is_trivially_movable[T]`/`is_trivially_deinitable[T]` (no `IsTriviallyCopyable[T]`)
  - `String.is_ascii_whitespace()` (no `String.isspace()`)
  - `String.capacity_bytes()`/`String.reserve_bytes()` (no `String.capacity()`/`String.reserve()`)
  - `Layout.length` (no `Layout.count`)
- `EnumLike` conformances usan nombres de caso en minúscula o como se declaren en `_enum_case_names`; los brazos de match usan `.case` sin calificar cuando el tipo se conoce.

## 12. Diseño de API

- `Optional[T]` en lugar de defaults sentinel (1.3: `find()`/`rfind()` devuelven `Optional[Int]`, no `-1`; `ord()`/`Codepoint(s)` lanzan en vez de devolver sentinela). Un `Optional[T]` comunica ausencia; un `-1` no.
- Un único entry point genérico (`is[NVIDIA_GPU]()`) sobre un conjunto creciente de métodos `is_xyz()`.
- Toma `StringSpan`/`Span`/`Iterable` en lugar de tipos propietarios.
- Nunca aceptes un argumento e ignóralo silenciosamente en algunos targets.
- Mantén funciones avanzadas, de bajo nivel fuera de exports de módulo.
- Para `call_location()`, usa un wrapper thin `@inline(.always)` que forward la location a un `_impl` `@inline(.never)`.
- Usa resultados nombrados con `rebind[type_of(out)](x)` en lugar de redeclarar un tipo de retorno largo (solo cuando el rebind sea otherwise required).
- **Errores (1.3):** usa `IOError`/`IOErrorKind` para errores de E/S (`kind()` devuelve `.not_found`, `.connection_reset`, `invalid_data`, etc.), no `Error` genérico. Las funciones que lanzan deben marcarse `raises` (o `raises T`). Múltiples `except` tipados + un `except as e` final para catch-all.
- **Enums (1.3):** usa `enum` para un conjunto cerrado de casos sin payload; `union` para casos con datos; `EnumLike` struct solo cuando el respaldo puede tener valores sin nombre (enum abierto).
- **Ownership (1.3):** `FileHandle` no es `Defaultable` y `close()` consume (`f^.close()`); usa `Optional[FileHandle]`. `FileDescriptor` es linear: `close()` explícito. `BorrowedFileDescriptor` para vistas no propietarias.

## 13. Invariantes y hechos de hardware

- Query constants (`WARP_SIZE`, límites de dispositivo); no hardcodees `32` o `128`.
- Establece suposiciones de shape y config con `comptime assert` / `debug_assert`; no elimines checks de bounds existentes.
- En tests, usa sentinels `NaN`/`Inf`, no números mágicos arbitrarios, y usa longitudes prime y que atraviesen tiles (`13`, `63`/`64`/`65`) para que corra el código de masking y tail.
- Una fix de write out-of-bounds necesita una guard band después de la salida, rellenada con un valor que el kernel no pueda producir y checked afterwards; comparar elementos in-range no puede ver el overrun.
- Device graph capture replays las elecciones del host, así que el código host no debe pick un kernel o sizear un grid desde valores per-request o desde datos de dispositivo copiados de vuelta al host, y debe manejar lanzamiento warmup `M == 0`.
- Declara `MAX_THREADS_PER_BLOCK_METADATA` para coincidir con el block size real.

## 14. Escribe kernels portables; gatea solo lo vendor-specific

Especializar un kernel para un vendor está bien cuando usa hardware de ese vendor (TMA, WGMMA, tcgen05 en NVIDIA; MFMA, waits `lgkmcnt` en AMD; inline asm). Un kernel construido solo desde primitivas genéricas (`thread_idx`, `block_dim`, `barrier`, `warp.sum`, `WARP_SIZE`, shared memory, TileTensor) no es específico del vendor en el que fue escrito, así que no lo gatees ni a su test a ese vendor por defecto. Esto aplica en ambas direcciones: un kernel escrito y tuneado en AMD no es más AMD-only que uno escrito en NVIDIA sea NVIDIA-only.

```bzl
# INCORRECTO: kernel genérico, gateado al vendor en el que fue escrito
gpu_constraints = ["//:nvidia_gpu"],
gpu_constraints = ["//:amd_gpu"],
# CORRECTO: cualquier GPU (añade un select Apple `incompatible` solo si falla ahí)
gpu_constraints = ["//:has_gpu"],
```

- Antes de añadir un vendor gate, ejecuta el kernel en el otro vendor también (una dev box AMD MI300X/MI355X o NVIDIA H100/B200, o deja que el otro lane de CI lo ejecute). Si también tiene un path host, intenta droppear la constraint GPU completamente para que corra en cada acelerador.
- Al revisar, si un kernel vendor-gated no usa intrínsecos vendor, pregunta al autor que intente habilitarlo para todas las GPUs, o todos los aceleradores.
- Mantén la parte vendor-specific pequeña: pon el fast path detrás de `comptime if is_nvidia_gpu()` / `is_amd_gpu()` y mantén un fallback genérico, en lugar de gatear todo el kernel.
- No gatees optimizaciones genéricas en hardware. Cargas y stores vectorizados, `vectorize`, unrolling y tiles per-thread más anchos usualmente ayudan a cada vendor, así que aplícalos incondicionalmente y sizealos con `simd_width_of` en lugar de ponerlos detrás de `is_nvidia_gpu()` o `is_amd_gpu()`. Gatea uno solo si un benchmark muestra que regresa un vendor.
- Si realmente falla en otro vendor, gatealo con un `TODO(<ticket>)` nombrando el fallo (un intrínseco faltante o un gap numérico), no solo "NVIDIA only" o "AMD only".
- No hardcodees hechos de un vendor (warp size 32 vs 64, tamaño shared memory) en código genérico; ver §13.
- `CompilationTarget` (1.1/1.2) tiene `.is_nvidia_gpu()`, `.is_amd_gpu()`, `.is_apple_gpu()`, `.is_arm()`, `.is_x86()` (arquitectura, no SSE4), `.is_riscv()`, `.has_sse4()`, `.has_avx2()`. Usa `default_accelerator().is_nvidia_gpu()` (1.2) sobre `has_nvidia_gpu_accelerator()` (eliminado).

## 15. Hygiene

- Cada hack temporal o abuso de API obtiene un `TODO(<ticket>)` linkeando un issue filed.
- Mantén comentarios cortos: una línea o dos sobre *por qué*, nunca un párrafo. No expliques lo que el código muestra plainly; elimina comentarios que no añadan nada (`# (TileTensor-based)`).
- No commitees status de agente o design notes junto al source.
- Entradas de changelog describen el estado final, no pasos intermedios.

## 16. Buffers de heap: `List`, no `alloc`

Un buffer que posee una función es un `List`: se libera a sí mismo, checkea índices en CPU y sus views lo mantienen vivo. Marca cada nuevo `unsafe_alloc` / `unsafe_free`. Marca `alloc` + `dealloc` a menos que sea absolutamente necesario por performance y se requiera usar memoria no inicializada. Notablemente, en código de test o setup/verification de benchmark, un `List` es casi siempre la mejor opción.

Un tamaño fijo pequeño es un `Array`; el lado host de una copia de dispositivo puede ser un `HostBuffer`.

`alloc`, `Layout`, `dealloc` (1.3) están **fuera del prelude**: `from std.memory import Layout, alloc, dealloc`. `Layout` usa `length` (no `count`); `Layout[T, alignment=.of_bytes[64]()](length=n)` para alineación comptime.

```mojo
# INCORRECTO
var x = unsafe_alloc[Float32](n) # o "alloc(Layout)"
for i in range(n):
    x.unsafe_offset(i)[] = 0
f(x, n)
x.unsafe_free()
# CORRECTO
var x = List(length=n, fill=Float32(0))
f(x)  # toma un Span; pasa x.unsafe_ptr() donde una API necesita un puntero
```

- No zeroes un `List` a mano después de `fill=`, y no uses `unsafe_uninit_length`.
- Una lista cuyo último uso es una copia o launch asíncrono, o cuya dirección escapa untracked (`Int(ptr)`, un campo o cast de origen untracked), necesita `_ = list^` después del sync, con un comentario que dé la razón.
- En un path `alloc`, prefiere `into_managed()` sobre `unsafe_leak()` plus un `Allocation` rebuilt, y da a cada llamada `unsafe_` un comentario `# SAFETY:`.
- `List.insert()` comptime funciona (1.3); `List.shrink()` aborta con longitud negativa (1.3); `List` acepta elementos con origen mutable en `Dict`/`StringDict`/`Deque`/`LinkedList`/`List.insert()` (1.3).
- `Dict`/`Set` toman `HasherBuilder` (1.3), no `Hasher`. `Dict.keep_if(pred)` (1.3) elimina in place entradas donde el predicado devuelve False; el predicado recibe `(key, mut value)`.
```