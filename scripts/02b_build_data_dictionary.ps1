# ------------------------------------------------------------
# Step 2b: Build the machine-readable data dictionary (data\data_dictionary.csv / .json).
# One row per column of data\city_indicators.csv. The definitions are written by hand below;
# the script checks that no column is left undocumented.
#     .\scripts\02b_build_data_dictionary.ps1
# ------------------------------------------------------------
. "$PSScriptRoot\lib.ps1"

$columns = (Import-Csv "$DataFolder\city_indicators.csv")[0].PSObject.Properties.Name

# ---------- Source blocks (shared by many indicators) ----------
$src = @{
    tiger = @{ source = 'U.S. Census Bureau TIGERweb (Places, current)'; url = 'https://tigerweb.geo.census.gov/arcgis/rest/services/TIGERweb/Places_CouSub_ConCity_SubMCD/MapServer/4'; geography = 'Incorporated place (city)'; year = '2026 boundaries' }
    acs   = @{ source = 'U.S. Census Bureau, American Community Survey 5-year, table-based summary file'; url = 'https://www.census.gov/data/developers/data-sets/acs-5year.html'; geography = 'Incorporated place (city)'; year = '2020-2024' }
    popest = @{ source = 'U.S. Census Bureau, Population Estimates (sub-county, vintage 2025)'; url = 'https://www2.census.gov/programs-surveys/popest/datasets/2020-2025/cities/totals/sub-est2025.csv'; geography = 'Incorporated place (city)'; year = '2020 base, 2025' }
    ec    = @{ source = 'U.S. Census Bureau, 2022 Economic Census (place-level tables)'; url = 'https://www.census.gov/programs-surveys/economic-census/data/tables.html'; geography = 'Incorporated place (city); county parts of a place are summed'; year = '2022' }
    lodes = @{ source = 'U.S. Census Bureau, LEHD LODES 8 Workplace Area Characteristics (all jobs), Washington'; url = 'https://lehd.ces.census.gov/data/'; geography = 'Census blocks aggregated to incorporated place (workplace location)'; year = '2024' }
    wsdot = @{ source = 'WSDOT Freight and Goods Transportation System (FGTS) and Freight System data'; url = 'https://data.wsdot.wa.gov/arcgis/rest/services/Shared/FreightSystemData/FeatureServer'; geography = 'Lines clipped to the city boundary'; year = '2025 FGTS classification; truck counts as published (data years vary by segment)' }
    psrc  = @{ source = 'Puget Sound Regional Council, Manufacturing/Industrial Centers'; url = 'https://services6.arcgis.com/GWxg6t7KXELn1thE/arcgis/rest/services/Manufacturing_Industrial_Centers/FeatureServer'; geography = 'Polygon overlap with the city boundary'; year = 'as published' }
    zone  = @{ source = 'Official city zoning layers (ArcGIS REST), classified with documentation/zoning_crosswalk.csv'; url = 'documentation/zoning_crosswalk.csv'; geography = 'City zoning polygons whose centroid is inside the city'; year = 'as published by each city (not harmonised)' }
    qcew  = @{ source = 'U.S. Bureau of Labor Statistics, QCEW (Washington ESD publishes the same data)'; url = 'https://esd.wa.gov/jobs-and-training/labor-market-information/employment-and-wages/covered-employment-qcew'; geography = 'COUNTY (the city inherits its primary county value)'; year = '2024 annual, private ownership' }
}

# ---------- Definitions: id -> name, definition, unit, source key, processing, limitations ----------
$def = [ordered]@{}
function Add-Def($id, $name, $definition, $unit, $sourceKey, $processing, $limitations) {
    $script:def[$id] = [pscustomobject]@{ name = $name; definition = $definition; unit = $unit; sourceKey = $sourceKey; processing = $processing; limitations = $limitations }
}
$acsNote = 'Survey estimate with sampling error; compare with the margin of error. Five-year data describe 2020-2024 as a period, not a single year.'

