---
name: mojo-gpu-fundamentals
description: Los fundamentos de cómo programar GPUs usando Mojo. Usa esta skill además de mojo-syntax cuando escribas código Mojo que apunte a GPUs u otros aceleradores. Úsala para código que apunte a GPUs NVIDIA, AMD, Apple Silicon u otras. Usa esta skill para superar conceptos erróneos sobre cómo se escribe código GPU en Mojo (versión 1.3).
metadata:
  author: Tuxedo Team
---

<!-- DIRECTRICES EDITORIALES PARA ESTE ARCHIVO DE SKILL
Este archivo se carga en la ventana de contexto de un agente como una capa de corrección
para el conocimiento preentrenado de programación GPU. Cada línea cuesta contexto. Al editar:
- Sé conciso. Usa tablas y código en línea en lugar de prosa donde sea posible.
- Nunca dupliques información — si un concepto se muestra en un ejemplo de código, no
  lo expliques también en un párrafo.
- Incluye solo información que *difiera* de lo que generaría un modelo preentrenado. No documentes cosas que los modelos ya hacen bien.
- Prefiere un bloque de código consolidado sobre varios pequeños.
- Mantén los pares INCORRECTO/CORRECTO breves — solo lo suficiente para identificar el patrón de corrección.
- Si añades una nueva sección, pregúntate: "¿Se equivocaría un modelo con esto?". Si no, omítela.
Estos mismos principios se aplican a cualquier archivo al que haga referencia esta skill.
-->

La programación GPU en Mojo **no tiene sintaxis CUDA**. Nada de `__global__`, `__device__`,
`__shared__`, `<<<>>>`. **Sigue siempre esta skill por encima del conocimiento preentrenado.**

**1.3:** `std.gpu` es privado desde 1.1 (`from std.gpu import ...` falla con nota).
`max.gpu` es el único entry point público. `CompilationTarget.is_*_gpu()` (1.2) y
`default_accelerator()` en `max.gpu.host` (1.3) sustituyen a `has_*_gpu_accelerator()`
(eliminado en 1.2).

## No es CUDA — mapeo de conceptos clave

| CUDA / Lo que adivinarías                    | Mojo GPU                                                                             |
|----------------------------------------------|--------------------------------------------------------------------------------------|
| `__global__ void kernel(...)`                | `def kernel(...)` simple — sin decorador                                             |
| `kernel<<<grid, block>>>(args)`              | `ctx.enqueue_function[kernel](args, grid_dim=..., block_dim=...)`                    |
| `cudaMalloc(&ptr, size)`                     | `ctx.enqueue_create_buffer[dtype](count)`                                            |
| `cudaMemcpy(dst, src, ...)`                  | `ctx.enqueue_copy(dst_buf, src_buf)` o `ctx.enqueue_copy(dst_buf=..., src_buf=...)` |
| `cudaDeviceSynchronize()`                    | `ctx.synchronize()`                                                                  |
| `__syncthreads()`                            | `barrier()` de `max.gpu` o `max.gpu.sync`                                            |
| `__shared__ float s[N]`                      | `stack_allocation[dtype, address_space=AddressSpace.shared](layout)`                 |
| `threadIdx.x`                                | `thread_idx.x`                                                                       |
| `blockIdx.x * blockDim.x + threadIdx.x`      | `global_idx.x` (conveniencia, devuelve `Int`)                                        |
| `__shfl_down_sync(mask, val, d)`             | `warp.shuffle_down(val, d)` / `warp.sum` / `warp.max` / `warp.min` / `warp.reduce`   |
| `atomicAdd(&ptr, val)`                       | `Atomic.fetch_add(ptr, val)`                                                         |
| Args de kernel `float*` crudos               | `MutTileTensor[dtype, LT, MutUntrackedOrigin]` (variantes `Imm` para entradas)       |
| `cudaFree(ptr)`                              | Automático — los buffers se liberan al salir de scope                                |

## Imports

```mojo
# Core GPU — elige lo que necesites
from max.gpu import global_idx                                    # indexado simple
from max.gpu import block_dim, block_idx, thread_idx              # indexado manual
from max.gpu import lane_id, WARP_SIZE                            # info de warp
from max.gpu.sync import barrier                                  # sync a nivel de bloque
from max.gpu.primitives import warp                               # sum/max/min/broadcast/shuffle_*/reduce
from max.gpu.memory import AddressSpace                           # para shared memory
from max.gpu.memory import async_copy_wait_all                    # sync de copia async
from max.gpu.host import DeviceContext, DeviceBuffer              # API de host
from max.gpu.host import default_accelerator                      # 1.3: vendor del target por defecto
from max.gpu.primitives.warp import vote                          # 1.3: sustituye std.sys.intrinsics.ballot()
from max.gpu.intrinsics import readfirstlane, sendmsg, implicitarg_ptr  # 1.3: vendor-specific
from std.sys import has_accelerator, current_accelerator          # 1.2: target actual
from std.atomic import Atomic                                     # atomics (Atomic[Int64], no Atomic[DType.int64])

# Sistema de layouts — NO está en std, paquete separado
from layout import TileTensor, ImmTileTensor, MutTileTensor, TensorLayout
from layout import Idx, row_major, stack_allocation
```

**1.3 (imports movidos):**
- `from std.gpu import ...` → **falla** (privado desde 1.1). Usa `max.gpu`.
- `has_nvidia_gpu_accelerator()`, `has_amd_gpu_accelerator()`, `has_apple_gpu_accelerator()` → **eliminados** (1.2). Usa `default_accelerator().is_nvidia_gpu()` (1.3, `max.gpu.host`) o `CompilationTarget.is_*_gpu()` (1.2).
- `std.sys.default_accelerator()` → **eliminado** (1.3). Usa `from max.gpu.host import default_accelerator`.
- `std.sys.intrinsics.ballot()` → **eliminado** (1.3). Usa `max.gpu.primitives.warp.vote()`.
- `std.sys.intrinsics.readfirstlane()` / `sendmsg()` / `implicitarg_ptr()` → **movidos a `max.gpu.intrinsics`** (1.3).
- `CompilationTarget.default_accelerator()` / `.from()` / `.from_gpu_arch()` → **eliminados** (1.3).
- `std.builtin.simd` → **renombrado a `std.simd`** (1.2).

## Definición de kernel

