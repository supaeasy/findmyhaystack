param(
    [switch]$FixedPower,
    [ValidateRange(1,730)] [int]$ScheduleDays = 730,
    [ValidateSet('pico-w','pico-2-w')] [string]$Device,
    [string]$Tag,
    [string]$StudioFile = "$env:APPDATA/FindMyHaystack Studio/tags.json"
)
$ErrorActionPreference = 'Stop'
if ($Tag -and !$Device) { throw 'Choose one -Device per Studio tag.' }
$previousIdentity = $env:TRACKER_IDENTITY
if ($Tag) { $StudioFile = (Resolve-Path -LiteralPath $StudioFile).Path }
Push-Location $PSScriptRoot
try {
    $features = @()
    $output = 'dist'
    if ($Tag) {
        $tags = Get-Content -Raw -LiteralPath $StudioFile | ConvertFrom-Json
        $selected = @($tags | Where-Object { $_.name -ceq $Tag })
        if ($selected.Count -ne 1) { throw 'Expected one Studio tag with that exact name.' }
        $entry = $selected[0]
        $rolling = $entry.apple.rolling -or $entry.google.rolling
        . "$PSScriptRoot/schedule.ps1"
        $schedule = New-TrackerSchedule $entry $ScheduleDays
        if ($rolling) {
            $identity = $schedule
            $features = @('--features','rolling')
        } else {
            $identity = $schedule[10..57]
            $features = @('--features','dual')
        }
        $output = 'target/provisioned'
        if ($StudioFile -eq "$PSScriptRoot\target\test-tags.json") { $output = "target/fixture-only" }
        New-Item -ItemType Directory -Force $output | Out-Null
        if ($rolling) { $output += "/rolling"; New-Item -ItemType Directory -Force $output | Out-Null }
        if ($FixedPower) {
            $features += @('--features','fixed-power')
            $output += "/fixed-power"
            New-Item -ItemType Directory -Force $output | Out-Null
        }
        $env:TRACKER_IDENTITY = "$PSScriptRoot/$output/$Device.bin"
        [IO.File]::WriteAllBytes($env:TRACKER_IDENTITY, [byte[]]$identity)
    }
    if ($FixedPower -and !$Tag) { throw 'Fixed power requires a provisioned -Tag and -Device.' }
    $hostTriple = ((rustc -vV | Select-String '^host: ').Line -split ' ')[1]
    $copy = "$(rustc --print sysroot)/lib/rustlib/$hostTriple/bin/llvm-objcopy"
    cargo test --locked --lib
    if ($LASTEXITCODE) { throw 'Tests failed' }
    New-Item -ItemType Directory -Force dist | Out-Null
    foreach ($board in @(
        @{name='pico-w'; target='thumbv6m-none-eabi'; family='e48bff56'; vector=256},
        @{name='pico-2-w'; target='thumbv8m.main-none-eabihf'; family='e48bff59'; vector=0}
    )) {
        if ($Device -and $board.name -ne $Device) { continue }
        $target = $board.target
        cargo build --locked --release --target $target @features
        if ($LASTEXITCODE) { throw "Build failed for $target" }
        $elf = "$PSScriptRoot/target/$target/release/tracker"
        & $copy -O binary $elf "$elf.bin"
        if ($LASTEXITCODE) { throw 'Check rustup component add llvm-tools' }
        $bytes = [IO.File]::ReadAllBytes("$elf.bin")
        $reset = [BitConverter]::ToUInt32($bytes, $board.vector + 4)
        if ($reset -lt 0x10000001 -or $reset -ge 0x10000000 + $bytes.Length -or !($reset -band 1)) {
            throw 'Invalid reset vector'
        }
        $count = [int][Math]::Ceiling($bytes.Length / 256)
        $family = [Convert]::ToUInt32($board.family,16)
        $file = "$PSScriptRoot/$output/$($board.name).uf2"
        $writer = [IO.BinaryWriter]::new([IO.File]::Create($file))
        try {
            for ($i=0; $i -lt $count; $i++) {
                $offset = $i * 256
                foreach ($word in @(0x0A324655,0x9E5D5157,0x2000,(0x10000000+$offset),256,$i,$count,$family)) {
                    $writer.Write($word)
                }
                $size = [Math]::Min(256, $bytes.Length - $offset)
                $writer.Write($bytes,$offset,$size)
                $writer.Write([byte[]]::new(476-$size))
                $writer.Write(0x0AB16F30)
            }
        } finally { $writer.Dispose() }
        $uf2 = [IO.File]::ReadAllBytes($file)
        if ($uf2.Length -ne 512*$count) { throw 'Wrong UF2 size' }
        $decoded = [byte[]]::new($bytes.Length)
        for ($i=0; $i -lt $count; $i++) {
            $base = 512*$i
            if ([BitConverter]::ToUInt32($uf2,$base+8) -ne (1 -shl 13) -or
                [BitConverter]::ToUInt32($uf2,$base+28) -ne $family -or
                [BitConverter]::ToUInt32($uf2,$base+12) -ne 0x10000000+256*$i -or
                [BitConverter]::ToUInt32($uf2,$base+508) -ne 0x0AB16F30) { throw "Bad block $i" }
            [Array]::Copy($uf2,$base+32,$decoded,256*$i,[Math]::Min(256,$bytes.Length-256*$i))
        }
        if ([Convert]::ToBase64String($bytes) -cne [Convert]::ToBase64String($decoded)) { throw 'Payload mismatch' }
        Write-Output "Verified $file ($count blocks)"
    }
} finally {
    $env:TRACKER_IDENTITY = $previousIdentity
    Pop-Location
}
