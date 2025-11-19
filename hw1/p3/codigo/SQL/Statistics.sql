--- Visualizar resultado por trajeto topologicamente
SELECT 
    drive_no,
    COUNT(*) AS total_points,
    COUNT(DISTINCT road_id) AS unique_roads,
    ROUND(AVG(distance_to_road)::numeric, 2) AS avg_distance_m,
    ROUND(MAX(distance_to_road)::numeric, 2) AS max_distance_m,
    ROUND(AVG(heading_diff)::numeric, 2) AS avg_heading_diff,
    ROUND(
        (COUNT(*) FILTER (WHERE is_continuous = TRUE)::numeric / 
         NULLIF(COUNT(*) FILTER (WHERE is_continuous IS NOT NULL), 0)) * 100, 
        2
    ) AS continuity_pct
FROM map_matched_results
GROUP BY drive_no
ORDER BY drive_no
LIMIT 20;

--- Estatisticas do map-matching geral
SELECT
 COUNT(*) as total_matched,
 COUNT(DISTINCT drive_no) as num_trajectories,
 ROUND(AVG(distance_to_road)::numeric, 2) as avg_error_m,
 ROUND(STDDEV(distance_to_road)::numeric, 2) as stddev_error_m,
 ROUND(MIN(distance_to_road)::numeric, 2) as min_error_m,
 ROUND(MAX(distance_to_road)::numeric, 2) as max_error_m,
 ROUND(PERCENTILE_CONT(0.50) WITHIN GROUP (ORDER BY
distance_to_road)::numeric, 2) as median_error_m,
 ROUND(PERCENTILE_CONT(0.95) WITHIN GROUP (ORDER BY
distance_to_road)::numeric, 2) as p95_error_m,
 ROUND(PERCENTILE_CONT(0.99) WITHIN GROUP (ORDER BY
distance_to_road)::numeric, 2) as p99_error_m
FROM taxi_points_corrected;