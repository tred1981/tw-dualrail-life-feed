# Reads every running TRA train once from TDX and writes a small public file for the app.
# The keys come only from the environment (GitHub encrypted secrets). They are never printed or saved.
param(
    [Parameter(Mandatory)][string]$OutDir,
    [string]$Api = 'https://tdx.transportdata.tw/api/basic/v3/Rail/TRA/TrainLiveBoard?$format=JSON',
    [string]$TokenUrl = 'https://tdx.transportdata.tw/auth/realms/TDXConnect/protocol/openid-connect/token',
    [int]$MonthlyLimit = 2800,
    # Two timers start this script. A second start shortly after the first does not read TDX again.
    [int]$MinimumMinutes = 10
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$zone = [TimeSpan]::FromHours(8)
$now = [DateTimeOffset]::UtcNow.ToOffset($zone)
$live = Join-Path $OutDir 'live'
New-Item -ItemType Directory -Force $live | Out-Null
$utf8 = [Text.UTF8Encoding]::new($false)

function Save-Json($name, $value) {
    $path = Join-Path $live $name
    [IO.File]::WriteAllText("$path.new", ($value | ConvertTo-Json -Depth 5 -Compress), $utf8)
    Move-Item -Force "$path.new" $path
}
function Read-Time($text) {
    if (!$text) { return $null }
    $value = [DateTimeOffset]::MinValue
    # A time without an offset is Taiwan time.
    if ("$text" -notmatch '(Z|[+-]\d\d:?\d\d)$') { $text = "$text+08:00" }
    if ([DateTimeOffset]::TryParse("$text", [Globalization.CultureInfo]::InvariantCulture, 'None', [ref]$value)) { $value.ToOffset($zone) }
}

$last = Join-Path $live 'tra.json'
if (Test-Path $last) {
    $written = [regex]::Match((Get-Content $last -Raw), '"generatedAt":"([^"]+)"').Groups[1].Value
    $at = Read-Time $written
    if ($at -and $at -le $now -and $at -gt $now.AddMinutes(-$MinimumMinutes)) { Write-Host "Read at $written. Nothing was requested."; exit 0 }
}

# Stop before the free monthly amount is used up.
$month = $now.ToString('yyyy-MM')
$usagePath = Join-Path $live 'usage.json'
$calls = 0
if (Test-Path $usagePath) {
    $usage = Get-Content $usagePath -Raw | ConvertFrom-Json
    if ($usage.month -eq $month) { $calls = [int]$usage.calls }
}

$keys = foreach ($n in '', '_2', '_3') {
    $id = [Environment]::GetEnvironmentVariable("TDX_CLIENT_ID$n"); $secret = [Environment]::GetEnvironmentVariable("TDX_CLIENT_SECRET$n")
    if ($id -and $secret) { [pscustomobject]@{ id = $id; secret = $secret } }
}
if (!$keys) { throw 'No TDX key. Add TDX_CLIENT_ID and TDX_CLIENT_SECRET to the repository secrets.' }

$text = $null
$number = 0
foreach ($key in $keys) {
    $number++
    if ($calls -ge $MonthlyLimit) { Write-Host "Monthly limit reached ($calls). Nothing was requested."; exit 0 }
    try {
        $token = (Invoke-RestMethod $TokenUrl -Method Post -TimeoutSec 20 -Body @{
            grant_type = 'client_credentials'; client_id = $key.id; client_secret = $key.secret }).access_token
        if (!$token) { throw 'no token' }
        $calls++
        Save-Json 'usage.json' ([ordered]@{ month = $month; calls = $calls })
        $body = (Invoke-WebRequest $Api -TimeoutSec 30 -Headers @{ Authorization = "Bearer $token"; Accept = 'application/json' }).Content
        $text = if ($body -is [byte[]]) { [Text.Encoding]::UTF8.GetString($body) } else { [string]$body }
        break
    } catch {
        # Only the status is written. A full error could repeat the request.
        $status = try { [int]$_.Exception.Response.StatusCode } catch { 0 }
        Write-Host "Key $number failed, status $status"
    }
}
if (!$text) { Write-Error 'TDX could not be read. The previous file was kept.'; exit 1 }

# Dates stay text, so a missing offset can be told apart.
$json = [Text.Json.JsonDocument]::Parse([string]$text, [Text.Json.JsonDocumentOptions]::new()).RootElement
function Field($row, $name) {
    $value = [Text.Json.JsonElement]::new()
    if ($row.TryGetProperty($name, [ref]$value) -and $value.ValueKind -ne 'Null') { $value.ToString() }
}
$list = [Text.Json.JsonElement]::new()
if (!$json.TryGetProperty('TrainLiveBoards', [ref]$list) -or $list.ValueKind -ne 'Array') { Write-Error 'Unexpected TDX format. The previous file was kept.'; exit 1 }
$source = Read-Time (Field $json 'SrcUpdateTime')
if (!$source) { $source = Read-Time (Field $json 'UpdateTime') }
$trains = @{}
foreach ($row in $list.EnumerateArray()) {
    $no = "$(Field $row 'TrainNo')".Trim().ToUpperInvariant()
    $delay = 0
    if ($no -notmatch '^[A-Z0-9]{1,12}$' -or ![int]::TryParse("$(Field $row 'DelayTime')", [ref]$delay) -or $delay -lt 0 -or $delay -gt 1440) { continue }
    $at = Read-Time (Field $row 'UpdateTime')
    if (!$at) { $at = $source }
    if (!$at -or $at -lt $now.AddHours(-1) -or $at -gt $now.AddMinutes(5)) { continue }
    if ($trains[$no] -and $trains[$no].time -ge $at) { continue }
    $state = 0; [void][int]::TryParse("$(Field $row 'TrainStationStatus')", [ref]$state)
    $trains[$no] = @{ time = $at; row = [ordered]@{ no = $no; delay = $delay; station = "$(Field $row 'StationID')"; state = $state
        at = $at.ToString('yyyy-MM-ddTHH:mm:sszzz') } }
}
Save-Json 'tra.json' ([ordered]@{
    version = 1
    generatedAt = $now.ToString('yyyy-MM-ddTHH:mm:sszzz')
    sourceUpdatedAt = if ($source) { $source.ToString('yyyy-MM-ddTHH:mm:sszzz') } else { $null }
    source = '交通部運輸資料流通服務平臺（TDX）、國營臺灣鐵路股份有限公司'
    trains = @($trains.Keys | Sort-Object | ForEach-Object { $trains[$_].row })
})
Write-Host "Trains: $($trains.Count). Calls this month: $calls."
