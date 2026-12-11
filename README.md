# Puget Sound Logistics Intelligence

Regional Supply Chain & Location Analytics. Version 2.0 of a GEOG 458 web mapping project.

A single-page web application that compares 15 cities in King, Pierce and Snohomish counties, Washington on market demand, workforce, freight infrastructure and industrial land, and screens them with a transparent multi-criteria model. Everything is built from public data; missing values are shown as missing, never as zero.

Built with HTML, CSS, JavaScript, Mapbox GL JS, D3.js, GeoJSON and CSV. The data pipeline is written in PowerShell (see "Python note" below).

![Overview](documentation/screenshots/after_1_overview.jpg)

## Pages

| Page | What it answers |
|---|---|
| Regional Overview | Regional totals, a choropleth for any of 47 indicators, top-city ranking, observations generated from the data |
| City Comparison | Pick 2 to 5 cities: side-by-side table with ACS margins of error, indexed grouped bars, market size vs. corridor frontage, sortable ranking of all cities, CSV export |
| Freight Network | FGTS truck classes (class or truck-traffic view), rail, ports, rail terminals, cargo airports, corridor mileage by city, facilities by city, regional cargo trend |
| Site Selection | Weighted screening model with four scenarios, editable weights, factor breakdown and reasons per city, data coverage, weight sensitivity, suitability map |
| Data & Methodology | Dataset inventory, workflow, scoring formulas, missing-data report, limitations, indicator dictionary, downloads |

## How to run it

1. Open `index.html`. The public Mapbox token (`pk.`) from the first version is already in `MAPBOX_TOKEN` (section 3 of the script). To use another token, replace it there. Never use a secret (`sk.`) token in a web page.
2. Serve the folder with a local web server. Either:
   - VS Code **Live Server** (right-click `index.html`, "Open with Live Server"; the project is set to port 5501), or
   - the included server: `powershell -ExecutionPolicy Bypass -File scripts\serve.ps1` then open http://localhost:8123/
3. An internet connection is needed for Mapbox, D3 and the Inter font. Opening the file by double-clicking will not load the data (browser security).

All paths are relative, so the folder works unchanged on GitHub Pages. Nothing has been committed or published.

## Folder layout

| Path | Contents |
|---|---|
| `index.html` | The whole application: CSS, HTML, configuration, data loading, map, charts, pages, scoring model, events |
| `data/` | Web-ready outputs (GeoJSON in EPSG:4326, CSV, data dictionary, summary) |
| `raw_data/v2/` | Original downloads of version 2, never edited, with `download_log.csv` (URL, date, size, SHA-256) |
| `raw_data/census`, `raw_data/wsdot` | Original downloads of version 1 |
| `scripts/` | Pipeline: `01_download_data.ps1`, `02_process_data.ps1`, `02b_build_data_dictionary.ps1`, `03_validate_data.ps1`, helpers `lib.ps1` and `GeoTools.cs`, test server `serve.ps1` |
| `documentation/` | `validation_report.md`, `zoning_crosswalk.csv`, `screenshots/` |
| `backup/v1_gsp458_2026-12-10/` | The working version 1 (page, data, scripts, README), kept intact |
| `previous_version/` | The first draft that existed before version 1 |

## Data sources

| Dataset | Publisher | Year |
|---|---|---|
| City and county boundaries | Census TIGERweb | 2026 boundaries |
| Population, households, income, labor force, commute (with margins of error) | Census ACS 5-year, bulk table files | 2020-2024 |
| Population estimates, growth | Census Population Estimates, sub-county, vintage 2025 | 2020-2025 |
| Establishments, employees, payroll, sales (retail, wholesale, transportation and warehousing) | Census Economic Census | 2022 |
| Workplace jobs by sector, growth | Census LEHD LODES 8 (WAC and crosswalk) | 2014, 2019, 2024 |
| Truck freight corridors, rail, economic corridors, intermodal facilities | WSDOT FreightSystemData FeatureServer (layers 0, 1, 4, 3), paged ArcGIS REST requests | FGTS 2025; others as published |
| Manufacturing/Industrial Centers | Puget Sound Regional Council | as published |
| Industrial zoning (10 cities) | Each city's own ArcGIS service, through `documentation/zoning_crosswalk.csv` | as published |
| County wages by industry | BLS QCEW annual averages | 2024 |
| Regional container cargo | Northwest Seaport Alliance historical cargo statistics | 2015-2026 (2026 partial) |

Exact URLs are in `raw_data/v2/download_log.csv`, in the in-app Data & Methodology page and in `data/data_dictionary.csv` (one row per indicator with definition, unit, source, URL, geography, reference year, download date, method and known limitations).

## Processing steps

