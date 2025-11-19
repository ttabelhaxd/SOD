-- ============================
-- 10) Queries úteis para Parte 2.2 (análises)
-- ============================

-- 10.a) Velocidade média por segmento por hora (precisas de velocidade por ponto)
-- Primeiramente, calcular velocidade entre pontos consecutivos por drive (m/s ou km/h)
DROP TABLE IF EXISTS taxi_movement_with_speed;
CREATE TABLE taxi_movement_with_speed AS
WITH ordered_pts AS (
  SELECT id, drive_no, date_time, geom,
         LEAD(id) OVER (PARTITION BY drive_no ORDER BY date_time) AS next_id,
         LEAD(geom) OVER (PARTITION BY drive_no ORDER BY date_time) AS next_geom,
         LEAD(date_time) OVER (PARTITION BY drive_no ORDER BY date_time) AS next_time
  FROM taxi_points_snapped_segments  -- usar pontos já snapped para associar a segmentos
)
SELECT
  o.id,
  o.drive_no,
  o.date_time,
  o.next_id,
  ST_Distance(ST_Transform(o.geom,3857), ST_Transform(o.next_geom,3857)) AS dist_m,
  EXTRACT(EPOCH FROM (o.next_time - o.date_time)) AS delta_s,
  CASE
    WHEN EXTRACT(EPOCH FROM (o.next_time - o.date_time)) > 0 THEN
      ST_Distance(ST_Transform(o.geom,3857), ST_Transform(o.next_geom,3857)) / EXTRACT(EPOCH FROM (o.next_time - o.date_time)) * 3.6
    ELSE NULL
  END AS speed_kmh  -- velocidade média entre pontos (km/h)
FROM ordered_pts o
WHERE o.next_id IS NOT NULL;


-- média por segmento e hora (associar cada movement ao segment_osm_id do ponto inicial)
SELECT
  s.segment_osm_id,
  date_trunc('hour', m.date_time) AS hour,
  AVG(m.speed_kmh) AS avg_speed_kmh,
  COUNT(*) AS n_obs
FROM taxi_movement_with_speed m
JOIN taxi_points_snapped_segments s ON m.id = s.id
GROUP BY s.segment_osm_id, hour
ORDER BY s.segment_osm_id, hour
LIMIT 200;


-- 10.b) Percentagem de veículos que movem entre segmentos adjacentes num nó (transições)
-- Ordenar por drive_no e date_time e contar transições (segment A -> segment B)
WITH seq AS (
  SELECT drive_no, date_time, segment_osm_id,
         LAG(segment_osm_id) OVER (PARTITION BY drive_no ORDER BY date_time) AS prev_seg
  FROM taxi_points_snapped_segments
)
SELECT
  prev_seg AS from_seg,
  segment_osm_id AS to_seg,
  COUNT(*) AS transitions
FROM seq
WHERE prev_seg IS NOT NULL AND prev_seg <> segment_osm_id
GROUP BY prev_seg, segment_osm_id
ORDER BY transitions DESC
LIMIT 200;


-- 10.c) Inferir sentido (one-way) com dados de tráfego
-- para cada segmento, analisamos os azimutes das transições que passam pelo segmento
-- se praticamente todos os azimutes têm a mesma orientação, é candidato a one-way
DROP TABLE IF EXISTS segment_directions;
CREATE TABLE segment_directions AS
SELECT
  s.segment_osm_id,
  -- calcular bearing entre ponto e o próximo ponto (quando ambos mapeados)
  CASE
    WHEN next_pt.next_geom IS NOT NULL THEN
      degrees(ST_Azimuth(ST_Transform(s.geom,3857)::geometry, ST_Transform(next_pt.next_geom,3857)::geometry))
    ELSE NULL
  END AS bearing_deg
FROM rome_edges s
LEFT JOIN LATERAL (
  SELECT t.next_geom
  FROM (
    SELECT id, LEAD(geom) OVER (PARTITION BY drive_no ORDER BY date_time) AS next_geom
    FROM taxi_points_corrected t
  ) t
  WHERE t.id = s.id
) next_pt ON true;

-- resumir por segmento
SELECT
  segment_osm_id,
  COUNT(*) AS n_obs,
  AVG(bearing_deg) AS mean_bearing,
  STDDEV_POP(bearing_deg) AS sd_bearing
FROM segment_directions
WHERE bearing_deg IS NOT NULL
GROUP BY segment_osm_id
ORDER BY n_obs DESC
LIMIT 200;