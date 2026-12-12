# BembaFarma — Infraestructura como Código (V6.2 Híbrida)

Infraestructura en AWS para el sistema de gestión modular de **BembaFarma** (`drogueria-eka`), definida con Terraform en la carpeta `iac/` y desplegada con GitHub Actions.

El modelo es híbrido: el backend HTTP corre en un contenedor (`APP-01`, ECS Fargate) y 8 funciones Lambda atienden el webhook de pagos, las colas y las tareas programadas.

---

## Arquitectura y recursos principales (`us-east-1`)

- **Red (`iac/network.tf`)**: VPC `10.20.0.0/16`, 6 subredes en 2 AZ (públicas, cómputo privado y datos aislados), 2 NAT Gateways, 12 Security Groups por capacidad, 3 VPC Endpoints (S3, SQS, Secrets Manager) y VPC Flow Logs con KMS.
- **CDN y Frontend (`iac/cdn.tf`, `iac/storage.tf`)**: 1 distribución CloudFront con 3 OACs hacia los buckets `web_ecommerce`, `web_interno` y `docs` (más un bucket `logs`). Rutas principales: `/*`, `/interno/*`, `/docs/clientes/*` y `/docs/gestion/*`. Los documentos exigen URL firmada; sin `cloudfront_signing_public_key_pem` su acceso queda denegado.
- **Autenticación (`iac/auth.tf`)**: 2 User Pools de Amazon Cognito (`clientes` con MFA opcional y `trabajadores` con MFA obligatorio y 5 grupos: `VENDEDOR`, `ALMACENERO`, `SUPERVISOR`, `REPARTIDOR`, `ADMIN`).
- **API (`iac/api.tf`)**: API Gateway REST v1 regional con 2 autorizadores Cognito. `/publico/*` (sin autorizador), `/clientes/*` y `/gestion/*` llegan a `APP-01` por VPC Link → NLB interno → ALB interno; `POST /webhooks/pagos` va a `L01`.
- **APP-01 (`iac/ecs.tf`)**: repositorio ECR (tags inmutables y escaneo), ALB interno y servicio ECS Fargate ARM64 (2 tareas de 2 vCPU / 4 GB, health check `/health`). Por defecto usa una imagen de prueba hasta que se publique la real.
- **Lambdas (`iac/compute.tf`)**: 8 funciones con Code Signing y X-Ray.

  | Función | Responsabilidad | Disparador |
  |---|---|---|
  | `L01` | Procesar webhook de pago | `POST /webhooks/pagos` |
  | `L02` | Generar reportes | Scheduler, 02:00 America/Lima |
  | `L03` | Emitir documento fiscal | SQS `q-comprobantes` |
  | `L04` | Enviar notificaciones (fuera de VPC) | SQS `q-notificaciones` |
  | `L05` | Liberar reservas | Scheduler, cada minuto |
  | `L06` | Publicar Outbox | Scheduler, cada minuto |
  | `L07` | Conciliar pagos | Scheduler, cada minuto |
  | `L08` | Conciliar fiscal | Scheduler, cada 5 minutos |

- **Datos y Mensajería (`iac/database.tf`, `iac/storage.tf`)**: RDS PostgreSQL 16 Multi-AZ con RDS Proxy (IAM Auth), ElastiCache Redis 7.1 Multi-AZ con RBAC y autenticación IAM, DynamoDB para idempotencia de notificaciones, 5 secretos en Secrets Manager y 2 colas SQS con sus DLQs.
- **Seguridad (`iac/security.tf`)**: KMS CMK con rotación, WAF Regional (API Gateway), WAF Global (CloudFront), WAF para Cognito y CloudTrail multi-región.
- **Observabilidad (`iac/observability.tf`)**: SNS y alarmas CloudWatch de DLQs, errores de Lambdas, API 5xx, RDS (CPU y conexiones), Redis (memoria y evictions), ECS (CPU y memoria) y ALB (5xx, latencia p95 y tareas no saludables).

### Retención de documentos (bucket `docs`)

| Prefijo | A los 30 días (objetos > 128 KB) | A los 365 días | Borrado automático |
|---|---|---|---|
| `comprobantes/`, `guias/` | Glacier Instant Retrieval | Sin cambio | No |
| `evidencias/` | Glacier Instant Retrieval | Deep Archive (> 128 KB) | No |
| `reportes/` | Glacier Instant Retrieval | — | 365 días |
| `cotizaciones/` | Glacier Instant Retrieval | Sin cambio | 730 días |
| `fichas/` | La versión vigente queda en Standard | Versiones retiradas (> 128 KB) a Glacier Instant Retrieval | No |

- En `evidencias/` y en los buckets web, las versiones antiguas se borran a los 30 días.
- La eliminación o anonimización de evidencias (Ley 29733) debe hacerla la aplicación o un proceso controlado; ninguna regla las borra.
- Legal Hold requiere `enable_object_lock = true`. No se define retención por defecto porque aplicaría a todo el bucket.

### Respaldos y recuperación (`iac/backup.tf`)