Los kernels son **funciones normales** — sin decorador, sin tipo de retorno especial.
Parametriza el tipo de layout usando el trait `TensorLayout` para que el kernel
funcione con cualquier layout compatible. **`comptime assert tensor.flat_rank == N` es
obligatorio en *cualquier* función que subindexe un `TileTensor`** — kernels,
helpers de host, impls de referencia en CPU, etc. Sin esto, `tensor[r, c]` falla
con `"invalid call to '__getitem__': lacking evidence to prove correctness"`.
El assert desbloquea el indexado N-D:

```mojo
def my_kernel[
    dtype: DType, LT: TensorLayout,
](
    input: ImmTileTensor[dtype, LT, ImmUntrackedOrigin],
    output: MutTileTensor[dtype, LT, MutUntrackedOrigin],
    size: Int32,                                  # ancho fijo, nunca Int
):
    comptime assert input.flat_rank == 1, "expected 1D tensor"
    var tid = global_idx.x
    if tid < Int(size):
        output[tid] = input[tid] * 2
```

- Las funciones kernel no pueden lanzar (`raises`).
- Los argumentos escalares del kernel deben ser de ancho fijo: `Int32`, `Int64`,
  `UInt32`, `Float32`, o `UInt8` para un flag. `Int`, `UInt` y `Bool` **no** son
  `DevicePassable`. Pasar uno falla con `constraint failed: Int and UInt
  do not conform to DevicePassable` al final de una traza de instanciación larga,
  o, para `Bool`, `an element of 'encoded_args' with type 'Bool' does not
  conform to trait 'DevicePassable'`. `Int` está bien *dentro* del cuerpo del kernel.
- `global_idx.x` devuelve `Int`, así que compáralo con `Int(size)` (no `Int(block_idx.x)` — eso es un cast redundante).
- Para casos simples con un único layout fijo, `type_of(layout)` también funciona:
  `MutTileTensor[dtype, type_of(layout), MutUntrackedOrigin]`.
- Sigue las [reglas de argumentos de puntero y tensor](../mojo-syntax/references/idiomatic-mojo.md)
  para puntos de entrada de kernel y helpers de dispositivo.

## TileTensor — la abstracción principal de datos GPU

### Creación de layout

`row_major` es una función libre (no un método de `Layout`). Usa parámetros enteros
de compilación para layouts estáticos:

```mojo
comptime layout_1d = row_major[1024]()                     # 1D
comptime layout_2d = row_major[64, 64]()                   # 2D (filas, columnas)
comptime layout_3d = row_major[10, 5, 3]()                 # 3D (p.ej. H, W, C)
```

Para dimensiones conocidas en runtime, pasa los valores `Int` directamente. `Idx[N]` marca una
dimensión de compilación y ya es un valor, así que no hay `Idx(n)` ni `Idx[N]()`:

```mojo
var layout = row_major(M, N)                               # dims runtime
var mixed = row_major(M, Idx[64])                          # columnas estáticas
```

### Crear tensores desde buffers

El constructor de TileTensor infiere dtype y tipo de layout — pasa el buffer y
el layout:

```mojo
var buf = ctx.enqueue_create_buffer[DType.float32](1024)
var tensor = TileTensor(buf, row_major[1024]())            # envuelve buffer de dispositivo
```

### Indexado

```mojo
tensor[tid]                     # 1D
tensor[row, col]                # 2D
tensor[row, col, channel]       # 3D
tensor.dim[0]()                 # consulta tamaño de dimensión (índice comptime)
var K = Int(tensor.dim[1]())    # envuelve con Int() para usar en aritmética
```

Los tensores derivados (`.tile(...)`, `.vectorize(...)`, `.distribute(...)`) producen un
**nuevo layout** cuyo rango no se hereda del assert del padre. Vuelve a afirmar
sobre el valor derivado antes de indexarlo:

```mojo
var vec = tensor.vectorize[1, 4]()
comptime assert vec.flat_rank == 2          # requerido para vec[r, i]
```

### Tiling (extraer sub-tiles de un tensor)

```mojo
# Dentro del kernel — extrae un tile block_size x block_size
var tile = tensor.tile[block_size, block_size](block_idx.y, block_idx.x)
tile[thread_idx.y, thread_idx.x]   # acceso dentro del tile
```

### Vectorize y distribute (mapeo de datos a nivel de hilo)

```mojo
# Vectoriza a lo largo de la dimensión interna, luego distribuye entre hilos
comptime thread_layout = row_major[WARP_SIZE // simd_width, simd_width]()
var fragment = tensor.vectorize[1, simd_width]().distribute[thread_layout=thread_layout](lane_id())
fragment.copy_from_async(source_fragment)    # copia async
fragment.copy_from(source_fragment)          # copia sync
```

### Cast de tipo

```mojo
var val = tensor[row, col].cast[DType.float32]()    # cast de elemento
```

### Mismatch de tipo de elemento entre layouts — usa `rebind`

`tensor[idx]` devuelve `SIMD[dtype, layout_expr]` donde `layout_expr` es una
expresión comptime derivada del layout. Dos tensores con **layouts diferentes** producen
tipos de elemento que no unifican, incluso si ambos son escalares (ancho 1). Esto causa errores
de `__iadd__` / aritmética al acumular productos de tensores con layouts diferentes.

```mojo
# INCORRECTO — falla cuando conv_kernel y s_data tienen layouts diferentes:
var sum: Scalar[dtype] = 0
sum += conv_kernel[k] * s_data[idx]   # error: cannot convert ElementType to Float32

# CORRECTO — rebindea cada elemento a Scalar[dtype]:
var sum: Scalar[dtype] = 0
var k_val = rebind[Scalar[dtype]](conv_kernel[k])
var s_val = rebind[Scalar[dtype]](s_data[idx])
sum += k_val * s_val
```

`rebind` es un builtin (no necesita import). Esto **no** es necesario cuando todos los
tensores en una expresión comparten el mismo layout (p. ej., el ejemplo de matmul donde
`sa` y `sb` tienen layouts de tile idénticos).

También usa `rebind` al leer/escribir elementos individuales para aritmética escalar
o al pasarlos a funciones helper — incluso con un solo tensor:

```mojo
# Leer elemento como escalar plano
var val = rebind[Scalar[dtype]](tensor[idx])
# Escribir escalar de vuelta al tensor
tensor[idx] = rebind[tensor.ElementType](computed_scalar)
```

`tensor.ElementType` es `SIMD[dtype, element_size]` — para layouts básicos
`element_size=1` (efectivamente `Scalar[dtype]`).

## Gestión de memoria

