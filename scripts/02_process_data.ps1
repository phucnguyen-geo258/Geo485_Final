# ------------------------------------------------------------
# Step 2: Clean, join and analyse the raw data, and write the files the web
# app reads into data\.  Run from the project folder:
#     .\scripts\02_process_data.ps1
#
# Rules followed throughout:
#  * Original downloads in raw_data\v2 are never changed.
#  * Missing, withheld or unpublished values stay EMPTY (never replaced by zero).
#  * Lengths and areas are measured in a projected CRS (UTM zone 10N, meters);
#    web map geometry is written back out in EPSG:4326 (longitude/latitude).
#  * City tables are keyed by the Census place GEOID (state FIPS + place code).
# ------------------------------------------------------------
. "$PSScriptRoot\lib.ps1"
if (-not ('GeoTools' -as [type])) { Add-Type -TypeDefinition ([IO.File]::ReadAllText("$PSScriptRoot\GeoTools.cs")) }
Add-Type -AssemblyName Microsoft.VisualBasic
New-Item -ItemType Directory -Force -Path $DataFolder, $DocFolder | Out-Null

$M_PER_MILE  = 1609.344
$M2_PER_SQMI = 2589988.110336
$M2_PER_ACRE = 4046.8564224
$Notes       = New-Object System.Collections.ArrayList      # processing messages for the summary
$Coverage    = New-Object System.Collections.ArrayList      # one row per city x indicator
$Rows        = [ordered]@{}                                 # geoid -> ordered table of indicators
$Summary     = [ordered]@{ processed_on = (Get-Date -Format 'yyyy-MM-dd'); raw_download_date = $DownloadDate }

function Round-Value($value, $digits = 2) {
    if ($null -eq $value) { return $null }
    return [math]::Round([double]$value, $digits)
}

# Store one indicator value for one city. A $null value is recorded as missing, with the reason.
function Set-Indicator($geoid, $id, $value, $status = 'not_available', $note = '') {
    $Rows[$geoid][$id] = $value
    $state = if ($null -eq $value) { $status } else { 'ok' }
    [void]$Coverage.Add([pscustomobject]@{ geoid = $geoid; city = $Rows[$geoid]['city']; indicator_id = $id; status = $state; note = $(if ($null -eq $value) { $note } else { '' }) })
}

function Write-Note($text) { [void]$Notes.Add($text); Write-Host "  note: $text" }

# ============================================================
# A. City boundaries (U.S. Census Bureau, TIGERweb)
# ============================================================
Write-Host 'A. City boundaries'
$cityFeatures = @(Read-GeoJsonFeatures 'census_boundaries' 'tigerweb_places_current_page*.geojson')
$CityPoly = @{}
$CityCentroid = @{}
foreach ($name in $StudyCities.Keys) {
    $geoid = $StudyCities[$name]
    $feature = @($cityFeatures | Where-Object { $_['properties']['GEOID'] -eq $geoid })
    if ($feature.Count -ne 1 -or $feature[0]['properties']['BASENAME'] -ne $name) { throw "City name and GEOID do not match for $name ($geoid)" }
    $props = $feature[0]['properties']
    $geometry = $feature[0]['geometry']
    $poly = [GeoTools]::ParsePolygon($geometry['type'], $geometry['coordinates'])
    $CityPoly[$geoid] = $poly
    $CityCentroid[$geoid] = [GeoTools]::Centroid($poly)
    $Rows[$geoid] = [ordered]@{ geoid = $geoid; city = $name; name = $props['NAME'] }
}
$cityGeometry = @{}
foreach ($feature in $cityFeatures) { $cityGeometry[$feature['properties']['GEOID']] = $feature }

$countyFeatures = @(Read-GeoJsonFeatures 'census_boundaries' 'tigerweb_counties_page*.geojson')
$CountyPoly = @{}
foreach ($feature in $countyFeatures) {
    $g = $feature['geometry']
    $CountyPoly[$feature['properties']['COUNTY']] = [GeoTools]::ParsePolygon($g['type'], $g['coordinates'])
}
if ($CountyPoly.Count -ne 3) { throw 'Expected 3 county polygons' }

# ============================================================
# B. Land area, counties and primary county of each city
# ============================================================
Write-Host 'B. Areas and counties'
# Which counties does each city touch? (blocks in the LODES crosswalk, then area shares)
$blockInfo = @{}                    # 2020 census block -> "placeGEOID|countyFIPS3" (only blocks in the 3 study counties)
$placeCounties = @{}
$parser = New-Object Microsoft.VisualBasic.FileIO.TextFieldParser((New-Object IO.Compression.GZipStream([IO.File]::OpenRead("$RawFolder\lodes\wa_xwalk.csv.gz"), [IO.Compression.CompressionMode]::Decompress)))
$parser.TextFieldType = 'Delimited'; $parser.SetDelimiters(','); $parser.HasFieldsEnclosedInQuotes = $true
$h = $parser.ReadFields(); $ix = @{}; for ($i = 0; $i -lt $h.Count; $i++) { $ix[$h[$i]] = $i }
while (-not $parser.EndOfData) {
    $f = $parser.ReadFields()
    $county = $f[$ix['cty']].Substring(2)
    if (-not $StudyCounties.Contains($county)) { continue }
    $place = $f[$ix['stplc']]
    $blockInfo[$f[$ix['tabblk2020']]] = "$place|$county"
    if ($StudyCities.Values -contains $place) {
        if (-not $placeCounties.ContainsKey($place)) { $placeCounties[$place] = @{} }
        $placeCounties[$place][$county] = 1 + [int]$placeCounties[$place][$county]
    }
}
$parser.Close()
Write-Host "  crosswalk blocks in study counties: $($blockInfo.Count)"

foreach ($geoid in @($Rows.Keys)) {
    $props = $cityGeometry[$geoid]['properties']
    $landSqMi  = [double]$props['AREALAND'] / $M2_PER_SQMI
    $totalSqMi = [GeoTools]::AreaM2($CityPoly[$geoid]) / $M2_PER_SQMI
    $countyShare = [ordered]@{}
    if ($placeCounties[$geoid].Count -gt 1) {
        foreach ($county in $placeCounties[$geoid].Keys) {
            $countyShare[$county] = [GeoTools]::IntersectAreaM2($CityPoly[$geoid], $CountyPoly[$county], 40) / $M2_PER_SQMI / $totalSqMi
        }
        Write-Note ("{0} crosses counties: {1}" -f $Rows[$geoid]['city'], (($countyShare.Keys | ForEach-Object { '{0} {1:P0}' -f $StudyCounties[$_], $countyShare[$_] }) -join ', '))
    }
    else { $countyShare[@($placeCounties[$geoid].Keys)[0]] = 1.0 }
    $primary = ($countyShare.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 1).Key
    $Rows[$geoid]['counties'] = (($countyShare.Keys | Sort-Object | ForEach-Object { $StudyCounties[$_] }) -join ';')
    $Rows[$geoid]['primary_county_fips'] = "53$primary"
    $Rows[$geoid]['primary_county'] = $StudyCounties[$primary]
    $Rows[$geoid]['primary_county_area_share'] = Round-Value $countyShare[$primary] 3
    $Rows[$geoid]['centroid_lon'] = Round-Value $CityCentroid[$geoid][0] 5
    $Rows[$geoid]['centroid_lat'] = Round-Value $CityCentroid[$geoid][1] 5
    Set-Indicator $geoid 'land_sqmi' (Round-Value $landSqMi 2)
    Set-Indicator $geoid 'city_area_sqmi' (Round-Value $totalSqMi 2)
}

