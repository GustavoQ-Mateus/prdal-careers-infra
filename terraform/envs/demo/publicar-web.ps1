param(
    [Parameter(Mandatory = $true)][string]$UrlApi,
    [Parameter(Mandatory = $true)][string]$BucketWeb,
    [Parameter(Mandatory = $true)][string]$DistribuicaoId,
    [string]$Referencia = 'origin/main',
    [string]$Repositorios = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..\..')).Path,
    [string]$Worktrees = ''
)

$ErrorActionPreference = 'Stop'
if (-not $Worktrees) { $Worktrees = Join-Path $Repositorios 'worktrees' }
$origem = Join-Path $Repositorios 'prdal-careers-web'
$destino = Join-Path $Worktrees 'prdal-careers-web-publicacao'
git -C $origem fetch --quiet origin
if ($LASTEXITCODE -ne 0) { throw 'Falha no fetch do web' }
if (Test-Path -LiteralPath $destino) {
    git -C $destino checkout --quiet --force --detach $Referencia
} else {
    git -C $origem worktree add --quiet --detach $destino $Referencia
}
if ($LASTEXITCODE -ne 0) { throw 'Falha ao preparar a worktree do web' }

Push-Location $destino
try {
    npm ci | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'Falha no npm ci do web' }
    $env:VITE_API_URL = $UrlApi
    $env:VITE_API_VERSAO = 'v1'
    $env:VITE_DEMO_GRAFO = '1'
    npm run build | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'Falha no build do web' }
} finally {
    Remove-Item Env:VITE_API_URL, Env:VITE_API_VERSAO, Env:VITE_DEMO_GRAFO -ErrorAction SilentlyContinue
    Pop-Location
}

aws s3 sync (Join-Path $destino 'dist') "s3://$BucketWeb/" --delete --profile prdal-terraform --region us-east-1
if ($LASTEXITCODE -ne 0) { throw 'Falha ao publicar o web' }
aws cloudfront create-invalidation --distribution-id $DistribuicaoId --paths '/*' --profile prdal-terraform | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Falha ao invalidar a CDN' }
