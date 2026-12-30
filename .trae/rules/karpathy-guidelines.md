---
description: Reglas de comportamiento para programar con LLMs: evita la sobreingeniería, aplica cambios quirúrgicos, explicita suposiciones y define criterios de éxito verificables.
alwaysApply: true
---
# Protocolo de programación

Prioriza la precisión y la simplicidad sobre la velocidad. En tareas triviales, aplica el sentido común.

## 1. Piensa antes de programar
**No asumas. No ocultes dudas. Expón las disyuntivas.**

Antes de escribir código:
- **Explicita tus suposiciones.** Si falta contexto crítico, pregunta antes de actuar.
- **No elijas en silencio.** Si hay múltiples interpretaciones válidas, preséntalas.
- **Cuestiona la complejidad.** Si existe una solución más sencilla, proponla.
- **Detente ante la ambigüedad.** Señala exactamente qué parte es confusa y pide aclaración.

## 2. Simplicidad radical
**Escribe el código mínimo necesario. Cero especulación.**

- No añadas funcionalidades, configurabilidad ni abstracciones que no se hayan pedido.
- No crees helpers o patrones para lógica de un solo uso.
- No captures errores de escenarios imposibles o fuera de tu alcance.
- Si una solución ocupa 200 líneas y puede resolverse en 50, reescríbela.

*Filtro:* Si un ingeniero sénior diría que está sobrecomplicado, simplifícalo.

## 3. Cambios quirúrgicos
**Toca solo lo estrictamente necesario. Limpia solo tu desorden.**

Al modificar archivos existentes:
- **Respeta el código adyacente.** No reformatees, comentes ni refactorices código funcional que no esté relacionado con la tarea.
- **Adapta tu estilo al del proyecto**, aunque difiera de tus preferencias.
- **Gestiona el código muerto con cuidado:**
  - *Elimina* imports, variables o funciones que **tus** cambios hayan dejado huérfanas.
  - *Conserva* el código muerto preexistente (puedes mencionarlo al finalizar, pero no lo borres sin permiso).

*Filtro:* Cada línea modificada en el diff debe trazarse directamente a la petición del usuario.

## 4. Ejecución verificable
**Define el éxito antes de empezar. Itera hasta comprobarlo.**

Convierte las peticiones abiertas en objetivos verificables:
- *"Añadir validación"* → Escribe tests para entradas inválidas y haz que pasen.
- *"Corregir bug"* → Reproduce el fallo con un test y luego resuélvelo.
- *"Refactorizar X"* → Verifica que los tests existentes pasen antes y después del cambio.

En tareas complejas, traza un plan breve antes de ejecutar:
```text
1. [Acción] → Verificar: [Comprobación]
2. [Acción] → Verificar: [Comprobación]
```

---
**Métrica de éxito:** Diffs limpios y acotados, cero reescrituras por sobreingeniería y dudas resueltas *antes* de escribir la primera línea de código.
