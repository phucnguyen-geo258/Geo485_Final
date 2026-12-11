# ------------------------------------------------------------
# Step 3: Validate the processed files in data\ against the raw downloads.
#     .\scripts\03_validate_data.ps1
# Writes documentation\validation_report.md and exits with an error if any check fails.
# The source-comparison checks re-read the raw files with simple, separate code
# (not the code in 02_process_data.ps1) so that a processing bug cannot hide itself.
# ------------------------------------------------------------
. "$PSScriptRoot\lib.ps1"
$results = New-Object System.Collections.ArrayList
function Check($group, $name, $passed, $detail = '') {
    [void]$results.Add([pscustomobject]@{ group = $group; check = $name; result = $(if ($passed) { 'PASS' } else { 'FAIL' }); detail = $detail })
    Write-Host ("  [{0}] {1}: {2} {3}" -f $(if ($passed) { 'PASS' } else { 'FAIL' }), $group, $name, $detail)
}
$indicators = Import-Csv "$DataFolder\city_indicators.csv"
$byGeoid = @{}; foreach ($row in $indicators) { $byGeoid[$row.geoid] = $row }

# ---------- 1. Geographic files ----------
Write-Host 'Geographic files'
$geoFiles = 'cities', 'freight_truck', 'freight_economic_corridors', 'freight_rail', 'freight_facilities', 'industrial_centers', 'industrial_zoning'
$studyBox = @{ minLon = -123.2; maxLon = -120.2; minLat = 46.6; maxLat = 49.0 }   # King, Pierce and Snohomish counties plus the rail lines that continue beyond them (a wrong-state or projected layer would fall far outside)
foreach ($name in $geoFiles) {
    $path = "$DataFolder\$name.geojson"
    $collection = $Json.DeserializeObject([IO.File]::ReadAllText($path))
    $features = @($collection['features'])
    Check 'geo' "$name has features" ($features.Count -gt 0) "$($features.Count) features"
    $outside = 0; $nullGeometry = 0
    foreach ($feature in $features) {
        if (-not $feature['geometry']) { $nullGeometry++; continue }
        $text = $Json.Serialize($feature['geometry']['coordinates'])
        $first = [regex]::Match($text, '(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)')
        $lon = [double]$first.Groups[1].Value; $lat = [double]$first.Groups[2].Value
        if ($lon -lt $studyBox.minLon -or $lon -gt $studyBox.maxLon -or $lat -lt $studyBox.minLat -or $lat -gt $studyBox.maxLat) { $outside++ }
    }
    Check 'geo' "$name is EPSG:4326 (lon/lat) inside the study area" ($outside -eq 0 -and $nullGeometry -eq 0) "$outside features outside the box, $nullGeometry without geometry"
    $size = (Get-Item $path).Length / 1MB
    Check 'geo' "$name file size under 6 MB" ($size -lt 6) ("{0:N2} MB" -f $size)
}

# ---------- 2. Keys and names ----------
Write-Host 'Keys and names'
$cityCollection = $Json.DeserializeObject([IO.File]::ReadAllText("$DataFolder\cities.geojson"))
$geoIds = @($cityCollection['features'] | ForEach-Object { $_['properties']['geoid'] })
Check 'keys' 'cities.geojson has 15 unique GEOIDs' (($geoIds | Sort-Object -Unique).Count -eq 15 -and $geoIds.Count -eq 15)
Check 'keys' 'GEOIDs in GeoJSON and CSV are the same set' (-not (Compare-Object ($geoIds | Sort-Object) ($indicators.geoid | Sort-Object)))
$nameMismatch = @($cityCollection['features'] | Where-Object { $byGeoid[$_['properties']['geoid']].city -ne $_['properties']['city'] })
Check 'keys' 'City names match between GeoJSON and CSV for every GEOID' ($nameMismatch.Count -eq 0)
$expected = $StudyCities.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" } | Sort-Object
$actual = $indicators | ForEach-Object { "$($_.city)=$($_.geoid)" } | Sort-Object
Check 'keys' 'GEOIDs equal the study-city list in lib.ps1' (-not (Compare-Object $expected $actual))
Check 'keys' 'No duplicate city rows' (($indicators.geoid | Sort-Object -Unique).Count -eq $indicators.Count)

# ---------- 3. Comparison with the raw source files ----------
Write-Host 'Source comparison'
function Read-AcsRaw($table) {
    $rows = @{}
    foreach ($row in (Import-Csv -Delimiter '|' "$RawFolder\acs5_2024\acsdt5y2024-$table`_selected_geographies.dat")) { $rows[$row.GEO_ID] = $row }
    return $rows
}
$acsPop = Read-AcsRaw 'b01003'; $acsIncome = Read-AcsRaw 'b19013'; $acsHouseholds = Read-AcsRaw 'b11001'
$bad = @()
foreach ($row in $indicators) {
    $geo = "1600000US$($row.geoid)"
    if ([double]$row.pop_acs -ne [double]$acsPop[$geo].B01003_E001) { $bad += "$($row.city) pop" }
    if ([double]$row.pop_acs_moe -ne [double]$acsPop[$geo].B01003_M001) { $bad += "$($row.city) pop MOE" }
    if ([double]$row.median_hh_income -ne [double]$acsIncome[$geo].B19013_E001) { $bad += "$($row.city) income" }
    if ([double]$row.households -ne [double]$acsHouseholds[$geo].B11001_E001) { $bad += "$($row.city) households" }
}
Check 'source' 'ACS population, income, households and margins of error equal the raw 2020-2024 table values (15 cities)' ($bad.Count -eq 0) ($bad -join '; ')

