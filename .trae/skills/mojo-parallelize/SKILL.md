---
name: "mojo-parallelize"
description: "Paralelismo de CPU en Mojo 1.3.0 con parallelize, sync_parallelize y parallelize_over_rows de max.algorithm. Úsala al escribir, revisar o migrar código Mojo que reparta trabajo entre cores."
metadata:
  author: Tuxedo Team
---

<!-- PAUTAS EDITORIALES
Capa de corrección para el conocimiento preentrenado sobre paralelismo en Mojo.
Cada línea cuesta contexto:
- Sé conciso. Tablas y código antes que prosa.
- No dupliques: lo que muestra un ejemplo no se explica además en un párrafo.
- Incluye solo lo que *difiera* de lo que generaría un modelo preentrenado.
- Compila cada ejemplo antes de añadirlo (la documentación oficial puede ir por detrás).
-->

## Dónde está y cómo se instala

`parallelize` **no está en la stdlib** desde MAX 26.5 (Mojo 1.0): vive en el paquete MAX.

```bash
pip install mojo==1.3.0 max-core==26.7.0
```

| Import | Módulo |
|--------|--------|
| `parallelize`, `sync_parallelize`, `parallelize_over_rows` | `max.algorithm` |
| `vectorize` | `std.algorithm` |
| `initialize_runtime`, `parallelism_level` | `std.runtime` (no `std.runtime.asyncrt`, privado desde 1.1) |
| `num_physical_cores` | `std.sys` |
| `Atomic` | `std.atomic` (`Atomic[Int64]`, no `Atomic[DType.int64]`) |
| `BlockingSpinLock`, `BlockingScopedLock` | `std.utils.lock` |
| `simd_width_of` | `std.sys` |
| `min`, `max` (funciones libres) | `std.math` |

`from std.algorithm import parallelize` no compila. `parallelize_over_range` no existe.

`from max.gpu import ...` es el entry point de GPU (1.1+: `std.gpu` es privado). `parallelize` es CPU; para GPU usa `enqueue_function` y los tipos `max.gpu`.

## Firmas

| Función | Firma (sin `ctx: Optional[DeviceContext] = None`, que aceptan todas) | El closure |
|---------|-------|------------|
| `parallelize` | `(func, num_work_items)` o `(func, num_work_items, num_workers)` | `def(Int) -> None`: **no puede ser `raises`** |
| `sync_parallelize` | `(func, num_work_items)` | `def(Int) raises -> None` |
| `parallelize_over_rows` | `(func, shape, axis: Int, grain_size: Int)` | `def(Int, Int) -> None`: recibe `(inicio, fin)` |

Todas bloquean hasta terminar. Con `num_work_items == 0` no hacen nada.

`shape` en `parallelize_over_rows` acepta una **tupla** `(M, N)` o un `IndexList`; por idioma, pasa una tupla: `parallelize_over_rows(fill, (4, 2), 1, 1)` en vez de `parallelize_over_rows(fill, Index(4, 2), 1, 1)` (ver `idiomatic-mojo.md §5`).

**Errores**: ninguna propaga excepciones. Lo que lance un closure de `sync_parallelize` aborta el proceso, aunque la llamada esté dentro de `try`. Con `parallelize`, captura dentro del closure:

```mojo
from max.algorithm import parallelize

def validar(i: Int) raises:
    if i == 1:
        raise Error("fallo")

def main() raises:
    def worker(i: Int):
        try:
            validar(i)
        except e:
            print("tarea", i, e)

    parallelize(worker, 4)
```

## Captura de estado

Todo nombre exterior que use el closure necesita lista de captura; sin ella, error `Could not infer capture convention`. Las legacy closures (`@parameter`, `@__parameter`, `@__copy_capture`, `@__move_capture`, efecto `capturing`) están **eliminadas** en 1.3: el closure se pasa como valor runtime.

```mojo
from max.algorithm import parallelize

def main() raises:
    var data: List[Int] = [1, 2, 3, 4]
    var ptr = data.unsafe_ptr()

    def double(i: Int) {var ptr}:
        ptr[unsafe_offset=i] *= 2

    parallelize(double, len(data))
    print(data)  # [2, 4, 6, 8]
```

| Captura | Significado |
|---------|-------------|
| `{imm x}` / `{x}` | Referencia inmutable (ve el valor actual, no es una copia). Un puntero mutable capturado así permite escribir en el destino. |
| `{mut x}` | Referencia mutable; con varios workers, sincroniza. |
| `{var x}` | Copia propia. |
| `{var x^}` | Transfiere la propiedad al closure. Un closure con captura por valor `{var^}` es `Copyable` si todas sus capturas lo son (1.3). |

Estado compartido mutable:

