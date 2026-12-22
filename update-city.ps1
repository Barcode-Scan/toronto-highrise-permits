# Gets highrise (8+ storeys) planning files and new-building permits from City of Toronto Open Data
# Leaves out people's names: planners, and builder names that are not a company.
# and writes site\city.json. Free data under the Open Government Licence - Toronto, refreshed daily.
$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = 'Tls12'
$root = $PSScriptRoot
$api = 'https://ckan0.cf.opendata.inter.prod-toronto.ca/api/3/action'
Add-Type -AssemblyName System.Web.Extensions
$js = New-Object Web.Script.Serialization.JavaScriptSerializer; $js.MaxJsonLength = [int]::MaxValue

function Get-Rows($package, $query) {
    $id = ((Invoke-RestMethod "$api/package_show?id=$package" -TimeoutSec 60).result.resources | Where-Object datastore_active | Select-Object -First 1).id
    $all = New-Object Collections.ArrayList; $offset = 0
    do {
        $tmp = [IO.Path]::GetTempFileName()
        try {
            Invoke-WebRequest "$api/datastore_search?resource_id=$id&limit=32000&offset=$offset&$query" -UseBasicParsing -TimeoutSec 120 -OutFile $tmp
            $res = $js.DeserializeObject([IO.File]::ReadAllText($tmp, [Text.Encoding]::UTF8))['result']
        } finally { Remove-Item $tmp -ErrorAction SilentlyContinue }
        $all.AddRange(@($res['records'])); $offset += 32000
    } while ($offset -lt $res['total'])
    , $all
}
# Tallest storey count named in the description, leaving out "existing 12-storey building"
function Storeys($text) {
    $max = 0; $t = "$text" -replace '(?i)existing\s+(?:\w+\s+){0,2}\d{1,3}\s*-?\s*stor\w+', ''
    foreach ($m in [regex]::Matches($t, '(?i)(\d{1,3})\s*-?\s*stor(?:e?y|ies|eys)')) { $v = [int]$m.Groups[1].Value; if ($v -le 120 -and $v -gt $max) { $max = $v } }
    $max
}
function Addr($r) {
    $a = (@($r['STREET_NUM'], $r['STREET_NAME'], $r['STREET_TYPE'], $r['STREET_DIRECTION']) | ForEach-Object { "$_".Trim() } | Where-Object { $_ }) -join ' '
    (Get-Culture).TextInfo.ToTitleCase($a.ToLower())
}
function Day($d) { $s = "$d"; if ($s.Length -ge 10) { $s.Substring(0, 10) } else { '' } }

$apps = Get-Rows 'development-applications' 'fields=STREET_NUM,STREET_NAME,STREET_TYPE,STREET_DIRECTION,DATE_SUBMITTED,STATUS,DESCRIPTION,APPLICATION_URL'
$permits = Get-Rows 'building-permits-active-permits' ('filters=' + [uri]::EscapeDataString('{"PERMIT_TYPE":"New Building"}'))
if ($apps.Count -lt 5000 -or $permits.Count -lt 500) { throw "City data looks incomplete ($($apps.Count) files, $($permits.Count) permits). Keeping the previous copy." }

$sites = @{}
function Site($r) { $k = Addr $r; if (-not $script:sites[$k]) { $script:sites[$k] = @{ address = $k; storeys = 0; apps = @(); permits = @() } }; $script:sites[$k] }
foreach ($r in $apps) { $n = Storeys $r['DESCRIPTION']; if ($n -ge 8) { $s = Site $r; $s.apps += , $r; if ($n -gt $s.storeys) { $s.storeys = $n } } }
foreach ($r in $permits) { $n = Storeys $r['DESCRIPTION']; if ($n -ge 8) { $s = Site $r; $s.permits += , $r; if ($n -gt $s.storeys) { $s.storeys = $n } } }

$dead = 'Closed|Refus|Inactive|Dismiss|Cancel|Abandon|Withdrawn'
$out = foreach ($s in $sites.Values) {
    $open = @($s.apps | Where-Object { $_['STATUS'] -notmatch $dead } | Sort-Object { $_['DATE_SUBMITTED'] } -Descending)
    $live = @($s.permits | Where-Object { $_['STATUS'] -notmatch $dead })
    if (-not $open -and -not $live) { continue }
    $issued = @($live | ForEach-Object { Day $_['ISSUED_DATE'] } | Where-Object { $_ } | Sort-Object)
    $newest = @($live | Sort-Object { $_['APPLICATION_DATE'] } -Descending)
    $o = [ordered]@{ address = $s.address; storeys = $s.storeys
        stage = $(if ($issued) { 'Permit issued' } elseif ($live) { 'Permit applied' } else { 'Planning' }) }
    if ($issued) { $o.issued = $issued[0] }
    if ($live) { $o.applied = Day $newest[0]['APPLICATION_DATE']; $o.permit = "$($newest[0]['STATUS'])".Trim() }
    $b = @($live | ForEach-Object { "$($_['BUILDER_NAME'])".Trim() } | Where-Object { $_ -match '(?i)\b(inc|ltd|limited|corp|corporation|company|group|construct\w*|contract\w*|build\w*|develop\w*|homes|partnership|lp)\b' } | Select-Object -Unique) -join ', '; if ($b) { $o.builder = $b }
    if ($open) {
        $a = $open[0]; $o.planning = "$($a['STATUS'])".Trim(); $o.submitted = Day $a['DATE_SUBMITTED']; $o.url = "$($a['APPLICATION_URL'])"
    }
    $o.latest = @($o.issued, $o.applied, $o.submitted | Where-Object { $_ } | Sort-Object)[-1]
    $src = if ($newest) { $newest | Sort-Object { "$($_['DESCRIPTION'])" -match '(?i)^\s*revision' } | Select-Object -First 1 } else { $open[0] }
    $d = ("$($src['DESCRIPTION'])" -replace '\s+', ' ').Trim(); if ($d.Length -gt 420) { $d = $d.Substring(0, 420) + '...' }
    $o.about = $d
    [pscustomobject]$o
}
$out = @($out | Sort-Object latest -Descending)
$enc = New-Object System.Text.UTF8Encoding($false)
[IO.File]::WriteAllText((Join-Path $root 'site\city.json'), "[`n" + (($out | ForEach-Object { ConvertTo-Json $_ -Compress }) -join ",`n") + "`n]", $enc)
[IO.File]::WriteAllText((Join-Path $root 'site\cityinfo.json'), ('[{"time":"' + (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') + '"}]'), $enc)
Write-Host "City of Toronto: $($out.Count) highrise sites"
