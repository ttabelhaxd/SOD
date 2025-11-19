// ==========================================
// GLOBAL STATE
// ==========================================
const state = {
    map: null,
    animationMap: null,
    layers: {
        edges: null,
        nodes: null,
        taxiPoints: null,
        trafficLayer: null,
        highlightLayer: null,
        heatmapLayer: null
    },
    trafficData: {},
    roadFeatures: {},
    animation: {
        interval: null,
        markers: [],
        data: null,
        currentFrame: 0
    }
};

// ==========================================
// INITIALIZATION
// ==========================================
function initializeApp() {
    initMainMap();
    console.log('Rome Traffic Analysis System initialized');
}

function initMainMap() {
    state.map = L.map('map').setView([41.9028, 12.4964], 13);
    
    L.tileLayer('https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png', {
        attribution: '© OpenStreetMap contributors',
        maxZoom: 19
    }).addTo(state.map);
    
    L.control.scale().addTo(state.map);
}

function initAnimationMap() {
    if (state.animationMap) return;
    
    state.animationMap = L.map('animation-map').setView([41.9028, 12.4964], 13);
    
    L.tileLayer('https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png', {
        attribution: '© OpenStreetMap contributors',
        maxZoom: 19
    }).addTo(state.animationMap);
    
    console.log('Animation map initialized');
}

// ==========================================
// NAVIGATION
// ==========================================
function switchPage(pageName) {
    // Hide all pages
    document.querySelectorAll('.page-content').forEach(page => {
        page.classList.remove('active');
    });
    
    // Remove active class from all tabs
    document.querySelectorAll('.nav-tab').forEach(tab => {
        tab.classList.remove('active', 'bg-white', 'text-gray-600', 'border-gray-600');
    });
    
    // Show selected page
    const selectedPage = document.getElementById(`page-${pageName}`);
    if (selectedPage) {
        selectedPage.classList.add('active');
    }
    
    // Activate selected tab
    event.target.classList.add('active', 'bg-white', 'text-gray-600', 'border-gray-600');
    
    // Initialize animation map if needed
    if (pageName === 'animation' && !state.animationMap) {
        setTimeout(initAnimationMap, 100);
    }
    
    // Invalidate main map size if returning to traffic page
    if (pageName === 'traffic' && state.map) {
        setTimeout(() => state.map.invalidateSize(), 100);
    }
}

// ==========================================
// UTILITY FUNCTIONS
// ==========================================
function getTrafficColor(count) {
    if (count > 100) return '#ef4444';
    if (count > 50) return '#f59e0b';
    return '#22c55e';
}

function getTrafficLevel(count) {
    if (count > 100) return 'high';
    if (count > 50) return 'medium';
    return 'low';
}

function showLoading(show) {
    document.getElementById('loading').classList.toggle('hidden', !show);
}

function getSelectedDataset() {
    const select = document.getElementById('datasetSelect');
    return select ? select.value : 'taxi_points_corrected';
}

// ==========================================
// GEOSERVER API
// ==========================================
async function fetchWFSData(layerName, cqlFilter = null) {
    const geoserverUrl = document.getElementById('geoserverUrl').value;
    const workspace = document.getElementById('workspace').value;
    
    let url = `${geoserverUrl}/ows?service=WFS&version=2.0.0&request=GetFeature&typeName=${workspace}:${layerName}&outputFormat=application/json&srsName=EPSG:4326&maxFeatures=1000`;
    
    if (cqlFilter) {
        url += `&CQL_FILTER=${encodeURIComponent(cqlFilter)}`;
    }
    
    console.log('Fetching WFS data from:', url);
    
    try {
        const response = await fetch(url, {
            method: 'GET',
            headers: { 'Accept': 'application/json' }
        });
        
        if (!response.ok) {
            const errorText = await response.text();
            console.error('WFS request failed:', response.status, errorText);
            throw new Error(`HTTP ${response.status}: ${errorText}`);
        }
        
        const data = await response.json();
        console.log('WFS data received:', data.features ? data.features.length + ' features' : 'no features');
        return data;
    } catch (error) {
        console.error('Error fetching WFS data:', error);
        alert(`Failed to fetch data: ${error.message}\n\nCheck console for details.`);
        return null;
    }
}

function addWMSLayer(layerName, visible = true) {
    const geoserverUrl = document.getElementById('geoserverUrl').value;
    const workspace = document.getElementById('workspace').value;
    
    const wmsUrl = `${geoserverUrl}/wms`;
    console.log('Adding WMS layer:', wmsUrl, `${workspace}:${layerName}`);
    
    const wmsLayer = L.tileLayer.wms(wmsUrl, {
        layers: `${workspace}:${layerName}`,
        format: 'image/png',
        transparent: true,
        version: '1.1.0',
        attribution: 'GeoServer WMS',
        maxZoom: 20,
        tiled: true
    });
    
    if (visible) {
        wmsLayer.addTo(state.map);
    }
    
    return wmsLayer;
}

