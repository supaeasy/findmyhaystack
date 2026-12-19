$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force "$PSScriptRoot/target" | Out-Null
$fixture = "$PSScriptRoot/target/test-tags.json"
$tag = @{
    name = 'Bench'
    apple = @{ rolling = $false; keys = @(@{public=[Convert]::ToBase64String([byte[]](0..27));private='PRIVATE_SENTINEL'}) }
    google = @{ rolling = $false; eid = [Convert]::ToHexString([byte[]](28..47)); eik='EIK_SENTINEL' }
}
ConvertTo-Json -InputObject @($tag) -Depth 6 | Set-Content $fixture
foreach ($device in 'pico-w','pico-2-w') {
    & "$PSScriptRoot/build.ps1" -Device $device -Tag Bench -StudioFile $fixture
    $id = [IO.File]::ReadAllBytes("$PSScriptRoot/target/fixture-only/$device.bin")
    if ([Convert]::ToHexString($id) -ne [Convert]::ToHexString([byte[]](0..47))) {throw 'Identity mismatch'}
}

$tag.apple.rolling=$true
$tag.apple.interval=15
$tag.apple.keys+=@{public=[Convert]::ToBase64String([byte[]](1..28))}
$tag.google=@{rolling=$true; eik=[Convert]::ToHexString([byte[]](0..31));pairDate=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()}
ConvertTo-Json -InputObject @($tag) -Depth 6 | Set-Content $fixture
foreach ($device in 'pico-w','pico-2-w') {
    & "$PSScriptRoot/build.ps1" -Device $device -Tag Bench -StudioFile $fixture -ScheduleDays 1
    $id = [IO.File]::ReadAllBytes("$PSScriptRoot/target/fixture-only/rolling/$device.bin")
    if ([Convert]::ToHexString($id[66..105]) -ne 'e6cec9ca5505f86e82781bcbe75984acb3ce5e033a19ac7db9a3a9140c0faceae210ec57a127fb31') {throw 'Rolling EID mismatch'}
}
foreach ($device in 'pico-w','pico-2-w') {
    & "$PSScriptRoot/build.ps1" -Device $device -Tag Bench -StudioFile $fixture -ScheduleDays 1 -FixedPower
    $fast = "$PSScriptRoot/target/fixture-only/rolling/fixed-power/$device.bin"
    # The phase in the first four bytes advances while the builds run.
    $normalIds = [IO.File]::ReadAllBytes("$PSScriptRoot/target/fixture-only/rolling/$device.bin")
    $fastIds = [IO.File]::ReadAllBytes($fast)
    if ([Convert]::ToHexString($normalIds,4,102) -ne [Convert]::ToHexString($fastIds,4,102)) {throw 'Fixed-power key mismatch'}
}
