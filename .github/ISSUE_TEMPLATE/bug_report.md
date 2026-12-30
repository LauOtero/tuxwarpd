---
name: Bug Report
description: Report a bug in tuxwarpd
title: "[Bug] "
labels: ["bug"]
body:
  - type: textarea
    id: description
    attributes:
      label: Descripción
      description: Descripción clara y concisa de qué es el bug
      placeholder: "Escribe aquí la descripción del bug..."
    validations:
      required: true

  - type: textarea
    id: steps-to-reproduce
    attributes:
      label: Pasos para reproducir
      description: Pasos para reproducir el comportamiento
      placeholder: "1. Ir a...\n2. Hacer clic en...\n3. Ver error..."
    validations:
      required: true

  - type: dropdown
    id: platform
    attributes:
      label: Plataforma
      description: En qué plataforma ocurre el problema
      options:
        - Linux x86_64
        - Linux ARM64
        - macOS Apple Silicon
        - Linux RISC-V 64
        - Linux LoongArch64
    validations:
      required: true

  - type: dropdown
    id: rt-mode
    attributes:
      label: Modo de tiempo real
      description: Modo de tiempo real configurado
      options:
        - None (soft RT)
        - Hard (PREEMPT_RT)
        - Soft (QoS USER_INTERACTIVE)
    validations:
      required: true

  - type: input
    id: kernel-version
    attributes:
      label: Versión del kernel
      description: Versión del kernel de Linux (ej. 6.1.0)
      placeholder: "6.1.0"

  - type: input
    id-: mojo-version
    attributes:
      label: Versión de Mojo
      description: Versión de Mojo compilado
      placeholder: "1.3.0"

  - type: input
    id: max-version
    attributes:
      label: Versión de MAX
      description: Versión de MAX runtime
      placeholder: "26.8"