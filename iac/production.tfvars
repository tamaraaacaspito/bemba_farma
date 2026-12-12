# Perfil de produccion BembaFarma V6-12 (usado por deploy-production-backend.yml y destroy.yml)
# Nota: db_password se inyecta via secret TF_VAR_db_password y ses_sender_email
# via variable de entorno GitHub SES_SENDER_EMAIL (TF_VAR_ses_sender_email).

environment             = "prod"
enable_dr_replicas      = true
enable_object_lock      = true
worker_mfa_mode         = "email"
worker_account_recovery = "admin_only"

ecs_min_count                  = 2
ecs_desired_count              = 18
ecs_max_count                  = 48
ecs_deployment_maximum_percent = 125

db_instance_class = "db.r6g.xlarge"
redis_node_type   = "cache.r6g.large"

# Memoria en MiB y timeout en segundos.
lambda_sizing = {
  l01 = { memory_size = 512, timeout = 15 }
  l02 = { memory_size = 2048, timeout = 600 }
  l03 = { memory_size = 1024, timeout = 50 }
  l04 = { memory_size = 512, timeout = 55 }
  l05 = { memory_size = 512, timeout = 45 }
  l06 = { memory_size = 512, timeout = 45 }
  l07 = { memory_size = 1024, timeout = 45 }
  l08 = { memory_size = 1024, timeout = 120 }
}

# -1 (sin concurrencia reservada fija) porque las cuentas AWS nuevas tienen cuota inicial
# de 10 ejecuciones Lambda (AWS exige dejar al menos 10 sin reservar). Al aprobar el aumento
# de cuota a 1000 en Service Quotas, restaurar los valores de diseno de production.tfvars.example
# (l01=35, l02=5, l03=15, l04=30, l05=10, l06=10, l07=15, l08=10).
lambda_reserved_concurrency = {
  l01 = -1
  l02 = -1
  l03 = -1
  l04 = -1
  l05 = -1
  l06 = -1
  l07 = -1
  l08 = -1
}
