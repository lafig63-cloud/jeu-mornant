# Mise a jour automatique du jeu Mornant (lance par Lancer-Mornant.bat).
# Regarde s'il existe une version plus recente sur GitHub (branche main du depot), la telecharge et remplace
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
    $commit = Invoke-RestMethod -Uri "https://api.github.com/repos/$($cfg.depot)/commits/main" -Headers @{ "User-Agent" = "jeu-mornant" } -TimeoutSec 15
} catch {
    Write-Host "Pas de connexion au serveur de mises a jour : on lance la version actuelle."
    exit 0
}
$distante = $commit.sha
if ($distante -eq $locale) { Write-Host "Jeu a jour."; exit 0 }
Write-Host "Nouvelle version disponible : $($commit.commit.message.Split("`n")[0])"
Write-Host "Telechargement (environ 130 Mo, patientez)..."
$tmp = Join-Path $env:TEMP "jeu-mornant-maj"
if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
New-Item -ItemType Directory $tmp | Out-Null
$zip = Join-Path $tmp "jeu.zip"
try {
    $ProgressPreference = "SilentlyContinue"
    Invoke-WebRequest -Uri "https://github.com/$($cfg.depot)/archive/$distante.zip" -OutFile $zip -UseBasicParsing
    Expand-Archive $zip -DestinationPath $tmp -Force
} catch {
    Write-Host "Echec du telechargement : on lance la version actuelle."
    exit 0
}
$src = (Get-ChildItem $tmp -Directory | Select-Object -First 1).FullName
# le dossier game est remplace (sauf le cache d'import .godot), le reste est mis a jour
robocopy (Join-Path $src "game") (Join-Path $ici "game") /MIR /XD ".godot" /NFL /NDL /NJH /NJS /NP | Out-Null
robocopy $src $ici /E /XD "game" "cache" /NFL /NDL /NJH /NJS /NP | Out-Null
Set-Content -Path $verFile -Value $distante
Remove-Item $tmp -Recurse -Force
Write-Host "Mise a jour terminee."
exit 0