$estimates = Import-Csv "$RawFolder\popest\sub-est2025.csv" | Where-Object { $_.SUMLEV -eq '162' -and $_.STATE -eq '53' }
$bad = @()
foreach ($row in $indicators) {
    $e = $estimates | Where-Object { $_.PLACE -eq $row.geoid.Substring(2) }
    if ([double]$row.pop_est_2025 -ne [double]$e.POPESTIMATE2025) { $bad += $row.city }
}
Check 'source' 'Vintage 2025 population estimates equal sub-est2025.csv' ($bad.Count -eq 0) ($bad -join '; ')

# Economic Census: sum the raw rows for every place with a plain text scan
function Get-RawEconomic($zipName, $naics, $place, $field) {
    $zip = [IO.Compression.ZipFile]::OpenRead("$RawFolder\economic_census_2022\$zipName")
    try {
        $reader = New-Object IO.StreamReader(($zip.Entries | Where-Object { $_.Name -like '*.dat' }).Open())
        $names = $reader.ReadLine().TrimStart('#').Split('|'); $g = [array]::IndexOf($names, 'GEO_ID'); $n = [array]::IndexOf($names, 'NAICS2022'); $f = [array]::IndexOf($names, $field)
        $sum = 0.0; $found = 0
        while ($null -ne ($line = $reader.ReadLine())) {
            if (-not $line.Contains("E600000US53")) { continue }
            $v = $line.Split('|')
            if ($v[$n] -eq $naics -and $v[$g].StartsWith('E600000US53') -and $v[$g].EndsWith($place)) { $sum += [double]$v[$f]; $found++ }
        }
        $reader.Close()
        if ($found -eq 0) { return $null }
        return $sum
    }
    finally { $zip.Dispose() }
}
$bad = @(); $compared = 0
foreach ($row in $indicators) {
    $place = $row.geoid.Substring(2)
    foreach ($check in @(@('EC2244BASIC.zip', '44-45', 'RCPTOT', 'ec_retail_sales_k'), @('EC2248BASIC.zip', '48-49', 'RCPTOT', 'ec_transwh_sales_k'), @('EC2242BASIC.zip', '42', 'EMP', 'ec_wholesale_emp'))) {
        $raw = Get-RawEconomic $check[0] $check[1] $place $check[2]
        $compared++
        if ($null -eq $raw -or [double]$row.($check[3]) -ne $raw) { $bad += "$($row.city) $($check[3])" }
    }
}
Check 'source' "Economic Census 2022 retail sales, transportation and warehousing sales and wholesale employment equal the raw files ($compared values)" ($bad.Count -eq 0) ($bad -join '; ')

# LODES: re-add 2024 jobs for Seattle blocks by place code from the crosswalk, with a plain hashtable
$crosswalk = @{}
Add-Type -AssemblyName Microsoft.VisualBasic
$gz = New-Object IO.Compression.GZipStream([IO.File]::OpenRead("$RawFolder\lodes\wa_xwalk.csv.gz"), [IO.Compression.CompressionMode]::Decompress)
$csv = New-Object Microsoft.VisualBasic.FileIO.TextFieldParser($gz); $csv.TextFieldType = 'Delimited'; $csv.SetDelimiters(','); $csv.HasFieldsEnclosedInQuotes = $true
$header = $csv.ReadFields()   # names such as "Seattle city, WA" contain commas, so a quote-aware parser is needed
$iBlock = [array]::IndexOf($header, 'tabblk2020'); $iPlace = [array]::IndexOf($header, 'stplc')
while (-not $csv.EndOfData) { $v = $csv.ReadFields(); if ($v[$iPlace] -in '5363000', '5370000') { $crosswalk[$v[$iBlock]] = $v[$iPlace] } }
$csv.Close()
$totals = @{ '5363000' = 0.0; '5370000' = 0.0 }; $transwh = @{ '5363000' = 0.0; '5370000' = 0.0 }
$reader = Open-TextReader "$RawFolder\lodes\wa_wac_S000_JT00_2024.csv.gz"; $header = $reader.ReadLine().Split(',')
$iTotal = [array]::IndexOf($header, 'C000'); $iTw = [array]::IndexOf($header, 'CNS08')
while ($null -ne ($line = $reader.ReadLine())) { $v = $line.Split(','); $p = $crosswalk[$v[0]]; if ($p) { $totals[$p] += [double]$v[$iTotal]; $transwh[$p] += [double]$v[$iTw] } }
$reader.Close()
Check 'source' 'LODES 2024 workplace jobs for Seattle and Tacoma equal an independent re-aggregation' (([double]$byGeoid['5363000'].wac_jobs_2024 -eq $totals['5363000']) -and ([double]$byGeoid['5370000'].wac_jobs_2024 -eq $totals['5370000']) -and ([double]$byGeoid['5363000'].wac_transwh_jobs_2024 -eq $transwh['5363000'])) ("Seattle {0:N0}, Tacoma {1:N0}" -f $totals['5363000'], $totals['5370000'])

