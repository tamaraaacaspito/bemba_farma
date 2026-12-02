# BembaFarma — Infraestructura como Código (V3)

Infraestructura en AWS para el sistema de gestión modular de **BembaFarma** (`drogueria-eka`), definida con Terraform en la carpeta `iac/` y desplegada con GitHub Actions.

---

## Arquitectura y recursos principales (`us-east-1`)

- **Red (`iac/network.tf`)**: VPC `10.20.0.0/16`, 6 subredes en 2 AZ (públicas, cómputo privado y datos aislados), 2 NAT Gateways, 9 Security Groups por capacidad, 3 VPC Endpoints (S3, SQS, Secrets Manager) y VPC Flow Logs con KMS.
- **CDN y Frontend (`iac/cdn.tf`, `iac/storage.tf`)**: 1 distribución CloudFront con 3 OACs y 4 comportamientos (`/*`, `/interno/*`, `/documentos-clientes/*`, `/documentos-internos/*`) hacia 4 buckets S3 (`web_ecommerce`, `web_interno`, `docs`, `logs`).
- **Autenticación (`iac/auth.tf`)**: 2 User Pools de Amazon Cognito (`clientes` con MFA opcional y `trabajadores` con MFA obligatorio y 5 grupos: `VENDEDOR`, `ALMACENERO`, `SUPERVISOR`, `REPARTIDOR`, `ADMIN`).
- **API y Cómputo (`iac/api.tf`, `iac/compute.tf`)**: API Gateway REST v1 regional con 2 autorizadores Cognito y 18 rutas; 22 funciones AWS Lambda (`L01`–`L22`) con Code Signing, SQS Event Source Mappings (`q-comprobantes`, `q-notificaciones`) y EventBridge Scheduler (`L18`, `L21`, `L22`).
- **Datos y Mensajería (`iac/database.tf`, `iac/storage.tf`)**: RDS PostgreSQL 16 Multi-AZ con RDS Proxy (IAM Auth), ElastiCache Redis 7.1 Multi-AZ, DynamoDB `l20_idempotencia`, Secrets Manager (4 secretos) y 2 colas SQS con sus DLQs.
- **Seguridad y Observabilidad (`iac/security.tf`, `iac/observability.tf`)**: KMS CMK con rotación, WAF Regional (API Gateway), WAF Global (CloudFront), CloudTrail multi-región, SNS y alarmas CloudWatch.

---

## Estructura del proyecto

```text
iac/
  api.tf
  auth.tf
  backend.hcl.example
  cdn.tf
  compute.tf
  database.tf
  index.py
  locals.tf
  network.tf
  observability.tf
  outputs.tf
  provider.tf
  security.tf
  storage.tf
  variables.tf
.github/workflows/
  deploy-staging-backend.yml   # Init, Validate, Plan y Apply en push a development
  destroy.yml                  # Destroy manual vía workflow_dispatch
  verify-OICD.yml              # Verificación de credenciales OIDC
```

---

## Requisitos previos

1. Bucket S3 para el estado remoto de Terraform (con cifrado, versionado y bloqueo de acceso público).
2. Proveedor OIDC de GitHub registrado en AWS IAM y un rol IAM para GitHub Actions.
3. Entorno `dev` configurado en GitHub con:
   - Variables: `AWS_REGION` (`us-east-1`), `AWS_ROLE_ARN`, `TF_STATE_BUCKET`.
   - Secret: `TF_VAR_db_password` (la variable `db_password` es sensible y no tiene valor por defecto).

---

## Cómo desplegar (GitHub Actions)

1. Hacer push o merge a la rama `development`.
2. Abrir la pestaña **Actions** y verificar que el workflow `deploy` (`deploy-staging-backend.yml`) complete Init, Validate, Plan y Apply sobre `iac/`.
3. Al finalizar, revisar los outputs principales: `api_url`, `cloudfront_domain_name`, `cognito_clientes_pool_id`, `cognito_trabajadores_pool_id`, `rds_proxy_endpoint` y `redis_primary_endpoint`.

---

## Cómo destruir (GitHub Actions)

> **Nota:** Para destruir la infraestructura en entornos de prueba/demo académica, asegurarse de desplegar con `enable_deletion_protection = false` (por ejemplo mediante `TF_VAR_enable_deletion_protection=false`).

1. Ir a **Actions**, seleccionar el workflow `destroy` (`destroy.yml`) y pulsar **Run workflow**.
2. Verificar en los logs que finalice con `Destroy complete!`.

---

## Prueba local (opcional)

```sh
cp iac/backend.hcl.example iac/backend.hcl
# Editar bucket y configuración en iac/backend.hcl
terraform -chdir=iac init -backend-config=iac/backend.hcl
terraform -chdir=iac validate
terraform -chdir=iac plan -var="db_password=TU_PASSWORD" -var="enable_deletion_protection=false"
```
