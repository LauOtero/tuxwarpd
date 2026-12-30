---
description: Protocolo estricto con backups SHA-256, auditoría y reversión automática para mover, renombrar o reestructurar carpetas y archivos de código de forma segura. Úsalo siempre que el usuario pida reorganizar directorios o mover archivos del proyecto.
alwaysApply: false
---
# Protocolo: Reestructuración segura de carpetas

**Objetivo:** Mover archivos y reestructurar carpetas sin pérdida de datos ni rutas rotas, garantizando trazabilidad y reversión automática.
**Restricción de entorno:** Trae solo opera dentro del workspace. Los backups se almacenan en `.trae/backups/YYYYMMDD-HHMMSS/` y deben excluirse del indexado.

## Reglas inquebrantables
1. **Cero modificaciones sin backup verificado.**
2. **Operación atómica (1 a 1):** Prohibido mover o borrar archivos en lote (`mv *`, `rm -rf` masivos). Procesa archivo por archivo.
3. **Fail-Fast & Rollback:** Ante cualquier error, conflicto de ruta o discrepancia de hash SHA-256, ejecuta el *Protocolo de Aborto* de inmediato.
4. **Doble confirmación:** Nunca elimines los archivos/carpetas originales sin verificación de compilación/imports Y aprobación explícita del usuario.

---

## Fase 1: Aislamiento, Backup y Auditoría
1. **Aislar:** Si no existe `.trae/.ignore`, créalo. Asegúrate de incluir la línea `.trae/backups/` para evitar que Trae indexe los respaldos.
2. **Respaldar:** Copia el subárbol afectado (excluyendo `.trae/backups/` y `node_modules`/`.git` si aplica) a `.trae/backups/YYYYMMDD-HHMMSS/`.
3. **Auditar:** Genera `.trae/backups/YYYYMMDD-HHMMSS/auditoria.log` registrando por cada archivo afectado: `ruta_original | tamaño | fecha_mod | SHA-256`.
4. **Verificar respaldo:** Compara los hashes SHA-256 de `.trae/backups/` contra los originales. Si hay diferencias, aborta.

## Fase 2: Preparación de destinos
1. Verifica mediante terminal/herramientas que las rutas destino no existan o no generen colisiones de nombres. *Si hay conflicto: detente y notifica.*
2. Crea las nuevas carpetas replicando los permisos originales y registra cada ruta creada en `auditoria.log`.

## Fase 3: Migración segura (Bucle 1 a 1)
Para **cada** archivo individual (sin borrar el original):
1. **Copiar** el archivo original a su nueva ubicación.
2. **Validar hash:** Calcula el SHA-256 de la copia y compáralo con el registro en `auditoria.log`.
   - *Coincide:* Registra `[OK] origen -> destino` en `auditoria.log`.
   - *No coincide:* Ejecuta el **Protocolo de Aborto**.

## Fase 4: Actualización de rutas y Verificación Global
1. **Actualizar referencias:** Actualiza los `imports`, `exports` y rutas relativas rotas en el código debido a la nueva estructura.
2. **Verificar integridad:** Comprueba que el 100% de los archivos migrados existen en destino con su hash intacto.
3. **Probar:** Ejecuta el linter, compilador (`build`) o suite de tests del proyecto para confirmar que no hay rutas rotas.
4. **🛑 PUNTO DE PARADA (Aprobación):** Muestra al usuario el resumen de cambios, el resultado de las pruebas y solicita autorización explícita para borrar los originales.

## Fase 5: Limpieza y Cierre
*Ejecutar únicamente tras recibir el "Sí" explícito del usuario:*
1. Elimina uno a uno los archivos y carpetas antiguas vacías, registrando cada borrado en `auditoria.log`.
2. Crea `.trae/backups/YYYYMMDD-HHMMSS/informe-final.md` con el resumen de la operación, rutas cambiadas y ubicación del backup.
3. Entrega el checklist final al usuario:

```markdown
- [ ] Backup en `.trae/backups/YYYYMMDD-HHMMSS/` verificado por SHA-256 y excluido en `.trae/.ignore`
- [ ] Nuevas carpetas creadas sin colisiones y archivos copiados/validados 1 a 1
- [ ] Imports/rutas actualizadas y compilación/tests pasando sin errores
- [ ] Aprobación explícita obtenida antes de eliminar originales
- [ ] Originales eliminados y `informe-final.md` generado
```

---

## Protocolo de Aborto (Reversión Automática)
Si ocurre cualquier fallo en las Fases 1 a 4:
1. **Detén** cualquier comando o edición en curso.
2. **Restaura** los archivos afectados desde `.trae/backups/YYYYMMDD-HHMMSS/` a sus rutas originales.
3. **Reporta** al usuario el archivo exacto que falló, el motivo (ej. discrepancia de hash, error de compilación, conflicto de ruta) y confirma que el workspace volvió a su estado inicial.
