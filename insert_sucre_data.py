"""
Script to insert Sucre route data from rutas_transporte_publico_2023.geojson
into the gatabus.db SQLite database.

Data mapping:
- Each unique line name -> one BUS_LINE entry (TYPE='Microbus')
- GeoJSON "Ruta" field: "Ida"/"ida" -> typeroute='Ida', "Retorno" -> typeroute='Vuelta'
- GeoJSON coordinates are [lon, lat] -> stored as LATITUDE, LONGITUDE
- "12 Amarillo" and "12 Amarilla" are merged into one bus line ("12 Amarilla")
"""

import json
import sqlite3
from collections import OrderedDict
from datetime import date

# Paths
GEOJSON_PATH = r'C:\Users\Juan\Downloads\next\sucreresources\rutas_transporte_publico_2023.geojson'
DB_PATH = r'C:\juandev\copia_androidstudio\guiabu\assets\data\gatabus.db'

# Constants
SUCRE_CITY_ID = 6
TODAY = date.today().isoformat()

# Normalize inconsistent line names to a canonical form
LINE_NAME_FIXES = {
    '12 Amarillo': '12 Amarilla',
}


def load_geojson(path):
    with open(path, 'r', encoding='utf-8') as f:
        return json.load(f)


def normalize_ruta(ruta):
    """Map GeoJSON 'Ruta' values to the DB convention (Ida / Vuelta)."""
    r = ruta.strip().lower()
    if r == 'ida':
        return 'Ida'
    if r == 'retorno':
        return 'Vuelta'
    return 'Ida'  # fallback


def insert_bus_line(cursor, name, bus_type, city_id):
    cursor.execute(
        "INSERT INTO BUS_LINE (UPDATEID, NAME, IMAGE, TYPE, DATECREATED, STATE, CITYID) "
        "VALUES (?, ?, ?, ?, ?, ?, ?)",
        (0, name, '', bus_type, TODAY, 1, city_id)
    )
    return cursor.lastrowid


def insert_route(cursor, name, bus_line_id, nameline, typeroute):
    cursor.execute(
        "INSERT INTO ROUTES (UPDATEID, NAME, DATECREATED, STATE, BUSLINEID, nameline, typeroute) "
        "VALUES (?, ?, ?, ?, ?, ?, ?)",
        (0, name, TODAY, 1, bus_line_id, nameline, typeroute)
    )
    return cursor.lastrowid


def insert_route_drawing_batch(cursor, route_id, coords):
    """Insert route drawing coordinates in batch.
    coords: list of [lon, lat] (GeoJSON order).
    """
    rows = [
        (0, order, coord[1], coord[0], TODAY, 1, route_id)  # lat=coord[1], lon=coord[0]
        for order, coord in enumerate(coords)
    ]
    cursor.executemany(
        'INSERT INTO ROUTE_DRAWING (UPDATEID, "ORDER", LATITUDE, LONGITUDE, DATECREATED, STATE, ROUTEID) '
        "VALUES (?, ?, ?, ?, ?, ?, ?)",
        rows
    )
    return len(rows)


def main():
    data = load_geojson(GEOJSON_PATH)
    features = data['features']

    # Group features by normalized line name, keeping Ida and Vuelta separate
    grouped = OrderedDict()
    for feat in features:
        props = feat['properties']
        raw_name = str(props['linea']).strip()
        line_name = LINE_NAME_FIXES.get(raw_name, raw_name)
        typeroute = normalize_ruta(props.get('Ruta', 'Ida'))
        coords = feat['geometry']['coordinates']

        if line_name not in grouped:
            grouped[line_name] = {}
        # Store by direction; if duplicate, keep the one with more points
        if typeroute not in grouped[line_name] or len(coords) > len(grouped[line_name][typeroute]):
            grouped[line_name][typeroute] = coords

    conn = sqlite3.connect(DB_PATH)
    cursor = conn.cursor()

    total_bus_lines = 0
    total_routes = 0
    total_drawings = 0

    for line_name in sorted(grouped.keys(), key=lambda x: (not x[0].isdigit(), x)):
        directions = grouped[line_name]

        # Insert BUS_LINE
        bus_line_id = insert_bus_line(cursor, line_name, 'Microbus', SUCRE_CITY_ID)
        total_bus_lines += 1
        print(f"BUS_LINE #{bus_line_id}: {line_name} (Microbus)")

        for typeroute in ['Ida', 'Vuelta']:
            if typeroute not in directions:
                continue
            coords = directions[typeroute]
            nameline = f'Linea : {line_name}'

            route_id = insert_route(cursor, '', bus_line_id, nameline, typeroute)
            total_routes += 1

            if coords:
                count = insert_route_drawing_batch(cursor, route_id, coords)
                total_drawings += count
                print(f"  ROUTE #{route_id} ({typeroute}): {count} points")
            else:
                print(f"  ROUTE #{route_id} ({typeroute}): 0 points")

    conn.commit()
    conn.close()

    print(f"\n=== SUMMARY ===")
    print(f"BUS_LINE inserted:      {total_bus_lines}")
    print(f"ROUTES inserted:        {total_routes}")
    print(f"ROUTE_DRAWING inserted: {total_drawings}")
    print("Done!")


if __name__ == '__main__':
    main()