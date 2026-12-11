# Data validation report

Run on 2026-12-11 by scripts/03_validate_data.ps1: **39 of 39 checks passed.**

| Group | Check | Result | Detail |
|---|---|---|---|
| geo | cities has features | PASS | 15 features |
| geo | cities is EPSG:4326 (lon/lat) inside the study area | PASS | 0 features outside the box, 0 without geometry |
| geo | cities file size under 6 MB | PASS | 0.09 MB |
| geo | freight_truck has features | PASS | 9918 features |
| geo | freight_truck is EPSG:4326 (lon/lat) inside the study area | PASS | 0 features outside the box, 0 without geometry |
| geo | freight_truck file size under 6 MB | PASS | 4.39 MB |
| geo | freight_economic_corridors has features | PASS | 1974 features |
| geo | freight_economic_corridors is EPSG:4326 (lon/lat) inside the study area | PASS | 0 features outside the box, 0 without geometry |
| geo | freight_economic_corridors file size under 6 MB | PASS | 0.92 MB |
| geo | freight_rail has features | PASS | 32 features |
| geo | freight_rail is EPSG:4326 (lon/lat) inside the study area | PASS | 0 features outside the box, 0 without geometry |
| geo | freight_rail file size under 6 MB | PASS | 0.08 MB |
| geo | freight_facilities has features | PASS | 13 features |
| geo | freight_facilities is EPSG:4326 (lon/lat) inside the study area | PASS | 0 features outside the box, 0 without geometry |
| geo | freight_facilities file size under 6 MB | PASS | 0.00 MB |
| geo | industrial_centers has features | PASS | 9 features |
| geo | industrial_centers is EPSG:4326 (lon/lat) inside the study area | PASS | 0 features outside the box, 0 without geometry |
| geo | industrial_centers file size under 6 MB | PASS | 0.03 MB |
| geo | industrial_zoning has features | PASS | 823 features |
| geo | industrial_zoning is EPSG:4326 (lon/lat) inside the study area | PASS | 0 features outside the box, 0 without geometry |
| geo | industrial_zoning file size under 6 MB | PASS | 0.38 MB |
| keys | cities.geojson has 15 unique GEOIDs | PASS |  |
| keys | GEOIDs in GeoJSON and CSV are the same set | PASS |  |
| keys | City names match between GeoJSON and CSV for every GEOID | PASS |  |
| keys | GEOIDs equal the study-city list in lib.ps1 | PASS |  |
| keys | No duplicate city rows | PASS |  |
| source | ACS population, income, households and margins of error equal the raw 2020-2024 table values (15 cities) | PASS |  |
| source | Vintage 2025 population estimates equal sub-est2025.csv | PASS |  |
| source | Economic Census 2022 retail sales, transportation and warehousing sales and wholesale employment equal the raw files (45 values) | PASS |  |
| source | LODES 2024 workplace jobs for Seattle and Tacoma equal an independent re-aggregation | PASS | Seattle 644,339, Tacoma 128,893 |
| source | NWSA monthly TEU sums match the workbook annual total row within 0.01% (complete years) | PASS | largest difference 186 TEU = 0.0050% (an inconsistency inside the NWSA workbook itself) |
| source | FGTS length measured in UTM 10N is within 1% of the WSDOT Length field | PASS | 4,064.6 vs 4,067.3 miles |
| consistency | Truck mileage by class adds up to the city total | PASS |  |
| consistency | T1+T2 mileage never exceeds total mileage | PASS |  |
| consistency | Sector jobs never exceed total workplace jobs | PASS |  |
| consistency | Population and land area are positive | PASS |  |
| consistency | No value marked ok is empty in city_indicators.csv | PASS |  |
| consistency | No missing value was filled with a number (zero or otherwise) | PASS |  |
| consistency | Every column of city_indicators.csv is described in data_dictionary.csv | PASS |  |
