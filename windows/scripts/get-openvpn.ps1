# Downloads OpenVPN's own Windows installer (OpenVPN 2, GPLv2; signed by
# OpenVPN Inc.) for the helper's OpenVPN server. The helper runs it when
# it is installed and OpenVPN is not (snake-core cmd/snaked
# install_windows.go): openvpn.exe, its drivers and OpenVPN's
# Interactive Service.
#
#   .\scripts\get-openvpn.ps1 -Arch x64|arm64 -Out <file.msi>
#
# The version is the one snake-core's helper expects
# (openvpnMSIVersion); the files are pinned by their SHA-256.
param(
    [ValidateSet('x64', 'arm64')] [string] $Arch = 'x64',
    [Parameter(Mandatory)] [string] $Out
)
$ErrorActionPreference = 'Stop'
$version = '2.7.10-I001'
$hashes = @{
    'x64'   = '77B20C83628280422CA04D8979FF61E5871592283231B258EEC63AFD1E8F3BC3'
    'arm64' = '07C8AA83D9C0D682B23EC4E5B3E3AA1CA71759B17EEF54EA786B21BA95131926'
}
$name = if ($Arch -eq 'arm64') { "OpenVPN-$version-arm64.msi" } else { "OpenVPN-$version-amd64.msi" }
$ProgressPreference = 'SilentlyContinue' # Windows PowerShell 5.1 downloads slowly with it
$tmp = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid())
New-Item -ItemType Directory $tmp | Out-Null
try {
    $file = Join-Path $tmp $name
    Invoke-WebRequest "https://swupdate.openvpn.org/community/releases/$name" -OutFile $file -UseBasicParsing
    # The signer first: a new version's hash is taken from a run where
    # only this check stood.
    $signature = Get-AuthenticodeSignature $file
    if ($signature.Status -ne 'Valid') { throw "$name is not signed: $($signature.Status)" }
    $subject = $signature.SignerCertificate.Subject
    if ($subject -cnotmatch '(^|,\s*)O=("OpenVPN Inc\.?"|OpenVPN Inc\.?)(,|$)') {
        throw "$name is signed by $subject, not OpenVPN Inc."
    }
    $got = (Get-FileHash $file -Algorithm SHA256).Hash
    if ($got -ne $hashes[$Arch]) { throw "$name is not the expected file (SHA-256 $got; signer $subject, $($signature.SignerCertificate.Thumbprint))" }
    New-Item -ItemType Directory -Force (Split-Path -Parent $Out) | Out-Null
    Move-Item -Force $file $Out
    if ((Get-FileHash $Out -Algorithm SHA256).Hash -ne $hashes[$Arch]) {
        Remove-Item -Force $Out
        throw "$Out changed while it was moved"
    }
    Copy-Item (Join-Path $PSScriptRoot '..\..\third-party\openvpn\*') (Split-Path -Parent $Out)
    Write-Host "$name -> $Out"
} finally {
    Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
}
