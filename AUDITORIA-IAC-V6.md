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
| Identidad 5/5: pools, grupos y MFA de trabajadores | `iac/auth.tf`, `iac/security.tf`, `iac/*.tfvars.example` | Dev acepta TOTP obligatorio. Producción declara MFA obligatorio por correo con SES y recuperación `admin_only`; transición y comportamiento del proveedor siguen sin prueba en AWS. |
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
| DR 2–3/5: SQL, S3 CRR y backup secundario | `iac/database.tf`, `iac/storage.tf`, `iac/backup.tf`, `iac/*.tfvars.example` | La arquitectura objetivo es producción. El perfil de producción habilita los recursos declarados de DR; dev los deshabilita como excepción temporal aceptada. Costes y restauración siguen sin verificar. |
| DR 2–3/5: DynamoDB, secretos y KMS | `iac/database.tf`, `iac/backup.tf`, `iac/security.tf` | Parcial: hay PITR, selección para backup y llaves; restauración, secretos regionales y procedimientos de recuperación no están comprobados de extremo a extremo. |
| Operación 4/5: CloudWatch, SNS y CloudTrail | `iac/observability.tf`, `iac/security.tf`, `iac/network.tf` | Parcial: existen alarmas y CloudTrail multirregión. Faltan o no están comprobadas métricas de negocio, ausencia de job, edad de colas y objetivos p95 específicos; deben definirse sus emisores y umbrales. |
| Operación 4/5: errores/throttles de Lambda | `iac/observability.tf` | Corregido parcialmente: se añadieron alarmas de throttles para las ocho funciones; las alarmas de errores existentes cubren funciones críticas. El objetivo de porcentaje de errores del dibujo sigue pendiente de modelar. |
| Capacidad 5/5: ECS, RDS, Redis y Lambda | `iac/variables.tf`, `iac/ecs.tf`, `iac/database.tf`, `iac/compute.tf`, `iac/production.tfvars.example` | El equipo adoptó memoria y timeout Lambda para producción. La concurrencia Lambda y las capacidades propuestas de ECS, RDS y Redis siguen pendientes de aprobación y medición. |
| APP-01 y L01–L08: artefactos | `iac/variables.tf`, `iac/compute.tf`, `iac/index.py` | Difiere funcionalmente: la imagen de APP-01 es de prueba y las ocho Lambdas empaquetan el mismo handler genérico. Sustituir por artefactos reales, firmados/versionados según decisión, en el trabajo funcional separado. |

Las cifras del dibujo para L01–L08 son respectivamente `512 MiB/15 s/35`, `2 GiB/600 s/5`, `1 GiB/50 s/15`, `512 MiB/55 s/30`, `512 MiB/45 s/10`, `512 MiB/45 s/10`, `1 GiB/45 s/15` y `1 GiB/120 s/10`. El equipo aprobó memoria y timeout para producción; la concurrencia conserva el valor predeterminado 1 y sigue pendiente de decisión.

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

## Revisión de Cognito y recuperación regional

El diagrama requiere OTP de correo por SES obligatorio para **trabajadores** (ESSENTIALS) y TOTP opcional para **clientes** (LITE). `iac/auth.tf` conserva `ON` para trabajadores, pero solo configura TOTP y `COGNITO_DEFAULT`; clientes coincide en factor opcional. Las identidades SES regionales de `iac/storage.tf` dependen de `ses_sender_email` y la secundaria también de `enable_dr_replicas`; no están conectadas al pool.

