# Referencia de APIs Mojo 1.3 (verificada con el MCP de Modular)

Fuente: catálogo de docs `stable` de mojolang.org (última modificación del índice: 18-dic-2026) y notas de versión de Mojo v1.3.0. Estado: ✅ confirmado en docs · ⚠️ no encontrado o ambiguo (confirmar con el compilador).

## Contenido
1. Eliminado en 1.3 (no escribir)
2. Renombrado / deprecado
3. Cambios de semántica que rompen en silencio
4. Imports verificados
5. Lo que NO se pudo verificar
6. Cómo reverificar con el MCP

## 1. Eliminado en 1.3 ✅
| Antes | Ahora |
|---|---|
| `UnsafePointer`, módulo `std.memory.unsafe_pointer` | `Pointer` (`MutPointer`/`ImmPointer`) |
| `ptr.load()/store()/strided_load()/strided_store()/gather()/scatter()/free()/bitcast()/address_space_cast()/take_pointee()` | prefijo `unsafe_`: `unsafe_load`, `unsafe_store`, `unsafe_strided_load`, `unsafe_gather`, `unsafe_scatter`, `unsafe_free`, `unsafe_bitcast`, `unsafe_address_space_cast`, `unsafe_take_pointee` |
| `Pointer.mut_cast()` | tipo `ImmPointer`/`MutPointer` o `unsafe_mut_cast()` |
| `ptr - n`, `+=`, `-=` | `unsafe_offset(n)` (`ptr + n` y `ptr[i]` siguen deprecados) |
| `memmove()` | `unsafe_memmove()` |
| `alloc[T](count)` | `alloc(Layout[T](length=count))` → `Allocation`; o `unsafe_alloc[T](count)` |
| `is_trivially_movable()` etc. (llamadas) | `is_trivially_movable[T]`, `is_trivially_copyable[T]`, `is_trivially_deinitable[T]` (sin paréntesis) |
| `CStringSlice`, `as_c_string_slice()` | `CStringSpan`, `as_c_string_span()` |
| `unsafe_ptr()` en `ArcPointer`/`OwnedPointer`/`CStringSpan`/`StringLiteral` | `ptr()` |
| `String.capacity()/reserve()` | `capacity_bytes()`/`reserve_bytes()` |
| `Tuple.element_types`, `VariadicPack.element_types` | `Ts` |
| `is_triple()`, `is_little_endian()`, `is_big_endian()` (libres) | `CompilationTarget.is_triple[...]()`, `Endian.native() == .little/.big` |
| `hash()` de puntero+longitud | `hash_bytes(ImmSpan[Byte])` |
| `String.isspace()` | `is_ascii_whitespace()` |
| `SIMD.shuffle()` con `IndexList` | `v.shuffle[3, 2, 1, 0]()` o `Array[SIMDLength, N]` comptime |
| `Powable`, `CeilDivableRaising` | `**` sin trait; `pow()` solo con `SIMD` |
| `ballot()` en `std.sys.intrinsics` | `max.gpu.primitives.warp.vote()` |
| `default_accelerator()`, `CompilationTarget.from()/from_gpu_arch()` | `max.gpu.host` |
| `@parameter`, `@__parameter`, `@__copy_capture`, `@__move_capture`, efecto `capturing` | listas de captura `def f(x: Int) {var offset} -> Int:`; función-parámetro debe ser `thin` |
| `@explicit_destroy("msg")` en struct/trait | `struct X(not Deinitable else "msg")` |

## 2. Renombrado / deprecado ✅
- `Optional`: `.Some/.None` → `.some/.none` (**rompe**, sin alias).
- Límites numéricos: `Int.MAX`, `UInt8.MIN`, `Float32.MAX_FINITE` → `Int.max`, `UInt8.min`, `Float32.max_finite`.
- `TypeList.of[...]` → `TypeList.Of[...]`; `reflect[T].field["x"]` → `reflect[T].Field["x"]`; `ParameterList.size` → `.length`.
- `AddressSpace.SHARED` → `.shared`; `Ordering.SEQUENTIAL` → `.sequential` (y análogos `relaxed`, `acquire`, `release`, `acquire_release`, `unordered`, `not_atomic`). En `match`, usa el nombre nuevo.
- `OptionalPointer/OptionalMutPointer/OptionalImmPointer` → `Optional[Pointer[T, o]]` / `Optional[MutPointer[…]]` / `Optional[ImmPointer[…]]`.
- `StringSlice`, `ImmStringSpan`, `ImmStringSlice` → `StringSpan` (siempre inmutable).
- `ImmutAnyOrigin` → `ImmAnyOrigin`; `UntrackedOrigin/ImmUntrackedOrigin/MutUntrackedOrigin` → `UnsafeUntrackedOrigin/ImmUnsafeUntrackedOrigin/MutUnsafeUntrackedOrigin`.
- `Layout(count=)`/`Layout.count()` → `Layout(length=)`/`len(layout)`.
- `Codepoint.ord()` → `Codepoint(string)`.
- `alloc`, `Layout`, `dealloc`, `OpaquePointer*` salen del prelude: importar de `std.memory` (`from std.memory import Layout, alloc, dealloc`).
- `EnumLike` pasa a `std.builtin._enum` (privado). `enum` y `union` son **palabras clave**: renombra variables/campos llamados así.

