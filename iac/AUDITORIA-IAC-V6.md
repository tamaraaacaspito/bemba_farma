# Correspondencia del diagrama BEMBAV6-12 con Terraform (`iac/`)

Base de comparación: `7a61e98` (`feat/v6-alineacion-final`, que integra PR #14 `6ff5bea`) + commits de alineación en `feat/v6-alineacion-iac`.
**Fuente verificada directamente:** `BEMBAV6-12.excalidraw` (1.039 elementos de texto distribuidos en las láminas de arquitectura, seguridad/redes, operación/continuidad y flujos funcionales). `[P]` indica propuesta cuantitativa, `[D]` decisión de negocio por ratificar y `[V]` validación pendiente en el diagrama. La comparación es estática y no demuestra el estado activo en AWS ni la funcionalidad de negocio de la aplicación.

---

## 1. Matriz de correspondencia actualizada

| Lámina y elemento | Archivos Terraform / Repo | Estado y corrección o pendiente |
| --- | --- | --- |
| Mapa general: API REST → VPC Link → NLB :80 → ALB interno → ECS | `iac/api.tf`, `iac/ecs.tf`, `iac/network.tf` | Coincide en la cadena principal. NLB puente conservado. |
| Acceso 1/5: CloudFront, S3 OAC, WAF, API, rutas y webhook L01 | `iac/cdn.tf`, `iac/security.tf`, `iac/api.tf` | Coincide en recursos y conexiones principales. API usa autorizadores separados por pool (`clientes` / `trabajadores`) y rutas proxy hacia `APP-01`. |
| Acceso 1/5: SPA pública (`/`) y sistema interno (`/interno/`) | `iac/cdn.tf`, `frontend/`, `web-institucional/`, `iac/tests/frontend-spa-routes.test.js` | **Alineado en esta rama:** `frontend` (Sistema de Gestión) compila y enruta bajo `/interno/` (`base: '/interno/'`, `BrowserRouter basename`, redirecciones con `BASE_URL`, `nginx.conf`); `web-institucional` (tienda pública) compila en `/` (`base: '/'`), consistente con `spa_rewrite` en `iac/cdn.tf`. |
| Acceso/DR: dominio, DNS y certificados | `iac/cdn.tf`, `iac/variables.tf` | Pendiente externo: no hay recursos Route 53/ACM declarados; CloudFront usa certificado predeterminado. Definir dominio, certificados y propiedad externa antes de añadir recursos. |
| Red 2/5: VPC, dos AZ, subredes, NAT, rutas, SG y endpoints (S3, SQS, Secrets Manager) | `iac/network.tf`, `iac/locals.tf`, `iac/api.tf` | Coincide en topología, subredes privadas/datos, SG referenciados y endpoints VPC. |
| Autorización 3/5: ownership, sucursal, roles empresariales | `iac/api.tf`, `iac/auth.tf`, `iac/ecs.tf` | Parcial (capa de aplicación): el alcance por grupo/pool está en Cognito y API Gateway; la autorización fina por sucursal/ownership pertenece a `APP-01`. |
| IAM 4/5: ejecución y permisos Lambda y ECS | `iac/compute.tf`, `iac/database.tf`, `iac/ecs.tf` | Alineado en IaC: ocho roles IAM individuales para L01–L08 con permisos de negocio separados. Pendiente de base de datos: separar privilegios SQL del usuario compartido `bemba_jobs` (L02/L05/L06) en PostgreSQL. |
| Identidad 5/5: pools, grupos y MFA de trabajadores | `iac/auth.tf`, `iac/security.tf`, `iac/*.tfvars.example` | `dev` usa TOTP obligatorio (`worker_mfa_mode = "totp"`). `production.tfvars.example` declara MFA obligatorio por correo con SES (`worker_mfa_mode = "email"`) y recuperación `admin_only`; transición desde TOTP y envío SES siguen sin prueba en AWS. |
| Identidad/DR: MRR de trabajadores; clientes reconstruibles | `iac/auth.tf`, `iac/security.tf`, `iac/variables.tf` | Pendiente por soporte del proveedor AWS `5.100.0` (`hashicorp/terraform-provider-aws#48227`): existe la réplica KMS Cognito en `us-west-2`, pero no el recurso declarativo de réplica Cognito MRR ni su WAF regional `[V]`. |
| E-commerce 1/7 a Administración 7/7 (lógica funcional) | `iac/api.tf`, `iac/compute.tf`, `iac/database.tf`, `iac/storage.tf`, `iac/ecs.tf` | Infraestructura alineada (colas Q03/Q04 con batch 1 y 10/5 s, visibilidad 300 s / 335 s, DLQs 14 d, L04 fuera de VPC, Scheduler con DLQ cifrada dedicada). La lógica funcional real de `APP-01` y `L01–L08` corresponde a implementación de aplicación. |
| Paquetes y handlers Lambda (`L01–L08`) | `iac/compute.tf`, `iac/lambdas/l01/`..`l08/`, `iac/tests/lambda-packages.test.js` | **Alineado en esta rama:** se eliminó el `iac/index.py` compartido y se crearon ocho carpetas independientes (`iac/lambdas/l01/`..`l08/`), cada una con su propio ZIP generado por Terraform (`iac/.build/lambdas/l0X.zip`) y handler placeholder identificado explícitamente como código de prueba (`PLACEHOLDER_TEST_HANDLER = True`). |
| Estado de Terraform y recuperación DR (`us-west-2`) | `iac/bootstrap/`, `iac/backend.hcl.example`, `iac/tests/bootstrap-state.test.js` | **Alineado en esta rama:** creado módulo raíz independiente `iac/bootstrap/` (sin backend remoto) con bucket S3 versionado, cifrado KMS CMK, `BlockPublicAccess`, `DenyNonTLS`, logs de acceso, bloqueo nativo S3 (`use_lockfile = true`) y S3 CRR condicional a `us-west-2` (`enable_state_replication = false` en demo, `true` en producción, `delete_marker_replication = Disabled`), con procedimiento de recuperación documentado en `iac/bootstrap/README.md`. |
| CI/CD 1/5: OIDC, artefactos inmutables, ECR y despliegue ECS | `iac/ecs.tf`, `iac/cicd/README.md`, `iac/cicd/app01-build-and-deploy.proposed.yml`, `iac/tests/cicd-proposal.test.js` | **Propuesta documentada en esta rama:** ECR usa tags `IMMUTABLE` y `scan_on_push = true`; `iac/cicd/` define el flujo `build-image (linux/arm64 + @sha256:...)` → `terraform-plan (-out=tfplan)` → aprobación de entorno → `terraform-apply tfplan`, manteniendo a Terraform como dueño exclusivo de la Task Definition y Service de ECS (`ignore_changes = [desired_count]`, cero llamadas `aws ecs` en CI). Pendiente de activar en `.github/workflows/` y probar en AWS. |
| Seguridad estática IaC (Checkov) | `iac/.checkov.yaml`, `iac/CHECKOV.md`, `iac/cicd/checkov-ci.proposed.yml`, `iac/tests/checkov-proposal.test.js` | **Propuesta documentada en esta rama (sin ejecución local):** Checkov no está instalado localmente; no se ejecutó el escaneo ni se fabricó una baseline automática. Se documentaron las 5 excepciones `#checkov:skip` existentes (4 de diseño/FinOps + 1 deuda temporal `CKV_AWS_91` para access logs del ALB) y el flujo de triaje previo a activar baseline en CI. |
| DR 2–3/5: SQL, S3 CRR, Backup, ECR y Secrets Manager | `iac/database.tf`, `iac/storage.tf`, `iac/backup.tf`, `iac/ecs.tf`, `iac/security.tf`, `iac/*.tfvars.example` | Alineado en código para `enable_dr_replicas = true`: réplica RDS DR, S3 CRR selectivo, Backup vault/copia DR, replicación ECR hacia `us-west-2` y réplicas de Secrets Manager en `us-west-2` (más SES DR si hay remitente). Pendiente: pruebas de failover/restauración reales y valores reales de secretos. |
| Operación 4/5: CloudWatch, SNS, CloudTrail y alarmas | `iac/observability.tf`, `iac/security.tf`, `iac/network.tf` | Alineado en métricas de plataforma (ECS, ALB, RDS, Redis, réplica DR, edad/mensajes de colas SQS, ausencia de jobs Scheduler, errores y throttles de las 8 Lambdas, CloudTrail multirregión). Pendiente: métricas de negocio emitidas por `APP-01` y access logs del ALB interno (`CKV_AWS_91`). |
| Capacidad 5/5: ECS, RDS Proxy y Lambda | `iac/variables.tf`, `iac/ecs.tf`, `iac/database.tf`, `iac/compute.tf`, `iac/production.tfvars.example` | Alineado en código: ECS autoscaling CPU 60% (`min 2 / base 18 / pico 48` en prod) con techo de rolling update configurable (`150%` en `dev` para 2 tareas; `125%` en `prod`, donde el diagrama exige `desired ≥ 4` durante despliegue para mantener `minHealthy 100%`), RDS Proxy con tope `max_connections_percent = 70` (280 sobre 400 en `db.r6g.xlarge`), memoria/timeout y concurrencia reservada por Lambda (`sum <= 100` en Lambdas SQL + `30` en L04 sin SQL). Pendiente: pruebas de carga reales N-1. |

---

## 2. Matriz IAM Lambda (8 roles independientes)

| Función | Carpeta de paquete | Rol Terraform | Permisos de negocio declarados (además de soporte operativo) |
| --- | --- | --- | --- |
| L01 (`procesar-webhook-pago`) | `iac/lambdas/l01/` | `lambda["pagos"]` | SQL pagos, secretos de pago y firma webhook, Redis. |
| L02 (`generar-reportes`) | `iac/lambdas/l02/` | `lambda["jobs"]` | SQL jobs, S3 `reportes/*`; sin Q03/Q04 ni Redis. |
| L03 (`emitir-documento-fiscal`) | `iac/lambdas/l03/` | `lambda["fiscal"]` | SQL fiscal, secreto Nubefact, S3 fiscal (`comprobantes/*`, `guias/*`) y consumo Q03. |
| L04 (`enviar-notificaciones`) | `iac/lambdas/l04/` | `lambda["notificaciones"]` | Consumo Q04, DynamoDB, SES y SNS; **fuera de VPC**, sin SQL. |
| L05 (`liberar-reservas`) | `iac/lambdas/l05/` | `lambda["l05"]` | SQL jobs y Redis; sin S3 reportes ni publicación Q03/Q04. |
| L06 (`publicar-outbox`) | `iac/lambdas/l06/` | `lambda["l06"]` | SQL jobs y publicación Q03/Q04; sin S3 reportes ni Redis. |
| L07 (`conciliar-pagos`) | `iac/lambdas/l07/` | `lambda["l07"]` | SQL pagos, secreto de pago y Redis; sin secreto de firma webhook. |
| L08 (`conciliar-fiscal`) | `iac/lambdas/l08/` | `lambda["l08"]` | SQL fiscal, secreto Nubefact y S3 fiscal; sin consumo Q03. |

---

## 3. Sizing y concurrencia Lambda: `dev` vs `prod`

| Función | Memoria `dev` | Memoria `prod` | Timeout `dev` | Timeout `prod` | Concurrencia `dev` | Concurrencia `prod` |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| L01 | 256 MiB | 512 MiB | 29 s | 15 s | 1 | 35 |
| L02 | 512 MiB | 2048 MiB | 300 s | 600 s | 1 | 5 |
| L03 | 256 MiB | 1024 MiB | 50 s | 50 s | 1 | 15 |
| L04 | 256 MiB | 512 MiB | 55 s | 55 s | 1 | 30 |
| L05 | 256 MiB | 512 MiB | 55 s | 45 s | 1 | 10 |
| L06 | 256 MiB | 512 MiB | 55 s | 45 s | 1 | 10 |
| L07 | 256 MiB | 1024 MiB | 55 s | 45 s | 1 | 15 |
| L08 | 256 MiB | 1024 MiB | 240 s | 120 s | 1 | 10 |

- Visibilidad SQS verificada: `Q03` = `300 s` (`6 × 50 s`), `Q04` = `335 s` (`6 × 55 s + 5 s` de ventana).
- Suma de concurrencia reservada en Lambdas con acceso SQL (`L01, L02, L03, L05, L06, L07, L08`): `35 + 5 + 15 + 10 + 10 + 15 + 10 = 100` (validado en `iac/variables.tf`).

---

## 4. Perfiles de entorno (`iac/dev.tfvars.example` y `iac/production.tfvars.example`)

| Perfil | `enable_dr_replicas` | `enable_deletion_protection` | `enable_object_lock` | `worker_mfa_mode` |
| --- | ---: | ---: | ---: | --- |
| Demo / `dev` | `false` | configurable (`false` solo para sandbox desechable) | `false` | `totp` |
| Producción (`prod`) | `true` | `true` | `true` (sujeto a política/Legal Hold) | `email` (`worker_account_recovery = "admin_only"`) |

---

## 5. Procedimiento de recuperación administrada de trabajadores (MFA por correo en `prod`)

1. El trabajador solicita recuperación por el canal interno aprobado (sin enviar contraseñas, códigos MFA ni secretos).
2. Un administrador de identidad verifica vigencia laboral y un segundo canal corporativo previamente registrado (no basta el correo en recuperación).
3. Se registra solicitud, evidencias mínimas y aprobación; ante duda de identidad se detiene y escala a seguridad.
4. El administrador ejecuta el restablecimiento administrativo en Cognito entregando contraseña temporal por canal independiente, sin desactivar MFA.
5. Se verifica la restauración y se auditan los eventos en CloudTrail.

---

## 6. Pendientes explícitos fuera de esta entrega estática

1. Ejecutar **Checkov** en un entorno/CI con `checkov` instalado, clasificar todos los hallazgos manualmente y solo entonces aprobar `iac/.checkov.baseline`.
2. Habilitar **access logs del ALB interno** (`CKV_AWS_91` en `iac/ecs.tf`) agregando la policy de ELB Logging al bucket de logs.
3. Activar en `.github/workflows/` el flujo propuesto en `iac/cicd/app01-build-and-deploy.proposed.yml` con GitHub Environments protegidos por aprobadores.
4. Sustituir los handlers placeholder de `iac/lambdas/l01..l08/index.py` y la imagen smoke test de `APP-01` por código productivo y digest ECR real.
5. Verificar en AWS real: transición MFA `email` + SES en ambas regiones, soporte futuro de Cognito MRR (`#48227`) y WAF regional DR `[V]`, Route 53/ACM si se define dominio, separación de usuarios SQL para `bemba_jobs`, métricas de negocio (`p95`, pagos >30 min, fiscal >15 min), y pruebas de carga N-1 / failover DR.
