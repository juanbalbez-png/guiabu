"""
Script to insert TeMiPu (Pumakatari + Teleferico) route data
from rutas_lapaz.json into the gatabus.db SQLite database.

Data mapping:
- Pumakatari routes -> BUS_LINE (TYPE='Pumakatari'), each with ida/vuelta ROUTES
- Teleferico lines  -> BUS_LINE (TYPE='Teleferico'), each with a single ROUTE
- recorrido coords  -> ROUTE_DRAWING (route polyline)
- paradas/estaciones are not stored (DB has no stops table)
"""

import json
import sqlite3
import os
from datetime import date

# Paths
JSON_PATH = r'C:\Users\Juan\Downloads\TeMiPu - Rutas De Transporte_4.1.0_APKPure\rutas_lapaz.json'
DB_PATH = r'C:\juandev\copia_androidstudio\guiabu\assets\data\gatabus.db'

# Constants
LA_PAZ_CITY_ID = 3
TODAY = date.today().isoformat()  # e.g. '2026-04-27'

# Human-readable names for Pumakatari routes
PUMAKATARI_NAMES = {
    'achumani': 'Achumani',
    'cajaFerroviaria': 'Caja Ferroviaria',
    'chasquipampa': 'Chasquipampa',
    'incaLlojetaNorte': 'Inca Llojeta Norte',
    'incaLlojetaSur': 'Inca Llojeta Sur',
    'integradora': 'Integradora',
    'irpavill': 'Irpavi II',
    'laPortada': 'La Portada',
    'mallasa': 'Mallasa',
    'villaSalome': 'Villa Salome',
}

# Human-readable names for Teleferico lines
TELEFERICO_NAMES = {
    'telefericoAmarillo': 'Teleferico Amarillo',
    'telefericoAzul': 'Teleferico Azul',
    'telefericoBlanco': 'Teleferico Blanco',
    'telefericoCafe': 'Teleferico Cafe',
    'telefericoCeleste': 'Teleferico Celeste',
    'telefericoMorada': 'Teleferico Morada',
    'telefericoNaranja': 'Teleferico Naranja',
    'telefericoPlateada': 'Teleferico Plateada',
    'telefericoRojo': 'Teleferico Rojo',
    'telefericoVerde': 'Teleferico Verde',
}


def load_json(path):
    with open(path, 'r', encoding='utf-8') as f:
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
    coords: list of {'lat': float, 'lng': float}
    """
    rows = [
        (0, order, coord['lat'], coord['lng'], TODAY, 1, route_id)
        for order, coord in enumerate(coords)
    ]
    cursor.executemany(
        "INSERT INTO ROUTE_DRAWING (UPDATEID, \"ORDER\", LATITUDE, LONGITUDE, DATECREATED, STATE, ROUTEID) "
        "VALUES (?, ?, ?, ?, ?, ?, ?)",
        rows
    )
    return len(rows)


def main():
    data = load_json(JSON_PATH)
    conn = sqlite3.connect(DB_PATH)
    cursor = conn.cursor()

    total_bus_lines = 0
    total_routes = 0
    total_drawings = 0

    # === PUMAKATARI ===
    pumakatari = data['pumakatari']

    # Group routes by base name (e.g., achumani_ida + achumani_vuelta -> achumani)
    route_bases = {}
    for route_key in pumakatari:
        if route_key.endswith('_ida'):
            base = route_key[:-4]
        elif route_key.endswith('_vuelta'):
            base = route_key[:-7]
        else:
            base = route_key
        if base not in route_bases:
            route_bases[base] = {}
        if route_key.endswith('_ida'):
            route_bases[base]['ida'] = route_key
        elif route_key.endswith('_vuelta'):
            route_bases[base]['vuelta'] = route_key

    for base_name in sorted(route_bases.keys()):
        directions = route_bases[base_name]
        display_name = PUMAKATARI_NAMES.get(base_name, base_name)

        # Insert BUS_LINE
        bus_line_id = insert_bus_line(cursor, display_name, 'Pumakatari', LA_PAZ_CITY_ID)
        total_bus_lines += 1
        print(f"BUS_LINE #{bus_line_id}: {display_name} (Pumakatari)")

        for direction in ['ida', 'vuelta']:
            if direction not in directions:
                continue
            route_key = directions[direction]
            route_data = pumakatari[route_key]
            recorrido = route_data.get('recorrido', [])

            typeroute = 'Ida' if direction == 'ida' else 'Vuelta'
            nameline = f'Pumakatari : {display_name}'

            route_id = insert_route(cursor, '', bus_line_id, nameline, typeroute)
            total_routes += 1

            if recorrido:
                count = insert_route_drawing_batch(cursor, route_id, recorrido)
                total_drawings += count
                print(f"  ROUTE #{route_id} ({typeroute}): {count} points")
            else:
                print(f"  ROUTE #{route_id} ({typeroute}): 0 points (no recorrido)")

    # === TELEFERICO ===
    teleferico = data['teleferico']

    for line_key in sorted(teleferico.keys()):
        line_data = teleferico[line_key]
        display_name = TELEFERICO_NAMES.get(line_key, line_key)
        recorrido = line_data.get('recorrido', [])

        # Insert BUS_LINE
        bus_line_id = insert_bus_line(cursor, display_name, 'Teleferico', LA_PAZ_CITY_ID)
        total_bus_lines += 1
        print(f"BUS_LINE #{bus_line_id}: {display_name} (Teleferico)")

        # Single route (no ida/vuelta for teleferico)
        nameline = f'Teleferico : {display_name}'
        route_id = insert_route(cursor, '', bus_line_id, nameline, 'Ida')
        total_routes += 1

        if recorrido:
            count = insert_route_drawing_batch(cursor, route_id, recorrido)
            total_drawings += count
            print(f"  ROUTE #{route_id}: {count} points")
        else:
            print(f"  ROUTE #{route_id}: 0 points (no recorrido)")

    conn.commit()
    conn.close()

    print(f"\n=== SUMMARY ===")
    print(f"BUS_LINE inserted:     {total_bus_lines}")
    print(f"ROUTES inserted:       {total_routes}")
    print(f"ROUTE_DRAWING inserted: {total_drawings}")
    print("Done!")


if __name__ == '__main__':
    main()
