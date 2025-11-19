

-- PASSO 1: Criar índices espaciais para otimização
CREATE INDEX IF NOT EXISTS idx_road_geom ON rome_edges USING GIST(geom);
CREATE INDEX IF NOT EXISTS idx_gps_point ON taxi_data_subset(longitude, latitude);
CREATE INDEX IF NOT EXISTS idx_gps_point ON taxi_data_subset(latitude, longitude);
CREATE INDEX IF NOT EXISTS idx_gps_drive_time ON taxi_data_subset(drive_no, date_time);

-- PASSO 2: Criar tabela temporária com pontos GPS em formato PostGIS
DROP TABLE IF EXISTS gps_points_geom;
CREATE TABLE gps_points_geom AS
SELECT 
    ROW_NUMBER() OVER (ORDER BY drive_no, date_time) AS point_id,
    drive_no,
    date_time,
    latitude,
    longitude,
    ST_SetSRID(ST_MakePoint(latitude, longitude), 4326) AS geom,
    ST_Transform(ST_SetSRID(ST_MakePoint(latitude, longitude), 4326), 3857) AS geom_3857
FROM taxi_data_subset
ORDER BY drive_no, date_time;

CREATE INDEX idx_gps_geom ON gps_points_geom USING GIST(geom);
CREATE INDEX idx_gps_geom_3857 ON gps_points_geom USING GIST(geom_3857);

-- PASSO 3: Calcular velocidade e heading entre pontos consecutivos
DROP TABLE IF EXISTS gps_with_motion;
CREATE TABLE gps_with_motion AS
SELECT 
    g1.point_id,
    g1.drive_no,
    g1.date_time,
    g1.longitude,
    g1.latitude,
    g1.geom,
    g1.geom_3857,
    -- Calcular distância ao próximo ponto (metros)
    ST_Distance(g1.geom_3857, g2.geom_3857) AS distance_to_next,
    -- Calcular tempo entre pontos (segundos)
    EXTRACT(EPOCH FROM (g2.date_time - g1.date_time)) AS time_to_next,
    -- Calcular velocidade (m/s)
    CASE 
        WHEN EXTRACT(EPOCH FROM (g2.date_time - g1.date_time)) > 0 
        THEN ST_Distance(g1.geom_3857, g2.geom_3857) / 
             EXTRACT(EPOCH FROM (g2.date_time - g1.date_time))
        ELSE 0 
    END AS speed_ms,
    -- Calcular heading/azimute (graus)
    DEGREES(ST_Azimuth(g1.geom, g2.geom)) AS heading
FROM gps_points_geom g1
LEFT JOIN gps_points_geom g2 
    ON g2.point_id = g1.point_id + 1 
    AND g2.drive_no = g1.drive_no;

CREATE INDEX idx_motion_point ON gps_with_motion(point_id);
CREATE INDEX idx_motion_drive ON gps_with_motion(drive_no);

-- PASSO 4: Map-matching com múltiplos critérios
DROP TABLE IF EXISTS map_matched_candidates;
CREATE TEMP TABLE map_matched_candidates AS
SELECT 
    g.point_id,
    g.drive_no,
    g.date_time,
    g.longitude,
    g.latitude,
    r.id AS road_id,
    r.osmid,
    r.name,
    r.highway,
    r.oneway,
    r.maxspeed,
    -- Distância perpendicular ao segmento (metros)
    ST_Distance(g.geom_3857, ST_Transform(r.geom, 3857)) AS distance_to_road,
    -- Ponto projetado na via
    ST_Transform(
        ST_ClosestPoint(ST_Transform(r.geom, 3857), g.geom_3857),
        4326
    ) AS matched_point,
    -- Diferença angular entre heading do GPS e orientação da via
    ABS(
        CASE 
            WHEN r.oneway::TEXT = 'True' AND r.reversed::TEXT = 'True' THEN
                -- Via de sentido único invertida
                MOD((DEGREES(ST_Azimuth(ST_EndPoint(r.geom), ST_StartPoint(r.geom))) - 
                  COALESCE(g.heading, 0) + 180)::numeric, 360) - 180
            ELSE
                -- Via normal
                MOD((DEGREES(ST_Azimuth(ST_StartPoint(r.geom), ST_EndPoint(r.geom))) - 
                  COALESCE(g.heading, 0) + 180)::numeric, 360) - 180
        END
    ) AS heading_diff,
    -- Score composto (menor é melhor)
    (
        ST_Distance(g.geom_3857, ST_Transform(r.geom, 3857)) * 2.0 + -- Peso 2 para distância
        ABS(
            CASE 
                WHEN r.oneway::TEXT = 'True' AND r.reversed::TEXT = 'True' THEN
                    MOD((DEGREES(ST_Azimuth(ST_EndPoint(r.geom), ST_StartPoint(r.geom))) - 
                      COALESCE(g.heading, 0) + 180)::numeric, 360) - 180
                ELSE
                    MOD((DEGREES(ST_Azimuth(ST_StartPoint(r.geom), ST_EndPoint(r.geom))) - 
                      COALESCE(g.heading, 0) + 180)::numeric, 360) - 180
            END
        ) * 0.5 + -- Peso 0.5 para diferença de heading
        CASE 
            WHEN r.highway IN ('motorway', 'trunk', 'primary') AND g.speed_ms > 15 THEN -10
            WHEN r.highway IN ('residential', 'service') AND g.speed_ms < 8 THEN -10
            ELSE 0
        END
    ) AS match_score
