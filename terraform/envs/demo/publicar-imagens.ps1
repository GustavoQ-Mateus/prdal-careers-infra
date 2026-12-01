param(
    [string]$Conta = $env:PRDAL_CONTA_AWS,
    [string]$Referencia = 'origin/main',
    [hashtable]$Referencias = @{},
    [string]$Repositorios = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..\..')).Path,
    [string]$Worktrees = '',
    [string]$Saida = ''
)

$ErrorActionPreference = 'Stop'
if ($Conta -notmatch '^[0-9]{12}$') { throw 'Informe a conta AWS em -Conta ou PRDAL_CONTA_AWS' }
$identidade = aws sts get-caller-identity --profile prdal-terraform --output json | ConvertFrom-Json
if ($LASTEXITCODE -ne 0 -or $identidade.Account -ne $Conta -or $identidade.Arn -ne "arn:aws:iam::${Conta}:user/prdal-terraform") {
    throw 'Identidade AWS diferente da autorizada'
}
if (-not $Worktrees) { $Worktrees = Join-Path $Repositorios 'worktrees' }
if (-not $Saida) { $Saida = Join-Path $PSScriptRoot 'imagens.json' }

$imagens = [ordered]@{
    'api'                        = @{ Repositorio = 'prdal-careers-api'; Dockerfile = 'Dockerfile'; Alvo = '' }
    'worker'                     = @{ Repositorio = 'prdal-careers-worker'; Dockerfile = 'Dockerfile'; Alvo = '' }
    'ai-service'                 = @{ Repositorio = 'prdal-careers-ai-service'; Dockerfile = 'Dockerfile'; Alvo = '' }
    'doc-service'                = @{ Repositorio = 'prdal-careers-doc-service'; Dockerfile = 'Dockerfile.lambda'; Alvo = '' }
    'lambda-enviar-lembrete'     = @{ Repositorio = 'prdal-careers-lambda-enviar-lembrete'; Dockerfile = 'Dockerfile'; Alvo = 'lambda' }
    'batch-migrar-arquivos-s3'   = @{ Repositorio = 'prdal-careers-batch-migrar-arquivos-s3'; Dockerfile = 'Dockerfile'; Alvo = '' }
    'batch-reprocessar-keywords' = @{ Repositorio = 'prdal-careers-batch-reprocessar-keywords'; Dockerfile = 'Dockerfile'; Alvo = '' }
}
$registro = "$Conta.dkr.ecr.us-east-1.amazonaws.com"

function Preparar-Worktree {
    param([string]$Repositorio, [string]$Ref)
    $origem = Join-Path $Repositorios $Repositorio
    $destino = Join-Path $Worktrees "$Repositorio-publicacao"
    git -C $origem fetch --quiet origin
    if ($LASTEXITCODE -ne 0) { throw "Falha no fetch de $Repositorio" }
    if (Test-Path -LiteralPath $destino) {
        git -C $destino checkout --quiet --force --detach $Ref
    } else {
        git -C $origem worktree add --quiet --detach $destino $Ref
    }
    if ($LASTEXITCODE -ne 0) { throw "Falha ao preparar a worktree de $Repositorio em $Ref" }
    $destino
}

cmd /c "aws ecr get-login-password --profile prdal-terraform --region us-east-1 | docker login --username AWS --password-stdin $registro" | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Falha no login do ECR' }

$digests = [ordered]@{}
foreach ($nome in $imagens.Keys) {
    $imagem = $imagens[$nome]
    $ref = if ($Referencias.ContainsKey($nome)) { $Referencias[$nome] } else { $Referencia }
    $contexto = Preparar-Worktree -Repositorio $imagem.Repositorio -Ref $ref
    $metadados = [System.IO.Path]::GetTempFileName()
    $destino = "$registro/prdal-demo/${nome}:$(git -C $contexto rev-parse --short HEAD)"
    $argumentos = @('buildx', 'build', '--platform', 'linux/amd64', '--provenance=false', '--sbom=false', '--push', '--metadata-file', $metadados, '-f', (Join-Path $contexto $imagem.Dockerfile), '-t', $destino)
    if ($imagem.Alvo) { $argumentos += @('--target', $imagem.Alvo) }
    docker @argumentos $contexto | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "Falha ao publicar $nome" }
    $digest = (Get-Content -Raw -LiteralPath $metadados | ConvertFrom-Json).'containerimage.digest'
    Remove-Item -LiteralPath $metadados -Force
    if ($digest -notmatch '^sha256:[a-f0-9]{64}$') { throw "Digest inválido para $nome" }
    $digests[$nome] = "$registro/prdal-demo/$nome@$digest"
}

[System.IO.File]::WriteAllText($Saida, ($digests | ConvertTo-Json), [System.Text.UTF8Encoding]::new($false))
$digests
