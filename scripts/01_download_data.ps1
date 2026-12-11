# ------------------------------------------------------------
# Step 1: Download original data from official sources into raw_data\v2.
# Run from the project folder:  .\scripts\01_download_data.ps1
# Files already present are not downloaded again.
# ------------------------------------------------------------
. "$PSScriptRoot\lib.ps1"
New-Item -ItemType Directory -Force -Path $RawFolder | Out-Null

$cityNames = ($StudyCities.Keys | ForEach-Object { "'$_'" }) -join ','
$tiger = 'https://tigerweb.geo.census.gov/arcgis/rest/services/TIGERweb'

# ---- 1. Census boundaries (TIGERweb REST service) ----
Write-Host 'Census boundaries'
$boundaryFolder = Join-Path $RawFolder 'census_boundaries'
Save-ArcGisLayer "$tiger/Places_CouSub_ConCity_SubMCD/MapServer/4" "STATE='53' AND BASENAME IN ($cityNames)" $boundaryFolder 'tigerweb_places_current'
Save-ArcGisLayer "$tiger/tigerWMS_Census2020/MapServer/26" "STATE='53' AND BASENAME IN ($cityNames)" $boundaryFolder 'tigerweb_places_census2020'
Save-ArcGisLayer "$tiger/State_County/MapServer/1" "STATE='53' AND COUNTY IN ('033','053','061')" $boundaryFolder 'tigerweb_counties'