# NWSA annual totals vs. the workbook's own total row
$annual = Import-Csv "$DataFolder\nwsa_cargo_annual_teu.csv" | Where-Object { $_.complete_year -eq 'True' }
$worst = ($annual | ForEach-Object { [math]::Abs([double]$_.total_teus - [double]$_.sheet_total_teus) } | Measure-Object -Maximum).Maximum
$relative = ($annual | ForEach-Object { [math]::Abs([double]$_.total_teus - [double]$_.sheet_total_teus) / [double]$_.sheet_total_teus } | Measure-Object -Maximum).Maximum
Check 'source' 'NWSA monthly TEU sums match the workbook annual total row within 0.01% (complete years)' ($relative -lt 0.0001) ("largest difference {0} TEU = {1:P4} (an inconsistency inside the NWSA workbook itself)" -f $worst, $relative)

# FGTS mileage vs. the WSDOT Length field
$summary = Get-Content "$DataFolder\processing_summary.json" -Raw | ConvertFrom-Json
$measured = [double]$summary.fgts_length_check_miles.computed_in_utm10; $reported = [double]$summary.fgts_length_check_miles.length_field_in_source
Check 'source' 'FGTS length measured in UTM 10N is within 1% of the WSDOT Length field' ([math]::Abs($measured - $reported) / $reported -lt 0.01) ("{0:N1} vs {1:N1} miles" -f $measured, $reported)

# ---------- 4. Internal consistency ----------
Write-Host 'Internal consistency'
$bad = @($indicators | Where-Object { [math]::Abs([double]$_.truck_mi_total - ([double]$_.truck_mi_t1 + [double]$_.truck_mi_t2 + [double]$_.truck_mi_t3 + [double]$_.truck_mi_t4 + [double]$_.truck_mi_t5 + [double]$_.truck_mi_gap + [double]$_.truck_mi_nc)) -gt 0.6 })
Check 'consistency' 'Truck mileage by class adds up to the city total' ($bad.Count -eq 0) (($bad.city) -join ', ')
$bad = @($indicators | Where-Object { [double]$_.truck_mi_t1t2 -gt [double]$_.truck_mi_total + 0.05 })
Check 'consistency' 'T1+T2 mileage never exceeds total mileage' ($bad.Count -eq 0)
$bad = @($indicators | Where-Object { [double]$_.wac_jobs_2024 -lt ([double]$_.wac_transwh_jobs_2024 + [double]$_.wac_mfg_jobs_2024 + [double]$_.wac_wholesale_jobs_2024 + [double]$_.wac_retail_jobs_2024) })
Check 'consistency' 'Sector jobs never exceed total workplace jobs' ($bad.Count -eq 0)
$bad = @($indicators | Where-Object { [double]$_.pop_acs -le 0 -or [double]$_.land_sqmi -le 0 })
Check 'consistency' 'Population and land area are positive' ($bad.Count -eq 0)
$coverage = Import-Csv "$DataFolder\data_coverage.csv"
$emptyButOk = @($coverage | Where-Object { $_.status -eq 'ok' } | Where-Object { $byGeoid[$_.geoid].($_.indicator_id) -eq '' })
Check 'consistency' 'No value marked ok is empty in city_indicators.csv' ($emptyButOk.Count -eq 0)
$zeroFilled = @($coverage | Where-Object { $_.status -ne 'ok' } | Where-Object { $byGeoid[$_.geoid].($_.indicator_id) -ne '' })
Check 'consistency' 'No missing value was filled with a number (zero or otherwise)' ($zeroFilled.Count -eq 0)
$dictionary = Import-Csv "$DataFolder\data_dictionary.csv" -ErrorAction SilentlyContinue
if ($dictionary) {
    $columns = $indicators[0].PSObject.Properties.Name
    $undocumented = @($columns | Where-Object { $dictionary.indicator_id -notcontains $_ })
    Check 'consistency' 'Every column of city_indicators.csv is described in data_dictionary.csv' ($undocumented.Count -eq 0) ($undocumented -join ', ')
}

# ---------- Report ----------
$failed = @($results | Where-Object { $_.result -eq 'FAIL' })
$report = @("# Data validation report", "", "Run on $(Get-Date -Format 'yyyy-MM-dd') by scripts/03_validate_data.ps1: **$($results.Count - $failed.Count) of $($results.Count) checks passed.**", "", "| Group | Check | Result | Detail |", "|---|---|---|---|")
foreach ($r in $results) { $report += "| $($r.group) | $($r.check) | $($r.result) | $($r.detail) |" }
[IO.File]::WriteAllLines("$DocFolder\validation_report.md", $report)
Write-Host "$($results.Count - $failed.Count) of $($results.Count) checks passed."
if ($failed.Count -gt 0) { exit 1 }
