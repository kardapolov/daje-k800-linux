[CmdletBinding()]
param(
    [ValidatePattern('^[A-Za-z0-9._:-]+$')][string]$Serial,
    [ValidateRange(1,65535)][int]$AdbPort = 5037,
    [switch]$Install,
    [switch]$ReplaceDsu
)
$ErrorActionPreference = 'Stop'
if ($ReplaceDsu -and -not $Install) { throw '-ReplaceDsu requires -Install' }
$rows = @(& adb -P $AdbPort devices)
if ($LASTEXITCODE) { throw 'Could not list ADB devices' }
$available = @(foreach ($row in $rows) {
    if ($row -match '^([A-Za-z0-9._:-]+)\s+device$') { $Matches[1] }
})
if (-not $available.Count) { throw 'Connect the tablet in Android and authorize USB debugging.' }
if (-not $Serial) {
    Write-Host ('Authorized ADB devices: ' + ($available -join ', '))
    $Serial = Read-Host 'Enter the serial of your K800'
}
if ($available -cnotcontains $Serial) { throw 'Device is absent or unauthorized' }
function Invoke-Tablet([string[]]$Arguments) {
    $reply = & adb -P $AdbPort -s $Serial @Arguments
    if ($LASTEXITCODE) { throw "ADB failed ($LASTEXITCODE): $($Arguments[0])" }
    return $reply
}
function Test-Target {
    $properties = [ordered]@{
        'ro.serialno'=$Serial
        'ro.product.device'='Y57A'
        'ro.boot.hardware'='sun50iw10p1'
        'ro.fota.device'='K800'
        'ro.build.display.id'='K800_V01_25092818'
        'ro.boot.slot_suffix'='_a'
        'ro.boot.flash.locked'='0'
        'sys.boot_completed'='1'
    }
    foreach ($prop in $properties.Keys) {
        $actual = Invoke-Tablet @('shell','getprop',$prop)
        if ($actual -cne $properties[$prop]) { throw "Unexpected $prop ($actual)" }
    }
    $status = ((Invoke-Tablet @('shell','gsi_tool','status')) -join ' ').Trim()
    if ($status -cnotin @('installed disabled','normal')) { throw "Unexpected DSU state: $status" }
    return $status
}
$status = Test-Target
$imageBytes = 2592MB
$dataBytes = 16GB
function Get-FreeBytes {
    $columns = ((Invoke-Tablet @('shell','df','-k','/data') | Select-Object -Last 1).Trim() -split '\s+')
    if ($columns.Count -lt 6 -or $columns[3] -notmatch '^\d+$') { throw 'Unexpected df output' }
    return [long]$columns[3] * 1KB
}
$free = Get-FreeBytes
Write-Host "K800 $Serial | Y57A | K800_V01_25092818 | DSU: $status | /data free: $free bytes"
if (-not $Install) { return }
if ($status -ceq 'installed disabled' -and -not $ReplaceDsu) {
    throw 'Back up the existing DSU first. To replace it, specify -Install -ReplaceDsu.'
}
$file = 'k800-ubuntu.img.gz'
$path = Join-Path (Join-Path $PSScriptRoot 'out') $file
$sums = @(Get-Content -LiteralPath (Join-Path (Split-Path $path) SHA256SUMS))
$entry = @($sums | Where-Object { $_ -cmatch '^([a-f0-9]{64})  k800-ubuntu\.img\.gz$' })
if ($entry.Count -ne 1) { throw 'Missing unique compressed image hash' }
$hash = $entry[0].Substring(0,64)
if ((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne $hash) { throw 'Local image mismatch' }
$remoteName = "k800-$hash.img.gz"
$remote = "/sdcard/Download/$remoteName"
$staged = Invoke-Tablet @('shell',"if test -f '$remote'; then sha256sum '$remote'; fi")
$uploadBytes = 0
if (-not $staged) { $uploadBytes = (Get-Item -LiteralPath $path).Length }
elseif (($staged -split '\s+')[0] -cne $hash) { throw 'Conflicting file in Download' }
if ($free -lt ($imageBytes + $dataBytes + $uploadBytes + 128MB)) { throw 'Insufficient free space on /data' }
$confirm = "INSTALL $Serial"
if ($status -ceq 'installed disabled') {
    Write-Host 'All files in the old DSU system and userdata will be deleted.'
    $confirm = "REPLACE DSU $Serial"
}
if ((Read-Host "Type $confirm to continue") -cne $confirm) { throw 'Cancelled' }
if ($uploadBytes) { Invoke-Tablet @('push','-Z',$path,$remote) }
$remoteHash = (Invoke-Tablet @('shell','sha256sum',$remote)) -split '\s+'
if ($remoteHash[0] -cne $hash) { throw 'Uploaded image mismatch' }
if ((Test-Target) -cne $status) { throw 'Target or DSU state changed' }
if ((Get-FreeBytes) -lt ($imageBytes + $dataBytes + 128MB)) { throw 'Insufficient space after upload' }
if ($status -ceq 'installed disabled') {
    Invoke-Tablet @('shell','gsi_tool','wipe')
    if ((Test-Target) -cne 'normal') { throw 'DSU removal incomplete' }
}
$since = [long](Invoke-Tablet @('shell','date','+%s'))
Invoke-Tablet @('shell','am','start','-n','com.android.dynsystem/.VerificationActivity',
    '-a','android.os.image.action.START_INSTALL','-d',"file:///storage/emulated/0/Download/$remoteName",
    '--es','KEY_DSU_SLOT','dsu','--el','KEY_SYSTEM_SIZE',"$imageBytes",'--el','KEY_USERDATA_SIZE',"$dataBytes",
    '--ez','KEY_ENABLE_WHEN_COMPLETED','false')
Write-Host 'Approve the DSU installation on the tablet if prompted.'
$deadline = [DateTime]::UtcNow.AddMinutes(25)
do {
    Start-Sleep -Seconds 3
    $entries = @(Invoke-Tablet @('shell','logcat','-d','-v','epoch','-s','InstallationAsyncTask'))
    foreach ($line in $entries) {
        if ($line -match ('^\s*(\d+)\.\d+.*onPostExecute.*' + [regex]::Escape($remoteName) + ', result: (-?\d+)') -and [long]$Matches[1] -ge $since) {
            if ($Matches[2] -ne '1') { throw "Installation failed: $line" }
            Write-Host 'DSU installed. Use the Android DSU notification for the first boot.'
            return
        }
    }
} while ([DateTime]::UtcNow -lt $deadline)
throw 'Completion unconfirmed. Inspect Android DSU status before retrying.'