# ---- 2. Population estimates (city totals, 2020 base to 2025) ----
Write-Host 'Population estimates'
Save-Download 'https://www2.census.gov/programs-surveys/popest/datasets/2020-2025/cities/totals/sub-est2025.csv' `
    (Join-Path $RawFolder 'popest\sub-est2025.csv') 'Vintage 2025 subcounty population estimates, all states'

# ---- 3. American Community Survey 5-year (2020-2024), table-based summary files ----
# The Census API needs a key, so the official downloadable table files are used.
# Each file covers every U.S. geography (15 to 200 MB). The file is streamed and only
# the rows for the study cities, the three counties and Washington State are kept,
# exactly as published (header line + selected rows).
Write-Host 'ACS 5-year tables (streamed; this is the slowest step)'
$acsBase = 'https://www2.census.gov/programs-surveys/acs/summary_file/2024/table-based-SF/data/5YRData'
$acsKeep = @{}
foreach ($geoid in $StudyCities.Values) { $acsKeep["1600000US$geoid"] = $true }
foreach ($county in $StudyCounties.Keys) { $acsKeep["0500000US53$county"] = $true }
$acsKeep['0400000US53'] = $true

function Save-AcsTable($table) {
    $outFile = Join-Path $RawFolder "acs5_2024\acsdt5y2024-$table`_selected_geographies.dat"
    if (Test-Path $outFile) { Write-Host "  already have $table"; return }
    New-Item -ItemType Directory -Force -Path (Split-Path $outFile) | Out-Null
    $url = "$acsBase/acsdt5y2024-$table.dat"
    $request = [Net.HttpWebRequest]::Create($url)
    $request.UserAgent = 'GEOG458-student-project'
    $request.Timeout = 600000; $request.ReadWriteTimeout = 600000
    $response = $request.GetResponse()
    $reader = New-Object IO.StreamReader($response.GetResponseStream())
    $kept = New-Object System.Collections.ArrayList
    [void]$kept.Add($reader.ReadLine())
    $scanned = 0
    while ($null -ne ($line = $reader.ReadLine())) {
        $scanned++
        $bar = $line.IndexOf('|')
        if ($bar -gt 0 -and $acsKeep.ContainsKey($line.Substring(0, $bar))) { [void]$kept.Add($line) }
    }
    $reader.Close(); $response.Close()
    if ($kept.Count -lt 10) { throw "ACS $table : only $($kept.Count) rows kept; expected about 19" }
    [IO.File]::WriteAllLines($outFile, [string[]]$kept)
    Write-DownloadLog $outFile $url "Streamed full file ($scanned rows, $($response.ContentLength) bytes); kept $($kept.Count - 1) selected geographies"
    Write-Host "  $table : scanned $scanned rows, kept $($kept.Count - 1)"
}
foreach ($table in 'b01003', 'b11001', 'b19013', 'b01001', 'b23025', 'b08013', 'b08301') { Save-AcsTable $table }
Save-Download 'https://www2.census.gov/programs-surveys/acs/summary_file/2024/table-based-SF/documentation/ACS20245YR_Table_Shells.txt' `
    (Join-Path $RawFolder 'acs5_2024\ACS20245YR_Table_Shells.txt') 'Variable labels for all ACS 2020-2024 5-year tables'

# ---- 4. 2022 Economic Census, place-level bulk files ----
Write-Host 'Economic Census 2022'
$ecBase = 'https://www2.census.gov/programs-surveys/economic-census/data/2022'
foreach ($sector in @(@('31', 'EC2231BASIC'), @('42', 'EC2242BASIC'), @('44', 'EC2244BASIC'), @('48', 'EC2248BASIC'))) {
    Save-Download "$ecBase/sector$($sector[0])/$($sector[1]).zip" (Join-Path $RawFolder "economic_census_2022\$($sector[1]).zip") 'Sector bulk file with all geographies'
}

# ---- 5. LEHD LODES 8: workplace area characteristics (WAC) and geographic crosswalk ----
Write-Host 'LEHD LODES (Washington)'
$lodes = 'https://lehd.ces.census.gov/data/lodes/LODES8/wa'
Save-Download "$lodes/wa_xwalk.csv.gz" (Join-Path $RawFolder 'lodes\wa_xwalk.csv.gz') 'Block-to-place crosswalk'
foreach ($year in 2014, 2019, 2024) {
    Save-Download "$lodes/wac/wa_wac_S000_JT00_$year.csv.gz" (Join-Path $RawFolder "lodes\wa_wac_S000_JT00_$year.csv.gz") 'All jobs, by workplace census block'
}
Save-Download 'https://lehd.ces.census.gov/data/lodes/LODES8/LODESTechDoc8.0.pdf' (Join-Path $RawFolder 'lodes\LODESTechDoc8.0.pdf') 'Technical documentation (field definitions)'

# ---- 6. WSDOT Freight System Data (ArcGIS REST service) ----
Write-Host 'WSDOT freight data'
$wsdot = 'https://data.wsdot.wa.gov/arcgis/rest/services/Shared/FreightSystemData/FeatureServer'
$wsdotFolder = Join-Path $RawFolder 'wsdot'
$countyFilter = "CountyName IN ('King','Pierce','Snohomish')"
Save-ArcGisLayer "$wsdot/0" $countyFilter $wsdotFolder 'fgts_truck_corridors'
# 34 statewide truck segments have no county name; they are kept and tested by location later.
Save-ArcGisLayer "$wsdot/0" 'CountyName IS NULL' $wsdotFolder 'fgts_truck_corridors_no_county'
Save-ArcGisLayer "$wsdot/1" '1=1' $wsdotFolder 'fgts_rail_corridors'
Save-ArcGisLayer "$wsdot/3" '1=1' $wsdotFolder 'freight_intermodal_facilities'
Save-ArcGisLayer "$wsdot/4" $countyFilter $wsdotFolder 'truck_freight_economic_corridors'

# ---- 7. Puget Sound Regional Council: Manufacturing/Industrial Centers ----
Write-Host 'PSRC'
Save-ArcGisLayer 'https://services6.arcgis.com/GWxg6t7KXELn1thE/arcgis/rest/services/Manufacturing_Industrial_Centers/FeatureServer/0' `
    '1=1' (Join-Path $RawFolder 'psrc') 'manufacturing_industrial_centers'

# ---- 8. BLS Quarterly Census of Employment and Wages (county level) ----
# QCEW is produced by the BLS with Washington Employment Security Department data.
Write-Host 'QCEW (county level)'
foreach ($county in $StudyCounties.Keys) {
    Save-Download "https://data.bls.gov/cew/data/api/2024/a/area/53$county.csv" (Join-Path $RawFolder "qcew\qcew_2024_annual_53$county.csv") 'County, annual averages, all industries'
}

