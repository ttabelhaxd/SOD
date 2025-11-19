drop table if exists road_nodes;
CREATE TABLE road_nodes (
    node_id SERIAL PRIMARY KEY,
    geom GEOMETRY(Point, 4326),
    node_type VARCHAR(20),  -- 'intersection', 'dead_end', 'junction'
    degree INTEGER  -- Number of connected edges
);

-- Extract start and end points of all road segments
WITH endpoints AS (
    SELECT DISTINCT ST_StartPoint(geom) AS geom FROM rome_roads
    UNION
    SELECT DISTINCT ST_EndPoint(geom) AS geom FROM rome_roads
),
-- Count how many road segments connect to each point
node_degrees AS (
    SELECT 
        e.geom,
        COUNT(*) AS degree
    FROM endpoints e
    JOIN rome_roads r 
        ON ST_DWithin(e.geom, ST_StartPoint(r.geom), 0.1)
        OR ST_DWithin(e.geom, ST_EndPoint(r.geom), 0.1)
    GROUP BY e.geom
)
INSERT INTO road_nodes (geom, degree, node_type)
SELECT 
    geom,
    degree,
    CASE 
        WHEN degree = 1 THEN 'dead_end'
        WHEN degree = 2 THEN 'connection'
        ELSE 'intersection'
    END AS node_type
FROM node_degrees;

-- Create spatial index on nodes
CREATE INDEX idx_road_nodes_geom ON road_nodes USING GIST(geom);

-- Create edge table representing road segments between nodes
CREATE TABLE road_edges (
    edge_id SERIAL PRIMARY KEY,
    source_node_id INTEGER REFERENCES road_nodes(node_id),
    target_node_id INTEGER REFERENCES road_nodes(node_id),
    osm_road_id INTEGER REFERENCES osm_roads_cropped(road_id),
    length_m DOUBLE PRECISION,
    highway VARCHAR(50),
    name VARCHAR(255),
    oneway BOOLEAN,
    geom GEOMETRY(LineString, 32633)
);

-- Populate edges by linking road segments to their start/end nodes
INSERT INTO road_edges (source_node_id, target_node_id, osm_road_id, length_m, highway, name, oneway, geom)
SELECT 
    n1.node_id AS source_node_id,
    n2.node_id AS target_node_id,
    r.road_id AS osm_road_id,
    ST_Length(r.geom) AS length_m,
    r.highway,
    r.name,
    r.oneway,
    r.geom
FROM osm_roads_cropped r
JOIN road_nodes n1 ON ST_DWithin(ST_StartPoint(r.geom), n1.geom, 0.1)
JOIN road_nodes n2 ON ST_DWithin(ST_EndPoint(r.geom), n2.geom, 0.1)
WHERE n1.node_id != n2.node_id;

-- Create spatial index on edges
CREATE INDEX idx_road_edges_geom ON road_edges USING GIST(geom);

- Section 2.3: Performance optimization using buffered geometries and spatial indexing

-- Create buffered edge geometries (50m buffer as suggested)
ALTER TABLE road_edges ADD COLUMN buffer_geom GEOMETRY(Polygon, 32633);

UPDATE road_edges
SET buffer_geom = ST_Buffer(geom, 50);

-- Create GIST index on buffered geometries (R-tree implementation in PostGIS)
CREATE INDEX idx_road_edges_buffer ON road_edges USING GIST(buffer_geom);

-- Optimized map-matching using buffer intersection (faster than distance calculation)
CREATE TABLE taxi_gps_matched_optimized AS
WITH candidate_edges AS (
    -- First pass: Find edges whose buffers intersect with GPS points (uses spatial index)
    SELECT 
        g.gps_id,
        g.taxi_id,
        g.timestamp,
        g.geom AS original_geom,
        e.edge_id,
        e.source_node_id,
        e.target_node_id,
        e.name,
        e.geom AS edge_geom,
        ST_Distance(g.geom, e.geom) AS distance_m
    FROM taxi_gps_utm g
    JOIN road_edges e ON ST_Intersects(g.geom, e.buffer_geom)
),
-- Second pass: Among candidates, select the truly nearest edge
nearest_edges AS (
    SELECT 
        gps_id,
        taxi_id,
        timestamp,
        original_geom,
        edge_id,
        source_node_id,
        target_node_id,
        name,
        edge_geom,
        distance_m,
        ROW_NUMBER() OVER (PARTITION BY gps_id ORDER BY distance_m) AS rn
    FROM candidate_edges
)
SELECT 
    gps_id,
    taxi_id,
    timestamp,
    original_geom,
    edge_id AS matched_edge_id,
    source_node_id,
    target_node_id,
    name AS road_name,
    ST_ClosestPoint(edge_geom, original_geom) AS snapped_geom,
    distance_m AS distance_to_road_m
FROM nearest_edges
WHERE rn = 1 AND distance_m <= 50;