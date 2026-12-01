variable "fila_modo" {
  type    = string
  default = "rabbitmq"
  validation {
    condition     = contains(["rabbitmq", "sqs"], var.fila_modo)
    error_message = "Use rabbitmq ou sqs em fila_modo."
  }
}

variable "cidr_painel_rabbitmq" {
  type    = list(string)
  default = []
  validation {
    condition     = alltrue([for cidr in var.cidr_painel_rabbitmq : can(cidrnetmask(cidr)) && cidr != "0.0.0.0/0"])
    error_message = "Informe blocos CIDR IPv4 restritos para o painel do RabbitMQ."
  }
}

locals {
  habilitar_rabbitmq      = local.habilitar_servicos && var.fila_modo == "rabbitmq"
  rabbitmq_porta_amqp     = 5672
  rabbitmq_porta_gestao   = 15672
  rabbitmq_max_tentativas = "3"
  rabbitmq_conteiner      = "rabbitmq"
  rabbitmq_prefixo_painel = "/rabbitmq"
  rabbitmq_gestao_url     = "http://rabbitmq-gestao:${local.rabbitmq_porta_gestao}${local.rabbitmq_prefixo_painel}"
  segredos_rabbitmq = local.habilitar_rabbitmq ? {
    RABBITMQ_URL     = aws_secretsmanager_secret.rabbitmq["RABBITMQ_URL"].arn
    RABBITMQ_USUARIO = aws_secretsmanager_secret.rabbitmq["RABBITMQ_USUARIO"].arn
    RABBITMQ_SENHA   = aws_secretsmanager_secret.rabbitmq["RABBITMQ_SENHA"].arn
  } : {}
  valores_rabbitmq = local.habilitar_rabbitmq ? {
    RABBITMQ_USUARIO = random_password.rabbitmq_usuario[0].result
    RABBITMQ_SENHA   = random_password.rabbitmq_senha[0].result
    RABBITMQ_URL     = "amqp://${random_password.rabbitmq_usuario[0].result}:${random_password.rabbitmq_senha[0].result}@rabbitmq:${local.rabbitmq_porta_amqp}"
  } : {}
}

resource "random_password" "rabbitmq_usuario" {
  count   = local.habilitar_rabbitmq ? 1 : 0
  length  = 16
  special = false
  upper   = false
  numeric = false
}

resource "random_password" "rabbitmq_senha" {
  count   = local.habilitar_rabbitmq ? 1 : 0
  length  = 40
  special = false
}

resource "aws_secretsmanager_secret" "rabbitmq" {
  for_each                = toset(local.habilitar_rabbitmq ? ["RABBITMQ_URL", "RABBITMQ_USUARIO", "RABBITMQ_SENHA"] : [])
  name                    = "prdal-demo/${each.key}"
  recovery_window_in_days = 0
}

resource "aws_secretsmanager_secret_version" "rabbitmq" {
  for_each      = aws_secretsmanager_secret.rabbitmq
  secret_id     = each.value.id
  secret_string = local.valores_rabbitmq[each.key]
}

resource "aws_cloudwatch_log_group" "rabbitmq" {
  count             = local.habilitar_rabbitmq ? 1 : 0
  name              = "/ecs/prdal-demo-rabbitmq"
  retention_in_days = 7
}

resource "aws_iam_role" "rabbitmq_execucao" {
  count = local.habilitar_rabbitmq ? 1 : 0
  name  = "prdal-demo-rabbitmq-execucao"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "ecs-tasks.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "rabbitmq_execucao" {
  count      = local.habilitar_rabbitmq ? 1 : 0
  role       = aws_iam_role.rabbitmq_execucao[0].name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

resource "aws_iam_role_policy" "rabbitmq_segredos" {
  count = local.habilitar_rabbitmq ? 1 : 0
  name  = "ler-segredos"
  role  = aws_iam_role.rabbitmq_execucao[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["secretsmanager:GetSecretValue"]
      Resource = [local.segredos_rabbitmq.RABBITMQ_USUARIO, local.segredos_rabbitmq.RABBITMQ_SENHA]
    }]
  })
}

