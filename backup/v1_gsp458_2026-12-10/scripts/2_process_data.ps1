# ------------------------------------------------------------
# Step 2: Turn the original downloads (raw_data) into the files
# the web map reads (data). No values are estimated or filled in.
# Run from the project folder:  .\scripts\2_process_data.ps1
# ------------------------------------------------------------
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Web.Extensions
Add-Type -AssemblyName System.IO.Compression.FileSystem

$projectFolder = Split-Path -Parent $PSScriptRoot
$rawFolder     = Join-Path $projectFolder 'raw_data'
$dataFolder    = Join-Path $projectFolder 'data'
New-Item -ItemType Directory -Force -Path $dataFolder | Out-Null

$json = New-Object System.Web.Script.Serialization.JavaScriptSerializer
$json.MaxJsonLength = [int]::MaxValue

# ---- Helper functions ----

# Read all pages of one downloaded layer.
function Read-Features($pattern) {
    $files = Get-ChildItem (Join-Path $rawFolder $pattern) | Sort-Object Name
    if (-not $files) { throw "No raw files match $pattern. Run 1_download_data.ps1 first." }
    foreach ($file in $files) {
        $collection = $json.DeserializeObject([IO.File]::ReadAllText($file.FullName))
        foreach ($feature in $collection['features']) { $feature }
    }
}

# Round coordinates (5 decimals is about 1 metre) to keep files small.
function Round-Coordinates($coordinates, $digits) {
    if ($coordinates[0] -is [System.Array]) {
        $result = New-Object System.Collections.ArrayList
        foreach ($part in $coordinates) { [void]$result.Add((Round-Coordinates $part $digits)) }
        return ,$result.ToArray()
    }
    return ,@([math]::Round([double]$coordinates[0], $digits), [math]::Round([double]$coordinates[1], $digits))
}

function New-Feature($geometry, $properties, $digits) {
    [ordered]@{
        type       = 'Feature'
        properties = $properties
        geometry   = [ordered]@{
            type        = $geometry['type']
            coordinates = (Round-Coordinates $geometry['coordinates'] $digits)
        }
    }
}

# Longitude/latitude (WGS 84) is the default GeoJSON coordinate system (EPSG:4326).
function Save-GeoJson($features, $fileName) {
    if ($features.Count -eq 0) { throw "$fileName would be empty." }
    $collection = [ordered]@{ type = 'FeatureCollection'; features = $features.ToArray() }
    [IO.File]::WriteAllText((Join-Path $dataFolder $fileName), $json.Serialize($collection))
    Write-Host ("{0}: {1} features" -f $fileName, $features.Count)
}

# Ray-casting test: is a point inside a Polygon / MultiPolygon?
function Test-PointInArea($x, $y, $geometry) {
    $polygons = New-Object System.Collections.ArrayList
    if ($geometry['type'] -eq 'Polygon') { [void]$polygons.Add($geometry['coordinates']) }
    else { foreach ($part in $geometry['coordinates']) { [void]$polygons.Add($part) } }
    $inside = $false
    foreach ($polygon in $polygons) {
        foreach ($ring in $polygon) {
            $j = $ring.Count - 1
            for ($i = 0; $i -lt $ring.Count; $i++) {
                $xi = [double]$ring[$i][0]; $yi = [double]$ring[$i][1]
                $xj = [double]$ring[$j][0]; $yj = [double]$ring[$j][1]
                if ((($yi -gt $y) -ne ($yj -gt $y)) -and
                    ($x -lt ($xj - $xi) * ($y - $yi) / ($yj - $yi) + $xi)) { $inside = -not $inside }
                $j = $i
            }
        }
    }
    return $inside
}

# ---- 1. City boundaries ----
$cityFeatures = New-Object System.Collections.ArrayList
foreach ($feature in (Read-Features 'census\tigerweb_places_current_page*.geojson')) {
    $p = $feature['properties']
    [void]$cityFeatures.Add((New-Feature $feature['geometry'] ([ordered]@{
        city      = $p['BASENAME']
        geoid     = $p['GEOID']
        name      = $p['NAME']
        land_sqmi = [math]::Round([double]$p['AREALAND'] / 2589988.110336, 2)
    }) 6))
}
Save-GeoJson $cityFeatures 'cities.geojson'

# ---- 2. FGTS truck corridors ----
$freight = New-Object System.Collections.ArrayList
foreach ($feature in (Read-Features 'wsdot\fgts_truck_corridors_page*.geojson')) {
    if (-not $feature['geometry']) { continue }
    $p = $feature['properties']
    [void]$freight.Add((New-Feature $feature['geometry'] ([ordered]@{
        road_name     = $p['RoadName']
        road_number   = $p['RoadNumber']
        route_id      = $p['RouteIdentifier']
        description   = $p['Description']
        county        = $p['CountyName']
        ownership     = $p['Ownership']
        fgts_class    = $p['FGTSClass']
        truck_tonnage = $p['TruckTonnage']
        truck_aadt    = $p['TruckAADT']
        truck_percent = if ($null -ne $p['TruckPercentage']) { [math]::Round([double]$p['TruckPercentage'], 1) } else { $null }
        data_year     = $p['TruckVolumeDataYear']
    }) 5))
}
Save-GeoJson $freight 'freight.geojson'