# ============================================================
# C. American Community Survey 5-year, 2020-2024 (with margins of error)
# ============================================================
Write-Host 'C. ACS 5-year'
$Acs = @{}
foreach ($table in 'b01003', 'b11001', 'b19013', 'b01001', 'b23025', 'b08013', 'b08301') {
    $lines = [IO.File]::ReadAllLines("$RawFolder\acs5_2024\acsdt5y2024-$table`_selected_geographies.dat")
    $names = $lines[0].Split('|')
    $Acs[$table] = @{}
    foreach ($line in ($lines | Select-Object -Skip 1)) {
        $v = $line.Split('|'); $row = @{}
        for ($i = 1; $i -lt $names.Count; $i++) { $row[$names[$i]] = $v[$i] }
        $Acs[$table][$v[0]] = $row
    }
}
# Value of one ACS cell, or $null. Negative values are Census annotation codes, not data.
function Get-Acs($table, $geo, $variable) {
    $raw = $Acs[$table][$geo][$variable]
    if ($null -eq $raw -or $raw -eq '') { return $null }
    $number = [double]$raw
    if ($number -le -100000) { return $null }
    return $number
}
function Get-SumMoe($moes) { $s = 0.0; foreach ($m in $moes) { if ($null -eq $m) { return $null }; $s += $m * $m }; return [math]::Sqrt($s) }
# Census formula for the margin of error of a proportion x/y where x is part of y
function Get-ProportionMoe($x, $mx, $y, $my) {
    if ($null -eq $mx -or $null -eq $my -or $y -le 0) { return $null }
    $p = $x / $y; $radicand = $mx * $mx - $p * $p * $my * $my
    if ($radicand -lt 0) { $radicand = $mx * $mx + $p * $p * $my * $my }
    return [math]::Sqrt($radicand) / $y
}
# Census formula for the margin of error of a ratio x/y where x is NOT part of y
function Get-RatioMoe($x, $mx, $y, $my) {
    if ($null -eq $mx -or $null -eq $my -or $y -le 0) { return $null }
    $r = $x / $y
    return [math]::Sqrt($mx * $mx + $r * $r * $my * $my) / $y
}

foreach ($geoid in @($Rows.Keys)) {
    $geo = "1600000US$geoid"
    $pop = Get-Acs 'b01003' $geo 'B01003_E001'
    Set-Indicator $geoid 'pop_acs' $pop 'suppressed' 'ACS estimate not published'
    Set-Indicator $geoid 'pop_acs_moe' (Get-Acs 'b01003' $geo 'B01003_M001')

    Set-Indicator $geoid 'households' (Get-Acs 'b11001' $geo 'B11001_E001')
    Set-Indicator $geoid 'households_moe' (Get-Acs 'b11001' $geo 'B11001_M001')
    Set-Indicator $geoid 'median_hh_income' (Get-Acs 'b19013' $geo 'B19013_E001')
    Set-Indicator $geoid 'median_hh_income_moe' (Get-Acs 'b19013' $geo 'B19013_M001')

    # Working-age population = ages 18 to 64 (B01001 male 007-019, female 031-043)
    $cells = @(7..19) | ForEach-Object { 'B01001_{0:d3}' -f $_ }
    $cells += @(31..43) | ForEach-Object { 'B01001_{0:d3}' -f $_ }
    $workingAge = 0.0; $moes = @()
    foreach ($cell in $cells) {
        $e = Get-Acs 'b01001' $geo ($cell.Replace('_', '_E')); $m = Get-Acs 'b01001' $geo ($cell.Replace('_', '_M'))
        if ($null -eq $e) { $workingAge = $null; break }
        $workingAge += $e; $moes += $m
    }
    $totalAge = Get-Acs 'b01001' $geo 'B01001_E001'; $totalAgeMoe = Get-Acs 'b01001' $geo 'B01001_M001'
    $waMoe = if ($null -ne $workingAge) { Get-SumMoe $moes } else { $null }
    Set-Indicator $geoid 'working_age_pop' $workingAge
    Set-Indicator $geoid 'working_age_pop_moe' (Round-Value $waMoe 0)
    if ($null -ne $workingAge -and $totalAge) {
        Set-Indicator $geoid 'working_age_share_pct' (Round-Value (100 * $workingAge / $totalAge) 2)
        Set-Indicator $geoid 'working_age_share_pct_moe' (Round-Value (100 * (Get-ProportionMoe $workingAge $waMoe $totalAge $totalAgeMoe)) 2)
    }
    else { Set-Indicator $geoid 'working_age_share_pct' $null; Set-Indicator $geoid 'working_age_share_pct_moe' $null }

    # Labor force participation and unemployment (residents)
    $age16 = Get-Acs 'b23025' $geo 'B23025_E001'; $age16Moe = Get-Acs 'b23025' $geo 'B23025_M001'
    $inLf = Get-Acs 'b23025' $geo 'B23025_E002'; $inLfMoe = Get-Acs 'b23025' $geo 'B23025_M002'
    $civLf = Get-Acs 'b23025' $geo 'B23025_E003'; $civLfMoe = Get-Acs 'b23025' $geo 'B23025_M003'
    $unemp = Get-Acs 'b23025' $geo 'B23025_E005'; $unempMoe = Get-Acs 'b23025' $geo 'B23025_M005'
    Set-Indicator $geoid 'labor_force_participation_pct' $(if ($age16) { Round-Value (100 * $inLf / $age16) 2 } else { $null })
    Set-Indicator $geoid 'labor_force_participation_pct_moe' $(if ($age16) { Round-Value (100 * (Get-ProportionMoe $inLf $inLfMoe $age16 $age16Moe)) 2 } else { $null })
    Set-Indicator $geoid 'unemployment_rate_pct' $(if ($civLf) { Round-Value (100 * $unemp / $civLf) 2 } else { $null })
    Set-Indicator $geoid 'unemployment_rate_pct_moe' $(if ($civLf) { Round-Value (100 * (Get-ProportionMoe $unemp $unempMoe $civLf $civLfMoe)) 2 } else { $null })
    Set-Indicator $geoid 'civilian_labor_force' $civLf
    Set-Indicator $geoid 'civilian_labor_force_moe' $civLfMoe

    # Mean travel time to work = aggregate minutes / workers who did not work from home
    $aggregate = Get-Acs 'b08013' $geo 'B08013_E001'; $aggregateMoe = Get-Acs 'b08013' $geo 'B08013_M001'
    $workers = Get-Acs 'b08301' $geo 'B08301_E001'; $workersMoe = Get-Acs 'b08301' $geo 'B08301_M001'
    $wfhWorkers = Get-Acs 'b08301' $geo 'B08301_E021'; $wfhWorkersMoe = Get-Acs 'b08301' $geo 'B08301_M021'
    if ($null -ne $aggregate -and $null -ne $workers -and $null -ne $wfhWorkers -and ($workers - $wfhWorkers) -gt 0) {
        $commuters = $workers - $wfhWorkers
        $commuterMoe = Get-SumMoe @($workersMoe, $wfhWorkersMoe)
        Set-Indicator $geoid 'mean_commute_min' (Round-Value ($aggregate / $commuters) 1)
        Set-Indicator $geoid 'mean_commute_min_moe' (Round-Value (Get-RatioMoe $aggregate $aggregateMoe $commuters $commuterMoe) 1)
    }
    else { Set-Indicator $geoid 'mean_commute_min' $null; Set-Indicator $geoid 'mean_commute_min_moe' $null }
}