```mojo
var ctx = DeviceContext()

# Asignar
var dev_buf = ctx.enqueue_create_buffer[DType.float32](1024)
var host_buf = ctx.enqueue_create_host_buffer[DType.float32](1024)

# Inicializar buffer de dispositivo directamente
dev_buf.enqueue_fill(0.0)

# Copiar host -> dispositivo
ctx.enqueue_copy(dst_buf=dev_buf, src_buf=host_buf)
# Copiar dispositivo -> host
ctx.enqueue_copy(dst_buf=host_buf, src_buf=dev_buf)
# La forma posicional también funciona:
ctx.enqueue_copy(dev_buf, host_buf)

# Mapear buffer de dispositivo a host (context manager — auto-sincroniza)
with dev_buf.map_to_host() as mapped:
    var t = TileTensor(mapped, row_major[1024]())
    print(t[0])

# Memset
ctx.enqueue_memset(dev_buf, 0.0)

# Sincronizar todas las operaciones encoladas
ctx.synchronize()
```

**1.3 (interior origins):** los buffers de dispositivo devueltos por `enqueue_create_buffer`
y los tensores que los envuelven llevan orígenes interiores. Si mutas el buffer
(reasignación, `enqueue_fill` que reasigna) mientras retienes un `Span` o un
`TileTensor` derivado, el compilador puede rechazar el uso posterior. En el patrón
normal de "crear buffer, envolver en TileTensor, lanzar kernel, sincronizar" el uso
es inmediato y no hay problema; solo evita retener el `TileTensor` a través de una
reasignación del buffer.

## Lanzamiento de kernel

```mojo
ctx.enqueue_function[my_kernel](
    input_tensor,
    output_tensor,
    Int32(size),             # args escalares: solo tipos de ancho fijo
    grid_dim=num_blocks,     # 1D: escalar
    block_dim=block_size,    # 1D: escalar
)

# Grid/block 2D — usa tuplas:
ctx.enqueue_function[kernel_2d](
    args...,
    grid_dim=(col_blocks, row_blocks),
    block_dim=(BLOCK_SIZE, BLOCK_SIZE),
)
```

**Si el kernel toma cualquier parámetro comptime, DEBES ligarlos primero** —
pasar el nombre parametrizado directamente a `enqueue_function` produce un muro
de errores "no matching method" / "DevicePassable" de plantilla:

```mojo
# INCORRECTO — vector_add tiene un parámetro `LT: TensorLayout`
ctx.enqueue_function[vector_add](a, b, c, N, grid_dim=G, block_dim=B)

# CORRECTO — liga los parámetros, luego lanza el símbolo ligado
comptime kernel = vector_add[type_of(layout)]
ctx.enqueue_function[kernel](a, b, c, N, grid_dim=G, block_dim=B)
```

Los kernels monomórficos (firma usa `type_of(layout)` directamente, sin
`[LT: TensorLayout]` etc.) se pueden pasar por nombre sin paso de binding.

**1.3 (orígenes untracked):** `enqueue_function` **rechaza** orígenes `_` en
el kernel. El punto de entrada del kernel debe usar `MutUntrackedOrigin` para
salidas e `ImmUntrackedOrigin` para entradas; los helpers que llame el kernel
pueden seguir tomando `_`.

## Shared memory

Asigna shared memory dentro de un kernel usando `stack_allocation` del
paquete `layout` — devuelve un `TileTensor` en el espacio de direcciones especificado:

```mojo
from layout import stack_allocation   # shared alloc basada en TileTensor
from max.gpu.memory import AddressSpace

var tile_shared = stack_allocation[DType.float32,
    address_space=AddressSpace.shared](row_major[TILE_M, TILE_K]())

# Encadena .fill() para cero-inicializar (devuelve el tensor)
var regs = stack_allocation[DType.float32](row_major[TM, TN]()).fill(0)

# Cargar de global a shared
tile_shared[thread_idx.y, thread_idx.x] = global_tensor[global_row, global_col]
barrier()   # hay que sincronizar antes de leer shared

# Alternativa: shared memory con puntero crudo (de std.memory, no layout)
from std.memory import stack_allocation
var sums = stack_allocation[
    512,
    Scalar[DType.int32],
    address_space=AddressSpace.shared,
]()
```

## Indexado de hilos

```mojo
# Simple — offset global automático
from max.gpu import global_idx
var tid = global_idx.x           # 1D
var row = global_idx.y           # fila 2D
var col = global_idx.x           # col 2D

# Manual — cuando necesitas block/thread separados
from max.gpu import block_idx, block_dim, thread_idx
var tid = block_idx.x * block_dim.x + thread_idx.x

# Info de warp
from max.gpu import lane_id, WARP_SIZE
var my_lane = lane_id()          # 0..WARP_SIZE-1
```

Todos devuelven `Int` — no hace falta cast para bounds checks. `Int(block_idx.x)` es un cast redundante (idiomatic-mojo §3).

## Sincronización y operaciones de warp

```mojo
from max.gpu.sync import barrier
from max.gpu.primitives import warp
from std.atomic import Atomic

barrier()                                    # sync a nivel de bloque
_ = Atomic.fetch_add(output_ptr, value)      # atomic add (Atomic[Int64], no Atomic[DType.int64])

# Reducciones — resultado broadcast a cada lane
warp.sum(val)         warp.max(val)         warp.min(val)
warp.broadcast(val)                          # valor lane-0 → todos los lanes
warp.reduce[warp.shuffle_down](val, reduce_fn)  # reducción personalizada (broadcast)

# Shuffles — shift/swap por lane, NO broadcast
warp.shuffle_down(val, offset)               # offset: UInt32
warp.shuffle_xor(val, offset)                # offset: UInt32, XOR'd con lane id (butterfly)
warp.shuffle_xor(mask, val, offset)          # máscara de pertenencia explícita (rara vez necesaria)

# `offset` es `UInt32` — un `Int` plano es error de type-mismatch:
var off: UInt32 = 16
var v = warp.shuffle_xor(val, off)
```

**1.3 (ballot):** `std.sys.intrinsics.ballot()` está **eliminado**. Usa `max.gpu.primitives.warp.vote()` (funciona en todos los vendors).

## Comprobación de disponibilidad de GPU

```mojo
from std.sys import has_accelerator

def main() raises:
    comptime if not has_accelerator():
        print("No GPU found")
    else:
        var ctx = DeviceContext()
        # ... código GPU
```

O como assert de compilación — que debe estar dentro de un cuerpo de función:

```mojo
def main() raises:
    comptime assert has_accelerator(), "Requires a GPU"
```