```mojo
from max.algorithm import parallelize
from std.atomic import Atomic
from std.utils.lock import BlockingSpinLock, BlockingScopedLock

def main() raises:
    var atomico = Atomic[Int64](0)  # Atomic[Int64], no Atomic[DType.int64]
    var lock = BlockingSpinLock()
    var total = 0

    def add(i: Int) {mut atomico, mut lock, mut total}:
        _ = atomico.fetch_add(Int64(i))
        with BlockingScopedLock(lock):
            total += i

    parallelize(add, 100)
    print(atomico.load(), total)  # 4950 4950
```

`BlockingSpinLock` (1.3) es más rápido sin contención: adquirir el lock ya no asigna memoria y usa ordenaciones de memoria atómicas más débiles. API sin cambios.

## `parallelize_over_rows`

`axis` es la dimensión que **no** se reparte. Las demás se aplanan en un rango `[inicio, fin)`. Para repartir las filas de una matriz 2D, `axis=1`.

```mojo
from max.algorithm import parallelize_over_rows

def main() raises:
    var data = List[Int](length=8, fill=0)  # 4 filas x 2 columnas
    var ptr = data.unsafe_ptr()

    def fill(start: Int, end: Int) {var ptr}:
        for r in range(start, end):
            for c in range(2):
                ptr[unsafe_offset=r * 2 + c] = r

    parallelize_over_rows(fill, (4, 2), 1, 1)  # tupla, no Index(4, 2)
    print(data)  # [0, 0, 1, 1, 2, 2, 3, 3]
```

> **Trampa heredada:** los ejemplos de 1.1/1.2 pasan `Index(4, 2)`. En 1.3 sigue funcionando, pero el idioma es `(4, 2)`. `Index` solo para cuando lo necesites explícitamente.

## Combinar con SIMD

Un trozo por worker con `parallelize`; `vectorize` dentro de cada trozo.

```mojo
from max.algorithm import parallelize
from std.algorithm import vectorize
from std.math import min
from std.runtime import parallelism_level
from std.sys import simd_width_of

def main() raises:
    var n = 1003
    var data = List[Float32](length=n, fill=1.0)
    var ptr = data.unsafe_ptr()
    var tasks = parallelism_level()
    var chunk = (n + tasks - 1) // tasks

    def work(t: Int) {var ptr, var chunk, var n}:
        var start = t * chunk

        def scale[width: Int](i: Int) {var ptr, var start}:
            var p = ptr.unsafe_offset(start + i)
            p.unsafe_store(p.unsafe_load[width=width]() * 2)

        vectorize[simd_width_of[DType.float32]()](min(chunk, n - start), scale)

    parallelize(work, tasks)
    print(data[0], data[n - 1])  # 2.0 2.0
```

`SIMD` (1.1/1.2) vive en `std.simd`; si necesitas importarlo: `from std.simd import SIMD`. Los tipos del prelude no necesitan import. `simd_width_of` sigue en `std.sys`.

`min`/`max` son funciones libres, no métodos: `from std.math import min, max` (ver `idiomatic-mojo.md §1`). `ceildiv(n, tasks)` es preferible a `(n + tasks - 1) // tasks` (mismo archivo, §1).

## Biblioteca compartida

`initialize_runtime()` solo hace falta si no hay `main()` de Mojo (`mojo build --emit shared-lib`). Llámalo en cada función exportada:

```mojo
from max.algorithm import parallelize
from std.runtime import initialize_runtime

@export("fill_squares")
def fill_squares(data: Pointer[Int64, MutUntrackedOrigin], len: Int) abi("C"):
    initialize_runtime()

    def fill(i: Int) {var data}:
        data.unsafe_store(i, Int64(i * i))

    parallelize(fill, len)
```

El ejemplo equivalente de la documentación de `initialize_runtime` omite `{var data}` y no compila. `abi("C")` sigue funcionando; `abi(.c)` (1.3) es la forma preferida.

**1.3:** `external_call()` y `abi("C")` con ABI C se arreglaron para variádicos, promociones (`Float32` → `double`), structs vacíos, y structs que no caben en registros en x86-64 y arm64. Si exportas desde una shared-lib y consumes desde C, revisa que los tipos de argumento coincidan (especialmente `struct` de 1-4 bytes en macOS arm64 y `float` en variádicos).

## Anti-patrones

