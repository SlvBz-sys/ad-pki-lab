<#
.SYNOPSIS
Read-only health check for a two-tier AD CS lab (Issuing CA, HTTP CRL/AIA, root trust).

.DESCRIPTION
Скрипт ничего не меняет: проверяет ответ certutil -CAInfo, статус службы CertSvc,
наличие корневого сертификата в LocalMachine\Root и HTTP-доступность файлов
CRL/AIA. Запускать на машине Issuing CA или на машине, где доступен certutil
и настроены права на чтение CA.

.EXAMPLE
.\Test-PkiHealth.ps1
.\Test-PkiHealth.ps1 -IssuingCaConfig 'pki-01\EXAMPLE Issuing CA' -PkiBaseUrl 'http://pki.example.internal'
#>
[CmdletBinding()]
param(
    [string]$IssuingCaConfig = 'pki-01\EXAMPLE Issuing CA',
    [string]$PkiBaseUrl = 'http://pki.example.internal',
    [string]$RootCaCommonName = 'EXAMPLE Root CA',
    [string]$IssuingCaCommonName = 'EXAMPLE Issuing CA'
)

$ErrorActionPreference = 'Stop'
$script:Failed = 0

function Write-Check {
    param(
        [string]$Name,
        [bool]$Ok,
        [string]$Detail = ''
    )
    if ($Ok) {
        Write-Host ("[OK]   {0} {1}" -f $Name, $Detail)
    } else {
        Write-Host ("[FAIL] {0} {1}" -f $Name, $Detail)
        $script:Failed++
    }
}

# 1. Issuing CA отвечает
try {
    $caInfo = (certutil -CAInfo $IssuingCaConfig 2>&1 | Out-String)
    Write-Check 'Issuing CA отвечает' ($caInfo -match [regex]::Escape($IssuingCaCommonName))
} catch {
    Write-Check 'Issuing CA отвечает' $false $_.Exception.Message
}

# 2. Служба CertSvc
$svc = Get-Service -Name certsvc -ErrorAction SilentlyContinue
Write-Check 'Служба CertSvc запущена' ($null -ne $svc -and $svc.Status -eq 'Running')

# 3. Корневой сертификат в доверенных
$roots = @(Get-ChildItem Cert:\LocalMachine\Root |
    Where-Object { $_.Subject -like "CN=$RootCaCommonName*" })
Write-Check 'Корневой сертификат в LocalMachine\Root' ($roots.Count -gt 0)
if ($roots.Count -gt 0) {
    $root = $roots | Sort-Object NotAfter -Descending | Select-Object -First 1
    Write-Check 'Срок корневого сертификата' ($root.NotAfter -gt (Get-Date)) ("до " + $root.NotAfter.ToString('yyyy-MM-dd'))
}

# 4. HTTP-доступность CRL и сертификатов
$paths = @(
    '/crl/EXAMPLE-Root-CA.crl',
    '/crl/EXAMPLE-Issuing-CA.crl',
    '/crl/EXAMPLE-Issuing-CA+.crl',
    '/certs/EXAMPLE-Root-CA.crt',
    '/certs/EXAMPLE-Issuing-CA.crt'
)
$base = $PkiBaseUrl.TrimEnd('/')
foreach ($path in $paths) {
    $url = $base + $path
    try {
        $resp = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 10
        Write-Check ("HTTP " + $path) ($resp.StatusCode -eq 200) ("HTTP " + $resp.StatusCode)
    } catch {
        Write-Check ("HTTP " + $path) $false $_.Exception.Message
    }
}

if ($script:Failed -gt 0) {
    Write-Host ("Итог: проверок с ошибкой — {0}" -f $script:Failed)
    exit 1
}
Write-Host 'Итог: все проверки пройдены'
exit 0
