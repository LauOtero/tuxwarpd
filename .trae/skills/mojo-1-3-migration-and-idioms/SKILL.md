---
name: mojo-1-3-migration-and-idioms
description: Capa base de migración (<=1.1 a 1.3) y modernización idiomática. Corrige breaking changes y aplica las nuevas construcciones del lenguaje.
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

# Mojo 1.3: Migración y Modernización Idiomática

Usa esta skill como filtro primario al auditar, migrar o refactorizar código Mojo antiguo hacia v1.3.

## 1. Breaking Changes Críticos (Corregir Primero)

### Sintaxis, Keywords y Renombres
* **Nuevas keywords:** `enum` y `union` ya no pueden usarse como nombres de variables, campos o funciones libres (escápalas con `` `enum` `` / `` `union` `` o renómbralas; métodos como `Set.union()` siguen válidos).
* **Async inestable:** `async` / `await` pasan a `__async` / `__await`.
* **Tupla vacía:** El tipo es estrictamente `Tuple[]`; `()` siempre es valor.
* **Walrus (`:=`):** Ya no declara variables (`if var x := ...` falla). Declara `var x: T` antes y asigna dentro con `x := ...`.
* **Casos `Optional`:** `.Some` / `.None` eliminados sin alias -> usa `.some` / `.none`.
* **Constantes y traits en estilo snake/Pascal:** `Int.MAX` -> `Int.max`, `AddressSpace.SHARED` -> `AddressSpace.shared`, `TypeList.of[...]` -> `TypeList.Of[...]`, `IsTriviallyCopyable[T]` -> `is_trivially_copyable[T]`.
* **Strings y Hash:** `StringSpan` es solo lectura (`MutStringSpan` y `StringSlice` eliminados). `isspace()` -> `is_ascii_whitespace()`. `std.hashlib` -> `std.hash`; `hash(ptr, len)` -> `hash_bytes(span)`.
* **Imports fuera del prelude:** Importa explícitamente `Layout`, `alloc`, `dealloc`, `MutOpaquePointer` desde `std.memory`. Los paquetes precompilados ya no filtran submódulos (`from std.os import rmdir` no expone `std.os`).

### Memoria, Punteros y Layouts
* **Reemplazos directos:** `UnsafePointer` -> `Pointer` / `MutPointer` / `ImmPointer`. `OptionalMutPointer[T, _]` -> `Optional[MutPointer[T, _]]`. `memmove` -> `unsafe_memmove`.
* **Prefijo `unsafe_` obligatorio:** `load()`, `store()`, `free()`, `bitcast()`, `take_pointee()` pasan a `unsafe_load()`, `unsafe_store()`, etc. Sustituye `ptr + i` por `ptr.unsafe_offset(i)`.
* **Punteros nulos:** `Pointer(unsafe_from_address=0)` aborta en CPU. Usa `Optional[Pointer[...]]`.
* **Asignación y alineamiento:** `alloc[T](n)` y `Layout(count=n)` eliminados. Usa `var buf = alloc(Layout[T, alignment=.of_bytes[64]()](length=n))` y libera con `dealloc(buf^)`.
* **Copias explícitas:** `MaybeUninit` ya no es `ImplicitlyCopyable` -> usa `.copy()`.

### Closures, Errors e I/O
* **Adiós closures legacy:** `@parameter`, `@__copy_capture`, `@__move_capture` y `capturing` eliminados. Usa listas de captura `{var x}` y pasa closures en runtime (`map(items, fn)`, `v.reduce(fn)`). Los parámetros de función de compilación exigen `thin`: `[f: def(Int) thin -> Int]`.
* **`find()` / `rfind()` devuelven `Optional[Int]`:** `s.find(x) == -1` siempre es `False` sin dar error de compilación. Migra a `if case .some(i) = s.find(x):` o `"x" in s`.
* **`ord()` y `Codepoint(str)` lanzan `Error`:** Falla en tiempo de ejecución si el string está vacío o tiene >1 codepoint (maneja con `try`/`raises`).
* **Archivos lineales:** `FileHandle` y `FileDescriptor` no son `Defaultable` y deben consumirse al cerrar (`f^.close()`). `print(..., file=...)` acepta `BorrowedFileDescriptor` (o `FileHandle` implícitamente).
* **Tipos lineales y flags:** `@explicit_destroy("msg")` -> `struct S(not Deinitable else "msg"):`. Flags renombrados a `__unsafe_is_trivially_deinitable`, `__unsafe_is_trivially_movable`, `__unsafe_is_trivially_copyable`.