// ==========================================
// TRAFFIC DATA LOADING
// ==========================================
async function loadTrafficData() {
    showLoading(true);
    
    const startDateInput = document.getElementById('startDateInput').value;
    const endDateInput = document.getElementById('endDateInput').value;
    const startTimeInput = document.getElementById('startTimeInput').value;
    const endTimeInput = document.getElementById('endTimeInput').value;
    const selectedDataset = getSelectedDataset();
    
    console.log(`Loading data from: ${selectedDataset}`);
    
    try {
        // Fetch road edges
        const edgesData = await fetchWFSData('rome_edges');
        
        if (edgesData && edgesData.features) {
            // Fetch taxi points for the selected time period
            const startDateTime = `${startDateInput} ${startTimeInput}:00.000`;
            const endDateTime = `${endDateInput} ${endTimeInput}:59.999`;
            const cqlFilter = `date_time >= '${startDateTime}' AND date_time <= '${endDateTime}'`;
            
            console.log('Time filter:', cqlFilter);
            console.log('Using dataset:', selectedDataset);
            
            const taxiData = await fetchWFSData(selectedDataset, cqlFilter);
            
            // Count vehicles per road segment
            state.trafficData = {};
            let totalTaxiPoints = 0;
            
            if (taxiData && taxiData.features) {
                totalTaxiPoints = taxiData.features.length;
                console.log(`Processing ${totalTaxiPoints} taxi points...`);
                
                taxiData.features.forEach(point => {
                    const osmid = point.properties.osmid;
                    if (osmid) {
                        state.trafficData[osmid] = (state.trafficData[osmid] || 0) + 1;
                    }
                });
                
                console.log(`Traffic data compiled for ${Object.keys(state.trafficData).length} road segments`);
            } else {
                console.warn('No taxi data returned for selected time period');
                alert('No taxi data found for the selected time period. Try a different date/time range.');
            }
            
            // Remove existing traffic layer
            if (state.layers.trafficLayer) {
                state.map.removeLayer(state.layers.trafficLayer);
            }
            
            // Create new traffic layer
            let roadsWithTraffic = 0;
            state.roadFeatures = {};
            
            state.layers.trafficLayer = L.geoJSON(edgesData, {
                style: function(feature) {
                    const osmid = feature.properties.osmid;
                    const vehicleCount = state.trafficData[osmid] || 0;
                    if (vehicleCount > 0) roadsWithTraffic++;
                    
                    return {
                        color: getTrafficColor(vehicleCount),
                        weight: vehicleCount > 0 ? 5 : 2,
                        opacity: vehicleCount > 0 ? 0.9 : 0.4,
                        fillOpacity: 0.6
                    };
                },
                onEachFeature: function(feature, layer) {
                    const osmid = feature.properties.osmid;
                    const vehicleCount = state.trafficData[osmid] || 0;
                    const name = feature.properties.name || 'Unnamed Road';
                    
                    state.roadFeatures[osmid] = {
                        layer: layer,
                        feature: feature,
                        vehicleCount: vehicleCount
                    };
                    
                    layer.on('click', function() {
                        displayRoadDetails(feature.properties, vehicleCount);
                        highlightRoadOnMap(osmid);
                    });
                    
                    layer.bindPopup(`
                        <strong>${name}</strong><br>
                        <strong style="color: ${getTrafficColor(vehicleCount)}; font-size: 18px;">
                            ${vehicleCount} vehicles
                        </strong><br>
                        OSM ID: ${osmid}<br>
                        Highway: ${feature.properties.highway || 'N/A'}
                    `);
                }
            }).addTo(state.map);
            
            console.log(`Map updated with ${edgesData.features.length} road segments`);
            console.log(`${roadsWithTraffic} roads have traffic data`);
            
            updateRoadList();
            
            if (totalTaxiPoints > 0) {
                const daysDiff = Math.ceil((new Date(endDateInput) - new Date(startDateInput)) / (1000 * 60 * 60 * 24)) + 1;
                alert(`✅ Traffic data loaded!\n\nPeriod: ${daysDiff} day(s)\nTaxi points: ${totalTaxiPoints}\nRoad segments: ${edgesData.features.length}\nRoads with traffic: ${roadsWithTraffic}`);
            }
        }
        
    } catch (error) {
        console.error('Error loading traffic data:', error);
        alert('Error loading data. Please check your GeoServer configuration.');
    } finally {
        showLoading(false);
    }
}

