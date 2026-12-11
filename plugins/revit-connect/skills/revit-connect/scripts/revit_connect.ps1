# revit-connect : installe et verifie la liaison Claude <-> Revit. Windows uniquement, aucun prerequis.
# Textes sans accents expres : PowerShell 5.1 lit mal l'UTF-8 sans BOM.
#
#   check      diagnostic complet (ne modifie rien)
#   bridge     installe Node 22 prive + le serveur MCP dans %LOCALAPPDATA%\revit-connect
#   plugin     installe le plugin dans Revit          [-Year 2025] [-Mode lecture|normal|expert]
#   mode       change seulement les commandes actives [-Year 2025]  -Mode ...
#   claude     declare le serveur a Claude Code       [-Desktop : aussi le chat de l'application Claude]
#   firewall   bloque l'acces au port depuis le reseau (fenetre administrateur)
#   test       teste toute la chaine Claude -> serveur -> Revit
#   uninstall  retire tout
param(
  [ValidateSet('check','bridge','plugin','mode','claude','firewall','test','uninstall')]
  [string]$Action = 'check',
  [int]$Year = 0,
  [ValidateSet('lecture','normal','expert')]
  [string]$Mode = 'normal',
  [switch]$Desktop,
  [switch]$RemoveOld
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}

# --- versions figees -------------------------------------------------------
# Node 22 expres : better-sqlite3 11 (utilise par le serveur) n'a pas de binaire pour Node 24 et plus.
$NodeVer = 'v22.24.0'
$NodeSha = '4263b6f719b291ceec663d4416100e745429f3981e76eb97d362409e635e3366'
$PluginVer = 'v1.0.0'
$PluginSha = @{
  2020 = '30877f6410e4cfffa218c01f0c23aad4637b3b5c8d79c4c3dcf97c084879e9bb'
  2021 = 'e779092e029595f60adc8a97454c1b61e94b21e25984dce98379ac2968100690'
  2022 = '2ff459da55c12e785d78fea05e72fc13c5e2b8ecbf146f79874307770e01ef51'
  2023 = '230761d19d482b2bc433e8208075e63dae51f050c84fc5eae29702696fc01f01'
  2024 = 'e745f176a8f29a22c986e1f31cfae791218649dee7d2189d07ea0691726e7969'
  2025 = '3100533e4e72d8445a7154f954d5368843a48e2459116777e8d6af7108f18a18'
  2026 = '367727b6df67ab962a9cbb463c57e55bbf6accf56a319a774920b0c01c4bfbc7'
}
$Port = 8080   # fige dans le plugin et dans le serveur
$ReadCmds = 'say_hello','get_available_family_types','get_current_view_elements','get_current_view_info',
            'get_selected_elements','ai_element_filter','export_room_data','get_material_quantities','analyze_model_statistics'

$Base      = Join-Path $env:LOCALAPPDATA 'revit-connect'
$NodeDir   = Join-Path $Base "node\node-$NodeVer-win-x64"
$NodeExe   = Join-Path $NodeDir 'node.exe'
$ServerDir = Join-Path $Base 'server'
$ServerJs  = Join-Path $ServerDir 'node_modules\mcp-server-for-revit\build\index.js'
$SkillDir  = Split-Path -Parent $PSScriptRoot
$AddinsRoot = Join-Path $env:APPDATA 'Autodesk\Revit\Addins'
$RuleName  = 'revit-connect : bloquer le reseau'

function Stop-Msg($m) { Write-Host "ARRET : $m"; exit 1 }

function Get-Revits {
  $dirs = @()
  foreach ($pf in @($env:ProgramW6432, $env:ProgramFiles) | Where-Object { $_ } | Select-Object -Unique) {
    $dirs += Get-ChildItem (Join-Path $pf 'Autodesk') -Directory -Filter 'Revit*' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName }
  }
  $dirs += Get-ChildItem 'HKLM:\SOFTWARE\Autodesk\Revit' -Recurse -ErrorAction SilentlyContinue | ForEach-Object { $_.GetValue('InstallationLocation') }
  $dirs += Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
    Where-Object { $_.PSObject.Properties['DisplayName'] -and $_.DisplayName -match 'Revit' -and $_.PSObject.Properties['InstallLocation'] } |
    ForEach-Object { $_.InstallLocation }
  $dirs += Get-Process Revit -ErrorAction SilentlyContinue | ForEach-Object { try { Split-Path $_.Path } catch {} }
  $seen = @{}
  foreach ($d in $dirs) {
    if (-not $d) { continue }
    try { $exe = Join-Path $d 'Revit.exe'; if (-not (Test-Path -LiteralPath $exe)) { continue } } catch { continue }
    $exe = [IO.Path]::GetFullPath($exe)
    if ($seen.ContainsKey($exe.ToLower())) { continue }
    $seen[$exe.ToLower()] = 1
    $vi = (Get-Item -LiteralPath $exe).VersionInfo
    $y = 0
    if ($vi.FileMajorPart -ge 18 -and $vi.FileMajorPart -le 60) { $y = 2000 + $vi.FileMajorPart }
    elseif ($exe -match '20\d\d') { $y = [int]$Matches[0] }
    [pscustomobject]@{ Year = $y; Exe = $exe; LT = ($exe -match 'Revit LT' -or "$($vi.ProductName)" -match '\bLT\b') }
  }
}

