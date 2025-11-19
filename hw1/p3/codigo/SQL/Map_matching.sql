-- Versão simplificada SEM transformação de coordenadas
-- 1. Create spatial index
CREATE INDEX IF NOT EXISTS idx_rome_edges_geom
ON public.rome_edges
USING gist (geom);

ANALYZE public.rome_edges;

-- 2. Create optimized table
DROP TABLE IF EXISTS taxi_points_corrected;

CREATE TABLE taxi_points_corrected AS
SELECT
    t.id,
    t.drive_no,
    t.date_time,
    r.osmid,
    r.name,
    ST_Distance(t.geom::geography, r.geom::geography) AS distance_to_road,
    ST_ClosestPoint(r.geom, t.geom) AS geom
FROM taxi_data_subset t
CROSS JOIN LATERAL (
    SELECT r.osmid, r.name, r.geom
    FROM public.rome_edges r
    WHERE ST_DWithin(t.geom, r.geom, 0.001)  -- filters for ~100m radius roads
    ORDER BY r.geom <-> t.geom             
    LIMIT 1
) r;