resource "aws_ecs_task_definition" "rabbitmq" {
  count                    = local.habilitar_rabbitmq ? 1 : 0
  family                   = "prdal-demo-rabbitmq"
  network_mode             = "awsvpc"
  requires_compatibilities = ["FARGATE"]
  cpu                      = 512
  memory                   = 1024
  execution_role_arn       = aws_iam_role.rabbitmq_execucao[0].arn
  container_definitions = jsonencode([
    {
      name      = local.rabbitmq_conteiner
      image     = "rabbitmq:4.1-management"
      essential = true
      portMappings = [
        { name = "rabbitmq", containerPort = local.rabbitmq_porta_amqp, protocol = "tcp" },
        { name = "rabbitmq-gestao", containerPort = local.rabbitmq_porta_gestao, protocol = "tcp", appProtocol = "http" }
      ]
      environment = [
        { name = "RABBITMQ_SERVER_ADDITIONAL_ERL_ARGS", value = "-rabbitmq_management path_prefix \"${local.rabbitmq_prefixo_painel}\"" }
      ]
      secrets = [
        { name = "RABBITMQ_DEFAULT_USER", valueFrom = local.segredos_rabbitmq.RABBITMQ_USUARIO },
        { name = "RABBITMQ_DEFAULT_PASS", valueFrom = local.segredos_rabbitmq.RABBITMQ_SENHA }
      ]
      healthCheck = {
        command     = ["CMD-SHELL", "gosu rabbitmq rabbitmq-diagnostics -q ping && gosu rabbitmq rabbitmq-diagnostics -q check_port_listener ${local.rabbitmq_porta_gestao}"]
        interval    = 10
        timeout     = 10
        retries     = 5
        startPeriod = 60
      }
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          awslogs-group         = aws_cloudwatch_log_group.rabbitmq[0].name
          awslogs-region        = "us-east-1"
          awslogs-stream-prefix = "rabbitmq"
        }
      }
    },
    {
      name      = "rabbitmq-topologia"
      image     = "python:3.12-slim"
      essential = false
      command   = ["python", "-c", file("${path.module}/../../../scripts/rabbitmq-topologia.py")]
      dependsOn = [{ containerName = local.rabbitmq_conteiner, condition = "HEALTHY" }]
      environment = [
        { name = "RABBITMQ_GESTAO_URL", value = "http://localhost:${local.rabbitmq_porta_gestao}${local.rabbitmq_prefixo_painel}" },
        { name = "WORKER_MAX_TENTATIVAS", value = local.rabbitmq_max_tentativas }
      ]
      secrets = [
        { name = "RABBITMQ_USUARIO", valueFrom = local.segredos_rabbitmq.RABBITMQ_USUARIO },
        { name = "RABBITMQ_SENHA", valueFrom = local.segredos_rabbitmq.RABBITMQ_SENHA }
      ]
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          awslogs-group         = aws_cloudwatch_log_group.rabbitmq[0].name
          awslogs-region        = "us-east-1"
          awslogs-stream-prefix = "topologia"
        }
      }
    }
  ])
  depends_on = [aws_iam_role_policy_attachment.rabbitmq_execucao, aws_iam_role_policy.rabbitmq_segredos, aws_secretsmanager_secret_version.rabbitmq]
}

resource "aws_lb_target_group" "rabbitmq_painel" {
  count       = local.habilitar_rabbitmq ? 1 : 0
  name        = "prdal-demo-rabbitmq"
  port        = local.rabbitmq_porta_gestao
  protocol    = "HTTP"
  target_type = "ip"
  vpc_id      = module.network[0].vpc_id
  health_check {
    path    = "${local.rabbitmq_prefixo_painel}/"
    matcher = "200"
  }
}