function Test-RevitRunning { [bool](Get-Process Revit -ErrorAction SilentlyContinue) }

function Resolve-Year {
  if ($Year) {
    if (-not $PluginSha.ContainsKey($Year)) { Stop-Msg "pas de plugin pour Revit $Year (versions possibles : 2020 a 2026)." }
    return $Year
  }
  $ok = @(Get-Revits | Where-Object { -not $_.LT -and $PluginSha.ContainsKey($_.Year) } | ForEach-Object { $_.Year } | Sort-Object -Unique)
  if ($ok.Count -eq 1) { return $ok[0] }
  if ($ok.Count -eq 0) { Stop-Msg "aucun Revit compatible detecte (2020 a 2026, pas Revit LT). S'il est installe ailleurs : -Year 2025." }
  Stop-Msg "plusieurs Revit installes ($($ok -join ', ')). Demande lequel utiliser, puis relance avec -Year."
}

function Get-Verified($url, $sha, $name) {
  $dl = Join-Path $Base 'downloads'
  New-Item -ItemType Directory -Force $dl | Out-Null
  $f = Join-Path $dl $name
  if (Test-Path -LiteralPath $f) {
    if ((Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash -eq $sha) { return $f }
    Remove-Item -LiteralPath $f -Force
  }
  Write-Host "Telechargement : $url"
  try { Invoke-WebRequest -Uri $url -OutFile $f -UseBasicParsing }
  catch { Stop-Msg "telechargement impossible ($($_.Exception.Message)). Verifie Internet, ou l'antivirus / proxy de l'entreprise." }
  if ((Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash -ne $sha) {
    Remove-Item -LiteralPath $f -Force
    Stop-Msg "le fichier $name ne correspond pas a l'original (empreinte differente). Il a ete supprime. Reessaie."
  }
  return $f
}

function Expand-Zip($zip, $dest) {
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Recurse -Force }
  New-Item -ItemType Directory -Force $dest | Out-Null
  [IO.Compression.ZipFile]::ExtractToDirectory($zip, $dest)
}

function Write-Registry($y, $m) {
  $cmds = Join-Path $AddinsRoot "$y\revit_mcp_plugin\Commands"
  $src = Join-Path $cmds 'RevitMCPCommandSet\command.json'
  if (-not (Test-Path -LiteralPath $src)) { Stop-Msg "plugin absent pour Revit $y : lance d'abord -Action plugin." }
  $set = [IO.File]::ReadAllText($src) | ConvertFrom-Json
  $list = @()
  foreach ($c in $set.commands) {
    if ($m -eq 'lecture' -and $ReadCmds -notcontains $c.commandName) { continue }
    if ($m -ne 'expert' -and $c.commandName -eq 'send_code_to_revit') { continue }
    $list += [ordered]@{
      commandName = $c.commandName
      assemblyPath = 'RevitMCPCommandSet\{VERSION}\RevitMCPCommandSet.dll'
      enabled = $true
      supportedRevitVersions = @("$y")
      description = $c.description
    }
  }
  $json = ConvertTo-Json ([ordered]@{ Commands = $list }) -Depth 6
  [IO.File]::WriteAllText((Join-Path $cmds 'commandRegistry.json'), $json, (New-Object Text.UTF8Encoding $false))
  Write-Host "Commandes actives : $($list.Count) (mode $m)"
}

function Get-Mode($y) {
  $f = Join-Path $AddinsRoot "$y\revit_mcp_plugin\Commands\commandRegistry.json"
  if (-not (Test-Path -LiteralPath $f)) { return $null }
  try { $n = @(([IO.File]::ReadAllText($f) | ConvertFrom-Json).Commands | Where-Object { $_.enabled } | ForEach-Object { $_.commandName }) } catch { return $null }
  if ($n.Count -eq 0) { return $null }
  if ($n -contains 'send_code_to_revit') { return 'expert' }
  if (@($n | Where-Object { $ReadCmds -notcontains $_ }).Count -eq 0) { return 'lecture' }
  return 'normal'
}

function Invoke-Node { # affiche la sortie, rend le code retour dans $script:NodeExit
  $env:PATH = "$NodeDir;$env:PATH"
  & $NodeExe @args
  $script:NodeExit = $LASTEXITCODE
}

function Test-Bridge { # vrai si le serveur MCP demarre
  if (-not (Test-Path -LiteralPath $NodeExe) -or -not (Test-Path -LiteralPath $ServerJs)) { return $false }
  & $NodeExe (Join-Path $PSScriptRoot 'test_connection.mjs') $ServerJs --handshake | Out-Null
  return ($LASTEXITCODE -eq 0)
}

function Get-FirewallRule { Get-NetFirewallRule -DisplayName $RuleName -ErrorAction SilentlyContinue | Where-Object { "$($_.Action)" -eq 'Block' -and "$($_.Enabled)" -eq 'True' } }

function Install-Bridge {
  if (Test-Bridge) { Write-Host 'OK : le serveur est deja installe et demarre.'; return }
  if (-not (Test-Path -LiteralPath $NodeExe)) {
    $z = Get-Verified "https://nodejs.org/dist/$NodeVer/node-$NodeVer-win-x64.zip" $NodeSha "node-$NodeVer.zip"
    Expand-Zip $z (Join-Path $Base 'node')
  }
  Write-Host "Node prive : $NodeExe"
  New-Item -ItemType Directory -Force $ServerDir | Out-Null
  Copy-Item (Join-Path $SkillDir 'server\*.json') $ServerDir -Force
  Write-Host 'Installation du serveur (1 a 2 minutes)...'
  Push-Location $ServerDir
  try { Invoke-Node (Join-Path $NodeDir 'node_modules\npm\bin\npm-cli.js') ci --no-fund --no-audit --ignore-scripts=false --loglevel=error }
  finally { Pop-Location }
  if ($script:NodeExit -ne 0) { Stop-Msg "npm a echoue (code $($script:NodeExit)). Lis le message ci-dessus. Si un fichier est verrouille : ferme Claude, puis reessaie." }
  if (-not (Test-Bridge)) {
    & $NodeExe (Join-Path $PSScriptRoot 'test_connection.mjs') $ServerJs --handshake
    Stop-Msg 'le serveur est installe mais ne demarre pas (detail ci-dessus).'
  }
  Write-Host 'OK : le serveur est installe et demarre.'
}

function Install-Plugin {
  $y = Resolve-Year
  if (Test-RevitRunning) { Stop-Msg 'Revit est ouvert. Enregistre le travail, ferme Revit, puis relance.' }
  $z = Get-Verified "https://github.com/mcp-servers-for-revit/mcp-servers-for-revit/releases/download/$PluginVer/mcp-servers-for-revit-$PluginVer-Revit$y.zip" $PluginSha[$y] "plugin-$PluginVer-Revit$y.zip"
  $tmp = Join-Path $Base "tmp-$y"
  Expand-Zip $z $tmp
  $dest = Join-Path $AddinsRoot "$y"
  New-Item -ItemType Directory -Force $dest | Out-Null
  # Une installation precedente (meme a la main) est mise de cote. Le ZIP contient aussi
  # revit-mcp.addin, doublon au meme identifiant qui provoque une erreur dans Revit : jamais copie.
  $bak = Join-Path $Base ("backup\$y-" + (Get-Date -Format 'yyyyMMdd-HHmmss'))
  foreach ($n in 'revit_mcp_plugin','mcp-servers-for-revit.addin','revit-mcp.addin') {
    $p = Join-Path $dest $n
    if (Test-Path -LiteralPath $p) {
      New-Item -ItemType Directory -Force $bak | Out-Null
      Copy-Item -LiteralPath $p $bak -Recurse -Force
      Remove-Item -LiteralPath $p -Recurse -Force
    }
  }
  if (Test-Path -LiteralPath $bak) { Write-Host "Ancienne installation mise de cote : $bak" }
  Copy-Item -LiteralPath (Join-Path $tmp 'revit_mcp_plugin') $dest -Recurse -Force
  Copy-Item -LiteralPath (Join-Path $tmp 'mcp-servers-for-revit.addin') $dest -Force
  Remove-Item -LiteralPath $tmp -Recurse -Force
  @(Get-ChildItem (Join-Path $dest 'revit_mcp_plugin') -Recurse -File) + @(Get-Item (Join-Path $dest 'mcp-servers-for-revit.addin')) | Unblock-File
  Write-Registry $y $Mode
  Write-Host "OK : plugin installe pour Revit $y dans $dest"
}

function Invoke-ClaudeConfig($verb) {
  $a = @((Join-Path $PSScriptRoot 'claude_config.mjs'), $verb, $NodeExe, $ServerJs)
  if ($Desktop) { $a += '--desktop' }
  if ($RemoveOld) { $a += '--remove-old' }
  Invoke-Node @a
}

function Invoke-Firewall {
  if (Get-FirewallRule) { Write-Host 'OK : la regle existe deja.'; return }
  $exes = @(Get-Revits | Where-Object { -not $_.LT -and (-not $Year -or $_.Year -eq $Year) } | ForEach-Object { $_.Exe })
  if ($exes.Count -eq 0) { Stop-Msg 'Revit.exe introuvable : impossible de viser la regle.' }
  $cmd = ($exes | ForEach-Object { "New-NetFirewallRule -DisplayName '$RuleName' -Direction Inbound -Action Block -Protocol TCP -LocalPort $Port -Program '$($_ -replace "'","''")' -ErrorAction Stop | Out-Null" }) -join '; '
  $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($cmd))
  try { Start-Process powershell.exe -Verb RunAs -Wait -WindowStyle Hidden -ArgumentList '-NoProfile','-EncodedCommand',$enc }
  catch { Stop-Msg "autorisation administrateur refusee. Sans cette regle : si Windows demande d'autoriser Revit sur le reseau, repondre Annuler." }
  if (Get-FirewallRule) { Write-Host 'OK : seul cet ordinateur peut parler au plugin Revit.' } else { Stop-Msg "la regle n'a pas ete creee." }
}

function Uninstall-All {
  if (Test-RevitRunning) { Stop-Msg 'Revit est ouvert. Ferme-le puis relance.' }
  if (Test-Path -LiteralPath $NodeExe) { Invoke-ClaudeConfig 'remove' }
  foreach ($y in $PluginSha.Keys | Sort-Object) {
    foreach ($n in 'revit_mcp_plugin','mcp-servers-for-revit.addin') {
      $p = Join-Path $AddinsRoot "$y\$n"
      if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Recurse -Force; Write-Host "Retire : $p" }
    }
  }
  foreach ($n in 'server','node','downloads') {
    $p = Join-Path $Base $n
    if (Test-Path -LiteralPath $p) {
      try { Remove-Item -LiteralPath $p -Recurse -Force; Write-Host "Retire : $p" }
      catch { Write-Host "Encore utilise (ferme Claude puis supprime-le a la main) : $p" }
    }
  }
  if (Get-FirewallRule) { Write-Host "Reste la regle de pare-feu '$RuleName' (a retirer en administrateur)." }
}

function Show-Check {
  $todo = @()
  Write-Host '--- Revit ---'
  $revits = @(Get-Revits)
  $years = @()
  if ($revits.Count -eq 0) { Write-Host '[!!] Aucun Revit detecte sur ce PC'; $todo += 'Installer Revit 2020 a 2026 (version complete), ou donner -Year' }
  foreach ($r in $revits) {
    if ($r.LT) { Write-Host "[!!] Revit LT $($r.Year) : n'accepte aucun plugin, connexion impossible" }
    elseif ($PluginSha.ContainsKey($r.Year)) { Write-Host "[OK] Revit $($r.Year) : $($r.Exe)"; $years += $r.Year }
    else { Write-Host "[!!] Revit $($r.Year) : pas de plugin pour cette version (2020 a 2026)" }
  }
  if ($Year -and $PluginSha.ContainsKey($Year)) { $years += $Year }
  $years = @($years | Sort-Object -Unique)
  $running = Test-RevitRunning
  Write-Host ("     Revit ouvert : " + $(if ($running) {'oui'} else {'non'}))

  Write-Host '--- Serveur (entre Claude et Revit) ---'
  if (Test-Bridge) { Write-Host '[OK] installe et demarre' } else { Write-Host '[!!] absent ou ne demarre pas'; $todo += 'Etape 1 : -Action bridge' }

  Write-Host '--- Plugin dans Revit ---'
  $anyPlugin = $false
  foreach ($y in $years) {
    $d = Join-Path $AddinsRoot "$y"
    $dll = Join-Path $d 'revit_mcp_plugin\RevitMCPPlugin.dll'
    if (-not (Test-Path -LiteralPath $dll) -or -not (Test-Path -LiteralPath (Join-Path $d 'mcp-servers-for-revit.addin'))) { Write-Host "[!!] Revit $y : plugin absent"; continue }
    $anyPlugin = $true
    $m = Get-Mode $y
    if ($m) { Write-Host "[OK] Revit $y : plugin installe, mode $m" } else { Write-Host "[!!] Revit $y : plugin installe mais aucune commande active"; $todo += "Activer les commandes : -Action mode -Year $y" }
    if (Test-Path -LiteralPath (Join-Path $d 'revit-mcp.addin')) { Write-Host "[!!] Revit $y : fichier en double revit-mcp.addin"; $todo += "Reinstaller le plugin : -Action plugin -Year $y" }
    if (Get-ChildItem (Join-Path $d 'revit_mcp_plugin') -Recurse -Filter *.dll | Get-Item -Stream Zone.Identifier -ErrorAction SilentlyContinue) { Write-Host "[!!] Revit $y : fichiers bloques par Windows"; $todo += "Reinstaller le plugin : -Action plugin -Year $y" }
    if (Test-Path -LiteralPath (Join-Path $env:ProgramData "Autodesk\Revit\Addins\$y\mcp-servers-for-revit.addin")) { Write-Host "[!!] Revit $y : le plugin est aussi installe pour tous les utilisateurs (ProgramData), doublon a retirer" }
    $log = Get-ChildItem (Join-Path $d 'revit_mcp_plugin\Logs') -Filter 'mcp_*.log' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime | Select-Object -Last 1
    if ($log) {
      $err = @(Get-Content -LiteralPath $log.FullName -Encoding UTF8 -ErrorAction SilentlyContinue | Select-String '\[Error\]' -Context 0,1 | Select-Object -Last 3)
      if ($err.Count) { Write-Host "[!!] Erreurs dans $($log.FullName) :"; $err | ForEach-Object { Write-Host "     $($_.Line) $($_.Context.PostContext)" } }
    }
  }
  if (-not $anyPlugin -and $years.Count) { $todo += 'Etape 2 : -Action plugin' + $(if ($years.Count -gt 1) { ' -Year (demander laquelle)' }) }
  if (Test-Path (Join-Path $env:APPDATA 'pyRevit')) { Write-Host '[i]  pyRevit est installe : conflit connu, son onglet peut disparaitre de Revit' }

  Write-Host '--- Claude ---'
  if (Test-Path -LiteralPath $NodeExe) {
    Invoke-ClaudeConfig 'status'
    if ($script:NodeExit -ne 0) { $todo += 'Etape 3 : -Action claude' }
  } else { $todo += 'Etape 3 : -Action claude' }

  Write-Host '--- Reseau ---'
  if (Get-FirewallRule) { Write-Host '[OK] acces depuis le reseau bloque' } else { Write-Host '[i]  regle de pare-feu absente (conseillee, etape 4)' }
  $l = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($l) {
    $pn = (Get-Process -Id $l.OwningProcess -ErrorAction SilentlyContinue).ProcessName
    if ($pn -eq 'Revit') { Write-Host "[OK] Revit ecoute (port $Port)" }
    else { Write-Host "[!!] port $Port deja pris par : $pn"; $todo += "Fermer $pn (il occupe le port $Port), puis recliquer sur le bouton dans Revit" }
  } else {
    Write-Host "[!!] Revit n'ecoute pas encore"
    if ($running) { $todo += 'Etape 5 : dans Revit, projet ouvert, cliquer sur Revit MCP Switch' } else { $todo += 'Etape 5 : ouvrir Revit avec un projet' }
  }
  Write-Host ''
  if ($todo.Count) { Write-Host 'A FAIRE :'; $todo | Select-Object -Unique | ForEach-Object { Write-Host "  - $_" } }
  else { Write-Host 'A FAIRE : rien a installer. Lance -Action test.' }
}

switch ($Action) {
  'check'    { Show-Check }
  'bridge'   { Install-Bridge }
  'plugin'   { Install-Plugin }
  'mode'     { $y = Resolve-Year; Write-Registry $y $Mode; Write-Host 'Pris en compte au prochain demarrage de Revit.' }
  'claude'   { if (-not (Test-Bridge)) { Stop-Msg 'installe d''abord le serveur : -Action bridge' }; Invoke-ClaudeConfig 'add'; exit $script:NodeExit }
  'firewall' { Invoke-Firewall }
  'test'     { if (-not (Test-Path -LiteralPath $ServerJs)) { Stop-Msg 'installe d''abord le serveur : -Action bridge' }; Invoke-Node (Join-Path $PSScriptRoot 'test_connection.mjs') $ServerJs; exit $script:NodeExit }
  'uninstall' { Uninstall-All }
}
