variable "aws_region" {
  description = "Region de AWS para desplegar la infraestructura"
  type        = string
  default     = "us-east-2"
}

variable "prefix" {
  description = "Prefijo para los nombres de los recursos"
  type        = string
  default     = "bembafarma"
}

variable "environment" {
  description = "Ambiente de despliegue (dev, qa, prod)"
  type        = string
  default     = "dev"
}

variable "vpc_cidr" {
  description = "Rango CIDR para la VPC (10.20.0.0/16 candidato V3)"
  type        = string
  default     = "10.20.0.0/16"
}

variable "public_subnet_cidrs" {
  description = "CIDRs para subredes publicas (NAT Gateway)"
  type        = list(string)
  default     = ["10.20.0.0/24", "10.20.1.0/24"]
}

variable "private_subnet_cidrs" {
  description = "CIDRs para subredes privadas de computo (Lambdas, RDS Proxy)"
  type        = list(string)
  default     = ["10.20.16.0/20", "10.20.32.0/20"]
}

variable "data_subnet_cidrs" {
  description = "CIDRs para subredes privadas de datos (RDS, Redis) — sin ruta publica"
  type        = list(string)
  default     = ["10.20.64.0/24", "10.20.65.0/24"]
}

variable "log_retention_days" {
  description = "Dias de retencion para los logs de CloudWatch"
  type        = number
  default     = 365
}

variable "db_instance_class" {
  description = "Clase de instancia para PostgreSQL RDS"
  type        = string
  default     = "db.t3.medium"
}

variable "db_name" {
  description = "Nombre de la base de datos PostgreSQL"
  type        = string
  default     = "bembafarma"
}

variable "db_username" {
  description = "Usuario maestro de RDS (solo para bootstrap; proxy usa IAM)"
  type        = string
  default     = "bembaadmin"
  sensitive   = true
}

variable "db_password" {
  description = "Contrasena maestra de RDS (inyectar por TF_VAR_db_password en deploy)"
  type        = string
  sensitive   = true
}

variable "redis_node_type" {
  description = "Tipo de nodo para ElastiCache Redis"
  type        = string
  default     = "cache.t3.micro"
}

variable "lambda_reserved_concurrency" {
  description = "Concurrencia reservada por funcion Lambda (baja en dev para no exceder cuota de cuenta)"
  type        = map(number)
  default = {
    l01 = 1
    l02 = 1
    l03 = 1
    l04 = 1
    l05 = 1
    l06 = 1
    l07 = 1
    l08 = 1
  }

  validation {
    condition = toset(keys(var.lambda_reserved_concurrency)) == toset(["l01", "l02", "l03", "l04", "l05", "l06", "l07", "l08"]) && alltrue([
      for value in values(var.lambda_reserved_concurrency) : (value == -1 || value >= 1) && value == floor(value)
    ])
    error_message = "lambda_reserved_concurrency requiere l01-l08 con enteros >= 1 o -1 (sin reserva en cuentas con cuota inicial de 10)."
  }

  validation {
    condition     = sum([for id, value in var.lambda_reserved_concurrency : value > 0 ? value : 0 if id != "l04"]) <= 100
    error_message = "Las Lambdas con acceso SQL no pueden reservar mas de 100 ejecuciones en total."
  }
}

variable "lambda_sizing" {
  description = "Memoria MiB y timeout en segundos para cada funcion Lambda."
  type = map(object({
    memory_size = number
    timeout     = number
  }))
  default = {
    l01 = { memory_size = 256, timeout = 29 }
    l02 = { memory_size = 512, timeout = 300 }
    l03 = { memory_size = 256, timeout = 50 }
    l04 = { memory_size = 256, timeout = 55 }
    l05 = { memory_size = 256, timeout = 55 }
    l06 = { memory_size = 256, timeout = 55 }
    l07 = { memory_size = 256, timeout = 55 }
    l08 = { memory_size = 256, timeout = 240 }
  }

  validation {
    condition = toset(keys(var.lambda_sizing)) == toset(["l01", "l02", "l03", "l04", "l05", "l06", "l07", "l08"]) && alltrue([
      for config in values(var.lambda_sizing) : config.memory_size >= 128 && config.memory_size <= 10240 && config.memory_size == floor(config.memory_size) && config.timeout >= 1 && config.timeout <= 900 && config.timeout == floor(config.timeout)
    ])
    error_message = "lambda_sizing requiere l01-l08, memoria entera de 128 a 10240 MiB y timeout entero de 1 a 900 segundos."
  }

  validation {
    condition     = try(var.lambda_sizing.l01.timeout <= 29, false)
    error_message = "El timeout de L01 debe ser como maximo 29 segundos por API Gateway."
  }
}