1. Download (ArcGIS REST requests are paged and ordered by the layer's own object-id field), store untouched in `raw_data/v2`.
2. Clean: GEOID and name checks; Census annotation codes treated as missing; 73 exact-duplicate FGTS records removed.
3. Measure in NAD83 / UTM zone 10N (EPSG:26910). FGTS length measured this way agrees with WSDOT's length field within 0.1%.
4. Spatial analysis: lines clipped to city polygons (mileage by class), polygon overlap by grid sampling (zoning, industrial centers), point-in-polygon for facilities, straight-line distances from city centroids.
5. Join on the Census place GEOID. Economic Census place-county rows are summed for cities in two counties (Auburn, about 95% King and 5% Pierce); if any part is suppressed the city value is marked suppressed.
6. Derive per-resident, density, share, location quotient (LQ) and growth measures; propagate ACS margins of error with Census formulas.
7. Export web GeoJSON in EPSG:4326, simplified (Douglas-Peucker) and rounded; write the dictionary and a per-city coverage table (`data_coverage.csv`).
8. Validate (`scripts/03_validate_data.ps1`): 39 automated checks, report in `documentation/validation_report.md`.

To rebuild everything, run the four scripts in order from the project folder (`01_download_data.ps1` skips files that already exist). Windows PowerShell 5.1 is enough; nothing needs installing.

### Python note

The request asked for Python where practical. Python was not installed on the build computer and software could not be installed, so the pipeline uses PowerShell with a small C# helper compiled in memory (`scripts/GeoTools.cs`). The steps map directly to geopandas/pandas operations if you want to port them.

## Site-selection model

Five factors with default weights: transportation accessibility 35%, market demand 25%, industrial land 20%, labor 10%, operating cost 10%. Each sub-indicator is min-max scaled across the 15 cities (log10 first for size counts), inverted where lower is better, averaged within the factor, then combined with the weights (rescaled to 100%). Presets: balanced distribution, e-commerce fulfillment, import and export logistics, cost-efficient distribution.

A full score and rank are shown only when all five factors have data. Bellevue, Federal Way, Des Moines, Fife and Lakewood have no industrial-zoning data, so they appear in a separate, clearly labeled partial-data list and are not ranked against the others. It is a screening tool for choosing where to look further, not a site recommendation. Distances are straight lines, not truck routes or travel times.

## Validation results

39 of 39 checks pass (`documentation/validation_report.md`). Values re-derived independently from the raw files: ACS population, income, households and margins of error; population estimates; 45 Economic Census values; LODES jobs for Seattle and Tacoma recomputed from the block-level file; NWSA annual totals (within 0.01%); FGTS length. Other checks: all GeoJSON files have features and lie inside the study box, GEOIDs and names match across files, mileage by class adds up to the total, no missing value was filled with a number, and every CSV column is in the dictionary.

## Known limitations and missing data

- **Manufacturing from the Economic Census** is not published at place level in the 2022 release, so those indicators are empty for all 15 cities. LODES manufacturing jobs are used instead.
- **Industrial zoning** exists for 10 cities (Seattle, Tacoma, Kent, Renton, Tukwila, Auburn, SeaTac, Sumner, Puyallup, Everett). No official zoning service for Bellevue, Federal Way, Des Moines, Fife or Lakewood (Washington) was found; services found under the name "Lakewood" were other states and were not used. Industrial zoning does not mean land is vacant, available or suitable.
- **No warehouse inventory and no industrial lease or land-price data** were found in public sources. No warehouse layer is drawn; the cost factor is a county-level warehousing wage proxy only (labor cost, not lease cost).
- **Industrial parcels and assessor data** were not collected.
- **FGTS**: about half of the segments have no truck count or tonnage; some data years are invalid (one reads 3035; the pop-up flags it). Tonnage is per segment and is never summed into a city total. The T-1/T-2 definition (more than 4 million tons a year) is quoted from the WSDOT layer description; the thresholds for lower classes are not stated and are not shown. The version 1 legend listed tonnage ranges for T-1 to T-5 that were not confirmed by the layer documentation and have been removed.
- **Rail** lines are whole WSDOT segments that touch the study counties, so some run beyond them.
- **Facilities** are the 2019 WSDOT intermodal list. Paine Field lies outside the Everett boundary and counts for no city. Facility names are as published (including spelling).
- **Cargo** is Seattle and Tacoma harbors combined (Northwest Seaport Alliance) and is not split between cities. The workbook's monthly values differ slightly from its own annual total (largest gap 186 TEU, 0.005%). 2026 is a partial year and is left out of trends.
- **Cities in two counties**: county-level data (wages) use the primary county.
- **Mixed reference years**: shown per value in pop-ups, tables and the dictionary.
- **Truck GeoJSON** is 4.4 MB. It loads quickly on a normal connection and is compressed on GitHub Pages; reduce the properties kept in `02_process_data.ps1` if you need it smaller.

## Testing

See "Validation results" above for the data. The application was exercised in the Browser pane against the real Mapbox basemap on a local server: all five tabs, layer toggles, freight class and traffic views, facility filters, popups for cities, truck segments and facilities, city search, chart-to-map selection, 2 to 5 city selection limits, comparison CSV exports, ranking sort, all four scenarios, weight rescaling and zero-weight handling, the partial-data behavior, the methodology downloads (14 files return 200), and layout at 1280 pixels (all pages), 768 pixels (overview only) and 375 pixels (all pages, no page-level horizontal scrolling). No JavaScript errors were logged. Not tested: browsers other than the Browser pane, touch gestures, printing, and a live GitHub Pages deployment (paths are relative and file-name case matches).
