param(
    [ValidateRange(1,3600)] [int]$Seconds=40,
    [ValidateSet('pico-w','pico-2-w')] [string]$Device='pico-w',
    [switch]$FixedPower
)
$ErrorActionPreference='Stop'
Push-Location "$PSScriptRoot/.."
try {
    $directory='target/provisioned/rolling'
    if ($FixedPower) { $directory+='/fixed-power' }
    $file=Resolve-Path "$directory/$Device.bin"
    $metadata="$env:windir\System32\WinMetadata"
    & "$env:windir\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /out:target\WatchRolling.exe /r:$metadata\Windows.Devices.winmd /r:$metadata\Windows.Foundation.winmd /r:$metadata\Windows.Storage.winmd /r:System.Runtime.WindowsRuntime.dll /r:System.Runtime.dll /r:System.Runtime.InteropServices.WindowsRuntime.dll .\tools\CheckRotation.cs
    if ($LASTEXITCODE) { throw 'Scanner compilation failed.' }
    & .\target\WatchRolling.exe $Seconds $file.Path
    if ($LASTEXITCODE) { Write-Warning 'Both networks were not observed. Check Bluetooth and the build profile.' }
} finally { Pop-Location }
