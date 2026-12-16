import sqlite3
import sys
sys.stdout.reconfigure(encoding='utf-8')

db_path = r'C:\Users\Juan\StudioProjects\guiabu\assets\data\gatabus.db'
conn = sqlite3.connect(db_path)
cur = conn.cursor()

# Show table schemas
print("=== TABLE SCHEMAS ===")
for table in ['BUS_LINE', 'ROUTES', 'ROUTE_DRAWING']:
    cur.execute(f"PRAGMA table_info({table})")
    cols = cur.fetchall()
    print(f"\n{table}:")
    for c in cols:
        print(f"  {c[1]:20s} {c[2]:15s} {'PK' if c[5] else ''}")

# Show existing Cochabamba bus lines
print("\n=== COCHABAMBA BUS LINES (CITYID=2) ===")
cur.execute("SELECT ID, NAME, TYPE, STATE FROM BUS_LINE WHERE CITYID=2 ORDER BY NAME")
lines = cur.fetchall()
print(f"Total: {len(lines)}")
print(f"{'ID':>5} | {'NAME':>12} | {'TYPE':>15} | {'STATE':>5}")
print('-' * 50)
for l in lines:
    print(f'{l[0]:>5} | {l[1]:>12} | {l[2]:>15} | {l[3]:>5}')

# Show routes with drawing counts
print("\n=== ROUTES WITH DRAWING DATA ===")
cur.execute("""
    SELECT r.ID, bl.NAME, bl.TYPE, r.typeroute, COUNT(rd.ROUTEID) as points
    FROM ROUTES r
    JOIN BUS_LINE bl ON r.BUSLINEID = bl.ID
    LEFT JOIN ROUTE_DRAWING rd ON rd.ROUTEID = r.ID
    WHERE bl.CITYID = 2
    GROUP BY r.ID
    HAVING points > 0
    ORDER BY bl.NAME
""")
routes_with_data = cur.fetchall()
print(f"Routes with drawing data: {len(routes_with_data)}")
for r in routes_with_data:
    print(f"  Route {r[0]:>4} | Line {r[1]:>6} ({r[2]:>12}) | {r[3]:>8} | {r[4]} points")

# Show all routes
print("\n=== ALL ROUTES (first 30) ===")
cur.execute("""
    SELECT r.ID, bl.NAME, bl.TYPE, r.typeroute
    FROM ROUTES r
    JOIN BUS_LINE bl ON r.BUSLINEID = bl.ID
    WHERE bl.CITYID = 2
    ORDER BY bl.NAME
    LIMIT 30
""")
for r in cur.fetchall():
    print(f"  Route {r[0]:>4} | Line {r[1]:>6} ({r[2]:>12}) | {r[3]}")

# Max IDs for inserts
print("\n=== MAX IDs ===")
cur.execute("SELECT MAX(ID) FROM BUS_LINE")
print(f"Max BUS_LINE ID: {cur.fetchone()[0]}")
cur.execute("SELECT MAX(ID) FROM ROUTES")
print(f"Max ROUTES ID: {cur.fetchone()[0]}")

conn.close()