# ============================================================
# D. Population estimates (vintage 2025) and growth
# ============================================================
Write-Host 'D. Population estimates'
$estimates = Import-Csv "$RawFolder\popest\sub-est2025.csv" | Where-Object { $_.SUMLEV -eq '162' -and $_.STATE -eq '53' }
foreach ($geoid in @($Rows.Keys)) {
    $row = @($estimates | Where-Object { $_.PLACE -eq $geoid.Substring(2) })
    if ($row.Count -ne 1) { throw "Population estimate row count for $geoid = $($row.Count)" }
    $base = [double]$row[0].ESTIMATESBASE2020; $latest = [double]$row[0].POPESTIMATE2025
    Set-Indicator $geoid 'pop_est_2020_base' $base
    Set-Indicator $geoid 'pop_est_2022' ([double]$row[0].POPESTIMATE2022)
    Set-Indicator $geoid 'pop_est_2025' $latest
    Set-Indicator $geoid 'pop_growth_pct_2020_2025' (Round-Value (100 * ($latest - $base) / $base) 2)
    Set-Indicator $geoid 'pop_density_per_sqmi' (Round-Value ($latest / $Rows[$geoid]['land_sqmi']) 0)
}

# ============================================================
# E. 2022 Economic Census (place level; withheld cells stay empty)
# ============================================================
Write-Host 'E. Economic Census 2022'
$placeCodes = $StudyCities.Values | ForEach-Object { $_.Substring(2) }
function Read-EconomicCensus($zipName, $naics) {
    $zip = [IO.Compression.ZipFile]::OpenRead("$RawFolder\economic_census_2022\$zipName")
    $result = @{}
    try {
        $entry = $zip.Entries | Where-Object { $_.Name -like '*.dat' }
        $reader = New-Object IO.StreamReader($entry.Open())
        $names = $reader.ReadLine().TrimStart('#').Split('|'); $c = @{}
        for ($i = 0; $i -lt $names.Count; $i++) { $c[$names[$i]] = $i }
        while ($null -ne ($line = $reader.ReadLine())) {
            if (-not $line.Contains("|$naics|")) { continue }
            $v = $line.Split('|')
            if ($v[$c['NAICS2022']] -ne $naics -or -not $v[$c['GEO_ID']].StartsWith('E600000US53')) { continue }
            if ($placeCodes -notcontains $v[$c['PLACE']]) { continue }
            $key = $v[$c['PLACE']] + '|' + $v[$c['COUNTY']]
            if ($result.ContainsKey($key)) { throw "Duplicate Economic Census row $key for $naics in $zipName" }
            $row = @{}
            foreach ($field in 'ESTAB', 'RCPTOT', 'PAYANN', 'EMP') { $row[$field] = $v[$c[$field]]; $row["$field`_F"] = $v[$c["$field`_F"]] }
            $result[$key] = $row
        }
        $reader.Close()
    }
    finally { $zip.Dispose() }
    return $result
}
$ecSectors = [ordered]@{
    retail    = @('EC2244BASIC.zip', '44-45', 'Retail trade')
    wholesale = @('EC2242BASIC.zip', '42', 'Wholesale trade')
    manuf     = @('EC2231BASIC.zip', '31-33', 'Manufacturing')
    transwh   = @('EC2248BASIC.zip', '48-49', 'Transportation and warehousing')
}
$ecData = @{}
foreach ($sector in $ecSectors.Keys) { $ecData[$sector] = Read-EconomicCensus $ecSectors[$sector][0] $ecSectors[$sector][1] }
foreach ($geoid in @($Rows.Keys)) {
    $code = $geoid.Substring(2)
    foreach ($sector in $ecSectors.Keys) {
        $records = @($ecData[$sector].Keys | Where-Object { $_.StartsWith("$code|") } | ForEach-Object { $ecData[$sector][$_] })
        foreach ($metric in @(@('ESTAB', 'estab'), @('RCPTOT', 'sales_k'), @('PAYANN', 'payroll_k'), @('EMP', 'emp'))) {
            $field = $metric[0]; $id = "ec_$sector`_$($metric[1])"
            if ($records.Count -eq 0) { Set-Indicator $geoid $id $null 'not_published' "$($ecSectors[$sector][2]): the 2022 Economic Census file has no record for this place (the manufacturing file has no place-level geography at all)"; continue }
            $sum = 0.0; $problem = $null
            foreach ($record in $records) {
                $number = 0.0
                if ($record[$field] -ne '' -and [double]::TryParse($record[$field], [ref]$number)) { $sum += $number }
                else { $problem = "$field withheld or not available (flag '$($record["$field`_F"])')" ; break }
            }
            if ($problem) { Set-Indicator $geoid $id $null 'suppressed' "$($ecSectors[$sector][2]): $problem" }
            else { Set-Indicator $geoid $id $sum }
        }
    }
}

# Sales per resident: 2022 Economic Census sales divided by the 2022 population estimate (same reference year)
foreach ($geoid in @($Rows.Keys)) {
    foreach ($sector in 'retail', 'wholesale', 'transwh') {
        $sales = $Rows[$geoid]["ec_$sector`_sales_k"]; $pop2022 = $Rows[$geoid]['pop_est_2022']
        $perCapita = $null
        if ($null -ne $sales -and $pop2022) { $perCapita = Round-Value ($sales * 1000 / $pop2022) 0 }
        Set-Indicator $geoid "ec_$sector`_sales_per_capita" $perCapita 'not_published' 'Sales are not published for this city'
    }
}
# ============================================================
# F. LEHD LODES workplace jobs (jobs by WORKPLACE location, not by residence)
# ============================================================
Write-Host 'F. LODES workplace area characteristics'
function Read-Wac($year) {
    $reader = Open-TextReader "$RawFolder\lodes\wa_wac_S000_JT00_$year.csv.gz"
    $names = $reader.ReadLine().Split(','); $c = @{}
    for ($i = 0; $i -lt $names.Count; $i++) { $c[$names[$i]] = $i }
    $fields = 'C000', 'CNS05', 'CNS06', 'CNS07', 'CNS08'   # total, manufacturing, wholesale, retail, transportation and warehousing
    $region = @{}; $place = @{}
    foreach ($f in $fields) { $region[$f] = 0.0 }
    foreach ($geoid in $StudyCities.Values) { $place[$geoid] = @{}; foreach ($f in $fields) { $place[$geoid][$f] = 0.0 } }
    while ($null -ne ($line = $reader.ReadLine())) {
        $v = $line.Split(',')
        $info = $blockInfo[$v[0]]
        if (-not $info) { continue }
        $placeGeoid = $info.Split('|')[0]
        foreach ($f in $fields) {
            $n = [double]$v[$c[$f]]
            $region[$f] += $n
            if ($place.ContainsKey($placeGeoid)) { $place[$placeGeoid][$f] += $n }
        }
    }
    $reader.Close()
    return @{ region = $region; place = $place }
}
$wac = @{}
foreach ($year in 2014, 2019, 2024) { $wac[$year] = Read-Wac $year }
$region24 = $wac[2024].region
$Summary['lodes_region_jobs_2024'] = $region24['C000']
$regionLogisticsShare = ($region24['CNS08'] + $region24['CNS06']) / $region24['C000']
$regionTranswhShare = $region24['CNS08'] / $region24['C000']
foreach ($geoid in @($Rows.Keys)) {
    $w24 = $wac[2024].place[$geoid]; $w19 = $wac[2019].place[$geoid]; $w14 = $wac[2014].place[$geoid]
    $sqmi = $Rows[$geoid]['land_sqmi']
    $logistics = $w24['CNS08'] + $w24['CNS06']
    Set-Indicator $geoid 'wac_jobs_2024' $w24['C000']
    Set-Indicator $geoid 'wac_mfg_jobs_2024' $w24['CNS05']
    Set-Indicator $geoid 'wac_wholesale_jobs_2024' $w24['CNS06']
    Set-Indicator $geoid 'wac_retail_jobs_2024' $w24['CNS07']
    Set-Indicator $geoid 'wac_transwh_jobs_2024' $w24['CNS08']
    Set-Indicator $geoid 'wac_logistics_jobs_2024' $logistics
    Set-Indicator $geoid 'wac_logistics_share_pct' $(if ($w24['C000'] -gt 0) { Round-Value (100 * $logistics / $w24['C000']) 2 } else { $null })
    Set-Indicator $geoid 'wac_lq_logistics' $(if ($w24['C000'] -gt 0) { Round-Value (($logistics / $w24['C000']) / $regionLogisticsShare) 2 } else { $null })
    Set-Indicator $geoid 'wac_lq_transwh' $(if ($w24['C000'] -gt 0) { Round-Value (($w24['CNS08'] / $w24['C000']) / $regionTranswhShare) 2 } else { $null })
    Set-Indicator $geoid 'wac_jobs_per_sqmi' (Round-Value ($w24['C000'] / $sqmi) 0)
    Set-Indicator $geoid 'wac_transwh_jobs_per_sqmi' (Round-Value ($w24['CNS08'] / $sqmi) 1)
    foreach ($pair in @(@(2019, $w19), @(2014, $w14))) {
        $base = $pair[1]
        Set-Indicator $geoid "wac_jobs_growth_pct_$($pair[0])_2024" $(if ($base['C000'] -gt 0) { Round-Value (100 * ($w24['C000'] - $base['C000']) / $base['C000']) 1 } else { $null })
        Set-Indicator $geoid "wac_transwh_growth_pct_$($pair[0])_2024" $(if ($base['CNS08'] -gt 0) { Round-Value (100 * ($w24['CNS08'] - $base['CNS08']) / $base['CNS08']) 1 } else { $null })
    }
}

# ============================================================
# G. WSDOT freight network: read, clean, measure by city, write web layers
# ============================================================
Write-Host 'G. WSDOT freight data'
function Test-InStudyCounty($geometry) {
    # keep a feature if its first, middle or last vertex lies inside one of the three counties
    $coordinates = $geometry['coordinates']
    $pts = if ($geometry['type'] -eq 'LineString') { $coordinates } else { $coordinates[0] }
    foreach ($pt in @($pts[0], $pts[[int]($pts.Count / 2)], $pts[$pts.Count - 1])) {
        foreach ($county in $CountyPoly.Values) { if ([GeoTools]::Contains($county, [double]$pt[0], [double]$pt[1])) { return $true } }
    }
    return $false
}
function New-WebFeature($geometry, $properties, $tolerance, $digits) {
    $coordinates = [GeoTools]::SimplifyGeometry($geometry['type'], $geometry['coordinates'], $tolerance, $digits)
    # a very small polygon can collapse when simplified: retry without simplification, otherwise drop it
    if (@($coordinates).Count -eq 0) { $coordinates = [GeoTools]::SimplifyGeometry($geometry['type'], $geometry['coordinates'], 0, 6) }
    if (@($coordinates).Count -eq 0) { $script:DroppedFeatures++; return $null }
    return [ordered]@{
        type = 'Feature'; properties = $properties
        geometry = [ordered]@{ type = $geometry['type']; coordinates = $coordinates }
    }
}
$DroppedFeatures = 0
function Save-FeatureCollection($features, $fileName) {
    $kept = New-Object System.Collections.ArrayList
    foreach ($item in $features) { if ($null -ne $item) { [void]$kept.Add($item) } }   # (a plain loop; piping would wrap items in PSObject, which the JSON writer cannot serialize)
    $features = $kept
    if ($features.Count -eq 0) { throw "$fileName would be empty" }
    $path = Join-Path $DataFolder $fileName
    [IO.File]::WriteAllText($path, $Json.Serialize([ordered]@{ type = 'FeatureCollection'; features = $features.ToArray() }))
    Write-Host ("  {0}: {1} features, {2:N2} MB" -f $fileName, $features.Count, ((Get-Item $path).Length / 1MB))
    if ($script:DroppedFeatures -gt 0) { Write-Note "$fileName : $($script:DroppedFeatures) features had no usable geometry after simplification and were left out"; $script:DroppedFeatures = 0 }
}

# --- G1. FGTS truck corridors ---
$truck = @(Read-GeoJsonFeatures 'wsdot' 'fgts_truck_corridors_page*.geojson')
$noCounty = @(Read-GeoJsonFeatures 'wsdot' 'fgts_truck_corridors_no_county_page*.geojson')
$noCountyKept = @($noCounty | Where-Object { $_['geometry'] -and (Test-InStudyCounty $_['geometry']) })
Write-Note "FGTS truck segments with no county name in the source: $($noCounty.Count); $($noCountyKept.Count) lie in the study counties and were kept"
$truck = @($truck) + $noCountyKept
$seen = @{}; $truckClean = New-Object System.Collections.ArrayList; $duplicates = 0
foreach ($feature in $truck) {
    if (-not $feature['geometry']) { continue }
    $p = $feature['properties']
    $key = "$($p['RouteIdentifier'])|$($p['FGTSClass'])|$($p['TruckTonnage'])|" + $Json.Serialize($feature['geometry']['coordinates'])
    if ($seen.ContainsKey($key)) { $duplicates++; continue }
    $seen[$key] = 1; [void]$truckClean.Add($feature)
}
Write-Note "FGTS truck segments: $($truck.Count) downloaded, $duplicates exact duplicate records (same geometry, route, class and tonnage) removed, $($truckClean.Count) kept"
$Summary['fgts_segments_downloaded'] = $truck.Count; $Summary['fgts_duplicates_removed'] = $duplicates; $Summary['fgts_segments_kept'] = $truckClean.Count

$classCodes = 'T-1', 'T-2', 'T-3', 'T-4', 'T-5', 'GAP', 'NC'
$truckMiles = @{}; $aadtSum = @{}; $aadtLen = @{}; $aadtMax = @{}; $t12Lines = New-Object System.Collections.ArrayList
foreach ($geoid in $StudyCities.Values) {
    $truckMiles[$geoid] = @{}; foreach ($k in $classCodes) { $truckMiles[$geoid][$k] = 0.0 }
    $aadtSum[$geoid] = 0.0; $aadtLen[$geoid] = 0.0; $aadtMax[$geoid] = $null
}
$webTruck = New-Object System.Collections.ArrayList
$lengthComputedM = 0.0; $lengthSourceMiles = 0.0
foreach ($feature in $truckClean) {
    $p = $feature['properties']; $g = $feature['geometry']
    $lines = [GeoTools]::ParseLines($g['type'], $g['coordinates'])
    $class = if ($p['FGTSClass']) { [string]$p['FGTSClass'] } else { 'NC' }
    $lengthComputedM += [GeoTools]::Length($lines); $lengthSourceMiles += [double]$p['Length']
    if ($class -eq 'T-1' -or $class -eq 'T-2') { [void]$t12Lines.Add($lines) }
    foreach ($geoid in $StudyCities.Values) {
        $inside = [GeoTools]::LengthInside($lines, $CityPoly[$geoid])
        if ($inside -le 0) { continue }
        if (-not $truckMiles[$geoid].ContainsKey($class)) { $truckMiles[$geoid][$class] = 0.0 }
        $truckMiles[$geoid][$class] += $inside / $M_PER_MILE
        if ($null -ne $p['TruckAADT']) {
            $aadtSum[$geoid] += $inside * [double]$p['TruckAADT']; $aadtLen[$geoid] += $inside
            if ($null -eq $aadtMax[$geoid] -or [double]$p['TruckAADT'] -gt $aadtMax[$geoid]) { $aadtMax[$geoid] = [double]$p['TruckAADT'] }
        }
    }
    [void]$webTruck.Add((New-WebFeature $g ([ordered]@{
        road_name = $p['RoadName']; road_number = $p['RoadNumber']; route_id = $p['RouteIdentifier']
        description = $p['Description']; county = $p['CountyName']; ownership = $p['Ownership']
        fgts_class = $class; truck_tonnage = $p['TruckTonnage']; truck_aadt = $p['TruckAADT']
        truck_percent = $(if ($null -ne $p['TruckPercentage']) { Round-Value $p['TruckPercentage'] 1 } else { $null })
        data_year = $p['TruckVolumeDataYear']
    }) 3 5))
}
Save-FeatureCollection $webTruck 'freight_truck.geojson'
$Summary['fgts_length_check_miles'] = [ordered]@{ computed_in_utm10 = Round-Value ($lengthComputedM / $M_PER_MILE) 1; length_field_in_source = Round-Value $lengthSourceMiles 1 }
Write-Note ("FGTS length check: {0:N1} mi measured in UTM 10N vs {1:N1} mi in the source Length field" -f ($lengthComputedM / $M_PER_MILE), $lengthSourceMiles)

# --- G2. Truck Freight Economic Corridors ---
$econ = @(Read-GeoJsonFeatures 'wsdot' 'truck_freight_economic_corridors_page*.geojson') | Where-Object { $_['geometry'] }
$econMiles = @{}
$econTypes = [ordered]@{ 'T-1 freight corridors' = 't1'; 'T-2 freight corridors' = 't2'; 'Alternative Freight Routes' = 'alt'; 'First/Last Mile Connector Routes to T1/T2 Corridors' = 'connector' }
foreach ($geoid in $StudyCities.Values) { $econMiles[$geoid] = @{ t1 = 0.0; t2 = 0.0; alt = 0.0; connector = 0.0; untyped = 0.0 } }
$webEcon = New-Object System.Collections.ArrayList
foreach ($feature in $econ) {
    $p = $feature['properties']; $g = $feature['geometry']
    $lines = [GeoTools]::ParseLines($g['type'], $g['coordinates'])
    $typeKey = if ($p['EconomicCorridorType'] -and $econTypes.Contains($p['EconomicCorridorType'])) { $econTypes[$p['EconomicCorridorType']] } else { 'untyped' }
    foreach ($geoid in $StudyCities.Values) { $econMiles[$geoid][$typeKey] += [GeoTools]::LengthInside($lines, $CityPoly[$geoid]) / $M_PER_MILE }
    [void]$webEcon.Add((New-WebFeature $g ([ordered]@{
        road_name = $p['RoadName']; road_number = $p['RoadNumber']; county = $p['CountyName']; city = $p['CityName']
        corridor_type = $p['EconomicCorridorType']; fgts_class = $p['FGTSClass']; description = $p['Description']
        start_location = $p['StartLocation']; end_location = $p['EndLocation']
    }) 3 5))
}
Save-FeatureCollection $webEcon 'freight_economic_corridors.geojson'

# --- G3. FGTS rail corridors (statewide download; keep those that touch the study counties) ---
$railWeb = New-Object System.Collections.ArrayList; $railMiles = @{}
foreach ($geoid in $StudyCities.Values) { $railMiles[$geoid] = 0.0 }
foreach ($feature in (Read-GeoJsonFeatures 'wsdot' 'fgts_rail_corridors_page*.geojson')) {
    if (-not $feature['geometry']) { continue }
    $g = $feature['geometry']; $p = $feature['properties']
    # (the comma operator keeps a single line from being flattened into its points)
    if ($g['type'] -eq 'LineString') { $parts = @(, $g['coordinates']) } else { $parts = $g['coordinates'] }
    $touches = $false
    foreach ($part in $parts) { foreach ($pt in $part) { foreach ($county in $CountyPoly.Values) { if ([GeoTools]::Contains($county, [double]$pt[0], [double]$pt[1])) { $touches = $true; break } }; if ($touches) { break } }; if ($touches) { break } }
    if (-not $touches) { continue }
    $lines = [GeoTools]::ParseLines($g['type'], $g['coordinates'])
    foreach ($geoid in $StudyCities.Values) { $railMiles[$geoid] += [GeoTools]::LengthInside($lines, $CityPoly[$geoid]) / $M_PER_MILE }
    [void]$railWeb.Add((New-WebFeature $g ([ordered]@{
        name = $p['Name']; reporting_mark = $p['ReportingMark']; owner = $p['Owner']; operator = $p['Operator']
        segment = $p['RailSegment']; fgts_class = $p['FGTS']; length_miles = Round-Value $p['LengthMiles'] 2
    }) 3 5))
}
Save-FeatureCollection $railWeb 'freight_rail.geojson'

# --- G4. Freight intermodal facilities in the study counties ---
$facilities = New-Object System.Collections.ArrayList; $facilityPoints = New-Object System.Collections.ArrayList
$facilityCounts = @{}
foreach ($geoid in $StudyCities.Values) { $facilityCounts[$geoid] = @{ Port = 0; Rail = 0; 'Cargo Airport' = 0 } }
foreach ($feature in (Read-GeoJsonFeatures 'wsdot' 'freight_intermodal_facilities_page*.geojson')) {
    $pt = $feature['geometry']['coordinates']; $p = $feature['properties']
    $inCounty = $false; foreach ($county in $CountyPoly.Values) { if ([GeoTools]::Contains($county, [double]$pt[0], [double]$pt[1])) { $inCounty = $true } }
    if (-not $inCounty) { continue }
    [void]$facilityPoints.Add(@{ lon = [double]$pt[0]; lat = [double]$pt[1]; type = $p['FacilityType']; name = $p['FacilityName'] })
    $inCity = $null
    foreach ($geoid in $StudyCities.Values) { if ([GeoTools]::Contains($CityPoly[$geoid], [double]$pt[0], [double]$pt[1])) { $inCity = $geoid; $facilityCounts[$geoid][$p['FacilityType']]++ } }
    [void]$facilities.Add((New-WebFeature $feature['geometry'] ([ordered]@{
        name = $p['FacilityName']; facility_type = $p['FacilityType']; owner = $p['Owner']; address = $p['FacilityAddress']
        city_in_source = $p['CityName']; county_in_source = $p['CountyName']
        study_city = $(if ($inCity) { ($StudyCities.GetEnumerator() | Where-Object { $_.Value -eq $inCity }).Key } else { $null })
    }) 0 6))
}
Save-FeatureCollection $facilities 'freight_facilities.geojson'

# --- G5. Write the WSDOT-based indicators ---
foreach ($geoid in @($Rows.Keys)) {
    $miles = $truckMiles[$geoid]
    $total = 0.0; foreach ($k in $miles.Keys) { $total += $miles[$k] }
    $t12 = $miles['T-1'] + $miles['T-2']
    Set-Indicator $geoid 'truck_mi_total' (Round-Value $total 1)
    foreach ($k in $classCodes) { Set-Indicator $geoid ('truck_mi_' + $k.Replace('-', '').ToLower()) (Round-Value $miles[$k] 1) }
    Set-Indicator $geoid 'truck_mi_t1t2' (Round-Value $t12 1)
    Set-Indicator $geoid 'truck_t1t2_share_pct' $(if ($total -gt 0) { Round-Value (100 * $t12 / $total) 1 } else { $null })
    Set-Indicator $geoid 'truck_t1t2_mi_per_sqmi' (Round-Value ($t12 / $Rows[$geoid]['land_sqmi']) 2)
    Set-Indicator $geoid 'truck_aadt_mean_lw' $(if ($aadtLen[$geoid] -gt 0) { Round-Value ($aadtSum[$geoid] / $aadtLen[$geoid]) 0 } else { $null })
    Set-Indicator $geoid 'truck_aadt_max' $aadtMax[$geoid]
    Set-Indicator $geoid 'econ_corridor_mi_total' (Round-Value ($econMiles[$geoid].Values | Measure-Object -Sum).Sum 1)
    foreach ($k in 't1', 't2', 'alt', 'connector', 'untyped') { Set-Indicator $geoid "econ_corridor_mi_$k" (Round-Value $econMiles[$geoid][$k] 1) }
    Set-Indicator $geoid 'rail_mi_total' (Round-Value $railMiles[$geoid] 1)
    Set-Indicator $geoid 'fac_port_count' $facilityCounts[$geoid]['Port']
    Set-Indicator $geoid 'fac_rail_count' $facilityCounts[$geoid]['Rail']
    Set-Indicator $geoid 'fac_airport_count' $facilityCounts[$geoid]['Cargo Airport']
    Set-Indicator $geoid 'fac_total_count' ($facilityCounts[$geoid].Values | Measure-Object -Sum).Sum

    # Straight-line distances from the city's centroid (NOT truck travel times)
    $lon = $CityCentroid[$geoid][0]; $lat = $CityCentroid[$geoid][1]
    $nearestAny = [double]::MaxValue; $nearestPort = [double]::MaxValue
    foreach ($fp in $facilityPoints) {
        $d = [GeoTools]::HaversineKm($lon, $lat, $fp.lon, $fp.lat)
        if ($d -lt $nearestAny) { $nearestAny = $d }
        if ($fp.type -eq 'Port' -and $d -lt $nearestPort) { $nearestPort = $d }
    }
    $nearestT12 = [double]::MaxValue
    foreach ($lines in $t12Lines) { $d = [GeoTools]::NearestDistanceM($lines, $lon, $lat); if ($d -lt $nearestT12) { $nearestT12 = $d } }
    Set-Indicator $geoid 'dist_nearest_facility_km' (Round-Value $nearestAny 1)
    Set-Indicator $geoid 'dist_nearest_port_km' (Round-Value $nearestPort 1)
    Set-Indicator $geoid 'dist_nearest_t1t2_km' (Round-Value ($nearestT12 / 1000) 1)
}

# ============================================================
# H. Industrial land: PSRC centers and official city zoning layers
# ============================================================
Write-Host 'H. Industrial land'
$mic = @(Read-GeoJsonFeatures 'psrc' 'manufacturing_industrial_centers_page*.geojson' | Where-Object { @('King', 'Pierce', 'Snohomish') -contains $_['properties']['county_name'] })
$micPoly = @{}; $micWeb = New-Object System.Collections.ArrayList
foreach ($feature in $mic) {
    $g = $feature['geometry']; $p = $feature['properties']
    $micPoly[$p['mic']] = [GeoTools]::ParsePolygon($g['type'], $g['coordinates'])
    [void]$micWeb.Add((New-WebFeature $g ([ordered]@{ name = $p['mic']; county = $p['county_name']; category = $p['category']; acres_source = Round-Value $p['acres'] 0 }) 5 5))
}
Save-FeatureCollection $micWeb 'industrial_centers.geojson'
foreach ($geoid in @($Rows.Keys)) {
    $acres = 0.0; $names = @()
    foreach ($micName in $micPoly.Keys) {
        $a = [GeoTools]::IntersectAreaM2($CityPoly[$geoid], $micPoly[$micName], 25) / $M2_PER_ACRE
        if ($a -gt 1) { $acres += $a; $names += $micName }
    }
    Set-Indicator $geoid 'mic_acres_in_city' (Round-Value $acres 0)
    Set-Indicator $geoid 'mic_share_of_land_pct' (Round-Value (100 * $acres * $M2_PER_ACRE / $M2_PER_SQMI / $Rows[$geoid]['land_sqmi']) 1)
    $Rows[$geoid]['mic_names'] = ($names | Sort-Object) -join ';'
}

$crosswalk = Import-Csv "$DocFolder\zoning_crosswalk.csv" | Where-Object { $_.normalized_class -ne 'Not counted' }
$zoningCities = $crosswalk | ForEach-Object { $_.city } | Sort-Object -Unique
$webZoning = New-Object System.Collections.ArrayList
$zoningResult = @{}
foreach ($cityName in $StudyCities.Keys) {
    $geoid = $StudyCities[$cityName]
    if ($zoningCities -notcontains $cityName) { $zoningResult[$geoid] = $null; continue }
    $rules = @($crosswalk | Where-Object { $_.city -eq $cityName })
    $mapped = 0.0; $industrial = 0.0; $mixed = 0.0; $outside = 0
    foreach ($feature in (Read-GeoJsonFeatures 'zoning' ("{0}_page*.geojson" -f $cityName.Replace(' ', '')))) {
        $g = $feature['geometry']; if (-not $g) { continue }
        $p = $feature['properties']
        # Auburn's layer also holds overlays, amendments and retired/proposed records that overlap the base zones
        if ($cityName -eq 'Auburn' -and ($p['STATUS'] -ne 'EXISTING' -or $p['ZONINGTYPE'] -ne 'STANDARD')) { continue }
        $poly = [GeoTools]::ParsePolygon($g['type'], $g['coordinates'])
        # Only count zones whose centroid lies inside the city limits (a layer can extend past the limits)
        $centroid = [GeoTools]::Centroid($poly)
        if (-not [GeoTools]::Contains($CityPoly[$geoid], $centroid[0], $centroid[1])) { $outside++; continue }
        $area = [GeoTools]::AreaM2($poly)
        $mapped += $area
        foreach ($rule in $rules) {
            $value = "$($p[$rule.source_field])"
            if ($value -match $rule.match_regex) {
                if ($rule.normalized_class -eq 'Industrial') { $industrial += $area } else { $mixed += $area }
                [void]$webZoning.Add((New-WebFeature $g ([ordered]@{ city = $cityName; zone_code = $value; normalized_class = $rule.normalized_class }) 3 5))
                break
            }
        }
    }
    $zoningResult[$geoid] = @{ mapped = $mapped; industrial = $industrial; mixed = $mixed }
    $coveragePct = 100 * $mapped / [GeoTools]::AreaM2($CityPoly[$geoid])
    Write-Host ("  zoning {0}: mapped area = {1:N0}% of city polygon, {2} features outside the city skipped" -f $cityName, $coveragePct, $outside)
    if ($coveragePct -gt 105) { throw "Zoning layer for $cityName covers $coveragePct% of the city: overlapping or wrong-area polygons" }
}
Save-FeatureCollection $webZoning 'industrial_zoning.geojson'
foreach ($geoid in @($Rows.Keys)) {
    $z = $zoningResult[$geoid]
    $why = 'No official city zoning polygon service was found for this city'
    Set-Indicator $geoid 'zoning_ind_acres' $(if ($z) { Round-Value ($z.industrial / $M2_PER_ACRE) 0 } else { $null }) 'not_available' $why
    Set-Indicator $geoid 'zoning_indmixed_acres' $(if ($z) { Round-Value ($z.mixed / $M2_PER_ACRE) 0 } else { $null }) 'not_available' $why
    Set-Indicator $geoid 'zoning_ind_share_pct' $(if ($z -and $z.mapped -gt 0) { Round-Value (100 * $z.industrial / $z.mapped) 1 } else { $null }) 'not_available' $why
    Set-Indicator $geoid 'zoning_mapped_coverage_pct' $(if ($z) { Round-Value (100 * $z.mapped / ([GeoTools]::AreaM2($CityPoly[$geoid]))) 0 } else { $null }) 'not_available' $why
    $Rows[$geoid]['zoning_source'] = $(if ($z) { 'city zoning layer' } else { '' })
}

# ============================================================
# I. County wages (BLS QCEW, county level; used as a labor-cost reference)
# ============================================================
Write-Host 'I. QCEW county wages'
$industryLabels = @{ '10' = 'All industries'; '31-33' = 'Manufacturing'; '42' = 'Wholesale trade'; '44-45' = 'Retail trade'; '48-49' = 'Transportation and warehousing'; '484' = 'Truck transportation'; '493' = 'Warehousing and storage' }
$qcew = New-Object System.Collections.ArrayList
foreach ($county in $StudyCounties.Keys) {
    foreach ($row in (Import-Csv "$RawFolder\qcew\qcew_2024_annual_53$county.csv")) {
        if ($row.own_code -ne '5' -or -not $industryLabels.ContainsKey($row.industry_code)) { continue }
        [void]$qcew.Add([pscustomobject]@{
            county_fips = $row.area_fips; county = $StudyCounties[$county]; year = $row.year; ownership = 'Private'
            industry_code = $row.industry_code; industry = $industryLabels[$row.industry_code]
            establishments = $row.annual_avg_estabs; employment = $row.annual_avg_emplvl
            total_annual_wages = $row.total_annual_wages; avg_weekly_wage = $row.annual_avg_wkly_wage; avg_annual_pay = $row.avg_annual_pay
            disclosure_code = $row.disclosure_code
        })
    }
}
Save-Csv $qcew (Join-Path $DataFolder 'county_wages.csv')
foreach ($geoid in @($Rows.Keys)) {
    $countyFips = $Rows[$geoid]['primary_county_fips']
    foreach ($pair in @(@('48-49', 'qcew_transwh_avg_pay'), @('493', 'qcew_warehousing_avg_pay'), @('42', 'qcew_wholesale_avg_pay'), @('10', 'qcew_all_avg_pay'))) {
        $row = @($qcew | Where-Object { $_.county_fips -eq $countyFips -and $_.industry_code -eq $pair[0] })
        $value = $null
        if ($row.Count -eq 1 -and $row[0].avg_annual_pay -ne '' -and $row[0].disclosure_code -eq '') { $value = [double]$row[0].avg_annual_pay }
        Set-Indicator $geoid $pair[1] $value 'suppressed' "County-level value for $($Rows[$geoid]['primary_county']) County is withheld or missing in QCEW"
    }
}

# ============================================================
# J. Northwest Seaport Alliance cargo (region level: Seattle + Tacoma combined)
# ============================================================
Write-Host 'J. NWSA cargo statistics'
$zip = [IO.Compression.ZipFile]::OpenRead("$RawFolder\nwsa\NWSA_Historical_Cargo_Stats.xlsx")
function Read-ZipText($zip, $name) { $r = New-Object IO.StreamReader($zip.GetEntry($name).Open()); $t = $r.ReadToEnd(); $r.Close(); $t }
$sharedXml = [xml](Read-ZipText $zip 'xl/sharedStrings.xml')
$strings = @($sharedXml.sst.si | ForEach-Object { if ($_.t -is [string]) { $_.t } elseif ($_.t.'#text') { $_.t.'#text' } else { ($_.r | ForEach-Object { $_.t.'#text' }) -join '' } })
$sheetXml = [xml](Read-ZipText $zip 'xl/worksheets/sheet1.xml')
$zip.Dispose()
$yearColumns = @{}; $month = $null; $section = $null; $sheetTotals = @{}; $cargo = New-Object System.Collections.ArrayList
$monthNumbers = @{ Jan = 1; Feb = 2; Mar = 3; Apr = 4; May = 5; Jun = 6; Jul = 7; Aug = 8; Sep = 9; Oct = 10; Nov = 11; Dec = 12 }
foreach ($row in $sheetXml.worksheet.sheetData.row) {
    $cells = @{}
    foreach ($c in $row.c) { $col = $c.r -replace '\d+', ''; $val = $c.v; if ($c.t -eq 's') { $val = $strings[[int]$val] }; $cells[$col] = $val }
    if ($row.r -eq '3') { foreach ($col in $cells.Keys) { if ($cells[$col] -match '^\d{4}$') { $yearColumns[$col] = [int]$cells[$col] } }; continue }
    # The sheet has a block per month, then a "Total" block (annual sums) and a "% Change" block.
    if ($cells['A']) { if ($monthNumbers.ContainsKey($cells['A'])) { $month = $cells['A'] } else { $month = $null; $section = $cells['A'] } }
    if (-not $cells['B']) { continue }
    if ($section -eq 'Total' -and -not $month -and $cells['B'] -eq 'Total TEUs') {
        foreach ($col in $yearColumns.Keys) { if ($cells[$col]) { $sheetTotals[$yearColumns[$col]] = [double]$cells[$col] } }
    }
    if (-not $month) { continue }
    foreach ($col in $yearColumns.Keys) {
        if ($null -ne $cells[$col] -and $cells[$col] -ne '') {
            [void]$cargo.Add([pscustomobject]@{ year = $yearColumns[$col]; month = $monthNumbers[$month]; category = $cells['B']; teus = Round-Value $cells[$col] 1 })
        }
    }
}
$cargo = $cargo | Sort-Object year, month, category
Save-Csv $cargo (Join-Path $DataFolder 'nwsa_cargo_monthly_teu.csv')
$annual = foreach ($group in ($cargo | Where-Object { $_.category -eq 'Total TEUs' } | Group-Object year)) {
    $months = $group.Group.Count
    $sum = ($group.Group | Measure-Object teus -Sum).Sum
    $year = [int]$group.Name
    $official = $sheetTotals[$year]
    [pscustomobject]@{
        year = $year; months_reported = $months; total_teus = Round-Value $sum 0
        sheet_total_teus = $(if ($null -ne $official) { Round-Value $official 0 } else { $null })
        complete_year = [bool]($months -eq 12)
    }
}
Save-Csv $annual (Join-Path $DataFolder 'nwsa_cargo_annual_teu.csv')

# ============================================================
# K. City boundaries for the web map and the indicator table
# ============================================================
Write-Host 'K. Writing city files'
$webCities = New-Object System.Collections.ArrayList
foreach ($geoid in $Rows.Keys) {
    [void]$webCities.Add((New-WebFeature $cityGeometry[$geoid]['geometry'] ([ordered]@{ geoid = $geoid; city = $Rows[$geoid]['city']; name = $Rows[$geoid]['name'] }) 4 5))
}
Save-FeatureCollection $webCities 'cities.geojson'

$tableRows = foreach ($geoid in $Rows.Keys) { [pscustomobject]$Rows[$geoid] }
Save-Csv $tableRows (Join-Path $DataFolder 'city_indicators.csv')
Save-Csv $Coverage (Join-Path $DataFolder 'data_coverage.csv')
$Summary['cities'] = $Rows.Count
$Summary['indicator_columns'] = ($Rows[@($Rows.Keys)[0]].Keys).Count
$Summary['notes'] = @($Notes | ForEach-Object { [string]$_ })
[IO.File]::WriteAllText((Join-Path $DataFolder "processing_summary.json"), ($Summary | ConvertTo-Json -Depth 6))
Write-Host "Done: $($Rows.Count) cities, $($Summary['indicator_columns']) columns."