- AWS Backup respalda cada hora RDS, DynamoDB y el bucket `docs`, con retención de 30 días.
- AWS Backup no respalda objetos en Deep Archive: las evidencias archivadas solo tienen una segunda copia si la replicación a `us-west-2` está activa.
- Con `enable_dr_replicas = true` se agregan en `us-west-2`: copia al vault secundario (90 días), réplica de lectura de RDS con alarmas de retraso y replicación S3 de `comprobantes/`, `guias/` y `evidencias/`.
- Aun con el DR apagado, `security.tf` crea en `us-west-2` la réplica de la llave KMS de Cognito.

---

## Estructura del proyecto

```text
iac/
  api.tf
  auth.tf
  backend.hcl.example
  backup.tf
  cdn.tf
  compute.tf
  database.tf
  ecs.tf
  index.py
  locals.tf
  network.tf
  observability.tf
  outputs.tf
  provider.tf
  security.tf
  storage.tf
  variables.tf
  tests/
.github/workflows/
  deploy-staging-backend.yml     # Init, Validate, Plan y Apply manual con confirmación
  destroy.yml                    # Destroy manual vía workflow_dispatch
  verify-OICD.yml                # Verificación de credenciales OIDC
  ci-backend.yml                 # CI del backend (pasos de ejemplo)
  ci-frontend.yml                # CI del frontend (pasos de ejemplo)
  deploy-stating-frontend.yml    # Frontend a staging en push a development
  deploy-production-backend.yml  # Backend a producción tras el CI en main
  deploy-production-frontend.yml # Frontend a producción tras el CI en main
```

---

## Variables para la demo

| Variable | Por defecto | Para una demo |
|---|---|---|
| `enable_deletion_protection` | `true` | `false`; si no, el destroy falla |
| `enable_dr_replicas` | `false` | `false` (tiene costo adicional) |
| `enable_object_lock` | `false` | `false`; decidir antes del primer despliegue |
| `ses_sender_email` | vacío | Opcional: remitente a verificar en SES |
| `alert_email` | vacío | Opcional: correo que recibe las alarmas |
| `cloudfront_signing_public_key_pem` | `null` | Opcional: habilita URLs firmadas de documentos |

> **Costo:** la infraestructura encendida cuesta aproximadamente USD 0.50 por hora (estimado; confirmar en la calculadora de AWS). Ejecutar `destroy` al terminar.

---

## Requisitos previos

1. Bucket S3 para el estado remoto de Terraform (con cifrado, versionado y bloqueo de acceso público).
2. Proveedor OIDC de GitHub registrado en AWS IAM y un rol IAM para GitHub Actions.
3. Entorno `dev` configurado en GitHub con:
   - Variables: `AWS_REGION` (`us-east-1`), `AWS_ROLE_ARN`, `TF_STATE_BUCKET`, `TF_STATE_KMS_KEY_ARN` (`kms_key_id` de la salida `backend_hcl_template` del bootstrap).
   - Secret: `TF_VAR_db_password` (la variable `db_password` es sensible y no tiene valor por defecto).

> Los workflows `deploy` y `destroy` pasan ese secreto a Terraform y fijan `TF_VAR_enable_deletion_protection=false` para que el destroy de staging funcione. Si el secreto falta, el workflow se detiene antes de `init`.

---

## Cómo desplegar (GitHub Actions)

1. En **Actions**, seleccionar el workflow `deploy` (`deploy-staging-backend.yml`), elegir la rama `development`, marcar **Confirmar despliegue en staging** y pulsar **Run workflow**. Un push o merge ya no despliega.
2. Verificar que complete Init, Validate, Plan y Apply sobre `iac/`.
3. Al finalizar, revisar los outputs principales: `api_url`, `cloudfront_domain_name`, `cognito_clientes_pool_id`, `cognito_trabajadores_pool_id`, `rds_proxy_endpoint` y `redis_primary_endpoint`.

---

## Cómo destruir (GitHub Actions)

> **Nota:** El workflow `deploy` ya despliega con `enable_deletion_protection = false`, así que el destroy funciona sin pasos extra. Un despliegue local debe usar el mismo valor.

1. Ir a **Actions**, seleccionar el workflow `destroy` (`destroy.yml`), marcar **Confirmar destrucción de la infraestructura de staging** y pulsar **Run workflow**.
2. Verificar en los logs que finalice con `Destroy complete!`.

Los secretos eliminados conservan su nombre reservado durante 7 días, así que un nuevo despliegue dentro de ese plazo puede fallar.

---

## Prueba local (opcional)

```sh
cp iac/backend.hcl.example iac/backend.hcl
# Editar bucket y configuración en iac/backend.hcl
terraform -chdir=iac init -backend-config=backend.hcl
terraform -chdir=iac validate
terraform -chdir=iac plan -var="db_password=TU_PASSWORD" -var="enable_deletion_protection=false"
```

---

## Pendientes

- **Autenticación:** alinear la autenticación de `APP-01` (JWT propio) con Cognito.
- **Imagen de `APP-01`:** falta construir y publicar en ECR una imagen que escuche en `8080` y responda `/health`; sin ella el ALB marca el servicio como no saludable.
- **Código de las Lambdas:** hoy usan un archivo de relleno (`index.py`).
- **Verificación:** falta Checkov y una prueba de despliegue y destrucción en AWS.
