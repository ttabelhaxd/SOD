import pandas as pd
from sqlalchemy import create_engine
from sqlalchemy.engine.url import URL
import geopandas as gpd

import osmnx as ox
# Method 1: Extract by place name
place_name = "Rome, Italy"
G = ox.graph_from_place(place_name, network_type='drive')
# Convert to GeoDataFrames for PostGIS
nodes, edges = ox.graph_to_gdfs(G, nodes=True, edges=True)
# Export for QGIS and PostgreSQL
edges.to_file("rome_edges.geojson", driver="GeoJSON")
nodes.to_file("rome_nodes.geojson", driver="GeoJSON")