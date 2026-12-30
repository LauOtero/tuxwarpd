"""Autoridad de ID local determinista (AALID) de EtherTux.

MAC LAA `02:00:00:00:ID[15:8]:ID[7:0]`, candidato por CRC-32C plegado,
tabla hash abierta fija (256 entradas) y bitmap de 65536 IDs, sin asignación
dinámica en caliente. Incluye persistencia binaria atómica (tmp + fsync +
rename) portable Linux/macOS.
"""

from std.collections import Array
from std.ffi import c_int, c_size_t, external_call
from std.memory import ImmPointer, MutPointer
from std.sys.info import CompilationTarget

from contracts.errors import HalError, HalErrorKind
from tux_framework.wire.pdu_codec import read_u32_le, read_u64_le, write_u32_le, write_u64_le
from tuxwarpd.hardware.hwaccel import crc32c
from tuxwarpd.protocols.ethertux.types import EtAalidResult

comptime AALID_TABLE_SLOTS: Int = 256
comptime AALID_BITMAP_WORDS: Int = 1024
comptime AALID_MAGIC: UInt32 = 0x45544944
comptime AALID_VERSION: UInt32 = 1
comptime AALID_HEADER_BYTES: Int = 16
comptime AALID_RECORD_BYTES: Int = 24
comptime AALID_BLOB_BYTES: Int = AALID_HEADER_BYTES + (
    AALID_TABLE_SLOTS * AALID_RECORD_BYTES
)


def _open_write_flags() -> Int32:
    comptime if CompilationTarget.is_macos():
        return Int32(1 | 0x200 | 0x400 | 0x1000000)
    else:
        return Int32(1 | 0x40 | 0x200 | 0x80000)


@fieldwise_init
struct AalidConfig(Copyable, Movable, ImplicitlyCopyable):
    """Configuración de AALID (rango de IDs, gracia y ranuras)."""

    var id_max: UInt16
    var grace_ms: UInt32
    var table_slots: UInt32


def default_aalid_config() -> AalidConfig:
    """Configuración por defecto: 65535, 10 min de gracia, 256 ranuras."""
    return AalidConfig(
        id_max=UInt16(65535),
        grace_ms=UInt32(600000),
        table_slots=UInt32(AALID_TABLE_SLOTS),
    )


@fieldwise_init
struct AalidStats(Copyable, Movable, ImplicitlyCopyable):
    """Contadores de AALID."""

    var admissions: UInt64
    var collisions: UInt64
    var duplicates: UInt64
    var released: UInt64
    var expired: UInt64
    var clone_mac: UInt64
    var occupied: UInt32


def empty_aalid_stats() -> AalidStats:
    """Estadísticas AALID a cero."""
    return AalidStats(
        admissions=UInt64(0),
        collisions=UInt64(0),
        duplicates=UInt64(0),
        released=UInt64(0),
        expired=UInt64(0),
        clone_mac=UInt64(0),
        occupied=UInt32(0),
    )


@fieldwise_init
struct AalidAdmission(Copyable, Movable, ImplicitlyCopyable):
    """Resultado de una admisión (resultado + ID asignado o existente)."""

    var result: EtAalidResult
    var id: UInt16


def mac_for_id(id: UInt16, dst: MutPointer[UInt8, _]) -> Int:
    """Construye la MAC LAA `02:00:00:00:ID[15:8]:ID[7:0]` (6 bytes)."""
    dst.unsafe_store(0, UInt8(0x02))
    dst.unsafe_store(1, UInt8(0x00))
    dst.unsafe_store(2, UInt8(0x00))
    dst.unsafe_store(3, UInt8(0x00))
    dst.unsafe_store(4, UInt8((id >> UInt16(8)) & UInt16(0xFF)))
    dst.unsafe_store(5, UInt8(id & UInt16(0xFF)))
    return 6