---

## 2. Seguridad de Memoria: Interior Origins

Las vistas de contenedores (`Span(list)`, `StringSpan(s)`, `list.unsafe_ptr()`, `opt.value()`) llevan un **origen interior**. El compilador rechazará el código si:
1. Mutas el dueño (`list.append()`, `opt = None`) mientras existe un span/puntero activo.
2. Anotas el origen del dueño en la firma (`Span[Byte, origin_of(list)]` -> usa `Span[Byte, _]`).
3. Lees y reasignas un string en la misma expresión (`s = "0" + s` -> usa `var tmp = "0" + s; s = tmp^`).

---

## 3. Refactorización con Nuevas Capacidades de Mojo 1.3

Aplica estos patrones para simplificar código heredado:

```mojo
enum Estado(Writable, Equatable):
    case activo
    case pausado

union Respuesta(Copyable):
    case datos(List[Int])
    case fallo(String)

def procesar(opt: Optional[Respuesta], mut items: List[Int]) raises -> Int:
    guard case .some(resp) = opt else: return 0
    var [primero, *medio, ultimo] = items
    match resp:
        case .datos(var lista): return primero + ultimo + len(lista)
        case .fallo(msg): raise Error(msg)
```

* **Excepciones tipadas:** Divide bloques `except` genéricos en `except IOError as e:` (inspeccionando `e.kind() == .not_found`) y `except as e:`.
* **Lambdas sin tipos y `filter()`:** Simplifica callbacks a `sort(v, lambda (a, b): a > b)` y `filter(v, lambda x: x > 0)`.
* **Construcción sin mover (`init_with=`):** Sustituye inicializaciones complejas de tipos no `Movable` por `Tuple(init_with=...)`, `ArcPointer(init_with=...)` y `OwnedPointer(init_with=...)`.
* **Elimina boilerplate:** Borra `__init__(out self)` vacíos en structs `Defaultable` cuyos campos ya lo sean. Usa `where cond else "mensaje"` en restricciones.
* **Endianness y matemáticas:** Reemplaza `big_endian=True` por `UInt16.from_bytes[endian=.big](b)` y `.to_endian[.big]()`. Aprovecha `pow(base, exp, mod)` y operaciones `std.math` unificadas en CPU/GPU.

---

## 4. Delegación a Skills Especializadas

Al detectar código específico durante una migración 1.3, aplica también las reglas de dominio de tus otras skills:
* **FFI / C ABI (`mojo-c-ffi`):** `c_pid_t` ahora es `c_int` (32 bits), `c_char` respeta el signo de la plataforma, `abi(.c)` es el nuevo efecto y `external_call` funciona en `comptime`.
* **GPU (`mojo-gpu-fundamentals`):** `default_accelerator()` vive en `max.gpu.host`; `SIMD.shuffle` exige parámetros `[3, 2, 1, 0]` o `Array` en lugar de `IndexList`; Metal soporta compilación sin `xcrun`.
* **Python (`mojo-python-interop`):** `ConvertibleToPython` exige definir `comptime ConversionToPythonErrorType` (`Never` o `Error`).
* **Tests (`mojo-testing`):** Sustituye `try/except` manuales por `with assert_raises[Err]():`, `assert_raises(check=...)` y `assert_equal(opt, val)`.
* **Empaquetado (`mojo-packaging`):** Aprovecha `mojo precompile --namespace foo.bar` para importar paquetes `.mojoc` con espacios de nombres.
