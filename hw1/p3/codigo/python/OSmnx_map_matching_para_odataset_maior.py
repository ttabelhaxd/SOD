import osmnx as ox
import pandas as pd
import geopandas as gpd
import matplotlib.pyplot as plt
from shapely import wkt
import re
import time

if __name__ == "__main__":
    # === 1. Carregar dados GPS ===
    print("=== Carregando dados GPS ===")
    df = pd.read_csv("subset_Million.csv", sep=';', header=None, names=['id', 'timestamp', 'geom_wkt'])
    print(f"✓ {len(df)} pontos GPS carregados")

    # === 2. Converter coluna WKT para coordenadas ===
    def parse_wkt_point(wkt_str):
        # Exemplo: "POINT(41.8836718276551 12.4877775603346)"
        match = re.match(r"POINT\(([-\d\.]+) ([-\d\.]+)\)", wkt_str)
        if match:
            lat = float(match.group(1))
            lon = float(match.group(2))
            # ⚠️ Corrigir a inversão: WKT tem lat lon, mas queremos lon lat
            return lon, lat
        else:
            return None, None

    df['Longitude'], df['Latitude'] = zip(*df['geom_wkt'].map(parse_wkt_point))

    # Verifica amostra
    print(df.head())

    # === 3. Carregar rede viária do OSM ===
    print("\n=== Carregando rede viária do OSM ===")
    G = ox.graph_from_place("Rome, Italy", network_type='drive')
    G_proj = ox.project_graph(G)
    nodes_proj, gdf_edges = ox.graph_to_gdfs(G_proj, nodes=True, edges=True)
    gdf_edges = gdf_edges.reset_index()
    print(f"✓ Rede carregada: {len(gdf_edges)} arestas")

    # === 4. Converter pontos GPS para o CRS da rede ===
    print("\n=== Convertendo pontos GPS ===")
    gps_points = gpd.GeoDataFrame(
        df,
        geometry=gpd.points_from_xy(df['Longitude'], df['Latitude']),
        crs='EPSG:4326'
    ).to_crs(gdf_edges.crs)

    X = gps_points.geometry.x.values
    Y = gps_points.geometry.y.values

    # === 5. Encontrar arestas mais próximas ===
    print("\n=== Encontrando arestas mais próximas ===")
    start_time = time.time()

    nearest_edges, distances = ox.distance.nearest_edges(G_proj, X, Y, return_dist=True)

    elapsed = time.time() - start_time
    print(f"Tempo: {elapsed:.2f} segundos")

    # === 6. Criar DataFrame com resultados ===
    matched_geometric = gps_points.copy()
    matched_geometric["nearest_edge"] = list(nearest_edges)
    matched_geometric["distance_m"] = distances

    # === 7. Filtrar pontos com distância <= 100 m ===
    MAX_DIST = 100
    filtered_mask = matched_geometric["distance_m"] <= MAX_DIST
    filtered_count = filtered_mask.sum()
    total_count = len(matched_geometric)

    matched_geometric = matched_geometric.loc[filtered_mask].reset_index(drop=True)

    print(f"\n=== Filtro de Distância ===")
    print(f"Pontos totais: {total_count}")
    print(f"Pontos mantidos (<= {MAX_DIST} m): {filtered_count} ({filtered_count/total_count*100:.1f}%)")
    print(f"Pontos removidos: {total_count - filtered_count}")

    # === 8. Pré-calcular geometrias de arestas ===
    edge_geom_dict = {(row.u, row.v, row.key): row.geometry for _, row in gdf_edges.iterrows()}

    # === 9. Calcular pontos projetados nas arestas ===
    print("\n=== Calculando pontos projetados ===")
    matched_points = []

    for idx, row in matched_geometric.iterrows():
        p = row.geometry
        edge = row["nearest_edge"]
        geom = edge_geom_dict[edge]

        matched_pt = geom.interpolate(geom.project(p))
        matched_points.append(matched_pt)

    matched_geometric["matched_point"] = matched_points

    # === 10. Estatísticas ===
    print("\n=== Estatísticas ===")
    print(f"Distância média: {matched_geometric['distance_m'].mean():.2f} m")
    print(f"Distância máxima: {matched_geometric['distance_m'].max():.2f} m")
    print(f"Distância mínima: {matched_geometric['distance_m'].min():.2f} m")
    print(f"Desvio padrão: {matched_geometric['distance_m'].std():.2f} m")

    # === 11. Salvar resultados ===
    print("\n=== Salvando resultados ===")
    result_gdf = gpd.GeoDataFrame(
        matched_geometric.drop(columns=['geometry', 'matched_point']),
        geometry=matched_points,
        crs=gdf_edges.crs
    ).to_crs(epsg=4326)

    result_gdf.to_file("map_matched_geometric.geojson", driver="GeoJSON")
    print("✓ Salvo: map_matched_geometric.geojson")

    # === 12. Visualização ===
    print("\n=== Gerando visualização ===")
    fig, ax = plt.subplots(figsize=(15, 10))
    gdf_edges.plot(ax=ax, color="lightgray", linewidth=0.5, alpha=0.5)

    gps_points.plot(ax=ax, color="red", markersize=10, label="GPS Original", alpha=0.6)
    matched_geometric.set_geometry("matched_point").plot(ax=ax, color="blue", markersize=5, label="Matched (Geom)")

    plt.legend()
    plt.title("Map-Matching Results (Rome, Italy)")
    plt.tight_layout()
    plt.savefig("map_matching_visualization.png", dpi=300, bbox_inches="tight")
    plt.show()

    print("\n=== Concluído! ===")
    print(f"Total de pontos processados: {len(matched_geometric)}")
    print(f"Taxa de sucesso: {len(matched_geometric)/total_count*100:.1f}%")
