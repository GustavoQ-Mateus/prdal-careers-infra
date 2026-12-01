param(
    [Parameter(Mandatory = $true)][ValidateSet('demo')][string]$Ambiente,
    [Parameter(Mandatory = $true)][string]$EmailOrcamento,
    [decimal]$LimiteMensal = 100,
    [string]$Conta = $env:PRDAL_CONTA_AWS,
    [switch]$Executar,
    [switch]$Completa,
    [switch]$SemConfirmacao,
    [hashtable]$Referencias = @{},
    [string[]]$CidrPainelRabbitmq = @(),
    [ValidateSet('rabbitmq', 'sqs')][string]$FilaModo = 'rabbitmq',
    [switch]$ReaproveitarImagens
)

$ErrorActionPreference = 'Stop'
if ($Conta -notmatch '^[0-9]{12}$') { throw 'Informe a conta AWS em -Conta ou PRDAL_CONTA_AWS' }
$env:AWS_PROFILE = 'prdal-terraform'
$env:AWS_DEFAULT_REGION = 'us-east-1'
$identidade = aws sts get-caller-identity --profile prdal-terraform --output json | ConvertFrom-Json
if ($LASTEXITCODE -ne 0 -or $identidade.Account -ne $Conta -or $identidade.Arn -ne "arn:aws:iam::${Conta}:user/prdal-terraform") {
    throw 'Identidade AWS diferente da autorizada'
}
$diretorio = Split-Path -Parent $MyInvocation.MyCommand.Path
$plano = Join-Path $diretorio 'subir.tfplan'
$arquivo = [System.IO.Path]::GetTempFileName()
$variaveisServicos = Join-Path $diretorio 'servicos.tfvars.json'

function Confirmar-Apply {
    if ($SemConfirmacao) { return }
    if ((Read-Host 'Digite APLICAR para autorizar este único apply') -cne 'APLICAR') { throw 'Apply cancelado' }
}

function Aplicar-Servicos {
    param([string[]]$Base, [bool]$Iniciar)
    terraform plan @Base '-var-file' $variaveisServicos '-var' "iniciar_aplicacao=$($Iniciar.ToString().ToLower())"
    if ($LASTEXITCODE -ne 0) { throw 'Falha no plan dos serviços' }
    terraform show -no-color $plano
    if ($LASTEXITCODE -ne 0) { throw 'Falha ao mostrar o plano dos serviços' }
    Confirmar-Apply
    terraform apply -input=false $plano
    if ($LASTEXITCODE -ne 0) { throw 'Falha no apply dos serviços' }
}

function Ler-Saida {
    param([string]$Nome)
    $valor = terraform output -json $Nome | ConvertFrom-Json
    if ($LASTEXITCODE -ne 0 -or $null -eq $valor) { throw "Saída $Nome indisponível" }
    $valor
}

function Executar-Migracao {
    $subnets = (Ler-Saida 'ecs_subnets') -join ','
    $grupo = Ler-Saida 'ecs_security_group_id'
    $rede = "awsvpcConfiguration={subnets=[$subnets],securityGroups=[$grupo],assignPublicIp=ENABLED}"
    $cluster = Ler-Saida 'ecs_cluster_arn'
    $tarefa = aws ecs run-task --cluster $cluster --task-definition (Ler-Saida 'ecs_migracao_task_definition') --launch-type FARGATE --network-configuration $rede --query 'tasks[0].taskArn' --output text --profile prdal-terraform --region us-east-1
    if ($LASTEXITCODE -ne 0 -or -not $tarefa) { throw 'Falha ao iniciar a migração' }
    aws ecs wait tasks-stopped --cluster $cluster --tasks $tarefa --profile prdal-terraform --region us-east-1
    if ($LASTEXITCODE -ne 0) { throw 'Migração não terminou' }
    $codigo = aws ecs describe-tasks --cluster $cluster --tasks $tarefa --query 'tasks[0].containers[0].exitCode' --output text --profile prdal-terraform --region us-east-1
    if ($LASTEXITCODE -ne 0 -or $codigo -ne '0') { throw "Migração falhou com código $codigo" }
}

