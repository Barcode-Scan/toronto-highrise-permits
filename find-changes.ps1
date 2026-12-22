# Compares two city.json files and writes alert.md (the alert text) and alert-title.txt when something changed.
param([Parameter(Mandatory)][string]$Old, [Parameter(Mandatory)][string]$New, [string]$OutDir = '.', [switch]$Test)
$ErrorActionPreference = 'Stop'
function Read-City($f) { $x = ConvertFrom-Json ([IO.File]::ReadAllText((Resolve-Path $f).Path)); $x }
$was = @{}; foreach ($r in Read-City $Old) { $was[$r.address] = $r.stage }
$rows = @(Read-City $New)
if ($was.Count -lt 100 -or $rows.Count -lt 100) { throw 'City list looks incomplete' }
$hits = @(foreach ($r in $rows) {
    $o = $was[$r.address]
    if (-not $o) { [pscustomobject]@{ what = "New site: $($r.stage)"; r = $r } }
    elseif ($o -ne $r.stage) { [pscustomobject]@{ what = "$o to $($r.stage)"; r = $r } }
})
if (-not $hits -and $Test) { $hits = @([pscustomobject]@{ what = 'TEST ONLY, nothing changed'; r = $rows[0] }) }
if (-not $hits) { Write-Host 'No changes'; return }
$hits = @($hits | Sort-Object { $_.what -notmatch 'Permit issued$' }, { -$_.r.storeys })
$lines = foreach ($h in $hits | Select-Object -First 60) {
    $r = $h.r; $name = if ("$($r.url)" -match '^https?://[^\s)]+$') { "[$($r.address)]($($r.url))" } else { $r.address }
    # Shown as code, so nothing in the City's text can act as a mention or link
    "- **$name**, $($r.storeys) storeys: $($h.what)`n  ``$("$($r.about)" -replace '`', "'")``"
}
if ($hits.Count -gt 60) { $lines += "- and $($hits.Count - 60) more" }
$first = $hits[0]
$title = if ($Test) { 'Test alert: ' } else { '' }
$title += if ($hits.Count -eq 1) { "$($first.r.address) ($($first.r.storeys) storeys): $($first.what)" } else { "$($hits.Count) highrise updates, first: $($first.r.address) ($($first.r.storeys) storeys)" }
$body = ($lines -join "`n") + "`n`n[Open the full list](https://barcode-scan.github.io/toronto-highrise-permits/)`n`nContains information licensed under the Open Government Licence - Toronto.`n"
$enc = New-Object System.Text.UTF8Encoding($false); $dir = (Resolve-Path $OutDir).Path
[IO.File]::WriteAllText((Join-Path $dir 'alert.md'), $body, $enc)
[IO.File]::WriteAllText((Join-Path $dir 'alert-title.txt'), $title, $enc)
Write-Host "$($hits.Count) changes: $title"