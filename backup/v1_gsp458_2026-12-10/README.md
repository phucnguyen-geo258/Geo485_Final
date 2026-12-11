# Puget Sound Supply Chain and Logistics Analysis

GEOG 458 final project. A web map of truck freight corridors, freight intermodal
facilities and economic activity in **Seattle, Tacoma, Kent, Renton and Tukwila**
(King and Pierce counties, Washington).

Built with HTML, CSS, JavaScript, Mapbox GL JS, D3.js, GeoJSON and CSV.

## How to run it

1. Open `index.html` and replace `YOUR_MAPBOX_PUBLIC_TOKEN` with your own **public**
   token (it starts with `pk.`). Without a token the charts work but the map does not.
2. Serve the folder with a local web server, for example the VS Code **Live Server**
   extension. Opening the file by double-clicking will not load the data.
3. An internet connection is needed for Mapbox and D3.

## Folder layout

| Path | Contents |
|---|---|
| `index.html` | The whole dashboard (HTML, CSS, JavaScript) |
| `data/` | Processed files that the web page reads |
| `raw_data/` | Original downloads, unchanged, plus `download_log.csv` (URL, date, SHA-256) |
| `scripts/` | The two PowerShell scripts that download and process the data |
| `previous_version/` | Copy of the earlier draft (not used; safe to delete) |

## Data sources

Downloaded December 10, 2026. Exact request URLs are in `raw_data/download_log.csv`.

| Output file | Source | Data year | Features |
|---|---|---|---|
| `cities.geojson` | [Census TIGERweb, Incorporated Places (layer 4)](https://tigerweb.geo.census.gov/arcgis/rest/services/TIGERweb/Places_CouSub_ConCity_SubMCD/MapServer/4) | January 1, 2026 limits | 5 |
| `freight.geojson` | [WSDOT FGTS Truck Corridors (layer 0)](https://data.wsdot.wa.gov/arcgis/rest/services/Shared/FreightSystemData/FeatureServer/0) | 2025 FGTS, published 2026-04-20 | 6,657 |
| `economic_corridors.geojson` | [WSDOT Truck Freight Economic Corridors (layer 4)](https://data.wsdot.wa.gov/arcgis/rest/services/Shared/FreightSystemData/FeatureServer/4) | Published 2021-12-31 | 1,627 |
| `facilities.geojson` | [WSDOT Freight Intermodal Facilities (layer 3)](https://data.wsdot.wa.gov/arcgis/rest/services/Shared/FreightSystemData/FeatureServer/3) | Published 2019-12-31 | 11 |
| `economic_data.csv`: population | [Census TIGERweb 2020, places (layer 26, field POP100)](https://tigerweb.geo.census.gov/arcgis/rest/services/TIGERweb/tigerWMS_Census2020/MapServer/26) | 2020 Census | 5 rows |
| `economic_data.csv`: retail sales | [2022 Economic Census, EC2244BASIC.zip](https://www2.census.gov/programs-surveys/economic-census/data/2022/sector44/EC2244BASIC.zip) | 2022 | NAICS 44-45 |
| `economic_data.csv`: transportation and warehousing | [2022 Economic Census, EC2248BASIC.zip](https://www2.census.gov/programs-surveys/economic-census/data/2022/sector48/EC2248BASIC.zip) | 2022 | NAICS 48-49 |

County outlines for the study area come from
[TIGERweb State_County (layer 1)](https://tigerweb.geo.census.gov/arcgis/rest/services/TIGERweb/State_County/MapServer/1).

## Processing steps

Run from the project folder in PowerShell:

```powershell
.\scripts\1_download_data.ps1
.\scripts\2_process_data.ps1
```

The first script skips files already in `raw_data/`, so running it again does not
change the originals. If Windows blocks scripts on your computer, the data files in
`data/` are already built and nothing needs to be run.

1. **Study area.** Corridor layers were requested with `CountyName IN ('King','Pierce')`,
   1,000 features per page. Facilities were downloaded statewide (31) and kept only if
   the point falls inside the King or Pierce county polygon (11). City polygons were
   selected by name within Washington.
2. **Coordinate system.** All services were asked for `outSR=4326` (WGS 84,
   longitude/latitude), which is the GeoJSON default.
3. **Simplifying.** Unused attributes were dropped, fields renamed, and coordinates
   rounded (6 decimals for cities and facilities, 5 for lines, about 1 metre).
   No vertices were removed.
4. **Economic table.** Rows were matched by Census place code. Values are copied as
   published; money is in **thousands of dollars**. Land area is `AREALAND` converted
   to square miles.
5. **Join.** The web page joins the CSV to the city polygons by city name.

## Map design

- City shading uses four manual classes per indicator, chosen to tell five cities apart.
- Freight lines are classed by `FGTSClass` (annual truck tonnage): T-1 over 10 million
  tons, T-2 4 to 10 million, T-3 300,000 to 4 million, T-4 100,000 to 300,000, T-5 at
  least 20,000 tons in 60 days. `GAP` marks former T-1/T-2 segments whose data are too
  old to qualify; `NC` is not classified.
- Economic corridors are classed by `EconomicCorridorType` and are off by default.

## Checks performed

- All GeoJSON files contain geometry; coordinates fall within longitude -122.80 to
  -121.09 and latitude 46.74 to 47.78.
- Feature counts match the service counts for the same query.
- City names match exactly between `cities.geojson` and `economic_data.csv`.
- All 15 population, retail and transportation values match the values collected
  earlier from Census QuickFacts.
- Charts and the missing-token message were checked on the real page. Map layers,
  pop-ups, toggles, dropdown and zoom were checked with **MapLibre GL standing in for
  Mapbox** on a blank background. **The Mapbox basemap itself has not been tested**
  because no token was available.

## Known limitations

- City totals show economic activity inside city limits. They are not freight volumes,
  and they do not identify suitable warehouse sites (no zoning, land cost, travel time
  or customer data).
- Population is from 2020 and economic values are from 2022. City limits are from 2026.
- Large retail totals can reflect where companies report sales, including online
  sales, not only local shopping.
- City limits include some water areas.
- The corridor layers cover all of King and Pierce counties, not only the five cities.
- 34 statewide FGTS truck segments have no county name in the source, so any of them
  that lie in King or Pierce are missing from `freight.geojson`.
- The three WSDOT layers were published in different years.
- Source quality issues, left as published:
  - Truck data years range from 1977 to 2025, 1,055 segments have none, and one says 3035.
  - 126 economic corridor segments have no corridor type.
  - Facility names include typos ("Faciolity", "King Conty"); some owners are blank.
  - Statewide, "Spokane International Airport" is labelled as King County (it is
    excluded here because facilities were filtered by location).

## Publishing with GitHub Pages (do this yourself when ready)

Commit the folder, push to `main`, then choose Settings > Pages > Deploy from a branch
> main / root. All data paths are relative. Use only a public `pk.` token and add a URL
restriction to it in your Mapbox account.
