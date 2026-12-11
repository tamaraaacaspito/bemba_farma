# Correspondencia del diagrama BEMBAV6-12 con Terraform

Base de comparación: `6ff5bea87da98843c3cfee8f7ef659258a1b439f` (merge del PR #14). Fuente: `C:/Users/diego/OneDrive/Escritorio/Bembafarma/BEMBAV6-12.excalidraw`, única copia localizada en el proyecto y su carpeta contenedora. Es un lienzo con paneles; no se pudo descartar otra versión en una ubicación no revisada. `[P]` indica propuesta y `[V]` validación pendiente en el diagrama. La comparación es estática y no demuestra el estado de AWS ni la funcionalidad de la aplicación.

| Lámina y elemento | Terraform | Estado y corrección o pendiente |
|---|---|---|
| Mapa general: API REST → VPC Link → NLB :80 → ALB interno → ECS | `iac/api.tf`, `iac/ecs.tf`, `iac/network.tf` | Coincide en la cadena principal. El NLB sí figura en el dibujo; se conserva. |
| Acceso 1/5: CloudFront, S3 OAC, WAF, API, rutas y webhook L01 | `iac/cdn.tf`, `iac/security.tf`, `iac/api.tf` | Coincide en los recursos y conexiones principales. La API usa proxies para rutas de APP-01. |
| Acceso/DR: dominio, DNS y certificados | `iac/cdn.tf`, `iac/variables.tf` | No comprobado: el dibujo menciona certificados en DR, pero no se encontró una etiqueta Route 53. No hay recursos Route 53/ACM; CloudFront usa certificado predeterminado. Definir dominio, certificados y propiedad externa antes de añadir recursos. |
| Red 2/5: VPC, dos AZ, subredes, NAT, rutas y SG | `iac/network.tf`, `iac/locals.tf`, `iac/api.tf` | Coincide en topología principal y conexiones NLB → ALB → ECS. |
| Red 2/5: endpoints S3, SQS y Secrets Manager | `iac/network.tf` | Coincide en endpoints representados. |
| Autorización 3/5: ownership, sucursal, roles empresariales | `iac/api.tf`, `iac/auth.tf`, `iac/ecs.tf` | No comprobado: autorización fina y estado SQL pertenecen a APP-01, fuera de esta tarea. |
| IAM 4/5: ejecución y permisos Lambda y ECS | `iac/compute.tf`, `iac/database.tf`, `iac/ecs.tf` | Corregido en la rama: ocho roles Lambda individuales, con permisos de negocio separados según la tabla siguiente. El task role ECS compartido figura como riesgo en el dibujo. El mínimo privilegio SQL y los permisos de ejecución administrados requieren revisión adicional. |
| Identidad 5/5: pools, grupos y MFA de trabajadores | `iac/auth.tf`, `iac/security.tf` | Difiere: existen pools/grupos y MFA TOTP, pero el dibujo pide OTP por correo mediante SES para trabajadores. Definir identidad y configuración regional SES antes de modificar. |
| Identidad/DR: MRR de trabajadores; clientes reconstruibles | `iac/auth.tf`, `iac/security.tf`, `iac/variables.tf` | Falta una réplica Cognito MRR de trabajadores en IaC; la réplica KMS no sustituye el pool. Confirmar soporte del proveedor, configuración regional y estrategia MFA/SES; no se verificó en AWS. |
| E-commerce 1/7: webhook, pagos y reserva | `iac/api.tf`, `iac/compute.tf`, `iac/database.tf` | Coinciden las conexiones de infraestructura principales; firma, idempotencia y lógica de pago no comprobadas, pues L01 es un handler de prueba. |
| Inventario 2/7: SQL autoritativo y Redis | `iac/database.tf`, `iac/ecs.tf`, `iac/compute.tf` | Coinciden recursos principales; reglas de stock y TTL de aplicación no comprobadas. Los TTL del dibujo son `[P]`. |
| Outbox/fiscal/notificaciones 3/7: Q03 → L03 y Q04 → L04 | `iac/storage.tf`, `iac/compute.tf`, `iac/database.tf` | Coinciden colas Standard, lotes 1 y 10/ventana 5 s, 4 días, DLQ 14 días y cinco intentos. L04 no está en VPC. Procesamiento real pendiente. |
| Delivery 4/7: OTP, evidencia y notificación | `iac/compute.tf`, `iac/storage.tf`, `iac/ecs.tf` | No comprobado funcionalmente; OTP, autorización y transacciones pertenecen a APP-01/L04. Sus parámetros están marcados `[P]`. |
| Documentos/reembolsos 5/7: S3, CloudFront y L07/L08 | `iac/storage.tf`, `iac/cdn.tf`, `iac/compute.tf` | Difiere por entorno: `enable_object_lock=false` por defecto y el key group de URLs firmadas depende de suministrar una llave. Decidir habilitación por entorno, claves y Legal Hold; reembolsos y emisión son funcionalidad pendiente. |
| Jobs 6/7: T02/T05–T08 | `iac/compute.tf` | Coinciden los horarios declarados; T07/T08 se señalan `[P]`. Verificar operación real cuando existan los handlers. |
| Jobs 6/7: DLQ de entrega Scheduler y fallo asíncrono Lambda | `iac/compute.tf`, `iac/storage.tf`, `iac/observability.tf` | Corregido en la rama: Scheduler usa una cola cifrada y alarma propias; las DLQ asíncronas existentes permanecen separadas. La entrega real aún no se ha probado en AWS. |
| Administración/datos maestros 7/7 | `iac/auth.tf`, `iac/database.tf`, `iac/ecs.tf` | No comprobado funcionalmente: grupos y datos existen como infraestructura; altas, bajas y sincronización SQL/Cognito requieren aplicación/proceso. |
| CI/CD 1/5: OIDC, artefactos inmutables, ECR y ECS | `iac/ecs.tf`, `.github/workflows/`, `iac/variables.tf` | Parcial: ECR tiene tags inmutables y scan; la imagen predeterminada es BusyBox `latest` de smoke test y los workflows no demuestran despliegue productivo completo. Definir digest, pipeline y aprobación de producción. |
| DR 2–3/5: SQL, S3 CRR y backup secundario | `iac/database.tf`, `iac/storage.tf`, `iac/backup.tf`, `iac/variables.tf` | Difiere por entorno: recursos DR condicionados por `enable_dr_replicas=false` predeterminado frente a réplica permanente en el dibujo. Decidir valores explícitos para producción y staging, costes y pruebas de restauración. |
| DR 2–3/5: DynamoDB, secretos y KMS | `iac/database.tf`, `iac/backup.tf`, `iac/security.tf` | Parcial: hay PITR, selección para backup y llaves; restauración, secretos regionales y procedimientos de recuperación no están comprobados de extremo a extremo. |
| Operación 4/5: CloudWatch, SNS y CloudTrail | `iac/observability.tf`, `iac/security.tf`, `iac/network.tf` | Parcial: existen alarmas y CloudTrail multirregión. Faltan o no están comprobadas métricas de negocio, ausencia de job, edad de colas y objetivos p95 específicos; deben definirse sus emisores y umbrales. |
| Operación 4/5: errores/throttles de Lambda | `iac/observability.tf` | Corregido parcialmente: se añadieron alarmas de throttles para las ocho funciones; las alarmas de errores existentes cubren funciones críticas. El objetivo de porcentaje de errores del dibujo sigue pendiente de modelar. |
| Capacidad 5/5: ECS, RDS, Redis y Lambda | `iac/variables.tf`, `iac/ecs.tf`, `iac/database.tf`, `iac/compute.tf` | Difiere de candidatos `[P]`: el default es ECS 2 tareas, RDS `db.t3.medium`, Redis `cache.t3.micro` y concurrencia Lambda 1; el dibujo propone perfiles de mayor capacidad y escalado. Medir y aprobar valores por entorno antes de cambiarlos. |
| APP-01 y L01–L08: artefactos | `iac/variables.tf`, `iac/compute.tf`, `iac/index.py` | Difiere funcionalmente: la imagen de APP-01 es de prueba y las ocho Lambdas empaquetan el mismo handler genérico. Sustituir por artefactos reales, firmados/versionados según decisión, en el trabajo funcional separado. |

Las cifras propuestas para L01–L08 en el dibujo son respectivamente `512 MiB/15 s/35`, `2 GiB/600 s/5`, `1 GiB/50 s/15`, `512 MiB/55 s/30`, `512 MiB/45 s/10`, `512 MiB/45 s/10`, `1 GiB/45 s/15` y `1 GiB/120 s/10`. Los valores Terraform actuales difieren y comparten concurrencia predeterminada 1; no se interpretan como requisitos aprobados.

## Matriz IAM Lambda: comparación anterior al ajuste

El panel «04 / IAM» del diagrama exige roles separados para L01/L07 y L03/L08 y detalla capacidades distintas para L02, L05, L06 y L04. La tabla compara esa intención con los roles compartidos de la base; las necesidades de ejecución (logs, trazas, VPC, cifrado y DLQ cuando aplique) se indican aparte y no sustituyen los permisos de negocio.

| Función | Permisos dibujados | Asignación y diferencia en la base |
|---|---|---|
| L01 | SQL pagos/reservas/Outbox, secretos Mercado Pago y webhook; Redis cuando corresponda. | `pagos`, compartido con L07. |
| L02 | SQL de lectura y S3 reportes. | `jobs`, compartido con L05/L06; también concede publicación SQS y acceso Redis. |
| L03 | SQL fiscal, secreto Nubefact, S3 comprobantes/guías y consumo Q03. | `fiscal`, compartido con L08. |
| L04 | Consumo Q04, DynamoDB, SES/SNS; sin VPC ni SQL. | `notificaciones`, ya exclusivo y sin VPC. |
| L05 | SQL reservas y Redis. | `jobs`, compartido; también concede S3 reportes y publicación SQS. |
| L06 | SQL Outbox y envío a Q03/Q04. | `jobs`, compartido; también concede S3 reportes y acceso Redis. |
| L07 | SQL pagos/refund, secreto Mercado Pago y Redis cuando corresponda. | `pagos`, compartido; también obtiene el secreto de firma del webhook. |
| L08 | SQL fiscal, secreto Nubefact y S3 comprobantes/guías. | `fiscal`, compartido; también puede consumir Q03. |

Limitar `rds-db:connect` por rol IAM no separa los privilegios dentro de PostgreSQL: L02/L05/L06 comparten el usuario SQL `bemba_jobs`. Los GRANT y el comportamiento funcional de los handlers requieren verificación independiente.

### Asignación tras el ajuste

| Función | Rol Terraform | Permisos de negocio declarados, además de soporte operativo |
|---|---|---|
| L01 | `lambda["pagos"]` | SQL pagos, secretos de pago y firma, Redis. |
| L02 | `lambda["jobs"]` | SQL jobs, S3 `reportes/*`; sin Q03/Q04 ni Redis. |
| L03 | `lambda["fiscal"]` | SQL fiscal, secreto Nubefact, S3 fiscal y consumo Q03. |
| L04 | `lambda["notificaciones"]` | Consumo Q04, DynamoDB, SES y SNS; sin VPC ni SQL. |
| L05 | `lambda["l05"]` | SQL jobs y Redis; sin S3 reportes ni publicación Q03/Q04. |
| L06 | `lambda["l06"]` | SQL jobs y publicación Q03/Q04; sin S3 reportes ni Redis. |
| L07 | `lambda["l07"]` | SQL pagos, secreto de pago y Redis; sin secreto de firma webhook. |
| L08 | `lambda["l08"]` | SQL fiscal, secreto Nubefact y S3 fiscal; sin consumo Q03. |

Las cuatro direcciones y nombres IAM históricos se conservan para L01–L04. Se añaden cuatro roles para L05–L08, sus políticas y adjuntos, y se reasignan las funciones. La política de conexión Redis `redis_connect_lambda["jobs"]` deja de declararse; se añaden las instancias `"l05"` y `"l07"` y se conserva `"pagos"`. Si los recursos existen en el estado, una aplicación futura puede crear estas identidades y políticas, modificar las políticas antiguas y roles de las Lambdas, y eliminar la instancia Redis `"jobs"`. No se ejecutó `plan` ni se consultó el estado: la lista efectiva de creaciones, reemplazos y eliminaciones no está confirmada y debe revisarse antes de aplicar; el cambio de permisos/asignaciones podría interrumpir ejecuciones durante el despliegue.

Pendientes de mínimo privilegio: separar o restringir GRANT del usuario SQL compartido `bemba_jobs`, verificar las acciones reales con los handlers funcionales y revisar el alcance de las políticas administradas de ejecución/VPC/X-Ray y la identidad SES utilizada por L04. No se han cambiado esos contratos ni se ha probado el acceso real a AWS.