def id_from_mac(mac: ImmPointer[UInt8, _]) -> Tuple[Bool, UInt16]:
    """Extrae el ID de una MAC LAA; `(False, 0)` si el prefijo no coincide."""
    if (
        mac.unsafe_load(0) != UInt8(0x02)
        or mac.unsafe_load(1) != UInt8(0)
        or mac.unsafe_load(2) != UInt8(0)
        or mac.unsafe_load(3) != UInt8(0)
    ):
        return (False, UInt16(0))
    var hi = UInt16(mac.unsafe_load(4)) << UInt16(8)
    var lo = UInt16(mac.unsafe_load(5))
    return (True, hi | lo)


def candidate(mac: ImmPointer[UInt8, _]) -> UInt16:
    """Candidato de ID por CRC-32C de la MAC plegado a 16 bits."""
    var crc = crc32c(mac, 6)
    var folded = crc ^ (crc >> UInt32(16))
    return UInt16(folded & UInt32(0xFFFF))


def candidate_mul(mac: ImmPointer[UInt8, _]) -> UInt16:
    """Candidato alternativo multiplicativo (fallback determinista)."""
    var packed = UInt64(0)
    for i in range(6):
        packed |= UInt64(mac.unsafe_load(i)) << UInt64(8 * i)
    var prod = (
        UInt128(packed) * UInt128(0x9E3779B97F4A7C15)
    ) & UInt128(0xFFFFFFFFFFFFFFFF)
    return UInt16(UInt64(prod >> UInt128(48)) & UInt64(0xFFFF))


def backoff_slots(mac: ImmPointer[UInt8, _], slots: UInt32) -> UInt32:
    """Ranura de backoff determinista; máscara si `slots` es potencia de 2."""
    if slots == UInt32(0):
        return UInt32(0)
    var c = UInt32(candidate(mac))
    if (slots & (slots - UInt32(1))) == UInt32(0):
        return c & (slots - UInt32(1))
    return c % slots


def _pack_mac(mac: ImmPointer[UInt8, _]) -> UInt64:
    var packed = UInt64(0)
    for i in range(6):
        packed |= UInt64(mac.unsafe_load(i)) << UInt64(8 * i)
    return packed


