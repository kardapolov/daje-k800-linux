param(
    [string]$Command,
    [string]$ViewerHostFile,
    [string]$IdentityFile = $(if ($env:K800_SSH_IDENTITY) { $env:K800_SSH_IDENTITY } else { Join-Path $env:USERPROFILE '.ssh/daje_k800' })
)
$ErrorActionPreference = 'Stop'
$adapter = @(Get-NetAdapter | Where-Object { $_.MacAddress -eq '02-4B-38-00-00-01' -and $_.Status -eq 'Up' })
if ($adapter.Count -ne 1) { throw 'K800 USB network adapter is unavailable' }
$disk = @(Get-Volume | Where-Object { $_.FileSystemLabel -eq 'K800REPORT' -and $_.DriveLetter })
if ($disk.Count -ne 1) { throw 'K800 USB boot report is unavailable' }
$report = Get-Content -Raw -LiteralPath ("{0}:\BOOT.TXT" -f $disk[0].DriveLetter)
if ($report -notmatch '(?m)^SSH host key: (ssh-ed25519 [A-Za-z0-9+/=]+)(?: |\r?$)') {
    throw 'No SSH host key in the USB boot report'
}
$hostKey = $Matches[1]
$known = if ($ViewerHostFile) { $ViewerHostFile } else { [System.IO.Path]::GetTempFileName() }
try {
    Set-Content -LiteralPath $known -Encoding ascii -Value "k800-usb $hostKey"
    $addr = "fe80::800%$($adapter[0].ifIndex)"
    $options = @('-o','HostKeyAlias=k800-usb','-o','StrictHostKeyChecking=yes',
        '-o',("UserKnownHostsFile=`"{0}`"" -f ($known -replace '\\','/')),
        '-o','IdentitiesOnly=yes','-o','BatchMode=yes','-o','ConnectTimeout=6',
        '-i',$IdentityFile)
    $ipv4 = Get-NetIPAddress -InterfaceIndex $adapter[0].ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.AddressState -eq 'Preferred' -and $_.IPAddress -like '169.254.*' } |
        Select-Object -First 1
    if ($ipv4) {
        $addr = '169.254.80.8'
        $options += @('-b', $ipv4.IPAddress)
    }
    $remote = @("tablet@$addr")
    if ($ViewerHostFile) {
        ConvertTo-Json -Compress -InputObject ($options + $remote)
        return
    }
    if ($Command) { $remote += $Command }
    & ssh @options @remote
    $result = $LASTEXITCODE
} finally {
    if (-not $ViewerHostFile) { Remove-Item -LiteralPath $known }
}
exit $result