Add-Def geoid 'Place GEOID' '7-digit Census place identifier (2-digit state FIPS + 5-digit place code). Primary join key.' 'text' tiger 'Copied from TIGERweb; checked against the city name.' 'None.'
Add-Def city 'City' 'Common city name' 'text' tiger 'BASENAME in TIGERweb.' 'Names are for display; always join on geoid.'
Add-Def name 'Census place name' 'Official Census place name including the legal type' 'text' tiger 'NAME in TIGERweb.' 'None.'
Add-Def counties 'Counties touched' 'Study-area counties that contain part of the city' 'text' tiger 'Counties of the 2020 census blocks assigned to the place in the LEHD crosswalk.' 'Only King, Pierce and Snohomish counties were examined.'
Add-Def primary_county_fips 'Primary county FIPS' 'FIPS of the county that holds the largest share of the city area' 'text' tiger 'City polygon intersected with county polygons (grid sampling, 40 m cells in UTM 10N).' 'Used only to attach county-level data (wages) to cities; Auburn is 95% King County, 5% Pierce.'
Add-Def primary_county 'Primary county' 'Name of the primary county' 'text' tiger 'See primary_county_fips.' 'See primary_county_fips.'
Add-Def primary_county_area_share 'Primary county area share' 'Share of the city polygon inside the primary county' 'share (0-1)' tiger 'See primary_county_fips.' 'Sampling-based estimate.'
Add-Def centroid_lon 'Centroid longitude' 'Area-weighted centroid of the city polygon' 'degrees (EPSG:4326)' tiger 'Centroid of the polygon rings computed in UTM 10N and converted back.' 'A centroid can fall outside an irregular city shape; used only for straight-line distances.'
Add-Def centroid_lat 'Centroid latitude' 'Area-weighted centroid of the city polygon' 'degrees (EPSG:4326)' tiger 'See centroid_lon.' 'See centroid_lon.'
Add-Def land_sqmi 'Land area' 'Land area of the city' 'square miles' tiger 'AREALAND from TIGERweb divided by 2,589,988 m2 per square mile.' 'Annexations after the boundary vintage are not reflected.'
Add-Def city_area_sqmi 'Total polygon area' 'Area of the city polygon including water' 'square miles' tiger 'Polygon area measured in UTM 10N.' 'Includes water (large for Seattle and Des Moines).'
Add-Def pop_acs 'Population (ACS)' 'Total population' 'persons' acs 'Table B01003.' $acsNote
Add-Def households 'Households' 'Number of households' 'households' acs 'Table B11001.' $acsNote
Add-Def median_hh_income 'Median household income' 'Median household income in the past 12 months, in 2024 inflation-adjusted dollars' 'US dollars' acs 'Table B19013.' "$acsNote This is residents' household income, not a measure of business or warehouse costs."
Add-Def working_age_pop 'Working-age population (18-64)' 'Residents aged 18 to 64' 'persons' acs 'Table B01001: male cells 007-019 and female cells 031-043 summed. Margin of error = square root of the sum of squared cell margins (Census method).' $acsNote
Add-Def working_age_share_pct 'Working-age share' 'Working-age population as a share of total population' 'percent' acs 'working_age_pop / B01001 total. Margin of error uses the Census proportion formula.' $acsNote
Add-Def labor_force_participation_pct 'Labor force participation rate' 'Residents aged 16+ in the labor force as a share of residents aged 16+' 'percent' acs 'Table B23025: in labor force / population 16+. Census proportion formula for the margin of error.' "Counts residents by where they live (employment BY RESIDENCE). $acsNote"
Add-Def unemployment_rate_pct 'Unemployment rate' 'Unemployed civilians as a share of the civilian labor force' 'percent' acs 'Table B23025: unemployed / civilian labor force. Census proportion formula for the margin of error.' "Resident-based. $acsNote"
Add-Def civilian_labor_force 'Civilian labor force' 'Employed plus unemployed civilian residents aged 16+' 'persons' acs 'Table B23025 civilian labor force.' "Resident-based. $acsNote"
Add-Def mean_commute_min 'Mean travel time to work' 'Average one-way commute of workers who do not work from home' 'minutes' acs 'Table B08013 aggregate minutes / (B08301 workers 16+ minus B08301 worked-at-home). Margin of error from the Census ratio formula.' "Commute of residents, not of the city's workers. $acsNote"
Add-Def pop_est_2020_base 'Population estimates base (April 2020)' 'Census Bureau estimates base' 'persons' popest 'ESTIMATESBASE2020 for the place.' 'Estimate, not a count.'
Add-Def pop_est_2022 'Population estimate (July 2022)' 'Census Bureau resident population estimate, vintage 2025, for the Economic Census year' 'persons' popest 'POPESTIMATE2022 for the place.' 'Estimate; used only as the denominator of the per-capita sales measures.'
Add-Def pop_est_2025 'Population estimate (July 2025)' 'Census Bureau resident population estimate, vintage 2025' 'persons' popest 'POPESTIMATE2025 for the place.' 'Estimate; used for growth and density.'
Add-Def pop_growth_pct_2020_2025 'Population growth 2020-2025' 'Percent change from the April 2020 estimates base to July 2025' 'percent' popest '(pop_est_2025 - pop_est_2020_base) / pop_est_2020_base * 100.' 'Boundary changes (annexation) can affect growth.'
Add-Def pop_density_per_sqmi 'Population density' 'July 2025 population estimate per square mile of land' 'persons per square mile' popest 'pop_est_2025 / land_sqmi.' 'Mixes a 2025 estimate with the boundary-vintage land area.'

