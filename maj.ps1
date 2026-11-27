# Mise a jour automatique du jeu Mornant (lance par Lancer-Mornant.bat).
# Regarde s'il existe une version plus recente sur GitHub, la telecharge et remplace
# les fichiers du jeu. Vos sauvegardes (quetes, reglages) ne sont pas touchees :
# elles sont dans %APPDATA%\Godot\app_userdata\.
$ErrorActionPreference = "Stop"
$ici = Split-Path -Parent $MyInvocation.MyCommand.Path
$cfgFile = Join-Path $ici "mise-a-jour.json"
if (-not (Test-Path $cfgFile)) { exit 0 }
$cfg = Get-Content $cfgFile -Raw | ConvertFrom-Json
if (-not $cfg.depot) { exit 0 }
$verFile = Join-Path $ici "version.txt"
$locale = if (Test-Path $verFile) { (Get-Content $verFile -Raw).Trim() } else { "" }
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $rel = Invoke-RestMethod -Uri "https://api.github.com/repos/$($cfg.depot)/releases/latest" -Headers @{ "User-Agent" = "jeu-mornant" } -TimeoutSec 15
} catch {
    Write-Host "Pas de connexion au serveur de mises a jour : on lance la version actuelle."
    exit 0
}
if ($rel.tag_name -eq $locale) { Write-Host "Jeu a jour ($locale)."; exit 0 }
$asset = $rel.assets | Where-Object { $_.name -eq "jeu-mornant.zip" } | Select-Object -First 1
if (-not $asset) { exit 0 }
Write-Host "Nouvelle version $($rel.tag_name) : telechargement ($([math]::Round($asset.size / 1MB)) Mo)..."
$tmp = Join-Path $env:TEMP "jeu-mornant-maj"
if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
New-Item -ItemType Directory $tmp | Out-Null
$zip = Join-Path $tmp "jeu.zip"
try {
    Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $zip -UseBasicParsing
    Expand-Archive $zip -DestinationPath $tmp -Force
} catch {
    Write-Host "Echec du telechargement : on lance la version actuelle."
    exit 0
}
$src = Join-Path $tmp "jeu-mornant"
# le dossier game est remplace (sauf le cache d'import .godot), le reste est mis a jour
robocopy (Join-Path $src "game") (Join-Path $ici "game") /MIR /XD ".godot" /NFL /NDL /NJH /NJS /NP | Out-Null
robocopy $src $ici /E /XD "game" "cache" /NFL /NDL /NJH /NJS /NP | Out-Null
Set-Content -Path $verFile -Value $rel.tag_name
Remove-Item $tmp -Recurse -Force
Write-Host "Mise a jour terminee : $($rel.tag_name)"
exit 0
