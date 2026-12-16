"""
Script to insert TransporteTarija route data from AllRoutes.json
into the gatabus.db SQLite database.

Data mapping:
- Each unique line name -> one BUS_LINE entry
  - idType 1 -> TYPE='Micro'
  - idType 2 -> TYPE='Trufi'
- Routes in pairs (same name, 2 entries) -> Ida + Vuelta (lower id = Ida)
- Routes with single entry -> Ida only
- coordinates -> ROUTE_DRAWING (route polyline)
"""

import json
import sqlite3
from collections import OrderedDict
from datetime import date

# Paths
ALLROUTES_PATH = r'C:\Users\Juan\Downloads\next\TransporteTarijaResources\AllRoutes.json'
DB_PATH = r'C:\juandev\copia_androidstudio\guiabu\assets\data\gatabus.db'

# Constants
TARIJA_CITY_ID = 4
TODAY = date.today().isoformat()

# idType -> BUS_LINE TYPE
TYPE_MAP = {
    1: 'Micro',
    2: 'Trufi',
}


def load_json(path):
    with open(path, 'r', encoding='utf-8-sig') as f:
        return json.load(f)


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
    coords: list of {'lon': float, 'lat': float}
    """
    rows = [
        (0, order, coord['lat'], coord['lon'], TODAY, 1, route_id)
        for order, coord in enumerate(coords)
    ]
    cursor.executemany(
        'INSERT INTO ROUTE_DRAWING (UPDATEID, "ORDER", LATITUDE, LONGITUDE, DATECREATED, STATE, ROUTEID) '
        "VALUES (?, ?, ?, ?, ?, ?, ?)",
        rows
    )
    return len(rows)


def main():
    all_routes = load_json(ALLROUTES_PATH)

    # Group routes by line name, preserving insertion order
    grouped = OrderedDict()
    for entry in all_routes:
        name = entry['line']['name'].strip()
        if name not in grouped:
            grouped[name] = []
        grouped[name].append(entry)

    # Sort each group by line id (lower = ida, higher = vuelta)
    for name in grouped:
        grouped[name].sort(key=lambda e: e['line']['id'])

    conn = sqlite3.connect(DB_PATH)
    cursor = conn.cursor()

    total_bus_lines = 0
    total_routes = 0
    total_drawings = 0

    for line_name, entries in grouped.items():
        # Determine type from first entry
        id_type = entries[0]['line']['idType']
        bus_type = TYPE_MAP.get(id_type, 'Micro')

        # Insert BUS_LINE
        bus_line_id = insert_bus_line(cursor, line_name, bus_type, TARIJA_CITY_ID)
        total_bus_lines += 1
        print(f"BUS_LINE #{bus_line_id}: {line_name} ({bus_type})")

        if len(entries) == 1:
            # Single route -> Ida
            entry = entries[0]
            coords = entry['coordinates']
            nameline = f'Linea : {line_name}'
            route_id = insert_route(cursor, '', bus_line_id, nameline, 'Ida')
            total_routes += 1

            if coords:
                count = insert_route_drawing_batch(cursor, route_id, coords)
                total_drawings += count
                print(f"  ROUTE #{route_id} (Ida): {count} points")
            else:
                print(f"  ROUTE #{route_id} (Ida): 0 points")

        else:
            # Pair -> Ida (first/lower id) + Vuelta (second/higher id)
            for i, entry in enumerate(entries):
                coords = entry['coordinates']
                typeroute = 'Ida' if i == 0 else 'Vuelta'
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