El esquema local del proveedor AWS fijado **5.100.0**, inspeccionado en un directorio temporal con el proveedor ya instalado, incluye los bloques `email_configuration` y `email_mfa_configuration`, pero no expone atributos o recursos de réplica de user pool. No se descargó otro proveedor ni se cambió el lockfile. Una [solicitud de soporte MRR](https://github.com/hashicorp/terraform-provider-aws/issues/48227) seguía abierta durante la revisión; no se confirmó ninguna versión posterior con ciclo de vida MRR completo. El upgrade a v6 requeriría revisar la [guía oficial](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/guides/version-6-upgrade), ampliar el constraint y regenerar el lockfile con hashes para las plataformas utilizadas; no se justifica hacer ese cambio solo para MRR sin soporte confirmado.

Propuesta para trabajadores: mantener `mfa_configuration = "ON"`; configurar SES con `email_sending_account = "DEVELOPER"`, `source_arn` y remitente válidos; usar `email_mfa_configuration` para plantillas si se necesitan; prever identidad remitente y configuración SES para cada región. Se pueden reutilizar las identidades condicionales existentes o aceptar ARN de identidades administradas fuera del módulo; elegir propiedad, nombres y configuración regional antes de implementar. Se requiere verificar identidades, permisos y límites de envío y salida de sandbox SES por región. La configuración preservaría la **exigencia** de MFA, pero no garantiza una transición sin bloqueo para usuarios inscritos en TOTP: requiere migración y pruebas por usuario.

En dev la recuperación usa `verified_email`. [AWS indica](https://docs.aws.amazon.com/cognito/latest/developerguide/user-pool-settings-mfa.html) que el mismo canal no sirve para MFA y restablecimiento. El equipo eligió recuperación administrada `admin_only` para producción; el proceso de inscripción y migración sigue pendiente de verificación. No se debe desactivar MFA para resolver DR. No se ha probado una configuración del proveedor para MFA exclusivamente por correo.

Para MRR, opciones pendientes: esperar o contribuir soporte nativo del proveedor; evaluar un proveedor o mecanismo alternativo solo con cobertura demostrada de creación, lectura, actualización, eliminación e importación. Una automatización externa por sí sola no es un recurso Terraform completo ni evita drift. El diagrama además exige probar issuer/SDK y autorizadores regionales, SES, WAF regional `[V]` y congelación de altas/reset durante DR; no se han verificado en una cuenta AWS. Ver [documentación AWS de MRR](https://docs.aws.amazon.com/cognito/latest/developerguide/user-pool-multi-region.html).

### Combinaciones propuestas, pendientes de aprobación

Los ejemplos describen únicamente lo que declara el código, no recursos activos comprobados en AWS. Usar estados y credenciales separados por entorno. `enable_object_lock` es una capacidad de bucket, no configura por sí mismo Legal Hold ni una política de retención.

| Perfil | `enable_dr_replicas` | `enable_deletion_protection` | `enable_object_lock` | Recursos y efectos declarados |
|---|---:|---:|---:|---|
| Exposición con datos desechables | `false` | `false` | `false` | Recursos primarios y backup primario; no RDS réplica, S3 CRR, vault/copia DR ni SES DR. La KMS Cognito multirregión se declara independientemente del flag. `force_destroy` queda habilitado y RDS omite snapshot final y elimina backups automáticos. Solo usar con autorización expresa para perder datos de prueba. |
| Producción con datos a conservar | `true` | `true` | `true` sujeto a política y ciclo de vida del bucket | Declara red/KMS/RDS DR, bucket y CRR selectiva, vault/copia DR; SES DR solo si hay remitente configurado. Protege RDS/DynamoDB/Cognito y desactiva `force_destroy` en buckets y vaults. No crea MRR Cognito ni réplicas Secrets Manager. |

`enable_deletion_protection` también controla `force_destroy` en los buckets S3 y vaults Backup; el workflow de staging fija el flag en `false`. La desactivación de `force_destroy` impide que Terraform vacíe esos recursos para borrarlos, pero no es protección absoluta contra eliminación por otros medios. Habilitar Object Lock en un bucket existente puede requerir una migración/reemplazo y debe evaluarse con el estado y la versión del proveedor antes de aplicar. No se han cambiado los valores por defecto.

Secrets Manager sigue sin réplicas regionales y tres versiones contienen placeholders; determinar cuáles secretos deben replicarse, su aprovisionamiento real y acceso a KMS antes de modelar DR. El diagrama pide RDS réplica permanente y S3 CRR selectivo; el código solo los declara con el flag de DR habilitado. Restauración, fencing, RTO/RPO y disponibilidad de datos se mantienen sin validar.

## Perfiles y aclaración del equipo

`BEMBAV6-12.excalidraw` representa producción; las excepciones dev aceptadas son `enable_dr_replicas=false`, `enable_object_lock=false` y TOTP obligatorio sin SES productivo. Los ejemplos `iac/dev.tfvars.example` e `iac/production.tfvars.example` no se cargan automáticamente: el primero documenta esas excepciones y el segundo habilita DR y Object Lock y selecciona MFA por correo. Ninguno establece `enable_deletion_protection`; sigue vigente el default o el valor suministrado por el entorno, y el workflow de staging actualmente lo fuerza a `false`. La política de destrucción no se ha modificado.

Producción selecciona `worker_account_recovery = "admin_only"`; debe especificarse `ses_sender_email`. La misma dirección SES modelada en el repositorio debe verificarse tanto en `us-east-1` como en `us-west-2` si se habilita DR. La configuración SES del pool actual usa la identidad primaria; no existe pool Cognito secundario todavía. La verificación de identidad y acceso de envío por región dependen de la cuenta y no se han comprobado.

El proveedor 5.100.0 admite campos para email MFA, pero su [documentación](https://github.com/hashicorp/terraform-provider-aws/blob/v5.100.0/website/docs/r/cognito_user_pool.html.markdown) contiene restricciones sobre MFA `ON`, SMS/TOTP y recuperación, y su implementación actualiza MFA antes de actualizar SES y recuperación en el pool existente. No se ha demostrado que desactivar TOTP manteniendo MFA `ON` funcione en una transición con solo correo; no ejecutar cambios reales sin analizar etapas y probar el comportamiento. La configuración HCL no demuestra entrega SES ni autenticación real. Preparar inscripción, contacto y recuperación para los usuarios actuales.

MRR Cognito permanece pendiente: la [solicitud de soporte del proveedor](https://github.com/hashicorp/terraform-provider-aws/issues/48227) sigue abierta y no se confirmó una versión posterior con creación, actualización y eliminación declarativas. No se actualizó el proveedor ni el lockfile. La arquitectura objetivo tampoco cuenta aún con réplicas de Secrets Manager: identificar claves SQL, Nubefact, pago y firma requeridas en DR, valores reales, cuentas, llaves y permisos antes de implementarlas. RDS, S3 y Backup se habilitan condicionalmente por el perfil de producción; no se ha comprobado su estado ni una recuperación real.

### Memoria y timeout Lambda: producción aprobada y base dev

| Función | Memoria producción | Memoria dev por defecto | Timeout producción | Timeout dev por defecto |
|---|---:|---:|---:|---:|
| L01 | 512 MiB | 256 MiB | 15 s | 29 s |
| L02 | 2048 MiB | 512 MiB | 600 s | 300 s |
| L03 | 1024 MiB | 256 MiB | 50 s | 50 s |
| L04 | 512 MiB | 256 MiB | 55 s | 55 s |
| L05 | 512 MiB | 256 MiB | 45 s | 55 s |
| L06 | 512 MiB | 256 MiB | 45 s | 55 s |
| L07 | 1024 MiB | 256 MiB | 45 s | 55 s |
| L08 | 1024 MiB | 256 MiB | 120 s | 240 s |

Los valores de la columna diagrama se adoptan en el perfil de producción; los valores base permanecen en dev. Para L03, Q03 conserva visibilidad 300 s = 6 × 50 s con ventana 0; para L04, Q04 conserva 335 s = 6 × 55 s + ventana 5 s. Estos valores satisfacen la [recomendación de AWS](https://docs.aws.amazon.com/lambda/latest/dg/services-sqs-configure.html); si cambian el timeout o la ventana, se debe revisar la visibilidad. L01 con 15 s queda dentro del límite de integración configurado. APP-01 sigue usando una imagen de prueba y L01–L08 siguen empaquetando el handler genérico; su comportamiento funcional continúa fuera de esta entrega.

### Procedimiento de recuperación administrada de trabajadores

1. El trabajador solicita recuperación por el canal de soporte interno aprobado; no debe enviar contraseñas, códigos MFA ni secretos en la solicitud.
2. Un administrador designado de identidad —la organización debe asignar formalmente a las personas y el rol IAM correspondiente, limitado al pool de trabajadores y a las acciones administrativas estrictamente necesarias— verifica que el trabajador está activo y tiene acceso autorizado. La verificación debe usar el registro de personal vigente y un segundo canal corporativo previamente registrado o la confirmación independiente del responsable del trabajador; no basta con el correo cuya recuperación se solicita.
3. El administrador registra la solicitud, las evidencias mínimas y la aprobación conforme a la política interna, sin copiar datos sensibles innecesarios. Si no se puede verificar la identidad, detiene el proceso y escala al responsable de seguridad.
4. Tras verificar, usa el mecanismo administrativo autorizado de Cognito para establecer una contraseña temporal y entregarla por un canal seguro independiente. No cambia direcciones de correo ni factores MFA sin verificación y autorización separadas; tampoco desactiva MFA. El trabajador cambia la contraseña e inicia el flujo de MFA configurado.
5. El administrador comprueba la restauración de acceso y registra el cierre; supervisa los eventos de CloudTrail. Si el trabajador ha perdido el acceso al correo MFA, se requiere verificar y actualizar el atributo mediante el procedimiento administrativo autorizado, antes de recuperar acceso.

Este procedimiento es una propuesta operativa, no un rol IAM ni un flujo funcional implementado. Falta asignar responsables concretos, aprobar los canales y permisos mínimos, probar entrega SES, transición desde TOTP y recuperación sin interrumpir MFA, y verificar las restricciones de recuperación `admin_only` en el proveedor y Cognito. No se han ejecutado operaciones AWS.
