$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
function D { & docker @args; if ($LASTEXITCODE -ne 0) { throw "Docker command failed: $args" } }
D compose up -d db
$ready = $false
for ($i=0; $i -lt 90; $i++) {
    & docker compose exec -T db pg_isready -U student -d transit *> $null
    if ($LASTEXITCODE -eq 0) { $ready = $true; break }
    Start-Sleep -Seconds 2
}
if (-not $ready) { throw 'Database not ready. Check Docker Desktop.' }
$db = 'dq_test_' + (Get-Date -Format 'yyyyMMddHHmmss')
$path = "/tmp/$db"
D compose exec -T db mkdir -p $path
D compose cp sql "db:$path/"
D compose cp tests "db:$path/"
D compose exec -T db createdb -U student $db
D compose exec -T db psql -X -v ON_ERROR_STOP=1 -U student -d $db -f "$path/tests/dq_fixture.sql"
Write-Host "Test completed in separate database: $db"
