# Propuesta CI/CD para Backend `APP-01` (Digest Inmutable + Control Exclusivo via Terraform)

Esta carpeta documenta y propone el flujo de construcción y despliegue del servicio `APP-01` (ECS Fargate ARM64) dentro de `iac/cicd/` sin ejecutar pipelines ni crear recursos en AWS.

---

## 1. Diagnóstico del estado actual en `.github/workflows/`

- `deploy-staging-backend.yml` ejecuta `terraform plan` y `terraform apply` en el mismo job sin compuerta de revisión/aprobación entre plan y apply, y mantiene la imagen por defecto (`busybox` de smoke test) sin construir `backend/Dockerfile`.
- `deploy-production-backend.yml` es actualmente un workflow placeholder (`echo ...`) que no construye imagen, no publica en ECR ni invoca Terraform.

---

## 2. Arquitectura del flujo propuesto (`app01-build-and-deploy.proposed.yml`)

```text
[1. build-image]
  backend/Dockerfile (linux/arm64)
        │
        ▼ push tag inmutable (sha-<commit>)
  ECR (bembafarma-<env>-app-01, IMMUTABLE + scan_on_push)
        │
        ▼ captura digest inmutable (@sha256:...)
[2. terraform-plan]
  terraform -chdir=iac plan -var="app_image_uri=<ecr>@sha256:..." \
                            -var='app_container_command=[]' \
                            -out=tfplan
        │
        ▼ sube artefacto tfplan + publica diff en Step Summary
[Compuerta de Aprobación — GitHub Environment (dev / staging / prod)]
  Revisión humana obligatoria del plan para el entorno objetivo
        │
        ▼
[3. terraform-apply]
  Descarga el tfplan exacto aprobado
  terraform -chdir=iac apply -input=false tfplan
        │
        ▼
  Terraform actualiza aws_ecs_task_definition.app_01 y aws_ecs_service.app_01
  (rolling update 100% min / var.ecs_deployment_maximum_percent max + circuit breaker)
```

---

## 3. Cómo se evita que Terraform y el pipeline compitan por la revisión de ECS

| Riesgo de competencia / drift | Mecanismo de prevención |
| --- | --- |
| **Doble escritor de Task Definition** (pipeline registra revisión con AWS CLI y Terraform intenta revertirla en el siguiente `apply`) | **Terraform es el único dueño** de `aws_ecs_task_definition.app_01` y `aws_ecs_service.app_01.task_definition`. El pipeline **nunca** ejecuta `aws ecs register-task-definition` ni `aws ecs update-service --force-new-deployment`. |
| **Competencia por `desired_count`** entre Terraform y Application Auto Scaling | `iac/ecs.tf` ya declara `lifecycle { ignore_changes = [desired_count] }` en `aws_ecs_service.app_01`, dejando el conteo dinámico exclusivamente a `aws_appautoscaling_target.app_01` (CPU target tracking 60%). |
| **Despliegue de una imagen distinta a la revisada** (tag mutable `:latest` o recompilación entre `plan` y `apply`) | `aws_ecr_repository.app_01` exige `image_tag_mutability = "IMMUTABLE"`, el job `build-image` produce el URI por **digest inmutable** (`<repo>@sha256:<digest>`), y `terraform-apply` aplica exclusivamente el archivo binario `tfplan` generado y revisado en `terraform-plan`. |
| **Ejecuciones concurrentes sobre el mismo entorno** | Se combina `concurrency` en GitHub Actions por entorno (`terraform-deploy-<env>`, `cancel-in-progress: false`) con el bloqueo nativo de S3 (`use_lockfile = true`). |
| **Aplicar cambios no revisados** | El job `terraform-apply` está atado a un **GitHub Environment** (`staging-apply` / `production-apply`) con **Required Reviewers** y protección de rama (`development` para staging, `main` para producción). |
| **Sobreescribir el `CMD` real de `backend/Dockerfile`** | En `iac/variables.tf`, `app_container_command` tiene un comando de smoke test por defecto para `busybox`. Al pasar la imagen real de `APP-01`, el pipeline inyecta explícitamente `-var='app_container_command=[]'` para que ECS ejecute `CMD ["node", "server.js"]`. |

---

## 4. Requisitos técnicos de construcción (`backend/Dockerfile`)

- **Arquitectura obligatoria:** `linux/arm64` (coincide con `cpu_architecture = "ARM64"` en `iac/ecs.tf`). Se construye con `docker/setup-qemu-action` + `docker/setup-buildx-action` y `--platform linux/arm64`.
- **Puerto y health check:** `backend/Dockerfile` expone `PORT=8080` y corre como usuario no privilegiado `node`, alineado con `var.app_port = 8080` y `var.app_health_check_path = "/health"`.
- **Identificación por digest:** el digest se obtiene directamente desde `docker/build-push-action` (`steps.build.outputs.digest`) y se combina con el URI del repositorio ECR:
  ```text
  <account>.dkr.ecr.us-east-1.amazonaws.com/bembafarma-<env>-app-01@sha256:<64-hex>
  ```
- **Escaneo de vulnerabilidades:** `aws_ecr_repository.app_01` tiene `scan_on_push = true`; el pipeline puede consultar los hallazgos antes de habilitar el plan de producción.

---

## 5. Estrategia de rollback sin destruir infraestructura

1. **Rollback automático durante el despliegue:** `aws_ecs_service.app_01` tiene `deployment_circuit_breaker { enable = true, rollback = true }`. Si las tareas nuevas fallan `/health`, ECS detiene el despliegue y conserva la revisión estable previa.
2. **Rollback controlado post-despliegue:** se vuelve a ejecutar el flujo con el parámetro `rollback_image_digest` apuntando al `@sha256:...` anterior conocido como estable, generando un `tfplan` revisado y aprobado.
3. **Regla de oro del diagrama:** nunca ejecutar `terraform destroy` ni revertir automáticamente la base de datos como mecanismo de rollback de código.

---

## 6. Adopción futura (no ejecutado)

Esta propuesta se mantiene dentro de `iac/cicd/app01-build-and-deploy.proposed.yml` como plantilla de referencia para respetar la regla de concentrar los artefactos de infraestructura en `iac/`. Cuando el equipo decida activarla:

1. Configurar los **GitHub Environments** (`dev-apply`, `staging-apply`, `prod-apply`) con revisores obligatorios y ramas permitidas.
2. Verificar que el rol OIDC (`vars.AWS_ROLE_ARN`) incluya permisos mínimos para ECR (`GetAuthorizationToken`, `BatchCheckLayerAvailability`, `InitiateLayerUpload`, `UploadLayerPart`, `CompleteLayerUpload`, `PutImage`) además de los permisos de Terraform.
3. Copiar/adaptar la plantilla a `.github/workflows/` reemplazando los workflows antiguos y validar con un plan revisado.