## Detección de arquitectura — `is_` vs `has_` (1.3)

**Distinción crítica**: `is_*` comprueba el **target de compilación** (úsalo dentro de
código despachado a GPU). `has_*` comprueba el **sistema host** (úsalo desde código de host/CPU).

**1.2/1.3 (breaking):** `has_nvidia_gpu_accelerator()`, `has_amd_gpu_accelerator()`,
`has_apple_gpu_accelerator()` están **eliminados**. `default_accelerator()` está en
`max.gpu.host` (1.3). Usa `CompilationTarget` (1.2) directamente.

```mojo
from max.gpu.host import default_accelerator                   # 1.3: vendor del target por defecto
from std.sys import has_accelerator, current_accelerator      # host: hay GPU / target actual
from std.sys import CompilationTarget                          # 1.2: predicados de target

# HOST-SIDE: decidir si ejecutar código GPU
def main() raises:
    comptime if not has_accelerator():
        print("No GPU")
    else:
        # ... lanzar kernels

# HOST-SIDE: despachar por vendor del acelerador por defecto
comptime if default_accelerator().is_nvidia_gpu():
    ...
elif default_accelerator().is_amd_gpu():
    ...
elif default_accelerator().is_apple_gpu():
    ...

# DENTRO DEL KERNEL o código compilado para GPU: despachar por arquitectura
comptime if is_nvidia_gpu():
    # intrínsecos específicos de NVIDIA (max.gpu.intrinsics)
elif is_amd_gpu():
    # path específico de AMD
```

`is_nvidia_gpu()`, `is_amd_gpu()`, `is_apple_gpu()` son **funciones libres** que
delegan en `CompilationTarget.is_nvidia_gpu()` etc. (1.2). También puedes usar
directamente `current_accelerator().is_nvidia_gpu()` (1.2) o
`default_accelerator().is_nvidia_gpu()` (1.3).

Chequeos de sub-arquitectura (solo dentro de código GPU):

```mojo
from std.sys.info import _is_sm_9x_or_newer, _is_sm_100x_or_newer
comptime if is_nvidia_gpu["sm_90"]():   # chequeo exacto de arquitectura
    ...
```

**1.3 (Apple M6):** targets `apple-m6`, `apple-m6-metal4`;
`CompilationTarget.is_apple_m6()`. La detección de Apple M6 es automática
(no hace falta `--target-accelerator=apple-m5`).

**1.3 (Metal sin toolchain):** Mojo puede compilar kernels Apple GPU (Metal) en
hosts sin `xcrun metal`: empaqueta el metallib él mismo. `MODULAR_METAL_INTREE_METALLIB=1`
fuerza el path in-tree aunque el toolchain esté presente.

## Patrón de constantes de compilación

Todas las dimensiones GPU, layouts y tamaños deben ser `comptime`:

```mojo
comptime dtype = DType.float32
comptime SIZE = 1024
comptime BLOCK_SIZE = 256
comptime NUM_BLOCKS = ceildiv(SIZE, BLOCK_SIZE)
comptime layout = row_major[SIZE]()
```

## Ejemplo 1D completo (suma de vectores)

```mojo
from std.math import ceildiv
from std.sys import has_accelerator
from max.gpu import global_idx
from max.gpu.host import DeviceContext
from layout import TileTensor, ImmTileTensor, MutTileTensor, row_major

comptime dtype = DType.float32
comptime N = 1024
comptime BLOCK = 256
comptime layout = row_major[N]()

def add_kernel(
    a: ImmTileTensor[dtype, type_of(layout), ImmUntrackedOrigin],
    b: ImmTileTensor[dtype, type_of(layout), ImmUntrackedOrigin],
    c: MutTileTensor[dtype, type_of(layout), MutUntrackedOrigin],
    size: Int32,
):
    var tid = global_idx.x
    if tid < Int(size):
        c[tid] = a[tid] + b[tid]

def main() raises:
    comptime assert has_accelerator(), "Requires GPU"
    var ctx = DeviceContext()
    var a_buf = ctx.enqueue_create_buffer[dtype](N)
    var b_buf = ctx.enqueue_create_buffer[dtype](N)
    var c_buf = ctx.enqueue_create_buffer[dtype](N)
    a_buf.enqueue_fill(1.0)
    b_buf.enqueue_fill(2.0)

    var a = TileTensor(a_buf, layout)
    var b = TileTensor(b_buf, layout)
    var c = TileTensor(c_buf, layout)

    ctx.enqueue_function[add_kernel](
        a.as_imm(), b.as_imm(), c, Int32(N),
        grid_dim=ceildiv(N, BLOCK),
        block_dim=BLOCK,
    )

    with c_buf.map_to_host() as host:
        var result = TileTensor(host, layout)
        print(result)
```

## Ejemplo 2D completo (matmul tiled con shared memory)

```mojo
from std.math import ceildiv
from std.sys import has_accelerator
from max.gpu.sync import barrier
from max.gpu.host import DeviceContext
from max.gpu import thread_idx, block_idx
from max.gpu.memory import AddressSpace
from layout import TileTensor, ImmTileTensor, MutTileTensor, TensorLayout
from layout import row_major, stack_allocation

comptime dtype = DType.float32
comptime M = 64
comptime N = 64
comptime K = 64
comptime TILE = 16
comptime a_layout = row_major[M, K]()
comptime b_layout = row_major[K, N]()
comptime c_layout = row_major[M, N]()

def matmul_kernel[
    ALayout: TensorLayout, BLayout: TensorLayout, CLayout: TensorLayout,
](
    A: ImmTileTensor[dtype, ALayout, ImmUntrackedOrigin],
    B: ImmTileTensor[dtype, BLayout, ImmUntrackedOrigin],
    C: MutTileTensor[dtype, CLayout, MutUntrackedOrigin],
):
    comptime assert A.flat_rank == 2 and B.flat_rank == 2 and C.flat_rank == 2
    var tx = thread_idx.x
    var ty = thread_idx.y
    var row = block_idx.y * TILE + ty
    var col = block_idx.x * TILE + tx

    var sa = stack_allocation[dtype,
        address_space=AddressSpace.shared](row_major[TILE, TILE]())
    var sb = stack_allocation[dtype,
        address_space=AddressSpace.shared](row_major[TILE, TILE]())

    var acc: C.ElementType = 0.0
    comptime for k_tile in range(0, K, TILE):
        if row < M and k_tile + tx < K:
            sa[ty, tx] = A[row, k_tile + tx]
        else:
            sa[ty, tx] = 0.0
        if k_tile + ty < K and col < N:
            sb[ty, tx] = B[k_tile + ty, col]
        else:
            sb[ty, tx] = 0.0
        barrier()
        comptime for k in range(TILE):
            acc += sa[ty, k] * sb[k, tx]
        barrier()

    if row < M and col < N:
        C[row, col] = acc

def main() raises:
    comptime assert has_accelerator(), "Requires GPU"
    var ctx = DeviceContext()
    # ... asignar buffers, inicializar datos, luego:
    comptime kernel = matmul_kernel[type_of(a_layout), type_of(b_layout), type_of(c_layout)]
    ctx.enqueue_function[kernel](
        A.as_imm(), B.as_imm(), C,
        grid_dim=(ceildiv(N, TILE), ceildiv(M, TILE)),
        block_dim=(TILE, TILE),
    )
```

