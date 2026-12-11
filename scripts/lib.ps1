# ------------------------------------------------------------
# Shared settings and helper functions for the data pipeline.
# Dot-source this file at the top of every pipeline script:
#     . "$PSScriptRoot\lib.ps1"
# The pipeline is written in PowerShell (with one small C# helper for
# geometry) because Python was not installed on the development computer.
# ------------------------------------------------------------
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
Add-Type -AssemblyName System.Web.Extensions
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$ProjectFolder = Split-Path -Parent $PSScriptRoot
$RawFolder     = Join-Path $ProjectFolder 'raw_data\v2'
$DataFolder    = Join-Path $ProjectFolder 'data'
$DocFolder     = Join-Path $ProjectFolder 'documentation'
$DownloadLog   = Join-Path $RawFolder 'download_log.csv'
$DownloadDate  = '2026-12-11'

# ---- Study design ----
# Target cities with their Census place GEOID (state FIPS 53 + 5-digit place code).
$StudyCities = [ordered]@{
    'Seattle'     = '5363000'
    'Tacoma'      = '5370000'
    'Kent'        = '5335415'
    'Renton'      = '5357745'
    'Tukwila'     = '5372625'
    'Auburn'      = '5303180'
    'Bellevue'    = '5305210'
    'Federal Way' = '5323515'
    'SeaTac'      = '5362288'
    'Des Moines'  = '5317635'
    'Fife'        = '5323795'
    'Sumner'      = '5368435'
    'Lakewood'    = '5338038'
    'Puyallup'    = '5356695'
    'Everett'     = '5322640'
}
$StudyCounties = [ordered]@{ '033' = 'King'; '053' = 'Pierce'; '061' = 'Snohomish' }

$Json = New-Object System.Web.Script.Serialization.JavaScriptSerializer
$Json.MaxJsonLength = [int]::MaxValue

# ---- Downloading ----
function Write-DownloadLog($file, $url, $note) {
    New-Item -ItemType Directory -Force -Path (Split-Path $DownloadLog) | Out-Null
    [pscustomobject]@{
        file          = $file.Substring($ProjectFolder.Length + 1)
        downloaded_on = $DownloadDate
        bytes         = (Get-Item $file).Length
        sha256        = (Get-FileHash $file -Algorithm SHA256).Hash
        url           = $url
        note          = $note
    } | Export-Csv -Path $DownloadLog -Append -NoTypeInformation
}

# Download one file. Files already on disk are never downloaded again.
function Save-Download($url, $outFile, $note = '') {
    if (Test-Path $outFile) { Write-Host "  already have $(Split-Path $outFile -Leaf)"; return }
    New-Item -ItemType Directory -Force -Path (Split-Path $outFile) | Out-Null
    $attempt = 0
    while ($true) {
        $attempt++
        try {
            Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $outFile -TimeoutSec 600 `
                -UserAgent 'GEOG458-student-project' -Headers @{ Accept = '*/*' }
            if ($outFile -match '\.(geo)?json$') {
                $first = Get-Content -Path $outFile -TotalCount 1
                if ($first -match '^\s*\{\s*"error"') { throw "service error for $url" }
            }
            break
        }
        catch {
            if (Test-Path $outFile) { Remove-Item $outFile }
            if ($attempt -ge 3) { throw }
            Start-Sleep -Seconds (5 * $attempt)
        }
    }
    Write-DownloadLog $outFile $url $note
    Write-Host "  downloaded $(Split-Path $outFile -Leaf) ($('{0:N1}' -f ((Get-Item $outFile).Length / 1MB)) MB)"
}

# Layers name their unique ID field differently (OBJECTID, FID, ...); paging needs it.
function Get-ObjectIdField($layerUrl) {
    $meta = Invoke-RestMethod -Uri "$layerUrl`?f=json" -TimeoutSec 120
    if ($meta.objectIdField) { return $meta.objectIdField }
    return 'OBJECTID'
}

function New-QueryUrl($layerUrl, $parameters) {
    $pairs = foreach ($key in $parameters.Keys) { '{0}={1}' -f $key, [uri]::EscapeDataString([string]$parameters[$key]) }
    return "$layerUrl/query?" + ($pairs -join '&')
}

# Download every feature of an ArcGIS REST layer, one page at a time (pagination).
function Save-ArcGisLayer($layerUrl, $where, $folder, $name) {
    $countUrl = New-QueryUrl $layerUrl ([ordered]@{ where = $where; returnCountOnly = 'true'; f = 'json' })
    $total = $null
    for ($try = 0; $try -lt 3 -and $null -eq $total; $try++) { $total = (Invoke-RestMethod -Uri $countUrl -TimeoutSec 120).count }
    if ($null -eq $total) { throw "No feature count returned for $name" }
    $pageSize = 1000
    $page = 1
    for ($offset = 0; $offset -lt $total; $offset += $pageSize) {
        $url = New-QueryUrl $layerUrl ([ordered]@{
            where = $where; outFields = '*'; outSR = '4326'; orderByFields = (Get-ObjectIdField $layerUrl)
            resultOffset = $offset; resultRecordCount = $pageSize; f = 'geojson'
        })
        Save-Download $url (Join-Path $folder ('{0}_page{1:d2}.geojson' -f $name, $page)) "ArcGIS REST query: $where"
        $page++
    }
    Write-Host "  $name : $total features on the server for this query"
}

# ---- Reading ----
function Read-GeoJsonFeatures($folder, $pattern) {
    $files = Get-ChildItem (Join-Path $RawFolder "$folder\$pattern") -ErrorAction SilentlyContinue | Sort-Object Name
    if (-not $files) { throw "No raw files match $folder\$pattern. Run 01_download_data.ps1 first." }
    foreach ($file in $files) {
        $collection = $Json.DeserializeObject([IO.File]::ReadAllText($file.FullName))
        foreach ($feature in $collection['features']) { $feature }
    }
}

# Read a (possibly gzipped) delimited file as a stream of string arrays.
function Open-TextReader($path) {
    $stream = [IO.File]::OpenRead($path)
    if ($path -like '*.gz') { $stream = New-Object IO.Compression.GZipStream($stream, [IO.Compression.CompressionMode]::Decompress) }
    return New-Object IO.StreamReader($stream)
}

# Write a table (array of objects) as UTF-8 CSV without a byte-order mark.
function Save-Csv($rows, $path) {
    $lines = $rows | ConvertTo-Csv -NoTypeInformation
    [IO.File]::WriteAllLines($path, [string[]]$lines)
}

function Save-JsonFile($object, $path) {
    [IO.File]::WriteAllText($path, $Json.Serialize($object))
}