FROM gps_with_motion g
CROSS JOIN LATERAL (
    -- Buscar apenas vias num raio de 50m (otimização)
    SELECT *
    FROM rome_edges r
    WHERE ST_DWithin(
        ST_Transform(r.geom, 3857),
        g.geom_3857,
        50  -- raio de busca em metros
    )
) r
WHERE ST_Distance(g.geom_3857, ST_Transform(r.geom, 3857)) < 50;

CREATE INDEX idx_candidates_point ON map_matched_candidates(point_id);
CREATE INDEX idx_candidates_score ON map_matched_candidates(point_id, match_score);

-- PASSO 5: Selecionar melhor candidato por ponto com continuidade topológica
DROP TABLE IF EXISTS map_matched_results;
CREATE TABLE map_matched_results AS
WITH ranked_candidates AS (
    SELECT 
        *,
        ROW_NUMBER() OVER (
            PARTITION BY point_id 
            ORDER BY match_score ASC
        ) AS rank
    FROM map_matched_candidates
),
best_matches AS (
    SELECT * 
    FROM ranked_candidates 
    WHERE rank = 1
)
SELECT 
    bm.point_id,
    bm.drive_no,
    bm.date_time,
    bm.longitude AS gps_longitude,
    bm.latitude AS gps_latitude,
    bm.road_id,
    bm.osmid,
    bm.name AS road_name,
    bm.highway AS road_type,
    bm.oneway,
    bm.maxspeed,
    bm.distance_to_road,
    bm.heading_diff,
    bm.match_score,
    ST_X(bm.matched_point) AS matched_longitude,
    ST_Y(bm.matched_point) AS matched_latitude,
    bm.matched_point AS matched_geom,
    -- Verificar continuidade com ponto anterior
    CASE 
        WHEN prev.road_id = bm.road_id THEN TRUE
        WHEN prev.road_id IS NULL THEN NULL
        ELSE FALSE
    END AS is_continuous
FROM best_matches bm
LEFT JOIN best_matches prev 
    ON prev.point_id = bm.point_id - 1 
    AND prev.drive_no = bm.drive_no
ORDER BY bm.drive_no, bm.point_id;

-- PASSO 6: Criar índices na tabela final
CREATE INDEX idx_results_drive ON map_matched_results(drive_no);
CREATE INDEX idx_results_road ON map_matched_results(road_id);
CREATE INDEX idx_results_point ON map_matched_results(point_id);

-- PASSO 7: Estatísticas do map-matching
SELECT 
    'Total de pontos GPS' AS metrica,
    COUNT(*) AS valor
FROM gps_points_geom
UNION ALL
SELECT 
    'Pontos com match' AS metrica,
    COUNT(*) AS valor
FROM map_matched_results
UNION ALL
SELECT 
    'Pontos sem match' AS metrica,
    COUNT(*) - (SELECT COUNT(*) FROM map_matched_results) AS valor
FROM gps_points_geom
UNION ALL
SELECT 
    'Distância média ao segmento topologico (m)' AS metrica,
    ROUND(AVG(distance_to_road)::numeric, 2) AS valor
FROM map_matched_results
UNION ALL
SELECT 
    'Distância média ao segmento tradicional(m)' AS metrica,
    ROUND(AVG(distance_to_road)::numeric, 2) AS valor
FROM taxi_points_corrected
UNION ALL

SELECT 
    'Diferença média de heading (graus)' AS metrica,
    ROUND(AVG(heading_diff)::numeric, 2) AS valor
FROM map_matched_results
UNION ALL
SELECT 
    'Continuidade topológica (%)' AS metrica,
    ROUND(
        (COUNT(*) FILTER (WHERE is_continuous = TRUE)::numeric / 
         NULLIF(COUNT(*) FILTER (WHERE is_continuous IS NOT NULL), 0)) * 100, 
        2
    ) AS valor
FROM map_matched_results;