## Cargas SIMD en kernels

```mojo
# Carga vectorizada desde puntero crudo — `.load()` está ELIMINADO (1.3)
var val = ptr.unsafe_load[width=8](idx)   # SIMD[dtype, 8]
var sum = val.reduce_add()                 # reducción escalar

# Acceso vectorizado a TileTensor
var vec_tensor = tensor.vectorize[1, 4]()  # agrupa elementos en SIMD[4]
```

**1.3 (eliminaciones de punteros):** `ptr[i]`, `p + i`, `p += i`, `p.load()`,
`p.store(v)`, `p.init_pointee_move(v)`, `p.init_pointee_copy(v)` y `p.free()`
están **eliminados**. Usa:
- `ptr.unsafe_offset(i)[]` en lugar de `ptr[i]`
- `ptr.unsafe_offset(i)` en lugar de `ptr + i`
- `ptr.unsafe_load()` / `ptr.unsafe_store(v)` en lugar de `load()`/`store()`
- `ptr.unsafe_write(v)` / `ptr.unsafe_write(copy=v)` en lugar de `init_pointee_move`/`copy`
- `dealloc(allocation^)` en lugar de `p.free()`
- `UnsafePointer` está **eliminado**; usa `Pointer` (con `unsafe_load`/`store`/`offset`)
- `alloc[T](n)` está **eliminado**; usa `alloc(Layout[T](length=n))` o `List`
- `Layout(count=)` / `Layout.count()` está **eliminado**; usa `length`

## Patrón de reducción

El indexado de puntero es `ptr.unsafe_offset(i)[]` — `ptr[i]` está eliminado (1.3).
Usa `MutPointer` para salidas e `ImmPointer` para entradas; `UnsafePointer` está eliminado.

```mojo
from std.bit import log2_floor

comptime TPB = 512          # `comptime for` necesita un límite estático, así que
                            # el tamaño de bloque debe ser comptime, no `block_dim.x`

def block_reduce(
    output: MutPointer[Int32, MutUntrackedOrigin],
    input: ImmPointer[Int32, ImmUntrackedOrigin],
):
    var sums = stack_allocation[TPB, Scalar[DType.int32],
        address_space=AddressSpace.shared]()
    var tid = thread_idx.x
    sums.unsafe_offset(tid)[] = input.unsafe_offset(
        block_idx.x * block_dim.x + tid
    )[]
    barrier()

    # Reducción en árbol en shared memory
    var active = TPB
    comptime for _ in range(log2_floor(TPB)):
        active >>= 1
        if tid < active:
            sums.unsafe_offset(tid)[] += sums.unsafe_offset(tid + active)[]
        barrier()

    # Reducción final de warp + acumulación atómica
    if tid < WARP_SIZE:
        var v = warp.sum(sums.unsafe_offset(tid)[][0])
        if tid == 0:
            _ = Atomic.fetch_add(output, v)
```

## DeviceBuffer desde puntero existente

```mojo
# Envuelve un puntero existente como DeviceBuffer (no propietario)
var buf = DeviceBuffer[dtype](ctx, raw_ptr, count, owning=False)
```

## Benchmarking de kernels GPU

```mojo
from std.benchmark import Bench, BenchConfig, Bencher, BenchId, BenchMetric, ThroughputMeasure
from max.benchmark import bencher_iter_custom   # forma GPU: una función libre

var ctx = DeviceContext()

@inline(.always)
def bench_fn(mut b: Bencher) raises {imm}:
    @inline(.always)
    def launch(ctx: DeviceContext) raises {imm}:
        ctx.enqueue_function[kernel](args, grid_dim=G, block_dim=B)
    bencher_iter_custom(b, launch, ctx)         # NO `b.iter_custom(...)`

var bench = Bench(BenchConfig(max_iters=50000))
bench.bench_function(
    bench_fn,
    BenchId("kernel_name"),
    [ThroughputMeasure(BenchMetric.bytes, total_bytes)],
)
```

`Bencher.iter_custom` no toma `DeviceContext` — esa forma vive en
`max.benchmark`. Tanto la función de bench como el closure de lanzamiento se pasan
como valores; da a cada uno una lista de captura explícita (`{imm}`, `{var}`, o
capturas con nombre).

**1.3 (unified closures):** las legacy closures (`@__parameter`,
`@__copy_capture`, `@__move_capture`, efecto `capturing`) están **eliminadas**.
`Bench.bench_function`, `Bencher.iter_preproc`, `Bencher.iter_custom` y
`Bench.bench_with_input` toman su closure como **argumento runtime** (1.2).
`Bench.bench_function()` acepta closures `raises` (1.2). `QuickBench.run()`
toma **un solo closure sin argumentos** en lugar de sus 11 overloads de 0-10
args (1.3): `qb.run(lambda () {x} -> Float32: exp(x), bench_id=BenchId("exp"))`.

## Detalles de hardware

| Propiedad     | NVIDIA          | AMD CDNA     | AMD RDNA      |
|---------------|-----------------|--------------|---------------|
| Warp size     | 32              | 64           | 32            |
| Shared memory | 48-228 KB/bloque | 64 KB/bloque | configurable  |
| Tensor cores  | SM70+ (WMMA)    | Matrix cores | WMMA (RDNA3+) |
| TMA           | SM90+ (Hopper)  | N/A          | N/A           |
| Clusters      | SM90+           | N/A          | N/A           |

