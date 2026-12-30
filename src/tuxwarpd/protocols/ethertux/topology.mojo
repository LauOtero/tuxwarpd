"""Topología, ET-WKC, descubrimiento y Hot Connect de EtherTux."""

from std.collections import Array
from std.memory import ImmPointer, MutPointer

from contracts.errors import HalError, HalErrorKind
from tux_framework.wire.pdu_codec import read_u16_le, write_u16_le
from tuxwarpd.protocols.ethertux.esm import state_from_wire
from tuxwarpd.protocols.ethertux.types import (
    ET_DISCOVERY_REPLY_SIZE,
    ET_MAX_NODES,
    ET_SLOT_FREE,
    EtHeader,
    EtNodeInfo,
    EtState,
    EtSyncStatus,
    empty_et_node,
    empty_mac,
)


def _parse_state_or_fault(raw: UInt8) -> EtState:
    try:
        return state_from_wire(raw)
    except:
        return EtState.fault


@fieldwise_init
struct TopologyConfig(Copyable, Movable, ImplicitlyCopyable):
    """Umbrales de la capa de topología EtherTux."""

    var wkc_mismatch_threshold: UInt8
    var hot_connect_period_frames: UInt32
    var heartbeat_timeout_frames: UInt32


def default_topology_config() -> TopologyConfig:
    """Valores por defecto: 3 fallos WKC, Hot Connect cada 100, HB 3 ciclos."""
    return TopologyConfig(
        wkc_mismatch_threshold=UInt8(3),
        hot_connect_period_frames=UInt32(100),
        heartbeat_timeout_frames=UInt32(3),
    )


@fieldwise_init
struct DiscoveryReply(Copyable, Movable, ImplicitlyCopyable):
    """Carga `DiscoveryReply` de 8 bytes."""

    var id: UInt16
    var state: EtState
    var fec_supported: Bool
    var link_mbps: UInt16
    var buffer_bytes: UInt16


