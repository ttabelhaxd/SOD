import json

# Ler o ficheiro GeoJSON
with open('rome_edges.geojson', 'r', encoding='utf-8') as f:
    data = json.load(f)

# Processar cada feature
for feature in data['features']:
    props = feature['properties']
    for key, value in props.items():
        # Converter arrays para strings separadas por vírgula
        if isinstance(value, list):
            props[key] = ', '.join(map(str, value))
        # Converter None para null string
        elif value is None:
            props[key] = None

# Guardar o ficheiro corrigido

with open('rome_edges_fixed.geojson', 'w', encoding='utf-8') as f:
    json.dump(data, f, ensure_ascii=False, indent=2)