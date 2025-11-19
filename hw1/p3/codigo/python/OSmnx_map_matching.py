import osmnx as ox
import pandas as pd
import geopandas as gpd
import matplotlib.pyplot as plt
from shapely.geometry import Point
import time

if __name__ == "__main__":
    # === 1. Carregar dados GPS ===
    print("=== Carregando dados GPS ===")
    df = pd.read_csv("taxi_data_subset.csv")
    print(f"✓ {len(df)} pontos GPS carregados")

    # === 2. Carregar rede viária do OSM ===
    print("\n=== Carregando rede viária do OSM ===")
    G = ox.graph_from_place("Rome, Italy", network_type='drive')
    G_proj = ox.project_graph(G)
    nodes_proj, gdf_edges = ox.graph_to_gdfs(G_proj, nodes=True, edges=True)
    gdf_edges = gdf_edges.reset_index()
    print(f"✓ Rede carregada: {len(gdf_edges)} arestas")
    
    # === 3. Converter pontos GPS para o CRS projetado ===
    print("\n=== Convertendo pontos GPS ===")
    gps_points = gpd.GeoDataFrame(
        df,
        geometry=gpd.points_from_xy(df['Longitude'], df['Latitude']),
        crs='EPSG:4326'
    ).to_crs(gdf_edges.crs)
    
    X = gps_points.geometry.x.values
    Y = gps_points.geometry.y.values

    # === 4. Encontrar arestas mais próximas ===
    print("\n=== Encontrando arestas mais próximas ===")
    start_time = time.time()
    
    nearest_edges, distances = ox.distance.nearest_edges(G_proj, X, Y, return_dist=True)
    
    elapsed = time.time() - start_time
    print(f"Tempo: {elapsed:.2f} segundos")

    # === 5. Criar DataFrame com resultados ===
    matched_geometric = gps_points.copy()
    matched_geometric["nearest_edge"] = list(nearest_edges)
    matched_geometric["distance_m"] = distances
    
    # === 6. Filtrar pontos com distância <= 100 m ===
    MAX_DIST = 100
    filtered_mask = matched_geometric["distance_m"] <= MAX_DIST
    filtered_count = filtered_mask.sum()
    total_count = len(matched_geometric)
    
    matched_geometric = matched_geometric.loc[filtered_mask].reset_index(drop=True)
    
    print(f"\n=== Filtro de Distância ===")
    print(f"Pontos totais: {total_count}")
    print(f"Pontos mantidos (<= {MAX_DIST} m): {filtered_count} ({filtered_count/total_count*100:.1f}%)")
    print(f"Pontos removidos: {total_count - filtered_count}")

    # === 7. Pré-calcular geometrias de arestas ===
    edge_geom_dict = {
        (row.u, row.v, row.key): row.geometry 
        for _, row in gdf_edges.iterrows()
    }

    # === 8. Calcular pontos projetados nas arestas ===
    print("\n=== Calculando pontos projetados ===")
    matched_points = []
    original_points = []
    
    for idx, row in matched_geometric.iterrows():
        p = row.geometry
        edge = row["nearest_edge"]
        geom = edge_geom_dict[edge]
        
        # Projetar ponto na aresta
        matched_pt = geom.interpolate(geom.project(p))
        matched_points.append(matched_pt)
        original_points.append(p)
    
    matched_geometric["matched_point"] = matched_points
    matched_geometric["original_point"] = original_points

    # === 9. Estatísticas ===
    print("\n=== Estatísticas ===")
    print(f"Distância média: {matched_geometric['distance_m'].mean():.2f} m")
    print(f"Distância máxima: {matched_geometric['distance_m'].max():.2f} m")
    print(f"Distância mínima: {matched_geometric['distance_m'].min():.2f} m")
    print(f"Desvio padrão: {matched_geometric['distance_m'].std():.2f} m")

    # === 10. Salvar resultados ===
    print("\n=== Salvando resultados ===")
    
    # Criar GeoDataFrame com matched_point como geometria
    result_gdf = gpd.GeoDataFrame(
        matched_geometric.drop(columns=['geometry', 'original_point', 'matched_point']),
        geometry=[pt for pt in matched_points],
        crs=gdf_edges.crs
    )
    
    # Converter para WGS84 (EPSG:4326)
    result_gdf = result_gdf.to_crs(epsg=4326)
    
    # Salvar GeoJSON
    result_gdf.to_file("map_matched_geometric.geojson", driver="GeoJSON")
    print("✓ Salvo: map_matched_geometric.geojson")

    # === 11. Visualização ===
    print("\n=== Gerando visualização ===")
    fig, ax = plt.subplots(figsize=(15, 10))
    
    # Plotar rede viária
    gdf_edges.plot(ax=ax, color="lightgray", linewidth=0.5, alpha=0.5)
    
    # Plotar pontos GPS originais
    matched_geometric.set_geometry("original_point").plot(
        ax=ax, color="red", markersize=20, label="GPS Original", alpha=0.6, zorder=5
    )
    
    # Plotar pontos matched
    matched_geometric.set_geometry("matched_point").plot(
        ax=ax, color="blue", markersize=10, label="Matched (Geometric)", zorder=6
    )

    # Conectar primeiros 100 pontos
    subset = matched_geometric.head(100)
    for _, row in subset.iterrows():
        ax.plot(
            [row["original_point"].x, row["matched_point"].x],
            [row["original_point"].y, row["matched_point"].y],
            "g--", linewidth=0.5, alpha=0.3
        )

    plt.legend(fontsize=12)
    plt.title("Map-Matching Results", fontsize=16)
    plt.tight_layout()
    plt.savefig("map_matching_visualization.png", dpi=300, bbox_inches="tight")
    print("✓ Salvo: map_matching_visualization.png")
    plt.show()

    print("\n=== Concluído! ===")
    print(f"Total de pontos processados: {len(matched_geometric)}")
    print(f"Taxa de sucesso: {len(matched_geometric)/total_count*100:.1f}%")