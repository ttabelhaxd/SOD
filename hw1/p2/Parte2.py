import time
import osmnx as ox
from shapely.geometry import Point
import geopandas as gpd
import pandas as pd
from sqlalchemy import create_engine
import numpy as np
from shapely.ops import nearest_points



def geometric_map_matching(gps_points, edges, max_distance=500):

    start_time = time.time()
    
    # Reprojetar para sistema métrico (Web Mercator) para cálculos precisos
    print("   Reprojetando para EPSG:3857 (metros)...")
    edges_m = edges.to_crs(epsg=3857)
    gps_m = gps_points.to_crs(epsg=3857)
    
    # Criar índice espacial para otimizar buscas
    print("   Criando índice espacial...")
    edges_sindex = edges_m.sindex
    
    # Função para colar um ponto à estrada mais próxima
    def snap_to_road(point, point_idx):
        # Buscar segmentos próximos usando índice espacial
        # Criar buffer pequeno para busca inicial
        search_buffer = point.buffer(max_distance * 2)
        possible_matches_idx = list(edges_sindex.intersection(search_buffer.bounds))
        
        if not possible_matches_idx:
            return None, None, np.inf
        
        possible_matches = edges_m.iloc[possible_matches_idx]
        
        # Calcular distâncias reais
        distances = possible_matches.geometry.distance(point)
        nearest_idx = distances.idxmin()
        min_distance = distances.min()
        
        # Se muito longe, não fazer match
        if min_distance > max_distance:
            return None, None, min_distance
        
        # Obter linha mais próxima
        nearest_line = edges_m.loc[nearest_idx, "geometry"]
        
        # Calcular ponto projetado (perpendicular) na linha
        snapped_point = nearest_points(point, nearest_line)[1]
        
        return snapped_point, nearest_idx, min_distance
    
    # Aplicar map-matching a todos os pontos
    print(f"   Processando {len(gps_m)} pontos GPS...")
    
    snapped_geoms = []
    matched_edges = []
    distances = []
    
    for idx, row in gps_m.iterrows():
        snapped, edge_idx, dist = snap_to_road(row.geometry, idx)
        snapped_geoms.append(snapped)
        matched_edges.append(edge_idx)
        distances.append(dist)
        
        if (idx + 1) % 1000 == 0:
            print(f"      Processados {idx + 1}/{len(gps_m)} pontos...")
    
    # Adicionar resultados ao GeoDataFrame
    gps_m['snapped_geom'] = snapped_geoms
    gps_m['matched_edge'] = matched_edges
    gps_m['distance_m'] = distances
    
    #Filtrar pontos que fizeram match
    matched = gps_m[gps_m['snapped_geom'].notna()].copy()
    
    # Remover coluna de geometria original antes de set_geometry
    if 'geometry' in matched.columns:
        matched = matched.drop(columns=['geometry'])
    
    # Definir snapped_geom como geometria ativa e definir CRS
    matched = gpd.GeoDataFrame(
        matched, 
        geometry='snapped_geom',
        crs='EPSG:3857'  # Definir CRS explicitamente
    )
    
    # Converter de volta para WGS84
    matched = matched.to_crs(epsg=4326)
    elapsed = time.time() - start_time

    print(f"   Tempo de execução: {elapsed:.2f} segundos")
    print(f"   Distância média: {matched['distance_m'].mean():.2f}m")
    print(f"   Distância mediana: {matched['distance_m'].median():.2f}m")
    print(f"   Distância máxima: {matched['distance_m'].max():.2f}m")
    
    return matched, elapsed

G = ox.graph_from_place("Rome, Italy")

nodes, edges = ox.graph_to_gdfs(G, nodes=True, edges=True)

edges.to_file("rome_edges.geojson", driver="GeoJSON")
nodes.to_file("rome_nodes.geojson", driver="GeoJSON")

gps_point = Point(12.4924, 41.8902)  # lon, lat



df = pd.read_csv("taxi_data_subset.csv")

gps_points = gpd.GeoDataFrame(df, geometry=gpd.points_from_xy(df.Latitude, df.Longitude), crs="EPSG:4326")

matched_points, exec_time = geometric_map_matching(gps_points, edges)
matched_points.to_file(f"rome_taxi_snapped_basic.geojson", driver="GeoJSON")