# ---- 9. Northwest Seaport Alliance historical cargo statistics ----
Write-Host 'Northwest Seaport Alliance'
Save-Download 'https://s3.us-west-2.amazonaws.com/nwseaportalliance.com.if-us-west-2-or/s3fs-public/2026-07/NWSA%20Historical%20Cargo%20Stats.xlsx' `
    (Join-Path $RawFolder 'nwsa\NWSA_Historical_Cargo_Stats.xlsx') 'Linked from https://www.nwseaportalliance.com/about-us/cargo-statistics'

# ---- 10. Official city zoning layers (one service per city; no regional zoning layer exists) ----
# Cities not listed here (Bellevue, Federal Way, Des Moines, Fife) have no official
# zoning polygon service that could be found, so their zoning indicators stay unavailable.
Write-Host 'City zoning layers'
$zoningSources = [ordered]@{
    'Seattle'  = 'https://services.arcgis.com/ZOyb2t4B0UYuYNYH/arcgis/rest/services/Current_Land_Use_Zoning_Category_new/FeatureServer/0'
    'Tacoma'   = 'https://services3.arcgis.com/SCwJH1pD8WSn5T5y/arcgis/rest/services/Zoning_Districts/FeatureServer/0'
    'Kent'     = 'https://services3.arcgis.com/AME2ELqJ7UG0JjrU/arcgis/rest/services/PUB_PLAN_ZoningDistricts/FeatureServer/0'
    'Renton'   = 'https://services1.arcgis.com/slSNGMtvwLJi21om/arcgis/rest/services/Zoning_Renton_Oct_2023/FeatureServer/1'
    'Tukwila'  = 'https://services7.arcgis.com/ttErFEyWkCDr9b67/arcgis/rest/services/Tukwila_Zoning/FeatureServer/0'
    'Auburn'   = 'https://gis.auburnwa.gov/mapping/rest/services/Public/Public/MapServer/6'   # City of Auburn, WA (an earlier candidate service was Auburn, Maine and was discarded)
    'SeaTac'   = 'https://services3.arcgis.com/DLryYCwhA8W7Jq7Q/ArcGIS/rest/services/Zoning/FeatureServer/0'
    'Sumner'   = 'https://services5.arcgis.com/i22ctDcYlAxooCJX/arcgis/rest/services/Zoning_Sumner/FeatureServer/0'
    # Lakewood: the only matching public services found covered other states (Ohio, Colorado, New Jersey, California), so no zoning layer is downloaded for Lakewood, WA.
    'Puyallup' = 'https://services8.arcgis.com/5K6vnOH0GkPyJs6A/arcgis/rest/services/Zoning1/FeatureServer/0'
    'Everett'  = 'https://services6.arcgis.com/z6WYi9VRHfgwgtyW/arcgis/rest/services/Everett_Zoning/FeatureServer/0'
}
foreach ($city in $zoningSources.Keys) {
    Write-Host "  $city"
    $page = 1
    $count = $null
    for ($try = 0; $try -lt 3 -and $null -eq $count; $try++) {
        $count = (Invoke-RestMethod -Uri (New-QueryUrl $zoningSources[$city] ([ordered]@{ where = '1=1'; returnCountOnly = 'true'; f = 'json' })) -TimeoutSec 120).count
    }
    $pageSize = 500
    for ($offset = 0; $offset -lt $count; $offset += $pageSize) {
        $url = New-QueryUrl $zoningSources[$city] ([ordered]@{
            where = '1=1'; outFields = '*'; outSR = '4326'; orderByFields = (Get-ObjectIdField $zoningSources[$city])
            resultOffset = $offset; resultRecordCount = $pageSize; f = 'geojson'
        })
        Save-Download $url (Join-Path $RawFolder ('zoning\{0}_page{1:d2}.geojson' -f $city.Replace(' ', ''), $page)) "City zoning polygons (all features), service: $($zoningSources[$city])"
        $page++
    }
}

Write-Host 'Done. Log: raw_data\v2\download_log.csv'