| No | Sí |
|----|----|
| `parallelize[func](n)` | `parallelize(func, n)` |
| `fn`, `alias` (eliminados en 1.1), `let` | `def`, `comptime`, `var` |
| `@parameter`, `@__parameter`, `@__copy_capture`, `@__move_capture`, efecto `capturing` (1.3) | lista de captura `{imm}`/`{mut x}`/`{var x}` |
| Closure `raises` en `parallelize` | `try`/`except` dentro del closure |
| `List[Int](1, 2, 3, 4)` | `var data: List[Int] = [1, 2, 3, 4]` |
| `ptr[i]` (eliminado en 1.3) | `ptr.unsafe_offset(i)[]` o `ptr[unsafe_offset=i]` |
| `p + i` (eliminado en 1.3) | `p.unsafe_offset(i)` |
| `p.load()` / `p.store(v)` (eliminado en 1.3) | `p.unsafe_load()` / `p.unsafe_store(v)` |
| `p.init_pointee_move(v)` / `init_pointee_copy(v)` (eliminado en 1.3) | `p.unsafe_write(v)` / `p.unsafe_write(copy=v)` |
| `UnsafePointer` (eliminado en 1.3) | `Pointer` |
| `MutUnsafePointer` / `ImmUnsafePointer` (eliminado en 1.3) | `MutPointer` / `ImmPointer` |
| `Atomic[DType.int64]` (eliminado en 1.1) | `Atomic[Int64]` |
| `Index(4, 2)` (idioma 1.3: tupla) | `(4, 2)` |
| `lambda i: ...` sin tipos o con sentencias | `def` con lista de captura |
| `async`/`await` (warning en 1.2+); `__async`/`__await` (inestables) | `parallelize` para CPU |
| `Int(block_idx.x)` (cast redundante) | `block_idx.x` (ya es `Int`; ver `idiomatic-mojo.md §3`) |
| `Span[Byte, origin_of(list)]` (interior origin, 1.3) | `Span[Byte, _]` o `type_of(Span(list))` |
| `s = "0" + s` (aliasing, 1.3) | `var padded = "0" + s; s = padded^` |
| `s.find(x) == -1`, `!= -1`, `>= 0`, `if s.find(x):` (semántica rota en 1.3) | `x in s`, `x not in s`, `if case .some(eq) = s.find(x)` |
| `String.capacity()` / `reserve()` (eliminado en 1.3) | `capacity_bytes()` / `reserve_bytes()` |
| `has_*_gpu_accelerator()` (eliminado en 1.2) | `default_accelerator().is_*_gpu()` o `CompilationTarget.is_*_gpu()` |
| `std.gpu` (privado desde 1.1) | `max.gpu` |
| `Layout(count=)` / `Layout.count()` (eliminado en 1.3) | `Layout(length=)` / `len(layout)` |
| `alloc[T](n)` (eliminado en 1.3) | `alloc(Layout[T](length=n))` o `unsafe_alloc[T](n)` |
| `p.free()` (eliminado en 1.3) | `dealloc(allocation^)` |
| `memmove()` (eliminado en 1.3) | `unsafe_memmove()` |
| `List.steal_data()` / `OwnedPointer.steal_data()` (eliminado en 1.3) | `unsafe_take_allocation()` |
| `std.builtin.simd` (eliminado en 1.2) | `std.simd` |
| `std.hashlib` (eliminado en 1.2) | `std.hash` |
| `@explicit_destroy("msg")` (deprecado en 1.3) | `not Deinitable else "msg"` o `Deinitable where cond else "msg"` |
| `__del__is_trivial` etc. (eliminado en 1.3) | `__unsafe_is_trivially_deinitable` etc. |
| `MaybeUninit` como `ImplicitlyCopyable` (1.3: `Copyable`) | `uninit.copy()` |

Heurística (mide en tu caso): no paralelices trabajo tan pequeño que el coste de repartirlo supere al cálculo. Para cargas por debajo de ~1000 elementos o con cálculo por elemento trivial, `vectorize` solo (sin `parallelize`) suele bastar.

## Notas de migración 1.2 → 1.3

| Cambio 1.3 | Impacto en este skill |
|------------|----------------------|
| `ptr[i]`, `p + i`, `p += i` eliminados | Ejemplos ya usan `ptr[unsafe_offset=...]`; verifica código propio |
| `alloc[T](n)` eliminado | Usa `List` donde puedas (`idiomatic-mojo.md §16`); si no, `alloc(Layout[T](length=n))` |
| `Layout.count` → `length` | `Layout[T](length=n)`, `len(layout)` |
| `Atomic[Int64]` correcto desde 1.1 | Sin cambios |
| `String.find` → `Optional[Int]` | No afecta a este skill, pero si validas rutas o nombres, usa `in` o pattern matching |
| `IOError`/`IOErrorKind` (1.3) | Si el worker lee/escribe ficheros y lanzas fuera del closure, maneja `IOError` con `kind()` |
| Interior origins | Un `Span` capturado o un `unsafe_ptr()` retenido a través de una mutación que reasigna ya no compila: no pases `Span` de un `List` a un worker si el worker muta el `List` (o usa `Span[_, _]` sin ligar y no lo retengas más allá de `append`) |
| `EnumLike` fuera del prelude | Si usas `EnumLike` en un struct del worker, `from std.builtin._enum import EnumLike` |
| `parallelize_over_rows` shape tupla | Prefiere `(4, 2)` sobre `Index(4, 2)` |
| Legacy closures eliminadas | Lista de captura `{...}` obligatoria; sin `@__parameter`/`@__copy_capture` |
| `guard` (1.3) | Útil para early exit dentro de un worker si el patrón bindea: `guard case .some(x) = opt else: return` |
| `except` múltiple (1.3) | Si el worker llama a funciones que lanzan `IOError` y otra cosa, `except IOError as e: ... except as e: ...` |
```