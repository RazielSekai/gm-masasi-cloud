param(
  [string]$RepoRoot = (Get-Location).Path
)

$ErrorActionPreference = 'Stop'
$ExpectedBranch = 'feature/gm-v4-audit-adapter-20261223'
$RepoRoot = (Resolve-Path -LiteralPath $RepoRoot).Path

function Invoke-Checked([string]$Label, [scriptblock]$Action) {
  Write-Host "`n== $Label ==" -ForegroundColor Cyan
  & $Action
  if ($LASTEXITCODE -ne 0) { throw "$Label başarısız (exit $LASTEXITCODE)." }
}

$top = (& git -C $RepoRoot rev-parse --show-toplevel 2>$null | Select-Object -First 1)
if (-not $top) { throw 'RepoRoot bir Git çalışma ağacı değil.' }
$top = (Resolve-Path -LiteralPath $top).Path
if ($top.TrimEnd('\') -ne $RepoRoot.TrimEnd('\')) { throw "Repo kökü uyuşmuyor: $top" }
$branch = (& git -C $RepoRoot branch --show-current).Trim()
if ($branch -ne $ExpectedBranch) { throw "Yanlış branch. Beklenen '$ExpectedBranch', bulunan '$branch'." }

$required = @(
  'tests/gm-update-v4-postgres/source/gm_masasi_schema.sql',
  'tests/gm-update-v4-postgres/source/08_3_P0.sql',
  'tests/gm-update-v4-postgres/source/08_4_level_progression.sql',
  'tests/gm-update-v4-postgres/source/08_4_2_warlock_lock.sql',
  'tests/gm-update-v4-postgres/source/A16_inventory_v3.sql',
  'tests/gm-update-v4-postgres/source/gm_update_v4_core.sql',
  'tests/gm-update-v4-postgres/source/A16_32_narrative_wrapper.sql',
  'tests/gm-update-v4-postgres/source/A16_34_7_memory_shadow.sql',
  'tests/gm-update-v4-postgres/fixture_seed.sql',
  'supabase/migrations/20261224011000_npc_personality_write_guard_v1.sql',
  'supabase/migrations/20261222200000_gm_context_readonly_v1.sql',
  'tests/gm-update-v4-postgres/npc_personality_acceptance.sql'
)
foreach ($rel in $required) {
  $path = Join-Path $RepoRoot $rel
  if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Gerekli test dosyası eksik: $rel" }
}

$docker = Get-Command docker -ErrorAction SilentlyContinue
if (-not $docker) { throw 'Docker CLI bulunamadı. PostgreSQL 17 kabul testi çalıştırılmadı.' }
Invoke-Checked 'Docker Engine bağlantısı' { docker info --format '{{.ServerVersion}}' }

$container = 'gm-npc-v1-pg17-' + ([guid]::NewGuid().ToString('N').Substring(0,8))
$started = $false
$passed = $false
try {
  Invoke-Checked 'PostgreSQL 17 test container başlatılıyor' {
    docker run --detach --name $container --env POSTGRES_USER=postgres --env POSTGRES_PASSWORD=postgres --env POSTGRES_DB=gm_v4_acceptance postgres:17
  }
  $started = $true

  $ready = $false
  for ($i = 0; $i -lt 60; $i++) {
    & docker exec $container pg_isready -U postgres -d gm_v4_acceptance *> $null
    if ($LASTEXITCODE -eq 0) { $ready = $true; break }
    Start-Sleep -Seconds 2
  }
  if (-not $ready) { throw 'PostgreSQL 17 container 120 saniyede hazır olmadı.' }

  $version = (& docker exec $container psql -X -U postgres -d gm_v4_acceptance -Atqc 'SHOW server_version;').Trim()
  if ($LASTEXITCODE -ne 0 -or -not $version.StartsWith('17.')) { throw "PostgreSQL 17 doğrulanamadı: $version" }
  Write-Host "PostgreSQL sürümü: $version" -ForegroundColor Green

  $rolesSql = @'
DO $roles$
BEGIN
  CREATE ROLE anon NOLOGIN;
EXCEPTION WHEN duplicate_object THEN NULL;
END
$roles$;
DO $roles$
BEGIN
  CREATE ROLE authenticated NOLOGIN;
EXCEPTION WHEN duplicate_object THEN NULL;
END
$roles$;
DO $roles$
BEGIN
  CREATE ROLE service_role NOLOGIN BYPASSRLS;
EXCEPTION WHEN duplicate_object THEN NULL;
END
$roles$;
'@
  $rolesFile = Join-Path $env:TEMP ($container + '-roles.sql')
  [System.IO.File]::WriteAllText($rolesFile, $rolesSql, (New-Object System.Text.UTF8Encoding($false)))
  try {
    Invoke-Checked 'Test rolleri hazırlanıyor' { docker cp $rolesFile "${container}:/tmp/roles.sql" }
    Invoke-Checked 'Test rolleri oluşturuluyor' { docker exec $container psql -v ON_ERROR_STOP=1 -X -U postgres -d gm_v4_acceptance -f /tmp/roles.sql }
  } finally {
    Remove-Item -LiteralPath $rolesFile -Force -ErrorAction SilentlyContinue
  }

  function Apply-Sql([string]$RelativePath) {
    $local = Join-Path $RepoRoot $RelativePath
    $leaf = [System.IO.Path]::GetFileName($RelativePath)
    $remote = "/tmp/$leaf"
    Invoke-Checked "SQL kopyalanıyor: $RelativePath" { docker cp $local "${container}:$remote" }
    Invoke-Checked "SQL uygulanıyor: $RelativePath" { docker exec $container psql -v ON_ERROR_STOP=1 -X -U postgres -d gm_v4_acceptance -f $remote }
  }

  Apply-Sql 'tests/gm-update-v4-postgres/source/gm_masasi_schema.sql'
  Apply-Sql 'tests/gm-update-v4-postgres/source/08_3_P0.sql'
  Apply-Sql 'tests/gm-update-v4-postgres/source/08_4_level_progression.sql'
  Apply-Sql 'tests/gm-update-v4-postgres/source/08_4_2_warlock_lock.sql'
  Apply-Sql 'tests/gm-update-v4-postgres/source/A16_inventory_v3.sql'
  Apply-Sql 'tests/gm-update-v4-postgres/source/gm_update_v4_core.sql'
  Apply-Sql 'supabase/migrations/20261224011000_npc_personality_write_guard_v1.sql'
  Apply-Sql 'tests/gm-update-v4-postgres/source/A16_32_narrative_wrapper.sql'
  Apply-Sql 'supabase/migrations/20261222200000_gm_context_readonly_v1.sql'
  Apply-Sql 'tests/gm-update-v4-postgres/source/A16_34_7_memory_shadow.sql'
  Apply-Sql 'tests/gm-update-v4-postgres/fixture_seed.sql'
  Apply-Sql 'tests/gm-update-v4-postgres/npc_personality_acceptance.sql'

  # Run any existing adapter-focused unit tests without assuming a particular project layout.
  $adapterTests = @()
  foreach ($dir in @('supabase/functions/gm-orchestrator','tests/gm-v4-orchestrator')) {
    $full = Join-Path $RepoRoot $dir
    if (Test-Path -LiteralPath $full -PathType Container) {
      $adapterTests += Get-ChildItem -LiteralPath $full -Recurse -File -Filter '*adapter*.test.mjs' | Select-Object -ExpandProperty FullName
    }
  }
  $adapterTests = @($adapterTests | Sort-Object -Unique)
  if ($adapterTests.Count -gt 0) {
    $node = Get-Command node -ErrorAction SilentlyContinue
    if (-not $node) { throw 'Adapter testleri bulundu ancak Node.js bulunamadı.' }
    Invoke-Checked 'V4 adapter odaklı birim testleri' { node --test @adapterTests }
  } else {
    Write-Warning 'Adapter odaklı bağımsız test dosyası bulunamadı; adapter davranışı PostgreSQL kabulü ve mevcut handler testleriyle sınırlı doğrulanmış olacak.'
  }

  $checks = (& docker exec $container psql -X -U postgres -d gm_v4_acceptance -Atqc "SELECT to_regprocedure('public.dnd_get_narrative_context_read_v1(text,text,text[])') IS NOT NULL AND to_regprocedure('public.dnd_npc_personality_memory_guard_v1()') IS NOT NULL;").Trim()
  if ($LASTEXITCODE -ne 0 -or $checks -ne 't') { throw 'NPC read-only context veya DB write guard fonksiyonu eksik.' }
  $readOnlyVolatility = (& docker exec $container psql -X -U postgres -d gm_v4_acceptance -Atqc "SELECT p.provolatile FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname='dnd_get_narrative_context_read_v1';").Trim()
  if ($LASTEXITCODE -ne 0 -or $readOnlyVolatility -ne 's') { throw 'GM NPC context RPC STABLE/read-only değil.' }
  $trigger = (& docker exec $container psql -X -U postgres -d gm_v4_acceptance -Atqc "SELECT EXISTS (SELECT 1 FROM pg_trigger WHERE tgrelid='public.dnd_rooms'::regclass AND tgname='dnd_npc_personality_memory_guard_v1_trigger' AND NOT tgisinternal);").Trim()
  if ($LASTEXITCODE -ne 0 -or $trigger -ne 't') { throw 'NPC Personality hafıza koruma triggerı kurulu değil.' }

  $passed = $true
  Write-Host "`nPASS: NPC Personality V1 PostgreSQL 17 kabul testi tamamlandı." -ForegroundColor Green
  Write-Host 'Yalnızca sentetik gm_v4_acceptance veritabanı kullanıldı; canlı Supabase/odalar değiştirilmedi.' -ForegroundColor Green
} catch {
  Write-Host "`nFAIL: $($_.Exception.Message)" -ForegroundColor Red
  if ($started) {
    Write-Host "Hata ayıklama için container korundu: $container"
    Write-Host "Günlük: docker logs $container"
    Write-Host "Temizlik: docker rm -f $container"
  }
  throw
} finally {
  if ($started -and $passed) {
    & docker rm -f $container | Out-Null
  }
}