# ---- 3. Truck Freight Economic Corridors ----
$corridors = New-Object System.Collections.ArrayList
foreach ($feature in (Read-Features 'wsdot\truck_freight_economic_corridors_page*.geojson')) {
    if (-not $feature['geometry']) { continue }
    $p = $feature['properties']
    [void]$corridors.Add((New-Feature $feature['geometry'] ([ordered]@{
        road_name      = $p['RoadName']
        road_number    = $p['RoadNumber']
        county         = $p['CountyName']
        city           = $p['CityName']
        corridor_type  = $p['EconomicCorridorType']
        fgts_class     = $p['FGTSClass']
        description    = $p['Description']
        start_location = $p['StartLocation']
        end_location   = $p['EndLocation']
    }) 5))
}
Save-GeoJson $corridors 'economic_corridors.geojson'

# ---- 4. Freight intermodal facilities inside King or Pierce County ----
$counties = @(Read-Features 'census\tigerweb_counties_page*.geojson')
$facilities = New-Object System.Collections.ArrayList
foreach ($feature in (Read-Features 'wsdot\freight_intermodal_facilities_page*.geojson')) {
    $x = [double]$feature['geometry']['coordinates'][0]
    $y = [double]$feature['geometry']['coordinates'][1]
    $county = $counties | Where-Object { Test-PointInArea $x $y $_['geometry'] } | Select-Object -First 1
    if (-not $county) { continue }
    $p = $feature['properties']
    [void]$facilities.Add((New-Feature $feature['geometry'] ([ordered]@{
        name          = $p['FacilityName']
        facility_type = $p['FacilityType']
        owner         = $p['Owner']
        address       = $p['FacilityAddress']
        city          = $p['CityName']
        county        = $p['CountyName']
    }) 6))
}
Save-GeoJson $facilities 'facilities.geojson'

# ---- 5. Economic data table ----

# Official 2020 Census population (POP100), keyed by place GEOID
$population = @{}
foreach ($feature in (Read-Features 'census\tigerweb_places_census2020_page*.geojson')) {
    $population[$feature['properties']['GEOID']] = [int]$feature['properties']['POP100']
}

# Read one sector total for our cities from a 2022 Economic Census zip file.
function Read-EconomicCensus($zipName, $naicsCode, $placeCodes) {
    $zip = [IO.Compression.ZipFile]::OpenRead((Join-Path $rawFolder "census\$zipName"))
    try {
        $entry = $zip.Entries | Where-Object { $_.Name -like '*.dat' }
        $reader = New-Object IO.StreamReader($entry.Open())
        $header = $reader.ReadLine().TrimStart('#').Split('|')
        $column = @{}
        for ($i = 0; $i -lt $header.Count; $i++) { $column[$header[$i]] = $i }
        $rows = @{}
        while ($null -ne ($line = $reader.ReadLine())) {
            if (-not $line.Contains("|$naicsCode|")) { continue }
            $v = $line.Split('|')
            # E600000US53... = Washington "economic place" records
            if ($v[$column['NAICS2022']] -ne $naicsCode -or -not $v[$column['GEO_ID']].StartsWith('E600000US53')) { continue }
            $place = $v[$column['PLACE']]
            if ($placeCodes -notcontains $place) { continue }
            if ($rows.ContainsKey($place)) { throw "More than one $naicsCode record for place $place" }
            $rows[$place] = [pscustomobject]@{
                establishments = $v[$column['ESTAB']]
                receipts       = $v[$column['RCPTOT']]
                flag           = $v[$column['RCPTOT_F']]
            }
        }
        $reader.Close()
        return $rows
    }
    finally { $zip.Dispose() }
}

$placeCodes = $cityFeatures | ForEach-Object { $_.properties.geoid.Substring(2) }
$transport = Read-EconomicCensus 'EC2248BASIC.zip' '48-49' $placeCodes
$retail    = Read-EconomicCensus 'EC2244BASIC.zip' '44-45' $placeCodes

$order = 'Seattle', 'Tacoma', 'Kent', 'Renton', 'Tukwila'
$table = foreach ($name in $order) {
    $city = ($cityFeatures | Where-Object { $_.properties.city -eq $name }).properties
    $code = $city.geoid.Substring(2)
    if (-not $transport[$code] -or -not $retail[$code]) { throw "Missing economic record for $name" }
    [pscustomobject]@{
        city                            = $name
        geoid                           = $city.geoid
        population_2020                 = $population[$city.geoid]
        transport_revenue_2022_thousand = $transport[$code].receipts
        retail_sales_2022_thousand      = $retail[$code].receipts
        transport_establishments_2022   = $transport[$code].establishments
        retail_establishments_2022      = $retail[$code].establishments
        transport_revenue_flag          = $transport[$code].flag
        retail_sales_flag               = $retail[$code].flag
    }
}
$csvLines = $table | ConvertTo-Csv -NoTypeInformation
[IO.File]::WriteAllLines((Join-Path $dataFolder 'economic_data.csv'), [string[]]$csvLines)
$table | Format-Table -AutoSize | Out-String | Write-Host
