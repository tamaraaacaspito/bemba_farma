# Bootstrap del Estado Remoto de Terraform (`iac/bootstrap/`)

Configuración Terraform **independiente** del stack principal (`iac/`) encargada de aprovisionar el bucket S3 de estado remoto, su clave KMS, los logs de acceso y la replicación cross-region opcional hacia `us-west-2`.

> **Nota sobre correspondencia con el diagrama:** En el repositorio local no existe `BEMBAV6-12.excalidraw`; la referencia verificada corresponde a `BEMBAV6.9.excalidraw` y a `iac/AUDITORIA-IAC-V6.md` (que mapea la versión V6-12). El diagrama especifica explícitamente: *"Terraform state en S3 versionado con bloqueo; copia recuperable en us-west-2. No destruir infraestructura ni revertir datos automáticamente para rollback de código."* Por tanto, la replicación del estado **no** se trata como una excepción manual, sino como una capacidad automatizada de producción (S3 CRR) controlada por `enable_state_replication`.

---

## 1. Inicialización del bootstrap y almacenamiento de su propio estado

Este módulo **no declara** `backend "s3"` para evitar una dependencia circular (el bucket aún no existe cuando se ejecuta por primera vez).

- **Inicialización local (solo validación sin AWS):**
  ```bash
  terraform -chdir=iac/bootstrap init -backend=false
  terraform -chdir=iac/bootstrap validate
  ```
- **Inicialización real (una sola vez por cuenta/entorno, fuera del stack de demo):**
  1. Un operador con permisos administrativos ejecuta `terraform -chdir=iac/bootstrap init` y revisa un plan explícito antes de aplicar.
  2. El archivo `iac/bootstrap/terraform.tfstate` generado **nunca debe subirse a Git** (ya está ignorado por `.gitignore`).
  3. **Dónde se almacena el estado del bootstrap:**
     - **Opción recomendada (operación estándar):** resguardado cifrado en una bóveda segura de administración del equipo (o en un bucket administrativo de gobierno de cuenta separado del ciclo de vida del producto) con control de cambios restringido a administradores de plataforma.
     - **Alternativa de madurez avanzada:** una vez creado el bucket primario, se puede migrar el estado del propio bootstrap a una clave separada (`bootstrap/terraform.tfstate`) dentro de un bucket de gobierno independiente, nunca mezclado con `iac/terraform.tfstate` para que un `destroy` del entorno no comprometa el bootstrap.

---

## 2. Versionado, cifrado, bloqueo y control de acceso

| Control | Implementación en `iac/bootstrap/main.tf` |
| --- | --- |
| **Versionado** | `aws_s3_bucket_versioning.tfstate` en `Enabled`; las versiones no vigentes se retienen `var.noncurrent_version_retention_days` (mínimo 30, por defecto 90 días) para poder recuperar estados previos. |
| **Cifrado en reposo** | `aws_kms_key.tfstate` (CMK dedicada con rotación anual `enable_key_rotation = true`) + SSE-KMS con `bucket_key_enabled = true`. La bucket policy `DenyIncorrectEncryptionHeader` rechaza escrituras sin `aws:kms`. |
| **Cifrado en tránsito** | Política `DenyNonTLS` en todos los buckets (estado, logs y réplicas DR) que rechaza peticiones con `aws:SecureTransport = false`. |
| **Bloqueo de estado** | Bloqueo nativo de S3 mediante `use_lockfile = true` en `iac/backend.hcl` (compatible con Terraform `>= 1.10`, alineado con el `backend.hcl.example` del repositorio; elimina la necesidad de una tabla DynamoDB dedicada para locks). |
| **Acceso y auditoría** | `BlockPublicAccess` en los 4 flags, `BucketOwnerEnforced` (sin ACLs), Server Access Logging hacia `aws_s3_bucket.tfstate_logs`, y restricción opcional por `var.allowed_principal_arns` (rol OIDC de CI/CD + rol administrativo) mediante `DenyUnauthorizedStatePrincipals`. |

---

## 3. Replicación correspondiente a producción

| Entorno | `enable_state_replication` | `enable_deletion_protection` | Comportamiento |
| --- | --- | --- | --- |
| **Demo / `dev`** | `false` (default) | `true` (o `false` solo si se destruirá un sandbox) | Crea únicamente el bucket primario, logs y KMS en `us-east-1`. Sin costo ni recursos DR adicionales. |
| **Producción (`prod`)** | `true` | `true` | Crea además `aws_kms_key.tfstate_dr`, `aws_s3_bucket.tfstate_dr`, `aws_s3_bucket.tfstate_dr_logs`, rol IAM de replicación (`tfstate-crr-role`) y regla S3 CRR desde `us-east-1` hacia `us-west-2` con `sse_kms_encrypted_objects = Enabled` y `delete_marker_replication = Disabled`. |

La opción `delete_marker_replication = Disabled` protege intencionalmente la copia de `us-west-2`: un borrado accidental del objeto de estado en `us-east-1` no borra la copia recuperable en DR.

---

## 4. Procedimiento de recuperación del estado en la región secundaria (`us-west-2`)

En caso de indisponibilidad prolongada de `us-east-1` durante un escenario de DR:

1. **Verificar integridad en `us-west-2`:** confirmar en el bucket réplica (`<state_bucket_name>-dr`) la última versión replicada de `<prefix>/<env>/terraform.tfstate` y verificar que no exista un archivo `.tflock` huérfano activo.
2. **Preparar configuración de backend DR:** generar un archivo `backend-dr.hcl` apuntando a la copia en `us-west-2`:
   ```hcl
   bucket       = "<dr_state_bucket_name>"
   key          = "bembafarma/prod/terraform.tfstate"
   region       = "us-west-2"
   encrypt      = true
   kms_key_id   = "<dr_state_kms_key_arn>"
   use_lockfile = true
   ```
3. **Reconfigurar el cliente Terraform hacia DR (sin modificar recursos todavía):**
   ```bash
   terraform -chdir=iac init -reconfigure -backend-config=backend-dr.hcl
   ```
4. **Inspeccionar sin aplicar cambios destructivos:** ejecutar una revisión de solo lectura (`terraform state list` y plan revisado) para confirmar que Terraform lee el estado replicado correctamente antes de cualquier acción de failover.
5. **Política de rollback segura:** tal como indica el diagrama, **nunca** destruir infraestructura ni revertir datos automáticamente para un rollback de código; el rollback de aplicación se realiza mediante el digest anterior de `APP-01` vía plan aprobado.

---

## 5. Recursos del backend que deben permanecer fuera del stack de la demo (`iac/`)

Los siguientes recursos tienen un ciclo de vida distinto al stack de la aplicación y **no** deben declararse ni destruirse dentro de `iac/`:

1. **Bucket S3 de estado remoto** (`aws_s3_bucket.tfstate`) y su política de acceso.
2. **Bucket S3 de logs de acceso del estado** (`aws_s3_bucket.tfstate_logs`).
3. **Clave KMS del estado** (`aws_kms_key.tfstate` y alias).
4. **Recursos DR del estado en `us-west-2`** (`tfstate_dr`, `tfstate_dr_logs`, `tfstate_dr` KMS y rol `tfstate_replication`).
5. **Proveedor OIDC de GitHub Actions y rol IAM de despliegue CI/CD** (identidad que asume el pipeline para ejecutar `plan`/`apply` sobre `iac/`).

Mantener estos componentes fuera de `iac/` garantiza que un `terraform destroy` de la demo no destruya el propio archivo de estado, el mecanismo de bloqueo ni las credenciales OIDC del repositorio.