// ==========================================
// DISPLAY FUNCTIONS
// ==========================================
function displayRoadDetails(properties, vehicleCount) {
    const detailsDiv = document.getElementById('roadDetails');
    const level = getTrafficLevel(vehicleCount);
    const badgeColors = {
        high: 'bg-red-100 text-red-800',
        medium: 'bg-yellow-100 text-yellow-800',
        low: 'bg-green-100 text-green-800'
    };
    
    detailsDiv.innerHTML = `
        <div class="space-y-3">
            <div class="flex justify-between items-center">
                <span class="text-gray-600">Road Name:</span>
                <span class="font-semibold text-gray-800">${properties.name || 'Unnamed'}</span>
            </div>
            <div class="flex justify-between items-center">
                <span class="text-gray-600">OSM ID:</span>
                <span class="font-mono text-sm text-gray-800">${properties.osmid}</span>
            </div>
            <div class="flex justify-between items-center">
                <span class="text-gray-600">Vehicle Count:</span>
                <span class="text-2xl font-bold" style="color: ${getTrafficColor(vehicleCount)}">${vehicleCount}</span>
            </div>
            <div class="flex justify-between items-center">
                <span class="text-gray-600">Traffic Level:</span>
                <span class="px-3 py-1 rounded-full text-xs font-semibold ${badgeColors[level]}">${level.toUpperCase()}</span>
            </div>
            <div class="flex justify-between items-center">
                <span class="text-gray-600">Road Type:</span>
                <span class="font-semibold text-gray-800">${properties.highway || 'N/A'}</span>
            </div>
            <div class="flex justify-between items-center">
                <span class="text-gray-600">One-way:</span>
                <span class="font-semibold text-gray-800">${properties.oneway ? 'Yes' : 'No'}</span>
            </div>
            <div class="flex justify-between items-center">
                <span class="text-gray-600">Length:</span>
                <span class="font-semibold text-gray-800">${properties.length ? properties.length.toFixed(2) + ' m' : 'N/A'}</span>
            </div>
            <div class="flex justify-between items-center">
                <span class="text-gray-600">Max Speed:</span>
                <span class="font-semibold text-gray-800">${properties.maxspeed || 'N/A'}</span>
            </div>
        </div>
    `;
}

function updateRoadList() {
    const roadListDiv = document.getElementById('roadList');
    
    const sortedRoads = Object.entries(state.trafficData)
        .sort((a, b) => b[1] - a[1])
        .slice(0, 10);
    
    if (sortedRoads.length === 0) {
        roadListDiv.innerHTML = `
            <div class="bg-yellow-50 border-l-4 border-yellow-400 p-4 rounded">
                <p class="text-yellow-800 font-semibold">⚠️ No traffic data</p>
                <p class="text-yellow-700 text-xs mt-1">Try a different date/time range</p>
            </div>
        `;
        return;
    }
    
    const totalVehicles = sortedRoads.reduce((sum, [_, count]) => sum + count, 0);
    
    roadListDiv.innerHTML = `
        <div class="bg-gray-50 rounded-lg p-3 mb-3">
            <strong class="text-gray-900">📊 Total: ${totalVehicles} vehicles</strong>
        </div>
        ${sortedRoads.map(([osmid, count], index) => {
            // Get road name from roadFeatures
            const roadData = state.roadFeatures[osmid];
            const roadName = roadData ? (roadData.feature.properties.name || 'Unnamed Road') : 'Unknown';
            
            return `
            <div class="road-item bg-gray-50 border-l-4 p-3 rounded cursor-pointer hover:bg-gray-100 transition-all" 
                 style="border-color: ${getTrafficColor(count)}"
                 onclick="highlightRoad('${osmid}')" 
                 title="Click to zoom to this road">
                <h4 class="font-semibold text-gray-800 text-sm">#${index + 1} - ${roadName}</h4>
                <p class="text-xs text-gray-500 mt-1">OSM ID: ${osmid}</p>
                <p class="font-bold text-xs mt-1" style="color: ${getTrafficColor(count)}">
                    🚗 ${count} vehicles | ${getTrafficLevel(count).toUpperCase()}
                </p>
                <p class="text-xs text-gray-500 mt-1">📍 Click to view on map</p>
            </div>
            `;
        }).join('')}
    `;
}

