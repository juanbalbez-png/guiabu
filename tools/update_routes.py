"""
update_routes.py - Import GPS route data from cochabamba_routes.json into gatabus.db

Steps:
1. Backup the database
2. Match JSON routes to existing DB bus lines by name, update their ROUTE_DRAWING
3. Create new bus lines + routes for unmatched JSON entries
4. Print summary
"""

import json
import shutil
import sqlite3
import sys
from datetime import datetime

sys.stdout.reconfigure(encoding='utf-8')

DB_PATH = r'C:\Users\Juan\StudioProjects\guiabu\assets\data\gatabus.db'
DB_BACKUP = DB_PATH + '.bak'
JSON_PATH = r'C:\Users\Juan\Downloads\next\cochabamba_routes.json'
COCHABAMBA_CITY_ID = 2


def extract_bus_type(route_long_name: str) -> str:
    """Extract bus type from route_long_name prefix."""
    name = route_long_name.strip().lower()
    if name.startswith('microbus') or name.startswith('minibus'):
        return 'Microbus'
    if name.startswith('trufi'):
        return 'Trufi'
    if name.startswith('taxi'):
        return 'Taxi-trufi'
    if name.startswith('bus'):
        return 'Micro'
    if name.startswith('tranv'):
        return 'Micro'
    # Default
    return 'Micro'


def insert_route_drawing(cur: sqlite3.Cursor, route_id: int, coordinates: list,
                         next_drawing_id: int, datecreated: str) -> int:
    """Insert ROUTE_DRAWING points for a route. Returns next available ID."""
    drawing_id = next_drawing_id
    for order, coord in enumerate(coordinates):
        cur.execute(
            "INSERT INTO ROUTE_DRAWING (ID, UPDATEID, `ORDER`, LATITUDE, LONGITUDE, DATECREATED, STATE, ROUTEID) "
            "VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
            (drawing_id, 0, order, coord['lat'], coord['lon'], datecreated, 1, route_id)
        )
        drawing_id += 1
    return drawing_id