foreach ($sector in @(@('retail', 'Retail trade', '44-45'), @('wholesale', 'Wholesale trade', '42'), @('manuf', 'Manufacturing', '31-33'), @('transwh', 'Transportation and warehousing', '48-49'))) {
    $k = $sector[0]; $n = $sector[1]; $code = $sector[2]
    $limit = "Economic Census 2022, NAICS $code. Cells withheld by the Bureau stay empty; a city with a withheld part in one county is empty for the whole city. Establishments with payroll only for most sectors."
    if ($k -eq 'manuf') { $limit = 'The 2022 Economic Census Manufacturing file has no place-level geography, so every city is "not published". City manufacturing employment is available only from LODES (workplace jobs).' }
    Add-Def "ec_$k`_estab" "$n establishments" "Number of establishments, NAICS $code" 'establishments' ec "Sum of the place-county records of the city." $limit
    Add-Def "ec_$k`_sales_k" "$n sales or revenue" "Sales, value of shipments or receipts, NAICS $code" 'thousand US dollars' ec 'Sum of the place-county records of the city.' $limit
    Add-Def "ec_$k`_payroll_k" "$n annual payroll" "Annual payroll, NAICS $code" 'thousand US dollars' ec 'Sum of the place-county records of the city.' $limit
    Add-Def "ec_$k`_emp" "$n paid employees" "Paid employees (pay period including March 12), NAICS $code" 'employees' ec 'Sum of the place-county records of the city.' $limit
}