struct EtTopology(Movable):
    """Registro de hasta 64 nodos con verificación de WKC y heartbeat."""

    var config: TopologyConfig
    var nodes: Array[EtNodeInfo, ET_MAX_NODES]
    var present: Array[UInt8, ET_MAX_NODES]
    var count: Int
    var wkc_errors: UInt64

    def __init__(out self):
        self.config = default_topology_config()
        self.nodes = Array[EtNodeInfo, ET_MAX_NODES](fill=empty_et_node())
        self.present = Array[UInt8, ET_MAX_NODES](fill=UInt8(0))
        self.count = 0
        self.wkc_errors = UInt64(0)

    def configure(mut self, cfg: TopologyConfig):
        """Aplica la configuración de topología."""
        self.config = cfg

    def _find_by_id(self, node_id: UInt16) -> Int:
        for i in range(ET_MAX_NODES):
            if self.present[i] != UInt8(0) and self.nodes[i].id == node_id:
                return i
        return -1

    def _find_by_mac(self, mac: Array[UInt8, 6]) -> Int:
        for i in range(ET_MAX_NODES):
            if self.present[i] == UInt8(0):
                continue
            var same = True
            for j in range(6):
                if self.nodes[i].mac[j] != mac[j]:
                    same = False
                    break
            if same:
                return i
        return -1

    def _free_index(self) -> Int:
        for i in range(ET_MAX_NODES):
            if self.present[i] == UInt8(0):
                return i
        return -1

    def next_free_slot(self) -> UInt16:
        """Primer número de ranura libre (o `ET_SLOT_FREE`)."""
        for candidate in range(ET_MAX_NODES):
            var used = False
            for i in range(ET_MAX_NODES):
                if (
                    self.present[i] != UInt8(0)
                    and self.nodes[i].slot == UInt16(candidate)
                ):
                    used = True
                    break
            if not used:
                return UInt16(candidate)
        return ET_SLOT_FREE

    def assign_slot(
        mut self, node_id: UInt16, slot: UInt16
    ) -> Bool:
        """Asigna `slot` al nodo si existe."""
        var idx = self._find_by_id(node_id)
        if idx < 0:
            return False
        self.nodes[idx].slot = slot
        return True

    def upsert(mut self, node: EtNodeInfo) -> Bool:
        """Inserta o reemplaza un nodo por su ID."""
        var idx = self._find_by_id(node.id)
        if idx >= 0:
            self.nodes[idx] = node.copy()
            return True
        idx = self._free_index()
        if idx < 0:
            return False
        self.nodes[idx] = node.copy()
        self.present[idx] = UInt8(1)
        self.count += 1
        return True

    def remove(mut self, node_id: UInt16) -> Bool:
        """Elimina un nodo por ID."""
        var idx = self._find_by_id(node_id)
        if idx < 0:
            return False
        self.present[idx] = UInt8(0)
        self.nodes[idx] = empty_et_node()
        self.count -= 1
        return True

    def find(self, node_id: UInt16) -> Tuple[Bool, EtNodeInfo]:
        """Busca un nodo por ID; devuelve `(encontrado, copia)`."""
        var idx = self._find_by_id(node_id)
        if idx < 0:
            return (False, empty_et_node())
        return (True, self.nodes[idx].copy())

    def at(self, index: Int) -> Tuple[Bool, EtNodeInfo]:
        """Acceso por índice físico de tabla (0..63)."""
        if index < 0 or index >= ET_MAX_NODES or self.present[index] == UInt8(0):
            return (False, empty_et_node())
        return (True, self.nodes[index].copy())

    def get_count(self) -> Int:
        """Número de nodos presentes."""
        return self.count

    def on_frame(
        mut self,
        mac: Array[UInt8, 6],
        header: EtHeader,
        now_ns: UInt64,
    ) -> Bool:
        """Actualiza el nodo emisor; True si el WKC coincide con el esperado."""
        var idx = self._find_by_mac(mac)
        if idx < 0:
            idx = self._free_index()
            if idx < 0:
                return False
            var fresh = empty_et_node()
            fresh.id = UInt16(self.count + 1)
            fresh.mac = mac.copy()
            fresh.slot = self.next_free_slot()
            fresh.state = EtState.init
            self.nodes[idx] = fresh^
            self.present[idx] = UInt8(1)
            self.count += 1
        var node = self.nodes[idx].copy()
        node.last_seen_ns = now_ns
        node.state = _parse_state_or_fault(header.state)
        node.last_wkc = header.wkc
        var ok = True
        if node.expected_wkc != UInt16(0) and header.wkc != node.expected_wkc:
            if node.wkc_mismatch_count < UInt8(255):
                node.wkc_mismatch_count += UInt8(1)
            self.wkc_errors += UInt64(1)
            ok = False
        else:
            node.wkc_mismatch_count = UInt8(0)
        self.nodes[idx] = node.copy()
        return ok

    def needs_topo_check(self) -> Tuple[Bool, UInt16]:
        """Primer nodo con fallos WKC por encima del umbral."""
        for i in range(ET_MAX_NODES):
            if (
                self.present[i] != UInt8(0)
                and self.nodes[i].wkc_mismatch_count
                >= self.config.wkc_mismatch_threshold
            ):
                return (True, self.nodes[i].id)
        return (False, UInt16(0))

    def tick(
        mut self, now_ns: UInt64, cycle_ns: UInt64
    ) -> UInt32:
        """Marca `FAULT` y libera la ranura de nodos que dejaron de latir."""
        if cycle_ns == UInt64(0):
            return UInt32(0)
        var timeout = cycle_ns * UInt64(self.config.heartbeat_timeout_frames)
        var lost = UInt32(0)
        for i in range(ET_MAX_NODES):
            if self.present[i] == UInt8(0):
                continue
            var node = self.nodes[i].copy()
            if (
                node.last_seen_ns != UInt64(0)
                and now_ns > node.last_seen_ns
                and now_ns - node.last_seen_ns > timeout
            ):
                if node.state != EtState.fault:
                    node.state = EtState.fault
                    node.slot = ET_SLOT_FREE
                    self.nodes[i] = node.copy()
                    lost += UInt32(1)
        return lost

    def hot_connect_due(
        self, frame_index: UInt64
    ) -> Tuple[Bool, UInt16]:
        """Indica si toca enviar Discovery y la dirección libre sugerida."""
        var period = UInt64(self.config.hot_connect_period_frames)
        if period == UInt64(0):
            return (False, UInt16(0))
        if frame_index % period != UInt64(0):
            return (False, UInt16(0))
        if self.count >= ET_MAX_NODES - 1:
            return (False, UInt16(0))
        return (True, UInt16(self.count + 1))


def build_reply(
    info: EtNodeInfo, dst: MutPointer[UInt8, _]
) -> Int:
    """Serializa `DiscoveryReply` (8 bytes)."""
    write_u16_le(dst, 0, info.id)
    dst.unsafe_store(2, info.state.code())
    dst.unsafe_store(3, UInt8(1) if info.fec_supported else UInt8(0))
    write_u16_le(dst, 4, info.link_mbps)
    write_u16_le(dst, 6, info.buffer_bytes)
    return ET_DISCOVERY_REPLY_SIZE


def parse_reply(
    inp: ImmPointer[UInt8, _], n: Int
) raises HalError -> DiscoveryReply:
    """Parsea un `DiscoveryReply` de 8 bytes."""
    if n < ET_DISCOVERY_REPLY_SIZE:
        raise HalError(
            kind=HalErrorKind.invalid_argument,
            detail="DiscoveryReply truncado",
            device=-1,
        )
    var st = state_from_wire(inp.unsafe_load(2))
    return DiscoveryReply(
        id=read_u16_le(inp, 0),
        state=st,
        fec_supported=inp.unsafe_load(3) != UInt8(0),
        link_mbps=read_u16_le(inp, 4),
        buffer_bytes=read_u16_le(inp, 6),
    )