def main():
    # Step 1: Backup
    print("Step 1: Backing up database...")
    shutil.copy2(DB_PATH, DB_BACKUP)
    print(f"  Backup created: {DB_BACKUP}")

    # Load JSON
    with open(JSON_PATH, 'r', encoding='utf-8') as f:
        json_routes = json.load(f)
    print(f"  Loaded {len(json_routes)} routes from JSON")

    # Connect to DB
    conn = sqlite3.connect(DB_PATH)
    cur = conn.cursor()
    datecreated = datetime.now().strftime('%Y-%m-%d %H:%M:%S')

    # Load existing Cochabamba bus lines
    cur.execute("SELECT ID, NAME, TYPE FROM BUS_LINE WHERE CITYID=?", (COCHABAMBA_CITY_ID,))
    db_lines = cur.fetchall()
    # Map: trimmed name -> (id, type)
    db_lines_map = {}
    for line_id, name, bus_type in db_lines:
        key = name.strip()
        db_lines_map[key] = (line_id, bus_type)
    print(f"  Existing Cochabamba bus lines: {len(db_lines_map)}")

    # Get max IDs
    cur.execute("SELECT COALESCE(MAX(ID), 0) FROM BUS_LINE")
    next_busline_id = cur.fetchone()[0] + 1
    cur.execute("SELECT COALESCE(MAX(ID), 0) FROM ROUTES")
    next_route_id = cur.fetchone()[0] + 1
    cur.execute("SELECT COALESCE(MAX(ID), 0) FROM ROUTE_DRAWING")
    next_drawing_id = cur.fetchone()[0] + 1

    # Track stats
    matched_updated = 0
    new_lines_added = 0
    skipped_duplicates = 0
    total_points_inserted = 0

    # Track which short_names we've already processed (for duplicate handling)
    processed_names = set()

    # Step 2 & 3: Process JSON routes
    print("\nStep 2-3: Processing routes...")

    for route in json_routes:
        short_name = route.get('route_short_name', '').strip()
        long_name = route.get('route_long_name', '')
        shapes = route.get('shapes', [])

        if not short_name or not shapes:
            continue

        # Handle duplicate short_names: only process the first occurrence
        if short_name in processed_names:
            skipped_duplicates += 1
            continue
        processed_names.add(short_name)

        # Get coordinates from shapes (max 2: Ida and Vuelta)
        shape_coords = []
        for s in shapes[:2]:
            coords = s.get('coordinates', [])
            if coords:
                shape_coords.append(coords)

        if not shape_coords:
            continue

        if short_name in db_lines_map:
            # --- MATCH: Update existing bus line routes ---
            line_id, _ = db_lines_map[short_name]

            # Get existing routes for this bus line
            cur.execute(
                "SELECT ID, typeroute FROM ROUTES WHERE BUSLINEID=? ORDER BY typeroute",
                (line_id,)
            )
            existing_routes = cur.fetchall()

            if not existing_routes:
                # Bus line exists but has no routes - create them
                for i, coords in enumerate(shape_coords):
                    type_route = 'Ida' if i == 0 else 'Vuelta'
                    cur.execute(
                        "INSERT INTO ROUTES (ID, UPDATEID, NAME, DATECREATED, STATE, BUSLINEID, nameline, typeroute) "
                        "VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                        (next_route_id, 0, short_name, datecreated, 1, line_id, short_name, type_route)
                    )
                    next_drawing_id = insert_route_drawing(cur, next_route_id, coords, next_drawing_id, datecreated)
                    total_points_inserted += len(coords)
                    next_route_id += 1
            else:
                # Delete existing drawings for these routes
                route_ids = [r[0] for r in existing_routes]
                placeholders = ','.join('?' * len(route_ids))
                cur.execute(f"DELETE FROM ROUTE_DRAWING WHERE ROUTEID IN ({placeholders})", route_ids)

                # Map shapes to routes: Ida first, then Vuelta
                # Sort routes: Ida before Vuelta
                ida_routes = [r for r in existing_routes if r[1] == 'Ida']
                vuelta_routes = [r for r in existing_routes if r[1] == 'Vuelta']
                ordered_routes = ida_routes + vuelta_routes

                for i, coords in enumerate(shape_coords):
                    if i < len(ordered_routes):
                        route_id = ordered_routes[i][0]
                    else:
                        # Need to create a new route (e.g., Vuelta didn't exist)
                        type_route = 'Vuelta' if i == 1 else 'Ida'
                        cur.execute(
                            "INSERT INTO ROUTES (ID, UPDATEID, NAME, DATECREATED, STATE, BUSLINEID, nameline, typeroute) "
                            "VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                            (next_route_id, 0, short_name, datecreated, 1, line_id, short_name, type_route)
                        )
                        route_id = next_route_id
                        next_route_id += 1

                    next_drawing_id = insert_route_drawing(cur, route_id, coords, next_drawing_id, datecreated)
                    total_points_inserted += len(coords)

            matched_updated += 1

        else:
            # --- NO MATCH: Create new bus line + routes ---
            bus_type = extract_bus_type(long_name)

            cur.execute(
                "INSERT INTO BUS_LINE (ID, UPDATEID, NAME, IMAGE, TYPE, DATECREATED, STATE, CITYID) "
                "VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                (next_busline_id, 0, short_name, '', bus_type, datecreated, 1, COCHABAMBA_CITY_ID)
            )
            line_id = next_busline_id
            next_busline_id += 1

            for i, coords in enumerate(shape_coords):
                type_route = 'Ida' if i == 0 else 'Vuelta'
                cur.execute(
                    "INSERT INTO ROUTES (ID, UPDATEID, NAME, DATECREATED, STATE, BUSLINEID, nameline, typeroute) "
                    "VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                    (next_route_id, 0, short_name, datecreated, 1, line_id, short_name, type_route)
                )
                next_drawing_id = insert_route_drawing(cur, next_route_id, coords, next_drawing_id, datecreated)
                total_points_inserted += len(coords)
                next_route_id += 1

            new_lines_added += 1

    # Commit
    conn.commit()

    # Step 4: Summary
    print("\n" + "=" * 60)
    print("MIGRATION SUMMARY")
    print("=" * 60)
    print(f"  Existing lines updated with GPS data: {matched_updated}")
    print(f"  New bus lines added:                  {new_lines_added}")
    print(f"  Duplicate JSON entries skipped:       {skipped_duplicates}")
    print(f"  Total GPS points inserted:            {total_points_inserted}")

    # Verification queries
    cur.execute("SELECT COUNT(*) FROM BUS_LINE WHERE CITYID=?", (COCHABAMBA_CITY_ID,))
    total_lines = cur.fetchone()[0]
    cur.execute("""
        SELECT COUNT(DISTINCT r.BUSLINEID)
        FROM ROUTES r
        JOIN BUS_LINE bl ON r.BUSLINEID = bl.ID
        JOIN ROUTE_DRAWING rd ON rd.ROUTEID = r.ID
        WHERE bl.CITYID = ?
    """, (COCHABAMBA_CITY_ID,))
    lines_with_data = cur.fetchone()[0]
    cur.execute("""
        SELECT COUNT(*)
        FROM ROUTE_DRAWING rd
        JOIN ROUTES r ON rd.ROUTEID = r.ID
        JOIN BUS_LINE bl ON r.BUSLINEID = bl.ID
        WHERE bl.CITYID = ?
    """, (COCHABAMBA_CITY_ID,))
    total_points = cur.fetchone()[0]

    print(f"\n  Total Cochabamba bus lines:            {total_lines}")
    print(f"  Lines with GPS drawing data:          {lines_with_data}")
    print(f"  Total route drawing points:           {total_points}")
    print("=" * 60)

    conn.close()
    print("\nDone!")


if __name__ == '__main__':
    main()
