---
name: mojo-networking
description: Redes en Mojo 1.3.0. Cubre los tipos públicos de std.net (TCP, sockets, direcciones), IOError/IOErrorKind para errores de red, el uso de bibliotecas de terceros como flare (HTTP/1.1, HTTP/2, HTTP/3, WebSocket, TLS, TCP, UDP) y lightbug_http, y la interop con Python (requests, aiohttp) para prototipos.
metadata:
  author: Tuxedo Team
---

# Redes en Mojo 1.3.0

**`std.net` ya expone tipos públicos en Mojo 1.3.0**: sockets TCP, direcciones IP/socket y APIs bloqueantes. No es un cliente HTTP ni incluye TLS; para HTTP/TLS en producción, usa una biblioteca de terceros o interop con Python.

## Opciones

| Enfoque | Alcance |
|---------|---------|
| **`std.net`** (1.3) | TCP crudo: `TCPSocket`, `TCPListener`, `TCPStream`, `SocketAddr`, `SocketAddrV4`, `IpAddr`, opciones de socket. Bloqueante. Sin TLS ni HTTP. |
| **flare** | Stack completo: HTTP/1.1, HTTP/2, HTTP/3 (QUIC), WebSocket, TLS, TCP, UDP, Unix sockets, DNS. |
| **lightbug_http** | Framework HTTP simple y rápido para Mojo (compatibilidad con 1.3 a verificar). |
| **Interop con Python** | `requests`, `aiohttp`, `httpx` para prototipos. |

## `std.net` en 1.3: TCP y sockets

Importaciones y tipos públicos:

```mojo
from std.net import SocketAddrV4, IpAddr
from std.net.blocking import TCPListener, TCPStream
from std.net.tcp import TCPSocket
from std.net.tcp.option import NoDelay, ReusePort, ReuseAddress
```

Servidor TCP mínimo:

```mojo
from std.net import SocketAddrV4
from std.net.blocking import TCPListener, TCPStream

def main() raises:
    var listener = TCPListener(bind=.v4(SocketAddrV4(.localhost, 0)))
    var client = TCPStream(connect=listener.local_addr())
    var server, _ = listener.accept()

    client.write_all("ping".as_bytes())
    var buffer = List[Byte](length=4, fill=0)
    var n = server.read(buffer)
```

Socket configurable antes de `listen`/`connect`:

```mojo
from std.net import SocketAddrV4
from std.net.tcp import TCPSocket
from std.net.tcp.option import ReusePort

def main() raises:
    var socket = TCPSocket.v4()
    socket.set_option[ReusePort](True)
    socket.bind(.v4(SocketAddrV4(.localhost, 0)))
    var listener = socket^.listen()
```

`TCPSocket` es `Movable` y `Deinitable`; `listen()` y `connect()` consumen el socket (`socket^.listen()`). `close()` consume el socket y lanza si falla. `TCPStream` es `Movable`.

> **Nota:** `std.net` no incluye `TLS`, `HTTP`, `WebSocket` ni `DNS` de alto nivel. Para eso, usa flare o interop.

## Errores de red: `IOError` e `IOErrorKind` (1.3)

Las operaciones de socket lanzan `IOError` (no `Error` genérico). `IOError.kind()` devuelve un `IOErrorKind`, un enum abierto: un `match` sobre él necesita `case _`.

```mojo
from std.io import IOError, IOErrorKind
from std.net.blocking import TCPListener

def start_server() raises:
    try:
        var listener = TCPListener(bind=.v4(SocketAddrV4(.localhost, 8080)))
        ...
    except e:
        if e.kind() == .address_in_use:
            print("puerto ocupado")
        elif e.kind() == .permission_denied:
            print("sin permisos")
        else:
            raise e
```

`IOErrorKind` (1.3) incluye, entre otros: `address_in_use`, `address_not_available`, `already_exists`, `broken_pipe`, `connection_aborted`, `connection_refused`, `connection_reset`, `host_unreachable`, `interrupted`, `invalid_input`, `network_down`, `network_unreachable`, `not_connected`, `not_found`, `permission_denied`, `timed_out`, `uncategorized`, `would_block`, `write_zero`.