Push-Location $diretorio
try {
    terraform init -input=false "-backend-config=bucket=prdal-careers-tfstate-$Conta"
    if ($LASTEXITCODE -ne 0) { throw 'Falha no init' }
    terraform fmt -check -recursive
    if ($LASTEXITCODE -ne 0) { throw 'Falha no fmt' }
    terraform validate
    if ($LASTEXITCODE -ne 0) { throw 'Falha no validate' }
    terraform state show 'module.orcamento.aws_budgets_budget.mensal' *> $null
    if ($LASTEXITCODE -ne 0) { throw 'Aplique somente o orçamento antes de subir a base' }
    $recursos = @(terraform state list)
    if ($LASTEXITCODE -ne 0) { throw 'Falha ao consultar o state' }
    $bancoExistente = $recursos -contains 'module.rds[0].aws_db_instance.postgres'
    $artefatosExistentes = $recursos -contains 'module.artefatos[0].aws_s3_bucket.artefatos'
    $manifesto = $null
    $quantidade = aws s3api list-objects-v2 --bucket "prdal-careers-seguranca-$Conta" --prefix demo/restauracao.json --query KeyCount --output text --profile prdal-terraform --region us-east-1
    if ($LASTEXITCODE -ne 0) { throw 'Falha ao consultar a cópia de segurança' }
    if ($quantidade -match '^[0-9]+$' -and [int]$quantidade -gt 0) {
        aws s3 cp "s3://prdal-careers-seguranca-$Conta/demo/restauracao.json" $arquivo --profile prdal-terraform --region us-east-1 | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'Falha ao ler o manifesto de restauração' }
        $manifesto = Get-Content -Raw -LiteralPath $arquivo | ConvertFrom-Json
    }
    $argumentos = @('-input=false', '-out', $plano, '-var', "conta_aws=$Conta", '-var', "email_orcamento=$EmailOrcamento", '-var', "limite_mensal=$LimiteMensal", '-var', 'habilitar_base=true')
    if ($manifesto -and -not $bancoExistente) {
        aws rds describe-db-snapshots --db-snapshot-identifier $manifesto.snapshot --profile prdal-terraform --region us-east-1 | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'Snapshot de restauração indisponível' }
        $argumentos += @('-var', "snapshot_identifier=$($manifesto.snapshot)")
    }
    if ($Completa -and (Test-Path -LiteralPath $variaveisServicos)) {
        $argumentos += @('-var-file', $variaveisServicos, '-var', 'iniciar_aplicacao=false')
    }
    terraform plan @argumentos
    if ($LASTEXITCODE -ne 0) { throw 'Falha no plan' }
    terraform show -no-color $plano
    if ($LASTEXITCODE -ne 0) { throw 'Falha ao mostrar o plano' }
    Write-Output 'Estimativa da base: US$ 17 a 22/mês, mais armazenamento e tráfego por uso. Com -Completa, ECS, ALB, CDN e RabbitMQ entram nos planos seguintes, perto de US$ 105 a 115/mês. Confira a estimativa atual do README antes de autorizar.'
    if (-not $Executar) { return }
    Confirmar-Apply
    terraform apply -input=false $plano
    if ($LASTEXITCODE -ne 0) { throw 'Falha no apply' }
    if ($manifesto -and -not $artefatosExistentes) {
        aws s3 sync "s3://prdal-careers-seguranca-$Conta/$($manifesto.prefixo)" "s3://prdal-careers-demo-artefatos-$Conta/" --profile prdal-terraform --region us-east-1
        if ($LASTEXITCODE -ne 0) { throw 'Falha ao restaurar os artefatos' }
    }
    if (-not $Completa) { return }
    $arquivoImagens = Join-Path $diretorio 'imagens.json'
    if (-not $ReaproveitarImagens) {
        & (Join-Path $diretorio 'publicar-imagens.ps1') -Conta $Conta -Referencias $Referencias -Saida $arquivoImagens | Out-Host
    }
    $imagens = Get-Content -Raw -LiteralPath $arquivoImagens | ConvertFrom-Json
    @{ imagens_servicos = $imagens; cidr_painel_rabbitmq = @($CidrPainelRabbitmq); fila_modo = $FilaModo } | ConvertTo-Json -Depth 3 | ForEach-Object { [System.IO.File]::WriteAllText($variaveisServicos, $_, [System.Text.UTF8Encoding]::new($false)) }
    Aplicar-Servicos -Base $argumentos -Iniciar $false
    Executar-Migracao
    $referenciaWeb = if ($Referencias.ContainsKey('web')) { $Referencias['web'] } else { 'origin/main' }
    & (Join-Path $diretorio 'publicar-web.ps1') -UrlApi (Ler-Saida 'url_api') -BucketWeb (Ler-Saida 'bucket_web') -DistribuicaoId (Ler-Saida 'distribuicao_web_id') -Referencia $referenciaWeb
    Aplicar-Servicos -Base $argumentos -Iniciar $true
    Write-Output "Demo: $(Ler-Saida 'url_demo')"
} finally {
    Pop-Location
    Remove-Item -LiteralPath $arquivo -Force
}