variable "enable_deletion_protection" {
  description = "Proteccion contra borrado en RDS, DynamoDB y Cognito (desactivar para destroy rapido en pruebas)"
  type        = bool
  default     = true
}

variable "alert_email" {
  description = "Correo electronico para alarmas SNS del equipo"
  type        = string
  default     = ""
}

variable "domain_name" {
  description = "Dominio principal (ej: bembafarma.com.pe). Dejar vacio si no hay Route 53"
  type        = string
  default     = ""
}

variable "ecs_cpu" {
  description = "CPU units para la tarea Fargate de APP-01 (2048 = 2 vCPU, según lamina 04)"
  type        = number
  default     = 2048

  validation {
    condition     = contains([256, 512, 1024, 2048, 4096, 8192, 16384], var.ecs_cpu)
    error_message = "ecs_cpu debe ser un valor valido de Fargate."
  }
}

variable "ecs_memory" {
  description = "Memoria MiB para la tarea Fargate de APP-01 (4096 = 4 GiB, según lamina 04)"
  type        = number
  default     = 4096
}

variable "ecs_desired_count" {
  description = "Tareas APP-01 al crear el servicio; despues las ajusta el autoescalado."
  type        = number
  default     = 2

  validation {
    condition     = var.ecs_desired_count >= 1
    error_message = "ecs_desired_count debe ser al menos 1."
  }
}

variable "ecs_min_count" {
  description = "Minimo de tareas APP-01 para el autoescalado."
  type        = number
  default     = 2

  validation {
    condition     = var.ecs_min_count >= 1
    error_message = "ecs_min_count debe ser al menos 1."
  }
}

variable "ecs_max_count" {
  description = "Maximo de tareas APP-01 para el autoescalado."
  type        = number
  default     = 2
}

variable "ecs_deployment_maximum_percent" {
  description = "Techo de tareas durante el rolling update de APP-01. Con 2 tareas se requiere al menos 150."
  type        = number
  default     = 150

  validation {
    condition     = var.ecs_deployment_maximum_percent > 100 && var.ecs_deployment_maximum_percent <= 200
    error_message = "ecs_deployment_maximum_percent debe estar entre 101 y 200."
  }
}

variable "app_image_uri" {
  description = "Imagen de APP-01. Por defecto una imagen de smoke test; en staging/prod usar el digest de ECR."
  type        = string
  default     = "public.ecr.aws/docker/library/busybox:latest"
}

variable "app_container_command" {
  description = "Comando de la imagen de smoke test. Dejar [] para usar el CMD del Dockerfile de APP-01."
  type        = list(string)
  default     = ["sh", "-c", "mkdir -p /www && echo ok > /www/health && httpd -f -p 8080 -h /www"]
}

variable "app_port" {
  description = "Puerto interno de APP-01 (ALB interno :80 -> tarea :8080)"
  type        = number
  default     = 8080
}

variable "app_health_check_path" {
  description = "Path de health check del Target Group"
  type        = string
  default     = "/health"
}

variable "app_db_user" {
  description = "Usuario PostgreSQL de APP-01 para rds-db:connect via RDS Proxy (auth IAM)"
  type        = string
  default     = "bemba_app"
}

variable "enable_dr_replicas" {
  description = "Habilita recursos DR en us-west-2 para RDS, S3, Backup, Secrets Manager, ECR y, si se configura remitente, SES. No habilita replicas de Cognito."
  type        = bool
  default     = false
}

variable "worker_mfa_mode" {
  description = "Factor MFA obligatorio para trabajadores: totp o email mediante SES."
  type        = string
  default     = "totp"

  validation {
    condition     = contains(["totp", "email"], var.worker_mfa_mode)
    error_message = "worker_mfa_mode debe ser totp o email."
  }
}

variable "worker_account_recovery" {
  description = "Recuperacion para MFA email: admin_only o verified_phone_number; debe elegirse explicitamente."
  type        = string
  default     = ""

  validation {
    condition     = contains(["", "admin_only", "verified_phone_number"], var.worker_account_recovery)
    error_message = "worker_account_recovery debe ser vacio, admin_only o verified_phone_number."
  }
}

variable "enable_object_lock" {
  description = "Habilita Object Lock en S3 docs. Desactivado en dev para permitir destroy."
  type        = bool
  default     = false
}