`IOErrorKind` es un enum abierto (`_enum_is_exhaustive = False`): usa `case _` en cualquier `match`.

## flare: servidor y cliente

```bash
pixi add flare --git https://github.com/ehsanmok/flare.git
```

```mojo
from flare.prelude import *

def hello(req: Request) -> Response:
    return ok("hello")

def main() raises:
    var r = Router()
    r.get("/", hello)
    var srv = HttpServer.bind(SocketAddr.localhost(8080))
    srv.serve(r^, num_workers=2)
```

Cliente:

```mojo
from flare.prelude import *

def main() raises:
    with HttpClient("https://example.com") as c:
        var r = c.get("/")
        print(r.status, r.text())
```

flare negocia HTTP/2 vía ALPN y permite optar a HTTP/3; el servidor es thread-per-core con reactor no bloqueante (`epoll`/`kqueue`, opt-in `io_uring`).

## Interop con Python

En 1.3, `Bool`, `Scalar` (incluido `Int`), `String`, `StringSpan` y `StringLiteral` conforman a `ConvertibleToPython`. Los constructores dedicados de `PythonObject` para estos tipos se eliminaron; la conversión implícita sigue funcionando a través del constructor único.

```mojo
from std.python import Python, PythonObject

def fetch(url: String) raises -> String:
    var requests = Python.import_module("requests")
    var resp = requests.get(url)
    return String(py=resp.text)
```

`ConvertibleToPython` gana `ConversionToPythonErrorType` (default `Never`): las conversiones que no pueden fallar (`Bool`, `Scalar`) siguen sin `raises`; `String` sigue lanzando `Error`.

> **Breaking 1.3:** si escribes código genérico acotado por `ConvertibleToPython`, asigna `ConversionToPythonErrorType` si la conversión lanza. Las conversiones no-raising pueden quitar `raises` del constructor.

## Anti-patrones

| No | Sí |
|----|----|
| `from std.algorithm import parallelize` | `from max.algorithm import parallelize` (CPU) y `from max.gpu import ...` (GPU) |
| `std.gpu` (privado desde 1.1) | `max.gpu` |
| `has_*_gpu_accelerator()` (eliminado en 1.2) | `default_accelerator().is_*_gpu()` o `CompilationTarget.is_*_gpu()` |
| `async`/`await` (warning en 1.2+); `__async`/`__await` (inestables) | `std.net` bloqueante o el reactor de flare |
| `requests` en producción de alto rendimiento | flare |
| Implementar TLS desde cero | flare o interop |
| Bloquear el hilo principal en operaciones de red | el reactor no bloqueante de flare, o `parallelize` para I/O fuera del hilo |
| `try { ... } except IOError as e: ...` (sin `kind()`) | `except e: if e.kind() == .connection_refused: ...` |
| `match e.kind():` sin `case _` | `match e.kind(): case .not_found: ... case _: ...` (enum abierto) |
| `s.find(x) == -1` (semántica rota en 1.3) | `x in s`, `x not in s`, o `if case .some(i) = s.find(x):` |
| `String.capacity()` / `reserve()` (eliminado en 1.3) | `capacity_bytes()` / `reserve_bytes()` |
| `Layout(count=)` / `Layout.count()` (eliminado en 1.3) | `Layout(length=)` / `len(layout)` |
| `alloc[T](n)` (eliminado en 1.3) | `alloc(Layout[T](length=n))` o `unsafe_alloc[T](n)` |
| `p.free()` (eliminado en 1.3) | `dealloc(allocation^)` |
| `ptr[i]` (eliminado en 1.3) | `ptr.unsafe_offset(i)[]` o `ptr[unsafe_offset=i]` |
| `UnsafePointer` (eliminado en 1.3) | `Pointer` |
| `Atomic[DType.int64]` (eliminado en 1.1) | `Atomic[Int64]` |
| `FileHandle` `Defaultable` / `close()` no consume (cambiado en 1.3) | `Optional[FileHandle]`; `f^.close()` consume |
| `stdin`/`stdout`/`stderr` como `RawFileDescriptor` | `BorrowedFileDescriptor` (1.3) |
| `@explicit_destroy("msg")` (deprecado en 1.3) | `not Deinitable else "msg"` o `Deinitable where cond else "msg"` |
| `__del__is_trivial` etc. (eliminado en 1.3) | `__unsafe_is_trivially_deinitable` etc. |
| `MaybeUninit` como `ImplicitlyCopyable` (1.3: `Copyable`) | `uninit.copy()` |
| `Span[Byte, origin_of(list)]` (interior origin, 1.3) | `Span[Byte, _]` o `type_of(Span(list))` |
| `s = "0" + s` (aliasing, 1.3) | `var padded = "0" + s; s = padded^` |
| `from std.builtin.enum_like import EnumLike` | `from std.builtin._enum import EnumLike` (1.3) |
| `Pointer(unsafe_from_address=0)` (aborta en 1.3) | `Optional[Pointer]` |
| `EnumLike` en prelude (fuera en 1.3) | `from std.builtin._enum import EnumLike` |