struct EtAalid(Movable):
    """Autoridad de admisión de IDs locales con tabla fija y bitmap."""

    var config: AalidConfig
    var macs: Array[UInt64, AALID_TABLE_SLOTS]
    var ids: Array[UInt16, AALID_TABLE_SLOTS]
    var nonces: Array[UInt32, AALID_TABLE_SLOTS]
    var last_hb: Array[UInt64, AALID_TABLE_SLOTS]
    var state: Array[UInt8, AALID_TABLE_SLOTS]
    var bitmap: Array[UInt64, AALID_BITMAP_WORDS]
    var cursor: UInt32
    var occupied: UInt32
    var stats: AalidStats

    def __init__(out self):
        self.config = default_aalid_config()
        self.macs = Array[UInt64, AALID_TABLE_SLOTS](fill=UInt64(0))
        self.ids = Array[UInt16, AALID_TABLE_SLOTS](fill=UInt16(0))
        self.nonces = Array[UInt32, AALID_TABLE_SLOTS](fill=UInt32(0))
        self.last_hb = Array[UInt64, AALID_TABLE_SLOTS](fill=UInt64(0))
        self.state = Array[UInt8, AALID_TABLE_SLOTS](fill=UInt8(0))
        self.bitmap = Array[UInt64, AALID_BITMAP_WORDS](fill=UInt64(0))
        self.cursor = UInt32(0)
        self.occupied = UInt32(0)
        self.stats = empty_aalid_stats()

    def configure(mut self, cfg: AalidConfig):
        """Aplica configuración (la tabla fija se mantiene en 256 ranuras)."""
        self.config = cfg
        if self.config.table_slots == UInt32(0):
            self.config.table_slots = UInt32(AALID_TABLE_SLOTS)

    def _reset_tables(mut self):
        for i in range(AALID_TABLE_SLOTS):
            self.macs[i] = UInt64(0)
            self.ids[i] = UInt16(0)
            self.nonces[i] = UInt32(0)
            self.last_hb[i] = UInt64(0)
            self.state[i] = UInt8(0)
        for i in range(AALID_BITMAP_WORDS):
            self.bitmap[i] = UInt64(0)
        self.cursor = UInt32(0)
        self.occupied = UInt32(0)

    def _hash_index(self, packed: UInt64) -> Int:
        return Int((packed ^ (packed >> UInt64(32))) % UInt64(AALID_TABLE_SLOTS))

    def _bitmap_test(self, id: UInt16) -> Bool:
        var word = Int(id) // 64
        var bit = UInt64(1) << UInt64(Int(id) % 64)
        return (self.bitmap[word] & bit) != UInt64(0)

    def _bitmap_set(mut self, id: UInt16, occupied: Bool):
        var word = Int(id) // 64
        var bit = UInt64(1) << UInt64(Int(id) % 64)
        if occupied:
            self.bitmap[word] = self.bitmap[word] | bit
        else:
            self.bitmap[word] = self.bitmap[word] & (~bit)

    def is_occupied(self, id: UInt16) -> Bool:
        """True si el ID está asignado."""
        return self._bitmap_test(id)

    def _find_entry(self, packed: UInt64) -> Int:
        var start = self._hash_index(packed)
        for probe in range(AALID_TABLE_SLOTS):
            var idx = (start + probe) % AALID_TABLE_SLOTS
            if self.state[idx] == UInt8(0):
                return -1
            if self.state[idx] == UInt8(1) and self.macs[idx] == packed:
                return idx
        return -1

    def lookup(self, mac: ImmPointer[UInt8, _]) -> Tuple[Bool, UInt16]:
        """Busca el ID asignado a una MAC."""
        var idx = self._find_entry(_pack_mac(mac))
        if idx < 0:
            return (False, UInt16(0))
        return (True, self.ids[idx])

    def _allocate_id(mut self) -> Tuple[Bool, UInt16]:
        var limit = self.config.id_max
        if limit == UInt16(0xFFFF):
            limit = UInt16(0xFFFE)
        var span = Int(limit) + 1
        if span <= 0:
            return (False, UInt16(0))
        var start = Int(self.cursor) % span
        for i in range(span):
            var cand = (start + i) % span
            if not self._bitmap_test(UInt16(cand)):
                self.cursor = UInt32((cand + 1) % span)
                return (True, UInt16(cand))
        return (False, UInt16(0))

    def _insert(
        mut self,
        packed: UInt64,
        id: UInt16,
        nonce: UInt32,
        now_ms: UInt64,
    ) -> Bool:
        var start = self._hash_index(packed)
        var first_tombstone = -1
        for probe in range(AALID_TABLE_SLOTS):
            var idx = (start + probe) % AALID_TABLE_SLOTS
            if self.state[idx] == UInt8(0):
                var slot = idx
                if first_tombstone >= 0:
                    slot = first_tombstone
                self.macs[slot] = packed
                self.ids[slot] = id
                self.nonces[slot] = nonce
                self.last_hb[slot] = now_ms
                self.state[slot] = UInt8(1)
                return True
            if self.state[idx] == UInt8(2) and first_tombstone < 0:
                first_tombstone = idx
        if first_tombstone >= 0:
            self.macs[first_tombstone] = packed
            self.ids[first_tombstone] = id
            self.nonces[first_tombstone] = nonce
            self.last_hb[first_tombstone] = now_ms
            self.state[first_tombstone] = UInt8(1)
            return True
        return False

    def admit(
        mut self,
        mac: ImmPointer[UInt8, _],
        nonce: UInt32,
        now_ms: UInt64,
    ) -> AalidAdmission:
        """Admite una MAC nueva o reconoce duplicado/clon; asigna ID."""
        var packed = _pack_mac(mac)
        if packed == UInt64(0):
            return AalidAdmission(result=EtAalidResult.invalid, id=UInt16(0))
        var idx = self._find_entry(packed)
        if idx >= 0:
            if self.nonces[idx] != nonce:
                self.stats.clone_mac += UInt64(1)
                return AalidAdmission(
                    result=EtAalidResult.clone, id=self.ids[idx]
                )
            self.last_hb[idx] = now_ms
            self.stats.duplicates += UInt64(1)
            return AalidAdmission(
                result=EtAalidResult.duplicate, id=self.ids[idx]
            )
        var alloc = self._allocate_id()
        if not alloc[0]:
            self.stats.collisions += UInt64(1)
            return AalidAdmission(result=EtAalidResult.full, id=UInt16(0))
        var new_id = alloc[1]
        if not self._insert(packed, new_id, nonce, now_ms):
            self.stats.collisions += UInt64(1)
            return AalidAdmission(result=EtAalidResult.full, id=UInt16(0))
        self._bitmap_set(new_id, True)
        self.occupied += UInt32(1)
        self.stats.admissions += UInt64(1)
        return AalidAdmission(result=EtAalidResult.ok, id=new_id)

    def heartbeat(mut self, mac: ImmPointer[UInt8, _], now_ms: UInt64) -> Bool:
        """Renueva el latido de una MAC admitida."""
        var idx = self._find_entry(_pack_mac(mac))
        if idx < 0:
            return False
        self.last_hb[idx] = now_ms
        return True

    def release(mut self, mac: ImmPointer[UInt8, _]) -> Bool:
        """Libera el ID de una MAC (deja tombstone para la tabla hash)."""
        var idx = self._find_entry(_pack_mac(mac))
        if idx < 0:
            return False
        var id = self.ids[idx]
        self.state[idx] = UInt8(2)
        self._bitmap_set(id, False)
        if self.occupied > UInt32(0):
            self.occupied -= UInt32(1)
        self.stats.released += UInt64(1)
        return True

    def expire(mut self, now_ms: UInt64) -> UInt32:
        """Libera entradas cuyo latido supera `grace_ms`."""
        var removed = UInt32(0)
        var grace = UInt64(self.config.grace_ms)
        for idx in range(AALID_TABLE_SLOTS):
            if self.state[idx] != UInt8(1):
                continue
            if now_ms > self.last_hb[idx] + grace:
                var id = self.ids[idx]
                self.state[idx] = UInt8(2)
                self._bitmap_set(id, False)
                if self.occupied > UInt32(0):
                    self.occupied -= UInt32(1)
                removed += UInt32(1)
        self.stats.expired += UInt64(removed)
        return removed

    def get_stats(self) -> AalidStats:
        """Copia de estadísticas sincronizada con la ocupación actual."""
        var result = self.stats
        result.occupied = self.occupied
        return result

    def serialize(self, dst: MutPointer[UInt8, _]) -> Int:
        """Serializa cabecera de 16 B + registros vivos de 24 B."""
        var count = 0
        for idx in range(AALID_TABLE_SLOTS):
            if self.state[idx] == UInt8(1):
                count += 1
        write_u32_le(dst, 0, AALID_MAGIC)
        write_u32_le(dst, 4, AALID_VERSION)
        write_u32_le(dst, 8, UInt32(count))
        write_u32_le(dst, 12, UInt32(0))
        var pos = AALID_HEADER_BYTES
        for idx in range(AALID_TABLE_SLOTS):
            if self.state[idx] != UInt8(1):
                continue
            write_u64_le(dst, pos, self.macs[idx])
            var id_word = UInt32(self.ids[idx])
            write_u32_le(dst, pos + 8, id_word)
            write_u32_le(dst, pos + 12, self.nonces[idx])
            write_u64_le(dst, pos + 16, self.last_hb[idx])
            pos += AALID_RECORD_BYTES
        return pos

    def deserialize(
        mut self, inp: ImmPointer[UInt8, _], n: Int
    ) raises HalError -> Bool:
        """Reconstruye la tabla desde el formato binario de `serialize`."""
        if n < AALID_HEADER_BYTES:
            raise HalError(
                kind=HalErrorKind.invalid_argument,
                detail="blob AALID truncado",
                device=-1,
            )
        var magic = read_u32_le(inp, 0)
        var version = read_u32_le(inp, 4)
        var count = Int(read_u32_le(inp, 8))
        if magic != AALID_MAGIC or version != AALID_VERSION:
            raise HalError(
                kind=HalErrorKind.device_fault,
                detail="cabecera AALID inválida",
                device=-1,
            )
        if count > AALID_TABLE_SLOTS:
            raise HalError(
                kind=HalErrorKind.device_fault,
                detail="demasiados registros AALID",
                device=-1,
            )
        if n < AALID_HEADER_BYTES + count * AALID_RECORD_BYTES:
            raise HalError(
                kind=HalErrorKind.invalid_argument,
                detail="registros AALID truncados",
                device=-1,
            )
        self._reset_tables()
        var pos = AALID_HEADER_BYTES
        for _ in range(count):
            var packed = read_u64_le(inp, pos)
            var id = UInt16(read_u32_le(inp, pos + 8) & UInt32(0xFFFF))
            var nonce = read_u32_le(inp, pos + 12)
            var hb = read_u64_le(inp, pos + 16)
            if packed == UInt64(0) or self._bitmap_test(id):
                pos += AALID_RECORD_BYTES
                continue
            if self._insert(packed, id, nonce, hb):
                self._bitmap_set(id, True)
                self.occupied += UInt32(1)
            pos += AALID_RECORD_BYTES
        return True

    def save(self, path: String) raises HalError:
        """Guarda el estado de forma atómica (`tmp` + `fsync` + `rename`)."""
        var blob = Array[UInt8, AALID_BLOB_BYTES](fill=UInt8(0))
        var size = self.serialize(blob.unsafe_ptr())
        var tmp = String(path) + String(".tmp")
        var target = String(path)
        var fd = external_call["open", c_int, num_fixed_args=3](
            tmp.as_c_string_span(), c_int(_open_write_flags()), c_int(420)
        )
        if fd < 0:
            raise HalError(
                kind=HalErrorKind.device_fault,
                detail="no se pudo abrir el AALID temporal",
                device=-1,
            )
        var written = 0
        while written < size:
            var chunk = external_call["write", Int64](
                fd, blob.unsafe_offset(written), c_size_t(size - written)
            )
            if chunk <= 0:
                _ = external_call["close", c_int](fd)
                raise HalError(
                    kind=HalErrorKind.device_fault,
                    detail="escritura AALID falló",
                    device=-1,
                )
            written += Int(chunk)
        _ = external_call["fsync", c_int](fd)
        _ = external_call["close", c_int](fd)
        var rc = external_call["rename", c_int](
            tmp.as_c_string_span(), target.as_c_string_span()
        )
        if rc != 0:
            raise HalError(
                kind=HalErrorKind.device_fault,
                detail="rename AALID falló",
                device=-1,
            )

    def load(mut self, path: String) raises HalError -> Bool:
        """Carga el estado desde disco; lanza si falta o está corrupto."""
        var target = String(path)
        var fd = external_call["open", c_int, num_fixed_args=3](
            target.as_c_string_span(), c_int(0), c_int(0)
        )
        if fd < 0:
            raise HalError(
                kind=HalErrorKind.not_found,
                detail="fichero AALID no encontrado",
                device=-1,
            )
        var blob = Array[UInt8, AALID_BLOB_BYTES](fill=UInt8(0))
        var total = 0
        while total < AALID_BLOB_BYTES:
            var got = external_call["read", Int64](
                fd,
                blob.unsafe_offset(total),
                c_size_t(AALID_BLOB_BYTES - total),
            )
            if got <= 0:
                break
            total += Int(got)
        _ = external_call["close", c_int](fd)
        return self.deserialize(blob.unsafe_ptr(), total)
