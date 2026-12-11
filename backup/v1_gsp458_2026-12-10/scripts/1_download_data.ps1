# ------------------------------------------------------------
# Step 1: Download the original data from official sources.
# Run from the project folder:  .\scripts\1_download_data.ps1
# Files that already exist in raw_data are not downloaded again.
# ------------------------------------------------------------
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$projectFolder = Split-Path -Parent $PSScriptRoot
$censusFolder  = Join-Path $projectFolder 'raw_data\census'
$wsdotFolder   = Join-Path $projectFolder 'raw_data\wsdot'
New-Item -ItemType Directory -Force -Path $censusFolder, $wsdotFolder | Out-Null

$logFile = Join-Path $projectFolder 'raw_data\download_log.csv'

function Save-Download($url, $outFile) {
    if (Test-Path $outFile) { Write-Host "Already downloaded: $outFile"; return }
    Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $outFile -TimeoutSec 300
    # ArcGIS servers can return an error message with HTTP status 200
    if ($outFile -match '\.(geo)?json$') {
        $start = Get-Content -Path $outFile -TotalCount 1
        if ($start -match '^\s*\{\s*"error"') { Remove-Item $outFile; throw "Service error for $url" }
    }
    [pscustomobject]@{
        file          = $outFile.Substring($projectFolder.Length + 1)
        downloaded_on = (Get-Date -Format 'yyyy-MM-dd')
        bytes         = (Get-Item $outFile).Length
        sha256        = (Get-FileHash $outFile -Algorithm SHA256).Hash
        url           = $url
    } | Export-Csv -Path $logFile -Append -NoTypeInformation
    Write-Host "Downloaded: $outFile"
}

function New-QueryUrl($layerUrl, $parameters) {
    $pairs = foreach ($key in $parameters.Keys) {
        '{0}={1}' -f $key, [uri]::EscapeDataString([string]$parameters[$key])
    }
    return "$layerUrl/query?" + ($pairs -join '&')
}

# Download every feature of an ArcGIS layer, one page at a time.
function Save-ArcGisLayer($layerUrl, $where, $folder, $name) {
    $countUrl = New-QueryUrl $layerUrl ([ordered]@{ where = $where; returnCountOnly = 'true'; f = 'json' })
    $total = (Invoke-RestMethod -Uri $countUrl -TimeoutSec 120).count
    if (-not $total) { throw "No feature count returned for $name (service error). Run the script again." }
    $pageSize = 1000
    $pageNumber = 1
    for ($offset = 0; $offset -lt $total; $offset += $pageSize) {
        $url = New-QueryUrl $layerUrl ([ordered]@{
            where = $where; outFields = '*'; outSR = '4326'; orderByFields = 'OBJECTID'
            resultOffset = $offset; resultRecordCount = $pageSize; f = 'geojson'
        })
        Save-Download $url (Join-Path $folder ('{0}_page{1:d2}.geojson' -f $name, $pageNumber))
        $pageNumber++
    }
    Write-Host "$name : server reports $total features"
}

# ---- U.S. Census Bureau: boundaries (TIGERweb REST service) ----
$tiger = 'https://tigerweb.geo.census.gov/arcgis/rest/services/TIGERweb'
$cityFilter = "STATE='53' AND BASENAME IN ('Seattle','Tacoma','Kent','Renton','Tukwila')"

# Current city limits (January 1, 2026 vintage)
Save-ArcGisLayer "$tiger/Places_CouSub_ConCity_SubMCD/MapServer/4" $cityFilter $censusFolder 'tigerweb_places_current'
# 2020 Census places, which carry the official 2020 population count (POP100)
Save-ArcGisLayer "$tiger/tigerWMS_Census2020/MapServer/26" $cityFilter $censusFolder 'tigerweb_places_census2020'
# King and Pierce county outlines (study area)
Save-ArcGisLayer "$tiger/State_County/MapServer/1" "STATE='53' AND COUNTY IN ('033','053')" $censusFolder 'tigerweb_counties'

# ---- U.S. Census Bureau: 2022 Economic Census bulk files ----
$econ = 'https://www2.census.gov/programs-surveys/economic-census/data/2022'
Save-Download "$econ/sector44/EC2244BASIC.zip" (Join-Path $censusFolder 'EC2244BASIC.zip')   # retail trade
Save-Download "$econ/sector48/EC2248BASIC.zip" (Join-Path $censusFolder 'EC2248BASIC.zip')   # transportation and warehousing

# ---- WSDOT: Freight System Data (ArcGIS REST service) ----
$wsdot = 'https://data.wsdot.wa.gov/arcgis/rest/services/Shared/FreightSystemData/FeatureServer'
$countyFilter = "CountyName IN ('King','Pierce')"

Save-ArcGisLayer "$wsdot/0" $countyFilter $wsdotFolder 'fgts_truck_corridors'
Save-ArcGisLayer "$wsdot/4" $countyFilter $wsdotFolder 'truck_freight_economic_corridors'
# Facilities are downloaded statewide and filtered by location in step 2,
# because at least one record has the wrong CountyName in the source.
Save-ArcGisLayer "$wsdot/3" '1=1' $wsdotFolder 'freight_intermodal_facilities'
