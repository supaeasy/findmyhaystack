function New-TrackerSchedule($Entry, [int]$Days) {
    $appleKeys = @($Entry.apple.keys)
    $count = $appleKeys.Count
    if ($count -lt 1 -or $count -gt 50 -or [bool]$Entry.apple.rolling -ne ($count -gt 1)) {
        throw 'Expected one static Apple key or 2 to 50 rolling keys.'
    }
    $minutes = if ($Entry.apple.rolling) { [int]$Entry.apple.interval } else { 1 }
    if ($minutes -lt 1 -or $minutes -gt 65535) { throw 'Invalid Apple interval in minutes.' }
    $keys = [Collections.Generic.List[byte]]::new()
    foreach ($item in $appleKeys) {
        $public = [Convert]::FromBase64String($item.public)
        if ($public.Length -ne 28 -or ($public | Select-Object -Unique).Count -lt 2) {throw 'Invalid Apple key'}
        $keys.AddRange($public)
    }
    $google = $Entry.google
    $phase = 0
    if ($google.rolling) {
        if ($google.eik -notmatch '^[0-9a-f]{64}$' -or [long]$google.pairDate -le 0) {throw 'Missing rolling Google EIK or pair date'}
        $counter = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() - [long]$google.pairDate
        if ($counter -lt 0) {throw 'Google pairing time is in the future'}
        $phase = $counter % 1024
        $windows = [int][Math]::Ceiling(($Days * 86400 + $phase) / 1024.0)
        $image = 'ghcr.io/supaeasy/findmyhaystack@sha256:c6bbb3858310b0ae17a530d02da12a475bb9e98032a87e267a40ff62466315c2'
        $request = @{key=$google.eik;counter=$counter;windows=$windows} | ConvertTo-Json -Compress
        $encoded = $request | docker run --rm -i --network none --read-only --entrypoint python $image -B -c (Get-Content "$PSScriptRoot/schedule.py" -Raw)
        if ($LASTEXITCODE) {throw 'Offline Google ID generation failed'}
        $ids = [Convert]::FromBase64String($encoded)
        if ($ids.Length -ne 20*$windows) {throw 'Incomplete Google schedule'}
    } else {
        if ($google.eid -notmatch '^[0-9a-f]{40}$') {throw 'Missing static Google EID'}
        $ids = [Convert]::FromHexString($google.eid)
    }
    $header = [BitConverter]::GetBytes([uint32]$phase) + [BitConverter]::GetBytes([uint32]($minutes*60)) + [byte[]]@($count,[bool]$google.rolling)
    return ,([byte[]]($header + $keys.ToArray() + $ids))
}