foreach ($sector in @(@('retail', 'Retail trade'), @('wholesale', 'Wholesale trade'), @('transwh', 'Transportation and warehousing'))) {
    Add-Def "ec_$($sector[0])_sales_per_capita" "$($sector[1]) sales per resident" "2022 Economic Census sales of the sector divided by the city's 2022 population estimate" 'US dollars per resident' ec 'ec_<sector>_sales_k * 1000 / pop_est_2022.' 'Sales are made by establishments located in the city and include sales to non-residents, so cities that serve a wider region (shopping centers, airports, ports) show high values. It is a measure of business activity relative to city size, not of resident spending.'
}
$wacLimit = 'WORKPLACE employment (jobs located in the city), not employment by residence. Covers jobs under state unemployment insurance plus federal jobs; excludes most self-employed and some other categories. Block-level data are noise-infused by the Census Bureau.'
Add-Def wac_jobs_2024 'Workplace jobs (all)' 'Primary jobs whose workplace is in the city, 2024' 'jobs' lodes 'Sum of block-level C000 for blocks assigned to the place by the LEHD crosswalk (stplc).' $wacLimit
Add-Def wac_mfg_jobs_2024 'Manufacturing jobs (workplace)' 'Workplace jobs in NAICS 31-33 (field CNS05)' 'jobs' lodes 'Block sum by place.' $wacLimit
Add-Def wac_wholesale_jobs_2024 'Wholesale trade jobs (workplace)' 'Workplace jobs in NAICS 42 (CNS06)' 'jobs' lodes 'Block sum by place.' $wacLimit
Add-Def wac_retail_jobs_2024 'Retail trade jobs (workplace)' 'Workplace jobs in NAICS 44-45 (CNS07)' 'jobs' lodes 'Block sum by place.' $wacLimit
Add-Def wac_transwh_jobs_2024 'Transportation and warehousing jobs (workplace)' 'Workplace jobs in NAICS 48-49 (CNS08)' 'jobs' lodes 'Block sum by place.' $wacLimit
Add-Def wac_logistics_jobs_2024 'Logistics-related jobs (workplace)' 'Transportation and warehousing plus wholesale trade jobs (a project definition, not an official category)' 'jobs' lodes 'CNS08 + CNS06.' "$wacLimit Excludes logistics work classified in other sectors."
Add-Def wac_logistics_share_pct 'Logistics share of workplace jobs' 'Logistics-related jobs as a share of all workplace jobs' 'percent' lodes 'wac_logistics_jobs / wac_jobs.' $wacLimit
Add-Def wac_lq_logistics 'Logistics location quotient' "City logistics share of jobs divided by the same share across the study area's blocks in King, Pierce and Snohomish counties (1.0 = same as the region)" 'ratio' lodes 'Regional share computed from all blocks of the three counties.' "$wacLimit The reference is the three-county study area, not the nation."
Add-Def wac_lq_transwh 'Transportation and warehousing location quotient' 'Same as wac_lq_logistics for NAICS 48-49 only' 'ratio' lodes 'See wac_lq_logistics.' $wacLimit
Add-Def wac_jobs_per_sqmi 'Workplace job density' 'Workplace jobs per square mile of land' 'jobs per square mile' lodes 'wac_jobs_2024 / land_sqmi.' $wacLimit
Add-Def wac_transwh_jobs_per_sqmi 'Transportation and warehousing job density' 'NAICS 48-49 workplace jobs per square mile of land' 'jobs per square mile' lodes 'wac_transwh_jobs_2024 / land_sqmi.' $wacLimit
Add-Def wac_jobs_growth_pct_2019_2024 'Workplace job growth 2019-2024' 'Percent change in all workplace jobs' 'percent' lodes 'LODES 2019 and 2024 aggregated with the same (2020-block) crosswalk.' "$wacLimit Methodology and coverage can change between years."
Add-Def wac_transwh_growth_pct_2019_2024 'Transportation and warehousing job growth 2019-2024' 'Percent change in NAICS 48-49 workplace jobs' 'percent' lodes 'See above.' "$wacLimit Small bases give large percentages."
Add-Def wac_jobs_growth_pct_2014_2024 'Workplace job growth 2014-2024' 'Percent change in all workplace jobs' 'percent' lodes 'See above.' "$wacLimit"
Add-Def wac_transwh_growth_pct_2014_2024 'Transportation and warehousing job growth 2014-2024' 'Percent change in NAICS 48-49 workplace jobs' 'percent' lodes 'See above.' "$wacLimit Small bases give large percentages."

