param(
    [string]$PgUser = $(if ($env:PGUSER) { $env:PGUSER } else { 'student' }),
    [string]$PgDatabase = $(if ($env:PGDATABASE) { $env:PGDATABASE } else { 'transit' }),
    [string]$PgHost = $env:PGHOST,
    [string]$PgPort = $env:PGPORT
)

$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
function D { & docker @args; if ($LASTEXITCODE -ne 0) { throw "Docker command failed: $args" } }

$pgArgs = @('-U', $PgUser)
if ($PgHost) { $pgArgs += @('-h', $PgHost) }
if ($PgPort) { $pgArgs += @('-p', $PgPort) }

D compose up -d db
$ready = $false
for ($i=0; $i -lt 90; $i++) {
    & docker compose exec -T db pg_isready @pgArgs -d $PgDatabase *> $null
    if ($LASTEXITCODE -eq 0) { $ready = $true; break }
    Start-Sleep -Seconds 2
}
if (-not $ready) { throw 'Database not ready. Check Docker Desktop.' }

$db = 'dq_test_' + (Get-Date -Format 'yyyyMMddHHmmss')
$path = "/tmp/$db"
try {
    D compose exec -T db mkdir -p $path
    D compose cp sql "db:$path/"
    D compose cp tests "db:$path/"
    D compose exec -T db createdb @pgArgs $db
    D compose exec -T db psql -X -v ON_ERROR_STOP=1 @pgArgs -d $db -f "$path/tests/dq_fixture.sql"
    Write-Host "Test completed and verified in temporary database: $db"
}
finally {
    $prevPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    & docker compose exec -T db dropdb --if-exists --force @pgArgs $db *> $null
    & docker compose exec -T db rm -rf $path *> $null
    $ErrorActionPreference = $prevPref
}
