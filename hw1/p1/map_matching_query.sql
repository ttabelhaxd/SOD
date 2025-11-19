DROP TABLE IF EXISTS taxi_points_snapped;

CREATE TABLE taxi_points_snapped AS
SELECT
	taxi.id,
	taxi."DriveNo",
	taxi."Date and Time",
	roads.osm_id,
	roads.name,
	ST_ClosestPoint(roads.geom, taxi.geom) AS geom
FROM taxi_data_subset taxi
JOIN LATERAL (
	SELECT roads.osm_id, roads.name, roads.geom
	FROM public.rome_roads roads
	ORDER BY taxi.geom <-> roads.geom
	LIMIT 1
) roads ON true