$truckLimit = 'Corridor classification describes freight importance, not capacity or congestion. Only the corridors WSDOT classifies are counted (state, county and city roads of the FGTS). Mileage is centerline length of both directions where WSDOT lists both.'
Add-Def truck_mi_total 'FGTS truck corridor mileage' 'Length of WSDOT FGTS segments inside the city, all classes' 'miles' wsdot 'Segments clipped to the city polygon, length measured in UTM 10N. 73 exact duplicate records removed.' $truckLimit
foreach ($c in 't1', 't2', 't3', 't4', 't5') {
    $n = $c.Substring(1)
    Add-Def "truck_mi_$c" "FGTS T-$n mileage" "FGTS T-$n corridor mileage inside the city (WSDOT freight tonnage class; T-1 and T-2 together are routes carrying more than 4 million tons annually, T-1 the highest tonnage)" 'miles' wsdot 'As truck_mi_total, by FGTSClass.' $truckLimit
}
Add-Def truck_mi_gap 'FGTS GAP mileage' 'Mileage classed GAP: segments previously classified T-1 or T-2 that lack truck volume data or tonnage estimates no older than June 2021 (WSDOT 2025 FGTS rule)' 'miles' wsdot 'As truck_mi_total, by FGTSClass.' $truckLimit
Add-Def truck_mi_nc 'FGTS unclassified mileage' 'Mileage classed NC (non-classified): county roads in the non-strategic classes (T-3 to T-5) that the counties had not validated at submission (WSDOT)' 'miles' wsdot 'FGTSClass empty, reported as NC.' $truckLimit
Add-Def truck_mi_t1t2 'T-1 and T-2 mileage' 'Combined mileage of the two highest tonnage classes' 'miles' wsdot 'truck_mi_t1 + truck_mi_t2.' $truckLimit
Add-Def truck_t1t2_share_pct 'T-1 and T-2 share of corridor mileage' 'Share of FGTS mileage that is T-1 or T-2' 'percent' wsdot 'truck_mi_t1t2 / truck_mi_total.' $truckLimit
Add-Def truck_t1t2_mi_per_sqmi 'T-1 and T-2 mileage per square mile' 'Major corridor density' 'miles per square mile' wsdot 'truck_mi_t1t2 / land_sqmi.' $truckLimit
Add-Def truck_aadt_mean_lw 'Truck AADT (length-weighted mean)' 'Average daily truck traffic over the city segments that have a TruckAADT value, weighted by length' 'trucks per day' wsdot 'Sum(length x TruckAADT) / sum(length) for segments with a value.' 'Counts come from different years and some segments have none; it is an average of segment values, NOT a freight volume. Segment tonnage is deliberately not summed.'
Add-Def truck_aadt_max 'Truck AADT (highest segment)' 'Largest TruckAADT value on any FGTS segment in the city' 'trucks per day' wsdot 'Maximum of segment values.' 'One segment, possibly an older count year.'
Add-Def econ_corridor_mi_total 'Truck Freight Economic Corridor mileage' 'Length of WSDOT Truck Freight Economic Corridors inside the city' 'miles' wsdot 'Segments clipped to the city polygon; length measured in UTM 10N.' 'The layer was published in 2021; corridors overlap the FGTS network, so it is NOT additive with truck_mi_total.'
Add-Def econ_corridor_mi_t1 'Economic corridor mileage, T-1' 'Corridors typed "T-1 freight corridors"' 'miles' wsdot 'By EconomicCorridorType.' 'See econ_corridor_mi_total.'
Add-Def econ_corridor_mi_t2 'Economic corridor mileage, T-2' 'Corridors typed "T-2 freight corridors"' 'miles' wsdot 'By EconomicCorridorType.' 'See econ_corridor_mi_total.'
Add-Def econ_corridor_mi_alt 'Economic corridor mileage, alternative routes' 'Corridors typed "Alternative Freight Routes"' 'miles' wsdot 'By EconomicCorridorType.' 'See econ_corridor_mi_total.'
Add-Def econ_corridor_mi_connector 'Economic corridor mileage, first/last-mile connectors' 'Corridors typed "First/Last Mile Connector Routes to T1/T2 Corridors"' 'miles' wsdot 'By EconomicCorridorType.' 'See econ_corridor_mi_total.'
Add-Def econ_corridor_mi_untyped 'Economic corridor mileage, no type' 'Segments with no corridor type in the source' 'miles' wsdot 'EconomicCorridorType empty.' 'Left as published.'
Add-Def rail_mi_total 'FGTS rail mileage' 'Length of WSDOT FGTS rail corridors inside the city' 'miles' wsdot 'Rail lines clipped to the city polygon (UTM 10N).' 'Shows rail line presence only; says nothing about terminals, sidings or capacity.'
Add-Def fac_port_count 'Ports' 'WSDOT freight intermodal facilities of type Port inside the city polygon' 'count' wsdot 'Point-in-polygon.' 'Location test uses the city polygon, so WSDOT can assign a facility to a different city than the polygon does (for example Paine Field).'
Add-Def fac_rail_count 'Rail intermodal facilities' 'Facilities of type Rail inside the city polygon' 'count' wsdot 'Point-in-polygon.' 'See fac_port_count.'
Add-Def fac_airport_count 'Cargo airports' 'Facilities of type Cargo Airport inside the city polygon' 'count' wsdot 'Point-in-polygon.' 'See fac_port_count.'
Add-Def fac_total_count 'Freight facilities' 'All WSDOT freight intermodal facilities inside the city polygon' 'count' wsdot 'Point-in-polygon.' 'The layer was published in 2019 and is not a warehouse inventory.'
Add-Def dist_nearest_facility_km 'Straight-line distance to nearest freight facility' 'Great-circle distance from the city centroid to the nearest intermodal facility' 'kilometers (straight line)' wsdot 'Haversine distance. NOT a truck route and NOT a travel time.' 'No road network routing was used.'
Add-Def dist_nearest_port_km 'Straight-line distance to nearest port' 'Great-circle distance from the city centroid to the nearest facility of type Port' 'kilometers (straight line)' wsdot 'Haversine distance. NOT a truck route and NOT a travel time.' 'No road network routing was used.'
Add-Def dist_nearest_t1t2_km 'Straight-line distance to nearest T-1/T-2 corridor' 'Shortest distance from the city centroid to any T-1 or T-2 segment' 'kilometers (straight line)' wsdot 'Point-to-line distance in UTM 10N. NOT a truck route and NOT a travel time.' 'The centroid may lie far from where a site would be; cities with corridors inside return small values.'
Add-Def mic_acres_in_city 'Manufacturing/Industrial Center area in city' 'Area of PSRC-designated Manufacturing/Industrial Centers inside the city' 'acres' psrc 'Polygon overlap by grid sampling (25 m cells in UTM 10N).' 'A regional planning designation, not zoning; it shows where the region intends industrial use. Does not show vacancy or suitability.'
Add-Def mic_share_of_land_pct 'Center share of city land' 'mic_acres_in_city as a share of land area' 'percent' psrc 'mic_acres_in_city / land area.' 'See mic_acres_in_city. Can slightly mix water with land.'
Add-Def mic_names 'Centers overlapping the city' 'Names of the PSRC centers that overlap the city by more than 1 acre' 'text' psrc 'Overlap test.' 'None.'
$zoneLimit = 'Zoning layers differ by city in vintage and in how parcels or right-of-way are mapped. Mapped zoning coverage is reported in zoning_mapped_coverage_pct. Industrial zoning does not mean land is vacant, available or suitable for a warehouse. Bellevue, Federal Way, Des Moines, Fife and Lakewood have no city layer in this project (mark: not available).'
Add-Def zoning_ind_acres 'Industrial-zoned land' 'Area zoned Industrial under the project crosswalk' 'acres' zone 'Zone polygons matched by documentation/zoning_crosswalk.csv; area in UTM 10N.' $zoneLimit
Add-Def zoning_indmixed_acres 'Industrial-mixed zoned land' 'Area in zones that allow industrial uses mixed with commercial or office uses' 'acres' zone 'As zoning_ind_acres, class Industrial-mixed.' $zoneLimit
Add-Def zoning_ind_share_pct 'Industrial share of mapped zoning' 'Industrial-zoned area as a share of the area the city layer maps' 'percent' zone 'zoning_ind_acres / area of all mapped zoning polygons.' "$zoneLimit Shares use the mapped area as denominator so parcel-based and zone-based layers are comparable."
Add-Def zoning_mapped_coverage_pct 'Mapped zoning coverage' 'Area of the zoning polygons as a share of the city polygon' 'percent' zone 'Area of polygons with centroid inside the city / city polygon area.' 'Below 100% where the layer omits right-of-way or the city polygon includes water.'
Add-Def zoning_source 'Zoning source' 'Whether a city zoning layer was used' 'text' zone 'See documentation.' 'None.'
$qLimit = 'COUNTY-LEVEL private-sector average annual pay for the city''s primary county; it is not specific to the city and not a lease or land cost. Industrial rent and land prices are unavailable in public data and are not estimated.'
Add-Def qcew_transwh_avg_pay 'Transportation and warehousing average annual pay (county)' 'Average annual pay per worker, private NAICS 48-49' 'US dollars per year' qcew 'avg_annual_pay from the county annual file (own_code 5).' $qLimit
Add-Def qcew_warehousing_avg_pay 'Warehousing and storage average annual pay (county)' 'Average annual pay per worker, private NAICS 493' 'US dollars per year' qcew 'avg_annual_pay from the county annual file (own_code 5).' $qLimit
Add-Def qcew_wholesale_avg_pay 'Wholesale trade average annual pay (county)' 'Average annual pay per worker, private NAICS 42' 'US dollars per year' qcew 'avg_annual_pay from the county annual file (own_code 5).' $qLimit
Add-Def qcew_all_avg_pay 'All-industry average annual pay (county)' 'Average annual pay per worker, all private industries' 'US dollars per year' qcew 'avg_annual_pay from the county annual file (own_code 5).' $qLimit