## 3. Cambios de semántica que rompen en silencio ✅
- `find()`/`rfind()` devuelven `Optional[Int]`: `s.find(x) == -1` ⇒ siempre `False`; `s.find(x) != -1` ⇒ siempre `True`; `if s.find(x):` ya no significa lo mismo.
- `ord()`/`Codepoint(string)` de runtime **lanzan** si no hay exactamente un codepoint.
- `SIMD.try_cast()` lanza `TryCastSIMDError`; `.cast()` envuelve.
- `Pointer(unsafe_from_address=0)` aborta en CPU en cualquier modo de compilación.
- Potencia entera con exponente negativo aborta en runtime; `IntLiteral ** negativo` da float literal.
- `List.shrink()` aborta con longitud negativa.
- Interior origins: usar un puntero/span/iterador tras mutar el contenedor es **error de compilación**.
- `Dict`/`Set` toman `HasherBuilder` en lugar de `Hasher`.
- `FileHandle`: ya no es `Defaultable`; `f^.close()`; usa `Optional[FileHandle]`.
- `take_while`/`drop_while`/`map`/`Span.binary_search_by`/`PropTest.test`/`QuickBench.run` reciben la función como **argumento** (closure), no como parámetro.

## 4. Imports verificados ✅ (nivel módulo)
`std.algorithm`, `std.algorithm.functional`, `std.atomic`, `std.memory`, `std.builtin.globals`, `std.sys.info`, `std.sys.intrinsics`, `std.sys.compile`, `std.math`, `std.bit`, `std.benchmark`, `std.testing`, `std.testing.prop`, `std.time`, `std.runtime`, `std.utils.fast_div`, `std.collections`, `std.compile`.

Símbolos concretos leídos en su página: `Pointer` (`unsafe_load/store/offset/bitcast/as_noalias/gather/scatter`), `Layout`, `Span` (`unsafe_get`, `unsafe_subspan`, `map_reduce`, `count`, `apply`, `unsafe_*` de `MaybeUninit`), `global_constant`, `vectorize` (3 sobrecargas), `mulhi`, `Atomic`, `Ordering`, `CompilationTarget`, `llvm_intrinsic`.

## 5. Lo que NO se pudo verificar ⚠️
- **`parallelize` / `sync_parallelize`**: sin página en el catálogo `stable` ni `nightly` (la búsqueda `parallelize` devuelve 0 resultados). Confirmar con el compilador.
- `List[T](unsafe_uninit_length=N)` y `Array[T, N](uninitialized=True)`: no leídas en su página.
- `mulwide`: la página indexada lo describe solo para `UInt32`.
- `prefetch` / `PrefetchOptions`: existen; firma no leída.
- `FastDiv`, `unsafe_stack_allocation`, `tile`, `unswitch`: existen en el catálogo; firma no leída.
- Rendimiento concreto (speedups, % del techo): **no hay datos en la documentación**; solo las cifras del changelog (p. ej. `//` por constante 1.26–2.46× geomean, comparación de strings de 7–31 B 2.4–5.9×).
- Ejemplos de la documentación (`vectorize`) usan todavía `.store[width=…]` y `ptr + i`, que el changelog marca como retirados/deprecados.

## 6. Cómo reverificar con el MCP de Modular
- `docs_search(query=…)` antes de nombrar un símbolo que no recuerdes.
- `docs_get_api(symbol=…)` para firma y página; `docs_examples(url=…)` para fragmentos.
- `docs_check_imports(code=…)` valida **módulos** (no símbolos individuales).
- `docs_changelog(since="v1.0")` para cambios entre versiones; `version="nightly"` para lo próximo.
- `docs_meta()` para fecha del catálogo.