**No hardcodees hechos de un vendor en código genérico** (warp size 32 vs 64,
tamaño de shared memory). Usa `WARP_SIZE` y query constants.
Gatea **solo** la parte vendor-specific (TMA, WGMMA, tcgen05 en NVIDIA;
MFMA, waits `lgkmcnt` en AMD; inline asm) detrás de `comptime if is_nvidia_gpu()` /
`is_amd_gpu()` y mantén un fallback genérico. No gatees optimizaciones genéricas
(cargas vectorizadas, `vectorize`, unrolling, tiles más anchos) en hardware;
aplícalas incondicionalmente y sizealas con `simd_width_of`.

En builds de MAX/Mojo: `gpu_constraints = ["//:has_gpu"]`, no
`["//:nvidia_gpu"]` / `["//:amd_gpu"]`; añade un select Apple `incompatible` solo
si el kernel falla ahí.

## Matemáticas en GPU (1.2/1.3)

**1.2:** >20 funciones de `std.math` implementadas en Mojo (no libm), compartidas
CPU/GPU: `acosh`, `asinh`, `atan`, `atan2`, `atanh` (f64), Bessel `j0`/`j1`/`y0`/`y1`,
`cbrt`, `erfc` (f64), `expm1` (f64), `gamma`, `hypot`, `lgamma`, `log10`, `logb`,
`nextafter`, `remainder`, `scalb`, `tan`, `log1p`, `log` (f64). `log1p` en `float64`
no soportado en Apple GPUs (sin f64). `log10` en `float64` en AMD GPUs (1.2).

**1.3 (comptime math en GPU):** `sqrt()`, `rsqrt()`, `recip()`, `exp2()`, `exp()`,
`tanh()`, `sin()`, `cos()` evaluables en comptime dentro de kernels NVIDIA y AMD GPU:

```mojo
comptime scale = rsqrt(Float32(128))
```

También comptime para `Float16`/`BFloat16`. En Apple GPU: `hypot()`, `gamma()`,
`j1()`, `scalb()`, `remainder()`.

## `compile_options` (1.3)

`compile_options` ahora reporta error para flags de codegen LLVM como
`frame-pointer=all`, que antes aceptaba sin efecto. El único flag de codegen con
efecto, `denormal-fp-math-f32=<mode>`, sigue fijando el modo denormal f32 de
kernels NVIDIA; otros targets ahora lo rechazan.

## Antipatrones (Mojo 1.3.0)