# ---------- Margin-of-error columns follow from their base columns ----------
$rows = New-Object System.Collections.ArrayList
$missing = @()
$downloadDate = $DownloadDate
foreach ($column in $columns) {
    $isMoe = $column.EndsWith('_moe')
    $baseId = if ($isMoe) { $column.Substring(0, $column.Length - 4) } else { $column }
    if (-not $def.Contains($baseId)) { $missing += $column; continue }
    $d = $def[$baseId]; $s = $src[$d.sourceKey]
    $name = $d.name; $definition = $d.definition; $limits = $d.limitations; $processing = $d.processing
    if ($isMoe) {
        $name = "$name, margin of error"
        $definition = "90 percent margin of error of the ACS estimate: $($d.definition)"
        $limits = 'Report the estimate together with this margin; a difference smaller than the combined margins is not statistically meaningful.'
    }
    $unit = $d.unit
    [void]$rows.Add([pscustomobject][ordered]@{
        indicator_id = $column; indicator_name = $name; definition = $definition; unit = $unit
        source = $s.source; source_url = $s.url; geography = $s.geography; reference_year = $s.year
        download_date = $(if ($d.sourceKey -eq 'zone') { $downloadDate } else { $downloadDate })
        processing_methodology = $processing; known_limitations = $limits
    })
}
if ($missing.Count -gt 0) { throw "Columns without a definition: $($missing -join ', ')" }
Save-Csv $rows "$DataFolder\data_dictionary.csv"
[IO.File]::WriteAllText("$DataFolder\data_dictionary.json", ($rows | ConvertTo-Json -Depth 4))
Write-Host "Data dictionary: $($rows.Count) indicators documented."