## Reglas prácticas

1. **Para servidores HTTP en Mojo, usa flare**.
2. **Para clientes HTTP en Mojo, usa flare** (`HttpClient`).
3. **Para TCP/UDP crudo en Mojo, usa `std.net`** (`TCPSocket`, `TCPListener`, `TCPStream`, `SocketAddr`) o flare.
4. **Para errores de red, usa `IOError` y `IOErrorKind`** (1.3): `e.kind()` con `match` y `case _`.
5. **Para prototipos, usa interop con Python** (`requests`).
6. **Verifica la compatibilidad de lightbug_http con 1.3** antes de depender de él; algunos paquetes de la comunidad declaran `mojo-compiler=0.26.1` o `1.2.0`.
7. **No asumas que `std.net` tiene HTTP o TLS**: no los tiene; usa flare o interop.

## Notas de migración 1.2 → 1.3

| Cambio 1.3 | Impacto en redes |
|------------|------------------|
| `std.net` gana tipos públicos (`TCPSocket`, `TCPListener`, `TCPStream`, `SocketAddr`, `SocketAddrV4`, `IpAddr`) | Puedes usar TCP crudo sin flare; sigue sin HTTP/TLS |
| `IOError` / `IOErrorKind` (1.3) | Las operaciones de socket lanzan `IOError`; usa `kind()` para clasificar errores de red |
| `ConvertibleToPython` unificado (1.3) | Los constructores dedicados de `PythonObject` para `String`/`Int`/`Bool` se eliminan; la conversión implícita sigue |
| `ConversionToPythonErrorType` (1.3) | `String` sigue lanzando `Error`; `Bool`/`Scalar` no |
| `FileHandle` no `Defaultable`, `close()` consume (1.3) | Si lees de ficheros para enviar por red, usa `Optional[FileHandle]` y `f^.close()` |
| `stdin`/`stdout`/`stderr` → `BorrowedFileDescriptor` (1.3) | `print(file=...)` acepta `FileHandle` o `FileDescriptor`; no `RawFileDescriptor` directo |
| `ptr[i]`, `p + i` eliminados (1.3) | Los buffers de red usan `ptr.unsafe_offset(i)[]` o `Span` |
| `alloc[T](n)` eliminado (1.3) | Los buffers de red usan `List(length=n, fill=...)` o `alloc(Layout[T](length=n))` |
| `Layout.count` → `length` (1.3) | `Layout[T](length=n)`, `len(layout)` |
| Interior origins (1.3) | Un `Span` de un buffer retenido a través de una mutación que reasigna no compila; usa `Span[_, _]` sin ligar o no lo retengas |
| `String.find` → `Optional[Int]` (1.3) | La validación de URLs/rutas usa `in` o `if case .some(i) = s.find(x)` |
| `Span[Byte, origin_of(list)]` error (1.3) | Usa `Span[Byte, _]` o `type_of(Span(list))` |
| `s = "0" + s` error de aliasing (1.3) | Usa variable temporal |
| `EnumLike` fuera del prelude (1.3) | `from std.builtin._enum import EnumLike` |
| Legacy closures eliminadas (1.3) | Los callbacks de red usan lista de captura `{...}` y se pasan como valor |
| `parallelize` sigue en `max.algorithm` | Para I/O paralelo, `from max.algorithm import parallelize` |
```