function highlightRoadOnMap(osmid) {
    console.log('Highlighting road:', osmid);
    
    if (state.layers.highlightLayer) {
        state.map.removeLayer(state.layers.highlightLayer);
    }
    
    const roadData = state.roadFeatures[osmid];
    if (!roadData) {
        console.warn('Road not found:', osmid);
        alert('Road not found on map. It might not have traffic data.');
        return;
    }
    
    state.layers.highlightLayer = L.geoJSON(roadData.feature, {
        style: {
            color: '#ff00ff',
            weight: 8,
            opacity: 1,
            dashArray: '10, 10'
        }
    }).addTo(state.map);
    
    const bounds = roadData.layer.getBounds();
    state.map.fitBounds(bounds, {
        padding: [100, 100],
        maxZoom: 16
    });
    
    displayRoadDetails(roadData.feature.properties, roadData.vehicleCount);
    roadData.layer.openPopup();
    
    // Animate highlight
    let opacity = 1;
    let increasing = false;
    const pulseInterval = setInterval(() => {
        if (increasing) {
            opacity += 0.1;
            if (opacity >= 1) increasing = false;
        } else {
            opacity -= 0.1;
            if (opacity <= 0.3) increasing = true;
        }
        if (state.layers.highlightLayer) {
            state.layers.highlightLayer.setStyle({ opacity: opacity });
        }
    }, 100);
    
    setTimeout(() => {
        clearInterval(pulseInterval);
        if (state.layers.highlightLayer) {
            state.layers.highlightLayer.setStyle({ opacity: 1 });
        }
    }, 5000);
}

function highlightRoad(osmid) {
    highlightRoadOnMap(osmid);
}

// ==========================================
// LAYER TOGGLES
// ==========================================
function toggleNodes() {
    if (!state.layers.nodes) {
        state.layers.nodes = addWMSLayer('rome_nodes', false);
    }
    
    if (state.map.hasLayer(state.layers.nodes)) {
        state.map.removeLayer(state.layers.nodes);
        console.log('Nodes layer hidden');
    } else {
        state.layers.nodes.addTo(state.map);
        console.log('Nodes layer visible');
    }
}

function toggleTaxiPoints() {
    if (!state.layers.taxiPoints) {
        state.layers.taxiPoints = addWMSLayer('taxi_points_corrected', false);
    }
    
    if (state.map.hasLayer(state.layers.taxiPoints)) {
        state.map.removeLayer(state.layers.taxiPoints);
        console.log('Taxi points layer hidden');
    } else {
        state.layers.taxiPoints.addTo(state.map);
        console.log('Taxi points layer visible');
    }
}

// ==========================================
// CONNECTION TEST
// ==========================================
async function testConnection() {
    const geoserverUrl = document.getElementById('geoserverUrl').value;
    const workspace = document.getElementById('workspace').value;
    
    console.log('Testing connection to:', geoserverUrl);
    
    let results = '🔧 CONNECTION TEST RESULTS\n\n';
    
    // Test 1: WFS GetCapabilities
    try {
        const capsUrl = `${geoserverUrl}/ows?service=WFS&version=2.0.0&request=GetCapabilities`;
        console.log('Test 1: GetCapabilities -', capsUrl);
        const response = await fetch(capsUrl);
        if (response.ok) {
            results += '✅ WFS GetCapabilities: OK\n';
        } else {
            results += `❌ WFS GetCapabilities: FAILED (${response.status})\n`;
        }
    } catch (e) {
        results += '❌ WFS GetCapabilities: ERROR - ' + e.message + '\n';
    }
    
    // Test 2: Fetch rome_edges
    try {
        const edgesUrl = `${geoserverUrl}/ows?service=WFS&version=2.0.0&request=GetFeature&typeName=${workspace}:rome_edges&outputFormat=application/json&maxFeatures=5`;
        console.log('Test 2: rome_edges -', edgesUrl);
        const response = await fetch(edgesUrl);
        if (response.ok) {
            const data = await response.json();
            results += `✅ rome_edges: OK (${data.features.length} features)\n`;
        } else {
            results += `❌ rome_edges: FAILED (${response.status})\n`;
        }
    } catch (e) {
        results += '❌ rome_edges: ERROR - ' + e.message + '\n';
    }
    
    // Test 3: Fetch taxi_points_corrected
    try {
        const taxiUrl = `${geoserverUrl}/ows?service=WFS&version=2.0.0&request=GetFeature&typeName=${workspace}:taxi_points_corrected&outputFormat=application/json&maxFeatures=5`;
        console.log('Test 3: taxi_points_corrected -', taxiUrl);
        const response = await fetch(taxiUrl);
        if (response.ok) {
            const data = await response.json();
            results += `✅ taxi_points_corrected: OK (${data.features.length} features)\n`;
            if (data.features.length > 0) {
                const firstPoint = data.features[0].properties;
                results += `\n📊 Sample taxi point:\n`;
                results += `   - date_time: ${firstPoint.date_time}\n`;
                results += `   - osmid: ${firstPoint.osmid}\n`;
                results += `   - drive_no: ${firstPoint.drive_no}\n`;
            }
        } else {
            results += `❌ taxi_points_corrected: FAILED (${response.status})\n`;
        }
    } catch (e) {
        results += '❌ taxi_points_corrected: ERROR - ' + e.message + '\n';
    }
    
    alert(results);
    console.log(results);
}

// ==========================================
// INITIALIZE ON LOAD
// ==========================================
window.addEventListener('DOMContentLoaded', initializeApp);