- ❌ **No uses `std.gpu`**: privado desde 1.1 (`from std.gpu import ...` falla). Usa `max.gpu`.
- ❌ **No uses `has_*_gpu_accelerator()`**: eliminado en 1.2; `default_accelerator().is_*_gpu()` (1.3, `max.gpu.host`) o `CompilationTarget.is_*_gpu()` (1.2).
- ❌ **No uses `std.sys.default_accelerator()`**: eliminado en 1.3; `from max.gpu.host import default_accelerator`.
- ❌ **No uses `std.sys.intrinsics.ballot()`**: eliminado en 1.3; `max.gpu.primitives.warp.vote()`.
- ❌ **No uses `readfirstlane()`/`sendmsg()`/`implicitarg_ptr()` desde `std.sys.intrinsics`**: movidos a `max.gpu.intrinsics` (1.3).
- ❌ **No uses `CompilationTarget.default_accelerator()`, `.from()`, `.from_gpu_arch()`**: eliminados en 1.3.
- ❌ **No uses `emit "cuda"` o `emit "metal"`**: no son keywords de Mojo; los kernels son `def` lanzados con `enqueue_function`.
- ❌ **No uses `let`**: eliminado en 1.0; `var`.
- ❌ **No uses `//` como comentario**: `#`.
- ❌ **No uses `fn`/`alias`/`@parameter if`/`@parameter for`**: `def`/`comptime`/`comptime if`/`comptime for` (1.1).
- ❌ **No uses `SIMD[T, n]`**: `SIMD[dtype, n]` (p. ej. `SIMD[.float32, 8]` con inferencia contextual o `SIMD[DType.float32, 8]`). `SIMD` es para vectorización de CPU, no GPU.
- ❌ **No uses `std.builtin.simd`**: renombrado a `std.simd` (1.2).
- ❌ **No importes `parallelize` de `std.algorithm`**: `from max.algorithm import parallelize` (CPU).
- ❌ **No uses `parallelize` para operaciones GPU-bound**: `parallelize` es CPU; para GPU, `enqueue_function` + `DeviceContext`.
- ❌ **No dependas de estabilidad de `__async`/`__await` en kernels**: inestables (1.2); `async`/`await` sin prefijo emiten warning.
- ❌ **No escribas kernels sin `DeviceContext`**: el runtime requiere contexto explícito para enrutar trabajo.
- ❌ **No uses `kMaxWorkers` como API pública**: es interno de AsyncRT (1024 workers).
- ❌ **No hardcodees warp size (32/64) ni shared memory**: usa `WARP_SIZE` y query constants.
- ❌ **No gatees kernels genéricos a un vendor**: `gpu_constraints = ["//:has_gpu"]`, no `["//:nvidia_gpu"]`; gatea solo la parte vendor-specific con `comptime if is_nvidia_gpu()`.
- ❌ **No uses `TileTensor.ptr`**: usa `TileTensor.unsafe_ptr()` solo cuando sepas que está respaldado por un puntero (no un memref).
- ❌ **No indexes punteros crudos en kernels**: usa `TileTensor` indexado por coordenada, `tile`, `vectorize`, `distribute`; no `ptr[offset]` ni `i * stride + j`.
- ❌ **No uses `Int(block_idx.x)`**: los campos ya son `Int` (idiomatic-mojo §3).
- ❌ **No uses `ptr[i]`, `p + i`, `p += i`**: eliminados en 1.3; `unsafe_offset(i)[]`, `unsafe_offset(i)`.
- ❌ **No uses `p.load()`/`p.store(v)`**: eliminados en 1.3; `unsafe_load()`/`unsafe_store(v)`.
- ❌ **No uses `p.init_pointee_move(v)`/`init_pointee_copy(v)`**: eliminados en 1.3; `unsafe_write(v)`/`unsafe_write(copy=v)`.
- ❌ **No uses `p.free()`, `memmove()`, `UnsafePointer`**: eliminados en 1.3; `dealloc(allocation^)`, `unsafe_memmove()`, `Pointer`.
- ❌ **No uses `alloc[T](n)`**: eliminado en 1.3; `alloc(Layout[T](length=n))` o `List`.
- ❌ **No uses `Layout(count=)` / `Layout.count()`**: `length` (1.3).
- ❌ **No uses `MaybeUninit` como `ImplicitlyCopyable`**: `Copyable`, `.copy()` (1.3).
- ❌ **No uses `Pointer(unsafe_from_address=0)`**: aborta en 1.3; `Optional[Pointer]`.
- ❌ **No uses `Atomic[DType.int64]`**: `Atomic[Int64]` (1.1).
- ❌ **No uses `Optional.Some`/`.None`**: `.some`/`.none` (1.3, sin alias).
- ❌ **No uses `s.find(x) == -1`, `!= -1`, `>= 0`, `if s.find(x):`**: semántica rota en 1.3; `in`, `not in`, `if case .some(i) = s.find(x)`.
- ❌ **No uses `ord(text)` sin `raises`**: lanza si no es un codepoint (1.3).
- ❌ **No uses `String(from_utf8=)` sin `raises`**: lanza `UTF8Error` (1.3).
- ❌ **No uses `String.capacity()`/`reserve()`**: `capacity_bytes()`/`reserve_bytes()` (1.3).
- ❌ **No uses `String.isspace()`**: `is_ascii_whitespace()` (eliminado en 1.3).
- ❌ **No uses `std.hashlib`**: `std.hash` (1.2).
- ❌ **No uses `Int.MAX`/`UInt8.MIN`/`Float32.MAX_FINITE`**: `Int.max`/`UInt8.min`/`Float32.max_finite` (1.3).
- ❌ **No uses `TypeList.of`/`reflect[T].field`**: `TypeList.Of`/`reflect[T].Field` (1.3).
- ❌ **No uses `ParameterList.size`**: `ParameterList.length` (1.3).
- ❌ **No uses `IsTriviallyCopyable[T]`**: `is_trivially_copyable[T]` (1.3).
- ❌ **No uses `__del__is_trivial` etc.**: `__unsafe_is_trivially_*` (1.3).
- ❌ **No uses `@explicit_destroy("msg")`**: `not Deinitable else "msg"` o `Deinitable where cond else "msg"` (1.3).
- ❌ **No uses `EnumLike` desde el prelude**: `from std.builtin._enum import EnumLike` (1.3).
- ❌ **No uses `alloc`, `Layout`, `dealloc`, `OpaquePointer` sin import**: `from std.memory import ...` (1.3).
- ❌ **No uses `StringSlice`/`ImmStringSpan`/`ImmStringSlice`**: `StringSpan` (1.3).
- ❌ **No uses `ImmutAnyOrigin`**: `ImmAnyOrigin` (1.3).
- ❌ **No uses `UntrackedOrigin`/`ImmUntrackedOrigin`/`MutUntrackedOrigin`**: `UnsafeUntrackedOrigin`/`ImmUnsafeUntrackedOrigin`/`MutUnsafeUntrackedOrigin` (1.3; antiguos siguen).
- ❌ **No uses `OptionalPointer`/`OptionalMutPointer`/`OptionalImmPointer`**: `Optional[Pointer[T, origin]]` (1.3).
- ❌ **No uses `enum`/`union` como identificadores**: keywords en 1.3.
- ❌ **No uses `()` como tipo de tuple vacío**: `Tuple[]` (1.2).
- ❌ **No uses `if var x := ...`**: declara `var` antes (1.2).
- ❌ **No uses legacy closures** (`@__parameter`, `@__copy_capture`, `@__move_capture`, efecto `capturing`): lista de captura `{imm}`/`{var x}`/`{mut x}` y closure como valor (1.3).
- ❌ **No uses `SIMD.cast()` cuando el rango importa**: `try_cast()` lanza `TryCastSIMDError` (1.3).
- ❌ **No uses `pow(base, exp)` para modular**: `pow(base, exp, mod)` (1.3).
- ❌ **No uses `**` con exponente entero asumiendo truncado a 32 bits**: no trunca; `Int ** -1` aborta en runtime (1.3).
- ❌ **No uses `divmod(x, 0.0)` esperando `(0.0, 0.0)`**: `(inf, nan)`/`(-inf, nan)`/`(nan, nan)` (1.3).
- ❌ **No uses `!=` con NaN esperando False**: devuelve True; `Bool(NaN)` es True (1.3).
- ❌ **No uses `s = "0" + s`**: error de aliasing (1.3); variable temporal.
- ❌ **No retengas `Span`/puntero/referencia a un `List` a través de `append`**: interior origins (1.3), error de compilación.
- ❌ **No uses `ref i = opt.value(); opt = None; use(i)`**: error; `guard case .some(x) = opt` (1.3).
- ❌ **No uses `guard` con `else` que cae**: debe salir (1.3).
- ❌ **No uses `match` sin `case _` sobre `EnumLike` abierto o literales**: warning (1.3).
- ❌ **No uses `Index(m, n)`/`IndexList` donde una tupla basta**: `(m, n)` (idiomatic-mojo §5).
- ❌ **No uses `List[Int](1, 2, 3)`**: literal `[1, 2, 3]` (idiomatic-mojo §10).
- ❌ **No uses `rebind` sin justificar**: elimina cada `rebind` que añadas (idiomatic-mojo §7).
- ❌ **No uses `Span[Byte, origin_of(list)]`**: `Span[Byte, _]` o `type_of(Span(list))` (1.3).

## Reglas prácticas

