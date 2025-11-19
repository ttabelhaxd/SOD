-- 1. Create spatial index
CREATE INDEX IF NOT EXISTS idx_rome_roads_geom
ON public.rome_roads
USING gist (geom);

ANALYZE public.rome_roads;

-- 2. Create optimized table
DROP TABLE IF EXISTS taxi_points_corrected;

CREATE TABLE taxi_points_corrected AS
SELECT
    t.id,
    t."DriveNo",
    t."Date and Time",
    r.osm_id,
    r.name,
    ST_ClosestPoint(r.geom, t.geom) AS geom
FROM taxi_data_subset t
CROSS JOIN LATERAL (
    SELECT r.osm_id, r.name, r.geom
    FROM public.rome_roads r
    WHERE ST_DWithin(t.geom, r.geom, 0.01)  -- filters for ~1km radius roads
    ORDER BY r.geom <-> t.geom             
    LIMIT 1
) r;
