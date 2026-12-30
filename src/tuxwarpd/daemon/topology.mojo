"""Planificación de CPU y protocolo por NIC para el daemon tuxwarpd."""

from tux_framework.rt.policy import detect_kernel_rt, plan_cores
from tuxwarpd.core.protocol_select import protocol_default
from tuxwarpd.core.types import ProtocolKind, ProtocolSpec, TopologyMode


def resolve_protocol(
    spec: ProtocolSpec, detected: ProtocolSpec
) -> ProtocolKind:
    """Resuelve el protocolo efectivo combinando config y sonda de NIC."""
    var chosen = spec
    if spec == ProtocolSpec.auto:
        chosen = detected
    return chosen.resolve(protocol_default())


def plan_nic_cpu(
    mode: TopologyMode,
    protocol: ProtocolKind,
    auto_isolated: Bool,
    fallback_ecat_cpu: Int,
    fallback_etux_cpu: Int,
) -> Int:
    """Elige CPU para una NIC: núcleo RT del plan o fallback configurado.

    Nunca asigna CPU 0 a tiempo real (el plan de tux-framework lo garantiza).
    """
    if auto_isolated:
        var info = detect_kernel_rt()
        var plan = plan_cores(info)
        if plan.has_rt():
            if (
                mode == TopologyMode.isolated_per_protocol
                and protocol == ProtocolKind.ethertux
                and plan.num_rt_cores() >= 2
            ):
                return Int(plan.rt_cpus.at(1))
            return Int(plan.rt_cpus.at(0))
    if mode == TopologyMode.unified:
        return fallback_ecat_cpu
    if protocol == ProtocolKind.ethertux:
        return fallback_etux_cpu
    return fallback_ecat_cpu


def plan_unified_cpu(
    fallback_ecat_cpu: Int, fallback_etux_cpu: Int
) -> Int:
    """CPU única compartida por todas las NIC en modo `unified`."""
    _ = fallback_etux_cpu
    return fallback_ecat_cpu