resource "aws_security_group" "painel_rabbitmq" {
  count       = local.habilitar_servicos ? 1 : 0
  name_prefix = "prdal-demo-painel-rabbitmq-"
  description = "Painel do RabbitMQ no ALB"
  vpc_id      = module.network[0].vpc_id
}

resource "aws_vpc_security_group_ingress_rule" "painel_rabbitmq" {
  for_each          = toset(local.habilitar_rabbitmq ? var.cidr_painel_rabbitmq : [])
  security_group_id = aws_security_group.painel_rabbitmq[0].id
  cidr_ipv4         = each.value
  from_port         = local.rabbitmq_porta_gestao
  to_port           = local.rabbitmq_porta_gestao
  ip_protocol       = "tcp"
}

resource "aws_lb_listener" "rabbitmq_painel" {
  count             = local.habilitar_rabbitmq ? 1 : 0
  load_balancer_arn = module.alb[0].arn
  port              = local.rabbitmq_porta_gestao
  protocol          = "HTTP"
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.rabbitmq_painel[0].arn
  }
}

resource "aws_lb_listener_rule" "rabbitmq_painel_cloudfront" {
  count        = local.habilitar_rabbitmq ? 1 : 0
  listener_arn = module.alb[0].listener_http_arn
  priority     = 1

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.rabbitmq_painel[0].arn
  }

  condition {
    path_pattern {
      values = [local.rabbitmq_prefixo_painel, "${local.rabbitmq_prefixo_painel}/*"]
    }
  }

  condition {
    http_header {
      http_header_name = "X-Prdal-Origin-Token"
      values           = [random_password.origem_cloudfront[0].result]
    }
  }
}

resource "aws_vpc_security_group_ingress_rule" "servicos_painel_rabbitmq" {
  count                        = local.habilitar_rabbitmq ? 1 : 0
  security_group_id            = aws_security_group.servicos[0].id
  referenced_security_group_id = module.alb[0].security_group_id
  from_port                    = local.rabbitmq_porta_gestao
  to_port                      = local.rabbitmq_porta_gestao
  ip_protocol                  = "tcp"
}

resource "aws_ecs_service" "rabbitmq" {
  count                 = local.habilitar_rabbitmq ? 1 : 0
  name                  = "prdal-demo-rabbitmq"
  cluster               = module.cluster[0].arn
  task_definition       = aws_ecs_task_definition.rabbitmq[0].arn
  desired_count         = 1
  wait_for_steady_state = true
  capacity_provider_strategy {
    capacity_provider = "FARGATE"
    weight            = 1
  }
  network_configuration {
    subnets          = module.network[0].subnets_publicas
    security_groups  = [aws_security_group.servicos[0].id]
    assign_public_ip = true
  }
  load_balancer {
    target_group_arn = aws_lb_target_group.rabbitmq_painel[0].arn
    container_name   = local.rabbitmq_conteiner
    container_port   = local.rabbitmq_porta_gestao
  }
  service_connect_configuration {
    enabled   = true
    namespace = aws_service_discovery_http_namespace.servicos[0].arn
    service {
      port_name      = "rabbitmq"
      discovery_name = "rabbitmq"
      client_alias {
        dns_name = "rabbitmq"
        port     = local.rabbitmq_porta_amqp
      }
    }
    service {
      port_name      = "rabbitmq-gestao"
      discovery_name = "rabbitmq-gestao"
      client_alias {
        dns_name = "rabbitmq-gestao"
        port     = local.rabbitmq_porta_gestao
      }
    }
  }
  depends_on = [aws_lb_listener.rabbitmq_painel]
}

output "rabbitmq_painel_url" {
  value = local.habilitar_rabbitmq ? "https://${module.cdn[0].dominio}${local.rabbitmq_prefixo_painel}/" : null
}

output "rabbitmq_painel_segredos" {
  value = local.habilitar_rabbitmq ? [aws_secretsmanager_secret.rabbitmq["RABBITMQ_USUARIO"].name, aws_secretsmanager_secret.rabbitmq["RABBITMQ_SENHA"].name] : null
}
