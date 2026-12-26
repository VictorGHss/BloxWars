[CmdletBinding()]
param(
    [ValidateRange(1024, 65535)][int]$Port = 34873,
    [switch]$PrepareOnly
)
$ErrorActionPreference = 'Stop'
$Root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
Set-Location -LiteralPath $Root
$gitRoot = (& git rev-parse --show-toplevel).Trim()
if ($LASTEXITCODE -ne 0 -or (Resolve-Path $gitRoot).Path -ne $Root) {
    throw 'Execute dentro da worktree BloxWars.'
}
function Find-Tool([string]$Name) {
    $candidate = Join-Path $env:USERPROFILE ".rokit\bin\$Name.exe"
    if (Test-Path -LiteralPath $candidate) { return $candidate }
    return (Get-Command "$Name.exe" -ErrorAction Stop).Source
}
function Invoke-Checked([string]$Exe, [string[]]$Arguments) {
    & $Exe @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Exe terminou com codigo $LASTEXITCODE" }
}
function Get-Identity {
    $commit = (& git rev-parse HEAD).Trim()
    if ($LASTEXITCODE -ne 0) { throw 'HEAD indisponivel.' }
    $branch = ((& git branch --show-current) -join '').Trim()
    if (-not $branch) { $branch = 'DETACHED' }
    $changes = @(& git status --porcelain=v1 --untracked-files=normal)
    if ($LASTEXITCODE -ne 0) { throw 'git status falhou.' }
    return @{ Commit = $commit; Branch = $branch; Dirty = ($changes.Count -gt 0) }
}
function Write-Identity($Identity) {
    $branch = ConvertTo-Json $Identity.Branch -Compress
    $dirty = if ($Identity.Dirty) { 'true' } else { 'false' }
    $source = "--!strict`nreturn { Commit = ""$($Identity.Commit)"", Branch = $branch, Dirty = $dirty }`n"
    $path = Join-Path $Root '.build\BuildInfo.luau'
    if (-not (Test-Path $path) -or (Get-Content -Raw -LiteralPath $path) -ne $source) {
        [IO.File]::WriteAllText($path, $source, [Text.UTF8Encoding]::new($false))
    }
}
$rojo = Find-Tool 'rojo'
$wally = Find-Tool 'wally'
New-Item -ItemType Directory -Force -Path '.build' | Out-Null
# Install in a generated staging directory. Never write the tracked lockfile.
$stage = Join-Path $Root '.build\deps'
New-Item -ItemType Directory -Force -Path $stage | Out-Null
Copy-Item -LiteralPath 'wally.toml','wally.lock' -Destination $stage -Force
$lockBefore = (Get-Content -Raw -LiteralPath 'wally.lock').Replace("`r`n", "`n").Replace("`r", "`n")
Invoke-Checked $wally @('install', '--project-path', $stage)
$lockAfter = (Get-Content -Raw -LiteralPath (Join-Path $stage 'wally.lock')).Replace("`r`n", "`n").Replace("`r", "`n")
if ($lockBefore.Trim() -ne $lockAfter.Trim()) {
    throw 'Wally alterou o lock no staging. Revise a resolucao antes de continuar; wally.lock original preservado.'
}
foreach ($folder in @('Packages', 'ServerPackages')) {
    if (-not (Test-Path (Join-Path $stage $folder))) { throw "Dependencias ausentes: $folder" }
}
$identity = Get-Identity
Write-Identity $identity
Invoke-Checked $rojo @('sourcemap', 'default.project.json', '-o', '.build\sourcemap.json')
Invoke-Checked $rojo @('build', 'default.project.json', '-o', '.build\validation.rbxlx')
[xml]$place = Get-Content -Raw -LiteralPath '.build\validation.rbxlx'
$buildNode = $place.SelectSingleNode("//Item[@class='ModuleScript'][Properties/string[@name='Name']='BuildInfo']")
$destruction = $place.SelectSingleNode("//Item[@class='ModuleScript'][Properties/string[@name='Name']='DestructionService']")
if (-not $buildNode -or -not $buildNode.InnerText.Contains($identity.Commit)) {
    throw 'BuildInfo ausente ou incorreto na build.'
}
if (-not $destruction) {
    throw 'DestructionService esperado ausente na build.'
}
foreach ($name in @('Trove', 'Signal', 'ProfileStore')) {
    if (-not $place.SelectSingleNode("//Item[@class='ModuleScript'][Properties/string[@name='Name']='$name']")) {
        throw "Pacote ausente na build: $name"
    }
}
$source = (Get-Content -Raw -LiteralPath 'src/server/Services/DestructionService.luau').Replace("`r`n", "`n")
$mappedSource = $destruction.SelectSingleNode("Properties/*[@name='Source']").InnerText.Replace("`r`n", "`n")
if ($source -ne $mappedSource) { throw 'DestructionService na build diverge do arquivo local.' }
Write-Host "Build validada: $($identity.Commit) | $($identity.Branch) | dirty=$($identity.Dirty)"
if ($PrepareOnly) { return }
if (Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue) {
    throw "Porta $Port ocupada. Identifique o processo antes de encerrar ou escolha -Port."
}
$proc = Start-Process -FilePath $rojo -ArgumentList @('serve','default.project.json','--port',"$Port") -WorkingDirectory $Root -NoNewWindow -PassThru
try {
    Write-Host "Rojo PID $($proc.Id), porta $Port. Ctrl+C encerra este servidor."
    while (-not $proc.HasExited) {
        Start-Sleep -Seconds 2
        $identity = Get-Identity
        Write-Identity $identity
    }
    if ($proc.ExitCode -ne 0) { throw "Rojo terminou com codigo $($proc.ExitCode)" }
} finally {
    if (-not $proc.HasExited) { Stop-Process -Id $proc.Id }
}
