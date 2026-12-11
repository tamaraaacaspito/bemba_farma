# Análisis Estático de Seguridad IaC con Checkov (`iac/`)

## 1. Estado de ejecución local

**El análisis de Checkov NO se ejecutó en este entorno local.**

Al verificar la disponibilidad de herramientas en la máquina local se comprobó:
- Binario `checkov`: no instalado en `PATH`.
- Python (`3.12`): `No module named checkov`.
- Docker Desktop: instalado pero daemon detenido (`npipe:////./pipe/dockerDesktopLinuxEngine` no disponible).

En consecuencia:
1. **No se afirma** que el escaneo haya pasado ni que existan cero hallazgos.
2. **No se generó** un archivo `iac/.checkov.baseline` de forma automática ni a ciegas.
3. Se dejan preparados la configuración propuesta (`iac/.checkov.yaml`), el workflow CI propuesto (`iac/cicd/checkov-ci.proposed.yml`) y el registro auditable de las excepciones `#checkov:skip` actualmente presentes en el código.

---

## 2. Procedimiento obligatorio antes de crear la baseline

Cuando el equipo ejecute Checkov en un runner de CI o estación con `checkov` instalado:

1. **Ejecutar el escaneo completo sin baseline:**
   ```bash
   checkov -d iac --framework terraform --compact --output cli --output json > checkov-report.json
   ```
2. **Clasificar manualmente todos los hallazgos:**
   - **CRÍTICOS / ALTOS:** corregir en Terraform (no suprimir automáticamente). Solo admiten excepción si existe un control compensatorio verificable y aprobación documentada del equipo.
   - **MEDIOS / BAJOS:** corregir si son rápidos y compatibles con V6, o documentar decisión explícita (FinOps, demo, arquitectura interna).
3. **Generar la baseline solo tras el triaje:**
   ```bash
   checkov -d iac --framework terraform --create-baseline
   ```
   Revisar `iac/.checkov.baseline` línea por línea en un PR dedicado antes de aceptarlo.
4. **Activar falla ante hallazgos nuevos en CI:**
   Descomentar `baseline: .checkov.baseline` en `iac/.checkov.yaml` y `baseline: iac/.checkov.baseline` en `iac/cicd/checkov-ci.proposed.yml` con `soft_fail: false`. Así cualquier recurso nuevo o cambio que introduzca un hallazgo fuera de la baseline aprobada bloqueará el PR.

---

## 3. Registro de excepciones `#checkov:skip` actualmente declaradas en `iac/`

| Archivo y línea | Regla Checkov | Recurso | Tipo | Motivo y control compensatorio | Responsable |
| --- | --- | --- | --- | --- | --- |
| `iac/auth.tf:12` | `CKV_AWS_136` | `aws_cognito_user_pool.clientes` | Aceptada (FinOps) | Se usa plan `ESSENTIALS` (en lugar de `PLUS`/Advanced Security) para optimizar costos por MAU. Control compensatorio: AWS WAF regional asociado al User Pool con rate limit y logging cifrado con redacción de encabezados sensibles. | Equipo Seguridad / Arquitectura (PR1) |
| `iac/auth.tf:96` | `CKV_AWS_136` | `aws_cognito_user_pool.trabajadores` | Aceptada (FinOps) | Se usa plan `ESSENTIALS` por decisión FinOps. Control compensatorio: MFA obligatorio (`totp` o `email` en prod) + AWS WAF regional asociado al User Pool y a su réplica DR si aplica. | Equipo Seguridad / Arquitectura (PR1) |
| `iac/compute.tf:622` | `CKV_AWS_117` | `aws_lambda_function.l04` (`enviar-notificaciones`) | Aceptada (Diseño) | `L04` corre deliberadamente fuera de VPC porque solo interactúa con servicios gestionados AWS (SQS, DynamoDB, SES y SNS), evitando consumo innecesario de ENIs y tráfico NAT. IAM mínimo exclusivo en `aws_iam_role.lambda["l04"]`. | Equipo Cómputo / Serverless (PR3) |
| `iac/ecs.tf:231` | `CKV_AWS_91` | `aws_lb.internal` | **Temporal (Deuda técnica)** | Access logs del ALB interno aún pendientes de configurar bucket policy específica para la cuenta regional de ELB Logging en `aws_s3_bucket.logs`. **Acción pendiente:** habilitar `access_logs` y remover este skip antes del pase a producción. | Equipo ECS / Observabilidad (PR4 / PR5) |
| `iac/ecs.tf:268` | `CKV_AWS_2` | `aws_lb_listener.internal` | Aceptada (Diseño) | Tráfico estrictamente privado en subredes privadas (`VPC Link -> ALB interno :80 -> APP-01 :8080`, protegido por Security Groups dedicados sin exposición pública). TLS 1.2+ se exige en todo el borde público (CloudFront y API Gateway). | Equipo API / ECS (PR4) |

---

## 4. Hallazgos previsibles a revisar en la primera ejecución real

Además de las excepciones ya declaradas, el triaje inicial deberá revisar explícitamente:
- Logs de acceso del ALB interno (`CKV_AWS_91`) y del bucket réplica `docs_dr` si aplica.
- Réplica RDS DR (`database.tf`) respecto a Performance Insights / Enhanced Monitoring cuando `enable_dr_replicas = true`.
- Políticas KMS de `iac/bootstrap/main.tf` (uso de `kms:*` restringido exclusivamente a `arn:aws:iam::<account_id>:root`, patrón estándar requerido por AWS para evitar llaves huérfanas).
- Ausencia de `force_destroy = false` en demo cuando `enable_deletion_protection = false` (aceptable únicamente en `dev`/demo, obligatorio `true` en `prod`).
