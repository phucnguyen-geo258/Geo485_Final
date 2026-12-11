# Puget Sound Supply Chain and Logistics
GEOG 458 web mapping project. Open in VS Code, replace YOUR_MAPBOX_PUBLIC_TOKEN in main.js with your own public Mapbox token, and open index.html with Live Server. Internet is required for Mapbox and D3.

## Data
The CSV includes previously collected Census QuickFacts observations and source links. City points are approximate reference coordinates. The GeoJSON is generated from these coordinates; it is not a boundary file. Economic data are 2022, population is 2020.

## Freight layer
Open the official WSDOT service https://data.wsdot.wa.gov/arcgis/rest/services/Shared/FreightSystemData/FeatureServer/0 in QGIS using an ArcGIS Feature Server connection (use the URL without /0 for the connection). Filter/clip to the study area, then Export > Save Features As > GeoJSON, CRS EPSG:4326, save as data/freight.geojson. Reload the page. No freight file is bundled because the download could not be completed in the creation environment.

## Publication
Create a GitHub repository, commit these files, push to main, then enable Settings > Pages > Deploy from a branch > main / root. Use a public Mapbox token only, not a secret token. Add appropriate URL restrictions to the public token in Mapbox.

## Limitations
The dashboard compares observed city-level economic activity; it does not identify parcel-level warehouse suitability. It does not include zoning, lease costs, truck travel times or customer orders. The map and external CDN dependencies require browser testing after setting the token.