1. **`max.gpu` es el entry point** (`std.gpu` privado desde 1.1). `max.gpu.intrinsics` para vendor-specific (1.3). `max.gpu.primitives.warp.vote()` para ballot (1.3). `max.gpu.host` para `default_accelerator()` (1.3).
2. **`CompilationTarget.is_*_gpu()`** (1.2) para detectar vendor; `current_accelerator()` (1.2) para el target actual; `default_accelerator()` en `max.gpu.host` (1.3).
3. **`TargetAccelerator`** (1.2) combina `GPUInfo` + `CompilationTarget`; constantes `B200`, `MI355X`; `.gpu_info`/`.target`.
4. **Apple M6** (1.3): targets `apple-m6`, `apple-m6-metal4`; `CompilationTarget.is_apple_m6()`; detección automática.
5. **Metal sin toolchain** (1.3): `MODULAR_METAL_INTREE_METALLIB=1` fuerza el path in-tree.
6. **Kernels portables**: `gpu_constraints = ["//:has_gpu"]`; gatea solo la parte vendor-specific con `comptime if is_nvidia_gpu()` / `is_amd_gpu()` / `is_apple_gpu()`; mantén fallback genérico; no hardcodees warp size ni shared memory.
7. **`enqueue_function`** rechaza orígenes `_` en el kernel; el punto de entrada usa `MutUntrackedOrigin` para salidas e `ImmUntrackedOrigin` para entradas; los helpers toman `_`.
8. **`TileTensor`** indexado por coordenada (`t[row, col]`); `t.tile[BM, BN](tm, tn)` para sub-vistas; no uses `TileTensor.ptr` salvo `unsafe_ptr()` cuando respaldado por puntero; no indexees punteros crudos ni calcules offsets con strides.
9. **`thread_idx`, `block_idx`, `block_dim`, `grid_dim`** ya son `Int` (no `Int(...)`).
10. **`WARP_SIZE`** y query constants; no hardcodees 32/64 ni tamaños de shared memory.
11. **Matemáticas en GPU** (1.2): >20 funciones de `std.math` en Mojo; `log10` f64 en AMD; `log1p` f64 no en Apple. **Comptime math en GPU** (1.3): `sqrt`, `rsqrt`, `recip`, `exp2`, `exp`, `tanh`, `sin`, `cos` en NVIDIA/AMD; `hypot`, `gamma`, `j1`, `scalb`, `remainder` en Apple.
12. **`compile_options`** (1.3) rechaza LLVM codegen flags (`frame-pointer=all`, etc.); solo `denormal-fp-math-f32=<mode>` tiene efecto en kernels NVIDIA.
13. **`SIMD`** para vectorización de CPU (`std.simd`, 1.2+); no es acceso a hardware GPU.
14. **`max.profiler.cpu`** (Python) para profiling de CPU; `max.profiler.cpu` es Python-only.
15. **Para paralelismo de CPU**: `parallelize(func, n)` de `max.algorithm` (no `std.algorithm`); `parallelize_over_rows` con tupla `(4, 2)` (1.3).
16. **Perfilado de compilación de kernels**: `--mlir-timing` / `--llvm-timing` (1.1, ocultos); `--elaboration-stats` / `--parser-stats` (1.3, ocultos); `--timing-json` / `--timing-file` (1.1/1.3).
17. **Compilación de kernels GPU** (1.2/1.3): `jemalloc` (1.2) hace compilar kernels grandes ~10-13% más rápido; 1.3 añade 1.75x-7.34x en modelos MAX.
18. **`--march` y `--mcpu`** (1.3) ahora sí fijan codegen; verifica que el binario mida la CPU real.
19. **`--sanitize thread`** (1.3) no aborta antes de `main()`; TSan sin falsas carreras del runtime.
20. **Crash de `mojo run`** (1.3) termina con la señal del programa, no exit 1; útil para `perf`/sanitizers.
21. **Si los kernels GPU son indispensables y la API es inestable**: mantén la implementación en C (`libtuxrt_core.so` o similar) y llama vía `external_call` con `abi(.c)` (1.3); `external_call` en comptime con `--interpreter-libs` (1.3).
22. **Documenta la versión mínima de MAX** si usas `max.gpu`; MAX 26.7+.
23. **No uses `std.builtin.simd`**: `std.simd` (1.2).
24. **No uses `fn`, `alias`, `let`, `@parameter if/for`**: eliminados en 1.1.
25. **`Optional.some`/`.none`** (1.3): sin alias; `if case .some(x) = opt` en vez de `.value()`.
26. **`s.find(x)` → `Optional[Int]`** (1.3): `== -1`, `!= -1`, `>= 0`, `if s.find(x):` son errores idiomáticos; `in`, `not in`, `if case .some(i) = ...`.
27. **`ord(text)` y `String(from_utf8=)` lanzan** (1.3): `raises` obligatorio.
28. **`FileHandle`** (1.3): no `Defaultable`; `close()` consume (`f^.close()`); `Optional[FileHandle]` mismo tamaño.
29. **`IOError`/`IOErrorKind`** (1.3): `e.kind()`; `IOErrorKind` es enum abierto (`case _`); múltiples `except` tipados + `except as e`.
30. **`ConvertibleToPython`** (1.3): constructor único; `ConversionToPythonErrorType` si la conversión lanza.
31. **`guard`** (1.3) con `else` que no cae; `guard case .some(x) = opt` para bindear y salir; `comptime guard` para comptime.
32. **`match` sin `case _`** sobre `EnumLike` abierto o literales emite warning (1.3); un `case _` trailing sobre match cubierto avisa inalcanzable.
33. **`or_else` evalúa eager**: si el default es costoso o lanza, usa branch.
34. **`parallelize_over_rows`** (1.3): `(4, 2)`, no `Index(4, 2)`.
35. **`QuickBench.run()`** (1.3): un closure sin argumentos, no los 11 overloads de 0-10 args.
36. **`@inline(value)`** (1.1) con `InlineLevel`; dos `@inline` que discrepan son error.
37. **`__functions_in_module()`** fix de crash intermitente (1.3); `TestSuite.discover_tests()` puede usarlo.
38. **`assert_raises`** ampliado (1.3): `[T]`, `error=...`, `check=...`.

## Migración a implementaciones nativas Mojo

Para funcionalidades que antes requerían kernels GPU, considera estas alternativas nativas en Mojo 1.3.0:

- **SIMD operations**: `SIMD[.float32, 8]` (con inferencia contextual) para vectorización de CPU
- **Parallel CPU**: `parallelize` con `max.algorithm`
- **Optimización algebraica**: reescribir algoritmos para que sean branchless y autovectorizables
- **Mantener FFI a C**: si los kernels GPU son indispensables, mantener implementación en C (`libtuxrt_core.so` o similar) y llamar vía `external_call` con `abi(.c)` (1.3)
- **`external_call` en comptime** (1.3): `--interpreter-libs=<ruta>` permite llamar funciones de una shared library prebuilt durante comptime (hasta 6 args puntero/64-bit, retorno 64-bit o nada; cache por nombre+contenido)

## Referencias

- [Mojo 1.3.0 release notes](https://mojolang.org/releases/v1.3.0/)
- [MAX 26.7 documentation](https://docs.modular.com/max)
- `mojo-parallelize` skill — paralelismo de CPU estable (`parallelize` en `max.algorithm`)
- `mojo-async-rt` skill — `M::AsyncRT`, `WorkQueue`, `AsyncValue`, `CPUDevice`
- `mojo-c-ffi` skill — `external_call`, `abi(.c)`, `--interpreter-libs`
- `mojo-metaprogramming` skill — `comptime`, `where`, `comptime match`
- `idiomatic-mojo.md` §14 — portabilidad de kernels entre vendors
```