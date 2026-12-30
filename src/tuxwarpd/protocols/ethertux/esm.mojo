"""Máquina de estados EtherTux (ET-ESM) y reglas de tráfico por estado."""

from std.memory import ImmPointer, MutPointer

from contracts.errors import HalError, HalErrorKind
from tuxwarpd.protocols.ethertux.types import (
    EtPriority,
    EtState,
    EtType,
)

comptime ET_STATE_CHANGE_BYTES: Int = 2


def can_transition(from_state: EtState, to_state: EtState) -> Bool:
    """Transiciones ESM válidas del protocolo EtherTux."""
    if from_state == EtState.init:
        return to_state == EtState.config or to_state == EtState.fault
    if from_state == EtState.config:
        return (
            to_state == EtState.safe
            or to_state == EtState.fault
            or to_state == EtState.init
        )
    if from_state == EtState.safe:
        return (
            to_state == EtState.op
            or to_state == EtState.fault
            or to_state == EtState.config
        )
    if from_state == EtState.op:
        return to_state == EtState.safe or to_state == EtState.fault
    if from_state == EtState.fault:
        return to_state == EtState.init
    return False


def allows_traffic(
    state: EtState, pdu_type: EtType, priority: EtPriority
) -> Bool:
    """Reglas de tráfico permitido por estado ESM."""
    if state == EtState.init or state == EtState.fault:
        return pdu_type == EtType.discovery
    if state == EtState.config:
        return (
            pdu_type == EtType.discovery
            or pdu_type == EtType.mailbox_data
            or pdu_type == EtType.mailbox_ack
        )
    if state == EtState.safe:
        if (
            pdu_type == EtType.mailbox_data
            or pdu_type == EtType.mailbox_ack
        ):
            return True
        return priority == EtPriority.p0 or priority == EtPriority.p1
    return True


def state_from_wire(raw: UInt8) raises HalError -> EtState:
    """Convierte un código de estado de wire; lanza si es inválido."""
    if raw == UInt8(0):
        return EtState.init
    if raw == UInt8(1):
        return EtState.config
    if raw == UInt8(2):
        return EtState.safe
    if raw == UInt8(3):
        return EtState.op
    if raw == UInt8(4):
        return EtState.fault
    raise HalError(
        kind=HalErrorKind.device_fault,
        detail="estado ESM fuera de rango",
        device=-1,
    )


def build_state_change(
    target: EtState, reason: UInt8, dst: MutPointer[UInt8, _]
) -> Int:
    """Serializa `StateChange` (2 bytes: estado objetivo + motivo)."""
    dst.unsafe_store(0, target.code())
    dst.unsafe_store(1, reason)
    return ET_STATE_CHANGE_BYTES


def parse_state_change(
    inp: ImmPointer[UInt8, _], n: Int
) raises HalError -> Tuple[EtState, UInt8]:
    """Parsea un `StateChange` de 2 bytes."""
    if n < ET_STATE_CHANGE_BYTES:
        raise HalError(
            kind=HalErrorKind.invalid_argument,
            detail="StateChange truncado",
            device=-1,
        )
    var target = state_from_wire(inp.unsafe_load(0))
    return (target, inp.unsafe_load(1))


@fieldwise_init
struct EtEsm(Copyable, Movable):
    """Estado ESM local del nodo/maestro."""

    var state: EtState
    var transitions: UInt32

    @staticmethod
    def create() -> EtEsm:
        """Estado inicial `INIT`."""
        return EtEsm(state=EtState.init, transitions=UInt32(0))

    def reset(mut self):
        """Vuelve a `INIT` manteniendo el contador de transiciones."""
        self.state = EtState.init

    def request(mut self, target: EtState) raises HalError:
        """Solicita una transición; lanza si no está permitida."""
        if not can_transition(self.state, target):
            raise HalError(
                kind=HalErrorKind.invalid_argument,
                detail="transición ESM inválida",
                device=-1,
            )
        self.state = target
        self.transitions += UInt32(1)

    def current(self) -> EtState:
        """Estado ESM actual."""
        return self.state
