ALTER TABLE rome_edges
ADD COLUMN IF NOT EXISTS geom_buffer geometry(Polygon, 4326);
UPDATE rome_edges
SET geom_buffer = ST_Transform(
 ST_Buffer(
 ST_Transform(geom, 32633), -- Transform to UTM
 50 -- 50 meter buffer radius
 ),
 4326 -- Back to WGS84
);
-- Primeiro: criar o índice 
CREATE INDEX idx_edges_buffer ON rome_edges USING GIST(geom_buffer);

-- Depois: executar VACUUM 
VACUUM ANALYZE rome_edges;